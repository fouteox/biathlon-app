import { createExecutionContext, waitOnExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vite-plus/test";
import { archiveKey } from "../src/archive";
import { fetchIBU } from "../src/ibu";
import worker from "../src/index";
import { correctNations } from "../src/nations";
import { SubrequestBudget } from "../src/subrequests";
import { answer } from "./network";

const RACE = "BT9293SWRLCH__SWSP";

/** `Results?RaceId=BT9293SWRLCH__SWSP`, trimmed to a few rows and fields, as the IBU API answers it. */
const BOROVETS = {
  IsResult: true,
  Competition: { RaceId: RACE, StatusId: 11 },
  Results: [
    { ResultOrder: 1, IBUId: "BTCAN22212196901", Name: "BEDARD Myriam", Nat: "CAN", Rank: "1" },
    { ResultOrder: 37, IBUId: "BTSVK2JASMAR01", Name: "JASICOVA Martina", Nat: "SV", Rank: "37" },
    { ResultOrder: 39, IBUId: "BTKAZ20401197201", Name: "DOULOVA Margarita", Nat: "KZK", Rank: "39" },
    { ResultOrder: 41, IBUId: "BT00000000000000", Name: "SHESZKIL Inna", Nat: "KZK", Rank: "41" },
  ],
};

const nations = (body: unknown) => (body as typeof BOROVETS).Results.map((row) => row.Nat);

function stubIBU(body: unknown): void {
  answer(() => Response.json(body));
}

async function get(path: string): Promise<Response> {
  const ctx = createExecutionContext();
  const response = await worker.fetch(
    new Request(`https://server.test/ibu/${path}`, { headers: { "cf-connecting-ip": "192.0.2.9" } }),
    env,
    ctx,
  );
  await waitOnExecutionContext(ctx);
  return response;
}

describe("the nations the IBU's results get wrong", () => {
  it("are corrected in the races they are wrong in, the rest of the answer untouched", () => {
    const corrected = correctNations(RACE, BOROVETS);

    expect(nations(corrected)).toEqual(["CAN", "SVK", "KAZ", "KAZ"]);
    expect(corrected).toEqual({
      ...BOROVETS,
      Results: BOROVETS.Results.map((row, index) => ({ ...row, Nat: nations(corrected)[index] })),
    });
    // Another race keeps its codes, whatever they are.
    expect(correctNations("BT9293SWRLCP04SWSP", BOROVETS)).toBe(BOROVETS);
    expect(correctNations(RACE, null)).toBeNull();
  });

  it("are corrected at import, in the archive", async () => {
    stubIBU(BOROVETS);

    const read = await fetchIBU(env, "Results", { RaceId: RACE }, new SubrequestBudget());

    expect(nations(read)).toEqual(["CAN", "SVK", "KAZ", "KAZ"]);
    const archived = await env.IBU_ARCHIVE.get(archiveKey("Results", new URLSearchParams({ RaceId: RACE })));
    expect(nations(await archived!.json())).toEqual(["CAN", "SVK", "KAZ", "KAZ"]);
  });

  it("are corrected in the answers the app reads, when the archive kept them wrong", async () => {
    const key = archiveKey("Results", new URLSearchParams({ RaceId: RACE }));
    await env.IBU_ARCHIVE.put(key, JSON.stringify(BOROVETS), { httpMetadata: { contentType: "application/json" } });

    const response = await get(`Results?RaceId=${RACE}`);

    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("public, max-age=15");
    expect(response.headers.get("content-type")).toBe("application/json");
    expect(nations(await response.json())).toEqual(["CAN", "SVK", "KAZ", "KAZ"]);
  });

  it("leave the answers of other races as the archive keeps them", async () => {
    const other = "BT9293SWRLCP04SWSP";
    await env.IBU_ARCHIVE.put(archiveKey("Results", new URLSearchParams({ RaceId: other })), JSON.stringify(BOROVETS), {
      httpMetadata: { contentType: "application/json" },
    });

    const response = await get(`Results?RaceId=${other}`);

    expect(nations(await response.json())).toEqual(["CAN", "SV", "KZK", "KZK"]);
  });
});
