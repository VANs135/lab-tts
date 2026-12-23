-- 18.9.8 交叉弹道：两条不同炮连的弹道在同一格交汇时，该格每阶段各自被打一次；
-- 18.9.6 每条弹道只消耗一点弹药；共同弹药源不足时第二次射击显式阻断，不重复扣弹。
dofile("dist/moscowa/Global.lua")
local grid=LAB.titleBindings.grid
local origin="010.010"
local h={}
local previous=origin
for i=1,8 do previous=LAB.coords.neighbor(previous,"SE",grid);h[i]=previous end
local g1,g2,r3,r4,r6="rx-g1","rx-g2","rx-r3","rx-r4","rx-r6"
local caisson="rx-caisson"
local caissonHex=LAB.coords.neighbor(h[1],"E",grid)
assert(caissonHex and caissonHex~=h[1])
local positions={[g1]=origin,[g2]=h[1],[r3]=h[3],[r4]=h[4],[r6]=h[6],[caisson]=caissonHex}
local function gun(id,hex,ammo)
    return {id=id,arm="artillery",side="FR",hex=hex,formation="line",facing="SE",
        strength=3,points=3,base=6,echelon="battery",morale=33,state="good",artillery_state="deployed",
        nationality="FR",caliber="8",mounted=false,max_range=8,ammo=ammo,printed_melee=4,
        printed_fire_short=16,printed_fire_medium=12,printed_fire_long=8,first_fire_used=false,
        in_assault=false,assault_target=false}
end
local function infantry(id,hex)
    return {id=id,arm="infantry",side="RU",hex=hex,formation="line",facing="NW",
        strength=5,points=5,base=5,echelon="battalion",morale=33,state="good",
        fire_group="俄国",fire_class="火枪兵",printed_fire=8,first_fire_used=false,
        in_assault=false,assault_target=false}
end
local function copy(t) local o={} for k,v in pairs(t) do o[k]=v end return o end
local function install(g1ammo,shared)
    local units={[g1]=gun(g1,origin,g1ammo),[g2]=gun(g2,h[1],shared and 0 or g1ammo),
        [r3]=infantry(r3,h[3]),[r4]=infantry(r4,h[4]),[r6]=infantry(r6,h[6])}
    if shared then
        units[caisson]={id=caisson,arm="caisson",side="FR",hex=caissonHex,formation="line",facing="SE",
            nationality="FR",caliber="8",ammo=1,state="good",in_assault=false,assault_target=false}
    end
    local ad=LAB.installAdapter({ruleUnits=units,positions=copy(positions),validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install(2,false)
local map={exists=function(hex)local c,r=LAB.coords.parseHex(hex);return c and LAB.coords.inGrid(c,r,ad.grid)end,
    terrain=function()return {terrain="Clear",sub=""}end,
    crossing=function()return {known=true,slope=0}end}
local function ray(id,target)
    return {guid=id,target_hex=target,facing="front",direction="front",arc={"front"},
        supply={source="inherent",context_reviewed=true,evidence="fictional inherent magazine"},
        ricochet={direction="SE",context_reviewed=true,los=true,evidence="fictional complete straight grid ray"}}
end
local spec={id="ricochet-crossing",finish_side="FR",map=map,shooters={ray(g1,h[3]),ray(g2,h[4])},
    targets={{guid=r3,facing="front"},{guid=r4,facing="front"},{guid=r6,facing="front"}}}
local began=LAB.beginTitleFirePhase(spec)
assert(began.ok,began.reason)
local function diceFor(guid)
    local out={}
    for _,entry in ipairs(p.fireBatch.declared[guid].ricochet.trajectory) do
        if entry.target_guid and not entry.shadow then out[entry.hex]=51 end
    end
    return out
end
local function attackedHexes(result)
    local set={}
    for _,target in ipairs(result.targets) do
        if target.firepower_used~=nil and not target.empty_hex then set[#set+1]=target.hex end
    end
    return set
end
local first=LAB.resolveRicochetAttack("Blue",{id="ray-g1",guid=g1,dice_by_hex=diceFor(g1)})
assert(first.ok,first.reason)
local second=LAB.resolveRicochetAttack("Blue",{id="ray-g2",guid=g2,dice_by_hex=diceFor(g2)})
assert(second.ok,second.reason)
local order=LAB.resolveRicochetAttack("Blue",{id="ray-g1b",guid=g1,dice_by_hex=diceFor(g1)})
assert(not order.ok,order.reason)
assert(first.result.ammo_deducted==1 and second.result.ammo_deducted==1,"18.9.6 one shell per trajectory")
-- 交叉：两条弹道都打到 h[4] 与 h[6]（18.9.8 唯一的重复挨打情形）。
local shared_ok=0
for _,hex in ipairs({h[4],h[6]}) do
    local hitByFirst,hitBySecond=false,false
    for _,attacked in ipairs(attackedHexes(first.result)) do if attacked==hex then hitByFirst=true end end
    for _,attacked in ipairs(attackedHexes(second.result)) do if attacked==hex then hitBySecond=true end end
    assert(hitByFirst and hitBySecond,"crossing hex "..hex.." must be attacked by both trajectories")
    shared_ok=shared_ok+1
end
assert(shared_ok==2)
assert(ad.ruleUnits[g1].ammo==2 and ad.ruleUnits[g2].ammo==2,"shells are only spent when applied")
local shown=LAB.presentFirePhase()
assert(shown.ok,shown.reason)
assert(shown.ammo_spent[g1]==1 and shown.ammo_spent[g2]==1)
assert(labPanelClick("Blue","fire-ricochet-crossing|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[g1].ammo==1 and ad.ruleUnits[g2].ammo==1)
for _,record in ipairs({first.result,second.result}) do
    for id,after in pairs(record.ledger or {}) do
        assert(ad.ruleUnits[id] and ad.ruleUnits[id].strength==after,"ledger must match the applied strength")
    end
end
assert(p:undoLast().ok and ad.ruleUnits[g1].ammo==2 and ad.ruleUnits[g2].ammo==2,"undo restores both magazines")

-- 18.9.8 实际致损：两条弹道在同一格各造成一次损失时，阶段必须按差值累计落实，
-- 不能把「同一单位第二次出现」当成台账错误（该格本阶段就该挨两次打）。
dofile("dist/moscowa/Global.lua")
ad,p=install(2,false)
map.exists=function(hex)local c,r=LAB.coords.parseHex(hex);return c and LAB.coords.inGrid(c,r,ad.grid)end
local combat=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
local function oneLoss(power)
    for tens=1,6 do for ones=1,6 do
        local die=tens*10+ones
        local r=LAB.fire.resolve({firepower=power,defense=9,dice=die,table=combat})
        if r.effects and r.effects.losses==1 then return die end
    end end
end
local function bandFor(ranges,distance)
    if type(ranges)~="table" then return nil end
    if type(ranges.short)=="number" and distance<=ranges.short then return "short" end
    if type(ranges.medium)=="number" and distance<=ranges.medium then return "medium" end
    if type(ranges.long)=="number" and distance<=ranges.long then return "long" end
    return nil
end
local lossSpec={id="ricochet-crossing-loss",finish_side="FR",map=map,
    shooters={ray(g1,h[3]),ray(g2,h[4])},
    targets={{guid=r3,facing="front"},{guid=r4,facing="front"},{guid=r6,facing="front"}}}
local lossBegun=LAB.beginTitleFirePhase(lossSpec)
assert(lossBegun.ok,lossBegun.reason)
local function lossDice(guid)
    local route=p.fireBatch.declared[guid].ricochet
    local out,seen={},{}
    for index,entry in ipairs(route.trajectory) do
        if entry.target_guid and not entry.shadow and not seen[entry.hex] then
            local band=bandFor(p.fireBatch.declared[guid].ranges,route.distance_start+index-1)
            local die=band and route.values[band] and oneLoss(route.values[band])
            assert(die,"no single-loss die for "..guid.." at "..entry.hex)
            out[entry.hex]=die
            seen[entry.hex]=true
        end
    end
    return out
end
local lossFirst=LAB.resolveRicochetAttack("Blue",{id="loss-g1",guid=g1,dice_by_hex=lossDice(g1)})
assert(lossFirst.ok,lossFirst.reason)
local lossSecond=LAB.resolveRicochetAttack("Blue",{id="loss-g2",guid=g2,dice_by_hex=lossDice(g2)})
assert(lossSecond.ok,lossSecond.reason)
assert(lossFirst.losses>=1 and lossSecond.losses>=1,"both trajectories really hurt the shared hex")
local expectedTotal=lossFirst.losses+lossSecond.losses
local lossShown=LAB.presentFirePhase()
assert(lossShown.ok,tostring(lossShown.reason).."|"..tostring(lossShown.detail and lossShown.detail.unit))
assert(lossShown.losses==expectedTotal,"crossing losses accumulate, not rejected or double counted")
assert(labPanelClick("Blue","fire-ricochet-crossing-loss|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[r4].strength==3 and ad.ruleUnits[r6].strength==3 and ad.ruleUnits[r3].strength==4,
    "shared hex is hit once per trajectory: "..tostring(ad.ruleUnits[r4].strength)
    .."/"..tostring(ad.ruleUnits[r6].strength).."/"..tostring(ad.ruleUnits[r3].strength))
assert(ad.ruleUnits[g1].ammo==1 and ad.ruleUnits[g2].ammo==1)
assert(p:undoLast().ok and ad.ruleUnits[r4].strength==5 and ad.ruleUnits[r6].strength==5
    and ad.ruleUnits[r3].strength==5 and ad.ruleUnits[g1].ammo==2 and ad.ruleUnits[g2].ammo==2,
    "undo restores every crossing casualty and both magazines")

-- 共同弹药源不足：两门炮共用 1 点弹药的弹药车，第一条弹道打掉后第二条必须显式阻断。
dofile("dist/moscowa/Global.lua")
ad,p=install(2,true)
map.exists=function(hex)local c,r=LAB.coords.parseHex(hex);return c and LAB.coords.inGrid(c,r,ad.grid)end
local function caissonRay(id,route,target)
    return {guid=id,target_hex=target,facing="front",direction="front",arc={"front"},
        supply={source="caisson",guid=caisson,route=route,forbidden_edges={},zoi_hexes={},
            context_reviewed=true,evidence="fictional reviewed caisson route with no enemy zone of influence"},
        ricochet={direction="SE",context_reviewed=true,los=true,evidence="fictional complete straight grid ray"}}
end
local sharedSpec={id="ricochet-shared",finish_side="FR",map=map,
    shooters={caissonRay(g1,{origin,h[1],caissonHex},h[3]),caissonRay(g2,{h[1],caissonHex},h[4])},
    targets={{guid=r3,facing="front"},{guid=r4,facing="front"},{guid=r6,facing="front"}}}
local sharedBegun=LAB.beginTitleFirePhase(sharedSpec)
assert(sharedBegun.ok,sharedBegun.reason)
assert(p.fireBatch.declared[g1].artillery.source_guid==caisson)
local firstShared=LAB.resolveRicochetAttack("Blue",{id="shared-1",guid=g1,dice_by_hex=diceFor(g1)})
assert(firstShared.ok,firstShared.reason)
local starved=LAB.resolveRicochetAttack("Blue",{id="shared-2",guid=g2,dice_by_hex=diceFor(g2)})
assert(not starved.ok and starved.reason=="ricochet_supply_or_range_unresolved",tostring(starved.reason))
assert(ad.ruleUnits[caisson].ammo==1,"a refused second trajectory spends nothing")
local sharedShown=LAB.presentFirePhase()
assert(sharedShown.ok,sharedShown.reason)
assert(sharedShown.ammo_spent[caisson]==1)
assert(labPanelClick("Blue","fire-ricochet-shared|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[caisson].ammo==0,"the shared magazine is charged exactly once")
print("PASS crossing ricochet paths 18.9.8 two attacks at the shared hex, 18.9.6 one shell per ray, "
    .."shared caisson magazine starvation, single charge and undo")