import unittest

from tools.build import build, ROOT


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

    def test_core_boundary(self):
        for path in (ROOT / "core").rglob("*.lua"):
            text = path.read_text(encoding="utf-8").lower()
            for forbidden in ("moscowa", "titles/", "getobjectfromguid", "broadcasttoall", "ui."):
                self.assertNotIn(forbidden, text, str(path))
