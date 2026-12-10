"""The season's check: reads the IBU's C82 "Competition Data Summary" of an event's races, their
loops, height difference, max climb and total climb, and sets them against the venue's loops in
the server's course data. Organisers redraw their loops: a loop that no longer matches needs a new
trace from the season's maps.

usage: python c82.py <season> <event> <venue> [--courses ../../src/courses.json]
       python c82.py 2627 CP02 hochfilzen

The C82s are public, without a key, once a race is over.
"""

from __future__ import annotations

import json
import re
import sys
import urllib.error
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import relief as R

# Women's and men's sprints, pursuits, individuals, short individuals and mass starts: the races
# whose C82 gives the course. Relays give it per leg elsewhere.
RACES = ["SWSP", "SMSP", "SWPU", "SMPU", "SWIN", "SMIN", "SWSI", "SMSI", "SWMS", "SMMS"]
URL = "https://ibu.blob.core.windows.net/docs/{season}/BT/SWRL/{event}/{race}/C82_v1.pdf"
# How far a loop's figures may stray from the C82's before it is flagged: the C82 rounds, and a
# terrain model smooths short bumps or adds the forest's.
TOLERANCE = {"hd": 5.0, "mc": 5.0, "tc_per_lap": 0.15}


def figures(path: Path) -> dict | None:
    from pypdf import PdfReader

    text = "\n".join(page.extract_text() for page in PdfReader(path).pages)
    m = re.search(
        r"Course Information\n(.*?)\nTotal Course Length\n([\d.]+)\s*m\nHeight Difference\n([\d.]+)\s*m\n"
        r"Max\. Climb\n([\d.]+)\s*m\nTotal Climb\n([\d.]+)\s*m",
        text,
        re.S,
    )
    if not m:
        return None
    loops = [(int(n), float(km)) for n, km in re.findall(r"(\d+)\s*x\s*([\d.]+)\s*km", m.group(1))]
    return {"loops": loops, "total": float(m.group(2)), "hd": float(m.group(3)), "mc": float(m.group(4)), "tc": float(m.group(5))}


def main():
    season, event, key = sys.argv[1:4]
    courses_path = Path(sys.argv[sys.argv.index("--courses") + 1]) if "--courses" in sys.argv else R.TOOL.parents[1] / "src/courses.json"
    course = next((c for c in json.loads(courses_path.read_text())["courses"] if c["venue"] == key), None)
    loops = {loop["km"]: loop for loop in (course or {"loops": []})["loops"]}
    flagged = 0
    for race in RACES:
        try:
            path = R.cached(f"c82/{season}-{event}-{race}.pdf", URL.format(season=season, event=event, race=race))
        except urllib.error.HTTPError:
            continue
        f = figures(path)
        if not f or len(f["loops"]) != 1:
            print(f"{race}: no single loop in its course information")
            continue
        laps, km = f["loops"][0]
        tc_per_lap = f["tc"] / laps
        print(f"{race}: {laps} x {km} km, HD {f['hd']}, MC {f['mc']}, TC {f['tc']}, {tc_per_lap:.1f} a lap")
        loop = loops.get(km)
        if not loop:
            print(f"  no {km} km loop in the course data")
            continue
        gaps = {
            "hd": loop["heightDifference"] - f["hd"],
            "mc": loop["maxClimb"] - f["mc"],
            "tc_per_lap": (loop["climb"] - tc_per_lap) / tc_per_lap,
        }
        off = [name for name, gap in gaps.items() if abs(gap) > TOLERANCE[name]]
        # An unverified loop is known to stray, its terrain model mostly: only a verified one that
        # no longer matches fails the check.
        flagged += bool(off) and loop["verified"]
        status = f"OFF in {', '.join(off)}" if off else "matches"
        print(
            f"  course data: HD {loop['heightDifference']}, MC {loop['maxClimb']}, TC {loop['climb']}: {status}"
            + ("" if loop["verified"] else ", a loop marked unverified")
        )
    if flagged:
        raise SystemExit(f"{flagged} race(s) do not match a verified loop: retrace it from this season's maps")


if __name__ == "__main__":
    main()
