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

function M.firepower(unit, formation, strength)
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
        if coefficient == false or coefficient == nil then return nil, "formation_cannot_fire" end
        if type(coefficient) == "number" then
            local cap = formation == "line" and 4 or (formation == "square" and 9 or 3)
            return math.min(strength, cap) * coefficient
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
    local firepower, reason = M.firepower(input.shooter, input.shooter_formation,
        input.shooter_strength or input.shooter.initialStrength)
    if not firepower then return {status="missing", reason=reason} end
    local defense
    defense, reason = M.fire_defense(input.target_formation, input.terrain,
        input.target_strength or input.target.initialStrength, input.redoubt_side)
    if not defense then return {status="missing", reason=reason} end
    local dice_shift = input.dice_shift or 0
    local target_strength = input.target_stack_strength or input.target_strength
        or input.target.initialStrength
    if target_strength >= 10 and target_strength <= 12 then dice_shift = dice_shift + 3
    elseif target_strength >= 13 and target_strength <= 15 then dice_shift = dice_shift + 6
    elseif target_strength >= 16 and target_strength <= 18 then dice_shift = dice_shift + 12
    elseif target_strength > 18 then dice_shift = dice_shift + 18 end
    local column_shift = input.column_shift or 0
    if input.first_fire then column_shift = column_shift + 1 end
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
