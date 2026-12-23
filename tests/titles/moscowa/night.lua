local night = dofile("core/an_xxx/rules/night.lua")
local unit = { mp = 16, melee = 30 }
local function checkBase()
    local result = night.cavalry(unit)
    assert(result.mp == 10 and result.melee == 10)
end

checkBase()
dofile("dist/moscowa/Global.lua")
local result = LAB.nightCavalry(unit)
assert(result.mp == 11 and result.melee == 15)
assert(unit.mp == 16 and unit.melee == 30)
assert(LAB.shiftRoll(3, 5, 9).raw == 35)
checkBase()
