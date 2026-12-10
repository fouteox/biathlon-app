"""Traces a loop from the organiser's map into map coordinates: work/<venue>-<km>-trace.json, and a
picture of the trace over the map to check it by eye.

usage: python trace.py venues/<venue>.json <km>

The loop's `trace` in the venue file picks the method:
- `markers`: a vector PDF with a crosshair and its distance every 200 m (Hochfilzen). The line is
  routed from marker to marker, which settles where it touches itself, and the markers give the
  scale. `via`: [x, y, metres] waypoints, in page points, where the line touches itself between
  two markers.
- `line`: a raster map. The line is followed straight on at each junction from `start`, or routed
  through `via` waypoints, in pixels, back to `start`.
"""

from __future__ import annotations

import itertools
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import uniform_filter1d
from scipy.optimize import linear_sum_assignment

import relief as R
import skeleton as S


def colour_mask(img: np.ndarray, colour) -> np.ndarray:
    r, g, b = (img[:, :, i].astype(int) for i in range(3))
    if colour == "green":
        return (g > r + 50) & (g > b + 50) & (r < 110)
    if colour == "pdf-green":
        return (g > 80) & (g > r + 40) & (g > b + 40)
    target = np.array(colour["rgb"])
    return np.linalg.norm(img[:, :, :3].astype(int) - target, axis=2) < colour.get("tolerance", 60)


def smoothed(points, size: int, closed: bool) -> list[tuple[float, float]]:
    """A pixel path is a staircase, about 5 % longer than the line it follows: smoothed over a few
    pixels, its length is the drawing's."""
    pts = uniform_filter1d(np.asarray(points, dtype=float), size=size, axis=0, mode="wrap" if closed else "nearest")
    return [(float(x), float(y)) for x, y in pts]


def length(points) -> np.ndarray:
    p = np.asarray(points)
    return np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(p[:, 0]), np.diff(p[:, 1])))])


def by_markers(path: Path, spec: dict, picture: Path) -> dict:
    import pymupdf

    zoom = 6.0
    x0, y0, x1, y1 = spec["clip"]
    page = pymupdf.open(path)[spec.get("page", 0)]
    clip = pymupdf.Rect(x0, y0, x1, y1)
    # Crosshairs: four black curves, unfilled, about 9 pt wide.
    crosshairs: list[tuple[float, float]] = []
    for d in page.get_drawings():
        r = d["rect"]
        if (
            d.get("fill") is None
            and d.get("color") == (0.0, 0.0, 0.0)
            and [i[0] for i in d["items"]] == ["c"] * 4
            and 8 < r.width < 10
            and clip.contains(r)
        ):
            c = ((r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2)
            if all(np.hypot(c[0] - o[0], c[1] - o[1]) > 1 for o in crosshairs):
                crosshairs.append(c)
    labels = []
    for block in page.get_text("dict", clip=clip)["blocks"]:
        for line in block.get("lines", []):
            for span in line["spans"]:
                # "2.436 m": a dot for thousands.
                m = re.fullmatch(r"([\d.]+) m", span["text"].strip())
                if m:
                    bb = span["bbox"]
                    labels.append((float(m.group(1).replace(".", "")), ((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2)))
    cost = np.array([[np.hypot(lb[1][0] - c[0], lb[1][1] - c[1]) for c in crosshairs] for lb in labels])
    li, ci = linear_sum_assignment(cost)
    base = dict(zip(li.tolist(), ci.tolist()))
    # A label sits beside its crosshair, sometimes nearer another: each pair of labels whose
    # crosshairs are both close is tried both ways, and the order that fits the distances best wins.
    ambiguous = [(i, k) for i in base for k in base if i < k and cost[i, base[k]] < 30 and cost[k, base[i]] < 30]
    pix = page.get_pixmap(matrix=pymupdf.Matrix(zoom, zoom), clip=clip)
    img = np.frombuffer(pix.samples, dtype=np.uint8).reshape(pix.height, pix.width, pix.n)[:, :, :3]
    skel = S.centreline(colour_mask(img, spec.get("colour", "pdf-green")), close=3, min_size=500)
    via = [(m, (x, y)) for x, y, m in spec.get("via", [])]

    def attempt(assign):
        markers = sorted((labels[i][0], crosshairs[j]) for i, j in assign.items())
        way = [((c[1] - y0) * zoom, (c[0] - x0) * zoom) for _, c in sorted(markers + via)]
        path, _ = S.route(skel, way)
        pts = smoothed([(x0 + c / zoom, y0 + r / zoom) for r, c in path], 11, closed=False)
        cum = length(pts)
        at = []
        for m, c in markers:
            k = int(np.argmin([(p[0] - c[0]) ** 2 + (p[1] - c[1]) ** 2 for p in pts]))
            at.append((m, float(cum[k])))
        scale = np.polyfit([a for _, a in at], [m for m, _ in at], 1)
        rms = float(np.sqrt(np.mean([(a * scale[0] + scale[1] - m) ** 2 for m, a in at])))
        return rms, markers, pts, at, scale

    best = None
    for flips in itertools.product([False, True], repeat=len(ambiguous)):
        assign = dict(base)
        for (i, k), flip in zip(ambiguous, flips):
            if flip:
                assign[i], assign[k] = assign[k], assign[i]
        result = attempt(assign)
        if best is None or result[0] < best[0]:
            best = result
    rms, markers, pts, at, scale = best
    print(f"{len(markers)} markers, {len(ambiguous)} ambiguous label pairs; metres per point {scale[0]:.4f}")
    for m, a in at:
        fitted = a * scale[0] + scale[1]
        # A marker at a hairpin's tip can read the other leg: one large residual is that.
        print(f"  marker {m:6.0f} m found at {fitted:7.1f} m, residual {fitted - m:+.1f}")
    vis = Image.fromarray(img.copy())
    draw = ImageDraw.Draw(vis)
    draw.line([((x - x0) * zoom, (y - y0) * zoom) for x, y in pts], fill=(255, 0, 0), width=4)
    for _, c in markers:
        p = ((c[0] - x0) * zoom, (c[1] - y0) * zoom)
        draw.ellipse([p[0] - 10, p[1] - 10, p[0] + 10, p[1] + 10], outline=(255, 0, 255), width=4)
    vis.thumbnail((1400, 1400))
    vis.save(picture)
    return {"points": pts, "metresPerUnit": float(scale[0]), "markerRms": rms}


def by_line(path: Path, spec: dict, picture: Path) -> dict:
    x0, y0, x1, y1 = spec["crop"]
    img = np.asarray(Image.open(path).convert("RGB"))[y0:y1, x0:x1]
    skel = S.centreline(colour_mask(img, spec.get("colour", "green")), close=1, min_size=300)
    sx, sy = spec["start"]
    if spec.get("via"):
        way = [(sy - y0, sx - x0)] + [(vy - y0, vx - x0) for vx, vy in spec["via"]] + [(sy - y0, sx - x0)]
        path_rc, _ = S.route(skel, way)
    else:
        path_rc = S.follow(skel, (sy - y0, sx - x0))
    raw = [(float(x0 + c), float(y0 + r)) for r, c in path_rc]
    closed = np.hypot(raw[0][0] - raw[-1][0], raw[0][1] - raw[-1][1]) < 10
    pts = smoothed(raw, 7, closed)
    vis = Image.fromarray(img.copy())
    draw = ImageDraw.Draw(vis)
    draw.line([(x - x0, y - y0) for x, y in pts], fill=(255, 0, 0), width=2)
    vis.resize((vis.width * 2, vis.height * 2)).save(picture)
    print(f"closes within {np.hypot(raw[0][0] - raw[-1][0], raw[0][1] - raw[-1][1]):.0f} px")
    return {"points": pts, "metresPerUnit": None}


def main():
    venue = R.load_venue(sys.argv[1])
    loop = R.loop_of(venue, float(sys.argv[2]))
    spec = loop["trace"]
    source = R.document(venue, spec["document"])
    out = R.work_file(venue, loop, "trace")
    picture = out.with_suffix(".png")
    result = (by_markers if spec["method"] == "markers" else by_line)(source, spec, picture)
    units = float(length(result["points"])[-1])
    result["unitLength"] = units
    print(f"trace {units:.1f} map units; at {loop['placement']['metresPerUnit']} m each, {units * loop['placement']['metresPerUnit']:.0f} m")
    out.write_text(json.dumps(result))
    print(f"wrote {out} and {picture}")


if __name__ == "__main__":
    main()
