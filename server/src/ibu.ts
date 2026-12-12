// Minimal client for the undocumented biathlonresults.com API.

import { archiveKey, bestEffort, isArchivedFinal, keep, type ArchiveBucket } from "./archive";
import { correctNations, hasNationCorrections } from "./nations";
import { NoSubrequestLeft, type SubrequestBudget } from "./subrequests";

export const IBU_BASE_URL = "https://biathlonresults.com/modules/sportapi/api/";

/** The calendar of a season rarely changes: the server reads it again every 6 hours. */
export const CALENDAR_REFRESH_MS = 6 * 60 * 60 * 1000;

/**
 * Requests `url` from the IBU API with the `IBU_API_KEY` secret in an `apikey` header, as
 * biathlonresults.com's own page sends the `window.ApiKey` of its script. The API answers 401 to a
 * request without it, as observed on 2026-12-07, and a query parameter doesn't replace the header.
 * A 401 is logged: the IBU changed its key, and the secret needs the new one.
 */
export async function requestIBU(env: Pick<Env, "IBU_API_KEY">, url: URL, signal?: AbortSignal): Promise<Response> {
  const response = await fetch(url, { headers: { apikey: env.IBU_API_KEY }, signal });
  if (response.status === 401) console.error(IBU_KEY_REFUSED, url.pathname);
  return response;
}

/** The IBU API answered `status`: 401 once it refused the key. */
export class IBUAnswerError extends Error {
  constructor(
    path: string,
    readonly status: number,
  ) {
    super(`IBU ${path} answered ${status}`);
  }
}

/** Logged at each 401: the fix is in the message. */
export const IBU_KEY_REFUSED =
  "IBU API refused IBU_API_KEY: put the window.ApiKey of biathlonresults.com's script in the secret";

export interface IBUEvent {
  EventId: string;
  StartDate: string;
  EndDate: string;
}

export interface IBUCompetition {
  RaceId: string;
  catId?: string | null;
  ShortDescription: string;
  StartTime: string;
  StatusId?: number | string | null;
  StatusText?: string | null;
  ScheduleStatus?: string | null;
  IsLive?: boolean | null;
}

/** The fields of a race the watcher compares from one poll to the next. */
export interface RaceSnapshot {
  id: string;
  category: string;
  name: string;
  startTime: string;
  status: RaceStatus;
}

export type RaceStatus = "scheduled" | "live" | "cancelled" | "finished";

const CANCELLED_STATUS_ID = 6;
const FIRST_RESULT_STATUS_ID = 10;
const FINAL_STATUS_ID = 11;

/** The IBU API's key, and the archive of its answers. */
export interface IBUAccess {
  IBU_API_KEY: string;
  IBU_ARCHIVE: ArchiveBucket;
}

/**
 * The IBU API's answer to `path?query`, through the archive: read from it once final, without
 * spending a subrequest of the run's budget; otherwise from the IBU API, archived, or not while
 * the archive fails. Throws once the budget is spent, or when the IBU API fails: the run carries
 * on with the answers it got.
 */
export function fetchIBU<T>(
  env: IBUAccess,
  path: string,
  query: Record<string, string>,
  budget: SubrequestBudget,
): Promise<T> {
  return readIBU<T>({ IBU_API_KEY: env.IBU_API_KEY, IBU_ARCHIVE: bestEffort(env.IBU_ARCHIVE) }, path, query, budget);
}

/**
 * Like `fetchIBU`, but throws when the archive fails, for the archiver, which must know that an
 * answer is archived; and `refresh` asks the IBU API again for a final answer, as for an athlete
 * who raced again.
 */
export async function readIBU<T>(
  env: IBUAccess,
  path: string,
  query: Record<string, string>,
  budget: SubrequestBudget,
  { refresh = false } = {},
): Promise<T> {
  const search = new URLSearchParams(query);
  const key = archiveKey(path, search);
  const archived = await env.IBU_ARCHIVE.head(key);
  const final = !refresh && isArchivedFinal(archived) ? await env.IBU_ARCHIVE.get(key) : null;
  if (final) return final.json<T>();
  if (!budget.take()) throw new NoSubrequestLeft(`IBU ${path}: no subrequest left in this run`);
  const url = new URL(path, IBU_BASE_URL);
  url.search = search.toString();
  const response = await requestIBU(env, url, budget.signal());
  if (!response.ok) throw new IBUAnswerError(path, response.status);
  const bytes = await response.arrayBuffer();
  const contentType = response.headers.get("content-type") ?? "application/json";
  return (await archiveAnswer(env.IBU_ARCHIVE, path, search, bytes, contentType, archived, Date.now())) as T;
}

/**
 * Archives `bytes`, the IBU API's successful answer to `path?search`, final or not at `now`,
 * over `archived`, the answer the archive held, and returns its JSON: a race's results with their
 * wrong nations corrected (src/nations.ts).
 */
async function archiveAnswer(
  bucket: ArchiveBucket,
  path: string,
  search: URLSearchParams,
  bytes: ArrayBuffer,
  contentType: string,
  archived: R2Object | null,
  now: number,
): Promise<unknown> {
  let body: unknown = JSON.parse(new TextDecoder().decode(bytes));
  const raceId = search.get("RaceId");
  if (path === "Results" && hasNationCorrections(raceId)) {
    body = correctNations(raceId, body);
    bytes = new TextEncoder().encode(JSON.stringify(body)).buffer as ArrayBuffer;
  }
  await keep(bucket, archiveKey(path, search), bytes, isFinalAnswer(path, search, body, now), contentType, archived);
  return body;
}

/** The fields of the IBU API's answers that tell whether they can still change. */
interface RaceAnswer {
  Competition?: Pick<IBUCompetition, "StatusId"> | null;
}

interface AthleteAnswer {
  /** In `CISBios`: the athlete's last results. */
  Recent?: SeasonRow[] | null;
  /** In `AllResults`: all the athlete's results. */
  Results?: SeasonRow[] | null;
}

/** One of an athlete's results, of a season like "26/27". */
interface SeasonRow {
  Season?: string | null;
}

/**
 * Whether the IBU API's answer `body` to `path?query` can no longer change at `now`, so the
 * archive answers for it from then on. Everything of a past season is final; in the current
 * season, a race's results and analysis once its status is Final, and an event's races once each
 * is Final or was cancelled for a day past, a cancellation being sometimes called off before the
 * race. An athlete is final once none of their results is of this season or the last: the
 * archiver reads again those who race again (src/archiver.ts), and a biography or results without
 * any result can always change. The calendars, the list of standings and the standings of the
 * current season can always change.
 */
export function isFinalAnswer(path: string, query: URLSearchParams, body: unknown, now: number): boolean {
  switch (path) {
    case "Events":
    case "Cups":
      return isPastSeason(query.get("SeasonId"), now);
    case "Competitions":
      return isPastSeason(seasonOf(query.get("EventId")), now) || racesAreOver(body as IBUCompetition[], now);
    case "Results":
    case "AnalyticResults":
      return isPastSeason(seasonOf(query.get("RaceId")), now) || isFinalRace((body as RaceAnswer | null)?.Competition);
    case "CupResults":
      return isPastSeason(seasonOf(query.get("CupId")), now);
    case "CISBios":
      return isRetired((body as AthleteAnswer | null)?.Recent, now);
    case "AllResults":
      return isRetired((body as AthleteAnswer | null)?.Results, now);
    default:
      return false;
  }
}

/** Whether every race is over. */
function racesAreOver(races: IBUCompetition[], now: number): boolean {
  return Array.isArray(races) && races.length > 0 && races.every((race) => isRaceOver(race, now));
}

/**
 * Whether the race can no longer change at `now`: Final, or cancelled for a day past, a
 * cancellation being sometimes called off before the race.
 */
export function isRaceOver(
  race: { StatusId?: IBUCompetition["StatusId"]; StartTime?: string | null } | null | undefined,
  now: number,
): boolean {
  const day = 24 * 60 * 60 * 1000;
  return (
    isFinalRace(race) ||
    (Number(race?.StatusId) === CANCELLED_STATUS_ID && parseIBUDate(race?.StartTime ?? "") + day <= now)
  );
}

/** Whether the athlete has results, none of this season or the last. */
function isRetired(rows: SeasonRow[] | null | undefined, now: number): boolean {
  const lastSeason = seasonStartYear(seasonId(new Date(now))) - 1;
  return (
    Array.isArray(rows) &&
    rows.length > 0 &&
    rows.every((row) => !!row.Season && seasonStartYear(row.Season) < lastSeason)
  );
}

/** Whether the race's results are official: its status is Final. */
export function isFinalRace(race: Pick<IBUCompetition, "StatusId"> | null | undefined): boolean {
  return Number(race?.StatusId) === FINAL_STATUS_ID;
}

/** The season of an `EventId`, a `RaceId` or a `CupId`, which start with "BT" and the season's id. */
export function seasonOf(id: string): string;
export function seasonOf(id: string | null): string | null;
export function seasonOf(id: string | null): string | null {
  return id === null ? null : id.slice(2, 6);
}

/** Whether `season` ended before the one of `now`. */
export function isPastSeason(season: string | null, now: number): boolean {
  return season !== null && seasonStartYear(season) < seasonStartYear(seasonId(new Date(now)));
}

/**
 * The year a season starts, from its id ("2627") or name ("26/27"), as the app reads it
 * (`SeasonID.start`): the seasons start in 1957-58.
 */
export function seasonStartYear(season: string): number {
  const year = Number(season.slice(0, 2));
  return year < 50 ? 2000 + year : 1900 + year;
}

/** A race's event: a `RaceId` starts with its 14-character `EventId`, as biathlonresults.com reads it. */
export function eventId(raceId: string): string {
  return raceId.slice(0, 14);
}

/** IBU season id for a date, e.g. "2627" for winter 2026-27. */
export function seasonId(date: Date): string {
  const start = seasonStart(date).getUTCFullYear();
  const two = (n: number) => String(n % 100).padStart(2, "0");
  return two(start) + two(start + 1);
}

/** The start of the IBU season of a date: seasons start on July 1st. */
export function seasonStart(date: Date): Date {
  const year = date.getUTCFullYear();
  return new Date(Date.UTC(date.getUTCMonth() >= 6 ? year : year - 1, 6, 1));
}

/** IBU dates come with or without a trailing "Z"; both are UTC. */
export function parseIBUDate(raw: string): number {
  const withZone = /Z$|[+-]\d\d:?\d\d$/.test(raw) ? raw : `${raw}Z`;
  return Date.parse(withZone);
}

/**
 * Events worth watching at `now`: from two days before an event starts
 * until one day after it ends, so early schedule changes are caught too.
 */
export function activeEvents<Event extends IBUEvent>(events: Event[], now: number): Event[] {
  const day = 24 * 60 * 60 * 1000;
  return events.filter(
    (event) => parseIBUDate(event.StartDate) - 2 * day <= now && now <= parseIBUDate(event.EndDate) + day,
  );
}

export function snapshot(race: IBUCompetition): RaceSnapshot {
  return {
    id: race.RaceId,
    category: race.catId ?? "",
    name: race.ShortDescription,
    startTime: new Date(parseIBUDate(race.StartTime)).toISOString(),
    status: raceStatus(race),
  };
}

/**
 * Observed values: StatusId 1 / "Scheduled" / SCHEDULED, 6 / "Cancelled" /
 * CANCELLED and 11 / "Final" / FINISHED. biathlonresults.com shows results from
 * StatusId 10, which covers results not yet official. Same rules as the app
 * (`Competition.state`), checked against the shared `race-status.json` fixture.
 */
export function raceStatus(race: Omit<IBUCompetition, "RaceId" | "ShortDescription">): RaceStatus {
  if (race.IsLive) return "live";
  const text = `${race.ScheduleStatus ?? ""} ${race.StatusText ?? ""}`.toUpperCase();
  if (text.includes("CANCEL") || Number(race.StatusId) === CANCELLED_STATUS_ID) return "cancelled";
  if (text.includes("FINISHED") || Number(race.StatusId) >= FIRST_RESULT_STATUS_ID) return "finished";
  return "scheduled";
}
