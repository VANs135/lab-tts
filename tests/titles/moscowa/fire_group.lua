local chart = dofile("titles/moscowa/tables/fire_table.lua")
local defense = dofile("titles/moscowa/tables/fire_defense.lua")
local effects = dofile("titles/moscowa/tables/fire_effects.lua")
local engine = dofile("core/an_xxx/engine/fire.lua")
local rules = dofile("titles/moscowa/rules/fire.lua")(engine, chart, defense, effects)
local groups = dofile("titles/moscowa/rules/fire_group.lua")

local infantry = {side="FR", kind="步兵", name="第 1 线列步兵团", fire=8, initialStrength=8}
local artillery = {side="FR", kind="炮兵", name="第 1 步炮连",
    fireClose=18, fireMedium=10, fireLong=6, initialStrength=2}
local targetA = {side="RU", kind="步兵", strength=4}
local targetB = {side="RU", kind="炮兵", strength=2}
local targetC = {side="RU", kind="骑兵", strength=3}

-- Mixed stack in one hex: strength is summed once for the target-stack dice modifier.
local mixed = groups.resolve({
    shooters={{unit=infantry, formation="column", strength=8}},
    target_hexes={{id="H1", units={targetA,targetB,targetC},
        formation="column", terrain="plain", dice=43}}
}, rules)
assert(mixed.status=="resolved" and mixed.results[1].target_strength==9)
assert(mixed.results[1].result.status=="result" or mixed.results[1].result.status=="blank")

-- Artillery uses the printed range-band value and the same target defense/table pipeline.
for _, band in ipairs({"close","medium","long"}) do
    local shot = groups.resolve({
        shooters={{unit=artillery, range_band=band}},
        target_hexes={{id="A1", units={targetA}, formation="column",
            terrain="plain", dice=43}}
    }, rules)
    assert(shot.status=="resolved" and shot.total_firepower>0)
end

-- Mixed infantry/artillery stack targets are handled as one target hex.
local artilleryShot = groups.resolve({
    shooters={{unit=artillery, range_band="medium"}},
    target_hexes={{id="A2", units={targetA,targetB}, formation="column",
        terrain="village", dice=43, adjacent_artillery_target=true}}
}, rules)
assert(artilleryShot.status=="resolved")
assert(artilleryShot.results[1].result.trace.column_shift==2)

-- Exhaust every defined defense formation/terrain cell with artillery in each range band.
local defenseTable = dofile("titles/moscowa/tables/fire_defense.lua")
local matrixCount = 0
for formation, terrainValues in pairs(defenseTable.values) do
    for terrain in pairs(terrainValues) do
        for _, band in ipairs({"close","medium","long"}) do
            local matrix = groups.resolve({
                shooters={{unit=artillery,range_band=band}},
                target_hexes={{id="matrix-"..formation.."-"..terrain.."-"..band,
                    units={{side="RU",kind="步兵",strength=4},
                           {side="RU",kind="炮兵",strength=3}},
                    formation=formation,terrain=terrain,dice=43}}
            }, rules)
            assert(matrix.status=="resolved")
            assert(matrix.results[1].result.status~="invalid")
            matrixCount = matrixCount + 1
        end
    end
end
assert(matrixCount > 20)

-- Stack-strength modifier boundaries include mixed unit stacks.
for _, boundary in ipairs({9,10,12,13,15,16,18,19}) do
    local stack = groups.resolve({
        shooters={{unit=artillery,range_band="close"}},
        target_hexes={{id="boundary-"..boundary,
            units={{side="RU",kind="步兵",strength=boundary-2},
                   {side="RU",kind="炮兵",strength=2}},
            formation="column",terrain="plain",dice=43}}
    }, rules)
    assert(stack.status=="resolved")
    local expected = boundary>=19 and 18 or (boundary>=16 and 12 or (boundary>=13 and 6 or (boundary>=10 and 3 or 0)))
    assert(stack.results[1].result.trace.dice_shift==expected)
end

-- One shooter against a legal multi-hex target: explicit firepower shares only.
local multi = groups.resolve({
    shooters={{unit=infantry, formation="column", strength=8}},
    multi_hex_legal=true, dice=43,
    target_hexes={
        {id="M1", units={{id="target-regiment",side="RU",kind="步兵",strength=4}},
            firepower_share=4, formation="column", terrain="plain"},
        {id="M2", units={{id="target-regiment",side="RU",kind="步兵",strength=4}},
            firepower_share=4, formation="column", terrain="plain"}
    }
}, rules)
assert(multi.status=="resolved" and multi.multi_hex and #multi.results==2)
assert(multi.allocated_firepower==8 and multi.unallocated_firepower==0)

local illegal = groups.resolve({
    shooters={{unit=infantry, formation="column", strength=8}},
    target_hexes={
        {id="M1",units={targetA},firepower_share=4,formation="column",terrain="plain"},
        {id="M2",units={targetB},firepower_share=4,formation="column",terrain="plain"}
    }, dice=43
}, rules)
assert(illegal.status=="invalid" and illegal.reason=="multi_hex_legality_not_confirmed")

local over = groups.resolve({
    shooters={{unit=infantry, formation="column", strength=8}},
    multi_hex_legal=true,
    target_hexes={
        {id="M1",units={targetA},firepower_share=5,formation="column",terrain="plain",dice=43},
        {id="M2",units={targetB},firepower_share=5,formation="column",terrain="plain",dice=43}
    }
}, rules)
assert(over.status=="invalid" and over.reason=="firepower_shares_exceed_available_firepower")

print("PASS: artillery bands, mixed target stacks and explicit multi-hex fire")
