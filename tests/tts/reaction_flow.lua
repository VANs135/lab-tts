-- Actual adapter-triggered 10.2.2 morale before optional 15.6 declaration.
-- Both counters and terrain lookup are fictional, no TTS save is needed.
dofile("dist/moscowa/Global.lua")
local mover,enemy="react-fr","react-ru"
local h1,h2,h0="010.010","011.011","009.010"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local center=LAB.coords.hexCenter(hex,grid)
    return {x=center.x,y=1,z=center.y}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects={[mover]={position=world(h1)},[enemy]={position=world(h0)}}
local function unit(id,side,hex)
    return {id=id,arm="infantry",side=side,hex=hex,formation="column",facing="SE",
        points=3,strength=3,base=3,echelon="battalion",morale=33,state="good",remaining_mp=3}
end
local map={terrain=function()return "clear" end,
    crossing=function()return {known=true,side="SE",slope=0,river=0,stream=0,bridge=0,ferry=0}end}
local function context()
    return {map=map,chart={costs={infantry={clear=2}}},
        zones={{unit={id=enemy},side="RU",hex=h1,arm="infantry"}},enemy_combat_hexes={},
        stacking={existing_units={},chart={terrains={clear={max_points=6}}}}}
end
local function install()
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[mover]=h1,[enemy]=h0},
        ruleUnits={[mover]=unit(mover,"FR",h1),[enemy]=unit(enemy,"RU",h0)},moveContext=context,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local function drop()
    objects[mover].position=world(h2)
    return ad:onDrop("Blue",mover,world(h2))
end
local function request(dice)
    return {context_reviewed=true,evidence="fictional isolated daytime unit without additional modifiers",modifiers={},dice=dice}
end
assert(ad:declareMove("Blue",{id="morale-fail",guid=mover,side="FR"}).ok)
local blocked=drop()
assert(not blocked.ok and blocked.reason=="reaction_or_morale_pending",blocked.reason)
assert(not LAB.presentOpportunityDecline("Red").ok)
assert(not LAB.presentLeaveZoneMorale("Red",request(11)).ok)
local failed=LAB.presentLeaveZoneMorale("Blue",request(11))
assert(failed.ok,failed.reason)
local click=failed.action_id.."|option:apply"
assert(labPanelClick("Blue",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[mover].state=="disorder")
assert(not drop().ok and ad.positions[mover]==h1 and ad.ruleUnits[mover].remaining_mp==3)
assert(not LAB.presentLeaveZoneMorale("Blue",request(66)).ok)
-- Fresh synthetic movement for successful case.
ad,p=install()
assert(ad:declareMove("Blue",{id="morale-pass",guid=mover,side="FR"}).ok)
assert(not drop().ok)
local started=LAB.presentLeaveZoneMorale("Blue",request(66))
assert(started.ok,started.reason)
assert(labPanelClick("Blue",started.action_id.."|option:apply","labBtn1").writeback.ok)
assert(not drop().ok) -- no defender decision yet; no movement or MP
assert(ad.ruleUnits[mover].remaining_mp==3 and ad.positions[mover]==h1)
assert(not LAB.presentOpportunityDecline("Blue").ok)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
local declined=LAB.presentOpportunityDecline("Red")
assert(declined.ok,declined.reason)
local declineClick=declined.action_id.."|option:apply"
assert(not labPanelClick("Blue",declineClick,"labBtn1").ok)
assert(labPanelClick("Red",declineClick,"labBtn1").writeback.ok)
assert(p.ruleReceipts[declined.action_id] and not p.ruleReceipts[declined.action_id].used)
saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
local moved=drop()
assert(moved.ok,moved.reason)
assert(ad.positions[mover]==h2 and ad.ruleUnits[mover].remaining_mp==1)
assert(p.ruleReceipts[started.action_id].used and p.ruleReceipts[declined.action_id].used)
assert(not p:undoLast().ok)
print("PASS real pending movement morale then defender decline, wrong sides, immutable dice, save/retry, receipt consumed once")

-- 12.8.5：道路纵队的单位做士气检定，骰点自动 -12。同一个 66（12 点）在横队下通过，
-- 摆成道路纵队就压成失败，不需要调用方记得补这条修正。
ad,p=install()
local boardRead=p.readPosture
p.readPosture=function() return { ok = true, formation = "march_column", facing = { edges = { "E" } } } end
ad.ruleUnits[mover].formation="march_column"
p.units[mover].formation="march_column"
assert(ad:declareMove("Blue",{id="morale-march",guid=mover,side="FR"}).ok)
assert(not drop().ok)
local marchCheck=LAB.presentLeaveZoneMorale("Blue",request(44))
assert(marchCheck.ok,marchCheck.reason)
assert(labPanelClick("Blue",marchCheck.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[mover].state=="disorder","road column morale -12 turns 66 into a failure")
print("PASS 12.8.5 road column morale modifier reaches the board")