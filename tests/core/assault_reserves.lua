local reservesFactory = dofile("core/an_xxx/rules/assault_reserves.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local moved = 0
local reserves = reservesFactory.make({
    morale = morale,
    move = function(candidate, path)
        moved = moved + 1
        return { status = "ok", destination = candidate.destination.hex, opportunity_resolved = true }
    end
})
local function candidate(id, mp, cost, moraleValue)
    return {
        id = id, kind = "infantry", formation = "line", in_enemy_influence = false,
        in_commitment_zone = true, printed_mp = mp, path_cost = cost,
        path = {
            { hex = "P1", in_commitment_zone = true, enemy_occupied = false,
                enemy_influence = false, generic_formation_terrain = false },
            { hex = "P2", in_commitment_zone = true, enemy_occupied = false,
                enemy_influence = true, adjacent_to_round1 = true, generic_formation_terrain = false }
        },
        destination = { hex = "P2", empty = true, stack_legal = true },
        stack = { { id = id, kind = "infantry", morale = moraleValue, state = "good" } }
    }
end
local good, tooFar = candidate("R1", 8, 4, 65), candidate("R2", 8, 5, 65)
local listed = reservesFactory.list({ good, tooFar })
assert(listed.status == "ok" and #listed.eligible == 1 and listed.rejected[1].reason == "path_exceeds_half_mp")
local prompt = reserves.commit({ side = "attacker", candidates = { good }, event_id = "T13" })
assert(prompt.status == "pending" and prompt.pending_choice.candidates[1].id == "R1")
local committed = reserves.commit({
    side = "attacker", candidates = { good }, choices = { "R1" },
    dice_by_id = { R1 = 66 }, event_id = "T13"
})
assert(committed.status == "ok" and #committed.committed == 1 and moved == 1)
local failed = reserves.commit({
    side = "defender", candidates = { candidate("R3", 8, 4, 66) }, choices = { "R3" },
    dice_by_id = { R3 = 66 }, event_id = "T13"
})
assert(failed.status == "ok" and #failed.failed == 1 and moved == 1)

-- 投入路线存在多个合法选择时挂起；恢复后复用已完成的士气检定，不重复掷骰。
local moraleCalls, moveCalls = 0, 0
local countedMorale = {
    newEvent = morale.newEvent,
    addReason = morale.addReason,
    resolve = function(event, spec)
        moraleCalls = moraleCalls + 1
        return morale.resolve(event, spec)
    end
}
local pendingReserves = reservesFactory.make({
    morale = countedMorale,
    move = function(candidate, path)
        moveCalls = moveCalls + 1
        if moveCalls == 1 then
            return { status = "pending", reason = "reserve_route_choice_required",
                pending_choice = { decision_id = "reserve_route", options = { "P2", "P3" } } }
        end
        return { status = "ok", destination = "P3" }
    end
})
local reserveState = {}
local reserveInput = {
    side = "attacker", candidates = { candidate("R4", 8, 4, "-") },
    choices = { "R4" }, dice_by_id = { R4 = 11 }, event_id = "T13-R4",
    state = reserveState
}
local routePending = pendingReserves.commit(reserveInput)
assert(routePending.status == "pending"
    and routePending.pending_choice.decision_id == "reserve_route")
assert(moraleCalls == 1 and moveCalls == 1)
local routeCommitted = pendingReserves.commit(reserveInput)
assert(routeCommitted.status == "ok" and #routeCommitted.committed == 1)
assert(moraleCalls == 1 and moveCalls == 2)

print("PASS: T13 reserve eligibility, player route decisions, commitment check and resumable move callback")
