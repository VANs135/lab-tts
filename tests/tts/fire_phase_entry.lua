-- 射击节（15.5）实机入口：阶段条「射击节（15.5）」→ 指定屏（点算子指定/确认/撤项）→
-- 同时结算 → 脚本代掷每发骰并自动统一结算/落实（逐项掷骰屏只在自动没跑通时兜底）→
-- 战后收尾屏（士气检定按钮同样由脚本代掷并自动落实）。界面画在常驻阶段条里，不靠 UI.setXml。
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

local function deepcopy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = deepcopy(v) end
    return out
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
    rt.lastLog = function() return table.concat(rt.logs, "\n") end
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

-- 假的士气动作：形状照 fire_flow.presentMorale（pendingMorale + fire_morale 动作），
-- 好让自动落实走真实的 onButtonClick 快照校验与写账。
local function fakeMoraleAction(asm, eventId, input)
    local batch = asm.fireBatch
    local check, index
    for i, item in ipairs(batch.final.followups.morale or {}) do
        if item.event_id == eventId then check, index = item, i end
    end
    assertTruthy(check ~= nil, "fakeMoraleAction 找不到事件 " .. tostring(eventId))
    local guid = check.check_units[1]
    local st = assert(asm.units and asm.units[guid], "fakeMoraleAction 需要单位状态 " .. tostring(guid))
    local record = {
        event_id = eventId, guid = guid, guids = { guid },
        request = { event_id = eventId, dice = tonumber(input), modifiers = {} },
        result = { status = "ok", results = { { id = guid, outcome = "pass" } } },
        expected = deepcopy(st), expected_units = { [guid] = deepcopy(st) },
    }
    batch.pendingMorale = nil
    local act = asm.session.newAction({
        id = "fire-morale-" .. batch.id .. "-" .. tostring(index), step = "fire_morale", side = st.side,
        options = { { id = "apply", label = "落实射击后士气检定" } },
        fire_morale_batch = batch.id, fire_morale = record,
        effects = { units = {}, log = "射击后士气 " .. eventId .. " 骰点 " .. tostring(input) },
    })
    local shown = asm:present(act)
    if not shown.ok then return shown end
    batch.pendingMorale = deepcopy(record)
    return { ok = true, result = record.result, panel = shown }
end

-- 假的状态机：只记调用、回放预设结果，形状照 api.fireBoardSummary / firePhaseDispatch。
-- board_settle 会像真实 beginTitleFirePhase 一样建好 fireBatch；present 会建出真的面板动作
-- （自动落实走 onButtonClick 的真实写账链路）。
local function attachFake(asm)
    local fake = {
        calls = {}, settles = 0, rolls = {}, rolled = {},
        summary = {
            open = true, order = { "FR", "RU" },
            sides = {
                FR = { confirmed = false, shots = { { shooter = "000266", target = "026.027" } } },
                RU = { confirmed = true, shots = {} },
            },
            pending = { side = "FR", shooter = "000266" },
        },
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
            fake.settles = fake.settles + 1
            local id = "fire-live-" .. tostring(fake.settles)
            asm.fireBatch = { stage = "open", id = id, finish_side = "FR",
                declared = { ["000266"] = { side = "FR", target_hex = "026.027" } },
                shots = {}, expected = {} }
            return { ok = true, id = id }
        end
        if cmd == "roll" then
            if tostring(input) ~= "51" then
                return { ok = false, reason = "dice_input_invalid" }
            end
            local batch = asm.fireBatch
            batch.shots[#batch.shots + 1] = { id = arg,
                request = { shooter_unit = arg, target_hex = "026.027" }, guids = { arg } }
            fake.rolled[#fake.rolled + 1] = arg
            fake.rolls[#fake.rolls + 1] = { guid = arg, input = tostring(input), player = player }
            return { ok = true, result = { firepower = 12, defense = 9, effects = { losses = 1 } } }
        end
        if cmd == "present" then
            local batch = asm.fireBatch
            if #(batch.shots or {}) == 0 then
                return { ok = false, reason = "no_fire_results_to_present" }
            end
            batch.stage = "presented"
            batch.final = { followups = { morale = {}, shifts = {} },
                elimination_required = {}, ammo_exhausted = {} }
            local act = asm.session.newAction({
                id = "fire-" .. batch.id, step = "simultaneous_fire_end", side = batch.finish_side or "FR",
                options = { { id = "apply", label = "落实本环节伤亡" } },
                fire_phase_id = batch.id, fire_followups = batch.final.followups,
                effects = { units = {}, log = "同时射击环节 " .. tostring(batch.id) },
            })
            return asm:present(act)
        end
        if cmd == "morale" then
            if tostring(input) ~= "11" then
                return { ok = false, reason = "dice_input_invalid" }
            end
            fake.morale = fake.morale or {}
            fake.morale[#fake.morale + 1] = { id = arg, input = tostring(input), player = player }
            return fakeMoraleAction(asm, arg, input)
        end
        if cmd == "eliminate" then
            if arg == "000499" then
                return { ok = false, reason = "place destroyed counter outside calibrated map" }
            end
            fake.eliminated = fake.eliminated or {}
            fake.eliminated[#fake.eliminated + 1] = arg
            return { ok = true }
        end
        if cmd == "caisson_retire" then
            if arg == "000599" then
                return { ok = false, reason = "move exhausted caisson to its off-board battery box" }
            end
            fake.retired = fake.retired or {}
            fake.retired[#fake.retired + 1] = arg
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

-- ④ 同时结算成功：脚本代掷每发双骰并自动统一结算/落实，一次跑到阶段条
--    （不再停在逐项掷骰屏让玩家手填点数）。
asm.fireRollDice = function(context)
    assertEq(context, "shot:000266", "射击骰按射手 guid 取骰")
    return 51
end
local settled = asm:onButtonClick("Blue", "同时结算（15.5）", settleId)
assertEq(settled.ok, true, "同时结算成功")
assertEq(asm.fireBoardOpen, nil, "结算后关指定屏")
assertTruthy(settled.auto and settled.auto.ok, "结算后脚本自动跑完射击检定")
assertEq(fake.rolled[1], "000266", "脚本代掷了待掷骰射手的骰")
assertEq(fake.rolls[1].input, "51", "代掷的双骰点数传给状态机")
assertEq(asm:resolvePlayerSide(fake.rolls[1].player), "FR", "代掷用的是该射手一方的颜色")
assertEq(asm.fireBatch.stage, "applied", "统一结算与落实一步完成")
assertEq(asm.fireBatch.moraleSettled ~= nil, true, "落实后建好士气账本")
assertEq(asm.current, nil, "自动落实后不挂中间动作面板")
assertEq(asm.pendingWriteback, nil, "自动落实写回完整")
local shotLine = settled.auto.lines[1] or ""
assertTruthy(shotLine:find("法军 000266 → 026.027", 1, true) ~= nil, "摘要列出方/射手/目标格")
assertTruthy(shotLine:find("骰 51", 1, true) ~= nil, "摘要记代掷骰点")
assertTruthy(shotLine:find("火力 12 : 防御 9", 1, true) ~= nil, "摘要带火力比防御")
assertTruthy(shotLine:find("损失 1", 1, true) ~= nil, "摘要带损失")
assertTruthy(rt.lastLog():find("射击节（15.5）自动结算：", 1, true) ~= nil, "自动结算结果播报到聊天")
assertTruthy(rt.lastXml():find("逐项掷骰", 1, true) == nil, "自动跑完后不再停逐项掷骰屏")
assertTruthy(findButton(asm, "fire|open") ~= nil, "全部检定完成后回阶段条，可再开射击节")
-- 撤销栈：自动落实与玩家手点落实走同一条写账链路，记了一条可撤销的动作。
assertEq(#asm.undoStack, 1, "自动落实记入撤销栈")
assertTruthy(asm:undoLast().ok, "自动落实可撤销")
assertEq(asm.fireBatch.stage, "presented", "撤销落实回到已结算未落实")
assertEq(asm.fireBatch.moraleSettled, nil, "撤销后清掉士气账本")
-- 测试夹具复位：撤回到待落实动作后，手动放掉它重开一个新环节。
asm.current, asm.result, asm.fireBatch = nil, nil, nil
asm:showPhase()

-- ④b 自动掷骰没跑通（骰点非法被状态机拒绝）：停在失败那一步、原因写进面板，
--     退回逐项掷骰屏兜底；手填点数仍能按原流程继续。
asm.fireRollDice = function() return 66 end
asm:onButtonClick("Blue", "射击节（15.5）", findButton(asm, "fire|open"))
local settleId2 = findButton(asm, "fire|settle")
assertTruthy(settleId2 ~= nil, "重开后双方确认状态还在，仍可同时结算")
local stopped = asm:onButtonClick("Blue", "同时结算（15.5）", settleId2)
assertEq(stopped.ok, false, "自动掷骰被拒时结算报错")
assertTruthy(tostring(asm.fireBoardNote):find("自动结算未完成", 1, true) ~= nil, "写清自动结算停在哪个原因")
assertTruthy(tostring(asm.fireBoardNote):find("roll:dice_input_invalid", 1, true) ~= nil, "保留状态机拒绝原因")
assertEq(asm.fireBatch.stage, "open", "留在本环节等兜底")
assertEq(#asm.fireBatch.shots, 0, "被拒的那一骰没有入账")
asm.fireRollDice = nil
asm:showPhase()
xml = rt.lastXml()
assertTruthy(xml:find("逐项掷骰", 1, true) ~= nil, "自动没跑通时退回逐项掷骰屏")
assertTruthy(xml:find("labInput", 1, true) ~= nil, "兜底屏仍带输入框手填点数")
assertTruthy(xml:find("自动结算未完成", 1, true) ~= nil, "兜底屏显示自动停下的原因")
assertTruthy(findButton(asm, "fire|roll:000266") ~= nil, "待掷骰射手给按钮")
assertEq(findButton(asm, "fire|present"), nil, "还没掷骰时没有统一结算按钮")

-- ⑤ 兜底手填掷骰：输入框不是双骰点数 → 拒绝并给出原因；填 51 → 成功，全部掷完后出「结算本环节」。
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
assertEq(fake.rolled[#fake.rolled], "000266", "掷骰的射手 guid 正确")
-- 假状态机在 roll 里记了射击：待掷骰清空，出统一结算按钮。
asm:showPhase()
local presentId = findButton(asm, "fire|present")
assertTruthy(presentId ~= nil, "全部掷骰后出现「结算本环节（伤亡/士气）」")
assertEq(findButton(asm, "fire|roll:000266"), nil, "掷过骰的射手不再列按钮")

-- ⑥ 兜底统一结算：present 成功后把动作面板交给常驻面板（结果原样返回），
--    玩家手点「落实」和「知道了」后收屏回阶段条。
local presented = asm:onButtonClick("Blue", "结算本环节（伤亡/士气）", presentId)
assertEq(presented.ok, true, "统一结算通过")
assertTruthy(called(fake, "present") ~= nil, "统一结算走 present 命令")
assertEq(asm.fireBatch.stage, "presented", "面板动作已挂出")
assertTruthy(rt.lastXml():find("逐项掷骰", 1, true) == nil, "环节进入已落实前不再画掷骰屏")
local applied = asm:onButtonClick("Blue", "落实本环节伤亡", findButton(asm, "fire-fire-live-2|option:apply"))
assertEq(applied.ok, true, "手点落实通过")
assertEq(asm.fireBatch.stage, "applied", "落实写账后进入已落实")
assertTruthy(asm:onButtonClick("Blue", "知道了", findButton(asm, "fire-fire-live-2|ack:ack")).ok, "点知道了收屏")
assertEq(asm.current, nil, "收屏后清掉动作面板")
asm:showPhase()
assertTruthy(findButton(asm, "fire|open") ~= nil, "没有待办后阶段条可再开射击节")

-- ⑥b 射击节收尾屏：stage=="applied" 且有未检定必需事件时列按钮；按钮不再要输入框，
--     点下去脚本代掷双骰并把这次检定自动落实；全部检定完回到阶段条。
asm.fireBatch = {
    stage = "applied", id = "fire-live-3",
    expected = {
        ["000300"] = { side = "RU", hex = "026.028", state = "good" },
        ["000999"] = { side = "RU", hex = "026.029" },
    },
    postExpected = {
        ["000300"] = { side = "RU", hex = "026.028", state = "good" },
    },
    final = { followups = { morale = {
        { event_id = "ev-1", required = true, check_units = { "000300" } },
        { event_id = "ev-2", required = true, check_units = { "000999" } },
    } } },
    eliminations = { ["000999"] = true },
}
asm.units = { ["000300"] = { side = "RU", unitId = "u1", hex = "026.028", state = "good" } }
asm.adapter = { positions = { ["000300"] = "026.028" } }
asm.rosterState = { units = { u1 = { name = "第 3 维斯瓦河团" } } }
asm.fireRollDice = function(context)
    assertEq(context, "morale:ev-1", "士气检定骰按事件号取骰")
    return { 1, 1 }
end
rt.input = nil
asm.fireBoardNote = nil
asm:showPhase()
xml = rt.lastXml()
assertTruthy(xml:find("战后收尾", 1, true) ~= nil, "伤亡落实后面板显示射击节战后收尾屏")
assertTruthy(xml:find("第 3 维斯瓦河团", 1, true) ~= nil, "士气检定列出受检单位名")
assertTruthy(findButton(asm, "fire|morale:ev-1") ~= nil, "每个未检定事件给一个检定按钮")
assertEq(findButton(asm, "fire|morale:ev-2"), nil, "已消灭单位的事件不再列按钮")
assertEq(findButton(asm, "fire|open"), nil, "士气检定未完成时不显示开新射击节按钮")
assertTruthy(xml:find("labInput", 1, true) == nil, "士气检定按钮不再要输入框（脚本代掷）")
local goodMorale = asm:onButtonClick("Red", "检定 第 3 维斯瓦河团", findButton(asm, "fire|morale:ev-1"))
assertEq(goodMorale.ok, true, "脚本代掷士气检定通过")
assertEq(asm.fireBoardNote, nil, "成功后清掉失败提示")
assertEq(fake.morale[1].id, "ev-1", "士气检定事件号正确")
assertEq(fake.morale[1].input, "11", "脚本代掷的双骰点数传给状态机")
assertEq(asm:resolvePlayerSide(fake.morale[1].player), "RU", "士气检定用受检方颜色提交")
assertTruthy(asm.fireBatch.moraleSettled and asm.fireBatch.moraleSettled["ev-1"] ~= nil, "检定结果自动落实入账")
assertEq(asm.fireBatch.pendingMorale, nil, "自动落实后不挂待定士气")
assertEq(asm.current, nil, "自动落实后不挂中间动作面板")
assertTruthy(rt.lastLog():find("战后士气：骰 11", 1, true) ~= nil, "代掷结果播报到聊天")
asm:showPhase()
assertTruthy(rt.lastXml():find("战后收尾", 1, true) == nil, "全部必需士气检定完成后不再画收尾屏")
assertTruthy(findButton(asm, "fire|open") ~= nil, "回阶段条且可重新开射击节")

-- ⑥d 整堆士气部分通过/部分失败留下的位移待办没有面板入口，但会拦住下一个射击环节：
--     收尾屏要列出来说明卡在哪，不能无声退场。
asm.fireBatch = {
    stage = "applied", id = "fire-live-3b",
    expected = { ["000300"] = { side = "RU", hex = "026.028" } },
    final = { followups = { morale = {
        { event_id = "ev-1", required = true, check_units = { "000300" } },
    } } },
    moraleSettled = { ["ev-1"] = { event_id = "ev-1", guid = "000300",
        result = { status = "ok", results = { { id = "000300", outcome = "fail" } }, displace = { "000300" } } } },
    displacements = {},
}
asm.units = { ["000300"] = { side = "RU", unitId = "u1", hex = "026.028" } }
asm.fireBoardNote = nil
asm:showPhase()
xml = rt.lastXml()
assertTruthy(xml:find("战后收尾", 1, true) ~= nil, "位移待办未清时仍画收尾屏")
assertTruthy(xml:find("待位移 1 项", 1, true) ~= nil, "收尾屏写明位移待办数量")
assertTruthy(xml:find("待位移（ev-1）", 1, true) ~= nil, "列出哪个事件、哪个单位待位移")
assertEq(findButton(asm, "fire|open"), nil, "位移待办未清时不显示开新射击节按钮")
asm.fireBatch.displacements = { ["ev-1"] = { ["000300"] = { hex = "026.029" } } }
asm:showPhase()
assertTruthy(rt.lastXml():find("战后收尾", 1, true) == nil, "位移记好后退场")
assertTruthy(findButton(asm, "fire|open") ~= nil, "位移记好后可开新射击节")

-- ⑥c 收尾屏的另两类待办：零兵力待移除、弹药耗尽弹药车待撤回（各给按钮，失败留在屏上写原因）。
asm.fireBatch = {
    stage = "applied", id = "fire-live-4",
    expected = {
        ["000400"] = { side = "RU", hex = "026.027", arm = "infantry" },
        ["000500"] = { side = "FR", hex = "026.030", arm = "caisson" },
        ["000499"] = { side = "RU", hex = "026.028", arm = "infantry" },
        ["000599"] = { side = "FR", hex = "026.031", arm = "caisson" },
    },
    final = { followups = { morale = {} },
        elimination_required = { "000400", "000499" },
        ammo_exhausted = { "000500", "000599" } },
}
asm.units = {
    ["000400"] = { side = "RU", unitId = "u2" }, ["000499"] = { side = "RU", unitId = "u4" },
    ["000500"] = { side = "FR", unitId = "u3" }, ["000599"] = { side = "FR", unitId = "u5" },
}
asm.rosterState = { units = {
    u2 = { name = "第 3 维斯瓦河团" }, u3 = { name = "法军 6 磅弹药车" },
    u4 = { name = "第 5 猎兵团" }, u5 = { name = "法军 12 磅弹药车" },
} }
rt.input = nil
asm.fireBoardNote = nil
asm:showPhase()
xml = rt.lastXml()
assertTruthy(xml:find("战后收尾", 1, true) ~= nil, "零兵力/弹药车待办也画收尾屏")
assertTruthy(xml:find("兵力 0", 1, true) ~= nil, "列出零兵力待移除单位")
assertTruthy(xml:find("弹药耗尽", 1, true) ~= nil, "列出弹药耗尽待撤回弹药车")
assertTruthy(findButton(asm, "fire|eliminate:000400") ~= nil, "零兵力单位给移除按钮")
assertTruthy(findButton(asm, "fire|retire_caisson:000500") ~= nil, "弹药耗尽弹药车给撤回按钮")
assertEq(findButton(asm, "fire|open"), nil, "待办未清完时不显示开新射击节按钮")
local elimFail = asm:onButtonClick("Red", "移除 第 5 猎兵团", findButton(asm, "fire|eliminate:000499"))
assertEq(elimFail.ok, false, "未拖到盘外的零兵力移除被拒")
assertTruthy(tostring(asm.fireBoardNote):find("零兵力移除未通过", 1, true) ~= nil, "移除失败原因写进面板")
assertEq(fake.calls[#fake.calls].cmd, "eliminate", "零兵力移除走 eliminate 命令")
assertEq(fake.calls[#fake.calls].arg, "000499", "零兵力移除按 guid 传给状态机")
local elimOk = asm:onButtonClick("Red", "移除 第 3 维斯瓦河团", findButton(asm, "fire|eliminate:000400"))
assertEq(elimOk.ok, true, "拖到盘外后移除通过")
assertEq(asm.fireBoardNote, nil, "移除成功后清掉失败提示")
assertEq(fake.eliminated[1], "000400", "零兵力移除 guid 正确")
local retireFail = asm:onButtonClick("Blue", "撤回 法军 12 磅弹药车", findButton(asm, "fire|retire_caisson:000599"))
assertEq(retireFail.ok, false, "未拖到炮连栏的弹药车撤回被拒")
assertTruthy(tostring(asm.fireBoardNote):find("弹药车撤回未通过", 1, true) ~= nil, "撤回失败原因写进面板")
assertEq(fake.calls[#fake.calls].cmd, "caisson_retire", "弹药车撤回走 caisson_retire 命令")
assertEq(fake.calls[#fake.calls].arg, "000599", "弹药车撤回按 guid 传给状态机")
local retireOk = asm:onButtonClick("Blue", "撤回 法军 6 磅弹药车", findButton(asm, "fire|retire_caisson:000500"))
assertEq(retireOk.ok, true, "拖到炮连栏后撤回通过")
assertEq(fake.retired[1], "000500", "弹药车撤回 guid 正确")
-- 模拟确认面板写入：四类待办全清后收尾屏退场回阶段条。
asm.fireBatch.eliminations = { ["000400"] = true, ["000499"] = true }
asm.fireBatch.ammoRetired = { ["000500"] = true, ["000599"] = true }
asm.fireBoardNote = nil
asm:showPhase()
assertTruthy(rt.lastXml():find("战后收尾", 1, true) == nil, "零兵力与弹药车全处理后不再画收尾屏")
assertTruthy(findButton(asm, "fire|open") ~= nil, "收尾屏退场后阶段条可重新开射击节")

-- ⑦ 取消：cancel 走状态机并清掉提示，回阶段条。
asm.fireBatch = { stage = "open", id = "fire-live-5",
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
asm.fireBatch = nil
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

-- #101 单人桌复现。无动态对象脚本，双回调只处理一次，读档后另一方继续。
do
    local api = dofile("tts/global.lua")({}, {}, {}, {fireBoard=dofile("tts/fire_board.lua")})
    local a, ui = newAsm("fire")
    api.panelRuntime = a
    a.units = {f={side="FR",hex="001.001"},r={side="RU",hex="002.001"}}
    local placed = 0
    api.adapterInstance = {
        positions = {f="001.001",r="002.001"},
        _object=function(_,o) return o.guid end,
        _placeObject=function(self,g,h)
            assert(self.positions[g]==h)
            placed = placed+1
            return true
        end,
        runtime={getObject=function() error("must not edit object scripts") end},
    }
    a.fireBoardDispatch=api.firePhaseDispatch
    assert(a:fireCommand({value="fire|open",player_color="Blue"}).ok)
    assert(ui.lastXml():find("目标格",1,true))
    local function pick(player,g)
        local obj={guid=g}
        for _,name in ipairs({"onObjectPickedUp","onObjectPickUp","onObjectDrop","onObjectDropped"}) do
            assert(api.onGlobalEvent(name,player,obj).ok)
        end
    end
    pick("Blue","f")
    assert(a:onLoad(a:onSave()).restored and api.fireBoardSummary().pending.shooter=="f")
    pick("Blue","r")
    assert(not api.firePhaseDispatch("board_click","fire|confirm:RU","Blue").ok)
    assert(not api.firePhaseDispatch("board_click","fire|confirm:RU","Grey").ok)
    assert(api.firePhaseDispatch("board_click","fire|confirm:FR","Blue").ok)
    local saved=a:onSave()
    assert(a:onLoad(saved).restored and a.fireBoardOpen)
    local fr=api.fireBoardSummary().sides.FR
    assert(fr.confirmed and #fr.shots==1 and fr.shots[1].target=="002.001")
    pick("Red","r")
    pick("Red","f")
    assert(placed==4 and #api.fireBoardSummary().sides.RU.shots==1)
    assert(api.firePhaseDispatch("board_click","fire|confirm:RU","Red").ok)
    assert(api.fireBoardRuntime:bothConfirmed())
end
do
    local a, _, st = newAsm("movement")
    st.phase_index = 2
    local ad = dofile("tts/adapter.lua").new({})
    a.adapter=ad
    ad.action={kind="move",id="walk",status="moving",guids={"f"}}
    ad.held={guid="f"}
    assert(not a:advancePhase("Blue").ok and st.phase=="movement")
    ad.held={guid="chit"}
    ad.action.status="interrupted"
    assert(not a:advancePhase("Blue").ok and ad:_actionActive())
    ad.action.status="moving"
    assert(a:advancePhase("Blue").ok and st.phase=="fire")
    assert(not ad:_actionActive() and ad.action.status=="done")
end
print("FIRE_PHASE_ENTRY_OK")
