local compose = dofile("tts/global.lua")
local dice = dofile("core/an_xxx/engine/dice.lua")
local fire = dofile("core/an_xxx/engine/fire.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local shootingFactory = dofile("core/an_xxx/rules/shooting.lua")
local shooting = shootingFactory({ fire = fire, casualty = casualty, morale = morale })
local opportunity = dofile("core/an_xxx/rules/opportunity.lua")(morale)
local tts = {
    session = dofile("tts/session.lua"),
    panel = dofile("tts/panel.lua"),
    opportunity = opportunity,
    fire = fire,
    shooting = shooting,
    shootingFactory = shootingFactory,
    morale = morale,
    casualty = casualty,
    assault = dofile("core/an_xxx/rules/assault.lua"),
    assaultCombatFactory = dofile("core/an_xxx/rules/assault_combat.lua"),
    assaultMeleeFactory = dofile("core/an_xxx/rules/assault_melee.lua"),
    assaultModifiers = dofile("core/an_xxx/rules/assault_modifiers.lua"),
    assaultReserves = dofile("core/an_xxx/rules/assault_reserves.lua"),
    assaultResults = dofile("core/an_xxx/rules/assault_results.lua"),
    assaultMeleeTable = dofile("tables/db/anxxx.assault_melee.lua"),
    assaultUnitModifiers = dofile("core/an_xxx/rules/assault_unit_modifiers.lua")
}
local api = compose(dice, {}, {}, tts)
assert(type(api.assault) == "table")
assert(type(api.assaultMelee) == "table" and type(api.assaultMelee.resolve) == "function")
assert(type(api.assaultUnitModifiers) == "table" and type(api.assaultUnitModifiers.derive) == "function")
assert(type(api.assaultCombat) == "table" and type(api.assaultCombat.fireExchange) == "function")
assert(type(api.assaultCombat.approachCheck) == "function")
assert(type(api.assaultCombat.resistanceCheck) == "function")
assert(type(api.assaultCombat.meleeForAssault) == "function")
assert(type(api.assaultReserves.make) == "function")
assert(type(api.assaultResults.make) == "function")
print("PASS: T13 assault modules and source tables are composed into the TTS API")
