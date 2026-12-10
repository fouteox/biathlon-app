"""Checks a loop's profile against the organiser's profile chart and the IBU's figures, and measures
how much the terrain model and the trace's accuracy change it.

usage: python check.py venues/<venue>.json <km> [--align] [--compare cop30]

Writes work/<venue>-<km>-check.json and a plot next to it. The chart is read from the loop's
`chart`: the document, its image when a PDF holds it, two grid lines per axis to calibrate it
(pixel and value), the fill's colour, the columns to read, and the chart's lap `length`.

`--align`, for a closed loop drawn without its start: tries every start and both directions, keeps
the one whose profile lies best over the chart, and prints the loop's `lap` for the venue file.
`--compare cop30` adds Copernicus GLO-30 beside the venue's model.
"""

from __future__ import annotations

import io
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
from PIL import Image
from scipy.ndimage import median_filter

import relief as R


def chart_image(venue: dict, spec: dict) -> np.ndarray:
    path = R.document(venue, spec["document"])
    if path.suffix.lower() == ".pdf":
        import pymupdf

        doc = pymupdf.open(path)
        xref = doc[spec.get("page", 0)].get_images()[spec["image"]][0]
        return np.asarray(Image.open(io.BytesIO(doc.extract_image(xref)["image"])).convert("RGB")).astype(int)
    return np.asarray(Image.open(path).convert("RGB")).astype(int)


def read_chart(img: np.ndarray, spec: dict) -> np.ndarray:
    """The chart's curve, column by column: the top of its filled area, or the middle of the dark
    line drawn on it. [(metres, height)]."""
    (xp0, m0), (xp1, m1) = spec["x"]
    (yp0, h0), (yp1, h1) = spec["y"]
    r, g, b = img[:, :, 0], img[:, :, 1], img[:, :, 2]
    area = (b - r > 25) & (b > 120) if spec["fill"] == "blue" else (g - r > 40) & (g - b > 40) & (g > 60)
    out = []
    for c in range(spec["columns"][0], spec["columns"][1] + 1):
        rows = np.nonzero(area[:, c])[0]
        if len(rows) == 0:
            continue
        # The fill runs down to the axis: climb from its lowest pixel through gaps of a few rows,
        # grid lines, so that labels in the fill's colour above it are left out.
        t = rows[-1]
        for row in rows[::-1][1:]:
            if t - row > 5:
                break
            t = row
        k = t - 1
        while k > 0 and img[k, c].sum() < 300:
            k -= 1
        row = (k + t) / 2 if t - k > 1 else t
        out.append((m0 + (c - xp0) * (m1 - m0) / (xp1 - xp0), h0 + (row - yp0) * (h1 - h0) / (yp1 - yp0)))
    out = np.array(out)
    # The chart's markers, start or shooting, reach the curve as thin lines in the fill's colour.
    outliers = np.abs(out[:, 1] - median_filter(out[:, 1], size=31, mode="nearest")) > 1.5
    return out[~outliers]


def main():
    venue = R.load_venue(sys.argv[1])
    loop = R.loop_of(venue, float(sys.argv[2]))
    align = "--align" in sys.argv
    extra = sys.argv[sys.argv.index("--compare") + 1] if "--compare" in sys.argv else None
    spec = loop["chart"]
    lap_length = spec["length"]
    chart = read_chart(chart_image(venue, spec), spec)
    chart = chart[(chart[:, 0] > spec.get("fromM", 0)) & (chart[:, 0] <= lap_length + 5)]
    grid = np.arange(0, lap_length + 0.1, R.FINE)
    official = R.smooth(np.interp(grid, chart[:, 0], chart[:, 1]), R.FINE, R.SMOOTH)

    line = R.placed(venue, loop) if align else R.oriented(venue, loop)
    centre = (float(np.mean([p[0] for p in line])), float(np.mean([p[1] for p in line])))
    plane = R.Plane(*centre)
    dems = {venue["dem"]["name"]: R.dem_of(venue["dem"], centre)}
    if extra == "cop30":
        dems["Copernicus GLO-30"] = R.copernicus(*centre)

    def on_grid(dem, lateral=None, shift=0.0, reverse=False):
        d, h = R.profile(dem, line, plane, lateral=lateral)
        if reverse:
            h = h[::-1]
        s = grid * d[-1] / lap_length + shift
        return np.interp(s % d[-1] if align else s, d, h), float(d[-1])

    report = {"published": loop.get("published"), "chart": R.figures(grid, official)}
    shift, reverse = 0.0, False
    main_dem = next(iter(dems.values()))
    if align:
        d, h = R.profile(main_dem, line, plane)
        best = None
        for rev in (False, True):
            for s in np.arange(0, d[-1], R.FINE):
                hr = h[::-1] if rev else h
                hh = np.interp((grid * d[-1] / lap_length + s) % d[-1], d, hr)
                err = float(np.sqrt(np.mean((hh - hh.mean() - official + official.mean()) ** 2)))
                if best is None or err < best[0]:
                    best = (err, float(s), rev)
        _, shift, reverse = best
        print(json.dumps({"lap": {"closed": True, "startM": shift, "reversed": reverse}}), f"shape rms {best[0]:.2f} m")

    profiles = {}
    for name, dem in dems.items():
        hh, trace_length = on_grid(dem, shift=shift, reverse=reverse)
        profiles[name] = hh
        bias = float(np.mean(hh - official))
        g0, g1 = R.segment_grades(grid, official), R.segment_grades(grid, hh)
        report[name] = {
            "trace_length_m": round(trace_length, 1),
            "figures": R.figures(grid, hh),
            "height_bias_m": round(bias, 1),
            "height_rms_m": round(float(np.sqrt(np.mean((hh - official - bias) ** 2))), 2),
            "grade50_rms_pp": round(float(np.sqrt(np.mean((g1 - g0) ** 2))), 2),
            "grade50_max_pp": round(float(np.abs(g1 - g0).max()), 1),
            "heights_every_50m_only": R.figures(grid[:: int(R.STEP / R.FINE)], hh[:: int(R.STEP / R.FINE)]),
        }
    names = list(profiles)
    for other in names[1:]:
        report[f"{names[0]} against {other}"] = R.compare((grid, profiles[names[0]]), (grid, profiles[other]))
    sens = {}
    for offset in (-10, -5, 5, 10):
        hh, _ = on_grid(main_dem, lateral=lambda n, o=offset: np.full(n, float(o)), shift=shift, reverse=reverse)
        sens[f"offset {offset:+d} m"] = R.compare((grid, profiles[names[0]]), (grid, hh))
    for sigma in (3, 5, 10):
        worst = None
        for seed in range(5):
            noise = lambda n, s=sigma, k=seed: R.smooth_noise(n, s, R.FINE, k)  # noqa: E731
            hh, _ = on_grid(main_dem, lateral=noise, shift=shift, reverse=reverse)
            c = R.compare((grid, profiles[names[0]]), (grid, hh))
            if worst is None or abs(c["d_tc"]) > abs(worst["d_tc"]):
                worst = c
        sens[f"noise sigma {sigma} m, worst of 5"] = worst
    report[f"trace sensitivity on {names[0]}"] = sens
    out = R.work_file(venue, loop, "check")
    out.write_text(json.dumps(report, indent=1))
    print(json.dumps(report, indent=1))

    fig, ax = plt.subplots(2, 1, figsize=(14, 8), sharex=True)
    ax[0].plot(grid, official, "k", lw=2, label="organiser's chart")
    edges = np.arange(0, lap_length, R.STEP)
    g = R.segment_grades(grid, official)
    ax[1].step(edges[: len(g)], g, "k", where="post", label="organiser's chart")
    for (name, hh), colour in zip(profiles.items(), ("r", "b")):
        ax[0].plot(grid, hh, colour, lw=1, label=name)
        g = R.segment_grades(grid, hh)
        ax[1].step(edges[: len(g)], g, colour, where="post", label=name)
    ax[0].set_ylabel("m")
    ax[1].set_ylabel("grade over 50 m, %")
    ax[1].set_xlabel("m from the lap's start")
    for a in ax:
        a.legend()
        a.grid(alpha=0.3)
    fig.savefig(out.with_suffix(".png"), dpi=80, bbox_inches="tight")


if __name__ == "__main__":
    main()
