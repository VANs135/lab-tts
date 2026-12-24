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
local function howitzerFixture(nearEnemy,emptyLanding,occupiedStrength,enemyTarget,village,secondFire,initialDisorder)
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
    if not occupiedStrength then positions[leader]=positions[decl[1].guid];units[leader]={id=leader,unitId="mos-FR-2423b2d99cb3",arm="general",side="FR",hex=positions[leader],state="good",strength=0,points=0} end
    if not emptyLanding then
        positions["fiction-friendly-drift"]=landing
        units["fiction-friendly-drift"]={id="fiction-friendly-drift",arm="infantry",side=enemyTarget and "RU" or "FR",hex=landing,formation=occupiedStrength and "column" or "line",facing="E",state=initialDisorder and "disorder" or "good",strength=occupiedStrength or 4,points=occupiedStrength or 4,base=occupiedStrength or 4,echelon="battalion",morale=33,printed_movement=4,in_assault=false,assault_target=false}
    end
    if nearEnemy then
        local hex=LAB.coords.neighbor(positions[decl[2].guid],"NE",grid)
        positions["fiction-short-enemy"]=hex;units["fiction-short-enemy"]={id="fiction-short-enemy",arm="infantry",side="RU",hex=hex,formation="line",state="good",strength=4,points=4,base=4}
    end
    for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local fireMarker="fiction-fire-marker";objects[fireMarker]={position=world(landing),present=false}
    local marker2="fiction-fire-marker-2";local secondLanding=LAB.coords.neighbor(landing,"E",grid)
    if secondFire then objects[marker2]={position=world(secondLanding),present=false} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        addMarker=function(rec)assert(rec.guid==fireMarker or secondFire and rec.guid==marker2);objects[rec.guid].position=world(rec.hex);objects[rec.guid].present=true;return {ok=true}end,
        removeMarker=function(rec)assert(rec.guid==fireMarker or secondFire and rec.guid==marker2);objects[rec.guid].position={x=-100000,y=1,z=-100000};objects[rec.guid].present=false;return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local state=LAB.command.newState({turn=4,hour=9,minute=0});state.phase="fire";state.phase_index=3
    local req={id="fictional-howitzer-plan",side="FR",guns=decl,target_hex=target,context_reviewed=true,marker_reviewed=true,
        evidence="fictional physical marker orientation and individual LOS decisions",marker_one_edge="E",directions={"E","SE","SW","W","NW","NE"},
        direction_die=1,distance_die=occupiedStrength and 3 or 4,opts={optional={howitzer=true}},command_state=state,
        map={sides={"E","SE","SW","W","NW","NE"},neighbour=function(h,d)return LAB.coords.neighbor(h,d,grid) end,
            exists=function(h)local c,r=LAB.coords.parseHex(h);return c and LAB.coords.inGrid(c,r,grid) end,
            terrain=function(h)return {terrain=(h==landing and (not occupiedStrength or village) or secondFire and h==secondLanding) and "Village" or "Clear",sub=""} end,
            crossing=function(from,to)for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
                if LAB.coords.neighbor(from,dir,grid)==to then return {known=true,side=dir,slope=0,river=0,stream=0,bridge=0,ferry=0} end end
                return {known=false} end}}
    return ad,p,req,landing,objects,fireMarker,marker2,secondLanding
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

-- The prior scatter landed on a real friendly unit: cannot use an empty
-- hex shortcut. A separate authentic empty Village can burn even with
-- no counter present, using one actual reviewed marker and natural dice.
assert(not LAB.presentHowitzerEmptyResult("Blue",{plan_id="fictional-howitzer-plan",dice=65,context_reviewed=true,evidence="fictional occupied rejection"}).ok)
local occupiedIgnition=LAB.presentHowitzerOccupiedResult("Blue",{plan_id="fictional-howitzer-plan",dice=65,context_reviewed=true,evidence="fictional occupied ignition pending",map=req.map})
assert(not occupiedIgnition.ok and occupiedIgnition.reason=="single ordinary bound good infantry column required",occupiedIgnition.reason)
local ad,p,req,landing,physical,markerGuid=howitzerFixture(false,true)
local empty=LAB.presentHowitzerPlan("Blue",req);assert(empty.ok and #empty.result.occupants==0,empty.reason)
assert(labPanelClick("Blue",empty.action_id.."|option:apply","labBtn1").writeback.ok)
local resultReq={plan_id=req.id,dice=65,context_reviewed=true,evidence="fictional physical fire marker on scattered empty Village",map=req.map}
assert(not LAB.presentHowitzerEmptyResult("Blue",resultReq).ok)
resultReq.marker_reviewed=true;resultReq.marker_guid=req.guns[1].guid
assert(not LAB.presentHowitzerEmptyResult("Blue",resultReq).ok)
resultReq.marker_guid=markerGuid
local wrong=physical[markerGuid].position;physical[markerGuid].position=physical[req.guns[1].guid].position
assert(not LAB.presentHowitzerEmptyResult("Blue",resultReq).ok);physical[markerGuid].position=wrong
local ignition=LAB.presentHowitzerEmptyResult("Blue",resultReq)
assert(ignition.ok and ignition.result.marker_added and ignition.result.empty_hex_marked and ignition.result.ammo_spent==0,ignition.reason)
assert(labPanelClick("Blue",ignition.action_id.."|option:apply","labBtn1").writeback.ok)
local id=ignition.result.marker_key
assert(p:markerState(id).present and p:markerState(id).hex==landing and physical[markerGuid].present and onLoad(onSave()).ok)
assert(LAB.presentHowitzerEmptyResult("Blue",resultReq).duplicate)
resultReq.dice=66;assert(not LAB.presentHowitzerEmptyResult("Blue",resultReq).ok)
-- Actual empty reorganization phase: a failed die isn't rerolled, later
-- successful die removes the existing marker; undo restores it.
local cmd=LAB.command.newState({turn=req.command_state.turn,hour=9,minute=0})
cmd.phase="reorganization";cmd.phase_index=5
local extinguish={marker_id=id,side="FR",die=4,context_reviewed=true,evidence="fictional actual empty reorganization fire check",command_state=cmd}
local failed=LAB.presentEmptyFireExtinguish("Blue",extinguish)
assert(failed.ok and failed.result.still_burning,failed.reason)
assert(labPanelClick("Blue",failed.action_id.."|option:apply","labBtn1").writeback.ok)
assert(physical[markerGuid].present and p:markerState(id).present)
extinguish.die=5;assert(not LAB.presentEmptyFireExtinguish("Blue",extinguish).ok)
cmd.turn=cmd.turn+1
local done=LAB.presentEmptyFireExtinguish("Blue",extinguish);assert(done.ok and done.result.hexes[1].extinguished,done.reason)
assert(labPanelClick("Blue",done.action_id.."|option:apply","labBtn1").writeback.ok)
assert(not physical[markerGuid].present and not p:markerState(id).present)
assert(p:undoLast().ok and physical[markerGuid].present and p:markerState(id).present)
assert(onLoad(onSave()).ok)
print("PASS actual empty Village howitzer ignition, bound marker at real hex, natural roll lock, empty reorganization fail/save/no redo, later extinction and physical restoration")

-- One actual Clear infantry column, whether friendly or enemy. The
-- detachment uses its already-confirmed combined long value, not a normal
-- three-shooter batch with invented shooters or spent ammunition.
do
local function occupied(strength,enemy,zeroLoss)
    local ad,p,req,landing,objects=howitzerFixture(false,false,strength,enemy)
    local plan=LAB.presentHowitzerPlan("Blue",req);assert(plan.ok,plan.reason)
    assert(plan.result.target_hex==landing and plan.result.long_fire==6 and #plan.result.occupants==1)
    assert(labPanelClick("Blue",plan.action_id.."|option:apply","labBtn1").writeback.ok)
    local guid=plan.result.occupants[1]
    local combat=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
    local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
    local defense=LAB.shooting.fireDefense(defenses,{personnel={"infantry"},formation="column",terrain="Clear",facing="front"})
    local die,loss
    for t=1,6 do for n=1,6 do
        local shot=LAB.fire.resolve({firepower=6,defense=defense.defense,dice=t*10+n,table=combat})
        if shot.effects and ((zeroLoss and shot.effects.losses==0) or (not zeroLoss and shot.effects.losses>0)) then die=t*10+n;loss=shot.effects.losses end
    end end
    assert(die,"actual combat die")
    local resultReq={plan_id=req.id,dice=die,context_reviewed=true,evidence="fictional actual ordinary scatter column",map=req.map}
    assert(not LAB.presentHowitzerOccupiedResult("Red",resultReq).ok)
    local shot=LAB.presentHowitzerOccupiedResult("Blue",resultReq)
    assert(shot.ok,shot.reason);assert(shot.result.allocation.applied==math.min(strength,loss) and shot.result.firepower==6)
    assert(labPanelClick("Blue",shot.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(onLoad(onSave()).ok and LAB.presentHowitzerOccupiedResult("Blue",resultReq).duplicate)
    local st=ad.ruleUnits[guid];assert(st.strength==strength-math.min(strength,loss))
    resultReq.dice=die==11 and 12 or 11
    assert(not LAB.presentHowitzerOccupiedResult("Blue",resultReq).ok);resultReq.dice=die
    for _,d in ipairs(req.guns) do assert(ad.ruleUnits[d.guid].ammo==2 and not ad.ruleUnits[d.guid].first_fire_used) end
    if st.strength==0 or loss>0 then
        local nextId=req.id;req.id="fictional-next-howitzer"
        local blocked=LAB.presentHowitzerPlan("Blue",req)
        assert(not blocked.ok and blocked.reason=="occupied howitzer consequences pending",blocked.reason)
        req.id=nextId
    end
    if st.strength==0 then
        assert(LAB.howitzerOccupiedStatus(req.id).stage=="removal_pending")
        assert(not LAB.presentElimination(enemy and "Red" or "Blue",guid).ok)
        objects[guid].position={x=-100000,y=1,z=-100000}
        local removed=LAB.presentElimination(enemy and "Red" or "Blue",guid)
        assert(removed.ok,removed.reason)
        assert(labPanelClick(enemy and "Red" or "Blue",removed.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.howitzerOccupiedStatus(req.id).stage=="complete" and not ad.positions[guid] and onLoad(onSave()).ok)
    elseif loss>0 then
        assert(LAB.howitzerOccupiedStatus(req.id).stage=="morale_pending")
        local moraleReq={plan_id=req.id,dice=11,context_reviewed=true,evidence="fictional target morale",modifiers={}}
        local owner=enemy and "Red" or "Blue"
        assert(not LAB.presentHowitzerOccupiedMorale(enemy and "Blue" or "Red",moraleReq).ok)
        local m=LAB.presentHowitzerOccupiedMorale(owner,moraleReq);assert(m.ok,m.reason)
        assert(labPanelClick(owner,m.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.ruleUnits[guid].state=="disorder" and LAB.howitzerOccupiedStatus(req.id).stage=="complete")
        assert(onLoad(onSave()).ok and LAB.presentHowitzerOccupiedMorale(owner,moraleReq).duplicate)
        assert(p:undoLast().ok and LAB.howitzerOccupiedStatus(req.id).stage=="morale_pending" and ad.ruleUnits[guid].state=="good")
        assert(labPanelClick(owner,m.action_id.."|option:apply","labBtn1").writeback.ok)
    else
        assert(LAB.howitzerOccupiedStatus(req.id).stage=="complete" and st.state=="good")
    end
end
occupied(6,true,false)
occupied(1,false,false)
occupied(4,false,true)
print("PASS actual occupied howitzer scatter: combined long fire, enemy surviving morale, friendly elimination/no loss, save/load and no ammunition or first-fire debit")
end

do
local function burningColumn(strength,moraleDie)
    local ad,p,req,landing,objects,marker=howitzerFixture(false,false,strength,true,true)
    local plan=LAB.presentHowitzerPlan("Blue",req);assert(plan.ok and plan.result.target_hex==landing,plan.reason)
    assert(labPanelClick("Blue",plan.action_id.."|option:apply","labBtn1").writeback.ok)
    local guid=plan.result.occupants[1]
    local fireReq={plan_id=req.id,dice=65,context_reviewed=true,evidence="fictional natural occupied Village ignition",map=req.map}
    assert(not LAB.presentHowitzerOccupiedResult("Blue",fireReq).ok)
    fireReq.marker_guid=marker;fireReq.marker_reviewed=true
    local old=objects[marker].position;objects[marker].position=objects[req.guns[1].guid].position
    assert(not LAB.presentHowitzerOccupiedResult("Blue",fireReq).ok);objects[marker].position=old
    local burn=LAB.presentHowitzerOccupiedResult("Blue",fireReq)
    assert(burn.ok and burn.result.ignition.marker_added and burn.result.allocation.applied==1 and burn.result.defense==7,burn.reason)
    assert(labPanelClick("Blue",burn.action_id.."|option:apply","labBtn1").writeback.ok)
    local markerId=burn.result.ignition.marker_key
    assert(objects[marker].present and p:markerState(markerId).hex==landing and ad.ruleUnits[guid].strength==strength-1)
    assert(onLoad(onSave()).ok and LAB.presentHowitzerOccupiedResult("Blue",fireReq).duplicate)
    if strength==1 then
        assert(LAB.howitzerOccupiedStatus(req.id).stage=="removal_pending")
        objects[guid].position={x=-100000,y=1,z=-100000}
        local removed=LAB.presentElimination("Red",guid);assert(removed.ok,removed.reason)
        assert(labPanelClick("Red",removed.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.howitzerOccupiedStatus(req.id).stage=="complete" and objects[marker].present)
        return
    end
    assert(ad.ruleUnits[guid].state=="disorder" and LAB.howitzerOccupiedStatus(req.id).stage=="morale_pending")
    local mr={plan_id=req.id,dice=moraleDie,context_reviewed=true,evidence="fictional actual fire disorder then casualty morale",modifiers={}}
    local checked=LAB.presentHowitzerOccupiedMorale("Red",mr);assert(checked.ok,checked.reason)
    assert(labPanelClick("Red",checked.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(checked.result.results[1].total_modifier==-3 and onLoad(onSave()).ok)
    if moraleDie==66 then
        assert(ad.ruleUnits[guid].state=="disorder" and LAB.howitzerOccupiedStatus(req.id).stage=="complete")
        return
    end
    assert(ad.ruleUnits[guid].state=="pgd" and LAB.howitzerOccupiedStatus(req.id).stage=="rout_pending")
    local route={plan_id=req.id,context_reviewed=true,evidence="fictional actual ordinary retreat",harassment_clear=true,choices={},zones={},map=req.map}
    assert(not LAB.presentHowitzerOccupiedRout("Blue",route).ok)
    local moved=LAB.presentHowitzerOccupiedRout("Red",route)
    for _=1,12 do
        if moved.ok then break end
        assert(moved.detail and moved.detail.options and #moved.detail.options>0,moved.reason)
        local choices={}
        for i=2,#moved.detail.path do choices[#choices+1]=moved.detail.path[i] end
        local preferred=req.map.neighbour(moved.detail.path[#moved.detail.path],"E")
        local chosen=moved.detail.options[1].next_hex
        for _,option in ipairs(moved.detail.options) do if option.next_hex==preferred then chosen=preferred end end
        choices[#choices+1]=chosen;route.choices=choices
        moved=LAB.presentHowitzerOccupiedRout("Red",route)
    end
    assert(moved.ok,moved.reason)
    assert(moved.result.path.total_cost==6 and moved.result.path.remaining_mp==0)
    assert(labPanelClick("Red",moved.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.positions[guid]~=landing and ad.ruleUnits[guid].state=="pgd" and LAB.howitzerOccupiedStatus(req.id).stage=="complete")
    assert(objects[marker].present and onLoad(onSave()).ok)
    assert(p:undoLast().ok and ad.positions[guid]==landing and LAB.howitzerOccupiedStatus(req.id).stage=="rout_pending")
    assert(labPanelClick("Red",moved.action_id.."|option:apply","labBtn1").writeback.ok)
end
burningColumn(6,66)
burningColumn(6,11)
burningColumn(1,nil)
print("PASS actual occupied Village ignition, physical marker, auto disorder, actual casualty morale and full PGD retreat, elimination keeps fire")
end

do
local function fireReorg(failCheck,twoFires)
    local ad,p,req,landing,objects,marker,marker2,secondLanding=howitzerFixture(false,false,6,true,true,twoFires)
    local function confirm(side,action)
        assert(action.ok,action.reason)
        assert(labPanelClick(side,action.action_id.."|option:apply","labBtn1").writeback.ok)
    end
    local plan=LAB.presentHowitzerPlan("Blue",req);confirm("Blue",plan)
    local guid=plan.result.occupants[1]
    local burn=LAB.presentHowitzerOccupiedResult("Blue",{plan_id=req.id,dice=65,context_reviewed=true,evidence="fictional first real village fire",map=req.map,marker_guid=marker,marker_reviewed=true})
    confirm("Blue",burn)
    local markerId=burn.result.ignition.marker_key
    confirm("Red",LAB.presentHowitzerOccupiedMorale("Red",{plan_id=req.id,dice=66,context_reviewed=true,evidence="fictional earlier casualty morale",modifiers={}}))
    assert(ad.ruleUnits[guid].state=="disorder")
    local markerId2
    if twoFires then
        req.command_state.turn=req.command_state.turn+1;req.id="second-fictional-fire-plan"
        req.target_hex=req.map.neighbour(req.target_hex,"E")
        local plan2=LAB.presentHowitzerPlan("Blue",req);confirm("Blue",plan2)
        assert(plan2.result.target_hex==secondLanding and #plan2.result.occupants==0)
        local burn2=LAB.presentHowitzerEmptyResult("Blue",{plan_id=req.id,dice=65,context_reviewed=true,evidence="fictional second real empty fire",map=req.map,marker_guid=marker2,marker_reviewed=true})
        confirm("Blue",burn2);markerId2=burn2.result.marker_key
    end
    local cmd=LAB.command.newState({turn=req.command_state.turn+1,hour=9,minute=0})
    cmd.phase="reorganization";cmd.phase_index=5
    local extinguish={marker_id=markerId2 or markerId,side="FR",die=5,context_reviewed=true,evidence="fictional real reorganization extinction",command_state=cmd}
    assert(not LAB.presentEmptyFireExtinguish("Blue",extinguish).ok)
    local reorg={side="FR",context_reviewed=true,evidence="fictional all burning hexes in this reorganization",command_state=cmd,map=req.map}
    local frozen=LAB.presentFireReorganization("Blue",reorg);confirm("Blue",frozen)
    assert(#frozen.result.entries==(twoFires and 2 or 1))
    assert(LAB.fireReorganizationStatus(cmd.turn).stage=="morale_pending")
    assert(not LAB.presentFireReorgExtinguish("Blue",extinguish).ok and not LAB.presentEmptyFireExtinguish("Blue",extinguish).ok)
    local mr={marker_id=markerId,dice=failCheck and 11 or 66,context_reviewed=true,evidence="fictional fire-specific reorganization morale",
        modifiers={},command_state=cmd,recovery_edge=not failCheck and "NE" or nil}
    assert(not LAB.presentFireReorgMorale("Blue",mr).ok)
    local tested=LAB.presentFireReorgMorale("Red",mr);confirm("Red",tested)
    assert(onLoad(onSave()).ok and LAB.presentFireReorgMorale("Red",mr).duplicate)
    if failCheck then
        assert(ad.ruleUnits[guid].state=="pgd" and LAB.fireReorganizationStatus(cmd.turn).stage=="rout_pending")
        assert(not LAB.presentFireReorgExtinguish("Blue",extinguish).ok)
        local route={marker_id=markerId,context_reviewed=true,evidence="fictional reorganization PGD actual legal route",choices={},zones={},harassment_clear=true,map=req.map,command_state=cmd}
        local moved=LAB.presentFireReorgRout("Red",route)
        for _=1,12 do
            if moved.ok then break end
            assert(moved.detail and moved.detail.options and #moved.detail.options>0,moved.reason)
            local choices={}
            for i=2,#moved.detail.path do choices[#choices+1]=moved.detail.path[i] end
            local preferred=req.map.neighbour(moved.detail.path[#moved.detail.path],"E")
            local chosen=moved.detail.options[1].next_hex
            for _,option in ipairs(moved.detail.options) do if option.next_hex==preferred then chosen=preferred end end
            choices[#choices+1]=chosen;route.choices=choices
            moved=LAB.presentFireReorgRout("Red",route)
        end
        confirm("Red",moved)
        assert(ad.positions[guid]~=landing and moved.result.path.total_cost==6 and LAB.fireReorganizationStatus(cmd.turn).stage=="extinguish_pending")
    else
        assert(ad.ruleUnits[guid].state=="good" and ad.ruleUnits[guid].facing.edge=="NE" and LAB.fireReorganizationStatus(cmd.turn).stage=="extinguish_pending")
    end
    local rolled=LAB.presentFireReorgExtinguish("Blue",extinguish);confirm("Blue",rolled)
    assert(rolled.result.rolled and rolled.result.hexes[1].extinguished)
    if failCheck then assert(rolled.result.morale_failed) end
    if twoFires then
        assert(not objects[marker2].present and objects[marker].present)
        extinguish.marker_id=markerId;extinguish.die=4
        local remains=LAB.presentFireReorgExtinguish("Blue",extinguish);confirm("Blue",remains)
        assert(remains.result.still_burning and objects[marker].present)
    end
    assert(LAB.fireReorganizationStatus(cmd.turn).stage=="complete" and onLoad(onSave()).ok)
    assert(LAB.presentFireReorgExtinguish("Blue",extinguish).duplicate)
    extinguish.die=6;assert(not LAB.presentFireReorgExtinguish("Blue",extinguish).ok);extinguish.die=twoFires and 4 or 5
    assert(p:undoLast().ok and LAB.fireReorganizationStatus(cmd.turn).stage=="extinguish_pending")
end
fireReorg(false,true)
fireReorg(true,false)
print("PASS full burning-hex reorg plan: all morale/PGD before dice, actual recovery facing, two markers, failed morale still rolls, save/undo and no reroll")
end

-- 18.15.5: a newly burning hex with an already-disordered ordinary
-- counter makes it PGD immediately. No failed morale die is fabricated.
-- 12.12.2: finish the actual rout first; any 17.3.1 casualty
-- morale is still recorded against that real PGD state, without rerouting.
do
local function run(moraleDie)
    local ad,p,req,landing,objects,marker=howitzerFixture(false,false,6,true,true,false,true)
    local plan=LAB.presentHowitzerPlan("Blue",req);assert(plan.ok,plan.reason)
    assert(labPanelClick("Blue",plan.action_id.."|option:apply","labBtn1").writeback.ok)
    local guid=plan.result.occupants[1]
    local fireReq={plan_id=req.id,dice=65,context_reviewed=true,evidence="fictional new Village fire in disorder",map=req.map,
        marker_guid=marker,marker_reviewed=true}
    local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
    local defense=defenses.rows["infantry|general|disorder"].cells["Village|front"].defense
    local burn=LAB.presentHowitzerOccupiedResult("Blue",fireReq)
    assert(burn.ok and burn.result.automatic_fire_rout and burn.result.state_after=="pgd" and burn.result.defense==defense,burn.reason)
    assert(burn.result.allocation.applied>0 and burn.result.morale_required,"fixture requires actual casualty morale")
    assert(labPanelClick("Blue",burn.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.ruleUnits[guid].state=="pgd" and ad.ruleUnits[guid].formation=="pgd" and ad.positions[guid]==landing and objects[marker].present)
    assert(LAB.howitzerOccupiedStatus(req.id).stage=="rout_pending")
    local mr={plan_id=req.id,dice=moraleDie,context_reviewed=true,evidence="fictional actual post-rout casualty morale",modifiers={}}
    assert(not LAB.presentHowitzerOccupiedMorale("Red",mr).ok)
    local other={};for k,v in pairs(req) do other[k]=v end;other.id="other-plan-during-automatic-rout"
    assert(not LAB.presentHowitzerPlan("Blue",other).ok)
    local route={plan_id=req.id,context_reviewed=true,evidence="fictional actual automatic fire rout",harassment_clear=true,choices={},zones={},map=req.map}
    assert(not LAB.presentHowitzerOccupiedRout("Blue",route).ok)
    local moved=LAB.presentHowitzerOccupiedRout("Red",route)
    for _=1,12 do
        if moved.ok then break end
        assert(moved.detail and moved.detail.options and #moved.detail.options>0,moved.reason)
        local choices={}
        for i=2,#moved.detail.path do choices[#choices+1]=moved.detail.path[i] end
        local preferred=req.map.neighbour(moved.detail.path[#moved.detail.path],"E")
        local chosen=moved.detail.options[1].next_hex
        for _,option in ipairs(moved.detail.options) do if option.next_hex==preferred then chosen=preferred end end
        choices[#choices+1]=chosen;route.choices=choices
        moved=LAB.presentHowitzerOccupiedRout("Red",route)
    end
    assert(moved.ok and moved.result.path.total_cost==6 and moved.result.path.remaining_mp==0,moved.reason)
    assert(labPanelClick("Red",moved.action_id.."|option:apply","labBtn1").writeback.ok)
    local final=ad.positions[guid]
    assert(final~=landing and objects[marker].present and LAB.howitzerOccupiedStatus(req.id).stage=="morale_pending")
    assert(onLoad(onSave()).ok and LAB.presentHowitzerOccupiedRout("Red",route).duplicate)
    assert(p:undoLast().ok and ad.positions[guid]==landing and LAB.howitzerOccupiedStatus(req.id).stage=="rout_pending")
    assert(labPanelClick("Red",moved.action_id.."|option:apply","labBtn1").writeback.ok)
    local checked=LAB.presentHowitzerOccupiedMorale("Red",mr);assert(checked.ok,checked.reason)
    local expectedModifier=-6
    for _,reason in ipairs(burn.result.allocation.morale.reasons or {}) do expectedModifier=expectedModifier+reason.value end
    assert(checked.result.results[1].total_modifier==expectedModifier and (checked.result.results[1].next_state==nil or checked.result.results[1].next_state=="pgd"),
        "actual modifier "..tostring(checked.result.results[1].total_modifier).." expected "..expectedModifier.." state "..tostring(checked.result.results[1].next_state))
    assert(labPanelClick("Red",checked.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.positions[guid]==final and ad.ruleUnits[guid].state=="pgd" and LAB.howitzerOccupiedStatus(req.id).stage=="complete")
    assert(objects[marker].present and onLoad(onSave()).ok)
    assert(p:undoLast().ok and LAB.howitzerOccupiedStatus(req.id).stage=="morale_pending")
    assert(labPanelClick("Red",checked.action_id.."|option:apply","labBtn1").writeback.ok)
    print("PASS actual initial disorder fire automatic PGD and full rout before casualty morale "..moraleDie)
end
run(66);run(11)
end
