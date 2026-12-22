-- T13 端到端合成突击：真实状态机 + 同步射击/伤亡/士气 + 真实 36x9 近战表 + 结果落实。
local assault = dofile("core/an_xxx/rules/assault.lua")
local combatFactory = dofile("core/an_xxx/rules/assault_combat.lua")
local shootingFactory = dofile("core/an_xxx/rules/shooting.lua")
local fire = dofile("core/an_xxx/engine/fire.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local assaultModifiers = dofile("core/an_xxx/rules/assault_modifiers.lua")
local unitModifiers = dofile("core/an_xxx/rules/assault_unit_modifiers.lua")
local melee = dofile("core/an_xxx/rules/assault_melee.lua").make({
    fire = fire, casualty = casualty, unit_modifiers = unitModifiers,
    table = dofile("tables/db/anxxx.assault_melee.lua")
})
local opportunity = dofile("core/an_xxx/rules/opportunity.lua")(morale)
local resultsFactory = dofile("core/an_xxx/rules/assault_results.lua")

local function unit(id, side)
    return {
        id = id, kind = "infantry", side = side,
        hex = side == "attacker" and "A1" or "D1",
        formation = "line", facing = "front", arc = { "front" }, direction = "front",
        fire_row = "infantry", strength = 4, firing_points = 2, printed_fire = 2,
        state = "good", in_assault = false, base = 4, echelon = "battalion",
        deployed_hexes = 1, participating_hexes = 1,
        morale = 66, melee = 8, fire = 2
    }
end

local attackers = {}
for index = 1, 5 do attackers[index] = unit("EA" .. index, "attacker") end
local defenders = { unit("ED1", "defender") }
local moraleEvents, retreatCount, cleanupCount = 0, 0, 0
local combat = assert(combatFactory.make({
    shooting_factory = shootingFactory, fire = fire, casualty = casualty,
    morale = morale, assault_modifiers = assaultModifiers, melee = melee
}))
local results = resultsFactory.make({
    casualty = casualty, opportunity = opportunity,
    plan_retreat = function(ctx, stack, opts)
        return { status = "ok",
            mover = { id = stack[1].id, side = stack[1].side, kind = "infantry",
                state = "disorder", formation = "line" },
            left = {}, through_friendly = {}, zones = {},
            from = stack[1].hex, to = stack[1].side == "attacker" and "A2" or "D2" }
    end,
    apply_retreat = function(ctx, stack, plan)
        retreatCount = retreatCount + 1
        for _, member in ipairs(stack) do member.hex = plan.to end
        return { status = "ok", moved_to = plan.to }
    end,
    remove_stack = function() return { status = "ok" } end,
    destroy_artillery = function() return { status = "ok" } end,
    plan_advance = function() return { status = "ok", segments = {}, momentum_events = {} } end,
    apply_move = function() return { status = "ok" } end,
    resolve_opportunity = function() return { status = "ok" } end,
    commander_injury = function(ctx, side, rawDice)
        return { status = "ok", side = side, raw_dice = rawDice }
    end,
    momentum_table = { [1] = 0, [2] = 0, [3] = 2, [4] = 2, [5] = 0, [6] = 0 },
    plan_momentum = function() return { status = "ok", segments = {} } end
})

local fireInject = {
    fire_value = { rows = { infantry = { mode = "multiplier", multiplier = 1 } } },
    fire_defense = { rows = {
        ["infantry|line"] = { defense = 1 },
        ["infantry|column"] = { defense = 1 }
    } },
    density = { cells = { { lower = 0, upper = 30, modifier = 0 } } },
    fire_table = {
        columns = { { id = "1:1", numerator = 1, denominator = 1 } },
        rows = { [46] = { ["1:1"] = { kind = "result", code = "E2E-LOSS",
            effects = { losses = 1 } } } }
    }
}

local function exchange(ctx)
    local spec = {
        phase_id = "T13-E2E-R" .. ctx.round,
        shooters = { attackers[1], defenders[1] },
        targets = {
            { hex = "A1", side = "attacker", personnel = { "infantry" },
                formation = "line", terrain = "open", strength = 20, stack = attackers },
            { hex = "D1", side = "defender", personnel = { "infantry" },
                formation = "line", terrain = "open", strength = 4, stack = defenders }
        },
        inject = fireInject,
        attacks = {
            { shooter_hex = "A1", shooter_side = "attacker", target_hex = "D1",
                target_side = "defender", dice = 46 },
            { shooter_hex = "D1", shooter_side = "defender", target_hex = "A1",
                target_side = "attacker", dice = 46 }
        },
        melee_groups = {
            { id = "main", attacker = attackers, defender = defenders,
                attacker_context = { target_direction = "front" } }
        }
    }
    local fired = combat.fireExchange(spec)
    assert(fired.status == "ok", tostring(fired.status) .. ":" .. tostring(fired.reason) .. ":" ..
        tostring(fired.trace and fired.trace.detail and fired.trace.detail.defense_detail
            and fired.trace.detail.defense_detail.trace
            and fired.trace.detail.defense_detail.trace.printed_row_key))
    assert(fired.trace.frozen_snapshot and fired.trace.finalized_once)
    assert(fired.attacker_losses == 1 and fired.defender_losses == 1)
    for _, pending in ipairs(fired.morale or {}) do
        local stack = { { id = defenders[1].id, morale = "-", state = "good" } }
        for _, triggerId in ipairs(pending.trigger_units or {}) do
            for _, member in ipairs(attackers) do
                if member.id == triggerId then
                    stack = { { id = member.id, morale = "-", state = "good" } }
                end
            end
        end
        local checked = combat.resolvePendingMorale(pending, stack, 12)
        assert(checked.status == "ok" or checked.status == "already_resolved",
            tostring(checked.status) .. ":" .. tostring(checked.reason))
        moraleEvents = moraleEvents + 1
    end
    fired.morale_resolved = moraleEvents
    return fired
end

local deps = {
    declare = function() return { status = "ok" } end,
    auto_advance = function() return { status = "ok" } end,
    pre_assault_retreat = function() return { status = "ok" } end,
    approach = function(ctx, side)
        local checked = combat.approachCheck({
            event_id = "T13-E2E-approach-r" .. ctx.round, dice = 12,
            stack = { { id = attackers[1].id, morale = "-", state = "good" } },
            modifiers = { distance = 6, army_style = "british", round = ctx.round }
        })
        return checked
    end,
    resistance = function(ctx, side)
        return combat.resistanceCheck({
            event_id = "T13-E2E-resistance-r" .. ctx.round, dice = 12,
            stack = { { id = defenders[1].id, morale = "-", state = "good" } },
            modifiers = { round = ctx.round }
        })
    end,
    fire_exchange = function(ctx) return exchange(ctx) end,
    melee = function(ctx, group)
        return combat.meleeForAssault(ctx, group, {
            dice = 11, dice_modifier = ctx.modifiers.melee or 0
        })
    end,
    commit_reserves = function(ctx, side)
        return { status = "ok", side = side, committed = {} }
    end,
    apply_results = function(ctx, outcomes)
        return results.applyMeleeResults(ctx, outcomes)
    end,
    post_advance = function(ctx) return results.postAdvance(ctx, ctx.round_results or {}) end,
    cleanup = function() cleanupCount = cleanupCount + 1; return { status = "ok" } end
}
local made = assault.new(deps, {
    id = "T13-E2E", target_hex = "D1", attacker = attackers, defender = defenders
})
assert(made.status == "ok")
local state = made.assault

local roundOne = assault.resolve(state)
assert(roundOne.status == "ok" and roundOne.next_round == 2,
    tostring(roundOne.status) .. ":" .. tostring(roundOne.reason) .. ":" .. tostring(roundOne.trace and roundOne.trace.error))
assert(state.round == 2 and state.use_fire_fight == true)
assert(state.round_results[1].code == "blank")
assert(state.fire.attacker_losses == 1 and state.fire.defender_losses == 1)

local roundTwo = assault.resolve(state)
assert(roundTwo.status == "ok" and state.status == "complete",
    tostring(roundTwo.status) .. ":" .. tostring(roundTwo.reason) .. ":" .. tostring(roundTwo.trace and roundTwo.trace.error))
assert(state.completed_rounds == 2)
assert(state.round_results[1].code == "AD3")
assert(retreatCount == 1, "AD3 should cause the attacking stack to flinch/retreat")
assert(cleanupCount == 1)
assert(moraleEvents >= 4, "both simultaneous fire exchanges must surface morale events; approach/resistance checks also run")
assert(attackers[1].strength < 4 and defenders[1].strength < 4,
    "both sides must receive fire casualty strength updates")
assert(attackers[1].hex == "A2", "melee result must be applied to the live attacking stack")
assert(assault.resolve(state).trace.already_complete == true)
print("PASS: T13 end-to-end assault: two rounds, simultaneous fire, real melee table, casualties, morale and result execution")
