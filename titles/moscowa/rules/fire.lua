-- Moscowa infantry fire calculation. Generic engine remains title-agnostic.
local engine = dofile("core/an_xxx/engine/fire.lua")
local table_data = dofile("titles/moscowa/tables/fire_table.lua")
local defense_data = dofile("titles/moscowa/tables/fire_defense.lua")
local effects_data = dofile("titles/moscowa/tables/fire_effects.lua")
local M = {}

local function classify(unit)
    local name = unit.name or ""
    if unit.side == "FR" then
        if name:find("近卫掷弹兵", 1, true) then return "guard_grenadier" end
        if name:find("近卫猎兵", 1, true) then return "guard_hunter" end
        if name:find("腾跃兵", 1, true) or name:find("狙击兵", 1, true)
            or name:find("燧发枪兵", 1, true) then
            return "guard_voltigeur_sniper_fusilier"
        end
        if name:find("轻步兵", 1, true) then return "light" end
        if name:find("工兵", 1, true) then return "line_engineer" end
        if name:find("维斯瓦", 1, true) or name:find("波兰", 1, true)
            or name:find("巴登", 1, true) or name:find("葡萄牙", 1, true)
            or name:find("威斯特伐利亚", 1, true) or name:find("克罗地亚", 1, true) then
            return "ally_line"
        end
        return "line_engineer"
    elseif unit.side == "RU" then
        if name:find("民兵", 1, true) then return "militia" end
        if name:find("近卫猎兵", 1, true) then return "guard_hunter" end
        if name:find("近卫", 1, true) then return "guards" end
        if name:find("掷弹兵", 1, true) then return "grenadier" end
        if name:find("猎兵", 1, true) then return "hunter" end
        return "firelock"
    end
    return nil
end

local function positive_integer(value)
    return type(value) == "number" and value > 0 and value % 1 == 0
end

function M.classify(unit)
    return classify(unit)
end

function M.firepower(unit, formation, strength, options)
    if type(unit) ~= "table" or unit.kind ~= "步兵" or not positive_integer(unit.fire)
        or not positive_integer(strength) then
        return nil, "unsupported_shooter"
    end
    local class = classify(unit)
    if not class then return nil, "unknown_nationality" end
    local side = effects_data.coefficients[unit.side]
    local coefficients = side and side[class]
    if not coefficients then return nil, "unsupported_infantry_class" end
    if formation == "disorder" then return unit.fire / 2 end
    if formation == "pgd" or formation == "road_column" then
        return nil, "formation_cannot_fire"
    end
    if formation == "column" or formation == "general" then
        local value = coefficients[formation]
        if value == "printed" then return unit.fire end
        if value == false or value == nil then return nil, "formation_cannot_fire" end
        return math.min(strength, formation == "general" and 9 or 4) * value
    end
    if formation == "line" or formation == "square" or formation == "skirmish" then
        local coefficient = coefficients[formation]
        options = options or {}
        if type(coefficient) == "number" and options.first_fire then
            coefficient = coefficient + 1
        end
        if coefficient == false or coefficient == nil then return nil, "formation_cannot_fire" end
        if type(coefficient) == "number" then
            if formation == "line" then
                local artillery = options.artillery_strength or 0
                return math.min(strength, math.max(0, 4 - artillery)) * coefficient
            elseif formation == "square" then
                local artillery = options.artillery_strength or 0
                return (math.min(strength, 9) * coefficient + artillery) / 3
            end
            return math.min(strength, 3) * coefficient
        end
    end
    return nil, "unsupported_formation"
end

function M.fire_defense(formation, terrain, strength, redoubt_side)
    local value = defense_data.values[formation]
    if not value then return nil, "unknown_target_formation" end
    if formation == "square" and strength > 9 then return 4 end
    if terrain == "redoubt" then
        if redoubt_side == "front" then return value.redoubt_front_flank end
        if redoubt_side == "flank" then return 12 end
        return nil, "redoubt_side_required"
    end
    local key = terrain
    if terrain == "special_building" or terrain == "earthwork" then
        key = terrain
    end
    local defense = value[key]
    if defense == nil then return nil, "unsupported_defense_combination" end
    return defense
end

function M.resolve(input)
    if type(input) ~= "table" then return {status="invalid", reason="input_must_be_a_table"} end
    local shooter_strength = input.shooter_strength or (input.shooter and input.shooter.initialStrength)
    local firepower, reason
    if input.firepower_override ~= nil then
        firepower = input.firepower_override
        if not positive_integer(firepower) and not (type(firepower) == "number" and firepower > 0) then
            return {status="invalid", reason="firepower_override_must_be_positive"}
        end
    else
        if not input.shooter then return {status="missing", reason="shooter_missing"} end
        firepower, reason = M.firepower(input.shooter, input.shooter_formation, shooter_strength, {
            first_fire = input.first_fire,
            artillery_strength = input.artillery_strength
        })
        if not firepower then return {status="missing", reason=reason} end
    end
    if (input.shooter_formation == "column" or input.shooter_formation == "general")
        and shooter_strength == 1 then firepower = firepower / 2 end
    if input.opportunity_fire or input.skirmish_two_hexes then firepower = firepower / 2 end
    if input.post_approach_failed_defense then firepower = firepower * 2 end

    local target_strength = input.target_strength or (input.target and input.target.initialStrength)
    if type(target_strength) ~= "number" or target_strength <= 0 then
        return {status="missing", reason="target_strength_missing"}
    end
    local target_formation = input.target_formation
    if input.flanking_fire then target_formation = "column" end
    if target_formation == "line" and target_strength >= 6 then
        target_formation = "column"
    end
    local defense
    defense, reason = M.fire_defense(target_formation, input.terrain,
        target_strength, input.redoubt_side)
    if not defense then return {status="missing", reason=reason} end
    if input.target_prone then defense = defense + 2 end
    local dice_shift = input.dice_shift or 0
    local target_stack_strength = input.target_stack_strength or target_strength
    if target_stack_strength >= 10 and target_stack_strength <= 12 then dice_shift = dice_shift + 3
    elseif target_stack_strength >= 13 and target_stack_strength <= 15 then dice_shift = dice_shift + 6
    elseif target_stack_strength >= 16 and target_stack_strength <= 18 then dice_shift = dice_shift + 12
    elseif target_stack_strength > 18 then dice_shift = dice_shift + 18 end
    local column_shift = input.column_shift or 0
    if input.adjacent_artillery_target then column_shift = column_shift + 2 end
    return engine.resolve({
        firepower = firepower,
        defense = defense,
        column_shift = column_shift,
        dice = input.dice,
        dice_shift = dice_shift,
        table = table_data
    })
end

return M
