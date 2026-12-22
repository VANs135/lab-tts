-- T13：第一轮空白进入第二轮，第二轮空白也必须结束；缺表/缺行不等于空白。
local assault = dofile("core/an_xxx/rules/assault.lua")

local function fixture(codes, options)
    options = options or {}
    local calls = { declare = 0, melee = 0, fire = 0, reserve = 0, applied = 0,
        post = 0, cleanup = 0, order = {}, melee_modifiers = {} }
    local deps = {
        declare = function(ctx)
            local specialAction = ctx.state.player_decisions
                and ctx.state.player_decisions.special_assault_action or ctx.state.special_action
            if options.pending_declaration and specialAction == nil then
                return { status = "pending", reason = "special_assault_action_requires_player_decision",
                    pending_choice = { decision_id = "special_assault_action",
                        prompt = "选择是否执行特殊突击行动", options = { "use", "decline" } } }
            end
            calls.declare = calls.declare + 1
            return { status = "ok", special_action = specialAction }
        end,
        auto_advance = function() return { status = "ok" } end,
        pre_assault_retreat = function() return { status = "ok" } end,
        approach = function(ctx, side)
            calls.order[#calls.order + 1] = ctx.round .. ":approach:" .. side
            return { status = "ok", side = side, passed = true }
        end,
        resistance = function(ctx, side)
            calls.order[#calls.order + 1] = ctx.round .. ":resistance:" .. side
            return { status = "ok", side = side, passed = true }
        end,
        fire_exchange = function(ctx)
            calls.fire = calls.fire + 1
            local attackerLosses = options.fire_losses and options.fire_losses[ctx.round]
                and options.fire_losses[ctx.round].attacker or 0
            local defenderLosses = options.fire_losses and options.fire_losses[ctx.round]
                and options.fire_losses[ctx.round].defender or 0
            return { status = "ok", attacker_losses = attackerLosses, defender_losses = defenderLosses,
                results = {}, melee_groups = {
                    { id = "g1", attacker = ctx.attacker, defender = ctx.defender }
                } }
        end,
        melee = function(ctx, group)
            calls.melee = calls.melee + 1
            calls.melee_modifiers[#calls.melee_modifiers + 1] = ctx.modifiers.melee
            local code = codes[calls.melee]
            calls.last_use_fire_fight = ctx.use_fire_fight == true
            if code == "missing" then return { status = "missing", reason = "melee_table_cell_missing" } end
            return { status = "ok", code = code }
        end,
        commit_reserves = function(ctx, side)
            calls.reserve = calls.reserve + 1
            if options.pending_attacker_choice and side == "attacker"
                and ctx.state.attacker_reserve_choices == nil then
                return { status = "pending", reason = "reserve_player_choice_required",
                    pending_choice = { side = side, candidates = { "R1" }, allow_decline = true } }
            end
            return { status = "ok", side = side,
                committed = ctx.state.attacker_reserve_choices or {} }
        end,
        apply_results = function(ctx, outcomes)
            calls.applied = calls.applied + 1
            return { status = "ok", count = #outcomes }
        end,
        post_advance = function(ctx)
            calls.post = calls.post + 1
            local postChoice = ctx.state.player_decisions
                and ctx.state.player_decisions.post_advance_destination or ctx.state.post_advance_choice
            local momentumChoice = ctx.state.player_decisions
                and ctx.state.player_decisions.momentum_destination or ctx.state.momentum_destination
            if options.pending_post and postChoice == nil then
                return { status = "pending", reason = "advance_destination_choice_required",
                    pending_choice = { decision_id = "post_advance_destination",
                        prompt = "选择推进目的地", options = { "H2", "H3" } } }
            end
            if options.pending_post == 2 and momentumChoice == nil then
                return { status = "pending", reason = "momentum_destination_choice_required",
                    pending_choice = { decision_id = "momentum_destination",
                        prompt = "选择冲力移动目的地", options = { "H4", "H5" } } }
            end
            return { status = "ok", destination = postChoice }
        end,
        cleanup = function() calls.cleanup = calls.cleanup + 1; return { status = "ok" } end
    }
    local made = assault.new(deps, {
        id = "T13-" .. tostring(#codes), target_hex = "H1",
        attacker = { { id = "A1" } }, defender = { { id = "D1" } }
    })
    assert(made.status == "ok")
    return made.assault, calls
end

-- T13 主用例：第 1 轮空白 -> 预备队窗口 -> 第 2 轮非空结果 -> 完成，绝无第 3 轮。
local state, calls = fixture({ "blank", "AR" })
local first = assault.resolve(state)
assert(first.status == "ok" and first.next_round == 2)
assert(state.round == 2 and state.status == "round_transition")
assert(calls.declare == 1 and calls.reserve == 2 and calls.melee == 1)
assert(calls.order[1] == "1:approach:attacker")
assert(calls.order[2] == "1:resistance:defender")
local second = assault.resolve(state)
assert(second.status == "ok" and state.status == "complete")
assert(state.completed_rounds == 2 and calls.melee == 2)
assert(calls.declare == 1 and calls.fire == 2 and calls.applied == 2)
assert(calls.last_use_fire_fight == true and state.use_fire_fight == true)
assert(calls.order[3] == "2:resistance:defender")
assert(calls.order[4] == "2:approach:attacker")
local third = assault.resolve(state)
assert(third.status == "ok" and third.trace.already_complete == true)
assert(calls.melee == 2 and calls.fire == 2)

-- 第二轮仍为空白也结束；空白绝不能把轮数推到 3。
local state2, calls2 = fixture({ "blank", "blank" })
assert(assault.resolve(state2).next_round == 2)
assert(assault.resolve(state2).status == "ok")
assert(state2.status == "complete" and state2.completed_rounds == 2)
assert(calls2.melee == 2)

-- 表内缺失是 missing，不能被当作空白并触发预备队/第二轮。
local state3, calls3 = fixture({ "missing" })
local missing = assault.resolve(state3)
assert(missing.status == "missing")
assert(state3.status == "blocked" and state3.round == 1)
assert(calls3.reserve == 0 and calls3.melee == 1)

-- 缺近战表格后恢复输入，不得重复执行已完成的同步射击/伤亡阶段。
local retryState, retryCalls = fixture({ "missing", "AR" })
local blocked = assault.resolve(retryState)
assert(blocked.status == "missing" and retryCalls.fire == 1)
-- fixture 的第二次近战查表返回 AR；恢复后应继续完成，且不重跑同步射击。
local beforeFire = retryCalls.fire
local retry = assault.resume(retryState, { retry_input = true })
assert(retry.status == "ok" and retryState.status == "complete")
assert(retryCalls.fire == beforeFire and retryCalls.melee == 2)

-- 未知结果码是 invalid，不允许继续。
local state4 = fixture({ "??" })
assert(assault.resolve(state4).status == "invalid")

-- 缺少必须的规则适配器时，初始化即报 missing。
local broken = assault.new({}, {
    id = "T13-missing-dep", target_hex = "H1",
    attacker = { { id = "A1" } }, defender = { { id = "D1" } }
})
assert(broken.status == "missing" and broken.reason == "dependency_missing")


-- 火力伤亡修正按轮次重算，不把第一轮的修正累加进第二轮。
local modifierState, modifierCalls = fixture({ "blank", "AR" }, {
    fire_losses = { [1] = { attacker = 1, defender = 0 },
        [2] = { attacker = 0, defender = 1 } }
})
assert(assault.resolve(modifierState).status == "ok")
assert(assault.resolve(modifierState).status == "ok")
assert(modifierCalls.melee_modifiers[1] == 6)
assert(modifierCalls.melee_modifiers[2] == -6)

-- 预备队玩家选择是可暂停流程；提交空选择代表主动放弃投入。
local choiceState, choiceCalls = fixture({ "blank", "AR" }, { pending_attacker_choice = true })
local awaiting = assault.resolve(choiceState)
assert(awaiting.status == "pending" and choiceState.status == "awaiting_choice")
assert(awaiting.pending_choice.side == "attacker")
assert(choiceCalls.fire == 1 and choiceCalls.melee == 1 and choiceCalls.reserve == 1)
local resumed = assault.resume(choiceState, { attacker_reserve_choices = {} })
assert(resumed.status == "ok" and choiceState.round == 2)
assert(choiceCalls.declare == 1 and choiceCalls.fire == 1 and choiceCalls.melee == 1)
assert(assault.resolve(choiceState).status == "ok")
assert(choiceCalls.fire == 2 and choiceCalls.melee == 2)

-- 真实近战查表器：缺表和缺骰点行必须返回 missing，不能被解释为空白。
local fireEngine = dofile("core/an_xxx/engine/fire.lua")
local casualtyRules = dofile("core/an_xxx/rules/casualty.lua")
local unitModifiers = dofile("core/an_xxx/rules/assault_unit_modifiers.lua")
local meleeFactory = dofile("core/an_xxx/rules/assault_melee.lua")
local realTable = dofile("tables/db/anxxx.assault_melee.lua")
local missingRowTable = { id = realTable.id, columns = realTable.columns,
    rows = {}, fire_fight = realTable.fire_fight }
for roll, row in pairs(realTable.rows) do missingRowTable.rows[roll] = row end
missingRowTable.rows[22] = nil
local realResolver = meleeFactory.make({ fire = fireEngine, casualty = casualtyRules,
    unit_modifiers = unitModifiers, table = missingRowTable })
local function meleeUnit(id)
    return { id = id, kind = "infantry", base = 6, strength = 6, melee = 6,
        fire = 2, echelon = "battalion", state = "good", formation = "line" }
end
local missingLookup = realResolver.resolve({ attacker = { meleeUnit("MA") },
    defender = { meleeUnit("MD") }, dice = 22 })
assert(missingLookup.status == "missing")
local missingTableResolver = meleeFactory.make({ fire = fireEngine, casualty = casualtyRules,
    unit_modifiers = unitModifiers })
local noTableLookup = missingTableResolver.resolve({ attacker = { meleeUnit("MA2") },
    defender = { meleeUnit("MD2") }, dice = 11 })
assert(noTableLookup.status == "missing")


-- 任意阶段均可挂起并交由玩家选择；恢复时已完成的射击、近战和结果落实不重复执行。
local decisionState, decisionCalls = fixture({ "AR" }, { pending_post = true })
local decision = assault.resolve(decisionState)
assert(decision.status == "pending" and decisionState.status == "awaiting_choice")
assert(decision.pending_stage == "post_advance")
assert(decision.pending_choice.decision_id == "post_advance_destination")
assert(decisionCalls.fire == 1 and decisionCalls.melee == 1 and decisionCalls.applied == 1)
assert(decisionCalls.cleanup == 0)
local decided = assault.resume(decisionState, {
    player_decisions = { post_advance_destination = "H3" }
})
assert(decided.status == "ok" and decisionState.status == "complete")
assert(decisionCalls.fire == 1 and decisionCalls.melee == 1 and decisionCalls.applied == 1)
assert(decisionCalls.post == 2 and decisionCalls.cleanup == 1)
assert(decided.advance.destination == "H3")


-- 同一阶段可连续提出多个独立选择；每次都停下来等待玩家，不默认采用首个候选。
local multiState, multiCalls = fixture({ "AR" }, { pending_post = 2 })
local firstChoice = assault.resolve(multiState)
assert(firstChoice.status == "pending"
    and firstChoice.pending_choice.decision_id == "post_advance_destination")
local secondChoice = assault.resume(multiState, {
    player_decisions = { post_advance_destination = "H3" }
})
assert(secondChoice.status == "pending"
    and secondChoice.pending_choice.decision_id == "momentum_destination")
assert(multiCalls.fire == 1 and multiCalls.melee == 1 and multiCalls.applied == 1)
local finalChoice = assault.resume(multiState, {
    player_decisions = { momentum_destination = "H5" }
})
assert(finalChoice.status == "ok" and multiState.status == "complete")
assert(finalChoice.advance.destination == "H3")
assert(multiCalls.fire == 1 and multiCalls.melee == 1 and multiCalls.applied == 1)


-- 突击宣告中的特殊行动不自动采用；先等待玩家决定，再继续自动化的普通流程。
local specialState, specialCalls = fixture({ "AR" }, { pending_declaration = true })
local specialPrompt = assault.resolve(specialState)
assert(specialPrompt.status == "pending" and specialState.status == "awaiting_choice")
assert(specialPrompt.pending_choice.decision_id == "special_assault_action")
assert(specialCalls.declare == 0 and specialCalls.fire == 0)
local specialResolved = assault.resume(specialState, {
    player_decisions = { special_assault_action = "decline" }
})
assert(specialResolved.status == "ok" and specialState.status == "complete")
assert(specialCalls.declare == 1 and specialCalls.fire == 1)

print("PASS: T13 assault two-round state machine, manual special actions and sequential destination choices, reserve choices, per-round fire modifiers, real table missing checks, no third round")
