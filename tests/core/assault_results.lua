local resultsFactory = dofile("core/an_xxx/rules/assault_results.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local opportunityFactory = dofile("core/an_xxx/rules/opportunity.lua")
local opportunity = opportunityFactory(dofile("core/an_xxx/rules/morale.lua"))
local removed, retreated, moved, reacted = 0, 0, 0, 0
local retreatModes = {}
local commanderInjury = nil
local unit = {
    id = "D1", kind = "infantry", side = "defender", state = "good",
    formation = "line", strength = 4, base = 4, echelon = "battalion",
    melee = 8, fire = 2
}
local adapter = resultsFactory.make({
    casualty = casualty, opportunity = opportunity,
    plan_retreat = function(ctx, stack, opts)
        retreatModes[#retreatModes + 1] = opts.mode
        return { status = "ok", mover = { id = stack[1].id, side = "defender", kind = "infantry",
            state = stack[1].state, formation = "line" },
            left = { "H1" }, through_friendly = {}, zones = {
                { unit = "enemy", side = "attacker", arm = "infantry", hex = "H1" }
            }, from = "H1", to = "H2" }
    end,
    apply_retreat = function() retreated = retreated + 1; return { status = "ok" } end,
    remove_stack = function() removed = removed + 1; return { status = "ok" } end,
    destroy_artillery = function() return { status = "ok" } end,
    plan_advance = function()
        return { status = "ok", segments = {
            { mover = { id = "A1", side = "attacker", kind = "infantry", formation = "line" },
                from = "A1", to = "H2", zones = {} }
        }, momentum_events = {
            { die = 3, mover = { id = "A1", side = "attacker", kind = "infantry" } }
        } }
    end,
    apply_move = function() moved = moved + 1; return { status = "ok" } end,
    resolve_opportunity = function() reacted = reacted + 1; return { status = "ok" } end,
    commander_injury = function(ctx, side, rawDice, rule)
        commanderInjury = { side = side, raw_dice = rawDice, rule = rule }
        return { status = "ok", table = "anxxx.leader_casualty" }
    end,
    momentum_table = { [3] = 2 },
    plan_momentum = function()
        return { status = "ok", segments = {
            { mover = { id = "A1", side = "attacker", kind = "infantry", formation = "line" },
                from = "H2", to = "H3", zones = {},
                retreat_stack = { { id = "D2", kind = "infantry", strength = 3, base = 3,
                    echelon = "battalion", melee = 6, fire = 2 } } }
        } }
    end
})
local ctx = { id = "T13-results", special_building = false }
local outcomes = adapter.applyMeleeResults(ctx, {
    { code = "DD1", group = { defender = { unit }, attacker = {} } }
})
assert(outcomes.status == "ok" and retreated == 1 and unit.state == "disorder")
assert(retreatModes[1] == "flinch")
-- 已混乱单位再次遭受 AD/ DD 类结果应转为溃退；AR 明确直接溃退。
local rout = adapter.applyMeleeResults(ctx, {
    { code = "AR", group = { attacker = { unit }, defender = {} } }
})
assert(rout.status == "ok" and retreatModes[2] == "rout")
local injuryResult = adapter.applyMeleeResults(ctx, {
    { code = "blank", group = { attacker = {}, defender = {} },
        detail = { commander_injury_side = "attacker", trace = { raw_dice = 11 } } }
})
assert(injuryResult.status == "ok" and commanderInjury.side == "attacker"
    and commanderInjury.raw_dice == 11 and commanderInjury.rule == "8.2")
local post = adapter.postAdvance(ctx, {})
assert(post.status == "ok" and moved == 2)
assert(post.momentum[1].spaces == 2)
assert(post.momentum[1].followed[1].retreat_loss.applied == 1)

-- 撤退路线存在多个合法目的地时，结果适配器必须挂起并把候选项交给玩家。
local routeApplied = 0
local routeAdapter = resultsFactory.make({
    casualty = casualty, opportunity = opportunity,
    plan_retreat = function()
        return { status = "pending", reason = "retreat_destination_choice_required",
            pending_choice = { decision_id = "retreat_destination",
                options = { { id = "H2" }, { id = "H3" } } } }
    end,
    apply_retreat = function() routeApplied = routeApplied + 1; return { status = "ok" } end,
    remove_stack = function() return { status = "ok" } end,
    destroy_artillery = function() return { status = "ok" } end,
    plan_advance = function() return { status = "ok", segments = {}, momentum_events = {} } end,
    apply_move = function() return { status = "ok" } end,
    resolve_opportunity = function() return { status = "ok" } end
})
local routeUnit = { id = "route-D", kind = "infantry", side = "defender",
    state = "good", formation = "line", strength = 4, base = 4,
    echelon = "battalion", melee = 8, fire = 2 }
local routeChoice = routeAdapter.applyMeleeResults({ id = "route-choice" }, {
    { code = "DD1", group = { defender = { routeUnit }, attacker = {} } }
})
assert(routeChoice.status == "pending")
assert(routeChoice.pending_choice.decision_id == "retreat_destination")
assert(routeApplied == 0 and routeUnit.state == "good",
    "a pending route choice must not move or mutate the stack")

local advanceAdapter = resultsFactory.make({
    casualty = casualty, opportunity = opportunity,
    plan_retreat = function() return { status = "ok" } end,
    apply_retreat = function() return { status = "ok" } end,
    remove_stack = function() return { status = "ok" } end,
    destroy_artillery = function() return { status = "ok" } end,
    plan_advance = function()
        return { status = "pending", reason = "advance_destination_choice_required",
            pending_choice = { decision_id = "advance_destination",
                options = { { id = "H4" }, { id = "H5" } } } }
    end,
    apply_move = function() return { status = "ok" } end,
    resolve_opportunity = function() return { status = "ok" } end
})
local advanceChoice = advanceAdapter.postAdvance({ id = "advance-choice" }, {})
assert(advanceChoice.status == "pending"
    and advanceChoice.pending_choice.decision_id == "advance_destination")

-- 10.5：离开影响区的损失超过堆叠现存兵力时按整堆打空结算，不能让分配器返回不足。
local capUnit = { id = "cap-D", kind = "infantry", side = "defender",
    state = "good", formation = "line", strength = 2, base = 2,
    echelon = "battalion", melee = 8, fire = 2 }
local capAdapter = resultsFactory.make({
    casualty = casualty, opportunity = opportunity,
    plan_retreat = function()
        return { status = "ok", mover = { id = "cap-D", side = "defender", kind = "infantry",
            state = "good", formation = "line" },
            left = { "H1", "H2", "H3" }, through_friendly = {}, zones = {
                { unit = "enemy", side = "attacker", arm = "infantry", hex = "H1" },
                { unit = "enemy", side = "attacker", arm = "infantry", hex = "H2" },
                { unit = "enemy", side = "attacker", arm = "infantry", hex = "H3" }
            }, from = "H0", to = "H4" }
    end,
    apply_retreat = function() return { status = "ok" } end,
    remove_stack = function() return { status = "ok" } end,
    destroy_artillery = function() return { status = "ok" } end,
    plan_advance = function() return { status = "ok", segments = {}, momentum_events = {} } end,
    apply_move = function() return { status = "ok" } end,
    resolve_opportunity = function() return { status = "ok" } end
})
local capResult = capAdapter.applyMeleeResults({ id = "retreat-loss-cap" }, {
    { code = "DR", group = { defender = { capUnit }, attacker = {} } }
})
assert(capResult.status == "ok", tostring(capResult.status) .. "/" .. tostring(capResult.reason))
local capDetail = capResult.applied[1] and capResult.applied[1].detail
assert(capUnit.strength == 0 and capDetail and capDetail.trace and capDetail.trace.retreat_loss == 2
    and capDetail.loss and capDetail.loss.applied == 2,
    "retreat loss above stack strength must eliminate without incomplete allocation")

print("PASS: T13 melee rout/flinch, manual retreat/advance choices, retreat loss, advance, momentum and opportunity pipeline")
