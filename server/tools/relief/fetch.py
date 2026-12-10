"""Downloads what a venue's loops are built from into the cache: the organiser's maps, checked
against their recorded sha256, and the venue's terrain model when it comes from a service. With
`--osm`, also OpenStreetMap's nordic trails around the stadium, which only `place.py` needs.

usage: python fetch.py venues/<venue>.json [--osm]
"""

from __future__ import annotations

import hashlib
import json
import sys
import time
import urllib.parse
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import relief as R

# Public Overpass instances, tried in turn when one is at capacity.
OVERPASS = [
    "https://overpass-api.de/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]


def fetch_osm(venue: dict) -> Path:
    path = R.CACHE / f"osm-{venue['venue']}.json"
    if path.exists():
        return path
    lat, lon = venue["osm"]["centre"]
    around = f"(around:{venue['osm']['radius']},{lat},{lon})"
    query = f"""[out:json][timeout:120];
(
  way["piste:type"="nordic"]{around};
  nwr["sport"="biathlon"]{around};
);
out tags geom;
"""
    body = urllib.parse.urlencode({"data": query}).encode()
    wait = 15
    for _ in range(2):
        for endpoint in OVERPASS:
            try:
                answer = R.http_get(endpoint, data=body, retries=1)
                json.loads(answer)
                path.write_bytes(answer)
                return path
            except Exception as error:
                print(f"{endpoint}: {error}; trying the next instance in {wait} s")
                time.sleep(wait)
                wait *= 2
    raise SystemExit("no Overpass instance answered")


def main():
    venue = R.load_venue(sys.argv[1])
    for key in venue["documents"]:
        path = R.document(venue, key)
        # A new document's sha256, for the venue file once its loops are set.
        print(path, "sha256", hashlib.sha256(path.read_bytes()).hexdigest())
    if venue["dem"]["kind"] == "url":
        print(R.dem_of(venue["dem"], (0.0, 0.0)).name)
    if "--osm" in sys.argv:
        print(fetch_osm(venue))


if __name__ == "__main__":
    main()
