local modifiers = dofile("core/an_xxx/rules/assault_modifiers.lua")
local approach = modifiers.approach({ distance = 3, army_style = "british", round = 1,
    british_prussian_column = true, target_higher_terrain = true,
    target_infantry_lt2_no_artillery_assault_strength_ge4 = true })
assert(approach.status == "ok" and approach.modifier == -3 - 6 - 3 + 9)
local french = modifiers.approach({ distance = 6, army_style = "french", round = 1 })
assert(french.status == "ok" and french.modifier == 3)
local second = modifiers.approach({ round = 2,
    british_prussian_column = true, target_higher_terrain = true })
assert(second.status == "ok" and second.modifier == -9)
local elite = modifiers.approach({ distance = 5, army_style = "british", round = 1,
    target_higher_terrain = true, target_prone = true, elite = true })
assert(elite.status == "ok" and elite.modifier == 0)
local oddsHalf = modifiers.assaultOddsMoraleModifier(1, 2)
local oddsFloor = modifiers.assaultOddsMoraleModifier(3, 2)
local oddsFour = modifiers.assaultOddsMoraleModifier(4, 1)
local oddsSix = modifiers.assaultOddsMoraleModifier(6, 1)
assert(oddsHalf.status == "ok" and oddsHalf.modifier == 6)
assert(oddsFloor.status == "ok" and oddsFloor.odds == "1:1" and oddsFloor.modifier == 0)
assert(oddsFour.status == "ok" and oddsFour.modifier == -12)
assert(oddsSix.status == "ok" and oddsSix.modifier == -18)
local resistance = modifiers.resistance({ round = 1, assaulting_hexes = 1, defending_hexes = 2,
    target_not_line_or_kgl_huzzah = true, target_french_old_guard_countercharge = true,
    countercharge_controlled_non_charging = true, defender_prone = true,
    target_rear_assault = true, assault_ratio_morale_modifier = 6 })
assert(resistance.status == "ok" and resistance.modifier == -6 - 6 + 3 + 3 - 9 + 6)
local eliteResistance = modifiers.resistance({ round = 1, elite = true,
    assaulting_hexes = 4, defending_hexes = 1, general_morale_modifier = -3 })
assert(eliteResistance.status == "ok" and eliteResistance.modifier == 0)
local resistance2 = modifiers.resistance({ round = 2, target_rear_assault = true,
    assault_ratio_morale_modifier = -6, general_morale_modifier = 3 })
assert(resistance2.status == "ok" and resistance2.modifier == 3)
print("PASS: T13 source-based approach and resistance modifier tables")
