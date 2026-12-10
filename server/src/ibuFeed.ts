import { fromBase64 } from "./base64";
import {
  parseRaceTime,
  type LiveAthlete,
  type LivePassing,
  type LivePoint,
  type LiveShooting,
  type LiveUpdate,
} from "./liveRace";

/**
 * The IBU's live feed, which biathlonresults.com's own page reads (its `@siwidata/objectclient`
 * scripts and `config.json`, read on 2026-12-09): each race day is a session of objects, the
 * races, their timing points and each starter's passings and shootings, shot by shot. A client
 * reads the whole session once (`Connect`), then joins the session's group on a SignalR hub,
 * which pushes each change set as it happens and a keep-alive every 5 seconds with the number of
 * the last one; the change sets it missed, it reads again (`GetNewChangeSets`). Neither needs a key.
 */

/** The feed's servers, best first, as biathlonresults.com's `config.json` lists them. */
export const LIVE_FEED_SERVERS = [
  "https://live.biathlonresults.com/liveworkera",
  "https://live.biathlonresults.com/liveworkerb",
];

/** A session as a server's `GetStatus` lists it. */
export interface FeedSession {
  SessionId: string;
  IsActive?: boolean;
  /** "BTH:" then the IBU ids of the session's races, separated by ";". */
  MetaInfo?: string | null;
}

/** The IBU ids of the session's races. */
export function sessionRaces(session: FeedSession): string[] {
  const list = session.MetaInfo?.slice(session.MetaInfo.indexOf(":") + 1) ?? "";
  return list.split(";").filter((id) => id.length > 0);
}

/** A server's address for one of its requests: the session's state, or the change sets after one. */
export const feedURL = {
  status: (server: string) => `${server}/api/SessionRest/GetStatus`,
  session: (server: string, session: string) => `${server}/api/SessionRest/Connect/${encodeURIComponent(session)}`,
  changeSetsAfter: (server: string, session: string) =>
    `${server}/api/SessionRest/GetNewChangeSets/${encodeURIComponent(session)}`,
  hub: (server: string) => `${server}/signalr`,
};

/** A change set in the feed's short form. */
export interface ChangeSet {
  /** The session. */
  S?: string;
  /** Its number in the session, each one more than the last. */
  N?: number;
  /** A `CONTROL` code: a normal change set when absent. */
  C?: number;
  /** The session's instance: another one means the server started the session again. */
  G?: string;
  O?: Operation[];
}

export interface Operation {
  /** An `OPERATION` code. */
  O: number;
  /** The object, or a short key ("$:1f_"). */
  I?: string;
  /** The type of the object created. */
  N?: string;
  /** The `VALUE` type of `V`, or the kind of the object created. */
  T?: number;
  /** The property, or a short key's name. */
  X?: string | number;
  V?: unknown;
}

export const CONTROL = { normal: 1, keepAlive: 3, init: 4 } as const;

const OPERATION = { create: 1, update: 2, dispose: 3, add: 4, remove: 5, reset: 6, shortKey: 7 } as const;

const VALUE = { object: 1, collection: 2, dictionary: 3, string: 12, decimal: 14, keyValue: 17, nullable: 32 } as const;

/** The prefix of a short key, and its escape in a string that starts with it. */
const SHORT_KEY = "$:";

/** The change sets of a text the feed sends, the hub as its requests. */
export async function readChangeSets(text: string): Promise<ChangeSet[]> {
  return splitChangeSets(await decodeFeedText(text));
}

/**
 * A text as the feed sends it: plain after "P" or as is from "{", or compressed (raw deflate,
 * then base64) after "D".
 */
async function decodeFeedText(text: string): Promise<string> {
  if (text.startsWith("P")) return text.slice(1);
  if (!text.startsWith("D")) return text;
  const stream = new Blob([fromBase64(text.slice(1))]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
  return new Response(stream).text();
}

/**
 * The change sets of a text: one ("{…}"), or several, after their count and lengths
 * ("2|180|180|{…}{…}"), in UTF-16 code units like JavaScript's strings.
 */
function splitChangeSets(text: string): ChangeSet[] {
  if (text.startsWith("{")) return [JSON.parse(text) as ChangeSet];
  const fields = text.split("|");
  const count = Number(fields[0]);
  if (!Number.isInteger(count) || count <= 0) return [];
  const lengths = fields.slice(1, count + 1).map(Number);
  let offset = fields.slice(0, count + 1).join("|").length + 1;
  return lengths.map((length) => {
    const changeSet = JSON.parse(text.slice(offset, offset + length)) as ChangeSet;
    offset += length;
    return changeSet;
  });
}

/**
 * The SignalR hub's messages (JSON protocol, https://github.com/dotnet/aspnetcore/blob/main/src/SignalR/docs/specs/HubProtocol.md),
 * each ended by a record separator.
 */
export const signalR = {
  handshake: JSON.stringify({ protocol: "json", version: 1 }) + "\u001e",
  join: (session: string) =>
    JSON.stringify({ type: 1, invocationId: "0", target: "joinGroup", arguments: [session] }) + "\u001e",
  ping: JSON.stringify({ type: 6 }) + "\u001e",
  messages: (data: string): SignalRMessage[] =>
    data
      .split("\u001e")
      .filter((frame) => frame.length > 0)
      .map((frame) => JSON.parse(frame) as SignalRMessage),
};

/**
 * A hub message: 1 invocation (`newChangeSet`), 3 completion of the client's invocation, 6 ping,
 * 7 close; `{}` ends the handshake.
 */
export interface SignalRMessage {
  type?: number;
  invocationId?: string;
  target?: string;
  arguments?: unknown[];
  error?: string;
}

/** A value of the session: a reference to one of its objects, or a plain value. */
type FeedValue = string | number | boolean | null | { ref: string };

interface FeedObject {
  /** Its .NET type, as the feed names it. */
  type: string;
  props: Map<string, FeedValue>;
  /** A collection's items. */
  items: FeedValue[];
  /** A dictionary's entries. */
  entries: Map<string, FeedValue>;
}

/**
 * The objects of a session, as its change sets build them, and as the feed's own client applies
 * them: each object by its id, from the session's root, the first created; each short key the
 * change sets define, for an object's id, its type or a string value.
 */
export class SessionGraph {
  private readonly objects = new Map<string, FeedObject>();
  private readonly shortKeys = new Map<string, string>();
  private rootId: string | undefined;

  apply(changeSet: ChangeSet): void {
    for (const operation of changeSet.O ?? []) this.perform(operation);
  }

  /** The session's root, from which its races are read. */
  get root(): FeedNode | undefined {
    return this.rootId === undefined ? undefined : this.node(this.rootId);
  }

  node(id: string): FeedNode | undefined {
    const object = this.objects.get(id);
    return object && new FeedNode(this, object);
  }

  private perform(operation: Operation): void {
    if (operation.O === OPERATION.shortKey) {
      if (operation.X !== undefined && typeof operation.V === "string")
        this.shortKeys.set(String(operation.X), operation.V);
      return;
    }
    const id = this.resolve(operation.I);
    if (id === undefined) return;
    if (operation.O === OPERATION.create) {
      this.objects.set(id, { type: this.resolve(operation.N) ?? "", props: new Map(), items: [], entries: new Map() });
      this.rootId ??= id;
      return;
    }
    if (operation.O === OPERATION.dispose) {
      this.objects.delete(id);
      return;
    }
    const object = this.objects.get(id);
    if (!object) return;
    switch (operation.O) {
      case OPERATION.update:
        if (operation.X !== undefined) object.props.set(String(operation.X), this.value(operation.T, operation.V));
        break;
      case OPERATION.add:
      case OPERATION.remove: {
        const add = operation.O === OPERATION.add;
        if (((operation.T ?? 0) & ~VALUE.nullable) === VALUE.keyValue) {
          const pair = this.keyValue(operation.V);
          if (!pair) break;
          if (add) object.entries.set(pair.key, pair.value);
          else object.entries.delete(pair.key);
        } else {
          const value = this.value(operation.T, operation.V);
          if (add) object.items.push(value);
          else {
            const index = object.items.findIndex((item) => sameValue(item, value));
            if (index >= 0) object.items.splice(index, 1);
          }
        }
        break;
      }
      case OPERATION.reset:
        object.items = [];
        object.entries.clear();
        break;
    }
  }

  /** An id or a type, through its short key if it is one. */
  private resolve(value: unknown): string | undefined {
    if (typeof value !== "string") return undefined;
    return this.shortKeys.get(value) ?? value;
  }

  private value(type: number | undefined, raw: unknown): FeedValue {
    if (raw === null || raw === undefined) return null;
    const base = (type ?? 0) & ~VALUE.nullable;
    if (base === VALUE.object || base === VALUE.collection || base === VALUE.dictionary) {
      return typeof raw === "string" ? { ref: this.shortKeys.get(raw) ?? raw } : null;
    }
    if (typeof raw === "string") {
      if (base === VALUE.decimal) return Number.parseFloat(raw.replaceAll(",", "."));
      if (!raw.startsWith(SHORT_KEY)) return raw;
      // A string that starts like a short key has it doubled.
      return raw.startsWith(SHORT_KEY + SHORT_KEY) ? raw.slice(SHORT_KEY.length) : this.resolve(raw)!;
    }
    return typeof raw === "number" || typeof raw === "boolean" ? raw : null;
  }

  /** A dictionary's entry, sent as JSON: its key and value, each with its type. */
  private keyValue(raw: unknown): { key: string; value: FeedValue } | undefined {
    if (typeof raw !== "string") return undefined;
    const pair = JSON.parse(raw) as { KT?: number; KV?: unknown; VT?: number; VV?: unknown };
    const key = this.value(pair.KT, pair.KV);
    if (key === null || typeof key === "object") return undefined;
    return { key: String(key), value: this.value(pair.VT, pair.VV) };
  }
}

function sameValue(one: FeedValue, other: FeedValue): boolean {
  if (one && other && typeof one === "object" && typeof other === "object") return one.ref === other.ref;
  return one === other;
}

/** One object of the session, to read its properties and follow its references. */
export class FeedNode {
  constructor(
    private readonly graph: SessionGraph,
    private readonly object: FeedObject,
  ) {}

  get type(): string {
    return this.object.type;
  }

  /** The object a property refers to. */
  node(name: string): FeedNode | undefined {
    return this.follow(this.object.props.get(name));
  }

  /** The id of the object a property refers to. */
  ref(name: string): string | undefined {
    const value = this.object.props.get(name);
    return value && typeof value === "object" ? value.ref : undefined;
  }

  string(name: string): string | undefined {
    const value = this.object.props.get(name);
    return typeof value === "string" ? value : undefined;
  }

  number(name: string): number | undefined {
    const value = this.object.props.get(name);
    return typeof value === "number" ? value : undefined;
  }

  boolean(name: string): boolean | undefined {
    const value = this.object.props.get(name);
    return typeof value === "boolean" ? value : undefined;
  }

  /** A dictionary's entry. */
  entry(key: string): FeedNode | undefined {
    return this.follow(this.object.entries.get(key));
  }

  /** A dictionary's entry that is a string. */
  entryString(key: string): string | undefined {
    const value = this.object.entries.get(key);
    return typeof value === "string" ? value : undefined;
  }

  /** A dictionary's objects, with their keys. */
  entries(): [string, FeedNode][] {
    return [...this.object.entries].flatMap(([key, value]) => {
      const node = this.follow(value);
      return node ? [[key, node] as [string, FeedNode]] : [];
    });
  }

  /** A collection's objects. */
  items(): FeedNode[] {
    return this.object.items.flatMap((value) => this.follow(value) ?? []);
  }

  isSame(id: string | undefined): boolean {
    return id !== undefined && this.graph.node(id)?.object === this.object;
  }

  /**
   * The object's type, properties, entries and items, followed `depth` objects deep, for the
   * logs: to learn a form of the feed not read yet. Past the depth, an object is its type.
   */
  outline(depth: number): unknown {
    const show = (value: FeedValue): unknown => {
      if (!value || typeof value !== "object") return value;
      const node = this.graph.node(value.ref);
      return depth > 0 ? node?.outline(depth - 1) : node && shortType(node.type);
    };
    const { props, entries, items } = this.object;
    return {
      type: shortType(this.object.type),
      ...(props.size > 0 ? { props: Object.fromEntries([...props].map(([name, value]) => [name, show(value)])) } : {}),
      ...(entries.size > 0
        ? {
            entries: Object.fromEntries(
              [...entries].map(([key, value], index) => [key, index < 3 ? show(value) : "…"]),
            ),
          }
        : {}),
      ...(items.length > 0 ? { items: items.slice(0, 2).map(show), count: items.length } : {}),
    };
  }

  private follow(value: FeedValue | undefined): FeedNode | undefined {
    return value && typeof value === "object" ? this.graph.node(value.ref) : undefined;
  }
}

/**
 * A .NET type without its namespace, its assembly nor its type arguments:
 * "Siwidata.Sessions.Model.Starter, …" is "Starter", and
 * "Siwidata.ObjectServer.RealTimeObservableDictionary`2[[System.String, …],[…]], …" is
 * "RealTimeObservableDictionary".
 */
function shortType(type: string): string {
  return type.split(/[[,]/)[0]!.split(".").at(-1)!.replace(/`\d+$/, "");
}

/** The feed's times of day and race times are in microseconds. */
const MICROSECONDS_PER_MS = 1000;

/**
 * The race `raceId`, its IBU id, as the session tells it: its timing points the IBU ranks, and
 * each starter's passings there and shootings, shot by shot. `undefined` when the session has no
 * such race or has neither its points nor its starters yet, for its results to tell it meanwhile,
 * and for a relay, whose legs the feed's form for is still to be seen.
 */
export function raceUpdate(graph: SessionGraph, raceId: string): LiveUpdate | undefined {
  const unit = raceUnit(graph, raceId);
  if (!unit || (unit.node("BTH")?.number("NrLegs") ?? 0) > 0) return undefined;
  const data = byDisplayOrder(unit.node("UnitData")?.entries() ?? []);
  const points = pointsOf(data);
  const shootings = data.filter(([, node]) => isShootingData(node)).map(([code]) => code);
  const intervalStart = unit.node("UnitTiming")?.node("StartMode")?.string("Code") === "I";
  const starters = (unit.node("Starters")?.entries() ?? []).map(([, starter]) => starter);
  if (points.length === 0 || starters.length === 0) return undefined;
  starters.sort((one, other) => (one.number("StartOrder") ?? 0) - (other.number("StartOrder") ?? 0));
  return {
    points,
    athletes: starters.flatMap((starter) => {
      const athlete = athleteOf(starter, points, shootings, intervalStart);
      return athlete ? [athlete] : [];
    }),
  };
}

/** The race's unit in the session: the one whose IBU id is `raceId`. */
export function raceUnit(graph: SessionGraph, raceId: string): FeedNode | undefined {
  const units = graph.root?.node("RaceSession")?.node("Units")?.entries() ?? [];
  return units
    .map(([, unit]) => unit)
    .find((unit) => unit.string("UnitType") === "U" && unit.node("BTH")?.string("IBURaceId") === raceId);
}

function byDisplayOrder(entries: [string, FeedNode][]): [string, FeedNode][] {
  return entries.toSorted(
    ([, one], [, other]) => (one.number("DisplayOrder") ?? 0) - (other.number("DisplayOrder") ?? 0),
  );
}

const isShootingData = (node: FeedNode) => node.number("ShootingNr") !== undefined;

/**
 * The points the IBU ranks (`IntermediateNr`), in race order, each at its distance from the start
 * when the feed gives it: the last is the finish, one after a shooting is its way out past the
 * penalty loop, which the IBU's "Shooting 1" ranks, and the others are splits on the course. The
 * range's entrance and exit, which it doesn't rank, are left out.
 */
function pointsOf(data: [string, FeedNode][]): LivePoint[] {
  const ranked: { code: string; node: FeedNode; shootingsBefore: number }[] = [];
  let shootingsBefore = 0;
  for (const [code, node] of data) {
    if (isShootingData(node)) shootingsBefore += 1;
    if (node.number("IntermediateNr") !== undefined && node.boolean("IsNullPassing") !== true) {
      ranked.push({ code, node, shootingsBefore });
    }
  }
  return ranked.map(({ code, node, shootingsBefore }, index): LivePoint => {
    const meters = node.number("MetersFromStart");
    const km = meters === undefined ? {} : { km: meters / 1000 };
    if (index === ranked.length - 1) return { id: code, kind: "finish", ...km };
    if (node.boolean("IsAfterShooting")) return { id: code, kind: "shooting", shooting: shootingsBefore, ...km };
    return { id: code, kind: "split", ...km };
  });
}

function athleteOf(
  starter: FeedNode,
  points: LivePoint[],
  shootingCodes: string[],
  intervalStart: boolean,
): LiveAthlete | undefined {
  const bib = starter.string("Bib");
  if (!bib) return undefined;
  const competitor = starter.node("Competitor");
  const names = competitor?.node("Names");
  const family = competitor?.string("FamilyName");
  const given = competitor?.string("GivenName");
  // As the results write it, with one initial ("KNOTTEN K." for Karoline Offigstad), where the feed's `INITIAL` has each.
  const initial = given?.codePointAt(0);
  const ibuId = competitor?.string("IFId") ?? competitor?.string("Code");
  const nation = competitor?.node("Nationality")?.string("Code");
  const raceData = starter.node("RaceData");
  const start = intervalStart ? raceData?.entry("START")?.number("ScheduledStartTime") : undefined;
  const irm = starter.node("RankingRow")?.string("IRM");
  return {
    bib,
    ...(ibuId ? { ibuId } : {}),
    name: names?.entryString("REPORTING") ?? [family, given].filter(Boolean).join(" "),
    ...(family && initial !== undefined ? { shortName: `${family} ${String.fromCodePoint(initial)}.` } : {}),
    ...(nation ? { nation } : {}),
    ...(start === undefined ? {} : { start: Math.round(start / MICROSECONDS_PER_MS) }),
    ...(irm ? { irm } : {}),
    passings: points.flatMap((point) => {
      const passing = raceData && passingOf(raceData.entry(point.id), point);
      return passing ? [passing] : [];
    }),
    shootings: raceData ? shootingsOf(raceData, shootingCodes, starter.node("BTH")?.ref("ActiveShooting")) : [],
  };
}

/** The starter's passing at a point, once timed and ranked there. */
function passingOf(data: FeedNode | undefined, point: LivePoint): LivePassing | undefined {
  const time = data?.number("NetTime");
  const row = data?.node("RankingRow");
  const rank = Number.parseInt(row?.string("Rank") ?? "", 10);
  if (time === undefined || Number.isNaN(rank)) return undefined;
  const behind = parseRaceTime(row?.string("Behind")) ?? (rank === 1 ? 0 : undefined);
  if (behind === undefined) return undefined;
  return { point: point.id, time: Math.round(time / MICROSECONDS_PER_MS), rank, behind };
}

/**
 * The starter's shootings begun, in order, up to the first not begun: the one on the range
 * (`ActiveShooting`) is under way.
 */
function shootingsOf(raceData: FeedNode, codes: string[], active: string | undefined): LiveShooting[] {
  const shootings: LiveShooting[] = [];
  for (const code of codes) {
    const data = raceData.entry(code);
    if (!data) break;
    const onRange = data.isSame(active) || data.boolean("IsShooting") === true;
    const shots = (data.node("Shots")?.items() ?? [])
      .toSorted((one, other) => (one.number("ShotNr") ?? 0) - (other.number("ShotNr") ?? 0))
      .map((shot) => shot.boolean("Hit") === true);
    if (!onRange && shots.length === 0 && data.number("ArrivalTime") === undefined) break;
    shootings.push(shootingOf(data, shots, !onRange));
  }
  return shootings;
}

/**
 * A shooting: its lane, its shots, none yet on arriving, and the targets from left to right,
 * which `Target` gives as the number of the shot that hit each one, "0" for one standing
 * ("12305"); its penalties, final once done, the misses so far until then; and when the athlete
 * reached the range, then left it, in the feed's times of day.
 */
function shootingOf(data: FeedNode, shots: boolean[], done: boolean): LiveShooting {
  const lane = data.number("LaneNr");
  const target = data.string("Target");
  const targets = target && /^\d{5}$/.test(target) ? target.split("").map((shot) => shot !== "0") : undefined;
  const misses = shots.filter((hit) => !hit).length;
  const penalties = done ? (data.number("Penalties") ?? data.number("MissedShots") ?? misses) : misses;
  const arrival = data.number("ArrivalTime");
  const departure = data.number("DepartureTime");
  return {
    ...(lane === undefined ? {} : { lane }),
    shots,
    ...(targets ? { targets } : {}),
    penalties,
    done,
    ...(arrival === undefined ? {} : { arrival: Math.round(arrival / MICROSECONDS_PER_MS) }),
    ...(departure === undefined ? {} : { departure: Math.round(departure / MICROSECONDS_PER_MS) }),
  };
}
