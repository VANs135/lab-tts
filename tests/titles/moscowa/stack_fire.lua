-- Actual proofread ordinary stacked infantry target, fictional counters.
dofile("dist/moscowa/Global.lua")
local a,b,c="stack-shooter","stack-top","stack-bottom"
local h1,h2="010.010","011.011"
local function unit(id,side,hex,strength,morale)
    return {id=id,arm="infantry",side=side,hex=hex,formation="line",facing="E",state="good",
        points=strength,strength=strength,base=strength,echelon="battalion",morale=morale,
        remaining_mp=4,fire_group="法国",fire_class="线列步兵、工兵",printed_fire=8,
        first_fire_used=false,in_assault=false,assault_target=false,nationality=side,corps="I",old_guard=false}
end
local function install()
    local ad=LAB.installAdapter({ruleUnits={[a]=unit(a,"FR",h1,5,33),[b]=unit(b,"RU",h2,3,11),[c]=unit(c,"RU",h2,3,66)},
        positions={[a]=h1,[b]=h2,[c]=h2},validateObjects=false})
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
print("PASS ordinary infantry stack actual casualty order; one morale roll, mixed displacement pending, save/undo")
