"""Issue #166 A+B: rebuild the Moscowa map CSVs from the board grid.

Deterministic and re-runnable.  Reading an already rebuilt table and rebuilding
it again writes the same bytes, because the rule below *is* the repository's
reference rule (``titles/moscowa/map/index.lua`` ``M.normalize``) applied to a
table that already satisfies it.

A. ``titles/moscowa/map/edges.csv`` -- opposite cell.
   The board is an odd-row **east**-shifted half-column grid, i.e. the
   map/calibration convention (``titles/moscowa/bindings/tts.lua``:
   ``stagger = {parity="odd", offset=0.5}``; the calibration export
   ``02_地图标定/莫斯科瓦地图_六角格标定.json`` spells the same thing
   ``protrudeLR="right"`` with ``origin_rc00_px=[138.1236, 12813.3178]``).
   The 2026-12-24/25 (#166 A+B) round read the same export as an odd-row
   **west**-shifted grid, so that table's every internal ``hex_b/side_b`` was
   half a cell off and its row count was inflated to 25001
   (24007 internal + 994 border).  Under this grid the export resolves to
   24881 rows (24127 internal + 754 border), which is what the map's own
   tables count (``04_地图地形/map_edges.json`` ``meta.count`` /
   ``meta.border_count``, and both ``05_地图编辑器`` patches' ``meta.base``
   ``edge_count`` / ``counts.border``).  Every ``hex_b/side_b`` is recomputed
   here from ``(hex_a, side_a)`` and the grid, and rows that described the same
   pair twice are dropped.

   What is *not* recomputed: the attribute layers.  ``side_a`` is the hex's own
   physical side and does not depend on the row parity, so the attributes stay
   with ``hex_a/side_a``.  ``slope_up_hex``/``front_hex`` stay absolute hex
   references; when a row is rebuilt from the counterpart side they only follow
   the corrected counterpart hex, and a reference that resolves to neither
   endpoint of the corrected edge is left empty rather than guessed.
   A pair that no original row described (border sides the export never wrote)
   is created with no attribute values at all, which is serialised as the
   file's own "not yet marked" marker ``0`` (see the caveat in
   ``titles/moscowa/map/README.md``: 0 means 尚未标记, not 确认为无).
   ``--null-policy empty`` writes true blanks instead; ``tools/build.py``
   cannot pack those (its numeric layers are single digits), so the shipped
   file uses the file's existing convention.

B. ``titles/moscowa/map/hexes.csv`` -- centres.
   ``cx = OX + COL*col`` on the plain rows and
   ``cx = OX + COL*col + 0.5*COL`` on the staggered (odd) rows, with
   ``OX = 16.6236 = 138.1236 - COL`` (the calibration's origin is the centre of
   its 0-based column 0, this repository numbers columns from 1);
   ``cy = OY - ROW*row``.  Same formula as ``tts/coords.lua`` ``M.center``.

Usage (from the repository root):

    python tools/rebuild_moscowa_map.py --check      # report only
    python tools/rebuild_moscowa_map.py              # rebuild in place
    python tools/rebuild_moscowa_map.py --verify-lua # rebuild + Lua checks

``--source DIR`` reads the CSVs from elsewhere, ``--out DIR`` writes elsewhere.
``--verify-lua`` needs a Lua 5.2 interpreter (``--lua`` or ``$LAB_LUA52``) and
proves (a) that this Python rebuild reproduces the repo's ``M.normalize``
byte-for-byte on the original table and (b) that ``M.normalize`` no longer
changes a single field of the rebuilt table.

C. ``--patch FILE`` -- land a map-editor export (``05_地图编辑器/
   moscowa_patch_*.json``) on the rebuilt table.

   The editor exports a *field-level diff* of its own edge table, one entry per
   changed ``(格,侧)`` pair plus the mirror side of an internal edge (说明.md
   §5: 只导差异).  The format has no row deletion at all -- the editor's own
   note is "右键/Shift 删除＝还原库初值", and ``apply_patch.py`` only ever sets
   columns -- so landing a patch edits the fields of existing rows and never
   removes, adds or renumbers a row.  Keys are spelled without leading zeros
   ("24.16|E"); each one is resolved against ``(hex_a, side_a)`` and against
   ``(hex_b, side_b)``, exactly like ``apply_patch.py``.

   Every key must resolve, ``meta.edge_changes`` must equal the number of
   entries, every entry field must be one the editor can emit, a field with no
   column in this repository's ``edges.csv`` (the editor's ``trail``/``notank``/
   ``bridge_kind``) may only be left at its empty value, and a column outside
   the slope/water group must already agree with the table -- a difference
   there means the editor's edge table and this one are not the same edge, so
   the script refuses to write instead of guessing.  Layers this repository has
   no column for are reported, never silently dropped.

   The patch's ``hexes`` half is landed too (2026-12-25): ``hexes.csv`` has a
   ``terrain`` column, so a 格 entry moves that column -- this is how the
   maintainer marks a **水库格** (``terrain="Reservoir/Mill"``, the legend's
   "水库/水坝/磨坊" class, an existing code that the editor merely exposes as a
   brush).  ``meta.hex_changes`` must equal the number of 格 entries; the
   editor's companion fields (``terrains_present``/``movement_terrain``/
   ``terrain_cover``/``terrain_status``/``terrain_basis``) are checked against
   ``terrain`` and reported, not written, because ``hexes.csv`` has no column
   for them; the same goes for the 聚落/全桥/断头/格内水域 fields.
"""
import argparse
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import tempfile
import uuid
from pathlib import Path

SIDES = ("E", "SE", "SW", "W", "NW", "NE")
OPPOSITE = {"E": "W", "W": "E", "SE": "NW", "NW": "SE", "SW": "NE", "NE": "SW"}
STEP = {"E": (1, 0), "SE": (1, 1), "SW": (0, 1), "W": (-1, 0), "NW": (-1, -1), "NE": (0, -1)}
NUMERIC_FIELDS = ("road", "path", "rail", "bridge", "ferry", "river", "stream", "slope")
DIR_FIELDS = ("slope_up_hex", "front_hex")
# Issue #166 F (水库／阻塞水线): two appended columns, named with the map
# editor's own vocabulary (05_地图编辑器 patch / apply_patch.py).  They are
# markable slots, so "not yet marked" is spelled the way the editor spells it:
# water_class "" (WATER_CLASS[0]) and water_kind "0" (WKIND_NAME[0] = "").
WATER_FIELDS = ("water_class", "water_kind")
EDGE_FIELDS = (("hex_a", "side_a", "hex_b", "side_b") + NUMERIC_FIELDS + DIR_FIELDS
               + ("border",) + WATER_FIELDS)
# The 15 columns of the pre-#166-F export, for reading an older --original table.
LEGACY_EDGE_FIELDS = EDGE_FIELDS[:len(EDGE_FIELDS) - len(WATER_FIELDS)]
HEX_FIELDS = ("hex", "col", "row", "cx", "cy", "terrain", "terrain_zh", "sub",
              "settlement", "settlement_name", "on_map")

# Issue #166 expected counts, in the map/calibration convention
# (odd rows shifted east).  They must be hit exactly; the script refuses to
# write a table that disagrees.  The 25001 = 24007 + 994 shape that #166 A+B
# produced belongs to the *reversed* (odd-row-west) convention; the map's own
# tables count 24881 = 24127 + 754 (`04_地图地形/map_edges.json` meta.count /
# meta.border_count; the pre-#166 repository export and both 05_地图编辑器
# patches' meta.base agree).
EXPECT_ROWS = 24881
EXPECT_INTERNAL = 24127
EXPECT_BORDER = 754
EXPECT_DIRECTED_SIDES = 2 * EXPECT_INTERNAL
EXPECT_HEXES = 8168
EXPECT_COL9_INTERROW = 120

# Fallbacks for the grid if titles/moscowa/bindings/tts.lua cannot be read.
FALLBACK_GRID = {"ox": 16.6236, "oy": 12813.3178, "col": 121.5,
                 "row": 105.22208655980927, "parity": "odd", "offset": 0.5}


def hex_of(col, row):
    return "%03d.%03d" % (col, row)


def step_of(side, row, grid):
    """Mirror of index.lua stepOf(): (dcol, drow) for a side at a row.

    STEP is the "staggered rows shifted east" (map convention) table; the
    diagonal column delta flips sign on the rows that are *not* shifted in that
    direction.  With ``offset < 0`` (odd rows shifted west) this is value for
    value the behaviour before the 2026-12-26 flip.
    """
    dcol, drow = STEP[side]
    offset = grid["offset"]
    if offset == 0 or drow == 0:
        return dcol, drow
    sign = -1 if offset < 0 else 1
    odd = (row % 2) == 1
    shifted = (grid["parity"] == "odd" and odd) or (grid["parity"] == "even" and not odd)
    if shifted == (sign > 0):
        if drow < 0:
            dcol += 1
    else:
        if drow > 0:
            dcol -= 1
    return dcol, drow


def neighbour(h, side, grid):
    return hex_of(int(h[:3]) + step_of(side, int(h[4:]), grid)[0],
                  int(h[4:]) + step_of(side, int(h[4:]), grid)[1])


def read_grid(root):
    """Grid constants from the title bindings, asserted against the issue's values."""
    path = root / "titles" / "moscowa" / "bindings" / "tts.lua"
    text = path.read_text(encoding="utf-8")
    grid = {}
    for key, pattern in (("ox", r"ox\s*=\s*(\S+)"), ("oy", r"oy\s*=\s*(\S+)"),
                         ("col", r"col\s*=\s*(\S+)"), ("row", r"row\s*=\s*(\S+)")):
        match = re.search(pattern, text)
        if match and match.group(1).rstrip(","):
            grid[key] = float(match.group(1).rstrip(","))
    stagger = re.search(r'stagger\s*=\s*\{[^}]*parity\s*=\s*"(\w+)"[^}]*offset\s*=\s*([\-\d.]+)', text)
    if stagger:
        grid["parity"] = stagger.group(1)
        grid["offset"] = float(stagger.group(2))
    for key in ("ox", "oy", "col", "row", "parity", "offset"):
        if key not in grid:
            print("!! grid %s missing from %s, using fallback %r" % (key, path, FALLBACK_GRID[key]))
            grid[key] = FALLBACK_GRID[key]
    for key in ("ox", "oy", "col", "row"):
        if abs(grid[key] - FALLBACK_GRID[key]) > 1e-9:
            raise SystemExit("grid %s=%r in %s disagrees with issue constants %r"
                             % (key, grid[key], path, FALLBACK_GRID[key]))
    print("grid from %s: ox=%r oy=%r col=%r row=%r stagger={parity=%s, offset=%s}"
          % (path.name, grid["ox"], grid["oy"], grid["col"], grid["row"],
             grid["parity"], grid["offset"]))
    return grid


def parse_csv(path, fields, allow_legacy=False):
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raise SystemExit("BOM in " + str(path))
    text = raw.decode("utf-8")
    if "\r" in text:
        raise SystemExit("CR in " + str(path))
    if '"' in text:
        raise SystemExit("quoted fields in " + str(path) + ": this file has no quoting")
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    header = lines[0].split(",")
    if tuple(header) != tuple(fields):
        # The one tolerated older shape is the table *before* issue #166 F added
        # the water columns: same columns, same order, just without the two
        # appended markable slots.  They are read as 尚未标记 and written back,
        # which is how the migration happens and stays re-runnable.
        if not (allow_legacy and tuple(header) == tuple(LEGACY_EDGE_FIELDS)):
            raise SystemExit("unexpected header in %s: %r" % (path, header))
        print("%s carries the pre-#166-F header (%d columns); reading the two water columns "
              "as 尚未标记" % (path.name, len(header)))
        rows = []
        for number, line in enumerate(lines[1:], start=2):
            values = line.split(",")
            if len(values) != len(header):
                raise SystemExit("%s:%d has %d fields, expected %d"
                                 % (path, number, len(values), len(header)))
            row = dict(zip(header, values))
            for field in fields[len(header):]:
                row[field] = "0" if field == "water_kind" else ""
            rows.append(row)
        return text, rows, list(fields)
    rows = []
    for number, line in enumerate(lines[1:], start=2):
        values = line.split(",")
        if len(values) != len(fields):
            raise SystemExit("%s:%d has %d fields, expected %d"
                             % (path, number, len(values), len(fields)))
        rows.append(dict(zip(fields, values)))
    return text, rows, header


def parse_csv_legacy(path):
    """Read a table that predates the water columns: its own header decides.

    ``--original`` points at the pre-rebuild export, which carries the 15
    columns of LEGACY_EDGE_FIELDS.  The mirror comparison must serialise with
    that same header, otherwise the two byte strings describe different
    columns and the comparison proves nothing.
    """
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raise SystemExit("BOM in " + str(path))
    text = raw.decode("utf-8")
    if "\r" in text:
        raise SystemExit("CR in " + str(path))
    if '"' in text:
        raise SystemExit("quoted fields in " + str(path) + ": this file has no quoting")
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    header = lines[0].split(",")
    missing = [field for field in LEGACY_EDGE_FIELDS if field not in header]
    if missing:
        raise SystemExit("%s lacks the canonical edge columns %s" % (path, missing))
    rows = []
    for number, line in enumerate(lines[1:], start=2):
        values = line.split(",")
        if len(values) != len(header):
            raise SystemExit("%s:%d has %d fields, expected %d"
                             % (path, number, len(values), len(header)))
        rows.append(dict(zip(header, values)))
    return text, rows, header


def write_csv(path, header, rows):
    out = io.StringIO()
    out.write(",".join(header) + "\n")
    for row in rows:
        values = [row.get(key, "") for key in header]
        for value in values:
            if any(ch in value for ch in ',"\r\n'):
                raise SystemExit("field value needs quoting, refusing to write: %r" % value)
        out.write(",".join(values) + "\n")
    data = out.getvalue().encode("utf-8")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return len(data), out.getvalue().count("\n")


def make_edge(h, s, b, sb, border, row0, other, null_policy):
    """Mirror of index.lua makeEdge(): attributes verbatim, direction fields
    follow the corrected counterpart endpoint, unresolvable ones stay empty."""
    edge = {"hex_a": h, "side_a": s, "hex_b": b, "side_b": sb, "border": border}
    for key in NUMERIC_FIELDS:
        if row0 is None:
            edge[key] = "0" if null_policy == "zero" else ""
        else:
            edge[key] = row0[key]
    for key in DIR_FIELDS:
        value = "" if row0 is None else row0[key]
        if value != "":
            if value == h or value == row0["hex_a"]:
                pass
            elif value == row0["hex_b"]:
                value = other if other else ""
            else:
                value = ""
        edge[key] = value
    # The water-line layer is markable state, carried verbatim and never
    # derived: a row whose source has no water mark keeps the "not yet marked"
    # marker, which is "" for water_class and (with the shipped null policy)
    # "0" for water_kind.
    for key in WATER_FIELDS:
        if row0 is None:
            edge[key] = "0" if (key == "water_kind" and null_policy == "zero") else ""
        else:
            edge[key] = row0.get(key, "")
    return edge


def rebuild_edges(hexes, edges, grid, null_policy):
    """Mirror of index.lua M.normalize()'s edge half, emitting canonical rows."""
    cells = {h["hex"]: h for h in hexes}
    src = {}
    for row in edges:
        src[row["hex_a"] + "|" + row["side_a"]] = row
    origin = {}
    out = []
    for h in sorted(cells):
        cell = cells[h]
        if cell["on_map"] != "1":
            continue
        col, row = int(h[:3]), int(h[4:])
        for side in SIDES:
            dcol, drow = step_of(side, row, grid)
            b = hex_of(col + dcol, row + drow)
            target = cells.get(b)
            if target is None or target["on_map"] != "1":
                row0 = src.get(h + "|" + side)
                origin["border/" + ("own" if row0 else "none")] = origin.get("border/" + ("own" if row0 else "none"), 0) + 1
                out.append(make_edge(h, side, "", "", "1", row0, None, null_policy))
                origin.setdefault("_rows", []).append((h, side, row0))
            elif h < b:
                os_ = OPPOSITE[side]
                own = src.get(h + "|" + side)
                if own is not None:
                    row0, other = own, b
                    tag = "internal/own"
                else:
                    row0 = src.get(b + "|" + os_)
                    other = h
                    tag = "internal/other" if row0 is not None else "internal/none"
                origin[tag] = origin.get(tag, 0) + 1
                out.append(make_edge(h, side, b, os_, "0", row0, other, null_policy))
                origin.setdefault("_rows", []).append((h, side, row0))
    return out, origin


def direction_changes(edges, rebuilt, origin):
    """How many slope_up_hex/front_hex values moved or were emptied."""
    stats = {"unchanged": 0, "follows_corrected_counterpart": 0, "unresolvable_left_empty": 0}
    for (h, side, row0), edge in zip(origin.get("_rows", []), rebuilt):
        for key in DIR_FIELDS:
            before = "" if row0 is None else row0[key]
            after = edge[key]
            if before == after:
                stats["unchanged"] += 1
            elif after == "":
                stats["unresolvable_left_empty"] += 1
            else:
                stats["follows_corrected_counterpart"] += 1
    return stats


def audit_rows(rebuilt, origin):
    """Row-level audit of the rebuild: no-source rows and moved direction fields.

    "No source" means neither the hex_a side nor the counterpart side of that
    adjacency had a record in the input table, so no attribute value exists to
    carry over.  Those rows are registered, never guessed.
    """
    no_source, moved, cleared = [], [], []
    for (h, side, row0), edge in zip(origin.get("_rows", []), rebuilt):
        if row0 is None:
            no_source.append(edge)
        for key in DIR_FIELDS:
            before = "" if row0 is None else row0[key]
            after = edge[key]
            if before == after:
                continue
            entry = {"hex_a": h, "side_a": side, "hex_b": edge["hex_b"], "side_b": edge["side_b"],
                     "field": key, "before": before, "after": after,
                     "source": "" if row0 is None else "%s|%s -> %s|%s"
                     % (row0["hex_a"], row0["side_a"], row0["hex_b"], row0["side_b"])}
            (cleared if after == "" else moved).append(entry)
    return no_source, moved, cleared


# ---------------------------------------------------------------------------
# C. Landing a map-editor patch.  See the module docstring; the short version
# is that the format is a field-level diff with no row deletion, so every entry
# edits the fields of an existing row and nothing here ever removes a row.
# ---------------------------------------------------------------------------
# Every key edgeEntry() can emit, plus the derived owner/side/means annotations.
PATCH_ENTRY_FIELDS = frozenset((
    "water_class", "water_kind", "water_kind_name",
    "road_present", "road_class", "rail_present", "bridge", "bridge_kind",
    "notank", "trail", "stream", "ferry",
    "slope", "slope_kind", "slope_up", "slope_up_owner", "slope_up_hex",
    "slope_up_side", "slope_up_means",
    "fleche_front", "fleche_front_owner", "fleche_front_hex", "fleche_front_side",
))
# apply_patch.py's WATER2W: the editor stores the contract layer as 0/1/2 and
# exports it as a name.  The aliases are accepted on import; the canonical
# export names are only "" / river / lake, so 水库/湖岸 collapse into "lake"
# (w=2, 说明.md §3 "0/1=河/2=湖线或阻塞水线").  阻塞水线 has its own criterion
# code in water_kind (5 = blocked_waterline) and deliberately leaves water_class
# empty: it is *not* a lake line, so writing "lake" for it would make the two
# columns contradict each other (index.lua reports edge_water_conflict).
PATCH_WATER_CLASS = {"": "", "none": "", "river": "river", "stream": "river",
                     "creek": "river", "lake": "lake", "sea": "lake",
                     "canal": "lake", "block": "lake"}
# water_kind（编辑器判据列 wk）的取值，**只增不改**：
#   0 未标 / 1 hexside_river / 2 lake_shore / 3 dry_streambed / 4 ford /
#   5 blocked_waterline 阻塞水线（2026-12-25 追加；独立于湖线——它不写 water_class，
#   water_class 仍只有 ""/river/lake 三个取值，所以阻塞水线不会与 lake 撞成矛盾）。
PATCH_WATER_KIND = {0: "", 1: "hexside_river", 2: "lake_shore", 3: "dry_streambed", 4: "ford",
                    5: "blocked_waterline"}
PATCH_ROAD_CLASS = {"": 0, "primary": 1, "secondary": 2}
# Editor layers this repository's edges.csv has no column for.  A patch entry
# may leave them at their empty value (it then says nothing about them); an
# entry that actually sets one cannot be landed faithfully.
PATCH_UNREPRESENTED = (("notank", False), ("trail", False), ("bridge_kind", ""))
# Columns a patch may move.  Everything else must already agree with the table:
# a difference there means the editor's edge and this row are not the same edge.
PATCH_MOVABLE_COLUMNS = ("slope", "slope_up_hex", "front_hex", "water_class", "water_kind")
UNMARKED = ("", "0")

# ---- 格（hex）侧的补丁落地（2026-12-25 加：水库格 Reservoir/Mill）----------------
# Every field hexPatch() can emit for one 格 row.
PATCH_HEX_ENTRY_FIELDS = frozenset((
    "terrain", "movement_terrain", "terrains_present", "terrain_cover",
    "terrain_status", "terrain_basis",
    "city_level", "city_name", "city_hex", "city_level_status", "city_level_basis",
    "full_bridge", "full_bridge_kind", "road_end", "water_body",
))
# hexes.csv 里有列、补丁可以移动的格字段：只有主地形 `terrain`。
# 「水库格」＝地形码 `Reservoir/Mill`（水库/水坝/磨坊，图例第 7 项，专规 4.7 不可进入；
# 2026-12-25 核规则书原文：禁入是 4.7，4.18 只管跳弹终止，旧引 4.41 不存在），
# 走的就是这一列；它不是新造码，编辑器只是把这个已有码做成了画笔。
PATCH_HEX_MOVABLE_COLUMNS = ("terrain",)
# 补丁带到、但 hexes.csv 里没有列的格字段：编辑器按 terrain 派生的伴随字段
# （movement_terrain / terrains_present / terrain_cover / terrain_status / terrain_basis）
# 与本表不承载的层（聚落 city_*、全桥 full_bridge*、断头 road_end、格内水域 water_body）。
# 落地时只校验它们与 terrain 自洽，不写表，并在报告里逐条说明“未落地”。
PATCH_HEX_NO_COLUMN = ("movement_terrain", "terrains_present", "terrain_cover", "terrain_status",
                       "terrain_basis", "city_level", "city_name", "city_hex",
                       "city_level_status", "city_level_basis", "full_bridge",
                       "full_bridge_kind", "road_end", "water_body")


def patch_hex(text):
    """Editor key spelling (no leading zeros) -> the CSV's 3+3 spelling."""
    match = re.match(r"^(\d{1,3})\.(\d{1,3})$", text or "")
    if not match:
        raise SystemExit("patch key %r is not a hex id" % text)
    return "%03d.%03d" % (int(match.group(1)), int(match.group(2)))


def patch_sort_key(key):
    head, _, side = key.partition("|")
    try:
        return (0, int(head.split(".")[0]), int(head.split(".")[1]), SIDES.index(side))
    except (ValueError, IndexError):
        return (1, 0, 0, 0)


def load_patch(path):
    raw = Path(path).read_bytes()
    if raw.startswith(b"\xef\xbb\xbf"):
        raise SystemExit("BOM in " + str(path))
    return json.loads(raw.decode("utf-8")), hashlib.sha256(raw).hexdigest()


def patch_entry_columns(entry, row):
    """Column -> value asked for by one patch entry, plus unrepresentable asks."""
    want, unmet = {}, []

    def asked(name):
        return name in entry

    if asked("road_present") or asked("road_class"):
        klass = entry.get("road_class") or ""
        if klass not in PATCH_ROAD_CLASS:
            unmet.append("road_class=%r is not in the editor's vocabulary" % klass)
        else:
            want["road"] = str(PATCH_ROAD_CLASS[klass] if entry.get("road_present") else 0)
    for name, column in (("rail_present", "rail"), ("bridge", "bridge"), ("stream", "stream")):
        if asked(name):
            want[column] = "1" if entry[name] else "0"
    if asked("slope"):
        code = int(entry["slope"])
        if code not in (0, 1, 2):
            unmet.append("slope=%r is not 0/1/2" % entry["slope"])
        want["slope"] = str(code)
    if asked("slope_up"):
        code = int(entry["slope_up"])
        if code == 0:
            want["slope_up_hex"] = ""
        elif code in (1, 2):
            named = entry.get("slope_up_hex") or ""
            if named:
                want["slope_up_hex"] = patch_hex(named)
            else:
                want["slope_up_hex"] = (row["hex_a"] if entry.get("slope_up_owner") == "A"
                                        else row["hex_b"])
        else:
            unmet.append("slope_up=%r is not 0/1/2" % entry["slope_up"])
    if asked("fleche_front"):
        code = int(entry["fleche_front"])
        if code == 0:
            want["front_hex"] = ""
        elif code in (1, 2):
            named = entry.get("fleche_front_hex") or ""
            if named:
                want["front_hex"] = patch_hex(named)
            else:
                want["front_hex"] = (row["hex_a"] if entry.get("fleche_front_owner") == "A"
                                     else row["hex_b"])
        else:
            unmet.append("fleche_front=%r is not 0/1/2" % entry["fleche_front"])
    if asked("water_class"):
        klass = entry["water_class"]
        if klass not in PATCH_WATER_CLASS:
            unmet.append("water_class=%r is not in the editor's vocabulary" % klass)
        else:
            want["water_class"] = PATCH_WATER_CLASS[klass]
    if asked("water_kind"):
        kind = int(entry["water_kind"])
        if kind not in PATCH_WATER_KIND:
            unmet.append("water_kind=%r is not in %s"
                         % (entry["water_kind"], sorted(PATCH_WATER_KIND)))
        want["water_kind"] = str(kind)
        if asked("water_kind_name") and kind in PATCH_WATER_KIND \
                and entry["water_kind_name"] != PATCH_WATER_KIND[kind]:
            unmet.append("water_kind_name=%r is not the name of water_kind=%r (%r)"
                         % (entry["water_kind_name"], kind, PATCH_WATER_KIND[kind]))
    for name, untouched in PATCH_UNREPRESENTED:
        if asked(name) and entry[name] != untouched:
            unmet.append("%s=%r: edges.csv has no column for the editor's %s layer"
                         % (name, entry[name], name))
    return want, unmet


def apply_editor_patch(edges, hexes, patch_path):
    """Land one editor patch on ``edges``/``hexes`` in place; return a report.

    Refuses (SystemExit) anything it cannot land faithfully, so a half-applied
    patch is never written.
    """
    data, digest = load_patch(patch_path)
    path = Path(patch_path).resolve()
    meta = data.get("meta") or {}
    entries = data.get("edges") or {}
    hex_edits = data.get("hexes") or {}
    problems = []
    if meta.get("edge_changes") != len(entries):
        problems.append("meta.edge_changes=%r but the file holds %d edge entries"
                        % (meta.get("edge_changes"), len(entries)))
    if meta.get("hex_changes") != len(hex_edits):
        problems.append("meta.hex_changes=%r but the file holds %d hex entries"
                        % (meta.get("hex_changes"), len(hex_edits)))
    if meta.get("ferries_included"):
        problems.append("the patch carries ferry edits; ferries live in map/ferries.csv")
    if data.get("ferries"):
        problems.append("the patch carries %d ferry entries" % len(data["ferries"]))
    own, mirror = {}, {}
    for row in edges:
        own[(row["hex_a"], row["side_a"])] = row
        if row["hex_b"]:
            mirror[(row["hex_b"], row["side_b"])] = row
    report = {"name": path.name, "sha256": digest, "built_at": meta.get("built_at"),
              "declared_edge_changes": meta.get("edge_changes"),
              "declared_hex_changes": meta.get("hex_changes"),
              "counts": meta.get("counts"), "entries": len(entries), "hex_entries": len(hex_edits),
              "rows": [], "changed_rows": 0, "changed_columns": {}, "grid_mismatch": [],
              "hex_rows": [], "hex_changed_rows": 0, "hex_changed_columns": {},
              "hex_not_landed": []}
    for key in sorted(entries, key=patch_sort_key):
        head, _, side = key.partition("|")
        entry = entries[key]
        unknown = sorted(set(entry) - PATCH_ENTRY_FIELDS)
        if unknown:
            problems.append("entry %s carries fields the editor cannot emit: %s" % (key, unknown))
            continue
        if side not in SIDES:
            problems.append("entry %s has an unknown side" % key)
            continue
        hexid = patch_hex(head)
        row, how = own.get((hexid, side)), "hex_a|side_a"
        if row is None:
            row, how = mirror.get((hexid, side)), "hex_b|side_b"
        if row is None:
            problems.append("entry %s matches no row of the table" % key)
            continue
        want, unmet = patch_entry_columns(entry, row)
        problems.extend("entry %s asks for %s" % (key, line) for line in unmet)
        # 编辑器的边表每条内部边两侧各一行，导出时两侧都写；只出现一侧说明
        # 编辑器的库里这条边只有一侧（贴图边），可与本表的 border 列互证。
        if row["hex_b"]:
            other = (row["hex_b"], row["side_b"]) if how == "hex_a|side_a" else (row["hex_a"], row["side_a"])
            closure = "%d.%d|%s" % (int(other[0][:3]), int(other[0][4:]), other[1])
            editor_internal = closure in entries
        else:
            closure, editor_internal = "", False
        mismatch = (row["border"] == "0") != editor_internal
        conflicts, changed = [], []
        for column in sorted(want):
            before, after = row.get(column, ""), want[column]
            if before == after:
                continue
            if column not in PATCH_MOVABLE_COLUMNS or (before not in UNMARKED and after not in UNMARKED):
                conflicts.append("%s: table=%r patch=%r" % (column, before, after))
                continue
            row[column] = after
            changed.append("%s %s->%s" % (column, before or "''", after or "''"))
            report["changed_columns"][column] = report["changed_columns"].get(column, 0) + 1
        problems.extend("entry %s conflicts with the table: %s" % (key, line) for line in conflicts)
        if changed:
            report["changed_rows"] += 1
        entry_report = {"key": key, "hex_a": row["hex_a"], "side_a": row["side_a"], "how": how,
                        "border": row["border"], "editor_internal": editor_internal,
                        "closure": closure, "grid_mismatch": mismatch, "changed": changed,
                        "target": {k: v for k, v in want.items() if k in PATCH_MOVABLE_COLUMNS}}
        report["rows"].append(entry_report)
        if mismatch:
            report["grid_mismatch"].append(entry_report)

    # ---- 格（hex）侧：只有主地形 terrain 有列可落（水库格 Reservoir/Mill 走这一列）----
    hex_by_id = {row["hex"]: row for row in hexes}
    for key in sorted(hex_edits):
        entry = hex_edits[key]
        unknown = sorted(set(entry) - PATCH_HEX_ENTRY_FIELDS)
        if unknown:
            problems.append("hex entry %s carries fields the editor cannot emit: %s" % (key, unknown))
            continue
        hexid = patch_hex(key)
        row = hex_by_id.get(hexid)
        if row is None:
            problems.append("hex entry %s matches no row of the table" % key)
            continue
        if "terrain" not in entry:
            problems.append("hex entry %s carries no terrain value (nothing to land)" % key)
            continue
        after = entry["terrain"]
        if not isinstance(after, str) or not after:
            problems.append("hex entry %s asks for terrain=%r" % (key, after))
            continue
        # 编辑器自己的自洽口径：terrains_present 必须含 terrain；movement_terrain 与 terrain 同值。
        present = entry.get("terrains_present")
        if present is not None and (not isinstance(present, list) or after not in present):
            problems.append("hex entry %s: terrain=%r is not in terrains_present=%r; the editor's "
                            "own hexPatch() never emits that" % (key, after, present))
            continue
        moved = entry.get("movement_terrain")
        if moved is not None and moved != after:
            problems.append("hex entry %s: movement_terrain=%r != terrain=%r; the editor's own "
                            "hexPatch() never emits that" % (key, moved, after))
            continue
        before = row.get("terrain", "")
        changed = []
        if before != after:
            row["terrain"] = after
            changed.append("terrain %s->%s" % (before or "''", after or "''"))
            report["hex_changed_columns"]["terrain"] = \
                report["hex_changed_columns"].get("terrain", 0) + 1
            report["hex_changed_rows"] += 1
        not_landed = sorted(k for k in entry if k in PATCH_HEX_NO_COLUMN)
        report["hex_not_landed"].extend("%s asks %s" % (key, k) for k in not_landed)
        report["hex_rows"].append({"key": key, "hex": hexid, "before": before, "target": after,
                                   "changed": changed, "not_landed": not_landed})
    if problems:
        for line in problems:
            print("!! patch %s: %s" % (path.name, line))
        raise SystemExit("editor patch does not map onto this table; refusing to write")
    return report


def layer_counts(edges):
    """The markable layers whose state an editor patch can move."""

    def marked(row, key):
        return row.get(key, "") not in UNMARKED

    return {
        "slope_marked": sum(1 for r in edges if marked(r, "slope")),
        "slope_gentle": sum(1 for r in edges if r.get("slope") == "1"),
        "slope_severe": sum(1 for r in edges if r.get("slope") == "2"),
        "slope_up_hex_set": sum(1 for r in edges if r.get("slope_up_hex")),
        "front_hex_set": sum(1 for r in edges if r.get("front_hex")),
        "water_class_set": sum(1 for r in edges if marked(r, "water_class")),
        "water_kind_set": sum(1 for r in edges if marked(r, "water_kind")),
        "water_kind_blocked": sum(1 for r in edges if r.get("water_kind") == "5"),
    }


def grid_stats(hexes, edges, grid):
    """Counts that describe one edge table, whatever state it is in."""
    cells = {h["hex"]: h for h in hexes}
    on_map = {h for h, c in cells.items() if c["on_map"] == "1"}
    truth_internal = {}
    truth_border = set()
    for h in sorted(on_map):
        for side in SIDES:
            b = neighbour(h, side, grid)
            if b in on_map:
                truth_internal[(h, side)] = b
            else:
                truth_border.add((h, side))
    truth_pairs = {frozenset((h, b)) for ((h, _side), b) in truth_internal.items()}

    claims = {}
    canonical = {}
    internal_rows = 0
    border_rows = 0
    wrong_hex_b = 0
    for row in edges:
        key = (row["hex_a"], row["side_a"])
        claims.setdefault(key, []).append(row)
        if row["hex_b"]:
            internal_rows += 1
            claims.setdefault((row["hex_b"], row["side_b"]), []).append(row)
            if row["hex_b"] != truth_internal.get(key):
                wrong_hex_b += 1
        else:
            border_rows += 1
        pair = frozenset((row["hex_a"], neighbour(row["hex_a"], row["side_a"], grid)))
        canonical.setdefault(pair, []).append(row)

    # The 009 column's same-column inter-row edges: the spot check issue #166
    # used (the export it was filed against had that whole column missing).
    col9_pairs = {p for p in truth_pairs if all(hexid[:3] == "009" for hexid in p)}
    duplicate_pairs = sum(1 for rows in canonical.values() if len(rows) > 1)
    duplicate_extra_rows = sum(len(rows) - 1 for rows in canonical.values() if len(rows) > 1)
    claimed_twice = sum(1 for rows in claims.values() if len(rows) > 1)
    sides_without_object = sum(1 for side in list(truth_internal) + sorted(truth_border)
                               if side not in claims)
    missing_pairs = truth_pairs - set(canonical)
    own_records = sum(1 for side in truth_internal if side in claims and len(claims[side]) == 1
                      and claims[side][0]["hex_a"] == side[0])
    stats = {
        "rows_total": len(edges),
        "rows_internal": internal_rows,
        "rows_border": border_rows,
        "pairs_truth": len(truth_pairs),
        "directed_internal_sides": len(truth_internal),
        "border_sides": len(truth_border),
        "pairs_covered_by_hex_a_side_a": len(truth_pairs & set(canonical)),
        "missing_truth_pairs": len(missing_pairs),
        "duplicate_pairs": duplicate_pairs,
        "duplicate_extra_rows": duplicate_extra_rows,
        "sides_claimed_twice_duplicate_side": claimed_twice,
        "sides_without_edge_object": sides_without_object,
        "hex_b_disagrees_with_grid": wrong_hex_b,
        "directed_internal_sides_with_own_record": own_records,
        "col9_interrow_truth_pairs": len(col9_pairs),
        "col9_interrow_rows": len(col9_pairs & set(canonical)),
    }
    return stats, truth_pairs, missing_pairs


def number_text(value):
    """The CSV's own spelling: a 3-decimal value with trailing zeros dropped
    (``repr(round(v, 3))`` reproduced every existing cx/cy field byte for byte)."""
    return repr(round(value, 3))


def rebuild_hexes(hexes, grid):
    rows = []
    changed_cx = 0
    changed_cy = 0
    shifted_cells = 0
    plain_cells = 0
    shifted_delta = set()
    changed_delta = set()
    cy_value_mismatch = 0
    short_cy = 0
    for row in hexes:
        col, row_no = int(row["col"]), int(row["row"])
        odd = (row_no % 2) == 1
        shifted = (grid["parity"] == "odd" and odd) or (grid["parity"] == "even" and not odd)
        x = grid["ox"] + grid["col"] * col
        if shifted and grid["offset"] != 0:
            x = x + grid["offset"] * grid["col"]
            shifted_cells += 1
            if row["cx"] != number_text(x):
                shifted_delta.add(round(float(row["cx"]) - float(number_text(x)), 6))
        else:
            plain_cells += 1
        y = grid["oy"] - grid["row"] * row_no
        if abs(float(row["cy"]) - round(y, 3)) > 1e-9:
            cy_value_mismatch += 1
        cx, cy = number_text(x), number_text(y)
        if cx != row["cx"]:
            changed_cx += 1
            changed_delta.add(round(float(row["cx"]) - float(cx), 6))
        if cy != row["cy"]:
            changed_cy += 1
        if len(cy.split(".")[-1]) < 3:
            short_cy += 1
        out = dict(row)
        out["cx"] = cx
        out["cy"] = cy
        rows.append(out)
    return rows, {"changed_cx": changed_cx, "changed_cy": changed_cy,
                  "shifted_row_cells": shifted_cells,
                  "plain_row_cells": plain_cells,
                  "shifted_row_cx_delta": sorted(shifted_delta),
                  "changed_row_cx_delta": sorted(changed_delta),
                  "cy_short_decimals": short_cy,
                  "cy_value_mismatch": cy_value_mismatch}


def report_counts(label, stats):
    keys = ("rows_total", "rows_internal", "rows_border", "pairs_truth",
            "directed_internal_sides", "border_sides", "pairs_covered_by_hex_a_side_a",
            "missing_truth_pairs", "directed_internal_sides_with_own_record",
            "hex_b_disagrees_with_grid", "duplicate_pairs", "duplicate_extra_rows",
            "col9_interrow_truth_pairs", "col9_interrow_rows",
            "sides_claimed_twice_duplicate_side", "sides_without_edge_object")
    print("== %s ==" % label)
    for key in keys:
        print("   %-38s %d" % (key, stats[key]))


COUNT_LABELS = (
    ("rows_total", "总行数"),
    ("rows_internal", "内部共享边（hex_b 非空）"),
    ("rows_border", "边界边（hex_b 空，border=1）"),
    ("pairs_truth", "格网真实邻接对（无序）"),
    ("directed_internal_sides", "内部邻接（hex,side）定向侧数"),
    ("border_sides", "出界格侧数"),
    ("pairs_covered_by_hex_a_side_a", "CSV 覆盖到的真实邻接对"),
    ("missing_truth_pairs", "CSV 漏掉的邻接对"),
    ("directed_internal_sides_with_own_record", "有 hex_a|side_a 自有记录的内部定向侧"),
    ("hex_b_disagrees_with_grid", "hex_b 与格网不符的行"),
    ("duplicate_pairs", "同一对格被记两次的邻接对"),
    ("duplicate_extra_rows", "重复多出来的行"),
    ("col9_interrow_truth_pairs", "009 列行间边（真实）"),
    ("col9_interrow_rows", "009 列行间边（有记录）"),
    ("sides_claimed_twice_duplicate_side", "被多行认领的 (格,侧)"),
    ("sides_without_edge_object", "没有任何边对象的格侧"),
)


def registration_markdown(before, after, hex_stats, no_source, dir_moved, dir_cleared,
                          missing_before, extra_lines, edges=None, patches=(), grid=None):
    edges = edges or []
    grid = grid or FALLBACK_GRID
    out = []
    add = out.append
    add("# 未标格边与重建登记（Issue #166 A/B）")
    add("")
    add("本文件由 `tools/rebuild_moscowa_map.py --registration <本文件>` 生成，重导出后可复跑。")
    add("它只登记**结构性的重建结果与没有图源依据的格边**；C–G 的人工标注层（道路、坡、")
    add("工事正面、水库/阻塞水线）仍未标完，`0` 只表示“尚未标记”，不表示“确认为无”。")
    add("")
    add("格网口径（地图／标定）：奇数行（`row` 1,3,…,119）格心在偶数行格心**以东**半格，"
        "即 `cx = OX + COL × col + (奇数行 ? 0.5 × COL : 0)`，`cy = OY − ROW × row`；")
    add("`OX = %s`（= 标定件 `origin_rc00_px[0]` 138.1236 − COL，标定件的原点是它 0 基列号的"
        "「列 0」格心，本仓库格号列从 1 起）、`OY = %s`、`COL = %s`、`ROW = %s`。"
        % (grid["ox"], grid["oy"], grid["col"], grid["row"]))
    add("这与 `titles/moscowa/bindings/tts.lua` 的 `grid` 和 `tts/coords.lua` 的 `M.center` 同一式，"
        "也与图板标定件 `_grid_fit`（`protrudeLR=\"right\"`）一致。")
    add("")
    add("## 一、边表重建前后计数")
    add("")
    add("| 计数 | 重建前 | 重建后 |")
    add("|---|---:|---:|")
    for key, label in COUNT_LABELS:
        add("| %s | %d | %d |" % (label, before[key], after[key]))
    add("")
    missing_cols = sorted({sorted(p)[0][:3] for p in missing_before})
    if missing_before:
        add("重建前漏掉的邻接对共 %d 对，分布在 %s 列：%s"
            % (len(missing_before), "、".join(missing_cols),
               "、".join("{%s,%s}" % tuple(sorted(p)) for p in missing_before)))
    else:
        add("重建前一条真实邻接对都不缺（每条都有 `hex_a|side_a` 记录）。")
    add("")
    add("## 二、格心坐标（B）")
    add("")
    add("- 错位行（奇数行）格心 %d 个：按上式各比非错位行（偶数行）偏 `offset × COL = %s` px。"
        % (hex_stats["shifted_row_cells"], grid["offset"] * grid["col"]))
    add("- 非错位行（偶数行）格心 %d 个：上式里不加错位量。" % hex_stats.get("plain_row_cells", 0))
    add("- 从旧口径（奇数行左偏半格，`offset = -0.5`）翻到本口径，格心的净效果：非错位行"
        "（偶数行）%d 个格心各 `−COL = %s` px（旧表把偶数行的格号按错位行一侧记了一整列），"
        "错位行（奇数行）%d 个不动。"
        % (hex_stats.get("plain_row_cells", 0), -grid["col"], hex_stats["shifted_row_cells"]))
    add("- 本次运行实际改动 `cx` 的格 %d 个，“旧值 − 新值”恒为 %s px（即各 `−COL`）；"
        "`cx` 已是上式的不动点时就是 0 个、`[]`。"
        % (hex_stats["changed_cx"], hex_stats["changed_row_cx_delta"]))
    add("- `cy` 改动 %d 个：旧值逐格等于 `OY − ROW × row`（其中 %d 行的第 3 位小数是 0，"
        "写作两位小数，值不变）；与 `OY − ROW × row` 的真正不符 %d 格。"
        % (hex_stats["changed_cy"], hex_stats.get("cy_short_decimals", 0),
           hex_stats["cy_value_mismatch"]))
    add("")
    add("## 三、没有图源依据的格边（%d 条）" % len(no_source))
    add("")
    add("这些格边在重建前的 `edges.csv` 里**没有任何记录**（`hex_a|side_a` 与对面格两侧都没有），"
        "因此没有属性值可沿用，**没有按邻居推断、没有按对称猜**。")
    add("8 个数值层（road/path/rail/bridge/ferry/river/stream/slope）按本库既有口径写 `0`，")
    add("含义是**尚未标记**；`slope_up_hex`/`front_hex` 留空。`crossing()` 对这些格边照旧报待核。")
    add("")
    add("| 格 A | 侧 A | 格 B | 侧 B | border | 来源 |")
    add("|---|---|---|---|---:|---|")
    for edge in no_source:
        add("| %s | %s | %s | %s | %s | 无记录 |" %
            (edge["hex_a"], edge["side_a"], edge["hex_b"] or "（出界）", edge["side_b"] or "（出界）",
             edge["border"]))
    add("")
    add("## 四、方向字段随对面格修正而变化的位置")
    add("")
    add("`slope_up_hex`/`front_hex` 是绝对格号引用，规则是**保持指向同一条修正后格边的同一端**：")
    add("原行若指向自己的 `hex_a` 就保持不变，指向原 `hex_b`（修正前的对面格）就跟着改成")
    add("修正后的对面格；修正后落不到任一端的一律留空。没有按坡度或地形重新推断方向。")
    add("")
    add("- 数值随修正后的对面格改变：%d 处" % len(dir_moved))
    patch_cleared = {}
    for report in patches:
        for row in report.get("rows", []):
            for column, value in (row.get("target") or {}).items():
                if column in DIR_FIELDS and value == "":
                    patch_cleared.setdefault((row["hex_a"], row["side_a"]), []).append(
                        "%s 的 `%s` 按键清空" % (report["name"],
                                              "slope_up=0" if column == "slope_up_hex"
                                              else "fleche_front=0"))
    cleared_by_patch = sum(1 for e in dir_cleared
                           if (e["hex_a"], e["side_a"]) in patch_cleared)
    add("- 修正后落不到两端、留空：%d 处（其中 %d 处是编辑器补丁按键清空，见 §4.1「来源」列；"
        "其余是重建后对不上修正格边的任何一端）。补丁要求清空的方向引用另见 §4.3。"
        % (len(dir_cleared), cleared_by_patch))
    add("")
    if dir_cleared:
        add("### 4.1 留空的方向引用（需人工重标）")
        add("")
        add("| 格 A | 侧 A | 格 B | 侧 B | 字段 | 原值 | 来源行 |")
        add("|---|---|---|---|---|---|---|")
        for entry in dir_cleared:
            notes = patch_cleared.get((entry["hex_a"], entry["side_a"]))
            source = entry["source"] + ("；" + "、".join(notes) if notes else "")
            add("| %s | %s | %s | %s | %s | %s | %s |" %
                (entry["hex_a"], entry["side_a"], entry["hex_b"] or "（出界）",
                 entry["side_b"] or "（出界）", entry["field"], entry["before"], source))
        add("")
    if dir_moved:
        add("### 4.2 跟随修正后对面格的引用")
        add("")
        add("| 格 A | 侧 A | 格 B | 侧 B | 字段 | 原值 | 修正后 | 来源行 |")
        add("|---|---|---|---|---|---|---|---|")
        for entry in dir_moved:
            add("| %s | %s | %s | %s | %s | %s | %s | %s |" %
                (entry["hex_a"], entry["side_a"], entry["hex_b"], entry["side_b"],
                 entry["field"], entry["before"], entry["after"], entry["source"]))
        add("")
    bare_slope = [e for e in edges if e["slope"] not in ("", "0") and not e.get("slope_up_hex")]
    add("### 4.4 判了坡但没判方向的位置（`slope`≠0 而 `slope_up_hex` 为空）")
    add("")
    add("%d 处。坡种已有判据、上下坡方向仍空着，**未经地形或邻居推断补方向**，"
        "要补得由编辑器逐条判（专规 4.9–4.9.2 的上下坡修正依赖这一列）。" % len(bare_slope))
    add("")
    if bare_slope:
        add("| 格 A | 侧 A | 格 B | 侧 B | slope | border |")
        add("|---|---|---|---|---:|---:|")
        for e in bare_slope:
            add("| %s | %s | %s | %s | %s | %s |" %
                (e["hex_a"], e["side_a"], e["hex_b"] or "（出界）", e["side_b"] or "（出界）",
                 e["slope"], e.get("border") or "0"))
        add("")
    add("判了方向的位置共 %d 处（`slope_up_hex` 非空），工事正面 %d 处（`front_hex` 非空）；"
        "两类引用一律落在本行两个端点之间，落不到端点的会被脚本留空并登记在 §4.1。"
        % (sum(1 for e in edges if e.get("slope_up_hex")), sum(1 for e in edges if e.get("front_hex"))))
    add("")
    patch_clears = {}
    for report in patches:
        for entry in report.get("rows", []):
            for column, value in (entry.get("target") or {}).items():
                if column in DIR_FIELDS and value == "":
                    patch_clears[(entry["hex_a"], entry["side_a"], column)] = report["name"]
    if patch_clears:
        current = {(e["hex_a"], e["side_a"]): e for e in edges}
        add("### 4.3 补丁按键清空的方向引用（`slope_up=0` / `fleche_front=0`）")
        add("")
        add("编辑器补丁用 `slope_up=0`（或 `fleche_front=0`）表示“这条边没有上坡方向／没有工事正面”"
            "并清空该引用。**这不是重建的判定**，所以另立一表，免得跟 §4.1 的“修正后落不到两端”混在一起："
            "本表一样逐条列出补丁的判定，“本表当前值”为空即已按补丁落地（本次运行落的或更早的运行落的）。")
        add("")
        add("| 格 A | 侧 A | 格 B | 侧 B | 字段 | 本表当前值 | 补丁 |")
        add("|---|---|---|---|---|---|---|")
        for key in sorted(patch_clears):
            h, s, column = key
            e = current.get((h, s)) or {}
            add("| %s | %s | %s | %s | %s | %s | `%s` |" %
                (h, s, e.get("hex_b") or "（出界）", e.get("side_b") or "（出界）", column,
                 e.get(column) or "（空）", patch_clears[key]))
        add("")
    add("## 五、复跑")
    add("")
    add("```sh")
    add("python tools/rebuild_moscowa_map.py --check        # 只报计数，不写文件")
    add("python tools/rebuild_moscowa_map.py --verify-lua   # 重建并跑 index.lua / coords.lua 自查")
    add("python tools/rebuild_moscowa_map.py \\")
    add("    --patch <05_地图编辑器/moscowa_patch_*.json> --registration titles/moscowa/map/未标格边登记.md")
    add("```")
    add("")
    add("第三、四节登记的是**本次运行看到的差异**：对一张已经重建好的表再跑，A+B 当年那些")
    add("逐条记录就是空的（表已是 `M.normalize` 的不动点）。要复现 A+B 当时的逐条登记，把")
    add("`--source` 指向重建前的 map 目录、`--out` 指向临时目录再跑一次即可，本文件不追改。")
    add("")
    for line in extra_lines:
        add(line)
    add("")
    if edges:
        add(water_registration(edges))
    for report in patches:
        add(patch_registration(report))
    return "\n".join(out)


def water_registration(edges):
    """The 水库／阻塞水线 layer: what is markable, what is marked, what is not."""
    out = []
    add = out.append
    counts = layer_counts(edges)
    add("## 六、水线层（水库／阻塞水线）待人工标注")
    add("")
    add("两个新列沿用地图编辑器的列名与取值口径（`05_地图编辑器` 的补丁与")
    add("`apply_patch.py`）：`water_class`（编辑器契约列 `w`，导出名 `\"\"`/`river`/`lake`）与")
    add("`water_kind`（编辑器判据列 `wk`，0/1/2/3/4/5）。两者的“尚未标记”就是编辑器自己的")
    add("零值：`water_class` 空、`water_kind` `0`（`WATER_CLASS[0]=\"\"`、`WKIND_NAME[0]=\"\"`）；")
    add("**0 不是“确认没有”**，本作没有任何批量置零或批量标“已核”。")
    add("")
    add("编辑器的水类词表**只增不改**（2026-12-25 追加第 5 个码，既有 0..4 的含义一律不动）：")
    add("")
    add("| `water_kind` | 名字 | 含义 |")
    add("|---:|---|---|")
    add("| 0 | （空） | **未标**，不是“确认没有” |")
    add("| 1 | `hexside_river` | 格边河流（图例 18） |")
    add("| 2 | `lake_shore` | 湖岸／水库水线（`water_class=lake`） |")
    add("| 3 | `dry_streambed` | 干河床（图例 17，伴随 `stream=1`） |")
    add("| 4 | `ford` | 渡口（连线另见 `ferries.csv`） |")
    add("| 5 | `blocked_waterline` | **阻塞水线**（2026-12-25 新增；**独立于湖线**：只写这一列，"
        "`water_class` 留空，不写 `lake`） |")
    add("")
    add("所以“阻塞水线”不必挤进 `water_kind=2`（湖岸／水库）：编辑器「水」页有一支专门的")
    add("「阻塞水线」画笔（`wk=5`），落库就是 `water_kind=5`；`index.lua` 对已标的 `wk=5` 给")
    add("`blocked_waterline=true`。与之相对，格地形码 `Reservoir/Mill`（水库／水坝／磨坊）是")
    add("**格**地形（`hexes.csv` 的 `terrain` 列），与本层是两件事。")
    add("")
    add("| 层 | 已标 | 未标 |")
    add("|---|---:|---:|")
    add("| `water_class`（湖岸／河） | %d | %d |"
        % (counts["water_class_set"], len(edges) - counts["water_class_set"]))
    add("| `water_kind`（格边河流/湖岸/干河床/渡口/**阻塞水线**） | %d | %d |"
        % (counts["water_kind_set"], len(edges) - counts["water_kind_set"]))
    add("| 其中 `water_kind=5` 阻塞水线 | %d | — |" % counts["water_kind_blocked"])
    add("")
    marked_any = sum(1 for r in edges
                     if r.get("water_class", "") not in UNMARKED
                     or r.get("water_kind", "") not in UNMARKED)
    add("全表 %d 行里已有水线标注的 %d 行、尚未标记的 %d 行。下表把**已经存在的图源依据**分组"
        "列出，供维护者照单勾选；`river` / `stream` 是重建前就有的判据，两个新列与它们"
        "**互不推导**（没有按邻居推断、没有按对称猜）。表里两列照抄本表**当前**的取值：已经"
        "落地的标注原样显示（`water_kind=5` 就是阻塞水线），仍是“尚未标记”的（`water_class` "
        "空、`water_kind` `0`）留空等人工判定（要填就填上表里的名字／数码）。"
        % (len(edges), marked_any, len(edges) - marked_any))
    add("")
    groups = (
        ("6.1 已判为格边河流且已判为溪（`river=1`、`stream=1`）",
         lambda r: r["river"] not in ("0", "") and r["stream"] not in ("0", "")),
        ("6.2 只判为格边河流（`river=1`、`stream=0`）",
         lambda r: r["river"] not in ("0", "") and r["stream"] in ("0", "")),
        ("6.3 只判为溪／干河床（`stream=1`、`river=0`）",
         lambda r: r["river"] in ("0", "") and r["stream"] not in ("0", "")),
    )
    grouped = 0
    for title, keep in groups:
        rows = [r for r in edges if keep(r)]
        grouped += len(rows)
        add("### %s：%d 行" % (title, len(rows)))
        add("")
        if not rows:
            add("（无）")
            add("")
            continue
        add("| 格 A | 侧 A | 格 B | 侧 B | border | river | stream | bridge | water_class | water_kind |")
        add("|---|---|---|---|---:|---:|---:|---:|---|---|")
        for row in rows:
            add("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |"
                % (row["hex_a"], row["side_a"], row["hex_b"] or "（出界）",
                   row["side_b"] or "（出界）", row["border"], row["river"], row["stream"],
                   row["bridge"], row.get("water_class", ""),
                   "" if row.get("water_kind", "") in ("", "0") else row["water_kind"]))
        add("")
    add("其余 %d 行没有任何水线判据（`river=0`、`stream=0`），不在本表逐条列出；"
        % (len(edges) - grouped))
    add("它们同样处于“尚未标记”，判定入口就是 `edges.csv` 的这两个空列。")
    add("")
    return "\n".join(out)


def patch_registration(report):
    out = []
    add = out.append
    add("## 七、编辑器补丁落地记录（%s）" % report["name"])
    add("")
    add("- sha256：`%s`" % report["sha256"])
    add("- 补丁自述：`built_at=%s`，`meta.edge_changes=%s`，文件内条目 %d 条。"
        % (report["built_at"], report["declared_edge_changes"], report["entries"]))
    add("- 落点：本次运行改动 %d 行；按列 `%s`。下表“补丁要求”一列是该补丁要求的最终值，"
        "与是否复跑无关。" % (report["changed_rows"],
                             "、".join("`%s` %d 处" % kv for kv in sorted(report["changed_columns"].items()))
                             or "无（本次为幂等复跑）"))
    add("- 补丁里的 `meta.counts`（编辑器自己边表的计数）：`%s`" % report["counts"])
    add("- 可动列只有 `%s`。其余层（`road`/`rail`/`bridge`/`stream` 等）的补丁取值已与本表"
        "逐条核对一致，故不列；“不可动”的列只要与补丁不同，脚本一律拒绝写入。"
        % "、".join("`%s`" % c for c in PATCH_MOVABLE_COLUMNS))
    if report.get("hex_entries"):
        add("- 格（hex）侧:补丁带 %d 条格条目（`meta.hex_changes=%s`），本次改动 %d 行；可动列只有 `%s`"
            "（水库格 `Reservoir/Mill` 走这一列）。"
            % (report["hex_entries"], report.get("declared_hex_changes"),
               report["hex_changed_rows"],
               "、".join("`%s`" % c for c in PATCH_HEX_MOVABLE_COLUMNS)))
        add("- 格条目里本表没有列的字段（编辑器按 `terrain` 派生的伴随字段与聚落／全桥／格内水域等层）"
            "**不写表**，只在补丁里随行携带；落地时会核对 `terrain ∈ terrains_present`、"
            "`movement_terrain == terrain`，对不上一律拒绝写入。")
    add("")
    if report.get("hex_rows"):
        add("| 格补丁键 | 落到本表 | terrain（本表） | terrain（补丁） | 本次改动 | 未落地的字段 |")
        add("|---|---|---|---|---|---|")
        for entry in report["hex_rows"]:
            add("| %s | %s | %s | %s | %s | %s |"
                % (entry["key"], entry["hex"], entry["before"] or "（空）", entry["target"],
                   "；".join(entry["changed"]) or "无",
                   "、".join("`%s`" % k for k in entry["not_landed"]) or "—"))
        add("")
    add("| 补丁键 | 落到本表 | 解析 | border | 编辑器侧是否成对 | 补丁要求 | 本次改动 |")
    add("|---|---|---|---:|---|---|---|")
    for entry in report["rows"]:
        add("| %s | %s\\|%s | %s | %s | %s | %s | %s |"
            % (entry["key"].replace("|", "\\|"), entry["hex_a"], entry["side_a"], entry["how"],
               entry["border"], entry["editor_internal"],
               "、".join("`%s`=%s" % (k, v if v != "" else "（空）")
                        for k, v in sorted(entry.get("target", {}).items())),
               "；".join(entry["changed"]) or "无"))
    add("")
    if report["grid_mismatch"]:
        add("### 7.1 键与两端状态不一致（%d 条）" % len(report["grid_mismatch"]))
        add("")
        add("编辑器的边表里，一条内部边两侧各一行，导出时两侧都写；只出现一侧说明编辑器")
        add("认为这条格边出界。下面这些键在本表里是内部边（`border=0`）而补丁只给了单侧键：")
        add("两份表对“这条格边的对面格是谁”的判断不同，**本脚本照键落地、不替它改判**。")
        add("")
        for entry in report["grid_mismatch"]:
            add("- `%s` → 本表 `%s|%s`（`border=%s`，成对键 `%s` 不在补丁里）"
                % (entry["key"], entry["hex_a"], entry["side_a"], entry["border"],
                   entry["closure"] or "（本表此处出界）"))
        add("")
    return "\n".join(out)


LUA_CHECK = r'''
-- Issue #166 A+B checks, run against the repository's own implementations:
--   A  titles/moscowa/map/index.lua M.normalize must not change the rebuilt table;
--   B  the exported cx/cy must equal tts/coords.lua M.center.
--   arg[1]=repo root  arg[2]=mode  arg[3]=edges.csv  arg[4]=hexes.csv  arg[5]=dump path
local root = arg[1]
local mode = arg[2]
local edgesPath = arg[3] or (root .. "/titles/moscowa/map/edges.csv")
local hexesPath = arg[4] or (root .. "/titles/moscowa/map/hexes.csv")
local outPath = arg[5]
local M = dofile(root .. "/titles/moscowa/map/index.lua")
local grid = { stagger = { parity = "odd", offset = 0.5 } }
local SIDES = {"E","SE","SW","W","NW","NE"}

local function readText(path)
    local f = assert(io.open(path, "rb"), "cannot open " .. path)
    local t = f:read("*a")
    f:close()
    return t
end

local function split(text, sep)
    -- exact split: keeps the empty fields these CSVs are full of
    local out, start = {}, 1
    while true do
        local pos = text:find(sep, start, true)
        if not pos then out[#out+1] = text:sub(start); break end
        out[#out+1] = text:sub(start, pos - 1)
        start = pos + 1
    end
    return out
end

local function parse(path)
    local text = readText(path)
    local lines = {}
    for line in text:gmatch("([^\n]*)\n") do lines[#lines+1] = line end
    if text ~= "" and text:sub(-1) ~= "\n" then lines[#lines+1] = text:match("([^\n]*)$") end
    if #lines > 0 and #lines > 1 and lines[#lines] == "" then table.remove(lines) end
    local header = split(lines[1], ",")
    local rows = {}
    for i = 2, #lines do
        local values = split(lines[i], ",")
        assert(#values == #header, "field count at line " .. i .. ": " .. #values)
        local row = {}
        for k = 1, #header do row[header[k]] = values[k] end
        rows[#rows+1] = row
    end
    return text, header, rows
end

local function serialize(header, rows)
    local out = {table.concat(header, ",")}
    for i = 1, #rows do
        local values = {}
        for k = 1, #header do values[k] = rows[i][header[k]] or "" end
        out[#out+1] = table.concat(values, ",")
    end
    return table.concat(out, "\n") .. "\n"
end

local EDGE_FIELDS = {"hex_a","side_a","hex_b","side_b","road","path","rail","bridge",
    "ferry","river","stream","slope","slope_up_hex","front_hex","border",
    "water_class","water_kind"}

local _, edgeHeader, edgeRows = parse(edgesPath)
local _, hexHeader, hexRows = parse(hexesPath)
local _, normRows = M.normalize(hexRows, edgeRows, grid)

if mode == "dump" or mode == "normalize-original" then
    local f = assert(io.open(outPath, "wb"))
    f:write(serialize(edgeHeader, normRows))
    f:close()
    print("LUA normalized " .. #normRows .. " rows from " .. edgesPath)
    return
end

-- mode == "identity": M.normalize must not change a single field, byte for byte.
local text = serialize(edgeHeader, edgeRows)
local mismatch = 0
local firstMismatch = nil
if #normRows ~= #edgeRows then
    mismatch = math.abs(#normRows - #edgeRows)
    firstMismatch = "row count " .. #edgeRows .. " -> " .. #normRows
end
for i = 1, math.min(#normRows, #edgeRows) do
    for _, k in ipairs(EDGE_FIELDS) do
        local a = edgeRows[i][k] or ""
        local b = normRows[i][k] or ""
        if a ~= b then
            mismatch = mismatch + 1
            if firstMismatch == nil then
                firstMismatch = string.format("row %d field %s: %q -> %q", i, k, a, b)
            end
        end
    end
end
local identityText = serialize(edgeHeader, normRows)
print(string.format("LUA identity rows=%d field_mismatches=%d byte_equal=%s",
    #normRows, mismatch, tostring(identityText == text)))
if firstMismatch then print("LUA first mismatch: " .. firstMismatch) end

-- Full-board assertions in the spirit of tests/titles/moscowa/map_index.lua:
-- every hex side carries an edge object, neighbours pair up both ways, and the
-- only sides without a neighbour are the 754 table-edge sides.
local map = M.new(hexRows, normRows)
local holes, asymmetric, dangling, borderSides, pairs = 0, 0, 0, 0, 0
for _, h in ipairs(map.hexes()) do
    for _, s in ipairs(SIDES) do
        local e = map.edge(h, s)
        if not e then
            holes = holes + 1
        else
            local n = map.neighbour(h, s)
            if not n then
                if e.border == 1 then borderSides = borderSides + 1 else dangling = dangling + 1 end
            else
                local back = false
                for _, s2 in ipairs(SIDES) do
                    if map.neighbour(n, s2) == h then back = true end
                end
                if not back then asymmetric = asymmetric + 1 end
                if h < n then pairs = pairs + 1 end
            end
        end
    end
end
print(string.format("LUA board hexCount=%d edgeCount=%d holes=%d asymmetric=%d dangling_one_sided=%d pairs=%d border_sides=%d",
    map.hexCount, map.edgeCount, holes, asymmetric, dangling, pairs, borderSides))
print(string.format("LUA col9 neighbour 009.000/SW=%s has_edge=%s border=%s",
    tostring(map.neighbour("009.000", "SW")), tostring(map.edge("009.000", "SW") ~= nil),
    tostring(map.edge("009.000", "SW") and map.edge("009.000", "SW").border)))

-- B: the exported cx/cy must equal what the runtime itself computes
-- (tts/coords.lua M.center), rounded the way the CSV spells numbers.
local coords = dofile(root .. "/tts/coords.lua")
local gridFull = { ox = 16.6236, oy = 12813.3178, col = 121.5, row = 105.22208655980927,
    stagger = { parity = "odd", offset = 0.5 } }
local centerMismatch, maxDelta = 0, 0
for i = 1, #hexRows do
    local col, row = tonumber(hexRows[i].col), tonumber(hexRows[i].row)
    local x, y = coords.center(col, row, gridFull)
    local dx = math.abs(x - tonumber(hexRows[i].cx))
    local dy = math.abs(y - tonumber(hexRows[i].cy))
    if dx > maxDelta then maxDelta = dx end
    if dy > maxDelta then maxDelta = dy end
    if dx > 0.0005 or dy > 0.0005 then centerMismatch = centerMismatch + 1 end
end
print(string.format("LUA centers rows=%d mismatches=%d max_delta=%.9f",
    #hexRows, centerMismatch, maxDelta))
'''


def find_lua(explicit):
    if explicit:
        return explicit
    if os.environ.get("LAB_LUA52"):
        return os.environ["LAB_LUA52"]
    candidate = Path(r"D:\VASSAL-3.7.16\.lua-verify\bin\lua52.exe")
    if candidate.is_file():
        return str(candidate)
    found = shutil.which("lua52") or shutil.which("lua")
    if found:
        return found
    raise SystemExit("--verify-lua needs a Lua 5.2 interpreter (pass --lua)")


def make_scratch(root, explicit=None):
    """A writable scratch directory, always outside the repository.

    The system temp directory is tried first but is not always writable (a
    sandboxed run can deny it), so the repository's parent directory is the
    fallback.  Callers remove the directory again.
    """
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    if os.environ.get("LAB_TMP"):
        candidates.append(Path(os.environ["LAB_TMP"]))
    candidates.append(Path(tempfile.gettempdir()))
    candidates.append(Path(root).resolve().parent)
    for base in candidates:
        probe = None
        try:
            base.mkdir(parents=True, exist_ok=True)
            # A plain mkdir, not tempfile.mkdtemp(): mkdtemp chmods the new
            # directory to 0700, which some sandboxes then refuse to write into.
            probe = base / ("lab-tts-map166-" + uuid.uuid4().hex[:8])
            probe.mkdir()
            canary = probe / "writable.txt"
            canary.write_text("ok", encoding="utf-8")
            canary.unlink()
            return probe
        except OSError:
            if probe is not None:
                shutil.rmtree(probe, ignore_errors=True)
            continue
    raise SystemExit("no writable scratch directory; pass --scratch DIR or set LAB_TMP")


def verify_lua(root, lua, source_dir, original_path, out_dir, scratch_root=None):
    """Run the Lua checks and return the printed report."""
    scratch = make_scratch(root, scratch_root)
    try:
        script = scratch / "check.lua"
        script.write_text(LUA_CHECK, encoding="utf-8", newline="\n")
        report = []

        def run(args):
            proc = subprocess.run([lua, str(script), str(root)] + args, cwd=str(root),
                                  capture_output=True, text=True, encoding="utf-8")
            print(proc.stdout.strip())
            if proc.returncode != 0:
                raise SystemExit("lua %s failed (%s):\n%s\n%s"
                                 % (args, proc.returncode, proc.stdout, proc.stderr))
            report.append(proc.stdout.strip())

        if original_path is not None:
            # (a) this Python rebuild must reproduce the repo's M.normalize byte for byte.
            # Guard: if --original already holds the rebuilt table (e.g. --out defaults to
            # --source), the comparison would be vacuously true and prove nothing.
            if Path(original_path).read_bytes() == (Path(out_dir) / "edges.csv").read_bytes():
                raise SystemExit("--original is byte-identical to the rebuilt table; "
                                 "point it at the pre-rebuild export")
            hint = scratch / "python-mirror.csv"
            _, old_edges, old_header = parse_csv_legacy(original_path)
            mirror, _ = rebuild_edges(HEXES_CACHE, old_edges, GRID_CACHE, "empty")
            write_csv(hint, old_header, mirror)
            lua_dump = scratch / "lua-normalized.csv"
            run(["normalize-original", str(original_path), str(source_dir / "hexes.csv"),
                 str(lua_dump)])
            same = hint.read_bytes() == lua_dump.read_bytes()
            report.append("EQUIVALENCE python mirror == lua M.normalize on the original table: %s "
                          "(%d vs %d bytes)" % (same, hint.stat().st_size, lua_dump.stat().st_size))
            if not same:
                diff = next(i for i, (a, b) in enumerate(zip(hint.read_text(encoding="utf-8").splitlines(),
                                                             lua_dump.read_text(encoding="utf-8").splitlines()))
                            if a != b)
                raise SystemExit("Python rebuild does not match M.normalize on the original table "
                                 "(first differing line %d)" % (diff + 1))

        # (b) the shipped table must be a fixed point of M.normalize.
        run(["identity", str(Path(out_dir) / "edges.csv"), str(Path(out_dir) / "hexes.csv")])
        report.append("SHIPPED %s bytes=%d, %s bytes=%d"
                      % ("edges.csv", (Path(out_dir) / "edges.csv").stat().st_size,
                         "hexes.csv", (Path(out_dir) / "hexes.csv").stat().st_size))
        joined = "\n".join(report)
        for line in joined.splitlines():
            if "field_mismatches=" in line and "field_mismatches=0" not in line:
                raise SystemExit("M.normalize is not the identity on the rebuilt table")
            if "byte_equal=" in line and "byte_equal=true" not in line:
                raise SystemExit("M.normalize rewrites the rebuilt table")
            if line.startswith("LUA board") and (
                    "holes=0" not in line or "asymmetric=0" not in line
                    or "dangling_one_sided=0" not in line or "pairs=24127" not in line
                    or "border_sides=754" not in line):
                raise SystemExit("rebuilt table fails the full-board pairing assertions")
            if line.startswith("LUA centers") and "mismatches=0" not in line:
                raise SystemExit("exported cx/cy disagree with tts/coords.lua M.center")
        return joined
    finally:
        shutil.rmtree(scratch, ignore_errors=True)


GRID_CACHE = FALLBACK_GRID
HEXES_CACHE = []


def main():
    global GRID_CACHE, HEXES_CACHE
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=str(Path(__file__).resolve().parents[1]))
    parser.add_argument("--source", default=None, help="directory holding the CSVs to read")
    parser.add_argument("--out", default=None, help="directory to write the CSVs to")
    parser.add_argument("--check", action="store_true", help="report counts, write nothing")
    parser.add_argument("--null-policy", choices=("zero", "empty"), default="zero",
                        help="value for attribute layers that have no source row at all")
    parser.add_argument("--verify-lua", action="store_true")
    parser.add_argument("--lua", default=None)
    parser.add_argument("--scratch", default=None,
                        help="writable scratch directory for the Lua checks (removed afterwards)")
    parser.add_argument("--original", default=None,
                        help="pre-rebuild edges.csv, to prove the mirror matches M.normalize")
    parser.add_argument("--registration", default=None,
                        help="write the markdown registration of rebuilt/unmarked edges here")
    parser.add_argument("--patch", action="append", default=None, metavar="FILE",
                        help="land a 05_地图编辑器 moscowa_patch_*.json export on the rebuilt "
                             "table (repeatable; applied in the order given)")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    source = Path(args.source).resolve() if args.source else root / "titles" / "moscowa" / "map"
    out = Path(args.out).resolve() if args.out else source
    grid = read_grid(root)
    GRID_CACHE = grid

    htext, hexes, hex_header = parse_csv(source / "hexes.csv", HEX_FIELDS)
    etext, edges, edge_header = parse_csv(source / "edges.csv", EDGE_FIELDS, allow_legacy=True)
    HEXES_CACHE = hexes
    print("read %s: hexes=%d bytes=%d, edges=%d bytes=%d\n"
          % (source, len(hexes), len(htext.encode()), len(edges), len(etext.encode())))

    before, truth_pairs, missing_pairs = grid_stats(hexes, edges, grid)
    report_counts("A before (as read)", before)
    print("   missing pairs sample: %s"
          % ", ".join("{%s,%s}" % tuple(sorted(p)) for p in sorted(missing_pairs)[:3]))
    print("   cols of missing pairs: %s"
          % sorted({sorted(p)[0][:3] for p in missing_pairs}))

    rebuilt, origin = rebuild_edges(hexes, edges, grid, args.null_policy)

    # C. Land the maintainer's map-editor exports on the rebuilt table.  Only
    # attribute fields of existing rows move; the counts below are the
    # before/after the issue asks for.
    patch_reports = []
    if args.patch:
        layers_before = layer_counts(rebuilt)
        print("\n== C editor patches ==")
        print("   layers before: %s"
              % ", ".join("%s=%d" % kv for kv in sorted(layers_before.items())))
        for patch_path in args.patch:
            report = apply_editor_patch(rebuilt, hexes, patch_path)
            patch_reports.append(report)
            print("\n   -- %s --" % report["name"])
            print("      sha256=%s" % report["sha256"])
            print("      built_at=%s declared edge_changes=%s entries=%d"
                  % (report["built_at"], report["declared_edge_changes"], report["entries"]))
            print("      editor meta.counts: %s" % report["counts"])
            print("      rows changed=%d; columns changed: %s"
                  % (report["changed_rows"],
                     ", ".join("%s=%d" % kv for kv in sorted(report["changed_columns"].items()))
                     or "none (already landed: idempotent re-run)"))
            if report["hex_entries"]:
                print("      hex entries=%d declared hex_changes=%s rows changed=%d; columns changed: %s"
                      % (report["hex_entries"], report["declared_hex_changes"],
                         report["hex_changed_rows"],
                         ", ".join("%s=%d" % kv for kv in sorted(report["hex_changed_columns"].items()))
                         or "none (already landed: idempotent re-run)"))
                for entry in report["hex_rows"]:
                    print("      %-9s -> %s  %s%s"
                          % (entry["key"], entry["hex"], entry["target"],
                             ("; " + "; ".join(entry["changed"])) if entry["changed"]
                             else " (already landed, no change)"))
                if report["hex_not_landed"]:
                    print("      hex fields with no column in hexes.csv (carried, not landed): %s"
                          % ", ".join(sorted(set(report["hex_not_landed"]))))
            for entry in report["rows"]:
                print("      %-11s -> %s|%-2s (%s) border=%s editor_paired=%s  %s"
                      % (entry["key"], entry["hex_a"], entry["side_a"], entry["how"],
                         entry["border"], entry["editor_internal"],
                         "; ".join(entry["changed"]) or "-"))
            if report["grid_mismatch"]:
                print("      !! %d/%d keys resolve to an internal row the editor treats as a "
                      "one-sided (off-board) edge: %s"
                      % (len(report["grid_mismatch"]), len(report["rows"]),
                         ", ".join(e["key"] for e in report["grid_mismatch"])))
                print("         two tables disagree about who this hex side faces; landed by key "
                      "as the editor's own apply_patch.py does, reported not guessed")
        layers_after = layer_counts(rebuilt)
        print("\n   layers after:  %s"
              % ", ".join("%s=%d" % kv for kv in sorted(layers_after.items())))
        print("   delta:         %s"
              % ", ".join("%s%+d" % (key, layers_after[key] - layers_before[key])
                          for key in sorted(layers_before)))

    after, _, _ = grid_stats(hexes, rebuilt, grid)
    report_counts("A after (rebuilt)", after)
    print("   attribute provenance: %s"
          % ", ".join("%s=%d" % (k, v) for k, v in sorted(origin.items()) if not k.startswith("_")))
    print("   direction fields: %s" % direction_changes(edges, rebuilt, origin))
    no_source, dir_moved, dir_cleared = audit_rows(rebuilt, origin)

    failures = []
    if after["rows_total"] != EXPECT_ROWS:
        failures.append("rows_total %d != %d" % (after["rows_total"], EXPECT_ROWS))
    if after["rows_internal"] != EXPECT_INTERNAL:
        failures.append("internal rows %d != %d" % (after["rows_internal"], EXPECT_INTERNAL))
    if after["rows_border"] != EXPECT_BORDER:
        failures.append("border rows %d != %d" % (after["rows_border"], EXPECT_BORDER))
    if after["directed_internal_sides"] != EXPECT_DIRECTED_SIDES:
        failures.append("directed adjacency sides %d != %d"
                        % (after["directed_internal_sides"], EXPECT_DIRECTED_SIDES))
    if after["duplicate_pairs"] != 0 or after["duplicate_extra_rows"] != 0:
        failures.append("duplicate rows remain: %d" % after["duplicate_extra_rows"])
    if after["missing_truth_pairs"] != 0:
        failures.append("adjacencies still missing: %d" % after["missing_truth_pairs"])
    if after["col9_interrow_rows"] != EXPECT_COL9_INTERROW:
        failures.append("009 column inter-row rows %d != %d"
                        % (after["col9_interrow_rows"], EXPECT_COL9_INTERROW))
    if after["hex_b_disagrees_with_grid"] != 0:
        failures.append("hex_b still disagrees with the grid: %d"
                        % after["hex_b_disagrees_with_grid"])
    if after["sides_without_edge_object"] != 0:
        failures.append("one-sided sides: %d" % after["sides_without_edge_object"])
    if after["sides_claimed_twice_duplicate_side"] != 0:
        failures.append("sides claimed by several rows: %d"
                        % after["sides_claimed_twice_duplicate_side"])
    if failures:
        for line in failures:
            print("!! " + line)
        raise SystemExit("issue #166 expected counts not hit; refusing to write")
    print("counts match the issue #166 expectations exactly "
          "(%d = %d internal + %d border, %d directed adjacency sides, 0 duplicate, "
          "0 one-sided, %d in the 009 column)"
          % (EXPECT_ROWS, EXPECT_INTERNAL, EXPECT_BORDER, EXPECT_DIRECTED_SIDES,
             EXPECT_COL9_INTERROW))
    print("rows with no source record at all: %d (they carry %s; no review flag is set)"
          % (origin.get("internal/none", 0) + origin.get("border/none", 0),
             "the file's 尚未标记 marker 0" if args.null_policy == "zero" else "blanks"))

    rebuilt_hexes, hex_stats = rebuild_hexes(hexes, grid)
    print("\n== B hexes ==")
    print("   hexes=%d cx_changed=%d cy_changed=%d shifted_row_cells=%d shifted_cx_delta=%s cy_value_mismatch=%d"
          % (len(rebuilt_hexes), hex_stats["changed_cx"], hex_stats["changed_cy"],
             hex_stats["shifted_row_cells"], hex_stats["shifted_row_cx_delta"],
             hex_stats["cy_value_mismatch"]))
    if hex_stats["cy_value_mismatch"] != 0:
        raise SystemExit("old cy disagrees with OY - ROW*row beyond its own spelling: %d"
                         % hex_stats["cy_value_mismatch"])
    if hex_stats["changed_cy"] != 0:
        raise SystemExit("cy text changed; the old cy column already holds these values")
    sample = [h for h in rebuilt_hexes if h["row"] == "0"][:3]
    print("   row 0 sample (plain rows: cx = OX + COL*col, OX = %r): %s"
          % (grid["ox"], ", ".join("%s cx=%s cy=%s" % (h["hex"], h["cx"], h["cy"]) for h in sample)))
    odd_sample = [h for h in rebuilt_hexes if h["row"] == "1"][:3]
    print("   row 1 sample (staggered rows, cx %+g): %s"
          % (grid["offset"] * grid["col"],
             ", ".join("%s cx=%s cy=%s" % (h["hex"], h["cx"], h["cy"]) for h in odd_sample)))

    if args.check:
        print("\n--check: nothing written")
        return

    if out != source:
        print("\nwriting to %s" % out)
    ebytes, elines = write_csv(out / "edges.csv", edge_header, rebuilt)
    hbytes, hlines = write_csv(out / "hexes.csv", hex_header, rebuilt_hexes)
    print("\nwrote %s: %d bytes, %d lines" % (out / "edges.csv", ebytes, elines))
    print("wrote %s: %d bytes, %d lines" % (out / "hexes.csv", hbytes, hlines))

    if args.registration:
        if Path(args.registration).suffix != ".md":
            raise SystemExit("--registration expects a .md path")
        extras = ["- 重建前漏掉的邻接对 %d 对（列分布见第一节），重建后全部有记录，"
                  "`M.normalize` 不再改动这些行。" % len(missing_pairs),
                  "- 沿用原行属性的来源分布：自有记录 %d 条（含图边），取自对面格记录 %d 条。"
                  % (origin.get("internal/own", 0) + origin.get("border/own", 0),
                     origin.get("internal/other", 0))]
        markdown = registration_markdown(before, after, hex_stats, no_source, dir_moved, dir_cleared,
                                         sorted(missing_pairs, key=lambda p: sorted(p)), extras,
                                         rebuilt, patch_reports, grid)
        path = Path(args.registration)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(markdown.encode("utf-8"))
        print("wrote %s: %d bytes, %d lines"
              % (path, path.stat().st_size, markdown.count("\n")))

    if args.verify_lua:
        original = Path(args.original).resolve() if args.original else None
        print("\n" + "-" * 60)
        print("null policy for rows with no source record: %s%s"
              % (args.null_policy,
                 " (the file's own 尚未标记 marker; tools/build.py cannot pack blanks)"
                 if args.null_policy == "zero" else " (true blanks, as M.normalize emits)"))
        print(verify_lua(root, find_lua(args.lua), source, original, out, args.scratch))


if __name__ == "__main__":
    main()
