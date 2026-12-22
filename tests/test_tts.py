import unittest

from tools.build import ROOT, build

TTS = ROOT / "tts"


class TtsLayerTest(unittest.TestCase):
    """接入层纯 Lua 模块的边界：不引用作品路径、不直接调 TTS 全局对象、不含真实存档痕迹。"""

    def test_no_title_or_save_coupling(self):
        for path in TTS.rglob("*.lua"):
            text = path.read_text(encoding="utf-8").lower()
            for forbidden in ("moscowa", "titles/", "steamusercontent", "ts_autosave", "http://", "https://"):
                self.assertNotIn(forbidden, text, str(path))

    def test_no_direct_tts_api_in_modules(self):
        for name in ("session.lua", "panel.lua"):
            text = (TTS / name).read_text(encoding="utf-8").lower()
            for forbidden in ("getobjectfromguid", "broadcasttoall", "ui.", "self."):
                self.assertNotIn(forbidden, text, name)

    def test_bundle_exposes_tts_modules(self):
        lua = build("moscowa")
        self.assertIn("local session = ", lua)
        self.assertIn("local panel = ", lua)
        self.assertIn("local opportunity = ", lua)
        self.assertIn("local fire = ", lua)
        self.assertIn("local shooting = ", lua)
        self.assertIn("local artillery = ", lua)
        self.assertIn("LAB = compose(dice, night, policy, { session = session, panel = panel,", lua)
        self.assertIn("opportunity = opportunity, fire = fire, shooting = shooting, artillery = artillery,", lua)
        self.assertIn("local assault = ", lua)
        self.assertIn("local assaultMeleeTable = ", lua)
        self.assertIn("local moraleLevel = ", lua)
        self.assertIn("local reformFactory = ", lua)
        self.assertIn("morale_level = tts.moraleLevel", lua)
        self.assertIn("assault = assault, assaultCombatFactory = assaultCombatFactory,", lua)
        self.assertIn("assaultMeleeTable = assaultMeleeTable", lua)
        self.assertNotIn("dofile(", lua)


if __name__ == "__main__":
    unittest.main()