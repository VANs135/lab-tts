-- 通规 17.1 损失分配、17.2 损失对战斗单位能力的影响。
-- 只接收数据（事件编号、伤亡原因、攻击信息、自上而下的堆叠），不读取作品路径、剧本名或 TTS 对象。
--
-- 规则依据：
--   17.1.1   火力战损失总是由堆叠顶部的战斗单位承担；目标格遭中程或长程炮兵射击且该次射击
--            造成多点伤亡时，损失自上而下尽可能平均地分摊给格内各战斗单位。
--   17.1.1.1 放列炮兵与步兵同格承担火力损失时，炮兵承担偶数损失、步兵承担奇数损失。
--   17.1.2   近战损失，以及穿过敌方影响区的非自愿移动损失，总是由堆叠顶部的战斗单位承担。
--   18.10.5  近战中的炮兵承担突击或冲锋近战造成的全部损失。
--   17.1.4   堆叠中任何单位因火力战（进攻射击与防御射击除外）或袭扰受损，整个堆叠都要检定士气。
--   17.3.1   受损单位必须检定；专规指定的单位只在偶数损失时检定。
--   17.3.3   营团级单位被削减至初始兵力 50% 时，士气骰点总是 -6。
--   17.3.4   营团级单位单次事件损失达当前兵力 50% 时，士气骰点再 -6。
--   17.2.1-17.2.4 损失后重算火力、近战、散兵与长矛。
-- 不在此模块内：12.1.2 呈现形式、17.1.5/17.1.6 最低堆叠与收拢、20.1 士气检定本身（见 morale.lua）。
--
-- 返回 status：
--   ok          全部损失已按条文分给具体单位
--   incomplete  堆叠剩余兵力不足以吸收全部损失，unallocated 报出差额
--   missing     缺少必要数据，一律显式报缺，不当作 0 或「无效果」
--   invalid     数据非法（类型、取值、越界）
local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then
        for key, value in pairs(fields) do out[key] = value end
    end
    return out
end

local function integer(value)
    return type(value) == "number" and value == math.floor(value)
end

local function zeros(n)
    local list = {}
    for index = 1, n do list[index] = 0 end
    return list
end

-- 伤亡原因（17.1.1、17.1.2、17.1.4、17.3.1、18.10.5）。
-- family 决定分配条文；stack_morale 决定是否触发 17.1.4 的整个堆叠检定。
local CAUSES = {
    fire_combat = { family = "fire", stack_morale = true },
    skirmish = { family = "fire", stack_morale = true },
    offensive_fire = { family = "fire", stack_morale = false },
    defensive_fire = { family = "fire", stack_morale = false },
    melee = { family = "melee", stack_morale = false },
    involuntary_move = { family = "top", stack_morale = false }
}

-- 24.0：损失只由战斗单位承担；将领、副官与信息标记没有堆叠值，由调用方排除。
local ARMS = { infantry = true, cavalry = true, artillery = true, caisson = true }
-- 18.2：放列或挂车。
local ARTILLERY_STATES = { deployed = true, limbered = true }
-- 18.7：短程（相邻或两格）、中程（3 至 5 格）、长程（6 格至最大射程）。
local BANDS = { short = true, medium = true, long = true }
-- 17.3.3、17.3.4 的 -6 只作用于营级与团级，中队与连不受影响。
local ECHELONS = { battalion = true, regiment = true, squadron = true, company = true, battery = true }
local MAJOR_LOSS_ECHELONS = { battalion = true, regiment = true }

-- 17.1.1：自上而下依次承担，兵力不足时继续向下。
local function fill_top_down(units, losses, order)
    local take = zeros(#units)
    local remaining = losses
    local sequence = order
    if not sequence then
        sequence = {}
        for index = 1, #units do sequence[index] = index end
    end
    for _, bearer in ipairs(sequence) do
        if remaining == 0 then break end
        local capacity = units[bearer].strength - take[bearer]
        if capacity > 0 then
            local placed = math.min(capacity, remaining)
            take[bearer] = take[bearer] + placed
            remaining = remaining - placed
        end
    end
    return take, remaining
end

-- 17.1.1：尽可能平均地分摊，从堆叠顶部开始；被兵力截断的余额继续自上而下补足。
local function fill_evenly(units, losses)
    local count = #units
    local take = zeros(count)
    local remaining = losses
    local share = math.floor(losses / count)
    if share > 0 then
        for index = 1, count do
            local placed = math.min(share, units[index].strength)
            take[index] = placed
            remaining = remaining - placed
        end
    end
    while remaining > 0 do
        local placed_any = false
        for index = 1, count do
            if remaining == 0 then break end
            if take[index] < units[index].strength then
                take[index] = take[index] + 1
                remaining = remaining - 1
                placed_any = true
            end
        end
        if not placed_any then break end
    end
    return take, remaining
end

-- 17.1.1.1：第 1、3、5……点损失归步兵，第 2、4、6……点损失归炮兵；
-- 同类单位按栈序轮转，某类兵力用尽后由另一类承接。
local function fill_odd_even(units, losses)
    local count = #units
    local take = zeros(count)
    local remaining = losses
    local infantry, artillery = {}, {}
    for index = 1, count do
        if units[index].kind == "infantry" then
            infantry[#infantry + 1] = index
        elseif units[index].kind == "artillery" then
            artillery[#artillery + 1] = index
        end
    end
    local lists = { infantry = infantry, artillery = artillery }
    local cursor = { infantry = 1, artillery = 1 }
    local function take_from(list, key)
        local size = #list
        if size == 0 then return nil end
        local start = cursor[key]
        for step = 0, size - 1 do
            local position = ((start - 1 + step) % size) + 1
            local index = list[position]
            if take[index] < units[index].strength then
                cursor[key] = position + 1
                return index
            end
        end
        return nil
    end
    for ordinal = 1, losses do
        local primary, secondary
        if ordinal % 2 == 1 then
            primary, secondary = "infantry", "artillery"
        else
            primary, secondary = "artillery", "infantry"
        end
        local index = take_from(lists[primary], primary)
        if not index then
            index = take_from(lists[secondary], secondary)
        end
        if index then
            take[index] = take[index] + 1
            remaining = remaining - 1
        end
    end
    return take, remaining
end

-- input = {event, cause, losses, attack, stack}
--   event  本次战斗事件的编号，士气检定按它去重（20.1.6）
--   cause  见 CAUSES；未列出的原因返回 missing
--   losses 本次事件造成的兵力点损失，整数且不小于 0
--   attack 火力族的多单位堆叠需要：kind（兵种），炮兵另需 band（18.7 射程段）
--   stack  自上而下的战斗单位，每个单位含 id、kind、strength、base、echelon；
--          炮兵另含 state，17.3.1 的例外用 capabilities.even_losses_only 声明
function M.allocate(input)
    if type(input) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local trace = {
        event = input.event,
        cause = input.cause,
        requested_losses = input.losses
    }

    if input.event == nil then
        return result("missing", "event_missing", trace)
    end
    if type(input.event) ~= "string" or input.event == "" then
        return result("invalid", "event_must_be_a_non_empty_string", trace)
    end
    if input.losses == nil then
        return result("missing", "losses_missing", trace)
    end
    if not integer(input.losses) or input.losses < 0 then
        return result("invalid", "losses_must_be_a_non_negative_integer", trace)
    end
    if input.cause == nil then
        return result("missing", "cause_missing", trace)
    end
    local cause_spec
    if type(input.cause) == "string" then
        cause_spec = CAUSES[input.cause]
    end
    if not cause_spec then
        return result("missing", "unknown_cause", trace)
    end
    if type(input.stack) ~= "table" then
        return result("missing", "stack_missing", trace)
    end
    if #input.stack == 0 then
        return result("missing", "stack_empty", trace)
    end

    local units = {}
    for index = 1, #input.stack do
        local unit = input.stack[index]
        trace.unit_index = index
        if type(unit) ~= "table" then
            return result("invalid", "unit_must_be_a_table", trace)
        end
        trace.unit_id = unit.id
        if type(unit.id) ~= "string" or unit.id == "" then
            return result("missing", "unit_id_missing", trace)
        end
        if unit.kind == nil then
            return result("missing", "unit_kind_missing", trace)
        end
        if type(unit.kind) ~= "string" or not ARMS[unit.kind] then
            return result("missing", "unit_kind_unknown", trace)
        end
        if unit.strength == nil then
            return result("missing", "unit_strength_missing", trace)
        end
        if not integer(unit.strength) or unit.strength < 0 then
            return result("invalid", "unit_strength_must_be_a_non_negative_integer", trace)
        end
        if unit.base == nil then
            return result("missing", "unit_base_missing", trace)
        end
        if not integer(unit.base) or unit.base <= 0 then
            return result("invalid", "unit_base_must_be_a_positive_integer", trace)
        end
        if unit.strength > unit.base then
            return result("invalid", "unit_strength_above_base", trace)
        end
        if unit.echelon == nil then
            return result("missing", "unit_echelon_missing", trace)
        end
        if type(unit.echelon) ~= "string" or not ECHELONS[unit.echelon] or (unit.echelon=="battery" and unit.kind~="artillery") then
            return result("invalid", "unknown_unit_echelon", trace)
        end
        -- 战斗单位的 state 是士气状态（good/disorder/pgd）；炮兵部署状态单独使用
        -- artillery_state。兼容旧数据中的炮兵 state 字段，但绝不把步兵士气状态当作炮兵部署状态。
        local artilleryState = unit.artillery_state
        if artilleryState == nil and unit.kind == "artillery" then
            artilleryState = unit.state
        end
        if unit.kind == "artillery" and artilleryState ~= nil
            and (type(artilleryState) ~= "string" or not ARTILLERY_STATES[artilleryState]) then
            return result("invalid", "unknown_artillery_state", trace)
        end
        units[index] = {
            id = unit.id,
            kind = unit.kind,
            strength = unit.strength,
            base = unit.base,
            echelon = unit.echelon,
            state = artilleryState,
            -- 17.3.1 例外：只按偶数损失检定。作品用能力标签声明，通规不认作品名。
            even_losses_only = (type(unit.capabilities) == "table"
                and unit.capabilities.even_losses_only == true)
        }
    end
    trace.unit_index = nil
    trace.unit_id = nil
    trace.stack = {}
    for index = 1, #units do
        trace.stack[index] = units[index].id
    end

    local take = zeros(#units)
    local remaining = 0
    local rule, distribution
    if input.losses == 0 then
        rule, distribution = "none", "none"
    elseif cause_spec.family == "top" then
        rule, distribution = "17.1.2", "top_unit"
        take, remaining = fill_top_down(units, input.losses)
    elseif cause_spec.family == "melee" then
        local artillery, others = {}, {}
        for index = 1, #units do
            if units[index].kind == "artillery" then
                artillery[#artillery + 1] = index
            else
                others[#others + 1] = index
            end
        end
        local order = {}
        if #artillery > 0 then
            -- 18.10.5：近战中的炮兵承担全部损失，兵力用尽后按栈序继续向下。
            for _, index in ipairs(artillery) do order[#order + 1] = index end
            for _, index in ipairs(others) do order[#order + 1] = index end
            rule, distribution = "18.10.5", "artillery_takes_all"
        else
            -- 17.1.2：近战损失总是由堆叠顶部的战斗单位承担。
            for index = 1, #units do order[#order + 1] = index end
            rule, distribution = "17.1.2", "top_unit"
        end
        take, remaining = fill_top_down(units, input.losses, order)
    else
        local has_infantry, has_artillery = false, false
        for index = 1, #units do
            if units[index].kind == "infantry" then has_infantry = true end
            if units[index].kind == "artillery" then has_artillery = true end
        end
        local deployed_mixed = false
        if has_infantry and has_artillery then
            for index = 1, #units do
                if units[index].kind == "artillery" then
                    if units[index].state == nil then
                        trace.unit_index = index
                        trace.unit_id = units[index].id
                        return result("missing", "artillery_state_unknown", trace)
                    end
                    if units[index].state == "deployed" then
                        deployed_mixed = true
                    end
                end
            end
        end
        if deployed_mixed then
            -- 17.1.1.1 比 17.1.1 的中程/长程分摊更具体，两者同时满足时按它分配。
            rule, distribution = "17.1.1.1", "odd_even"
            take, remaining = fill_odd_even(units, input.losses)
        else
            local spread = false
            if #units > 1 and input.losses >= 2 then
                local attack = input.attack
                if type(attack) ~= "table" then
                    return result("missing", "attack_missing", trace)
                end
                if attack.kind == nil then
                    return result("missing", "attack_kind_missing", trace)
                end
                if type(attack.kind) ~= "string" or not ARMS[attack.kind] then
                    return result("missing", "unknown_attack_kind", trace)
                end
                if attack.kind == "artillery" then
                    if attack.band == nil then
                        return result("missing", "attack_band_missing", trace)
                    end
                    if type(attack.band) ~= "string" or not BANDS[attack.band] then
                        return result("invalid", "unknown_attack_band", trace)
                    end
                    if attack.band == "medium" or attack.band == "long" then
                        spread = true
                    end
                end
            end
            if spread then
                rule, distribution = "17.1.1", "even"
                take, remaining = fill_evenly(units, input.losses)
            else
                rule, distribution = "17.1.1", "top_unit"
                take, remaining = fill_top_down(units, input.losses)
            end
        end
    end

    local losses_out = {}
    local applied = 0
    for index = 1, #units do
        local taken = take[index]
        if taken > 0 then
            applied = applied + taken
            local strength_after = units[index].strength - taken
            losses_out[#losses_out + 1] = {
                id = units[index].id,
                kind = units[index].kind,
                index = index,
                taken = taken,
                strength_before = units[index].strength,
                strength_after = strength_after,
                destroyed = strength_after == 0
            }
        end
    end
    local unallocated = input.losses - applied

    -- 17.1.4/17.3.1：整个堆叠检定。原因与修正交给 morale.lua 按事件去重后合并。
    local morale = {
        required = false,
        event = input.event,
        cause = input.cause,
        trigger_units = {},
        check_units = {},
        reasons = {}
    }
    for index = 1, #units do
        morale.check_units[index] = units[index].id
    end
    for _, entry in ipairs(losses_out) do
        local unit = units[entry.index]
        if not (unit.even_losses_only and entry.taken % 2 == 1) then
            morale.trigger_units[#morale.trigger_units + 1] = entry.id
        end
    end
    for _, entry in ipairs(losses_out) do
        local unit = units[entry.index]
        if MAJOR_LOSS_ECHELONS[unit.echelon] then
            local rules = {}
            if entry.taken * 2 >= entry.strength_before then
                rules[#rules + 1] = "17.3.4"
            end
            if entry.strength_after * 2 <= unit.base then
                rules[#rules + 1] = "17.3.3"
            end
            if #rules > 0 then
                morale.reasons[#morale.reasons + 1] = {
                    unit = entry.id,
                    source = "major_losses",
                    value = -6,
                    rules = rules
                }
            end
        end
    end
    if cause_spec.stack_morale and #morale.trigger_units > 0 then
        morale.required = true
    elseif not cause_spec.stack_morale then
        morale.reason = "cause_does_not_trigger_stack_check"
    elseif #losses_out == 0 then
        morale.reason = "no_casualties_applied"
    else
        morale.reason = "even_losses_exception_only"
    end

    trace.rule = rule
    trace.distribution = distribution
    trace.applied = applied
    trace.unallocated = unallocated
    trace.morale_required = morale.required

    if unallocated > 0 then
        return result("incomplete", "stack_strength_insufficient", trace, {
            rule = rule,
            distribution = distribution,
            applied = applied,
            unallocated = unallocated,
            losses = losses_out,
            morale = morale
        })
    end
    return result("ok", nil, trace, {
        rule = rule,
        distribution = distribution,
        applied = applied,
        unallocated = unallocated,
        losses = losses_out,
        morale = morale
    })
end

-- 17.2.1 步兵：印刷火力值在总体兵力降至一个兵力点之前不降低，降至最后一点时减半。
-- 17.2.3 炮兵：各项火力值按损失成比例降低。
-- 17.2.4 近战值：任何单位都按损失数量成比例降低（印刷近战值 × 剩余兵力 ÷ 初始兵力）。
-- 17.2.2 骑兵：每损失三个兵力点，散兵值与长矛加成降低一点，且绝不低于一点。
-- 分数保留，取整交给使用该值的条文；不适用的字段不返回，绝不用 0 顶替未知值。
function M.derive(unit)
    if type(unit) ~= "table" then
        return result("invalid", "unit_must_be_a_table")
    end
    local trace = { id = unit.id, kind = unit.kind }
    if unit.kind == nil then
        return result("missing", "unit_kind_missing", trace)
    end
    if type(unit.kind) ~= "string" or not ARMS[unit.kind] then
        return result("missing", "unit_kind_unknown", trace)
    end
    if unit.kind == "caisson" then
        return result("missing", "kind_not_covered_by_chapter_17", trace)
    end
    if unit.base == nil then
        return result("missing", "unit_base_missing", trace)
    end
    if not integer(unit.base) or unit.base <= 0 then
        return result("invalid", "unit_base_must_be_a_positive_integer", trace)
    end
    if unit.strength == nil then
        return result("missing", "unit_strength_missing", trace)
    end
    if not integer(unit.strength) or unit.strength < 0 then
        return result("invalid", "unit_strength_must_be_a_non_negative_integer", trace)
    end
    if unit.strength > unit.base then
        return result("invalid", "unit_strength_above_base", trace)
    end

    local fields = {
        id = unit.id,
        kind = unit.kind,
        base = unit.base,
        strength = unit.strength,
        losses = unit.base - unit.strength,
        destroyed = unit.strength == 0
    }
    if unit.strength == 0 then
        -- 17.3.5：损失等于起始兵力的单位被消灭；被消灭单位的火力与近战为 0 是条文结果，不是推断。
        fields.fire = 0
        fields.melee = 0
        trace.formula = "destroyed"
        return result("ok", nil, trace, fields)
    end

    if unit.melee == nil then
        return result("missing", "unit_melee_missing", trace)
    end
    if type(unit.melee) ~= "number" then
        return result("invalid", "unit_melee_must_be_a_number", trace)
    end
    fields.melee = unit.melee * unit.strength / unit.base

    if unit.kind == "infantry" then
        if unit.fire == nil then
            return result("missing", "unit_fire_missing", trace)
        end
        if type(unit.fire) ~= "number" then
            return result("invalid", "unit_fire_must_be_a_number", trace)
        end
        if unit.strength == 1 then
            fields.fire = unit.fire / 2
            trace.fire_formula = "half_at_last_strength_point"
        else
            fields.fire = unit.fire
            trace.fire_formula = "unchanged_until_last_strength_point"
        end
    elseif unit.kind == "artillery" then
        if unit.fire == nil then
            return result("missing", "unit_fire_missing", trace)
        end
        if type(unit.fire) ~= "number" then
            return result("invalid", "unit_fire_must_be_a_number", trace)
        end
        fields.fire = unit.fire * unit.strength / unit.base
        trace.fire_formula = "proportional_to_strength"
    elseif unit.kind == "cavalry" then
        local reduction = math.floor(fields.losses / 3)
        trace.reduction_per_three_losses = reduction
        if unit.skirmish == nil then
            trace.skirmish = "absent"
        elseif unit.skirmish == "-" then
            trace.skirmish = "not_capable"
        elseif type(unit.skirmish) ~= "number" then
            return result("invalid", "unit_skirmish_must_be_a_number_or_dash", trace)
        else
            fields.skirmish = math.max(1, unit.skirmish - reduction)
        end
        if unit.lance == nil then
            trace.lance = "absent"
        elseif unit.lance == "-" then
            trace.lance = "not_capable"
        elseif type(unit.lance) ~= "number" then
            return result("invalid", "unit_lance_must_be_a_number_or_dash", trace)
        else
            fields.lance = math.max(1, unit.lance - reduction)
        end
    end
    return result("ok", nil, trace, fields)
end

return M
