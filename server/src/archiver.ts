// Reads from the IBU API everything the app can show, for the archive it reads (src/archive.ts), of
// each circuit it follows, the World Cup and the IBU Cup: once, the calendar of every season since
// 1957-58, each race's results and rankings, the standings, and every athlete who raced; and in the
// current season, as long as they can change, its calendars, each event's races and each race from
// its start list to its final results, its athletes and the standings after each race. The cron
// and the Live Activities archive the rest: the races of the events under way each minute, and
// the live results (src/raceActivity.ts). It indexes the athletes it reads, whom the app searches
// (`GET /v1/athletes`).

import { DurableObject } from "cloudflare:workers";
import {
  activeEvents,
  CALENDAR_REFRESH_MS,
  IBUAnswerError,
  isFinalRace,
  isPastSeason,
  isRaceOver,
  parseIBUDate,
  raceStatus,
  readIBU,
  eventId,
  seasonId,
  seasonOf,
  seasonStartYear,
  type IBUCompetition,
  type IBUEvent,
} from "./ibu";
import { archiveKey } from "./archive";
import { PLACEHOLDER_ATHLETE_ID } from "./nations";
import { NoSubrequestLeft, SubrequestBudget } from "./subrequests";

/** The one archiver's name (`getByName`). */
export const ARCHIVER_NAME = "ibu";

/**
 * IBU API requests a run makes at most, one after the other: about 43,000 a day while there is
 * history left to read, then a few after each race.
 */
export const CRAWL_REQUESTS_PER_RUN = 30;

/**
 * Reads through the archive a run makes at most, from the IBU API or not, each up to two R2
 * operations of the 1,000 an invocation may make to Cloudflare services
 * (https://developers.cloudflare.com/workers/platform/limits/#subrequests).
 */
const READS_PER_RUN = 200;

/** How long a run may last: the next run starts a minute after this one. */
const CRAWL_TIME_MS = 40_000;

/** How long after a race its athletes are read again, for the IBU API to count the race in their results. */
export const ATHLETE_REFRESH_DELAY_MS = 10 * 60_000;

/** How long after a race the standings are read again, for the IBU API to count the race. */
export const STANDINGS_REFRESH_DELAY_MS = 30 * 60_000;

/**
 * How long until a race of the current season not yet over is read again, from two days before
 * it to a day after, as the cron watches its event (`activeEvents`): for its start list, its
 * status, then its results and analysis until they are final. Before, with the calendar
 * (`CALENDAR_REFRESH_MS`). Its event's races are read again at the same pace, as their status
 * changes.
 */
export const RACE_REFRESH_MS = 10 * 60_000;

/** How long a failed unit waits before it goes again, doubled at each attempt. */
export const RETRY_DELAY_MS = 60 * 60_000;

/**
 * Attempts after which a unit is given up, logged: about 31 hours of retries. A unit read again
 * as long as the current season lasts keeps trying, its wait doubled no further.
 */
export const MAX_ATTEMPTS = 5;

/** The first season of biathlonresults.com, as the app shows it (`SeasonID.firstWithRaces`). */
export const FIRST_SEASON = "5758";

/** The first World Cup season, the oldest with standings, as the app shows it (`SeasonID.firstWorldCup`). */
export const FIRST_STANDINGS_SEASON = "7778";

/**
 * The circuits of the races the app follows, `Level` in an athlete's results: the World Cup, the
 * World Championships and the Olympics (`AthleteResult.worldCupLevels`).
 */
export const WORLD_CUP_LEVELS = ["WC", "WCH", "OWG"];

/** The most shootings of a race: an individual's four. */
const MAX_SHOOTINGS = 4;

/**
 * The rankings of a race's analysis with `shootings` shootings, as the app shows them
 * (`RaceAnalysis.all`): each measure's total, then a lap before each shooting and after the last,
 * each range and each shooting.
 */
export function analysisTypeIds(shootings: number): string[] {
  const segments = (count: number) => Array.from({ length: count }, (_, index) => index + 1);
  return [
    "CRST",
    ...segments(shootings + 1).map((lap) => `CRS${lap}`),
    "RNGT",
    ...segments(shootings).map((range) => `RNG${range}`),
    "STTM",
    ...segments(shootings).map((shooting) => `S${shooting}TM`),
  ];
}

/**
 * A circuit the app follows, as biathlonresults.com groups the events in its script (`Levels`):
 * its calendar is `Events?Level=` its `level`, and so are its standings in a season's list
 * (`Cups?SeasonId=`).
 */
export interface Circuit {
  level: string;
  /**
   * Its standings' ids, the same each season since the first, the app showing all of them. Without
   * them, the standings of a season with events are those of its level the season lists, as
   * biathlonresults.com lists them.
   */
  standings?: StandingsIds;
}

/** Standings' ids from `firstSeason` on: the season, then `cup` (`BT2627SWRLCP__SMTS`). */
export interface StandingsIds {
  cup: string;
  firstSeason: string;
}

/** The World Cup's standings since the first World Cup. */
export const WORLD_CUP_STANDINGS: StandingsIds = { cup: "SWRLCP", firstSeason: FIRST_STANDINGS_SEASON };

/** The World Cup, with the World Championships and the Olympics: "WORLD CUP/WCH". */
export const WORLD_CUP: Circuit = { level: "1", standings: WORLD_CUP_STANDINGS };

/**
 * The IBU Cup, with the Open European Championships: "IBU CUP/ECH". Its standings' ids are listed:
 * its races had the European Cup's code until 2011-12 (`BT1112SCEUCP…`), the IBU Cup's since.
 */
export const IBU_CUP: Circuit = { level: "2" };

/** The circuits the archiver reads, in order. */
export const CIRCUITS = [WORLD_CUP, IBU_CUP];

/** The standings the app can show: men's and women's, overall, by discipline and by nation. */
const STANDINGS_CATEGORIES = ["SM", "SW"];
const STANDINGS_DISCIPLINES = ["TS", "SP", "PU", "IN", "MS", "NC"];

/** The standings of a season the app can show among `ids` (`Cup.worldCupID`). */
export function standingsCupIds(ids: StandingsIds, season: string): string[] {
  return STANDINGS_CATEGORIES.flatMap((category) =>
    STANDINGS_DISCIPLINES.map((discipline) => `BT${season}${ids.cup}__${category}${discipline}`),
  );
}

/**
 * The standings of `level` the app can show among `cups`, a season's list (`Cups?SeasonId=`), in
 * its order (`Cup.listed`).
 */
export function listedStandingsCupIds(level: string, cups: unknown): string[] {
  if (!Array.isArray(cups)) return [];
  return (cups as IBUCup[]).flatMap((cup) =>
    cup.CupId &&
    String(cup.Level) === level &&
    STANDINGS_CATEGORIES.includes(cup.CatId ?? "") &&
    STANDINGS_DISCIPLINES.includes(cup.DisciplineId ?? "")
      ? [cup.CupId]
      : [],
  );
}

/**
 * A unit of work, named by its kind and id, read in order of `priority`, the age of its season,
 * so that the newest seasons come first, then of `due`:
 * - `season:1:2627`: the calendar of a circuit, by its level, then each event and its standings;
 * - `event:BT2627SWRLCP01`: the races, then each race;
 * - `race:BT2627SWRLCP01SMIN`: the results or the start list, the analysis, then each athlete;
 * - `athlete:BTFRA…`: the biography and the results, which must list `race`, if any;
 * - `standings:1:2627`: the standings of a circuit, by its level.
 */
type Unit = {
  unit: string;
  priority: number;
  due: number;
  attempts: number;
  race: string | null;
};

/** IBU API requests a unit makes at most. */
const REQUESTS: Record<string, number> = {
  season: 1,
  event: 1,
  race: 1 + analysisTypeIds(MAX_SHOOTINGS).length,
  athlete: 2,
  // The season's list of standings, then each.
  standings: 1 + STANDINGS_CATEGORIES.length * STANDINGS_DISCIPLINES.length,
};

/**
 * The archiver's storage, each migration applied once, in order, before any call
 * (https://developers.cloudflare.com/durable-objects/best-practices/rules-of-durable-objects/),
 * counted in `migrations`: Durable Objects don't support `PRAGMA user_version`.
 */
const MIGRATIONS = [
  // The units of work, which the first archiver created without counting migrations.
  `CREATE TABLE IF NOT EXISTS units (
     unit TEXT PRIMARY KEY,
     priority INTEGER NOT NULL,
     due INTEGER NOT NULL,
     attempts INTEGER NOT NULL DEFAULT 0,
     race TEXT,
     done INTEGER NOT NULL DEFAULT 0
   );
   CREATE INDEX IF NOT EXISTS units_pending ON units (priority, due) WHERE done = 0;`,
  // The athletes' index, filled as the athletes are read: those read already, again.
  `CREATE TABLE athletes (
     id TEXT PRIMARY KEY,
     family_name TEXT NOT NULL,
     given_name TEXT NOT NULL,
     nation TEXT,
     results INTEGER NOT NULL
   );
   UPDATE units SET done = 0, attempts = 0 WHERE unit LIKE 'athlete:%' AND done = 1;`,
  // The current season, the only one of priority 0 (`seed`), read once before: read again from
  // now on as long as it lasts, with each of its races (`readSeason`).
  `UPDATE units SET done = 0, attempts = 0, due = 0 WHERE unit LIKE 'season:%' AND priority = 0 AND done = 1;`,
  // The calendars and the standings, the World Cup's alone before, of each circuit by its level:
  // the IBU Cup's are added from now on (`seed`).
  `UPDATE units SET unit = 'season:1:' || substr(unit, 8) WHERE unit LIKE 'season:%';
   UPDATE units SET unit = 'standings:1:' || substr(unit, 11) WHERE unit LIKE 'standings:%';`,
  // The IBU Cup's standings, chosen among those its season lists by their ids before: by their
  // level, category and discipline from now on (`listedStandingsCupIds`), those read already, again.
  `UPDATE units SET done = 0, attempts = 0, due = 0 WHERE unit LIKE 'standings:2:%' AND done = 1;`,
];

/** Applies the migrations `sql` lacks. */
export function migrate(sql: SqlStorage): void {
  sql.exec("CREATE TABLE IF NOT EXISTS migrations (id INTEGER PRIMARY KEY)");
  const applied = sql.exec<{ count: number }>("SELECT COUNT(*) AS count FROM migrations").one().count;
  MIGRATIONS.slice(applied).forEach((migration, index) => {
    sql.exec(migration);
    sql.exec("INSERT INTO migrations (id) VALUES (?)", applied + index + 1);
  });
}

/**
 * An athlete the archive keeps, as the app searches them (`IndexedAthlete`): their names, their
 * nation and the number of their results on the World Cup circuit.
 */
export type IndexedAthlete = {
  id: string;
  familyName: string;
  givenName: string;
  nation: string | null;
  results: number;
};

/**
 * The archiver, one Durable Object (`getByName(ARCHIVER_NAME)`) that each cron run hands a run
 * (`crawl`): its units of work wait in its SQLite storage, a few rows written for each, well
 * under the 100,000 a day of the Workers Free plan
 * (https://developers.cloudflare.com/durable-objects/platform/pricing/). Each invocation has
 * its own subrequests (https://developers.cloudflare.com/workers/platform/limits/#subrequests).
 */
export class IBUArchiver extends DurableObject<Env> {
  /** A run is going: a cron run that comes meanwhile leaves it alone. */
  private crawling = false;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    void ctx.blockConcurrencyWhile(async () => migrate(ctx.storage.sql));
  }

  /**
   * Every athlete indexed, by id, but the IBU's placeholder, which the archiver indexed before it
   * left it out.
   */
  athletes(): IndexedAthlete[] {
    return this.ctx.storage.sql
      .exec<IndexedAthlete>(
        `SELECT id, family_name AS familyName, given_name AS givenName, nation, results
         FROM athletes WHERE id <> ? ORDER BY id`,
        PLACEHOLDER_ATHLETE_ID,
      )
      .toArray();
  }

  /** Reads what is due at `now`, as much as a run may. Logs its failures, and never throws. */
  async crawl(now: number): Promise<void> {
    if (this.crawling) return;
    this.crawling = true;
    try {
      await new Crawl(this.ctx.storage.sql, this.env, now).run();
    } catch (error) {
      console.error("IBU archiver", error);
    } finally {
      this.crawling = false;
    }
  }
}

/**
 * How a unit ends: done; read again at `refreshAt`, as it can still change; `late`, the IBU API
 * doesn't count its race yet; `failed`, a request failed, which the run leaves the IBU API alone
 * after; or `pause`, the run stops, the unit left as it is.
 */
type Outcome = "done" | { refreshAt: number } | "late" | "failed" | "pause";

class Crawl {
  private readonly requests = new SubrequestBudget(CRAWL_REQUESTS_PER_RUN, Date.now() + CRAWL_TIME_MS);
  private reads = READS_PER_RUN;
  private readonly season: string;

  constructor(
    private readonly sql: SqlStorage,
    private readonly env: Env,
    private readonly now: number,
  ) {
    this.season = seasonId(new Date(now));
  }

  async run(): Promise<void> {
    this.seed();
    await this.hastenFinalRaces();
    for (let unit = this.next(); unit; unit = this.next()) {
      const requests = REQUESTS[kind(unit)] ?? 1;
      if (!this.requests.has(requests) || this.reads < requests) return;
      const outcome = await this.work(unit);
      if (outcome === "pause") return;
      if (outcome === "done") this.finish(unit);
      else if (typeof outcome === "object") this.refresh(unit, outcome.refreshAt);
      else this.retry(unit);
      if (outcome === "failed") return;
    }
  }

  /**
   * Adds every season of each circuit, once a season starts or the circuit is new, with the one
   * that just ended again: its last races, its standings and its calendar are final now.
   */
  private seed(): void {
    const current = seasonStartYear(this.season);
    for (const circuit of CIRCUITS) {
      const unit = (season: string) => `season:${circuit.level}:${season}`;
      if (this.sql.exec("SELECT 1 FROM units WHERE unit = ?", unit(this.season)).toArray().length > 0) continue;
      for (let year = current; year >= seasonStartYear(FIRST_SEASON); year -= 1) {
        this.add(unit(seasonOfYear(year)), current - year);
      }
      this.reopen(unit(seasonOfYear(current - 1)), 1, 0);
    }
  }

  /**
   * Reads at once each race of the current season that became final, as the cron archives the
   * races of the events it watches (src/watcher.ts), and the archiver those of each circuit's
   * (`readEvent`): read from the archive, without asking the IBU API. A race whose reads fail
   * keeps waiting.
   */
  private async hastenFinalRaces(): Promise<void> {
    for (const circuit of CIRCUITS) {
      const events = await this.archived<IBUEvent>("Events", { Level: circuit.level, SeasonId: this.season });
      for (const event of activeEvents(events, this.now)) {
        const races = await this.archived<IBUCompetition>("Competitions", { EventId: event.EventId });
        for (const race of races) {
          if (!isFinalRace(race)) continue;
          this.sql.exec(
            `INSERT INTO units (unit, priority, due) VALUES (?, 0, ?)
             ON CONFLICT (unit) DO UPDATE SET due = excluded.due
               WHERE done = 0 AND attempts = 0 AND due > excluded.due`,
            `race:${race.RaceId}`,
            this.now,
          );
        }
      }
    }
  }

  private async work(unit: Unit): Promise<Outcome> {
    const id = unitId(unit);
    try {
      switch (kind(unit)) {
        case "season":
          return await this.readSeason(...circuitSeason(id), unit.priority);
        case "event":
          return await this.readEvent(id, unit.priority);
        case "race":
          return await this.readRace(id, unit.priority);
        case "athlete":
          return await this.readAthlete(id, unit.race);
        case "standings":
          return await this.readStandings(...circuitSeason(id));
        default:
          throw new Error("unknown unit");
      }
    } catch (error) {
      if (pauses(error)) return "pause";
      console.error(`IBU archiver: ${unit.unit} failed`, error);
      return "failed";
    }
  }

  /** A circuit's calendar, read again as long as the current season lasts. */
  private async readSeason(circuit: Circuit, season: string, priority: number): Promise<Outcome> {
    const events = await this.read<IBUEvent[]>("Events", { Level: circuit.level, SeasonId: season });
    for (const event of events) this.reopen(`event:${event.EventId}`, priority, 0);
    const first = circuit.standings?.firstSeason;
    if (first ? seasonStartYear(season) >= seasonStartYear(first) : events.length > 0) {
      const standings = `standings:${circuit.level}:${season}`;
      // The current season's standings, read again after each race (`readRace`), are read before its first.
      if (season === this.season) this.add(standings, priority);
      else this.reopen(standings, priority, 0);
    }
    return season === this.season ? { refreshAt: this.now + CALENDAR_REFRESH_MS } : "done";
  }

  /**
   * The event's races; in the current season, read again as long as one isn't over, as often as
   * the next of them (`RACE_REFRESH_MS`): their status, start time and number can change.
   */
  private async readEvent(event: string, priority: number): Promise<Outcome> {
    const races = await this.read<IBUCompetition[]>("Competitions", { EventId: event });
    const past = isPastSeason(seasonOf(event), this.now);
    for (const race of races) {
      // A race of the current season is read until it is over (`readRace`). Once the season
      // ended, each is read again: what wasn't final yet is now (`seed`).
      if (!past) this.add(`race:${race.RaceId}`, priority);
      else if (raceStatus(race) !== "cancelled") this.reopen(`race:${race.RaceId}`, priority, 0);
    }
    const delays = past
      ? []
      : races
          .filter((race) => !isRaceOver(race, this.now))
          .map((race) => raceRefreshDelay(parseIBUDate(race.StartTime), this.now));
    return delays.length === 0 ? "done" : { refreshAt: this.now + Math.min(...delays) };
  }

  /**
   * The race's results, or its start list before it; then its analysis once its results are in,
   * as the app shows it (`RaceView.analysis`), and its athletes. In the current season, the race
   * is read again until it is over (`RACE_REFRESH_MS`), as its start list, its status and its
   * results can change; its athletes are read once, newcomers too, then again after it once
   * final, with the standings.
   */
  private async readRace(race: string, priority: number): Promise<Outcome> {
    const results = await this.read<RaceAnswer>("Results", { RaceId: race });
    const competition = results.Competition;
    const current = !isPastSeason(seasonOf(race), this.now);
    const final = isFinalRace(competition);
    const shootings = Number(competition?.NrShootings);
    // Not for a relay, whose rankings list each leg apart (`hasAnalysisRankings`).
    const analysed =
      results.IsResult === true &&
      competition?.HasAnalysis === true &&
      Number(competition.NrLegs ?? 0) <= 1 &&
      shootings > 0;
    const analyses = analysed ? analysisTypeIds(shootings) : [];
    const failed = await this.readAll(analyses.map((TypeId) => ["AnalyticResults", { RaceId: race, TypeId }]));

    for (const row of results.Results ?? []) {
      if (row.IsTeam === true || !row.IBUId || row.IBUId === PLACEHOLDER_ATHLETE_ID) continue;
      if (!current) this.add(`athlete:${row.IBUId}`, priority);
      else if (final) this.reopen(`athlete:${row.IBUId}`, 0, this.now + ATHLETE_REFRESH_DELAY_MS, race);
      else this.add(`athlete:${row.IBUId}`, 0);
    }
    if (current && final) {
      for (const circuit of await this.circuitsListing(eventId(race))) {
        this.reopen(`standings:${circuit.level}:${this.season}`, 0, this.now + STANDINGS_REFRESH_DELAY_MS);
      }
    }
    if (failed) return "failed";
    if (!current || isRaceOver(competition, this.now)) return "done";
    return { refreshAt: this.now + raceRefreshDelay(parseIBUDate(competition?.StartTime ?? ""), this.now) };
  }

  /**
   * The athlete's biography and results, then their entry in the index: read again from the IBU
   * API after `race`, if any, which their results must then list, or the athlete is read again later.
   */
  private async readAthlete(athlete: string, race: string | null): Promise<Outcome> {
    const refresh = race !== null;
    const bio = await this.read<AthleteBio>("CISBios", { IBUId: athlete }, refresh);
    const results = (await this.read<AthleteResults>("AllResults", { IBUId: athlete }, refresh)).Results ?? [];
    this.sql.exec(
      `INSERT INTO athletes (id, family_name, given_name, nation, results) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET
         family_name = excluded.family_name,
         given_name = excluded.given_name,
         nation = excluded.nation,
         results = excluded.results`,
      athlete,
      bio.FamilyName ?? "",
      bio.GivenName ?? "",
      bio.NAT ?? null,
      results.filter((row) => WORLD_CUP_LEVELS.includes(row.Level ?? "")).length,
    );
    return race === null || results.some((row) => row.RaceId === race) ? "done" : "late";
  }

  /** A circuit's standings, those of its level the season lists for a circuit without standings' ids. */
  private async readStandings(circuit: Circuit, season: string): Promise<Outcome> {
    const cupIds = circuit.standings
      ? standingsCupIds(circuit.standings, season)
      : listedStandingsCupIds(circuit.level, await this.read<unknown>("Cups", { SeasonId: season }));
    const failed = await this.readAll(cupIds.map((CupId) => ["CupResults", { CupId }]));
    return failed ? "failed" : "done";
  }

  /** The IBU API's answer, through the archive, which a failure of throws. */
  private read<T>(path: string, query: Record<string, string>, refresh = false): Promise<T> {
    if (this.reads === 0) throw new NoSubrequestLeft(`IBU archiver ${path}: no read left in this run`);
    this.reads -= 1;
    return readIBU<T>(this.env, path, query, this.requests, { refresh });
  }

  /**
   * Reads each of `requests`, one failing not stopping the others, and tells whether one failed.
   * Throws when the run must stop.
   */
  private async readAll(requests: [string, Record<string, string>][], refresh = false): Promise<boolean> {
    let failed = false;
    for (const [path, query] of requests) {
      try {
        await this.read(path, query, refresh);
      } catch (error) {
        if (pauses(error)) throw error;
        console.error(`IBU archiver: ${archiveKey(path, new URLSearchParams(query))} failed`, error);
        failed = true;
      }
    }
    return failed;
  }

  /** The archived list answering `path?query`, without asking the IBU API: empty without one. */
  private async archived<T>(path: string, query: Record<string, string>): Promise<T[]> {
    const archived = await this.env.IBU_ARCHIVE.get(archiveKey(path, new URLSearchParams(query)));
    const list: unknown = archived ? await archived.json() : [];
    return Array.isArray(list) ? (list as T[]) : [];
  }

  /** The circuits whose archived calendar of the current season lists `event`. */
  private async circuitsListing(event: string): Promise<Circuit[]> {
    const listing = await Promise.all(
      CIRCUITS.map(async (circuit) =>
        (await this.archived<IBUEvent>("Events", { Level: circuit.level, SeasonId: this.season })).some(
          (listed) => listed.EventId === event,
        ),
      ),
    );
    return CIRCUITS.filter((_, index) => listing[index]);
  }

  private next(): Unit | undefined {
    return this.sql
      .exec<Unit>(
        `SELECT unit, priority, due, attempts, race FROM units
         WHERE done = 0 AND due <= ? ORDER BY priority, due, rowid LIMIT 1`,
        this.now,
      )
      .toArray()[0];
  }

  /** Adds `unit`, unless it was ever added. */
  private add(unit: string, priority: number): void {
    this.sql.exec("INSERT INTO units (unit, priority, due) VALUES (?, ?, 0) ON CONFLICT DO NOTHING", unit, priority);
  }

  /**
   * Adds `unit` due at `due`, or adds it again once done; a unit not yet done waits until the
   * later due, for the latest `race`.
   */
  private reopen(unit: string, priority: number, due: number, race: string | null = null): void {
    this.sql.exec(
      `INSERT INTO units (unit, priority, due, race) VALUES (?, ?, ?, ?)
       ON CONFLICT (unit) DO UPDATE SET
         priority = excluded.priority,
         due = CASE WHEN done = 1 THEN excluded.due ELSE MAX(due, excluded.due) END,
         race = excluded.race,
         attempts = 0,
         done = 0`,
      unit,
      priority,
      due,
      race,
    );
  }

  private finish(unit: Unit): void {
    this.sql.exec("UPDATE units SET done = 1 WHERE unit = ?", unit.unit);
  }

  /** Whether `unit` is read again as long as the current season lasts: its calendars and its races. */
  private lasts(unit: Unit): boolean {
    const id = unitId(unit);
    switch (kind(unit)) {
      case "season":
        return circuitSeason(id)[1] === this.season;
      case "race":
        return seasonOf(id) === this.season;
      default:
        return false;
    }
  }

  /** Reads `unit` again at `at`. */
  private refresh(unit: Unit, at: number): void {
    this.sql.exec("UPDATE units SET due = ?, attempts = 0 WHERE unit = ?", at, unit.unit);
  }

  /**
   * Tries `unit` again later, or gives up after `MAX_ATTEMPTS`, unless it is read again as long as
   * the current season lasts: its calendar and its races.
   */
  private retry(unit: Unit): void {
    const attempts = unit.attempts + 1;
    const givenUp = attempts >= MAX_ATTEMPTS && !this.lasts(unit);
    if (givenUp) console.error(`IBU archiver: gave up ${unit.unit} after ${attempts} attempts`);
    this.sql.exec(
      "UPDATE units SET attempts = ?, due = ?, done = ? WHERE unit = ?",
      attempts,
      this.now + RETRY_DELAY_MS * 2 ** Math.min(unit.attempts, MAX_ATTEMPTS - 1),
      givenUp ? 1 : 0,
      unit.unit,
    );
  }
}

/** The fields of `Results` the archiver reads. */
interface RaceAnswer {
  /** Whether the rows are the race's results, as the app shows them, rather than a start list. */
  IsResult?: boolean | null;
  Competition?: {
    StatusId?: number | string | null;
    StartTime?: string | null;
    HasAnalysis?: boolean | null;
    NrShootings?: number | string | null;
    NrLegs?: number | string | null;
  } | null;
  Results?: { IBUId?: string | null; IsTeam?: boolean | null }[] | null;
}

/** One of the standings a season lists, in `Cups?SeasonId=`. */
interface IBUCup {
  CupId?: string | null;
  Level?: number | null;
  CatId?: string | null;
  DisciplineId?: string | null;
}

/** The fields of `CISBios` the archiver reads. */
interface AthleteBio {
  FamilyName?: string | null;
  GivenName?: string | null;
  NAT?: string | null;
}

/** The fields of `AllResults` the archiver reads. */
interface AthleteResults {
  Results?: { RaceId?: string | null; Level?: string | null }[] | null;
}

function kind(unit: Unit): string {
  return unit.unit.slice(0, unit.unit.indexOf(":"));
}

function unitId(unit: Unit): string {
  return unit.unit.slice(unit.unit.indexOf(":") + 1);
}

/** The circuit and the season of a unit's id like "1:2627", the circuit by its level. */
function circuitSeason(id: string): [Circuit, string] {
  const [level, season = ""] = id.split(":");
  const circuit = CIRCUITS.find((candidate) => candidate.level === level);
  if (!circuit) throw new Error(`unknown circuit ${level}`);
  return [circuit, season];
}

/**
 * How long until a race of the current season starting at `start` is read again (`RACE_REFRESH_MS`):
 * before two days ahead of it, no later than then.
 */
function raceRefreshDelay(start: number, now: number): number {
  const day = 24 * 60 * 60 * 1000;
  const near = start - 2 * day;
  if (now < near) return Math.min(CALENDAR_REFRESH_MS, near - now);
  return now <= start + day ? RACE_REFRESH_MS : CALENDAR_REFRESH_MS;
}

/** The id of the season starting in `year`, like "2627". */
function seasonOfYear(year: number): string {
  return seasonId(new Date(Date.UTC(year, 6, 1)));
}

/**
 * Whether `error` stops the run, the unit left for the next: the run spent its requests or its
 * time, or the IBU API refused the key or the rate, which no unit can help.
 */
function pauses(error: unknown): boolean {
  if (error instanceof NoSubrequestLeft) return true;
  if (error instanceof IBUAnswerError) return error.status === 401 || error.status === 429;
  return error instanceof DOMException && (error.name === "TimeoutError" || error.name === "AbortError");
}
