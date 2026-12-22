-- 通规 16.4 / 16.5：接近与抵抗士气检定修正。
-- 数据逐项转录自用户上传的《30年规则》第 1 页；未传入的条件不推断。
local M = {}

local APPROACH_DISTANCE = {
    british = { [1] = -12, [2] = -6, [3] = -3, [4] = 0, [5] = 0, [6] = 0 },
    prussian = { [1] = -12, [2] = -9, [3] = -6, [4] = 0, [5] = 0, [6] = 0 },
    french = { [1] = -12, [2] = -9, [3] = -6, [4] = -3, [5] = 0, [6] = 3 }
}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then for key, value in pairs(fields) do out[key] = value end end
    return out
end

local function add(entries, id, value, rule, note)
    if value ~= 0 then entries[#entries + 1] = {
        id = id, value = value, rule = rule, note = note
    } end
end

local function total(entries)
    local sum = 0
    for _, entry in ipairs(entries) do sum = sum + entry.value end
    return sum
end

local function addEliteAware(entries, input, id, value, rule)
    if value < 0 and input.elite == true then
        entries[#entries + 1] = { id = id, value = 0, suppressed = "elite_negative_modifier" }
    else
        add(entries, id, value, rule)
    end
end

local function conditional(entries, input, key, value, id, firstRoundOnly)
    if input[key] == true and (not firstRoundOnly or input.round ~= 2) then
        if value < 0 and input.elite == true then
            entries[#entries + 1] = { id = id, value = 0, suppressed = "elite_negative_modifier" }
        else
            add(entries, id, value, firstRoundOnly and "16.4.5/16.5.1" or nil)
        end
    end
end

function M.approach(input)
    if type(input) ~= "table" then return result("invalid", "approach_input_required") end
    local distance, style = input.distance, input.army_style
    local entries = {}
    local round = input.round or 1
    if round ~= 1 and round ~= 2 then return result("invalid", "assault_round_must_be_1_or_2") end
    -- 16.6：第 1 轮近战后移除接近距离标记；第 2 轮无需距离或进攻方式输入。
    if round == 1 then
        if type(distance) ~= "number" or distance ~= math.floor(distance) or distance < 1 or distance > 6 then
            return result("missing", "approach_distance_must_be_1_to_6")
        end
        if not APPROACH_DISTANCE[style] then return result("missing", "approach_army_style_missing_or_unknown") end
        local distanceModifier = APPROACH_DISTANCE[style][distance]
        if distanceModifier < 0 and input.elite == true then
            entries[#entries + 1] = { id = "distance", value = 0, suppressed = "elite_negative_modifier" }
        else
            add(entries, "distance", distanceModifier, "16.4")
        end
    else
        entries[#entries + 1] = { id = "distance", value = 0, suppressed = "distance_marker_removed_after_round_1" }
    end
    conditional(entries, input, "british_prussian_column", -6, "british_or_prussian_column", false)
    conditional(entries, input, "target_higher_terrain", -3, "target_higher_terrain", false)
    conditional(entries, input, "target_infantry_lt2_no_artillery_assault_strength_ge4",
        9, "target_infantry_lt2_no_artillery_assault_strength_ge4", true)
    conditional(entries, input, "target_infantry_ge4_assault_strength_lt2",
        -9, "target_infantry_ge4_assault_strength_lt2", true)
    conditional(entries, input, "target_prone", -6, "target_prone", false)
    if input.general_morale_modifier ~= nil then
        if type(input.general_morale_modifier) ~= "number"
            or input.general_morale_modifier ~= math.floor(input.general_morale_modifier) then
            return result("invalid", "general_morale_modifier_must_be_integer")
        end
        addEliteAware(entries, input, "general_morale", input.general_morale_modifier, "general_morale_table")
    end
    return result("ok", nil, { rule = "16.4", round = round, army_style = style,
        distance = distance, total = total(entries), entries = entries },
        { modifier = total(entries), reasons = entries })
end

local ASSAULT_ODDS = {
    { numerator = 1, denominator = 2, modifier = 6, id = "1:2" },
    { numerator = 1, denominator = 1, modifier = 0, id = "1:1" },
    { numerator = 2, denominator = 1, modifier = -3, id = "2:1" },
    { numerator = 3, denominator = 1, modifier = -9, id = "3:1" },
    { numerator = 4, denominator = 1, modifier = -12, id = "4:1" },
    { numerator = 5, denominator = 1, modifier = -15, id = "5:1" },
    { numerator = 6, denominator = 1, modifier = -18, id = "6:1" }
}

function M.assaultOddsMoraleModifier(assaultingHexes, defendingHexes)
    if type(assaultingHexes) ~= "number" or assaultingHexes ~= math.floor(assaultingHexes)
        or assaultingHexes < 1 or type(defendingHexes) ~= "number"
        or defendingHexes ~= math.floor(defendingHexes) or defendingHexes < 1 then
        return result("invalid", "assault_hex_counts_must_be_positive_integers")
    end
    local chosen = ASSAULT_ODDS[1]
    for _, row in ipairs(ASSAULT_ODDS) do
        if assaultingHexes * row.denominator >= defendingHexes * row.numerator then
            chosen = row
        else
            break
        end
    end
    return result("ok", nil, { odds = chosen.id, modifier = chosen.modifier },
        { modifier = chosen.modifier, odds = chosen.id })
end

function M.resistance(input)
    if type(input) ~= "table" then return result("invalid", "resistance_input_required") end
    local round = input.round or 1
    if round ~= 1 and round ~= 2 then return result("invalid", "assault_round_must_be_1_or_2") end
    local entries = {}
    conditional(entries, input, "target_infantry_lt2_no_artillery_assault_strength_gt4",
        -9, "target_infantry_lt2_no_artillery_assault_strength_gt4", true)
    conditional(entries, input, "target_infantry_ge4_assault_strength_lt2",
        9, "target_infantry_ge4_assault_strength_lt2", true)
    conditional(entries, input, "target_not_line_or_kgl_huzzah",
        -6, "target_not_line_or_kgl_huzzah", true)
    conditional(entries, input, "target_french_old_guard_countercharge",
        -6, "target_french_old_guard_countercharge", true)
    conditional(entries, input, "defender_skirmisher_cannot_retreat",
        -6, "defender_skirmisher_cannot_retreat", true)
    conditional(entries, input, "countercharge_controlled_non_charging",
        3, "countercharge_controlled_non_charging", true)
    conditional(entries, input, "defender_prone", 3, "defender_prone", false)
    conditional(entries, input, "target_flank_assault", -6, "target_flank_assault", true)
    conditional(entries, input, "target_rear_assault", -9, "target_rear_assault", true)
    local ratioModifier = input.assault_ratio_morale_modifier
    local ratioOdds
    if input.assaulting_hexes ~= nil or input.defending_hexes ~= nil then
        local odds = M.assaultOddsMoraleModifier(input.assaulting_hexes, input.defending_hexes)
        if odds.status ~= "ok" then return odds end
        ratioModifier, ratioOdds = odds.modifier, odds.odds
    end
    if ratioModifier ~= nil then
        if type(ratioModifier) ~= "number" or ratioModifier ~= math.floor(ratioModifier) then
            return result("invalid", "assault_ratio_morale_modifier_must_be_integer")
        end
        if round ~= 2 then
            addEliteAware(entries, input,
                "assault_ratio_morale" .. (ratioOdds and (":" .. ratioOdds) or ""),
                ratioModifier, "16.5.1")
        end
    end
    if input.general_morale_modifier ~= nil then
        if type(input.general_morale_modifier) ~= "number"
            or input.general_morale_modifier ~= math.floor(input.general_morale_modifier) then
            return result("invalid", "general_morale_modifier_must_be_integer")
        end
        addEliteAware(entries, input, "general_morale", input.general_morale_modifier, "general_morale_table")
    end
    return result("ok", nil, { rule = "16.5", round = round,
        total = total(entries), entries = entries },
        { modifier = total(entries), reasons = entries })
end

M.approach_distance = APPROACH_DISTANCE
return M
