-- Execute the actual generated Global.lua, with no TTS API or real save.
local previousPick, previousDrop = 0, 0
onObjectPickUp = function() previousPick = previousPick + 1 end
onObjectDrop = function() previousDrop = previousDrop + 1 end
local hostState, hostLoaded, hostSaves, hostLoads = "legacy:存档\nLAB-GLOBAL-SAVE:1:2:3:!", nil, 0, 0
onSave = function() hostSaves=hostSaves+1; return hostState end
onLoad = function(payload) hostLoads=hostLoads+1; hostLoaded=payload; return "host-loaded" end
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
-- XML supplies a Player object plus two arguments. Global.call supplies a single table.
-- Check the actual arguments used by the panel, not the raw event observer.
local oldPanel = LAB.panelRuntime
LAB.panelRuntime = {onButtonClick=function(_,color,value,id)
    return {color=color,value=value,id=id}
end}
local click=labPanelClick({color="Red"}, "法军先动", "labBtn2")
assert(click.color=="Red" and click.value=="法军先动" and click.id=="labBtn2")
local routed=labPanelClick({player_color="Blue",value="turn|advance",id="labBtn1"})
assert(routed.color=="Blue" and routed.value=="turn|advance" and routed.id=="labBtn1")
assert(labPanelClick({}, "俄军先动", "labBtn3").reason=="player_color_required")
LAB.panelRuntime=oldPanel
-- Independent arbitrary state strings survive the generated wrapper, even after a script reload.
local labState, labLoaded, labSaves, labLoads = '{"format":"test","data":"棋子:[]"}', nil, 0, 0
local function handlers()
    LAB.onEvent("onSave", function() labSaves=labSaves+1;return labState end)
    LAB.onEvent("onLoad", function(payload) labLoads=labLoads+1;labLoaded=payload;return "lab-loaded" end)
end
handlers()
local both=onSave()
assert(type(both)=="string" and both~=labState and both~=hostState and labSaves==1 and hostSaves==1)
dofile("dist/moscowa/Global.lua")
handlers()
assert(onLoad(both)=="lab-loaded")
assert(labLoaded==labState and hostLoaded==hostState and labLoads==1 and hostLoads==1)
-- Empty strings are valid and must not be replaced by the other payload.
labState="";local emptyLab=onSave();onLoad(emptyLab)
assert(labLoaded=="" and hostLoaded==hostState)
labState="lab-only";hostState="";local emptyHost=onSave();onLoad(emptyHost)
assert(labLoaded=="lab-only" and hostLoaded=="")
-- Earlier unframed saves retain their old single-string callback contract.
hostState=nil;assert(onSave()=="lab-only");onLoad("lab-only")
assert(labLoaded=="lab-only" and hostLoaded=="lab-only")
labState=nil;hostState="host-only";assert(onSave()=="host-only");onLoad("host-only")
assert(labLoaded=="host-only" and hostLoaded=="host-only")
onLoad("LAB-GLOBAL-SAVE:1:7:9:short") -- malformed header is not a valid frame
assert(labLoaded=="LAB-GLOBAL-SAVE:1:7:9:short" and hostLoaded==labLoaded)
-- Clean up host callbacks so subsequent bundle tests run without this fixture.
onSave=nil;onLoad=nil
print("PASS: generated Global dual-payload save/load, one call per callback, legacy single-string compatibility")
print("PASS: generated LAB bundle loads, keeps main rule APIs, packages scenario registry and forwards documented callbacks")
