import { createExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import fixture from "../../Packages/BiathlonKit/Tests/BiathlonKitTests/Fixtures/live-race.json";
import worker from "../src/index";
import type { IBUResults, LiveContent } from "../src/live";
import {
  activityOf,
  formatRaceGap,
  formatRaceTime,
  liveUpdateFromResults,
  parseRaceTime,
  type LiveAthlete,
  type LiveMessage,
  type LiveRaceState,
} from "../src/liveRace";
import { RaceActivity } from "../src/raceActivity";
import { snapshot } from "../src/ibu";
import { answer } from "./network";

// Shared with the app's BiathlonKit tests, which decode `race` and follow the races these updates make.
const cases: { name: string; results: IBUResults; update: unknown }[] = fixture.fromResults;
const race = fixture.race as LiveRaceState;
// Shared with the app's BiathlonKit tests, which decode each `activity` as part of a Live Activity's state.
const activities = fixture.activities as { name: string; race: LiveRaceState; activity: LiveContent }[];
const RACE_ID = "BT2627SWRLCP03SWSP";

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

/** Stores the race in the watcher's table, which only lets the app follow the races it watches. */
async function watch(raceId = RACE_ID): Promise<void> {
  await env.DB.prepare(
    "INSERT INTO races (id, category, name, start_time, status, updated_at) VALUES (?1, 'SW', 'Women''s 7.5km Sprint', '2026-12-10T13:15:00Z', 'live', 0)",
  )
    .bind(raceId)
    .run();
}

const request = (raceId = RACE_ID, headers: HeadersInit = { upgrade: "websocket" }) =>
  worker.fetch(new Request(`https://server.test/v1/races/${raceId}/live`, { headers }), env, createExecutionContext());

/** The sockets a test opened, closed after it once the object answered their Close frame. */
const sockets: WebSocket[] = [];
afterEach(async () => {
  const open = sockets.splice(0).filter((socket) => socket.readyState === WebSocket.OPEN);
  await Promise.all(
    open.map((socket) => {
      const closed = new Promise((resolve) => socket.addEventListener("close", resolve));
      socket.close(1000, "Test over");
      return closed;
    }),
  );
});

/** The app's end of a WebSocket to the race, and the messages it receives. */
async function connect(
  raceId = RACE_ID,
): Promise<{ socket: WebSocket; messages: LiveMessage[]; next: () => Promise<LiveMessage> }> {
  const response = await request(raceId);
  expect(response.status).toBe(101);
  const socket = response.webSocket!;
  sockets.push(socket);
  const messages: LiveMessage[] = [];
  const waiting: ((message: LiveMessage) => void)[] = [];
  socket.addEventListener("message", (event) => {
    const message = JSON.parse(event.data as string) as LiveMessage;
    const resolve = waiting.shift();
    if (resolve) resolve(message);
    else messages.push(message);
  });
  socket.accept();
  const next = () => {
    const message = messages.shift();
    return message ? Promise.resolve(message) : new Promise<LiveMessage>((resolve) => waiting.push(resolve));
  };
  return { socket, messages, next };
}

const liveRace = (raceId = RACE_ID) => env.LIVE_RACE.getByName(raceId);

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
