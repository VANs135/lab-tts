local cavalry = dofile("core/an_xxx/rules/cavalry.lua")

-- ---------------------------------------------------------------------------
-- 19.17／19.18／19.19：反应冲锋、机会冲锋与反应移动的资格（#92）
-- 触发格、路径、落点与骰点全部由用例显式给出；缺项必须报 missing，不得默认放行。
-- 本文件独立于 tests/core/cavalry.lua，避免主文件局部变量超过 Lua 5.5 的 200 上限。
-- ---------------------------------------------------------------------------

local checks = 0
local function ok(value, what)
    checks = checks + 1
    assert(type(value) == "table", "expected a result table for " .. what)
end

local function makeUnit(id, side, kind, extra)
    local record = { id = id, side = side, kind = kind }
    if extra then
        for key, value in pairs(extra) do record[key] = value end
    end
    return record
end

local function cavalryUnit(id, side, extra)
    local base = { formation = "line", readiness = "ready", cavalry_class = "light",
        printed_movement = 14, printed_melee = 20, state = "good" }
    if extra then
        for key, value in pairs(extra) do base[key] = value end
    end
    return makeUnit(id, side, "cavalry", base)
end

local function withPatch(base, patch)
    local out = {}
    for key, value in pairs(base) do out[key] = value end
    for key, value in pairs(patch or {}) do
        if type(value) == "table" and type(out[key]) == "table" then
            local merged = {}
            for k, v in pairs(out[key]) do merged[k] = v end
            for k, v in pairs(value) do merged[k] = v end
            out[key] = merged
        else
            out[key] = value
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- 19.17 反应冲锋
-- ---------------------------------------------------------------------------

local rcRider = cavalryUnit("cv-rc", "FR")
local rcCharger = cavalryUnit("cv-rc-charger", "RU", { hex = "f2" })
local rcBase = {
    rider = rcRider,
    trigger = { kind = "charge_move", mover = rcCharger, zone = { hex = "f2", depth = 2 } },
    contact = false, participant = false,
    attempt_key = "stack-a|charger-b", attempts = {}, target_reaction_taken = false,
    meeting = { distance = 3, rider_moves = 1, charger_moves = 2, rider_mp = 1,
        rider_zone_clear = true, charger_zone_clear = true, forbidden_terrain_clear = true,
        stacking_clear = true, both_fronts = true }
}

local rc = cavalry.reactionCharge(withPatch(rcBase, {}))
ok(rc, "19.17 reaction charge")
assert(rc.status == "ok", rc.reason)
assert(rc.attacker == "reaction_rider" and rc.readiness_loss == 1,
    "19.17.2 反应骑兵为进攻方，参与近战后失去一级备战度")
assert(rc.charger_must_accept == true and rc.pre_charge_retreat_forbidden == true)

local rcEven = cavalry.reactionCharge(withPatch(rcBase, { meeting = { distance = 4, rider_moves = 2, charger_moves = 2, rider_mp = 2 } }))
assert(rcEven.status == "ok", "偶数距离双方等距移动")
local rcEvenBad = cavalry.reactionCharge(withPatch(rcBase, { meeting = { distance = 4, rider_moves = 1, charger_moves = 3 } }))
assert(rcEvenBad.status == "invalid" and rcEvenBad.reason == "even_gap_moves_must_be_equal", rcEvenBad.reason)
local rcOddBad = cavalry.reactionCharge(withPatch(rcBase, { meeting = { distance = 5, rider_moves = 3, charger_moves = 2, rider_mp = 3 } }))
assert(rcOddBad.status == "invalid" and rcOddBad.reason == "odd_gap_charger_moves_one_more_hex", rcOddBad.reason)
local rcGap = cavalry.reactionCharge(withPatch(rcBase, { meeting = { rider_moves = 1, charger_moves = 1 } }))
assert(rcGap.status == "invalid" and rcGap.reason == "meeting_moves_must_close_the_gap", rcGap.reason)
local rcFiveMp = cavalry.reactionCharge(withPatch(rcBase, { meeting = { distance = 5, rider_moves = 2, charger_moves = 3, rider_mp = 6 } }))
assert(rcFiveMp.status == "none" and rcFiveMp.reason == "reaction_charge_exceeds_5mp", rcFiveMp.reason)
local rcNoMeetingSpec = withPatch(rcBase, {})
rcNoMeetingSpec.meeting = nil
local rcNoMeeting = cavalry.reactionCharge(rcNoMeetingSpec)
assert(rcNoMeeting.status == "missing" and rcNoMeeting.reason == "reaction_meeting_geometry_missing", rcNoMeeting.reason)
local rcContact = cavalry.reactionCharge(withPatch(rcBase, { contact = true }))
assert(rcContact.status == "none" and rcContact.reason == "contacted_unit_cannot_reaction_charge", rcContact.reason)
local rcParticipant = cavalry.reactionCharge(withPatch(rcBase, { participant = true }))
assert(rcParticipant.status == "none" and rcParticipant.reason == "unit_already_participating_in_charge", rcParticipant.reason)
local rcAttempted = cavalry.reactionCharge(withPatch(rcBase, { attempts = { ["stack-a|charger-b"] = true } }))
assert(rcAttempted.status == "none" and rcAttempted.reason == "one_reaction_attempt_per_trigger", rcAttempted.reason)
local rcTaken = cavalry.reactionCharge(withPatch(rcBase, { target_reaction_taken = true }))
assert(rcTaken.status == "none" and rcTaken.reason == "target_already_reacted_against", rcTaken.reason)
local rcNoFlagSpec = withPatch(rcBase, {})
rcNoFlagSpec.contact = nil
local rcNoFlag = cavalry.reactionCharge(rcNoFlagSpec)
assert(rcNoFlag.status == "missing" and rcNoFlag.reason == "contact_missing", "布尔缺项不能当 false")
local rcTerrain = cavalry.reactionCharge(withPatch(rcBase, { meeting = { forbidden_terrain_clear = false } }))
assert(rcTerrain.status == "none" and rcTerrain.reason == "prohibited_terrain_on_reaction_path", rcTerrain.reason)
local rcExhausted = cavalry.reactionCharge(withPatch(rcBase, { rider = cavalryUnit("cv-rc-ex", "FR", { readiness = "exhausted" }) }))
assert(rcExhausted.status == "none" and rcExhausted.reason == "exhausted_cannot_reaction_charge", rcExhausted.reason)
local rcMove = cavalry.reactionCharge(withPatch(rcBase, { trigger = { kind = "move" } }))
assert(rcMove.status == "invalid" and rcMove.reason == "reaction_charge_requires_charge_movement", rcMove.reason)
local rcHeavy = cavalryUnit("cv-rc-heavy", "FR", { printed_movement = 12, cavalry_class = "heavy" })
local rcDeep = cavalry.reactionCharge(withPatch(rcBase, { rider = rcHeavy, trigger = { zone = { hex = "f2", depth = 4 } } }))
assert(rcDeep.status == "invalid" and rcDeep.reason == "trigger_zone_beyond_reaction_depth",
    "19.17.1 重骑兵反应区 3 格，第 4 格不合格")
local rcHeavyOk = cavalry.reactionCharge(withPatch(rcBase, { rider = rcHeavy, trigger = { zone = { hex = "f2", depth = 3 } } }))
assert(rcHeavyOk.status == "ok", rcHeavyOk.reason)

-- ---------------------------------------------------------------------------
-- 19.18 机会冲锋
-- ---------------------------------------------------------------------------

local ocRider = cavalryUnit("cv-oc", "FR")
local ocMover = makeUnit("inf-oc", "RU", "infantry", { hex = "g1" })
local ocBase = {
    rider = ocRider,
    trigger = { kind = "inside_mp", mover = ocMover, zone = { hex = "g1", depth = 1 } },
    rider_charging = false, target_square_attempt = false, target_reform_attempt = false,
    target_retreating = false, reaction_move_chosen = false,
    attempt_key = "stack-c|mover-d", attempts = {}, target_reaction_taken = false,
    move = { adjacent_before = false, adjacent_after = true, move_hexes = 1 }
}

local oc = cavalry.opportunityCharge(withPatch(ocBase, {}))
ok(oc, "19.18 opportunity charge")
assert(oc.status == "ok", oc.reason)
assert(oc.target_mp_locked == true and oc.square_forbidden == true and oc.skirmish_reform_forbidden == true,
    "19.18.3/19.18.5 目标不得再耗 MP、不得结方阵或收拢")
assert(oc.failure_has_no_penalty == true, "未通过士气检定不会混乱")

local ocAdjacent = cavalry.opportunityCharge(withPatch(ocBase, { move = { adjacent_before = true, adjacent_after = true, move_hexes = 0 } }))
assert(ocAdjacent.status == "ok" and ocAdjacent.move_hexes == 0, "19.18.4 已相邻则不移动")
local ocAdjacentBad = cavalry.opportunityCharge(withPatch(ocBase, { move = { adjacent_before = true, adjacent_after = true, move_hexes = 1 } }))
assert(ocAdjacentBad.status == "invalid" and ocAdjacentBad.reason == "adjacent_target_requires_no_move", ocAdjacentBad.reason)
local ocFarBad = cavalry.opportunityCharge(withPatch(ocBase, { move = { move_hexes = 0, adjacent_after = false } }))
assert(ocFarBad.status == "invalid" and ocFarBad.reason == "opportunity_charge_must_end_adjacent", ocFarBad.reason)
local ocTwoHex = cavalry.opportunityCharge(withPatch(ocBase, { move = { move_hexes = 2 } }))
assert(ocTwoHex.status == "invalid" and ocTwoHex.reason == "opportunity_charge_moves_at_most_one_hex", ocTwoHex.reason)
local ocDisorder = cavalry.opportunityCharge(withPatch(ocBase, { rider = cavalryUnit("cv-oc-dis", "FR", { state = "disorder" }) }))
assert(ocDisorder.status == "none" and ocDisorder.reason == "opportunity_charge_requires_good_order", ocDisorder.reason)
local ocSquare = cavalry.opportunityCharge(withPatch(ocBase, { target_square_attempt = true }))
assert(ocSquare.status == "none" and ocSquare.reason == "target_cannot_form_square_against_opportunity_charge", ocSquare.reason)
local ocReform = cavalry.opportunityCharge(withPatch(ocBase, { target_reform_attempt = true }))
assert(ocReform.status == "none" and ocReform.reason == "target_cannot_reform_against_opportunity_charge", ocReform.reason)
local ocChargeMove = cavalry.opportunityCharge(withPatch(ocBase, { trigger = { kind = "charge_move" } }))
assert(ocChargeMove.status == "invalid" and ocChargeMove.reason == "charge_movement_uses_reaction_charge", ocChargeMove.reason)
local ocDeep = cavalry.opportunityCharge(withPatch(ocBase, { trigger = { zone = { hex = "g1", depth = 3 } } }))
assert(ocDeep.status == "invalid" and ocDeep.reason == "trigger_zone_beyond_reaction_depth",
    "19.18.2 机会冲锋区深度仅 2 格")
local ocBoth = cavalry.opportunityCharge(withPatch(ocBase, { reaction_move_chosen = true }))
assert(ocBoth.status == "none" and ocBoth.reason == "single_trigger_allows_charge_or_move_only", ocBoth.reason)
local ocAttempted = cavalry.opportunityCharge(withPatch(ocBase, { attempts = { ["stack-c|mover-d"] = true } }))
assert(ocAttempted.status == "none" and ocAttempted.reason == "one_reaction_attempt_per_trigger", ocAttempted.reason)
local ocCharging = cavalry.opportunityCharge(withPatch(ocBase, { rider_charging = true }))
assert(ocCharging.status == "none" and ocCharging.reason == "charging_rider_cannot_opportunity_charge", ocCharging.reason)
local ocSameSide = cavalry.opportunityCharge(withPatch(ocBase, { trigger = { mover = makeUnit("inf-fr", "FR", "infantry", { hex = "g1" }) } }))
assert(ocSameSide.status == "invalid" and ocSameSide.reason == "opportunity_charge_requires_enemy_mover", ocSameSide.reason)
local ocCavalryTarget = cavalry.opportunityCharge(withPatch(ocBase, { trigger = { mover = cavalryUnit("cv-ru", "RU", { hex = "g1" }) } }))
assert(ocCavalryTarget.status == "ok", "19.18.3 目标可以是骑兵")

-- ---------------------------------------------------------------------------
-- 19.19 反应移动
-- ---------------------------------------------------------------------------

local rmRider = cavalryUnit("cv-rm", "FR")
local rmMover = makeUnit("art-rm", "RU", "artillery", { hex = "i3" })
local rmBase = {
    rider = rmRider,
    trigger = { kind = "inside_mp", mover = rmMover, zone = { hex = "i3", depth = 1 },
        voluntary = true, adjacent_intent = false },
    enemy_cavalry_zoc = false, opportunity_charge_chosen = false,
    move = { mp_spent = 8, available_mp = 14, stacking_clear = true }
}

local rm = cavalry.reactionMove(withPatch(rmBase, {}))
ok(rm, "19.19 reaction move")
assert(rm.status == "ok", rm.reason)
assert(rm.ends_exhausted == true and rm.ends_readiness == "exhausted",
    "19.19.3 超过半数移动力以力竭结束")
local rmHalf = cavalry.reactionMove(withPatch(rmBase, { move = { mp_spent = 7 } }))
assert(rmHalf.status == "ok" and rmHalf.ends_exhausted == false and rmHalf.ends_readiness == "ready",
    "恰好半数不触发力竭（超过半数才触发）")
local rmZoc = cavalry.reactionMove(withPatch(rmBase, { enemy_cavalry_zoc = true }))
assert(rmZoc.status == "none" and rmZoc.reason == "reaction_move_forbidden_inside_enemy_cavalry_zoc", rmZoc.reason)
local rmPgd = cavalry.reactionMove(withPatch(rmBase, { rider = cavalryUnit("cv-rm-pgd", "FR", { state = "pgd" }) }))
assert(rmPgd.status == "none" and rmPgd.reason == "pgd_cannot_reaction_move", rmPgd.reason)
local rmCavalryMover = cavalry.reactionMove(withPatch(rmBase, { trigger = { mover = cavalryUnit("cv-rm-ru", "RU", { hex = "i3" }) } }))
assert(rmCavalryMover.status == "none" and rmCavalryMover.reason == "reaction_move_only_against_infantry_or_artillery",
    rmCavalryMover.reason)
local rmChargeChosen = cavalry.reactionMove(withPatch(rmBase, { opportunity_charge_chosen = true }))
assert(rmChargeChosen.status == "none" and rmChargeChosen.reason == "single_trigger_allows_charge_or_move_only",
    rmChargeChosen.reason)
local rmGeneral = cavalry.reactionMove(withPatch(rmBase, { move = { general_formation_hex = "h5", stopped_at = "h6" } }))
assert(rmGeneral.status == "invalid" and rmGeneral.reason == "reaction_move_must_stop_at_first_general_formation_hex",
    rmGeneral.reason)
local rmTooFar = cavalry.reactionMove(withPatch(rmBase, { move = { mp_spent = 15 } }))
assert(rmTooFar.status == "invalid" and rmTooFar.reason == "reaction_move_exceeds_available_mp", rmTooFar.reason)
local rmStacking = cavalry.reactionMove(withPatch(rmBase, { move = { stacking_clear = false } }))
assert(rmStacking.status == "none" and rmStacking.reason == "reaction_move_would_violate_stacking", rmStacking.reason)
local rmNoVoluntary = cavalry.reactionMove(withPatch(rmBase, { trigger = { voluntary = false, adjacent_intent = false } }))
assert(rmNoVoluntary.status == "none"
    and rmNoVoluntary.reason == "reaction_move_requires_voluntary_mp_or_adjacent_intent", rmNoVoluntary.reason)

-- 触发格必须与被移动单位所在格同格；区归属不得由调用方口头指定。
local rcNoHexMover = withPatch(rcCharger, {})
rcNoHexMover.hex = nil
local rcNoHex = cavalry.reactionCharge(withPatch(rcBase, { trigger = { mover = rcNoHexMover } }))
assert(rcNoHex.status == "missing" and rcNoHex.reason == "trigger_mover_hex_missing", rcNoHex.reason)
local rcWrongHex = cavalry.reactionCharge(withPatch(rcBase, { trigger = { zone = { hex = "e9", depth = 2 } } }))
assert(rcWrongHex.status == "invalid" and rcWrongHex.reason == "trigger_zone_must_contain_the_moving_unit",
    rcWrongHex.reason)
local rmWrongHex = cavalry.reactionMove(withPatch(rmBase, { trigger = { zone = { hex = "j7", depth = 1 } } }))
assert(rmWrongHex.status == "invalid" and rmWrongHex.reason == "trigger_zone_must_contain_the_moving_unit",
    rmWrongHex.reason)
local rmDeepZone = cavalry.reactionMove(withPatch(rmBase, { trigger = { zone = { hex = "i3", depth = 3 } } }))
assert(rmDeepZone.status == "invalid" and rmDeepZone.reason == "trigger_zone_beyond_reaction_depth", rmDeepZone.reason)
local rmNoZoneSpec = withPatch(rmBase, {})
rmNoZoneSpec.trigger = withPatch(rmBase.trigger, {})
rmNoZoneSpec.trigger.zone = nil
local rmNoZone = cavalry.reactionMove(rmNoZoneSpec)
assert(rmNoZone.status == "missing" and rmNoZone.reason == "trigger_zone_missing", rmNoZone.reason)

print("PASS: cavalry reaction qualification cases (19.17 reaction charge / 19.18 opportunity charge / "
    .. "19.19 reaction move), " .. checks .. " result tables, missing/invalid never coerced to 0/false")