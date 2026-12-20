-- Group fire resolver: one shared target hex may contain mixed units.
-- Multi-hex attacks require an explicit legality assertion and explicit firepower
-- shares; the engine never guesses how a unit's fire is distributed across hexes.
local M = {}

local function positive(n)
    return type(n) == "number" and n > 0
end

local function artilleryFirepower(unit, band)
    if unit.kind ~= "炮兵" then return nil, "unsupported_shooter_kind" end
    local key = ({ close="fireClose", medium="fireMedium", long="fireLong" })[band]
    if not key then return nil, "artillery_range_band_required" end
    local value = unit[key]
    if not positive(value) then return nil, "artillery_fire_value_missing_" .. band end
    return value
end

local function shooterFirepower(shooter, rules)
    local strength = shooter.strength or shooter.unit.initialStrength
    if shooter.unit.kind == "炮兵" then
        local value, reason = artilleryFirepower(shooter.unit, shooter.range_band)
        if not value then return nil, reason end
        return value + (shooter.firepower_modifier or 0)
    end
    return rules.firepower(shooter.unit, shooter.formation, strength, {
        first_fire = shooter.first_fire,
        artillery_strength = shooter.artillery_strength
    })
end

local function targetStrength(units)
    if type(units) ~= "table" or #units == 0 then return nil, "target_units_required" end
    local side, total = nil, 0
    for _, unit in ipairs(units) do
        if type(unit.strength) ~= "number" or unit.strength <= 0 then
            return nil, "target_unit_strength_missing"
        end
        if side and unit.side ~= side then return nil, "mixed_sides_in_target_hex" end
        side = unit.side
        total = total + unit.strength
    end
    return total
end

function M.resolve(input, rules)
    if type(input) ~= "table" or type(rules) ~= "table" then
        return {status="invalid", reason="input_and_rules_required"}
    end
    if type(input.shooters) ~= "table" or #input.shooters == 0 then
        return {status="missing", reason="shooters_required"}
    end
    if type(input.target_hexes) ~= "table" or #input.target_hexes == 0 then
        return {status="missing", reason="target_hexes_required"}
    end
    local total_firepower = 0
    for _, shooter in ipairs(input.shooters) do
        if type(shooter.unit) ~= "table" then return {status="missing", reason="shooter_unit_missing"} end
        local value, reason = shooterFirepower(shooter, rules)
        if not value then return {status="missing", reason=reason} end
        total_firepower = total_firepower + value
    end
    local multi = #input.target_hexes > 1
    if multi and input.multi_hex_legal ~= true then
        return {status="invalid", reason="multi_hex_legality_not_confirmed"}
    end
    local seen, used, results = {}, 0, {}
    for index, hex in ipairs(input.target_hexes) do
        if type(hex.id) ~= "string" or hex.id == "" or seen[hex.id] then
            return {status="invalid", reason="target_hex_ids_must_be_unique"}
        end
        seen[hex.id] = true
        local strength, reason = targetStrength(hex.units)
        if not strength then return {status="missing", reason=reason, hex_id=hex.id} end
        local share = hex.firepower_share
        if share == nil and not multi then share = total_firepower end
        if not positive(share) then
            return {status="missing", reason="firepower_share_required_for_each_hex", hex_id=hex.id}
        end
        used = used + share
        if used > total_firepower + 0.000001 then
            return {status="invalid", reason="firepower_shares_exceed_available_firepower"}
        end
        local target = {initialStrength=strength}
        local result = rules.resolve({
            firepower_override=share,
            target=target,
            target_strength=strength,
            target_stack_strength=strength,
            target_formation=hex.formation,
            terrain=hex.terrain,
            target_prone=hex.target_prone,
            flanking_fire=hex.flanking_fire,
            redoubt_side=hex.redoubt_side,
            dice=hex.dice or input.dice,
            dice_shift=hex.dice_shift or input.dice_shift,
            column_shift=hex.column_shift or input.column_shift,
            adjacent_artillery_target=hex.adjacent_artillery_target,
            first_fire=false
        })
        results[#results + 1] = {hex_id=hex.id, firepower=share,
            target_strength=strength, units=hex.units, result=result}
    end
    return {
        status="resolved",
        total_firepower=total_firepower,
        allocated_firepower=used,
        unallocated_firepower=total_firepower - used,
        multi_hex=multi,
        results=results
    }
end

return M
