-- TTS 层的回合/阶段闸门（通规 7.0–7.6）。
-- core/an_xxx/rules/command.lua 已经有完整阶段机（newState/advancePhase/phaseInfo），
-- 但盘面侧一直没有接：既不显示当前阶段，也不拦"非本阶段的操作"。
-- 7.0 写得很清楚——"下列流程是刚性的，即每个行动只有在被允许时才发生"，
-- 所以这里只做两件事：把阶段显示给玩家、把不属于当前阶段的盘面动作挡回去。
-- 阶段推进本身不自动做：规则没有给"本阶段做完"的机器判据（7.3 的射击、
-- 7.4 的突击都要玩家逐次结算），所以由玩家点按钮推进。
local M = {}

M.PHASES = { "command", "movement", "fire", "assault", "reorganization", "turn_end" }
M.PHASE_NAMES = {
    command = "指挥阶段", movement = "机动阶段", fire = "火力战阶段",
    assault = "突击阶段", reorganization = "重整阶段", turn_end = "回合结算阶段",
}
-- 盘面动作 → 允许它发生的阶段；条号写在提示里，玩家能直接回查原文。
M.ACTION_PHASES = {
    move = { phase = "movement", rule = "7.2" },
    fire = { phase = "fire", rule = "7.3" },
    assault = { phase = "assault", rule = "7.4" },
    mu = { phase = "command", rule = "7.1.3" },
    chit = { phase = "command", rule = "7.1.4" },
    reorganize = { phase = "reorganization", rule = "7.5" },
}
-- 初设/摆盘：剧本开打之前没有阶段，全部放行。
M.SETUP = "setup"

local function fail(reason, extra)
    local out = { ok = false, status = "blocked", reason = reason }
    for k, v in pairs(extra or {}) do out[k] = v end
    return out
end

function M.phaseName(phase)
    return M.PHASE_NAMES[phase] or tostring(phase)
end

-- 玩家看得懂的阶段标题："第 3 回合 · 机动阶段"
function M.label(state)
    if type(state) ~= "table" then return nil end
    if state.setup then return "初设（未开局）" end
    local turn = state.turn or 1
    return string.format("第 %d 回合 · %s", turn, M.phaseName(state.phase))
end

function M.isSetup(state)
    return type(state) == "table" and state.setup == true
end

-- 建状态：直接复用 command.newState，只补 setup 标记。
function M.new(command, opts)
    opts = type(opts) == "table" and opts or {}
    if type(command) ~= "table" or type(command.newState) ~= "function" then
        return nil, "command module missing"
    end
    local ok, state = pcall(command.newState, opts)
    if not ok or type(state) ~= "table" then
        return nil, tostring(state)
    end
    -- 默认停在初设：玩家先把算子摆好，再点"开始第 1 回合"。
    state.setup = opts.setup ~= false
    return state
end

function M.info(command, state)
    if type(state) ~= "table" then
        return { ok = true, enabled = false }
    end
    local base = { ok = true, enabled = true, setup = state.setup == true,
        turn = state.turn, phase = state.phase, label = M.label(state) }
    if type(command) == "table" and type(command.phaseInfo) == "function" and not state.setup then
        local ok, info = pcall(command.phaseInfo, state)
        if ok and type(info) == "table" then
            for k, v in pairs(info) do
                if base[k] == nil then base[k] = v end
            end
            if base.phase_name == nil then base.phase_name = M.phaseName(state.phase) end
        end
    end
    return base
end

-- 阶段闸门。state 为空 = 这一局没启用流程，放行（旧存档、单测、自由摆盘）。
function M.gate(state, kind)
    if type(state) ~= "table" then
        return { ok = true }
    end
    if state.ended then
        return fail("scenario_ended", { message = "剧本已结束（7.6），不再接受盘面操作" })
    end
    if state.setup then
        return { ok = true, setup = true }
    end
    local spec = M.ACTION_PHASES[kind]
    if not spec then
        return { ok = true }
    end
    if state.phase == spec.phase then
        return { ok = true }
    end
    return fail("phase_gate", {
        need = spec.phase,
        need_name = M.phaseName(spec.phase),
        current = state.phase,
        current_name = M.phaseName(state.phase),
        turn = state.turn,
        rule = spec.rule,
        message = string.format("现在是第 %d 回合%s，%s只在%s进行（通规 %s）",
            state.turn or 1, M.phaseName(state.phase),
            kind == "move" and "移动" or (kind == "fire" and "射击"
                or (kind == "assault" and "突击" or "该操作")),
            M.phaseName(spec.phase), spec.rule),
    })
end

-- 推进一个阶段；返回给面板/日志用的结果。命令模块负责回合与时钟，
-- 这里只把"下一阶段叫什么"翻成人话，并把阶段末的收尾动作交给调用方（onAdvance）。
function M.advance(command, state, opts)
    opts = opts or {}
    if type(state) ~= "table" then
        return fail("turn state missing")
    end
    if state.setup then
        -- 初设结束＝进入第 1 回合指挥阶段（7.1）。这不是"推进阶段"，
        -- 而是开局，所以单独处理，不走 advancePhase。
        state.setup = false
        if state.phase ~= M.PHASES[1] then
            state.phase = M.PHASES[1]
            state.phase_index = 1
        end
        return { ok = true, status = "ok", started = true, turn = state.turn,
            phase = state.phase, phase_name = M.phaseName(state.phase),
            label = M.label(state), events = { "scenario_started" } }
    end
    if type(command) ~= "table" or type(command.advancePhase) ~= "function" then
        return fail("command module missing")
    end
    local ok, res = pcall(command.advancePhase, state, { no_auto_reset = opts.no_auto_reset })
    if not ok or type(res) ~= "table" then
        return fail(tostring(res))
    end
    if res.ok == false then
        return res
    end
    res.phase_name = M.phaseName(state.phase)
    res.label = M.label(state)
    res.next_label = M.label(state)
    return res
end

-- 管理员手动设定阶段：只改阶段指针，不结算阶段末、不推时钟。
-- 规则没有"跳阶段"的结算口径，所以这里不替玩家结算任何东西，只让盘面对上当前的阶段。
function M.setPhase(command, state, phase)
    if type(state) ~= "table" then
        return fail("turn state missing")
    end
    if state.ended then
        return fail("scenario_ended")
    end
    local index = nil
    for i, name in ipairs(M.PHASES) do
        if name == phase then index = i end
    end
    if index == nil then
        return fail("unknown_phase " .. tostring(phase), { phases = M.PHASES })
    end
    local before = state.phase
    local was_setup = state.setup == true
    state.setup = false
    state.phase = phase
    state.phase_index = index
    return { ok = true, status = "ok", previous = before, previous_name = M.phaseName(before),
        phase = phase, phase_name = M.phaseName(phase), from_setup = was_setup, label = M.label(state) }
end

return M