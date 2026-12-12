// The nation codes the IBU's results get wrong, a few rows of a few old races, corrected in the
// archive (src/ibu.ts) and in the answers the app reads from it (src/index.ts), as the archive kept
// some before this table. And the IBU's placeholder athlete, kept out of the athletes' index.

/**
 * The `IBUId` the IBU gives « <HISTORICAL RECORD> » (`CISBios?IBUId=BT00000000000000`, nation
 * `IBU`): a placeholder rather than an athlete, under which old results file the athletes the IBU
 * gave no ID, by their own name and nation. Its results are many athletes'.
 */
export const PLACEHOLDER_ATHLETE_ID = "BT00000000000000";

/**
 * By race, each wrong `Nat` of its rows and the athletes' nation. Each correction was checked
 * through the app server's archive (`/ibu/…`) on 2026-12-12.
 */
const NATION_CORRECTIONS: Record<string, Record<string, string>> = {
  // Manabu Nyui, `BTJPN1NYUMAN01`: Japan in his biography (`CISBios`, `NAT` JPN).
  BT7879SWRLCH01SMIN: { JPM: "JPN" },
  // Johann Passler, `BTITA11808196101`: Italy in his biography and in his other races,
  // as `BT8687SWRLCP01SMSP`.
  BT8788SWRLCP04SMIN: { IRA: "ITA" },
  // The 1992-93 World Championships in Borovets give Kazakhstan KZK. Its rows there: Margarita
  // Doulova, `BTKAZ20401197201`, Kazakhstan in her biography; Dmitriy Pantov, under the
  // placeholder there, `BTKAZ11209196901` and KAZ in the World Cup the same season; Inna Sheszkil,
  // under the placeholder, KZK with Doulova in both of the women's races.
  BT9293SWRLCH__SMIN: { KZK: "KAZ" },
  BT9293SWRLCH__SMSP: { KZK: "KAZ" },
  BT9293SWRLCH__SWIN: { KZK: "KAZ" },
  // And Martina Jasicova, `BTSVK2JASMAR01`, SV: Slovakia in her biography.
  BT9293SWRLCH__SWSP: { KZK: "KAZ", SV: "SVK" },
};

/** Whether the archived results of `raceId` have a row whose nation `correctNations` corrects. */
export function hasNationCorrections(raceId: string | null): boolean {
  return raceId !== null && raceId in NATION_CORRECTIONS;
}

/** The `Results` answer of `raceId`, `body`, its wrong nations corrected; `body` itself when none is. */
export function correctNations(raceId: string | null, body: unknown): unknown {
  const corrections = raceId === null ? undefined : NATION_CORRECTIONS[raceId];
  const rows = (body as { Results?: unknown } | null)?.Results;
  if (!corrections || !Array.isArray(rows)) return body;
  return {
    ...(body as object),
    Results: rows.map((row: { Nat?: unknown } | null) => {
      const nation = typeof row?.Nat === "string" ? corrections[row.Nat] : undefined;
      return nation ? { ...row, Nat: nation } : row;
    }),
  };
}
