-- T17 违规覆盖、T18 不约束、T20 反应提示与读档恢复（TTS 接入层）。
-- 全部为虚构编号与合成数据；用模拟的 choice / missing / done 结果驱动 XML 面板与回调。
local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")

local function checkXml(xml)
    local stack = {}
    local pos = 1
    while true do
        local open = string.find(xml, "<", pos, true)
        if not open then
            break
        end
        local close = string.find(xml, ">", open, true)
        assert(close, "unclosed tag in panel xml")
        local tag = string.sub(xml, open + 1, close - 1)
        if string.sub(tag, 1, 1) == "/" then
            local name = tag:match("^/([%w_%-]+)")
            assert(name and stack[#stack] == name, "mismatched closing tag " .. tostring(name))
            stack[#stack] = nil
        elseif string.sub(tag, -1) ~= "/" then
            local name = tag:match("^([%w_%-]+)")
            assert(name, "bad tag " .. tag)
            stack[#stack + 1] = name
        end
        pos = close + 1
    end
    assert(#stack == 0, "unclosed tags in panel xml")
end

local function buttonValues(xml)
    local out = {}
    for value in xml:gmatch('value="([^"]*)"') do
        out[#out + 1] = value
    end
    return out
end

-- 按钮显示的是中文标签，动作编码按 id 存在 rendered.buttonData 里，
-- 所以按"编码后缀"找按钮要查 buttonData，不能再去 xml 的 value 属性里找。
local function findValue(rendered, suffix)
    if type(rendered) == "string" then
        for _, value in ipairs(buttonValues(rendered)) do
            if value:sub(-#suffix) == suffix then
                return value
            end
        end
        return nil
    end
    for _, record in ipairs((rendered or {}).buttonData or {}) do
        if record.value:sub(-#suffix) == suffix then
            return record.value
        end
    end
    return nil
end

-- T20：choice → 点击 → done → 存读 → 重复点击 / 重掷 / 重扣弹 / 标记丢失修复 --------

local a = session.newAction({
    id = "tst-act-20",
    side = "RU",
    step = "reaction.19.7",
    options = {
        { id = "resist", label = "抵抗" },
        { id = "retreat", label = "撤退" },
    },
    markers = { { id = "pgd", present = true, guid = "tst-guid-11" } },
})

local r0 = session.result(a)
assert(r0.kind == "choice" and r0.actionId == "tst-act-20" and r0.side == "RU" and r0.step == "reaction.19.7")
local p0 = panel.render(r0)
checkXml(p0.xml)
assert(p0.callback == "labPanelClick")
assert(p0.xml:find("行动 tst-act-20", 1, true) and p0.xml:find("步骤 reaction.19.7", 1, true))
assert(p0.xml:find("作答方 RU", 1, true))
local resistVal = findValue(p0, "|option:resist")
local retreatVal = findValue(p0, "|option:retreat")
assert(resistVal and retreatVal)

-- 非作答方的点击被拒。
local wrongSide = panel.dispatch(a, { name = p0.callback, value = resistVal, side = "FR" }, session)
assert(not wrongSide.ok and wrongSide.reason:find("wrong answering side"))
assert(a.decision == nil)

-- 作答方点击后进入 done。
local clicked = panel.dispatch(a, { name = p0.callback, value = resistVal, side = "RU" }, session)
assert(clicked.ok and clicked.option == "resist" and clicked.result.kind == "done")

-- 重复点击同项不改变决定，改选被拒。
local dup = panel.dispatch(a, { name = p0.callback, value = resistVal, side = "RU" }, session)
assert(dup.ok and dup.duplicate)
local change = panel.dispatch(a, { name = p0.callback, value = retreatVal, side = "RU" }, session)
assert(not change.ok and change.reason == "already decided")
assert(a.decision.option == "resist")

-- 已掷骰、已扣弹不重复。
assert(session.roll(a, 4, 3).raw == 43)
assert(session.roll(a, 1, 1).reused and a.roll.raw == 43)
assert(session.spendAmmo(a, 1).ok)
local againAmmo = session.spendAmmo(a, 1)
assert(not againAmmo.ok and againAmmo.reason == "ammo already spent" and a.ammo.spent == 1)
assert(session.loseMarker(a, "pgd").ok)

-- 保存再加载：行动编号、作答方、待恢复步骤、决定、骰点、弹药、标记都回来。
local restored = session.load(session.save(a))
assert(session.sameDecision(a, restored))
assert(restored.id == "tst-act-20" and restored.side == "RU" and restored.step == "reaction.19.7")
assert(restored.roll.raw == 43 and restored.ammo.spent == 1 and restored.decision.option == "resist")
assert(restored.markers[1].present == false)

-- 读档后的重复点击、重掷、重扣弹仍然只生效一次。
local afterLoad = panel.dispatch(restored, { name = panel.CALLBACK, value = resistVal, side = "RU" }, session)
assert(afterLoad.ok and afterLoad.duplicate)
assert(session.choose(restored, "retreat", "RU").ok == false)
assert(session.roll(restored, 5, 5).reused and restored.roll.raw == 43)
assert(session.spendAmmo(restored, 1).ok == false and restored.ammo.spent == 1)

-- 补标记只修展示，不重算，决定与骰点弹药原样。
local repaired = session.repairMarker(restored, "pgd", "tst-guid-12")
assert(repaired.ok and repaired.recompute == false and repaired.rev == a.rev)
assert(repaired.roll == 43 and repaired.decision == "resist" and repaired.spent == 1)
assert(restored.markers[1].present == true and restored.markers[1].guid == "tst-guid-12")
assert(session.sameDecision(a, restored))

-- done 面板展示结果，ack 回调只关闭提示。
local pDone = panel.render(session.result(restored))
checkXml(pDone.xml)
assert(pDone.xml:find("选择 resist", 1, true) and pDone.xml:find("骰点 43", 1, true))
assert(pDone.xml:find("已扣弹 1", 1, true))
local ackVal = findValue(pDone, "|ack:ack")
local acked = panel.dispatch(restored, { name = pDone.callback, value = ackVal, side = "RU" }, session)
assert(acked.ok and acked.ack and restored.ack)

-- 过期行动编号与未知回调被拒。
local stale = panel.dispatch(restored, { name = panel.CALLBACK, value = "tst-act-99|option:resist", side = "RU" }, session)
assert(not stale.ok and stale.reason:find("stale action id"))
assert(not panel.dispatch(restored, { name = "other", value = resistVal, side = "RU" }, session).ok)

-- missing → 列出缺项 → 补录 → choice；面板文本做 XML 转义。
local m = session.newAction({
    id = "tst-act-21",
    side = "FR",
    step = "reaction.19.3",
    options = {
        { id = "square", label = '结方阵 <A&B> "近卫"' },
        { id = "stand", label = "原地" },
    },
    missing = { { key = "ammo", label = "弹药来源" }, "morale" },
})
local rm = session.result(m)
assert(rm.kind == "missing" and #rm.missing == 2)
local pm = panel.render(rm)
checkXml(pm.xml)
assert(pm.xml:find("缺少数据，不推断", 1, true) and pm.xml:find("弹药来源", 1, true) and pm.xml:find("morale", 1, true))
assert(not findValue(pm, "|option:square"), "missing result must not offer options")
local supplyVal = findValue(pm, "|supply:ammo")
assert(supplyVal)
local supplied = panel.dispatch(m, { name = pm.callback, value = supplyVal, side = "FR", answer = "tst-ammo-01" }, session)
assert(supplied.ok and supplied.kind == "missing")
assert(not session.supply(m, "unknown", 1).ok, "only listed items can be supplied")
assert(session.supply(m, "morale", "24").ok)
local rAfter = session.result(m)
assert(rAfter.kind == "choice" and rAfter.missing == nil)
local pEsc = panel.render(rAfter)
checkXml(pEsc.xml)
assert(pEsc.xml:find("&lt;A&amp;B&gt;", 1, true), "option label must be escaped")

-- T17：违规覆盖 -----------------------------------------------------------------

local state = {
    turn = 1,
    lastTurn = 3,
    units = {
        u1 = { mp = 2, hex = "901.001" },
        u2 = { mp = 4, hex = "901.005" },
        u3 = { mp = 4, hex = "901.006" },
    },
}

-- 剩 2 MP 走 3 MP：预检给出差额 1、规则 13.1.1，尚未改局面。
local v1 = session.violation({
    id = "tst-act-17",
    side = "FR",
    step = "move.path",
    kind = "over_mp",
    unit = "u1",
    limit = 2,
    requested = 3,
    cost = 3,
    to = "901.002",
    rule = "13.1.1",
})
assert(v1.difference == 1 and state.units.u1.mp == 2)
local pv = panel.render(session.violationResult(v1))
checkXml(pv.xml)
assert(pv.xml:find("超支 1 MP", 1, true) and pv.xml:find("规则 13.1.1", 1, true))
local reviseVal = findValue(pv, "|option:revise")
local cancelVal = findValue(pv, "|option:cancel")
local overrideVal = findValue(pv, "|option:override")
assert(reviseVal and cancelVal and overrideVal)

-- 取消：不改局面，也不继续结算。
assert(panel.dispatch(v1, { name = pv.callback, value = cancelVal, side = "FR" }, session).ok)
local cancelled = session.applyViolation(v1, state, function()
    error("cancel must not continue")
end)
assert(cancelled.ok and cancelled.changed == false and cancelled.continue == false)
assert(state.units.u1.mp == 2 and state.units.u1.hex == "901.001" and state.log == nil)
assert(not session.answerViolation(v1, "override", "FR", { reason = "x" }).ok, "already answered")

-- 改动：回到编辑，不改局面。
local v1b = session.violation({
    id = "tst-act-17",
    side = "FR",
    step = "move.path",
    kind = "over_mp",
    unit = "u1",
    limit = 2,
    requested = 3,
    cost = 3,
    to = "901.002",
    rule = "13.1.1",
})
assert(panel.dispatch(v1b, { name = pv.callback, value = reviseVal, side = "FR" }, session).ok)
local revised = session.applyViolation(v1b, state)
assert(revised.ok and revised.changed == false and revised.continue == false)
assert(state.units.u1.mp == 2 and state.units.u1.hex == "901.001" and state.log == nil)

-- 确认覆盖：非作答方被拒；没有原因被拒；有原因才成交。
local v2 = session.violation({
    id = "tst-act-17",
    side = "FR",
    step = "move.path",
    kind = "over_mp",
    unit = "u1",
    limit = 2,
    requested = 3,
    cost = 3,
    to = "901.002",
    rule = "13.1.1",
})
local wrongOverride = panel.dispatch(v2, { name = pv.callback, value = overrideVal, side = "RU", reason = "x" }, session)
assert(not wrongOverride.ok and wrongOverride.reason:find("wrong answering side"))
local noReason = panel.dispatch(v2, { name = pv.callback, value = overrideVal, side = "FR" }, session)
assert(not noReason.ok and noReason.reason == "override requires a recorded reason")
assert(v2.answer == nil)

local continuedWith = nil
local answer = panel.dispatch(v2, { name = pv.callback, value = overrideVal, side = "FR", reason = "玩家确认超支" }, session)
assert(answer.ok and answer.choice == "override" and answer.result.kind == "done")
local applied = session.applyViolation(v2, state, function(record)
    continuedWith = record
end)
assert(applied.ok and applied.changed and applied.continue and applied.continued)
assert(applied.difference == 1 and applied.reason == "玩家确认超支" and applied.rule == "13.1.1")
assert(state.units.u1.mp == -1 and state.units.u1.spent == 3 and state.units.u1.hex == "901.002")
assert(continuedWith == applied.record)
assert(state.log[1].difference == 1 and state.log[1].reason == "玩家确认超支" and state.log[1].rule == "13.1.1")
assert(state.log[1].scope == "this action only")

-- 重复点确认覆盖不会重复扣。
local dupOverride = panel.dispatch(v2, { name = pv.callback, value = overrideVal, side = "FR", reason = "玩家确认超支" }, session)
assert(dupOverride.ok and dupOverride.duplicate)
local dupApply = session.applyViolation(v2, state)
assert(dupApply.ok and dupApply.duplicate and dupApply.changed == false)
assert(state.units.u1.mp == -1 and state.units.u1.spent == 3 and #state.log == 1)

-- 覆盖只作用于本次冲突：新的越界仍要重新作答。
local v3 = session.violation({
    id = "tst-act-17b",
    side = "FR",
    step = "move.path",
    kind = "over_mp",
    unit = "u1",
    limit = -1,
    requested = 1,
    cost = 1,
    to = "901.003",
    rule = "13.1.1",
})
assert(not session.applyViolation(v3, state).ok and state.units.u1.mp == -1, "next conflict needs a new answer")

-- 超堆叠：上限 6、将有 7 → 差额 1，规则 11.1.4；取消不动局面，覆盖按实际单位入格。
local stackSpec = {
    id = "tst-act-18",
    side = "RU",
    step = "move.stack",
    kind = "over_stack",
    hex = "901.003",
    entering = { "u2", "u3" },
    limit = 6,
    requested = 7,
    rule = "11.1.4",
}
local v4 = session.violation(stackSpec)
assert(v4.difference == 1)
local pv4 = panel.render(session.violationResult(v4))
checkXml(pv4.xml)
assert(pv4.xml:find("超出 1 点", 1, true) and pv4.xml:find("规则 11.1.4", 1, true))
local stackCancel = findValue(pv4, "|option:cancel")
local stackOverride = findValue(pv4, "|option:override")
assert(panel.dispatch(v4, { name = pv4.callback, value = stackCancel, side = "RU" }, session).ok)
local cancelledStack = session.applyViolation(v4, state)
assert(cancelledStack.ok and cancelledStack.changed == false)
assert(state.units.u2.hex == "901.005" and state.units.u3.hex == "901.006" and #state.log == 1)

local v5 = session.violation(stackSpec)
local stackAnswer = panel.dispatch(v5, { name = pv4.callback, value = stackOverride, side = "RU", reason = "玩家确认超堆叠" }, session)
assert(stackAnswer.ok)
local appliedStack = session.applyViolation(v5, state)
assert(appliedStack.ok and appliedStack.continue)
assert(state.units.u2.hex == "901.003" and state.units.u3.hex == "901.003")
assert(state.log[2].kind == "over_stack" and state.log[2].difference == 1)
assert(state.log[2].reason == "玩家确认超堆叠" and state.log[2].rule == "11.1.4")

-- 越界面板的 done 状态也可点「知道了」，不因越界记录没有 missing 而报错。
local pvDone = panel.render(session.violationResult(v5))
checkXml(pvDone.xml)
local vAckVal = findValue(pvDone, "|ack:ack")
assert(vAckVal, "answered violation panel must offer ack")
local vAcked = panel.dispatch(v5, { name = pvDone.callback, value = vAckVal, side = "RU" }, session)
assert(vAcked.ok and vAcked.ack and v5.ack)
assert(vAcked.result and vAcked.result.kind == "done" and vAcked.result.reason == "玩家确认超堆叠")

-- 覆盖失败不留半套局面：entering 中有单位不在局面里时，任何单位都不移动、不记日志。
local partialState = { units = { u2 = { hex = "901.005" }, u3 = { hex = "901.006" } } }
local vBad = session.violation({
    id = "tst-act-18b",
    side = "RU",
    step = "move.stack",
    kind = "over_stack",
    hex = "901.003",
    entering = { "u2", "missing-unit" },
    limit = 6,
    requested = 7,
    rule = "11.1.4",
})
assert(session.answerViolation(vBad, "override", "RU", { reason = "玩家确认超堆叠" }).ok)
local badApply = session.applyViolation(vBad, partialState)
assert(not badApply.ok)
assert(partialState.units.u2.hex == "901.005" and partialState.log == nil and vBad.applied == nil)
partialState.units["missing-unit"] = { hex = "901.009" }
local retry = session.applyViolation(vBad, partialState)
assert(retry.ok and retry.applied and retry.continue)
assert(partialState.units.u2.hex == "901.003" and partialState.units["missing-unit"].hex == "901.003")
assert(#partialState.log == 1)

-- T18：不设行动权 / LOS / 胜负门槛 ------------------------------------------------

local gates = session.gates()
assert(gates.action_right == false and gates.los == false and gates.victory == false)

-- 玩家可随时自行换行动单位。
assert(session.selectActor(state, "u2").ok and state.acting == "u2")
assert(session.selectActor(state, "u1").ok and state.acting == "u1")
assert(not session.selectActor(state, "missing").ok)

-- 玩家自判 LOS；接入层不计算也不追问。
local los = session.declareLos(state, { from = "u1", to = "u2", visible = true })
assert(los.ok and los.decided_by == "player" and los.computed == false and state.los["u1>u2"] == true)
assert(not session.declareLos(state, { from = "u1", to = "u2" }).ok, "player must declare LOS")

-- 到剧本末回合：只标记，不结束、不宣布胜负。
local t2 = session.advanceTurn(state)
assert(t2.turn == 2 and t2.at_last_turn == false and t2.auto_victory == false)
local last = session.advanceTurn(state)
assert(last.turn == 3 and last.at_last_turn and last.ended == false and last.auto_victory == false and last.winner == nil)
local beyond = session.advanceTurn(state)
assert(beyond.turn == 4 and beyond.auto_victory == false and beyond.winner == nil)

-- 结束剧本由玩家调用，工具只记录玩家给出的胜方。
local finished = session.finishScenario(state, { winner = "FR" })
assert(finished.ok and finished.ended and finished.auto_victory == false and finished.winner == "FR")

-- 面板不出现 LOS 或行动权门槛。
assert(not pDone.xml:find("LOS", 1, true) and not pDone.xml:find("行动权", 1, true))

print("PASS: T17 override record and continue, T18 no action-right/LOS/victory gates, T20 panel callbacks and pending state")