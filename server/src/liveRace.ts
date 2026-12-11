import { DurableObject } from "cloudflare:workers";
import { parseIBUDate } from "./ibu";
import {
  LEADER_COUNT,
  type IBUResultRow,
  type IBUResults,
  type Leader,
  type LiveContent,
  type RangeExit,
} from "./live";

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
  /**
   * When the race's object first knew the athlete out of the race (`irm`), in milliseconds since
   * 1970: no source dates it. It never changes after, whether `irm` changes or a ruling clears
   * it: without `irm`, it means nothing.
   */
  outAt?: number;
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
  /** When the athlete reached the range, in milliseconds since 1970, if the source tells. */
  arrival?: number;
  /** When the athlete left the range, in milliseconds since 1970, if the source tells: absent until then. */
  departure?: number;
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
export type LiveMessage = RaceMessage | { type: "athletes"; athletes: LiveAthlete[]; updatedAt: number };

/** The whole race: also what `GET /v1/races/:raceId/race` serves (src/index.ts). */
export type RaceMessage = { type: "race"; race: LiveRaceState; updatedAt?: number };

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

/**
 * A race time in milliseconds as the IBU writes it, to the tenth (the rest dropped): "41.2",
 * "23:15.6", "1:07:49.9", as the app does (`Duration.raceTime` in BiathlonKit).
 */
export function formatRaceTime(ms: number): string {
  const tenths = Math.max(0, Math.floor(ms / 100));
  const [hours, minutes, seconds, tenth] = [
    Math.floor(tenths / 36_000),
    Math.floor(tenths / 600) % 60,
    Math.floor(tenths / 10) % 60,
    tenths % 10,
  ];
  const twoDigits = (value: number) => String(value).padStart(2, "0");
  if (hours > 0) return `${hours}:${twoDigits(minutes)}:${twoDigits(seconds)}.${tenth}`;
  if (minutes > 0) return `${minutes}:${twoDigits(seconds)}.${tenth}`;
  return `${seconds}.${tenth}`;
}

/** A gap to the first in milliseconds as the IBU writes it: "+1.8", "+1:20.1". */
export function formatRaceGap(ms: number): string {
  return `+${formatRaceTime(ms)}`;
}

/**
 * What the race's Live Activity shows of the race as it is run, once it tells more than its
 * results, as the app's race screen does (`LiveRace.tellsMoreThanResults` in BiathlonKit): the
 * first at the last point anyone passed, that point unless it is the finish, and the last
 * shooting someone left in the first places at its way out. `undefined` until then: the results
 * tell as much.
 */
export function activityOf(race: LiveRaceState): LiveContent | undefined {
  if (!tellsMoreThanResults(race)) return undefined;
  const point = race.points.findLast((point) => race.athletes.some((athlete) => passingAt(athlete, point)));
  const exit = lastRangeExit(race);
  return {
    leaders: point ? leadersAt(race, point) : [],
    ...(point && point.kind !== "finish"
      ? {
          point: {
            kind: point.kind,
            number: numberOf(race, point),
            ...(point.km === undefined ? {} : { km: point.km }),
          },
        }
      : {}),
    ...(exit ? { rangeExit: exit } : {}),
  };
}

/** Someone on the range, or someone past a point before the finish. */
function tellsMoreThanResults(race: LiveRaceState): boolean {
  return (
    race.athletes.some((athlete) => !athlete.irm && athlete.shootings.at(-1)?.done === false) ||
    race.points.some((point) => point.kind !== "finish" && race.athletes.some((athlete) => passingAt(athlete, point)))
  );
}

function passingAt(athlete: LiveAthlete, point: LivePoint): LivePassing | undefined {
  return athlete.passings.find((passing) => passing.point === point.id);
}

/** The point's number among the race's points of its kind, from 1: "Shooting 5" names a relay's fifth. */
function numberOf(race: LiveRaceState, point: LivePoint): number {
  return race.points.slice(0, race.points.indexOf(point) + 1).filter((other) => other.kind === point.kind).length;
}

/** The first at `point`, by rank: the first's time there, then each follower's gap. */
function leadersAt(race: LiveRaceState, point: LivePoint): Leader[] {
  return race.athletes
    .flatMap((athlete) => {
      const passing = passingAt(athlete, point);
      return passing ? [{ athlete, passing }] : [];
    })
    .sort((one, other) => one.passing.rank - other.passing.rank || one.passing.time - other.passing.time)
    .slice(0, LEADER_COUNT)
    .map(({ athlete, passing }, index) => {
      const result =
        index === 0 ? formatRaceTime(passing.time) : passing.behind > 0 ? formatRaceGap(passing.behind) : undefined;
      // Absent rather than undefined, as the results' leaders (`liveState`).
      return {
        rank: String(passing.rank),
        name: athlete.shortName ?? athlete.name,
        ...(athlete.nation ? { nation: athlete.nation } : {}),
        ...(result ? { result } : {}),
      };
    });
}

/**
 * The shooting left last by someone still in the race and in the first places at its way out:
 * by the time of day, each athlete's start and race time there, the better placed first for the
 * same time.
 */
function lastRangeExit(race: LiveRaceState): RangeExit | undefined {
  const shootings = race.points.filter((point) => point.kind === "shooting");
  const exits = race.athletes.flatMap((athlete) =>
    athlete.irm
      ? []
      : shootings.flatMap((point, index) => {
          const passing = passingAt(athlete, point);
          const shooting = athlete.shootings[index];
          if (!passing || !shooting || passing.rank > LEADER_COUNT) return [];
          // Without its times on the range, which the activity doesn't show (`RangeExit`).
          const { arrival: _arrival, departure: _departure, ...shown } = shooting;
          const exit: RangeExit = {
            number: index + 1,
            name: athlete.shortName ?? athlete.name,
            ...(athlete.nation ? { nation: athlete.nation } : {}),
            shooting: shown,
            rank: passing.rank,
            ...(passing.behind > 0 ? { behind: formatRaceGap(passing.behind) } : {}),
          };
          return [{ at: (athlete.start ?? 0) + passing.time, exit }];
        }),
  );
  exits.sort((one, other) => other.at - one.at || one.exit.rank - other.exit.rank);
  return exits[0]?.exit;
}

/**
 * The storage keys: the race and its last change, written whole for one row written by change
 * (https://developers.cloudflare.com/durable-objects/platform/pricing/), and what the Live Activity
 * shows of it.
 */
const RACE_KEY = "race";
const ACTIVITY_KEY = "activity";
/** When the live feed last handed the race anything, which it does at least every cron run. */
const FED_AT_KEY = "fedAt";
/** `fedAt` is written at most this often, a row written each time. */
const FED_AT_STEP_MS = 30_000;

/**
 * What tells the race: the IBU's live feed (src/liveFeed.ts), or its results, which the Live
 * Activity reads every 20 seconds (src/raceActivity.ts).
 */
export type LiveSource = "feed" | "results";

/**
 * The results tell less than the feed: they tell nothing of a race the feed handed anything this
 * recently, which it does each cron run while it follows the race. Once it stops, they tell a
 * race the feed built only who is out and the ranks and gaps at the finish (`resultsOnFeedRace`).
 */
export const FEED_FRESH_MS = 3 * 60_000;

/**
 * One race followed live, named after it (`getByName(raceId)`): it keeps the race as its sources
 * tell it (`update`), and sends each change to the app's WebSockets, which it accepts with the
 * Hibernation API: between two changes the object leaves memory, and the connections bill no
 * duration (https://developers.cloudflare.com/durable-objects/best-practices/websockets/).
 * The race outlives the object in its storage, for a new connection to start from, and outlives
 * the race itself, for the app to replay it (`race`): nothing deletes it, as a race takes some
 * 0.2 MB at most of the Free plan's 5 GB. Its sources are the IBU's live feed while it follows the race
 * (src/liveFeed.ts), and otherwise the race's results, which the Live Activity hands on
 * (src/raceActivity.ts), and which never replace a race the feed built. Each change of what the
 * race's Live Activity shows of it (`activityOf`) goes to the activity at once.
 */
export class LiveRace extends DurableObject<Env> {
  /** Accepts the app's WebSocket, which the Worker checked is one, and sends it the race. */
  override fetch(): Response {
    const [client, server] = Object.values(new WebSocketPair()) as [WebSocket, WebSocket];
    this.ctx.acceptWebSocket(server);
    server.send(JSON.stringify(raceMessage(this.ctx.storage)));
    return new Response(null, { status: 101, webSocket: client });
  }

  /**
   * Records what a source tells of the race, and sends what changed to the app and its Live
   * Activity: the results only once the feed no longer follows the race (`FEED_FRESH_MS`), and of
   * a race the feed built, only who is out and the ranks and gaps at the finish.
   */
  async update(update: LiveUpdate, source: LiveSource = "results"): Promise<void> {
    const storage = this.ctx.storage;
    const now = Date.now();
    const fedAt = storage.kv.get<number>(FED_AT_KEY);
    const followed = fedAt !== undefined && now - fedAt < FEED_FRESH_MS;
    if (source === "feed") {
      if (fedAt === undefined || now - fedAt >= FED_AT_STEP_MS) storage.kv.put(FED_AT_KEY, now);
    } else if (followed) return;
    const stored = storedRace(storage);
    const onFeedRace = source === "results" && fedAt !== undefined;
    const message = applyUpdate(storage, onFeedRace ? resultsOnFeedRace(stored, update) : update, now, stored);
    if (message) {
      const text = JSON.stringify(message);
      // A connection the object closed stays listed until the app answers its Close frame.
      for (const socket of this.ctx.getWebSockets()) if (socket.readyState === WebSocket.OPEN) socket.send(text);
    }
    // Once the results tell a race the feed built, the activity shows their leaders, which it reads
    // itself, as when they replaced the race: nothing of the race as it is run, until the feed is back.
    if (onFeedRace) await this.showActivity(undefined);
    else if (message || (source === "feed" && !followed)) await this.showActivity(activityOf(storedRace(storage)));
  }

  /** What the race's Live Activity shows of the race as it is run (`activityOf`), for the cron runs. */
  activity(): LiveContent | undefined {
    return this.ctx.storage.kv.get<LiveContent>(ACTIVITY_KEY);
  }

  /** The race as stored, live or over, for the app's `GET` of it (src/index.ts); none before anything is known of it. */
  race(): RaceMessage | undefined {
    const message = raceMessage(this.ctx.storage);
    return message.updatedAt === undefined ? undefined : message;
  }

  /**
   * Hands the race's Live Activity (`RaceActivity.showLive`) what it shows of the race, when that
   * changed. A failure is logged: the next cron run shows it.
   */
  private async showActivity(activity: LiveContent | undefined): Promise<void> {
    if (same(activity, this.activity())) return;
    if (!activity) {
      this.ctx.storage.kv.delete(ACTIVITY_KEY);
      return;
    }
    this.ctx.storage.kv.put(ACTIVITY_KEY, activity);
    const raceId = this.ctx.id.name ?? "";
    try {
      await this.env.RACE_ACTIVITY.getByName(raceId).showLive(activity, Date.now());
    } catch (error) {
      console.error("Live Activity update failed", raceId, String(error));
    }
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

/** The race as stored, with its last change. */
interface StoredRace extends LiveRaceState {
  updatedAt?: number;
}

function storedRace(storage: DurableObjectStorage): StoredRace {
  return storage.kv.get<StoredRace>(RACE_KEY) ?? { points: [], athletes: [] };
}

/** The whole race, as stored. */
function raceMessage(storage: DurableObjectStorage): RaceMessage {
  const { updatedAt, ...race } = storedRace(storage);
  return { type: "race", race, ...(updatedAt === undefined ? {} : { updatedAt }) };
}

/**
 * Stores what changed in `update` at `now` over the race `stored`, and returns the message that
 * tells the app: the whole race when its points changed, otherwise the athletes that did; none
 * when nothing did. The athletes keep the order they came in.
 */
export function applyUpdate(
  storage: DurableObjectStorage,
  update: LiveUpdate,
  now: number,
  stored: StoredRace = storedRace(storage),
): LiveMessage | undefined {
  const pointsChanged = update.points !== undefined && !same(update.points, stored.points);
  const athletes = [...stored.athletes];
  const index = new Map(athletes.map((athlete, position) => [athlete.bib, position]));
  const changed: LiveAthlete[] = [];
  for (const told of update.athletes) {
    const position = index.get(told.bib);
    const athlete = withOutAt(told, position === undefined ? undefined : athletes[position], now);
    if (position !== undefined && same(athlete, athletes[position])) continue;
    changed.push(athlete);
    if (position === undefined) index.set(athlete.bib, athletes.push(athlete) - 1);
    else athletes[position] = athlete;
  }
  if (!pointsChanged && changed.length === 0) return undefined;

  const race: LiveRaceState = { points: update.points && pointsChanged ? update.points : stored.points, athletes };
  storage.kv.put(RACE_KEY, { ...race, updatedAt: now });
  return pointsChanged
    ? { type: "race", race, updatedAt: now }
    : { type: "athletes", athletes: changed, updatedAt: now };
}

/**
 * The athlete a source tells, as stored: out of the race since the first update that told so
 * (`outAt`), whatever the sources tell after it, which date nothing. The fields keep the order
 * the sources write them in, `outAt` after `irm`, for `same` to compare them.
 */
function withOutAt(athlete: LiveAthlete, stored: LiveAthlete | undefined, now: number): LiveAthlete {
  const { irm, outAt: told, passings, shootings, ...identity } = athlete;
  const outAt = stored?.outAt ?? told ?? (irm ? now : undefined);
  return {
    ...identity,
    ...(irm ? { irm } : {}),
    ...(outAt === undefined ? {} : { outAt }),
    passings,
    shootings,
  };
}

/**
 * What the results tell of a race the feed built, which they don't replace: that would lose every
 * point but the finish, and every shot. Of each athlete the feed knows, they tell their final word
 * on whether the athlete is out (`irm`), and the rank and the gap at the finish: the times stay
 * the feed's. An athlete the feed saw no finish of, as a feed lost before the end can miss, takes the
 * results' finish whole. The feed's start list stands: the athletes it doesn't know are left out.
 */
function resultsOnFeedRace(race: LiveRaceState, results: LiveUpdate): LiveUpdate {
  const finish = race.points.findLast((point) => point.kind === "finish");
  const told = new Map(results.athletes.map((athlete) => [athlete.bib, athlete]));
  return {
    athletes: race.athletes.flatMap((athlete) => {
      const result = told.get(athlete.bib);
      if (!result) return [];
      const ranked = result.passings.find((passing) => passing.point === FINISH.id);
      const passings =
        finish && ranked ? withFinish(athlete.passings, { ...ranked, point: finish.id }) : athlete.passings;
      return [{ ...athlete, irm: result.irm, passings }];
    }),
  };
}

/** `passings` with the results' `finish`: its rank and gap in place of the feed's, the feed's time kept. */
function withFinish(passings: LivePassing[], finish: LivePassing): LivePassing[] {
  const at = passings.findIndex((passing) => passing.point === finish.point);
  if (at === -1) return [...passings, finish];
  return passings.with(at, { ...passings[at]!, rank: finish.rank, behind: finish.behind });
}

/** Whether two values hold the same JSON: the sources build theirs in the same order every time. */
function same(value: unknown, stored: unknown): boolean {
  return JSON.stringify(value) === JSON.stringify(stored);
}
