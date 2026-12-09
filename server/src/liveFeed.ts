import { DurableObject } from "cloudflare:workers";
import { parseIBUDate, type RaceSnapshot } from "./ibu";
import {
  CONTROL,
  decodeFeedText,
  feedURL,
  LIVE_FEED_SERVERS,
  raceUnit,
  raceUpdate,
  SessionGraph,
  sessionRaces,
  signalR,
  splitChangeSets,
  type ChangeSet,
  type FeedSession,
  type SignalRMessage,
} from "./ibuFeed";
import type { LiveUpdate } from "./liveRace";
import type { SubrequestBudget } from "./subrequests";

/** A race is followed from this long before its start, so that its first passings are there. */
export const FEED_LEAD_MS = 10 * 60_000;
/** At most this long after its start, should the calendar never tell that the race is over. */
export const FEED_SPAN_MS = 4 * 60 * 60_000;
/** How long the object keeps the feed once no cron run follows it: three runs missed. */
export const FOLLOW_MS = 3 * 60_000;
/** The hub sends a keep-alive every 5 s: a connection silent this long is dead. */
const SILENCE_MS = 30_000;
/** The hub drops a client silent for 30 s, SignalR's default: a ping every 15 s. */
const PING_MS = 15_000;
/** The change sets of this long go to the races together, at most one update a second. */
export const PUBLISH_MS = 1_000;
/** The session's state is a few megabytes: read in 10 s from Paris, on 2026-12-09. */
const SESSION_TIMEOUT_MS = 60_000;
const REQUEST_TIMEOUT_MS = 15_000;

/** Whether a race of the calendar is followed in the feed: from shortly before its start until it is over. */
export function isFeedDue(race: RaceSnapshot, now: number): boolean {
  if (race.status !== "scheduled" && race.status !== "live") return false;
  const start = parseIBUDate(race.startTime);
  return now >= start - FEED_LEAD_MS && now < start + FEED_SPAN_MS;
}

/**
 * Has each race due (`isFeedDue`) followed in the feed by its session's object, which each cron
 * run calls, on the server whose `GetStatus` lists the session with the race: the first that
 * does, a subrequest each. A server that fails only costs this run.
 */
export async function followLiveFeeds(
  env: Env,
  races: RaceSnapshot[],
  now: number,
  budget: SubrequestBudget,
): Promise<void> {
  let due = races.filter((race) => isFeedDue(race, now)).map((race) => race.id);
  const follows: Promise<void>[] = [];
  for (const server of LIVE_FEED_SERVERS) {
    if (due.length === 0 || !budget.take()) break;
    let sessions: FeedSession[];
    try {
      const response = await fetch(feedURL.status(server), {
        signal: budget.signal() ?? AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      });
      if (!response.ok) throw new Error(`answered ${response.status}`);
      sessions = ((await response.json()) as { Sessions?: FeedSession[] }).Sessions ?? [];
    } catch (error) {
      console.warn("Live feed status unavailable", server, String(error));
      continue;
    }
    for (const session of sessions) {
      const followed = session.IsActive === false ? [] : sessionRaces(session).filter((id) => due.includes(id));
      if (followed.length === 0) continue;
      due = due.filter((id) => !followed.includes(id));
      follows.push(env.LIVE_FEED.getByName(session.SessionId).follow(server, followed, now));
    }
  }
  for (const outcome of await Promise.allSettled(follows)) {
    if (outcome.status === "rejected") console.error("Live feed follow failed", String(outcome.reason));
  }
}

/**
 * One session of the IBU's live feed (src/ibuFeed.ts), named after it (`getByName(sessionId)`):
 * it reads the session and keeps its objects in memory, as the hub's change sets change them, and
 * hands each followed race's object (`LiveRace`) what changed in the race. The hub's messages only
 * change the objects; the races' updates and the reads of change sets missed go from the object's
 * alarm, set a second after a change, an invocation with subrequests of its own
 * (https://developers.cloudflare.com/workers/platform/limits/#subrequests), and a row written
 * (https://developers.cloudflare.com/durable-objects/platform/pricing/): the object stores
 * nothing else. Its outbound socket can't hibernate, and keeps the object in memory, billed,
 * until no cron run followed it for `FOLLOW_MS`
 * (https://developers.cloudflare.com/durable-objects/best-practices/websockets/). An object
 * evicted from memory loses the feed: the next cron run connects again.
 */
export class LiveFeed extends DurableObject<Env> {
  private feed: FeedConnection | undefined;
  /** Lets the feed go once no cron run followed it for `FOLLOW_MS`. */
  private release: ReturnType<typeof setTimeout> | undefined;
  /** Whether the alarm is set, for a change that waits. */
  private alarmSet = false;

  /**
   * Follows `races` in the session on `server`, as a cron run at `now` asks: connects unless the
   * connection lives, and otherwise hands each race what it is, which tells it the feed lives.
   */
  async follow(server: string, races: string[], now: number): Promise<void> {
    if (this.feed?.server === server && this.feed.isAlive(Date.now())) {
      this.feed.races = races;
      await this.publish(true);
    } else {
      this.feed?.close();
      const feed = new FeedConnection(this.ctx.id.name ?? "", server, races, () => this.wake());
      this.feed = feed;
      this.ctx.waitUntil(feed.start());
    }
    clearTimeout(this.release);
    this.release = setTimeout(() => this.letGo(), now + FOLLOW_MS - Date.now());
  }

  /** Reads the change sets missed and hands the races what changed, again a second later should more wait. */
  override async alarm(): Promise<void> {
    this.alarmSet = false;
    const feed = this.feed;
    if (!feed) return;
    await feed.catchUp();
    await this.publish(false);
    if (feed.waiting) this.wake();
  }

  private letGo(): void {
    this.feed?.close();
    this.feed = undefined;
  }

  /** A change set, or a gap before one: the alarm goes off within a second. */
  private wake(): void {
    if (this.alarmSet) return;
    this.alarmSet = true;
    this.ctx.waitUntil(this.ctx.storage.setAlarm(Date.now() + PUBLISH_MS));
  }

  /**
   * Hands each followed race what changed in it, or nothing but that the feed lives
   * (`heartbeat`), which keeps the race's results from replacing it. A failure waits for the
   * next change, or the next cron run.
   */
  private async publish(heartbeat: boolean): Promise<void> {
    for (const { raceId, update, given } of this.feed?.changes(heartbeat) ?? []) {
      try {
        await this.env.LIVE_RACE.getByName(raceId).update(update, "feed");
        given();
      } catch (error) {
        console.error("Live race update failed", raceId, String(error));
      }
    }
  }
}

/**
 * One connection to a session: the hub's socket, and the session's objects once read. The change
 * sets apply in their order, each once: those the hub sends before the session is read wait for
 * it, and a gap waits for the alarm to read the change sets missed (`catchUp`).
 */
class FeedConnection {
  races: string[];
  /** Whether the races wait for a change, or the change sets missed for a read. */
  waiting = false;
  private graph: SessionGraph | undefined;
  private socket: WebSocket | undefined;
  private last = -1;
  private guid: string | undefined;
  private pending: ChangeSet[] = [];
  private behind = false;
  private joined = false;
  private loading = true;
  private closed = false;
  private heardAt = Date.now();
  private ping: ReturnType<typeof setInterval> | undefined;
  private queue: Promise<void> = Promise.resolve();
  /** What each race was last handed: its points, and each athlete, by bib, as JSON. */
  private readonly given = new Map<string, { points?: string; athletes: Map<string, string> }>();
  private readonly described = new Set<string>();

  constructor(
    readonly session: string,
    readonly server: string,
    races: string[],
    private readonly wake: () => void,
  ) {
    this.races = races;
  }

  /** Alive until closed, and while the keep-alives come. */
  isAlive(now: number): boolean {
    return !this.closed && (this.loading || now - this.heardAt < SILENCE_MS);
  }

  /** Joins the session's group on the hub, then reads the session, which the change sets sent meanwhile follow. */
  async start(): Promise<void> {
    try {
      const upgrade = await fetch(feedURL.hub(this.server), {
        headers: { upgrade: "websocket" },
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      });
      const socket = upgrade.webSocket;
      if (!socket) throw new Error(`the hub answered ${upgrade.status}`);
      socket.accept();
      this.socket = socket;
      if (this.closed) {
        this.socket.close(1000, "Session no longer followed");
        return;
      }
      socket.addEventListener("message", (event) => {
        if (typeof event.data === "string") this.receive(event.data);
      });
      socket.addEventListener("close", () => this.close());
      socket.addEventListener("error", () => this.close());
      this.send(signalR.handshake);
      this.ping = setInterval(() => this.send(signalR.ping), PING_MS);

      const response = await fetch(feedURL.session(this.server, this.session), {
        signal: AbortSignal.timeout(SESSION_TIMEOUT_MS),
      });
      if (!response.ok) throw new Error(`the session answered ${response.status}`);
      const [state] = splitChangeSets(await decodeFeedText(await response.text()));
      if (state?.N === undefined) throw new Error("the session came without its state");
      // The change sets received so far wait in `pending`.
      await this.queue;
      if (this.closed) return;
      this.graph = new SessionGraph();
      this.graph.apply(state);
      this.last = state.N;
      this.guid = state.G;
      this.loading = false;
      this.drain();
      this.changed();
    } catch (error) {
      console.error("Live feed unavailable", this.session, String(error));
      this.close();
    }
  }

  close(): void {
    if (this.closed) return;
    this.closed = true;
    this.loading = false;
    clearInterval(this.ping);
    try {
      this.socket?.close(1000, "Session no longer followed");
    } catch {
      // Already closed.
    }
  }

  /**
   * Reads the change sets after the last applied, when a gap or a keep-alive showed some missed.
   * A failure waits for the next keep-alive.
   */
  async catchUp(): Promise<void> {
    if (!this.behind || !this.graph || this.closed) return;
    this.behind = false;
    try {
      const response = await fetch(feedURL.changeSetsAfter(this.server, this.session), {
        method: "POST",
        headers: { "content-type": "application/json; charset=utf-8" },
        body: JSON.stringify({ LastChangeSetId: this.last, Guid: this.guid }),
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      });
      if (!response.ok) throw new Error(`answered ${response.status}`);
      for (const changeSet of splitChangeSets(await decodeFeedText(await response.text()))) this.take(changeSet);
    } catch (error) {
      console.warn("Live feed change sets missed unavailable", this.session, String(error));
    }
  }

  /**
   * What changed in each race since it was last handed, with `given` to call once handed: its
   * points if they changed, and the athletes who did. With `heartbeat`, a race unchanged is
   * handed nothing, which tells it the feed lives.
   */
  changes(heartbeat: boolean): { raceId: string; update: LiveUpdate; given: () => void }[] {
    const graph = this.graph;
    if (!graph) return [];
    this.waiting = false;
    this.describeRelays(graph);
    return this.races.flatMap((raceId) => {
      const update = raceUpdate(graph, raceId);
      if (!update) return [];
      const given = this.given.get(raceId) ?? { athletes: new Map<string, string>() };
      const points = JSON.stringify(update.points);
      const athletes = update.athletes.map((athlete) => ({ athlete, json: JSON.stringify(athlete) }));
      const changed = athletes.filter(({ athlete, json }) => given.athletes.get(athlete.bib) !== json);
      const newPoints = given.points !== points;
      if (!newPoints && changed.length === 0 && !heartbeat) return [];
      return [
        {
          raceId,
          update: { ...(newPoints ? { points: update.points } : {}), athletes: changed.map(({ athlete }) => athlete) },
          given: () => {
            given.points = points;
            for (const { athlete, json } of changed) given.athletes.set(athlete.bib, json);
            this.given.set(raceId, given);
          },
        },
      ];
    });
  }

  private receive(data: string): void {
    this.heardAt = Date.now();
    let messages: SignalRMessage[];
    try {
      messages = signalR.messages(data);
    } catch (error) {
      console.warn("Live feed message unreadable", this.session, String(error));
      return;
    }
    for (const message of messages) {
      if (!this.joined) {
        // The first message ends the handshake.
        this.joined = true;
        if (message.error) {
          console.error("Live feed hub refused the handshake", this.session, message.error);
          this.close();
          return;
        }
        this.send(signalR.join(this.session));
        continue;
      }
      if (message.type === 7) {
        console.warn("Live feed hub closed the connection", this.session, message.error);
        this.close();
        return;
      }
      if (message.type !== 1 || message.target !== "newChangeSet") continue;
      for (const argument of message.arguments ?? []) {
        if (typeof argument === "string") this.enqueue(argument);
      }
    }
  }

  /** Decodes a text of the hub's, after those before it. */
  private enqueue(text: string): void {
    this.queue = this.queue
      .then(async () => {
        for (const changeSet of splitChangeSets(await decodeFeedText(text))) this.take(changeSet);
      })
      .catch((error: unknown) => console.warn("Live feed change set unreadable", this.session, String(error)));
  }

  /** A change set of the session: applied in turn, kept until then; a keep-alive tells of those missed. */
  private take(changeSet: ChangeSet): void {
    if (this.closed || (changeSet.S !== undefined && changeSet.S !== this.session)) return;
    if (this.guid !== undefined && changeSet.G !== undefined && changeSet.G !== this.guid) {
      // The server started the session again: the next cron run reads it again.
      console.warn("Live feed session started again", this.session);
      this.close();
      return;
    }
    const number = changeSet.N;
    if (number === undefined) return;
    if (changeSet.C === CONTROL.keepAlive) {
      if (this.graph && number > this.last) this.fallBehind();
      return;
    }
    if (changeSet.C !== undefined && changeSet.C !== CONTROL.normal) return;
    if (number > this.last && !this.pending.some((other) => other.N === number)) this.pending.push(changeSet);
    if (this.graph) this.drain();
  }

  /** Applies the change sets that come next, in order; a gap before the others calls for those missed. */
  private drain(): void {
    const graph = this.graph!;
    this.pending.sort((one, other) => (one.N ?? 0) - (other.N ?? 0));
    let applied = false;
    while (this.pending.length > 0 && (this.pending[0]!.N ?? 0) <= this.last + 1) {
      const changeSet = this.pending.shift()!;
      if ((changeSet.N ?? 0) <= this.last) continue;
      graph.apply(changeSet);
      this.last = changeSet.N!;
      applied = true;
    }
    if (this.pending.length > 0) this.fallBehind();
    if (applied) this.changed();
  }

  private changed(): void {
    this.waiting = true;
    this.wake();
  }

  private fallBehind(): void {
    this.behind = true;
    this.waiting = true;
    this.wake();
  }

  private send(text: string): void {
    try {
      this.socket?.send(text);
    } catch {
      this.close();
    }
  }

  /**
   * Logs the form of a relay the feed has, once: its legs are not read yet (`raceUpdate`), and
   * its results stand for it until they are.
   */
  private describeRelays(graph: SessionGraph): void {
    for (const raceId of this.races) {
      const unit = raceUnit(graph, raceId);
      if (!unit || (unit.node("BTH")?.number("NrLegs") ?? 0) === 0 || this.described.has(raceId)) continue;
      this.described.add(raceId);
      const starter = unit.node("Starters")?.entries()[0]?.[1];
      const outline = { data: unit.node("UnitData")?.outline(1), starter: starter?.outline(3) };
      console.log("Relay in the live feed, not followed yet", raceId, JSON.stringify(outline).slice(0, 60_000));
    }
  }
}
