import json
import copy
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.build import ROOT, build, collect_data, write_bundle, _assault_melee_lua
from tables.review_overrides import apply_change


class BuildTest(unittest.TestCase):
    def test_isolated_bundle(self):
        lua = build("moscowa")
        self.assertIn("LAB = compose(", lua)
        self.assertIn("assaultCombatFactory", lua)
        self.assertIn("assaultMeleeFactory", lua)
        self.assertIn("assaultMeleeTable", lua)
        self.assertIn("assaultUnitModifiers", lua)
        self.assertIn("local moraleTracks = ", lua)
        self.assertIn("moscowa.morale_track_french", lua)
        self.assertIn("moscowa.morale_track_russian", lua)
        self.assertIn("reformFactory", lua)
        self.assertNotIn("assaultBoardFactory", lua)
        self.assertNotIn("assault_board.lua", lua)
        self.assertNotIn("dofile(", lua)
        self.assertEqual(lua, build("moscowa"))

    def test_invalid_title(self):
        with self.assertRaises(ValueError):
            build("../private")

    def test_manifest_data_is_packaged(self):
        manifest = json.loads((ROOT / "titles/moscowa/manifest.json").read_text(encoding="utf-8"))
        lua = build("moscowa")
        self.assertIn("-- Title: " + manifest["displayName"], lua)
        self.assertIn('["displayName"] = "' + manifest["displayName"] + '"', lua)
        self.assertIn("local files = {", lua)
        self.assertIn("local documents = {", lua)
        for needle in (
            '["titles/moscowa/units/units.csv"]',
            '["titles/moscowa/map/edges.csv"]',
            '["titles/moscowa/scenarios/sample_scenario.lua"]',
            '["titles/moscowa/rules/莫斯科瓦专规.jsonl"]',
            '["tables/db/moscowa.stacking.json"]',
            '["tables/db/moscowa.stacking.json"] = {',
            '"displayName"',
            '"moscowa.stacking"',
            '["dataPath"] = "titles/moscowa"',
            "local coords = ",
            "local adapter = ",
            "local assembly = ",
            "local bindings = ",
            "local roster = ",
            "local pending = ",
            "local assault = ",
            "local title_assault = ",
            "local scenario = ",
            "local title_scenarios = ",
        ):
            self.assertIn(needle, lua)
        self.assertNotIn("%PDF", lua)
        self.assertNotIn("\x89PNG", lua)
        self.assertNotIn("steamusercontent", lua.lower())
        self.assertNotIn("TS_AutoSave", lua)
        self.assertNotIn("原图URL", lua)
        self.assertNotIn("图案文件", lua)

    def test_callbacks_are_emitted_and_preserve_previous(self):
        lua = build("moscowa")
        for needle in (
            "function onLoad(saved_state)",
            "function onSave()",
            "function onObjectPickedUp(player_color, object)",
            "function onObjectDropped(player_color, object)",
            "function onObjectPickUp(player_color, object)",
            "function onObjectDrop(player_color, object)",
            "function onClick(player_color, object, pointer)",
            "function labPanelClick(player_color, value, id)",
            'LAB.onGlobalEvent("labPanelClick"',
            'LAB.onGlobalEvent("onLoad"',
            'LAB.onGlobalEvent("onSave"',
            'LAB.onGlobalEvent("onObjectPickedUp"',
            'LAB.onGlobalEvent("onObjectDropped"',
            'LAB.onGlobalEvent("onClick"',
            "labPrev_onLoad",
            "labPrev_onSave",
            "labPrev_onObjectPickedUp",
            "labPrev_onObjectDropped",
        ):
            self.assertIn(needle, lua)
        self.assertIn('LAB.onGlobalEvent("onObjectPickUp"', lua)
        self.assertIn('LAB.onGlobalEvent("onObjectDrop"', lua)
        self.assertIn(
            'function onSave()\n'
            '    local result = nil\n'
            '    if LAB and LAB.onGlobalEvent then result = LAB.onGlobalEvent("onSave") end\n'
            '    local previous = nil\n'
            '    if type(labPrev_onSave) == "function" then previous = labPrev_onSave() end\n'
            '    -- Preserve exact bytes, including empty strings and delimiters, without assuming host JSON.\n'
            '    if type(result) == "string" and type(previous) == "string" then\n'
            '        return "LAB-GLOBAL-SAVE:1:" .. #result .. ":" .. #previous .. ":" .. result .. previous\n'
            '    end\n'
            '    if result ~= nil then return result end\n'
            '    return previous\n'
            'end',
            lua,
        )

        self.assertIn('LAB.onGlobalEvent("onLoad", lab_saved)', lua)
        self.assertIn('labPrev_onLoad(host_saved)', lua)

    def test_packaged_text_bytes_match_runtime_text(self):
        manifest = json.loads((ROOT / "titles/moscowa/manifest.json").read_text(encoding="utf-8"))
        package = ROOT / "titles" / "moscowa"
        files, _, index = collect_data(manifest, package, "moscowa")
        entries = {entry["path"]: entry for entry in index}
        rel = "titles/moscowa/units/units.csv"
        self.assertTrue(files[rel].startswith("unitId,"))
        self.assertNotIn("\r", files[rel])
        self.assertEqual(entries[rel]["bytes"], len(files[rel].encode("utf-8")))

    def test_write_bundle_refuses_saves_and_foreign_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "Global.lua"
            self.assertEqual(write_bundle("moscowa", target), target.resolve())
            self.assertTrue(target.read_text(encoding="utf-8").startswith("-- Generated by tools/build.py"))
            # Rebuilding a generated bundle is allowed, other files are not clobbered.
            self.assertEqual(write_bundle("moscowa", target), target.resolve())
            target.write_text("-- user save\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                write_bundle("moscowa", target)
            with self.assertRaises(ValueError):
                write_bundle("moscowa", Path(tmp) / "TS_AutoSave_1.json")

    def test_assault_matrix_rejects_incomplete_or_invalid_review(self):
        rel = "tables/db/anxxx.assault_melee_matrix.json"
        original = json.loads((ROOT / rel).read_text(encoding="utf-8"))
        missing = copy.deepcopy(original)
        missing["rows"].pop()
        with self.assertRaises(ValueError):
            _assault_melee_lua(missing)
        invalid = copy.deepcopy(original)
        invalid["rows"][0]["cells"]["1:1"] = "not-a-result"
        with self.assertRaises(ValueError):
            _assault_melee_lua(invalid)
        duplicate = copy.deepcopy(original)
        duplicate["rows"][1]["dice"] = duplicate["rows"][0]["dice"]
        with self.assertRaises(ValueError):
            _assault_melee_lua(duplicate)

    @unittest.skipUnless(shutil.which("lua5.2"), "generated Lua runtime requires lua5.2")
    def test_reviewed_assault_matrix_drives_generated_bundle(self):
        # Synthetic review only: never change the committed matrix or its
        # review state. Exercise the same before/after path helper used by
        # the review generator and the actual generated Lua bundle.
        manifest = json.loads((ROOT / "titles/moscowa/manifest.json").read_text(encoding="utf-8"))
        files, documents, index = collect_data(manifest, ROOT / "titles/moscowa", "moscowa")
        rel = "tables/db/anxxx.assault_melee_matrix.json"
        documents = copy.deepcopy(documents)
        matrix = documents[rel]
        row = next(i for i, entry in enumerate(matrix["rows"]) if entry["dice"] == "11")
        apply_change(matrix, {"path": ["rows", row, "cells", "1:1"],
                              "before": matrix["rows"][row]["cells"]["1:1"], "after": "DS"}, "synthetic")
        apply_change(matrix, {"path": ["rows", row, "fire_fight"],
                              "before": matrix["rows"][row]["fire_fight"], "after": "DD1"}, "synthetic")
        matrix["status"] = "proofread"
        # Keep the text view consistent with normal sanitized collect_data.
        files = dict(files)
        files[rel] = json.dumps(matrix, ensure_ascii=False)
        with patch("tools.build.collect_data", return_value=(files, documents, index)):
            lua = build("moscowa")
        checks = """
local chart=LAB.assaultMeleeTable
local doc=LAB.table("anxxx.assault_melee_matrix")
assert(chart.status==doc.status and chart.status=="proofread")
for _,row in ipairs(doc.rows) do
    local roll=tonumber(row.dice)
    for col,code in pairs(row.cells) do
        local actual=chart.rows[roll][col]
        assert((actual.kind=="blank" and "blank" or actual.code)==code)
    end
    assert(chart.fire_fight[roll]==row.fire_fight)
end
local function unit(id)
    return {id=id,kind="infantry",base=10,strength=10,melee=8,fire=2,echelon="battalion"}
end
local a,d={unit("a")},{unit("d")}
local result=LAB.assaultMelee.resolve({attacker=a,defender=d,dice=11})
assert(result.status=="ok" and result.code=="DS" and result.source_status=="proofread",result.reason)
local ff=LAB.assaultMelee.resolve({attacker=a,defender=d,dice=11,use_fire_fight=true})
assert(ff.status=="ok" and ff.code=="DD1" and ff.source_status=="proofread",ff.reason)
"""
        with tempfile.TemporaryDirectory() as tmp:
            script = Path(tmp) / "generated.lua"
            script.write_text(lua + "\n" + checks, encoding="utf-8")
            subprocess.run(["lua5.2", str(script)], check=True, capture_output=True, text=True)

    def test_core_boundary(self):
        for path in (ROOT / "core").rglob("*.lua"):
            text = path.read_text(encoding="utf-8").lower()
            for forbidden in ("moscowa", "titles/", "getobjectfromguid", "broadcasttoall", "ui."):
                self.assertNotIn(forbidden, text, str(path))


if __name__ == "__main__":
    unittest.main()
