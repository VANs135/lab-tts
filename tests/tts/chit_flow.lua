-- 抽取杯（通规 5.3.11 / 8.9）：从「MU判定袋」抽签决定机动节里能做什么。
-- 物件名 → 签的映射按图包实物：领袖 / 重新集结 / 火炮 / 援军；MU 副本名字是编号，按"自由 MU"处理。
local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")
local assembly = dofile("tts/assembly.lua")
local command = dofile("core/an_xxx/rules/command.lua")
local turnFlow = dofile("tts/turn_flow.lua")
local chitFlow = dofile("tts/chit_flow.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

-- ① 物件名 → 签。四张签用图包里的真名，MU 副本不许被当成签。
assertEq(chitFlow.signOf("领袖"), "leader", "领袖 → 指挥官签")
assertEq(chitFlow.signOf("重新集结"), "reorganization", "重新集结 → 重组签")
assertEq(chitFlow.signOf("火炮"), "artillery", "火炮 → 炮兵签")
assertEq(chitFlow.signOf("援军"), "reinforcement", "援军 → 增援签")
assertEq(chitFlow.signOf("法军领袖"), "leader", "带前缀也认")
assertEq(chitFlow.signOf("1"), nil, "MU 副本是编号，不是签")
assertEq(chitFlow.signOf(nil), nil, "没有名字就不是签")
assertEq(chitFlow.isCup("MU判定袋"), true, "MU判定袋是抽取杯")
assertEq(chitFlow.isCup("法军MU标记"), false, "MU 标记袋不是抽取杯")

-- 物资名在 Nickname（图包里 Name 只有 "Custom_Tile"），抽取必须按 Nickname 认。
local function nicknamePiece(name, holder, typeName)
    return {
        getName = function() return typeName or "Custom_Tile" end,
        getNickname = function() return name end,
        held_by_color = holder,
    }
end

-- 取名口径：Nickname 优先、缺了才退回 Name；图包标记/签的认名都靠这一份实现。
assertEq(assembly.objectName(nicknamePiece("火炮")), "火炮", "取名走 Nickname")
assertEq(assembly.objectName({ getName = function() return "Custom_Tile" end }), "Custom_Tile",
    "没有 Nickname 退回 Name")
assertEq(assembly.objectName(nil), nil, "空物件没有名字")

-- ② 闸门纯逻辑：每张签只放行原文给的那件事，抽到 MU 时不裁决。
local function gate(sign, mu, kind, phase)
    return chitFlow.gate({ chit = { sign = sign, mu = mu }, phase = phase or "movement" }, kind)
end
assertEq(gate("artillery", false, "fire").ok, true, "炮兵签放行射击（8.9.3，就在机动节里）")
assertEq(gate("artillery", false, "move").reason, "action_chit_restricts_action", "炮兵签不许移动")
assertEq(gate("leader", false, "move").ok, true, "指挥官签放行移动（8.9.1）")
assertEq(gate("leader", false, "assault").ok, false, "指挥官签不许突击")
assertEq(gate("reorganization", false, "move").ok, true, "重组签放行移动（8.9.2）")
assertEq(gate("reorganization", false, "assault").ok, false, "重组签不许突击（8.9.2.1）")
assertEq(gate("reinforcement", false, "move").ok, true, "增援签放行进场移动（8.9.4）")
assertEq(gate("reinforcement", false, "fire").ok, false, "增援签不许射击")
assertEq(gate(nil, true, "assault"), nil, "抽到 MU 时本签不裁决（8.4 归玩家）")
assertEq(gate("artillery", false, "move", "fire"), nil, "别的阶段残留的签不裁决")
assertEq(chitFlow.gate({ chit = { sign = "artillery", done = true }, phase = "movement" }, "move"), nil,
    "签做完就不再拦")

-- ③ 面板：抽出签 → 状态与闸门 → 完成 → 抽 MU → 存档往返。
local function newRuntime()
    local rt = { xml = {}, shown = {}, logs = {} }
    function rt.setXml(xml) rt.xml[#rt.xml + 1] = xml return { ok = true } end
    function rt.show(id) rt.shown[#rt.shown + 1] = id return { ok = true } end
    function rt.hide() return { ok = true } end
    function rt.broadcast(text) rt.logs[#rt.logs + 1] = text end
    function rt.getInputValue() return nil end
    rt.lastXml = function() return rt.xml[#rt.xml] end
    return rt
end

local function newAssembly(opts)
    opts = opts or {}
    local rt = opts.runtime or newRuntime()
    local self = assembly.new({
        session = session, panel = panel, runtime = rt,
        turnFlow = turnFlow, turnModule = command, turnState = opts.turnState,
        chitFlow = chitFlow,
        playerSides = { Blue = "FR", Red = "RU" },
    })
    return self, rt
end

local state = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
assertTruthy(state, "turn state")
state.setup = false
state.phase = "movement"
local asm, rt = newAssembly({ turnState = state })

local cup = { getName = function() return "MU判定袋" end }
local function piece(name, holder)
    return { getName = function() return name end, held_by_color = holder }
end

-- 抽到炮兵签：只许射击，且射击不能被阶段机（机动节）挡住。
local drawn = asm:onObjectLeftContainer(cup, piece("火炮", "Blue"))
assertTruthy(drawn and drawn.ok, "抽取事件被接住")
assertEq(drawn.chit.sign, "artillery", "识别为炮兵签")
assertEq(drawn.chit.side, "FR", "抽出方按 held_by_color 映射为法军")
assertEq(asm.chitState.sign, "artillery", "状态记下当前签")
assertEq(asm:_phaseGate("fire"), nil, "炮兵签期间射击放行（不再被机动节拦）")
assertEq(asm:_phaseGate("move").reason, "action_chit_restricts_action", "炮兵签期间移动被拒")
asm:showPhase()
assertTruthy(rt.lastXml():find("炮兵签", 1, true), "阶段条写上当前签")
local finishId
for id, encoded in pairs(asm.buttonData) do
    if encoded == "chit|finish" then finishId = id end
end
assertTruthy(finishId, "面板给出「该签完成」按钮")
local finish = asm:onButtonClick("Blue", "该签完成，抽下一张", finishId)
assertTruthy(finish and finish.ok, "该签完成按钮可点")
assertEq(asm.chitState, nil, "完成后回到等待抽签")
assertEq(asm:_phaseGate("move"), nil, "签结算后移动放开")
assertTruthy(asm:_phaseGate("fire") ~= nil, "签结算后射击回到阶段机（机动节不许射击）")

-- 抽出时颜色推不出来：阶段条让玩家补点先动方，且只许点自己那一方。
asm:onObjectLeftContainer(cup, piece("火炮", nil))
assertEq(asm.chitState.side, nil, "颜色推不出来就没有先动方")
asm:showPhase()
local sideId
for id, encoded in pairs(asm.buttonData) do
    if encoded == "chit|side:RU" then sideId = id end
end
assertTruthy(sideId, "面板给出补选先动方的按钮")
assertEq(asm:onButtonClick("Blue", "俄军先动", sideId).ok, false, "法军玩家不能替俄军认领先动")
assertEq(asm:onButtonClick("Red", "俄军先动", sideId).ok, true, "俄军玩家可以认领先动")
assertEq(asm.chitState.side, "RU", "先动方补记成功")
asm.chitState = nil

-- 图包实物：Name 只有类型名，中文名在 Nickname；抽取必须按 Nickname 认，否则整条链路认不出签。
local realCup = { guid = "d5e1d0", getName = function() return "Bag" end,
    getNickname = function() return "MU判定袋" end }
local realDraw = asm:onObjectLeftContainer(realCup, nicknamePiece("火炮", "Blue"))
assertTruthy(realDraw and realDraw.ok, "按 Nickname 认抽取杯")
assertEq(realDraw.chit.sign, "artillery", "按 Nickname 认出炮兵签")
assertEq(asm.chitState.cup_guid, "d5e1d0", "记下抽取杯 guid")
asm.chitState = nil
assertEq(asm:onObjectLeftContainer(realCup, nicknamePiece("1", "Blue")).chit.mu, true,
    "MU 副本仍按自由 MU")
asm.chitState = nil
assertEq(asm:onObjectLeftContainer({ getName = function() return "Bag" end,
    getNickname = function() return "法军MU标记" end }, nicknamePiece("1", "Blue")), nil,
    "MU 标记袋按 Nickname 判出不是抽取杯")

-- 不是抽取杯的袋子（MU 标记袋）不算抽签。
assertEq(asm:onObjectLeftContainer({ getName = function() return "法军MU标记" end }, piece("1", "Blue")), nil,
    "别的袋子不触发抽签")

-- 抽到 MU：不裁决动作，成员由玩家按 8.4 自己挑。
local muDrawn = asm:onObjectLeftContainer(cup, piece("1", "Red"))
assertTruthy(muDrawn and muDrawn.chit.mu, "MU 副本按自由 MU 处理")
assertEq(muDrawn.chit.side, "RU", "MU 抽出方识别")
assertEq(asm:_phaseGate("move"), nil, "MU 期间移动照常")
assertTruthy(asm:_phaseGate("fire") ~= nil, "MU 不改变射击的阶段限制")

-- ④ 存档往返：当前签跟着回来，读档后仍在同一张签的闸门里。
local saved = asm:encodeSave()
assertTruthy(type(saved) == "string" and #saved > 0, "save text")
local restored = newAssembly({ turnState = state })
assertEq(restored.chitState, nil, "读档前没有签")
local loaded = restored:onLoad(saved)
assertTruthy(loaded and loaded.ok, "load ok")
assertTruthy(restored.chitState and restored.chitState.mu == true, "读档后仍是那张 MU 签")
assertEq(restored:_phaseGate("move"), nil, "读档后 MU 签照旧")
assertTruthy(restored:finishChit("Red").ok, "读档后可以结算这张签")
assertEq(restored.chitState, nil, "结算后清空")

-- ⑤ 一张签没结算又抽下一张：不拦（物件已经离开袋子），但要说清楚。
asm.chitState = nil
asm:onObjectLeftContainer(cup, piece("领袖", "Blue"))
local second = asm:onObjectLeftContainer(cup, piece("援军", "Blue"))
assertEq(second.chit.sign, "reinforcement", "按新签处理")
assertTruthy(second.previous ~= nil, "提示上一张还没结算")

-- ⑥ 袋里没有行动签了：签做完自动进下一阶段（8.9）。
local advState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
advState.setup = false
advState.phase = "movement"
local advAsm = newAssembly({ turnState = advState })
local bag = {
    guid = "d5e1d0",
    getName = function() return "MU判定袋" end,
    getObjects = function() return { piece("1", "Blue") } end,  -- 只剩 MU
}
advAsm.runtime.getObject = function(guid)
    if guid == "d5e1d0" then return bag end
    return nil
end
advAsm:onObjectLeftContainer(bag, piece("火炮", "Blue"))
local autoFinish = advAsm:finishChit("Blue")
assertTruthy(autoFinish.ok, "签完成")
assertEq(autoFinish.advanced, true, "袋里没有签了 → 自动推进阶段")
assertEq(advState.phase, "fire", "机动节自动进入火力战")

-- 袋里还有签就停在原阶段，等玩家再抽。
local moreState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
moreState.setup = false
moreState.phase = "movement"
local moreAsm = newAssembly({ turnState = moreState })
local bagMore = {
    guid = "d5e1d0",
    getName = function() return "MU判定袋" end,
    getObjects = function() return { piece("援军", "Blue") } end,
}
moreAsm.runtime.getObject = function(guid)
    if guid == "d5e1d0" then return bagMore end
    return nil
end
moreAsm:onObjectLeftContainer(bagMore, piece("火炮", "Blue"))
-- 阶段条要写清袋里还剩几张签：玩家据此判断还要抽几次（查不到容器就不写）。
moreAsm:showPhase()
local moreXml = moreAsm.runtime.lastXml() or ""
assertTruthy(moreXml:find("袋里还剩 1 张签", 1, true) ~= nil, "阶段条显示剩余签数")
local stayed = moreAsm:finishChit("Blue")
assertEq(stayed.advanced, nil, "袋里还有签不推进")
assertEq(moreState.phase, "movement", "仍停在机动节")
assertEq(stayed.remaining_signs, true, "报出还有签")

-- 查不到容器（旧档/手摆）：只提示，不推进。
local noCupState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
noCupState.setup = false
noCupState.phase = "movement"
local noCupAsm = newAssembly({ turnState = noCupState })
noCupAsm.runtime.getObject = function() return nil end
noCupAsm:onObjectLeftContainer({ getName = function() return "MU判定袋" end }, piece("火炮", "Blue"))
local noCup = noCupAsm:finishChit("Blue")
assertEq(noCup.advanced, nil, "查不到容器就不自动推进")
assertEq(noCupState.phase, "movement", "阶段不动")

-- ⑦ 盘面标记认名：中文名在 Nickname，_postureMarkerObjects 必须按它认，
-- 否则 12.8 道路纵队 / 12.9 方阵在图包里全是死代码。
local posture = dofile("tts/posture.lua")
local markerAsm = assembly.new({ session = session, panel = panel, runtime = newRuntime(), posture = posture })
local savedGetObjects = _G.getObjects
_G.getObjects = function()
    return {
        { tag = "Tile", getName = function() return "Custom_Tile" end,
          getNickname = function() return "道路纵队" end },
        { tag = "Tile", getName = function() return "Custom_Tile" end,
          getNickname = function() return "无关物件" end },
    }
end
local foundMarkers = markerAsm:_postureMarkerObjects()
_G.getObjects = savedGetObjects
assertEq(#foundMarkers, 1, "按 Nickname 认出道路纵队标记")
assertEq(foundMarkers[1].kind, "march_column", "标记类型是道路纵队")

do
    local savedPhysics, scans = Physics, 0
    local function marker(name, x, tag)
        return {tag=tag or "Custom_Tile", nickname=name,
            getPosition=function() return {x=x, z=7} end}
    end
    local near = marker("法军空心方阵", 11)
    local far = marker("道路纵队", 11.1)
    local bag = marker("道路纵队", 10, "Infinite_Bag")
    local point = {x=10,z=7}
    markerAsm:invalidatePostureMarkers()
    _G.getObjects = function() scans=scans+1 return {near} end
    Physics = {cast=function(q)
        assert(q.type==3 and q.origin[1]==10 and q.origin[3]==7 and q.direction[2]==-1)
        return {{hit_object=near},{hit_object=far},{hit_object=bag}}
    end}
    local marks = markerAsm:_postureMarkersAt(point)
    assert(marks.square and not marks.march_column and scans==0)
    far.getPosition=function() return point end
    assert(markerAsm:_postureMarkersAt(point).march_column and scans==0)
    Physics.cast=function() return {{hit_object=bag}} end
    assert(not next(markerAsm:_postureMarkersAt(point)) and scans==0)
    Physics.cast=function() error("no cast") end
    assert(markerAsm:_postureMarkersAt(point).square and scans==1)
    markerAsm:invalidatePostureMarkers()
    Physics.cast=function() return {} end
    assert(markerAsm:_postureMarkersAt(point).square and scans==2)
    Physics, _G.getObjects = savedPhysics, savedGetObjects
end

-- ⑧ 管理员手动设定阶段（7.0）：只有 host 能改，且只对阶段指针。
local hostState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
hostState.setup = true
local hostAsm = newAssembly({ turnState = hostState })
hostAsm.runtime.isHost = function(color) return color == "Black" end
assertEq(hostAsm:setPhase("Red", "fire").ok, false, "非管理员不能改阶段")
assertEq(hostAsm:setPhase("Black", "assault").ok, true, "管理员可以改阶段")
assertEq(hostState.phase, "assault", "阶段落到突击")
assertEq(hostState.setup, false, "从初设设定阶段等于开局")
assertTruthy(hostAsm.lastPanel and hostAsm.lastPanel.xml, "面板刷新过")
local pickId
assertTruthy(hostAsm.buttonData and next(hostAsm.buttonData) ~= nil, "阶段条上有按钮")
for id, encoded in pairs(hostAsm.buttonData or {}) do
    if encoded == "turn|pick:on" then pickId = id end
end
assertTruthy(pickId, "阶段条给「设定阶段…」按钮")
hostAsm:onButtonClick("Black", "设定阶段…", pickId)
local setFireId
for id, encoded in pairs(hostAsm.buttonData or {}) do
    if encoded == "turn|set:fire" then setFireId = id end
end
assertTruthy(setFireId, "设定屏列出各阶段")
hostAsm:onButtonClick("Black", "火力战阶段", setFireId)
assertEq(hostState.phase, "fire", "点阶段按钮落到火力战")
assertEq(hostAsm.phasePick, nil, "设完退出设定屏")
assertEq(hostAsm:setPhase("Black", "nonesuch").ok, false, "未知阶段拒绝")

-- ⑨ 实机口径：TTS 交给 onObjectLeaveContainer 的 container/object 是 userdata，不是 table。
-- 这里用"给函数挂 __index"的代理模拟非 table 物件——守卫若写 type(x)=="table"，
-- 这段就会整段失效（正是图包里抽签抽不出来的那类缺陷）。
local proxyFields = setmetatable({}, { __mode = "k" })
local function userdataProxy(fields)
    -- Lua 5.2 may cache closures without upvalues. Give each proxy its own identity.
    local fn = function() return fields end
    proxyFields[fn] = fields
    return fn
end
debug.setmetatable(function() end, { __index = function(target, key)
    local fields = proxyFields[target]
    return fields and fields[key] or nil
end })

local proxyState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
proxyState.setup = false
proxyState.phase = "movement"
local proxyAsm = newAssembly({ turnState = proxyState })
local proxyCup = userdataProxy({
    guid = "d5e1d0",
    getName = function() return "Bag" end,
    getNickname = function() return "MU判定袋" end,
})
local proxyPiece = userdataProxy({ getName = function() return "火炮" end, held_by_color = "Blue" })
local proxyDrawn = proxyAsm:onObjectLeftContainer(proxyCup, proxyPiece)
assertTruthy(proxyDrawn and proxyDrawn.ok, "非 table 物件（实机 userdata）也能触发抽签")
assertEq(proxyDrawn.chit.sign, "artillery", "代理物件认出炮兵签")
assertEq(proxyDrawn.chit.side, "FR", "代理物件按 held_by_color 认出抽出方")
assertEq(proxyAsm.chitState.cup_guid, "d5e1d0", "代理物件取到容器 guid")
proxyAsm.chitState = nil
assertEq(proxyAsm:onObjectLeftContainer(proxyCup, nil), nil, "缺物件时不动状态")
assertEq(proxyAsm:onObjectLeftContainer(nil, proxyPiece), nil, "缺容器时不动状态")

-- ⑩ 签放行不等于绕过剧本结束（7.6）：抽到签没结算就结束剧本是可达状态，
-- 结束之后盘面操作仍要被拦住，不能因为"签允许移动"就放行。
local endedState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
endedState.setup = false
endedState.phase = "movement"
local endedAsm = newAssembly({ turnState = endedState })
endedAsm:onObjectLeftContainer(cup, piece("领袖", "Blue"))
assertEq(endedAsm:_phaseGate("move"), nil, "领袖签期间移动放行")
endedState.ended = true
assertEq((endedAsm:_phaseGate("move") or {}).reason, "scenario_ended", "剧本结束后签也不再放行动作")
endedState.ended = nil

-- ⑪ 抽完签但阶段推进被拒：播报必须说"阶段未变"，不能先报进入下一阶段再静默停在原阶段。
local refuseState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
refuseState.setup = false
refuseState.phase = "movement"
local refuseAsm, refuseRt = newAssembly({ turnState = refuseState })
local refuseBag = {
    guid = "d5e1d0",
    getName = function() return "MU判定袋" end,
    getObjects = function() return { piece("1", "Blue") } end,
}
refuseAsm.runtime.getObject = function(guid)
    if guid == "d5e1d0" then return refuseBag end
    return nil
end
refuseAsm:onObjectLeftContainer(refuseBag, piece("火炮", "Blue"))
refuseState.ended = true
local refused = refuseAsm:finishChit("Blue")
assertEq(refused.ok, true, "签仍能结算")
assertEq(refused.advanced, false, "结束状态下不推进")
assertEq(refuseState.phase, "movement", "阶段未变")
local lastLog = refuseRt.logs[#refuseRt.logs] or ""
assertTruthy(lastLog:find("阶段未变", 1, true) ~= nil, "播报里写清阶段未变")
assertTruthy(lastLog:find("进入下一阶段", 1, true) == nil, "播报不谎报进入下一阶段")

-- ⑫ 实机 TTS 2.0 的 bag.getObjects() 返回普通 table 描述（name/nickname/guid 字段），
-- 不是带方法的 userdata：剩签数必须认描述表的名字，不能数成 0（否则袋里还有签也被当成"抽完"推进）。
assertEq(assembly.objectName({ name = "援军", nickname = "援军", guid = "bf41b9" }), "援军",
    "容器描述表按 nickname 取名")
assertEq(assembly.objectName({ name = "Custom_Tile" }), "Custom_Tile", "描述表没有 nickname 退回 name")
local descState = turnFlow.new(command, { sides = { "FR", "RU" }, minutes_per_turn = 20 })
descState.setup = false
descState.phase = "movement"
local descAsm = newAssembly({ turnState = descState })
local bagDesc = {
    guid = "d5e1d0",
    getName = function() return "MU判定袋" end,
    getObjects = function()
        return { { name = "援军", nickname = "援军", guid = "bf41b9" }, { name = "Custom_Tile" } }  -- 1 张签 + 1 无关物件
    end,
}
descAsm.runtime.getObject = function(guid)
    if guid == "d5e1d0" then return bagDesc end
    return nil
end
descAsm:onObjectLeftContainer(bagDesc, piece("火炮", "Blue"))
descAsm:showPhase()
local descXml = descAsm.runtime.lastXml() or ""
assertTruthy(descXml:find("袋里还剩 1 张签", 1, true) ~= nil, "描述表也能数出剩余签数")
local descFinish = descAsm:finishChit("Blue")
assertEq(descFinish.advanced, nil, "描述表认出还有签 → 不推进")
assertEq(descState.phase, "movement", "仍停在机动节")

-- 函数元表是所有 function 共享的，测试结束必须撤掉，免得污染同进程里的其它测试。
debug.setmetatable(function() end, nil)

print("  chit_flow: ok")
