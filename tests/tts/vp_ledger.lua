-- 胜利点数台账（专规 7.0–7.2）：权重折算、净差方向、剧本胜利条件表查档、面板计分页与存档往返。
local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")
local assembly = dofile("tts/assembly.lua")
local command = dofile("core/an_xxx/rules/command.lua")
local turnFlow = dofile("tts/turn_flow.lua")
local vpLedger = dofile("tts/vp_ledger.lua")
local victory = dofile("titles/moscowa/rules/victory.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

-- ① 7.1 权重：步兵 1 / 骑兵 2 / 炮兵 2 / 哥萨克 1 / 民兵 1/2 / 法军近卫骑兵 3 / 法军老年近卫军 3。
local ledger = vpLedger.new()
assertEq(vpLedger.addLoss(ledger, "RU", "infantry", 10).weighted, 10, "10 步兵点 = 本栏加权 10")
assertEq(vpLedger.addLoss(ledger, "RU", "cavalry", 5).weighted, 10, "5 骑兵点按 2 倍 = 本栏加权 10")
assertEq(vpLedger.addLoss(ledger, "RU", "artillery", 2).weighted, 4, "2 炮兵点按 2 倍 = 本栏加权 4")
assertEq(vpLedger.addLoss(ledger, "RU", "cossack", 3).weighted, 3, "哥萨克按 1 倍")
assertEq(vpLedger.addLoss(ledger, "RU", "militia", 4).weighted, 2, "民兵 4 点按 1/2 = 本栏加权 2")
assertEq(vpLedger.lossPoints(ledger, "RU"), 29, "俄军自身损失加权合计 29")

-- ② 7.0：法军 VP = 俄军损失加权/10 + 法军控制地点；净差 = 法军 − 俄军。
local fr, enemyLoss, loc = vpLedger.awarded(ledger, "FR")
assertEq(enemyLoss, 29, "法军得分来自俄军损失")
assertEq(fr, 2.9, "29/10 = 2.9")
vpLedger.addLocation(ledger, "FR", 7)
local fr2 = vpLedger.awarded(ledger, "FR")
assertEq(fr2, 9.9, "加 7 点地点 = 9.9")
vpLedger.addLoss(ledger, "FR", "old_guard", 2)
assertEq(vpLedger.lossPoints(ledger, "FR"), 6, "法军老近卫 2 点按 3 倍 = 加权 6")
local net, a, b = vpLedger.net(ledger)
assertEq(a, 9.9, "法军 VP 9.9")
assertEq(b, 0.6, "俄军 VP = 6/10 = 0.6")
assertEq(net, 9.3, "净差 9.3")

-- ③ 非法输入不记账：0、负数、非数字、未知栏都拒绝。
local fresh = vpLedger.new()
assertEq(vpLedger.addLoss(fresh, "FR", "infantry", 0).ok, false, "0 点不记")
assertEq(vpLedger.addLoss(fresh, "FR", "infantry", -3).ok, false, "负数不记")
assertEq(vpLedger.addLoss(fresh, "FR", "infantry", "abc").ok, false, "非数字不记")
assertEq(vpLedger.addLoss(fresh, "FR", "dragon", 3).ok, false, "未知栏不记")
assertEq(vpLedger.addLoss(fresh, "XX", "infantry", 3).ok, false, "未知方不记")
assertEq(vpLedger.lossPoints(fresh, "FR"), 0, "拒绝后仍是 0")

-- ④ 剧本胜利条件表：8.2 / 9.2 两列 / 11.2 重叠 / 13.3 借用 9.2 右列。
assertEq(victory.grade("moscowa-schevardino", 5).label, "平局", "8.2 平局 0-5")
assertEq(victory.grade("moscowa-schevardino", 12).label, "法军决定性胜利", "8.2 12+")
assertEq(victory.grade("moscowa-schevardino", -6).label, "俄军决定性胜利", "8.2 -6")
assertEq(victory.grade("moscowa-borodino", 25).label, "平局", "9.2 右列 25")
assertEq(victory.grade("moscowa-borodino", 26).label, "法军战术胜利", "9.2 右列 26")
assertEq(victory.grade("moscowa-borodino", -5).label, "俄军战术胜利", "9.2 右列 -5")
assertEq(victory.grade("moscowa-borodino-from-schevardino", -5).label, "俄军胜利", "9.2 左列 -5")
assertEq(victory.grade("moscowa-borodino-from-schevardino", 34).label, "法军战术胜利", "9.2 左列 34")
assertEq(victory.grade("moscowa-fleches", 12).label, "法军战术胜利", "10.2 12")
assertEq(victory.grade("moscowa-utitsa", 13).label, "法军决定性胜利", "12.2.2 13")
assertEq(victory.grade("moscowa-barclay", 51).label, "法军决定性胜利", "13.3 用 9.2 右列")
local overlap = victory.grade("moscowa-great-redoubt", 1)
assertEq(overlap.label, "俄军战术胜利", "11.2 重叠值按原文顺序先命中俄军战术胜利")
assertTruthy(overlap.overlap ~= nil, "11.2 重叠登记在案")
assertEq(victory.grade("moscowa-unknown", 3), nil, "未知剧本不套表")
assertEq(#victory.audit(), 0, "胜利条件表自检无问题")

-- ⑤ 面板：阶段条上有「计分（7.0）」，点开是总览，记损失后净差随之变化。
local function newRuntime()
    local rt = { xml = {}, shown = {}, logs = {}, input = nil }
    function rt.setXml(xml)
        rt.xml[#rt.xml + 1] = xml
        return { ok = true }
    end
    function rt.show(id)
        rt.shown[#rt.shown + 1] = id
        return { ok = true }
    end
    function rt.hide(id)
        return { ok = true }
    end
    function rt.broadcast(text)
        rt.logs[#rt.logs + 1] = text
    end
    function rt.getInputValue()
        return rt.input
    end
    rt.lastXml = function()
        return rt.xml[#rt.xml]
    end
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
    vpLedger = vpLedger, victory = victory,
    sideColors = { FR = "Blue", RU = "Red" },
})
local shown = asm:showPhase()
assertEq(shown.ok, true, "阶段条显示")
local vpId = nil
for id, code in pairs(asm.buttonData) do
    if code == "vp|open" then vpId = id end
end
assertTruthy(vpId ~= nil, "阶段条给「计分（7.0）」按钮")

local opened = asm:onButtonClick("Blue", "计分（7.0）", vpId)
assertEq(opened.ok, true, "计分页可打开")
assertTruthy(rt.lastXml():find("胜利点数（专规 7.0）", 1, true) ~= nil, "计分页标题")
assertTruthy(rt.lastXml():find("净差 0", 1, true) ~= nil, "空台账净差 0")

-- 记俄军步兵损失 30 点 → 法军 VP 3.0，净差 3
local lossId = nil
for id, code in pairs(asm.buttonData) do
    if code == "vp|loss:RU" then lossId = id end
end
assertTruthy(lossId ~= nil, "总览给「俄军记损失」按钮")
assertEq(asm:onButtonClick("Red", "俄军记损失", lossId).ok, true, "进入俄军损失子屏")
assertTruthy(rt.lastXml():find("俄军损失（专规 7.1）", 1, true) ~= nil, "损失子屏标题")
assertTruthy(rt.lastXml():find("哥萨克", 1, true) ~= nil, "七栏都在")
local infId = nil
for id, code in pairs(asm.buttonData) do
    if code == "vp|loss:RU:infantry" then infId = id end
end
assertTruthy(infId ~= nil, "步兵栏按钮")
rt.input = "30"
assertEq(asm:onButtonClick("Red", "步兵 ＋", infId).ok, true, "记 30 点步兵损失")
assertEq(asm.vp.RU.half.infantry, 60, "俄军步兵栏 60 半点 = 加权 30")
local netAfter = vpLedger.net(asm.vp)
assertEq(netAfter, 3, "净差变 3（法军领先）")

-- 地点：法军记 5 点 → 净差 8，落在 9.2 右列平局 5-25
local locId = nil
for id, code in pairs(asm.buttonData) do
    if code == "vp|back" then locId = id end
end
assertEq(asm:onButtonClick("Blue", "返回计分总览", locId).ok, true, "回到总览")
local locOpen = nil
for id, code in pairs(asm.buttonData) do
    if code == "vp|loc:FR" then locOpen = id end
end
assertEq(asm:onButtonClick("Blue", "法军地点＋", locOpen).ok, true, "进入法军地点子屏")
local locAdd = nil
for id, code in pairs(asm.buttonData) do
    if code == "vp|locadd:FR" then locAdd = id end
end
rt.input = "5"
assertEq(asm:onButtonClick("Blue", "记入地点点数", locAdd).ok, true, "记 5 点地点")
local netLoc = vpLedger.net(asm.vp)
assertEq(netLoc, 8, "净差 8")
-- 回总览看档位：8 落在 9.2 右列「平局 5 至 25」
for id, code in pairs(asm.buttonData) do
    if code == "vp|back" then locId = id end
end
asm:onButtonClick("Blue", "返回计分总览", locId)
local overview = rt.lastXml()
assertTruthy(overview:find("净差 8", 1, true) ~= nil, "总览写净差 8")
assertTruthy(overview:find("平局", 1, true) ~= nil, "总览给档位")
assertTruthy(overview:find("9.2", 1, true) ~= nil, "档位带条号")

-- ⑥ 清零只给管理员；非 host 拒绝且账面不动。
local clearId = nil
for id, code in pairs(asm.buttonData) do
    if code == "vp|clear" then clearId = id end
end
assertTruthy(clearId ~= nil, "总览给清零按钮")
assertEq(asm:onButtonClick("Red", "清零（管理员）", clearId).ok, false, "非 host 不能清零")
assertEq(vpLedger.net(asm.vp), 8, "拒绝后账面不变")
asm.isHostPlayer = function() return true end
assertEq(asm:onButtonClick("Red", "清零（管理员）", clearId).ok, true, "host 可清零")
assertEq(vpLedger.net(asm.vp), 0, "清零后净差 0")

-- ⑦ 存档往返：记分进档，读档回来一致；旧档没有 vp 段就从空台账起。
vpLedger.addLoss(asm.vp, "FR", "cavalry", 10)
vpLedger.addLocation(asm.vp, "RU", 4)
local before = vpLedger.net(asm.vp)
local saved = asm:onSave()
assertTruthy(type(saved) == "string" and #saved > 0, "存档非空")
local rt2 = newRuntime()
local asm2 = assembly.new({
    session = session, panel = panel, runtime = rt2,
    turnFlow = turnFlow, turnModule = command, turnState = state,
    vpLedger = vpLedger, victory = victory,
})
local loaded = asm2:onLoad(saved)
assertEq(loaded.ok, true, "读档成功")
assertEq(vpLedger.net(asm2.vp), before, "净差随档恢复")
assertEq(asm2.vp.FR.half.cavalry, 40, "法军骑兵 10 点按 2 倍 = 40 半点（加权 20）")

local legacy = assembly.new({ session = session, panel = panel, runtime = newRuntime(),
    vpLedger = vpLedger, victory = victory })
assertEq(vpLedger.net(legacy.vp), 0, "空台账净差 0")
assertEq(vpLedger.net(vpLedger.normalize(nil)), 0, "旧档缺 vp 段 → 空台账，不猜")

print("  vp_ledger: ok")