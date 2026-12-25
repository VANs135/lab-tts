-- 4.16/12.7 通用阵型地形：森林与沼泽进入只付地形代价并自动转通用阵型，
-- 离开另付 12.2 的阵型变更代价；4.11.2/4.15.2 只收结阵单位；4.11.4/4.15.4
-- 炮兵须经道路或小路且不得在格内架设。
dofile("dist/moscowa/Global.lua")
local m = LAB.title_movement
assert(type(m.stepCost) == "function", "stepCost not exported")
assert(m.isGeneralOrderTerrain("Forest") and m.isGeneralOrderTerrain("Marsh"))
assert(m.isGeneralOrderTerrain("Church") and not m.isGeneralOrderTerrain("Clear"))

local cells = {
    ["901.000"] = { hex = "901.000", terrain = "Clear" },
    ["902.000"] = { hex = "902.000", terrain = "Forest" },
    ["903.000"] = { hex = "903.000", terrain = "Clear" },
    ["904.000"] = { hex = "904.000", terrain = "Marsh" },
    ["905.000"] = { hex = "905.000", terrain = "Church" },
}
local edges = {}
local function link(a, b, over)
    local e = { known = true, side = "E", slope = 0, river = 0, stream = 0, bridge = 0,
        ferry = 0, road = 0, path = 0 }
    for k, v in pairs(over or {}) do e[k] = v end
    edges[a .. ">" .. b] = e
end
link("901.000", "902.000")
link("902.000", "903.000")
link("901.000", "904.000")
link("901.000", "905.000")
link("905.000", "901.000")
local map = {
    terrain = function(h) return cells[h] end,
    crossing = function(a, b) return edges[a .. ">" .. b] end,
}
local function unit(arm, hex, formation, state, echelon)
    return { id = "u-" .. arm, hex = hex, arm = arm, side = "FR", state = state or "good",
        formation = formation or "column", facing = "E", points = 4, remaining_mp = 12,
        echelon = echelon }
end

-- 步兵纵队进森林：3 点地形代价，进入通用阵型不加价。
local cost, why = m.stepCost(LAB, map, unit("infantry", "901.000"), "901.000", "902.000", {})
assert(cost == 3, "infantry into forest: " .. tostring(cost) .. " " .. tostring(why))
-- 出森林回平地：平地 1 点 + 步兵变阵 1 点（12.2）。
cost, why = m.stepCost(LAB, map, unit("infantry", "902.000"), "902.000", "903.000", {})
assert(cost == 2, "infantry out of forest: " .. tostring(cost) .. " " .. tostring(why))
-- 平地内移动不加变阵价。
cost, why = m.stepCost(LAB, map, unit("infantry", "903.000"), "903.000", "903.000", {})
assert(cost == nil, "same hex must not be a legal step")
-- 骑兵进森林：7 点；出森林：1 + 3 = 4。
cost = m.stepCost(LAB, map, unit("cavalry", "901.000", "line"), "901.000", "902.000", {})
assert(cost == 7, "cavalry into forest: " .. tostring(cost))
cost = m.stepCost(LAB, map, unit("cavalry", "902.000", "column"), "902.000", "903.000", {})
assert(cost == 4, "cavalry out of forest: " .. tostring(cost))

-- 散兵、混乱、PGD 不得进入森林（4.15.2）。
for _, bad in ipairs({ { "cavalry", "skirmish", "good" }, { "infantry", "line", "disorder" },
    { "infantry", "line", "pgd" } }) do
    local c, r = m.stepCost(LAB, map, unit(bad[1], "901.000", bad[2], bad[3]), "901.000", "902.000", {})
    assert(c == nil and r == "title_general_order_terrain_requires_formed_unit",
        "formed-only gate: " .. tostring(bad[1]) .. "/" .. tostring(bad[2]) .. " -> " .. tostring(r))
end

-- 炮兵：无道路不得进入；放列状态不得进入（不得架设）；经小路按小路行。
cost, why = m.stepCost(LAB, map, unit("artillery", "901.000", "limbered"), "901.000", "902.000", {})
assert(cost == nil and why == "title_artillery_terrain_requires_road", "artillery needs road: " .. tostring(why))
cost, why = m.stepCost(LAB, map, unit("artillery", "901.000", "unlimbered"), "901.000", "902.000", {})
assert(cost == nil and why == "title_artillery_cannot_unlimber_in_terrain", "artillery unlimbered: " .. tostring(why))
edges["901.000>902.000"].path = 1
cost, why = m.stepCost(LAB, map, unit("artillery", "901.000", "limbered"), "901.000", "902.000", {})
assert(cost == 0.75, "artillery by path: " .. tostring(cost) .. " " .. tostring(why))
edges["901.000>902.000"].road = 1
cost, why = m.stepCost(LAB, map, unit("artillery", "901.000", "limbered"), "901.000", "902.000", {})
assert(cost == 0.5, "artillery by road: " .. tostring(cost) .. " " .. tostring(why))
-- 挂车炮兵出通用阵型地形不付变阵代价（12.7.2）。
cost, why = m.stepCost(LAB, map, unit("artillery", "902.000", "limbered"), "902.000", "903.000", {})
assert(cost == 1, "limbered artillery out of forest: " .. tostring(cost) .. " " .. tostring(why))

-- 沼泽与森林同口径。特殊建筑（4.10）：教堂步兵可进、代价 2；骑兵与炮兵
-- 移动表写 NP，属规则明确禁止（脚注 5 只允许经道路或小路通过、不得停留）。
cost = m.stepCost(LAB, map, unit("infantry", "901.000"), "901.000", "904.000", {})
assert(cost == 3, "infantry into marsh: " .. tostring(cost))
cost, why = m.stepCost(LAB, map, unit("infantry", "901.000"), "901.000", "905.000", {})
assert(cost == 2, "infantry into church: " .. tostring(cost) .. " " .. tostring(why))
-- 特殊建筑不要求结阵（4.10 无此条），散兵与混乱单位的准入由堆叠列另行判定。
cost, why = m.stepCost(LAB, map, unit("cavalry", "901.000", "line"), "901.000", "905.000", {})
assert(cost == nil and why == "title_terrain_not_permitted", "cavalry into church: " .. tostring(why))
cost, why = m.stepCost(LAB, map, unit("artillery", "901.000", "limbered"), "901.000", "905.000", {})
assert(cost == nil and why == "title_terrain_not_permitted", "artillery into church: " .. tostring(why))
-- 出特殊建筑回平地：地形 1 点 + 步兵变阵 1 点。
cost, why = m.stepCost(LAB, map, unit("infantry", "905.000"), "905.000", "901.000", {})
assert(cost == 2, "infantry out of church: " .. tostring(cost) .. " " .. tostring(why))

-- 完整 context：堆叠列随地形切换（森林 10 点通用阵型，平地 18 点纵队）。
local ctx = m.context(LAB, { from = "901.000", to = "902.000" }, unit("infantry", "901.000"),
    { map = map, zones = {}, enemy_combat_hexes = {}, existing_units = {} })
assert(ctx.ok ~= false, tostring(ctx.reason))
assert(ctx.stacking.chart.terrains.Forest.max_points == 10,
    "forest stacking column: " .. tostring(ctx.stacking.chart.terrains.Forest.max_points))
ctx = m.context(LAB, { from = "903.000", to = "903.000" }, unit("infantry", "903.000"),
    { map = map, zones = {}, enemy_combat_hexes = {}, existing_units = {} })
assert(ctx.ok == false, "same-hex step must not produce a context")
-- 特殊建筑列：任意 1 个营或 6 点通用阵型（4.10.2），不套用平地的 18 点。
ctx = m.context(LAB, { from = "901.000", to = "905.000" }, unit("infantry", "901.000"),
    { map = map, zones = {}, enemy_combat_hexes = {}, existing_units = {} })
assert(ctx.ok ~= false, tostring(ctx.reason))
assert(ctx.stacking.chart.terrains.Church.max_points == 6,
    "church stacking column: " .. tostring(ctx.stacking.chart.terrains.Church.max_points))
-- 专规 4.7：任何单位不能进入水库格（Reservoir/Mill，#166 维护者指定的 5 格）。
-- 明文禁止按无效处理（hardReject），不是待核；两格横队的另一格压水库格同样禁止。
cells["906.000"] = { hex = "906.000", terrain = "Reservoir/Mill" }
link("901.000", "906.000")
link("903.000", "906.000")
link("901.000", "903.000")
for _, arm in ipairs({ "infantry", "cavalry", "artillery", "leader" }) do
    local c, r = m.stepCost(LAB, map, unit(arm, "901.000", arm == "cavalry" and "line" or "column"),
        "901.000", "906.000", {})
    assert(c == nil and r == "title_terrain_not_permitted",
        "reservoir entry must be forbidden for " .. arm .. ": " .. tostring(r))
end
local ctxR = m.context(LAB, { from = "901.000", to = "906.000" }, unit("infantry", "901.000"),
    { map = map, zones = {}, enemy_combat_hexes = {}, existing_units = {} })
assert(ctxR.ok == false and ctxR.kind == "invalid" and ctxR.reason == "title_terrain_not_permitted",
    "reservoir context must be invalid, not missing: " .. tostring(ctxR.kind) .. "/" .. tostring(ctxR.reason))
-- 盘面拒收提示要带条号：entryDenied 对水库格给 4.7，对普通格返回 nil。
local denied = m.entryDenied(LAB, map, "906.000")
assert(type(denied) == "table" and denied.rule == "4.7", "reservoir entry denial carries rule 4.7")
assert(denied.message:find("4.7", 1, true) ~= nil, "denial message cites 4.7")
assert(m.entryDenied(LAB, map, "901.000") == nil, "ordinary hex is not denied")
-- 两格横队平移：落点平地、另一格压水库 → 同样禁止。
local lineUnit = unit("infantry", "901.000", "line")
lineUnit.cells = 2
cost, why = m.stepCost(LAB, map, lineUnit, "901.000", "903.000", { cells_after = { "903.000", "906.000" } })
assert(cost == nil and why == "title_terrain_not_permitted",
    "two-hex line astride reservoir must be forbidden: " .. tostring(why))
print("PASS general order terrain: 4.16/12.7 entry and exit costs, formed-only gate, artillery road rule, stacking column, 4.7 reservoir forbidden")