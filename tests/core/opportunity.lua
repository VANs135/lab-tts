-- T08 影响区机会反应、T09 机会射击／防御射击、T10 方阵提醒与查表（通规 10、15.6、18.8、18.14、19.7）。
-- 全部为虚构编号与合成数据；方阵组建表为自造夹具，不含原版表值。
local morale = dofile("core/an_xxx/rules/morale.lua")
local opp = dofile("core/an_xxx/rules/opportunity.lua")(morale)

-- T08：影响区投射（10.1、10.1.2、12.9.1）-------------------------------------------
local front = opp.zones({ id = "e1", kind = "infantry", formation = "line", front = { "h2", { hex = "h3", allowed = false } } })
assert(front.status == "ok" and #front.zone == 1 and front.zone[1] == "h2" and front.blocked[1] == "h3")
assert(opp.zones({ id = "e2", kind = "infantry", formation = "march_column", front = { "h2" } }).reason == "march_column_has_no_zone")
assert(opp.zones({ id = "e3", kind = "cavalry", formation = "line", state = "pgd", front = { "h2" } }).reason == "pgd_has_no_zone")
-- morale.lua 的状态用词：disorder 仍投射影响区（10.1 只排除 PGD）；未知状态显式报错。
local disorderedZone = opp.zones({ id = "e3b", kind = "infantry", formation = "line", state = "disorder", front = { "h2" } })
assert(disorderedZone.status == "ok" and disorderedZone.zone[1] == "h2")
assert(opp.zones({ id = "e3c", kind = "infantry", formation = "line", state = "PGD", front = { "h2" } }).reason == "unknown_unit_state")
assert(opp.zones({ id = "e3d", kind = "infantry", formation = "line", state = "disordered", front = { "h2" } }).reason == "unknown_unit_state")
assert(opp.zones({ id = "e4", kind = "general", front = { "h2" } }).reason == "general_has_no_zone")
assert(opp.zones({ id = "e5", kind = "caisson", front = { "h2" } }).reason == "caisson_has_no_zone")
local limberedZone = opp.zones({ id = "e6", kind = "artillery", formation = "line", artillery_state = "limbered", front = { "h2" } })
assert(limberedZone.status == "none" and limberedZone.reason == "limbered_artillery_has_no_zone")
local dryZone = opp.zones({ id = "e7", kind = "artillery", formation = "line", artillery_state = "deployed", has_ammo = false, front = { "h2" } })
assert(dryZone.status == "none" and dryZone.reason == "no_ammo_supply_no_zone")
local readyZone = opp.zones({ id = "e8", kind = "artillery", formation = "line", artillery_state = "deployed", has_ammo = true, front = { "h2" } })
assert(readyZone.status == "ok" and readyZone.zone[1] == "h2")
-- 方阵相邻六格由调用方全部传入。
local squareZone = opp.zones({ id = "e9", kind = "infantry", formation = "square", front = { "h1", "h2", "h3", "h4", "h5", "h6" } })
assert(squareZone.status == "ok" and #squareZone.zone == 6)
assert(opp.zones({ id = "e10", kind = "infantry", formation = "line" }).status == "missing")
local allBlocked = opp.zones({ id = "e11", kind = "infantry", formation = "line", front = { { hex = "h2", allowed = false } } })
assert(allBlocked.status == "none" and allBlocked.reason == "zone_blocked_by_terrain" and allBlocked.blocked[1] == "h2")

local zones = {
    { unit = "e1", side = "RU", hex = "h1", arm = "infantry" },
    { unit = "e8", side = "RU", hex = "h1", arm = "artillery" },
    { unit = "c1", side = "RU", hex = "h1", arm = "cavalry" }
}
local mover = { id = "m1", side = "FR", kind = "infantry", formation = "line" }

-- 进入普通 ZOI 不触发机会射击。
local enter = opp.check({ mover = mover, action = "enter", from = "h0", to = "h1", zones = zones })
assert(enter.status == "ok" and enter.entered_zone == true)
assert(enter.opportunity_fire == false and enter.opportunity_reactions == false)
assert(#enter.fire_sources == 0 and #enter.reaction_sources == 0)

-- 变阵：按旧阵型在变阵前结算；骑兵 ZOI 只列机会冲锋候选，不产生机会射击。
local change = opp.check({ mover = mover, action = "formation_change", from = "h1", zones = zones })
assert(change.status == "ok" and change.opportunity_fire == true)
assert(change.at_hex == "h1" and change.formation == "line" and change.trace.rule == "10.1.3")
assert(#change.fire_sources == 2)
assert(change.opportunity_reactions == true and #change.reaction_sources == 1)
assert(change.reaction_sources[1].unit == "c1" and change.reaction_sources[1].kind == "opportunity_charge")

-- 同一格内消耗多点 MP 只触发一次机会反应（合并为一个火力来源清单）。
local inside = opp.check({ mover = mover, action = "inside_mp", from = "h1", mp_spent = 3, zones = zones })
assert(inside.opportunity_fire == true and #inside.fire_sources == 2 and inside.at_hex == "h1")

-- 离开：仍在原格（原位置、原阵型）遭到射击，目标格上的 ZOI 不算。
local leaveZones = {
    { unit = "e1", side = "RU", hex = "h1", arm = "infantry" },
    { unit = "e2", side = "RU", hex = "h2", arm = "infantry" }
}
local leave = opp.check({ mover = mover, action = "leave", from = "h1", to = "h2", zones = leaveZones })
assert(leave.status == "ok" and leave.opportunity_fire == true and leave.at_hex == "h1")
assert(#leave.fire_sources == 1 and leave.fire_sources[1].unit == "e1")

-- 改朝向不触发；仅当改向消耗 MP（多格横队摆转）才触发。
local turnFree = opp.check({ mover = mover, action = "facing_change", from = "h1", mp_paid = false, zones = zones })
assert(turnFree.status == "ok" and turnFree.opportunity_fire == false and turnFree.opportunity_reactions == false)
local turnPaid = opp.check({ mover = mover, action = "facing_change", from = "h1", mp_paid = true, zones = zones })
assert(turnPaid.status == "ok" and turnPaid.opportunity_fire == true and turnPaid.at_hex == "h1")
assert(opp.check({ mover = mover, action = "facing_change", from = "h1", zones = zones }).reason == "facing_mp_missing")

-- 仅因溃退离开：不触发机会反应，按 10.5 每堆叠每离开一个 ZOI 格损失 1 点；
-- 多个敌方堆叠投射同一格不叠加，同一格重复列出不重复计。
local retreatZones = {
    { unit = "e1", side = "RU", hex = "h1", arm = "infantry" },
    { unit = "e2", side = "RU", hex = "h1", arm = "infantry" },
    { unit = "e3", side = "RU", hex = "h1", arm = "artillery" }
}
local retreat = opp.check({
    mover = mover, action = "retreat_leave", left = { "h1", "h2", "h1" }, zones = retreatZones
})
assert(retreat.status == "ok" and retreat.trace.rule == "10.5")
assert(retreat.opportunity_fire == false and retreat.opportunity_reactions == false)
assert(retreat.retreat_loss == 1 and #retreat.lost_hexes == 1 and retreat.lost_hexes[1] == "h1")
-- 穿过友军单位时友军抵消影响区（10.5.1.1）。
local shielded = opp.check({
    mover = mover, action = "retreat_leave", left = { "h1" }, through_friendly = { h1 = true }, zones = retreatZones
})
assert(shielded.retreat_loss == 0 and shielded.cancelled_hexes[1] == "h1")

-- 将领不触发；缺少必要数据显式报缺。
local general = opp.check({ mover = { id = "g1", side = "FR", kind = "general" }, action = "inside_mp", from = "h1", zones = zones })
assert(general.status == "ok" and general.opportunity_fire == false and general.opportunity_reactions == false)
assert(opp.check({ mover = mover, action = "inside_mp", from = "h1" }).reason == "zones_missing")
local noFormation = opp.check({ mover = { id = "m2", side = "FR", kind = "infantry" }, action = "leave", from = "h1", to = "h2", zones = zones })
assert(noFormation.status == "missing" and noFormation.reason == "formation_missing")

-- T09：机会射击与普通防御射击（15.6、15.6.2、15.6.3、18.8、18.8.1、18.8.2、18.14）---
local function deployedArt(unit, firepower, extra)
    local attacker = {
        unit = unit, kind = "artillery", artillery_state = "deployed",
        has_ammo = true, base_firepower = firepower
    }
    for k, v in pairs(extra or {}) do attacker[k] = v end
    return attacker
end

-- 有弹放列炮兵对相邻目标机会射击：½ 强度、抵近右移两列、不耗弹。
local artOpp = opp.opportunityFire({ attackers = { deployedArt("a1", 6) }, adjacent = true })
assert(artOpp.status == "ok" and artOpp.halved == true)
assert(artOpp.effective_firepower.numerator == 6 and artOpp.effective_firepower.denominator == 2 and artOpp.effective_value == 3)
assert(artOpp.column_shift == 2 and artOpp.ammo_spent == false and #artOpp.ammo_consumed == 0)
local artFar = opp.opportunityFire({ attackers = { deployedArt("a1", 6) }, adjacent = false })
assert(artFar.column_shift == 0 and artFar.effective_value == 3)

-- 与步兵合并火力后减半；抵近列移只要炮兵参与即成立。
local mixed = opp.opportunityFire({
    attackers = { deployedArt("a1", 6), { unit = "i1", kind = "infantry", base_firepower = 4 } },
    adjacent = true
})
assert(mixed.effective_firepower.numerator == 10 and mixed.effective_firepower.denominator == 2 and mixed.effective_value == 5)
assert(mixed.column_shift == 2 and mixed.ammo_spent == false and #mixed.used == 2)

-- 无补给炮兵不能实施机会射击，提示原因；有步兵在则只把炮兵排除。
local dry = opp.opportunityFire({ attackers = { deployedArt("a2", 6, { has_ammo = false }) }, adjacent = true })
assert(dry.status == "missing" and dry.reason == "no_eligible_attackers")
assert(dry.prompts[1] == "artillery_no_ammo_supply" and dry.blocked[1].unit == "a2" and #dry.used == 0)
local dryMixed = opp.opportunityFire({
    attackers = { deployedArt("a2", 6, { has_ammo = false }), { unit = "i1", kind = "infantry", base_firepower = 5 } },
    adjacent = true
})
assert(dryMixed.status == "ok" and dryMixed.effective_value == 2.5 and dryMixed.column_shift == 0)
assert(dryMixed.blocked[1].reason == "artillery_no_ammo_supply" and dryMixed.prompts[1] == "artillery_no_ammo_supply")
assert(#dryMixed.used == 1 and dryMixed.used[1].unit == "i1")

-- 挂车炮兵不能射击；骑兵不能把散兵值用于机会射击（15.6.3）。
local limberedFire = opp.opportunityFire({
    attackers = { deployedArt("a3", 6, { artillery_state = "limbered" }) }, adjacent = false
})
assert(limberedFire.status == "missing" and limberedFire.blocked[1].reason == "artillery_limbered")
local cavalryFire = opp.opportunityFire({ attackers = { { unit = "c2", kind = "cavalry", base_firepower = 4 } }, adjacent = false })
assert(cavalryFire.status == "missing" and cavalryFire.blocked[1].reason == "cavalry_has_no_firepower")

-- 普通防御射击：不减半，按 18.14 扣弹 1；抵抗掷骰致混乱时仍享抵近（18.8.2）。
local def = opp.defensiveFire({
    attackers = { deployedArt("a1", 6, { state = "disordered" }) }, adjacent = true
})
assert(def.status == "ok" and def.trace.rule == "18.14")
assert(def.halved == false and def.effective_firepower.numerator == 6 and def.effective_firepower.denominator == 1 and def.effective_value == 6)
assert(def.column_shift == 2 and def.ammo_spent == true)
assert(#def.ammo_consumed == 1 and def.ammo_consumed[1].unit == "a1" and def.ammo_consumed[1].amount == 1)
local defInf = opp.defensiveFire({ attackers = { { unit = "i2", kind = "infantry", base_firepower = 3 } }, adjacent = true })
assert(defInf.status == "ok" and defInf.ammo_spent == false and defInf.column_shift == 0)

-- 缺相邻标注与缺弹药补给字段显式报缺，不默认成 0。
assert(opp.opportunityFire({ attackers = { deployedArt("a1", 6) } }).reason == "target_adjacent_missing")
assert(opp.opportunityFire({
    attackers = { { unit = "a1", kind = "artillery", artillery_state = "deployed", base_firepower = 6 } },
    adjacent = false
}).reason == "ammo_supply_missing")
assert(opp.fire({ attackers = { { unit = "i1", kind = "infantry", base_firepower = 4 } }, adjacent = false }).reason == "fire_kind_missing")
assert(opp.fire({ kind = "opportunity", attackers = { { unit = "i1", kind = "infantry", base_firepower = 4 } }, adjacent = false }).effective_value == 2)

-- T10：方阵提醒、尝试记录与查表（19.7、19.7.2、12.9.3）-----------------------------
local moveVoluntary = { id = "mv-1", kind = "voluntary", cavalry = { unit = "c1", side = "FR" } }
local infantryBase = {
    unit = "i1", side = "RU", kind = "infantry", formation = "line",
    strength = 4, distance = 2, limbered_artillery_stacked = false
}
local function with(overrides)
    local unit = {}
    for k, v in pairs(infantryBase) do unit[k] = v end
    for k, v in pairs(overrides or {}) do unit[k] = v end
    return unit
end
local function promptFor(unit, extra)
    local spec = { move = moveVoluntary, infantry = { unit } }
    if extra then
        spec.move = extra.move or spec.move
        spec.attempts = extra.attempts
    end
    return opp.squarePrompt(spec)
end

-- 玩家判 LOS：判明可见后才能尝试；未判时只提醒并等待玩家，不自行计算。
local pending = promptFor(with({}))
assert(pending.status == "ok" and pending.prompt == true and pending.trace.rule == "19.7")
assert(pending.candidates[1].unit == "i1" and pending.candidates[1].mode == "square")
assert(pending.candidates[1].los == "pending" and pending.candidates[1].needs_los == true)
assert(pending.candidates[1].eligible == true and pending.candidates[1].can_attempt == false)

-- 不必是冲锋目标；玩家判 LOS 通过后可尝试。
local clear = promptFor(with({ los = true, target_of_charge = false }))
assert(clear.prompt == true and #clear.candidates == 1)
assert(clear.candidates[1].los == "clear" and clear.candidates[1].needs_los == false)
assert(clear.candidates[1].eligible == true and clear.candidates[1].can_attempt == true)
assert(clear.candidates[1].target_of_charge == false)

-- 玩家判 LOS 不通过：不再提示可结方阵。
local blocked = promptFor(with({ los = false }))
assert(blocked.prompt == false and blocked.candidates[1].los == "blocked" and blocked.candidates[1].eligible == false)

-- 距离与阵型分支。
assert(#promptFor(with({ distance = 4, los = true })).candidates == 1, "distance 4 is within range")
assert(promptFor(with({ distance = 5, los = true })).excluded[1].reason == "beyond_4_hexes")
local fromColumn = promptFor(with({ formation = "column", distance = 1, los = true }))
assert(fromColumn.candidates[1].mode == "square" and fromColumn.candidates[1].rule == "19.7")
local fromSkirmish = promptFor(with({ formation = "skirmish", los = true }))
assert(fromSkirmish.candidates[1].mode == "reformed_square" and fromSkirmish.candidates[1].rule == "19.7.2")
local fromMarchColumn = promptFor(with({ formation = "march_column", los = true }))
assert(fromMarchColumn.candidates[1].mode == "reformed_square")
assert(promptFor(with({ formation = "square", los = true })).excluded[1].reason == "already_in_square")
assert(promptFor(with({ formation = "general", los = true })).excluded[1].reason == "general_order_auto_resist")

-- 不符合条件的步兵不提醒：混乱、与挂车炮兵堆叠、少于 3 个步兵兵力点、同方、非步兵。
assert(promptFor(with({ state = "disorder", los = true })).excluded[1].reason == "disordered_cannot_form_square")
assert(promptFor(with({ state = "pgd", los = true })).excluded[1].reason == "pgd_cannot_form_square")
assert(promptFor(with({ state = "good", los = true })).prompt == true)
assert(promptFor(with({ state = "PGD", los = true })).reason == "unknown_unit_state")
assert(promptFor(with({ limbered_artillery_stacked = true, los = true })).excluded[1].reason == "limbered_artillery_stacked")
assert(promptFor(with({ strength = 2, los = true })).excluded[1].reason == "below_minimum_3_points")
assert(promptFor(with({ side = "FR", los = true })).excluded[1].reason == "same_side")
assert(promptFor(with({ kind = "cavalry", los = true })).excluded[1].reason == "not_infantry")

-- 非自愿移动不提醒。
local involuntary = opp.squarePrompt({
    move = { id = "mv-0", kind = "involuntary", cavalry = { unit = "c1", side = "FR" } },
    infantry = { with({ los = true }) }
})
assert(involuntary.status == "ok" and involuntary.prompt == false and involuntary.reason == "involuntary_move_does_not_prompt")

-- 同一次移动或冲锋不重复尝试；大冲锋按 charge_id 视为一次。
local attempts = {}
local first = opp.recordSquareAttempt(attempts, "i1", moveVoluntary)
assert(first.ok and first.duplicate == false and #attempts == 1)
assert(opp.recordSquareAttempt(attempts, "i1", { id = "mv-1" }).duplicate == true and #attempts == 1)
local repeatMove = promptFor(with({ los = true }), { attempts = attempts })
assert(repeatMove.prompt == false)
assert(#repeatMove.candidates == 0 and repeatMove.excluded[1].reason == "already_attempted_for_this_move")

local moveNext = { id = "mv-2", kind = "voluntary", cavalry = { unit = "c1", side = "FR" } }
assert(promptFor(with({ los = true }), { move = moveNext, attempts = attempts }).prompt == true)

local chargeMove = { id = "mv-3", kind = "charge", charge_id = "chg-9", cavalry = { unit = "c1", side = "FR" } }
assert(opp.recordSquareAttempt(attempts, "i1", chargeMove).duplicate == false)
assert(opp.recordSquareAttempt(attempts, "i1", { id = "mv-4", kind = "charge", charge_id = "chg-9" }).duplicate == true)
local sameCharge = promptFor(with({ los = true }), {
    move = { id = "mv-4", kind = "charge", charge_id = "chg-9", cavalry = { unit = "c1", side = "FR" } },
    attempts = attempts
})
assert(sameCharge.prompt == false and sameCharge.excluded[1].reason == "already_attempted_for_this_move")
local otherCharge = promptFor(with({ los = true }), {
    move = { id = "mv-5", kind = "charge", charge_id = "chg-10", cavalry = { unit = "c1", side = "FR" } },
    attempts = attempts
})
assert(otherCharge.prompt == true)

-- 19.16 大冲锋：冲锋移动可只给 charge_id（无 id），登记与提醒都按同一键去重。
local bigCharge = { kind = "charge", charge_id = "chg-11", cavalry = { unit = "c1", side = "FR" } }
local bigAttempts = {}
assert(opp.recordSquareAttempt(bigAttempts, "i1", bigCharge).duplicate == false)
assert(opp.recordSquareAttempt(bigAttempts, "i1", { kind = "charge", charge_id = "chg-11" }).duplicate == true)
local bigPrompt = promptFor(with({ los = true }), { move = bigCharge, attempts = bigAttempts })
assert(bigPrompt.status == "ok" and bigPrompt.prompt == false)
assert(bigPrompt.excluded[1].reason == "already_attempted_for_this_move")
local bigPromptFresh = promptFor(with({ los = true }), { move = bigCharge, attempts = {} })
assert(bigPromptFresh.status == "ok" and bigPromptFresh.prompt == true)
assert(opp.squarePrompt({
    move = { kind = "charge", cavalry = { unit = "c1", side = "FR" } },
    infantry = { with({ los = true }) }
}).reason == "charge_id_missing")
assert(opp.squarePrompt({
    move = { id = "mv-1", kind = "voluntary", charge_id = "", cavalry = { unit = "c1", side = "FR" } },
    infantry = { with({ los = true }) }
}).reason == "charge_id_must_be_non_empty_string")

-- 选尝试后按国籍与距离查方阵结成表（19.7.1；自造合成表，不含原版表值）。
-- 同一国籍与距离按修正后骰点落入不同范围；范围端点都是合法有序双骰（11–66）。
local function squareFixture()
    return {
        id = "synthetic-square-test",
        version = "1",
        cells = {
            FR = {
                [1] = {
                    { kind = "square", from = 11, to = 16 },
                    { kind = "disorder", from = 21, to = 35 },
                    { kind = "pgd", from = 36, to = 66 }
                },
                [2] = {
                    { kind = "square", from = 11, to = 26 },
                    { kind = "disorder", from = 31, to = 41 },
                    { kind = "pgd", from = 42, to = 66 }
                },
                [3] = {
                    { kind = "square", from = 11, to = 16 },
                    { kind = "pgd", from = 26, to = 66 }
                },
                [4] = { { kind = "pgd", from = 11, to = 66 } }
            },
            RU = { [2] = { { kind = "square", from = 11, to = 66 } } },
            BAD = { [1] = { { kind = "boom", from = 11, to = 66 } } },
            OVERLAP = { [1] = {
                { kind = "square", from = 11, to = 21 },
                { kind = "disorder", from = 16, to = 31 }
            } },
            REVERSED = { [1] = { { kind = "square", from = 26, to = 11 } } },
            BAD_ENDPOINT = { [1] = { { kind = "square", from = 11, to = 57 } } },
            EMPTY = { [1] = {} },
            OLD = { [1] = { kind = "square" } }
        }
    }
end
local lowDice = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 1, dice = 15 })
assert(lowDice.status == "result" and lowDice.outcome == "square" and lowDice.formed == true)
assert(lowDice.disordered == false and lowDice.pgd == false)
assert(lowDice.trace.modified_dice == 15 and lowDice.trace.rule == "19.7.1" and lowDice.trace.table_id == "synthetic-square-test")
assert(lowDice.range.kind == "square" and lowDice.range.from == 11 and lowDice.range.to == 16)
local midDice = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 1, dice = 21 })
assert(midDice.outcome == "disorder" and midDice.disordered == true)
local highDice = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 1, dice = 36 })
assert(highDice.outcome == "pgd" and highDice.pgd == true)
local shiftedSquare = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 2, dice = 26, dice_shift = 1 })
assert(shiftedSquare.outcome == "disorder" and shiftedSquare.disordered == true)
assert(shiftedSquare.trace.modified_dice == 31 and shiftedSquare.range.from == 31)
local routed = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 4, dice = 21 })
assert(routed.outcome == "pgd" and routed.pgd == true)
local ruSquare = opp.squareTable({ table = squareFixture(), nationality = "RU", distance = 2, dice = 22 })
assert(ruSquare.outcome == "square" and ruSquare.formed == true)

-- 方阵结成表表注：修正后骰点超过 66 的按 66 处理（如 64 + 6、65 + 3、66 + 1 均落到 66）。
local cappedA = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 2, dice = 64, dice_shift = 6 })
assert(cappedA.status == "result" and cappedA.outcome == "pgd")
assert(cappedA.trace.modified_dice == 66 and cappedA.trace.dice_index == 35)
assert(cappedA.trace.dice_clamped == "above_66")
local cappedB = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 2, dice = 65, dice_shift = 3 })
assert(cappedB.status == "result" and cappedB.outcome == "pgd" and cappedB.trace.modified_dice == 66)
local cappedC = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 4, dice = 66, dice_shift = 1 })
assert(cappedC.status == "result" and cappedC.outcome == "pgd" and cappedC.trace.modified_dice == 66)
local notCapped = opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 2, dice = 66 })
assert(notCapped.status == "result" and notCapped.trace.modified_dice == 66 and notCapped.trace.dice_clamped == nil)

-- 缺表、缺行、缺格、范围未覆盖、越界显式报缺；范围重叠/端点非法/旧格式显式报错。
assert(opp.squareTable({ nationality = "FR", distance = 1, dice = 34 }).reason == "table_missing")
assert(opp.squareTable({ table = squareFixture(), distance = 1, dice = 34 }).reason == "nationality_missing")
assert(opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 5, dice = 34 }).status == "invalid")
assert(opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 3, dice = 21 }).reason == "square_table_result_missing")
assert(opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 3, dice = 34, mode = "reformed" }).reason == "square_table_handles_19_7_1_only")
assert(opp.squareTable({ table = { id = "no-cells" }, nationality = "FR", distance = 1, dice = 34 }).reason == "table_cells_missing")
assert(opp.squareTable({ table = squareFixture(), nationality = "AU", distance = 1, dice = 34 }).reason == "nationality_row_missing")
assert(opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 1, dice = 47 }).status == "invalid")
assert(opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 1, dice = 57 }).status == "invalid")
assert(opp.squareTable({ table = squareFixture(), nationality = "FR", distance = 1, dice = 11, dice_shift = -1 }).reason == "dice_shift_out_of_range")
assert(opp.squareTable({ table = squareFixture(), nationality = "BAD", distance = 1, dice = 34 }).reason == "unknown_square_range_kind")
assert(opp.squareTable({ table = squareFixture(), nationality = "OVERLAP", distance = 1, dice = 34 }).reason == "square_ranges_not_ascending_or_overlap")
assert(opp.squareTable({ table = squareFixture(), nationality = "REVERSED", distance = 1, dice = 34 }).reason == "square_range_from_after_to")
assert(opp.squareTable({ table = squareFixture(), nationality = "BAD_ENDPOINT", distance = 1, dice = 34 }).reason == "square_range_endpoints_must_be_ordered_2d6")
assert(opp.squareTable({ table = squareFixture(), nationality = "EMPTY", distance = 1, dice = 34 }).reason == "square_cell_must_be_a_range_list")
assert(opp.squareTable({ table = squareFixture(), nationality = "OLD", distance = 1, dice = 34 }).reason == "square_cell_must_be_a_range_list")

-- 19.7.2 组成重整方阵：士气检定 + 距离修正（失败结果按距离）+ 道路纵队每部署格修正（自造合成表）。
local function reformedFixture()
    return {
        id = "synthetic-reformed-test",
        version = "1",
        road_column_per_hex = -2,
        cells = {
            [1] = { modifier = -4, failure = "pgd" },
            [2] = { modifier = -3, failure = "pgd" },
            [3] = { modifier = -2, failure = "disorder" },
            [4] = { modifier = -1, failure = "disorder" }
        }
    }
end
local function reformedSpec(extra)
    local spec = {
        table = reformedFixture(), event_id = "E-RS-1", distance = 4, dice = 26,
        stack = { { id = "inf", morale = 24, state = "good" } }
    }
    if extra then for k, v in pairs(extra) do spec[k] = v end end
    return spec
end
-- 26 的序号 11，距离 4 修正 -1 得 10，超过士气 24（序号 9）→ 通过成方阵；多格单位合并至 1 格。
local reformedPass = opp.reformedSquare(reformedSpec())
assert(reformedPass.status == "result" and reformedPass.rule == "19.7.2")
assert(#reformedPass.passed == 1 and reformedPass.passed[1] == "inf" and #reformedPass.failed == 0)
assert(reformedPass.outcomes[1].outcome == "square" and reformedPass.outcomes[1].formed == true)
assert(reformedPass.outcomes[1].collapse_to_one_hex == true)
assert(reformedPass.morale.results[1].total_modifier == -1)
-- 21 的序号 6，减 1 得 5，未超过 24 → 失败，距离 4 的失败结果为混乱。
local reformedDisorder = opp.reformedSquare(reformedSpec({ event_id = "E-RS-2", dice = 21 }))
assert(reformedDisorder.outcomes[1].outcome == "disorder" and reformedDisorder.outcomes[1].disordered == true)
-- 邻近格（distance=1）修正 -4，失败结果为 PGD。
local reformedPgd = opp.reformedSquare(reformedSpec({ event_id = "E-RS-3", distance = 1, dice = 26 }))
assert(reformedPgd.outcomes[1].outcome == "pgd" and reformedPgd.outcomes[1].pgd == true)
-- 精英（士气 13）按 20.1.2 不适用负修正：21 的序号 6 仍超过 13（序号 2）→ 成方阵。
local eliteReformed = opp.reformedSquare(reformedSpec({
    event_id = "E-RS-4", distance = 1, dice = 21,
    stack = { { id = "garde", morale = 13, state = "good" } }
}))
assert(eliteReformed.outcomes[1].outcome == "square" and eliteReformed.morale.results[1].total_modifier == 0)
-- 道路纵队：每部署格 -2。31 的序号 12，仅距离 4 修正 -1 时 11 > 9 通过；
-- 加 2 个部署格修正 -4 后总修正 -5，7 ≤ 9 失败。
local noRoad = opp.reformedSquare(reformedSpec({ event_id = "E-RS-5", dice = 31 }))
assert(noRoad.outcomes[1].outcome == "square")
local withRoad = opp.reformedSquare(reformedSpec({
    event_id = "E-RS-6", dice = 31,
    stack = { { id = "inf", morale = 24, state = "good", road_column_hexes = 2 } }
}))
assert(withRoad.outcomes[1].outcome == "disorder" and withRoad.morale.results[1].total_modifier == -5)
-- 同堆叠部分通过部分失败：上层通过 +3 传给下层；下层仍失败时只位移失败者（11.1.5）。
local mixedReformed = opp.reformedSquare(reformedSpec({
    event_id = "E-RS-7", dice = 26,
    stack = {
        { id = "top", morale = 16, state = "good" },
        { id = "bottom", morale = 36, state = "good" }
    }
}))
assert(mixedReformed.mixed == true and #mixedReformed.passed == 1 and mixedReformed.passed[1] == "top")
assert(#mixedReformed.failed == 1 and mixedReformed.failed[1] == "bottom")
assert(mixedReformed.displace[1] == "bottom")
assert(mixedReformed.outcomes[1].outcome == "square" and mixedReformed.outcomes[2].outcome == "disorder")
-- 缺项/非法显式报错。
assert(opp.reformedSquare({ table = reformedFixture(), distance = 4, dice = 26, stack = { { id = "inf", morale = 24, state = "good" } } }).reason == "event_id_missing")
assert(opp.reformedSquare({ event_id = "E-RS-x", distance = 4, dice = 26, stack = { { id = "inf", morale = 24, state = "good" } } }).reason == "table_missing")
assert(opp.reformedSquare(reformedSpec({ distance = 5 })).status == "invalid")
assert(opp.reformedSquare(reformedSpec({ dice = 47 })).reason == "dice_must_be_an_ordered_2d6_value")
assert(opp.reformedSquare(reformedSpec({ table = { id = "bad", cells = {} } })).reason == "reformed_square_cell_missing")
assert(opp.reformedSquare(reformedSpec({ table = {
    cells = { [4] = { modifier = -1, failure = "boom" } }
} })).reason == "unknown_reformed_square_failure")
assert(opp.reformedSquare(reformedSpec({
    stack = { { id = "inf", morale = 24, road_column_hexes = 2 } },
    table = { cells = { [4] = { modifier = -1, failure = "disorder" } } }
})).reason == "road_column_modifier_missing")
assert(opp.reformedSquare(reformedSpec({
    stack = { { id = "inf", morale = 24, road_column_hexes = -1 } }
})).status == "invalid")

print("PASS: T08 ZOI opportunity reactions and retreat loss, T09 opportunity/defensive fire, T10 square prompt and table")
