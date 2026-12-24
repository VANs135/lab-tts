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
        turnState = opts.turnState,
    })
    return self, rt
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

print("  turn_panel: ok")