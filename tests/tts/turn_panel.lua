-- 阶段条与回合状态存档：面板显示、按钮点击、存读档往返。
local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")
local assembly = dofile("tts/assembly.lua")
local command = dofile("core/an_xxx/rules/command.lua")
local turnFlow = dofile("tts/turn_flow.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

local function newRuntime()
    local rt = { xml = {}, shown = {}, hidden = {}, logs = {} }
    function rt.setXml(xml)
        rt.xml[#rt.xml + 1] = xml
        return { ok = true }
    end
    function rt.show(id)
        rt.shown[#rt.shown + 1] = id
        return { ok = true }
    end
    function rt.hide(id)
        rt.hidden[#rt.hidden + 1] = id
        return { ok = true }
    end
    function rt.broadcast(text)
        rt.logs[#rt.logs + 1] = text
    end
    function rt.getInputValue()
        return nil
    end
    rt.lastXml = function()
        return rt.xml[#rt.xml]
    end
    return rt
end

local function newAssembly(opts)
    opts = opts or {}
    local rt = opts.runtime or newRuntime()
    local self = assembly.new({
        session = session,
        panel = panel,
        runtime = rt,
        turnFlow = opts.turnFlow,
        turnModule = opts.turnModule,
        movementAllowance = dofile("core/an_xxx/rules/formation.lua").movementAllowance,
        turnState = opts.turnState,
        sideColors = opts.sideColors,
    })
    return self, rt
end

do
    local t = turnFlow.new(command, { sides = { "FR", "RU" }, last_turn = 2 })
    local a = newAssembly({turnFlow=turnFlow, turnModule=command, turnState=t})
    a.isHostPlayer = function() return true end
    a.units = {
        foot={printed_movement=7, remaining_mp=6, state="good", first_fire_used=true},
        horse={mp=14, remaining_mp=3, state="good"},
        broken={mp=7, remaining_mp=1, state="disorder"},
        spent={mp=14, remaining_mp=1, readiness="exhausted"},
        gone={mp=7, remaining_mp=0, removed=true},
    }
    assert(a:advancePhase("FR").ok and a.units.foot.remaining_mp==6)
    assert(a:setPhase("FR","turn_end").ok and a.units.horse.remaining_mp==3)
    assert(a:advancePhase("FR").ok and t.turn==2)
    assert(a.units.foot.remaining_mp==7 and a.units.foot.first_fire_used)
    assert(a.units.horse.remaining_mp==14 and a.units.broken.remaining_mp==4)
    assert(a.units.spent.remaining_mp==1 and a.units.gone.remaining_mp==0)
    a.units.foot.remaining_mp=2
    assert(a:setPhase("FR","turn_end").ok and a:advancePhase("FR").ok)
    assert(t.turn==2 and a.units.foot.remaining_mp==2)
end

-- ① 没启用回合流程时，阶段条不出现（旧行为不变）。
local plain, plainRt = newAssembly({})
local plainShown = plain:showPhase()
assertEq(plainShown.noop, true, "no turn state -> noop")
assertEq(#plainRt.xml, 0, "no turn state -> no UI write")

-- ② 初设阶段：阶段条显示"初设（未开局）"，按钮是"开始第 1 回合"。
local state = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
assertTruthy(state, "turn state")
local asm, rt = newAssembly({ turnFlow = turnFlow, turnModule = command, turnState = state })
local shown = asm:showPhase()
assertEq(shown.ok, true, "phase bar shown")
assertEq(shown.noop, nil, "phase bar is not a noop")
local xml = rt.lastXml()
assertTruthy(xml:find("初设（未开局）", 1, true), "xml shows setup label")
assertTruthy(xml:find("开始第 1 回合", 1, true), "xml shows start button")
assertTruthy(not xml:find("行动 turn", 1, true), "status bar is not titled as an action")
assertEq(asm.buttonData["labBtn1"], "turn|advance", "button encodes phase advance")

-- ③ 点按钮：TTS 传回的是标签 + button id，要能还原成 turn|advance。
local clicked = asm:onButtonClick("FR", "开始第 1 回合", "labBtn1")
assertEq(clicked.ok, true, "click advances phase")
assertEq(state.setup, false, "click leaves setup")
assertEq(state.phase, "command", "click enters command")
assertEq(state.turn, 1, "still turn 1")
assertTruthy(rt.lastXml():find("第 1 回合 · 指挥阶段", 1, true), "xml updates to turn 1 command")

-- ④ 阶段闸门接到盘面动作：指挥阶段不许移动。
local gate = asm:_phaseGate("move")
assertTruthy(gate ~= nil, "phase gate blocks move in command")
assertEq(gate.reason, "phase_gate", "gate reason")
assertEq(gate.need_name, "机动阶段", "gate names movement")

local toMove = asm:advancePhase("FR")
assertEq(toMove.ok, true, "advance to movement ok")
assertEq(state.phase, "movement", "advanced to movement")
assertEq(asm:_phaseGate("move"), nil, "movement allows move")
assertTruthy(asm:_phaseGate("fire") ~= nil, "movement blocks fire")
assertTruthy(rt.lastXml():find("机动阶段", 1, true), "xml shows movement")

-- ⑤ 存档往返：turn/phase 与面板 XML、按钮编码都要回来。
local saved = asm:encodeSave()
assertTruthy(type(saved) == "string" and #saved > 0, "save text")
local restored, restoreRt = newAssembly({ turnFlow = turnFlow, turnModule = command })
local loaded = restored:onLoad(saved)
assertEq(loaded.ok, true, "load ok")
assertEq(loaded.turn.turn, 1, "turn restored")
assertEq(loaded.turn.phase, "movement", "phase restored")
assertEq(restored.turnState.phase, "movement", "runtime turn state restored")
assertTruthy(restoreRt.lastXml() and restoreRt.lastXml():find("机动阶段", 1, true),
    "panel xml restored after load")
assertEq(restored.buttonData["labBtn1"], "turn|advance", "button data restored after load")

-- ⑥ 读档后的面板按钮还能点（编码在 buttonData 里）。
local advanceAfterLoad = restored:onButtonClick("FR", "推进到火力战阶段", "labBtn1")
assertEq(advanceAfterLoad.ok, true, "button works after load")
assertEq(restored.turnState.phase, "fire", "phase advanced after load")

-- ⑦ 旧存档（没有 turn 段）读档后不启用闸门，也不报错。
local legacy = { format = assembly.FORMAT, version = assembly.SAVE_VERSION, units = {}, markers = {},
    rolls = {}, log = {}, seq = 0, undoStack = {}, fireHistory = {}, ruleReceipts = {}, assignedColors = {} }
local legacyAsm = newAssembly({ turnFlow = turnFlow, turnModule = command })
local legacyLoaded = legacyAsm:onLoad(legacy)
assertEq(legacyLoaded.ok, true, "legacy save loads")
assertEq(legacyAsm.turnState, nil, "legacy save keeps turn disabled")
assertEq(legacyAsm:_phaseGate("move"), nil, "legacy save does not gate")

-- ⑧ 阶段条的 notes 要全部显示：最后一回合也要能看到时间（原来只取第一条塞进标题）。
local lastState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
assertTruthy(lastState, "last-turn state")
lastState.setup = false
lastState.phase = "movement"
lastState.last_turn = lastState.turn
-- 时间字段来自剧本配置（没有配置就不显示，见 phaseResult 里的 info.hour 判空），这里给一份。
lastState.hour = 14
lastState.minute = 20
local lastAsm, lastRt = newAssembly({ turnFlow = turnFlow, turnModule = command, turnState = lastState })
lastAsm:showPhase()
local lastXml = lastRt.lastXml()
assertTruthy(lastXml:find("已到最后一回合", 1, true) ~= nil, "notes 显示最后一回合")
assertTruthy(lastXml:find("时间 ", 1, true) ~= nil, "notes 同时显示时间")

-- ⑨ 收起 / 展开：面板变小、按钮换成「展开面板」，展开后回到完整阶段条。
local minId, expandId
for id, code in pairs(lastAsm.buttonData) do
    if code == "turn|min" then minId = id end
end
assertTruthy(minId ~= nil, "阶段条给「收起面板」按钮")
local minRes = lastAsm:onButtonClick("FR", "收起面板", minId)
assertEq(minRes.ok, true, "收起成功")
assertEq(lastAsm.panelMin, true, "记下收起状态")
assertTruthy(lastRt.lastXml():find("展开面板", 1, true) ~= nil, "收起后给「展开面板」")
for id, code in pairs(lastAsm.buttonData) do
    if code == "turn|expand" then expandId = id end
end
assertTruthy(expandId ~= nil, "找得到展开按钮")
lastAsm:onButtonClick("FR", "展开面板", expandId)
assertEq(lastAsm.panelMin, nil, "展开后恢复")
assertTruthy(lastRt.lastXml():find("已到最后一回合", 1, true) ~= nil, "展开后回到完整阶段条")

-- ⑩ 撤销：没有历史时给出原因并播报，面板仍停在阶段条（不能把面板整块吞掉）。
local undoId
for id, code in pairs(lastAsm.buttonData) do
    if code == "turn|undo" then undoId = id end
end
assertTruthy(undoId ~= nil, "阶段条给「撤销上一步」按钮")
local undoRes = lastAsm:onButtonClick("FR", "撤销上一步", undoId)
assertEq(undoRes.ok, false, "没有可撤销动作时拒绝")
assertTruthy(lastRt.logs[#lastRt.logs]:find("撤销失败", 1, true) ~= nil, "撤销失败播报到聊天")
assertTruthy(lastAsm.panelVisible, "撤销失败后面板仍在")

-- ⑪ 长正文不再被裁：面板高度按字数增长（原来正文固定 40 高，规则条号看不到）。
local longBody = "移动力越界：超支 2 MP（剩余 3，拟花 5）· 规则 12.4.1 与 12.6.3 同时适用，请核对地形代价后再移动"
local longRender = panel.render({ kind = "status", title = "回合流程", text = longBody, buttons = {} })
local shortRender = panel.render({ kind = "status", title = "回合流程", text = "短句", buttons = {} })
local longHeight = tonumber(longRender.xml:match('<Panel.-height="(%d+)"'))
local shortHeight = tonumber(shortRender.xml:match('<Panel.-height="(%d+)"'))
assertTruthy(longHeight ~= nil and shortHeight ~= nil, "面板高度可读")
assertTruthy(longHeight > shortHeight, "长正文的面板比短正文高")

-- ⑫ 点「知道了」要把阶段条放回来：否则「推进到下一阶段」按钮再也回不来。
local ackState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
ackState.setup = false
ackState.phase = "movement"
local ackAsm, ackRt = newAssembly({ turnFlow = turnFlow, turnModule = command, turnState = ackState })
local ackAction = session.newAction({ id = "uiAck", step = "settle", side = "FR",
    options = { { id = "ok", label = "好" } } })
ackAction.decision = { option = "ok", rev = 1 }
ackAsm.current = { kind = "action", action = ackAction }
ackAsm.result = session.result(ackAction)
ackAsm.panelVisible = true
ackAsm.buttonData = { labBtn1 = "uiAck|ack:ack" }
local ackClick = ackAsm:onButtonClick("FR", "知道了", "labBtn1")
assertEq(ackClick.ok, true, "知道了可点")
assertEq(ackAsm.current, nil, "动作状态让位")
assertTruthy(ackAsm.panelVisible, "阶段条回来了")
assertTruthy(ackRt.lastXml():find("推进到", 1, true) ~= nil, "面板上重新出现推进按钮")

-- ⑬ 阶段条高度要把 VerticalLayout 的 8px 间距算进去：按钮一多不能把最后一行挤到 padding 下沿。
local function panelHeightOf(xml)
    return tonumber(tostring(xml):match('<Panel.-height="(%d+)"'))
end
local manyNotes = {}
for index = 1, 2 do manyNotes[index] = "note " .. tostring(index) end
local sixButtons = {}
for index = 1, 6 do sixButtons[index] = { value = "turn|advance", label = "按钮" .. tostring(index) } end
local sixRender = panel.render({ kind = "status", title = "回合流程", text = "机动节",
    notes = { "袋里还剩 1 张签" }, buttons = sixButtons })
assertTruthy(panelHeightOf(sixRender.xml) >= 440, "6 按钮 1 note 的面板高度 >= 440")
local fiveRender = panel.render({ kind = "status", title = "回合流程", text = "机动节",
    notes = manyNotes, buttons = {
        sixButtons[1], sixButtons[2], sixButtons[3], sixButtons[4], sixButtons[5] } })
assertTruthy(panelHeightOf(fiveRender.xml) >= 424, "5 按钮 2 notes 的面板高度 >= 424")
assertTruthy(panelHeightOf(fiveRender.xml) > panelHeightOf(sixRender.xml) - 40,
    "note 变多时高度跟着涨")

-- ⑭ 当前行动方（8.9）：抽出签的一方先动，阶段条要写出来并按该方着色；签结算完就不再显示。
local sideState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
sideState.setup = false
sideState.phase = "movement"
local sideAsm, sideRt = newAssembly({ turnFlow = turnFlow, turnModule = command,
    turnState = sideState, sideColors = { FR = "Blue", RU = "Red" } })
sideAsm.chitState = { sign = "artillery", name = "火炮", side = "FR", done = false }
local sideShown = sideAsm:showPhase()
assertEq(sideShown.ok, true, "抽到签后阶段条照常显示")
local sideXml = sideRt.lastXml()
assertTruthy(sideXml:find("当前行动：法军", 1, true) ~= nil, "正文写出当前行动方")
local titleLine = sideXml:match('<Text id="labTitle".-</Text>') or ""
assertTruthy(titleLine:find("#F0E6D0", 1, true) == nil, "阶段条标题按行动方着色")
sideAsm.chitState.done = true
sideAsm:showPhase()
assertTruthy(sideRt.lastXml():find("当前行动", 1, true) == nil, "签结算完不再显示当前行动方")

print("  turn_panel: ok")
