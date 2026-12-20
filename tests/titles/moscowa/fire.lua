local engine = dofile("core/an_xxx/engine/fire.lua")
local chart = dofile("titles/moscowa/tables/fire_table.lua")
local defense = dofile("titles/moscowa/tables/fire_defense.lua")
local effects = dofile("titles/moscowa/tables/fire_effects.lua")
local rules = dofile("titles/moscowa/rules/fire.lua")(engine, chart, defense, effects)

-- Every original ordered 2d6 value exists, and invalid decimal/face values do not.
local count = 0
for tens = 1, 6 do
    for ones = 1, 6 do
        local die = tens * 10 + ones
        assert(chart.rows[die] ~= nil)
        count = count + 1
        assert(engine.resolve({firepower=1, defense=3, dice=die, table=chart}).status ~= "invalid")
    end
end
assert(count == 36)
for _, bad in ipairs({10, 17, 60, 67, 77, 47.5, 0}) do
    assert(engine.resolve({firepower=1, defense=3, dice=bad, table=chart}).status == "invalid")
end

-- Official chart boundaries and blank/result distinction.
local function lookup(ratio_fire, ratio_defense, die)
    return engine.resolve({firepower=ratio_fire, defense=ratio_defense, dice=die, table=chart})
end
assert(lookup(1,3,65).effects.losses == 1)
assert(lookup(1,3,64).status == "blank")
assert(lookup(2.5,1,63).effects.losses == 1)
assert(lookup(2.5,1,64).effects.losses == 2)
assert(lookup(10,1,65).effects.losses == 5)
assert(lookup(10,1,64).effects.losses == 4)

-- Moscowa firing coefficients and fire-defense values.
local french = {side="FR", kind="步兵", name="第 1 线列步兵团", fire=8, initialStrength=8}
local russian = {side="RU", kind="步兵", name="第 1 猎兵团", fire=6, initialStrength=9}
assert(rules.firepower(french, "column", 8) == 8)
assert(rules.firepower(french, "line", 8) == 12)
assert(rules.firepower(french, "line", 8, {first_fire=true}) == 16)
assert(rules.firepower(french, "square", 9) == 9)
assert(rules.firepower(french, "disorder", 8) == 4)
assert(rules.firepower(russian, "line", 9) == 12)
assert(rules.fire_defense("disorder", "plain", 9) == 8)
assert(rules.fire_defense("disorder", "village", 9) == 10)
assert(rules.fire_defense("square", "plain", 10) == 4)
assert(rules.firepower(french, "column", 1) == 8) -- halving is applied by resolve.

-- T02 synthetic regression remains unchanged.
local t02 = engine.resolve({
    firepower=18, defense=7, dice=43, dice_shift=3,
    table={
        columns={{id="2.5:1", numerator=5, denominator=2}},
        rows={[46]={["2.5:1"]={kind="result",code="SYNTH-1",effects={losses=1}}}}
    }
})
assert(t02.status == "result" and t02.effects.losses == 1)

print("PASS: Moscowa official fire chart, 36 ordered dice, modifiers and defense values")
