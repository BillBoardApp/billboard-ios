#!/usr/bin/env python3
"""Generate Billboard's vote-map geometry from Census congressional-district shapefiles.

    python3 -I scripts/voter-map/generate_voter_map.py --source <shapefile> [--redrawn <shapefile> ...] --out <folder>
    python3 -I scripts/voter-map/generate_voter_map.py --source <shapefile> [--redrawn <shapefile> ...] \
        --check <VoterMap folder>

A <shapefile> is the path of a .shp file (or the same path without the extension). --source takes
cb_2024_us_cd119_500k. --out writes VoterMapNational.json and Districts/VoterMapDistricts_<ST>.json into the
folder. --redrawn takes TIGER/Line district files of a later Congress (tl_2026_<SS>_cd120) and adds
Districts/VoterMapDistricts_<ST>_<congress>.json for each state in them: the districts cut to the state's land
and drawn on the frame of the state's base file. --check writes the files into a temporary folder and compares
them with the files in the given folder (Billboard/Billboard/Resources/VoterMap), file by file. --states AL,TX
limits either to those district files (and leaves out the national file). See README.md for the projection,
the simplification, the clipping and how this generator was matched to the files the app ships. Python
standard library only.
"""

import argparse
import json
import math
import os
import struct
import sys
import tempfile
from collections import Counter, defaultdict
from fractions import Fraction
from functools import cmp_to_key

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
    return [p for p, k in zip(points, douglas_peucker_keep(points, tolerance)) if k]


def douglas_peucker_keep(points, tolerance):
    """douglas_peucker() as a list of flags, one per point: True for the points it keeps."""
    n = len(points)
    if n < 3:
        return [True] * n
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
    return keep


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


def state_scale(bounds):
    """Canvas units per degree of a state file."""
    min_lon, min_lat, max_lon, max_lat = bounds
    canvas_w, canvas_h = STATE_CANVAS
    return min((canvas_w - 2 * STATE_MARGIN) / (max_lon - min_lon),
               (canvas_h - 2 * STATE_MARGIN) / (max_lat - min_lat))


def state_transform(bounds):
    min_lon, min_lat, max_lon, max_lat = bounds
    width = max_lon - min_lon
    height = max_lat - min_lat
    canvas_w, canvas_h = STATE_CANVAS
    scale = state_scale(bounds)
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
# Redrawn states: cutting the TIGER/Line districts to land
#
# A TIGER/Line district is at full resolution and reaches over water (bays, sounds, lakes, the sea out to the
# state's limit). Each district is intersected with the state's land: the union of the same state's districts
# in cb_2024_us_cd119_500k, which are cut to the shoreline. The intersection is exact. Longitudes and latitudes
# become integers (degrees times 2**60; every double in the Census files converts exactly), the points where
# edges cross are fractions, and every orientation and point-in-polygon test is done in integer or fraction
# arithmetic. Near-collinear borders, shared vertices and overlapping edges therefore cannot be misjudged, and
# no tolerance is needed. See README.md, "Redrawn states".

EXACT_SCALE = 1 << 60
GRID_CELLS = 256  # land-edge grid: cells across the longer side of the state's box
PIP_BANDS = 4096  # point-in-polygon bands across the longer side of a box
CUT_PIECE_MIN_AREA = 1.0  # canvas units squared: pieces cut by both sources' lines that are smaller ...
CUT_PIECE_MAX_SHARE = 0.1  # ... and under this share of the land polygon they lie on are slivers
REDRAWN_AREA_LIMIT = 0.03  # a redrawn file's land area may differ from the base file's by this fraction

DISTRICT_EDGE, LAND_EDGE, SHARED_EDGE = "district", "land", "shared"


def to_exact(value):
    numerator, denominator = value.as_integer_ratio()
    if EXACT_SCALE % denominator:
        raise SystemExit(f"coordinate {value!r} is finer than the exact grid")
    return numerator * (EXACT_SCALE // denominator)


def from_exact(value):
    return value / EXACT_SCALE if isinstance(value, int) else float(value / EXACT_SCALE)


def plain(value):
    """A fraction that is a whole number -> int, so that equal points compare and hash alike cheaply."""
    return value.numerator if isinstance(value, Fraction) and value.denominator == 1 else value


def exact_rings(rings):
    """lon/lat rings -> closed rings of exact points, without repeated consecutive points."""
    out = []
    for ring in rings:
        points = []
        for lon, lat in ring:
            point = (to_exact(lon), to_exact(lat))
            if not points or points[-1] != point:
                points.append(point)
        if points and points[0] != points[-1]:
            points.append(points[0])
        if len(points) >= MIN_RING_POINTS:
            out.append(points)
    return out


def orient(a, b, c):
    """Positive when c is left of the line a->b, negative when right, zero when on it."""
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def in_box(a, b, p):
    return min(a[0], b[0]) <= p[0] <= max(a[0], b[0]) and min(a[1], b[1]) <= p[1] <= max(a[1], b[1])


def contacts(p1, p2, q1, q2):
    """The points segments p1-p2 and q1-q2 share: their crossing point, or each end of one that lies on the
    other (touching and overlapping segments). The ends must be exact integer points."""
    d1 = orient(q1, q2, p1)
    d2 = orient(q1, q2, p2)
    d3 = orient(p1, p2, q1)
    d4 = orient(p1, p2, q2)
    if ((d1 > 0 > d2) or (d1 < 0 < d2)) and ((d3 > 0 > d4) or (d3 < 0 < d4)):
        t = Fraction(d1, d1 - d2)
        return [(plain(p1[0] + (p2[0] - p1[0]) * t), plain(p1[1] + (p2[1] - p1[1]) * t))]
    found = []
    if d1 == 0 and in_box(q1, q2, p1):
        found.append(p1)
    if d2 == 0 and in_box(q1, q2, p2):
        found.append(p2)
    if d3 == 0 and in_box(p1, p2, q1):
        found.append(q1)
    if d4 == 0 and in_box(p1, p2, q2):
        found.append(q2)
    return found


def split_segment(a, b, points):
    """a->b cut at the given points on it, in order from a: [(a, p1), (p1, p2), ..., (pn, b)]."""
    dx = b[0] - a[0]
    dy = b[1] - a[1]
    inner = sorted({p for p in points if p != a and p != b},
                   key=lambda p: (p[0] - a[0]) * dx + (p[1] - a[1]) * dy)
    chain = [a] + inner + [b]
    return list(zip(chain, chain[1:]))


def half(value):
    if isinstance(value, int):
        return value >> 1 if value % 2 == 0 else Fraction(value, 2)
    return plain(value / 2)


def midpoint(a, b):
    return (half(a[0] + b[0]), half(a[1] + b[1]))


def exact_box(points):
    xs = [p[0] for p in points]
    ys = [p[1] for p in points]
    return min(xs), min(ys), max(xs), max(ys)


def boxes_overlap(a, b):
    return a[0] <= b[2] and b[0] <= a[2] and a[1] <= b[3] and b[1] <= a[3]


class EdgeIndex:
    """The directed edges of closed exact rings, with horizontal bands for point-in-polygon tests and, with
    grid=True, a grid for finding the edges near a segment."""

    def __init__(self, rings, grid=False):
        self.rings = rings
        self.edges = []
        self.ring_edges = []
        self.ring_of_edge = []
        for k, ring in enumerate(rings):
            self.ring_edges.append(list(range(len(self.edges), len(self.edges) + len(ring) - 1)))
            self.edges.extend(zip(ring, ring[1:]))
            self.ring_of_edge.extend([k] * (len(ring) - 1))
        self.ring_boxes = [exact_box(ring) for ring in rings]
        self.box = (min(b[0] for b in self.ring_boxes), min(b[1] for b in self.ring_boxes),
                    max(b[2] for b in self.ring_boxes), max(b[3] for b in self.ring_boxes))
        side = max(self.box[2] - self.box[0], self.box[3] - self.box[1])
        self.band = max(1, side // PIP_BANDS)
        self.bands = defaultdict(list)
        for e, (a, b) in enumerate(self.edges):
            for row in range(min(a[1], b[1]) // self.band, max(a[1], b[1]) // self.band + 1):
                self.bands[row].append(e)
        self.cell = max(1, side // GRID_CELLS)
        self.grid = defaultdict(list)
        if grid:
            c = self.cell
            for e, (a, b) in enumerate(self.edges):
                for gx in range(min(a[0], b[0]) // c, max(a[0], b[0]) // c + 1):
                    for gy in range(min(a[1], b[1]) // c, max(a[1], b[1]) // c + 1):
                        self.grid[(gx, gy)].append(e)

    def near(self, a, b):
        """The edges in the grid cells that the box of segment a-b covers."""
        c = self.cell
        gx0, gx1 = sorted((a[0] // c, b[0] // c))
        gy0, gy1 = sorted((a[1] // c, b[1] // c))
        if gx0 == gx1 and gy0 == gy1:
            return self.grid.get((gx0, gy0), ())
        found = set()
        for gx in range(gx0, gx1 + 1):
            for gy in range(gy0, gy1 + 1):
                found.update(self.grid.get((gx, gy), ()))
        return sorted(found)

    def contains(self, point):
        """Even-odd point in polygon, exact. A point on an edge is an error: the clipping never asks about one."""
        px, py = point
        inside = False
        for e in self.bands.get(py // self.band, ()):
            (x1, y1), (x2, y2) = self.edges[e]
            if (y1 > py) == (y2 > py):
                if y1 == y2 == py and min(x1, x2) <= px <= max(x1, x2):
                    raise SystemExit(f"point-in-polygon test on an edge at {point}")
                continue
            lhs = (px - x1) * (y2 - y1)
            rhs = (py - y1) * (x2 - x1)
            if lhs == rhs:
                raise SystemExit(f"point-in-polygon test on an edge at {point}")
            if (lhs < rhs) == (y2 > y1):
                inside = not inside
        return inside


def next_edge(previous, here, options, edges):
    """At a point where several result edges start, take the one that keeps the region being traced on the
    right: the first edge counter-clockwise from the direction back to the previous point."""
    back = (previous[0] - here[0], previous[1] - here[1])

    def vector(index):
        end = edges[index][1]
        return (end[0] - here[0], end[1] - here[1])

    def group(v):
        cross = back[0] * v[1] - back[1] * v[0]
        if cross > 0:
            return 0
        if cross < 0:
            return 2
        return 1 if back[0] * v[0] + back[1] * v[1] < 0 else 3

    def compare(i, j):
        vi, vj = vector(i), vector(j)
        gi, gj = group(vi), group(vj)
        if gi != gj:
            return -1 if gi < gj else 1
        cross = vi[0] * vj[1] - vi[1] * vj[0]
        return -1 if cross > 0 else 1 if cross < 0 else 0

    return min(options, key=cmp_to_key(compare))


def split_repeats(points, sources):
    """A closed ring that passes through a point more than once -> rings that do not. Loops of fewer than three
    points (spikes) are dropped. sources: one per edge. Returns [(closed ring, set of its edges' sources)]."""
    loops = []
    stack = []
    position = {}
    for point, source in zip(points[:-1], sources):
        if point in position:
            k = position[point]
            loops.append(stack[k:])
            for p, _ in stack[k:]:
                del position[p]
            del stack[k:]
        position[point] = len(stack)
        stack.append((point, source))
    loops.append(stack)
    out = []
    for loop in loops:
        if len(loop) >= 3:
            ring = [p for p, _ in loop]
            out.append((ring + [ring[0]], {s for _, s in loop}))
    return out


def chain_rings(edges):
    """Directed result edges [(start, end, source)] -> closed rings [(points, sources)]."""
    outgoing = defaultdict(list)
    for index, edge in enumerate(edges):
        outgoing[edge[0]].append(index)
    used = [False] * len(edges)
    rings = []
    for first, (start, here, source) in enumerate(edges):
        if used[first]:
            continue
        used[first] = True
        points = [start]
        sources = [source]
        previous = start
        while here != start:
            options = [i for i in outgoing[here] if not used[i]]
            if not options:
                raise SystemExit("clipping left an open chain of edges")
            index = options[0] if len(options) == 1 else next_edge(previous, here, options, edges)
            used[index] = True
            points.append(here)
            sources.append(edges[index][2])
            previous, here = here, edges[index][1]
        points.append(start)
        rings.extend(split_repeats(points, sources))
    return rings


def clip_to_land(district, land):
    """The exact intersection of a district with the land. district: closed exact rings; land: an EdgeIndex
    (grid=True) of the land's rings. Both have outer rings clockwise and holes counter-clockwise (the interior
    on the right of every edge), as in the Census files.

    The edges of both are cut wherever they meet. A district edge is kept where it runs inside the land, a land
    edge where it runs inside the district, and an edge they share where both have the interior on the same
    side. Inside or outside can change only where the edges meet, so it is tested once per stretch between
    meeting points, at the midpoint of the stretch's first piece. Returns [(closed ring, cut, land rings)]: cut
    is True for a ring with edges of both, and land rings are the indexes of the land rings its edges follow."""
    shape = EdgeIndex(district)
    district_cuts = defaultdict(list)
    land_cuts = defaultdict(list)
    land_met = set()
    meeting = set()
    overlaps = []
    for e, (a, b) in enumerate(shape.edges):
        ax0, ax1 = (a[0], b[0]) if a[0] <= b[0] else (b[0], a[0])
        ay0, ay1 = (a[1], b[1]) if a[1] <= b[1] else (b[1], a[1])
        for f in land.near(a, b):
            q1, q2 = land.edges[f]
            if (max(q1[0], q2[0]) < ax0 or min(q1[0], q2[0]) > ax1
                    or max(q1[1], q2[1]) < ay0 or min(q1[1], q2[1]) > ay1):
                continue
            found = contacts(a, b, q1, q2)
            if len(set(found)) >= 2:
                overlaps.append((e, f))  # two shared points: the segments overlap along a stretch
            for p in found:
                meeting.add(p)
                land_met.add(f)
                if p != a and p != b:
                    district_cuts[e].append(p)
                if p != q1 and p != q2:
                    land_cuts[f].append(p)
    # Where a district edge and a land edge overlap, both must be cut at the same points, so that their pieces
    # match. Without this, a point where one side's hole touches its own outer ring (which is allowed) would
    # cut only the other side's edge.
    for e, f in overlaps:
        a, b = shape.edges[e]
        district_cuts[e].extend(p for p in land_cuts.get(f, ()) if p != a and p != b and in_box(a, b, p))
    for e, f in overlaps:
        q1, q2 = land.edges[f]
        land_cuts[f].extend(p for p in district_cuts.get(e, ()) if p != q1 and p != q2 and in_box(q1, q2, p))
    land_pieces = {}
    for f in land_met:
        for piece in split_segment(*land.edges[f], land_cuts.get(f, ())):
            land_pieces[piece] = land.ring_of_edge[f]

    kept = []
    consumed = set()
    for ids in shape.ring_edges:
        inside = None
        for e in ids:
            a, b = shape.edges[e]
            for p, q in (split_segment(a, b, district_cuts[e]) if e in district_cuts else ((a, b),)):
                if (p, q) in land_pieces:  # shared, same direction: a boundary of both
                    kept.append((p, q, (SHARED_EDGE, land_pieces[(p, q)])))
                    consumed.add((p, q))
                    inside = None
                    continue
                if (q, p) in land_pieces:  # shared, opposite directions: the two lie on either side
                    consumed.add((q, p))
                    inside = None
                    continue
                if inside is None or p in meeting:
                    inside = land.contains(midpoint(p, q))
                if inside:
                    kept.append((p, q, (DISTRICT_EDGE, None)))

    box = shape.box
    for k, ids in enumerate(land.ring_edges):
        if not boxes_overlap(land.ring_boxes[k], box):
            continue
        inside = None
        for f in ids:
            a, b = land.edges[f]
            if (max(a[0], b[0]) < box[0] or min(a[0], b[0]) > box[2]
                    or max(a[1], b[1]) < box[1] or min(a[1], b[1]) > box[3]):
                inside = False  # wholly outside the district's box, and its end meets nothing
                continue
            for p, q in (split_segment(a, b, land_cuts[f]) if f in land_cuts else ((a, b),)):
                if (p, q) in consumed:
                    inside = None
                    continue
                if inside is None or p in meeting:
                    inside = shape.contains(midpoint(p, q))
                if inside:
                    kept.append((p, q, (LAND_EDGE, k)))

    out = []
    for ring, sources in chain_rings(kept):
        kinds = {kind for kind, _ in sources}
        out.append((ring, DISTRICT_EDGE in kinds and LAND_EDGE in kinds, {k for _, k in sources if k is not None}))
    return out


def exact_area(ring):
    """Twice the signed area of a closed exact ring (negative when clockwise)."""
    return sum(ring[i][0] * ring[i + 1][1] - ring[i + 1][0] * ring[i][1] for i in range(len(ring) - 1))


def outer_ring_of(rings):
    """For each closed exact ring, the index of the outer (clockwise) ring it belongs to: itself for an outer
    ring, and for a hole the smallest outer ring around it (tested exactly at the midpoint of its first edge)."""
    areas = [exact_area(ring) for ring in rings]
    boxes = [exact_box(ring) for ring in rings]
    outers = [i for i, area in enumerate(areas) if area < 0]
    indexes = {}
    out = []
    for i, ring in enumerate(rings):
        if areas[i] < 0:
            out.append(i)
            continue
        probe = midpoint(ring[0], ring[1])
        around = []
        for o in outers:
            if not boxes_overlap(boxes[o], boxes[i]):
                continue
            if o not in indexes:
                indexes[o] = EdgeIndex([rings[o]])
            if indexes[o].contains(probe):
                around.append((-areas[o], o))
        if not around:
            raise SystemExit("a hole lies outside every outer ring")
        out.append(min(around)[1])
    return out


def group_clipped(pieces, land_area, min_cut_area):
    """Clipped rings [(ring, cut, land rings)] -> polygons [[outer, hole, ...]], largest outer ring first, each
    hole with the smallest outer ring around it, and the number of slivers dropped.

    A cut piece (a ring with edges of both the district and the land) is a sliver, and is dropped, when its area
    is under min_cut_area and under CUT_PIECE_MAX_SHARE of the land polygon it lies on (land_area: land ring
    index -> that polygon's area). Areas are doubled, in exact units. Slivers come from the two sources'
    different lines along the same shore or border; a small island that a district line really splits keeps
    both parts. A whole ring keeps the start of its source ring, as the base files do; a cut piece starts at its
    westernmost point, a corner that simplification keeps (from an arbitrary start, a small ring can collapse
    when simplified)."""
    kept = []
    dropped = 0
    for ring, cut, land_rings in pieces:
        area = abs(exact_area(ring))
        share = area / max(land_area[k] for k in land_rings) if land_rings else 1.0
        if area == 0 or (cut and area < min_cut_area and share < CUT_PIECE_MAX_SHARE):
            dropped += 1
            continue
        kept.append(rotate_ring(ring, ring.index(min(ring[:-1]))) if cut else ring)
    outer_of = outer_ring_of(kept)
    polygons = {i: [ring] for i, ring in enumerate(kept) if outer_of[i] == i}
    for i, ring in enumerate(kept):
        if outer_of[i] != i:
            polygons[outer_of[i]].append(ring)
    order = sorted(polygons, key=lambda i: exact_area(kept[i]))  # most negative (largest) first
    return [polygons[i] for i in order], dropped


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


def hundredths(point):
    """A rounded canvas point -> exact integers in hundredths of a canvas unit."""
    return (round(point[0] * 100), round(point[1] * 100))


def segments_meet(a, b, c, d):
    d1 = orient(c, d, a)
    d2 = orient(c, d, b)
    d3 = orient(a, b, c)
    d4 = orient(a, b, d)
    if ((d1 > 0 > d2) or (d1 < 0 < d2)) and ((d3 > 0 > d4) or (d3 < 0 < d4)):
        return True
    return ((d1 == 0 and in_box(c, d, a)) or (d2 == 0 and in_box(c, d, b))
            or (d3 == 0 and in_box(a, b, c)) or (d4 == 0 and in_box(a, b, d)))


def pseudo_angle(x, y):
    """A number in [0, 4) that grows with the direction of (x, y), counter-clockwise from +x; exact."""
    if y >= 0:
        return Fraction(y, x + y) if x >= 0 else 1 + Fraction(-x, y - x)
    return 2 + Fraction(-y, -x - y) if x < 0 else 3 + Fraction(x, x - y)


def passes_cross(v, first, second):
    """Two rings pass through the same point v, each from a point before it to a point after it. True when
    they cross there or run along each other, False when they only touch."""
    a = sorted(pseudo_angle(p[0] - v[0], p[1] - v[1]) for p in first)
    b = [pseudo_angle(p[0] - v[0], p[1] - v[1]) for p in second]
    if any(angle in a for angle in b):
        return True
    return (a[0] < b[0] < a[1]) != (a[0] < b[1] < a[1])


def ring_conflicts(rings, keeps):
    """Where the simplified rings of one feature meet when they should not. rings: open rings of points in
    hundredths; keeps: their kept flags. A ring's segments join consecutive kept points, and the last kept
    point to the first. Segments conflict when they share any point, except that a ring's neighbouring
    segments share their joint (they conflict only when they fold back over each other), and that two rings
    may touch at a point that is a vertex of both, as long as they do not cross there. Returns the conflicting
    segments as (ring, start index, end index)."""
    segments = []
    passes = defaultdict(list)
    for r, (ring, keep) in enumerate(zip(rings, keeps)):
        kept = [i for i, k in enumerate(keep) if k]
        for t in range(len(kept)):
            segments.append((r, t, len(kept), kept[t], kept[(t + 1) % len(kept)]))
            passes[ring[kept[t]]].append((r, kept[t - 1], kept[t], kept[(t + 1) % len(kept)]))
    cell = 1000  # 10 canvas units
    grid = defaultdict(list)
    for s, (r, _t, _m, i, j) in enumerate(segments):
        a, b = rings[r][i], rings[r][j]
        for gx in range(min(a[0], b[0]) // cell, max(a[0], b[0]) // cell + 1):
            for gy in range(min(a[1], b[1]) // cell, max(a[1], b[1]) // cell + 1):
                grid[(gx, gy)].append(s)
    checked = set()
    bad = set()
    touched = set()
    for members in grid.values():
        for x in range(len(members)):
            for y in range(x + 1, len(members)):
                pair = (members[x], members[y])
                if pair in checked:
                    continue
                checked.add(pair)
                (r1, t1, m1, i1, j1), (r2, t2, _m2, i2, j2) = segments[pair[0]], segments[pair[1]]
                if r1 == r2 and (t2 == (t1 + 1) % m1 or t1 == (t2 + 1) % m1):
                    first, second = ((i1, j1), (i2, j2)) if t2 == (t1 + 1) % m1 else ((i2, j2), (i1, j1))
                    a, b, d = rings[r1][first[0]], rings[r1][first[1]], rings[r1][second[1]]
                    meet = orient(a, b, d) == 0 and (b[0] - a[0]) * (d[0] - b[0]) + (b[1] - a[1]) * (d[1] - b[1]) < 0
                else:
                    a, b, c, d = rings[r1][i1], rings[r1][j1], rings[r2][i2], rings[r2][j2]
                    meet = segments_meet(a, b, c, d)
                    shared = {a, b} & {c, d}
                    if meet and r1 != r2 and len(shared) == 1:
                        v = shared.pop()
                        u = a if b == v else b
                        w = c if d == v else d
                        if orient(v, u, w) != 0 or (u[0] - v[0]) * (w[0] - v[0]) + (u[1] - v[1]) * (w[1] - v[1]) < 0:
                            touched.add(v)  # they meet only at v: decided below, from how the rings pass v
                            continue
                if meet:
                    bad.add((r1, i1, j1))
                    bad.add((r2, i2, j2))
    for v in touched:
        here = passes[v]
        for x in range(len(here)):
            for y in range(x + 1, len(here)):
                (ra, pa, ia, na), (rb, pb, ib, nb) = here[x], here[y]
                if ra == rb or passes_cross(v, (rings[ra][pa], rings[ra][na]), (rings[rb][pb], rings[rb][nb])):
                    bad.update({(ra, pa, ia), (ra, ia, na), (rb, pb, ib), (rb, ib, nb)})
    return sorted(bad)


def simplify_without_conflicts(open_rings, tolerance):
    """Simplify the rings of one feature as make_feature() does, then put source points back where the
    simplified rings meet themselves or each other (ring_conflicts): for each conflicting segment, the point
    between its ends that lies farthest from it, round after round until no conflict is left or none can be
    resolved by adding points. Returns the kept flags, the number of points put back and the conflicts left."""
    keeps = []
    for ring in open_rings:
        keep = douglas_peucker_keep(ring, tolerance)
        if sum(keep) < MIN_RING_POINTS - 1:
            keep = [True] * len(ring)
        keeps.append(keep)
    exact = [[hundredths(p) for p in ring] for ring in open_rings]
    added = 0
    while True:
        conflicts = ring_conflicts(exact, keeps)
        progress = False
        for r, i, j in conflicts:
            if j > i + 1:
                ring = open_rings[r]
                k = max(range(i + 1, j), key=lambda n: segment_distance(ring[n], ring[i], ring[j]))
                keeps[r][k] = True
                added += 1
                progress = True
        if not progress:
            return keeps, added, len(conflicts)


def make_clean_feature(feature_id, polygons, transform, tolerance):
    """make_feature() for a redrawn state's district: the same projection, rounding and simplification, with
    two additions. Repeated points are removed before simplifying, and simplified segments that meet other
    segments get source points back (simplify_without_conflicts). A ring left with no area is dropped, and an
    outer ring takes its holes with it. Returns the feature (None when nothing is left) and counts."""
    projected = []
    for polygon in polygons:
        rings = []
        for ring in polygon:
            points = []
            for lon, lat in ring:
                point = transform(lon, lat)
                if not points or points[-1] != point:
                    points.append(point)
            while len(points) > 1 and points[-1] == points[0]:
                points.pop()
            rings.append(points if len(points) >= MIN_RING_POINTS - 1 else None)
        if rings[0] is not None:
            projected.append([ring for ring in rings if ring is not None])
    open_rings = [ring for polygon in projected for ring in polygon]
    keeps, added, conflicts = simplify_without_conflicts(open_rings, tolerance)
    out_polygons = []
    dropped = 0
    position = 0
    for polygon in projected:
        closed_rings = []
        for ring, keep in zip(polygon, keeps[position:position + len(polygon)]):
            closed = [p for p, k in zip(ring, keep) if k]
            closed_rings.append(closed + [closed[0]])
        position += len(polygon)
        if signed_area(closed_rings[0]) == 0:
            dropped += len(closed_rings)
            continue
        out_rings = []
        for closed in closed_rings:
            if signed_area(closed) == 0:
                dropped += 1
            else:
                out_rings.append([[x, y] for x, y in closed])
        out_polygons.append({"rings": out_rings})
    counts = {"points_put_back": added, "conflicts_left": conflicts, "rings_without_area": dropped}
    if not out_polygons:
        return None, counts
    xs = [p[0] for poly in out_polygons for ring in poly["rings"] for p in ring]
    ys = [p[1] for poly in out_polygons for ring in poly["rings"] for p in ring]
    return {
        "id": feature_id,
        "label": feature_id,
        "polygons": out_polygons,
        "bbox": {"minX": min(xs), "minY": min(ys), "maxX": max(xs), "maxY": max(ys)},
    }, counts


def build_redrawn_state_file(districts, base_districts):
    """districts: [(district id, rings)] of one state from a TIGER/Line file of a later Congress; base_districts:
    the same state's districts from cb_2024_us_cd119_500k. Their union is the land each district is cut to, and
    their box gives the canvas frame, so that the state's maps of both Congresses line up. Returns the document
    and a report for validation."""
    base_rings = [ring for _, rings in base_districts for ring in rings]
    bounds = bounds_of(base_rings)
    transform = state_transform(bounds)
    scale = state_scale(bounds)
    land_rings = exact_rings(dissolve_rings(base_rings))
    land = EdgeIndex(land_rings, grid=True)
    outer_of = outer_ring_of(land_rings)
    polygon_area = Counter()
    for k, ring in enumerate(land_rings):
        polygon_area[outer_of[k]] -= exact_area(ring)  # outer rings are negative, holes positive
    land_area = [polygon_area[outer_of[k]] for k in range(len(land_rings))]
    min_cut_area = 2 * CUT_PIECE_MIN_AREA / (scale * scale) * float(EXACT_SCALE) ** 2
    features = []
    report = Counter()
    for feature_id, rings in sorted(districts, key=lambda item: item[0]):
        polygons, slivers = group_clipped(clip_to_land(exact_rings(rings), land), land_area, min_cut_area)
        report["slivers_dropped"] += slivers
        lonlat = [[[(from_exact(x), from_exact(y)) for x, y in ring] for ring in polygon] for polygon in polygons]
        feature, counts = make_clean_feature(feature_id, lonlat, transform, STATE_TOLERANCE)
        report.update(counts)
        if feature is None:
            raise SystemExit(f"{feature_id} has no land left after clipping")
        features.append(feature)
    document = {"version": FILE_VERSION, "canvas": canvas_json(STATE_CANVAS), "features": features}
    return document, report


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


def congress_of(cd_field):
    """'CD120FP' -> 120."""
    number = cd_field[2:-2]
    if not number.isdigit():
        raise SystemExit(f"cannot tell the Congress from the field name {cd_field}")
    return int(number)


def load_redrawn(paths):
    """TIGER/Line district files of later Congresses -> {(state, congress): [(district id, rings)]}."""
    maps = {}
    for path in paths:
        by_state, cd_field = load_districts(path)
        congress = congress_of(cd_field)
        for state, districts in by_state.items():
            if (state, congress) in maps:
                raise SystemExit(f"{state} appears twice for Congress {congress}")
            maps[(state, congress)] = districts
    return maps


def document_area(document):
    """The canvas area a file covers: outer rings minus holes."""
    total = 0.0
    for feature in document["features"]:
        for polygon in feature["polygons"]:
            rings = [abs(signed_area(ring)) for ring in polygon["rings"]]
            total += rings[0] - sum(rings[1:])
    return total


def validate_redrawn(state, congress, districts, document, data, base_document):
    width, height = STATE_CANVAS
    points = [p for f in document["features"] for poly in f["polygons"] for ring in poly["rings"] for p in ring]
    return {
        "state": state,
        "congress": congress,
        "districts": len({feature_id for feature_id, _ in districts}),
        "features": len(document["features"]),
        "empty": sum(1 for f in document["features"] if not f["polygons"]),
        "polygons": sum(len(f["polygons"]) for f in document["features"]),
        "vertices": len(points),
        "outside": sum(1 for x, y in points if not (0 <= x <= width and 0 <= y <= height)),
        "area": document_area(document),
        "base_area": document_area(base_document),
        "bytes": len(data),
    }


def print_redrawn_table(rows):
    print(f"{'redrawn file':<38} {'districts':>9} {'features':>8} {'empty':>5} {'polygons':>8} {'vertices':>8} "
          f"{'outside':>7} {'area/base':>9} {'slivers':>7} {'put back':>8} {'left':>4} {'bytes':>8}")
    for row in rows:
        name = f"Districts/VoterMapDistricts_{row['state']}_{row['congress']}.json"
        print(f"{name:<38} {row['districts']:>9} {row['features']:>8} {row['empty']:>5} {row['polygons']:>8} "
              f"{row['vertices']:>8} {row['outside']:>7} {row['area'] / row['base_area']:>9.4f} "
              f"{row['slivers_dropped']:>7} {row['points_put_back']:>8} {row['conflicts_left']:>4} "
              f"{row['bytes']:>8}")
    print(f"redrawn files: {len(rows)}, {sum(row['bytes'] for row in rows):,} bytes in all")


def redrawn_problems(rows):
    """What would make a redrawn file unfit to ship."""
    problems = []
    for row in rows:
        label = f"{row['state']}_{row['congress']}"
        if row["features"] != row["districts"]:
            problems.append(f"{label}: {row['features']} features for {row['districts']} districts")
        if row["empty"] or row["outside"] or row["conflicts_left"]:
            problems.append(f"{label}: empty features, points off the canvas or rings that meet")
        if abs(row["area"] / row["base_area"] - 1) > REDRAWN_AREA_LIMIT:
            problems.append(f"{label}: area {row['area'] / row['base_area']:.4f} of the base file")
    return problems


def generate(source, out_dir, states=None, national=True, redrawn=()):
    """Write the district files of `states` (default: every state and DC in the source), with national
    VoterMapNational.json, and for each state in the `redrawn` TIGER/Line files (limited to `states` when given)
    Districts/VoterMapDistricts_<ST>_<congress>.json into out_dir. Returns the written paths and a validation
    row per redrawn file."""
    by_state, _cd_field = load_districts(source)
    redrawn_maps = load_redrawn(redrawn)
    if states:
        redrawn_maps = {key: value for key, value in redrawn_maps.items() if key[0] in states}
    states = sorted(states or by_state)
    needed = set(states) | (set(NATIONAL_ORDER) if national else set()) | {state for state, _ in redrawn_maps}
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
    rows = []
    for (state, congress), districts in sorted(redrawn_maps.items()):
        document, report = build_redrawn_state_file(districts, by_state[state])
        data = encode(document)
        path = os.path.join(out_dir, "Districts", f"VoterMapDistricts_{state}_{congress}.json")
        with open(path, "wb") as handle:
            handle.write(data)
        written.append(path)
        row = validate_redrawn(state, congress, districts, document, data, build_state_file(by_state[state]))
        row.update(report)
        rows.append(row)
    return written, rows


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


def run_check(source, committed_dir, states=None, redrawn=()):
    """Regenerate into a temporary folder, compare each file with committed_dir, print a table. Passes when
    every district file (the redrawn ones too) is byte-identical, the national file is identical or within its
    documented residual, and the redrawn files pass validation."""
    national = states is None
    rows = []
    with tempfile.TemporaryDirectory(prefix="voter-map-check-") as tmp:
        written, redrawn_rows = generate(source, tmp, states=states, national=national, redrawn=redrawn)
        for path in written:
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
    if redrawn_rows:
        print()
        print_redrawn_table(redrawn_rows)
        for problem in redrawn_problems(redrawn_rows):
            print(f"    {problem}")
            passed = False
    exact = sum(1 for _, report in rows if report and report["exact"])
    print(f"exact: {exact} of {len(rows)} files; check {'passed' if passed else 'FAILED'}")
    return passed


def main(argv):
    parser = argparse.ArgumentParser(description="Generate the vote-map JSON files from Census shapefiles.")
    parser.add_argument("--source", required=True, help="cb_2024_us_cd119_500k .shp (or its path without .shp)")
    parser.add_argument("--redrawn", nargs="+", default=[], metavar="SHP",
                        help="TIGER/Line district files of a later Congress (tl_2026_<SS>_cd120 .shp): adds "
                             "Districts/VoterMapDistricts_<ST>_<congress>.json for each state in them")
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--out", help="folder to write VoterMapNational.json and Districts/ into")
    action.add_argument("--check", metavar="VOTERMAP_DIR",
                        help="regenerate into a temporary folder and compare with this folder's files")
    parser.add_argument("--states", help="comma-separated state codes: only these district files (no national)")
    args = parser.parse_args(argv)
    states = [s.strip().upper() for s in args.states.split(",")] if args.states else None
    if args.check:
        return 0 if run_check(args.source, args.check, states, args.redrawn) else 1
    written, rows = generate(args.source, args.out, states=states, national=states is None, redrawn=args.redrawn)
    for path in written:
        print(path)
    if rows:
        print_redrawn_table(rows)
        problems = redrawn_problems(rows)
        for problem in problems:
            print(f"    {problem}")
        if problems:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
