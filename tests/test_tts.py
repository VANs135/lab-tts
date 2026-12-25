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
        for name in ("session.lua", "panel.lua", "coords.lua"):
            text = (TTS / name).read_text(encoding="utf-8").lower()
            for forbidden in ("getobjectfromguid", "broadcasttoall", "ui.", "self."):
                self.assertNotIn(forbidden, text, name)

    def test_adapter_only_touches_tts_through_runtime(self):
        text = (TTS / "adapter.lua").read_text(encoding="utf-8")
        self.assertIn("opts.runtime", text)
        self.assertIn("runtime.getObject", text)
        self.assertIn("runtime.place", text)
        lowered = text.lower()
        for forbidden in ("steam", "autosave", "writefile", "savefile", "filesystem", "removefile"):
            self.assertNotIn(forbidden, lowered)

    def test_assembly_only_touches_tts_through_runtime(self):
        text = (TTS / "assembly.lua").read_text(encoding="utf-8")
        for needle in (
            "opts.runtime",
            "runtime.setXml",
            "runtime.show",
            "runtime.hide",
            "runtime.applyUnit",
            "runtime.addMarker",
            "runtime.removeMarker",
        ):
            self.assertIn(needle, text)
        lowered = text.lower()
        for forbidden in ("steam", "autosave", "writefile", "savefile", "filesystem", "removefile"):
            self.assertNotIn(forbidden, lowered)

    def test_bundle_exposes_tts_modules(self):
        lua = build("moscowa")
        for needle in (
            "local session = ",
            "local panel = ",
            "local coords = ",
            "local adapter = ",
            "local assembly = ",
            "LAB.assembly = assembly",
            "local bindings = ",
            "local opportunity = ",
            "local fire = ",
            "local shooting = ",
            "local artillery = ",
            "local roster = ",
            "local pending = ",
            "local assault = ",
            "local bundle = {",
            "LAB = compose(dice, night, policy, { session = session, panel = panel,",
            "opportunity = opportunity, fire = fire, shooting = shooting, artillery = artillery,",
            "assault = assault, assaultCombatFactory = assaultCombatFactory,",
            "assaultMeleeTable = assaultMeleeTable",
            "morale_level = tts.moraleLevel",
            "local moraleLevel = ",
            "local reformFactory = ",
            "local title_assault = ",
            "local scenario = ",
            "local title_scenarios = ",
            "title_scenarios = title_scenarios",
            "function onLoad(saved_state)",
            "function onSave()",
            "function onObjectPickedUp(player_color, object)",
            "function onObjectDropped(player_color, object)",
            "function onClick(player_color, object, pointer)",
            "function labPanelClick(player_color, value, id)",
            'LAB.onGlobalEvent("labPanelClick"',
            'LAB.onGlobalEvent("onLoad"',
            'LAB.onGlobalEvent("onSave"',
            'LAB.onGlobalEvent("onObjectPickedUp"',
            'LAB.onGlobalEvent("onObjectDropped"',
            'LAB.onGlobalEvent("onClick"',
            "labPrev_onLoad",
        ):
            self.assertIn(needle, lua)
        self.assertNotIn("dofile(", lua)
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

    def test_title_bindings_carry_map_constants_not_saves(self):
        path = ROOT / "titles" / "moscowa" / "bindings" / "tts.lua"
        text = path.read_text(encoding="utf-8")
        for needle in (
            # 地图／标定口径：ox 是标定件「列 0」的原点 = 138.1236 − COL（见文件内注释）。
            "ox = 16.6236",
            "138.1236",
            "oy = 12813.3178",
            "col = 121.5",
            "row = 105.22208655980927",
            "radius = 70.14805770653952",
            "half = 60.75",
            'stagger = { parity = "odd", offset = 0.5 }',
            "anchors = {}",
        ):
            self.assertIn(needle, text)
        for forbidden in ("steamusercontent", "TS_AutoSave", "http://", "https://", "getObjectFromGUID"):
            self.assertNotIn(forbidden, text)


if __name__ == "__main__":
    unittest.main()
