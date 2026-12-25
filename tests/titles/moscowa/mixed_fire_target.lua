-- Mixed ordinary target: 18.5/15.7.1 and 17.1.1.1.
-- Infantry odd casualty, deployed artillery even casualty; no enemy
-- counter-battery fire is allowed through the ordinary infantry slice.
dofile("dist/moscowa/Global.lua")
local a,g,b="mixed-attacker","mixed-gun","mixed-infantry"
-- 进攻方与目标格取地图口径下的相邻对（偶数行 010.010 的行间邻格在东侧 010.011；
-- 旧口径奇数行左偏时才是 011.011），这样“近距”档与预期数值才成立。
local ha,hb="010.010","010.011"
local function infantry(id,side,hex,strength)
    return {id=id,arm="infantry",side=side,hex=hex,formation="line",facing="SE",state="good",strength=strength,
        points=strength,base=strength,echelon="battalion",morale=33,nationality=side,corps="I",old_guard=false,
        fire_group="法国",fire_class="线列步兵、工兵",printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
end
local function install()
    local gun={id=g,arm="artillery",side="RU",hex=hb,formation="line",facing="SE",state="good",artillery_state="deployed",
        strength=2,points=2,base=2,echelon="battery",morale=33,nationality="RU",corps="I",old_guard=false,caliber="12",
        in_assault=false,assault_target=false}
    local attacker=infantry(a,"FR",ha,4);attacker.formation="column";attacker.printed_fire=18
    local ad=LAB.installAdapter({ruleUnits={[a]=attacker,[b]=infantry(b,"RU",hb,6),[g]=gun},
        positions={[a]=ha,[b]=hb,[g]=hb},validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local target={guid=g,facing="front",stack={g,b},stack_order_reviewed=true,stack_evidence="fictional actual gun-top mixed infantry stack"}
local spec={id="mixed-target",finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},
    shooters={{guid=a,target_hex=hb,facing="front",direction="front",arc={"front"}}},targets={target}}
local normalized=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
local dice
for t=1,6 do for o=1,6 do
    local die=t*10+o
    local r=LAB.fire.resolve({firepower=18,defense=6,dice=die,table=normalized})
    if r.effects and r.effects.losses==2 then dice=die end
end end
assert(dice)
local started=LAB.beginTitleFirePhase(spec);assert(started.ok,started.reason)
local shot=LAB.resolveFireAttack("Blue",{id="hit",guid=a,target_hex=hb,dice=dice})
assert(shot.ok and shot.result.defense==6 and shot.result.effects.losses==2,shot.reason)
local done=LAB.presentFirePhase()
assert(done.ok and done.losses==2,done.reason)
assert(labPanelClick("Blue","fire-mixed-target|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].strength==5 and ad.ruleUnits[g].strength==1)
local event=done.followups.morale[1]
assert(event.required and #event.check_units==2 and event.check_units[1]==g and event.check_units[2]==b)
local request={event_id=event.event_id,dice=66,context_reviewed=true,evidence="fictional reviewed mixed stack morale",modifiers={}}
local rolled=LAB.presentFireMorale("Red",request)
assert(rolled.ok and rolled.result.rolls==1 and #rolled.result.passed==2,rolled.reason)
assert(labPanelClick("Red","fire-morale-mixed-target-1|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].state=="good" and ad.ruleUnits[g].state=="good")
assert(p:undoLast().ok)
assert(labPanelClick("Red","fire-morale-mixed-target-1|option:apply","labBtn1").writeback.ok)
print("PASS mixed target proofread defense, odd infantry/even gun losses, stack morale and undo")
