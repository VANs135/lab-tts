-- Proofread artillery range and wagon supply tables, ordinary short fire.
-- All counters, printed values, ammunition balance and route reviews are synthetic.
dofile("dist/moscowa/Global.lua")
local a,b,w,t1,t2="gun-a","gun-b","wagon-a","target-a","target-b"
local ha,hb,hw,h1,h2="010.010","010.012","009.010","011.011","012.012"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)local h=LAB.coords.hexCenter(hex,grid);return {x=h.x,z=h.y,y=1} end
local anchors={}
for _,h in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=h,world=world(h)} end
local objects={[a]={position=world(ha)},[b]={position=world(hb)},[w]={position=world(hw)},[t1]={position=world(h1)},[t2]={position=world(h2)}}
local off={x=-100000,z=-100000,y=1}
local function gun(id,hex)
    return {id=id,arm="artillery",side="FR",hex=hex,formation="line",facing="SE",
        state="good",artillery_state="deployed",mounted=false,nationality="FR",caliber="12",
        points=3,strength=3,base=6,echelon="battery",morale=33,max_range=12,
        printed_fire_short=12,printed_fire_medium=8,printed_fire_long=4,printed_melee=4,
        ammo=2,first_fire_used=false,in_assault=false,assault_target=false}
end
local function target(id,hex)
    return {id=id,arm="infantry",side="RU",hex=hex,formation="line",facing="NW",
        state="good",points=5,strength=5,base=5,echelon="battalion",morale=33,in_assault=false,assault_target=false}
end
local failGuid
local function install(ammo)
    local ad=LAB.installAdapter({ruleUnits={[a]=gun(a,ha),[b]=gun(b,hb),
        [w]={id=w,arm="caisson",side="FR",hex=hw,nationality="FR",corps="I",caliber="12",ammo=ammo},
        [t1]=target(t1,h1),[t2]=target(t2,h2)},positions={[a]=ha,[b]=hb,[w]=hw,[t1]=h1,[t2]=h2},grid=grid,anchors=anchors,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,p)objects[guid].position=p;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function(guid) if guid==failGuid then return {ok=false,reason="fictional ammo write failure"} end return {ok=true} end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,
        hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install(1)
local function supply(hex)
    local route=LAB.coords.route(hex,hw,ad.grid)
    assert(route.ok and route.steps<=3)
    return {source="caisson",guid=w,context_reviewed=true,evidence="fictional reviewed route and clear edges",route=route.route,
        forbidden_edges={},zoi_hexes={}}
end
local function spec(id)
    return {id=id,finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},
        shooters={{guid=a,target_hex=h1,facing="front",direction="front",arc={"front"},supply=supply(ha)},
            {guid=b,target_hex=h2,facing="front",direction="front",arc={"front"},supply=supply(hb)}},
        targets={{guid=t1,facing="front"},{guid=t2,facing="front"}}}
end
local blocked=spec("blocked")
local route=blocked.shooters[1].supply.route
blocked.shooters[1].supply.forbidden_edges={route[1].."|"..route[2]}
assert(not LAB.beginTitleFirePhase(blocked).ok)
local phase=spec("artillery-one")
local begun=LAB.beginTitleFirePhase(phase)
assert(begun.ok,begun.reason)
local shot={id="art-a",guid=a,target_hex=h1,dice=11,distance=1}
local other={id="art-b",guid=b,target_hex=h2,dice=11,distance=2}
assert(not LAB.resolveFireAttack("Red",shot).ok)
local wrong={id="bad-shift",guid=a,target_hex=h1,dice=11,column_shift=0}
assert(not LAB.resolveFireAttack("Blue",wrong).ok)
local first=LAB.resolveFireAttack("Blue",shot)
assert(first.ok,first.reason)
assert(first.result.firepower==6 and first.ammo.source_guid==w and first.ammo.spent==1)
assert(first.result.attack.column_shift==2)
assert(LAB.resolveFireAttack("Blue",shot).duplicate)
assert(ad.ruleUnits[w].ammo==1)
assert(not LAB.resolveFireAttack("Blue",other).ok) -- same single remaining shell reserved
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install(1)
assert(onLoad(saved).ok)
assert(LAB.resolveFireAttack("Blue",shot).duplicate)
assert(not LAB.resolveFireAttack("Blue",other).ok)
local shown=LAB.presentFirePhase()
assert(shown.ok and shown.ammo_spent[w]==1 and shown.ammo_exhausted[1]==w,shown.reason)
assert(ad.ruleUnits[w].ammo==1)
assert(LAB.firePhaseDispatch("caisson_retire", w, "Blue").reason=="fire_losses_not_applied") -- 伤亡未落实前收尾命令被拒
local click="fire-artillery-one|option:apply"
failGuid=w
local failed=labPanelClick("Blue",click,"labBtn1")
assert(failed.ok and failed.retry and not failed.writeback.ok)
assert(ad.ruleUnits[w].ammo==1)
failGuid=nil
assert(p:retryWriteback().ok)
assert(ad.ruleUnits[w].ammo==0 and ad.ruleUnits[a].ammo==2)
assert(labPanelClick("Blue",click,"labBtn1").duplicate)
assert(p:undoLast().ok)
assert(ad.ruleUnits[w].ammo==1)
assert(labPanelClick("Blue",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[w].ammo==0)
-- The exhausted wagon must actually move to its player-confirmed battery
-- box before the fire phase can be replaced. It is not a destroyed wreck.
local nextSpec={id="next",finish_side="FR",shooters={{}},targets={{}},inject={}}
assert(LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
assert(not ad:declareMove("Blue",{id="spent",guid=w}).ok)
local retire={guid=w,battery_box_verified=true,evidence="fictional battery box outside board"}
assert(not LAB.presentCaissonRetirement("Blue",retire).ok)
objects[w].position=off
assert(ad:onDrop("Blue",w,off).kind=="caisson_retirement_pending")
assert(not LAB.presentCaissonRetirement("Red",retire).ok)
assert(not LAB.firePhaseDispatch("caisson_retire", w, "Red").ok) -- 收尾屏命令同守本方玩家
local removal=LAB.firePhaseDispatch("caisson_retire", w, "Blue")
assert(removal.ok,removal.reason)
assert(labPanelClick("Blue",removal.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.positions[w]==nil and ad.ruleUnits[w].removed and ad.ruleUnits[w].ammo_status=="battery_box")
assert(p:undoLast().ok and ad.positions[w]==hw and ad.ruleUnits[w].ammo==0)
assert(LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
objects[w].position=off
assert(labPanelClick("Blue",removal.action_id.."|option:apply","labBtn1").writeback.ok)
for index,event in ipairs(shown.followups.morale) do
    if event.required then
        local morale=LAB.presentFireMorale("Red",{event_id=event.event_id,dice=66,context_reviewed=true,evidence="fictional ordinary morale",modifiers={}})
        assert(morale.ok,morale.reason)
        assert(labPanelClick("Red","fire-morale-artillery-one-"..index.."|option:apply","labBtn1").writeback.ok)
    end
end
assert(LAB.beginFirePhase(nextSpec).reason~="fire_followups_pending")
local supplyTry={guid=w,turn_id="fictional-turn-1",phase="reorganization",dice=4,context_reviewed=true,
    evidence="fictional reviewed reorganization and ordinary resupply",edition="30_year",ordinary_resupply=true}
assert(not LAB.presentCaissonResupply("Red",supplyTry).ok)
local failedSupply=LAB.presentCaissonResupply("Blue",supplyTry)
assert(failedSupply.ok and not failedSupply.result.resupplied,failedSupply.reason)
assert(labPanelClick("Blue",failedSupply.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[w].ammo_status=="battery_box")
supplyTry.dice=6
assert(not LAB.presentCaissonResupply("Blue",supplyTry).ok)
supplyTry.turn_id="fictional-turn-2"
local filled=LAB.presentCaissonResupply("Blue",supplyTry)
assert(filled.ok and filled.result.resupplied,filled.reason)
assert(labPanelClick("Blue",filled.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[w].ammo_status=="reinforcement_pending" and ad.ruleUnits[w].ammo==0 and ad.positions[w]==nil)
local saved2=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install(1)
assert(onLoad(saved2).ok)
assert(ad.ruleUnits[w].ammo_status=="reinforcement_pending" and ad.positions[w]==nil)
assert(LAB.presentCaissonResupply("Blue",supplyTry).duplicate)
assert(p:undoLast().ok and ad.ruleUnits[w].ammo_status=="battery_box")
assert(labPanelClick("Blue",filled.action_id.."|option:apply","labBtn1").writeback.ok)
-- Verified next reinforcement draw: return only to an empty reviewed
-- matching corps supply hex, no early supply and no invented map station IDs.
local hs="009.012"
local returning={guid=w,resupply_turn_id=supplyTry.turn_id,draw_id="fictional-reinforcement-next",phase="reinforcement",
    next_draw_verified=true,context_reviewed=true,evidence="fictional player reviewed next draw and matching corps station",
    station_hex=hs,station_verified=true,station_side="FR",station_corps="II",imperial_guard=false,
    map={exists=function(h)local x,y=LAB.coords.parseHex(h);return x and LAB.coords.inGrid(x,y,grid)end,
        terrain=function()return {terrain="Clear",sub=""}end}}
assert(not LAB.presentCaissonReturn("Blue",returning).ok)
returning.station_corps="I";returning.station_hex=ha
assert(not LAB.presentCaissonReturn("Blue",returning).ok)
returning.station_hex=hs
assert(not LAB.presentCaissonReturn("Red",returning).ok)
local restored=LAB.presentCaissonReturn("Blue",returning)
assert(restored.ok and restored.result.capacity==12,restored.reason)
failGuid=w
local returnClick=restored.action_id.."|option:apply"
local partialReturn=labPanelClick("Blue",returnClick,"labBtn1")
assert(partialReturn.retry and not partialReturn.writeback.ok)
assert(ad.positions[w]==nil and ad.ruleUnits[w].ammo==0)
failGuid=nil
assert(p:retryWriteback().ok)
assert(ad.positions[w]==hs and ad.ruleUnits[w].ammo==12 and ad.ruleUnits[w].removed==false)
assert(LAB.presentCaissonReturn("Blue",returning).duplicate)
assert(p:undoLast().ok)
assert(ad.positions[w]==nil and ad.ruleUnits[w].ammo_status=="reinforcement_pending" and ad.ruleUnits[w].ammo==0)
assert(objects[w].position.x==off.x and objects[w].position.z==off.z)
assert(labPanelClick("Blue",returnClick,"labBtn1").writeback.ok)
assert(ad.positions[w]==hs and ad.ruleUnits[w].ammo==12)
print("PASS confirmed next reinforcement caisson actual station placement, standard capacity, retry/undo and duplicate")
print("PASS exhausted intact caisson physical battery box, once-per-turn resupply, reinforcement pending, save/undo")
objects[w].position=world(hw)
-- Independent fixture: a direct inherent supply, distance two, no mitraille.
ad,p=install(2)
local distanceTwo=spec("artillery-two")
distanceTwo.shooters={distanceTwo.shooters[2]}
distanceTwo.shooters[1].supply={source="inherent",context_reviewed=true,evidence="fictional inherent supply"}
distanceTwo.targets={distanceTwo.targets[2]}
assert(LAB.beginTitleFirePhase(distanceTwo).ok)
local resolved=LAB.resolveFireAttack("Blue",other)
assert(resolved.ok,resolved.reason)
assert(resolved.ammo.source_guid==b and resolved.result.attack.column_shift==0)
local endTwo=LAB.presentFirePhase()
assert(endTwo.ok and endTwo.ammo_spent[b]==1)
assert(labPanelClick("Blue","fire-artillery-two|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].ammo==1 and ad.ruleUnits[w].ammo==2)
print("PASS title short artillery range, loss-scaled fire, adjacent +2, verified wagon path, reserve/consume ammo, save/retry/undo, inherent supply")
