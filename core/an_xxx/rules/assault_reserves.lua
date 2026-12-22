-- 通规 16.8：预备队资格、玩家选择、投入检定与实际移动的严格适配器。
-- 地图几何/路径成本由地图层计算；本模块校验规则约束，并要求 move 回调实际执行移动与机会反应。
local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then for key, value in pairs(fields) do out[key] = value end end
    return out
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = copy(item) end
    return out
end

local function validCandidate(candidate)
    if type(candidate) ~= "table" then return false, "candidate_must_be_a_table" end
    if type(candidate.id) ~= "string" or candidate.id == "" then return false, "candidate_id_missing" end
    if candidate.kind ~= "infantry" then return false, "reserve_must_be_infantry" end
    if candidate.formation ~= "line" and candidate.formation ~= "column" then
        return false, "reserve_formation_not_line_or_column"
    end
    if candidate.in_enemy_influence ~= false then return false, "reserve_in_enemy_influence" end
    if candidate.in_commitment_zone ~= true then return false, "outside_commitment_zone" end
    if type(candidate.printed_mp) ~= "number" or candidate.printed_mp <= 0 then
        return false, "printed_mp_missing_or_invalid"
    end
    if type(candidate.path_cost) ~= "number" or candidate.path_cost < 0 then
        return false, "path_cost_missing_or_invalid"
    end
    if candidate.path_cost > candidate.printed_mp / 2 then return false, "path_exceeds_half_mp" end
    if type(candidate.path) ~= "table" or #candidate.path == 0 then return false, "valid_path_missing" end
    for index, step in ipairs(candidate.path) do
        if type(step) ~= "table" or type(step.hex) ~= "string" or step.hex == "" then
            return false, "path_step_invalid_" .. index
        end
        if step.enemy_occupied == true then return false, "path_blocked_by_enemy_" .. index end
        if step.generic_formation_terrain == true then
            return false, "path_enters_general_formation_terrain_" .. index
        end
        if step.in_commitment_zone ~= true then return false, "path_leaves_commitment_zone_" .. index end
        if step.enemy_influence == true
            and step.adjacent_to_round1 ~= true
            and step.adjacent_to_committed ~= true then
            return false, "path_crosses_enemy_influence_" .. index
        end
    end
    if type(candidate.destination) ~= "table" then return false, "destination_missing" end
    if candidate.destination.empty ~= true
        and candidate.destination.friendly_round1_stack ~= true then
        return false, "destination_not_eligible"
    end
    if candidate.destination.stack_legal ~= true then return false, "destination_stack_illegal" end
    if type(candidate.stack) ~= "table" or #candidate.stack == 0 then return false, "reserve_stack_missing" end
    for index, unit in ipairs(candidate.stack) do
        if type(unit) ~= "table" or unit.kind ~= "infantry" then
            return false, "reserve_stack_must_be_infantry_" .. index
        end
    end
    return true
end

function M.list(candidates)
    if type(candidates) ~= "table" then return result("invalid", "candidates_must_be_a_table") end
    local eligible, rejected = {}, {}
    for index, candidate in ipairs(candidates) do
        local ok, reason = validCandidate(candidate)
        if ok then
            eligible[#eligible + 1] = candidate
        else
            rejected[#rejected + 1] = { id = candidate and candidate.id, index = index, reason = reason }
        end
    end
    return result("ok", nil, { eligible = #eligible, rejected = #rejected }, {
        eligible = eligible, rejected = rejected
    })
end

function M.make(deps)
    assert(type(deps) == "table" and type(deps.morale) == "table"
        and type(deps.morale.newEvent) == "function"
        and type(deps.morale.resolve) == "function", "rules/morale.lua required")
    assert(type(deps.move) == "function", "map movement callback required")
    local api = {}

    -- choices 是玩家明确选择的候选 id 列表；dice_by_id 为投入检定骰点。
    -- move(candidate,path) 必须真正更新地图，并在路径触发机会反应时先结算反应。
    function api.commit(input)
        if type(input) ~= "table" then return result("invalid", "commit_input_required") end
        local listed = M.list(input.candidates)
        if listed.status ~= "ok" then return listed end
        if type(input.choices) ~= "table" then
            return result("pending", "reserve_player_choice_required", {
                side = input.side, eligible = #listed.eligible
            }, {
                pending_choice = { side = input.side, candidates = listed.eligible,
                    rejected = listed.rejected }
            })
        end
        if type(input.dice_by_id) ~= "table" then
            return result("missing", "reserve_dice_by_id_missing")
        end
        local byId = {}
        for _, candidate in ipairs(listed.eligible) do byId[candidate.id] = candidate end
        local selected, seen = {}, {}
        for index, id in ipairs(input.choices) do
            if type(id) ~= "string" or not byId[id] then
                return result("invalid", "selected_reserve_not_eligible", { index = index, id = id })
            end
            if seen[id] then return result("invalid", "duplicate_reserve_choice", { id = id }) end
            seen[id] = true
            selected[#selected + 1] = byId[id]
        end

        -- 在任何地图移动前校验所有骰点，避免后续输入缺失造成半批投入。
        for _, candidate in ipairs(selected) do
            if input.dice_by_id[candidate.id] == nil then
                return result("missing", "reserve_morale_dice_missing", { unit = candidate.id })
            end
        end
        -- 可恢复的投入进度放在调用方状态中；pending 时不重复士气检定或已完成移动。
        local progress = input.progress
        if type(progress) ~= "table" then
            if type(input.state) == "table" then
                input.state._assault_reserve_progress = input.state._assault_reserve_progress or {}
                progress = input.state._assault_reserve_progress
            else
                progress = {}
            end
        end
        local committed, failed = {}, {}
        for _, candidate in ipairs(selected) do
            local saved = progress[candidate.id]
            if saved and saved.status == "failed" then
                failed[#failed + 1] = copy(saved.result)
            elseif saved and saved.status == "committed" then
                committed[#committed + 1] = saved.result
            else
                local checked = saved and saved.check
                if not checked then
                    local event = deps.morale.newEvent({
                        id = (input.event_id or "assault") .. "-reserve-" .. candidate.id,
                        cause = "reserve_commitment"
                    })
                    for _, reason in ipairs(candidate.morale_reasons or {}) do
                        local added = deps.morale.addReason(event, reason)
                        if not added.ok then return result("invalid", added.reason, { unit = candidate.id }) end
                    end
                    checked = deps.morale.resolve(event, {
                        dice = input.dice_by_id[candidate.id], stack = { candidate.stack[1] }
                    })
                    if checked.status ~= "ok" then
                        return result(checked.status, checked.reason, { unit = candidate.id, detail = checked })
                    end
                    progress[candidate.id] = { status = "checked", check = checked }
                end
                if #checked.failed > 0 then
                    -- 16.8.2：投入检定失败，单位留在原地，不陷入混乱。
                    local entry = { id = candidate.id, reason = "commitment_check_failed", check = checked }
                    progress[candidate.id] = { status = "failed", result = entry, check = checked }
                    failed[#failed + 1] = entry
                else
                    local moved = deps.move(candidate, candidate.path)
                    if type(moved) == "table" and moved.status == "pending" then
                        return result("pending", moved.reason or "reserve_move_player_choice_required",
                            { unit = candidate.id, side = input.side },
                            { pending_choice = moved.pending_choice, committed = committed,
                                failed = failed, progress = progress })
                    end
                    if type(moved) ~= "table" or moved.status ~= "ok" then
                        return result("incomplete", "reserve_move_interrupted", {
                            unit = candidate.id, committed_before_interrupt = #committed
                        }, { committed = committed, failed = failed, blocked = {
                            id = candidate.id, detail = moved
                        }, rejected = listed.rejected })
                    end
                    local entry = {
                        id = candidate.id, destination = candidate.destination,
                        path_cost = candidate.path_cost, movement = moved, check = checked
                    }
                    progress[candidate.id] = { status = "committed", result = entry, check = checked }
                    committed[#committed + 1] = entry
                end
            end
        end
        return result("ok", nil, { side = input.side, selected = #selected,
            committed = #committed, failed = #failed }, {
            committed = committed, failed = failed, rejected = listed.rejected
        })
    end
    return api
end

return M
