"""Apply checked review records before generating any table outputs."""
import hashlib
import json
from pathlib import Path
import re

PENDING = "transcribed_needs_proofread"
REVIEW_STATES = {PENDING, "partially_proofread", "proofread"}
EDITABLE = {"rows", "columns", "notes", "footnotes"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def same_value(a, b):
    # JSON distinguishes booleans from numbers. Do not accept True for 1.
    return json.dumps(a, sort_keys=True, ensure_ascii=False) == json.dumps(
        b, sort_keys=True, ensure_ascii=False
    )


def apply_change(table, change, label):
    require(isinstance(change, dict) and set(change) == {"path", "before", "after"},
            f"{label}: expected path, before, after")
    path = change["path"]
    require(isinstance(path, list) and path and isinstance(path[0], str)
            and path[0] in EDITABLE, f"{label}: invalid correction path")
    parent = table
    for i, key in enumerate(path):
        valid = ((isinstance(parent, dict) and isinstance(key, str) and key in parent)
                 or (isinstance(parent, list) and type(key) is int and 0 <= key < len(parent)))
        require(valid, f"{label}: correction path does not exist: {path!r}")
        if i == len(path) - 1:
            require(same_value(parent[key], change["before"]),
                    f"{label}: transcription changed at {path!r}; recheck correction")
            parent[key] = change["after"]
        else:
            parent = parent[key]


def apply_reviews(tables, directory):
    directory = Path(directory)
    manifest = json.loads((directory / "review_overrides.json").read_text(encoding="utf-8"))
    require(isinstance(manifest, dict) and set(manifest) == {"schema", "sources", "tables"}
            and manifest["schema"] == "table-review-overrides-v2", "invalid review manifest")
    sources, reviews = manifest["sources"], manifest["tables"]
    require(isinstance(sources, dict) and isinstance(reviews, dict), "invalid review manifest maps")
    ids = {table["id"] for table in tables}
    require(len(ids) == len(tables), "duplicate table ID")
    require(set(sources) == ids, "review manifest must list each table's source")
    require(set(reviews) <= ids, "review manifest has unknown table IDs")
    # The manifest order matches the committed index, including later additions.
    by_id = {table["id"]: table for table in tables}
    tables[:] = [by_id[table_id] for table_id in sources]
    actual_hashes = {}
    for table in tables:
        table_id = table["id"]
        source = sources[table_id]
        require(isinstance(source, dict) and set(source) == {"raw", "sha256"}
                and source["raw"] == table["source"]["raw"],
                f"{table_id}: source reference changed; recheck provenance")
        raw, digest = source["raw"], source["sha256"]
        if digest is not None:
            require(isinstance(digest, str) and re.fullmatch(r"[0-9A-F]{64}", digest),
                    f"{table_id}: invalid source SHA-256")
            original = directory / raw
            if original.is_file():
                if raw not in actual_hashes:
                    actual_hashes[raw] = hashlib.sha256(original.read_bytes()).hexdigest().upper()
                require(actual_hashes[raw] == digest, f"{table_id}: original SHA-256 differs")
            table["source"]["sha256"] = digest
        else:
            # Matching filenames do not establish that two cards are the same scan.
            table["source"].pop("sha256", None)
        if table_id not in reviews:
            continue
        record = reviews[table_id]
        require(isinstance(record, dict)
                and set(record) == {"status", "source_sha256", "evidence", "changes"},
                f"{table_id}: invalid review record")
        status = record["status"]
        require(isinstance(status, str) and status in REVIEW_STATES,
                f"{table_id}: invalid review status")
        require(digest is not None and record["source_sha256"] == digest,
                f"{table_id}: review refers to a different or unverified source")
        require(isinstance(record["evidence"], str) and record["evidence"].strip(),
                f"{table_id}: record the original page/card evidence")
        require(isinstance(record["changes"], list), f"{table_id}: changes must be a list")
        for change in record["changes"]:
            apply_change(table, change, table_id)
        require(isinstance(table["rows"], list) and all(isinstance(row, dict) for row in table["rows"]),
                f"{table_id}: rows must remain a list of objects")
        # Do not reset the known baseline status on an unrelated regeneration.
        table["status"] = status
        table["review"] = {"source_sha256": digest, "evidence": record["evidence"]}
