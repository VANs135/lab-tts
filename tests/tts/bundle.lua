-- Execute the actual generated Global.lua, with no TTS API or real save.
local previousPick, previousDrop = 0, 0
onObjectPickUp = function() previousPick = previousPick + 1 end
onObjectDrop = function() previousDrop = previousDrop + 1 end
dofile("dist/moscowa/Global.lua")
-- Loading a new generated script in the same Lua state must not stack LAB wrappers.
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
    return 'picked'
end)
LAB.onEvent("onObjectDrop", function(color, object)
    assert(color == "Blue" and object == "synthetic")
    drop = drop + 1
    return 'dropped'
end)
assert(type(LAB.handlers.onObjectPickedUp) == "function", "pickup alias not registered")
assert(type(LAB.handlers.onObjectDropped) == "function", "drop alias not registered")
local a = onObjectPickUp("Blue", "synthetic")
local b = onObjectDrop("Blue", "synthetic")
assert(a == "picked" and b == "dropped", "callback results: " .. tostring(a) .. "/" .. tostring(b))
assert(pick == 1 and drop == 1, "documented Global callbacks must forward once: " .. pick .. "/" .. drop)
assert(previousPick == 1 and previousDrop == 1, "pre-existing callbacks must also forward once")
print("PASS: generated LAB bundle loads, keeps main rule APIs, packages scenario registry and forwards documented callbacks")
