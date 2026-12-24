-- 12.6.7 端到端：冲进资格必须由真实盘面算出来，并能交到移动流程手里。
-- 这一层只验“算”与“透传”，移动裁决在 tests/tts/adapter.lua 与 core 里各自验过。
dofile("dist/moscowa/Global.lua")

local function yes(v, msg) assert(v, msg) end
local function eq(got, want, msg)
    assert(got == want, msg .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end

local bind = LAB.titleBindings.grid
local map = LAB.ensureTitleMap("raw")
yes(type(map) == "table" and type(map.terrain) == "function", "标题地图应就绪")

-- 找一对相邻的平地格当两格横队，再找它们各自不重叠的外邻格放敌人。
local function clear(hex)
    local t = hex and map.terrain(hex)
    return type(t) == "table" and t.terrain == "Clear"
end
local a, b
for _, h in ipairs({ "034.060", "040.070", "030.060", "020.020", "050.060" }) do
    if clear(h) then
        for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
            local n = LAB.coords.neighbor(h, side, bind)
            if clear(n) then a, b = h, n break end
        end
    end
    if a then break end
end
yes(a and b, "找不到相邻的平地格")

local function neighbours(hex)
    local out = {}
    for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
        local n = LAB.coords.neighbor(hex, side, bind)
        if n then out[#out + 1] = n end
    end
    return out
end
-- 只贴 b 的敌方格：b 的邻格里排掉 a 与 a 的相邻格，免得同时贴住 a。
local nearA = neighbours(a)
local function touchesA(hex)
    if hex == a then return true end
    for _, n in ipairs(nearA) do if n == hex then return true end end
    return false
end
local enemyHex
for _, n in ipairs(neighbours(b)) do
    if not touchesA(n) and clear(n) then enemyHex = n break end
end
yes(enemyHex, "找不到只贴 b 的敌方格")

local function runtime()
    return {
        listObjects = function() return {} end,
        position = function() return nil end,
        getObject = function() return nil end,
        place = function() return true end,
        broadcast = function() end,
    }
end
local function makeAdapter(enemies)
    local ruleUnits = {
        line = { id = "line", arm = "infantry", side = "FR", formation = "line", state = "good",
            facing = "E", points = 8, mp = 6, remaining_mp = 6, hex = a },
    }
    for i, hex in ipairs(enemies) do
        ruleUnits["enemy" .. i] = { id = "enemy" .. i, arm = "infantry", side = "RU", formation = "column",
            state = "good", facing = "W", points = 6, mp = 4, remaining_mp = 4, hex = hex }
    end
    local ad = LAB.installAdapter({ positions = {}, ruleUnits = ruleUnits, validateObjects = false })
    -- 两格横队在图包里是“一个算子压格边”，盘面装配时落进 spans。
    ad.spans = ad.spans or {}
    ad.spans.line = { a = a, b = b, cells = 2, side = "E" }
    return ad
end

local function request(to)
    return { actionId = "impetus", player = "FR", side = "FR", guid = "line", from = a, to = to, step = 1 }
end

-- 1) 一格贴敌：cells=2、engaged=1，资格数据齐。
local one = makeAdapter({ enemyHex })
one.spanPending = { line = { hex = a, span = { a = a, b = b } } }
local ctx = LAB.boardMoveContext(request(b), one)
yes(type(ctx) == "table", "移动上下文应返回")
yes(type(ctx.impetus) == "table", "两格横队应带冲进资格")
eq(ctx.impetus.cells, 2, "横队格数")
eq(ctx.impetus.engaged_cells, 1, "只有一格贴敌")
eq(ctx.impetus.engaged_after, 1, "落点两格仍保持接触")

-- 2) 两格都贴敌：不是冲进。
local both = makeAdapter({ enemyHex, nearA[1] })
both.spanPending = { line = { hex = a, span = { a = a, b = b } } }
local ctxBoth = LAB.boardMoveContext(request(b), both)
eq(ctxBoth.impetus.engaged_cells, 2, "两格都贴敌")

-- 3) 单格单位没有冲进资格数据。
local single = makeAdapter({ enemyHex })
local ctxSingle = LAB.boardMoveContext(request(b), single)
eq(type(ctxSingle.impetus), "nil", "单格单位不带冲进资格")

print("PASS 12.6.7 board impetus: two-cell line counts engaged cells from the board and hands them to the move flow")