"""Finds where a traced loop lies on the ground: the rotation and shift that lay it best over
OpenStreetMap's nordic trails near the stadium, which are pieces of the same trails. Prints the
loop's `placement` for the venue file; `build.py` and `check.py` apply it as it stands there.

usage: python place.py venues/<venue>.json <km>

Needs the OSM answer of `fetch.py --osm`. The loop's `placement` gives the first guess: `anchor`, a
map point placed first at `at` (lat, lon); `metresPerUnit`, the map's scale, from the markers or
from the loop's length over the trace's; `search`, the shifts in metres and rotations in degrees to
try. The scale stays as given unless `--free-scale`: the search then fits it too, a check of it.

Loss: each OSM point's distance to the trace, capped at 20 m, so that trails off the course weigh
no more than a fixed amount.
"""

from __future__ import annotations

import json
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np
from scipy.optimize import minimize
from scipy.spatial import cKDTree

import relief as R

CAP = 20.0


def main():
    venue = R.load_venue(sys.argv[1])
    loop = R.loop_of(venue, float(sys.argv[2]))
    free_scale = "--free-scale" in sys.argv
    guess = loop["placement"]
    search = guess.get("search", {"shiftM": 150, "rotationDeg": [-180, 180]})
    trace = json.loads(R.work_file(venue, loop, "trace").read_text())
    pts = np.array(trace["points"], dtype=float)
    ax, ay = guess["anchor"]
    mpu = guess["metresPerUnit"]
    u, v = (pts[:, 0] - ax) * mpu, -(pts[:, 1] - ay) * mpu
    plane = R.Plane(*guess["at"])
    osm = []
    for e in json.loads((R.CACHE / f"osm-{venue['venue']}.json").read_text())["elements"]:
        if e["type"] != "way" or "geometry" not in e or e.get("tags", {}).get("piste:type") != "nordic":
            continue
        d, la, lo = R.resample([(p["lat"], p["lon"]) for p in e["geometry"]], 5.0, plane)
        x, y = plane.xy(la, lo)
        keep = np.hypot(x, y) < 1500
        osm.extend(zip(x[keep], y[keep]))
    osm = np.array(osm)

    def place(p):
        s, theta, tx, ty = p if free_scale else (1.0, *p[1:])
        c, sn = math.cos(theta), math.sin(theta)
        return s * (c * u - sn * v) + tx, s * (sn * u + c * v) + ty

    def loss(p):
        x, y = place(p)
        d, _ = cKDTree(np.column_stack([x, y])).query(osm)
        return float(np.minimum(d, CAP).mean())

    best = None
    reach = search["shiftM"]
    for deg in range(search["rotationDeg"][0], search["rotationDeg"][1], 3):
        for tx in np.arange(-reach, reach + 1, 25):
            for ty in np.arange(-reach, reach + 1, 25):
                p = (1.0, math.radians(deg), tx, ty)
                value = loss(p)
                if best is None or value < best[0]:
                    best = (value, p)
    res = minimize(loss, best[1], method="Nelder-Mead", options={"xatol": 0.01, "fatol": 0.001, "maxiter": 4000})
    s, theta, tx, ty = res.x if free_scale else (1.0, *res.x[1:])
    x, y = place(res.x)
    d, _ = cKDTree(np.column_stack([x, y])).query(osm)
    near = d[d < CAP]
    print(f"OSM points within {CAP:.0f} m of the trace: {len(near)}/{len(d)}, median {np.median(near):.1f} m")
    if free_scale:
        print(f"fitted scale x{s:.4f} of the given one: a check, the placement keeps the given scale")
        return
    placement = {k: guess[k] for k in ("anchor", "at")} | {
        "metresPerUnit": mpu,
        "rotationDeg": round(math.degrees(theta), 2),
        "shiftM": [round(float(tx), 2), round(float(ty), 2)],
    }
    if "search" in guess:
        placement["search"] = guess["search"]
    print(json.dumps({"placement": placement}))


if __name__ == "__main__":
    main()
