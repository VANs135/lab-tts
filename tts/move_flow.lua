-- A rule-backed single-unit move step. No host objects, dice, or title paths.
local M={}
local function copy(t)
    local r={}
    for k,v in pairs(t or {}) do r[k]=type(v)=="table" and copy(v) or v end
    return r
end
local function fail(kind,why,extra)
    local r=extra or {}; r.ok=false; r.kind=kind; r.reason=why; return r
end
local function matches(record,step)
    return type(record)=="table" and record.actionId==step.actionId and record.step==step.step
        and record.from==step.from and record.to==step.to
end
function M.prepare(move,step,unit,context)
    if type(unit)~="table" or unit.hex~=step.from then return fail("missing","unit_position_or_state_missing") end
    local arm=unit.arm or unit.kind
    if arm~="infantry" and arm~="cavalry" and arm~="artillery" and arm~="leader" and arm~="general" then
        return fail("missing","single_hex_move_unsupported_arm")
    end
    if (arm=="infantry" or arm=="cavalry" or arm=="artillery") and type(unit.points)=="number" and unit.points<=0 then
        return fail("invalid","destroyed_unit_cannot_move")
    end
    if type(context)=="table" and context.ok==false then return fail(context.kind or "missing",context.reason) end
    if type(context)~="table" or type(context.zones)~="table" or type(context.enemy_combat_hexes)~="table"
        or type(context.stacking)~="table" or type(context.stacking.existing_units)~="table"
        or type(context.stacking.chart)~="table" then
        return fail("missing","movement_context_missing")
    end
    if type(unit.id)~="string" or type(unit.points)~="number" then
        return fail("missing","single_hex_unit_data_required")
    end
    -- 12.6.7：多格横队在图包里就是"一个算子压格边"，落子后由盘面重新给出两格。
    -- 所以允许带着已有 cells 走一步；其它多格阵型仍按单格数据要求处理。
    local multi = unit.multi_hex == true or (type(unit.cells)=="table" and #unit.cells>1)
    if multi and unit.formation~="line" then
        return fail("missing","single_hex_unit_data_required")
    end
    local impetus=context.impetus
    -- 9.2.1 回旋时盘面把这一步拆成经过中间格的两段；其余情况就是一步到落点。
    local path = type(context.path)=="table" and context.path or {step.to}
    local spec={map=context.map,chart=context.chart,unit=copy(unit),from=step.from,to=step.to,
        path=path,voluntary=true,zones=copy(context.zones),enemy_combat_hexes=copy(context.enemy_combat_hexes),
        stacking={existing_units=copy(context.stacking.existing_units),chart=context.stacking.chart,
            scenario=context.stacking.scenario,date=context.stacking.date},
        cells=(type(unit.cells)=="table" and #unit.cells) or unit.cells or 1,
        momentum=type(impetus)=="table",
        impetus_engaged_cells=type(impetus)=="table" and impetus.engaged_cells or nil,
        impetus_engaged_after=type(impetus)=="table" and impetus.engaged_after or nil,
        use_road=context.use_road}

    local plan=move.planMove(spec)
    if plan.status=="missing" or plan.status=="invalid" then return fail(plan.status,plan.reason,{detail=plan}) end
    local decision={}
    if plan.status=="violation" then
        local canOverride=true
        for _,v in ipairs(plan.violations or {}) do if v.overridable==false then canOverride=false end end
        local approval=context.approval
        if not canOverride or not matches(approval,step) or approval.player~=step.player
            or type(approval.reason)~="string" or approval.reason=="" or approval.shortfall~=plan.shortfall then
            return fail("choice",plan.reason,{detail=plan, options=canOverride and {"revise","cancel","override"} or {"revise","cancel"}})
        end
        -- The step currently supports MP overrides only; stacking can affect other
        -- units and must use its own complete writeback path.
        for _,v in ipairs(plan.violations or {}) do
            if v.kind~="over_mp" then return fail("choice",v.kind,{detail=plan,options={"revise","cancel"}}) end
        end
        decision={decision="override",reason=approval.reason}
    end
    local opportunity=plan.opportunity or {}
    local needsReaction=opportunity.opportunity_fire or opportunity.opportunity_reactions or #(plan.morale_checks or {})>0
    if needsReaction then
        -- Reactions must be resolved by the real rule caller before spending MP;
        -- a missing resolver is not a free pass. The receipt is step-specific.
        local resolution=context.resolution
        if not matches(resolution,step) or resolution.completed~=true or resolution.allow_move~=true
            or type(resolution.evidence)~="string" or resolution.evidence=="" then
            return fail("choice","reaction_or_morale_pending",{detail=plan,options={"resolve_reaction","cancel"}})
        end
    end
    if plan.auto_disorder then
        return fail("missing","stack_state_writeback_required",{detail=plan})
    end
    local settled=move.commitMove(plan,decision)
    if settled.status~="ok" or not settled.applied then return fail("invalid",settled.reason,{detail=settled}) end
    local after=copy(unit)
    for k,v in pairs(settled.unit_after or {}) do after[k]=v end
    if after.hex~=step.to then return fail("invalid","move_result_destination_mismatch") end
    return {ok=true,kind="done",after=after,spent=plan.total_cost,stopped=plan.stopped,
        overrides=settled.overrides,override_reason=settled.override_reason,opportunity=opportunity,morale_checks=plan.morale_checks,
        reaction_resolved=needsReaction and true or false}
end
return M
