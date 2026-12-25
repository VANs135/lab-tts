-- 通规 9.2–9.3、10（与 opportunity.lua 衔接）、13、14 移动、转向、强行军、非自愿移动与 LOS 接口。
-- 只接收数据（单位、注入移动表/地图适配器/影响区/敌军格、玩家选择），不读取作品路径或 TTS 对象。
-- 未知格边、缺移动表、缺格边代价一律显式 missing，不把未知当平地或 0。
--
-- 规则依据：
--   9.2      转向免费但必须尚有剩余 MP；9.2.2 向后转免费不触发机会反应；9.2.1 多格横队摆转按最贵部分付费。
--   9.3      仅正面格边进入；横队可侧翼行军（侧翼格边），方阵/混乱/PGD 全方位。
--   10.2/10.3 步兵/徒步炮兵进敌影响区必停；骑兵/骑乘炮兵进敌骑兵影响区必停；
--            不得从一个敌影响区直接进另一个（步兵突击推进、骑兵冲锋推进例外；炮兵不例外）。
--   10.5     非自愿移动离开敌影响区不触发机会反应，每堆叠每离开一格损失 1 兵力点；友军抵消。
--   13.1.1.1 ½ 进位取整；13.1.3 堆叠取最低 MP/最高代价；13.1.6 仅正面进入；13.1.7 禁止地形/道路仅行军队列。
--   13.2     非自愿移动不穿敌战斗单位（可穿孤将），不进禁止地形，不重复格，每步尽可能远离最近敌一格，
--            否则玩家选格；无法移动则投降并移出；溃退出地图战斗单位消灭、将领下回合增援返回。
--   13.3     强行军：良好秩序士气等级零步兵、纵队/行军队列、师全员一致、起止均在指挥；
--            宣布后掷 1 骰得 +6 内提升；结束士气检定 -6、每多一回合 -3；行军期间 -3。
--   14       LOS 仅记录玩家判断，不自动计算阻挡。
return function(formation, stacking, morale, opportunity)
assert(formation and stacking and morale and opportunity, "movement dependencies required")

local M = {}

local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[deepcopy(k)] = deepcopy(val) end
    return out
end
local function nonEmpty(v) return type(v) == "string" and v ~= "" end
local function integer(v) return type(v) == "number" and v == math.floor(v) end
local function result(status, reason, fields)
    local out = { ok = status == "ok", status = status, reason = reason }
    if fields then for k, v in pairs(fields) do out[k] = v end end
    return out
end
local function missing(reason, fields) return result("missing", reason, fields) end
local function invalid(reason, fields) return result("invalid", reason, fields) end

local ARM = formation.normalizeArm
local function moverKind(unit)
    local arm = ARM(unit.arm or unit.kind)
    if arm == "aaw" then return "caisson" end
    if arm == "leader" then return "general" end
    if arm then return arm end
    if unit.kind then return unit.kind end
    return nil
end

local function contains(list, v)
    for _, x in ipairs(list or {}) do if x == v then return true end end
    return false
end

-- 格边与地图适配器 -------------------------------------------------------------
-- map = { neighbour(hex, side), crossing(from, to), edge?(hex, side), sides?, exists?(hex), hexes?, terrain?(hex) }
function M.edgeInfo(map, from, to)
    if type(map) ~= "table" or type(map.crossing) ~= "function" then
        return nil, "map_crossing_missing"
    end
    local c = map.crossing(from, to)
    if type(c) ~= "table" then return nil, "map_crossing_missing" end
    if c.known ~= true then
        return nil, "unknown_edge", { from = from, to = to, crossing = deepcopy(c) }
    end
    local info = deepcopy(c)
    -- 合并原始格边字段（道路/小径等），crossing 的显式字段优先。
    local side = info.side
    if side == nil and type(map.neighbour) == "function" then
        local sides = map.sides or { "E", "SE", "SW", "W", "NW", "NE" }
        for _, s in ipairs(sides) do
            if map.neighbour(from, s) == to then side = s; break end
        end
        info.side = side
    end
    if side and type(map.edge) == "function" then
        local raw = map.edge(from, side)
        if type(raw) == "table" then
            for k, v in pairs(raw) do
                if info[k] == nil then info[k] = deepcopy(v) end
            end
        end
    end
    -- 道路/小径连通字段归一化。
    local function flag(v) return (type(v) == "number" and v > 0) or v == true end
    info.road_edge = info.road_edge == true or flag(info.road) or flag(info.is_road)
    info.path_edge = info.path_edge == true or flag(info.path) or flag(info.is_path)
    return info
end

local TERRAIN_KEYS = {
    infantry = { "infantry", "步兵" },
    cavalry = { "cavalry", "骑兵" },
    artillery = { "artillery", "炮兵" },
    aaw = { "aaw", "caisson", "炮兵" },
    leader = { "leader", "将领" }
}

-- 从注入的移动表取值：function(spec, terrainKey) 或嵌套表 [arm][terrain] / [terrain][arm]。
local function lookupChartRaw(chart, spec, terrainKey, forceKeys)
    if type(chart) == "function" then
        local v = chart(spec, terrainKey)
        return v
    end
    if type(chart) ~= "table" then return nil end
    local unit = spec.unit or {}
    local arm = ARM(unit.arm or unit.kind)
    local formationName = unit.formation
    local keys = {}
    if type(forceKeys) == "table" then
        for _, k in ipairs(forceKeys) do keys[#keys + 1] = k end
    end
    if spec.cost_key then keys[#keys + 1] = spec.cost_key end
    if arm == "infantry" and formationName == "skirmish" then
        keys[#keys + 1] = "skirmish_infantry"; keys[#keys + 1] = "infantry_skirmish"
        keys[#keys + 1] = "infantry_skirmish_company"; keys[#keys + 1] = "步兵散兵"
    elseif arm == "cavalry" and formationName == "skirmish" then
        keys[#keys + 1] = "skirmish_cavalry"; keys[#keys + 1] = "cavalry_skirmish"
        keys[#keys + 1] = "骑兵散兵"
    end
    if arm and TERRAIN_KEYS[arm] then
        for _, k in ipairs(TERRAIN_KEYS[arm]) do keys[#keys + 1] = k end
    end
    if arm == "aaw" then keys[#keys + 1] = "artillery" end
    local function getFrom(t, k)
        if type(t) ~= "table" then return nil end
        return t[k]
    end
    local bases = {}
    if type(chart.costs) == "table" then bases[#bases + 1] = chart.costs end
    if type(chart.table) == "table" then bases[#bases + 1] = chart.table end
    bases[#bases + 1] = chart
    for _, base in ipairs(bases) do
        for _, key in ipairs(keys) do
            local row = getFrom(base, key)
            if type(row) == "table" then
                local v = row[terrainKey]
                if v == nil then v = row[tostring(terrainKey)] end
                if v ~= nil then return v, key end
            elseif type(row) == "number" or type(row) == "string" then
                -- 扁平键 key.terrain 或 key:terrain
                local v = base[key .. "." .. tostring(terrainKey)]
                if v == nil then v = base[key .. ":" .. tostring(terrainKey)] end
                if v ~= nil then return v, key end
            end
        end
        -- 转置表 [terrainKey][arm]
        local col = getFrom(base, terrainKey)
        if type(col) == "table" then
            for _, key in ipairs(keys) do
                if col[key] ~= nil then return col[key], key end
            end
        end
    end
    -- 全局 road/path 费率
    if type(chart.road_cost) == "table" and terrainKey == "road" then
        for _, key in ipairs(keys) do if chart.road_cost[key] ~= nil then return chart.road_cost[key], key end end
    end
    if type(chart.path_cost) == "table" and terrainKey == "path" then
        for _, key in ipairs(keys) do if chart.path_cost[key] ~= nil then return chart.path_cost[key], key end end
    end
    if type(chart.road_cost) == "number" and terrainKey == "road" then return chart.road_cost, "road_cost" end
    if type(chart.path_cost) == "number" and terrainKey == "path" then return chart.path_cost, "path_cost" end
    return nil
end

local function parseCostValue(v)
    if type(v) == "number" then
        if v < 0 then return nil, "movement_cost_invalid" end
        return v
    end
    if type(v) ~= "string" then return nil, "movement_cost_invalid" end
    local s = string.match(v, "^%s*(.-)%s*$")
    if s == "" then return nil, "movement_cost_missing" end
    local up = string.upper(s)
    if up == "NP" or s == "-" or s == "—" or up == "NO" or s == "禁止" then
        return nil, "terrain_forbidden"
    end
    if up == "OT" then return nil, "terrain_cost_unresolved_OT" end
    local n = string.match(s, "^+(%d+)")
    if n then return tonumber(n), nil, "plus" end
    local a, b = string.match(s, "^(%d+)%.?(%d*)%s*/%s*(%d+)%.?(%d*)$")
    if a then
        -- 形如 a/b（上下坡或两种情形）：默认取第一个数，调用方可用 secondary_cost=true 取第二个。
        return tonumber(a), nil, "fraction"
    end
    n = string.match(s, "^+(%d+)%s*MP") or string.match(s, "(%d+)")
    if n then return tonumber(n) end
    return nil, "movement_cost_unparsed"
end

local function terrainOf(spec, map, hex)
    if type(spec.terrain_for) == "function" then return spec.terrain_for(hex) end
    if type(spec.terrains) == "table" then
        local t = spec.terrains[hex]
        if t ~= nil then return t end
    end
    if map and type(map.terrain) == "function" then
        local t = map.terrain(hex)
        if t ~= nil then return t end
    end
    if map and type(map.hexes) == "table" then
        for _, entry in ipairs(map.hexes) do
            if type(entry) == "table" and entry.hex == hex then return entry.terrain or entry.terrain_type or entry.type end
        end
    end
    if map and type(map.hexes) == "function" then
        local hs = map.hexes()
        if type(hs) == "table" then
            for _, entry in ipairs(hs) do
                if type(entry) == "table" and entry.hex == hex then return entry.terrain or entry.terrain_type or entry.type end
                if type(entry) == "table" and entry[1] == hex then return entry[2] end
            end
            if hs[hex] ~= nil then return hs[hex] end
        end
    end
    if spec.terrain ~= nil then return spec.terrain end
    return nil
end

local function terrainKey(t)
    if type(t) == "string" then return t end
    if type(t) == "table" then
        return t.name or t.terrain or t.key or t.type
    end
    return nil
end

local function resolveBaseCost(spec, map, terrain, chart, forceKeys)
    local tk = terrainKey(terrain)
    if not nonEmpty(tk) then return nil, "terrain_missing" end
    local raw, usedKey = lookupChartRaw(chart, spec, tk, forceKeys)
    if raw == nil then
        return nil, "movement_cost_missing", { terrain = tk, key = usedKey }
    end
    local cost, err, style = parseCostValue(raw)
    if not cost then return nil, err, { raw = raw, terrain = tk } end
    return cost, nil, style
end

local function resolveEdgeCost(spec, info, chart)
    local direct = info.edge_cost
    if direct == nil then direct = info.move_cost_extra end
    if direct == nil then direct = info.extra_cost end
    if type(direct) == "number" then return direct end
    if direct ~= nil then return nil, "edge_cost_invalid" end
    local features = {}
    if (info.slope or 0) > 0 then features[#features + 1] = (info.slope == 2) and { "steep", "slope2", "slope_2" } or { "slope", "slope1", "slope_1" } end
    if (info.stream or 0) > 0 then features[#features + 1] = { "stream", "stream_edge", "溪流" } end
    if (info.ferry or 0) > 0 then features[#features + 1] = { "ferry", "ferry_edge", "渡口" } end
    if (info.river or 0) > 0 and (info.bridge or 0) == 0 and (info.ferry or 0) == 0 then
        features[#features + 1] = { "river", "river_edge", "河流" }
    end
    if #features == 0 then return 0 end
    local ec = nil
    if type(chart) == "table" then ec = chart.edge_costs or chart.edge_cost or chart.edges end
    if type(ec) == "function" then
        local v = ec(spec, info)
        if type(v) == "number" then return v end
        if v == nil then return nil, "edge_cost_missing" end
        return nil, "edge_cost_invalid"
    elseif type(ec) == "table" then
        for _, group in ipairs(features) do
            for _, key in ipairs(group) do
                if type(ec[key]) == "number" then return ec[key] end
                local col = ec[key]
                if type(col) == "table" then
                    local arm = ARM((spec.unit or {}).arm or (spec.unit or {}).kind)
                    if arm and type(col[arm]) == "number" then return col[arm] end
                end
            end
        end
        return nil, "edge_cost_missing"
    end
    if #features > 0 then return nil, "edge_cost_missing" end
    return 0
end

local function zoneCovering(zones, hex)
    local out = {}
    for _, z in ipairs(zones or {}) do
        if z.hex == hex then out[#out + 1] = z end
    end
    return out
end

-- 9.3 朝向与格边关系。
-- 9.0 几何推导：盘面姿态读出的朝向只给前方格边（posture 的 edges），
-- 侧翼/后方按格边环距推出——纵队类（正面朝 1 边）3 前 2 侧 1 后；
-- 横队类（正面朝 2 相邻边）2 前 2 侧 2 后。显式 front/flank/rear 列表优先。
local SIDE_INDEX = { E = 0, SE = 1, SW = 2, W = 3, NW = 4, NE = 5 }
local function cyclicDist(a, b)
    local d = math.abs(a - b) % 6
    if d > 3 then d = 6 - d end
    return d
end
local function relationFromEdges(edges, side)
    local si = SIDE_INDEX[side]
    if si == nil then return nil end
    local idx = {}
    for _, e in ipairs(edges) do
        local i = SIDE_INDEX[e]
        if i == nil then return nil end
        idx[#idx + 1] = i
    end
    local n = #idx
    if n == 2 and cyclicDist(idx[1], idx[2]) ~= 1 then
        return nil -- 两条前方边必须相邻（朝格角）；不相邻不猜
    end
    if n ~= 1 and n ~= 2 then return nil end
    local minDist = 99
    for _, i in ipairs(idx) do
        local d = cyclicDist(i, si)
        if d < minDist then minDist = d end
    end
    if n == 1 then
        if minDist <= 1 then return "front" end
        if minDist == 2 then return "flank" end
        return "rear"
    end
    if minDist == 0 then return "front" end
    if minDist == 1 then return "flank" end
    return "rear"
end

function M.edgeRelation(facing, side)
    if facing == nil then return nil end
    if facing == "all_around" then return "front" end
    if type(facing) == "string" then
        -- 朝一条格边时盘面只给出格边名（纵队/将领/炮兵/行军队列的读数）：
        -- 与 { edges = { facing } } 同一口径，照 9.0 的格边环距推正面/侧翼/后方。
        if SIDE_INDEX[facing] == nil then return nil end
        return relationFromEdges({ facing }, side)
    end
    if type(facing) ~= "table" then return nil end
    if facing.all_around == true then return "front" end
    local function hit(list)
        if type(list) == "table" then
            for _, s in ipairs(list) do if s == side then return true end end
        elseif list == side then return true end
        return false
    end
    if hit(facing.front) or hit(facing.front_edges) then return "front" end
    if facing.front_edge == side or facing.edge == side then return "front" end
    if type(facing.edges) == "table" then
        if #facing.edges == 1 and facing.edges[1] == side then return "front" end
        if #facing.edges == 2 then
            if facing.edges[1] == side or facing.edges[2] == side then return "front" end
        end
    end
    if hit(facing.flank) or hit(facing.flank_edges) or hit(facing.side) or hit(facing.sides) then return "flank" end
    if hit(facing.rear) or hit(facing.rear_edges) or hit(facing.back) then return "rear" end
    if type(facing.relation) == "table" and facing.relation[side] then
        return facing.relation[side]
    end
    if type(facing.edges) == "table" then
        local rel = relationFromEdges(facing.edges, side)
        if rel then return rel end
    end
    return nil
end

-- 朝向给出的单条正面格边（朝格角的横队/散兵给不出，返回 nil）。
local function singleFrontEdge(facing)
    if type(facing) == "string" then
        return SIDE_INDEX[facing] ~= nil and facing or nil
    end
    if type(facing) ~= "table" then return nil end
    local edge = facing.edge or facing.front_edge
    if type(edge) == "string" and SIDE_INDEX[edge] ~= nil then return edge end
    if type(facing.edges) == "table" and #facing.edges == 1 and SIDE_INDEX[facing.edges[1]] ~= nil then
        return facing.edges[1]
    end
    return nil
end

-- 13.1.6「只能经由正面格边自愿移动」的正面范围按阵型各自的朝向几何定
-- （通规 9.0 / 12.4.1 / 12.7.1 / 12.8.1 / 18.1）：
--   纵队、将领（朝 1 边）：3 正 2 侧 1 后 —— edgeRelation 的通用推导；
--   通用阵型 12.7.1：5 条正面格边、只有正后 1 条背面格边；
--   行军队列 12.8.1：只有紧邻正面的 1 条正面格边，正后 1 条背面，其余 4 条侧翼；
--   挂车炮兵 18.1：全向朝向（六条正面格边），任何方向都算正面；
--   放列炮兵 18.1：3 条正面、3 条背面，没有侧翼。
-- 这几个阵型都朝一条格边；给不出单边朝向（例如横队格角）时沿用通用推导不猜。
local function formationRelation(formationName, facing, side)
    if formationName == "limbered" then
        return "front"
    end
    local rel = M.edgeRelation(facing, side)
    if rel == nil then return nil end
    local front = singleFrontEdge(facing)
    if front == nil then return rel end
    if formationName == "march_column" then
        if side == front then return "front" end
        if rel == "rear" then return "rear" end
        return "flank"
    end
    if formationName == "general" then
        if rel == "rear" then return "rear" end
        return "front"
    end
    if formationName == "unlimbered" then
        if rel == "front" then return "front" end
        return "rear"
    end
    return rel
end

-- 单步费用与规则检查（纯函数）：spec = { unit, map, from, to, chart, zones?, momentum?, ... }
function M.stepCost(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local unit = spec.unit
    if type(unit) ~= "table" then return missing("unit_missing") end
    local map = spec.map
    if type(map) ~= "table" then return missing("map_missing") end
    local from, to = spec.from, spec.to
    if not nonEmpty(from) or not nonEmpty(to) then return missing("step_hex_missing") end
    local voluntary = spec.voluntary ~= false
    local arm = ARM(unit.arm or unit.kind)
    if not arm and unit.kind ~= "general" then return missing("unit_arm_missing") end
    local isLeader = (arm == "leader") or unit.kind == "general"

    -- 移动限制：PGD 不自愿移动（12.12.2）。
    local state = spec.state or unit.state or "good"
    local formationName = spec.formation or unit.formation
    if voluntary and not isLeader and (state == "pgd" or formationName == "pgd") then
        return invalid("pgd_cannot_voluntarily_move", { rule = "12.12.2" })
    end

    local info, err, detail = M.edgeInfo(map, from, to)
    if not info then
        if err == "unknown_edge" then return missing("unknown_edge", detail) end
        return missing(err or "map_crossing_missing", detail)
    end
    local side = info.side
    if not nonEmpty(side) then
        -- 无 side 时按 map.neighbour 反推
        if type(map.neighbour) == "function" then
            for _, s in ipairs(map.sides or { "E", "SE", "SW", "W", "NW", "NE" }) do
                if map.neighbour(from, s) == to then side = s; break end
            end
        end
        info.side = side
    end

    -- 9.3 / 13.1.6 朝向（非自愿移动不受朝向限制）。
    local relation = nil
    if voluntary and not isLeader then
        local ft = formation.facingType(formationName)
        if not ft then return missing("formation_missing", { formation = formationName }) end
        if ft == "all_around" then
            relation = "front"
        else
            if not nonEmpty(side) then return missing("edge_side_missing", { from = from, to = to }) end
            relation = formationRelation(formationName, spec.facing or unit.facing, side)
            if relation == nil then
                return missing("facing_relation_missing", { side = side, facing = spec.facing or unit.facing })
            end
            if ft == "edge" then
                if relation ~= "front" then
                    return result("violation", "only_front_edge_allowed", {
                        kind = "only_front_edge_allowed", side = side, relation = relation,
                        formation = formationName, can_turn_free = true, rule = "13.1.6 / 9.3"
                    })
                end
            elseif ft == "vertex" then
                -- 横队可侧翼行军（9.3.1），不能从背面进入。
                if relation ~= "front" and relation ~= "flank" then
                    return result("violation", "line_cannot_enter_from_rear", {
                        kind = "line_cannot_enter_from_rear", side = side, relation = relation,
                        formation = formationName, rule = "9.3"
                    })
                end
            end
        end
    end

    -- 13.1.4 不得进入敌方战斗单位格（骑兵骑越方阵等例外由调用方排除）。
    local enemyCombat = spec.enemy_combat_hexes or {}
    if type(enemyCombat) == "table" and (enemyCombat[to] == true or contains(enemyCombat, to)) then
        return result("violation", "enter_enemy_combat_hex", { kind = "enter_enemy_combat_hex", to = to, rule = "13.1.4" })
    end

    local chart = spec.chart or spec.movement_chart or spec.table
    local terrain = terrainOf(spec, map, to)
    local baseCost, baseErr, baseStyle
    local roadKind = nil
    local isMarch = (formationName == "march_column")

    -- 13.1.7.2 / 12.8.3 道路与小径：只有行军队列且经由道路/小径格边才能使用道路费率。
    local wantsRoad = info.road_edge or info.path_edge
    if spec.use_road == true and not isMarch then
        return invalid("road_rate_requires_march_column", { rule = "13.1.7.2" })
    end
    if isMarch and wantsRoad and spec.use_road ~= false then
        if info.road_edge then
            roadKind = "road"
        elseif info.path_edge then
            roadKind = "path"
        end
        baseCost, baseErr, baseStyle = resolveBaseCost(spec, map, roadKind, chart, { roadKind, "road", "path", "道路", "小路" })
        if not baseCost then
            if baseErr == "movement_cost_missing" then
                return missing("road_cost_missing", { road_kind = roadKind, terrain = terrainKey(terrain) })
            end
            return missing(baseErr, { road_kind = roadKind })
        end
    elseif spec.use_road == true and isMarch and not wantsRoad then
        return invalid("road_disconnected", { from = from, to = to, rule = "13.1.7.2 / 12.8.3" })
    elseif isMarch and spec.road_only == true and not wantsRoad then
        return invalid("road_disconnected", { from = from, to = to, rule = "12.8.3" })
    else
        if terrain == nil then return missing("terrain_missing", { hex = to }) end
        baseCost, baseErr, baseStyle = resolveBaseCost(spec, map, terrain, chart)
        if not baseCost then
            if baseErr == "terrain_forbidden" then
                return result("violation", "terrain_forbidden", {
                    kind = "terrain_forbidden", reason = "terrain_forbidden",
                    to = to, terrain = terrainKey(terrain), rule = "13.1.7.1"
                })
            end
            return missing(baseErr, { hex = to, terrain = terrainKey(terrain) })
        end
    end

    -- 12.6.4.2：多格横队同时压在两种地形上时，平移按所经过的最昂贵地形扣 MP。
    -- 另一格由调用方从盘面给出（spec.cells_after，落子后的两格）；没给就不猜、也不加价。
    local lineCells = spec.cells_after or unit.cells_after
    -- 12.5.3：多格连纵队骑兵"单位整体花费其任意部分进入的最高成本"，与横队同一个取法。
    local multiCellCavColumn = (formationName == "column" and arm == "cavalry")
    if (formationName == "line" or multiCellCavColumn) and type(lineCells) == "table" and #lineCells >= 2 then
        for _, hx in ipairs(lineCells) do
            if hx ~= to then
                local otherTerrain = terrainOf(spec, map, hx)
                if otherTerrain == nil then
                    return missing("terrain_missing", { hex = hx })
                end
                local otherCost, otherErr, otherStyle = resolveBaseCost(spec, map, otherTerrain, chart)
                if not otherCost then
                    return missing(otherErr or "movement_cost_missing", { hex = hx })
                end
                -- 移动表里的 "+N" 是格边附加，不是该格的地形消耗，不参与取最贵。
                if otherStyle ~= "add" and baseStyle ~= "add" and otherCost > baseCost then
                    baseCost = otherCost
                end
            end
        end
    end

    -- 格边代价：未知格边已在上方拒绝；已知坡/溪/河但缺格边代价时显式报缺。
    local edgeCost, edgeErr = resolveEdgeCost(spec, info, chart)
    if edgeCost == nil then
        if edgeErr == "terrain_forbidden" then
            return result("violation", "terrain_forbidden", {
                kind = "terrain_forbidden", reason = "terrain_forbidden",
                from = from, to = to, rule = "13.1.7.1"
            })
        end
        return missing(edgeErr or "edge_cost_missing", { from = from, to = to, side = side })
    end

    -- 阵型每格附加 MP（横队步兵 / 多格横队骑兵 / 方阵 / 老近卫军横队）。
    local surcharge = 0
    local surchargeInfo = nil
    if not isLeader then
        local sc = formation.movementSurcharge({
            arm = arm, formation = formationName, voluntary = voluntary,
            cells = unit.cells or unit.cell_count or spec.cells or 1,
            old_guard = unit.old_guard == true
        })
        if sc.status == "invalid" then return sc end
        if sc.status ~= "ok" then return missing("formation_surcharge_missing") end
        surcharge = sc.surcharge_per_hex or 0
        surchargeInfo = sc
    end

    local cost = baseCost + edgeCost + surcharge
    -- 12.2 / 12.3.7：移动开始前的原地变阵（例如多格骑兵连半回旋）在起始格一次性花 MP，
    -- 由上层作为首步的 pre_cost 交进来。它在敌方 ZOI 内消耗 MP，照常触发临机反应（10.1.3），
    -- 下面的 runOpp 用的就是这一段 cost 所在的格，不必另开通道。
    local preCost = tonumber(spec.pre_cost) or 0
    if preCost > 0 then cost = cost + preCost end

    -- 12.6.7：多格横队的冲进。只有一格贴着敌方单位时，另一格可以回旋靠上来；
    -- 这是 10.2.1 "进影响区必须停" 的例外，回旋穿过影响区不算违规，但在影响区
    -- 里消耗 MP 仍然照常触发临机反应（10.1.3，下面 runOpp 走原路）。
    local cellsNow = spec.cells or (type(unit.cells) == "table" and #unit.cells) or 1
    local engagedBefore = spec.impetus_engaged_cells
    local engagedAfter = spec.impetus_engaged_after
    local lineImpetus, impetusWhy = false, nil
    if spec.momentum == true then
        if arm ~= "infantry" or formationName ~= "line" then
            impetusWhy = "line_impetus_requires_infantry_line"
        elseif cellsNow < 2 then
            impetusWhy = "line_impetus_requires_multi_hex"
        elseif engagedBefore == nil then
            impetusWhy = "line_impetus_engaged_cells_missing"
        elseif engagedBefore ~= 1 then
            impetusWhy = "line_impetus_requires_one_engaged_cell"
        elseif type(engagedAfter) == "number" and engagedAfter < 1 then
            impetusWhy = "line_impetus_must_close_on_enemy"
        else
            lineImpetus = true
        end
    end

    -- 10.2/10.3 进入影响区与停止规则。
    local zones = spec.zones or {}
    local curZones = zoneCovering(zones, from)
    local destZones = zoneCovering(zones, to)
    local enteringZone = (#destZones > 0)
    local leaveMo = (#curZones > 0)
    local stopRequired = false
    local enteredEnemyCavalryZone = false
    for _, z in ipairs(destZones) do
        if z.arm == "cavalry" then enteredEnemyCavalryZone = true end
    end
    local zoneToZoneViolation = nil
    if leaveMo and enteringZone then
        local curCav, destCav = false, false
        for _, z in ipairs(curZones) do if z.arm == "cavalry" then curCav = true end end
        for _, z in ipairs(destZones) do if z.arm == "cavalry" then destCav = true end end
        local mountedArtillery = (arm == "artillery" and unit.mounted == true)
        if lineImpetus then
            -- 12.6.7 明文允许回旋穿过影响区，这里不再计较影响区之间的跨越。
            zoneToZoneViolation = nil
        elseif arm == "infantry" then
            if spec.after_assault_advance ~= true then
                zoneToZoneViolation = "infantry_cannot_zone_to_zone"
            end
        elseif arm == "artillery" and not mountedArtillery then
            if spec.after_assault_advance ~= true then
                zoneToZoneViolation = "artillery_cannot_zone_to_zone"
            end
        elseif arm == "cavalry" or mountedArtillery then
            if curCav and destCav and spec.after_charge_advance ~= true then
                zoneToZoneViolation = "cavalry_cannot_cavalry_zone_to_zone"
            end
        end
    end
    if enteringZone and not isLeader then
        -- 12.6.7：多格横队冲进时允许在影响区内继续回旋，规则原文点名这是 10.2.1 的例外。
        local lineMomentum = lineImpetus
        if not lineMomentum then
            if arm == "infantry" then
                stopRequired = true
            elseif arm == "artillery" then
                if unit.mounted == true then
                    stopRequired = enteredEnemyCavalryZone
                else
                    stopRequired = true
                end
            elseif arm == "cavalry" then
                stopRequired = enteredEnemyCavalryZone
            end
        end
    end
    local leaveRequiresMorale = false
    if voluntary and leaveMo and not isLeader then
        if arm == "infantry" or (arm == "artillery" and unit.mounted ~= true) then
            if spec.assault_retreat ~= true and spec.charge_retreat ~= true and spec.skirmisher_rally ~= true then
                leaveRequiresMorale = true
            end
        end
    end

    -- 机会反应（10.1.3）：离开影响区与在影响区内消耗 MP 触发；进入不触发。
    local opp = { opportunity_fire = false, opportunity_reactions = false, events = {} }
    local function runOpp(action, opts)
        opts = opts or {}
        local mkind = moverKind(unit)
        if not isLeader and #zones > 0 then
            local r = opportunity.check({
                mover = { id = unit.id, side = unit.side, kind = mkind, state = state, formation = formationName },
                action = action, from = from, to = opts.to or to, mp_paid = opts.mp_paid,
                zones = zones
            })
            if r.status == "missing" or r.status == "invalid" then
                return r
            end
            if r.status == "ok" then
                opp.opportunity_fire = opp.opportunity_fire or r.opportunity_fire
                opp.opportunity_reactions = opp.opportunity_reactions or r.opportunity_reactions
                opp.events[#opp.events + 1] = {
                    action = action, at_hex = r.at_hex, opportunity_fire = r.opportunity_fire,
                    opportunity_reactions = r.opportunity_reactions,
                    fire_sources = deepcopy(r.fire_sources or {}),
                    reaction_sources = deepcopy(r.reaction_sources or {})
                }
            end
        end
        return nil
    end
    if voluntary then
        local errOpp
        if leaveMo then
            errOpp = runOpp("inside_mp", { to = to })
            if errOpp then return errOpp end
            if #destZones == 0 then
                errOpp = runOpp("leave", { to = to })
                if errOpp then return errOpp end
            end
        end
        if enteringZone then
            -- enter 不触发机会反应，仅记录 entered_zone（10.1.3 注意）。
            errOpp = runOpp("enter", { to = to })
            if errOpp then return errOpp end
        end
    end

    return result("ok", nil, {
        from = from, to = to, side = side, relation = relation,
        terrain = terrainKey(terrain), road_kind = roadKind,
        base_cost = baseCost, edge_cost = edgeCost, surcharge = surcharge,
        cost = cost, total_cost = cost, chart_style = baseStyle,
        pre_cost = preCost,
        crossing = info, surcharge_info = surchargeInfo,
        entered_zone = enteringZone, departed_zone = leaveMo,
        stop_required = stopRequired,
        entered_enemy_cavalry_zone = enteredEnemyCavalryZone,
        line_impetus = lineImpetus, line_impetus_reason = impetusWhy,
        leave_requires_morale_check = leaveRequiresMorale,
        zone_to_zone_violation = zoneToZoneViolation,
        opportunity = opp
    })
end

-- 9.2 转向：免费但必须有剩余 MP；9.2.2 向后转免费且不触发机会反应。
function M.turn(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local unit = spec.unit or spec
    local remaining = spec.remaining_mp
    if remaining == nil then remaining = unit.remaining_mp end
    if remaining == nil then remaining = unit.mp end
    if type(remaining) ~= "number" then return missing("remaining_mp_missing") end
    if remaining <= 0 then
        return invalid("turn_requires_remaining_mp", { remaining_mp = remaining, rule = "9.2" })
    end
    local backward = spec.backward == true or spec.backward_turn == true
    local newFacing = spec.new_facing or spec.to_facing or spec.turned_facing
    if backward and newFacing == nil and spec.opposite_facing ~= nil then newFacing = spec.opposite_facing end
    local facing = spec.facing or unit.facing
    if newFacing == nil then
        if backward then
            return missing("new_facing_missing", { backward = true })
        end
        -- 普通转向未给出目标朝向：报缺而非默认朝向。
        return missing("new_facing_missing")
    end
    return result("ok", nil, {
        cost = 0, mp_paid = false, backward = backward,
        opportunity_reaction = false, rule = backward and "9.2.2" or "9.2",
        old_facing = deepcopy(facing), new_facing = deepcopy(newFacing),
        unit_after = {
            id = unit.id, remaining_mp = remaining,
            facing = deepcopy(newFacing)
        },
        requires_remaining_mp = true, remaining_mp = remaining
    })
end

-- 9.2.1 多格横队摆转：按任何部分所移动的最昂贵地形与距离支付；parts 的费用应已含阵型附加。
function M.wheelCost(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local cost = spec.cost
    if cost == nil and type(spec.part_costs) == "table" and #spec.part_costs > 0 then
        local maxc = 0
        for i, c in ipairs(spec.part_costs) do
            if type(c) ~= "number" or c < 0 then return invalid("part_cost_invalid", { index = i }) end
            if c > maxc then maxc = c end
        end
        cost = maxc
    end
    if cost == nil then return missing("wheel_part_costs_missing") end
    if type(cost) ~= "number" or cost < 0 then return invalid("wheel_cost_invalid") end
    local remaining = spec.remaining_mp
    if remaining == nil and spec.unit then remaining = spec.unit.remaining_mp end
    if remaining == nil then return missing("remaining_mp_missing") end
    if type(remaining) ~= "number" then return invalid("remaining_mp_invalid") end
    local shortfall = cost > remaining and (cost - remaining) or 0
    return result("ok", nil, {
        cost = cost, remaining_mp = remaining - cost, shortfall = shortfall,
        mp_paid = true, opportunity_reaction = spec.in_zoi == true,
        rule = "9.2.1",
        note = spec.in_zoi == true and "摆转消耗 MP，在影响区内会触发机会反应（10.4）" or nil
    })
end

local function enemyList(spec)
    local list = {}
    for _, e in ipairs(spec.enemies or spec.enemy_units or {}) do
        if type(e) == "string" then list[#list + 1] = { hex = e, kind = "combat" }
        elseif type(e) == "table" then list[#list + 1] = e end
    end
    return list
end

function M.hexDistance(a, b)
    local c1, r1 = string.match(tostring(a), "^(%d+)%.(%d+)$")
    local c2, r2 = string.match(tostring(b), "^(%d+)%.(%d+)$")
    if not c1 or not c2 then return nil end
    local dq = tonumber(c1) - tonumber(c2)
    local dr = tonumber(r1) - tonumber(r2)
    -- 默认六角坐标方向：E{1,0} SE{1,1} SW{0,1} W{-1,0} NW{-1,-1} NE{0,-1}
    -- 第三轴为 dq - dr。
    local dz = dq - dr
    return math.max(math.abs(dq), math.abs(dr), math.abs(dz))
end

local function boardHas(map, hex)
    if type(map.exists) == "function" then return map.exists(hex) == true end
    if type(map.is_hex) == "function" then return map.is_hex(hex) == true end
    local list = nil
    if type(map.hexes) == "function" then list = map.hexes() end
    if type(list) ~= "table" and type(map.hexes) == "table" then list = map.hexes end
    if type(list) == "table" then
        if list[hex] ~= nil then return true end
        for _, e in ipairs(list) do
            if e == hex or (type(e) == "table" and (e.hex == hex or e[1] == hex)) then return true end
        end
        return false
    end
    return true
end

local function distanceFn(spec)
    if type(spec.distance) == "function" then return function(a, b) return spec.distance(a, b) end end
    return M.hexDistance
end

local function nearestDistance(spec, hex)
    local enemies = enemyList(spec)
    if #enemies == 0 then return nil, "enemies_missing" end
    local dFn = distanceFn(spec)
    local best, bestEnemy = nil, nil
    for _, e in ipairs(enemies) do
        if e.ignore_for_distance ~= true and nonEmpty(e.hex) then
            local d = dFn(hex, e.hex)
            if d == nil then return nil, "distance_unavailable", { hex = hex, enemy = e.hex } end
            if best == nil or d < best then best, bestEnemy = d, e end
        end
    end
    if best == nil then return nil, "enemies_missing" end
    return best, nil, bestEnemy
end

local function enemyCombatMap(spec)
    local set = {}
    for _, e in ipairs(enemyList(spec)) do
        if nonEmpty(e.hex) and e.kind ~= "general" and e.kind ~= "leader" then set[e.hex] = true end
    end
    for _, h in ipairs(spec.enemy_combat_hexes or {}) do set[h] = true end
    if type(spec.enemy_combat_hexes) == "table" then
        for h, v in pairs(spec.enemy_combat_hexes) do if v == true then set[h] = true end end
    end
    return set
end

local function chooseByPlayer(options, spec, stepIndex, cur)
    if #options == 1 then return options[1], "only_option" end
    if type(spec.choices) == "table" then
        local pick = spec.choices[stepIndex]
        if pick == nil then pick = spec.choices[cur] end
        if pick ~= nil then
            for _, o in ipairs(options) do
                if o.next_hex == pick or (o.off_map and pick == "off_map") then
                    return o, "player"
                end
            end
            return nil, "invalid_player_choice"
        end
    end
    if type(spec.choice) == "table" then
        local pick = spec.choice[stepIndex] or spec.choice[cur]
        if pick ~= nil then
            for _, o in ipairs(options) do
                if o.next_hex == pick or (o.off_map and pick == "off_map") then return o, "player" end
            end
            return nil, "invalid_player_choice"
        end
    end
    return nil, "choice_required"
end

-- 单个撤退步：13.2.2/13.2.3/13.2.4/13.2.7。
local function retreatStepInternal(spec, cur, visited, remaining)
    local map = spec.map
    if type(map) ~= "table" then return missing("map_missing") end
    if type(map.neighbour) ~= "function" then return missing("map_neighbour_missing") end
    local unit = spec.unit or {}
    local mode = spec.mode or "rout"
    local sides = map.sides or { "E", "SE", "SW", "W", "NW", "NE" }
    local curDist, distErr = nearestDistance(spec, cur)
    if curDist == nil then return missing(distErr or "enemies_missing", { hex = cur }) end
    local enemyCombat = enemyCombatMap(spec)
    local visitedSet = visited or {}
    local inMap, offMap, unknown = {}, {}, {}
    for _, s in ipairs(sides) do
        local nxt = map.neighbour(cur, s)
        if nxt ~= nil and boardHas(map, nxt) then
            if not visitedSet[nxt] then
                if enemyCombat[nxt] then
                    -- 13.2.2 不得穿过敌方战斗单位；仅敌方将领的格允许。
                else
                    local info, err = M.edgeInfo(map, cur, nxt)
                    if not info then
                        if err == "unknown_edge" then
                            unknown[#unknown + 1] = { from = cur, to = nxt, side = s }
                        end
                    else
                        local sc = M.stepCost({
                            unit = unit, map = map, from = cur, to = nxt,
                            terrain = spec.terrain, terrains = spec.terrains,
                            terrain_for = spec.terrain_for, chart = spec.chart or spec.movement_chart,
                            voluntary = false, ignore_facing = true
                        })
                        if sc.status == "missing" then
                            -- 撤退必须检查格边代价；缺格边代价/缺表直接报缺（不默认平地）。
                            return sc
                        elseif sc.status == "invalid" then
                            return sc
                        elseif sc.status == "ok" then
                            local dist = distanceFn(spec)(nxt, (enemyList(spec)[1] or {}).hex)
                            -- 用最近敌方距离
                            local nd = nil
                            local ndErr = nil
                            local dFn = distanceFn(spec)
                            for _, e in ipairs(enemyList(spec)) do
                                if e.ignore_for_distance ~= true and nonEmpty(e.hex) then
                                    local d = dFn(nxt, e.hex)
                                    if d == nil then ndErr = "distance_unavailable"; break end
                                    if nd == nil or d < nd then nd = d end
                                end
                            end
                            if ndErr then return missing(ndErr) end
                            -- 13.2.1 溃退/弹跳按 MP；畏缩忽略 MP 代价但检查地形与路径。
                            local affordable = true
                            local cost = sc.cost or 0
                            if mode ~= "flinch" then
                                if type(remaining) ~= "number" then return missing("remaining_mp_missing") end
                                affordable = cost <= remaining
                            end
                            if affordable then
                                inMap[#inMap + 1] = {
                                    next_hex = nxt, side = s, cost = sc.cost, next_dist = nd,
                                    dist_after = nd, dist_before = curDist,
                                    farther = (nd == curDist + 1), step = sc
                                }
                            end
                        elseif sc.status == "violation" then
                            -- 禁止进入/朝向等对非自愿移动不适用朝向；仅地形禁止类跳过。
                            -- FORBIDDEN terrain comes back as missing(terrain_forbidden); violations are facing-only.
                        end
                    end
                end
            end
        elseif nxt ~= nil then
            -- 地图外方向，视为可退出地图（13.2.7），但须在无敌军更远格的候选之后判定。
            offMap[#offMap + 1] = { off_map = true, side = s, next_hex = nil }
        end
    end
    if #unknown > 0 then
        return missing("unknown_edge", { unknown_edges = unknown, at = cur })
    end
    if #inMap > 0 then
        local farther = {}
        for _, c in ipairs(inMap) do if c.farther then farther[#farther + 1] = c end end
        local candidates = #farther > 0 and farther or inMap
        local noFarther = (#farther == 0)
        if #candidates > 1 then
            local pick, how = chooseByPlayer(candidates, spec, spec._step_index or 1, cur)
            if pick then
                pick.chooser = how; pick.no_farther_option = noFarther
                return result("ok", nil, pick)
            elseif how == "invalid_player_choice" then
                return invalid("invalid_retreat_choice", { options = deepcopy(candidates) })
            else
                return result("choice", "retreat_choice_required", {
                    options = deepcopy(candidates), at = cur, no_farther_option = noFarther,
                    rule = "13.2.4"
                })
            end
        end
        candidates[1].chooser = noFarther and "only_legal_option_no_farther" or "only_farther"
        candidates[1].no_farther_option = noFarther
        return result("ok", nil, candidates[1])
    end
    if #offMap > 0 then
        return result("ok", nil, { off_map = true, side = offMap[1].side, rule = "13.2.7" })
    end
    -- 13.2.4 若无法做到，撤退单位投降并被移出游戏。
    return result("ok", nil, { surrender = true, removed = true, rule = "13.2.4" })
end

function M.retreatStep(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if not nonEmpty(spec.start) then return missing("start_hex_missing") end
    local visited = {}
    for _, h in ipairs(spec.visited or {}) do visited[h] = true end
    local remaining = spec.remaining_mp
    if remaining == nil and spec.unit then remaining = spec.unit.remaining_mp end
    return retreatStepInternal(spec, spec.start, visited, remaining)
end

-- 10.5 撤退离开影响区的损失封装：不触发机会反应，只计每堆叠每离开一格 1 点。
function M.retreatLoss(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local unit = spec.unit or spec.mover
    if type(unit) ~= "table" then return missing("unit_missing") end
    local kind = moverKind(unit)
    if not kind then return missing("mover_kind_missing") end
    local r = opportunity.check({
        mover = { id = unit.id, side = unit.side, kind = kind, state = unit.state, formation = unit.formation },
        action = "retreat_leave",
        left = spec.left or spec.left_hexes,
        through_friendly = spec.through_friendly or spec.friendly_hexes,
        zones = spec.zones or {}
    })
    if r.status ~= "ok" then return r end
    return result("ok", nil, {
        opportunity_fire = r.opportunity_fire == true,
        opportunity_reactions = r.opportunity_reactions == true,
        retreat_loss = r.retreat_loss, lost_hexes = deepcopy(r.lost_hexes or {}),
        cancelled_hexes = deepcopy(r.cancelled_hexes or {}),
        rule = "10.5"
    })
end

-- 13.2 非自愿移动完整流程：rout / flinch / bounce。
-- 无路可走 → 投降移出；退到地图外 → 战斗单位消灭，将领下回合增援返回。
function M.retreatPath(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if not nonEmpty(spec.start) then return missing("start_hex_missing") end
    local map = spec.map
    if type(map) ~= "table" then return missing("map_missing") end
    local unit = spec.unit
    if type(unit) ~= "table" then return missing("unit_missing") end
    local mode = spec.mode or "rout"
    if mode ~= "rout" and mode ~= "flinch" and mode ~= "bounce" then return invalid("unknown_retreat_mode") end
    local maxSteps = spec.steps or spec.max_hexes
    if maxSteps == nil and spec.use_all_mp ~= true then
        if mode == "flinch" then return missing("flinch_steps_missing") end
        maxSteps = nil
    end
    if maxSteps ~= nil and (not integer(maxSteps) or maxSteps < 0) then return invalid("retreat_steps_invalid") end
    local remaining = spec.remaining_mp
    if remaining == nil then remaining = unit.remaining_mp end
    if remaining == nil then remaining = unit.mp end
    if mode ~= "flinch" and type(remaining) ~= "number" then return missing("remaining_mp_missing") end
    local startDist, err = nearestDistance(spec, spec.start)
    if startDist == nil then return missing(err or "enemies_missing") end

    local path = { spec.start }
    local departed = {}
    local stepDetails = {}
    local visited = { [spec.start] = true }
    local stepIndex = 0
    local ended = nil
    local totalCost = 0
    local finalResult = nil
    local coverRoute, coverPos = nil, 0

    -- 13.2.6: after reaching the 15-hex threshold a routing PGD unit uses its
    -- remaining movement to seek the nearest eligible cover. Search the map
    -- itself (never inventing terrain); unreachable/unknown edges are skipped,
    -- and absence of any cover leaves the unit at the 15-hex stopping hex.
    local function findCoverRoute(fromHex, budget, targetHex)
        local threshold = spec.stop_at_distance
        if type(threshold) ~= "number" or type(spec.is_cover) ~= "function" then return nil end
        if type(fromHex) ~= "string" or type(map.neighbour) ~= "function" then return nil end
        local sides = map.sides or { "E", "SE", "SW", "W", "NW", "NE" }
        local maxBudget = type(budget) == "number" and budget or math.huge
        local enemyCombat = enemyCombatMap(spec)
        local dist, prev = { [fromHex] = 0 }, {}
        local queue = { { hex = fromHex, cost = 0 } }
        local goal = nil
        while #queue > 0 do
            local bestIndex = 1
            for i = 2, #queue do
                if queue[i].cost < queue[bestIndex].cost then bestIndex = i end
            end
            local item = table.remove(queue, bestIndex)
            if item.cost == dist[item.hex] then
                local isGoal = item.hex ~= fromHex and (targetHex and item.hex == targetHex
                    or (not targetHex and spec.is_cover(item.hex)))
                if isGoal then
                    local nd = nearestDistance(spec, item.hex)
                    if nd and nd >= threshold then goal = item.hex; break end
                end
                for _, side in ipairs(sides) do
                    local nxt = map.neighbour(item.hex, side)
                    if nxt ~= nil and boardHas(map, nxt) and not visited[nxt] and not enemyCombat[nxt] then
                        local info = M.edgeInfo(map, item.hex, nxt)
                        if info then
                            local sc = M.stepCost({
                                unit = unit, map = map, from = item.hex, to = nxt,
                                terrain = spec.terrain, terrains = spec.terrains,
                                terrain_for = spec.terrain_for,
                                chart = spec.chart or spec.movement_chart,
                                voluntary = false, ignore_facing = true
                            })
                            if sc.status == "ok" and type(sc.cost) == "number" and sc.cost >= 0 then
                                local cost = item.cost + sc.cost
                                if cost <= maxBudget and (dist[nxt] == nil or cost < dist[nxt]) then
                                    dist[nxt] = cost
                                    prev[nxt] = item.hex
                                    queue[#queue + 1] = { hex = nxt, cost = cost }
                                end
                            end
                        end
                    end
                end
            end
        end
        if not goal then return nil end
        local reversed = { goal }
        local cursor = goal
        while cursor ~= fromHex do
            cursor = prev[cursor]
            if not cursor then return nil end
            reversed[#reversed + 1] = cursor
        end
        local route = {}
        for i = #reversed, 1, -1 do route[#route + 1] = reversed[i] end
        -- 调用方从 coverPos=0 起步取 route[coverPos+1]，所以 route 只装「往后要走的路」，
        -- 起点自身必须去掉；否则第一步会退化成 cur→cur 的零长边（M.edgeInfo 报 unknown_edge），
        -- 13.2.6 的「到 15 格后寻掩蔽」就永远走不通。
        if route[1] == fromHex then table.remove(route, 1) end
        return route
    end

    local function loopLimit() return maxSteps or math.huge end
    while stepIndex < loopLimit() do
        local hereForStop = path[#path]
        local hereDistStop, hereErrStop = nearestDistance(spec, hereForStop)
        if hereDistStop == nil then return missing(hereErrStop or "distance_unavailable") end
        if type(spec.stop_at_distance) == "number" and hereDistStop >= spec.stop_at_distance then
            local cover = type(spec.is_cover) == "function" and spec.is_cover(hereForStop)
            local named = nonEmpty(spec.cover_hex) and spec.cover_hex == hereForStop
            if cover or named then
                ended = "cover_reached"; break
            end
            local nextChoice = type(spec.choices) == "table" and spec.choices[stepIndex + 1] ~= nil
            if coverRoute and coverPos < #coverRoute then
                -- follow the already selected cover route below
            elseif nextChoice then
                -- player/retreat choices continue toward cover; stop check will
                -- re-evaluate each reached hex
            else
                local targetHex = nonEmpty(spec.cover_hex) and spec.cover_hex or nil
                -- 走完或被选择步打断的旧路线已与当前位置脱节，必须从当前格重算；
                -- 重放旧路线首步会落到非相邻格，13.2.6 会以 cover_edge_unverified 整条退出。
                if coverRoute and coverPos >= #coverRoute then coverRoute = nil end
                if not coverRoute then coverRoute = findCoverRoute(hereForStop, remaining, targetHex) end
                if coverRoute and #coverRoute >= 1 then
                    coverPos = 0
                else
                    ended = "distance_15"; break
                end
            end
        end
        -- 13.2.4 溃退/弹跳按 MP 撤退；MP 已耗尽即停止。
        if mode ~= "flinch" and remaining <= 0 then
            ended = "mp_exhausted"
            break
        end
        stepIndex = stepIndex + 1
        local cur = path[#path]
        local stepSpec = deepcopy(spec)
        stepSpec._step_index = stepIndex
        local sr
        local forcedCover = coverRoute and coverPos < #coverRoute
        if forcedCover then
            local nxt = coverRoute[coverPos + 1]
            local info, edgeErr = M.edgeInfo(map, cur, nxt)
            if not info then
                return result("missing", edgeErr or "cover_edge_unverified", {
                    path = path, steps = deepcopy(stepDetails), step_index = stepIndex,
                    at = cur, partial_cost = totalCost, remaining_mp = remaining
                })
            end
            local sc = M.stepCost({
                unit = unit, map = map, from = cur, to = nxt,
                terrain = spec.terrain, terrains = spec.terrains,
                terrain_for = spec.terrain_for, chart = spec.chart or spec.movement_chart,
                voluntary = false, ignore_facing = true
            })
            if sc.status ~= "ok" then
                ended = "distance_15"; break
            end
            -- 强制走向掩蔽同样守住已访问格与移动力（对齐 retreatStepInternal 的 affordable 判定），
            -- 否则 13.2.6 会用「剩余部分」之外的移动力继续前进。
            if visited[nxt] then ended = "distance_15"; break end
            if mode ~= "flinch" and type(remaining) == "number" and (sc.cost or 0) > remaining then
                ended = "mp_exhausted"; break
            end
            local nd = nearestDistance(spec, nxt)
            local curDist = nearestDistance(spec, cur)
            sr = {
                status = "ok", next_hex = nxt, cost = sc.cost or 0,
                next_dist = nd, dist_before = curDist,
                farther = (nd ~= nil and curDist ~= nil and nd == curDist + 1),
                chooser = "cover", no_farther_option = true
            }
        else
            sr = retreatStepInternal(stepSpec, cur, visited, remaining)
        end
        if sr.status == "missing" or sr.status == "invalid" then
            return result(sr.status, sr.reason, {
                path = path, steps = deepcopy(stepDetails), step_index = stepIndex,
                options = sr.options, unknown_edges = sr.unknown_edges, at = sr.at or cur,
                partial_cost = totalCost, remaining_mp = remaining
            })
        end
        if sr.status == "choice" then
            return result("choice", sr.reason, {
                path = path, steps = deepcopy(stepDetails), step_index = stepIndex,
                options = sr.options, at = cur, no_farther_option = sr.no_farther_option,
                partial_cost = totalCost, remaining_mp = remaining, rule = "13.2.4"
            })
        end
        if sr.surrender then
            ended = "surrendered"
            finalResult = {
                surrendered = true, removed = true, eliminated = false,
                reason = "no_legal_retreat_hex", rule = "13.2.4"
            }
            break
        end
        if sr.off_map then
            ended = "off_map"
            departed[#departed + 1] = cur
            local isLeader = (ARM(unit.arm or unit.kind) == "leader") or unit.kind == "general"
            finalResult = {
                off_map = true, removed = true,
                eliminated = not isLeader,
                general_returns_next_turn = isLeader,
                rule = "13.2.7"
            }
            break
        end
        -- 正常进入下一格
        local cost = sr.cost or 0
        totalCost = totalCost + cost
        if mode ~= "flinch" then remaining = remaining - cost end
        departed[#departed + 1] = cur
        path[#path + 1] = sr.next_hex
        visited[sr.next_hex] = true
        if forcedCover then coverPos = coverPos + 1 end
        stepDetails[#stepDetails + 1] = {
            index = stepIndex, from = cur, to = sr.next_hex, side = sr.side,
            cost = cost, remaining_mp = remaining,
            next_dist = sr.next_dist, dist_before = sr.dist_before,
            farther = sr.farther, chooser = sr.chooser,
            no_farther_option = sr.no_farther_option
        }
    end

    local loss = M.retreatLoss({
        unit = unit, left = departed,
        through_friendly = spec.through_friendly or spec.friendly_hexes,
        zones = spec.zones or {}
    })
    if loss.status ~= "ok" then
        return result(loss.status, loss.reason, {
            path = path, steps = stepDetails, partial_loss = loss
        })
    end
    local finalHex = path[#path]
    local finalDist = nil
    if not finalResult then
        local d, derr = nearestDistance(spec, finalHex)
        if derr then return missing(derr) end
        finalDist = d
    end
    return result("ok", nil, {
        mode = mode, path = path, steps = stepDetails,
        retreated_hexes = #stepDetails, total_cost = totalCost,
        remaining_mp = remaining, departed = departed,
        final_hex = finalHex,
        start_distance = startDist, final_distance = finalDist,
        opportunity = {
            opportunity_fire = loss.opportunity_fire,
            opportunity_reactions = loss.opportunity_reactions,
            rule = "13.2 / 10.5"
        },
        retreat_loss = loss.retreat_loss, lost_hexes = loss.lost_hexes,
        cancelled_hexes = loss.cancelled_hexes,
        ended = ended or "steps_completed",
        surrendered = finalResult and finalResult.surrendered or false,
        removed = finalResult and finalResult.removed or false,
        eliminated = finalResult and finalResult.eliminated or false,
        general_returns_next_turn = finalResult and finalResult.general_returns_next_turn or false,
        rule = "13.2"
    })
end

-- 13.2.5 / 13.2.6 重整阶段 PGD 自动溃退/恢复资格，以及寻求掩蔽（玩家选择平局）。
function M.pgdPhaseCheck(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.phase ~= nil and spec.phase ~= "movement" and spec.phase ~= "reorganization" then
        return invalid("unknown_phase")
    end
    if spec.stacked_with_leader == nil then return missing("stacked_with_leader_missing") end
    if spec.distance_to_nearest_good_enemy == nil then return missing("enemy_distance_missing") end
    local dist = spec.distance_to_nearest_good_enemy
    if type(dist) ~= "number" or dist < 0 then return invalid("enemy_distance_invalid") end
    local base = { can_voluntary_move = false, rule = "13.2.5" }
    if spec.phase == "movement" then
        base.must_rout = false
        base.can_attempt_recovery = false
        base.reason = "pgd_never_moves_voluntarily_in_movement_phase"
        return result("ok", nil, base)
    end
    -- 重整阶段
    if spec.stacked_with_leader ~= true then
        if dist < 15 then
            base.must_rout = true
            base.rule = "13.2.5"
        else
            base.must_rout = false
        end
        return result("ok", nil, base)
    else
        if spec.adjacent_enemy == true then
            base.can_attempt_recovery = false
        elseif dist >= 15 then
            base.can_attempt_recovery = true
            base.rule = "13.2.6 / 20.2"
        else
            base.can_attempt_recovery = true
            base.rule = "13.2.5 / 20.2"
        end
        base.must_rout = false
        return result("ok", nil, base)
    end
end

-- 13.2.6 寻求掩蔽：必须是非开阔地形且距所有敌军至少 15 格；多个同距掩蔽由玩家选择。
function M.seekCover(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if type(spec.candidates) ~= "table" or #spec.candidates == 0 then return missing("cover_candidates_missing") end
    local valid, invalidList = {}, {}
    for i, c in ipairs(spec.candidates) do
        if type(c) ~= "table" or not nonEmpty(c.hex) then return invalid("cover_candidate_invalid", { index = i }) end
        if c.open == nil then return missing("cover_terrain_open_missing", { candidate = c.hex }) end
        local okDist = true
        if type(c.distance_to_all_enemies) == "number" then
            okDist = c.distance_to_all_enemies >= 15
        elseif type(c.distance_to_all_enemies) == "table" then
            for _, d in ipairs(c.distance_to_all_enemies) do if d < 15 then okDist = false end end
        else
            -- 由调用方提供 enemies 与 distance 时计算
            if type(spec.enemies) == "table" and #spec.enemies > 0 and type(spec.distance) == "function" then
                for _, e in ipairs(spec.enemies) do
                    local d = spec.distance(c.hex, type(e) == "table" and e.hex or e)
                    if d == nil then return missing("distance_unavailable") end
                    if d < 15 then okDist = false end
                end
            else
                return missing("cover_distance_missing", { candidate = c.hex })
            end
        end
        local cost = c.distance or c.mp_cost
        if c.open == false and okDist and cost ~= nil then
            valid[#valid + 1] = { hex = c.hex, distance = cost, mp_cost = c.mp_cost }
        else
            invalidList[#invalidList + 1] = c.hex
        end
    end
    if #valid == 0 then
        return result("ok", nil, { found = false, target = nil, invalid_candidates = invalidList, rule = "13.2.6" })
    end
    table.sort(valid, function(a, b) return a.distance < b.distance end)
    local best = {}
    for _, v in ipairs(valid) do
        if v.distance == valid[1].distance then best[#best + 1] = v end
    end
    if #best > 1 then
        local pick = nil
        if type(spec.choices) == "table" then
            for _, v in ipairs(best) do if contains(spec.choices, v.hex) then pick = v; break end end
        elseif nonEmpty(spec.choice) then
            for _, v in ipairs(best) do if v.hex == spec.choice then pick = v end end
        end
        if pick then
            return result("ok", nil, { found = true, target = pick.hex, distance = pick.distance, chooser = "player", candidates = best, rule = "13.2.6" })
        end
        return result("choice", "cover_tie_choice_required", { options = best, rule = "13.2.6" })
    end
    return result("ok", nil, { found = true, target = best[1].hex, distance = best[1].distance, chooser = "only_nearest", candidates = best, rule = "13.2.6" })
end

-- 13.3 强行军 -----------------------------------------------------------------
function M.forcedMarchEligibility(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if type(spec.units) ~= "table" or #spec.units == 0 then return missing("units_missing") end
    local reasons, infantryIds, artilleryIds = {}, {}, {}
    local anyInfantry = false
    -- 师/旅一致性：若一部分宣布强行军，所有步兵与配属炮兵都必须宣布强行军。
    local anyMarchesTrue = false
    for _, u in ipairs(spec.units) do
        if u.marches == true then anyMarchesTrue = true end
    end
    for _, u in ipairs(spec.units) do
        local arm = ARM(u.arm or u.kind)
        if not arm then return missing("unit_arm_missing", { unit = u.id }) end
        if arm == "infantry" then
            anyInfantry = true
            infantryIds[#infantryIds + 1] = u.id
            if u.state ~= nil and u.state ~= "good" then reasons[#reasons + 1] = "not_good_order:" .. tostring(u.id) end
            if u.morale_grade == nil then
                if spec.morale_grade ~= nil then u.morale_grade = spec.morale_grade
                else return missing("morale_grade_missing", { unit = u.id }) end
            end
            if u.morale_grade ~= 0 then reasons[#reasons + 1] = "morale_grade_not_zero:" .. tostring(u.id) end
            local formationName = u.formation
            if formationName ~= "column" and formationName ~= "march_column" then
                if u.can_change_with_initial_mp ~= true and spec.can_change_with_initial_mp ~= true then
                    reasons[#reasons + 1] = "must_use_initial_mp_to_enter_column_or_march_column:" .. tostring(u.id)
                end
            end
            if u.terrain_forbids_column == true or spec.terrain_forbids_column == true then
                reasons[#reasons + 1] = "terrain_forbids_column:" .. tostring(u.id)
            end
            if anyMarchesTrue and u.marches ~= true then
                reasons[#reasons + 1] = "division_part_not_marching:" .. tostring(u.id)
            end
        elseif arm == "artillery" then
            artilleryIds[#artilleryIds + 1] = u.id
            if anyMarchesTrue and u.marches ~= true then
                reasons[#reasons + 1] = "division_part_not_marching:" .. tostring(u.id)
            end
        else
            reasons[#reasons + 1] = "not_infantry:" .. tostring(u.id)
        end
    end
    if not anyInfantry then reasons[#reasons + 1] = "no_infantry" end
    local inCmdStart = spec.in_command_start
    local inCmdEnd = spec.in_command_end
    if inCmdStart == nil then
        inCmdStart = true
        for _, u in ipairs(spec.units) do
            if ARM(u.arm or u.kind) == "infantry" then
                if u.in_command_start == nil then inCmdStart = nil; break end
                if u.in_command_start ~= true then inCmdStart = false end
            end
        end
    end
    if inCmdEnd == nil then
        inCmdEnd = spec.all_in_command_end
    end
    if inCmdStart == nil or inCmdEnd == nil then
        return missing("command_status_missing", { in_command_start = inCmdStart, in_command_end = inCmdEnd })
    end
    if inCmdStart ~= true then reasons[#reasons + 1] = "not_in_command_at_start" end
    if inCmdEnd ~= true then reasons[#reasons + 1] = "not_in_command_at_end" end
    local eligible = (#reasons == 0)
    local allPartsMarch = true
    for _, u in ipairs(spec.units) do
        local arm = ARM(u.arm or u.kind)
        if (arm == "infantry" or arm == "artillery") and u.marches ~= true then
            allPartsMarch = false
        end
    end
    return result("ok", nil, {
        eligible = eligible, reasons = reasons,
        infantry_ids = infantryIds, attached_artillery_ids = artilleryIds,
        all_division_parts_march = (not anyMarchesTrue) or allPartsMarch,
        rule = "13.3 / 13.3.1"
    })
end

-- 13.3.2：宣布后掷 1 骰；所得数字即该师所有战斗单位（含配属炮兵）本回合 MP 提升（最多 +6）。
function M.forcedMarchGain(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.announced == nil then return missing("forced_march_declaration_missing") end
    if spec.announced ~= true then return invalid("forced_march_not_announced") end
    local die = spec.die or spec.dice
    if die == nil then return missing("forced_march_die_missing") end
    if not integer(die) or die < 1 or die > 6 then return invalid("forced_march_die_must_be_d6") end
    return result("ok", nil, {
        die = die, mp_bonus = math.min(die, 6), max_bonus = 6,
        applies_to = "all_division_battle_units_including_attached_artillery",
        rule = "13.3.2"
    })
end

-- 13.3.3 强行军结束士气检定：掷一次（有序双骰），+ 师将领士气加成 −6（每多一回合再 −3）。
function M.forcedMarchMorale(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local dice = spec.dice
    if dice == nil then return missing("forced_march_dice_missing") end
    if not integer(dice) or dice < 11 or dice > 66 then return invalid("dice_must_be_ordered_2d6") end
    local tens, ones = math.floor(dice / 10), dice % 10
    if tens < 1 or tens > 6 or ones < 1 or ones > 6 then return invalid("dice_must_be_ordered_2d6") end
    if spec.leader_morale_bonus == nil then return missing("leader_morale_bonus_missing") end
    if type(spec.leader_morale_bonus) ~= "number" then return invalid("leader_morale_bonus_invalid") end
    local turns = spec.consecutive_turns or 1
    if not integer(turns) or turns < 1 then return invalid("consecutive_turns_invalid") end
    local extraBonus = spec.other_stacked_leader_bonus or 0
    if type(extraBonus) ~= "number" then return invalid("other_leader_bonus_invalid") end
    local marchPenalty = -6 - 3 * (turns - 1)
    local modifier = spec.leader_morale_bonus + extraBonus + marchPenalty
    local base = {
        dice = dice, leader_morale_bonus = spec.leader_morale_bonus,
        other_stacked_leader_bonus = extraBonus,
        march_penalty = marchPenalty, modifier = modifier,
        total_modifier = modifier, consecutive_turns = turns,
        rule = "13.3.3"
    }
    if type(spec.stack) == "table" then
        local event = morale.newEvent({ id = spec.event_id or "forced_march_end", cause = "forced_march" })
        for _, unit in ipairs(spec.stack) do
            local added = morale.addReason(event, {
                unit = unit.id, source = "forced_march", value = marchPenalty, rules = { "13.3.3" }
            })
            if not added.ok then return invalid(added.reason) end
            if spec.leader_morale_bonus ~= 0 then
                local a2 = morale.addReason(event, {
                    unit = unit.id, source = "division_leader", value = spec.leader_morale_bonus, rules = { "13.3.3" }
                })
                if not a2.ok then return invalid(a2.reason) end
            end
            if extraBonus ~= 0 then
                local a3 = morale.addReason(event, {
                    unit = unit.id, source = "other_stacked_leader", value = extraBonus, rules = { "13.3.3" }
                })
                if not a3.ok then return invalid(a3.reason) end
            end
        end
        local mr = morale.resolve(event, { dice = dice, stack = spec.stack })
        if mr.status ~= "ok" then return result(mr.status, mr.reason, base) end
        base.morale_event_id = event.id
        base.morale_result = mr
        base.failed = mr.failed
        base.disorder_units = {}
        for _, e in ipairs(mr.results or {}) do
            if e.outcome == "fail" then
                base.disorder_units[#base.disorder_units + 1] = e.id
            end
        end
    end
    return result("ok", nil, base)
end

-- 13.3.4 强行军期间所有需要士气检定的事件骰点 -3。
function M.forcedMarchDuringModifier(spec)
    if type(spec) ~= "table" or spec.marching == nil then return missing("marching_flag_missing") end
    return result("ok", nil, { modifier = spec.marching == true and -3 or 0, rule = "13.3.4" })
end

-- 14 视线：只记录玩家判断，不自动算阻挡，不提供预设答案。
function M.recordLOS(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local j = spec.judgement
    if j == nil then j = spec.visible end
    if j == nil then j = spec.los end
    if j == nil then return missing("los_player_decision_missing", { rule = "14.0–14.2" }) end
    if type(j) ~= "boolean" then return invalid("los_judgement_must_be_boolean") end
    return result("ok", nil, {
        observer = spec.observer, target = spec.target,
        los = j, visible = j, decided_by = "player", automatic = false,
        rule = "14.0–14.2：LOS 仅由玩家判定记录"
    })
end

-- 把 path 解析成从 start 之后依次进入的格（path 首格允许等于 current）。
function M.normalizePath(spec)
    local start = spec.start or spec.from or (spec.unit and spec.unit.hex)
    local raw = spec.path
    if type(raw) ~= "table" then return nil, "path_missing" end
    local steps = {}
    for i, h in ipairs(raw) do
        if i == 1 and h == start then
            -- 完整路径含起点，跳过。
        else
            steps[#steps + 1] = h
        end
    end
    return start, steps
end

-- 13.1 路径规划（纯函数，不改外部局面）。超 MP / 超堆叠作为违规项返回，交给上层“取消/改动/覆盖”。
function M.planMove(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local unit = spec.unit
    if type(unit) ~= "table" then return missing("unit_missing") end
    local map = spec.map
    if type(map) ~= "table" then return missing("map_missing") end
    local start, steps = M.normalizePath(spec)
    if not start then return missing("start_hex_missing") end
    if type(steps) ~= "table" then return missing(steps) end
    if #steps == 0 then
        return invalid("path_empty")
    end
    local preCost = tonumber(spec.pre_cost) or 0
    if preCost < 0 then return invalid("pre_cost_invalid") end

    -- 可用 MP：优先 remaining_mp；否则按阵型/状态从基础 MP 计算（含 ½ 进位）。
    local available = unit.remaining_mp
    if available == nil then available = spec.remaining_mp end
    if available == nil then available = unit.mp end
    if available == nil then
        local base = unit.base_mp or unit.printed_mp or spec.base_mp or spec.printed_mp
        if base ~= nil then
            local ma = formation.movementAllowance({ base_mp = base, state = unit.state or "good" })
            if ma.status == "ok" then available = ma.allowance end
        end
    end
    if available == nil then return missing("remaining_mp_missing") end
    if type(available) ~= "number" then return invalid("remaining_mp_invalid") end

    local violations = {}
    local stepResults = {}
    local totalCost = 0
    local cur = start
    local opp = { opportunity_fire = false, opportunity_reactions = false, events = {} }
    local moraleChecks = {}
    local stopped = false
    local lastStep = nil
    local failed = false
    local statusOverride = nil

    for idx, nxt in ipairs(steps) do
        if stopped then break end
        -- 只换本步的定位字段：map（打包地图带两万多条边的 edgeIndex）、zones、
        -- enemy_combat_hexes 都是只读大表，整份 deepcopy(spec) 在 TTS 的 MoonSharp
        -- 下一回要好几秒（落子卡死），这里浅拷贝即可——stepCost 不改写这些表。
        local stepSpec = {}
        for k, v in pairs(spec) do stepSpec[k] = v end
        stepSpec.unit = unit
        stepSpec.from = cur
        stepSpec.to = nxt
        -- 12.2 / 12.3.7：原地变阵的 MP 只在移动开始那一步收一次。
        stepSpec.pre_cost = (idx == 1) and preCost or nil
        local sr = M.stepCost(stepSpec)
        if sr.status == "missing" or sr.status == "invalid" then
            return result(sr.status, sr.reason, {
                steps = stepResults, total_cost = totalCost, path_partial = deepcopy(spec.path),
                step_index = idx, from = cur, to = nxt,
                unknown_edges = sr.unknown_edges, raw = sr
            })
        end
        if sr.status == "violation" then
            violations[#violations + 1] = {
                kind = sr.reason or "step_violation", reason = sr.reason,
                step_index = idx, from = cur, to = nxt, detail = sr,
                overridable = false, rule = sr.rule or "13.1"
            }
            failed = true
            break
        end
        -- 10.2.2.2 / 10.3.3 不得从一个敌影响区直接进入另一个。
        if sr.zone_to_zone_violation then
            violations[#violations + 1] = {
                kind = sr.zone_to_zone_violation, reason = sr.zone_to_zone_violation,
                step_index = idx, from = cur, to = nxt, rule = "10.2.2.2 / 10.3.3",
                overridable = false
            }
            failed = true
            break
        end
        totalCost = totalCost + (sr.cost or 0)
        sr.remaining_mp = available - totalCost
        sr.over_budget = sr.remaining_mp < 0
        if sr.leave_requires_morale_check then
            moraleChecks[#moraleChecks + 1] = {
                type = "leave_zoi_morale_check", hex = cur, to = nxt, step_index = idx,
                arm = ARM(unit.arm or unit.kind), rule = "10.2.2"
            }
        end
        -- 合并机会反应触发
        local o = sr.opportunity
        if o then
            opp.opportunity_fire = opp.opportunity_fire or o.opportunity_fire
            opp.opportunity_reactions = opp.opportunity_reactions or o.opportunity_reactions
            for _, ev in ipairs(o.events or {}) do opp.events[#opp.events + 1] = ev end
        end
        stepResults[#stepResults + 1] = sr
        lastStep = sr
        cur = nxt

        if sr.stop_required then
            sr.stopped_here = true
            if idx < #steps then
                -- 进入影响区必须停止：后续路径不合法。若上层覆盖也不得越过强制停止，
                -- 因此作为不可覆盖的规则违规列出。
                violations[#violations + 1] = {
                    kind = "must_stop_in_enemy_zoi", reason = "must_stop_in_enemy_zoi",
                    step_index = idx, hex = nxt, remaining_path = #steps - idx,
                    rule = "10.2.1 / 10.3.1", overridable = false
                }
                stopped = true
                failed = true
            else
                stopped = true
            end
        end
    end

    do
        local remaining_after = available - totalCost
        local shortfall = remaining_after < 0 and (-remaining_after) or 0
        if shortfall > 0 then
            violations[#violations + 1] = {
                kind = "over_mp", reason = "over_mp", difference = shortfall,
                shortfall = shortfall, available_mp = available, spent_mp = totalCost,
                rule = "13.1.1 / T17", overridable = true
            }
        end
        -- 13.1.3 堆叠取最低 MP：调用方可在 spec.stacking 传入随行堆叠单位，
        -- 这里只用 stack_min_mp 做预算上限（不改 single unit 的 remaining）。
        if spec.stack_min_mp ~= nil then
            if type(spec.stack_min_mp) ~= "number" then return invalid("stack_min_mp_invalid") end
            local stackShort = totalCost - spec.stack_min_mp
            if stackShort > 0 and stackShort > shortfall then
                violations[#violations + 1] = {
                    kind = "over_mp", reason = "over_mp", difference = stackShort,
                    shortfall = stackShort, available_mp = spec.stack_min_mp, spent_mp = totalCost,
                    rule = "13.1.3.1", overridable = true
                }
            end
        end
        -- 11.1.4 终点堆叠检查（自愿移动违规由上层提示差额，可覆盖/取消）。
        local stackResult = nil
        if type(spec.stacking) == "table" then
            local existing = deepcopy(spec.stacking.existing_units or {})
            local movingUnits = spec.stacking.moving_units
            if movingUnits == nil then
                movingUnits = { {
                    id = unit.id, arm = unit.arm or unit.kind,
                    points = spec.stacking.moving_points or unit.points or 0,
                    state = unit.state, formation = unit.formation,
                    echelon = unit.echelon, cells = unit.cells
                } }
            end
            local all = {}
            for _, u in ipairs(existing) do all[#all + 1] = u end
            for _, u in ipairs(movingUnits) do all[#all + 1] = u end
            stackResult = stacking.checkStack({
                units = all, terrain = spec.stacking.terrain or terrainKey(terrainOf(spec, map, cur)),
                chart = spec.stacking.chart, voluntary = true, hex = cur,
                scenario = spec.stacking.scenario, date = spec.stacking.date
            })
            if stackResult.status == "missing" or stackResult.status == "invalid" then
                return result(stackResult.status, stackResult.reason, {
                    steps = stepResults, total_cost = totalCost, stacking = stackResult
                })
            end
            if stackResult.status == "violation" then
                for _, v in ipairs(stackResult.violations) do
                    local kind = v.kind == "over_limit" and "over_stack" or v.kind
                    violations[#violations + 1] = {
                        kind = kind, reason = v.kind, hex = cur,
                        difference = v.difference, max_points = v.max_points,
                        points = v.effective_points or v.points, detail = v,
                        rule = "11.1.4", overridable = true
                    }
                end
            end
        end

        local stackAuto = nil
        if stackResult and stackResult.status == "ok" then stackAuto = stackResult.auto_disorder end
        local finalState = stackResult and stackResult.resulting_states or nil
        local plan = {
            start = start, path = deepcopy(spec.path), steps = stepResults,
            total_cost = totalCost, available_mp = available,
            pre_cost = preCost,
            remaining_mp = remaining_after, shortfall = shortfall,
            over_budget = shortfall > 0,
            violations = violations, need_decision = (#violations > 0),
            opportunity = opp, morale_checks = moraleChecks,
            stopped = stopped, stacking = stackResult,
            auto_disorder = stackAuto, resulting_states = finalState,
            unit_before = { id = unit.id, hex = start, remaining_mp = available, facing = deepcopy(unit.facing) },
            unit_after = {
                id = unit.id, hex = cur, remaining_mp = remaining_after,
                facing = deepcopy(unit.facing),
                state = (finalState and finalState[unit.id]) or unit.state
            },
            rule = "13.1 / 13.1.3 / 11.1.4 / T17"
        }
        local vstatus = (#violations > 0) and "violation" or "ok"
        plan.status = vstatus
        plan.ok = (vstatus == "ok")
        plan.reason = (#violations > 0) and violations[1].kind or nil
        return plan
    end
end

-- T17：对规划结果的玩家选择。cancel/revise 不改局面；override 需记录具体原因并保留原始差额。
function M.commitMove(plan, opts)
    if type(plan) ~= "table" then return missing("plan_missing") end
    opts = opts or {}
    if plan.status == "missing" or plan.status == "invalid" then return plan end
    local decision = opts.decision
    if decision == nil then
        if type(plan.violations) == "table" and #plan.violations > 0 then
            return invalid("decision_required", {
                violations = plan.violations, options = { "cancel", "revise", "override" }
            })
        end
        decision = "apply"
    end
    if decision == "apply" then
        if type(plan.violations) == "table" and #plan.violations > 0 then
            return invalid("decision_required")
        end
        return result("ok", nil, {
            applied = true, decision = "apply", unchanged = false,
            unit_after = deepcopy(plan.unit_after), shortfall = 0,
            steps = deepcopy(plan.steps), opportunity = deepcopy(plan.opportunity),
            morale_checks = deepcopy(plan.morale_checks or {}),
            auto_disorder = plan.auto_disorder,
            overrides = {}
        })
    end
    if decision == "cancel" or decision == "revise" then
        return result("ok", nil, {
            applied = false, decision = decision, unchanged = true,
            unit_after = deepcopy(plan.unit_before), shortfall = plan.shortfall or 0,
            violations = deepcopy(plan.violations or {}),
            reason = opts.reason, rule = "T17"
        })
    end
    if decision == "override" then
        if type(plan.violations) ~= "table" or #plan.violations == 0 then
            return M.commitMove(plan, { decision = "apply" })
        end
        for _, v in ipairs(plan.violations) do
            if v.overridable == false then
                return invalid("violation_not_overridable", { violation = v })
            end
        end
        if not nonEmpty(opts.reason) then
            return invalid("override_requires_reason", { rule = "T17" })
        end
        return result("ok", nil, {
            applied = true, decision = "override", unchanged = false,
            unit_after = deepcopy(plan.unit_after),
            shortfall = plan.shortfall or 0,
            steps = deepcopy(plan.steps), opportunity = deepcopy(plan.opportunity),
            morale_checks = deepcopy(plan.morale_checks or {}),
            auto_disorder = plan.auto_disorder,
            overrides = deepcopy(plan.violations),
            override_reason = opts.reason,
            continues_reactions_and_resolution = true,
            rule = "T17"
        })
    end
    return invalid("unknown_move_decision")
end

return M
end
