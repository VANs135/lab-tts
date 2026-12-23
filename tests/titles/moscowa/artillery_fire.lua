-- Proofread artillery range and wagon supply tables, ordinary short fire.
-- All counters, printed values, ammunition balance and route reviews are synthetic.
dofile("dist/moscowa/Global.lua")
local a,b,w,t1,t2="gun-a","gun-b","wagon-a","target-a","target-b"
local ha,hb,hw,h1,h2="010.010","010.012","009.010","011.011","012.012"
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
        [w]={id=w,arm="caisson",side="FR",hex=hw,nationality="FR",caliber="12",ammo=ammo},
        [t1]=target(t1,h1),[t2]=target(t2,h2)},positions={[a]=ha,[b]=hb,[w]=hw,[t1]=h1,[t2]=h2},validateObjects=false})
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
