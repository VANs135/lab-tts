-- Moscowa casualty allocation and post-loss effects (General Rules 17.1-17.4).
local M = {}

local function copy(t)
    local out = {}
    for k,v in pairs(t or {}) do out[k]=v end
    return out
end

local function capacity(unit)
    local initial = unit.initial_strength or unit.initialStrength or 0
    local current = unit.strength or 0
    if unit.elite_guard then
        local markers = unit.loss_markers or 0
        return math.max(0, initial * 2 - markers)
    end
    return math.max(0, current)
end

local function assignRoundRobin(units, count, predicate)
    local allocated, remaining = {}, count
    for i,u in ipairs(units) do allocated[i]=0 end
    while remaining > 0 do
        local progressed = false
        for i,u in ipairs(units) do
            if remaining == 0 then break end
            if (not predicate or predicate(u)) and capacity(u) > allocated[i] then
                allocated[i] = allocated[i] + 1
                remaining = remaining - 1
                progressed = true
            end
        end
        if not progressed then break end
    end
    return allocated, remaining
end

local function allocate(units, losses, attack)
    local allocated, overflow = {}, losses
    for i=1,#units do allocated[i]=0 end
    if attack == "melee" or attack == "passive_zoi" or attack == "ordinary_fire"
        or attack == "harassment" or attack == "offensive_fire" or attack == "defensive_fire" then
        if units[1] then
            allocated[1] = math.min(losses, capacity(units[1]))
            overflow = losses - allocated[1]
        end
        return allocated, overflow, "top_unit"
    end

    local artilleryLong = attack == "artillery_medium" or attack == "artillery_long"
    if not artilleryLong or losses <= 1 then
        if units[1] then
            allocated[1] = math.min(losses, capacity(units[1]))
            overflow = losses - allocated[1]
        end
        return allocated, overflow, "top_unit"
    end

    local hasArtillery, hasInfantry, other = false, false, false
    for _,u in ipairs(units) do
        if u.kind == "炮兵" then hasArtillery=true
        elseif u.kind == "步兵" then hasInfantry=true
        else other=true end
    end
    if hasArtillery and hasInfantry and not other then
        -- 17.1.1.1: odd numbered loss points to infantry; even to emplaced artillery.
        for n=1,losses do
            local wanted = n % 2 == 1 and "步兵" or "炮兵"
            local chosen
            for i,u in ipairs(units) do
                if u.kind == wanted and capacity(u) > allocated[i] then chosen=i; break end
            end
            if not chosen then
                for i,u in ipairs(units) do
                    if u.kind == wanted and capacity(u) > allocated[i] then chosen=i; break end
                end
            end
            if chosen then allocated[chosen]=allocated[chosen]+1; overflow=overflow-1 end
        end
        return allocated, overflow, "emplaced_artillery_infantry_alternating"
    end
    allocated, overflow = assignRoundRobin(units, losses)
    return allocated, overflow, "top_to_bottom_even_distribution"
end

local function effects(unit, allocated)
    local initial = unit.initial_strength or unit.initialStrength or 0
    local priorMarkers = unit.loss_markers or unit.losses or 0
    local markerTotal = priorMarkers + allocated
    local actualLoss
    if unit.elite_guard then
        actualLoss = math.floor(markerTotal / 2) - math.floor(priorMarkers / 2)
    else
        actualLoss = allocated
    end
    local strength = math.max(0, (unit.strength or initial) - actualLoss)
    local out = {loss_markers=markerTotal, actual_strength_loss=actualLoss, strength=strength}
    if unit.kind == "步兵" then
        out.fire = strength <= 1 and (unit.fire or 0) / 2 or unit.fire
    elseif unit.kind == "骑兵" then
        local steps = math.floor((initial - strength) / 3)
        if unit.skirmish ~= nil then out.skirmish = math.max(1, unit.skirmish - steps) end
        if unit.lance ~= nil then out.lance = math.max(1, unit.lance - steps) end
    elseif unit.kind == "炮兵" then
        local ratio = initial > 0 and strength / initial or 0
        for _,key in ipairs({"fireClose","fireMedium","fireLong","fire"}) do
            if unit[key] ~= nil then out[key] = unit[key] * ratio end
        end
    end
    if unit.melee ~= nil then
        out.melee = initial > 0 and unit.melee * strength / initial or 0
    end
    return out
end

function M.resolve(input)
    if type(input) ~= "table" or type(input.units) ~= "table" or #input.units == 0 then
        return {status="invalid", reason="stack_units_required"}
    end
    local losses = input.losses
    if type(losses) ~= "number" or losses < 0 or losses % 1 ~= 0 then
        return {status="invalid", reason="nonnegative_integer_losses_required"}
    end
    local allocated, overflow, method = allocate(input.units, losses, input.attack_type or "ordinary_fire")
    local changes, morale, topEliminated = {}, {}, false
    for i,u in ipairs(input.units) do
        local amount = allocated[i]
        if amount > 0 then
            local change = effects(u, amount)
            change.id = u.id
            change.guid = u.guid
            change.allocated_markers = amount
            changes[#changes+1] = change
            if u.elite_guard then
                if amount % 2 == 0 and amount > 0 then
                    morale[#morale+1] = {unit_id=u.id, guid=u.guid, reason="elite_guard_even_loss"}
                end
            elseif input.attack_type ~= "offensive_fire" and input.attack_type ~= "defensive_fire"
                and (input.attack_type == "ordinary_fire" or input.attack_type == "artillery_close"
                    or input.attack_type == "artillery_medium" or input.attack_type == "artillery_long") then
                morale[#morale+1] = {unit_id=u.id, guid=u.guid, reason="combat_loss"}
            end
            if i == 1 and change.strength == 0 then topEliminated=true end
        end
    end
    local stackMorale = (losses > 0 and (input.attack_type == "ordinary_fire"
        or input.attack_type == "artillery_close" or input.attack_type == "artillery_medium"
        or input.attack_type == "artillery_long" or input.attack_type == "harassment"))
    if topEliminated then
        for i=2,#input.units do
            if capacity(input.units[i]) > 0 then
                morale[#morale+1] = {unit_id=input.units[i].id,guid=input.units[i].guid,
                    reason="top_unit_eliminated"}
            end
        end
        stackMorale = true
    end

    local decisions = {}
    local closing = input.closing_ranks
    if closing and closing.required_hexes and closing.available_strength
        and closing.strength_per_hex and closing.required_hexes > math.floor(closing.available_strength / closing.strength_per_hex) then
        local candidates = copy(closing.occupied_hexes)
        if closing.loss_hex then
            local preferred = {}
            for _,hex in ipairs(candidates) do if hex == closing.loss_hex then preferred[#preferred+1]=hex end end
            if #preferred == 1 then candidates=preferred end
        end
        if #candidates > 1 and not closing.selected_hex then
            decisions[#decisions+1] = {type="closing_hex", guid=closing.guid, reason="17.1.6",
                prompt="选择从哪个格收缩离开；规则优先考虑受到损失的格。", options=candidates}
        elseif closing.selected_hex then
            decisions[#decisions+1] = {type="close_hex", guid=closing.guid, hex=closing.selected_hex,
                reason="17.1.6", passive=true, keep_formation=true}
        elseif #candidates == 1 then
            decisions[#decisions+1] = {type="close_hex", guid=closing.guid, hex=candidates[1],
                reason="17.1.6", passive=true, keep_formation=true, automatic=true}
        end
    end
    if input.presentation_required and not input.presentation then
        decisions[#decisions+1] = {type="presentation", reason="17.1.3",
            prompt="该单位因损失需要改变登场形式，请选择替代表示。",
            options=copy(input.presentation_options)}
    end
    local pendingDecision = false
    for _,decision in ipairs(decisions) do
        if decision.type == "closing_hex" or decision.type == "presentation" then pendingDecision=true end
    end
    return {
        status=pendingDecision and "decision_required" or "resolved",
        allocation_method=method, allocations=changes, overflow=overflow,
        morale_checks=morale, stack_morale_check=stackMorale,
        decisions=decisions
    }
end

function M.choose(plan, index, value)
    if type(plan) ~= "table" or type(plan.decisions) ~= "table" then
        return {status="invalid", reason="casualty_plan_required"}
    end
    local decision = plan.decisions[index]
    if not decision or decision.type ~= "closing_hex" and decision.type ~= "presentation" then
        return {status="invalid", reason="decision_not_available"}
    end
    local allowed = false
    for _,option in ipairs(decision.options or {}) do if option == value then allowed=true end end
    if not allowed then return {status="invalid", reason="choice_not_in_options"} end
    if decision.type == "closing_hex" then
        decision.type, decision.hex = "close_hex", value
        decision.passive, decision.keep_formation = true, true
    else
        decision.type, decision.presentation = "presentation_selected", value
    end
    local pending = false
    for _,item in ipairs(plan.decisions) do
        if item.type == "closing_hex" or item.type == "presentation" then pending=true end
    end
    plan.status = pending and "decision_required" or "resolved"
    return plan
end

return M
