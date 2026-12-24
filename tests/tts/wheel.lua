-- 9.2.1 回旋：多格横队一侧留格、另一侧转入相邻格，盘面一次把算子挪到斜对格。
-- 这种落点与起点不相邻，不能当成"未登记的格边"拒掉，要按经过中间格的两段算。
dofile("dist/moscowa/Global.lua")

local function yes(v, msg) assert(v, msg) end
local function eq(got, want, msg)
    assert(got == want, msg .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end

local bind = LAB.titleBindings.grid
local coords = LAB.coords
local map = LAB.ensureTitleMap("raw")
yes(type(map) == "table", "标题地图应就绪")

-- 选一格 a 与它的邻格 b 当两格横队，再取 b 的另一个邻格 c 当回旋落点
-- （a 与 c 不相邻，几何上正是"一侧留格、另一侧转过去"）。
local a
for _, hex in ipairs({ "034.060", "040.070", "030.060", "020.020", "050.060" }) do
    local t = map.terrain(hex)
    if type(t) == "table" and t.terrain == "Clear" then a = hex break end
end
yes(a ~= nil, "要有平地起点")
local function clear(hex) local t = hex and map.terrain(hex); return type(t) == "table" and t.terrain == "Clear" end
local b, c
for _, s1 in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
    local cand = coords.neighbor(a, s1, bind)
    if clear(cand) then
        for _, s2 in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
            local far = coords.neighbor(cand, s2, bind)
            if clear(far) and far ~= a and not coords.adjacent(a, far, bind) then
                b, c = cand, far break
            end
        end
    end
    if b then break end
end
yes(b and c, "找不到回旋的中间格与落点")

local function runtime()
    return {
        listObjects = function() return {} end,
        position = function() return nil end,
        getObject = function() return nil end,
        place = function() return true end,
        broadcast = function() end,
    }
end
local ruleUnits = {
    line = { id = "line", arm = "infantry", side = "FR", formation = "line", state = "good",
        facing = "NE", points = 8, mp = 8, remaining_mp = 8, hex = a },
}
local ad = LAB.installAdapter({ positions = {}, ruleUnits = ruleUnits, validateObjects = false })
local axis = nil
for _, s in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
    if coords.neighbor(a, s, bind) == b then axis = s break end
end
yes(axis ~= nil, "a→b 要有方向")
ad.spans = { line = { a = a, b = b, side = axis, cells = { a, b } } }
ad.spanPending = { line = { hex = a, span = { a = a, b = b, side = axis, cells = { a, b } } } }

local ctx = LAB.boardMoveContext({ actionId = "wheel", player = "FR", side = "FR",
    guid = "line", from = a, to = c, step = 1 }, ad)
yes(type(ctx) == "table", "移动上下文应返回")
yes(type(ctx.path) == "table", "回旋应拆成经过中间格的两段")
eq(ctx.path[2], c, "第二段落到回旋落点")
eq(ctx.path[1], b, "中间格就是留格之外那一格")
eq(#ctx.path, 2, "回旋只有两段")

-- 两段各自的单步代价都要算得出来（以前这里会报 title_edge_review_pending）
local unit = ad.ruleUnits.line
local first = LAB.title_movement.stepCost(LAB, map, unit, a, b, {})
local second = LAB.title_movement.stepCost(LAB, map, unit, b, c, {})
eq(type(first), "number", "第一段代价应可算")
eq(type(second), "number", "第二段代价应可算")

-- 平移一步不该被当成回旋
local ctxStep = LAB.boardMoveContext({ actionId = "step", player = "FR", side = "FR",
    guid = "line", from = a, to = b, step = 1 }, ad)
eq(type(ctxStep.path), "nil", "相邻一步不拆段")

print("PASS 9.2.1 wheel: diagonal drop splits into two legs instead of an unknown edge")