-- 通规 20.1 士气检定，以及 17.3.1/17.3.3/17.3.4 触发的修正合并。
-- 只接收数据（事件编号、逐单位修正来源、自上而下的堆叠、注入的有序双骰），不读取作品路径、剧本名
-- 或 TTS 对象。
--
-- 规则依据：
--   20.1     掷骰所得数字加上所有修正必须超过印刷士气值才算通过；平手即失败。
--   20.1.1   为整个堆叠掷骰一次；自上而下，上方单位通过则下一个单位骰点 +3（累计），
--            某单位失败则其下方所有单位一并失败；部分通过部分失败时按位移处理。
--   20.1.2   印刷士气值为 –、11、12、13 的单位是精英单位，永不适用负骰点修正；
--            士气值为 – 或与士气值 A 的将领堆叠时总是通过。
--   20.1.3   自然 11 总是失败；例外为没有士气值的单位，以及士气值 11 或 12 且正修正足以通过的单位。
--   20.1.4   检定失败通常陷入混乱；已混乱者变为 PGD。
--   20.1.6   同一战斗事件对同一单位只检定一次，该事件触发的所有修正合并。
-- 事件对象按事件编号登记来源；同一来源在同一事件内只生效一次，不同来源合并后只掷一次骰。
--
-- 返回 status：
--   ok               已检定
--   already_resolved 同一事件重复检定，返回先前结果，不重掷
--   missing          缺少必要数据，一律显式报缺，不当作 0 或「总是通过」
--   invalid          数据非法（类型、取值、越界）
local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then
        for key, value in pairs(fields) do out[key] = value end
    end
    return out
end

local function fail(reason)
    return { ok = false, reason = reason }
end

local function integer(value)
    return type(value) == "number" and value == math.floor(value)
end

-- 有序双骰与 36 格序号：值 11–66，十位与个位都在 1–6。与 engine/dice.lua 同一约定。
local function valid_die(value)
    if not integer(value) or value < 11 or value > 66 then return false end
    local tens, ones = math.floor(value / 10), value % 10
    return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
end

local function index_of(value)
    return (math.floor(value / 10) - 1) * 6 + (value % 10) - 1
end

local function value_of(index)
    return (math.floor(index / 6) + 1) * 10 + (index % 6) + 1
end

-- 印刷士气值印横杠：20.1.2 没有士气值，总是通过；数据层保留「-」原字，不补成 0。
local NO_VALUE = { ["-"] = true, ["~"] = true }
-- 20.1.2：–、11、12、13 是精英单位。
local ELITE_VALUES = { [11] = true, [12] = true, [13] = true }
-- 20.1.4：失败后的状态迁移。
local STATES = { good = true, disorder = true, pgd = true }
local NEXT_STATE = { good = "disorder", disorder = "pgd", pgd = "pgd" }

-- 20.1.6：一次战斗事件一个事件对象。id 用于日志、读档与去重，cause 用于记录。
function M.newEvent(spec)
    assert(type(spec) == "table", "event spec required")
    assert(type(spec.id) == "string" and spec.id ~= "", "event id required")
    return {
        id = spec.id,
        cause = spec.cause,
        reasons = {},
        resolved = nil
    }
end

-- 登记同一事件内的一个修正来源。
-- 同一单位同一来源只生效一次（重复登记只计数，不叠加）；不同来源正常合并。
function M.addReason(event, reason)
    assert(type(event) == "table" and type(event.reasons) == "table", "morale event required")
    if type(reason) ~= "table" then
        return fail("reason_must_be_a_table")
    end
    if event.resolved then
        return fail("event_already_resolved")
    end
    if type(reason.unit) ~= "string" or reason.unit == "" then
        return fail("reason_unit_required")
    end
    if type(reason.source) ~= "string" or reason.source == "" then
        return fail("reason_source_required")
    end
    if not integer(reason.value) then
        return fail("reason_value_must_be_an_integer")
    end
    local bucket = event.reasons[reason.unit]
    if not bucket then
        bucket = { list = {}, total = 0, duplicates = 0 }
        event.reasons[reason.unit] = bucket
    end
    for _, entry in ipairs(bucket.list) do
        if entry.source == reason.source then
            bucket.duplicates = bucket.duplicates + 1
            return {
                ok = true,
                duplicate = true,
                source = entry.source,
                value = entry.value,
                total = bucket.total,
                duplicates = bucket.duplicates
            }
        end
    end
    local entry = { source = reason.source, value = reason.value }
    if reason.rules ~= nil then
        entry.rules = reason.rules
    end
    bucket.list[#bucket.list + 1] = entry
    bucket.total = bucket.total + reason.value
    return {
        ok = true,
        duplicate = false,
        source = entry.source,
        value = entry.value,
        total = bucket.total,
        duplicates = bucket.duplicates
    }
end

-- 只读访问：某单位在本事件内合并后的修正明细。
function M.reasons(event, unitId)
    assert(type(event) == "table" and type(event.reasons) == "table", "morale event required")
    local bucket = event.reasons[unitId]
    if not bucket then
        return { list = {}, total = 0, duplicates = 0 }
    end
    local list = {}
    for index, entry in ipairs(bucket.list) do
        list[index] = entry
    end
    return { list = list, total = bucket.total, duplicates = bucket.duplicates }
end

-- input = {dice, stack}
--   dice  注入的有序双骰 11–66（本模块不掷骰，只按注入值计算）
--   stack 自上而下的单位，每个单位含 id、morale、可选 state（good/disorder/pgd）与 auto_pass
function M.resolve(event, input)
    if type(event) ~= "table" or type(event.id) ~= "string" then
        return result("invalid", "event_must_be_a_morale_event")
    end
    if event.resolved then
        return result("already_resolved", "event_already_resolved",
            { event = event.id }, { result = event.resolved })
    end
    if type(input) ~= "table" then
        return result("invalid", "input_must_be_a_table", { event = event.id })
    end
    local trace = { event = event.id, cause = event.cause, dice = input.dice }
    if input.dice == nil then
        return result("missing", "dice_missing", trace)
    end
    if not valid_die(input.dice) then
        return result("invalid", "dice_must_be_an_ordered_2d6_value", trace)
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
        if unit.morale == nil then
            return result("missing", "morale_value_missing", trace)
        end
        local morale_value = unit.morale
        local no_value = false
        if type(morale_value) == "string" then
            if not NO_VALUE[morale_value] then
                return result("invalid", "morale_value_must_be_an_ordered_2d6_value_or_dash", trace)
            end
            no_value = true
        elseif not valid_die(morale_value) then
            return result("invalid", "morale_value_must_be_an_ordered_2d6_value_or_dash", trace)
        end
        if unit.state ~= nil and not STATES[unit.state] then
            return result("invalid", "unknown_morale_state", trace)
        end
        units[index] = {
            id = unit.id,
            morale = morale_value,
            no_value = no_value,
            auto_pass = unit.auto_pass == true,
            state = unit.state
        }
    end
    trace.unit_index = nil
    trace.unit_id = nil
    trace.stack = {}
    for index = 1, #units do
        trace.stack[index] = units[index].id
    end

    local results = {}
    local chain = 0
    local blocked = false
    for index = 1, #units do
        local unit = units[index]
        local entry = { id = unit.id, index = index, morale = unit.morale, state = unit.state }
        if blocked then
            -- 20.1.1：上方单位失败后，其下方所有单位一并失败。
            entry.outcome = "fail"
            entry.chain = "stack_failure_above"
        elseif unit.no_value or unit.auto_pass then
            entry.outcome = "pass"
            entry.auto = unit.no_value and "no_morale_value" or "auto_pass"
            if input.dice == 11 then
                entry.natural_11 = true
                entry.natural_11_exception = unit.no_value and "no_morale_value" or "auto_pass"
            end
        else
            local bucket = event.reasons[unit.id]
            local sources = bucket and bucket.list or {}
            local total = chain
            entry.modifiers = {}
            for _, item in ipairs(sources) do
                entry.modifiers[#entry.modifiers + 1] = item
                if not (ELITE_VALUES[unit.morale] and item.value < 0) then
                    total = total + item.value
                end
            end
            if chain ~= 0 then
                entry.modifiers[#entry.modifiers + 1] = { source = "stack_chain", value = chain }
            end
            entry.total_modifier = total
            local shifted = index_of(input.dice) + total
            local clamped = shifted
            local out_of_range = false
            if clamped < 0 then
                clamped = 0
                out_of_range = true
            elseif clamped > 35 then
                clamped = 35
                out_of_range = true
            end
            entry.roll = {
                raw = input.dice,
                index = index_of(input.dice),
                modifier = total,
                shifted_index = shifted,
                out_of_range = out_of_range,
                value = value_of(clamped)
            }
            -- 20.1：比较修正后的骰点是否超过印刷士气值；clamped 只用于显示，不能用它比较，
            -- 否则印刷士气 66 遇到正修正时会把「超过 66」误判为平手失败。
            local pass = shifted > index_of(unit.morale)
            if input.dice == 11 then
                entry.natural_11 = true
                if (unit.morale == 11 or unit.morale == 12) and pass then
                    -- 20.1.3 例外 2：士气 11 或 12，且正修正使其掷出 11 也能通过。
                    entry.natural_11_exception = "morale_11_or_12_with_positive_modifiers"
                else
                    pass = false
                end
            end
            entry.outcome = pass and "pass" or "fail"
        end
        if entry.outcome == "fail" then
            blocked = true
        else
            -- 20.1.1：本层通过（含自动通过）后，下一个单位骰点 +3，逐层累计。
            chain = chain + 3
        end
        results[#results + 1] = entry
    end

    local passed, failed = {}, {}
    for _, entry in ipairs(results) do
        if entry.outcome == "pass" then
            passed[#passed + 1] = entry.id
        else
            failed[#failed + 1] = entry.id
            local unit = units[entry.index]
            if unit.state ~= nil then
                entry.next_state = NEXT_STATE[unit.state]
            else
                -- 状态未知时不假设为良好秩序，只报出结果。
                entry.state_unknown = true
            end
        end
    end
    local mixed = #passed > 0 and #failed > 0
    local displace = {}
    if mixed then
        -- 20.1.1：部分通过、部分失败时按位移处理，具体位置交给位移模块。
        for _, id in ipairs(failed) do
            displace[#displace + 1] = id
        end
    end

    local outcome_result = result("ok", nil, trace, {
        event = event.id,
        cause = event.cause,
        dice = input.dice,
        rolls = 1,
        results = results,
        passed = passed,
        failed = failed,
        mixed = mixed,
        displace = displace
    })
    event.resolved = outcome_result
    return outcome_result
end

return M
