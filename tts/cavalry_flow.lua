-- The cavalry core is composed, never reimplemented. Player-confirmed charge
-- facts are imported once per side/phase, then rule 19.13 calculates readiness.
-- This is a closeout of a completed charge, not a substitute for its six steps.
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
local function fail(reason,detail) return {ok=false,reason=reason,detail=detail} end
local function token(s) return type(s)=="string" and s~="" and not s:find("|",1,true) end
function M.presentComplete(cavalry,panel,player,spec)
    if not panel or not panel.sharedRuleUnits then return fail("shared_unit_state_required") end
    if type(spec)~="table" or not token(spec.phase_id) or not token(spec.side)
        or type(spec.units)~="table" or #spec.units==0 then return fail("cavalry_phase_data_required") end
    if panel:resolvePlayerSide(player,{})~=spec.side then return fail("wrong_or_unmapped_cavalry_player") end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    if panel.fireBatch and (panel.fireBatch.stage=="open" or panel.fireBatch.stage=="presented") then return fail("fire_phase_pending") end
    local id="cavalry-complete-"..#spec.phase_id..":"..spec.phase_id..":"..spec.side
    local request={phase_id=spec.phase_id,side=spec.side,units=copy(spec.units)}
    local receipt=panel.ruleReceipts[id]
    if receipt then
        if not equal(receipt.request,request) then return fail("cavalry_phase_conflicting_receipt") end
        return {ok=true,duplicate=true,result=copy(receipt.result)}
    end
    local current=panel.current and panel.current.action
    if current and current.id==id and current.rule_commit then
        if not equal(current.rule_commit.request,request) then return fail("cavalry_phase_conflicting_receipt") end
        return {ok=true,duplicate=true,result=copy(current.rule_commit.result)}
    end
    local expected,input,guids={},{},{}
    for index,entry in ipairs(spec.units) do
        if type(entry)~="table" or not token(entry.guid) or expected[entry.guid]
            or type(entry.melee)~="boolean" or type(entry.charge_kind)~="table"
            or entry.steps_completed~=true or entry.marker_flipped~=true or not token(entry.evidence) then
            return fail("cavalry_completion_evidence_missing_or_duplicate",index)
        end
        local count=0
        for k,v in pairs(entry.charge_kind) do
            if (k~="cavalry" and k~="grand" and k~="reaction" and k~="opportunity") or type(v)~="boolean" then
                return fail("cavalry_charge_kind_invalid",index)
            end
            if v then count=count+1 end
        end
        if count==0 then return fail("cavalry_charge_kind_missing",index) end
        local unit=panel:unitState(entry.guid)
        if not unit or (unit.arm or unit.kind)~="cavalry" or unit.side~=spec.side or not token(unit.hex)
            or type(unit.strength)~="number" or unit.strength<=0 or unit.points~=unit.strength
            or type(unit.charge_flipped)~="boolean" or unit.charge_flipped
            or not panel.adapter.positions or panel.adapter.positions[entry.guid]~=unit.hex then
            return fail("cavalry_counter_state_or_marker_missing",entry.guid)
        end
        expected[entry.guid]=copy(unit)
        local u=copy(unit);u.id=entry.guid;u.kind="cavalry"
        input[index]={unit=u,melee=entry.melee,charge_kind=copy(entry.charge_kind)}
        guids[entry.guid]=true
    end
    local result=cavalry.completeCharges({phase=spec.phase_id,units=input})
    if result.status~="ok" then return fail("cavalry_rule_unresolved",result) end
    local patches={}
    for _,update in ipairs(result.updates) do
        if not guids[update.unit] then return fail("cavalry_result_not_bound") end
        patches[#patches+1]={guid=update.unit,readiness=update.to,charge_flipped=true}
    end
    local action=panel.session.newAction({id=id,step="cavalry_complete",side=spec.side,
        options={{id="apply",label="落实骑兵备战度及冲锋标记记录"}},
        rule_commit={request=request,result=result,expected=expected},
        effects={units=patches,log="骑兵冲锋完成 "..spec.phase_id.." / "..spec.side}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,result=copy(result),panel=shown,action_id=id}
end
return M
