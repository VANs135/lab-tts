-- Issue #25：真实 TTS 事件适配层（坐标、选子、落子、逐格移动、绑定、存读）。
-- 全部使用虚构 GUID 与合成图板锚点，不读真实存档、不写任何存档文件。
local coords = dofile("tts/coords.lua")
local adapterModule = dofile("tts/adapter.lua")
local roster = dofile("titles/moscowa/bindings/roster.lua")
local fixtures = dofile("titles/moscowa/bindings/fixtures/fictional.lua")

local function near(a, b, eps, msg)
    assert(type(a) == "number" and type(b) == "number", msg .. ": number expected")
    assert(math.abs(a - b) <= (eps or 1e-6), msg .. ": expected " .. tostring(b) .. ", got " .. tostring(a))
end

local function eq(got, want, msg)
    assert(got == want, msg .. ": expected " .. tostring(want) .. ", got " .. tostring(got))
end

local function yes(v, msg)
    assert(v, msg)
end

-- 格网常量取自 titles/moscowa/map/README.md；图面 13000×8419，尖顶六角格。
local G = {
    ox = 138.1236,
    oy = 12813.3178,
    col = 121.5,
    row = 105.22208655980927,
    radius = 70.14805770653952,
    half = 60.75,
    colMin = 1,
    colMax = 68,
    rowMin = 0,
    rowMax = 120,
    edgeTolerance = 0.75,
}

-- 虚构图板摆放：绕世界 Y 轴旋转 25°、缩放 0.5、平移到 (3000, -1200)。
-- 图像 x 向右 = 世界 +x 轴方向；图像 y 向下 = 图板局部 -z。
local BOARD = { cos = 0.9063077870366499, sin = 0.42261826174069944, scale = 0.5, tx = 3000, tz = -1200 }
local function boardWorld(u, v)
    local lx = BOARD.scale * u
    local lz = -BOARD.scale * v
    return {
        x = BOARD.tx + BOARD.cos * lx + BOARD.sin * lz,
        z = BOARD.tz - BOARD.sin * lx + BOARD.cos * lz,
    }
end

local function worldAt(hex)
    local c = coords.hexCenter(hex, G)
    assert(c, "hex center required: " .. tostring(hex))
    return boardWorld(c.x, c.y)
end

-- ① 坐标换算：至少三个不共线锚点 -> 世界 -> 图面/图板局部 -> 格号 --------------

local anchorHexes = { "006.010", "040.005", "025.090" }
local anchors = {}
for _, hex in ipairs(anchorHexes) do
    anchors[#anchors + 1] = { hex = hex, world = worldAt(hex) }
end
local tf = coords.affine(anchors, G)
yes(tf.ok, "three non-collinear anchors must calibrate: " .. tostring(tf.reason))
near(tf.residuals, 0, 1e-6, "anchor residuals")

-- 三点共线不得得到伪变换。
local collinear = coords.affine({
    { hex = "006.010", world = worldAt("006.010") },
    { hex = "007.010", world = worldAt("007.010") },
    { hex = "008.010", world = worldAt("008.010") },
}, G)
yes(not collinear.ok and collinear.reason == "anchors are collinear", "collinear anchors refused")

-- 中心、四角、跨缝邻格都走同一条 世界 -> 图板局部 -> 格号 路径。
local samples = {
    "034.060", -- 图中心
    "001.000", -- 左上角
    "068.000", -- 右上角
    "001.120", -- 左下角
    "068.120", -- 右下角
    "034.030", -- 拼缝西侧
    "035.030", -- 拼缝东侧
    "034.030", -- 拼缝邻格，稍后再按邻接查
}
for i, hex in ipairs(samples) do
    if i ~= #samples then
        local world = worldAt(hex)
        local img = coords.worldToImage(world, tf)
        near(img.x, coords.hexCenter(hex, G).x, 1e-5, "world -> image x " .. hex)
        near(img.y, coords.hexCenter(hex, G).y, 1e-5, "world -> image y " .. hex)
        local located = coords.worldToHex(world, tf, G)
        yes(located.ok and located.hex == hex and not located.ambiguous, "world -> hex " .. hex)
        eq(located.hex, hex, "located hex")
    end
end
yes(coords.adjacent("034.030", "035.030", G), "跨缝 E/W 邻格")
yes(coords.adjacent("034.030", "035.031", G), "跨缝 SE/NW 邻格")
yes(not coords.adjacent("034.030", "036.030", G), "跨缝两格以上不相邻")
local seamRoute = coords.route("034.030", "036.031", G)
yes(seamRoute.ok and seamRoute.steps == 2 and seamRoute.route[1] == "034.030" and seamRoute.route[3] == "036.031",
    "跨缝最短路线连续经过邻格")

-- 格边中点必须标记不明确并给出两个候选，不擅自猜格。
local c1 = coords.hexCenter("034.030", G)
local c2 = coords.hexCenter("035.030", G)
local midWorld = boardWorld((c1.x + c2.x) / 2, (c1.y + c2.y) / 2)
local mid = coords.worldToHex(midWorld, tf, G)
yes(mid.ok and mid.ambiguous, "格边中点应提示不明确")
assert(#mid.candidates == 2, "格边中点应有两个候选格")
yes((mid.candidates[1] == "034.030" and mid.candidates[2] == "035.030")
    or (mid.candidates[1] == "035.030" and mid.candidates[2] == "034.030"), "候选为拼缝两侧邻格")

-- 图外坐标不返回格号。
local outside = coords.worldToHex({ x = 999999, z = 999999 }, tf, G)
yes(not outside.ok, "图外世界坐标不得换算为格号")

-- ② 事件顺序重放：选子不是宣告、自由摆放不触发战斗 ----------------------------

local objects = {}
local runtime = { broadcasts = {}, placed = {} }
function runtime.getObject(guid)
    return objects[guid]
end
function runtime.broadcast(text)
    runtime.broadcasts[#runtime.broadcasts + 1] = text
end
function runtime.place(guid, world, hex)
    runtime.placed[#runtime.placed + 1] = { guid = guid, world = { x = world.x, z = world.z }, hex = hex }
    if objects[guid] then
        objects[guid]._world = world
    end
end

local function makeObject(guid, world)
    local o = { guid = guid, _world = world }
    function o:getGUID()
        return guid
    end
    function o:getPosition()
        return self._world
    end
    return o
end
for _, bind in ipairs(fixtures.binds) do
    objects[bind.guid] = makeObject(bind.guid, { x = 0, z = 0 })
end
objects["tst-guid-99"] = makeObject("tst-guid-99", { x = 0, z = 0 })

local stepCalls = {}
local reactionOnCall = {}
local function onMoveStep(step, _adapter)
    stepCalls[#stepCalls + 1] = step
    local reaction = reactionOnCall[#stepCalls]
    reactionOnCall[#stepCalls] = nil
    return reaction
end

local r = roster.new(fixtures.units)
local initialPositions = {
    ["tst-guid-01"] = "010.010",
    ["tst-guid-06"] = "010.010",
}
local adapter = adapterModule.new({
    coords = coords,
    grid = G,
    anchors = anchors,
    roster = roster,
    state = r,
    runtime = runtime,
    positions = initialPositions,
    onMoveStep = onMoveStep,
})
for _, bind in ipairs(fixtures.binds) do
    yes(adapter:bind(bind.guid, bind.instance).ok, "fixture bind failed")
end

-- 拾起只记录选中堆叠，不创建行动、不宣告。
local picked = adapter:onPickUp("FR", objects["tst-guid-01"])
yes(picked.ok and picked.kind == "select" and picked.declared == false, "pickup is selection, not declaration")
eq(picked.selected.hex, "010.010", "selected hex")
eq(picked.selected.count, 2, "selected stack includes both units at hex")
eq(#picked.selected.unitIds, 2, "selected stack unit ids")
yes(adapter.action == nil, "pickup must not create action")
eq(#stepCalls, 0, "pickup must not enter move state machine")
eq(#runtime.placed, 0, "pickup must not snap object")

-- 自由摆放：没有宣告行动时拖子只同步位置，不触发机会射击、不进入战斗、不调规则回调。
objects["tst-guid-01"]._world = worldAt("011.011")
local free = adapter:onDrop("FR", objects["tst-guid-01"])
yes(free.ok and free.kind == "free" and free.free, "free placement kind")
eq(free.from, "010.010", "free placement from")
eq(free.to, "011.011", "free placement to")
eq(free.changed, true, "free placement changed position")
eq(free.triggeredOpportunity, false, "free placement must not trigger opportunity fire")
eq(free.opportunityFire, false, "free placement opportunityFire flag")
eq(free.combat, false, "free placement must not trigger combat")
eq(free.declared, false, "free placement not declared")
eq(free.enteredStateMachine, false, "free placement stays out of action state machine")
eq(adapter.positions["tst-guid-01"], "011.011", "position index synced")
yes(not adapter.stacks["010.010"] or #adapter.stacks["010.010"] == 1, "old hex stack refreshed")
eq(#adapter.stacks["011.011"], 1, "new hex stack refreshed")
eq(#stepCalls, 0, "free placement must not invoke move step callback")
-- 自由摆放也要吸附：算子停在半格上会让后续按格判定全部跟着歪。
eq(#runtime.placed, 1, "free placement snaps object to hex center")
eq(runtime.placed[1].hex, "011.011", "free placement snap hex")

-- ③ 宣告移动后，落子事件区分移动并进入状态机 -------------------------------

local declared = adapter:declareMove("FR", { id = "tst-move-01", guid = "tst-guid-01" })
yes(declared.ok and declared.declared and declared.kind == "declare", "move declared")
eq(declared.status, "declared", "declared status")
eq(declared.from, "011.011", "declared starting hex")

-- 相邻格落子：进入移动状态机并走一步。
objects["tst-guid-01"]._world = worldAt("012.012")
local stepDrop = adapter:onDrop("FR", objects["tst-guid-01"])
yes(stepDrop.ok and stepDrop.kind == "move", "declared move drop is move, not free")
eq(stepDrop.declared, true, "move drop declared")
eq(stepDrop.enteredStateMachine, true, "move drop enters state machine")
eq(stepDrop.from, "011.011", "move step from")
eq(stepDrop.to, "012.012", "move step to")
eq(stepDrop.status, "moving", "move state machine status")
eq(stepDrop.changed, true, "move step changed")
eq(stepDrop.step, 1, "move step count")
eq(#stepCalls, 1, "move step callback invoked once")
eq(stepCalls[1].from, "011.011", "callback from")
eq(stepCalls[1].to, "012.012", "callback to")
eq(stepCalls[1].timing, "enter", "callback timing enter")
eq(stepCalls[1].triggeredOpportunity, false, "entering ordinary zone does not itself trigger opportunity fire")
eq(#runtime.placed, 2, "move step snapped object to hex center")
eq(runtime.placed[#runtime.placed].hex, "012.012", "snap hex")

-- 跨格远投：不直接猜路线，给预览路线并要求确认；局面位置暂不变。
objects["tst-guid-01"]._world = worldAt("014.014")
local preview = adapter:onDrop("FR", objects["tst-guid-01"])
yes(preview.ok and preview.kind == "preview" and preview.needsConfirm, "far drop must preview route")
eq(preview.from, "012.012", "preview from")
eq(preview.to, "014.014", "preview to")
assert(type(preview.route) == "table" and #preview.route >= 3, "preview gives contiguous route")
eq(preview.route[1], "012.012", "route starts at current hex")
eq(preview.route[#preview.route], "014.014", "route ends at target hex")
for i = 2, #preview.route do
    yes(coords.adjacent(preview.route[i - 1], preview.route[i], G), "preview route must be adjacent step by step")
end
eq(adapter.positions["tst-guid-01"], "012.012", "preview does not commit position")
eq(#stepCalls, 1, "preview does not advance state machine yet")
assert(#runtime.placed >= 2 and runtime.placed[#runtime.placed].hex == "012.012", "preview restores object to current hex")

-- 反应在路线第 2 步插入：状态机停在 interrupted，保留等待中的决定与骰点。
local pendingReaction = { id = "tst-react-01", step = "reaction.19.7", side = "RU", roll = 43, decision = "resist" }
reactionOnCall[2] = { pending = pendingReaction, triggeredOpportunity = false }
local confirmed = adapter:confirmRoute()
yes(confirmed.ok and confirmed.kind == "move.route" and confirmed.confirmed, "route confirmed")
eq(confirmed.interrupted, true, "reaction interrupts route at correct step")
eq(confirmed.status, "interrupted", "state machine interrupted")
yes(confirmed.pending ~= nil and confirmed.pending.id == "tst-react-01" and confirmed.pending.roll == 43,
    "pending reaction and roll retained")
eq(#stepCalls, 2, "route stopped at interrupting step")
yes(confirmed.to ~= "014.014", "route did not run past interruption")
eq(adapter.positions["tst-guid-01"], confirmed.to, "position matches interrupted step")

-- 存档 -> 读档：位置、选中、进行中的行动、等待中的决定与骰点、日志都回来。
local saved = adapter:onSave()
eq(type(saved), "string", "onSave returns serialized string")
yes(saved:find("tst-move-01", 1, true) ~= nil, "save includes active action id")
yes(saved:find("tst-react-01", 1, true) ~= nil, "save includes pending reaction")
yes(#runtime.broadcasts > 0, "public logs broadcast")

local freshRoster = roster.new(fixtures.units)
local freshRuntime = { broadcasts = {}, placed = {} }
function freshRuntime.getObject(guid)
    return objects[guid]
end
function freshRuntime.broadcast(text)
    freshRuntime.broadcasts[#freshRuntime.broadcasts + 1] = text
end
function freshRuntime.place(guid, world, hex)
    freshRuntime.placed[#freshRuntime.placed + 1] = { guid = guid, world = world, hex = hex }
end
local restored = adapterModule.new({
    coords = coords,
    grid = G,
    anchors = anchors,
    roster = roster,
    state = freshRoster,
    runtime = freshRuntime,
})
local loaded = restored:onLoad(saved)
yes(loaded.ok and loaded.restored, "onLoad restored adapter state: " .. tostring(loaded.reason))
eq(restored.positions["tst-guid-01"], confirmed.to, "position restored")
eq(restored.positions["tst-guid-06"], "010.010", "other position restored")
yes(restored.action ~= nil and restored.action.id == "tst-move-01", "active action restored")
eq(restored.action.status, "interrupted", "interrupted status restored")
yes(restored.action.pending ~= nil and restored.action.pending.roll == 43, "pending reaction restored")
eq(restored.action.pending.decision, "resist", "pending decision restored")
yes(restored.selected ~= nil and restored.selected.hex == confirmed.to, "selected stack restored")
local restoredLogs = restored:logEntries()
yes(restoredLogs[#restoredLogs].event == "load", "load recorded in public log")
eq(roster.resolve(freshRoster, "tst-guid-01").id, "tst-FR-101/regiment", "roster binding restored")
eq(roster.instance(freshRoster, "tst-FR-101/regiment").strength, 12, "unit state restored")
eq(loaded.actionId, "tst-move-01", "load result reports action")

-- 读档后继续反应后的路线：恢复移动，再走相邻格并结束。
local resumed = restored:resumeMove()
yes(resumed.ok and resumed.status == "moving", "resume after interruption")
local cur = restored.positions["tst-guid-01"]
local nextHex = coords.neighbor(cur, "E", G)
yes(nextHex ~= nil, "adjacent next hex")
objects["tst-guid-01"]._world = worldAt(nextHex)
local afterResume = restored:onDrop("FR", objects["tst-guid-01"])
yes(afterResume.ok and afterResume.kind == "move" and afterResume.changed, "move resumes after load")
eq(afterResume.to, nextHex, "resumed move target")
eq(afterResume.status, "moving", "state machine keeps moving")
local finished = restored:finishMove()
yes(finished.ok and finished.status == "done", "finish move")

-- 读档时桌面物件缺失：报告绑定异常，保留绑定与局面，不偷偷清掉。
local missingRuntime = {
    broadcasts = {},
    placed = {},
    getObject = function()
        return nil
    end,
    broadcast = function() end,
}
local missingAdapter = adapterModule.new({
    coords = coords,
    grid = G,
    anchors = anchors,
    roster = roster,
    state = roster.new(fixtures.units),
    runtime = missingRuntime,
})
local missingLoad = missingAdapter:onLoad(saved)
yes(missingLoad.ok and #missingLoad.issues > 0, "missing desktop objects reported as issues")
yes(roster.resolve(missingAdapter.rosterState, "tst-guid-01") ~= nil, "bindings kept for correction, not dropped")
yes(missingLoad.actionId == "tst-move-01", "state still restored for correction")
local badVersion = missingAdapter:onLoad('{"version":99}')
yes(not badVersion.ok, "unknown save version rejected without mutating state")
eq(missingAdapter.positions["tst-guid-01"], confirmed.to, "rejected load leaves state untouched")

-- ④ 格边中点＝跨格阵型：直接落格并记成两格，不再反问玩家选哪一格 ---------

-- 用另一个未宣告行动的绑定单位测试自由摆放的格边落子。
local freeGuid = "tst-guid-06"
objects[freeGuid]._world = worldAt("034.030")
local syncSeam = restored:onDrop("FR", objects[freeGuid])
-- 由于仍在 move 状态但该 GUID 不在行动参与列表，仍按自由摆放处理。
yes(syncSeam.ok and syncSeam.kind == "free" and syncSeam.to == "034.030", "non-participant drop stays free")

objects[freeGuid]._world = midWorld
local spanDrop = restored:onDrop("FR", objects[freeGuid])
yes(spanDrop.ok and spanDrop.kind == "free", "格边中点直接落格，不要求确认选哪一格")
local seamSpan = restored:spanOf(freeGuid)
yes(seamSpan ~= nil, "格边中点应记成跨格阵型")
local seamPair = { [seamSpan.a] = true, [seamSpan.b] = true }
yes(seamPair["034.030"] and seamPair["035.030"],
    "跨格应为拼缝两侧这两格，实际 " .. tostring(seamSpan.a) .. "/" .. tostring(seamSpan.b))
eq(#seamSpan.cells, 2, "跨格必须两格")

-- 落回格心：跨格记录要清掉，不能留脏数据。
objects[freeGuid]._world = worldAt("035.030")
restored:onDrop("FR", objects[freeGuid])
eq(restored.positions[freeGuid], "035.030", "格心落格")
yes(restored:spanOf(freeGuid) == nil, "回到格心应清除跨格")
yes(not restored:confirmDrop({ hex = "034.031" }).ok, "没有待确认落点时 confirmDrop 直接失败")

-- ⑤ GUID <-> 实例绑定与重绑：歧义需玩家确认，确认后保留兵力损失 ---------------

local rebindPending = restored:rebind("tst-guid-99", "tst-FR-101/regiment")
yes(not rebindPending.ok and rebindPending.requiresConfirmation, "rebinding an already bound instance requires confirmation")
yes(roster.resolve(freshRoster, "tst-guid-01") ~= nil, "pending rebind leaves old binding untouched")
local rebound = restored:rebind("tst-guid-99", "tst-FR-101/regiment", { confirm = true })
yes(rebound.ok and rebound.confirmed and rebound.preserved, "confirmed rebind succeeds and preserves state")
eq(rebound.strength, 12, "rebind preserves strength")
yes(roster.resolve(freshRoster, "tst-guid-01") == nil, "old guid released on rebind")
eq(roster.resolve(freshRoster, "tst-guid-99").id, "tst-FR-101/regiment", "new guid bound")
local newBound = restored:bind("tst-guid-08", "tst-RU-202/regiment")
yes(newBound.ok, "bind RU-202 regiment")
yes(not restored:bind("tst-guid-08", "tst-FR-101/copy-1").ok, "duplicate guid bind rejected")

-- 公开日志：事件可读，含自由摆放、移动、预览、重绑；没有存档写入接口被调用。
local events = {}
local logs = restored:logEntries()
for _, entry in ipairs(logs) do
    events[entry.event] = true
end
yes(events["drop.free"] and events["move.declare"] and events["move.step"] and events["drop.preview"]
    and events["rebind"], "public log records placement, moves, previews and rebinds")
for _, entry in ipairs(logs) do
    assert(entry.seq and entry.event, "log entry has sequence and event")
end
for _, text in ipairs(runtime.broadcasts) do
    eq(type(text), "string", "broadcast is plain text")
end

-- 未知事件名被拒绝。
local unknown = adapter:dispatch("onSomethingElse", "FR", objects["tst-guid-01"])
yes(not unknown.ok and unknown.reason:find("unknown event"), "unknown TTS event refused")

-- ⑥ 审查回归：中断门禁、终点判定、步骤日志玩家、过期路线与歧义确认物理落位 -------

local regObjects = {}
local regRuntime = { placed = {}, broadcasts = {} }
function regRuntime.getObject(guid)
    return regObjects[guid]
end
function regRuntime.broadcast(text)
    regRuntime.broadcasts[#regRuntime.broadcasts + 1] = text
end
function regRuntime.place(guid, world, hex)
    regRuntime.placed[#regRuntime.placed + 1] = { guid = guid, world = { x = world.x, z = world.z }, hex = hex }
    if regObjects[guid] then
        regObjects[guid]._world = world
    end
end
local regGuid = "tst-guid-77"
regObjects[regGuid] = makeObject(regGuid, worldAt("010.010"))
local function newRegAdapter(positions, onStep)
    return adapterModule.new({
        coords = coords,
        grid = G,
        anchors = anchors,
        runtime = regRuntime,
        positions = positions,
        onMoveStep = onStep,
    })
end

-- 移动步骤公开日志必须带行动玩家；中断期间不得继续落子推进。
local intCalls = 0
local intAdapter = newRegAdapter({ [regGuid] = "010.010" }, function(_step)
    intCalls = intCalls + 1
    if intCalls == 1 then
        return { pending = { id = "reg-react-01", roll = 43 } }
    end
end)
yes(intAdapter:declareMove("FR", { id = "reg-int", guid = regGuid, side = "FR" }).ok, "declare interrupted regression move")
regObjects[regGuid]._world = worldAt("011.011")
local intStep = intAdapter:onDrop("FR", regObjects[regGuid])
yes(intStep.ok and intStep.kind == "move" and intStep.status == "interrupted", "step interrupted by pending reaction")
local stepPlayer
for _, entry in ipairs(intAdapter:logEntries()) do
    if entry.event == "move.step" then
        stepPlayer = entry.player
    end
end
eq(stepPlayer, "FR", "move.step public log keeps player")
regObjects[regGuid]._world = worldAt("012.012")
local blocked = intAdapter:onDrop("FR", regObjects[regGuid])
yes(not blocked.ok and blocked.reason:find("interrupted"), "drop rejected while interrupted")
eq(intAdapter.positions[regGuid], "011.011", "interrupted drop does not move position")
eq(intAdapter.action.current, "011.011", "interrupted drop does not advance action")
eq(intAdapter.action.status, "interrupted", "interrupted status preserved")
eq(intCalls, 1, "interrupted drop does not invoke move step callback")
local restoredBack = regObjects[regGuid]:getPosition()
local currentWorld = worldAt("011.011")
near(restoredBack.x, currentWorld.x, 1e-5, "rejected drop returns physical object x")
near(restoredBack.z, currentWorld.z, 1e-5, "rejected drop returns physical object z")

-- 抵达声明终点后遇反应：恢复即结束，不得继续越界移动。
local destCalls = 0
local destAdapter = newRegAdapter({ [regGuid] = "010.010" }, function(_step)
    destCalls = destCalls + 1
    if destCalls == 1 then
        return { pending = { id = "reg-react-02" } }
    end
end)
yes(destAdapter:declareMove("FR", { id = "reg-dest", guid = regGuid, side = "FR", to = "011.011" }).ok,
    "declare destination regression move")
regObjects[regGuid]._world = worldAt("011.011")
local arrived = destAdapter:onDrop("FR", regObjects[regGuid])
yes(arrived.ok and arrived.status == "interrupted", "reaction interrupts arrival at destination")
local destResume = destAdapter:resumeMove()
yes(destResume.ok and destResume.status == "done", "resume at destination finishes move")
eq(destAdapter.mode, "free", "finished destination move returns to free mode")
regObjects[regGuid]._world = worldAt("012.012")
local passedEnd = destAdapter:onDrop("FR", regObjects[regGuid])
yes(passedEnd.ok and passedEnd.kind == "free" and not passedEnd.declared, "drop past finished destination is free placement")
eq(destAdapter.action.status, "done", "finished action stays done")

-- 待确认预览被新的相邻落子取代：不得确认过期路线或重复触发步骤。
local staleCalls = {}
local staleAdapter = newRegAdapter({ [regGuid] = "010.010" }, function(step)
    staleCalls[#staleCalls + 1] = step
end)
yes(staleAdapter:declareMove("FR", { id = "reg-stale", guid = regGuid, side = "FR" }).ok, "declare stale preview move")
regObjects[regGuid]._world = worldAt("012.012")
local farPreview = staleAdapter:onDrop("FR", regObjects[regGuid])
yes(farPreview.ok and farPreview.kind == "preview" and farPreview.needsConfirm, "far drop creates preview")
regObjects[regGuid]._world = worldAt("011.011")
local adjacent = staleAdapter:onDrop("FR", regObjects[regGuid])
yes(adjacent.ok and adjacent.kind == "move" and adjacent.to == "011.011", "adjacent drop supersedes preview")
eq(#staleCalls, 1, "superseded preview does not trigger extra step callback")
local staleConfirm = staleAdapter:confirmRoute()
yes(not staleConfirm.ok and staleConfirm.reason:find("no preview"), "superseded preview cannot be confirmed")

print("PASS: Issue #25 TTS adapter -- anchors/world->board->hex, selection vs declaration, free drop, move state machine, preview/interrupt, save/load, bindings")

-- Rule-backed declared moves, unlike free placement, validate map/state and spend MP.
local moraleModule=dofile("core/an_xxx/rules/morale.lua")
local ruleMove=dofile("core/an_xxx/rules/move.lua")(
    dofile("core/an_xxx/rules/formation.lua"),dofile("core/an_xxx/rules/stacking.lua"),
    moraleModule,dofile("core/an_xxx/rules/opportunity.lua")(moraleModule))
local ruleFlow=dofile("tts/move_flow.lua")
local start,nextHex,lastHex="010.010","011.011","012.012"
local known=true
local zone={}
local receipt=nil
local approval=nil
local map={
    terrain=function() return "clear" end,
    crossing=function(from,to) return {known=known,side="SE",slope=0,river=0,stream=0,bridge=0,ferry=0} end
}
local function context(_step)
    return {map=map,chart={costs={infantry={clear=2}}},zones=zone,enemy_combat_hexes={},
        stacking={existing_units={},chart={terrains={clear={max_points=6}}}},
        resolution=receipt,approval=approval}
end
local function newRuleAdapter()
    return adapterModule.new({coords=coords,grid=G,anchors=anchors,runtime=regRuntime,
        positions={[regGuid]=start},ruleMove=ruleFlow,move=ruleMove,moveContext=context,
        ruleUnits={[regGuid]={id="test-unit",arm="infantry",side="FR",formation="column",
            state="good",facing="SE",remaining_mp=3,points=3,hex=start}}})
end
local ruleAdapter=newRuleAdapter()
assert(ruleAdapter:declareMove("FR",{id="rule-motion",guid=regGuid,side="FR"}).ok)
local function dropAt(instance,player,hex)
    regObjects[regGuid]._world=worldAt(hex)
    return instance:onDrop(player,regObjects[regGuid])
end
-- #212: a player drop must expose the real choice even outside the highlight.
do
    local ui=dofile("tts/assembly.lua")
    local ad=newRuleAdapter()
    local panel={adapter=ad,showPhase=function(self) self.screen=ui.phaseResult(self) end,
        authorizeClick=function(_,side,e) return {ok=side=="FR" and e.player_color=="Blue"} end,
        _broadcast=function() end}
    ad.panel=panel
    local function click(value,player)
        return ui.onButtonClick(panel,player or "Blue",value,"labBtn1")
    end
    local function attempt()
        ad.reach={guid=regGuid,from=nextHex,hexes={},list={},budget=1}
        local result=dropAt(ad,"Blue",lastHex)
        assert(not result.ok and result.kind=="choice",result.reason)
        assert(ad.positions[regGuid]==nextHex and ad.ruleUnits[regGuid].remaining_mp==1)
        return panel.screen.buttons
    end
    assert(ad:declareMove("Blue",{id="choice",guid=regGuid,side="FR"}).ok)
    assert(dropAt(ad,"Blue",nextHex).ok)
    local first=attempt()
    assert(not click(first[2].value,"Red").ok)
    assert(click(first[1].value).cancelled and not ad.limitChoice)
    local second=attempt()
    assert(not click(first[2].value).ok)
    assert(click(second[2].value).ok)
    assert(not click(second[2].value).ok)
    assert(ad.positions[regGuid]==lastHex and ad.ruleUnits[regGuid].remaining_mp==-1)
    local denied=newRuleAdapter()
    denied.panel=panel
    denied.opts.entryDenied=function() return {rule="test"} end
    assert(denied:declareMove("Blue",{id="deny",guid=regGuid,side="FR"}).ok)
    denied.reach={guid=regGuid,from=start,hexes={},list={}}
    assert(not dropAt(denied,"Blue",nextHex).ok and not denied.limitChoice)
    assert(denied.positions[regGuid]==start and denied.ruleUnits[regGuid].remaining_mp==3)
    local stacked=newRuleAdapter()
    stacked.panel=panel
    panel.adapter=stacked
    local occupant={id="original",arm="infantry",points=4,state="good",formation="column",side="FR"}
    stacked.opts.moveContext=function(request)
        local ctx=context(request)
        ctx.stacking.existing_units={occupant}
        return ctx
    end
    assert(stacked:declareMove("Blue",{id="stack",guid=regGuid,side="FR"}).ok)
    local function stackChoice()
        local res=dropAt(stacked,"Blue",nextHex)
        assert(not res.ok and res.kind=="choice",res.reason)
        assert(panel.screen.text:find("堆叠超限",1,true))
        return panel.screen.buttons
    end
    assert(click(stackChoice()[1].value).cancelled)
    local pending=stackChoice()
    occupant.id="replacement"
    assert(not click(pending[2].value).ok,"different stack with same total requires fresh consent")
    assert(stacked.positions[regGuid]==start and stacked.ruleUnits[regGuid].remaining_mp==3)
    local confirmed=stackChoice()
    assert(click(confirmed[2].value).ok and not click(confirmed[2].value).ok)
    assert(stacked.positions[regGuid]==nextHex and stacked.ruleUnits[regGuid].remaining_mp==1)
    print("PASS #212 stack limit cancel, changed occupants and single debit")
    print("PASS #212 movement limit prompt, cancel, wrong player, stale and duplicate buttons, denied hex")
end
local deadAdapter=newRuleAdapter()
deadAdapter.ruleUnits[regGuid].points=0
local deadDeclaration=deadAdapter:declareMove("FR",{id="dead-unit",guid=regGuid,side="FR"})
assert(not deadDeclaration.ok and deadDeclaration.reason=="destroyed counter cannot declare move")
local deadMove=dropAt(deadAdapter,"FR",nextHex)
assert(not deadMove.ok and deadMove.reason=="destroyed counter must be removed off map")
assert(deadAdapter.positions[regGuid]==start and deadAdapter.ruleUnits[regGuid].remaining_mp==3)
known=false
local unknownRule=dropAt(ruleAdapter,"FR",nextHex)
assert(not unknownRule.ok and unknownRule.kind=="missing")
assert(ruleAdapter.positions[regGuid]==start and ruleAdapter.ruleUnits[regGuid].remaining_mp==3)
known=true
assert(not dropAt(ruleAdapter,"RU",nextHex).ok)
local firstRule=dropAt(ruleAdapter,"FR",nextHex)
assert(firstRule.ok and ruleAdapter.ruleUnits[regGuid].remaining_mp==1 and ruleAdapter.positions[regGuid]==nextHex)
local save=ruleAdapter:onSave()
local restoredRule=newRuleAdapter()
assert(restoredRule:onLoad(save).ok and restoredRule.ruleUnits[regGuid].remaining_mp==1)
local budget=dropAt(restoredRule,"FR",lastHex)
assert(not budget.ok and budget.kind=="choice" and restoredRule.positions[regGuid]==nextHex)
approval={actionId="rule-motion",step=2,from=nextHex,to=lastHex,player="FR",shortfall=1,reason="synthetic override"}
local secondRule=dropAt(restoredRule,"FR",lastHex)
assert(secondRule.ok and restoredRule.ruleUnits[regGuid].remaining_mp==-1)
assert(secondRule.steps[1].rule.override_reason=="synthetic override")
-- A reaction or morale choice must not silently spend movement or advance position.
approval=nil
zone={{unit={id="enemy"},side="RU",hex=start,arm="infantry"}}
local reactionAdapter=newRuleAdapter()
assert(reactionAdapter:declareMove("FR",{id="rule-react",guid=regGuid,side="FR"}).ok)
local pendingRule=dropAt(reactionAdapter,"FR",nextHex)
assert(not pendingRule.ok and pendingRule.reason=="reaction_or_morale_pending")
assert(reactionAdapter.positions[regGuid]==start and reactionAdapter.ruleUnits[regGuid].remaining_mp==3)
receipt={actionId="rule-react",step=1,from=start,to=nextHex,completed=true,allow_move=true,evidence="synthetic settled reaction"}
assert(dropAt(reactionAdapter,"FR",nextHex).ok)
assert(reactionAdapter.ruleUnits[regGuid].remaining_mp==1)
-- Entering a zone stops declared movement even when no destination was stated.
receipt=nil; zone={{unit={id="enemy"},side="RU",hex=nextHex,arm="infantry"}}
local stopAdapter=newRuleAdapter()
assert(stopAdapter:declareMove("FR",{id="rule-stop",guid=regGuid,side="FR"}).ok)
local stopped=dropAt(stopAdapter,"FR",nextHex)
assert(stopped.ok and stopped.status=="done")
print("PASS rule-backed move: missing/current state, player, MP, override receipt, save/load, reaction gate and stop")

-- 12.6.7：多格横队在图包里是一个算子压格边，必须能带着两格走一步；
-- 只有一格贴敌时冲进可在影响区内不停，资格不够就按普通移动停。
local spanMate="011.010"
local lineUnit={id="line-unit",arm="infantry",side="FR",formation="line",state="good",
    facing="SE",remaining_mp=6,points=6,hex=start,cells={start,spanMate}}
local function lineStep(actionId)
    return {actionId=actionId,player="FR",side="FR",guid=regGuid,from=start,to=nextHex,step=1}
end
zone={{unit={id="enemy"},side="RU",hex=nextHex,arm="infantry"}}
receipt=nil; approval=nil
local lineCtx=context(nil)
lineCtx.impetus={cells=2,engaged_cells=1,engaged_after=1}
local impetusRun=ruleFlow.prepare(ruleMove,lineStep("line-impetus"),lineUnit,lineCtx)
assert(impetusRun.ok and impetusRun.stopped==false,"12.6.7 冲进在影响区内不停")
local plainCtx=context(nil)
local plainRun=ruleFlow.prepare(ruleMove,lineStep("line-plain"),lineUnit,plainCtx)
assert(plainRun.ok and plainRun.stopped==true,"没有冲进资格时进入影响区必停")
local oneCellCtx=context(nil)
oneCellCtx.impetus={cells=1,engaged_cells=1,engaged_after=1}
local oneCellUnit={id="line-unit",arm="infantry",side="FR",formation="line",state="good",
    facing="SE",remaining_mp=6,points=6,hex=start}
assert(ruleFlow.prepare(ruleMove,lineStep("line-single"),oneCellUnit,oneCellCtx).stopped==true,
    "单格横队没有冲进例外")
local squareUnit={id="square-unit",arm="infantry",side="FR",formation="square",state="good",
    facing="SE",remaining_mp=6,points=6,hex=start,cells={start,spanMate}}
local squareRun=ruleFlow.prepare(ruleMove,lineStep("square-multi"),squareUnit,context(nil))
assert(not squareRun.ok and squareRun.reason=="single_hex_unit_data_required",
    "非横队的多格数据仍按单格要求处理")
print("PASS 12.6.7 line impetus: multi-cell line moves a step, one engaged cell keeps it rolling in ZOI")

-- 9.2.1 回旋：盘面把"挪到斜对格"拆成经过中间格的两段，移动计划按两段累加扣 MP。
local wheelUnit={id="line-wheel",arm="infantry",side="FR",formation="line",state="good",
    facing="SE",remaining_mp=10,points=6,hex=start}
wheelUnit.cells={start,nextHex}
receipt=nil; approval=nil; zone={}
local wheelCtx=context(nil)
wheelCtx.path={nextHex,lastHex}
local wheelStep={actionId="line-wheel",player="FR",side="FR",guid=regGuid,from=start,to=lastHex,step=1}
local wheelRun=ruleFlow.prepare(ruleMove,wheelStep,wheelUnit,wheelCtx)
assert(wheelRun.ok, "回旋应被受理：" .. tostring(wheelRun.reason))
assert(wheelRun.after.hex==lastHex, "回旋应落到斜对格")
assert(wheelRun.spent==6, "两段各 3（平地 2 + 12.6.4 横队 +1），实际 " .. tostring(wheelRun.spent))
print("PASS 9.2.1 wheel: two legs cost two steps of MP")

-- 12.3.7 / 12.6.4.3：多格骑兵横队在盘面上原地转 90° 变连纵队（每格不超过 4 点），
-- 移动开始先付 1MP 连半回旋，和地形 MP 一起在首步扣；每格超过 4 点则不许这样变阵。
local formationModule = dofile("core/an_xxx/rules/formation.lua")
local cavChart = { rows = {
    { unit_type = "步兵", cost = "1" }, { unit_type = "炮兵(18.2)", cost = "2^1" },
    { unit_type = "骑兵", cost = "3^2" },
} }
local function formationChangeHook(spec)
    local res = formationModule.changeCost({ arm = spec.arm, from = spec.from, to = spec.to,
        cells = spec.cells, cells_from = spec.cells_from, cells_to = spec.cells_to,
        extend_cost_per_cell = spec.extend_cost_per_cell,
        extend_cost_total = spec.extend_cost_total,
        points = spec.points, chart = cavChart })
    if res.status ~= "ok" then return { ok = false, reason = res.reason, detail = res } end
    return { ok = true, cost = res.cost, quarter_turn = res.quarter_turn == true,
        from = res.from, to = res.to, rule = res.rule,
        extension_cost = res.extension_cost }
end
local function cavContext(step, instance)
    local ctx = context(step)
    ctx.chart = { costs = { infantry = { clear = 2 }, cavalry = { clear = 1 } } }
    local due = instance and instance.formationPending and instance.formationPending[step and step.guid]
    if type(due) == "table" then
        ctx.formation_change = { cost = due.cost, from = due.from, to = due.to }
    end
    return ctx
end
local function newCavAdapter(points, opts)
    opts = opts or {}
    return adapterModule.new({ coords = coords, grid = G, anchors = anchors, runtime = regRuntime,
        positions = { [regGuid] = start }, ruleMove = ruleFlow, move = ruleMove,
        moveContext = cavContext, formationChange = formationChangeHook,
        terrainMoveCost = opts.terrainMoveCost,
        ruleUnits = { [regGuid] = { id = "cav-line", arm = "cavalry", side = "FR",
            formation = "line", cells = { start, nextHex }, state = "good",
            facing = { edges = { "E", "SE" } }, remaining_mp = opts.mp or 3,
            points = points, hex = start } } })
end
local cavAdapter = newCavAdapter(7)
assert(cavAdapter:_settleFormation(regGuid) == nil, "首次见到该单位按已结清处理，部署不收费")
cavAdapter.ruleUnits[regGuid].formation = "column"
local cavDue = cavAdapter:_settleFormation(regGuid)
assert(type(cavDue) == "table" and cavDue.ok == true and cavDue.cost == 1,
    "两格横队 7 点骑兵原地转 90° 只花 1MP：" .. tostring(cavDue and cavDue.reason))
assert(cavDue.quarter_turn == true, "按 12.3.7 的连半回旋处理")
cavAdapter:_queueFormationDue(regGuid, cavDue)
assert(cavAdapter:declareMove("FR", { id = "cav-wheel", guid = regGuid, side = "FR" }).ok,
    "连纵队多格骑兵仍能声明移动")
local cavStep = dropAt(cavAdapter, "FR", nextHex)
assert(cavStep.ok, "连纵队应能落一步：" .. tostring(cavStep.reason))
assert(cavAdapter.ruleUnits[regGuid].remaining_mp == 1,
    "地形 1 + 连半回旋 1 = 2，剩 1；实际 " .. tostring(cavAdapter.ruleUnits[regGuid].remaining_mp))
assert(cavAdapter.formationPending[regGuid] == nil, "付过就清账，别在下一步重复收")
-- 9 点兵力压两格 = 每格 4.5 点，12.3.7 不成立。
local heavyAdapter = newCavAdapter(9)
assert(heavyAdapter:_settleFormation(regGuid) == nil)
heavyAdapter.ruleUnits[regGuid].formation = "column"
local heavyDue = heavyAdapter:_settleFormation(regGuid)
assert(type(heavyDue) == "table" and heavyDue.ok == false
    and heavyDue.reason == "quarter_turn_exceeds_4_points_per_cell",
    "每格超过 4 点不许连半回旋：" .. tostring(heavyDue and heavyDue.reason))
print("PASS 12.3.7 quarter wheel by company: 1MP on the first step, refused above 4 points per cell")

-- 12.3.6：多格阵型之间直接变阵，占格数一起变时另付"延展/收缩通过地形"的成本。
-- 原文例：2 格横队骑兵 → 3 格连纵队 = 延展 1MP（平地）+ 连半回旋 1MP = 2MP。
local thirdHex = "013.013"
local function threeCellAdapter()
    local inst = newCavAdapter(7, { mp = 4, terrainMoveCost = function() return 1 end })
    inst.spans = { [regGuid] = { cells = { start, nextHex } } }
    return inst
end
local extAdapter = threeCellAdapter()
assert(extAdapter:_settleFormation(regGuid) == nil, "两格横队的首次基线不收费")
extAdapter.ruleUnits[regGuid].formation = "column"
extAdapter.ruleUnits[regGuid].cells = { start, nextHex, thirdHex }
extAdapter.spans[regGuid] = { cells = { start, nextHex, thirdHex } }
local extDue = extAdapter:_settleFormation(regGuid)
assert(type(extDue) == "table" and extDue.ok == true and extDue.cost == 2,
    "2 格横队→3 格连纵队 = 延展 1 + 连半回旋 1 = 2MP，实际 "
        .. tostring(extDue and (extDue.reason or extDue.cost)))
assert(extDue.extension_cost == 1, "延展部分单列 1MP，实际 " .. tostring(extDue.extension_cost))
-- 只延展不换阵（横队 2 格 → 横队 3 格）：只收延展费。
local growAdapter = threeCellAdapter()
assert(growAdapter:_settleFormation(regGuid) == nil)
growAdapter.spans[regGuid] = { cells = { start, nextHex, thirdHex } }
local growDue = growAdapter:_settleFormation(regGuid)
assert(type(growDue) == "table" and growDue.ok == true and growDue.cost == 1,
    "横队原地延展一格只收 1MP 地形成本，实际 " .. tostring(growDue and (growDue.reason or growDue.cost)))
-- 缺地形成本表就明确报缺，不拿 0 顶。
local poorAdapter = newCavAdapter(7)
poorAdapter.spans = { [regGuid] = { cells = { start, nextHex } } }
assert(poorAdapter:_settleFormation(regGuid) == nil)
poorAdapter.spans[regGuid] = { cells = { start, nextHex, thirdHex } }
local poorDue = poorAdapter:_settleFormation(regGuid)
assert(type(poorDue) == "table" and poorDue.ok == false
    and poorDue.reason == "extension_terrain_cost_missing",
    "没有地形表就不猜延展价：" .. tostring(poorDue and poorDue.reason))
print("PASS 12.3.6 combined formation change: line 2 cells -> column 3 cells pays extension + quarter wheel")

-- 12.3.1：多格阵型收缩按"最远端通过格数"计，不是每格各算一次。
-- 原文例：平地 5 格横队骑兵收缩到最左格 4MP，收缩到中央格 2MP。
local fiveCells = { "020.020", "021.021", "022.022", "023.023", "024.024" }
local function fiveCellAdapter(arm)
    local inst = newCavAdapter(16, { mp = 8, terrainMoveCost = function() return 1 end })
    inst.ruleUnits[regGuid].arm = arm or "cavalry"
    inst.ruleUnits[regGuid].cells = fiveCells
    inst.spans = { [regGuid] = { cells = fiveCells } }
    return inst
end
local leftAdapter = fiveCellAdapter()
assert(leftAdapter:_settleFormation(regGuid) == nil, "5 格横队的首次基线不收费")
leftAdapter.ruleUnits[regGuid].cells = { "020.020" }
leftAdapter.spans[regGuid] = { cells = { "020.020" } }
local leftDue = leftAdapter:_settleFormation(regGuid)
assert(type(leftDue) == "table" and leftDue.ok == true and leftDue.cost == 4,
    "5 格横队收缩到最左格 = 最右格通过 4 格 = 4MP，实际 " .. tostring(leftDue and (leftDue.reason or leftDue.cost)))
local midAdapter = fiveCellAdapter()
assert(midAdapter:_settleFormation(regGuid) == nil)
midAdapter.ruleUnits[regGuid].cells = { "022.022" }
midAdapter.spans[regGuid] = { cells = { "022.022" } }
local midDue = midAdapter:_settleFormation(regGuid)
assert(type(midDue) == "table" and midDue.ok == true and midDue.cost == 2,
    "5 格横队收缩到中央格 = 最外侧通过 2 格 = 2MP，实际 " .. tostring(midDue and (midDue.reason or midDue.cost)))
-- 步兵每格另 +1（12.3.4.1）：收缩到中央仍是两支各 2 格，取较大者 (1+1)*2 = 4MP
local infMid = fiveCellAdapter("infantry")
assert(infMid:_settleFormation(regGuid) == nil)
infMid.ruleUnits[regGuid].cells = { "022.022" }
infMid.spans[regGuid] = { cells = { "022.022" } }
local infDue = infMid:_settleFormation(regGuid)
assert(type(infDue) == "table" and infDue.ok == true and infDue.cost == 4,
    "步兵收缩到中央 = (地形 1 + 1) × 2 = 4MP，实际 " .. tostring(infDue and (infDue.reason or infDue.cost)))
print("PASS 12.3.1 contraction pays the longest chain, not the per-cell sum")

do
-- 12.8.2 / 12.8.2.1：道路纵队的延展标记每格最多 4 点步兵/骑兵，标记随算子一起走。
local roadA = "010.010"
local roadB = coords.neighbor(roadA, "E", G)
local roadC = coords.neighbor(roadB, "E", G)
local roadD = coords.neighbor(roadC, "E", G)
local function newMarchAdapter(points)
    local inst = adapterModule.new({ coords = coords, grid = G, anchors = anchors, runtime = regRuntime,
        ruleUnits = { [regGuid] = { id = "road-col", arm = "cavalry", side = "FR",
            formation = "march_column", points = points, hex = roadA, cells = { roadA, roadB },
            facing = { edges = { "E" } }, state = "good" } } })
    inst.spans = { [regGuid] = { a = roadA, b = roadB, side = "E", cells = { roadA, roadB } } }
    inst.extensions = { [regGuid] = { guids = { "mk-road-1" }, hexes = { roadC } } }
    return inst
end
local march = newMarchAdapter(9)
local grew = march:extendCells(regGuid, { roadC })
assert(grew.ok == true and grew.max_cells == 3, "9 点骑兵道路纵队至多 3 格：" .. tostring(grew.reason))
assert(#march.ruleUnits[regGuid].cells == 3, "第三格接上以后并进该单位的 cells")
local tooFar = march:extendCells(regGuid, { roadD })
assert(tooFar.ok == false and tooFar.reason == "extension_exceeds_cell_limit",
    "超过 ceil(兵力/4) 的延展整次退回：" .. tostring(tooFar.reason))
local follow = newMarchAdapter(9)
local moved = follow:_followRoadColumnMarkers(regGuid, roadA, roadB)
assert(type(moved) == "table" and #moved == 1, "道路纵队走一格，标记也走一格")
assert(follow.extensions[regGuid].hexes[1] == coords.neighbor(roadC, "E", G),
    "标记落到算子刚空出的格，实际 " .. tostring(follow.extensions[regGuid].hexes[1]))
-- 横队的延展标记不跟着走（那是阵型宽度，玩家自己摆）
follow.ruleUnits[regGuid].formation = "line"
assert(follow:_followRoadColumnMarkers(regGuid, roadA, roadB) == nil, "横队标记不随移动")
print("PASS 12.8.2 road column extension and marker follow")

-- 12.8.2.1：收缩时每个延展标记花全额移动消耗，且"依然视为使用道路/小路移动"
-- ——按道路值（本局 1/2）全额，不按该格实际地形，也不加步兵的 +1。
local function newRoadShrinkAdapter(arm, formation)
    local inst = adapterModule.new({ coords = coords, grid = G, anchors = anchors,
        runtime = regRuntime, ruleMove = ruleFlow, move = ruleMove,
        moveContext = cavContext, formationChange = formationChangeHook,
        terrainMoveCost = function(hex, a, force)
            if force == "道路" then return 0.5 end
            return 1   -- 该格实际地形（模拟平地）
        end,
        ruleUnits = { [regGuid] = { id = "road-col", arm = arm, side = "FR",
            formation = formation or "march_column", points = 9, state = "good",
            facing = { edges = { "E" } }, remaining_mp = 2,
            hex = roadA, cells = { roadA, roadB, roadC } } } })
    inst.spans = { [regGuid] = { a = roadA, b = roadB, side = "E", cells = { roadA, roadB, roadC } } }
    return inst
end
local shrinkInf = newRoadShrinkAdapter("infantry")
assert(shrinkInf:_settleFormation(regGuid) == nil, "3 格道路纵队的首次基线不收费")
shrinkInf.ruleUnits[regGuid].cells = { roadA, roadB }
shrinkInf.spans[regGuid] = { a = roadA, b = roadB, side = "E", cells = { roadA, roadB } }
local shrinkDue = shrinkInf:_settleFormation(regGuid)
assert(type(shrinkDue) == "table" and shrinkDue.ok == true,
    "道路纵队收缩应能结账：" .. tostring(shrinkDue and shrinkDue.reason))
assert(shrinkDue.cost == 0.5, "步兵道路纵队收 1 格 = 道路 1/2 MP（不加 +1），实际 "
    .. tostring(shrinkDue.cost))
assert(shrinkDue.extension_rule == "12.8.2.1", "收缩按 12.8.2.1 记账，实际 "
    .. tostring(shrinkDue.extension_rule))
-- 对照：同样收 1 格，横队骑兵按该格地形值（1）收，不走道路口径
local shrinkLine = newRoadShrinkAdapter("cavalry", "line")
assert(shrinkLine:_settleFormation(regGuid) == nil)
shrinkLine.ruleUnits[regGuid].cells = { roadA, roadB }
shrinkLine.spans[regGuid] = { a = roadA, b = roadB, side = "E", cells = { roadA, roadB } }
local lineDue = shrinkLine:_settleFormation(regGuid)
assert(type(lineDue) == "table" and lineDue.ok == true and lineDue.cost == 1
    and lineDue.extension_rule == nil,
    "横队收缩仍按地形成本 1MP，实际 " .. tostring(lineDue and lineDue.cost))
print("PASS 12.8.2.1 road column contraction pays road cost in full")
end


-- Canonical unit state across movement and the actual panel writeback, not
-- parallel mirrored properties. Test with the same rule adapter above.
zone={}; approval=nil; receipt=nil; known=true
local sharedAdapter=newRuleAdapter()
local session=dofile("tts/session.lua")
local panel=dofile("tts/panel.lua")
local assembly=dofile("tts/assembly.lua")
local calls,failApply=0,false
local panelRuntime={
    applyUnit=function(g,after,before,changes)
        calls=calls+1
        if failApply then return false,"synthetic failure" end
        return {ok=true}
    end,
    setXml=function() return {ok=true} end, show=function() return {ok=true} end,
    hide=function() return {ok=true} end, broadcast=function() end
}
local function panelFor(ad)
    return assembly.new({adapterInstance=ad,session=session,panel=panel,runtime=panelRuntime,
        playerSides={Blue="FR"},strictPlayers=true,units={[regGuid]={strength=3}}})
end
local sharedPanel=panelFor(sharedAdapter)
assert(sharedPanel.units==sharedAdapter.ruleUnits)
local function presentLoss(p,id,newStrength)
    local act=session.newAction({id=id,step="writeback",side="FR",
        options={{id="accept",label="确认"}}, effects={units={{guid=regGuid,strength=newStrength}}}})
    assert(p:present(act).ok)
    return p:onButtonClick("Blue",id.."|option:accept","labBtn1")
end
assert(not pcall(assembly.new,{adapterInstance=sharedAdapter,session=session,panel=panel,
    runtime=panelRuntime,units={[regGuid]={strength=99}}}))
assert(sharedAdapter.ruleUnits[regGuid].points==3)
assert(presentLoss(sharedPanel,"shared-loss-1",2).writeback.ok)
assert(sharedAdapter.ruleUnits[regGuid].points==2 and sharedPanel:unitState(regGuid).strength==2)
assert(sharedPanel:undoLast().ok)
assert(sharedAdapter.ruleUnits[regGuid].points==3)
assert(presentLoss(sharedPanel,"shared-loss-2",2).writeback.ok)
assert(sharedAdapter:declareMove("FR",{id="shared-move",guid=regGuid,side="FR"}).ok)
assert(dropAt(sharedAdapter,"FR",nextHex).ok)
assert(sharedPanel:unitState(regGuid).remaining_mp==1 and sharedPanel:unitState(regGuid).hex==nextHex)
assert(not sharedPanel:undoLast().ok) -- do not undo a newer physical move
local savedShared=sharedPanel:onSave()
local loadedAdapter=newRuleAdapter()
local loadedPanel=panelFor(loadedAdapter)
local loaded=loadedPanel:onLoad(savedShared)
assert(loaded.ok and loadedPanel.units==loadedAdapter.ruleUnits)
assert(loadedPanel:unitState(regGuid).remaining_mp==1 and loadedAdapter.ruleUnits[regGuid].points==2)
local conflicting=loadedPanel:snapshot()
conflicting.units[regGuid].strength=99
assert(not loadedPanel:onLoad(conflicting).ok)
assert(loadedPanel:unitState(regGuid).strength==2)
failApply=true
local partial=presentLoss(loadedPanel,"shared-loss-3",1)
assert(partial.retry and not partial.writeback.ok)
assert(not dropAt(loadedAdapter,"FR",lastHex).ok)
assert(loadedAdapter.positions[regGuid]==nextHex and loadedAdapter.ruleUnits[regGuid].points==2)
failApply=false
assert(loadedPanel:retryWriteback().ok)
assert(loadedAdapter.ruleUnits[regGuid].points==1 and loadedPanel:unitState(regGuid).strength==1)
assert(loadedPanel:undoLast().ok and loadedAdapter.ruleUnits[regGuid].points==2)
print("PASS shared panel and move state, strength alias, undo ordering, save/load conflict gate and retry")

-- ⑤ 拾起即移动：可达域高亮、域外回弹、回原格取消、逐格后重算 -------------------
local pickRuntime = { broadcasts = {}, placed = {} }
function pickRuntime.getObject(guid) return objects[guid] end
function pickRuntime.broadcast(text) pickRuntime.broadcasts[#pickRuntime.broadcasts + 1] = text end
function pickRuntime.place(guid, world, hex)
    pickRuntime.placed[#pickRuntime.placed + 1] = { guid = guid, hex = hex }
    if objects[guid] then objects[guid]._world = world end
end

local pickHigh = { shown = 0, cleared = 0, last = nil }
function pickHigh.show(reach) pickHigh.shown = pickHigh.shown + 1; pickHigh.last = reach end
function pickHigh.clear() pickHigh.cleared = pickHigh.cleared + 1 end

-- 只验证交互层：规则 prep 用一个"相邻一步扣 1 MP"的替身，不走真实移动表。
local pickRules = {}
function pickRules.prepare(_move, request, unit, context)
    if type(context) ~= "table" or context.ok == false then
        return { ok = false, reason = context and context.reason or "context_missing" }
    end
    local after = {}
    for k, v in pairs(unit) do after[k] = v end
    after.hex = request.to
    after.remaining_mp = (unit.remaining_mp or 0) - 1
    return { ok = true, kind = "done", after = after, spent = 1, reaction_resolved = false }
end

local pickGuid = "pick-guid-01"
objects[pickGuid] = makeObject(pickGuid, worldAt("020.020"))
local function pickAdapterFor(inject)
    return adapterModule.new({
        coords = coords,
        grid = G,
        anchors = anchors,
        runtime = pickRuntime,
        positions = { [pickGuid] = "020.020" },
        ruleUnits = { [pickGuid] = { id = "pick-u", guid = pickGuid, side = "FR",
            arm = "infantry", kind = "infantry", points = 4, hex = "020.020",
            remaining_mp = 2, formation = "line" } },
        ruleMove = pickRules,
        move = {},
        moveContext = function()
            return { ok = true, map = {}, chart = {}, zones = {}, enemy_combat_hexes = {},
                stacking = { existing_units = {} } }
        end,
        reachable = function(instance, guid)
            local u = instance.ruleUnits and instance.ruleUnits[guid]
            local budget = u and u.remaining_mp or 2
            return { ok = true, start = u and u.hex or "020.020", budget = budget,
                hexes = { ["021.020"] = 1, ["022.020"] = 2 },
                list = { { hex = "021.020", mp = 1 }, { hex = "022.020", mp = 2 } },
                skipped = { open = 2 } }
        end,
        highlighter = pickHigh,
        autoMove = inject,
    })
end

local pickAdapter = pickAdapterFor(nil)
local picked2 = pickAdapter:onPickUp("FR", objects[pickGuid])
assert(picked2.ok and picked2.kind == "select", "pickup still returns a selection")
assert(picked2.declared == true and picked2.autoMove and picked2.autoMove.reachable == 2,
    "pickup declares the move and reports the reachable count")
assert(pickHigh.shown == 1 and pickHigh.last and pickHigh.last.guid == pickGuid,
    "reachable domain is drawn once on pickup")
assert(pickAdapter.action and pickAdapter.action.status == "declared", "auto move is declared")
assert(pickAdapter:reachStatus().budget == 2, "reach status carries the budget")

-- 落到可达域外：不受理，棋子回原格并吸附。
-- 同时验证落点是作品明文禁入的格（专规 4.7 水库格）时，拒收结果要带条号与提示，
-- 不只说"不在可达域"。
pickAdapter.opts.entryDenied = function(hex)
    if hex == "030.030" then
        return { rule = "4.7", rule_set = "专规", message = "水库格不能进入（专规 4.7）" }
    end
    return nil
end
objects[pickGuid]._world = worldAt("030.030")
local outside = pickAdapter:onDrop("FR", objects[pickGuid])
pickAdapter.opts.entryDenied = nil
assert(not outside.ok and tostring(outside.reason):find("outside reachable domain"), "out of domain rejected")
assert(outside.rule == "4.7" and tostring(outside.message):find("4.7", 1, true) ~= nil,
    "reservoir drop rejection carries rule 4.7 with a message")
assert(pickAdapter.reach == nil and pickHigh.cleared == 1, "rejection clears the highlight")
assert(pickAdapter.positions[pickGuid] == "020.020", "position restored")
assert(pickRuntime.placed[#pickRuntime.placed].hex == "020.020", "object snapped back to origin")
assert(pickAdapter.action == nil, "rejected move leaves no active action")

-- 放回原格：视为放弃，撤掉声明与高亮，不消耗 MP。
assert(pickAdapter:onPickUp("FR", objects[pickGuid]).declared, "pickup again declares")
objects[pickGuid]._world = worldAt("020.020")
local back = pickAdapter:onDrop("FR", objects[pickGuid])
assert(back.ok and back.kind == "move_cancelled", "drop on origin cancels the move")
assert(pickAdapter.action == nil and pickAdapter.reach == nil, "cancel clears action and reach")
assert(pickAdapter.ruleUnits[pickGuid].remaining_mp == 2, "cancel spends no MP")

-- 落在可达格：走逐格通道，扣 MP 并按剩余 MP 重算高亮。
assert(pickAdapter:onPickUp("FR", objects[pickGuid]).declared, "pickup for a real step")
objects[pickGuid]._world = worldAt("021.020")
local moved2 = pickAdapter:onDrop("FR", objects[pickGuid])
assert(moved2.ok and moved2.kind == "move" and moved2.to == "021.020", "in-domain drop is a move step")
assert(pickAdapter.ruleUnits[pickGuid].hex == "021.020", "rule unit moved")
assert(pickAdapter.ruleUnits[pickGuid].remaining_mp == 1, "MP spent through the rule channel")
assert(pickHigh.shown == 4 and pickHigh.last.budget == 1,
    "highlight refreshed after the step with the new remaining MP")

-- 缺移动上下文时不自动开移动，拾起退回纯选中。
local plainAdapter = adapterModule.new({
    coords = coords, grid = G, anchors = anchors, runtime = pickRuntime,
    positions = { [pickGuid] = "020.020" },
    ruleUnits = { [pickGuid] = { id = "pick-u", guid = pickGuid, side = "FR",
        arm = "infantry", points = 4, hex = "020.020", remaining_mp = 2 } },
    reachable = function() return { ok = true, list = {}, hexes = {}, budget = 2 } end,
})
local plainPick = plainAdapter:onPickUp("FR", objects[pickGuid])
assert(plainPick.ok and plainPick.declared == false and plainAdapter.action == nil,
    "without a context the pickup stays a plain selection")

print("PASS pickup-driven move: domain highlight, out-of-domain rebound, origin cancel, MP refresh")

-- ⑥ 阵型/朝向是盘面状态：拾起先按盘面重读，读不出来才 pending；
--    落格被判缺朝向时同样只把盘面交回面板，不替玩家选阵型。---------------
local statePrompts = {}
local postureReads = {}
local postureAnswer = { ok = false, undetermined = "facing_ambiguous" }
local stateAdapter = adapterModule.new({
    coords = coords, grid = G, anchors = anchors, runtime = pickRuntime,
    positions = { [pickGuid] = "020.020" },
    ruleUnits = { [pickGuid] = { id = "pick-u", guid = pickGuid, side = "FR",
        arm = "infantry", kind = "infantry", points = 4, hex = "020.020", remaining_mp = 2 } },
    ruleMove = pickRules,
    move = {},
    moveContext = function()
        return { ok = true, map = {}, chart = {}, zones = {}, enemy_combat_hexes = {},
            stacking = { existing_units = {} } }
    end,
    reachable = function()
        return { ok = true, start = "020.020", budget = 2,
            hexes = { ["021.020"] = 1 }, list = { { hex = "021.020", mp = 1 } }, skipped = {} }
    end,
    highlighter = pickHigh,
})
stateAdapter.panel = {
    promptUnitState = function(_panel, guid, kind)
        statePrompts[#statePrompts + 1] = tostring(guid) .. ":" .. tostring(kind)
    end,
    readPosture = function(_panel, guid)
        postureReads[#postureReads + 1] = tostring(guid)
        return postureAnswer
    end,
}
local unreadable = stateAdapter:onPickUp("Blue", objects[pickGuid])
assert(not unreadable.declared and unreadable.autoMove.needsPosture == true,
    "unreadable posture blocks the declaration")
assert(unreadable.autoMove.pending == "posture"
    and unreadable.autoMove.postureReason == "facing_ambiguous",
    "the pending reason is the board posture")
assert(postureReads[1] == "pick-guid-01", "the panel re-reads the board on pickup")
assert(statePrompts[1] == "pick-guid-01:posture", "panel is told to put the counter straight, not to pick a formation")
assert(stateAdapter.action == nil, "nothing is declared while the board is unreadable")
assert(pickHigh.last and pickHigh.last.pending == "posture", "domain is still drawn while asking")

-- 玩家在盘面上把算子摆正后再点「重新读取」：读得出来就恢复声明。
postureAnswer = { ok = true, formation = "line", facing = { edges = { "SE", "SW" } } }
local formed = stateAdapter:retryAutoMove(pickGuid, "Blue")
assert(type(formed) == "table" and formed.ok == true and formed.actionId ~= nil,
    "a readable board resumes the declaration")
assert(stateAdapter.action and stateAdapter.action.player == "Blue",
    "the resumed declaration keeps the picking player")
assert(postureReads[#postureReads] == "pick-guid-01", "the retry re-reads the board")

-- 落格被判缺朝向：声明与位置都不动，只把盘面交回面板。
local facingRules = pickRules.prepare
pickRules.prepare = function(_move, request, unit, context)
    if type(unit) == "table" and unit.facing == nil then
        return { ok = false, kind = "missing", reason = "facing_relation_missing" }
    end
    return facingRules(_move, request, unit, context)
end
postureAnswer = { ok = false, undetermined = "facing_edge_for_vertex_formation" }
stateAdapter.ruleUnits[pickGuid].facing = nil
stateAdapter.ruleUnits[pickGuid].formation = "line"
local needFacing = stateAdapter:onDrop("Blue", pickGuid, worldAt("021.020"))
assert(needFacing.ok == false and needFacing.needsPosture == true, "missing facing asks the panel")
assert(statePrompts[#statePrompts] == "pick-guid-01:posture", "panel asked to straighten the counter")
assert(stateAdapter.action and stateAdapter.action.status == "declared",
    "the declaration survives the facing question")
assert(stateAdapter.positions[pickGuid] == "020.020", "counter stays put while facing is unknown")

postureAnswer = { ok = true, formation = "line", facing = { edges = { "SE", "SW" } } }
stateAdapter.ruleUnits[pickGuid].facing = { edges = { "SE", "SW" } }
local afterFacing = stateAdapter:onDrop("Blue", pickGuid, worldAt("021.020"))
assert(afterFacing.ok == true and afterFacing.to == "021.020", "a readable facing lets the step through")
assert(stateAdapter.ruleUnits[pickGuid].hex == "021.020", "rule unit moved after the re-read")
pickRules.prepare = facingRules

print("PASS board posture: pickup re-reads the counter, unreadable posture asks the panel")

-- ⑦ 半自动口径（本轮）：增援进场不看阶段闸门，初设摆盘不进移动结算 ---------------
-- 盘外算子首次上盘（增援进场、初设摆放）没有"从哪格走到哪格"，阶段闸门不该管它；
-- 盘上算子被拖走仍要过闸门，否则拖一下就能白走一格。
-- 单独放进函数：本文件主 chunk 的局部变量已到 200 上限。
local function semiAutoChecks()
    local r2 = roster.new(fixtures.units)
local gateCalls = 0
local entryAdapter = adapterModule.new({
    coords = coords, grid = G, anchors = anchors, roster = roster, state = r2,
    runtime = runtime, autoMove = false,
    positions = {},
    phaseGate = function()
        gateCalls = gateCalls + 1
        return { ok = false, kind = "phase_gate", reason = "phase_gate" }
    end,
})
for _, bind in ipairs(fixtures.binds) do entryAdapter:bind(bind.guid, bind.instance) end
local entered = entryAdapter:onDrop("FR", "tst-guid-01", worldAt("013.013"))
assert(entered.ok == true and entered.kind == "free" and entered.entering == true,
    "off-board counter enters without the phase gate: " .. tostring(entered.reason))
assert(entryAdapter.positions["tst-guid-01"] == "013.013", "entering registers the hex")
assert(gateCalls == 0, "entering must not even ask the phase gate")

local reBlocked = entryAdapter:onDrop("FR", "tst-guid-01", worldAt("014.014"))
assert(reBlocked.ok == false and reBlocked.kind == "phase"
        and tostring(reBlocked.reason):find("phase_gate", 1, true) ~= nil,
    "on-board drops still honour the phase gate: kind=" .. tostring(reBlocked.kind)
    .. " reason=" .. tostring(reBlocked.reason))
assert(entryAdapter.positions["tst-guid-01"] == "013.013", "a rejected drop keeps the old hex")

-- 初设：isSetup 为真时盘面上怎么摆都按自由摆放处理（不扣 MP、不进状态机、不调规则步）。
local r3 = roster.new(fixtures.units)
local setupSteps = 0
local setupAdapter = adapterModule.new({
    coords = coords, grid = G, anchors = anchors, roster = roster, state = r3,
    runtime = runtime,
    positions = { ["tst-guid-01"] = "010.010" },
    isSetup = function() return true end,
    phaseGate = function() return { ok = false, kind = "phase_gate", reason = "phase_gate" } end,
    onMoveStep = function() setupSteps = setupSteps + 1; return nil end,
})
for _, bind in ipairs(fixtures.binds) do setupAdapter:bind(bind.guid, bind.instance) end
local setupPlaced = setupAdapter:onDrop("FR", "tst-guid-01", worldAt("012.012"))
assert(setupPlaced.ok == true and setupPlaced.kind == "free" and setupPlaced.free == true,
    "setup placement is free placement: " .. tostring(setupPlaced.reason))
assert(setupAdapter.positions["tst-guid-01"] == "012.012", "setup placement registers the hex")
assert(setupAdapter.action == nil, "setup placement does not open an action")
assert(setupSteps == 0, "setup placement does not step the rule move")

print("PASS semi-auto board: entering counters skip the phase gate, setup drops stay free")
end
semiAutoChecks()

-- ⑫ 实机回归：整堆拾起不清可达域、无 reach 回原格仍取消、落子重复回调去重 ---------
-- 实机 TTS 2.0：粘滞提示牌压在堆叠上，一次拎起整堆（多个拾起事件连发）；
-- 同一次落子会连发 onObjectDropped 与 onObjectDrop 两个回调。
do
    objects[pickGuid]._world = worldAt("020.020")
    local stackAdapter = pickAdapterFor(nil)
    local mateGuid = "pick-guid-02"
    local tileGuid = "pick-tile-01"
    objects[mateGuid] = makeObject(mateGuid, worldAt("020.020"))
    objects[tileGuid] = makeObject(tileGuid, worldAt("020.020"))
    stackAdapter.positions[mateGuid] = "020.020"
    stackAdapter.positions[tileGuid] = "020.020"
    stackAdapter.ruleUnits[mateGuid] = { id = "pick-u2", guid = mateGuid, side = "FR",
        arm = "infantry", kind = "infantry", points = 4, hex = "020.020",
        remaining_mp = 2, formation = "line" }

    local p1 = stackAdapter:onPickUp("FR", objects[pickGuid])
    assert(p1.declared and stackAdapter.reach and stackAdapter.reach.guid == pickGuid,
        "first counter of the stack declares")
    local p2 = stackAdapter:onPickUp("FR", objects[mateGuid])
    assert(p2.ok, "second counter pickup accepted")
    assert(stackAdapter.reach and stackAdapter.reach.guid == pickGuid,
        "same-batch pickup must not clear the first counter's reach")
    local p3 = stackAdapter:onPickUp("FR", objects[tileGuid])
    assert(p3.ok and stackAdapter.reach and stackAdapter.reach.guid == pickGuid,
        "non-unit tile pickup keeps the reach")
    objects[pickGuid]._world = worldAt("020.020")
    local back = stackAdapter:onDrop("FR", objects[pickGuid])
    assert(back.ok and back.kind == "move_cancelled", "origin drop cancels after a stack grab")
    assert(stackAdapter.action == nil, "no lingering action after stack grab origin drop")
end

do
    -- reach 因故丢失（旧版整堆拾起会清掉）时，一步未走放回起点格仍要撤掉声明，
    -- 否则残留 declared 挡住后面所有拾起自动声明。
    objects[pickGuid]._world = worldAt("020.020")
    local a = pickAdapterFor(nil)
    assert(a:onPickUp("FR", objects[pickGuid]).declared, "declared before reach loss")
    a:_clearReach()
    objects[pickGuid]._world = worldAt("020.020")
    local back = a:onDrop("FR", objects[pickGuid])
    assert(back.ok and back.kind == "move_cancelled",
        "origin drop without reach still cancels: " .. tostring(back.kind))
    assert(a.action == nil, "no lingering declared action")
    assert(a:onPickUp("FR", objects[pickGuid]).declared, "next pickup declares again")
end

do
    -- 重复落子回调（TTS 2.0 实机：别名 onObjectDrop 松手瞬间先到，正名 onObjectDropped
    -- 数秒后物件物理停稳才到）：域外拒收后物件已弹回原格，停稳正名不得再自由摆放挪到被拒格。
    objects[pickGuid]._world = worldAt("020.020")
    local a = pickAdapterFor(nil)
    assert(a:onPickUp("FR", objects[pickGuid]).declared, "declared for dedupe")
    objects[pickGuid]._world = worldAt("030.030")
    local first = a:dispatch("onObjectDrop", "FR", objects[pickGuid])
    assert(not first.ok and tostring(first.reason):find("outside reachable domain"),
        "release drop rejected")
    assert(a.positions[pickGuid] == "020.020", "rejected counter snapped back")
    local dup = a:dispatch("onObjectDropped", "FR", objects[pickGuid])
    assert(not dup.ok and dup.reason == first.reason, "settled canonical returns the first result")
    assert(a.positions[pickGuid] == "020.020",
        "settled canonical must not free-place the rejected counter to the rejected hex")
    -- 新的物理落子（别名先到）正常结算，不被上一轮记录吞掉。
    objects[pickGuid]._world = worldAt("020.020")
    assert(a:onPickUp("FR", objects[pickGuid]).declared, "redeclare after rejection")
    objects[pickGuid]._world = worldAt("021.020")
    local fresh = a:dispatch("onObjectDrop", "FR", objects[pickGuid])
    assert(fresh.ok and fresh.kind == "move" and fresh.to == "021.020",
        "a fresh physical drop processes normally")
    -- 只有正名到达（无近期别名）也正常结算。
    objects[pickGuid]._world = worldAt("020.020")
    local b = pickAdapterFor(nil)
    assert(b:onPickUp("FR", objects[pickGuid]).declared, "declared for canonical-only")
    objects[pickGuid]._world = worldAt("021.020")
    local canonOnly = b:dispatch("onObjectDropped", "FR", objects[pickGuid])
    assert(canonOnly.ok and canonOnly.kind == "move" and canonOnly.to == "021.020",
        "canonical without a recent alias processes")
end

print("PASS live regressions: stack grab keeps reach, origin drop cancels without reach, duplicate drop callbacks deduped")

-- ⑬ 换手收尾：一步被规则拦下（声明还挂着）或走到一半时去拾另一枚算子，
--    上一枚的移动收尾，新的照常声明移动并画可达域；不再退化成无高亮的自由落格。----
do
    local otherGuid = "pick-guid-03"
    local a = pickAdapterFor(nil)
    objects[otherGuid] = makeObject(otherGuid, worldAt("024.020"))
    a.positions[otherGuid] = "024.020"
    a.ruleUnits[otherGuid] = { id = "pick-u3", guid = otherGuid, side = "FR",
        arm = "infantry", kind = "infantry", points = 4, hex = "024.020",
        remaining_mp = 2, formation = "line" }
    local basePrepare = a.opts.ruleMove
    a.opts.ruleMove = { prepare = function(mv, request, unit, context)
        if unit and unit.guid == pickGuid then
            return { ok = false, reason = "only_front_edge_allowed" }
        end
        return basePrepare.prepare(mv, request, unit, context)
    end }
    local broadcasts = {}
    a.panel = {
        _broadcast = function(_panel, text) broadcasts[#broadcasts + 1] = text end,
    }
    objects[pickGuid]._world = worldAt("020.020")
    assert(a:onPickUp("FR", objects[pickGuid]).declared, "A declared before the bounced step")
    objects[pickGuid]._world = worldAt("021.020")
    local bounced = a:onDrop("FR", objects[pickGuid])
    assert(not bounced.ok and bounced.reason == "only_front_edge_allowed", "rule rejects the step")
    assert(a.positions[pickGuid] == "020.020", "A bounces back to its own hex")
    assert(a.action and a.action.status == "declared", "rejected step keeps the declaration")
    assert(#broadcasts == 1 and tostring(broadcasts[1]):find("正面格边", 1, true) ~= nil,
        "the bounced step tells the player why in plain words")
    -- 换手去拿另一枚算子。
    objects[otherGuid]._world = worldAt("024.020")
    local pickB = a:onPickUp("FR", objects[otherGuid])
    assert(pickB.declared == true, "B declares its own move after A's bounce")
    assert(a.reach and a.reach.guid == otherGuid, "reach belongs to B")
    assert(a.action and a.action.id == pickB.autoMove.actionId, "the only active action is B's")
    assert(a.ruleUnits[pickGuid].remaining_mp == 2, "abandoned declaration spends no MP")
    assert(pickHigh.last and pickHigh.last.guid == otherGuid, "B's domain is drawn")
end

do
    -- 声明还在、高亮中途丢了：同一枚再拾起要把可达域补画回来（不静默变成无高亮）。
    local a = pickAdapterFor(nil)
    objects[pickGuid]._world = worldAt("020.020")
    assert(a:onPickUp("FR", objects[pickGuid]).declared, "declared before reach loss")
    a:_clearReach()
    assert(a.reach == nil, "reach is gone")
    local again = a:onPickUp("FR", objects[pickGuid])
    assert(again.declared and again.autoMove and again.autoMove.resumed == true, "same counter resumes")
    assert(a.reach and a.reach.guid == pickGuid, "reach is rebuilt on resume")
    assert(a:reachStatus().budget == 2, "rebuilt reach keeps the budget")
end

do
    -- 走过一格（moving，还有剩余 MP）后去走另一枚：上一枚按移动结束收尾，新的照常声明。
    local otherGuid = "pick-guid-04"
    local a = pickAdapterFor(nil)
    objects[otherGuid] = makeObject(otherGuid, worldAt("024.020"))
    a.positions[otherGuid] = "024.020"
    a.ruleUnits[otherGuid] = { id = "pick-u4", guid = otherGuid, side = "FR",
        arm = "infantry", kind = "infantry", points = 4, hex = "024.020",
        remaining_mp = 2, formation = "line" }
    objects[pickGuid]._world = worldAt("020.020")
    assert(a:onPickUp("FR", objects[pickGuid]).declared, "declared for a real step")
    objects[pickGuid]._world = worldAt("021.020")
    local st = a:onDrop("FR", objects[pickGuid])
    assert(st.ok and st.kind == "move" and a.action and a.action.status == "moving",
        "a real step leaves the move in progress")
    objects[otherGuid]._world = worldAt("024.020")
    local pickB = a:onPickUp("FR", objects[otherGuid])
    assert(pickB.declared == true, "B declares after A's move is closed")
    assert(a.reach and a.reach.guid == otherGuid, "reach belongs to B")
    assert(a.action and a.action.id == pickB.autoMove.actionId, "A's move was closed, B's is active")
end

print("PASS switch-close: bounced/in-progress move closes on the next pickup, resumed counter redraws its reach")

-- ⑭ 阵型标记扫描缓存：只有非算子物件（标记、签）被动过才作废；拾起/放下算子不作废。
do
    local invalidated = 0
    local a = pickAdapterFor(nil)
    a.panel = { invalidatePostureMarkers = function() invalidated = invalidated + 1 end }
    local tileGuid = "pick-tile-cache"
    objects[tileGuid] = makeObject(tileGuid, worldAt("020.020"))
    assert(a:onPickUp("FR", objects[tileGuid]).ok, "tile pickup accepted")
    assert(invalidated == 1, "non-unit pickup invalidates the posture marker cache")
    objects[pickGuid]._world = worldAt("020.020")
    assert(a:onPickUp("FR", objects[pickGuid]).ok, "unit pickup accepted")
    assert(invalidated == 1, "unit pickup keeps the posture marker cache")
    objects[tileGuid]._world = worldAt("020.020")
    assert(a:onDrop("FR", objects[tileGuid]).ok, "tile drop accepted")
    assert(invalidated == 2, "non-unit drop invalidates the posture marker cache")
end

print("PASS posture marker cache invalidation: only non-counter moves invalidate")
