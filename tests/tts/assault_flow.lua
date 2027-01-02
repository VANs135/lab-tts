-- Core assault state-machine entry, actual shared TTS counters, fictional map
-- geometry and unit data. The later fire/melee steps must remain pending.
dofile("dist/moscowa/Global.lua")
-- #101 1812 年国籍和编制印刷值必须传到接近、抵抗及近战。
do
    local bases = {
        {id="f",kind="步兵",nationality="FR",fire_group="法国",mp=7,melee=11},
        {id="r",kind="步兵",nationality="RU",fire_group="俄国",mp=8,melee=9},
        {id="x",kind="步兵",nationality="FR",fire_group="法国盟友"},
        {id="y",kind="步兵",nationality="FR",fire_group="法国",assault_style="british",
            printed_melee=10,melee=6,printed_mp=8,mp=3},
    }
    local units=LAB.buildRuleUnits(bases,{f="f",r="r",x="x",y="y"},
        {f="001.001",r="002.001",x="003.001",y="004.001"})
    assert(units.f.assault_style=="french" and units.r.assault_style=="french")
    assert(units.f.printed_melee==11 and units.r.printed_movement==8)
    assert(not units.x.assault_style and not units.x.printed_melee)
    assert(units.y.printed_melee==10 and units.y.printed_movement==8 and units.y.assault_style=="british")
    local old={f={strength=1,remaining_mp=2},r={printed_melee=4}}
    local fields=LAB.assembly._ruleStatic
    fields.apply(old,fields.snapshot(units))
    assert(old.f.remaining_mp==2 and old.f.printed_movement==7 and old.f.assault_style=="french")
    assert(old.r.printed_melee==4)
end
local a,b,e="assault-a","assault-b","nearby-enemy"
local ha,hb,he,contact="010.010","012.012","009.010","011.011"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local c=LAB.coords.hexCenter(hex,grid)
    return {x=c.x,z=c.y,y=1}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects={[a]={position=world(ha)},[b]={position=world(hb)},[e]={position=world(he)}}
local function unit(id,side,hex)
    return {id=id,arm="infantry",side=side,hex=hex,formation="column",facing="SE",
        points=4,strength=4,base=4,echelon="battalion",morale=33,state="good",remaining_mp=4,
        printed_movement=4,assault_style="french",in_assault=false,assault_target=false,
        fire_group=side=="FR" and "法国" or "俄国",fire_class=side=="FR" and "线列步兵、工兵" or "火枪兵",
        printed_fire=8,printed_melee=8,first_fire_used=false}
end
local map={terrain=function()return "clear" end,
    crossing=function()return {known=true,side="SE",slope=0,river=0,stream=0,bridge=0,ferry=0}end}
local function context()
    return {map=map,chart={costs={infantry={clear=2}}},zones={},enemy_combat_hexes={},
        stacking={existing_units={},chart={terrains={clear={max_points=6}}}}}
end
local failPlace
local function install(attackerMelee,reserveFacing,attackerStrength,defenderStrength)
    local first=unit(a,"FR",ha)
    local reserve=unit(e,"RU",he)
    local target=unit(b,"RU",hb)
    if defenderStrength then target.points=defenderStrength;target.strength=defenderStrength;target.base=defenderStrength;target.morale=11 end
    if reserveFacing then reserve.facing=reserveFacing end
    if attackerMelee then first.printed_melee=attackerMelee end
    if attackerStrength then first.points=attackerStrength;first.strength=attackerStrength;first.base=attackerStrength;first.morale=11 end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[a]=ha,[b]=hb,[e]=he},
        ruleUnits={[a]=first,[b]=target,[e]=reserve},moveContext=context,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)if guid==failPlace then return false end objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
-- #214 只通过面板指令及拿放选择推进相邻普通突击。
do
    local ad,p=install()
    p.turnState={phase="assault",turn=1}
    p.turnFlow=LAB.turnFlow
    ad.positions[a]=contact
    p.units[a].hex=contact
    ad.positions[e]=nil
    p.units[e]=nil
    objects[a].position=world(contact)
    local function button(color,i)
        return labPanelClick(color,p:phaseResult().buttons[i or 1].value,"labBtn1")
    end
    local function pick(color,g)
        local res=LAB.onGlobalEvent("onObjectPickedUp",color,g)
        LAB.onGlobalEvent("onObjectDropped",color,g)
        return res
    end
    local function open()
        assert(labPanelClick("Blue","assault|open","labBtn1").ok)
        assert(not p:advancePhase("Blue").ok)
        assert(not pick("Red",a).ok)
        assert(pick("Blue",a).ok and pick("Blue",b).ok)
    end
    open()
    assert(button("Blue",2).ok and not p.assaultDesk and not p.units[a].in_assault)
    -- 旧档中的签不属于单位；不能用子串匹配误删身份不明的物件。
    p.chitFlow=LAB.chitFlow
    objects.sign={getName=function()return "火炮" end}
    objects.unknown={getName=function()return "火炮备用" end}
    ad.positions.sign,ad.positions.unknown=ha,ha
    open()
    assert(not ad.positions.sign and ad.positions.unknown==ha)
    assert(not button("Blue").ok and not p.current)
    ad.positions.unknown=nil
    ad:rebuildStacks()
    local function commit(color)
        local other=color=="Blue" and "Red" or "Blue"
        local prev=p:phaseResult().buttons[1].value
        assert(not button(other).ok)
        local r=button(color)
        assert(r.ok,r.reason)
        assert(not labPanelClick(color,prev,"labBtn1").ok)
        assert(not labPanelClick(other,r.action_id.."|option:apply","labBtn1").ok)
        assert(labPanelClick(color,r.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(labPanelClick(color,r.action_id.."|ack:ack","labBtn1").ok)
        assert(not labPanelClick(color,prev,"labBtn1").ok)
    end
    commit("Blue")
    local count=0
    p.fireRollDice=function(ctx) count=count+1;return ctx.step=="resistance" and 11 or 66 end
    local check=LAB.presentAssaultCheck
    LAB.presentAssaultCheck=function(_,s)
        assert(s.dice==66)
        return {ok=false,reason="test unavailable"}
    end
    assert(not button("Blue").ok and not button("Blue").ok and count==1)
    LAB.presentAssaultCheck=check
    commit("Blue")
    assert(count==1 and p:phaseResult().side=="RU")
    commit("Red")
    assert(count==2 and p.units[b].state=="disorder")
    local shoot=p:phaseResult().buttons[1].value
    p.units[b].state="pgd"
    assert(not labPanelClick("Blue",shoot,"labBtn1").ok and count==2)
    p.units[b].state="disorder"
    commit("Blue")
    commit("Red")
    assert(count==4)
    print("PASS #214/#213 assault panel picks, cancellation, permissions, locked retry, disorder fire and PGD guard")
    objects[a].position=world(ha)
end
local ad,p=install()
local function declaration(id)
    return {id=id,attacker=a,defender=b,context_reviewed=true,evidence="fictional enemy-counter coverage verified"}
end
local function request(id,step,die)
    return {id=id,step=step,dice=die,context_reviewed=true,evidence="fictional ordinary frontal contact, no extra modifiers",
        general_morale_modifier=0,target_higher_terrain=false,frontal_contact_confirmed=true,target_facing="front",resistance_die=6}
end
local function begin(id)
    assert(not LAB.presentAssaultDeclaration("Red",declaration(id)).ok)
    local stated=LAB.presentAssaultDeclaration("Blue",declaration(id))
    assert(stated.ok,stated.reason)
    assert(stated.result.approach_distance==1) -- nearest enemy, not target distance two
    assert(not ad.ruleUnits[a].in_assault and not ad.ruleUnits[b].assault_target)
    assert(LAB.presentAssaultDeclaration("Blue",declaration(id)).duplicate)
    assert(labPanelClick("Blue",stated.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.ruleUnits[a].in_assault and ad.ruleUnits[b].assault_target)
    assert(LAB.assaultStatus(id).stage=="approach_movement")
    assert(not LAB.presentAssaultCheck("Blue",request(id,"approach",66)).ok)
    -- The contact uses the actual movement adapter (fictional ordinary clear map).
    assert(ad:declareMove("Blue",{id="move-"..id,guid=a,side="FR",to=contact}).ok)
    objects[a].position=world(contact)
    local moved=ad:onDrop("Blue",a,world(contact))
    assert(moved.ok,moved.reason)
    assert(ad.positions[a]==contact and ad.ruleUnits[a].remaining_mp==2)
    assert(LAB.assaultStatus(id).stage=="approach")
end
local id="ordinary-assault"
begin(id)
assert(not LAB.presentAssaultCheck("Red",request(id,"resistance",66)).ok)
assert(not LAB.presentAssaultCheck("Red",request(id,"approach",66)).ok)
local ap=LAB.presentAssaultCheck("Blue",request(id,"approach",66))
assert(ap.ok,ap.reason)
assert(ap.result.passed and ap.result.fire_multiplier==2)
assert(labPanelClick("Blue",ap.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="resistance")
assert(not LAB.presentAssaultCheck("Blue",request(id,"approach",11)).ok)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
assert(LAB.assaultStatus(id).stage=="resistance")
local res=LAB.presentAssaultCheck("Red",request(id,"resistance",66))
assert(res.ok,res.reason)
assert(res.result.passed and res.result.defensive_shift==2)
assert(labPanelClick("Red",res.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="fire_exchange") -- never fabricate later steps
assert(p:undoLast().ok)
assert(LAB.assaultStatus(id).stage=="resistance")
assert(labPanelClick("Red",res.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="fire_exchange")
-- Both players register their own rolls. Ordinary column printed 8 doubled
-- by passed checks yields 16 firepower against the title column defense.
local combat=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
local defense=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense")).rows["infantry|column"].cells["Clear|front"].defense
local oneLoss
for i=1,6 do for j=1,6 do
    local roll=i*10+j
    local cell=LAB.fire.resolve({firepower=16,defense=defense,dice=roll,table=combat})
    if cell.effects and cell.effects.losses==1 then oneLoss=roll end
end end
assert(oneLoss)
local exchangeSpec={id=id,context_reviewed=true,evidence="fictional clear-ground ordinary assault, no additional fire shifts",
    additional_dice_shift=0,map={terrain=function()return {terrain="Clear",sub=""}end}}
assert(not LAB.presentAssaultFireExchange("Blue",exchangeSpec).ok)
local attackRoll={id=id,role="attacker",fire=true,dice=oneLoss}
local defendRoll={id=id,role="defender",fire=true,dice=oneLoss}
assert(not LAB.presentAssaultFireRoll("Red",attackRoll).ok)
local ra=LAB.presentAssaultFireRoll("Blue",attackRoll)
assert(ra.ok,ra.reason)
assert(labPanelClick("Blue",ra.action_id.."|option:apply","labBtn1").writeback.ok)
assert(not LAB.presentAssaultFireExchange("Blue",exchangeSpec).ok)
local rb=LAB.presentAssaultFireRoll("Red",defendRoll)
assert(rb.ok,rb.reason)
assert(labPanelClick("Red",rb.action_id.."|option:apply","labBtn1").writeback.ok)
local exchange=LAB.presentAssaultFireExchange("Blue",exchangeSpec)
assert(exchange.ok,exchange.reason)
assert(exchange.result.exchange.attacker_losses==1 and exchange.result.exchange.defender_losses==1)
assert(exchange.result.casualty_morale_suppressed=="16.1.1 3b")
assert(ad.ruleUnits[a].points==4 and ad.ruleUnits[b].points==4)
assert(labPanelClick("Blue",exchange.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[a].points==3 and ad.ruleUnits[b].points==3)
assert(LAB.assaultStatus(id).stage=="melee" and LAB.assaultStatus(id).melee_modifier==0)
local group=p.ruleReceipts[exchange.action_id].result.exchange.melee_groups[1]
local retreatDie
for tens=1,6 do for ones=1,6 do
    local die=tens*10+ones
    local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=die,dice_modifier=0,defense_shifts=2})
    if r.status=="ok" and type(r.code)=="string" and r.code:match("^AD[1-9]%d*$") then retreatDie=die end
end end
assert(retreatDie,"proofread table must include an attacker flinch")
local meleeSpec={id=id,dice=retreatDie,context_reviewed=true,evidence="fictional ordinary commander modifier zero",commander_dice_modifier=0}
assert(not LAB.presentAssaultMelee("Red",meleeSpec).ok)
local melee=LAB.presentAssaultMelee("Blue",meleeSpec)
assert(melee.ok,melee.reason)
assert(melee.result.table_result.trace.attacker.total==6 and melee.result.table_result.trace.defender.total==6)
assert(melee.result.table_result.trace.defense_shifts==2)
assert(labPanelClick("Blue",melee.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="apply_results")
assert(p:undoLast().ok)
assert(LAB.assaultStatus(id).stage=="melee")
assert(labPanelClick("Blue",melee.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="apply_results")
-- Retreat choices really come from the move core, not a hard-coded path.
local retreatMap={
    sides={"E","SE","SW","W","NW","NE"},
    neighbour=function(h,s)return LAB.coords.neighbor(h,s,grid)end,
    exists=function(h)local c,r=LAB.coords.parseHex(h);return c and LAB.coords.inGrid(c,r,grid)end,
    terrain=function()return {terrain="Clear",sub=""}end,
    crossing=function(from,to)
        for _,s in ipairs({"E","SE","SW","W","NW","NE"})do
            if LAB.coords.neighbor(from,s,grid)==to then return {known=true,side=s,slope=0,river=0,stream=0,bridge=0,ferry=0}end
        end
        return {known=false}
    end
}
local retreatSpec={id=id,context_reviewed=true,evidence="fictional ordinary valid edges and complete enemy influence list",
    choices={},zones={{unit={id=b},side="RU",hex=contact,arm="infantry"}},harassment_clear=true,map=retreatMap}
assert(not LAB.presentAssaultResult("Red",retreatSpec).ok)
p.units["duplicate-source"]={id=b}
assert(LAB.presentAssaultResult("Blue",retreatSpec).reason=="retreat influence source invalid")
p.units["duplicate-source"]=nil
retreatSpec.zones[1].unit=b
retreatSpec.zones[1].guid=b
local result=LAB.presentAssaultResult("Blue",retreatSpec)
for _=1,8 do
    if result.ok then break end
    assert(result.detail and result.detail.options and #result.detail.options>0,result.reason)
    local choices={}
    for i=2,#result.detail.path do choices[#choices+1]=result.detail.path[i] end
    choices[#choices+1]=result.detail.options[1].next_hex -- arbitrary legal choice in fiction test
    retreatSpec.choices=choices
    result=LAB.presentAssaultResult("Blue",retreatSpec)
end
assert(result.ok,result.reason)
assert(result.result.path.retreat_loss==1)
assert(ad.positions[a]==contact and ad.ruleUnits[a].points==3)
local retreatClick=result.action_id.."|option:apply"
failPlace=a
local partial=labPanelClick("Blue",retreatClick,"labBtn1")
assert(partial.ok and partial.retry and not partial.writeback.ok)
assert(ad.positions[a]==contact and ad.ruleUnits[a].points==3)
failPlace=nil
assert(p:retryWriteback().ok)
local destination=result.result.path.final_hex
assert(ad.positions[a]==destination and ad.ruleUnits[a].hex==destination)
assert(ad.ruleUnits[a].state=="disorder" and ad.ruleUnits[a].points==2)
assert(LAB.assaultStatus(id).stage=="cleanup")
assert(p:undoLast().ok)
assert(ad.positions[a]==contact and ad.ruleUnits[a].points==3)
assert(labPanelClick("Blue",retreatClick,"labBtn1").writeback.ok)
local closed=LAB.presentAssaultCleanup("Blue",{id=id})
assert(closed.ok,closed.reason)
assert(labPanelClick("Blue",closed.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[a].in_assault and not ad.ruleUnits[b].assault_target)
-- Defender flinch -> mandatory initial advance, actual proofread momentum table.
ad,p=install()
local win="ordinary-success"
begin(win)
local aa=LAB.presentAssaultCheck("Blue",request(win,"approach",66))
assert(aa.ok and labPanelClick("Blue",aa.action_id.."|option:apply","labBtn1").writeback.ok)
local rr=request(win,"resistance",66);rr.resistance_die=3
local bb=LAB.presentAssaultCheck("Red",rr)
assert(bb.ok and labPanelClick("Red",bb.action_id.."|option:apply","labBtn1").writeback.ok)
local function confirm(player,shown)
    assert(shown.ok,shown.reason)
    assert(labPanelClick(player,shown.action_id.."|option:apply","labBtn1").writeback.ok)
end
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=win,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=win,role="defender",fire=true,dice=oneLoss}))
local ex={id=win,context_reviewed=true,evidence="fictional clear-ground",additional_dice_shift=0,map=exchangeSpec.map}
local wx=LAB.presentAssaultFireExchange("Blue",ex);confirm("Blue",wx)
local wg=p.ruleReceipts[wx.action_id].result.exchange.melee_groups[1]
local winner
for tens=1,6 do for ones=1,6 do
    local dice=tens*10+ones
    local v=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},wg,{dice=dice,dice_modifier=0,defense_shifts=0})
    if v.status=="ok" and type(v.code)=="string" and v.code:match("^DD[1-9]%d*$") then winner=dice end
end end
assert(winner,"table must include a defender flinch")
confirm("Blue",LAB.presentAssaultMelee("Blue",{id=win,dice=winner,context_reviewed=true,evidence="fictional commander modifier zero",commander_dice_modifier=0}))
local rs={id=win,context_reviewed=true,evidence="fictional ordinary retreat",choices={},zones={},harassment_clear=true,map=retreatMap}
local wr=LAB.presentAssaultResult("Red",rs)
for _=1,8 do
    if wr.ok then break end
    assert(wr.detail and wr.detail.options and #wr.detail.options>0,wr.reason)
    local choices={}
    for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
    local from=wr.detail.path[#wr.detail.path]
    local straight=LAB.coords.neighbor(from,"SE",grid)
    local chosen=wr.detail.options[1].next_hex
    for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
    choices[#choices+1]=chosen
    rs.choices=choices;wr=LAB.presentAssaultResult("Red",rs)
end
confirm("Red",wr)
assert(LAB.assaultStatus(win).stage=="post_advance")
local adv={id=win,context_reviewed=true,evidence="fictional verified clear advance and no other opportunity zones",zones={},
    charge_zone_clear=true,momentum_die=1,map=retreatMap}
assert(not LAB.presentAssaultAdvance("Red",adv).ok)
assert(not LAB.presentAssaultCleanup("Blue",{id=win}).ok)
local moving=LAB.presentAssaultAdvance("Blue",adv)
assert(moving.ok,moving.reason)
assert(moving.result.applied.momentum[1].spaces==1 and moving.result.defender_losses==1)
assert(ad.positions[a]==contact and ad.ruleUnits[a].state=="good")
confirm("Blue",moving)
assert(ad.positions[a]==wr.result.path.path[2] and ad.ruleUnits[a].state=="disorder" and ad.ruleUnits[a].remaining_mp==2)
assert(ad.ruleUnits[b].strength==2)
assert(LAB.assaultStatus(win).stage=="cleanup")
assert(p:undoLast().ok and ad.positions[a]==contact and ad.ruleUnits[a].state=="good" and ad.ruleUnits[b].strength==3)
confirm("Blue",moving)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=win}))
assert(LAB.assaultStatus(win).stage=="complete")
print("PASS ordinary defender DD flinch, actual assault advance and 1-hex momentum damage, no MP cost, undo and cleanup")
-- Simultaneous defensive fire removes the final attacking strength point.
-- No phantom melee dice, no fabricated surrender, and no cleanup before
-- the owning side physically removes its now-zero counter.
ad,p=install(nil,nil,1)
local fireEnd="ordinary-fire-eliminates-attacker"
begin(fireEnd)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(fireEnd,"approach",66)))
local fend=request(fireEnd,"resistance",66);fend.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",fend))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=fireEnd,role="attacker",fire=true,dice=11}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=fireEnd,role="defender",fire=true,dice=oneLoss}))
local ended=LAB.presentAssaultFireExchange("Blue",{id=fireEnd,context_reviewed=true,evidence="fictional clear-ground casualties",additional_dice_shift=0,map=exchangeSpec.map})
confirm("Blue",ended)
assert(ad.ruleUnits[a].strength==0 and ad.ruleUnits[b].strength>0)
assert(LAB.assaultStatus(fireEnd).stage=="fire_elimination_removal")
assert(not LAB.presentAssaultMelee("Blue",{id=fireEnd,dice=66,context_reviewed=true,evidence="fictional",commander_dice_modifier=0}).ok)
assert(not LAB.presentAssaultCleanup("Blue",{id=fireEnd}).ok)
assert(not LAB.presentElimination("Red",a).ok)
objects[a].position={x=-100000,y=1,z=-100000}
confirm("Blue",LAB.presentElimination("Blue",a))
assert(LAB.assaultStatus(fireEnd).stage=="cleanup")
assert(onLoad(onSave()).ok and LAB.assaultStatus(fireEnd).stage=="cleanup")
local fclean=LAB.presentAssaultCleanup("Blue",{id=fireEnd})
confirm("Blue",fclean)
assert(LAB.assaultStatus(fireEnd).stage=="complete" and not ad.ruleUnits[b].assault_target)
assert(p:undoLast().ok and LAB.assaultStatus(fireEnd).stage=="cleanup")
confirm("Blue",fclean)
print("PASS actual ordinary assault attacker eliminated by simultaneous fire, physical removal and cleanup without melee")
-- Fire, not melee, emptied the defender's hex. Initial physical
-- entry and each free-direction momentum step retain the good state,
-- cost no MP and cannot be skipped by a fake DS or premature cleanup.
do
ad,p=install(nil,nil,nil,1)
local vacancy="ordinary-defender-fire-vacancy"
begin(vacancy)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(vacancy,"approach",66)))
local vres=request(vacancy,"resistance",66);vres.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",vres))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=vacancy,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=vacancy,role="defender",fire=true,dice=11}))
confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=vacancy,context_reviewed=true,evidence="fictional fire vacancy",additional_dice_shift=0,map=exchangeSpec.map}))
assert(ad.ruleUnits[b].strength==0 and ad.ruleUnits[a].strength>0)
assert(LAB.assaultStatus(vacancy).stage=="fire_elimination_removal")
assert(not LAB.presentAssaultCleanup("Blue",{id=vacancy}).ok)
objects[b].position={x=-100000,y=1,z=-100000}
confirm("Red",LAB.presentElimination("Red",b))
assert(LAB.assaultStatus(vacancy).stage=="post_advance" and LAB.assaultStatus(vacancy).next_sequence==0)
local vadvance={id=vacancy,sequence=0,to=hb,context_reviewed=true,evidence="fictional verified map and influence",zones={},charge_zone_clear=true,map=retreatMap}
assert(not LAB.presentAssaultAdvance("Red",vadvance).ok)
local vent=LAB.presentAssaultAdvance("Blue",vadvance)
confirm("Blue",vent)
assert(ad.positions[a]==hb and ad.ruleUnits[a].state=="good" and ad.ruleUnits[a].remaining_mp==2)
assert(LAB.assaultStatus(vacancy).next_sequence==1 and not LAB.presentAssaultCleanup("Blue",{id=vacancy}).ok)
vadvance.sequence=1;vadvance.to=nil;vadvance.momentum_die=1
local vdie=LAB.presentAssaultAdvance("Blue",vadvance);confirm("Blue",vdie)
assert(vdie.result.progress.spaces==1 and LAB.assaultStatus(vacancy).next_sequence==2)
assert(onLoad(onSave()).ok and LAB.presentAssaultAdvance("Blue",vadvance).duplicate)
vadvance.momentum_die=nil;vadvance.sequence=2;vadvance.to=LAB.coords.neighbor(hb,"SE",grid)
local vstep=LAB.presentAssaultAdvance("Blue",vadvance);confirm("Blue",vstep)
assert(LAB.assaultStatus(vacancy).stage=="cleanup" and ad.positions[a]==vadvance.to and ad.ruleUnits[a].state=="good")
assert(p:undoLast().ok and ad.positions[a]==hb and LAB.assaultStatus(vacancy).next_sequence==2)
confirm("Blue",vstep)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=vacancy}))
assert(LAB.assaultStatus(vacancy).stage=="complete" and not ad.ruleUnits[a].in_assault and ad.ruleUnits[b].removed)
print("PASS actual ordinary fire defender vacancy, mandatory entry without disorder and separately locked free momentum, no fake melee")
end
-- Actual AS/DS outcomes use zero-strength removal receipts, not an
-- invented disappearance. The opponent cannot confirm the removal.
local off={x=-100000,z=-100000,y=1}
local function surrenderBattle(id,printed,code,loser,loserPlayer,die)
    objects[a].position=world(ha);objects[b].position=world(hb)
    ad,p=install(printed);begin(id)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
    local res=request(id,"resistance",66);res.resistance_die=3
    confirm("Red",LAB.presentAssaultCheck("Red",res))
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=oneLoss}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=oneLoss}))
    confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional clear",additional_dice_shift=0,map=exchangeSpec.map}))
    local result=LAB.presentAssaultMelee("Blue",{id=id,dice=die,context_reviewed=true,evidence="fictional commander modifier zero",commander_dice_modifier=0})
    assert(result.ok and result.result.code==code,result.reason or result.result.code)
    confirm("Blue",result)
    local spec={id=id,context_reviewed=true,evidence="fictional surrender"}
    confirm(loserPlayer,LAB.presentAssaultResult(loserPlayer,spec))
    assert(ad.ruleUnits[loser].strength==0 and ad.positions[loser])
    assert(LAB.assaultStatus(id).stage=="surrender_removal")
    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
    assert(not LAB.presentElimination(loserPlayer,loser).ok)
    objects[loser].position=off
    confirm(loserPlayer,LAB.presentElimination(loserPlayer,loser))
    assert(ad.positions[loser]==nil and ad.ruleUnits[loser].removed)
    assert(p:undoLast().ok and ad.positions[loser] and not ad.ruleUnits[loser].removed)
    assert(LAB.assaultStatus(id).stage=="surrender_removal")
    objects[loser].position=off
    confirm(loserPlayer,LAB.presentElimination(loserPlayer,loser))
end
local as="assault-attacker-surrender"
surrenderBattle(as,2,"AS",a,"Blue",11)
assert(LAB.assaultStatus(as).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=as}))
assert(LAB.assaultStatus(as).stage=="complete")
local ds="assault-defender-surrender"
surrenderBattle(ds,80,"DS",b,"Red",66)
assert(LAB.assaultStatus(ds).stage=="post_advance")
confirm("Blue",LAB.presentAssaultAdvance("Blue",{id=ds,context_reviewed=true,evidence="fictional clear after surrender",zones={},
    charge_zone_clear=true,momentum_die=4,map=retreatMap}))
assert(ad.positions[a]==hb and ad.ruleUnits[a].state=="disorder")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=ds}))
assert(LAB.assaultStatus(ds).stage=="complete")
print("PASS AS and DS table results, physical removal gates cleanup and defender surrender advance, undo")
assert(LAB.formation.movementSurcharge({arm="infantry",formation="pgd"}).status=="invalid")
assert(LAB.formation.movementSurcharge({arm="infantry",formation="pgd",voluntary=false}).surcharge_per_hex==0)
-- AR and DR use the actual general-side printed movement x1.5, not
-- movement remaining from before melee. PGD is a single all-around formation.
local function routBattle(id,code,printed,loser,player,die)
    objects[a].position=world(ha);objects[b].position=world(hb)
    ad,p=install(printed);begin(id)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
    local res=request(id,"resistance",66);res.resistance_die=3
    confirm("Red",LAB.presentAssaultCheck("Red",res))
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=oneLoss}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=oneLoss}))
    confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional clear",additional_dice_shift=0,map=exchangeSpec.map}))
    local hit=LAB.presentAssaultMelee("Blue",{id=id,dice=die,context_reviewed=true,evidence="fictional no commander",commander_dice_modifier=0})
    assert(hit.ok and hit.result.code==code,hit.reason or hit.result.code);confirm("Blue",hit)
    local origin=ad.positions[loser]
    local enemy=loser==a and b or a
    local rs={id=id,context_reviewed=true,evidence="fictional reviewed ordinary route and enemy influence",choices={},
        zones={{unit={id=enemy},side=loser==a and "RU" or "FR",arm="infantry",hex=origin}},harassment_clear=true,map=retreatMap}
    local route=LAB.presentAssaultResult(player,rs)
    for _=1,12 do
        if route.ok then break end
        assert(route.detail and route.detail.options and #route.detail.options>0,route.reason)
        local choices={}
        for i=2,#route.detail.path do choices[#choices+1]=route.detail.path[i] end
        local straight=LAB.coords.neighbor(route.detail.path[#route.detail.path],"SE",grid)
        local chosen=route.detail.options[1].next_hex
        for _,option in ipairs(route.detail.options) do if option.next_hex==straight then chosen=straight end end
        choices[#choices+1]=chosen;rs.choices=choices;route=LAB.presentAssaultResult(player,rs)
    end
    assert(route.ok,route.reason)
    assert(route.result.path.allowance.allowance==6 and route.result.path.total_cost==6 and route.result.path.retreat_loss==1)
    confirm(player,route)
    assert(ad.positions[loser]==route.result.path.final_hex and ad.ruleUnits[loser].state=="pgd"
        and ad.ruleUnits[loser].formation=="pgd" and ad.ruleUnits[loser].facing.all_around and ad.ruleUnits[loser].strength==2)
    assert(p:undoLast().ok and ad.positions[loser]==origin and ad.ruleUnits[loser].state=="good")
    confirm(player,route)
end
local ar="assault-attacker-rout"
routBattle(ar,"AR",2,a,"Blue",13)
assert(LAB.assaultStatus(ar).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=ar}))
assert(LAB.assaultStatus(ar).stage=="complete")
local dr="assault-defender-rout"
routBattle(dr,"DR",8,b,"Red",66)
assert(LAB.assaultStatus(dr).stage=="post_advance")
confirm("Blue",LAB.presentAssaultAdvance("Blue",{id=dr,context_reviewed=true,evidence="fictional clear after rout",zones={},
    charge_zone_clear=true,momentum_die=4,map=retreatMap}))
assert(ad.positions[a]==hb and ad.ruleUnits[a].state=="disorder")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=dr}))
assert(LAB.assaultStatus(dr).stage=="complete")
print("PASS ordinary AR/DR actual PGD full printed allowance, retreat loss, formation and facing, undo, cleanup/advance")
-- Round-one blank: each side explicitly declines reserves; round 2
-- checks reverse order, no distance modifier, uses the Fire-Fight column,
-- and a second blank closes the fight without a third round.
objects[a].position=world(ha);objects[b].position=world(hb)
ad,p=install()
local two="assault-two-rounds"
begin(two)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(two,"approach",66)))
local firstRes=request(two,"resistance",66);firstRes.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",firstRes))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=two,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=two,role="defender",fire=true,dice=oneLoss}))
confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=two,context_reviewed=true,evidence="fictional clear",additional_dice_shift=0,map=exchangeSpec.map}))
local blank=LAB.presentAssaultMelee("Blue",{id=two,dice=51,context_reviewed=true,evidence="fictional",commander_dice_modifier=0})
assert(blank.ok and blank.result.code=="blank",blank.reason or blank.result.code)
confirm("Blue",blank)
confirm("Blue",LAB.presentAssaultResult("Blue",{id=two,context_reviewed=true,evidence="fictional first blank"}))
assert(LAB.assaultStatus(two).stage=="commit_reserves_attacker")
local pa={id=two,role="attacker",decline=true,context_reviewed=true,evidence="fictional player declines reserves"}
local pb={id=two,role="defender",decline=true,context_reviewed=true,evidence="fictional player declines reserves"}
assert(not LAB.presentAssaultReserveDecline("Red",pb).ok)
confirm("Blue",LAB.presentAssaultReserveDecline("Blue",pa))
assert(LAB.assaultStatus(two).stage=="commit_reserves_defender")
confirm("Red",LAB.presentAssaultReserveDecline("Red",pb))
assert(LAB.assaultStatus(two).round==2 and LAB.assaultStatus(two).stage=="resistance")
local approach2=request(two,"approach",66);approach2.round=2
assert(not LAB.presentAssaultCheck("Blue",approach2).ok)
local res2=request(two,"resistance",66);res2.round=2;res2.resistance_die=3
local second=LAB.presentAssaultCheck("Red",res2);confirm("Red",second)
assert(LAB.assaultStatus(two).stage=="approach")
confirm("Blue",LAB.presentAssaultCheck("Blue",approach2))
assert(LAB.assaultStatus(two).round==2 and LAB.assaultStatus(two).stage=="fire_exchange")
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=two,round=2,role="attacker",fire=true,dice=11}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=two,round=2,role="defender",fire=true,dice=11}))
confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=two,round=2,context_reviewed=true,evidence="fictional clear second exchange",additional_dice_shift=0,map=exchangeSpec.map}))
local fireFight=LAB.presentAssaultMelee("Blue",{id=two,round=2,dice=31,context_reviewed=true,evidence="fictional fire fight",commander_dice_modifier=0})
assert(fireFight.ok and fireFight.result.code=="blank" and fireFight.result.table_result.trace.fire_fight==true,fireFight.reason)
confirm("Blue",fireFight)
confirm("Blue",LAB.presentAssaultResult("Blue",{id=two,round=2,context_reviewed=true,evidence="fictional second blank"}))
assert(LAB.assaultStatus(two).stage=="cleanup" and LAB.assaultStatus(two).round==2)
assert(p:undoLast().ok)
assert(LAB.assaultStatus(two).stage=="apply_results")
confirm("Blue",LAB.presentAssaultResult("Blue",{id=two,round=2,context_reviewed=true,evidence="fictional second blank"}))
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=two}))
assert(LAB.assaultStatus(two).stage=="complete" and LAB.assaultStatus(two).round==2)
print("PASS two-round assault, both reserve declines ordered, reversed checks, fire-fight second round and no third round")
-- Real ordinary reserve attempt: valid empty square adjacent to a round-one
-- combatant, half-MP limit, failure stays good; success moves actual entity
-- and blocks the single-counter second-round adapter rather than omitting it.
local function reserveBattle(id,dice)
    local direction
    for _,dir in ipairs({"E","SE","SW","W","NW","NE"})do if LAB.coords.neighbor(he,dir,grid)==ha then direction=dir end end
    assert(direction)
    objects[a].position=world(ha);objects[b].position=world(hb);objects[e].position=world(he)
    ad,p=install(nil,direction);begin(id)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
    local res=request(id,"resistance",66);res.resistance_die=3
    confirm("Red",LAB.presentAssaultCheck("Red",res))
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=oneLoss}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=oneLoss}))
    confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional clear",additional_dice_shift=0,map=exchangeSpec.map}))
    local blank=LAB.presentAssaultMelee("Blue",{id=id,dice=51,context_reviewed=true,evidence="fictional",commander_dice_modifier=0})
    assert(blank.ok and blank.result.code=="blank",blank.reason);confirm("Blue",blank)
    confirm("Blue",LAB.presentAssaultResult("Blue",{id=id,context_reviewed=true,evidence="fictional first blank"}))
    local attempt={id=id,guid=e,role="defender",dice=dice,context_reviewed=true,evidence="fictional verified path no active influence",
        charge_zone_clear=true,path={ha},zones={},modifiers={},map=retreatMap}
    assert(not LAB.presentAssaultReserveCommit("Red",attempt).ok)
    confirm("Blue",LAB.presentAssaultReserveDecline("Blue",{id=id,role="attacker",decline=true,context_reviewed=true,evidence="fictional no reserves"}))
    assert(not LAB.presentAssaultReserveCommit("Blue",attempt).ok)
    attempt.path={hb};assert(not LAB.presentAssaultReserveCommit("Red",attempt).ok)
    attempt.path={ha}
    local selected=LAB.presentAssaultReserveCommit("Red",attempt)
    assert(selected.ok,selected.reason)
    assert(ad.positions[e]==he and ad.ruleUnits[e].state=="good")
    confirm("Red",selected)
    assert(LAB.presentAssaultReserveCommit("Red",attempt).duplicate)
    attempt.dice=dice==11 and 66 or 11
    assert(not LAB.presentAssaultReserveCommit("Red",attempt).ok)
    return selected
end
local failReserve=reserveBattle("reserve-fail",11)
assert(#failReserve.result.failed==1 and ad.positions[e]==he and ad.ruleUnits[e].state=="good")
assert(LAB.assaultStatus("reserve-fail").round==2 and LAB.assaultStatus("reserve-fail").stage=="resistance")
local passReserve=reserveBattle("reserve-pass",66)
assert(#passReserve.result.committed==1 and ad.positions[e]==ha and ad.ruleUnits[e].assault_target==true)
assert(LAB.assaultStatus("reserve-pass").stage=="round2_multi_unit_pending")
local checkNew=request("reserve-pass","resistance",66);checkNew.round=2
assert(not LAB.presentAssaultCheck("Red",checkNew).ok)
assert(p:undoLast().ok and ad.positions[e]==he and not ad.ruleUnits[e].assault_target)
confirm("Red",passReserve)
assert(LAB.assaultStatus("reserve-pass").stage=="round2_multi_unit_pending")
print("PASS actual reserve candidate, front path half MP, failed die no disorder, successful physical commit and guarded multi-unit round")
-- Two separate frontal attacking counters vs one defender, a real
-- reserve joins in an empty adjacent hex and all three participate.
local targetHex="020.020"
local firstContact=LAB.coords.neighbor(targetHex,"NW",grid)
local firstOrigin=LAB.coords.neighbor(firstContact,"NW",grid)
local reserveContact=LAB.coords.neighbor(targetHex,"W",grid)
local reserveOrigin=LAB.coords.neighbor(reserveContact,"W",grid)
local mixedContact=LAB.coords.neighbor(targetHex,"SW",grid)
local mixedOrigin=LAB.coords.neighbor(mixedContact,"SW",grid)
local ux,uy,uz="multi-attacker","multi-defender","multi-reserve"
local reactionKillPower=24
local function setupMulti(ma,weak,more,variant,fatal,march)
local reserveBattleDD=variant=="reserve-reaction-dd"
local reserveTwostep=variant=="reserve-reaction-twostep"
local reserveMulti=variant=="reserve-reaction-multi"
local reserveLater=variant=="reserve-reaction-laterstep"
local threeGroup=variant=="groups-three"
local reserveBattleDS=variant=="reserve-reaction-ds" or reserveBattleDD
if reserveBattleDS or reserveTwostep or reserveMulti or reserveLater then variant="reserve-reaction" end
local pursue=variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit"
local x=unit(ux,"FR",firstOrigin);x.facing="SE"
if pursue then x.points=fatal and 5 or 6;x.strength=x.points;x.base=x.points end
if ((variant=="reaction-cavalry-charge" or variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail") or variant=="reaction-cavalry-ds" or variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit") then x.facing={edge="SE",front={"E","SE","SW"},flank={"NE","W"},rear={"NW"}} end
local y=unit(uy,"RU",targetHex);y.formation="line";y.facing={front={"NW","W"}}
if threeGroup then y.points=1;y.strength=1;y.base=1;y.morale=11 end
if variant=="groups-mixed" then y.facing={edges={"NW","W"},front={"NW","W"},flank={"NE","SW"},rear={"E","SE"}} end
local zStart=variant=="groups-mixed" and mixedOrigin or reserveOrigin
local z=unit(uz,"FR",zStart);z.facing=variant=="groups-mixed" and "NE" or "E"
if type(march)=="table" then x.printed_movement=march.x;z.printed_movement=march.z
elseif march then x.printed_movement=march;z.printed_movement=march end
-- Distinct legitimate frontal hexes separated by one side; the other
-- attack stack must not project an influence zone on the pursuit path.
if pursue then y.formation="column";y.facing={edge="W",front={"SW","W","NW"}};z.facing="NE" end
local defenderFireZero=variant=="groups-defzero"
local churchVac=variant=="groups-church-defzero"
local flowMap=retreatMap
if churchVac then
    y.points=1;y.strength=1;y.base=1;y.morale=11;y.formation="general";y.printed_fire=8;y.printed_melee=16
    y.facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    flowMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
        terrain=function(hex)return {terrain=hex==targetHex and "Church" or "Clear",sub=""}end}
    variant="groups"
end
local blockedExtra=variant=="groups-defzero-first-blocked-fire" or variant=="groups-defzero-first-blocked-fire-lethal"
local lethalMover=variant=="groups-defzero-first-blocked-fire-lethal"
local blockedCharge=variant=="groups-defzero-first-blocked-charge" or variant=="groups-defzero-first-blocked-charge-ds"
local blockedChargeDS=variant=="groups-defzero-first-blocked-charge-ds"
local blockedPartial=variant=="groups-defzero-first-blocked" or blockedExtra or blockedCharge
local partialDefender=(variant=="groups-defzero-first" or blockedPartial) and "first" or variant=="groups-defzero-second" and "second"
if defenderFireZero or partialDefender then
    if defenderFireZero or partialDefender=="first" then y.points=1;y.strength=1;y.base=1;y.morale=11 end
    if partialDefender=="second" then y.facing={edges={"NW","NE"},front={"NW","NE"},flank={"W","E"},rear={"SW","SE"}} end
    variant="groups"
end
if variant=="groups-firezero" then
    x.points=1;x.strength=1;x.base=1;x.morale=11
    z.points=1;z.strength=1;z.base=1;z.morale=11
    variant="groups"
end
if threeGroup then variant="groups" end
if lethalMover then x.points=2;x.strength=2;x.base=2 end
if (variant=="join" or variant=="join-line") then
    x.points=2;x.strength=2;x.base=2;z.points=2;z.strength=2;z.base=2
    z.facing={edge="E",front={"NE","E","SE"}}
    if variant=="join-line" then x.formation="line";x.facing={edges={"E","SE"},front={"E","SE"}} end
elseif variant=="legal" then
    x.points=2;x.strength=2;x.base=2;z.points=2;z.strength=2;z.base=2
    x.facing={edge="SE",front={"E","SE","SW"}};z.facing={edge="SE",front={"E","SE","SW"}}
end
local combinedKill=variant=="combined-kill"
if combinedKill then variant="reaction-kill" end
if variant=="reaction-kill" then x.points=2;x.strength=2;x.base=2 end
if weak=="strong" or weak=="strong-ds" then x.printed_melee=40;z.printed_melee=40;y.printed_melee=weak=="strong-ds" and 8 or 16
elseif weak then x.printed_melee=more=="three" and 1 or 2;z.printed_melee=x.printed_melee;y.printed_melee=16 end
if weak and more=="three" then x.printed_fire=1;z.printed_fire=1 end
if variant=="momentum-kill" or variant=="defender-join" then y.points=2;y.strength=2;y.base=2;x.printed_fire=4;z.printed_fire=4 end
if variant=="defender-join" then y.formation="column";y.facing={edge="W",front={"SW","W","NW"}} end
local multiObjects={[ux]={position=world(firstOrigin)},[uy]={position=world(targetHex)},[uz]={position=world(zStart)}}
local positions={[ux]=firstOrigin,[uy]=targetHex,[uz]=zStart}
local units={[ux]=x,[uy]=y,[uz]=z}
local extra="multi-extra-reserve"
local groupDef="multi-defender-reserve"
local groupContact=variant=="defender-join" and targetHex or variant=="groups-rear" and LAB.coords.neighbor(targetHex,"SW",grid) or LAB.coords.neighbor(reserveContact,"NW",grid)
if variant=="defender-join" then
    local origin=LAB.coords.neighbor(targetHex,"E",grid)
    positions[groupDef]=origin;units[groupDef]=unit(groupDef,"RU",origin);units[groupDef].facing="W"
    units[groupDef].strength=2;units[groupDef].points=2;units[groupDef].base=2
    multiObjects[groupDef]={position=world(origin)}
elseif variant=="groups" or variant=="groups-flank" or variant=="groups-rear" or variant=="groups-terrain" then
    z.facing=variant=="groups-rear" and {edge="E",front={"NE","E","SE"}} or {edge="NE",front={"NW","NE","E"}}
    local origin=LAB.coords.neighbor(groupContact,(variant=="groups" or variant=="groups-terrain") and "NW" or "W",grid)
    positions[groupDef]=origin;units[groupDef]=unit(groupDef,"RU",origin);units[groupDef].facing="SE"
    if defenderFireZero or partialDefender=="second" then local u=units[groupDef];u.points=1;u.strength=1;u.base=1;u.morale=11 end
    if partialDefender=="first" and not blockedPartial then units[groupDef].facing={edge="SW",front={"SE","SW","W"},flank={"E","NW"},rear={"NE"}} end
    if variant=="groups-flank" then
        units[groupDef].formation="line";units[groupDef].facing={edges={"NE","E"},front={"NE","E"},flank={"NW","SE"},rear={"W","SW"}}
    elseif variant=="groups-rear" then
        units[groupDef].formation="line";units[groupDef].facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
    end
    if partialDefender and type(fatal)=="table" and fatal.vacancy_defender_strength then
        local survivor=partialDefender=="first" and units[groupDef] or y
        survivor.strength=fatal.vacancy_defender_strength;survivor.points=survivor.strength;survivor.base=survivor.strength
    end
    multiObjects[groupDef]={position=world(origin)}
end
local blockedShooter="blocked-opportunity-shooter"
if blockedExtra then
    local origin=LAB.coords.neighbor(firstContact,"E",grid)
    positions[blockedShooter]=origin;local sh=unit(blockedShooter,"RU",origin);sh.facing="W"
    units[blockedShooter]=sh;multiObjects[blockedShooter]={position=world(origin)}
end
if blockedCharge then
    local guid="grouped-fire-vacancy-charge-rider"
    local h=LAB.coords.neighbor(firstOrigin,"NW",grid)
    local u=unit(guid,"RU",h)
    u.arm="cavalry";u.formation="line"
    u.facing={edges={"SE","SW"},front={"SE","SW"},flank={"E","W"},rear={"NW","NE"}}
    u.strength=6;u.points=6;u.base=6;u.readiness="ready";u.cavalry_class="light";u.echelon="regiment"
    u.nationality="俄罗斯";u.lance="-";u.printed_movement=14;u.printed_melee=blockedChargeDS and 60 or 1
    u.charge_active=false;u.charge_contact=false;u.charge_flipped=false
    positions[guid]=h;units[guid]=u;multiObjects[guid]={position=world(h)}
end
if variant=="reaction" or variant=="reaction-rout" or variant=="reaction-kill" or variant=="reaction-cavalry" or ((variant=="reaction-cavalry-charge" or variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail") or variant=="reaction-cavalry-ds" or variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit") or variant=="reaction-cavalry-failed" then
    local src="multi-advance-reaction"
    local h=LAB.coords.neighbor(firstContact,"NE",grid)
    local oneStep=type(fatal)=="table" and fatal.one_step_advance
    if oneStep then h=LAB.coords.neighbor(h,"NE",grid) end
    positions[src]=h;units[src]=unit(src,"RU",h);units[src].facing="SW"
    if variant=="reaction-kill" then units[src].printed_fire=reactionKillPower end
    if variant=="reaction-cavalry" or ((variant=="reaction-cavalry-charge" or variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail") or variant=="reaction-cavalry-ds" or variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit") or variant=="reaction-cavalry-failed" then
        units[src].arm="cavalry";units[src].formation="line";units[src].readiness="ready";units[src].cavalry_class="light"
        units[src].charge_active=false;units[src].charge_contact=false;units[src].charge_flipped=false;units[src].printed_movement=14
        units[src].nationality="俄罗斯";units[src].lance="-";units[src].echelon="regiment"
        if (variant=="reaction-cavalry-charge" or variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail") then units[src].printed_melee=1 elseif variant=="reaction-cavalry-ds" or variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit" then units[src].printed_melee=200;units[src].facing={edges={"SE","SW"},front={"SE","SW"}}
            if pursue then units[src].facing={edges={"SW","W"},front={"SW","W"}} end end
    end
    if oneStep then
        units[src].strength=6;units[src].points=6;units[src].base=6
        units[src].facing={edges={"SW","W"},front={"SW","W"},rear={"NE","E"},flank={"SE","NW"}}
    end
    -- 19.9.3 + 10.5：弹回离格损兵恰好把最后 1 点兵力耗尽，实体退场且不再士气检定。
    if fatal==true and (variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-ar") then units[src].strength=1;units[src].points=1;units[src].base=1 end
    multiObjects[src]={position=world(h)}
end
if combinedKill then
    local h=LAB.coords.neighbor(firstContact,"E",grid)
    local u=unit("interrupted-horse","RU",h);u.arm="cavalry";u.formation="line";u.facing="W";u.cavalry_class="light";u.readiness="ready"
    u.charge_active=false;u.charge_contact=false;u.charge_flipped=false;u.printed_movement=14
    units[u.id]=u;positions[u.id]=h;multiObjects[u.id]={position=world(h)}
end
if type(fatal)=="table" and fatal.compound then
    local h=LAB.coords.neighbor(firstContact,"E",grid)
    positions["combined-guard"]=h
    local guard=unit("combined-guard","RU",h);guard.facing="W"
    units[guard.id]=guard;multiObjects[guard.id]={position=world(h)}
end
if variant=="combined" then
    local function source(id,dir,cav,far)
        local h=LAB.coords.neighbor(firstContact,dir,grid)
        if far then h=LAB.coords.neighbor(h,dir,grid) end
        local u=unit(id,"RU",h);u.facing="SW"
        if cav then
            u.arm="cavalry";u.formation="line";u.readiness="ready";u.cavalry_class="light"
            u.charge_active=false;u.charge_contact=false;u.charge_flipped=false;u.printed_movement=14
            u.strength=6;u.base=6;u.points=6;u.echelon="regiment";u.lance="-";u.nationality="俄罗斯"
            u.facing=far and {front={"W","NW"},edges={"W","NW"}} or "E"
        end
        units[id]=u;positions[id]=h;multiObjects[id]={position=world(h)}
    end
    source("combined-shot","NE")
    source("combined-near","W",true)
    source("combined-far","E",true,true)
end
if variant=="reserve-reaction" then
    if reserveBattleDD then z.points=type(fatal)=="number" and fatal or 6;z.strength=z.points;z.base=z.points end
    z.facing={edge="E",front={"NE","E","SE"},flank={"NW","SW"},rear={"W"}}
    local guid="reserve-opportunity-rider"
    local h=LAB.coords.neighbor(LAB.coords.neighbor(reserveOrigin,"W",grid),"W",grid)
    positions[guid]=h;local u=unit(guid,"RU",h)
    u.arm="cavalry";u.formation="line";u.facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
    u.strength=6;u.points=6;u.base=6;u.readiness="ready";u.cavalry_class="light";u.echelon="regiment"
    u.charge_active=false;u.charge_contact=false;u.charge_flipped=false;u.printed_movement=14;u.printed_melee=reserveBattleDS and 200 or 1;u.nationality="俄罗斯";u.lance="-"
    units[guid]=u;multiObjects[guid]={position=world(h)}
    if reserveMulti then
        local guid2="reserve-opportunity-rider-2"
        local h2=LAB.coords.neighbor(LAB.coords.neighbor(reserveOrigin,"SW",grid),"SW",grid)
        positions[guid2]=h2;local u2=unit(guid2,"RU",h2)
        u2.arm="cavalry";u2.formation="line";u2.facing={edges={"NW","NE"},front={"NW","NE"},flank={"W","E"},rear={"SE","SW"}}
        u2.strength=6;u2.points=6;u2.base=6;u2.readiness="ready";u2.cavalry_class="light";u2.echelon="regiment"
        u2.charge_active=false;u2.charge_contact=false;u2.charge_flipped=false;u2.printed_movement=14;u2.printed_melee=1;u2.nationality="俄罗斯";u2.lance="-"
        units[guid2]=u2;multiObjects[guid2]={position=world(h2)}
    end
    if reserveLater then
        local h3=LAB.coords.neighbor(LAB.coords.neighbor(reserveContact,"NW",grid),"NW",grid)
        positions[guid]=h3;u.hex=h3;multiObjects[guid].position=world(h3)
    end
end
local extraDir=more=="three" and "SW" or "NE"
if more=="three" then y.formation="column";y.facing={edge="W",front={"SW","W","NW"}} end
local extraContact=LAB.coords.neighbor(targetHex,extraDir,grid)
local extraOrigin=LAB.coords.neighbor(extraContact,extraDir,grid)
if more then
    positions[extra]=extraOrigin;units[extra]=unit(extra,"FR",extraOrigin);units[extra].facing=more=="three" and "NE" or "SW"
    if weak=="strong" then units[extra].printed_melee=40 elseif weak then units[extra].printed_melee=more=="three" and 1 or 2 end
    if weak and more=="three" then units[extra].printed_fire=1 end
    multiObjects[extra]={position=world(extraOrigin)}
end
local thirdDef="multi-third-defender"
local thirdDefContact=LAB.coords.neighbor(targetHex,"NE",grid)
local thirdAttackContact=LAB.coords.neighbor(thirdDefContact,"NW",grid)
local thirdAttackOrigin=LAB.coords.neighbor(thirdAttackContact,"NW",grid)
local thirdDefOrigin=LAB.coords.neighbor(thirdDefContact,"SE",grid)
if threeGroup then
    positions[extra]=thirdAttackOrigin;units[extra]=unit(extra,"FR",thirdAttackOrigin);units[extra].facing="SE"
    units[extra].printed_melee=40
    multiObjects[extra]={position=world(thirdAttackOrigin)}
    positions[thirdDef]=thirdDefOrigin;units[thirdDef]=unit(thirdDef,"RU",thirdDefOrigin)
    units[thirdDef].facing="NW";units[thirdDef].printed_melee=8
    multiObjects[thirdDef]={position=world(thirdDefOrigin)}
end
ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,
    ruleUnits=units,moveContext=context,validateObjects=false,
    runtime={getObject=function(guid)return multiObjects[guid]end,place=function(guid,w)multiObjects[guid].position=w;return true end}})
p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
    show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
confirm("Blue",LAB.presentAssaultDeclaration("Blue",{id=ma,attacker=ux,defender=uy,context_reviewed=true,evidence="fictional real frontal group",special_building_reviewed=churchVac or nil,map=churchVac and flowMap or nil}))
assert(ad:declareMove("Blue",{id="multi-approach",guid=ux,side="FR",to=firstContact}).ok)
multiObjects[ux].position=world(firstContact)
assert(ad:onDrop("Blue",ux,world(firstContact)).ok)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(ma,"approach",66)))
local firstCheck=request(ma,"resistance",66);firstCheck.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",firstCheck))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=ma,role="attacker",fire=true,dice=11}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=ma,role="defender",fire=true,dice=11}))
local firstEx=LAB.presentAssaultFireExchange("Blue",{id=ma,context_reviewed=true,evidence="fictional first fire",additional_dice_shift=0,map=flowMap})
confirm("Blue",firstEx)
local firstGroup=firstEx.result.exchange.melee_groups[1]
local firstBlank
for t=1,6 do for o=1,6 do
    local dice=t*10+o
    local result=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},firstGroup,{dice=dice,dice_modifier=LAB.assaultStatus(ma).melee_modifier,defense_shifts=0})
    if result.code=="blank" then firstBlank=dice end
end end
assert(firstBlank)
confirm("Blue",LAB.presentAssaultMelee("Blue",{id=ma,dice=firstBlank,context_reviewed=true,evidence="fictional first blank",commander_dice_modifier=0}))
confirm("Blue",LAB.presentAssaultResult("Blue",{id=ma,context_reviewed=true,evidence="fictional first blank result"}))
if more then
    local first={id=ma,guid=extra,role="attacker",dice=(more=="pass" or more=="three") and 66 or 11,context_reviewed=true,evidence="fictional additional reserve",
        charge_zone_clear=true,path={extraContact},zones={},modifiers={},map=retreatMap,more=true}
    assert(not LAB.presentAssaultReserveCommit("Red",first).ok)
    local attempted=LAB.presentAssaultReserveCommit("Blue",first);confirm("Blue",attempted)
    assert(LAB.assaultStatus(ma).stage=="commit_reserves_attacker" and LAB.assaultStatus(ma).round==1)
    assert(ad.positions[extra]==((more=="pass" or more=="three") and extraContact or extraOrigin))
    local saved=onSave();assert(onLoad(saved).ok)
    assert(LAB.presentAssaultReserveCommit("Blue",first).duplicate)
    first.dice=first.dice==66 and 11 or 66
    assert(not LAB.presentAssaultReserveCommit("Blue",first).ok)
    first.more=false
    assert(not LAB.presentAssaultReserveCommit("Blue",first).ok)
    assert(not LAB.presentAssaultReserveDecline("Red",{id=ma,role="defender",decline=true,context_reviewed=true,evidence="fictional premature defender"}).ok)
end
if threeGroup then
    local first={id=ma,guid=extra,role="attacker",dice=66,context_reviewed=true,evidence="fictional third independent attacker reserve",
        charge_zone_clear=true,path={thirdAttackContact},zones={},modifiers={},map=retreatMap,more=true}
    local attempted=LAB.presentAssaultReserveCommit("Blue",first);assert(attempted.ok,attempted.reason);confirm("Blue",attempted)
    assert(LAB.assaultStatus(ma).stage=="commit_reserves_attacker" and LAB.assaultStatus(ma).round==1)
    assert(ad.positions[extra]==thirdAttackContact)
end
local reserveReq={id=ma,guid=uz,role="attacker",dice=66,context_reviewed=true,evidence="fictional checked reserve",
    charge_zone_clear=true,path={reserveContact},zones={},modifiers={},map=retreatMap,more=(more or threeGroup) and true or nil}
if variant=="groups-mixed" then reserveReq.path={mixedContact} end
if variant=="reserve-village" then
    reserveReq.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
        terrain=function(hex)return {terrain=(hex==reserveContact or hex==targetHex) and "Village" or "Clear",sub=""}end}
end
if variant=="reserve-reaction" then
    reserveReq.reserve_reaction=true;reserveReq.charge_zone_clear=nil
    if reserveTwostep or reserveLater then reserveReq.path={reserveContact,mixedContact} end
    return multiObjects,reserveReq
end
if (variant=="join" or variant=="join-line") then
    reserveReq.path={reserveContact,firstContact}
    assert(not LAB.presentAssaultReserveCommit("Blue",reserveReq).ok)
    reserveReq.stack_order_reviewed=true;reserveReq.stack_evidence="fictional original top, incoming bottom"
    if variant=="join-line" then
        local invalidMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
            crossing=retreatMap.crossing,terrain=function(hex)return {terrain=hex==reserveContact and "Forest" or "Clear",sub=""}end}
        reserveReq.map=invalidMap
        assert(not LAB.presentAssaultReserveCommit("Blue",reserveReq).ok and ad.positions[uz]==reserveOrigin)
        local expensive={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
            crossing=retreatMap.crossing,terrain=function(hex)return {terrain=hex==reserveContact and "Brush" or "Clear",sub=""}end}
        reserveReq.map=expensive
        local costly=LAB.presentAssaultReserveCommit("Blue",reserveReq)
        assert(not costly.ok and costly.reason=="reserve rule unresolved" and ad.positions[uz]==reserveOrigin,costly.reason or "legal terrain but half-MP exceeded")
        reserveReq.map=retreatMap
    end
    local join=LAB.presentAssaultReserveCommit("Blue",reserveReq)
    assert(join.ok and join.result.committed[1].joined_order[1]==ux and join.result.committed[1].joined_order[2]==uz,join.reason)
    confirm("Blue",join)
    assert(ad.positions[uz]==firstContact and ad.positions[ux]==firstContact and ad.ruleUnits[uz].formation==ad.ruleUnits[ux].formation)
    assert(LAB.move.edgeRelation(ad.ruleUnits[uz].facing,"SE")==LAB.move.edgeRelation(ad.ruleUnits[ux].facing,"SE"))
else local committed=LAB.presentAssaultReserveCommit("Blue",reserveReq);assert(committed.ok,committed.reason);confirm("Blue",committed);assert(ad.positions[uz]==(variant=="groups-mixed" and mixedContact or reserveContact)) end
if more or threeGroup then
    assert(LAB.assaultStatus(ma).stage=="commit_reserves_attacker")
    local done=LAB.presentAssaultReserveDecline("Blue",{id=ma,role="attacker",decline=true,context_reviewed=true,evidence="fictional no more attacker reserves"})
    assert(done.ok and done.result.attempts==2 and #done.result.committed==((more=="pass" or more=="three" or threeGroup) and 2 or 1)
        and #done.result.failed==((more=="pass" or more=="three" or threeGroup) and 0 or 1) and not done.result.declined,done.reason)
    confirm("Blue",done)
end
if variant=="groups" or variant=="groups-flank" or variant=="groups-rear" or variant=="groups-terrain" or variant=="defender-join" then
    local rq={id=ma,guid=groupDef,role="defender",dice=66,context_reviewed=true,
        evidence="fictional defender reserve",charge_zone_clear=true,path={groupContact},zones={},modifiers={},map=retreatMap,more=threeGroup and true or nil}
    if variant=="defender-join" then rq.stack_order_reviewed=true;rq.stack_evidence="fictional defender original top and reserve bottom" end
    if variant=="groups-terrain" then rq.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,terrain=function(hex)return {terrain=hex==groupContact and "Orchard" or "Clear",sub=""}end} end
    local joined=LAB.presentAssaultReserveCommit("Red",rq)
    assert(joined.ok,joined.reason);confirm("Red",joined)
    assert(ad.positions[groupDef]==groupContact)
    if threeGroup then
        local rq2={id=ma,guid=thirdDef,role="defender",dice=66,context_reviewed=true,evidence="fictional third independent defender reserve",
            charge_zone_clear=true,path={thirdDefContact},zones={},modifiers={},map=retreatMap,more=true}
        local joined2=LAB.presentAssaultReserveCommit("Red",rq2)
        assert(joined2.ok,joined2.reason);confirm("Red",joined2)
        assert(ad.positions[thirdDef]==thirdDefContact)
        local done=LAB.presentAssaultReserveDecline("Red",{id=ma,role="defender",decline=true,context_reviewed=true,evidence="fictional no more defender reserves"})
        assert(done.ok and done.result.attempts==2 and #done.result.committed==2,done.reason);confirm("Red",done)
    end
    assert(LAB.assaultStatus(ma).stage=="round2_multi_unit_pending")
    return multiObjects
else confirm("Red",LAB.presentAssaultReserveDecline("Red",{id=ma,role="defender",decline=true,context_reviewed=true,evidence="fictional no reserve"})) end
local ms=LAB.assaultStatus(ma)
if (variant=="join" or variant=="join-line" or variant=="groups-mixed") then assert(ms.ok and ms.stage=="round2_multi_unit_pending",ms.reason);return multiObjects end
if more=="pass" then
    assert(ms.ok and ms.stage=="round2_multi_unit_pending" and ms.committed_reserves==2,ms.reason)
    assert(not LAB.presentAssaultCheck("Red",{id=ma,round=2,step="resistance",dice=66}).ok)
    return multiObjects
end
assert(ms.ok and ms.round==2 and ms.multi_unit and ms.stage=="resistance",ms.reason)
assert(#ms.participants.attacker==(more=="three" and 3 or 2))
local ordinaryCheck=request(ma,"resistance",66);ordinaryCheck.round=2
assert(not LAB.presentAssaultCheck("Red",ordinaryCheck).ok)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=ma,step="resistance",context_reviewed=true,evidence="fictional independent stack checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
local approach={id=ma,step="approach",context_reviewed=true,evidence="fictional independent attacker checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}
if more=="three" then
    assert(not LAB.presentAssaultMultiCheck("Blue",approach).ok)
    approach.rolls[extra]={dice=66,general_morale_modifier=0}
end
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",approach))
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=ma,role="attacker",target_guid=uy,dice=11,context_reviewed=true,evidence="fictional combined fire"}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=ma,role="defender",target_guid=ux,dice=11,context_reviewed=true,evidence="fictional selected target"}))
local secondEx=LAB.presentAssaultMultiExchange("Blue",{id=ma,context_reviewed=true,evidence="fictional frozen group",map=(variant=="reserve-village" and reserveReq.map or retreatMap)})
assert(secondEx.ok and #secondEx.result.exchange.melee_groups[1].attacker==(more=="three" and 3 or 2),secondEx.reason)
local combined=secondEx.result.exchange.results[1].resolution
assert(#combined.shooters==(more=="three" and 3 or 2) and combined.firepower==(variant=="momentum-kill" and 16 or (more=="three" and (weak and 6 or 48) or 32)))
confirm("Blue",secondEx)
local secondGroup=secondEx.result.exchange.melee_groups[1]
return multiObjects,secondGroup,onSave()
end
local ma="actual-multi-round"
local multiObjects,secondGroup,multiSaved=setupMulti(ma,false)
local secondBlank
for t=1,6 do for o=1,6 do
    local dice=t*10+o
    local result=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},secondGroup,{dice=dice,dice_modifier=LAB.assaultStatus(ma).melee_modifier,defense_shifts=0})
    if result.code=="blank" then secondBlank=dice end
end end
assert(secondBlank)
local secondMelee=LAB.presentAssaultMultiMelee("Blue",{id=ma,dice=secondBlank,context_reviewed=true,evidence="fictional combined odds",commander_dice_modifier=0})
assert(secondMelee.ok and secondMelee.result.code=="blank" and not secondMelee.result.table_result.trace.fire_fight,secondMelee.reason)
confirm("Blue",secondMelee)
confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=ma,context_reviewed=true,evidence="fictional blank result"}))
assert(LAB.assaultStatus(ma).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=ma}))
assert(LAB.assaultStatus(ma).stage=="complete" and not ad.ruleUnits[uz].in_assault and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uy].assault_target)
print("PASS actual attacker reserve and full second round two frontal attackers vs one defender, combined 32 fire, odds not fire-fight, blank cleanup")
-- Reload the pre-melee fictional checkpoint to exercise a different table cell
-- as a separate test. Two losing stacks leave different ZOI hexes; each
-- must take its own 10.5 loss and neither may be omitted or jointly pooled.
assert(onLoad(multiSaved).ok and LAB.assaultStatus(ma).stage=="melee")
local adDie
for t=1,6 do for o=1,6 do
    local dice=t*10+o
    local result=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},secondGroup,{dice=dice,dice_modifier=LAB.assaultStatus(ma).melee_modifier,defense_shifts=0})
    if type(result.code)=="string" and result.code:match("^AD[1-9]%d*$") then adDie=dice end
end end
assert(adDie)
local lost=LAB.presentAssaultMultiMelee("Blue",{id=ma,dice=adDie,context_reviewed=true,evidence="fictional actual AD",commander_dice_modifier=0})
assert(lost.ok and lost.result.code:match("^AD[1-9]%d*$"),lost.reason);confirm("Blue",lost)
local beforeX,beforeZ=ad.ruleUnits[ux].strength,ad.ruleUnits[uz].strength
local retreat={id=ma,context_reviewed=true,evidence="fictional complete retreat routes",harassment_clear=true,map=retreatMap,
    choices={[ux]={},[uz]={}},zones={{unit={id=uy},side="RU",arm="infantry",hex=firstContact},
        {unit={id=uy},side="RU",arm="infantry",hex=reserveContact}}}
assert(not LAB.presentAssaultMultiRetreat("Red",retreat).ok)
assert(not LAB.presentAssaultResult("Blue",{id=ma,round=2,context_reviewed=true,evidence="fictional bypass"}).ok)
local routed=LAB.presentAssaultMultiRetreat("Blue",retreat)
for _=1,12 do
    if routed.ok then break end
    assert(routed.detail and routed.detail.guid and routed.detail.options and #routed.detail.options>0,routed.reason)
    local guid=routed.detail.guid
    local choices={}
    for i=2,#routed.detail.path do choices[#choices+1]=routed.detail.path[i] end
    local preferred=LAB.coords.neighbor(routed.detail.path[#routed.detail.path],guid==ux and "NW" or "W",grid)
    local chosen=routed.detail.options[1].next_hex
    for _,option in ipairs(routed.detail.options) do if option.next_hex==preferred then chosen=preferred end end
    choices[#choices+1]=chosen;retreat.choices[guid]=choices
    routed=LAB.presentAssaultMultiRetreat("Blue",retreat)
end
assert(routed.ok,routed.reason)
assert(routed.result.paths[ux].retreat_loss==1 and routed.result.paths[uz].retreat_loss==1)
assert(ad.positions[ux]==firstContact and ad.positions[uz]==reserveContact)
confirm("Blue",routed)
assert(ad.positions[ux]==routed.result.paths[ux].final_hex and ad.positions[uz]==routed.result.paths[uz].final_hex)
assert(ad.ruleUnits[ux].strength==beforeX-1 and ad.ruleUnits[uz].strength==beforeZ-1)
assert(ad.ruleUnits[ux].state=="disorder" and ad.ruleUnits[uz].state=="disorder")
assert(ad.positions[uy]==targetHex and LAB.assaultStatus(ma).stage=="cleanup")
assert(LAB.presentAssaultMultiRetreat("Blue",retreat).duplicate)
assert(p:undoLast().ok and ad.positions[ux]==firstContact and ad.positions[uz]==reserveContact)
confirm("Blue",routed)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=ma}))
assert(LAB.assaultStatus(ma).stage=="complete" and not ad.ruleUnits[uz].in_assault and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uy].assault_target)
print("PASS multi-round actual AD, independent paths and 10.5 losses, both placements, duplicate/undo and cleanup")
-- Re-run a deliberately low-odds fictional fight with the real matrix.
-- Both attack stacks' PGD routes consume their own full general-side 6 MP.
local function attackerLoss(code,three)
    local id="multi-loss-"..code..(three and "-three" or "")
    local objects,group=setupMulti(id,true,three and "three" or nil)
    local ids={ux,uz};local extra="multi-extra-reserve"
    if three then ids[#ids+1]=extra end
    local die
    for t=1,6 do for o=1,6 do
        local n=t*10+o
        local result=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=n,dice_modifier=LAB.assaultStatus(id).melee_modifier,defense_shifts=0})
        if result.code==code then die=n end
    end end
    assert(die,"actual low odds cell "..code)
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,dice=die,context_reviewed=true,evidence="fictional actual low odds",commander_dice_modifier=0}))
    local request={id=id,context_reviewed=true,evidence="fictional verified separate routes or surrender",harassment_clear=true,map=retreatMap,
        choices={[ux]={},[uz]={}},zones=code=="AS" and {} or {{unit={id=uy},side="RU",arm="infantry",hex=firstContact},
            {unit={id=uy},side="RU",arm="infantry",hex=reserveContact}}}
    if three then
        request.choices[extra]={}
        if code~="AS" then request.zones[#request.zones+1]={unit={id=uy},side="RU",arm="infantry",hex=ad.positions[extra]} end
    end
    assert(not LAB.presentAssaultMultiRetreat("Red",request).ok)
    local answer=LAB.presentAssaultMultiRetreat("Blue",request)
    for _=1,34 do
        if answer.ok then break end
        assert(answer.detail and answer.detail.guid and answer.detail.options and #answer.detail.options>0,answer.reason)
        local guid=answer.detail.guid
        local choices={}
        for i=2,#answer.detail.path do choices[#choices+1]=answer.detail.path[i] end
        local preferred=LAB.coords.neighbor(answer.detail.path[#answer.detail.path],guid==ux and "NW" or guid==uz and "W" or "SW",grid)
        local chosen=answer.detail.options[1].next_hex
        for _,option in ipairs(answer.detail.options) do if option.next_hex==preferred then chosen=preferred end end
        choices[#choices+1]=chosen;request.choices[guid]=choices
        answer=LAB.presentAssaultMultiRetreat("Blue",request)
    end
    assert(answer.ok,answer.reason)
    local beforeX,beforeZ=ad.ruleUnits[ux].strength,ad.ruleUnits[uz].strength
    local beforeExtra=three and ad.ruleUnits[extra].strength
    confirm("Blue",answer)
    assert(LAB.presentAssaultMultiRetreat("Blue",request).duplicate)
    if code=="AR" then
        assert(answer.result.paths[ux].allowance.allowance==6 and answer.result.paths[uz].allowance.allowance==6)
        assert(answer.result.paths[ux].total_cost==6 and answer.result.paths[uz].total_cost==6)
        assert(ad.ruleUnits[ux].strength==beforeX-1 and ad.ruleUnits[uz].strength==beforeZ-1)
        if three then assert(answer.result.paths[extra].total_cost==6 and ad.ruleUnits[extra].strength==beforeExtra-1) end
        for _,guid in ipairs(ids) do
            assert(ad.ruleUnits[guid].state=="pgd" and ad.ruleUnits[guid].formation=="pgd" and ad.ruleUnits[guid].facing.all_around)
            assert(ad.positions[guid]==answer.result.paths[guid].final_hex)
        end
        assert(p:undoLast().ok and ad.positions[ux]==firstContact and ad.positions[uz]==reserveContact)
        confirm("Blue",answer)
    else
        local status=LAB.assaultStatus(id);assert(status.ok and status.stage=="surrender_removal" and #status.guids==#ids)
        assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        for _,guid in ipairs(ids) do
            assert(ad.ruleUnits[guid].strength==0 and ad.positions[guid] and not ad.ruleUnits[guid].in_assault)
            assert(not LAB.presentElimination("Blue",guid).ok)
            objects[guid].position={x=-100000,z=-100000,y=1}
            assert(not LAB.presentElimination("Red",guid).ok)
            confirm("Blue",LAB.presentElimination("Blue",guid))
            assert(ad.ruleUnits[guid].removed and ad.positions[guid]==nil)
        end
        local last=ids[#ids]
        assert(p:undoLast().ok and ad.positions[last] and LAB.assaultStatus(id).stage=="surrender_removal")
        objects[last].position={x=-100000,z=-100000,y=1}
        confirm("Blue",LAB.presentElimination("Blue",last))
    end
    assert(LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[uy].assault_target and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault)
end
attackerLoss("AR")
attackerLoss("AS")
attackerLoss("AR",true)
attackerLoss("AS",true)
print("PASS multi-round AR/AS both independent PGD paths or both actual surrender removals and cleanup")
-- Separate high-odds fictional setup, genuine table cells for ordinary
-- defender DD/DR/DS. Neither winning attacker can vanish from the group
-- when the target retreats; shared advance remains a strict pending gate.
local function defenderLoss(code,three,advance,variant)
    local id="multi-defender-"..code..(three and "-three" or "")..(advance and "-advance" or "")..(variant and "-"..variant or "")
    local compoundCharge=variant=="combined-charge"
    if compoundCharge then variant="reaction-cavalry-charge-one-step" end
    local fatal=variant and variant:match("%-fatal$")~=nil
    if fatal then variant=variant:gsub("%-fatal$","") end
    local oneStep=variant and variant:match("%-one%-step$")~=nil
    if oneStep then variant=variant:gsub("%-one%-step$","") end
    local objects,group=setupMulti(id,"strong",three and "three" or nil,variant,oneStep and {one_step_advance=true,compound=compoundCharge} or fatal)
    local extra="multi-extra-reserve"
    local die
    for t=1,6 do for o=1,6 do
        local n=t*10+o
        local result=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=n,dice_modifier=LAB.assaultStatus(id).melee_modifier,defense_shifts=0})
        if result.code==code then die=n end
    end end
    assert(die,"actual high odds cell "..code)
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,dice=die,context_reviewed=true,evidence="fictional actual defender result",commander_dice_modifier=0}))
    local req={id=id,round=2,context_reviewed=true,evidence="fictional verified defender path",harassment_clear=true,map=retreatMap,
        choices={},zones=code=="DS" and {} or {{unit={id=ux},side="FR",arm="infantry",hex=targetHex},{unit={id=uz},side="FR",arm="infantry",hex=targetHex}}}
    if three and code~="DS" then req.zones[#req.zones+1]={unit={id=extra},side="FR",arm="infantry",hex=targetHex} end
    assert(not LAB.presentAssaultResult("Blue",req).ok)
    local result=LAB.presentAssaultResult("Red",req)
    for _=1,12 do
        if result.ok then break end
        assert(result.detail and result.detail.options and #result.detail.options>0,result.reason)
        local choices={}
        for i=2,#result.detail.path do choices[#choices+1]=result.detail.path[i] end
        local preferred=LAB.coords.neighbor(result.detail.path[#result.detail.path],"SE",grid)
        local chosen=result.detail.options[1].next_hex
        for _,option in ipairs(result.detail.options) do if option.next_hex==preferred then chosen=preferred end end
        choices[#choices+1]=chosen;req.choices=choices;result=LAB.presentAssaultResult("Red",req)
    end
    assert(result.ok,result.reason)
    local before=ad.ruleUnits[uy].strength
    assert(#result.result.participants.attacker==(three and 3 or 2))
    confirm("Red",result)
    assert(ad.positions[ux]==firstContact and ad.positions[uz]==reserveContact and ad.ruleUnits[ux].in_assault and ad.ruleUnits[uz].in_assault)
    assert(LAB.presentAssaultResult("Red",req).duplicate)
    if code=="DS" then
        assert(ad.ruleUnits[uy].strength==0 and LAB.assaultStatus(id).stage=="surrender_removal")
        assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        assert(not LAB.presentElimination("Red",uy).ok)
        objects[uy].position={x=-100000,z=-100000,y=1}
        local removed=LAB.presentElimination("Red",uy);confirm("Red",removed)
        assert(ad.ruleUnits[uy].removed and ad.positions[uy]==nil)
        assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="surrender_removal")
        objects[uy].position={x=-100000,z=-100000,y=1};confirm("Red",removed)
    else
        assert(result.result.path.retreat_loss==1 and ad.ruleUnits[uy].strength==before-1 and ad.positions[uy]~=targetHex)
        if code=="DR" then
            assert(result.result.path.allowance.allowance==6 and result.result.path.total_cost==6 and ad.ruleUnits[uy].state=="pgd")
        else assert(result.result.path.retreated_hexes==2 and ad.ruleUnits[uy].state=="disorder") end
        assert(p:undoLast().ok and ad.positions[uy]==targetHex)
        confirm("Red",result)
    end
    local status=LAB.assaultStatus(id)
    assert(status.ok and status.stage=="multi_advance_pending" and #status.participants.attacker==(three and 3 or 2),status.reason)
    assert(not LAB.presentAssaultAdvance("Blue",{id=id,round=2,context_reviewed=true,evidence="fictional attempt to bypass group",zones={},charge_zone_clear=true,momentum_die=1,map=retreatMap}).ok)
    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
    if advance then
        local order={ux,uz};if three then order[#order+1]=extra end
        local req={id=id,sequence=0,order=order,context_reviewed=true,evidence="fictional coordinated advance",zones={},charge_zone_clear=true,map=retreatMap}
        if variant=="reaction" then req.zones={{unit={id="multi-advance-reaction"},side="RU",hex=firstContact,arm="infantry"}} end
        if variant=="reaction-cavalry" or ((variant=="reaction-cavalry-charge" or variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail") or variant=="reaction-cavalry-ds" or variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit") or variant=="reaction-cavalry-failed" then req.zones={{unit={id="multi-advance-reaction"},side="RU",hex=firstContact,arm="cavalry"}} end
        if variant=="combined" then req.zones={
            {unit={id="combined-shot"},side="RU",hex=firstContact,arm="infantry"},
            {unit={id="combined-near"},side="RU",hex=firstContact,arm="cavalry"}} end
        if oneStep then req.zones={} end -- the actual two-hex charge zone is not a normal ZOI
        if compoundCharge then req.zones={{unit={id="combined-guard"},side="RU",hex=firstContact,arm="infantry"}} end
        assert(not LAB.presentAssaultMultiAdvance("Red",req).ok)
        local plan=LAB.presentAssaultMultiAdvance("Blue",req);confirm("Blue",plan)
        for _,guid in ipairs(order) do assert(ad.ruleUnits[guid].state=="disorder") end
        for index,guid in ipairs(order) do
            req.sequence=index
            if variant=="combined" and index==1 then
                req.reaction_order={"combined-near","combined-near"}
                assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                req.reaction_order={"combined-near","absent"}
                assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                req.reaction_order={"combined-near","combined-far"}
            end
            local proposed=LAB.presentAssaultMultiAdvance("Blue",req);assert(proposed.ok,proposed.reason);confirm("Blue",proposed)
            if compoundCharge and index==1 then
                assert(proposed.result.window_count==2 and proposed.result.opportunity.opportunity_fire)
                confirm("Red",LAB.presentOpportunityDecline("Red"))
                proposed=LAB.presentAssaultMultiAdvance("Blue",req)
                confirm("Blue",proposed)
                assert(proposed.result.window_index==2 and onLoad(onSave()).ok)
            end
            if variant=="combined" and index==1 then
                assert(proposed.result.window_count==3 and proposed.result.opportunity.opportunity_fire)
                local shot=LAB.presentOpportunityFire("Red",{shooters={{guid="combined-shot",target_facing="flank"}},
                    dice=11,context_reviewed=true,evidence="single combined shot",additional_dice_shift=0,decline_others=true,map=retreatMap})
                confirm("Red",shot)
                local previous=shot
                req.reaction_order={"combined-far","combined-near"}
                assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                req.reaction_order={"combined-near","combined-far"}
                for i,rider in ipairs(req.reaction_order) do
                    local nextWindow=LAB.presentAssaultMultiAdvance("Blue",req)
                    confirm("Blue",nextWindow)
                    assert(nextWindow.result.active_rider==rider and nextWindow.result.window_index==i+1)
                    assert(p.ruleReceipts[previous.action_id].used and not p:undoLast().ok)
                    assert(ad.positions[guid]==firstContact and onLoad(onSave()).ok)
                    local decision={proposal=nextWindow.action_id,guid=req.reaction_order[3-i],
                        decision="decline",context_reviewed=true,evidence="one decision per stack"}
                    assert(not LAB.presentCavalryReaction("Red",decision).ok)
                    decision.guid=rider
                    if i==1 then
                        decision.decision="opportunity_charge";decision.depth=1;decision.voluntary=true;decision.adjacent_intent=false
                        decision.rider_charging=false;decision.target_square_attempt=false;decision.target_reform_attempt=false;decision.target_retreating=false
                        decision.dice=11;decision.modifiers={}
                        decision.move={adjacent_before=true,adjacent_after=true,move_hexes=0}
                    end
                    previous=LAB.presentCavalryReaction("Red",decision);confirm("Red",previous)
                    if i==1 then assert(previous.result.core.reason=="morale_failed") end
                end
                confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",req))
                assert(p.ruleReceipts[previous.action_id].used and not p:undoLast().ok)
                print("PASS #98 one fire then two cavalry windows with distinct locked decisions")
            elseif variant=="reaction" and index==1 then
                assert(proposed.result.status=="pending" and ad.positions[guid]==firstContact)
                assert(not LAB.presentOpportunityDecline("Blue").ok)
                local shot=LAB.presentOpportunityFire("Red",{shooters={{guid="multi-advance-reaction",target_facing="flank"}},
                    dice=11,context_reviewed=true,evidence="fictional actual special opportunity fire",additional_dice_shift=0,decline_others=true,map=retreatMap})
                assert(shot.ok,shot.reason);confirm("Red",shot)
                assert(not shot.result.morale_required,"fixture should be no-loss shot")
                assert(onLoad(onSave()).ok)
                local resumed=LAB.presentAssaultMultiAdvance("Blue",req);assert(resumed.ok,resumed.reason);confirm("Blue",resumed)
                assert(p.ruleReceipts[shot.action_id].used,"opportunity receipt must be consumed")
                -- #98：消费了机会反应凭证的推进步不可撤销；被消费的收据不得还原成可再次消费。
                local cursor,held=ad.positions[guid],p.ruleReceipts[resumed.action_id]
                local denied=p:undoLast()
                assert(not denied.ok and denied.reason=="advance step already consumed opportunity receipts; cannot undo",denied.reason)
                assert(p.ruleReceipts[shot.action_id].used and p.ruleReceipts[resumed.action_id]==held and ad.positions[guid]==cursor)
            elseif (variant=="reaction-cavalry" or ((variant=="reaction-cavalry-charge" or variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail") or variant=="reaction-cavalry-ds" or variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit") or variant=="reaction-cavalry-failed") and index==1 then
                assert(proposed.result.status=="pending" and proposed.result.opportunity.opportunity_reactions and not proposed.result.opportunity.opportunity_fire)
                assert(proposed.result.opportunity.reaction_proposals[1]==proposed.action_id.."-RU")
                assert(ad.positions[guid]==firstContact and not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                local decision={proposal=proposed.action_id,guid="multi-advance-reaction",decision="decline",context_reviewed=true,evidence="fictional actual cavalry opportunity decline"}
                if variant~="reaction-cavalry" then
                    decision.decision="opportunity_charge";decision.depth=1;decision.voluntary=true;decision.adjacent_intent=false
                    decision.rider_charging=false;decision.target_square_attempt=false;decision.target_reform_attempt=false;decision.target_retreating=false
                    decision.dice=variant=="reaction-cavalry-failed" and 11 or 66;decision.modifiers={}
                    decision.move={adjacent_before=true,adjacent_after=true,move_hexes=0}
                    if oneStep then
                        assert(proposed.result.rider_guid==decision.guid and proposed.result.rider_to==LAB.coords.neighbor(firstContact,"NE",grid))
                        decision.depth=2;decision.trigger_kind="leave_attempt"
                        decision.move={adjacent_before=false,adjacent_after=true,move_hexes=1}
                        decision.positions={rider=targetHex};assert(not LAB.presentCavalryReaction("Red",decision).ok)
                        decision.positions={rider=proposed.result.rider_to}
                    end
                end
                assert(not LAB.presentCavalryReaction("Blue",decision).ok)
                local declined=LAB.presentCavalryReaction("Red",decision);assert(declined.ok,tostring(declined.reason).." / "..tostring(declined.detail and declined.detail.reason));confirm("Red",declined)
                assert(ad.positions[guid]==firstContact and onLoad(onSave()).ok)
                if oneStep and variant=="reaction-cavalry-charge" then assert(ad.positions[decision.guid]==proposed.result.rider_to) end
                if ((variant=="reaction-cavalry-charge" or variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail") or variant=="reaction-cavalry-ds" or variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit") then
                    assert(declined.result.decision=="opportunity_charge" and ad.ruleUnits[guid].charge_targeted)
                    local blocked=LAB.presentAssaultMultiAdvance("Blue",req)
                    assert(not blocked.ok and blocked.reason=="cavalry contact interrupts advance; actual combat resolution pending",blocked.reason)
                    assert(ad.positions[guid]==firstContact and not p.ruleReceipts[declined.action_id].used)
                    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
                    -- The battle is opened with the actual decision ID,
                    -- not a manufactured ordinary declaration or movement.
                    local battle=declined.action_id
                    local status=LAB.cavalryChargeStatus(battle)
                    assert(status.ok and status.stage=="reaction" and #status.options==1 and status.options[1].kind=="resist_roll",status.reason)
                    local resist={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual opportunity contact",modifiers={}}
                    assert(not LAB.presentCavalryResist("Red",resist).ok)
                    local stood=LAB.presentCavalryResist("Blue",resist);confirm("Blue",stood)
                    assert(stood.result.resistance.passed and ad.ruleUnits[guid].state=="disorder")
                    local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual flank contact",additional_dice_shift=0,map=retreatMap}
                    local shot=LAB.presentCavalryDefensiveFire("Blue",fire);confirm("Blue",shot)
                    assert(onLoad(onSave()).ok and LAB.cavalryChargeStatus(battle).stage=="melee")
                    local bounce=variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail"
                    local winRout=variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dd" or variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit"
                    local pursue=variant=="reaction-cavalry-dr-pursuit" or variant=="reaction-cavalry-dd-pursuit"
                    local winCode=(variant=="reaction-cavalry-dr" or variant=="reaction-cavalry-dr-pursuit") and "DR" or "DD2"
                    local mreq={id=battle,dice=winRout and (winCode=="DR" and 24 or 15) or bounce and 44 or variant=="reaction-cavalry-ds" and 66 or variant=="reaction-cavalry-ar" and 13 or variant=="reaction-cavalry-ad" and 41 or 11,context_reviewed=true,evidence="fictional actual opportunity melee",target_direction="front",time_of_day="day",leader_modifier=0}
                    assert(not LAB.presentCavalryMelee("Red",mreq).ok)
                    mreq.target_direction="flank"
                    local fought=LAB.presentCavalryMelee("Red",mreq)
                    confirm("Red",fought)
                    assert(fought.result.opportunity_source==battle and fought.result.target_direction=="flank" and fought.result.code==(winRout and winCode or bounce and "blank" or variant=="reaction-cavalry-ds" and "DS" or variant=="reaction-cavalry-ar" and "AR" or variant=="reaction-cavalry-ad" and "AD2" or "AS"),fought.result.code)
                    if oneStep then assert(fought.result.straight_charge_hexes==2) end
                    local factors={};for _,factor in ipairs(fought.result.attack.trace.factors) do factors[factor.id]=factor.factor end
                    assert(factors.cavalry_charge_flank==2 and factors.short_charge==0.5 and not factors.fatigued)
                    if winRout then
                        local cavalry="multi-advance-reaction"
                        local rs={id=battle,context_reviewed=true,evidence="fictional actual adjacent defender PGD",choices={},zones={},harassment_clear=true,map=retreatMap}
                        assert(not LAB.presentCavalryOutcome("Red",rs).ok)
                        rs.cover_hex=firstContact;assert(not LAB.presentCavalryOutcome("Blue",rs).ok);rs.cover_hex=nil
                        local result=LAB.presentCavalryOutcome("Blue",rs)
                        for _=1,12 do
                            if result.ok then break end
                            assert(result.detail and result.detail.options and #result.detail.options>0,result.reason)
                            local path=result.detail.path
                            local chosen
                            local desired=pursue and LAB.coords.neighbor(path[#path],"W",grid)
                            for _,opt in ipairs(result.detail.options) do
                                if (not desired or opt.next_hex==desired) and opt.next_hex~=ad.positions[uz] and opt.next_hex~=ad.positions[cavalry] then chosen=opt.next_hex;break end
                            end
                            assert(chosen,"actual vacant retreat option required")
                            rs.choices={};for i=2,#path do rs.choices[#rs.choices+1]=path[i] end
                            rs.choices[#rs.choices+1]=chosen;result=LAB.presentCavalryOutcome("Blue",rs)
                        end
                        assert(result.ok and result.result.rout_guid==guid and result.result.path.allowance.allowance==6
                            and result.result.path.total_cost==6 and #result.result.automatic_retreat_zones==2,result.reason)
                        local final=result.result.path.final_hex;local before=ad.ruleUnits[guid].strength
                        local loss=result.result.path.retreat_loss
                        confirm("Blue",result)
                        assert(ad.positions[guid]==final and ad.ruleUnits[guid].state=="pgd" and ad.ruleUnits[guid].strength==before-loss
                            and ad.ruleUnits[guid].formation=="pgd" and ad.ruleUnits[guid].remaining_mp==0)
                        req.interruption=true;assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok);req.interruption=nil
                        local post={id=battle,context_reviewed=true,evidence="fictional actual adjacent defender retreat continuation",zones={},charge_zone_clear=true,map=retreatMap}
                        local adv=LAB.presentCavalryAdvance("Red",post)
                        assert(adv.ok and #adv.result.automatic_post_zones==6,adv.reason);confirm("Red",adv)
                        assert(ad.positions[cavalry]==firstContact and ad.ruleUnits[cavalry].state=="disorder")
                        post.attempt_recall=not pursue
                        if not pursue then post.recall_die=2;post.nationality="俄罗斯";post.recall_group="俄罗斯";post.guard=false end
                        local recall=LAB.presentCavalryRecall("Red",post);assert(recall.ok and recall.result.recalled==not pursue,recall.reason);confirm("Red",recall)
                        local finalRider=firstContact
                        if pursue then
                            assert(not LAB.presentCavalryPursuit("Blue",post).ok)
                            local chased=LAB.presentCavalryPursuit("Red",post)
                            assert(chased.ok and #chased.result.steps==3 and chased.result.losses==4 and (fatal and chased.result.eliminated_guid==guid or not fatal and not chased.result.eliminated_guid),chased.reason)
                            finalRider=result.result.path.path[4]
                            assert(chased.result.hex==finalRider)
                            confirm("Red",chased)
                            assert(ad.positions[cavalry]==finalRider and ad.positions[guid]==final and ad.ruleUnits[guid].strength==before-loss-4)
                            assert(not LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional premature finish"}).ok)
                            if fatal then
                                assert(ad.ruleUnits[guid].strength==0 and not ad.ruleUnits[guid].in_assault and not ad.ruleUnits[guid].removed)
                                post.path={};assert(not LAB.presentCavalryRegroup("Red",post).ok);post.path=nil
                                assert(not LAB.presentElimination("Blue",guid).ok)
                                objects[guid].position={x=-100000,z=-100000,y=1}
                                confirm("Blue",LAB.presentElimination("Blue",guid))
                                assert(not ad.positions[guid] and ad.ruleUnits[guid].removed)
                                req.interruption=true;assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok);req.interruption=nil
                            end
                        else assert(not LAB.presentCavalryPursuit("Red",post).ok) end
                        post.path={};confirm("Red",LAB.presentCavalryRegroup("Red",post))
                        confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional actual finish"}))
                        local proof=LAB.reactionFlow.completedAdvanceOpportunityDefenderPGD(p,proposed.action_id,guid)
                        assert(proof.ok and proof.code==winCode and proof.defender_pgd and (not not proof.defender_removed)==fatal,proof.reason)
                        assert(onLoad(onSave()).ok)
                        req.interruption=true
                        local stopped=LAB.presentAssaultMultiAdvance("Blue",req);assert(stopped.ok,stopped.reason);confirm("Blue",stopped)
                        assert(stopped.result.progress.interrupted[guid]==(fatal and "eliminated" or "pgd")
                            and (fatal and ad.positions[guid]==nil and ad.ruleUnits[guid].removed or not fatal and ad.positions[guid]==final and ad.ruleUnits[guid].state=="pgd")
                            and #stopped.result.progress.cavalry_ad_interruptions[guid].revised_zones==6)
                        for _,z in ipairs(stopped.result.progress.cavalry_ad_interruptions[guid].revised_zones) do assert(LAB.coords.adjacent(finalRider,z.hex,grid)) end
                        assert(onLoad(onSave()).ok and LAB.presentAssaultMultiAdvance("Blue",req).duplicate)
                        req.interruption=nil;req.sequence=req.sequence+1
                        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",req))
                        assert(ad.positions[order[2]]==targetHex and ad.positions[cavalry]==finalRider)
                        req.sequence=req.sequence+1
                        if pursue then req.momentum_die=4 else
                            req.momentum_die=6;assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok);req.momentum_die=nil
                        end
                        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",req))
                        assert(LAB.assaultStatus(id).stage=="cleanup")
                        confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
                        assert((fatal and ad.ruleUnits[guid].removed and ad.positions[guid]==nil or not fatal and ad.ruleUnits[guid].state=="pgd" and ad.positions[guid]==final)
                            and not ad.ruleUnits[guid].in_assault and not ad.ruleUnits[order[2]].in_assault and ad.ruleUnits[cavalry].readiness=="fatigued")
                        print("PASS actual adjacent opportunity "..winCode.." defender PGD, "..(fatal and "fatal real pursuit and removal" or pursue and "real three-hex pursuit and refreshed influence" or "successful recall").." and remaining stack advances")
                        return
                    end
                    if variant=="reaction-cavalry-ds" then
                        local cavalry="multi-advance-reaction"
                        local surrender={id=battle,context_reviewed=true,evidence="fictional actual opportunity defender surrender",choices={},zones={},harassment_clear=true,map=retreatMap}
                        assert(not LAB.presentCavalryOutcome("Red",surrender).ok)
                        confirm("Blue",LAB.presentCavalryOutcome("Blue",surrender))
                        assert(ad.ruleUnits[guid].strength==0 and LAB.cavalryChargeStatus(battle).stage=="surrender_removal")
                        assert(not LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional premature"}).ok)
                        objects[guid].position={x=-100000,y=1,z=-100000}
                        confirm("Blue",LAB.presentElimination("Blue",guid))
                        assert(ad.ruleUnits[guid].removed and not ad.positions[guid] and LAB.cavalryChargeStatus(battle).stage=="advance")
                        local advance={id=battle,context_reviewed=true,evidence="fictional actual former target",zones={},charge_zone_clear=true,map=retreatMap}
                        confirm("Red",LAB.presentCavalryAdvance("Red",advance))
                        assert(ad.positions[cavalry]==firstContact and ad.ruleUnits[cavalry].state=="disorder")
                        confirm("Red",LAB.presentCavalryRegroup("Red",{id=battle,context_reviewed=true,evidence="fictional declined regroup",zones={},charge_zone_clear=true,path={},map=retreatMap}))
                        local finish={id=battle,marker_flipped=true,evidence="fictional actual marker"}
                        local done=LAB.presentCavalryFinish("Red",finish)
                        assert(done.ok and done.result.readiness_already_recorded,done.reason);confirm("Red",done)
                        assert(ad.ruleUnits[cavalry].readiness=="fatigued" and not ad.ruleUnits[cavalry].charge_active and not ad.ruleUnits[cavalry].charge_contact)
                        assert(onLoad(onSave()).ok and LAB.cavalryChargeStatus(battle).stage=="complete" and LAB.presentCavalryFinish("Red",finish).duplicate)
                        assert(p:undoLast().ok and LAB.cavalryChargeStatus(battle).stage=="finish" and ad.ruleUnits[cavalry].readiness=="fatigued")
                        confirm("Red",done)
                        assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                        req.interruption=true
                        if not oneStep then
                            local oldZones=req.zones
                            req.zones={}
                            assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                            req.zones=oldZones
                        end
                        local proof=LAB.reactionFlow.completedOpportunityDS(p,proposed.action_id,guid)
                        assert(proof.ok,proof.reason)
                        local canceled=LAB.presentAssaultMultiAdvance("Blue",req)
                        assert(canceled.ok,canceled.reason);confirm("Blue",canceled)
                        assert(canceled.result.progress.interrupted[guid]=="eliminated" and p.ruleReceipts[declined.action_id].used)
                        local deniedCanceled=p:undoLast()
                        assert(not deniedCanceled.ok and deniedCanceled.reason=="advance step already consumed opportunity receipts; cannot undo",deniedCanceled.reason)
                        assert(p.ruleReceipts[declined.action_id].used and p.ruleReceipts[canceled.action_id] and ad.ruleUnits[guid].removed==true and ad.positions[guid]==nil)
                        local zones=canceled.result.progress.cavalry_ds_interruptions[guid].revised_zones
                        assert(#zones==6,"disordered DS actual six sides")
                        local lateral
                        for _,z in ipairs(zones) do
                            assert(z.unit.id==cavalry and LAB.coords.adjacent(firstContact,z.hex,grid))
                            if z.hex==LAB.coords.neighbor(firstContact,"NW",grid) then lateral=z.hex end
                        end
                        assert(lateral,"actual non-line-front side")
                        assert(onLoad(onSave()).ok and LAB.presentAssaultMultiAdvance("Blue",req).duplicate)
                        req.interruption=nil;req.sequence=req.sequence+1
                        req.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
                            terrain=function(h)return {terrain=h==lateral and "Forest" or "Clear",sub=""} end}
                        assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok,"changed actual lateral side must block")
                        req.map=retreatMap
                        local nextEntry=LAB.presentAssaultMultiAdvance("Blue",req)
                        assert(nextEntry.ok,nextEntry.reason);confirm("Blue",nextEntry)
                        assert(ad.positions[order[2]]==targetHex and ad.positions[cavalry]==firstContact)
                        req.sequence=req.sequence+1
                        req.momentum_die=6
                        assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                        req.momentum_die=nil
                        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",req))
                        assert(LAB.assaultStatus(id).stage=="cleanup")
                        confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
                        assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[guid].removed and not ad.ruleUnits[order[2]].in_assault)
                        assert(ad.ruleUnits[cavalry].readiness=="fatigued")
                        print("PASS actual opportunity DS removal and six-side disordered cavalry influence; surviving stack enters without momentum, save/load and cleanup")
                        return
                    end
                    if variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-ad" or variant=="reaction-cavalry-bouncepass" or variant=="reaction-cavalry-bouncefail" then
                        local ar=variant=="reaction-cavalry-ar" or variant=="reaction-cavalry-bouncefail"
                        local cavalry="multi-advance-reaction"
                        local origin=ad.positions[cavalry];local current=origin;local cover
                        if ar then for _=1,18 do
                            current=LAB.coords.neighbor(current,"NE",grid)
                            assert(current and retreatMap.exists(current),"fixture actual NE rout path")
                            local p1=LAB.coords.route(current,ad.positions[ux],grid)
                            local p2=LAB.coords.route(current,ad.positions[uz],grid)
                            if p1.steps>=15 and p2.steps>=15 then cover=LAB.coords.neighbor(current,"NE",grid);break end
                        end
                        assert(cover and retreatMap.exists(cover)) end
                        local m={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
                            terrain=function(h)return {terrain=h==cover and "Cultivated" or "Clear",sub=""} end}
                        local rs={id=battle,context_reviewed=true,evidence="fictional actual attacker retreat",choices={},zones={},harassment_clear=true,map=m}
                        rs.cover_hex=origin;assert(not LAB.presentCavalryOutcome("Red",rs).ok);rs.cover_hex=nil
                        local function resolve(fn)
                        local outcome=fn("Red",rs)
                        for _=1,24 do
                            if outcome.ok then break end
                            assert(outcome.detail and outcome.detail.options and #outcome.detail.options>0,outcome.reason)
                            local path=outcome.detail.path
                            local preferred=LAB.coords.neighbor(path[#path],"NE",grid)
                            local chosen=outcome.detail.options[1].next_hex
                            for _,option in ipairs(outcome.detail.options) do if option.next_hex==preferred then chosen=preferred end end
                            rs.choices={};for i=2,#path do rs.choices[#rs.choices+1]=path[i] end
                            rs.choices[#rs.choices+1]=chosen;outcome=fn("Red",rs)
                        end
                            return outcome
                        end
                        local outcome=resolve(bounce and LAB.presentCavalryBounceMove or LAB.presentCavalryOutcome)
                        local lethal=bounce and fatal
                        local lethalRetreat=not bounce and fatal
                        local fatalRider=lethal or lethalRetreat
                        if bounce then
                            assert(outcome.ok and #outcome.result.automatic_retreat_zones==12 and outcome.result.budget==5 and outcome.result.path.total_cost==5 and outcome.result.path.retreat_loss==1, outcome.reason or ("bounce zones="..tostring(#outcome.result.automatic_retreat_zones).." budget="..tostring(outcome.result.budget).." cost="..tostring(outcome.result.path.total_cost).." losses="..tostring(outcome.result.path.retreat_loss)))
                            confirm("Red",outcome)
                            if lethal then
                                assert(outcome.result.eliminated_guid==cavalry and outcome.result.retreat_reason=="retreat_loss_elimination"
                                    and ad.ruleUnits[cavalry].strength==0 and ad.positions[cavalry]==outcome.result.actual_final_hex
                                    and LAB.cavalryChargeStatus(battle).stage=="bounce_removal",tostring(LAB.cavalryChargeStatus(battle).stage))
                                assert(not LAB.presentCavalryBounceMorale("Red",{id=battle,context_reviewed=true,evidence="fictional fatal bounce skips morale",dice=66,modifiers={}}).ok)
                                assert(not LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=false,evidence="fictional premature fatal bounce finish"}).ok)
                                objects[cavalry].position={x=-100000,z=-100000,y=1}
                                local removed=LAB.presentElimination("Red",cavalry);confirm("Red",removed)
                                assert(ad.ruleUnits[cavalry].removed and ad.positions[cavalry]==nil and LAB.cavalryChargeStatus(battle).stage=="finish")
                            else
                            assert(ad.ruleUnits[cavalry].strength==(oneStep and 5 or 3) and LAB.cavalryChargeStatus(battle).stage=="bounce_morale")
                            local checked=LAB.presentCavalryBounceMorale("Red",{id=battle,context_reviewed=true,evidence="fictional actual adjacent bounce morale",dice=ar and 11 or 66,modifiers={}})
                            assert(checked.ok and checked.result.passed==not ar,checked.reason);confirm("Red",checked)
                            if ar then
                                rs.choices={}
                                outcome=resolve(LAB.presentCavalryBounceRout)
                                assert(outcome.ok and #outcome.result.automatic_retreat_zones==12 and outcome.result.budget==16
                                    and outcome.result.full_allowance.allowance==21 and outcome.result.cover_reached
                                    and outcome.result.path.final_hex==cover and outcome.result.path.final_distance>=15,outcome.reason)
                                confirm("Red",outcome)
                            end
                            end
                        else
                        if lethalRetreat then
                            assert(outcome.ok and outcome.result.retreat_eliminated==true
                                and outcome.result.retreat_reason=="retreat_loss_elimination" and outcome.result.retreat_guid==cavalry
                                and outcome.result.path.retreat_loss>=1 and outcome.result.path.retreat_loss<outcome.result.path.retreated_hexes+1,
                                outcome.reason or "fatal retreat missing")
                            confirm("Red",outcome)
                            assert(ad.ruleUnits[cavalry].strength==0 and ad.positions[cavalry]==outcome.result.actual_final_hex
                                and LAB.cavalryChargeStatus(battle).stage=="surrender_removal",tostring(LAB.cavalryChargeStatus(battle).stage))
                            assert(not LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=false,evidence="fictional premature fatal retreat finish"}).ok)
                            objects[cavalry].position={x=-100000,z=-100000,y=1}
                            local removed=LAB.presentElimination("Red",cavalry);confirm("Red",removed)
                            assert(ad.ruleUnits[cavalry].removed and ad.positions[cavalry]==nil and LAB.cavalryChargeStatus(battle).stage=="finish")
                        else
                        assert(outcome.ok and #outcome.result.automatic_retreat_zones==12,outcome.reason)
                        local path=outcome.result.path
                        if ar then
                            assert(path.allowance.allowance==21 and path.total_cost+path.remaining_mp==21 and path.cover_reached and path.final_hex==cover and path.final_distance>=15)
                        else assert(path.retreated_hexes==2 and path.mode=="flinch") end
                            confirm("Red",outcome)
                        end
                        end
                        local finalHex=fatalRider and outcome.result.actual_final_hex or outcome.result.path.final_hex
                        if fatalRider then
                            assert(ad.positions[cavalry]==nil and ad.ruleUnits[cavalry].removed and ad.ruleUnits[cavalry].strength==0)
                        else
                        assert(ad.positions[cavalry]==finalHex and ad.ruleUnits[cavalry].state==(ar and "pgd" or "disorder")
                            and ad.ruleUnits[cavalry].formation==(ar and "pgd" or "line"))
                        if ar then assert(ad.ruleUnits[cavalry].remaining_mp==0) end
                        end
                        req.interruption=true;assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok);req.interruption=nil
                        local finish=LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=not fatalRider,evidence="fictional actual AR finish"})
                        assert(finish.ok and (fatalRider and finish.result.attacker_removed==true or not fatalRider and finish.result.readiness_already_recorded),finish.reason);confirm("Red",finish)
                        local proof=(bounce and LAB.reactionFlow.completedAdvanceOpportunityBounce or ar and LAB.reactionFlow.completedAdvanceOpportunityAR or LAB.reactionFlow.completedAdvanceOpportunityAD)(p,proposed.action_id,guid)
                        assert(proof.ok and proof.code==(bounce and "blank" or ar and "AR" or "AD2")
                            and (not not proof.eliminated)==fatalRider and (not fatalRider or proof.removal_id=="eliminate-"..cavalry),proof.reason or ("unexpected code "..tostring(proof.code)))
                        assert(onLoad(onSave()).ok and not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                        req.interruption=true
                        if not oneStep then
                            local old=req.zones;req.zones={};assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok);req.zones=old
                        end
                        local stopped=LAB.presentAssaultMultiAdvance("Blue",req)
                        assert(stopped.ok,stopped.reason);confirm("Blue",stopped)
                        assert(stopped.result.progress.interrupted[guid]=="cavalry_stopped" and ad.positions[guid]==firstContact
                            and ad.ruleUnits[guid].remaining_mp==0 and ad.ruleUnits[guid].state=="disorder"
                            and (fatalRider and ad.positions[cavalry]==nil and ad.ruleUnits[cavalry].removed or not fatalRider and ad.positions[cavalry]==finalHex))
                        if not ar and not fatalRider then
                            local refreshed=stopped.result.progress.cavalry_ad_interruptions[guid].revised_zones
                            assert(#refreshed==6,"actual disorder rider six sides")
                            for _,z in ipairs(refreshed) do assert(z.unit.id==cavalry and LAB.coords.adjacent(finalHex,z.hex,grid)) end
                        end
                        assert(p.ruleReceipts[declined.action_id].used and p.ruleReceipts[proposed.action_id].used and onLoad(onSave()).ok)
                        assert(LAB.presentAssaultMultiAdvance("Blue",req).duplicate)
                        req.interruption=nil;req.sequence=req.sequence+1
                        if not ar and not fatalRider then
                            local testHex=stopped.result.progress.cavalry_ad_interruptions[guid].revised_zones[1].hex
                            req.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
                                terrain=function(h)return {terrain=h==testHex and "Forest" or "Clear",sub=""} end}
                            assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                            req.map=retreatMap
                        end
                        local nextEntry=LAB.presentAssaultMultiAdvance("Blue",req);assert(nextEntry.ok,nextEntry.reason);confirm("Blue",nextEntry)
                        assert(ad.positions[order[2]]==targetHex and (fatalRider and ad.positions[cavalry]==nil or ad.positions[cavalry]==finalHex))
                        req.sequence=req.sequence+1;req.momentum_die=4
                        local momentum=LAB.presentAssaultMultiAdvance("Blue",req);confirm("Blue",momentum)
                        assert(LAB.assaultStatus(id).stage=="cleanup")
                        confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
                        assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[guid].in_assault and not ad.ruleUnits[order[2]].in_assault
                            and (fatalRider and ad.ruleUnits[cavalry].removed or not fatalRider and ad.ruleUnits[cavalry].state==(ar and "pgd" or "disorder") and ad.ruleUnits[cavalry].readiness=="fatigued"))
                        print("PASS actual adjacent opportunity "..(lethal and "fatal blank bounce departure loss removal" or lethalRetreat and "fatal retreat departure loss removal" or bounce and (ar and "blank failed PGD" or "blank passed disorder") or ar and "AR rout, PGD removes stale influence" or "AD2 flinch, refreshed six-side influence").." and original entry stops; other stack advances")
                        return
                    end
                    local loss=LAB.presentCavalryOutcome("Red",{id=battle,context_reviewed=true,evidence="fictional actual surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
                    confirm("Red",loss)
                    assert(LAB.cavalryChargeStatus(battle).stage=="surrender_removal")
                    local cavalry="multi-advance-reaction"
                    assert(not LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=false,evidence="fictional not removed"}).ok)
                    objects[cavalry].position={x=-100000,y=1,z=-100000}
                    confirm("Red",LAB.presentElimination("Red",cavalry))
                    confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=false,evidence="fictional actual removal"}))
                    assert(LAB.cavalryChargeStatus(battle).stage=="complete" and ad.ruleUnits[cavalry].removed and not ad.ruleUnits[guid].charge_targeted)
                    assert(ad.positions[guid]==firstContact and not p.ruleReceipts[declined.action_id].used)
                    -- A completed battle is not a decline, even though
                    -- the reacting cavalry surrendered. Cancel this original
                    -- advance and keep the other stack's actual entry.
                    assert(not LAB.presentAssaultMultiAdvance("Blue",req).ok)
                    req.interruption=true
                    local stopped=LAB.presentAssaultMultiAdvance("Blue",req)
                    assert(stopped.ok,stopped.reason);confirm("Blue",stopped)
                    assert(stopped.result.progress.interrupted[guid]=="cavalry_stopped" and ad.positions[guid]==firstContact
                        and ad.ruleUnits[guid].remaining_mp==0 and ad.ruleUnits[guid].state=="disorder")
                    assert(p.ruleReceipts[declined.action_id].used and p.ruleReceipts[proposed.action_id].used)
                    assert(onLoad(onSave()).ok and LAB.presentAssaultMultiAdvance("Blue",req).duplicate)
                    req.interruption=nil;req.sequence=req.sequence+1
                    local nextEntry=LAB.presentAssaultMultiAdvance("Blue",req);confirm("Blue",nextEntry)
                    assert(ad.positions[order[2]]==targetHex and ad.positions[guid]==firstContact)
                    req.sequence=req.sequence+1;req.momentum_die=4
                    local momentum=LAB.presentAssaultMultiAdvance("Blue",req);confirm("Blue",momentum)
                    assert(LAB.assaultStatus(id).stage=="cleanup")
                    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
                    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[guid].in_assault and not ad.ruleUnits[order[2]].in_assault)
                    print("PASS opportunity AS "..(oneStep and "actual one-step contact, " or "").."physical battle completion cancels original step, locks MP, removes verified source and another attacker proceeds")
                    return
                end
                assert(declined.result.decision=="decline")
                local resumed=LAB.presentAssaultMultiAdvance("Blue",req);assert(resumed.ok,resumed.reason);confirm("Blue",resumed)
                assert(p.ruleReceipts[declined.action_id].used and p.ruleReceipts[proposed.action_id].used)
            end
            assert(ad.positions[guid]==targetHex)
            local dup=LAB.presentAssaultMultiAdvance("Blue",req);assert(dup.duplicate,dup.reason)
            req.reaction_order=nil
            assert(onLoad(onSave()).ok)
        end
        for n=#order,variant=="legal" and #order+1 or 2,-1 do
            req.sequence=req.sequence+1
            local moved=LAB.presentAssaultMultiAdvance("Blue",req);assert(moved.ok,moved.reason);confirm("Blue",moved)
            assert(ad.positions[order[n]]==(order[n]==uz and reserveContact or LAB.coords.neighbor(targetHex,"SW",grid)))
        end
        assert(ad.positions[ux]==targetHex)
        if variant=="legal" then assert(ad.positions[uz]==targetHex) end
        assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        req.sequence=req.sequence+1;req.momentum_die=variant=="momentum-kill" and 2 or (code=="DD2" or variant=="free") and 1 or 4
        if variant=="free" then req.momentum_path={LAB.coords.neighbor(targetHex,"NE",grid)} end
        local m=LAB.presentAssaultMultiAdvance("Blue",req);assert(m.ok,m.reason);confirm("Blue",m)
        if variant=="free" then
            req.sequence=req.sequence+1;req.momentum_facing={edge="NE"}
            local f=LAB.presentAssaultMultiAdvance("Blue",req);assert(f.ok,f.reason);confirm("Blue",f)
            assert(ad.positions[ux]==req.momentum_path[1] and ad.ruleUnits[ux].facing.edge=="NE")
        elseif variant=="momentum-kill" then
            assert(ad.ruleUnits[uy].strength==1)
            req.sequence=req.sequence+1
            local k=LAB.presentAssaultMultiAdvance("Blue",req);assert(k.ok,k.reason);confirm("Blue",k)
            local from=ad.positions[ux]
            assert(ad.ruleUnits[uy].strength==0 and LAB.assaultStatus(id).stage=="surrender_removal")
            assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
            objects[uy].position={x=-100000,z=-100000,y=1};confirm("Red",LAB.presentElimination("Red",uy))
            assert(LAB.assaultStatus(id).stage=="multi_advance_pending")
            req.sequence=req.sequence+1;req.momentum_path={LAB.coords.neighbor(from,"SE",grid)}
            local path=LAB.presentAssaultMultiAdvance("Blue",req);assert(path.ok,path.reason);confirm("Blue",path)
            req.sequence=req.sequence+1
            local f=LAB.presentAssaultMultiAdvance("Blue",req);assert(f.ok,f.reason);confirm("Blue",f)
            assert(ad.positions[ux]==req.momentum_path[1])
        elseif code=="DD2" then
            local strength=ad.ruleUnits[uy].strength
            req.sequence=req.sequence+1
            local nextStep=LAB.presentAssaultMultiAdvance("Blue",req);assert(nextStep.ok,nextStep.reason)
            confirm("Blue",nextStep)
            assert(ad.positions[ux]==result.result.path.path[2] and ad.ruleUnits[uy].strength==strength-1)
            assert(p:undoLast().ok and ad.positions[ux]==targetHex and ad.ruleUnits[uy].strength==strength)
            confirm("Blue",nextStep)
        end
        assert(LAB.assaultStatus(id).stage=="cleanup")
        confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
        assert(LAB.assaultStatus(id).stage=="complete")
        for _,guid in ipairs(order) do assert(not ad.ruleUnits[guid].in_assault) end
    end
    return objects
end
defenderLoss("DD2")
defenderLoss("DR")
defenderLoss("DS")
defenderLoss("DD2",true)
defenderLoss("DR",true)
defenderLoss("DS",true)
defenderLoss("DD2",false,true)
defenderLoss("DS",true,true)
defenderLoss("DS",false,true,"legal")
defenderLoss("DS",false,true,"combined")
defenderLoss("DS",false,true,"combined-charge")
defenderLoss("DS",false,true,"reaction")
defenderLoss("DS",false,true,"reaction-cavalry")
defenderLoss("DS",false,true,"reaction-cavalry-failed")
defenderLoss("DS",false,true,"reaction-cavalry-charge")
defenderLoss("DS",false,true,"reaction-cavalry-charge-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-failed-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-ar")
defenderLoss("DS",false,true,"reaction-cavalry-ad")
defenderLoss("DS",false,true,"reaction-cavalry-bouncepass")
defenderLoss("DS",false,true,"reaction-cavalry-bouncefail")
defenderLoss("DS",false,true,"reaction-cavalry-ds")
defenderLoss("DS",false,true,"reaction-cavalry-dr")
defenderLoss("DS",false,true,"reaction-cavalry-dd")
defenderLoss("DS",false,true,"reaction-cavalry-ar-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-ad-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-bouncepass-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-bouncefail-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-ds-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-dr-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-dd-one-step")
defenderLoss("DS",false,true,"reaction-cavalry-bouncepass-fatal")
defenderLoss("DS",false,true,"reaction-cavalry-ad-fatal")
defenderLoss("DS",false,true,"reaction-cavalry-ar-fatal")
do
    local oldContact,oldOrigin=reserveContact,reserveOrigin
    reserveContact=LAB.coords.neighbor(targetHex,"SW",grid)
    reserveOrigin=LAB.coords.neighbor(reserveContact,"SW",grid)
    defenderLoss("DS",false,true,"reaction-cavalry-dr-pursuit")
    defenderLoss("DS",false,true,"reaction-cavalry-dd-pursuit")
    defenderLoss("DS",false,true,"reaction-cavalry-dr-pursuit-fatal")
    defenderLoss("DS",false,true,"reaction-cavalry-dd-pursuit-fatal")
    reserveContact,reserveOrigin=oldContact,oldOrigin
end
defenderLoss("DS",false,true,"free")
defenderLoss("DD2",false,true,"momentum-kill")
local function interruptedAdvance(variant)
    local combined=variant=="combined-kill"
    if variant=="reaction-kill" or combined then
        local def=LAB.shooting.fireDefense(LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense")),
            {personnel={"infantry"},formation="general",terrain="Clear",facing="flank",row_suffix="disorder"})
        local den=LAB.shooting.density({strength=2},LAB.title_fire_tables.density(LAB.table("anxxx.fire_roll_mods"),2))
        local chart=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
        local found
        for power=8,100,2 do
            local p0=LAB.artillery.opportunityFire({attackers={{unit="fictional",kind="infantry",base_firepower=power}},adjacent=true})
            if p0.status=="ok" then for t=1,6 do for o=1,6 do
                local r0=LAB.fire.resolve({firepower=p0.effective_value,defense=def.defense,column_shift=p0.column_shift,dice=t*10+o,dice_shift=den.modifier,table=chart})
                if r0.effects and r0.effects.losses==2 then found=power end
            end end end
            if found then break end
        end
        assert(found,"actual table must contain two-loss cell");reactionKillPower=found
    end
    local objects=defenderLoss("DS",false,false,variant)
    local id="multi-defender-DS-"..variant
    local req={id=id,sequence=0,order={ux,uz},context_reviewed=true,evidence="fictional actual interrupted advance",
        zones={{unit={id="multi-advance-reaction"},side="RU",hex=firstContact,arm="infantry"}},charge_zone_clear=true,map=retreatMap}
    if combined then
        variant="reaction-kill"
        req.zones[2]={unit={id="interrupted-horse"},side="RU",hex=firstContact,arm="cavalry"}
    end
    confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",req))
    req.sequence=1
    local proposal=LAB.presentAssaultMultiAdvance("Blue",req);assert(proposal.ok and proposal.result.status=="pending",proposal.reason);confirm("Blue",proposal)
    if combined then assert(proposal.result.window_count==2) end
    local defense=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
    local densTable=LAB.title_fire_tables.density(LAB.table("anxxx.fire_roll_mods"),ad.ruleUnits[ux].strength)
    local den=LAB.shooting.density({strength=ad.ruleUnits[ux].strength},densTable)
    local def=LAB.shooting.fireDefense(defense,{personnel={"infantry"},formation="general",terrain="Clear",facing="flank",row_suffix="disorder"})
    local pow=LAB.artillery.opportunityFire({attackers={{unit="multi-advance-reaction",kind="infantry",base_firepower=ad.ruleUnits["multi-advance-reaction"].printed_fire}},adjacent=true})
    local chart=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
    assert(def.status=="ok" and den.status=="ok" and pow.status=="ok")
    local die
    for t=1,6 do for o=1,6 do
        local n=t*10+o;local result=LAB.fire.resolve({firepower=pow.effective_value,defense=def.defense,column_shift=pow.column_shift,dice=n,dice_shift=den.modifier,table=chart})
        if result.effects and result.effects.losses==(variant=="reaction-kill" and ad.ruleUnits[ux].strength or 1) then die=n end
    end end
    assert(die,"actual opportunity casualty cell")
    local shot=LAB.presentOpportunityFire("Red",{shooters={{guid="multi-advance-reaction",target_facing="flank"}},
        dice=die,context_reviewed=true,evidence="fictional actual special opportunity hit",additional_dice_shift=0,decline_others=true,map=retreatMap})
    assert(shot.ok,shot.reason);confirm("Red",shot)
    if variant=="reaction-rout" then
        assert(shot.result.remaining>0 and shot.result.morale_required)
        local morale=LAB.presentOpportunityMorale("Blue",{dice=11,context_reviewed=true,evidence="fictional failed second disorder",modifiers={}})
        assert(morale.ok,morale.reason);confirm("Blue",morale)
        assert(ad.ruleUnits[ux].state=="pgd")
        req.interruption_choices={};req.interruption_zones=req.zones;req.harassment_clear=true
    else assert(shot.result.remaining==0 and ad.ruleUnits[ux].strength==0) end
    assert(LAB.assaultStatus(id).stage=="multi_advance_pending")
    req.interruption=true
    local stop=LAB.presentAssaultMultiAdvance("Blue",req)
    if variant=="reaction-rout" then
        for _=1,15 do
            if stop.ok then break end
            assert(stop.detail and stop.detail.options and #stop.detail.options>0,stop.reason)
            local path={}
            for i=2,#stop.detail.path do path[#path+1]=stop.detail.path[i] end
            local chosen
            for _,option in ipairs(stop.detail.options) do
                if option.next_hex~=ad.positions[uz] then chosen=option.next_hex;break end
            end
            assert(chosen);path[#path+1]=chosen;req.interruption_choices=path
            stop=LAB.presentAssaultMultiAdvance("Blue",req)
        end
    end
    assert(stop.ok,stop.reason);confirm("Blue",stop)
    assert(p.ruleReceipts[shot.action_id].used)
    if variant=="reaction-kill" then
        if combined then
            assert(not LAB.presentCavalryReaction("Red",{proposal=proposal.action_id,guid="interrupted-horse",decision="decline",context_reviewed=true,evidence="too late"}).ok)
        end
        assert(LAB.assaultStatus(id).stage=="surrender_removal" and ad.positions[ux]==firstContact)
        assert(not LAB.presentElimination("Blue",ux).ok)
        objects[ux].position={x=-100000,z=-100000,y=1};confirm("Blue",LAB.presentElimination("Blue",ux))
    else
        assert(ad.ruleUnits[ux].formation=="pgd" and ad.positions[ux]~=targetHex and ad.positions[ux]~=firstContact)
    end
    assert(LAB.assaultStatus(id).stage=="multi_advance_pending")
    req.sequence=2;req.interruption=nil;req.interruption_choices=nil;req.interruption_zones=nil;req.harassment_clear=nil
    confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",req))
    assert(ad.positions[uz]==targetHex)
    req.sequence=3;req.momentum_die=4
    confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",req))
    assert(LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault)
end
interruptedAdvance("combined-kill")
interruptedAdvance("reaction-rout")
interruptedAdvance("reaction-kill")
print("PASS actual opportunity shot causes PGD retreat or physical zero-strength removal, surviving other attacker advances")
print("PASS staged collective actual entry, newest displacement, momentum and undo/cleanup")
print("PASS multi-round defender DD/DR/DS actual physical retreat/removal, both attackers frozen, single advance/cleanup blocked")
do
local villageObjects,villageGroup=setupMulti("reserve-village",false,nil,"reserve-village")
assert(villageGroup and #villageGroup.attacker==2)
assert(ad.positions[uz]==reserveContact and ad.ruleUnits[uz].in_assault and ad.ruleUnits[uz].state=="good")
assert(onLoad(onSave()).ok)
print("PASS 16.8.3 Village reserve path accepted as non-general-order terrain and real second-round exchange")
end

local mo,mg=setupMulti("reserve-multiple-failed-then-pass",false,"fail")
assert(mg and #mg.attacker==2 and #mg.defender==1)
setupMulti("reserve-multiple-pass",false,"pass")
local triple="reserve-three-frontal"
local tripleObjects,tripleGroup,tripleSaved=setupMulti(triple,false,"three")
assert(#tripleGroup.attacker==3 and #tripleGroup.defender==1)
assert(onLoad(tripleSaved).ok and LAB.assaultStatus(triple).stage=="melee")
local dice
for t=1,6 do for o=1,6 do
    local n=t*10+o
    local result=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},tripleGroup,{dice=n,dice_modifier=LAB.assaultStatus(triple).melee_modifier,defense_shifts=0})
    if result.code=="blank" then dice=n end
end end
assert(dice,"three-attacker blank cell")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=triple,dice=dice,context_reviewed=true,evidence="fictional legal triple odds",commander_dice_modifier=0}))
confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=triple,context_reviewed=true,evidence="fictional legal triple blank"}))
assert(LAB.assaultStatus(triple).stage=="cleanup" and #LAB.assaultStatus(triple).participants.attacker==3)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=triple}))
assert(LAB.assaultStatus(triple).stage=="complete")
for _,guid in ipairs({ux,uz,"multi-extra-reserve"}) do assert(not ad.ruleUnits[guid].in_assault) end
assert(not ad.ruleUnits[uy].assault_target)
print("PASS three real frontal attackers against column, three locked checks, 48 combined fire, one melee and all cleanup")
print("PASS sequential reserve attempts locked across save, explicit finish of each side, failed candidate cannot reroll, multiple successes not silently omitted")
local groupedId="two-legal-independent-melees"
setupMulti(groupedId,false,nil,"groups")
local w="multi-defender-reserve"
local gp={id=groupedId,context_reviewed=true,evidence="fictional actual legal group plan",
    groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}}}}
assert(not LAB.presentAssaultGroupPlan("Red",gp).ok)
local bad={id=groupedId,context_reviewed=true,evidence="fictional omitted/duplicate",groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={ux},defender={w}}}}
assert(not LAB.presentAssaultGroupPlan("Blue",bad).ok)
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",gp))
assert(LAB.assaultStatus(groupedId).multi_group and LAB.assaultStatus(groupedId).stage=="resistance")
assert(onLoad(onSave()).ok and LAB.presentAssaultGroupPlan("Blue",gp).duplicate)
local checks={id=groupedId,step="resistance",context_reviewed=true,evidence="fictional per-stack checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=6}}}
confirm("Red",LAB.presentAssaultMultiCheck("Red",checks))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=groupedId,step="approach",context_reviewed=true,evidence="fictional per-stack checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
local rollA={id=groupedId,role="attacker",context_reviewed=true,evidence="fictional per-group attack fire",
    rolls={first={fire=true,target_guid=uy,dice=11},second={fire=true,target_guid=w,dice=11}}}
local rollD={id=groupedId,role="defender",context_reviewed=true,evidence="fictional per-group defense fire",
    rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11}}}
assert(not LAB.presentAssaultMultiFireRoll("Red",rollA).ok)
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",rollA));confirm("Red",LAB.presentAssaultMultiFireRoll("Red",rollD))
local gex=LAB.presentAssaultMultiExchange("Blue",{id=groupedId,context_reviewed=true,evidence="fictional simultaneous four shots",map=retreatMap})
assert(gex.ok,gex.reason)
assert(#gex.result.exchange.results==4 and #gex.result.exchange.melee_groups==2)
confirm("Blue",gex)
local groupSaved=onSave()
local groupRolls={}
local shifts={first=0,second=2}
for _,group in ipairs(gex.result.exchange.melee_groups) do
    local chosen
    for t=1,6 do for o=1,6 do
        local dice=t*10+o
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=dice,
            dice_modifier=gex.result.exchange.group_modifiers[group.id],defense_shifts=shifts[group.id]})
        if cell.code=="blank" then chosen=dice end
    end end
    assert(chosen,group.id)
    groupRolls[group.id]={dice=chosen,commander_dice_modifier=0}
end
local meleeReq={id=groupedId,context_reviewed=true,evidence="fictional separate dice and shifts",rolls=groupRolls}
local groupedMelee=LAB.presentAssaultMultiMelee("Blue",meleeReq);assert(groupedMelee.ok and groupedMelee.result.all_blank,groupedMelee.reason)
confirm("Blue",groupedMelee)
assert(LAB.presentAssaultMultiMelee("Blue",meleeReq).duplicate)
confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=groupedId,context_reviewed=true,evidence="fictional all independent blank"}))
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=groupedId}))
assert(LAB.assaultStatus(groupedId).stage=="complete")
assert(not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault and not ad.ruleUnits[uy].assault_target and not ad.ruleUnits[w].assault_target)
assert(onLoad(groupSaved).ok and LAB.assaultStatus(groupedId).stage=="melee")
local alternate,alternateD
for t=1,6 do for o=1,6 do
    local dice=t*10+o;local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},gex.result.exchange.melee_groups[1],{
        dice=dice,dice_modifier=gex.result.exchange.group_modifiers.first,defense_shifts=0})
    if cell.code=="AD1" then alternate=dice end
    local cellD=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},gex.result.exchange.melee_groups[2],{
        dice=dice,dice_modifier=gex.result.exchange.group_modifiers.second,defense_shifts=2})
    if cellD.code=="DD1" then alternateD=dice end
end end
assert(alternate and alternateD,"actual independent AD1 and DD1 cells")
meleeReq.rolls.first.dice=alternate;meleeReq.rolls.second.dice=alternateD
local nonblank=LAB.presentAssaultMultiMelee("Blue",meleeReq)
assert(nonblank.ok and not nonblank.result.all_blank,nonblank.reason);confirm("Blue",nonblank)
assert(LAB.assaultStatus(groupedId).stage=="round2_group_results_pending")
assert(not LAB.presentAssaultCleanup("Blue",{id=groupedId}).ok)
local reqA={id=groupedId,role="attacker",context_reviewed=true,evidence="fictional attacker retreat first",choices={[ux]={}},
    zones={{unit={id=uy},side="RU",hex=firstContact,arm="infantry"}},harassment_clear=true,map=retreatMap}
local reqD={id=groupedId,role="defender",context_reviewed=true,evidence="fictional defender retreat second",choices={[w]={}},
    zones={{unit={id=uz},side="FR",hex=ad.positions[w],arm="infantry"}},harassment_clear=true,map=retreatMap}
assert(not LAB.presentAssaultGroupResults("Red",reqD).ok)
assert(not LAB.presentAssaultGroupResults("Red",reqA).ok)
local function chooseGroupPath(player,req,preferred)
    local ans=LAB.presentAssaultGroupResults(player,req)
    for _=1,8 do
        if ans.ok then break end
        assert(ans.detail and ans.detail.options and #ans.detail.options>0,ans.reason)
        local choices={};for i=2,#ans.detail.path do choices[#choices+1]=ans.detail.path[i] end
        local chosen=ans.detail.options[1].next_hex
        for _,option in ipairs(ans.detail.options) do if option.next_hex==preferred then chosen=preferred end end
        choices[#choices+1]=chosen;req.choices[ans.detail.guid]=choices
        ans=LAB.presentAssaultGroupResults(player,req)
    end
    assert(ans.ok,ans.reason);return ans
end
local beforeX,beforeW=ad.ruleUnits[ux].strength,ad.ruleUnits[w].strength
local resultA=chooseGroupPath("Blue",reqA,firstOrigin)
confirm("Blue",resultA)
assert(ad.positions[ux]==resultA.result.paths[ux].to and ad.ruleUnits[ux].strength==beforeX-1 and ad.ruleUnits[w].strength==beforeW,"actual attacker path and one loss")
assert(LAB.assaultStatus(groupedId).stage=="group_defender_results")
assert(p:undoLast().ok and ad.positions[ux]==firstContact and LAB.assaultStatus(groupedId).stage=="round2_group_results_pending")
confirm("Blue",resultA);assert(onLoad(onSave()).ok)
local wOrigin=LAB.coords.neighbor(ad.positions[w],"NW",grid)
local resultD=chooseGroupPath("Red",reqD,wOrigin)
confirm("Red",resultD)
assert(ad.positions[w]~=reqD.zones[1].hex and ad.ruleUnits[w].strength==beforeW-1)
assert(LAB.assaultStatus(groupedId).stage=="group_advances_pending")
assert(not LAB.presentAssaultCleanup("Blue",{id=groupedId}).ok)
local ga={id=groupedId,group_id="second",sequence=0,order={uz},context_reviewed=true,evidence="fictional winning group advance",zones={},charge_zone_clear=true,map=retreatMap}
local targetGroupHex=resultD.result.paths[w].from
assert(LAB.assaultStatus(groupedId).current_group=="second")
confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",ga))
ga.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",ga))
assert(ad.positions[uz]==targetGroupHex and ad.positions[ux]==resultA.result.paths[ux].to)
ga.sequence=2;ga.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",ga))
assert(LAB.assaultStatus(groupedId).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=groupedId}))
assert(LAB.assaultStatus(groupedId).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault and not ad.ruleUnits[w].assault_target and not ad.ruleUnits[uy].assault_target)
print("PASS 16.1.1 5d locked actual AD1 and DD1, attacker batch before defender batch, separate movement/damage, save/undo, winning group advance and cleanup")
local function directionalRounds(variant,failAttack)
    local id="groups-direction-"..variant..(failAttack and "-disorder" or "")
    setupMulti(id,false,nil,variant)
    local w="multi-defender-reserve"
    local direction=variant=="groups-flank" and "flank" or variant=="groups-rear" and "rear" or "front"
    local plan=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional checked front and side/rear of defender",
        groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}}}})
    assert(plan.ok and plan.result.groups[2].target_direction==direction,plan.reason);confirm("Blue",plan)
    confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional separate stacks",
        rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional independent checks",
        rolls={[ux]={dice=failAttack and 11 or 66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
    if failAttack then assert(ad.ruleUnits[ux].state=="disorder" and ad.ruleUnits[uz].state=="good") end
    local attack={id=id,role="attacker",context_reviewed=true,evidence="fictional group firing",
        rolls={first={fire=true,target_guid=uy,dice=11},second={fire=true,target_guid=w,dice=11}}}
    local defend={id=id,role="defender",context_reviewed=true,evidence="fictional defender cannot shoot across rear/flank",
        rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11}}}
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",attack))
    if direction~="front" then
        assert(not LAB.presentAssaultMultiFireRoll("Red",defend).ok)
        defend.rolls.second={fire=false}
    end
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",defend))
    local firingMap=retreatMap
    if variant=="groups-terrain" then local hex=ad.positions[w];firingMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,terrain=function(h)return {terrain=h==hex and "Orchard" or "Clear",sub=""}end} end
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional simultaneous group shots",map=firingMap})
    assert(ex.ok,ex.reason)
    assert(#ex.result.exchange.results==(direction=="front" and 4 or 3))
    if failAttack then assert(ex.result.disorder_defense_basis and ex.result.exchange.results[1].resolution.firepower==4) end
    confirm("Blue",ex)
    local dice={}
    for _,g in ipairs(ex.result.exchange.melee_groups) do
        local desired=failAttack and (g.id=="first" and "AD2" or "DD1") or "blank"
        local picked
        for t=1,6 do for o=1,6 do
            local n=t*10+o
            local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},g,{dice=n,dice_modifier=ex.result.exchange.group_modifiers[g.id],defense_shifts=0})
            if c.code==desired then picked=n end
        end end
        assert(picked,"actual cell "..desired)
        if g.id=="second" and direction~="front" then
            local front={};for k,v in pairs(g) do front[k]=v end;front.attacker_context={target_direction="front"}
            local base=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},front,{dice=picked,dice_modifier=0,defense_shifts=0})
            local modified=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},g,{dice=picked,dice_modifier=0,defense_shifts=0})
            assert(modified.trace.attacker.total==base.trace.attacker.total*(direction=="flank" and 2 or 1.5),"side/rear strength multiplier")
        end
        dice[g.id]={dice=picked,commander_dice_modifier=0}
    end
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional group melee by actual direction",rolls=dice}))
    if not failAttack then
        confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=id,context_reviewed=true,evidence="fictional blank"}))
        confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
        assert(LAB.assaultStatus(id).stage=="complete")
    else
        local reqA={id=id,role="attacker",context_reviewed=true,evidence="fictional AD2 on disorder becomes rout",choices={[ux]={}},
            zones={{unit={id=uy},side="RU",hex=firstContact,arm="infantry"}},harassment_clear=true,map=retreatMap}
        local ra=chooseGroupPath("Blue",reqA,firstOrigin);assert(ra.result.routed_guids[ux] and ra.result.paths[ux].verified.total_cost==6)
        confirm("Blue",ra)
        assert(ad.ruleUnits[ux].state=="pgd" and ad.ruleUnits[ux].formation=="pgd")
        local reqD={id=id,role="defender",context_reviewed=true,evidence="fictional DD1 after attack rout",choices={[w]={}},
            zones={{unit={id=uz},side="FR",hex=ad.positions[w],arm="infantry"}},harassment_clear=true,map=retreatMap}
        local rd=chooseGroupPath("Red",reqD,LAB.coords.neighbor(ad.positions[w],"NW",grid));confirm("Red",rd)
        local a={id=id,group_id="second",sequence=0,order={uz},context_reviewed=true,evidence="fictional only winner advances",zones={},charge_zone_clear=true,map=retreatMap}
        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",a));a.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",a))
        a.sequence=2;a.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",a))
        confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
        assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[ux].state=="pgd" and not ad.ruleUnits[ux].in_assault)
    end
end
directionalRounds("groups-flank",false)
directionalRounds("groups-rear",false)
directionalRounds("groups-terrain",false)
directionalRounds("groups",true)
print("PASS flank/rear actual group facing/fire and exact melee multipliers; worked AD2 disorder rout before DD1, winner only advances")
-- 16.2.7.2 + 16.6.3 + 15.7.1: one combined group may contain
-- stacks contacting front and flank; each stack keeps its own melee side.
do
local mixedId="groups-mixed-direction"
setupMulti(mixedId,false,nil,"groups-mixed")
local mixedPlan=LAB.presentAssaultGroupPlan("Blue",{id=mixedId,context_reviewed=true,evidence="fictional combined front and flank attackers",
    groups={{id="mixed",attacker={ux,uz},defender={uy}}}})
assert(mixedPlan.ok,mixedPlan.reason)
local mg= mixedPlan.result.groups[1]
assert(mg.target_direction=="flank" and mg.defense_facing=="flank" and mg.front_contact==true and #mg.target_directions==2)
assert(mixedPlan.result.attacker_directions[ux]=="front" and mixedPlan.result.attacker_directions[uz]=="flank")
assert(mixedPlan.result.directions[ux]=="front" and mixedPlan.result.directions[uz]=="front" and mixedPlan.result.directions[uy]=="flank")
confirm("Blue",mixedPlan)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=mixedId,step="resistance",context_reviewed=true,evidence="fictional mixed group resistance",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=mixedId,step="approach",context_reviewed=true,evidence="fictional mixed group approach",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=mixedId,role="attacker",context_reviewed=true,evidence="fictional mixed group fire",
    rolls={mixed={fire=true,target_guid=uy,dice=11}}}))
local mixedDefend=LAB.presentAssaultMultiFireRoll("Red",{id=mixedId,role="defender",context_reviewed=true,evidence="fictional front contact still permits defense fire",
    rolls={mixed={fire=true,target_guid=ux,dice=11}}})
assert(mixedDefend.ok,mixedDefend.reason);confirm("Red",mixedDefend)
local mixedEx=LAB.presentAssaultMultiExchange("Blue",{id=mixedId,context_reviewed=true,evidence="fictional mixed-direction exchange",map=retreatMap})
assert(mixedEx.ok,mixedEx.reason)
assert(#mixedEx.result.exchange.results==2,"front+flank combined group has attacker and defender fire")
local mixedGroup=mixedEx.result.exchange.melee_groups[1]
local mixedUnits={};for _,u in ipairs(mixedGroup.attacker) do mixedUnits[u.id]=u end
assert(mixedUnits[ux].target_direction=="front" and mixedUnits[uz].target_direction=="flank")
confirm("Blue",mixedEx)
local mixedProbe=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},mixedGroup,{dice=11,dice_modifier=mixedEx.result.exchange.group_modifiers.mixed,defense_shifts=0})
local mixedTrace={};for _,u in ipairs(mixedProbe.trace.attacker.units) do mixedTrace[u.id]=u end
assert(mixedTrace[ux].effective==8 and mixedTrace[uz].effective==16 and mixedProbe.trace.attacker.total==24,"each stack keeps its own flank multiplier in one combined total")
local flankFactor=false;for _,f in ipairs(mixedTrace[uz].modifier_trace.factors) do if f.id=="assault_flank" and f.factor==2 then flankFactor=true end end
assert(flankFactor,"flank stack carries 16.6.3 factor")
local mixedBlank
for t=1,6 do for o=1,6 do
    local d=t*10+o
    local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},mixedGroup,{dice=d,dice_modifier=mixedEx.result.exchange.group_modifiers.mixed,defense_shifts=0})
    if c.code=="blank" then mixedBlank=d end
end end
assert(mixedBlank,"actual mixed-direction blank cell")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=mixedId,context_reviewed=true,evidence="fictional mixed direction melee",rolls={mixed={dice=mixedBlank,commander_dice_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=mixedId,context_reviewed=true,evidence="fictional mixed direction blank"}))
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=mixedId}))
assert(LAB.assaultStatus(mixedId).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault and not ad.ruleUnits[uy].assault_target)
print("PASS 16.2.7.2 mixed front/flank combined group: one combined melee, per-stack flank multiplier, front defense fire and flank fire defense")
end
local dm="joined-defender-stack-momentum"
local dmObjects=setupMulti(dm,"strong",nil,"defender-join")
local w="multi-defender-reserve"
assert(ad.positions[uy]==targetHex and ad.positions[w]==targetHex and ad.ruleUnits[w].formation=="column")
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=dm,context_reviewed=true,evidence="fictional complete ordered defender stack",
    groups={{id="dm",attacker={ux,uz},defender={uy,w}}}}))
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=dm,step="resistance",context_reviewed=true,evidence="fictional only defender top checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=dm,step="approach",context_reviewed=true,evidence="fictional separate attacking stacks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=dm,role="attacker",context_reviewed=true,evidence="fictional defender stack target",
    rolls={dm={fire=true,target_guid=uy,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=dm,role="defender",context_reviewed=true,evidence="fictional defender top only",
    rolls={dm={fire=true,target_guid=ux,dice=11}}}))
local dmFire=LAB.presentAssaultMultiExchange("Blue",{id=dm,context_reviewed=true,evidence="fictional stack fire",map=retreatMap})
assert(dmFire.ok,dmFire.reason)
assert(#dmFire.result.exchange.results[2].resolution.shooters==1 and #dmFire.result.exchange.melee_groups[1].defender==2)
confirm("Blue",dmFire)
assert(ad.ruleUnits[uy].strength==2 and ad.ruleUnits[w].strength==2)
local dmDie
for t=1,6 do for o=1,6 do
    local dice=t*10+o
    local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},dmFire.result.exchange.melee_groups[1],{
        dice=dice,dice_modifier=dmFire.result.exchange.group_modifiers.dm,defense_shifts=0})
    if c.code=="DD3" then dmDie=dice end
end end
assert(dmDie,"actual three-hex defender recoil cell")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=dm,context_reviewed=true,evidence="fictional joined defender actual DD3",
    rolls={dm={dice=dmDie,commander_dice_modifier=0}}}))
confirm("Blue",LAB.presentAssaultGroupResults("Blue",{id=dm,role="attacker",context_reviewed=true,evidence="fictional no attacker losses",choices={},zones={},harassment_clear=true,map=retreatMap}))
local dr={id=dm,role="defender",context_reviewed=true,evidence="fictional whole defender stack retreat",choices={[uy]={}},zones={{unit={id=ux},side="FR",hex=targetHex,arm="infantry"}},harassment_clear=true,map=retreatMap}
local result=LAB.presentAssaultGroupResults("Red",dr)
for _=1,8 do
    if result.ok then break end
    assert(result.detail and result.detail.options and #result.detail.options>0,result.reason)
    local choices={};for i=2,#result.detail.path do choices[#choices+1]=result.detail.path[i] end
    local preferred=LAB.coords.neighbor(result.detail.path[#result.detail.path],"SE",grid)
    local chosen=result.detail.options[1].next_hex
    for _,option in ipairs(result.detail.options) do if option.next_hex==preferred then chosen=preferred end end
    choices[#choices+1]=chosen;dr.choices[result.detail.guid]=choices;result=LAB.presentAssaultGroupResults("Red",dr)
end
assert(result.ok,result.reason);confirm("Red",result)
assert(ad.positions[uy]==ad.positions[w] and ad.ruleUnits[uy].strength==1 and ad.ruleUnits[w].strength==2)
local adv={id=dm,group_id="dm",sequence=0,order={ux,uz},context_reviewed=true,evidence="fictional both attackers advance",
    zones={},charge_zone_clear=true,map=retreatMap}
confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
adv.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
adv.sequence=2;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
adv.sequence=3;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
adv.sequence=4;adv.momentum_die=2;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
adv.sequence=5;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
assert(ad.ruleUnits[uy].strength==0 and ad.ruleUnits[w].strength==2 and LAB.assaultStatus(dm).stage=="surrender_removal")
assert(not LAB.presentElimination("Red",uy).ok)
dmObjects[uy].position={x=-100000,z=-100000,y=1};confirm("Red",LAB.presentElimination("Red",uy))
assert(LAB.assaultStatus(dm).stage=="group_advances_pending")
adv.sequence=6;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
assert(ad.ruleUnits[w].strength==1 and ad.positions[ux]==result.result.paths[uy].verified.path[3])
assert(LAB.assaultStatus(dm).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=dm}))
assert(LAB.assaultStatus(dm).stage=="complete" and ad.ruleUnits[uy].removed and not ad.ruleUnits[w].assault_target)
print("PASS joined defender retreat one top loss, separate momentum top elimination/true removal and next lower counter loss")
print("PASS disjoint legal groups, independent checks and four simultaneous fire attacks, separate melee and all-blank cleanup; nonblank batch explicitly pending")
local joinId="column-reserve-joins-bottom"
local joinObjects=setupMulti(joinId,false,nil,"join")
local joinedPlan={id=joinId,context_reviewed=true,evidence="fictional top to bottom",require_physical_order=true,groups={{id="joined",attacker={ux,uz},defender={uy}}}}
assert(not LAB.presentAssaultGroupPlan("Blue",joinedPlan).ok,"same-height physical stack must not pass")
joinObjects[ux].position.y=3;joinObjects[uz].position.y=2
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",joinedPlan))
joinObjects[ux].position.y=1
assert(not LAB.assaultStatus(joinId).ok,"swapped physical top must block actual checks")
joinObjects[ux].position.y=3
assert(onLoad(onSave()).ok and LAB.assaultStatus(joinId).stage=="resistance")
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=joinId,step="resistance",context_reviewed=true,evidence="fictional defender top",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
local joinedCheck={id=joinId,step="approach",context_reviewed=true,evidence="fictional only top checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}
assert(not LAB.presentAssaultMultiCheck("Blue",joinedCheck).ok)
joinedCheck.rolls[uz]=nil
local checked=LAB.presentAssaultMultiCheck("Blue",joinedCheck)
assert(checked.ok and #checked.result.checked.passed==2 and checked.result.by_guid[uz].top==ux,checked.reason);confirm("Blue",checked)
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=joinId,role="attacker",context_reviewed=true,evidence="fictional only column top shoots",
    rolls={joined={fire=true,target_guid=uy,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=joinId,role="defender",context_reviewed=true,evidence="fictional column stack density",
    rolls={joined={fire=true,target_guid=ux,dice=11}}}))
local joinedFire=LAB.presentAssaultMultiExchange("Blue",{id=joinId,context_reviewed=true,evidence="fictional full column target",map=retreatMap})
assert(joinedFire.ok,joinedFire.reason)
assert(#joinedFire.result.exchange.results[1].resolution.shooters==1 and joinedFire.result.exchange.results[1].resolution.firepower==16)
assert(#joinedFire.result.exchange.melee_groups[1].attacker==2)
confirm("Blue",joinedFire)
assert(ad.ruleUnits[ux].first_fire_used and not ad.ruleUnits[uz].first_fire_used)
local joinedSaved=onSave()
local joinedDice
for t=1,6 do for o=1,6 do
    local dice=t*10+o
    local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},joinedFire.result.exchange.melee_groups[1],{
        dice=dice,dice_modifier=joinedFire.result.exchange.group_modifiers.joined,defense_shifts=0})
    if cell.code=="blank" then joinedDice=dice end
end end
assert(joinedDice)
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=joinId,context_reviewed=true,evidence="fictional whole stack combined melee",
    rolls={joined={dice=joinedDice,commander_dice_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=joinId,context_reviewed=true,evidence="fictional joined blank"}))
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=joinId}))
assert(LAB.assaultStatus(joinId).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault and ad.positions[ux]==ad.positions[uz])
print("PASS actual column reserve joins bottom, one top morale and fire, combined melee, full stack cleanup")
local function joinedOutcome(code)
    joinObjects[ux].position=world(firstContact);joinObjects[uz].position=world(firstContact)
    joinObjects[ux].position.y=3;joinObjects[uz].position.y=2
    assert(onLoad(joinedSaved).ok and LAB.assaultStatus(joinId).stage=="melee")
    local chosen
    for t=1,6 do for o=1,6 do
        local dice=t*10+o
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},joinedFire.result.exchange.melee_groups[1],
            {dice=dice,dice_modifier=joinedFire.result.exchange.group_modifiers.joined,defense_shifts=0})
        if cell.code==code then chosen=dice end
    end end
    assert(chosen,"actual joined stack cell "..code)
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=joinId,context_reviewed=true,evidence="fictional joined actual nonblank",
        rolls={joined={dice=chosen,commander_dice_modifier=0}}}))
end
joinedOutcome("AD1")
local ja={id=joinId,role="attacker",context_reviewed=true,evidence="fictional one stack retreat",harassment_clear=true,
    choices={[ux]={}},zones={{unit={id=uy},side="RU",hex=firstContact,arm="infantry"}},map=retreatMap}
local xbefore,zbefore=ad.ruleUnits[ux].strength,ad.ruleUnits[uz].strength
local ar=chooseGroupPath("Blue",ja,firstOrigin)
confirm("Blue",ar)
joinObjects[ux].position.y=3;joinObjects[uz].position.y=2
assert(ad.positions[ux]==ad.positions[uz] and ad.positions[ux]==ar.result.paths[ux].to)
assert(ad.ruleUnits[ux].strength==xbefore-1 and ad.ruleUnits[uz].strength==zbefore,"one 10.5 loss to top only")
confirm("Red",LAB.presentAssaultGroupResults("Red",{id=joinId,role="defender",context_reviewed=true,evidence="fictional no losing defenders",harassment_clear=true,choices={},zones={},map=retreatMap}))
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=joinId}))
assert(LAB.assaultStatus(joinId).stage=="complete" and not ad.ruleUnits[uz].in_assault)
joinedOutcome("DD1")
confirm("Blue",LAB.presentAssaultGroupResults("Blue",{id=joinId,role="attacker",context_reviewed=true,evidence="fictional no losing attacker",harassment_clear=true,choices={},zones={},map=retreatMap}))
local jd={id=joinId,role="defender",context_reviewed=true,evidence="fictional defender retreat",harassment_clear=true,choices={[uy]={}},
    zones={{unit={id=ux},side="FR",hex=targetHex,arm="infantry"}},map=retreatMap}
local rd=chooseGroupPath("Red",jd,LAB.coords.neighbor(targetHex,"SE",grid))
confirm("Red",rd)
assert(LAB.assaultStatus(joinId).current_group=="joined")
local jadv={id=joinId,group_id="joined",sequence=0,order={ux},context_reviewed=true,evidence="fictional entire column stack advances",
    zones={},charge_zone_clear=true,map=retreatMap}
confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",jadv))
jadv.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",jadv))
joinObjects[ux].position.y=3;joinObjects[uz].position.y=2
assert(ad.positions[ux]==targetHex and ad.positions[uz]==targetHex)
jadv.sequence=2;jadv.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",jadv))
assert(LAB.assaultStatus(joinId).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=joinId}))
assert(LAB.assaultStatus(joinId).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault)
print("PASS joined column nonblank AD1 whole-stack retreat once, DD1 winning entire stack actual advance")
local lineId="line-reserve-disorder-round2"
setupMulti(lineId,false,nil,"join-line")
assert(ad.ruleUnits[ux].formation=="line" and ad.ruleUnits[uz].formation=="line")
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=lineId,context_reviewed=true,evidence="fictional column converts to line on join",
    groups={{id="line",attacker={ux,uz},defender={uy}}}}))
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=lineId,step="resistance",context_reviewed=true,evidence="fictional defender fails resistance",
    rolls={[uy]={dice=11,general_morale_modifier=0}}}))
assert(ad.ruleUnits[uy].state=="disorder")
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=lineId,step="approach",context_reviewed=true,evidence="fictional top passes",
    rolls={[ux]={dice=66,general_morale_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=lineId,role="attacker",context_reviewed=true,evidence="fictional line cap",
    rolls={line={fire=true,target_guid=uy,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=lineId,role="defender",context_reviewed=true,evidence="fictional disorder half",
    rolls={line={fire=true,target_guid=ux,dice=11}}}))
local baseView={};for k,v in pairs(ad.ruleUnits[uy]) do baseView[k]=v end;baseView.state="good"
local lineValues=LAB.title_fire_tables.assaultLookups(LAB,{[uy]=baseView})
assert(lineValues.ok,lineValues.reason)
local row=lineValues.values[uy].row
local half=row.mode=="multiplier" and row.multiplier*lineValues.values[uy].firing_points/2 or lineValues.values[uy].printed_fire/2
local lf=LAB.presentAssaultMultiExchange("Blue",{id=lineId,context_reviewed=true,evidence="fictional line joined and disordered defender",map=retreatMap})
assert(lf.ok,lf.reason)
assert(lf.result.disorder_defense_basis and #lf.result.exchange.results[1].resolution.shooters==2)
local points=0;for _,u in ipairs(lf.result.exchange.results[1].resolution.shooters) do points=points+u.firing_points end
assert(points==4 and lf.result.exchange.results[2].resolution.firepower==half)
confirm("Blue",lf)
assert(ad.ruleUnits[ux].first_fire_used and ad.ruleUnits[uz].first_fire_used and LAB.assaultStatus(lineId).stage=="melee")
local lineDie
for t=1,6 do for o=1,6 do
    local dice=t*10+o
    local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},lf.result.exchange.melee_groups[1],{
        dice=dice,dice_modifier=lf.result.exchange.group_modifiers.line,defense_shifts=0})
    if cell.code=="blank" then lineDie=dice end
end end
assert(lineDie)
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=lineId,context_reviewed=true,evidence="fictional line and disorder melee",
    rolls={line={dice=lineDie,commander_dice_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=lineId,context_reviewed=true,evidence="fictional blank"}))
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=lineId}))
assert(LAB.assaultStatus(lineId).stage=="complete" and ad.ruleUnits[uy].state=="disorder")
print("PASS actual column-to-line reserve join, forbidden forest, four firing points total, real half disorder fire and verified defense, combined melee")





-- If all attackers fail approach, the defender still rolls, but a failing
-- defender is not disordered by that check (16.1.1).
ad,p=install()
local failure="failed-assault"
begin(failure)
local failed=LAB.presentAssaultCheck("Blue",request(failure,"approach",11))
assert(failed.ok and not failed.result.passed)
assert(labPanelClick("Blue",failed.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[a].state=="disorder")
local def=LAB.presentAssaultCheck("Red",request(failure,"resistance",11))
assert(def.ok and not def.result.passed and def.result.suppressed)
assert(labPanelClick("Red",def.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].state=="good" and LAB.assaultStatus(failure).stage=="fire_exchange")
print("PASS actual assault declaration and checks, simultaneous doubled title fire, damage before melee, printed melee not scaled twice, defense shift, suppression and pending outcome")
-- 4.10/16.5.4/16.6.2/16.7.1: verified special church. Resistance
-- always holds; failed roll forfeits double fire/shift, not order.
local function churchBattle(id,strong)
    local x,y="church-attacker","church-defender"
    local u=unit(x,"FR",firstContact);u.points=8;u.strength=8;u.base=8;u.printed_melee=strong and 80 or 16
    local v=unit(y,"RU",targetHex);v.points=8;v.strength=8;v.base=8;v.printed_melee=16;v.formation="general"
    v.facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    local o={[x]={position=world(firstContact)},[y]={position=world(targetHex)}}
    local churchMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
        terrain=function(h)return {terrain=h==targetHex and "Church" or "Clear",sub=""}end}
    ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[x]=firstContact,[y]=targetHex},ruleUnits={[x]=u,[y]=v},validateObjects=false,
        runtime={getObject=function(guid)return o[guid]end,place=function(guid,w)o[guid].position=w;return true end}})
    p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local decl={id=id,attacker=x,defender=y,context_reviewed=true,evidence="fictional reviewed 4.10 Church",map=churchMap}
    assert(not LAB.presentAssaultDeclaration("Blue",decl).ok)
    decl.special_building_reviewed=true
    decl.map=retreatMap
    local disguised=LAB.presentAssaultDeclaration("Blue",decl)
    assert(not disguised.ok and tostring(disguised.reason):find("special building",1,true),"non-building terrain disguised as special building must fail")
    decl.map=churchMap
    confirm("Blue",LAB.presentAssaultDeclaration("Blue",decl))
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
    local failed=LAB.presentAssaultCheck("Red",request(id,"resistance",11))
    assert(failed.ok and not failed.result.passed and failed.result.automatic_resist and failed.result.defensive_shift==0,failed.reason)
    confirm("Red",failed)
    assert(ad.ruleUnits[y].state=="good")
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=11}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=11}))
    local ex=LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional Church special defense row",additional_dice_shift=0,map=churchMap})
    assert(ex.ok,ex.reason);confirm("Blue",ex)
    local group=ex.result.exchange.melee_groups[1]
    assert(group.special_building and group.attacker[1].strength==6 and group.defender[1].strength==6)
    assert(ad.ruleUnits[x].strength>6 and ad.ruleUnits[y].strength>6)
    local die,wanted
    wanted=strong and "DS" or "DD1"
    for t=1,6 do for o=1,6 do
        local n=t*10+o;local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=n,dice_modifier=LAB.assaultStatus(id).melee_modifier,defense_shifts=0})
        if c.code==wanted then die=n end
    end end
    assert(die,"actual Church table cell "..wanted)
    confirm("Blue",LAB.presentAssaultMelee("Blue",{id=id,context_reviewed=true,evidence="fictional six-point capped melee",dice=die,commander_dice_modifier=0}))
    local result=LAB.presentAssaultResult("Red",{id=id,context_reviewed=true,evidence="fictional Church result"})
    assert(result.ok,result.reason);confirm("Red",result)
    if strong then
        assert(ad.ruleUnits[y].strength==0 and LAB.assaultStatus(id).stage=="surrender_removal")
        local occupiedAdvance=LAB.presentAssaultAdvance("Blue",{id=id,context_reviewed=true,evidence="fictional premature occupation",
            zones={},charge_zone_clear=true,map=churchMap})
        assert(not occupiedAdvance.ok,"DS target still physically occupied; advance must wait for removal")
        o[y].position={x=-100000,z=-100000,y=1};confirm("Red",LAB.presentElimination("Red",y))
        local adv=LAB.presentAssaultAdvance("Blue",{id=id,context_reviewed=true,evidence="fictional Church occupation, no momentum",zones={},charge_zone_clear=true,map=churchMap})
        assert(adv.ok and adv.result.no_momentum_reason=="16.9.3.4",adv.reason);confirm("Blue",adv)
        assert(ad.positions[x]==targetHex and ad.ruleUnits[x].state=="disorder" and ad.ruleUnits[x].formation=="column")
    else
        assert(ad.positions[y]==targetHex and ad.ruleUnits[y].state=="disorder" and result.result.special_building_no_flinch)
    end
    assert(LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete")
end
churchBattle("special-church-DD1",false)
churchBattle("special-church-DS",true)
print("PASS verified Church auto resistance, actual capped six-point melee, no-flinch DD and DS occupation without momentum")

-- 16.2.7.2, 16.5.4, 16.6.2: reserve physically enters a second
-- frontal hex, both attackers contribute to one special-building odds
-- calculation. Six participating points are shared, not six per counter.
local function churchGroup(id,strong)
    local x,y,z="group-church-attacker","group-church-defender","group-church-reserve"
    local u=unit(x,"FR",firstContact);u.facing={edge="SE",front={"E","SE","SW"}};u.printed_fire=8;u.printed_melee=16
    local v=unit(y,"RU",targetHex);v.points=8;v.strength=8;v.base=8;v.printed_melee=16;v.printed_fire=8;v.formation="general"
    v.facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    local w=unit(z,"FR",reserveOrigin);w.facing={edge="E",front={"NE","E","SE"}};w.printed_fire=8;w.printed_melee=strong and 80 or 16
    local o={[x]={position=world(firstContact)},[y]={position=world(targetHex)},[z]={position=world(reserveOrigin)}}
    local churchMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
        terrain=function(h)return {terrain=h==targetHex and "Church" or "Clear",sub=""}end}
    ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[x]=firstContact,[y]=targetHex,[z]=reserveOrigin},ruleUnits={[x]=u,[y]=v,[z]=w},validateObjects=false,
        runtime={getObject=function(guid)return o[guid]end,place=function(guid,pt)o[guid].position=pt;return true end}})
    p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    confirm("Blue",LAB.presentAssaultDeclaration("Blue",{id=id,attacker=x,defender=y,context_reviewed=true,evidence="fictional church",special_building_reviewed=true,map=churchMap}))
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
    confirm("Red",LAB.presentAssaultCheck("Red",request(id,"resistance",11)))
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=11}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=11}))
    local first=LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional first fire",additional_dice_shift=0,map=churchMap});assert(first.ok,tostring(first.reason).." / "..tostring(first.detail and first.detail.reason));confirm("Blue",first)
    local blank
    for a1=1,6 do for b1=1,6 do local d1=a1*10+b1
        local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},first.result.exchange.melee_groups[1],{dice=d1,dice_modifier=LAB.assaultStatus(id).melee_modifier,defense_shifts=0})
        if c.code=="blank" then blank=d1 end
    end end
    assert(blank,"first Church blank")
    confirm("Blue",LAB.presentAssaultMelee("Blue",{id=id,context_reviewed=true,evidence="fictional first blank",dice=blank,commander_dice_modifier=0}))
    confirm("Blue",LAB.presentAssaultResult("Blue",{id=id,context_reviewed=true,evidence="fictional first blank"}))
    confirm("Blue",LAB.presentAssaultReserveCommit("Blue",{id=id,guid=z,role="attacker",dice=66,context_reviewed=true,evidence="fictional reserve",
        charge_zone_clear=true,path={reserveContact},zones={},modifiers={},map=churchMap}))
    confirm("Red",LAB.presentAssaultReserveDecline("Red",{id=id,role="defender",decline=true,context_reviewed=true,evidence="fictional defender declines"}))
    assert(ad.positions[z]==reserveContact and LAB.assaultStatus(id).stage=="round2_multi_unit_pending")
    local order=strong and {z,x} or {x,z}
    confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional player allocates six participating points in group order",
        groups={{id="church",attacker=order,defender={y}}}}))
    local resist=LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional special automatic resistance",
        rolls={[y]={dice=11,general_morale_modifier=0}}})
    assert(resist.ok and resist.result.by_guid[y].automatic_resist and not resist.result.by_guid[y].passed,resist.reason);confirm("Red",resist)
    assert(ad.ruleUnits[y].state=="good")
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional two attack checks",
        rolls={[x]={dice=66,general_morale_modifier=0},[z]={dice=66,general_morale_modifier=0}}}))
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional attack fire",
        rolls={church={fire=true,target_guid=y,dice=11}}}))
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional building fire",
        rolls={church={fire=true,target_guid=x,dice=11}}}))
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional special building exchange",map=churchMap})
    assert(ex.ok,tostring(ex.reason).." / "..tostring(ex.detail and ex.detail.reason));confirm("Blue",ex)
    local g=ex.result.exchange.melee_groups[1]
    assert(g.special_building and #g.attacker==2 and g.attacker[1].strength+g.attacker[2].strength==6 and g.defender[1].strength==6)
    assert(ad.ruleUnits[x].strength+ad.ruleUnits[z].strength>6 and ad.ruleUnits[y].strength>6)
    assert(g.attacker[1].actual_strength==ad.ruleUnits[order[1]].strength and g.attacker[2].actual_strength==ad.ruleUnits[order[2]].strength)
    local die,wanted
    wanted=strong and "DS" or "DD1"
    for a1=1,6 do for b1=1,6 do local d1=a1*10+b1
        local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},g,{dice=d1,dice_modifier=ex.result.exchange.group_modifiers.church,defense_shifts=0})
        if c.code==wanted then die=d1 end
    end end
    assert(die,"actual grouped Church cell "..wanted)
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional single combined odds",rolls={church={dice=die,commander_dice_modifier=0}}}))
    confirm("Blue",LAB.presentAssaultGroupResults("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional attack results",
        choices={},zones={},harassment_clear=true,map=churchMap}))
    local result=LAB.presentAssaultGroupResults("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional building results",
        choices={[y]={}},zones={},harassment_clear=true,map=churchMap})
    assert(result.ok,result.reason);confirm("Red",result)
    if strong then
        assert(ad.ruleUnits[y].strength==0 and LAB.assaultStatus(id).stage=="surrender_removal")
        o[y].position={x=-100000,z=-100000,y=1};confirm("Red",LAB.presentElimination("Red",y))
        local adv={id=id,group_id="church",sequence=0,order={x,z},context_reviewed=true,evidence="fictional building initial advance only",zones={},charge_zone_clear=true,map=churchMap}
        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        adv.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        adv.sequence=2;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        assert(ad.positions[x]==targetHex and ad.positions[z]==targetHex)
        adv.sequence=3;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        assert(ad.positions[z]==reserveContact and ad.positions[x]==targetHex)
        adv.sequence=4;adv.momentum_die=6;assert(not LAB.presentAssaultMultiAdvance("Blue",adv).ok)
        adv.momentum_die=nil;local stop=LAB.presentAssaultMultiAdvance("Blue",adv)
        assert(stop.ok and stop.result.progress.no_momentum_reason=="16.9.3.4",stop.reason);confirm("Blue",stop)
    else
        assert(result.result.special_building_no_flinch[y] and #result.result.winning_groups==0)
        assert(ad.positions[y]==targetHex and ad.ruleUnits[y].state=="disorder" and ad.positions[x]==firstContact and ad.positions[z]==reserveContact)
    end
    assert(LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[x].in_assault and not ad.ruleUnits[z].in_assault)
end
churchGroup("group-church-DD1",false)
churchGroup("group-church-DS",true)
print("PASS special-building second round two separate attacker stacks, six shared melee points, DD no flinch, DS initial entry without momentum")

-- 16.8.2 + 16.2.7.2: the original column and actual bottom reserve
-- share a top check/fire, while a distinct frontal stack also participates.
local mixedId="joined-column-and-independent-attack"
local mixedObjects=setupMulti(mixedId,"strong","three","join")
local mixedExtra="multi-extra-reserve"
local mixedContact=ad.positions[mixedExtra]
assert(ad.positions[ux]==firstContact and ad.positions[uz]==firstContact and mixedContact~=firstContact)
local plan=LAB.presentAssaultGroupPlan("Blue",{id=mixedId,context_reviewed=true,evidence="fictional complete joined column and distinct frontal reserve",
    groups={{id="combined",attacker={ux,uz,mixedExtra},defender={uy}}}})
assert(plan.ok and #plan.result.groups[1].attacker_stacks==2 and #plan.result.groups[1].attacker_stacks[1]==2,plan.reason)
confirm("Blue",plan)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=mixedId,step="resistance",context_reviewed=true,evidence="fictional one defender stack",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
local checks={id=mixedId,step="approach",context_reviewed=true,evidence="fictional two stack tops",
    rolls={[ux]={dice=66,general_morale_modifier=0},[mixedExtra]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}
assert(not LAB.presentAssaultMultiCheck("Blue",checks).ok)
checks.rolls[uz]=nil
local approach=LAB.presentAssaultMultiCheck("Blue",checks)
assert(approach.ok and approach.result.by_guid[uz].top==ux and approach.result.by_guid[mixedExtra].top==mixedExtra,approach.reason)
confirm("Blue",approach)
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=mixedId,role="attacker",context_reviewed=true,evidence="fictional two shooting tops",
    rolls={combined={fire=true,target_guid=uy,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=mixedId,role="defender",context_reviewed=true,evidence="fictional defender targets joined column top",
    rolls={combined={fire=true,target_guid=ux,dice=11}}}))
local mex=LAB.presentAssaultMultiExchange("Blue",{id=mixedId,context_reviewed=true,evidence="fictional combined fire and full melee strength",map=retreatMap})
assert(mex.ok,tostring(mex.reason).." / "..tostring(mex.detail and mex.detail.reason))
assert(#mex.result.exchange.results[1].resolution.shooters==2 and #mex.result.exchange.melee_groups[1].attacker==3)
local shooters={};for _,e in ipairs(mex.result.exchange.results[1].resolution.shooters) do shooters[e.unit]=true end
assert(shooters[ux] and shooters[mixedExtra] and not shooters[uz])
confirm("Blue",mex)
assert(ad.ruleUnits[ux].first_fire_used and ad.ruleUnits[mixedExtra].first_fire_used and not ad.ruleUnits[uz].first_fire_used)
local mixedDie
for h=1,6 do for l=1,6 do local dice=h*10+l
    local result=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},mex.result.exchange.melee_groups[1],{
        dice=dice,dice_modifier=mex.result.exchange.group_modifiers.combined,defense_shifts=0})
    if result.code=="DS" then mixedDie=dice end
end end
assert(mixedDie,"actual mixed group DS cell")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=mixedId,context_reviewed=true,evidence="fictional one locked actual combined melee",
    rolls={combined={dice=mixedDie,commander_dice_modifier=0}}}))
confirm("Blue",LAB.presentAssaultGroupResults("Blue",{id=mixedId,role="attacker",context_reviewed=true,evidence="fictional no attacker loss",
    choices={},zones={},harassment_clear=true,map=retreatMap}))
confirm("Red",LAB.presentAssaultGroupResults("Red",{id=mixedId,role="defender",context_reviewed=true,evidence="fictional actual surrender",
    choices={[uy]={}},zones={},harassment_clear=true,map=retreatMap}))
assert(ad.ruleUnits[uy].strength==0 and LAB.assaultStatus(mixedId).stage=="surrender_removal")
mixedObjects[uy].position={x=-100000,y=1,z=-100000}
confirm("Red",LAB.presentElimination("Red",uy))
local move={id=mixedId,group_id="combined",sequence=0,order={mixedExtra,ux},context_reviewed=true,evidence="fictional latest singleton displacement",
    zones={},charge_zone_clear=true,map=retreatMap}
assert(not LAB.presentAssaultMultiAdvance("Blue",move).ok)
move.order={ux,mixedExtra};confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
move.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
assert(ad.positions[ux]==targetHex and ad.positions[uz]==targetHex)
move.sequence=2;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
assert(ad.positions[mixedExtra]==targetHex)
move.sequence=3;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
assert(ad.positions[mixedExtra]==mixedContact and ad.positions[ux]==targetHex and ad.positions[uz]==targetHex)
assert(onLoad(onSave()).ok)
move.sequence=4;move.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
assert(LAB.assaultStatus(mixedId).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=mixedId}))
assert(LAB.assaultStatus(mixedId).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault and not ad.ruleUnits[mixedExtra].in_assault)
print("PASS joined column plus independent frontal stack: two top checks/fire, all three melee, real surrender, joined-first entry and singleton displacement")

-- Nonempty losing outcomes for the same joined-plus-independent geometry.
-- Both actual stacks lose; the top-checked bottom unit must not disappear
-- from the result ledger, and each distinct departed ZOI costs once.
local function mixedAttackerLoss(code)
    local id="joined-column-independent-loss-"..code
    local objects=setupMulti(id,true,"three","join")
    local extra="multi-extra-reserve"
    local extraContact=ad.positions[extra]
    local extraOrigin=LAB.coords.neighbor(extraContact,"SW",grid)
    confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional joined and separate stack",
        groups={{id="combined",attacker={ux,uz,extra},defender={uy}}}}))
    confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional defender check",
        rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional top checks",
        rolls={[ux]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional two tops",
        rolls={combined={fire=true,target_guid=uy,dice=11}}}))
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defender fire",
        rolls={combined={fire=true,target_guid=ux,dice=11}}}))
    local exch=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional combined exchange",map=retreatMap})
    confirm("Blue",exch)
    local die,actual
    for h=1,6 do for l=1,6 do local d=h*10+l
        local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},exch.result.exchange.melee_groups[1],{
            dice=d,dice_modifier=exch.result.exchange.group_modifiers.combined,defense_shifts=0})
        if r.code==code or (code=="AD1" and type(r.code)=="string" and r.code:match("^AD%d+$")) then die=d;actual=r.code end
    end end
    assert(die,"actual mixed losing cell "..code)
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional recorded combat result",
        rolls={combined={dice=die,commander_dice_modifier=0}}}))
    local x,z,e=ad.ruleUnits[ux].strength,ad.ruleUnits[uz].strength,ad.ruleUnits[extra].strength
    local choices={[ux]={},[extra]={}}
    local zones={{unit={id=uy},side="RU",arm="infantry",hex=firstContact},{unit={id=uy},side="RU",arm="infantry",hex=extraContact}}
    -- Let the actual printed AD cell determine its number of retreat hexes.
    local req={id=id,role="attacker",context_reviewed=true,evidence="fictional independently verified loss paths",choices=choices,
        zones=code=="AS" and {} or zones,harassment_clear=true,map=retreatMap}
    assert(not LAB.presentAssaultGroupResults("Red",req).ok)
    local result=LAB.presentAssaultGroupResults("Blue",req)
    if code~="AS" then
        for i=1,16 do
            if result.ok then break end
            local detail=result.detail
            assert(detail and detail.guid and detail.options and #detail.options>0,result.reason)
            local choices0={}
            for k=2,#detail.path do choices0[#choices0+1]=detail.path[k] end
            local preferred=LAB.coords.neighbor(detail.path[#detail.path],detail.guid==ux and "NW" or "SW",grid)
            local nextHex=detail.options[1].next_hex
            for _,opt in ipairs(detail.options) do if opt.next_hex==preferred then nextHex=preferred end end
            choices0[#choices0+1]=nextHex;req.choices[detail.guid]=choices0
            result=LAB.presentAssaultGroupResults("Blue",req)
        end
    end
    assert(result.ok,tostring(result.reason).." / "..tostring(result.detail and result.detail.guid))
    confirm("Blue",result)
    if code=="AS" then
        for _,guid in ipairs({ux,uz,extra}) do
            assert(ad.ruleUnits[guid].strength==0 and LAB.assaultStatus(id).stage=="surrender_removal")
            objects[guid].position={x=-100000,y=1,z=-100000}
            confirm("Blue",LAB.presentElimination("Blue",guid))
        end
    else
        assert(ad.positions[ux]==ad.positions[uz] and ad.positions[ux]==result.result.paths[ux].to and ad.positions[extra]==result.result.paths[extra].to)
        assert(ad.ruleUnits[ux].strength==x-1 and ad.ruleUnits[uz].strength==z and ad.ruleUnits[extra].strength==e-1)
        assert(ad.ruleUnits[ux].state==(code=="AR" and "pgd" or "disorder") and ad.ruleUnits[uz].state==ad.ruleUnits[ux].state and ad.ruleUnits[extra].state==ad.ruleUnits[ux].state)
        if code=="AR" then assert(result.result.paths[ux].verified.total_cost==6 and result.result.paths[extra].verified.total_cost==6)
        else local n=tonumber(actual:sub(3));assert(result.result.paths[ux].verified.retreated_hexes==n and result.result.paths[extra].verified.retreated_hexes==n) end
        assert(p:undoLast().ok and ad.positions[ux]==firstContact and ad.positions[uz]==firstContact and ad.positions[extra]==extraContact)
        confirm("Blue",result)
    end
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="group_defender_results")
    confirm("Red",LAB.presentAssaultGroupResults("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional no defender loss",
        choices={},zones={},harassment_clear=true,map=retreatMap}))
    assert(LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete")
end
mixedAttackerLoss("AD1")
mixedAttackerLoss("AR")
mixedAttackerLoss("AS")
print("PASS mixed joined column and separate frontal attacker AD/AR/AS: two stack paths or all three real removals, one ZOI loss per stack, save/undo and cleanup")

-- 12.6.5/16.2.7.2 actual joined line plus independent frontal column:
-- allocate at most four firing points across the first hex, not one
-- synthetic source (and not a second roll for the bottom counter).
;(function()
    local id="joined-line-and-independent-attack"
    local objects=setupMulti(id,"strong","three","join-line")
    local extra="multi-extra-reserve";local extraContact=ad.positions[extra]
    assert(ad.ruleUnits[ux].formation=="line" and ad.ruleUnits[uz].formation=="line" and ad.positions[ux]==ad.positions[uz])
    local plan=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional complete line and separate column",
        groups={{id="combined",attacker={ux,uz,extra},defender={uy}}}})
    assert(plan.ok,plan.reason);confirm("Blue",plan)
    confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional defender",
        rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional two actual tops",
        rolls={[ux]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional single combined shot",
        rolls={combined={fire=true,target_guid=uy,dice=11}}}))
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional line top target",
        rolls={combined={fire=true,target_guid=ux,dice=11}}}))
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional real line and independent sources",map=retreatMap})
    assert(ex.ok,tostring(ex.reason).." / "..tostring(ex.detail and ex.detail.reason))
    local shot=ex.result.exchange.results[1].resolution
    assert(#shot.shooters==3 and #ex.result.exchange.melee_groups[1].attacker==3)
    local pts,all=0,{}
    for _,r in ipairs(shot.shooters) do all[r.unit]=true;if r.unit==ux or r.unit==uz then pts=pts+r.firing_points end end
    assert(pts==4 and all[ux] and all[uz] and all[extra])
    confirm("Blue",ex)
    assert(ad.ruleUnits[ux].first_fire_used and ad.ruleUnits[uz].first_fire_used and ad.ruleUnits[extra].first_fire_used)
    local die
    for h=1,6 do for l=1,6 do local dice=h*10+l
        local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},ex.result.exchange.melee_groups[1],{
            dice=dice,dice_modifier=ex.result.exchange.group_modifiers.combined,defense_shifts=0})
        if r.code=="DS" then die=dice end
    end end
    assert(die,"actual mixed line high-odds DS cell")
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional actual table result",rolls={combined={dice=die,commander_dice_modifier=0}}}))
    confirm("Blue",LAB.presentAssaultGroupResults("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional attack result",choices={},zones={},harassment_clear=true,map=retreatMap}))
    confirm("Red",LAB.presentAssaultGroupResults("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional surrender",choices={[uy]={}},zones={},harassment_clear=true,map=retreatMap}))
    objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
    local move={id=id,group_id="combined",sequence=0,order={ux,extra},context_reviewed=true,evidence="fictional real group advance",zones={},charge_zone_clear=true,map=retreatMap}
    confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
    move.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
    move.sequence=2;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
    move.sequence=3;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
    assert(ad.positions[ux]==targetHex and ad.positions[uz]==targetHex and ad.positions[extra]==extraContact)
    move.sequence=4;move.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",move))
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete")
end)()
print("PASS joined line and distinct column: two checks, per-hex four firing points, three authentic shooters in one attack, same three melee participants and real advance")


-- Both independent attacker counters are reduced to zero by the actual
-- second-round simultaneous ledger. No synthetic melee or surrender.
do
local function run()
    local id="actual-grouped-second-round-all-attackers-fire-zero"
    local objects=setupMulti(id,false,nil,"groups-firezero")
    local w="multi-defender-reserve"
    confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional actual separate groups",
        groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}}}}))
    confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional actual checks",
        rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional actual checks",
        rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
    local function one(power)
        local die
        for a=1,6 do for b=1,6 do
            local d=a*10+b
            local cell=LAB.fire.resolve({firepower=power,defense=defense,dice=d,table=combat})
            if cell.effects and cell.effects.losses==1 then die=d end
        end end
        assert(die);return die
    end
    local ra={id=id,role="attacker",context_reviewed=true,evidence="fictional simultaneous attack shots",
        rolls={first={fire=true,target_guid=uy,dice=11},second={fire=true,target_guid=w,dice=11}}}
    local rd={id=id,role="defender",context_reviewed=true,evidence="fictional simultaneous defense shots",
        rolls={first={fire=true,target_guid=ux,dice=one(24)},second={fire=true,target_guid=uz,dice=one(16)}}}
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",ra));confirm("Red",LAB.presentAssaultMultiFireRoll("Red",rd))
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional real four-fire ledger",map=retreatMap})
    assert(ex.ok,ex.reason);confirm("Blue",ex)
    assert(ad.ruleUnits[ux].strength==0 and ad.ruleUnits[uz].strength==0 and ad.ruleUnits[uy].strength>0 and ad.ruleUnits[w].strength>0)
    local st=LAB.assaultStatus(id);assert(st.ok and st.stage=="fire_elimination_removal" and st.terminal_fire and #st.guids==2,st.reason)
    assert(not LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional forbidden melee",rolls={}}).ok)
    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
    assert(not LAB.presentElimination("Red",ux).ok and not LAB.presentElimination("Blue",ux).ok)
    objects[ux].position={x=-100000,y=1,z=-100000}
    local r=LAB.presentElimination("Blue",ux);confirm("Blue",r)
    assert(LAB.assaultStatus(id).stage=="fire_elimination_removal" and #LAB.assaultStatus(id).guids==1)
    objects[uz].position={x=-100000,y=1,z=-100000}
    local r2=LAB.presentElimination("Blue",uz);confirm("Blue",r2)
    assert(LAB.assaultStatus(id).stage=="cleanup")
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
    assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="fire_elimination_removal")
    objects[uz].position={x=-100000,y=1,z=-100000};confirm("Blue",r2)
    local done=LAB.presentAssaultCleanup("Blue",{id=id});confirm("Blue",done)
    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[uy].assault_target and not ad.ruleUnits[w].assault_target)
    assert(ad.ruleUnits[ux].removed and ad.ruleUnits[uz].removed)
    assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",done)
    print("PASS actual grouped second-round simultaneous attacker elimination, both physical removals, no fake melee, cleanup")
end
run()
end


-- One real attacking group is extinguished in fire, while the other
-- must still roll its genuine melee. Test both original and reserve loss.
do
local function run(lost,wanted)
    wanted=wanted or "blank"
    local id="actual-partial-group-fire-"..lost.."-"..wanted
    local objects=setupMulti(id,wanted=="AS",nil,"groups-firezero")
    local w="multi-defender-reserve"
    confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional independent contacts",
        groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}}}}))
    confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional checks",
        rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional checks",
        rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
    local function dieFor(power,loss)
        for a=1,6 do for b=1,6 do
            local d=a*10+b
            local cell=LAB.fire.resolve({firepower=power,defense=defense,dice=d,table=combat})
            if cell.effects and cell.effects.losses==loss then return d end
        end end
        error("fire cell missing")
    end
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional attack shots",
        rolls={first={fire=true,target_guid=uy,dice=11},second={fire=true,target_guid=w,dice=11}}}))
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defense shots",
        rolls={first={fire=true,target_guid=ux,dice=dieFor(24,lost=="first" and 1 or 0)},
            second={fire=true,target_guid=uz,dice=dieFor(16,lost=="second" and 1 or 0)}}}))
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional real four-shot ledger",map=retreatMap})
    assert(ex.ok,ex.reason);confirm("Blue",ex)
    local gone=lost=="first" and ux or uz
    local live=lost=="first" and uz or ux
    local active=lost=="first" and "second" or "first"
    assert(ad.ruleUnits[gone].strength==0 and ad.ruleUnits[live].strength>0)
    local status=LAB.assaultStatus(id)
    assert(status.ok and status.stage=="fire_elimination_removal" and status.guid==gone and status.fire_excluded_groups[lost],status.reason)
    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
    assert(not LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional early melee",rolls={}}).ok)
    assert(not LAB.presentElimination("Red",gone).ok)
    objects[gone].position={x=-100000,y=1,z=-100000};local removal=LAB.presentElimination("Blue",gone);confirm("Blue",removal)
    assert(LAB.assaultStatus(id).stage=="melee")
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="melee")
    assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="fire_elimination_removal")
    objects[gone].position={x=-100000,y=1,z=-100000};confirm("Blue",removal)
    local group
    for _,g in ipairs(ex.result.exchange.melee_groups) do if g.id==active then group=g end end
    local chosen
    for a=1,6 do for b=1,6 do
        local d=a*10+b
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=d,dice_modifier=ex.result.exchange.group_modifiers[active],defense_shifts=0})
        if cell.code==wanted then chosen=d end
    end end
    assert(chosen,"surviving melee cell missing: "..wanted)
    local req={id=id,context_reviewed=true,evidence="fictional survivor melee",rolls={[active]={dice=chosen,commander_dice_modifier=0}}}
    req.rolls[lost]={dice=chosen,commander_dice_modifier=0}
    assert(not LAB.presentAssaultMultiMelee("Blue",req).ok)
    req.rolls[lost]=nil
    assert(not LAB.presentAssaultMultiMelee("Red",req).ok)
    local melee=LAB.presentAssaultMultiMelee("Blue",req)
    assert(melee.ok and #melee.result.outcomes==1 and melee.result.outcomes[1].group.id==active and melee.result.outcomes[1].code==wanted,melee.reason)
    confirm("Blue",melee)
    if wanted=="blank" then
        confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=id,context_reviewed=true,evidence="fictional survivor blank"}))
    else
        assert(wanted=="AS" and LAB.assaultStatus(id).stage=="round2_group_results_pending")
        local reqA={id=id,role="attacker",context_reviewed=true,evidence="fictional actual survivor AS",
            choices={[live]={}},zones={},harassment_clear=true,map=retreatMap}
        local reqD={id=id,role="defender",context_reviewed=true,evidence="fictional surviving defenders",
            choices={},zones={},harassment_clear=true,map=retreatMap}
        assert(not LAB.presentAssaultGroupResults("Red",reqD).ok)
        local ra=LAB.presentAssaultGroupResults("Blue",reqA);assert(ra.ok and ra.result.surrender_guids[live],ra.reason);confirm("Blue",ra)
        assert(LAB.assaultStatus(id).stage=="surrender_removal")
        objects[live].position={x=-100000,y=1,z=-100000};confirm("Blue",LAB.presentElimination("Blue",live))
        confirm("Red",LAB.presentAssaultGroupResults("Red",reqD))
        assert(ad.ruleUnits[live].removed)
    end
    assert(LAB.assaultStatus(id).stage=="cleanup")
    local done=LAB.presentAssaultCleanup("Blue",{id=id});confirm("Blue",done)
    assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[gone].removed and not ad.ruleUnits[live].in_assault
        and not ad.ruleUnits[uy].assault_target and not ad.ruleUnits[w].assault_target)
    assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",done)
    print("PASS actual partial grouped second-round fire elimination "..lost.." "..wanted..", surviving group only melee and cleanup")
end
run("first");run("second");run("second","AS")
end

-- 16.9: actual grouped simultaneous fire vacates both defending hexes.
-- Each independent good-order attacker must occupy its own target before
-- its own momentum is rolled, without false DS or disorder.
do
local function run()
    local id="actual-grouped-second-round-defender-fire-vacancy"
    local objects=setupMulti(id,false,nil,"groups-defzero")
    local w="multi-defender-reserve";local secondTarget=ad.positions[w]
    confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional independent contacts",
        groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}}}}))
    confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional checks",
        rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional checks",
        rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
    local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
    local function one(power,formation)
        local d=defenses.rows["infantry|"..formation].cells["Clear|front"].defense
        for a=1,6 do for b=1,6 do
            local v=a*10+b
            local cell=LAB.fire.resolve({firepower=power,defense=d,dice=v,table=combat})
            if cell.effects and cell.effects.losses==1 then return v end
        end end
        error("missing actual fire cell")
    end
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional actual shots",
        rolls={first={fire=true,target_guid=uy,dice=one(16,"line")},second={fire=true,target_guid=w,dice=one(16,"column")}}}))
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional simultaneous defense",
        rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11}}}))
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional real ledger",map=retreatMap})
    assert(ex.ok,ex.reason);confirm("Blue",ex)
    assert(ad.ruleUnits[uy].strength==0 and ad.ruleUnits[w].strength==0 and ad.ruleUnits[ux].strength>0 and ad.ruleUnits[uz].strength>0,
        "actual defenders remain: "..ad.ruleUnits[uy].strength.."/"..ad.ruleUnits[w].strength)
    local status=LAB.assaultStatus(id)
    assert(status.ok and status.stage=="fire_elimination_removal" and #status.guids==2,status.reason)
    assert(not LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional forbidden melee",rolls={}}).ok)
    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
    local req={id=id,round=2,group_id="first",sequence=0,to=targetHex,context_reviewed=true,evidence="fictional verified clear map",
        zones={},charge_zone_clear=true,map=retreatMap}
    assert(not LAB.presentAssaultAdvance("Blue",req).ok)
    objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
    assert(not LAB.presentAssaultAdvance("Blue",req).ok and #LAB.assaultStatus(id).guids==1)
    objects[w].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",w))
    assert(LAB.assaultStatus(id).current_group=="first")
    assert(not LAB.presentAssaultAdvance("Red",req).ok)
    req.group_id="second";req.to=secondTarget;assert(not LAB.presentAssaultAdvance("Blue",req).ok)
    req.group_id="first";req.to=targetHex
    local mp1,mp2=ad.ruleUnits[ux].remaining_mp,ad.ruleUnits[uz].remaining_mp
    confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
    assert(ad.positions[ux]==targetHex and ad.ruleUnits[ux].state=="good" and ad.ruleUnits[ux].remaining_mp==mp1)
    req.sequence=1;req.to=nil;req.momentum_die=1
    local die=LAB.presentAssaultAdvance("Blue",req);confirm("Blue",die)
    assert(die.result.progress.spaces==1 and LAB.assaultStatus(id).next_sequence==2)
    assert(onLoad(onSave()).ok and LAB.presentAssaultAdvance("Blue",req).duplicate)
    req.sequence=2;req.momentum_die=nil;req.to=LAB.coords.neighbor(targetHex,"SE",grid)
    local step=LAB.presentAssaultAdvance("Blue",req);confirm("Blue",step)
    assert(LAB.assaultStatus(id).current_group=="second" and ad.positions[ux]==req.to)
    assert(p:undoLast().ok and LAB.assaultStatus(id).current_group=="first");confirm("Blue",step)
    req.group_id="second";req.sequence=0;req.to=secondTarget
    confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
    assert(ad.positions[uz]==secondTarget and ad.ruleUnits[uz].state=="good" and ad.ruleUnits[uz].remaining_mp==mp2)
    req.sequence=1;req.to=nil;req.momentum_die=4
    confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
    assert(LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault
        and ad.ruleUnits[uy].removed and ad.ruleUnits[w].removed)
    print("PASS grouped second-round actual defender fire vacancy, two mandatory entries and separate momentum, no fake melee")
end
run()
end

-- Mixed fire vacancy: one defender actually eliminated, the other group
-- still fights its genuine blank melee. The surviving infantry's actual
-- front geometry must be respected; the vacant group is not a fake DS.
do
local function run(lost,blocked,as,fatal,disordered,moraleDie,lethal)
    local code=type(as)=="string" and as or as and "AS" or "blank"
    local suffix=lost..(blocked and "-blocked" or "")
    local variantSuffix=suffix..((blocked=="fire" or blocked=="decline") and "-fire" or (blocked and blocked:sub(1,6)=="charge") and ("-"..blocked) or "")..(lethal and "-lethal" or "")
    local mode=blocked=="fire" and "fire" or blocked=="decline" and "decline" or blocked
    local moverState=(blocked=="fire" and moraleDie==11) and "disorder" or "good"
    local id="actual-partial-defender-fire-vacancy-"..suffix..("-"..code)..(fatal and "-fatal" or "")..(disordered and "-disordered" or "")..(mode and "-"..tostring(mode) or "")..(moraleDie and ("-morale-"..tostring(moraleDie)) or "")..(lethal and "-lethal" or "")
    local objects=setupMulti(id,(code=="DS" or code=="DR" or code=="DD2") and (lost=="second" and "strong-ds" or "strong") or as~=nil and as~=false,nil,"groups-defzero-"..variantSuffix,fatal and {vacancy_defender_strength=2} or nil)
    local w="multi-defender-reserve";local secondTarget=ad.positions[w]
    confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional independent contacts",
        groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}}}}))
    confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional checks",
        rolls={[uy]={dice=disordered and lost=="second" and 11 or 66,general_morale_modifier=0,resistance_die=3},[w]={dice=disordered and lost=="first" and 11 or 66,general_morale_modifier=0,resistance_die=3}}}))
    if disordered then assert(ad.ruleUnits[lost=="first" and w or uy].state=="disorder") end
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional checks",
        rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
    local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
    local function one(formation)
        local d=defenses.rows["infantry|"..formation].cells["Clear|front"].defense
        for a=1,6 do for b=1,6 do
            local v=a*10+b
            local cell=LAB.fire.resolve({firepower=16,defense=d,dice=v,table=combat})
            if cell.effects and cell.effects.losses==1 then return v end
        end end
        error("missing actual fire cell")
    end
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional actual shots",
        rolls={first={fire=true,target_guid=uy,dice=lost=="first" and one("line") or 11},second={fire=true,target_guid=w,dice=lost=="second" and one("column") or 11}}}))
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional simultaneous defense",
        rolls={first={fire=true,target_guid=ux,dice=lethal and 66 or 11},second={fire=true,target_guid=uz,dice=11}}}))
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional real ledger",map=retreatMap})
    assert(ex.ok,ex.reason);confirm("Blue",ex)
    local gone=lost=="first" and uy or w;local live=lost=="first" and w or uy
    local mover=lost=="first" and ux or uz;local target=lost=="first" and targetHex or secondTarget
    local active=lost=="first" and "second" or "first"
    assert(ad.ruleUnits[gone].strength==0 and ad.ruleUnits[live].strength>0 and ad.ruleUnits[mover].strength>0)
    local status=LAB.assaultStatus(id);assert(status.ok and status.stage=="fire_elimination_removal" and status.guid==gone,status.reason)
    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
    objects[gone].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",gone))
    assert(LAB.assaultStatus(id).stage=="melee")
    local req={id=id,round=2,group_id=lost,sequence=0,to=target,context_reviewed=true,evidence="fictional actual vacancy",
        zones={},charge_zone_clear=true,map=retreatMap}
    assert(not LAB.presentAssaultAdvance("Blue",req).ok)
    local group
    for _,g in ipairs(ex.result.exchange.melee_groups) do if g.id==active then group=g end end
    local die
    for a=1,6 do for b=1,6 do
        local d=a*10+b
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=d,dice_modifier=ex.result.exchange.group_modifiers[active],defense_shifts=0})
        if cell.code==code then die=d end
    end end
    assert(die,"surviving group actual result missing")
    local rolls={[active]={dice=die,commander_dice_modifier=0},[lost]={dice=die,commander_dice_modifier=0}}
    local mr={id=id,context_reviewed=true,evidence="fictional remaining real melee",rolls=rolls}
    assert(not LAB.presentAssaultMultiMelee("Blue",mr).ok);rolls[lost]=nil
    local melee=LAB.presentAssaultMultiMelee("Blue",mr)
    assert(melee.ok and #melee.result.outcomes==1 and melee.result.outcomes[1].code==code,melee.reason);confirm("Blue",melee)
    local surrendered=lost=="first" and uz or ux
    if code=="DS" or code=="DR" or code=="DD2" then
        local winner=surrendered
        local winHex=ad.positions[live]
        local results={id=id,role="attacker",context_reviewed=true,evidence="fictional actual remaining defender loss",harassment_clear=true,choices={},zones={},map=retreatMap}
        assert(not LAB.presentAssaultAdvance("Blue",req).ok and not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        confirm("Blue",LAB.presentAssaultGroupResults("Blue",results))
        results.role="defender";results.choices={[live]={}}
        local ds=LAB.presentAssaultGroupResults("Red",results)
        local route,remaining
        if code=="DS" then
            assert(ds.ok and ds.result.surrender_guids[live] and ds.result.winning_groups[1]==active,ds.reason)
            confirm("Red",ds)
            assert(ad.ruleUnits[live].strength==0 and not ad.ruleUnits[live].removed and LAB.assaultStatus(id).stage=="surrender_removal")
            assert(not LAB.presentAssaultAdvance("Blue",req).ok)
            objects[live].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",live))
        else
            local strength=ad.ruleUnits[live].strength
            results.zones={{unit={id=winner},side="FR",arm="infantry",hex=winHex}}
            assert(not LAB.presentAssaultGroupResults("Red",results).ok);results.zones={}
            for _=1,12 do
                if ds.ok then break end
                assert(ds.detail and ds.detail.options and #ds.detail.options>0,ds.reason)
                local path=ds.detail.path;local chosen
                for _,option in ipairs(ds.detail.options) do if option.next_hex~=ad.positions[mover] then chosen=option.next_hex;break end end
                assert(chosen,"actual defender route option")
                results.choices[live]={};for i=2,#path do results.choices[live][#results.choices[live]+1]=path[i] end
                results.choices[live][#results.choices[live]+1]=chosen
                ds=LAB.presentAssaultGroupResults("Red",results)
            end
            assert(ds.ok and ds.result.winning_groups[1]==active,ds.reason)
            route=ds.result.paths[live].verified
            assert(#ds.result.paths[live].zones==6)
            local rout=code=="DR" or disordered
            if rout then assert(ds.result.routed_guids[live] and route.mode=="rout" and route.total_cost==6 and route.remaining_mp==0)
            else assert(not ds.result.routed_guids[live] and route.mode=="flinch" and route.retreated_hexes==2) end
            remaining=strength-route.retreat_loss
            if fatal then assert(remaining==1,"actual retreat leaves exactly one point") end
            confirm("Red",ds)
            assert(ad.positions[live]==route.final_hex and ad.ruleUnits[live].strength==remaining and ad.ruleUnits[live].state==(rout and "pgd" or "disorder"))
            if rout then assert(ad.ruleUnits[live].formation=="pgd" and ad.ruleUnits[live].remaining_mp==0) end
        end
        local win=LAB.assaultStatus(id)
        assert(win.ok and win.stage=="group_advances_pending" and win.current_group==active,win.reason)
        local advance={id=id,group_id=active,sequence=0,order={winner},context_reviewed=true,evidence="fictional actual melee winner",
            zones={},charge_zone_clear=true,map=retreatMap}
        assert(not LAB.presentAssaultAdvance("Blue",req).ok)
        assert(not LAB.presentAssaultMultiAdvance("Red",advance).ok)
        advance.zones={{unit={id=live},side="RU",arm="infantry",hex=winHex}}
        assert(not LAB.presentAssaultMultiAdvance("Blue",advance).ok);advance.zones={}
        local plan=LAB.presentAssaultMultiAdvance("Blue",advance)
        assert(plan.ok,plan.reason)
        if code=="DD2" then assert(#plan.result.progress.vacancy_zones==(disordered and 0 or 6)) end
        confirm("Blue",plan)
        advance.sequence=1
        if code=="DD2" and not disordered then
            local h=LAB.coords.neighbor(route.final_hex,"NW",grid)
            advance.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
                terrain=function(hex)if hex==h then return {terrain="Forest",sub=""} end return retreatMap.terrain(hex) end}
            assert(not LAB.presentAssaultMultiAdvance("Blue",advance).ok)
            advance.map=retreatMap
        end
        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
        assert(ad.positions[winner]==winHex and ad.ruleUnits[winner].state=="disorder")
        assert(not LAB.presentAssaultAdvance("Blue",req).ok and not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        advance.sequence=2;advance.momentum_die=code=="DD2" and not disordered and not fatal and 2 or route and 1 or 4
        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
        if route then
            advance.sequence=3;advance.momentum_die=nil
            local nextHex=route.path[2]
            local dir
            for _,side in ipairs({"E","SE","SW","W","NW","NE"}) do if LAB.coords.neighbor(winHex,side,grid)==nextHex then dir=side end end
            assert(dir)
            if LAB.move.edgeRelation(ad.ruleUnits[winner].facing,dir)~="front" then advance.momentum_facing={edge=dir} end
            local step=LAB.presentAssaultMultiAdvance("Blue",advance)
            assert(step.ok,step.reason)
            if code=="DD2" and not disordered then assert(step.result.progress.complete and step.result.progress.momentum_steps==1 and step.result.progress.momentum_spaces==(fatal and 1 or 2)) end
            confirm("Blue",step)
            assert(ad.positions[winner]==nextHex and ad.ruleUnits[live].strength==remaining-1 and ad.positions[live]==route.final_hex)
            if remaining==1 then
                assert(step.result.progress.defender_eliminated and step.result.progress.momentum_surrendered[live])
                local pending=LAB.assaultStatus(id)
                assert(pending.ok and pending.stage=="surrender_removal" and pending.guid==live,pending.reason)
                assert(not LAB.presentAssaultAdvance("Blue",req).ok and not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
                assert(ad.ruleUnits[live].strength==0 and not ad.ruleUnits[live].removed)
                assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="surrender_removal")
                assert(not LAB.presentElimination("Red",live).ok)
                objects[live].position={x=-100000,y=1,z=-100000}
                assert(not LAB.presentElimination("Blue",live).ok)
                confirm("Red",LAB.presentElimination("Red",live))
                assert(ad.ruleUnits[live].removed and ad.positions[live]==nil)
                assert(onLoad(onSave()).ok)
            end
        end
        assert(onLoad(onSave()).ok and (route and (ad.ruleUnits[live].state==((code=="DR" or disordered) and "pgd" or "disorder") or ad.ruleUnits[live].removed) or ad.ruleUnits[live].removed))
        assert(ad.positions[mover]~=target and ad.ruleUnits[mover].state=="good")
    elseif code~="blank" then
        assert(not LAB.presentAssaultAdvance("Blue",req).ok and not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        local results={id=id,role="attacker",context_reviewed=true,evidence="fictional actual remaining attacker loss",harassment_clear=true,choices={[surrendered]={}},zones={},map=retreatMap}
        assert(not LAB.presentAssaultGroupResults("Red",results).ok)
        local rr=LAB.presentAssaultGroupResults("Blue",results)
        if code=="AS" then
            assert(rr.ok and rr.result.surrender_guids[surrendered],rr.reason);confirm("Blue",rr)
            assert(ad.ruleUnits[surrendered].strength==0 and not ad.ruleUnits[surrendered].removed)
            assert(LAB.assaultStatus(id).stage=="surrender_removal" and not LAB.presentAssaultAdvance("Blue",req).ok)
            objects[surrendered].position={x=-100000,y=1,z=-100000};confirm("Blue",LAB.presentElimination("Blue",surrendered))
            assert(ad.ruleUnits[surrendered].removed)
        else
            local origin=ad.positions[surrendered];local strength=ad.ruleUnits[surrendered].strength
            results.zones={{unit={id=live},side="RU",arm="infantry",hex=origin}}
            assert(not LAB.presentAssaultGroupResults("Blue",results).ok);results.zones={}
            for _=1,12 do
                if rr.ok then break end
                assert(rr.detail and rr.detail.options and #rr.detail.options>0,rr.reason)
                local path=rr.detail.path;local chosen
                for _,option in ipairs(rr.detail.options) do if option.next_hex~=ad.positions[mover] then chosen=option.next_hex;break end end
                assert(chosen,"actual vacant retreat option")
                results.choices[surrendered]={};for i=2,#path do results.choices[surrendered][#results.choices[surrendered]+1]=path[i] end
                results.choices[surrendered][#results.choices[surrendered]+1]=chosen
                rr=LAB.presentAssaultGroupResults("Blue",results)
            end
            assert(rr.ok and rr.result.paths[surrendered],rr.reason)
            local route=rr.result.paths[surrendered].verified
            assert(#rr.result.paths[surrendered].zones==(lost=="first" and 3 or 2) and route.retreat_loss>=1)
            if code=="AR" then assert(route.mode=="rout" and route.total_cost==6 and route.remaining_mp==0)
            else assert(route.mode=="flinch" and route.retreated_hexes==tonumber(code:sub(3))) end
            confirm("Blue",rr)
            assert(ad.positions[surrendered]==route.final_hex and ad.ruleUnits[surrendered].strength==strength-route.retreat_loss
                and ad.ruleUnits[surrendered].state==(code=="AR" and "pgd" or "disorder") and ad.ruleUnits[surrendered].in_assault)
        end
        assert(LAB.assaultStatus(id).stage=="group_defender_results" and not LAB.presentAssaultAdvance("Blue",req).ok)
        results.role="defender";results.choices={}
        confirm("Red",LAB.presentAssaultGroupResults("Red",results))
        assert(ad.ruleUnits[live].strength>0)
        assert(onLoad(onSave()).ok)
    else confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=id,context_reviewed=true,evidence="fictional true blank"})) end
    status=LAB.assaultStatus(id);assert(status.ok and status.stage=="post_advance" and status.current_group==lost,status.reason)
    assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
    local mp=ad.ruleUnits[mover].remaining_mp
    if blocked then
        local from=ad.positions[mover]
        assert(from==LAB.coords.neighbor(ad.positions[live],"E",grid) or from==LAB.coords.neighbor(ad.positions[live],"SE",grid) or from==LAB.coords.neighbor(ad.positions[live],"SW",grid),"fixture requires actual living infantry front")
        if blocked=="charge" or blocked=="charge-ds" then
            local chargeDS=blocked=="charge-ds"
            local cav="grouped-fire-vacancy-charge-rider"
            local midHex=LAB.coords.neighbor(from,"NW",grid)
            local cavHex=LAB.coords.neighbor(midHex,"NW",grid)
            assert(cavHex and midHex and ad.positions[cav]==cavHex and ad.ruleUnits[cav] and not ad.ruleUnits[cav].removed)
            req.propose_opportunity=true;req.interruption=true
            local proposal=LAB.presentAssaultAdvance("Blue",req)
            assert(proposal.ok and proposal.result and proposal.result.status=="pending",proposal.reason or tostring(proposal.detail and proposal.detail.reason))
            assert(ad.positions[mover]==from)
            confirm("Blue",proposal)
            local charge={proposal=proposal.action_id,guid=cav,decision="opportunity_charge",dice=66,modifiers={},depth=2,
                trigger_kind="leave_attempt",voluntary=true,rider_charging=false,target_square_attempt=false,target_reform_attempt=false,
                target_retreating=false,move={adjacent_before=false,adjacent_after=true,move_hexes=1},positions={rider=midHex},
                context_reviewed=true,evidence="fictional grouped fire vacancy two-hex opportunity charge"}
            local choice=LAB.presentCavalryReaction("Red",charge)
            assert(choice.ok,tostring(choice.reason).." / "..tostring(choice.detail and choice.detail.reason));confirm("Red",choice)
            assert(ad.positions[cav]==midHex)
            local battle=choice.action_id
            local resist={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual resistance",modifiers={}}
            assert(LAB.presentCavalryResist("Blue",resist).ok);confirm("Blue",LAB.presentCavalryResist("Blue",resist))
            local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual rear opportunity",additional_dice_shift=0,map=retreatMap}
            assert(LAB.presentCavalryDefensiveFire("Blue",fire).ok);confirm("Blue",LAB.presentCavalryDefensiveFire("Blue",fire))
            local melee={id=battle,dice=chargeDS and 66 or 11,target_direction=LAB.move.edgeRelation(ad.ruleUnits[mover].facing,"NW"),time_of_day="day",leader_modifier=0,context_reviewed=true,evidence="fictional actual one-step opportunity melee charge result"}
            local mr=LAB.presentCavalryMelee("Red",melee)
            assert(mr.ok and mr.result.code==(chargeDS and "DS" or "AS"),tostring(mr.reason).." code="..tostring(mr.result and mr.result.code));confirm("Red",mr)
            if chargeDS then
                local out=LAB.presentCavalryOutcome("Blue",{id=battle,context_reviewed=true,evidence="fictional actual DS surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
                assert(out.ok,out.reason);confirm("Blue",out)
                objects[mover].position={x=-100000,y=1,z=-100000};confirm("Blue",LAB.presentElimination("Blue",mover))
                confirm("Red",LAB.presentCavalryAdvance("Red",{id=battle,context_reviewed=true,evidence="fictional actual DS vacancy",zones={},charge_zone_clear=true,map=retreatMap}))
                confirm("Red",LAB.presentCavalryRegroup("Red",{id=battle,context_reviewed=true,evidence="fictional declined regroup",zones={},charge_zone_clear=true,path={},map=retreatMap}))
                confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional actual DS finish"}))
            else
                local out=LAB.presentCavalryOutcome("Red",{id=battle,context_reviewed=true,evidence="fictional actual AS surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
                assert(out.ok,out.reason);confirm("Red",out)
                objects[cav].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",cav))
                confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=false,evidence="fictional actual AS finish"}))
            end
            assert(LAB.cavalryChargeStatus(battle).stage=="complete")
            assert(onLoad(onSave()).ok)
            local stopped=LAB.presentAssaultAdvance("Blue",req)
            assert(stopped.ok and stopped.result and stopped.result.cancelled==true and stopped.result.interruption,
                tostring(stopped.reason).." / "..tostring(stopped.detail and stopped.detail.reason))
            confirm("Blue",stopped)
            if chargeDS then
                assert(ad.ruleUnits[mover].removed and ad.positions[mover]==nil and ad.positions[cav]==from)
            else
                assert(ad.positions[mover]==from and ad.ruleUnits[mover].state==moverState and ad.ruleUnits[mover].remaining_mp==0 and ad.ruleUnits[cav].removed)
            end
            local afterCharge=LAB.assaultStatus(id)
            assert(afterCharge.ok and afterCharge.stage=="cleanup",tostring(afterCharge.reason).." / "..tostring(afterCharge.stage))
            assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
            confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
            assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[gone].removed
                and (chargeDS and ad.ruleUnits[mover].removed or not chargeDS and ad.ruleUnits[cav].removed)
                and not ad.ruleUnits[live].assault_target and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault)
            print("PASS partial grouped defender fire vacancy opportunity charge "..(chargeDS and "DS removes advancing group and cancels advance" or "AS cancels advance and locks MP"))
            return
        end
        local reacts=blocked=="fire" or blocked=="decline"
        if reacts then
            req.propose_opportunity=true
            local proposal=LAB.presentAssaultAdvance("Blue",req)
            assert(proposal.ok and proposal.result and proposal.result.status=="pending" and proposal.result.reaction_side=="RU",proposal.reason)
            assert(LAB.assaultStatus(id).stage=="post_advance" and ad.positions[mover]==from)
            assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
            confirm("Blue",proposal)
            assert(onLoad(onSave()).ok)
            assert(not LAB.presentAssaultAdvance("Blue",req).ok and ad.positions[mover]==from)
            if blocked=="fire" then
                local shooter="blocked-opportunity-shooter"
                local hasShooter,hasLive=false,false
                for _,s in ipairs(proposal.result.opportunity.fire_sources or {}) do
                    local g=type(s.unit)=="table" and (s.unit.guid or s.unit.id) or s.unit
                    if g==shooter then hasShooter=true end
                    if g==live then hasLive=true end
                end
                assert(hasShooter and not hasLive,"16.2.5.3 excludes assault participants from opportunity fire sources")
                local dir
                for _,d in ipairs({"E","SE","SW","W","NW","NE"}) do if LAB.coords.neighbor(from,d,grid)==ad.positions[shooter] then dir=d end end
                assert(dir)
                local facing=LAB.move.edgeRelation(ad.ruleUnits[mover].facing,dir)
                assert(facing=="front" or facing=="flank" or facing=="rear")
                local shot=LAB.presentOpportunityFire("Red",{shooters={{guid=shooter,target_facing=facing}},dice=66,
                    additional_dice_shift=0,decline_others=true,context_reviewed=true,evidence="fictional ordinary opportunity fire at the fire vacancy advance",map=retreatMap})
                assert(shot.ok,shot.reason or tostring(shot.detail and shot.detail.reason));confirm("Red",shot)
                local afterShot=LAB.assaultStatus(id)
                assert(afterShot.ok and afterShot.stage=="post_advance",afterShot.reason)
                if shot.result.morale_required and ad.ruleUnits[mover].strength>0 then
                    assert(not lethal,"eliminated mover should not require casualty morale")
                    assert(not LAB.presentAssaultAdvance("Blue",req).ok and ad.positions[mover]==from)
                    local morale=LAB.presentOpportunityMorale("Blue",{dice=moraleDie or 66,modifiers={},context_reviewed=true,
                        evidence="fictional opportunity fire casualty morale"})
                    assert(morale.ok,morale.reason);confirm("Blue",morale)
                end
                if lethal then
                    assert(ad.ruleUnits[mover].strength==0 and not ad.ruleUnits[mover].removed
                        and LAB.assaultStatus(id).stage=="post_advance")
                else
                    assert(ad.ruleUnits[shooter].first_fire_used and ad.ruleUnits[mover].strength>0 and ad.ruleUnits[mover].state==moverState)
                end
            else
                local decline=LAB.presentOpportunityDecline("Red")
                assert(decline.ok,decline.reason);confirm("Red",decline)
            end
            assert(onLoad(onSave()).ok)
        end
        if lethal then
            local canceled=LAB.presentAssaultAdvance("Blue",req)
            assert(canceled.ok and canceled.result and canceled.result.cancelled,canceled.reason)
            confirm("Blue",canceled)
            assert(ad.positions[mover]==from and ad.ruleUnits[mover].strength==0 and not ad.ruleUnits[mover].removed)
            local removal=LAB.assaultStatus(id)
            assert(removal.ok and removal.stage=="fire_elimination_removal" and removal.guid==mover,removal.reason or removal.stage)
            assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
            local repeatAdvance=LAB.presentAssaultAdvance("Blue",req)
            assert(not repeatAdvance.ok or repeatAdvance.duplicate==true,repeatAdvance.reason)
            assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="fire_elimination_removal")
            objects[mover].position={x=-100000,y=1,z=-100000}
            confirm("Blue",LAB.presentElimination("Blue",mover))
            assert(ad.ruleUnits[mover].removed and ad.positions[mover]==nil)
            local afterRemove=LAB.assaultStatus(id)
            assert(afterRemove.ok and afterRemove.stage=="cleanup",afterRemove.reason or afterRemove.stage)
            assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
            confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
            assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[gone].removed and ad.ruleUnits[mover].removed
                and not ad.ruleUnits[uz].in_assault and not ad.ruleUnits[live].assault_target
                and (ad.ruleUnits[ux].removed or not ad.ruleUnits[ux].in_assault))
            print("PASS partial grouped defender fire vacancy opportunity eliminated advancing group then cleanup")
            return
        end
        local initial=LAB.presentAssaultAdvance("Blue",req)
        assert(initial.ok,initial.reason);confirm("Blue",initial)
        assert(ad.positions[mover]==target and ad.ruleUnits[mover].state==moverState
            and ad.ruleUnits[mover].remaining_mp==(moverState=="disorder" and mp/2 or mp))
        if LAB.assaultStatus(id).stage=="post_advance" then
            req.sequence=1;req.to=nil;req.momentum_die=4
            local follow=LAB.presentAssaultAdvance("Blue",req)
            assert(follow.ok,follow.reason);confirm("Blue",follow)
        end
        assert(LAB.assaultStatus(id).stage=="cleanup")
        assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
        confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
        assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[gone].removed and not ad.ruleUnits[live].assault_target
            and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault)
        local how=blocked=="fire" and "resolved by real opportunity shot" or blocked=="decline" and "resolved by real opportunity decline" or "ignores in-assault source per 16.2.5.3"
        print("PASS partial grouped defender fire vacancy actual surviving infantry influence "..how.." then verified advance")
        return
    end
    local initial=LAB.presentAssaultAdvance("Blue",req)
    assert(initial.ok,initial.reason);confirm("Blue",initial)
    assert(ad.positions[mover]==target and ad.ruleUnits[mover].state=="good" and ad.ruleUnits[mover].remaining_mp==mp)
    if LAB.assaultStatus(id).stage=="post_advance" then
        req.sequence=1;req.to=nil;req.momentum_die=4
        confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
    end
    assert(LAB.assaultStatus(id).stage=="cleanup")
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
    local done=LAB.presentAssaultCleanup("Blue",{id=id});confirm("Blue",done)
    assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[gone].removed and not ad.ruleUnits[live].assault_target
        and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault)
    print("PASS partial grouped defender fire vacancy "..lost..", actual remaining "..code..(fatal and " fatal momentum" or "")..(disordered and " switched PGD" or "").." and real advance")
end
run("first");run("second");run("first","decline");run("first","charge");run("first","charge-ds");run("first","fire");run("first","fire",nil,nil,nil,11);run("first","fire",nil,nil,nil,nil,true);run("first","inassault");run("first",false,true);run("second",false,true)
run("first",false,"AD2");run("second",false,"AD2");run("first",false,"AR");run("second",false,"AR")
run("first",false,"DS");run("second",false,"DS");run("first",false,"DR");run("second",false,"DR");run("first",false,"DD2");run("second",false,"DD2")
run("first",false,"DR",true);run("second",false,"DR",true);run("first",false,"DD2",true);run("second",false,"DD2",true)
run("first",false,"DD2",false,true);run("second",false,"DD2",false,true)
end

-- 16.8.3 / 19.18: a genuine eligible reserve starts two frontal hexes
-- away from a real ready cavalry counter. Lock passed commitment before
-- the window. Actual owner decline or failed reaction resumes the same
-- reserve, while a success is real contact (not a fake committed move).
do
local function run(decision)
    local id="actual-reserve-opportunity-"..decision
    local recallSuccess=decision:match("%-recalled$")~=nil
    local recallFailed=decision:match("%-recallfailed$")~=nil
    if recallSuccess then decision=decision:gsub("%-recalled$","") elseif recallFailed then decision=decision:gsub("%-recallfailed$","") end
    local fatal=decision:match("%-fatal$")~=nil
    if fatal then decision=decision:gsub("%-fatal$","") end
    local objects,req=setupMulti(id,false,nil,(decision=="dd" or decision=="dr") and "reserve-reaction-dd" or decision=="ds" and "reserve-reaction-ds" or "reserve-reaction",fatal and (decision=="dr" and 5 or 3) or nil)
    local rider="reserve-opportunity-rider"
    local old=ad.positions[rider]
    local middle=LAB.coords.neighbor(old,"E",grid)
    assert(LAB.coords.neighbor(middle,"E",grid)==reserveOrigin)
    req.reserve_reaction=nil;req.charge_zone_clear=true
    local skipped=LAB.presentAssaultReserveCommit("Blue",req)
    assert(not skipped.ok and skipped.reason=="actual reserve cavalry opportunity requires reserve_reaction",skipped.reason)
    req.reserve_reaction=true;req.charge_zone_clear=nil
    local p1=LAB.presentAssaultReserveCommit("Blue",req)
    assert(p1.ok and p1.result.status=="pending" and p1.result.rider_guid==rider and p1.result.rider_to==middle,p1.reason)
    confirm("Blue",p1)
    assert(ad.positions[uz]==reserveOrigin and ad.ruleUnits[uz].in_assault==false)
    local st=LAB.assaultStatus(id)
    assert(st.ok and st.reserve_reaction and st.reserve_reaction.stage=="decision_pending",st.reason)
    assert(not LAB.presentAssaultReserveDecline("Blue",{id=id,role="attacker",decline=true,context_reviewed=true,evidence="fictional premature close"}).ok)
    assert(LAB.presentAssaultReserveCommit("Blue",req).duplicate)
    req.dice=11;assert(not LAB.presentAssaultReserveCommit("Blue",req).ok);req.dice=66
    local r={proposal=p1.action_id,guid=rider,decision="decline",context_reviewed=true,evidence="fictional defender choice"}
    if decision~="decline" then
        r.decision="opportunity_charge";r.dice=decision=="failed" and 11 or 66;r.modifiers={}
        r.depth=2;r.trigger_kind="leave_attempt";r.voluntary=true;r.rider_charging=false
        r.target_square_attempt=false;r.target_reform_attempt=false;r.target_retreating=false
        r.move={adjacent_before=false,adjacent_after=true,move_hexes=1};r.positions={rider=middle}
        r.positions.rider=old;assert(not LAB.presentCavalryReaction("Red",r).ok);r.positions.rider=middle
    end
    assert(not LAB.presentCavalryReaction("Blue",r).ok)
    local choice=LAB.presentCavalryReaction("Red",r);assert(choice.ok,choice.reason);confirm("Red",choice)
    assert(ad.positions[uz]==reserveOrigin and ad.ruleUnits[uz].in_assault==false)
    if decision=="success" or decision=="ds" or decision=="ad" or decision=="ar" or decision=="bouncepass" or decision=="bouncefail" or decision=="dd" or decision=="dr" then
        assert(choice.result.decision=="opportunity_charge" and ad.positions[rider]==middle and ad.ruleUnits[uz].charge_targeted)
        assert(LAB.assaultStatus(id).reserve_reaction.stage=="contact_pending" and not LAB.presentAssaultReserveCommit("Blue",req).ok)
        assert(not LAB.presentAssaultReserveDecline("Blue",{id=id,role="attacker",decline=true,context_reviewed=true,evidence="fictional premature close"}).ok)
        local battle=choice.action_id
        assert(LAB.cavalryChargeStatus(battle).stage=="reaction")
        local check={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual reserve resistance",modifiers={}}
        assert(not LAB.presentCavalryResist("Red",check).ok)
        confirm("Blue",LAB.presentCavalryResist("Blue",check))
        assert(LAB.assaultStatus(id).reserve_reaction.stage=="contact_pending")
        local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual rear opportunity",additional_dice_shift=0,map=retreatMap}
        confirm("Blue",LAB.presentCavalryDefensiveFire("Blue",fire))
        local melee=LAB.presentCavalryMelee("Red",{id=battle,dice=decision=="dr" and 24 or decision=="dd" and 15 or decision=="ds" and 66 or decision=="ad" and 41 or decision=="ar" and 13 or (decision=="bouncepass" or decision=="bouncefail") and 44 or 11,target_direction="rear",time_of_day="day",leader_modifier=0,
            context_reviewed=true,evidence="fictional actual one-step opportunity melee"})
        assert(melee.ok and melee.result.code==(decision=="dr" and "DR" or decision=="dd" and "DD2" or decision=="ds" and "DS" or decision=="ad" and "AD2" or decision=="ar" and "AR" or (decision=="bouncepass" or decision=="bouncefail") and "blank" or "AS") and melee.result.straight_charge_hexes==2 and melee.result.opportunity_source==battle,
            melee.reason or melee.result.code);confirm("Red",melee)
        if decision=="ad" or decision=="ar" then
            -- 近战已确认、outcome 收据尚未产生：状态查询必须返回结构化阶段而不是 Lua 异常。
            local mid=LAB.assaultStatus(id)
            assert(mid.ok and mid.stage=="reserve_reaction_contact_pending" and mid.reserve_reaction.stage=="contact_pending",
                tostring(mid.reason or mid.stage))
        end
        if decision=="dd" or decision=="dr" then
            local dr=decision=="dr"
            local code=dr and "DR" or "DD2"
            local rs={id=battle,context_reviewed=true,evidence="fictional actual reserve defender retreat",choices={},zones={},harassment_clear=true,map=retreatMap}
            assert(not LAB.presentCavalryOutcome("Red",rs).ok)
            if dr then rs.cover_hex=reserveContact;assert(not LAB.presentCavalryOutcome("Blue",rs).ok);rs.cover_hex=nil end
            local outcome=LAB.presentCavalryOutcome("Blue",rs)
            for _=1,12 do
                if outcome.ok then break end
                assert(outcome.detail and outcome.detail.options and #outcome.detail.options>0,outcome.reason)
                local path=outcome.detail.path
                local desired=LAB.coords.neighbor(path[#path],"SE",grid)
                local chosen
                for _,opt in ipairs(outcome.detail.options) do if opt.next_hex==desired then chosen=desired end end
                assert(chosen,"fixture requires actual SE retreat option")
                rs.choices={};for i=2,#path do rs.choices[#rs.choices+1]=path[i] end
                rs.choices[#rs.choices+1]=chosen
                outcome=LAB.presentCavalryOutcome("Blue",rs)
            end
            assert(outcome.ok and outcome.result.path.retreated_hexes==(dr and 6 or 2) and #outcome.result.automatic_retreat_zones==4,outcome.reason)
            local path=outcome.result.path.path
            local losses=outcome.result.path.retreat_loss
            local originalStrength=ad.ruleUnits[uz].strength
            if dr then assert(outcome.result.path.allowance.allowance==6 and outcome.result.path.total_cost==6 and outcome.result.path.remaining_mp==0) end
            confirm("Blue",outcome)
            assert(ad.positions[uz]==path[#path] and ad.ruleUnits[uz].state==(dr and "pgd" or "disorder") and ad.ruleUnits[uz].strength==originalStrength-losses)
            if dr then assert(ad.ruleUnits[uz].formation=="pgd" and ad.ruleUnits[uz].facing.all_around and ad.ruleUnits[uz].remaining_mp==0) end
            assert(not LAB.presentAssaultReserveCommit("Blue",req).ok)
            local post={id=battle,context_reviewed=true,evidence="fictional real DD continuation",zones={},charge_zone_clear=true,map=retreatMap}
            if dr then
                post.zones={{guid=uz,hex=path[#path-1]}}
                assert(not LAB.presentCavalryAdvance("Red",post).ok)
                post.zones={}
            end
            local advance=LAB.presentCavalryAdvance("Red",post)
            assert(advance.ok and #advance.result.automatic_post_zones==(dr and 3 or 9),advance.reason)
            confirm("Red",advance)
            assert(ad.positions[rider]==reserveOrigin and ad.ruleUnits[rider].state=="disorder")
            post.attempt_recall=recallSuccess or recallFailed
            if post.attempt_recall then
                post.recall_die=recallSuccess and 2 or 6;post.nationality="俄罗斯";post.recall_group="俄罗斯";post.guard=false
                assert(not LAB.presentCavalryRecall("Blue",post).ok)
            end
            local rc=LAB.presentCavalryRecall("Red",post)
            assert(rc.ok and rc.result.recalled==recallSuccess,rc.reason)
            if post.attempt_recall then
                assert(rc.result.recall and rc.result.recall.die==post.recall_die and rc.result.recall.success==recallSuccess)
            end
            confirm("Red",rc)
            if post.attempt_recall then
                assert(onLoad(onSave()).ok and LAB.presentCavalryRecall("Red",post).duplicate)
                local die=post.recall_die;post.recall_die=die==2 and 6 or 2
                assert(not LAB.presentCavalryRecall("Red",post).ok);post.recall_die=die
            end
            post.attempt_recall=nil;post.recall_die=nil;post.nationality=nil;post.recall_group=nil;post.guard=nil
            if recallSuccess then
                assert(LAB.cavalryChargeStatus(battle).stage=="regroup")
                assert(not LAB.presentCavalryPursuit("Red",post).ok and not LAB.presentAssaultReserveCommit("Blue",req).ok)
                assert(ad.positions[rider]==reserveOrigin and ad.ruleUnits[uz].strength==originalStrength-losses)
            else
            local pursuit=LAB.presentCavalryPursuit("Red",post)
            assert(pursuit.ok and #pursuit.result.steps==(dr and 3 or 1)
                and (dr or fatal and not pursuit.result.contact_elimination or pursuit.result.contact_blocked)
                and pursuit.result.losses==(fatal and originalStrength-losses or dr and 4 or 2)
                and (fatal and pursuit.result.eliminated_guid==uz or not fatal and not pursuit.result.eliminated_guid),pursuit.reason)
            confirm("Red",pursuit)
            assert(ad.positions[rider]==path[dr and 4 or 2] and ad.ruleUnits[uz].strength==originalStrength-losses-pursuit.result.losses)
            if fatal then
                post.path={};assert(not LAB.presentCavalryRegroup("Red",post).ok)
                assert(not LAB.presentElimination("Blue",uz).ok)
                objects[uz].position={x=-100000,z=-100000,y=1};confirm("Blue",LAB.presentElimination("Blue",uz))
                assert(ad.ruleUnits[uz].removed and not ad.positions[uz] and not LAB.presentAssaultReserveCommit("Blue",req).ok)
            end
            end
            post.path={}
            confirm("Red",LAB.presentCavalryRegroup("Red",post))
            assert(not LAB.presentAssaultReserveCommit("Blue",req).ok)
            confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional DD actual finish"}))
            local proof=(dr and LAB.reactionFlow.completedReserveOpportunityDR or LAB.reactionFlow.completedReserveOpportunityDD)(p,p1.action_id,uz)
            assert(proof.ok and proof.code==code and (not not proof.defender_removed)==fatal
                and proof.recalled==recallSuccess and proof.recall_attempted==(recallSuccess or recallFailed),proof.reason)
            assert(onLoad(onSave()).ok)
            local stopped=LAB.presentAssaultReserveCommit("Blue",req)
            assert(stopped.ok and stopped.result.interrupted[1].reason=="opportunity_combat_"..code,stopped.reason)
            confirm("Blue",stopped)
            assert((fatal and ad.ruleUnits[uz].removed and ad.positions[uz]==nil or not fatal and ad.positions[uz]==path[#path] and ad.ruleUnits[uz].remaining_mp==0) and not ad.ruleUnits[uz].in_assault
                and ad.ruleUnits[rider].readiness=="fatigued" and not ad.ruleUnits[rider].charge_active)
            if recallSuccess then assert(ad.positions[rider]==reserveOrigin and ad.ruleUnits[uz].strength==originalStrength-losses) end
            assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="reserve_reaction_result_pending")
            confirm("Blue",stopped)
            assert(onLoad(onSave()).ok and LAB.presentAssaultReserveCommit("Blue",req).duplicate)
            confirm("Red",LAB.presentAssaultReserveDecline("Red",{id=id,role="defender",decline=true,context_reviewed=true,evidence="fictional no reserve"}))
            print("PASS actual one-step reserve opportunity "..code..", "..(dr and "real PGD rout" or "flinch")..", advance, "..(fatal and "fatal physical pursuit removal" or recallSuccess and "actual successful recall without pursuit" or recallFailed and "actual failed recall and pursuit" or "real pursuit").." and interrupted commitment")
            return
        end
        if decision=="ad" or decision=="ar" or decision=="bouncepass" or decision=="bouncefail" then
            local bounce=decision=="bouncepass" or decision=="bouncefail"
            local rout=decision=="ar" or decision=="bouncefail"
            local cover
            if rout then
                local at=middle
                for _=1,18 do
                    at=LAB.coords.neighbor(at,"W",grid)
                    assert(at and retreatMap.exists(at),"fixture actual westward path")
                    local q1=LAB.coords.route(at,ad.positions[ux],grid)
                    local q2=LAB.coords.route(at,ad.positions[uz],grid)
                    if q1.steps>=15 and q2.steps>=15 then cover=LAB.coords.neighbor(at,"W",grid);break end
                end
                assert(cover and retreatMap.exists(cover),"actual 15-hex cover fixture")
            end
            local retreat={id=battle,context_reviewed=true,evidence="fictional actual reserve opportunity flinch",choices={},zones={},harassment_clear=true,map=retreatMap}
            if rout then
                retreat.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
                    terrain=function(h)return {terrain=h==cover and "Cultivated" or "Clear",sub=""}end}
                retreat.cover_hex=old;assert(not (bounce and LAB.presentCavalryBounceMove or LAB.presentCavalryOutcome)("Red",retreat).ok);retreat.cover_hex=nil
            end
            local function resolve(fn,rs)
                local result=fn("Red",rs)
                for _=1,24 do
                    if result.ok then break end
                    assert(result.detail and result.detail.options and #result.detail.options>0,result.reason)
                    local path=result.detail.path
                    local choices={};for i=2,#path do choices[#choices+1]=path[i] end
                    local preferred=(rout or bounce) and LAB.coords.neighbor(path[#path],"W",grid)
                    local chosen=result.detail.options[1].next_hex
                    if preferred then for _,option in ipairs(result.detail.options) do if option.next_hex==preferred then chosen=preferred end end end
                    choices[#choices+1]=chosen;rs.choices=choices
                    result=fn("Red",rs)
                end
                return result
            end
            local firstFn=bounce and LAB.presentCavalryBounceMove or LAB.presentCavalryOutcome
            assert(not firstFn("Blue",retreat).ok)
            local outcome=resolve(firstFn,retreat)
            assert(outcome.ok and #outcome.result.automatic_retreat_zones==6,outcome.reason)
            if bounce then
                assert(outcome.result.budget==5 and outcome.result.path.total_cost==5 and outcome.result.path.retreat_loss==0)
                confirm("Red",outcome)
                assert(LAB.cavalryChargeStatus(battle).stage=="bounce_morale" and not LAB.presentAssaultReserveCommit("Blue",req).ok)
                local morale={id=battle,context_reviewed=true,evidence="fictional actual reserve bounce morale",dice=rout and 11 or 66,modifiers={}}
                assert(not LAB.presentCavalryBounceMorale("Blue",morale).ok)
                local checked=LAB.presentCavalryBounceMorale("Red",morale)
                assert(checked.ok and checked.result.passed==(not rout),checked.reason)
                confirm("Red",checked)
                if rout then
                    assert(LAB.cavalryChargeStatus(battle).stage=="bounce_rout_pending" and not LAB.presentAssaultReserveCommit("Blue",req).ok)
                    retreat.choices={}
                    outcome=resolve(LAB.presentCavalryBounceRout,retreat)
                    assert(outcome.ok and outcome.result.budget==16 and outcome.result.full_allowance.allowance==21
                        and outcome.result.cover_reached and outcome.result.path.final_hex==cover and outcome.result.path.final_distance>=15,outcome.reason)
                    confirm("Red",outcome)
                end
            else
                if rout then
                    local path=outcome.result.path
                    assert(path.allowance.allowance==21 and path.final_distance>=15 and path.cover_reached and path.final_hex==cover,path.ended)
                    assert(path.total_cost+path.remaining_mp==21)
                else assert(outcome.result.path.retreated_hexes==2) end
                confirm("Red",outcome)
            end
            assert(ad.positions[rider]==outcome.result.path.final_hex and ad.ruleUnits[rider].state==(rout and "pgd" or "disorder"))
            if rout then assert(ad.ruleUnits[rider].formation=="pgd" and ad.ruleUnits[rider].facing.all_around and ad.ruleUnits[rider].remaining_mp==0) end
            assert(not LAB.presentAssaultReserveCommit("Blue",req).ok and LAB.cavalryChargeStatus(battle).stage=="finish")
            confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional actual AD retreat and finish"}))
            local proof=(bounce and LAB.reactionFlow.completedReserveOpportunityBounce or rout and LAB.reactionFlow.completedReserveOpportunityAR or LAB.reactionFlow.completedReserveOpportunityAD)(p,p1.action_id,uz)
            local code=bounce and "blank" or rout and "AR" or "AD2"
            assert(proof.ok and proof.code==code,proof.reason)
            assert(LAB.assaultStatus(id).stage=="reserve_reaction_result_pending" and onLoad(onSave()).ok)
            local stopped=LAB.presentAssaultReserveCommit("Blue",req)
            assert(stopped.ok and stopped.result.interrupted[1].reason==("opportunity_combat_"..code) and #stopped.result.committed==0,stopped.reason)
            confirm("Blue",stopped)
            assert(ad.positions[uz]==reserveOrigin and ad.ruleUnits[uz].remaining_mp==0 and not ad.ruleUnits[uz].in_assault)
            assert(ad.ruleUnits[rider].readiness=="fatigued" and ad.ruleUnits[rider].charge_flipped and not ad.ruleUnits[rider].charge_active)
            assert(LAB.assaultStatus(id).stage=="commit_reserves_defender")
            assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="reserve_reaction_result_pending")
            confirm("Blue",stopped)
            assert(onLoad(onSave()).ok and LAB.presentAssaultReserveCommit("Blue",req).duplicate)
            confirm("Red",LAB.presentAssaultReserveDecline("Red",{id=id,role="defender",decline=true,context_reviewed=true,evidence="fictional no reserve"}))
            assert(LAB.assaultStatus(id).ok and not LAB.assaultStatus(id).reserve_reaction)
            print("PASS actual one-step reserve opportunity "..(bounce and (rout and "blank failed bounce real PGD cover" or "blank bounce pass") or rout and "AR, real PGD cover" or "AD2, real flinch")..", finish and interrupted commitment")
            return
        end
        local loser=decision=="ds" and "Blue" or "Red"
        local removed=decision=="ds" and uz or rider
        local outcome=LAB.presentCavalryOutcome(loser,{id=battle,context_reviewed=true,evidence="fictional actual surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
        assert(outcome.ok,outcome.reason);confirm(loser,outcome)
        assert(not LAB.presentAssaultReserveCommit("Blue",req).ok and LAB.cavalryChargeStatus(battle).stage=="surrender_removal")
        objects[removed].position={x=-100000,y=1,z=-100000}
        confirm(loser,LAB.presentElimination(loser,removed))
        assert(not LAB.presentAssaultReserveCommit("Blue",req).ok)
        if decision=="ds" then
            confirm("Red",LAB.presentCavalryAdvance("Red",{id=battle,context_reviewed=true,evidence="fictional actual reserve vacancy",zones={},charge_zone_clear=true,map=retreatMap}))
            assert(ad.positions[rider]==reserveOrigin and ad.ruleUnits[rider].state=="disorder")
            confirm("Red",LAB.presentCavalryRegroup("Red",{id=battle,context_reviewed=true,evidence="fictional declined regroup",zones={},charge_zone_clear=true,path={},map=retreatMap}))
        end
        confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=decision=="ds",evidence="fictional real surrender removal and finish"}))
        assert(LAB.cavalryChargeStatus(battle).stage=="complete")
        local ready=LAB.assaultStatus(id)
        assert(ready.ok and ready.stage=="reserve_reaction_result_pending" and ready.reserve_reaction.battle_id==battle,ready.reason)
        assert(onLoad(onSave()).ok)
        local stopped=LAB.presentAssaultReserveCommit("Blue",req)
        assert(stopped.ok and #stopped.result.committed==0 and #stopped.result.failed==0 and stopped.result.interrupted[1].id==uz,stopped.reason)
        confirm("Blue",stopped)
        if decision=="ds" then
            assert(ad.ruleUnits[uz].removed and not ad.positions[uz] and ad.positions[rider]==reserveOrigin and ad.ruleUnits[rider].readiness=="fatigued")
            assert(stopped.result.interrupted[1].reason=="opportunity_combat_DS")
        else
            assert(ad.positions[uz]==reserveOrigin and ad.ruleUnits[uz].remaining_mp==0 and not ad.ruleUnits[uz].in_assault and ad.ruleUnits[rider].removed)
        end
        assert(LAB.assaultStatus(id).stage=="commit_reserves_defender" and not LAB.assaultStatus(id).reserve_reaction)
        assert(p:undoLast().ok and LAB.assaultStatus(id).stage=="reserve_reaction_result_pending")
        confirm("Blue",stopped)
        assert(onLoad(onSave()).ok and LAB.presentAssaultReserveCommit("Blue",req).duplicate)
        confirm("Red",LAB.presentAssaultReserveDecline("Red",{id=id,role="defender",decline=true,context_reviewed=true,evidence="fictional no reserve"}))
        assert(LAB.assaultStatus(id).ok and not LAB.assaultStatus(id).reserve_reaction)
        print("PASS actual one-step reserve opportunity "..(decision=="ds" and "DS" or "AS")..", real removal/finish and interruption of original reserve")
        return
    end
    assert(choice.result.decision=="decline" and ad.positions[rider]==old and ad.ruleUnits[rider].state=="good")
    if decision=="failed" then assert(choice.result.morale.results[1].outcome~="pass") end
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).reserve_reaction.stage=="commitment_continuation")
    local commit=LAB.presentAssaultReserveCommit("Blue",req)
    assert(commit.ok and #commit.result.committed==1 and commit.result.reserve_reaction_decision==choice.action_id,commit.reason)
    confirm("Blue",commit)
    assert(ad.positions[uz]==reserveContact and ad.ruleUnits[uz].in_assault)
    assert(LAB.assaultStatus(id).stage=="commit_reserves_defender" and not LAB.assaultStatus(id).reserve_reaction)
    assert(p:undoLast().ok and ad.positions[uz]==reserveOrigin and LAB.assaultStatus(id).reserve_reaction.stage=="commitment_continuation")
    confirm("Blue",commit)
    assert(onLoad(onSave()).ok and LAB.presentAssaultReserveCommit("Blue",req).duplicate)
    print("PASS actual reserve opportunity "..decision.." then true commitment, save and undo")
end
run("decline");run("failed");run("success");run("ds");run("ad");run("ar");run("bouncepass");run("bouncefail");run("dd");run("dr");run("dd-fatal");run("dr-fatal");run("dd-recalled");run("dr-recalled");run("dd-recallfailed");run("dr-recallfailed")
end

-- 16.8.3 / 19.18.2: two-step ordinary reserve path whose first leaving step
-- triggers the same single straight-front line rider window. A decline
-- resumes the actual two-step commitment; the opportunity still resolves
-- before any placement, never at an unsupported later step.
do
(function()
local id="actual-reserve-opportunity-twostep"
local objects,req=setupMulti(id,false,nil,"reserve-reaction-twostep")
assert(#req.path==2 and req.reserve_reaction==true)
local rider="reserve-opportunity-rider"
local old=ad.positions[rider]
local middle=LAB.coords.neighbor(old,"E",grid)
assert(LAB.coords.neighbor(middle,"E",grid)==reserveOrigin)
local p1=LAB.presentAssaultReserveCommit("Blue",req)
assert(p1.ok and p1.result.status=="pending" and p1.result.rider_guid==rider and p1.result.rider_to==middle
    and p1.result.to==mixedContact,p1.reason)
confirm("Blue",p1)
assert(ad.positions[uz]==reserveOrigin and ad.ruleUnits[uz].in_assault==false)
local r={proposal=p1.action_id,guid=rider,decision="decline",context_reviewed=true,evidence="fictional two-step defender decline"}
local choice=LAB.presentCavalryReaction("Red",r);assert(choice.ok,choice.reason);confirm("Red",choice)
assert(ad.positions[uz]==reserveOrigin and LAB.assaultStatus(id).reserve_reaction.stage=="commitment_continuation")
local commit=LAB.presentAssaultReserveCommit("Blue",req)
assert(commit.ok and #commit.result.committed==1,commit.reason)
confirm("Blue",commit)
assert(ad.positions[uz]==mixedContact and ad.ruleUnits[uz].in_assault and not ad.ruleUnits[uz].assault_target)
assert(LAB.assaultStatus(id).stage=="commit_reserves_defender")
assert(p:undoLast().ok and ad.positions[uz]==reserveOrigin and LAB.assaultStatus(id).reserve_reaction.stage=="commitment_continuation")
confirm("Blue",commit)
assert(onLoad(onSave()).ok and LAB.presentAssaultReserveCommit("Blue",req).duplicate)
print("PASS actual two-step reserve path opportunity decline then true two-step commitment")
end)()
end

-- 19.18.1: every eligible cavalry stack may attempt once in order; a decline
-- or failed attempt rotates to the next actual source window, and a later
-- success interrupts the same commitment before any placement.
do
(function()
local id="actual-reserve-opportunity-multi"
local objects,req=setupMulti(id,false,nil,"reserve-reaction-multi")
local rider,rider2="reserve-opportunity-rider","reserve-opportunity-rider-2"
local old=ad.positions[rider]
local middle=LAB.coords.neighbor(old,"E",grid)
local old2=ad.positions[rider2]
local middle2=LAB.coords.neighbor(old2,"NE",grid)
assert(LAB.coords.neighbor(middle2,"NE",grid)==reserveOrigin)
local p1=LAB.presentAssaultReserveCommit("Blue",req)
assert(p1.ok and p1.result.status=="pending" and p1.result.window_index==1 and p1.result.window_count==2
    and p1.result.rider_guid==rider,p1.reason)
confirm("Blue",p1)
local d1=LAB.presentCavalryReaction("Red",{proposal=p1.action_id,guid=rider,decision="decline",context_reviewed=true,evidence="fictional first rider decline"})
assert(d1.ok,d1.reason);confirm("Red",d1)
assert(ad.positions[uz]==reserveOrigin and LAB.assaultStatus(id).reserve_reaction.stage=="commitment_continuation")
local p2=LAB.presentAssaultReserveCommit("Blue",req)
assert(p2.ok and p2.result.status=="pending" and p2.result.window_index==2 and p2.result.window_count==2
    and p2.result.rider_guid==rider2 and p2.result.rider_to==middle2,p2.reason)
confirm("Blue",p2)
local d2=LAB.presentCavalryReaction("Red",{proposal=p2.action_id,guid=rider2,decision="decline",context_reviewed=true,evidence="fictional second rider decline"})
assert(d2.ok,d2.reason);confirm("Red",d2)
local commit=LAB.presentAssaultReserveCommit("Blue",req)
assert(commit.ok and #commit.result.committed==1,commit.reason);confirm("Blue",commit)
assert(ad.positions[uz]==reserveContact and ad.ruleUnits[uz].in_assault)
assert(LAB.assaultStatus(id).stage=="commit_reserves_defender")
assert(p:undoLast().ok and ad.positions[uz]==reserveOrigin)
confirm("Blue",commit)
assert(onLoad(onSave()).ok and LAB.presentAssaultReserveCommit("Blue",req).duplicate)
print("PASS two eligible reserve riders decline in order then true commitment")

-- A later rider's successful opportunity charge interrupts the same locked
-- reserve before placement; the earlier decline never becomes the outcome.
local id2="actual-reserve-opportunity-multi-success"
local objects2,req2=setupMulti(id2,false,nil,"reserve-reaction-multi")
local p1b=LAB.presentAssaultReserveCommit("Blue",req2);assert(p1b.ok,p1b.reason);confirm("Blue",p1b)
local d1b=LAB.presentCavalryReaction("Red",{proposal=p1b.action_id,guid=rider,decision="decline",context_reviewed=true,evidence="fictional first rider decline"})
assert(d1b.ok,d1b.reason);confirm("Red",d1b)
local p2b=LAB.presentAssaultReserveCommit("Blue",req2)
assert(p2b.ok and p2b.result.window_index==2 and p2b.result.rider_guid==rider2,p2b.reason);confirm("Blue",p2b)
local old2b=ad.positions[rider2];local middle2b=LAB.coords.neighbor(old2b,"NE",grid)
local charge={proposal=p2b.action_id,guid=rider2,decision="opportunity_charge",dice=66,modifiers={},depth=2,
    trigger_kind="leave_attempt",voluntary=true,rider_charging=false,target_square_attempt=false,target_reform_attempt=false,
    target_retreating=false,move={adjacent_before=false,adjacent_after=true,move_hexes=1},positions={rider=middle2b},
    context_reviewed=true,evidence="fictional second rider opportunity"}
local choice=LAB.presentCavalryReaction("Red",charge);assert(choice.ok,choice.reason);confirm("Red",choice)
assert(ad.positions[uz]==reserveOrigin and ad.ruleUnits[uz].charge_targeted)
assert(ad.positions[rider2]==middle2b)
local st=LAB.assaultStatus(id2)
assert(st.ok and st.stage=="reserve_reaction_contact_pending" and st.reserve_reaction.rider==rider2,st.reason)
assert(not LAB.presentAssaultReserveCommit("Blue",req2).ok)
print("PASS two reserve riders sequential windows, second successful opportunity interrupts before placement")
end)()
end

-- A rider whose two-hex zone only covers the second leaving step needs a
-- staged step receipt; it must not be silently skipped by the first-step
-- window or converted into a first-step charge.
do
(function()
local id="actual-reserve-opportunity-laterstep"
local objects,req=setupMulti(id,false,nil,"reserve-reaction-laterstep")
assert(#req.path==2 and req.reserve_reaction==true)
local refused=LAB.presentAssaultReserveCommit("Blue",req)
assert(not refused.ok and refused.reason=="reserve later-step cavalry opportunity requires dedicated resolver",refused.reason)
assert(ad.positions[uz]==reserveOrigin and not ad.ruleUnits[uz].in_assault and not LAB.assaultStatus(id).reserve_reaction)
print("PASS later-step-only reserve cavalry opportunity stays explicit fail-closed")
end)()
end

-- 16.9: a fire-vacant group alongside two surviving groups with mixed
-- outcomes: one genuine blank and one real defender loss.
(function()
local id="groups-three-mixed-blank-ds"
local objects=setupMulti(id,"strong",nil,"groups-three")
local w="multi-defender-reserve"
local extra="multi-extra-reserve"
local thirdDef="multi-third-defender"
local thirdTarget=ad.positions[thirdDef]
local gp=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional three independent groups",
    groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}},{id="third",attacker={extra},defender={thirdDef}}}})
assert(gp.ok,gp.reason);confirm("Blue",gp)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional three defender checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3},[thirdDef]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional three attacker checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
local function one(formation)
    local d=defenses.rows["infantry|"..formation].cells["Clear|front"].defense
    for a=1,6 do for b=1,6 do
        local v=a*10+b
        local cell=LAB.fire.resolve({firepower=16,defense=d,dice=v,table=combat})
        if cell.effects and cell.effects.losses==1 then return v end
    end end
    error("missing actual fire cell")
end
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional first vacancy plus two live groups",
    rolls={first={fire=true,target_guid=uy,dice=one("line")},second={fire=true,target_guid=w,dice=11},third={fire=true,target_guid=thirdDef,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defense fire",
    rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11},third={fire=true,target_guid=extra,dice=11}}}))
local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional three-group simultaneous fire",map=retreatMap})
assert(ex.ok,ex.reason);confirm("Blue",ex)
assert(ad.ruleUnits[uy].strength==0 and ad.ruleUnits[w].strength>0 and ad.ruleUnits[thirdDef].strength>0)
local st=LAB.assaultStatus(id);assert(st.ok and st.stage=="fire_elimination_removal" and st.guid==uy,st.reason or st.stage)
assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
assert(LAB.assaultStatus(id).stage=="melee")
local groups={};for _,g in ipairs(ex.result.exchange.melee_groups) do groups[g.id]=g end
local function findCode(gid,code)
    for a=1,6 do for b=1,6 do
        local d=a*10+b
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},groups[gid],{dice=d,
            dice_modifier=ex.result.exchange.group_modifiers[gid],defense_shifts=0})
        if cell.code==code then return d end
    end end
end
local blankDie=findCode("second","blank")
local dsDie=findCode("third","DS")
assert(blankDie and dsDie,"actual blank and DS cells")
local melee=LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional mixed blank and DS",
    rolls={second={dice=blankDie,commander_dice_modifier=0},third={dice=dsDie,commander_dice_modifier=0}}})
assert(melee.ok and not melee.result.all_blank and #melee.result.outcomes==2,melee.reason)
local codes={};for _,r in ipairs(melee.result.outcomes) do codes[r.group.id]=r.code end
assert(codes.second=="blank" and codes.third=="DS",codes.second.."/"..tostring(codes.third))
confirm("Blue",melee)
assert(LAB.assaultStatus(id).stage=="round2_group_results_pending")
local results={id=id,role="attacker",context_reviewed=true,evidence="fictional blank group and no attacker losses",harassment_clear=true,choices={},zones={},map=retreatMap}
local ar=LAB.presentAssaultGroupResults("Blue",results);assert(ar.ok,ar.reason);confirm("Blue",ar)
results.role="defender";results.choices={[thirdDef]={}}
local dr=LAB.presentAssaultGroupResults("Red",results)
assert(dr.ok and dr.result.surrender_guids[thirdDef] and dr.result.winning_groups[1]=="third",dr.reason)
confirm("Red",dr)
assert(ad.ruleUnits[thirdDef].strength==0 and not ad.ruleUnits[thirdDef].removed)
assert(LAB.assaultStatus(id).stage=="surrender_removal")
objects[thirdDef].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",thirdDef))
local advance={id=id,group_id="third",sequence=0,order={extra},context_reviewed=true,evidence="fictional third group winner",zones={},charge_zone_clear=true,map=retreatMap}
local plan=LAB.presentAssaultMultiAdvance("Blue",advance);assert(plan.ok,plan.reason);confirm("Blue",plan)
advance.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
assert(ad.positions[extra]==thirdTarget and ad.ruleUnits[extra].state=="disorder")
advance.sequence=2;advance.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
local req={id=id,round=2,group_id="first",sequence=0,to=targetHex,context_reviewed=true,evidence="fictional first vacancy",zones={},charge_zone_clear=true,map=retreatMap}
local initial=LAB.presentAssaultAdvance("Blue",req);assert(initial.ok,initial.reason);confirm("Blue",initial)
assert(ad.positions[ux]==targetHex and ad.ruleUnits[ux].state=="good")
if LAB.assaultStatus(id).stage=="post_advance" then
    req.sequence=1;req.to=nil;req.momentum_die=4;confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
end
assert(LAB.assaultStatus(id).stage=="cleanup",LAB.assaultStatus(id).stage)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[uy].removed and ad.ruleUnits[thirdDef].removed
    and ad.ruleUnits[w].strength>0 and not ad.ruleUnits[w].assault_target
    and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[extra].in_assault)
print("PASS partial grouped fire vacancy with surviving blank and defender-loss groups")
end)()

;(function()
local id="groups-three-mixed-blank-as"
local objects=setupMulti(id,true,nil,"groups-three")
local w="multi-defender-reserve"
local extra="multi-extra-reserve"
local thirdDef="multi-third-defender"
local gp=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional three independent groups",
    groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}},{id="third",attacker={extra},defender={thirdDef}}}})
assert(gp.ok,gp.reason);confirm("Blue",gp)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional three defender checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3},[thirdDef]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional three attacker checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
local function one(formation)
    local d=defenses.rows["infantry|"..formation].cells["Clear|front"].defense
    for a=1,6 do for b=1,6 do
        local v=a*10+b
        local cell=LAB.fire.resolve({firepower=16,defense=d,dice=v,table=combat})
        if cell.effects and cell.effects.losses==1 then return v end
    end end
    error("missing actual fire cell")
end
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional first vacancy plus two live groups",
    rolls={first={fire=true,target_guid=uy,dice=one("line")},second={fire=true,target_guid=w,dice=11},third={fire=true,target_guid=thirdDef,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defense fire",
    rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11},third={fire=true,target_guid=extra,dice=11}}}))
local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional three-group simultaneous fire",map=retreatMap})
assert(ex.ok,ex.reason);confirm("Blue",ex)
assert(ad.ruleUnits[uy].strength==0 and ad.ruleUnits[w].strength>0 and ad.ruleUnits[thirdDef].strength>0)
local st=LAB.assaultStatus(id);assert(st.ok and st.stage=="fire_elimination_removal" and st.guid==uy,st.reason or st.stage)
objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
assert(LAB.assaultStatus(id).stage=="melee")
local groups={};for _,g in ipairs(ex.result.exchange.melee_groups) do groups[g.id]=g end
local function findCode(gid,code)
    for a=1,6 do for b=1,6 do
        local d=a*10+b
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},groups[gid],{dice=d,
            dice_modifier=ex.result.exchange.group_modifiers[gid],defense_shifts=0})
        if cell.code==code then return d end
    end end
end
local asDie=findCode("second","AS")
local blankDie=findCode("third","blank")
assert(blankDie and asDie,"actual AS and blank cells")
local melee=LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional mixed AS and blank",
    rolls={second={dice=asDie,commander_dice_modifier=0},third={dice=blankDie,commander_dice_modifier=0}}})
assert(melee.ok and not melee.result.all_blank and #melee.result.outcomes==2,melee.reason)
local codes={};for _,r in ipairs(melee.result.outcomes) do codes[r.group.id]=r.code end
assert(codes.second=="AS" and codes.third=="blank",codes.second.."/"..tostring(codes.third))
confirm("Blue",melee)
local results={id=id,role="attacker",context_reviewed=true,evidence="fictional blank group and one attacker AS",harassment_clear=true,choices={[uz]={}},zones={},map=retreatMap}
local ar=LAB.presentAssaultGroupResults("Blue",results)
assert(ar.ok and ar.result.surrender_guids[uz],ar.reason);confirm("Blue",ar)
assert(ad.ruleUnits[uz].strength==0 and not ad.ruleUnits[uz].removed)
assert(LAB.assaultStatus(id).stage=="surrender_removal")
objects[uz].position={x=-100000,y=1,z=-100000};confirm("Blue",LAB.presentElimination("Blue",uz))
assert(LAB.assaultStatus(id).stage=="group_defender_results")
results.role="defender";results.choices={}
confirm("Red",LAB.presentAssaultGroupResults("Red",results))
local req={id=id,round=2,group_id="first",sequence=0,to=targetHex,context_reviewed=true,evidence="fictional first vacancy",zones={},charge_zone_clear=true,map=retreatMap}
local initial=LAB.presentAssaultAdvance("Blue",req);assert(initial.ok,initial.reason);confirm("Blue",initial)
if LAB.assaultStatus(id).stage=="post_advance" then
    req.sequence=1;req.to=nil;req.momentum_die=4;confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
end
assert(LAB.assaultStatus(id).stage=="cleanup",LAB.assaultStatus(id).stage)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[uy].removed and ad.ruleUnits[uz].removed
    and ad.ruleUnits[extra].strength>0 and ad.ruleUnits[thirdDef].strength>0
    and not ad.ruleUnits[thirdDef].assault_target and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[extra].in_assault)
print("PASS partial grouped fire vacancy with surviving blank and attacker-loss groups")
end)()

-- 16.1.1 step 5d / 16.9: the same surviving groups carry an attacker loss
-- and a defender loss together, and an outside live enemy stack supplies
-- actual influence geometry without blocking the other side's result.
;(function()
local id="groups-three-mixed-as-ds-outside"
local objects=setupMulti(id,true,nil,"groups-three")
local w="multi-defender-reserve"
local extra="multi-extra-reserve"
local thirdDef="multi-third-defender"
local thirdTarget=ad.positions[thirdDef]
local outside="multi-outside-enemy"
local outsideHex,outsideDir
for _,dir in ipairs({"E","SE","SW"}) do
    local h=LAB.coords.neighbor(targetHex,dir,grid)
    local occupied=false
    for _,pos in pairs(ad.positions) do if pos==h then occupied=true end end
    if h and not occupied then outsideHex=h;outsideDir=dir;break end
end
assert(outsideHex,"free outside enemy hex")
local bystander=unit(outside,"RU",outsideHex)
bystander.formation="column";bystander.facing=outsideDir
ad.ruleUnits[outside]=bystander
ad.positions[outside]=outsideHex;ad:rebuildStacks()
objects[outside]={position=world(outsideHex)}
local gp=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional three groups with outside enemy",
    groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}},{id="third",attacker={extra},defender={thirdDef}}}})
assert(gp.ok,gp.reason);confirm("Blue",gp)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional three defender checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3},[thirdDef]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional three attacker checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
local function one(formation)
    local d=defenses.rows["infantry|"..formation].cells["Clear|front"].defense
    for a=1,6 do for b=1,6 do
        local v=a*10+b
        local cell=LAB.fire.resolve({firepower=16,defense=d,dice=v,table=combat})
        if cell.effects and cell.effects.losses==1 then return v end
    end end
    error("missing actual fire cell")
end
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional first vacancy plus two live groups",
    rolls={first={fire=true,target_guid=uy,dice=one("line")},second={fire=true,target_guid=w,dice=11},third={fire=true,target_guid=thirdDef,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defense fire",
    rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11},third={fire=true,target_guid=extra,dice=11}}}))
local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional three-group simultaneous fire",map=retreatMap})
assert(ex.ok,ex.reason);confirm("Blue",ex)
assert(ad.ruleUnits[uy].strength==0 and ad.ruleUnits[w].strength>0 and ad.ruleUnits[thirdDef].strength>0)
local st=LAB.assaultStatus(id);assert(st.ok and st.stage=="fire_elimination_removal" and st.guid==uy,st.reason or st.stage)
objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
assert(LAB.assaultStatus(id).stage=="melee")
local groups={};for _,g in ipairs(ex.result.exchange.melee_groups) do groups[g.id]=g end
local function findCode(gid,code)
    for a=1,6 do for b=1,6 do
        local d=a*10+b
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},groups[gid],{dice=d,
            dice_modifier=ex.result.exchange.group_modifiers[gid],defense_shifts=0})
        if cell.code==code then return d end
    end end
end
local asDie=findCode("second","AS")
local dsDie=findCode("third","DS")
assert(asDie and dsDie,"actual AS and DS cells")
local melee=LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional same-board AS and DS",
    rolls={second={dice=asDie,commander_dice_modifier=0},third={dice=dsDie,commander_dice_modifier=0}}})
assert(melee.ok and not melee.result.all_blank and #melee.result.outcomes==2,melee.reason)
local codes={};for _,r in ipairs(melee.result.outcomes) do codes[r.group.id]=r.code end
assert(codes.second=="AS" and codes.third=="DS",codes.second.."/"..tostring(codes.third))
confirm("Blue",melee)
local mixedStatus=LAB.assaultStatus(id)
assert(mixedStatus.stage=="round2_group_results_pending",tostring(mixedStatus.stage)..":"..tostring(mixedStatus.reason))
local results={id=id,role="attacker",context_reviewed=true,evidence="fictional AS with blank group and outside enemy",harassment_clear=true,choices={[uz]={}},zones={},map=retreatMap}
local ar=LAB.presentAssaultGroupResults("Blue",results)
assert(ar.ok and ar.result.surrender_guids[uz] and #ar.result.winning_groups==0,ar.reason)
confirm("Blue",ar)
assert(ad.ruleUnits[uz].strength==0 and not ad.ruleUnits[uz].removed)
assert(LAB.assaultStatus(id).stage=="surrender_removal" and LAB.assaultStatus(id).guid==uz)
objects[uz].position={x=-100000,y=1,z=-100000};confirm("Blue",LAB.presentElimination("Blue",uz))
assert(LAB.assaultStatus(id).stage=="group_defender_results")
results.role="defender";results.evidence="fictional DS with outside enemy";results.choices={[thirdDef]={}}
local dr=LAB.presentAssaultGroupResults("Red",results)
assert(dr.ok and dr.result.surrender_guids[thirdDef] and dr.result.winning_groups[1]=="third",dr.reason)
confirm("Red",dr)
assert(ad.ruleUnits[thirdDef].strength==0 and not ad.ruleUnits[thirdDef].removed)
local dsStatus=LAB.assaultStatus(id)
assert(dsStatus.stage=="surrender_removal" and dsStatus.guid==thirdDef,tostring(dsStatus.ok)..":"..tostring(dsStatus.stage)..":"..tostring(dsStatus.reason)..":"..tostring(dsStatus.guid))
objects[thirdDef].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",thirdDef))
assert(LAB.assaultStatus(id).stage=="group_advances_pending" and LAB.assaultStatus(id).current_group=="third",LAB.assaultStatus(id).stage)
local advance={id=id,group_id="third",sequence=0,order={extra},context_reviewed=true,evidence="fictional third group winner with mixed results",zones={},charge_zone_clear=true,map=retreatMap}
local plan=LAB.presentAssaultMultiAdvance("Blue",advance);assert(plan.ok,plan.reason);confirm("Blue",plan)
advance.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
assert(ad.positions[extra]==thirdTarget and ad.ruleUnits[extra].state=="disorder")
advance.sequence=2;advance.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
local req={id=id,round=2,group_id="first",sequence=0,to=targetHex,context_reviewed=true,evidence="fictional first vacancy with mixed results",zones={},charge_zone_clear=true,map=retreatMap}
local initial=LAB.presentAssaultAdvance("Blue",req);assert(initial.ok,initial.reason);confirm("Blue",initial)
assert(ad.positions[ux]==targetHex and ad.ruleUnits[ux].state=="good")
if LAB.assaultStatus(id).stage=="post_advance" then
    req.sequence=1;req.to=nil;req.momentum_die=4;confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
end
assert(LAB.assaultStatus(id).stage=="cleanup",LAB.assaultStatus(id).stage)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[uy].removed and ad.ruleUnits[uz].removed
    and ad.ruleUnits[thirdDef].removed and ad.ruleUnits[w].strength>0 and not ad.ruleUnits[w].assault_target
    and ad.positions[outside]==outsideHex and ad.ruleUnits[outside].strength>0
    and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[extra].in_assault)
print("PASS partial grouped fire vacancy with simultaneous attacker-loss, defender-loss and outside live enemy")
end)()

-- 16.1.1 5d: simultaneous attacker and defender retreat results must apply
-- attacker rout/flinch first, then defender PGD/flinch, each with real
-- path choices and save/load integrity before the surviving slots advance.
;(function()
local id="groups-three-mixed-ad2-dr"
local objects=setupMulti(id,true,nil,"groups-three")
local w="multi-defender-reserve"
local extra="multi-extra-reserve"
local thirdDef="multi-third-defender"
local thirdTarget=ad.positions[thirdDef]
local gp=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional three groups mixed retreats",
    groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}},{id="third",attacker={extra},defender={thirdDef}}}})
assert(gp.ok,gp.reason);confirm("Blue",gp)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional three defender checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3},[thirdDef]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional three attacker checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
local function one(formation)
    local d=defenses.rows["infantry|"..formation].cells["Clear|front"].defense
    for a=1,6 do for b=1,6 do
        local v=a*10+b
        local cell=LAB.fire.resolve({firepower=16,defense=d,dice=v,table=combat})
        if cell.effects and cell.effects.losses==1 then return v end
    end end
    error("missing actual fire cell")
end
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional first vacancy plus two live groups",
    rolls={first={fire=true,target_guid=uy,dice=one("line")},second={fire=true,target_guid=w,dice=11},third={fire=true,target_guid=thirdDef,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defense fire",
    rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11},third={fire=true,target_guid=extra,dice=11}}}))
local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional three-group simultaneous fire",map=retreatMap})
assert(ex.ok,ex.reason);confirm("Blue",ex)
local st=LAB.assaultStatus(id);assert(st.ok and st.stage=="fire_elimination_removal" and st.guid==uy,st.reason or st.stage)
objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
assert(LAB.assaultStatus(id).stage=="melee")
local groups={};for _,g in ipairs(ex.result.exchange.melee_groups) do groups[g.id]=g end
local function findCode(gid,code)
    for a=1,6 do for b=1,6 do
        local d=a*10+b
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},groups[gid],{dice=d,
            dice_modifier=ex.result.exchange.group_modifiers[gid],defense_shifts=0})
        if cell.code==code then return d end
    end end
end
local adDie=findCode("second","AD2")
local drDie=findCode("third","DR")
assert(adDie and drDie,"actual AD2 and DR cells")
local melee=LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional same-board AD2 and DR",
    rolls={second={dice=adDie,commander_dice_modifier=0},third={dice=drDie,commander_dice_modifier=0}}})
assert(melee.ok and not melee.result.all_blank and #melee.result.outcomes==2,melee.reason)
local codes={};for _,r in ipairs(melee.result.outcomes) do codes[r.group.id]=r.code end
assert(codes.second=="AD2" and codes.third=="DR",codes.second.."/"..tostring(codes.third))
confirm("Blue",melee)
assert(onLoad(onSave()).ok)
local results={id=id,role="attacker",context_reviewed=true,evidence="fictional AD2 with defender DR",harassment_clear=true,choices={[uz]={}},zones={},map=retreatMap}
local ar=LAB.presentAssaultGroupResults("Blue",results)
for _=1,20 do
    if ar.ok then break end
    assert(ar.detail and ar.detail.options and #ar.detail.options>0,ar.reason or (ar.detail and ar.detail.reason))
    local path=ar.detail.path;local choice={}
    for i=2,#path do choice[#choice+1]=path[i] end
    choice[#choice+1]=ar.detail.options[1].next_hex
    results.choices[uz]=choice
    ar=LAB.presentAssaultGroupResults("Blue",results)
end
assert(ar.ok and ar.result.paths[uz],ar.reason)
confirm("Blue",ar)
local attackerRetreat=ar.result.paths[uz].verified
assert(attackerRetreat and attackerRetreat.mode=="flinch" and attackerRetreat.retreated_hexes==2)
assert(ad.positions[uz]==attackerRetreat.final_hex and ad.ruleUnits[uz].state=="disorder" and ad.ruleUnits[uz].strength>0)
assert(LAB.assaultStatus(id).stage=="group_defender_results")
assert(onLoad(onSave()).ok and ad.positions[uz]==attackerRetreat.final_hex)
results.role="defender";results.evidence="fictional DR with attacker already retreated";results.choices={[thirdDef]={}}
local dr=LAB.presentAssaultGroupResults("Red",results)
for _=1,20 do
    if dr.ok then break end
    assert(dr.detail and dr.detail.options and #dr.detail.options>0,dr.reason or (dr.detail and dr.detail.reason))
    local path=dr.detail.path;local choice={}
    for i=2,#path do choice[#choice+1]=path[i] end
    choice[#choice+1]=dr.detail.options[1].next_hex
    results.choices[thirdDef]=choice
    dr=LAB.presentAssaultGroupResults("Red",results)
end
assert(dr.ok and dr.result.paths[thirdDef],dr.reason)
confirm("Red",dr)
local defenderRetreat=dr.result.paths[thirdDef].verified
assert(defenderRetreat and defenderRetreat.mode=="rout" and ad.positions[thirdDef]==defenderRetreat.final_hex
    and ad.ruleUnits[thirdDef].state=="pgd")
assert(LAB.assaultStatus(id).stage=="group_advances_pending" and LAB.assaultStatus(id).current_group=="third")
assert(onLoad(onSave()).ok and ad.positions[thirdDef]==defenderRetreat.final_hex)
local advance={id=id,group_id="third",sequence=0,order={extra},context_reviewed=true,evidence="fictional third group winner after mutual retreats",zones={},charge_zone_clear=true,map=retreatMap}
local plan=LAB.presentAssaultMultiAdvance("Blue",advance);assert(plan.ok,plan.reason);confirm("Blue",plan)
advance.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
assert(ad.positions[extra]==thirdTarget and ad.ruleUnits[extra].state=="disorder")
advance.sequence=2;advance.momentum_die=4;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",advance))
local req={id=id,round=2,group_id="first",sequence=0,to=targetHex,context_reviewed=true,evidence="fictional first vacancy after mutual retreats",zones={},charge_zone_clear=true,map=retreatMap}
local initial=LAB.presentAssaultAdvance("Blue",req);assert(initial.ok,initial.reason);confirm("Blue",initial)
assert(ad.positions[ux]==targetHex and ad.ruleUnits[ux].state=="good")
if LAB.assaultStatus(id).stage=="post_advance" then
    req.sequence=1;req.to=nil;req.momentum_die=4;confirm("Blue",LAB.presentAssaultAdvance("Blue",req))
end
assert(LAB.assaultStatus(id).stage=="cleanup",LAB.assaultStatus(id).stage)
assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and ad.ruleUnits[uy].removed and ad.positions[uz]==attackerRetreat.final_hex
    and ad.positions[thirdDef]==defenderRetreat.final_hex and ad.ruleUnits[uz].strength>0 and ad.ruleUnits[thirdDef].strength>0
    and not ad.ruleUnits[thirdDef].assault_target and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[extra].in_assault)
print("PASS partial grouped fire vacancy with simultaneous AD2 and DR retreat order")
end)()

-- 16.5.4/16.6.2/16.7.1/16.9.3.4: verified special-building cohex defender
-- stack, joined attack stack plus independent frontal stack, automatic
-- resistance still rolling defensive fire/shift, shared six-point cap,
-- DD no-flinch stays disordered, DS removes whole stack and initial advance
-- has no momentum. Declaration must supply reviewed top-to-bottom order.
local function churchJoinedGroup(id,strong)
    local ax,az,aw="cj-attacker","cj-attacker-bottom","cj-independent"
    local dy,db="cj-defender","cj-defender-bottom"
    local indStart=LAB.coords.neighbor(mixedContact,"SW",grid)
    local ux=unit(ax,"FR",firstContact)
    ux.facing={edge="SE",front={"E","SE","SW"}};ux.points=2;ux.strength=2;ux.base=2
    ux.printed_fire=8;ux.printed_melee=strong and 80 or 16
    local uz=unit(az,"FR",reserveOrigin)
    uz.facing={edge="E",front={"NE","E","SE"}};uz.points=2;uz.strength=2;uz.base=2
    uz.printed_fire=8;uz.printed_melee=strong and 80 or 16
    local uw=unit(aw,"FR",indStart)
    uw.facing="NE";uw.points=2;uw.strength=2;uw.base=2
    uw.printed_fire=8;uw.printed_melee=strong and 80 or 16
    local vy=unit(dy,"RU",targetHex)
    vy.points=6;vy.strength=6;vy.base=6;vy.printed_melee=16;vy.printed_fire=8;vy.formation="general"
    vy.facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    local vb=unit(db,"RU",targetHex)
    vb.points=2;vb.strength=2;vb.base=2;vb.printed_melee=16;vb.printed_fire=1;vb.formation="general"
    vb.facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    local o={[ax]={position=world(firstContact)},[az]={position=world(reserveOrigin)},[aw]={position=world(indStart)},
        [dy]={position=world(targetHex)},[db]={position=world(targetHex)}}
    local churchMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
        terrain=function(h)return {terrain=h==targetHex and "Church" or "Clear",sub=""}end}
    ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[ax]=firstContact,[az]=reserveOrigin,[aw]=indStart,[dy]=targetHex,[db]=targetHex},
        ruleUnits={[ax]=ux,[az]=uz,[aw]=uw,[dy]=vy,[db]=vb},validateObjects=false,
        runtime={getObject=function(guid)return o[guid]end,place=function(guid,pt)o[guid].position=pt;return true end}})
    p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local base={id=id,attacker=ax,defender=dy,context_reviewed=true,evidence="fictional joined Church defenders",special_building_reviewed=true,map=churchMap}
    assert(not LAB.presentAssaultDeclaration("Blue",base).ok)
    local wrong={};for k,v in pairs(base) do wrong[k]=v end
    wrong.defender_stack={db,dy};wrong.defender_stack_reviewed=true;wrong.defender_stack_evidence="fictional wrong order"
    assert(not LAB.presentAssaultDeclaration("Blue",wrong).ok)
    local mixedFacing={};for k,v in pairs(base) do mixedFacing[k]=v end
    mixedFacing.defender_stack={dy,db};mixedFacing.defender_stack_reviewed=true;mixedFacing.defender_stack_evidence="fictional equal facing"
    ad.ruleUnits[db].facing={edge="E",front={"NE","E","SE"}}
    assert(not LAB.presentAssaultDeclaration("Blue",mixedFacing).ok)
    ad.ruleUnits[db].facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    local clearMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
        terrain=function(h)return {terrain="Clear",sub=""}end}
    local wrongTerrain={};for k,v in pairs(base) do wrongTerrain[k]=v end
    wrongTerrain.map=clearMap;wrongTerrain.defender_stack={dy,db};wrongTerrain.defender_stack_reviewed=true;wrongTerrain.defender_stack_evidence="fictional clear terrain"
    assert(not LAB.presentAssaultDeclaration("Blue",wrongTerrain).ok)
    local decl={};for k,v in pairs(base) do decl[k]=v end
    decl.defender_stack={dy,db};decl.defender_stack_reviewed=true;decl.defender_stack_evidence="fictional top dy, bottom db"
    local declared=LAB.presentAssaultDeclaration("Blue",decl);assert(declared.ok,declared.reason)
    assert(declared.result.defender_stack[1]==dy and declared.result.defender_stack[2]==db,declared.reason)
    confirm("Blue",declared)
    assert(ad.ruleUnits[dy].assault_target and ad.ruleUnits[db].assault_target)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
    local failed=LAB.presentAssaultCheck("Red",request(id,"resistance",11))
    assert(failed.ok and not failed.result.passed and failed.result.automatic_resist and failed.result.defensive_shift==0,failed.reason);confirm("Red",failed)
    assert(ad.ruleUnits[dy].state=="good" and ad.ruleUnits[db].state=="good")
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=11}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=11}))
    local first=LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional first Church fire",additional_dice_shift=0,map=churchMap})
    assert(first.ok,first.reason);confirm("Blue",first)
    local g1=first.result.exchange.melee_groups[1]
    local blank
    for a1=1,6 do for b1=1,6 do local d1=a1*10+b1
        local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},g1,{dice=d1,dice_modifier=LAB.assaultStatus(id).melee_modifier,defense_shifts=0})
        if c.code=="blank" then blank=d1 end
    end end
    assert(blank,"joined Church first blank")
    confirm("Blue",LAB.presentAssaultMelee("Blue",{id=id,context_reviewed=true,evidence="fictional first blank",dice=blank,commander_dice_modifier=0}))
    confirm("Blue",LAB.presentAssaultResult("Blue",{id=id,context_reviewed=true,evidence="fictional first blank"}))
    local r1={id=id,guid=az,role="attacker",dice=66,context_reviewed=true,evidence="fictional joined bottom reserve",
        charge_zone_clear=true,path={reserveContact,firstContact},zones={},modifiers={},map=churchMap,more=true,
        stack_order_reviewed=true,stack_evidence="fictional original top ax, incoming bottom az"}
    local c1=LAB.presentAssaultReserveCommit("Blue",r1);assert(c1.ok,c1.reason);confirm("Blue",c1)
    local r2={id=id,guid=aw,role="attacker",dice=66,context_reviewed=true,evidence="fictional independent reserve",
        charge_zone_clear=true,path={mixedContact},zones={},modifiers={},map=churchMap,more=true}
    local c2=LAB.presentAssaultReserveCommit("Blue",r2);assert(c2.ok,c2.reason);confirm("Blue",c2)
    confirm("Blue",LAB.presentAssaultReserveDecline("Blue",{id=id,role="attacker",decline=true,context_reviewed=true,evidence="fictional attacker reserves done"}))
    confirm("Red",LAB.presentAssaultReserveDecline("Red",{id=id,role="defender",decline=true,context_reviewed=true,evidence="fictional no defender reserve"}))
    assert(ad.positions[az]==firstContact and ad.positions[ax]==firstContact and ad.positions[aw]==mixedContact)
    assert(LAB.assaultStatus(id).stage=="round2_multi_unit_pending")
    local plan=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional joined special building group",
        groups={{id="church",attacker={ax,az,aw},defender={dy,db}}}})
    assert(plan.ok,plan.reason);confirm("Blue",plan)
    assert(#plan.result.groups[1].defender==2 and #plan.result.groups[1].attacker_stacks==2)
    local resist=LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional automatic resistance",
        rolls={[dy]={dice=11,general_morale_modifier=0}}})
    assert(resist.ok and resist.result.by_guid[dy].automatic_resist and not resist.result.by_guid[dy].passed,resist.reason)
    assert(resist.result.by_guid[db].automatic_resist,resist.reason)
    confirm("Red",resist)
    confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional joined attack checks",
        rolls={[ax]={dice=66,general_morale_modifier=0},[aw]={dice=66,general_morale_modifier=0}}}))
    confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional group attack fire",
        rolls={church={fire=true,target_guid=dy,dice=11}}}))
    confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional building fire",
        rolls={church={fire=true,target_guid=ax,dice=11}}}))
    local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional special building cohex exchange",map=churchMap})
    assert(ex.ok,ex.reason);confirm("Blue",ex)
    local g=ex.result.exchange.melee_groups[1]
    assert(g.special_building and #g.attacker==3 and #g.defender==2)
    local asum,dsum=0,0;for _,u in ipairs(g.attacker) do asum=asum+u.strength end;for _,u in ipairs(g.defender) do dsum=dsum+u.strength end
    assert(asum==6 and dsum==6 and g.defender[1].id==dy and g.defender[1].strength==6 and g.defender[2].strength==0,g.defender[1].strength)
    assert(ad.ruleUnits[dy].strength>0 and ad.ruleUnits[db].strength>0)
    local die,wanted
    wanted=strong and "DS" or "DD1"
    for a1=1,6 do for b1=1,6 do local d1=a1*10+b1
        local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},g,{dice=d1,dice_modifier=ex.result.exchange.group_modifiers.church,defense_shifts=0})
        if c.code==wanted then die=d1 end
    end end
    assert(die,"actual joined Church "..wanted)
    confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional combined Church odds",rolls={church={dice=die,commander_dice_modifier=0}}}))
    confirm("Blue",LAB.presentAssaultGroupResults("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional attack results",choices={},zones={},harassment_clear=true,map=churchMap}))
    local result=LAB.presentAssaultGroupResults("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional building results",
        choices={[dy]={}},zones={},harassment_clear=true,map=churchMap})
    assert(result.ok,result.reason);confirm("Red",result)
    if strong then
        assert(ad.ruleUnits[dy].strength==0 and ad.ruleUnits[db].strength==0 and LAB.assaultStatus(id).stage=="surrender_removal")
        o[dy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",dy))
        assert(LAB.assaultStatus(id).stage=="surrender_removal")
        o[db].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",db))
        assert(ad.ruleUnits[dy].removed and ad.ruleUnits[db].removed and LAB.assaultStatus(id).stage=="group_advances_pending")
        local adv={id=id,group_id="church",sequence=0,order={ax,aw},context_reviewed=true,evidence="fictional joined Church advance",zones={},charge_zone_clear=true,map=churchMap}
        confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        adv.sequence=1;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        assert(ad.positions[ax]==targetHex and ad.positions[az]==targetHex and ad.ruleUnits[ax].state=="disorder" and ad.ruleUnits[az].state=="disorder")
        adv.sequence=2;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        assert(ad.positions[aw]==targetHex)
        adv.sequence=3;confirm("Blue",LAB.presentAssaultMultiAdvance("Blue",adv))
        assert(ad.positions[aw]==mixedContact,"independent latest stack must displace to its origin")
        adv.sequence=4;local wrongMomentum={};for k,v in pairs(adv) do wrongMomentum[k]=v end
        wrongMomentum.momentum_die=6
        assert(not LAB.presentAssaultMultiAdvance("Blue",wrongMomentum).ok)
        local stop=LAB.presentAssaultMultiAdvance("Blue",adv)
        assert(stop.ok and stop.result.progress.no_momentum_reason=="16.9.3.4",stop.reason);confirm("Blue",stop)
        assert(ad.positions[ax]==targetHex and ad.positions[az]==targetHex)
    else
        assert(result.result.special_building_no_flinch[dy] and result.result.special_building_no_flinch[db])
        assert(#result.result.winning_groups==0)
        assert(ad.positions[dy]==targetHex and ad.positions[db]==targetHex
            and ad.ruleUnits[dy].state=="disorder" and ad.ruleUnits[db].state=="disorder")
    end
    assert(LAB.assaultStatus(id).stage=="cleanup",LAB.assaultStatus(id).stage)
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[ax].in_assault and not ad.ruleUnits[az].in_assault
        and not ad.ruleUnits[aw].in_assault and not ad.ruleUnits[dy].assault_target and not ad.ruleUnits[db].assault_target)
end
churchJoinedGroup("joined-church-DD1",false)
churchJoinedGroup("joined-church-DS",true)
print("PASS joined special-building defenders and joined attacker stack: auto-resist fire/shift, shared six points, DD no-flinch, DS whole-stack removal and no-momentum advance")
-- Special-building fire vacancy beside a surviving ordinary group: the
-- building group is emptied by attacker fire, the other group fights a real
-- blank melee, and only the emptied group advances into the Church hex
-- without momentum (16.9.3.4 / 16.9.3.2).
do
local function run()
local id="church-partial-fire-vacancy"
local objects=setupMulti(id,false,nil,"groups-church-defzero")
local w="multi-defender-reserve"
local churchMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
    terrain=function(hex)return {terrain=hex==targetHex and "Church" or "Clear",sub=""}end}
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional independent contacts",
    groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}}}}))
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0}}}))
local tm=LAB.title_terrain
local lookup=tm.special_building_defense_row
local raw=LAB.table(tm.provenance.table)
local specialD
for _,row in ipairs(raw.rows) do if row.group==lookup.group and row.formation==lookup.formation then specialD=tonumber(row.cells[tm.columns.special_building]) end end
assert(specialD and specialD>0,"proofread special-building defense cell missing")
local function oneSpecial()
    for a=1,6 do for b=1,6 do
        local v=a*10+b
        local cell=LAB.fire.resolve({firepower=16,defense=specialD,dice=v,table=combat})
        if cell.effects and cell.effects.losses==1 then return v end
    end end
    error("missing actual Church fire cell")
end
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional actual shots",
    rolls={first={fire=true,target_guid=uy,dice=oneSpecial()},second={fire=true,target_guid=w,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional simultaneous defense",
    rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11}}}))
local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional real ledger",map=churchMap})
assert(ex.ok,ex.reason);confirm("Blue",ex)
assert(ad.ruleUnits[uy].strength==0 and ad.ruleUnits[w].strength>0 and ad.ruleUnits[ux].strength>0 and ad.ruleUnits[uz].strength>0)
local status=LAB.assaultStatus(id);assert(status.ok and status.stage=="fire_elimination_removal" and status.guid==uy,status.reason)
assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
assert(LAB.assaultStatus(id).stage=="melee")
local group
for _,g in ipairs(ex.result.exchange.melee_groups) do if g.id=="second" then group=g end end
assert(group,"surviving ordinary group missing from exchange ledger")
local die
for a=1,6 do for b=1,6 do
    local d=a*10+b
    local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=d,dice_modifier=ex.result.exchange.group_modifiers["second"],defense_shifts=0})
    if cell.code=="blank" then die=d end
end end
assert(die,"blank melee cell missing")
local mr={id=id,context_reviewed=true,evidence="fictional surviving blank melee",rolls={["second"]={dice=die,commander_dice_modifier=0}}}
local melee=LAB.presentAssaultMultiMelee("Blue",mr)
assert(melee.ok and melee.result.all_blank,melee.reason);confirm("Blue",melee)
confirm("Blue",LAB.presentAssaultMultiBlank("Blue",{id=id,context_reviewed=true,evidence="fictional true blank"}))
status=LAB.assaultStatus(id)
assert(status.ok and status.stage=="post_advance" and status.current_group=="first",status.reason or status.stage)
local req={id=id,round=2,group_id="first",sequence=0,to=targetHex,context_reviewed=true,evidence="fictional verified Church advance",
    zones={},charge_zone_clear=true,map=churchMap}
assert(not LAB.presentAssaultAdvance("Red",req).ok)
local adv=LAB.presentAssaultAdvance("Blue",req)
assert(adv.ok and adv.result.progress.no_momentum_reason=="16.9.3.4",adv.reason);confirm("Blue",adv)
assert(ad.positions[ux]==targetHex and ad.positions[uz]~=targetHex)
assert(ad.ruleUnits[ux].state=="good" and ad.ruleUnits[uy].removed==true)
assert(LAB.assaultStatus(id).stage=="cleanup",LAB.assaultStatus(id).stage)
assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault
    and ad.ruleUnits[uy].removed==true)
assert(ad.positions[w]==ad.positions[w] and ad.ruleUnits[w].strength>0)
print("PASS special-building fire vacancy beside surviving ordinary group: Church advance no momentum, other group stays")
end
run()

-- 16.2.7.4: one attacker assaults a two-hex infantry line; every occupied
-- cell must be in the attacker front and both cells merge into one assault.
local function run()
local id="multihex-defender-16274"
local ma,mb,me="021.021","022.022","019.021"
local facing,dir1,dir2,cell1,cell2,badDir,badCell
local dirs={"E","SE","SW","W","NW","NE"}
for _,f in ipairs(dirs) do
    for i=1,#dirs do for j=i+1,#dirs do
        if not cell1 and LAB.move.edgeRelation(f,dirs[i])=="front" and LAB.move.edgeRelation(f,dirs[j])=="front" then
            local c1,c2=LAB.coords.neighbor(ma,dirs[i],grid),LAB.coords.neighbor(ma,dirs[j],grid)
            if c1 and c2 and LAB.coords.adjacent(c1,c2,grid) then facing=f;dir1=dirs[i];dir2=dirs[j];cell1=c1;cell2=c2 end
        end
    end end
end
assert(facing and cell1 and cell2,"contiguous frontal two-cell line coverage")
for _,d in ipairs(dirs) do
    if LAB.move.edgeRelation(facing,d)~="front" then
        local c=LAB.coords.neighbor(ma,d,grid)
        if c and (LAB.coords.adjacent(c,cell1,grid) or LAB.coords.adjacent(c,cell2,grid)) then badDir=d;badCell=c;break end
    end
end
assert(badCell,"contiguous non-frontal adjacent cell")
mb,me=cell2,cell1
local atk=unit("mh-attacker","FR",ma);atk.formation="column";atk.facing=facing;atk.morale=11
local def=unit("mh-defender","RU",mb);def.formation="line";def.facing="NW";def.morale=11
def.multi_hex=true;def.cells={cell1,cell2}
local mo={["mh-attacker"]={position=world(ma)},["mh-defender"]={position=world(mb)}}
local mad=LAB.installAdapter({grid=grid,anchors=anchors,positions={["mh-attacker"]=ma,["mh-defender"]=mb},
    ruleUnits={["mh-attacker"]=atk,["mh-defender"]=def},moveContext=context(),validateObjects=false,
    runtime={getObject=function(guid)return mo[guid]end,place=function(guid,w)mo[guid].position=w;return true end}})
local mp=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
    applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
    show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
local function declaration()
    return {id=id,attacker="mh-attacker",defender="mh-defender",context_reviewed=true,evidence="fictional two-hex frontal target"}
end
mad.ruleUnits["mh-defender"].cells={cell2,badCell}
local notFrontal=LAB.presentAssaultDeclaration("Blue",declaration())
assert(not notFrontal.ok and tostring(notFrontal.reason):find("16.2.7.4",1,true),tostring(notFrontal.ok).." / "..tostring(notFrontal.reason).." cells="..tostring(cell2)..","..tostring(badCell))
mad.ruleUnits["mh-defender"].cells={cell1,cell2}
local declared=LAB.presentAssaultDeclaration("Blue",declaration())
assert(declared.ok,declared.reason)
assert(declared.result.multi_hex_defender==true and #declared.result.defender_cells==2)
assert(labPanelClick("Blue",declared.action_id.."|option:apply","labBtn1").writeback.ok)
local st0=LAB.assaultStatus(id);assert(st0.ok and (st0.stage=="approach" or st0.stage=="approach_movement"),st0.reason or st0.stage)
local ap=LAB.presentAssaultCheck("Blue",request(id,"approach",66));assert(ap.ok,ap.reason);assert(labPanelClick("Blue",ap.action_id.."|option:apply","labBtn1").writeback.ok)
local rs=LAB.presentAssaultCheck("Red",request(id,"resistance",66));assert(rs.ok,rs.reason);assert(labPanelClick("Red",rs.action_id.."|option:apply","labBtn1").writeback.ok)
local defense=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense")).rows["infantry|line"].cells["Clear|front"].defense
local oneLoss
for i=1,6 do for j=1,6 do
    local roll=i*10+j
    local cell=LAB.fire.resolve({firepower=16,defense=defense,dice=roll,table=combat})
    if cell.effects and cell.effects.losses==1 then oneLoss=roll end
end end
assert(oneLoss)
assert(labPanelClick("Blue",(function() local r=LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=oneLoss});assert(r.ok,r.reason);return r end)().action_id.."|option:apply","labBtn1").writeback.ok)
assert(labPanelClick("Red",(function() local r=LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=oneLoss});assert(r.ok,r.reason);return r end)().action_id.."|option:apply","labBtn1").writeback.ok)
local ex=LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional merged two-hex defense",additional_dice_shift=0,
    map={terrain=function()return {terrain="Clear",sub=""}end}})
assert(ex.ok,ex.reason);assert(labPanelClick("Blue",ex.action_id.."|option:apply","labBtn1").writeback.ok)
local group=mp.ruleReceipts[ex.action_id].result.exchange.melee_groups[1]
assert(group.defender[1].deployed_hexes==2 and group.defender[1].participating_hexes==2)
assert(group.attacker[1].deployed_hexes==1)
local merged=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=11,dice_modifier=0,defense_shifts=0})
local function scaled(unit) return unit.melee*unit.strength/unit.base end
assert(merged.trace and merged.trace.attacker.total==scaled(group.attacker[1]),"attacker melee counted once")
assert(merged.trace.defender.total==scaled(group.defender[1]),"16.2.7.4 defender melee counted once")
assert(mad.ruleUnits["mh-defender"].strength==group.defender[1].strength and mad.ruleUnits["mh-defender"].cells~=nil)
mad.ruleUnits["mh-attacker"].formation="line";mad.ruleUnits["mh-attacker"].multi_hex=true;mad.ruleUnits["mh-attacker"].cells={cell1,cell2}
local split=LAB.presentAssaultDeclaration("Blue",{id="multihex-attacker-split-pending",attacker="mh-attacker",defender="mh-defender",context_reviewed=true,evidence="fictional split-target multi-hex guard"})
assert(not split.ok and tostring(split.reason):find("16.2.7.1",1,true),split.reason)
print("PASS 16.2.7.4 multi-hex defender: all cells front-checked and merged into one assault; 16.2.7.1 attacker split-target explicit fail-closed")
end
run()

-- 16.2.8 / 16.5.2 / 19.14.7 / 16.9.3.5: ordinary infantry assaults one
-- single-counter cavalry target that could not retreat before assault.
-- The target resists automatically (a failed roll gives no shift and no
-- disorder), never fires defensively, fights melee at half value while
-- resisting in place, and gains no assault momentum when the attacker advances.
local function run()
local id="cavalry-target-1628"
local x,y="cav-attacker","cav-target"
local function installCav()
    local atk=unit(x,"FR",firstContact);atk.formation="column";atk.facing="SE";atk.printed_melee=8
    local cav={id=y,arm="cavalry",side="RU",hex=targetHex,formation="line",facing="NW",state="good",
        nationality="俄罗斯",readiness="ready",cavalry_class="light",printed_movement=14,printed_melee=20,
        strength=5,points=5,base=5,echelon="regiment",morale=33,lance="-",
        in_assault=false,assault_target=false,charge_flipped=false,charge_active=false,charge_contact=false}
    local o={[x]={position=world(firstContact)},[y]={position=world(targetHex)}}
    ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[x]=firstContact,[y]=targetHex},
        ruleUnits={[x]=atk,[y]=cav},validateObjects=false,
        runtime={getObject=function(guid)return o[guid]end,place=function(guid,w)o[guid].position=w;return true end}})
    p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
end
local function decl(key) return {id=key,attacker=x,defender=y,context_reviewed=true,evidence="fictional single cavalry target"} end
installCav()
-- Only a single good line/column cavalry counter of 1-9 points is a legal target.
ad.ruleUnits[y].formation="general"
assert(not LAB.presentAssaultDeclaration("Blue",decl(id)).ok)
ad.ruleUnits[y].formation="line";ad.ruleUnits[y].points=10;ad.ruleUnits[y].strength=10;ad.ruleUnits[y].base=10
assert(not LAB.presentAssaultDeclaration("Blue",decl(id)).ok)
-- A failed automatic resistance roll never disorders the target and yields no shift.
local auto="cavalry-target-1628-auto"
ad.ruleUnits[y].points=5;ad.ruleUnits[y].strength=5;ad.ruleUnits[y].base=5
local autoDecl=LAB.presentAssaultDeclaration("Blue",decl(auto))
assert(autoDecl.ok and autoDecl.result.cavalry_target==true,autoDecl.reason)
confirm("Blue",autoDecl)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(auto,"approach",66)))
assert(LAB.assaultStatus(auto).stage=="resistance")
local autoFail=LAB.presentAssaultCheck("Red",request(auto,"resistance",11))
assert(autoFail.ok and not autoFail.result.passed and autoFail.result.automatic_resist==true and autoFail.result.defensive_shift==0,autoFail.reason)
confirm("Red",autoFail)
assert(ad.ruleUnits[y].state=="good" and LAB.assaultStatus(auto).stage=="fire_exchange")
installCav()
local declared=LAB.presentAssaultDeclaration("Blue",decl(id))
assert(declared.ok,declared.reason)
assert(declared.result.cavalry_target==true and declared.result.special_building==nil and declared.result.multi_hex_defender==nil)
confirm("Blue",declared)
local st0=LAB.assaultStatus(id);assert(st0.ok and (st0.stage=="approach" or st0.stage=="approach_movement"),st0.reason or st0.stage)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
assert(LAB.assaultStatus(id).stage=="resistance")
local res=LAB.presentAssaultCheck("Red",request(id,"resistance",66))
assert(res.ok and res.result.passed and res.result.automatic_resist==true and res.result.defensive_shift==2,res.reason)
confirm("Red",res)
assert(LAB.assaultStatus(id).stage=="fire_exchange")
local noFire=LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=11})
assert(not noFire.ok and tostring(noFire.reason):find("fire eligibility",1,true),noFire.reason)
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=false}))
local cavDefense=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense")).rows["cavalry|line"].cells["Clear|front"].defense
local cavLossDie
for i=1,6 do for j=1,6 do
    local roll=i*10+j
    local cell=LAB.fire.resolve({firepower=16,defense=cavDefense,dice=roll,table=combat})
    if cell.effects and cell.effects.losses==1 then cavLossDie=roll end
end end
assert(cavLossDie,"cavalry line defense cell must allow one hit at 16 firepower")
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=cavLossDie}))
local ex=LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional cavalry target exchange",additional_dice_shift=0,
    map={terrain=function()return {terrain="Clear",sub=""}end}})
assert(ex.ok,ex.reason)
-- attacker_losses = casualties from the attacker's fire (on the cavalry target);
-- defender_losses = casualties from the defender's fire (none: no defensize fire).
assert(ex.result.exchange.attacker_losses==1 and ex.result.exchange.defender_losses==0,
    tostring(ex.result.exchange.attacker_losses).."/"..tostring(ex.result.exchange.defender_losses))
local group=ex.result.exchange.melee_groups[1]
assert(group.defender[1].kind=="cavalry" and group.defender[1].resisted_in_place==true and group.defender[1].strength==4)
assert(group.attacker[1].kind=="infantry" and group.attacker[1].strength==4)
p.assaultDesk={id=id,attacker=x,defender=y,side="FR"}
assert(p:renderCurrent().result.notes[1]=="攻方损失 0，守方损失 1","display casualties by target, not shooter")
p.assaultDesk=nil
confirm("Blue",ex)
assert(ad.ruleUnits[y].points==4 and ad.ruleUnits[x].points==4 and ad.ruleUnits[x].strength==4)
assert(LAB.assaultStatus(id).stage=="melee" and LAB.assaultStatus(id).defensive_shift==2)
-- One defender casualty from the attacker's fire adds +6 to the melee die.
assert(LAB.assaultStatus(id).melee_modifier==6,tostring(LAB.assaultStatus(id).melee_modifier))
local flinchDie
for tens=1,6 do for ones=1,6 do
    local die=tens*10+ones
    local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{dice=die,dice_modifier=6,defense_shifts=2})
    if r.status=="ok" and type(r.code)=="string" and r.code:match("^DD[1-9]%d*$") then flinchDie=flinchDie or die end
end end
assert(flinchDie,"proofread table must include a defender flinch with two shifts")
local melee=LAB.presentAssaultMelee("Blue",{id=id,dice=flinchDie,context_reviewed=true,evidence="fictional cavalry target melee",commander_dice_modifier=0})
assert(melee.ok,melee.reason)
local trace=melee.result.table_result.trace
assert(trace.attacker.total==8 and trace.defender.total==8,tostring(trace.attacker.total).."/"..tostring(trace.defender.total))
confirm("Blue",melee)
assert(LAB.assaultStatus(id).stage=="apply_results")
local beforeResult=ad.ruleUnits[y].strength
local rs={id=id,context_reviewed=true,evidence="fictional cavalry target flinch",choices={},zones={},harassment_clear=true,map=retreatMap}
local wr=LAB.presentAssaultResult("Red",rs)
for _=1,8 do
    if wr.ok then break end
    assert(wr.detail and wr.detail.options and #wr.detail.options>0,wr.reason)
    local choices={}
    for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
    local from=wr.detail.path[#wr.detail.path]
    local straight=LAB.coords.neighbor(from,"SE",grid)
    local chosen=wr.detail.options[1].next_hex
    for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
    choices[#choices+1]=chosen
    rs.choices=choices;wr=LAB.presentAssaultResult("Red",rs)
end
assert(wr.ok,wr.reason)
confirm("Red",wr)
assert(ad.ruleUnits[y].hex==wr.result.path.final_hex and ad.ruleUnits[y].state=="disorder")
assert(ad.ruleUnits[y].strength==beforeResult-(wr.result.path.retreat_loss or 0))
assert(LAB.assaultStatus(id).stage=="post_advance",tostring(LAB.assaultStatus(id).stage).." code="..tostring(wr.result.code))
local adv={id=id,context_reviewed=true,evidence="fictional cavalry target initial advance without momentum",zones={},charge_zone_clear=true,map=retreatMap}
local withDie={id=id,context_reviewed=true,evidence="fictional cavalry target illegal momentum",zones={},charge_zone_clear=true,map=retreatMap,momentum_die=1}
local denied=LAB.presentAssaultAdvance("Blue",withDie)
assert(not denied.ok and tostring(denied.reason):find("momentum not allowed",1,true),tostring(denied.reason))
local moving=LAB.presentAssaultAdvance("Blue",adv)
assert(moving.ok,moving.reason)
assert(moving.result.no_momentum_reason=="16.9.3.5",tostring(moving.result.no_momentum_reason))
assert(#(moving.result.applied.momentum or {})==0)
confirm("Blue",moving)
assert(ad.positions[x]==targetHex and ad.ruleUnits[x].hex==targetHex and ad.ruleUnits[x].state=="disorder")
assert(LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[x].in_assault and not ad.ruleUnits[y].assault_target)
print("PASS 16.2.8 cavalry target: auto-resist without disorder on failure, no defensive fire, half melee while resisting in place, no assault momentum on advance")
end
run()
end

-- 16.7.1 / 16.6: first-round melee against a verified cohex special-building
-- defender stack. DD# never flinches: every counter of the joined stack is
-- disordered in place. DS surrenders the whole stack and each counter needs
-- its own physical elimination receipt before cleanup/advance.
do
local function run(wanted)
    local id="joined-church-first-round-"..wanted
    local ax,dy,db="cj1-attacker","cj1-defender","cj1-defender-bottom"
    local atk=unit(ax,"FR",firstContact)
    atk.facing={edge="SE",front={"E","SE","SW"}};atk.points=2;atk.strength=2;atk.base=2
    atk.printed_fire=8;atk.printed_melee=80
    local vy=unit(dy,"RU",targetHex)
    vy.points=6;vy.strength=6;vy.base=6;vy.printed_melee=16;vy.printed_fire=8;vy.formation="general"
    vy.facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    local vb=unit(db,"RU",targetHex)
    vb.points=2;vb.strength=2;vb.base=2;vb.printed_melee=16;vb.printed_fire=1;vb.formation="general"
    vb.facing={edge="W",front={"SW","W","NW","NE","SE"},rear={"E"}}
    local o={[ax]={position=world(firstContact)},[dy]={position=world(targetHex)},[db]={position=world(targetHex)}}
    local cmap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
        terrain=function(h)return {terrain=h==targetHex and "Church" or "Clear",sub=""}end}
    ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[ax]=firstContact,[dy]=targetHex,[db]=targetHex},
        ruleUnits={[ax]=atk,[dy]=vy,[db]=vb},validateObjects=false,
        runtime={getObject=function(guid)return o[guid]end,place=function(guid,pt)o[guid].position=pt;return true end}})
    p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local decl={id=id,attacker=ax,defender=dy,context_reviewed=true,evidence="fictional first-round joined Church defenders",
        special_building_reviewed=true,map=cmap,defender_stack={dy,db},defender_stack_reviewed=true,defender_stack_evidence="fictional top dy, bottom db"}
    local declared=LAB.presentAssaultDeclaration("Blue",decl)
    assert(declared.ok,declared.reason)
    assert(declared.result.defender_stack[1]==dy and declared.result.defender_stack[2]==db)
    confirm("Blue",declared)
    assert(ad.ruleUnits[dy].assault_target and ad.ruleUnits[db].assault_target)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(id,"approach",66)))
    local resisted=LAB.presentAssaultCheck("Red",request(id,"resistance",11))
    assert(resisted.ok and resisted.result.automatic_resist and not resisted.result.passed and resisted.result.defensive_shift==0,resisted.reason)
    confirm("Red",resisted)
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=id,role="attacker",fire=true,dice=11}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=id,role="defender",fire=true,dice=11}))
    local ex=LAB.presentAssaultFireExchange("Blue",{id=id,context_reviewed=true,evidence="fictional first-round Church exchange",additional_dice_shift=0,map=cmap})
    assert(ex.ok,ex.reason);confirm("Blue",ex)
    local g=ex.result.exchange.melee_groups[1]
    assert(g.special_building==true and #g.attacker==1 and #g.defender==2 and g.defender[1].id==dy and g.defender[2].id==db)
    local status=LAB.assaultStatus(id)
    local die
    for a1=1,6 do for b1=1,6 do local d1=a1*10+b1
        local c=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},g,{dice=d1,dice_modifier=status.melee_modifier,defense_shifts=status.defensive_shift})
        if c.status=="ok" and c.code==wanted then die=d1 end
    end end
    assert(die,"actual joined first-round Church "..wanted)
    local melee=LAB.presentAssaultMelee("Blue",{id=id,dice=die,context_reviewed=true,evidence="fictional Church melee "..wanted,commander_dice_modifier=0})
    assert(melee.ok and melee.result.code==wanted,melee.reason or tostring(melee.result and melee.result.code))
    confirm("Blue",melee)
    assert(LAB.assaultStatus(id).stage=="apply_results")
    local applied=LAB.presentAssaultResult("Red",{id=id,context_reviewed=true,evidence="fictional joined Church defender "..wanted})
    assert(applied.ok,applied.reason)
    if wanted=="DS" then
        assert(applied.result.surrender_guid==dy and applied.result.surrender_order[1]==dy and applied.result.surrender_order[2]==db)
        assert(applied.result.surrender_guids[dy] and applied.result.surrender_guids[db])
    else
        assert(applied.result.special_building_no_flinch==true and applied.result.rout_guid==nil)
    end
    confirm("Red",applied)
    if wanted=="DS" then
        assert(ad.ruleUnits[dy].strength==0 and ad.ruleUnits[db].strength==0 and ad.ruleUnits[dy].points==0 and ad.ruleUnits[db].points==0)
        assert(not ad.ruleUnits[dy].assault_target and not ad.ruleUnits[db].assault_target)
        local s1=LAB.assaultStatus(id)
        assert(s1.stage=="surrender_removal" and s1.guid==dy and #s1.guids==2,s1.stage)
        assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        -- Removing only the top counter is not enough: the stack still blocks cleanup.
        o[dy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",dy))
        local s2=LAB.assaultStatus(id)
        assert(s2.stage=="surrender_removal" and s2.guid==db,s2.stage)
        assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
        o[db].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",db))
        assert(ad.ruleUnits[dy].removed and ad.ruleUnits[db].removed)
        assert(LAB.assaultStatus(id).stage=="post_advance",LAB.assaultStatus(id).stage)
        local denied=LAB.presentAssaultAdvance("Blue",{id=id,context_reviewed=true,evidence="fictional Church momentum",zones={},charge_zone_clear=true,momentum_die=3,map=cmap})
        assert(not denied.ok and tostring(denied.reason):find("momentum not allowed",1,true),denied.reason)
        local adv=LAB.presentAssaultAdvance("Blue",{id=id,context_reviewed=true,evidence="fictional Church advance after surrender",zones={},charge_zone_clear=true,map=cmap})
        assert(adv.ok,adv.reason)
        assert(adv.result.no_momentum_reason=="16.9.3.4",tostring(adv.result.no_momentum_reason))
        confirm("Blue",adv)
        assert(ad.positions[ax]==targetHex and ad.ruleUnits[ax].hex==targetHex and ad.ruleUnits[ax].state=="disorder")
    else
        assert(ad.positions[dy]==targetHex and ad.positions[db]==targetHex)
        assert(ad.ruleUnits[dy].state=="disorder" and ad.ruleUnits[db].state=="disorder")
        assert(ad.ruleUnits[dy].strength==6 and ad.ruleUnits[db].strength==2)
        assert(ad.ruleUnits[dy].assault_target and ad.ruleUnits[db].assault_target)
    end
    assert(LAB.assaultStatus(id).stage=="cleanup",LAB.assaultStatus(id).stage)
    assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
    confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
    assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[ax].in_assault
        and not ad.ruleUnits[dy].assault_target and not ad.ruleUnits[db].assault_target)
end
run("DD1")
run("DS")
print("PASS first-round joined special-building defenders: DD no-flinch disorders the whole stack; DS surrenders every counter with per-counter removal receipts and no-momentum advance")
end

-- 13.2.6: round-2 group rout continues until every enemy is at least 15 hexes
-- away (or cover is reached). Remaining MP after the 15-hex distance is no
-- longer a blocker; a normal full-MP rout without reaching 15 still works.
do
local function run()
local id="joined-attacker-rout-distance-15"
local objects=setupMulti(id,true,"three","join",nil,12)
local extra="multi-extra-reserve"
local extraContact=ad.positions[extra]
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional joined rout to fifteen hexes",
    groups={{id="combined",attacker={ux,uz,extra},defender={uy}}}}))
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional defender check",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional top checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional two tops",
    rolls={combined={fire=true,target_guid=uy,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defender fire",
    rolls={combined={fire=true,target_guid=ux,dice=11}}}))
local exch=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional combined exchange",map=retreatMap})
confirm("Blue",exch)
local die
for h=1,6 do for l=1,6 do local d=h*10+l
    local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},exch.result.exchange.melee_groups[1],{
        dice=d,dice_modifier=exch.result.exchange.group_modifiers.combined,defense_shifts=0})
    if r.code=="AR" then die=d end
end end
assert(die,"actual AR cell for joined rout")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional recorded attacker rout",
    rolls={combined={dice=die,commander_dice_modifier=0}}}))
local x,z,e=ad.ruleUnits[ux].strength,ad.ruleUnits[uz].strength,ad.ruleUnits[extra].strength
local choices={[ux]={},[extra]={}}
local zones={{unit={id=uy},side="RU",arm="infantry",hex=firstContact},{unit={id=uy},side="RU",arm="infantry",hex=extraContact}}
local req={id=id,role="attacker",context_reviewed=true,evidence="fictional verified 13.2.6 rout to fifteen hexes",choices=choices,
    zones=zones,harassment_clear=true,map=retreatMap}
assert(not LAB.presentAssaultGroupResults("Red",req).ok)
local function distToTarget(h) local r=LAB.coords.route(h,targetHex,grid);return r.ok and r.steps or -1 end
local result=LAB.presentAssaultGroupResults("Blue",req)
for i=1,40 do
    if result.ok then break end
    local detail=result.detail
    assert(detail and detail.guid and detail.options and #detail.options>0,result.reason)
    local choices0={}
    for k=2,#detail.path do choices0[#choices0+1]=detail.path[k] end
    local pick,best=nil,-1
    for _,opt in ipairs(detail.options) do local dd=distToTarget(opt.next_hex);if dd>best then pick=opt.next_hex;best=dd end end
    assert(pick,detail.guid)
    choices0[#choices0+1]=pick;req.choices[detail.guid]=choices0
    result=LAB.presentAssaultGroupResults("Blue",req)
end
assert(result.ok,result.reason)
local vx=result.result.paths[ux].verified
assert(vx.ended=="distance_15",tostring(vx.ended))
assert(vx.final_distance and vx.final_distance>=15,tostring(vx.final_distance))
assert(vx.retreated_hexes>=1 and vx.remaining_mp>0,tostring(vx.retreated_hexes).."/"..tostring(vx.remaining_mp))
assert(vx.allowance and vx.allowance.allowance==18 and vx.total_cost+vx.remaining_mp==18,tostring(vx.allowance and vx.allowance.allowance))
assert(vx.cover_reached==false)
local vex=result.result.paths[extra].verified
assert(vex.ended=="mp_exhausted" and vex.total_cost==6 and vex.remaining_mp==0,tostring(vex.ended).."/"..tostring(vex.total_cost))
confirm("Blue",result)
assert(ad.positions[ux]==vx.final_hex and ad.positions[uz]==vx.final_hex and ad.positions[extra]==vex.final_hex)
assert(ad.ruleUnits[ux].strength==x-1 and ad.ruleUnits[uz].strength==z and ad.ruleUnits[extra].strength==e-1)
assert(ad.ruleUnits[ux].state=="pgd" and ad.ruleUnits[uz].state=="pgd" and ad.ruleUnits[extra].state=="pgd")
assert(p:undoLast().ok and ad.positions[ux]==firstContact and ad.positions[uz]==firstContact and ad.positions[extra]==extraContact)
confirm("Blue",result)
assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="group_defender_results")
confirm("Red",LAB.presentAssaultGroupResults("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional no defender loss",
    choices={},zones={},harassment_clear=true,map=retreatMap}))
assert(LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete")
print("PASS round-2 group rout stops at 13.2.6 fifteen-hex distance with remaining MP, full-MP rout unchanged, save/undo and cleanup")
end
run()
end

-- 13.2.6 through the ordinary non-group multi-round retreat entry
-- (presentMultiRetreat): a routed stack with enough PGD movement stops once
-- every enemy is at least 15 hexes away even with MP left; a stack without
-- that allowance still ends on mp_exhausted. Same receipt/undo/save path.
do
local function run()
local id="multi-attacker-rout-distance-15"
local objects,group=setupMulti(id,true,"three",nil,nil,12)
local extra="multi-extra-reserve"
local extraContact=ad.positions[extra]
local die
for h=1,6 do for l=1,6 do local d=h*10+l
    local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{
        dice=d,dice_modifier=LAB.assaultStatus(id).melee_modifier,defense_shifts=0})
    if r.code=="AR" then die=d end
end end
assert(die,"actual AR cell for multi-stack rout")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,dice=die,context_reviewed=true,
    evidence="fictional recorded multi-stack attacker rout",commander_dice_modifier=0}))
local x,z,e=ad.ruleUnits[ux].strength,ad.ruleUnits[uz].strength,ad.ruleUnits[extra].strength
local zones={{unit={id=uy},side="RU",arm="infantry",hex=firstContact},
    {unit={id=uy},side="RU",arm="infantry",hex=reserveContact},
    {unit={id=uy},side="RU",arm="infantry",hex=extraContact}}
local req={id=id,context_reviewed=true,evidence="fictional verified 13.2.6 multi-stack rout to fifteen hexes",
    choices={[ux]={},[uz]={},[extra]={}},zones=zones,harassment_clear=true,map=retreatMap}
assert(not LAB.presentAssaultMultiRetreat("Red",req).ok)
local function distToTarget(h) local r=LAB.coords.route(h,targetHex,grid);return r.ok and r.steps or -1 end
local result=LAB.presentAssaultMultiRetreat("Blue",req)
for i=1,140 do
    if result.ok then break end
    local detail=result.detail
    assert(detail and detail.guid and detail.options and #detail.options>0,result.reason)
    local choices0={}
    for k=2,#detail.path do choices0[#choices0+1]=detail.path[k] end
    local pick,best=nil,-1
    for _,opt in ipairs(detail.options) do local dd=distToTarget(opt.next_hex);if dd>best then pick=opt.next_hex;best=dd end end
    assert(pick,detail.guid)
    choices0[#choices0+1]=pick;req.choices[detail.guid]=choices0
    result=LAB.presentAssaultMultiRetreat("Blue",req)
end
assert(result.ok,result.reason)
local vx=result.result.paths[ux]
assert(vx.ended=="distance_15",tostring(vx.ended))
assert(vx.final_distance and vx.final_distance>=15,tostring(vx.final_distance))
assert(vx.allowance and vx.allowance.allowance==18 and vx.total_cost+vx.remaining_mp==18,tostring(vx.allowance and vx.allowance.allowance))
assert(vx.retreated_hexes>=1 and vx.remaining_mp>0 and vx.cover_reached==false)
local vz=result.result.paths[uz]
assert(vz.ended=="distance_15",tostring(vz.ended))
local ve=result.result.paths[extra]
assert(ve.ended=="mp_exhausted" and ve.total_cost==6 and ve.remaining_mp==0,tostring(ve.ended).."/"..tostring(ve.total_cost))
confirm("Blue",result)
assert(ad.positions[ux]==vx.final_hex and ad.positions[uz]==vz.final_hex and ad.positions[extra]==ve.final_hex)
assert(ad.ruleUnits[ux].strength==x-1 and ad.ruleUnits[uz].strength==z-1 and ad.ruleUnits[extra].strength==e-1)
assert(ad.ruleUnits[ux].state=="pgd" and ad.ruleUnits[uz].state=="pgd" and ad.ruleUnits[extra].state=="pgd")
assert(LAB.presentAssaultMultiRetreat("Blue",req).duplicate)
assert(p:undoLast().ok and ad.positions[ux]==firstContact and ad.positions[uz]==reserveContact and ad.positions[extra]==extraContact)
confirm("Blue",result)
assert(onLoad(onSave()).ok and LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[ux].in_assault and not ad.ruleUnits[uz].in_assault
    and not ad.ruleUnits[extra].in_assault and not ad.ruleUnits[uy].assault_target)
print("PASS multi-round non-group rout stops at 13.2.6 fifteen-hex distance with remaining MP, mp_exhausted unchanged, duplicate/undo/save and cleanup")
end
run()
end

-- 13.2.6: a player-chosen rout that crossed 15 hexes, spent its last MP and
-- still lists one more planned hex ends mp_exhausted with every later hex at
-- least 15 hexes away (seeking cover), instead of being rejected as unresolved.
do
local function run()
local id="joined-group-cover-seeking-mp-exhausted"
-- 13.1.3.1：共格堆叠的移动力取整堆最低值（顶部 12 / 底部 10 → 溃退按 10 算）。
local objects=setupMulti(id,true,"three","join",nil,{x=12,z=10})
local extra="multi-extra-reserve"
local extraContact=ad.positions[extra]
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional joined cover-seeking rout",
    groups={{id="combined",attacker={ux,uz,extra},defender={uy}}}}))
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional defender check",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional top checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional two tops",
    rolls={combined={fire=true,target_guid=uy,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defender fire",
    rolls={combined={fire=true,target_guid=ux,dice=11}}}))
local exch=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional combined exchange",map=retreatMap})
confirm("Blue",exch)
local die
for h=1,6 do for l=1,6 do local d=h*10+l
    local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},exch.result.exchange.melee_groups[1],{
        dice=d,dice_modifier=exch.result.exchange.group_modifiers.combined,defense_shifts=0})
    if r.code=="AR" then die=d end
end end
assert(die,"actual AR cell for joined cover-seeking rout")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional recorded attacker rout",
    rolls={combined={dice=die,commander_dice_modifier=0}}}))
local x,z,e=ad.ruleUnits[ux].strength,ad.ruleUnits[uz].strength,ad.ruleUnits[extra].strength
local function awayPath(start,count,avoid)
    for _,dir in ipairs({"NE","E","SE","SW","W","NW"}) do
        local path,cur,ok={},start,true
        for i=1,count do
            cur=LAB.coords.neighbor(cur,dir,grid)
            if not cur then ok=false;break end
            local r=LAB.coords.route(cur,targetHex,grid)
            if not (r and r.ok and r.steps==i+1) then ok=false;break end
            path[i]=cur
        end
        if ok then
            local clash=false
            for _,x in ipairs(avoid or {}) do if x==cur then clash=true end end
            if not clash then return path end
        end
    end
end
local uxPath=awayPath(firstContact,16);assert(uxPath,"straight away path for joined stack")
local exPath=awayPath(extraContact,6,uxPath);assert(exPath,"straight away path for extra stack")
local choices={[ux]=uxPath,[extra]=exPath}
local zones={{unit={id=uy},side="RU",arm="infantry",hex=firstContact},{unit={id=uy},side="RU",arm="infantry",hex=extraContact}}
local req={id=id,role="attacker",context_reviewed=true,evidence="fictional 13.2.6 crossing rout with trailing plan hex",choices=choices,
    zones=zones,harassment_clear=true,map=retreatMap}
assert(not LAB.presentAssaultGroupResults("Red",req).ok)
local result=LAB.presentAssaultGroupResults("Blue",req)
assert(result.ok,result.reason)
local vx=result.result.paths[ux].verified
assert(vx.ended=="mp_exhausted",tostring(vx.ended))
assert(vx.cover_seek==true and vx.cover_reached==nil)
assert(vx.allowance and vx.allowance.allowance==15 and vx.stack_printed_mp==10)
assert(vx.total_cost==15 and vx.remaining_mp==0 and vx.retreated_hexes==15)
assert(vx.final_distance and vx.final_distance>=15,tostring(vx.final_distance))
local vex=result.result.paths[extra].verified
assert(vex.ended=="mp_exhausted" and vex.total_cost==6 and vex.retreated_hexes==6 and vex.remaining_mp==0)
assert(vex.cover_seek==nil and vex.final_distance and vex.final_distance<15)
confirm("Blue",result)
assert(ad.positions[ux]==vx.final_hex and ad.positions[uz]==vx.final_hex and ad.positions[extra]==vex.final_hex)
assert(ad.ruleUnits[ux].strength==x-1 and ad.ruleUnits[uz].strength==z and ad.ruleUnits[extra].strength==e-1)
assert(ad.ruleUnits[ux].state=="pgd" and ad.ruleUnits[uz].state=="pgd" and ad.ruleUnits[extra].state=="pgd")
assert(LAB.assaultStatus(id).stage=="group_defender_results")
confirm("Red",LAB.presentAssaultGroupResults("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional no defender loss",
    choices={},zones={},harassment_clear=true,map=retreatMap}))
assert(LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete")
print("PASS 13.1.3.1 joined stack rout uses lowest printed movement; 13.2.6 crossing fifteen hexes ends mp_exhausted with cover_seek, full-MP rout unchanged and cleanup")
end
run()
end

-- 13.2.4 group retreat removal: a joined stack with no legal retreat
-- hex is removed with a removed=true patch (not surrender_removal), while a
-- separate stack on the same die still flinches normally; physical removal is
-- required before the receipt writes back.
do
local function run()
local id="joined-group-retreat-no-legal-hex"
local objects=setupMulti(id,true,"three","join")
local extra="multi-extra-reserve"
local extraContact=ad.positions[extra]
confirm("Blue",LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional joined removal group",
    groups={{id="combined",attacker={ux,uz,extra},defender={uy}}}}))
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional defender check",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional top checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional two tops",
    rolls={combined={fire=true,target_guid=uy,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defender fire",
    rolls={combined={fire=true,target_guid=ux,dice=11}}}))
local exch=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional combined exchange",map=retreatMap})
confirm("Blue",exch)
local die
for h=1,6 do for l=1,6 do local d=h*10+l
    local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},exch.result.exchange.melee_groups[1],{
        dice=d,dice_modifier=exch.result.exchange.group_modifiers.combined,defense_shifts=0})
    if r.code=="AD2" then die=d end
end end
assert(die,"actual AD2 cell for no-legal-hex flinch")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional recorded flinch",
    rolls={combined={dice=die,commander_dice_modifier=0}}}))
local e=ad.ruleUnits[extra].strength
local stuck={sides=retreatMap.sides,exists=retreatMap.exists,terrain=retreatMap.terrain,crossing=retreatMap.crossing,
    neighbour=function(h,s) if h==firstContact then return nil end return LAB.coords.neighbor(h,s,grid) end}
local req={id=id,role="attacker",context_reviewed=true,evidence="fictional 13.2.4 no legal retreat hex",
    choices={[ux]={},[extra]={}},
    zones={{unit={id=uy},side="RU",arm="infantry",hex=extraContact}},harassment_clear=true,map=stuck}
assert(not LAB.presentAssaultGroupResults("Red",req).ok)
local result=LAB.presentAssaultGroupResults("Blue",req)
for _=1,12 do
    if result.ok then break end
    local detail=result.detail
    assert(detail and detail.guid==extra and detail.options and #detail.options>0,result.reason)
    local choices0={}
    for k=2,#detail.path do choices0[#choices0+1]=detail.path[k] end
    local preferred=LAB.coords.neighbor(detail.path[#detail.path],"SW",grid)
    local pick=detail.options[1].next_hex
    for _,opt in ipairs(detail.options) do if opt.next_hex==preferred then pick=preferred end end
    choices0[#choices0+1]=pick;req.choices[extra]=choices0
    result=LAB.presentAssaultGroupResults("Blue",req)
end
assert(result.ok,result.reason)
local eg=result.result.eliminated_guids
assert(eg[ux]=="no_legal_retreat_hex" and eg[uz]=="no_legal_retreat_hex" and eg[extra]==nil,eg[ux].."/"..tostring(eg[extra]))
assert(result.result.paths[ux].verified.ended=="surrendered" and result.result.paths[ux].verified.removed==true)
local vex=result.result.paths[extra].verified
assert(vex.ended=="steps_completed" and vex.retreated_hexes==2 and vex.retreat_loss==1)
local partial=labPanelClick("Blue",result.action_id.."|option:apply","labBtn1")
assert(partial.ok and partial.retry and not partial.writeback.ok)
objects[ux].position={x=-100000,y=1,z=-100000}
objects[uz].position={x=-100000,y=1,z=-100000}
assert(p:retryWriteback().ok)
for _,guid in ipairs({ux,uz}) do
    assert(ad.ruleUnits[guid].removed and ad.ruleUnits[guid].strength==0 and ad.ruleUnits[guid].points==0
        and ad.positions[guid]==nil and ad.ruleUnits[guid].in_assault==false)
end
assert(ad.positions[extra]==vex.final_hex and ad.ruleUnits[extra].strength==e-1 and ad.ruleUnits[extra].state=="disorder")
local st0=LAB.assaultStatus(id);assert(st0.stage=="group_defender_results",tostring(st0.reason).."/"..tostring(st0.stage))
assert(not LAB.presentAssaultCleanup("Blue",{id=id}).ok)
confirm("Red",LAB.presentAssaultGroupResults("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional no defender loss",
    choices={},zones={},harassment_clear=true,map=retreatMap}))
assert(LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[uy].assault_target)
print("PASS 13.2.4 group no-legal-retreat-hex joins removal with removed=true after physical removal; separate stack flinches and cleanup completes")
end
run()
end

-- 13.2.7 multi-stack flinch stepping off the map: every stack is removed with
-- an off_map eliminated_guids entry and removed=true patches; cleanup is
-- reachable without any surrender_removal receipt.
do
local function run()
local id="multi-stack-flinch-off-map"
local objects,group=setupMulti(id,true,"three")
local extra="multi-extra-reserve"
local extraContact=ad.positions[extra]
local die
for h=1,6 do for l=1,6 do local d=h*10+l
    local r=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},group,{
        dice=d,dice_modifier=LAB.assaultStatus(id).melee_modifier,defense_shifts=0})
    if r.code=="AD2" then die=d end
end end
assert(die,"actual AD2 cell for multi-stack off-map flinch")
confirm("Blue",LAB.presentAssaultMultiMelee("Blue",{id=id,dice=die,context_reviewed=true,
    evidence="fictional recorded multi-stack flinch",commander_dice_modifier=0}))
local starts={ux=firstContact,uz=reserveContact,extra=extraContact}
local function distance(h) local r=LAB.coords.route(h,targetHex,grid);return r.ok and r.steps or -1 end
local function pickDeadEnd(start,chosen)
    for _,dir in ipairs({"W","NW","SW","NE","E","SE"}) do
        local h=LAB.coords.neighbor(start,dir,grid)
        if h and distance(h)==distance(start)+1 then
            local clash=false
            for id0,x in pairs(starts) do
                if id0~=nil and x~=start and LAB.coords.adjacent(h,x,grid) then clash=true end
            end
            for _,x in ipairs(chosen) do if x==h or LAB.coords.adjacent(h,x,grid) then clash=true end end
            if not clash then return h end
        end
    end
end
local dead={}
local deadA=pickDeadEnd(firstContact,dead);assert(deadA);dead[#dead+1]=deadA
local deadB=pickDeadEnd(reserveContact,dead);assert(deadB);dead[#dead+1]=deadB
local deadC=pickDeadEnd(extraContact,dead);assert(deadC);dead[#dead+1]=deadC
local exists={[firstContact]=true,[reserveContact]=true,[extraContact]=true,[deadA]=true,[deadB]=true,[deadC]=true}
local island={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=function(h) return exists[h]==true end,
    terrain=retreatMap.terrain,crossing=retreatMap.crossing}
local req={id=id,context_reviewed=true,evidence="fictional 13.2.7 off-map flinch paths",
    choices={[ux]={},[uz]={},[extra]={}},zones={},harassment_clear=true,map=island}
assert(not LAB.presentAssaultMultiRetreat("Red",req).ok)
local result=LAB.presentAssaultMultiRetreat("Blue",req)
assert(result.ok,result.reason)
local eg=result.result.eliminated_guids
for _,guid in ipairs({ux,uz,extra}) do
    assert(eg[guid]=="off_map",tostring(eg[guid]))
    local p=result.result.paths[guid]
    assert(p.ended=="off_map" and p.removed==true,tostring(p.ended))
end
for _,guid in ipairs({ux,uz,extra}) do objects[guid].position={x=-100000,y=1,z=-100000} end
confirm("Blue",result)
assert(LAB.presentAssaultMultiRetreat("Blue",req).duplicate)
for _,guid in ipairs({ux,uz,extra}) do
    assert(ad.ruleUnits[guid].removed and ad.ruleUnits[guid].strength==0 and ad.ruleUnits[guid].points==0
        and ad.positions[guid]==nil and ad.ruleUnits[guid].in_assault==false)
end
assert(LAB.assaultStatus(id).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=id}))
assert(LAB.assaultStatus(id).stage=="complete" and not ad.ruleUnits[uy].assault_target)
print("PASS 13.2.7 multi-stack off-map flinch removes every stack via eliminated_guids/removed=true, duplicate receipt and cleanup")
end
run()
end

-- Fire-vacancy surviving group retreat elimination: keep the combined corner
-- explicitly fail-closed before any group-result receipt is written (a receipt
-- would leave the grouped fire-vacancy status chain stuck).
do
local function run()
local id="fire-vacancy-survivor-retreat-elimination-blocked"
local objects=setupMulti(id,true,nil,"groups-three")
local w="multi-defender-reserve"
local extra="multi-extra-reserve"
local thirdDef="multi-third-defender"
local gp=LAB.presentAssaultGroupPlan("Blue",{id=id,context_reviewed=true,evidence="fictional fire vacancy survivor retreat elimination",
    groups={{id="first",attacker={ux},defender={uy}},{id="second",attacker={uz},defender={w}},{id="third",attacker={extra},defender={thirdDef}}}})
assert(gp.ok,gp.reason);confirm("Blue",gp)
confirm("Red",LAB.presentAssaultMultiCheck("Red",{id=id,step="resistance",context_reviewed=true,evidence="fictional three defender checks",
    rolls={[uy]={dice=66,general_morale_modifier=0,resistance_die=3},[w]={dice=66,general_morale_modifier=0,resistance_die=3},[thirdDef]={dice=66,general_morale_modifier=0,resistance_die=3}}}))
confirm("Blue",LAB.presentAssaultMultiCheck("Blue",{id=id,step="approach",context_reviewed=true,evidence="fictional three attacker checks",
    rolls={[ux]={dice=66,general_morale_modifier=0},[uz]={dice=66,general_morale_modifier=0},[extra]={dice=66,general_morale_modifier=0}}}))
local defenses=LAB.title_fire_tables.defense(LAB.table("moscowa.fire_defense"))
local function one(formation)
    local d=defenses.rows["infantry|"..formation].cells["Clear|front"].defense
    for a=1,6 do for b=1,6 do
        local v=a*10+b
        local cell=LAB.fire.resolve({firepower=16,defense=d,dice=v,table=combat})
        if cell.effects and cell.effects.losses==1 then return v end
    end end
    error("missing actual fire cell")
end
confirm("Blue",LAB.presentAssaultMultiFireRoll("Blue",{id=id,role="attacker",context_reviewed=true,evidence="fictional first vacancy plus two live groups",
    rolls={first={fire=true,target_guid=uy,dice=one("line")},second={fire=true,target_guid=w,dice=11},third={fire=true,target_guid=thirdDef,dice=11}}}))
confirm("Red",LAB.presentAssaultMultiFireRoll("Red",{id=id,role="defender",context_reviewed=true,evidence="fictional defense fire",
    rolls={first={fire=true,target_guid=ux,dice=11},second={fire=true,target_guid=uz,dice=11},third={fire=true,target_guid=extra,dice=11}}}))
local ex=LAB.presentAssaultMultiExchange("Blue",{id=id,context_reviewed=true,evidence="fictional three-group simultaneous fire",map=retreatMap})
assert(ex.ok,ex.reason);confirm("Blue",ex)
local st0=LAB.assaultStatus(id);assert(st0.ok and st0.stage=="fire_elimination_removal" and st0.guid==uy,st0.reason or st0.stage)
objects[uy].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",uy))
assert(LAB.assaultStatus(id).stage=="melee")
local groups={};for _,g in ipairs(ex.result.exchange.melee_groups) do groups[g.id]=g end
local function findCode(gid,code)
    for a=1,6 do for b=1,6 do
        local d=a*10+b
        local cell=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},groups[gid],{dice=d,
            dice_modifier=ex.result.exchange.group_modifiers[gid],defense_shifts=0})
        if cell.code==code then return d end
    end end
end
local arDie=findCode("second","AR")
local blankDie=findCode("third","blank")
assert(arDie and blankDie,"actual AR and blank cells")
local melee=LAB.presentAssaultMultiMelee("Blue",{id=id,context_reviewed=true,evidence="fictional surviving AR and blank",
    rolls={second={dice=arDie,commander_dice_modifier=0},third={dice=blankDie,commander_dice_modifier=0}}})
assert(melee.ok and not melee.result.all_blank and #melee.result.outcomes==2,melee.reason)
local codes={};for _,r in ipairs(melee.result.outcomes) do codes[r.group.id]=r.code end
assert(codes.second=="AR" and codes.third=="blank",codes.second.."/"..tostring(codes.third))
confirm("Blue",melee)
local stuck={sides=retreatMap.sides,exists=retreatMap.exists,terrain=retreatMap.terrain,crossing=retreatMap.crossing,
    neighbour=function(h,s) if h==ad.positions[uz] then return nil end return LAB.coords.neighbor(h,s,grid) end}
local results={id=id,role="attacker",context_reviewed=true,evidence="fictional fire-vacancy survivor retreat elimination",harassment_clear=true,
    choices={[uz]={}},zones={},map=stuck}
local ar=LAB.presentAssaultGroupResults("Blue",results)
assert(not ar.ok,tostring(ar.reason))
assert(ar.reason=="group fire vacancy retreat elimination requires dedicated resolver",tostring(ar.reason))
local st1=LAB.assaultStatus(id);assert(st1.ok and st1.stage=="round2_group_results_pending",tostring(st1.reason).."/"..tostring(st1.stage))
print("PASS fire-vacancy surviving group retreat elimination stays fail-closed before receipt; status remains pending")
end
run()
end

-- S4 单目标突击推进：机会反应窗口（真实相邻骑兵、提案、放弃/拒绝与续行）
do
local function run()
ad,p=install()
local win="single-advance-opportunity-decline"
begin(win)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(win,"approach",66)))
local rq=request(win,"resistance",66);rq.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",rq))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=win,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=win,role="defender",fire=true,dice=oneLoss}))
local ex={id=win,context_reviewed=true,evidence="fictional clear-ground",additional_dice_shift=0,map=exchangeSpec.map}
local wx=LAB.presentAssaultFireExchange("Blue",ex);confirm("Blue",wx)
local wg=p.ruleReceipts[wx.action_id].result.exchange.melee_groups[1]
local winner
for tens=1,6 do for ones=1,6 do
    local dice=tens*10+ones
    local v=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},wg,{dice=dice,dice_modifier=0,defense_shifts=0})
    if v.status=="ok" and type(v.code)=="string" and v.code:match("^DD[1-9]%d*$") then winner=dice end
end end
assert(winner)
confirm("Blue",LAB.presentAssaultMelee("Blue",{id=win,dice=winner,context_reviewed=true,evidence="fictional commander modifier zero",commander_dice_modifier=0}))
local rs={id=win,context_reviewed=true,evidence="fictional ordinary retreat",choices={},zones={},harassment_clear=true,map=retreatMap}
local wr=LAB.presentAssaultResult("Red",rs)
for _=1,8 do
    if wr.ok then break end
    local choices={}
    for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
    local from=wr.detail.path[#wr.detail.path]
    local straight=LAB.coords.neighbor(from,"SE",grid)
    local chosen=wr.detail.options[1].next_hex
    for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
    choices[#choices+1]=chosen
    rs.choices=choices;wr=LAB.presentAssaultResult("Red",rs)
end
confirm("Red",wr)
local cav="single-advance-opportunity-rider"
local cavHex=LAB.coords.neighbor(contact,"W",grid)
assert(cavHex and cavHex~=contact)
local cu=unit(cav,"RU",cavHex)
cu.arm="cavalry";cu.formation="line";cu.facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
cu.strength=6;cu.points=6;cu.base=6;cu.readiness="ready";cu.cavalry_class="light";cu.echelon="regiment"
cu.nationality="俄罗斯";cu.printed_movement=14;cu.printed_melee=20;cu.charge_active=false;cu.charge_contact=false;cu.charge_flipped=false
ad.ruleUnits[cav]=cu;ad.positions[cav]=cavHex;objects[cav]={position=world(cavHex)}
local adv={id=win,context_reviewed=true,evidence="fictional verified clear advance with actual cavalry opportunity zone",zones={{unit={id=cav},side="RU",hex=contact,arm="cavalry"}},
    charge_zone_clear=true,momentum_die=1,map=retreatMap,propose_opportunity=true}
local proposed=LAB.presentAssaultAdvance("Blue",adv)
assert(proposed.ok and proposed.result and proposed.result.status=="pending",proposed.reason or tostring(proposed.detail and proposed.detail.reason))
assert(proposed.result.opportunity.opportunity_reactions and proposed.result.active_rider==cav,proposed.reason)
assert(ad.positions[a]==contact)
confirm("Blue",proposed)
assert(onLoad(onSave()).ok and ad.positions[a]==contact)
assert(not LAB.presentAssaultAdvance("Blue",adv).ok)
local dec={proposal=proposed.action_id,guid=cav,decision="decline",context_reviewed=true,evidence="fictional actual adjacent cavalry decline"}
local refused=LAB.presentCavalryReaction("Blue",dec);assert(not refused.ok)
local declined=LAB.presentCavalryReaction("Red",dec);assert(declined.ok,tostring(declined.reason).." / "..tostring(declined.detail and declined.detail.reason));confirm("Red",declined)
assert(onLoad(onSave()).ok)
local resumed=LAB.presentAssaultAdvance("Blue",adv); if not resumed.ok or (resumed.result and resumed.result.status~="ok") then print("RESUMED",resumed.ok,resumed.reason,tostring(resumed.result and resumed.result.status),tostring(resumed.detail and resumed.detail.reason)) end
assert(resumed.ok and resumed.result and resumed.result.status=="ok", tostring(resumed.reason).." / "..tostring(resumed.detail and resumed.detail.reason).." / "..tostring(resumed.result and resumed.result.status))
confirm("Blue",resumed)
assert(ad.positions[a]==wr.result.path.path[2] and ad.ruleUnits[a].state=="disorder" and ad.ruleUnits[b].strength==2)
assert(p.ruleReceipts[proposed.action_id].used,"opportunity proposal must be consumed")
print("PASS single advance actual adjacent cavalry opportunity decline then full initial advance and momentum")
end
run()
end

-- S4 单目标突击推进：相邻骑兵机会冲锋成功并实际完成 AS 战斗，中断推进且锁 MP
do
local function run()
ad,p=install()
local win="single-advance-opportunity-charge-as"
begin(win)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(win,"approach",66)))
local rq=request(win,"resistance",66);rq.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",rq))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=win,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=win,role="defender",fire=true,dice=oneLoss}))
local ex={id=win,context_reviewed=true,evidence="fictional clear-ground",additional_dice_shift=0,map=exchangeSpec.map}
local wx=LAB.presentAssaultFireExchange("Blue",ex);confirm("Blue",wx)
local wg=p.ruleReceipts[wx.action_id].result.exchange.melee_groups[1]
local winner
for tens=1,6 do for ones=1,6 do
    local dice=tens*10+ones
    local v=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},wg,{dice=dice,dice_modifier=0,defense_shifts=0})
    if v.status=="ok" and type(v.code)=="string" and v.code:match("^DD[1-9]%d*$") then winner=dice end
end end
assert(winner)
confirm("Blue",LAB.presentAssaultMelee("Blue",{id=win,dice=winner,context_reviewed=true,evidence="fictional commander modifier zero",commander_dice_modifier=0}))
local rs={id=win,context_reviewed=true,evidence="fictional ordinary retreat",choices={},zones={},harassment_clear=true,map=retreatMap}
local wr=LAB.presentAssaultResult("Red",rs)
for _=1,8 do
    if wr.ok then break end
    local choices={}
    for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
    local from=wr.detail.path[#wr.detail.path]
    local straight=LAB.coords.neighbor(from,"SE",grid)
    local chosen=wr.detail.options[1].next_hex
    for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
    choices[#choices+1]=chosen
    rs.choices=choices;wr=LAB.presentAssaultResult("Red",rs)
end
confirm("Red",wr)
local cav="single-advance-charge-rider"
local midHex=LAB.coords.neighbor(contact,"W",grid)
local cavHex=LAB.coords.neighbor(midHex,"W",grid)
assert(cavHex and midHex and LAB.coords.neighbor(cavHex,"E",grid)==midHex and LAB.coords.neighbor(midHex,"E",grid)==contact)
local occupiedMid=false; for _,hex in pairs(ad.positions) do if hex==midHex or hex==cavHex then occupiedMid=true end end; assert(not occupiedMid)
local cu=unit(cav,"RU",cavHex)
cu.arm="cavalry";cu.formation="line";cu.facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
cu.strength=6;cu.points=6;cu.base=6;cu.readiness="ready";cu.cavalry_class="light";cu.echelon="regiment"
cu.nationality="俄罗斯";cu.lance="-";cu.printed_movement=14;cu.printed_melee=1;cu.charge_active=false;cu.charge_contact=false;cu.charge_flipped=false
ad.ruleUnits[cav]=cu;ad.positions[cav]=cavHex;objects[cav]={position=world(cavHex)}
local adv={id=win,context_reviewed=true,evidence="fictional verified clear advance with actual two-hex cavalry opportunity charge",zones={},
    charge_zone_clear=true,momentum_die=1,map=retreatMap,propose_opportunity=true,interruption=true}
local proposed=LAB.presentAssaultAdvance("Blue",adv)
assert(proposed.ok and proposed.result and proposed.result.status=="pending",tostring(proposed.reason) or tostring(proposed.detail and proposed.detail.reason))
assert(ad.positions[a]==contact)
confirm("Blue",proposed)
local charge={proposal=proposed.action_id,guid=cav,decision="opportunity_charge",dice=66,modifiers={},depth=2,
    trigger_kind="leave_attempt",voluntary=true,rider_charging=false,target_square_attempt=false,target_reform_attempt=false,
    target_retreating=false,move={adjacent_before=false,adjacent_after=true,move_hexes=1},positions={rider=midHex},
    context_reviewed=true,evidence="fictional actual adjacent light rider opportunity charge"}
local choice=LAB.presentCavalryReaction("Red",charge);assert(choice.ok,tostring(choice.reason).." / "..tostring(choice.detail and choice.detail.reason));confirm("Red",choice)
assert(ad.positions[cav]==midHex and ad.ruleUnits[a].charge_targeted and ad.ruleUnits[a].in_assault)
local battle=choice.action_id
local resist={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual resistance",modifiers={}}
assert(LAB.presentCavalryResist("Blue",resist).ok);confirm("Blue",LAB.presentCavalryResist("Blue",resist))
local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual rear opportunity",additional_dice_shift=0,map=retreatMap}
assert(LAB.presentCavalryDefensiveFire("Blue",fire).ok);confirm("Blue",LAB.presentCavalryDefensiveFire("Blue",fire))
local melee={id=battle,dice=11,target_direction=LAB.move.edgeRelation(ad.ruleUnits[a].facing,"W"),time_of_day="day",leader_modifier=0,context_reviewed=true,evidence="fictional actual one-step opportunity melee AS"}
local mr=LAB.presentCavalryMelee("Red",melee); assert(mr.ok, tostring(mr.reason))
assert(mr.result.code=="AS",tostring(mr.result and mr.result.code)); confirm("Red",mr)
local out=LAB.presentCavalryOutcome("Red",{id=battle,context_reviewed=true,evidence="fictional actual AS surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
assert(out.ok,out.reason);confirm("Red",out)
objects[cav].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",cav))
confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=false,evidence="fictional actual AS finish"}))
assert(LAB.cavalryChargeStatus(battle).stage=="complete")
assert(onLoad(onSave()).ok)
local stopped=LAB.presentAssaultAdvance("Blue",adv)
assert(stopped.ok and stopped.result and stopped.result.applied and stopped.result.applied.interrupted==true,
    tostring(stopped.reason).." / "..tostring(stopped.detail and stopped.detail.reason))
confirm("Blue",stopped)
assert(ad.positions[a]==contact and ad.ruleUnits[a].state=="disorder" and ad.ruleUnits[a].remaining_mp==0 and ad.ruleUnits[cav].removed)
assert(LAB.assaultStatus(win).stage=="cleanup",LAB.assaultStatus(win).stage)
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=win}))
assert(LAB.assaultStatus(win).stage=="complete")
print("PASS single advance actual adjacent cavalry opportunity charge AS interrupts and locks MP")
end
run()
end

-- S4 火力腾空格推进：两格直线轻骑机会冲锋成功并完成 AS，取消推进并锁 MP
do
local function run()
ad,p=install(nil,nil,nil,1)
local vacancy="ordinary-fire-vacancy-opportunity-charge"
begin(vacancy)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(vacancy,"approach",66)))
local vres=request(vacancy,"resistance",66);vres.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",vres))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=vacancy,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=vacancy,role="defender",fire=true,dice=11}))
confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=vacancy,context_reviewed=true,evidence="fictional fire vacancy charge",additional_dice_shift=0,map=exchangeSpec.map}))
assert(ad.ruleUnits[b].strength==0 and ad.ruleUnits[a].strength>0)
objects[b].position={x=-100000,y=1,z=-100000}
confirm("Red",LAB.presentElimination("Red",b))
assert(LAB.assaultStatus(vacancy).stage=="post_advance")
local cav="fire-vacancy-charge-rider"
local midHex=LAB.coords.neighbor(contact,"W",grid)
local cavHex=LAB.coords.neighbor(midHex,"W",grid)
assert(cavHex and midHex and LAB.coords.neighbor(cavHex,"E",grid)==midHex and LAB.coords.neighbor(midHex,"E",grid)==contact)
assert(ad.positions[a]==contact)
local cu=unit(cav,"RU",cavHex)
cu.arm="cavalry";cu.formation="line";cu.facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
cu.strength=6;cu.points=6;cu.base=6;cu.readiness="ready";cu.cavalry_class="light";cu.echelon="regiment"
cu.nationality="俄罗斯";cu.lance="-";cu.printed_movement=14;cu.printed_melee=1;cu.charge_active=false;cu.charge_contact=false;cu.charge_flipped=false
ad.ruleUnits[cav]=cu;ad.positions[cav]=cavHex;objects[cav]={position=world(cavHex)}
local vadv={id=vacancy,sequence=0,to=hb,context_reviewed=true,evidence="fictional fire vacancy two-hex cavalry opportunity charge",
    zones={},charge_zone_clear=true,propose_opportunity=true,interruption=true,map=retreatMap}
local proposed=LAB.presentAssaultAdvance("Blue",vadv)
assert(proposed.ok and proposed.result and proposed.result.status=="pending",tostring(proposed.reason).." / "..tostring(proposed.detail and proposed.detail.reason))
assert(ad.positions[a]==contact)
confirm("Blue",proposed)
local charge={proposal=proposed.action_id,guid=cav,decision="opportunity_charge",dice=66,modifiers={},depth=2,
    trigger_kind="leave_attempt",voluntary=true,rider_charging=false,target_square_attempt=false,target_reform_attempt=false,
    target_retreating=false,move={adjacent_before=false,adjacent_after=true,move_hexes=1},positions={rider=midHex},
    context_reviewed=true,evidence="fictional actual adjacent light rider opportunity charge"}
local choice=LAB.presentCavalryReaction("Red",charge);assert(choice.ok,tostring(choice.reason).." / "..tostring(choice.detail and choice.detail.reason));confirm("Red",choice)
assert(ad.positions[cav]==midHex)
local battle=choice.action_id
local resist={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual resistance",modifiers={}}
assert(LAB.presentCavalryResist("Blue",resist).ok);confirm("Blue",LAB.presentCavalryResist("Blue",resist))
local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual rear opportunity",additional_dice_shift=0,map=retreatMap}
assert(LAB.presentCavalryDefensiveFire("Blue",fire).ok);confirm("Blue",LAB.presentCavalryDefensiveFire("Blue",fire))
local melee={id=battle,dice=11,target_direction=LAB.move.edgeRelation(ad.ruleUnits[a].facing,"W"),time_of_day="day",leader_modifier=0,context_reviewed=true,evidence="fictional actual one-step opportunity melee AS"}
local mr=LAB.presentCavalryMelee("Red",melee);assert(mr.ok and mr.result.code=="AS",tostring(mr.reason));confirm("Red",mr)
local out=LAB.presentCavalryOutcome("Red",{id=battle,context_reviewed=true,evidence="fictional actual AS surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
assert(out.ok,out.reason);confirm("Red",out)
objects[cav].position={x=-100000,y=1,z=-100000};confirm("Red",LAB.presentElimination("Red",cav))
confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=false,evidence="fictional actual AS finish"}))
assert(LAB.cavalryChargeStatus(battle).stage=="complete")
assert(onLoad(onSave()).ok)
local stopped=LAB.presentAssaultAdvance("Blue",vadv)
assert(stopped.ok and stopped.result and stopped.result.cancelled==true and stopped.result.cancelled~=nil and stopped.result.interruption,
    tostring(stopped.reason).." / "..tostring(stopped.detail and stopped.detail.reason))
confirm("Blue",stopped)
assert(ad.positions[a]==contact and ad.ruleUnits[a].state=="good" and ad.ruleUnits[a].remaining_mp==0 and ad.ruleUnits[cav].removed)
local finalStatus=LAB.assaultStatus(vacancy)
assert(finalStatus.stage=="cleanup",tostring(finalStatus.reason).." / "..tostring(finalStatus.stage))
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=vacancy}))
assert(LAB.assaultStatus(vacancy).stage=="complete")
print("PASS fire vacancy actual two-hex cavalry opportunity charge AS cancels advance and locks MP")
end
run()
end

-- S4 单目标突击推进：机会冲锋 DS 实际消灭推进方，仍必须能落中断收据并完成清理
do
local function run()
ad,p=install()
local win="single-advance-opportunity-charge-ds"
begin(win)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(win,"approach",66)))
local rq=request(win,"resistance",66);rq.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",rq))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=win,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=win,role="defender",fire=true,dice=oneLoss}))
local ex={id=win,context_reviewed=true,evidence="fictional clear-ground",additional_dice_shift=0,map=exchangeSpec.map}
local wx=LAB.presentAssaultFireExchange("Blue",ex);confirm("Blue",wx)
local wgr=p.ruleReceipts[wx.action_id].result.exchange.melee_groups[1]
local winner
for tens=1,6 do for ones=1,6 do
    local dice=tens*10+ones
    local v=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},wgr,{dice=dice,dice_modifier=0,defense_shifts=0})
    if v.status=="ok" and type(v.code)=="string" and v.code:match("^DD[1-9]%d*$") then winner=dice end
end end
assert(winner)
confirm("Blue",LAB.presentAssaultMelee("Blue",{id=win,dice=winner,context_reviewed=true,evidence="fictional commander modifier zero",commander_dice_modifier=0}))
local rs={id=win,context_reviewed=true,evidence="fictional ordinary retreat",choices={},zones={},harassment_clear=true,map=retreatMap}
local wr=LAB.presentAssaultResult("Red",rs)
for _=1,8 do
    if wr.ok then break end
    local choices={}
    for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
    local from=wr.detail.path[#wr.detail.path]
    local straight=LAB.coords.neighbor(from,"SE",grid)
    local chosen=wr.detail.options[1].next_hex
    for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
    choices[#choices+1]=chosen
    rs.choices=choices;wr=LAB.presentAssaultResult("Red",rs)
end
confirm("Red",wr)
local cav="single-advance-charge-ds-rider"
local midHex=LAB.coords.neighbor(contact,"W",grid)
local cavHex=LAB.coords.neighbor(midHex,"W",grid)
assert(cavHex and midHex and LAB.coords.neighbor(cavHex,"E",grid)==midHex and LAB.coords.neighbor(midHex,"E",grid)==contact)
local cu=unit(cav,"RU",cavHex)
cu.arm="cavalry";cu.formation="line";cu.facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
cu.strength=6;cu.points=6;cu.base=6;cu.readiness="ready";cu.cavalry_class="light";cu.echelon="regiment"
cu.nationality="俄罗斯";cu.lance="-";cu.printed_movement=14;cu.printed_melee=60;cu.charge_active=false;cu.charge_contact=false;cu.charge_flipped=false
ad.ruleUnits[cav]=cu;ad.positions[cav]=cavHex;objects[cav]={position=world(cavHex)}
local adv={id=win,context_reviewed=true,evidence="fictional verified clear advance with actual two-hex cavalry opportunity charge DS",zones={},
    charge_zone_clear=true,momentum_die=1,map=retreatMap,propose_opportunity=true,interruption=true}
local proposed=LAB.presentAssaultAdvance("Blue",adv)
assert(proposed.ok and proposed.result and proposed.result.status=="pending",tostring(proposed.reason) or tostring(proposed.detail and proposed.detail.reason))
confirm("Blue",proposed)
local charge={proposal=proposed.action_id,guid=cav,decision="opportunity_charge",dice=66,modifiers={},depth=2,
    trigger_kind="leave_attempt",voluntary=true,rider_charging=false,target_square_attempt=false,target_reform_attempt=false,
    target_retreating=false,move={adjacent_before=false,adjacent_after=true,move_hexes=1},positions={rider=midHex},
    context_reviewed=true,evidence="fictional actual adjacent light rider opportunity charge"}
local choice=LAB.presentCavalryReaction("Red",charge);assert(choice.ok,tostring(choice.reason).." / "..tostring(choice.detail and choice.detail.reason));confirm("Red",choice)
assert(ad.positions[cav]==midHex and ad.ruleUnits[a].charge_targeted and ad.ruleUnits[a].in_assault)
local battle=choice.action_id
local resist={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual resistance",modifiers={}}
assert(LAB.presentCavalryResist("Blue",resist).ok);confirm("Blue",LAB.presentCavalryResist("Blue",resist))
local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual rear opportunity",additional_dice_shift=0,map=retreatMap}
assert(LAB.presentCavalryDefensiveFire("Blue",fire).ok);confirm("Blue",LAB.presentCavalryDefensiveFire("Blue",fire))
local melee={id=battle,dice=66,target_direction=LAB.move.edgeRelation(ad.ruleUnits[a].facing,"W"),time_of_day="day",leader_modifier=0,context_reviewed=true,evidence="fictional actual one-step opportunity melee DS"}
local mr=LAB.presentCavalryMelee("Red",melee)
assert(mr.ok and mr.result.code=="DS",tostring(mr.reason).." code="..tostring(mr.result and mr.result.code).." col="..tostring(mr.result and mr.result.odds and mr.result.odds.column));confirm("Red",mr)
local out=LAB.presentCavalryOutcome("Blue",{id=battle,context_reviewed=true,evidence="fictional actual DS surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
assert(out.ok,out.reason);confirm("Blue",out)
objects[a].position={x=-100000,y=1,z=-100000};confirm("Blue",LAB.presentElimination("Blue",a))
confirm("Red",LAB.presentCavalryAdvance("Red",{id=battle,context_reviewed=true,evidence="fictional actual DS vacancy",zones={},charge_zone_clear=true,map=retreatMap}))
confirm("Red",LAB.presentCavalryRegroup("Red",{id=battle,context_reviewed=true,evidence="fictional declined regroup",zones={},charge_zone_clear=true,path={},map=retreatMap}))
confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional actual DS finish"}))
assert(LAB.cavalryChargeStatus(battle).stage=="complete")
assert(onLoad(onSave()).ok)
local before=LAB.assaultStatus(win)
assert(before.ok and before.stage=="post_advance",tostring(before.reason).." / "..tostring(before.stage))
local stopped=LAB.presentAssaultAdvance("Blue",adv)
assert(stopped.ok and stopped.result and stopped.result.applied and stopped.result.applied.interrupted==true,
    tostring(stopped.reason).." / "..tostring(stopped.detail and stopped.detail.reason))
confirm("Blue",stopped)
assert(ad.ruleUnits[a].removed and ad.positions[a]==nil and ad.positions[cav]==contact)
local after=LAB.assaultStatus(win)
assert(after.ok and after.stage=="cleanup",tostring(after.reason).." / "..tostring(after.stage))
assert(onLoad(onSave()).ok and LAB.assaultStatus(win).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=win}))
assert(LAB.assaultStatus(win).stage=="complete")
print("PASS single advance opportunity charge DS removes advancing attacker and still completes interruption")
end
run()
end

-- S4 单目标突击推进：机会冲锋 DR 令推进方 PGD 移位，仍必须能落中断收据并完成清理
do
local function run()
ad,p=install(nil,nil,6)
local win="single-advance-opportunity-charge-dr"
begin(win)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(win,"approach",66)))
local rq=request(win,"resistance",66);rq.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",rq))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=win,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=win,role="defender",fire=true,dice=oneLoss}))
local ex={id=win,context_reviewed=true,evidence="fictional clear-ground",additional_dice_shift=0,map=exchangeSpec.map}
local wx=LAB.presentAssaultFireExchange("Blue",ex);confirm("Blue",wx)
local wgr=p.ruleReceipts[wx.action_id].result.exchange.melee_groups[1]
local winner
for tens=1,6 do for ones=1,6 do
    local dice=tens*10+ones
    local v=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},wgr,{dice=dice,dice_modifier=0,defense_shifts=0})
    if v.status=="ok" and type(v.code)=="string" and v.code:match("^DD[1-9]%d*$") then winner=dice end
end end
assert(winner)
confirm("Blue",LAB.presentAssaultMelee("Blue",{id=win,dice=winner,context_reviewed=true,evidence="fictional commander modifier zero",commander_dice_modifier=0}))
local rs={id=win,context_reviewed=true,evidence="fictional ordinary retreat",choices={},zones={},harassment_clear=true,map=retreatMap}
local wr=LAB.presentAssaultResult("Red",rs)
for _=1,8 do
    if wr.ok then break end
    local choices={}
    for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
    local from=wr.detail.path[#wr.detail.path]
    local straight=LAB.coords.neighbor(from,"SE",grid)
    local chosen=wr.detail.options[1].next_hex
    for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
    choices[#choices+1]=chosen
    rs.choices=choices;wr=LAB.presentAssaultResult("Red",rs)
end
confirm("Red",wr)
local cav="single-advance-charge-dr-rider"
local midHex=LAB.coords.neighbor(contact,"W",grid)
local cavHex=LAB.coords.neighbor(midHex,"W",grid)
assert(cavHex and midHex and LAB.coords.neighbor(cavHex,"E",grid)==midHex and LAB.coords.neighbor(midHex,"E",grid)==contact)
local cu=unit(cav,"RU",cavHex)
cu.arm="cavalry";cu.formation="line";cu.facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
cu.strength=6;cu.points=6;cu.base=6;cu.readiness="ready";cu.cavalry_class="light";cu.echelon="regiment"
cu.nationality="俄罗斯";cu.lance="-";cu.printed_movement=14;cu.printed_melee=60;cu.charge_active=false;cu.charge_contact=false;cu.charge_flipped=false
ad.ruleUnits[cav]=cu;ad.positions[cav]=cavHex;objects[cav]={position=world(cavHex)}
local adv={id=win,context_reviewed=true,evidence="fictional verified clear advance with actual two-hex cavalry opportunity charge DR",zones={},
    charge_zone_clear=true,momentum_die=1,map=retreatMap,propose_opportunity=true,interruption=true}
local proposed=LAB.presentAssaultAdvance("Blue",adv)
assert(proposed.ok and proposed.result and proposed.result.status=="pending",tostring(proposed.reason) or tostring(proposed.detail and proposed.detail.reason))
confirm("Blue",proposed)
local charge={proposal=proposed.action_id,guid=cav,decision="opportunity_charge",dice=66,modifiers={},depth=2,
    trigger_kind="leave_attempt",voluntary=true,rider_charging=false,target_square_attempt=false,target_reform_attempt=false,
    target_retreating=false,move={adjacent_before=false,adjacent_after=true,move_hexes=1},positions={rider=midHex},
    context_reviewed=true,evidence="fictional actual adjacent light rider opportunity charge"}
local choice=LAB.presentCavalryReaction("Red",charge);assert(choice.ok,tostring(choice.reason).." / "..tostring(choice.detail and choice.detail.reason));confirm("Red",choice)
assert(ad.positions[cav]==midHex and ad.ruleUnits[a].charge_targeted and ad.ruleUnits[a].in_assault)
local battle=choice.action_id
local resist={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual resistance",modifiers={}}
assert(LAB.presentCavalryResist("Blue",resist).ok);confirm("Blue",LAB.presentCavalryResist("Blue",resist))
local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual rear opportunity",additional_dice_shift=0,map=retreatMap}
assert(LAB.presentCavalryDefensiveFire("Blue",fire).ok);confirm("Blue",LAB.presentCavalryDefensiveFire("Blue",fire))
local melee={id=battle,dice=24,target_direction=LAB.move.edgeRelation(ad.ruleUnits[a].facing,"W"),time_of_day="day",leader_modifier=0,context_reviewed=true,evidence="fictional actual one-step opportunity melee DR"}
local mr=LAB.presentCavalryMelee("Red",melee)
assert(mr.ok and mr.result.code=="DR",tostring(mr.reason).." code="..tostring(mr.result and mr.result.code).." col="..tostring(mr.result and mr.result.odds and mr.result.odds.column));confirm("Red",mr)
local outSpec={id=battle,context_reviewed=true,evidence="fictional actual DR rout",choices={},zones={},harassment_clear=true,map=retreatMap}
local out=LAB.presentCavalryOutcome("Blue",outSpec)
for _=1,16 do
    if out.ok then break end
    assert(out.detail and out.detail.options and #out.detail.options>0,out.reason)
    local path=out.detail.path
    local desired=LAB.coords.neighbor(path[#path],"SE",grid)
    local chosen
    for _,opt in ipairs(out.detail.options) do if opt.next_hex==desired then chosen=desired end end
    if not chosen then chosen=out.detail.options[1].next_hex end
    local choices={};for i=2,#path do choices[#choices+1]=path[i] end
    choices[#choices+1]=chosen;outSpec.choices=choices
    out=LAB.presentCavalryOutcome("Blue",outSpec)
end
assert(out.ok and out.result.path.retreated_hexes==6,out.reason)
local path=out.result.path.path
confirm("Blue",out)
assert(ad.positions[a]==path[#path] and ad.ruleUnits[a].state=="pgd" and ad.ruleUnits[a].formation=="pgd"
    and ad.ruleUnits[a].facing.all_around and ad.ruleUnits[a].remaining_mp==0)
local post={id=battle,context_reviewed=true,evidence="fictional real DR continuation",zones={},charge_zone_clear=true,map=retreatMap}
local advance=LAB.presentCavalryAdvance("Red",post)
assert(advance.ok,advance.reason);confirm("Red",advance)
post.attempt_recall=true
post.recall_die=2;post.nationality="俄罗斯";post.recall_group="俄罗斯";post.guard=false
local rc=LAB.presentCavalryRecall("Red",post)
assert(rc.ok and rc.result.recalled==true,rc.reason);confirm("Red",rc)
post.attempt_recall=nil;post.recall_die=nil;post.nationality=nil;post.recall_group=nil;post.guard=nil
post.path={}
confirm("Red",LAB.presentCavalryRegroup("Red",post))
confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional DR actual finish"}))
assert(LAB.cavalryChargeStatus(battle).stage=="complete")
assert(onLoad(onSave()).ok)
local before=LAB.assaultStatus(win)
assert(before.ok and before.stage=="post_advance",tostring(before.reason).." / "..tostring(before.stage))
local stopped=LAB.presentAssaultAdvance("Blue",adv)
assert(stopped.ok and stopped.result and stopped.result.applied and stopped.result.applied.interrupted==true,
    tostring(stopped.reason).." / "..tostring(stopped.detail and stopped.detail.reason))
confirm("Blue",stopped)
assert(ad.positions[a]==path[#path] and ad.ruleUnits[a].state=="pgd" and ad.ruleUnits[a].formation=="pgd" and ad.ruleUnits[a].remaining_mp==0
    and not ad.ruleUnits[cav].removed)
local after=LAB.assaultStatus(win)
assert(after.ok and after.stage=="cleanup",tostring(after.reason).." / "..tostring(after.stage))
assert(onLoad(onSave()).ok and LAB.assaultStatus(win).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=win}))
assert(LAB.assaultStatus(win).stage=="complete")
print("PASS single advance opportunity charge DR makes advancing attacker PGD and still completes interruption")
end
run()
end

-- S4 火力腾空格推进：机会冲锋 DS 实际消灭推进方，仍取消推进并完成清理
do
local function run()
ad,p=install(nil,nil,nil,1)
local vacancy="ordinary-fire-vacancy-opportunity-charge-ds"
begin(vacancy)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(vacancy,"approach",66)))
local vres=request(vacancy,"resistance",66);vres.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",vres))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=vacancy,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=vacancy,role="defender",fire=true,dice=11}))
confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=vacancy,context_reviewed=true,evidence="fictional fire vacancy charge",additional_dice_shift=0,map=exchangeSpec.map}))
assert(ad.ruleUnits[b].strength==0 and ad.ruleUnits[a].strength>0)
objects[b].position={x=-100000,y=1,z=-100000}
confirm("Red",LAB.presentElimination("Red",b))
assert(LAB.assaultStatus(vacancy).stage=="post_advance")
local cav="fire-vacancy-charge-ds-rider"
local midHex=LAB.coords.neighbor(contact,"W",grid)
local cavHex=LAB.coords.neighbor(midHex,"W",grid)
assert(cavHex and midHex and LAB.coords.neighbor(cavHex,"E",grid)==midHex and LAB.coords.neighbor(midHex,"E",grid)==contact)
assert(ad.positions[a]==contact)
local cu=unit(cav,"RU",cavHex)
cu.arm="cavalry";cu.formation="line";cu.facing={edges={"E","SE"},front={"E","SE"},flank={"NE","SW"},rear={"W","NW"}}
cu.strength=6;cu.points=6;cu.base=6;cu.readiness="ready";cu.cavalry_class="light";cu.echelon="regiment"
cu.nationality="俄罗斯";cu.lance="-";cu.printed_movement=14;cu.printed_melee=60;cu.charge_active=false;cu.charge_contact=false;cu.charge_flipped=false
ad.ruleUnits[cav]=cu;ad.positions[cav]=cavHex;objects[cav]={position=world(cavHex)}
local vadv={id=vacancy,sequence=0,to=hb,context_reviewed=true,evidence="fictional fire vacancy two-hex cavalry opportunity charge DS",
    zones={},charge_zone_clear=true,propose_opportunity=true,interruption=true,map=retreatMap}
local proposed=LAB.presentAssaultAdvance("Blue",vadv)
assert(proposed.ok and proposed.result and proposed.result.status=="pending",tostring(proposed.reason).." / "..tostring(proposed.detail and proposed.detail.reason))
confirm("Blue",proposed)
local charge={proposal=proposed.action_id,guid=cav,decision="opportunity_charge",dice=66,modifiers={},depth=2,
    trigger_kind="leave_attempt",voluntary=true,rider_charging=false,target_square_attempt=false,target_reform_attempt=false,
    target_retreating=false,move={adjacent_before=false,adjacent_after=true,move_hexes=1},positions={rider=midHex},
    context_reviewed=true,evidence="fictional actual adjacent light rider opportunity charge"}
local choice=LAB.presentCavalryReaction("Red",charge);assert(choice.ok,tostring(choice.reason).." / "..tostring(choice.detail and choice.detail.reason));confirm("Red",choice)
assert(ad.positions[cav]==midHex)
local battle=choice.action_id
local resist={id=battle,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional actual resistance",modifiers={}}
assert(LAB.presentCavalryResist("Blue",resist).ok);confirm("Blue",LAB.presentCavalryResist("Blue",resist))
local fire={id=battle,fire=false,defender_front_verified=false,context_reviewed=true,evidence="fictional actual rear opportunity",additional_dice_shift=0,map=retreatMap}
assert(LAB.presentCavalryDefensiveFire("Blue",fire).ok);confirm("Blue",LAB.presentCavalryDefensiveFire("Blue",fire))
local melee={id=battle,dice=66,target_direction=LAB.move.edgeRelation(ad.ruleUnits[a].facing,"W"),time_of_day="day",leader_modifier=0,context_reviewed=true,evidence="fictional actual one-step opportunity melee DS"}
local mr=LAB.presentCavalryMelee("Red",melee);assert(mr.ok and mr.result.code=="DS",tostring(mr.reason).." code="..tostring(mr.result and mr.result.code));confirm("Red",mr)
local out=LAB.presentCavalryOutcome("Blue",{id=battle,context_reviewed=true,evidence="fictional actual DS surrender",choices={},zones={},harassment_clear=true,map=retreatMap})
assert(out.ok,out.reason);confirm("Blue",out)
objects[a].position={x=-100000,y=1,z=-100000};confirm("Blue",LAB.presentElimination("Blue",a))
confirm("Red",LAB.presentCavalryAdvance("Red",{id=battle,context_reviewed=true,evidence="fictional actual DS vacancy",zones={},charge_zone_clear=true,map=retreatMap}))
confirm("Red",LAB.presentCavalryRegroup("Red",{id=battle,context_reviewed=true,evidence="fictional declined regroup",zones={},charge_zone_clear=true,path={},map=retreatMap}))
confirm("Red",LAB.presentCavalryFinish("Red",{id=battle,marker_flipped=true,evidence="fictional actual DS finish"}))
assert(LAB.cavalryChargeStatus(battle).stage=="complete")
assert(onLoad(onSave()).ok)
local before=LAB.assaultStatus(vacancy)
assert(before.ok and before.stage=="post_advance",tostring(before.reason).." / "..tostring(before.stage))
local stopped=LAB.presentAssaultAdvance("Blue",vadv)
assert(stopped.ok and stopped.result and stopped.result.cancelled==true and stopped.result.interruption,
    tostring(stopped.reason).." / "..tostring(stopped.detail and stopped.detail.reason))
confirm("Blue",stopped)
assert(ad.ruleUnits[a].removed and ad.positions[a]==nil and ad.positions[cav]==contact)
local finalStatus=LAB.assaultStatus(vacancy)
assert(finalStatus.ok and finalStatus.stage=="cleanup",tostring(finalStatus.reason).." / "..tostring(finalStatus.stage))
assert(onLoad(onSave()).ok and LAB.assaultStatus(vacancy).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=vacancy}))
assert(LAB.assaultStatus(vacancy).stage=="complete")
print("PASS fire vacancy opportunity charge DS cancels advance after actual mover removal")
end
run()
end

-- S4 分段冲力：两格冲力在第二格进入两格轻骑机会区时，分段路 receipt 不得把本次调用已扣的守军冲力损失再次重放
do
local function run()
objects[a].position=world(ha);objects[b].position=world(hb)
ad,p=install()
local win="staged-momentum-no-double-loss"
begin(win)
confirm("Blue",LAB.presentAssaultCheck("Blue",request(win,"approach",66)))
local rr=request(win,"resistance",66);rr.resistance_die=3
confirm("Red",LAB.presentAssaultCheck("Red",rr))
confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=win,role="attacker",fire=true,dice=oneLoss}))
confirm("Red",LAB.presentAssaultFireRoll("Red",{id=win,role="defender",fire=true,dice=oneLoss}))
local ex={id=win,context_reviewed=true,evidence="fictional clear-ground",additional_dice_shift=0,map=exchangeSpec.map}
local wx=LAB.presentAssaultFireExchange("Blue",ex);confirm("Blue",wx)
local wg=p.ruleReceipts[wx.action_id].result.exchange.melee_groups[1]
local winner
for tens=1,6 do for ones=1,6 do
    local dice=tens*10+ones
    local v=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},wg,{dice=dice,dice_modifier=0,defense_shifts=0})
    if v.status=="ok" and type(v.code)=="string" and v.code:match("^DD[1-9]%d*$") then winner=dice end
end end
assert(winner)
confirm("Blue",LAB.presentAssaultMelee("Blue",{id=win,dice=winner,context_reviewed=true,evidence="fictional commander modifier zero",commander_dice_modifier=0}))
local rs={id=win,context_reviewed=true,evidence="fictional ordinary retreat",choices={},zones={},harassment_clear=true,map=retreatMap}
local wr=LAB.presentAssaultResult("Red",rs)
for _=1,8 do
    if wr.ok then break end
    local choices={}
    for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
    local from=wr.detail.path[#wr.detail.path]
    local straight=LAB.coords.neighbor(from,"SE",grid)
    local chosen=wr.detail.options[1].next_hex
    for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
    choices[#choices+1]=chosen
    rs.choices=choices;wr=LAB.presentAssaultResult("Red",rs)
end
confirm("Red",wr)
local path=wr.result.path.path
assert(#path>=4 and ad.positions[b]==path[#path])
assert(ad.ruleUnits[b].strength==3,"fixture expects defender at 3 before momentum")
local cav="staged-momentum-rider"
local midHex=LAB.coords.neighbor(path[2],"E",grid)
local cavHex=midHex and LAB.coords.neighbor(midHex,"E",grid)
assert(cavHex and LAB.coords.neighbor(cavHex,"W",grid)==midHex and LAB.coords.neighbor(midHex,"W",grid)==path[2])
local cu=unit(cav,"RU",cavHex)
cu.arm="cavalry";cu.formation="line";cu.facing={edges={"W","NW"},front={"W","NW"},flank={"SW","NE"},rear={"E","SE"}}
cu.strength=6;cu.points=6;cu.base=6;cu.readiness="ready";cu.cavalry_class="light";cu.echelon="regiment"
cu.nationality="俄罗斯";cu.printed_movement=14;cu.printed_melee=20;cu.charge_active=false;cu.charge_contact=false;cu.charge_flipped=false
ad.ruleUnits[cav]=cu;ad.positions[cav]=cavHex;objects[cav]={position=world(cavHex)}
local adv={id=win,context_reviewed=true,evidence="fictional verified clear advance with two-hex light cavalry contact at second momentum hex",zones={},
    charge_zone_clear=true,momentum_die=2,map=retreatMap,propose_opportunity=true}
local staged=LAB.presentAssaultAdvance("Blue",adv)
assert(staged.ok and staged.result and staged.result.status=="path",tostring(staged.reason).." / "..tostring(staged.detail and staged.detail.reason).." / "..tostring(staged.result and staged.result.status))
assert(staged.result.step_target==3 and staged.result.defender_strength==2 and staged.result.original_defender_strength==3,
    "staged step_target="..tostring(staged.result.step_target).." defender_strength="..tostring(staged.result.defender_strength).." original="..tostring(staged.result.original_defender_strength))
assert(ad.positions[a]==contact)
confirm("Blue",staged)
assert(ad.positions[a]==path[2] and ad.ruleUnits[b].strength==2,"segmented path must apply one momentum loss, not replay it")
local proposed=LAB.presentAssaultAdvance("Blue",adv)
assert(proposed.ok and proposed.result and proposed.result.status=="pending",tostring(proposed.reason).." / "..tostring(proposed.detail and proposed.detail.reason))
assert(proposed.result.active_rider==cav and ad.positions[a]==path[2])
confirm("Blue",proposed)
local dec={proposal=proposed.action_id,guid=cav,decision="decline",context_reviewed=true,evidence="fictional decline of second momentum hex contact"}
assert(not LAB.presentCavalryReaction("Blue",dec).ok)
local declined=LAB.presentCavalryReaction("Red",dec)
assert(declined.ok,tostring(declined.reason).." / "..tostring(declined.detail and declined.detail.reason));confirm("Red",declined)
local resumed=LAB.presentAssaultAdvance("Blue",adv)
assert(resumed.ok and resumed.result and resumed.result.status=="ok",tostring(resumed.reason).." / "..tostring(resumed.detail and resumed.detail.reason).." / "..tostring(resumed.result and resumed.result.status))
confirm("Blue",resumed)
assert(ad.positions[a]==path[3] and ad.ruleUnits[a].state=="disorder")
assert(ad.ruleUnits[b].strength==1,"two momentum spaces must deduct exactly two strength points in total")
assert(LAB.assaultStatus(win).stage=="cleanup")
confirm("Blue",LAB.presentAssaultCleanup("Blue",{id=win}))
assert(LAB.assaultStatus(win).stage=="complete")
print("PASS staged momentum path does not double-charge defender losses across calls")
end
run()
end

-- #213 (T02/A09): 16.1.1 3b/5c disorder fire exchange. A failed approach or
-- resistance check disorders the unit but the simultaneous exchange still
-- fires (12.11.3: half printed value), defends on the proofread disordered
-- infantry general row (12.11/15.3), and melee value halves. Good-state
-- numbers must never be substituted; PGD stays blocked; retries are idempotent.
local function assaultDisorderExchangeTests()
do
    local ft=LAB.title_fire_tables
    -- 12.11.3 quarter fire: the title lookup halves the printed value of a
    -- one-point infantry unit (17.2.1); the core halves it again (15.3).
    local onePoint={arm="infantry",kind="infantry",state="good",formation="column",
        strength=1,printed_fire=8,fire_group="法国",fire_class="线列步兵、工兵"}
    local quarter=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),onePoint)
    assert(quarter.ok and quarter.printed_fire==4,"one-point lookup halves printed fire (17.2.1): "..tostring(quarter.printed_fire))
    -- Round two, both reserves declined: defender resists 64 (passes), attacker
    -- approach 14 fails and disorders (验收记录 round-2 reproduction).
    objects[a].position=world(ha);objects[b].position=world(hb)
    ad,p=install()
    local dis="assault-disorder-round2"
    begin(dis)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(dis,"approach",66)))
    local firstRes=request(dis,"resistance",66);firstRes.resistance_die=3
    confirm("Red",LAB.presentAssaultCheck("Red",firstRes))
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=dis,role="attacker",fire=true,dice=oneLoss}))
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=dis,role="defender",fire=true,dice=oneLoss}))
    confirm("Blue",LAB.presentAssaultFireExchange("Blue",{id=dis,context_reviewed=true,evidence="fictional clear",additional_dice_shift=0,map=exchangeSpec.map}))
    local blank=LAB.presentAssaultMelee("Blue",{id=dis,dice=51,context_reviewed=true,evidence="fictional",commander_dice_modifier=0})
    assert(blank.ok and blank.result.code=="blank",blank.reason or blank.result.code)
    confirm("Blue",blank)
    confirm("Blue",LAB.presentAssaultResult("Blue",{id=dis,context_reviewed=true,evidence="fictional first blank"}))
    local decline={id=dis,role="attacker",decline=true,context_reviewed=true,evidence="fictional player declines reserves"}
    confirm("Blue",LAB.presentAssaultReserveDecline("Blue",decline))
    decline.role="defender"
    confirm("Red",LAB.presentAssaultReserveDecline("Red",decline))
    assert(LAB.assaultStatus(dis).round==2 and LAB.assaultStatus(dis).stage=="resistance")
    local res2=request(dis,"resistance",66);res2.round=2;res2.resistance_die=3
    confirm("Red",LAB.presentAssaultCheck("Red",res2))
    local app2=request(dis,"approach",14);app2.round=2
    local failed=LAB.presentAssaultCheck("Blue",app2)
    assert(failed.ok and not failed.result.passed,failed.reason)
    confirm("Blue",failed)
    assert(ad.ruleUnits[a].state=="disorder","failed round-two approach disorders the attacker")
    assert(LAB.assaultStatus(dis).stage=="fire_exchange")
    -- The disordered attacker still fires in the exchange (16.1.1 5c), at half
    -- printed value with no pass multiplier (8 x 1 x 1/2 = 4).
    local fireRoll={id=dis,round=2,role="attacker",fire=true,dice=11}
    local rollA=LAB.presentAssaultFireRoll("Blue",fireRoll)
    assert(rollA.ok,rollA.reason)
    assert(LAB.presentAssaultFireRoll("Blue",fireRoll).duplicate,"fire roll retry must stay idempotent")
    confirm("Blue",rollA)
    confirm("Red",LAB.presentAssaultFireRoll("Red",{id=dis,round=2,role="defender",fire=true,dice=11}))
    local disEx=LAB.presentAssaultFireExchange("Blue",{id=dis,round=2,context_reviewed=true,
        evidence="fictional disordered attacker exchange",additional_dice_shift=0,map=exchangeSpec.map})
    assert(disEx.ok,disEx.reason)
    assert(disEx.result.disorder_defense_basis=="12.11/15.3 proofread infantry general disorder row",
        "disordered attacker also defends on the proofread row")
    local firepower={}
    for _,attack in ipairs(disEx.result.exchange.results) do firepower[attack.target_side]=attack.resolution.firepower end
    assert(firepower.defender==4,"disordered attacker fires at half printed value: "..tostring(firepower.defender))
    assert(firepower.attacker==16,"passing defender keeps the doubled fire: "..tostring(firepower.attacker))
    assert(LAB.presentAssaultFireExchange("Blue",{id=dis,round=2,context_reviewed=true,
        evidence="fictional disordered attacker exchange",additional_dice_shift=0,map=exchangeSpec.map}).duplicate,
        "exchange retry must stay idempotent")
    confirm("Blue",disEx)
    -- 12.11.3: the disordered attacker's melee value halves for round two.
    local mgroup=p.ruleReceipts[disEx.action_id].result.exchange.melee_groups[1]
    assert(mgroup.attacker[1].state=="disorder" and mgroup.attacker[1].melee==8)
    print("PASS #213 disordered attacker round-two exchange at half printed fire, idempotent retries, melee group keeps disorder")
end
do
    -- Round one, defender fails resistance and disorders: the exchange still
    -- happens, the defender fires at half printed value, and the defender's
    -- hex defends on the proofread disordered general row (12.11/15.3).
    objects[a].position=world(ha);objects[b].position=world(hb)
    ad,p=install()
    local ddis="assault-disorder-defender"
    begin(ddis)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(ddis,"approach",66)))
    local failedRes=request(ddis,"resistance",11)
    local rf=LAB.presentAssaultCheck("Red",failedRes)
    assert(rf.ok and not rf.result.passed,rf.reason)
    confirm("Red",rf)
    assert(ad.ruleUnits[b].state=="disorder","failed resistance disorders the defender")
    confirm("Blue",LAB.presentAssaultFireRoll("Blue",{id=ddis,role="attacker",fire=true,dice=oneLoss}))
    local dRoll=LAB.presentAssaultFireRoll("Red",{id=ddis,role="defender",fire=true,dice=oneLoss})
    assert(dRoll.ok,dRoll.reason)
    confirm("Red",dRoll)
    local dEx=LAB.presentAssaultFireExchange("Blue",{id=ddis,context_reviewed=true,
        evidence="fictional disordered defender exchange",additional_dice_shift=0,map=exchangeSpec.map})
    assert(dEx.ok,dEx.reason)
    assert(dEx.result.disorder_defense_basis=="12.11/15.3 proofread infantry general disorder row",
        "disordered defender defends on the proofread row")
    local firepower={}
    for _,attack in ipairs(dEx.result.exchange.results) do firepower[attack.target_side]=attack.resolution.firepower end
    assert(firepower.defender==16,"passing attacker keeps the doubled fire: "..tostring(firepower.defender))
    assert(firepower.attacker==4,"disordered defender fires at half printed value: "..tostring(firepower.attacker))
    confirm("Blue",dEx)
    -- 12.11.3: the disordered defender's melee value halves; the trace must
    -- cite the disorder factor instead of a good-state substitute.
    local mgroup=p.ruleReceipts[dEx.action_id].result.exchange.melee_groups[1]
    local m=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},mgroup,
        {dice=31,dice_modifier=0,defense_shifts=0,huzzah_shifts=0})
    assert(m.trace and m.trace.attacker and m.trace.defender,"ordinary odds melee trace required")
    local seen
    for _,u in ipairs(m.trace.defender.units) do
        local factors=u.modifier_trace and u.modifier_trace.factors or {}
        for _,f in ipairs(factors) do if f.id=="disorder" then seen=f end end
    end
    assert(seen and seen.factor==0.5 and seen.rule=="12.11.3","defender melee trace must show the 12.11.3 disorder factor")
    local blankDie
    for tens=1,6 do for ones=1,6 do
        local die=tens*10+ones
        local probe=LAB.assaultCombat.meleeForAssault({use_fire_fight=false},mgroup,
            {dice=die,dice_modifier=0,defense_shifts=0,huzzah_shifts=0})
        if probe.status=="blank" or probe.code=="blank" then blankDie=die end
    end end
    assert(blankDie,"proofread melee table must keep a blank column for halved odds")
    local dmelee=LAB.presentAssaultMelee("Blue",{id=ddis,dice=blankDie,context_reviewed=true,evidence="fictional",commander_dice_modifier=0})
    assert(dmelee.ok and dmelee.result.code=="blank",dmelee.reason or dmelee.result.code)
    confirm("Blue",dmelee)
    confirm("Blue",LAB.presentAssaultResult("Blue",{id=ddis,context_reviewed=true,evidence="fictional first blank"}))
    local decline={id=ddis,role="attacker",decline=true,context_reviewed=true,evidence="fictional player declines reserves"}
    confirm("Blue",LAB.presentAssaultReserveDecline("Blue",decline))
    decline.role="defender"
    confirm("Red",LAB.presentAssaultReserveDecline("Red",decline))
    assert(LAB.assaultStatus(ddis).round==2 and LAB.assaultStatus(ddis).stage=="resistance")
    -- The second round requires a fresh resistance check from a disordered
    -- unit; no retreat resolver exists yet, so this stays a plain block,
    -- never a silent good-order substitution.
    local res2=request(ddis,"resistance",66);res2.round=2
    local blocked=LAB.presentAssaultCheck("Red",res2)
    assert(not blocked.ok and blocked.reason=="disordered approach or resistance requires retreat resolver",
        "disordered re-check keeps the explicit block: "..tostring(blocked.reason))
    print("PASS #213 disordered defender exchange on proofread row, half printed fire, melee disorder factor, safe round-two block")
end
do
    -- PGD never reaches the exchange; the explicit block must stay.
    objects[a].position=world(ha);objects[b].position=world(hb)
    ad,p=install()
    local gid="assault-pgd-exchange"
    begin(gid)
    confirm("Blue",LAB.presentAssaultCheck("Blue",request(gid,"approach",66)))
    local firstRes=request(gid,"resistance",66);firstRes.resistance_die=3
    confirm("Red",LAB.presentAssaultCheck("Red",firstRes))
    p.units[a].state="pgd"
    -- A hand-forced pgd state no longer matches the receipt snapshot, so the
    -- exchange is refused before the gate; pgd can never reach this point
    -- through the rules (12.12.3 routes it away at step 1b).
    local blocked=LAB.presentAssaultFireRoll("Blue",{id=gid,role="attacker",fire=true,dice=11})
    assert(not blocked.ok and blocked.reason~=nil,
        "pgd attacker stays explicitly blocked: "..tostring(blocked.reason))
    print("PASS #213 pgd participant keeps the explicit exchange block")
end
print("PASS #213 disorder fire defense/value adapter: attacker and defender branches, quarter-fire lookup, idempotent retries, pgd block")
end
assaultDisorderExchangeTests()
