-- 通规 16.1–16.10 突击与近战两轮流程（T13）。
-- 纯数据状态机：规则表、骰点、地图路径与玩家选择由显式依赖注入；
-- 不把缺失表格/数据解释为表内空白，不在本模块复制射击、伤亡或士气算法。
--
-- 任意阶段均可返回 {status="pending", pending_choice={decision_id,prompt,options,...}}。
-- 状态机将暂停并把 pending_choice 原样交给 UI/玩家；不挑选默认项。
-- 玩家确认后调用 resume(assault, { [决策状态键] = 玩家选择 })。
-- 依赖适配器负责读取 ctx.state 并校验选择；已完成阶段缓存，避免重复执行。
-- 依赖接口（返回 ok/pending/missing/invalid）：
--   auto_advance(ctx), pre_assault_retreat(ctx), approach(ctx, side),
--   resistance(ctx, side), fire_exchange(ctx), melee(ctx, group),
--   commit_reserves(ctx, side), apply_results(ctx, results),
--   post_advance(ctx), cleanup(ctx)
--
-- fire_exchange 必须以同一轮冻结快照完成攻防双方射击计算，并将伤亡/近战修正
-- 作为一个批次返回；调用方可用 shooting.create/resolveAttack/endPhase 实现。
-- apply_results 必须批量落实同轮结果；伤亡和士气分别交给 casualty/morale 模块。
local M = {}

local SIDES = { attacker = true, defender = true }
local REQUIRED = {
    "declare", "auto_advance", "pre_assault_retreat", "approach", "resistance",
    "fire_exchange", "melee", "commit_reserves", "apply_results",
    "post_advance", "cleanup"
}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then for k, v in pairs(fields) do out[k] = v end end
    return out
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

local function call(deps, name, ctx, ...)
    local fn = deps[name]
    if type(fn) ~= "function" then
        return result("missing", "dependency_missing", { dependency = name })
    end
    local ok, value = pcall(fn, ctx, ...)
    if not ok then
        return result("invalid", "dependency_failed", { dependency = name, error = tostring(value) })
    end
    if type(value) ~= "table" or type(value.status) ~= "string" then
        return result("invalid", "dependency_return_must_include_status", { dependency = name })
    end
    if value.status == "pending" then return value end
    if value.status ~= "ok" then
        return result(value.status, value.reason or (name .. "_failed"),
            { dependency = name, detail = value })
    end
    return value
end

local function hasBlank(results)
    if type(results) ~= "table" or #results == 0 then return false end
    for _, entry in ipairs(results) do
        if entry.code == "blank" or entry.kind == "blank" or entry.result == "blank" then
            return true
        end
    end
    return false
end

local function validateSpec(spec)
    if type(spec) ~= "table" then return "input_must_be_a_table" end
    if type(spec.id) ~= "string" or spec.id == "" then return "assault_id_missing" end
    if type(spec.attacker) ~= "table" or #spec.attacker == 0 then return "attacker_stack_missing" end
    if type(spec.defender) ~= "table" or #spec.defender == 0 then return "defender_stack_missing" end
    if spec.target_hex == nil then return "target_hex_missing" end
    return nil
end

function M.new(deps, spec)
    local problem = validateSpec(spec)
    if problem then return result("missing", problem) end
    if type(deps) ~= "table" then return result("invalid", "dependencies_missing") end
    for _, name in ipairs(REQUIRED) do
        if type(deps[name]) ~= "function" then
            return result("missing", "dependency_missing", { dependency = name })
        end
    end
    local ctx = {
        id = spec.id,
        target_hex = spec.target_hex,
        attacker = copy(spec.attacker),
        defender = copy(spec.defender),
        approach_path = copy(spec.approach_path),
        distance_modifiers = copy(spec.distance_modifiers),
        formation = copy(spec.formation),
        resistance_conditions = copy(spec.resistance_conditions),
        melee_values = copy(spec.melee_values),
        modifiers = copy(spec.modifiers or {}),
        base_melee_modifier = (spec.modifiers and spec.modifiers.melee) or 0,
        special_building = spec.special_building == true,
        state = copy(spec.state or {}),
        round = 1,
        max_rounds = 2,
        status = "active",
        history = {},
        completed_stages = {},
        pending_choices = {},
        dependencies = deps
    }
    return result("ok", nil, { assault_id = ctx.id }, { assault = ctx })
end

local function record(ctx, stage, payload)
    ctx.history[#ctx.history + 1] = { round = ctx.round, stage = stage, data = copy(payload) }
end

local function stop(ctx, value)
    ctx.status = "blocked"
    ctx.blocked = value
    return result(value.status, value.reason, value.trace,
        { assault = ctx, history = ctx.history })
end

local function runStage(ctx, name, ...)
    local args = { ... }
    local key = tostring(ctx.round) .. ":" .. name
    for _, arg in ipairs(args) do
        if type(arg) == "string" or type(arg) == "number" then
            key = key .. ":" .. tostring(arg)
        elseif type(arg) == "table" then
            key = key .. ":" .. tostring(arg.id or "table")
        end
    end
    ctx.completed_stages = ctx.completed_stages or {}
    if ctx.completed_stages[key] ~= nil then
        return copy(ctx.completed_stages[key])
    end
    local value = call(ctx.dependencies, name, ctx, ...)
    if value.status == "pending" then
        ctx.status = "awaiting_choice"
        ctx.pending_stage = name
        ctx.pending_stage_key = key
        ctx.pending_stage_args = copy(args)
        local choice = copy(value.pending_choice or value)
        choice.decision_id = choice.decision_id or (name .. ":" .. key)
        choice.prompt = choice.prompt or value.reason or "需要玩家决断"
        choice.options = choice.options or choice.candidates or choice.choices or {}
        ctx.pending_choice = choice
        return nil, result("pending", value.reason or "player_decision_required",
            { dependency = name, stage_key = key },
            { assault = ctx, pending_stage = name, pending_choice = ctx.pending_choice })
    end
    if value.status ~= "ok" then return nil, stop(ctx, value) end
    ctx.completed_stages[key] = copy(value)
    record(ctx, name, value)
    return value
end

local function resolveRound(ctx)
    local deps = ctx.dependencies
    local round = ctx.round
    -- 16.1.1 规定的是检定方与检定类型的顺序，不是双方都做两种检定：
    -- 第 1 轮：进攻方接近检定，然后防御方抵抗检定；
    -- 第 2 轮：防御方先抵抗，然后进攻方接近。即使先检定的一方全败，
    -- 另一方仍须检定（失败只影响其后续状态/火力，不跳过对方检定）。
    local checks = {}
    local function approach()
        local value, blocked = runStage(ctx, "approach", "attacker")
        if blocked then return nil, blocked end
        checks.attacker = value
        return true
    end
    local function resistance()
        local value, blocked = runStage(ctx, "resistance", "defender")
        if blocked then return nil, blocked end
        checks.defender = value
        return true
    end
    if round == 1 then
        local ok, blocked = approach()
        if not ok then return blocked end
        ok, blocked = resistance()
        if not ok then return blocked end
    else
        local ok, blocked = resistance()
        if not ok then return blocked end
        ok, blocked = approach()
        if not ok then return blocked end
    end
    ctx.checks = checks

    -- 16.5：即使一方全体接近/抵抗失败，另一方仍按规则进行有效火力判定。
    -- 16.5.2：攻防火力必须同时交换；适配器只调用一次并使用冻结快照。
    local fire, blocked = runStage(ctx, "fire_exchange")
    if blocked then return blocked end
    if type(fire.results) ~= "table" then
        return stop(ctx, result("missing", "fire_exchange_results_missing"))
    end
    ctx.fire = fire
    -- 每点进攻火力伤亡 +6；每点防御火力伤亡 -6。适配器返回实际伤亡计数，
    -- 这里统一合并到本轮修正，避免两个方向先后结算影响另一方火力。
    local attackLosses = fire.attacker_losses
    local defenseLosses = fire.defender_losses
    if type(attackLosses) ~= "number" or type(defenseLosses) ~= "number" then
        return stop(ctx, result("missing", "fire_loss_totals_missing"))
    end
    -- 每轮重新按本轮射击伤亡计算，不能把第一轮修正重复叠加到第二轮。
    ctx.modifiers.melee = ctx.base_melee_modifier + (attackLosses * 6) - (defenseLosses * 6)

    -- 16.6：一个突击可拆成多个独立近战组；所有组必须各参与且仅参与一次。
    local groups = fire.melee_groups or {
        { attacker = ctx.attacker, defender = ctx.defender, target_hex = ctx.target_hex }
    }
    if type(groups) ~= "table" or #groups == 0 then
        return stop(ctx, result("missing", "melee_groups_missing"))
    end
    local seen = {}
    local outcomes = {}
    for index, group in ipairs(groups) do
        if type(group) ~= "table" or type(group.attacker) ~= "table"
            or type(group.defender) ~= "table" then
            return stop(ctx, result("missing", "melee_group_incomplete", { group = index }))
        end
        local groupKey = group.id or tostring(index)
        if seen[groupKey] then
            return stop(ctx, result("invalid", "duplicate_melee_group", { group = groupKey }))
        end
        seen[groupKey] = true
        local melee, meleeBlocked = runStage(ctx, "melee", group, groupKey)
        if meleeBlocked then return meleeBlocked end
        if melee.code == nil and melee.kind == nil and melee.result == nil then
            return stop(ctx, result("missing", "melee_table_cell_missing",
                { round = round, group = groupKey }))
        end
        local code = melee.code or melee.kind or melee.result
        if type(code) ~= "string" then
            return stop(ctx, result("invalid", "melee_result_code_must_be_a_string",
                { round = round, group = groupKey, code = code }))
        end
        if code ~= "blank" and code ~= "AS" and code ~= "AR" and code ~= "DR"
            and code ~= "DS" and not code:match("^AD%d*$") and not code:match("^DD%d*$") then
            return stop(ctx, result("invalid", "unknown_melee_result_code",
                { round = round, group = groupKey, code = code }))
        end
        outcomes[#outcomes + 1] = { group = group, code = code, detail = melee }
    end

    -- 所有结果作为同一批次落实；攻击方先执行畏缩/溃退，再处理防御方。
    local applied, applyBlocked = runStage(ctx, "apply_results", outcomes)
    if applyBlocked then return applyBlocked end
    record(ctx, "round_results", { outcomes = outcomes, applied = applied })
    ctx.round_results = outcomes

    local blank = hasBlank(outcomes)
    if round == 1 and blank then
        -- 16.8：仅第一轮近战表空白时开放预备队投入；进攻方先选择。
        local committedReserveCount = 0
        for _, side in ipairs({ "attacker", "defender" }) do
            local reserve, reserveBlocked = runStage(ctx, "commit_reserves", side)
            if reserveBlocked then return reserveBlocked end
            if reserve.pending_choice ~= nil then
                ctx.pending_choices[#ctx.pending_choices + 1] = copy(reserve.pending_choice)
            end
            if type(reserve.committed) ~= "table" then
                return stop(ctx, result("missing", "reserve_commit_result_missing",
                    { side = side, expected = "committed array from 16.8 adapter" }))
            end
            committedReserveCount = committedReserveCount + #reserve.committed
        end
        -- 16.1.1：若双方均未实际投入预备队，第 2 轮近战使用 Fire-Fight 栏而非赔率栏。
        ctx.use_fire_fight = committedReserveCount == 0
        ctx.committed_reserves = committedReserveCount
        ctx.round = 2
        ctx.status = "round_transition"
        return result("ok", nil, { next_round = 2, triggered_by = "round_1_blank" },
            { assault = ctx, next_round = 2, outcomes = outcomes })
    end

    -- 16.9：胜负/结果造成的腾空格由上层执行推进与机会反应。
    local advance, advanceBlocked = runStage(ctx, "post_advance")
    if advanceBlocked then return advanceBlocked end
    local cleanup, cleanupBlocked = runStage(ctx, "cleanup")
    if cleanupBlocked then return cleanupBlocked end
    ctx.status = "complete"
    ctx.completed_rounds = round
    return result("ok", nil, { completed_rounds = round, max_rounds = 2 },
        { assault = ctx, outcomes = outcomes, advance = advance, cleanup = cleanup })
end

function M.resolve(assault)
    if type(assault) ~= "table" or type(assault.dependencies) ~= "table" then
        return result("invalid", "assault_state_required")
    end
    if assault.status == "complete" then
        return result("ok", nil, { already_complete = true },
            { assault = assault, completed_rounds = assault.completed_rounds })
    end
    if assault.status == "blocked" then
        return result("invalid", "assault_is_blocked", nil, { assault = assault, blocked = assault.blocked })
    end
    if assault.status ~= "active" and assault.status ~= "round_transition" then
        return result("invalid", "assault_not_resolvable")
    end
    if assault.status == "active" and assault.round == 1 then
        local declaration, declareBlocked = runStage(assault, "declare")
        if declareBlocked then return declareBlocked end
        local advance, blocked = runStage(assault, "auto_advance")
        if blocked then return blocked end
        local retreat, retreatBlocked = runStage(assault, "pre_assault_retreat")
        if retreatBlocked then return retreatBlocked end
    elseif assault.status == "round_transition" then
        local retreat, retreatBlocked = runStage(assault, "pre_assault_retreat")
        if retreatBlocked then return retreatBlocked end
    end
    assault.status = "active"
    return resolveRound(assault)
end

-- 显式恢复入口：写入玩家选择后重试待决阶段；已完成阶段由缓存避免重复执行。
function M.resume(assault, patch)
    if type(assault) ~= "table" or (assault.status ~= "blocked" and assault.status ~= "awaiting_choice") then
        return result("invalid", "blocked_or_awaiting_choice_assault_required")
    end
    if type(patch) ~= "table" then return result("invalid", "patch_must_be_a_table") end
    assault.state.player_decisions = assault.state.player_decisions or {}
    if type(patch.player_decisions) == "table" then
        for decisionId, selection in pairs(patch.player_decisions) do
            assault.state.player_decisions[decisionId] = copy(selection)
        end
    end
    for key, value in pairs(patch) do
        if key ~= "player_decisions" then assault.state[key] = copy(value) end
    end
    assault.status = assault.round == 2 and "round_transition" or "active"
    assault.blocked = nil
    assault.pending_stage = nil
    assault.pending_stage_key = nil
    assault.pending_stage_args = nil
    assault.pending_choice = nil
    return M.resolve(assault)
end

return M
