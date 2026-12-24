-- 合成数据测试：通规 9、12（formation.lua）。不依赖作品文件。
local f = dofile("core/an_xxx/rules/formation.lua")
local function eq(actual, expected, msg)
    if actual ~= expected then error((msg or "assert eq failed") .. ": got=" .. tostring(actual) .. " expected=" .. tostring(expected), 2) end
end
local function truthy(v, msg) if not v then error(msg or "expected truthy", 2) end end
local function findV(res, kind)
    for _, v in ipairs(res.violations or {}) do if v.kind == kind then return v end end
    return nil
end

-- 朝向类型与合法性。
eq(f.facingType("column"), "edge"); eq(f.facingType("march_column"), "edge")
eq(f.facingType("line"), "vertex"); eq(f.facingType("skirmish"), "vertex")
eq(f.facingType("square"), "all_around"); eq(f.facingType("disorder"), "all_around")
eq(f.facingType("pgd"), "all_around"); eq(f.facingType("limbered"), "edge")
eq(f.checkFacing({ formation = "column", facing = "NW" }).status, "ok")
eq(f.checkFacing({ formation = "column", facing = { edges = { "NW", "W" } } }).reason, "edge_facing_requires_one_edge")
eq(f.checkFacing({ formation = "line", facing = "NW" }).reason, "vertex_facing_requires_two_edges")
eq(f.checkFacing({ formation = "line", facing = { edges = { "NW", "NE" } } }).status, "ok")
eq(f.checkFacing({ formation = "square" }).all_around, true)
eq(f.checkFacing({ formation = "column" }).reason, "facing_missing")
eq(f.checkFacing({ formation = "line", facing = { edges = {} } }).reason, "vertex_facing_requires_two_edges")
-- 堆叠朝向：最上方明确朝向战斗单位决定；将领不计；都不明确时按纵队。
local sf = f.stackFacing({ { id = "leader", arm = "leader", facing = "E" }, { id = "i1", arm = "infantry", formation = "line", facing = { edges = { "E", "SE" } } } })
eq(sf.unit_id, "i1"); eq(sf.formation, "line"); eq(sf.ambiguous_facing, false)
sf = f.stackFacing({ { id = "leader", arm = "leader", facing = "W" }, { id = "i1", arm = "infantry", facing = "E" } })
eq(sf.ambiguous_facing, true); eq(sf.assumed_formation, "column"); eq(sf.facing, "E")
eq(f.stackFacing({ { id = "i1", arm = "infantry" } }).facing_unresolved, true)

-- 变阵消耗表：步兵 1、炮兵 2（牵引需掷骰）、骑兵 3；骑兵 90° 回旋 1 MP。
local chart = { rows = {
    { unit_type = "步兵", cost = "1" },
    { unit_type = "炮兵(18.2)", cost = "2^1" },
    { unit_type = "骑兵", cost = "3^2" },
}, footnotes = { "炮兵变为牵引须掷一骰查炮兵牵引表", "骑兵使用90度回旋消耗1MP" } }
local costs = f.costChart(chart)
eq(costs.infantry, 1); eq(costs.artillery, 2); eq(costs.cavalry, 3); eq(costs.artillery_limber_requires_roll, true)
eq(f.changeCost({ arm = "infantry", from = "line", to = "column", chart = chart }).cost, 1)
eq(f.changeCost({ arm = "cavalry", from = "line", to = "column", quarter_turn = true, chart = chart }).cost, 1)
-- 12.3.7 / 12.6.4.3：盘面给了格数与兵力就自动认连半回旋，1MP；每格超过 4 点不成立。
local qtr = f.changeCost({ arm = "cavalry", from = "line", to = "column", cells = 2, points = 7, chart = chart })
eq(qtr.cost, 1); eq(qtr.quarter_turn, true); eq(qtr.reason, "quarter_turn")
local qtrBack = f.changeCost({ arm = "cavalry", from = "column", to = "line", cells = 3, points = 11, chart = chart })
eq(qtrBack.cost, 1); eq(qtrBack.quarter_turn, true)
eq(f.changeCost({ arm = "cavalry", from = "line", to = "column", cells = 2, points = 9, chart = chart }).reason,
   "quarter_turn_exceeds_4_points_per_cell")
-- 单格骑兵横队↔纵队不是连半回旋，按阵型改变消耗表 3MP。
local singleCav = f.changeCost({ arm = "cavalry", from = "line", to = "column", cells = 1, points = 4, chart = chart })
eq(singleCav.cost, 3); eq(singleCav.quarter_turn, nil)
eq(f.changeCost({ arm = "infantry", from = "line", to = "line", chart = chart }).cost, 0)
eq(f.changeCost({ arm = "infantry", from = "line", to = "disorder", involuntary = true, chart = chart }).cost, 0)
local art = f.changeCost({ arm = "artillery", from = "limbered", to = "unlimbered", chart = chart })
eq(art.cost, 2); eq(art.requires_limber_roll, false)
local limber = f.changeCost({ arm = "artillery", from = "unlimbered", to = "limbered", chart = chart })
eq(limber.cost, 2); eq(limber.requires_limber_roll, true)
eq(f.changeCost({ arm = "infantry", from = "line", to = "column" }).status, "missing")

-- 12.3.6：多格阵型之间直接变阵，占格数不同时在变阵价之外另付延展/收缩通过地形的成本。
-- 原文例：2 格横队骑兵 → 3 格连纵队 = 延展 1 + 连半回旋 1 = 2MP。
local combined = f.changeCost({ arm = "cavalry", from = "line", to = "column",
    cells_from = 2, cells_to = 3, extend_cost_total = 1, points = 7, chart = chart })
eq(combined.status, "ok"); eq(combined.cost, 2); eq(combined.formation_cost, 1)
eq(combined.extension_cost, 1); eq(combined.extension_cells, 1)
-- 3 格横队步兵收缩到 1 格：变阵 1 + 收缩通过 2 格地形成本 2 = 3
local shrink = f.changeCost({ arm = "infantry", from = "line", to = "column",
    cells_from = 3, cells_to = 1, extend_cost_total = 2, chart = chart })
eq(shrink.cost, 3); eq(shrink.extension_cost, 2)
-- 只延展不换阵：只收通过地形那一笔
local grow = f.changeCost({ arm = "cavalry", from = "line", to = "line",
    cells_from = 2, cells_to = 3, extend_cost_total = 1, chart = chart })
eq(grow.reason, "extend_or_contract"); eq(grow.cost, 1); eq(grow.formation_cost, 0)
-- 格数变了但没给成本：明确报缺，不拿 0 顶
eq(f.changeCost({ arm = "cavalry", from = "line", to = "column", cells_from = 2, cells_to = 3,
    chart = chart }).reason, "extension_terrain_cost_missing")
-- 12.3.6 道路纵队脱离：2/3/4 格分别额外 +1/2、+1、+1 1/2 MP
local road3 = f.changeCost({ arm = "cavalry", from = "march_column", to = "column",
    cells_from = 3, cells_to = 1, extend_cost_total = 2, chart = chart })
eq(road3.road_column_exit, 1); eq(road3.cost, 6)
local road2 = f.changeCost({ arm = "infantry", from = "march_column", to = "column",
    cells_from = 2, cells_to = 1, extend_cost_total = 1, chart = chart })
eq(road2.road_column_exit, 0.5); eq(road2.cost, 2.5)
local road4 = f.changeCost({ arm = "infantry", from = "march_column", to = "line",
    cells_from = 4, cells_to = 1, extend_cost_total = 3, chart = chart })
eq(road4.road_column_exit, 1.5); eq(road4.cost, 5.5)
-- 留在多格道路纵队里只延展，不算脱离
eq(f.changeCost({ arm = "infantry", from = "march_column", to = "march_column",
    cells_from = 3, cells_to = 4, extend_cost_total = 1, chart = chart }).road_column_exit, 0)
print("PASS 12.3.6 combined formation change and road column exit")
local emptyChart, emptyErr = f.costChart({ rows = {} })
eq(emptyChart, nil); eq(emptyErr, "formation_cost_chart_empty")
eq(f.changeCost({ arm = "infantry", from = "line", to = "column", chart = { rows = {} } }).reason, "formation_cost_chart_empty")

-- 阵型合法性：地形许可（非开阔缺允许表 → missing，不默认允许）。
local open = "open"
local forest = { name = "forest", allowed_formations = { "column", "skirmish", "disorder", "pgd" } }
local noData = { name = "village" }
local function vf(spec) return f.validateFormation(spec) end
-- 步兵纵队单格合法；两格违规。
eq(vf({ arm = "infantry", formation = "column", strength = 4, cells = 1, terrain = open }).status, "ok")
truthy(findV(vf({ arm = "infantry", formation = "column", strength = 4, cells = 2, terrains = { open, open } }), "column_infantry_single_cell"))
-- 骑兵纵队 ceil(strength/4) 格。
eq(vf({ arm = "cavalry", formation = "column", strength = 5, cells = 2, terrains = { open, open } }).status, "ok")
truthy(findV(vf({ arm = "cavalry", formation = "column", strength = 5, cells = 1, terrain = open }), "cavalry_column_cells_too_few"))
-- 步兵横队 2 格至少 5 点。
eq(vf({ arm = "infantry", formation = "line", strength = 5, cells = 2, terrains = { open, open } }).status, "ok")
truthy(findV(vf({ arm = "infantry", formation = "line", strength = 4, cells = 2, terrains = { open, open } }), "line_infantry_two_cells_requires_5"))
-- 骑兵横队最多 ceil(strength/4) 格。
eq(vf({ arm = "cavalry", formation = "line", strength = 5, cells = 2, terrains = { open, open } }).status, "ok")
truthy(findV(vf({ arm = "cavalry", formation = "line", strength = 4, cells = 2, terrains = { open, open } }), "line_cavalry_cells_exceed_max"))
-- 方阵：仅步兵单格，至少 3 点；不足自愿违规、非自愿即混乱。
eq(vf({ arm = "infantry", formation = "square", strength = 4, cells = 1, terrain = open }).status, "ok")
truthy(findV(vf({ arm = "infantry", formation = "square", strength = 2, cells = 1, terrain = open }), "square_requires_3_infantry_points"))
local sq = vf({ arm = "infantry", formation = "square", strength = 2, cells = 1, terrain = open, nonvoluntary = true })
eq(sq.immediate_disorder, true); truthy(findV(sq, "square_below_minimum_nonvoluntary"))
truthy(findV(vf({ arm = "cavalry", formation = "square", strength = 4, cells = 1, terrain = open }), "square_requires_infantry"))
-- 散兵：资格、格数；步兵 <=3 一格、>=4 两格；骑兵始终两格。
eq(vf({ arm = "infantry", formation = "skirmish", strength = 3, cells = 1, terrain = open, skirmish_capable = true }).status, "ok")
truthy(findV(vf({ arm = "infantry", formation = "skirmish", strength = 3, cells = 2, terrains = { open, open }, skirmish_capable = true }), "skirmish_infantry_cells_invalid"))
truthy(findV(vf({ arm = "infantry", formation = "skirmish", strength = 4, cells = 1, terrain = open, skirmish_capable = true }), "skirmish_infantry_cells_invalid"))
eq(vf({ arm = "cavalry", formation = "skirmish", strength = 4, cells = 2, terrains = { open, open }, skirmish_capable = true }).status, "ok")
truthy(findV(vf({ arm = "cavalry", formation = "skirmish", strength = 4, cells = 1, terrain = open, skirmish_capable = true }), "skirmish_cavalry_always_two_cells"))
truthy(findV(vf({ arm = "infantry", formation = "skirmish", strength = 3, cells = 1, terrain = open, skirmish_capable = false }), "not_skirmish_capable"))
eq(vf({ arm = "infantry", formation = "skirmish", strength = 3, cells = 1, terrain = open }).reason, "skirmish_capability_missing")
-- 行军队列：最小呈现形式 + 每格 4 点步骑 / 炮兵每点（连）1 格并须挂车。
eq(vf({ arm = "infantry", formation = "march_column", strength = 8, cells = 2, terrains = { open, open }, presentation_is_minimum = true }).status, "ok")
truthy(findV(vf({ arm = "infantry", formation = "march_column", strength = 8, cells = 2, terrains = { open, open }, presentation_is_minimum = false }), "march_column_requires_minimum_presentation"))
truthy(findV(vf({ arm = "infantry", formation = "march_column", strength = 8, cells = 1, terrain = open, presentation_is_minimum = true }), "march_column_cells_mismatch"))
eq(vf({ arm = "artillery", formation = "march_column", strength = 1, cells = 1, terrain = open, presentation_is_minimum = true, artillery_state = "limbered" }).status, "ok")
truthy(findV(vf({ arm = "artillery", formation = "march_column", strength = 1, cells = 1, terrain = open, presentation_is_minimum = true, artillery_state = "unlimbered" }), "march_column_requires_limbered_artillery"))
-- 炮兵阵型只能用 limbered/unlimbered，不能用 column/line。
truthy(findV(vf({ arm = "artillery", formation = "column", strength = 1, cells = 1, terrain = open }), "artillery_form_uses_limbered_unlimbered"))
eq(vf({ arm = "artillery", formation = "limbered", strength = 1, cells = 1, terrain = open }).status, "ok")
-- 混乱/PGD 必须收缩为单格；由拥有者选格。
truthy(findV(vf({ arm = "infantry", formation = "disorder", strength = 5, cells = 2 }), "disorder_must_contract_to_single_cell"))
eq(vf({ arm = "infantry", formation = "disorder", strength = 5, cells = 1 }).status, "ok")
-- 地形许可：森林禁止横队；缺许可表 missing。
truthy(findV(vf({ arm = "infantry", formation = "line", strength = 5, cells = 1, terrain = forest }), "terrain_forbids_formation"))
eq(vf({ arm = "infantry", formation = "column", strength = 4, cells = 1, terrain = forest }).status, "ok")
eq(vf({ arm = "infantry", formation = "line", strength = 5, cells = 1, terrain = noData }).reason, "terrain_allowed_formations_missing")
eq(vf({ arm = "infantry", formation = "line", strength = 5, cells = 1 }).reason, "terrain_missing")
-- 多格阵型逐格检查地形；格数不足地形数据 missing。
truthy(findV(vf({ arm = "infantry", formation = "line", strength = 5, cells = 2, terrain = nil, terrains = { open, forest } }), "terrain_forbids_formation"))
eq(vf({ arm = "infantry", formation = "line", strength = 5, cells = 2, terrains = { open } }).reason, "cell_terrains_missing")

-- 移动力配额与 ½ 进位。
eq(f.movementAllowance({ base_mp = 5, state = "good" }).allowance, 5)
eq(f.movementAllowance({ base_mp = 5, state = "disorder" }).allowance, 3, "2.5 round half up 3")
eq(f.movementAllowance({ base_mp = 4, state = "disorder" }).allowance, 2)
eq(f.movementAllowance({ base_mp = 4, state = "pgd" }).allowance, 6)
eq(f.movementAllowance({ state = "good" }).reason, "base_mp_missing")
eq(f.halveRemaining(5).remaining_mp, 3); eq(f.halveRemaining(4).remaining_mp, 2)
eq(f.halveRemaining(-1).reason, "remaining_mp_missing")

-- 每格附加 MP：横队步兵 +1、多格横队骑兵 +1、方阵 +1、PGD 不可自愿移动。
eq(f.movementSurcharge({ arm = "infantry", formation = "line" }).surcharge_per_hex, 1)
eq(f.movementSurcharge({ arm = "cavalry", formation = "line", cells = 2 }).surcharge_per_hex, 1)
eq(f.movementSurcharge({ arm = "cavalry", formation = "line", cells = 1 }).surcharge_per_hex, 0)
eq(f.movementSurcharge({ arm = "infantry", formation = "square" }).surcharge_per_hex, 1)
eq(f.movementSurcharge({ arm = "infantry", formation = "column" }).surcharge_per_hex, 0)
eq(f.movementSurcharge({ arm = "infantry", formation = "pgd" }).reason, "pgd_cannot_voluntarily_move")
eq(f.movementSurcharge({ arm = "infantry", formation = "line", old_guard = true }).surcharge_per_hex, 1)

-- 士气修正：方阵 +6（approach 除外）、行军队列 -12、混乱 -3、PGD -6、强行军 -3。
eq(f.moraleModifier({ formation = "square" }).modifier, 6)
eq(f.moraleModifier({ formation = "square", purpose = "approach" }).modifier, 0)
eq(f.moraleModifier({ formation = "march_column" }).modifier, -12)
eq(f.moraleModifier({ state = "disorder" }).modifier, -3)
eq(f.moraleModifier({ state = "pgd" }).modifier, -6)
eq(f.moraleModifier({ formation = "column", state = "good", forced_march = true }).modifier, -3)
eq(f.nextStateOnFailure("good"), "disorder"); eq(f.nextStateOnFailure("disorder"), "pgd"); eq(f.nextStateOnFailure("pgd"), "pgd")

-- 多格阵型混乱/PGD 收缩：未选格时需拥有者选择；选定后非自愿无机会反应。
local ct = f.contractToSingleCell({ state = "disorder", cells = { "h1", "h2" } })
eq(ct.needs_owner_choice, true); eq(ct.involuntary, true); eq(ct.opportunity_reaction, false)
ct = f.contractToSingleCell({ state = "pgd", cells = { "h1", "h2" }, chosen_cell = "h2" })
eq(ct.cell, "h2"); eq(ct.cells[1], "h2")
eq(f.contractToSingleCell({ state = "disorder", cells = { "h1", "h2" }, chosen_cell = "h3" }).reason, "chosen_cell_not_in_cells")
eq(f.contractToSingleCell({ state = "good", cells = { "h1" } }).reason, "not_disorder_or_pgd")

-- 限制摘要。
local r1 = f.restrictions("march_column", "good")
eq(r1.can_fire, false); eq(r1.can_assault, false); eq(r1.can_charge, false); eq(r1.has_zone, false); eq(r1.auto_retreat_when_assaulted, true)
local r2 = f.restrictions("column", "pgd")
eq(r2.can_voluntary_move, false); eq(r2.has_zone, false)
local r3 = f.restrictions("square", "good")
eq(r3.zone_all_directions, true); eq(r3.has_zone, true)

-- 12.6.3：两格横队的受击面。横队朝格角，每个格两条前方边（和单格横队一样），
-- 两格合计 4 前、4 后，沿轴向的两个端边是侧翼，10 条外露边全部分完。
local ld = f.lineDefenseSides({ axis = "E", facing = "NE", cells = 2 })
eq(ld.status, "ok")
eq(#ld.front, 4)
eq(ld.front[1].cell, "a"); eq(ld.front[1].side, "NE")
eq(ld.front[2].cell, "a"); eq(ld.front[2].side, "NW")
eq(ld.front[3].cell, "b"); eq(ld.front[3].side, "NE")
eq(ld.front[4].cell, "b"); eq(ld.front[4].side, "NW")
eq(#ld.rear, 4)
eq(ld.rear[1].side, "SW"); eq(ld.rear[2].side, "SE")
eq(ld.rear[3].side, "SW"); eq(ld.rear[4].side, "SE")
eq(#ld.flank, 2); eq(ld.flank[1].side, "W"); eq(ld.flank[2].side, "E")
eq(ld.oblique, nil)
-- 给了两条边：必须夹出同一个角
local ld2 = f.lineDefenseSides({ axis = "E", facing = { edges = { "SE", "SW" } }, cells = 2 })
eq(ld2.status, "ok"); eq(#ld2.front, 4)
eq(ld2.front[1].side, "SE"); eq(ld2.front[2].side, "SW")
eq(ld2.rear[1].side, "NW"); eq(ld2.rear[2].side, "NE")
-- 两条边相隔 120° 不构成一个角
eq(f.lineDefenseSides({ axis = "E", facing = { edges = { "NE", "SW" } }, cells = 2 }).reason,
   "line_facing_edges_not_adjacent")
-- 朝向落在轴上时两格是前后排，不是横队
eq(f.lineDefenseSides({ axis = "E", facing = "E", cells = 2 }).reason, "line_facing_parallel_to_axis")
eq(f.lineDefenseSides({ axis = "E", facing = "NE", cells = 1 }).reason, "line_defense_sides_requires_two_cells")

print("formation PASS")

-- 12.6.3 单格横队：2 前 / 2 后 / 2 侧（朝格角，两侧是剩下的两条边）
local one = f.lineSides({ cells = 1, facing = { edges = { "NE", "NW" } } })
eq(one.status, "ok"); eq(#one.front, 2); eq(#one.rear, 2); eq(#one.flank, 2)
eq(one.front[1].side, "NE"); eq(one.front[2].side, "NW")
eq(one.flank[1].side, "E"); eq(one.flank[2].side, "W")
-- 单格只给一条边定不出格角，交回数据层补两条
eq(f.lineSides({ cells = 1, facing = "NE" }).reason, "line_facing_edges_ambiguous")
-- 12.6.6.1 村庄、农舍、房屋格内的横队没有侧翼，侧翼视同前方
local vil = f.lineSides({ cells = 2, axis = "E", facing = "NE", terrain = "Village" })
eq(vil.status, "ok"); eq(#vil.flank, 0); eq(#vil.front, 6); eq(vil.no_flank, true)
local vil1 = f.lineSides({ cells = 1, facing = { edges = { "NE", "NW" } }, terrain = { name = "Village" } })
eq(#vil1.flank, 0); eq(#vil1.front, 4)
-- 12.6.2 / 12.6.3 多格横队：每格 2 前 2 后，侧翼只剩两端两条（三格即 6 前 / 6 后 / 2 侧）
local three = f.lineSides({ cells = 3, axis = "E", facing = "NE" })
eq(three.status, "ok"); eq(#three.front, 6); eq(#three.rear, 6); eq(#three.flank, 2)
eq(three.labels[3], "c"); eq(three.flank[1].cell, "a"); eq(three.flank[2].cell, "c")
eq(three.flank[1].side, "W"); eq(three.flank[2].side, "E")
eq(f.lineSides({ cells = 7, axis = "E", facing = "NE" }).reason, "line_sides_too_many_cells")
eq(f.lineSides({ cells = 3, axis = "E", facing = "NE", labels = { "a", "b" } }).reason,
   "line_sides_labels_mismatch")
-- 12.6.6 防御侧翼：侧翼格是相邻友军横队的前方格时按前方格边处理
eq(f.refusedFlank({ side = "W", friend_front = { { side = "E" } } }).refused, true)
eq(f.refusedFlank({ side = "W", friend_front = { { side = "NE" }, { side = "NW" } } }).refused, false)
