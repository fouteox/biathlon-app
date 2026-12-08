import {
  createExecutionContext,
  createScheduledController,
  runInDurableObject,
  waitOnExecutionContext,
} from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vite-plus/test";
import athleteIndex from "../../Packages/BiathlonKit/Tests/BiathlonKitTests/Fixtures/athlete-index.json";
import scope from "../../Packages/BiathlonKit/Tests/BiathlonKitTests/Fixtures/archive-scope.json";
import { archiveKey, isArchivedFinal } from "../src/archive";
import {
  analysisTypeIds,
  ARCHIVER_NAME,
  ATHLETE_REFRESH_DELAY_MS,
  CRAWL_REQUESTS_PER_RUN,
  FIRST_SEASON,
  FIRST_STANDINGS_SEASON,
  MAX_ATTEMPTS,
  migrate,
  RACE_REFRESH_MS,
  RETRY_DELAY_MS,
  STANDINGS_REFRESH_DELAY_MS,
  standingsCupIds,
  WORLD_CUP_LEVELS,
} from "../src/archiver";
import { CALENDAR_REFRESH_MS, fetchIBU, IBU_BASE_URL, seasonId, seasonStartYear } from "../src/ibu";
import worker from "../src/index";
import { SubrequestBudget } from "../src/subrequests";
import { answer } from "./network";

const MINUTE = 60 * 1000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const NOW = Date.now();
const CURRENT = seasonId(new Date(NOW));
const PREVIOUS = seasonId(new Date(NOW - 365 * DAY));

const PAST_EVENT = `BT${PREVIOUS}SWRLCP01`;
const INDIVIDUAL = `${PAST_EVENT}SMIN`;
const RELAY = `${PAST_EVENT}SMRL`;
const CANCELLED = `${PAST_EVENT}SMSP`;
const EVENT = `BT${CURRENT}SWRLCP01`;
const SPRINT = `${EVENT}SWSP`;

const event = (EventId: string, start: number) => ({
  EventId,
  StartDate: new Date(start).toISOString(),
  EndDate: new Date(start + 4 * DAY).toISOString(),
});
const race = (RaceId: string, StatusId: number, start: number, legs = 0) => ({
  RaceId,
  StatusId,
  StartTime: new Date(start).toISOString(),
  NrLegs: legs,
});
/** A race's results, as the IBU API lists them once the race is over (`IsResult`). */
const results = (StatusId: number, shootings: number, legs: number, rows: unknown[], start = NOW - 2 * DAY) => ({
  IsResult: StatusId >= 10,
  Competition: {
    StatusId,
    HasAnalysis: true,
    NrShootings: shootings,
    NrLegs: legs,
    StartTime: new Date(start).toISOString(),
  },
  Results: rows,
});
/** A race's start list, before the race. */
const startList = (start: number, rows: unknown[]) => ({
  IsStartList: true,
  IsResult: false,
  Competition: { StatusId: 1, HasAnalysis: false, StartTime: new Date(start).toISOString() },
  Results: rows,
});
const athleteResults = (raceIds: string[], season = "24/25") => ({
  Results: raceIds.map((RaceId) => ({ RaceId, Season: season, Level: "WC" })),
});

/** A past season with an individual race, a relay and a cancelled race, as the IBU API answers it. */
function pastSeason(): Record<string, unknown> {
  const start = NOW - 365 * DAY;
  return {
    [`Events?Level=1&SeasonId=${PREVIOUS}`]: [event(PAST_EVENT, start)],
    [`Competitions?EventId=${PAST_EVENT}`]: [
      race(INDIVIDUAL, 11, start),
      race(RELAY, 11, start + DAY, 4),
      race(CANCELLED, 6, start + 2 * DAY),
    ],
    [`Results?RaceId=${INDIVIDUAL}`]: results(11, 4, 0, [
      { IBUId: "BTFRA1", IsTeam: false },
      { IBUId: "BTNOR2", IsTeam: false, IRM: "DNS" },
    ]),
    [`Results?RaceId=${RELAY}`]: results(11, 2, 4, [
      { IBUId: "BTFRA9", IsTeam: true },
      { IBUId: "BTFRA1", IsTeam: false },
      { IBUId: "BTFRA3", IsTeam: false },
    ]),
    ...athlete("BTFRA1", athleteResults([INDIVIDUAL, RELAY])),
    ...athlete("BTNOR2", athleteResults([INDIVIDUAL])),
    ...athlete("BTFRA3", athleteResults([RELAY])),
  };
}

/** The athlete's biography, with the names of the app's index fixture, and their results. */
function athlete(id: string, allResults: unknown): Record<string, unknown> {
  const indexed = athleteIndex.athletes.find((entry) => entry.id === id);
  return {
    [`CISBios?IBUId=${id}`]: {
      IBUId: id,
      FamilyName: indexed?.familyName,
      GivenName: indexed?.givenName,
      NAT: indexed?.nation,
    },
    [`AllResults?IBUId=${id}`]: allResults,
  };
}

/**
 * Answers like the IBU API, from `answers` by archive key, a `Response` as it is: an empty
 * calendar for a season without one, empty standings, an empty analysis, and 404 for anything
 * else. Records the archive key of every request.
 */
function fakeIBU(answers: Record<string, unknown>, status = 200): string[] {
  const requested: string[] = [];
  answer(({ url }) => {
    if (!url.startsWith(IBU_BASE_URL)) return undefined;
    const { pathname, searchParams } = new URL(url);
    const path = pathname.slice(new URL(IBU_BASE_URL).pathname.length);
    const key = archiveKey(path, searchParams);
    requested.push(key);
    if (status !== 200) return new Response(null, { status });
    const known = answers[key];
    if (known instanceof Response) return known.clone();
    if (key in answers) return Response.json(known);
    if (path === "Events") return Response.json([]);
    if (path === "CupResults") return Response.json({ CupId: searchParams.get("CupId"), Rows: [] });
    if (path === "AnalyticResults") return Response.json(results(11, 0, 0, []));
    return new Response(null, { status: 404 });
  });
  return requested;
}

const archiver = () => env.IBU_ARCHIVER.getByName(ARCHIVER_NAME);

/** Runs the archiver as each cron run does, at `now`, until a run asks the IBU API nothing. */
async function crawlAll(requested: string[], now = NOW): Promise<void> {
  for (let run = 0; run < 100; run += 1) {
    const before = requested.length;
    await archiver().crawl(now);
    if (requested.length === before) return;
  }
  throw new Error("The archiver never finished");
}

const count = (requested: string[], key: string) => requested.filter((request) => request === key).length;

describe("the archiver", () => {
  it("reads what the app can show", () => {
    expect(WORLD_CUP_LEVELS).toEqual(scope.worldCupLevels);
    expect(FIRST_SEASON).toBe(scope.firstSeason);
    expect(FIRST_STANDINGS_SEASON).toBe(scope.firstStandingsSeason);
    expect(standingsCupIds(scope.standings.season)).toEqual(scope.standings.cupIds);
    for (const { shootings, typeIds } of scope.analyses) expect(analysisTypeIds(shootings)).toEqual(typeIds);
  });

  it("starts with the newest seasons, a few requests a run", async () => {
    const requested = fakeIBU({});

    await archiver().crawl(NOW);

    expect(requested.length).toBeLessThanOrEqual(CRAWL_REQUESTS_PER_RUN);
    expect(requested.slice(0, 1 + standingsCupIds(CURRENT).length + 2)).toEqual([
      `Events?Level=1&SeasonId=${CURRENT}`,
      ...standingsCupIds(CURRENT).map((cupId) => `CupResults?CupId=${cupId}`),
      `Events?Level=1&SeasonId=${PREVIOUS}`,
      `CupResults?CupId=${standingsCupIds(PREVIOUS)[0]}`,
    ]);
  });

  it("reads the calendar of every season since the first, and the standings since the first World Cup", async () => {
    const requested = fakeIBU({});

    await crawlAll(requested);

    const first = Number(FIRST_SEASON.slice(0, 2));
    const firstStandings = Number(FIRST_STANDINGS_SEASON.slice(0, 2));
    expect(requested).toContain(`Events?Level=1&SeasonId=${FIRST_SEASON}`);
    expect(requested).not.toContain(`Events?Level=1&SeasonId=${first - 1}${first}`);
    expect(requested).toContain(`CupResults?CupId=BT${FIRST_STANDINGS_SEASON}SWRLCP__SMTS`);
    expect(requested).not.toContain(`CupResults?CupId=BT${firstStandings - 1}${firstStandings}SWRLCP__SMTS`);
    // This season's standings, read again after each race, are read once before its first.
    for (const cupId of standingsCupIds(CURRENT)) expect(count(requested, `CupResults?CupId=${cupId}`)).toBe(1);
  });

  it("archives a past season's races, analyses, standings and athletes, each read once", async () => {
    const answers = pastSeason();
    const requested = fakeIBU(answers);

    await crawlAll(requested);

    expect(requested).toEqual(expect.arrayContaining(Object.keys(answers)));
    for (const typeId of analysisTypeIds(4)) {
      expect(requested).toContain(`AnalyticResults?RaceId=${INDIVIDUAL}&TypeId=${typeId}`);
    }
    for (const cupId of standingsCupIds(PREVIOUS)) expect(requested).toContain(`CupResults?CupId=${cupId}`);
    // The relay's legs aren't ranked apart, a cancelled race has no results, a team has no biography.
    expect(requested.filter((key) => key.includes(RELAY) && key.startsWith("AnalyticResults"))).toEqual([]);
    expect(requested.filter((key) => key.includes(CANCELLED))).toEqual([]);
    expect(requested).not.toContain("CISBios?IBUId=BTFRA9");
    expect(new Set(requested).size).toBe(requested.length);
    expect(await (await env.IBU_ARCHIVE.get(`Results?RaceId=${INDIVIDUAL}`))?.json()).toEqual(
      answers[`Results?RaceId=${INDIVIDUAL}`],
    );

    // Nothing of the past season is left to ask, the next day either.
    await crawlAll(requested, NOW + DAY);
    const past = requested.filter((key) => !key.includes(CURRENT));
    expect(past.length).toBe(new Set(past).size);
  });

  it("reads this season's calendar again every 6 hours", async () => {
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, NOW + 7 * DAY)],
      [`Competitions?EventId=${EVENT}`]: [],
    });

    await crawlAll(requested);
    await crawlAll(requested, NOW + CALENDAR_REFRESH_MS - MINUTE);
    expect(count(requested, `Events?Level=1&SeasonId=${CURRENT}`)).toBe(1);
    expect(count(requested, `Competitions?EventId=${EVENT}`)).toBe(1);

    await crawlAll(requested, NOW + CALENDAR_REFRESH_MS);
    expect(count(requested, `Events?Level=1&SeasonId=${CURRENT}`)).toBe(2);
    expect(count(requested, `Competitions?EventId=${EVENT}`)).toBe(2);
  });

  it("reads the start list of each race of this season, and the newcomers on it once", async () => {
    const start = NOW + DAY;
    const list = startList(start, [
      { IBUId: "BTFRA9", IsTeam: true },
      { IBUId: "BTFRA1", IsTeam: false },
    ]);
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 1, start)],
      [`Results?RaceId=${SPRINT}`]: list,
      ...athlete("BTFRA1", { Results: [] }),
    });

    await crawlAll(requested);
    await crawlAll(requested, NOW + RACE_REFRESH_MS);

    expect(await (await env.IBU_ARCHIVE.get(`Results?RaceId=${SPRINT}`))?.json()).toEqual(list);
    expect(count(requested, `Results?RaceId=${SPRINT}`)).toBe(2);
    expect(count(requested, "CISBios?IBUId=BTFRA1")).toBe(1);
    expect(count(requested, "AllResults?IBUId=BTFRA1")).toBe(1);
    expect(requested).not.toContain("CISBios?IBUId=BTFRA9");
    expect(requested.filter((key) => key.startsWith("AnalyticResults"))).toEqual([]);
  });

  it("reads a race of this season until it is over, every 10 minutes from two days before it, every 6 hours before", async () => {
    const far = `BT${CURRENT}SWRLCP02`;
    const farSprint = `${far}SWSP`;
    const cancelled = `${EVENT}SMSP`;
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, NOW - 3 * DAY), event(far, NOW + 7 * DAY)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 1, NOW + DAY), race(cancelled, 6, NOW - 2 * DAY)],
      [`Competitions?EventId=${far}`]: [race(farSprint, 1, NOW + 7 * DAY)],
      [`Results?RaceId=${SPRINT}`]: startList(NOW + DAY, []),
      [`Results?RaceId=${farSprint}`]: startList(NOW + 7 * DAY, []),
      [`Results?RaceId=${cancelled}`]: {
        Competition: { StatusId: 6, StartTime: new Date(NOW - 2 * DAY).toISOString() },
        Results: [],
      },
    });

    for (let now = NOW; now < NOW + CALENDAR_REFRESH_MS; now += RACE_REFRESH_MS) await crawlAll(requested, now);
    expect(count(requested, `Results?RaceId=${SPRINT}`)).toBe(CALENDAR_REFRESH_MS / RACE_REFRESH_MS);
    expect(count(requested, `Results?RaceId=${farSprint}`)).toBe(1);

    await crawlAll(requested, NOW + CALENDAR_REFRESH_MS);
    expect(count(requested, `Results?RaceId=${farSprint}`)).toBe(2);
    // Cancelled for a day past: over.
    expect(count(requested, `Results?RaceId=${cancelled}`)).toBe(1);
  });

  it("reads a race every 10 minutes as soon as it is two days away", async () => {
    const start = NOW + 2 * DAY + HOUR;
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 1, start)],
      [`Results?RaceId=${SPRINT}`]: startList(start, []),
    });

    await crawlAll(requested);
    await crawlAll(requested, NOW + HOUR);
    await crawlAll(requested, NOW + HOUR + RACE_REFRESH_MS);

    expect(count(requested, `Results?RaceId=${SPRINT}`)).toBe(3);
  });

  it("archives a race of this season once final, then reads its athletes and the standings again", async () => {
    const start = NOW - 2 * DAY;
    const answers = {
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 1, start)],
      [`Results?RaceId=${SPRINT}`]: startList(start, []),
      ...athlete("BTFRA1", athleteResults([INDIVIDUAL])),
    };
    let requested = fakeIBU(answers);
    // The athlete was archived before the race, final then.
    await fetchIBU(env, "AllResults", { IBUId: "BTFRA1" }, new SubrequestBudget());
    await crawlAll(requested);

    // The race is final, as the cron reads it: read at once, whenever it was due.
    requested = fakeIBU({
      ...answers,
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 11, start)],
      [`Results?RaceId=${SPRINT}`]: results(11, 2, 0, [{ IBUId: "BTFRA1", IsTeam: false }]),
      ...athlete("BTFRA1", athleteResults([INDIVIDUAL, SPRINT], "26/27")),
    });
    await fetchIBU(env, "Competitions", { EventId: EVENT }, new SubrequestBudget());
    await crawlAll(requested, NOW + MINUTE);

    expect(requested).toContain(`Results?RaceId=${SPRINT}`);
    expect(requested).toContain(`AnalyticResults?RaceId=${SPRINT}&TypeId=CRST`);
    expect(requested).not.toContain("AllResults?IBUId=BTFRA1");
    expect(requested.filter((key) => key.startsWith("CupResults"))).toEqual([]);

    // Once the IBU API had time to count the race.
    const later = NOW + MINUTE + Math.max(ATHLETE_REFRESH_DELAY_MS, STANDINGS_REFRESH_DELAY_MS);
    await crawlAll(requested, later);

    expect(count(requested, "AllResults?IBUId=BTFRA1")).toBe(1);
    expect(count(requested, "CISBios?IBUId=BTFRA1")).toBe(1);
    for (const cupId of standingsCupIds(CURRENT)) expect(count(requested, `CupResults?CupId=${cupId}`)).toBe(1);
    await crawlAll(requested, later + DAY);
    expect(count(requested, `Results?RaceId=${SPRINT}`)).toBe(1);
    expect(count(requested, "AllResults?IBUId=BTFRA1")).toBe(1);
  });

  it("reads a race's analysis once its results are in, then again until they are final", async () => {
    const start = NOW - HOUR;
    const analysis = `AnalyticResults?RaceId=${SPRINT}&TypeId=CRST`;
    const answers = {
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 1, start)],
      // Live: the results are not in yet.
      [`Results?RaceId=${SPRINT}`]: results(1, 2, 0, [], start),
    };
    let requested = fakeIBU(answers);
    await crawlAll(requested);
    expect(count(requested, analysis)).toBe(0);

    requested = fakeIBU({
      ...answers,
      [`Results?RaceId=${SPRINT}`]: results(10, 2, 0, [], start),
      [analysis]: results(10, 2, 0, [], start),
    });
    await crawlAll(requested, NOW + RACE_REFRESH_MS);
    await crawlAll(requested, NOW + 2 * RACE_REFRESH_MS);
    expect(count(requested, analysis)).toBe(2);

    requested = fakeIBU({
      ...answers,
      [`Results?RaceId=${SPRINT}`]: results(11, 2, 0, [], start),
      [analysis]: results(11, 2, 0, [], start),
    });
    await crawlAll(requested, NOW + 3 * RACE_REFRESH_MS);
    await crawlAll(requested, NOW + 4 * RACE_REFRESH_MS);
    expect(count(requested, analysis)).toBe(1);
    expect(count(requested, `Results?RaceId=${SPRINT}`)).toBe(1);
  });

  it("reads an athlete again a few times while their results lack a race of this season", async () => {
    const start = NOW - 2 * DAY;
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 11, start)],
      [`Results?RaceId=${SPRINT}`]: results(11, 2, 0, [{ IBUId: "BTFRA1", IsTeam: false }]),
      ...athlete("BTFRA1", athleteResults([INDIVIDUAL])),
    });

    let now = NOW + ATHLETE_REFRESH_DELAY_MS;
    for (let attempt = 0; attempt <= MAX_ATTEMPTS + 1; attempt += 1) {
      await crawlAll(requested, now);
      now += RETRY_DELAY_MS * 2 ** attempt;
    }

    expect(count(requested, "AllResults?IBUId=BTFRA1")).toBe(MAX_ATTEMPTS);
  });

  it("reads the season that just ended again once the next starts, its last races final", async () => {
    const start = NOW - 2 * DAY;
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      // Results not official yet.
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 10, start)],
      [`Results?RaceId=${SPRINT}`]: results(10, 2, 0, [], start),
    });
    await crawlAll(requested);
    expect(isArchivedFinal(await env.IBU_ARCHIVE.head(`Results?RaceId=${SPRINT}`))).toBe(false);

    // The archive tells final answers by the clock.
    const nextSeason = Date.UTC(seasonStartYear(CURRENT) + 1, 6, 1);
    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      vi.setSystemTime(nextSeason);
      await crawlAll(requested, nextSeason);
    } finally {
      vi.useRealTimers();
    }

    expect(count(requested, `Events?Level=1&SeasonId=${CURRENT}`)).toBe(2);
    expect(count(requested, `Competitions?EventId=${EVENT}`)).toBe(2);
    expect(count(requested, `Results?RaceId=${SPRINT}`)).toBe(2);
    expect(isArchivedFinal(await env.IBU_ARCHIVE.head(`Results?RaceId=${SPRINT}`))).toBe(true);
    for (const cupId of standingsCupIds(CURRENT)) expect(count(requested, `CupResults?CupId=${cupId}`)).toBe(2);
  });

  it("reads the races of the season that just ended again, once the next starts", async () => {
    const start = NOW - 2 * DAY;
    const analysis = `AnalyticResults?RaceId=${SPRINT}&TypeId=CRST`;
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 11, start)],
      [`Results?RaceId=${SPRINT}`]: results(11, 2, 0, []),
      // An analysis not yet official when the race was.
      [analysis]: results(10, 2, 0, []),
    });
    await crawlAll(requested);
    expect(count(requested, analysis)).toBe(1);

    await crawlAll(requested, Date.UTC(seasonStartYear(CURRENT) + 1, 6, 1));

    expect(count(requested, analysis)).toBe(2);
    // Final already: from the archive.
    expect(count(requested, `Results?RaceId=${SPRINT}`)).toBe(1);
  });

  it("leaves the IBU API alone for the rest of a run once a request failed", async () => {
    const requested = fakeIBU({}, 503);

    await archiver().crawl(NOW);

    expect(requested).toEqual([`Events?Level=1&SeasonId=${CURRENT}`]);
  });

  it("waits while the IBU API refuses the key, then carries on", async () => {
    const refused = fakeIBU({}, 401);
    await archiver().crawl(NOW);
    await archiver().crawl(NOW + DAY);
    expect(refused.length).toBe(2);

    const answers = pastSeason();
    const requested = fakeIBU(answers);
    await crawlAll(requested, NOW + DAY);

    expect(requested).toEqual(expect.arrayContaining(Object.keys(answers)));
  });

  it("tries a failing request again later, then gives up", async () => {
    const failing = `Results?RaceId=${INDIVIDUAL}`;
    const requested = fakeIBU({ ...pastSeason(), [failing]: new Response(null, { status: 503 }) });

    let now = NOW;
    for (let attempt = 0; attempt <= MAX_ATTEMPTS + 1; attempt += 1) {
      await crawlAll(requested, now);
      now += RETRY_DELAY_MS * 2 ** attempt;
    }

    expect(count(requested, failing)).toBe(MAX_ATTEMPTS);
    expect(requested).toContain(`Results?RaceId=${RELAY}`);
  });

  it("keeps trying a race of this season that fails, whose results the app shows until it ends", async () => {
    const start = NOW - 2 * DAY;
    const failing = `Results?RaceId=${SPRINT}`;
    const requested = fakeIBU({
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 11, start)],
      [failing]: new Response(null, { status: 503 }),
    });

    let now = NOW;
    for (let attempt = 0; attempt <= MAX_ATTEMPTS + 1; attempt += 1) {
      await crawlAll(requested, now);
      now += RETRY_DELAY_MS * 2 ** attempt;
    }

    expect(count(requested, failing)).toBe(MAX_ATTEMPTS + 2);
  });

  it("indexes the athletes it archives, with their results on the World Cup circuit", async () => {
    const requested = fakeIBU({
      ...pastSeason(),
      ["AllResults?IBUId=BTFRA1"]: {
        Results: [
          ...WORLD_CUP_LEVELS.map((Level) => ({ RaceId: INDIVIDUAL, Level })),
          { RaceId: `BT${PREVIOUS}SIBUCP01SMIN`, Level: "IBU C." },
        ],
      },
    });

    await crawlAll(requested);

    expect(await archiver().athletes()).toEqual([
      { id: "BTFRA1", familyName: "MARTEL", givenName: "Hugo", nation: "FRA", results: WORLD_CUP_LEVELS.length },
      { id: "BTFRA3", familyName: "DUVERNAY", givenName: "Louis", nation: "FRA", results: 1 },
      { id: "BTNOR2", familyName: "VANGEN", givenName: "Aksel", nation: "NOR", results: 1 },
    ]);
  });

  it("updates an athlete of this season each time it reads them again after a race", async () => {
    const start = NOW - 2 * DAY;
    const pursuit = `${EVENT}SWPU`;
    const answers = {
      [`Events?Level=1&SeasonId=${CURRENT}`]: [event(EVENT, start)],
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 11, start), race(pursuit, 1, start + DAY)],
      [`Results?RaceId=${SPRINT}`]: results(11, 2, 0, [{ IBUId: "BTFRA1", IsTeam: false }]),
      [`Results?RaceId=${pursuit}`]: startList(start + DAY, []),
      ...athlete("BTFRA1", athleteResults([SPRINT], "26/27")),
    };
    let requested = fakeIBU(answers);
    await crawlAll(requested);
    await crawlAll(requested, NOW + ATHLETE_REFRESH_DELAY_MS);
    expect((await archiver().athletes()).map(({ results }) => results)).toEqual([1]);

    requested = fakeIBU({
      ...answers,
      [`Competitions?EventId=${EVENT}`]: [race(SPRINT, 11, start), race(pursuit, 11, start + DAY)],
      [`Results?RaceId=${pursuit}`]: results(11, 2, 0, [{ IBUId: "BTFRA1", IsTeam: false }]),
      ...athlete("BTFRA1", athleteResults([SPRINT, pursuit], "26/27")),
    });
    await fetchIBU(env, "Competitions", { EventId: EVENT }, new SubrequestBudget());
    await crawlAll(requested, NOW + DAY);
    await crawlAll(requested, NOW + DAY + ATHLETE_REFRESH_DELAY_MS);

    expect((await archiver().athletes()).map(({ results }) => results)).toEqual([2]);
  });

  it("reads again the athletes it read before it kept their index", async () => {
    const answers = pastSeason();
    await crawlAll(fakeIBU(answers));
    // As the archiver without an index left its storage.
    await runInDurableObject(archiver(), (_, state) => {
      state.storage.sql.exec("DROP TABLE athletes; DELETE FROM migrations WHERE id > 1");
      migrate(state.storage.sql);
    });

    await crawlAll(fakeIBU(answers), NOW + DAY);

    expect((await archiver().athletes()).map(({ id }) => id)).toEqual(["BTFRA1", "BTFRA3", "BTNOR2"]);
  });

  it("reads again every 6 hours this season's calendar, which it read once before", async () => {
    await crawlAll(fakeIBU({}));
    // As the archiver that read this season's calendar once left its storage.
    await runInDurableObject(archiver(), (_, state) => {
      state.storage.sql.exec(
        `UPDATE units SET done = 1 WHERE unit = 'season:${CURRENT}'; DELETE FROM migrations WHERE id > 2`,
      );
      migrate(state.storage.sql);
    });

    const requested = fakeIBU({});
    await crawlAll(requested, NOW + MINUTE);
    await crawlAll(requested, NOW + MINUTE + CALENDAR_REFRESH_MS);

    expect(requested).toEqual([`Events?Level=1&SeasonId=${CURRENT}`, `Events?Level=1&SeasonId=${CURRENT}`]);
  });

  it("crawls at each cron run", async () => {
    const requested = fakeIBU({});

    await worker.scheduled(createScheduledController({ scheduledTime: NOW, cron: "* * * * *" }), env);

    expect(requested).toContain(`Events?Level=1&SeasonId=${PREVIOUS}`);
  });
});

async function getAthletes(query = ""): Promise<Response> {
  const ctx = createExecutionContext();
  const response = await worker.fetch(new Request(`https://server.test/v1/athletes${query}`), env, ctx);
  // The cache is filled once the response is sent.
  await waitOnExecutionContext(ctx);
  return response;
}

describe("GET /v1/athletes", () => {
  it("serves the index of the athletes archived, as the app reads it", async () => {
    await crawlAll(fakeIBU(pastSeason()));

    const response = await getAthletes();

    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("public, max-age=3600");
    expect(await response.json()).toEqual(athleteIndex);
  });

  it("answers from the cache for an hour, whatever the query", async () => {
    expect(await (await getAthletes()).json()).toEqual({ athletes: [] });
    await crawlAll(fakeIBU(pastSeason()));

    expect(await (await getAthletes("?fresh=1")).json()).toEqual({ athletes: [] });
  });
});
