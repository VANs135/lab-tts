-- 军士气等级（通规 20.3）：按盘面统计各军被消灭/PGD 的营等值，查图包士气轨得等级与修正，
-- 老近卫军加算（20.3.2）、玩家手调、面板与存档往返。
local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")
local assembly = dofile("tts/assembly.lua")
local command = dofile("core/an_xxx/rules/command.lua")
local turnFlow = dofile("tts/turn_flow.lua")
local moraleLevel = dofile("core/an_xxx/rules/morale_level.lua")
local moralePanel = dofile("tts/morale_panel.lua").attach(moraleLevel)

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

-- 简化轨表：只保留本测试要的编队与修正行（真实数值照 moscowa.morale_track_*.json）。
local frenchTrack = {
    id = "moscowa.morale_track_french",
    rows = {
        { table = "corps", corps = "I Corps", battalions = "76",
          level0 = "0-15", level1 = "16-30", level2 = "31-45", level3 = "46+" },
        { table = "corps", corps = "Vielle Garde", battalions = "10",
          level0 = "0-2", level1 = "3-4", level2 = "5-6", level3 = "7+" },
        { table = "modifiers", side = "French Modifiers",
          level0 = "0", level1 = "0", level2 = "-3", level3 = "-6" },
        { table = "modifiers", side = "French Allies Modifiers",
          level0 = "0", level1 = "-1", level2 = "-3", level3 = "-6" },
    },
}
local russianTrack = {
    id = "moscowa.morale_track_russian",
    rows = {
        { table = "corps", corps = "II Corps", battalions = "24",
          level0 = "0-4", level1 = "5-9", level2 = "10-14", level3 = "15+" },
        { table = "modifiers", side = "Morale Check Modifiers",
          level0 = "0", level1 = "0", level2 = "-3", level3 = "-6" },
    },
}
local tracks = { french = frenchTrack, russian = russianTrack }

-- ① 盘面统计：整单位（base > 0 的实例）全部打到 0 才算被消灭；减员不算；营份实例（base 0）不参与。
local board = {
    units = {
        a = { id = "a", side = "FR", kind = "步兵", name = "第 1 步兵团", corps = "I Corps", beq = 1 },
        b = { id = "b", side = "FR", kind = "步兵", name = "第 2 步兵团", corps = "I Corps", beq = 1 },
        c = { id = "c", side = "FR", kind = "步兵", name = "第 3 步兵团", corps = "I Corps", beq = 2 },
        d = { id = "d", side = "FR", kind = "骑兵", name = "第 1 胸甲骑兵团" },
        e = { id = "e", side = "FR", kind = "步兵", name = "第 1 老近卫猎兵团", corps = "Vielle Garde", beq = 1 },
    },
    instances = {
        { unitId = "a", base = 6, strength = 0, guid = "gA" },          -- 整营全损
        { unitId = "a", base = 0, strength = 0 },                       -- 营份占位，不计
        { unitId = "b", base = 6, strength = 3, guid = "gB" },          -- 只是减员
        { unitId = "c", base = 8, strength = 0, guid = "gC" },          -- 团代 2 营全损
        { unitId = "d", base = 6, strength = 0, guid = "gD" },          -- 骑兵不参与
        { unitId = "e", base = 8, strength = 8, guid = "gE" },          -- 在盘上但 PGD
    },
}
local ruleUnits = { gE = { state = "pgd", formation = "pgd" } }
local counts = moralePanel.countFromBoard(board, ruleUnits)
assertEq(counts.ok, true, "盘面统计可跑")
assertEq(counts.counts.FR["I Corps"].destroyed, 3, "I Corps 已消灭 1+2 = 3 个营等值（减员的不算）")
assertEq(counts.counts.FR["I Corps"].pgd, 0, "I Corps 没有 PGD")
assertEq(counts.counts.FR["Vielle Garde"].pgd, 1, "老近卫 1 个营 PGD")
assertEq(counts.unassigned, 0, "骑兵没有 corps 字段，不进统计表也不报未归类")
assertEq(moralePanel.countFromBoard(nil, nil).ok, false, "没有 roster 就报缺，不猜")

-- ② 查轨：等级与修正；老近卫等级加算到其它法军编队（20.3.2）。
local report = moralePanel.report(tracks, counts.counts, nil)
assertEq(report.ok, true, "查表成功")
local byCorps = {}
for _, row in ipairs(report.rows) do byCorps[row.corps] = row end
assertEq(byCorps["I Corps"].count, 3, "I Corps 计入 3 营")
assertEq(byCorps["I Corps"].level, 0, "3 营落 I Corps 0-15 → 等级 0")
assertEq(byCorps["Vielle Garde"].level, 0, "老近卫 1 营 PGD 落 0-2 → 等级 0")
assertEq(byCorps["I Corps"].modifier, 0, "法军 0 档修正 0")

-- 老近卫掉到 2 档（5-6 营）时，其它法军编队等级 +2 → I Corps 0+2 = 2 → 修正 -3。
local heavy = { FR = { ["I Corps"] = { destroyed = 3, pgd = 0 },
                       ["Vielle Garde"] = { destroyed = 5, pgd = 0 } } }
local report2 = moralePanel.report(tracks, heavy, nil)
assertEq(report2.ok, true, "老近卫掉档后仍可查")
local rows2 = {}
for _, row in ipairs(report2.rows) do rows2[row.corps] = row end
assertEq(rows2["Vielle Garde"].level, 2, "老近卫 5 营落 5-6 → 等级 2")
assertEq(rows2["I Corps"].level, 2, "I Corps 基础 0 + 老近卫 2 = 2")
assertEq(rows2["I Corps"].old_guard_bonus, 2, "加算量写进结果")
assertEq(rows2["I Corps"].modifier, -3, "2 档 → 修正 -3")

-- ③ 玩家手调：正负都能改，负到 0 以下按 0 算。
local manual = { ["I Corps"] = 13 }
local report3 = moralePanel.report(tracks, counts.counts, { manual = manual })
local rows3 = {}
for _, row in ipairs(report3.rows) do rows3[row.corps] = row end
assertEq(rows3["I Corps"].count, 16, "手调 +13 → 3+13 = 16 营")
assertEq(rows3["I Corps"].level, 1, "16 营落 16-30 → 等级 1")
assertEq(rows3["I Corps"].manual, 13, "手调量单独记")
local negative = moralePanel.report(tracks, counts.counts, { manual = { ["I Corps"] = -99 } })
for _, row in ipairs(negative.rows) do
    if row.corps == "I Corps" then assertEq(row.count, 0, "手调扣过头按 0 算") end
end

-- ④ 面板：阶段条有「军士气（20.3）」，点开逐军列已损/等级/修正，并能手调。
local function newRuntime()
    local rt = { xml = {}, shown = {}, logs = {}, input = nil }
    function rt.setXml(xml) rt.xml[#rt.xml + 1] = xml return { ok = true } end
    function rt.show(id) rt.shown[#rt.shown + 1] = id return { ok = true } end
    function rt.hide(id) return { ok = true } end
    function rt.broadcast(text) rt.logs[#rt.logs + 1] = text end
    function rt.getInputValue() return rt.input end
    rt.lastXml = function() return rt.xml[#rt.xml] end
    return rt
end

local state = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20,
    scenario = { id = "moscowa-borodino" } })
state.setup = false
state.phase = "reorganization"
local rt = newRuntime()
local asm = assembly.new({
    session = session, panel = panel, runtime = rt,
    turnFlow = turnFlow, turnModule = command, turnState = state,
    moralePanel = moralePanel, moraleTracks = tracks,
    sideColors = { FR = "Blue", RU = "Red" },
    units = { gA = { side = "FR", kind = "步兵", strength = 0, base = 6, hex = "A1" } },
})
asm.rosterState = board
asm.adapter = { ruleUnits = ruleUnits }
assertEq(asm:showPhase().ok, true, "阶段条显示")
local moraleId = nil
for id, code in pairs(asm.buttonData) do
    if code == "mor|open" then moraleId = id end
end
assertTruthy(moraleId ~= nil, "阶段条给「军士气（20.3）」按钮")
assertEq(asm:onButtonClick("Blue", "军士气（20.3）", moraleId).ok, true, "军士气页可打开")
assertTruthy(rt.lastXml():find("军士气等级（通规 20.3）", 1, true) ~= nil, "军士气页标题")
assertTruthy(rt.lastXml():find("I Corps", 1, true) ~= nil, "逐军列出编队")
assertTruthy(rt.lastXml():find("已损 3 营", 1, true) ~= nil, "I Corps 已损 3 营")

-- 手调 +1：I Corps 4 营仍 0 档，但数字要动。
local plusId = nil
for id, code in pairs(asm.buttonData) do
    if code == "mor|plus:I Corps" then plusId = id end
end
assertTruthy(plusId ~= nil, "每军给「已损 +1」按钮")
assertEq(asm:onButtonClick("Blue", "I Corps 已损 +1", plusId).ok, true, "手调可点")
assertEq(asm.moraleManual["I Corps"], 1, "手调记 1")
assertTruthy(rt.lastXml():find("已损 4 营", 1, true) ~= nil, "面板跟着走")

-- 非 host 不能把手调归零（破坏性操作）。
local clearId = nil
for id, code in pairs(asm.buttonData) do
    if code == "mor|clear" then clearId = id end
end
assertTruthy(clearId ~= nil, "给「手调归零」按钮")
local denied = asm:onButtonClick("Red", "手调归零（管理员）", clearId)
assertEq(denied.ok, false, "非管理员不能清零")

-- ⑤ 存档往返：手调值随档恢复；盘面快照不存（每次打开重算）。
local saved = asm:snapshot()
assertEq(saved.moraleManual["I Corps"], 1, "手调值进档")
local rt2 = newRuntime()
local asm2 = assembly.new({
    session = session, panel = panel, runtime = rt2,
    turnFlow = turnFlow, turnModule = command, turnState = state,
    moralePanel = moralePanel, moraleTracks = tracks,
})
asm2.rosterState = board
asm2.adapter = { ruleUnits = ruleUnits }
assertEq(asm2:onLoad(saved).ok, true, "读档成功")
assertEq(asm2.moraleManual["I Corps"], 1, "读档后手调值恢复")
local legacy = assembly.new({ session = session, panel = panel, runtime = newRuntime(),
    moralePanel = moralePanel, moraleTracks = tracks })
assertEq(type(legacy.moraleManual), "table", "旧档缺这一段从空表起")

print("MORALE_PANEL_OK")