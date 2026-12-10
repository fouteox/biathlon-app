import COURSE_DATA from "./courses.json";

/**
 * The relief of each venue's ski loops, for the app to weigh the time between two timing points:
 * each metre of climb costs time, each metre of descent gives some back. The IBU publishes no
 * profile: `courses.json` is built offline from a trace of each loop, drawn from the organiser's
 * course map and placed on the ground against OpenStreetMap, then laid on the country's best public
 * terrain model, the Copernicus DEM elsewhere. A fix is a new build of the file and a deploy.
 *
 * `courseRoute` serves it at `/v1/courses`, every venue, and `/v1/courses/<venue>`, one venue by our
 * key or its events' `Organizer`.
 */
export interface Course {
  /** Our key for the venue: "hochfilzen". */
  venue: string;
  name: string;
  /** The `Organizer` of the venue's events in the IBU API, which the races are matched by. */
  organizers: string[];
  /** IOC code, the events' `Nat`. */
  nation: string;
  /** The IBU season the traces were drawn for, "2627": organisers redraw their loops. */
  season: string;
  /** Where the loops' traces come from. */
  trace: string;
  /** The terrain model the heights come from. */
  elevation: string;
  /** What the app must show with the profile, as each source's licence asks. */
  attribution: string[];
  loops: CourseLoop[];
}

export interface CourseLoop {
  /** The loop's length as the rules and the race's distance name it: 2.5, 3.3, 4. */
  km: number;
  /** Its length along the trace, in metres: a loop is rarely its nominal length. */
  length: number;
  /** Metres between two `heights`, along the trace. */
  step: number;
  /**
   * Heights above sea level, in metres, from the lap's start, the line the IBU's distances count
   * from, every `step` metres; the last one at `length`.
   */
  heights: number[];
  /**
   * Metres climbed between each height and the next, from a profile five metres fine: more than
   * their difference when a bump hides between them. `descents` likewise.
   */
  climbs: number[];
  descents: number[];
  /** The sum of the climbs, in metres (the rules' TC). */
  climb: number;
  /** Between the highest and the lowest point, in metres (HD). */
  heightDifference: number;
  /** The highest single climb, in metres (MC). */
  maxClimb: number;
  /** The steepest grade over 25 m, in percent. */
  maxGrade: number;
  /** Whether the profile was checked against the organiser's published one or the IBU's figures. */
  verified: boolean;
}

export const COURSES: readonly Course[] = COURSE_DATA.courses;

/** "Le Grand-Bornand", "LE GRAND BORNAND" and "Le Grand Bornand" alike. */
function normalized(name: string): string {
  return name
    .normalize("NFKD")
    .replace(/\p{M}/gu, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

/** The course of a venue by our key, or by the `Organizer` of its events in the IBU API. */
export function courseOf(venueOrOrganizer: string): Course | undefined {
  const name = normalized(venueOrOrganizer);
  return COURSES.find(
    (course) => course.venue === name || course.organizers.some((organizer) => normalized(organizer) === name),
  );
}

/** The fields of a race (`Competitions?EventId=`, and the live feed's) that tell its loop. */
export interface RaceDistance {
  /**
   * "BT2526SIBUCP03SMM6": after the event's 14 characters, the category's two and the
   * discipline's two, "M6" for a mass start 60.
   */
  RaceId?: string | null;
  /** "20", "7.5", a relay's "4x7.5". */
  km?: string | null;
  NrShootings?: number | null;
  /**
   * The loops as the race states them, in the `NAME` of the IBU live feed's `CourseData` or in its
   * C82: "3 x 2.5km green", "6 x 2.5km green".
   */
  course?: string | null;
}

/** A mass start 60's discipline in its `RaceId`, "SMM6", and in the feed's codes, "BTHM15KMM6". */
const MASS_START_60 = "M6";

/**
 * The nominal length of a race's loop, in kilometres; undefined when its fields can't tell it.
 *
 * - The race's `course` tells it best: "6 x 2.5km green" is a 2.5 km loop. A course of several
 *   loops tells none.
 * - Otherwise a leg's distance over its loops, one more than its shootings, as the Event and
 *   Competition Rules' table 1.4.10.4 sets them: 20 km in 5 loops of 4 km, 10 km in 3 of 3.3 km, a
 *   relay leg of 7.5 km in 3 of 2.5 km.
 * - A mass start 60 breaks that rule with 6 loops for 4 shootings, by rule 1.4.11 c: 15 km in
 *   loops of 2.5 km for men, 12 km in loops of 2 km for women, as its C82s give them. A mass
 *   start's 15 km are 5 loops of 3 km.
 * - Without its `RaceId`, a race of 4 shootings may be either: it gets no loop rather than a wrong
 *   one, and the app keeps a flat course. So does a race without its shootings, whose loops can't
 *   be counted.
 */
export function loopKm(race: RaceDistance): number | undefined {
  const stated = [...(race.course ?? "").matchAll(/(\d+)\s*x\s*(\d+(?:\.\d+)?)\s*km/gi)];
  if (stated.length === 1) return Number.parseFloat(stated[0]![2]!);
  if (stated.length > 1) return undefined;

  const leg = Number.parseFloat((race.km ?? "").split(/x/i).at(-1) ?? "");
  if (!Number.isFinite(leg) || leg <= 0) return undefined;
  const discipline = race.RaceId && race.RaceId.length >= 18 ? race.RaceId.slice(16, 18) : undefined;
  if (discipline === MASS_START_60) return Math.round((leg / 6) * 10) / 10;
  const shootings = race.NrShootings;
  if (shootings === undefined || shootings === null) return undefined;
  if (discipline === undefined && shootings === 4) return undefined;
  return Math.round((leg / (shootings + 1)) * 10) / 10;
}

/** The venue's loop closest to `km`, within 250 m: none when the venue's data lacks it. */
export function loopOf(course: Course, km: number): CourseLoop | undefined {
  const nearest = course.loops.toSorted((one, other) => Math.abs(one.km - km) - Math.abs(other.km - km))[0];
  return nearest && Math.abs(nearest.km - km) <= 0.25 ? nearest : undefined;
}

/**
 * Where a point of the race falls: the laps done before it and its metres into the next, from the
 * `MetersFromStart` the IBU's live feed gives each point, which counts every lap at its nominal
 * length (the range's entry of a 2.5 km loop's second lap at 4870 m, 2370 m into it).
 */
export function lapPosition(loop: CourseLoop, metresFromStart: number): { lap: number; metres: number } {
  const nominal = loop.km * 1000;
  const lap = Math.max(Math.floor(metresFromStart / nominal), 0);
  return { lap, metres: metresFromStart - lap * nominal };
}

/** Metres along the trace of a point `metres` into the lap by the nominal length, stretched to the trace's. */
function alongTrace(loop: CourseLoop, metres: number): number {
  return Math.min(Math.max(metres, 0), loop.km * 1000) * (loop.length / (loop.km * 1000));
}

/** The loop's height `metres` into the lap, by the nominal length; linear between two `heights`. */
export function heightAt(loop: CourseLoop, metres: number): number {
  const along = alongTrace(loop, metres);
  const index = Math.min(Math.floor(along / loop.step), loop.heights.length - 2);
  const start = index * loop.step;
  const end = Math.min(start + loop.step, loop.length);
  const fraction = end > start ? (along - start) / (end - start) : 0;
  return loop.heights[index]! + (loop.heights[index + 1]! - loop.heights[index]!) * fraction;
}

/**
 * The metres climbed and descended between two points of a lap, `from` and `to` metres into it by
 * the nominal length: what the app weighs the time between two timing points with. A step the
 * points cut counts for the share of it they cover.
 */
export function reliefBetween(loop: CourseLoop, from: number, to: number): { climb: number; descent: number } {
  const start = alongTrace(loop, from);
  const end = alongTrace(loop, to);
  let climb = 0;
  let descent = 0;
  for (let index = 0; index < loop.climbs.length; index++) {
    const stepStart = index * loop.step;
    const stepEnd = Math.min(stepStart + loop.step, loop.length);
    const covered = Math.min(end, stepEnd) - Math.max(start, stepStart);
    if (covered <= 0) continue;
    const share = covered / (stepEnd - stepStart);
    climb += loop.climbs[index]! * share;
    descent += loop.descents[index]! * share;
  }
  return { climb, descent };
}

/** How long the app may keep the courses: they change only with a deploy. */
const COURSE_CACHE_SECONDS = 86_400;

/**
 * `GET /v1/courses`, every venue's course, and `GET /v1/courses/:venue`, one venue's by our key or
 * by its events' `Organizer` (`404` without data, where the app keeps a flat course). Undefined for
 * any other request.
 */
export function courseRoute(request: Request, url: URL): Response | undefined {
  if (request.method !== "GET") return undefined;
  const headers = { "cache-control": `public, max-age=${COURSE_CACHE_SECONDS}` };
  if (url.pathname === "/v1/courses") return Response.json({ courses: COURSES }, { headers });
  const match = url.pathname.match(/^\/v1\/courses\/([^/]+)$/);
  if (!match) return undefined;
  let name: string;
  try {
    name = decodeURIComponent(match[1]!);
  } catch {
    // A stray "%": no venue is named so.
    name = "";
  }
  const course = name ? courseOf(name) : undefined;
  return course
    ? Response.json(course, { headers })
    : Response.json({ error: "no course for this venue" }, { status: 404, headers });
}
