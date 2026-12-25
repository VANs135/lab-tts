-- 军士气标记联动（通规 20.3）：等级报告 → 盘面 CORPS 标记移到当前等级框。
-- 覆盖：按方+军取档位（法俄同名军靠 GUID 区分）、目标坐标几何（含轨面拖动跟随）、
-- 整份同步与缺件跳过、无放置通道时不假装成功。
local markers = dofile("tts/morale_markers.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end
local function assertNear(actual, expected, tol, label)
    if type(actual) ~= "number" or math.abs(actual - expected) > tol then
        error(string.format("%s: expected ~%s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end
local function assertTruthy(v, label) if not v then error(label or "expected truthy", 2) end end

-- 假 runtime：轨面对象给 live 位置/缩放/视觉尺寸，标记对象记录 setPosition。
-- Custom_Tile 视觉宽 ≠ scale.x：scale20 实宽约 29.84（基网格 1.492），用 bounds.size.x 标定。
local function makeRuntime(frPos, ruPos, scale, omit)
    local placed, objects = {}, {}
    omit = omit or {}
    local function trackObj(pos)
        return {
            getPosition = function() return pos end,
            getScale = function() return scale end,
            getBounds = function() return { size = { x = scale.x * 1.492, z = scale.z * 2.0 } } end,
        }
    end
    objects["fd5872"] = trackObj(frPos)
    objects["d4f6af"] = trackObj(ruPos)
    for _, mk in ipairs(markers.MARKERS) do
        objects[mk.guid] = { setPosition = function(pt) placed[mk.guid] = pt; return true end }
    end
    if omit.track then objects[omit.track] = nil end
    if omit.marker then objects[omit.marker] = nil end
    if omit.noBounds then
        for _, g in ipairs({ "fd5872", "d4f6af" }) do
            if objects[g] then objects[g].getBounds = nil end
        end
    end
    local rt = {}
    function rt.getObject(guid) return objects[guid] end
    function rt.place(guid, world)
        local o = objects[guid]
        if o and o.setPosition then return o.setPosition(world) end
        return false
    end
    return rt, placed
end

local frHome = { x = -78.518, y = 1.55, z = -122.226 }
local ruHome = { x = 87.211, y = 1.32, z = -120.737 }
local scale20 = { x = 20, y = 1, z = 20 }

-- ① 取档位：法俄都有 III Corps，必须按方区分，不能串。
local report = { rows = {
    { side = "FR", corps = "I Corps", level = 2 },
    { side = "FR", corps = "III Corps", level = 0 },
    { side = "RU", corps = "III Corps", level = 1 },
    { side = "RU", corps = "II Corps", level = 3 },
} }
assertEq(markers.levelOf(report, "FR", "III Corps"), 0, "FR III level")
assertEq(markers.levelOf(report, "RU", "III Corps"), 1, "RU III level")
assertEq(markers.levelOf(report, "FR", "I Corps"), 2, "FR I level")
assertEq(markers.levelOf(report, "FR", "Vielle Garde"), nil, "absent corps nil")
assertEq(markers.levelOf(nil, "FR", "I Corps"), nil, "nil report nil")

-- ② 目标坐标：法军 I Corps 在 Level 0，轨面在原位 → x≈-80.09（=标记原位）、z=行原位、y=轨面+0.15。
--    比例尺用视觉宽 29.84（scale20×1.492），不是 scale.x=20。
local rt = makeRuntime(frHome, ruHome, scale20)
local mkI = markers.MARKERS[1]
assertEq(mkI.guid, "86b631", "I Corps guid")
local p0 = markers.targetPoint(rt, mkI, 0)
assertNear(p0.x, -80.094, 0.05, "FR I L0 x")
assertNear(p0.z, -112.94, 0.001, "FR I row z")
assertNear(p0.y, 1.70, 0.001, "marker y above track")
-- Level 3 应比 Level 0 靠右约 13.22（列距 ~4.41×3，视觉宽比例尺）。
local p3 = markers.targetPoint(rt, mkI, 3)
assertNear(p3.x, -66.871, 0.05, "FR I L3 x")
assertTruthy(p3.x > p0.x, "higher level moves right")
-- 无 getBounds 时退 scale.x×1.492，结果一致。
local rtNB = makeRuntime(frHome, ruHome, scale20, { noBounds = true })
local pnb = markers.targetPoint(rtNB, mkI, 3)
assertNear(pnb.x, p3.x, 0.001, "fallback span matches bounds")

-- ③ 轨面被拖动：标记目标随轨面平移（行偏移相对轨心不变）。
local dragged = { x = frHome.x + 10, y = frHome.y, z = frHome.z + 5 }
local rt2 = makeRuntime(dragged, ruHome, scale20)
local pd = markers.targetPoint(rt2, mkI, 0)
assertNear(pd.x, p0.x + 10, 0.001, "dragged track x follows")
assertNear(pd.z, p0.z + 5, 0.001, "dragged track z follows")

-- ④ 整份同步：15 个军全有档位 → 全移动、无跳过，落点与 targetPoint 一致。
local fullRows = {}
for _, mk in ipairs(markers.MARKERS) do
    fullRows[#fullRows + 1] = { side = mk.side, corps = mk.corps, level = (mk.side == "FR") and 1 or 2 }
end
local rt3, placed3 = makeRuntime(frHome, ruHome, scale20)
local res = markers.sync({ rows = fullRows }, rt3)
assertEq(res.ok, true, "sync ok")
assertEq(#res.moved, 15, "all 15 markers moved")
assertEq(#res.skipped, 0, "none skipped")
-- 法俄同名 III Corps 落到各自轨面（x 一负一正），不串。
local frIII, ruIII
for _, mk in ipairs(markers.MARKERS) do
    if mk.corps == "III Corps" then
        if mk.side == "FR" then frIII = placed3[mk.guid] else ruIII = placed3[mk.guid] end
    end
end
assertTruthy(frIII.x < 0 and ruIII.x > 0, "FR/RU III markers on separate tracks")

-- ⑤ 缺件跳过：某军无档位 → 跳过；轨面对象缺失 → 该方标记跳过；不中断其余。
local partial = { rows = { { side = "FR", corps = "I Corps", level = 0 } } }
local rt4, placed4 = makeRuntime(frHome, ruHome, scale20)
local res4 = markers.sync(partial, rt4)
assertEq(#res4.moved, 1, "only I Corps moved")
assertEq(#res4.skipped, 14, "rest skipped for no level")
assertTruthy(placed4["86b631"], "I Corps placed")
-- 俄军轨面缺失：俄军标记全跳过，法军仍动。
local rt5 = makeRuntime(frHome, ruHome, scale20, { track = "d4f6af" })
local res5 = markers.sync({ rows = fullRows }, rt5)
assertEq(#res5.moved, 7, "french 7 moved when russian track missing")
assertEq(#res5.skipped, 8, "russian 8 skipped")

-- ⑥ 无放置通道 / 无报告：不假装成功。
assertEq(markers.sync({ rows = fullRows }, {}).ok, false, "no place channel fails")
assertEq(markers.sync(nil, rt3).ok, false, "no report fails")

print("morale_markers.lua OK")