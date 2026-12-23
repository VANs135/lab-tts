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
local function pending(panel)
    if not panel or not panel.sharedRuleUnits or panel.pendingWriteback then return nil,nil,fail("panel or writeback pending") end
    local a=panel.adapter and panel.adapter.action
    local plan=a and a.rulePending and a.rulePending.detail
    if not a or (a.status~="declared" and a.status~="moving") or not token(a.id)
        or not plan or type(plan.path)~="table" or #plan.path~=1 or type(a.guids)~="table" or #a.guids~=1
        or type(plan.opportunity)~="table" or type(plan.morale_checks)~="table" then
        return nil,nil,fail("actual pending movement reaction required")
    end
    return {actionId=a.id,step=(a.step or 0)+1,guid=a.guids[1],from=a.current,to=plan.path[1],player=a.player,side=a.side},plan
end
local function record(step,plan,kind,expected,request,result)
    return {kind=kind,move_step=copy(step),opportunity=copy(plan.opportunity),morale_checks=copy(plan.morale_checks),
        expected=copy(expected),request=copy(request),result=copy(result)}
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
    for guid,st in pairs(receipt.expected) do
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
    local result=morale.resolve(event,{dice=spec.dice,stack={{id=step.guid,morale=st.morale,state=st.state}}})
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
function M.presentDecline(panel,player)
    local step,plan,err=pending(panel)
    if not step then return err end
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
    local request={decision="decline",side=defender}
    local duplicate=existing(panel,step,"opportunity",request)
    if duplicate then return duplicate end
    local receipt=record(step,plan,"opportunity_decline",expected,request,{status="declined"})
    local action=panel.session.newAction({id=id(step,"opportunity"),step="opportunity_decline",side=defender,
        options={{id="apply",label="放弃本次机会射击"}},
        rule_commit=receipt,effects={log="防御方放弃本次机会射击 "..step.actionId}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=action.id,panel=shown}
end
function M.receipt(panel,step,plan)
    if not token(step.actionId) then return fail("invalid movement ID") end
    local ids={}
    local moraleId=id(step,"morale")
    local morale=panel.ruleReceipts[moraleId]
    if morale and not morale.passed then return fail(morale.retreat_pending and "leave-zone morale failed; retreat pending" or "leave-zone morale failed; no movement",true) end
    if #plan.morale_checks>0 then
        if not sameRule(morale,step,plan) or not currentMatch(panel,morale) then return fail("leave-zone morale pending") end
        ids[#ids+1]=moraleId
    end
    if plan.opportunity.opportunity_reactions then return fail("cavalry reaction pending") end
    if plan.opportunity.opportunity_fire then
        local opId=id(step,"opportunity")
        local op=panel.ruleReceipts[opId]
        if not sameRule(op,step,plan) or not currentMatch(panel,op) then return fail("defending opportunity decision pending") end
        ids[#ids+1]=opId
    end
    return {ok=true,ids=ids,resolution={actionId=step.actionId,step=step.step,from=step.from,to=step.to,
        completed=true,allow_move=true,evidence=table.concat(ids,",")}}
end
function M.consume(panel,ids)
    for _,key in ipairs(ids or {}) do if panel.ruleReceipts[key] then panel.ruleReceipts[key].used=true end end
end
return M
