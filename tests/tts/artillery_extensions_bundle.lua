-- Verify that the generated title bundle really wires both authored
-- artillery extensions to the existing shared engine modules. This is
-- a packaged entry smoke, not a claim of actual fire-flow integration.
dofile("dist/moscowa/Global.lua")
assert(LAB.artilleryChain and type(LAB.artilleryChain.settle)=="function")
assert(LAB.howitzerFire and type(LAB.howitzerFire.options)=="function")
local missing=LAB.artilleryChain.settle({event_id="fictional-chain",counter_battery={dice=65}})
assert(missing.status=="blocked" and missing.requires_tables[1]=="artillery_counter_battery")
local off=LAB.howitzerFire.options({})
assert(off.status=="ok" and off.optional.howitzer~=true)
local on=LAB.howitzerFire.options({optional={howitzer=true}})
assert(on.status=="ok" and on.optional.howitzer==true)
local invalid=LAB.howitzerFire.options({optional={howitzer="true"}})
assert(invalid.status=="invalid")
local supply=LAB.howitzerFire.supplyContract()
assert(supply.status=="blocked" and #supply.required>0)
print("PASS packaged #94/#95 artillery extension APIs retain explicit data blockers and default-off option")

-- The packaged title leader facts are now available without a fixture-only
-- setLeaderFacts call. Actual detached howitzer declarations use them.
assert(LAB.leaderFacts==LAB.title_leader_facts and LAB.leaderFacts.byUnitId("mos-FR-2423b2d99cb3").special_artillery)
local function howitzerFixture(nearEnemy)
    local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
        radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
    local function world(hex)local p=LAB.coords.hexCenter(hex,grid);return {x=p.x,z=p.y,y=1} end
    local anchors={};for _,h in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=h,world=world(h)} end
    local target="020.020";local landing=LAB.coords.neighbor(target,"E",grid)
    local positions,units,objects,decl={}, {},{},{}
    for i,dir in ipairs({"W","NW","SW"}) do
        local hex=target;for q=1,6 do hex=LAB.coords.neighbor(hex,dir,grid) end
        local guid="fiction-howitzer-gun-"..i
        positions[guid]=hex;units[guid]={id=guid,arm="artillery",side="FR",hex=hex,formation="line",facing="E",state="good",artillery_state="deployed",
            strength=3,points=3,base=3,echelon="battery",morale=33,nationality="FR",caliber="12",printed_fire_short=8,printed_fire_medium=4,
            printed_fire_long=2,printed_melee=4,mounted=false,max_range=12,ammo=2,first_fire_used=false,in_assault=false,assault_target=false}
        decl[#decl+1]={guid=guid,los=i~=1,supply={source="inherent",context_reviewed=true,evidence="fictional actual inherent supply"}}
    end
    local leader="fiction-artillery-officer"
    positions[leader]=positions[decl[1].guid];units[leader]={id=leader,unitId="mos-FR-2423b2d99cb3",arm="general",side="FR",hex=positions[leader],state="good",strength=0,points=0}
    positions["fiction-friendly-drift"]=landing
    units["fiction-friendly-drift"]={id="fiction-friendly-drift",arm="infantry",side="FR",hex=landing,formation="line",facing="E",state="good",strength=4,points=4,base=4}
    if nearEnemy then
        local hex=LAB.coords.neighbor(positions[decl[2].guid],"NE",grid)
        positions["fiction-short-enemy"]=hex;units["fiction-short-enemy"]={id="fiction-short-enemy",arm="infantry",side="RU",hex=hex,formation="line",state="good",strength=4,points=4,base=4}
    end
    for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local state=LAB.command.newState({turn=4,hour=9,minute=0});state.phase="fire";state.phase_index=3
    local req={id="fictional-howitzer-plan",side="FR",guns=decl,target_hex=target,context_reviewed=true,marker_reviewed=true,
        evidence="fictional physical marker orientation and individual LOS decisions",marker_one_edge="E",directions={"E","SE","SW","W","NW","NE"},
        direction_die=1,distance_die=4,opts={optional={howitzer=true}},command_state=state,
        map={exists=function(h)return LAB.coords.parseHex(h)~=nil end,terrain=function(h)return {terrain=h==landing and "Village" or "Clear",sub=""} end}}
    return ad,p,req,landing
end
local ad,p,near=howitzerFixture(true)
local rejected=LAB.presentHowitzerPlan("Blue",near)
assert(not rejected.ok and rejected.reason=="enemy within battery short range",rejected.reason)
local ad,p,req,landing=howitzerFixture(false)
assert(not LAB.presentHowitzerPlan("Red",req).ok)
req.opts={};assert(not LAB.presentHowitzerPlan("Blue",req).ok);req.opts={optional={howitzer=true}}
req.command_state.minute=30;assert(not LAB.presentHowitzerPlan("Blue",req).ok);req.command_state.minute=0
req.directions[2]="W";assert(not LAB.presentHowitzerPlan("Blue",req).ok);req.directions[2]="SE"
local plan=LAB.presentHowitzerPlan("Blue",req)
assert(plan.ok,tostring(plan.reason).." / "..tostring(plan.detail and plan.detail.reason))
assert(plan.result.long_fire==6 and plan.result.ammo_spent==0 and plan.result.shift==2 and plan.result.modified_distance==6
    and plan.result.modifiers.special_artillery_leader and plan.result.drift.distance==1 and plan.result.target_hex==landing)
assert(#plan.result.occupants==1 and plan.result.occupants[1]=="fiction-friendly-drift" and plan.result.status=="scatter_resolved_fire_pending")
assert(labPanelClick("Blue",plan.action_id.."|option:apply","labBtn1").writeback.ok)
assert(onLoad(onSave()).ok and LAB.presentHowitzerPlan("Blue",req).duplicate)
for _,d in ipairs(req.guns) do assert(ad.ruleUnits[d.guid].ammo==2 and not ad.ruleUnits[d.guid].first_fire_used) end
req.id="another-this-turn";assert(not LAB.presentHowitzerPlan("Blue",req).ok)
print("PASS actual detached howitzer declaration: whole hour, three supplied deployed guns, no enemy short range, title leader, real drift dice and friendly actual landing, no ammo spent")
