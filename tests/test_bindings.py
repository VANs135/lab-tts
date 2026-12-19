import csv
import re
import unittest
from pathlib import Path

from tools.build import ROOT

BINDINGS = ROOT / "titles" / "moscowa" / "bindings"
FIXTURES = BINDINGS / "fixtures" / "fictional.lua"
UNITS = ROOT / "titles" / "moscowa" / "units" / "units.csv"


class BindingsTest(unittest.TestCase):
    """夹具只做虚构数据：不混入真实单位、真实 GUID 或 TTS 调用。"""

    def setUp(self):
        self.text = FIXTURES.read_text(encoding="utf-8")

    def test_fixture_ids_are_marked(self):
        ids = re.findall(r'id = "(tst-[^"]+)"', self.text)
        guids = re.findall(r'guid = "([^"]+)"', self.text)
        self.assertTrue(ids)
        self.assertTrue(guids)
        for value in ids + guids:
            self.assertTrue(value.startswith("tst-"), value)

    def test_no_real_unit_ids(self):
        with UNITS.open(encoding="utf-8-sig") as handle:
            real = {row["unitId"] for row in csv.DictReader(handle)}
        used = set(re.findall(r'id = "(tst-[^"]+)"', self.text))
        self.assertEqual(real & used, set())

    def test_no_save_or_texture_traces(self):
        for forbidden in ("steamusercontent", "TS_AutoSave", "http://", "https://"):
            self.assertNotIn(forbidden, self.text)

    def test_no_tts_api(self):
        for path in BINDINGS.rglob("*.lua"):
            text = path.read_text(encoding="utf-8").lower()
            for forbidden in ("getobjectfromguid", "broadcasttoall", "ui.", "self."):
                self.assertNotIn(forbidden, text, str(path))


if __name__ == "__main__":
    unittest.main()
