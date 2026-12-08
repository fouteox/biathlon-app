import { createExecutionContext, runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, describe, expect, it } from "vite-plus/test";
import fixture from "../../Packages/BiathlonKit/Tests/BiathlonKitTests/Fixtures/live-race.json";
import worker from "../src/index";
import type { IBUResults } from "../src/live";
import {
  liveUpdateFromResults,
  parseRaceTime,
  type LiveAthlete,
  type LiveMessage,
  type LiveRaceState,
} from "../src/liveRace";
import { syncRace } from "../src/raceActivity";
import { snapshot } from "../src/ibu";
import { answer } from "./network";

// Shared with the app's BiathlonKit tests, which decode `race` and follow the races these updates make.
const cases: { name: string; results: IBUResults; update: unknown }[] = fixture.fromResults;
const race = fixture.race as LiveRaceState;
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
    await runInDurableObject(env.RACE_ACTIVITY.getByName(RACE_ID), (_, state) =>
      syncRace(env, state.storage, RACE_ID, Date.now(), Date.now() + 60_000, { race: live, providerTokens: {} }),
    );
    const { next } = await connect();
    expect(await next()).toMatchObject({ type: "race", race: liveUpdateFromResults(results!) });
  });
});
