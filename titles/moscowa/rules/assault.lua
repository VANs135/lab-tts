-- 《莫斯科瓦》专规 4.31 / 4.47 / 4.48（并覆盖验收 T15、T21）。
--
-- 作品侧职责：读作品地图的**格边数据**（格号、坡种、上下坡归属格、工事正面归属格）与作品参数表，
-- 产出**通规参数**：逐攻方的接近检定修正、守方的抵抗检定修正，以及骑兵跨坡门禁结果。
-- 调用方把 reasons() 的条目交给 core/an_xxx/rules/morale.lua 的 addReason / resolve（20.1 通用检定）。
-- 通规只见到「单位 / 来源 / 整数修正 / 条号」，见不到作品名、格号或坡向元数据的来源。
--
-- 本模块不读 TTS、不判 LOS、不判胜负；剧本与地图覆盖仍由 titles/moscowa/scenarios/ 与
-- titles/moscowa/map/area.lua::effective 承担（共用底图不改）。
--
-- 未知不等于零（T21，titles/moscowa/map/README.md）：
--   格边未标     → status = "missing" / "edge_unmarked"，不给 all_steep 结论、不给抵抗修正；
--   攻方缺兵种   → status = "missing" / "attacker_kind_missing"（不得当步兵套用 4.47 的 −6）；
--   参数表缺节/项 → status = "missing" / "modifier_section_missing" / "modifier_entry_missing"。
--   条件**已确认不成立**（已知平地、非工事正面、该兵种无此条修正）另走 modifier_source =
--   "no_title_modifier_applies"，与「未知」显式区分。
--
-- 构造式注入（与 core 各模块同风格）：
--   local assault = dofile("titles/moscowa/rules/assault.lua")({
--       area = <实现 crossing(from, to) 的地图视图>, modifiers = <作品参数表> })

local function make(deps)
    assert(type(deps) == "table", "injected deps required")
    assert(type(deps.area) == "table" and type(deps.area.crossing) == "function",
        "map area view (crossing(from, to)) must be injected")
    assert(type(deps.modifiers) == "table", "title modifier table must be injected")

    local area = deps.area
    local mods = deps.modifiers
    local M = {}

    local UNIT_KINDS = { infantry = true, cavalry = true, artillery = true }
    local CAVALRY_ACTIONS = {
        charge = "charge_across_steep",
        melee = "melee_across_steep",
        pursuit = "pursue_across_steep",
    }
    -- 条件名由参数表使用；本模块只提供判别与**固定顺序**（表是散列表，顺序必须固定才可复现）。
    local CONDITION_ORDER = { "steep", "gentle", "earthwork_front" }
    local CONDITION_MATCH = {
        steep = function(crossing) return crossing.steep == true end,
        gentle = function(crossing) return crossing.gentle == true end,
        earthwork_front = function(crossing) return crossing.front == true end,
    }

    local function result(status, reason, trace, fields)
        local out = { status = status, reason = reason, trace = trace or {} }
        if fields then
            for key, value in pairs(fields) do out[key] = value end
        end
        return out
    end

    local function hex_of(entry)
        if type(entry) == "string" then return entry, nil end
        if type(entry) == "table" then return entry.hex, entry.unit end
        return nil, nil
    end

    local function known_condition(name)
        for _, condition in ipairs(CONDITION_ORDER) do
            if condition == name then return true end
        end
        return false
    end

    -- 逐条件取该兵种的接近修正条目。
    -- 成功返回条目数组（可为空 = 该兵种本作无此类修正）；失败返回 nil, status, reason, condition_name。
    local function approach_entries(kind, crossing)
        local rows = (mods.approach or {})[kind]
        if rows == nil then
            return nil, "missing", "modifier_section_missing"
        end
        if type(rows) ~= "table" then
            return nil, "invalid", "modifier_section_must_be_a_table"
        end
        for name in pairs(rows) do
            if not known_condition(name) then
                return nil, "invalid", "unknown_condition_" .. tostring(name), tostring(name)
            end
        end
        local out = {}
        for _, condition in ipairs(CONDITION_ORDER) do
            local entry = rows[condition]
            if entry ~= nil and CONDITION_MATCH[condition](crossing) then
                if type(entry) ~= "table" or type(entry.value) ~= "number" then
                    return nil, "missing", "modifier_entry_missing", condition
                end
                out[#out + 1] = { condition = condition, value = entry.value, rules = entry.rules }
            end
        end
        return out
    end

    -- 一次突击的格边判定 + 修正（spec §2.3：status / per_attacker / defender / unknown_edges）
    function M.approach(spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local defender = hex_of(spec.defender)
        if type(defender) ~= "string" or defender == "" then
            return result("missing", "defender_hex_missing")
        end
        local attackers = spec.attackers
        if type(attackers) ~= "table" or #attackers == 0 then
            return result("missing", "attackers_missing", { defender = defender })
        end
        local total = #attackers
        local trace = { defender = defender, attackers = total }

        local per, unknown = {}, {}
        local steep_count, gentle_count, front_count, uphill_steep_count = 0, 0, 0, 0
        for index = 1, total do
            local entry = attackers[index]
            if type(entry) ~= "table" or type(entry.hex) ~= "string" or entry.hex == "" then
                return result("missing", "attacker_hex_missing", trace, { index = index })
            end
            local kind = entry.kind
            if kind == nil then
                return result("missing", "attacker_kind_missing", trace, { index = index })
            end
            if not UNIT_KINDS[kind] then
                return result("invalid", "unknown_attacker_kind", trace, { index = index, kind = kind })
            end

            local crossing = area.crossing(entry.hex, defender)
            local profile = {
                unit = entry.unit,
                hex = entry.hex,
                kind = kind,
                known = crossing.known == true,
            }
            if not profile.known then
                profile.reason = crossing.reason
                profile.side = crossing.side
                unknown[#unknown + 1] = profile
                per[index] = profile
            else
                profile.slope = crossing.slope
                profile.steep = crossing.steep == true
                profile.gentle = crossing.gentle == true
                profile.front = crossing.front == true
                profile.attacker_higher_ground = crossing.downhill == true
                profile.defender_higher_ground = crossing.uphill == true
                if profile.steep then steep_count = steep_count + 1 end
                if profile.gentle then gentle_count = gentle_count + 1 end
                if profile.front then front_count = front_count + 1 end
                if profile.steep and profile.defender_higher_ground then
                    uphill_steep_count = uphill_steep_count + 1
                end

                profile.applied = {}
                if kind == "cavalry" and profile.steep then
                    -- 4.47：骑兵不得跨陡坡冲锋/近战/追击。该格边本身不可通过，
                    -- 因此不给接近修正，交调用方先处理门禁（见 M.cavalry）。
                    profile.illegal_crossing = "4.47"
                    profile.modifier_source = "crossing_not_allowed"
                else
                    local entries, entry_status, entry_reason, entry_condition = approach_entries(kind, crossing)
                    if not entries then
                        return result(entry_status, entry_reason, trace, {
                            index = index, hex = entry.hex, kind = kind,
                            condition = entry_condition, side = crossing.side,
                        })
                    end
                    local sum, rules = 0, {}
                    for _, item in ipairs(entries) do
                        sum = sum + item.value
                        rules[#rules + 1] = item.rules
                        profile.applied[#profile.applied + 1] = item
                    end
                    if #entries > 0 then
                        -- 条文命中即「作品修正」；净合计为 0 时仍如实记 0 与逐条明细
                        profile.approach_modifier = sum
                        profile.rules = table.concat(rules, "+")
                        profile.modifier_source = "title_modifier"
                    else
                        profile.modifier_source = "no_title_modifier_applies"
                    end
                end
                per[index] = profile
            end
        end

        local all_known = (#unknown == 0)
        local defender_state = {
            hex = defender,
            any_steep = steep_count > 0,
            steep_count = steep_count,
            gentle_count = gentle_count,
            earthwork_front_count = front_count,
            resistance = { applies = false, reason = "condition_not_met" },
        }
        if all_known then
            defender_state.all_steep = (steep_count == total)
            defender_state.all_steep_uphill = (uphill_steep_count == total)
            if defender_state.all_steep_uphill then
                local row = (mods.resistance or {}).all_steep_uphill
                if type(row) ~= "table" or type(row.value) ~= "number" then
                    return result("missing", "modifier_entry_missing", trace,
                        { condition = "resistance.all_steep_uphill", defender = defender })
                end
                defender_state.resistance = {
                    applies = true,
                    value = row.value,
                    rules = row.rules,
                    replaces = row.replaces or {},
                }
            end
        else
            -- T21：含未标格边时**不得**给出「全体跨陡坡」结论，也不给抵抗修正。
            defender_state.policy_undetermined = true
            defender_state.resistance.reason = "edge_unmarked"
        end

        local fields = {
            defender = defender_state,
            per_attacker = per,
            unknown_edges = unknown,
            total = total,
            clauses = { approach = "4.31/4.47/4.48", resistance = "4.47" },
        }
        if not all_known then
            return result("missing", "edge_unmarked", trace, fields)
        end
        return result("ok", nil, trace, fields)
    end

    -- 把修正转成 morale.addReason 可直接登记的条目。
    -- general = 调用方给出的通规一般表条目（{unit, source, value, rules}）；
    -- 被 4.47 的 +6 取代的来源进 dropped（脚注：该修正取代通规中关于自高处发起突击的修正）。
    function M.reasons(spec, general)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local defender, defender_unit = hex_of(spec.defender)
        if type(defender) ~= "string" or defender == "" then
            return result("missing", "defender_hex_missing")
        end
        if type(defender_unit) ~= "string" or defender_unit == "" then
            return result("missing", "defender_unit_missing")
        end
        local attackers = spec.attackers
        if type(attackers) ~= "table" or #attackers == 0 then
            return result("missing", "attackers_missing", { defender = defender })
        end
        for index = 1, #attackers do
            local entry = attackers[index]
            if type(entry) ~= "table" or type(entry.unit) ~= "string" or entry.unit == "" then
                return result("missing", "attacker_unit_missing", { index = index })
            end
        end

        local approach = M.approach({ defender = defender, attackers = attackers })
        if approach.status ~= "ok" then
            -- 缺数据时不产出任何来源：调用方必须先补数据（T21），不得按空表当 0 修正。
            return result(approach.status, approach.reason, approach.trace, {
                defender = approach.defender,
                approach = {},
                resistance = {},
                general = {},
                dropped = {},
                replaces = {},
            })
        end

        local list = {}
        for index = 1, #approach.per_attacker do
            local profile = approach.per_attacker[index]
            if profile.approach_modifier ~= nil and profile.approach_modifier ~= 0 then
                list[#list + 1] = {
                    unit = profile.unit,
                    source = "moscowa." .. (profile.rules or "title") .. ".approach",
                    value = profile.approach_modifier,
                    rules = profile.rules,
                }
            end
        end

        local resistance, replaces, replace_set = {}, {}, {}
        if approach.defender.resistance.applies then
            local row = approach.defender.resistance
            resistance[1] = {
                unit = defender_unit,
                source = "moscowa.4.47.resistance",
                value = row.value,
                rules = row.rules,
            }
            for _, source in ipairs(row.replaces or {}) do
                replace_set[source] = true
                replaces[#replaces + 1] = source
            end
        end

        local kept, dropped = {}, {}
        for index = 1, #(general or {}) do
            local item = (general or {})[index]
            if type(item) ~= "table" then
                return result("invalid", "general_reason_must_be_a_table", { index = index })
            end
            if item.source ~= nil and replace_set[item.source] then
                dropped[#dropped + 1] = item
            else
                kept[#kept + 1] = item
            end
        end

        return result("ok", nil, approach.trace, {
            defender = approach.defender,
            approach = list,
            resistance = resistance,
            general = kept,
            dropped = dropped,
            replaces = replaces,
        })
    end

    -- 4.47：骑兵不得跨陡坡冲锋、近战或追击。门禁只做判定与报因，实际拦截在下游骑兵/突击节点。
    function M.cavalry(spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local action = spec.action
        if not CAVALRY_ACTIONS[action] then
            return result("invalid", "unknown_cavalry_action", { action = action })
        end
        local from, to = spec.from, spec.to
        if type(from) ~= "string" or type(to) ~= "string" then
            return result("missing", "crossing_hexes_missing", { action = action })
        end
        local crossing = area.crossing(from, to)
        local trace = { from = from, to = to, action = action }
        if not crossing.known then
            return result("missing", "edge_unmarked", trace, { edge_reason = crossing.reason })
        end
        local rows = mods.cavalry
        if type(rows) ~= "table" then
            return result("missing", "modifier_section_missing", trace, { condition = "cavalry" })
        end
        local allowed = rows[CAVALRY_ACTIONS[action]]
        if type(allowed) ~= "boolean" then
            return result("missing", "modifier_entry_missing", trace,
                { condition = "cavalry." .. CAVALRY_ACTIONS[action] })
        end
        if crossing.steep and not allowed then
            return result("none", "cavalry_cannot_cross_steep", trace, {
                slope = crossing.slope, rules = rows.rules,
            })
        end
        return result("ok", nil, trace, { steep = crossing.steep == true, rules = rows.rules })
    end

    return M
end

return make
