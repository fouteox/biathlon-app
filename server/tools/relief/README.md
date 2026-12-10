# Loop relief

These tools build `server/src/courses.json`, the relief of each venue's ski loops that the Worker serves, and check each loop against the organiser's profile chart and the IBU's figures.

The IBU publishes no profile. Each loop is traced from the organiser's course map, placed on the ground against OpenStreetMap's trails, and laid on the country's best public terrain model, or on Copernicus GLO-30 where no better one can be had. Each loop then gets a height every 50 m, with the climb and descent inside each step.

## Setup

Python 3.12 or later, run from this folder:

```sh
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

Downloads go to `cache/` and intermediate files to `work/`, both ignored by git. `RELIEF_CACHE` and `RELIEF_WORK` move them elsewhere. The tools send a generic User-Agent, `biathlon-relief-tools`, and nothing about the app.

## Files

- `venues/<venue>.json`: everything a venue's loops are rebuilt from. It holds the organisers' documents by URL and sha256, the terrain model, and per loop how to trace it, where it lies, its lap's start, how to read its chart, and the IBU's figures.
- `fetch.py`: downloads the documents, the terrain model, and with `--osm` the trails around the stadium.
- `trace.py`: traces a loop from its map into `work/`, with a picture of the trace to check by eye.
- `place.py`: finds where the trace lies on the ground, against OSM's nordic trails.
- `check.py`: sets the profile against the organiser's chart and the C82 figures, and measures how much the terrain model and the trace's accuracy change it.
- `build.py`: writes `courses.json` from the venue files.
- `c82.py`: the season's check against the IBU's C82 summaries.
- `relief.py` and `skeleton.py`: shared code.

## Adding or refreshing a loop

1. Add the organiser's map to the venue file's `documents`, with its URL and a cache file name. Run `.venv/bin/python fetch.py venues/<venue>.json` and record the sha256 it prints. A document that later changes stops every run until its loops are checked again.
2. Describe the loop's `trace`:
   - `markers`, for a vector PDF with a crosshair and its distance every 200 m, like Hochfilzen's: the page, the lap map's `clip` in page points, and `via` waypoints `[x, y, metres]` where the line touches itself between two markers.
   - `line`, for a raster map: the `crop` in pixels, the line's `colour`, the `start` pixel, and `via` waypoints if going straight on at each junction takes a wrong turn.

   Run `.venv/bin/python trace.py venues/<venue>.json <km>` and look at `work/<venue>-<km>-trace.png`.

3. Place it. In `placement`, set `anchor`, a map point you can find on the ground such as the start, and `at`, its latitude and longitude read on OpenStreetMap. Set `metresPerUnit` from `trace.py`'s markers, or the loop's length over the trace's length in map units. Run `fetch.py --osm`, then `.venv/bin/python place.py venues/<venue>.json <km>`, and paste the `placement` it prints. `--free-scale` fits the scale too, as a check: it should land within a few percent of 1.

   Where OSM has no trail along the course, as at Le Grand-Bornand, where the loops are laid on snow, the placement must be set by hand from three or more control points.

4. Check it. Fill the loop's `chart`: the document, its image index when a PDF holds it, two grid lines per axis as `[pixel, value]`, the fill's colour, the columns to read, and the lap's `length`. For a closed loop drawn without its start, run `check.py` with `--align` and paste the `lap` it prints. Then run `.venv/bin/python check.py venues/<venue>.json <km> --compare cop30`.

   Set `verified` to true only when the profile lies on the chart, within about 2 m RMS, and HD, MC and TC per lap agree with `published`, the C82's figures.

5. Build and check the server:

   ```sh
   .venv/bin/python build.py venues/*.json --out ../../src/courses.json
   cd ../.. && npx vp fmt src/courses.json && npm run check
   ```

The traced coordinates stay out of git. They derive from the organisers' maps, whose licence is not stated, so the venue files keep only the documents' URLs and hashes and our own parameters. A rebuild traces the loops again from the maps.

## Sources that need an account or a key

Keys stay out of the venue files and out of git. Where a model needs one, download its GeoTIFF for the venue's area with your account, put it in `cache/` under the `file` name of the venue's `dem`, with `kind` `url`, and keep a URL without the key in the venue file for reference. `fetch.py` uses a cached file as it is.

- **Sweden, Lantmäteriet Markhöjdmodell, 1 m.** The STAC catalogue at `https://api.lantmateriet.se/stac-hojd/v1/` lists the tiles without an account, but the files at `dl1.lantmateriet.se` answer 401. Create an account on Geotorget, `https://geotorget.lantmateriet.se`, and apply for permission, « behörighet », to download the elevation model. The download then takes your Geotorget user and password as HTTP Basic auth. Tiles are 10 km square, in EPSG:5845. This would replace Copernicus at Östersund, where the forest makes it read about 2 m high on average and give 15 m more climb per lap than the C82.
- **Finland, NLS elevation model, 2 m.** Register in My Account on `https://www.maanmittauslaitos.fi`, and create an API key there. The WCS at `https://avoin-karttakuva.maanmittauslaitos.fi/ortokuvat-ja-korkeusmallit/wcs/v2` takes it as the Basic auth user name, with an empty password, or as `api-key=` in the query. This is needed for Kontiolahti.

Other national models are open, with no key needed, but these were down when last checked: Thuringia's downloads, for Oberhof, have been offline since 20.11.2026, and Slovenia's ARSO LiDAR server answered 503. Norway's point API answers from contours today; use its WCS, which requires `version=1.0.0`.

## Licences and attribution

The app must show each source's attribution with a profile. `build.py` copies the venue's `attribution` into the data.

| Source                              | Licence                            | Attribution                                                                                                                                     |
| ----------------------------------- | ---------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| OpenStreetMap, for placement        | ODbL                               | © OpenStreetMap contributors                                                                                                                    |
| Copernicus GLO-30, the fallback     | Free, credit required              | © DLR e.V. 2010-2014 and © Airbus Defence and Space GmbH 2014-2018 provided under COPERNICUS by the European Union and ESA; all rights reserved |
| Land Tirol DGM, Hochfilzen          | CC BY 4.0                          | Land Tirol, data.tirol.gv.at                                                                                                                    |
| BEV ALS DTM, Austria                | CC BY 4.0                          | BEV, Bundesamt für Eich- und Vermessungswesen                                                                                                   |
| IGN RGE ALTI, France                | Licence Ouverte 2.0                | IGN, RGE ALTI                                                                                                                                   |
| swissALTI3D, Switzerland            | Open government data               | © swisstopo                                                                                                                                     |
| Kartverket DTM 1, Norway            | CC BY 4.0, or NLOD 2.0 on its feed | © Kartverket                                                                                                                                    |
| Lantmäteriet Markhöjdmodell, Sweden | CC BY 4.0                          | Markhöjdmodell, © Lantmäteriet, processed, CC BY 4.0                                                                                            |
| Bavaria DGM1, Ruhpolding            | CC BY 4.0                          | Bayerische Vermessungsverwaltung, www.geodaten.bayern.de                                                                                        |
| Thuringia DGM1, Oberhof             | CC BY 4.0                          | © GDI-Th                                                                                                                                        |
| South Tyrol DTM, Antholz            | CC0                                | none required; Autonome Provinz Bozen as a courtesy                                                                                             |
| GURS DMV 5, Slovenia                | CC BY 4.0                          | GURS, Geodetska uprava Republike Slovenije                                                                                                      |
| ČÚZK DMR 5G, Czechia                | Free                               | © ČÚZK                                                                                                                                          |
| NLS elevation model, Finland        | CC BY 4.0                          | Contains data from the National Land Survey of Finland Elevation model 2 m, with the delivery date                                              |
| Maa-amet DTM, Estonia               | Open data licence                  | Republic of Estonia Land and Spatial Development Board, with the year                                                                           |

The texts for BEV, Kartverket, Thuringia and GURS could not be confirmed on their publishers' pages: check them before the app shows them.

The organisers' maps and charts are their copyright. They are downloaded to `cache/` to trace and check the loops, and never committed or served.

## Each season

Organisers redraw their loops: Hochfilzen's 2.5 km loop went from 257 m of climb over a sprint in 2024-25 and 2025-26 to 242 m in 2026-27. Once an event's races are over, check its venue against the IBU's C82 summaries, which are public:

```sh
.venv/bin/python c82.py 2627 CP02 hochfilzen
```

It reads the sprints', pursuits', individuals' and mass starts' C82s, and sets each loop's HD, MC and climb per lap against `courses.json`. It exits with an error when a verified loop strays by more than 5 m in HD or MC, or by more than 15 % in climb: retrace that loop from the season's maps, then update the venue's `season` and its documents' hashes. Before a season, the organisers' new maps and the live feed's `CourseData`, which carries the same figures per race, give an early warning.
