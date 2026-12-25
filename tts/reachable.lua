-- 可达域：以标题移动表的格地形代价与原始边标注做 Dijkstra。
--
-- 两条硬约束：
--   1. 地形数值只从已校读的移动表取；表里没有的格不进可达域，不按 0 处理。
--   2. 河流/溪流只要有数值，就按不可徒步处理，桥与渡口除外；斜坡按表加价，
--      表里查不到就不放行。缺的东西一律不进可达域，宁可少画也不猜。
--
-- 这个结果只用于盘面高亮与提示，落格的正式结算仍走 move_flow/planMove。
local M = {}

local SIDES = { "E", "SE", "SW", "W", "NW", "NE" }

-- 标题明确按普通地形处理的五种；森林、沼泽（4.11/4.15）与特殊建筑（4.10）是
-- 4.16 的通用阵型地形，进入只付地形代价并自动转通用阵型，离开另付 12.2 的
-- 阵型变更代价。其余（土垒/大多面堡/水）走专规，自动可达域不替它们做决定。
local OPEN = { Clear = true, Brush = true, Orchard = true, Cultivated = true, Village = true }
local GENERAL_ORDER = { Forest = true, Marsh = true, Church = true }
-- 4.11.2/4.15.2：只有森林与沼泽额外要求结阵单位；特殊建筑（4.10）没有这条。
local FORMED_REQUIRED = { Forest = true, Marsh = true }

local COLUMN = { infantry = "步兵", cavalry = "骑兵", artillery = "炮兵",
    leader = "将领", general = "将领" }

local function columnOf(unit)
    local arm = unit.arm or unit.kind
    if arm == "infantry" and unit.formation == "skirmish" and unit.echelon == "company" then
        return "skirmish_infantry"
    end
    return COLUMN[arm] and arm or nil
end

local function terrainOf(map, hex, cache)
    local hit = cache.terrain[hex]
    if hit ~= nil then
        return hit or nil
    end
    local t = map.terrain(hex)
    local name = type(t) == "table" and t.terrain or nil
    cache.terrain[hex] = name or false
    return name
end

local function crossingOf(map, from, to, cache)
    local key = from < to and (from .. "|" .. to) or (to .. "|" .. from)
    local hit = cache.edge[key]
    if hit ~= nil then
        return hit or nil
    end
    local e = map.rawCrossing and map.rawCrossing(from, to) or nil
    cache.edge[key] = e or false
    return e
end

-- 边特效加到该步代价上。返回 cost 或 nil（表示这一步不合法）。
local function slopeExtra(movement, doc, arm, edge)
    local slope = edge.slope or 0
    if slope <= 0 then
        return 0
    end
    local prefix = slope == 2 and "陡坡" or "斜坡"
    local color = slope == 2 and "黑色" or "棕色"
    local label = prefix .. (edge.uphill and "上行" or "下行") .. "格子边（" .. color .. "）^6"
    local value = movement.cell(doc, label, arm, true)
    if type(value) ~= "number" then
        return nil
    end
    return value
end

-- 小顶堆，只放 {mp, hex}
local function heapPush(heap, item)
    heap[#heap + 1] = item
    local i = #heap
    while i > 1 do
        local p = math.floor(i / 2)
        if heap[p][1] <= heap[i][1] then break end
        heap[p], heap[i] = heap[i], heap[p]
        i = p
    end
end

local function heapPop(heap)
    local top = heap[1]
    local last = heap[#heap]
    heap[#heap] = nil
    if #heap > 0 then
        heap[1] = last
        local i = 1
        while true do
            local l, r = i * 2, i * 2 + 1
            local min = i
            if l <= #heap and heap[l][1] < heap[min][1] then min = l end
            if r <= #heap and heap[r][1] < heap[min][1] then min = r end
            if min == i then break end
            heap[i], heap[min] = heap[min], heap[i]
            i = min
        end
    end
    return top
end

-- opts: map, movement（标题移动模块）, doc（该标题的移动表）, unit, from, budget, grid
function M.compute(opts)
    opts = opts or {}
    local map, movement, doc = opts.map, opts.movement, opts.doc
    local unit, from, budget = opts.unit, opts.from, opts.budget
    if type(map) ~= "table" or type(map.neighbour) ~= "function"
        or type(map.terrain) ~= "function" or type(map.rawCrossing) ~= "function" then
        return { ok = false, kind = "missing", reason = "map_index_missing" }
    end
    if type(movement) ~= "table" or type(movement.movementValue) ~= "function"
        or type(movement.cell) ~= "function" or type(doc) ~= "table" then
        return { ok = false, kind = "missing", reason = "movement_table_missing" }
    end
    if type(unit) ~= "table" or type(from) ~= "string" then
        return { ok = false, kind = "missing", reason = "unit_or_start_missing" }
    end
    if type(budget) ~= "number" or budget <= 0 then
        budget = nil
    end
    local arm = columnOf(unit)
    if not arm then
        return { ok = false, kind = "missing", reason = "unit_column_missing" }
    end
    -- 阵型附加 MP（12.6.4 横队 / 12.9.2 方阵）与 move.stepCost 共用同一个模块，
    -- 缺模块时显式报缺，不按 0 处理。
    local formation = opts.formation
        or (type(opts.api) == "table" and opts.api.formation) or nil
    if type(formation) ~= "table" or type(formation.movementSurcharge) ~= "function" then
        return { ok = false, kind = "missing", reason = "formation_module_missing" }
    end

    local cache = { terrain = {}, edge = {} }
    local dist = { [from] = 0 }
    local heap = {}
    heapPush(heap, { 0, from })

    local stats = { open = 0, specialTerrain = 0, water = 0, edgeUnknown = 0,
        slopeMissing = 0, columnMissing = 0, formationChange = 0, terrainNotPermitted = 0 }

    -- 移动表查询是线性扫全表（movement.cell → row() 逐行比 + 解析文本），一次可达域
    -- 要算几百条边；地形代价、斜坡加价、阵型变阵费与每格附加只跟兵种/阵型/地形有关，
    -- 算一次记住（实机拾起链路 134ms 的大头就在这里）。
    local valueCache = {}
    local function terrainValue(terrainName)
        local key = tostring(terrainName)
        local hit = valueCache[key]
        if hit ~= nil then
            if hit == false then return nil end
            return hit
        end
        local v = movement.movementValue(doc, terrainName, arm)
        valueCache[key] = v == nil and false or v
        return v
    end

    local slopeCache = {}
    local function slopeAdd(edge)
        local slope = edge.slope or 0
        if slope <= 0 then
            return 0
        end
        local key = tostring(slope) .. (edge.uphill and "|U" or "|D")
        local hit = slopeCache[key]
        if hit ~= nil then
            if hit == false then return nil end
            return hit
        end
        local v = slopeExtra(movement, doc, arm, edge)
        slopeCache[key] = v == nil and false or v
        return v
    end

    local changeCost = nil
    local function armChangeCost()
        if changeCost == nil then
            if type(movement.formationChangeCost) ~= "function" then
                changeCost = false
            else
                local v = movement.formationChangeCost(opts.api, arm)
                changeCost = type(v) == "number" and v or false
            end
        end
        if changeCost == false then return nil end
        return changeCost
    end

    -- 12.6.4/12.6.4.1/12.9.2：横队步兵每进一格 +1、多格横队骑兵每进另一个格子 +1、
    -- 老近卫军横队、方阵步兵同样 +1。与 move.stepCost 共用 formation.movementSurcharge，
    -- 保证「可达域画多大」与「真走一步扣多少」永远同一口径。只跟兵种/阵型/格数有关，
    -- 整次计算算一次；查不出来时逐边照旧显式不放行（不按 0 处理）。
    local surcharge, surchargeSkip = 0, nil
    do
        local sc = formation.movementSurcharge({
            arm = arm, formation = unit.formation,
            cells = unit.cells or unit.cell_count or 1,
            old_guard = unit.old_guard == true,
        })
        if sc.status == "invalid" then
            surchargeSkip = "terrainNotPermitted"
        elseif sc.status ~= "ok" then
            surchargeSkip = "columnMissing"
        else
            surcharge = sc.surcharge_per_hex or 0
        end
    end

    -- 一步的代价；nil 加统计项表示这一步不进可达域。
    -- 与 title 层 stepCost 同一口径：溪与干河床（4.6）对移动无影响，
-- 河流（含其上的桥）与渡口的专门条文未接入前一律不进可达域，宁可少画。
    local function costInto(hex, nxt, edge, fromGO)
        if (edge.river or 0) > 0 or (edge.ferry or 0) > 0 then
            return nil, "water"
        end
        local terrain = terrainOf(map, nxt, cache)
        if terrain == nil then
            return nil, "columnMissing"
        end
        local outGO = GENERAL_ORDER[terrain] == true
        if not OPEN[terrain] and not outGO then
            return nil, "specialTerrain"
        end
        local baseTerrain = terrain
        if FORMED_REQUIRED[terrain] then
            -- 4.11.2/4.15.2 只收结阵单位；4.11.4/4.15.4 炮兵须经道路或小路且不得架设。
            if unit.formation == "skirmish" or unit.state == "disorder" or unit.state == "pgd" then
                return nil, "specialTerrain"
            end
            if arm == "artillery" then
                if unit.formation == "unlimbered" then
                    return nil, "specialTerrain"
                end
                local byRoad = (edge.road or 0) > 0
                if not (byRoad or (edge.path or 0) > 0) then
                    return nil, "specialTerrain"
                end
                baseTerrain = byRoad and "road" or "path"
            end
        end
        local base = terrainValue(baseTerrain)
        -- 移动表写 NP 是规则明确禁止进入（如 4.10 骑兵与炮兵不得进入特殊建筑）。
        if base == "NP" or base == "OT" then
            return nil, "terrainNotPermitted"
        end
        if type(base) ~= "number" then
            return nil, "columnMissing"
        end
        -- 12.6.4.2：多格横队平移时按所经过的最昂贵地形扣，横队占着 from 与 to 两格，
        -- 所以这一步取两格地形消耗里较高的那个。
        local cells = unit.cells or unit.cell_count or 1
        if type(cells) == "number" and cells >= 2 then
            local prevTerrain = terrainOf(map, hex, cache)
            if prevTerrain and not FORMED_REQUIRED[prevTerrain] then
                local prev = terrainValue(prevTerrain)
                if type(prev) == "number" and prev > base then base = prev end
            end
        end
        local extra = slopeAdd(edge)
        if extra == nil then
            return nil, "slopeMissing"
        end
        local change = 0
        if fromGO and not outGO and not (arm == "artillery" and unit.formation == "limbered") then
            if type(movement.formationChangeCost) ~= "function" then
                return nil, "formationChange"
            end
            change = armChangeCost()
            if type(change) ~= "number" then
                return nil, "formationChange"
            end
        end
        if surchargeSkip then
            return nil, surchargeSkip
        end
        return base + extra + change + surcharge
    end

    while #heap > 0 do
        local cur = heapPop(heap)
        local mp, hex = cur[1], cur[2]
        if dist[hex] == mp then
            local fromGO = GENERAL_ORDER[terrainOf(map, hex, cache) or ""] == true
            for _, side in ipairs(SIDES) do
                local nxt = map.neighbour(hex, side)
                if nxt then
                    local edge = crossingOf(map, hex, nxt, cache)
                    if not edge then
                        stats.edgeUnknown = stats.edgeUnknown + 1
                    else
                        local cost, skip = costInto(hex, nxt, edge, fromGO)
                        if not cost then
                            stats[skip] = (stats[skip] or 0) + 1
                        else
                            local nd = mp + cost
                            if cost > 0 and (budget == nil or nd <= budget)
                                and (dist[nxt] == nil or nd < dist[nxt]) then
                                dist[nxt] = nd
                                heapPush(heap, { nd, nxt })
                            end
                        end
                    end
                end
            end
        end
    end

    local list = {}
    for hex, mp in pairs(dist) do
        if hex ~= from then
            list[#list + 1] = { hex = hex, mp = mp }
        end
    end
    table.sort(list, function(a, b)
        if a.mp ~= b.mp then return a.mp < b.mp end
        return a.hex < b.hex
    end)
    stats.open = #list

    return {
        ok = true,
        start = from,
        budget = budget,
        arm = arm,
        hexes = dist,
        list = list,
        -- 未覆盖项如实交出，供面板说明"哪些没算进去"。
        skipped = stats,
        advisory = true,
    }
end

return M