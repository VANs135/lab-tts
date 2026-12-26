-- 射击节（15.5）脚本自动掷骰（真实链路）：同时结算后 _fireAutoResolve 代掷每一发双骰、
-- 统一结算并自动落实（走与玩家点击相同的 onButtonClick 写账链路），再逐个必需战后士气
-- 事件代掷并自动落实；全部走打包后的 dist Global.lua 与真实适配器/面板。
dofile("dist/moscowa/Global.lua")
local a, b = "synthetic-fr", "synthetic-ru"
local h1, h2 = "010.010", "010.011"
local function unit(side, hex, group, class)
    return { id = side, arm = "infantry", side = side, hex = hex, formation = "line", facing = "E",
        state = "good", points = 5, strength = 5, base = 5, echelon = "battalion", morale = 33,
        remaining_mp = 4, fire_group = group, fire_class = class, printed_fire = 8,
        first_fire_used = false, in_assault = false, assault_target = false }
end
local function install(writes, ua, ub)
    local ad = LAB.installAdapter({ ruleUnits = { [a] = ua, [b] = ub },
        positions = { [a] = h1, [b] = h2 }, validateObjects = false })
    local panel = LAB.installPanel({ strictPlayers = true, playerSides = { Blue = "FR", Red = "RU" },
        runtime = {
            applyUnit = function(guid, after)
                writes[#writes + 1] = { guid = guid, strength = after.strength, state = after.state }
                return { ok = true }
            end,
            setXml = function() return { ok = true } end,
            show = function() return { ok = true } end,
            hide = function() return { ok = true } end,
            broadcast = function(text) writes.logs[#writes.logs + 1] = tostring(text) end,
        } })
    return ad, panel
end
local function specFor(id)
    return { id = id, finish_side = "FR",
        map = { terrain = function() return { terrain = "Clear", sub = "" } end },
        shooters = {
            { guid = a, target_hex = h2, facing = "front", direction = "front", arc = { "front" } },
            { guid = b, target_hex = h1, facing = "front", direction = "front", arc = { "front" } },
        },
        targets = { { guid = a, facing = "front" }, { guid = b, facing = "front" } } }
end
local function hasButton(panel, value)
    for _, code in pairs(panel.buttonData or {}) do
        if code == value then return true end
    end
    return false
end
local function moraleEventFor(panel, guid)
    for _, check in ipairs((panel.fireBatch.final or {}).followups.morale or {}) do
        if check.check_units[1] == guid then return check.event_id end
    end
    return nil
end

-- ① 自动结算主链路：两发各掷 51（双方各损失 1），a 的战后士气骰 11 失败→disorder，
--    b 的 66 通过；全链路不挂中间面板，写账进撤销栈，结束后回到阶段条。
local writes = { logs = {} }
local ad, panel = install(writes, unit("FR", h1, "法国", "线列步兵、工兵"), unit("RU", h2, "俄国", "火枪兵"))
local started = LAB.beginTitleFirePhase(specFor("auto-1"))
assert(started.ok, tostring(started.reason))
local pending = panel:firePendingShots()
assert(pending and #pending == 2, "两发都待掷骰")
local contexts = {}
panel.fireRollDice = function(context)
    contexts[#contexts + 1] = context
    local kind, rest = context:match("^(%a+):(.+)$")
    if kind == "shot" then return 51 end
    if kind == "morale" then
        if rest == moraleEventFor(panel, a) then return 11 end
        if rest == moraleEventFor(panel, b) then return 66 end
    end
    error("unexpected roll context " .. tostring(context))
end
local auto = panel:_fireAutoResolve("Blue")
assert(auto.ok, "自动结算应跑通，实际：" .. tostring(auto.reason))
assert(#contexts == 4, "两发 + 两次战后士气共代掷 4 次，实际 " .. tostring(#contexts))
assert(contexts[1] == "shot:" .. a and contexts[2] == "shot:" .. b, "逐发掷骰按 guid 排序")
local morOrder = {}
for _, check in ipairs(panel.fireBatch.final.followups.morale) do
    morOrder[#morOrder + 1] = check.event_id
end
assert(#morOrder == 2 and contexts[3] == "morale:" .. morOrder[1]
    and contexts[4] == "morale:" .. morOrder[2], "士气检定按 followups.morale 事件顺序代掷")
assert(panel.fireBatch.stage == "applied", "一次跑到已落实")
assert(#panel.fireBatch.shots == 2 and panel.fireBatch.shots[1].request.dice == 51, "两发的骰点都入账为 51")
assert(ad.ruleUnits[a].strength == 4 and ad.ruleUnits[a].state == "disorder", "a 损失 1 且士气 11 失败转 disorder")
assert(ad.ruleUnits[b].strength == 4 and ad.ruleUnits[b].state == "good", "b 损失 1 且士气 66 通过保持 good")
local evA, evB = moraleEventFor(panel, a), moraleEventFor(panel, b)
assert(evA and evB and evA ~= evB, "双方各有一个必需战后士气事件")
assert(panel.fireBatch.moraleSettled[evA].result.dice == 11, "a 的检定骰 11 入账")
assert(panel.fireBatch.moraleSettled[evB].result.dice == 66, "b 的检定骰 66 入账")
assert(panel.current == nil and panel.result == nil, "自动落实后不挂中间动作面板")
assert(panel.pendingWriteback == nil, "写回完整不欠账")
assert(#panel.undoStack == 3, "统一结算 + 两次士气落实各记一条撤销，实际 " .. tostring(#panel.undoStack))
assert(#auto.lines == 4, "摘要 2 发 + 2 次士气，实际 " .. tostring(#auto.lines))
assert(auto.lines[1]:find("法军", 1, true) and auto.lines[1]:find("骰 51", 1, true)
    and auto.lines[1]:find("火力 12 : 防御 9", 1, true) and auto.lines[1]:find("损失 1", 1, true),
    "第一发摘要：" .. tostring(auto.lines[1]))
local lineByOutcome = {}
for i = 3, 4 do
    local line = auto.lines[i]
    if line:find("disorder", 1, true) then lineByOutcome.disorder = line end
    if line:find("pass", 1, true) then lineByOutcome.pass = line end
end
assert(lineByOutcome.disorder and lineByOutcome.disorder:find("法军", 1, true)
    and lineByOutcome.disorder:find("骰 11", 1, true), "a 士气摘要写失败与 disorder：" .. tostring(lineByOutcome.disorder))
assert(lineByOutcome.pass and lineByOutcome.pass:find("俄军", 1, true)
    and lineByOutcome.pass:find("骰 66", 1, true), "b 士气摘要写通过与 pass：" .. tostring(lineByOutcome.pass))
assert(auto.text:find("自动结算：", 1, true), "汇总文本带自动结算字样")
local logText = table.concat(writes.logs, "\n")
assert(logText:find("同时射击环节 auto-1：伤亡 2", 1, true), "统一结算落实的物件写账日志照旧")
assert(logText:find("射击后士气", 1, true), "士气落实的物件写账日志照旧")
local sawStrength, sawDisorder = false, false
for _, w in ipairs(writes) do
    if w.guid == a and w.strength == 4 then sawStrength = true end
    if w.guid == a and w.state == "disorder" then sawDisorder = true end
end
assert(sawStrength and sawDisorder, "物件回写：兵力 5→4 与状态 good→disorder 都落到适配器")
assert(panel:fireFollowupsResult() == nil, "全部检定完成后收尾屏退场")

-- ② 骰子钩子给不出合法双骰：停在掷骰那一步、不写账；换回合法钩子后从断点续跑到底。
local writes2 = { logs = {} }
local ad2, panel2 = install(writes2, unit("FR", h1, "法国", "线列步兵、工兵"), unit("RU", h2, "俄国", "火枪兵"))
assert(LAB.beginTitleFirePhase(specFor("auto-2")).ok)
panel2.fireRollDice = function() return "7,7" end
local broken = panel2:_fireAutoResolve("Blue")
assert(broken.ok == false and broken.reason == "dice_roll_failed" and broken.step == "roll",
    "非法双骰应停在掷骰步：" .. tostring(broken.reason))
assert(panel2.fireBatch.stage == "open" and #panel2.fireBatch.shots == 0, "没有掷成的骰不入账")
assert(panel2.current == nil and #panel2.undoStack == 0, "失败时没有落实任何动作")
assert(#writes2 == 0, "失败时没有回写物件")
panel2.fireRollDice = function(context)
    local kind, rest = context:match("^(%a+):(.+)$")
    if kind == "shot" then return 51 end
    if kind == "morale" then
        if rest == moraleEventFor(panel2, a) then return 66 end
        if rest == moraleEventFor(panel2, b) then return 11 end
    end
    error("unexpected roll context " .. tostring(context))
end
local resumed = panel2:_fireAutoResolve("Blue")
assert(resumed.ok, "换回合法钩子后可从断点续跑：" .. tostring(resumed.reason))
assert(ad2.ruleUnits[a].strength == 4 and ad2.ruleUnits[a].state == "good", "a 骰 66 通过保持 good")
assert(ad2.ruleUnits[b].strength == 4 and ad2.ruleUnits[b].state == "disorder", "b 骰 11 失败转 disorder")
assert(panel2.fireBatch.stage == "applied" and panel2.current == nil, "续跑后同样一次收尾")

-- ③ 战后收尾屏的士气检定按钮：同样由脚本代掷双骰并自动落实，不再读输入框。
dofile("dist/moscowa/Global.lua")
local writes3 = { logs = {} }
local ad3, panel3 = install(writes3, unit("FR", h1, "法国", "线列步兵、工兵"), unit("RU", h2, "俄国", "火枪兵"))
assert(LAB.beginTitleFirePhase(specFor("auto-3")).ok)
assert(LAB.resolveFireAttack("Blue", { id = a, guid = a, target_hex = h2, dice = 51 }).ok)
assert(LAB.resolveFireAttack("Red", { id = b, guid = b, target_hex = h1, dice = 51 }).ok)
local shown = LAB.presentFirePhase()
assert(shown.ok and shown.losses == 2, "统一结算损失 2")
assert(labPanelClick("Blue", "fire-auto-3|option:apply", "labBtn1").writeback.ok, "玩家点落实")
assert(labPanelClick("Blue", "fire-auto-3|ack:ack", "labBtn1").ok, "玩家点知道了")
local ev3A, ev3B = moraleEventFor(panel3, a), moraleEventFor(panel3, b)
assert(ev3A and ev3B, "双方各有一个必需战后士气事件")
panel3.fireRollDice = function(context)
    local kind, rest = context:match("^(%a+):(.+)$")
    assert(kind == "morale", "收尾屏只代掷士气骰，实际：" .. tostring(context))
    if rest == ev3A then return { 1, 1 } end
    if rest == ev3B then return "66" end
    error("unexpected morale context " .. tostring(context))
end
local clickA = labPanelClick("Blue", "fire|morale:" .. ev3A, "labBtn1")
assert(clickA.ok, "收尾屏士气按钮应一次检定并落实：" .. tostring(clickA.reason))
assert(ad3.ruleUnits[a].strength == 4 and ad3.ruleUnits[a].state == "disorder", "a 骰 11 失败转 disorder")
assert(panel3.current == nil and panel3.pendingWriteback == nil, "士气检定自动落实并收屏")
assert(panel3.fireBatch.moraleSettled[ev3A].result.dice == 11, "士气骰 11 入账")
assert(clickA.line and clickA.line:find("骰 11", 1, true), "返回结果带一句摘要")
local follow3 = panel3:fireFollowupsResult()
assert(follow3 and follow3.title == "射击节（15.5）· 战后收尾", "还有一项待检定时留在收尾屏")
local clickB = labPanelClick("Red", "fire|morale:" .. ev3B, "labBtn1")
assert(clickB.ok, "第二项士气检定也通过：" .. tostring(clickB.reason))
assert(ad3.ruleUnits[b].strength == 4 and ad3.ruleUnits[b].state == "good", "b 骰 66 通过保持 good")
assert(panel3.current == nil, "全部检定后不挂中间动作面板")
assert(panel3:fireFollowupsResult() == nil, "收尾屏退场")

print("PASS fire auto-resolve: scripted 2d6 for every shot and required post-fire morale, automatic apply through the real panel writeback/undo ledger, stop-and-resume on bad dice, followup-screen morale button also scripted")