#!/usr/bin/env python3
"""Generate Billboard's vote-map geometry from Census congressional-district shapefiles.

    python3 -I scripts/voter-map/generate_voter_map.py --source <shapefile> --out <folder>
    python3 -I scripts/voter-map/generate_voter_map.py --source <shapefile> --check <VoterMap folder>

<shapefile> is the path of the .shp file (or the same path without the extension) of
cb_2024_us_cd119_500k. --out writes VoterMapNational.json and Districts/VoterMapDistricts_<ST>.json into the
folder. --check writes them into a temporary folder and compares them with the files in the given folder
(Billboard/Billboard/Resources/VoterMap), file by file. --states AL,TX limits either to those district files
(and leaves out the national file). See README.md for the projection, the simplification and how this
generator was matched to the files the app ships. Python standard library only.
"""

import argparse
import json
import math
import os
import struct
import sys
import tempfile
from collections import Counter, defaultdict

STATE_FIPS = {
    "01": "AL", "02": "AK", "04": "AZ", "05": "AR", "06": "CA", "08": "CO", "09": "CT", "10": "DE", "11": "DC",
    "12": "FL", "13": "GA", "15": "HI", "16": "ID", "17": "IL", "18": "IN", "19": "IA", "20": "KS", "21": "KY",
    "22": "LA", "23": "ME", "24": "MD", "25": "MA", "26": "MI", "27": "MN", "28": "MS", "29": "MO", "30": "MT",
    "31": "NE", "32": "NV", "33": "NH", "34": "NJ", "35": "NM", "36": "NY", "37": "NC", "38": "ND", "39": "OH",
    "40": "OK", "41": "OR", "42": "PA", "44": "RI", "45": "SC", "46": "SD", "47": "TN", "48": "TX", "49": "UT",
    "50": "VT", "51": "VA", "53": "WA", "54": "WV", "55": "WI", "56": "WY",
}

# The national map lists the 50 states by name (Alabama, Alaska, Arizona, ...) and then DC.
NATIONAL_ORDER = [
    "AL", "AK", "AZ", "AR", "CA", "CO", "CT", "DE", "FL", "GA", "HI", "ID", "IL", "IN", "IA", "KS", "KY", "LA",
    "ME", "MD", "MA", "MI", "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ", "NM", "NY", "NC", "ND", "OH", "OK",
    "OR", "PA", "RI", "SC", "SD", "TN", "TX", "UT", "VT", "VA", "WA", "WV", "WI", "WY", "DC",
]

FILE_VERSION = 1
ROUND_DIGITS = 2

# State files: a 1000 x 600 canvas; the state's lon/lat box is scaled evenly to fit 960 x 560 (20 px margin)
# and centred.
STATE_CANVAS = (1000.0, 600.0)
STATE_MARGIN = 20.0
STATE_TOLERANCE = 0.7

# National file: a 1200 x 700 canvas. Each region's lon/lat box is scaled evenly to fit its box (x, y, width,
# height) and centred in it. The boxes were measured from the shipped file: the lower 48 and DC span x 26..1180,
# centred on y 280; Alaska is 264 wide from x 1, centred on y 617.35; Hawaii is 270.4 wide from x 320, centred
# on y 641.8.
NATIONAL_CANVAS = (1200.0, 700.0)
NATIONAL_TOLERANCE = {"CONUS": 1.0, "AK": 0.7, "HI": 0.8}
NATIONAL_BOXES = {
    "CONUS": (26.0, 0.0, 1154.0, 560.0),
    "AK": (1.0, 560.0, 264.0, 114.7),
    "HI": (320.0, 583.6, 270.4, 116.4),
}

MIN_RING_POINTS = 4  # a closed ring needs three corners plus the repeated first point
NATIONAL_RESIDUAL_LIMIT = 0.05  # canvas units; see README.md, "--check result"


# --------------------------------------------------------------------------------------------------------------
# Shapefile reading (ESRI shapefile: .shp geometry, .dbf attributes, .prj coordinate system)


def shapefile_base(path):
    for suffix in (".shp", ".SHP", ".dbf", ".shx", ".prj"):
        if path.endswith(suffix):
            return path[: -len(suffix)]
    return path


def read_dbf(path):
    with open(path, "rb") as handle:
        data = handle.read()
    count, header_len, record_len = struct.unpack("<IHH", data[4:12])
    fields = []
    offset = 32
    while offset < header_len - 1 and data[offset] != 0x0D:
        raw = data[offset:offset + 32]
        name = raw[:11].split(b"\x00", 1)[0].decode("ascii")
        fields.append((name, chr(raw[11]), raw[16]))
        offset += 32
    records = []
    pos = header_len
    for _ in range(count):
        row = data[pos:pos + record_len]
        pos += record_len
        if row[0:1] == b"*":
            records.append(None)
            continue
        values = {}
        cursor = 1
        for name, _kind, length in fields:
            values[name] = row[cursor:cursor + length].decode("utf-8", errors="replace").strip()
            cursor += length
        records.append(values)
    return [name for name, _, _ in fields], records


def read_shp(path):
    """Return the polygon records of a .shp file, each a list of rings (lists of (lon, lat) tuples) in file
    order. Null shapes are returned as empty lists."""
    with open(path, "rb") as handle:
        data = handle.read()
    if struct.unpack(">i", data[0:4])[0] != 9994:
        raise SystemExit(f"not a shapefile: {path}")
    end = min(len(data), struct.unpack(">i", data[24:28])[0] * 2)
    shape_type = struct.unpack("<i", data[32:36])[0]
    if shape_type not in (5, 15, 25):
        raise SystemExit(f"expected a polygon shapefile, found shape type {shape_type}: {path}")
    shapes = []
    pos = 100
    while pos + 8 <= end:
        _number, words = struct.unpack(">ii", data[pos:pos + 8])
        content = data[pos + 8:pos + 8 + words * 2]
        pos += 8 + words * 2
        kind = struct.unpack("<i", content[0:4])[0]
        if kind == 0:
            shapes.append([])
            continue
        if kind not in (5, 15, 25):
            raise SystemExit(f"unexpected shape type {kind} in {path}")
        num_parts, num_points = struct.unpack("<ii", content[36:44])
        starts = list(struct.unpack(f"<{num_parts}i", content[44:44 + 4 * num_parts]))
        base = 44 + 4 * num_parts
        coords = struct.unpack(f"<{2 * num_points}d", content[base:base + 16 * num_points])
        points = [(coords[2 * i], coords[2 * i + 1]) for i in range(num_points)]
        bounds = starts + [num_points]
        shapes.append([points[bounds[i]:bounds[i + 1]] for i in range(num_parts)])
    return shapes


def check_prj(path):
    """The Census files are NAD83 longitude/latitude in degrees; refuse anything else."""
    if not os.path.exists(path):
        raise SystemExit(f"missing coordinate-system file: {path}")
    with open(path, "r", encoding="ascii", errors="replace") as handle:
        text = handle.read()
    if not text.startswith("GEOGCS[") or "North_American_1983" not in text or 'UNIT["Degree"' not in text:
        raise SystemExit(f"expected NAD83 longitude/latitude (GEOGCS ... North_American_1983, degrees): {path}")


def load_districts(source):
    """Read a Census congressional-district shapefile. Returns {state: [(district id, rings), ...]} for the 50
    states and DC, in file order, and the name of the district-number field (CD119FP, CD120FP, ...)."""
    base = shapefile_base(source)
    check_prj(base + ".prj")
    fields, records = read_dbf(base + ".dbf")
    shapes = read_shp(base + ".shp")
    if len(shapes) != len(records):
        raise SystemExit("the .shp and .dbf files hold different numbers of records")
    cd_fields = [name for name in fields if name.startswith("CD") and name.endswith("FP")]
    if "STATEFP" not in fields or len(cd_fields) != 1:
        raise SystemExit(f"expected STATEFP and one CDxxxFP field, found {fields}")
    cd_field = cd_fields[0]
    by_state = defaultdict(list)
    for record, rings in zip(records, shapes):
        if record is None:
            continue
        state = STATE_FIPS.get(record["STATEFP"])
        if state is None:
            continue  # territories' delegates are not on the map
        by_state[state].append((district_id(state, record[cd_field]), rings))
    return dict(by_state), cd_field


def district_id(state, code):
    """'TX', '01' -> 'TX-01'. At-large seats ('00') and DC's delegate seat ('98') are '<ST>-AL'."""
    if code in ("00", "98"):
        return f"{state}-AL"
    if len(code) != 2 or not code.isdigit():
        raise SystemExit(f"unexpected district code {code!r} in {state}")
    return f"{state}-{code}"


# --------------------------------------------------------------------------------------------------------------
# Geometry


def signed_area(ring):
    """Shoelace area; negative for a clockwise ring in lon/lat (y up)."""
    total = 0.0
    for i in range(len(ring) - 1):
        total += ring[i][0] * ring[i + 1][1] - ring[i + 1][0] * ring[i][1]
    return total / 2.0


def point_in_ring(point, ring):
    x, y = point
    inside = False
    j = len(ring) - 1
    for i in range(len(ring)):
        xi, yi = ring[i]
        xj, yj = ring[j]
        if (yi > y) != (yj > y) and x < xi + (y - yi) * (xj - xi) / (yj - yi):
            inside = not inside
        j = i
    return inside


def group_rings(rings):
    """Shapefile rings -> polygons [[outer, hole, ...], ...]. Clockwise rings are outer rings, kept in file
    order; a counter-clockwise ring is a hole of the first outer ring that contains it, or a polygon of its own
    when none does."""
    polygons = []
    holes = []
    for ring in rings:
        if signed_area(ring) <= 0:
            polygons.append([ring])
        else:
            holes.append(ring)
    for hole in holes:
        outer = next((poly for poly in polygons
                      if signed_area(poly[0]) < 0 and point_in_ring(hole[0], poly[0])), None)
        if outer is None:
            polygons.append([hole])
        else:
            outer.append(hole)
    return polygons


def segment_distance(p, a, b):
    ax, ay = a
    bx, by = b
    dx = bx - ax
    dy = by - ay
    if dx == 0 and dy == 0:
        return math.hypot(p[0] - ax, p[1] - ay)
    t = ((p[0] - ax) * dx + (p[1] - ay) * dy) / (dx * dx + dy * dy)
    t = 0.0 if t < 0 else 1.0 if t > 1 else t
    return math.hypot(p[0] - (ax + t * dx), p[1] - (ay + t * dy))


def douglas_peucker(points, tolerance):
    """Douglas-Peucker on an open polyline: keeps both ends and every point farther than the tolerance from the
    simplified line."""
    n = len(points)
    if n < 3:
        return list(points)
    keep = [False] * n
    keep[0] = keep[-1] = True
    stack = [(0, n - 1)]
    while stack:
        first, last = stack.pop()
        worst = -1.0
        worst_index = -1
        for i in range(first + 1, last):
            d = segment_distance(points[i], points[first], points[last])
            if d > worst:
                worst = d
                worst_index = i
        if worst_index >= 0 and worst > tolerance:
            keep[worst_index] = True
            stack.append((first, worst_index))
            stack.append((worst_index, last))
    return [p for p, k in zip(points, keep) if k]


def simplify_ring(ring, tolerance, national):
    """Simplify a closed ring of rounded canvas points.

    The ring is opened (its closing point dropped) and simplified as an open line, which keeps its first and
    last points. If that keeps fewer than three points, the whole open ring is kept instead. The ring is then
    closed again:
    - district files: the first point is always appended, even when the last kept point already rounds to it;
    - national file: the first point is appended only when the last kept point differs from it, and a ring
      that encloses no area is dropped (None).
    """
    open_ring = ring[:-1]
    simplified = douglas_peucker(open_ring, tolerance)
    if len(simplified) < MIN_RING_POINTS - 1:
        simplified = list(open_ring)
    if not national:
        return simplified + [simplified[0]]
    if simplified[-1] != simplified[0]:
        simplified.append(simplified[0])
    if signed_area(simplified) == 0:
        return None
    return simplified


def dissolve_rings(rings):
    """Union of polygons that share exact edges (the districts of one state): edges used in both directions
    cancel, and the remaining directed edges are chained into rings, which keep the districts' orientation."""
    edges = Counter()
    for ring in rings:
        for i in range(len(ring) - 1):
            if ring[i] != ring[i + 1]:
                edges[(ring[i], ring[i + 1])] += 1
    for a, b in list(edges):
        both = min(edges[(a, b)], edges.get((b, a), 0))
        if both:
            edges[(a, b)] -= both
            edges[(b, a)] -= both
    following = defaultdict(list)
    for (a, b), count in edges.items():
        following[a].extend([b] * count)
    out = []
    for start in list(following):
        while following[start]:
            ring = [start]
            current = start
            while True:
                current = following[current].pop()
                ring.append(current)
                if current == start:
                    break
            out.append(ring)
    return out


def rotate_ring(ring, index):
    core = ring[:-1]
    core = core[index:] + core[:index]
    return core + [core[0]]


def outline_polygons(district_rings):
    """The outline of a state from its districts' rings. The dissolved rings each start at the westernmost of
    the districts' own starting points that lie on them (a district ring whose first edge is on the outline), or
    at their westernmost point when there is none, and are listed by their westernmost point, east to west."""
    outline = dissolve_rings(district_rings)
    ring_of_edge = {}
    for k, ring in enumerate(outline):
        for i in range(len(ring) - 1):
            ring_of_edge[(ring[i], ring[i + 1])] = k
    starts = defaultdict(list)
    for ring in district_rings:
        k = ring_of_edge.get((ring[0], ring[1]))
        if k is not None:
            starts[k].append(ring[0])
    rings = []
    for k, ring in enumerate(outline):
        start = min(starts[k]) if starts[k] else min(ring[:-1])
        rings.append(rotate_ring(ring, ring.index(start)))
    rings.sort(key=lambda r: min(r), reverse=True)
    return group_rings(rings)


# --------------------------------------------------------------------------------------------------------------
# Projection: longitude and latitude are drawn as flat x and y (no map projection), scaled evenly.


def bounds_of(rings):
    xs = [p[0] for ring in rings for p in ring]
    ys = [p[1] for ring in rings for p in ring]
    return min(xs), min(ys), max(xs), max(ys)


def state_transform(bounds):
    min_lon, min_lat, max_lon, max_lat = bounds
    width = max_lon - min_lon
    height = max_lat - min_lat
    canvas_w, canvas_h = STATE_CANVAS
    scale = min((canvas_w - 2 * STATE_MARGIN) / width, (canvas_h - 2 * STATE_MARGIN) / height)
    off_x = (canvas_w - width * scale) / 2
    off_y = (canvas_h - height * scale) / 2
    return lambda lon, lat: (round(off_x + (lon - min_lon) * scale, ROUND_DIGITS),
                             round(off_y + (max_lat - lat) * scale, ROUND_DIGITS))


def box_transform(bounds, box):
    min_lon, min_lat, max_lon, max_lat = bounds
    width = max_lon - min_lon
    height = max_lat - min_lat
    box_x, box_y, box_w, box_h = box
    scale = min(box_w / width, box_h / height)
    off_x = box_x + (box_w - width * scale) / 2
    off_y = box_y + (box_h - height * scale) / 2
    return lambda lon, lat: (round(off_x + (lon - min_lon) * scale, ROUND_DIGITS),
                             round(off_y + (max_lat - lat) * scale, ROUND_DIGITS))


def shift_west_of_antimeridian(rings):
    """Alaska's Aleutian islands west of 180 degrees: move positive longitudes 360 degrees west."""
    return [[((lon - 360.0) if lon > 0 else lon, lat) for lon, lat in ring] for ring in rings]


# --------------------------------------------------------------------------------------------------------------
# Files


def make_feature(feature_id, polygons, transform, tolerance, national=False):
    out_polygons = []
    for polygon in polygons:
        out_rings = []
        for index, ring in enumerate(polygon):
            simplified = simplify_ring([transform(lon, lat) for lon, lat in ring], tolerance, national)
            if simplified is None:
                if index == 0:
                    break  # the outer ring vanished: drop the polygon with its holes
                continue
            out_rings.append([[x, y] for x, y in simplified])
        if out_rings:
            out_polygons.append({"rings": out_rings})
    if not out_polygons:
        return None
    xs = [p[0] for poly in out_polygons for ring in poly["rings"] for p in ring]
    ys = [p[1] for poly in out_polygons for ring in poly["rings"] for p in ring]
    return {
        "id": feature_id,
        "label": feature_id,
        "polygons": out_polygons,
        "bbox": {"minX": min(xs), "minY": min(ys), "maxX": max(xs), "maxY": max(ys)},
    }


def build_state_file(districts):
    """districts: [(district id, rings)] of one state, rings in lon/lat as read from the shapefile."""
    transform = state_transform(bounds_of([ring for _, rings in districts for ring in rings]))
    features = []
    for feature_id, rings in sorted(districts, key=lambda item: item[0]):
        feature = make_feature(feature_id, group_rings(rings), transform, STATE_TOLERANCE)
        if feature is not None:
            features.append(feature)
    return {"version": FILE_VERSION, "canvas": canvas_json(STATE_CANVAS), "features": features}


def build_national_file(by_state):
    rings_by_state = {}
    for state in NATIONAL_ORDER:
        rings = [ring for _, district_rings in by_state[state] for ring in district_rings]
        rings_by_state[state] = shift_west_of_antimeridian(rings) if state == "AK" else rings
    conus = [ring for state, rings in rings_by_state.items() if state not in ("AK", "HI") for ring in rings]
    transforms = {"CONUS": box_transform(bounds_of(conus), NATIONAL_BOXES["CONUS"])}
    for state in ("AK", "HI"):
        transforms[state] = box_transform(bounds_of(rings_by_state[state]), NATIONAL_BOXES[state])
    features = []
    for state in NATIONAL_ORDER:
        region = state if state in ("AK", "HI") else "CONUS"
        feature = make_feature(state, outline_polygons(rings_by_state[state]), transforms[region],
                               NATIONAL_TOLERANCE[region], national=True)
        if feature is not None:
            features.append(feature)
    return {"version": FILE_VERSION, "canvas": canvas_json(NATIONAL_CANVAS), "features": features}


def canvas_json(size):
    return {"width": size[0], "height": size[1]}


def encode(document):
    return json.dumps(document, separators=(",", ":")).encode("utf-8")


def generate(source, out_dir, states=None, national=True):
    """Write the district files of `states` (default: every state and DC in the source) and, with national,
    VoterMapNational.json into out_dir. Returns the written paths."""
    by_state, _cd_field = load_districts(source)
    states = sorted(states or by_state)
    needed = set(states) | (set(NATIONAL_ORDER) if national else set())
    missing = sorted(needed - set(by_state))
    if missing:
        raise SystemExit(f"no districts for {missing} in {source}")
    os.makedirs(os.path.join(out_dir, "Districts"), exist_ok=True)
    written = []
    for state in states:
        path = os.path.join(out_dir, "Districts", f"VoterMapDistricts_{state}.json")
        with open(path, "wb") as handle:
            handle.write(encode(build_state_file(by_state[state])))
        written.append(path)
    if national:
        path = os.path.join(out_dir, "VoterMapNational.json")
        with open(path, "wb") as handle:
            handle.write(encode(build_national_file(by_state)))
        written.append(path)
    return written


# --------------------------------------------------------------------------------------------------------------
# --check


def feature_points(feature):
    return [tuple(p) for poly in feature["polygons"] for ring in poly["rings"] for p in ring]


def nearest_distances(points, others):
    """For each point, the distance to the nearest of the other points: a grid of square cells, searched in
    growing square rings around the point's cell until no unsearched cell can hold a nearer point."""
    if len(others) <= 64:
        return [min((math.hypot(p[0] - q[0], p[1] - q[1]) for q in others), default=math.inf) for p in points]
    extent = max(max(q[0] for q in others) - min(q[0] for q in others),
                 max(q[1] for q in others) - min(q[1] for q in others))
    cell = max(1.0, extent / math.sqrt(len(others)))
    grid = defaultdict(list)
    for q in others:
        grid[(math.floor(q[0] / cell), math.floor(q[1] / cell))].append(q)
    min_gx = min(gx for gx, _ in grid)
    max_gx = max(gx for gx, _ in grid)
    min_gy = min(gy for _, gy in grid)
    max_gy = max(gy for _, gy in grid)
    out = []
    for p in points:
        cx, cy = math.floor(p[0] / cell), math.floor(p[1] / cell)
        last = max(abs(cx - min_gx), abs(cx - max_gx), abs(cy - min_gy), abs(cy - max_gy))
        first = max(0, min_gx - cx, cx - max_gx, min_gy - cy, cy - max_gy)  # rings inside this are empty
        best = math.inf
        for radius in range(first, last + 1):
            if radius == 0:
                cells = [(cx, cy)]
            else:
                cells = [(gx, cy - radius) for gx in range(cx - radius, cx + radius + 1)]
                cells += [(gx, cy + radius) for gx in range(cx - radius, cx + radius + 1)]
                cells += [(cx - radius, gy) for gy in range(cy - radius + 1, cy + radius)]
                cells += [(cx + radius, gy) for gy in range(cy - radius + 1, cy + radius)]
            for key in cells:
                for q in grid.get(key, ()):
                    best = min(best, math.hypot(p[0] - q[0], p[1] - q[1]))
            if best <= radius * cell:
                break
        out.append(best)
    return out


def count_parts(document):
    features = document["features"]
    polygons = [poly for f in features for poly in f["polygons"]]
    rings = [ring for poly in polygons for ring in poly["rings"]]
    return {"features": len(features), "polygons": len(polygons), "rings": len(rings),
            "vertices": sum(len(ring) for ring in rings)}


def compare_documents(new_bytes, old_bytes):
    """Compare a regenerated file with the committed one. For each feature that differs: how many of its
    polygons have no identical counterpart, whether the polygons they share are in a different order, and the
    largest distance from a vertex of either version to the nearest vertex of the other."""
    new = json.loads(new_bytes)
    old = json.loads(old_bytes)
    report = {
        "exact": new_bytes == old_bytes,
        "same_header": new["version"] == old["version"] and new["canvas"] == old["canvas"],
        "new": count_parts(new),
        "old": count_parts(old),
        "same_ids": [f["id"] for f in new["features"]] == [f["id"] for f in old["features"]],
        "features": [],
    }
    new_by_id = {f["id"]: f for f in new["features"]}
    for old_feature in old["features"]:
        feature_id = old_feature["id"]
        new_feature = new_by_id.get(feature_id)
        if new_feature == old_feature:
            continue
        if new_feature is None:
            report["features"].append({"id": feature_id, "missing": True, "distance": math.inf})
            continue
        old_list = [json.dumps(p) for p in old_feature["polygons"]]
        new_list = [json.dumps(p) for p in new_feature["polygons"]]
        common = set(old_list) & set(new_list)
        a = feature_points(new_feature)
        b = feature_points(old_feature)
        report["features"].append({
            "id": feature_id,
            "missing": False,
            "polygons_differ": sum((Counter(old_list) - Counter(new_list)).values()),
            "order_differs": [p for p in old_list if p in common] != [p for p in new_list if p in common],
            "bbox_same": new_feature["bbox"] == old_feature["bbox"],
            "distance": max(max(nearest_distances(a, b), default=0.0), max(nearest_distances(b, a), default=0.0)),
        })
    return report


def residual_ok(report):
    """The national file's documented residual (README): same header, features, polygons, rings and vertex
    count; differences limited to a few rings' starting points and polygon order, each vertex within
    NATIONAL_RESIDUAL_LIMIT of a vertex of the committed file."""
    return (report["same_header"] and report["same_ids"] and report["new"] == report["old"]
            and all(not f["missing"] and f["bbox_same"] and f["distance"] <= NATIONAL_RESIDUAL_LIMIT
                    for f in report["features"]))


def run_check(source, committed_dir, states=None):
    """Regenerate into a temporary folder, compare each file with committed_dir, print a table. Passes when
    every district file is byte-identical and the national file is identical or within its documented
    residual."""
    national = states is None
    rows = []
    with tempfile.TemporaryDirectory(prefix="voter-map-check-") as tmp:
        for path in generate(source, tmp, states=states, national=national):
            rel = os.path.relpath(path, tmp)
            old_path = os.path.join(committed_dir, rel)
            with open(path, "rb") as handle:
                new_bytes = handle.read()
            if not os.path.exists(old_path):
                rows.append((rel, None))
                continue
            with open(old_path, "rb") as handle:
                rows.append((rel, compare_documents(new_bytes, handle.read())))
    print(f"{'file':<38} {'exact':<5} {'features':>9} {'polygons':>11} {'rings':>11} {'vertex delta':>14} "
          f"{'max dist':>8}")
    passed = True
    for rel, report in rows:
        if report is None:
            print(f"{rel:<38} {'-':<5} no committed file")
            passed = False
            continue
        if report["exact"]:
            print(f"{rel:<38} yes")
            continue
        n, o = report["new"], report["old"]
        distance = max((f["distance"] for f in report["features"]), default=0.0)
        print(f"{rel:<38} {'no':<5} {n['features']:>4}/{o['features']:<4} {n['polygons']:>5}/{o['polygons']:<5} "
              f"{n['rings']:>5}/{o['rings']:<5} {n['vertices'] - o['vertices']:>+6} of {o['vertices']:<6} "
              f"{distance:>8.3f}")
        for f in report["features"]:
            if f["missing"]:
                print(f"    {f['id']}: missing from the regenerated file")
                continue
            what = [f"{f['polygons_differ']} polygon(s) differ"] if f["polygons_differ"] else []
            what += ["polygon order differs"] if f["order_differs"] else []
            print(f"    {f['id']}: {', '.join(what)}; max vertex distance {f['distance']:.3f}")
        if not (rel == "VoterMapNational.json" and residual_ok(report)):
            passed = False
        else:
            print("    within the national file's documented residual (README.md)")
    exact = sum(1 for _, report in rows if report and report["exact"])
    print(f"exact: {exact} of {len(rows)} files; check {'passed' if passed else 'FAILED'}")
    return passed


def main(argv):
    parser = argparse.ArgumentParser(description="Generate the vote-map JSON files from Census shapefiles.")
    parser.add_argument("--source", required=True, help="cb_2024_us_cd119_500k .shp (or its path without .shp)")
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--out", help="folder to write VoterMapNational.json and Districts/ into")
    action.add_argument("--check", metavar="VOTERMAP_DIR",
                        help="regenerate into a temporary folder and compare with this folder's files")
    parser.add_argument("--states", help="comma-separated state codes: only these district files (no national)")
    args = parser.parse_args(argv)
    states = [s.strip().upper() for s in args.states.split(",")] if args.states else None
    if args.check:
        return 0 if run_check(args.source, args.check, states) else 1
    for path in generate(args.source, args.out, states=states, national=states is None):
        print(path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
