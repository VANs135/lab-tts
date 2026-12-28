-- 10.2.2: morale before leaving an influence zone; 10.1.3: opposing
-- player may decline opportunity fire. Receipts are bound to the actual
-- pending move and consumed only after the host places the counter.
local M={}
local function copy(v)
    if type(v)~="table" then return v end
    local r={}; for k,x in pairs(v) do r[k]=copy(x) end; return r
end
local function equal(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~="table" then return a==b end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local function fail(reason,blocked) return {ok=false,reason=reason,blocked=blocked} end
local function token(v) return type(v)=="string" and v~="" and not v:find("|",1,true) end
local function id(step,kind) return "move-"..kind.."-"..#step.actionId..":"..step.actionId..":"..tostring(step.step) end
local SPECIAL_KINDS={fire_displacement_proposal=true,assault_advance_proposal=true,
    cavalry_advance_proposal=true,cavalry_pursuit_proposal=true}
local function specialWindow(panel)
    local foundId,found
    for key,record in pairs(panel.ruleReceipts or {}) do
        if SPECIAL_KINDS[record.kind] and record.used~=true and type(record.result)=="table"
            and type(record.result.opportunity)=="table" and token(record.guid) then
            if found then return nil,nil,fail("multiple special movement reactions pending") end
            foundId,found=key,record
        end
    end
    if not found then return nil end
    local mover=found.expected and found.expected[found.guid] or panel:unitState(found.guid)
    if not mover then return nil,nil,fail("special movement mover snapshot missing") end
    local step={actionId=foundId,step=1,guid=found.guid,from=found.result.from,to=found.result.to,side=mover.side or found.side}
    local plan={opportunity=found.result.opportunity,morale_checks={},
        special={proposal_id=foundId,record=found}}
    return step,plan
end
local function pending(panel)
    if not panel or not panel.sharedRuleUnits or panel.pendingWriteback then return nil,nil,fail("panel or writeback pending") end
    local a=panel.adapter and panel.adapter.action
    local plan=a and a.rulePending and a.rulePending.detail
    if a and (a.status=="declared" or a.status=="moving") and token(a.id)
        and plan and type(plan.path)=="table" and #plan.path==1 and type(a.guids)=="table" and #a.guids==1
        and type(plan.opportunity)=="table" and type(plan.morale_checks)=="table" then
        return {actionId=a.id,step=(a.step or 0)+1,guid=a.guids[1],from=a.current,to=plan.path[1],player=a.player,side=a.side},plan
    end
    local step,special,specialErr=specialWindow(panel)
    if step then return step,special end
    if specialErr then return nil,nil,specialErr end
    return nil,nil,fail("actual pending movement reaction required")
end
local function record(step,plan,kind,expected,request,result)
    local rec={kind=kind,move_step=copy(step),opportunity=copy(plan.opportunity),morale_checks=copy(plan.morale_checks),
        expected=copy(expected),request=copy(request),result=copy(result)}
    if plan.special then
        rec.special_move=true
        rec.special_proposal_id=plan.special.proposal_id
    end
    return rec
end
local function existing(panel,step,kind,request)
    local key=id(step,kind)
    local receipt=panel.ruleReceipts[key]
    local current=panel.current and panel.current.action
    if not receipt and current and current.id==key then receipt=current.rule_commit end
    if not receipt then return nil end
    if not equal(receipt.request,request) or not equal(receipt.move_step,step) then return fail("reaction receipt conflict") end
    return {ok=true,duplicate=true,result=copy(receipt.result),action_id=key}
end
local function sameRule(receipt,step,plan)
    return receipt and not receipt.used and equal(receipt.move_step,step)
        and equal(receipt.opportunity,plan.opportunity) and equal(receipt.morale_checks,plan.morale_checks)
end
local function currentMatch(panel,receipt)
    for guid,st in pairs(receipt.postExpected or receipt.expected) do
        if not equal(st,panel:unitState(guid)) or panel.adapter.positions[guid]~=st.hex then return false end
    end
    return true
end
function M.presentMorale(morale,panel,player,spec)
    local step,plan,err=pending(panel)
    if not step then return err end
    if #plan.morale_checks~=1 or plan.morale_checks[1].type~="leave_zoi_morale_check" or step.step~=1 then
        return fail("first-step leave-zone morale event required")
    end
    local st=panel:unitState(step.guid)
    if not st or panel:resolvePlayerSide(player,{})~=st.side or st.side~=step.side then return fail("wrong or unmapped mover") end
    if type(spec)~="table" or spec.context_reviewed~=true or not token(spec.evidence)
        or type(spec.modifiers)~="table" then return fail("reviewed situational morale modifiers required") end
    local request={context_reviewed=true,evidence=spec.evidence,dice=spec.dice,modifiers=copy(spec.modifiers)}
    local duplicate=existing(panel,step,"morale",request)
    if duplicate then return duplicate end
    if type(st.strength)~="number" or st.strength<=0 or st.hex~=step.from or not token(st.state) then return fail("mover state missing") end
    for other,hex in pairs(panel.adapter.positions) do
        if other~=step.guid and hex==step.from then return fail("stacked leave-zone morale requires stack resolver") end
    end
    local event=morale.newEvent({id=id(step,"morale"),cause="leave_zoi"})
    local state=({disorder=-3,pgd=-6})[st.state]
    local known={current_morale_state=true}
    if state then morale.addReason(event,{unit=step.guid,source="current_morale_state",value=state}) end
    for key in pairs(spec.modifiers) do
        if type(key)~="number" or key%1~=0 or key<1 or key>#spec.modifiers then return fail("modifiers must be a list") end
    end
    for i=1,#spec.modifiers do
        local mod=spec.modifiers[i]
        if type(mod)~="table" or not token(mod.source) or known[mod.source] then return fail("duplicate or missing modifier source") end
        known[mod.source]=true
        if not morale.addReason(event,{unit=step.guid,source=mod.source,value=mod.value}).ok then return fail("invalid morale modifier") end
    end
    local result=morale.resolve(event,{dice=spec.dice,stack={{id=step.guid,morale=st.morale,state=st.state,formation=st.formation}}})
    if result.status~="ok" then return fail("morale unresolved") end
    local outcome=result.results[1]
    local receipt=record(step,plan,"leave_zoi_morale",{[step.guid]=st},request,result)
    receipt.passed=outcome.outcome=="pass"
    receipt.retreat_pending=not receipt.passed and st.state=="disorder"
    local action=panel.session.newAction({id=id(step,"morale"),step="leave_zone_morale",side=st.side,
        options={{id="apply",label="落实离开影响区士气检定"}},
        rule_commit=receipt,effects={units={{guid=step.guid,state=outcome.next_state or st.state}},
            log="离开影响区域 "..step.actionId.." 骰点 "..tostring(spec.dice).." "..outcome.outcome}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,result=result,action_id=action.id,panel=shown}
end
local function sourceGuid(panel,source)
    local key=type(source.unit)=="table" and (source.unit.guid or source.unit.id) or source.unit
    if not token(key) then return nil end
    local found
    for guid,unit in pairs(panel.units) do
        if guid==key or unit.id==key then
            if found then return nil end
            found=guid
        end
    end
    return found
end
local function boardSnapshot(panel,snapshot)
    local board={}
    if type(snapshot)=="table" then
        for guid,st in pairs(snapshot) do
            if not equal(panel:unitState(guid),st) then return nil,"special movement board state changed" end
            if st.removed~=true and panel.adapter.positions[guid]~=st.hex then
                return nil,"special movement board position changed"
            end
            board[guid]=st
        end
    end
    for guid in pairs(panel.adapter.positions) do
        if not board[guid] then return nil,"special movement board occupancy changed" end
    end
    return board
end
local function specialFireWindow(panel,step,plan)
    local record=plan.special.record
    if not equal(record.position_snapshot,panel.adapter.positions) then
        return fail("special movement proposal position changed")
    end
    local board,why=boardSnapshot(panel,record.postExpected or record.expected)
    if not board then return fail(why) end
    local legacyId=plan.special.proposal_id:gsub("%-proposal$","-decline")
    if panel.ruleReceipts[legacyId] then return fail("opportunity reaction already decided") end
    local op=plan.opportunity
    if not op.opportunity_fire or op.opportunity_reactions then return fail("fire-only opportunity window required") end
    local mover=board[step.guid]
    if not mover or mover.hex~=step.from or type(mover.strength)~="number" or mover.strength<=0
        or mover.removed==true then return fail("special mover snapshot missing") end
    local expected={[step.guid]=mover}
    local defender
    local function collect(sources)
        for _,source in ipairs(sources or {}) do
            local guid=sourceGuid(panel,source)
            local st=guid and panel:unitState(guid)
            local arm=st and (st.arm or st.kind)
            if not guid or not st or st.side~=source.side or st.side==step.side or st.removed==true
                or arm~=source.arm or panel.adapter.positions[guid]~=st.hex
                or (source.hex and source.hex~=step.from) or not board[guid] then
                return fail("special opportunity source not bound to current board")
            end
            if defender and defender~=st.side then return fail("multiple defending sides require separate choices") end
            defender=st.side;expected[guid]=st
        end
    end
    if type(op.events)=="table" and #op.events>0 then
        for _,event in ipairs(op.events) do
            local why0=collect(event.fire_sources)
            if why0 then return why0 end
        end
    else
        local why0=collect(op.fire_sources)
        if why0 then return why0 end
    end
    if not defender then return fail("special opportunity fire sources missing") end
    return {ok=true,expected=expected,defender=defender,mover=mover,special=true,board=board}
end
local function fireWindow(panel,step,plan,player)
    if plan.special then
        local window=specialFireWindow(panel,step,plan)
        if not window.ok then return window end
        if panel:resolvePlayerSide(player,{})~=window.defender then return fail("wrong or unmapped defending player") end
        return window
    end
    if #plan.morale_checks>0 then
        local receipt=panel.ruleReceipts[id(step,"morale")]
        if not sameRule(receipt,step,plan) or not receipt.passed or not currentMatch(panel,receipt) then
            return fail("leave-zone morale must pass first")
        end
    end
    if not plan.opportunity.opportunity_fire or plan.opportunity.opportunity_reactions then
        return fail("fire-only opportunity window required")
    end
    local mover=panel:unitState(step.guid)
    if not mover or mover.hex~=step.from or type(mover.strength)~="number" or mover.strength<=0 then return fail("mover snapshot missing") end
    local expected={[step.guid]=mover}
    local defender
    for _,event in ipairs(plan.opportunity.events or {}) do
        for _,source in ipairs(event.fire_sources or {}) do
            local guid=sourceGuid(panel,source)
            local st=guid and panel:unitState(guid)
            if not st or st.side~=source.side or st.side==step.side or st.removed
                or (st.arm or st.kind)~=source.arm or panel.adapter.positions[guid]~=st.hex then
                return fail("opportunity source not bound to current state")
            end
            if defender and defender~=st.side then return fail("multiple defending sides require separate choices") end
            defender=st.side;expected[guid]=st
        end
    end
    if not defender or panel:resolvePlayerSide(player,{})~=defender then return fail("wrong or unmapped defending player") end
    return {ok=true,expected=expected,defender=defender,mover=mover}
end
function M.presentDecline(panel,player)
    local step,plan,err=pending(panel)
    if not step then return err end
    local window=fireWindow(panel,step,plan,player)
    if not window.ok then return window end
    local defender,expected=window.defender,window.expected
    local request={decision="decline",side=defender}
    local duplicate=existing(panel,step,"opportunity",request)
    if duplicate then return duplicate end
    local receiptExpected=window.special and window.board or expected
    local receipt=record(step,plan,"opportunity_decline",receiptExpected,request,{status="declined"})
    local action=panel.session.newAction({id=id(step,"opportunity"),step="opportunity_decline",side=defender,
        options={{id="apply",label="放弃本次机会射击"}},
        rule_commit=receipt,effects={log="防御方放弃本次机会射击 "..step.actionId}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=action.id,panel=shown}
end
-- 15.6 ordinary infantry opportunity fire. The declared participants are
-- a subset of verified sources; the title tables supply values, not caller
-- arithmetic. This is an immediate attack, never a simultaneous-fire phase.
function M.presentFire(api,panel,player,spec)
    local step,plan,err=pending(panel)
    if not step then return err end
    if type(spec)~="table" or type(spec.shooters)~="table" or #spec.shooters==0 or spec.context_reviewed~=true
        or not token(spec.evidence) or spec.additional_dice_shift~=0 or type(spec.decline_others)~="boolean" then
        return fail("reviewed ordinary opportunity fire declarations required")
    end
    for key in pairs(spec.shooters) do if type(key)~="number" or key%1~=0 or key<1 or key>#spec.shooters then return fail("shooters must be a list") end end
    local previous=panel.ruleReceipts[id(step,"opportunity")]
    local request={decision="fire",shooters=copy(spec.shooters),context_reviewed=true,evidence=spec.evidence,
        dice=spec.dice,additional_dice_shift=0,decline_others=spec.decline_others}
    if previous then
        if not previous.request or panel:resolvePlayerSide(player,{})~=previous.request.side then return fail("wrong or unmapped defending player") end
        request.side=previous.request.side
        return existing(panel,step,"opportunity",request)
    end
    local window=fireWindow(panel,step,plan,player)
    if not window.ok then return window end
    -- 目标格整堆声明：同一份回执必须能重现同一个堆叠顺序，故一并写进 request。
    if spec.target_order~=nil then
        if type(spec.target_order)~="table" then return fail("target order must be a list") end
        for key in pairs(spec.target_order) do
            if type(key)~="number" or key%1~=0 or key<1 or key>#spec.target_order then return fail("target order must be a list") end
        end
        request.target_order=copy(spec.target_order)
    end
    if spec.target_order_reviewed~=nil then request.target_order_reviewed=spec.target_order_reviewed==true end
    if spec.target_evidence~=nil then
        if not token(spec.target_evidence) then return fail("target stack evidence missing") end
        request.target_evidence=spec.target_evidence
    end
    request.side=window.defender
    local duplicate=existing(panel,step,"opportunity",request)
    if duplicate then return duplicate end
    local target=window.mover
    if not window.special and ((target.arm or target.kind)~="infantry" or target.state~="good") then
        return fail("ordinary infantry opportunity target required")
    end
    local selected,shooters,guns,facing={}, {}, {}, nil
    for _,entry in ipairs(spec.shooters) do
        if type(entry)~="table" or not token(entry.guid) or selected[entry.guid] or entry.guid==step.guid then return fail("invalid selected opportunity shooter") end
        local st=window.expected[entry.guid]
        local arm=st and (st.arm or st.kind)
        if not st or (arm~="infantry" and arm~="artillery") or st.state~="good"
            or not panel.adapter.coords.adjacent(st.hex,target.hex,panel.adapter.grid) then
            return fail("eligible adjacent ordinary infantry or artillery shooter required")
        end
        if not window.special then
            for other,hex in pairs(panel.adapter.positions) do if other~=entry.guid and hex==st.hex then return fail("stacked shooter requires stack resolver") end end
        end
        if entry.target_facing~="front" and entry.target_facing~="flank" and entry.target_facing~="rear" then return fail("declared target facing missing") end
        if facing and type(facing)=="string" and facing~=entry.target_facing then return fail("different relative facings require separate rule handling") end
        facing=entry.target_facing
        selected[entry.guid]=true
        if arm=="artillery" then
            guns[#guns+1]={guid=entry.guid,target_hex=step.from,supply=copy(entry.supply)}
        else
            shooters[#shooters+1]={guid=entry.guid}
        end
    end
    if facing==nil then facing=target.facing or "front" end
    for guid in pairs(window.expected) do if guid~=step.guid and not selected[guid] and not spec.decline_others then return fail("explicitly choose or decline remaining sources") end end
    local map=spec.map
    if not map and spec.edge_review then map=api.newTitleMap(spec.edge_review) end
    local prepared=api.title_fire_tables.recipe(api,panel,{id=id(step,"opportunity"),finish_side=window.defender,
        map=map,shooters=shooters,targets={{guid=step.guid,facing=facing}},opportunity_fire=true,
        special_proposal_id=window.special and plan.special.proposal_id or nil})
    if not prepared.ok then return prepared end
    local recipe=prepared.spec
    local supplyProofs={}
    for _,gun in ipairs(guns) do
        local computed=api.title_fire_tables.artilleryParticipant(api,panel,gun)
        if not computed.ok then return computed end
        local data=computed.shooter
        local source=panel:unitState(data.artillery.source_guid)
        if not source or source.ammo<=0 then return fail("opportunity artillery supply missing") end
        window.expected[data.artillery.source_guid]=source
        supplyProofs[gun.guid]=copy(data.artillery)
        recipe.shooters[#recipe.shooters+1]=data
        recipe.inject.fire_value.rows[gun.guid]=computed.row
    end
    local attackers={}
    for _,shooter in ipairs(recipe.shooters) do
        local st=window.expected[shooter.guid]
        local arm=st.arm or st.kind
        local v=api.shooting.fireValue(recipe.inject.fire_value,{kind=arm,formation=st.formation,
            row_key=shooter.fire_row,firing_points=shooter.firing_points,strength=st.strength,printed_fire=shooter.printed_fire,
            state=st.state,in_assault=st.in_assault,first_fire_used=st.first_fire_used,
            artillery_state=arm=="artillery" and st.artillery_state or nil,has_ammo=arm=="artillery" and true or nil})
        if v.status~="ok" then return fail("opportunity fire value missing") end
        attackers[#attackers+1]={unit=shooter.guid,kind=arm,base_firepower=v.value,
            artillery_state=arm=="artillery" and st.artillery_state or nil,has_ammo=arm=="artillery" and true or nil}
    end
    -- 18.14: the supply is verified but opportunity fire never deducts a shell.
    local power=api.artillery.opportunityFire({attackers=attackers,adjacent=true})
    if power.status~="ok" then return fail("opportunity fire power unresolved") end
    local targetArm=target.arm or target.kind or "infantry"
    local defenseFormation=target.formation or "line"
    local rowSuffix=nil
    if target.state=="disorder" or target.state=="pgd" then
        defenseFormation="general";rowSuffix=target.state
    elseif targetArm=="artillery" and (target.artillery_state=="deployed" or target.artillery_state=="limbered") then
        defenseFormation="general";rowSuffix=target.artillery_state
    end
    -- 15.7/15.7.1 以整格为单位：目标格若还有别的战斗单位，必须带经复核的堆叠声明，整堆一起
    -- 算防御（15.7.1 第 2–4 项）、分摊（17.1.1/17.1.1.1）与士气（17.1.4）。非战斗单位无从查表，
    -- 照旧显式拒绝，绝不静默按单算子取防御值。
    local others,foreign={},{}
    for other,hex in pairs(panel.adapter.positions) do
        if other~=step.guid and hex==target.hex then
            local ost=window.expected[other] or panel:unitState(other)
            local oarm=ost and (ost.arm or ost.kind)
            if ost and ost.removed~=true and (oarm=="infantry" or oarm=="artillery") then
                others[#others+1]={guid=other,st=ost,arm=oarm}
            else
                foreign[#foreign+1]=other
            end
        end
    end
    if #foreign>0 then return fail("stacked target requires stack resolver") end
    local group={{guid=step.guid,st=target,arm=targetArm}}
    local groupPersonnel={targetArm}
    local groupFormation,groupSuffix=defenseFormation,rowSuffix
    local hexPoints=target.strength
    if #others>0 then
        if type(spec.target_order)~="table" or spec.target_order_reviewed~=true or not token(spec.target_evidence) then
            return fail("reviewed target stack declaration required")
        end
        if #spec.target_order~=#others+1 or spec.target_order[1]~=step.guid then
            return fail("target stack order must start with the displaced unit")
        end
        local byGuid={[step.guid]=group[1]}
        for _,other in ipairs(others) do
            if byGuid[other.guid] or other.st.side~=target.side then return fail("target stack member invalid") end
            if type(other.st.strength)~="number" or other.st.strength<=0 or other.st.points~=other.st.strength then
                return fail("target stack member strength invalid")
            end
            byGuid[other.guid]={guid=other.guid,st=other.st,arm=other.arm}
        end
        for index=2,#spec.target_order do
            local member=byGuid[spec.target_order[index]]
            if not member then return fail("target stack member not in hex") end
            group[#group+1]=member
        end
        -- 15.7.1 第 4 项只印了「炮兵＋步兵」这一行，且要求炮兵处于卸车状态；17.1.1.1 的同一条
        -- 奇偶分摊也只覆盖「卸车炮兵＋步兵」。其余组合同样无表可查，一律显式拒绝。
        local infantryCount,gunCount=0,0
        for _,member in ipairs(group) do
            if member.arm=="infantry" then
                infantryCount=infantryCount+1
            else
                gunCount=gunCount+1
                if member.st.artillery_state~="deployed" then return fail("mixed stack requires deployed artillery") end
            end
        end
        if infantryCount~=1 or gunCount~=1 then return fail("mixed stack row undefined") end
        groupPersonnel={"infantry","artillery"}
        -- 该行按地形给值、不区分阵型与士气状态（原表无这些变体），故用固定阵型查表；
        -- 行键仍交给 core 按规范顺序拼，本层不写行键。
        groupFormation="line";groupSuffix=nil
        -- 11.1.1.1 的六倍只用于堆叠上限；15.7 明确目标密度按实际兵力点计算。
        hexPoints=0
        for _,member in ipairs(group) do hexPoints=hexPoints+member.st.strength end
    end
    -- 15.7.1 第 2、3 项（>6 点横队按纵队、>9 点方阵防御为四）由 core 改判，不在本层手算。
    local dense=api.shooting.denseDefense({formation=groupFormation,strength=hexPoints})
    if dense.status~="ok" then return fail("opportunity defense density unresolved",dense) end
    local def
    if dense.requires_table==false then
        def={status="ok",defense=dense.defense}
    else
        def=api.shooting.fireDefense(recipe.inject.fire_defense,{personnel=groupPersonnel,formation=dense.row_formation,
            terrain=recipe.targets[1].terrain,facing=facing,row_suffix=groupSuffix})
    end
    -- 15.7：整格超过 9 个兵力点即为密集目标，按骰点修正表修正本次火力攻击骰点。
    local density=api.shooting.density({strength=hexPoints},recipe.inject.density)
    if def.status~="ok" or density.status~="ok" then return fail("opportunity defense or density missing") end
    local shot=api.fire.resolve({firepower=power.effective_value,defense=def.defense,column_shift=power.column_shift,
        dice=spec.dice,dice_shift=density.modifier,table=recipe.inject.fire_table})
    if shot.status~="result" and shot.status~="no_loss" then return fail("opportunity fire table unresolved") end
    local losses=shot.effects and shot.effects.losses
    if type(losses)~="number" or losses%1~=0 or losses<0 then return fail("opportunity losses missing") end
    local allocStack={}
    for index,member in ipairs(group) do
        allocStack[index]={id=member.guid,kind=member.arm,strength=member.st.strength,base=member.st.base,
            echelon=member.st.echelon,capabilities=member.st.capabilities,artillery_state=member.st.artillery_state}
    end
    local allocated=api.casualty.allocate({event=id(step,"opportunity"),cause="fire_combat",losses=losses,stack=allocStack})
    if allocated.status~="ok" or allocated.unallocated~=0 then return fail("opportunity casualty allocation unresolved",allocated) end
    local afterById={}
    for _,entry in ipairs(allocated.losses or {}) do afterById[entry.id]=entry.strength_after end
    local patches,targets={},{}
    for index,member in ipairs(group) do
        local memberAfter=afterById[member.guid] or member.st.strength
        patches[#patches+1]={guid=member.guid,strength=memberAfter}
        targets[index]={guid=member.guid,arm=member.arm,strength=member.st.strength,after=memberAfter}
    end
    for guid in pairs(selected) do patches[#patches+1]={guid=guid,first_fire_used=true} end
    local after=afterById[step.guid] or target.strength
    local result={status="fired",power=power,defense=def.defense,terrain=recipe.targets[1].terrain,facing=facing,shot=shot,allocation=allocated,
        supply_proofs=supplyProofs,special=window.special==true,board_bound=window.special==true,ammo_spent=false,
        targets=targets,points=hexPoints,personnel=groupPersonnel,
        remaining=after,morale_required=allocated.morale.required==true}
    local receiptExpected=window.special and window.board or window.expected
    local receipt=record(step,plan,"opportunity_shot",receiptExpected,request,result)
    receipt.fire_batch_id=panel.fireBatch and panel.fireBatch.id or nil
    local action=panel.session.newAction({id=id(step,"opportunity"),step="opportunity_fire",side=window.defender,
        options={{id="apply",label="落实本次机会射击伤亡"}},rule_commit=receipt,
        effects={units=patches,log="机会射击 "..step.actionId.." 骰点 "..tostring(spec.dice).." 伤亡 "..tostring(losses)}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=action.id,result=copy(result),panel=shown}
end
function M.presentCasualtyMorale(morale,panel,player,spec)
    local step,plan,err=pending(panel)
    if not step then return err end
    local shot=panel.ruleReceipts[id(step,"opportunity")]
    if not sameRule(shot,step,plan) or shot.kind~="opportunity_shot" or not shot.result.morale_required then
        return fail("surviving opportunity casualty check required")
    end
    -- 17.1.4：整堆一起检定；已被打光的单位不再检定（17.1.1 的损失已经落实）。
    local guids,states,stack={},{},{}
    for _,guid in ipairs((shot.result.allocation and shot.result.allocation.morale and shot.result.allocation.morale.check_units) or {step.guid}) do
        local cur=panel:unitState(guid)
        if cur and cur.removed~=true and type(cur.strength)=="number" and cur.strength>0 then
            guids[#guids+1]=guid
            states[guid]=cur
            stack[#stack+1]={id=guid,morale=cur.morale,state=cur.state,formation=cur.formation}
        end
    end
    if #guids==0 then return fail("surviving opportunity casualty check required") end
    local st=states[step.guid]
    local lead=st or states[guids[1]]
    if not lead or panel:resolvePlayerSide(player,{})~=lead.side then return fail("wrong or unmapped mover") end
    if type(spec)~="table" or spec.context_reviewed~=true or not token(spec.evidence) or type(spec.modifiers)~="table" then
        return fail("reviewed situational morale modifiers required")
    end
    local request={context_reviewed=true,evidence=spec.evidence,dice=spec.dice,modifiers=copy(spec.modifiers)}
    local duplicate=existing(panel,step,"casualty-morale",request)
    if duplicate then return duplicate end
    -- 首步尚未扣费时只有 mp，与移动规则取 available_mp 的顺序一致。
    local remaining=st and st.remaining_mp
    if remaining==nil and st and not shot.result.special then remaining=st.mp end
    if not currentMatch(panel,shot) or (st and ((shot.result.special and st.state~="disorder" and st.state~="good" and st.state~="pgd")
        or (not shot.result.special and st.state~="good")
        or (not shot.result.special and type(remaining)~="number"))) then return fail("opportunity casualty snapshot changed") end
    local event=morale.newEvent({id=id(step,"casualty-morale"),cause="opportunity_fire"})
    local known={}
    for _,reason in ipairs(shot.result.allocation.morale.reasons or {}) do
        known[reason.source]=true
        if not morale.addReason(event,reason).ok then return fail("casualty morale reason invalid") end
    end
    -- 12.11.4/12.12.4：混乱 -3、PGD -6，按单位逐条计入。
    for _,guid in ipairs(guids) do
        local value=({disorder=-3,pgd=-6})[states[guid].state]
        if value then
            known.current_morale_state=true
            if not morale.addReason(event,{unit=guid,source="current_morale_state",value=value}).ok then
                return fail("casualty morale reason invalid")
            end
        end
    end
    for key in pairs(spec.modifiers) do if type(key)~="number" or key%1~=0 or key<1 or key>#spec.modifiers then return fail("modifiers must be a list") end end
    for i=1,#spec.modifiers do
        local mod=spec.modifiers[i]
        if type(mod)~="table" or not token(mod.source) or known[mod.source] then return fail("duplicate or missing modifier source") end
        known[mod.source]=true
        -- 20.1.1 为整堆掷骰一次；情境修正按整堆逐单位计入。
        for _,guid in ipairs(guids) do
            if not morale.addReason(event,{unit=guid,source=mod.source,value=mod.value}).ok then return fail("invalid morale modifier") end
        end
    end
    local result=morale.resolve(event,{dice=spec.dice,stack=stack})
    if result.status~="ok" then return fail("opportunity casualty morale unresolved") end
    local patches,log={},{}
    for index,guid in ipairs(guids) do
        local outcome=result.results[index]
        local cur=states[guid]
        local patch={guid=guid,state=outcome.next_state or cur.state}
        -- 12.11.2：混乱后剩余移动力减半；整堆里只有被位移单位还有移动配额。
        if guid==step.guid and outcome.outcome=="fail" and type(remaining)=="number" then
            local half=panel.halveRemaining and panel.halveRemaining(remaining)
            if not half or half.status~="ok" then return fail("remaining movement allowance unavailable") end
            patch.remaining_mp=half.remaining_mp
        end
        patches[#patches+1]=patch
        log[#log+1]=guid.."="..tostring(outcome.outcome)
    end
    local receipt=record(step,plan,"opportunity_casualty_morale",shot.postExpected,request,result)
    receipt.fire_batch_id=panel.fireBatch and panel.fireBatch.id or nil
    local action=panel.session.newAction({id=id(step,"casualty-morale"),step="opportunity_casualty_morale",side=lead.side,
        options={{id="apply",label="落实机会射击伤亡士气"}},rule_commit=receipt,
        effects={units=patches,log="机会射击士气 "..step.actionId.." 骰点 "..tostring(spec.dice).." "..table.concat(log,",")}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=action.id,panel=shown}
end
-- 19.18.2：多堆共同推进时，实际良好 ready 骑兵横队正面直线两格的反应分两种几何：
-- 相邻直触（骑在攻堆格旁，0 步）或深两格一格接敌（骑→中间格→原攻堆格，1 步）。
-- 返回 { one_step, start=骑兵接敌后的所在格, origin=骑兵接敌前所在格 }；只认实际决定与棋盘快照。
local function advanceOpportunityContact(panel, proposal, decision, rider, guid)
    local original=proposal.expected and proposal.expected[rider]
    local target=proposal.expected and proposal.expected[guid]
    if not original or not target or target.hex~=proposal.result.from
        or (target.state~="good" and target.state~="disorder") or target.in_assault~=true
        or not decision.expected or not decision.expected[rider]
        or not decision.postExpected or not decision.postExpected[rider]
        or not equal(proposal.expected,decision.expected) or not equal(proposal.position_snapshot,decision.position_snapshot) then
        return fail("advance opportunity board snapshot changed")
    end
    local move=decision.position_moves and decision.position_moves[rider]
    if proposal.result.rider_to~=nil then
        if proposal.result.rider_guid~=rider or not move or move.from~=original.hex or move.to~=proposal.result.rider_to
            or decision.postExpected[rider].hex~=move.to or decision.result.core.move_hexes~=1
            or not panel.adapter.coords.adjacent(move.to,target.hex,panel.adapter.grid) then
            return fail("actual one-step advance contact proof missing")
        end
        local straight=false
        for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
            if panel.adapter.coords.neighbor(move.from,dir,panel.adapter.grid)==move.to
                and panel.adapter.coords.neighbor(move.to,dir,panel.adapter.grid)==target.hex then straight=true end
        end
        if not straight then return fail("actual one-step advance contact route changed") end
        return {ok=true,one_step=true,start=move.to,origin=original.hex}
    end
    if proposal.request.sequence==nil
        or next(decision.position_moves or {}) or decision.result.core.move_hexes~=0
        or decision.postExpected[rider].hex~=original.hex
        or not panel.adapter.coords.adjacent(original.hex,target.hex,panel.adapter.grid) then
        return fail("actual adjacent advance opportunity contact proof missing")
    end
    return {ok=true,one_step=false,start=original.hex,origin=original.hex}
end
-- 19.17／19.18／19.19：反应窗口按反应方各出一份决定收据 <proposal>-decided。
-- 任一反应冲锋或机会冲锋都会中断原动作（19.17.3／19.18.3），反应移动与放弃不中断。
-- A completed 19.18 opportunity battle does not turn into a decline.
-- Accept only the narrow AS case with an unchanged moving counter and the
-- actual defeated cavalry elimination/finish chain. No synthetic receipts.
function M.completedOpportunityAS(panel,proposalId,guid)
    local proposal=panel.ruleReceipts[proposalId]
    local op=proposal and proposal.result and proposal.result.opportunity
    if not proposal or (proposal.kind~="assault_advance_proposal" and proposal.kind~="assault_reserve_reaction_proposal") or proposal.used
        or proposal.guid~=guid or not op or not op.opportunity_reactions or op.opportunity_fire
        or type(op.reaction_proposals)~="table" or #op.reaction_proposals~=1 then return fail("actual single opportunity proposal required") end
    local decisionId=op.reaction_proposals[1].."-decided"
    local decision=panel.ruleReceipts[decisionId]
    if not decision or decision.kind~="cavalry_reaction_decision" or decision.decision~="opportunity_charge"
        or decision.used or decision.proposal_id~=op.reaction_proposals[1] or not decision.postExpected then return fail("successful opportunity decision required") end
    local rider=decision.guid
    if not decision.expected or not decision.expected[rider] then return fail("opportunity decision rider snapshot missing") end
    local oneStepAdvance=proposal.kind=="assault_advance_proposal" and proposal.result.rider_to~=nil
    if proposal.kind=="assault_reserve_reaction_proposal" or oneStepAdvance then
        local move=decision.position_moves and decision.position_moves[rider]
        if proposal.result.rider_guid~=rider or not equal(proposal.expected,decision.expected) or not equal(proposal.position_snapshot,decision.position_snapshot)
            or not move or move.from~=proposal.expected[rider].hex or move.to~=proposal.result.rider_to
            or decision.postExpected[rider].hex~=move.to or decision.result.core.move_hexes~=1 then return fail("actual opportunity motion proof missing") end
        if oneStepAdvance then
            local target=proposal.expected[guid]
            if not target or not target.in_assault or target.hex~=proposal.result.from
                or (target.state~="disorder" and (proposal.result.advance_kind=="entry" or target.state~="good"))
                or not panel.adapter.coords.adjacent(move.to,target.hex,panel.adapter.grid) then
                return fail("actual one-step advance contact proof missing")
            end
            local straight=false
            for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
                if panel.adapter.coords.neighbor(move.from,dir,panel.adapter.grid)==move.to
                    and panel.adapter.coords.neighbor(move.to,dir,panel.adapter.grid)==target.hex then straight=true end
            end
            if not straight then return fail("actual one-step advance contact route changed") end
        end
    end
    local source=false
    for _,entry in ipairs(op.reaction_sources or {}) do
        local uid=type(entry.unit)=="table" and entry.unit.id or entry.unit
        if uid==rider and entry.side==decision.expected[rider].side then source=true end
    end
    if not source then return fail("opportunity source mismatch") end
    local function battleKey(step)return "charge-"..#decisionId..":"..decisionId..":"..step end
    local resist=panel.ruleReceipts[battleKey("resist")]
    local fire=panel.ruleReceipts[battleKey("defensive-fire")]
    local melee=panel.ruleReceipts[battleKey("melee")]
    local outcome=panel.ruleReceipts[battleKey("outcome")]
    local removal=panel.ruleReceipts["eliminate-"..rider]
    local finish=panel.ruleReceipts[battleKey("finish")]
    if not resist or resist.kind~="cavalry_charge_resist" or not fire or fire.kind~="cavalry_defensive_fire"
        or not melee or melee.kind~="cavalry_charge_melee" or melee.result.opportunity_source~=decisionId
        or melee.result.code~="AS" or not outcome or outcome.kind~="cavalry_charge_outcome"
        or outcome.result.code~="AS" or outcome.result.surrender_guid~=rider
        or not removal or removal.kind~="elimination"
        or not finish or finish.kind~="cavalry_charge_finish" or finish.used or not finish.result.attacker_removed then
        return fail("actual opportunity battle AS removal and finish required")
    end
    for _,pair in ipairs({{decision,resist},{resist,fire},{fire,melee},{melee,outcome}}) do
        if not pair[1].postExpected or not pair[2].expected then return fail("opportunity combat snapshot missing") end
        for _,uid in ipairs({rider,guid}) do
            if not equal(pair[1].postExpected[uid],pair[2].expected[uid]) then return fail("opportunity battle snapshot chain broken",uid) end
        end
    end
    local actualRider,actualMover=panel:unitState(rider),panel:unitState(guid)
    if not actualRider or not actualRider.removed or actualRider.strength~=0 or panel.adapter.positions[rider]~=nil
        or not equal(removal.expected[rider],outcome.postExpected[rider]) or not equal(removal.postExpected[rider],actualRider)
        or not equal(finish.expected[guid],outcome.postExpected[guid]) or not equal(finish.postExpected[guid],actualMover) then
        return fail("opportunity battle physical removal or finish changed")
    end
    local unchanged=copy(proposal.expected[guid])
    if not unchanged then return fail("opportunity mover snapshot missing") end
    unchanged.charge_targeted=false
    if not equal(unchanged,actualMover) or panel.adapter.positions[guid]~=proposal.result.from then
        return fail("opportunity target changed; dedicated aftermath resolver required")
    end
    for uid,state in pairs(proposal.expected) do
        if uid~=rider and uid~=guid and (not equal(state,panel:unitState(uid)) or panel.adapter.positions[uid]~=state.hex) then
            return fail("other board participant changed",uid)
        end
    end
    for uid in pairs(panel.adapter.positions) do if not proposal.expected[uid] then return fail("new board participant during opportunity combat",uid) end end
    return {ok=true,rider=rider,decision_id=decisionId,finish_id=battleKey("finish"),removal_id="eliminate-"..rider,
        ids={proposalId,decisionId,battleKey("finish")}}
end
function M.completedOpportunityDS(panel,proposalId,guid)
    local proposal=panel.ruleReceipts[proposalId]
    local op=proposal and proposal.result and proposal.result.opportunity
    if not proposal or (proposal.kind~="assault_advance_proposal" and proposal.kind~="assault_reserve_reaction_proposal") or proposal.used
        or proposal.guid~=guid or not op or not op.opportunity_reactions or op.opportunity_fire
        or type(op.reaction_proposals)~="table" or #op.reaction_proposals~=1 then return fail("actual single opportunity proposal required") end
    local decisionId=op.reaction_proposals[1].."-decided"
    local decision=panel.ruleReceipts[decisionId]
    if not decision or decision.kind~="cavalry_reaction_decision" or decision.decision~="opportunity_charge"
        or decision.used or decision.proposal_id~=op.reaction_proposals[1] or not decision.postExpected then return fail("successful opportunity decision required") end
    local rider=decision.guid
    if not decision.expected or not decision.expected[rider] then return fail("opportunity decision rider snapshot missing") end
    -- 19.18.2：储备一格接敌与多堆推进一格接敌都先核实际决定位移与接敌几何。
    local contact
    if proposal.kind=="assault_reserve_reaction_proposal" then
        local move=decision.position_moves and decision.position_moves[rider]
        if proposal.result.rider_guid~=rider or not equal(proposal.expected,decision.expected) or not equal(proposal.position_snapshot,decision.position_snapshot)
            or not move or move.from~=proposal.expected[rider].hex or move.to~=proposal.result.rider_to
            or decision.postExpected[rider].hex~=move.to or decision.result.core.move_hexes~=1 then return fail("reserve opportunity motion proof missing") end
        contact={one_step=true,start=move.to,origin=proposal.expected[rider].hex}
    else
        contact=advanceOpportunityContact(panel,proposal,decision,rider,guid)
        if not contact.ok then return contact end
    end
    local source=false
    for _,entry in ipairs(op.reaction_sources or {}) do
        local uid=type(entry.unit)=="table" and entry.unit.id or entry.unit
        if uid==rider and entry.side==decision.expected[rider].side then source=true end
    end
    if not source then return fail("opportunity source mismatch") end
    local function battleKey(step)return "charge-"..#decisionId..":"..decisionId..":"..step end
    local resist=panel.ruleReceipts[battleKey("resist")]
    local fire=panel.ruleReceipts[battleKey("defensive-fire")]
    local melee=panel.ruleReceipts[battleKey("melee")]
    local outcome=panel.ruleReceipts[battleKey("outcome")]
    local removal=panel.ruleReceipts["eliminate-"..guid]
    local advance=panel.ruleReceipts[battleKey("advance")]
    local regroup=panel.ruleReceipts[battleKey("regroup")]
    local finish=panel.ruleReceipts[battleKey("finish")]
    if not resist or resist.kind~="cavalry_charge_resist" or not fire or fire.kind~="cavalry_defensive_fire"
        or not melee or melee.kind~="cavalry_charge_melee" or melee.result.opportunity_source~=decisionId
        or melee.result.code~="DS" or not outcome or outcome.kind~="cavalry_charge_outcome"
        or outcome.result.code~="DS" or outcome.result.surrender_guid~=guid
        or not removal or removal.kind~="elimination" or not advance or advance.kind~="cavalry_charge_advance"
        or not regroup or regroup.kind~="cavalry_charge_regroup" or regroup.result.declined~=true
        or not finish or finish.kind~="cavalry_charge_finish" or finish.used
        or finish.result.readiness_already_recorded~=true or finish.result.opportunity_source~=decisionId then
        return fail("actual opportunity DS advance, declined regroup and finish required")
    end
    for _,pair in ipairs({{decision,resist},{resist,fire},{fire,melee},{melee,outcome}}) do
        if not pair[1].postExpected or not pair[2].expected then return fail("opportunity combat snapshot missing") end
        for _,uid in ipairs({rider,guid}) do
            if not equal(pair[1].postExpected[uid],pair[2].expected[uid]) then return fail("opportunity battle snapshot chain broken",uid) end
        end
    end
    local actualRider,actualMover=panel:unitState(rider),panel:unitState(guid)
    local step=advance.result.step
    if not actualMover or not actualMover.removed or actualMover.strength~=0 or actualMover.in_assault~=false
        or panel.adapter.positions[guid]~=nil then return fail("DS mover removal state changed") end
    if not equal(removal.expected[guid],outcome.postExpected[guid]) or not equal(removal.postExpected[guid],actualMover) then return fail("DS removal receipt changed") end
    if not actualRider or actualRider.removed or actualRider.state~="disorder" or actualRider.readiness~="fatigued" or actualRider.charge_active
        or actualRider.hex~=proposal.result.from or panel.adapter.positions[rider]~=actualRider.hex then return fail("DS rider actual state changed") end
    if not step or step.from~=decision.postExpected[rider].hex or step.to~=actualRider.hex or #(advance.consumed_receipts or {})~=0 then return fail("DS actual advance step changed") end
    if not equal(outcome.postExpected[rider],advance.expected[rider]) then return fail("DS outcome to advance snapshot changed") end
    if not equal(advance.postExpected[rider],regroup.expected[rider]) then return fail("DS advance to regroup snapshot changed") end
    if not equal(regroup.postExpected[rider],finish.expected[rider]) then return fail("DS regroup to finish snapshot changed") end
    if not equal(finish.postExpected[rider],actualRider) then return fail("DS finish snapshot changed") end
    for uid,state in pairs(proposal.expected) do
        if uid~=rider and uid~=guid and (not equal(state,panel:unitState(uid)) or panel.adapter.positions[uid]~=state.hex) then
            return fail("other board participant changed",uid)
        end
    end
    for uid in pairs(panel.adapter.positions) do if not proposal.expected[uid] then return fail("new board participant during opportunity combat",uid) end end
    return {ok=true,ds=true,rider=rider,decision_id=decisionId,finish_id=battleKey("finish"),removal_id="eliminate-"..guid,
        rider_state=copy(actualRider),mover_state=copy(actualMover),ids={proposalId,decisionId,battleKey("finish")}}
end
-- Actual one-step reserve AD: surviving rider physically flinched; original target may not resume voluntary movement.
local function completedReserveOpportunityRetreat(panel,proposalId,guid,wantRout,advance)
    local proposal=panel.ruleReceipts[proposalId]
    local op=proposal and proposal.result and proposal.result.opportunity
    if not proposal or proposal.kind~=(advance and "assault_advance_proposal" or "assault_reserve_reaction_proposal") or proposal.used
        or proposal.guid~=guid or not op or not op.opportunity_reactions or op.opportunity_fire
        or type(op.reaction_proposals)~="table" or #op.reaction_proposals~=1 then return fail("actual single opportunity proposal required") end
    local decisionId=op.reaction_proposals[1].."-decided"
    local decision=panel.ruleReceipts[decisionId]
    if not decision or decision.kind~="cavalry_reaction_decision" or decision.decision~="opportunity_charge"
        or decision.used or decision.proposal_id~=op.reaction_proposals[1] or not decision.postExpected then return fail("successful opportunity decision required") end
    local rider=decision.guid
    if not decision.expected or not decision.expected[rider] then return fail("opportunity decision rider snapshot missing") end
    -- 19.18.2：储备一格接敌与多堆推进一格接敌都先核实际决定位移与接敌几何。
    local contact
    if proposal.kind=="assault_reserve_reaction_proposal" then
        local move=decision.position_moves and decision.position_moves[rider]
        if proposal.result.rider_guid~=rider or not equal(proposal.expected,decision.expected) or not equal(proposal.position_snapshot,decision.position_snapshot)
            or not move or move.from~=proposal.expected[rider].hex or move.to~=proposal.result.rider_to
            or decision.postExpected[rider].hex~=move.to or decision.result.core.move_hexes~=1 then return fail("reserve opportunity motion proof missing") end
        contact={one_step=true,start=move.to,origin=proposal.expected[rider].hex}
    else
        contact=advanceOpportunityContact(panel,proposal,decision,rider,guid)
        if not contact.ok then return contact end
    end
    local source=false
    for _,entry in ipairs(op.reaction_sources or {}) do
        local uid=type(entry.unit)=="table" and entry.unit.id or entry.unit
        if uid==rider and entry.side==decision.expected[rider].side then source=true end
    end
    if not source then return fail("opportunity source mismatch") end
    local function battleKey(step)return "charge-"..#decisionId..":"..decisionId..":"..step end
    local resist=panel.ruleReceipts[battleKey("resist")]
    local fire=panel.ruleReceipts[battleKey("defensive-fire")]
    local melee=panel.ruleReceipts[battleKey("melee")]
    local outcome=panel.ruleReceipts[battleKey("outcome")]
    local finish=panel.ruleReceipts[battleKey("finish")]
    local code=melee and melee.result.code
    local distance=type(code)=="string" and tonumber(code:match("^AD(%d+)$"))
    local rout=code=="AR"
    if wantRout~=rout or not rout and (not distance or distance<=0) then return fail("reserve retreat outcome type mismatch") end
    if not resist or resist.kind~="cavalry_charge_resist" or not fire or fire.kind~="cavalry_defensive_fire"
        or not melee or melee.kind~="cavalry_charge_melee" or melee.result.opportunity_source~=decisionId
        or not outcome or outcome.kind~="cavalry_charge_outcome"
        or outcome.result.code~=code or outcome.result.surrender_guid
        or not finish or finish.kind~="cavalry_charge_finish" or finish.used
        or not (finish.result.attacker_removed==true
            or (finish.result.readiness_already_recorded==true and finish.result.opportunity_source==decisionId)) then
        return fail("actual reserve opportunity AD retreat and finish required")
    end
    local lethal=outcome.result.retreat_eliminated==true
    if lethal then
        -- 10.5 + 19.17/19.18.3：败退离格损兵归零，实体退场后再完成收据；无后续退移或集结。
        local removal=panel.ruleReceipts["eliminate-"..rider]
        if not advance or outcome.result.retreat_guid~=rider or outcome.result.retreat_reason~="retreat_loss_elimination"
            or outcome.result.rout_guid~=nil or outcome.result.applied~=nil
            or not removal or removal.kind~="elimination" or removal.guid~=rider
            or finish.request.marker_flipped~=false or finish.result.attacker_removed~=true
            or finish.result.readiness_already_recorded==true then
            return fail("actual fatal opportunity retreat removal and finish required")
        end
        local path=outcome.result.path
        local actual=outcome.result.actual_path
        local fstart=decision.postExpected[rider].hex
        local before=outcome.expected[rider]
        local after=outcome.postExpected[rider]
        local actualRider,actualMover=panel:unitState(rider),panel:unitState(guid)
        if not path or path.status~="ok" or path.mode~=(rout and "rout" or "flinch") or type(path.path)~="table" or #path.path<2
            or path.path[1]~=fstart or path.path[#path.path]~=path.final_hex
            or type(path.retreat_loss)~="number" or path.retreat_loss<before.strength
            or type(actual)~="table" or #actual<2 or #actual>#path.path
            or after.hex~=outcome.result.actual_final_hex or actual[#actual]~=after.hex
            or type(path.lost_hexes)~="table" or path.lost_hexes[before.strength]~=actual[#actual-1]
            or after.strength~=0 or after.charge_active~=false or after.charge_contact~=false then
            return fail("fatal retreat actual departure prefix changed")
        end
        for i=1,#actual do if actual[i]~=path.path[i] then return fail("fatal retreat actual prefix mismatch") end end
        for i=2,#actual do
            if not panel.adapter.coords.adjacent(actual[i-1],actual[i],panel.adapter.grid) then return fail("fatal retreat path not adjacent") end
        end
        for _,pair in ipairs({{decision,resist},{resist,fire},{fire,melee},{melee,outcome}}) do
            if not pair[1].postExpected or not pair[2].expected then return fail("opportunity combat snapshot missing") end
            for _,uid in ipairs({rider,guid}) do
                if not equal(pair[1].postExpected[uid],pair[2].expected[uid]) then return fail("opportunity battle snapshot chain broken",uid) end
            end
        end
        if not equal(outcome.postExpected[guid],finish.expected[guid]) or not equal(finish.postExpected[guid],actualMover) then
            return fail("fatal retreat finish snapshot changed")
        end
        if not actualRider or not actualRider.removed or actualRider.strength~=0 or panel.adapter.positions[rider]~=nil
            or not equal(removal.expected[rider],outcome.postExpected[rider]) or not equal(removal.postExpected[rider],actualRider) then
            return fail("fatal retreat removal receipt changed")
        end
        local unchangedFatal=copy(proposal.expected[guid])
        if not unchangedFatal then return fail("opportunity mover snapshot missing") end
        unchangedFatal.charge_targeted=false
        if not equal(unchangedFatal,actualMover) or panel.adapter.positions[guid]~=proposal.result.from then
            return fail("opportunity target changed; dedicated aftermath resolver required")
        end
        for uid,state in pairs(proposal.expected) do
            if uid~=rider and uid~=guid and (not equal(state,panel:unitState(uid)) or panel.adapter.positions[uid]~=state.hex) then
                return fail("other board participant changed",uid)
            end
        end
        for uid in pairs(panel.adapter.positions) do if not proposal.expected[uid] then return fail("new board participant during opportunity combat",uid) end end
        return {ok=true,ad=not rout,ar=rout,code=code,eliminated=true,rider=rider,decision_id=decisionId,finish_id=battleKey("finish"),
            removal_id="eliminate-"..rider,rider_state=copy(actualRider),ids={proposalId,decisionId,battleKey("finish")}}
    end
    if (rout and outcome.result.rout_guid~=rider) or (not rout and outcome.result.rout_guid~=nil)
        or type(outcome.result.automatic_retreat_zones)~="table" or not outcome.result.applied or outcome.result.applied.status~="ok"
        or finish.result.readiness_already_recorded~=true or finish.result.opportunity_source~=decisionId or finish.result.attacker_removed==true then
        return fail("actual reserve opportunity AD retreat and finish required")
    end
    for _,pair in ipairs({{decision,resist},{resist,fire},{fire,melee},{melee,outcome},{outcome,finish}}) do
        if not pair[1].postExpected or not pair[2].expected then return fail("opportunity combat snapshot missing") end
        for _,uid in ipairs({rider,guid}) do
            if not equal(pair[1].postExpected[uid],pair[2].expected[uid]) then return fail("opportunity battle snapshot chain broken",uid) end
        end
    end
    local actualRider,actualMover=panel:unitState(rider),panel:unitState(guid)
    local path=outcome.result.path
    local retreat=outcome.position_moves and outcome.position_moves[rider]
    local start=decision.postExpected[rider].hex
    if not path or path.status~="ok" or type(path.retreated_hexes)~="number" or path.retreated_hexes<=0
        or (not rout and (path.mode~="flinch" or path.retreated_hexes~=distance)) or type(path.path)~="table"
        or #path.path~=path.retreated_hexes+1 or path.path[1]~=start or path.path[#path.path]~=path.final_hex
        or not retreat or retreat.from~=start or retreat.to~=path.final_hex
        or not actualRider or actualRider.removed or actualRider.state~=(rout and "pgd" or "disorder") or actualRider.formation~=(rout and "pgd" or "line")
        or actualRider.readiness~="fatigued" or not actualRider.charge_flipped or actualRider.charge_active or actualRider.charge_contact
        or actualRider.hex~=retreat.to or panel.adapter.positions[rider]~=actualRider.hex
        or type(path.retreat_loss)~="number" or actualRider.strength~=outcome.expected[rider].strength-path.retreat_loss
        or actualRider.strength<=0 or not equal(finish.postExpected[rider],actualRider) then return fail("reserve AD actual retreat or finish changed") end
    for i=2,#path.path do
        if not panel.adapter.coords.adjacent(path.path[i-1],path.path[i],panel.adapter.grid) then return fail("reserve AD actual retreat path changed") end
    end
    if rout then
        local printed=outcome.expected[rider].printed_movement or outcome.expected[rider].printed_mp
        if type(printed)~="number" or printed<=0 or type(path.allowance)~="table" or path.allowance.allowance~=math.floor(printed*1.5+0.5)
            or path.mode~="rout" or type(path.total_cost)~="number" or type(path.remaining_mp)~="number"
            or path.total_cost<=0 or path.remaining_mp<0 or path.total_cost+path.remaining_mp~=path.allowance.allowance
            or actualRider.remaining_mp~=0 or type(actualRider.facing)~="table" or actualRider.facing.all_around~=true then
            return fail("reserve AR actual budget or PGD state changed")
        end
        local nearest
        for uid,state in pairs(proposal.expected) do
            if state.side~=actualRider.side and (state.arm or state.kind)=="infantry" and state.strength>0 then
                local route=panel.adapter.coords.route(state.hex,actualRider.hex,panel.adapter.grid)
                if not route.ok then return fail("reserve AR enemy distance unresolved",uid) end
                nearest=not nearest and route.steps or math.min(nearest,route.steps)
            end
        end
        if not nearest or nearest~=path.final_distance then return fail("reserve AR actual final distance changed") end
        if path.ended=="cover_reached" or path.ended=="distance_15" then
            if nearest<15 or (path.cover_reached==true)~=(path.ended=="cover_reached") then return fail("reserve AR verified cover threshold required") end
        elseif path.remaining_mp~=0 or nearest>=15 then return fail("reserve AR actual movement incomplete") end
    end
    local unchanged=copy(proposal.expected[guid])
    if not unchanged then return fail("opportunity mover snapshot missing") end
    unchanged.charge_targeted=false
    if not equal(unchanged,actualMover) or not equal(finish.postExpected[guid],actualMover) or panel.adapter.positions[guid]~=proposal.result.from then
        return fail("opportunity target changed; dedicated aftermath resolver required")
    end
    for uid,state in pairs(proposal.expected) do
        if uid~=rider and uid~=guid and (not equal(state,panel:unitState(uid)) or panel.adapter.positions[uid]~=state.hex) then
            return fail("other board participant changed",uid)
        end
    end
    for uid in pairs(panel.adapter.positions) do if not proposal.expected[uid] then return fail("new board participant during opportunity combat",uid) end end
    return {ok=true,ad=not rout,ar=rout,code=code,rider=rider,decision_id=decisionId,finish_id=battleKey("finish"),rider_state=copy(actualRider),
        ids=advance and {proposalId,decisionId,battleKey("finish")} or nil}
end
function M.completedReserveOpportunityAD(panel,proposalId,guid)
    return completedReserveOpportunityRetreat(panel,proposalId,guid,false)
end
function M.completedReserveOpportunityAR(panel,proposalId,guid)
    return completedReserveOpportunityRetreat(panel,proposalId,guid,true)
end
function M.completedAdvanceOpportunityAR(panel,proposalId,guid)
    return completedReserveOpportunityRetreat(panel,proposalId,guid,true,true)
end
function M.completedAdvanceOpportunityAD(panel,proposalId,guid)
    return completedReserveOpportunityRetreat(panel,proposalId,guid,false,true)
end
-- Verify actual surviving DD/DR target displacement and the entire post-melee chain.
local function completedReserveOpportunityDefenderRetreat(panel,proposalId,guid,wantRout,shared)
    local proposal=panel.ruleReceipts[proposalId]
    local op=proposal and proposal.result and proposal.result.opportunity
    if not proposal or proposal.kind~=(shared and "assault_advance_proposal" or "assault_reserve_reaction_proposal") or proposal.used
        or proposal.guid~=guid or not op or not op.opportunity_reactions or op.opportunity_fire
        or type(op.reaction_proposals)~="table" or #op.reaction_proposals~=1 then return fail("actual single opportunity proposal required") end
    local decisionId=op.reaction_proposals[1].."-decided"
    local decision=panel.ruleReceipts[decisionId]
    if not decision or decision.kind~="cavalry_reaction_decision" or decision.decision~="opportunity_charge"
        or decision.used or decision.proposal_id~=op.reaction_proposals[1] or not decision.postExpected then return fail("successful opportunity decision required") end
    local rider=decision.guid
    local move=decision.position_moves and decision.position_moves[rider]
    if not decision.expected or not decision.expected[rider] then return fail("opportunity rider snapshot missing") end
    local start=decision.postExpected[rider].hex
    if shared then
        local contact=advanceOpportunityContact(panel,proposal,decision,rider,guid)
        if not contact.ok then return contact end
    elseif proposal.result.rider_guid~=rider
        or not equal(proposal.expected,decision.expected) or not equal(proposal.position_snapshot,decision.position_snapshot)
        or not move or move.from~=proposal.expected[rider].hex or move.to~=proposal.result.rider_to
        or start~=move.to or decision.result.core.move_hexes~=1 then return fail("reserve opportunity motion proof missing") end
    local source=false
    for _,entry in ipairs(op.reaction_sources or {}) do
        local uid=type(entry.unit)=="table" and entry.unit.id or entry.unit
        if uid==rider and entry.side==decision.expected[rider].side then source=true end
    end
    if not source then return fail("opportunity source mismatch") end
    local function battleKey(step)return "charge-"..#decisionId..":"..decisionId..":"..step end
    local resist=panel.ruleReceipts[battleKey("resist")]
    local fire=panel.ruleReceipts[battleKey("defensive-fire")]
    local melee=panel.ruleReceipts[battleKey("melee")]
    local outcome=panel.ruleReceipts[battleKey("outcome")]
    local advance=panel.ruleReceipts[battleKey("advance")]
    local recall=panel.ruleReceipts[battleKey("recall")]
    local pursuit=panel.ruleReceipts[battleKey("pursuit")]
    local regroup=panel.ruleReceipts[battleKey("regroup")]
    local finish=panel.ruleReceipts[battleKey("finish")]
    local code=melee and melee.result.code
    local distance=type(code)=="string" and tonumber(code:match("^DD(%d+)$"))
    local rout=code=="DR" or shared and distance~=nil and outcome and outcome.result.rout_guid==guid or false
    if rout~=wantRout or (shared and not rout) or (not rout and (not distance or distance<=0)) or not resist or resist.kind~="cavalry_charge_resist" or not fire or fire.kind~="cavalry_defensive_fire"
        or melee.kind~="cavalry_charge_melee" or melee.result.opportunity_source~=decisionId
        or not outcome or outcome.kind~="cavalry_charge_outcome" or outcome.result.code~=code or outcome.result.retreat_eliminated
        or (rout and outcome.result.rout_guid~=guid) or (not rout and outcome.result.rout_guid~=nil)
        or outcome.result.surrender_guid or type(outcome.result.automatic_retreat_zones)~="table"
        or not advance or advance.kind~="cavalry_charge_advance" or type(advance.result.automatic_post_zones)~="table"
        or not recall or recall.kind~="cavalry_charge_recall" or type(recall.result.automatic_post_zones)~="table"
        or (recall.result.recalled and pursuit) or (not recall.result.recalled and (not pursuit or pursuit.kind~="cavalry_charge_pursuit"
            or type(pursuit.result.automatic_post_zones)~="table" or pursuit.result.eliminated_guid and pursuit.result.eliminated_guid~=guid))
        or not regroup or regroup.kind~="cavalry_charge_regroup" or regroup.result.declined~=true or type(regroup.result.automatic_post_zones)~="table"
        or not finish or finish.kind~="cavalry_charge_finish" or finish.used or not finish.result.readiness_already_recorded
        or finish.result.opportunity_source~=decisionId then return fail("actual reserve defender retreat retreat, advance, pursuit or recall and finish required") end
    -- A recalled rider must have a real, locked 19.8/19.11.3 table roll,
    -- not merely a claimed skipped pursuit. The recall action moves nobody.
    local roll=recall.result.recall
    if not recall.request or type(recall.request.attempt_recall)~="boolean"
        or type(recall.result.recalled)~="boolean" or next(recall.position_moves or {})
        or not equal(recall.expected,recall.postExpected) then return fail("actual recall receipt changed") end
    if recall.request.attempt_recall then
        local die=recall.request.recall_die
        if not roll or roll.status~="ok" or type(die)~="number" or die%1~=0 or die<1 or die>6
            or roll.die~=die or roll.success~=recall.result.recalled or recall.result.blocked
            or (roll.success and roll.may_end_charge~=true)
            or (not roll.success and roll.must_pursue~=true) then return fail("actual pursuit recall table roll changed") end
    elseif roll or recall.result.recalled or recall.request.recall_die~=nil then
        return fail("actual recall decision changed")
    end
    local fatal=pursuit and pursuit.result.eliminated_guid==guid
    local removal=fatal and panel.ruleReceipts["eliminate-"..guid]
    if fatal and (not removal or removal.kind~="elimination" or removal.guid~=guid
        or not equal(removal.expected[guid],pursuit.postExpected[guid]) or regroup.expected[guid]~=nil
        or finish.expected[guid]~=nil or panel.adapter.positions[guid]~=nil) then return fail("actual pursuit physical removal required") end
    local chain={{decision,resist},{resist,fire},{fire,melee},{melee,outcome},{outcome,advance},{advance,recall}}
    if pursuit then chain[#chain+1]={recall,pursuit};chain[#chain+1]={pursuit,regroup}
    else chain[#chain+1]={recall,regroup} end
    chain[#chain+1]={regroup,finish}
    for _,pair in ipairs(chain) do
        if not pair[1].postExpected or not pair[2].expected then return fail("reserve defender retreat snapshot missing") end
        for _,uid in ipairs({rider,guid}) do
            if not (fatal and uid==guid and pair[1]==pursuit and pair[2]==regroup)
                and not equal(pair[1].postExpected[uid],pair[2].expected[uid]) then return fail("reserve defender retreat snapshot chain broken",uid) end
        end
    end
    local path=outcome.result.path
    local targetMove=outcome.position_moves and outcome.position_moves[guid]
    local step=advance.result.step
    local riderMove=advance.position_moves and advance.position_moves[rider]
    if not path or path.status~="ok" or path.mode~=(rout and "rout" or "flinch") or path.removed
        or type(path.retreated_hexes)~="number" or path.retreated_hexes<=0 or (not rout and path.retreated_hexes~=distance)
        or type(path.path)~="table" or #path.path~=path.retreated_hexes+1 or path.path[1]~=proposal.result.from or path.path[#path.path]~=path.final_hex
        or not targetMove or targetMove.from~=proposal.result.from or targetMove.to~=path.final_hex
        or not step or step.from~=start or step.to~=proposal.result.from or not riderMove
        or riderMove.from~=start or riderMove.to~=step.to or #(advance.consumed_receipts or {})~=0
        or type(path.retreat_loss)~="number" or outcome.postExpected[guid].strength~=outcome.expected[guid].strength-path.retreat_loss
        or outcome.postExpected[guid].hex~=path.final_hex or outcome.postExpected[guid].state~=(rout and "pgd" or "disorder") then return fail("reserve defender actual retreat or advance changed") end
    if rout then
        local printed=outcome.expected[guid].printed_movement or outcome.expected[guid].printed_mp
        local pgd=outcome.postExpected[guid]
        if type(printed)~="number" or printed<=0 or type(path.allowance)~="table" or path.allowance.allowance~=math.floor(printed*1.5+0.5)
            or type(path.total_cost)~="number" or type(path.remaining_mp)~="number" or path.total_cost<=0 or path.remaining_mp<0
            or path.total_cost+path.remaining_mp~=path.allowance.allowance or pgd.formation~="pgd" or pgd.remaining_mp~=0
            or type(pgd.facing)~="table" or pgd.facing.all_around~=true then return fail("reserve DR actual budget or PGD state changed") end
        local nearest
        for uid,state in pairs(outcome.expected) do
            local arm=state.arm or state.kind
            if state.side~=pgd.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and state.strength>0 then
                local route=panel.adapter.coords.route(state.hex,pgd.hex,panel.adapter.grid)
                if not route.ok then return fail("reserve DR enemy distance unresolved",uid) end
                nearest=not nearest and route.steps or math.min(nearest,route.steps)
            end
        end
        if not nearest or nearest~=path.final_distance then return fail("reserve DR actual final distance changed") end
        if path.ended=="cover_reached" or path.ended=="distance_15" then
            if nearest<15 or (path.cover_reached==true)~=(path.ended=="cover_reached") then return fail("reserve DR verified cover threshold required") end
        elseif path.remaining_mp~=0 or nearest>=15 then return fail("reserve DR actual movement incomplete") end
    end
    for i=2,#path.path do
        if not panel.adapter.coords.adjacent(path.path[i-1],path.path[i],panel.adapter.grid) then return fail("reserve defender retreat actual retreat path changed") end
    end
    local finalRider=step.to
    local losses=0
    if pursuit then
        if not pursuit.result.rules or type(pursuit.result.steps)~="table" or type(pursuit.result.losses)~="number"
            or #pursuit.result.steps>math.min(rout and 3 or distance,#path.path-1) or #(pursuit.consumed_receipts or {})~=0
            or pursuit.result.rules.hexes~=#pursuit.result.steps or pursuit.result.rules.losses~=pursuit.result.losses then return fail("reserve defender retreat pursuit receipt changed") end
        for i,s in ipairs(pursuit.result.steps) do
            if s.from~=finalRider or s.to~=path.path[i+1] then return fail("reserve defender retreat pursuit path changed") end
            finalRider=s.to
        end
        local actualMove=pursuit.position_moves and pursuit.position_moves[rider]
        if pursuit.result.hex~=finalRider or (#pursuit.result.steps>0 and (not actualMove or actualMove.from~=step.to or actualMove.to~=finalRider))
            or (#pursuit.result.steps==0 and actualMove) then return fail("reserve defender retreat pursuit final hex changed") end
        losses=pursuit.result.losses
    end
    local actualRider,actualMover=panel:unitState(rider),panel:unitState(guid)
    if fatal then
        local zero=pursuit.postExpected[guid]
        if not actualMover or not actualMover.removed or not zero or zero.strength~=0 or zero.points~=0
            or actualMover.strength~=0 or actualMover.points~=0 or actualMover.in_assault~=false or actualMover.charge_targeted
            or actualMover.assault_target or zero.hex~=path.final_hex or actualMover.hex~=path.final_hex
            or outcome.postExpected[guid].strength~=losses or not equal(removal.postExpected[guid],actualMover)
            or not equal(removal.expected[guid],zero) or panel.adapter.positions[guid]~=nil then
            return fail("actual pursuit defender elimination changed")
        end
    elseif not actualMover or actualMover.removed or actualMover.state~=(rout and "pgd" or "disorder")
        or (rout and (actualMover.formation~="pgd" or actualMover.remaining_mp~=0 or type(actualMover.facing)~="table" or actualMover.facing.all_around~=true))
        or actualMover.charge_targeted or (shared and actualMover.in_assault~=true or not shared and actualMover.in_assault) or actualMover.assault_target
        or actualMover.strength<=0 or actualMover.strength~=outcome.postExpected[guid].strength-losses
        or actualMover.hex~=path.final_hex or panel.adapter.positions[guid]~=actualMover.hex or not equal(finish.postExpected[guid],actualMover) then
        return fail("reserve defender retreat final position or state changed")
    end
    if not actualRider or actualRider.removed or actualRider.state~="disorder" or actualRider.readiness~="fatigued"
        or not actualRider.charge_flipped or actualRider.charge_active or actualRider.charge_contact
        or actualRider.hex~=finalRider or panel.adapter.positions[rider]~=finalRider or not equal(finish.postExpected[rider],actualRider) then
        return fail("reserve defender retreat final position or state changed")
    end
    for uid,state in pairs(proposal.expected) do
        if uid~=rider and uid~=guid and (not equal(state,panel:unitState(uid)) or panel.adapter.positions[uid]~=state.hex) then
            return fail("other board participant changed",uid)
        end
    end
    for uid in pairs(panel.adapter.positions) do if not proposal.expected[uid] then return fail("new board participant during opportunity combat",uid) end end
    return {ok=true,dd=distance~=nil,dr=code=="DR",code=code,rider=rider,decision_id=decisionId,finish_id=battleKey("finish"),
        rider_state=copy(actualRider),mover_state=copy(actualMover),defender_pgd=shared and rout or nil,
        defender_removed=fatal and true or nil,removal_id=fatal and "eliminate-"..guid or nil,
        recalled=recall.result.recalled,recall_attempted=recall.request.attempt_recall,
        ids=shared and {proposalId,decisionId,battleKey("finish")} or nil}
end
function M.completedReserveOpportunityDD(panel,proposalId,guid)
    return completedReserveOpportunityDefenderRetreat(panel,proposalId,guid,false)
end
function M.completedReserveOpportunityDR(panel,proposalId,guid)
    return completedReserveOpportunityDefenderRetreat(panel,proposalId,guid,true)
end
function M.completedAdvanceOpportunityDefenderPGD(panel,proposalId,guid)
    return completedReserveOpportunityDefenderRetreat(panel,proposalId,guid,true,true)
end
local function completedOpportunityBounce(panel,proposalId,guid,advance)
    local proposal=panel.ruleReceipts[proposalId]
    local op=proposal and proposal.result and proposal.result.opportunity
    if not proposal or proposal.kind~=(advance and "assault_advance_proposal" or "assault_reserve_reaction_proposal") or proposal.used
        or proposal.guid~=guid or not op or not op.opportunity_reactions or op.opportunity_fire
        or type(op.reaction_proposals)~="table" or #op.reaction_proposals~=1 then return fail("actual single opportunity proposal required") end
    local decisionId=op.reaction_proposals[1].."-decided"
    local decision=panel.ruleReceipts[decisionId]
    if not decision or decision.kind~="cavalry_reaction_decision" or decision.decision~="opportunity_charge"
        or decision.used or decision.proposal_id~=op.reaction_proposals[1] or not decision.postExpected then return fail("successful opportunity decision required") end
    local rider=decision.guid
    if not decision.expected or not decision.expected[rider] then return fail("opportunity decision rider snapshot missing") end
    -- 19.18.2：储备一格接敌与多堆推进一格接敌都先核实际决定位移与接敌几何。
    local contact
    if proposal.kind=="assault_reserve_reaction_proposal" then
        local move=decision.position_moves and decision.position_moves[rider]
        if proposal.result.rider_guid~=rider or not equal(proposal.expected,decision.expected) or not equal(proposal.position_snapshot,decision.position_snapshot)
            or not move or move.from~=proposal.expected[rider].hex or move.to~=proposal.result.rider_to
            or decision.postExpected[rider].hex~=move.to or decision.result.core.move_hexes~=1 then return fail("reserve opportunity motion proof missing") end
        contact={one_step=true,start=move.to,origin=proposal.expected[rider].hex}
    else
        contact=advanceOpportunityContact(panel,proposal,decision,rider,guid)
        if not contact.ok then return contact end
    end
    local source=false
    for _,entry in ipairs(op.reaction_sources or {}) do
        local uid=type(entry.unit)=="table" and entry.unit.id or entry.unit
        if uid==rider and entry.side==decision.expected[rider].side then source=true end
    end
    if not source then return fail("opportunity source mismatch") end
    local function battleKey(step)return "charge-"..#decisionId..":"..decisionId..":"..step end
    local resist=panel.ruleReceipts[battleKey("resist")]
    local fire=panel.ruleReceipts[battleKey("defensive-fire")]
    local melee=panel.ruleReceipts[battleKey("melee")]
    local moved=panel.ruleReceipts[battleKey("bounce-move")]
    local morale=panel.ruleReceipts[battleKey("bounce-morale")]
    local rout=panel.ruleReceipts[battleKey("bounce-rout")]
    local finish=panel.ruleReceipts[battleKey("finish")]
    if not resist or resist.kind~="cavalry_charge_resist" or not fire or fire.kind~="cavalry_defensive_fire"
        or not melee or melee.kind~="cavalry_charge_melee" or melee.result.opportunity_source~=decisionId or melee.result.code~="blank"
        or not moved or moved.kind~="cavalry_bounce_move"
        or type(moved.result.automatic_retreat_zones)~="table"
        or not finish or finish.kind~="cavalry_charge_finish" or finish.used
        or not (finish.result.attacker_removed==true
            or (finish.result.readiness_already_recorded==true and finish.result.opportunity_source==decisionId)) then
        return fail("actual reserve opportunity blank bounce and finish required")
    end
    local printed=moved.expected[rider].printed_movement
    if type(printed)~="number" or printed<=0 then return fail("reserve bounce printed movement missing") end
    local budget=math.floor(printed/3+0.5)
    local before=moved.expected[rider]
    local after=moved.postExpected[rider]
    local start=decision.postExpected[rider].hex
    local actualRider,actualMover=panel:unitState(rider),panel:unitState(guid)
    local function othersUnchanged()
        for uid,state in pairs(proposal.expected) do
            if uid~=rider and uid~=guid and (not equal(state,panel:unitState(uid)) or panel.adapter.positions[uid]~=state.hex) then
                return fail("other board participant changed",uid)
            end
        end
        for uid in pairs(panel.adapter.positions) do if not proposal.expected[uid] then return fail("new board participant during opportunity combat",uid) end end
        return nil
    end
    local function moverUnchanged()
        local unchanged=copy(proposal.expected[guid])
        if not unchanged then return fail("opportunity mover snapshot missing") end
        unchanged.charge_targeted=false
        if not equal(unchanged,actualMover) or not equal(finish.postExpected[guid],actualMover) or panel.adapter.positions[guid]~=proposal.result.from then
            return fail("opportunity target changed; dedicated aftermath resolver required")
        end
        return nil
    end
    if moved.result.eliminated_guid then
        -- 19.9.3 + 10.5：弹回离格损失本身使兵力归零，实体退场后再完成收据；此后不再掷士气检定。
        local removal=panel.ruleReceipts["eliminate-"..rider]
        if not advance or moved.result.eliminated_guid~=rider or moved.result.retreat_reason~="retreat_loss_elimination"
            or morale or rout or not removal or removal.kind~="elimination" or removal.guid~=rider
            or finish.request.marker_flipped~=false or finish.result.attacker_removed~=true
            or finish.result.readiness_already_recorded==true then
            return fail("actual fatal opportunity bounce removal and finish required")
        end
        local path=moved.result.path
        local actual=moved.result.actual_path
        if not path or path.status~="ok" or path.mode~="bounce" or type(path.path)~="table" or #path.path<2
            or path.path[1]~=start or path.path[#path.path]~=path.final_hex
            or type(path.retreat_loss)~="number" or path.retreat_loss<before.strength
            or type(actual)~="table" or #actual<2 or #actual>#path.path
            or after.hex~=moved.result.actual_final_hex or actual[#actual]~=after.hex
            or type(path.lost_hexes)~="table" or path.lost_hexes[before.strength]~=actual[#actual-1]
            or moved.result.budget~=budget or path.total_cost~=budget or path.remaining_mp~=0 then
            return fail("fatal bounce actual departure prefix changed")
        end
        for i=1,#actual do if actual[i]~=path.path[i] then return fail("fatal bounce actual prefix mismatch") end end
        for i=2,#actual do
            if not panel.adapter.coords.adjacent(actual[i-1],actual[i],panel.adapter.grid) then return fail("fatal bounce path not adjacent") end
        end
        if after.strength~=0 or after.charge_active~=false or after.charge_contact~=false then return fail("fatal bounce rider snapshot changed") end
        for _,pair in ipairs({{decision,resist},{resist,fire},{fire,melee},{melee,moved}}) do
            if not pair[1].postExpected or not pair[2].expected then return fail("opportunity combat snapshot missing") end
            for _,uid in ipairs({rider,guid}) do
                if not equal(pair[1].postExpected[uid],pair[2].expected[uid]) then return fail("opportunity battle snapshot chain broken",uid) end
            end
        end
        if not equal(moved.postExpected[guid],finish.expected[guid]) or not equal(finish.postExpected[guid],actualMover) then
            return fail("fatal bounce finish snapshot changed")
        end
        if not actualRider or not actualRider.removed or actualRider.strength~=0 or panel.adapter.positions[rider]~=nil
            or not equal(removal.expected[rider],moved.postExpected[rider]) or not equal(removal.postExpected[rider],actualRider) then
            return fail("fatal bounce removal receipt changed")
        end
        local blocked=moverUnchanged() or othersUnchanged();if blocked then return blocked end
        return {ok=true,bounce=true,eliminated=true,code="blank",rider=rider,decision_id=decisionId,finish_id=battleKey("finish"),
            removal_id="eliminate-"..rider,rider_state=copy(actualRider),ids={proposalId,decisionId,battleKey("finish")}}
    end
    local passed=morale and morale.result and morale.result.passed==true
    if not morale or morale.kind~="cavalry_bounce_morale" or not morale.result.checked or morale.result.checked.status~="ok" or not morale.result.rule
        or morale.result.rule.state~=(passed and "disorder" or "pgd") or #morale.request.modifiers~=0
        or finish.result.readiness_already_recorded~=true or finish.result.opportunity_source~=decisionId or finish.result.attacker_removed==true
        or (passed and rout) or (not passed and (not rout or rout.kind~="cavalry_bounce_rout"
            or rout.result.eliminated_guid or type(rout.result.automatic_retreat_zones)~="table")) then
        return fail("reserve bounce morale or rout not resolved")
    end
    local chain={{decision,resist},{resist,fire},{fire,melee},{melee,moved},{moved,morale}}
    if rout then chain[#chain+1]={morale,rout};chain[#chain+1]={rout,finish}
    else chain[#chain+1]={morale,finish} end
    for _,pair in ipairs(chain) do
        if not pair[1].postExpected or not pair[2].expected then return fail("reserve bounce snapshot missing") end
        for _,uid in ipairs({rider,guid}) do
            if not equal(pair[1].postExpected[uid],pair[2].expected[uid]) then return fail("reserve bounce snapshot chain broken",uid) end
        end
    end
    local function actualPath(receipt,origin,mode)
        local path=receipt.result.path
        local move=receipt.position_moves and receipt.position_moves[rider]
        if not path or path.status~="ok" or path.mode~=mode or path.removed or path.retreated_hexes<=0
            or type(path.path)~="table" or #path.path~=path.retreated_hexes+1 or path.path[1]~=origin
            or path.path[#path.path]~=path.final_hex or not move or move.from~=origin or move.to~=path.final_hex
            or not equal(receipt.result.actual_path,path.path) or receipt.result.actual_final_hex~=path.final_hex
            or type(path.retreat_loss)~="number" or receipt.postExpected[rider].strength~=receipt.expected[rider].strength-path.retreat_loss
            or receipt.postExpected[rider].hex~=path.final_hex then return nil end
        for i=2,#path.path do
            if not panel.adapter.coords.adjacent(path.path[i-1],path.path[i],panel.adapter.grid) then return nil end
        end
        return path
    end
    local first=actualPath(moved,start,"bounce")
    if not first or (not advance and first.retreat_loss~=0) or (advance and (before.strength~=before.base
            or after.strength*2<=before.base or first.retreat_loss*2>=before.strength))
        or moved.result.budget~=budget or first.total_cost~=budget or first.remaining_mp~=0
        or morale.result.rounded_bounce_mp~=budget then return fail("reserve bounce actual expenditure changed") end
    local last=first
    if rout then
        last=actualPath(rout,first.final_hex,"rout")
        local full=math.floor(printed*1.5+0.5)
        if not last or not rout.result.full_allowance or rout.result.full_allowance.allowance~=full
            or rout.result.bounce_spent~=budget or rout.result.budget~=full-budget
            or last.total_cost+last.remaining_mp~=full-budget or last.remaining_mp<0 then return fail("reserve failed bounce actual PGD allowance changed") end
        local nearest
        for uid,state in pairs(proposal.expected) do
            if state.side~=moved.expected[rider].side and (state.arm or state.kind)=="infantry" and state.strength>0 then
                local distance=panel.adapter.coords.route(state.hex,last.final_hex,panel.adapter.grid)
                if not distance.ok then return fail("reserve failed bounce enemy distance unresolved",uid) end
                nearest=not nearest and distance.steps or math.min(nearest,distance.steps)
            end
        end
        if not nearest or nearest~=last.final_distance or (rout.result.cover_reached and (last.ended~="cover_reached" or nearest<15))
            or (not rout.result.cover_reached and last.remaining_mp~=0) then return fail("reserve failed bounce actual cover or distance changed") end
    end
    if not actualRider or actualRider.removed or actualRider.strength<=0 or actualRider.readiness~="fatigued"
        or actualRider.state~=(passed and "disorder" or "pgd") or actualRider.formation~=(passed and "line" or "pgd")
        or (not passed and (actualRider.remaining_mp~=0 or type(actualRider.facing)~="table" or actualRider.facing.all_around~=true))
        or not actualRider.charge_flipped or actualRider.charge_active or actualRider.charge_contact
        or actualRider.hex~=last.final_hex or panel.adapter.positions[rider]~=last.final_hex
        or not equal(finish.postExpected[rider],actualRider) then return fail("reserve bounce final actual rider changed") end
    local blocked=moverUnchanged() or othersUnchanged();if blocked then return blocked end
    return {ok=true,bounce=true,code="blank",rider=rider,decision_id=decisionId,finish_id=battleKey("finish"),rider_state=copy(actualRider),
        ids=advance and {proposalId,decisionId,battleKey("finish")} or nil}
end
function M.completedReserveOpportunityBounce(panel,proposalId,guid)
    return completedOpportunityBounce(panel,proposalId,guid,false)
end
function M.completedAdvanceOpportunityBounce(panel,proposalId,guid)
    return completedOpportunityBounce(panel,proposalId,guid,true)
end
local REACTION_CANCELS={reaction_charge=true,opportunity_charge=true}
local function reactionDecisions(panel,op,ids)
    local proposals=op.reaction_proposals
    if type(proposals)~="table" or #proposals==0 then return nil,"reaction proposals missing" end
    local cancel
    for _,pid in ipairs(proposals) do
        if not token(pid) then return nil,"reaction proposal id missing" end
        local rec=panel.ruleReceipts[pid.."-decided"]
        if not rec then return nil,"cavalry reaction not decided" end
        if rec.kind~="cavalry_reaction_decision" then return nil,"cavalry reaction receipt kind invalid" end
        if rec.proposal_id~=pid then return nil,"cavalry reaction proposal mismatch" end
        if not token(rec.decision) then return nil,"cavalry reaction decision missing" end
        local moved=rec.postExpected or rec.expected
        if type(moved)~="table" then return nil,"cavalry reaction board missing" end
        for guid,state in pairs(moved) do
            local cur=panel:unitState(guid)
            if cur and type(state.hex)=="string" and cur.hex~=state.hex then
                return nil,"cavalry reaction board changed"
            end
        end
        ids[#ids+1]=pid.."-decided"
        if REACTION_CANCELS[rec.decision] then
            cancel=cancel or {decision=rec.decision,proposal=pid,rider=rec.result and rec.result.rider}
        end
    end
    return {ids=ids,cancel=cancel}
end
function M.receipt(panel,step,plan)
    if not token(step.actionId) then return fail("invalid movement ID") end
    if plan.special then
        local record=plan.special.record
        local proposalId=plan.special.proposal_id
        local op=plan.opportunity
        if op.opportunity_reactions then
            -- 反应会移动第三方单位，位置一致性交由各 <proposal>-decided 的棋盘快照校验；此处只要求被移动单位仍在原格。
            local start=record.expected and record.expected[step.guid]
            local cur=panel:unitState(step.guid)
            if not start or not cur or start.hex~=cur.hex then
                return fail("special movement proposal position changed")
            end
        elseif not equal(record.position_snapshot,panel.adapter.positions) then
            return fail("special movement proposal position changed")
        end
        local ids={proposalId}
        if op.opportunity_reactions then
            local decided,why=reactionDecisions(panel,op,ids)
            if not decided then return fail(why) end
            local resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
                completed=decided.cancel==nil,allow_move=decided.cancel==nil,evidence=table.concat(ids,",")}
            if decided.cancel then
                resolution.cancelled=decided.cancel.decision
                resolution.reaction_rider=decided.cancel.rider
            end
            return {ok=true,ids=ids,resolution=resolution}
        end
        if op.opportunity_fire then
            local opId=id(step,"opportunity")
            local rec=panel.ruleReceipts[opId]
            if not rec then
                local legacyId=proposalId:gsub("%-proposal$","-decline")
                local legacy=panel.ruleReceipts[legacyId]
                if legacy and legacy.kind=="fire_displacement_decline"
                    and legacy.request and legacy.request.proposal_id==proposalId
                    and equal(legacy.expected,record.postExpected or record.expected)
                    and equal(legacy.position_snapshot,record.position_snapshot)
                    and equal(legacy.result and legacy.result.opportunity,op) then
                    local board,why=boardSnapshot(panel,legacy.postExpected or legacy.expected)
                    if not board then return fail(why) end
                    return {ok=true,ids={proposalId,legacyId},resolution={actionId=step.actionId,step=step.step,
                        from=step.from,to=step.to,completed=true,allow_move=true,evidence=proposalId..","..legacyId,legacy_declined=true}}
                end
                return fail("defending opportunity decision pending")
            end
            if not sameRule(rec,step,plan) then return fail("defending opportunity decision pending") end
            if rec.kind=="opportunity_decline" then
                if not currentMatch(panel,rec) then return fail("opportunity snapshot changed") end
                local board,why=boardSnapshot(panel,rec.postExpected or rec.expected)
                if not board then return fail(why) end
                ids[#ids+1]=opId
                return {ok=true,ids=ids,resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
                    completed=true,allow_move=true,evidence=table.concat(ids,",")}}
            end
            if rec.kind~="opportunity_shot" then return fail("defending opportunity decision pending") end
            if rec.result.remaining<=0 then
                if not currentMatch(panel,rec) then return fail("opportunity snapshot changed") end
                local board,why=boardSnapshot(panel,rec.postExpected or rec.expected)
                if not board then return fail(why) end
                ids[#ids+1]=opId
                return {ok=true,ids=ids,resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
                    completed=false,allow_move=false,cancelled="target_eliminated",evidence=table.concat(ids,",")}}
            end
            if rec.result.morale_required then
                local casualtyId=id(step,"casualty-morale")
                local check=panel.ruleReceipts[casualtyId]
                if not sameRule(check,step,plan) or not equal(check.expected,rec.postExpected) or not currentMatch(panel,check) then
                    return fail("opportunity casualty morale pending")
                end
                local board,why=boardSnapshot(panel,check.postExpected or check.expected)
                if not board then return fail(why) end
                ids[#ids+1]=casualtyId;ids[#ids+1]=opId
            else
                if not currentMatch(panel,rec) then return fail("opportunity snapshot changed") end
                local board,why=boardSnapshot(panel,rec.postExpected or rec.expected)
                if not board then return fail(why) end
                ids[#ids+1]=opId
            end
            return {ok=true,ids=ids,resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
                completed=true,allow_move=true,evidence=table.concat(ids,",")}}
        end
        local board,why=boardSnapshot(panel,record.postExpected or record.expected)
        if not board then return fail(why) end
        return {ok=true,ids=ids,resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
            completed=true,allow_move=true,evidence=proposalId}}
    end
    local ids={}
    local moraleId=id(step,"morale")
    local morale=panel.ruleReceipts[moraleId]
    local opId=id(step,"opportunity")
    local op=panel.ruleReceipts[opId]
    if morale and not morale.passed then return fail(morale.retreat_pending and "leave-zone morale failed; retreat pending" or "leave-zone morale failed; no movement",true) end
    if #plan.morale_checks>0 then
        if not sameRule(morale,step,plan) then return fail("leave-zone morale pending") end
        if op and op.kind=="opportunity_shot" then
            if not equal((morale.postExpected or morale.expected)[step.guid],op.expected[step.guid]) then return fail("opportunity sequence snapshot changed") end
        elseif not currentMatch(panel,morale) then return fail("leave-zone morale snapshot changed") end
        ids[#ids+1]=moraleId
    end
    if plan.opportunity.opportunity_reactions then
        local decided,why=reactionDecisions(panel,plan.opportunity,ids)
        if not decided then return fail(why) end
        local resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
            completed=decided.cancel==nil,allow_move=decided.cancel==nil,evidence=table.concat(ids,",")}
        if decided.cancel then
            resolution.cancelled=decided.cancel.decision
            resolution.reaction_rider=decided.cancel.rider
        end
        return {ok=true,ids=ids,resolution=resolution}
    end
    if plan.opportunity.opportunity_fire then
        if not sameRule(op,step,plan) then return fail("defending opportunity decision pending") end
        if op.kind=="opportunity_shot" then
            if op.result.remaining<=0 then return fail("opportunity target eliminated; no movement",true) end
            if op.result.morale_required then
                local casualtyId=id(step,"casualty-morale")
                local check=panel.ruleReceipts[casualtyId]
                if not sameRule(check,step,plan) or not equal(check.expected,op.postExpected) or not currentMatch(panel,check) then
                    return fail("opportunity casualty morale pending")
                end
                ids[#ids+1]=casualtyId
            elseif not currentMatch(panel,op) then return fail("opportunity snapshot changed") end
        elseif not currentMatch(panel,op) then return fail("opportunity snapshot changed") end
        ids[#ids+1]=opId
    end
    return {ok=true,ids=ids,resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
        completed=true,allow_move=true,evidence=table.concat(ids,",")}}
end
function M.consume(panel,ids)
    for _,key in ipairs(ids or {}) do if panel.ruleReceipts[key] then panel.ruleReceipts[key].used=true end end
end
-- 供上层（射程/射界筛选、盘面高亮点选）取当前待决机会射击窗口，不改动任何状态。
M.pendingWindow = pending

-- 从已落实凭证推导下一步。只保留玩家选择，不持久化按钮、射手快照或新骰点。
function M.movementPrompt(panel)
    local step,plan = pending(panel)
    if not step or plan.special then return end
    local decision = M.receipt(panel, step, plan)
    local prompt = {guid=step.guid, side=step.side, options={}, reason=decision.reason}
    local function option(cmd,label)
        prompt.options[#prompt.options+1]={id="reaction|"..cmd,label=label}
    end
    if decision.ok then
        prompt.ready=true
        prompt.text="反应已结算，请将原算子从 "..step.from.." 再拖至 "..step.to.."，落格后扣费。"
    elseif decision.blocked then
        prompt.blocked=true
        prompt.text="本步不能移动："..decision.reason
    elseif decision.reason=="leave-zone morale pending" and step.step==1 then
        if panel.ruleReceipts[id(step,"morale")] then return nil,"离区士气凭证与当前移动不符，禁止重掷" end
        prompt.text="10.2.2 离开影响区，移动方先检定。请核对情境修正，有额外修正时请勿掷骰。"
        option("morale","确认无额外修正，掷离区士气")
    elseif decision.reason=="opportunity casualty morale pending" then
        if panel.ruleReceipts[id(step,"casualty-morale")] then return nil,"伤亡士气凭证与当前移动不符，禁止重掷" end
        prompt.text="机会射击造成伤亡，移动方检定士气。请先核对情境修正。"
        option("casualty","确认无额外修正，掷伤亡士气")
    elseif decision.reason=="defending opportunity decision pending" and not plan.opportunity.opportunity_reactions then
        if panel.ruleReceipts[id(step,"opportunity")] then return nil,"机会射击凭证与当前移动不符，禁止重复射击" end
        local defender,shooters,count=nil,{},0
        for _,event in ipairs(plan.opportunity.events or {}) do
            for _,source in ipairs(event.fire_sources or {}) do
                local guid=sourceGuid(panel,source)
                local unit=guid and panel:unitState(guid)
                if not unit or unit.side~=source.side or unit.side==step.side or (defender and defender~=unit.side) then
                    return nil,"机会射击来源无法核实，请检查射手与阵营"
                end
                defender=unit.side
                if not shooters[guid] then count=count+1;shooters[guid]=unit end
            end
        end
        if not defender then return nil,"缺少机会射击来源" end
        prompt.side=defender
        prompt.text="15.6 防守方选择。开火前确认 LOS 与情境修正。"
        local guid,unit=next(shooters)
        if count==1 and (unit.arm or unit.kind)=="infantry" then
            prompt.shooter=guid
            option("fire",unit.hex.." 步兵开火（LOS 已确认，无额外修正）")
        else
            prompt.text="多源或炮兵射击需要另行核对射手、补给及目标顺序。此处只可明确放弃全部射击。"
        end
        option("decline","选择放弃本次机会射击")
    else
        return nil,"暂不能自动结算："..tostring(decision.reason)
    end
    return prompt
end

function M.movementChoice(api,panel,cmd,player)
    local prompt,why=M.movementPrompt(panel)
    if not prompt or panel.current or panel:resolvePlayerSide(player,{})~=prompt.side then
        return fail(why or "wrong side or inactive reaction")
    end
    local allowed=false
    for _,option in ipairs(prompt.options) do if option.id=="reaction|"..cmd then allowed=true end end
    if not allowed then return fail("stale reaction option") end
    if cmd=="decline" then return M.presentDecline(panel,player) end
    local spec={context_reviewed=true,evidence="panel-confirmed-no-extra-modifiers",modifiers={}}
    if cmd=="fire" then
        local mover=panel:unitState(prompt.guid)
        local target=panel.adapter.positions[prompt.shooter]
        local relation
        for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
            if mover.facing and panel.adapter.coords.neighbor(mover.hex,dir,panel.adapter.grid)==target then
                relation=api.move.edgeRelation(mover.facing,dir)
            end
        end
        if not relation then return fail("无法核实目标受击面") end
        spec.shooters={{guid=prompt.shooter,target_facing=relation}}
        spec.additional_dice_shift=0
        spec.decline_others=false
        spec.map=api.ensureTitleMap("raw")
    end
    local tens,ones=panel:_fireRollDice("reaction:"..cmd)
    if not tens or not ones then return fail("invalid dice") end
    spec.dice=tens*10+ones
    if cmd=="fire" then return M.presentFire(api,panel,player,spec) end
    if cmd=="casualty" then return M.presentCasualtyMorale(api.morale,panel,player,spec) end
    return M.presentMorale(api.morale,panel,player,spec)
end
return M
