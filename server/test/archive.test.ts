import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vite-plus/test";
import { archiveKey, isArchivedFinal } from "../src/archive";
import { fetchIBU, isFinalAnswer } from "../src/ibu";
import { SubrequestBudget } from "../src/subrequests";
import { answer } from "./network";

const DAY_MS = 24 * 60 * 60 * 1000;
/** In the 2026-27 season: 2025-26 is the previous one. */
const NOW = Date.UTC(2026, 11, 8);

const race = (StatusId: number, start = NOW - 7 * DAY_MS) => ({ StatusId, StartTime: new Date(start).toISOString() });

describe("isFinalAnswer", () => {
  it.each<[string, string, Record<string, string>, unknown, boolean]>([
    ["a past season's calendar", "Events", { SeasonId: "2526", Level: "1" }, [], true],
    ["the first season's calendar", "Events", { SeasonId: "5758", Level: "1" }, [], true],
    ["the current season's calendar", "Events", { SeasonId: "2627", Level: "1" }, [], false],
    ["a past season's IBU Cup calendar", "Events", { SeasonId: "2526", Level: "2" }, [], true],
    ["a past season's list of standings", "Cups", { SeasonId: "2526" }, [], true],
    ["the current season's list of standings", "Cups", { SeasonId: "2627" }, [], false],
    ["a past season's races, whatever their status", "Competitions", { EventId: "BT2526SWRLCP01" }, [race(1)], true],
    ["races all final", "Competitions", { EventId: "BT2627SWRLCP01" }, [race(11), race(11)], true],
    ["races with one still to come", "Competitions", { EventId: "BT2627SWRLCP03" }, [race(11), race(1)], false],
    [
      "races with one cancelled over a day ago",
      "Competitions",
      { EventId: "BT2627SWRLCP02" },
      [race(11), race(6)],
      true,
    ],
    // A cancellation can be called off until the race.
    [
      "races with one cancelled for tomorrow",
      "Competitions",
      { EventId: "BT2627SWRLCP03" },
      [race(6, NOW + DAY_MS)],
      false,
    ],
    ["an event without races yet", "Competitions", { EventId: "BT2627SWRLCP09" }, [], false],
    ["final results", "Results", { RaceId: "BT2627SWRLCP01SMIN" }, { Competition: { StatusId: 11 } }, true],
    ["results not yet official", "Results", { RaceId: "BT2627SWRLCP01SMIN" }, { Competition: { StatusId: 10 } }, false],
    ["a start list", "Results", { RaceId: "BT2627SWRLCP03SMSP" }, { Competition: { StatusId: 1 } }, false],
    ["a past season's results", "Results", { RaceId: "BT2526SWRLCP01SMIN" }, { Competition: { StatusId: 10 } }, true],
    [
      "a final race's analysis",
      "AnalyticResults",
      { RaceId: "BT2627SWRLCP01SMIN", TypeId: "CRST" },
      { Competition: { StatusId: "11" } },
      true,
    ],
    ["a past season's standings", "CupResults", { CupId: "BT2526SWRLCP__SMTS" }, { Rows: [] }, true],
    ["the current standings", "CupResults", { CupId: "BT2627SWRLCP__SMTS" }, { Rows: [] }, false],
    ["a past season's IBU Cup standings", "CupResults", { CupId: "BT2526SIBUCP__SWTS" }, { Rows: [] }, true],
    [
      "results of an athlete who last raced two seasons ago",
      "AllResults",
      { IBUId: "BTNOR12701197401" },
      { Results: [{ Season: "97/98" }, { Season: "24/25" }] },
      true,
    ],
    [
      "results of an athlete who raced last season",
      "AllResults",
      { IBUId: "BTFRA12345" },
      { Results: [{ Season: "24/25" }, { Season: "25/26" }] },
      false,
    ],
    ["results of an athlete without any", "AllResults", { IBUId: "BTFRA12345" }, { Results: [] }, false],
    [
      "a retired athlete's biography",
      "CISBios",
      { IBUId: "BTNOR12701197401" },
      { Recent: [{ Season: "17/18" }] },
      true,
    ],
    ["the biography of an athlete without results", "CISBios", { IBUId: "BTFRA12345" }, { Recent: null }, false],
  ])("%s", (_, path, query, body, final) => {
    expect(isFinalAnswer(path, new URLSearchParams(query), body, NOW)).toBe(final);
  });
});

const FINAL_RESULTS = { Competition: { StatusId: 11 }, Results: [{ IBUId: "BTFRA12345" }] };
const LIVE_RESULTS = { Competition: { StatusId: 1 }, Results: [] };
const RESULTS_PATH = "Results?RaceId=BT2627SWRLCP01SMIN";

/** Answers like the IBU API, with `body` or `status`, and records the URL of every request. */
function stubIBU(body: unknown, status = 200): string[] {
  const requested: string[] = [];
  answer(({ url }) => {
    requested.push(url);
    return Response.json(body, { status });
  });
  return requested;
}

/** Reads `Results` of the race as the cron and the Live Activities do, archiving it. */
function readResults(budget = new SubrequestBudget(), from = env): Promise<unknown> {
  return fetchIBU(from, "Results", { RaceId: "BT2627SWRLCP01SMIN" }, budget);
}

describe("the IBU API's archive", () => {
  it("keys an answer by its endpoint and its sorted query", () => {
    expect(archiveKey("Events", new URLSearchParams({ SeasonId: "2627", Level: "1" }))).toBe(
      "Events?Level=1&SeasonId=2627",
    );
  });

  it("keeps the answers the server reads", async () => {
    stubIBU(FINAL_RESULTS);

    await readResults();

    const archived = await env.IBU_ARCHIVE.get(RESULTS_PATH);
    expect(await archived?.json()).toEqual(FINAL_RESULTS);
    expect(archived?.httpMetadata?.contentType).toBe("application/json");
  });

  it("reads a final answer from the archive without spending a subrequest", async () => {
    const requested = stubIBU(FINAL_RESULTS);
    await readResults();

    expect(await readResults(new SubrequestBudget(0))).toEqual(FINAL_RESULTS);
    expect(requested.length).toBe(1);
  });

  it("keeps reading the IBU API while the archive fails", async () => {
    const logged = vi.spyOn(console, "error").mockImplementation(() => {});
    stubIBU(FINAL_RESULTS);
    const failure = () => Promise.reject(new Error("R2 unavailable"));
    const unavailable = { ...env, IBU_ARCHIVE: { head: failure, get: failure, put: failure } as unknown as R2Bucket };

    expect(await readResults(new SubrequestBudget(), unavailable)).toEqual(FINAL_RESULTS);

    expect(logged).toHaveBeenCalledWith(expect.stringContaining("IBU archive"), expect.any(Error));
  });

  it("doesn't write an unchanged answer again", async () => {
    stubIBU(LIVE_RESULTS);
    await readResults();
    const first = await env.IBU_ARCHIVE.head(RESULTS_PATH);

    await readResults();
    expect((await env.IBU_ARCHIVE.head(RESULTS_PATH))?.version).toBe(first?.version);

    stubIBU(FINAL_RESULTS);
    await readResults();
    const changed = await env.IBU_ARCHIVE.get(RESULTS_PATH);
    expect(changed?.version).not.toBe(first?.version);
    expect(await changed?.json()).toEqual(FINAL_RESULTS);
  });

  /**
   * Answers the first request with `slow`, after another read of the race, answered with
   * `overtaking`, archived its answer meanwhile, as a later cron run or Live Activity can.
   */
  function overtakenRead(slow: unknown, overtaking: unknown): void {
    let requests = 0;
    answer(async () => {
      requests += 1;
      if (requests > 1) return Response.json(overtaking);
      await readResults();
      return Response.json(slow);
    });
  }

  it.each([
    ["nothing", undefined],
    ["an answer that can still change", { ...LIVE_RESULTS, Results: [{ IBUId: "BTNOR1" }] }],
  ])("doesn't replace a final answer archived over %s while it read", async (_, before) => {
    if (before) {
      stubIBU(before);
      await readResults();
    }
    overtakenRead(LIVE_RESULTS, FINAL_RESULTS);

    expect(await readResults()).toEqual(LIVE_RESULTS);

    const archived = await env.IBU_ARCHIVE.head(RESULTS_PATH);
    expect(isArchivedFinal(archived)).toBe(true);
    expect(await (await env.IBU_ARCHIVE.get(RESULTS_PATH))?.json()).toEqual(FINAL_RESULTS);
  });

  it("replaces an answer that can still change, archived while it read a final one", async () => {
    overtakenRead(FINAL_RESULTS, LIVE_RESULTS);

    await readResults();

    expect(isArchivedFinal(await env.IBU_ARCHIVE.head(RESULTS_PATH))).toBe(true);
    expect(await (await env.IBU_ARCHIVE.get(RESULTS_PATH))?.json()).toEqual(FINAL_RESULTS);
  });

  it("archives nothing the IBU API didn't answer", async () => {
    stubIBU(LIVE_RESULTS, 503);

    await expect(readResults()).rejects.toThrow("IBU Results answered 503");

    expect(await env.IBU_ARCHIVE.head(RESULTS_PATH)).toBeNull();
  });
});
