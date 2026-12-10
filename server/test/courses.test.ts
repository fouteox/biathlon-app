import { createExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vite-plus/test";
import {
  COURSES,
  courseOf,
  courseRoute,
  heightAt,
  lapPosition,
  loopKm,
  loopOf,
  reliefBetween,
  type CourseLoop,
} from "../src/courses";
import worker from "../src/index";

// Event and Competition Rules, 1.4.10: a loop's total climb by its length, and for every loop a
// height difference of at most 80 m and no single climb above 50 m.
const TOTAL_CLIMB: Record<string, [number, number]> = {
  "1.5": [30, 60],
  "2": [55, 80],
  "2.5": [70, 100],
  "3": [80, 120],
  "3.3": [90, 135],
  "4": [110, 160],
};

const sum = (values: number[]) => values.reduce((total, value) => total + value, 0);

const hochfilzen = () => {
  const loop = loopOf(courseOf("hochfilzen")!, 2.5);
  if (!loop) throw new Error("Hochfilzen's 2.5 km loop is missing");
  return loop;
};

describe("course data", () => {
  it("names each venue once, by a lowercase key", () => {
    const venues = COURSES.map((course) => course.venue);
    expect(new Set(venues).size).toBe(venues.length);
    for (const venue of venues) expect(venue).toMatch(/^[a-z0-9]+(?: [a-z0-9]+)*$/);
  });

  for (const course of COURSES) {
    it(`credits the sources of ${course.name} and dates its traces`, () => {
      expect(course.attribution.length).toBeGreaterThan(0);
      expect(course.season).toMatch(/^\d{4}$/);
      expect(course.nation).toMatch(/^[A-Z]{3}$/);
      expect(course.organizers.length).toBeGreaterThan(0);
    });

    for (const loop of course.loops) {
      const name = `${course.name}'s ${loop.km} km loop`;

      it(`gives ${name} a height every ${loop.step} m and one at its end`, () => {
        expect(Math.abs(loop.length - loop.km * 1000)).toBeLessThanOrEqual(loop.km * 100);
        expect((loop.heights.length - 2) * loop.step).toBeLessThan(loop.length);
        expect(loop.length).toBeLessThanOrEqual((loop.heights.length - 1) * loop.step + 1);
        expect(loop.climbs).toHaveLength(loop.heights.length - 1);
        expect(loop.descents).toHaveLength(loop.heights.length - 1);
      });

      it(`climbs and descends ${name} between two heights by their difference`, () => {
        loop.climbs.forEach((climb, index) => {
          expect(climb).toBeGreaterThanOrEqual(0);
          expect(loop.descents[index]).toBeGreaterThanOrEqual(0);
          // Each value is rounded to 0.1 m.
          expect(climb - loop.descents[index]!).toBeCloseTo(loop.heights[index + 1]! - loop.heights[index]!, 0);
        });
      });

      it(`sums ${name}'s figures from its profile`, () => {
        expect(Math.abs(loop.climb - sum(loop.climbs))).toBeLessThanOrEqual(1);
        expect(loop.heightDifference).toBeGreaterThanOrEqual(Math.max(...loop.heights) - Math.min(...loop.heights) - 1);
        expect(loop.maxClimb).toBeLessThanOrEqual(loop.heightDifference);
        expect(loop.maxGrade).toBeGreaterThan(0);
        expect(loop.maxGrade).toBeLessThan(40);
      });

      if (loop.verified)
        it(`keeps ${name}, checked against published figures, within the rules`, () => {
          const [least, most] = TOTAL_CLIMB[String(loop.km)]!;
          expect(loop.climb).toBeGreaterThanOrEqual(least);
          expect(loop.climb).toBeLessThanOrEqual(most);
          expect(loop.heightDifference).toBeLessThanOrEqual(80);
          expect(loop.maxClimb).toBeLessThanOrEqual(50);
        });
    }
  }
});

describe("courseOf", () => {
  it("finds a venue by our key or by its events' Organizer, whatever the accents and case", () => {
    expect(courseOf("hochfilzen")?.name).toBe("Hochfilzen");
    expect(courseOf("HOCHFILZEN")?.name).toBe("Hochfilzen");
    expect(courseOf("Oestersund")?.venue).toBe("oestersund");
    expect(courseOf("Östersund")?.venue).toBe("oestersund");
  });

  it("finds nothing for a venue without data", () => {
    expect(courseOf("Le Grand Bornand")).toBeUndefined();
    expect(courseOf("")).toBeUndefined();
  });
});

describe("loopKm", () => {
  it("divides a leg's distance by one more loop than its shootings", () => {
    expect(loopKm({ RaceId: "BT2627SWRLCP01SMIN", km: "20", NrShootings: 4 })).toBe(4);
    expect(loopKm({ RaceId: "BT2627SWRLCP01SWPU", km: "10", NrShootings: 4 })).toBe(2);
    expect(loopKm({ km: "10", NrShootings: 2 })).toBe(3.3);
    expect(loopKm({ km: "7.5", NrShootings: 2 })).toBe(2.5);
    expect(loopKm({ km: "4x7.5", NrShootings: 2 })).toBe(2.5);
    expect(loopKm({ km: "4X6", NrShootings: 2 })).toBe(2);
    // An older ID, with a fifth character after its discipline.
    expect(loopKm({ RaceId: "BT1314SWRLCP08SMSPS", km: "10", NrShootings: 2 })).toBe(3.3);
  });

  // As the races' C82s give them: "5 x 3.0km yellow", "5 x 2.5km green".
  it("runs a mass start in five loops", () => {
    expect(loopKm({ RaceId: "BT2526SWRLCP03SMMS", km: "15", NrShootings: 4 })).toBe(3);
    expect(loopKm({ RaceId: "BT2526SWRLCP03SWMS", km: "12.5", NrShootings: 4 })).toBe(2.5);
  });

  // "6 x 2.5km green" and "6 x 2.0km red", Lenzerheide's C82s, 2025-26: six loops for four shootings.
  it("runs a mass start 60 in six loops", () => {
    expect(loopKm({ RaceId: "BT2526SIBUCP03SMM6", km: "15", NrShootings: 4 })).toBe(2.5);
    expect(loopKm({ RaceId: "BT2526SIBUCP03SWM6", km: "12", NrShootings: 4 })).toBe(2);
    expect(
      loopOf(courseOf("hochfilzen")!, loopKm({ RaceId: "BT2526SIBUCP03SMM6", km: "15", NrShootings: 4 })!)?.km,
    ).toBe(2.5);
  });

  it("takes the loop the race states over its distance", () => {
    expect(loopKm({ course: "6 x 2.5km green", km: "15", NrShootings: 4 })).toBe(2.5);
    expect(loopKm({ RaceId: "BT2526SWRLCP03SMMS", course: "5 x 3.0km yellow", km: "15", NrShootings: 4 })).toBe(3);
    expect(loopKm({ course: "3 x 2.5km green" })).toBe(2.5);
  });

  it("knows no loop when the fields can't tell it", () => {
    // A 15 km of four shootings without its ID: a mass start of 5 loops or a mass start 60 of 6.
    expect(loopKm({ km: "15", NrShootings: 4 })).toBeUndefined();
    expect(loopKm({ RaceId: "BT2526SWRL", km: "15", NrShootings: 4 })).toBeUndefined();
    expect(loopKm({ course: "2 x 3.0km yellow, 3 x 2.5km green", km: "13.5", NrShootings: 4 })).toBeUndefined();
    // A sprint without its shootings: its loops can't be counted.
    expect(loopKm({ RaceId: "BT2627SWRLCP01SWSP", km: "7.5" })).toBeUndefined();
    expect(loopKm({ RaceId: "BT2627SWRLCP01SWSP", km: "7.5", NrShootings: null })).toBeUndefined();
    // A mass start 60's loops don't depend on them.
    expect(loopKm({ RaceId: "BT2526SIBUCP03SMM6", km: "15" })).toBe(2.5);
  });

  it("knows no loop without a distance", () => {
    expect(loopKm({ km: null, NrShootings: 2 })).toBeUndefined();
    expect(loopKm({ km: "", NrShootings: 2 })).toBeUndefined();
    expect(loopKm({})).toBeUndefined();
  });
});

describe("loopOf", () => {
  it("takes the venue's loop within 250 m of the race's", () => {
    const course = courseOf("hochfilzen")!;
    expect(loopOf(course, 2.5)?.km).toBe(2.5);
    expect(loopOf(course, 2.4)?.km).toBe(2.5);
    expect(loopOf(course, 4)).toBeUndefined();
  });
});

describe("lapPosition", () => {
  // The IBU's live feed for a sprint of 3 × 2.5 km: the range's entry at 2370 m and 4870 m, the
  // point after it at 5000 m.
  it("places a point of the race in its lap, counted at the nominal length", () => {
    const loop = hochfilzen();
    expect(lapPosition(loop, 400)).toEqual({ lap: 0, metres: 400 });
    expect(lapPosition(loop, 2370)).toEqual({ lap: 0, metres: 2370 });
    expect(lapPosition(loop, 4870)).toEqual({ lap: 1, metres: 2370 });
    expect(lapPosition(loop, 5000)).toEqual({ lap: 2, metres: 0 });
  });
});

describe("heightAt", () => {
  it("reads the heights at the lap's start and end, stretched to the trace", () => {
    const loop = hochfilzen();
    expect(heightAt(loop, 0)).toBe(loop.heights[0]);
    expect(heightAt(loop, loop.km * 1000)).toBeCloseTo(loop.heights.at(-1)!, 6);
    // The second height sits a step along the trace, a little further by the nominal length.
    expect(heightAt(loop, (loop.step * loop.km * 1000) / loop.length)).toBeCloseTo(loop.heights[1]!, 6);
  });

  it("interpolates between two heights and holds past the lap's ends", () => {
    const loop = hochfilzen();
    const midway = ((loop.step / 2) * loop.km * 1000) / loop.length;
    expect(heightAt(loop, midway)).toBeCloseTo((loop.heights[0]! + loop.heights[1]!) / 2, 6);
    expect(heightAt(loop, -10)).toBe(loop.heights[0]);
    expect(heightAt(loop, 99_999)).toBeCloseTo(loop.heights.at(-1)!, 6);
  });
});

describe("reliefBetween", () => {
  const SPLITS = [0, 400, 700, 1000, 1500, 1900, 2370, 2500];

  it("gives a whole lap the loop's climb and descent", () => {
    const loop = hochfilzen();
    const lap = reliefBetween(loop, 0, loop.km * 1000);
    expect(lap.climb).toBeCloseTo(sum(loop.climbs), 6);
    expect(lap.descent).toBeCloseTo(sum(loop.descents), 6);
  });

  it("adds up between consecutive timing points", () => {
    const loop = hochfilzen();
    const legs = SPLITS.slice(1).map((to, index) => reliefBetween(loop, SPLITS[index]!, to));
    expect(sum(legs.map((leg) => leg.climb))).toBeCloseTo(sum(loop.climbs), 6);
    expect(sum(legs.map((leg) => leg.descent))).toBeCloseTo(sum(loop.descents), 6);
  });

  it("climbs at least the height gained, bumps between heights included", () => {
    const loop = hochfilzen();
    for (const [index, to] of SPLITS.slice(1).entries()) {
      const from = SPLITS[index]!;
      const { climb, descent } = reliefBetween(loop, from, to);
      const gain = heightAt(loop, to) - heightAt(loop, from);
      // A cut step counts for its share of its climb, not for the heights it is cut at.
      expect(climb).toBeGreaterThanOrEqual(gain - 0.5);
      expect(descent).toBeGreaterThanOrEqual(-gain - 0.5);
    }
  });

  it("counts a step cut by the points for the share it covers", () => {
    const loop: CourseLoop = {
      km: 0.1,
      length: 100,
      step: 50,
      heights: [0, 4, 0],
      climbs: [6, 1],
      descents: [2, 5],
      climb: 7,
      heightDifference: 4,
      maxClimb: 4,
      maxGrade: 10,
      verified: false,
    };
    expect(reliefBetween(loop, 25, 75)).toEqual({ climb: 3.5, descent: 3.5 });
    expect(reliefBetween(loop, 0, 100)).toEqual({ climb: 7, descent: 7 });
    expect(reliefBetween(loop, 60, 60)).toEqual({ climb: 0, descent: 0 });
  });
});

describe("courseRoute", () => {
  const get = (path: string) => {
    const url = new URL(`https://server.test${path}`);
    return courseRoute(new Request(url), url);
  };

  it("serves every course, cacheable for a day", async () => {
    const response = get("/v1/courses")!;
    expect(response.status).toBe(200);
    expect(response.headers.get("cache-control")).toBe("public, max-age=86400");
    expect(await response.json()).toEqual({ courses: COURSES });
  });

  it("serves one venue's course by our key or its events' Organizer", async () => {
    expect(await get("/v1/courses/hochfilzen")!.json()).toEqual(courseOf("hochfilzen"));
    expect(((await get("/v1/courses/Oestersund")!.json()) as { venue: string }).venue).toBe("oestersund");
    expect(((await get("/v1/courses/%C3%96stersund")!.json()) as { venue: string }).venue).toBe("oestersund");
  });

  it("answers 404 for a venue without data, where the app keeps a flat course", async () => {
    for (const path of ["/v1/courses/Le%20Grand%20Bornand", "/v1/courses/%E0%A4%A", "/v1/courses/%20"]) {
      const response = get(path)!;
      expect(response.status, path).toBe(404);
      expect(await response.json()).toEqual({ error: "no course for this venue" });
    }
  });

  it("leaves other requests to the Worker's other routes", () => {
    const url = new URL("https://server.test/v1/courses");
    expect(courseRoute(new Request(url, { method: "POST" }), url)).toBeUndefined();
    expect(get("/v1/courses/hochfilzen/2.5")).toBeUndefined();
    expect(get("/v1/tv-coverage")).toBeUndefined();
  });
});

describe("GET /v1/courses", () => {
  it("is answered by the Worker, a venue without data included", async () => {
    const fetch = (path: string) =>
      worker.fetch(new Request(`https://server.test${path}`), env, createExecutionContext());
    const one = await fetch("/v1/courses/hochfilzen");
    expect(one.status).toBe(200);
    expect(await one.json()).toEqual(courseOf("hochfilzen"));
    expect((await fetch("/v1/courses")).status).toBe(200);
    const none = await fetch("/v1/courses/Le%20Grand%20Bornand");
    expect(none.status).toBe(404);
    expect(await none.json()).toEqual({ error: "no course for this venue" });
  });
});
