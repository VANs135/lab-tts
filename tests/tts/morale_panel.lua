-- 军士气等级（通规 20.3）：按盘面统计各军被消灭/PGD 的营等值，查图包士气轨得等级与修正，
-- 老近卫军加算（20.3.2）、归不到轨表的单位要报数、手调按方隔离且分「已损/PGD」、面板三级屏与存档往返。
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
        { table = "corps", corps = "III Corps", battalions = "28",
          level0 = "0-5", level1 = "6-11", level2 = "12-17", level3 = "18+" },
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
        { table = "corps", corps = "III Corps", battalions = "25",
          level0 = "0-4", level1 = "5-9", level2 = "10-14", level3 = "15+" },
        { table = "modifiers", side = "Morale Check Modifiers",
          level0 = "0", level1 = "0", level2 = "-3", level3 = "-6" },
    },
}
local tracks = { french = frenchTrack, russian = russianTrack }

-- ① 盘面统计：整单位（base > 0 的实例）全部打到 0 才算被消灭；减员不算；营份实例（base 0）不参与；
--    骑兵不参与；没有编队归属的步兵照实记账（key = ""），交给报告层报「未计入」。
local board = {
    units = {
        a = { id = "a", side = "FR", kind = "步兵", name = "第 1 步兵团", corps = "I Corps", beq = 1 },
        b = { id = "b", side = "FR", kind = "步兵", name = "第 2 步兵团", corps = "I Corps", beq = 1 },
        c = { id = "c", side = "FR", kind = "步兵", name = "第 3 步兵团", corps = "I Corps", beq = 2 },
        d = { id = "d", side = "FR", kind = "骑兵", name = "第 1 胸甲骑兵团" },
        e = { id = "e", side = "FR", kind = "步兵", name = "第 1 老近卫猎兵团", corps = "Vielle Garde", beq = 1 },
        -- 没有编队归属的临时编成：有兵、有损失，但不能静默丢掉。
        f = { id = "f", side = "RU", kind = "步兵", name = "整合掷弹兵营", beq = 1 },
    },
    instances = {
        { unitId = "a", base = 6, strength = 0, guid = "gA" },          -- 整营全损
        { unitId = "a", base = 0, strength = 0 },                       -- 营份占位，不计
        { unitId = "b", base = 6, strength = 3, guid = "gB" },          -- 只是减员
        { unitId = "c", base = 8, strength = 0, guid = "gC" },          -- 团代 2 营全损
        { unitId = "d", base = 6, strength = 0, guid = "gD" },          -- 骑兵不参与
        { unitId = "e", base = 8, strength = 8, guid = "gE" },          -- 在盘上但 PGD
        { unitId = "f", base = 4, strength = 0, guid = "gF" },          -- 无归属且全损
    },
}
local ruleUnits = { gE = { state = "pgd", formation = "pgd" } }
local counts = moralePanel.countFromBoard(board, ruleUnits)
assertEq(counts.ok, true, "盘面统计可跑")
assertEq(counts.counts.FR["I Corps"].destroyed, 3, "I Corps 已消灭 1+2 = 3 个营等值（减员的不算）")
assertEq(counts.counts.FR["I Corps"].pgd, 0, "I Corps 没有 PGD")
assertEq(counts.counts.FR["Vielle Garde"].pgd, 1, "老近卫 1 个营 PGD")
assertEq(counts.counts.FR[""] , nil, "法军没有无归属单位")
assertEq(counts.counts.RU[""].units, 1, "俄军无归属的整合营照样记账")
assertEq(counts.units, 5, "参与的步兵单位共 5 个（骑兵不算）")
assertEq(moralePanel.countFromBoard(nil, nil).ok, false, "没有 roster 就报缺，不猜")

-- ② 查轨：等级与修正；老近卫等级加算到其它法军编队（20.3.2）；轨表外单位报数不静默。
local report = moralePanel.report(tracks, counts.counts, nil)
assertEq(report.ok, true, "查表成功")
local byCorps = {}
for _, row in ipairs(report.rows) do byCorps[row.side .. ":" .. row.corps] = row end
assertEq(byCorps["FR:I Corps"].count, 3, "I Corps 计入 3 营")
assertEq(byCorps["FR:I Corps"].level, 0, "3 营落 I Corps 0-15 → 等级 0")
assertEq(byCorps["FR:Vielle Garde"].level, 0, "老近卫 1 营 PGD 落 0-2 → 等级 0")
assertEq(byCorps["FR:I Corps"].modifier, 0, "法军 0 档修正 0")
assertEq(report.unmatched.units, 1, "俄军那个无归属营报成「归不到士气轨」")
assertEq(report.unmatched.noCorps, 1, "无归属（没有 corps 字段）单列")
assertEq(report.unmatched.offTrack, 0, "没有「有 corps 但不在轨表」的")

-- 老近卫掉到 2 档（5-6 营）时，其它法军编队等级 +2 → I Corps 0+2 = 2 → 修正 -3。
local heavy = { FR = { ["I Corps"] = { destroyed = 3, pgd = 0 },
                       ["Vielle Garde"] = { destroyed = 5, pgd = 0 } } }
local report2 = moralePanel.report(tracks, heavy, nil)
assertEq(report2.ok, true, "老近卫掉档后仍可查")
local rows2 = {}
for _, row in ipairs(report2.rows) do rows2[row.side .. ":" .. row.corps] = row end
assertEq(rows2["FR:Vielle Garde"].level, 2, "老近卫 5 营落 5-6 → 等级 2")
assertEq(rows2["FR:I Corps"].level, 2, "I Corps 基础 0 + 老近卫 2 = 2")
assertEq(rows2["FR:I Corps"].old_guard_bonus, 2, "加算量写进结果")
assertEq(rows2["FR:I Corps"].modifier, -3, "2 档 → 修正 -3")

-- ③ 手调：按方隔离（法俄都有 III Corps）、已损与 PGD 分开记、负值按 0 兜底。
local board3 = { units = {
        fr3 = { id = "fr3", side = "FR", kind = "步兵", name = "法第 3 军某营", corps = "III Corps", beq = 1 },
        ru3 = { id = "ru3", side = "RU", kind = "步兵", name = "俄第 3 军某营", corps = "III Corps", beq = 1 },
    }, instances = {
        { unitId = "fr3", base = 6, strength = 0, guid = "h1" },
        { unitId = "ru3", base = 6, strength = 6, guid = "h2" },
    } }
local counts3 = moralePanel.countFromBoard(board3, nil)
local manual = { ["FR:III Corps"] = { destroyed = 13, pgd = 2 } }
local report3 = moralePanel.report(tracks, counts3.counts, { manual = manual })
local rows3 = {}
for _, row in ipairs(report3.rows) do rows3[row.side .. ":" .. row.corps] = row end
assertEq(rows3["FR:III Corps"].board_destroyed, 1, "法 III 盘面消灭 1 营")
assertEq(rows3["FR:III Corps"].manual_destroyed, 13, "手调已损 +13 单独记")
assertEq(rows3["FR:III Corps"].manual_pgd, 2, "手调 PGD +2 单独记")
assertEq(rows3["FR:III Corps"].count, 1 + 13 + 2, "合计 = 盘面 1 + 已损 13 + PGD 2")
assertEq(rows3["RU:III Corps"].count, 0, "俄 III 不受法 III 手调影响（按方隔离）")
-- 1+13+2 = 16，法 III 轨 0-5/6-11/12-17/18+ → 2 档、修正 -3。
assertEq(rows3["FR:III Corps"].level, 2, "16 营落 12-17 → 2 档")
assertEq(rows3["FR:III Corps"].modifier, -3, "2 档 → 修正 -3")
local negative = moralePanel.report(tracks, counts3.counts, { manual = { ["FR:III Corps"] = { destroyed = -99 } } })
for _, row in ipairs(negative.rows) do
    if row.corps == "III Corps" and row.side == "FR" then
        assertEq(row.count, 0, "手调扣过头按 0 算")
    end
end

-- ④ 面板：阶段条有入口；汇总屏只报数字，手调走「法军手调 → 军名 → ±1」三级，每屏装得下。
local function newRuntime()
    local rt = { xml = {}, shown = {}, logs = {}, input = nil }
    function rt.setXml(xml) rt.xml[#rt.xml + 1] = xml return { ok = true } end
    function rt.show(id) rt.shown[#rt.shown + 1] = id return { ok = true } end
    function rt.hide(id) return { ok = true } end
    function rt.broadcast(text) rt.logs[#rt.logs + 1] = text end
    function rt.getInputValue() return rt.input end
    rt.hosts = { Blue = true }
    function rt.isHost(color) return rt.hosts[color] == true end
    rt.lastXml = function() return rt.xml[#rt.xml] end
    return rt
end

local function findButton(asm, value)
    for id, code in pairs(asm.buttonData or {}) do
        if code == value then return id end
    end
    return nil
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
local moraleId = findButton(asm, "mor|open")
assertTruthy(moraleId ~= nil, "阶段条给「军士气（20.3）」按钮")
assertEq(asm:onButtonClick("Blue", "军士气（20.3）", moraleId).ok, true, "军士气页可打开")

-- 汇总屏：15 个军只列数字，不该堆出几十个按钮。
local overview = asm:moraleResult()
assertTruthy(rt.lastXml():find("军士气等级（通规 20.3）", 1, true) ~= nil, "军士气页标题")
assertTruthy(rt.lastXml():find("I Corps", 1, true) ~= nil, "汇总列出编队")
assertTruthy(rt.lastXml():find("另有 1 个没有编队归属", 1, true) ~= nil, "无归属的营报数")
assertTruthy(#overview.buttons <= 6, "汇总屏按钮不超过 6 个")
assertTruthy(overview.panel_height <= 900, "汇总屏装得下（≤900）")

-- 二级：法军列表。
assertEq(asm:onButtonClick("Blue", "法军手调", findButton(asm, "mor|pick:FR")).ok, true, "进法军列表")
assertEq(asm.moraleScreen, "FR", "屏在法军列表")
assertTruthy(asm:moraleResult().panel_height <= 900, "法军列表装得下")

-- 三级：单军手调，PGD 不再混进「消灭」。
local corpsId = findButton(asm, "mor|corps:FR:I Corps")
assertTruthy(corpsId ~= nil, "每军一个进入按钮")
assertEq(asm:onButtonClick("Blue", "I Corps", corpsId).ok, true, "进 I Corps")
assertEq(asm.moraleScreen, "FR:I Corps", "屏在单军")
local plusId = findButton(asm, "mor|plus:FR:I Corps")
assertTruthy(plusId ~= nil, "单军给「已损 +1」按钮")
assertEq(asm:onButtonClick("Blue", "已损 +1", plusId).ok, true, "手调可点")
assertEq(asm.moraleManual["FR:I Corps"].destroyed, 1, "已损手调记 1")
assertEq(asm.moraleManual["FR:I Corps"].pgd, 0, "已损不动 PGD")
assertTruthy(rt.lastXml():find("已损 +1", 1, true) ~= nil, "面板跟着走")

local pgdId = findButton(asm, "mor|pgd:FR:I Corps")
assertTruthy(pgdId ~= nil, "单军给「PGD +1」按钮")
assertEq(asm:onButtonClick("Blue", "PGD +1", pgdId).ok, true, "PGD 手加可点")
assertEq(asm.moraleManual["FR:I Corps"].destroyed, 1, "PGD 手加不改「已损」")
assertEq(asm.moraleManual["FR:I Corps"].pgd, 1, "PGD 手加记 1")
local single = asm:moraleResult()
assertTruthy(single.panel_height <= 900, "单军屏装得下")

-- 返回一层层退，最后回阶段条。
assertEq(asm:onButtonClick("Blue", "返回", findButton(asm, "mor|pick:FR")).ok, true, "回法军列表")
assertEq(asm.moraleScreen, "FR", "退到法军列表")
assertEq(asm:onButtonClick("Blue", "返回汇总", findButton(asm, "mor|overview")).ok, true, "回汇总")
assertEq(asm.moraleScreen, "overview", "退到汇总")
assertEq(asm:onButtonClick("Blue", "返回阶段条", findButton(asm, "mor|<")).ok, true, "回阶段条")
assertEq(asm.moraleOpen, nil, "退出军士气屏")

-- 非 host 不能把某军手调归零（破坏性操作）；host 可以。
asm:onButtonClick("Blue", "军士气（20.3）", findButton(asm, "mor|open"))
asm:onButtonClick("Blue", "法军手调", findButton(asm, "mor|pick:FR"))
asm:onButtonClick("Blue", "I Corps", findButton(asm, "mor|corps:FR:I Corps"))
local clearId = findButton(asm, "mor|clearcorps:FR:I Corps")
assertTruthy(clearId ~= nil, "单军给「本军手调归零」按钮")
local denied = asm:onButtonClick("Red", "本军手调归零（管理员）", clearId)
assertEq(denied.ok, false, "非管理员不能清零")
assertEq(asm.moraleManual["FR:I Corps"].destroyed, 1, "拒绝后手调值不动")
assertEq(asm:onButtonClick("Blue", "本军手调归零（管理员）", clearId).ok, true, "管理员可清零该军")
assertEq(asm.moraleManual["FR:I Corps"], nil, "该军手调已清")

-- ⑤ 存档往返：手调值（嵌套）随档恢复；盘面快照不存（每次打开重算）。
asm:onButtonClick("Blue", "已损 +1", findButton(asm, "mor|plus:FR:I Corps"))
local saved = asm:snapshot()
assertEq(saved.moraleManual["FR:I Corps"].destroyed, 1, "手调值进档")
local rt2 = newRuntime()
local asm2 = assembly.new({
    session = session, panel = panel, runtime = rt2,
    turnFlow = turnFlow, turnModule = command, turnState = state,
    moralePanel = moralePanel, moraleTracks = tracks,
})
asm2.rosterState = board
asm2.adapter = { ruleUnits = ruleUnits }
assertEq(asm2:onLoad(saved).ok, true, "读档成功")
assertEq(asm2.moraleManual["FR:I Corps"].destroyed, 1, "读档后手调值恢复")
assertEq(asm2.moraleManual["FR:I Corps"].pgd, 0, "读档后 PGD 一格还在")
local legacy = assembly.new({ session = session, panel = panel, runtime = newRuntime(),
    moralePanel = moralePanel, moraleTracks = tracks })
assertEq(type(legacy.moraleManual), "table", "旧档缺这一段从空表起")
local legacyData = {}
for k, v in pairs(saved) do legacyData[k] = v end
legacyData.moraleManual = { ["I Corps"] = 3 }
assertEq(legacy:onLoad(legacyData).ok, true, "旧格式手调键不炸")
assertEq(legacy.moraleManual["I Corps"], nil, "没有阵营前缀的旧键直接丢，不串到对面")

print("MORALE_PANEL_OK")