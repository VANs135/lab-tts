-- 射击节（15.5）实机入口：阶段条「射击节（15.5）」→ 指定屏（点算子指定/确认/撤项）→
-- 同时结算 → 逐项掷骰屏（输入框双骰点数）→ 统一结算/取消。界面画在常驻阶段条里，不靠 UI.setXml。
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
    local rt = { xml = {}, shown = {}, logs = {}, input = nil }
    function rt.setXml(xml) rt.xml[#rt.xml + 1] = xml return { ok = true } end
    function rt.show(id) rt.shown[#rt.shown + 1] = id return { ok = true } end
    function rt.hide(id) return { ok = true } end
    function rt.broadcast(text) rt.logs[#rt.logs + 1] = text end
    function rt.getInputValue() return rt.input end
    rt.hosts = { Blue = true }
    function rt.isHost(color) return rt.hosts[color] == true end
    rt.lastXml = function() return rt.xml[#rt.xml] or "" end
    return rt
end

local function findButton(asm, value)
    for id, code in pairs(asm.buttonData or {}) do
        if code == value then return id end
    end
    return nil
end

local function newAsm(phase)
    local state = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20,
        scenario = { id = "moscowa-borodino" } })
    state.setup = false
    state.phase = phase or "fire"
    local rt = newRuntime()
    local asm = assembly.new({
        session = session, panel = panel, runtime = rt,
        turnFlow = turnFlow, turnModule = command, turnState = state,
        sideColors = { FR = "Blue", RU = "Red" },
    })
    asm:showPhase()
    return asm, rt, state
end

-- 假的状态机：只记调用、回放预设结果，形状照 api.fireBoardSummary / firePhaseDispatch。
local function attachFake(asm)
    local fake = {
        calls = {}, summary = {
            open = true, order = { "FR", "RU" },
            sides = {
                FR = { confirmed = false, shots = { { shooter = "000266", target = "026.027" } } },
                RU = { confirmed = true, shots = {} },
            },
            pending = { side = "FR", shooter = "000266" },
        },
        rolled = {},
    }
    asm.fireBoardDispatch = function(cmd, arg, player, input)
        fake.calls[#fake.calls + 1] = { cmd = cmd, arg = arg, player = player, input = input }
        if cmd == "board_summary" then
            return fake.summary
        end
        if cmd == "board_open" or cmd == "board_close" or cmd == "cancel" then
            return { ok = true }
        end
        if cmd == "board_click" then
            if arg == "fire|confirm:FR" then
                fake.summary.sides.FR.confirmed = true
            elseif arg == "fire|confirm:RU" then
                fake.summary.sides.RU.confirmed = false
            end
            return { ok = true }
        end
        if cmd == "board_settle" then
            fake.calls[#fake.calls].settled = true
            return { ok = true, id = "fire-live-1" }
        end
        if cmd == "roll" then
            if tostring(input) ~= "51" then
                return { ok = false, reason = "dice_input_invalid" }
            end
            fake.rolled[#fake.rolled + 1] = arg
            return { ok = true }
        end
        if cmd == "present" then
            return { ok = true, stage = "presented" }
        end
        if cmd == "morale" then
            if tostring(input) ~= "11" then
                return { ok = false, reason = "dice_input_invalid" }
            end
            fake.morale = fake.morale or {}
            fake.morale[#fake.morale + 1] = arg
            return { ok = true }
        end
        return { ok = false, reason = "unknown" }
    end
    return fake
end

local function called(fake, cmd)
    for _, c in ipairs(fake.calls) do
        if c.cmd == cmd then return c end
    end
    return nil
end

-- ① 火力战阶段才有「射击节（15.5）」按钮；别的阶段、或没接 dispatch 都没有。
local asmReady, _ = newAsm("fire")
attachFake(asmReady)
asmReady:showPhase()
local fireBtn = findButton(asmReady, "fire|open")
assertTruthy(fireBtn ~= nil, "接了 fireBoardDispatch 的火力战阶段给「射击节（15.5）」按钮")
local asmMove = newAsm("movement")
attachFake(asmMove)
asmMove:showPhase()
assertEq(findButton(asmMove, "fire|open"), nil, "机动阶段不出射击节按钮")
local asmNoDispatch = newAsm("fire")
assertEq(findButton(asmNoDispatch, "fire|open"), nil, "没接 dispatch 不出射击节按钮")

-- ② 点开：进入指定屏，列出已指定项与待选提示，按钮为双方确认/撤项/关闭。
local asm, rt, state = newAsm("fire")
local fake = attachFake(asm)
asm:showPhase()
local opened = asm:onButtonClick("Blue", "射击节（15.5）", findButton(asm, "fire|open"))
assertEq(opened.ok, true, "射击节可打开")
assertEq(asm.fireBoardOpen, true, "标记指定屏开着")
assertTruthy(called(fake, "board_open") ~= nil, "开屏先调 board_open 建状态机")
local xml = rt.lastXml()
assertTruthy(xml:find("射击节（15.5）", 1, true) ~= nil, "面板显示射击节标题")
assertTruthy(xml:find("000266", 1, true) ~= nil, "列出已指定射手")
assertTruthy(xml:find("026.027", 1, true) ~= nil, "列出目标格")
assertTruthy(findButton(asm, "fire|confirm:FR") ~= nil, "法军给确认按钮")
assertTruthy(findButton(asm, "fire|confirm:RU") ~= nil, "俄军给确认/取消确认按钮")
assertEq(findButton(asm, "fire|settle"), nil, "法军未确认时没有同时结算按钮")

-- ③ 双方确认后才出「同时结算」。确认走 board_click，且只认点击者的本方阵营。
local denied = asm:onButtonClick("Red", "法军确认", findButton(asm, "fire|confirm:FR"))
-- 假状态机不管权限，但真实状态机会按 resolvePlayerSide 拒绝；这里验证点击透传的 value 原样。
assertEq(denied.ok, true, "确认按钮走 dispatch 透传")
assertEq(called(fake, "board_click").arg, "fire|confirm:FR", "确认动作编码原样传到状态机")
-- 上一步假状态机把法军置为已确认：现在应出现结算按钮。
local settleId = findButton(asm, "fire|settle")
assertTruthy(settleId ~= nil, "双方确认后出现「同时结算（15.5）」")

-- ④ 同时结算成功：关指定屏，进入逐项掷骰屏（batch 由 beginTitleFirePhase 建好）。
local settled = asm:onButtonClick("Blue", "同时结算（15.5）", settleId)
assertEq(settled.ok, true, "同时结算成功")
assertEq(asm.fireBoardOpen, nil, "结算后关指定屏")
asm.fireBatch = { stage = "open", id = "fire-live-1",
    declared = { ["000266"] = { side = "FR", target_hex = "026.027", shooter_unit = "000266" } },
    shots = {} }
asm:showPhase()
xml = rt.lastXml()
assertTruthy(xml:find("逐项掷骰", 1, true) ~= nil, "面板显示逐项掷骰屏")
assertTruthy(findButton(asm, "fire|roll:000266") ~= nil, "每个待掷骰射手一个按钮")
assertEq(findButton(asm, "fire|present"), nil, "还没掷骰时没有统一结算按钮")

-- ⑤ 掷骰：输入框不是双骰点数 → 拒绝并给出原因；填 51 → 成功，全部掷完后出「结算本环节」。
rt.input = "xx"
local badRoll = asm:onButtonClick("Blue", "掷骰 000266 → 026.027", findButton(asm, "fire|roll:000266"))
assertEq(badRoll.ok, false, "非法骰点被拒")
assertTruthy(tostring(asm.fireBoardNote):find("dice_input_invalid", 1, true) ~= nil, "记下失败原因")
assertTruthy(rt.lastXml():find("dice_input_invalid", 1, true) ~= nil, "面板显示失败原因")
local lastRoll = fake.calls[#fake.calls]
assertEq(lastRoll.cmd, "roll", "掷骰走 roll 命令")
assertEq(lastRoll.input, "xx", "输入框内容传给状态机")
rt.input = "51"
local goodRoll = asm:onButtonClick("Blue", "掷骰 000266 → 026.027", findButton(asm, "fire|roll:000266"))
assertEq(goodRoll.ok, true, "合法骰点通过")
assertEq(asm.fireBoardNote, nil, "成功后清掉失败提示")
assertEq(fake.rolled[1], "000266", "掷骰的射手 guid 正确")
-- 模拟 fire_flow.attack 记了一条射击：待掷骰清空，出统一结算按钮。
asm.fireBatch.shots = { { id = "000266", request = { shooter_unit = "000266", target_hex = "026.027" }, guids = { "000266" } } }
asm:showPhase()
local presentId = findButton(asm, "fire|present")
assertTruthy(presentId ~= nil, "全部掷骰后出现「结算本环节（伤亡/士气）」")
assertEq(findButton(asm, "fire|roll:000266"), nil, "掷过骰的射手不再列按钮")

-- ⑥ 统一结算：present 成功后把动作面板交给常驻面板（结果原样返回）。
local presented = asm:onButtonClick("Blue", "结算本环节（伤亡/士气）", presentId)
assertEq(presented.ok, true, "统一结算通过")
assertTruthy(called(fake, "present") ~= nil, "统一结算走 present 命令")
-- 模拟 fire_flow.present 把 stage 改成 presented：逐项掷骰屏退场，回阶段条。
asm.fireBatch.stage = "presented"
asm:showPhase()
assertTruthy(rt.lastXml():find("逐项掷骰", 1, true) == nil, "环节进入已落实后不再画掷骰屏")

-- ⑥b 射击后士气检定屏：stage=="applied" 且有未检定必需事件时列按钮，
--     输入框双骰非法被拒；全部检定完回到阶段条。
asm.fireBatch = {
    stage = "applied", id = "fire-live-3",
    expected = {
        ["000300"] = { side = "RU", hex = "026.028" },
        ["000999"] = { side = "RU", hex = "026.029" },
    },
    final = { followups = { morale = {
        { event_id = "ev-1", required = true, check_units = { "000300" } },
        { event_id = "ev-2", required = true, check_units = { "000999" } },
    } } },
    eliminations = { ["000999"] = true },
}
asm.units = { ["000300"] = { side = "RU", unitId = "u1" } }
asm.rosterState = { units = { u1 = { name = "第 3 维斯瓦河团" } } }
rt.input = nil
asm.fireBoardNote = nil
asm:showPhase()
xml = rt.lastXml()
assertTruthy(xml:find("战后士气检定", 1, true) ~= nil, "伤亡落实后面板显示战后士气检定屏")
assertTruthy(xml:find("第 3 维斯瓦河团", 1, true) ~= nil, "士气检定列出受检单位名")
assertTruthy(findButton(asm, "fire|morale:ev-1") ~= nil, "每个未检定事件给一个检定按钮")
assertEq(findButton(asm, "fire|morale:ev-2"), nil, "已消灭单位的事件不再列按钮")
assertEq(findButton(asm, "fire|open"), nil, "士气检定未完成时不显示开新射击节按钮")
rt.input = "xx"
local badMorale = asm:onButtonClick("Red", "检定 第 3 维斯瓦河团", findButton(asm, "fire|morale:ev-1"))
assertEq(badMorale.ok, false, "非法骰点士气检定被拒")
assertTruthy(tostring(asm.fireBoardNote):find("dice_input_invalid", 1, true) ~= nil, "士气检定失败原因写进面板")
local lastMorale = fake.calls[#fake.calls]
assertEq(lastMorale.cmd, "morale", "士气检定走 morale 命令")
assertEq(lastMorale.arg, "ev-1", "事件号原样传给状态机")
assertEq(lastMorale.input, "xx", "输入框内容传给状态机")
rt.input = "11"
local goodMorale = asm:onButtonClick("Red", "检定 第 3 维斯瓦河团", findButton(asm, "fire|morale:ev-1"))
assertEq(goodMorale.ok, true, "合法骰点士气检定通过")
assertEq(asm.fireBoardNote, nil, "成功后清掉失败提示")
assertEq(fake.morale[1], "ev-1", "士气检定事件号正确")
-- 模拟确认面板写入结果：该事件已结算，检定屏退场回阶段条。
asm.fireBatch.moraleSettled = { ["ev-1"] = { event_id = "ev-1", result = {} } }
asm:showPhase()
assertTruthy(rt.lastXml():find("战后士气检定", 1, true) == nil, "全部必需士气检定完成后不再画检定屏")
assertTruthy(findButton(asm, "fire|open") ~= nil, "回阶段条且可重新开射击节")

-- ⑦ 取消：cancel 走状态机并清掉提示，回阶段条。
asm.fireBatch = { stage = "open", id = "fire-live-2",
    declared = { ["000266"] = { side = "FR", target_hex = "026.027", shooter_unit = "000266" } }, shots = {} }
asm:showPhase()
local cancelId = findButton(asm, "fire|cancel")
assertTruthy(cancelId ~= nil, "掷骰屏给取消按钮")
assertEq(asm:onButtonClick("Blue", "取消本环节", cancelId).ok, true, "取消可点")
assertTruthy(called(fake, "cancel") ~= nil, "取消走 cancel 命令")
asm.fireBatch.stage = "cancelled"
asm:showPhase()
assertTruthy(rt.lastXml():find("逐项掷骰", 1, true) == nil, "取消后不再画掷骰屏")

-- ⑧ 结算失败：留在指定屏并显示原因，玩家可改后再点；关闭则退场。
asm:onButtonClick("Blue", "射击节（15.5）", findButton(asm, "fire|open"))
assertEq(asm.fireBoardOpen, true, "重新打开指定屏")
local realDispatch = asm.fireBoardDispatch
asm.fireBoardDispatch = function(cmd, arg, player, input)
    if cmd == "board_settle" then return { ok = false, reason = "title_special_terrain_fire_required" } end
    return realDispatch(cmd, arg, player, input)
end
local failedSettle = asm:onButtonClick("Blue", "同时结算（15.5）", findButton(asm, "fire|settle"))
assertEq(failedSettle.ok, false, "结算未通过报错")
assertEq(asm.fireBoardOpen, true, "失败后留在指定屏")
assertTruthy(asm.fireBoardNote:find("title_special_terrain_fire_required", 1, true) ~= nil, "面板写清失败原因")
local closeId = findButton(asm, "fire|close")
assertTruthy(closeId ~= nil, "指定屏给关闭按钮")
assertEq(asm:onButtonClick("Blue", "关闭射击节", closeId).ok, true, "可关闭指定屏")
assertEq(asm.fireBoardOpen, nil, "关闭后不再画指定屏")

-- ⑨ 阶段检查：非火力战阶段不能开射击节。
local asmM = newAsm("movement")
attachFake(asmM)
local refused = asmM:onButtonClick("Blue", "射击节（15.5）", "dummy")
assertEq(refused.ok, false, "机动阶段不能开射击节")

print("FIRE_PHASE_ENTRY_OK")