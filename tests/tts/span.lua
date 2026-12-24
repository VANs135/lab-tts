-- 跨格阵型的盘面口径：算子摆在格边上就是同时占这两格，摆格心仍是单格。
-- 延展标记再往长里延长，那是标记侧的事，这里只测算子自身压住的两格。
local coords = dofile("tts/coords.lua")
local adapterModule = dofile("tts/adapter.lua")

local function yes(v, msg)
    assert(v, msg)
end

local function eq(got, want, msg)
    assert(got == want, msg .. ": expected " .. tostring(want) .. ", got " .. tostring(got))
end

local G = {
    ox = 138.1236, oy = 12813.3178, col = 121.5, row = 105.22208655980927,
    radius = 70.14805770653952, half = 60.75,
    colMin = 1, colMax = 68, rowMin = 0, rowMax = 120, edgeTolerance = 0.75,
    -- 真实图板是奇数行左偏半格；跨格判定必须在这个错位网格上成立，
    -- 用平网格测会算出另一条边。
    stagger = { parity = "odd", offset = -0.5 },
}

local BOARD = { cos = 1, sin = 0, scale = 0.5, tx = 3000, tz = -1200 }
local function boardWorld(u, v)
    return { x = BOARD.tx + BOARD.scale * u, z = BOARD.tz - BOARD.scale * v }
end
local function worldAt(hex)
    local c = coords.hexCenter(hex, G)
    assert(c, "hex center required: " .. tostring(hex))
    return boardWorld(c.x, c.y)
end
local function worldBetween(a, b)
    local ca = coords.hexCenter(a, G)
    local cb = coords.hexCenter(b, G)
    return boardWorld((ca.x + cb.x) / 2, (ca.y + cb.y) / 2)
end

-- 三个不共线锚点建立仿射变换
local anchorHexes = { "006.010", "040.005", "025.090" }
local anchors = {}
for _, hex in ipairs(anchorHexes) do
    anchors[#anchors + 1] = { hex = hex, world = worldAt(hex) }
end

local objects = {}
local runtime = { placed = {}, broadcasts = {} }
function runtime.getObject(guid)
    return objects[guid]
end
function runtime.broadcast(text)
    runtime.broadcasts[#runtime.broadcasts + 1] = text
end
function runtime.place(guid, world, hex)
    runtime.placed[#runtime.placed + 1] = { guid = guid, hex = hex }
    if objects[guid] then
        objects[guid]._world = world
    end
end
function runtime.position(guid)
    return objects[guid] and objects[guid]._world or nil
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

local guid = "span-guid-01"
objects[guid] = makeObject(guid, worldAt("034.060"))

local ruleUnits = { [guid] = { id = "span-unit", arm = "infantry", points = 6, formation = "line", hex = "034.060" } }
local ad = adapterModule.new({
    coords = coords, grid = G, anchors = anchors, runtime = runtime,
    ruleUnits = ruleUnits, positions = {}, validateObjects = false,
    formation = dofile("core/an_xxx/rules/formation.lua"),
})

-- ① 摆格心：单格，没有跨格记录
ad:syncPosition(guid, "034.060")
ad:onDrop("FR", objects[guid])
eq(ad.positions[guid], "034.060", "格心落格")
yes(ad:spanOf(guid) == nil, "摆格心不应产生跨格")
yes(ad.ruleUnits[guid].cells == nil, "单格单位不写 cells")

-- ② 摆格边中点：跨两格，主格是最近格，两格相邻
local sideHex = coords.neighbor("034.060", "SE", G)
yes(sideHex ~= nil, "SE 邻格应存在")
objects[guid]._world = worldBetween("034.060", sideHex)
local dropped = ad:onDrop("FR", objects[guid])
yes(dropped.ok, "落在格边上应被受理")
local span = ad:spanOf(guid)
yes(span ~= nil, "落在格边上应记成跨格")
local cells = { [span.a] = true, [span.b] = true }
yes(cells["034.060"] and cells[sideHex],
    "跨格两格应为 034.060/" .. sideHex .. "，实际 " .. span.a .. "/" .. span.b)
eq(#span.cells, 2, "跨格必须两格")
yes(coords.adjacent(span.a, span.b, G), "跨格两格必须相邻")
eq(ad.positions[guid], span.a, "positions 记在主格")
eq(ad.ruleUnits[guid].deployed_hexes, 2, "跨格单位 deployed_hexes = 2")
eq(#ad.ruleUnits[guid].cells, 2, "跨格单位写回两格")

-- ③ 读回：describeGuid 带 cells，堆叠仍按主格
local info = ad:describeGuid(guid)
yes(info.cells ~= nil and #info.cells == 2, "describeGuid 应给出两格")
yes(info.spanSide ~= nil, "describeGuid 应给出跨格朝向")
yes(ad.stacks[span.a] and #ad.stacks[span.a] >= 1, "堆叠仍挂在主格上")

-- ④ 再摆回格心：跨格记录必须清掉，不能留脏数据
objects[guid]._world = worldAt("034.061")
ad:onDrop("FR", objects[guid])
yes(ad:spanOf(guid) == nil, "摆回格心应清除跨格")
eq(ad.positions[guid], "034.061", "位置更新为新区格心")
eq(ad.ruleUnits[guid].deployed_hexes, 1, "回到单格时 deployed_hexes 归 1")
yes(ad.ruleUnits[guid].cells == nil, "回到单格时清掉 cells")

-- ⑤ 直接给 syncPosition 传不相邻的两格必须被拒
local bad = ad:syncPosition(guid, "034.061", nil, { a = "034.061", b = "040.100" })
yes(not bad.ok and bad.reason == "span hexes must be adjacent", "不相邻的两格不得记为跨格")
local bad2 = ad:syncPosition(guid, "034.061", nil, { a = "034.061" })
yes(not bad2.ok and bad2.reason == "span needs two hexes", "只给一格不得记为跨格")

-- ⑥ 扫盘：盘上压在格边上的算子装配成跨格，摆格心的仍是单格
local scanAd = adapterModule.new({
    coords = coords, grid = G, anchors = anchors, runtime = runtime,
    ruleUnits = ruleUnits, positions = {}, validateObjects = false,
})
scanAd.spans = {}
local spanAd = adapterModule.new({
    coords = coords, grid = G, anchors = anchors, runtime = runtime,
    ruleUnits = ruleUnits, positions = {}, validateObjects = false,
})
local world2 = worldBetween("035.030", coords.neighbor("035.030", "E", G))
local placed = scanAd.coords.spanAtWorld(world2, scanAd.transform, G)
yes(placed ~= nil and #placed.cells == 2, "扫盘用 spanAtWorld 应识别出格边中点")
local atCenter = scanAd.coords.spanAtWorld(worldAt("035.030"), scanAd.transform, G)
yes(atCenter == nil, "扫盘用 spanAtWorld 判格心为单格")
yes(spanAd ~= nil, "adapter 可重复构造")

-- ⑦ 跨格资格：摆成两格必须满足 12.6.1/12.6.2 的格数规则
local formation = dofile("core/an_xxx/rules/formation.lua")
local function spanCheck(unit, _span)
    local res = formation.validateFormation({
        arm = unit.arm, strength = unit.points, formation = unit.formation or "line", cells = 2,
        terrains = { { name = "Clear" }, { name = "Clear" } },
    })
    if res.status == "violation" then
        return false, res.reason
    end
    return true
end

local function spanAdapter(guid, unit, hex)
    objects[guid] = makeObject(guid, worldAt(hex))
    local units = { [guid] = unit }
    local a = adapterModule.new({ coords = coords, grid = G, anchors = anchors, runtime = runtime,
        ruleUnits = units, positions = {}, validateObjects = false, spanCheck = spanCheck,
        formation = formation })
    a:syncPosition(guid, hex)
    return a
end

-- 3 点步兵摆两格横队：12.6.1 至少要 5 点，不得跨格
local weak = spanAdapter("span-guid-02", { id = "u2", arm = "infantry", points = 3, formation = "line" }, "036.040")
local weakNb = coords.neighbor("036.040", "E", G)
objects["span-guid-02"]._world = worldBetween("036.040", weakNb)
weak:onDrop("FR", objects["span-guid-02"])
yes(weak:spanOf("span-guid-02") == nil, "3 点步兵不得摆成两格横队")
eq(weak.spanRejects["span-guid-02"], "line_infantry_two_cells_requires_5", "拒收原因应为 12.6.1 的两格至少 5 点")

-- 6 点步兵：可以两格
local strong = spanAdapter("span-guid-03", { id = "u3", arm = "infantry", points = 6, formation = "line" }, "036.040")
local strongNb = coords.neighbor("036.040", "E", G)
objects["span-guid-03"]._world = worldBetween("036.040", strongNb)
strong:onDrop("FR", objects["span-guid-03"])
yes(strong:spanOf("span-guid-03") ~= nil, "6 点步兵应可摆两格横队")

-- 骑兵 6 点最多 ceil(6/4)=2 格：允许；3 点最多 1 格：拒绝
local cav = spanAdapter("span-guid-04", { id = "u4", arm = "cavalry", points = 6, formation = "line" }, "037.040")
local cavNb = coords.neighbor("037.040", "E", G)
objects["span-guid-04"]._world = worldBetween("037.040", cavNb)
cav:onDrop("FR", objects["span-guid-04"])
yes(cav:spanOf("span-guid-04") ~= nil, "6 点骑兵应可摆两格横队")

local weakCav = spanAdapter("span-guid-05", { id = "u5", arm = "cavalry", points = 3, formation = "line" }, "037.040")
local weakCavNb = coords.neighbor("037.040", "E", G)
objects["span-guid-05"]._world = worldBetween("037.040", weakCavNb)
weakCav:onDrop("FR", objects["span-guid-05"])
yes(weakCav:spanOf("span-guid-05") == nil, "3 点骑兵最多 1 格，不得跨格")

-- 炮兵没有多格横队：一律单格
local gun = spanAdapter("span-guid-06", { id = "u6", arm = "artillery", points = 4, formation = "line" }, "038.040")
local gunNb = coords.neighbor("038.040", "E", G)
objects["span-guid-06"]._world = worldBetween("038.040", gunNb)
gun:onDrop("FR", objects["span-guid-06"])
yes(gun:spanOf("span-guid-06") == nil, "炮兵不得摆成两格横队")

print("span: ok")
-- 12.6.3：adapter 从盘面两格与算子朝向给出受击面。
local sp = ad:spanOf(guid)
assert(sp == nil, "单格单位没有跨格信息")
ad.spans = { [guid] = { a = "034.061", b = "035.061", side = "E" } }
ad.ruleUnits[guid].facing = "NE"
local sides = ad:lineSides(guid)
assert(type(sides) == "table", "两格横队应能给出受击面：" .. tostring(sides))
assert(#sides.front == 4 and #sides.flank == 2 and #sides.rear == 4 and sides.oblique == nil)
assert(sides.front[1].cell == "a" and sides.front[1].side == "NE" and sides.front[2].side == "NW")
assert(sides.flank[1].side == "W" and sides.flank[2].side == "E")
print("span PASS")

-- 12.6.6 防御侧翼：侧翼格内是朝本单位张开的友军横队时，这条侧翼按前方处理。
objects[guid]._world = worldBetween("034.060", sideHex)
ad:onDrop("FR", objects[guid])
local spA = ad:spanOf(guid)
yes(spA ~= nil and coords.adjacent(spA.a, spA.b, G), "两格横队跨 034.060 与其邻格")
ad.ruleUnits[guid].side = "FR"
ad.ruleUnits[guid].facing = "NE"
local dsA = ad:defenseSides(guid)
eq(type(dsA), "table", "两格横队应能给出受击面：" .. tostring(dsA))
eq(#dsA.flank, 2, "没友军掩护时两条侧翼都还是侧翼")
eq(dsA.flank[1].side, ({ E = "W", W = "E", NE = "SW", SW = "NE", NW = "SE", SE = "NW" })[spA.side],
   "a 的侧翼是轴向的反方向")
eq(dsA.flank[2].side, spA.side, "b 的侧翼就是轴向")
local friendHex = dsA.flank[1].hex
yes(friendHex ~= nil, "侧翼格要能算出邻格")
local friendGuid = "span-guid-friend"
objects[friendGuid] = makeObject(friendGuid, worldAt(friendHex))
ad.ruleUnits[friendGuid] = {
    id = "span-friend", side = "FR", arm = "infantry", points = 6, formation = "line",
    facing = { edges = { "NW", "W" } }, hex = friendHex,
}
ad:syncPosition(friendGuid, friendHex)
local dsB = ad:defenseSides(guid)
eq(#dsB.refused_flank, 1, "侧翼格内的友军横队朝它张开，这条侧翼应为防御侧翼")
eq(dsB.refused_flank[1].side, dsA.flank[1].side, "防御侧翼仍是 a 的那条边")
eq(dsB.refused_flank[1].by, friendGuid, "掩护方记在 by")
eq(#dsB.flank, 1, "另一条侧翼没人掩护，仍是侧翼")
eq(#dsB.front, 5, "防御侧翼并入前方后前方为 5 条")
-- 12.6.6.1 村庄格内横队整格没有侧翼
ad.opts.terrainOf = function() return "Village" end
local dsV = ad:defenseSides(guid)
eq(dsV.no_flank, true, "村庄格内横队没有侧翼")
eq(#dsV.flank, 0, "村庄格内不剩侧翼边")
eq(#dsV.refused_flank, 0, "村庄格内不需要防御侧翼掩护")
ad.opts.terrainOf = nil

-- 12.3 / 12.6.1 / 12.6.2：多格横队再往外延长靠延展标记，只认沿轴向的那一格。
local extAd = spanAdapter("span-guid-cav", { id = "u7", arm = "cavalry", points = 9,
    formation = "line", side = "FR", facing = "NE" }, "039.040")
local extNb = coords.neighbor("039.040", "E", G)
objects["span-guid-cav"]._world = worldBetween("039.040", extNb)
extAd:onDrop("FR", objects["span-guid-cav"])
local cavSpan = extAd:spanOf("span-guid-cav")
yes(cavSpan ~= nil, "9 点骑兵应可摆两格横队")
local axis = cavSpan.side
local headB = cavSpan.b
local headA = cavSpan.a
local extB = coords.neighbor(headB, axis, G)
local extA = coords.neighbor(headA, coords.OPPOSITE[axis], G)
yes(extB ~= nil and extA ~= nil, "两端都要有外侧邻格")
-- 9 点骑兵上限 ceil(9/4)=3 格：接一格可以，两格就超了
local grow = extAd:extendCells("span-guid-cav", { extB })
eq(grow.ok, true, "延长一格应被受理：" .. tostring(grow.reason))
eq(#grow.cells, 3, "延长后三格")
eq(#extAd.spans["span-guid-cav"].cells, 3, "span 记三格")
eq(#extAd.ruleUnits["span-guid-cav"].cells, 3, "单位 cells 写回三格")
eq(extAd.ruleUnits["span-guid-cav"].deployed_hexes, 3, "deployed_hexes = 3")
local over = extAd:extendCells("span-guid-cav", { extA })
eq(over.ok, false, "超上限必须拒")
eq(over.reason, "extension_exceeds_cell_limit", "骑兵格数上限是 ceil(兵力/4)")
eq(#extAd.spans["span-guid-cav"].cells, 3, "被拒时不改格子")
-- 不在轴上的格不算延长（拿一格远离这条横队的地图格）
local offAxis = "010.100"
local stray = extAd:extendCells("span-guid-cav", { offAxis })
eq(stray.ok, true, "接不上的标记不报错")
eq(#stray.unassigned, 1, "接不上的标记原样退回")
eq(#extAd.spans["span-guid-cav"].cells, 3, "退回的标记不并进格子")

-- 三格横队的受击面：6 前、6 后、2 侧（两端各一条）
extAd.ruleUnits["span-guid-cav"].facing = "NE"
local three, whyThree = extAd:lineSides("span-guid-cav")
eq(type(three), "table", "三格横队应能给出受击面： " .. tostring(whyThree))
eq(#three.front, 6, "三格前方边")
eq(#three.rear, 6, "三格后方边")
eq(#three.flank, 2, "三格只剩两端两条侧翼")
eq(three.labels[3], "c", "第三格标签")
eq(three.flank[2].cell, "c", "末格的侧翼挂在第三格")

-- 步兵上限是 2 格：延展一律拒（12.6.1）
local infAd = spanAdapter("span-guid-inf", { id = "u8", arm = "infantry", points = 8,
    formation = "line", side = "FR", facing = "NE" }, "041.040")
local infNb = coords.neighbor("041.040", "E", G)
objects["span-guid-inf"]._world = worldBetween("041.040", infNb)
infAd:onDrop("FR", objects["span-guid-inf"])
local infSpan = infAd:spanOf("span-guid-inf")
yes(infSpan ~= nil, "8 点步兵两格横队")
local infExt = coords.neighbor(infSpan.b, infSpan.side, G)
local infGrow = infAd:extendCells("span-guid-inf", { infExt })
eq(infGrow.ok, false, "步兵不得延到第三格")
eq(infGrow.reason, "extension_exceeds_cell_limit", "12.6.1 步兵至多两格")

-- 明确不是横队的单位不带延展
extAd.ruleUnits["span-guid-cav"].formation = "column"
eq(extAd:extendCells("span-guid-cav", { extB }).reason, "extension_requires_line", "非横队不接延展")
extAd.ruleUnits["span-guid-cav"].formation = "line"

print("span extension PASS")
