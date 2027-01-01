-- 19.13／19.15／19.15.2 与通规 5.3.3／5.3.8：骑兵备战度、冲锋标记是通用盘面状态，
-- 不按单位数据逐枚绑定。装配层按规则给开局初态（就绪、未翻冲锋标记），流程仍拒绝缺项。
-- 只使用虚构标识（tst-*）、虚构格网与合成骰点，不含真实剧本、GUID、图包或原图。
dofile("dist/moscowa/Global.lua")
local a,b,c="tst-cav-fr","tst-inf-ru","tst-cav-fr2"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local h0="010.010"
local h1=LAB.coords.neighbor(h0,"SE",grid)
local h2=LAB.coords.neighbor(h1,"SE",grid)
local h3=LAB.coords.neighbor(h0,"NE",grid)
local function world(hex)
    local p=LAB.coords.hexCenter(hex,grid);return {x=p.x,z=p.y,y=1}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects={[a]={position=world(h0)},[b]={position=world(h2)},[c]={position=world(h3)}}
-- 图包初设交给规则层的定义：只有印刷值和编制字段，不含备战度/冲锋标记/骑兵类别/盘面状态。
local defs={
    {id="tst-u-cav",side="FR",kind="骑兵",name="tst 虚构轻骑兵团",strength=5,mp=14,melee=20,morale=33},
    {id="tst-u-inf",side="RU",kind="步兵",name="tst 虚构线列营",strength=5,mp=6,fire=8,melee=10,morale=33},
}
local runtime={getObject=function(guid)return objects[guid]end,
    place=function(guid,w)objects[guid].position=w;return true end}
local function installPanel(ad)
    return LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,show=function()return {ok=true}end,
        hide=function()return {ok=true}end,broadcast=function()end}})
end
local function map()
    return {terrain=function()return {terrain="Clear",sub=""}end,
        crossing=function()return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0}end}
end
-- 21.1 的成阵目标：只在几何与权限上合法，用来把中止原因限定在骑兵自身状态。
local function infantry(hex)
    return {id=b,arm="infantry",side="RU",hex=hex,formation="line",facing="NW",state="good",
        strength=5,points=5,base=5,echelon="battalion",morale=33,charge_targeted=false,
        in_assault=false,assault_target=false,fire_group="俄国",fire_class="火枪兵",
        printed_fire=8,printed_melee=10,printed_movement=4,first_fire_used=false}
end
local function declaration(id)
    return {id=id,turn_id="tst-turn",guid=a,target=b,keep_readiness=false,context_reviewed=true,
        evidence="tst 虚构：完整横队正面冲锋区与敌方候选决定",
        zone={{hex=h1,depth=1},{hex=h2,depth=2}},candidates={{guid=b,selected=true,front=true,los=true}}}
end
local function path(id,hex)
    return {id=id,path={hex},zones={},context_reviewed=true,evidence="tst 虚构：已校读平地格边、无其他反应",
        reaction_clear=true,frontal_contact_confirmed=true,map=map()}
end
local function has(list,value)
    for _,v in ipairs(list or {}) do if v==value then return true end end
    return false
end
local function gapsOf(res)
    return res.detail and res.detail.state_inputs or {}
end

-- ① 初设契约：备战度、疲劳/冲锋通用标记不绑到单位表；装配层按 5.3.3/5.3.8
-- 给骑兵开局初态（就绪、未翻冲锋标记），19.14.1 按印制移动力判类别，流程布尔默认为 false。
local rs=LAB.buildRosterState(defs,{[a]="tst-u-cav",[b]="tst-u-inf"})
local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[a]=h0,[b]=h2},ruleUnits={},
    rosterState=rs,validateObjects=false,runtime=runtime})
local built,summary=LAB.buildRuleUnits(defs,rs.byGuid)
assert(type(built[a])=="table" and type(built[b])=="table","虚构初设两枚都应装配出单位状态")
assert(summary.count==2 and summary.skipped==0,"虚构初设两枚都在盘上")
assert(built[a].arm=="cavalry" and built[a].printed_movement==14,"兵种与印刷移动力应有依据地搬进来")
assert(built[a].readiness=="ready","骑兵按 5.3.3 开局处于就绪状态（无标记）")
assert(built[a].charge_flipped==false,"骑兵按 5.3.8 开局未翻冲锋标记")
assert(built[a].cavalry_class=="light","19.14.1：印制移动力 14 应判为轻骑兵")
for _,field in ipairs({"charge_active","charge_contact","charge_targeted","in_assault",
    "assault_target","first_fire_used"}) do
    assert(built[a][field]==false and built[b][field]==false,field.." 初态应为 false")
end
assert(built[a].state==nil,"盘面状态不凭空补 good，仍由初设/标记带来")
assert(built[b].kind=="步兵" and built[b].readiness==nil and built[b].charge_flipped==nil,
    "步兵没有骑兵备战度/冲锋标记字段")
local p=installPanel(ad)
for guid,st in pairs(built) do ad.ruleUnits[guid]=st end
assert(ad.ruleUnits[a].readiness=="ready","装配后适配器里的骑兵仍处于就绪状态")
-- ①b 图包/存档显式带来值（例如已疲劳、已翻面、专规指定类别）时必须原样覆盖初态。
local cavDef=defs[1]
cavDef.readiness,cavDef.charge_flipped,cavDef.cavalry_class="fatigued",true,"heavy"
local carried=LAB.buildRuleUnits(defs,rs.byGuid)
assert(carried[a].readiness=="fatigued" and carried[a].charge_flipped==true
    and carried[a].cavalry_class=="heavy","显式给出的状态必须覆盖初态进入规则层")
cavDef.readiness,cavDef.charge_flipped,cavDef.cavalry_class=nil,nil,nil
cavDef.mp=12
local heavy=LAB.buildRuleUnits(defs,rs.byGuid)
assert(heavy[a].cavalry_class=="heavy","19.14.1：印制移动力 ≤12 应判为重骑兵")
cavDef.mp=14

-- ② 冲锋提示：流程自身遇到缺项仍安全中止并列清单，不产生凭证、行动或状态改动。
local explicit={formation="line",facing={front={"SE","NE"}},state="good"}
for k,v in pairs({formation="line",state="good"}) do ad.ruleUnits[b][k]=v end
for _,field in ipairs({"readiness","charge_flipped","charge_active","charge_contact"}) do
    ad.ruleUnits[a][field]=nil
end
ad.ruleUnits[a].state=nil
local blocked=LAB.presentCavalryCharge("Blue",declaration("tst-declare"))
assert(not blocked.ok and blocked.reason=="ordinary single line cavalry and formed infantry target required",
    "缺流程状态输入应中止冲锋宣告："..tostring(blocked.reason))
for _,field in ipairs({"readiness_missing","charge_flipped_missing","charge_active_missing",
    "charge_contact_missing","state_missing"}) do
    assert(has(gapsOf(blocked),field),"缺失清单应列出 "..field)
end
assert(p.current==nil and next(p.ruleReceipts)==nil,"中止不得留下行动或凭证")
assert(ad.ruleUnits[a].readiness==nil and ad.ruleUnits[a].charge_flipped==nil
    and ad.positions[a]==h0 and ad.positions[b]==h2,"中止前后状态与落点不变")

-- ③ 恢复装配初态并补上盘面姿态/状态后即通过：证明②的中止只来自流程输入或缺项，不来自几何或权限。
local fresh=LAB.buildRuleUnits(defs,rs.byGuid)
for guid,st in pairs(fresh) do ad.ruleUnits[guid]=st end
for k,v in pairs(explicit) do ad.ruleUnits[a][k]=v end
for k,v in pairs({formation="line",state="good"}) do ad.ruleUnits[b][k]=v end
assert(not LAB.presentCavalryCharge("Red",declaration("tst-declare")).ok,"错方不得宣告骑兵冲锋")
for _,level in ipairs({"fatigued","exhausted"}) do
    ad.ruleUnits[a].readiness=level
    local result=LAB.presentCavalryCharge("Blue",declaration("tst-declare"))
    assert(not result.ok and result.detail.guid==a and has(gapsOf(result),"readiness="..level),
        "非备战骑兵不得误报为目标不合格")
end
ad.ruleUnits[a].readiness="ready"
for _,field in ipairs({"charge_active","charge_contact","in_assault"}) do
    ad.ruleUnits[a][field]=true
    local result=LAB.presentCavalryCharge("Blue",declaration("tst-declare"))
    assert(not result.ok and #gapsOf(result)==1 and gapsOf(result)[1]==field,"冲锋阻断原因应只出现一次")
    ad.ruleUnits[a][field]=false
end
assert(p.current==nil and next(p.ruleReceipts)==nil)
local declared=LAB.presentCavalryCharge("Blue",declaration("tst-declare"))
assert(declared.ok,declared.reason)
assert(#declared.result.stages==6,"19.1.1 宣布后仍有六步程序")
local click=declared.action_id.."|option:apply"
assert(not labPanelClick("Red",click,"labBtn1").ok,"错方不得确认骑兵冲锋宣告")
assert(labPanelClick("Blue",click,"labBtn1").writeback.ok,"同方确认应写回")
assert(ad.ruleUnits[a].charge_active and LAB.cavalryChargeStatus("tst-declare").stage=="charge_movement",
    "宣告后进入冲锋移动")
assert(not ad:declareMove("Blue",{id="tst-ordinary",guid=a,side="FR"}).ok,
    "已宣告冲锋的骑兵不得用普通移动绕过")
local moved=LAB.presentCavalryChargeMove("Blue",path("tst-declare",h1))
assert(moved.ok,moved.reason)
assert(not labPanelClick("Red",moved.action_id.."|option:apply","labBtn1").ok,"错方不得确认冲锋移动")
assert(labPanelClick("Blue",moved.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.positions[a]==h1 and ad.positions[b]==h2,"实际落点＝冲锋区第一格，目标不动")
assert(ad.ruleUnits[a].charge_contact and ad.ruleUnits[b].charge_targeted,"接敌与目标标记应写回")

-- ④ 19.13 收尾：缺冲锋标记时安全中止并列出缺项，状态不变。
local function cavalry(guid,hex)
    return {id=guid,arm="cavalry",side="FR",hex=hex,formation="line",facing="SE",state="good",
        readiness="ready",cavalry_class="light",printed_movement=14,printed_melee=20,
        strength=5,points=5,charge_flipped=false,charge_active=false,charge_contact=false,in_assault=false}
end
local function installCloseout()
    local ad2=LAB.installAdapter({ruleUnits={[a]=cavalry(a,h0),[c]=cavalry(c,h3)},
        positions={[a]=h0,[c]=h3},validateObjects=false})
    local p2=installPanel(ad2)
    return ad2,p2
end
local ad2,p2=installCloseout()
local function complete(id,flip)
    return {phase_id=id,side="FR",units={
        {guid=a,melee=true,charge_kind={cavalry=true},steps_completed=true,marker_flipped=flip,
            evidence="tst 虚构：冲锋、近战与撤退追击均已结算"},
        {guid=c,melee=false,charge_kind={grand=true},steps_completed=true,marker_flipped=flip,
            evidence="tst 虚构：大冲锋已结算"},
    }}
end
assert(not LAB.presentCavalryComplete("Red",complete("tst-phase",true)).ok,"错方不得落实备战度")
assert(not LAB.presentCavalryComplete("Blue",complete("tst-phase",false)).ok,
    "未实际翻面到背面的冲锋标记不得当作已冲锋")
ad2.ruleUnits[a].charge_flipped=nil
local missing=LAB.presentCavalryComplete("Blue",complete("tst-phase",true))
assert(not missing.ok and missing.reason=="cavalry_counter_state_or_marker_missing",
    "缺冲锋标记字段应中止："..tostring(missing.reason))
assert(has(gapsOf(missing),"charge_flipped_missing"),"缺失清单应点名 charge_flipped")
assert(missing.detail.guid==a,"缺失清单应点名是哪一枚")
assert(ad2.ruleUnits[a].readiness=="ready" and ad2.ruleUnits[a].charge_flipped==nil,
    "中止不得改动备战度或标记")
assert(next(p2.ruleReceipts)==nil and p2.current==nil,"中止不得留下凭证或行动")
-- 冲锋标记已在背面（本回合已冲锋过一次）：同样中止，不得重复扣备战度。
ad2.ruleUnits[a].charge_flipped=true
local already=LAB.presentCavalryComplete("Blue",complete("tst-phase",true))
assert(not already.ok and has(gapsOf(already),"charge_marker_back"),"背面冲锋标记应被识别为已冲锋")
assert(ad2.ruleUnits[a].readiness=="ready","识别为已冲锋时仍不得扣备战度")
ad2.ruleUnits[a].charge_flipped=false

-- ⑤ 19.15.1：近战一级 ＋ 骑兵冲锋一级，同时满足扣两级；大冲锋只扣一级。
local started=LAB.presentCavalryComplete("Blue",complete("tst-phase",true))
assert(started.ok,started.reason)
assert(started.result.updates[1].to=="exhausted" and started.result.updates[1].levels==2,
    "近战＋骑兵冲锋应下降两级")
assert(started.result.updates[2].to=="fatigued" and started.result.updates[2].levels==1,
    "大冲锋未近战应下降一级")
assert(started.result.markers[1].marker=="charge_flipped" and started.result.markers[1].remove_phase=="rally",
    "19.13.2 冲锋标记在重整阶段移除")
local click2=started.action_id.."|option:apply"
assert(not labPanelClick("Red",click2,"labBtn1").ok,"错方不得确认收尾")
assert(labPanelClick("Blue",click2,"labBtn1").writeback.ok)
assert(ad2.ruleUnits[a].readiness=="exhausted" and ad2.ruleUnits[c].readiness=="fatigued",
    "落实后备战度按 19.15.1 下降")
assert(ad2.ruleUnits[a].charge_flipped and ad2.ruleUnits[c].charge_flipped,"冲锋标记应翻到背面")
-- 重试：同样的请求只能落实一次，不得再扣一级。
local again=LAB.presentCavalryComplete("Blue",complete("tst-phase",true))
assert(again.duplicate,"同一请求重试应返回 duplicate")
assert(ad2.ruleUnits[a].readiness=="exhausted" and ad2.ruleUnits[c].readiness=="fatigued",
    "重试不得重复扣减备战度")
local second=labPanelClick("Blue",click2,"labBtn1")
assert(second.duplicate==true or not second.ok,"重复点击应识别为已落实或拒绝")
assert(ad2.ruleUnits[a].readiness=="exhausted" and ad2.ruleUnits[c].readiness=="fatigued",
    "重复点击不得重复扣减备战度")
-- 现况锁定：19.13.2 的「重整阶段移除」尚未接线，冲锋标记落实后一直为背面，
-- 因此同回合内不得再次冲锋（安全一侧）。此处保留现状，避免被静默视为已移除。
assert(ad2.ruleUnits[a].charge_flipped==true,"重整阶段移除未接线，仍保持背面（安全中止）")
assert(not LAB.presentCavalryCharge("Blue",{id="tst-second",turn_id="tst-turn",guid=a,target=b,
    keep_readiness=false,context_reviewed=true,evidence="tst 虚构：同回合第二次冲锋",
    zone={{hex=h2,depth=1}},candidates={{guid=b,selected=true,front=true,los=true}}}).ok,
    "背面冲锋标记未移除前不得再次冲锋")

-- ⑥ 19.15.2：保持备战度只免近战那一级，普通冲锋那一级照扣。
local function coreReady(readiness)
    return {id="tst-core",arm="cavalry",side="FR",kind="cavalry",formation="line",state="good",
        readiness=readiness,cavalry_class="light",printed_movement=14,printed_melee=20,
        strength=5,points=5}
end
local function coreLoss(unit,melee,kind)
    return LAB.cavalry.completeCharges({phase="tst-core-phase",
        units={{unit=unit,melee=melee,charge_kind=kind}}}).updates[1]
end
assert(coreLoss(coreReady("ready"),true,{cavalry=true}).to=="exhausted","近战＋冲锋两级")
assert(coreLoss(coreReady("ready"),false,{cavalry=true}).to=="fatigued","保持备战度：只扣冲锋一级")
assert(coreLoss(coreReady("ready"),true,{reaction=true}).to=="fatigued","反应冲锋不计入冲锋那一级")
assert(coreLoss(coreReady("fatigued"),true,{opportunity=true}).to=="exhausted","疲劳再近战降到力竭")
local noReadiness=LAB.cavalry.completeCharges({phase="tst-core-phase",
    units={{unit=coreReady(nil),melee=true,charge_kind={cavalry=true}}}})
assert(noReadiness.status=="missing" and noReadiness.reason=="unit_readiness_missing_or_unknown",
    "缺备战度在核心规则层即报 missing，不按 ready 结算")
local noClass=coreReady("ready");noClass.cavalry_class=nil
assert(LAB.cavalry.readiness({unit=noClass,printed_movement=14,printed_melee=20}).status=="missing",
    "缺骑兵类别不得按印制移动力代填后推进")
print("PASS cavalry state inputs: generic markers need no per-unit binding, rule initial readiness/charge state and class derived from movement, explicit overrides carried, flow still aborts on missing inputs safely, retry never deducts twice, 19.13.2/19.15.1/19.15.2 levels and rally removal recorded")
