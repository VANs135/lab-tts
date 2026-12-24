-- 回合流程（通规 7.0–7.6）：阶段名、闸门、推进、存档往返。
local command = dofile("core/an_xxx/rules/command.lua")
local turnFlow = dofile("tts/turn_flow.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

-- ① 建状态：默认停在初设，闸门全放行（7.0 的刚性只管开局之后的阶段）。
local state, err = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
assertTruthy(state, "new state: " .. tostring(err))
assertEq(state.phase, "command", "starts in command phase")
assertEq(state.setup, true, "starts in setup")
assertEq(turnFlow.label(state), "初设（未开局）", "setup label")
assertTruthy(turnFlow.gate(state, "move").ok, "setup allows move")
assertTruthy(turnFlow.gate(state, "fire").ok, "setup allows fire")
assertTruthy(turnFlow.gate(state, "assault").ok, "setup allows assault")

-- ② 开局：初设 → 第 1 回合指挥阶段。
local started = turnFlow.advance(command, state)
assertEq(started.ok, true, "setup advance ok")
assertEq(started.started, true, "setup advance is a start")
assertEq(state.setup, false, "setup cleared")
assertEq(state.turn, 1, "turn 1")
assertEq(state.phase, "command", "command phase after setup")
assertEq(turnFlow.label(state), "第 1 回合 · 指挥阶段", "phase label")

-- ③ 闸门：指挥阶段不能移动/射击/突击，提示里带需要哪个阶段和通规条号。
local moveGate = turnFlow.gate(state, "move")
assertEq(moveGate.ok, false, "command blocks move")
assertEq(moveGate.reason, "phase_gate", "move gate reason")
assertEq(moveGate.need, "movement", "move needs movement")
assertEq(moveGate.need_name, "机动阶段", "move need name")
assertEq(moveGate.rule, "7.2", "move rule")
assertTruthy(moveGate.message:find("机动阶段", 1, true), "move message names the phase")
local fireGate = turnFlow.gate(state, "fire")
assertEq(fireGate.ok, false, "command blocks fire")
assertEq(fireGate.rule, "7.3", "fire rule")
local assaultGate = turnFlow.gate(state, "assault")
assertEq(assaultGate.ok, false, "command blocks assault")
assertEq(assaultGate.rule, "7.4", "assault rule")

-- ④ 指挥阶段允许建 MU / 放行动签（7.1.3、7.1.4）。
assertTruthy(turnFlow.gate(state, "mu").ok, "command allows mu")
assertTruthy(turnFlow.gate(state, "chit").ok, "command allows chit")

-- ⑤ 推进到机动阶段：移动放行、射击仍被挡。
local toMove = turnFlow.advance(command, state)
assertEq(toMove.ok, true, "advance to movement")
assertEq(state.phase, "movement", "movement phase")
assertEq(toMove.phase_name, "机动阶段", "phase name")
assertTruthy(turnFlow.gate(state, "move").ok, "movement allows move")
assertEq(turnFlow.gate(state, "fire").ok, false, "movement blocks fire")
assertEq(turnFlow.gate(state, "fire").need, "fire", "movement fire need")

-- ⑥ 一整个回合推到底：火力战→突击→重整→回合结算→下一回合指挥。
turnFlow.advance(command, state)
assertEq(state.phase, "fire", "fire phase")
assertTruthy(turnFlow.gate(state, "fire").ok, "fire allows fire")
turnFlow.advance(command, state)
assertEq(state.phase, "assault", "assault phase")
turnFlow.advance(command, state)
assertEq(state.phase, "reorganization", "reorg phase")
turnFlow.advance(command, state)
assertEq(state.phase, "turn_end", "turn_end phase")
local nextTurn = turnFlow.advance(command, state)
assertEq(nextTurn.ok, true, "turn_end advances")
assertEq(state.turn, 2, "turn 2")
assertEq(state.phase, "command", "back to command")
assertEq(state.minute, 20, "time track advanced 20 minutes")

-- ⑦ 没有启用流程（旧存档/纯摆盘）时闸门一律放行。
assertTruthy(turnFlow.gate(nil, "move").ok, "nil state allows everything")
assertEq(turnFlow.label(nil), nil, "nil state has no label")

-- ⑧ 剧本结束：闸门全拒。
local ended = turnFlow.new(command, { sides = { "FR", "RU" }, setup = false })
command.finishScenario(ended, { winner = "FR" })
local endGate = turnFlow.gate(ended, "move")
assertEq(endGate.ok, false, "ended blocks move")
assertEq(endGate.reason, "scenario_ended", "ended reason")

-- ⑨ last_turn：最后一回合结算后不再自动进下一回合（7.6 由玩家判胜负）。
local lastState = turnFlow.new(command, { sides = { "FR", "RU" }, setup = false, last_turn = 1 })
command.advancePhase(lastState) -- command -> movement
command.advancePhase(lastState) -- movement -> fire
command.advancePhase(lastState) -- fire -> assault
command.advancePhase(lastState) -- assault -> reorganization
command.advancePhase(lastState) -- reorganization -> turn_end
local lastRes = turnFlow.advance(command, lastState)
assertEq(lastRes.ok, true, "last turn advance ok")
assertEq(lastRes.at_last_turn or lastState.at_last_turn, true, "last turn flagged")
assertEq(lastState.turn, 1, "last turn does not roll over")
assertEq(lastState.phase, "turn_end", "stays in turn_end")

print("  turn_flow: ok")