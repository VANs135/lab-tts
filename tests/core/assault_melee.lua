local fire = dofile("core/an_xxx/engine/fire.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local unitModifiers = dofile("core/an_xxx/rules/assault_unit_modifiers.lua")
local melee = dofile("core/an_xxx/rules/assault_melee.lua").make({
    fire = fire, casualty = casualty, unit_modifiers = unitModifiers,
    table = {
        id = "test-assault-melee",
        columns = {
            { id = "1:3", numerator = 1, denominator = 3 },
            { id = "1:2", numerator = 1, denominator = 2 },
            { id = "1:1", numerator = 1, denominator = 1 },
            { id = "2:1", numerator = 2, denominator = 1 },
            { id = "5:1", numerator = 5, denominator = 1 }
        },
        rows = {
            [11] = {
                ["1:3"] = { kind = "blank" },
                ["1:2"] = { kind = "result", code = "AD1", effects = {} },
                ["1:1"] = { kind = "result", code = "DR", effects = {} },
                ["2:1"] = { kind = "result", code = "DD2", effects = {} },
                ["5:1"] = { kind = "result", code = "DS", effects = {} }
            },
            [22] = {
                ["1:3"] = { kind = "blank" },
                ["1:2"] = { kind = "result", code = "AD1", effects = {} },
                ["1:1"] = { kind = "result", code = "DR", effects = {} },
                ["2:1"] = { kind = "result", code = "DD2", effects = {} },
                ["5:1"] = { kind = "result", code = "DS", effects = {} }
            }
        }
    }
})
local authoritative = dofile("tables/db/anxxx.assault_melee.lua")
assert(#authoritative.columns == 9)
local rowCount, cellCount = 0, 0
for _, row in pairs(authoritative.rows) do
    rowCount = rowCount + 1
    for _, column in ipairs(authoritative.columns) do
        assert(row[column.id] ~= nil, "missing explicit melee cell " .. column.id)
        cellCount = cellCount + 1
    end
end
assert(rowCount == 36 and cellCount == 324)
assert(authoritative.rows[11]["1:3"].kind == "result"
    and authoritative.rows[11]["1:3"].code == "AS")
assert(authoritative.rows[11]["1.5:1"].code == "AD3")
assert(authoritative.rows[66]["5:1"].code == "DS")
assert(authoritative.fire_fight[11] == "AD3" and authoritative.fire_fight[24] == "blank"
    and authoritative.fire_fight[66] == "DD3")

local function unit(id, meleeValue, strength)
    return { id = id, kind = "infantry", base = 10, strength = strength or 10,
        melee = meleeValue, fire = 2, echelon = "battalion" }
end

local low = melee.resolve({ attacker = { unit("A", 1) }, defender = { unit("D", 10) }, dice = 11 })
assert(low.status == "ok", low.reason)
assert(math.abs(low.trace.capped_ratio.numerator / low.trace.capped_ratio.denominator - 1 / 3) < 0.000000001)
assert(low.code == "blank")
-- #214：1:2 防御左移两列时停在 1:3，不得把列越界误报成缺骰点行。
local boundary=dofile("core/an_xxx/rules/assault_melee.lua").make({
    fire=fire,casualty=casualty,unit_modifiers=unitModifiers,table=authoritative
})
for die,row in pairs(authoritative.rows) do
    for _,edge in ipairs({{"1:3",5,2,0},{"5:1",50,0,1}}) do
        local resolved=boundary.resolve({attacker={unit("A",edge[2])},defender={unit("D",10)},
            dice=die,defense_shifts=edge[3],huzzah_shifts=edge[4]})
        assert(resolved.status=="ok",resolved.reason)
        assert(resolved.table.effective_column_id==edge[1])
        assert(resolved.code==(row[edge[1]].code or "blank"))
    end
end

local shifted = melee.resolve({
    attacker = { unit("A", 20) }, defender = { unit("D", 10) }, dice = 11,
    defense_shifts = 1
})
assert(shifted.status == "ok" and shifted.trace.column_shift == -1)
assert(shifted.code == "DR")

local huzzah = melee.resolve({
    attacker = { unit("A", 20) }, defender = { unit("D", 10) }, dice = 11,
    huzzah_shifts = 1
})
assert(huzzah.status == "ok" and huzzah.trace.column_shift == 1)
assert(huzzah.code == "DS")

local derived = melee.resolve({
    attacker = { unit("A", 20, 5) }, defender = { unit("D", 10) }, dice = 11
})
assert(derived.status == "ok" and derived.trace.attacker.total == 10)

local missing = melee.resolve({
    attacker = { unit("A", 10) }, defender = { unit("D", 10) }, dice = 11,
    table = { id = "missing-rows", columns = { { id = "1:1", numerator = 1, denominator = 1 } } }
})
assert(missing.status == "missing")
local realTableResolver = dofile("core/an_xxx/rules/assault_melee.lua").make({
    fire = fire, casualty = casualty, unit_modifiers = unitModifiers, table = authoritative
})
local realCell = realTableResolver.resolve({
    attacker = { unit("A-real", 8) }, defender = { unit("D-real", 8) }, dice = 11
})
assert(realCell.status == "ok" and realCell.code == "AR"
    and realCell.fire_fight_code == "AD3"
    and realCell.commander_injury_side == "attacker")
local defenderCommander = realTableResolver.resolve({
    attacker = { unit("A-commander", 8) }, defender = { unit("D-commander", 8) }, dice = 66
})
assert(defenderCommander.status == "ok" and defenderCommander.commander_injury_side == "defender"
    and defenderCommander.fire_fight_code == "DD3")
local fireFightOnly = realTableResolver.resolve({
    attacker = { unit("A-ff", 2) }, defender = { unit("D-ff", 20) },
    dice = 11, use_fire_fight = true
})
assert(fireFightOnly.status == "ok" and fireFightOnly.code == "AD3"
    and fireFightOnly.table_status == "fire_fight")
local half = melee.resolve({
    attacker = { unit("A-half", 20) }, defender = { unit("D-half", 10) }, dice = 11,
    attacker_melee_divisor = 2
})
assert(half.status == "ok" and half.trace.attacker.undivided_total == 20
    and half.trace.attacker.total == 10 and half.trace.attacker.divisor == 2)
assert(math.abs(half.trace.raw_ratio.numerator / half.trace.raw_ratio.denominator - 1) < 0.000000001)
assert(half.code == "DR")
local badDivisor = melee.resolve({
    attacker = { unit("A-bad", 20) }, defender = { unit("D-bad", 10) }, dice = 11,
    attacker_melee_divisor = 0
})
assert(badDivisor.status == "invalid" and badDivisor.reason == "attacker_melee_divisor_must_be_positive")
print("PASS: T13 melee odds, casualty-derived strength, column shifts, 36x9 authoritative matrix and Fire-Fight column")
