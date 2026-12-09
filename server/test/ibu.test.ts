import { createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it, vi } from "vite-plus/test";
import { fetchIBU, IBU_KEY_REFUSED } from "../src/ibu";
import worker from "../src/index";
import { SubrequestBudget } from "../src/subrequests";
import { answer } from "./network";

const LIVE_RESULTS = { Competition: { StatusId: 1 }, Results: [{ IBUId: "BTFRA12345" }] };

/** Answers like the IBU API, with `body` or `status`, and records the URL of every request. */
function stubIBU(body: unknown = LIVE_RESULTS, status = 200): string[] {
  const requested: string[] = [];
  answer(({ url }) => {
    requested.push(url);
    return Response.json(body, { status });
  });
  return requested;
}

/** Archives the IBU API's answer to `path?query`, as the server's own reads do. */
async function archive(path: string, query: Record<string, string>, body: unknown = LIVE_RESULTS): Promise<void> {
  stubIBU(body);
  await fetchIBU(env, path, query, new SubrequestBudget());
}

async function get(path: string, ip = "192.0.2.1"): Promise<Response> {
  const ctx = createExecutionContext();
  const response = await worker.fetch(
    new Request(`https://server.test/ibu/${path}`, { headers: { "cf-connecting-ip": ip } }),
    env,
    ctx,
  );
  // The cache is filled once the response is sent.
  await waitOnExecutionContext(ctx);
  return response;
}

describe("GET /ibu/*", () => {
  it.each([
    ["a race's results", "Results", { RaceId: "BT2627SWRLCP01SMIN" }, 15],
    ["a race's analysis", "AnalyticResults", { RaceId: "BT2526SWRLCP01SMSP", TypeId: "CRST" }, 60],
    ["a season's list of standings", "Cups", { SeasonId: "2526" }, 3600],
  ])(
    "serves %s from the archive, then from the cache for its lifetime, never asking the IBU API",
    async (_, path, query, ttl) => {
      await archive(path, query);
      const requested = stubIBU();
      const url = `${path}?${new URLSearchParams(query).toString()}`;

      const served = await get(url);
      expect(requested).toEqual([]);
      // Changed in the archive meanwhile: the cache still answers.
      await archive(path, query, { ...LIVE_RESULTS, Results: [] });
      const cached = await get(url);

      for (const response of [served, cached]) {
        expect(response.status).toBe(200);
        expect(response.headers.get("cache-control")).toBe(`public, max-age=${ttl}`);
        expect(response.headers.get("content-type")).toBe("application/json");
        expect(await response.json()).toEqual(LIVE_RESULTS);
      }
    },
  );

  it("answers 404 until the server archived the answer, without asking the IBU API", async () => {
    const requested = stubIBU();

    const missing = await get("Competitions?EventId=BT2627SWRLCP01");
    expect(missing.status).toBe(404);
    await missing.text();
    expect(requested).toEqual([]);

    await archive("Competitions", { EventId: "BT2627SWRLCP01" }, []);
    const archived = await get("Competitions?EventId=BT2627SWRLCP01");
    expect(archived.status).toBe(200);
    expect(await archived.json()).toEqual([]);
  });

  it.each([
    ["an endpoint the app doesn't call", "MedalResults?SeasonId=2627"],
    // The app searches the index of the archived athletes (`/v1/athletes`).
    ["the athlete search", "Athletes?FamilyName=simon"],
    ["a query the server never reads", "Results?RaceId=BT2627SWRLCP01SMIN&Extra=1"],
  ])("answers 404 for %s, without asking the IBU API", async (_, path) => {
    await archive("Results", { RaceId: "BT2627SWRLCP01SMIN" });
    const requested = stubIBU();

    const response = await get(path);

    expect(response.status).toBe(404);
    await response.text();
    expect(requested).toEqual([]);
  });

  it(
    "answers 429 to an IP address past 60 requests a minute the cache can't answer, before reading the archive",
    { timeout: 20_000 },
    async () => {
      // The local limiter counts in one-minute windows aligned to the clock (Miniflare's
      // ratelimit-object.worker.js): requests that straddle two windows would never reach 61.
      const left = 60_000 - (Date.now() % 60_000);
      if (left < 10_000) await new Promise((resolve) => setTimeout(resolve, left));
      await archive("Results", { RaceId: "1" });
      await archive("Results", { RaceId: "61" });
      expect((await get("Results?RaceId=1")).status).toBe(200);
      for (let race = 2; race <= 60; race += 1) {
        const missing = await get(`Results?RaceId=${race}`);
        expect(missing.status).toBe(404);
        await missing.text();
      }

      const limited = await get("Results?RaceId=61");

      expect(limited.status).toBe(429);
      expect(limited.headers.get("retry-after")).toBe("60");
      await limited.text();
      // The cache still answers that address, and the archive other addresses.
      expect(await (await get("Results?RaceId=1")).json()).toEqual(LIVE_RESULTS);
      expect(await (await get("Results?RaceId=61", "192.0.2.2")).json()).toEqual(LIVE_RESULTS);
    },
  );
});

describe("fetchIBU", () => {
  it("sends the IBU API's key", async () => {
    const requested = stubIBU([{ EventId: "BT2627SWRLCP01" }]);

    const events = await fetchIBU(env, "Events", { SeasonId: "2627", Level: "1" }, new SubrequestBudget());

    expect(events).toEqual([{ EventId: "BT2627SWRLCP01" }]);
    expect(requested).toEqual(["https://biathlonresults.com/modules/sportapi/api/Events?SeasonId=2627&Level=1"]);
  });

  it("logs a key the IBU API refuses, which the secret needs to replace", async () => {
    stubIBU();
    const logged = vi.spyOn(console, "error").mockImplementation(() => {});

    const events = fetchIBU({ ...env, IBU_API_KEY: "old key" }, "Events", { SeasonId: "2627" }, new SubrequestBudget());

    await expect(events).rejects.toThrow("IBU Events answered 401");
    expect(logged).toHaveBeenCalledWith(IBU_KEY_REFUSED, "/modules/sportapi/api/Events");
  });
});
