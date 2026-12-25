-- Two ordinary deployed artillery counters sharing the same hex and
-- short ballistic route. Both shells must be available and spent together.
dofile("dist/moscowa/Global.lua")
local a,b,w,t="stack-gun-top","stack-gun-bottom","stack-wagon","stack-infantry"
-- ha（炮位）与 ht（靶格）取地图口径下的相邻对：偶数行 010.010 的行间邻格在东侧 010.011
-- （旧口径奇数行左偏时才是 011.011）。hwa（弹药车）是 010.010 的正西邻格，两个口径下相同。
local ha,hwa,ht="010.010","009.010","010.011"
local function gun(id,strength,base,printed)
    return {id=id,arm="artillery",side="FR",hex=ha,formation="line",facing="SE",state="good",artillery_state="deployed",
        mounted=false,nationality="FR",caliber="12",points=strength,strength=strength,base=base,echelon="battery",morale=33,
        max_range=12,printed_fire_short=printed,printed_fire_medium=8,printed_fire_long=4,printed_melee=4,ammo=1,
        first_fire_used=false,in_assault=false,assault_target=false}
end
local function install(ammo)
    local ad=LAB.installAdapter({ruleUnits={[a]=gun(a,1,2,8),[b]=gun(b,2,4,12),[w]={id=w,arm="caisson",side="FR",
        hex=hwa,nationality="FR",caliber="12",ammo=ammo},[t]={id=t,arm="infantry",side="RU",hex=ht,formation="line",
        facing="NW",state="good",points=5,strength=5,base=5,echelon="battalion",morale=33,in_assault=false,assault_target=false}},
        positions={[a]=ha,[b]=ha,[w]=hwa,[t]=ht},validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install(1)
local function spec(id)
    local route=LAB.coords.route(ha,hwa,ad.grid)
    local function shooter(guid)
        return {guid=guid,target_hex=ht,facing="front",direction="front",arc={"front"},stack={a,b},
            stack_order_reviewed=true,stack_evidence="fictional checked complete gun stack and common line",
            supply={source="caisson",guid=w,context_reviewed=true,evidence="fictional clear supply",route=route.route,forbidden_edges={},zoi_hexes={}}}
    end
    return {id=id,finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},shooters={shooter(a),shooter(b)},targets={{guid=t,facing="front"}}}
end
local missing=spec("missing")
missing.shooters={missing.shooters[1]}
assert(not LAB.beginTitleFirePhase(missing).ok)
local valid=spec("too-little")
local started=LAB.beginTitleFirePhase(valid)
assert(started.ok,started.reason)
local shot={id="stack-shot",guid=a,target_hex=ht,dice=11}
assert(not LAB.resolveFireAttack("Blue",shot).ok) -- one shell cannot cover two guns
assert(ad.ruleUnits[w].ammo==1)
ad,p=install(2)
valid=spec("gun-stack")
started=LAB.beginTitleFirePhase(valid)
assert(started.ok,started.reason)
assert(not LAB.resolveFireAttack("Red",shot).ok)
assert(not LAB.resolveFireAttack("Blue",{id="wrong-anchor",guid=b,target_hex=ht,dice=11}).ok)
local result=LAB.resolveFireAttack("Blue",shot)
assert(result.ok,result.reason)
assert(result.result.firepower==10 and #result.result.shooters==2 and #result.ammo_items==2)
assert(result.result.attack.column_shift==2)
assert(LAB.resolveFireAttack("Blue",shot).duplicate)
assert(ad.ruleUnits[w].ammo==2)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install(2)
assert(onLoad(saved).ok)
assert(LAB.resolveFireAttack("Blue",shot).duplicate)
local endPhase=LAB.presentFirePhase()
assert(endPhase.ok and endPhase.ammo_spent[w]==2,endPhase.reason)
assert(labPanelClick("Blue","fire-gun-stack|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[w].ammo==0 and ad.ruleUnits[a].first_fire_used and ad.ruleUnits[b].first_fire_used)
assert(p:undoLast().ok and ad.ruleUnits[w].ammo==2 and not ad.ruleUnits[a].first_fire_used and not ad.ruleUnits[b].first_fire_used)
print("PASS same-hex artillery short combined 18.5, both shells and same frozen single attack, save/undo")

-- 18.5.2: gun top and ordinary French line infantry below. The proofread
-- 4-point cap leaves 2 firing infantry points for a 2-point gun, not 4 or 6.
local function mixedInstall()
    local inf={id=b,arm="infantry",side="FR",hex=ha,formation="line",facing="SE",state="good",
        strength=6,points=6,base=6,echelon="battalion",morale=33,fire_group="法国",fire_class="线列步兵、工兵",
        printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
    local ad=LAB.installAdapter({ruleUnits={[a]=gun(a,2,2,14),[b]=inf,[w]={id=w,arm="caisson",side="FR",hex=hwa,nationality="FR",caliber="12",ammo=1},
        [t]={id=t,arm="infantry",side="RU",hex=ht,formation="line",facing="NW",state="good",points=5,strength=5,base=5,
        echelon="battalion",morale=33,in_assault=false,assault_target=false}},positions={[a]=ha,[b]=ha,[w]=hwa,[t]=ht},validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
ad,p=mixedInstall()
local mix=spec("mixed-gun-infantry");mix.shooters[2].supply=nil
mix.shooters[1].stack={b,a};mix.shooters[2].stack={b,a}
assert(not LAB.beginTitleFirePhase(mix).ok)
mix.shooters[1].stack={a,b};mix.shooters[2].stack={a,b}
local begunMix=LAB.beginTitleFirePhase(mix)
assert(begunMix.ok,begunMix.reason)
local mixShot=LAB.resolveFireAttack("Blue",{id="mixed-shot",guid=a,target_hex=ht,dice=11})
assert(mixShot.ok,mixShot.reason)
assert(mixShot.result.firepower==20 and #mixShot.result.shooters==2 and #mixShot.ammo_items==1 and mixShot.result.attack.column_shift==2)
local doneMix=LAB.presentFirePhase()
assert(doneMix.ok and doneMix.ammo_spent[w]==1)
assert(labPanelClick("Blue","fire-mixed-gun-infantry|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[w].ammo==0 and ad.ruleUnits[a].first_fire_used and ad.ruleUnits[b].first_fire_used)
assert(p:undoLast().ok and ad.ruleUnits[w].ammo==1)
print("PASS mixed 18.5.2 gun top line infantry two firing points, 20 combined firepower, one shell and undo")
