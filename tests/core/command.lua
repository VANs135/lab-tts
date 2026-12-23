-- 通规 7.1–7.2、8.3–8.10 的合成数据用例（Issue #20）。
local command = dofile("core/an_xxx/rules/command.lua")

-- CP 收支守恒、超额支出被拒、增援本回合到达的将领不产生 CP（8.3.2）。
local state = command.newState({ sides = { "FR", "RU" }, turn = 3, last_turn = 12, cp = { FR = 0, RU = 0 } })
local collected = command.collectCP(state, "FR", {
    leaders = {
        { id = "napoleon", side = "FR", cp = 3, on_map = true },
        { id = "davout", side = "FR", cp = 1, on_map = true },
        { id = "late", side = "FR", cp = 2, on_map = true, arrives_turn = 3 },
        { id = "enemy", side = "RU", cp = 5, on_map = true }
    }
})
assert(collected.status == "ok" and collected.total == 4)
assert(command.reconcileCP(state, "FR").conserved == true)
local spend = command.spendCP(state, "FR", 2, "create_mu", "MU-1")
assert(spend.ok and spend.balance.remaining == 2)
local over = command.spendCP(state, "FR", 3, "create_mu", "MU-2")
assert(over.ok == false and over.reason == "insufficient_cp")
local ledger = command.reconcileCP(state, "FR")
assert(ledger.conserved and ledger.income == 4 and ledger.spent == 2 and ledger.remaining == 2)
assert(command.cpBalance(state, "RU").remaining == 0)

-- 指挥范围边界：3 格以内（含 3）在指挥，4 格脱离；PGD、受阻、突击钉住均脱离。
local inRange = command.commandRange({
    superior_level = "division", level = "unit", distance = 3,
    span_table = { division_unit = 3 }
})
assert(inRange.in_command == true and inRange.trace.span == 3)
local outRange = command.commandRange({
    superior_level = "division", level = "unit", distance = 4,
    span_table = { division_unit = 3 }
})
assert(outRange.in_command == false and outRange.reason == "out_of_range")
assert(command.commandRange({ level = "division", span = 3, distance = 3, state = "good" }).in_command == true)
assert(command.commandRange({ level = "division", span = 3, distance = 3, state = "pgd" }).in_command == false)
assert(command.commandRange({
    level = "division", span = 3, distance = 2,
    blocks = { { hex = "h1", different_command = true } }
}).in_command == false)
assert(command.commandRange({
    level = "division", span = 3, distance = 2,
    blocks = { { hex = "h1", different_command = true, same_higher_command = true } }
}).in_command == true)
assert(command.commandRange({ level = "division", span = 3, distances = { 5, 3, 4 } }).in_command == true)
assert(command.commandRange({ level = "division", span = 3, distance = 0, assault_pinned = true }).in_command == false)
assert(command.commandRange({ level = "division", span = 3, distance = 9, aaw_adjacent_to_in_command = true }).in_command == true)
assert(command.commandRange({ level = "unknown", distance = 2 }).status == "missing")
assert(command.commandRange({ level = "division", span = 3 }).status == "missing")
-- 8.3.1 通规默认范围：旅将领指挥范围同为 3 格。
local brigadeIn = command.commandRange({ superior_level = "brigade", level = "unit", distance = 3, state = "good" })
assert(brigadeIn.in_command == true and brigadeIn.trace.span == 3)
local brigadeOut = command.commandRange({ superior_level = "brigade", level = "unit", distance = 4, state = "good" })
assert(brigadeOut.in_command == false and brigadeOut.reason == "out_of_range")
-- 同一上级编制的路径不阻断指挥。
assert(command.commandRange({
    level = "division", span = 3, distance = 2, same_higher_command = true,
    blocks = { { hex = "h1", different_command = true } }
}).in_command == true)
-- commandStatus 应使用上级将领的等级与目标单位/将领的层级解析范围。
local csCorpsIn = command.commandStatus({ id = "div1", level = "division", distance = 6, state = "good" },
    { id = "corps1", level = "corps" })
assert(csCorpsIn.status == "ok" and csCorpsIn.in_command == true and csCorpsIn.trace.span == 6)
local csCorpsOut = command.commandStatus({ id = "div1", level = "division", distance = 7, state = "good" },
    { id = "corps1", level = "corps" })
assert(csCorpsOut.in_command == false and csCorpsOut.reason == "out_of_range")
local csBrigade = command.commandStatus({ id = "u1", distance = 3, state = "good" },
    { id = "brig1", level = "brigade" })
assert(csBrigade.in_command == true and csBrigade.trace.span == 3)

-- 轻骑兵主动（8.5）：加成限制 1–5，掷骰 ≤ 主动通过；受上级指挥/CP 未花完均不得检定。
local lh = command.lightCavalryInitiative({
    cavalry_melee_bonus = 9, roll = 5, cp_all_spent = true, in_superior_range = false
})
assert(lh.status == "ok" and lh.initiative == 5 and lh.passed and lh.cp_generated == 1)
local lhLow = command.lightCavalryInitiative({ roll = 2, cp_all_spent = true })
assert(lhLow.initiative == 1 and lhLow.passed == false and lhLow.range == 1)
assert(command.lightCavalryInitiative({ roll = 2, cp_all_spent = false }).reason == "cp_not_all_spent")
assert(command.lightCavalryInitiative({ roll = 2, cp_all_spent = true, in_superior_range = true }).reason
    == "lighthorse_in_superior_range")
assert(command.lightCavalryInitiative({ roll = 2, cp_all_spent = true, already_has_mu = true }).reason
    == "lighthorse_unit_already_has_mu")

-- MU 创建、CP 扣减、签入杯；同一签只结算一次，重复提交同结果幂等。
local muState = command.newState({ sides = { "FR", "RU" }, cp = { FR = 1, RU = 0 } })
local muRes = command.createMU(muState, {
    id = "FR-MU-1", side = "FR",
    leader = { id = "davout", level = "division" },
    members = {
        { id = "inf1", kind = "unit", in_command = true },
        { id = "pinned", kind = "unit", assault_pinned = true }
    }
})
assert(muRes.ok and muRes.mu.id == "FR-MU-1" and muRes.cp.remaining == 0)
assert(muRes.cp.income == 1 and muRes.cp.spent == 1 and muRes.eligibility.excluded[1].id == "pinned")
assert(muState.cup.chits[1].id == "mu:FR-MU-1")
local secondMu = command.createMU(muState, {
    id = "FR-MU-2", side = "FR", leader = { id = "other", level = "division" }, members = {}
})
assert(secondMu.ok == false and secondMu.reason == "insufficient_cp")
assert(command.addAllActionChits(muState).ok)
local take = command.takeChit(muState, { chit_id = "mu:FR-MU-1" })
assert(take.ok and take.chit.kind == "mu" and take.void == false)
assert(command.currentChit(muState).id == "mu:FR-MU-1")
assert(command.takeChit(muState, { chit_id = "action:leader" }).reason == "chit_in_progress")
-- 抽出时重判：如果成员已脱离指挥，会被剔除。
local recheck = command.recheckMU(muState, "FR-MU-1", {
    members = {
        { id = "inf1", kind = "unit", in_command = true },
        { id = "far", kind = "unit", in_command = false }
    }
})
assert(recheck.can_activate and #recheck.excluded == 1 and recheck.excluded[1].reason == "out_of_command")
local res1 = command.resolveChit(muState, {
    chit_id = "mu:FR-MU-1", moved_units = { "inf1" }, moved_leaders = { "davout" },
    result = { note = "moved" }
})
assert(res1.ok and res1.duplicate == false)
assert(muState.units_moved.inf1 and muState.leaders_moved.davout)
local res2 = command.resolveChit(muState, {
    chit_id = "mu:FR-MU-1", moved_units = { "inf1" }, moved_leaders = { "davout" },
    result = { note = "moved" }
})
assert(res2.ok and res2.duplicate == true)
local res3 = command.resolveChit(muState, {
    chit_id = "mu:FR-MU-1", result = { note = "different" }
})
assert(res3.ok == false and res3.reason == "chit_already_resolved")
assert(#command.usedChits(muState) == 1)
-- 同回合单位只能自愿移动一次。
assert(command.takeChit(muState, { chit_id = "action:leader" }).ok)
local leaderResolved = command.resolveChit(muState, {
    chit_id = "action:leader", moved_leaders = { "davout" }
})
assert(leaderResolved.ok == false and leaderResolved.reason == "leader_already_moved")
-- 将领签移动后不得再当作 MU 将领移动。
local leaderOk = command.resolveChit(muState, {
    chit_id = "action:leader", moved_leaders = { "murat" }
})
assert(leaderOk.ok and muState.leaders_moved.murat)

-- 军激活与弹药车指挥链（8.4.3.1、8.4.3.4）。
assert(command.corpsActivation({
    corps_leader = { id = "corps" }, same_hex_at_phase_start = true
}).active == true)
assert(command.corpsActivation({
    corps_leader = { id = "corps" }, same_hex_at_phase_start = false, in_army_range = false
}).active == false)
assert(command.aawCommandStatus({
    aaw = { id = "aaw1", adjacent_to = {
        { id = "aaw2", kind = "aaw", in_command = true, adjacent_to = {
            { id = "inf", kind = "unit", same_command = true, in_command = true }
        } }
    } }
}).in_command == true)
assert(command.aawCommandStatus({
    aaw = { id = "aaw1", adjacent_to = { { id = "enemy", kind = "unit", same_command = false, in_command = true } } }
}).in_command == false)
assert(command.aawCommandStatus({ aaw = { id = "aaw1", leader_stacked = true } }).in_command == true)

-- 行军纵队、行政行军资格。
assert(command.marchColumnEligibility({ same_command = true, leader_with_head = true }).eligible == true)
assert(command.marchColumnEligibility({ same_command = true, leader_with_head = false }).reason == "leader_not_with_head")
assert(command.adminMarchEligibility({ in_supply = false, region_allows = true }).eligible == true)
assert(command.adminMarchEligibility({ in_supply = true, region_allows = true }).reason == "no_supply_line_needed")

-- 增援（8.10）：按剧本时间与抽签列出，不自动落位。
local reinfState = command.newState({ sides = { "FR", "RU" }, turn = 5 })
local reinf = command.reinforcements(reinfState, {
    turn = 5, draw = { guard = true },
    schedule = {
        { turn = 5, side = "FR", unit = "guard", entry_hex = "h2",
          road_hexes = { "h0", "h1", "h2", "h3" }, entry_index = 3, mp = 4, requires_draw = true, draw_key = "guard" },
        { turn = 5, side = "RU", unit = "pending", entry_hex = "r1", requires_draw = true, draw_key = "missing" },
        { turn = 6, side = "FR", unit = "future" }
    }
})
assert(reinf.status == "ok" and #reinf.entries == 2)
local arrived, delayed = reinf.entries[1], reinf.entries[2]
assert(arrived.unit == "guard" and arrived.requires_player_placement == true)
assert(arrived.entry_hex == nil and arrived.entry_halves == 2 and #arrived.entry_hexes == 3)
assert(arrived.entry_hexes[1] == "h2" and arrived.entry_hexes[2] == "h1" and arrived.entry_hexes[3] == "h3")
assert(arrived.can_delay and arrived.can_admin_march and arrived.may_assault == false and arrived.may_charge == false)
assert(arrived.artillery_must_limber == true)
assert(delayed.unit == "pending" and delayed.delayed == true and delayed.reason == "draw_pending")

-- 剧本覆盖：事件开关/CP 按剧本切换，切回不泄漏。
local baseCfg = { cp = { FR = 3, RU = 2 }, random_events = { FR = false, RU = false } }
local scA = command.configureScenario(baseCfg, { id = "A", cp = { FR = 4 }, random_events = { FR = true } })
local scB = command.configureScenario(baseCfg, { id = "B", cp = { RU = 5 }, random_events = { RU = true } })
assert(scA.cp.FR == 4 and scA.cp.RU == 2 and scA.random_events.FR == true and scA.random_events.RU == false)
assert(scB.cp.FR == 3 and scB.cp.RU == 5 and scB.random_events.FR == false and scB.random_events.RU == true)
assert(baseCfg.cp.FR == 3 and baseCfg.random_events.FR == false)

-- 阶段推进：7.1→7.2→7.3，机动结束翻回将领；回合结算推进时钟；末回合不自动判胜。
local flow = command.newState({
    sides = { "FR", "RU" }, turn = 1, last_turn = 2, hour = 9, minute = 20, minutes_per_turn = 15
})
assert(flow.phase == "command")
local toMove = command.advancePhase(flow)
assert(toMove.phase == "movement")
flow.leaders_moved.napoleon = true
local toFire = command.advancePhase(flow)
assert(toFire.phase == "fire" and flow.leaders_moved.napoleon == nil)
assert(command.advancePhase(flow).phase == "assault")
assert(command.advancePhase(flow).phase == "reorganization")
assert(command.advancePhase(flow).phase == "turn_end")
local nextTurn = command.advancePhase(flow)
assert(nextTurn.turn == 2 and nextTurn.phase == "command" and nextTurn.hour == 9 and nextTurn.minute == 35)
for _ = 1, 5 do command.advancePhase(flow) end
assert(flow.phase == "turn_end")
local last = command.advancePhase(flow)
assert(last.at_last_turn == true and last.ended == false and last.auto_victory == false and flow.turn == 2)
local finished = command.finishScenario(flow, { winner = "FR" })
assert(finished.ended == true and finished.winner == "FR" and finished.auto_victory == false)

print("PASS tests/core/command.lua")