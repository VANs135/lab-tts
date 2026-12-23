-- Core assault state-machine entry, actual shared TTS counters, fictional map
-- geometry and unit data. The later fire/melee steps must remain pending.
dofile("dist/moscowa/Global.lua")
local a,b,e="assault-a","assault-b","nearby-enemy"
local ha,hb,he,contact="010.010","012.012","009.010","011.011"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local c=LAB.coords.hexCenter(hex,grid)
    return {x=c.x,z=c.y,y=1}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects={[a]={position=world(ha)},[b]={position=world(hb)},[e]={position=world(he)}}
local function unit(id,side,hex)
    return {id=id,arm="infantry",side=side,hex=hex,formation="column",facing="SE",
        points=4,strength=4,base=4,echelon="battalion",morale=33,state="good",remaining_mp=4,
        assault_style="french",in_assault=false,assault_target=false}
end
local map={terrain=function()return "clear" end,
    crossing=function()return {known=true,side="SE",slope=0,river=0,stream=0,bridge=0,ferry=0}end}
local function context()
    return {map=map,chart={costs={infantry={clear=2}}},zones={},enemy_combat_hexes={},
        stacking={existing_units={},chart={terrains={clear={max_points=6}}}}}
end
local function install()
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[a]=ha,[b]=hb,[e]=he},
        ruleUnits={[a]=unit(a,"FR",ha),[b]=unit(b,"RU",hb),[e]=unit(e,"RU",he)},moveContext=context,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local function declaration(id)
    return {id=id,attacker=a,defender=b,context_reviewed=true,evidence="fictional enemy-counter coverage verified"}
end
local function request(id,step,die)
    return {id=id,step=step,dice=die,context_reviewed=true,evidence="fictional ordinary frontal contact, no extra modifiers",
        general_morale_modifier=0,target_higher_terrain=false,frontal_contact_confirmed=true,target_facing="front",resistance_die=6}
end
local function begin(id)
    assert(not LAB.presentAssaultDeclaration("Red",declaration(id)).ok)
    local stated=LAB.presentAssaultDeclaration("Blue",declaration(id))
    assert(stated.ok,stated.reason)
    assert(stated.result.approach_distance==1) -- nearest enemy, not target distance two
    assert(not ad.ruleUnits[a].in_assault and not ad.ruleUnits[b].assault_target)
    assert(LAB.presentAssaultDeclaration("Blue",declaration(id)).duplicate)
    assert(labPanelClick("Blue",stated.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.ruleUnits[a].in_assault and ad.ruleUnits[b].assault_target)
    assert(LAB.assaultStatus(id).stage=="approach_movement")
    assert(not LAB.presentAssaultCheck("Blue",request(id,"approach",66)).ok)
    -- The contact uses the actual movement adapter (fictional ordinary clear map).
    assert(ad:declareMove("Blue",{id="move-"..id,guid=a,side="FR",to=contact}).ok)
    objects[a].position=world(contact)
    local moved=ad:onDrop("Blue",a,world(contact))
    assert(moved.ok,moved.reason)
    assert(ad.positions[a]==contact and ad.ruleUnits[a].remaining_mp==2)
    assert(LAB.assaultStatus(id).stage=="approach")
end
local id="ordinary-assault"
begin(id)
assert(not LAB.presentAssaultCheck("Red",request(id,"resistance",66)).ok)
assert(not LAB.presentAssaultCheck("Red",request(id,"approach",66)).ok)
local ap=LAB.presentAssaultCheck("Blue",request(id,"approach",66))
assert(ap.ok,ap.reason)
assert(ap.result.passed and ap.result.fire_multiplier==2)
assert(labPanelClick("Blue",ap.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="resistance")
assert(not LAB.presentAssaultCheck("Blue",request(id,"approach",11)).ok)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
assert(LAB.assaultStatus(id).stage=="resistance")
local res=LAB.presentAssaultCheck("Red",request(id,"resistance",66))
assert(res.ok,res.reason)
assert(res.result.passed and res.result.defensive_shift==2)
assert(labPanelClick("Red",res.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="fire_exchange") -- never fabricate later steps
assert(p:undoLast().ok)
assert(LAB.assaultStatus(id).stage=="resistance")
assert(labPanelClick("Red",res.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="fire_exchange")
-- If all attackers fail approach, the defender still rolls, but a failing
-- defender is not disordered by that check (16.1.1).
ad,p=install()
local failure="failed-assault"
begin(failure)
local failed=LAB.presentAssaultCheck("Blue",request(failure,"approach",11))
assert(failed.ok and not failed.result.passed)
assert(labPanelClick("Blue",failed.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[a].state=="disorder")
local def=LAB.presentAssaultCheck("Red",request(failure,"resistance",11))
assert(def.ok and not def.result.passed and def.result.suppressed)
assert(labPanelClick("Red",def.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].state=="good" and LAB.assaultStatus(failure).stage=="fire_exchange")
print("PASS actual assault declaration, nearest enemy distance, contact move, ordered checks, defensive shift, suppression, save/undo and explicit next stage")
