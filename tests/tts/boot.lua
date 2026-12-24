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
    rosterState = { byGuid = { g1 = "inst1" }, instances = { inst1 = { id = "inst1", unitId = "u1" } },
        units = { u1 = { id = "u1", side = "FR" } } },
    runtime = runtime })
local scan = LAB.bootBoard()

yes(scan.ok, "扫盘应成功")
eq(scan.scanned, 4, "应扫到 4 枚有坐标的对象")
eq(scan.onBoard, 3, "应落下 3 枚到格")
eq(scan.outside, 1, "桌外对象应只记录在 outside")
eq(ad.positions.g1, onBoard[1], "g1 落格")
eq(ad.positions.g2, onBoard[2], "g2 落格")
eq(ad.positions.g3, onBoard[3], "g3 落格")
eq(ad.positions.g4, nil, "桌外对象不得落格")
eq(ad.rosterState.byGuid.g1, "inst1", "rosterState 应原样挂上")

-- 宿主没有扫盘能力时必须明确失败，不能假装装配成功
local blind = LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false,
    runtime = { getObject = function() return nil end } })
local res = LAB.bootBoard()
eq(res.ok, false, "无法列盘面时应返回失败")
eq(res.reason, "board listing unavailable", "失败原因应说明扫盘不可用")

print("PASS boot board: 扫盘落格、盘外只记录、rosterState 挂载、无扫盘能力明确失败")