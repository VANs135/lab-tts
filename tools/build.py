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
    "assault", "scenario", "assembly", "moraleLevel", "moraleTracks", "reformFactory",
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
        "local fireFlow = " + module(ROOT / "tts/fire_flow.lua"),
        "local cavalryFlow = " + module(ROOT / "tts/cavalry_flow.lua"),
        "local eliminationFlow = " + module(ROOT / "tts/elimination_flow.lua"),
        "local reactionFlow = " + module(ROOT / "tts/reaction_flow.lua"),
        "local assaultFlow = " + module(ROOT / "tts/assault_flow.lua"),
        "local assembly = " + module(ROOT / "tts/assembly.lua"),
    ]
    for name, path in modules.items():
        lines.append("local %s = %s" % (name, module(path)))
    lines.append("local bindings = " + bindings_expr)
    lines.append("local files = {")
    for rel in sorted(files):
        lines.append("    [%s] = %s," % (_lua_string(rel), _lua_long_string(files[rel])))
    lines.append("}")
    lines.append("local documents = {")
    for rel in sorted(documents):
        lines.append("    [%s] = %s," % (_lua_string(rel), _lua_literal(documents[rel])))
    lines.append("}")
    lines.append("local bundle = {")
    lines.append("    meta = %s," % _lua_literal(meta))
    lines.append("    files = files,")
    lines.append("    documents = documents,")
    lines.append("    index = %s," % _lua_literal(index))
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
        "fireFlow = fireFlow",
        "cavalry = cavalry",
        "cavalryFlow = cavalryFlow",
        "eliminationFlow = eliminationFlow",
        "reactionFlow = reactionFlow",
        "assaultFlow = assaultFlow",
        "bindings = bindings",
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
