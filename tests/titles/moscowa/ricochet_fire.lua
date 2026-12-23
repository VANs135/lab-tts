-- Real title ricochet stopping/shadow semantics, medium and long values,
-- friendly collateral and one ordinary return shot in the same frozen phase.
dofile("dist/moscowa/Global.lua")
local gun,ea,friend,shadow,eb,behind,s,z="ric-gun","ric-a","ric-friend","ric-shadow","ric-b","ric-behind","ordinary-ru","ordinary-fr"
local origin="010.010"
local h={}
local previous=origin
for i=1,8 do previous=LAB.coords.neighbor(previous,"SE",LAB.titleBindings.grid);h[i]=previous end
local hs="009.010"
local hz=LAB.coords.neighbor(hs,"W",LAB.titleBindings.grid)
local positions={[gun]=origin,[ea]=h[3],[friend]=h[4],[shadow]=h[5],[eb]=h[6],[behind]=h[8],[s]=hs,[z]=hz}
local function infantry(id,side)
    return {id=id,arm="infantry",side=side,hex=positions[id],formation="line",facing="front",
        strength=5,points=5,base=5,echelon="battalion",morale=33,state="good",
        fire_group=side=="FR" and "法国" or "俄国",fire_class=side=="FR" and "线列步兵、工兵" or "火枪兵",
        printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
end
local function install()
    local units={[gun]={id=gun,arm="artillery",side="FR",hex=origin,formation="line",facing="SE",
        strength=3,points=3,base=6,echelon="battery",morale=33,state="good",artillery_state="deployed",
        nationality="FR",caliber="8",mounted=false,max_range=8,ammo=2,printed_melee=4,
        printed_fire_short=16,printed_fire_medium=12,printed_fire_long=8,first_fire_used=false,in_assault=false,assault_target=false}}
    for id,side in pairs({[ea]="RU",[friend]="FR",[shadow]="RU",[eb]="RU",[behind]="RU",[s]="RU",[z]="FR"})do units[id]=infantry(id,side) end
    local ad=LAB.installAdapter({ruleUnits=units,positions=positions,validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local map={exists=function(hex)local c,r=LAB.coords.parseHex(hex);return c and LAB.coords.inGrid(c,r,ad.grid)end,
    terrain=function(hex)return {terrain=hex==h[7] and "Brush" or "Clear",sub=""}end,
    crossing=function(from,to)
        if to==h[5] then return {known=true,slope=1,gentle=true,downhill=true,uphill=false}end
        return {known=true,slope=0}
    end}
local spec={id="ricochet-phase",finish_side="FR",map=map,
    shooters={{guid=gun,target_hex=h[3],facing="front",direction="front",arc={"front"},
        supply={source="inherent",context_reviewed=true,evidence="fictional inherent ammo"},
        ricochet={direction="SE",context_reviewed=true,los=true,evidence="fictional complete straight grid ray"}},
        {guid=s,target_hex=hz,facing="front",direction="front",arc={"front"}}},
    targets={{guid=ea,facing="front"},{guid=friend,facing="front"},{guid=eb,facing="front"},{guid=z,facing="front"}}}
local begun=LAB.beginTitleFirePhase(spec)
assert(begun.ok,begun.reason)
local route=p.fireBatch.declared[gun].ricochet
assert(#route.trajectory==5 and route.trajectory[3].shadow and route.trajectory[5].stops_ricochet)
assert(route.values.medium==6 and route.values.long==4)
local combat=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
local function oneLoss(power)
    for tens=1,6 do for ones=1,6 do
        local die=tens*10+ones
        local r=LAB.fire.resolve({firepower=power,defense=9,dice=die,table=combat})
        if r.effects and r.effects.losses==1 then return die end
    end end
end
local medium,long=oneLoss(6),oneLoss(4)
assert(medium and long)
local shot={id="ray",guid=gun,dice_by_hex={[h[3]]=medium,[h[4]]=medium,[h[6]]=long}}
assert(not LAB.resolveRicochetAttack("Red",shot).ok)
shot.dice_by_hex[h[5]]=11
assert(not LAB.resolveRicochetAttack("Blue",shot).ok)
shot.dice_by_hex[h[5]]=nil
-- 18.5.1：跳弹火力不享受炮兵将领的加成；申报了必须拒绝，不能静默忽略。
local bonusShot={id="ray-bonus",guid=gun,dice_by_hex=shot.dice_by_hex,dice_shift=4}
local bonusRejected=LAB.resolveRicochetAttack("Blue",bonusShot)
assert(not bonusRejected.ok and bonusRejected.reason=="ricochet_ignores_leader_bonus",
    tostring(bonusRejected.reason))
local ordinary=LAB.resolveFireAttack("Red",{id="ordinary",guid=s,target_hex=hz,dice=51,distance=1})
assert(ordinary.ok,ordinary.reason)
local ray=LAB.resolveRicochetAttack("Blue",shot)
assert(ray.ok,ray.reason)
assert(ray.losses==3 and ray.result.ammo_deducted==1 and ray.ammo.source_guid==gun)
assert(ray.result.targets[3].shadow_hex and ray.result.targets[4].band=="long")
assert(LAB.resolveRicochetAttack("Blue",shot).duplicate)
assert(ad.ruleUnits[gun].ammo==2 and ad.ruleUnits[ea].strength==5 and ad.ruleUnits[friend].strength==5)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
assert(LAB.resolveRicochetAttack("Blue",shot).duplicate)
local shown=LAB.presentFirePhase()
assert(shown.ok,shown.reason)
assert(shown.losses==4 and shown.ammo_spent[gun]==1 and #shown.followups.morale==4)
assert(labPanelClick("Blue","fire-ricochet-phase|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[gun].ammo==1 and ad.ruleUnits[ea].strength==4 and ad.ruleUnits[friend].strength==4 and ad.ruleUnits[eb].strength==4)
assert(ad.ruleUnits[shadow].strength==5 and ad.ruleUnits[behind].strength==5 and ad.ruleUnits[z].strength==4)
assert(p:undoLast().ok and ad.ruleUnits[gun].ammo==2 and ad.ruleUnits[ea].strength==5)
assert(labPanelClick("Blue","fire-ricochet-phase|option:apply","labBtn1").writeback.ok and ad.ruleUnits[gun].ammo==1)
print("PASS title ricochet medium/long, friendly hit, shadow/stop, one shell, real simultaneous panel and undo")
