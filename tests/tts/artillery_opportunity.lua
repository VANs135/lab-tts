-- Actual ordinary artillery opportunity fire with a verified fictional wagon.
-- Check +2 columns and no consumption despite a verified ammo requirement.
dofile("dist/moscowa/Global.lua")
do
    local rows=LAB.csv("units/units.csv")
    assert(rows.headers[1]=="unitId")
    assert(rows.count==988 and rows.rows[1].description:find("\n",1,true),"保留多行说明及完整编制")
    local defs,ids,positions={},{},{}
    for _,row in ipairs(rows.rows) do
        if row.kind=="炮兵" then
            defs[#defs+1]={id=row.unitId,side=row.side,kind=row.kind}
            ids[row.unitId]=row.unitId.."/battery"
            positions[row.unitId]="010.010"
        end
    end
    assert(#defs==133)
    local units=LAB.buildRuleUnits(defs,ids,positions)
    for _,row in ipairs(rows.rows) do
        if row.kind=="炮兵" then
            local gun=units[row.unitId]
            assert(gun.printed_fire_short==tonumber(row.fireClose) and gun.printed_fire_medium==tonumber(row.fireMedium))
            assert(gun.printed_fire_long==tonumber(row.fireLong) and gun.max_range==tonumber(row.maxRange))
            assert(gun.ammo==12 and gun.caliber==tostring(tonumber(row.maxRange)) and not gun.artillery_state,
                "口径由最大射程派生、开局弹药 12 发；展开状态仍是盘面动态")
        end
    end
    local key=defs[1].id
    local saved={[key]={ammo=1,printed_fire_short=999}}
    local static=LAB.assembly._ruleStatic
    static.apply(saved,static.snapshot(units))
    assert(saved[key].ammo==1 and saved[key].printed_fire_short==999 and saved[key].max_range==units[key].max_range)
    defs[1].side="unknown"
    assert(not LAB.buildRuleUnits(defs,ids,positions)[key].max_range)
    local row={unitId="x",kind="炮兵",side="RU",fireClose="1",fireMedium="2",fireLong="3",maxRange="7"}
    local data={row,row}
    local api={csv=function()return {rows=data}end}
    assert(not LAB.title_fire_tables.printedGuns(api).x)
    data[2]=nil
    row.fireMedium=""
    assert(not LAB.title_fire_tables.printedGuns(api).x)
    print("PASS artillery printed bands, range, identity, duplicates, partial data and save precedence")
end
local mover,enemy,wagon="react-fr","react-ru","react-wagon"
local h1,h2,h0,hw="010.010","011.011","009.010","009.011"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local center=LAB.coords.hexCenter(hex,grid)
    return {x=center.x,y=1,z=center.y}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects={[mover]={position=world(h1)},[enemy]={position=world(h0)},[wagon]={position=world(hw)}}
local function unit(id,side,hex)
    return {id=id,arm="infantry",side=side,hex=hex,formation=side=="FR" and "column" or "line",facing="SE",
        points=5,strength=5,base=5,echelon="battalion",morale=33,state="good",remaining_mp=6,
        fire_group=side=="FR" and "法国" or "俄国",fire_class=side=="FR" and "线列步兵、工兵" or "火枪兵",
        printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
end
local map={terrain=function()return "clear" end,
    crossing=function()return {known=true,side="SE",slope=0,river=0,stream=0,bridge=0,ferry=0}end}
local function context()
    return {map=map,chart={costs={infantry={clear=2}}},
        zones={{unit={id=enemy},side="RU",hex=h1,arm="artillery"}},enemy_combat_hexes={},
        stacking={existing_units={},chart={terrains={clear={max_points=6}}}}}
end
local function install()
    local gun=unit(enemy,"RU",h0)
    gun.arm="artillery";gun.artillery_state="deployed";gun.nationality="RU";gun.caliber="12";gun.mounted=false
    gun.base=6;gun.points=3;gun.strength=3;gun.printed_fire_short=12;gun.printed_melee=4;gun.max_range=12;gun.ammo=0
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[mover]=h1,[enemy]=h0,[wagon]=hw},
        ruleUnits={[mover]=unit(mover,"FR",h1),[enemy]=gun,
            [wagon]={id=wagon,arm="caisson",side="RU",hex=hw,nationality="RU",caliber="12",ammo=1}},moveContext=context,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local function drop()
    objects[mover].position=world(h2)
    return ad:onDrop("Blue",mover,world(h2))
end
local function request(dice)
    return {context_reviewed=true,evidence="fictional isolated daytime unit without additional modifiers",modifiers={},dice=dice}
end
assert(ad:declareMove("Blue",{id="artillery-opportunity",guid=mover,side="FR"}).ok)
assert(not drop().ok)
local check=LAB.presentLeaveZoneMorale("Blue",request(66))
assert(check.ok,check.reason)
assert(labPanelClick("Blue",check.action_id.."|option:apply","labBtn1").writeback.ok)
assert(not drop().ok)
local route=LAB.coords.route(h0,hw,ad.grid)
assert(route.ok and route.steps<=3)
local spec={dice=11,context_reviewed=true,evidence="fictional ordinary adjacent artillery, no additional shifts",
    additional_dice_shift=0,decline_others=false,
    shooters={{guid=enemy,target_facing="front",supply={source="inherent",context_reviewed=true,evidence="fictional empty inherent supply"}}},
    map={terrain=function()return {terrain="Clear",sub=""}end}}
assert(not LAB.presentOpportunityFire("Red",spec).ok)
spec.shooters[1].supply={source="caisson",guid=wagon,context_reviewed=true,evidence="fictional unobstructed supply",
    route=route.route,forbidden_edges={},zoi_hexes={}}
local result=LAB.presentOpportunityFire("Red",spec)
assert(result.ok,result.reason)
assert(result.result.power.firepower==6 and result.result.power.effective_value==3)
assert(result.result.power.column_shift==2 and not result.result.power.ammo_spent)
assert(result.result.supply_proofs[enemy].source_guid==wagon)
assert(result.result.remaining==5)
assert(labPanelClick("Red",result.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[wagon].ammo==1 and ad.ruleUnits[enemy].ammo==0)
assert(drop().ok and ad.ruleUnits[mover].remaining_mp==4)
assert(ad.ruleUnits[wagon].ammo==1 and p.ruleReceipts[result.action_id].used)
print("PASS real artillery opportunity: confirmed supply route, no ammunition consumption, half strength and adjacent +2")
