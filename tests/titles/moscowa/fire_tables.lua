-- Normalised production tables are checked against all existing derived
-- fire-combat cells, then exercised from the packaged title entry.
dofile("dist/moscowa/Global.lua")
local ft=LAB.title_fire_tables
local normalized=ft.combat(LAB.table("anxxx.fire_combat"))
assert(normalized.ok and #normalized.columns==16)
local derived=LAB.table("anxxx.fire_combat.lua_table")
local count=0
for roll,row in pairs(normalized.rows) do
    for col,cell in pairs(row)do
        local expected=derived.rows[tostring(roll)][col]
        assert(expected.kind==cell.kind and expected.effects.losses==cell.effects.losses,tostring(roll).."/"..col)
        count=count+1
    end
end
assert(count==576)
local defense=ft.defense(LAB.table("moscowa.fire_defense"))
assert(defense.rows["infantry|line"].cells["Clear|front"].defense==9)
assert(defense.rows["infantry|line"].cells["Clear|flank"].defense==6)
assert(defense.rows["infantry|line"].cells["Village|flank"].defense==9)
local a,b="synthetic-fr","synthetic-ru"
local h1,h2="010.010","011.011"
local function unit(side,hex,group,class)
    return {id=side,arm="infantry",side=side,hex=hex,formation="line",facing="E",state="good",
        points=5,strength=5,base=5,echelon="battalion",morale=20,remaining_mp=4,
        fire_group=group,fire_class=class,printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
end
local ua=unit("FR",h1,"法国","线列步兵、工兵")
local ub=unit("RU",h2,"俄国","火枪兵")
local v=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),ua)
assert(v.ok and v.row.multiplier==3 and v.firing_points==4)
local one=unit("FR",h1,"法国","线列步兵、工兵");one.formation="column";one.strength=1
local cv=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),one)
assert(cv.ok and cv.printed_fire==4)
one.fire_class="unknown"
assert(not ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),one).ok)
local ad=LAB.installAdapter({ruleUnits={[a]=ua,[b]=ub},positions={[a]=h1,[b]=h2},validateObjects=false})
local panel=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},
    runtime={applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
local spec={id="title-proofread",finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},
    shooters={{guid=a,target_hex=h2,facing="front",direction="front",arc={"front"}},
        {guid=b,target_hex=h1,facing="front",direction="front",arc={"front"}}},
    targets={{guid=a,facing="front"},{guid=b,facing="front"}}}
local started=LAB.beginTitleFirePhase(spec)
assert(started.ok,started.reason)
local first=LAB.resolveFireAttack("Blue",{id="a",guid=a,target_hex=h2,dice=51})
local second=LAB.resolveFireAttack("Red",{id="b",guid=b,target_hex=h1,dice=51})
assert(first.ok and second.ok)
assert(first.result.firepower==12 and second.result.firepower==12)
assert(first.result.defense==9 and first.result.effects.losses==1)
assert(ad.ruleUnits[a].strength==5 and ad.ruleUnits[b].strength==5)
local shown=LAB.presentFirePhase()
assert(shown.ok and shown.losses==2)
assert(labPanelClick("Blue","fire-title-proofread|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[a].strength==4 and ad.ruleUnits[b].strength==4)
print("PASS production 576 fire cells, density/defense/line cap, actual title fire through bundled panel")
