-- 19.17／19.18／19.19 反应窗口：反应方对「拟移动」提案作出的决定（#92）
-- 触发格、路径、落位、骰点全部由用例显式给出；无资格必须阻断，双方权限分离，一份提案每方只能决定一次。
dofile("dist/moscowa/Global.lua")
local mover,rider="cv-react-mover","cv-react-rider"
local h1,h2="010.010","010.011"
local proposal="charge-x-move"
local function unit(guid,side,hex,kind,extra)
    local u={id=guid,arm=kind or "cavalry",side=side,hex=hex,formation="line",facing="SE",readiness="ready",
        cavalry_class="light",printed_movement=14,printed_melee=20,strength=5,points=5,state="good",
        charge_flipped=false,charge_active=true,charge_contact=false,morale=55}
    for k,v in pairs(extra or {}) do u[k]=v end
    return u
end
local function fresh(opts)
    opts=opts or {}
    local moverHex=opts.moverHex or h1
    local riderHex=opts.riderHex or h2
    local moverKind=opts.moverKind or "cavalry"
    local ad=LAB.installAdapter({ruleUnits={[mover]=unit(mover,"FR",moverHex,moverKind),
        [rider]=unit(rider,"RU",riderHex,"cavalry")},positions={[mover]=moverHex,[rider]=riderHex},validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},
        runtime={applyUnit=function() return {ok=true} end,setXml=function() return {ok=true} end,
        show=function() return {ok=true} end,hide=function() return {ok=true} end,broadcast=function() end,
        place=function() return true end}})
    ad.runtime=ad.runtime or {}
    ad.runtime.place=function() return true end
    p.adapter.runtime=ad.runtime
    p.ruleReceipts[proposal]={kind="advance",guid=mover,
        result={from=moverHex,to=riderHex,mover_guid=mover,mover_side="FR",
            opportunity={opportunity_reactions=true,reaction_proposals={proposal.."-RU"},
                reaction_sources={{side="RU"}}}},
        expected={[mover]=unit(mover,"FR",moverHex,moverKind),[rider]=unit(rider,"RU",riderHex,"cavalry")}}
    return ad,p
end
local meeting={distance=2,rider_moves=1,charger_moves=1,rider_mp=1,rider_zone_clear=true,charger_zone_clear=true,
    forbidden_terrain_clear=true,stacking_clear=true,both_fronts=true}

-- 两方权限：只有反应方玩家可以作出决定
local _,p1=fresh()
local wrong=LAB.presentCavalryReaction("Blue",{proposal=proposal,guid=rider,decision="decline",
    context_reviewed=true,evidence="fictional"})
assert(not wrong.ok and wrong.reason=="wrong reaction player",wrong.reason)

-- 触发深度缺失必须报缺，不得默认放行
local _,p2=fresh()
local noDepth=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="reaction_move",
    context_reviewed=true,evidence="fictional",enemy_cavalry_zoc=false,
    move={mp_spent=1,available_mp=14,stacking_clear=true}})
assert(not noDepth.ok and noDepth.reason=="reaction trigger depth required",noDepth.reason)

-- 无资格阻断：反应移动只对敌方步兵／炮兵，骑兵移动单位不合格
local _,p3=fresh()
local blocked=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="reaction_move",
    depth=1,context_reviewed=true,evidence="fictional",enemy_cavalry_zoc=false,
    move={mp_spent=1,available_mp=14,stacking_clear=true}})
assert(not blocked.ok and blocked.reason=="reaction move not qualified",blocked.reason)
assert(blocked.detail and blocked.detail.status=="none"
    and blocked.detail.reason=="reaction_move_only_against_infantry_or_artillery",blocked.detail and blocked.detail.reason)

-- 反应冲锋：移动单位不是冲锋骑兵时必须阻断（19.17 只对冲锋移动生效）
local _,p4=fresh({moverKind="infantry"})
local notCharge=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="reaction_charge",
    depth=1,context_reviewed=true,evidence="fictional",contact=false,participant=false,dice=33,modifiers={},
    meeting=meeting})
assert(not notCharge.ok and notCharge.detail and notCharge.detail.reason,
    "unexpected: "..tostring(notCharge.reason).." / "..tostring(notCharge.detail and notCharge.detail.reason))

-- 放弃反应：不掷骰、不移动，被移动单位继续原动作
local ad5,p5=fresh()
local declined=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="decline",
    context_reviewed=true,evidence="fictional"})
assert(declined.ok,declined.reason)
assert(declined.result.decision=="decline" and declined.result.core.status=="ok",declined.reason)

-- 一份提案每方只能决定一次：改主意不得覆盖既有决定
local changed=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="reaction_move",
    depth=1,context_reviewed=true,evidence="fictional",enemy_cavalry_zoc=false,
    move={mp_spent=1,available_mp=14,stacking_clear=true}})
assert(not changed.ok and changed.reason=="reaction already decided",changed.reason)

-- 端到端：放弃反应不中断原动作（allow_move=true）
local applied=labPanelClick("Red",declined.action_id.."|option:apply","labBtn1")
assert(applied.ok,applied.reason)
local decided=p5.ruleReceipts[declined.action_id]
assert(decided and decided.kind=="cavalry_reaction_decision" and decided.proposal_id==proposal.."-RU")
local step={actionId=proposal,step=1,guid=mover,from=h1,to=h2,side="FR"}
local resolution=LAB.reactionFlow.receipt(p5,step,{opportunity={opportunity_reactions=true,
    reaction_proposals={proposal.."-RU"}},morale_checks={},
    special={proposal_id=proposal,record=p5.ruleReceipts[proposal]}})
assert(resolution.ok,resolution.reason)
assert(resolution.resolution.allow_move==true and resolution.resolution.completed==true
    and resolution.resolution.cancelled==nil,"放弃反应后原动作应继续")

-- 反应移动：对敌方步兵合格，超半数移动力以力竭结束，且原动作继续
local sides={"E","SE","SW","W","NW","NE"}
local ad6,p6=fresh({moverKind="infantry"})
local away
for _,side in ipairs(sides) do
    local near=ad6.coords.neighbor(h2,side,ad6.grid)
    if near and near~=h1 then away=away or near end
end
assert(away,"fixture must have a free neighbouring hex")
local moved=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="reaction_move",
    depth=1,context_reviewed=true,evidence="fictional",enemy_cavalry_zoc=false,voluntary=true,adjacent_intent=false,
    positions={rider=away},move={mp_spent=8,available_mp=14,stacking_clear=true}})
assert(moved.ok,moved.reason)
assert(moved.result.core.ends_readiness=="exhausted" and moved.result.core.ends_exhausted==true,moved.reason)
-- 本夹具没有真实世界坐标（adapter._worldOfHex 为空），落子回写无法在此覆盖；
-- 这里直接落决定收据，验证收据层对 allow_move 的判定，落子回写留待实机验收。
p6.ruleReceipts[proposal.."-RU-decided"]={kind="cavalry_reaction_decision",proposal_id=proposal.."-RU",
    decision="reaction_move",guid=rider,result={rider=rider},
    expected={[mover]=unit(mover,"FR",h1,"infantry"),[rider]=unit(rider,"RU",h2,"cavalry")}}
local movedResolution=LAB.reactionFlow.receipt(p6,step,{opportunity={opportunity_reactions=true,
    reaction_proposals={proposal.."-RU"}},morale_checks={},
    special={proposal_id=proposal,record=p6.ruleReceipts[proposal]}})
assert(movedResolution.ok,movedResolution.reason)
assert(movedResolution.resolution.allow_move==true,"反应移动不中断原动作")

-- 反应冲锋：格间两格、双方各移动一格相遇；士气通过后反应骑兵为进攻方并中断原动作
local a1=ad6.coords.neighbor(h1,"E",ad6.grid)
local a2=a1 and ad6.coords.neighbor(a1,"E",ad6.grid)
local a3=a2 and ad6.coords.neighbor(a2,"E",ad6.grid)
assert(a1 and a2 and a3,"fixture grid must provide a four-hex line")
local ad7,p7=fresh({riderHex=a3})
local charged=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="reaction_charge",
    depth=2,context_reviewed=true,evidence="fictional",contact=false,participant=false,dice=66,modifiers={},
    meeting=meeting,positions={rider=a2,charger=a1}})
assert(charged.ok,tostring(charged.reason).." / "..tostring(charged.detail and charged.detail.reason))
assert(charged.result.decision=="reaction_charge" and charged.result.core.attacker=="reaction_rider",charged.reason)
p7.ruleReceipts[proposal.."-RU-decided"]={kind="cavalry_reaction_decision",proposal_id=proposal.."-RU",
    decision="reaction_charge",guid=rider,result={rider=rider},
    expected={[mover]=unit(mover,"FR",h1,"cavalry"),[rider]=unit(rider,"RU",a3,"cavalry")}}
local chargedResolution=LAB.reactionFlow.receipt(p7,step,{opportunity={opportunity_reactions=true,
    reaction_proposals={proposal.."-RU"}},morale_checks={},
    special={proposal_id=proposal,record=p7.ruleReceipts[proposal]}})
assert(chargedResolution.ok,chargedResolution.reason)
assert(chargedResolution.resolution.allow_move==false and chargedResolution.resolution.cancelled=="reaction_charge",
    "反应冲锋应中断原动作")

-- 多侧来源：每侧各出一份决定收据，缺一份即 pending
local ad8,p8=fresh({moverKind="infantry"})
p8.ruleReceipts[proposal].result.opportunity.reaction_proposals={proposal.."-RU",proposal.."-RU2"}
p8.ruleReceipts[proposal.."-RU-decided"]={kind="cavalry_reaction_decision",proposal_id=proposal.."-RU",
    decision="decline",guid=rider,result={rider=rider},expected={[rider]=unit(rider,"RU",h2,"cavalry")}}
local multiPlan={opportunity=p8.ruleReceipts[proposal].result.opportunity,morale_checks={},
    special={proposal_id=proposal,record=p8.ruleReceipts[proposal]}}
local halfDecided=LAB.reactionFlow.receipt(p8,step,multiPlan)
assert(not halfDecided.ok and halfDecided.reason=="cavalry reaction not decided",halfDecided.reason)
p8.ruleReceipts[proposal.."-RU2-decided"]={kind="cavalry_reaction_decision",proposal_id=proposal.."-RU2",
    decision="decline",guid=rider,result={rider=rider},expected={[rider]=unit(rider,"RU",h2,"cavalry")}}
local allDecided=LAB.reactionFlow.receipt(p8,step,multiPlan)
assert(allDecided.ok and allDecided.resolution.allow_move==true,allDecided.reason)

-- 士气未通过：只是原地不动，不混乱，原动作继续
local ad9,p9=fresh({riderHex=a3})
local failed=LAB.presentCavalryReaction("Red",{proposal=proposal,guid=rider,decision="reaction_charge",
    depth=2,context_reviewed=true,evidence="fictional",contact=false,participant=false,dice=11,modifiers={},
    meeting=meeting,positions={rider=a2,charger=a1}})
assert(failed.ok,failed.reason)
assert(failed.result.decision=="decline" and failed.result.core.reason=="morale_failed",failed.reason)
assert(failed.result.core.charge and failed.result.core.charge.failure_has_no_penalty==true,
    "士气未通过不得有任何惩罚")

print("PASS cavalry reaction decision window: two-side authority, missing depth, unqualified reaction move blocked, decline keeps the move, reaction move ends exhausted, reaction charge cancels it, failed morale only stands still, multi-side needs every decision")