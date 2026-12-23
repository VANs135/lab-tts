-- 统一动作入口与可暂停状态机（架构文档 §4，Issue #19）。
-- 一次动作按固定步骤执行：
--   宣告 → 预检 → 检查反应 → 插入子反应并回到原动作 → 取表应用 → 回写与核查
-- 对外只有三类结果：kind = "done" | "choice" | "missing"（status 与 kind 相同）。
--
-- 设计约束：
--   * 具体规则由调用方以 hooks 注册，按 action.kind 取用；本模块不内嵌任何作品表值。
--   * 反应子动作可继续触发子动作；回到父动作前由父动作重新读取工作中的局面。
--   * 同一选择幂等，换选被拒；已掷骰、已扣弹按步骤键缓存，读档后继续不重算。
--   * 根动作完成后才回写外部状态；撤销最近一次完整动作时用动作前快照整体回退，
--     连同子反应、伤亡、标记、消耗与日志一起回到行动前。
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

local function fail(reason, extra)
    local out = { ok = false, status = "blocked", reason = reason }
    if extra then for k, v in pairs(extra) do out[k] = v end end
    return out
end

local function commitState(dest, src)
    for k in pairs(dest) do dest[k] = nil end
    for k, v in pairs(src) do dest[k] = deepcopy(v) end
end

local function normalizeMissing(list)
    local out = {}
    if type(list) == "string" then
        out[1] = { key = list, label = list }
        return out
    end
    for i, item in ipairs(list or {}) do
        if type(item) == "table" then
            out[#out + 1] = { key = item.key or item.id or tostring(i), label = item.label or item.key or item.id or tostring(i) }
        else
            out[#out + 1] = { key = tostring(item), label = tostring(item) }
        end
    end
    return out
end

local function newFrame(spec, depth, parentId, sessionSeq)
    local s = deepcopy(spec or {})
    local frame = {
        id = s.id or ("draft-" .. tostring(sessionSeq or 0)),
        kind = s.kind or "generic",
        spec = s,
        player = s.player or s.side,
        side = s.side or s.player,
        step = "declare",
        depth = depth,
        parent_id = parentId,
        supplied = {},
        decisions = {},
        reaction_used = {},
        reaction_declined = {},
        reaction_seq = 0,
        applied = false,
        result = nil
    }
    return frame
end

local function hooksFor(session, frame)
    local registry = session.hooks or {}
    local list = registry[frame.kind]
    if type(list) == "function" then
        -- 允许把整个处理器写成一个函数：视为 precheck/apply 的合并入口。
        return { precheck = list }
    end
    if type(list) ~= "table" then
        return registry.default or {}
    end
    return list
end

local function makeCtx(session, frame, machine)
    local ctx = {
        session = session,
        state = machine.working,
        frame = frame,
        spec = frame.spec,
        action = frame.spec,
        working = machine.working,
        supplied = frame.supplied,
        decisions = frame.decisions,
        depth = frame.depth
    }
    function ctx.getSupplied(key, default)
        if frame.supplied[key] ~= nil then return frame.supplied[key] end
        return default
    end
    function ctx.decision(key)
        local d = frame.decisions[key]
        return d and d.option or nil
    end
    function ctx.log(text, data)
        machine.working.log = machine.working.log or {}
        if type(text) == "table" then
            machine.working.log[#machine.working.log + 1] = deepcopy(text)
        else
            machine.working.log[#machine.working.log + 1] = { text = text, data = deepcopy(data or {}) }
        end
    end
    function ctx.roll(key, tens, ones)
        if type(key) ~= "string" or key == "" then return { ok = false, reason = "roll_key_required" } end
        local cacheKey = frame.id .. ":" .. key
        if machine.rolls[cacheKey] then
            local cached = machine.rolls[cacheKey]
            return { ok = true, raw = cached.raw, tens = cached.tens, ones = cached.ones, reused = true }
        end
        if not integer(tens) or tens < 1 or tens > 6 or not integer(ones) or ones < 1 or ones > 6 then
            return { ok = false, reason = "invalid_d6" }
        end
        local record = { tens = tens, ones = ones, raw = tens * 10 + ones, frame = frame.id, key = key }
        machine.rolls[cacheKey] = record
        return { ok = true, raw = record.raw, tens = tens, ones = ones, reused = false }
    end
    function ctx.spendAmmo(key, n, unitId)
        if type(key) ~= "string" or key == "" then return { ok = false, reason = "ammo_key_required" } end
        if not integer(n) or n < 0 then return { ok = false, reason = "invalid_ammo_amount" } end
        local cacheKey = frame.id .. ":" .. key
        if machine.ammo[cacheKey] then
            local cached = machine.ammo[cacheKey]
            return { ok = true, spent = cached.spent, reused = true, unit = cached.unit }
        end
        if unitId ~= nil then
            local unit = machine.working.units and machine.working.units[unitId]
            if not unit then return { ok = false, reason = "unknown_unit" } end
            if unit.ammo ~= nil and unit.ammo < n then
                return { ok = false, reason = "insufficient_ammo", available = unit.ammo }
            end
            if unit.ammo ~= nil then unit.ammo = unit.ammo - n end
            unit.ammo_spent = (unit.ammo_spent or 0) + n
        end
        local record = { spent = n, unit = unitId, frame = frame.id, key = key }
        machine.ammo[cacheKey] = record
        return { ok = true, spent = n, reused = false, unit = unitId }
    end
    -- 通用效果落实：只改工作中的局面；根动作提交后写入外部状态，撤销用快照整体恢复。
    function ctx.apply(effects)
        if type(effects) ~= "table" then return { ok = false, reason = "effects_must_be_a_table" } end
        local state = machine.working
        state.log = state.log or {}
        for _, entry in ipairs(effects.logs or {}) do
            if type(entry) == "table" then
                state.log[#state.log + 1] = deepcopy(entry)
            else
                state.log[#state.log + 1] = { text = entry }
            end
        end
        if type(effects.units) == "table" then
            state.units = state.units or {}
            for id, patch in pairs(effects.units) do
                local unit = state.units[id]
                if not unit then
                    unit = { id = id }
                    state.units[id] = unit
                end
                for k, v in pairs(patch) do unit[k] = deepcopy(v) end
            end
        end
        if type(effects.casualties) == "table" then
            state.units = state.units or {}
            for _, item in ipairs(effects.casualties) do
                local unit = state.units[item.unit]
                if not unit then return { ok = false, reason = "unknown_unit", unit = item.unit } end
                local hits = item.hits or item.points or 0
                if unit.points ~= nil then unit.points = unit.points - hits end
                if unit.strength ~= nil then unit.strength = unit.strength - hits end
                unit.casualties = (unit.casualties or 0) + hits
            end
        end
        if type(effects.costs) == "table" then
            state.units = state.units or {}
            for _, item in ipairs(effects.costs) do
                local unit = state.units[item.unit]
                if not unit then return { ok = false, reason = "unknown_unit", unit = item.unit } end
                if item.mp ~= nil then
                    if unit.mp ~= nil then unit.mp = unit.mp - item.mp end
                    unit.mp_spent = (unit.mp_spent or 0) + item.mp
                end
                if item.ammo ~= nil then
                    if unit.ammo ~= nil then unit.ammo = unit.ammo - item.ammo end
                    unit.ammo_spent = (unit.ammo_spent or 0) + item.ammo
                end
            end
        end
        if type(effects.markers) == "table" then
            state.markers = state.markers or {}
            for _, item in ipairs(effects.markers) do
                local key = tostring(item.unit or "hex") .. ":" .. tostring(item.id or item.marker or "marker")
                if item.remove == true or item.present == false then
                    state.markers[key] = nil
                else
                    state.markers[key] = deepcopy(item)
                    state.markers[key].key = key
                end
            end
        end
        if type(effects.state) == "table" then
            for k, v in pairs(effects.state) do state[k] = deepcopy(v) end
        end
        return { ok = true }
    end
    function ctx.addLog(text, data)
        return ctx.log(text, data)
    end
    return ctx
end

local function setPendingMissing(machine, frame, list)
    local missingList = normalizeMissing(list)
    if #missingList == 0 then return false end
    -- 已补录的项不再重复索要。
    local filtered = {}
    for _, item in ipairs(missingList) do
        if frame.supplied[item.key] == nil then filtered[#filtered + 1] = item end
    end
    if #filtered == 0 then return false end
    machine.pending = {
        type = "missing",
        actionId = frame.id,
        step = frame.step,
        key = "missing:" .. frame.step,
        side = frame.side or frame.player,
        missing = filtered,
        frame_index = #machine.frames
    }
    machine.status = "waiting"
    return true
end

local function setPendingChoice(machine, frame, choice)
    local options = {}
    for i, opt in ipairs(choice.options or {}) do
        if type(opt) == "table" then
            options[i] = deepcopy(opt)
        else
            options[i] = { id = tostring(opt), label = tostring(opt) }
        end
    end
    if #options == 0 then return fail("choice_options_empty") end
    machine.pending = {
        type = "choice",
        actionId = frame.id,
        step = choice.step or frame.step,
        key = choice.key or (frame.step .. ":choice"),
        side = choice.side or frame.side or frame.player,
        options = options,
        next_step = choice.next_step,
        frame_index = #machine.frames,
        candidates = deepcopy(choice.candidates)
    }
    machine.status = "waiting"
    return nil
end

local function handleHookReturn(machine, frame, res)
    if type(res) ~= "table" then return false, res end
    if res.missing ~= nil then
        if setPendingMissing(machine, frame, res.missing) then return true, res end
    end
    if res.choice ~= nil then
        local err = setPendingChoice(machine, frame, res.choice)
        if err then return true, err end
        return true, res
    end
    if res.ok == false then return true, res end
    return false, res
end

local function abortHookFailure(session, res)
    if session and session.active then
        local abortedSeq = session.active.seq
        session.active = nil
        if session.choices and abortedSeq ~= nil then
            for i = #session.choices, 1, -1 do
                if session.choices[i].seq == abortedSeq then table.remove(session.choices, i) end
            end
        end
    end
    if type(res) ~= "table" then return fail("hook_failed") end
    local out = deepcopy(res)
    out.ok = false
    out.kind = out.kind or "failed"
    out.status = out.status or out.kind
    return out
end

local function candidateKey(c, index)
    if c.key then return c.key end
    return tostring(c.type or c.kind or "reaction") .. ":" .. tostring(c.id or c.unit or c.side or index)
end

local function candidatePriority(c)
    local t = c.type or c.kind
    if t == "opportunity_fire" or t == "fire" or t == "defensive_fire" then return 1 end
    if t == "reaction_move" or t == "move" or t == "reform" then return 2 end
    if t == "opportunity_charge" or t == "charge" then return 3 end
    return 0
end

local function collectCandidates(session, frame, hooks, ctx)
    local raw = hooks.reactions and hooks.reactions(ctx) or {}
    if type(raw) ~= "table" then return {} end
    local list = {}
    for index, c in ipairs(raw) do
        if type(c) == "table" then
            local copy = deepcopy(c)
            copy.key = candidateKey(copy, index, frame)
            copy._order = index
            local used = frame.reaction_used[copy.key] or 0
            local maxUses = copy.max_uses or 1
            if used < maxUses and not frame.reaction_declined[copy.key] then
                list[#list + 1] = copy
            end
        end
    end
    table.sort(list, function(a, b)
        local pa, pb = candidatePriority(a), candidatePriority(b)
        if pa ~= pb then return pa < pb end
        return a._order < b._order
    end)
    return list
end

local function startChild(session, parent, cand, machine)
    parent.reaction_seq = (parent.reaction_seq or 0) + 1
    if cand.required == true and cand.optional ~= true and parent._auto_candidate == cand then
        -- 自动执行的必做唯一反应也记一次使用。
        parent._auto_candidate = nil
    end
    local childId = parent.id .. ":R" .. tostring(parent.reaction_seq)
    local action = deepcopy(cand.action or {})
    action.id = action.id or childId
    if action.id == parent.id then action.id = childId end
    action.kind = cand.kind or action.kind or "reaction"
    action.player = action.player or cand.player or cand.side or parent.spec.player
    action.side = action.side or cand.side or action.player or parent.spec.side
    action.participants = action.participants or cand.participants or parent.spec.participants
    if action.target == nil then action.target = parent.spec.target end
    if action.path == nil then action.path = parent.spec.path end
    if action.time == nil then action.time = parent.spec.time end
    if action.rules_version == nil then action.rules_version = parent.spec.rules_version end
    if action.snapshot == nil then action.snapshot = parent.spec.snapshot end
    local child = newFrame(action, parent.depth + 1, parent.id, math.max(machine.seq or 0, 1))
    child.is_reaction = true
    child.reaction_meta = {
        parent = parent.id, key = cand.key, type = cand.type, option_id = cand.option_id,
        automatic = cand.automatic == true
    }
    machine.frames[#machine.frames + 1] = child
    return child
end

local function validateDeclare(frame)
    local s = frame.spec
    local miss = {}
    if not nonEmpty(s.id) then miss[#miss + 1] = { key = "id", label = "行动编号" } end
    if not nonEmpty(s.player) and not nonEmpty(s.side) then
        miss[#miss + 1] = { key = "player", label = "玩家" }
    end
    if type(s.participants) ~= "table" or #s.participants == 0 then
        miss[#miss + 1] = { key = "participants", label = "参与单位" }
    end
    if s.target == nil then miss[#miss + 1] = { key = "target", label = "目标" } end
    if type(s.path) ~= "table" then miss[#miss + 1] = { key = "path", label = "路径" } end
    if s.time == nil then miss[#miss + 1] = { key = "time", label = "时点" } end
    if not nonEmpty(s.rules_version) then miss[#miss + 1] = { key = "rules_version", label = "规则版本" } end
    return miss
end

local function parentHookAfterReaction(session, parent, childResult, machine)
    local hooks = hooksFor(session, parent)
    if hooks.afterReaction then
        local ctx = makeCtx(session, parent, machine)
        local res = hooks.afterReaction(ctx, childResult)
        machine.parent_after = deepcopy(res)
        if type(res) == "table" and res.next_step then
            parent.step = res.next_step
        else
            parent.step = "reactions"
        end
    else
        parent.step = "reactions"
    end
end

local function drive(session)
    local machine = session.active
    if not machine then return nil end
    local guard = 0
    while machine.status == "running" do
        guard = guard + 1
        assert(guard < 2000, "action state machine loop detected")
        local frame = machine.frames[#machine.frames]
        local hooks = hooksFor(session, frame)
        local ctx = makeCtx(session, frame, machine)
        if frame.step == "declare" then
            local miss = validateDeclare(frame)
            if #miss > 0 then
                if setPendingMissing(machine, frame, miss) then break end
                -- 全部缺项补录后继续。
                frame.step = "precheck"
            else
                frame.step = "precheck"
            end
        elseif frame.step == "precheck" then
            local res = nil
            if hooks.precheck then res = hooks.precheck(ctx) end
            local stopped, hookRes = handleHookReturn(machine, frame, res)
            if stopped then
                if machine.status ~= "waiting" then
                    return abortHookFailure(session, hookRes)
                end
                break
            end
            if type(hookRes) == "table" then
                frame.precheck = deepcopy(hookRes)
            end
            frame.step = "reactions"
        elseif frame.step == "reactions" then
            local cands = collectCandidates(session, frame, hooks, ctx)
            if #cands == 0 then
                frame.step = "table"
            elseif #cands == 1 and cands[1].required == true and cands[1].optional ~= true then
                local cand = cands[1]
                frame.reaction_used[cand.key] = (frame.reaction_used[cand.key] or 0) + 1
                local child = startChild(session, frame, cand, machine)
                machine.notices = machine.notices or {}
                machine.notices[#machine.notices + 1] = {
                    type = "auto_reaction", parent = frame.id, child = child.id,
                    reaction = cand.type, key = cand.key
                }
                machine.last_child = child.id
            else
                local options = {}
                for i, cand in ipairs(cands) do
                    local oid = cand.option_id or cand.id or ("reaction_" .. tostring(i))
                    options[#options + 1] = {
                        id = oid, label = cand.label or oid, side = cand.side,
                        auto = cand.required == true and true or nil
                    }
                    cand.option_id = oid
                end
                -- 可选项即便只有一个也保留放弃权；必做但多选时同样允许放弃其中一项。
                options[#options + 1] = { id = "decline", label = "放弃", decline = true }
                local err = setPendingChoice(machine, frame, {
                    step = "reaction", key = "reaction:" .. tostring(frame.reaction_seq or 0),
                    side = cands[1].side or frame.side or frame.player,
                    options = options, candidates = cands
                })
                if err then return err end
                break
            end
        elseif frame.step == "table" then
            if not frame.applied then
                local res = nil
                if hooks.apply then res = hooks.apply(ctx, frame) end
                local stopped, hookRes = handleHookReturn(machine, frame, res)
                if stopped then
                    if machine.status ~= "waiting" then
                        return abortHookFailure(session, hookRes)
                    end
                    break
                end
                frame.applied = true
                if type(res) == "table" then
                    frame.result = deepcopy(res.result or res)
                    -- 不把控制字段留进结果。
                    frame.result.missing = nil
                    frame.result.choice = nil
                else
                    frame.result = { ok = true }
                end
            end
            frame.step = "writeback"
        elseif frame.step == "writeback" then
            if frame.is_reaction then
                -- 子动作不回写外部状态；它的效果已在 working 中，父动作随后重新读取。
                local childResult = {
                    kind = "done", status = "done", actionId = frame.id,
                    result = deepcopy(frame.result or {}), reaction = true,
                    depth = frame.depth, parent_id = frame.parent_id
                }
                table.remove(machine.frames)
                local parent = machine.frames[#machine.frames]
                if not parent then
                    machine.status = "done"
                    machine.pending = nil
                    machine.result = childResult
                    session.active = nil
                    return machine.result
                end
                machine.last_child_result = deepcopy(childResult)
                machine.last_child = parent.id
                parentHookAfterReaction(session, parent, childResult, machine)
            else
                local res = nil
                if hooks.writeback then res = hooks.writeback(ctx, frame.result) end
                if type(res) == "table" and res.ok == false then
                    if setPendingMissing(machine, frame, { { key = "writeback", label = res.reason or "writeback_failed" } }) then
                        break
                    end
                end
                commitState(session.state, machine.working)
                machine.status = "done"
                machine.pending = nil
                local finalResult = {
                    kind = "done", status = "done", actionId = frame.id,
                    result = deepcopy(frame.result or {}),
                    notices = deepcopy(machine.notices or {}),
                    rolls = deepcopy(machine.rolls or {}),
                    ammo = deepcopy(machine.ammo or {}),
                    frames = #machine.frames
                }
                machine.result = finalResult
                session.history = session.history or {}
                session.choices = session.choices or {}
                session.last_result = deepcopy(finalResult)
                session.history[#session.history + 1] = {
                    id = frame.id, seq = machine.seq,
                    before = deepcopy(machine.initial),
                    result = deepcopy(finalResult),
                    log_len_before = (type(machine.initial.log) == "table") and #machine.initial.log or 0
                }
                session.active = nil
                return finalResult
            end
        else
            return fail("unknown_step:" .. tostring(frame.step))
        end
    end
    return M.result(session.active)
end

-- 公共 API -----------------------------------------------------------------

function M.newSession(state, hooks)
    assert(type(state) == "table", "state table required")
    return {
        version = 1, state = state, hooks = hooks or {},
        history = {}, active = nil, seq = 0, choices = {}, last_result = nil
    }
end

function M.register(session, kind, hooks)
    assert(type(session) == "table" and nonEmpty(kind) and type(hooks) == "table", "session, kind and hooks required")
    session.hooks = session.hooks or {}
    session.hooks[kind] = hooks
    return session
end

-- 结果快照：始终只有 done / choice / missing 三类。
function M.result(machine)
    if not machine then return nil end
    if machine.status == "done" then return deepcopy(machine.result) end
    local pending = machine.pending
    local base = {
        status = pending and pending.type or "missing",
        actionId = pending and pending.actionId or nil,
        side = pending and pending.side or nil,
        step = pending and pending.step or nil
    }
    if pending and pending.type == "choice" then
        base.kind = "choice"
        base.options = deepcopy(pending.options)
        base.key = pending.key
        base.frame_index = pending.frame_index
        return base
    end
    base.kind = "missing"
    base.missing = deepcopy(pending and pending.missing or {})
    base.key = pending and pending.key or nil
    base.frame_index = pending and pending.frame_index or nil
    return base
end

function M.current(session)
    return session and session.active or nil
end

-- 宣告并推进到下一个暂停点或完成。spec 支持可选 hooks 键（仅本动作类型内覆盖）。
function M.start(session, spec)
    if type(session) ~= "table" or type(spec) ~= "table" then return fail("session_and_spec_required") end
    if session.active then return fail("action_in_progress", { actionId = session.active.root_id }) end
    session.seq = (session.seq or 0) + 1
    local frame = newFrame(spec, 1, nil, session.seq)
    local machine = {
        seq = session.seq,
        root_id = frame.id,
        frames = { frame },
        working = deepcopy(session.state),
        initial = deepcopy(session.state),
        rolls = {}, ammo = {}, notices = {},
        status = "running", pending = nil, result = nil
    }
    frame._machine = nil
    session.active = machine
    local res = drive(session)
    if type(res) == "table" and res.ok ~= false then
        res.ok = true
        local dup = res.duplicate
        res.duplicate = dup
    end
    return res
end

function M.resume(session)
    if type(session) ~= "table" then return fail("session_required") end
    if not session.active then return M.result(session) end
    local machine = session.active
    if machine.status == "running" then return drive(session) end
    return M.result(machine)
end

-- 补齐数据：只接受待补清单内的 key；补完最后一项后自动恢复执行。
function M.supply(session, key, value)
    if type(session) ~= "table" then return fail("session_required") end
    local machine = session.active
    if not machine or not machine.pending or machine.pending.type ~= "missing" then
        return fail("no_pending_missing_data")
    end
    if value == nil or value == "" then return fail("value_required") end
    local pending = machine.pending
    local found = nil
    for i, item in ipairs(pending.missing) do
        if item.key == key then
            found = i
            break
        end
    end
    if not found then return fail("not_a_missing_item:" .. tostring(key)) end
    table.remove(pending.missing, found)
    local frame = machine.frames[pending.frame_index] or machine.frames[#machine.frames]
    frame.supplied[key] = deepcopy(value)
    if frame.step == "declare" then
        if key == "participants" then
            if type(value) == "string" then value = { value } end
            frame.spec.participants = deepcopy(value)
        elseif key == "path" then
            if type(value) == "string" then value = { value } end
            frame.spec.path = deepcopy(value)
        else
            frame.spec[key] = deepcopy(value)
            if key == "id" and nonEmpty(value) then
                frame.id = value
                if frame.depth == 1 then machine.root_id = value end
            elseif key == "player" or key == "side" then
                frame.player = frame.spec.player or frame.spec.side
                frame.side = frame.spec.side or frame.spec.player
            end
        end
    end
    if #pending.missing > 0 then
        return M.result(machine)
    end
    machine.pending = nil
    machine.status = "running"
    local res = drive(session)
    if type(res) == "table" and res.ok ~= false then res.ok = true end
    return res
end

-- 作答：同一选择同一作答方重复提交幂等；换选或换人拒绝。
function M.choose(session, optionId, by)
    if type(session) ~= "table" then return fail("session_required") end
    local machine = session.active
    if not machine then
        -- 动作已完成或等待中再次收到同一选择：幂等返回，不重做子动作。
        for i = #(session.choices or {}), 1, -1 do
            local c = session.choices[i]
            if c.option == optionId then
                if c.by == by then
                    local r = deepcopy(session.last_result or { kind = "done", status = "done" })
                    r.ok = true
                    r.kind = r.kind or "done"
                    r.status = r.status or "done"
                    r.duplicate = true
                    return r
                end
                return fail("wrong_answering_side")
            end
        end
        return fail("no_active_action")
    end
    local pending = machine.pending
    if not pending or pending.type ~= "choice" then
        -- 当前没有待决选择，但若这个选择已经提交过，仍按重复点击处理。
        for i = #(session.choices or {}), 1, -1 do
            local c = session.choices[i]
            if c.option == optionId then
                if c.by == by then
                    local r = M.result(machine)
                    r.ok = true
                    r.duplicate = true
                    return r
                end
                return fail("wrong_answering_side")
            end
        end
        return fail("no_pending_choice")
    end
    -- 已作答过同一项（例如读档后网络重发）：不重复驱动。
    if machine.last_choice and machine.last_choice.key == pending.key then
        if machine.last_choice.option == optionId and machine.last_choice.by == by then
            local r = M.result(machine)
            r.ok = true
            r.duplicate = true
            return r
        end
        return fail("already_decided", { option = machine.last_choice.option })
    end
    local frame = machine.frames[pending.frame_index] or machine.frames[#machine.frames]
    local previous = frame.decisions[pending.key]
    if previous then
        if previous.option == optionId and previous.by == by then
            local r = M.result(machine)
            r.ok = true
            r.duplicate = true
            return r
        end
        return fail("already_decided", { option = previous.option })
    end
    if by ~= pending.side then return fail("wrong_answering_side", { expected = pending.side }) end
    local selected = nil
    for _, opt in ipairs(pending.options) do
        if opt.id == optionId then selected = opt break end
    end
    if not selected then return fail("unknown_option:" .. tostring(optionId)) end
    frame.decisions[pending.key] = { option = optionId, by = by, step = pending.step }
    machine.last_choice = { key = pending.key, option = optionId, by = by }
    session.choices = session.choices or {}
    session.choices[#session.choices + 1] = {
        key = pending.key, option = optionId, by = by, actionId = pending.actionId,
        step = pending.step, seq = session.seq
    }
    machine.pending = nil
    machine.status = "running"

    if pending.step == "reaction" then
        if selected.decline then
            for _, cand in ipairs(pending.candidates or {}) do
                frame.reaction_declined[cand.key] = true
            end
            frame.step = "reactions"
        else
            local chosen = nil
            for _, cand in ipairs(pending.candidates or {}) do
                if cand.option_id == optionId then chosen = cand break end
            end
            if not chosen then return fail("reaction_option_not_found") end
            frame.reaction_used[chosen.key] = (frame.reaction_used[chosen.key] or 0) + 1
            frame.step = "reactions"
            startChild(session, frame, chosen, machine)
        end
    else
        local hooks = hooksFor(session, frame)
        if hooks.onChoice then
            local ctx = makeCtx(session, frame, machine)
            local res = hooks.onChoice(ctx, optionId, selected)
            local stopped, hookRes = handleHookReturn(machine, frame, res)
            if stopped then
                if machine.status ~= "waiting" then
                    return abortHookFailure(session, hookRes)
                end
                local r = M.result(machine)
                if type(r) == "table" then r.ok = true; r.duplicate = false end
                return r
            end
        end
        if pending.next_step then
            frame.step = pending.next_step
        elseif frame.step == "precheck_choice" or frame.step == "precheck" then
            frame.step = "reactions"
        else
            -- 表内选择等后续步骤：留在当前步骤继续由 hook 读取 ctx.decision(key)。
            frame.step = pending.after_step or frame.step
        end
    end
    local res = drive(session)
    if type(res) == "table" and res.ok ~= false then
        res.ok = true
        res.duplicate = false
    end
    return res
end

-- 撤销最近一次完整动作：整体恢复动作前快照（含子反应、伤亡、标记、消耗和日志）。
function M.undo(session)
    if type(session) ~= "table" then return fail("session_required") end
    if session.active then
        return fail("action_in_progress", { actionId = session.active.root_id })
    end
    if not session.history or #session.history == 0 then return fail("no_completed_action") end
    local record = table.remove(session.history)
    commitState(session.state, record.before)
    if session.choices then
        for i = #session.choices, 1, -1 do
            if session.choices[i].seq == record.seq then table.remove(session.choices, i) end
        end
    end
    session.last_result = nil
    return {
        ok = true, status = "done", kind = "done", undone = true, restored = true,
        actionId = record.id, history_remaining = #session.history
    }
end

function M.save(session)
    if type(session) ~= "table" then return nil end
    local active = session.active
    return {
        version = 1,
        seq = session.seq or 0,
        history = deepcopy(session.history or {}),
        choices = deepcopy(session.choices or {}),
        last_result = deepcopy(session.last_result),
        active = deepcopy(active)
    }
end

function M.load(data, state, hooks)
    if type(data) ~= "table" or type(state) ~= "table" then return nil end
    local session = {
        version = data.version or 1,
        state = state,
        hooks = hooks or {},
        history = deepcopy(data.history or {}),
        seq = data.seq or 0,
        choices = deepcopy(data.choices or {}),
        last_result = deepcopy(data.last_result),
        active = deepcopy(data.active)
    }
    return session
end

return M