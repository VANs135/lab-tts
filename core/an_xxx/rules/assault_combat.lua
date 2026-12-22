-- 通规 16.1.1 的实战接线：同步射击快照、17 章伤亡落实与 20.1 士气事件。
-- 地形/射程/LOS/骰点和表格数据由调用层提供；本模块只编排现有规则模块，不伪造输入。
local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then for key, value in pairs(fields) do out[key] = value end end
    return out
end

local function findUnit(stack, id)
    for _, unit in ipairs(stack or {}) do
        if unit.id == id then return unit end
    end
end

local function updateCapabilities(unit, casualty)
    local derived = casualty.derive(unit)
    if derived.status ~= "ok" then return derived end
    for _, key in ipairs({ "fire", "melee", "skirmish", "lance" }) do
        if derived[key] ~= nil then unit[key] = derived[key] end
    end
    unit.destroyed = derived.destroyed == true
    return derived
end

function M.make(deps)
    assert(type(deps) == "table", "dependencies required")
    assert(type(deps.shooting_factory) == "function", "rules/shooting.lua factory required")
    assert(type(deps.fire) == "table" and type(deps.casualty) == "table"
        and type(deps.morale) == "table", "fire/casualty/morale modules required")
    assert(type(deps.assault_modifiers) == "table"
        and type(deps.assault_modifiers.approach) == "function"
        and type(deps.assault_modifiers.resistance) == "function",
        "rules/assault_modifiers.lua required")
    local shooting = deps.shooting_factory({
        fire = deps.fire, casualty = deps.casualty, morale = deps.morale,
        finalize_pending = deps.finalize_pending
    })
    local api = {}

    -- 对整个射击环节只创建一个 phase：所有攻击先读取同一冻结快照，
    -- 全部 resolveAttack 完成后才 endPhase，避免先结算一方损失再影响另一方火力。
    -- spec.targets 每项另需 side；spec.attacks 每项另需 target_side。
    function api.fireExchange(spec)
        if type(spec) ~= "table" or type(spec.attacks) ~= "table" then
            return result("invalid", "fire_exchange_spec_required")
        end
        local assaultShooters = {}
        for index, unit in ipairs(spec.shooters or {}) do
            local frozen = {}
            for key, value in pairs(unit) do frozen[key] = value end
            -- 15.5.4 排除的是突击前的常规火力阶段；16.1.1 的突击阶段另行进行攻防火力交换。
            frozen.in_assault = false
            assaultShooters[index] = frozen
        end
        local created = shooting.create({
            phase_id = spec.phase_id,
            shooters = assaultShooters,
            targets = spec.targets,
            opts = spec.opts,
            inject = spec.inject
        })
        if created.status ~= "ok" then
            return result(created.status, created.reason, created.trace, { detail = created })
        end
        local phase = created.phase
        local sideByHex, targetByHex = {}, {}
        for _, target in ipairs(spec.targets or {}) do
            if type(target.hex) ~= "string" or type(target.side) ~= "string" then
                return result("missing", "target_side_or_hex_missing", { target = target })
            end
            if sideByHex[target.hex] and sideByHex[target.hex] ~= target.side then
                return result("invalid", "conflicting_target_sides_in_hex", { hex = target.hex })
            end
            sideByHex[target.hex] = target.side
            targetByHex[target.hex] = target
        end

        local attacks = {}
        for index, attack in ipairs(spec.attacks) do
            if type(attack) ~= "table" then
                return result("invalid", "attack_plan_entry_must_be_a_table", { index = index })
            end
            if type(attack.target_side) ~= "string" then
                return result("missing", "attack_target_side_missing", { index = index })
            end
            if sideByHex[attack.target_hex] ~= nil and sideByHex[attack.target_hex] ~= attack.target_side then
                return result("invalid", "attack_target_side_mismatch", {
                    index = index, target_hex = attack.target_hex
                })
            end
            local resolved = shooting.resolveAttack(phase, attack)
            if resolved.status ~= "result" and resolved.status ~= "no_loss"
                and resolved.status ~= "blank" and resolved.status ~= "none" then
                return result(resolved.status, resolved.reason, {
                    attack_index = index, detail = resolved
                }, { detail = resolved })
            end
            attacks[#attacks + 1] = {
                index = index, target_hex = attack.target_hex,
                target_side = attack.target_side, resolution = resolved
            }
        end

        -- 单次统一提交伤亡；shooting.endPhase 内部复用 casualty.allocate，
        -- 并返回 strength_ledger 与待检定的 morale event。
        local finalized = shooting.endPhase(phase)
        if finalized.status ~= "ok" and finalized.status ~= "incomplete" then
            return result(finalized.status, finalized.reason, finalized.trace,
                { detail = finalized, attacks = attacks })
        end
        local attackerLosses, defenderLosses = 0, 0
        for _, applied in ipairs(finalized.applied or {}) do
            local side = sideByHex[applied.target_hex]
            if side == "attacker" then defenderLosses = defenderLosses + (applied.applied or 0)
            elseif side == "defender" then attackerLosses = attackerLosses + (applied.applied or 0)
            else
                return result("missing", "casualty_target_side_unresolved",
                    { target_hex = applied.target_hex }, { detail = finalized })
            end
            local target = targetByHex[applied.target_hex]
            local stack = target and target.stack
            for _, loss in ipairs(applied.losses or {}) do
                local unit = findUnit(stack, loss.id)
                if not unit then
                    return result("missing", "casualty_unit_not_found_in_live_stack",
                        { target_hex = applied.target_hex, unit = loss.id }, { detail = finalized })
                end
                unit.strength = loss.strength_after
                local derived = updateCapabilities(unit, deps.casualty)
                if derived.status ~= "ok" then
                    return result(derived.status, derived.reason,
                        { unit = loss.id, target_hex = applied.target_hex }, { detail = derived })
                end
            end
        end

        -- morale.lua 已由 shooting.endPhase 建立事件并合并损失修正；
        -- 这里只返回待掷骰事件，不擅自生成骰点或替玩家掷骰。
        local moraleEvents = {}
        for _, event in ipairs(finalized.morale or {}) do
            local hex
            for _, attack in ipairs(attacks) do
                if attack.target_hex == event.event_id
                    or event.event_id == (spec.phase_id .. "-" .. attack.target_hex) then
                    hex = attack.target_hex
                    break
                end
            end
            moraleEvents[#moraleEvents + 1] = {
                event_id = event.event_id, target_hex = hex,
                required = event.required == true,
                check_units = event.check_units,
                trigger_units = event.trigger_units,
                event = event.event
            }
        end
        return result(finalized.status, finalized.reason, {
            phase_id = spec.phase_id, frozen_snapshot = true,
            attacks_resolved = #attacks, finalized_once = true
        }, {
            attacker_losses = attackerLosses,
            defender_losses = defenderLosses,
            results = attacks,
            melee_groups = spec.melee_groups,
            morale = moraleEvents,
            strength_ledger = finalized.strength_ledger,
            casualty_detail = finalized
        })
    end

    -- 处理 shooting.endPhase 返回的真实待检定事件；事件修正已由 casualty.allocate 登记，
    -- 不重新创建事件，避免丢失 17.3.3/17.3.4 的修正或重复掷骰。
    function api.resolvePendingMorale(pending, stack, dice, options)
        if type(pending) ~= "table" or type(pending.event) ~= "table" then
            return result("missing", "pending_morale_event_missing")
        end
        if pending.required ~= true then
            return result("ok", nil, { event_id = pending.event_id, required = false },
                { not_required = true })
        end
        local checked = deps.morale.resolve(pending.event, { dice = dice, stack = stack })
        if checked.status ~= "ok" and checked.status ~= "already_resolved" then return checked end
        local suppress = type(options) == "table" and options.suppress_state_on_failure == true
        if not suppress and checked.status == "ok" then
            for _, entry in ipairs(checked.results or {}) do
                if entry.next_state then
                    local unit = findUnit(stack, entry.id)
                    if not unit then
                        return result("missing", "morale_unit_not_found",
                            { event_id = pending.event_id, unit = entry.id })
                    end
                    unit.state = entry.next_state
                elseif entry.outcome == "fail" then
                    return result("missing", "morale_unit_state_missing",
                        { event_id = pending.event_id, unit = entry.id })
                end
            end
        end
        checked.trace = checked.trace or {}
        checked.trace.state_updates_suppressed = suppress
        checked.trace.event_id = pending.event_id
        return checked
    end

    -- 供 16.4 接近、16.5 抵抗、16.8.2 投入检定及伤亡后检定共用。
    -- reasons 是调用方根据对应修正表逐项给出的来源；dice 必须由骰点/UI 层提供。
    function api.moraleCheck(input)
        if type(input) ~= "table" then return result("invalid", "morale_check_input_required") end
        local event = deps.morale.newEvent({ id = input.event_id, cause = input.cause })
        for _, reason in ipairs(input.reasons or {}) do
            local added = deps.morale.addReason(event, reason)
            if not added.ok then return result("invalid", added.reason) end
        end
        local checked = deps.morale.resolve(event, { dice = input.dice, stack = input.stack })
        if checked.status ~= "ok" then return checked end
        if input.suppress_state_on_failure ~= true then
            for _, entry in ipairs(checked.results or {}) do
                if entry.next_state then
                    local unit = findUnit(input.stack, entry.id)
                    if unit then unit.state = entry.next_state end
                end
            end
        end
        checked.trace = checked.trace or {}
        checked.trace.state_updates_suppressed = input.suppress_state_on_failure == true
        return checked
    end

    local function checkWithAssaultModifiers(input, kind)
        if type(input) ~= "table" then return result("invalid", "assault_morale_input_required") end
        local builder = kind == "approach" and deps.assault_modifiers.approach
            or deps.assault_modifiers.resistance
        local calculated = builder(input.modifiers or {})
        if calculated.status ~= "ok" then return calculated end
        local reasons = {}
        for _, entry in ipairs(calculated.reasons or {}) do
            if entry.value ~= 0 then
                reasons[#reasons + 1] = {
                    unit = input.stack and input.stack[1] and input.stack[1].id,
                    source = entry.rule and (entry.rule .. "/" .. entry.id) or ("16." .. kind .. "/" .. entry.id),
                    value = entry.value
                }
            end
        end
        for _, reason in ipairs(input.additional_reasons or {}) do
            reasons[#reasons + 1] = reason
        end
        local checked = api.moraleCheck({
            event_id = input.event_id, cause = kind, dice = input.dice,
            stack = input.stack, reasons = reasons,
            suppress_state_on_failure = input.suppress_state_on_failure
        })
        checked.trace = checked.trace or {}
        checked.trace.assault_modifiers = calculated.trace
        return checked
    end

    function api.approachCheck(input)
        return checkWithAssaultModifiers(input, "approach")
    end

    function api.resistanceCheck(input)
        return checkWithAssaultModifiers(input, "resistance")
    end

    -- 16.1.1：由状态机根据双方是否实际投入预备队设置 ctx.use_fire_fight。
    -- 此适配器把该状态传给真实近战查表器，不要求上层自行记忆选择 Fire-Fight 栏。
    function api.meleeForAssault(ctx, group, input)
        if type(ctx) ~= "table" or type(group) ~= "table" or type(input) ~= "table" then
            return result("invalid", "assault_melee_context_required")
        end
        local request = {}
        for key, value in pairs(input) do request[key] = value end
        request.attacker = group.attacker
        request.defender = group.defender
        request.use_fire_fight = ctx.use_fire_fight == true
        request.attacker_context = request.attacker_context or {}
        for key, value in pairs(group.attacker_context or {}) do
            if request.attacker_context[key] == nil then request.attacker_context[key] = value end
        end
        for _, key in ipairs({ "target_direction", "contacting_fraction", "short_charge",
            "resisted_in_place", "cavalry_retreated_before_charge", "straight_charge_hexes",
            "time_of_day", "maintained_readiness", "multihex_cavalry_charge" }) do
            if request.attacker_context[key] == nil and group[key] ~= nil then
                request.attacker_context[key] = group[key]
            end
        end
        request.attacker_context.require_complete = true
        request.defender_context = request.defender_context or {}
        for key, value in pairs(group.defender_context or {}) do
            if request.defender_context[key] == nil then request.defender_context[key] = value end
        end
        request.defender_context.require_complete = true
        return deps.melee.resolve(request)
    end

    -- 近战赔率与表格查找由 assault_melee.lua 提供，使用同一套 fire/casualty 核心。
    api.melee = deps.melee
    if type(api.melee) ~= "table" or type(api.melee.resolve) ~= "function" then
        return nil, result("missing", "assault_melee_resolver_required")
    end
    return api
end

return M
