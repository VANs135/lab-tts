-- 通规 17.3.5、20.3：按编队统计被消灭/投降/PGD 步兵营等值并查专规士气轨。
-- 表数据由调用方注入；本模块不猜测缺失编队、计数或轨表单元格。
local M = {}

local function result(status, reason, fields)
    local out = { status = status, reason = reason }
    if fields then for k, v in pairs(fields) do out[k] = v end end
    return out
end

local function nonempty(v) return type(v) == "string" and v ~= "" end
local function number(v) return type(v) == "number" and v >= 0 and v == v and v < math.huge end

local function parseRange(value)
    if type(value) ~= "string" then return nil end
    local low, high = value:match("^(%d+)%-(%d+)$")
    if low then
        low, high = tonumber(low), tonumber(high)
        if low <= high then return low, high end
        return nil
    end
    low = value:match("^(%d+)%+$")
    if low then return tonumber(low), math.huge end
    return nil
end

local function findRow(track, tableName, key, value)
    for _, row in ipairs(track.rows or {}) do
        if row.table == tableName and row[key] == value then return row end
    end
    return nil
end

local function levelFor(track, corpsName, count)
    local row = findRow(track, "corps", "corps", corpsName)
    if not row then return nil, "corps_track_row_missing:" .. corpsName end
    for level = 0, 3 do
        local low, high = parseRange(row["level" .. level])
        if low == nil then return nil, "invalid_or_missing_level_range:" .. corpsName .. ":" .. level end
        if count >= low and count <= high then
            return level, nil, row
        end
    end
    return nil, "count_outside_track:" .. corpsName
end

local MODIFIER_ROW = {
    french = "French Modifiers",
    french_allies = "French Allies Modifiers",
    russian = "Morale Check Modifiers"
}

local function modifierFor(track, side, level)
    local rowName = MODIFIER_ROW[side]
    if not rowName then return nil, "unknown_side:" .. tostring(side) end
    local row = findRow(track, "modifiers", "side", rowName)
    if not row then return nil, "morale_modifier_row_missing:" .. rowName end
    local value = row["level" .. level]
    if value == nil then return nil, "morale_modifier_cell_missing:" .. rowName .. ":" .. level end
    local modifier = tonumber(value)
    if modifier == nil then return nil, "morale_modifier_cell_not_numeric:" .. rowName .. ":" .. level end
    return modifier
end

-- 由 casualty.derive 输出/单位状态投影生成营等值。每个单位只计入一个类别。
-- unit.battalion_equiv 表示该步兵单位代表的营等值；非步兵完全排除。
function M.fromUnits(units, casualty)
    if type(units) ~= "table" then return result("missing", "units_missing") end
    if type(casualty) ~= "table" or type(casualty.derive) ~= "function" then
        return result("missing", "casualty_module_missing")
    end
    local counts = {}
    for index, unit in ipairs(units) do
        if type(unit) ~= "table" then return result("invalid", "unit_must_be_a_table", { index = index }) end
        if unit.kind == "infantry" then
            if not nonempty(unit.corps) then return result("missing", "unit_corps_missing", { unit = unit.id }) end
            if not number(unit.battalion_equiv) then
                return result("missing", "infantry_battalion_equiv_missing", { unit = unit.id })
            end
            local bucket = counts[unit.corps] or { destroyed_battalions = 0, surrendered_battalions = 0, pgd_battalions = 0 }
            counts[unit.corps] = bucket
            if unit.surrendered == true then
                bucket.surrendered_battalions = bucket.surrendered_battalions + unit.battalion_equiv
            else
                local destroyed = unit.destroyed == true
                if not destroyed and unit.base ~= nil and unit.strength ~= nil then
                    local derived = casualty.derive({
                        id = unit.id, kind = "infantry", base = unit.base,
                        strength = unit.strength, melee = unit.melee
                    })
                    if derived.status ~= "ok" then
                        return result(derived.status, derived.reason, { unit = unit.id, casualty = derived })
                    end
                    destroyed = derived.destroyed == true
                end
                if destroyed then
                    bucket.destroyed_battalions = bucket.destroyed_battalions + unit.battalion_equiv
                elseif unit.state == "pgd" then
                    bucket.pgd_battalions = bucket.pgd_battalions + unit.battalion_equiv
                elseif unit.state ~= nil and unit.state ~= "good" and unit.state ~= "disorder" then
                    return result("invalid", "unknown_infantry_state", { unit = unit.id, state = unit.state })
                end
            end
        end
    end
    return result("ok", nil, { counts = counts })
end

-- input = {track, corps=[{corps, side, destroyed_battalions, surrendered_battalions, pgd_battalions}]}
-- 法军 Vielle Garde 的等级加到其他法军与法国盟友编队等级；轨表没有 level4+ 格时显式 missing，不封顶猜值。
function M.calculate(input)
    if type(input) ~= "table" then return result("invalid", "input_must_be_a_table") end
    local track = input.track
    if type(track) ~= "table" or type(track.rows) ~= "table" then
        return result("missing", "morale_track_missing")
    end
    if type(input.corps) ~= "table" or #input.corps == 0 then
        return result("missing", "corps_counts_missing")
    end
    local records, seen = {}, {}
    local oldGuardName = input.old_guard_corps or "Vielle Garde"
    local oldGuardLevel
    for index, entry in ipairs(input.corps) do
        if type(entry) ~= "table" or not nonempty(entry.corps) then
            return result("invalid", "invalid_corps_entry", { index = index })
        end
        if seen[entry.corps] then return result("invalid", "duplicate_corps_entry", { corps = entry.corps }) end
        seen[entry.corps] = true
        if not MODIFIER_ROW[entry.side] then
            return result("invalid", "unknown_side", { corps = entry.corps, side = entry.side })
        end
        local destroyed = entry.destroyed_battalions
        local surrendered = entry.surrendered_battalions
        local pgd = entry.pgd_battalions
        if destroyed == nil or surrendered == nil or pgd == nil then
            return result("missing", "battalion_equivalent_count_missing", { corps = entry.corps })
        end
        if not number(destroyed) or not number(surrendered) or not number(pgd) then
            return result("invalid", "battalion_equivalent_count_invalid", { corps = entry.corps })
        end
        local total = destroyed + surrendered + pgd
        local level, why, trackRow = levelFor(track, entry.corps, total)
        if level == nil then return result("missing", why, { corps = entry.corps, count = total }) end
        records[#records + 1] = {
            corps = entry.corps, side = entry.side, count = total,
            destroyed_battalions = destroyed, surrendered_battalions = surrendered,
            pgd_battalions = pgd, base_level = level, track_row = trackRow
        }
        if entry.corps == oldGuardName then oldGuardLevel = level end
    end

    local hasFrench = false
    for _, entry in ipairs(records) do
        if entry.side == "french" or entry.side == "french_allies" then hasFrench = true end
    end
    if hasFrench and oldGuardLevel == nil then
        return result("missing", "old_guard_corps_count_missing", { old_guard_corps = oldGuardName })
    end

    for _, entry in ipairs(records) do
        local effective = entry.base_level
        if oldGuardLevel ~= nil and entry.corps ~= oldGuardName
            and (entry.side == "french" or entry.side == "french_allies") then
            effective = effective + oldGuardLevel
        end
        if effective > 3 then
            return result("missing", "effective_morale_level_has_no_track_cell", {
                corps = entry.corps, base_level = entry.base_level,
                old_guard_level = oldGuardLevel, effective_level = effective
            })
        end
        local modifier, why = modifierFor(track, entry.side, effective)
        if modifier == nil then return result("missing", why, { corps = entry.corps, effective_level = effective }) end
        entry.effective_level = effective
        entry.morale_modifier = modifier
        entry.old_guard_bonus = entry.corps ~= oldGuardName
            and (entry.side == "french" or entry.side == "french_allies") and (oldGuardLevel or 0) or 0
    end
    return result("ok", nil, {
        track_id = track.id, old_guard_corps = oldGuardName, old_guard_level = oldGuardLevel,
        corps = records, rules = { "17.3.5", "20.3", "20.3.1", "20.3.2" }
    })
end

return M
