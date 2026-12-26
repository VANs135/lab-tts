"""Rebuild a disposable copy without the original scans; never edit committed data."""
import contextlib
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
MATRIX = "anxxx.assault_melee_matrix"


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def write(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


class TableReviewPersistence(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "tables"
        shutil.copytree(ROOT, self.root, ignore=shutil.ignore_patterns("raw", "__pycache__"))
        self.manifest = self.root / "review_overrides.json"

    def build(self, ok=True):
        r = subprocess.run([sys.executable, str(self.root / "build_tables_db.py")],
                           capture_output=True, text=True)
        if ok:
            self.assertEqual(r.returncode, 0, r.stderr)
        else:
            self.assertNotEqual(r.returncode, 0)
        return r

    def table(self, id):
        return read(self.root / "db" / (id + ".json"))

    def snapshot(self):
        paths = sorted((self.root / "db").glob("*.json")) + [
            self.root / "index.json", self.root / "tables.sqlite"]
        return {p.name: p.read_bytes() for p in paths}

    def assert_mirrors(self):
        index = read(self.root / "index.json")
        with contextlib.closing(sqlite3.connect(self.root / "tables.sqlite")) as con:
            self.assertEqual(con.execute("SELECT count(*) FROM tables").fetchone()[0],
                             len(index["tables"]))
            for entry in index["tables"]:
                t = self.table(entry["id"])
                self.assertEqual(entry["status"], t["status"])
                self.assertEqual(entry["source"], t["source"])
                self.assertEqual(entry.get("review"), t.get("review"))
                status, = con.execute("SELECT status FROM tables WHERE id=?",
                                      (t["id"],)).fetchone()
                self.assertEqual(status, t["status"])
                rows = con.execute("SELECT row_json FROM rows WHERE table_id=? ORDER BY row_index",
                                   (t["id"],)).fetchall()
                self.assertEqual([json.loads(row[0]) for row in rows], t["rows"])

    def test_current_baseline_survives_no_originals(self):
        before = read(self.root / "index.json")
        self.assertEqual(len(before["tables"]), 46)
        # 矩阵表（~6~ 页）已按图包内原卡逐格复读（#100），来源带真实 SHA-256；
        # 全 46 张表的来源都有摘要，重建时由 review_overrides.json 的 sources 校验/沿用。
        self.assertEqual(sum("sha256" in t["source"] for t in before["tables"]), 46)
        docs = {entry["id"]: self.table(entry["id"]) for entry in before["tables"]}
        self.assert_mirrors()  # committed SQLite, not only the regenerated copy
        self.build()
        after = read(self.root / "index.json")
        self.assertEqual(before["status"], after["status"])
        self.assertEqual([e["id"] for e in before["tables"]], [e["id"] for e in after["tables"]])
        for expected, actual in zip(before["tables"], after["tables"]):
            self.assertEqual(expected, actual, expected["id"])
        for id, doc in docs.items():
            self.assertEqual(self.table(id), doc, id)
        matrix = self.table(MATRIX)
        self.assertEqual(matrix["source"]["sha256"], matrix["review"]["source_sha256"])
        self.assert_mirrors()

    def test_synthetic_correction_survives_twice(self):
        data = read(self.manifest)
        old = self.table(SQUARE)
        untouched = self.table(MATRIX)
        data["tables"][SQUARE] = {
            "status": "partially_proofread", "source_sha256": old["source"]["sha256"],
            "evidence": "TEST ONLY", "changes": [
                {"path": ["rows", 0, "modifier"], "before": old["rows"][0]["modifier"],
                 "after": "TEST_ONLY"}]}
        write(self.manifest, data)
        self.build()
        first = self.snapshot()
        self.assertEqual(self.table(SQUARE)["rows"][0]["modifier"], "TEST_ONLY")
        self.assertEqual(self.table(SQUARE)["status"], "partially_proofread")
        self.assertEqual(self.table(SQUARE)["source"], old["source"])
        self.assertEqual(self.table(MATRIX), untouched)
        self.assert_mirrors()
        self.build()
        self.assertEqual(self.snapshot(), first)

    def test_invalid_review_does_not_write_outputs(self):
        old = self.table(SQUARE)
        data = read(self.manifest)
        data["tables"][SQUARE] = {
            "status": "proofread", "source_sha256": old["source"]["sha256"],
            "evidence": "TEST ONLY", "changes": [
                {"path": ["rows", 0, "modifier"], "before": "WRONG", "after": "TEST_ONLY"}]}
        write(self.manifest, data)
        before = self.snapshot()
        self.assertIn("transcription changed", self.build(ok=False).stderr)
        self.assertEqual(self.snapshot(), before)
        data["tables"] = {MATRIX: {"status": "proofread", "source_sha256": None,
                                  "evidence": "TEST ONLY", "changes": []}}
        write(self.manifest, data)
        self.assertIn("unverified source", self.build(ok=False).stderr)
        self.assertEqual(self.snapshot(), before)

    def test_different_local_original_rejected_before_output_changes(self):
        before = self.snapshot()
        raw = self.root / self.table(SQUARE)["source"]["raw"]
        raw.parent.mkdir(exist_ok=True)
        raw.write_bytes(b"synthetic wrong original")
        self.assertIn("original SHA-256 differs", self.build(ok=False).stderr)
        self.assertEqual(self.snapshot(), before)
