"""Writes the server's course data from the venue files: each loop's trace, from the lap's start,
on the venue's terrain model.

usage: python build.py venues/*.json --out ../../src/courses.json

Each loop gets a height every STEP metres and at its end, with the climb and descent inside each
step from the FINE-metre profile: heights alone every 50 m miss the bumps between them, a fifth of
the climb at Hochfilzen.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np

import relief as R

COURSE_FIELDS = ("venue", "name", "organizers", "nation", "season", "trace", "elevation", "attribution")


def loop_data(venue: dict, loop: dict) -> dict:
    line = R.oriented(venue, loop)
    centre = (float(np.mean([p[0] for p in line])), float(np.mean([p[1] for p in line])))
    d, h = R.profile(R.dem_of(venue["dem"], centre), line, R.Plane(*centre))
    # Every STEP metres and the loop's end; a last step shorter than a metre joins the one before.
    marks = np.append(np.arange(0.0, d[-1] - 1.0, R.STEP), d[-1])
    climbs, descents = [], []
    for a, b in zip(marks, marks[1:]):
        inside = np.concatenate([[np.interp(a, d, h)], h[(d > a) & (d < b)], [np.interp(b, d, h)]])
        dh = np.diff(inside)
        climbs.append(round(float(dh[dh > 0].sum()), 1))
        descents.append(round(abs(float(dh[dh < 0].sum())), 1))
    f = R.figures(d, h)
    print(venue["venue"], loop["km"], f)
    return {
        "km": loop["km"],
        "length": round(float(d[-1])),
        "step": R.STEP,
        "heights": [round(float(x), 1) for x in np.interp(marks, d, h)],
        "climbs": climbs,
        "descents": descents,
        "climb": round(f["tc_m"]),
        "heightDifference": round(f["hd_m"]),
        "maxClimb": round(f["mc_m"]),
        "maxGrade": round(f["max_grade_25m"]),
        "verified": loop["verified"],
    }


def main():
    if "--out" not in sys.argv:
        raise SystemExit(__doc__)
    out = Path(sys.argv[sys.argv.index("--out") + 1])
    paths = [a for a in sys.argv[1:] if a.endswith(".json") and a != str(out)]
    courses = []
    for path in sorted(paths):
        venue = R.load_venue(path)
        loops = [loop_data(venue, loop) for loop in venue["loops"] if loop.get("ship", True)]
        if loops:
            courses.append({k: venue[k] for k in COURSE_FIELDS} | {"loops": loops})
    out.write_text(json.dumps({"courses": courses}, ensure_ascii=False, indent=2) + "\n")
    print(f"wrote {out}: run `npx vp fmt` on it, then `npm run check`")


if __name__ == "__main__":
    main()
