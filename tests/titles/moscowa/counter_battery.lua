-- Single ordinary deployed battery vs single battery, raw dice 18.6.1.
-- All counters, printed values, map and calibration points are fictional.
dofile("dist/moscowa/Global.lua")
local a,b="counter-fire-a","counter-fire-b"
local ha,hb="010.010","011.011"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)local p=LAB.coords.hexCenter(hex,grid);return {x=p.x,z=p.y,y=1} end
local anchors={}
for _,h in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=h,world=world(h)} end
local objects={[a]={position=world(ha)},[b]={position=world(hb)}}
local off={x=-100000,y=1,z=-100000}
local function gun(id,side,hex,facing)
    return {id=id,arm="artillery",side=side,hex=hex,formation="line",facing=facing,state="good",artillery_state="deployed",
        strength=3,points=3,base=3,echelon="battery",morale=33,nationality=side,caliber="12",printed_fire_short=8,printed_fire_medium=4,
        printed_fire_long=2,printed_melee=4,mounted=false,max_range=12,ammo=2,first_fire_used=false,in_assault=false,assault_target=false}
end
local function install()
    local ad=LAB.installAdapter({ruleUnits={[a]=gun(a,"FR",ha,"SE"),[b]=gun(b,"RU",hb,"NW")},positions={[a]=ha,[b]=hb},grid=grid,anchors=anchors,
        validateObjects=false,runtime={getObject=function(guid)return objects[guid]end,place=function(guid,p)objects[guid].position=p;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local function spec(id,reviewed)
    return {id=id,finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},
        shooters={{guid=a,target_hex=hb,facing="front",direction="front",arc={"front"},supply={source="inherent",context_reviewed=true,evidence="fictional inherent shell"}}},
        targets={{guid=b,facing="front",counter_battery_reviewed=reviewed,counter_battery_evidence="fictional lone deployed gun, no stacked leaders"}}}
end
local ad,p=install()
assert(not LAB.beginTitleFirePhase(spec("unreviewed",false)).ok)
assert(LAB.beginTitleFirePhase(spec("lower",true)).ok)
local normal=LAB.resolveFireAttack("Blue",{id="normal",guid=a,target_hex=hb,dice=64})
assert(normal.ok and normal.counter_battery.status=="none" and normal.counter_battery.reason=="table_blank",normal.reason)
assert(normal.result.defense==8)
assert(normal.counter_battery_chain.status=="ok" and not normal.counter_battery_chain.explosion_triggered and normal.counter_battery_chain.ammo_spent==0)
local done=LAB.presentFirePhase()
assert(done.ok and #done.explosions==0)
assert(labPanelClick("Blue","fire-lower|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].strength>0)
ad,p=install()
assert(LAB.beginTitleFirePhase(spec("explodes",true)).ok)
local hit={id="counter",guid=a,target_hex=hb,dice=65}
assert(not LAB.resolveFireAttack("Red",hit).ok)
local fire=LAB.resolveFireAttack("Blue",hit)
assert(fire.ok and fire.counter_battery.effects.gun_destroyed==true,fire.reason)
assert(fire.counter_battery.dice==65 and ad.ruleUnits[b].strength==3 and ad.ruleUnits[a].ammo==2)
assert(fire.counter_battery_chain.status=="ok" and fire.counter_battery_chain.natural_dice==65 and not fire.counter_battery_chain.explosion_triggered)
assert(fire.counter_battery_chain.ammo_spent==0 and #fire.counter_battery_chain.removals==0)
local duplicate=LAB.resolveFireAttack("Blue",hit);assert(duplicate.duplicate and duplicate.counter_battery_chain.natural_dice==65)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install();assert(onLoad(saved).ok)
local exploded=LAB.presentFirePhase()
assert(exploded.ok and exploded.losses==3 and #exploded.explosions==1,exploded.reason)
assert(labPanelClick("Blue","fire-explodes|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].strength==0 and ad.ruleUnits[a].ammo==1 and ad.positions[b]==hb)
local nextSpec={id="next",finish_side="FR",shooters={{}},targets={{}},inject={}}
assert(LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
assert(not LAB.presentElimination("Red",b).ok)
objects[b].position=off
local removal=LAB.presentElimination("Red",b);assert(removal.ok,removal.reason)
assert(labPanelClick("Red",removal.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.positions[b]==nil and ad.ruleUnits[b].removed)
assert(LAB.beginFirePhase(nextSpec).reason~="fire_followups_pending")
assert(p:undoLast().ok and ad.positions[b]==hb)
assert(LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
print("PASS counter battery raw 64 vs 65, full gun elimination, ammo, actual removal gate and undo")
