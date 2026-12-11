import { runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { http } from "msw";
import { describe, expect, it, vi } from "vite-plus/test";
import { toBase64 } from "../src/base64";
import { snapshot } from "../src/ibu";
import {
  feedURL,
  LIVE_FEED_SERVERS,
  raceUpdate,
  readChangeSets,
  SessionGraph,
  signalR,
  type ChangeSet,
  type SignalRMessage,
} from "../src/ibuFeed";
import { followLiveFeeds, FOLLOW_MS, isFeedDue, LiveFeed } from "../src/liveFeed";
import { FEED_FRESH_MS, type LiveAthlete, type LiveUpdate } from "../src/liveRace";
import { SubrequestBudget } from "../src/subrequests";
import { runCron } from "../src/watcher";
import fixture from "./fixtures/ibu-feed-session.json";
import { connect, liveRace, watch } from "./liveSocket";
import { answer, network } from "./network";

/**
 * A session of the IBU's live feed, read from it on 2026-12-09 (Vuokatti's para sprints): its
 * state as the feed sends it, cut down to one race, the men's sitting sprint, and four of its
 * starters as they stood when bib 1 had fired two shots of their second shooting; then the feed's
 * two next change sets for them, the range left, then a point passed.
 */
const session = fixture.session;
const RACE = fixture.race;
const init = fixture.init as ChangeSet;
const [rangeLeft, pointPassed] = fixture.changeSets as ChangeSet[];
const SERVER = LIVE_FEED_SERVERS[0]!;

const points = [
  { id: "R1SN", kind: "split", km: 2.37 },
  { id: "I1SN", kind: "shooting", shooting: 1, km: 2.5 },
  { id: "R2SN", kind: "split", km: 4.87 },
  { id: "I2SN", kind: "shooting", shooting: 2, km: 5 },
  { id: "FINN", kind: "finish", km: 7.5 },
];

const clean = {
  shots: [true, true, true, true, true],
  targets: [true, true, true, true, true],
  penalties: 0,
  done: true,
};

/**
 * Bib 1 on the range, two shots in. The times on the range are the feed's times of day, in
 * milliseconds: no departure yet from the second.
 */
const onRange: LiveAthlete = {
  bib: "1",
  ibuId: "BTBRA12808198901",
  name: "DA SILVA MARANGNE Altair",
  shortName: "DA SILVA MARANGNE A.",
  nation: "BRA",
  start: 1796802330000,
  passings: [
    { point: "R1SN", time: 530_800, rank: 17, behind: 139_300 },
    { point: "I1SN", time: 658_200, rank: 16, behind: 196_000 },
    { point: "R2SN", time: 1_261_500, rank: 17, behind: 358_200 },
  ],
  shootings: [
    {
      lane: 7,
      shots: [true, true, true, false, true],
      targets: [true, true, true, false, true],
      penalties: 1,
      done: true,
      arrival: 1_796_802_974_631,
      departure: 1_796_803_026_715,
    },
    {
      lane: 7,
      shots: [true, true],
      targets: [true, true, false, false, false],
      penalties: 0,
      done: false,
      arrival: 1_796_803_828_232,
    },
  ],
};

/** Bib 1 once off the range, two shots missed. */
const offRange: LiveAthlete = {
  ...onRange,
  shootings: [
    onRange.shootings[0]!,
    {
      lane: 7,
      shots: [true, true, true, false, false],
      targets: [true, true, true, false, false],
      penalties: 2,
      done: true,
      arrival: 1_796_803_828_232,
      departure: 1_796_803_864_752,
    },
  ],
};

/** Bib 1 past the second shooting's way out, which the range's exit before it is not. */
const pastShooting: LiveAthlete = {
  ...offRange,
  passings: [...offRange.passings, { point: "I2SN", time: 1_416_000, rank: 17, behind: 436_600 }],
};

const others: LiveAthlete[] = [
  {
    bib: "2",
    ibuId: "BTGBR12105199301",
    name: "TREBLE Cameron",
    shortName: "TREBLE C.",
    nation: "GBR",
    start: 1796802360000,
    passings: [
      { point: "R1SN", time: 696_700, rank: 19, behind: 305_200 },
      { point: "I1SN", time: 954_400, rank: 19, behind: 492_200 },
    ],
    shootings: [
      {
        lane: 14,
        shots: [false, false, true, true, false],
        targets: [false, false, true, true, false],
        penalties: 3,
        done: true,
        arrival: 1_796_803_126_402,
        departure: 1_796_803_207_518,
      },
    ],
  },
  {
    bib: "3",
    ibuId: "BTGBR12509200601",
    name: "GOLEBIEWSKI Adam Joe",
    shortName: "GOLEBIEWSKI A.",
    nation: "GBR",
    start: 1796802390000,
    passings: [
      { point: "R1SN", time: 551_200, rank: 18, behind: 159_700 },
      { point: "I1SN", time: 717_700, rank: 18, behind: 255_500 },
      { point: "R2SN", time: 1_360_700, rank: 18, behind: 457_400 },
      { point: "I2SN", time: 1_454_900, rank: 18, behind: 475_500 },
    ],
    shootings: [
      {
        lane: 14,
        shots: [false, true, true, false, true],
        targets: [false, true, true, false, true],
        penalties: 2,
        done: true,
        arrival: 1_796_802_956_232,
        departure: 1_796_802_998_722,
      },
      { lane: 14, ...clean, arrival: 1_796_803_765_257, departure: 1_796_803_809_408 },
    ],
  },
  {
    bib: "4",
    ibuId: "BTBRA11103199801",
    name: "DOS SANTOS Wesley Vinicius",
    shortName: "DOS SANTOS W.",
    nation: "BRA",
    start: 1796802420000,
    passings: [
      { point: "R1SN", time: 453_400, rank: 13, behind: 61_900 },
      { point: "I1SN", time: 544_000, rank: 12, behind: 81_800 },
      { point: "R2SN", time: 1_044_900, rank: 12, behind: 141_600 },
      { point: "I2SN", time: 1_137_300, rank: 11, behind: 157_900 },
    ],
    shootings: [
      { lane: 8, ...clean, arrival: 1_796_802_917_047, departure: 1_796_802_964_580 },
      { lane: 8, ...clean, arrival: 1_796_803_532_472, departure: 1_796_803_582_653 },
    ],
  },
];

const stateRead = (): SessionGraph => {
  const graph = new SessionGraph();
  graph.apply(init);
  return graph;
};

/** The short key the session's state gives the object whose `property` is `value`. */
const keyOf = (property: string, value: unknown) => init.O!.find((op) => op.X === property && op.V === value)!.I!;

describe("The live feed's texts", () => {
  it("are plain, or compressed after a D", async () => {
    const text = JSON.stringify(rangeLeft);
    // As the feed's server compresses them, with the platform's own deflate.
    const deflated = new Response(new Blob([text]).stream().pipeThrough(new CompressionStream("deflate-raw")));
    const compressed = `D${toBase64(new Uint8Array(await deflated.arrayBuffer()))}`;
    for (const sent of [compressed, `P${text}`, text]) expect(await readChangeSets(sent)).toEqual([rangeLeft]);
  });

  it("hold one change set, or several after their lengths in UTF-16 code units", async () => {
    // "Ø" is one UTF-16 code unit and two UTF-8 bytes.
    const [one, two] = [
      { S: "s", N: 1, O: [{ O: 2, I: "a", T: 12, X: "Name", V: "BØ Johannes" }] },
      { S: "s", N: 2 },
    ];
    const [first, second] = [JSON.stringify(one), JSON.stringify(two)];
    expect(await readChangeSets(`2|${first.length}|${second.length}|${first}${second}`)).toEqual([one, two]);
    expect(await readChangeSets("0|")).toEqual([]);
  });

  it("come from the hub's messages, each ended by a record separator", () => {
    const changeSet = `P${JSON.stringify(rangeLeft)}`;
    expect(
      signalR.messages(`{}\u001e{"type":1,"target":"newChangeSet","arguments":[${JSON.stringify(changeSet)}]}\u001e`),
    ).toEqual([{}, { type: 1, target: "newChangeSet", arguments: [changeSet] }]);
  });
});

describe("A session of the live feed", () => {
  it("tells a race as it stood: someone on the range, the others past a shooting or on the course", () => {
    expect(raceUpdate(stateRead(), RACE)).toEqual({ points, athletes: [onRange, ...others] });
  });

  it("follows its change sets: the last shots and the range left, then a point passed", () => {
    const graph = stateRead();
    graph.apply(rangeLeft!);
    expect(raceUpdate(graph, RACE)?.athletes[0]).toEqual(offRange);
    graph.apply(pointPassed!);
    expect(raceUpdate(graph, RACE)?.athletes[0]).toEqual(pastShooting);
  });

  it("times the range from the feed's times of day, in microseconds", () => {
    const [first, second] = raceUpdate(stateRead(), RACE)!.athletes[0]!.shootings;
    // The feed's own time on the range, `S1TM`, is 52084616 µs.
    expect(first!.departure! - first!.arrival!).toBe(52_084);
    expect(new Date(first!.arrival!).toISOString()).toBe("2026-12-09T07:56:14.631Z");
    expect(second).not.toHaveProperty("departure");
  });

  it("leaves out the distances and the times on the range the feed doesn't give", () => {
    const graph = stateRead();
    const cleared = (property: string, value: number) => ({ O: 2, I: keyOf(property, value), X: property, V: null });
    graph.apply({
      O: [
        cleared("MetersFromStart", 7500),
        cleared("ArrivalTime", 1_796_802_974_630_602),
        cleared("DepartureTime", 1_796_803_026_715_218),
      ],
    });
    const update = raceUpdate(graph, RACE)!;
    expect(update.points?.at(-1)).toStrictEqual({ id: "FINN", kind: "finish" });
    expect(update.athletes[0]!.shootings[0]).toStrictEqual({
      lane: 7,
      shots: [true, true, true, false, true],
      targets: [true, true, true, false, true],
      penalties: 1,
      done: true,
    });
  });

  it("tells nothing of a race it doesn't hold, nor of a relay, which its results tell for now", () => {
    const graph = stateRead();
    expect(raceUpdate(graph, "BT2627SWRLCP03SWSP")).toBeUndefined();
    // The other race of the session, which the fixture holds without its timing points nor its
    // starters, as a race the feed has yet to draw: its results tell it meanwhile.
    expect(raceUpdate(graph, fixture.otherRace)).toBeUndefined();
    graph.apply({ O: [{ O: 2, I: keyOf("IBURaceId", RACE), T: 8, X: "NrLegs", V: 4 }] });
    expect(raceUpdate(graph, RACE)).toBeUndefined();
  });

  it("applies short keys, escaped strings, entries, removals, resets and disposals as the feed's client does", () => {
    const graph = new SessionGraph();
    graph.apply({
      O: [
        { O: 7, X: "$:0", V: "root" },
        { O: 7, X: "$:1", V: "Siwidata.Sessions.Model.RaceSession, Siwidata.Sessions" },
        { O: 1, I: "$:0", N: "$:1", T: 1 },
        { O: 2, I: "$:0", T: 12, X: "Name", V: "$:$:not a key, $:$: kept" },
        { O: 2, I: "$:0", T: 12, X: "Type", V: "$:1" },
        { O: 2, I: "$:0", T: 14, X: "Points", V: "78,77" },
        { O: 1, I: "list", N: "List", T: 2 },
        { O: 1, I: "dict", N: "Dict", T: 3 },
        { O: 1, I: "a", N: "Item", T: 1 },
        { O: 1, I: "b", N: "Item", T: 1 },
        { O: 2, I: "$:0", T: 2, X: "List", V: "list" },
        { O: 2, I: "$:0", T: 3, X: "Dict", V: "dict" },
        { O: 4, I: "list", T: 1, V: "a" },
        { O: 4, I: "list", T: 1, V: "b" },
        { O: 5, I: "list", T: 1, V: "a" },
        { O: 4, I: "dict", T: 17, V: '{"KT":12,"VT":1,"KV":"A","VV":"a"}' },
        { O: 4, I: "dict", T: 17, V: '{"KT":12,"VT":1,"KV":"B","VV":"b"}' },
        { O: 5, I: "dict", T: 17, V: '{"KT":12,"VT":1,"KV":"A","VV":"a"}' },
      ],
    });
    const root = graph.root!;
    expect([root.string("Name"), root.string("Type"), root.number("Points")]).toEqual([
      "$:not a key, $:$: kept",
      "Siwidata.Sessions.Model.RaceSession, Siwidata.Sessions",
      78.77,
    ]);
    expect(
      root
        .node("List")
        ?.items()
        .map((item) => item.isSame("b")),
    ).toEqual([true]);
    expect(
      root
        .node("Dict")
        ?.entries()
        .map(([key]) => key),
    ).toEqual(["B"]);

    graph.apply({
      O: [
        { O: 6, I: "dict" },
        { O: 3, I: "b" },
      ],
    });
    expect(root.node("Dict")?.entries()).toEqual([]);
    expect(root.node("List")?.items()).toEqual([]);
  });
});

const iso = (time: number) => new Date(time).toISOString();

describe("The races the feed follows", () => {
  const race = (status: string, startsIn: number) =>
    snapshot({
      RaceId: RACE,
      catId: "IM",
      ShortDescription: "Men's 7.5km Sprint Sitting",
      StartTime: iso(Date.now() + startsIn),
      StatusId: status === "live" ? 1 : status === "finished" ? 11 : 0,
      IsLive: status === "live",
    });

  it("are those about to start or under way", () => {
    const now = Date.now();
    expect(isFeedDue(race("scheduled", 5 * 60_000), now)).toBe(true);
    expect(isFeedDue(race("scheduled", 20 * 60_000), now)).toBe(false);
    expect(isFeedDue(race("live", -30 * 60_000), now)).toBe(true);
    expect(isFeedDue(race("finished", -30 * 60_000), now)).toBe(false);
    // The calendar never told the race was over.
    expect(isFeedDue(race("live", -5 * 60 * 60_000), now)).toBe(false);
  });

  it("are followed in their session, on the first server that lists it", async () => {
    const follow = vi.spyOn(LiveFeed.prototype, "follow").mockResolvedValue();
    const [first, second] = LIVE_FEED_SERVERS;
    network.use(
      http.get(feedURL.status(first!), () => Response.json({ Sessions: [] })),
      http.get(feedURL.status(second!), () =>
        Response.json({
          Sessions: [
            { SessionId: "controlsession", IsActive: true, MetaInfo: "" },
            { SessionId: session, IsActive: true, MetaInfo: `BTH:${RACE};${fixture.otherRace}` },
          ],
        }),
      ),
    );
    const now = Date.now();
    await followLiveFeeds(
      env,
      [race("live", -10 * 60_000), race("scheduled", 60 * 60_000)],
      now,
      new SubrequestBudget(),
    );
    expect(follow.mock.calls).toEqual([[second, [RACE], now]]);
  });

  it("are followed at each cron run, from the races of the calendar", async () => {
    const follow = vi.spyOn(LiveFeed.prototype, "follow").mockResolvedValue();
    const now = Date.now();
    const day = 24 * 60 * 60_000;
    answer(({ url }) => {
      if (url.includes("/Events?"))
        return Response.json([{ EventId: "PB2627SWRLCP01", StartDate: iso(now - day), EndDate: iso(now + day) }]);
      if (url.includes("/Competitions?"))
        return Response.json([
          { RaceId: RACE, ShortDescription: "Men's 7.5km Sprint Sitting", StartTime: iso(now - 600_000), IsLive: true },
        ]);
      if (url === feedURL.status(SERVER))
        return Response.json({ Sessions: [{ SessionId: session, IsActive: true, MetaInfo: `BTH:${RACE}` }] });
      // The race's Live Activity, which reads its results and opens its channels.
      return new Response(null, { status: 503 });
    });
    await runCron(env, now);
    expect(follow.mock.calls).toEqual([[SERVER, [RACE], now]]);
  });
});

describe("Following a session of the live feed", () => {
  const feed = () => env.LIVE_FEED.getByName(session);

  /**
   * The feed's SignalR hub, which answers the object's upgrade as a Worker would: what it
   * receives, what it sends, and whether its end of the socket was closed. It answers the join with
   * a completion, `joinError` if any, then sends `joined`.
   */
  function hub({ joined = [], joinError }: { joined?: ChangeSet[]; joinError?: string } = {}) {
    const received: string[] = [];
    let socket: WebSocket | undefined;
    let closed = false;
    const { promise: sentJoined, resolve } = Promise.withResolvers<void>();
    const frame = (message: SignalRMessage) => JSON.stringify(message) + "\u001e";
    const changeSetFrame = (changeSet: ChangeSet) =>
      frame({ type: 1, target: "newChangeSet", arguments: [`P${JSON.stringify(changeSet)}`] });
    network.use(
      http.get(feedURL.hub(SERVER), () => {
        const [client, server] = Object.values(new WebSocketPair()) as [WebSocket, WebSocket];
        server.accept();
        server.addEventListener("message", ({ data }) => {
          received.push(String(data));
          if (data === signalR.handshake) server.send(frame({}));
          if (data === signalR.join(session)) {
            server.send(frame({ type: 3, invocationId: "0", ...(joinError ? { error: joinError } : {}) }));
            for (const changeSet of joined) server.send(changeSetFrame(changeSet));
            resolve();
          }
        });
        server.addEventListener("close", () => (closed = true));
        socket = server;
        return new Response(null, { status: 101, webSocket: client });
      }),
    );
    // The hub's end of the socket belongs to the object, whose request opened it.
    const send = (message: SignalRMessage) => runInDurableObject(feed(), () => socket!.send(frame(message)));
    const changeSet = (changeSet: ChangeSet) =>
      runInDurableObject(feed(), () => socket!.send(changeSetFrame(changeSet)));
    return { received, send, changeSet, sentJoined, closed: () => closed };
  }
  type Hub = ReturnType<typeof hub>;

  /**
   * The feed's server: the session's state, once `ready` (resolved in the object, as the hub's
   * events are), then the change sets after the last applied.
   */
  function server(options: { state?: ChangeSet; missed?: ChangeSet[]; ready?: Promise<void> } = {}) {
    const asked: unknown[] = [];
    network.use(
      http.get(feedURL.session(SERVER, session), async () => {
        await options.ready;
        return new Response(JSON.stringify(options.state ?? init));
      }),
      http.post(feedURL.changeSetsAfter(SERVER, session), async ({ request }) => {
        asked.push(await request.json());
        const texts = (options.missed ?? []).map((changeSet) => JSON.stringify(changeSet));
        return new Response(`${texts.length}|${texts.map((text) => text.length).join("|")}|${texts.join("")}`);
      }),
    );
    return asked;
  }

  /** The app's socket to the race, past the race as stored before the feed: none. */
  async function follower() {
    await watch(RACE);
    const app = await connect(RACE);
    expect(await app.next()).toEqual({ type: "race", race: { points: [], athletes: [] } });
    return app;
  }

  const raceMessage = (athletes: LiveAthlete[]) => ({
    type: "race",
    race: { points, athletes },
    updatedAt: expect.any(Number),
  });
  const athletesMessage = (athletes: LiveAthlete[]) => ({ type: "athletes", athletes, updatedAt: expect.any(Number) });

  /**
   * Has the object let the session go, as it does once no cron run followed it for a while: the
   * object outlives the test, and would keep this test's socket. The hub's events run in the
   * object's context, which a promise they resolve would hand on to the test: the test looks.
   */
  const letGo = async (closed: () => boolean) => {
    await feed().follow(SERVER, [RACE], Date.now() - FOLLOW_MS);
    await vi.waitFor(() => expect(closed()).toBe(true));
  };

  it("hands the race what the feed tells, then each change set the hub sends", async () => {
    const { received, changeSet, closed } = hub();
    server();
    const app = await follower();

    await feed().follow(SERVER, [RACE], Date.now());
    expect(await app.next()).toEqual(raceMessage([onRange, ...others]));
    expect(received).toEqual([signalR.handshake, signalR.join(session)]);

    await changeSet(rangeLeft!);
    expect(await app.next()).toEqual(athletesMessage([offRange]));
    await letGo(closed);
  });

  it("applies the change sets the hub sends while it reads the session, once read", async () => {
    const { sentJoined, closed } = hub({ joined: [rangeLeft!] });
    server({ ready: sentJoined });
    const app = await follower();

    await feed().follow(SERVER, [RACE], Date.now());
    expect(await app.next()).toEqual(raceMessage([offRange, ...others]));
    await letGo(closed);
  });

  it.each([
    ["a keep-alive tells of one the hub didn't send", { S: session, N: pointPassed!.N, C: 3, G: init.G }],
    ["one comes after a gap", pointPassed!],
  ])("reads again the change sets missed when %s", async (_, sent) => {
    const { changeSet, closed } = hub();
    const asked = server({ missed: [rangeLeft!, pointPassed!] });
    const app = await follower();
    await feed().follow(SERVER, [RACE], Date.now());
    await app.next();

    await changeSet(sent);
    expect(await app.next()).toEqual(athletesMessage([pastShooting]));
    expect(asked).toEqual([{ LastChangeSetId: init.N, Guid: init.G }]);
    await letGo(closed);
  });

  it.each<{
    when: string;
    hub?: Parameters<typeof hub>[0];
    missed?: ChangeSet[];
    /** What the hub does once the race was handed what the feed tells. */
    end?: (hub: Hub) => Promise<void>;
  }>([
    { when: "the hub refuses to join the session's group", hub: { joinError: "Unknown session" } },
    { when: "the hub closes the connection", end: (hub) => hub.send({ type: 7, error: "Server is shutting down" }) },
    {
      when: "the server starts the session again",
      end: (hub) => hub.changeSet({ ...rangeLeft!, G: "another instance" }),
    },
    {
      when: "the server started the session again while it was read",
      hub: { joined: [{ ...rangeLeft!, G: "another instance" }] },
    },
    { when: "the hub sends the session's state again", end: (hub) => hub.changeSet({ ...init, N: pointPassed!.N }) },
    { when: "the server can't fill a gap", end: (hub) => hub.changeSet(pointPassed!), missed: [] },
    {
      when: "a change set can't be applied",
      end: (hub) => hub.changeSet({ ...rangeLeft!, O: [{ O: 4, I: keyOf("IBURaceId", RACE), T: 17, V: "{not JSON" }] }),
    },
  ])(
    "lets the session go when $when, for the next cron run to read it again",
    async ({ hub: options, missed, end }) => {
      const hubEnd = hub(options);
      server({ missed, ready: options?.joined && hubEnd.sentJoined });
      const app = end && (await follower());
      await feed().follow(SERVER, [RACE], Date.now());
      if (end) {
        await app!.next();
        await end(hubEnd);
      }
      await vi.waitFor(() => expect(hubEnd.closed()).toBe(true), { timeout: 3000 });
    },
  );

  it("keeps a connection that lives when a cron run finds the session on the other server", async () => {
    const { changeSet, closed } = hub();
    server();
    const app = await follower();
    await feed().follow(SERVER, [RACE], Date.now());
    await app.next();

    await feed().follow(LIVE_FEED_SERVERS[1]!, [RACE], Date.now());
    await changeSet(rangeLeft!);
    expect(await app.next()).toEqual(athletesMessage([offRange]));
    await letGo(closed);
  });

  it("leaves the race it built to its object once it stops following it, which its results don't replace", async () => {
    const { changeSet, closed } = hub();
    server();
    const app = await follower();
    await feed().follow(SERVER, [RACE], Date.now());
    await app.next();

    // No cron run followed the race for 3 minutes, and its results came, which know none of its athletes.
    await runInDurableObject(liveRace(RACE), (_, state) => state.storage.kv.put("fedAt", Date.now() - FEED_FRESH_MS));
    const results: LiveUpdate = { points: [{ id: "finish", kind: "finish" }], athletes: [] };
    await liveRace(RACE).update(results);
    expect(await (await connect(RACE)).next()).toEqual(raceMessage([onRange, ...others]));

    // The feed back hands the race on as it changes.
    await feed().follow(SERVER, [RACE], Date.now());
    await changeSet(rangeLeft!);
    expect(await app.next()).toEqual(athletesMessage([offRange]));
    await letGo(closed);
  });

  it("keeps the race's results from replacing it while it follows the race", async () => {
    const { closed } = hub();
    server();
    const app = await follower();
    await feed().follow(SERVER, [RACE], Date.now());
    await app.next();

    await liveRace(RACE).update({ points: [{ id: "finish", kind: "finish" }], athletes: [] });
    expect(await (await connect(RACE)).next()).toEqual(raceMessage([onRange, ...others]));
    await letGo(closed);
  });

  it("leaves a relay to its results, and logs its form once", async () => {
    const log = vi.spyOn(console, "log");
    const relay = { ...init, O: [...init.O!, { O: 2, I: keyOf("IBURaceId", RACE), T: 8, X: "NrLegs", V: 4 }] };
    const { closed } = hub();
    server({ state: relay });
    const app = await follower();

    await feed().follow(SERVER, [RACE], Date.now());
    // From the alarm, a second after the session is read.
    await vi.waitFor(
      () => expect(log).toHaveBeenCalledWith("Relay in the live feed, not followed yet", RACE, expect.any(String)),
      { timeout: 3000 },
    );
    // A cron run follows the race again, and has the object hand it what it is.
    await feed().follow(SERVER, [RACE], Date.now());
    const logged = log.mock.calls.filter(([message]) => message === "Relay in the live feed, not followed yet");
    expect(logged).toHaveLength(1);
    expect(JSON.parse(logged[0]![2] as string)).toMatchObject({
      data: {
        type: "RealTimeObservableDictionary",
        entries: { R1SN: { type: "UnitPassing", props: { IntermediateNr: 1 } } },
      },
      starter: { type: "Starter", props: { Bib: "1", RaceData: { type: "RealTimeObservableDictionary" } } },
    });

    const results: LiveUpdate = { points: [{ id: "finish", kind: "finish" }], athletes: [] };
    await liveRace(RACE).update(results);
    expect(await app.next()).toEqual({ type: "race", race: results, updatedAt: expect.any(Number) });
    await letGo(closed);
  });
});
