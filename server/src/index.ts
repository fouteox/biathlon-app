import { isEnvironment, probe } from "./apns";
import { archivedResponse, archiveKey, bestEffort } from "./archive";
import { ARCHIVER_NAME } from "./archiver";
import {
  deleteOwnedDevice,
  isDeviceToken,
  ownsDevice,
  parseRegistration,
  saveDevice,
  type DeviceRegistration,
} from "./devices";
import {
  deleteOwnedStartToken,
  ownsStartToken,
  parseStartRegistration,
  pruneStarts,
  saveStartToken,
  type StartRegistration,
} from "./liveStarts";
import { isPurpose, issueChallenge } from "./challenges";
import { courseRoute } from "./courses";
import { authorize, pruneKeys, registerKey } from "./keys";
import { correctNations, hasNationCorrections } from "./nations";
import type { RaceStatus } from "./ibu";
import { channelFor, pruneChannels } from "./live";
import { TV_COVERAGE } from "./tvCoverage";
import { claimCronRun, pruneCalendars, pruneRaces, runCron } from "./watcher";

export { IBUArchiver } from "./archiver";
export { LiveFeed } from "./liveFeed";
export { LiveRace } from "./liveRace";
export { PushSender } from "./pushSender";
export { RaceActivity } from "./raceActivity";

export default {
  async fetch(request, env, ctx): Promise<Response> {
    const url = new URL(request.url);
    for (const [pattern, register] of TOKEN_ROUTES) {
      const match = url.pathname.match(pattern);
      if (match) return register(request, env, decodeURIComponent(match[1] ?? "").toLowerCase());
    }

    if (url.pathname === "/v1/app-attest/challenges" && request.method === "POST") {
      const limited = await rateLimited(env.CHALLENGE_RATE_LIMITER, request);
      if (limited) return limited;
      const purpose = url.searchParams.get("purpose");
      if (!isPurpose(purpose)) return json({ error: "purpose must be attest or assert" }, 400);
      return json({ challenge: await issueChallenge(env.APP_ATTEST_SECRET, purpose, Date.now()) }, 201);
    }

    if (url.pathname === "/v1/app-attest/keys" && request.method === "POST") {
      const failure = await registerKey(env, await request.json().catch(() => undefined), Date.now());
      return failure ? json({ error: failure.error }, failure.status) : new Response(null, { status: 204 });
    }

    const channel = url.pathname.match(/^\/v1\/races\/([^/]+)\/channels\/([^/]+)$/);
    if (channel && request.method === "GET") {
      const [, raceId = "", environment = ""] = channel.map(decodeURIComponent);
      if (!isEnvironment(environment)) return json({ error: "invalid environment" }, 400);
      // The channel can change at every cron run: no cache may answer for it, 404 and 410 included.
      const live = await channelFor(env.DB, raceId, environment);
      if (!live) return json({ error: "no channel for this race" }, 404, NO_STORE);
      return "ended" in live
        ? json({ state: live.ended, dismissalDate: live.dismissalDate }, 410, NO_STORE)
        : json(live, 200, NO_STORE);
    }

    const live = url.pathname.match(/^\/v1\/races\/([^/]+)\/live$/);
    if (live && request.method === "GET") return followLive(request, env, decodeURIComponent(live[1] ?? ""));

    const race = url.pathname.match(/^\/v1\/races\/([^/]+)\/race$/);
    if (race && request.method === "GET") return storedRace(request, url, env, ctx, race[1] ?? "");

    if (url.pathname === "/v1/tv-coverage" && request.method === "GET") {
      // Changes only with a deploy: an hour of staleness is harmless.
      return json({ coverage: TV_COVERAGE }, 200, { "cache-control": "public, max-age=3600" });
    }

    const course = courseRoute(request, url);
    if (course) return course;

    if (url.pathname === "/v1/athletes" && request.method === "GET") {
      return athleteIndex(url, env, ctx);
    }

    if (url.pathname === "/v1/health" && request.method === "GET") {
      return json({ apns: await probe("sandbox", env.APNS_TOPIC) });
    }

    if (url.pathname.startsWith("/ibu/") && request.method === "GET") {
      return archivedIBU(request, url, env, ctx);
    }

    return new Response("Not found", { status: 404 });
  },

  async scheduled(controller, env): Promise<void> {
    if (!(await claimCronRun(env.DB, controller.scheduledTime))) return;
    try {
      await runCron(env, controller.scheduledTime);
    } finally {
      // Once a day is enough, and keeps these table scans off every run.
      const time = new Date(controller.scheduledTime);
      if (time.getUTCHours() === 3 && time.getUTCMinutes() === 0) {
        await pruneStarts(env.DB, controller.scheduledTime);
        await pruneKeys(env.DB, controller.scheduledTime);
        // After the starts and the channels that reference the races.
        await pruneChannels(env.DB, controller.scheduledTime);
        await pruneRaces(env.DB, controller.scheduledTime);
        await pruneCalendars(env.DB, controller.scheduledTime);
      }
      // Last: the alerts and the Live Activities don't wait for the archive.
      await env.IBU_ARCHIVER.getByName(ARCHIVER_NAME).crawl(controller.scheduledTime);
    }
  },
} satisfies ExportedHandler<Env>;

/** A token the app registers with a signed `PUT` and unregisters with a signed `DELETE`, owned by the key that registered it. */
interface TokenStore<Registration> {
  parse(token: string, body: unknown): Registration | string;
  owns(db: D1Database, token: string, keyId: string): Promise<boolean>;
  save(db: D1Database, registration: Registration, keyId: string, now: number): Promise<void>;
  delete(db: D1Database, token: string, keyId: string): Promise<void>;
}

const DEVICES: TokenStore<DeviceRegistration> = {
  parse: parseRegistration,
  owns: ownsDevice,
  save: saveDevice,
  delete: deleteOwnedDevice,
};

const LIVE_ACTIVITY_STARTS: TokenStore<StartRegistration> = {
  parse: parseStartRegistration,
  owns: ownsStartToken,
  save: saveStartToken,
  delete: deleteOwnedStartToken,
};

const TOKEN_ROUTES: [RegExp, (request: Request, env: Env, token: string) => Promise<Response>][] = [
  [/^\/v1\/devices\/([^/]+)$/, (request, env, token) => registerToken(request, env, token, DEVICES)],
  [
    /^\/v1\/live-activity-starts\/([^/]+)$/,
    (request, env, token) => registerToken(request, env, token, LIVE_ACTIVITY_STARTS),
  ],
];

async function registerToken<Registration>(request: Request, env: Env, token: string, store: TokenStore<Registration>) {
  if (request.method !== "PUT" && request.method !== "DELETE") return new Response(null, { status: 405 });
  if (!isDeviceToken(token)) return json({ error: "invalid token" }, 400);
  // Read once: the assertion signs these exact bytes.
  const body = new Uint8Array(await request.arrayBuffer());
  const registration = request.method === "PUT" ? store.parse(token, parseJSON(body)) : undefined;
  if (typeof registration === "string") return json({ error: registration }, 400);
  const auth = await authorize(env, request, body, Date.now());
  if ("error" in auth) return json({ error: auth.error }, auth.status);
  if (!(await store.owns(env.DB, token, auth.keyId))) return json({ error: "token registered by another key" }, 403);
  if (registration !== undefined) await store.save(env.DB, registration, auth.keyId, Date.now());
  else await store.delete(env.DB, token, auth.keyId);
  return new Response(null, { status: 204 });
}

/** How long the athletes' index is cached: it changes with the athletes the archiver reads. */
const ATHLETE_INDEX_SECONDS = 3600;

/**
 * Every athlete the archive keeps, whom the app searches on the device: from the archiver's
 * storage, each of whose rows a request reads, so cached, whatever the query.
 */
async function athleteIndex(url: URL, env: Env, ctx: ExecutionContext): Promise<Response> {
  const cache = caches.default;
  const cacheKey = new Request(new URL(url.pathname, url).toString());
  const hit = await cache.match(cacheKey);
  if (hit) return hit;

  const athletes = await env.IBU_ARCHIVER.getByName(ARCHIVER_NAME).athletes();
  const response = json({ athletes }, 200, { "cache-control": `public, max-age=${ATHLETE_INDEX_SECONDS}` });
  ctx.waitUntil(cache.put(cacheKey, response.clone()));
  return response;
}

/**
 * The archive of the IBU API's answers (src/archive.ts), with the IBU API's paths and query
 * strings (`/ibu/Results?RaceId=…`), for the endpoints the app reads. The server alone reads the
 * IBU API, at its own pace, and keeps the archive up to date (src/archiver.ts, src/watcher.ts,
 * src/raceActivity.ts): no request of the app ever reaches the IBU API, and an answer not yet
 * archived is a 404. Each answer is cached for as long as its endpoint can wait, which spares R2's
 * reads, and a client past its rate gets a 429 before any: these requests are anonymous, and their
 * queries the client's. Measured on 2026-10-19, the Cache API works on `*.workers.dev` too
 * (`cf-cache-status: HIT` on the second request).
 */
const CACHE_SECONDS: Record<string, number> = {
  // Read every 20 seconds while the race is live.
  Results: 15,
  Competitions: 60,
  CupResults: 300,
  Events: 3600,
  // A season's standings, the IBU Cup's found there by the app.
  Cups: 3600,
  CISBios: 3600,
  AllResults: 3600,
  // A race's rankings of course, range and shooting times, read with its results.
  AnalyticResults: 60,
};

async function archivedIBU(request: Request, url: URL, env: Env, ctx: ExecutionContext): Promise<Response> {
  const path = url.pathname.slice("/ibu/".length);
  const ttl = CACHE_SECONDS[path];
  if (ttl === undefined) return new Response("Not found", { status: 404 });

  const cache = caches.default;
  const cacheKey = new Request(url.toString());
  const hit = await cache.match(cacheKey);
  if (hit) return hit;
  const limited = await rateLimited(env.ARCHIVE_RATE_LIMITER, request);
  if (limited) return limited;

  const archived = await env.IBU_ARCHIVE.get(archiveKey(path, url.searchParams));
  if (!archived) return new Response("Not found", { status: 404 });
  const headers = { "cache-control": `public, max-age=${ttl}` };
  const raceId = url.searchParams.get("RaceId");
  // The archive kept some before their nations were corrected at import: corrected here too.
  const response =
    path === "Results" && hasNationCorrections(raceId)
      ? json(correctNations(raceId, await archived.json()), 200, headers)
      : archivedResponse(archived, headers);
  ctx.waitUntil(cache.put(cacheKey, response.clone()));
  return response;
}

/**
 * The app's WebSocket to a race of the calendar, which its object (src/liveRace.ts) sends the race
 * as it is run. Only the races the server watches have one: a name the app makes up would
 * otherwise create an object.
 */
async function followLive(request: Request, env: Env, raceId: string): Promise<Response> {
  if (request.headers.get("upgrade")?.toLowerCase() !== "websocket") {
    return json({ error: "a race is followed over a WebSocket" }, 426, { upgrade: "websocket" });
  }
  const limited = await rateLimited(env.LIVE_RATE_LIMITER, request);
  if (limited) return limited;
  const known = await env.DB.prepare("SELECT 1 FROM races WHERE id = ?1").bind(raceId).first();
  if (!known) return json({ error: "no such race" }, 404);
  return env.LIVE_RACE.getByName(raceId).fetch(request);
}

/** How long a race is cached while it is run, or may still change: as long as its results are (`/ibu/Results`). */
const RACE_LIVE_SECONDS = 15;
/**
 * How long once it is finished, unchanged for `RACE_SETTLED_MS`: nothing tells it anything more. Not
 * a cancelled race, which the calendar can reinstate (`RaceActivity`): it stays on `RACE_LIVE_SECONDS`.
 */
const RACE_SETTLED_SECONDS = 3600;
/**
 * The live feed can hand a race its last change sets for 3 minutes after the calendar ends it
 * (`FOLLOW_MS`), and the results tell a race the feed built anything 3 minutes after the feed's
 * last at the earliest (`FEED_FRESH_MS`): a race over and unchanged this long, with a margin, is settled.
 */
const RACE_SETTLED_MS = 10 * 60_000;

/**
 * A race of the calendar as its object (src/liveRace.ts) stores it, live or over, as the first
 * message of its WebSocket: for the app to replay it. Only the races the server watches, as for
 * the WebSocket, or watched in a past season (`replayableStatus`), and a 404 until anything is
 * known of the race, neither cached. Cached for
 * `RACE_LIVE_SECONDS` while it can change, then once finished for `RACE_SETTLED_SECONDS`, whatever the query:
 * a request the cache can't answer reads the race whole from its object, a Durable Object request
 * of the Free plan's 100,000 a day, so it counts against the limiter of the connections to a race.
 */
async function storedRace(
  request: Request,
  url: URL,
  env: Env,
  ctx: ExecutionContext,
  encodedId: string,
): Promise<Response> {
  let raceId: string;
  try {
    raceId = decodeURIComponent(encodedId);
  } catch {
    // A stray "%": no race is named so.
    return json({ error: "no such race" }, 404, NO_STORE);
  }
  const cache = caches.default;
  const cacheKey = new Request(new URL(url.pathname, url).toString());
  const hit = await cache.match(cacheKey);
  if (hit) return hit;
  const limited = await rateLimited(env.LIVE_RATE_LIMITER, request);
  if (limited) return limited;

  const status = await replayableStatus(env, raceId);
  if (!status) return json({ error: "no such race" }, 404, NO_STORE);
  const message = await env.LIVE_RACE.getByName(raceId).race();
  if (!message) return json({ error: "nothing known of this race yet" }, 404, NO_STORE);
  const over = status === "finished" || status === "past";
  const settled = over && Date.now() - (message.updatedAt ?? 0) >= RACE_SETTLED_MS;
  const response = json(message, 200, {
    "cache-control": `public, max-age=${settled ? RACE_SETTLED_SECONDS : RACE_LIVE_SECONDS}`,
  });
  ctx.waitUntil(cache.put(cacheKey, response.clone()));
  return response;
}

/**
 * The status in the calendar of a race the server watches, or `past` for one of a past season,
 * which `pruneRaces` drops from the calendar once its season is over while its object keeps it:
 * the archive keeps its results (`Results?RaceId=`), as of every race the IBU API told. None for
 * any other id, nor when the archive fails, which is logged.
 */
async function replayableStatus(env: Env, raceId: string): Promise<RaceStatus | "past" | undefined> {
  const known = await env.DB.prepare("SELECT status FROM races WHERE id = ?1")
    .bind(raceId)
    .first<{ status: RaceStatus }>();
  if (known) return known.status;
  const results = archiveKey("Results", new URLSearchParams({ RaceId: raceId }));
  return (await bestEffort(env.IBU_ARCHIVE).head(results)) ? "past" : undefined;
}

/**
 * A 429 once the client's IP address went over the limiter's rate (wrangler.jsonc), which
 * Cloudflare counts in each of its locations. Cloudflare advises against keying on the address,
 * which many users can share: the limits are generous for that, but these requests are anonymous
 * and carry nothing else to key on.
 */
async function rateLimited(limiter: RateLimit, request: Request): Promise<Response | undefined> {
  const { success } = await limiter.limit({ key: request.headers.get("cf-connecting-ip") ?? "" });
  // The limiter tells nothing of when its window ends: at most a period later.
  return success ? undefined : json({ error: "too many requests" }, 429, { "retry-after": "60" });
}

function parseJSON(bytes: Uint8Array): unknown {
  try {
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return undefined;
  }
}

const NO_STORE = { "cache-control": "no-store" };

function json(body: unknown, status = 200, headers?: HeadersInit): Response {
  return Response.json(body, { status, headers });
}
