local factory = dofile("core/an_xxx/rules/assault_combat.lua")
local shootingFactory = dofile("core/an_xxx/rules/shooting.lua")
local fire = dofile("core/an_xxx/engine/fire.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local assaultModifiers = dofile("core/an_xxx/rules/assault_modifiers.lua")

local function unit(id, side)
    return {
        id = id, kind = "infantry", side = side, hex = side == "attacker" and "A1" or "D1",
        formation = "line", facing = "front", arc = { "front" }, direction = "front", fire_row = "infantry",
        strength = 4, firing_points = 4, printed_fire = 2, fire_row = "infantry",
        state = "good", in_assault = false, base = 4, echelon = "battalion",
        deployed_hexes = 1, participating_hexes = 1,
        morale = 66, melee = 8, fire = 2
    }
end

local attacker, defender = unit("A", "attacker"), unit("D", "defender")
local meleeResolver = { resolve = function() return { status = "ok", code = "blank" } end }
local adapter, err = factory.make({
    shooting_factory = shootingFactory, fire = fire, casualty = casualty,
    morale = morale, melee = meleeResolver, assault_modifiers = assaultModifiers
})
assert(adapter ~= nil, err and err.reason)

local exchange = adapter.fireExchange({
    phase_id = "T13-fire",
    shooters = { attacker, defender },
    targets = {
        { hex = "A1", side = "attacker", personnel = { "infantry" },
            formation = "line", terrain = "open", strength = 4, stack = { attacker } },
        { hex = "D1", side = "defender", personnel = { "infantry" },
            formation = "line", terrain = "open", strength = 4, stack = { defender } }
    },
    inject = {
        fire_value = { rows = { infantry = { mode = "multiplier", multiplier = 1 } } },
        fire_defense = { rows = { ["infantry|line"] = { defense = 1 } } },
        density = { cells = { { lower = 10, upper = 12, modifier = 0 } } },
        fire_table = {
            columns = { { id = "1:1", numerator = 1, denominator = 1 } },
            rows = { [11] = { ["1:1"] = { kind = "no_loss", losses = 0 } } }
        }
    },
    attacks = {
        { shooter_hex = "A1", shooter_side = "attacker", target_hex = "D1",
            target_side = "defender", dice = 11 },
        { shooter_hex = "D1", shooter_side = "defender", target_hex = "A1",
            target_side = "attacker", dice = 11 }
    },
    melee_groups = {}
})
assert(exchange.status == "ok")
assert(exchange.trace.frozen_snapshot == true and exchange.trace.finalized_once == true)
assert(exchange.attacker_losses == 0 and exchange.defender_losses == 0)

local stack = { { id = "M", morale = 66, state = "good" } }
local check = adapter.moraleCheck({
    event_id = "T13-approach", cause = "approach", dice = 66,
    stack = stack, reasons = {}
})
assert(check.status == "ok" and check.results[1].outcome == "fail")
assert(stack[1].state == "disorder")

local suppressed = { { id = "R", morale = 66, state = "good" } }
local check2 = adapter.moraleCheck({
    event_id = "T13-resistance-suppressed", cause = "resistance", dice = 66,
    stack = suppressed, suppress_state_on_failure = true
})
assert(check2.status == "ok" and suppressed[1].state == "good")
local event = morale.newEvent({ id = "T13-fire-loss", cause = "fire_combat" })
assert(morale.addReason(event, { unit = "F", source = "17.3.4", value = -6 }).ok)
local pendingStack = { { id = "F", morale = 66, state = "good" } }
local pendingResult = adapter.resolvePendingMorale({
    event_id = "T13-fire-loss", required = true, event = event
}, pendingStack, 66)
assert(pendingResult.status == "ok" and pendingStack[1].state == "disorder")

local approachStack = { { id = "approach-top", morale = 66, state = "good" } }
local approachCheck = adapter.approachCheck({
    event_id = "T13-approach-table", dice = 11, stack = approachStack,
    modifiers = { distance = 3, army_style = "british", round = 1,
        target_higher_terrain = true }
})
assert(approachCheck.status == "ok")
assert(approachCheck.trace.assault_modifiers.total == -6)

local resistanceStack = { { id = "resistance-top", morale = 66, state = "good" } }
local resistanceCheck = adapter.resistanceCheck({
    event_id = "T13-resistance-table", dice = 11, stack = resistanceStack,
    modifiers = { round = 1, defender_prone = true, target_rear_assault = true }
})
assert(resistanceCheck.status == "ok")
assert(resistanceCheck.trace.assault_modifiers.total == -6)

local authoritativeMelee = dofile("core/an_xxx/rules/assault_melee.lua").make({
    fire = fire, casualty = casualty,
    unit_modifiers = dofile("core/an_xxx/rules/assault_unit_modifiers.lua"),
    table = dofile("tables/db/anxxx.assault_melee.lua")
})
local reserveAware = factory.make({
    shooting_factory = shootingFactory, fire = fire, casualty = casualty,
    morale = morale, melee = authoritativeMelee, assault_modifiers = assaultModifiers
})
local fireFightMelee = reserveAware.meleeForAssault({ use_fire_fight = true }, {
    attacker = { unit("MA", "attacker") }, defender = { unit("MD", "defender") }
}, { dice = 11, attacker_context = { target_direction = "front" } })
assert(fireFightMelee.status == "ok", tostring(fireFightMelee.status) .. ":" .. tostring(fireFightMelee.reason))
assert(fireFightMelee.code == "AD3", tostring(fireFightMelee.code))


-- 双方同时命中时，使用同一轮冻结快照；endPhase 只提交一次损失，
-- fireExchange 只把 strength_after 同步回战斗单位，不再次调用 casualty.allocate。
local attackerOnce, defenderOnce = unit("A-once", "attacker"), unit("D-once", "defender")
local onceAdapter = factory.make({
    shooting_factory = shootingFactory, fire = fire, casualty = casualty,
    morale = morale, melee = meleeResolver, assault_modifiers = assaultModifiers
})
local once = onceAdapter.fireExchange({
    phase_id = "T13-loss-once",
    shooters = { attackerOnce, defenderOnce },
    targets = {
        { hex = "A1", side = "attacker", personnel = { "infantry" },
            formation = "line", terrain = "open", strength = 4, stack = { attackerOnce } },
        { hex = "D1", side = "defender", personnel = { "infantry" },
            formation = "line", terrain = "open", strength = 4, stack = { defenderOnce } }
    },
    inject = {
        fire_value = { rows = { infantry = { mode = "multiplier", multiplier = 1 } } },
        fire_defense = { rows = { ["infantry|line"] = { defense = 1 } } },
        density = { cells = { { lower = 10, upper = 12, modifier = 0 } } },
        fire_table = {
            columns = { { id = "1:1", numerator = 1, denominator = 1 } },
            rows = { [46] = { ["1:1"] = { kind = "result", code = "SYNTH-LOSS",
                effects = { losses = 1 } } } }
        }
    },
    attacks = {
        { shooter_hex = "A1", shooter_side = "attacker", target_hex = "D1",
            target_side = "defender", dice = 46 },
        { shooter_hex = "D1", shooter_side = "defender", target_hex = "A1",
            target_side = "attacker", dice = 46 }
    },
    melee_groups = {}
})
assert(once.status == "ok", tostring(once.status) .. ":" .. tostring(once.reason))
assert(once.trace.frozen_snapshot == true and once.trace.finalized_once == true)
assert(once.attacker_losses == 1 and once.defender_losses == 1)
assert(attackerOnce.strength == 3 and defenderOnce.strength == 3)
-- The actual phase is finalized inside fireExchange; its ledger is reported once.
assert(once.casualty_detail.losses_total == 2)
assert(#once.morale == 2 and once.morale[1].required == true
    and once.morale[2].required == true)

print("PASS: T13 simultaneous shooting, one-time casualty application and shared morale check integration")
