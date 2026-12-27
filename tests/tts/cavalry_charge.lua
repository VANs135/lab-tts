-- Real packaged author cavalry module drives a single ordinary line charge,
-- with actual board zone/path validation and explicit defender resistance.
dofile("dist/moscowa/Global.lua")
local a,b,c="charge-light","charge-target","charge-third-cavalry"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local h0="010.010"
local h1=LAB.coords.neighbor(h0,"SE",grid)
local h2=LAB.coords.neighbor(h1,"SE",grid)
local h3=LAB.coords.neighbor(h2,"SE",grid)
local hc=LAB.coords.neighbor(h3,"NE",grid)
local function world(hex)
    local c=LAB.coords.hexCenter(hex,grid);return {x=c.x,z=c.y,y=1}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local objects={[a]={position=world(h0)},[b]={position=world(h2)},[c]={position=world(hc)}}
local function rider()
    return {id=a,arm="cavalry",side="FR",hex=h0,formation="line",facing={front={"SE","NE"}},state="good",
        nationality="法国",readiness="ready",cavalry_class="light",printed_movement=14,printed_melee=20,strength=5,points=5,base=5,echelon="regiment",morale=33,lance="-",
        charge_flipped=false,charge_active=false,charge_contact=false,in_assault=false,assault_target=false}
end
local function target()
    return {id=b,arm="infantry",side="RU",hex=h2,formation="line",facing="NW",state="good",
        strength=5,points=5,base=5,echelon="battalion",morale=33,charge_targeted=false,in_assault=false,assault_target=false,
        fire_group="俄国",fire_class="火枪兵",printed_fire=8,printed_melee=10,printed_movement=4,first_fire_used=false}
end
local function install(third,winningRider,bounceRider,targetSize,trapped)
    local positions,units={[a]=h0,[b]=h2},{[a]=rider(),[b]=target()}
    if winningRider then units[a].printed_melee=type(winningRider)=="number" and winningRider or 40 end
    if bounceRider then
        units[a].printed_movement=type(bounceRider)=="number" and bounceRider or 15
        if units[a].printed_movement<=12 then units[a].cavalry_class="heavy" end
    end
    if targetSize then units[b].strength=targetSize;units[b].points=targetSize;units[b].base=targetSize end
    if third then
        positions[c]=hc
        units[c]={id=c,arm="cavalry",side="RU",hex=hc,formation="line",facing="SW",state="good",strength=4,points=4,base=4,echelon="regiment",
            cavalry_class="heavy",readiness="ready",printed_movement=12,nationality="俄罗斯"}
    end
    if trapped then
        for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
            local hex=LAB.coords.neighbor(h2,dir,grid)
            if hex~=h1 then
                local guid="trap-"..dir
                positions[guid]=hex;objects[guid]={position=world(hex)}
                units[guid]={id=guid,arm="infantry",side="FR",hex=hex,formation="column",facing="W",
                    strength=4,points=4,base=4,echelon="battalion",morale=33,state="good",in_assault=false,assault_target=false}
            end
        end
    end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,show=function()return {ok=true}end,
        hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local map={terrain=function()return {terrain="Clear",sub=""}end,
    crossing=function()return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0}end}
local ad,p=install()
local function declaration(id)
    return {id=id,turn_id="fictional-turn",guid=a,target=b,keep_readiness=false,context_reviewed=true,
        evidence="fictional complete single-line forward zone and enemy decisions",
        zone={{hex=h1,depth=1},{hex=h2,depth=2}},candidates={{guid=b,selected=true,front=true,los=true}}}
end
local function path(id)
    return {id=id,path={h1},zones={},context_reviewed=true,evidence="fictional clear edge no other reactions",
        reaction_clear=true,frontal_contact_confirmed=true,map=map}
end
local function start(id)
    assert(not LAB.presentCavalryCharge("Red",declaration(id)).ok)
    local declared=LAB.presentCavalryCharge("Blue",declaration(id))
    assert(declared.ok,declared.reason)
    assert(declared.result.zone.depth==(ad.ruleUnits[a].cavalry_class=="heavy" and 3 or 5) and #declared.result.stages==6)
    assert(labPanelClick("Blue",declared.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.ruleUnits[a].charge_active and LAB.cavalryChargeStatus(id).stage=="charge_movement")
    assert(not ad:declareMove("Blue",{id="ordinary",guid=a,side="FR"}).ok)
    local legacy={phase_id=id,side="FR",units={{guid=a,melee=true,charge_kind={cavalry=true},
        steps_completed=true,marker_flipped=true,evidence="fictional"}}}
    assert(not LAB.presentCavalryComplete("Blue",legacy).ok)
    local bad=path(id);bad.path={h2}
    assert(not LAB.presentCavalryChargeMove("Blue",bad).ok)
    local moved=LAB.presentCavalryChargeMove("Blue",path(id))
    assert(moved.ok,moved.reason)
    assert(moved.result.spent==1 and ad.positions[a]==h0)
    assert(labPanelClick("Blue",moved.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.positions[a]==h1 and ad.ruleUnits[a].charge_contact and ad.ruleUnits[b].charge_targeted)
    assert(LAB.cavalryChargeStatus(id).stage=="reaction")
end
local id="ordinary-charge"
start(id)
local req={id=id,choice="resist_roll",dice=66,defensive_die=6,context_reviewed=true,
    evidence="fictional isolated ordinary infantry, no additional modifier",modifiers={}}
assert(not LAB.presentCavalryResist("Blue",req).ok)
local res=LAB.presentCavalryResist("Red",req)
assert(res.ok,res.reason)
assert(res.result.resistance.passed and res.result.resistance.defensive_shift==2 and res.result.resistance.firepower_multiplier==2)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
assert(labPanelClick("Red",res.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.cavalryChargeStatus(id).stage=="defensive_fire")
assert(LAB.presentCavalryResist("Red",req).duplicate)
assert(p:undoLast().ok)
assert(LAB.cavalryChargeStatus(id).stage=="reaction")
assert(labPanelClick("Red",res.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.cavalryChargeStatus(id).stage=="defensive_fire")
-- Passed resistance doubles infantry defensive fire. Determine a one-loss
-- cell from the actual title table, then apply the -6 cavalry melee modifier.
local ft=LAB.title_fire_tables
local combat=ft.combat(LAB.table("anxxx.fire_combat"))
local defense=ft.cavalryDefense(LAB,ad.ruleUnits[a],{terrain="Clear",sub=""})
assert(defense.ok and defense.defense==8)
local oneLoss
for tens=1,6 do for ones=1,6 do
    local die=tens*10+ones
    local r=LAB.fire.resolve({firepower=24,defense=defense.defense,dice=die,table=combat})
    if r.effects and r.effects.losses==1 then oneLoss=die end
end end
assert(oneLoss)
local fireSpec={id=id,fire=true,defender_front_verified=true,dice=oneLoss,context_reviewed=true,
    evidence="fictional frontal defensive fire, no additional modifiers",additional_dice_shift=0,map=map}
assert(not LAB.presentCavalryDefensiveFire("Blue",fireSpec).ok)
local shot=LAB.presentCavalryDefensiveFire("Red",fireSpec)
assert(shot.ok,shot.reason)
assert(shot.result.firepower==24 and shot.result.losses==1 and shot.result.melee_dice_shift==-6)
assert(ad.ruleUnits[a].strength==5)
assert(labPanelClick("Red",shot.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[a].strength==4 and LAB.cavalryChargeStatus(id).stage=="melee")
local odds=LAB.cavalry.odds({attacker_melee=8,defender_melee=10,column_shift=2,columns=LAB.assaultMeleeTable.columns})
assert(odds.status=="ok")
local retreatDie
for tens=1,6 do for ones=1,6 do
    local die=tens*10+ones
    local shifted=LAB.fire.shift_dice(die,-6)
    local cell=shifted and LAB.assaultMeleeTable.rows[shifted][odds.column]
    if cell and type(cell.code)=="string" and cell.code:match("^AD[1-9]%d*$") then retreatDie=die end
end end
assert(retreatDie)
local meleeSpec={id=id,dice=retreatDie,context_reviewed=true,evidence="fictional ordinary frontal day charge",target_direction="front",time_of_day="day",leader_modifier=0}
assert(not LAB.presentCavalryMelee("Red",meleeSpec).ok)
local hit=LAB.presentCavalryMelee("Blue",meleeSpec)
assert(hit.ok,hit.reason)
assert(hit.result.straight_charge_hexes==2 and hit.result.attack.melee==8 and hit.result.defend.melee==10)
assert(hit.result.rolled.shift==-6 and hit.result.odds.column_shift==2)
assert(hit.result.source_status==LAB.table("anxxx.assault_melee_matrix").status)
assert(labPanelClick("Blue",hit.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.cavalryChargeStatus(id).stage=="apply_results")
assert(p:undoLast().ok)
assert(LAB.cavalryChargeStatus(id).stage=="melee")
assert(labPanelClick("Blue",hit.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.cavalryChargeStatus(id).stage=="apply_results")
-- Real involuntary charge result, ordinary clear grid, no harassment.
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
local outcomeSpec={id=id,context_reviewed=true,evidence="fictional complete retreat zone and clear edges",
    choices={},zones={{guid=b,hex=h1}},harassment_clear=true,map=retreatMap}
assert(not LAB.presentCavalryOutcome("Red",outcomeSpec).ok)
local outcome=LAB.presentCavalryOutcome("Blue",outcomeSpec)
for _=1,8 do
    if outcome.ok then break end
    assert(outcome.detail and outcome.detail.options and #outcome.detail.options>0,outcome.reason)
    local choices={}
    for i=2,#outcome.detail.path do choices[#choices+1]=outcome.detail.path[i] end
    choices[#choices+1]=outcome.detail.options[1].next_hex
    outcomeSpec.choices=choices
    outcome=LAB.presentCavalryOutcome("Blue",outcomeSpec)
end
assert(outcome.ok,outcome.reason)
assert(outcome.result.path.retreat_loss==1)
assert(ad.positions[a]==h1 and ad.ruleUnits[a].strength==4)
assert(labPanelClick("Blue",outcome.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.positions[a]==outcome.result.path.final_hex and ad.ruleUnits[a].state=="disorder" and ad.ruleUnits[a].strength==3)
assert(LAB.cavalryChargeStatus(id).stage=="finish")
local finishSpec={id=id,marker_flipped=true,evidence="fictional player confirmed flipped charge marker after flinch"}
local finished=LAB.presentCavalryFinish("Blue",finishSpec)
assert(finished.ok,finished.reason)
assert(finished.result.updates[1].to=="exhausted")
assert(labPanelClick("Blue",finished.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.cavalryChargeStatus(id).stage=="complete")
assert(ad.ruleUnits[a].readiness=="exhausted" and ad.ruleUnits[a].charge_flipped
    and not ad.ruleUnits[a].charge_active and not ad.ruleUnits[b].charge_targeted)
assert(p:undoLast().ok)
assert(LAB.cavalryChargeStatus(id).stage=="finish" and ad.ruleUnits[a].readiness=="ready")
assert(labPanelClick("Blue",finished.action_id.."|option:apply","labBtn1").writeback.ok)
assert(LAB.cavalryChargeStatus(id).stage=="complete")
-- Win an ordinary frontal charge; no defensive shift and stronger fictional
-- horse counter. Select a DD2/3 cell from the real melee matrix after fire.
local function confirm(player,shown)
    assert(shown.ok,shown.reason)
    assert(labPanelClick(player,shown.action_id.."|option:apply","labBtn1").writeback.ok)
end
local function win(id,third,targetSize,contact,trapped)
    ad,p=install(third,true,false,targetSize,trapped);start(id)
    local r={id=id,choice="resist_roll",dice=66,defensive_die=3,context_reviewed=true,evidence="fictional",modifiers={}}
    confirm("Red",LAB.presentCavalryResist("Red",r))
    local fireDie=oneLoss
    if targetSize then
        local chart=LAB.title_fire_tables.combat(LAB.table("anxxx.fire_combat"))
        fireDie=nil
        for t=1,6 do for n=1,6 do
            local die=t*10+n
            local r=LAB.fire.resolve({firepower=targetSize*6,defense=8,dice=die,table=chart})
            if r.effects and r.effects.losses==1 then fireDie=die end
        end end
        assert(fireDie)
    end
    local shot=LAB.presentCavalryDefensiveFire("Red",{id=id,fire=true,defender_front_verified=true,dice=fireDie,context_reviewed=true,
        evidence="fictional frontal defensive fire",additional_dice_shift=0,map=map})
    assert(shot.ok and shot.result.losses==1,shot.reason);confirm("Red",shot)
    local o=LAB.cavalry.odds({attacker_melee=16,defender_melee=10,column_shift=0,columns=LAB.assaultMeleeTable.columns})
    local winning
    for tens=1,6 do for ones=1,6 do
        local die=tens*10+ones
        local shifted=LAB.fire.shift_dice(die,-6)
        local cell=shifted and LAB.assaultMeleeTable.rows[shifted][o.column]
        if cell and type(cell.code)=="string" and cell.code:match(contact and "^DD1$" or "^DD[23]$") then winning=die end
    end end
    assert(winning,"ordinary win DD2/3 required")
    local m={id=id,dice=winning,context_reviewed=true,evidence="fictional frontal day charge",target_direction="front",time_of_day="day",leader_modifier=0}
    local hit=LAB.presentCavalryMelee("Blue",m)
    assert(hit.ok and hit.result.code:match(contact and "^DD1$" or "^DD[23]$"),hit.reason or (hit.result and hit.result.code))
    confirm("Blue",hit)
    local rs={id=id,context_reviewed=true,evidence="fictional open retreat path",choices={},zones={{guid=a,hex=h2}},harassment_clear=true,map=retreatMap}
    local wr=LAB.presentCavalryOutcome("Red",rs)
    for _=1,8 do
        if wr.ok then break end
        assert(wr.detail and wr.detail.options and #wr.detail.options>0,wr.reason)
        local choices={}
        for i=2,#wr.detail.path do choices[#choices+1]=wr.detail.path[i] end
        local straight=LAB.coords.neighbor(wr.detail.path[#wr.detail.path],"SE",grid)
        local chosen=wr.detail.options[1].next_hex
        for _,option in ipairs(wr.detail.options) do if option.next_hex==straight then chosen=straight end end
        choices[#choices+1]=chosen;rs.choices=choices;wr=LAB.presentCavalryOutcome("Red",rs)
    end
    confirm("Red",wr)
    if trapped then
        assert(wr.result.retreat_eliminated and wr.result.retreat_reason=="no_legal_retreat_elimination" and wr.result.path.surrendered)
        assert(ad.ruleUnits[b].strength==0 and ad.positions[b]==h2 and LAB.cavalryChargeStatus(id).stage=="surrender_removal")
        assert(not LAB.presentElimination("Red",b).ok)
        objects[b].position={x=-100000,z=-100000,y=1};confirm("Red",LAB.presentElimination("Red",b))
        assert(LAB.cavalryChargeStatus(id).stage=="advance")
        confirm("Blue",LAB.presentCavalryAdvance("Blue",{id=id,context_reviewed=true,evidence="fictional no route elimination advance",zones={},charge_zone_clear=true,map=retreatMap}))
        assert(ad.positions[a]==h2 and LAB.cavalryChargeStatus(id).stage=="regroup")
        confirm("Blue",LAB.presentCavalryRegroup("Blue",{id=id,context_reviewed=true,evidence="fictional decline",zones={},charge_zone_clear=true,path={},map=retreatMap}))
        confirm("Blue",LAB.presentCavalryFinish("Blue",{id=id,marker_flipped=true,evidence="fictional marker"}))
        assert(LAB.cavalryChargeStatus(id).stage=="complete")
        return
    end
    assert(wr.result.path.path[2]==h3 and ad.ruleUnits[b].strength==(targetSize or 5)-1)
    assert(LAB.cavalryChargeStatus(id).stage=="advance")
    local adv={id=id,context_reviewed=true,evidence="fictional verified no reactions on advance",zones={},charge_zone_clear=true,map=retreatMap}
    assert(not LAB.presentCavalryAdvance("Red",adv).ok)
    confirm("Blue",LAB.presentCavalryAdvance("Blue",adv))
    assert(ad.positions[a]==h2 and ad.ruleUnits[a].state=="disorder" and LAB.cavalryChargeStatus(id).stage=="recall")
end
local winId="charge-win-recalled"
win(winId,false)
local recall={id=winId,context_reviewed=true,evidence="fictional verified French non-guard",zones={},charge_zone_clear=true,
    attempt_recall=true,recall_die=2,nationality="法国",recall_group="法国及其盟友（除了萨克森）",guard=false,map=retreatMap}
local stopped=LAB.presentCavalryRecall("Blue",recall)
assert(stopped.ok and stopped.result.recalled,stopped.reason)
confirm("Blue",stopped)
assert(LAB.cavalryChargeStatus(winId).stage=="regroup")
assert(LAB.presentCavalryRecall("Blue",recall).duplicate)
local regroup={id=winId,context_reviewed=true,evidence="fictional verified voluntary regroup",zones={},charge_zone_clear=true,
    path={h3},map=retreatMap}
local grouped=LAB.presentCavalryRegroup("Blue",regroup)
assert(grouped.ok and grouped.result.rules.mp_spent==1)
confirm("Blue",grouped)
assert(ad.positions[a]==h3)
assert(LAB.cavalryChargeStatus(winId).stage=="finish")
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=winId,marker_flipped=true,evidence="fictional physical marker"}))
assert(LAB.cavalryChargeStatus(winId).stage=="complete")
-- Failed recall is durable and cannot be rerolled. The first retreat step
-- enters enemy cavalry influence, thus pursuit stops there, with light bonus.
local followId="charge-win-pursuit"
win(followId,true)
recall.id=followId;recall.recall_die=6;recall.zones={{guid=c,hex=h3}}
local unsuccessful=LAB.presentCavalryRecall("Blue",recall)
assert(unsuccessful.ok and not unsuccessful.result.recalled,unsuccessful.reason)
confirm("Blue",unsuccessful)
assert(LAB.cavalryChargeStatus(followId).stage=="pursuit")
recall.recall_die=2
assert(not LAB.presentCavalryRecall("Blue",recall).ok)
local chase={id=followId,context_reviewed=true,evidence="fictional checked cavalry zone",zones={{guid=c,hex=h3}},charge_zone_clear=true,map=retreatMap}
local pursued=LAB.presentCavalryPursuit("Blue",chase)
assert(pursued.ok and pursued.result.losses==2,pursued.reason)
assert(ad.positions[a]==h2 and ad.ruleUnits[b].strength==4)
confirm("Blue",pursued)
assert(ad.positions[a]==h3 and ad.ruleUnits[b].strength==2)
assert(LAB.cavalryChargeStatus(followId).stage=="regroup")
assert(p:undoLast().ok and ad.positions[a]==h2 and ad.ruleUnits[b].strength==4)
confirm("Blue",pursued)
regroup.id=followId;regroup.zones=chase.zones;regroup.path={}
confirm("Blue",LAB.presentCavalryRegroup("Blue",regroup))
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=followId,marker_flipped=true,evidence="fictional physical marker"}))
assert(LAB.cavalryChargeStatus(followId).stage=="complete")
print("PASS cavalry win, mandatory advance, actual recall chart, failed recall receipt, light pursuit loss and cavalry ZOI stop, regroup/finish")
-- Actual low-strength target: after DD2/3's first ZOI loss it has two
-- points; a light rider kills it on pursuit hex 1, before reaching contact.
objects[a].position=world(h0);objects[b].position=world(h2)
local killId="pursuit-stop-on-elimination"
win(killId,false,3)
local targetHex=ad.positions[b]
assert(ad.ruleUnits[b].strength==2 and targetHex~=h3)
confirm("Blue",LAB.presentCavalryRecall("Blue",{id=killId,context_reviewed=true,evidence="fictional declined recall",zones={},charge_zone_clear=true,attempt_recall=false,map=retreatMap}))
local kill={id=killId,context_reviewed=true,evidence="fictional no further reactions",zones={},charge_zone_clear=true,map=retreatMap}
assert(not LAB.presentCavalryPursuit("Red",kill).ok)
local caught=LAB.presentCavalryPursuit("Blue",kill)
assert(caught.ok and caught.result.eliminated_guid==b and caught.result.losses==2 and #caught.result.steps==1,caught.reason)
assert(ad.positions[a]==h2 and ad.ruleUnits[b].strength==2)
confirm("Blue",caught)
assert(ad.positions[a]==h3 and ad.positions[b]==targetHex and ad.ruleUnits[b].strength==0 and not ad.ruleUnits[b].charge_targeted)
assert(LAB.cavalryChargeStatus(killId).stage=="pursuit_removal")
assert(LAB.presentCavalryPursuit("Blue",kill).duplicate)
local regroupKill={id=killId,context_reviewed=true,evidence="fictional declined regroup",zones={},charge_zone_clear=true,path={},map=retreatMap}
assert(not LAB.presentCavalryRegroup("Blue",regroupKill).ok)
assert(not LAB.presentElimination("Red",b).ok)
assert(p:undoLast().ok and ad.positions[a]==h2 and ad.ruleUnits[b].strength==2 and LAB.cavalryChargeStatus(killId).stage=="pursuit")
confirm("Blue",caught)
objects[b].position={x=-100000,z=-100000,y=1}
assert(not LAB.presentElimination("Blue",b).ok)
local removal=LAB.presentElimination("Red",b);confirm("Red",removal)
assert(ad.ruleUnits[b].removed and not ad.positions[b] and LAB.cavalryChargeStatus(killId).stage=="regroup")
assert(p:undoLast().ok and LAB.cavalryChargeStatus(killId).stage=="pursuit_removal")
objects[b].position={x=-100000,z=-100000,y=1};confirm("Red",removal)
confirm("Blue",LAB.presentCavalryRegroup("Blue",regroupKill))
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=killId,marker_flipped=true,evidence="fictional marker after confirmed removal"}))
assert(LAB.cavalryChargeStatus(killId).stage=="complete" and ad.ruleUnits[a].readiness=="exhausted")
print("PASS cavalry pursuit early elimination on first hex, actual removal before regroup, undo and readiness")
-- One-hex DD1 retreat is the actual target's current hex. Enter it only
-- when the pursuit step itself exhausts that target, then require removal.
objects[a].position=world(h0);objects[b].position=world(h2)
local contactId="pursuit-terminal-contact-elimination"
win(contactId,false,3,true)
assert(ad.positions[b]==h3 and ad.ruleUnits[b].strength==2)
confirm("Blue",LAB.presentCavalryRecall("Blue",{id=contactId,context_reviewed=true,evidence="fictional declined recall",zones={},charge_zone_clear=true,attempt_recall=false,map=retreatMap}))
local terminalReq={id=contactId,context_reviewed=true,evidence="fictional terminal pursuit",zones={},charge_zone_clear=true,map=retreatMap}
local terminal=LAB.presentCavalryPursuit("Blue",terminalReq)
assert(terminal.ok and terminal.result.contact_elimination and terminal.result.losses==2 and #terminal.result.steps==1,terminal.reason)
confirm("Blue",terminal)
assert(ad.positions[a]==h3 and ad.positions[b]==h3 and ad.ruleUnits[b].strength==0 and LAB.cavalryChargeStatus(contactId).stage=="pursuit_removal")
assert(LAB.presentCavalryPursuit("Blue",terminalReq).duplicate)
assert(onLoad(onSave()).ok and LAB.cavalryChargeStatus(contactId).stage=="pursuit_removal")
assert(not LAB.presentElimination("Red",b).ok)
assert(p:undoLast().ok and ad.positions[a]==h2 and ad.ruleUnits[b].strength==2)
confirm("Blue",terminal)
objects[b].position={x=-100000,z=-100000,y=1}
confirm("Red",LAB.presentElimination("Red",b))
assert(ad.positions[a]==h3 and ad.positions[b]==nil and LAB.cavalryChargeStatus(contactId).stage=="regroup")
confirm("Blue",LAB.presentCavalryRegroup("Blue",{id=contactId,context_reviewed=true,evidence="fictional decline",zones={},charge_zone_clear=true,path={},map=retreatMap}))
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=contactId,marker_flipped=true,evidence="fictional marker"}))
assert(LAB.cavalryChargeStatus(contactId).stage=="complete")
objects[a].position=world(h0);objects[b].position=world(h2)
local liveId="pursuit-terminal-live-target"
win(liveId,false,4,true)
confirm("Blue",LAB.presentCavalryRecall("Blue",{id=liveId,context_reviewed=true,evidence="fictional declined recall",zones={},charge_zone_clear=true,attempt_recall=false,map=retreatMap}))
terminalReq.id=liveId
local live=LAB.presentCavalryPursuit("Blue",terminalReq)
assert(live.ok and live.result.contact_blocked and live.result.losses==0 and #live.result.steps==0,live.reason)
confirm("Blue",live)
assert(ad.positions[a]==h2 and ad.ruleUnits[b].strength==3 and LAB.cavalryChargeStatus(liveId).stage=="regroup")
confirm("Blue",LAB.presentCavalryRegroup("Blue",{id=liveId,context_reviewed=true,evidence="fictional decline",zones={},charge_zone_clear=true,path={},map=retreatMap}))
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=liveId,marker_flipped=true,evidence="fictional marker"}))
assert(LAB.cavalryChargeStatus(liveId).stage=="complete")
print("PASS actual terminal-contact elimination, physical counter removal and surviving-enemy contact guard")

-- Ordinary blank bounce: general MP rounding, nonvoluntary
-- retreat with observed source damage, then independent morale receipt.
local function bounceBattle(id,die,printed,exitBefore)
    objects[a].position=world(h0);objects[b].position=world(h2)
    ad,p=install(false,false,printed or true);start(id)
    confirm("Red",LAB.presentCavalryResist("Red",{id=id,choice="resist_roll",dice=66,defensive_die=6,context_reviewed=true,
        evidence="fictional resistance",modifiers={}}))
    confirm("Red",LAB.presentCavalryDefensiveFire("Red",{id=id,fire=true,defender_front_verified=true,dice=oneLoss,context_reviewed=true,
        evidence="fictional frontal fire",additional_dice_shift=0,map=map}))
    local o=LAB.cavalry.odds({attacker_melee=8,defender_melee=10,column_shift=2,columns=LAB.assaultMeleeTable.columns})
    local blank
    for t=1,6 do for n=1,6 do
        local dice=t*10+n
        local shifted=LAB.fire.shift_dice(dice,-6)
        local cell=shifted and LAB.assaultMeleeTable.rows[shifted][o.column]
        if cell and cell.kind=="blank" then blank=dice end
    end end
    assert(blank)
    local hit=LAB.presentCavalryMelee("Blue",{id=id,dice=blank,context_reviewed=true,evidence="fictional blank melee",target_direction="front",time_of_day="day",leader_modifier=0})
    assert(hit.ok and hit.result.code=="blank",hit.reason or hit.result.code);confirm("Blue",hit)
    local bs={id=id,context_reviewed=true,evidence="fictional verified ordinary bounce",choices={},
        zones={{guid=b,hex=h1}},harassment_clear=true,map=retreatMap}
    if exitBefore then
        local edgeHex=ad.positions[a]
        bs.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=function(h)return h==edgeHex end,
            crossing=retreatMap.crossing,terrain=retreatMap.terrain}
        local result=LAB.presentCavalryBounceMove("Blue",bs)
        assert(result.ok and result.result.eliminated_guid==a and result.result.path.ended=="off_map",result.reason)
        confirm("Blue",result)
        assert(LAB.cavalryChargeStatus(id).stage=="bounce_removal" and ad.ruleUnits[a].strength==0)
        assert(not LAB.presentCavalryBounceMorale("Blue",{id=id,dice=die,context_reviewed=true,evidence="fictional no morale",modifiers={}}).ok)
        objects[a].position={x=-100000,z=-100000,y=1};confirm("Blue",LAB.presentElimination("Blue",a))
        assert(LAB.cavalryChargeStatus(id).stage=="finish")
        confirm("Blue",LAB.presentCavalryFinish("Blue",{id=id,marker_flipped=false,evidence="fictional offboard marker"}))
        assert(LAB.cavalryChargeStatus(id).stage=="complete")
        return
    end
    local result=LAB.presentCavalryBounceMove("Blue",bs)
    for _=1,12 do
        if result.ok then break end
        assert(result.detail and result.detail.options and #result.detail.options>0,result.reason)
        local choices={}
        for j=2,#result.detail.path do choices[#choices+1]=result.detail.path[j] end
        choices[#choices+1]=result.detail.options[1].next_hex;bs.choices=choices
        result=LAB.presentCavalryBounceMove("Blue",bs)
    end
    local rounded=math.floor((printed or 15)/3+0.5)
    assert(result.ok and result.result.budget==rounded and result.result.path.total_cost==rounded and result.result.path.retreat_loss==1,result.reason)
    assert(result.result.author_floor==math.floor((printed or 15)/3))
    confirm("Blue",result)
    assert(ad.ruleUnits[a].strength==3 and ad.positions[a]==result.result.path.final_hex and ad.ruleUnits[a].state=="good")
    assert(LAB.cavalryChargeStatus(id).stage=="bounce_morale")
    local req={id=id,dice=die,context_reviewed=true,evidence="fictional reviewed bounce morale",modifiers={}}
    local rolled=LAB.presentCavalryBounceMorale("Blue",req);confirm("Blue",rolled)
    assert(rolled.result.rounded_bounce_mp==rounded and rolled.result.author_bounce_mp==math.floor((printed or 15)/3))
    assert(LAB.presentCavalryBounceMorale("Blue",req).duplicate)
    req.dice=die==11 and 66 or 11
    assert(not LAB.presentCavalryBounceMorale("Blue",req).ok)
    return rolled
end
local goodBounce="bounce-pass"
local passedBounce=bounceBattle(goodBounce,66)
assert(passedBounce.result.passed and ad.ruleUnits[a].state=="disorder" and LAB.cavalryChargeStatus(goodBounce).stage=="finish")
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=goodBounce,marker_flipped=true,evidence="fictional actual marker"}))
assert(LAB.cavalryChargeStatus(goodBounce).stage=="complete" and ad.ruleUnits[a].readiness=="exhausted")
local failBounce="bounce-failure"
local failedBounce=bounceBattle(failBounce,11)
assert(failedBounce.result.rout_pending and LAB.cavalryChargeStatus(failBounce).stage=="bounce_rout_pending")
assert(not LAB.presentCavalryFinish("Blue",{id=failBounce,marker_flipped=true,evidence="fictional marker premature"}).ok)
print("PASS cavalry blank bounce actual 5 MP loss, locked morale, passed finish and failed rout gate")
-- For printed 15, already spent 5; 12.12.2/13.1.1.1 gives 23 full
-- PGD MP, so 18 remain (not the author bounce result's 20). The example
-- in 19.9.3 is reconciled by the explicit general rounding rule.
local startRout=ad.positions[a]
local oldDistance=LAB.coords.route(startRout,ad.positions[b],grid).steps
local preferred
for _,dir in ipairs({"NW","W","NE","SW","E","SE"}) do
    local h=LAB.coords.neighbor(startRout,dir,grid)
    local distance=h and LAB.coords.route(h,ad.positions[b],grid)
    if distance and distance.ok and distance.steps>oldDistance then preferred=h;break end
end
assert(preferred)
-- One orchard (2MP) plus four brush (4MP) stays inside 15 hexes.
local routMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
    terrain=function(hex)return {terrain=hex==preferred and "Orchard" or "Brush",sub=""}end}
local rr={id=failBounce,context_reviewed=true,evidence="fictional verified ordinary remaining rout after failed bounce",
    choices={},zones={},harassment_clear=true,map=routMap}
assert(not LAB.presentCavalryBounceRout("Red",rr).ok)
local routResult=LAB.presentCavalryBounceRout("Blue",rr)
for _=1,14 do
    if routResult.ok then break end
    assert(routResult.detail and routResult.detail.options and #routResult.detail.options>0,routResult.reason)
    local choices={}
    for j=2,#routResult.detail.path do choices[#choices+1]=routResult.detail.path[j] end
    local chosen=routResult.detail.options[1].next_hex
    for _,option in ipairs(routResult.detail.options) do if option.next_hex==preferred then chosen=preferred end end
    choices[#choices+1]=chosen;rr.choices=choices
    routResult=LAB.presentCavalryBounceRout("Blue",rr)
end
assert(routResult.ok,routResult.reason)
assert(routResult.result.full_allowance.allowance==23 and routResult.result.bounce_spent==5 and routResult.result.budget==18
    and routResult.result.author_rout_mp==20 and routResult.result.path.total_cost==18)
assert(ad.positions[a]==startRout and ad.ruleUnits[a].state=="good")
confirm("Blue",routResult)
assert(ad.positions[a]==routResult.result.path.final_hex and ad.ruleUnits[a].state=="pgd" and ad.ruleUnits[a].formation=="pgd")
assert(ad.ruleUnits[a].remaining_mp==0 and ad.ruleUnits[a].facing.all_around and ad.ruleUnits[a].strength==3)
assert(LAB.cavalryChargeStatus(failBounce).stage=="finish" and LAB.presentCavalryBounceRout("Blue",rr).duplicate)
assert(p:undoLast().ok and ad.positions[a]==startRout and LAB.cavalryChargeStatus(failBounce).stage=="bounce_rout_pending")
confirm("Blue",routResult)
local routFinish=LAB.presentCavalryFinish("Blue",{id=failBounce,marker_flipped=true,evidence="fictional confirmed exhausted rider marker"})
assert(routFinish.ok and routFinish.result.formation_basis=="confirmed_original_charge",routFinish.reason);confirm("Blue",routFinish)
assert(LAB.cavalryChargeStatus(failBounce).stage=="complete" and ad.ruleUnits[a].state=="pgd" and ad.ruleUnits[a].readiness=="exhausted")
print("PASS failed bounce PGD remaining 18 MP from verified 23-minus-5, no author source change, physical movement and undo")
local nonIntegral="bounce-printed11-fail"
local nonIntegralM=bounceBattle(nonIntegral,11,11)
assert(nonIntegralM.result.rout_pending and nonIntegralM.result.rounded_bounce_mp==4 and nonIntegralM.result.author_bounce_mp==3)
local from=ad.positions[a]
local preferredClear
local old=LAB.coords.route(from,ad.positions[b],grid).steps
for _,dir in ipairs({"NW","W","NE","SW","E","SE"}) do
    local h=LAB.coords.neighbor(from,dir,grid)
    local d=h and LAB.coords.route(h,ad.positions[b],grid)
    if d and d.ok and d.steps>old then preferredClear=h;break end
end
assert(preferredClear)
local shortMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
    terrain=function(hex)return {terrain=hex==preferredClear and "Clear" or "Brush",sub=""}end}
local nr={id=nonIntegral,context_reviewed=true,evidence="fictional 11/3 rounded and 17 minus 4",choices={},zones={},harassment_clear=true,map=shortMap}
local n=LAB.presentCavalryBounceRout("Blue",nr)
for _=1,16 do
    if n.ok then break end
    assert(n.detail and n.detail.options and #n.detail.options>0,n.reason)
    local choices={};for j=2,#n.detail.path do choices[#choices+1]=n.detail.path[j] end
    local chosen=n.detail.options[1].next_hex
    for _,option in ipairs(n.detail.options) do if option.next_hex==preferredClear then chosen=preferredClear end end
    choices[#choices+1]=chosen;nr.choices=choices
    n=LAB.presentCavalryBounceRout("Blue",nr)
end
assert(n.ok,n.reason)
assert(n.result.full_allowance.allowance==17 and n.result.bounce_spent==4 and n.result.budget==13 and n.result.path.total_cost==13)
confirm("Blue",n)
assert(ad.ruleUnits[a].state=="pgd" and ad.positions[a]==n.result.path.final_hex)
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=nonIntegral,marker_flipped=true,evidence="fictional marker"}))
assert(LAB.cavalryChargeStatus(nonIntegral).stage=="complete")
local roundedPass="bounce-printed14-pass"
local rp=bounceBattle(roundedPass,66,14)
assert(rp.result.passed and rp.result.rounded_bounce_mp==5 and rp.result.author_bounce_mp==4)
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=roundedPass,marker_flipped=true,evidence="fictional marker"}))
assert(LAB.cavalryChargeStatus(roundedPass).stage=="complete")
print("PASS 13.1.1.1 rounding printed 11 -> 4 / PGD remaining 13; printed 14 -> 5 and passed morale")
-- 13.2.6: real PGD uses remaining allowance to verified non-open cover
-- at least 15 hexes from every enemy, not an arbitrary early stop.
local coverId="bounce-rout-cover"
bounceBattle(coverId,11)
local coverMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
    terrain=function(hex)
        local d=LAB.coords.route(hex,ad.positions[b],grid)
        return {terrain=d.ok and d.steps>=16 and "Orchard" or "Clear",sub=""}
    end}
local cov={id=coverId,context_reviewed=true,evidence="fictional verified cover outside 15",choices={},zones={},harassment_clear=true,map=coverMap}
local coverResult=LAB.presentCavalryBounceRout("Blue",cov)
for _=1,24 do
    if coverResult.ok then break end
    assert(coverResult.detail and coverResult.detail.options and #coverResult.detail.options>0,coverResult.reason)
    local choices={};for j=2,#coverResult.detail.path do choices[#choices+1]=coverResult.detail.path[j] end
    choices[#choices+1]=coverResult.detail.options[1].next_hex;cov.choices=choices
    coverResult=LAB.presentCavalryBounceRout("Blue",cov)
end
assert(coverResult.ok and coverResult.result.cover_reached and coverResult.result.path.remaining_mp>0,coverResult.reason)
confirm("Blue",coverResult)
assert(ad.positions[a]==coverResult.result.path.final_hex and LAB.coords.route(ad.positions[a],ad.positions[b],grid).steps>=15)
assert(ad.ruleUnits[a].formation=="pgd" and LAB.cavalryChargeStatus(coverId).stage=="finish")
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=coverId,marker_flipped=true,evidence="fictional marker after cover"}))
local exitId="bounce-rout-offboard"
bounceBattle(exitId,11)
local edgeHex=ad.positions[a]
-- Synthetic map edge at the verified end of the preceding bounce; all
-- neighbours lie outside this small test map. Physical offboard is still
-- verified separately against the adapter's calibrated grid.
local edgeMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=function(h)return h==edgeHex end,
    crossing=retreatMap.crossing,terrain=retreatMap.terrain}
local off={id=exitId,context_reviewed=true,evidence="fictional map boundary",choices={},zones={},harassment_clear=true,map=edgeMap}
local exited=LAB.presentCavalryBounceRout("Blue",off)
assert(exited.ok and exited.result.eliminated_guid==a and exited.result.path.ended=="off_map",exited.reason)
confirm("Blue",exited)
assert(ad.ruleUnits[a].strength==0 and ad.positions[a]==edgeHex and LAB.cavalryChargeStatus(exitId).stage=="bounce_removal")
assert(not LAB.presentCavalryFinish("Blue",{id=exitId,marker_flipped=false,evidence="fictional premature finish"}).ok)
assert(not LAB.presentElimination("Blue",a).ok)
objects[a].position={x=-100000,z=-100000,y=1}
confirm("Blue",LAB.presentElimination("Blue",a))
assert(LAB.cavalryChargeStatus(exitId).stage=="finish" and ad.positions[a]==nil)
assert(not LAB.presentCavalryFinish("Blue",{id=exitId,marker_flipped=true,evidence="fictional marker on removed rider"}).ok)
confirm("Blue",LAB.presentCavalryFinish("Blue",{id=exitId,marker_flipped=false,evidence="fictional confirmed offboard removal"}))
assert(LAB.cavalryChargeStatus(exitId).stage=="complete" and not ad.ruleUnits[b].charge_targeted)
print("PASS failed bounce special 15-hex cover and offboard elimination with physical removal")
objects[a].position=world(h0);objects[b].position=world(h2)
win("ordinary-defender-no-legal-retreat",false,5,false,true)
print("PASS surrounded losing target no legal retreat, physical surrender removal, advance without pursuing removed target")
bounceBattle("bounce-before-morale-offboard",11,15,true)
print("PASS bounce offboard before morale requires removal and no morale or readiness reroll")

-- Actual AS/DS matrix cells with fictional strong/weak cavalry. The losing
-- counter must physically leave the calibrated table before advancing or finish.
local function surrenderBattle(code)
    local id="charge-surrender-"..code
    objects[a].position=world(h0);objects[b].position=world(h2)
    ad,p=install(false,code=="AS" and 6 or 200)
    start(id)
    confirm("Red",LAB.presentCavalryResist("Red",{id=id,choice="resist_roll",dice=66,defensive_die=3,
        context_reviewed=true,evidence="fictional resistance",modifiers={}}))
    local noLoss
    for t=1,6 do for n=1,6 do
        local die=t*10+n
        local r=LAB.fire.resolve({firepower=24,defense=8,dice=die,table=combat})
        if r.effects and r.effects.losses==0 then noLoss=die end
    end end
    assert(noLoss)
    local shot=LAB.presentCavalryDefensiveFire("Red",{id=id,fire=true,defender_front_verified=true,dice=noLoss,
        context_reviewed=true,evidence="fictional frontal zero-loss fire",additional_dice_shift=0,map=map})
    assert(shot.ok and shot.result.losses==0,shot.reason);confirm("Red",shot)
    local hit=LAB.presentCavalryMelee("Blue",{id=id,dice=code=="AS" and 11 or 66,context_reviewed=true,
        evidence="fictional verified surrender cell",target_direction="front",time_of_day="day",leader_modifier=0})
    assert(hit.ok and hit.result.code==code,hit.reason or hit.result.code)
    confirm("Blue",hit)
    local loser=code=="AS" and a or b
    local loserSide=code=="AS" and "Blue" or "Red"
    local otherSide=code=="AS" and "Red" or "Blue"
    local req={id=id,context_reviewed=true,evidence="fictional surrender",choices={},zones={},harassment_clear=true}
    assert(not LAB.presentCavalryOutcome(otherSide,req).ok)
    confirm(loserSide,LAB.presentCavalryOutcome(loserSide,req))
    assert(ad.ruleUnits[loser].strength==0 and ad.positions[loser] and LAB.cavalryChargeStatus(id).stage=="surrender_removal")
    local finish={id=id,marker_flipped=code=="DS",evidence="fictional actual closeout"}
    assert(not LAB.presentCavalryFinish("Blue",finish).ok)
    assert(not LAB.presentElimination(loserSide,loser).ok)
    local original=ad.positions[loser]
    objects[loser].position={x=-100000,z=-100000,y=1}
    assert(not LAB.presentElimination(otherSide,loser).ok)
    local removal=LAB.presentElimination(loserSide,loser)
    confirm(loserSide,removal)
    assert(ad.ruleUnits[loser].removed and ad.positions[loser]==nil)
    assert(p:undoLast().ok and ad.positions[loser]==original and LAB.cavalryChargeStatus(id).stage=="surrender_removal")
    objects[loser].position={x=-100000,z=-100000,y=1}
    confirm(loserSide,removal)
    if code=="DS" then
        assert(LAB.cavalryChargeStatus(id).stage=="advance")
        local advance={id=id,context_reviewed=true,evidence="fictional empty former target",zones={},charge_zone_clear=true,map=retreatMap}
        confirm("Blue",LAB.presentCavalryAdvance("Blue",advance))
        assert(ad.positions[a]==h2 and ad.ruleUnits[a].state=="disorder" and LAB.cavalryChargeStatus(id).stage=="regroup")
        confirm("Blue",LAB.presentCavalryRegroup("Blue",{id=id,context_reviewed=true,evidence="fictional declined regroup",zones={},charge_zone_clear=true,path={},map=retreatMap}))
    end
    assert(LAB.cavalryChargeStatus(id).stage=="finish")
    local bad={id=id,marker_flipped=not finish.marker_flipped,evidence=finish.evidence}
    assert(not LAB.presentCavalryFinish("Blue",bad).ok)
    confirm("Blue",LAB.presentCavalryFinish("Blue",finish))
    assert(LAB.cavalryChargeStatus(id).stage=="complete" and not ad.ruleUnits[b].charge_targeted)
    assert(LAB.presentCavalryFinish("Blue",finish).duplicate)
    if code=="DS" then assert(ad.ruleUnits[a].readiness=="exhausted" and ad.ruleUnits[a].charge_flipped)
    else assert(ad.ruleUnits[a].removed and not ad.ruleUnits[a].charge_flipped and not ad.ruleUnits[a].charge_active) end
    assert(p:undoLast().ok and LAB.cavalryChargeStatus(id).stage=="finish")
end
surrenderBattle("AS")
surrenderBattle("DS")
print("PASS cavalry AS/DS actual table, own-side physical elimination, undo, DS no pursuit, survivor-only readiness")
-- AR/DR from the actual near-combat matrix. The rider's printed 14 MP
-- is 21 while PGD; 1 clear + five verified brush hexes consume it before
-- the 15-hex cover rule. Infantry 4 printed MP instead consumes 6 clear.
local function chargeRoutBattle(code)
    local id="charge-rout-"..code
    local attack=code=="AR"
    objects[a].position=world(h0);objects[b].position=world(h2)
    ad,p=install(not attack,attack and 20 or 200)
    start(id)
    confirm("Red",LAB.presentCavalryResist("Red",{id=id,choice="resist_roll",dice=66,defensive_die=3,
        context_reviewed=true,evidence="fictional resistance",modifiers={}}))
    local noLoss
    for t=1,6 do for n=1,6 do
        local die=t*10+n
        local r=LAB.fire.resolve({firepower=24,defense=8,dice=die,table=combat})
        if r.effects and r.effects.losses==0 then noLoss=die end
    end end
    assert(noLoss)
    confirm("Red",LAB.presentCavalryDefensiveFire("Red",{id=id,fire=true,defender_front_verified=true,dice=noLoss,
        context_reviewed=true,evidence="fictional frontal zero-loss fire",additional_dice_shift=0,map=map}))
    local hit=LAB.presentCavalryMelee("Blue",{id=id,dice=attack and 11 or 55,context_reviewed=true,
        evidence="fictional real rout cell",target_direction="front",time_of_day="day",leader_modifier=0})
    assert(hit.ok and hit.result.code==code,hit.reason or hit.result.code);confirm("Blue",hit)
    local retreat=retreatMap
    if attack then
        retreat={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
            terrain=function(hex)return {terrain=hex==h0 and "Clear" or "Brush",sub=""}end}
    end
    local loser=attack and a or b;local player=attack and "Blue" or "Red"
    local rs={id=id,context_reviewed=true,evidence="fictional verified ordinary rout",choices={},harassment_clear=true,
        zones=attack and {{guid=b,hex=h1}} or {{guid=a,hex=h2}},map=retreat}
    assert(not LAB.presentCavalryOutcome(attack and "Red" or "Blue",rs).ok)
    local route=LAB.presentCavalryOutcome(player,rs)
    for _=1,16 do
        if route.ok then break end
        assert(route.detail and route.detail.options and #route.detail.options>0,route.reason)
        local choices={}
        for i=2,#route.detail.path do choices[#choices+1]=route.detail.path[i] end
        local current=route.detail.path[#route.detail.path]
        local preferred=attack and (#choices==0 and h0 or LAB.coords.neighbor(current,"NW",grid)) or LAB.coords.neighbor(current,"SE",grid)
        local chosen=route.detail.options[1].next_hex
        for _,option in ipairs(route.detail.options) do if option.next_hex==preferred then chosen=preferred end end
        choices[#choices+1]=chosen;rs.choices=choices;route=LAB.presentCavalryOutcome(player,rs)
    end
    assert(route.ok,route.reason)
    local budget=attack and 21 or 6
    assert(route.result.path.allowance.allowance==budget and route.result.path.total_cost==budget and route.result.path.retreat_loss==1)
    confirm(player,route)
    assert(ad.positions[loser]==route.result.path.final_hex and ad.ruleUnits[loser].state=="pgd" and ad.ruleUnits[loser].formation=="pgd")
    assert(ad.ruleUnits[loser].facing.all_around and ad.ruleUnits[loser].remaining_mp==0 and ad.ruleUnits[loser].strength==4)
    assert(p:undoLast().ok and ad.ruleUnits[loser].state=="good")
    confirm(player,route)
    if attack then
        assert(LAB.cavalryChargeStatus(id).stage=="finish")
    else
        assert(route.result.path.path[2]==h3 and LAB.cavalryChargeStatus(id).stage=="advance")
        confirm("Blue",LAB.presentCavalryAdvance("Blue",{id=id,context_reviewed=true,evidence="fictional cleared former target",zones={},charge_zone_clear=true,map=retreatMap}))
        local zones={{guid=c,hex=h3}}
        confirm("Blue",LAB.presentCavalryRecall("Blue",{id=id,context_reviewed=true,evidence="fictional failed-to-recall decision",zones=zones,charge_zone_clear=true,attempt_recall=false,map=retreatMap}))
        local pursuit=LAB.presentCavalryPursuit("Blue",{id=id,context_reviewed=true,evidence="fictional PGD path and stop in cavalry ZOI",zones=zones,charge_zone_clear=true,map=retreatMap})
        assert(pursuit.ok and pursuit.result.rules.trace.retreat_kind=="pgd" and pursuit.result.losses==2,pursuit.reason);confirm("Blue",pursuit)
        assert(ad.positions[a]==h3 and ad.ruleUnits[b].strength==2 and ad.ruleUnits[b].state=="pgd")
        confirm("Blue",LAB.presentCavalryRegroup("Blue",{id=id,context_reviewed=true,evidence="fictional declined regroup",zones=zones,charge_zone_clear=true,path={},map=retreatMap}))
    end
    local fin=LAB.presentCavalryFinish("Blue",{id=id,marker_flipped=true,evidence="fictional confirmed flipped marker"})
    assert(fin.ok,fin.reason)
    if attack then assert(fin.result.formation_basis=="confirmed_original_charge") end
    confirm("Blue",fin)
    assert(LAB.cavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[a].readiness=="exhausted")
    if attack then assert(ad.ruleUnits[a].formation=="pgd" and ad.ruleUnits[a].state=="pgd") end
end
chargeRoutBattle("AR")
chargeRoutBattle("DR")
print("PASS cavalry AR/DR actual PGD full printed movement, verified retreat damage, defender PGD pursuit and attacker readiness")
objects[a].position=world(h0);objects[b].position=world(h2)
ad,p=install()
local badId="charge-failed-resist";start(badId)
req.id=badId;req.dice=11
local failed=LAB.presentCavalryResist("Red",req)
assert(failed.ok and not failed.result.resistance.passed)
assert(labPanelClick("Red",failed.action_id.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].state=="disorder" and LAB.cavalryChargeStatus(badId).stage=="defensive_fire")
print("PASS cavalry author module declaration, real forward grid path and cost, no bypass, defender choice/resist, persistence and explicit next stage")

-- 19.16 genuine multi-counter grand charge using an actual drawn command
-- chit, title roster officer, fixed facing and simultaneous entity steps.
local function grandFixture(id,slope,barrier,failResistance,finishCode)
    local x,y,l,e="grand-rider-a","grand-rider-b","grand-leader","grand-enemy"
    local startA="012.012"
    local startB=LAB.coords.neighbor(startA,barrier=="square-blocked" and "W" or (barrier=="bypass-contact" or barrier=="bypass-no-route") and "NW" or "E",grid)
    if finishCode=="sharedStack" then startB=startA end
    local dir="SE"
    local function lane(start,n)
        local hex=start
        for i=1,n do hex=LAB.coords.neighbor(hex,dir,grid) end
        return hex
    end
    local enemyHex=finishCode=="no-contact" and lane(startB,12) or (barrier=="bypass-contact" or barrier=="bypass-no-route" or barrier=="square-blocked") and lane(startA,1) or barrier=="anchor-church" and lane(startB,10) or barrier and lane(startA,barrier=="forest" and 6 or 10) or lane(startB,8)
    local function cv(guid,hex)
        local v=rider();v.id=guid;v.hex=hex;v.cavalry_class="heavy";v.printed_movement=12
        v.facing={front={"SE","NE"}}
        if finishCode=="AS" then v.printed_melee=1 elseif finishCode=="DS" then v.printed_melee=200
        elseif finishCode=="AD2" then v.printed_melee=5 elseif finishCode=="AR" then v.printed_melee=2 end
        if finishCode=="firezero" and guid==y then v.strength=1;v.points=1;v.base=1 end
        return v
    end
    local ux,uy=cv(x,startA),cv(y,startB)
    local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
    local ue=target();ue.id=e;ue.hex=enemyHex;ue.facing={front={"E","NE"},rear={"W","SW"},flank={"NW","SE"}}
    if barrier=="square-blocked" then ue.formation="square";ue.facing={all_around=true} end
    if barrier=="anchor-church" then ue.facing={front={"NW","NE"},rear={"SE","SW"},flank={"E","W"}} end
    if not barrier and not slope then ue.morale=21 end -- -24 shifts 66 to 26; a 21 target passes.
    if finishCode=="counter" or finishCode=="counter-fail" then
        ue=rider();ue.hex=enemyHex;ue.id=e;ue.side="RU";ue.morale=22
        if finishCode=="counter-fail" then uy.printed_melee=200 end
        ue.facing={front={"NW","NE"},rear={"SE","SW"},flank={"E","W"}}
    end
    if finishCode and finishCode:match("^shared") then
        enemyHex=lane(startA,8);ue.hex=enemyHex
        for _,u in ipairs({ux,uy,ue}) do u.facing={front={"SE","SW"},rear={"NW","NE"},flank={"E","W"}} end
        ux.printed_melee=200;uy.printed_melee=100
        if finishCode=="shared-AS" or finishCode=="shared-AR" then ux.printed_melee=1;uy.printed_melee=1 end
        if finishCode=="sharedDisplace" then
            for _,u in ipairs({ux,uy}) do u.strength=10;u.points=10;u.base=10 end
        end
        if finishCode=="sharedFront" then
            ue.facing={front={"NW","NE"},rear={"SE","SW"},flank={"W","E"}}
            ux.strength=1;ux.points=1;ux.base=1
            uy.printed_melee=200
        end
        if finishCode=="shared-AD2" then ux.printed_melee=8;uy.printed_melee=8 end
    end
    local positions={[x]=startA,[y]=startB,[l]=startA,[e]=enemyHex}
    local units={[x]=ux,[y]=uy,[l]=ul,[e]=ue}
    local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local cmd=LAB.command.newState({cp={FR=1,RU=0}})
    local mu=LAB.command.createMU(cmd,{id="grand-mu",side="FR",leader={id=l,kind="leader"},
        members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
    assert(mu.ok,mu.reason)
    cmd.phase="movement";cmd.phase_index=2
    local drawn=LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"});assert(drawn.ok and not drawn.void,drawn.reason)
    local ground={terrain=function(h)return {terrain=(barrier=="square-blocked" and (h==lane(startA,2) or h==LAB.coords.neighbor(startA,"NE",grid))) and "Church" or (barrier=="bypass-no-route" and h==LAB.coords.neighbor(startB,"NE",grid)) and "Church" or barrier and barrier~="bypass-contact" and barrier~="bypass-no-route" and barrier~="square-blocked" and h==lane(barrier=="anchor-church" and startA or startB,4) and (barrier=="forest" and "Forest" or "Church") or "Clear",sub=""}end,
        crossing=function(from,to)
            if slope and from==startB and to==lane(startB,1) then return {known=true,slope=1,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0,road=0,path=0} end
            if (finishCode=="slowmomentum" and from==lane(startA,5) and to==lane(startA,6))
                or (finishCode=="no-contact" and from==startA and to==lane(startA,1)) then
                return {known=true,slope=1,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
            end
            return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
        end}
    local req={id=id,mu_id="grand-mu",leader=l,leader_stack=x,direction=dir,participants={x,y},keep_readiness={[x]=false,[y]=false},
        command_state=cmd,context_reviewed=true,evidence="fictional actual mapped officer and drawn activation",map=ground}
    assert(not LAB.presentGrandCavalryCharge("Red",req).ok)
    cmd.current_chit=nil;assert(not LAB.presentGrandCavalryCharge("Blue",req).ok);cmd.current_chit=mu.chit.id
    req.participants={x,"unknown-rider"};assert(not LAB.presentGrandCavalryCharge("Blue",req).ok);req.participants={x,y}
    req.direction="W";assert(not LAB.presentGrandCavalryCharge("Blue",req).ok);req.direction=dir
    cmd.units_moved[x]=true;assert(not LAB.presentGrandCavalryCharge("Blue",req).ok);cmd.units_moved[x]=nil
    local d=LAB.presentGrandCavalryCharge("Blue",req)
    assert(d.ok and d.result.zone_mp==12 and d.result.leader.morale_check_modifier==14 and d.result.leader.cavalry_melee_modifier==0,d.reason)
    assert(#d.result.potential_targets==(finishCode=="sharedStack" and 2 or 1) and d.result.potential_targets[1].target==e)
    assert(labPanelClick("Blue",d.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.ruleUnits[x].charge_active and ad.ruleUnits[y].charge_active and not ad.ruleUnits[e].charge_targeted)
    assert(not ad:declareMove("Blue",{id="grand-not-normal",guid=x,side="FR"}).ok)
    assert(LAB.presentGrandCavalryCharge("Blue",req).duplicate)
    local tick={id=id,sequence=1,command_state=cmd,zones={},context_reviewed=true,evidence="fictional exact fixed direction verified step",map=ground}
    assert(not LAB.presentGrandCavalryChargeStep("Red",tick).ok)
    tick.sequence=2;assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok);tick.sequence=1
    if finishCode and finishCode:match("^shared") then
        local function apply(side,a)
            assert(a.ok,a.reason)
            assert(labPanelClick(side,a.action_id.."|option:apply","labBtn1").writeback.ok)
        end
        tick.shared_contacts={[y]=e}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.shared_contacts=nil
        for seq=1,8 do
            tick.sequence=seq
            if seq==8 and finishCode~="sharedStack" then tick.shared_contacts={[y]=e} end
            apply("Blue",LAB.presentGrandCavalryChargeStep("Blue",tick))
        end
        assert(onLoad(onSave()).ok and ad.ruleUnits[x].charge_contact and ad.ruleUnits[y].charge_contact)
        local r={id=id,target=e,context_reviewed=true,evidence="two front edges",modifiers={},map=ground,dice=66,defensive_die=1}
        if finishCode=="sharedFront" then r.defensive_die=3 end
        apply("Red",LAB.presentGrandCavalryChargeResist("Red",r))
        assert(LAB.presentGrandCavalryChargeResist("Red",r).duplicate)
        r.fire=false;r.additional_dice_shift=0;r.dice=nil
        if finishCode=="sharedFront" then
            r.fire=true
            for first=1,6 do for second=1,6 do
                local die=first*10+second
                local cell=LAB.fire.resolve({firepower=24,defense=8,dice=die,table=combat})
                if cell.effects and cell.effects.losses==1 then r.dice=die end
            end end
            apply("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",r))
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_defensive_removal_pending")
            objects[x].position={x=-100000,z=-100000,y=1}
            apply("Blue",LAB.presentElimination("Blue",x))
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_melee_roll_pending")
            r.time_of_day="day";r.dice=66
            local melee=LAB.presentGrandCavalryChargeMelee("Blue",r)
            apply("Blue",melee)
            assert(melee.result.rider==y and not melee.result.contributions[x] and melee.result.code=="DR",melee.result.code)
            local out={id=id,context_reviewed=true,evidence="surviving rider",choices={},map=retreatMap}
            local actual=LAB.presentGrandCavalryChargeOutcome("Red",out)
            for _=1,16 do
                if actual.ok then break end
                assert(actual.detail and actual.detail.options,actual.reason)
                local path=actual.detail.path
                out.choices={}
                for j=2,#path do out.choices[#out.choices+1]=path[j] end
                local chosen=actual.detail.options[1].next_hex
                for _,o in ipairs(actual.detail.options) do
                    if o.next_hex==LAB.coords.neighbor(path[#path],"SE",grid) then chosen=o.next_hex end
                end
                out.choices[#out.choices+1]=chosen
                actual=LAB.presentGrandCavalryChargeOutcome("Red",out)
            end
            apply("Red",actual)
            r.zones={};r.charge_zone_clear=true;r.map=retreatMap
            apply("Blue",LAB.presentGrandCavalryChargeAdvance("Blue",r))
            apply("Blue",LAB.presentGrandCavalryChargePursuit("Blue",r))
            r.paths={[y]={}}
            apply("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",r))
            r.marker_flipped={[x]=false,[y]=true}
            apply("Blue",LAB.presentGrandCavalryChargeFinish("Blue",r))
            assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).stage=="complete")
            print("PASS shared frontal shot removes first rider, second completes contact")
            return
        end
        apply("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",r))
        r.time_of_day="day";r.dice=66
        local expectedCode=finishCode:match("^shared%-(.+)")
        r.dice=({AS=11,AR=13,AD2=11,DR=24,DD2=15,blank=11})[expectedCode] or 66
        local melee=LAB.presentGrandCavalryChargeMelee("Blue",r)
        apply("Blue",melee)
        if finishCode=="shared-AS" then
            assert(melee.result.code=="AS",melee.result.code)
            apply("Blue",LAB.presentGrandCavalryChargeOutcome("Blue",r))
            for _,guid in ipairs({y,x}) do
                assert(ad.ruleUnits[guid].strength==0 and LAB.grandCavalryChargeStatus(id).stage=="grand_surrender_removal_pending")
                objects[guid].position={x=-100000,z=-100000,y=1}
                apply("Blue",LAB.presentElimination("Blue",guid))
                assert(onLoad(onSave()).ok)
            end
            r.paths={};r.zones={};r.charge_zone_clear=true
            apply("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",r))
            r.marker_flipped={[x]=false,[y]=false}
            apply("Blue",LAB.presentGrandCavalryChargeFinish("Blue",r))
            assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and not ad.ruleUnits[e].charge_targeted)
            print("PASS shared attack surrender requires both physical removals")
            return
        end
        if expectedCode then
            assert(melee.result.code==expectedCode,melee.result.code.." expected "..expectedCode.." "..melee.result.odds.column)
            local attack=expectedCode:sub(1,1)=="A" or expectedCode=="blank"
            local owner=attack and "Blue" or "Red"
            local out={id=id,context_reviewed=true,evidence="actual shared paths",choices={},map=retreatMap}
            if attack then out.rider_choices={[y]={}} end
            local blank=expectedCode=="blank"
            for _,unit in ipairs(blank and {x,y} or {x}) do
                if blank then out.rider=unit;out.choices={};out.rider_choices=nil end
                local actual=LAB.presentGrandCavalryChargeOutcome(owner,out)
                for _=1,50 do
                    if actual.ok then break end
                    assert(actual.detail and actual.detail.options and #actual.detail.options>0,expectedCode.." "..tostring(actual.reason))
                    local choices={}
                    for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
                    local chosen=actual.detail.options[1].next_hex
                    local dir=attack and ((actual.rider==y or out.rider==y) and "NE" or "NW") or "SE"
                    for _,option in ipairs(actual.detail.options) do
                        if option.next_hex==LAB.coords.neighbor(actual.detail.path[#actual.detail.path],dir,grid) then chosen=option.next_hex end
                    end
                    choices[#choices+1]=chosen
                    if actual.rider==y then out.rider_choices[y]=choices else out.choices=choices end
                    actual=LAB.presentGrandCavalryChargeOutcome(owner,out)
                end
                apply(owner,actual)
                assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome(owner,out).duplicate)
            end
            if blank then
                for _,unit in ipairs({x,y}) do
                    local req={id=id,rider=unit,modifiers={},context_reviewed=true,evidence="joint bounce",dice=66}
                    assert(not LAB.presentGrandCavalryChargeBounceMorale("Red",req).ok)
                    apply("Blue",LAB.presentGrandCavalryChargeBounceMorale("Blue",req))
                    assert(ad.ruleUnits[unit].state=="disorder")
                end
            end
            r.map=retreatMap;r.zones={};r.charge_zone_clear=true
            if attack then
                assert(ad.positions[x]~=lane(startA,7) and ad.positions[y]~=lane(startB,7))
                r.paths={}
            else
                apply("Blue",LAB.presentGrandCavalryChargeAdvance("Blue",r))
                local before=ad.ruleUnits[e].strength
                local chase=LAB.presentGrandCavalryChargePursuit("Blue",r)
                apply("Blue",chase)
                assert(ad.positions[x]==chase.result.hex and ad.positions[y]==chase.result.hex)
                assert(ad.ruleUnits[e].strength==before-#chase.result.steps)
                r.paths={[x]={},[y]={}}
            end
            apply("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",r))
            r.marker_flipped={[x]=true,[y]=true}
            apply("Blue",LAB.presentGrandCavalryChargeFinish("Blue",r))
            assert(LAB.grandCavalryChargeStatus(id).stage=="complete")
            assert(ad.ruleUnits[x].readiness=="exhausted" and ad.ruleUnits[y].readiness=="exhausted")
            print("PASS shared "..expectedCode.." actual paths and readiness")
            return
        end
        assert(melee.result.code=="DS",melee.result.code)
        local values=melee.result.contributions
        assert(values[x].straight==8 and values[y].straight==(finishCode=="sharedStack" and 8 or 1) and values[x].momentum and values[y].momentum==(finishCode=="sharedStack"))
        apply("Red",LAB.presentGrandCavalryChargeOutcome("Red",r))
        objects[e].position={x=-100000,z=-100000,y=1}
        apply("Red",LAB.presentElimination("Red",e))
        r.zones={};r.charge_zone_clear=true
        local advance=LAB.presentGrandCavalryChargeAdvance("Blue",r)
        apply("Blue",advance)
        assert(ad.positions[x]==enemyHex and ad.positions[y]==(finishCode=="sharedDisplace" and lane(startB,7) or enemyHex))
        if finishCode=="sharedDisplace" then
            assert(advance.result.displaced[y].to==lane(startB,7) and ad.ruleUnits[y].state=="disorder")
        end
        assert(p:undoLast().ok and ad.positions[x]==lane(startA,7) and ad.positions[y]==lane(startB,7))
        apply("Blue",advance)
        r.paths={[x]={},[y]={}}
        apply("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",r))
        r.marker_flipped={[x]=true,[y]=true}
        apply("Blue",LAB.presentGrandCavalryChargeFinish("Blue",r))
        assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).stage=="complete")
        assert(ad.ruleUnits[x].readiness=="exhausted" and ad.ruleUnits[y].readiness=="exhausted")
        print("PASS grand shared defender, two real approaches, single melee and joint advance")
        return
    end
    if finishCode=="counter" or finishCode=="counter-fail" then
        for seq=1,12 do
            tick.sequence=seq
            if seq==4 or seq==5 and finishCode=="counter-fail" then
                local rc={id=id,enemy=e,rider=y,sequence=seq,attempt=true,dice=66,command_state=cmd,
                    map=ground,context_reviewed=true,evidence="opposing lines"}
                assert(not LAB.presentGrandCavalryReaction("Blue",rc).ok)
                rc.rider=x;assert(not LAB.presentGrandCavalryReaction("Red",rc).ok);rc.rider=y
                if finishCode=="counter-fail" then
                    rc.attempt=seq~=4;rc.dice=nil
                    if rc.attempt then rc.dice=11 end
                end
                local choice=LAB.presentGrandCavalryReaction("Red",rc)
                assert(choice.ok,choice.reason)
                assert(choice.result.passed==(finishCode=="counter"))
                assert(labPanelClick("Red",choice.action_id.."|option:apply","labBtn1").writeback.ok)
                assert(onLoad(onSave()).ok and LAB.presentGrandCavalryReaction("Red",rc).duplicate)
                rc.dice=12;assert(not LAB.presentGrandCavalryReaction("Red",rc).ok)
            end
            local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
            assert(step.ok,seq.." "..tostring(step.reason))
            assert(labPanelClick("Blue",step.action_id.."|option:apply","labBtn1").writeback.ok)
            if finishCode=="counter-fail" then
                assert(ad.positions[e]==enemyHex and ad.ruleUnits[e].state=="good")
                assert(ad.positions[y]==lane(startB,math.min(seq,7)))
            elseif seq>=5 then
                assert(ad.positions[y]==lane(startB,5) and ad.positions[e]==lane(startB,6))
                assert(ad.positions[x]==lane(startA,seq))
            end
            if seq<12 then assert(LAB.grandCavalryChargeStatus(id).stage=="grand_movement") end
        end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending")
        local r={id=id,target=e,context_reviewed=true,evidence="reaction",modifiers={}}
        local function commit(side,action)
            assert(action.ok,action.reason)
            assert(labPanelClick(side,action.action_id.."|option:apply","labBtn1").writeback.ok)
        end
        commit("Red",LAB.presentGrandCavalryChargeResist("Red",r))
        r.fire=false;r.additional_dice_shift=0
        commit("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",r))
        r.dice=66;r.time_of_day="day"
        if finishCode=="counter-fail" then
            assert(not LAB.presentGrandCavalryChargeMelee("Red",r).ok)
            local attack=LAB.presentGrandCavalryChargeMelee("Blue",r)
            commit("Blue",attack)
            assert(attack.result.code=="DS",attack.result.code)
            commit("Red",LAB.presentGrandCavalryChargeOutcome("Red",r))
            objects[e].position={x=-100000,z=-100000,y=1}
            commit("Red",LAB.presentElimination("Red",e))
            r.map=ground;r.zones={};r.charge_zone_clear=true
            commit("Blue",LAB.presentGrandCavalryChargeAdvance("Blue",r))
            r.paths={[x]={},[y]={}}
            commit("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",r))
            r.marker_flipped={[x]=true,[y]=true}
            commit("Blue",LAB.presentGrandCavalryChargeFinish("Blue",r))
            assert(LAB.grandCavalryChargeStatus(id).stage=="complete")
            print("PASS grand declined reaction, later failed check, cavalry contact without extra roll")
            return
        end
        assert(not LAB.presentGrandCavalryChargeMelee("Blue",r).ok)
        local melee=LAB.presentGrandCavalryChargeMelee("Red",r)
        commit("Red",melee)
        assert(melee.result.code=="AD2" and melee.result.rolled.result=="DD2")
        local out={id=id,context_reviewed=true,evidence="reaction retreat",choices={},map=retreatMap}
        local actual=LAB.presentGrandCavalryChargeOutcome("Blue",out)
        for _=1,4 do
            if actual.ok then break end
            assert(actual.detail and actual.detail.options,actual.reason)
            local choices={}
            for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
            local chosen=actual.detail.options[1].next_hex
            for _,o in ipairs(actual.detail.options) do
                if o.next_hex==LAB.coords.neighbor(actual.detail.path[#actual.detail.path],"NW",grid) then chosen=o.next_hex end
            end
            choices[#choices+1]=chosen;out.choices=choices
            actual=LAB.presentGrandCavalryChargeOutcome("Blue",out)
        end
        commit("Blue",actual)
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_advance_pending")
        out.zones={};out.charge_zone_clear=true
        assert(not LAB.presentGrandCavalryChargeAdvance("Blue",out).ok)
        commit("Red",LAB.presentGrandCavalryChargeAdvance("Red",out))
        assert(ad.positions[e]==lane(startB,5) and ad.ruleUnits[e].state=="disorder")
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending")
        out.paths={[x]={}}
        commit("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",out))
        out.marker_flipped={[x]=true,[y]=true}
        commit("Blue",LAB.presentGrandCavalryChargeFinish("Blue",out))
        assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).stage=="complete")
        assert(ad.ruleUnits[e].readiness=="fatigued" and not ad.ruleUnits[e].charge_active)
        print("PASS grand reaction meeting, deferred melee, actual retreat, reaction advance, readiness")
        return
    end
    if barrier=="square-blocked" then
        local rear=lane(startA,2)
        -- With a legal rear hex, overrun is mandatory; never substitute a
        -- melee result or move through a square without real opportunity fire.
        tick.map={terrain=function(h) if h==rear then return {terrain="Clear",sub=""} end return ground.terrain(h) end,crossing=ground.crossing}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and not ad.ruleUnits[x].charge_contact)
        tick.map={terrain=ground.terrain,crossing=function(from,to)
            local e=ground.crossing(from,to);if from==enemyHex and to==rear then e.road=nil end;return e
        end}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and not ad.ruleUnits[e].charge_targeted)
        tick.map=ground
        local blocked=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(blocked.ok,tostring(blocked.reason).." / "..tostring(blocked.detail))
        assert(labPanelClick("Blue",blocked.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[x]==startA and ad.ruleUnits[x].charge_contact and ad.ruleUnits[e].charge_targeted and ad.ruleUnits[e].formation=="square")
        assert(blocked.result.progress.contacts[x].square_blocked and blocked.result.progress.contacts[x].rear_hex==rear
            and blocked.result.progress.contacts[x].block_reason=="prohibited_rear_terrain")
        assert(ad.positions[y]==lane(startB,1) and blocked.result.progress.active[y] and LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
        assert(p:undoLast().ok and not ad.ruleUnits[x].charge_contact and ad.positions[y]==startB)
        local replay=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(replay.ok,replay.reason)
        assert(labPanelClick("Blue",replay.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeStep("Blue",tick).duplicate)
        print("PASS grand square contact only after proofread rear and original-front bypass blocked; other part moves; no fake overrun or combat")
        return
    end
    if barrier=="bypass-no-route" then
        local blocked=LAB.coords.neighbor(startB,"NE",grid)
        tick.map={terrain=ground.terrain,crossing=function(from,to)
            local e=ground.crossing(from,to)
            if to==blocked then e.road=nil end
            return e
        end}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.map=ground
        tick.bypass={[y]="NE"}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.bypass=nil
        local stopped=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(stopped.ok,stopped.reason)
        assert(labPanelClick("Blue",stopped.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[y]==startB and ad.positions[l]==startA and ad.ruleUnits[x].charge_contact)
        assert(stopped.result.progress.stopped[y]=="no_legal_bypass" and stopped.result.progress.remaining[y]==12)
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending")
        print("PASS no legal original-front bypass verified church, unknown edge does not cause fake stop")
        return
    end
    if barrier=="bypass-contact" then
        -- The front rider stops in contact, following rider must choose a
        -- different original front and maintain the actual officer range.
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.bypass={[y]="W"};tick.leader_to=startB
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.bypass={[y]="NE"}
        local diverted=LAB.coords.neighbor(startB,"NE",grid)
        tick.map={terrain=ground.terrain,crossing=function(from,to)
            if from==startB and to==diverted then return {known=false} end
            return ground.crossing(from,to)
        end}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.map=ground
        local step=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(step.ok,tostring(step.reason).." / "..tostring(step.detail))
        assert(labPanelClick("Blue",step.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[x]==startA and ad.ruleUnits[x].charge_contact and ad.ruleUnits[e].charge_targeted)
        assert(ad.positions[y]==diverted and ad.positions[l]==startB and ad.ruleUnits[y].facing.front[1]=="SE")
        assert(step.result.progress.bypasses[y][1].blocked_by==x and step.result.progress.remaining[y]==12-step.result.group_mp)
        assert(p:undoLast().ok and ad.positions[y]==startB and ad.positions[l]==startA and not ad.ruleUnits[x].charge_contact)
        local replay=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(replay.ok,replay.reason)
        assert(labPanelClick("Blue",replay.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeStep("Blue",tick).duplicate)
        tick.sequence=2;tick.bypass=nil;tick.leader_to=nil
        local continued=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(continued.ok,tostring(continued.reason).." / "..tostring(continued.detail))
        assert(labPanelClick("Blue",continued.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[y]==lane(diverted,1) and ad.ruleUnits[y].facing.front[1]=="SE")
        print("PASS actual grand charge bypass of contact-stopped preceding member, original front, charge MP, officer range, straight continuation, undo and save")
        return
    end
    local first=LAB.presentGrandCavalryChargeStep("Blue",tick)
    assert(first.ok,first.reason)
    assert(first.result.group_mp>=1 and first.result.progress.remaining[x]==12-first.result.group_mp
        and first.result.progress.remaining[y]==12-first.result.group_mp)
    if slope then assert(first.result.group_mp>1,"cost of the more expensive actual entered hex must apply to both") end
    assert(labPanelClick("Blue",first.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.positions[x]==lane(startA,1) and ad.positions[y]==lane(startB,1) and ad.positions[l]==ad.positions[x])
    assert(p:undoLast().ok and ad.positions[x]==startA and ad.positions[y]==startB and ad.positions[l]==startA)
    local again=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(again.ok,again.reason)
    assert(labPanelClick("Blue",again.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).sequence==2)
    assert(LAB.presentGrandCavalryChargeStep("Blue",tick).duplicate)
    if slope then return end
    if barrier=="anchor-church" then
        for i=2,10 do
            tick.sequence=i
            if i>=4 and i<10 then
                tick.leader_to=lane(startB,i-1)
                if i==4 then
                    tick.leader_to=lane(startB,i+2)
                    assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
                    tick.leader_to=lane(startB,i-1)
                    tick.map={terrain=ground.terrain,crossing=function(from,to)
                        if from==ad.positions[l] and to==tick.leader_to then return {known=false} end
                        return ground.crossing(from,to)
                    end}
                    assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
                    tick.map=ground
                end
            else tick.leader_to=nil end
            local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
            assert(step.ok,tostring(step.reason).." / "..tostring(step.detail))
            assert(labPanelClick("Blue",step.action_id.."|option:apply","labBtn1").writeback.ok)
            if i>=4 then
                assert(ad.positions[x]==lane(startA,3) and step.result.progress.stopped[x]=="prohibited_terrain")
                assert(ad.positions[y]==lane(startB,math.min(i,9)))
                assert(LAB.coords.adjacent(ad.positions[y],ad.positions[l],grid))
                if i<10 then
                    assert(ad.positions[l]==lane(startB,i-1) and step.result.leader_mp==LAB.title_movement.movementValue(LAB.table("moscowa.movement"),"Clear","leader"))
                end
                if i==4 then
                    assert(p:undoLast().ok and ad.positions[l]==lane(startA,3) and ad.positions[y]==lane(startB,3))
                    local again=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(again.ok,again.reason)
                    assert(labPanelClick("Blue",again.action_id.."|option:apply","labBtn1").writeback.ok)
                    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeStep("Blue",tick).duplicate)
                end
            end
        end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending" and ad.ruleUnits[y].charge_contact)
        local rr={id=id,target=e,dice=66,defensive_die=3,context_reviewed=true,
            evidence="fictional verified front contact",modifiers={},map=ground}
        local resistance=LAB.presentGrandCavalryChargeResist("Red",rr)
        assert(resistance.ok and resistance.result.resistance.passed,resistance.reason)
        assert(labPanelClick("Red",resistance.action_id.."|option:apply","labBtn1").writeback.ok)
        local shot={id=id,fire=true,context_reviewed=true,evidence="fictional front fire",
            additional_dice_shift=0,map=ground}
        local die
        for first=1,6 do for second=1,6 do
            local d=first*10+second
            local cell=LAB.fire.resolve({firepower=24,defense=8,dice=d,table=combat})
            if cell.effects and cell.effects.losses==1 then die=d end
        end end
        assert(die);shot.dice=die
        assert(not LAB.presentGrandCavalryChargeDefensiveFire("Blue",shot).ok)
        shot.fire=false;assert(not LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).ok);shot.fire=true
        local fire=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot)
        assert(fire.ok,fire.reason)
        assert(fire.result.losses==1 and fire.result.melee_dice_shift==-6,tostring(fire.result.losses).." / "..tostring(fire.result.firepower))
        assert(labPanelClick("Red",fire.action_id.."|option:apply","labBtn1").writeback.ok)
        if finishCode=="firezero" then
            assert(ad.ruleUnits[y].strength==0 and fire.result.eliminated_guid==y and not ad.ruleUnits[y].charge_active)
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_defensive_removal_pending")
            local fin={id=id,evidence="fictional physical marker choices",marker_flipped={[x]=true,[y]=false}}
            local regroup={id=id,context_reviewed=true,evidence="fictional survivor declines",paths={[x]={}},
                zones={},charge_zone_clear=true,map=ground}
            local melee={id=id,dice=55,context_reviewed=true,evidence="fictional no melee after zero strength",time_of_day="day"}
            assert(not LAB.presentGrandCavalryChargeMelee("Blue",melee).ok)
            assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok and not LAB.presentGrandCavalryChargeFinish("Blue",fin).ok)
            assert(not LAB.presentElimination("Blue",y).ok)
            objects[y].position={x=-100000,z=-100000,y=1}
            local removal=LAB.presentElimination("Blue",y);assert(removal.ok,removal.reason)
            assert(labPanelClick("Blue",removal.action_id.."|option:apply","labBtn1").writeback.ok)
            assert(ad.ruleUnits[y].removed and ad.positions[y]==nil and LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending")
            local r=LAB.presentGrandCavalryChargeRegroup("Blue",regroup);assert(r.ok,r.reason)
            assert(labPanelClick("Blue",r.action_id.."|option:apply","labBtn1").writeback.ok)
            local f=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(f.ok,f.reason)
            assert(labPanelClick("Blue",f.action_id.."|option:apply","labBtn1").writeback.ok)
            assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="fatigued"
                and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[y].charge_flipped)
            assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
            print("PASS actual grand defensive fire zero with physical removal and no fabricated melee")
            return
        end
        assert(ad.ruleUnits[y].strength==4 and ad.ruleUnits[e].first_fire_used and ad.ruleUnits[y].state=="good")
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).duplicate)
        assert(p:undoLast().ok and ad.ruleUnits[y].strength==5 and not ad.ruleUnits[e].first_fire_used)
        assert(labPanelClick("Red",fire.action_id.."|option:apply","labBtn1").writeback.ok)
        local melee={id=id,dice=55,context_reviewed=true,evidence="fictional actual post-fire grand melee",time_of_day="day"}
        assert(not LAB.presentGrandCavalryChargeMelee("Red",melee).ok)
        local hit=LAB.presentGrandCavalryChargeMelee("Blue",melee)
        assert(hit.ok,hit.reason)
        assert(hit.result.straight_charge_hexes==10 and hit.result.code==hit.result.rolled.result)
        assert(labPanelClick("Blue",hit.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_apply_results_pending" and ad.ruleUnits[y].strength==4)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeMelee("Blue",melee).duplicate)
        print("PASS actual frontal grand defensive fire casualty, no casualty morale, actual melee matrix, physical state, save and undo")
        print("PASS actual grand officer redistribution after original anchor blocked, clear title officer MP, adjacency, undo and reload")
        return
    end
    if barrier=="forest" then
        for i=2,6 do
            tick.sequence=i
            if i==4 then
                assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
                tick.general_facing={[y]="W"}
                assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and ad.positions[y]==lane(startB,3))
                tick.general_facing={[y]="SE"}
            end
            local step=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(step.ok,step.reason)
            assert(labPanelClick("Blue",step.action_id.."|option:apply","labBtn1").writeback.ok)
            if i>=4 then
                assert(ad.positions[y]==lane(startB,4) and ad.ruleUnits[y].formation=="general"
                    and ad.ruleUnits[y].facing.edge=="SE" and step.result.progress.stopped[y]=="generic_formation")
                assert(step.result.progress.general_entries[y].cost==7 and not ad.ruleUnits[y].charge_contact)
                if i==4 then assert(step.result.group_mp==7 and step.result.progress.remaining[x]==2 and step.result.progress.remaining[y]==2) end
            end
            tick.general_facing=nil
            if i<6 then assert(ad.positions[x]==lane(startA,i)) else
                assert(ad.positions[x]==lane(startA,5) and ad.ruleUnits[x].charge_contact)
            end
        end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending")
        return
    end
    if barrier then
        for i=2,10 do
            tick.sequence=i
            if i==4 then
                tick.map={terrain=ground.terrain,crossing=function(from,to)
                    local edge=ground.crossing(from,to)
                    if to==lane(startB,4) then edge.road=nil end
                    return edge
                end}
                assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and ad.positions[y]==lane(startB,3))
                tick.map=ground
            end
            local step=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(step.ok,step.reason)
            assert(labPanelClick("Blue",step.action_id.."|option:apply","labBtn1").writeback.ok)
            if i>=4 then
                assert(ad.positions[y]==lane(startB,3) and step.result.progress.stopped[y]=="prohibited_terrain"
                    and step.result.progress.blocked[y].terrain=="Church" and not ad.ruleUnits[y].charge_contact)
            end
            if i<10 then assert(ad.positions[x]==lane(startA,i) and LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
            else assert(ad.positions[x]==lane(startA,9) and ad.ruleUnits[x].charge_contact and ad.ruleUnits[e].charge_targeted) end
        end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending")
        return
    end
    -- A valid target in the original individual zone may never be
    -- contacted once the whole group pays a more expensive real edge.
    if finishCode=="no-contact" then
        assert(first.result.group_mp>1)
        local i=2
        while LAB.grandCavalryChargeStatus(id).stage=="grand_movement" do
            assert(i<=12)
            tick.sequence=i
            local step=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(step.ok,step.reason)
            assert(labPanelClick("Blue",step.action_id.."|option:apply","labBtn1").writeback.ok)
            i=i+1
        end
        local state=LAB.grandCavalryChargeStatus(id)
        assert(state.stage=="grand_regroup_pending" and not next(state.result.progress.contacts)
            and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[y].charge_contact
            and state.result.progress.remaining[x]==0 and state.result.progress.remaining[y]==0)
        local fin={id=id,evidence="fictional actual no-contact readiness markers",marker_flipped={[x]=true,[y]=true}}
        assert(not LAB.presentGrandCavalryChargeFinish("Blue",fin).ok)
        local regroup={id=id,context_reviewed=true,evidence="fictional both surviving components decline",
            paths={[x]={},[y]={}},zones={},charge_zone_clear=true,map=ground}
        assert(not LAB.presentGrandCavalryChargeRegroup("Red",regroup).ok)
        assert(not LAB.presentGrandCavalryChargeMelee("Blue",{id=id,dice=66,context_reviewed=true,evidence="fictional invalid no contact melee",time_of_day="day"}).ok)
        local rg=LAB.presentGrandCavalryChargeRegroup("Blue",regroup);assert(rg.ok,rg.reason)
        assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
        local endCharge=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(endCharge.ok,endCharge.reason)
        assert(labPanelClick("Blue",endCharge.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete")
        assert(ad.ruleUnits[x].readiness=="fatigued" and ad.ruleUnits[y].readiness=="fatigued"
            and ad.ruleUnits[x].charge_flipped and ad.ruleUnits[y].charge_flipped
            and not ad.ruleUnits[x].charge_active and not ad.ruleUnits[y].charge_active and not ad.ruleUnits[e].charge_targeted)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        assert(p:undoLast().ok and ad.ruleUnits[x].readiness=="ready" and LAB.grandCavalryChargeStatus(id).stage=="grand_finish_pending")
        assert(labPanelClick("Blue",endCharge.action_id.."|option:apply","labBtn1").writeback.ok)
        print("PASS actual grand no-contact movement exhaustion, both regroup choices and single level readiness with no battle dice")
        return
    end
    local limit=finishCode=="slowmomentum" and 11 or 12
    for i=2,limit do
        tick.sequence=i
        if i==2 then
            tick.map={terrain=ground.terrain,crossing=ground.crossing,exists=function(h)return h~=lane(startA,2)end}
            assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and ad.positions[x]==lane(startA,1))
            tick.map=ground
        elseif i==8 then
            tick.map={terrain=ground.terrain,crossing=function(from,to)
                if from==lane(startB,7) and to==enemyHex then return {known=false} end
                return ground.crossing(from,to)
            end}
            assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and not ad.ruleUnits[e].charge_targeted and ad.positions[y]==lane(startB,7))
            tick.map=ground
        end
        local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(step.ok,tostring(step.reason).." / "..tostring(step.detail))
        assert(labPanelClick("Blue",step.action_id.."|option:apply","labBtn1").writeback.ok)
        if i<=7 then assert(ad.positions[y]==lane(startB,i))
        else
            assert(ad.positions[y]==lane(startB,7) and ad.ruleUnits[y].charge_contact and ad.ruleUnits[e].charge_targeted)
            if i<limit then
                assert(LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
                assert(not LAB.presentGrandCavalryChargeResist("Red",{id=id,target=e,dice=66,defensive_die=6,
                    context_reviewed=true,evidence="fictional isolated target",modifiers={},map=ground}).ok)
            end
        end
        assert(ad.positions[x]==lane(startA,i) and ad.positions[l]==ad.positions[x])
    end
    local status=LAB.grandCavalryChargeStatus(id)
    assert(status.ok and status.stage=="grand_melee_pending" and status.result.progress.remaining[x]==0
        and status.result.progress.contacts[y].target==e and status.result.progress.stopped[x]=="mp_used")
    tick.sequence=13;assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
    local rr={id=id,target=e,dice=failResistance and 11 or 66,defensive_die=finishCode and 3 or 6,context_reviewed=true,
        evidence="fictional isolated target with no additional general morale modifiers",modifiers={},map=ground}
    assert(not LAB.presentGrandCavalryChargeResist("Blue",rr).ok)
    rr.target=y;assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok);rr.target=e
    rr.modifiers={{source="cavalry_type",value=-9}}
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok);rr.modifiers={}
    rr.map={terrain=ground.terrain,crossing=function()return {known=false}end}
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok);rr.map=ground
    local r=LAB.presentGrandCavalryChargeResist("Red",rr)
    assert(r.ok,r.reason)
    assert(r.result.direction=="flank" and r.result.morale.results[1].total_modifier==-24,
        tostring(r.result.direction).." / "..tostring(r.result.morale.results[1].total_modifier))
    if failResistance then
        assert(not r.result.resistance.passed and r.result.resistance.defensive_shift==0)
    else
        assert(r.result.resistance.passed and r.result.resistance.firepower_multiplier==2
            and r.result.resistance.defensive_shift==(finishCode and 0 or 2))
    end
    local expectedState=failResistance and "disorder" or "good"
    assert(onLoad(onSave()).ok)
    assert(labPanelClick("Red",r.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(id).stage=="grand_defensive_fire_pending" and ad.ruleUnits[e].state==expectedState)
    assert(LAB.presentGrandCavalryChargeResist("Red",rr).duplicate)
    local die=rr.dice;rr.dice=die==11 and 66 or 11
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok);rr.dice=die
    assert(p:undoLast().ok and LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending" and ad.ruleUnits[e].state=="good")
    assert(LAB.presentGrandCavalryChargeResist("Red",rr).duplicate)
    assert(labPanelClick("Red",r.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.ruleUnits[e].state==expectedState and ad.positions[y]==lane(startB,7)
        and ad.positions[x]==lane(startA,limit) and LAB.grandCavalryChargeStatus(id).stage=="grand_defensive_fire_pending")
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeResist("Red",rr).duplicate)
    local shot={id=id,fire=false,context_reviewed=true,evidence="fictional actual nonfrontal grand contact",
        additional_dice_shift=0,map=ground}
    assert(not LAB.presentGrandCavalryChargeDefensiveFire("Blue",shot).ok)
    shot.dice=66;assert(not LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).ok);shot.dice=nil
    local fired=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot)
    assert(fired.ok and not fired.result.fired and fired.result.losses==0,fired.reason)
    assert(labPanelClick("Red",fired.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(not ad.ruleUnits[e].first_fire_used and LAB.grandCavalryChargeStatus(id).stage=="grand_melee_roll_pending")
    local meleeDie=(finishCode=="AS" or finishCode=="AD2" or finishCode=="AR" or finishCode=="bouncepass" or finishCode=="bouncefail") and 11 or finishCode=="DS" and 66
        or finishCode=="DD2" and 15 or 55
    local melee={id=id,dice=meleeDie,context_reviewed=true,evidence="fictional actual flanking grand melee",time_of_day="day"}
    assert(not LAB.presentGrandCavalryChargeMelee("Red",melee).ok)
    local hit=LAB.presentGrandCavalryChargeMelee("Blue",melee)
    assert(hit.ok,hit.reason)
    assert(hit.result.direction=="flank" and hit.result.straight_charge_hexes==8 and hit.result.code==hit.result.rolled.result)
    local factors={}
    for _,f in ipairs(hit.result.attack.trace.factors) do factors[f.id]=true end
    if finishCode=="slowmomentum" then
        assert(not hit.result.momentum_eligible and hit.result.last_charge_costs[1]>1
            and not factors.heavy_charge_momentum and not factors.short_charge)
        print("PASS grand expensive final straight group step suppresses heavy momentum without falsely halving charge")
    else
        assert(hit.result.momentum_eligible and factors.heavy_charge_momentum)
    end
    assert(labPanelClick("Blue",hit.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(id).stage=="grand_apply_results_pending")
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeMelee("Blue",melee).duplicate)
    melee.dice=meleeDie==11 and 66 or 11;assert(not LAB.presentGrandCavalryChargeMelee("Blue",melee).ok);melee.dice=meleeDie
    assert(p:undoLast().ok and LAB.grandCavalryChargeStatus(id).stage=="grand_melee_roll_pending")
    assert(labPanelClick("Blue",hit.action_id.."|option:apply","labBtn1").writeback.ok)
    if finishCode=="AD2" or finishCode=="AR" then
        assert(hit.result.code==finishCode,hit.result.code.." expected "..finishCode)
        local out={id=id,context_reviewed=true,evidence="fictional actual attacker retreat",choices={},map=retreatMap}
        local regroup={id=id,context_reviewed=true,evidence="fictional defeated rider cannot regroup",paths={[x]={}},
            zones={},charge_zone_clear=true,map=retreatMap}
        local fin={id=id,evidence="fictional actual readiness markers",marker_flipped={[x]=true,[y]=true}}
        assert(not LAB.presentGrandCavalryChargeOutcome("Red",out).ok)
        assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
        local actual=LAB.presentGrandCavalryChargeOutcome("Blue",out)
        for _=1,24 do
            if actual.ok then break end
            assert(actual.detail and actual.detail.options and #actual.detail.options>0,actual.reason)
            local choices={}
            for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
            local chosen=actual.detail.options[1].next_hex
            for _,option in ipairs(actual.detail.options) do
                if option.next_hex==LAB.coords.neighbor(actual.detail.path[#actual.detail.path],"NW",grid) then chosen=option.next_hex end
            end
            choices[#choices+1]=chosen;out.choices=choices
            actual=LAB.presentGrandCavalryChargeOutcome("Blue",out)
        end
        assert(actual.ok,actual.reason)
        assert(actual.result.path.path[1]==lane(startB,7) and #actual.result.actual_zones==2)
        if finishCode=="AR" then
            assert(actual.result.path.allowance.allowance==18 and actual.result.rout_guid==y)
            assert(actual.result.path.remaining_mp==0 or actual.result.path.ended=="distance_15" or actual.result.path.ended=="cover_reached")
        else assert(actual.result.path.retreated_hexes==2 and actual.result.rout_guid==nil) end
        assert(labPanelClick("Blue",actual.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[y]==actual.result.path.final_hex and ad.ruleUnits[y].strength==5-actual.result.path.retreat_loss)
        assert(ad.ruleUnits[y].state==(finishCode=="AR" and "pgd" or "disorder"))
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending")
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Blue",out).duplicate)
        assert(p:undoLast().ok and ad.positions[y]==lane(startB,7) and ad.ruleUnits[y].state=="good")
        assert(labPanelClick("Blue",actual.action_id.."|option:apply","labBtn1").writeback.ok)
        regroup.paths[y]={}
        assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok);regroup.paths[y]=nil
        local rg=LAB.presentGrandCavalryChargeRegroup("Blue",regroup)
        assert(rg.ok and rg.result.decisions[y].ineligible,rg.reason)
        assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
        local f=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(f.ok,f.reason)
        assert(labPanelClick("Blue",f.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="fatigued"
            and ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[e].charge_targeted)
        if finishCode=="AR" then assert(ad.ruleUnits[y].formation=="pgd" and ad.ruleUnits[y].state=="pgd") end
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS actual grand "..finishCode.." attacker retreat, verified influence and no illegal regroup, group finish")
    end
    if finishCode=="bouncepass" or finishCode=="bouncefail" then
        assert(hit.result.code=="blank",hit.result.code)
        local coverHex=enemyHex
        for _=1,15 do coverHex=LAB.coords.neighbor(coverHex,"NW",grid) end
        local bounceMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
            crossing=retreatMap.crossing,terrain=function(hex)
                local route=LAB.coords.route(hex,enemyHex,grid)
                return {terrain=route.ok and route.steps>=15 and "Cultivated" or "Clear",sub=""}
            end}
        local out={id=id,context_reviewed=true,evidence="fictional actual blank bounce",choices={},map=bounceMap}
        local morale={id=id,context_reviewed=true,evidence="fictional actual special leader",dice=finishCode=="bouncepass" and 66 or 11,modifiers={}}
        local rout={id=id,context_reviewed=true,evidence="fictional actual failed bounce PGD",choices={},map=bounceMap}
        local regroup={id=id,context_reviewed=true,evidence="fictional bounced rider ineligible",paths={[x]={}},
            zones={},charge_zone_clear=true,map=bounceMap}
        local fin={id=id,evidence="fictional marker choices",marker_flipped={[x]=true,[y]=true}}
        assert(not LAB.presentGrandCavalryChargeBounceMorale("Blue",morale).ok)
        assert(not LAB.presentGrandCavalryChargeOutcome("Red",out).ok)
        local function resolveChoices(present,req)
            local actual=present("Blue",req)
            for _=1,28 do
                if actual.ok then return actual end
                assert(actual.detail and actual.detail.options and #actual.detail.options>0,tostring(actual.reason).." / "..tostring(actual.detail and actual.detail.final_hex).." / "..tostring(actual.detail and actual.detail.ended).." / cover "..tostring(coverHex).." / "..table.concat(actual.detail and actual.detail.path or {},","))
                local choices={}
                for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
                local chosen=actual.detail.options[1].next_hex
                for _,option in ipairs(actual.detail.options) do
                    if option.next_hex==LAB.coords.neighbor(actual.detail.path[#actual.detail.path],"NW",grid) then chosen=option.next_hex end
                end
                choices[#choices+1]=chosen;req.choices=choices
                actual=present("Blue",req)
            end
            return actual
        end
        local bounced=resolveChoices(LAB.presentGrandCavalryChargeOutcome,out)
        assert(bounced.ok and bounced.result.budget==4 and bounced.result.path.total_cost==4,bounced.reason)
        assert(labPanelClick("Blue",bounced.action_id.."|option:apply","labBtn1").writeback.ok)
        local bounceHex=ad.positions[y];assert(bounceHex==bounced.result.path.final_hex and ad.ruleUnits[y].state=="good")
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_bounce_morale_pending")
        assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Blue",out).duplicate)
        assert(not LAB.presentGrandCavalryChargeBounceMorale("Red",morale).ok)
        local check=LAB.presentGrandCavalryChargeBounceMorale("Blue",morale)
        assert(check.ok and check.result.leader_modifier==14 and check.result.checked.results[1].total_modifier==14,check.reason)
        assert(check.result.passed==(finishCode=="bouncepass"))
        assert(labPanelClick("Blue",check.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeBounceMorale("Blue",morale).duplicate)
        if finishCode=="bouncefail" then
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_bounce_rout_pending" and not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
            local pgd=resolveChoices(LAB.presentGrandCavalryChargeBounceRout,rout)
            assert(pgd.ok,pgd.reason)
            assert(pgd.result.budget==14 and pgd.result.bounce_spent==4 and pgd.result.full_allowance.allowance==18)
            assert(labPanelClick("Blue",pgd.action_id.."|option:apply","labBtn1").writeback.ok)
            assert(ad.ruleUnits[y].state=="pgd" and ad.ruleUnits[y].formation=="pgd" and ad.positions[y]==pgd.result.path.final_hex)
            assert(p:undoLast().ok and ad.positions[y]==bounceHex and ad.ruleUnits[y].state=="good")
            assert(labPanelClick("Blue",pgd.action_id.."|option:apply","labBtn1").writeback.ok)
        else assert(ad.ruleUnits[y].state=="disorder" and not LAB.presentGrandCavalryChargeBounceRout("Blue",rout).ok) end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending")
        regroup.paths[y]={};assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok);regroup.paths[y]=nil
        local rg=LAB.presentGrandCavalryChargeRegroup("Blue",regroup);assert(rg.ok and rg.result.decisions[y].ineligible,rg.reason)
        assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
        local f=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(f.ok,f.reason)
        assert(labPanelClick("Blue",f.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="fatigued"
            and ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[e].charge_targeted)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS actual grand blank "..finishCode.." 4MP bounce, special officer morale, lawful PGD and no regroup")
    end
    if finishCode=="DD2" or finishCode=="DR" then
        assert(hit.result.code==finishCode,hit.result.code.." expected "..finishCode)
        local out={id=id,context_reviewed=true,evidence="fictional actual defender retreat",choices={},map=retreatMap}
        local advance={id=id,context_reviewed=true,evidence="fictional actual vacated target",zones={},charge_zone_clear=true,map=retreatMap}
        local pursuit={id=id,context_reviewed=true,evidence="fictional mandatory pursuit",zones={},charge_zone_clear=true,map=retreatMap}
        local regroup={id=id,context_reviewed=true,evidence="fictional both riders decline",paths={[x]={},[y]={}},
            zones={},charge_zone_clear=true,map=retreatMap}
        local fin={id=id,evidence="fictional readiness markers",marker_flipped={[x]=true,[y]=true}}
        assert(not LAB.presentGrandCavalryChargeOutcome("Blue",out).ok)
        assert(not LAB.presentGrandCavalryChargeAdvance("Blue",advance).ok)
        local actual=LAB.presentGrandCavalryChargeOutcome("Red",out)
        for _=1,16 do
            if actual.ok then break end
            assert(actual.detail and actual.detail.options and #actual.detail.options>0,actual.reason)
            local choices={}
            for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
            local chosen=actual.detail.options[1].next_hex
            local preferred=finishCode=="DR" and {"NE","SE"} or {"SE","NE"}
            for j=#preferred,1,-1 do
                for _,option in ipairs(actual.detail.options) do
                    if option.next_hex==LAB.coords.neighbor(actual.detail.path[#actual.detail.path],preferred[j],grid) then chosen=option.next_hex end
                end
            end
            choices[#choices+1]=chosen;out.choices=choices
            actual=LAB.presentGrandCavalryChargeOutcome("Red",out)
        end
        assert(actual.ok,actual.reason)
        assert(actual.result.path.path[1]==enemyHex and #actual.result.actual_zones==4 and actual.result.path.retreat_loss>=1)
        if finishCode=="DR" then assert(actual.result.rout_guid==e and actual.result.path.allowance.allowance==6)
        else assert(actual.result.path.retreated_hexes==2 and not actual.result.rout_guid) end
        assert(labPanelClick("Red",actual.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[e]==actual.result.path.final_hex and ad.ruleUnits[e].state==(finishCode=="DR" and "pgd" or "disorder"))
        local strength=ad.ruleUnits[e].strength
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_advance_pending")
        assert(not LAB.presentGrandCavalryChargePursuit("Blue",pursuit).ok)
        assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Red",out).duplicate)
        local entered=LAB.presentGrandCavalryChargeAdvance("Blue",advance);assert(entered.ok,entered.reason)
        assert(labPanelClick("Blue",entered.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[y]==enemyHex and ad.ruleUnits[y].state=="disorder")
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_pursuit_pending")
        assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
        pursuit.attempt_recall=true;assert(not LAB.presentGrandCavalryChargePursuit("Blue",pursuit).ok);pursuit.attempt_recall=nil
        assert(not LAB.presentGrandCavalryChargePursuit("Red",pursuit).ok)
        local chased=LAB.presentGrandCavalryChargePursuit("Blue",pursuit)
        assert(chased.ok,tostring(chased.reason).." / "..table.concat(actual.result.path.path,","))
        assert(chased.result.recall=="prohibited_19_16_12" and #chased.result.steps==(finishCode=="DD2" and 1 or 3))
        assert(chased.result.losses==#chased.result.steps and not chased.result.eliminated_guid)
        assert(labPanelClick("Blue",chased.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[y]==chased.result.hex and ad.ruleUnits[e].strength==strength-chased.result.losses)
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending")
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargePursuit("Blue",pursuit).duplicate)
        assert(p:undoLast().ok and ad.positions[y]==enemyHex and ad.ruleUnits[e].strength==strength)
        assert(labPanelClick("Blue",chased.action_id.."|option:apply","labBtn1").writeback.ok)
        local rg=LAB.presentGrandCavalryChargeRegroup("Blue",regroup);assert(rg.ok,rg.reason)
        assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
        local f=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(f.ok,f.reason)
        assert(labPanelClick("Blue",f.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="fatigued"
            and ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[e].charge_targeted)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS actual grand "..finishCode.." defender retreat, vacancy, mandatory pursuit, no recall and group finish")
    end
    if finishCode=="AS" or finishCode=="DS" then
        assert(hit.result.code==finishCode,hit.result.code.." expected "..finishCode)
        local loser=finishCode=="AS" and y or e
        local owner=finishCode=="AS" and "Blue" or "Red"
        local wrong=owner=="Blue" and "Red" or "Blue"
        local out={id=id,context_reviewed=true,evidence="fictional actual matrix surrender"}
        local advance={id=id,context_reviewed=true,evidence="fictional verified empty former target",
            zones={},charge_zone_clear=true,map=ground}
        local paths={[x]={}}
        if finishCode=="DS" then paths[y]={} end
        local regroup={id=id,context_reviewed=true,evidence="fictional each surviving rider decision",paths=paths,
            zones={},charge_zone_clear=true,map=ground}
        local markers={[x]=true,[y]=finishCode=="DS"}
        local fin={id=id,evidence="fictional physical marker choices",marker_flipped=markers}
        assert(not LAB.presentGrandCavalryChargeFinish("Blue",fin).ok)
        assert(not LAB.presentGrandCavalryChargeOutcome(wrong,out).ok)
        local applied=LAB.presentGrandCavalryChargeOutcome(owner,out)
        assert(applied.ok,applied.reason)
        assert(labPanelClick(owner,applied.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.ruleUnits[loser].strength==0 and ad.positions[loser])
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_surrender_removal_pending")
        assert(not LAB.presentGrandCavalryChargeAdvance("Blue",advance).ok and not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
        assert(not LAB.presentElimination(owner,loser).ok)
        local original=ad.positions[loser]
        objects[loser].position={x=-100000,z=-100000,y=1}
        assert(not LAB.presentElimination(wrong,loser).ok)
        local remove=LAB.presentElimination(owner,loser)
        assert(remove.ok,remove.reason)
        assert(labPanelClick(owner,remove.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.ruleUnits[loser].removed and not ad.positions[loser])
        assert(p:undoLast().ok and ad.positions[loser]==original)
        objects[loser].position={x=-100000,z=-100000,y=1}
        assert(labPanelClick(owner,remove.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(onLoad(onSave()).ok)
        if finishCode=="DS" then
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_advance_pending")
            assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
            local entered=LAB.presentGrandCavalryChargeAdvance("Blue",advance)
            assert(entered.ok and entered.result.pursuit=="target_removed_no_pursuit",entered.reason)
            assert(labPanelClick("Blue",entered.action_id.."|option:apply","labBtn1").writeback.ok)
            assert(ad.positions[y]==enemyHex and ad.ruleUnits[y].state=="disorder")
            assert(p:undoLast().ok and ad.positions[y]==lane(startB,7))
            assert(labPanelClick("Blue",entered.action_id.."|option:apply","labBtn1").writeback.ok)
            -- More than 5 MP cannot be spent; the only committed path
            -- is the one real adjacent forward regroup of the winner.
            local over={}
            for i=13,18 do over[#over+1]=lane(startA,i) end
            paths[x]=over;assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok);paths[x]={}
            paths[y]={lane(startB,9)}
        else
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending" and not LAB.presentGrandCavalryChargeAdvance("Blue",advance).ok)
            paths[y]={};assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok);paths[y]=nil
        end
        paths[x]=nil;assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok);paths[x]={}
        local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",regroup)
        assert(regrouped.ok,regrouped.reason)
        assert(regrouped.result.decisions[x].declined and regrouped.result.decisions[x].rules.mp_spent==0)
        assert(labPanelClick("Blue",regrouped.action_id.."|option:apply","labBtn1").writeback.ok)
        if finishCode=="DS" then assert(ad.positions[y]==lane(startB,9) and regrouped.result.decisions[y].rules.mp_spent==1) end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_finish_pending")
        markers[y]=not markers[y];assert(not LAB.presentGrandCavalryChargeFinish("Blue",fin).ok);markers[y]=not markers[y]
        local ended=LAB.presentGrandCavalryChargeFinish("Blue",fin)
        assert(ended.ok,ended.reason)
        assert(labPanelClick("Blue",ended.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="fatigued"
            and ad.ruleUnits[x].charge_flipped and not ad.ruleUnits[x].charge_active)
        if finishCode=="DS" then
            assert(ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[y].charge_contact and ad.ruleUnits[y].charge_flipped)
        else
            assert(ad.ruleUnits[y].removed and not ad.ruleUnits[y].charge_flipped and not ad.ruleUnits[e].charge_targeted)
        end
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        assert(p:undoLast().ok and ad.ruleUnits[x].readiness=="ready" and LAB.grandCavalryChargeStatus(id).stage=="grand_finish_pending")
        assert(labPanelClick("Blue",ended.action_id.."|option:apply","labBtn1").writeback.ok)
        print("PASS actual grand "..finishCode.." surrender, physical removal, no fake pursuit, group regroup, readiness and save/undo")
    end
    print("PASS grand actual nonfrontal defensive no-fire and subsequent matrix roll without fabricated ordinary action")
    print("PASS grand resistance after all movement, actual contact flank, -12 grand without cavalry type, save undo and no reroll")
end
for _,code in ipairs({"blank","DD2","DR","AD2","AR"}) do grandFixture("shared-"..code,false,nil,false,"shared-"..code) end
grandFixture("shared-front",false,nil,false,"sharedFront")
grandFixture("shared-as",false,nil,false,"shared-AS")
grandFixture("shared-stack",false,nil,false,"sharedStack")
grandFixture("shared-displace",false,nil,false,"sharedDisplace")
grandFixture("shared-test",false,nil,false,"shared")
grandFixture("react-fail",false,nil,false,"counter-fail")
grandFixture("react-test",false,nil,false,"counter")
grandFixture("grand-clear-full-mp",false)
grandFixture("grand-full-mp-resist-failure",false,nil,true)
grandFixture("grand-actual-as",false,nil,false,"AS")
grandFixture("grand-actual-ds",false,nil,false,"DS")
grandFixture("grand-actual-costly-momentum",false,nil,false,"slowmomentum")
grandFixture("grand-actual-no-contact",false,nil,false,"no-contact")
grandFixture("grand-actual-attacker-flinch",false,nil,false,"AD2")
grandFixture("grand-actual-attacker-rout",false,nil,false,"AR")
grandFixture("grand-actual-defender-flinch",false,nil,false,"DD2")
grandFixture("grand-actual-defender-rout",false,nil,false,"DR")
grandFixture("grand-actual-blank-pass",false,nil,false,"bouncepass")
grandFixture("grand-actual-blank-fail",false,nil,false,"bouncefail")
grandFixture("grand-maximum-entering-cost",true)
grandFixture("grand-proofread-church-block",false,true)
grandFixture("grand-forced-general-formation",false,"forest")
grandFixture("grand-officer-redistribution",false,"anchor-church")
grandFixture("grand-defensive-fire-zero",false,"anchor-church",false,"firezero")
grandFixture("grand-bypass-actual-stopped-member",false,"bypass-contact")
grandFixture("grand-bypass-no-legal-alternate",false,"bypass-no-route")
grandFixture("grand-square-blocked-contact",false,"square-blocked")
print("PASS grand charge enters verified Forest, pays real 7 MP for entire advancing group, forces checked general facing and ends only that part")
print("PASS grand charge proofread prohibited Church without road/path stops one part; unknown road flag blocks; other part continues")
print("PASS grand charge actual drawn MU, special title leader, fixed synchronous line movement beyond five MP, actual contact stops only one part, full remaining movement, highest terrain cost, undo and save")


-- Actual mandatory square overrun: the slower original anchor spends
-- its full 12 MP through two earlier slope costs, leaving the 14-MP
-- rider exactly two real square-crossing steps. The officer remains in
-- an adjacent parallel clear lane, never in the occupied enemy hex.
local function grandSquareCrossing(decision)
    local pgd=decision=="capacity-pgd"
    if pgd then decision="disorder" end
    local overflow=pgd or decision=="capacity" or decision=="capacity-fail"
    local parallel=decision=="parallel" or decision=="parallel-fatal"
    local fatal=decision=="fatal" or decision=="parallel-fatal"
    local id="grand-square-crossing-"..decision
    local x,y,l,e="sq-rider-a","sq-rider-b","sq-leader","sq-enemy"
    local startA="012.012";local startB=LAB.coords.neighbor(startA,"NE",grid)
    local function lane(h,n) for i=1,n do h=LAB.coords.neighbor(h,"SE",grid) end return h end
    local squareHex=lane(startB,11);local rear=lane(startB,12)
    local blocked=decision=="blocked-pass" or decision=="blocked-fail"
    local alternate=LAB.coords.neighbor(lane(startB,10),"NE",grid)
    local ux,uy,ue=rider(),rider(),target()
    ux.id=x;ux.hex=startA;ux.cavalry_class="heavy";ux.printed_movement=parallel and 14 or 12
    uy.id=y;uy.hex=startB;uy.cavalry_class="light";uy.printed_movement=decision=="disorder" and 16 or decision=="zero" and 15 or 14
    if blocked then uy.printed_melee=1 end
    if fatal then uy.strength=1;uy.points=1;uy.base=1 end
    ue.id=e;ue.hex=squareHex;ue.formation="square";ue.facing={all_around=true};ue.strength=9;ue.points=9;ue.base=9
    if pgd then ue.strength=15;ue.points=15;ue.base=15 elseif overflow then ue.strength=14;ue.points=14;ue.base=14 end
    local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
    local positions={[x]=startA,[y]=startB,[l]=startA,[e]=squareHex}
    local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits={[x]=ux,[y]=uy,[l]=ul,[e]=ue},
        validateObjects=false,runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local cmd=LAB.command.newState({cp={FR=1,RU=0}})
    local mu=LAB.command.createMU(cmd,{id="square-mu",side="FR",leader={id=l,kind="leader"},
        members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
    assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
    local drawn=LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"});assert(drawn.ok,drawn.reason)
    local ground={terrain=function(h)return {terrain=blocked and (h==rear or h==alternate) and "Church" or "Clear",sub=""}end,crossing=function(from,to)
        if from==startA and to==lane(startA,1) or from==lane(startA,1) and to==lane(startA,2) then
            return {known=true,slope=1,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
        end
        return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
    end}
    local req={id=id,mu_id="square-mu",leader=l,leader_stack=x,direction="SE",participants={x,y},
        keep_readiness={[x]=false,[y]=false},command_state=cmd,context_reviewed=true,evidence="fictional real square crossing",map=ground}
    local d=LAB.presentGrandCavalryCharge("Blue",req);assert(d.ok,d.reason)
    assert(labPanelClick("Blue",d.action_id.."|option:apply","labBtn1").writeback.ok)
    local tick={id=id,sequence=1,command_state=cmd,zones={},context_reviewed=true,evidence="fictional real square lane",map=ground}
    for i=1,10 do
        tick.sequence=i
        local nextStep=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(nextStep.ok,tostring(nextStep.reason).." / "..tostring(nextStep.detail))
        assert(labPanelClick("Blue",nextStep.action_id.."|option:apply","labBtn1").writeback.ok)
    end
    local st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.result.progress.remaining[x]==(parallel and 2 or 0) and st.result.progress.remaining[y]==(decision=="disorder" and 4 or decision=="zero" and 3 or 2)
        and (not not st.result.progress.active[x])==(parallel) and st.result.progress.active[y])
    if blocked then
        tick.sequence=11
        local falseOverrun={id=id,sequence=11,rider=y,target=e,command_state=cmd,context_reviewed=true,
            evidence="fictional blocked square cannot be overrun",fire=false,map=ground}
        assert(not LAB.presentGrandCavalryChargeSquareReaction("Red",falseOverrun).ok)
        local contact=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(contact.ok,contact.reason)
        assert(labPanelClick("Blue",contact.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[y]==lane(startB,10) and ad.ruleUnits[y].charge_contact and ad.ruleUnits[e].charge_targeted)
        assert(contact.result.progress.contacts[y].square_blocked and LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending")
        local resist={id=id,target=e,dice=decision=="blocked-pass" and 66 or 11,defensive_die=3,context_reviewed=true,
            evidence="fictional actual blocked square resistance and +6",modifiers={},map=ground}
        assert(not LAB.presentGrandCavalryChargeResist("Blue",resist).ok)
        local rr=LAB.presentGrandCavalryChargeResist("Red",resist);assert(rr.ok,rr.reason)
        local pass=decision=="blocked-pass"
        assert(rr.result.automatic_square_resistance and rr.result.morale.results[1].total_modifier==-6
            and rr.result.resistance.passed==pass and rr.result.resistance.firepower_multiplier==(pass and 2 or 1)
            and rr.result.resistance.state_after=="good")
        assert(labPanelClick("Red",rr.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.ruleUnits[e].state=="good" and ad.ruleUnits[e].formation=="square")
        local shot={id=id,fire=true,context_reviewed=true,evidence="fictional square actual defensive fire",additional_dice_shift=0,map=ground}
        for a=1,6 do for b=1,6 do
            local dice=a*10+b;local v=LAB.fire.resolve({firepower=pass and 18 or 9,defense=8,dice=dice,table=combat})
            if v.effects and v.effects.losses==0 then shot.dice=dice end
        end end
        assert(shot.dice);local fire=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot)
        assert(fire.ok and fire.result.losses==0 and fire.result.firepower==(pass and 18 or 9),fire.reason)
        assert(labPanelClick("Red",fire.action_id.."|option:apply","labBtn1").writeback.ok)
        local melee={id=id,dice=11,context_reviewed=true,evidence="fictional actual square melee",time_of_day="day"}
        local hit=LAB.presentGrandCavalryChargeMelee("Blue",melee);assert(hit.ok,hit.reason)
        local factors={}
        for _,f in ipairs(hit.result.attack.trace.factors) do factors[f.id]=f.factor end
        assert(hit.result.code=="AS" and factors.target_square==1/3)
        assert(labPanelClick("Blue",hit.action_id.."|option:apply","labBtn1").writeback.ok)
        local out={id=id,context_reviewed=true,evidence="fictional actual square AS"}
        local result=LAB.presentGrandCavalryChargeOutcome("Blue",out);assert(result.ok,result.reason)
        assert(labPanelClick("Blue",result.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.ruleUnits[y].strength==0 and not LAB.presentElimination("Blue",y).ok)
        objects[y].position={x=-100000,z=-100000,y=1}
        local removal=LAB.presentElimination("Blue",y);assert(removal.ok)
        assert(labPanelClick("Blue",removal.action_id.."|option:apply","labBtn1").writeback.ok)
        local regroup={id=id,context_reviewed=true,evidence="fictional surviving rider declines",paths={[x]={}},zones={},charge_zone_clear=true,map=ground}
        local rg=LAB.presentGrandCavalryChargeRegroup("Blue",regroup);assert(rg.ok,rg.reason)
        assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
        local fin={id=id,evidence="fictional physical flags",marker_flipped={[x]=true,[y]=false}}
        local f=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(f.ok,f.reason)
        assert(labPanelClick("Blue",f.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[e].state=="good"
            and ad.ruleUnits[e].formation=="square" and not ad.ruleUnits[e].charge_targeted)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS actual grand blocked square "..decision.." automatic stand, actual fire, matrix AS and group finish")
        return
    end
    tick.sequence=11;tick.leader_to=lane(startA,11)
    assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and not ad.ruleUnits[e].charge_targeted)
    local react={id=id,sequence=11,rider=y,target=e,command_state=cmd,context_reviewed=true,
        evidence="fictional actual square defending owner",fire=(pgd or not overflow) and decision~="decline",map=ground}
    if react.fire then
        local value=LAB.title_fire_tables.grandSquareFire(LAB,ad.ruleUnits[e]);assert(value.ok and value.value==9,value.reason)
        local loss=(decision=="loss" or fatal or decision=="disorder") and 1 or 0
        for a=1,6 do for b=1,6 do
            local dice=a*10+b
            local result=LAB.fire.resolve({firepower=4.5,defense=8,dice=dice,table=combat})
            if result.effects and result.effects.losses==loss then react.dice=dice end
        end end
        assert(react.dice)
    end
    assert(not LAB.presentGrandCavalryChargeSquareReaction("Blue",react).ok)
    react.rider=x;assert(not LAB.presentGrandCavalryChargeSquareReaction("Red",react).ok);react.rider=y
    react.sequence=12;assert(not LAB.presentGrandCavalryChargeSquareReaction("Red",react).ok);react.sequence=11
    local result=LAB.presentGrandCavalryChargeSquareReaction("Red",react);assert(result.ok,result.reason)
    if react.fire then assert(result.result.power.effective_value==4.5 and result.result.losses==((decision=="loss" or fatal or decision=="disorder") and 1 or 0)) end
    assert(onLoad(onSave()).ok)
    assert(labPanelClick("Red",result.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.presentGrandCavalryChargeSquareReaction("Red",react).duplicate)
    local function flank(seq)
        local denied=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(not denied.ok and denied.reason=="parallel square opportunity pending",denied.reason)
        local spec={id=id,sequence=seq,rider=x,target=e,command_state=cmd,context_reviewed=true,
            evidence="parallel lane",parallel=true,fire=false,map=ground}
        if not fatal and seq==11 then
            spec.fire=true;spec.morale_dice=66
            for a=1,6 do for b=1,6 do
                local r=LAB.fire.resolve({firepower=4.5,defense=8,dice=a*10+b,table=combat})
                if r.effects and r.effects.losses==1 then spec.dice=a*10+b end
            end end
        end
        assert(not LAB.presentGrandCavalryChargeSquareReaction("Blue",spec).ok)
        local choice=LAB.presentGrandCavalryChargeSquareReaction("Red",spec)
        assert(choice.ok,choice.reason)
        assert(labPanelClick("Red",choice.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeSquareReaction("Red",spec).duplicate)
        if spec.fire then assert(ad.ruleUnits[x].strength==4 and choice.result.morale) end
    end
    if fatal then
        assert(result.result.eliminated_guid==y and ad.ruleUnits[y].strength==0 and ad.positions[y]==lane(startB,10))
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_square_removal_pending")
        local regroup={id=id,context_reviewed=true,evidence="fictional survivor declines",paths={[x]={}},zones={},charge_zone_clear=true,map=ground}
        local fin={id=id,evidence="fictional removed rider has no flipped marker",marker_flipped={[x]=true,[y]=false}}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok and not LAB.presentGrandCavalryChargeFinish("Blue",fin).ok)
        assert(not LAB.presentElimination("Blue",y).ok)
        objects[y].position={x=-100000,z=-100000,y=1}
        local removal=LAB.presentElimination("Blue",y);assert(removal.ok,removal.reason)
        assert(labPanelClick("Blue",removal.action_id.."|option:apply","labBtn1").writeback.ok)
        if parallel then
            assert(onLoad(onSave()).ok)
            for seq=11,12 do
                assert(LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
                tick.sequence=seq;tick.leader_to=nil
                flank(seq)
                local resume=LAB.presentGrandCavalryChargeStep("Blue",tick)
                assert(resume.ok,resume.reason)
                assert(labPanelClick("Blue",resume.action_id.."|option:apply","labBtn1").writeback.ok)
                assert(ad.positions[x]==lane(startA,seq) and ad.positions[y]==nil)
            end
        end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending" and ad.positions[y]==nil)
        assert(onLoad(onSave()).ok)
        local rg=LAB.presentGrandCavalryChargeRegroup("Blue",regroup);assert(rg.ok,rg.reason)
        assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_finish_pending")
        fin.marker_flipped[y]=true;assert(not LAB.presentGrandCavalryChargeFinish("Blue",fin).ok);fin.marker_flipped[y]=false
        local f=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(f.ok,f.reason)
        assert(labPanelClick("Blue",f.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="fatigued" and ad.ruleUnits[y].removed)
        assert(ad.positions[e]==squareHex and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[y].charge_flipped)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        assert(p:undoLast().ok and LAB.grandCavalryChargeStatus(id).stage=="grand_finish_pending")
        assert(labPanelClick("Blue",f.action_id.."|option:apply","labBtn1").writeback.ok)
        print("PASS actual grand square fatal first shot, physical removal, no fabricated entry or melee and group finish")
        return
    end
    if decision=="loss" or decision=="disorder" then
        assert(ad.ruleUnits[y].strength==4 and LAB.grandCavalryChargeStatus(id).stage=="grand_square_morale_pending")
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        local morale={id=id,sequence=11,dice=decision=="disorder" and 11 or 66,context_reviewed=true,evidence="fictional actual special officer morale",modifiers={}}
        assert(not LAB.presentGrandCavalryChargeSquareMorale("Red",morale).ok)
        local checked=LAB.presentGrandCavalryChargeSquareMorale("Blue",morale)
        assert(checked.ok and checked.result.passed==(decision~="disorder") and checked.result.leader_modifier==14,checked.reason)
        assert(labPanelClick("Blue",checked.action_id.."|option:apply","labBtn1").writeback.ok)
        if decision=="disorder" then
            assert(checked.result.remaining_before_disorder==4 and checked.result.progress.remaining[y]==2 and checked.result.disorder_crossing)
            assert(ad.ruleUnits[y].state=="disorder" and LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
            assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeSquareMorale("Blue",morale).duplicate)
            assert(p:undoLast().ok and ad.ruleUnits[y].state=="good" and LAB.grandCavalryChargeStatus(id).stage=="grand_square_morale_pending")
            assert(labPanelClick("Blue",checked.action_id.."|option:apply","labBtn1").writeback.ok)
        end
    end
    assert(ad.positions[y]==lane(startB,10) and ad.positions[e]==squareHex)
    local blockedMap={terrain=function(h)return {terrain=h==rear and "Church" or "Clear",sub=""}end,crossing=ground.crossing}
    tick.map=blockedMap
    assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and not ad.ruleUnits[y].charge_contact)
    tick.map=ground
    if parallel then flank(11) end
    if overflow then
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.capacity_dice={[y]=66}
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        local roll=decision=="capacity" and 66 or 11
        tick.capacity_dice={[y]=roll,[e]=roll}
    end
    local entered=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(entered.ok,entered.reason)
    assert(labPanelClick("Blue",entered.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ad.positions[y]==squareHex and ad.positions[e]==squareHex and ad.positions[l]~=squareHex)
    assert(not ad.ruleUnits[y].charge_contact and not ad.ruleUnits[e].charge_targeted)
    assert(entered.result.progress.square_overruns[e].first_window==result.action_id and not entered.result.progress.square_overruns[e].exited)
    if decision=="disorder" then assert(entered.result.progress.square_overruns[e].disorder_crossing and ad.ruleUnits[y].state=="disorder" and entered.result.progress.remaining[y]==1) end
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeStep("Blue",tick).duplicate)
    assert(p:undoLast().ok and ad.positions[y]==lane(startB,10) and ad.positions[e]==squareHex)
    assert(LAB.presentGrandCavalryChargeSquareReaction("Red",react).duplicate)
    assert(labPanelClick("Blue",entered.action_id.."|option:apply","labBtn1").writeback.ok)
    -- The only permitted later step is the real square exit. There is
    -- no second opportunity window for the square in this grand charge.
    if pgd then
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_capacity_rout_pending")
        local q={id=id,sequence=12,choices={},map=retreatMap,context_reviewed=true,evidence="second failed check"}
        assert(not LAB.presentGrandCavalryChargeSquareRout("Red",q).ok)
        local r=LAB.presentGrandCavalryChargeSquareRout("Blue",q)
        for i=1,28 do
            if r.ok then break end
            assert(r.detail and r.detail.options,r.reason)
            local path=r.detail.path;q.choices={}
            for j=2,#path do q.choices[#q.choices+1]=path[j] end
            local chosen=r.detail.options[1].next_hex
            for _,o in ipairs(r.detail.options) do
                if o.next_hex==LAB.coords.neighbor(path[#path],"NW",grid) then chosen=o.next_hex end
            end
            q.choices[#q.choices+1]=chosen
            r=LAB.presentGrandCavalryChargeSquareRout("Blue",q)
        end
        assert(r.ok,r.reason)
        assert(labPanelClick("Blue",r.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.ruleUnits[y].state=="pgd" and ad.positions[y]==r.result.path.final_hex and ad.positions[y]~=squareHex)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeSquareRout("Blue",q).duplicate)
        q.paths={[x]={}};q.zones={};q.charge_zone_clear=true
        local rg=LAB.presentGrandCavalryChargeRegroup("Blue",q);assert(rg.ok,rg.reason)
        assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
        q.marker_flipped={[x]=true,[y]=true}
        local done=LAB.presentGrandCavalryChargeFinish("Blue",q);assert(done.ok,done.reason)
        assert(labPanelClick("Blue",done.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete")
        print("PASS capacity second failure, actual rout and no regroup")
        return
    end
    if overflow then
        assert(entered.result.capacity.total==19 and entered.result.capacity.limit==18)
        local state=decision=="capacity" and "good" or "disorder"
        assert(ad.ruleUnits[y].state==state and ad.ruleUnits[e].state==state)
        tick.capacity_dice[e]=12
        assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok)
        tick.capacity_dice=nil
    end
    tick.sequence=12;tick.leader_to=nil
    react.sequence=12;assert(not LAB.presentGrandCavalryChargeSquareReaction("Red",react).ok)
    tick.map=blockedMap
    assert(not LAB.presentGrandCavalryChargeStep("Blue",tick).ok and ad.positions[y]==squareHex)
    tick.map=ground
    if parallel then flank(12) end
    local exited=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(exited.ok,exited.reason)
    assert(labPanelClick("Blue",exited.action_id.."|option:apply","labBtn1").writeback.ok)
    if parallel then assert(ad.positions[x]==lane(startA,12) and exited.result.progress.remaining[x]==0) end
    assert(ad.positions[y]==rear and ad.positions[e]==squareHex
        and exited.result.progress.square_overruns[e].exited and exited.result.progress.remaining[y]==(decision=="zero" and 1 or 0))
    if decision=="disorder" then assert(ad.ruleUnits[y].state=="disorder" and exited.result.progress.square_overruns[e].disorder_crossing) end
    if decision=="zero" then
        tick.sequence=13;tick.leader_to=lane(startA,12)
        react.sequence=13;assert(not LAB.presentGrandCavalryChargeSquareReaction("Red",react).ok)
        local beyond=LAB.presentGrandCavalryChargeStep("Blue",tick);assert(beyond.ok,beyond.reason)
        assert(labPanelClick("Blue",beyond.action_id.."|option:apply","labBtn1").writeback.ok)
        assert(ad.positions[y]==lane(startB,13) and beyond.result.progress.remaining[y]==0 and ad.positions[e]==squareHex)
    end
    local regroup={id=id,context_reviewed=true,evidence="fictional no movement after crossing",paths={[x]={},[y]={}},
        zones={},charge_zone_clear=true,map=ground}
    local rg=LAB.presentGrandCavalryChargeRegroup("Blue",regroup);assert(rg.ok,rg.reason)
    assert(labPanelClick("Blue",rg.action_id.."|option:apply","labBtn1").writeback.ok)
    local fin={id=id,evidence="fictional both charge markers",marker_flipped={[x]=true,[y]=true}}
    local finish=LAB.presentGrandCavalryChargeFinish("Blue",fin);assert(finish.ok,finish.reason)
    assert(labPanelClick("Blue",finish.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="fatigued"
        and ad.ruleUnits[y].readiness=="fatigued" and not ad.ruleUnits[e].charge_targeted)
    assert(onLoad(onSave()).ok)
    print("PASS actual grand square "..decision.." first owner window, two physical entries, no fake contact or recall, group finish")
end
grandSquareCrossing("capacity")
grandSquareCrossing("capacity-fail")
grandSquareCrossing("parallel-fatal")
grandSquareCrossing("decline")
grandSquareCrossing("capacity-pgd")
grandSquareCrossing("parallel")
grandSquareCrossing("zero")
grandSquareCrossing("loss")
grandSquareCrossing("blocked-pass")
grandSquareCrossing("blocked-fail")

grandSquareCrossing("fatal")

grandSquareCrossing("disorder")


-- Two real distinct contacts on parallel forward lanes. The second
-- contact happens later; no resistance may occur while that part moves.
do
local function multiGrand(code)
    local case=code
    local oblique=code=="oblique"
    if oblique then case="counter" end
    local firezero=code=="firezero"
    if firezero then code="AS" end
    local fatal=code:match("%-fatal$")~=nil
    if fatal then code=code:gsub("%-fatal$","") end
    local firstCode,secondCode=code:match("^(%w+)%-(%w+)$")
    firstCode=firstCode or code;secondCode=secondCode or code
    local mixed=firstCode~=secondCode
    local id="grand-two-real-targets-"..case
    local x,y,l,e,f="multi-grand-a","multi-grand-b","multi-grand-leader","multi-grand-first","multi-grand-second"
    local startA="012.012";local startB=LAB.coords.neighbor(startA,"E",grid)
    local function lane(h,n) for _=1,n do h=LAB.coords.neighbor(h,"SE",grid) end return h end
    local aHex,bHex=lane(startA,10),lane(startB,8)
    local ux,uy=rider(),rider()
    for _,u in ipairs({ux,uy}) do u.cavalry_class="heavy";u.printed_movement=12;u.printed_melee=code=="DS" and 200 or 1;u.facing={front={"SE","NE"}} end
    local function printed(c)return c=="DS" and 200 or c=="AD2" and 5 or c=="AR" and 2 or (c=="DR" or c=="DD2") and 20 or 1 end
    ux.printed_melee=printed(firstCode);uy.printed_melee=printed(secondCode)
    ux.id=x;ux.hex=startA;uy.id=y;uy.hex=startB
    local ue,uf=target(),target()
    for _,u in ipairs({ue,uf}) do u.facing={front={"E","NE"},rear={"W","SW"},flank={"NW","SE"}};u.morale=21 end
    ue.id=e;ue.hex=aHex;uf.id=f;uf.hex=bHex
    if case=="counter" then
        if oblique then bHex=LAB.coords.neighbor(bHex,"E",grid) end
        uf=rider();uf.side="RU";uf.id=f;uf.hex=bHex;uf.printed_melee=200
        uf.facing={front={"NW","NE"},rear={"SE","SW"},flank={"W","E"}}
    end
    if oblique then uf.facing={front={"W","NW"},rear={"E","SE"},flank={"NE","SW"}} end
    if firezero then
        ux.strength=1;ux.points=1;ux.base=1
        ue.facing={front={"NW","NE"},rear={"SE","SW"},flank={"E","W"}}
    end
    if fatal then
        for _,u in ipairs({ue,uf}) do u.strength=4;u.points=4;u.base=4 end
    end
    local triple=case:match("^triple")~=nil
    local z="multi-grand-third"
    local startC=LAB.coords.neighbor(startA,"W",grid)
    local uz=rider()
    if triple then
        aHex=lane(startA,8);bHex=lane(startC,8)
        ue.hex=aHex;uf.hex=bHex;uz.id=z;uz.hex=startC
        for _,u in ipairs({ux,uy,uz,ue,uf}) do
            u.facing={front={"SE","SW"},rear={"NW","NE"},flank={"W","E"}}
        end
        for _,u in ipairs({ux,uy,uz}) do
            u.printed_movement=12;u.cavalry_class="heavy";u.printed_melee=case~="tripleAS" and 200 or 1
        end
    end
    local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
    local positions={[x]=startA,[y]=startB,[l]=startA,[e]=aHex,[f]=bHex}
    local units={[x]=ux,[y]=uy,[l]=ul,[e]=ue,[f]=uf}
    if triple then units[z]=uz;positions[z]=startC end
    local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local cmd=LAB.command.newState({cp={FR=1,RU=0}})
    local members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}}
    if triple then members[#members+1]={id=z,kind="cavalry",in_command=true} end
    local mu=LAB.command.createMU(cmd,{id="multi-grand-mu",side="FR",leader={id=l,kind="leader"},
        members=members,require_all_members_command=true})
    assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
    assert(LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"}).ok)
    local ground={terrain=function()return {terrain="Clear",sub=""}end,crossing=function()
        return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0} end}
    local function confirm(side,res)
        assert(res.ok,res.reason or "actual grand transaction failed")
        assert(labPanelClick(side,res.action_id.."|option:apply","labBtn1").writeback.ok)
    end
    local declaration=LAB.presentGrandCavalryCharge("Blue",{id=id,mu_id="multi-grand-mu",leader=l,leader_stack=x,direction="SE",
        participants=triple and {x,y,z} or {x,y},keep_readiness={[x]=false,[y]=false,[z]=triple and true or nil},command_state=cmd,context_reviewed=true,evidence="fictional actual two lanes",map=ground})
    assert(declaration.ok and #declaration.result.potential_targets==(oblique and 1 or 2),declaration.reason);confirm("Blue",declaration)
    local tick={id=id,sequence=1,command_state=cmd,zones={},context_reviewed=true,evidence="fictional actual synchronized advance",map=ground}
    local rr={id=id,target=f,dice=66,defensive_die=3,context_reviewed=true,evidence="fictional each genuine defender",modifiers={},map=ground}
    if triple then
        for i=1,8 do
            tick.sequence=i
            if i==8 then tick.shared_contacts={[y]=e} end
            confirm("Blue",LAB.presentGrandCavalryChargeStep("Blue",tick))
        end
        local st=LAB.grandCavalryChargeStatus(id)
        assert(st.multi_contact and #st.contact_groups==2 and #st.contact_groups[1].riders==2)
        for _,guid in ipairs({e,f}) do
            rr.target=guid;confirm("Red",LAB.presentGrandCavalryChargeResist("Red",rr))
        end
        rr.fire=false;rr.dice=nil;rr.additional_dice_shift=0
        for _,guid in ipairs({e,f}) do
            rr.target=guid;confirm("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",rr))
        end
        local won=case~="tripleAS"
        rr.time_of_day="day";rr.dice=won and 66 or 11
        for _,guid in ipairs({e,f}) do
            rr.target=guid
            rr.dice=case=="tripleBlank" and guid==e and 11 or won and 66 or 11
            local hit=LAB.presentGrandCavalryChargeMelee("Blue",rr)
            confirm("Blue",hit)
            assert(hit.result.code==(case=="tripleBlank" and guid==e and "blank" or won and "DS" or "AS"),hit.result.code)
        end
        if case=="tripleBlank" then
            for _,unit in ipairs({x,y}) do
                local out={id=id,target=e,rider=unit,choices={},map=retreatMap,evidence="joint battle",context_reviewed=true}
                local actual=LAB.presentGrandCavalryChargeOutcome("Blue",out)
                for _=1,10 do
                    if actual.ok then break end
                    assert(actual.detail and actual.detail.options,actual.reason)
                    local path=actual.detail.path
                    out.choices={}
                    for j=2,#path do out.choices[#out.choices+1]=path[j] end
                    local chosen=actual.detail.options[1].next_hex
                    for _,o in ipairs(actual.detail.options) do
                        if o.next_hex==LAB.coords.neighbor(path[#path],unit==x and "NW" or "NE",grid) then chosen=o.next_hex end
                    end
                    out.choices[#out.choices+1]=chosen
                    actual=LAB.presentGrandCavalryChargeOutcome("Blue",out)
                end
                confirm("Blue",actual)
            end
            for _,unit in ipairs({x,y}) do
                rr.rider=unit;rr.dice=66;rr.target=e
                confirm("Blue",LAB.presentGrandCavalryChargeBounceMorale("Blue",rr))
            end
            rr.rider=nil;rr.target=f
            confirm("Red",LAB.presentGrandCavalryChargeOutcome("Red",rr))
            objects[f].position={x=-100000,z=-100000,y=1}
            confirm("Red",LAB.presentElimination("Red",f))
            rr.zones={};rr.charge_zone_clear=true
            confirm("Blue",LAB.presentGrandCavalryChargeAdvance("Blue",rr))
            rr.paths={[z]={}}
            confirm("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",rr))
            rr.marker_flipped={[x]=true,[y]=true,[z]=true}
            confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",rr))
            assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).stage=="complete")
            print("PASS three riders, two targets, joint bounce then independent victory")
            return
        end
        local owner=won and "Red" or "Blue"
        for _,guid in ipairs({e,f}) do
            rr.target=guid;confirm(owner,LAB.presentGrandCavalryChargeOutcome(owner,rr))
            for _,dead in ipairs(won and {guid} or guid==e and {y,x} or {z}) do
                objects[dead].position={x=-100000,z=-100000,y=1}
                confirm(owner,LAB.presentElimination(owner,dead))
            end
        end
        rr.zones={};rr.charge_zone_clear=true
        if won then
            for _,guid in ipairs({e,f}) do
                rr.target=guid;confirm("Blue",LAB.presentGrandCavalryChargeAdvance("Blue",rr))
            end
            assert(ad.positions[x]==aHex and ad.positions[y]==aHex and ad.positions[z]==bHex)
        end
        rr.paths=won and {[x]={},[y]={},[z]={}} or {}
        confirm("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",rr))
        rr.marker_flipped={[x]=won,[y]=won,[z]=won}
        confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",rr))
        assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).stage=="complete")
        if won then assert(ad.ruleUnits[y].readiness=="exhausted" and ad.ruleUnits[z].readiness=="fatigued") end
        print("PASS three riders, two targets, joint and independent "..case)
        return
    end
    for i=1,10 do
        tick.sequence=i
        if case=="counter" and i==(oblique and 5 or 4) then
            confirm("Red",LAB.presentGrandCavalryReaction("Red",{id=id,enemy=f,rider=y,sequence=i,attempt=true,dice=66,
                command_state=cmd,map=ground,context_reviewed=true,evidence="second lane reaction"}))
        end
        local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(step.ok,tostring(step.reason).." / "..tostring(step.detail));confirm("Blue",step)
        if i==8 then
            assert(ad.ruleUnits[y].charge_contact and not ad.ruleUnits[x].charge_contact)
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
            assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok)
        end
    end
    local st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.multi_contact and st.stage=="grand_melee_pending" and st.current_target==e and #st.contact_groups==2,st.reason)
    if case=="counter" then
        local meet=lane(startB,oblique and 6 or 5)
        assert(ad.positions[y]==meet and ad.positions[f]==(oblique and LAB.coords.neighbor(meet,"E",grid) or lane(startB,6)))
        if oblique then assert(LAB.move.edgeRelation(ad.ruleUnits[y].facing,"E")=="front") end
        rr.target=e;confirm("Red",LAB.presentGrandCavalryChargeResist("Red",rr))
        rr.target=f;rr.dice=nil;rr.defensive_die=nil
        confirm("Red",LAB.presentGrandCavalryChargeResist("Red",rr))
        rr.additional_dice_shift=0;rr.fire=false
        for _,guid in ipairs({e,f}) do
            rr.target=guid;confirm("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",rr))
        end
        rr.time_of_day="day";rr.dice=11;rr.target=e
        confirm("Blue",LAB.presentGrandCavalryChargeMelee("Blue",rr))
        rr.dice=66;rr.target=f
        local counter=LAB.presentGrandCavalryChargeMelee("Red",rr)
        confirm("Red",counter)
        assert(counter.result.code=="AS",counter.result.code)
        for _,guid in ipairs({x,y}) do
            rr.target=guid==x and e or f
            confirm("Blue",LAB.presentGrandCavalryChargeOutcome("Blue",rr))
            objects[guid].position={x=-100000,z=-100000,y=1}
            confirm("Blue",LAB.presentElimination("Blue",guid))
        end
        rr.zones={};rr.charge_zone_clear=true
        confirm("Red",LAB.presentGrandCavalryChargeAdvance("Red",rr))
        rr.paths={};confirm("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",rr))
        rr.marker_flipped={[x]=false,[y]=false}
        confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",rr))
        assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).stage=="complete")
        assert(ad.positions[f]==meet and ad.ruleUnits[f].readiness=="fatigued" and not ad.ruleUnits[e].charge_targeted)
        print("PASS two battles, one intercepted, actual opposing attacks and forced advance")
        return
    end
    assert(ad.positions[x]==lane(startA,9) and ad.positions[y]==lane(startB,7))
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok);rr.target=e
    assert(not LAB.presentGrandCavalryChargeResist("Blue",rr).ok)
    local r=LAB.presentGrandCavalryChargeResist("Red",rr)
    assert(r.ok and r.result.target==e and r.result.rider==x and r.result.morale.results[1].total_modifier==(firezero and -12 or -24),r.reason);confirm("Red",r)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeResist("Red",rr).duplicate)
    rr.dice=11;assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok);rr.dice=66
    assert(LAB.grandCavalryChargeStatus(id).current_target==f)
    local shot={id=id,target=e,fire=false,additional_dice_shift=0,context_reviewed=true,evidence="fictional each actual flank",map=ground}
    assert(not LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).ok)
    rr.target=f;rr.dice=66
    local r2=LAB.presentGrandCavalryChargeResist("Red",rr)
    assert(r2.ok and r2.action_id~=r.action_id and r2.result.target==f and r2.result.rider==y and r2.result.resistance.passed,r2.reason)
    confirm("Red",r2)
    assert(LAB.grandCavalryChargeStatus(id).stage=="grand_defensive_fire_pending" and LAB.grandCavalryChargeStatus(id).current_target==e)
    shot.target=f;assert(not LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).ok);shot.target=e
    assert(not LAB.presentGrandCavalryChargeDefensiveFire("Blue",shot).ok)
    if firezero then
        assert(r.result.direction=="front" and r.result.resistance.passed)
        assert(not LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).ok)
        shot.fire=true
        for a=1,6 do for b=1,6 do
            local dice=a*10+b
            local cell=LAB.fire.resolve({firepower=24,defense=8,dice=dice,table=combat})
            if cell.effects and cell.effects.losses==1 then shot.dice=dice end
        end end
        assert(shot.dice)
        local killed=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot)
        assert(killed.ok and killed.result.losses==1 and killed.result.eliminated_guid==x,killed.reason)
        confirm("Red",killed)
        local status=LAB.grandCavalryChargeStatus(id)
        assert(status.ok and status.stage=="grand_defensive_removal_pending" and status.removed_guid==x,status.reason)
        local otherShot={id=id,target=f,fire=false,additional_dice_shift=0,context_reviewed=true,evidence="fictional actual second flank",map=ground}
        assert(not LAB.presentGrandCavalryChargeDefensiveFire("Red",otherShot).ok)
        assert(ad.ruleUnits[x].strength==0 and not ad.ruleUnits[x].removed and ad.ruleUnits[e].first_fire_used)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).duplicate)
        assert(not LAB.presentElimination("Blue",x).ok)
        objects[x].position={x=-100000,z=-100000,y=1}
        assert(not LAB.presentElimination("Red",x).ok)
        confirm("Blue",LAB.presentElimination("Blue",x))
        status=LAB.grandCavalryChargeStatus(id)
        assert(status.ok and status.stage=="grand_defensive_fire_pending" and status.current_target==f and status.removed_guids[x],status.reason)
        assert(onLoad(onSave()).ok)
        confirm("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",otherShot))
        local ms={id=id,target=e,dice=11,time_of_day="day",context_reviewed=true,evidence="fictional second actual melee"}
        assert(not LAB.presentGrandCavalryChargeMelee("Blue",ms).ok)
        ms.target=f
        local ml=LAB.presentGrandCavalryChargeMelee("Blue",ms)
        assert(ml.ok and ml.result.code=="AS" and ml.result.rider==y and ml.result.straight_charge_hexes==8,ml.reason)
        confirm("Blue",ml)
        local out={id=id,target=f,context_reviewed=true,evidence="fictional actual second surrender"}
        confirm("Blue",LAB.presentGrandCavalryChargeOutcome("Blue",out))
        objects[y].position={x=-100000,z=-100000,y=1};confirm("Blue",LAB.presentElimination("Blue",y))
        status=LAB.grandCavalryChargeStatus(id)
        assert(status.ok and status.stage=="grand_regroup_pending" and status.removed_guids[x] and status.removed_guids[y],status.reason)
        confirm("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",{id=id,paths={},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional actual both removed",map=ground}))
        local fin={id=id,evidence="fictional actual no remaining markers",marker_flipped={[x]=false,[y]=false}}
        confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",fin))
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[e].strength==5 and ad.ruleUnits[f].strength==5
            and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[f].charge_targeted)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS grand two distinct targets first actual frontal defensive fire removal, second actual AS and complete")
        return
    end
    local first=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot);confirm("Red",first)
    shot.target=f;local second=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot);confirm("Red",second)
    assert(second.action_id~=first.action_id and not ad.ruleUnits[e].first_fire_used and not ad.ruleUnits[f].first_fire_used)
    local ms={id=id,target=e,dice=firstCode=="DS" and 66 or firstCode=="DR" and 55 or firstCode=="DD2" and 15 or 11,time_of_day="day",context_reviewed=true,evidence="fictional independent actual melee"}
    local ml=LAB.presentGrandCavalryChargeMelee("Blue",ms)
    assert(ml.ok and ml.result.code==firstCode and ml.result.straight_charge_hexes==10,ml.reason or (ml.result and ml.result.code));confirm("Blue",ml)
    ms.target=f;ms.dice=secondCode=="DS" and 66 or secondCode=="DR" and 55 or secondCode=="DD2" and 15 or 11
    local ml2=LAB.presentGrandCavalryChargeMelee("Blue",ms)
    assert(ml2.ok and ml2.result.code==secondCode and ml2.result.straight_charge_hexes==8,ml2.reason or (ml2.result and ml2.result.code));confirm("Blue",ml2)
    local out={id=id,target=e,context_reviewed=true,evidence="fictional actual surrender"}
    local function defenderRetreat(c)return c=="DR" or c=="DD2" end
    local function attackerRetreat(c)return c=="AR" or c=="AD2" end
    if (defenderRetreat(firstCode) or defenderRetreat(secondCode)) then
        local paths={}
        local advance={id=id,target=e,context_reviewed=true,evidence="fictional dual actual vacancy",zones={},charge_zone_clear=true,map=retreatMap}
        local regroup={id=id,context_reviewed=true,evidence="fictional both winners decline regroup",paths={[x]={},[y]={}},zones={},charge_zone_clear=true,map=retreatMap}
        local fin={id=id,evidence="fictional both actual readiness markers",marker_flipped={[x]=true,[y]=true}}
        for _,g in ipairs({{e,x,aHex,"SE",firstCode},{f,y,bHex,"NE",secondCode}}) do
            if g[5]=="AS" or g[5]=="DS" then
                out.target=g[1]
                local side=g[5]=="AS" and "Blue" or "Red"
                local gone=g[5]=="AS" and g[2] or g[1]
                assert(not LAB.presentGrandCavalryChargeOutcome(side=="Blue" and "Red" or "Blue",out).ok)
                confirm(side,LAB.presentGrandCavalryChargeOutcome(side,out))
                assert(LAB.grandCavalryChargeStatus(id).stage=="grand_surrender_removal_pending")
                assert(not LAB.presentGrandCavalryChargeAdvance("Blue",advance).ok)
                assert(not LAB.presentElimination(side,gone).ok)
                objects[gone].position={x=-100000,z=-100000,y=1}
                confirm(side,LAB.presentElimination(side,gone))
                if g[5]=="AS" then regroup.paths[g[2]]=nil;fin.marker_flipped[g[2]]=false end
                assert(onLoad(onSave()).ok)
            else
            local attacker=attackerRetreat(g[5])
            local loser=attacker and g[2] or g[1]
            local side=attacker and "Blue" or "Red"
            local expectedStart=ad.positions[loser]
            local rs={id=id,target=g[1],context_reviewed=true,evidence="fictional each actual retreat",choices={},map=retreatMap}
            assert(not LAB.presentGrandCavalryChargeOutcome(attacker and "Red" or "Blue",rs).ok)
            assert(not LAB.presentGrandCavalryChargeAdvance("Blue",advance).ok)
            local res=LAB.presentGrandCavalryChargeOutcome(side,rs)
            for _=1,30 do
                if res.ok then break end
                assert(res.detail and res.detail.options and #res.detail.options>0,res.reason)
                local choices={}
                for k=2,#res.detail.path do choices[#choices+1]=res.detail.path[k] end
                local current=res.detail.path[#res.detail.path]
                local chosen
                for _,dir in ipairs(attacker and (loser==x and {"W","NW","SW","NE","E","SE"} or {"NW","W","NE","SW","E","SE"}) or {g[4],"E","NE","SE","NW","SW","W"}) do
                    local h=LAB.coords.neighbor(current,dir,grid)
                    for _,opt in ipairs(res.detail.options) do if opt.next_hex==h then
                        local occupied=false;for other,pos in pairs(ad.positions) do if other~=loser and pos==h then occupied=true end end
                        if not occupied then chosen=h;break end
                    end end
                    if chosen then break end
                end
                assert(chosen,"actual empty retreat choice")
                choices[#choices+1]=chosen;rs.choices=choices
                res=LAB.presentGrandCavalryChargeOutcome(side,rs)
            end
            assert(res.ok,res.reason)
            local zones=0
            for _,source in ipairs(attacker and {e,f} or {x,y}) do
                local u=ad.ruleUnits[source]
                if not u.removed then zones=zones+(u.state=="good" and 2 or u.state=="disorder" and 6 or 0) end
            end
            assert(res.result.path.path[1]==expectedStart and #res.result.actual_zones==zones and (attacker or res.result.path.retreat_loss>=1))
            local routed=g[5]=="DR" or g[5]=="AR"
            if routed then assert(res.result.rout_guid==loser and res.result.path.allowance.allowance==(attacker and 18 or 6))
            else assert(not res.result.rout_guid and res.result.path.retreated_hexes==2) end
            confirm(side,res)
            paths[g[1]]=res.result.path.path
            assert(ad.positions[loser]==res.result.path.final_hex and ad.ruleUnits[loser].state==(routed and "pgd" or "disorder"))
            if routed then assert(ad.ruleUnits[loser].remaining_mp==0) end
            if attacker then regroup.paths[loser]=nil end
            assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome(side,rs).duplicate)
            end
        end
        for _,g in ipairs({{e,x,aHex,f,firstCode,secondCode},{f,y,bHex,e,secondCode,firstCode}}) do
            if g[5]~="AS" and not attackerRetreat(g[5]) then
            advance.target=g[1]
            assert(LAB.grandCavalryChargeStatus(id).current_target==g[1] and LAB.grandCavalryChargeStatus(id).stage=="grand_advance_pending")
            assert(not LAB.presentGrandCavalryChargePursuit("Blue",advance).ok)
            assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
            local survivingWinner=g[6]=="AS" or attackerRetreat(g[6])
            local count=(g[5]=="DD2" and 6 or 0)+(g[6]=="DD2" and 6 or survivingWinner and 2 or 0)
            if g[6]=="DD2" or survivingWinner then
                local badHex=LAB.coords.neighbor(ad.positions[g[4]],survivingWinner and "E" or "W",grid)
                advance.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
                    terrain=function(h)return {terrain=h==badHex and "Forest" or "Clear",sub=""}end}
                local blocked=LAB.presentGrandCavalryChargeAdvance("Blue",advance)
                assert(not blocked.ok and blocked.reason=="grand influence terrain unverified",blocked.reason)
                advance.map=retreatMap
            end
            local otherAlive=not ad.ruleUnits[g[4]].removed
            local entered=LAB.presentGrandCavalryChargeAdvance("Blue",advance)
            assert(entered.ok and #entered.result.automatic_zones==count and #entered.result.surviving_influence_sources==(otherAlive and 1 or 0)
                and (not otherAlive or entered.result.surviving_influence_sources[1]==g[4]),entered.reason)
            confirm("Blue",entered)
            assert(ad.positions[g[2]]==g[3] and ad.ruleUnits[g[2]].state=="disorder")
            if g[5]=="DS" then
                assert(entered.result.pursuit=="target_removed_no_pursuit")
                assert(not LAB.presentGrandCavalryChargePursuit("Blue",advance).ok)
                assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeAdvance("Blue",advance).duplicate)
            else
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_pursuit_pending")
            advance.attempt_recall=true;assert(not LAB.presentGrandCavalryChargePursuit("Blue",advance).ok);advance.attempt_recall=nil
            assert(not LAB.presentGrandCavalryChargePursuit("Red",advance).ok)
            assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
            if survivingWinner then
                local badHex=LAB.coords.neighbor(ad.positions[g[4]],"E",grid)
                advance.map={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,crossing=retreatMap.crossing,
                    terrain=function(h)return {terrain=h==badHex and "Forest" or "Clear",sub=""}end}
                local blocked=LAB.presentGrandCavalryChargePursuit("Blue",advance)
                assert(not blocked.ok and blocked.reason=="grand influence terrain unverified",blocked.reason)
                advance.map=retreatMap
            end
            local before=ad.ruleUnits[g[1]].strength
            local chased=LAB.presentGrandCavalryChargePursuit("Blue",advance)
            assert(chased.ok,chased.reason)
            local n=g[5]=="DR" and 3 or 1
            assert(#chased.result.steps==n and chased.result.losses==n
                and (fatal and chased.result.eliminated_guid==g[1] or not fatal and not chased.result.eliminated_guid)
                and #chased.result.surviving_routed_sources==(otherAlive and 1 or 0) and (not otherAlive or chased.result.surviving_routed_sources[1]==g[4])
                and #chased.result.automatic_zones==count and chased.result.recall=="prohibited_19_16_12")
            confirm("Blue",chased)
            assert(ad.positions[g[2]]==paths[g[1]][n+1] and ad.ruleUnits[g[1]].strength==before-n and ad.ruleUnits[g[1]].state==(g[5]=="DR" and "pgd" or "disorder"))
            assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargePursuit("Blue",advance).duplicate)
            if fatal then
                local pending=LAB.grandCavalryChargeStatus(id)
                assert(pending.ok and pending.stage=="grand_pursuit_removal_pending" and pending.removed_guid==g[1],pending.reason)
                assert(ad.ruleUnits[g[1]].strength==0 and not ad.ruleUnits[g[1]].removed and not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok)
                assert(not LAB.presentGrandCavalryChargeFinish("Blue",fin).ok)
                assert(not LAB.presentElimination("Red",g[1]).ok)
                objects[g[1]].position={x=-100000,z=-100000,y=1}
                assert(not LAB.presentElimination("Blue",g[1]).ok)
                confirm("Red",LAB.presentElimination("Red",g[1]))
                assert(ad.ruleUnits[g[1]].removed and ad.positions[g[1]]==nil)
                local st=LAB.grandCavalryChargeStatus(id)
                assert(st.ok and st.removed_guids[g[1]],st.reason)
                assert(onLoad(onSave()).ok)
            end
            end
            end
        end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending")
        for _,g in ipairs({{x,firstCode},{y,secondCode}}) do
            if attackerRetreat(g[2]) then
                regroup.paths[g[1]]={};assert(not LAB.presentGrandCavalryChargeRegroup("Blue",regroup).ok);regroup.paths[g[1]]=nil
            end
        end
        local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",regroup)
        assert(regrouped.ok,regrouped.reason)
        for _,g in ipairs({{x,firstCode},{y,secondCode}}) do
            if attackerRetreat(g[2]) then assert(regrouped.result.decisions[g[1]].ineligible) end
        end
        confirm("Blue",regrouped)
        confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",fin))
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and (firstCode=="AS" and ad.ruleUnits[x].removed or ad.ruleUnits[x].readiness=="exhausted")
            and (secondCode=="AS" and ad.ruleUnits[y].removed or ad.ruleUnits[y].readiness=="exhausted") and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[f].charge_targeted
            and (not fatal or (ad.ruleUnits[e].removed and ad.ruleUnits[f].removed)))
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS grand actual defender retreat "..case..", actual advances and mandatory pursuit, all live influence and finish")
        return
    end
    local function retreatCode(c)return c=="AD2" or c=="AR" end
    if retreatCode(firstCode) and retreatCode(secondCode) then
        local rg={id=id,paths={},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional both actual defeated riders",map=retreatMap}
        for _,g in ipairs({{e,x,firstCode},{f,y,secondCode}}) do
            local rs={id=id,target=g[1],context_reviewed=true,evidence="fictional real retreat for each target",choices={},map=retreatMap}
            assert(not LAB.presentGrandCavalryChargeOutcome("Red",rs).ok)
            assert(not LAB.presentGrandCavalryChargeRegroup("Blue",rg).ok)
            local prev=ad.positions[g[2]]
            local res=LAB.presentGrandCavalryChargeOutcome("Blue",rs)
            for _=1,30 do
                if res.ok then break end
                assert(res.detail and res.detail.options and #res.detail.options>0,res.reason)
                local choices={}
                for k=2,#res.detail.path do choices[#choices+1]=res.detail.path[k] end
                local current=res.detail.path[#res.detail.path]
                local chosen
                -- Prefer retreat along an actual offered lateral lane, avoiding
                -- the other rider or the leader, not inventing a path.
                for _,dir in ipairs(g[2]==x and {"W","NW","SW","NE","E","SE"} or {"NW","W","NE","SW","E","SE"}) do
                    local h=LAB.coords.neighbor(current,dir,grid)
                    for _,opt in ipairs(res.detail.options) do if opt.next_hex==h then
                        local occupied=false;for other,pos in pairs(ad.positions) do if other~=g[2] and pos==h then occupied=true end end
                        if not occupied then chosen=h;break end
                    end end
                    if chosen then break end
                end
                assert(chosen,"no actual unoccupied retreat choice")
                choices[#choices+1]=chosen;rs.choices=choices
                res=LAB.presentGrandCavalryChargeOutcome("Blue",rs)
            end
            assert(res.ok,res.reason)
            assert(res.result.path.path[1]==prev and #res.result.actual_zones==4)
            if g[3]=="AR" then
                assert(res.result.rout_guid==g[2] and res.result.path.allowance.allowance==18)
            else assert(res.result.path.retreated_hexes==2 and not res.result.rout_guid) end
            confirm("Blue",res)
            assert(ad.positions[g[2]]==res.result.path.final_hex and ad.ruleUnits[g[2]].strength==5-res.result.path.retreat_loss
                and ad.ruleUnits[g[2]].state==(g[3]=="AR" and "pgd" or "disorder"))
            assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Blue",rs).duplicate)
        end
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_regroup_pending")
        rg.paths[x]={};assert(not LAB.presentGrandCavalryChargeRegroup("Blue",rg).ok);rg.paths[x]=nil
        local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",rg)
        assert(regrouped.ok and regrouped.result.decisions[x].ineligible and regrouped.result.decisions[y].ineligible,regrouped.reason)
        confirm("Blue",regrouped)
        local fin={id=id,evidence="fictional actual defeated readiness markers",marker_flipped={[x]=true,[y]=true}}
        confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",fin))
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].readiness=="exhausted"
            and ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[f].charge_targeted)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS grand real dual attacker retreat "..code.." both actual enemy influences, each defeated rider cannot regroup")
        return
    end
    if mixed then
        local winner,loser,wonTarget,liveTarget,winHex= x,y,e,f,aHex
        if firstCode~="DS" then winner,loser,wonTarget,liveTarget,winHex=y,x,f,e,bHex end
        local lostCode=firstCode=="DS" and secondCode or firstCode
        local losingRetreat=retreatCode(lostCode)
        local adv={id=id,target=wonTarget,context_reviewed=true,evidence="fictional mixed actual winner",zones={},charge_zone_clear=true,map=ground}
        assert(not LAB.presentGrandCavalryChargeAdvance("Blue",adv).ok)
        for _,g in ipairs({{e,x,firstCode},{f,y,secondCode}}) do
            out.target=g[1]
            if retreatCode(g[3]) then
                local rs={id=id,target=g[1],context_reviewed=true,evidence="fictional independently defeated rider",choices={},map=retreatMap}
                local prev=ad.positions[g[2]]
                assert(not LAB.presentGrandCavalryChargeOutcome("Red",rs).ok)
                local res=LAB.presentGrandCavalryChargeOutcome("Blue",rs)
                for _=1,30 do
                    if res.ok then break end
                    assert(res.detail and res.detail.options and #res.detail.options>0,res.reason)
                    local choices={}
                    for k=2,#res.detail.path do choices[#choices+1]=res.detail.path[k] end
                    local current=res.detail.path[#res.detail.path]
                    local chosen
                    for _,dir in ipairs(g[2]==x and {"W","NW","SW","NE","E","SE"} or {"NW","W","NE","SW","E","SE"}) do
                        local h=LAB.coords.neighbor(current,dir,grid)
                        for _,opt in ipairs(res.detail.options) do if opt.next_hex==h then
                            local occupied=false;for other,pos in pairs(ad.positions) do if other~=g[2] and pos==h then occupied=true end end
                            if not occupied then chosen=h;break end
                        end end
                        if chosen then break end
                    end
                    assert(chosen,"no actual unoccupied retreat choice")
                    choices[#choices+1]=chosen;rs.choices=choices
                    res=LAB.presentGrandCavalryChargeOutcome("Blue",rs)
                end
                assert(res.ok,res.reason)
                assert(res.result.path.path[1]==prev and #res.result.actual_zones==(g[1]==e and 4 or 2))
                if g[3]=="AR" then assert(res.result.rout_guid==g[2] and res.result.path.allowance.allowance==18)
                else assert(res.result.path.retreated_hexes==2 and not res.result.rout_guid) end
                confirm("Blue",res)
                assert(ad.positions[g[2]]==res.result.path.final_hex and ad.ruleUnits[g[2]].strength==5-res.result.path.retreat_loss
                    and ad.ruleUnits[g[2]].state==(g[3]=="AR" and "pgd" or "disorder"))
                assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Blue",rs).duplicate)
            else
                local side=g[3]=="AS" and "Blue" or "Red"
                local gone=g[3]=="AS" and g[2] or g[1]
                confirm(side,LAB.presentGrandCavalryChargeOutcome(side,out))
                objects[gone].position={x=-100000,z=-100000,y=1};confirm(side,LAB.presentElimination(side,gone))
            end
        end
        assert(LAB.grandCavalryChargeStatus(id).current_target==wonTarget)
        local enemyHex=ad.positions[liveTarget]
        local badHex=LAB.coords.neighbor(enemyHex,"E",grid)
        local bad={terrain=function(h) return {terrain=h==badHex and "Forest" or "Clear",sub=""} end,crossing=ground.crossing}
        adv.map=bad
        local denied=LAB.presentGrandCavalryChargeAdvance("Blue",adv)
        assert(not denied.ok and denied.reason=="grand influence terrain unverified",denied.reason)
        adv.map=ground
        local real=LAB.presentGrandCavalryChargeAdvance("Blue",adv)
        assert(real.ok and #real.result.automatic_zones==2 and #real.result.surviving_influence_sources==1
            and real.result.surviving_influence_sources[1]==liveTarget,real.reason)
        confirm("Blue",real)
        assert(ad.positions[winner]==winHex and ad.ruleUnits[winner].state=="disorder")
        assert(ad.positions[liveTarget]==enemyHex and ad.ruleUnits[liveTarget].strength==5)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeAdvance("Blue",adv).duplicate)
        local rg={id=id,paths={[winner]={}},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional actual winner declines regroup",map=ground}
        if losingRetreat then
            rg.paths[loser]={};assert(not LAB.presentGrandCavalryChargeRegroup("Blue",rg).ok);rg.paths[loser]=nil
        end
        local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",rg)
        assert(regrouped.ok and (not losingRetreat or regrouped.result.decisions[loser].ineligible),regrouped.reason)
        confirm("Blue",regrouped)
        local fin={id=id,evidence="fictional mixed real readiness markers",marker_flipped={[winner]=true,[loser]=losingRetreat}}
        confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",fin))
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete"
            and ((losingRetreat and not ad.ruleUnits[loser].removed and ad.ruleUnits[loser].readiness=="exhausted"
                and not ad.ruleUnits[loser].charge_active) or (not losingRetreat and ad.ruleUnits[loser].removed))
            and ad.ruleUnits[wonTarget].removed and ad.ruleUnits[winner].readiness=="exhausted" and not ad.ruleUnits[winner].charge_active
            and not ad.ruleUnits[liveTarget].charge_targeted)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS grand two real mixed "..code.." contacts with actual surviving ordinary defender influence")
        return
    end
    if code=="DS" then
        local adv={id=id,target=e,context_reviewed=true,evidence="fictional actual distinct winner advance",zones={},charge_zone_clear=true,map=ground}
        assert(not LAB.presentGrandCavalryChargeAdvance("Blue",adv).ok)
        assert(not LAB.presentGrandCavalryChargeOutcome("Blue",out).ok)
        confirm("Red",LAB.presentGrandCavalryChargeOutcome("Red",out))
        assert(ad.ruleUnits[e].strength==0 and LAB.grandCavalryChargeStatus(id).stage=="grand_surrender_removal_pending")
        objects[e].position={x=-100000,z=-100000,y=1};confirm("Red",LAB.presentElimination("Red",e))
        assert(not LAB.presentGrandCavalryChargeAdvance("Blue",adv).ok)
        out.target=f
        confirm("Red",LAB.presentGrandCavalryChargeOutcome("Red",out))
        objects[f].position={x=-100000,z=-100000,y=1};confirm("Red",LAB.presentElimination("Red",f))
        assert(LAB.grandCavalryChargeStatus(id).stage=="grand_advance_pending" and LAB.grandCavalryChargeStatus(id).current_target==e)
        adv.target=f;assert(not LAB.presentGrandCavalryChargeAdvance("Blue",adv).ok);adv.target=e
        local first=LAB.presentGrandCavalryChargeAdvance("Blue",adv);confirm("Blue",first)
        assert(ad.positions[x]==aHex and ad.ruleUnits[x].state=="disorder" and first.result.pursuit=="target_removed_no_pursuit")
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeAdvance("Blue",adv).duplicate)
        adv.target=f;local second=LAB.presentGrandCavalryChargeAdvance("Blue",adv);confirm("Blue",second)
        assert(second.action_id~=first.action_id and ad.positions[y]==bHex and ad.ruleUnits[y].state=="disorder")
        local rg={id=id,paths={[x]={},[y]={}},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional both winners decline regroup",map=ground}
        confirm("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",rg))
        local fin={id=id,evidence="fictional both real readiness markers",marker_flipped={[x]=true,[y]=true}}
        confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",fin))
        assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[e].removed and ad.ruleUnits[f].removed
            and ad.ruleUnits[x].readiness=="exhausted" and ad.ruleUnits[y].readiness=="exhausted"
            and not ad.ruleUnits[x].charge_active and not ad.ruleUnits[y].charge_active)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS grand two real parallel contacts, distinct DS removals, two actual advances and both readiness losses")
        return
    end
    assert(not LAB.presentGrandCavalryChargeOutcome("Red",out).ok)
    confirm("Blue",LAB.presentGrandCavalryChargeOutcome("Blue",out))
    assert(ad.ruleUnits[x].strength==0 and LAB.grandCavalryChargeStatus(id).stage=="grand_surrender_removal_pending")
    out.target=f;assert(not LAB.presentGrandCavalryChargeOutcome("Blue",out).ok)
    assert(not LAB.presentElimination("Blue",x).ok)
    objects[x].position={x=-100000,z=-100000,y=1};confirm("Blue",LAB.presentElimination("Blue",x))
    assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(id).current_target==f)
    confirm("Blue",LAB.presentGrandCavalryChargeOutcome("Blue",out))
    objects[y].position={x=-100000,z=-100000,y=1};confirm("Blue",LAB.presentElimination("Blue",y))
    local rg={id=id,paths={},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional both real rider removals",map=ground}
    local status=LAB.grandCavalryChargeStatus(id)
    assert(status.ok and status.stage=="grand_regroup_pending" and status.removed_guids[x] and status.removed_guids[y],status.reason)
    confirm("Blue",LAB.presentGrandCavalryChargeRegroup("Blue",rg))
    local fin={id=id,evidence="fictional both removed riders",marker_flipped={[x]=false,[y]=false}}
    confirm("Blue",LAB.presentGrandCavalryChargeFinish("Blue",fin))
    assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].removed and ad.ruleUnits[y].removed
        and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[f].charge_targeted)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
    print("PASS grand two real parallel contacts, independently ordered resistance/fire/melee, two actual AS removals and group finish")
end
multiGrand("triple");multiGrand("tripleAS");multiGrand("tripleBlank")
multiGrand("AS");multiGrand("counter");multiGrand("oblique");multiGrand("DS");multiGrand("AS-DS");multiGrand("DS-AS");multiGrand("AD2");multiGrand("AD2-AR");multiGrand("AD2-DS");multiGrand("DS-AD2");multiGrand("AR-DS");multiGrand("DS-AR");multiGrand("DR");multiGrand("DD2");multiGrand("DR-DD2");multiGrand("DD2-DR");multiGrand("DR-fatal");multiGrand("firezero");multiGrand("AS-DR");multiGrand("DR-AS");multiGrand("AS-DD2");multiGrand("DD2-AS");multiGrand("DS-DR");multiGrand("DR-DS");multiGrand("DS-DD2");multiGrand("DD2-DS");multiGrand("AD2-DR");multiGrand("DR-AD2");multiGrand("AD2-DD2");multiGrand("DD2-AD2");multiGrand("AR-DR");multiGrand("DR-AR");multiGrand("AR-DD2");multiGrand("DD2-AR")
end

-- #97 19.16.8：两处独立接触（先空白弹回，第二个接触可为空白、DS 或 AS）。
-- 空白接触按 19.9.3 各自弹回（4MP，影响区取两处敌方战斗单位并集），
-- 弹回士气通过转混乱、失败转入真实 PGD 退移；另一接触照常结算消灭/推进；
-- 最后统一重整与收尾。
do
local function multiGrandBlank(secondCode)
    local other=secondCode or "blank"
    local id=secondCode and ("grand-two-blank-vs-"..secondCode) or "grand-two-blank-bounce"
    local x,y,l,e,f="multi-blank-a","multi-blank-b","multi-blank-leader","multi-blank-first","multi-blank-second"
    local startA="012.012";local startB=LAB.coords.neighbor(startA,"E",grid)
    local function lane(h,n) for _=1,n do h=LAB.coords.neighbor(h,"SE",grid) end return h end
    local aHex,bHex=lane(startA,10),lane(startB,8)
    local ux,uy=rider(),rider()
    for _,u in ipairs({ux,uy}) do u.cavalry_class="heavy";u.printed_movement=12;u.printed_melee=1;u.facing={front={"SE","NE"}} end
    uy.printed_melee=other=="DS" and 200 or 1
    ux.id=x;ux.hex=startA;uy.id=y;uy.hex=startB
    local ue,uf=target(),target()
    for _,u in ipairs({ue,uf}) do u.facing={front={"E","NE"},rear={"W","SW"},flank={"NW","SE"}};u.morale=21 end
    ue.id=e;ue.hex=aHex;uf.id=f;uf.hex=bHex
    local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
    local positions={[x]=startA,[y]=startB,[l]=startA,[e]=aHex,[f]=bHex}
    local units={[x]=ux,[y]=uy,[l]=ul,[e]=ue,[f]=uf}
    local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local cmd=LAB.command.newState({cp={FR=1,RU=0}})
    local mu=LAB.command.createMU(cmd,{id="multi-blank-mu",side="FR",leader={id=l,kind="leader"},
        members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
    assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
    assert(LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"}).ok)
    local ground={terrain=function()return {terrain="Clear",sub=""}end,crossing=function()
        return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0} end}
    local moveMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
        terrain=function(hex)
            for _,src in ipairs({aHex,bHex}) do
                local r=LAB.coords.route(hex,src,grid)
                if not r.ok or r.steps<15 then return {terrain="Clear",sub=""} end
            end
            return {terrain="Cultivated",sub=""}
        end,crossing=retreatMap.crossing}
    local function confirm(side,res)
        assert(res.ok,res.reason or "actual grand transaction failed")
        assert(labPanelClick(side,res.action_id.."|option:apply","labBtn1").writeback.ok)
    end
    local declaration=LAB.presentGrandCavalryCharge("Blue",{id=id,mu_id="multi-blank-mu",leader=l,leader_stack=x,direction="SE",
        participants={x,y},keep_readiness={[x]=false,[y]=false},command_state=cmd,context_reviewed=true,evidence="fictional two blank lanes",map=ground})
    assert(declaration.ok and #declaration.result.potential_targets==2,declaration.reason);confirm("Blue",declaration)
    local tick={id=id,sequence=1,command_state=cmd,zones={},context_reviewed=true,evidence="fictional actual synchronized advance",map=ground}
    for i=1,10 do
        tick.sequence=i
        local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(step.ok,tostring(step.reason).." / "..tostring(step.detail));confirm("Blue",step)
    end
    local rr={id=id,target=e,dice=66,defensive_die=3,context_reviewed=true,evidence="fictional each genuine defender",modifiers={},map=ground}
    confirm("Red",LAB.presentGrandCavalryChargeResist("Red",rr))
    rr.target=f;confirm("Red",LAB.presentGrandCavalryChargeResist("Red",rr))
    local shot={id=id,target=e,fire=false,additional_dice_shift=0,context_reviewed=true,evidence="fictional each actual flank",map=ground}
    confirm("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",shot))
    shot.target=f;confirm("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",shot))
    local ms={id=id,target=e,dice=44,time_of_day="day",context_reviewed=true,evidence="fictional independent blank melee"}
    local ml=LAB.presentGrandCavalryChargeMelee("Blue",ms)
    assert(ml.ok and ml.result.code=="blank",ml.reason or (ml.result and ml.result.code));confirm("Blue",ml)
    ms.target=f;ms.dice=other=="DS" and 66 or other=="blank" and 44 or 11
    local ml2=LAB.presentGrandCavalryChargeMelee("Blue",ms)
    assert(ml2.ok and ml2.result.code==other,ml2.reason or (ml2.result and ml2.result.code));confirm("Blue",ml2)
    local st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_apply_results_pending" and st.current_target==e and st.multi_contact,st.reason)
    local function used(except)
        local u={}
        for guid,pos in pairs(ad.positions) do if guid~=except and pos then u[pos]=true end end
        return u
    end
    local function score(hex)
        local total=0
        for _,src in ipairs({e,f}) do
            local pos=ad.positions[src]
            if pos then local r=LAB.coords.route(hex,pos,grid);total=total+(r.ok and r.steps or 0) end
        end
        return total
    end
    local function resolveChoices(present,req,riderGuid)
        local actual=present("Blue",req)
        for _=1,40 do
            if actual.ok then return actual end
            assert(actual.detail and actual.detail.options and #actual.detail.options>0,actual.reason or tostring(actual.detail and actual.detail.ended))
            local choices={}
            for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
            local blocked=used(riderGuid)
            local chosen,best
            for _,option in ipairs(actual.detail.options) do
                if not blocked[option.next_hex] then
                    local s=score(option.next_hex)
                    if not best or s>best then chosen,best=option.next_hex,s end
                end
            end
            assert(chosen,"actual empty grand bounce choice")
            choices[#choices+1]=chosen;req.choices=choices
            actual=present("Blue",req)
        end
        return actual
    end
    local out={id=id,target=e,context_reviewed=true,evidence="fictional actual blank bounce",choices={},map=moveMap}
    assert(not LAB.presentGrandCavalryChargeOutcome("Red",out).ok)
    assert(not LAB.presentGrandCavalryChargeOutcome("Blue",{id=id,target=f,context_reviewed=true,evidence="fictional out of order blank",choices={},map=moveMap}).ok)
    local bounced=resolveChoices(LAB.presentGrandCavalryChargeOutcome,out,x)
    assert(bounced.ok and bounced.result.bounce and bounced.result.budget==4 and bounced.result.path.total_cost==4
        and bounced.result.rout_guid==nil and bounced.result.retreat_guid==x and #bounced.result.actual_zones>=2,bounced.reason)
    confirm("Blue",bounced)
    assert(ad.positions[x]==bounced.result.path.final_hex and ad.ruleUnits[x].state=="good" and ad.ruleUnits[x].charge_active)
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_bounce_morale_pending" and st.current_target==e,st.reason)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Blue",out).duplicate)
    local morale={id=id,target=e,context_reviewed=true,evidence="fictional actual special leader",dice=66,modifiers={}}
    assert(not LAB.presentGrandCavalryChargeBounceMorale("Red",morale).ok)
    assert(not LAB.presentGrandCavalryChargeBounceMorale("Blue",{id=id,target=e,context_reviewed=true,evidence="fictional wrong dice",dice=66,modifiers={{id="bad"}}}).ok)
    assert(not LAB.presentGrandCavalryChargeBounceMorale("Blue",{id=id,context_reviewed=true,evidence="fictional missing target",dice=66,modifiers={}}).ok)
    local check=LAB.presentGrandCavalryChargeBounceMorale("Blue",morale)
    assert(check.ok and check.result.passed and check.result.checked.results[1].total_modifier==check.result.leader_modifier,check.reason)
    confirm("Blue",check)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeBounceMorale("Blue",morale).duplicate)
    assert(ad.ruleUnits[x].state=="disorder" and ad.ruleUnits[x].charge_active)
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_apply_results_pending" and st.current_target==f,st.reason)
    local out2={id=id,target=f,context_reviewed=true,evidence="fictional second resolved contact",choices={},map=moveMap}
    local idle=LAB.presentGrandCavalryChargeOutcome("Blue",out)
    assert(idle.ok and idle.duplicate and ad.positions[x]==bounced.result.path.final_hex)
    if other~="blank" then
        local side=other=="DS" and "Red" or "Blue"
        local gone=other=="DS" and f or y
        assert(not LAB.presentGrandCavalryChargeOutcome(side=="Blue" and "Red" or "Blue",out2).ok)
        confirm(side,LAB.presentGrandCavalryChargeOutcome(side,out2))
        st=LAB.grandCavalryChargeStatus(id)
        assert(st.ok and st.stage=="grand_surrender_removal_pending" and st.removed_guid==gone,st.reason)
        objects[gone].position={x=-100000,z=-100000,y=1}
        confirm(side,LAB.presentElimination(side,gone))
        assert(ad.ruleUnits[gone].strength==0 and ad.ruleUnits[gone].removed)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome(side,out2).duplicate)
        local rg={id=id,paths={},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional bounced rider ineligible",map=ground}
        local fin={id=id,evidence="fictional resolved readiness markers",marker_flipped={}}
        if other=="DS" then
            st=LAB.grandCavalryChargeStatus(id)
            assert(st.ok and st.stage=="grand_advance_pending" and st.current_target==f,st.reason)
            local adv={id=id,target=f,context_reviewed=true,evidence="fictional actual DS advance",zones={},charge_zone_clear=true,map=ground}
            assert(not LAB.presentGrandCavalryChargeAdvance("Blue",{id=id,target=e,context_reviewed=true,evidence="fictional wrong advance",zones={},charge_zone_clear=true,map=ground}).ok)
            confirm("Blue",LAB.presentGrandCavalryChargeAdvance("Blue",adv))
            assert(ad.positions[y]==bHex and ad.ruleUnits[y].state=="disorder")
            rg.paths={[y]={}};fin.marker_flipped={[x]=true,[y]=true}
        else
            fin.marker_flipped={[x]=true,[y]=false}
        end
        local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",rg)
        assert(regrouped.ok and regrouped.result.decisions[x].ineligible and regrouped.result.decisions[x].reason=="bounce",regrouped.reason)
        if other=="DS" then assert(regrouped.result.decisions[y] and regrouped.result.decisions[y].rules,"actual DS winner regroup decision required") end
        confirm("Blue",regrouped)
        local finished=LAB.presentGrandCavalryChargeFinish("Blue",fin)
        assert(finished.ok,finished.reason);confirm("Blue",finished)
        local done=LAB.grandCavalryChargeStatus(id)
        assert(done.ok and done.stage=="complete" and ad.ruleUnits[x].state=="disorder" and ad.ruleUnits[x].readiness=="exhausted"
            and not ad.ruleUnits[x].charge_active and ad.ruleUnits[gone].removed
            and (other~="DS" or (ad.ruleUnits[y].state=="disorder" and ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[y].charge_active))
            and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[f].charge_targeted, done.reason)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
        print("PASS grand two real mixed contacts: first blank 4MP bounce over both influences and second "..other..", group finish")
        return
    end
    local bounced2=resolveChoices(LAB.presentGrandCavalryChargeOutcome,out2,y)
    assert(bounced2.ok and bounced2.action_id~=bounced.action_id and bounced2.result.bounce and bounced2.result.budget==4
        and bounced2.result.path.total_cost==4 and bounced2.result.rout_guid==nil,bounced2.reason)
    confirm("Blue",bounced2)
    assert(ad.positions[y]==bounced2.result.path.final_hex and ad.ruleUnits[y].state=="good")
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_bounce_morale_pending" and st.current_target==f,st.reason)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Blue",out2).duplicate)
    local morale2={id=id,target=f,context_reviewed=true,evidence="fictional actual failed leader",dice=11,modifiers={}}
    local check2=LAB.presentGrandCavalryChargeBounceMorale("Blue",morale2)
    assert(check2.ok and not check2.result.passed,check2.reason)
    confirm("Blue",check2)
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_bounce_rout_pending" and st.current_target==f,st.reason)
    local rout={id=id,target=f,context_reviewed=true,evidence="fictional actual failed bounce PGD",choices={},map=moveMap}
    local pgd=resolveChoices(LAB.presentGrandCavalryChargeBounceRout,rout,y)
    assert(pgd.ok and pgd.result.bounce and pgd.result.budget==14 and pgd.result.bounce_spent==4
        and pgd.result.full_allowance.allowance==18 and pgd.result.rout_guid==y
        and pgd.result.path.total_cost>0 and pgd.result.path.total_cost<=14,pgd.reason)
    confirm("Blue",pgd)
    assert(ad.positions[y]==pgd.result.path.final_hex and ad.ruleUnits[y].state=="pgd" and ad.ruleUnits[y].formation=="pgd"
        and ad.ruleUnits[y].remaining_mp==0 and ad.ruleUnits[y].facing.all_around==true)
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_regroup_pending",st.reason)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeBounceRout("Blue",rout).duplicate)
    local rg={id=id,paths={},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional both bounced riders cannot regroup",map=ground}
    assert(not LAB.presentGrandCavalryChargeRegroup("Blue",{id=id,paths={[x]={}},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional illegal regroup",map=ground}).ok)
    local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",rg)
    assert(regrouped.ok and regrouped.result.decisions[x].ineligible and regrouped.result.decisions[y].ineligible
        and regrouped.result.decisions[x].reason=="bounce" and regrouped.result.decisions[y].reason=="rout",regrouped.reason)
    confirm("Blue",regrouped)
    local fin={id=id,evidence="fictional actual bounced readiness markers",marker_flipped={[x]=true,[y]=true}}
    local finished=LAB.presentGrandCavalryChargeFinish("Blue",fin)
    assert(finished.ok,finished.reason);confirm("Blue",finished)
    assert(LAB.grandCavalryChargeStatus(id).stage=="complete" and ad.ruleUnits[x].state=="disorder"
        and ad.ruleUnits[x].readiness=="exhausted" and not ad.ruleUnits[x].charge_active
        and ad.ruleUnits[y].state=="pgd" and ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[y].charge_active
        and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[f].charge_targeted)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
    print("PASS grand two real blank contacts: each 4MP bounce over both influences, passed disorder and failed actual PGD rout, group finish")
end
multiGrandBlank()
multiGrandBlank("DS")
multiGrandBlank("AS")
end

-- #97 19.9.3 / 13.2.4 / 13.2.7：多接触空白弹回把骑兵打灭（无路投降、移动后投降、弹回士气失败后 PGD 无路）。
-- 收据提交后状态必须进入 grand_bounce_removal_pending，实体移出后继续处理第二组。
do
local function multiGrandBlankFatal(mode)
    local id="grand-two-blank-fatal-"..mode
    local x,y,l,e,f="multi-fatal-a","multi-fatal-b","multi-fatal-leader","multi-fatal-first","multi-fatal-second"
    local startA="012.012";local startB=LAB.coords.neighbor(startA,"E",grid)
    local function lane(h,n) for _=1,n do h=LAB.coords.neighbor(h,"SE",grid) end return h end
    local aHex,bHex=lane(startA,10),lane(startB,8)
    local ux,uy=rider(),rider()
    for _,u in ipairs({ux,uy}) do u.cavalry_class="heavy";u.printed_movement=12;u.printed_melee=1;u.facing={front={"SE","NE"}} end
    ux.id=x;ux.hex=startA;uy.id=y;uy.hex=startB
    local ue,uf=target(),target()
    for _,u in ipairs({ue,uf}) do u.facing={front={"E","NE"},rear={"W","SW"},flank={"NW","SE"}};u.morale=21 end
    ue.id=e;ue.hex=aHex;uf.id=f;uf.hex=bHex
    local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
    local positions={[x]=startA,[y]=startB,[l]=startA,[e]=aHex,[f]=bHex}
    local units={[x]=ux,[y]=uy,[l]=ul,[e]=ue,[f]=uf}
    local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local cmd=LAB.command.newState({cp={FR=1,RU=0}})
    local mu=LAB.command.createMU(cmd,{id="multi-fatal-mu",side="FR",leader={id=l,kind="leader"},
        members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
    assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
    assert(LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"}).ok)
    local ground={terrain=function()return {terrain="Clear",sub=""}end,crossing=function()
        return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0} end}
    local moveMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
        terrain=function(hex)
            for _,src in ipairs({aHex,bHex}) do
                local r=LAB.coords.route(hex,src,grid)
                if not r.ok or r.steps<15 then return {terrain="Clear",sub=""} end
            end
            return {terrain="Cultivated",sub=""}
        end,crossing=retreatMap.crossing}
    local function confirm(side,res)
        assert(res.ok,res.reason or "actual grand transaction failed")
        assert(labPanelClick(side,res.action_id.."|option:apply","labBtn1").writeback.ok)
    end
    local declaration=LAB.presentGrandCavalryCharge("Blue",{id=id,mu_id="multi-fatal-mu",leader=l,leader_stack=x,direction="SE",
        participants={x,y},keep_readiness={[x]=false,[y]=false},command_state=cmd,context_reviewed=true,evidence="fictional two blank lanes",map=ground})
    assert(declaration.ok and #declaration.result.potential_targets==2,declaration.reason);confirm("Blue",declaration)
    local tick={id=id,sequence=1,command_state=cmd,zones={},context_reviewed=true,evidence="fictional actual synchronized advance",map=ground}
    for i=1,10 do
        tick.sequence=i
        local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(step.ok,tostring(step.reason).." / "..tostring(step.detail));confirm("Blue",step)
    end
    local rr={id=id,target=e,dice=66,defensive_die=3,context_reviewed=true,evidence="fictional each genuine defender",modifiers={},map=ground}
    confirm("Red",LAB.presentGrandCavalryChargeResist("Red",rr))
    rr.target=f;confirm("Red",LAB.presentGrandCavalryChargeResist("Red",rr))
    local shot={id=id,target=e,fire=false,additional_dice_shift=0,context_reviewed=true,evidence="fictional each actual flank",map=ground}
    confirm("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",shot))
    shot.target=f;confirm("Red",LAB.presentGrandCavalryChargeDefensiveFire("Red",shot))
    local ms={id=id,target=e,dice=44,time_of_day="day",context_reviewed=true,evidence="fictional independent blank melee"}
    local ml=LAB.presentGrandCavalryChargeMelee("Blue",ms)
    assert(ml.ok and ml.result.code=="blank",ml.reason or (ml.result and ml.result.code));confirm("Blue",ml)
    ms.target=f;local ml2=LAB.presentGrandCavalryChargeMelee("Blue",ms)
    assert(ml2.ok and ml2.result.code=="blank",ml2.reason or (ml2.result and ml2.result.code));confirm("Blue",ml2)
    local st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_apply_results_pending" and st.current_target==e and st.multi_contact,st.reason)
    -- The first rider's hex and one free interior step hex whose neighbourhood
    -- stays off the enemies' verified front-influence hexes.
    local rx=ad.positions[x]
    local zoneHex={}
    for _,src in ipairs({aHex,bHex}) do for _,dir in ipairs({"E","NE"}) do
        local z=LAB.coords.neighbor(src,dir,grid);if z then zoneHex[z]=true end
    end end
    local n1
    for _,dir in ipairs({"W","NW","NE","SW","E","SE"}) do
        local cand=LAB.coords.neighbor(rx,dir,grid)
        local free=cand and retreatMap.exists(cand) and not zoneHex[cand]
        if free then for _,pos in pairs(ad.positions) do if pos==cand then free=false end end end
        if free then for _,s in ipairs({"E","SE","SW","W","NW","NE"}) do
            local q=LAB.coords.neighbor(cand,s,grid)
            if not q or not retreatMap.exists(q) or zoneHex[q] then free=false end
        end end
        if free then n1=cand;break end
    end
    assert(n1 and n1~=rx,"fictional free interior bounce hex required")
    local function steep() return {known=true,slope=2,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0,road=0,path=0} end
    local bounceMap
    if mode=="boxed" then
        bounceMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
            terrain=function()return {terrain="Clear",sub=""}end,
            crossing=function(from,to)
                if from==rx then return steep() end
                return retreatMap.crossing(from,to)
            end}
    else
        local stopTerrain=mode=="drift" and "Cultivated" or "Brush"
        bounceMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
            terrain=function(h)return {terrain=h==n1 and stopTerrain or "Clear",sub=""}end,
            crossing=function(from,to)
                if from==rx and to==n1 then return retreatMap.crossing(from,to) end
                if from==rx or from==n1 then return steep() end
                return retreatMap.crossing(from,to)
            end}
    end
    local out={id=id,target=e,context_reviewed=true,evidence="fictional fatal blank bounce",choices={},map=bounceMap}
    local bounced=LAB.presentGrandCavalryChargeOutcome("Blue",out)
    assert(bounced.ok,bounced.reason or tostring(bounced.detail and bounced.detail.ended))
    assert(bounced.result.bounce and bounced.result.code=="blank" and bounced.result.retreat_guid==x and bounced.result.rout_guid==nil,bounced.reason)
    if mode=="boxed" then
        assert(bounced.result.eliminated_guid==x and bounced.result.path.surrendered and bounced.result.actual_final_hex==rx
            and #bounced.result.actual_path==1 and bounced.result.actual_path[1]==rx,bounced.reason)
    elseif mode=="drift" then
        assert(bounced.result.eliminated_guid==x and bounced.result.actual_final_hex==n1 and #bounced.result.actual_path==2
            and bounced.result.actual_path[2]==n1 and bounced.result.path.retreat_loss<5
            and bounced.result.path.path[1]==rx and bounced.result.path.path[2]==n1,bounced.reason)
    else
        assert(bounced.result.eliminated_guid==nil and bounced.result.actual_final_hex==n1
            and bounced.result.path.path[1]==rx and bounced.result.path.path[2]==n1,bounced.reason)
    end
    confirm("Blue",bounced)
    if mode=="rout" then
        assert(ad.positions[x]==n1 and ad.ruleUnits[x].state=="good" and ad.ruleUnits[x].strength>0)
        st=LAB.grandCavalryChargeStatus(id)
        assert(st.ok and st.stage=="grand_bounce_morale_pending" and st.current_target==e,st.reason)
        local morale={id=id,target=e,context_reviewed=true,evidence="fictional actual failed bounce morale",dice=11,modifiers={}}
        confirm("Blue",LAB.presentGrandCavalryChargeBounceMorale("Blue",morale))
        st=LAB.grandCavalryChargeStatus(id)
        assert(st.ok and st.stage=="grand_bounce_rout_pending" and st.current_target==e,st.reason)
        local aroundN1={}
        for _,s in ipairs({"E","SE","SW","W","NW","NE"}) do aroundN1[LAB.coords.neighbor(n1,s,grid)]=true end
        local routMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
            terrain=function(h)return {terrain=aroundN1[h] and "Forest" or "Clear",sub=""}end,
            crossing=function(from,to)
                if from==n1 then return steep() end
                return retreatMap.crossing(from,to)
            end}
        local rout={id=id,target=e,context_reviewed=true,evidence="fictional boxed PGD rout",choices={},map=routMap}
        local routedReceipt=LAB.presentGrandCavalryChargeBounceRout("Blue",rout)
        assert(routedReceipt.ok and routedReceipt.result.bounce and routedReceipt.result.code=="blank"
            and routedReceipt.result.rout_guid==x and routedReceipt.result.eliminated_guid==x
            and routedReceipt.result.path.surrendered and routedReceipt.result.actual_final_hex==n1
            and #routedReceipt.result.actual_path==1 and routedReceipt.result.path.path[1]==n1,
            routedReceipt.reason or tostring(routedReceipt.detail and routedReceipt.detail.ended))
        confirm("Blue",routedReceipt)
        assert(ad.positions[x]==n1 and ad.ruleUnits[x].strength==0 and ad.ruleUnits[x].state=="pgd")
    end
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_bounce_removal_pending" and st.current_target==e and st.removed_guid==x,st.reason or tostring(st.stage))
    assert(ad.positions[x]==(mode=="boxed" and rx or n1) and ad.ruleUnits[x].strength==0)
    assert(onLoad(onSave()).ok)
    objects[x].position={x=-100000,z=-100000,y=1};confirm("Blue",LAB.presentElimination("Blue",x))
    assert(ad.ruleUnits[x].strength==0 and ad.ruleUnits[x].removed)
    assert(onLoad(onSave()).ok)
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_apply_results_pending" and st.current_target==f,st.reason or tostring(st.stage))
    local function used(except)
        local u={}
        for guid,pos in pairs(ad.positions) do if guid~=except and pos then u[pos]=true end end
        return u
    end
    local function score(hex)
        local total=0
        for _,src in ipairs({e,f}) do
            local pos=ad.positions[src]
            if pos then local r=LAB.coords.route(hex,pos,grid);total=total+(r.ok and r.steps or 0) end
        end
        return total
    end
    local function resolveChoices(present,req,riderGuid)
        local actual=present("Blue",req)
        for _=1,40 do
            if actual.ok then return actual end
            assert(actual.detail and actual.detail.options and #actual.detail.options>0,actual.reason or tostring(actual.detail and actual.detail.ended))
            local choices={}
            for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
            local blocked=used(riderGuid)
            local chosen,best
            for _,option in ipairs(actual.detail.options) do
                if not blocked[option.next_hex] then
                    local s=score(option.next_hex)
                    if not best or s>best then chosen,best=option.next_hex,s end
                end
            end
            assert(chosen,"actual empty grand bounce choice")
            choices[#choices+1]=chosen;req.choices=choices
            actual=present("Blue",req)
        end
        return actual
    end
    local out2={id=id,target=f,context_reviewed=true,evidence="fictional second blank bounce after fatal first",choices={},map=moveMap}
    local bounced2=resolveChoices(LAB.presentGrandCavalryChargeOutcome,out2,y)
    assert(bounced2.ok and bounced2.result.bounce and bounced2.result.rout_guid==nil and bounced2.result.budget==4
        and bounced2.result.path.total_cost==4,bounced2.reason or tostring(bounced2.detail and bounced2.detail.ended))
    confirm("Blue",bounced2)
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_bounce_morale_pending" and st.current_target==f,st.reason)
    local morale2={id=id,target=f,context_reviewed=true,evidence="fictional actual special leader",dice=66,modifiers={}}
    confirm("Blue",LAB.presentGrandCavalryChargeBounceMorale("Blue",morale2))
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_regroup_pending",st.reason)
    local rg={id=id,paths={},zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional fatal bounce rider removed",map=ground}
    local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",rg)
    assert(regrouped.ok and regrouped.result.decisions[x]==nil and regrouped.result.decisions[y].ineligible
        and regrouped.result.decisions[y].reason=="bounce",regrouped.reason);confirm("Blue",regrouped)
    local fin={id=id,evidence="fictional fatal blank readiness markers",marker_flipped={[x]=false,[y]=true}}
    local finished=LAB.presentGrandCavalryChargeFinish("Blue",fin)
    assert(finished.ok,finished.reason);confirm("Blue",finished)
    local done=LAB.grandCavalryChargeStatus(id)
    assert(done.ok and done.stage=="complete" and ad.ruleUnits[x].removed and ad.ruleUnits[y].state=="disorder"
        and ad.ruleUnits[y].readiness=="exhausted" and not ad.ruleUnits[y].charge_active
        and not ad.ruleUnits[e].charge_targeted and not ad.ruleUnits[f].charge_targeted,done.reason)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
    print("PASS grand two blank contacts with fatal first bounce ("..mode.."): pending removal, physical removal, second bounce, group finish")
end
multiGrandBlankFatal("boxed")
multiGrandBlankFatal("drift")
multiGrandBlankFatal("rout")
end

-- #97 19.16.8/19.16.10/19.16.11：三路并列独立接触，按参与者顺序逐目标
-- 抵抗/防御火力/近战/结果，全部完成后才推进、重整与收尾。
do
local function multiGrandThree(case)
    local codes={}
    for c in case:gmatch("[^%-]+") do codes[#codes+1]=c end
    assert(#codes==3,case)
    local hasBlank=false
    for _,c in ipairs(codes) do if c=="blank" then hasBlank=true end end
    local id="grand-three-"..case
    local x,y,z,l,e,f,g="multi3-a","multi3-b","multi3-c","multi3-leader","multi3-t1","multi3-t2","multi3-t3"
    local startA="012.012"
    local startB=LAB.coords.neighbor(startA,"E",grid)
    local startC=LAB.coords.neighbor(startB,"E",grid)
    local function lane(h,n) for _=1,n do h=LAB.coords.neighbor(h,"SE",grid) end return h end
    local aHex,bHex,cHex=lane(startA,10),lane(startB,8),lane(startC,6)
    local ux,uy,uz=rider(),rider(),rider()
    for i,u in ipairs({ux,uy,uz}) do
        u.cavalry_class="heavy";u.printed_movement=12;u.printed_melee=codes[i]=="DS" and 200 or 1
        u.facing={front={"SE","NE"}}
    end
    ux.id=x;ux.hex=startA;uy.id=y;uy.hex=startB;uz.id=z;uz.hex=startC
    local ue,uf,ug=target(),target(),target()
    for _,u in ipairs({ue,uf,ug}) do
        u.facing={front={"E","NE"},rear={"W","SW"},flank={"NW","SE"}};u.morale=21
    end
    ue.id=e;ue.hex=aHex;uf.id=f;uf.hex=bHex;ug.id=g;ug.hex=cHex
    local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startB,state="good",strength=0,points=0}
    local positions={[x]=startA,[y]=startB,[z]=startC,[l]=startB,[e]=aHex,[f]=bHex,[g]=cHex}
    local units={[x]=ux,[y]=uy,[z]=uz,[l]=ul,[e]=ue,[f]=uf,[g]=ug}
    local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local cmd=LAB.command.newState({cp={FR=1,RU=0}})
    local mu=LAB.command.createMU(cmd,{id="multi3-mu",side="FR",leader={id=l,kind="leader"},
        members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=z,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
    assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
    assert(LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"}).ok)
    local ground={terrain=function()return {terrain="Clear",sub=""}end,crossing=function()
        return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0} end}
    local moveMap={sides=retreatMap.sides,neighbour=retreatMap.neighbour,exists=retreatMap.exists,
        terrain=function(hex)
            for _,src in ipairs({aHex,bHex,cHex}) do
                local r=LAB.coords.route(hex,src,grid)
                if not r.ok or r.steps<15 then return {terrain="Clear",sub=""} end
            end
            return {terrain="Cultivated",sub=""}
        end,crossing=retreatMap.crossing}
    local function confirm(side,res)
        assert(res.ok,res.reason or "actual grand transaction failed")
        assert(labPanelClick(side,res.action_id.."|option:apply","labBtn1").writeback.ok)
    end
    local declaration=LAB.presentGrandCavalryCharge("Blue",{id=id,mu_id="multi3-mu",leader=l,leader_stack=y,direction="SE",
        participants={x,y,z},keep_readiness={[x]=false,[y]=false,[z]=false},command_state=cmd,context_reviewed=true,evidence="fictional actual three lanes",map=ground})
    assert(declaration.ok and #declaration.result.potential_targets==3,declaration.reason);confirm("Blue",declaration)
    local tick={id=id,sequence=1,command_state=cmd,zones={},context_reviewed=true,evidence="fictional actual synchronized three lanes",map=ground}
    for i=1,10 do
        tick.sequence=i
        -- 19.16.1/13.1.6：中军将领随中骑停驻后，在 x 继续前出一格时
        -- 显式移到旧中骑格，继续与前进中的骑兵相邻。
        tick.leader_to=(i==9) and lane(startA,8) or nil
        local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(step.ok,tostring(step.reason).." / "..tostring(step.detail));confirm("Blue",step)
        if i==6 then
            assert(ad.ruleUnits[z].charge_contact and not ad.ruleUnits[y].charge_contact and not ad.ruleUnits[x].charge_contact)
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
            assert(not LAB.presentGrandCavalryChargeResist("Red",{id=id,target=e,dice=66,defensive_die=3,context_reviewed=true,evidence="fictional early resist",modifiers={},map=ground}).ok)
        elseif i==8 then
            assert(ad.ruleUnits[y].charge_contact and not ad.ruleUnits[x].charge_contact)
            assert(LAB.grandCavalryChargeStatus(id).stage=="grand_movement")
        end
    end
    local st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.multi_contact and st.stage=="grand_melee_pending" and st.current_target==e and #st.contact_groups==3,st.reason)
    assert(ad.positions[x]==lane(startA,9) and ad.positions[y]==lane(startB,7) and ad.positions[z]==lane(startC,5))
    local rr={id=id,target=e,dice=66,defensive_die=3,context_reviewed=true,evidence="fictional each genuine defender",modifiers={},map=ground}
    assert(not LAB.presentGrandCavalryChargeResist("Red",{id=id,target=g,dice=66,defensive_die=3,context_reviewed=true,evidence="fictional target out of order",modifiers={},map=ground}).ok)
    assert(not LAB.presentGrandCavalryChargeResist("Blue",rr).ok)
    for idx,guid in ipairs({e,f,g}) do
        rr.target=guid
        local r=LAB.presentGrandCavalryChargeResist("Red",rr)
        assert(r.ok and r.result.target==guid and r.result.rider==({x,y,z})[idx]
            and r.result.morale.results[1].total_modifier==-24,r.reason);confirm("Red",r)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeResist("Red",rr).duplicate)
        st=LAB.grandCavalryChargeStatus(id)
        if idx==1 then
            assert(st.stage=="grand_melee_pending" and st.current_target==f,st.reason)
            assert(not LAB.presentGrandCavalryChargeResist("Red",{id=id,target=g,dice=66,defensive_die=3,context_reviewed=true,evidence="fictional still out of order",modifiers={},map=ground}).ok)
        elseif idx==2 then
            assert(st.stage=="grand_melee_pending" and st.current_target==g,st.reason)
        else
            assert(st.stage=="grand_defensive_fire_pending" and st.current_target==e,st.reason)
        end
    end
    local shot={id=id,target=e,fire=false,additional_dice_shift=0,context_reviewed=true,evidence="fictional each actual flank",map=ground}
    assert(not LAB.presentGrandCavalryChargeDefensiveFire("Red",{id=id,target=f,fire=false,additional_dice_shift=0,context_reviewed=true,evidence="fictional fire out of order",map=ground}).ok)
    for _,guid in ipairs({e,f,g}) do
        shot.target=guid
        local fired=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot);confirm("Red",fired)
        assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).duplicate)
    end
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_melee_roll_pending" and st.current_target==e,st.reason)
    local function meleeDie(c) return c=="DS" and 66 or c=="blank" and 44 or 11 end
    local ms={id=id,target=e,dice=11,time_of_day="day",context_reviewed=true,evidence="fictional independent actual three melee"}
    for idx,guid in ipairs({e,f,g}) do
        ms.target=guid;ms.dice=meleeDie(codes[idx])
        local ml=LAB.presentGrandCavalryChargeMelee("Blue",ms)
        assert(ml.ok and ml.result.code==codes[idx] and ml.result.straight_charge_hexes==({10,8,6})[idx],ml.reason or (ml.result and ml.result.code))
        confirm("Blue",ml)
    end
    st=LAB.grandCavalryChargeStatus(id)
    assert(st.ok and st.stage=="grand_apply_results_pending" and st.current_target==e,st.reason)
    local function used(except)
        local u={}
        for guid,pos in pairs(ad.positions) do if guid~=except and pos then u[pos]=true end end
        return u
    end
    local function score(hex)
        local total=0
        for _,src in ipairs({e,f,g}) do
            local pos=ad.positions[src]
            if pos then local r=LAB.coords.route(hex,pos,grid);total=total+(r.ok and r.steps or 0) end
        end
        return total
    end
    local function resolveChoices(present,req,riderGuid)
        local actual=present("Blue",req)
        for _=1,40 do
            if actual.ok then return actual end
            assert(actual.detail and actual.detail.options and #actual.detail.options>0,actual.reason or tostring(actual.detail and actual.detail.ended))
            local choices={}
            for i=2,#actual.detail.path do choices[#choices+1]=actual.detail.path[i] end
            local blocked=used(riderGuid)
            local chosen,best
            for _,option in ipairs(actual.detail.options) do
                if not blocked[option.next_hex] then
                    local s=score(option.next_hex)
                    if not best or s>best then chosen,best=option.next_hex,s end
                end
            end
            assert(chosen,"actual empty grand bounce choice")
            choices[#choices+1]=chosen;req.choices=choices
            actual=present("Blue",req)
        end
        return actual
    end
    for idx,guid in ipairs({e,f,g}) do
        local code=codes[idx];local riderGuid=({x,y,z})[idx]
        st=LAB.grandCavalryChargeStatus(id)
        assert(st.ok and st.stage=="grand_apply_results_pending" and st.current_target==guid,st.reason)
        if code=="DS" or code=="AS" then
            local side=code=="DS" and "Red" or "Blue"
            local gone=code=="DS" and guid or riderGuid
            local out={id=id,target=guid,context_reviewed=true,evidence="fictional actual three surrender"}
            assert(not LAB.presentGrandCavalryChargeOutcome(side=="Blue" and "Red" or "Blue",out).ok)
            confirm(side,LAB.presentGrandCavalryChargeOutcome(side,out))
            st=LAB.grandCavalryChargeStatus(id)
            assert(st.ok and st.stage=="grand_surrender_removal_pending" and st.removed_guid==gone,st.reason)
            assert(not LAB.presentElimination(side,gone).ok)
            objects[gone].position={x=-100000,z=-100000,y=1}
            confirm(side,LAB.presentElimination(side,gone))
            assert(ad.ruleUnits[gone].strength==0 and ad.ruleUnits[gone].removed)
            assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome(side,out).duplicate)
        elseif code=="blank" then
            local out={id=id,target=guid,context_reviewed=true,evidence="fictional actual three blank bounce",choices={},map=moveMap}
            assert(not LAB.presentGrandCavalryChargeOutcome("Red",out).ok)
            local bounced=resolveChoices(LAB.presentGrandCavalryChargeOutcome,out,riderGuid)
            assert(bounced.ok and bounced.result.bounce and bounced.result.rout_guid==nil and bounced.result.retreat_guid==riderGuid
                and bounced.result.budget==4 and bounced.result.path.total_cost==4 and #bounced.result.actual_zones>=2,bounced.reason)
            confirm("Blue",bounced)
            assert(ad.positions[riderGuid]==bounced.result.path.final_hex and ad.ruleUnits[riderGuid].state=="good" and ad.ruleUnits[riderGuid].charge_active)
            st=LAB.grandCavalryChargeStatus(id)
            assert(st.ok and st.stage=="grand_bounce_morale_pending" and st.current_target==guid,st.reason)
            assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeOutcome("Blue",out).duplicate)
            local morale={id=id,target=guid,context_reviewed=true,evidence="fictional actual special leader",dice=66,modifiers={}}
            local check=LAB.presentGrandCavalryChargeBounceMorale("Blue",morale)
            assert(check.ok and check.result.passed,check.reason);confirm("Blue",check)
            assert(ad.ruleUnits[riderGuid].state=="disorder" and ad.ruleUnits[riderGuid].charge_active)
        end
    end
    st=LAB.grandCavalryChargeStatus(id)
    local advanceMap=hasBlank and moveMap or ground
    local dsCount=0;for _,c in ipairs(codes) do if c=="DS" then dsCount=dsCount+1 end end
    if dsCount==0 then
        assert(st.ok and st.stage=="grand_regroup_pending",st.reason)
    else
        assert(st.ok and st.stage=="grand_advance_pending" and st.current_target==e,st.reason)
        local adv={id=id,target=e,context_reviewed=true,evidence="fictional actual three vacancy",zones={},charge_zone_clear=true,map=advanceMap}
        assert(not LAB.presentGrandCavalryChargeAdvance("Blue",{id=id,target=f,context_reviewed=true,evidence="fictional wrong advance order",zones={},charge_zone_clear=true,map=advanceMap}).ok)
        for idx,guid in ipairs({e,f,g}) do
            if codes[idx]=="DS" then
                local riderGuid=({x,y,z})[idx]
                adv.target=guid
                local entered=LAB.presentGrandCavalryChargeAdvance("Blue",adv)
                assert(entered.ok and entered.result.pursuit=="target_removed_no_pursuit",entered.reason)
                if hasBlank then
                    assert(#entered.result.automatic_zones==2 and #entered.result.surviving_influence_sources==1
                        and entered.result.surviving_influence_sources[1]==f,entered.reason)
                else
                    assert(#entered.result.automatic_zones==0 and #entered.result.surviving_influence_sources==0,entered.reason)
                end
                confirm("Blue",entered)
                assert(ad.positions[riderGuid]==({aHex,bHex,cHex})[idx] and ad.ruleUnits[riderGuid].state=="disorder")
                assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeAdvance("Blue",adv).duplicate)
            end
        end
        st=LAB.grandCavalryChargeStatus(id)
        assert(st.ok and st.stage=="grand_regroup_pending",st.reason)
    end
    local paths={}
    for idx,c in ipairs(codes) do if c=="DS" then paths[({x,y,z})[idx]]={} end end
    local rg={id=id,paths=paths,zones={},charge_zone_clear=true,context_reviewed=true,evidence="fictional actual three winners decline regroup",map=advanceMap}
    local regrouped=LAB.presentGrandCavalryChargeRegroup("Blue",rg)
    assert(regrouped.ok,regrouped.reason)
    for idx,c in ipairs(codes) do
        local guid=({x,y,z})[idx]
        if c=="DS" then assert(regrouped.result.decisions[guid] and regrouped.result.decisions[guid].rules,regrouped.reason) end
        if c=="blank" then assert(regrouped.result.decisions[guid].ineligible and regrouped.result.decisions[guid].reason=="bounce",regrouped.reason) end
        if c=="AS" then assert(regrouped.result.decisions[guid]==nil,regrouped.reason) end
    end
    confirm("Blue",regrouped)
    local flipped={}
    for idx,c in ipairs(codes) do flipped[({x,y,z})[idx]]=(c~="AS") end
    local fin={id=id,evidence="fictional actual three readiness markers",marker_flipped=flipped}
    local finished=LAB.presentGrandCavalryChargeFinish("Blue",fin)
    assert(finished.ok,finished.reason);confirm("Blue",finished)
    local done=LAB.grandCavalryChargeStatus(id)
    assert(done.ok and done.stage=="complete",done.reason)
    for idx,c in ipairs(codes) do
        local riderGuid,targetGuid=({x,y,z})[idx],({e,f,g})[idx]
        if c=="AS" then
            assert(ad.ruleUnits[riderGuid].removed and not ad.ruleUnits[riderGuid].charge_active)
        else
            assert(ad.ruleUnits[riderGuid].state=="disorder" and ad.ruleUnits[riderGuid].readiness=="exhausted"
                and not ad.ruleUnits[riderGuid].charge_active and not ad.ruleUnits[riderGuid].charge_contact)
        end
        if c=="DS" then assert(ad.ruleUnits[targetGuid].removed) end
        if c=="blank" then assert(not ad.ruleUnits[targetGuid].removed and ad.ruleUnits[targetGuid].strength==5) end
        assert(not ad.ruleUnits[targetGuid].charge_targeted)
    end
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeFinish("Blue",fin).duplicate)
    print("PASS grand three independent lanes "..case..": ordered resistance/fire/melee/outcomes, all real influences, regroup and finish")
end
multiGrandThree("DS-DS-DS")
multiGrandThree("AS-AS-AS")
multiGrandThree("DS-blank-DS")
end

-- #97 19.6 抵抗修正：大冲锋骑兵自高地冲下 -3，调用方已审阅的一般士气
-- 修正可登记，19.16.10 仍忽略骑兵类型修正；4.47 陡坡接触被拒绝。
do
    local id="grand-hill-resist"
    local x,y,l,e="hill-rider-a","hill-rider-b","hill-leader","hill-enemy"
    local startA="012.012"
    local startB=LAB.coords.neighbor(startA,"E",grid)
    local dir="SE"
    local function lane(h,n) for _=1,n do h=LAB.coords.neighbor(h,dir,grid) end return h end
    local yStop,targetHex=lane(startB,1),lane(startB,2)
    local ux,uy=rider(),rider()
    for _,u in ipairs({ux,uy}) do
        u.cavalry_class="heavy";u.printed_movement=12
        u.facing={front={"SE","NE"}}
    end
    ux.id=x;ux.hex=startA;uy.id=y;uy.hex=startB
    local ue=target();ue.id=e;ue.hex=targetHex;ue.morale=21
    ue.facing={front={"NW","SE"},rear={"E","W"},flank={"NE","SW"}}
    local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
    local positions={[x]=startA,[y]=startB,[l]=startA,[e]=targetHex}
    local units={[x]=ux,[y]=uy,[l]=ul,[e]=ue}
    local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local cmd=LAB.command.newState({cp={FR=1,RU=0}})
    local mu=LAB.command.createMU(cmd,{id="hill-mu",side="FR",leader={id=l,kind="leader"},
        members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
    assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
    assert(LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"}).ok)
    local function flat(from,to)
        if from==targetHex and to==yStop then
            return {known=true,side="NW",slope=1,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
        end
        return {known=true,side="SE",slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
    end
    local ground={terrain=function()return {terrain="Clear",sub=""}end,
        crossing=function(from,to)
            if from==yStop and to==targetHex then
                return {known=true,side="SE",slope=1,uphill=false,downhill=true,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
            end
            return flat(from,to)
        end}
    local function confirm(side,res)
        assert(res.ok,res.reason or "actual grand transaction failed")
        assert(labPanelClick(side,res.action_id.."|option:apply","labBtn1").writeback.ok)
    end
    local declaration=LAB.presentGrandCavalryCharge("Blue",{id=id,mu_id="hill-mu",leader=l,leader_stack=x,direction=dir,
        participants={x,y},keep_readiness={[x]=false,[y]=false},command_state=cmd,context_reviewed=true,
        evidence="fictional actual lanes with a gentle downhill contact edge",map=ground})
    assert(declaration.ok,declaration.reason);confirm("Blue",declaration)
    local tick={id=id,sequence=1,command_state=cmd,zones={},context_reviewed=true,
        evidence="fictional actual synchronized lanes",map=ground}
    local first=LAB.presentGrandCavalryChargeStep("Blue",tick)
    assert(first.ok,tostring(first.reason).." / "..tostring(first.detail));confirm("Blue",first)
    assert(ad.positions[x]==lane(startA,1) and ad.positions[y]==yStop)
    tick.sequence=2
    local contact=LAB.presentGrandCavalryChargeStep("Blue",tick)
    assert(contact.ok,tostring(contact.reason).." / "..tostring(contact.detail));confirm("Blue",contact)
    assert(ad.positions[y]==yStop and ad.ruleUnits[y].charge_contact and ad.ruleUnits[e].charge_targeted)
    assert(contact.result.progress.contacts[y].target==e and contact.result.progress.contacts[y].entry_cost==3
        and ad.positions[x]==lane(startA,2))
    for i=3,12 do
        tick.sequence=i
        local step=LAB.presentGrandCavalryChargeStep("Blue",tick)
        assert(step.ok,tostring(step.reason).." / "..tostring(step.detail));confirm("Blue",step)
    end
    assert(ad.positions[x]==lane(startA,12) and LAB.grandCavalryChargeStatus(id).stage=="grand_melee_pending")
    local rr={id=id,target=e,dice=42,defensive_die=3,context_reviewed=true,
        evidence="fictional actual downhill frontal contact",modifiers={},map=ground}
    assert(not LAB.presentGrandCavalryChargeResist("Blue",rr).ok)
    rr.modifiers={{source="cavalry_type",value=-9}}
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok)
    rr.modifiers={}
    rr.map={terrain=ground.terrain,crossing=function(from,to)
        if from==yStop and to==targetHex then
            return {known=true,side="SE",slope=1,uphill=false,downhill=false,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
        end
        return ground.crossing(from,to)
    end}
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok)
    rr.map={terrain=ground.terrain,crossing=function(from,to)
        if from==yStop and to==targetHex then
            return {known=true,side="SE",slope=2,uphill=false,downhill=true,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}
        end
        return ground.crossing(from,to)
    end}
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok)
    rr.map=ground
    rr.modifiers={{source="commander_morale_20_1",value=3}}
    local resisted=LAB.presentGrandCavalryChargeResist("Red",rr)
    assert(resisted.ok,resisted.reason)
    assert(resisted.result.direction=="front" and resisted.result.higher_ground==true
        and resisted.result.morale.results[1].total_modifier==-12 and resisted.result.resistance.passed
        and resisted.result.resistance.firepower_multiplier==2,resisted.reason)
    local higherSeen=false
    for _,m in ipairs(resisted.result.morale.results[1].modifiers) do
        if m.source=="cavalry_charge_higher_ground_19_6" and m.value==-3 and m.rules=="19.6" then higherSeen=true end
    end
    assert(higherSeen,"higher ground -3 must be an applied morale reason")
    assert(not LAB.presentGrandCavalryChargeResist("Blue",rr).ok)
    confirm("Red",resisted)
    assert(LAB.grandCavalryChargeStatus(id).stage=="grand_defensive_fire_pending"
        and ad.ruleUnits[e].state=="good")
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeResist("Red",rr).duplicate)
    local kept=rr.modifiers;rr.modifiers={}
    assert(not LAB.presentGrandCavalryChargeResist("Red",rr).ok);rr.modifiers=kept
    local shot={id=id,fire=true,dice=11,context_reviewed=true,evidence="fictional gentle slope defensive fire",
        additional_dice_shift=0,map=ground}
    assert(not LAB.presentGrandCavalryChargeDefensiveFire("Blue",shot).ok)
    local fired=LAB.presentGrandCavalryChargeDefensiveFire("Red",shot)
    assert(fired.ok,fired.reason)
    confirm("Red",fired)
    assert(ad.ruleUnits[y].strength==5 and fired.result.losses==0
        and LAB.grandCavalryChargeStatus(id).stage=="grand_melee_roll_pending",
        "strength="..tostring(ad.ruleUnits[y].strength).." stage="..tostring(LAB.grandCavalryChargeStatus(id).stage)
        .." losses="..tostring(fired.result.losses).." firepower="..tostring(fired.result.firepower))
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeDefensiveFire("Red",shot).duplicate)
    print("PASS grand gentle downhill contact: higher ground -3, reviewed general modifiers, cavalry-type rejection, slope defensive fire")
end
do
    -- Title rule 4.9.1: contact edge itself cannot be a steep slope hexside.
    local id="ordinary-steep-contact"
    ad,p=install()
    local steep={terrain=map.terrain,crossing=function(from,to)
        if from==h1 and to==h2 then
            return {known=true,slope=2,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0}
        end
        return map.crossing(from,to)
    end}
    local declared=LAB.presentCavalryCharge("Blue",declaration(id))
    assert(declared.ok,declared.reason)
    assert(labPanelClick("Blue",declared.action_id.."|option:apply","labBtn1").writeback.ok)
    local mv=path(id);mv.map=steep;mv.evidence="fictional steep slope contact edge"
    local bad=LAB.presentCavalryChargeMove("Blue",mv)
    assert(not bad.ok and bad.reason=="charge_steep_slope_forbidden_4_47",bad.reason)
    assert(ad.positions[a]==h0 and not ad.ruleUnits[a].charge_contact and not ad.ruleUnits[b].charge_targeted)
    print("PASS ordinary charge steep-slope contact rejected")
end
do
    -- 19.7 / 19.16.5: defender declared a grand-square attempt during the
    -- grand charge movement window. One stack attempt; PGD stays pending.
    local function setupSquare(id,multi)
        local x,y,l,e,e2="sq-rider-a","sq-rider-b","sq-leader","sq-enemy","sq-enemy-2"
        local startA="022.022"
        local startB=LAB.coords.neighbor(startA,"E",grid)
        local dir="SE"
        local function lane(start,n)
            local hex=start
            for i=1,n do hex=LAB.coords.neighbor(hex,dir,grid) end
            return hex
        end
        local enemyHex=lane(startB,1)
        local ux,uy=rider(),rider()
        for _,u in ipairs({ux,uy}) do
            u.id=nil;u.hex=nil;u.cavalry_class="heavy";u.printed_movement=12
            u.facing={front={"SE","NE"}}
        end
        ux.id=x;ux.hex=startA;uy.id=y;uy.hex=startB
        local ue=target();ue.id=e;ue.hex=enemyHex;ue.nationality="俄国"
        ue.facing={front={"NW","SE"},rear={"E","W"},flank={"NE","SW"}}
        local ue2=target();ue2.id=e2;ue2.hex=enemyHex;ue2.nationality="俄国";ue2.strength=3;ue2.points=3;ue2.base=3
        local extra
        if multi then
            extra=LAB.coords.neighbor(enemyHex,"SE",grid)
            ue.cells={enemyHex,extra};ue.multi_hex=true;ue.deployed_hexes=2
        end
        local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
        local positions={[x]=startA,[y]=startB,[l]=startA,[e]=enemyHex}
        local units={[x]=ux,[y]=uy,[l]=ul,[e]=ue}
        if not multi then positions[e2]=enemyHex;units[e2]=ue2 end
        local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
        local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
            runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
        local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
            setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
        local cmd=LAB.command.newState({cp={FR=1,RU=0}})
        local mu=LAB.command.createMU(cmd,{id="sq-mu",side="FR",leader={id=l,kind="leader"},
            members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
        assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
        assert(LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"}).ok)
        local ground={terrain=function()return {terrain="Clear",sub=""}end,
            crossing=function()return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}end}
        local d=LAB.presentGrandCavalryCharge("Blue",{id=id,mu_id="sq-mu",leader=l,leader_stack=x,direction=dir,
            participants={x,y},keep_readiness={[x]=false,[y]=false},command_state=cmd,context_reviewed=true,
            evidence="fictional actual grand charge lanes beside an infantry stack",map=ground})
        assert(d.ok,d.reason)
        assert(labPanelClick("Blue",d.action_id.."|option:apply","labBtn1").writeback.ok)
        return {ad=ad,p=p,ground=ground,x=x,y=y,l=l,e=e,e2=e2,startA=startA,startB=startB,enemyHex=enemyHex,extra=extra}
    end

    local f=setupSquare("grand-square-disorder")
    local spec={id="grand-square-disorder",sequence=1,unit=f.e,dice=45,los=true,los_rider=f.y,
        context_reviewed=true,evidence="fictional clear LOS to nearest charging squadron",modifiers={}}
    assert(not LAB.presentGrandCavalryChargeSquareFormation("Blue",spec).ok)
    spec.los_rider=f.x
    local bad=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(not bad.ok and bad.reason=="reviewed square formation LOS rider must be a nearest active charger",bad.reason)
    spec.los_rider=f.y;spec.modifiers={{source="grand_charge_19_16_5",value=6}}
    bad=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(not bad.ok and bad.reason=="reviewed grand square formation modifiers required",bad.reason)
    spec.modifiers={{source="lancer_stack_19_7",value=6}}
    bad=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(not bad.ok and bad.reason=="reviewed grand square formation modifiers required",bad.reason)
    spec.modifiers={{source="leader_stack",value=-6},{source="leader_stack",value=-6}}
    bad=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(not bad.ok and bad.reason=="reviewed grand square formation modifiers required",bad.reason)
    spec.modifiers={}
    spec.dice=56
    local pgd=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(pgd.ok and pgd.pgd_pending and pgd.result.status=="pgd_pending" and pgd.result.outcome=="pgd",
        pgd.reason or tostring(pgd.detail))
    assert(f.ad.ruleUnits[f.e].state=="good" and f.ad.ruleUnits[f.e2].state=="good")
    assert(labPanelClick("Red",pgd.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(spec.id).stage=="grand_square_pgd_pending")
    spec.dice=45
    bad=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(not bad.ok,"PGD outcome must lock the stack against changing dice")
    assert(f.ad.ruleUnits[f.e].state=="good" and f.ad.ruleUnits[f.e2].state=="good")
    assert(onLoad(onSave()).ok and not LAB.presentGrandCavalryChargeSquareFormation("Red",spec).ok)
    assert(LAB.grandCavalryChargeStatus(spec.id).stage=="grand_square_pgd_pending")
    print("PASS grand square formation: +6 shift, nearest LOS rider, duplicate/one-shot modifier rejection, locked PGD and save lock")

    f=setupSquare("grand-square-disorder-2")
    spec={id="grand-square-disorder-2",sequence=1,unit=f.e,dice=45,los=true,los_rider=f.y,
        context_reviewed=true,evidence="fictional clear LOS to nearest charging squadron",modifiers={}}
    local disorder=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(disorder.ok,disorder.reason or tostring(disorder.detail))
    assert(disorder.result.outcome=="disorder" and disorder.result.dice_shift==6 and disorder.result.distance==1
        and disorder.result.nationality=="俄国")
    assert(labPanelClick("Red",disorder.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(f.ad.ruleUnits[f.e].state=="disorder" and f.ad.ruleUnits[f.e2].state=="disorder"
        and f.ad.ruleUnits[f.e].formation=="line")
    assert(LAB.grandCavalryChargeStatus(spec.id).stage=="grand_movement"
        and LAB.grandCavalryChargeStatus(spec.id).sequence==1)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeSquareFormation("Red",spec).duplicate)
    spec.sequence=2;spec.dice=22
    bad=LAB.presentGrandCavalryChargeSquareFormation("Red",spec)
    assert(not bad.ok,tostring(bad.reason))
    print("PASS grand square formation: stack-wide disorder, shared movement sequence untouched, save replay")

    local g=setupSquare("grand-square-formed")
    local form={id="grand-square-formed",sequence=1,unit=g.e,dice=25,los=true,los_rider=g.y,
        context_reviewed=true,evidence="fictional clear LOS square roll with title modifier",modifiers={}}
    local formed=LAB.presentGrandCavalryChargeSquareFormation("Red",form)
    assert(formed.ok,formed.reason or tostring(formed.detail))
    assert(formed.result.outcome=="square" and formed.result.checked.range.to==36
        and formed.result.checked.trace.modified_dice==35)
    assert(labPanelClick("Red",formed.action_id.."|option:apply","labBtn1").writeback.ok)
    for _,guid in ipairs({g.e,g.e2}) do
        assert(g.ad.ruleUnits[guid].formation=="square" and g.ad.ruleUnits[guid].state=="good"
            and type(g.ad.ruleUnits[guid].facing)=="table" and g.ad.ruleUnits[guid].facing.all_around==true)
    end
    assert(LAB.grandCavalryChargeStatus(form.id).stage=="grand_movement"
        and LAB.grandCavalryChargeStatus(form.id).sequence==1)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeSquareFormation("Red",form).duplicate)
    print("PASS grand square formation: Russian adjacent column forms square with 19.16.5 +6, all stack infantry patched, movement continues")

    local mq=setupSquare("grand-square-multi-formed",true)
    local multiSpec={id="grand-square-multi-formed",sequence=1,unit=mq.e,dice=25,los=true,los_rider=mq.y,
        context_reviewed=true,evidence="fictional multi-hex line square attempt with chosen collapse hex",modifiers={}}
    local missing=LAB.presentGrandCavalryChargeSquareFormation("Red",multiSpec)
    assert(not missing.ok and missing.reason=="grand square formation multi-hex collapse hex required",missing.reason)
    local invalidSpec={id=multiSpec.id,sequence=1,unit=mq.e,dice=25,los=true,los_rider=mq.y,
        collapse_hex="999.999",context_reviewed=true,evidence=multiSpec.evidence,modifiers={}}
    local invalid=LAB.presentGrandCavalryChargeSquareFormation("Red",invalidSpec)
    assert(not invalid.ok and invalid.reason=="grand square formation collapse hex must be an occupied hex",invalid.reason)
    local multiForm={id=multiSpec.id,sequence=1,unit=mq.e,dice=25,los=true,los_rider=mq.y,
        collapse_hex=mq.extra,context_reviewed=true,evidence=multiSpec.evidence,modifiers={}}
    local mformed=LAB.presentGrandCavalryChargeSquareFormation("Red",multiForm)
    assert(mformed.ok,mformed.reason or tostring(mformed.detail))
    assert(mformed.result.outcome=="square" and mformed.result.multi_hex==true
        and mformed.result.collapse_hex==mq.extra and #mformed.result.occupied_hexes==2
        and mformed.result.occupied_hexes[1]==mq.enemyHex and mformed.result.occupied_hexes[2]==mq.extra,
        tostring(mformed.reason))
    assert(mq.ad.ruleUnits[mq.e].hex==mq.enemyHex and mq.ad.ruleUnits[mq.e].multi_hex==true)
    assert(labPanelClick("Red",mformed.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(mq.ad.positions[mq.e]==mq.extra and mq.ad.ruleUnits[mq.e].hex==mq.extra
        and (type(mq.ad.ruleUnits[mq.e].cells)~="table" or #mq.ad.ruleUnits[mq.e].cells<=1)
        and mq.ad.ruleUnits[mq.e].multi_hex==false and mq.ad.ruleUnits[mq.e].formation=="square"
        and mq.ad.ruleUnits[mq.e].state=="good")
    assert(LAB.grandCavalryChargeStatus(multiForm.id).stage=="grand_movement"
        and LAB.grandCavalryChargeStatus(multiForm.id).sequence==1)
    local loaded=onLoad(onSave())
    assert(loaded.ok,loaded.reason or tostring(loaded.detail))
    local dup=LAB.presentGrandCavalryChargeSquareFormation("Red",multiForm)
    assert(dup.duplicate,dup.reason or tostring(dup.detail))
    print("PASS grand square formation: multi-hex line collapses to chosen occupied hex, physical move and save replay")

    local ma=setupSquare("grand-square-multi-anchor",true)
    ma.ad.spans={[ma.e]={a=ma.enemyHex,b=ma.extra,side="SE",cells={ma.enemyHex,ma.extra}}}
    local anchorSpec={id="grand-square-multi-anchor",sequence=1,unit=ma.e,dice=25,los=true,los_rider=ma.y,
        collapse_hex=ma.enemyHex,context_reviewed=true,evidence="fictional multi-hex line collapses to anchor hex",modifiers={}}
    local anchor=LAB.presentGrandCavalryChargeSquareFormation("Red",anchorSpec)
    assert(anchor.ok and anchor.result.outcome=="square" and anchor.result.collapse_hex==ma.enemyHex,
        anchor.reason or tostring(anchor.detail))
    assert(labPanelClick("Red",anchor.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(ma.ad.positions[ma.e]==ma.enemyHex and ma.ad.ruleUnits[ma.e].hex==ma.enemyHex
        and (type(ma.ad.ruleUnits[ma.e].cells)~="table" or #ma.ad.ruleUnits[ma.e].cells<=1)
        and ma.ad.ruleUnits[ma.e].multi_hex==false and ma.ad.ruleUnits[ma.e].formation=="square"
        and ma.ad.spans[ma.e]==nil)
    assert(LAB.grandCavalryChargeStatus(anchorSpec.id).stage=="grand_movement")
    print("PASS grand square formation: multi-hex line collapses to anchor hex, clears span without hex change")

    local mf=setupSquare("grand-square-multi-disorder",true)
    local multiDis={id="grand-square-multi-disorder",sequence=1,unit=mf.e,dice=45,los=true,los_rider=mf.y,
        context_reviewed=true,evidence="fictional multi-hex line square failure stays in place",modifiers={}}
    local mdis=LAB.presentGrandCavalryChargeSquareFormation("Red",multiDis)
    assert(mdis.ok and mdis.result.outcome=="disorder" and mdis.result.multi_hex==true
        and mdis.result.collapse_hex==nil,mdis.reason or tostring(mdis.detail))
    assert(labPanelClick("Red",mdis.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(mf.ad.ruleUnits[mf.e].state=="disorder" and mf.ad.ruleUnits[mf.e].hex==mf.enemyHex
        and #mf.ad.ruleUnits[mf.e].cells==2 and mf.ad.ruleUnits[mf.e].multi_hex==true
        and mf.ad.ruleUnits[mf.e].formation=="line")
    print("PASS grand square formation: multi-hex disorder stays in place without collapse")

    local mp=setupSquare("grand-square-multi-pgd",true)
    local multiPgd={id="grand-square-multi-pgd",sequence=1,unit=mp.e,dice=56,los=true,los_rider=mp.y,
        context_reviewed=true,evidence="fictional multi-hex line square PGD locks without pre-dice collapse",modifiers={}}
    local mpending=LAB.presentGrandCavalryChargeSquareFormation("Red",multiPgd)
    assert(mpending.ok and mpending.pgd_pending and mpending.result.multi_hex==true
        and #mpending.result.occupied_hexes==2,mpending.reason or tostring(mpending.detail))
    assert(labPanelClick("Red",mpending.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(multiPgd.id).stage=="grand_square_pgd_pending")
    print("PASS grand square formation: multi-hex PGD locks without requiring a pre-roll collapse hex")
end
do
    -- 19.7.2: single-hex infantry in skirmish or march column attempts a
    -- reformed square by one morale test; distance/road/march-column morale
    -- modifiers come from the proofread table and core; PGD stays locked.
    local function setupReformed(id,formation,distance,secondMorale,withSecond,multiCells)
        local x,y,l,e,e2="rf-rider-a","rf-rider-b","rf-leader","rf-enemy","rf-enemy-2"
        local startA="022.022"
        local startB=LAB.coords.neighbor(startA,"E",grid)
        local dir="SE"
        local function lane(start,n)
            local hex=start
            for i=1,n do hex=LAB.coords.neighbor(hex,dir,grid) end
            return hex
        end
        local enemyHex=lane(startB,distance or 1)
        local ux,uy=rider(),rider()
        for _,u in ipairs({ux,uy}) do
            u.id=nil;u.hex=nil;u.cavalry_class="heavy";u.printed_movement=12
            u.facing={front={"SE","NE"}}
        end
        ux.id=x;ux.hex=startA;uy.id=y;uy.hex=startB
        local ue=target();ue.id=e;ue.hex=enemyHex;ue.nationality="俄国";ue.formation=formation
        ue.facing={front={"NW","SE"},rear={"E","W"},flank={"NE","SW"}}
        local ue2=target();ue2.id=e2;ue2.hex=enemyHex;ue2.nationality="俄国";ue2.formation=formation
        ue2.strength=3;ue2.points=3;ue2.base=3
        if secondMorale then ue2.morale=secondMorale end
        local extra
        if multiCells and multiCells>1 then
            local cells={enemyHex};local hex=enemyHex
            for i=2,multiCells do
                hex=LAB.coords.neighbor(hex,"SE",grid)
                cells[#cells+1]=hex
            end
            extra=cells[2]
            ue.cells=cells;ue.multi_hex=true;ue.deployed_hexes=#cells
        end
        local ul={id=l,unitId="mos-FR-5ca077f0a9fc",arm="general",side="FR",hex=startA,state="good",strength=0,points=0}
        local second=withSecond~=false and not (multiCells and multiCells>1)
        local positions={[x]=startA,[y]=startB,[l]=startA,[e]=enemyHex}
        local units={[x]=ux,[y]=uy,[l]=ul,[e]=ue}
        if second then positions[e2]=enemyHex;units[e2]=ue2 end
        if formation=="march_column" and second then positions[e2]=nil;units[e2]=nil end
        local objects={};for guid,h in pairs(positions) do objects[guid]={position=world(h)} end
        local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions=positions,ruleUnits=units,validateObjects=false,
            runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
        local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
            setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
        local cmd=LAB.command.newState({cp={FR=1,RU=0}})
        local mu=LAB.command.createMU(cmd,{id=id.."-mu",side="FR",leader={id=l,kind="leader"},
            members={{id=x,kind="cavalry",in_command=true},{id=y,kind="cavalry",in_command=true},{id=l,kind="leader"}},require_all_members_command=true})
        assert(mu.ok,mu.reason);cmd.phase="movement";cmd.phase_index=2
        assert(LAB.command.takeChit(cmd,{chit_id=mu.chit.id,side="FR"}).ok)
        local ground={terrain=function()return {terrain="Clear",sub=""}end,
            crossing=function()return {known=true,slope=0,river=0,stream=0,bridge=0,ferry=0,road=0,path=0}end}
        local d=LAB.presentGrandCavalryCharge("Blue",{id=id,mu_id=id.."-mu",leader=l,leader_stack=x,direction=dir,
            participants={x,y},keep_readiness={[x]=false,[y]=false},command_state=cmd,context_reviewed=true,
            evidence="fictional actual grand charge lanes beside reformed-square infantry",map=ground})
        assert(d.ok,d.reason)
        assert(labPanelClick("Blue",d.action_id.."|option:apply","labBtn1").writeback.ok)
        return {ad=ad,p=p,ground=ground,x=x,y=y,l=l,e=e,e2=e2,enemyHex=enemyHex,extra=extra}
    end

    local f=setupReformed("grand-reformed-pgd","skirmish",1)
    local spec={id="grand-reformed-pgd",sequence=1,unit=f.e,dice=45,los=true,los_rider=f.y,
        context_reviewed=true,evidence="fictional clear LOS to nearest charging squadron for reformed square"}
    assert(not LAB.presentGrandCavalryChargeReformedSquare("Blue",spec).ok)
    local pgd=LAB.presentGrandCavalryChargeReformedSquare("Red",spec)
    assert(pgd.ok and pgd.pgd_pending and pgd.result.mode=="reformed_square"
        and pgd.result.status=="pgd_pending" and pgd.result.outcome=="pgd",pgd.reason or tostring(pgd.detail))
    assert(pgd.result.checked.morale.results[1].total_modifier==-12)
    assert(f.ad.ruleUnits[f.e].state=="good" and f.ad.ruleUnits[f.e2].state=="good")
    assert(labPanelClick("Red",pgd.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(spec.id).stage=="grand_square_pgd_pending")
    spec.dice=66
    assert(not LAB.presentGrandCavalryChargeReformedSquare("Red",spec).ok,"reformed square PGD must lock the stack")
    assert(onLoad(onSave()).ok and LAB.grandCavalryChargeStatus(spec.id).stage=="grand_square_pgd_pending")
    print("PASS grand reformed square: adjacent skirmish PGD locked with distance -12 and survives save")

    local g=setupReformed("grand-reformed-formed","skirmish",1)
    local form={id="grand-reformed-formed",sequence=1,unit=g.e,dice=66,los=true,los_rider=g.y,
        context_reviewed=true,evidence="fictional clear LOS to nearest charging squadron for reformed square"}
    local formed=LAB.presentGrandCavalryChargeReformedSquare("Red",form)
    assert(formed.ok,formed.reason or tostring(formed.detail))
    assert(formed.result.mode=="reformed_square" and formed.result.outcome=="square"
        and formed.result.checked.morale.results[1].total_modifier==-12)
    assert(labPanelClick("Red",formed.action_id.."|option:apply","labBtn1").writeback.ok)
    for _,guid in ipairs({g.e,g.e2}) do
        assert(g.ad.ruleUnits[guid].formation=="square" and g.ad.ruleUnits[guid].state=="good"
            and type(g.ad.ruleUnits[guid].facing)=="table" and g.ad.ruleUnits[guid].facing.all_around==true)
    end
    assert(LAB.grandCavalryChargeStatus(form.id).stage=="grand_movement"
        and LAB.grandCavalryChargeStatus(form.id).sequence==1)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeReformedSquare("Red",form).duplicate)
    local again={id=form.id,sequence=form.sequence,unit=g.e2,dice=45,los=true,los_rider=g.y,
        context_reviewed=true,evidence=form.evidence}
    local blocked=LAB.presentGrandCavalryChargeReformedSquare("Red",again)
    assert(not blocked.ok,"another infantry in the same formed stack cannot attempt a second square")
    print("PASS grand reformed square: skirmish stack forms square, sequence untouched, one attempt per stack")

    local m=setupReformed("grand-reformed-march","march_column",1)
    local march={id="grand-reformed-march",sequence=1,unit=m.e,dice=66,los=true,los_rider=m.y,
        context_reviewed=true,evidence="fictional clear LOS to nearest charging squadron for reformed square"}
    local mp=LAB.presentGrandCavalryChargeReformedSquare("Red",march)
    assert(mp.ok and mp.pgd_pending and mp.result.mode=="reformed_square" and mp.result.outcome=="pgd",
        mp.reason or tostring(mp.detail))
    assert(mp.result.checked.morale.results[1].total_modifier==-25,"12.8.5 -12, road column -1, adjacent -12")
    local sources={}
    for _,item in ipairs(mp.result.checked.morale.results[1].modifiers or {}) do sources[item.source]=item.value end
    assert(sources.march_column_morale_12_8_5==-12 and sources.reformed_square_road_column==-1
        and sources.reformed_square_distance==-12)
    assert(labPanelClick("Red",mp.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(march.id).stage=="grand_square_pgd_pending")
    print("PASS grand reformed square: march column combines 12.8.5, road-column and distance modifiers")

    local d=setupReformed("grand-reformed-disorder","skirmish",2)
    local dis={id="grand-reformed-disorder",sequence=1,unit=d.e,dice=45,los=true,los_rider=d.y,
        context_reviewed=true,evidence="fictional clear LOS to nearest charging squadron for reformed square"}
    local disorder=LAB.presentGrandCavalryChargeReformedSquare("Red",dis)
    assert(disorder.ok,disorder.reason or tostring(disorder.detail))
    assert(disorder.result.mode=="reformed_square" and disorder.result.outcome=="disorder"
        and disorder.result.checked.morale.results[1].total_modifier==-9)
    assert(labPanelClick("Red",disorder.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(d.ad.ruleUnits[d.e].state=="disorder" and d.ad.ruleUnits[d.e2].state=="disorder"
        and d.ad.ruleUnits[d.e].formation=="skirmish")
    assert(LAB.grandCavalryChargeStatus(dis.id).stage=="grand_movement"
        and LAB.grandCavalryChargeStatus(dis.id).sequence==1)
    assert(onLoad(onSave()).ok and LAB.presentGrandCavalryChargeReformedSquare("Red",dis).duplicate)
    print("PASS grand reformed square: distance-two disorder leaves formation and does not consume movement sequence")

    local mixed=setupReformed("grand-reformed-mixed","skirmish",1,66)
    local ms={id="grand-reformed-mixed",sequence=1,unit=mixed.e,dice=66,los=true,los_rider=mixed.y,
        context_reviewed=true,evidence="fictional clear LOS to nearest charging squadron for reformed square"}
    local bad=LAB.presentGrandCavalryChargeReformedSquare("Red",ms)
    assert(not bad.ok and bad.reason=="grand reformed square mixed morale stack requires resolver",tostring(bad.reason))
    assert(mixed.ad.ruleUnits[mixed.e].formation=="skirmish")
    print("PASS grand reformed square: mixed-morale stack explicitly blocked before any dice")

    local mm=setupReformed("grand-reformed-march-multi-pgd","march_column",1,nil,nil,2)
    local mmPg={id="grand-reformed-march-multi-pgd",sequence=1,unit=mm.e,dice=66,los=true,los_rider=mm.y,
        context_reviewed=true,evidence="fictional two-hex march column adjacent reformed-square PGD"}
    local mmp=LAB.presentGrandCavalryChargeReformedSquare("Red",mmPg)
    assert(mmp.ok and mmp.pgd_pending and mmp.result.outcome=="pgd"
        and mmp.result.multi_hex==true and #mmp.result.occupied_hexes==2,
        mmp.reason or tostring(mmp.detail))
    assert(mmp.result.checked.morale.results[1].total_modifier==-26,
        "12.8.5 -12, two road-column hexes -2, adjacent -12")
    local mmSources={}
    for _,item in ipairs(mmp.result.checked.morale.results[1].modifiers or {}) do mmSources[item.source]=item.value end
    assert(mmSources.march_column_morale_12_8_5==-12 and mmSources.reformed_square_road_column==-2
        and mmSources.reformed_square_distance==-12)
    assert(labPanelClick("Red",mmp.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(LAB.grandCavalryChargeStatus(mmPg.id).stage=="grand_square_pgd_pending")
    print("PASS grand reformed square: two-hex road column applies road modifier per occupied hex and locks PGD")

    local mc=setupReformed("grand-reformed-march-multi-formed","march_column",4,nil,nil,2)
    local mcSpec={id="grand-reformed-march-multi-formed",sequence=1,unit=mc.e,dice=66,los=true,los_rider=mc.y,
        context_reviewed=true,evidence="fictional two-hex march column distance-four reformed square"}
    local mcMissing=LAB.presentGrandCavalryChargeReformedSquare("Red",mcSpec)
    assert(not mcMissing.ok and mcMissing.reason=="grand reformed square multi-hex collapse hex required",mcMissing.reason)
    local mcForm={id=mcSpec.id,sequence=1,unit=mc.e,dice=66,los=true,los_rider=mc.y,
        collapse_hex=mc.extra,context_reviewed=true,evidence=mcSpec.evidence}
    local mcformed=LAB.presentGrandCavalryChargeReformedSquare("Red",mcForm)
    assert(mcformed.ok,mcformed.reason or tostring(mcformed.detail))
    assert(mcformed.result.mode=="reformed_square" and mcformed.result.outcome=="square"
        and mcformed.result.checked.morale.results[1].total_modifier==-17
        and mcformed.result.multi_hex==true and mcformed.result.collapse_hex==mc.extra,
        tostring(mcformed.reason))
    local mcSources={}
    for _,item in ipairs(mcformed.result.checked.morale.results[1].modifiers or {}) do mcSources[item.source]=item.value end
    assert(mcSources.march_column_morale_12_8_5==-12 and mcSources.reformed_square_road_column==-2
        and mcSources.reformed_square_distance==-3)
    assert(labPanelClick("Red",mcformed.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(mc.ad.positions[mc.e]==mc.extra and mc.ad.ruleUnits[mc.e].hex==mc.extra
        and (type(mc.ad.ruleUnits[mc.e].cells)~="table" or #mc.ad.ruleUnits[mc.e].cells<=1)
        and mc.ad.ruleUnits[mc.e].multi_hex==false and mc.ad.ruleUnits[mc.e].formation=="square"
        and mc.ad.ruleUnits[mc.e].state=="good")
    assert(LAB.grandCavalryChargeStatus(mcForm.id).stage=="grand_movement"
        and LAB.grandCavalryChargeStatus(mcForm.id).sequence==1)
    local mcLoaded=onLoad(onSave())
    assert(mcLoaded.ok,mcLoaded.reason or tostring(mcLoaded.detail))
    local mcDup=LAB.presentGrandCavalryChargeReformedSquare("Red",mcForm)
    assert(mcDup.duplicate,mcDup.reason or tostring(mcDup.detail))
    print("PASS grand reformed square: two-hex march column forms square, collapses to chosen occupied hex, save replay")

    local md=setupReformed("grand-reformed-march-multi-disorder","march_column",2,nil,nil,2)
    local mdSpec={id="grand-reformed-march-multi-disorder",sequence=1,unit=md.e,dice=66,los=true,los_rider=md.y,
        context_reviewed=true,evidence="fictional two-hex march column distance-two disorder"}
    local mdDis=LAB.presentGrandCavalryChargeReformedSquare("Red",mdSpec)
    assert(mdDis.ok and mdDis.result.outcome=="disorder" and mdDis.result.multi_hex==true
        and mdDis.result.collapse_hex==nil and mdDis.result.checked.morale.results[1].total_modifier==-23,
        mdDis.reason or tostring(mdDis.detail))
    assert(labPanelClick("Red",mdDis.action_id.."|option:apply","labBtn1").writeback.ok)
    assert(md.ad.ruleUnits[md.e].state=="disorder" and md.ad.ruleUnits[md.e].hex==md.enemyHex
        and #md.ad.ruleUnits[md.e].cells==2 and md.ad.ruleUnits[md.e].multi_hex==true
        and md.ad.ruleUnits[md.e].formation=="march_column")
    print("PASS grand reformed square: two-hex march column disorder stays in place without collapse")

    local sk=setupReformed("grand-reformed-skirmish-multi","skirmish",1,nil,false,2)
    local skSpec={id="grand-reformed-skirmish-multi",sequence=1,unit=sk.e,dice=66,los=true,los_rider=sk.y,
        context_reviewed=true,evidence="fictional multi-hex skirmish rejected before dice"}
    local skBad=LAB.presentGrandCavalryChargeReformedSquare("Red",skSpec)
    assert(not skBad.ok and skBad.reason=="grand reformed square skirmish multi-hex state requires resolver",tostring(skBad.reason))
    print("PASS grand reformed square: multi-hex skirmish explicitly blocked before any dice")
end
