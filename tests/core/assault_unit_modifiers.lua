local modifiers = dofile("core/an_xxx/rules/assault_unit_modifiers.lua")

local infantry = modifiers.derive({
    id = "I1", kind = "infantry", melee = 12, strength = 8, base = 8,
    state = "disorder", formation = "line"
}, { role = "attacker", target_direction = "flank", target_formation = "square" })
assert(infantry.status == "ok")
assert(math.abs(infantry.melee - 12 * 0.5 * 2 * 1.5) < 0.000001)

local partialFlank = modifiers.derive({
    id = "I-flank", kind = "infantry", melee = 12, strength = 6, base = 6,
    state = "good", formation = "line"
}, { role = "attacker", target_direction = "flank", contacting_fraction = 0.5,
    target_formation = "line" })
assert(partialFlank.status == "ok" and partialFlank.melee == 18)

local cavalry = modifiers.derive({
    id = "C1", kind = "cavalry", melee = 18, strength = 6, base = 6,
    state = "good", formation = "line", readiness = "fatigued", lance = 4,
    deployed_hexes = 2, participating_hexes = 2
}, { role = "attacker", is_stack_top = true, heavy_cavalry_vs_light = true,
    short_charge = true, target_formation = "square", heavy_charge_vs_infantry_artillery = true,
    straight_charge_hexes = 3 })
assert(cavalry.status == "ok")
-- 18 × 1/2 fatigue × 1/2 short charge × 2 heavy-v-light × 1/3 square × 2 heavy charge + 4×2 lance.
assert(math.abs(cavalry.melee - (18 * 0.5 * 0.5 * 2 * (1/3) * 2 + 8)) < 0.000001)

local function directionCavalry(direction, fraction)
    return modifiers.derive({id="C-direction",kind="cavalry",melee=12,strength=6,base=6,
        state="good",formation="line",readiness="ready",lance="-"},
        {role="attacker",target_direction=direction,contacting_fraction=fraction,short_charge=true})
end
assert(directionCavalry("front").melee==6)
assert(directionCavalry("flank").melee==12)
assert(directionCavalry("rear").melee==9)
assert(directionCavalry("flank",0.5).melee==9)
local cavalryNight = modifiers.derive({
    id = "C-night", kind = "cavalry", melee = 18, strength = 6, base = 6,
    state = "good", formation = "line", readiness = "ready", lance = "-",
    deployed_hexes = 1, participating_hexes = 1
}, { role = "attacker", time_of_day = "night", target_formation = "line",
    target_direction = "front" })
assert(cavalryNight.status == "ok" and math.abs(cavalryNight.melee - 6) < 0.000001)

local cavalryDefense = modifiers.derive({
    id = "C2", kind = "cavalry", melee = 12, strength = 6, base = 6,
    state = "good", formation = "column", readiness = "ready", lance = 3,
    deployed_hexes = 3, participating_hexes = 3
}, { role = "defender", is_stack_top = true })
assert(cavalryDefense.status == "ok" and cavalryDefense.additive == 1)

local split = modifiers.derive({
    id = "I2", kind = "infantry", melee = 12, strength = 6, base = 6,
    state = "good", formation = "line", deployed_hexes = 3, participating_hexes = 1
}, { role = "attacker" })
assert(split.status == "ok" and math.abs(split.melee - 4) < 0.000001)

local heavyVsLight = modifiers.derive({
    id = "HC", kind = "cavalry", melee = 12, strength = 6, base = 6,
    state = "good", formation = "line", printed_movement = 12
}, { role = "attacker", opposing_stack = {
    { id = "LC", kind = "cavalry", printed_movement = 14, deployed_hexes = 1 }
} })
assert(heavyVsLight.status == "ok" and heavyVsLight.multiplier == 2)

local mixedHeavyLight = modifiers.derive({
    id = "HC3", kind = "cavalry", melee = 12, strength = 6, base = 6,
    state = "good", formation = "line", printed_movement = 12
}, { role = "attacker", opposing_stack = {
    { id = "LC2", kind = "cavalry", printed_movement = 14 },
    { id = "HC4", kind = "cavalry", printed_movement = 12 }
} })
assert(mixedHeavyLight.status == "ok" and mixedHeavyLight.multiplier == 1)

local heavyVsInfantry = modifiers.derive({
    id = "HC2", kind = "cavalry", melee = 12, strength = 6, base = 6,
    state = "good", formation = "line", printed_movement = 12
}, { role = "attacker", opposing_stack = {
    { id = "I", kind = "infantry" }, { id = "G", kind = "artillery" }
}, straight_charge_hexes = 3 })
assert(heavyVsInfantry.status == "ok" and heavyVsInfantry.multiplier == 2)

local pgd = modifiers.derive({
    id = "I3", kind = "infantry", melee = 12, strength = 6, base = 6,
    state = "pgd", formation = "line"
}, { role = "attacker" })
assert(pgd.status == "invalid")
print("PASS: T13 per-unit infantry/artillery/cavalry melee modifiers and lance add-ons")
