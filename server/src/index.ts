import { isEnvironment, probe } from "./apns";
import { archivedResponse, archiveKey, bestEffort, isArchivedFinal } from "./archive";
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
import { archiveAnswer, IBU_BASE_URL, requestIBU } from "./ibu";
import { isPurpose, issueChallenge } from "./challenges";
import { hex } from "./hex";
import { authorize, pruneKeys, registerKey } from "./keys";
import { channelFor, pruneChannels } from "./live";
import { TV_COVERAGE } from "./tvCoverage";
import { claimCronRun, pruneRaces, runCron } from "./watcher";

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

    if (url.pathname === "/v1/tv-coverage" && request.method === "GET") {
      // Changes only with a deploy: an hour of staleness is harmless.
      return json({ coverage: TV_COVERAGE }, 200, { "cache-control": "public, max-age=3600" });
    }

    if (url.pathname === "/v1/health" && request.method === "GET") {
      return json({ apns: await probe("sandbox", env.APNS_TOPIC) });
    }

    if (url.pathname.startsWith("/ibu/") && request.method === "GET") {
      return proxyIBU(request, url, env, ctx);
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
      }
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

/**
 * Read-only cache in front of biathlonresults.com, with the same paths and
 * query strings (`/ibu/Results?RaceId=…`), for the endpoints the app calls.
 * Measured on 2026-10-19: the Cache API works on `*.workers.dev` too
 * (`cf-cache-status: HIT` on the second request).
 */
interface Endpoint {
  /** How long the cache keeps an answer. */
  cacheSeconds: number;
  /**
   * The parameters the app sends, sorted, which name an answer in the archive: a query with
   * others, or without one of them, isn't archived, nor is an endpoint without them.
   */
  archivedBy?: readonly string[];
}

const ENDPOINTS: Record<string, Endpoint> = {
  Results: { cacheSeconds: 15, archivedBy: ["RaceId"] },
  Competitions: { cacheSeconds: 60, archivedBy: ["EventId"] },
  CupResults: { cacheSeconds: 300, archivedBy: ["CupId"] },
  Events: { cacheSeconds: 3600, archivedBy: ["Level", "SeasonId"] },
  CISBios: { cacheSeconds: 3600, archivedBy: ["IBUId"] },
  AllResults: { cacheSeconds: 3600, archivedBy: ["IBUId"] },
  // The athlete search, by the start of a name: any text makes a new one, which isn't archived.
  Athletes: { cacheSeconds: 3600 },
  // A race's rankings of course, range and shooting times, final once its results are.
  AnalyticResults: { cacheSeconds: 60, archivedBy: ["RaceId", "TypeId"] },
};

async function proxyIBU(request: Request, url: URL, env: Env, ctx: ExecutionContext): Promise<Response> {
  const path = url.pathname.slice("/ibu/".length);
  const endpoint = ENDPOINTS[path];
  if (endpoint === undefined) return new Response("Not found", { status: 404 });

  const cache = caches.default;
  const cacheKey = new Request(url.toString());
  const hit = await cache.match(cacheKey);
  if (hit) return hit;

  const { answer, stale } = isArchived(endpoint, url.searchParams)
    ? await answerIBU(request, url, path, env, ctx)
    : { answer: await askIBU(request, url, path, env, ctx), stale: false };
  if (!answer.ok) return answer;
  // A stale answer stands in for the IBU API's, which can be back at the next request.
  const response = new Response(answer.body, {
    headers: {
      "content-type": answer.headers.get("content-type") ?? "application/json",
      "cache-control": stale ? "no-store" : `public, max-age=${endpoint.cacheSeconds}`,
    },
  });
  if (!stale) ctx.waitUntil(cache.put(cacheKey, response.clone()));
  return response;
}

/** Whether the archive keeps the answer to `query`: only when it has each of `endpoint`'s parameters once, and no other. */
function isArchived(endpoint: Endpoint, query: URLSearchParams): boolean {
  const names = [...query.keys()].sort();
  const archivedBy = endpoint.archivedBy;
  return (
    archivedBy !== undefined &&
    names.length === archivedBy.length &&
    names.every((name, index) => name === archivedBy[index])
  );
}

/**
 * The answer to `path?…`: from the archive once final, without asking the IBU API again;
 * otherwise from the IBU API, archived once the response is sent, or the archived one, stale,
 * while the IBU API fails, refuses the key or can't be reached (src/archive.ts). The archive's
 * failures don't stop the IBU API's answer.
 */
async function answerIBU(
  request: Request,
  url: URL,
  path: string,
  env: Env,
  ctx: ExecutionContext,
): Promise<{ answer: Response; stale: boolean }> {
  const archive = bestEffort(env.IBU_ARCHIVE);
  const key = archiveKey(path, url.searchParams);
  const archived = await archive.head(key);
  /** The archived answer, read only when it serves. */
  const fromArchive = async () => {
    const body = archived && (await archive.get(key));
    return body ? archivedResponse(body) : undefined;
  };
  if (isArchivedFinal(archived)) {
    const final = await fromArchive();
    if (final) return { answer: final, stale: false };
  }

  let upstream: Response;
  try {
    upstream = await askIBU(request, url, path, env, ctx);
  } catch (error) {
    const stale = await fromArchive();
    if (stale) return { answer: stale, stale: true };
    throw error;
  }
  if (!upstream.ok) {
    const stale = await fromArchive();
    if (!stale) return { answer: upstream, stale: false };
    await upstream.body?.cancel();
    return { answer: stale, stale: true };
  }
  const bytes = await upstream.arrayBuffer();
  const contentType = upstream.headers.get("content-type") ?? "application/json";
  ctx.waitUntil(archiveAnswer(archive, path, url.searchParams, bytes, contentType, archived, Date.now()));
  return { answer: new Response(bytes, { headers: { "content-type": contentType } }), stale: false };
}

/**
 * The IBU API's answer, or a 401 without asking it while it refuses the key, and a 429 past the
 * client's rate, which spares the IBU API.
 */
async function askIBU(request: Request, url: URL, path: string, env: Env, ctx: ExecutionContext): Promise<Response> {
  const cache = caches.default;
  const refusal = await keyRefusal(url, env.IBU_API_KEY);
  if (await cache.match(refusal)) return new Response(null, { status: 401 });
  const limited = await rateLimited(env.IBU_RATE_LIMITER, request);
  if (limited) return limited;

  const upstream = await requestIBU(env, new URL(path + url.search, IBU_BASE_URL));
  if (upstream.status === 401) {
    const note = new Response(null, { headers: { "cache-control": `public, max-age=${KEY_REFUSAL_SECONDS}` } });
    ctx.waitUntil(cache.put(refusal, note));
  }
  // Its error, without its headers.
  return upstream.ok ? upstream : new Response(upstream.body, { status: upstream.status });
}

/**
 * How long the cache answers 401 once the IBU API refused the key, without asking it again or
 * logging the refusal again: a stale key would otherwise send every request on to the IBU.
 */
const KEY_REFUSAL_SECONDS = 60;

/**
 * Where the cache notes that the IBU API refused `key`, for every endpoint: under its SHA-256,
 * so that a new key has no note and serves at once.
 */
async function keyRefusal(url: URL, key: string): Promise<Request> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key));
  // No endpoint has this path, which `proxyIBU` answers 404 before reading the cache.
  return new Request(new URL(`/ibu/refused/${hex(digest)}`, url));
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
