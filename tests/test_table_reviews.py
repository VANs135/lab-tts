"""Regeneration and provenance checks; all simulated reviews stay in temp dirs."""
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1] / "tables"
SQUARE = "anxxx.reformed_square"
FIRE = "anxxx.fire_combat"


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def write(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


class TableReviewTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.tables = Path(self.tmp.name) / "tables"
        shutil.copytree(ROOT, self.tables, ignore=shutil.ignore_patterns("raw", "__pycache__"))
        self.manifest = self.tables / "review_overrides.json"
        self.data = read(self.manifest)

    def build(self, success=True):
        result = subprocess.run([sys.executable, str(self.tables / "build_tables_db.py")],
                                capture_output=True, text=True)
        if success:
            self.assertEqual(result.returncode, 0, result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0)
        return result

    def snapshot(self):
        return {p.relative_to(self.tables): p.read_bytes()
                for p in [*sorted((self.tables / "db").glob("*.json")),
                          self.tables / "index.json", self.tables / "tables.sqlite"]}

    def table(self, table_id):
        return read(self.tables / "db" / (table_id + ".json"))

    def review(self, table_id, status, changes):
        raw = self.table(table_id)["source"]["raw"]
        self.data["tables"][table_id] = {
            "status": status, "source_sha256": self.data["source_sha256"][raw],
            "evidence": "TEST ONLY; synthetic original-page reference", "changes": changes
        }
        write(self.manifest, self.data)

    def assert_mirrors(self):
        index = read(self.tables / "index.json")
        self.assertEqual(len(index["tables"]), 45)
        with sqlite3.connect(self.tables / "tables.sqlite") as con:
            self.assertEqual(con.execute("SELECT count(*) FROM tables").fetchone()[0], 45)
            for entry in index["tables"]:
                t = self.table(entry["id"])
                self.assertEqual(entry["status"], t["status"])
                self.assertEqual(entry["source"], t["source"])
                self.assertEqual(entry.get("review"), t.get("review"))
                status, digest, review = con.execute(
                    "SELECT status, source_sha256, review_json FROM tables WHERE id=?",
                    (t["id"],)).fetchone()
                self.assertEqual(status, t["status"])
                self.assertEqual(digest, t["source"]["sha256"])
                self.assertEqual(json.loads(review) if review else None, t.get("review"))
                rows = con.execute("SELECT row_json FROM rows WHERE table_id=? ORDER BY row_index",
                                   (t["id"],)).fetchall()
                self.assertEqual([json.loads(row[0]) for row in rows], t["rows"])

    def test_committed_outputs_round_trip_without_originals(self):
        before = self.snapshot()
        self.build()
        after = self.snapshot()
        # JSON is canonical and byte-stable; SQLite headers can vary by version.
        before.pop(Path("tables.sqlite"))
        after.pop(Path("tables.sqlite"))
        self.assertEqual(before, after)
        self.assert_mirrors()

    def test_synthetic_review_survives_two_regenerations(self):
        self.data["tables"] = {}
        write(self.manifest, self.data)
        self.build()
        before = self.table(SQUARE)
        untouched = self.table("moscowa.movement")
        self.review(SQUARE, "proofread", [{"path": ["rows", 0, "modifier"],
                                             "before": before["rows"][0]["modifier"],
                                             "after": "TEST_ONLY"}])
        self.build()
        after = self.snapshot()
        reviewed = self.table(SQUARE)
        self.assertEqual(reviewed["rows"][0]["modifier"], "TEST_ONLY")
        self.assertEqual(reviewed["status"], "proofread")
        self.assertEqual(reviewed["source"], before["source"])
        self.assertEqual(self.table("moscowa.movement"), untouched)
        self.assertEqual(read(self.tables / "index.json")["status"], "partially_proofread")
        self.assert_mirrors()
        self.build()
        self.assertEqual(self.snapshot(), after)

    def test_fire_compatibility_export_uses_corrected_cells(self):
        self.data["tables"] = {}
        write(self.manifest, self.data)
        self.build()
        self.review(FIRE, "partially_proofread", [{"path": ["rows", 0, "cells", "1"],
                                                   "before": "65-66", "after": "66"}])
        self.build()
        fire = self.table(FIRE + ".lua_table")
        self.assertEqual(fire["rows"]["65"]["odds_1-3"]["effects"]["losses"], 0)
        self.assertEqual(fire["rows"]["66"]["odds_1-3"]["effects"]["losses"], 1)
        self.assert_mirrors()

    def test_stale_or_mismatched_review_fails_before_outputs_change(self):
        self.data["tables"] = {}
        write(self.manifest, self.data)
        self.build()
        before = self.snapshot()
        self.review(SQUARE, "proofread", [{"path": ["rows", 0, "modifier"],
                                             "before": "WRONG", "after": "TEST_ONLY"}])
        self.assertIn("transcription changed", self.build(success=False).stderr)
        self.assertEqual(self.snapshot(), before)
        self.data["tables"][SQUARE]["changes"] = []
        self.data["tables"][SQUARE]["source_sha256"] = "0" * 64
        write(self.manifest, self.data)
        self.assertIn("different source", self.build(success=False).stderr)
        self.assertEqual(self.snapshot(), before)

    def test_different_local_original_fails_before_outputs_change(self):
        before = self.snapshot()
        raw = self.tables / self.table(SQUARE)["source"]["raw"]
        raw.parent.mkdir()
        raw.write_bytes(b"synthetic wrong original")
        self.assertIn("original SHA-256 differs", self.build(success=False).stderr)
        self.assertEqual(self.snapshot(), before)
