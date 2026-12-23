-- Actual proofread ordinary stacked infantry target, fictional counters.
dofile("dist/moscowa/Global.lua")
local a,b,c="stack-shooter","stack-top","stack-bottom"
local h1,h2="010.010","011.011"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local p=LAB.coords.hexCenter(hex,grid);return {x=p.x,z=p.y,y=1}
end
local anchors={}
for _,h in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=h,world=world(h)} end
local objects={[a]={position=world(h1)},[b]={position=world(h2)},[c]={position=world(h2)}}
local failedPlace
local map={
    sides={"E","SE","SW","W","NW","NE"},
    neighbour=function(h,d)return LAB.coords.neighbor(h,d,grid)end,
    exists=function(h)local x,y=LAB.coords.parseHex(h);return x and LAB.coords.inGrid(x,y,grid)end,
    terrain=function()return {terrain="Clear",sub=""}end,
    crossing=function(from,to)
        for _,d in ipairs({"E","SE","SW","W","NW","NE"})do
            if LAB.coords.neighbor(from,d,grid)==to then return {known=true,side=d,slope=0,river=0,stream=0,bridge=0,ferry=0} end
        end
        return {known=false}
    end}
local function unit(id,side,hex,strength,morale)
    return {id=id,arm="infantry",side=side,hex=hex,formation="line",facing="E",state="good",
        points=strength,strength=strength,base=strength,echelon="battalion",morale=morale,
        remaining_mp=4,fire_group="法国",fire_class="线列步兵、工兵",printed_fire=8,
        first_fire_used=false,in_assault=false,assault_target=false,nationality=side,corps="I",old_guard=false}
end
local function install()
    local ad=LAB.installAdapter({ruleUnits={[a]=unit(a,"FR",h1,5,33),[b]=unit(b,"RU",h2,3,11),[c]=unit(c,"RU",h2,3,66)},
        positions={[a]=h1,[b]=h2,[c]=h2},grid=grid,anchors=anchors,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,
            place=function(guid,w)if guid==failedPlace then return false end;objects[guid].position=w;return true end}})
    local panel=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},
        runtime={applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,show=function()return {ok=true}end,
            hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,panel
end
local ad,panel=install()
local target={guid=b,facing="front",stack={b,c},stack_order_reviewed=false,stack_evidence="fictional reviewed top-to-bottom"}
local spec={id="stacked",finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},
    shooters={{guid=a,target_hex=h2,facing="front",direction="front",arc={"front"}}},targets={target}}
assert(not LAB.beginTitleFirePhase(spec).ok)
target.stack_order_reviewed=true
target.stack={b,b}
assert(not LAB.beginTitleFirePhase(spec).ok)
target.stack={b,c}
local begun=LAB.beginTitleFirePhase(spec)
assert(begun.ok,begun.reason)
local shot=LAB.resolveFireAttack("Blue",{id="shot",guid=a,target_hex=h2,dice=51})
assert(shot.ok,shot.reason)
assert(shot.result.effects.losses==1)
local shown=LAB.presentFirePhase()
assert(shown.ok and shown.losses==1,shown.reason)
assert(labPanelClick("Blue","fire-stacked|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].strength==2 and ad.ruleUnits[c].strength==3)
local event=shown.followups.morale[1]
assert(event.required and #event.check_units==2 and event.check_units[1]==b and event.check_units[2]==c)
local request={event_id=event.event_id,dice=55,context_reviewed=true,evidence="reviewed fictional stack, no additional modifiers",modifiers={}}
assert(not LAB.presentFireMorale("Blue",request).ok)
local rolled=LAB.presentFireMorale("Red",request)
assert(rolled.ok,rolled.reason)
assert(rolled.result.rolls==1 and rolled.result.results[1].outcome=="pass" and rolled.result.results[2].outcome=="fail")
assert(#rolled.result.displace==1 and rolled.result.displace[1]==c)
assert(LAB.presentFireMorale("Red",request).duplicate)
local save=onSave()
dofile("dist/moscowa/Global.lua")
ad,panel=install()
assert(onLoad(save).ok)
local click="fire-morale-stacked-1|option:apply"
assert(not labPanelClick("Blue",click,"labBtn1").ok)
assert(labPanelClick("Red",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[b].state=="good" and ad.ruleUnits[c].state=="disorder")
assert(panel.fireBatch.moraleSettled[event.event_id].result.displace[1]==c)
local nextSpec={id="next",finish_side="FR",shooters={{}},targets={{}},inject={}}
assert(LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
assert(panel:undoLast().ok)
assert(ad.ruleUnits[b].state=="good" and ad.ruleUnits[c].state=="good")
assert(labPanelClick("Red",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[c].state=="disorder")
local displacement={event_id=event.event_id,guid=c,context_reviewed=true,evidence="fictional no opportunity sources",
    zones={},charge_zone_clear=true,map=map}
assert(not LAB.presentFireDisplacement("Blue",displacement).ok)
local choose=LAB.presentFireDisplacement("Red",displacement)
assert(not choose.ok and choose.detail,choose.reason)
displacement.to=choose.detail.next_hex or choose.detail.options[1].next_hex
displacement.zones={{guid=a,hex=h2}}
local reaction=LAB.presentFireDisplacement("Red",displacement)
assert(not reaction.ok and reaction.reason=="displacement_opportunity_resolution_pending")
-- The moving side commits the proposed path, and only the opposite
-- side can decline the actual opportunity sources. Deleting zones is not
-- a substitute for the checked reaction receipt.
displacement.propose_opportunity=true
local proposal=LAB.presentFireDisplacement("Red",displacement)
assert(proposal.ok and proposal.result.status=="pending",proposal.reason)
assert(labPanelClick("Red",proposal.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.positions[c]==h2)
assert(not LAB.presentFireDisplacement("Red",displacement).ok)
displacement.zones={}
assert(LAB.presentFireDisplacement("Red",displacement).reason=="displacement_proposal_conflict")
displacement.zones={{guid=a,hex=h2}}
local decline={event_id=event.event_id,guid=c,decline=true,evidence="fictional Blue declines all checked reactions"}
assert(not LAB.presentFireDisplacementDecline("Red",decline).ok)
local answer=LAB.presentFireDisplacementDecline("Blue",decline)
assert(answer.ok,answer.reason)
assert(not labPanelClick("Red",answer.action_id.."|option:apply","labBtn1").ok)
assert(labPanelClick("Blue",answer.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.presentFireDisplacementDecline("Blue",decline).duplicate)
local planned=LAB.presentFireDisplacement("Red",displacement)
assert(planned.ok and planned.result.opportunity_declined,planned.reason)
assert(ad.positions[c]==h2 and ad.ruleUnits[c].strength==3)
assert(not labPanelClick("Blue",planned.action_id.."|option:apply","labBtn1").ok)
failedPlace=c
local failed=labPanelClick("Red",planned.action_id.."|option:apply","labBtn1")
assert(failed.retry and not failed.writeback.ok)
assert(ad.positions[c]==h2)
failedPlace=nil
assert(panel:retryWriteback().ok)
assert(ad.positions[c]==displacement.to and ad.ruleUnits[c].hex==displacement.to and ad.positions[b]==h2)
assert(ad.ruleUnits[c].strength==3 and ad.ruleUnits[c].state=="disorder" and ad.ruleUnits[c].facing=="E" and ad.ruleUnits[c].formation=="line")
assert(LAB.presentFireDisplacement("Red",displacement).duplicate)
assert(panel:undoLast().ok)
assert(ad.positions[c]==h2 and LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
assert(labPanelClick("Red",planned.action_id.."|option:apply","labBtn1").writeback.ok)
local save2=onSave()
dofile("dist/moscowa/Global.lua")
ad,panel=install()
assert(onLoad(save2).ok)
assert(ad.positions[c]==displacement.to)
assert(LAB.presentFireDisplacement("Red",displacement).duplicate)
assert(LAB.beginFirePhase(nextSpec).reason~="fire_followups_pending")
print("PASS ordinary infantry stack actual casualty order; one morale roll, mixed actual displacement, exact proposal/defender decline receipt, retry/save/undo")
