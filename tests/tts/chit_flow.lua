-- 抽取杯（通规 5.3.11 / 8.9）：从「MU判定袋」抽签决定机动节里能做什么。
-- 物件名 → 签的映射按图包实物：领袖 / 重新集结 / 火炮 / 援军；MU 副本名字是编号，按"自由 MU"处理。
local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")
local assembly = dofile("tts/assembly.lua")
local command = dofile("core/an_xxx/rules/command.lua")
local turnFlow = dofile("tts/turn_flow.lua")
local chitFlow = dofile("tts/chit_flow.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

-- ① 物件名 → 签。四张签用图包里的真名，MU 副本不许被当成签。
assertEq(chitFlow.signOf("领袖"), "leader", "领袖 → 指挥官签")
assertEq(chitFlow.signOf("重新集结"), "reorganization", "重新集结 → 重组签")
assertEq(chitFlow.signOf("火炮"), "artillery", "火炮 → 炮兵签")
assertEq(chitFlow.signOf("援军"), "reinforcement", "援军 → 增援签")
assertEq(chitFlow.signOf("法军领袖"), "leader", "带前缀也认")
assertEq(chitFlow.signOf("1"), nil, "MU 副本是编号，不是签")
assertEq(chitFlow.signOf(nil), nil, "没有名字就不是签")
assertEq(chitFlow.isCup("MU判定袋"), true, "MU判定袋是抽取杯")
assertEq(chitFlow.isCup("法军MU标记"), false, "MU 标记袋不是抽取杯")

-- ② 闸门纯逻辑：每张签只放行原文给的那件事，抽到 MU 时不裁决。
local function gate(sign, mu, kind, phase)
    return chitFlow.gate({ chit = { sign = sign, mu = mu }, phase = phase or "movement" }, kind)
end
assertEq(gate("artillery", false, "fire").ok, true, "炮兵签放行射击（8.9.3，就在机动节里）")
assertEq(gate("artillery", false, "move").reason, "action_chit_restricts_action", "炮兵签不许移动")
assertEq(gate("leader", false, "move").ok, true, "指挥官签放行移动（8.9.1）")
assertEq(gate("leader", false, "assault").ok, false, "指挥官签不许突击")
assertEq(gate("reorganization", false, "move").ok, true, "重组签放行移动（8.9.2）")
assertEq(gate("reorganization", false, "assault").ok, false, "重组签不许突击（8.9.2.1）")
assertEq(gate("reinforcement", false, "move").ok, true, "增援签放行进场移动（8.9.4）")
assertEq(gate("reinforcement", false, "fire").ok, false, "增援签不许射击")
assertEq(gate(nil, true, "assault"), nil, "抽到 MU 时本签不裁决（8.4 归玩家）")
assertEq(gate("artillery", false, "move", "fire"), nil, "别的阶段残留的签不裁决")
assertEq(chitFlow.gate({ chit = { sign = "artillery", done = true }, phase = "movement" }, "move"), nil,
    "签做完就不再拦")

-- ③ 面板：抽出签 → 状态与闸门 → 完成 → 抽 MU → 存档往返。
local function newRuntime()
    local rt = { xml = {}, shown = {}, logs = {} }
    function rt.setXml(xml) rt.xml[#rt.xml + 1] = xml return { ok = true } end
    function rt.show(id) rt.shown[#rt.shown + 1] = id return { ok = true } end
    function rt.hide() return { ok = true } end
    function rt.broadcast(text) rt.logs[#rt.logs + 1] = text end
    function rt.getInputValue() return nil end
    rt.lastXml = function() return rt.xml[#rt.xml] end
    return rt
end

local function newAssembly(opts)
    opts = opts or {}
    local rt = opts.runtime or newRuntime()
    local self = assembly.new({
        session = session, panel = panel, runtime = rt,
        turnFlow = turnFlow, turnModule = command, turnState = opts.turnState,
        chitFlow = chitFlow,
        playerSides = { Blue = "FR", Red = "RU" },
    })
    return self, rt
end

local state = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
assertTruthy(state, "turn state")
state.setup = false
state.phase = "movement"
local asm, rt = newAssembly({ turnState = state })

local cup = { getName = function() return "MU判定袋" end }
local function piece(name, holder)
    return { getName = function() return name end, held_by_color = holder }
end

-- 抽到炮兵签：只许射击，且射击不能被阶段机（机动节）挡住。
local drawn = asm:onObjectLeftContainer(cup, piece("火炮", "Blue"))
assertTruthy(drawn and drawn.ok, "抽取事件被接住")
assertEq(drawn.chit.sign, "artillery", "识别为炮兵签")
assertEq(drawn.chit.side, "FR", "抽出方按 held_by_color 映射为法军")
assertEq(asm.chitState.sign, "artillery", "状态记下当前签")
assertEq(asm:_phaseGate("fire"), nil, "炮兵签期间射击放行（不再被机动节拦）")
assertEq(asm:_phaseGate("move").reason, "action_chit_restricts_action", "炮兵签期间移动被拒")
asm:showPhase()
assertTruthy(rt.lastXml():find("炮兵签", 1, true), "阶段条写上当前签")
local finishId
for id, encoded in pairs(asm.buttonData) do
    if encoded == "chit|finish" then finishId = id end
end
assertTruthy(finishId, "面板给出「该签完成」按钮")
local finish = asm:onButtonClick("Blue", "该签完成，抽下一张", finishId)
assertTruthy(finish and finish.ok, "该签完成按钮可点")
assertEq(asm.chitState, nil, "完成后回到等待抽签")
assertEq(asm:_phaseGate("move"), nil, "签结算后移动放开")
assertTruthy(asm:_phaseGate("fire") ~= nil, "签结算后射击回到阶段机（机动节不许射击）")

-- 抽出时颜色推不出来：阶段条让玩家补点先动方，且只许点自己那一方。
asm:onObjectLeftContainer(cup, piece("火炮", nil))
assertEq(asm.chitState.side, nil, "颜色推不出来就没有先动方")
asm:showPhase()
local sideId
for id, encoded in pairs(asm.buttonData) do
    if encoded == "chit|side:RU" then sideId = id end
end
assertTruthy(sideId, "面板给出补选先动方的按钮")
assertEq(asm:onButtonClick("Blue", "俄军先动", sideId).ok, false, "法军玩家不能替俄军认领先动")
assertEq(asm:onButtonClick("Red", "俄军先动", sideId).ok, true, "俄军玩家可以认领先动")
assertEq(asm.chitState.side, "RU", "先动方补记成功")
asm.chitState = nil

-- 不是抽取杯的袋子（MU 标记袋）不算抽签。
assertEq(asm:onObjectLeftContainer({ getName = function() return "法军MU标记" end }, piece("1", "Blue")), nil,
    "别的袋子不触发抽签")

-- 抽到 MU：不裁决动作，成员由玩家按 8.4 自己挑。
local muDrawn = asm:onObjectLeftContainer(cup, piece("1", "Red"))
assertTruthy(muDrawn and muDrawn.chit.mu, "MU 副本按自由 MU 处理")
assertEq(muDrawn.chit.side, "RU", "MU 抽出方识别")
assertEq(asm:_phaseGate("move"), nil, "MU 期间移动照常")
assertTruthy(asm:_phaseGate("fire") ~= nil, "MU 不改变射击的阶段限制")

-- ④ 存档往返：当前签跟着回来，读档后仍在同一张签的闸门里。
local saved = asm:encodeSave()
assertTruthy(type(saved) == "string" and #saved > 0, "save text")
local restored = newAssembly({ turnState = state })
assertEq(restored.chitState, nil, "读档前没有签")
local loaded = restored:onLoad(saved)
assertTruthy(loaded and loaded.ok, "load ok")
assertTruthy(restored.chitState and restored.chitState.mu == true, "读档后仍是那张 MU 签")
assertEq(restored:_phaseGate("move"), nil, "读档后 MU 签照旧")
assertTruthy(restored:finishChit("Red").ok, "读档后可以结算这张签")
assertEq(restored.chitState, nil, "结算后清空")

-- ⑤ 一张签没结算又抽下一张：不拦（物件已经离开袋子），但要说清楚。
asm.chitState = nil
asm:onObjectLeftContainer(cup, piece("领袖", "Blue"))
local second = asm:onObjectLeftContainer(cup, piece("援军", "Blue"))
assertEq(second.chit.sign, "reinforcement", "按新签处理")
assertTruthy(second.previous ~= nil, "提示上一张还没结算")

print("  chit_flow: ok")