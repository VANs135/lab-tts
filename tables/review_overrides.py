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
    require(isinstance(manifest, dict) and set(manifest) == {"schema", "source_sha256", "tables"}
            and manifest["schema"] == "table-review-overrides-v1", "invalid review manifest")
    hashes = manifest["source_sha256"]
    reviews = manifest["tables"]
    require(isinstance(hashes, dict) and isinstance(reviews, dict), "invalid review manifest maps")
    ids = {table["id"] for table in tables}
    sources = {table["source"]["raw"] for table in tables}
    require(set(reviews) <= ids, "review manifest has unknown table IDs")
    require(set(hashes) == sources, "review manifest must list each and only known raw source")
    for raw, digest in hashes.items():
        require(isinstance(digest, str) and re.fullmatch(r"[0-9A-F]{64}", digest),
                f"{raw}: invalid source SHA-256")
        original = directory / raw
        if original.is_file():
            actual = hashlib.sha256(original.read_bytes()).hexdigest().upper()
            require(actual == digest, f"{raw}: original SHA-256 differs; recheck provenance")
    for table in tables:
        table_id = table["id"]
        digest = hashes[table["source"]["raw"]]
        table["source"]["sha256"] = digest
        if table_id not in reviews:
            continue
        record = reviews[table_id]
        require(isinstance(record, dict)
                and set(record) == {"status", "source_sha256", "evidence", "changes"},
                f"{table_id}: invalid review record")
        status = record["status"]
        require(isinstance(status, str) and status in REVIEW_STATES,
                f"{table_id}: invalid review status")
        require(record["source_sha256"] == digest, f"{table_id}: review refers to a different source")
        require(isinstance(record["evidence"], str) and record["evidence"].strip(),
                f"{table_id}: record the original page/card evidence")
        require(isinstance(record["changes"], list), f"{table_id}: changes must be a list")
        for change in record["changes"]:
            apply_change(table, change, table_id)
        require(isinstance(table["rows"], list) and all(isinstance(row, dict) for row in table["rows"]),
                f"{table_id}: rows must remain a list of objects")
        table["status"] = status
        table["review"] = {"source_sha256": digest, "evidence": record["evidence"]}
