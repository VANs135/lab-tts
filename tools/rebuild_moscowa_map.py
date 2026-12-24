"""Issue #166 A+B: rebuild the Moscowa map CSVs from the board grid.

Deterministic and re-runnable.  Reading an already rebuilt table and rebuilding
it again writes the same bytes, because the rule below *is* the repository's
reference rule (``titles/moscowa/map/index.lua`` ``M.normalize``) applied to a
table that already satisfies it.

A. ``titles/moscowa/map/edges.csv`` -- opposite cell.
   The board is an odd-row-left-shifted half-column grid
   (``titles/moscowa/bindings/tts.lua``: ``stagger = {parity="odd", offset=-0.5}``).
   The export had been generated with the *even* row convention, so every
   internal ``hex_b/side_b`` was half a cell off and the whole ``009`` column of
   same-column inter-row edges was missing.  Every ``hex_b/side_b`` is
   recomputed here from ``(hex_a, side_a)`` and the grid, and rows that
   described the same pair twice are dropped.

   What is *not* recomputed: the attribute layers.  ``side_a`` is the hex's own
   physical side and does not depend on the row parity, so the attributes stay
   with ``hex_a/side_a``.  ``slope_up_hex``/``front_hex`` stay absolute hex
   references; when a row is rebuilt from the counterpart side they only follow
   the corrected counterpart hex, and a reference that resolves to neither
   endpoint of the corrected edge is left empty rather than guessed.
   A pair that no original row described (the ``009`` column, and border sides
   the export never wrote) is created with no attribute values at all, which is
   serialised as the file's own "not yet marked" marker ``0`` (see the caveat
   in ``titles/moscowa/map/README.md``: 0 means 尚未标记, not 确认为无).
   ``--null-policy empty`` writes true blanks instead; ``tools/build.py``
   cannot pack those (its numeric layers are single digits), so the shipped
   file uses the file's existing convention.

B. ``titles/moscowa/map/hexes.csv`` -- centres.
   ``cx = OX + COL*(col - 0.5)`` on staggered (odd) rows, ``cx = OX + COL*col``
   elsewhere, ``cy = OY - ROW*row``, matching ``tts/coords.lua`` ``M.center``.

Usage (from the repository root):

    python tools/rebuild_moscowa_map.py --check      # report only
    python tools/rebuild_moscowa_map.py              # rebuild in place
    python tools/rebuild_moscowa_map.py --verify-lua # rebuild + Lua checks

``--source DIR`` reads the CSVs from elsewhere, ``--out DIR`` writes elsewhere.
``--verify-lua`` needs a Lua 5.2 interpreter (``--lua`` or ``$LAB_LUA52``) and
proves (a) that this Python rebuild reproduces the repo's ``M.normalize``
byte-for-byte on the original table and (b) that ``M.normalize`` no longer
changes a single field of the rebuilt table.
"""
import argparse
import io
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
EDGE_FIELDS = ("hex_a", "side_a", "hex_b", "side_b") + NUMERIC_FIELDS + DIR_FIELDS + ("border",)
HEX_FIELDS = ("hex", "col", "row", "cx", "cy", "terrain", "terrain_zh", "sub",
              "settlement", "settlement_name", "on_map")

# Issue #166 expected counts.  They must be hit exactly; the script refuses to
# write a table that disagrees.
EXPECT_ROWS = 25001
EXPECT_INTERNAL = 24007
EXPECT_BORDER = 994
EXPECT_DIRECTED_SIDES = 2 * EXPECT_INTERNAL
EXPECT_HEXES = 8168
EXPECT_COL9_INTERROW = 120

# Fallbacks for the grid if titles/moscowa/bindings/tts.lua cannot be read.
FALLBACK_GRID = {"ox": 138.1236, "oy": 12813.3178, "col": 121.5,
                 "row": 105.22208655980927, "parity": "odd", "offset": -0.5}


def hex_of(col, row):
    return "%03d.%03d" % (col, row)


def step_of(side, row, grid):
    """Mirror of index.lua stepOf(): (dcol, drow) for a side at a row."""
    dcol, drow = STEP[side]
    offset = grid["offset"]
    if offset == 0 or drow == 0:
        return dcol, drow
    sign = -1 if offset < 0 else 1
    odd = (row % 2) == 1
    shifted = (grid["parity"] == "odd" and odd) or (grid["parity"] == "even" and not odd)
    if shifted:
        if drow > 0:
            dcol += sign
    else:
        if drow < 0:
            dcol -= sign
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


def parse_csv(path, fields):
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
        raise SystemExit("unexpected header in %s: %r" % (path, header))
    rows = []
    for number, line in enumerate(lines[1:], start=2):
        values = line.split(",")
        if len(values) != len(fields):
            raise SystemExit("%s:%d has %d fields, expected %d"
                             % (path, number, len(values), len(fields)))
        rows.append(dict(zip(fields, values)))
    return text, rows, header


def write_csv(path, header, rows):
    out = io.StringIO()
    out.write(",".join(header) + "\n")
    for row in rows:
        values = [row[key] for key in header]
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

    # The 009 column's same-column inter-row edges: the whole column was missing.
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
    shifted_delta = set()
    cy_value_mismatch = 0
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
        y = grid["oy"] - grid["row"] * row_no
        if abs(float(row["cy"]) - round(y, 3)) > 1e-9:
            cy_value_mismatch += 1
        cx, cy = number_text(x), number_text(y)
        out = dict(row)
        if cx != row["cx"]:
            changed_cx += 1
        if cy != row["cy"]:
            changed_cy += 1
        out["cx"] = cx
        out["cy"] = cy
        rows.append(out)
    return rows, {"changed_cx": changed_cx, "changed_cy": changed_cy,
                  "shifted_row_cells": shifted_cells,
                  "shifted_row_cx_delta": sorted(shifted_delta),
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
                          col9_missing_before, extra_lines):
    out = []
    add = out.append
    add("# 未标格边与重建登记（Issue #166 A/B）")
    add("")
    add("本文件由 `tools/rebuild_moscowa_map.py --registration <本文件>` 生成，重导出后可复跑。")
    add("它只登记**结构性的重建结果与没有图源依据的格边**；C–G 的人工标注层（道路、坡、")
    add("工事正面、水库/阻塞水线）仍未标完，`0` 只表示“尚未标记”，不表示“确认为无”。")
    add("")
    add("## 一、边表重建前后计数")
    add("")
    add("| 计数 | 重建前 | 重建后 |")
    add("|---|---:|---:|")
    for key, label in COUNT_LABELS:
        add("| %s | %d | %d |" % (label, before[key], after[key]))
    add("")
    add("重建前漏掉的邻接对共 %d 对，全部在 009 列（行间边）：%s" %
        (len(col9_missing_before),
         "、".join("{%s,%s}" % tuple(sorted(p)) for p in col9_missing_before)))
    add("")
    add("## 二、格心坐标（B）")
    add("")
    add("- 奇数行（错位行）格心 %d 个，`cx` 各减 `0.5 × COL = 60.75` px。" % hex_stats["shifted_row_cells"])
    add("- 实际改动 `cx` 的格：%d 个；改动量恒为 %s px。" %
        (hex_stats["changed_cx"], hex_stats["shifted_row_cx_delta"]))
    add("- `cy` 改动 0 个：旧值逐格等于 `OY − ROW × row`（第 3 位小数末尾的 0 被省略，"
        "742 行写作两位小数，值不变）。")
    add("- 偶数行不失位，第 0 行 68 格 `cx/cy` 一字未动。")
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
    add("- 修正后落不到两端、留空：%d 处" % len(dir_cleared))
    add("")
    if dir_cleared:
        add("### 4.1 留空的方向引用（需人工重标）")
        add("")
        add("| 格 A | 侧 A | 格 B | 侧 B | 字段 | 原值 | 来源行 |")
        add("|---|---|---|---|---|---|---|")
        for entry in dir_cleared:
            add("| %s | %s | %s | %s | %s | %s | %s |" %
                (entry["hex_a"], entry["side_a"], entry["hex_b"] or "（出界）",
                 entry["side_b"] or "（出界）", entry["field"], entry["before"], entry["source"]))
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
    add("## 五、复跑")
    add("")
    add("```sh")
    add("python tools/rebuild_moscowa_map.py --check        # 只报计数，不写文件")
    add("python tools/rebuild_moscowa_map.py --verify-lua   # 重建并跑 index.lua / coords.lua 自查")
    add("```")
    add("")
    for line in extra_lines:
        add(line)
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
local grid = { stagger = { parity = "odd", offset = -0.5 } }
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
    "ferry","river","stream","slope","slope_up_hex","front_hex","border"}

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
-- only sides without a neighbour are the 994 table-edge sides.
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
local gridFull = { ox = 138.1236, oy = 12813.3178, col = 121.5, row = 105.22208655980927,
    stagger = { parity = "odd", offset = -0.5 } }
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
            _, old_edges, _ = parse_csv(original_path, EDGE_FIELDS)
            mirror, _ = rebuild_edges(HEXES_CACHE, old_edges, GRID_CACHE, "empty")
            write_csv(hint, list(EDGE_FIELDS), mirror)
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
                    or "dangling_one_sided=0" not in line or "pairs=24007" not in line
                    or "border_sides=994" not in line):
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
    args = parser.parse_args()

    root = Path(args.root).resolve()
    source = Path(args.source).resolve() if args.source else root / "titles" / "moscowa" / "map"
    out = Path(args.out).resolve() if args.out else source
    grid = read_grid(root)
    GRID_CACHE = grid

    htext, hexes, hex_header = parse_csv(source / "hexes.csv", HEX_FIELDS)
    etext, edges, edge_header = parse_csv(source / "edges.csv", EDGE_FIELDS)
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
          "(25001 = 24007 internal + 994 border, 48014 directed adjacency sides, 0 duplicate, "
          "0 one-sided, 120 in the 009 column)")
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
    print("   row 0 sample (even rows must keep the plain formula): %s"
          % ", ".join("%s cx=%s cy=%s" % (h["hex"], h["cx"], h["cy"]) for h in sample))
    odd_sample = [h for h in rebuilt_hexes if h["row"] == "1"][:3]
    print("   row 1 sample (shifted rows, cx - 60.75): %s"
          % ", ".join("%s cx=%s cy=%s" % (h["hex"], h["cx"], h["cy"]) for h in odd_sample))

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
        extras = ["- 重建前的 009 列行间边全部漏登（%d 对），重建后全部有记录，`M.normalize` 不再改动这些行。"
                  % len(missing_pairs),
                  "- 沿用原行属性的来源分布：自有记录 %d 条（含图边），取自对面格记录 %d 条。"
                  % (origin.get("internal/own", 0) + origin.get("border/own", 0),
                     origin.get("internal/other", 0))]
        markdown = registration_markdown(before, after, hex_stats, no_source, dir_moved, dir_cleared,
                                         sorted(missing_pairs, key=lambda p: sorted(p)), extras)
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
