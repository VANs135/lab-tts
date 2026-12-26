-- T22：加载即装配。扫盘把棋子世界坐标落成格号，盘外对象只记录不报错。
dofile("dist/moscowa/Global.lua")

local function yes(v, msg) assert(v, msg) end
local function eq(got, want, msg)
    assert(got == want, msg .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end

local bind = LAB.titleBindings.grid
local tf = LAB.calibration.transform

local function worldOf(hex)
    local c = LAB.coords.hexCenter(hex, bind)
    local w = LAB.calibration.imageToWorld(c)
    return { x = w.x, y = 1, z = w.z }
end

-- 棋盘上三枚：两个在场、一个散在桌外
local onBoard = { "034.060", "035.061", "001.000" }
local objects = {
    g1 = { guid = "g1", position = worldOf(onBoard[1]) },
    g2 = { guid = "g2", position = worldOf(onBoard[2]) },
    g3 = { guid = "g3", position = worldOf(onBoard[3]) },
    g4 = { guid = "g4", position = { x = -400, y = 1, z = 900 } },
}
local list = { objects.g1, objects.g2, objects.g3, objects.g4 }

local runtime = {
    listObjects = function() return list end,
    position = function(guid) return objects[guid] and objects[guid].position end,
    getObject = function(guid) return objects[guid] end,
    place = function() return true end,
    broadcast = function() end,
}

local ad = LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false,
    rosterState = { byGuid = { g1 = "inst1", g2 = "inst2", g3 = "inst3" },
        instances = { inst1 = { id = "inst1", unitId = "u1" }, inst2 = { id = "inst2", unitId = "u2" },
            inst3 = { id = "inst3", unitId = "u3" } },
        units = { u1 = { id = "u1", side = "FR" }, u2 = { id = "u2", side = "RU" },
            u3 = { id = "u3", side = "FR" } } },
    runtime = runtime })
local scan = LAB.bootBoard()

yes(scan.ok, "扫盘应成功")
eq(scan.scanned, 4, "应扫到 4 枚有坐标的对象")
eq(scan.rosterBound, true, "有 rosterState 时应按棋子白名单过滤")
eq(scan.onBoard, 3, "应落下 3 枚已绑定的棋子到格")
eq(scan.unbound, 1, "未绑定对象（g4）只计数")
eq(scan.outside, 0, "未绑定对象不再进 outside")
eq(ad.positions.g1, onBoard[1], "g1 落格")
eq(ad.positions.g2, onBoard[2], "g2 落格")
eq(ad.positions.g3, onBoard[3], "g3 落格")
eq(ad.positions.g4, nil, "未绑定对象不得落格")
eq(ad.rosterState.byGuid.g1, "inst1", "rosterState 应原样挂上")

-- 没有 rosterState 时退化为"全部有坐标对象"，桌外进 outside
local loose = LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false, runtime = runtime })
local looseScan = LAB.bootBoard()
eq(looseScan.rosterBound, false, "无 rosterState 时应标记未经白名单过滤")
eq(looseScan.onBoard, 3, "无白名单时 3 枚在盘对象落格")
eq(looseScan.outside, 1, "桌外对象应进 outside")

-- 宿主没有扫盘能力时必须明确失败，不能假装装配成功
local blind = LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false,
    runtime = { getObject = function() return nil end } })
local res = LAB.bootBoard()
eq(res.ok, false, "无法列盘面时应返回失败")
eq(res.reason, "board listing unavailable", "失败原因应说明扫盘不可用")

-- 重复扫盘必须重建 positions，不能累积旧落格
local rescanAd = LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false, runtime = runtime })
objects.g5 = { guid = "g5", position = worldOf("034.062") }
list[#list + 1] = objects.g5
local again = LAB.bootBoard()
eq(again.onBoard, 4, "第二次扫盘应把新对象算进来")
local count = 0
for _ in pairs(rescanAd.positions) do count = count + 1 end
eq(count, again.onBoard, "positions 条数应等于本次扫到的格数，不得累积旧值")

-- 配置了 bootConfig 时，加载即装配：扫盘 + 起面板；没配置就什么都不做
eq(LAB.autoBootIfConfigured(), nil, "未配置 bootConfig 时不应自行装配")
LAB.bootConfig = {
    rosterState = { byGuid = { g1 = "inst1" }, instances = { inst1 = { id = "inst1", unitId = "u1" } },
        units = { u1 = { id = "u1", side = "FR" } } },
    ruleUnits = {},
    panelOpts = {},
}
local booted = LAB.autoBootIfConfigured()
yes(booted and booted.ok, "配置后应自动扫盘成功")
eq(booted.onBoard, 1, "只落白名单里的那枚棋子")
eq(booted.panel, "ready", "应自动起面板运行时")
yes(LAB.panelRuntime ~= nil, "autoBoot 后面板运行时应存在")
LAB.bootConfig = nil

-- rosterState 由 OOB 定义 + guid 清单构造；对不上的 guid 只记不猜
local defs = {
    { id = "u1", side = "FR", kind = "步兵", strength = 6 },
    { id = "u2", side = "RU", kind = "骑兵", strength = 5, copies = 2 },
}
local state = LAB.buildRosterState(defs, { g1 = "u1", g2 = "u2", g3 = "nope", g4 = "u2", g5 = "u2", g6 = "u2" })
eq(state.boundCount, 4, "u1 一枚 + u2 主实例与两张副本各一枚")
eq(state.skippedCount, 2, "未定义单位的 guid 与超出实例数的 guid 都应跳过")
eq(state.byGuid.g1, "u1/regiment", "g1 应绑到 u1 的 regiment 实例")
eq(state.byGuid.g3, nil, "对不上的 guid 不得凭空绑定")
eq(state.units.u1.side, "FR", "单位定义应带进 rosterState")

-- 读档回归（实机缺陷）：TTS 重新加载时面板/适配器都是空的，onLoad 必须在装配前
-- 把待读档状态挂上，装配末尾才会消费并还原；装配后再挂就没人消费，兵力/阶段全回默认。
do
    local rt = {
        listObjects = function() return list end,
        position = function(guid) return objects[guid] and objects[guid].position end,
        getObject = function(guid) return objects[guid] end,
        place = function() return true end,
        broadcast = function() end,
        setXml = function() return { ok = true } end,
        show = function() return { ok = true } end,
        hide = function() return { ok = true } end,
        applyUnit = function() return { ok = true } end,
        addMarker = function() return { ok = true } end,
        removeMarker = function() return { ok = true } end,
    }
    local rs = { byGuid = { g1 = "inst1" }, instances = { inst1 = { id = "inst1", unitId = "u1" } },
        units = { u1 = { id = "u1", side = "FR" } } }
    -- 先造一份"兵力改过、阶段推进过"的存档
    LAB.bootConfig = nil
    LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false,
        rosterState = rs, runtime = rt })
    local pr = LAB.installPanel({ runtime = rt, sideColors = { FR = "Blue", RU = "Red" },
        units = { g1 = { strength = 6, side = "FR", guid = "g1", hex = "034.060" } } })
    local act = LAB.session.newAction({ id = "boot-restore", step = "writeback", side = "FR",
        options = { { id = "accept", label = "确认" } },
        effects = { units = { { guid = "g1", strength = 3 } } } })
    yes(pr:present(act).ok, "造存档：present 应成功")
    yes(pr:onButtonClick("Blue", "boot-restore|option:accept", "labBtn1").ok, "造存档：确认应成功")
    pr.turnState = { phase = "movement", turn = 2 }
    local saved = pr:onSave()
    yes(type(saved) == "string" and saved:find("movement", 1, true), "存档应含推进过的阶段")
    -- 模拟 TTS 重新加载：清空面板/适配器，带 bootConfig
    LAB.panelRuntime = nil
    LAB.adapterInstance = nil
    LAB.bootConfig = {
        adapter = { runtime = rt, validateObjects = false, rosterState = rs },
        unitDefs = { { id = "u1", side = "FR", kind = "步兵", strength = 6 } },
        panelOpts = { sideColors = { FR = "Blue", RU = "Red" } },
    }
    LAB.onGlobalEvent("onLoad", saved)
    yes(LAB.panelRuntime ~= nil, "onLoad 应装配出面板")
    eq(LAB.pendingPanelLoad, nil, "pending 必须在装配时被消费，不能残留")
    yes(LAB.panelRuntime.bootLoad and LAB.panelRuntime.bootLoad.restored,
        "装配时应已还原存档（bootLoad.restored）")
    eq(LAB.panelRuntime.units.g1.strength, 3, "读档后兵力应还原为 3，不是默认 6")
    eq(LAB.panelRuntime.turnState.phase, "movement", "读档后阶段应还原，不是回指挥阶段")
    LAB.bootConfig = nil
end

-- 旧图包/旧存档的 rosterState 快照可能没带 name/corps/beq（这些是构建数据，早期 DEFS 没写）：
-- 读档时按本次构建的 rosterState 补齐缺的静态字段；存档里的动态字段（兵力）不被覆盖。
do
    local rt = {
        listObjects = function() return list end,
        position = function(guid) return objects[guid] and objects[guid].position end,
        getObject = function(guid) return objects[guid] end,
        place = function() return true end,
        broadcast = function() end,
        setXml = function() return { ok = true } end,
        show = function() return { ok = true } end,
        hide = function() return { ok = true } end,
        applyUnit = function() return { ok = true } end,
        addMarker = function() return { ok = true } end,
        removeMarker = function() return { ok = true } end,
    }
    local stale = { byGuid = { g1 = "inst1" }, instances = { inst1 = { id = "inst1", unitId = "u1" } },
        units = { u1 = { id = "u1", side = "FR" } } }
    LAB.bootConfig = nil
    LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false,
        rosterState = stale, runtime = rt })
    local pr = LAB.installPanel({ runtime = rt, sideColors = { FR = "Blue", RU = "Red" },
        units = { g1 = { strength = 6, side = "FR", guid = "g1", hex = "034.060" } } })
    local act = LAB.session.newAction({ id = "boot-static", step = "writeback", side = "FR",
        options = { { id = "accept", label = "确认" } },
        effects = { units = { { guid = "g1", strength = 3 } } } })
    yes(pr:present(act).ok, "造旧档：present 应成功")
    yes(pr:onButtonClick("Blue", "boot-static|option:accept", "labBtn1").ok, "造旧档：确认应成功")
    local saved = pr:onSave()
    LAB.panelRuntime = nil
    LAB.adapterInstance = nil
    local fresh = {
        byGuid = { g1 = "inst1" },
        instances = { inst1 = { id = "inst1", unitId = "u1" } },
        units = { u1 = { id = "u1", side = "FR", kind = "步兵", name = "第 3 维斯瓦河团",
            corps = "Jeune Garde", beq = 2 } },
    }
    LAB.bootConfig = {
        adapter = { runtime = rt, validateObjects = false, rosterState = fresh },
        unitDefs = { { id = "u1", side = "FR", kind = "步兵", strength = 6 } },
        panelOpts = { sideColors = { FR = "Blue", RU = "Red" } },
    }
    LAB.onGlobalEvent("onLoad", saved)
    local restored = LAB.panelRuntime.rosterState.units.u1
    eq(restored.name, "第 3 维斯瓦河团", "旧档缺的 name 应由本次构建补齐")
    eq(restored.corps, "Jeune Garde", "旧档缺的 corps 应由本次构建补齐")
    eq(restored.beq, 2, "旧档缺的 beq 应由本次构建补齐")
    eq(LAB.panelRuntime.units.g1.strength, 3, "存档里的动态兵力不被覆盖")
    LAB.bootConfig = nil
end

-- 旧图包/旧存档的 ruleUnits 没有射击规则字段（echelon/国籍/老近卫/射击效果表分类/
-- 初态）：读档时按本次 bootConfig 的 unitDefs 补齐缺失键，存档里已有的动态值（兵力/state）不动。
do
    LAB.panelRuntime = nil
    LAB.adapterInstance = nil
    local rt = {
        listObjects = function() return list end,
        position = function(guid) return objects[guid] and objects[guid].position end,
        getObject = function(guid) return objects[guid] end,
        place = function() return true end,
        broadcast = function() end,
        setXml = function() return { ok = true } end,
        show = function() return { ok = true } end,
        hide = function() return { ok = true } end,
        applyUnit = function() return { ok = true } end,
        addMarker = function() return { ok = true } end,
        removeMarker = function() return { ok = true } end,
    }
    local rs = { byGuid = { g1 = "inst1" }, instances = { inst1 = { id = "inst1", unitId = "u1" } },
        units = { u1 = { id = "u1", side = "FR" } } }
    -- 旧图包：unitDefs 只有基础字段
    LAB.bootConfig = {
        adapter = { runtime = rt, validateObjects = false, rosterState = rs },
        unitDefs = { { id = "u1", side = "FR", kind = "步兵", strength = 6 } },
        panelOpts = { runtime = rt, sideColors = { FR = "Blue", RU = "Red" } },
    }
    LAB.onGlobalEvent("onLoad", "")
    local oldUnits = LAB.panelRuntime.units
    yes(oldUnits.g1 ~= nil, "旧图包装配应产出单位")
    yes(LAB.panelRuntime.runtime == rt, "bootConfig.panelOpts.runtime 应生效")
    local act = LAB.session.newAction({ id = "rule-backfill", step = "writeback", side = "FR",
        options = { { id = "accept", label = "确认" } },
        effects = { units = { { guid = "g1", strength = 4 } } } })
    local actRes = LAB.panelRuntime:present(act)
    yes(actRes and actRes.ok, "造旧档：present 应成功 " .. tostring(actRes and (actRes.reason or actRes.message)))
    yes(LAB.panelRuntime:onButtonClick("Blue", "rule-backfill|option:accept", "labBtn1").ok, "造旧档：确认应成功")
    local savedOld = LAB.panelRuntime:onSave()
    -- 新图包：unitDefs 带规则字段与初态
    LAB.panelRuntime = nil
    LAB.adapterInstance = nil
    LAB.bootConfig = {
        adapter = { runtime = rt, validateObjects = false, rosterState = rs },
        unitDefs = { { id = "u1", side = "FR", kind = "步兵", strength = 6,
            echelon = "battalion", nationality = "FR", old_guard = true, base = 6,
            printed_fire = 8, fire_group = "法国", fire_class = "线列步兵、工兵",
            state = "good", in_assault = false, assault_target = false, first_fire_used = false } },
        panelOpts = { runtime = rt, sideColors = { FR = "Blue", RU = "Red" } },
    }
    LAB.onGlobalEvent("onLoad", savedOld)
    local u = LAB.panelRuntime.units.g1
    eq(u.strength, 4, "旧档动态兵力不被覆盖")
    eq(u.echelon, "battalion", "旧档缺的 echelon 应补齐")
    eq(u.nationality, "FR", "旧档缺的 nationality 应补齐")
    eq(u.old_guard, true, "旧档缺的 old_guard 应补齐")
    eq(u.base, 6, "旧档缺的 base 应补齐")
    eq(u.printed_fire, 8, "旧档缺的 printed_fire 应补齐")
    eq(u.fire_group, "法国", "旧档缺的 fire_group 应补齐")
    eq(u.fire_class, "线列步兵、工兵", "旧档缺的 fire_class 应补齐")
    eq(u.state, "good", "旧档缺的 state 应补初态 good")
    eq(u.in_assault, false, "旧档缺的 in_assault 应补初态 false")
    eq(u.assault_target, false, "旧档缺的 assault_target 应补初态 false")
    eq(u.first_fire_used, false, "旧档缺的 first_fire_used 应补初态 false")
    -- 存档里已有的 state（如中途混乱）不得被初态覆盖
    LAB.panelRuntime.units.g1.state = "disorder"
    local savedMid = LAB.panelRuntime:onSave()
    LAB.panelRuntime = nil
    LAB.adapterInstance = nil
    LAB.onGlobalEvent("onLoad", savedMid)
    eq(LAB.panelRuntime.units.g1.state, "disorder", "存档里的 state 不得被 boot 初态覆盖")
    eq(LAB.panelRuntime.units.g1.strength, 4, "存档里的兵力仍以存档为准")
    LAB.bootConfig = nil
end

print("PASS boot board: 扫盘落格、盘外只记录、rosterState 挂载、重复扫盘重建、无扫盘能力失败、配置即装配、roster 构造")