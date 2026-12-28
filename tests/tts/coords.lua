-- T19：六角格标定（行间半格错位 + 图板分段映射）。
-- 数据全部自造，不含真实地图资料；真实误差核在 private 的标定脚本里单独跑。
local coords = dofile("tts/coords.lua")
local calib = dofile("titles/moscowa/bindings/calibration.lua")

local function yes(v, msg) assert(v, msg) end
local function near(got, want, tol, msg)
    local d = math.abs(got - want)
    assert(d <= tol, string.format("%s：期望 %.4f±%.4f，实际 %.4f", msg, want, tol, got))
end

local flat = { ox = 138.1236, oy = 12813.3178, col = 121.5, row = 105.22208655980927, radius = 70.14805770653952 }
local hex = { ox = flat.ox, oy = flat.oy, col = flat.col, row = flat.row, radius = flat.radius,
    stagger = { parity = "odd", offset = -0.5 } }

local function dist(g, a, b)
    local ax, ay = coords.center(coords.parseHex(a), select(2, coords.parseHex(a)), g)
    local bx, by = coords.center(coords.parseHex(b), select(2, coords.parseHex(b)), g)
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- ① 没有错位时六角拓扑不成立：正下方两个邻格与右侧邻格不等距
near(dist(flat, "034.060", "035.060"), flat.col, 1e-6, "无错位时 E 邻格仍应为列宽")
yes(math.abs(dist(flat, "034.060", "035.061") - flat.col) > 30,
    "无错位时 SE 邻格不应与 E 邻格等距（说明矩形网格模型与该图的六角拓扑不符）")

-- ② 加上"偶数行左半格"后，六个邻格全部等距，且等于列宽
for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
    local nb = coords.neighbor("034.060", side, hex)
    yes(nb ~= nil, side .. " 邻格应存在")
    near(dist(hex, "034.060", nb), hex.col, 1e-6, side .. " 邻格距离应等于列宽")
end
-- 奇数行出发同样成立
for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
    local nb = coords.neighbor("034.061", side, hex)
    yes(nb ~= nil, "奇数行 " .. side .. " 邻格应存在")
    near(dist(hex, "034.061", nb), hex.col, 1e-6, "奇数行 " .. side .. " 邻格距离应等于列宽")
end

-- ③ 六角外接半径与 grid.radius 自洽
near(hex.col / math.sqrt(3), hex.radius, 1e-3, "列宽应等于 sqrt(3)*radius")
near(hex.row, 1.5 * hex.radius, 1e-3, "行距应等于 1.5*radius")

-- ④ 图面点落格：格心自己必须落回本格（含错位行）
for _, id in ipairs({ "034.060", "035.061", "035.059", "001.000", "068.120" }) do
    local c, r = coords.parseHex(id)
    local x, y = coords.center(c, r, hex)
    local hit = coords.hexAtImage(x, y, hex, { edgeTolerance = 1e-6 })
    yes(hit.ok, id .. " 格心应落格")
    assert(hit.hex == id, string.format("%s 格心落回了 %s", id, tostring(hit.hex)))
    yes(not hit.ambiguous, id .. " 格心不应判为模糊")
end

-- ⑤ 奇数行向左半格，偶数行不动。这是**旧口径的对照夹具**（offset=-0.5）：M.step
-- 的列差方向必须跟着 offset 反号，所以两个方向都要各锁一组断言（见 ⑤.1）。
local x_even = coords.center(1, 0, hex)
local x_odd = coords.center(1, 1, hex)
near(x_even, flat.ox + flat.col, 1e-6, "偶数行 001.000 不应偏移")
near(x_odd, flat.ox + flat.col - flat.col / 2, 1e-6, "奇数行 001.001 应左移半格")

-- ⑤.1 地图／标定口径（= titles/moscowa/bindings/tts.lua 的 grid）：奇数行向**东**
-- 偏半格，`ox` 是标定件「列 0」的原点 138.1236 − COL = 16.6236，偶数行不做偏移。
-- 断言直接对着图板标定件量出的 center_px（该文件只存 1 位小数，故容差 0.05）；
-- 适配网格也必须落在图上量出来的那侧：偶数行的行间邻格在 SE/SW（不是西侧的 SW/NW 对）。
local mpg = { ox = 16.6236, oy = flat.oy, col = flat.col, row = flat.row, radius = flat.radius,
    stagger = { parity = "odd", offset = 0.5 } }
local function cx(id)
    local c, r = coords.parseHex(id)
    return coords.center(c, r, mpg)
end
near(cx("001.000"), 138.1, 0.05, "地图口径 001.000 格心应等于标定件 center_px")
near(cx("001.001"), 198.9, 0.05, "地图口径 001.001 格心应等于标定件 center_px")
near(cx("006.026"), 745.6, 0.05, "地图口径 006.026 格心应等于标定件 center_px")
near(cx("001.001") - cx("001.000"), flat.col / 2, 1e-6, "奇数行应比偶数行偏东半格")
for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
    local nb = coords.neighbor("034.060", side, mpg)
    yes(nb ~= nil, "地图口径偶数行 " .. side .. " 邻格应存在")
    near(dist(mpg, "034.060", nb), mpg.col, 1e-6, "地图口径 " .. side .. " 邻格距离应等于列宽")
end
assert(coords.neighbor("034.060", "SE", mpg) == "034.061" and
    coords.neighbor("034.060", "SW", mpg) == "033.061",
    "地图口径偶数行的行间邻格应在东侧（SE/SW）")
assert(coords.neighbor("019.055", "NE", mpg) == "020.054",
    "地图口径下 019.055 与 020.054 应相邻（图板量出的过河点 F014；奇数行东北侧）")

-- ⑥ 分段映射：往返一致
local tf = calib.transform
yes(tf.ok, "标定变换应标记 ok")
for _, p in ipairs({ { x = 259.6, y = 12813.3 }, { x = 4269.1, y = 186.7 }, { x = 8400.1, y = 6500 },
    { x = 1000, y = 6535 }, { x = 1000, y = 6536 } }) do
    local w = coords.imageToWorld(p, tf)
    yes(w ~= nil, "imageToWorld 应给出世界坐标")
    local back = coords.worldToImage(w, tf)
    near(back.x, p.x, 1e-6, "x 往返一致")
    near(back.y, p.y, 1e-6, "y 往返一致")
end

-- ⑦ 分界两侧的世界坐标必须连续（差小于 0.05 英寸）
local up = coords.imageToWorld({ x = 1000, y = calib.constants.splitCy }, tf)
local down = coords.imageToWorld({ x = 1000, y = calib.constants.splitCy + 1 }, tf)
yes(math.abs(up.z - down.z) < 0.05, string.format("分界处 z 跳变 %.4f 英寸过大", math.abs(up.z - down.z)))

-- ⑧ 世界坐标 -> 格：用 calibration 的圆心反推，落在同一格
local c2, r2 = coords.parseHex("034.060")
local cx, cy = coords.center(c2, r2, hex)
local world = coords.imageToWorld({ x = cx, y = cy }, tf)
local got = coords.worldToHex(world, tf, hex, { edgeTolerance = 1e-6 })
yes(got.ok and got.hex == "034.060", "世界坐标应换算回 034.060，实际 " .. tostring(got.hex))

-- ⑨ 反向保护：把 parity 换成错的一侧，落格残差必须明显变大（半格量级）
-- 做法：取奇数行格心作为"真实棋子位置"，在错误 parity 的网格里找回最近格心。
local wrong = { ox = flat.ox, oy = flat.oy, col = flat.col, row = flat.row, radius = flat.radius,
    stagger = { parity = "even", offset = -0.5 } }
local worst = 0
for c = 10, 60 do
    for _, r in ipairs({ 61, 63, 65 }) do
        local gx, gy = coords.center(c, r, hex)
        local hit = coords.hexAtImage(gx, gy, wrong, { edgeTolerance = 1e-6 })
        yes(hit.ok, "错误 parity 下仍应能返回一个格")
        local wx, wy = coords.center(coords.parseHex(hit.hex), select(2, coords.parseHex(hit.hex)), wrong)
        local d = math.sqrt((wx - gx) ^ 2 + (wy - gy) ^ 2)
        if d > worst then worst = d end
    end
end
yes(worst > hex.col * 0.4, string.format("换错 parity 后残差应到半格量级，实际最大仅 %.1fpx", worst))

-- ⑩ 装配：不自定 grid 时采用作品标定（api.calibration），自定 grid 时不覆盖
yes(type(LAB) == "table" and type(LAB.calibration) == "table", "打包产物应带 calibration 模块")
local bind = LAB.titleBindings.grid
local world_hex = function(id)
    local c = LAB.coords.hexCenter(id, bind)
    local w = LAB.calibration.imageToWorld(c)
    return { x = w.x, z = w.z, y = 1 }
end
for _, id in ipairs({ "034.060", "035.061", "001.000", "068.120" }) do
    local w = world_hex(id)
    local hit = LAB.coords.worldToHex(w, LAB.calibration.transform, bind, { edgeTolerance = 1e-6 })
    yes(hit.ok and hit.hex == id, string.format("装配路径应把 %s 的世界坐标换算回本格，实际 %s", id, tostring(hit.hex)))
end
local ad = LAB.installAdapter({ positions = {}, ruleUnits = {}, validateObjects = false,
    runtime = { getObject = function() return nil end, place = function() return true end } })
yes(ad.transform == LAB.calibration.transform, "不自定 grid 时应采用作品标定")
local ad2 = LAB.installAdapter({ grid = flat, positions = {}, ruleUnits = {}, validateObjects = false,
    runtime = { getObject = function() return nil end, place = function() return true end } })
yes(ad2.transform == nil, "自定 grid 时不得套用作品标定")

-- ⑪ 盘面口径：算子摆在格边上就是跨这两格的两格阵型
local function mid(a, b)
    local ac, ar = coords.parseHex(a)
    local bc, br = coords.parseHex(b)
    local ax, ay = coords.center(ac, ar, hex)
    local bx, by = coords.center(bc, br, hex)
    return (ax + bx) / 2, (ay + by) / 2
end
for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
    local a = "034.060"
    local b = coords.neighbor(a, side, hex)
    local mx, my = mid(a, b)
    local span = coords.spanAtImage(mx, my, hex)
    yes(span ~= nil, side .. " 方向的格边中点应判为跨格")
    local set = { [span.a] = true, [span.b] = true }
    yes(set[a] and set[b],
        string.format("%s 方向跨格应为 %s/%s，实际 %s/%s", side, a, b, span.a, span.b))
    yes(#span.cells == 2, "跨格必须给出两格")
    assert(coords.neighbor(span.a, span.side, hex) == span.b,
        side .. " 方向的 side 应从 a 指向 b")
    -- 摆格心是单格阵型，不能误判成跨格
    local ax, ay = coords.center(coords.parseHex(a), select(2, coords.parseHex(a)), hex)
    yes(coords.spanAtImage(ax, ay, hex) == nil, side .. " 方向摆格心不应判为跨格")
end
-- 世界坐标同口径：边中点跨格、格心单格
local sx, sy = mid("034.060", coords.neighbor("034.060", "SE", hex))
local sw = coords.imageToWorld({ x = sx, y = sy }, tf)
local wspan = coords.spanAtWorld(sw, tf, hex)
yes(wspan ~= nil and #wspan.cells == 2, "世界坐标下格边中点也应判为跨格")

-- 地图外侧的垂直平分线不能无限延长跨格区域。
local ex, ey = mid("035.000", "036.000")
local offY = ey + hex.row
yes(coords.spanAtImage(ex, ey, hex) ~= nil, "边界行内仍可跨格")
yes(coords.hexAtImage(ex, offY, hex).outside, "预备区应在图外")
yes(coords.spanAtImage(ex, offY, hex) == nil, "图外预备队不能被跨格吸入边界行")
yes(coords.spanAtWorld(coords.imageToWorld({x=ex, y=offY}, tf), tf, hex) == nil,
    "世界坐标扫盘也必须排除图外预备队")
yes(coords.spanAtImage(ex, ey, hex, { maxDistance = hex.col / 3 }) == nil,
    "跨格须遵守自定义落点距离限制")

-- #101 格距直接计算必须与原相邻格搜索完全一致，含边界、反向、奇偶行。
for _,stagger in ipairs({false,{offset=0.5,parity="odd"},{offset=-0.5,parity="odd"},
        {offset=0.5,parity="even"},{offset=-0.5,parity="even"}}) do
    local g={colMin=1,colMax=5,rowMin=1,rowMax=5,stagger=stagger}
    local cells={}
    for i=1,5 do for j=1,5 do cells[#cells+1]=coords.formatHex(i,j) end end
    for _,x in ipairs(cells) do for _,y in ipairs(cells) do
        assert(coords.distance(x,y,g)==coords.route(x,y,g).steps,x.." -> "..y)
    end end
    assert(not coords.distance("000.001","001.001",g))
    assert(not coords.distance("bad","001.001",g))
end
