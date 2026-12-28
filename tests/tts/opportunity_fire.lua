-- The actual pending movement window, ordinary title fire tables and
-- half-strength opportunity shooting, with fictional counters.
dofile("dist/moscowa/Global.lua")
local mover,enemy="react-fr","react-ru"
local h1,h2,h0="010.010","011.011","009.010"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local center=LAB.coords.hexCenter(hex,grid)
    return {x=center.x,y=1,z=center.y}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects={[mover]={position=world(h1)},[enemy]={position=world(h0)}}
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
        zones={{unit={id=enemy},side="RU",hex=h1,arm="infantry"}},enemy_combat_hexes={},
        stacking={existing_units={},chart={terrains={clear={max_points=6}}}}}
end
local function install()
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[mover]=h1,[enemy]=h0},
        ruleUnits={[mover]=unit(mover,"FR",h1),[enemy]=unit(enemy,"RU",h0)},moveContext=context,validateObjects=false,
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
do
    local board=LAB.boardZones(ad,"FR",{
        neighbour=function()return h1 end,terrain=function()return {terrain="Clear"}end})
    assert(#board==1 and board[1].unit==enemy,"盘面影响区必须保留射手身份")
    assert(ad:declareMove("Blue",{id="panel-fire",guid=mover,side="FR"}).ok and not drop().ok)
    local rolls=0
    p.fireRollDice=function() rolls=rolls+1;return 66 end
    assert(p.reactionPrompt and p.reactionPrompt.side=="FR")
    assert(not labPanelClick("Red","离区士气","labBtn1").ok and rolls==0)
    local check=labPanelClick("Blue","离区士气","labBtn1")
    assert(check.ok and check.action_id and rolls==1,check.reason)
    assert(p.lastPanel.xml:find("骰点 66",1,true))
    assert(not labPanelClick("Blue","reaction|morale","labBtn1").ok and rolls==1)
    assert(labPanelClick("Blue",check.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(labPanelClick("Blue",check.action_id.."|ack:ack","labBtn1").ok)
    assert(p.reactionPrompt and p.reactionPrompt.side=="RU" and p.reactionPrompt.shooter==enemy)
    local snap=onSave()
    dofile("dist/moscowa/Global.lua")
    ad,p=install()
    assert(onLoad(snap).ok)
    assert(p.reactionPrompt and p.reactionPrompt.side=="RU")
    assert(not ad:onPickUp("Red",enemy,world(h0)).ok)
    assert(not ad:onDrop("Red",enemy,world(h2)).ok and ad.positions[enemy]==h0)
    assert(not ad:onDrop("Blue",mover,world(h1)).ok and ad:pendingRuleMove())
    assert(not ad:onDrop("Red",mover,world(h2)).ok and ad:pendingRuleMove())
    assert(not labPanelClick("Blue","放弃","labBtn2").ok)
    local decline=labPanelClick("Red","放弃","labBtn2")
    assert(decline.ok,decline.reason)
    assert(labPanelClick("Red",decline.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(labPanelClick("Red",decline.action_id.."|ack:ack","labBtn1").ok)
    assert(drop().ok and ad.ruleUnits[mover].remaining_mp==4)
    assert(p.ruleReceipts[check.action_id].used and p.ruleReceipts[decline.action_id].used)
    assert(not p:undoLast().ok and not LAB.presentOpportunityDecline("Red").ok)
    print("PASS real zone source, panel leave morale, defender-only decline after reload, single movement debit")
    ad,p=install()
end
local ft=LAB.title_fire_tables
local combat=ft.combat(LAB.table("anxxx.fire_combat"))
local defense=ft.defense(LAB.table("moscowa.fire_defense")).rows["infantry|column"].cells["Clear|front"].defense
local fireValue=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),ad.ruleUnits[enemy])
-- 12.6.5 / 12.6.5.1：多格横队以各格那部分兵力射击。TTS 单位状态里 cells 是格号数组，
-- 之前只认数字，导致两格 5 点横队被当单格算成 4 点（整单位封顶 4），合射时点数丢失。
do
    local u=ad.ruleUnits[enemy]
    assert(fireValue.ok and fireValue.cells==1 and fireValue.firing_points==4,"单格仍按 12.6.5 封顶 4 点")
    local function withCells(n)
        local copy={}
        for k,v in pairs(u) do copy[k]=v end
        copy.cells={}
        for i=1,n do copy.cells[i]=string.format("01%d.010",i) end
        return copy
    end
    local two=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),withCells(2))
    assert(two.ok and two.cells==2 and two.per_cell==u.strength/2,"两格分摊："..tostring(two.reason))
    assert(two.firing_points==math.min(4,u.strength/2)*2,"两格合射点数相加（5 点 → 5）")
    local split=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),withCells(2),{shoot_cells=1})
    assert(split.ok and split.shoot_cells==1 and split.firing_points==math.min(4,u.strength/2),"单格分射只算那一格")
    assert(not ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),withCells(2),{shoot_cells=3}).ok,
        "shoot_cells 超过实际格数要拒")
end
local power=fireValue.row.multiplier*fireValue.firing_points/2
local diceLoss,diceZero
for i=1,6 do for j=1,6 do
    local die=i*10+j
    local r=LAB.fire.resolve({firepower=power,defense=defense,dice=die,table=combat})
    if r.effects and r.effects.losses==1 then diceLoss=die end
    if r.effects and r.effects.losses==0 then diceZero=die end
end end
assert(diceLoss and diceZero)
local function start(id)
    assert(ad:declareMove("Blue",{id=id,guid=mover,side="FR"}).ok)
    assert(not drop().ok)
    local morale=LAB.presentLeaveZoneMorale("Blue",request(66))
    assert(morale.ok,morale.reason)
    assert(labPanelClick("Blue",morale.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(not drop().ok)
    return morale
end
local function fireRequest(die)
    return {dice=die,context_reviewed=true,evidence="fictional ordinary adjacent infantry, default optional rules, no additional shifts",
        additional_dice_shift=0,decline_others=false,shooters={{guid=enemy,target_facing="front"}},
        map={terrain=function()return {terrain="Clear",sub=""}end}}
end
local m1=start("op-fire-no-loss")
assert(not LAB.presentOpportunityFire("Blue",fireRequest(diceZero)).ok)
local noLoss=LAB.presentOpportunityFire("Red",fireRequest(diceZero))
assert(noLoss.ok,noLoss.reason)
assert(p.lastPanel.xml:find("有效火力",1,true) and p.lastPanel.xml:find("损失 0",1,true))
assert(noLoss.result.power.halved and noLoss.result.power.effective_value==power and not noLoss.result.power.ammo_spent)
assert(noLoss.result.remaining==5 and not noLoss.result.morale_required)
assert(labPanelClick("Red",noLoss.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.presentOpportunityFire("Red",fireRequest(diceZero)).duplicate)
assert(not LAB.presentOpportunityFire("Red",fireRequest(diceLoss)).ok)
assert(drop().ok and ad.ruleUnits[mover].remaining_mp==4)
assert(p.ruleReceipts[m1.action_id].used and p.ruleReceipts[noLoss.action_id].used)
-- A one-point loss is applied immediately before movement. Morale is a
-- separate immutable event; failure halves remaining MP (12.11.2).
ad,p=install()
local m2=start("op-fire-loss")
local loss=LAB.presentOpportunityFire("Red",fireRequest(diceLoss))
assert(loss.ok,loss.reason)
assert(loss.result.remaining==4 and loss.result.morale_required)
assert(ad.ruleUnits[mover].strength==5)
assert(labPanelClick("Red",loss.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[mover].strength==4 and ad.ruleUnits[enemy].first_fire_used)
assert(not drop().ok and ad.positions[mover]==h1 and ad.ruleUnits[mover].remaining_mp==6)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
assert(not LAB.presentOpportunityMorale("Red",request(11)).ok)
local check=LAB.presentOpportunityMorale("Blue",request(11))
assert(check.ok,check.reason)
assert(check.result.results[1].outcome=="fail")
assert(labPanelClick("Blue",check.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[mover].state=="disorder" and ad.ruleUnits[mover].remaining_mp==3)
local moved=drop()
assert(moved.ok,moved.reason)
assert(ad.positions[mover]==h2 and ad.ruleUnits[mover].remaining_mp==1)
assert(p.ruleReceipts[m2.action_id].used and p.ruleReceipts[loss.action_id].used and p.ruleReceipts[check.action_id].used)
assert(not p:undoLast().ok)
print("PASS actual ordinary opportunity fire, half strength, immediate casualty morale, saved receipt, MP halving and movement")

-- 实机首步只有印刷配额，不能要求在首次扣费前已写入 remaining_mp。
ad,p=install()
ad.ruleUnits[mover].mp,ad.ruleUnits[mover].remaining_mp=7,nil
start("op-fire-first")
local hit=LAB.presentOpportunityFire("Red",fireRequest(diceLoss))
assert(hit.ok,hit.reason)
assert(labPanelClick("Red",hit.action_id.."|option:apply","labBtn1").writeback.ok)
assert(labPanelClick("Red",hit.action_id.."|ack:ack","labBtn1").ok)
p.fireRollDice=function() return 11 end
assert(not labPanelClick("Red","伤亡士气","labBtn1").ok)
local casualty=labPanelClick("Blue","伤亡士气","labBtn1")
assert(casualty.ok,casualty.reason)
assert(labPanelClick("Blue",casualty.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[mover].remaining_mp==4 and ad.ruleUnits[mover].state=="disorder")
assert(drop().ok and ad.ruleUnits[mover].remaining_mp==2)
print("PASS first-step casualty morale panel, 7 MP rounded to 4 before 2 MP debit")
