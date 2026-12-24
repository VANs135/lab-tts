-- Generated package end-to-end simultaneous fire with fictional counters and
-- lookup tables; no real saved game. Both sides fire before either loses strength.
dofile("dist/moscowa/Global.lua")
local a,b="tst-fire-fr","tst-fire-ru"
local h1,h2="010.010","011.011"
local function units()
    return {
        [a]={id="u-a",arm="infantry",side="FR",hex=h1,formation="line",facing="SE",state="good",points=5,base=5,echelon="battalion",morale=20,remaining_mp=4,first_fire_used=false},
        [b]={id="u-b",arm="infantry",side="RU",hex=h2,formation="line",facing="NW",state="good",points=5,base=5,echelon="battalion",morale=20,remaining_mp=4,first_fire_used=false}
    }
end
local calls,failedGuid=0,nil
local runtime={
    applyUnit=function(guid)
        calls=calls+1
        if failedGuid==guid then return false,"synthetic writeback failure" end
        return {ok=true}
    end,
    setXml=function()return {ok=true}end,show=function()return {ok=true}end,
    hide=function()return {ok=true}end,broadcast=function()end
}
local function install()
    local ad=LAB.installAdapter({ruleUnits=units(),positions={[a]=h1,[b]=h2},validateObjects=false,
        runtime={getObject=function() return {} end,broadcast=function()end}})
    local p=LAB.installPanel({runtime=runtime,strictPlayers=true,playerSides={Blue="FR",Red="RU"}})
    assert(p.units==ad.ruleUnits)
    return ad,p
end
local ad,panel=install()
local spec={id="batch-one",finish_side="FR",shooters={
    {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}},
    {guid=b,target_hex=h1,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
},targets={{guid=a,terrain="open",facing="front"},{guid=b,terrain="open",facing="front"}},inject={
    fire_value={rows={line={mode="multiplier",multiplier=2}}},
    fire_defense={rows={["infantry|line"]={cells={["open|front"]={defense=7}}}}},
    density={cells={{lower=10,upper=12,modifier=3}}},
    fire_table={id="fictional",version="1",columns={{id="1:3",numerator=1,denominator=3},
        {id="1:1",numerator=1,denominator=1},{id="10:1",numerator=10,denominator=1}},
        rows={[46]={["1:1"]={kind="result",code="SYN-1",effects={losses=1,state="disorder"}}}}}
}}
local begun=LAB.beginFirePhase(spec)
assert(begun.ok,begun.reason)
local fr={id="shot-fr",guid=a,target_hex=h2,dice=46,distance=1}
local ru={id="shot-ru",guid=b,target_hex=h1,dice=46,distance=1}
assert(not LAB.resolveFireAttack("Red",fr).ok)
local wrong={id="wrong-range",guid=a,target_hex=h2,dice=46,distance=3}
assert(not LAB.resolveFireAttack("Blue",wrong).ok)
local first=LAB.resolveFireAttack("Blue",fr)
assert(first.ok,first.reason)
assert(first.result.firepower==10 and first.result.effects.losses==1)
assert(LAB.resolveFireAttack("Blue",fr).duplicate)
assert(panel:unitState(b).strength==5 and calls==0)
-- Save before the return fire. Numeric dice-row keys must survive JSON.
local saved=onSave()
assert(type(saved)=="string")
dofile("dist/moscowa/Global.lua")
ad,panel=install()
local loaded=onLoad(saved)
assert(loaded and loaded.ok,loaded and loaded.reason)
assert(panel.fireBatch.stage=="open" and #panel.fireBatch.shots==1)
local second=LAB.resolveFireAttack("Red",ru)
assert(second.ok,second.reason)
assert(second.result.firepower==10 and second.result.effects.losses==1)
assert(panel:unitState(a).strength==5 and panel:unitState(b).strength==5)
local shown=LAB.presentFirePhase()
assert(shown.ok,shown.reason)
assert(shown.losses==2 and #shown.followups.morale==2 and #shown.followups.shifts==2)
assert(not LAB.presentFirePhase().ok and calls==0)
-- Save after the results were computed but before the panel confirms them.
saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,panel=install()
assert(onLoad(saved).ok)
assert(panel.fireBatch.stage=="presented")
local click="fire-batch-one|option:apply"
assert(not labPanelClick("Red",click,"labBtn1").ok)
failedGuid=b
local partial=labPanelClick("Blue",click,"labBtn1")
assert(partial.ok and partial.retry and not partial.writeback.ok)
assert(panel.fireBatch.stage=="presented")
failedGuid=nil
assert(panel:retryWriteback().ok)
assert(panel.fireBatch.stage=="applied")
assert(ad.ruleUnits[a].points==4 and ad.ruleUnits[b].points==4)
assert(ad.ruleUnits[a].first_fire_used and ad.ruleUnits[b].first_fire_used)
assert(ad.ruleUnits[a].state=="good") -- morale and shifts remain explicit followups
local beforeDup=calls
assert(labPanelClick("Blue",click,"labBtn1").duplicate and calls==beforeDup)
assert(panel:undoLast().ok)
assert(panel.fireBatch.stage=="presented" and ad.ruleUnits[a].points==5 and ad.ruleUnits[b].points==5)
assert(labPanelClick("Blue",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[a].points==4 and ad.ruleUnits[b].points==4)
assert(not LAB.beginFirePhase(spec).ok) -- phase ID cannot be reused
print("PASS generated simultaneous fire: frozen return fire, numeric table recipes, two-save continuation, side authorization, retry, undo and followups")

-- 12.8.4：道路纵队不能射击。这条只管射手：同一支部队作为受击方是合法的，
-- 否则道路纵队挨打之后连战后士气复核都过不去。
do
    ad,panel=install()
    panel.units[a].formation="march_column"
    local roadColumn=LAB.beginFirePhase({id="batch-road-column",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(not roadColumn.ok,"road column unit must not join a fire batch")
    assert(roadColumn.reason=="road_column_cannot_fire_12_8_4",tostring(roadColumn.reason))
    -- 反过来：道路纵队作为目标必须进得了批次（12.8.4 后半句，防御按纵队算）。
    ad,panel=install()
    panel.units[b].formation="march_column"
    local asTarget=LAB.beginFirePhase({id="batch-road-column-target",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(asTarget.ok,tostring(asTarget.reason))
    print("PASS 12.8.4 road column cannot fire but can be fired at")
end
