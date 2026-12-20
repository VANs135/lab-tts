import unittest

from tools.build import build, ROOT


class BuildTest(unittest.TestCase):
    def test_isolated_bundle(self):
        lua = build("moscowa")
        self.assertIn("LAB = compose(", lua)
        self.assertNotIn("dofile(", lua)
        self.assertEqual(lua, build("moscowa"))
        self.assertIn("function onLoad(saved_data)", lua)
        self.assertIn("function onSave()", lua)
        self.assertIn("LAB.initializeFireState", lua)
        self.assertIn("pieceDefinitions", lua)

    def test_invalid_title(self):
        with self.assertRaises(ValueError):
            build("../private")

    def test_core_boundary(self):
        for path in (ROOT / "core").rglob("*.lua"):
            text = path.read_text(encoding="utf-8").lower()
            for forbidden in ("moscowa", "titles/", "getobjectfromguid", "broadcasttoall", "ui."):
                self.assertNotIn(forbidden, text, str(path))
