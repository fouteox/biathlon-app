import { ENVIRONMENTS, type APNsEnvironment } from "./apns";
import { parseIBUDate, raceStatus, type IBUCompetition, type RaceSnapshot, type RaceStatus } from "./ibu";
import type { LiveShooting } from "./liveRace";
import type { ProviderTokens, ProviderTokenSet } from "./providerTokens";

/**
 * One Live Activity per race, updated through an APNs broadcast channel: one request
 * per update reaches every subscriber, whatever their number (Apple, WWDC24 session
 * 10069). Each race's Durable Object (`RaceActivity`, raceActivity.ts) opens a channel
 * per APNs environment while the race is upcoming, publishes each change of its state,
 * then ends the activity and deletes the channel at APNs a while after the race is over
 * (channels are limited to 10,000).
 */

/** `Results?RaceId=`: the race and its rows. */
export interface IBUResults {
  /** Whether `Results` is the published start list, before the race. */
  IsStartList?: boolean | null;
  Competition?: IBUCompetition | null;
  Results?: IBUResultRow[] | null;
}

export interface IBUResultRow {
  /** An athlete's row, not a team's. */
  IBUId?: string | null;
  IsTeam?: boolean | null;
  Name?: string | null;
  ShortName?: string | null;
  Nat?: string | null;
  /** A relay's legs share their team's. */
  Bib?: string | number | null;
  Rank?: string | number | null;
  IRM?: string | null;
  /** Each shooting's penalties ("0+1+0+0"); in a relay, penalties and spare rounds by position ("0+5 0+3"). */
  Shootings?: string | null;
  TotalTime?: string | null;
  Behind?: string | null;
  /** An interval start's, absent from a pursuit's or a relay's rows. */
  StartTime?: string | null;
}

/**
 * The Live Activity's `content-state`, decoded on the device into `RaceLiveState`
 * (BiathlonKit) with the default `Codable` strategies: same keys, and dates in
 * seconds since 2001-01-01. Checked against the shared `live-activity.json` fixture.
 */
export interface LiveState extends LiveContent {
  phase: RaceStatus;
  startTime: number;
}

/**
 * What the activity shows of the race itself: the leaders from its results, or from the race as
 * it is run, with where they are and who last left the range (`activityOf`, liveRace.ts).
 */
export interface LiveContent {
  leaders: Leader[];
  /** The point the leaders are timed at, before the finish; absent at the finish and from the results. */
  point?: ActivityPoint;
  /** The last shooting someone left in the first places at its way out; absent from the results. */
  rangeExit?: RangeExit;
}

export interface ActivityPoint {
  kind: "split" | "shooting";
  /** Its number among the race's points of its kind, from 1, as the app names it. */
  number: number;
  /** Its distance from the start, in kilometres. */
  km?: number;
}

export interface RangeExit {
  /** The shooting's number in the race, from 1. */
  number: number;
  name: string;
  nation?: string;
  /** Without its times on the range, which the activity doesn't show: an ActivityKit push carries at most 4 KB. */
  shooting: Omit<LiveShooting, "arrival" | "departure">;
  /** The rank at the way out of the range. */
  rank: number;
  /** The gap to the first there, as the IBU writes it ("+8.4"); absent for the first. */
  behind?: string;
}

export interface Leader {
  rank: string;
  name: string;
  nation?: string;
  /** The leader's time, then each follower's gap to them. */
  result?: string;
}

export const LEADER_COUNT = 3;

/**
 * The broadcast's `relevance-score`, which `RaceLiveState.relevanceScore` (BiathlonKit) gives
 * the app's own updates: with several races followed, the Dynamic Island shows the live
 * one rather than the first activity started. Upcoming races rank alike: their activities
 * only show from 30 minutes before the start, and races are farther apart. Between 0 and 1:
 * Apple takes any value for a Live Activity, only their order counts, but the Push
 * Notifications Console rejects one above 1, the range of other notifications. Checked
 * against the shared `live-activity.json` fixture.
 */
export function relevanceScore(state: LiveState): number {
  return RELEVANCE_SCORES[state.phase];
}

const RELEVANCE_SCORES: Record<RaceStatus, number> = { live: 1, scheduled: 0.5, finished: 0, cancelled: 0 };

/**
 * The `apns-priority` of a broadcast that replaces `published` with `next`: 10, delivered at once
 * but counted in the hourly budget of an app's Live Activity updates, for what people follow the
 * race for: a new phase or start time, a new first, the leaders at a new point, someone else
 * leaving the range in the first places. 5 for the rest, which the system delivers as the
 * device's power allows, outside the budget (Apple, "Starting and updating Live Activities with
 * ActivityKit push notifications").
 */
export function broadcastPriority(published: LiveState, next: LiveState): 5 | 10 {
  const first = (state: LiveState) => state.leaders[0] && [state.leaders[0].name, state.leaders[0].nation];
  const point = (state: LiveState) => state.point && [state.point.kind, state.point.number];
  const exit = (state: LiveState) =>
    state.rangeExit && [state.rangeExit.number, state.rangeExit.name, state.rangeExit.nation];
  const changed = (identity: (state: LiveState) => unknown) =>
    JSON.stringify(identity(published)) !== JSON.stringify(identity(next));
  return published.phase !== next.phase ||
    published.startTime !== next.startTime ||
    changed(first) ||
    changed(point) ||
    changed(exit)
    ? 10
    : 5;
}

/** `state` showing `content` instead of what it showed of the race. */
export function withContent(state: LiveState, content: LiveContent): LiveState {
  return { phase: state.phase, startTime: state.startTime, ...content };
}
/** Seconds between the UNIX epoch and the reference date of Foundation's `Date`. */
const REFERENCE_DATE_S = 978_307_200;
/**
 * How long after its race's start an activity can be on screen: a Live Activity lasts at most
 * 8 hours, then stays on the Lock Screen for up to 4 more (ActivityKit, "Displaying live data
 * with Live Activities"). A race followed no longer gets one past it.
 */
export const ACTIVITY_LIFETIME_MS = 12 * 60 * 60_000;

/**
 * Deletes the channels deleted at APNs whose activity ended longer ago than an activity can
 * stay on screen (`ACTIVITY_LIFETIME_MS`): until then, `channelFor` tells the app it ended.
 */
export async function pruneChannels(db: D1Database, now: number): Promise<void> {
  await db
    .prepare("DELETE FROM live_channels WHERE ended_at < ?1 AND deleted_at IS NOT NULL")
    .bind(now - ACTIVITY_LIFETIME_MS)
    .run();
}

/** The state the app shows, from a race's results; `undefined` without a `Competition` block. */
export function liveState(results: IBUResults): LiveState | undefined {
  const competition = results.Competition;
  if (!competition) return undefined;
  const rows = results.Results ?? [];
  const teams = rows.filter((row) => row.IsTeam);
  const ranked = (teams.length > 0 ? teams : rows).filter((row) => !row.IRM && row.Rank != null).slice(0, LEADER_COUNT);
  return {
    phase: raceStatus(competition),
    startTime: referenceSeconds(competition.StartTime),
    leaders: ranked.map((row, index) => {
      // Absent rather than null, like Swift's synthesized `Codable`.
      const leader: Leader = { rank: String(row.Rank), name: row.ShortName ?? row.Name ?? "" };
      if (row.Nat) leader.nation = row.Nat;
      const result = index === 0 ? row.TotalTime : row.Behind;
      if (result) leader.result = result;
      return leader;
    }),
  };
}

/** What the calendar tells of a race: everything but what the activity shows of the race itself. */
export type CalendarFields = Pick<LiveState, "phase" | "startTime">;

export function calendarFields(race: RaceSnapshot): CalendarFields {
  return { phase: race.status, startTime: referenceSeconds(race.startTime) };
}

function referenceSeconds(time: string): number {
  return parseIBUDate(time) / 1000 - REFERENCE_DATE_S;
}

/** UNIX milliseconds of a `startTime` in seconds since 2001-01-01. */
export function referenceMs(seconds: number): number {
  return (seconds + REFERENCE_DATE_S) * 1000;
}

export function isFollowable(race: RaceSnapshot | undefined): race is RaceSnapshot {
  return race?.status === "scheduled" || race?.status === "live";
}

/** The `timestamp` of an ActivityKit push, in seconds since 1970, from a time in milliseconds. */
export function broadcastTimestamp(ms: number): number {
  return Math.floor(ms / 1000);
}

/**
 * The `dismissal-date` of an activity ended at `endedAt` (milliseconds), in seconds since 1970
 * like `timestamp`: the Lock Screen keeps the final state 30 minutes, within the HIG's
 * "15 to 30 minutes is adequate", instead of the default four hours. Every send of the end
 * carries the same date, so a device offline until later removes the activity at once.
 */
export function dismissalDate(endedAt: number): number {
  return broadcastTimestamp(endedAt + DISMISSAL_DELAY_MS);
}

const DISMISSAL_DELAY_MS = 30 * 60_000;

/**
 * Hands each race the calendar lists to its Durable Object (`RaceActivity`), all at once, with
 * the run's APNs provider tokens: objects signing their own at once would renew them more often
 * than the 20 minutes APNs accepts. A race whose update fails is logged, and tried again by its
 * object's alarm.
 */
export async function syncLiveActivities(
  env: Env,
  races: RaceSnapshot[],
  now: number,
  tokens: ProviderTokens,
): Promise<void> {
  if (races.length === 0) return;
  const providerTokens = await givenTokens(tokens);
  const updates = await Promise.allSettled(
    races.map((race) => env.RACE_ACTIVITY.getByName(race.id).sync(race, now, providerTokens)),
  );
  updates.forEach((update, index) => {
    if (update.status === "rejected")
      console.error("Live Activity update failed", races[index]!.id, String(update.reason));
  });
}

/**
 * The run's provider tokens, for the objects. One that can't be loaded, like a broken APNs key,
 * is left out: its environment's requests then fail in each object, without holding up the other's.
 */
export async function givenTokens(tokens: ProviderTokens): Promise<ProviderTokenSet> {
  const given: ProviderTokenSet = {};
  for (const environment of ENVIRONMENTS) {
    try {
      given[environment] = await tokens.token(environment);
    } catch (error) {
      console.error("APNs provider token unavailable", environment, String(error));
    }
  }
  return given;
}

/**
 * The channel the app subscribes a race's Live Activity to, for its APNs environment,
 * with the state last published on it: the channel stores no messages, so a new
 * activity starts from it. Once the end is sent, which a new subscriber would miss,
 * only the final state and its dismissal date, for the app to end the activities that missed it. None while
 * a dropped channel waits for its replacement.
 */
export async function channelFor(
  db: D1Database,
  raceId: string,
  environment: APNsEnvironment,
): Promise<
  { channelId: string; state: LiveState; timestamp: number } | { ended: LiveState; dismissalDate: number } | undefined
> {
  const row = await db
    .prepare(
      `SELECT channel_id AS channelId, state, published_at AS publishedAt, ended_at AS endedAt, deleted_at AS deletedAt
       FROM live_channels WHERE race_id = ?1 AND environment = ?2`,
    )
    .bind(raceId, environment)
    .first<{
      channelId: string;
      state: string;
      publishedAt: number;
      endedAt: number | null;
      deletedAt: number | null;
    }>();
  if (!row) return undefined;
  const state = JSON.parse(row.state) as LiveState;
  if (row.endedAt !== null) return { ended: state, dismissalDate: dismissalDate(row.endedAt) };
  return row.deletedAt === null
    ? { channelId: row.channelId, state, timestamp: broadcastTimestamp(row.publishedAt) }
    : undefined;
}
