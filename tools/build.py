"""Build a loadable TTS Global.lua bundle from a title manifest.

The builder only reads repository sources and writes a generated Lua script.
It never opens, rewrites, or deletes a TTS save.
"""
import argparse
import csv
import io
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]

ALLOWED_DATA_SUFFIXES = {".csv", ".json", ".jsonl", ".lua", ".md", ".txt"}
BLOCKED_PATH_PARTS = {"private", "saves", "save"}
BINARY_MAGICS = (
    b"%PDF",
    b"\x89PNG\r\n\x1a\n",
    b"\xff\xd8\xff",
    b"GIF87a",
    b"GIF89a",
    b"RIFF",
)
LUA_KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
    "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return",
    "then", "true", "until", "while",
}
RESERVED_LOCALS = {
    "dice", "fire", "night", "policy", "morale", "casualty", "opportunity",
    "shooting", "artillery", "cavalry", "cavalryFlow", "eliminationFlow", "reactionFlow", "assaultFlow", "session", "panel", "coords", "adapter",
    "bindings", "compose", "JSON_NULL", "files", "documents", "bundle",
    "assault", "scenario", "assembly", "moraleLevel", "moraleTracks", "moralePanel", "reformFactory",
    "shootingFactory", "assaultCombatFactory", "assaultMeleeFactory", "assaultUnitModifiers",
    "assaultModifiers", "assaultReserves", "assaultResults", "assaultMeleeTable",
}
DATA_ENTRY_KEYS = {"kind", "path", "glob", "paths", "omitColumns", "stripKeys"}


def module(path):
    source = path.read_text(encoding="utf-8")
    return "(function()\n" + source + "\nend)()"


def _lua_string(value):
    out = ['"']
    for ch in value:
        code = ord(ch)
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        elif code < 32 or code == 127:
            out.append("\\%03d" % code)
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def _lua_long_string(text):
    level = 0
    while True:
        close = "]" + ("=" * level) + "]"
        if close not in text:
            break
        level += 1
    eq = "=" * level
    # The newline directly after the opener is ignored by Lua; this keeps a
    # leading newline in the payload intact.
    return "[" + eq + "[\n" + text + "]" + eq + "]"


def _lua_literal(value):
    if value is None:
        return "JSON_NULL"
    if value is True:
        return "true"
    if value is False:
        return "false"
    if isinstance(value, (int, float)):
        if isinstance(value, float) and (value != value or value in (float("inf"), float("-inf"))):
            raise ValueError("Non-finite number in JSON document")
        return repr(value)
    if isinstance(value, str):
        return _lua_string(value)
    if isinstance(value, list):
        return "{" + ", ".join(_lua_literal(item) for item in value) + "}"
    if isinstance(value, dict):
        parts = []
        for key in sorted(value):
            if not isinstance(key, str):
                raise ValueError("JSON object keys must be strings")
            parts.append("[" + _lua_string(key) + "] = " + _lua_literal(value[key]))
        return "{" + ", ".join(parts) + "}"
    raise ValueError("Unsupported JSON value: " + type(value).__name__)


def _relative(path):
    try:
        return path.relative_to(ROOT).as_posix()
    except ValueError as exc:
        raise ValueError("Path escapes repository: " + str(path)) from exc


def _ensure_packable(path):
    rel = _relative(path.resolve())
    if any(part.lower() in BLOCKED_PATH_PARTS for part in Path(rel).parts):
        raise ValueError("Refusing private/save path in bundle: " + rel)
    if Path(rel).name.lower().startswith("ts_autosave"):
        raise ValueError("Refusing raw TTS save in bundle: " + rel)
    if path.suffix.lower() not in ALLOWED_DATA_SUFFIXES:
        raise ValueError("Unsupported data file type in bundle: " + rel)
    raw = path.read_bytes()
    if any(raw.startswith(magic) for magic in BINARY_MAGICS):
        raise ValueError("Refusing image/PDF binary in bundle: " + rel)
    if b"\x00" in raw:
        raise ValueError("Refusing binary data in bundle: " + rel)
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ValueError("Data file is not UTF-8 text: " + rel) from exc
    # Lua long strings normalize CRLF/CR to LF; package normalized text so
    # index bytes and runtime string lengths describe the same payload.
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    return text, rel


def _data_base(package, spec, title):
    raw = spec.get("dataPath") or ("titles/" + title)
    if not isinstance(raw, str) or not raw:
        raise ValueError("dataPath must be a non-empty string")
    candidate = Path(raw)
    if candidate.is_absolute() or any(part == ".." for part in candidate.parts):
        raise ValueError("dataPath must stay inside the repository")
    base = (ROOT / candidate).resolve()
    if not base.is_relative_to(ROOT) or not base.is_dir():
        raise ValueError("dataPath is not a repository directory: " + raw)
    return base, _relative(base)


def _resolve_data_pattern(pattern, base, data_path):
    if not isinstance(pattern, str) or not pattern:
        raise ValueError("Data path/glob must be a non-empty string")
    rel = Path(pattern)
    if rel.is_absolute() or any(part == ".." for part in rel.parts):
        raise ValueError("Data path/glob must stay inside the repository: " + pattern)
    # Title-relative entries use dataPath; explicit repository paths (tables/db)
    # keep their repository meaning.
    if pattern.startswith(("titles/", "tables/db/", "core/", "tts/")):
        root = ROOT
    else:
        root = base
    matched = sorted((p for p in root.glob(pattern) if p.is_file()), key=lambda p: p.as_posix())
    if not matched:
        raise ValueError("Data glob matched no files: " + pattern + " (base " + data_path + ")")
    return matched


def _filter_csv(text, omit_columns, rel):
    reader = csv.reader(io.StringIO(text))
    rows = list(reader)
    if not rows:
        return text
    headers = rows[0]
    for column in omit_columns:
        if column not in headers:
            raise ValueError("CSV column not found in " + rel + ": " + column)
    keep = [i for i, name in enumerate(headers) if name not in omit_columns]
    out = io.StringIO(newline="")
    writer = csv.writer(out, lineterminator="\n")
    for row in rows:
        writer.writerow([row[i] if i < len(row) else "" for i in keep])
    return out.getvalue()


def _sanitize_document(doc, strip_keys, rel):
    if not strip_keys:
        return doc
    if not isinstance(doc, dict):
        raise ValueError("stripKeys needs a JSON object: " + rel)
    for key in strip_keys:
        doc.pop(key, None)
    return doc


def collect_data(spec, package, title):
    base, data_path = _data_base(package, spec, title)
    entries = spec.get("data", [])
    if not isinstance(entries, list):
        raise ValueError("manifest data must be a list")
    files = {}
    documents = {}
    index = {}
    for entry in entries:
        if isinstance(entry, str):
            entry = {"glob": entry}
        if not isinstance(entry, dict):
            raise ValueError("Manifest data entry must be an object or string")
        unknown = set(entry) - DATA_ENTRY_KEYS
        if unknown:
            raise ValueError("Unknown manifest data field(s): " + ", ".join(sorted(unknown)))
        kind = entry.get("kind")
        if not isinstance(kind, str) or not re.fullmatch(r"[a-z][a-z0-9_]*", kind):
            raise ValueError("Manifest data entry needs a lowercase kind")
        patterns = []
        if "paths" in entry:
            if not isinstance(entry["paths"], list) or not all(
                    isinstance(p, str) for p in entry["paths"]):
                raise ValueError("paths must be a list of strings")
            patterns.extend(entry["paths"])
        if entry.get("path"):
            patterns.append(entry["path"])
        if entry.get("glob"):
            patterns.append(entry["glob"])
        if not patterns:
            raise ValueError("Manifest data entry needs path, glob, or paths")
        omit_columns = entry.get("omitColumns") or []
        strip_keys = entry.get("stripKeys") or []
        if not isinstance(omit_columns, list) or not all(isinstance(c, str) for c in omit_columns):
            raise ValueError("omitColumns must be a list of strings")
        if not isinstance(strip_keys, list) or not all(isinstance(c, str) for c in strip_keys):
            raise ValueError("stripKeys must be a list of strings")
        for pattern in patterns:
            for path in _resolve_data_pattern(pattern, base, data_path):
                text, rel = _ensure_packable(path)
                if rel in files:
                    raise ValueError("Duplicate data file in manifest: " + rel)
                suffix = path.suffix.lower()
                # TTS indexes a Unicode BOM as one character, Lua 5.2 as three bytes.
                # Normalize before selecting columns and computing packaged byte counts.
                if suffix == ".csv":
                    text = text.removeprefix("\ufeff")
                if suffix == ".csv" and omit_columns:
                    text = _filter_csv(text, omit_columns, rel)
                if suffix == ".json":
                    try:
                        doc = json.loads(text)
                    except json.JSONDecodeError as exc:
                        raise ValueError("Invalid JSON data file: " + rel) from exc
                    doc = _sanitize_document(doc, strip_keys, rel)
                    if strip_keys:
                        text = json.dumps(doc, ensure_ascii=False, indent=2) + "\n"
                    documents[rel] = doc
                    fmt = "json"
                elif suffix == ".jsonl":
                    fmt = "jsonl"
                elif suffix == ".csv":
                    fmt = "csv"
                elif suffix == ".lua":
                    fmt = "lua"
                else:
                    fmt = "text"
                raw_bytes = text.encode("utf-8")
                files[rel] = text
                index[rel] = {
                    "kind": kind,
                    "path": rel,
                    "format": fmt,
                    "bytes": len(raw_bytes),
                }
    if not files:
        raise ValueError("Manifest has no packaged data")
    return files, documents, [index[rel] for rel in sorted(index, key=lambda p: (index[p]["kind"], p))]


MAP_SIDES = ["E", "SE", "SW", "W", "NW", "NE"]
MAP_EDGE_FIELDS = ("road", "path", "rail", "bridge", "ferry", "river", "stream", "slope")


def _find_pack_file(files, suffix):
    hits = [rel for rel in files if rel == suffix or rel.endswith("/" + suffix)]
    if len(hits) > 1:
        raise ValueError("ambiguous packaged file for " + suffix)
    return files[hits[0]] if hits else None


MAP_OPPOSITE = {"E": "W", "W": "E", "SE": "NW", "NW": "SE", "SW": "NE", "NE": "SW"}
MAP_STEP = {"E": (1, 0), "SE": (1, 1), "SW": (0, 1), "W": (-1, 0), "NW": (-1, -1), "NE": (0, -1)}


def _grid_stagger(bindings_path):
    """读出 bindings/tts.lua 里的 grid.stagger（格网错位）；没有就返回 None。"""
    try:
        text = Path(bindings_path).read_text(encoding="utf-8")
    except OSError:
        return None
    m = re.search(
        r'stagger\s*=\s*\{\s*parity\s*=\s*"([A-Za-z]+)"\s*,\s*offset\s*=\s*(-?[0-9.]+)\s*\}',
        text)
    if not m:
        return None
    return {"parity": m.group(1), "offset": float(m.group(2))}


def _pack_hex_map(files, stagger=None):
    """Pack the map CSVs into fixed-width records.

    TTS runs a plain Lua interpreter: parsing the 1.4 MB map CSV character by
    character blocks the table thread for over a minute. The board only needs
    "does this hex exist / what terrain / what is across this side", so the same
    rows are laid out once here as fixed-width strings and the runtime slices
    them by index.

    stagger 给出格网错位时，边记录在构建期就按 map/index.lua 的 normalize()
    同一口径归一化（对面格按格网重算、出界侧记边界边、共享边只在字典序小的
    一侧写一条），并标 normalized=1：实机（TTS 的 MoonSharp）跑 normalize()
    要好几秒，拾起算子会被这步卡住，放到构建期做完运行时就不必再算。
    """
    hex_text = _find_pack_file(files, "map/hexes.csv")
    edge_text = _find_pack_file(files, "map/edges.csv")
    if hex_text is None or edge_text is None:
        return None
    hex_rows = list(csv.DictReader(io.StringIO(hex_text)))
    edge_rows = list(csv.DictReader(io.StringIO(edge_text)))
    if not hex_rows or not edge_rows:
        return None

    def pos(text):
        col, row = text.split(".")
        return int(col), int(row)

    col_min = min(int(r["col"]) for r in hex_rows)
    col_max = max(int(r["col"]) for r in hex_rows)
    row_min = min(int(r["row"]) for r in hex_rows)
    row_max = max(int(r["row"]) for r in hex_rows)
    cols = col_max - col_min + 1
    rows = row_max - row_min + 1
    if cols <= 0 or rows <= 0:
        raise ValueError("map grid is empty")

    terrains = sorted({r["terrain"] for r in hex_rows})
    terrain_index = {name: i for i, name in enumerate(terrains)}
    if len(terrains) > 99:
        raise ValueError("map has more terrain kinds than the packed cell holds")

    cell_len = 4
    cells = ["0000"] * (cols * rows)
    known = set()
    for r in hex_rows:
        ci = int(r["col"]) - col_min
        ri = int(r["row"]) - row_min
        if (ci, ri) in known:
            raise ValueError("duplicate hex cell: " + r["hex"])
        known.add((ci, ri))
        cells[ci * rows + ri] = "1" + "%02d" % terrain_index[r["terrain"]] + "0"

    # n(1) ncol(2) nrow(3) eight numeric layers(8) uphill(1) front(1) border(1)
    # water_kind(1) water_class(1) pad(1)
    # 水线层（#166 F）：wk 0 未标/1 格边河流/2 湖岸/3 干河床/4 渡口/5 阻塞水线；
    # wc ""/river/lake → 0/1/2。打包路径不带这两列时实机 crossing() 永远看不到
    # blocked_waterline（CSV 路径已正确），所以必须随边记录一起带。
    edge_len = 20
    water_class_code = {"": 0, "river": 1, "lake": 2}
    # 9 in the flag slot marks "this grid cell does not exist" (or a side with no edge row).
    absent = "9" + "0" * (edge_len - 1)
    edges = [absent] * (cols * rows * len(MAP_SIDES))
    side_index = {name: i for i, name in enumerate(MAP_SIDES)}

    def slot(ci, ri, side):
        if side not in side_index:
            raise ValueError("unknown hex side: " + str(side))
        return ((ci * rows + ri) * len(MAP_SIDES)) + side_index[side]

    def step_of(side, row):
        """与 map/index.lua 的 stepOf() 同式：按 stagger 求这一步的列/行差。"""
        dc, dr = MAP_STEP[side]
        if not stagger or not stagger.get("offset") or dr == 0:
            return dc, dr
        sign = -1 if stagger["offset"] < 0 else 1
        odd = (row % 2) == 1
        parity = stagger.get("parity") or "odd"
        shifted = odd if parity == "odd" else not odd
        if shifted == (sign > 0):
            if dr < 0:
                dc += 1
        else:
            if dr > 0:
                dc -= 1
        return dc, dr

    def remap_dir(row0, h, other, field):
        """同 normalize.makeEdge 的方向字段重映射：返回最终指向的格号（"" 表示无）。"""
        v = (row0.get(field) or "") if row0 else ""
        if v == "":
            return ""
        if v == h or (row0 is not None and v == row0.get("hex_a")):
            return v
        if row0 is not None and v == row0.get("hex_b"):
            return other or ""
        return ""

    def record(flag, ncol, nrow, row0, h, other, border):
        layers = "".join(str(int(row0[k])) for k in MAP_EDGE_FIELDS)
        wk = int(row0.get("water_kind") or 0)
        wc = row0.get("water_class") or ""
        if wk < 0 or wk > 5:
            raise ValueError("water_kind out of range: " + row0["hex_a"] + " " + str(wk))
        if wc not in water_class_code:
            raise ValueError("water_class invalid: " + row0["hex_a"] + " " + wc)
        up = remap_dir(row0, h, other, "slope_up_hex")
        front = remap_dir(row0, h, other, "front_hex")
        up_code = 1 if up == h else (2 if up and up == other else 0)
        front_code = 1 if front == h else (2 if front and front == other else 0)
        text = "%d%02d%03d%s%d%d%d%d%d0" % (
            flag, ncol, nrow, layers, up_code, front_code, border, wk,
            water_class_code[wc])
        if len(text) != edge_len:
            raise ValueError("packed edge width drifted: " + text)
        return text

    if stagger is not None and stagger.get("offset"):
        # 归一化打包：逐格逐侧按下标算对面格，和 map/index.lua 的 normalize() 同口径。
        src = {}
        for row in edge_rows:
            src[(row["hex_a"], row["side_a"])] = row
        on_map = {(int(r["col"]), int(r["row"])) for r in hex_rows if r.get("on_map", "1") == "1"}
        order = sorted(on_map, key=lambda cr: "%03d.%03d" % cr)
        for col, row in order:
            h = "%03d.%03d" % (col, row)
            for side in MAP_SIDES:
                dc, dr = step_of(side, row)
                bc, br = col + dc, row + dr
                if (bc, br) not in on_map:
                    row0 = src.get((h, side))
                    if row0 is None:
                        continue
                    edges[slot(col - col_min, row - row_min, side)] = record(
                        0, 0, 0, row0, h, None, 1)
                    continue
                b = "%03d.%03d" % (bc, br)
                if not (h < b):
                    continue  # 共享边只在字典序小的一侧生成
                own = src.get((h, side))
                if own is not None:
                    row0, other = own, b
                else:
                    row0, other = src.get((b, MAP_OPPOSITE[side])), h
                if row0 is None:
                    continue
                edges[slot(col - col_min, row - row_min, side)] = record(
                    1, bc, br, row0, h, other, 0)
    else:
        # 没有格网错位：照 CSV 原样打包（运行时 fromPacked 仍走旧解码路径）。
        for row in edge_rows:
            ac, ar = pos(row["hex_a"])
            aci, ari = ac - col_min, ar - row_min
            if (aci, ari) not in known:
                raise ValueError("edge hex_a not in hexes: " + row["hex_a"])
            hex_b = row.get("hex_b") or ""
            if not hex_b:
                if int(row["border"]) != 1:
                    raise ValueError("unpaired non-border edge: " + row["hex_a"])
                edges[slot(aci, ari, row["side_a"])] = record(
                    0, 0, 0, row, row["hex_a"], None, 1)
                continue
            bc, br = pos(hex_b)
            bci, bri = bc - col_min, br - row_min
            if (bci, bri) not in known:
                raise ValueError("edge hex_b not in hexes: " + hex_b)
            edges[slot(aci, ari, row["side_a"])] = record(
                1, bc, br, row, row["hex_a"], hex_b, 0)

    packed = {
        "colMin": col_min,
        "rowMin": row_min,
        "cols": cols,
        "rows": rows,
        "cellLen": cell_len,
        "edgeLen": edge_len,
        "terrains": terrains,
        "sides": MAP_SIDES,
        "cells": "".join(cells),
        "edges": "".join(edges),
    }
    if stagger is not None and stagger.get("offset"):
        packed["normalized"] = 1
    return packed


def collect_modules(spec, package):
    raw = spec.get("modules", {})
    if not isinstance(raw, dict):
        raise ValueError("manifest modules must be an object")
    modules = {}
    for name in sorted(raw):
        if (not isinstance(name, str) or not re.fullmatch(r"[a-z][a-z0-9_]*", name)
                or name in LUA_KEYWORDS or name in RESERVED_LOCALS):
            raise ValueError("Invalid module export name: " + tostring_safe(name))
        rel = raw[name]
        if not isinstance(rel, str) or not rel:
            raise ValueError("Module path required for " + name)
        path = (package / rel).resolve()
        if not path.is_relative_to(package.resolve()) or path.suffix != ".lua" or not path.is_file():
            raise ValueError("Module must be a Lua file in the title package: " + rel)
        modules[name] = path
    return modules


def tostring_safe(value):
    return value if isinstance(value, str) else repr(value)


def _callback_blocks():
    blocks = []

    def previous(event):
        return [
            "local labPrev_%s = %s" % (event, event),
            "if labOldWrappers[\"%s\"] ~= nil and labOldWrappers[\"%s\"] == labPrev_%s then" % (event, event, event),
            "    labPrev_%s = labOldOriginals[\"%s\"]" % (event, event),
            "end",
        ]

    def remember(event):
        return [
            "LAB._callbackWrappers[\"%s\"] = %s" % (event, event),
            "LAB._callbackOriginals[\"%s\"] = labPrev_%s" % (event, event),
        ]
    events = [
        ("onLoad", "saved_state"),
        ("onSave", ""),
        ("onObjectPickedUp", "player_color, object"),
        ("onObjectDropped", "player_color, object"),
        ("onObjectRotate", "object, spin, flip, player_color, old_spin, old_flip"),
        ("onObjectLeaveContainer", "container, object"),
        ("onClick", "player_color, object, pointer"),
    ]
    forward_args = {"onClick": "player_color, object"}
    for event, args in events:
        forward = '"' + event + '"'
        call_args = ", " + forward_args.get(event, args) if args else ""
        lines = previous(event) + [
            "function %s(%s)" % (event, args),
        ]
        if event == "onLoad":
            lines.extend([
                "    local lab_saved, host_saved = saved_state, saved_state",
                "    -- TTS provides one opaque string per script; split our versioned frame only if lengths match.",
                "    if type(saved_state) == \"string\" then",
                "        local a, b, pos = saved_state:match(\"^LAB%-GLOBAL%-SAVE:1:(%d+):(%d+):()\")",
                "        if pos then",
                "            local lab_len, host_len = tonumber(a), tonumber(b)",
                "            if lab_len and host_len and lab_len + host_len == #saved_state - pos + 1 then",
                "                lab_saved = saved_state:sub(pos, pos + lab_len - 1)",
                "                host_saved = saved_state:sub(pos + lab_len)",
                "            end",
                "        end",
                "    end",
                "    local result = nil",
                "    if LAB and LAB.onGlobalEvent then result = LAB.onGlobalEvent(%s, lab_saved) end" % forward,
                "    if type(labPrev_%s) == \"function\" then" % event,
                "        local previous = labPrev_%s(host_saved)" % event,
                "        if result == nil then return previous end",
                "    end",
                "    return result",
            ])
        elif event == "onSave":
            lines.extend([
                "    local result = nil",
                "    if LAB and LAB.onGlobalEvent then result = LAB.onGlobalEvent(%s) end" % forward,
                "    local previous = nil",
                "    if type(labPrev_%s) == \"function\" then previous = labPrev_%s(%s) end" % (event, event, args),
                "    -- Preserve exact bytes, including empty strings and delimiters, without assuming host JSON.",
                "    if type(result) == \"string\" and type(previous) == \"string\" then",
                "        return \"LAB-GLOBAL-SAVE:1:\" .. #result .. \":\" .. #previous .. \":\" .. result .. previous",
                "    end",
                "    if result ~= nil then return result end",
                "    return previous",
            ])
        else:
            lines.extend([
                "    local result = nil",
                "    if LAB and LAB.onGlobalEvent then result = LAB.onGlobalEvent(%s%s) end" % (forward, call_args),
                "    if type(labPrev_%s) == \"function\" then" % event,
                "        local previous = labPrev_%s(%s)" % (event, args),
                "        if result == nil then return previous end",
                "    end",
                "    return result",
            ])
        blocks.append("\n".join(lines + ["end"] + remember(event)))
    # TTS API spellings used by older saves and by the adapter's short names.
    aliases = [
        ("onObjectPickUp", "player_color, object", "onObjectPickUp"),
        ("onObjectDrop", "player_color, object", "onObjectDrop"),
    ]
    for event, args, forwarded in aliases:
        blocks.append("\n".join(previous(event) + [
            "function %s(%s)" % (event, args),
            "    local result = nil",
            "    if LAB and LAB.onGlobalEvent then result = LAB.onGlobalEvent(\"%s\", %s) end" % (forwarded, args),
            "    if type(labPrev_%s) == \"function\" then" % event,
            "        local previous = labPrev_%s(%s)" % (event, args),
            "        if result == nil then return previous end",
            "    end",
            "    return result",
            "end",
        ] + remember(event)))
    blocks.append("\n".join(previous("labPanelClick") + [
        "function labPanelClick(player_color, value, id)",
        "    -- 物件脚本用 Global.call 转投时只带一个表，这里解包成面板点击的三个参数。",
        "    if type(player_color) == \"table\" and value == nil and id == nil then",
        "        local args = player_color",
        "        player_color = args.player_color or args.player or args.color",
        "        value = args.value",
        "        id = args.id",
        "    end",
        "    local result = nil",
        "    if LAB and LAB.onGlobalEvent then",
        "        result = LAB.onGlobalEvent(\"labPanelClick\", player_color, value, id)",
        "    end",
        "    if type(labPrev_labPanelClick) == \"function\" then",
        "        local previous = labPrev_labPanelClick(player_color, value, id)",
        "        if result == nil then return previous end",
        "    end",
        "    return result",
        "end",
    ] + remember("labPanelClick")))
    return blocks


def _assault_melee_lua(document):
    """Adapt the canonical packaged review matrix to the core's numeric dice keys.

    Do not load a second handwritten table: corrections and review state must
    be the same as LAB.table() and the checked JSON/SQLite generator outputs.
    """
    ids = ["1:3", "1:2", "1:1.5", "1:1", "1.5:1", "2:1", "3:1", "4:1", "5:1"]
    ratios = [(1, 3), (1, 2), (2, 3), (1, 1), (3, 2), (2, 1), (3, 1), (4, 1), (5, 1)]
    expected_columns = [
        {"id": col, "numerator": n, "denominator": d}
        for col, (n, d) in zip(ids, ratios)
    ]
    if (document.get("id") != "anxxx.assault_melee_matrix"
            or document.get("columns") != ids
            or document.get("ratio_columns") != expected_columns):
        raise ValueError("Invalid assault melee odds columns")
    status = document.get("status")
    if status not in ("transcribed_needs_proofread", "partially_proofread", "proofread"):
        raise ValueError("Invalid assault melee review status")
    dice = {str(10 * tens + ones) for tens in range(1, 7) for ones in range(1, 7)}
    outcomes = {"AS", "AR", "AD1", "AD2", "AD3", "blank", "DD1", "DD2", "DD3", "DR", "DS"}
    rows = {}
    fire_fight = {}
    for row in document.get("rows", []):
        if not isinstance(row, dict) or row.get("dice") not in dice or row["dice"] in rows:
            raise ValueError("Invalid or duplicate assault melee dice row")
        cells = row.get("cells")
        if (not isinstance(cells, dict) or set(cells) != set(ids)
                or any(not isinstance(code, str) or code not in outcomes for code in cells.values())
                or not isinstance(row.get("fire_fight"), str) or row["fire_fight"] not in outcomes):
            raise ValueError("Invalid or incomplete assault melee cell")
        roll = row["dice"]
        rows[roll] = {col: {"kind": "blank"} if code == "blank"
                     else {"kind": "result", "code": code}
                     for col, code in cells.items()}
        fire_fight[roll] = row["fire_fight"]
    if set(rows) != dice:
        raise ValueError("Assault melee matrix must contain all 36 dice rows")
    meta = {"id": document["id"], "version": document.get("edition", ""),
            "status": status, "columns": expected_columns,
            "footnotes": document.get("footnotes", [])}
    if "review" in document:
        meta["review"] = document["review"]
    # The common JSON literal encoder preserves string keys, so emit numeric
    # keys only for the already validated dice indices of these two maps.
    return ("(function() local t = " + _lua_literal(meta)
            + "; t.rows = {" + ", ".join(
                "[" + roll + "] = " + _lua_literal(rows[roll]) for roll in sorted(rows))
            + "}; t.fire_fight = {" + ", ".join(
                "[" + roll + "] = " + _lua_literal(fire_fight[roll]) for roll in sorted(fire_fight))
            + "}; return t end)()")


def build(title):
    if not re.fullmatch(r"[a-z][a-z0-9_]*", title):
        raise ValueError("Invalid title ID")
    package = ROOT / "titles" / title
    spec = json.loads((package / "manifest.json").read_text(encoding="utf-8"))
    if (spec.get("id"), spec.get("core"), spec.get("api")) != (title, "an_xxx", 1):
        raise ValueError("Incompatible title manifest")
    display_name = spec.get("displayName") or spec.get("display_name") or title
    if not isinstance(display_name, str) or not display_name.strip():
        raise ValueError("displayName must be a non-empty string")
    policy = (package / spec["nightPolicy"]).resolve()
    if not policy.is_relative_to((package / "rules").resolve()) or policy.suffix != ".lua":
        raise ValueError("Policy must be a Lua module in the title's rules directory")
    modules = collect_modules(spec, package)
    files, documents, index = collect_data(spec, package, title)
    _, data_path = _data_base(package, spec, title)
    core = ROOT / "core" / "an_xxx"
    title_bindings = package / "bindings" / "tts.lua"
    bindings_expr = module(title_bindings) if title_bindings.exists() else "{}"
    # 格网错位（grid.stagger）在构建期就把边记录归一化掉，运行时不必再跑 normalize()。
    map_stagger = _grid_stagger(title_bindings) if title_bindings.exists() else None
    # 图板像素 <-> 世界坐标的标定（分段映射）随 bindings 一起内联；
    # 有它就不必依赖 private/ 的锚点，锚点只作可选覆盖。
    title_calibration = package / "bindings" / "calibration.lua"
    calibration_expr = module(title_calibration) if title_calibration.exists() else "nil"
    # 编成（unit 实例/拆分/损耗）是作品层模块，装配 rosterState 时要用。
    title_roster = package / "bindings" / "roster.lua"
    roster_expr = module(title_roster) if title_roster.exists() else "nil"
    # Consume the same packaged, sanitized table data as LAB.table().
    morale_tracks = {
        "french": documents["tables/db/moscowa.morale_track_french.json"],
        "russian": documents["tables/db/moscowa.morale_track_russian.json"],
    }
    meta = {
        "id": title,
        "title": title,
        "displayName": display_name,
        "core": spec["core"],
        "api": spec["api"],
        "dataPath": data_path,
        "nightPolicy": spec["nightPolicy"],
        "modules": sorted(modules),
    }
    lines = [
        "-- Generated by tools/build.py",
        "-- Title: " + display_name,
        "local JSON_NULL = {}",
        "local dice = " + module(core / "engine/dice.lua"),
        "local fire = " + module(core / "engine/fire.lua"),
        "local night = " + module(core / "rules/night.lua"),
        "local policy = " + module(policy),
        "local morale = " + module(core / "rules/morale.lua"),
        "local moraleLevel = " + module(core / "rules/morale_level.lua"),
        "local moraleTracks = " + _lua_literal(morale_tracks),
        "local reformFactory = " + module(core / "rules/reform.lua"),
        "local casualty = " + module(core / "rules/casualty.lua"),
        "local opportunity = " + module(core / "rules/opportunity.lua") + "(morale)",
        "local cavalry = " + module(core / "rules/cavalry.lua"),
        "local shootingFactory = " + module(core / "rules/shooting.lua"),
        "local shooting = shootingFactory({ fire = fire, casualty = casualty, morale = morale })",
        "local assault = " + module(core / "rules/assault.lua"),
        "local assaultCombatFactory = " + module(core / "rules/assault_combat.lua"),
        "local assaultMeleeFactory = " + module(core / "rules/assault_melee.lua"),
        "local assaultUnitModifiers = " + module(core / "rules/assault_unit_modifiers.lua"),
        "local assaultModifiers = " + module(core / "rules/assault_modifiers.lua"),
        "local assaultReserves = " + module(core / "rules/assault_reserves.lua"),
        "local assaultResults = " + module(core / "rules/assault_results.lua"),
        "local assaultMeleeTable = " + _assault_melee_lua(documents["tables/db/anxxx.assault_melee_matrix.json"]),
        "local scenario = " + module(core / "engine/scenario.lua"),
        "local artillery = " + module(core / "rules/artillery.lua")
        + "({ fire = fire, shooting = shooting, casualty = casualty, morale = morale,"
        " opportunity = opportunity })",
        "local action = " + module(core / "engine/action.lua"),
        "local command = " + module(core / "rules/command.lua"),
        "local formation = " + module(core / "rules/formation.lua"),
        "local stacking = " + module(core / "rules/stacking.lua"),
        "local leader = " + module(core / "rules/leader.lua") + "(morale)",
        "local artilleryChain = " + module(core / "rules/artillery_chain.lua") + "({ artillery = artillery, casualty = casualty, morale = morale, leader = leader })",
        "local howitzerFire = " + module(core / "rules/howitzer_fire.lua") + "({ artillery = artillery, morale = morale })",
        "local move = " + module(core / "rules/move.lua") + "(formation, stacking, morale, opportunity)",
        "local session = " + module(ROOT / "tts/session.lua") + ".setActionEngine(action)",
        "local panel = " + module(ROOT / "tts/panel.lua"),
        "local coords = " + module(ROOT / "tts/coords.lua"),
        "local adapter = " + module(ROOT / "tts/adapter.lua"),
        "local moveFlow = " + module(ROOT / "tts/move_flow.lua"),
        "local reachable = " + module(ROOT / "tts/reachable.lua"),
        "local fireFlow = " + module(ROOT / "tts/fire_flow.lua"),
        "local cavalryFlow = " + module(ROOT / "tts/cavalry_flow.lua"),
        "local eliminationFlow = " + module(ROOT / "tts/elimination_flow.lua"),
        "local reactionFlow = " + module(ROOT / "tts/reaction_flow.lua"),
        "local assaultFlow = " + module(ROOT / "tts/assault_flow.lua"),
        "local assaultPanel = " + module(ROOT / "tts/assault_panel.lua"),
        "local fireBoard = " + module(ROOT / "tts/fire_board.lua"),
        "local reactionReach = " + module(ROOT / "tts/reaction_reach.lua"),
        "local turnFlow = " + module(ROOT / "tts/turn_flow.lua"),
        "local chitFlow = " + module(ROOT / "tts/chit_flow.lua"),
        "local vpLedger = " + module(ROOT / "tts/vp_ledger.lua"),
        # 20.3 军士气等级：折算走 core 的 morale_level，这里只接盘面统计与轨表。
        "local moralePanel = " + module(ROOT / "tts/morale_panel.lua") + ".attach(moraleLevel)",
        # 20.3 军士气标记联动：把 moralePanel 的等级报告接到盘面 CORPS 标记实物。
        "local moraleMarkers = " + module(ROOT / "tts/morale_markers.lua"),
        "local posture = " + module(ROOT / "tts/posture.lua"),
        "local assembly = " + module(ROOT / "tts/assembly.lua"),
    ]
    for name, path in modules.items():
        lines.append("local %s = %s" % (name, module(path)))
    lines.append("local bindings = " + bindings_expr)
    lines.append("local calibration = " + calibration_expr)
    lines.append("local roster = " + roster_expr)
    lines.append("local files = {")
    for rel in sorted(files):
        lines.append("    [%s] = %s," % (_lua_string(rel), _lua_long_string(files[rel])))
    lines.append("}")
    lines.append("local documents = {")
    for rel in sorted(documents):
        lines.append("    [%s] = %s," % (_lua_string(rel), _lua_literal(documents[rel])))
    lines.append("}")
    lines.append("local packedMap = {")
    packed = _pack_hex_map(files, map_stagger)
    if packed:
        lines.append("    colMin = %d, rowMin = %d, cols = %d, rows = %d,"
                     % (packed["colMin"], packed["rowMin"], packed["cols"], packed["rows"]))
        lines.append("    cellLen = %d, edgeLen = %d,"
                     % (packed["cellLen"], packed["edgeLen"]))
        if packed.get("normalized"):
            lines.append("    normalized = 1,")
        lines.append("    terrains = %s," % _lua_literal(packed["terrains"]))
        lines.append("    sides = %s," % _lua_literal(packed["sides"]))
        lines.append("    cells = %s," % _lua_long_string(packed["cells"]))
        lines.append("    edges = %s," % _lua_long_string(packed["edges"]))
    lines.append("}")
    lines.append("local bundle = {")
    lines.append("    meta = %s," % _lua_literal(meta))
    lines.append("    files = files,")
    lines.append("    documents = documents,")
    lines.append("    index = %s," % _lua_literal(index))
    lines.append("    packedMap = packedMap,")
    # TTS can split quoted multi-line unit descriptions into phantom records.
    # Use the same packaged text as api.files, including any column filtering.
    units = _find_pack_file(files, "units/units.csv")
    if units:
        rows = list(csv.reader(io.StringIO(units), strict=True))
        if not rows or any(len(row) != len(rows[0]) for row in rows):
            raise ValueError("Invalid unit CSV record width")
        lines.append("    unitRecords = %s," % _lua_literal(rows))
    lines.append("    null = JSON_NULL,")
    lines.append("}")
    lines.append("local compose = " + module(ROOT / "tts/global.lua"))
    tts_fields = [
        "session = session",
        "panel = panel",
        "opportunity = opportunity",
        "fire = fire",
        "shooting = shooting",
        "artillery = artillery",
        "artilleryChain = artilleryChain",
        "howitzerFire = howitzerFire",
        "assault = assault",
        "assaultCombatFactory = assaultCombatFactory",
        "assaultMeleeFactory = assaultMeleeFactory",
        "assaultUnitModifiers = assaultUnitModifiers",
        "assaultModifiers = assaultModifiers",
        "assaultReserves = assaultReserves",
        "assaultResults = assaultResults",
        "assaultMeleeTable = assaultMeleeTable",
        "morale = morale",
        "casualty = casualty",
        "shootingFactory = shootingFactory",
        "moraleLevel = moraleLevel",
        "moraleTracks = moraleTracks",
        "reformFactory = reformFactory",
        "scenario = scenario",
        "coords = coords",
        "adapter = adapter",
        "moveFlow = moveFlow",
        "reachable = reachable",
        "fireFlow = fireFlow",
        "fireBoard = fireBoard",
        "reactionReach = reactionReach",
        "turnFlow = turnFlow",
        "chitFlow = chitFlow",
        "vpLedger = vpLedger",
        "moralePanel = moralePanel",
        "moraleMarkers = moraleMarkers",
        "posture = posture",
        "cavalry = cavalry",
        "cavalryFlow = cavalryFlow",
        "eliminationFlow = eliminationFlow",
        "reactionFlow = reactionFlow",
        "assaultFlow = assaultFlow",
        "assaultPanel = assaultPanel",
        "bindings = bindings",
        "calibration = calibration",
        "roster = roster",
        "action = action",
        "command = command",
        "formation = formation",
        "stacking = stacking",
        "leader = leader",
        "move = move",
    ]
    for name in sorted(modules):
        tts_fields.append(name + " = " + name)
    # A script reload must not chain our earlier wrappers back into the new LAB.
    lines.append("local labOldWrappers = LAB and LAB._callbackWrappers or {}")
    lines.append("local labOldOriginals = LAB and LAB._callbackOriginals or {}")
    lines.append("LAB = compose(dice, night, policy, { " + ", ".join(tts_fields) + " }, bundle)")
    lines.append("LAB._callbackWrappers = {}")
    lines.append("LAB._callbackOriginals = {}")
    lines.append("LAB.assembly = assembly")
    lines.append("if LAB.modules then LAB.modules.assembly = assembly end")
    lines.extend(_callback_blocks())
    lines.append("")
    return "\n".join(lines)


def write_bundle(title, target=None):
    code = build(title)
    if target is None:
        target = ROOT / "dist" / title / "Global.lua"
    else:
        target = Path(target).resolve()
        if target.suffix.lower() != ".lua":
            raise ValueError("Output must be a .lua file; TTS saves are not overwritten")
        rel_parts = {part.lower() for part in target.parts}
        if rel_parts & BLOCKED_PATH_PARTS or target.name.lower().startswith("ts_autosave"):
            raise ValueError("Refusing to write into a private/save path")
    if target.exists():
        head = target.read_text(encoding="utf-8", errors="replace").splitlines()[:1]
        if head != ["-- Generated by tools/build.py"]:
            raise ValueError("Refusing to overwrite a non-generated file: " + str(target))
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(code, encoding="utf-8", newline="\n")
    return target


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--title", default="moscowa")
    parser.add_argument("--output", default=None, help="optional .lua output path (never a TTS save)")
    args = parser.parse_args()
    try:
        target = write_bundle(args.title, args.output)
    except ValueError as exc:
        parser.error(str(exc))
    try:
        shown = target.relative_to(ROOT).as_posix()
    except ValueError:
        shown = str(target)
    print(shown)
