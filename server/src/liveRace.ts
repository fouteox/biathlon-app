import { DurableObject } from "cloudflare:workers";
import { parseIBUDate } from "./ibu";
import type { IBUResultRow, IBUResults } from "./live";

/**
 * A race as it is run, shot by shot: its timing points, and each athlete's passings and
 * shootings. The app follows it over a WebSocket to the race's Durable Object (`LiveRace`) and
 * decodes it into `LiveRace` (BiathlonKit): checked against the shared `live-race.json` fixture.
 * Optional fields are absent rather than null, like Swift's synthesized `Codable`.
 */
export interface LiveRaceState {
  /** The points where the athletes are timed, in race order. */
  points: LivePoint[];
  athletes: LiveAthlete[];
}

export interface LivePoint {
  /** Its code in the source that times the race, unique in the race. */
  id: string;
  /** An intermediate on the course, the way out of a shooting, or the finish. */
  kind: "split" | "shooting" | "finish";
  /** The shooting it follows, counted from 1 (in its leg, in a relay). */
  shooting?: number;
  /** The relay leg it belongs to, counted from 1. */
  leg?: number;
  /** Its distance from the start, in kilometres. */
  km?: number;
}

export interface LiveAthlete {
  /** Unique in the race: a relay team's, or a leg's ("3-2"). */
  bib: string;
  ibuId?: string;
  /** Family name first, as the IBU writes it ("MARTIN Lou"), or a relay team's nation. */
  name: string;
  shortName?: string;
  nation?: string;
  /** When the athlete starts, in milliseconds since 1970, for an interval start. */
  start?: number;
  /** Why the athlete is out of the race: DNF, DNS, DSQ, LAP… */
  irm?: string;
  /** The points passed, in race order. */
  passings: LivePassing[];
  /** The shootings begun, in order: the last one is still under way unless `done`. */
  shootings: LiveShooting[];
}

export interface LivePassing {
  /** A `LivePoint`'s `id`. */
  point: string;
  /** The race time at the point, in milliseconds. */
  time: number;
  /** The rank at the point. */
  rank: number;
  /** The gap to the first at the point, in milliseconds. */
  behind: number;
}

export interface LiveShooting {
  lane?: number;
  /** Each shot, spare rounds included, in order: `true` for a hit. Absent when only the totals are known. */
  shots?: boolean[];
  /** The five targets from left to right, `true` once hit. Absent when only the totals are known. */
  targets?: boolean[];
  /** The targets left standing, each a penalty: final once `done`. */
  penalties: number;
  /** The spare rounds used, in a relay. */
  spares?: number;
  /** Whether the athlete has left the range. */
  done: boolean;
}

/**
 * What a source of the race tells the race's object (`LiveRace.update`): its points when they
 * change, and the athletes it knows, each whole. An athlete unchanged since the last update is
 * neither stored nor sent again.
 */
export interface LiveUpdate {
  points?: LivePoint[];
  athletes: LiveAthlete[];
}

/**
 * What the app receives: the whole race when it connects and whenever its points change; then
 * only the athletes that changed, each whole. `updatedAt` is the time of the last change, in
 * milliseconds since 1970, absent before the first.
 */
export type LiveMessage =
  | { type: "race"; race: LiveRaceState; updatedAt?: number }
  | { type: "athletes"; athletes: LiveAthlete[]; updatedAt: number };

/** The finish, the only point the results tell of. */
const FINISH: LivePoint = { id: "finish", kind: "finish" };

/**
 * The race as its results tell it (`Results?RaceId=`): the athletes, or the teams of a relay,
 * with their time, rank and gap at the finish once they are ranked, and the penalties (and spare
 * rounds, in a relay) of each shooting they finished. They tell nothing of the intermediates nor
 * of the shots, which only the IBU's live feed does.
 */
export function liveUpdateFromResults(results: IBUResults): LiveUpdate {
  const rows = results.Results ?? [];
  const teams = rows.filter((row) => row.IsTeam);
  const relay = teams.length > 0;
  return {
    points: [FINISH],
    athletes: (relay ? teams : rows).flatMap((row) => {
      const athlete = athleteFromRow(row, relay);
      return athlete ? [athlete] : [];
    }),
  };
}

function athleteFromRow(row: IBUResultRow, relay: boolean): LiveAthlete | undefined {
  if (row.Bib == null) return undefined;
  const passing = finishPassing(row);
  return {
    bib: String(row.Bib),
    ...(row.IBUId ? { ibuId: row.IBUId } : {}),
    name: row.Name ?? "",
    ...(row.ShortName ? { shortName: row.ShortName } : {}),
    ...(row.Nat ? { nation: row.Nat } : {}),
    ...(row.StartTime ? { start: parseIBUDate(row.StartTime) } : {}),
    ...(row.IRM ? { irm: row.IRM } : {}),
    passings: passing ? [passing] : [],
    shootings: shootingsOf(row.Shootings, relay),
  };
}

function finishPassing(row: IBUResultRow): LivePassing | undefined {
  if (row.IRM) return undefined;
  const rank = Number.parseInt(String(row.Rank ?? ""), 10);
  const time = parseRaceTime(row.TotalTime);
  const behind = parseRaceTime(row.Behind);
  if (Number.isNaN(rank) || time === undefined || behind === undefined) return undefined;
  return { point: FINISH.id, time, rank, behind };
}

/**
 * The shootings of `Shootings`: each one's penalties ("0+1+0+0"), or in a relay each position's
 * penalties and spare rounds ("0+5 0+3"). None when it can't be read.
 */
function shootingsOf(text: string | null | undefined, relay: boolean): LiveShooting[] {
  if (!text) return [];
  const shootings = relay
    ? text.split(" ").map((position) => {
        const [penalties, spares, ...rest] = position.split("+").map(count);
        return rest.length === 0 && penalties !== undefined && spares !== undefined
          ? { penalties, spares, done: true }
          : undefined;
      })
    : text.split("+").map((penalties) => {
        const value = count(penalties);
        return value === undefined ? undefined : { penalties: value, done: true };
      });
  return shootings.every((shooting) => shooting !== undefined) ? shootings : [];
}

function count(text: string): number | undefined {
  return /^\d+$/.test(text) ? Number(text) : undefined;
}

/**
 * The milliseconds of a time as the IBU writes it ("23:15.6", "1:07:49.9", a gap "+1:20.1"),
 * `undefined` for anything else.
 */
export function parseRaceTime(text: string | null | undefined): number | undefined {
  const match = text?.match(/^\+?(?:(?:(\d+):)?(\d+):)?(\d+(?:\.\d+)?)$/);
  if (!match) return undefined;
  const [, hours = "0", minutes = "0", seconds = "0"] = match;
  return Math.round(((Number(hours) * 60 + Number(minutes)) * 60 + Number(seconds)) * 1000);
}

/** The storage keys: the points, the athletes' bibs in the order they came, each athlete, the last change. */
const POINTS_KEY = "points";
const BIBS_KEY = "bibs";
const ATHLETE_PREFIX = "athlete:";
const UPDATED_AT_KEY = "updatedAt";

/**
 * One race followed live, named after it (`getByName(raceId)`): it keeps the race as its sources
 * tell it (`update`), and sends each change to the app's WebSockets, which it accepts with the
 * Hibernation API: between two changes the object leaves memory, and the connections bill no
 * duration (https://developers.cloudflare.com/durable-objects/best-practices/websockets/).
 * The race outlives the object in its storage, for a new connection to start from. Its source is
 * the race's results, which the Live Activity hands on (src/raceActivity.ts); the IBU's live feed,
 * once connected, gives `update` its points and athletes the same way.
 */
export class LiveRace extends DurableObject<Env> {
  /** Accepts the app's WebSocket, which the Worker checked is one, and sends it the race. */
  override fetch(): Response {
    const [client, server] = Object.values(new WebSocketPair()) as [WebSocket, WebSocket];
    this.ctx.acceptWebSocket(server);
    server.send(JSON.stringify(raceMessage(this.ctx.storage)));
    return new Response(null, { status: 101, webSocket: client });
  }

  /** Records what a source tells of the race, and sends what changed to the app. */
  update(update: LiveUpdate): void {
    const message = applyUpdate(this.ctx.storage, update, Date.now());
    if (!message) return;
    const text = JSON.stringify(message);
    for (const socket of this.ctx.getWebSockets()) socket.send(text);
  }

  /** The app only listens: anything it sends ends the connection. */
  override webSocketMessage(socket: WebSocket): void {
    socket.close(1003, "This socket only sends the race");
  }

  /**
   * Answers the app's Close frame, as the runtime requires of a hibernatable WebSocket, unless
   * the object closed the connection first (`webSocketMessage`).
   */
  override webSocketClose(socket: WebSocket, code: number, reason: string): void {
    if (socket.readyState !== WebSocket.CLOSING) return;
    if (code >= 1000 && code < 5000 && ![1004, 1005, 1006, 1015].includes(code)) socket.close(code, reason);
    else socket.close();
  }
}

/** The whole race, as stored. */
function raceMessage(storage: DurableObjectStorage): LiveMessage {
  const updatedAt = storage.kv.get<number>(UPDATED_AT_KEY);
  return { type: "race", race: storedRace(storage), ...(updatedAt === undefined ? {} : { updatedAt }) };
}

function storedRace(storage: DurableObjectStorage): LiveRaceState {
  const bibs = storage.kv.get<string[]>(BIBS_KEY) ?? [];
  return {
    points: storage.kv.get<LivePoint[]>(POINTS_KEY) ?? [],
    athletes: bibs.flatMap((bib) => storage.kv.get<LiveAthlete>(ATHLETE_PREFIX + bib) ?? []),
  };
}

/**
 * Stores what changed in `update` at `now`, and returns the message that tells the app: the
 * whole race when its points changed, otherwise the athletes that did; none when nothing did.
 */
export function applyUpdate(storage: DurableObjectStorage, update: LiveUpdate, now: number): LiveMessage | undefined {
  const pointsChanged = update.points !== undefined && !same(update.points, storage.kv.get(POINTS_KEY));
  const changed = update.athletes.filter((athlete) => !same(athlete, storage.kv.get(ATHLETE_PREFIX + athlete.bib)));
  if (!pointsChanged && changed.length === 0) return undefined;

  if (pointsChanged) storage.kv.put(POINTS_KEY, update.points);
  const bibs = storage.kv.get<string[]>(BIBS_KEY) ?? [];
  const added = changed.map((athlete) => athlete.bib).filter((bib) => !bibs.includes(bib));
  if (added.length > 0) storage.kv.put(BIBS_KEY, [...bibs, ...added]);
  for (const athlete of changed) storage.kv.put(ATHLETE_PREFIX + athlete.bib, athlete);
  storage.kv.put(UPDATED_AT_KEY, now);

  return pointsChanged
    ? { type: "race", race: storedRace(storage), updatedAt: now }
    : { type: "athletes", athletes: changed, updatedAt: now };
}

/** Whether two values hold the same JSON: the sources build theirs in the same order every time. */
function same(value: unknown, stored: unknown): boolean {
  return JSON.stringify(value) === JSON.stringify(stored);
}
