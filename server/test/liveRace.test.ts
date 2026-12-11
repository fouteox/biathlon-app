import { createExecutionContext, runInDurableObject, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vite-plus/test";
import fixture from "../../Packages/BiathlonKit/Tests/BiathlonKitTests/Fixtures/live-race.json";
import worker from "../src/index";
import type { IBUResults, LiveContent } from "../src/live";
import {
  activityOf,
  FEED_FRESH_MS,
  formatRaceGap,
  formatRaceTime,
  liveUpdateFromResults,
  parseRaceTime,
  type LiveAthlete,
  type LiveRaceState,
  type LiveUpdate,
} from "../src/liveRace";
import { RaceActivity } from "../src/raceActivity";
import { snapshot } from "../src/ibu";
import { connect, liveRace, RACE_ID, request, watch } from "./liveSocket";
import { answer } from "./network";

// Shared with the app's BiathlonKit tests, which decode `race` and follow the races these updates make.
const cases: { name: string; results: IBUResults; update: unknown }[] = fixture.fromResults;
const race = fixture.race as LiveRaceState;
// Shared with the app's BiathlonKit tests, which decode each `activity` as part of a Live Activity's state.
const activities = fixture.activities as { name: string; race: LiveRaceState; activity: LiveContent }[];

describe("A race from its results, shared with the app", () => {
  for (const { name, results, update } of cases) {
    it(name, () => {
      expect(liveUpdateFromResults(results)).toEqual(update);
    });
  }

  it("leaves out the shootings it can't read, and the rows without a bib", () => {
    const update = liveUpdateFromResults({
      Results: [
        { Bib: "7", Name: "A", Shootings: "0+x" },
        { Name: "No bib", Shootings: "0+0" },
      ],
    });
    expect(update.athletes).toEqual([{ bib: "7", name: "A", passings: [], shootings: [] }]);
  });

  it("writes times and gaps as the IBU does", () => {
    expect(formatRaceTime(41_200)).toBe("41.2");
    expect(formatRaceTime(1_395_600)).toBe("23:15.6");
    expect(formatRaceTime(4_069_999)).toBe("1:07:49.9");
    expect(formatRaceTime(600_000)).toBe("10:00.0");
    expect(formatRaceGap(1_800)).toBe("+1.8");
    expect(formatRaceGap(80_100)).toBe("+1:20.1");
  });

  it("reads the IBU's times and gaps", () => {
    expect(parseRaceTime("23:15.6")).toBe(1_395_600);
    expect(parseRaceTime("1:07:49.9")).toBe(4_069_900);
    expect(parseRaceTime("+1:20.1")).toBe(80_100);
    expect(parseRaceTime("+1.8")).toBe(1_800);
    expect(parseRaceTime("0.0")).toBe(0);
    expect(parseRaceTime("DNF")).toBeUndefined();
    expect(parseRaceTime(null)).toBeUndefined();
  });
});

describe("What the Live Activity shows of a race as it is run, shared with the app", () => {
  for (const { name, race, activity } of activities) {
    it(name, () => {
      expect(activityOf(race)).toEqual(activity);
    });
  }

  it("shows nothing until the race tells more than its results", () => {
    for (const { results } of cases) {
      expect(activityOf({ points: [], ...liveUpdateFromResults(results) })).toBeUndefined();
    }
  });

  it("shows nobody before anyone passes a point, though someone shoots", () => {
    const shooting = { penalties: 0, done: false };
    expect(
      activityOf({ points: race.points, athletes: [{ bib: "1", name: "A", passings: [], shootings: [shooting] }] }),
    ).toEqual({ leaders: [] });
  });

  it("names the first at a point without a distance by its number, a tie without a gap", () => {
    const point = { id: "S", kind: "shooting" as const };
    const athlete = (bib: string, behind: number) => ({
      bib,
      name: `ATHLETE ${bib}`,
      passings: [{ point: "S", time: 545_100 + behind, rank: 1, behind }],
      shootings: [{ penalties: 0, done: true }],
    });
    expect(activityOf({ points: [point], athletes: [athlete("1", 0), athlete("2", 0)] })).toEqual({
      leaders: [
        { rank: "1", name: "ATHLETE 1", result: "9:05.1" },
        { rank: "1", name: "ATHLETE 2" },
      ],
      point: { kind: "shooting", number: 1 },
      rangeExit: { number: 1, name: "ATHLETE 1", shooting: { penalties: 0, done: true }, rank: 1 },
    });
  });
});

const withAthlete = (bib: string, change: (athlete: LiveAthlete) => LiveAthlete): LiveAthlete[] =>
  race.athletes.map((athlete) => (athlete.bib === bib ? change(athlete) : athlete));

describe("Following a race over a WebSocket", () => {
  it("answers 426 to a request that is no WebSocket", async () => {
    await watch();
    const response = await request(RACE_ID, {});
    expect(response.status).toBe(426);
    expect(response.headers.get("upgrade")).toBe("websocket");
  });

  it("follows only the races the server watches", async () => {
    expect((await request("BT2627SWRLCP03SWXX")).status).toBe(404);
  });

  it("sends an empty race before anything is known of it", async () => {
    await watch();
    const { next } = await connect();
    expect(await next()).toEqual({ type: "race", race: { points: [], athletes: [] } });
  });

  it("sends the whole race on connecting, then only the athletes that change", async () => {
    await watch();
    await liveRace().update(race);
    const { next } = await connect();
    expect(await next()).toEqual({ type: "race", race, updatedAt: expect.any(Number) });

    // The athlete on the range hits her fourth target.
    const athletes = withAthlete("2", (athlete) => ({
      ...athlete,
      shootings: [
        athlete.shootings[0]!,
        {
          lane: 9,
          shots: [true, true, false, true],
          targets: [true, true, true, false, false],
          penalties: 0,
          done: false,
        },
      ],
    }));
    await liveRace().update({ athletes });
    expect(await next()).toEqual({ type: "athletes", athletes: [athletes[1]], updatedAt: expect.any(Number) });

    // The same again changes nothing; new points send the whole race.
    await liveRace().update({ athletes });
    const points = [...race.points, { id: "I3", kind: "split" as const, km: 6.5 }];
    await liveRace().update({ points, athletes });
    expect(await next()).toEqual({ type: "race", race: { points, athletes }, updatedAt: expect.any(Number) });
  });

  it("keeps the athletes in the order they first came", async () => {
    await watch();
    await liveRace().update({ athletes: race.athletes.slice(2) });
    await liveRace().update(race);
    const { next } = await connect();
    const first = await next();
    expect(first.type === "race" && first.race.athletes.map((athlete) => athlete.bib)).toEqual(["3", "4", "1", "2"]);
  });

  it("sends each change to every connection", async () => {
    await watch();
    const [one, two] = [await connect(), await connect()];
    await Promise.all([one.next(), two.next()]);
    await liveRace().update(race);
    expect(await one.next()).toMatchObject({ type: "race", race });
    expect(await two.next()).toMatchObject({ type: "race", race });
  });

  it("closes a connection that sends anything", async () => {
    await watch();
    const { socket, next } = await connect();
    await next();
    const closed = new Promise<CloseEvent>((resolve) => socket.addEventListener("close", resolve));
    socket.send("hello");
    expect((await closed).code).toBe(1003);
  });
});

describe("The race's Live Activity", () => {
  it("is shown each change of what it shows of the race as it is run", async () => {
    const shown = vi.spyOn(RaceActivity.prototype, "showLive");
    await liveRace().update(race);
    // Unchanged, then someone on the range hits a target: the activity shows neither.
    await liveRace().update(race);
    const hit = withAthlete("2", (athlete) => ({
      ...athlete,
      shootings: [athlete.shootings[0]!, { ...athlete.shootings[1]!, shots: [true, true, false, true] }],
    }));
    await liveRace().update({ athletes: hit });
    // She leaves the range second.
    const out = withAthlete("2", (athlete) => ({
      ...athlete,
      passings: [...athlete.passings, { point: "ST2", time: 1_090_200, rank: 2, behind: 8_700 }],
      shootings: [athlete.shootings[0]!, { ...athlete.shootings[1]!, done: true }],
    }));
    await liveRace().update({ athletes: out });

    const [first, second] = [activityOf(race), activityOf({ ...race, athletes: out })];
    expect(shown.mock.calls.map(([content]) => content)).toEqual([first, second]);
    expect(second?.rangeExit).toMatchObject({ number: 2, name: "WEBER A.", rank: 2, behind: "+8.7" });
    expect(await liveRace().activity()).toEqual(second);
  });

  it("shows nothing of a race its results tell", async () => {
    const shown = vi.spyOn(RaceActivity.prototype, "showLive");
    await liveRace().update(liveUpdateFromResults(cases[0]!.results));
    expect(shown).not.toHaveBeenCalled();
    expect(await liveRace().activity()).toBeUndefined();
  });
});

describe("The race's connections", () => {
  it("still hear of each change once one of them is closing", async () => {
    await watch();
    const closing = await connect();
    await closing.next();
    const open = await connect();
    await open.next();

    // The object closes a connection that sends anything.
    closing.socket.send("hello");
    await liveRace().update(race);
    expect(await open.next()).toMatchObject({ type: "race", race });
  });
});

/**
 * The fixture's race as the feed tells it: the finish under the feed's code for it, and nobody
 * dated out of the race, which the race's object does itself.
 */
const fed: LiveRaceState = {
  points: race.points.map((point) => (point.kind === "finish" ? { ...point, id: "FINN" } : point)),
  athletes: race.athletes.map(({ outAt: _outAt, ...athlete }) => ({
    ...athlete,
    passings: athlete.passings.map((passing) => (passing.point === "finish" ? { ...passing, point: "FINN" } : passing)),
  })),
};

/** The fixture's race as its results tell it once it is over, as `liveUpdateFromResults` writes them. */
const finalResults: LiveUpdate = {
  points: [{ id: "finish", kind: "finish" }],
  athletes: [
    // First at the finish in the feed, second once a minute is added for a penalty loop skipped.
    {
      bib: "1",
      ibuId: "BTFRA00000000011",
      name: "MARTIN Lou",
      shortName: "MARTIN L.",
      nation: "FRA",
      start: 1796908500000,
      passings: [{ point: "finish", time: 1_361_200, rank: 2, behind: 48_000 }],
      shootings: [
        { penalties: 0, done: true },
        { penalties: 1, done: true },
      ],
    },
    // Finished while the feed was lost.
    {
      bib: "2",
      ibuId: "BTGER00000000012",
      name: "WEBER Anna",
      shortName: "WEBER A.",
      nation: "GER",
      start: 1796908530000,
      passings: [{ point: "finish", time: 1_313_200, rank: 1, behind: 0 }],
      shootings: [
        { penalties: 0, done: true },
        { penalties: 1, done: true },
      ],
    },
    {
      bib: "3",
      ibuId: "BTNOR00000000013",
      name: "HAUGEN Ida",
      shortName: "HAUGEN I.",
      nation: "NOR",
      start: 1796908560000,
      irm: "DNF",
      passings: [],
      shootings: [],
    },
    {
      bib: "4",
      ibuId: "BTSWE00000000014",
      name: "LUND Elin",
      shortName: "LUND E.",
      nation: "SWE",
      start: 1796908590000,
      irm: "DNF",
      passings: [],
      shootings: [{ penalties: 3, done: true }],
    },
    // Not on the feed's start list.
    {
      bib: "99",
      name: "LATE Entry",
      passings: [{ point: "finish", time: 1_400_000, rank: 3, behind: 86_800 }],
      shootings: [],
    },
  ],
};

/** The feed handed the race nothing for as long as three cron runs: it no longer follows it. */
const feedStopped = (raceId = RACE_ID) =>
  runInDurableObject(liveRace(raceId), (_, state) => state.storage.kv.put("fedAt", Date.now() - FEED_FRESH_MS));

/** The athlete as the race's object stores it now. */
async function stored(bib: string, raceId = RACE_ID): Promise<LiveAthlete | undefined> {
  return (await liveRace(raceId).race())?.race.athletes.find((athlete) => athlete.bib === bib);
}

const fedAthlete = (bib: string) => fed.athletes.find((athlete) => athlete.bib === bib)!;

describe("The race's sources", () => {
  it("keep the results out of what the feed tells while it follows the race", async () => {
    await watch();
    await liveRace().update(race, "feed");
    const { next } = await connect();
    expect(await next()).toMatchObject({ type: "race", race });

    await liveRace().update(liveUpdateFromResults(cases[0]!.results));
    await liveRace().update(finalResults);
    expect(await (await connect()).next()).toMatchObject({ type: "race", race });
  });

  it("keep the race the feed built once it stops: the results tell only who is out, and the ranks and gaps at the finish", async () => {
    await watch();
    await liveRace().update(fed, "feed");
    const { next } = await connect();
    await next();

    await feedStopped();
    const before = Date.now();
    await liveRace().update(finalResults);
    const [martin, weber, haugen] = ["1", "2", "3"].map(fedAthlete);
    expect(await next()).toEqual({
      type: "athletes",
      athletes: [
        // Her time at the finish stays the feed's, and every shot.
        {
          ...martin,
          passings: [...martin!.passings.slice(0, -1), { point: "FINN", time: 1_301_200, rank: 2, behind: 48_000 }],
        },
        // The finish the feed missed, under its code.
        { ...weber, passings: [...weber!.passings, { point: "FINN", time: 1_313_200, rank: 1, behind: 0 }] },
        { ...haugen, irm: "DNF", outAt: expect.any(Number) },
      ],
      updatedAt: expect.any(Number),
    });
    expect((await stored("3"))?.outAt).toBeGreaterThanOrEqual(before);

    // The same results again change nothing; the athletes the feed doesn't know stay out.
    await liveRace().update(finalResults);
    const { race: kept } = (await liveRace().race())!;
    expect(kept.points).toEqual(fed.points);
    expect(kept.athletes.map((athlete) => athlete.bib)).toEqual(["1", "2", "3", "4"]);
    expect(kept.athletes[3]).toEqual({ ...fedAthlete("4"), outAt: expect.any(Number) });
  });

  it("leave a race the feed never told to its results, times included", async () => {
    await watch();
    await liveRace().update(finalResults);
    const corrected: LiveAthlete = {
      ...finalResults.athletes[0]!,
      passings: [{ point: "finish", time: 1_301_200, rank: 1, behind: 0 }],
    };
    await liveRace().update({ ...finalResults, athletes: [corrected] });
    expect(await stored("1")).toEqual(corrected);
  });

  it("note when the feed last handed the race anything at most every 30 seconds, a row written each time", async () => {
    const fedAt = () => runInDurableObject(liveRace(), (_, state) => state.storage.kv.get<number>("fedAt"));
    const setFedAt = (time: number) =>
      runInDurableObject(liveRace(), (_, state) => state.storage.kv.put("fedAt", time));
    const before = Date.now();
    await liveRace().update(race, "feed");
    expect(await fedAt()).toBeGreaterThanOrEqual(before);

    const recently = Date.now() - 29_000;
    await setFedAt(recently);
    await liveRace().update(race, "feed");
    expect(await fedAt()).toBe(recently);

    await setFedAt(Date.now() - 30_000);
    const now = Date.now();
    await liveRace().update(race, "feed");
    expect(await fedAt()).toBeGreaterThanOrEqual(now);
  });
});

describe("An athlete out of the race", () => {
  const out = (bib: string, irm: string | undefined) =>
    fed.athletes.map((athlete) => {
      if (athlete.bib !== bib) return athlete;
      const { irm: _irm, ...rest } = athlete;
      return irm ? { ...rest, irm } : rest;
    });
  const later = () => new Promise((resolve) => setTimeout(resolve, 5));

  it("is dated the first time the race's object knows it, and keeps that date", async () => {
    await watch();
    const before = Date.now();
    await liveRace().update(fed, "feed");
    const after = Date.now();
    const outAt = (await stored("4"))?.outAt;
    expect(outAt).toBeGreaterThanOrEqual(before);
    expect(outAt).toBeLessThanOrEqual(after);
    expect(await stored("3")).toEqual(fedAthlete("3"));

    // The feed tells her out again and again, undated: nothing changes, nothing is sent.
    const { next } = await connect();
    await next();
    await later();
    await liveRace().update(fed, "feed");
    // Then disqualified.
    await later();
    await liveRace().update({ athletes: out("4", "DSQ") }, "feed");
    expect(await next()).toEqual({
      type: "athletes",
      athletes: [{ ...fedAthlete("4"), irm: "DSQ", outAt }],
      updatedAt: expect.any(Number),
    });

    // The results once the feed stops, which tell her out too, then a ruling that clears it.
    await feedStopped();
    await later();
    await liveRace().update(finalResults);
    expect((await stored("4"))?.outAt).toBe(outAt);
    await liveRace().update({
      athletes: finalResults.athletes.map(({ irm: _irm, ...athlete }) => athlete),
    });
    const cleared = await stored("4");
    expect(cleared?.irm).toBeUndefined();
    expect(cleared?.outAt).toBe(outAt);
  });

  it("is dated by the source that tells when, should one", async () => {
    await watch();
    await liveRace().update(race, "feed");
    expect(await stored("4")).toEqual(race.athletes[3]);
    await liveRace().update({ athletes: out("4", "DNF") }, "feed");
    expect((await stored("4"))?.outAt).toBe(race.athletes[3]!.outAt);
  });
});

describe("The race's Live Activity, once the feed stops", () => {
  it("shows the results' leaders once they tell a race the feed built, as when they replaced it", async () => {
    const shown = vi.spyOn(RaceActivity.prototype, "showLive");
    await liveRace().update(fed, "feed");
    expect(await liveRace().activity()).toEqual(activityOf(fed));

    await feedStopped();
    await liveRace().update(finalResults);
    // What the results showed when they replaced the race: nothing of the race as it is run, the
    // activity showing their leaders, which it reads itself (`currentState`).
    const replaced = {
      points: finalResults.points!,
      athletes: fed.athletes.map((athlete) => finalResults.athletes.find((other) => other.bib === athlete.bib)!),
    };
    expect(activityOf(replaced)).toBeUndefined();
    expect(await liveRace().activity()).toBeUndefined();

    // The feed back shows the race as it tells it again, the dates out of the race left out.
    await liveRace().update(fed, "feed");
    expect(await liveRace().activity()).toEqual(activityOf(fed));
    expect(shown.mock.calls.map(([content]) => content)).toEqual([activityOf(fed), activityOf(fed)]);
  });

  it("shows the race again once the feed is back, though it changed nothing", async () => {
    const shown = vi.spyOn(RaceActivity.prototype, "showLive");
    await liveRace().update(fed, "feed");
    await feedStopped();
    await liveRace().update({ points: finalResults.points, athletes: [] });
    expect(await liveRace().activity()).toBeUndefined();

    await liveRace().update(fed, "feed");
    expect(await liveRace().activity()).toEqual(activityOf(fed));
    expect(shown).toHaveBeenCalledTimes(2);
  });

  it("is the same with the athletes' dates out of the race as without", () => {
    const dated = { ...fed, athletes: fed.athletes.map((athlete) => ({ ...athlete, outAt: 1_796_909_190_000 })) };
    expect(activityOf(dated)).toEqual(activityOf(fed));
    expect(JSON.stringify(activityOf(race))).not.toContain("outAt");
  });
});

describe("GET /v1/races/:raceId/race", () => {
  async function get(raceId = RACE_ID): Promise<Response> {
    const ctx = createExecutionContext();
    const response = await worker.fetch(
      new Request(`https://server.test/v1/races/${raceId}/race`, { headers: { "cf-connecting-ip": "192.0.2.10" } }),
      env,
      ctx,
    );
    // The cache is filled once the response is sent.
    await waitOnExecutionContext(ctx);
    return response;
  }

  it("serves the race as stored, as the WebSocket's first message, from the cache for 15 seconds while it is run", async () => {
    await watch();
    await liveRace().update(fed, "feed");
    const served = await get();
    expect(served.status).toBe(200);
    expect(served.headers.get("cache-control")).toBe("public, max-age=15");
    const message = await served.json();
    expect(message).toEqual(await (await connect()).next());
    expect(message).toEqual({
      type: "race",
      race: { ...fed, athletes: expect.any(Array) },
      updatedAt: expect.any(Number),
    });

    // Changed meanwhile: the cache still answers.
    await liveRace().update({ athletes: [{ ...fedAthlete("3"), irm: "DNF" }] }, "feed");
    expect(await (await get()).json()).toEqual(message);
  });

  it("keeps serving the race the feed built once it is over, for an hour once nothing changed it for 10 minutes", async () => {
    const [settled, recent] = ["BT2627SWRLCP03SWIN", "BT2627SWRLCP03SMIN"];
    for (const raceId of [settled, recent]) {
      await watch(raceId);
      await env.DB.prepare("UPDATE races SET status = 'finished' WHERE id = ?1").bind(raceId).run();
      await liveRace(raceId).update(fed, "feed");
      await feedStopped(raceId);
      await liveRace(raceId).update(finalResults);
    }
    await runInDurableObject(liveRace(settled), (_, state) => {
      const stored = state.storage.kv.get<object>("race");
      state.storage.kv.put("race", { ...stored, updatedAt: Date.now() - 10 * 60_000 });
    });

    const [old, fresh] = [await get(settled), await get(recent)];
    expect(old.headers.get("cache-control")).toBe("public, max-age=3600");
    expect(fresh.headers.get("cache-control")).toBe("public, max-age=15");
    for (const response of [old, fresh]) {
      expect(response.status).toBe(200);
      const { race: served } = (await response.json()) as { race: LiveRaceState };
      expect(served.points).toEqual(fed.points);
      expect(served.athletes[0]?.passings.at(-1)).toEqual({ point: "FINN", time: 1_301_200, rank: 2, behind: 48_000 });
    }
  });

  it("keeps a cancelled race on 15 seconds however long unchanged: the calendar can reinstate it", async () => {
    await watch();
    await env.DB.prepare("UPDATE races SET status = 'cancelled' WHERE id = ?1").bind(RACE_ID).run();
    await liveRace().update(fed, "feed");
    await runInDurableObject(liveRace(), (_, state) => {
      const stored = state.storage.kv.get<object>("race");
      state.storage.kv.put("race", { ...stored, updatedAt: Date.now() - 60 * 60_000 });
    });
    const response = await get();
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("public, max-age=15");
    await response.text();
  });

  it("keeps serving a race of a past season, which the calendar forgot and the archive keeps the results of", async () => {
    const past = "BT2526SWRLCP03SWIN";
    await liveRace(past).update(fed, "feed");
    expect((await get(past)).status).toBe(404);
    await env.IBU_ARCHIVE.put(`Results?RaceId=${past}`, "{}");
    await runInDurableObject(liveRace(past), (_, state) => {
      const stored = state.storage.kv.get<object>("race");
      state.storage.kv.put("race", { ...stored, updatedAt: Date.now() - 60 * 60_000 });
    });
    const response = await get(past);
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("public, max-age=3600");
    const { race: served } = (await response.json()) as { race: LiveRaceState };
    expect(served.points).toEqual(fed.points);
  });

  it("answers 404, uncached, for a race the server doesn't watch, and for one nothing is known of yet", async () => {
    for (const raceId of ["BT2627SWRLCP03SWXX", RACE_ID, "%E0"]) {
      if (raceId === RACE_ID) await watch();
      const response = await get(raceId);
      expect(response.status).toBe(404);
      expect(response.headers.get("cache-control")).toBe("no-store");
      await response.text();
    }
    await liveRace().update(fed, "feed");
    expect((await get()).status).toBe(200);
  });
});

describe("The results the Live Activity reads", () => {
  it("go on to the race's live object", async () => {
    await watch();
    const [results] = cases.map((testCase) => testCase.results);
    answer(({ url }) => {
      if (url.includes("biathlonresults.com")) return Response.json(results);
      // The race's Live Activity opens its channels.
      if (url.includes("api-manage-broadcast"))
        return new Response(null, { status: 201, headers: { "apns-channel-id": "c" } });
      return new Response(null, { status: 200 });
    });
    const live = snapshot({
      RaceId: RACE_ID,
      catId: "SW",
      ShortDescription: "Women's 7.5km Sprint",
      StartTime: new Date(Date.now() - 20 * 60_000).toISOString(),
      StatusId: 1,
      IsLive: true,
    });
    await env.RACE_ACTIVITY.getByName(RACE_ID).sync(live, Date.now(), {});
    const { next } = await connect();
    expect(await next()).toMatchObject({ type: "race", race: liveUpdateFromResults(results!) });
  });
});
