-- 合成格网测试：通规 9.2–9.3、10 衔接、13、14（move.lua）。不依赖作品文件。
local morale = dofile("core/an_xxx/rules/morale.lua")
local move = dofile("core/an_xxx/rules/move.lua")(
    dofile("core/an_xxx/rules/formation.lua"), dofile("core/an_xxx/rules/stacking.lua"),
    morale, dofile("core/an_xxx/rules/opportunity.lua")(morale))
local function eq(actual, expected, msg)
    if actual ~= expected then error((msg or "assert eq failed") .. ": got=" .. tostring(actual) .. " expected=" .. tostring(expected), 2) end
end
local function truthy(v, msg) if not v then error(msg or "expected truthy", 2) end end
local function findV(list, kind)
    for _, v in ipairs(list or {}) do if v.kind == kind then return v end end
    return nil
end

-- 合成格网：地图方向 E{1,0} SE{1,1} SW{0,1} W{-1,0} NW{-1,-1} NE{0,-1}
local SIDES = { "E", "SE", "SW", "W", "NW", "NE" }
local STEP = { E = { 1, 0 }, SE = { 1, 1 }, SW = { 0, 1 }, W = { -1, 0 }, NW = { -1, -1 }, NE = { 0, -1 } }
local function parse(h)
    local c, r = string.match(tostring(h), "^(%d+)%.(%d+)$")
    return tonumber(c), tonumber(r)
end
local function fmt(c, r) return string.format("%d.%d", c, r) end
local function neighborCoord(h, s)
    local c, r = parse(h)
    if not c then return nil end
    local d = STEP[s]
    return fmt(c + d[1], r + d[2])
end

-- edges key from>to；字段直接写 crossing 结构；未登记默认平地已知。
local function makeMap(opts)
    opts = opts or {}
    local minC, maxC = opts.minC or 95, opts.maxC or 110
    local minR, maxR = opts.minR or 101, opts.maxR or 106
    local terrains = opts.terrains or {}
    local edges = opts.edges or {}
    local map = { sides = SIDES }
    local hexSet = {}
    for c = minC, maxC do
        for r = minR, maxR do
            local h = fmt(c, r)
            hexSet[h] = true
            terrains[h] = terrains[h] or "clear"
        end
    end
    function map.exists(h) return hexSet[h] == true end
    function map.hexes()
        local out = {}
        for h in pairs(hexSet) do out[#out + 1] = h end
        table.sort(out)
        return out
    end
    function map.neighbour(h, s) return neighborCoord(h, s) end
    function map.terrain(h) return terrains[h] end
    function map.crossing(from, to)
        for _, s in ipairs(SIDES) do
            if neighborCoord(from, s) == to then
                local key = from .. ">" .. to
                local e = edges[key]
                if e == nil then
                    local rev = edges[to .. ">" .. from]
                    if rev then e = rev else e = {} end
                end
                if e.known == false then return { known = false, side = s } end
                local out = { known = true, side = s, slope = 0, river = 0, stream = 0, bridge = 0, ferry = 0 }
                for k, v in pairs(e) do out[k] = v end
                out.side = s
                return out
            end
        end
        return { known = false }
    end
    return map
end

local chart = {
    costs = {
        infantry = { clear = 2, forest = 3, hill = 2, forb = "NP" },
        cavalry = { clear = 1, forest = 3, hill = 3, forb = "NP" },
        artillery = { clear = 1, forest = 2, hill = 2, forb = "NP" },
        skirmish_infantry = { clear = 1, forest = 1, hill = 1, forb = "NP" },
        leader = { clear = 1, forest = 1, hill = 1, forb = "NP" },
    },
    road_cost = { infantry = 1, cavalry = 1, artillery = 1 },
    path_cost = { infantry = 1, cavalry = 1, artillery = 1 },
    edge_costs = { slope = 1, steep = 2, river = 2, stream = 1 },
}

local function inf(over)
    local u = { id = "u1", arm = "infantry", side = "blue", formation = "column", state = "good", facing = "E", remaining_mp = 6, points = 3, hex = "104.101" }
    for k, v in pairs(over or {}) do u[k] = v end
    return u
end
local function step(map, unit, from, to, extra)
    local spec = { map = map, unit = unit, from = from, to = to, chart = chart }
    for k, v in pairs(extra or {}) do spec[k] = v end
    return move.stepCost(spec)
end

local a, b, c, d = "104.101", "105.101", "106.101", "107.101"
local flat = makeMap()

-- 1) 平地、道路、小径、坡、陡坡、河、溪、禁入地形。
local r = step(flat, inf(), a, b)
eq(r.status, "ok"); eq(r.base_cost, 2); eq(r.edge_cost, 0); eq(r.cost, 2)

local roadMap = makeMap({ edges = { [a .. ">" .. b] = { road = 1 } } })
local mc = inf({ formation = "march_column" })
r = step(roadMap, mc, a, b)
eq(r.status, "ok"); eq(r.road_kind, "road"); eq(r.base_cost, 1); eq(r.cost, 1)
local pathMap = makeMap({ edges = { [a .. ">" .. b] = { path = 1 } } })
r = step(pathMap, mc, a, b)
eq(r.road_kind, "path"); eq(r.base_cost, 1); eq(r.cost, 1)
eq(step(flat, mc, a, b, { use_road = true }).reason, "road_disconnected")
eq(step(roadMap, inf(), a, b, { use_road = true }).reason, "road_rate_requires_march_column")
local noRoadChart = { costs = { infantry = { clear = 2 } } }
eq(step(roadMap, mc, a, b, { chart = noRoadChart }).reason, "road_cost_missing")

local slopeMap = makeMap({ edges = { [a .. ">" .. b] = { slope = 1 } } })
r = step(slopeMap, inf(), a, b)
eq(r.status, "ok"); eq(r.edge_cost, 1); eq(r.cost, 3)
-- 12.6.4.2：多格横队同时压在两种地形上时，平移按所经过的最昂贵地形扣。
local spanMap = makeMap({ terrains = { [a] = "forest" } })
local lineUnit = inf({ formation = "line", points = 6 })
r = step(spanMap, lineUnit, a, b, { cells_after = { b, a } })
eq(r.status, "ok"); eq(r.base_cost, 3); eq(r.cost, 4) -- 森林 3 + 12.6.4 横队 +1
-- 调用方没给另一格时不猜，退回按进入格计价。
r = step(spanMap, lineUnit, a, b)
eq(r.status, "ok"); eq(r.base_cost, 2)

local steepMap = makeMap({ edges = { [a .. ">" .. b] = { slope = 2 } } })
eq(step(steepMap, inf(), a, b).edge_cost, 2)
local riverMap = makeMap({ edges = { [a .. ">" .. b] = { river = 1 } } })
r = step(riverMap, inf(), a, b); eq(r.edge_cost, 2); eq(r.cost, 4)
local streamMap = makeMap({ edges = { [a .. ">" .. b] = { stream = 1 } } })
eq(step(streamMap, inf(), a, b).edge_cost, 1)
local noEdgeChart = { costs = { infantry = { clear = 2 } } }
local bareSlope = makeMap({ edges = { [a .. ">" .. b] = { slope = 1 } } })
eq(step(bareSlope, inf(), a, b, { chart = noEdgeChart }).reason, "edge_cost_missing")
-- 桥面河不另收河费（图中道路桥）。
local bridgeMap = makeMap({ edges = { [a .. ">" .. b] = { river = 1, bridge = 1, road = 1 } } })
eq(step(bridgeMap, mc, a, b).cost, 1)

-- 地形费用与阵型附加：森林 3 + 横队步兵 1 = 4；散兵公司用散兵列 1。
local forestMap = makeMap({ terrains = { [b] = "forest" } })
local line = inf({ formation = "line", facing = { front = { "E" }, flank = { "SE", "NE" }, rear = { "W", "SW", "NW" } } })
r = step(forestMap, line, a, b)
eq(r.status, "ok"); eq(r.base_cost, 3); eq(r.surcharge, 1); eq(r.cost, 4)
local sk = inf({ formation = "skirmish", facing = { edges = { "E", "SE" } } })
r = step(forestMap, sk, a, b)
eq(r.status, "ok"); eq(r.base_cost, 1); eq(r.cost, 1)
local forbMap = makeMap({ terrains = { [b] = "forb" } })
r = step(forbMap, inf(), a, b)
eq(r.status, "violation"); eq(r.reason, "terrain_forbidden")
local planForb = move.planMove({ unit = inf({ remaining_mp = 5 }), map = forbMap, path = { b }, chart = chart })
eq(planForb.status, "violation"); eq(planForb.violations[1].kind, "terrain_forbidden"); eq(planForb.violations[1].overridable, false)
eq(move.commitMove(planForb, { decision = "override", reason = "test" }).status, "invalid")
-- 未知 terrain 与 unknown edge、缺表、缺地形。
local bareMap = makeMap()
eq(step(bareMap, inf(), a, b, { terrains = { [b] = "" } }).reason, "terrain_missing")
eq(move.stepCost({ map = bareMap, unit = inf(), from = a, to = b }).reason, "movement_cost_missing")
local unknownMap = makeMap({ edges = { [a .. ">" .. b] = { known = false } } })
eq(step(unknownMap, inf(), a, b).reason, "unknown_edge", "未知格边不得当平地")
local pu = move.planMove({ unit = inf({ remaining_mp = 5 }), map = unknownMap, path = { b }, chart = chart })
eq(pu.status, "missing"); eq(pu.reason, "unknown_edge")

-- 2) 朝向：纵队只进正面；横队可侧翼不可背面；方阵全向；转向免费但需有余 MP；向后转免费不触发。
eq(step(flat, inf({ facing = "E" }), a, b).status, "ok")
local wrong = step(flat, inf({ facing = { front = { "W" }, flank = { "SW", "NW" }, rear = { "E" } } }), a, b)
eq(wrong.status, "violation"); eq(wrong.reason, "only_front_edge_allowed")
local lineW = inf({ formation = "line", facing = { front = { "W", "NW" }, flank = { "E", "SE" }, rear = { "SW", "S" } } })
eq(step(flat, lineW, a, b).status, "ok", "横队可侧翼行军")
local lineRear = inf({ formation = "line", facing = { front = { "W", "NW" }, flank = { "SW" }, rear = { "E" } } })
local lr = step(flat, lineRear, a, b)
eq(lr.status, "violation"); eq(lr.reason, "line_cannot_enter_from_rear")
eq(step(flat, inf({ formation = "square", facing = nil }), a, b).status, "ok", "方阵全向")
eq(step(flat, inf({ facing = {} }), a, b).reason, "facing_relation_missing")
-- 9.0 由前方格边推导侧翼/后方（盘面姿态只输出 edges）：
-- 纵队类朝 1 边 = 3 前 2 侧 1 后；横队类朝 2 相邻边 = 2 前 2 侧 2 后。
eq(move.edgeRelation({ edges = { "E" } }, "E"), "front")
eq(move.edgeRelation({ edges = { "E" } }, "SE"), "front")
eq(move.edgeRelation({ edges = { "E" } }, "NE"), "front")
eq(move.edgeRelation({ edges = { "E" } }, "SW"), "flank")
eq(move.edgeRelation({ edges = { "E" } }, "NW"), "flank")
eq(move.edgeRelation({ edges = { "E" } }, "W"), "rear")
eq(move.edgeRelation({ edges = { "SE", "SW" } }, "SE"), "front")
eq(move.edgeRelation({ edges = { "SE", "SW" } }, "SW"), "front")
eq(move.edgeRelation({ edges = { "SE", "SW" } }, "E"), "flank")
eq(move.edgeRelation({ edges = { "SE", "SW" } }, "W"), "flank")
eq(move.edgeRelation({ edges = { "SE", "SW" } }, "NW"), "rear")
eq(move.edgeRelation({ edges = { "SE", "SW" } }, "NE"), "rear")
eq(move.edgeRelation({ edges = { "E", "W" } }, "SE"), nil, "不相邻的两条前方边不猜")
eq(move.edgeRelation({ edges = { "E" }, rear = { "SE" } }, "SE"), "rear", "显式列表优先于推导")
-- 落到单步结算：纵队朝 SE 时 E 是前方（3 前方边）；朝 W 时 E 是后方。
eq(step(flat, inf({ facing = { edges = { "SE" } } }), a, b).status, "ok")
eq(step(flat, inf({ facing = { edges = { "W" } } }), a, b).reason, "only_front_edge_allowed")
-- 横队朝 SE/SW 时 E 是侧翼（侧翼行军合法）；朝 W/NW 时 E 是后方（禁入）。
eq(step(flat, inf({ formation = "line", facing = { edges = { "SE", "SW" } } }), a, b).status, "ok")
eq(step(flat, inf({ formation = "line", facing = { edges = { "W", "NW" } } }), a, b).reason,
    "line_cannot_enter_from_rear")
-- 盘面读出的朝向是单条格边名（纵队/将领/炮兵/行军队列）：与 { edges = { facing } } 同口径，
-- 不能只认正前方那一条边，其余方向判成"缺朝向"（实机：朝 W 的炮兵除正前方全都走不了）。
eq(move.edgeRelation("E", "E"), "front")
eq(move.edgeRelation("E", "SE"), "front")
eq(move.edgeRelation("E", "NE"), "front")
eq(move.edgeRelation("E", "SW"), "flank")
eq(move.edgeRelation("E", "NW"), "flank")
eq(move.edgeRelation("E", "W"), "rear")
eq(move.edgeRelation("north", "E"), nil, "非格边名不猜")
eq(step(flat, inf({ facing = "SE" }), a, b).status, "ok", "纵队朝 SE：E 是正面格边（3 正面）")
eq(step(flat, inf({ facing = "NE" }), a, b).status, "ok")
eq(step(flat, inf({ facing = "SW" }), a, b).reason, "only_front_edge_allowed")
eq(step(flat, inf({ facing = "W" }), a, b).reason, "only_front_edge_allowed")
-- 18.1：挂车炮兵全向朝向（六条正面格边），朝 W 也能往 E 走。
eq(step(flat, inf({ arm = "artillery", formation = "limbered", facing = "W", points = 2 }), a, b).status,
    "ok", "挂车炮兵全向")
-- 18.1：放列炮兵 3 正面 3 背面、没有侧翼；朝 SW 时 E 是背面。
eq(step(flat, inf({ arm = "artillery", formation = "unlimbered", facing = "SE", points = 2 }), a, b).status, "ok")
local unlimRear = step(flat, inf({ arm = "artillery", formation = "unlimbered", facing = "SW", points = 2 }), a, b)
eq(unlimRear.status, "violation"); eq(unlimRear.reason, "only_front_edge_allowed")
eq(unlimRear.relation, "rear", "放列炮兵没有侧翼：侧向也算背面")
-- 12.8.1：行军队列只有紧邻正面 1 条正面格边，其余 4 条侧翼。
eq(step(flat, inf({ formation = "march_column", facing = "E" }), a, b).status, "ok")
local mcDiag = step(flat, inf({ formation = "march_column", facing = "E" }), a, "105.102")
eq(mcDiag.status, "violation"); eq(mcDiag.reason, "only_front_edge_allowed")
eq(mcDiag.relation, "flank", "行军队列斜前是侧翼格")
-- 12.7.1：通用阵型 5 条正面格边、只有正后 1 条背面格边。
eq(step(flat, inf({ formation = "general", facing = "SW" }), a, b).status, "ok", "通用阵型斜前仍算正面")
local goRear = step(flat, inf({ formation = "general", facing = "W" }), a, b)
eq(goRear.status, "violation"); eq(goRear.relation, "rear")
local t = move.turn({ unit = inf(), new_facing = "W" })
eq(t.status, "ok"); eq(t.cost, 0); eq(t.opportunity_reaction, false); eq(t.new_facing, "W")
eq(move.turn({ unit = inf(), backward = true, new_facing = "W" }).rule, "9.2.2")
eq(move.turn({ unit = inf({ remaining_mp = 0 }), new_facing = "W" }).reason, "turn_requires_remaining_mp")
eq(move.turn({ unit = inf(), new_facing = "W", in_zoi = true, mp_paid = false }).opportunity_reaction, false)
eq(move.wheelCost({ part_costs = { 1, 3, 2 }, remaining_mp = 5, in_zoi = true }).cost, 3)
local wh = move.wheelCost({ part_costs = { 1, 3, 2 }, remaining_mp = 5, in_zoi = true })
eq(wh.remaining_mp, 2); eq(wh.opportunity_reaction, true); eq(wh.mp_paid, true)
eq(move.wheelCost({ part_costs = {}, remaining_mp = 5 }).reason, "wheel_part_costs_missing")

-- 3) 影响区：进入不触发机会反应但必停；离开触发并记士气检定提示；不可直接影响区到影响区。
local zones = { { unit = { id = "z1" }, side = "red", hex = b, arm = "infantry" } }
r = step(flat, inf({ facing = "E" }), a, b, { zones = zones })
eq(r.status, "ok"); eq(r.entered_zone, true); eq(r.stop_required, true); eq(r.opportunity.opportunity_fire, false)
local zonesLeaving = { { unit = { id = "z1" }, side = "red", hex = b, arm = "infantry" } }
r = step(flat, inf({ facing = "E" }), b, c, { zones = zonesLeaving })
eq(r.status, "ok"); eq(r.departed_zone, true); eq(r.stop_required, false)
eq(r.opportunity.opportunity_fire, true, "离开影响区触发机会射击")
truthy(#r.opportunity.events >= 2)
eq(r.leave_requires_morale_check, true)
-- 进入 ZOI 后若还有后续步，必须停：不可覆盖。
local pm = move.planMove({ unit = inf({ remaining_mp = 6 }), map = flat, path = { b, c }, chart = chart, zones = zones })
eq(pm.status, "violation"); truthy(findV(pm.violations, "must_stop_in_enemy_zoi"))
eq(findV(pm.violations, "must_stop_in_enemy_zoi").overridable, false)
eq(#pm.steps, 1)
eq(move.planMove({ unit = inf({ remaining_mp = 6 }), map = flat, path = { b }, chart = chart, zones = zones }).stopped, true)
-- 12.2 / 12.3.7：移动开始前的原地变阵费（如多格骑兵连半回旋 1MP）计入首步，只收一次；
-- 起始格在敌方影响区里付这笔 MP，就是"在 ZOI 内消耗 MP"，照常触发临机反应（10.1.3）。
local preStep = step(flat, inf({ facing = "E" }), a, b, { pre_cost = 1 })
eq(preStep.pre_cost, 1); eq(preStep.cost, 3, "步兵平地 2 + 变阵 1")
local prePlan = move.planMove({ unit = inf({ remaining_mp = 5 }), map = flat, path = { b, c }, chart = chart, pre_cost = 1 })
eq(prePlan.status, "ok"); eq(prePlan.pre_cost, 1); eq(prePlan.total_cost, 5, "首步 (2+1) + 第二步 2，变阵费只收一次")
eq(prePlan.remaining_mp, 0)
local preZoi = step(flat, inf({ facing = "E" }), b, c, { zones = zonesLeaving, pre_cost = 1 })
eq(preZoi.opportunity.opportunity_fire, true, "影响区内付变阵费触发机会射击")
-- 12.6.7 多格横队冲进：只有一格贴着敌方单位时才允许在影响区里继续回旋。
-- 这是 10.2.1 的例外，资格必须逐条核：多格、步兵横队、恰一格贴敌、走完仍保持接触。
local lineTwo = inf({ formation = "line", facing = "E" })
r = step(flat, lineTwo, a, b, { zones = zones, momentum = true, cells = 2,
    impetus_engaged_cells = 1, impetus_engaged_after = 1 })
eq(r.stop_required, false, "多格横队冲进在影响区内不停")
eq(r.line_impetus, true, "冲进资格成立")
r = step(flat, line, a, b, { zones = zones, momentum = true, cells = 2, impetus_engaged_cells = 2 })
eq(r.stop_required, true, "两格都贴敌不算冲进")
eq(r.line_impetus_reason, "line_impetus_requires_one_engaged_cell")
r = step(flat, line, a, b, { zones = zones, momentum = true, cells = 1, impetus_engaged_cells = 1 })
eq(r.stop_required, true, "单格横队没有冲进例外")
eq(r.line_impetus_reason, "line_impetus_requires_multi_hex")
r = step(flat, line, a, b, { zones = zones, momentum = true, cells = 2, impetus_engaged_cells = 1,
    impetus_engaged_after = 0 })
eq(r.line_impetus, false, "走完不再接触敌方的回旋不算冲进")
eq(r.line_impetus_reason, "line_impetus_must_close_on_enemy")
r = step(flat, line, a, b, { zones = zones, momentum = true, cells = 2 })
eq(r.line_impetus_reason, "line_impetus_engaged_cells_missing", "缺盘面贴敌数据不猜")
local cavLine = inf({ arm = "cavalry", facing = "E" })
r = step(flat, cavLine, a, b, { zones = zones, momentum = true, cells = 2, impetus_engaged_cells = 1 })
eq(r.line_impetus_reason, "line_impetus_requires_infantry_line", "骑兵横队没有冲进")
-- 冲进同时豁免"影响区到影响区"，改走 12.6.7 而不是 10.2.1。
local zonesAB = {
    { unit = { id = "z1" }, side = "red", hex = a, arm = "infantry" },
    { unit = { id = "z2" }, side = "red", hex = b, arm = "infantry" },
}
r = step(flat, line, a, b, { zones = zonesAB, momentum = true, cells = 2,
    impetus_engaged_cells = 1, impetus_engaged_after = 1 })
eq(r.zone_to_zone_violation, nil, "冲进不受影响区到影响区限制")
r = step(flat, line, a, b, { zones = zonesAB })
eq(r.zone_to_zone_violation, "infantry_cannot_zone_to_zone", "普通步兵仍禁止影响区到影响区")
-- 骑兵只在敌方骑兵影响区停止；步兵 ZOI 不停。
local cavZonesInf = { { unit = { id = "z1" }, side = "red", hex = b, arm = "infantry" } }
r = step(flat, inf({ arm = "cavalry", facing = "E" }), a, b, { zones = cavZonesInf })
eq(r.stop_required, false)
local cavZonesCav = { { unit = { id = "z2" }, side = "red", hex = b, arm = "cavalry" } }
r = step(flat, inf({ arm = "cavalry", facing = "E" }), a, b, { zones = cavZonesCav })
eq(r.stop_required, true)
-- 直接影响区到影响区：步兵/炮兵禁止（突击推进例外），骑兵仅敌骑兵区之间禁止（冲锋推进例外）。
local zonesBC = {
    { unit = { id = "z1" }, side = "red", hex = b, arm = "infantry" },
    { unit = { id = "z2" }, side = "red", hex = c, arm = "infantry" },
}
r = step(flat, inf({ facing = "E" }), b, c, { zones = zonesBC })
eq(r.zone_to_zone_violation, "infantry_cannot_zone_to_zone")
eq(step(flat, inf({ facing = "E" }), b, c, { zones = zonesBC, after_assault_advance = true }).zone_to_zone_violation, nil)
r = step(flat, inf({ arm = "artillery", facing = "E" }), b, c, { zones = zonesBC })
eq(r.zone_to_zone_violation, "artillery_cannot_zone_to_zone")
local cavBC = {
    { unit = { id = "z1" }, side = "red", hex = b, arm = "cavalry" },
    { unit = { id = "z2" }, side = "red", hex = c, arm = "cavalry" },
}
r = step(flat, inf({ arm = "cavalry", facing = "E" }), b, c, { zones = cavBC })
eq(r.zone_to_zone_violation, "cavalry_cannot_cavalry_zone_to_zone")
eq(step(flat, inf({ arm = "cavalry", facing = "E" }), b, c, { zones = cavBC, after_charge_advance = true }).zone_to_zone_violation, nil)
-- 不得进入敌方战斗单位格。
r = step(flat, inf({ facing = "E" }), a, b, { enemy_combat_hexes = { [b] = true } })
eq(r.status, "violation"); eq(r.reason, "enter_enemy_combat_hex")

-- 4) 逐格费用明细、13.1.3 堆叠取最低 MP、道路连续性。
local road2 = makeMap({ edges = { [a .. ">" .. b] = { road = 1 } } })
local plan = move.planMove({ unit = mc, map = road2, path = { a, b, c }, chart = chart, stack_min_mp = 2 })
eq(plan.status, "violation"); eq(findV(plan.violations, "over_mp").rule, "13.1.3.1")
-- 两笔费用：a->b 道路 1，b->c 平地 2（道路不连续不按道路费率）。
local plan2 = move.planMove({ unit = mc, map = road2, path = { a, b, c }, chart = chart })
eq(plan2.status, "ok"); eq(plan2.total_cost, 3); eq(plan2.steps[1].road_kind, "road"); eq(plan2.steps[2].road_kind, nil)
eq(plan2.remaining_mp, 3)
eq(move.planMove({ unit = mc, map = road2, path = { a, b, c }, chart = chart, stack_min_mp = 2 }).violations[1].kind, "over_mp")
eq(move.planMove({ unit = mc, map = road2, path = { a, b, c }, chart = chart, road_only = true }).status, "invalid")
-- 单位未给 remaining_mp 时按阵型/状态从 base_mp 计算（混乱 ½ 进位）。
local autoMp = inf({ base_mp = 5, state = "disorder" })
autoMp.remaining_mp = nil
eq(move.planMove({ unit = autoMp, map = flat, path = { b }, chart = chart }).available_mp, 3)
local noMp = inf()
noMp.remaining_mp = nil
eq(move.planMove({ unit = noMp, map = flat, path = { b }, chart = chart }).reason, "remaining_mp_missing")

-- 5) T17：超 MP / 超堆叠 → 取消、改动或写明理由覆盖；覆盖后继续反应与结算。
local over = move.planMove({ unit = inf({ remaining_mp = 3 }), map = flat, path = { b, c }, chart = chart })
eq(over.status, "violation"); eq(over.total_cost, 4); eq(over.shortfall, 1)
local ov = findV(over.violations, "over_mp"); eq(ov.difference, 1)
local cancel = move.commitMove(over, { decision = "cancel" })
eq(cancel.status, "ok"); eq(cancel.applied, false); eq(cancel.unchanged, true); eq(cancel.unit_after.hex, a); eq(cancel.unit_after.remaining_mp, 3)
local revise = move.commitMove(over, { decision = "revise" })
eq(revise.applied, false); eq(revise.unit_after.hex, a)
eq(move.commitMove(over, { decision = "override" }).reason, "override_requires_reason")
local override = move.commitMove(over, { decision = "override", reason = "将领授权强行军" })
eq(override.status, "ok"); eq(override.applied, true); eq(override.shortfall, 1); eq(override.unit_after.hex, c); eq(override.unit_after.remaining_mp, -1)
eq(override.overrides[1].kind, "over_mp"); eq(override.override_reason, "将领授权强行军"); eq(override.continues_reactions_and_resolution, true)
truthy(override.opportunity)
-- 13.1.3 随行堆叠按最低 MP 预算。
local overStackMp = move.planMove({ unit = inf({ remaining_mp = 5 }), map = flat, path = { b, c }, chart = chart, stack_min_mp = 3 })
eq(overStackMp.status, "violation"); eq(findV(overStackMp.violations, "over_mp").rule, "13.1.3.1")
-- 终点超堆叠：差额 + 覆盖。
local stackChart = { terrains = { clear = { max_points = 6, max_battalions = 1 } } }
local stackSpec = {
    existing_units = { { id = "e1", arm = "infantry", points = 5, state = "good", echelon = "battalion" } },
    chart = stackChart,
}
local overStack = move.planMove({ unit = inf({ remaining_mp = 5 }), map = flat, path = { b }, chart = chart, stacking = stackSpec })
eq(overStack.status, "violation")
local osv = findV(overStack.violations, "over_stack")
truthy(osv); eq(osv.difference, 2); eq(osv.overridable, true)
eq(move.commitMove(overStack, { decision = "override", reason = "战场紧急" }).applied, true)
eq(move.commitMove(overStack, { decision = "cancel" }).applied, false)
-- 自愿良好+混乱 → 自动混乱不违规。
local autoDis = move.planMove({ unit = inf({ remaining_mp = 5 }), map = flat, path = { b }, chart = chart,
    stacking = { existing_units = { { id = "d1", arm = "infantry", points = 2, state = "disorder", echelon = "battalion" } }, chart = stackChart } })
eq(autoDis.status, "ok"); eq(autoDis.auto_disorder, true); eq(autoDis.resulting_states.u1, "disorder")
-- 缺堆叠表 → missing。
eq(move.planMove({ unit = inf({ remaining_mp = 5 }), map = flat, path = { b }, chart = chart,
    stacking = { existing_units = {} } }).status, "missing")
-- 不采信空决策，超限必须显式决策。
eq(move.commitMove(over).reason, "decision_required")

-- 6) 13.2 非自愿移动：撤退不得穿敌方战斗单位（可穿孤将），不进禁入地形，不重复格，尽量每步远一格，不能则玩家选。
local wide = makeMap()
local enemyHex = "110.101"
local start = "104.101"
local zonesRet = {
    { unit = { id = "z1" }, side = "red", hex = start, arm = "infantry" },
    { unit = { id = "z1" }, side = "red", hex = "103.101", arm = "infantry" },
}
local ret = move.retreatPath({
    unit = inf({ remaining_mp = 6, facing = "W" }), map = wide, start = start,
    mode = "rout", steps = 2, enemies = { { hex = enemyHex, kind = "combat" } },
    choices = { [1] = "103.101", [2] = "102.101" }, chart = chart, zones = zonesRet,
})
eq(ret.status, "ok", "retreat path with supplied choices")
eq(ret.steps[1].to, "103.101"); eq(ret.steps[2].to, "102.101")
eq(ret.steps[1].farther, true); eq(ret.steps[2].farther, true)
eq(ret.retreated_hexes, 2); eq(ret.final_hex, "102.101"); eq(ret.ended, "steps_completed")
eq(ret.total_cost, 4, "infantry column clear 2 per step x 2 steps")
-- 13.2.4：非畏缩撤退耗尽 MP 即结束，不得因下一格无剩余 MP 而误判投降。
local retMp = move.retreatPath({
    unit = inf({ remaining_mp = 2 }), map = wide, start = start, mode = "rout",
    enemies = { { hex = enemyHex, kind = "combat" } }, choices = { [1] = "103.101" },
    chart = chart, zones = {},
})
eq(retMp.status, "ok"); eq(retMp.ended, "mp_exhausted"); eq(retMp.surrendered, false)
eq(retMp.removed, false); eq(retMp.retreated_hexes, 1); eq(retMp.remaining_mp, 0)
eq(retMp.final_hex, "103.101")
-- 机会反应必须为 false；离开受影响区每格损失 1（起步格与 103.101 都在 ZOI， 102.101 不在；departed={104.101,103.101}）。
eq(ret.opportunity.opportunity_fire, false); eq(ret.opportunity.opportunity_reactions, false)
eq(ret.retreat_loss, 2); eq(#ret.lost_hexes, 2)
-- 友军格抵消 10.5 损失。
local retFriendly = move.retreatPath({
    unit = inf({ remaining_mp = 6 }), map = wide, start = start,
    mode = "rout", steps = 2, enemies = { { hex = enemyHex, kind = "combat" } },
    choices = { [1] = "103.101", [2] = "102.101" }, chart = chart, zones = zonesRet,
    through_friendly = { ["104.101"] = true },
})
eq(retFriendly.retreat_loss, 1); eq(#retFriendly.cancelled_hexes, 1)
-- 不提供选择时，多于一个合法「更远一格」候选 → choice 挂起，不替玩家决定。
local retChoice = move.retreatPath({
    unit = inf({ remaining_mp = 6 }), map = wide, start = start,
    mode = "rout", steps = 1, enemies = { { hex = enemyHex, kind = "combat" } }, chart = chart, zones = {},
})
eq(retChoice.status, "choice"); eq(retChoice.step_index, 1); eq(retChoice.at, start)
truthy(#retChoice.options >= 2)
for _, o in ipairs(retChoice.options) do eq(o.farther, true) end
-- 敌方战斗单位所在格被排除；孤将所在格允许穿过。
local mapWithNeighbors = makeMap({ minC = 103, maxC = 105, minR = 100, maxR = 102 })
local blockers = {
    { hex = "103.101", kind = "combat" }, { hex = "103.100", kind = "general" },
    { hex = "103.102", kind = "combat" }, { hex = "104.102", kind = "combat" },
    { hex = "105.101", kind = "combat" }, { hex = "104.100", kind = "combat" },
}
local step1 = move.retreatStep({
    unit = inf(), map = mapWithNeighbors, start = start, mode = "rout", remaining_mp = 6,
    enemies = { { hex = enemyHex, kind = "combat" } },
    enemy_combat_hexes = { ["103.101"] = true, ["104.102"] = true, ["103.102"] = true, ["105.101"] = true },
    chart = chart,
})
-- 以敌人 110.101 计，W/SW 被敌战斗单位封住，103.100（NW，孤将格）是唯一更远格，允许穿过。
eq(step1.status, "ok"); eq(step1.next_hex, "103.100")
-- 若撤退步入敌军战斗格或禁入地形被跳过：把 103.100 也设为战斗格，则仅剩非更远候选，需玩家选择。
local stepBlocked = move.retreatStep({
    unit = inf(), map = mapWithNeighbors, start = start, mode = "rout", remaining_mp = 6,
    enemies = { { hex = enemyHex, kind = "combat" } },
    enemy_combat_hexes = { ["103.101"] = true, ["103.100"] = true, ["103.102"] = true, ["104.102"] = true, ["105.101"] = true, ["105.102"] = true, ["104.100"] = true },
    chart = chart,
})
eq(stepBlocked.status, "ok"); eq(stepBlocked.surrender, true); eq(stepBlocked.removed, true)
-- 无路可走 → 投降移出（非地图边界，而是被敌战斗单位/禁入地形封死）。六邻格都存在且禁入。
local small = makeMap({ minC = 103, maxC = 105, minR = 100, maxR = 102, terrains = {
    ["105.101"] = "forb", ["105.102"] = "forb", ["104.102"] = "forb",
    ["103.101"] = "forb", ["103.100"] = "forb", ["104.100"] = "forb",
} })
local surr = move.retreatPath({
    unit = inf({ remaining_mp = 3 }), map = small, start = "104.101", mode = "rout", steps = 1,
    enemies = { { hex = "110.101", kind = "combat" } }, chart = chart, zones = {},
})
eq(surr.status, "ok"); eq(surr.ended, "surrendered"); eq(surr.surrendered, true); eq(surr.removed, true); eq(surr.eliminated, false)
eq(surr.retreated_hexes, 0)
-- 退到地图外：战斗单位消灭；将领下回合增援返回。
local edgeMap = makeMap({ minC = 101, maxC = 102, minR = 101, maxR = 102 })
-- 从最右下角 102.102 向 SE/E/NE 等一格出界；仍可向 NW 等图内走，故用单格地图逼出界。
local solo = makeMap({ minC = 101, maxC = 101, minR = 101, maxR = 101 })
local offInf = move.retreatPath({
    unit = inf({ remaining_mp = 3 }), map = solo, start = "101.101", mode = "rout", steps = 1,
    enemies = { { hex = "110.101", kind = "combat" } }, chart = chart, zones = {},
})
eq(offInf.status, "ok"); eq(offInf.ended, "off_map"); eq(offInf.eliminated, true); eq(offInf.removed, true); eq(offInf.general_returns_next_turn, false)
local offGen = move.retreatPath({
    unit = { id = "g1", arm = "leader", side = "blue", kind = "general", remaining_mp = 5 },
    map = solo, start = "101.101", mode = "rout", steps = 1,
    enemies = { { hex = "110.101", kind = "combat" } }, chart = chart, zones = {},
})
eq(offGen.ended, "off_map"); eq(offGen.eliminated, false); eq(offGen.general_returns_next_turn, true); eq(offGen.removed, true)
-- 撤退路径未知格边 → missing（未知格边不当平地）。
local retUnknownMap = makeMap({ minC = 103, maxC = 105, minR = 100, maxR = 102,
    edges = { ["104.101>103.101"] = { known = false }, ["104.101>103.100"] = { known = false } } })
local ru = move.retreatPath({
    unit = inf({ remaining_mp = 3 }), map = retUnknownMap, start = start, mode = "rout", steps = 1,
    enemies = { { hex = enemyHex, kind = "combat" } }, chart = chart, zones = {},
})
eq(ru.status, "missing"); eq(ru.reason, "unknown_edge")
-- 缺敌人 → missing；缺步数（畏缩）→ missing。
eq(move.retreatPath({ unit = inf(), map = wide, start = start, mode = "rout", steps = 1, chart = chart, zones = {} }).reason, "enemies_missing")
eq(move.retreatPath({ unit = inf(), map = wide, start = start, mode = "flinch", enemies = { { hex = enemyHex } }, chart = chart, zones = {} }).reason, "flinch_steps_missing")
-- 畏缩忽略 MP 代价但同样不重复格、计算离开损失。
local fl = move.retreatPath({
    unit = inf({ remaining_mp = 0 }), map = wide, start = start, mode = "flinch", steps = 1,
    enemies = { { hex = enemyHex, kind = "combat" } }, choices = { [1] = "103.101" }, chart = chart, zones = zonesRet,
})
eq(fl.status, "ok"); eq(fl.final_hex, "103.101"); eq(fl.total_cost, 2); eq(fl.remaining_mp, 0); eq(fl.retreat_loss, 1)
-- 13.2.5/13.2.6 重整阶段：无将领且距敌 <15 自动溃退；有将领可尝试恢复；距敌 >=15 不自动；寻掩护由玩家选最近非开阔。
local pg = move.pgdPhaseCheck({ phase = "reorganization", stacked_with_leader = false, distance_to_nearest_good_enemy = 10 })
eq(pg.status, "ok"); eq(pg.must_rout, true)
eq(move.pgdPhaseCheck({ phase = "reorganization", stacked_with_leader = false, distance_to_nearest_good_enemy = 16 }).must_rout, false)
eq(move.pgdPhaseCheck({ phase = "reorganization", stacked_with_leader = true, distance_to_nearest_good_enemy = 10 }).can_attempt_recovery, true)
eq(move.pgdPhaseCheck({ phase = "movement", stacked_with_leader = false, distance_to_nearest_good_enemy = 5 }).must_rout, false)
eq(move.pgdPhaseCheck({ phase = "reorganization", stacked_with_leader = false }).reason, "enemy_distance_missing")
local cov = move.seekCover({ candidates = {
    { hex = "h1", open = false, distance_to_all_enemies = 16, distance = 3 },
    { hex = "h2", open = false, distance_to_all_enemies = 18, distance = 4 },
    { hex = "h3", open = true, distance_to_all_enemies = 20, distance = 1 },
    { hex = "h4", open = false, distance_to_all_enemies = 14, distance = 1 },
} })
eq(cov.status, "ok"); eq(cov.found, true); eq(cov.target, "h1"); eq(cov.chooser, "only_nearest")
local covTie = move.seekCover({ candidates = {
    { hex = "h1", open = false, distance_to_all_enemies = 16, distance = 3 },
    { hex = "h2", open = false, distance_to_all_enemies = 18, distance = 3 },
} })
eq(covTie.status, "choice"); eq(#covTie.options, 2)
eq(move.seekCover({ candidates = {
    { hex = "h1", open = false, distance_to_all_enemies = 16, distance = 3 },
    { hex = "h2", open = false, distance_to_all_enemies = 18, distance = 3 },
}, choice = "h2" }).target, "h2")

-- 7) 13.3 强行军：资格、掷骰 MP 提升、结束士气 -6（每多一回合 -3）、行军期间 -3。
local fmUnits = {
    { id = "i1", arm = "infantry", state = "good", morale_grade = 0, formation = "column" },
    { id = "i2", arm = "infantry", state = "good", morale_grade = 0, formation = "march_column" },
    { id = "a1", arm = "artillery", state = "good", formation = "limbered" },
}
local fe = move.forcedMarchEligibility({ units = fmUnits, in_command_start = true, in_command_end = true })
eq(fe.status, "ok"); eq(fe.eligible, true); eq(#fe.infantry_ids, 2); eq(#fe.attached_artillery_ids, 1)
local feBad = move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "disorder", morale_grade = 0, formation = "column" },
}, in_command_start = true, in_command_end = true })
eq(feBad.eligible, false)
local function hasReason(res, needle)
    for _, x in ipairs(res.reasons or {}) do if string.find(x, needle, 1, true) then return true end end
    return false
end
truthy(hasReason(feBad, "not_good_order"))
local feLine = move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "good", morale_grade = 0, formation = "line" },
}, in_command_start = true, in_command_end = true })
eq(feLine.eligible, false); truthy(hasReason(feLine, "initial_mp"))
eq(move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "good", morale_grade = 1, formation = "column" },
}, in_command_start = true, in_command_end = true }).eligible, false)
eq(move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "good", formation = "column" },
}, in_command_start = true, in_command_end = true }).reason, "morale_grade_missing")
eq(move.forcedMarchEligibility({ units = fmUnits }).reason, "command_status_missing")
local feMixed = move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "good", morale_grade = 0, formation = "column", marches = true },
    { id = "i2", arm = "infantry", state = "good", morale_grade = 0, formation = "column", marches = false },
}, in_command_start = true, in_command_end = true })
eq(feMixed.eligible, false); truthy(hasReason(feMixed, "division_part_not_marching"))
-- 配属炮兵同样必须随师强行军；未声明或声明 false 均不满足一致性。
local feArtMixed = move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "good", morale_grade = 0, formation = "column", marches = true },
    { id = "a1", arm = "artillery", marches = false },
}, in_command_start = true, in_command_end = true })
eq(feArtMixed.eligible, false); truthy(hasReason(feArtMixed, "division_part_not_marching:a1"))
eq(feArtMixed.all_division_parts_march, false)
local feArtUndeclared = move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "good", morale_grade = 0, formation = "column", marches = true },
    { id = "a1", arm = "artillery" },
}, in_command_start = true, in_command_end = true })
eq(feArtUndeclared.eligible, false); truthy(hasReason(feArtUndeclared, "division_part_not_marching:a1"))
local feAllMarch = move.forcedMarchEligibility({ units = {
    { id = "i1", arm = "infantry", state = "good", morale_grade = 0, formation = "column", marches = true },
    { id = "a1", arm = "artillery", marches = true },
}, in_command_start = true, in_command_end = true })
eq(feAllMarch.eligible, true); eq(feAllMarch.all_division_parts_march, true)
local fg = move.forcedMarchGain({ announced = true, die = 5 })
eq(fg.status, "ok"); eq(fg.mp_bonus, 5)
eq(move.forcedMarchGain({ announced = false, die = 5 }).reason, "forced_march_not_announced")
eq(move.forcedMarchGain({ announced = true }).reason, "forced_march_die_missing")
eq(move.forcedMarchGain({ announced = true, die = 7 }).status, "invalid")
local fmm = move.forcedMarchMorale({ dice = 65, leader_morale_bonus = 2, consecutive_turns = 1 })
eq(fmm.status, "ok"); eq(fmm.march_penalty, -6); eq(fmm.modifier, -4)
local fmm2 = move.forcedMarchMorale({ dice = 65, leader_morale_bonus = 2, consecutive_turns = 3 })
eq(fmm2.march_penalty, -12); eq(fmm2.modifier, -10)
eq(move.forcedMarchMorale({ dice = 65, consecutive_turns = 1 }).reason, "leader_morale_bonus_missing")
eq(move.forcedMarchMorale({ leader_morale_bonus = 2 }).reason, "forced_march_dice_missing")
local fmmStack = move.forcedMarchMorale({ dice = 65, leader_morale_bonus = 0, consecutive_turns = 1,
    stack = { { id = "u1", morale = 55, state = "good" } } })
eq(fmmStack.status, "ok"); truthy(fmmStack.morale_result); truthy(fmmStack.morale_event_id)
eq(move.forcedMarchDuringModifier({ marching = true }).modifier, -3)
eq(move.forcedMarchDuringModifier({ marching = false }).modifier, 0)
eq(move.forcedMarchDuringModifier({}).reason, "marching_flag_missing")

-- 8) 14 LOS：只记录玩家判断，不自动计算。
eq(move.recordLOS({ observer = "u1", target = "u2" }).reason, "los_player_decision_missing")
eq(move.recordLOS({ judgement = "yes" }).reason, "los_judgement_must_be_boolean")
local los = move.recordLOS({ observer = "u1", target = "u2", judgement = false })
eq(los.status, "ok"); eq(los.los, false); eq(los.decided_by, "player"); eq(los.automatic, false)

print("move PASS")
