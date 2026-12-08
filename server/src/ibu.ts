// Minimal client for the undocumented biathlonresults.com API.

import { archiveKey, bestEffort, isArchivedFinal, keep, type ArchiveBucket } from "./archive";
import type { SubrequestBudget } from "./subrequests";

export const IBU_BASE_URL = "https://biathlonresults.com/modules/sportapi/api/";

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

/**
 * The IBU API's answer to `path?query`, through the archive: read from it once final, without
 * spending a subrequest of the run's budget; otherwise from the IBU API, archived, or not while
 * the archive fails. Throws once the budget is spent, or when the IBU API fails: the run carries
 * on with the answers it got.
 */
export async function fetchIBU<T>(
  env: { IBU_API_KEY: string; IBU_ARCHIVE: ArchiveBucket },
  path: string,
  query: Record<string, string>,
  budget: SubrequestBudget,
): Promise<T> {
  const archive = bestEffort(env.IBU_ARCHIVE);
  const search = new URLSearchParams(query);
  const key = archiveKey(path, search);
  const archived = await archive.head(key);
  const final = isArchivedFinal(archived) ? await archive.get(key) : null;
  if (final) return final.json<T>();
  if (!budget.take()) throw new Error(`IBU ${path}: no subrequest left in this run`);
  const url = new URL(path, IBU_BASE_URL);
  url.search = search.toString();
  const response = await requestIBU(env, url, budget.signal());
  if (!response.ok) throw new Error(`IBU ${path} answered ${response.status}`);
  const bytes = await response.arrayBuffer();
  const contentType = response.headers.get("content-type") ?? "application/json";
  return (await archiveAnswer(archive, path, search, bytes, contentType, archived, Date.now())) as T;
}

/**
 * Archives `bytes`, the IBU API's successful answer to `path?search`, final or not at `now`,
 * over `archived`, the answer the archive held, and returns its JSON.
 */
export async function archiveAnswer(
  bucket: ArchiveBucket,
  path: string,
  search: URLSearchParams,
  bytes: ArrayBuffer,
  contentType: string,
  archived: R2Object | null,
  now: number,
): Promise<unknown> {
  const body: unknown = JSON.parse(new TextDecoder().decode(bytes));
  await keep(bucket, archiveKey(path, search), bytes, isFinalAnswer(path, search, body, now), contentType, archived);
  return body;
}

/** The fields of the IBU API's answers that tell whether they can still change. */
interface RaceAnswer {
  Competition?: Pick<IBUCompetition, "StatusId"> | null;
}

/**
 * Whether the IBU API's answer `body` to `path?query` can no longer change at `now`, so the
 * archive answers for it from then on. Everything of a past season is final; in the current
 * season, a race's results and analysis once its status is Final, and an event's races once each
 * is Final or was cancelled for a day past, a cancellation being sometimes called off before the
 * race. The calendar and the standings of the current season, and an athlete, who can race again
 * after seasons away, can always change.
 */
export function isFinalAnswer(path: string, query: URLSearchParams, body: unknown, now: number): boolean {
  switch (path) {
    case "Events":
      return isPastSeason(query.get("SeasonId"), now);
    case "Competitions":
      return isPastSeason(seasonOf(query.get("EventId")), now) || racesAreOver(body as IBUCompetition[], now);
    case "Results":
    case "AnalyticResults":
      return (
        isPastSeason(seasonOf(query.get("RaceId")), now) ||
        Number((body as RaceAnswer | null)?.Competition?.StatusId) === FINAL_STATUS_ID
      );
    case "CupResults":
      return isPastSeason(seasonOf(query.get("CupId")), now);
    default:
      return false;
  }
}

/** Whether every race is Final, or was cancelled for a day past. */
function racesAreOver(races: IBUCompetition[], now: number): boolean {
  const day = 24 * 60 * 60 * 1000;
  return (
    Array.isArray(races) &&
    races.length > 0 &&
    races.every(
      (race) =>
        Number(race.StatusId) === FINAL_STATUS_ID ||
        (Number(race.StatusId) === CANCELLED_STATUS_ID && parseIBUDate(race.StartTime) + day <= now),
    )
  );
}

/** The season of an `EventId`, a `RaceId` or a `CupId`, which start with "BT" and the season's id. */
function seasonOf(id: string | null): string | null {
  return id === null ? null : id.slice(2, 6);
}

function isPastSeason(season: string | null, now: number): boolean {
  return season !== null && seasonStartYear(season) < seasonStartYear(seasonId(new Date(now)));
}

/** The year a season starts, from its id ("2627"), as the app reads it (`SeasonID.start`): the seasons start in 1957-58. */
function seasonStartYear(season: string): number {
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
export function activeEvents(events: IBUEvent[], now: number): IBUEvent[] {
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
