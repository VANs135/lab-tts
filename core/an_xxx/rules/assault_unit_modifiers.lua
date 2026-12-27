-- 通规 16.6、12.7、12.8、12.9、12.10、12.11、17.2.2、19.14、19.15
-- 按单位逐个计算近战值；不把阵型/骑兵状态修正错误地施加到整个堆叠。
local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then for k, v in pairs(fields) do out[k] = v end end
    return out
end

local function integer(v)
    return type(v) == "number" and v == math.floor(v)
end

local function multiply(entries, id, factor, rule)
    if factor ~= 1 then entries[#entries + 1] = { id = id, factor = factor, rule = rule } end
end

local function contactFactor(unit, context, factor)
    local fraction = context.contacting_fraction
    if fraction == nil then fraction = unit.contacting_fraction end
    if fraction == nil then fraction = 1 end
    if type(fraction) ~= "number" or fraction < 0 or fraction > 1 then return nil end
    return 1 + fraction * (factor - 1)
end

local function validCount(v, name)
    if v == nil then return nil end
    if not integer(v) or v < 1 then return false end
    return v
end

local function cavalryOpposition(unit, context)
    local opposing = context.opposing_stack
    if type(opposing) ~= "table" or #opposing == 0 then return nil, nil end
    local allCavalry, allLight, hasLight, allInfantryArtillery = true, true, false, true
    local movementMissing = false
    local targetHexes = 0
    for _, target in ipairs(opposing) do
        if target.kind ~= "cavalry" then allCavalry = false end
        if target.kind == "cavalry" then
            local movement = target.printed_movement or target.movement
            if type(movement) ~= "number" then movementMissing = true
            elseif movement >= 13 then hasLight = true
            else allLight = false end
        end
        if target.kind ~= "infantry" and target.kind ~= "artillery" then allInfantryArtillery = false end
        targetHexes = targetHexes + (target.deployed_hexes or 1)
    end
    local movement = unit.printed_movement or unit.movement
    local heavy = type(movement) == "number" and movement <= 12
    return {
        heavy_vs_light = heavy and allCavalry and allLight and hasLight,
        movement_missing = movementMissing,
        heavy_vs_infantry_artillery = heavy and allInfantryArtillery,
        target_hexes = targetHexes,
        all_cavalry = allCavalry
    }
end

function M.derive(unit, context)
    if type(unit) ~= "table" or type(context) ~= "table" then
        return result("invalid", "unit_and_context_required")
    end
    if type(unit.kind) ~= "string" then return result("missing", "unit_kind_missing") end
    if type(unit.melee) ~= "number" then return result("missing", "printed_melee_missing") end
    local state = unit.state
    if context.require_complete == true then
        if state == nil then return result("missing", "unit_morale_state_missing", { unit = unit.id }) end
        if unit.formation == nil then return result("missing", "unit_formation_missing", { unit = unit.id }) end
        if context.role == "attacker" and context.target_direction == nil then
            return result("missing", "assault_target_direction_missing", { unit = unit.id })
        end
        if context.role == "attacker" and context.target_formation == nil then
            return result("missing", "assault_target_formation_missing", { unit = unit.id })
        end
        if unit.kind == "cavalry" then
            if unit.readiness == nil then
                return result("missing", "cavalry_readiness_missing", { unit = unit.id })
            end
            local printedMovement = unit.printed_movement or unit.movement
            if printedMovement == nil then
                return result("missing", "cavalry_printed_movement_missing", { unit = unit.id })
            end
            if type(printedMovement) ~= "number" or printedMovement <= 0 then
                return result("invalid", "cavalry_printed_movement_invalid", { unit = unit.id })
            end
            if unit.lance == nil then
                return result("missing", "cavalry_lance_value_or_dash_missing", { unit = unit.id })
            end
            if unit.lance ~= "-" and (type(unit.lance) ~= "number" or unit.lance < 0) then
                return result("invalid", "cavalry_lance_value_invalid", { unit = unit.id })
            end
        end
        if unit.deployed_hexes == nil or unit.participating_hexes == nil then
            return result("missing", "multihex_participation_data_missing", { unit = unit.id })
        end
    end
    if state ~= nil and state ~= "good" and state ~= "disorder" and state ~= "pgd" then
        return result("invalid", "unknown_unit_morale_state", { unit = unit.id, state = state })
    end
    if state == "pgd" then return result("invalid", "pgd_unit_cannot_enter_assault_melee", { unit = unit.id }) end
    local validFormations = { line = true, column = true, square = true,
        skirmish = true, general = true, march_column = true }
    if unit.formation ~= nil and not validFormations[unit.formation] then
        return result("invalid", "unknown_unit_formation", { unit = unit.id, formation = unit.formation })
    end
    if context.role == "attacker" and context.target_direction ~= nil
        and context.target_direction ~= "front" and context.target_direction ~= "flank"
        and context.target_direction ~= "rear" then
        return result("invalid", "unknown_assault_target_direction", { direction = context.target_direction })
    end
    local factors, notes, additive = {}, {}, 0
    local attacker = context.role == "attacker"
    local targetFormation = context.target_formation
    local formation = unit.formation
    local deployed = validCount(unit.deployed_hexes or 1, "deployed_hexes")
    local participating = validCount(unit.participating_hexes or deployed, "participating_hexes")
    if deployed == false or participating == false or participating > deployed then
        return result("invalid", "invalid_multihex_participation", { unit = unit.id })
    end

    if state == "disorder" then multiply(factors, "disorder", 0.5, "12.11.3") end

    if unit.kind == "infantry" or unit.kind == "artillery" then
        if formation == "skirmish" then multiply(factors, "skirmish_formation", 0.5, "12.10/12.8.4.1") end
        if unit.kind == "infantry" and attacker and context.target_direction == "flank" then
            local factor = contactFactor(unit, context, 2)
            if not factor then return result("invalid", "invalid_flank_contact_fraction", { unit = unit.id }) end
            multiply(factors, "assault_flank", factor, "16.6.3")
        elseif unit.kind == "infantry" and attacker and context.target_direction == "rear" then
            local factor = contactFactor(unit, context, 1.5)
            if not factor then return result("invalid", "invalid_rear_contact_fraction", { unit = unit.id }) end
            multiply(factors, "assault_rear", factor, "16.6.4")
        end
        if attacker and targetFormation == "square" then
            multiply(factors, "target_square", 1.5, "12.9.7.2")
        end
    elseif unit.kind == "cavalry" then
        if attacker and context.target_direction == "flank" then
            local factor = contactFactor(unit, context, 2)
            if not factor then return result("invalid", "invalid_flank_contact_fraction", { unit = unit.id }) end
            multiply(factors, "cavalry_charge_flank", factor, "19.14.5")
        elseif attacker and context.target_direction == "rear" then
            local factor = contactFactor(unit, context, 1.5)
            if not factor then return result("invalid", "invalid_rear_contact_fraction", { unit = unit.id }) end
            multiply(factors, "cavalry_charge_rear", factor, "19.14.6")
        end
        if formation == "skirmish" then multiply(factors, "cavalry_skirmish", 0.5, "12.10.9") end
        if formation == "general" then multiply(factors, "cavalry_general", 1 / 3, "12.7.4") end
        if context.target_formation == "general" then
            multiply(factors, "target_general", 1 / 3, "12.7.4")
        end
        if attacker and targetFormation == "square" then
            multiply(factors, "target_square", 1 / 3, "12.9.7")
        end
        if unit.readiness == "fatigued" then multiply(factors, "fatigued", 0.5, "19.15.4")
        elseif unit.readiness == "exhausted" then multiply(factors, "exhausted", 1 / 3, "19.15.5")
        elseif unit.readiness ~= nil and unit.readiness ~= "ready" then
            return result("invalid", "unknown_cavalry_readiness", { unit = unit.id, readiness = unit.readiness })
        end
        if context.maintained_readiness == true then
            multiply(factors, "maintained_readiness", 1 / 3, "19.15.2")
        end
        if context.time_of_day == "dusk" then
            multiply(factors, "dusk", 0.5, "21.1.1")
        elseif context.time_of_day == "night" then
            multiply(factors, "night", 1 / 3, "21.1.2")
        elseif context.time_of_day ~= nil and context.time_of_day ~= "day" then
            return result("invalid", "unknown_assault_time_of_day", { time_of_day = context.time_of_day })
        end
        if context.short_charge == true then multiply(factors, "short_charge", 0.5, "19.14.4.1") end
        if context.resisted_in_place == true then multiply(factors, "resisted_in_place", 0.5, "19.14.7") end
        if context.cavalry_retreated_before_charge == true then
            multiply(factors, "retreated_before_charge", 0.5, "19.5.3.4")
        end
        local opposition = cavalryOpposition(unit, context)
        if context.require_complete == true and opposition and opposition.all_cavalry
            and opposition.movement_missing then
            return result("missing", "opposing_cavalry_printed_movement_missing", { unit = unit.id })
        end
        if context.heavy_cavalry_vs_light == true or (opposition and opposition.heavy_vs_light) then
            multiply(factors, "heavy_vs_light", 2, "19.14.1")
        end
        local targetHexes = context.target_deployed_hexes or (opposition and opposition.target_hexes)
        if (context.multihex_cavalry_charge == true
            or (opposition and opposition.all_cavalry and targetHexes and targetHexes < deployed))
            and participating == deployed then
            multiply(factors, "multihex_vs_fewer_hexes", 1.5, "19.14.2")
        end
        if (context.heavy_charge_vs_infantry_artillery == true
            or (opposition and opposition.heavy_vs_infantry_artillery))
            and type(context.straight_charge_hexes) == "number"
            and context.straight_charge_hexes >= 3 then
            multiply(factors, "heavy_charge_momentum", 2, "19.14.4")
        end
        -- 19.14.3：长矛加成仅属于堆叠顶部单位，独立于所有倍率。
        if context.is_stack_top == true and type(unit.lance) == "number" then
            local lance = unit.lance
            if formation == "line" and attacker and participating == deployed then
                additive = lance * 2
                notes[#notes + 1] = { id = "lance", value = additive, rule = "19.14.3.1" }
            elseif (formation == "line" or formation == "column") and not attacker then
                additive = math.max(1, lance / deployed)
                notes[#notes + 1] = { id = "lance", value = additive, rule = "19.14.3.1/19.14.3.2" }
            elseif formation == "column" then
                additive = math.max(1, lance / deployed)
                notes[#notes + 1] = { id = "lance", value = additive, rule = "19.14.3.2" }
            else
                additive = lance
                notes[#notes + 1] = { id = "lance", value = additive, rule = "19.14.3" }
            end
        end
    else
        return result("missing", "unsupported_melee_unit_kind", { unit = unit.id, kind = unit.kind })
    end

    -- 多格单位只有部分格参与时，按实际参与格数分摊单位近战值。
    if deployed > 1 and participating < deployed then
        multiply(factors, "participating_hexes", participating / deployed, "19.2.8/19.2.9/12.10.9")
    end
    local factor = 1
    for _, entry in ipairs(factors) do factor = factor * entry.factor end
    local base = unit.melee
    local effective = base * factor + additive
    return result("ok", nil, {
        unit = unit.id, kind = unit.kind, printed = base, factor = factor,
        factors = factors, additive = additive, additions = notes,
        effective = effective, role = context.role, formation = formation
    }, { melee = effective, multiplier = factor, additive = additive })
end

function M.sum(stack, context)
    if type(stack) ~= "table" or #stack == 0 then return result("missing", "melee_stack_missing") end
    local total, units = 0, {}
    for i, unit in ipairs(stack) do
        local ctx = {}
        for k, v in pairs(context or {}) do ctx[k] = v end
        ctx.is_stack_top = i == 1
        local item = M.derive(unit, ctx)
        if item.status ~= "ok" then return result(item.status, item.reason, { index = i, detail = item }) end
        total = total + item.melee
        units[#units + 1] = item.trace
    end
    return result("ok", nil, { total = total, units = units }, { total = total, units = units })
end

return M
