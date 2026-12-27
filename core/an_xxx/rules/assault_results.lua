-- 通规 16.7/16.9：近战结果、撤退/畏缩、突击后推进、冲力与机会反应。
-- 路径规划和棋盘写入由地图适配器负责；规则结算与机会反应判定在此编排。
local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if type(trace) == "table" then
        out.pending_choice = trace.pending_choice
            or (type(trace.detail) == "table" and trace.detail.pending_choice)
    end
    if fields then
        local pendingSource = fields.detail
            or (type(trace) == "table" and trace.detail)
        if fields.pending_choice == nil and type(pendingSource) == "table" then
            fields.pending_choice = pendingSource.pending_choice
        end
        for key, value in pairs(fields) do out[key] = value end
    end
    return out
end

local function anyDisordered(stack)
    for _, unit in ipairs(stack or {}) do
        if unit.state == "disorder" or unit.state == "pgd" then return true end
    end
    return false
end

local function setDisorder(stack)
    for _, unit in ipairs(stack or {}) do
        if unit.state ~= "pgd" then unit.state = "disorder" end
    end
end

local function findUnit(stack, id)
    for _, unit in ipairs(stack or {}) do if unit.id == id then return unit end end
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = copy(item) end
    return out
end

local function applyLosses(stack, losses, casualty, event)
    if losses <= 0 then return result("ok", nil, { losses = 0 }, { applied = 0 }) end
    local activeStack = {}
    for _, unit in ipairs(stack or {}) do
        if unit.destroyed ~= true and (unit.strength == nil or unit.strength > 0) then
            activeStack[#activeStack + 1] = unit
        end
    end
    local allocated = casualty.allocate({
        event = event, cause = "involuntary_move", losses = losses, stack = activeStack
    })
    if allocated.status ~= "ok" then
        return result(allocated.status, allocated.reason, allocated.trace, { detail = allocated })
    end
    for _, loss in ipairs(allocated.losses or {}) do
        local unit = findUnit(activeStack, loss.id)
        if not unit then return result("missing", "retreat_loss_unit_missing", { unit = loss.id }) end
        unit.strength = loss.strength_after
        local derived = casualty.derive(unit)
        if derived.status ~= "ok" then return result(derived.status, derived.reason, { unit = loss.id }) end
        for _, key in ipairs({ "fire", "melee", "skirmish", "lance" }) do
            if derived[key] ~= nil then unit[key] = derived[key] end
        end
    end
    return result("ok", nil, { rule = allocated.rule, distribution = allocated.distribution },
        { applied = allocated.applied, losses = allocated.losses })
end

function M.make(deps)
    assert(type(deps) == "table" and type(deps.casualty) == "table"
        and type(deps.casualty.allocate) == "function", "rules/casualty.lua required")
    assert(type(deps.opportunity) == "table"
        and type(deps.opportunity.check) == "function", "rules/opportunity.lua required")
    assert(type(deps.plan_retreat) == "function" and type(deps.apply_retreat) == "function",
        "retreat path planner and executor required")
    assert(type(deps.remove_stack) == "function" and type(deps.destroy_artillery) == "function",
        "surrender/artillery removal callbacks required")
    assert(type(deps.plan_advance) == "function" and type(deps.apply_move) == "function",
        "advance planner and movement executor required")
    assert(type(deps.resolve_opportunity) == "function", "opportunity reaction resolver required")
    local casualty, opportunity = deps.casualty, deps.opportunity
    local api = {}

    local function retreat(ctx, stack, group, mode, spaces, side)
        local plan = deps.plan_retreat(ctx, stack, {
            mode = mode, spaces = spaces, side = side, rule = "13.2.4"
        })
        if type(plan) ~= "table" or plan.status ~= "ok" then
            return result(type(plan) == "table" and plan.status or "missing",
                type(plan) == "table" and plan.reason or "retreat_plan_invalid",
                { mode = mode, side = side, detail = plan, pending_choice = plan.pending_choice })
        end
        local artilleryDestroyed = {}
        for _, unit in ipairs(stack) do
            if unit.kind == "artillery" and unit.artillery_state == "deployed" then
                local removed = deps.destroy_artillery(ctx, unit, "16.7.5")
                if type(removed) ~= "table" or removed.status ~= "ok" then
                    return result(type(removed) == "table" and removed.status or "invalid",
                        type(removed) == "table" and removed.reason or "artillery_destroy_callback_invalid",
                        { unit = unit.id, detail = removed })
                end
                artilleryDestroyed[#artilleryDestroyed + 1] = unit.id
            end
        end
        local mover = plan.mover or {
            id = stack[1] and stack[1].id, side = side,
            kind = stack[1] and stack[1].kind, state = stack[1] and stack[1].state,
            formation = stack[1] and stack[1].formation
        }
        local check = opportunity.check({
            mover = mover, action = "retreat_leave",
            left = plan.left, through_friendly = plan.through_friendly or {},
            zones = plan.zones or {}
        })
        if check.status ~= "ok" then return check end
        -- 10.5：每离开一个影响区格损失 1 点，但损失不可能超过堆叠现存兵力；
        -- 超过时按整堆打空结算，不能让损失分配器因 unallocated 报 incomplete。
        local available
        do
            local total = 0
            local numeric = true
            for _, unit in ipairs(stack or {}) do
                if unit.destroyed ~= true and (unit.strength == nil or unit.strength > 0) then
                    if type(unit.strength) ~= "number" then numeric = false; break end
                    total = total + unit.strength
                end
            end
            if numeric then available = total end
        end
        local requestedLoss = check.retreat_loss or 0
        local appliedLoss = requestedLoss
        if available and requestedLoss > available then appliedLoss = available end
        local loss = applyLosses(stack, appliedLoss, casualty,
            ctx.id .. "-retreat-" .. tostring(stack[1] and stack[1].id))
        if loss.status ~= "ok" then return loss end
        local moved = deps.apply_retreat(ctx, stack, plan)
        if type(moved) ~= "table" or moved.status ~= "ok" then
            return result(type(moved) == "table" and moved.status or "invalid",
                type(moved) == "table" and moved.reason or "retreat_executor_invalid",
                { side = side, detail = moved }, { loss = loss })
        end
        return result("ok", nil, { mode = mode, side = side, rule = "16.7",
            retreat_loss = appliedLoss, artillery_destroyed = artilleryDestroyed },
            { movement = moved, loss = loss, plan = plan })
    end

    -- 所有近战结果由进攻堆叠先于防御堆叠执行（16.1.1）。
    function api.applyMeleeResults(ctx, outcomes)
        if type(ctx) ~= "table" or type(outcomes) ~= "table" then
            return result("invalid", "assault_outcomes_required")
        end
        local applied, ordered = {}, {}
        ctx.state = ctx.state or {}
        local progress = ctx.state._assault_result_progress or {}
        ctx.state._assault_result_progress = progress
        -- 16.1.1：所有进攻堆叠的畏缩/溃退先于所有防御堆叠执行。
        for _, outcome in ipairs(outcomes) do
            local code = outcome.code
            if code == "AS" or code == "AR" or (type(code) == "string" and code:match("^AD%d*$")) then
                ordered[#ordered + 1] = outcome
            end
        end
        for _, outcome in ipairs(outcomes) do
            local code = outcome.code
            if code == "DS" or code == "DR" or (type(code) == "string" and code:match("^DD%d*$")) then
                ordered[#ordered + 1] = outcome
            end
        end
        for _, outcome in ipairs(outcomes) do
            if outcome.code == "blank" then ordered[#ordered + 1] = outcome end
        end
        for outcomeIndex, outcome in ipairs(ordered) do
            local code, group = outcome.code, outcome.group
            local progressKey = tostring(group and group.id or outcomeIndex) .. ":" .. tostring(code)
            if progress[progressKey] then
                applied[#applied + 1] = copy(progress[progressKey])
            else
            local appliedBefore = #applied
            local commanderInjury
            local injurySide = outcome.detail and outcome.detail.commander_injury_side
            if injurySide ~= nil then
                if type(deps.commander_injury) ~= "function" then
                    return result("missing", "commander_injury_table_adapter_missing",
                        { side = injurySide, raw_dice = outcome.detail.trace and outcome.detail.trace.raw_dice,
                            rule = "8.2" })
                end
                commanderInjury = deps.commander_injury(ctx, injurySide,
                    outcome.detail.trace and outcome.detail.trace.raw_dice, "8.2")
                if type(commanderInjury) ~= "table" or commanderInjury.status ~= "ok" then
                    return result(type(commanderInjury) == "table" and commanderInjury.status or "invalid",
                        type(commanderInjury) == "table" and commanderInjury.reason or "commander_injury_callback_invalid",
                        { side = injurySide, detail = commanderInjury })
                end
            end
            if type(group) ~= "table" then return result("invalid", "melee_group_missing") end
            local side, stack, mode, spaces
            if code == "blank" then
                applied[#applied + 1] = { code = code, effect = "none", commander_injury = commanderInjury }
            elseif code == "AS" then
                side, stack = "attacker", group.attacker
                local removed = deps.remove_stack(ctx, stack, "surrender", "16.6")
                if type(removed) ~= "table" or removed.status ~= "ok" then
                    return result(type(removed) == "table" and removed.status or "invalid",
                        type(removed) == "table" and removed.reason or "remove_stack_invalid")
                end
                applied[#applied + 1] = { code = code, side = side, effect = "surrender", detail = removed,
                    commander_injury = commanderInjury }
            elseif code == "DS" then
                side, stack = "defender", group.defender
                local removed = deps.remove_stack(ctx, stack, "surrender", "16.6")
                if type(removed) ~= "table" or removed.status ~= "ok" then
                    return result(type(removed) == "table" and removed.status or "invalid",
                        type(removed) == "table" and removed.reason or "remove_stack_invalid")
                end
                applied[#applied + 1] = { code = code, side = side, effect = "surrender", detail = removed }
            elseif code == "AR" or code:match("^AD%d*$") then
                side, stack = "attacker", group.attacker
                if code == "AR" then
                    mode = "rout"
                elseif anyDisordered(stack) then
                    mode = "rout"
                else
                    spaces = tonumber(code:match("^AD(%d*)$")) or 0
                    if group.special_building or ctx.special_building then
                        mode = "no_retreat"
                    else
                        mode = "flinch"
                    end
                end
                if mode == "no_retreat" then
                    setDisorder(stack)
                    applied[#applied + 1] = { code = code, side = side, effect = "disorder_in_place",
                        commander_injury = commanderInjury }
                else
                    local moved = retreat(ctx, stack, group, mode, spaces, side)
                    if moved.status ~= "ok" then return moved end
                    if mode == "flinch" then setDisorder(stack) end
                    applied[#applied + 1] = { code = code, side = side, effect = mode, detail = moved,
                        commander_injury = commanderInjury }
                end
            elseif code == "DR" or code:match("^DD%d*$") then
                side, stack = "defender", group.defender
                if code == "DR" then
                    mode = "rout"
                elseif anyDisordered(stack) then
                    mode = "rout"
                else
                    spaces = tonumber(code:match("^DD(%d*)$")) or 0
                    if group.special_building or ctx.special_building then
                        mode = "no_retreat"
                    else
                        mode = "flinch"
                    end
                end
                if mode == "no_retreat" then
                    setDisorder(stack)
                    applied[#applied + 1] = { code = code, side = side, effect = "disorder_in_place" }
                else
                    local moved = retreat(ctx, stack, group, mode, spaces, side)
                    if moved.status ~= "ok" then return moved end
                    if mode == "flinch" then setDisorder(stack) end
                    applied[#applied + 1] = { code = code, side = side, effect = mode, detail = moved }
                end
            else
                return result("invalid", "unknown_melee_result_code", { code = code })
            end
            if #applied > appliedBefore then
                progress[progressKey] = copy(applied[#applied])
            end
            end
        end
        return result("ok", nil, { applied = #applied }, { applied = applied })
    end

    local function reactAndMove(ctx, segment, kind)
        local checked = opportunity.check({
            mover = segment.mover, action = "leave",
            from = segment.from, to = segment.to,
            formation = segment.formation, zones = segment.zones or {}
        })
        if checked.status ~= "ok" then return checked end
        if checked.opportunity_fire or checked.opportunity_reactions then
            local reaction = deps.resolve_opportunity(ctx, checked, segment, kind)
            if type(reaction) ~= "table" or reaction.status ~= "ok" then
                return result(type(reaction) == "table" and reaction.status or "invalid",
                    type(reaction) == "table" and reaction.reason or "opportunity_resolver_invalid",
                    { segment = segment, detail = reaction, pending_choice = reaction.pending_choice })
            end
            if reaction.interrupted == true then
                return result("interrupted", "movement_interrupted_by_opportunity_reaction",
                    { segment = segment, reaction = reaction })
            end
        end
        local moved = deps.apply_move(ctx, segment, kind)
        if type(moved) ~= "table" or moved.status ~= "ok" then
            return result(type(moved) == "table" and moved.status or "invalid",
                type(moved) == "table" and moved.reason or "move_executor_invalid",
                { segment = segment, detail = moved, pending_choice = moved.pending_choice })
        end
        return result("ok", nil, { kind = kind, from = segment.from, to = segment.to },
            { movement = moved })
    end

    function api.postAdvance(ctx, outcomes)
        local plan = deps.plan_advance(ctx, outcomes)
        if type(plan) ~= "table" or plan.status ~= "ok" then
            return result(type(plan) == "table" and plan.status or "missing",
                type(plan) == "table" and plan.reason or "advance_plan_invalid",
                { detail = plan }, { detail = plan, pending_choice = plan and plan.pending_choice })
        end
        ctx.state = ctx.state or {}
        local progress = ctx.state._assault_post_advance_progress or {
            advances = {}, momentum_events = {}, momentum_segments = {}
        }
        ctx.state._assault_post_advance_progress = progress
        local advances = {}
        for segmentIndex, segment in ipairs(plan.segments or {}) do
            local key = tostring(segment.id or segmentIndex)
            local cached = progress.advances[key]
            if cached then
                advances[#advances + 1] = copy(cached)
            else
                local moved = reactAndMove(ctx, segment, "post_assault_advance")
                if moved.status ~= "ok" then return moved end
                progress.advances[key] = copy(moved)
                advances[#advances + 1] = moved
            end
        end

        local momentum = {}
        for index, event in ipairs(plan.momentum_events or {}) do
            if progress.momentum_events[index] then
                momentum[#momentum + 1] = copy(progress.momentum_events[index])
            else
            if type(deps.momentum_table) ~= "table" then
                return result("missing", "assault_momentum_table_missing", { event = index },
                    { advances = advances })
            end
            local die = event.die
            if type(die) ~= "number" or die ~= math.floor(die) or die < 1 or die > 6 then
                return result("missing", "assault_momentum_die_missing_or_invalid", { event = index })
            end
            local spaces = deps.momentum_table[die]
            if type(spaces) ~= "number" or spaces ~= math.floor(spaces) or spaces < 0 then
                return result("missing", "assault_momentum_table_cell_missing", { die = die })
            end
            if type(deps.plan_momentum) ~= "function" then
                return result("missing", "momentum_path_planner_missing", { die = die })
            end
            local follow = deps.plan_momentum(ctx, event, spaces)
            if type(follow) ~= "table" or follow.status ~= "ok" then
                return result(type(follow) == "table" and follow.status or "missing",
                    type(follow) == "table" and follow.reason or "momentum_plan_invalid",
                    { die = die }, { detail = follow, pending_choice = follow and follow.pending_choice })
            end
            local followed = {}
            local segmentProgress = progress.momentum_segments[index] or {}
            progress.momentum_segments[index] = segmentProgress
            for segmentIndex, segment in ipairs(follow.segments or {}) do
                local key = tostring(segment.id or segmentIndex)
                if segmentProgress[key] then
                    followed[#followed + 1] = copy(segmentProgress[key])
                else
                    local moved = reactAndMove(ctx, segment, "assault_momentum")
                    if moved.status ~= "ok" then return moved end
                    if type(segment.retreat_stack) ~= "table" or #segment.retreat_stack == 0 then
                        return result("missing", "momentum_retreat_stack_missing", { segment = segment })
                    end
                    local loss = applyLosses(segment.retreat_stack, 1, casualty,
                        ctx.id .. "-momentum-" .. tostring(index) .. "-" .. key)
                    if loss.status ~= "ok" then return loss end
                    local entry = { movement = moved, retreat_loss = loss }
                    segmentProgress[key] = copy(entry)
                    followed[#followed + 1] = entry
                end
            end
            local momentumEvent = { die = die, spaces = spaces, followed = followed }
            progress.momentum_events[index] = copy(momentumEvent)
            momentum[#momentum + 1] = momentumEvent
            end
        end
        return result("ok", nil, { advances = #advances, momentum_events = #momentum },
            { advances = advances, momentum = momentum, plan = plan })
    end

    return api
end

return M
