-- TTS 接入层的动作会话与违规覆盖（T17、T18、T20）。
-- 纯 Lua：不读 TTS 全局对象，由 tts/global.lua 的回调适配器调用；不引用任何作品名或目录。
-- 约定：每项行动有行动编号 id、作答方 side、待恢复步骤 step；对外业务结果只有三种：
--   kind = "choice" | "missing" | "done"
-- 规则依据：11.1.4 违反堆叠上限、13.1.1 移动力消耗（越界提示差额，玩家可改动／取消／确认覆盖）；
-- 14.0–14.2 LOS、13.1.8 行动权、剧本胜负均不约束；读档与幂等见架构文档「存档和纠错」。
local ActionEngine = nil
local M = {}

local function fail(reason)
    return { ok = false, reason = reason }
end

-- 由外层注入统一动作状态机（独立运行时调用方注入；构建包由 build.py 注入）。
function M.setActionEngine(engine)
    ActionEngine = engine
    return M
end
local function actionEngineOrFail()
    if ActionEngine == nil then return nil, fail("action_engine_missing") end
    return ActionEngine
end

local function nonEmpty(value)
    return type(value) == "string" and value ~= ""
end

local function deepcopy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[deepcopy(k)] = deepcopy(v)
    end
    return out
end

local function optionId(option)
    if type(option) == "table" then
        return option.id
    end
    return option
end

local function optionLabel(option)
    if type(option) == "table" then
        return option.label or tostring(option.id)
    end
    return tostring(option)
end

local VIOLATION_OPTIONS = {
    { id = "revise", label = "改动" },
    { id = "cancel", label = "取消" },
    { id = "override", label = "确认覆盖" },
}

-- 行动会话 ---------------------------------------------------------------

function M.newAction(spec)
    assert(type(spec) == "table", "action spec required")
    assert(nonEmpty(spec.id), "action id required")
    assert(nonEmpty(spec.step), "pending step required")
    assert(nonEmpty(spec.side), "answering side required")
    local options = deepcopy(spec.options or {})
    assert(#options > 0, "at least one option required")
    local missing = {}
    for i, item in ipairs(spec.missing or {}) do
        if type(item) == "table" then
            missing[i] = { key = item.key, label = item.label or item.key }
        else
            missing[i] = { key = item, label = item }
        end
    end
    -- Preserve optional assembly metadata (effects/writeback/objects) so the
    -- panel runtime can apply the same plan after a save/load round trip.
    local action = deepcopy(spec)
    action.id = spec.id
    action.step = spec.step
    action.side = spec.side
    action.options = options
    action.missing = missing
    action.markers = deepcopy(spec.markers or {})
    action.supplied = {}
    action.decision = nil
    action.roll = nil
    action.ammo = { spent = 0, locked = false }
    action.ack = false
    action.rev = 1
    return action
end

function M.options(action)
    local out = {}
    for i, option in ipairs(action.options) do
        out[i] = { id = optionId(option), label = optionLabel(option) }
    end
    return out
end

function M.option(action, id)
    for _, option in ipairs(action.options) do
        if optionId(option) == id then
            return optionId(option)
        end
    end
    return nil
end

-- 业务结果三选一：缺数据 → missing；待作答 → choice；已成交 → done。
function M.result(action)
    local base = {
        actionId = action.id,
        side = action.side,
        step = action.step,
        rev = action.rev,
    }
    if #action.missing > 0 then
        base.kind = "missing"
        base.missing = deepcopy(action.missing)
        return base
    end
    if action.decision == nil then
        base.kind = "choice"
        base.options = M.options(action)
        return base
    end
    base.kind = "done"
    base.decision = action.decision.option
    base.decisionRev = action.decision.rev
    base.roll = action.roll and action.roll.raw or nil
    base.ammo = deepcopy(action.ammo)
    base.markers = deepcopy(action.markers)
    base.ack = action.ack
    return base
end

-- 补录缺失数据：只接受清单内的项，不替玩家猜值。
function M.supply(action, key, value)
    if value == nil or value == "" then
        return fail("no value supplied")
    end
    for i, item in ipairs(action.missing) do
        if item.key == key then
            table.remove(action.missing, i)
            action.supplied[key] = value
            return { ok = true, key = key, value = value, kind = M.result(action).kind }
        end
    end
    return fail("not a missing item " .. tostring(key))
end

-- 同一选择重复提交视为重复点击，不改变决定；改选另一项被拒。
function M.choose(action, id, by)
    local known = M.option(action, id)
    if not known then
        return fail("unknown option " .. tostring(id))
    end
    if by ~= action.side then
        return fail("wrong answering side " .. tostring(by))
    end
    if action.decision then
        if action.decision.option == known and action.decision.by == by then
            return { ok = true, duplicate = true, option = known, rev = action.decision.rev }
        end
        return {
            ok = false,
            reason = "already decided",
            option = action.decision.option,
            rev = action.decision.rev,
        }
    end
    action.decision = { option = known, by = by, rev = action.rev }
    return { ok = true, duplicate = false, option = known, rev = action.rev }
end

-- 已掷出的骰点复用，不重掷。
function M.roll(action, tens, ones)
    if action.roll then
        return { ok = true, reused = true, raw = action.roll.raw, rev = action.roll.rev }
    end
    assert(type(tens) == "number" and tens % 1 == 0 and tens >= 1 and tens <= 6, "invalid d6")
    assert(type(ones) == "number" and ones % 1 == 0 and ones >= 1 and ones <= 6, "invalid d6")
    action.roll = { tens = tens, ones = ones, raw = tens * 10 + ones, rev = action.rev }
    return { ok = true, reused = false, raw = action.roll.raw, rev = action.rev }
end

-- 已扣弹的锁定，重复扣弹既不加也不减。
function M.spendAmmo(action, n)
    assert(type(n) == "number" and n % 1 == 0 and n >= 0, "invalid ammo amount")
    if action.ammo.locked then
        return { ok = false, reason = "ammo already spent", spent = action.ammo.spent }
    end
    action.ammo.spent = n
    action.ammo.locked = true
    return { ok = true, spent = n }
end

function M.marker(action, markerId)
    for _, marker in ipairs(action.markers) do
        if marker.id == markerId then
            return marker
        end
    end
    return nil
end

function M.loseMarker(action, markerId)
    local marker = M.marker(action, markerId)
    if not marker then
        return fail("unknown marker " .. tostring(markerId))
    end
    marker.present = false
    marker.guid = nil
    return { ok = true, present = false, recompute = false, rev = action.rev }
end

-- 补一枚标记只恢复展示；已掷骰、已扣弹、已定决定一律沿用。
function M.repairMarker(action, markerId, guid)
    local marker = M.marker(action, markerId)
    if not marker then
        return fail("unknown marker " .. tostring(markerId))
    end
    marker.present = true
    marker.guid = guid
    return {
        ok = true,
        present = true,
        recompute = false,
        rev = action.rev,
        roll = action.roll and action.roll.raw or nil,
        decision = action.decision and action.decision.option or nil,
        spent = action.ammo.locked and action.ammo.spent or nil,
    }
end

function M.save(action)
    return deepcopy(action)
end

function M.load(data)
    assert(type(data) == "table", "saved record required")
    local action = deepcopy(data)
    assert(type(action.id) == "string", "saved record lost its action id")
    assert(type(action.step) == "string", "saved record lost its pending step")
    assert(type(action.side) == "string", "saved record lost its answering side")
    assert(type(action.rev) == "number", "saved record lost its revision")
    action.ammo = action.ammo or { spent = 0, locked = false }
    action.markers = action.markers or {}
    action.options = action.options or {}
    action.missing = action.missing or {}
    action.supplied = action.supplied or {}
    return action
end

function M.sameDecision(a, b)
    if a.id ~= b.id or a.step ~= b.step or a.side ~= b.side then
        return false
    end
    if (a.decision == nil) ~= (b.decision == nil) then
        return false
    end
    if a.decision then
        if a.decision.option ~= b.decision.option or a.decision.rev ~= b.decision.rev then
            return false
        end
    end
    if (a.roll == nil) ~= (b.roll == nil) then
        return false
    end
    if a.roll and a.roll.raw ~= b.roll.raw then
        return false
    end
    if a.ammo.locked ~= b.ammo.locked or a.ammo.spent ~= b.ammo.spent then
        return false
    end
    return true
end

-- 违规覆盖（T17） -------------------------------------------------------

-- 越界预检的结果：不直接改动局面，只给出差额、上限、规则与三个选项。
function M.violation(spec)
    assert(type(spec) == "table", "violation spec required")
    assert(nonEmpty(spec.id), "violation action id required")
    assert(nonEmpty(spec.step), "pending step required")
    assert(nonEmpty(spec.side), "answering side required")
    assert(nonEmpty(spec.rule), "rule reference required")
    assert(spec.kind == "over_mp" or spec.kind == "over_stack", "unknown violation kind")
    assert(type(spec.limit) == "number" and type(spec.requested) == "number", "limit and requested required")
    local difference = spec.difference or (spec.requested - spec.limit)
    assert(difference > 0, "violation difference must be positive")
    if spec.kind == "over_mp" then
        assert(nonEmpty(spec.unit), "over_mp needs a unit")
        assert(type(spec.cost) == "number", "over_mp needs the original cost")
    else
        assert(nonEmpty(spec.hex), "over_stack needs a hex")
        assert(type(spec.entering) == "table" and #spec.entering > 0, "over_stack needs entering units")
    end
    local v = deepcopy(spec)
    v.id = spec.id
    v.side = spec.side
    v.step = spec.step
    v.kind = spec.kind
    v.limit = spec.limit
    v.requested = spec.requested
    v.difference = difference
    v.rule = spec.rule
    v.unit = spec.unit
    v.to = spec.to
    v.cost = spec.cost
    v.hex = spec.hex
    v.entering = deepcopy(spec.entering)
    v.answer = nil
    v.rev = 1
    return v
end

function M.violationResult(v)
    local base = {
        actionId = v.id,
        side = v.side,
        step = v.step,
        rev = v.rev,
        violation = {
            kind = v.kind,
            limit = v.limit,
            requested = v.requested,
            difference = v.difference,
            rule = v.rule,
        },
    }
    if v.answer then
        base.kind = "done"
        base.decision = v.answer.choice
        base.reason = v.answer.reason
    else
        base.kind = "choice"
        base.options = deepcopy(VIOLATION_OPTIONS)
    end
    return base
end

-- 作答：只有作答方能答；改动与取消不需要原因，确认覆盖必须留下原因。
function M.answerViolation(v, choice, by, opts)
    if choice ~= "revise" and choice ~= "cancel" and choice ~= "override" then
        return fail("unknown option " .. tostring(choice))
    end
    if by ~= v.side then
        return fail("wrong answering side " .. tostring(by))
    end
    if v.answer then
        if v.answer.choice == choice and v.answer.by == by then
            return { ok = true, duplicate = true, choice = choice, rev = v.answer.rev }
        end
        return { ok = false, reason = "already answered", choice = v.answer.choice, rev = v.answer.rev }
    end
    local reason = opts and opts.reason
    if choice == "override" and not nonEmpty(reason) then
        return fail("override requires a recorded reason")
    end
    v.answer = {
        choice = choice,
        by = by,
        reason = choice == "override" and reason or nil,
        rev = v.rev,
    }
    return { ok = true, duplicate = false, choice = choice, rev = v.rev }
end

-- 落实：改动与取消不改局面；确认覆盖保留原始花费、记录差额／规则／原因，
-- 并以 continue=true 交后续反应与结算继续；覆盖只作用于本次冲突（写进本局日志）。
function M.applyViolation(v, state, onContinue)
    if not v.answer then
        return fail("violation not answered")
    end
    local choice = v.answer.choice
    if choice ~= "override" then
        return {
            ok = true,
            applied = false,
            changed = false,
            decision = choice,
            continue = false,
            difference = v.difference,
            rule = v.rule,
        }
    end
    if v.applied then
        return {
            ok = true,
            duplicate = true,
            applied = false,
            changed = false,
            decision = "override",
            continue = true,
            difference = v.difference,
            rule = v.rule,
            record = v.record,
        }
    end
    if type(state) ~= "table" then
        return fail("state required")
    end
    local units = type(state.units) == "table" and state.units or {}
    if v.kind == "over_mp" then
        if not units[v.unit] then
            return fail("unknown unit " .. tostring(v.unit))
        end
    else
        for _, unitId in ipairs(v.entering) do
            if not units[unitId] then
                return fail("unknown unit " .. tostring(unitId))
            end
        end
    end
    state.units = units
    state.log = state.log or {}
    if v.kind == "over_mp" then
        local unit = units[v.unit]
        unit.mp = (unit.mp or 0) - v.cost
        unit.spent = (unit.spent or 0) + v.cost
        if v.to then
            unit.hex = v.to
        end
    else
        for _, unitId in ipairs(v.entering) do
            units[unitId].hex = v.hex
        end
    end
    local record = {
        actionId = v.id,
        kind = v.kind,
        rule = v.rule,
        limit = v.limit,
        requested = v.requested,
        difference = v.difference,
        cost = v.cost,
        reason = v.answer.reason,
        scope = "this action only",
        rev = v.answer.rev,
    }
    state.log[#state.log + 1] = record
    v.applied = true
    v.record = record
    if type(onContinue) == "function" then
        onContinue(record)
    end
    return {
        ok = true,
        applied = true,
        changed = true,
        decision = "override",
        difference = v.difference,
        reason = v.answer.reason,
        rule = v.rule,
        continue = true,
        continued = type(onContinue) == "function",
        record = record,
    }
end

-- 不约束（T18） ---------------------------------------------------------

-- 行动权、LOS、胜负都不设门槛。
function M.gates()
    return { action_right = false, los = false, victory = false }
end

-- 玩家可随时自行更换行动单位，不被“当前行动方／当前 MU”锁住。
function M.selectActor(state, unitId)
    if type(state) ~= "table" or type(state.units) ~= "table" or not state.units[unitId] then
        return fail("unknown unit " .. tostring(unitId))
    end
    state.acting = unitId
    return { ok = true, acting = unitId, locked = false }
end

-- 视线由玩家判定并记录，接入层不计算、不弹确认。
function M.declareLos(state, spec)
    if type(spec) ~= "table" or not nonEmpty(spec.from) or not nonEmpty(spec.to) then
        return fail("los needs from and to")
    end
    if type(spec.visible) ~= "boolean" then
        return fail("player must declare visible true or false")
    end
    state.los = state.los or {}
    state.los[spec.from .. ">" .. spec.to] = spec.visible
    return {
        ok = true,
        from = spec.from,
        to = spec.to,
        visible = spec.visible,
        decided_by = "player",
        computed = false,
    }
end

-- 推进回合：到剧本末回合只标记 at_last_turn，不强制结束、不宣布胜负。
function M.advanceTurn(state)
    state.turn = (state.turn or 0) + 1
    local atLast = state.lastTurn ~= nil and state.turn >= state.lastTurn
    return {
        ok = true,
        turn = state.turn,
        at_last_turn = atLast,
        ended = false,
        auto_victory = false,
        winner = nil,
    }
end

-- 结束剧本由玩家触发；工具只记录玩家给出的胜方，不自行判定。
function M.finishScenario(state, spec)
    state.scenario = { ended = true, winner = spec and spec.winner or nil, auto = false }
    return { ok = true, ended = true, winner = state.scenario.winner, auto_victory = false }
end

-- 统一动作入口（架构 §4 / Issue #19）：供所有规则模块经同一状态机进入。
-- 与上面的单步 action 记录兼容并存；新动作使用 actionSession。
function M.newActionSession(state, hooks)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.newSession(state, hooks)
end

function M.registerAction(session, kind, hooks)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.register(session, kind, hooks)
end

function M.startAction(session, spec)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.start(session, spec)
end

function M.actionResult(session)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    if not session or not session.active then return session and session.last_result or nil end
    return engine.result(session.active)
end

function M.resumeAction(session)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.resume(session)
end

function M.supplyAction(session, key, value)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.supply(session, key, value)
end

function M.chooseAction(session, optionId, by)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.choose(session, optionId, by)
end

function M.undoAction(session)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.undo(session)
end

function M.saveActionSession(session)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.save(session)
end

function M.loadActionSession(data, state, hooks)
    local engine, err = actionEngineOrFail()
    if not engine then return err end
    return engine.load(data, state, hooks)
end

return M
