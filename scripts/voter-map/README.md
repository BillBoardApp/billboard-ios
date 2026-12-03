# Vote-map generator

`generate_voter_map.py` builds the geometry that the vote map draws, in
`Billboard/Billboard/Resources/VoterMap`:

- `VoterMapNational.json`: the outlines of the 50 states and the District of Columbia;
- `Districts/VoterMapDistricts_<ST>.json`: one file per state and DC with its congressional districts
  (436 in all: the 435 House seats of the 119th Congress plus DC's delegate seat);
- `Districts/VoterMapDistricts_<ST>_120.json`: the 120th Congress districts of the nine states that drew new
  maps (AL, CA, FL, LA, NC, OH, TN, TX, UT). See [Redrawn states](#redrawn-states-120th-congress).

The app reads them in `Services/Map/VoterMapGeometryLoader.swift` and draws them in
`Features/Bills/VoterChoroplethView.swift`. A bill's map uses the district lines of the bill's own Congress:
`districtGeometry(stateCode:congress:)` takes a state's `_120` file for a bill of the 120th Congress or later,
and its base file otherwise or when it has no `_120` file. A Congress with maps of its own is listed in
`VoterMapGeometryLoader.redrawnDistrictCongresses`.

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
| `cb_2024_us_cd119_500k.zip` | <https://www2.census.gov/geo/tiger/GENZ2024/shp/cb_2024_us_cd119_500k.zip> | 7,045,981 | the 52 base files; the land and the canvas frame of the nine `_120` files |
| `tl_2026_<SS>_cd120.zip` | `https://www2.census.gov/geo/tiger/TIGER2026/CD/tl_2026_<SS>_cd120.zip` | see below | the district lines of the nine `_120` files |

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

The TIGER/Line files are at full resolution and their districts reach over water (bays, sounds, lakes and the
sea out to the state's limit). Each holds one state; its `.prj` is the same NAD83 longitude/latitude. The
generator finds the district-number field (`CD119FP`, `CD120FP`) by itself and takes the Congress from its name.

### SHA-256

`--check` is expected to pass only with these exact downloads, the ones the committed files were checked against
on 2026-12-03:

```text
2b4238aed7e865df75d0c9cfcd8dffa1b79007b24519ecc4b213e683078b031a  cb_2024_us_cd119_500k.zip
0c6742aa2cd407ad6b78b6931844ef7ce9774635c66042e7a0c148597c1c171b  tl_2026_01_cd120.zip
644e5a3f2468c882749ba51877917cea473f649be195cd3d0349f7b1c696ed1d  tl_2026_06_cd120.zip
d61eed23775e201110cde13d832822ee5e876b1f22fbbe29e1a55678c9882539  tl_2026_12_cd120.zip
33be639ca87fe36785777ebfac96e06d930d3f1bb1cb883c594d820b25af4911  tl_2026_22_cd120.zip
6bb140687cf8e12e595f032f18a2773026c46f9a3b65b78467580cfa2b33d1ad  tl_2026_37_cd120.zip
91f135ea400821327aec466c4704c992ec8459dfae6dce12f2169003a2645a79  tl_2026_39_cd120.zip
dab6788291ea57f5fa4ee2738f3b043726dc144f8f2dcdce7915b58e75d589dc  tl_2026_47_cd120.zip
0d700a7f7845bc4580bf666db81cee7203d34d3dde16ecc195c1c9e525dc2ffd  tl_2026_48_cd120.zip
a3a9aba9faa38f25e8ee641f081c9f7aec9099f6a26897e9bf2f1cc2ebfade10  tl_2026_49_cd120.zip
```

`shasum -a 256 <download folder>/*.zip` prints the values to compare. The Census Bureau re-issues its files from
time to time; when a download's SHA-256 differs from this list, a failing `--check` may mean that the input
changed rather than the generator.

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

# 4. The same, with the nine redrawn states: --redrawn takes the TIGER/Line files (extract each zip as in
#    step 1) and adds Districts/VoterMapDistricts_<ST>_120.json for each. Works with --check too.
python3 -I scripts/voter-map/generate_voter_map.py \
    --source <extract folder>/cb_2024_us_cd119_500k/cb_2024_us_cd119_500k.shp \
    --redrawn <extract folder>/tl_2026_01_cd120/tl_2026_01_cd120.shp ... \
              <extract folder>/tl_2026_49_cd120/tl_2026_49_cd120.shp \
    --check Billboard/Billboard/Resources/VoterMap
```

`--states AL,TX` limits `--check` or `--out` to those district files (base and redrawn) and leaves out the
national file. Writing into `Billboard/Billboard/Resources/VoterMap` itself is best done with `--states`, since
the regenerated national file is not byte-identical (see [--check result](#--check-result)). A run without
`--redrawn` takes a few seconds; the nine redrawn states add about 25 seconds.

`--check` prints one row per file: whether it is byte-identical, and for a file that is not, the feature,
polygon and ring counts (regenerated/committed), the vertex-count difference and the largest distance from a
vertex of either version to the nearest vertex of the other, in canvas units. Below a differing file it lists
each feature that differs: how many of its polygons have no identical counterpart, whether the polygon order
differs, and that feature's largest vertex distance. It exits 0 when every district file is byte-identical and
the national file is identical or within its documented residual (same features, polygons, rings, vertex count
and bounding boxes; every vertex within 0.05 canvas units of a committed vertex), and 1 otherwise. With
`--redrawn`, the `_120` files must be byte-identical too, and pass the validation described under
[Redrawn states](#redrawn-states-120th-congress); a table of that validation follows the file table.

## File format

```json
{"version":1,"canvas":{"width":1000.0,"height":600.0},"features":[
  {"id":"TX-01","label":"TX-01","polygons":[{"rings":[[[x,y],...]]}],"bbox":{"minX":..,"minY":..,"maxX":..,"maxY":..}}
]}
```

- Compact JSON as Python's `json.dumps(..., separators=(",", ":"))` writes it (numbers such as `20.0`), with
  no newline at the end.
- `canvas`: 1000 x 600 for a state, 1200 x 700 for the national map. y grows downwards (north is up).
- `features`: district files, base and `_120`, list the districts by id (`TX-01` ... `TX-38`); the national
  file lists the 50 states by name (Alabama, Alaska, Arizona, ...) and then DC. `label` equals `id`.
- `polygons`: each polygon is an outer ring followed by its holes. Every ring is closed (its last point repeats
  the first) and keeps the direction of the source ring, so outer rings normally run clockwise as drawn (a
  few tiny rings flip when rounded). The app fills rings with the even-odd rule, so direction does not change
  the drawing.
- `bbox`: the smallest and largest x and y of the feature's points.
- Points are rounded to 0.01 with Python's `round(value, 2)`.

### Ids

District ids are `<ST>-<NN>`, from the state's postal code and the two-digit district number (`CD119FP`, or
`CD120FP` in the `_120` files). A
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

## Redrawn states (120th Congress)

Nine states drew new congressional maps for the 120th Congress: AL, CA, FL, LA, NC, OH, TN, TX and UT. For
each, `Districts/VoterMapDistricts_<ST>_120.json` is made from `tl_2026_<SS>_cd120`:

1. **Land.** The state's land is the union of its districts in `cb_2024_us_cd119_500k` (merged as for the
   national map), which follows the shoreline at 1:500,000.
2. **Clip.** Each TIGER/Line district is intersected with that land, in longitude and latitude.
3. **Frame.** The result is projected onto the canvas frame of the state's base file: the box of its 119th
   districts, scaled and centred as under [Projection](#projection). A state's two maps therefore line up,
   and its outline is the same in both.
4. **Simplify and round** as for the base files, with the two additions described under
   [Simplification](#simplification-of-the-redrawn-files).

Every other state, Missouri included, has only its base file.

### Clipping

The clip is an exact polygon intersection by edge classification:

- Longitudes and latitudes become integers (degrees times 2^60). Every coordinate in the Census files
  converts exactly; the generator stops if one does not.
- The edges of the district and of the land are cut wherever they meet: where they cross (the crossing point
  is an exact fraction), where a vertex of one lies on an edge of the other, and at the ends of stretches
  where they overlap. Edges that overlap are cut at the same points, so their pieces match.
- A piece of a district edge is kept where it lies inside the land, a piece of a land edge where it lies
  inside the district, and a piece they share when both have their interior on the same side of it (with the
  interiors on opposite sides, it is dropped). Inside or outside is an exact even-odd point-in-polygon test at
  the middle of a piece, made once per stretch between meeting points, since it cannot change in between.
- The kept pieces are chained into rings. Where several continue from one point, the chain takes the one that
  keeps the region on its right, and a ring that passes a point twice is split there, so no ring touches
  itself. Rings keep the Census orientation: outer rings clockwise and holes counter-clockwise (in longitude
  and latitude, and so also as drawn). Each hole goes with the smallest outer ring around it.

**Why this approach.** Along a state's land borders, the district lines come from TIGER/Line at full
resolution, while the land outline is the 1:500,000 generalisation of nearly the same line. The two cross
each other hundreds of times at near-zero angles, share many vertices, and overlap along straight borders.
Floating-point clippers (Greiner-Hormann, Martinez-Rueda) need an epsilon for exactly these cases, and one
wrong decision can drop or invert a whole stretch of border. A raster mask avoids that, but to stay well
under the 0.7 simplification tolerance it needs cells of about 0.05 canvas units (some 20,000 by 12,000
cells per state), which is slow in pure Python and leaves a staircase to simplify away. Exact arithmetic gets
every case right with no tuning value. The cost is speed: Python integers and fractions take about 25
seconds for the nine states. Input that is itself invalid, such as a ring that runs along itself, stops the
generator with an error instead of producing a guess.

### Slivers

Where a TIGER/Line district line follows a shore that the 1:500,000 outline draws slightly differently, the clip
leaves slivers: bits of the generalised land just across the district line. A piece with edges from both sources
is a sliver, and is dropped, when it is smaller than 1 square canvas unit and smaller than 10% of the land
polygon it lies on. The second condition keeps a small island that a district line really divides: in Corpus
Christi Bay, an island split between TX-27 and TX-34 keeps both parts. A whole piece, such as an island that lies
in one district, is never dropped.

One canvas unit is a thousandth of the canvas width. The app fits a state's districts to the width of the map,
so at its largest (5x) zoom one canvas unit is roughly 2 to 5 points on a phone, depending on the phone and the
state's shape: about 2 for the wide states (NC, TN), 2.3 to 3.6 for the others, and up to 4.8 for Alabama,
which is tall and narrow. The slivers actually dropped are much smaller than the threshold (see
[Validation](#validation)).

### Simplification of the redrawn files

The projection, the rounding (to 0.01, before simplifying) and the Douglas-Peucker simplification (0.7, on the
opened ring, keeping the whole ring when fewer than three points would remain) are those of the base files.
A whole ring keeps the start of its source ring, as in the base files. A ring that the clip cut starts at its
westernmost point, a corner that the simplification keeps; from an arbitrary start, a small ring can collapse
(Angel Island, in CA-02, did). Two additions:

- Repeated consecutive points, which rounding can create, are removed before simplifying.
- Simplifying can make a ring cross or touch itself, or cross another ring of the same district. After
  simplifying, every pair of segments of a district is tested exactly. Where two meet when they should not,
  the source point farthest from each of the two segments is put back, round after round, until none is left.
  Rings may touch at a vertex they share, as long as they do not cross there: AL-04's ring around an enclave
  of AL-05 touches its outer ring at one point. A ring left with no area is dropped.

The base files are kept byte for byte as shipped, without these additions. Simplification left a few crossing
segments in them (2 to 8 pairs per file, in seven of these nine states); the app's even-odd fill draws them
without a visible effect.

### Ids and counts

Ids come from `CD120FP` in the same way as for the base files (`TX-01` ... `TX-38`). None of the nine states
has an at-large seat. Each file has one feature per district in its TIGER/Line file, and the counts match the
apportionment, which is the same for the 119th and 120th Congresses (the 2020 census): AL 7, CA 52, FL 28,
LA 6, NC 14, OH 15, TN 9, TX 38, UT 4.

### Validation

`--out` and `--check` print this table for the redrawn files, and fail when a file has a district count that
differs from its TIGER/Line file, an empty feature, a point off the canvas, a conflict left after
simplification, or a land area more than 3% from the base file's. Run on 2026-12-03:

| State | Districts | Polygons | Points | Area / base | Slivers dropped | Points put back | Bytes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| AL | 7 | 12 | 1,215 | 0.9998 | 0 | 3 | 19,986 |
| CA | 52 | 66 | 3,770 | 1.0003 | 18 | 10 | 66,133 |
| FL | 28 | 150 | 2,313 | 1.0000 | 6 | 19 | 41,569 |
| LA | 6 | 48 | 2,608 | 0.9998 | 0 | 0 | 42,458 |
| NC | 14 | 26 | 2,074 | 0.9999 | 1 | 8 | 34,680 |
| OH | 15 | 31 | 1,630 | 1.0000 | 3 | 10 | 27,605 |
| TN | 9 | 12 | 1,702 | 1.0000 | 0 | 0 | 27,906 |
| TX | 38 | 75 | 3,069 | 0.9995 | 209 | 20 | 53,714 |
| UT | 4 | 4 | 385 | 1.0001 | 0 | 0 | 6,596 |

- **Area / base:** the summed canvas area of the districts (outer rings minus holes) over that of the base
  file. The two cover the same land; the small differences are the simplification and the dropped slivers.
- **Slivers dropped:** Texas's 209 are along the shores of Galveston and Trinity Bays, Corpus Christi Bay and
  Sabine Lake; none is larger than 0.03 square canvas units, and together they cover 0.23. The largest piece
  dropped in any state, 0.47 square units, is part of an Ohio River island in OH-02 that the 1:500,000 outline
  joins to the bank, so that it counts as a cut piece of the mainland.
- Every point is on the canvas, no feature is empty, every ring is closed and has at least three corners, no
  ring crosses or touches itself, and no two rings of a district cross.
- The nine files hold 320,647 bytes (the same states' base files: 327,500).

## --check result

Run on 2026-12-03 with `cb_2024_us_cd119_500k.zip` (7,045,981 bytes) and, with `--redrawn`, the nine
`tl_2026_<SS>_cd120.zip` files, against the committed files:

| File | Byte-identical |
| --- | --- |
| `Districts/VoterMapDistricts_<ST>.json`, all 51 | yes |
| `Districts/VoterMapDistricts_<ST>_120.json`, all 9 | yes |
| `VoterMapNational.json` | no (residual below) |

**60 of 61 files are byte-identical** (51 of 52 without `--redrawn`). The national file has the same 51
features, 1,402 polygons, 1,402 rings, 25,519 vertices and the same bounding boxes. 1,397 of its 1,402 polygons
are identical. The differences:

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
