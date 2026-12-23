-- Generated package must contain all six migrated modules without file I/O.
dofile("dist/moscowa/Global.lua")
for _, name in ipairs({"action", "command", "formation", "leader", "move", "stacking"}) do
    assert(type(LAB[name]) == "table" and LAB.modules[name] == LAB[name], name)
end
assert(LAB.formation.facingType("column") == "edge")
local state = LAB.command.newState({sides={"FR","RU"}, turn=1})
assert(type(state) == "table")
assert(type(LAB.session.newActionSession({units={}}, {})) == "table")
assert(LAB.session.gates().los == false)
print("PASS migrated rules in generated bundle")
