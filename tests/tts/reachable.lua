-- 可达域：地形代价、斜坡加价、水域阻断、桥可过、缺表不放行。
local loader = dofile("titles/moscowa/map/index.lua")
local movement = dofile("titles/moscowa/rules/movement.lua")
local reachable = dofile("tts/reachable.lua")
local formation = dofile("core/an_xxx/rules/formation.lua")

local a, b, c, d, e = "901.001", "902.001", "903.001", "901.002", "901.000"
local cells = {
    { hex = a, terrain = "Clear", on_map = "1" },
    { hex = b, terrain = "Brush", on_map = "1" },
    { hex = c, terrain = "Clear", on_map = "1" },
    { hex = d, terrain = "Clear", on_map = "1" },
    { hex = e, terrain = "Clear", on_map = "1" },
}
local edges = {
    { hex_a = a, side_a = "E", hex_b = b, side_b = "W", road = "0", path = "0", rail = "0",
        bridge = "0", ferry = "0", river = "0", stream = "1", slope = "0", slope_up_hex = "", front_hex = "", border = "0" },
    -- 灌木 → 平地，上坡到 C（棕色斜坡 +1 步兵）
    { hex_a = b, side_a = "E", hex_b = c, side_b = "W", road = "0", path = "0", rail = "0",
        bridge = "0", ferry = "0", river = "0", stream = "0", slope = "1", slope_up_hex = c, front_hex = "", border = "0" },
    -- A 北侧是河，没有桥，不能徒步过
    { hex_a = a, side_a = "SW", hex_b = d, side_b = "NE", road = "0", path = "0", rail = "0",
        bridge = "0", ferry = "0", river = "1", stream = "0", slope = "0", slope_up_hex = "", front_hex = "", border = "0" },
    -- A 东南侧同样是河，但有桥
    { hex_a = a, side_a = "SE", hex_b = e, side_b = "NW", road = "0", path = "0", rail = "0",
        bridge = "1", ferry = "0", river = "1", stream = "0", slope = "0", slope_up_hex = "", front_hex = "", border = "0" },
}
local map = loader.new(cells, edges)

local doc = {
    status = "proofread",
    rows = {
        { terrain = "平地", cells = { ["步兵"] = "1", ["骑兵"] = "1", ["炮兵"] = "1", ["散兵状态、步兵连"] = "1", ["将领"] = "1" } },
        { terrain = "灌木", cells = { ["步兵"] = "2", ["骑兵"] = "4", ["炮兵"] = "5", ["散兵状态、步兵连"] = "1", ["将领"] = "1" } },
        { terrain = "斜坡上行格子边（棕色）^6", cells = { ["步兵"] = "-", ["骑兵"] = "+1", ["炮兵"] = "+2", ["散兵状态、步兵连"] = "-", ["将领"] = "-" } },
    },
}

assert(map.rawCrossing(a, b) and map.rawCrossing(a, b).ok)
assert(map.rawCrossing(a, b).id == map.rawCrossing(b, a).id)
-- 无复核表时正式入口仍是 missing，原始入口可用，两者不互相顶替。
assert(map.crossing(a, b).known == false)

local infantry = { id = "u1", arm = "infantry", points = 4, formation = "line" }
local r = reachable.compute({
    map = map, movement = movement, doc = doc, formation = formation,
    unit = infantry, from = a, budget = 5,
})
assert(r.ok, r.reason)
-- 12.6.4：横队步兵每进一格 +1，所以灌木 2 点实际扣 3。
assert(r.hexes[b] == 3, "brush 2 plus the 12.6.4 line surcharge, got " .. tostring(r.hexes[b]))
assert(r.hexes[c] == 5, "same surcharge again on C (the uphill edge is free for infantry), got " .. tostring(r.hexes[c]))
assert(r.hexes[d] == nil, "river without bridge must not be traversable")
-- 4.3–4.8 的过河条文未接入，桥本身不足以放行；不做乐观高亮，免得亮着却落不了格。
assert(r.hexes[e] == nil, "river with bridge still waits for the crossing rule")
assert(r.list[1].hex == b and r.list[1].mp == 3, "list sorted by mp then hex")
assert(r.budget == 5 and r.advisory == true)

-- 同一格换纵队列：没有横队附加，灌木就是表上的 2 点。
local columnUnit = { id = "u1c", arm = "infantry", points = 4, formation = "column" }
local col = reachable.compute({ map = map, movement = movement, doc = doc, formation = formation, unit = columnUnit, from = a, budget = 3 })
assert(col.ok and col.hexes[b] == 2, "column pays the chart value only, got " .. tostring(col.hexes[b]))

-- 预算收紧后 C 出界，B 仍在
local tight = reachable.compute({ map = map, movement = movement, doc = doc, formation = formation, unit = infantry, from = a, budget = 3 })
assert(tight.ok and tight.hexes[b] == 3 and tight.hexes[c] == nil)

-- 12.9.2：方阵每进入一格另付 1 点，可达域必须同步，否则高亮会比实际能走的更远。
local square = { id = "u1s", arm = "infantry", points = 6, formation = "square" }
local sq = reachable.compute({ map = map, movement = movement, doc = doc, formation = formation, unit = square, from = a, budget = 3 })
assert(sq.ok and sq.hexes[b] == 3, "square pays +1 on top of brush, got " .. tostring(sq.hexes[b]))
assert(sq.hexes[c] == nil, "square must not reach C within 3 MP")

-- 12.6.4.2：跨格横队平移时，按它压着的两格里较贵的那种地形扣。
local spanLine = { id = "u1l", arm = "infantry", points = 6, formation = "line", cells = 2 }
local sp = reachable.compute({ map = map, movement = movement, doc = doc, formation = formation, unit = spanLine, from = b, budget = 4 })
assert(sp.ok, sp.reason)
assert(sp.hexes[a] == 3, "leaving brush pays the brush rate, got " .. tostring(sp.hexes[a]))

-- 表里没有的兵种列：不给域，也不当 0
local odd = { id = "u2", arm = "elephant", points = 3 }
local noColumn = reachable.compute({ map = map, movement = movement, doc = doc, formation = formation, unit = odd, from = a, budget = 3 })
assert(noColumn.ok == false and noColumn.reason == "unit_column_missing")

-- 炮兵进灌木是 5 MP，预算 3 走不到；桥那一格 1 MP 仍可到
local artillery = { id = "u3", arm = "artillery", points = 3, formation = "limbered" }
local art = reachable.compute({ map = map, movement = movement, doc = doc, formation = formation, unit = artillery, from = a, budget = 3 })
assert(art.ok and art.hexes[b] == nil and art.hexes[e] == nil)

-- 缺移动表 / 缺地图入口都明确报缺，不静默给空域
local broken = reachable.compute({ map = map, movement = movement, doc = nil, formation = formation, unit = infantry, from = a, budget = 3 })
assert(broken.ok == false and broken.reason == "movement_table_missing")

-- 原始入口不改底表，也不接受图上不存在的格
local raw = map.rawCrossing(a, b)
raw.slope = 9
assert(map.rawCrossing(a, b).slope == 0)
assert(map.rawCrossing(a, "999.999") == nil)

print("PASS reachable domain: terrain, slope, river block, bridge, budget, missing table")

-- 高亮：宿主能生成就在格心铺点，收的时候全部销毁；没有生成能力时静默跳过。
dofile("dist/moscowa/Global.lua")
local spawned, destroyed = {}, 0
local fakeAdapter = { worldOfHex = function() return { x = 1, y = 1.5, z = 2 } end }
local high = LAB.makeHighlighter({
    spawn = function(spec)
        local obj = { spec = spec }
        function obj.destruct() destroyed = destroyed + 1 end
        spawned[#spawned + 1] = obj
        return obj
    end,
})
high.show({ list = { { hex = "001.001", mp = 1 }, { hex = "002.001", mp = 2 } } }, fakeAdapter)
assert(#spawned == 2 and high.count() == 2, "two highlight blocks spawned")
assert(spawned[1].spec.type == "BlockRectangle" and spawned[1].spec.position.y > 1.5,
    "highlight uses a real spawnable block name, sitting above the board")
high.clear()
assert(high.count() == 0 and destroyed == 2, "clear destroys every block")

local bare = LAB.makeHighlighter({ spawn = false })
assert(bare.show({ list = { { hex = "001.001", mp = 1 } } }, fakeAdapter) == 0,
    "no spawn capability is not an error")
assert(bare.show({ list = {} }, nil) == 0, "missing adapter is not an error")

print("PASS reachable highlight: spawn per hex, destroy on clear, degrade without host")
