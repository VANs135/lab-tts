-- Issue #18 通规 8.2 将领伤亡。全部为合成测试数据。
local morale = dofile("core/an_xxx/rules/morale.lua")
local leader = dofile("core/an_xxx/rules/leader.lua")(morale)

local function must(cond, msg) if not cond then error(msg or "assertion failed", 2) end end

local function leaders()
    return {
        { id = "gd1", name = "Grouchy", stacked_with_unit = true, morale_bonus = 2,
          mu_ids = { "3C" }, chit_ids = { "3C#1" }, cp = 3, role = "corps_general" },
        { id = "gd2", name = "Drouet", stacked_with_unit = false, morale_bonus = 1 },
        { id = "gd3", name = "Gerard", stacked_with_unit = true, morale_bonus = -1, cp = 1 }
    }
end

-- 触发条件：火力只认自然 65/66 且目标格有将领与单位同堆叠。
local tr = leader.triggerCheck({ event = "fire", natural_dice = 65, modified_dice = 11,
    target_hex_leaders = leaders() })
must(tr.status == "ok" and tr.triggered == true, "fire 65 must trigger")
must(#tr.eligible_leaders == 2 and tr.eligible_leaders[1].id == "gd1", "only stacked-with-unit leaders eligible")
local tr2 = leader.triggerCheck({ event = "fire", natural_dice = 64, modified_dice = 65,
    target_hex_leaders = leaders() })
must(tr2.status == "ok" and tr2.triggered == false and tr2.trace.used_raw_natural == true,
    "modified dice must not trigger")

-- 近战：64-66 目标格；11-12 突击单位同堆叠的将领。
local tr3 = leader.triggerCheck({ event = "melee", natural_dice = 66, target_hex_leaders = leaders() })
must(tr3.triggered == true and #tr3.eligible_leaders == 2)
local tr4 = leader.triggerCheck({ event = "melee", natural_dice = 12, assault_leaders = leaders() })
must(tr4.triggered == true and tr4.source == "assaulting_stack" and #tr4.eligible_leaders == 2)
local tr5 = leader.triggerCheck({ event = "melee", natural_dice = 13, assault_leaders = leaders() })
must(tr5.status == "ok" and tr5.triggered == false)

-- 缺将领列表、缺堆叠信息、骰点非法：显式报缺/报错，不推断为无伤亡。
must(leader.triggerCheck({ event = "fire", natural_dice = 65 }).status == "missing", "missing leaders")
must(leader.triggerCheck({ event = "fire", natural_dice = 65, target_hex_leaders = {
    { id = "x" } } }).status == "missing", "missing stacking flag")
local trEmpty = leader.triggerCheck({ event = "fire", natural_dice = 65, target_hex_leaders = {} })
must(trEmpty.status == "ok" and #trEmpty.eligible_leaders == 0, "explicit empty leader list means no eligible leader")
must(leader.triggerCheck({ event = "fire", natural_dice = 60 }).status == "invalid")
must(leader.triggerCheck({ event = "melee", natural_dice = 11 }).status == "missing", "assault leaders missing")

-- 8.2.1 随机选择：只接受注入结果；一格多名将领未给出选择显式报缺。
local selMissing = leader.selectLeader({ leaders = tr.eligible_leaders })
must(selMissing.status == "missing" and selMissing.reason == "leader_selection_required")
local sel = leader.selectLeader({ leaders = tr.eligible_leaders, selection = { index = 2 } })
must(sel.status == "ok" and sel.leader.id == "gd3")
local selBad = leader.selectLeader({ leaders = tr.eligible_leaders, selection = { leader_id = "nope" } })
must(selBad.status == "invalid")

-- 现有中文表行：致命/无影响/两骰加总可解析；「一般」无数字不猜成 1。
local tableData = { rows = {
    { dice = "1", result = "头部受伤（致命）" },
    { dice = "2", result = "身躯受伤（致命）" },
    { dice = "3", result = "腿部受伤（两骰加总=脱离战线小时数）" },
    { dice = "4", result = "手臂受伤（一般=脱离战线小时数）" },
    { dice = "5", result = "手臂受伤（一般=脱离战线回合数）" },
    { dice = "6", result = "无影响" }
} }
local l1 = leader.lookupCasualty({ table = tableData, die = 1, raw_dice = 65 })
must(l1.status == "ok" and l1.outcome.fatal == true and l1.outcome.effect == "fatal_head")
local l3 = leader.lookupCasualty({ table = tableData, die = 3, raw_dice = 65 })
must(l3.status == "ok" and l3.outcome.fatal == false and l3.outcome.duration.unit == "hours"
    and l3.outcome.duration.value == 11 and l3.outcome.duration.mode == "dice_sum",
    "two-dice sum is pip sum of natural 65")
local l3missing = leader.lookupCasualty({ table = tableData, die = 3 })
must(l3missing.status == "missing" and l3missing.reason == "raw_dice_missing")
local l4 = leader.lookupCasualty({ table = tableData, die = 4 })
must(l4.status == "missing" and l4.reason == "injury_duration_missing", "ambiguous '一般' must not become 1")
local l6 = leader.lookupCasualty({ table = tableData, die = 6 })
must(l6.status == "ok" and l6.outcome.effect == "none" and l6.outcome.fatal == false)
must(leader.lookupCasualty({ die = 1 }).status == "missing", "missing table")
must(leader.lookupCasualty({ table = tableData }).status == "missing", "missing die")
must(leader.lookupCasualty({ table = tableData, die = 7 }).status == "invalid")

-- 8.2.2 致命伤 + 8.2.6 / 8.2.6.1：同一士气事件合并普通伤亡，只记一次来源，不自行掷骰。
local event = morale.newEvent({ id = "melee-1", cause = "melee" })
morale.addReason(event, { unit = "u1", source = "melee_68", value = -2, rules = { "17.3.1" } })
local fatal = leader.resolve({
    event_id = "melee-1", event = "melee", natural_dice = 65,
    target_hex_leaders = leaders(), selection = { index = 1 },
    table = tableData, die = 1, stacked_units = { "u1", "u2" }, morale_event = event
})
must(fatal.status == "ok" and fatal.leader.id == "gd1" and fatal.leader_state == "fatal", fatal.reason)
must(fatal.morale_modifier == -2 and #fatal.morale_reasons == 2)
must(fatal.mu_removed[1] == "3C" and fatal.chits_removed[1] == "3C#1" and fatal.cp_lost == 3)
must(fatal.cp_regain and fatal.cp_regain.when == "not_automatically")
local r1 = morale.reasons(event, "u1")
must(r1.total == -4 and #r1.list == 2, "fatal reason merges with ordinary melee modifier")
must(morale.reasons(event, "u2").total == -2)
-- 同一事件再次注入同来源不叠加（20.1.6）。
local fatalAgain = leader.resolve({
    event_id = "melee-1", event = "melee", natural_dice = 65,
    target_hex_leaders = leaders(), selection = { index = 1 },
    table = tableData, die = 1, stacked_units = { "u1" }, morale_event = event
})
must(fatalAgain.status == "ok" and fatalAgain.morale_duplicates == 1 and morale.reasons(event, "u1").total == -4)
-- 普通近战 68 修正后的骰点不参与将领触发：这里用自然 65 仍触发；自然 64 在火力下不触发。
local noTrig = leader.resolve({ event = "fire", natural_dice = 64, modified_dice = 66,
    target_hex_leaders = leaders(), table = tableData, die = 1 })
must(noTrig.status == "ok" and noTrig.triggered == false and noTrig.casualty == false)
-- 负士气加成按 0（8.2.2 例外）。
local negEvent = morale.newEvent({ id = "melee-neg", cause = "melee" })
local negFatal = leader.resolve({
    event_id = "melee-neg", event = "melee", natural_dice = 66,
    target_hex_leaders = leaders(), selection = { index = 2 },
    table = tableData, die = 2, stacked_units = { "u1" }, morale_event = negEvent
})
must(negFatal.status == "ok" and negFatal.leader.id == "gd3" and negFatal.morale_modifier == 0)
must(morale.reasons(negEvent, "u1").total == 0 and #morale.reasons(negEvent, "u1").list == 1,
    "negative bonus treated as 0 and still recorded once")
-- 缺少士气加成或同格单位：显式报缺。
local noBonus = leader.resolve({
    event = "fire", natural_dice = 65, target_hex_leaders = { { id = "g", stacked_with_unit = true } },
    table = tableData, die = 1, stacked_units = { "u1" }
})
must(noBonus.status == "missing" and noBonus.reason == "leader_morale_bonus_missing")
local noStack = leader.resolve({
    event_id = "e-stack", event = "fire", natural_dice = 65, target_hex_leaders = { leaders()[1] },
    table = tableData, die = 1
})
must(noStack.status == "missing" and noStack.reason == "stacked_units_missing")
-- 多将领未注入选择：报缺。
local ambiguous = leader.resolve({
    event_id = "e-amb", event = "fire", natural_dice = 65, target_hex_leaders = leaders(),
    table = tableData, die = 1, stacked_units = { "u1" }
})
must(ambiguous.status == "missing" and ambiguous.reason == "leader_selection_required")
-- 缺表：显式报缺。
local noTable = leader.resolve({
    event_id = "e-tab", event = "fire", natural_dice = 65, target_hex_leaders = leaders(),
    selection = { index = 1 }, die = 1, stacked_units = { "u1" }
})
must(noTable.status == "missing" and noTable.reason == "leader_casualty_table_missing")

-- 8.2.3 负伤：移除地图放时间轨、需要玩家选择返回位置与替代者；返回必须是友方补给站。
local wounded = leader.resolve({
    event_id = "e-w", event = "fire", natural_dice = 66, target_hex_leaders = leaders(),
    selection = { index = 1 }, table = tableData, die = 3,
    friendly_supply_hexes = { "S1", "S2" }, return_hex = "S1"
})
must(wounded.status == "ok" and wounded.leader_state == "wounded" and wounded.removed == true)
must(wounded.duration.value == 12 and wounded.duration.unit == "hours")
must(wounded.cp_regain and wounded.cp_regain.when == "next_turn_after_return")
must(wounded.return_hex == "S1" and wounded.return_hex_required == true)
must(#wounded.requires_player_choice >= 2, "wounded leader needs return hex and replacement decisions")
local badHex = leader.resolve({
    event_id = "e-w2", event = "fire", natural_dice = 66, target_hex_leaders = leaders(),
    selection = { index = 1 }, table = tableData, die = 3,
    friendly_supply_hexes = { "S1" }, return_hex = "X9"
})
must(badHex.status == "invalid" and badHex.reason == "return_hex_not_friendly_supply")
local noHexChoice = leader.validateReturnHex({ friendly_supply_hexes = { "S1" } })
must(noHexChoice.status == "ok" and noHexChoice.pending_choice == "return_hex")
-- 无影响：不移除、无士气效果。
local none = leader.resolve({
    event_id = "e-n", event = "melee", natural_dice = 64, target_hex_leaders = leaders(),
    selection = { index = 1 }, table = tableData, die = 6
})
must(none.status == "ok" and none.leader_state == "unaffected" and none.removed == false)

-- 8.2.3 恢复期限：从受伤时点起算，不把当前钟面直接当经过时间。
local recWait = leader.recoveryCheck({ duration = { unit = "hours", value = 12 },
    injured_at = { turn = 2, hour = 11, minute = 0 },
    current_time = { turn = 2, hour = 12, minute = 0 },
    reinforcement_chit_activated = true, friendly_supply_hexes = { "S1" }, return_hex = "S1" })
must(recWait.status == "ok" and recWait.due == false and recWait.can_return == false
    and recWait.waiting_for == "recovery_deadline" and recWait.elapsed_minutes == 60)
local recDue = leader.recoveryCheck({ duration = { unit = "hours", value = 12 },
    injured_at = { turn = 2, hour = 11, minute = 0 },
    current_time = { turn = 2, hour = 23, minute = 0 },
    reinforcement_chit_activated = false, friendly_supply_hexes = { "S1" }, return_hex = "S1" })
must(recDue.status == "ok" and recDue.due == true and recDue.can_return == false
    and recDue.waiting_for == "reinforcement_chit" and recDue.elapsed_minutes == 720)
local recPick = leader.recoveryCheck({ duration = { unit = "hours", value = 12 },
    injured_at = { turn = 2, hour = 11, minute = 0 },
    current_time = { turn = 2, hour = 23, minute = 0 },
    reinforcement_chit_activated = true, friendly_supply_hexes = { "S1" } })
must(recPick.status == "ok" and recPick.can_return == true and recPick.pending_choice == "return_hex"
    and recPick.requires_player_choice == true)
local recOk = leader.recoveryCheck({ duration = { unit = "hours", value = 12 },
    injured_at = { turn = 2, hour = 11, minute = 0 },
    current_time = { turn = 2, hour = 23, minute = 0 },
    reinforcement_chit_activated = true, friendly_supply_hexes = { "S1" }, return_hex = "S1" })
must(recOk.status == "ok" and recOk.returned == true and recOk.return_hex == "S1")
-- 跨午夜按时间轨补足一日：20:00 受伤到次日 08:00 正好 12 小时。
local recNight = leader.recoveryCheck({ duration = { unit = "hours", value = 12 },
    injured_at = { turn = 10, hour = 20, minute = 0 },
    current_time = { turn = 46, hour = 8, minute = 0 } })
must(recNight.status == "ok" and recNight.due == true and recNight.elapsed_minutes == 720)
-- 回合制恢复直接按回合差计算，不依赖分钟换算。
local recTurnsWait = leader.recoveryCheck({ duration = { unit = "turns", value = 2 },
    injured_at = { turn = 1 }, current_time = { turn = 2 } })
must(recTurnsWait.status == "ok" and recTurnsWait.due == false and recTurnsWait.elapsed_turns == 1)
local recTurnsDue = leader.recoveryCheck({ duration = { unit = "turns", value = 2 },
    injured_at = { turn = 1 }, current_time = { turn = 3 } })
must(recTurnsDue.status == "ok" and recTurnsDue.due == true and recTurnsDue.elapsed_turns == 2)
-- 也允许调用方直接传入经过分钟数；两者都缺时必须报缺，不能猜。
local recElapsed = leader.recoveryCheck({ duration = { unit = "hours", value = 12 },
    current_time = { turn = 2, hour = 12, minute = 0 }, elapsed_minutes = 720 })
must(recElapsed.status == "ok" and recElapsed.due == true)
local recMissing = leader.recoveryCheck({ duration = { unit = "hours", value = 12 },
    current_time = { turn = 2, hour = 12, minute = 0 } })
must(recMissing.status == "missing" and recMissing.reason == "injured_at_or_elapsed_missing")

print("PASS tests/core/leader.lua")
