import { runInDurableObject } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { http, ws } from "msw";
import { describe, expect, it, vi } from "vite-plus/test";
import { snapshot } from "../src/ibu";
import {
  decodeFeedText,
  feedURL,
  LIVE_FEED_SERVERS,
  raceUpdate,
  SessionGraph,
  signalR,
  splitChangeSets,
  type ChangeSet,
} from "../src/ibuFeed";
import { followLiveFeeds, FOLLOW_MS, isFeedDue, LiveFeed } from "../src/liveFeed";
import type { LiveAthlete, LiveUpdate } from "../src/liveRace";
import { SubrequestBudget } from "../src/subrequests";
import fixture from "./fixtures/ibu-feed-session.json";
import { connect, liveRace, watch } from "./liveSocket";
import { network } from "./network";

/**
 * A session of the IBU's live feed, read from it on 2026-12-09 (Vuokatti's para sprints): its
 * state as the feed sends it, cut down to one race, the men's sitting sprint, and four of its
 * starters as they stood when bib 1 had fired two shots of his second shooting; then the feed's
 * two next change sets for him, the range left, then a point passed.
 */
const session = fixture.session;
const RACE = fixture.race;
const init = fixture.init as ChangeSet;
const [rangeLeft, pointPassed] = fixture.changeSets as ChangeSet[];
const SERVER = LIVE_FEED_SERVERS[0]!;

const points = [
  { id: "R1SN", kind: "split", km: 2.37 },
  { id: "I1SN", kind: "shooting", shooting: 1 },
  { id: "R2SN", kind: "split", km: 4.87 },
  { id: "I2SN", kind: "shooting", shooting: 2 },
  { id: "FINN", kind: "finish" },
];

const clean = {
  shots: [true, true, true, true, true],
  targets: [true, true, true, true, true],
  penalties: 0,
  done: true,
};

/** Bib 1 on the range, two shots in. */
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
    },
    { lane: 7, shots: [true, true], targets: [true, true, false, false, false], penalties: 0, done: false },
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
      },
      { lane: 14, ...clean },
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
      { lane: 8, ...clean },
      { lane: 8, ...clean },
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
    const deflated = new Response(new Blob([text]).stream().pipeThrough(new CompressionStream("deflate-raw")));
    const base64 = btoa(String.fromCharCode(...new Uint8Array(await deflated.arrayBuffer())));
    expect(await decodeFeedText(`D${base64}`)).toBe(text);
    expect(await decodeFeedText(`P${text}`)).toBe(text);
    expect(await decodeFeedText(text)).toBe(text);
  });

  it("hold one change set, or several after their lengths in UTF-16 code units", () => {
    const [one, two] = [
      { S: "s", N: 1, O: [{ O: 2, I: "a", T: 12, X: "Name", V: "BØ Johannes" }] },
      { S: "s", N: 2 },
    ];
    const [first, second] = [JSON.stringify(one), JSON.stringify(two)];
    expect(splitChangeSets(first)).toEqual([one]);
    expect(splitChangeSets(`2|${first.length}|${second.length}|${first}${second}`)).toEqual([one, two]);
    expect(splitChangeSets("")).toEqual([]);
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

  it("tells nothing of a race it doesn't hold, nor of a relay, which its results tell for now", () => {
    const graph = stateRead();
    expect(raceUpdate(graph, "BT2627SWRLCP03SWSP")).toBeUndefined();
    expect(raceUpdate(graph, fixture.otherRace)).toEqual({ points: [], athletes: [] });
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
        { O: 2, I: "$:0", T: 12, X: "Name", V: "$:$:not a key" },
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
      "$:not a key",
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

describe("The races the feed follows", () => {
  const race = (status: string, startsIn: number) =>
    snapshot({
      RaceId: RACE,
      catId: "IM",
      ShortDescription: "Men's 7.5km Sprint Sitting",
      StartTime: new Date(Date.now() + startsIn).toISOString(),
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
});

describe("Following a session of the live feed", () => {
  /** The hub's end of the object's socket: what it receives, and what it sends. */
  function hub() {
    const received: string[] = [];
    const link = ws.link(feedURL.hub(SERVER).replace(/^https/, "wss"));
    let send: (text: string) => void = () => {};
    let closed = false;
    network.use(
      link.addEventListener("connection", ({ client }) => {
        send = (text) => client.send(text);
        client.addEventListener("message", (event) => {
          received.push(String(event.data));
        });
        client.addEventListener("close", () => (closed = true));
        // Ends the handshake ahead: the hub's end of the socket only takes what it receives once it sent something.
        client.send("{}\u001e");
      }),
    );
    // The hub's end of the socket belongs to the object, which opened it.
    const changeSet = (changeSet: ChangeSet) =>
      runInDurableObject(feed(), () =>
        send(
          JSON.stringify({ type: 1, target: "newChangeSet", arguments: [`P${JSON.stringify(changeSet)}`] }) + "\u001e",
        ),
      );
    return { received, changeSet, closed: () => closed };
  }

  /** The feed's server: the session's state, then the change sets after the last applied. */
  function server(missed: ChangeSet[] = []) {
    const asked: unknown[] = [];
    network.use(
      http.get(feedURL.session(SERVER, session), () => new Response(JSON.stringify(init))),
      http.post(feedURL.changeSetsAfter(SERVER, session), async ({ request }) => {
        asked.push(await request.json());
        const texts = missed.map((changeSet) => JSON.stringify(changeSet));
        return new Response(`${texts.length}|${texts.map((text) => text.length).join("|")}|${texts.join("")}`);
      }),
    );
    return asked;
  }

  const feed = () => env.LIVE_FEED.getByName(session);

  /**
   * Has the object let the session go, as no cron run would follow it for a while: the object
   * outlives the test, and would keep the hub's socket of this test's. The hub's events run in the
   * object's context, which a promise they resolve would hand on to the test: the test looks.
   */
  const letGo = async (closed: () => boolean) => {
    await feed().follow(SERVER, [RACE], Date.now() - FOLLOW_MS);
    await vi.waitFor(() => expect(closed()).toBe(true));
  };

  it("hands the race what the feed tells, then each change, and reads again the change sets missed", async () => {
    const { received, changeSet, closed } = hub();
    const asked = server([pointPassed!]);
    await watch(RACE);
    const app = await connect(RACE);
    expect(await app.next()).toEqual({ type: "race", race: { points: [], athletes: [] } });

    await feed().follow(SERVER, [RACE], Date.now());
    expect(await app.next()).toEqual({
      type: "race",
      race: { points, athletes: [onRange, ...others] },
      updatedAt: expect.any(Number),
    });
    expect(received).toEqual([signalR.handshake, signalR.join(session)]);

    await changeSet(rangeLeft!);
    expect(await app.next()).toEqual({ type: "athletes", athletes: [offRange], updatedAt: expect.any(Number) });

    // A keep-alive tells of a change set the hub didn't send.
    await changeSet({ S: session, N: pointPassed!.N, C: 3, G: init.G });
    expect(await app.next()).toEqual({ type: "athletes", athletes: [pastShooting], updatedAt: expect.any(Number) });
    expect(asked).toEqual([{ LastChangeSetId: rangeLeft!.N, Guid: init.G }]);
    await letGo(closed);
  });

  it("lets the session go once no cron run followed it for a while", async () => {
    const { closed } = hub();
    server();
    await feed().follow(SERVER, [RACE], Date.now());
    await letGo(closed);
  });

  it("keeps the race's results from replacing it while it follows the race", async () => {
    const { closed } = hub();
    server();
    await watch(RACE);
    await feed().follow(SERVER, [RACE], Date.now());
    const app = await connect(RACE);
    while (((await app.next()) as { race?: LiveUpdate }).race?.points?.length !== points.length);
    await liveRace(RACE).update({ points: [{ id: "finish", kind: "finish" }], athletes: [] });
    expect(await (await connect(RACE)).next()).toMatchObject({ type: "race", race: { points } });
    await letGo(closed);
  });
});
