-- Execute the actual generated Global.lua, with no TTS API or real save.
dofile("dist/moscowa/Global.lua")
assert(type(LAB) == "table")
for _, name in ipairs({"scenario", "title_scenarios", "assault", "assaultMelee",
    "assaultCombat", "title_assault", "reform", "moraleLevel", "moraleTracks",
    "roster", "pending", "adapter", "assembly"}) do
    assert(LAB[name] ~= nil, "missing bundled entry: " .. name)
end
assert(LAB.assault ~= LAB.title_assault, "common and title-specific assault must stay distinct")
assert(type(LAB.table("moscowa.stacking")) == "table")
local s = LAB.newScenarioAssembly({files = {}, edgeIndex = {}})
assert(s.core_mod == LAB.scenario)
local pick, drop = 0, 0
LAB.onEvent("onObjectPickUp", function(color, object)
    assert(color == "Blue" and object == "synthetic")
    pick = pick + 1
end)
LAB.onEvent("onObjectDrop", function(color, object)
    assert(color == "Blue" and object == "synthetic")
    drop = drop + 1
end)
onObjectPickUp("Blue", "synthetic")
onObjectDrop("Blue", "synthetic")
assert(pick == 1 and drop == 1, "documented Global callbacks must forward once")
print("PASS: generated LAB bundle loads, keeps main rule APIs, packages scenario registry and forwards documented callbacks")
