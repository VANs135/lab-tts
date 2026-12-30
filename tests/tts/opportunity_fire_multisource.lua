-- T07: 同一格多来源机会射击（一窗一凭据）、有损结算与多源中断恢复。
-- 全部算子、事件与骰点都是虚构的回归证据；不引用任何真实想定数据。
dofile("dist/moscowa/Global.lua")
local mover="tst-ms-fr"
local eA,eB="tst-ms-ru-a","tst-ms-ru-b"
local h1,h2,h0a,h0b="010.010","011.011","009.010","010.009"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local center=LAB.coords.hexCenter(hex,grid)
    return {x=center.x,y=1,z=center.y}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects
local function unit(id,side,hex)
    return {id=id,arm="infantry",side=side,hex=hex,formation=side=="FR" and "column" or "line",facing="SE",
        points=5,strength=5,base=5,echelon="battalion",morale=33,state="good",remaining_mp=6,
        fire_group=side=="FR" and "法国" or "俄国",fire_class=side=="FR" and "线列步兵、工兵" or "火枪兵",
        printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
end
local map={terrain=function()return "clear" end,
    crossing=function()return {known=true,side="SE",slope=0,river=0,stream=0,bridge=0,ferry=0}end}
-- 两个来源各自的影响区都罩住起点格：同一步因此同时有"格内花费"与"离开影响区"两条事件。
local function context()
    return {map=map,chart={costs={infantry={clear=2}}},
        zones={{unit={id=eA},side="RU",hex=h1,arm="infantry"},{unit={id=eB},side="RU",hex=h1,arm="infantry"}},
        enemy_combat_hexes={},stacking={existing_units={},chart={terrains={clear={max_points=6}}}}}
end
local function install()
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,
        positions={[mover]=h1,[eA]=h0a,[eB]=h0b},
        ruleUnits={[mover]=unit(mover,"FR",h1),[eA]=unit(eA,"RU",h0a),[eB]=unit(eB,"RU",h0b)},
        moveContext=context,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,
            place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
objects={[mover]={position=world(h1)},[eA]={position=world(h0a)},[eB]={position=world(h0b)}}
local ad,p=install()
-- 读档后必须重新调用 install() 并重新绑定 ad/p；否则落子会走已经作废的适配器与面板。
local function dropAt(hex)
    objects[mover].position=world(hex)
    return ad:onDrop("Blue",mover,world(hex))
end
local function request(dice)
    return {context_reviewed=true,evidence="tst fictional multi-source interruption sequence",modifiers={},dice=dice}
end
local function fireRequest(die,shooters,declineOthers)
    return {dice=die,context_reviewed=true,evidence="tst fictional ordinary adjacent infantry multi-source",
        additional_dice_shift=0,decline_others=declineOthers,shooters=shooters,
        map={terrain=function()return {terrain="Clear",sub=""}end}}
end
local function promptOptions()
    local ids={}
    for _,o in ipairs((p.reactionPrompt and p.reactionPrompt.options) or {}) do ids[#ids+1]=o.id end
    return table.concat(ids,"|")
end
local ft=LAB.title_fire_tables
local combat=ft.combat(LAB.table("anxxx.fire_combat"))
local defense=ft.defense(LAB.table("moscowa.fire_defense")).rows["infantry|column"].cells["Clear|front"].defense
local fireValue=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),ad.ruleUnits[eA])
local onePower=fireValue.row.multiplier*fireValue.firing_points/2
local diceLoss,diceZero
for i=1,6 do for j=1,6 do
    local die=i*10+j
    local r=LAB.fire.resolve({firepower=onePower,defense=defense,dice=die,table=combat})
    if r.effects and r.effects.losses==1 then diceLoss=die end
    if r.effects and r.effects.losses==0 then diceZero=die end
end end
assert(diceLoss and diceZero)

-- 多来源合成一个窗口：两条事件在同一格，四个来源条目，窗口没有单一射手身份。
assert(ad:declareMove("Blue",{id="t07-multisource",guid=mover,side="FR"}).ok)
assert(not dropAt(h2).ok)
local morale=LAB.presentLeaveZoneMorale("Blue",request(66))
assert(morale.ok,morale.reason)
assert(labPanelClick("Blue",morale.action_id.."|option:apply","labBtn1").writeback.ok)
assert(labPanelClick("Blue",morale.action_id.."|ack:ack","labBtn1").ok)
local step,plan=LAB.reactionFlow.pendingWindow(p)
assert(step and step.step==1 and step.from==h1 and step.to==h2)
assert(#plan.opportunity.events==2,"格内花费与离开影响区各一条事件")
local entries=0
for _,event in ipairs(plan.opportunity.events) do entries=entries+#(event.fire_sources or {}) end
assert(entries==4,"两条事件各带两个来源")
assert(p.reactionPrompt and p.reactionPrompt.side=="RU")
assert(p.reactionPrompt.shooter==nil,"多来源没有单一射手身份")
assert(promptOptions()=="reaction|decline","多来源只能整窗选择反应或放弃")
-- 双方权限：防守方颜色之外不得提交、不得放弃，移动方颜色不得投士气。
assert(not LAB.presentOpportunityFire("Blue",fireRequest(diceLoss,{{guid=eA,target_facing="front"}},true)).ok)
assert(not LAB.presentOpportunityDecline("Blue").ok)
assert(not LAB.presentLeaveZoneMorale("Red",request(66)).ok)

-- 一窗一凭据：只选 A，其余来源由 decline_others 在同一请求里一并放弃。
local one=LAB.presentOpportunityFire("Red",fireRequest(diceLoss,{{guid=eA,target_facing="front"}},true))
assert(one.ok,one.reason)
assert(one.result.power.halved and one.result.power.effective_value==onePower,"机会射击射力减半")
assert(one.result.ammo_spent==false,"机会射击不消耗弹药")
assert(one.result.remaining==4 and one.result.morale_required)
assert(ad.ruleUnits[mover].strength==5,"落实之前不改盘面")
assert(labPanelClick("Red",one.action_id.."|option:apply","labBtn1").writeback.ok)
assert(labPanelClick("Red",one.action_id.."|ack:ack","labBtn1").ok)
assert(ad.ruleUnits[mover].strength==4 and ad.ruleUnits[eA].first_fire_used==true)
assert(ad.ruleUnits[eB].first_fire_used==false,"未参战来源不落首射标记")
assert(promptOptions()=="reaction|casualty","窗口只剩伤亡士气，第二个来源不再单独开窗")
assert(p.reactionPrompt.side=="FR","机会射击已落实，待决方转为移动方（伤亡士气）")
assert(ad.positions[mover]==h1,"反应未结清前不得移动")
assert(not dropAt(h2).ok and ad.positions[mover]==h1 and ad.ruleUnits[mover].remaining_mp==6)

-- 同一请求只结算一次：完全相同的重试是重复凭据，不得再扣伤亡或再掷骰。
local dup=LAB.presentOpportunityFire("Red",fireRequest(diceLoss,{{guid=eA,target_facing="front"}},true))
assert(dup.ok and dup.duplicate,"相同请求只结算一次")
assert(ad.ruleUnits[mover].strength==4,"旧凭据不得重复扣伤亡")
assert(ad.ruleUnits[eA].first_fire_used==true and ad.ruleUnits[eB].first_fire_used==false)
assert(not LAB.presentOpportunityFire("Red",fireRequest(diceLoss,{{guid=eA,target_facing="flank"}},true)).ok,
    "改朝向等于改请求")
assert(not LAB.presentOpportunityFire("Red",fireRequest(diceZero,{{guid=eB,target_facing="front"}},true)).ok,
    "同一窗口只有一个机会射击凭据，来源 B 不能另开一次")
assert(not LAB.presentOpportunityDecline("Red").ok,
    "窗口已用完，放弃也不得再落一次")

-- 多源中断恢复：在伤亡士气待决处存档，读档后先试旧凭据与错误方，再由正确方继续。
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
local rstep,rplan=LAB.reactionFlow.pendingWindow(p)
assert(rstep and rstep.step==1 and #rplan.opportunity.events==2,"读档后待决窗口不变")
assert(p.reactionPrompt and p.reactionPrompt.side=="FR" and promptOptions()=="reaction|casualty",
    "读档后伤亡士气仍由移动方检定，待决选项不变")
assert(LAB.presentOpportunityFire("Red",fireRequest(diceLoss,{{guid=eA,target_facing="front"}},true)).duplicate,
    "旧射击凭据读档后仍是重复，不重掷")
assert(LAB.presentLeaveZoneMorale("Blue",request(66)).duplicate,"旧士气凭据读档后仍是重复")
assert(ad.ruleUnits[mover].strength==4,"读档不得重复扣伤亡")
assert(not LAB.presentOpportunityMorale("Red",request(11)).ok,"错误方不得落实伤亡士气")
local check=LAB.presentOpportunityMorale("Blue",request(11))
assert(check.ok,check.reason)
assert(check.result.results[1].outcome=="fail")
assert(labPanelClick("Blue",check.action_id.."|option:apply","labBtn1").writeback.ok)
assert(labPanelClick("Blue",check.action_id.."|ack:ack","labBtn1").ok)
assert(ad.ruleUnits[mover].state=="disorder" and ad.ruleUnits[mover].remaining_mp==3,"混乱后剩余移动力减半")
-- 恢复：士气落实后同一步可以继续落子，移动力 6 → 3（12.11.2 减半）→ 1（本步 2 点）。
local moved=dropAt(h2)
assert(moved.ok,moved.reason)
assert(ad.positions[mover]==h2 and ad.ruleUnits[mover].remaining_mp==1)
assert(p.ruleReceipts[morale.action_id].used and p.ruleReceipts[one.action_id].used and p.ruleReceipts[check.action_id].used,
    "结算完成后三个凭据都被消费")
assert(not p:undoLast().ok,"结算后不得回退已消费的机会射击")
-- 本步结清后待决窗口消失：旧凭据被直接拒绝，而不是幂等 duplicate 返回。
-- 关键是不得再掷骰、再扣伤亡或再扣移动力（重掷/重复扣减为 0 次）。
local stale=LAB.presentOpportunityFire("Red",fireRequest(diceLoss,{{guid=eA,target_facing="front"}},true))
assert(not stale.ok,"移动落地后旧凭据不得再次开火")
assert(stale.reason=="actual pending movement reaction required",stale.reason)
assert(ad.ruleUnits[mover].strength==4 and ad.ruleUnits[eA].first_fire_used==true
    and ad.ruleUnits[eB].first_fire_used==false,"旧凭据不得重复扣伤亡或重复落首射标记")
assert(ad.positions[mover]==h2 and ad.ruleUnits[mover].remaining_mp==1,"旧凭据不得重复扣移动力")
assert(not LAB.presentOpportunityDecline("Red").ok and not LAB.presentOpportunityMorale("Blue",request(11)).ok,
    "窗口结清后放弃与伤亡士气也不得再落一次")
print("PASS multi-source single window, one credential per window, loss applied once, saved interruption, wrong side, MP halving and movement resume")
