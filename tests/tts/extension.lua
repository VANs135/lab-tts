-- 12.3 / 12.6.1 / 12.6.2：延展标记是图包无限袋里拖出来的贴片，摆进多格横队
-- 端格外侧那一格。扫盘要把它挂到那个单位上（并进 cells），接不上的只计数。
dofile("dist/moscowa/Global.lua")

local function yes(v, msg) assert(v, msg) end
local function eq(got, want, msg)
    assert(got == want, msg .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end

local bind = LAB.titleBindings.grid
local coords = LAB.coords
local function worldOf(hex)
    local c = coords.hexCenter(hex, bind)
    local w = LAB.calibration.imageToWorld(c)
    return { x = w.x, y = 1, z = w.z }
end
local function worldBetween(a, b)
    local ca, cb = coords.hexCenter(a, bind), coords.hexCenter(b, bind)
    local w = LAB.calibration.imageToWorld({ x = (ca.x + cb.x) / 2, y = (ca.y + cb.y) / 2 })
    return { x = w.x, y = 1, z = w.z }
end

-- 一个算子压在两格之间，另一个延展标记摆在沿轴向再往外一格。
local a = "034.060"
local b = coords.neighbor(a, "E", bind)
yes(b ~= nil, "要有相邻格")
-- 压格边时哪一格当 a、轴向叫什么由盘面几何给出，不能在这里假定。
local probe = coords.spanAtWorld(worldBetween(a, b), LAB.calibration.transform, bind)
yes(probe ~= nil, "格边中点应识别成跨格")
a, b = probe.a, probe.b
local axis = probe.side
local extHex = coords.neighbor(b, axis, bind)
yes(extHex ~= nil, "端格外侧要有格")

local objects = {
    unit = { guid = "unit", position = worldBetween(a, b) },
    ext = { guid = "ext", position = worldOf(extHex) },
    far = { guid = "far", position = worldOf("010.100") },
    loose = { guid = "loose", position = worldOf("012.100") },
}
function objects.unit:getName() return "步兵算子" end
function objects.ext:getName() return "延展标记" end
function objects.far:getName() return "延展标记" end
function objects.loose:getName() return "散落物件" end
local list = { objects.unit, objects.ext, objects.far, objects.loose }

local runtime = {
    listObjects = function() return list end,
    position = function(guid) return objects[guid] and objects[guid].position end,
    getObject = function(guid) return objects[guid] end,
    place = function() return true end,
    broadcast = function() end,
}

local ad = LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false,
    rosterState = { byGuid = { unit = "inst1" },
        instances = { inst1 = { id = "inst1", unitId = "u1" } },
        units = { u1 = { id = "u1", side = "FR", arm = "cavalry", points = 9 } } },
    runtime = runtime })
local scan = LAB.bootBoard()
yes(scan.ok, "扫盘应成功")
eq(scan.spans, 1, "压在格边上应识别成两格")
eq(scan.extensions, 1, "轴向那一格的延展标记应挂上")
eq(scan.extensionsUnassigned, 1, "不在轴上的延展标记只计数")
local span = ad.spans.unit
eq(type(span), "table", "该算子应记成跨格")
eq(#span.cells, 3, "延展后三格")
eq(span.cells[3], extHex, "第三格就是延展标记那一格")
eq(type(ad.extensions.unit), "table", "归属记在 extensions")
eq(ad.extensions.unit.hexes[1], extHex, "记录延展格")
eq(ad.extensions.unit.guids[1], "ext", "记录延展标记的 guid")

print("PASS extension markers: exhausted-out tile on the axis joins the line, off-axis stays unassigned")