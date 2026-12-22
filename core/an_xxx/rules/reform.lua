-- 通规 7.5–7.6、20.2–20.3：重组节恢复、混合结果、骑兵休整、整理标记与回合时钟。
-- 20.1 检定委托给 morale.lua；19.7.2 重整方阵委托给 opportunity.reformedSquare。
local function make(deps)
    assert(type(deps) == "table", "dependencies required")
    local morale, casualty, moraleLevel, opportunity = deps.morale, deps.casualty, deps.morale_level, deps.opportunity
    assert(type(morale) == "table" and type(morale.newEvent) == "function"
        and type(morale.addReason) == "function" and type(morale.resolve) == "function", "morale module required")
    assert(type(casualty) == "table" and type(casualty.derive) == "function", "casualty module required")
    assert(type(moraleLevel) == "table" and type(moraleLevel.calculate) == "function", "morale_level module required")
    assert(type(opportunity) == "table" and type(opportunity.reformedSquare) == "function", "opportunity module required")

    local M = {}
    local function result(status, reason, fields)
        local out = { status = status, reason = reason }
        if fields then for k, v in pairs(fields) do out[k] = v end end
        return out
    end
    local function nonempty(v) return type(v) == "string" and v ~= "" end
    local function integer(v) return type(v) == "number" and v == math.floor(v) end
    local function nonnegative(v) return type(v) == "number" and v >= 0 and v == v and v < math.huge end

    local function levelModifier(levels, unit)
        if levels == nil then return nil end
        if type(levels) ~= "table" or type(levels.corps) ~= "table" then
            return nil, "current_morale_levels_invalid"
        end
        if not nonempty(unit.corps) or not nonempty(unit.side) then
            return nil, "unit_corps_or_side_missing_for_morale_level"
        end
        for _, entry in ipairs(levels.corps) do
            if entry.corps == unit.corps and entry.side == unit.side then
                if type(entry.morale_modifier) ~= "number" then return nil, "morale_level_modifier_missing" end
                return entry.morale_modifier
            end
        end
        return nil, "morale_level_for_corps_missing:" .. unit.corps
    end

    local function formationAfterRecovery(unit, generalOrderTerrain)
        if generalOrderTerrain then return unit.formation end
        if unit.arm == "infantry" then return "column" end
        if unit.arm == "cavalry" then return "line" end
        if unit.arm == "artillery" then return unit.formation end
        return nil
    end

    local function finishRecovery(checkpoint, decisions)
        local moraleResult = checkpoint.morale_result
        local updates, choices, routRequired = {}, {}, {}
        for _, entry in ipairs(checkpoint.rout_required or {}) do
            routRequired[#routRequired + 1] = entry
        end
        local byId = {}
        for _, unit in ipairs(checkpoint.stack) do byId[unit.id] = unit end
        local failed = {}
        for _, id in ipairs(moraleResult.failed or {}) do failed[id] = true end
        local passed = {}
        for _, id in ipairs(moraleResult.passed or {}) do passed[id] = true end

        for _, unit in ipairs(checkpoint.stack) do
            local entry
            for _, r in ipairs(moraleResult.results or {}) do if r.id == unit.id then entry = r break end end
            if entry then
                if passed[unit.id] then
                    local formation = formationAfterRecovery(unit, checkpoint.general_order_terrain)
                    if formation == nil then return result("missing", "recovery_unit_arm_missing", { unit = unit.id }) end
                    updates[#updates + 1] = {
                        id = unit.id, state = "good", formation = formation,
                        formation_changed = formation ~= unit.formation,
                        passive = true, triggers_opportunity = false
                    }
                elseif failed[unit.id] then
                    updates[#updates + 1] = {
                        id = unit.id, state = entry.next_state or unit.state,
                        failure = "morale_check_failed"
                    }
                end
            end
        end

        if moraleResult.mixed then
            for _, id in ipairs(moraleResult.displace or {}) do
                local unit = byId[id]
                local options = checkpoint.legal_destinations[id]
                if type(options) ~= "table" or #options == 0 then
                    return result("missing", "legal_displacement_destinations_missing", { unit = id })
                end
                if type(decisions) ~= "table" or type(decisions[id]) ~= "table" then
                    choices[#choices + 1] = { unit = id, prompt = "选择该未恢复单位的位移目的地", options = options }
                else
                    local decision = decisions[id]
                    if not nonempty(decision.hex) then return result("missing", "displacement_hex_missing", { unit = id }) end
                    local legal = false
                    for _, option in ipairs(options) do
                        local hex = type(option) == "table" and option.hex or option
                        if hex == decision.hex then legal = true break end
                    end
                    if not legal then return result("invalid", "illegal_displacement_destination", { unit = id, hex = decision.hex }) end
                    if type(decision.other_state_units) ~= "table" then
                        return result("missing", "destination_other_state_units_missing", { unit = id })
                    end
                    if not nonnegative(decision.distance_to_good_enemy) then
                        return result("missing", "destination_enemy_distance_missing", { unit = id })
                    end
                    local update
                    for _, u in ipairs(updates) do if u.id == id then update = u break end end
                    update.hex = decision.hex
                    update.displaced = true
                    -- 20.2.3：位移后 PGD 与其他状态单位同堆叠，或无法保持距良好状态敌军至少 15 格，必须溃退。
                    if #decision.other_state_units > 0 or decision.distance_to_good_enemy < 15 then
                        update.must_rout = true
                        update.rout_reason = #decision.other_state_units > 0 and "pgd_stacked_with_other_state_units" or "within_15_hexes_of_good_enemy"
                        routRequired[#routRequired + 1] = id
                    end
                end
            end
        end
        if #choices > 0 then
            return result("pending_choice", "mixed_recovery_requires_player_displacement", {
                event_id = checkpoint.event_id, choices = choices, checkpoint = checkpoint,
                updates = updates, rout_required = routRequired, mixed = true
            })
        end
        return result("ok", nil, {
            event_id = checkpoint.event_id, dice = moraleResult.dice,
            morale = moraleResult, updates = updates, rout_required = routRequired,
            mixed = moraleResult.mixed == true, rolls = 1
        })
    end

    -- 20.2：每个堆叠只掷一次有序双骰。只把可恢复的混乱/PGD 单位按原堆叠顺序交给 20.1。
    function M.recoverStack(spec)
        if type(spec) ~= "table" then return result("invalid", "input_must_be_a_table") end
        if not nonempty(spec.event_id) then return result("missing", "event_id_missing") end
        if type(spec.stack) ~= "table" or #spec.stack == 0 then return result("missing", "stack_missing") end
        local eligible, excluded, routRequired = {}, {}, {}
        for index, unit in ipairs(spec.stack) do
            if type(unit) ~= "table" or not nonempty(unit.id) then
                return result("invalid", "invalid_stack_unit", { index = index })
            end
            if unit.state ~= "good" and unit.state ~= "disorder" and unit.state ~= "pgd" then
                return result("invalid", "unknown_unit_state", { unit = unit.id, state = unit.state })
            end
            if unit.state == "disorder" then
                if type(unit.adjacent_to_enemy) ~= "boolean" then
                    return result("missing", "disorder_enemy_adjacency_missing", { unit = unit.id })
                elseif unit.adjacent_to_enemy then
                    excluded[#excluded + 1] = { unit = unit.id, reason = "disorder_adjacent_to_enemy" }
                else
                    eligible[#eligible + 1] = unit
                end
            elseif unit.state == "pgd" then
                if not nonnegative(unit.distance_to_good_enemy) then
                    return result("missing", "pgd_enemy_distance_missing", { unit = unit.id })
                end
                if unit.distance_to_good_enemy < 15 then
                    if type(unit.commander_stacked) ~= "boolean" or type(unit.adjacent_to_good_enemy) ~= "boolean" then
                        return result("missing", "pgd_commander_or_adjacency_missing", { unit = unit.id })
                    end
                    if not unit.commander_stacked then
                        routRequired[#routRequired + 1] = { unit = unit.id, reason = "pgd_within_15_hexes_without_commander" }
                    elseif unit.adjacent_to_good_enemy then
                        excluded[#excluded + 1] = { unit = unit.id, reason = "pgd_commander_stacked_but_adjacent_to_enemy" }
                    else
                        eligible[#eligible + 1] = unit
                    end
                else
                    eligible[#eligible + 1] = unit
                end
            end
        end
        if #eligible == 0 then
            return result("ok", nil, { event_id = spec.event_id, checked = false,
                excluded = excluded, rout_required = routRequired, updates = {} })
        end
        if spec.dice == nil then return result("missing", "dice_missing", { event_id = spec.event_id }) end
        local event = morale.newEvent({ id = spec.event_id, cause = "reorganization_recovery" })
        local moraleLevels = spec.current_morale_levels
        local stackForMorale = {}
        for _, unit in ipairs(eligible) do
            local item = { id = unit.id, morale = unit.morale, state = unit.state }
            local level, levelError = levelModifier(moraleLevels, unit)
            if levelError then return result("missing", levelError, { unit = unit.id }) end
            if level ~= nil and level ~= 0 then
                local added = morale.addReason(event, {
                    unit = unit.id, source = "morale_level:" .. tostring(unit.corps),
                    value = level, rules = { "20.3" }
                })
                if not added.ok then return result("invalid", added.reason, { unit = unit.id }) end
            end
            for _, reason in ipairs(unit.modifiers or {}) do
                local added = morale.addReason(event, {
                    unit = unit.id, source = reason.source, value = reason.value, rules = reason.rules
                })
                if not added.ok then return result("invalid", added.reason, { unit = unit.id }) end
            end
            stackForMorale[#stackForMorale + 1] = item
        end
        local checked = morale.resolve(event, { dice = spec.dice, stack = stackForMorale })
        if checked.status ~= "ok" then return result(checked.status, checked.reason, { event_id = spec.event_id, morale = checked }) end
        local legal = spec.legal_destinations or {}
        local checkpoint = {
            event_id = spec.event_id, morale_result = checked, stack = eligible,
            general_order_terrain = spec.general_order_terrain == true,
            legal_destinations = legal, excluded = excluded, rout_required = routRequired
        }
        local completed = finishRecovery(checkpoint, spec.displacements)
        completed.excluded = excluded
        completed.rout_required_before_check = routRequired
        return completed
    end

    -- 将恢复结果写入调用方局面；事件编号去重，先完整校验再一次性提交，避免部分落实。
    function M.applyRecovery(state, recovery)
        if type(state) ~= "table" or type(state.units) ~= "table" then
            return result("missing", "state_units_missing")
        end
        if type(recovery) ~= "table" or recovery.status ~= "ok" or not nonempty(recovery.event_id) then
            return result("invalid", "resolved_recovery_result_required")
        end
        state.applied_recovery_events = state.applied_recovery_events or {}
        if state.applied_recovery_events[recovery.event_id] then
            return result("already_applied", "recovery_event_already_applied", {
                event_id = recovery.event_id, applied = false
            })
        end
        local units = {}
        for index, unit in ipairs(state.units) do
            if type(unit) ~= "table" or not nonempty(unit.id) then
                return result("invalid", "invalid_state_unit", { index = index })
            end
            if units[unit.id] then return result("invalid", "duplicate_state_unit_id", { unit = unit.id }) end
            units[unit.id] = unit
        end
        for _, update in ipairs(recovery.updates or {}) do
            if not units[update.id] then return result("missing", "recovery_unit_not_in_state", { unit = update.id }) end
        end
        for _, required in ipairs(recovery.rout_required or {}) do
            local id = type(required) == "table" and required.unit or required
            if not units[id] then return result("missing", "rout_unit_not_in_state", { unit = id }) end
        end
        for _, update in ipairs(recovery.updates or {}) do
            local unit = units[update.id]
            if update.state ~= nil then unit.state = update.state end
            if update.formation ~= nil then unit.formation = update.formation end
            if update.hex ~= nil then unit.hex = update.hex end
            if update.must_rout then
                unit.must_rout = true
                unit.rout_reason = update.rout_reason
            end
        end
        for _, required in ipairs(recovery.rout_required or {}) do
            local id = type(required) == "table" and required.unit or required
            units[id].must_rout = true
            units[id].rout_reason = type(required) == "table" and required.reason or "reorganization_rout_required"
        end
        state.applied_recovery_events[recovery.event_id] = true
        return result("ok", nil, {
            event_id = recovery.event_id, applied = true,
            updated = #(recovery.updates or {}), rout_required = #(recovery.rout_required or {})
        })
    end

    -- 恢复混合检定的待决状态。只落实玩家指定的位移，不重掷、不重复改变已恢复单位。
    function M.resumeRecovery(checkpoint, decisions)
        if type(checkpoint) ~= "table" or type(checkpoint.morale_result) ~= "table" then
            return result("invalid", "recovery_checkpoint_required")
        end
        if type(decisions) ~= "table" then return result("missing", "player_displacements_missing") end
        return finishRecovery(checkpoint, decisions)
    end

    -- 19.15.3.2：一个回合内未移动（包括溃退移动）、未冲锋且未参与近战，视为休整并在重组节恢复就绪。
    -- 7.5.4：有冲锋标记的骑兵不恢复；疲劳/力竭骑兵才进入处理。
    function M.restoreCavalryReadiness(units)
        if type(units) ~= "table" then return result("missing", "cavalry_units_missing") end
        local updates, excluded = {}, {}
        for index, unit in ipairs(units) do
            if type(unit) ~= "table" or not nonempty(unit.id) then
                return result("invalid", "invalid_cavalry_entry", { index = index })
            end
            if unit.readiness ~= "tired" and unit.readiness ~= "exhausted" then
                excluded[#excluded + 1] = { unit = unit.id, reason = "not_tired_or_exhausted" }
            elseif type(unit.charge_marker) ~= "boolean" then
                return result("missing", "cavalry_charge_marker_status_missing", { unit = unit.id })
            elseif unit.charge_marker then
                excluded[#excluded + 1] = { unit = unit.id, reason = "charge_marker_present" }
            elseif unit.moved_this_turn == nil or unit.charged_this_turn == nil
                or unit.melee_this_turn == nil or unit.rout_moved_this_turn == nil then
                return result("missing", "cavalry_activity_history_missing", { unit = unit.id })
            elseif unit.moved_this_turn or unit.charged_this_turn or unit.melee_this_turn or unit.rout_moved_this_turn then
                excluded[#excluded + 1] = { unit = unit.id, reason = "not_resting_this_turn" }
            else
                updates[#updates + 1] = { id = unit.id, readiness = "ready", rule = "19.15.3.2" }
            end
        end
        return result("ok", nil, { updates = updates, excluded = excluded })
    end

    -- 7.5.9–7.5.10：回合收尾标记整理；只清理条文明确要求的状态，不触碰胜负。
    function M.cleanupMarkers(spec)
        if type(spec) ~= "table" then return result("invalid", "cleanup_spec_required") end
        local unitUpdates, commanderUpdates, marchUpdates = {}, {}, {}
        for index, unit in ipairs(spec.units or {}) do
            if not nonempty(unit.id) then return result("invalid", "unit_id_missing", { index = index }) end
            local update = { id = unit.id }
            if unit.charge_marker == true then update.charge_marker = false end
            if unit.prone_marker == true and unit.stood_up_in_maneuver == true then update.prone_marker = false end
            if unit.moved_this_turn ~= nil then update.moved_this_turn = false end
            if unit.charged_this_turn ~= nil then update.charged_this_turn = false end
            if unit.melee_this_turn ~= nil then update.melee_this_turn = false end
            if unit.rout_moved_this_turn ~= nil then update.rout_moved_this_turn = false end
            unitUpdates[#unitUpdates + 1] = update
        end
        for index, commander in ipairs(spec.commanders or {}) do
            if not nonempty(commander.id) then return result("invalid", "commander_id_missing", { index = index }) end
            if commander.moved_this_turn then commanderUpdates[#commanderUpdates + 1] = { id = commander.id, moved_this_turn = false } end
        end
        for index, march in ipairs(spec.rear_march or {}) do
            if not nonempty(march.id) then return result("invalid", "rear_march_id_missing", { index = index }) end
            if march.flipped == true then
                marchUpdates[#marchUpdates + 1] = {
                    id = march.id, remove_rear_march_marker = true,
                    flip_mu_marker = march.reached_destination == true
                }
            end
        end
        return result("ok", nil, {
            units = unitUpdates, commanders = commanderUpdates, rear_march = marchUpdates,
            rules = { "7.5.9", "7.5.10" }
        })
    end

    function M.reformedSquare(spec)
        return opportunity.reformedSquare(spec)
    end

    -- 整个重组节：先按旧的有效士气等级检定恢复，再在 :40 用重组前 PGD 快照计算下一小时等级。
    -- 这样本小时内由 PGD 恢复的营仍计入本次 :40 等级，符合 20.3.1。
    function M.runReorganization(spec)
        if type(spec) ~= "table" or type(spec.clock) ~= "table" then
            return result("missing", "clock_missing")
        end
        local clock = spec.clock
        if not integer(clock.hour) or clock.hour < 0 or not integer(clock.minute)
            or (clock.minute ~= 0 and clock.minute ~= 20 and clock.minute ~= 40)
            or not integer(clock.turn) or clock.turn < 1 then
            return result("invalid", "invalid_script_clock")
        end
        if clock.reorganization_done == true then
            return result("invalid", "reorganization_already_resolved_for_turn")
        end
        if type(spec.stacks) ~= "table" then return result("missing", "recovery_stacks_missing") end
        if type(spec.cavalry) ~= "table" then return result("missing", "cavalry_units_missing") end
        local recoveries, pending = {}, {}
        for _, stack in ipairs(spec.stacks) do
            local recovered = M.recoverStack({
                event_id = stack.event_id, dice = stack.dice, stack = stack.stack,
                general_order_terrain = stack.general_order_terrain,
                legal_destinations = stack.legal_destinations,
                displacements = stack.displacements,
                current_morale_levels = spec.current_morale_levels
            })
            if not nonempty(stack.id) then return result("missing", "recovery_stack_id_missing") end
            recoveries[#recoveries + 1] = { stack_id = stack.id, result = recovered }
            if recovered.status == "pending_choice" then
                pending[#pending + 1] = { stack_id = stack.id, choices = recovered.choices, checkpoint = recovered.checkpoint }
            elseif recovered.status ~= "ok" then
                return result(recovered.status, recovered.reason, { stack_id = stack.id, recoveries = recoveries })
            end
        end
        local levels
        if clock.minute == 40 then
            if type(spec.morale_level_input) ~= "table" then
                return result("missing", "forty_minute_morale_level_snapshot_missing")
            end
            levels = moraleLevel.calculate(spec.morale_level_input)
            if levels.status ~= "ok" then return result(levels.status, levels.reason, { morale_levels = levels }) end
        end
        local cavalry = M.restoreCavalryReadiness(spec.cavalry)
        if cavalry.status ~= "ok" then return cavalry end
        local cleanup = M.cleanupMarkers(spec.cleanup or { units = {}, commanders = {}, rear_march = {} })
        if cleanup.status ~= "ok" then return cleanup end
        return result(#pending > 0 and "pending_choice" or "ok",
            #pending > 0 and "mixed_recovery_requires_player_displacement" or nil, {
                clock = clock, clock_update = { hour = clock.hour, minute = clock.minute, turn = clock.turn, reorganization_done = true },
                reorganization_due = true, morale_level_due = clock.minute == 40,
                morale_levels = levels, recoveries = recoveries, pending = pending,
                cavalry_readiness = cavalry, cleanup = cleanup,
                phase_complete = #pending == 0, clock_advanced = false
            })
    end

    function M.resumeReorganization(checkpoint, decisions)
        if type(checkpoint) ~= "table" or type(checkpoint.pending) ~= "table" then
            return result("invalid", "reorganization_checkpoint_required")
        end
        local resolved = {}
        for _, pending in ipairs(checkpoint.pending) do
            local resumed = M.resumeRecovery(pending.checkpoint, decisions and decisions[pending.stack_id])
            resolved[#resolved + 1] = { stack_id = pending.stack_id, result = resumed }
            if resumed.status ~= "ok" then
                return result(resumed.status, resumed.reason, {
                    resolved = resolved, choices = resumed.choices, checkpoint = checkpoint
                })
            end
        end
        return result("ok", nil, {
            clock = checkpoint.clock,
            clock_update = { hour = checkpoint.clock.hour, minute = checkpoint.clock.minute, turn = checkpoint.clock.turn, reorganization_done = true },
            recoveries = checkpoint.recoveries,
            resumed = resolved, morale_levels = checkpoint.morale_levels,
            cavalry_readiness = checkpoint.cavalry_readiness, cleanup = checkpoint.cleanup,
            reorganization_due = true, morale_level_due = checkpoint.morale_level_due,
            phase_complete = true, clock_advanced = false
        })
    end

    -- 7.6：每回合 +20 分；最后回合只提示玩家进行胜负判定，不结束剧本、不指定胜方。
    function M.advanceClock(clock, completion)
        if type(clock) ~= "table" then return result("missing", "clock_missing") end
        if type(completion) ~= "table" or completion.all_segments_complete ~= true then
            return result("invalid", "all_segments_must_be_complete_before_clock_advance")
        end
        if not integer(clock.hour) or clock.hour < 0 or not integer(clock.minute)
            or (clock.minute ~= 0 and clock.minute ~= 20 and clock.minute ~= 40)
            or not integer(clock.turn) or clock.turn < 1 then
            return result("invalid", "invalid_script_clock")
        end
        local hour, minute = clock.hour, clock.minute + 20
        if minute >= 60 then hour, minute = hour + 1, 0 end
        local turn = clock.turn + 1
        local lastTurn = clock.last_turn
        local last = integer(lastTurn) and clock.turn >= lastTurn
        return result("ok", nil, {
            clock = { hour = hour, minute = minute, turn = turn, last_turn = lastTurn, reorganization_done = false },
            scenario_end_pending = last, scenario_ended = false, winner = nil,
            player_must_judge_victory = last
        })
    end

    return M
end

return { make = make }
