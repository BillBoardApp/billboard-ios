# Vote-map generator

`generate_voter_map.py` builds the geometry that the vote map draws, in
`Billboard/Billboard/Resources/VoterMap`:

- `VoterMapNational.json`: the outlines of the 50 states and the District of Columbia;
- `Districts/VoterMapDistricts_<ST>.json`: one file per state and DC with its congressional districts
  (436 in all: the 435 House seats of the 119th Congress plus DC's delegate seat).

The app reads them in `Services/Map/VoterMapGeometryLoader.swift` and draws them in
`Features/Bills/VoterChoroplethView.swift`.

**History.** The original generator, written in March 2026, was not kept: only its output was committed. This
generator was written in December 2026 to match those files. Its rules were worked out by comparing the
committed files with the Census source, point by point, and `--check` shows how closely it reproduces them (see
[--check result](#--check-result)).

Python 3, standard library only. No third-party packages.

## Sources

All from the U.S. Census Bureau. They are public domain (17 U.S.C. § 105); the Census Bureau does not endorse
Billboard.

| File | URL | Size (bytes) | Used for |
| --- | --- | ---: | --- |
| `cb_2024_us_cd119_500k.zip` | <https://www2.census.gov/geo/tiger/GENZ2024/shp/cb_2024_us_cd119_500k.zip> | 7,045,981 | all 52 files today |
| `tl_2026_<SS>_cd120.zip` | `https://www2.census.gov/geo/tiger/TIGER2026/CD/tl_2026_<SS>_cd120.zip` | see below | the 120th Congress district files (to come) |

`cb_2024_us_cd119_500k` is the 2024 cartographic boundary file (1:500,000) of the 119th Congress districts,
clipped to the shoreline. Its `.prj` is NAD83 longitude/latitude in degrees; the generator refuses any other
coordinate system.

The 2026 TIGER/Line files of the 120th Congress districts, for the nine states that drew new maps
(`<SS>` is the state's FIPS code):

| State | File | Size (bytes) |
| --- | --- | ---: |
| AL | `tl_2026_01_cd120.zip` | 814,772 |
| CA | `tl_2026_06_cd120.zip` | 4,350,751 |
| FL | `tl_2026_12_cd120.zip` | 1,115,717 |
| LA | `tl_2026_22_cd120.zip` | 1,011,056 |
| NC | `tl_2026_37_cd120.zip` | 2,195,040 |
| OH | `tl_2026_39_cd120.zip` | 914,615 |
| TN | `tl_2026_47_cd120.zip` | 1,443,987 |
| TX | `tl_2026_48_cd120.zip` | 4,320,121 |
| UT | `tl_2026_49_cd120.zip` | 437,148 |

The generator's shapefile reader handles them (it finds the `CD119FP` or `CD120FP` field by itself). The
120th Congress files are not generated yet; they will go through the same district-file code path
(`build_state_file`) with the same parameters.

`THIRD_PARTY_NOTICES.md` names `cb_2024_us_state_500k` as the source of the national map's state outlines.
This generator does not use that file: it makes each state's outline by merging the state's districts from
`cb_2024_us_cd119_500k`. Every point of the committed national map is a (projected, rounded) point of that
district file. See [--check result](#--check-result) for what the merge does not reproduce.

## How to run

The downloads are untrusted data. Keep each zip in a download folder of its own, extract each zip into its own
new, empty folder, and run the scripts from a working directory outside those folders, with `python3 -I`.

```sh
# 1. Extract. Only plain .shp .shx .dbf .prj .cpg .xml members are accepted.
python3 -I scripts/voter-map/extract_census_zip.py \
    <download folder>/cb_2024_us_cd119_500k.zip <extract folder>/cb_2024_us_cd119_500k

# 2. Check: regenerate the 52 files into a temporary folder and compare them with the committed ones.
python3 -I scripts/voter-map/generate_voter_map.py \
    --source <extract folder>/cb_2024_us_cd119_500k/cb_2024_us_cd119_500k.shp \
    --check Billboard/Billboard/Resources/VoterMap

# 3. Generate into a folder (VoterMapNational.json and Districts/).
python3 -I scripts/voter-map/generate_voter_map.py \
    --source <extract folder>/cb_2024_us_cd119_500k/cb_2024_us_cd119_500k.shp \
    --out <output folder>
```

`--states AL,TX` limits `--check` or `--out` to those district files and leaves out the national file. A full
run takes a few seconds.

`--check` prints one row per file: whether it is byte-identical, and for a file that is not, the feature,
polygon and ring counts (regenerated/committed), the vertex-count difference and the largest distance from a
vertex of either version to the nearest vertex of the other, in canvas units. Below a differing file it lists
each feature that differs: how many of its polygons have no identical counterpart, whether the polygon order
differs, and that feature's largest vertex distance. It exits 0 when every district file is byte-identical and
the national file is identical or within its documented residual (same features, polygons, rings, vertex count
and bounding boxes; every vertex within 0.05 canvas units of a committed vertex), and 1 otherwise.

## File format

```json
{"version":1,"canvas":{"width":1000.0,"height":600.0},"features":[
  {"id":"TX-01","label":"TX-01","polygons":[{"rings":[[[x,y],...]]}],"bbox":{"minX":..,"minY":..,"maxX":..,"maxY":..}}
]}
```

- Compact JSON as Python's `json.dumps(..., separators=(",", ":"))` writes it (numbers such as `20.0`), with
  no newline at the end.
- `canvas`: 1000 x 600 for a state, 1200 x 700 for the national map. y grows downwards (north is up).
- `features`: district files list the districts by id (`TX-01` ... `TX-38`); the national file lists the 50
  states by name (Alabama, Alaska, Arizona, ...) and then DC. `label` equals `id`.
- `polygons`: each polygon is an outer ring followed by its holes. Every ring is closed (its last point repeats
  the first) and keeps the direction of the source ring, so outer rings normally run clockwise as drawn (a
  few tiny rings flip when rounded). The app fills rings with the even-odd rule, so direction does not change
  the drawing.
- `bbox`: the smallest and largest x and y of the feature's points.
- Points are rounded to 0.01 with Python's `round(value, 2)`.

### Ids

District ids are `<ST>-<NN>`, from the state's postal code and the two-digit district number (`CD119FP`). A
state's single at-large seat (`00`) is `<ST>-AL`, and so is DC's delegate seat (`98`): `AK-AL`, `DE-AL`,
`ND-AL`, `SD-AL`, `VT-AL`, `WY-AL`, `DC-AL`. National ids are the postal codes. These are the ids that
`VoterMapStyling.canonicalDistrictRegionID` produces from the backend's district values. The five territories'
delegates (American Samoa, Guam, the Northern Mariana Islands, Puerto Rico, the U.S. Virgin Islands) are not on
the map.

## Projection

No map projection: longitude and latitude are used as flat x and y, scaled by the same factor in both
directions, with latitude flipped so north is up.

**District files.** The box is the longitude/latitude extent of all the state's districts. It is scaled to fit
960 x 560 (a 20-unit margin on the 1000 x 600 canvas) and centred:

```
scale = min(960 / (maxLon - minLon), 560 / (maxLat - minLat))
x = (1000 - (maxLon - minLon) * scale) / 2 + (lon - minLon) * scale
y = (600 - (maxLat - minLat) * scale) / 2 + (maxLat - lat) * scale
```

Alaska's district file uses the raw longitudes, so its few Aleutian islands west of the 180th meridian (positive
longitudes) stretch the box across the whole globe and the state is drawn as a band about 54 units tall. That is
how the shipped file is, and the generator reproduces it.

**National file.** Three regions, each scaled the same way to fit a box (x, y, width, height) and centred in it.
The boxes were measured from the shipped file:

| Region | Box | Result |
| --- | --- | --- |
| The lower 48 states and DC | 26, 0, 1154, 560 | x 26 to 1180, centred on y 280 |
| Alaska | 1, 560, 264, 114.7 | 264 wide from x 1, centred on y 617.35 |
| Hawaii | 320, 583.6, 270.4, 116.4 | 270.4 wide from x 320, centred on y 641.8 |

For the national map only, Alaska's longitudes east of 0 (the islands west of the 180th meridian) are moved
360 degrees west first, so the Aleutians continue the chain instead of wrapping to the other side. Hawaii
includes the Northwestern Hawaiian Islands.

## Outlines for the national map

Each state's outline is the union of its districts: district edges that appear in both directions (shared by
two districts) cancel, and the remaining edges are chained into rings. Each ring starts at the westernmost of
the districts' own starting points that lie on it (a district ring whose first edge is on the outline), or at
its westernmost point when there is none. A state's polygons are listed by their westernmost point, east to
west.

## Simplification and rounding

Points are projected and rounded to 0.01 first, then simplified with Douglas-Peucker (distance from a point to
the segment between the kept points, in canvas units). Each ring is opened (its closing point dropped) and
simplified as an open line, which always keeps its first and last points, then closed again.

| | Tolerance |
| --- | ---: |
| District files | 0.7 |
| National file: the lower 48 and DC | 1.0 |
| National file: Alaska | 0.7 |
| National file: Hawaii | 0.8 |

- If the simplified line keeps fewer than three points, the ring is kept whole (rounded, not simplified). This
  keeps small islands. Rings are not dropped in the district files.
- District files: the first point is always appended to close the ring, even when the last kept point already
  rounds to it.
- National file: the first point is appended only when the last kept point differs from it, and a ring that
  encloses no area after rounding is dropped (five small Alaskan islands, which simplify to a line).
- In the district files, the source rings become polygons as follows: clockwise rings are outer rings, in file
  order; a counter-clockwise ring is a hole of the first outer ring that contains it, or a polygon of its own
  when none does.

## --check result

Run on 2026-12-03 with `cb_2024_us_cd119_500k.zip` (7,045,981 bytes) against the committed files:

| File | Byte-identical |
| --- | --- |
| `Districts/VoterMapDistricts_<ST>.json`, all 51 | yes |
| `VoterMapNational.json` | no (residual below) |

**51 of 52 files are byte-identical.** The national file has the same 51 features, 1,402 polygons, 1,402 rings,
25,519 vertices and the same bounding boxes. 1,397 of its 1,402 polygons are identical. The differences:

| Feature | Polygons that differ | Polygon order | Largest vertex distance |
| --- | ---: | --- | ---: |
| AK | 1 of 544 | differs: the committed list is the regenerated one rotated by 45 places | 0.030 |
| ME | 3 of 212 | same | 0.022 |
| MI | 1 of 111 | same | 0.000 |

The five polygons are small islands (4 to 10 points) whose ring starts one point earlier or later in the
committed file; that changes which points the simplification keeps by at most 0.030 canvas units, and for the
MI island not at all (the same points, starting elsewhere). In Alaska's committed list, the 45 polygons east of
about 132.5° W (the southern panhandle) come last instead of first. Both are properties of the outline file the
national map was made from. They are probably there because the March 2026 run took the outlines from
`cb_2024_us_state_500k`, as `THIRD_PARTY_NOTICES.md` says, while this generator merges the districts. No rule
derived from `cb_2024_us_cd119_500k` alone reproduces them, so they are left as a documented residual. None of
the differences is visible at the app's drawing scale.
