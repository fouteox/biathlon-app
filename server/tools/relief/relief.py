"""Shared code of the relief tools: venue files, downloads, the local plane, terrain models, and the
figures of a profile as the IBU's rules define them.

Distances are along a local equirectangular plane around the venue, which over a few kilometres
differs from the geodesic by far less than a metre.
"""

from __future__ import annotations

import hashlib
import json
import math
import os
import time
import urllib.error
import urllib.request
from pathlib import Path

import numpy as np

TOOL = Path(__file__).resolve().parent
# Downloads and intermediate files, both left out of git: RELIEF_CACHE and RELIEF_WORK move them.
CACHE = Path(os.environ.get("RELIEF_CACHE", TOOL / "cache"))
WORK = Path(os.environ.get("RELIEF_WORK", TOOL / "work"))
# A generic client name: the public services get nothing about the app or its users.
USER_AGENT = "biathlon-relief-tools"
os.environ.setdefault("GDAL_HTTP_USERAGENT", USER_AGENT)
os.environ.setdefault("GDAL_DISABLE_READDIR_ON_OPEN", "EMPTY_DIR")
os.environ.setdefault("CPL_VSIL_CURL_ALLOWED_EXTENSIONS", ".tif")

FINE = 5.0  # metres between samples along a trace
SMOOTH = 25.0  # metres of running mean on the fine profile: a skier's scale, and above a model's noise
STEP = 50  # metres between the heights the app gets


# ---------------------------------------------------------------- venue files


def load_venue(path: str | Path) -> dict:
    venue = json.loads(Path(path).read_text())
    venue["_path"] = str(path)
    return venue


def loop_of(venue: dict, km: float) -> dict:
    for loop in venue["loops"]:
        if abs(loop["km"] - km) < 1e-6:
            return loop
    raise SystemExit(f"{venue['venue']} has no {km} km loop in {venue['_path']}")


def work_file(venue: dict, loop: dict, kind: str) -> Path:
    WORK.mkdir(parents=True, exist_ok=True)
    return WORK / f"{venue['venue']}-{loop['km']}-{kind}.json"


# ---------------------------------------------------------------- downloads


def http_get(url: str, data: bytes | None = None, retries: int = 4) -> bytes:
    request = urllib.request.Request(url, data=data, headers={"User-Agent": USER_AGENT})
    for attempt in range(retries):
        try:
            with urllib.request.urlopen(request, timeout=300) as response:
                return response.read()
        except urllib.error.HTTPError as error:
            # A missing document stays missing; a busy server may answer later.
            if error.code < 500 or attempt == retries - 1:
                raise
        except OSError:
            if attempt == retries - 1:
                raise
            time.sleep(5 * 2**attempt)
    raise RuntimeError("unreachable")


def cached(name: str, url: str, sha256: str | None = None) -> Path:
    """`url`'s body, downloaded once into the cache. With `sha256`, a changed document stops the run:
    the organiser has redrawn the map, and the loop's parameters must be checked again."""
    path = CACHE / name
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists():
        body = http_get(url)
        path.write_bytes(body)
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    if sha256 and digest != sha256:
        raise SystemExit(f"{name} changed since its parameters were set: sha256 {digest}, expected {sha256}")
    return path


def document(venue: dict, key: str) -> Path:
    spec = venue["documents"][key]
    return cached(spec["file"], spec["url"], spec.get("sha256"))


# ---------------------------------------------------------------- geometry


class Plane:
    """A local equirectangular plane around (lat0, lon0), in metres east and north."""

    def __init__(self, lat0: float, lon0: float):
        self.lat0, self.lon0 = lat0, lon0
        self.kx = 111_320.0 * math.cos(math.radians(lat0))
        self.ky = 110_574.0

    def xy(self, lat, lon):
        return (np.asarray(lon) - self.lon0) * self.kx, (np.asarray(lat) - self.lat0) * self.ky

    def latlon(self, x, y):
        return self.lat0 + np.asarray(y) / self.ky, self.lon0 + np.asarray(x) / self.kx


def haversine(a, b) -> float:
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 2 * 6_371_008.8 * math.asin(math.sqrt(h))


def resample(line, step: float, plane: Plane):
    """Points every `step` metres along `line`, its last point included: distances, lats, lons."""
    lat = np.array([p[0] for p in line])
    lon = np.array([p[1] for p in line])
    x, y = plane.xy(lat, lon)
    s = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(x), np.diff(y)))])
    d = np.append(np.arange(0.0, s[-1], step), s[-1])
    la, lo = plane.latlon(np.interp(d, s, x), np.interp(d, s, y))
    return d, la, lo


def _normals(x, y, step: float, span: float = 20.0):
    """Unit normals, left of travel, from the tangent over `span` metres: a corner turns them smoothly."""
    k = max(1, int(round(span / step / 2)))
    xp = np.concatenate([x[:1].repeat(k), x, x[-1:].repeat(k)])
    yp = np.concatenate([y[:1].repeat(k), y, y[-1:].repeat(k)])
    dx, dy = xp[2 * k :] - xp[: -2 * k], yp[2 * k :] - yp[: -2 * k]
    n = np.hypot(dx, dy)
    n[n == 0] = 1
    return -dy / n, dx / n


def displaced(la, lo, lateral, plane: Plane, step: float):
    """Points `step` metres apart along a trace, each moved `lateral` metres to its left."""
    x, y = plane.xy(la, lo)
    nx, ny = _normals(x, y, step)
    return plane.latlon(x + nx * lateral, y + ny * lateral)


def smooth_noise(n: int, sigma: float, step: float, seed: int, correlation: float = 25.0):
    """A random lateral error of standard deviation `sigma`, correlated over `correlation` metres,
    as a hand drawing or a GPS track has."""
    rng = np.random.default_rng(seed)
    half = int(3 * correlation / step)
    kernel = np.exp(-0.5 * (np.arange(-half, half + 1) * step / correlation) ** 2)
    noise = np.convolve(rng.normal(0, 1, n + 2 * half), kernel, mode="same")[half : half + n]
    return noise / noise.std() * sigma


# ---------------------------------------------------------------- from a map to the ground


def placed(venue: dict, loop: dict) -> list[tuple[float, float]]:
    """The loop's trace on the ground: its map coordinates through the loop's `placement`, the
    similarity transform `place.py` finds. Map y runs down the page."""
    trace = json.loads(work_file(venue, loop, "trace").read_text())
    p = loop["placement"]
    ax, ay = p["anchor"]
    s, rot = p["metresPerUnit"], math.radians(p["rotationDeg"])
    tx, ty = p["shiftM"]
    pts = np.array(trace["points"], dtype=float)
    u, v = (pts[:, 0] - ax) * s, -(pts[:, 1] - ay) * s
    x = math.cos(rot) * u - math.sin(rot) * v + tx
    y = math.sin(rot) * u + math.cos(rot) * v + ty
    la, lo = Plane(*p["at"]).latlon(x, y)
    return list(zip(la.tolist(), lo.tolist()))


def oriented(venue: dict, loop: dict) -> list[tuple[float, float]]:
    """The placed trace from the lap's start, the way the athletes run it. A closed loop drawn
    without a start is turned by its `lap`: `startM` metres along the trace as drawn, `reversed`
    when the athletes run it against the drawing."""
    line = placed(venue, loop)
    lap = loop.get("lap", {})
    if not lap.get("closed"):
        return line
    if haversine(line[0], line[-1]) > 15:
        raise SystemExit(f"{venue['venue']} {loop['km']} km: the trace does not close")
    plane = Plane(*loop["placement"]["at"])
    d, la, lo = resample(line[:-1] + [line[0]], 1.0, plane)
    pts = list(zip(la.tolist(), lo.tolist()))
    if lap.get("reversed"):
        pts.reverse()
        d = d[-1] - d[::-1]
    start = int(np.argmin(np.abs(d[:-1] - lap.get("startM", 0.0))))
    body = pts[:-1]
    return body[start:] + body[:start] + [body[start]]


# ---------------------------------------------------------------- terrain models


class Raster:
    """A GeoTIFF read whole, sampled bilinearly in its own CRS."""

    def __init__(self, path: Path, name: str, zero_is_nodata: bool = False):
        import rasterio
        from pyproj import Transformer

        self.name = name
        with rasterio.open(path) as ds:
            self.z = ds.read(1).astype(float)
            if ds.nodata is not None:
                self.z[self.z == ds.nodata] = np.nan
            self.transform = ds.transform
            self.to_crs = Transformer.from_crs("EPSG:4326", ds.crs, always_xy=True)
        self.z[self.z < -1000] = np.nan
        if zero_is_nodata:
            self.z[self.z == 0] = np.nan

    def sample(self, lat, lon):
        x, y = self.to_crs.transform(np.asarray(lon), np.asarray(lat))
        col, row = ~self.transform * (np.asarray(x), np.asarray(y))
        # Pixel centres sit at .5: bilinear between the four around the point.
        c, r = np.asarray(col) - 0.5, np.asarray(row) - 0.5
        c0, r0 = np.floor(c).astype(int), np.floor(r).astype(int)
        fc, fr = c - c0, r - r0
        h, w = self.z.shape
        if (c0 < 0).any() or (r0 < 0).any() or (c0 + 1 >= w).any() or (r0 + 1 >= h).any():
            raise SystemExit(f"{self.name}: the trace leaves the raster")
        z = self.z
        top = z[r0, c0] * (1 - fc) + z[r0, c0 + 1] * fc
        bottom = z[r0 + 1, c0] * (1 - fc) + z[r0 + 1, c0 + 1] * fc
        return top * (1 - fr) + bottom * fr


def copernicus(lat: float, lon: float, half_deg: float = 0.03) -> Raster:
    """Copernicus GLO-30 around (lat, lon), a window of the AWS open-data COGs, cached as a GeoTIFF."""
    import rasterio
    from rasterio.windows import from_bounds

    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / f"cop30-{lat:.3f}-{lon:.3f}.tif"
    if not path.exists():
        ns = f"{'N' if lat >= 0 else 'S'}{abs(math.floor(lat)):02d}_00"
        ew = f"{'E' if lon >= 0 else 'W'}{abs(math.floor(lon)):03d}_00"
        tile = f"Copernicus_DSM_COG_10_{ns}_{ew}_DEM"
        with rasterio.open(f"/vsicurl/https://copernicus-dem-30m.s3.amazonaws.com/{tile}/{tile}.tif") as ds:
            window = from_bounds(lon - half_deg * 2, lat - half_deg, lon + half_deg * 2, lat + half_deg, ds.transform)
            # Whole pixels: a fractional window would be read by nearest pixel yet georeferenced at
            # its fractional origin, the heights then misplaced by up to a pixel, 20 to 30 m.
            window = window.round_offsets(op="floor").round_lengths(op="ceil")
            data = ds.read(1, window=window)
            profile = ds.profile | {
                "width": data.shape[1],
                "height": data.shape[0],
                "transform": ds.window_transform(window),
                "driver": "GTiff",
                "tiled": False,
                "compress": "deflate",
            }
            profile.pop("blockxsize", None)
            profile.pop("blockysize", None)
            with rasterio.open(path, "w", **profile) as out:
                out.write(data, 1)
    return Raster(path, "Copernicus GLO-30")


def dem_of(spec: dict, centre: tuple[float, float]) -> Raster:
    """A venue's terrain model: `cop30`, or `url`, a GeoTIFF that a WCS or WMS answers for the
    venue's area, downloaded once."""
    if spec["kind"] == "cop30":
        return copernicus(*centre)
    if spec["kind"] == "url":
        path = cached(spec["file"], spec["url"])
        if not path.read_bytes()[:4] in (b"II*\x00", b"MM\x00*"):
            path.unlink()
            raise SystemExit(f"{spec['name']}: the service did not answer a GeoTIFF")
        return Raster(path, spec["name"], spec.get("zeroIsNodata", False))
    raise SystemExit(f"unknown terrain model kind {spec['kind']}")


# ---------------------------------------------------------------- profiles and their figures


def smooth(h: np.ndarray, step: float, window_m: float) -> np.ndarray:
    """Running mean over `window_m` metres, wrapped around a loop."""
    n = max(1, int(round(window_m / step)))
    if n <= 1:
        return h.copy()
    pad = n // 2
    wrapped = np.concatenate([h[-pad - 1 : -1], h, h[1 : pad + 1]])
    return np.convolve(wrapped, np.ones(n) / n, mode="same")[pad : pad + len(h)]


def profile(dem: Raster, line, plane: Plane, lateral=None):
    """Heights every FINE metres along `line`, smoothed over SMOOTH metres. `lateral`, metres per
    sample, moves each sample sideways while keeping the distances: a trace off the trail."""
    d, la, lo = resample(line, FINE, plane)
    if lateral is not None:
        la, lo = displaced(la, lo, lateral(len(d)), plane, FINE)
    h = dem.sample(la, lo)
    if np.isnan(h).any():
        raise SystemExit(f"{dem.name}: {int(np.isnan(h).sum())} samples without height")
    return d, smooth(h, FINE, SMOOTH)


def max_climb(d: np.ndarray, h: np.ndarray, interruption: float = 200.0) -> float:
    """The rules' MC (ECR 1.4.10.2): the height of one climb, "uninterrupted by a flat or downhill
    of at least 200 m in length". A climb starts at a low point and goes on while it reaches a new
    high within 200 m of the last, without falling below its start; the loop is closed, so a climb
    may run across its start."""
    length = d[-1]
    dd = np.concatenate([d, d[1:] + length])
    hh = np.concatenate([h, h[1:]])
    starts = [i for i in range(len(d)) if (i == 0 or hh[i] <= hh[i - 1]) and hh[i] <= hh[i + 1]]
    best = 0.0
    for a in starts:
        top, top_at = hh[a], dd[a]
        k = a + 1
        while k < len(hh) and dd[k] - dd[a] < length:
            if hh[k] < hh[a]:
                break
            if hh[k] > top:
                top, top_at = hh[k], dd[k]
            elif dd[k] - top_at >= interruption:
                break
            k += 1
        best = max(best, float(top - hh[a]))
    return best


def figures(d: np.ndarray, h: np.ndarray) -> dict:
    """A profile's HD, TC and MC, and its steepest grade over 10, 25 and 50 m."""
    dh = np.diff(h)
    step = float(d[1] - d[0])
    grades = {}
    for span in (10, 25, 50):
        k = max(1, int(round(span / step)))
        grades[f"max_grade_{span}m"] = round(float(((h[k:] - h[:-k]) / (d[k:] - d[:-k])).max()) * 100, 1)
    return {
        "length_m": round(float(d[-1])),
        "min_m": round(float(h.min()), 1),
        "max_m": round(float(h.max()), 1),
        "hd_m": round(float(h.max() - h.min()), 1),
        "tc_m": round(float(dh[dh > 0].sum()), 1),
        "mc_m": round(max_climb(d, h), 1),
        **grades,
    }


def segment_grades(d, h, span=STEP):
    """The mean grade of each `span`-metre segment, in percent."""
    edges = np.arange(0, d[-1] + 1e-6, span)
    if edges[-1] < d[-1]:
        edges = np.append(edges, d[-1])
    he = np.interp(edges, d, h)
    return np.diff(he) / np.diff(edges) * 100


def compare(base, other) -> dict:
    """How `other`, a profile on the same distances, departs from `base`."""
    (d0, h0), (d1, h1) = base, other
    g0, g1 = segment_grades(d0, h0), segment_grades(d1, h1)
    n = min(len(g0), len(g1))
    diff = g1[:n] - g0[:n]
    f0, f1 = figures(d0, h0), figures(d1, h1)
    return {
        "d_tc": round(f1["tc_m"] - f0["tc_m"], 1),
        "d_hd": round(f1["hd_m"] - f0["hd_m"], 1),
        "d_mc": round(f1["mc_m"] - f0["mc_m"], 1),
        "grade50_rms_pp": round(float(np.sqrt((diff**2).mean())), 2),
        "grade50_max_pp": round(float(np.abs(diff).max()), 1),
    }
