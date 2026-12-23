-- 通规 8.2 将领伤亡。只接收原始骰点（自然双骰，保留未修正值）、将领列表、
-- 注入的随机选择结果、玩家选择、将领数据与将领伤亡表；缺表、缺将领数据一律显式报缺。
-- 依赖 morale.lua：致命伤把同一事件内的士气修正交给 morale.addReason，不自行掷骰。
--
-- 规则依据：
--   8.2    近战自然 64/65/66 且目标格有将领与单位同堆叠；火力自然 65/66 且目标格有将领与单位同堆叠；
--          近战自然 11/12 且有将领与突击单位同堆叠 → 可能发生将领伤亡，掷 1 骰查表。
--   8.2.1  一格多名将领时随机选择（本模块只接受注入的选择结果，不自行生成随机数）。
--   8.2.2  致命伤：该格所有单位立即士气检定，减去该将领的士气加成；负士气加成的将领视为 0。
--          修正交给同一士气事件（20.1.6），同一来源只生效一次。
--   8.2.3  受伤将领从地图移除并放时间轨；增援行动签激活且期限届满时在友方补给站格返回。
--   8.2.4  替代将领由玩家决定，不自动指派。
--   8.2.6  伤亡将领的 MU 标记与杯中重复签移除；相关 CP 丧失/负伤后按归队回合恢复。
return function(morale)
assert(type(morale) == "table", "morale dependency required")
local M = {}

local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[deepcopy(k)] = deepcopy(val) end
    return out
end

local function nonEmpty(v)
    return type(v) == "string" and v ~= ""
end

local function integer(v)
    return type(v) == "number" and v == math.floor(v)
end

local function result(status, reason, fields)
    local out = { ok = status == "ok", status = status, reason = reason }
    if fields then for k, v in pairs(fields) do out[k] = v end end
    return out
end

local function missing(reason, fields)
    return result("missing", reason, fields)
end

local function invalid(reason, fields)
    return result("invalid", reason, fields)
end

local function parseNatural(value)
    if not integer(value) or value < 11 or value > 66 then return nil end
    local tens, ones = math.floor(value / 10), value % 10
    if tens < 1 or tens > 6 or ones < 1 or ones > 6 then return nil end
    return { value = value, tens = tens, ones = ones, sum = tens + ones }
end

M.TRIGGER_NATURAL = {
    melee_target = { [64] = true, [65] = true, [66] = true },
    fire_target = { [65] = true, [66] = true },
    melee_assault = { [11] = true, [12] = true }
}

-- 触发判定：只读自然双骰，绝不使用修正后的骰点。
-- spec = {
--   event = "melee" | "fire" (必填),
--   natural_dice = 11..66 的有序双骰（必填）,
--   modified_dice = 可选，仅记录用于日志，不参与判定,
--   target_hex_leaders = { {id=, stacked_with_unit=true, ...}, ... } (近战 64-66 / 火力 65-66 时需要),
--   assault_leaders = { {id=, stacked_with_unit=true, ...}, ... } (近战 11-12 时需要)
-- }
function M.triggerCheck(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.event ~= "melee" and spec.event ~= "fire" then return invalid("event_must_be_melee_or_fire") end
    if spec.natural_dice == nil then return missing("natural_dice_missing") end
    local nat = parseNatural(spec.natural_dice)
    if not nat then return invalid("natural_dice_must_be_ordered_2d6") end
    local trace = {
        rule = "8.2", event = spec.event, natural_dice = nat.value,
        natural_sum = nat.sum, modified_dice = spec.modified_dice,
        used_raw_natural = true
    }
    local branch, leadersKey, source
    if spec.event == "fire" and M.TRIGGER_NATURAL.fire_target[nat.value] then
        branch, leadersKey, source = "target_hex_65_66", "target_hex_leaders", "target_hex"
    elseif spec.event == "melee" and M.TRIGGER_NATURAL.melee_target[nat.value] then
        branch, leadersKey, source = "melee_target_64_66", "target_hex_leaders", "target_hex"
    elseif spec.event == "melee" and M.TRIGGER_NATURAL.melee_assault[nat.value] then
        branch, leadersKey, source = "melee_assault_11_12", "assault_leaders", "assaulting_stack"
    end
    trace.branch = branch
    if not branch then
        return result("ok", nil, {
            triggered = false, eligible_leaders = {}, natural_dice = nat.value,
            raw_sum = nat.sum, trace = trace
        })
    end
    local leaders = spec[leadersKey]
    if type(leaders) ~= "table" then
        return missing("leaders_missing", { trace = trace, leaders_key = leadersKey })
    end
    local eligible = {}
    for _, leader in ipairs(leaders) do
        if type(leader) ~= "table" or not nonEmpty(leader.id) then
            return missing("leader_id_missing", { trace = trace })
        end
        if leader.stacked_with_unit == nil then
            return missing("leader_stacking_missing", { trace = trace, leader = leader.id })
        end
        if leader.stacked_with_unit == true then
            eligible[#eligible + 1] = deepcopy(leader)
        end
    end
    return result("ok", nil, {
        triggered = true, source = source, branch = branch,
        eligible_leaders = eligible, natural_dice = nat.value,
        raw_sum = nat.sum, candidates_count = #eligible,
        trace = trace
    })
end

-- 8.2.1 随机选择：只接受注入的选择结果（索引 1..#leaders 或 leader_id）。
function M.selectLeader(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if type(spec.leaders) ~= "table" or #spec.leaders == 0 then return missing("eligible_leaders_missing") end
    local selection = spec.selection or {}
    if selection.leader_id ~= nil then
        for i, leader in ipairs(spec.leaders) do
            if leader.id == selection.leader_id then
                return result("ok", nil, { leader = deepcopy(leader), index = i, selected_by = "injected" })
            end
        end
        return invalid("selected_leader_not_in_list")
    end
    local index = selection.index
    if index == nil and type(selection) == "number" then index = selection end
    if index == nil then
        if #spec.leaders == 1 then
            return result("ok", nil, { leader = deepcopy(spec.leaders[1]), index = 1, selected_by = "only_candidate" })
        end
        return missing("leader_selection_required")
    end
    if not integer(index) or index < 1 or index > #spec.leaders then
        return invalid("leader_selection_out_of_range")
    end
    return result("ok", nil, { leader = deepcopy(spec.leaders[index]), index = index, selected_by = "injected" })
end

local function tableRows(tableData)
    if type(tableData) ~= "table" then return nil end
    if type(tableData.rows) == "table" then return tableData.rows end
    -- 也接受 { [1] = {dice=..., result=...}, ... } 的简化合成表。
    local rows = {}
    local numeric = false
    for k, v in pairs(tableData) do
        if integer(k) and type(v) == "table" then
            rows[k] = v
            numeric = true
        end
    end
    if numeric then return rows end
    return nil
end

local function parseRowOutcome(row, nat)
    local text = type(row.result) == "string" and row.result or ""
    local out = { text = text, fatal = false, effect = nil, duration = nil, severity = nil }
    local structured = row.outcome or row.effect
    if type(row.fatal) == "boolean" then out.fatal = row.fatal end
    if type(structured) == "table" then
        out.fatal = structured.fatal == true
        out.effect = structured.effect or structured.kind
        out.severity = structured.severity
        out.duration = deepcopy(structured.duration)
    elseif type(structured) == "string" then
        out.effect = structured
        if structured == "fatal" or structured == "fatal_head" or structured == "fatal_body" then out.fatal = true end
        if structured == "none" then out.effect = "none" end
    end
    if text ~= "" then
        if string.find(text, "致命", 1, true) then
            out.fatal = true
            out.severity = "fatal"
            if not out.effect or out.effect == "none" then
                if string.find(text, "头部", 1, true) then out.effect = "fatal_head"
                elseif string.find(text, "身躯", 1, true) then out.effect = "fatal_body"
                else out.effect = "fatal" end
            end
        elseif string.find(text, "无影响", 1, true) then
            out.fatal = false
            out.effect = "none"
            out.severity = "none"
        else
            if not out.effect then
                if string.find(text, "腿部", 1, true) then out.effect = "leg"
                elseif string.find(text, "手臂", 1, true) then out.effect = "arm"
                elseif string.find(text, "击晕", 1, true) then out.effect = "stunned"
                else out.effect = "injury" end
            end
            if not out.severity then out.severity = "wounded" end
        end
    end
    if out.fatal then
        out.severity = "fatal"
        out.duration = nil
        if not out.effect then out.effect = "fatal" end
        return out
    end
    if out.effect == "none" then
        out.severity = "none"
        return out
    end
    -- 伤势期限：结构化字段优先，其次解析明文；含「两骰加总」时取触发战斗的原始双骰点数之和。
    local duration = out.duration or row.duration
    if type(duration) == "table" then
        local unit = duration.unit or (text:find("回合", 1, true) and "turns" or "hours")
        if duration.mode == "dice_sum" or duration.mode == "two_dice_sum" then
            if not nat then return nil, "raw_dice_missing" end
            out.duration = { unit = unit, value = nat.sum, mode = "dice_sum" }
        elseif duration.value ~= nil then
            if not integer(duration.value) or duration.value < 0 then return nil, "injury_duration_invalid" end
            out.duration = { unit = unit, value = duration.value, mode = "explicit" }
        elseif text:find("两骰加总", 1, true) then
            if not nat then return nil, "raw_dice_missing" end
            out.duration = { unit = unit, value = nat.sum, mode = "dice_sum" }
        else
            return nil, "injury_duration_missing"
        end
    elseif text:find("两骰加总", 1, true) then
        if not nat then return nil, "raw_dice_missing" end
        local unit = text:find("回合", 1, true) and "turns" or "hours"
        out.duration = { unit = unit, value = nat.sum, mode = "dice_sum" }
    else
        local n, unitText = string.match(text, "(%d+)%s*([^%s,;，；()]+)")
        if not n and text:find("小时", 1, true) then
            local v = string.match(text, "([%d一二三四五六七八九十]+)%s*小时")
            if v == "一" then n = 1 end
            if tonumber(v) then n = tonumber(v) end
        end
        if n then
            local unit = text:find("回合", 1, true) and "turns" or "hours"
            out.duration = { unit = unit, value = tonumber(n), mode = "explicit" }
        elseif text:find("小时", 1, true) or text:find("回合", 1, true) then
            -- 表文只写「一般/期限」而无数字时不能猜成 1，显式报缺。
            return nil, "injury_duration_missing"
        end
    end
    out.severity = out.severity or "wounded"
    return out
end

-- 单骰查表：tableData 缺/行缺一律显式报缺；不内置任何表值。
-- spec = { table|casualty_table, die, raw_dice|natural_dice? }
function M.lookupCasualty(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local tableData = spec.table or spec.casualty_table
    if type(tableData) ~= "table" then return missing("leader_casualty_table_missing") end
    local rows = tableRows(tableData)
    if not rows or #rows == 0 then return missing("leader_casualty_rows_missing") end
    if spec.die == nil then return missing("leader_casualty_die_missing") end
    if not integer(spec.die) or spec.die < 1 or spec.die > 6 then return invalid("die_must_be_d6") end
    local row = nil
    for _, r in ipairs(rows) do
        if tonumber(r.dice) == spec.die or tonumber(r.roll) == spec.die then row = r; break end
    end
    if not row then return missing("leader_casualty_row_missing", { die = spec.die }) end
    local raw = spec.raw_dice or spec.natural_dice
    local nat = nil
    if raw ~= nil then
        nat = parseNatural(raw)
        if not nat then return invalid("raw_dice_must_be_ordered_2d6") end
    end
    local outcome, err = parseRowOutcome(row, nat)
    if not outcome then return missing(err, { die = spec.die, row = deepcopy(row) }) end
    outcome.die = spec.die
    outcome.raw_dice = raw
    outcome.raw_sum = nat and nat.sum or nil
    return result("ok", nil, { die = spec.die, row = deepcopy(row), outcome = outcome })
end

local function outputState(outcome)
    if outcome.effect == "stunned" then return "stunned" end
    return "wounded"
end

local function fatalReason(event, unitId, leader, value)
    local reason = {
        unit = unitId, source = "leader_fatal", value = value,
        rules = { "8.2.2", "20.1.6" }, cause = "leader_fatal", leader = leader.id
    }
    local added = morale.addReason(event, reason)
    if not added.ok then
        -- 事件已结算后不能再补原因：显式返回失败而不是静默合并。
        return { ok = false, reason = added.reason }
    end
    return { ok = true, duplicate = added.duplicate == true, reason = reason, total = added.total }
end

-- 8.2 完整结算。支持把普通战斗伤亡与致命伤合并到同一个 morale_event（20.1.6 只掷一次）。
-- spec = {
--   event_id, cause?, event="melee"|"fire", natural_dice, modified_dice?,
--   target_hex_leaders / assault_leaders / leaders? (triggerCheck 形态),
--   selection?, table, die, raw_dice? (默认 natural_dice),
--   leader_morale_bonus? / 将领对象里的 morale_bonus,
--   stacked_units = {"unit1", ...}, -- 致命伤时需要；与将领同格的单位
--   morale_event = 可选，已有士气事件（合并普通伤亡与将领致命伤）,
--   replacement?, return_hex?, friendly_supply_hexes?, current_time?, minutes_per_turn?
-- }
function M.resolve(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    -- 兼容把将领列表直接放进 spec.leaders 且用 source 指定的调用。
    local triggerSpec = deepcopy(spec)
    if spec.leaders ~= nil then
        if spec.assaulting then triggerSpec.assault_leaders = spec.leaders
        else triggerSpec.target_hex_leaders = spec.leaders end
    end
    local trig = M.triggerCheck(triggerSpec)
    if trig.status ~= "ok" then return trig end
    if not trig.triggered then
        return result("ok", nil, {
            triggered = false, casualty = false, natural_dice = trig.natural_dice,
            raw_sum = trig.raw_sum, trace = trig.trace
        })
    end
    if #trig.eligible_leaders == 0 then
        return result("ok", nil, {
            triggered = false, casualty = false, reason = "no_eligible_leader_with_unit",
            natural_dice = trig.natural_dice, raw_sum = trig.raw_sum, trace = trig.trace
        })
    end
    local selected = M.selectLeader({ leaders = trig.eligible_leaders, selection = spec.selection })
    if selected.status ~= "ok" then return selected end
    local leader = selected.leader
    local tableData = spec.table or spec.casualty_table
    local lookup = M.lookupCasualty({
        table = tableData, die = spec.die,
        raw_dice = spec.raw_dice or spec.natural_dice
    })
    if lookup.status ~= "ok" then
        return result(lookup.status, lookup.reason, {
            leader = leader, trace = trig.trace, die = spec.die
        })
    end
    local outcome = lookup.outcome
    local base = {
        triggered = true, casualty = true, natural_dice = trig.natural_dice,
        raw_sum = trig.raw_sum, trace = trig.trace, source = trig.source,
        leader = deepcopy(leader), selected_index = selected.index,
        die = spec.die, table_outcome = deepcopy(outcome),
        affects = outcome.effect, severity = outcome.severity,
        duration = deepcopy(outcome.duration),
        injured_at = deepcopy(spec.injured_at or spec.current_time),
        removed = outcome.fatal or (outcome.severity ~= nil and outcome.severity ~= "none"),
        requires_player_choice = {},
        replacement = spec.replacement,
        return_hex = spec.return_hex
    }
    -- 8.2.6：任何成为伤亡（含负伤/击晕）的将领，移除其 MU 标记与杯中重复签。
    if base.removed then
        base.mu_removed = deepcopy(leader.mu_ids or {})
        base.chits_removed = deepcopy(leader.chit_ids or {})
        base.cp_lost = leader.cp or 0
        base.cp_regain = leader.cp ~= nil and leader.cp > 0 and {
            amount = leader.cp,
            when = outcome.fatal and "not_automatically" or "next_turn_after_return",
            note = "8.2.6.1"
        } or nil
    end
    if outcome.fatal then
        local bonus = spec.leader_morale_bonus
        if bonus == nil then bonus = leader.morale_bonus end
        if type(bonus) ~= "number" then
            return missing("leader_morale_bonus_missing", {
                leader = leader, trace = trig.trace, table_outcome = outcome
            })
        end
        local modifier = bonus > 0 and -bonus or 0 -- 8.2.2 例外：负加成视为 0。
        local stacked = spec.stacked_units
        if type(stacked) ~= "table" then
            return missing("stacked_units_missing", {
                leader = leader, trace = trig.trace, table_outcome = outcome
            })
        end
        local event = spec.morale_event
        if event == nil then
            local eventId = spec.morale_event_id or (tostring(spec.event_id or "leader_event") .. ":leader_fatal")
            event = morale.newEvent({ id = eventId, cause = "leader_fatal" })
        elseif type(event) ~= "table" or type(event.reasons) ~= "table" then
            return invalid("morale_event_must_be_a_morale_event")
        end
        if event.resolved then
            return invalid("morale_event_already_resolved", { leader = leader, trace = trig.trace })
        end
        base.morale_event = event
        base.morale_event_id = event.id
        base.morale_modifier = modifier
        base.leader_morale_bonus = bonus
        base.morale_reasons = {}
        base.morale_duplicates = 0
        for _, unitId in ipairs(stacked) do
            local applied = fatalReason(event, unitId, leader, modifier)
            if not applied.ok then
                return result("invalid", applied.reason, { leader = leader, trace = trig.trace })
            end
            if applied.duplicate then
                base.morale_duplicates = base.morale_duplicates + 1
            else
                base.morale_reasons[#base.morale_reasons + 1] = deepcopy(applied.reason)
            end
        end
        base.leader_state = "fatal"
        base.replacement_required = true
        base.requires_player_choice[#base.requires_player_choice + 1] = "replacement"
        base.return_hex_required = false
    elseif outcome.effect == "none" then
        base.removed = false
        base.leader_state = "unaffected"
    else
        -- 8.2.3：负伤/击晕从地图移除，放时间轨；返回位置由玩家选择，不自动放置。
        base.leader_state = outputState(outcome)
        base.return_hex_required = true
        base.requires_player_choice[#base.requires_player_choice + 1] = "return_hex"
        -- 玩家可在现在就给出替代者；不给则留给后续决策，不自动指派。
        if spec.replacement == nil then
            base.requires_player_choice[#base.requires_player_choice + 1] = "replacement"
            base.replacement_required = true
        end
        if spec.return_hex ~= nil then
            local valid = M.validateReturnHex({
                return_hex = spec.return_hex,
                friendly_supply_hexes = spec.friendly_supply_hexes
            })
            if not valid.ok then return valid end
        end
    end
    return result("ok", nil, base)
end

-- 玩家选择返回位置：必须是友方补给站格（8.2.3），不自动选格。
function M.validateReturnHex(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if not nonEmpty(spec.return_hex) then
        return result("ok", nil, { pending_choice = "return_hex", requires_player_choice = true })
    end
    if type(spec.friendly_supply_hexes) ~= "table" then
        return missing("friendly_supply_hexes_missing")
    end
    for _, hex in ipairs(spec.friendly_supply_hexes) do
        if hex == spec.return_hex then
            return result("ok", nil, { return_hex = spec.return_hex, valid = true })
        end
    end
    return invalid("return_hex_not_friendly_supply")
end

-- 8.2.3 恢复期限判定：按时间轨从受伤时点起算，到期且增援行动签激活才可在友方补给站格返回。
-- spec = { duration = {unit="hours"|"turns", value=n}, current_time = {turn=, hour=, minute=},
--          injured_at = {turn=, hour=, minute=} 或 elapsed_minutes = n,
--          minutes_per_turn?, reinforcement_chit_activated?, friendly_supply_hexes?, return_hex? }
local function clockMinutes(t)
    if type(t) ~= "table" then return nil, "clock_missing" end
    if t.hour == nil and t.minute == nil then return nil, nil end
    if not integer(t.hour) or not integer(t.minute)
        or t.hour < 0 or t.hour > 23 or t.minute < 0 or t.minute > 59 then
        return nil, "clock_invalid"
    end
    return t.hour * 60 + t.minute, nil
end
function M.recoveryCheck(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local duration = spec.duration
    if type(duration) ~= "table" or not integer(duration.value) or duration.value < 0 then
        return missing("duration_missing")
    end
    if duration.unit ~= "turns" and duration.unit ~= "hours" then
        return invalid("unknown_duration_unit")
    end
    local ct = spec.current_time
    if type(ct) ~= "table" or not integer(ct.turn) then return missing("current_time_missing") end
    local injuredAt = spec.injured_at
    if injuredAt ~= nil and (type(injuredAt) ~= "table"
        or (injuredAt.turn ~= nil and not integer(injuredAt.turn))) then
        return invalid("injured_at_invalid")
    end
    local minutesPerTurn = integer(spec.minutes_per_turn) and spec.minutes_per_turn > 0
        and spec.minutes_per_turn or nil
    local deadlineMinutes, elapsedMinutes, elapsedTurns, due = nil, nil, nil, nil

    if spec.elapsed_minutes ~= nil then
        elapsedMinutes = spec.elapsed_minutes
        if not integer(elapsedMinutes) or elapsedMinutes < 0 then
            return invalid("elapsed_minutes_invalid")
        end
        if duration.unit == "turns" then
            if not minutesPerTurn then return missing("minutes_per_turn_missing") end
            deadlineMinutes = duration.value * minutesPerTurn
            elapsedTurns = math.floor(elapsedMinutes / minutesPerTurn)
            due = elapsedMinutes >= deadlineMinutes
        else
            deadlineMinutes = duration.value * 60
            due = elapsedMinutes >= deadlineMinutes
        end
    else
        if injuredAt == nil or (injuredAt.turn == nil and injuredAt.hour == nil and injuredAt.minute == nil) then
            return missing("injured_at_or_elapsed_missing")
        end
        if injuredAt.turn ~= nil and injuredAt.turn > ct.turn then
            return invalid("recovery_time_before_injury")
        end
        if duration.unit == "turns" then
            if injuredAt.turn == nil then return missing("injured_at_turn_missing") end
            elapsedTurns = ct.turn - injuredAt.turn
            if elapsedTurns < 0 then return invalid("recovery_time_before_injury") end
            due = elapsedTurns >= duration.value
            if minutesPerTurn then
                deadlineMinutes = duration.value * minutesPerTurn
                elapsedMinutes = elapsedTurns * minutesPerTurn
            end
        else
            local cmin, cerr = clockMinutes(ct)
            if cerr then return invalid(cerr) end
            local imin, ierr = clockMinutes(injuredAt)
            if ierr then return invalid(ierr) end
            if cmin ~= nil and imin ~= nil then
                elapsedMinutes = cmin - imin
                if elapsedMinutes < 0 then
                    -- 跨过午夜：按经过的整日补齐；有 minutes_per_turn 时用回合差判断跨了几天。
                    local addDays = 1
                    if minutesPerTurn and injuredAt.turn ~= nil and ct.turn > injuredAt.turn then
                        local turnsPerDay = 1440 / minutesPerTurn
                        if turnsPerDay == math.floor(turnsPerDay) then
                            addDays = math.ceil((ct.turn - injuredAt.turn) / turnsPerDay)
                        end
                    end
                    elapsedMinutes = elapsedMinutes + addDays * 1440
                end
            elseif minutesPerTurn and injuredAt.turn ~= nil then
                elapsedTurns = ct.turn - injuredAt.turn
                elapsedMinutes = elapsedTurns * minutesPerTurn
            else
                return missing("injured_at_clock_missing")
            end
            if elapsedMinutes < 0 then return invalid("recovery_time_before_injury") end
            deadlineMinutes = duration.value * 60
            due = elapsedMinutes >= deadlineMinutes
        end
    end

    local activated = spec.reinforcement_chit_activated == true
    local base = {
        due = due, activated = activated, can_return = due and activated,
        deadline_minutes = deadlineMinutes, elapsed_minutes = elapsedMinutes,
        elapsed_turns = elapsedTurns, injured_at = deepcopy(injuredAt),
        requires_player_placement = true
    }
    if not base.can_return then
        base.waiting_for = (not due) and "recovery_deadline" or "reinforcement_chit"
        return result("ok", nil, base)
    end
    if spec.return_hex == nil then
        base.pending_choice = "return_hex"
        base.requires_player_choice = true
        return result("ok", nil, base)
    end
    local v = M.validateReturnHex(spec)
    if not v.ok then return v end
    base.return_hex = spec.return_hex
    base.returned = true
    return result("ok", nil, base)
end

return M
end
