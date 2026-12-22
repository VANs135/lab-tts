-- T22：通规 7.5–7.6、20.2–20.3 重组恢复、编队士气等级与时钟。
local morale = dofile("core/an_xxx/rules/morale.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local opportunity = dofile("core/an_xxx/rules/opportunity.lua")(morale)
local moraleLevel = dofile("core/an_xxx/rules/morale_level.lua")
local reform = dofile("core/an_xxx/rules/reform.lua").make({
    morale = morale, casualty = casualty, morale_level = moraleLevel, opportunity = opportunity
})

local french = {
    id = "moscowa.morale_track_french",
    rows = {
        { table = "corps", corps = "I Corps", level0 = "0-15", level1 = "16-30", level2 = "31-45", level3 = "46+" },
        { table = "corps", corps = "III Corps", level0 = "0-5", level1 = "6-11", level2 = "12-16", level3 = "17+" },
        { table = "corps", corps = "IV Corps", level0 = "0-7", level1 = "8-14", level2 = "15-22", level3 = "23+" },
        { table = "corps", corps = "Vielle Garde", level0 = "0-2", level1 = "3-4", level2 = "5-6", level3 = "7+" },
        { table = "modifiers", side = "French Modifiers", level0 = "0", level1 = "0", level2 = "-3", level3 = "-6" },
        { table = "modifiers", side = "French Allies Modifiers", level0 = "0", level1 = "-1", level2 = "-3", level3 = "-6" }
    }
}
local russian = {
    id = "moscowa.morale_track_russian",
    rows = {
        { table = "corps", corps = "II Corps", level0 = "0-4", level1 = "5-9", level2 = "10-14", level3 = "15+" },
        { table = "modifiers", side = "Morale Check Modifiers", level0 = "0", level1 = "0", level2 = "-3", level3 = "-6" }
    }
}

-- 17.3.5：被消灭、投降、PGD 步兵营等值相加；非步兵不计。
local counts = moraleLevel.calculate({
    track = french,
    corps = {
        { corps = "I Corps", side = "french", destroyed_battalions = 6, surrendered_battalions = 2, pgd_battalions = 9 },
        { corps = "III Corps", side = "french", destroyed_battalions = 12, surrendered_battalions = 0, pgd_battalions = 0 },
        { corps = "IV Corps", side = "french_allies", destroyed_battalions = 15, surrendered_battalions = 0, pgd_battalions = 0 },
        { corps = "Vielle Garde", side = "french", destroyed_battalions = 3, surrendered_battalions = 0, pgd_battalions = 0 }
    }
})
assert(counts.status == "ok")
local byCorps = {}
for _, entry in ipairs(counts.corps) do byCorps[entry.corps] = entry end
assert(byCorps["I Corps"].count == 17 and byCorps["I Corps"].base_level == 1)
assert(byCorps["I Corps"].old_guard_bonus == 1 and byCorps["I Corps"].effective_level == 2)
assert(byCorps["I Corps"].morale_modifier == -3)
assert(byCorps["III Corps"].base_level == 2 and byCorps["III Corps"].effective_level == 3)
assert(byCorps["III Corps"].morale_modifier == -6)
assert(byCorps["IV Corps"].base_level == 2 and byCorps["IV Corps"].effective_level == 3)
assert(byCorps["IV Corps"].morale_modifier == -6)
assert(byCorps["Vielle Garde"].base_level == 1 and byCorps["Vielle Garde"].old_guard_bonus == 0)

local russianLevel = moraleLevel.calculate({
    track = russian,
    corps = { { corps = "II Corps", side = "russian", destroyed_battalions = 4, surrendered_battalions = 2, pgd_battalions = 4 } }
})
assert(russianLevel.status == "ok")
assert(russianLevel.corps[1].count == 10 and russianLevel.corps[1].effective_level == 2)
assert(russianLevel.corps[1].morale_modifier == -3)

-- casualty.lua 输出参与营等值统计；投降优先，不与兵力归零重复计数。
local unitCounts = moraleLevel.fromUnits({
    { id = "dead", kind = "infantry", corps = "I Corps", battalion_equiv = 1, base = 6, strength = 0 },
    { id = "surrender", kind = "infantry", corps = "I Corps", battalion_equiv = 0.5, surrendered = true, base = 6, strength = 0 },
    { id = "pgd", kind = "infantry", corps = "I Corps", battalion_equiv = 0.5, state = "pgd", base = 6, strength = 3 },
    { id = "horse", kind = "cavalry", corps = "I Corps", battalion_equiv = 2, state = "pgd" }
}, casualty)
assert(unitCounts.status == "ok")
assert(unitCounts.counts["I Corps"].destroyed_battalions == 1)
assert(unitCounts.counts["I Corps"].surrendered_battalions == 0.5)
assert(unitCounts.counts["I Corps"].pgd_battalions == 0.5)
assert(moraleLevel.calculate({ track = french, corps = {
    { corps = "I Corps", side = "french", destroyed_battalions = 0, surrendered_battalions = 0, pgd_battalions = 0 }
} }).reason == "old_guard_corps_count_missing")
assert(moraleLevel.calculate({ track = french, corps = {
    { corps = "I Corps", side = "french", destroyed_battalions = 50, surrendered_battalions = 0, pgd_battalions = 0 },
    { corps = "Vielle Garde", side = "french", destroyed_battalions = 7, surrendered_battalions = 0, pgd_battalions = 0 }
} }).reason == "effective_morale_level_has_no_track_cell")

-- 20.2.1/20.2.2：相邻敌军的混乱单位不能检定；近敌且无指挥官的 PGD 必须溃退。
local excluded = reform.recoverStack({
    event_id = "R-EXCLUDED", dice = 33,
    stack = {
        { id = "adjacent-disorder", state = "disorder", adjacent_to_enemy = true, morale = 24, arm = "infantry", formation = "line" },
        { id = "near-pgd", state = "pgd", distance_to_good_enemy = 8, commander_stacked = false, adjacent_to_good_enemy = false, morale = 24, arm = "infantry", formation = "column" }
    }
})
assert(excluded.status == "ok" and excluded.morale == nil)
assert(excluded.excluded[1].reason == "disorder_adjacent_to_enemy")
assert(excluded.rout_required[1].reason == "pgd_within_15_hexes_without_commander")

-- 20.2.3：部分通过/失败时，失败者必须由玩家选择位移格；恢复方被动变阵且不触发机会反应。
local mixed = reform.recoverStack({
    event_id = "R-MIXED", dice = 46,
    stack = {
        { id = "inf-pass", state = "disorder", adjacent_to_enemy = false, morale = 21, arm = "infantry", formation = "line" },
        { id = "pgd-fail", state = "pgd", distance_to_good_enemy = 20, commander_stacked = false, adjacent_to_good_enemy = false,
            morale = 66, arm = "infantry", formation = "column" }
    },
    legal_destinations = { ["pgd-fail"] = { "h2", "h3" } }
})
assert(mixed.status == "pending_choice" and mixed.mixed == true)
assert(#mixed.choices == 1 and mixed.choices[1].unit == "pgd-fail")
assert(mixed.updates[1].state == "good" and mixed.updates[1].formation == "column")
assert(mixed.updates[1].passive == true and mixed.updates[1].triggers_opportunity == false)
local resumed = reform.resumeRecovery(mixed.checkpoint, {
    ["pgd-fail"] = { hex = "h2", other_state_units = {}, distance_to_good_enemy = 15 }
})
assert(resumed.status == "ok" and resumed.updates[2].displaced == true)
assert(resumed.updates[2].hex == "h2" and resumed.updates[2].must_rout ~= true)
local forcedRout = reform.resumeRecovery(mixed.checkpoint, {
    ["pgd-fail"] = { hex = "h3", other_state_units = { "other" }, distance_to_good_enemy = 20 }
})
assert(forcedRout.status == "ok" and forcedRout.updates[2].must_rout == true)
assert(forcedRout.rout_required[1] == "pgd-fail")

-- 20.2 恢复结果落实只写入已计算状态；同一事件重复落实不重复执行。
local recoveryState = { units = {
    { id = "inf-pass", state = "disorder", formation = "line" },
    { id = "pgd-fail", state = "pgd", formation = "column" }
} }
local applied = reform.applyRecovery(recoveryState, resumed)
assert(applied.status == "ok" and applied.applied == true)
assert(recoveryState.units[1].state == "good" and recoveryState.units[1].formation == "column")
assert(recoveryState.units[2].hex == "h2" and recoveryState.units[2].state == "pgd")
assert(reform.applyRecovery(recoveryState, resumed).status == "already_applied")
local routState = { units = { { id = "near-pgd", state = "pgd" } } }
local routApplied = reform.applyRecovery(routState, excluded)
assert(routApplied.status == "ok" and routState.units[1].must_rout == true)


-- 20.3 当前编队修正通过 morale.lua.addReason 注入恢复检定，不重算/覆盖既有 20.1。
local levelAffected = reform.recoverStack({
    event_id = "R-LEVEL-MOD", dice = 22, current_morale_levels = counts,
    stack = { { id = "level-unit", state = "disorder", adjacent_to_enemy = false,
        morale = 21, arm = "infantry", formation = "line", corps = "I Corps", side = "french" } }
})
assert(levelAffected.status == "ok" and levelAffected.updates[1].state == "pgd")
assert(levelAffected.morale.results[1].total_modifier == -3)

-- PGD 与指挥官堆叠且不邻敌可尝试恢复；失败仍保持 PGD。
local pgdTry = reform.recoverStack({
    event_id = "R-PGD-CMD", dice = 11,
    stack = { { id = "pgd-commanded", state = "pgd", distance_to_good_enemy = 8,
        commander_stacked = true, adjacent_to_good_enemy = false, morale = 66,
        arm = "infantry", formation = "column" } }
})
assert(pgdTry.status == "ok" and pgdTry.updates[1].state == "pgd")

-- 19.15.3.2 / 7.5.4：休整且无冲锋标记恢复就绪；活动过或有冲锋标记的不恢复。
local cavalry = reform.restoreCavalryReadiness({
    { id = "rested", readiness = "tired", charge_marker = false, moved_this_turn = false,
        charged_this_turn = false, melee_this_turn = false, rout_moved_this_turn = false },
    { id = "moved", readiness = "exhausted", charge_marker = false, moved_this_turn = true,
        charged_this_turn = false, melee_this_turn = false, rout_moved_this_turn = false },
    { id = "charging", readiness = "tired", charge_marker = true, moved_this_turn = false,
        charged_this_turn = false, melee_this_turn = false, rout_moved_this_turn = false }
})
assert(cavalry.status == "ok" and #cavalry.updates == 1 and cavalry.updates[1].readiness == "ready")
assert(#cavalry.excluded == 2)

-- 7.5.9–7.5.10：清理冲锋、站起后的俯卧、移动指挥官与后方行军标记。
local cleanup = reform.cleanupMarkers({
    units = {
        { id = "u1", charge_marker = true, prone_marker = true, stood_up_in_maneuver = true,
            moved_this_turn = true, charged_this_turn = true, melee_this_turn = false, rout_moved_this_turn = false },
        { id = "u2", prone_marker = true, stood_up_in_maneuver = false }
    },
    commanders = { { id = "leader", moved_this_turn = true } },
    rear_march = { { id = "rm1", flipped = true, reached_destination = true } }
})
assert(cleanup.status == "ok")
assert(cleanup.units[1].charge_marker == false and cleanup.units[1].prone_marker == false)
assert(cleanup.units[1].moved_this_turn == false and cleanup.units[2].prone_marker == nil)
assert(cleanup.commanders[1].moved_this_turn == false)
assert(cleanup.rear_march[1].remove_rear_march_marker == true and cleanup.rear_march[1].flip_mu_marker == true)

-- :20 重整不刷新士气等级；:40 节点用重整前 PGD 快照统计，并且不推进时钟。
local reorg20 = reform.runReorganization({
    clock = { hour = 8, minute = 20, turn = 4 },
    stacks = {}, cavalry = {}, cleanup = { units = {}, commanders = {}, rear_march = {} }
})
assert(reorg20.status == "ok" and reorg20.morale_level_due == false and reorg20.morale_levels == nil)
local reorg40 = reform.runReorganization({
    clock = { hour = 8, minute = 40, turn = 5 },
    stacks = {}, cavalry = {}, cleanup = { units = {}, commanders = {}, rear_march = {} },
    morale_level_input = { track = russian, corps = {
        { corps = "II Corps", side = "russian", destroyed_battalions = 4, surrendered_battalions = 2, pgd_battalions = 4 }
    } }
})
assert(reorg40.status == "ok" and reorg40.morale_level_due == true)
assert(reorg40.morale_levels.corps[1].effective_level == 2 and reorg40.clock_advanced == false)

-- 7.6：只在所有阶段完成后推进 20 分；最后回合仅交由玩家判定胜负。
local next20 = reform.advanceClock({ hour = 8, minute = 0, turn = 1 }, { all_segments_complete = true })
assert(next20.clock.hour == 8 and next20.clock.minute == 20 and next20.clock.turn == 2)
local nextHour = reform.advanceClock({ hour = 8, minute = 40, turn = 3, last_turn = 3 }, { all_segments_complete = true })
assert(nextHour.clock.hour == 9 and nextHour.clock.minute == 0 and nextHour.clock.turn == 4)
assert(nextHour.scenario_end_pending == true and nextHour.scenario_ended == false)
assert(nextHour.winner == nil and nextHour.player_must_judge_victory == true)
assert(reform.advanceClock({ hour = 8, minute = 0, turn = 1 }, {}).reason
    == "all_segments_must_be_complete_before_clock_advance")

print("PASS: T22 reorganization recovery, mixed displacement, morale tracks, Old Guard, cavalry readiness and turn clock")
