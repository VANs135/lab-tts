-- T21 与专规 4.18、4.18.1：跳弹终止地形与上／下坡边**端到端**接入通规 18.9 跳弹节点。
-- 数据全部自造：地图用 titles/moscowa/rules/fixtures/ricochet_map.lua（800 段虚构格号），
-- 地形语义用 titles/moscowa/tables/terrain.lua；射击表与目标是本地合成的最小表。
-- 不含原始地图资料、真实表卡数值或算子 GUID。
local MapView = dofile("titles/moscowa/rules/fixtures/map_view.lua")
local rawMap = dofile("titles/moscowa/rules/fixtures/ricochet_map.lua")
local terrainData = dofile("titles/moscowa/tables/terrain.lua")
local fire = dofile("core/an_xxx/engine/fire.lua")
local shooting = dofile("core/an_xxx/rules/shooting.lua")({ fire = fire })
local artillery = dofile("core/an_xxx/rules/artillery.lua")({ fire = fire, shooting = shooting })
local build = dofile("titles/moscowa/rules/ricochet.lua")

local area = MapView.view(rawMap)
local ricochet = build({ area = area, terrain = terrainData, core = artillery })

local function eq(got, want, msg)
    assert(got == want, (msg or "断言") .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function yes(value, msg) assert(value, msg) end

-- ⓪ 注入契约：缺地图视图／地形数据／通规跳弹接口必须在装配时报错，不得静默降级
yes(not pcall(function() return build({ terrain = terrainData, core = artillery }) end),
    "缺地图视图时必须报错")
yes(not pcall(function() return build({ area = area, core = artillery }) end),
    "缺地形数据时必须报错")
yes(not pcall(function() return build({ area = area, terrain = terrainData }) end),
    "缺通规跳弹接口时必须报错")

-- ① 4.18 终止地形：森林／沼泽／灌木／特殊建筑／大多面堡；跳入该格即终止（可跳入不可续跳）
local forest = ricochet.trajectory({ hexes = { "801.001", "801.002" }, from = "800.001" })
eq(forest.status, "ok", "已标格边与地形应给出结论")
eq(forest.trajectory[1].terrain_stops, false, "801.001 是平地：不在 4.18 清单内，不终止")
eq(forest.trajectory[2].terrain, "Forest", "地形代码取自作品格库")
eq(forest.trajectory[2].stops_ricochet, true, "4.18 森林格终止跳弹")
eq(forest.trajectory[2].stop_reasons[2], "terrain", "终止原因：地形")
eq(forest.trajectory[2].stop_rules, "4.18.1+4.18", "森林格 + 上行坡边两条都登记（按命中顺序拼接）")
eq(forest.stops_at, 2, "终止格序号")
eq(forest.stop_hex, "801.002", "终止格号")

local marsh = ricochet.trajectory({ hexes = { "802.001", "802.002" }, from = "800.001" })
eq(marsh.status, "ok", "常规斜坡下行进入沼泽：方向已标")
eq(marsh.trajectory[2].terrain, "Marsh")
eq(marsh.trajectory[2].terrain_stops, true, "4.18 沼泽格本可终止")
eq(marsh.trajectory[2].shadow, true, "4.18.1 下行斜坡边产生阴影格")
eq(marsh.trajectory[2].stop_suppressed_by_shadow, true, "阴影优先：明文直接穿过、不产生影响")
eq(marsh.trajectory[2].suppressed_stop_rules, "4.18", "被让位的终止条号仍登记")
eq(marsh.trajectory[2].stops_ricochet, false, "阴影优先时不停下弹道")
eq(marsh.shadow_hexes[1], "802.002", "阴影格登记")

local church = ricochet.trajectory({ hexes = { "805.002", "806.002" }, from = "805.001" })
eq(church.status, "ok", "平地进特殊建筑")
eq(church.trajectory[2].stops_ricochet, true, "4.18 特殊建筑格终止")

local redoubt = ricochet.trajectory({ hexes = { "800.001", "804.001" }, from = "800.001" })
eq(redoubt.status, "ok", "起点格与首个条目相同：不重复取该格进入边")
eq(redoubt.trajectory[1].edge_evaluated, false, "首格进入边未评估")
eq(redoubt.trajectory[2].stops_ricochet, true, "4.18 大多面堡格终止")

-- 不在 4.18 清单内的地形：**明确**判为不终止（记条号），不是「未知」
local brush = ricochet.trajectory({ hexes = { "803.001", "803.002" }, from = "800.001" })
eq(brush.status, "ok", "平地进入灌木：无坡向歧义")
eq(brush.trajectory[2].stops_ricochet, true, "4.18 灌木格终止")
eq(brush.trajectory[2].stop_reasons[1], "terrain", "纯地形终止原因")
eq(brush.trajectory[2].stop_rules, "4.18", "条号登记")

local fleche = ricochet.trajectory({ hexes = { "805.001", "805.002" }, from = "800.001" })
eq(fleche.trajectory[1].terrain, "Fleche")
eq(fleche.trajectory[1].terrain_stops, false, "土垒不在 4.18 清单内 → 不终止")
eq(fleche.trajectory[1].stops_ricochet, false)
eq(fleche.trajectory[2].terrain, "Village")

-- ② 4.18.1 上／下坡边：上行斜坡边终止；下行斜坡边产生一格阴影、弹道继续穿过
local uphill = ricochet.trajectory({ hexes = { "801.001", "801.002" }, from = "800.001" })
eq(uphill.trajectory[2].edge.steep, true, "陡坡已标")
eq(uphill.trajectory[2].edge.from, "801.001")
eq(uphill.trajectory[2].stop_reasons[1], "uphill_slope_edge", "4.18.1 上行斜坡边终止")
eq(uphill.trajectory[2].stop_rules, "4.18.1+4.18", "同时是 4.18 森林格，两条都登记")
eq(uphill.trajectory[2].shadow, nil, "上行边不产生阴影")

-- 阴影格之后仍继续：805.002 是阴影格，806.002 照常结算
local through = ricochet.trajectory({ hexes = { "805.001", "805.002", "806.002" }, from = "800.001" })
eq(through.status, "ok", "阴影格后仍可判定")
eq(through.trajectory[2].shadow, true, "下行斜坡进入村庄 = 阴影格")
eq(through.shadow_hexes[1], "805.002")
eq(through.stops_at, 3, "阴影格不停下弹道，终止出现在下一格（特殊建筑）")
eq(through.trajectory[3].stops_ricochet, true)
eq(through.trajectory[3].stop_reasons[1], "terrain", "第三格按 4.18 地形终止")

-- ③ T21：格地形未知／地形代码未映射／格边未标／坡向未标／水库格未标，一律报缺不给结论
local unknown_hex = ricochet.trajectory({ hexes = { "800.001", "808.001" }, from = "800.001" })
eq(unknown_hex.status, "missing", "格地形未登记 → 整条弹道不给结论")
eq(unknown_hex.reason, "hex_terrain_unknown")
eq(unknown_hex.unknown_hexes[1].hex, "808.001")
eq(unknown_hex.trajectory[2].terrain_unknown, true, "逐格标出未知")
eq(unknown_hex.trajectory[2].stop_policy, "undetermined", "未知不得当「不终止」")

local unmapped_code = ricochet.trajectory({ hexes = { "806.002", "807.001" }, from = "800.001" })
eq(unmapped_code.status, "missing", "本作未映射的地形代码 → 报缺")
eq(unmapped_code.unknown_hexes[1].reason, "terrain_code_unmapped")

local unknown_edge = ricochet.trajectory({ hexes = { "800.001", "806.001", "806.002" }, from = "800.001" })
eq(unknown_edge.status, "missing", "格边未标 → 报缺")
eq(unknown_edge.unknown_edges[1].reason, "格边未标")
eq(unknown_edge.unknown_edges[1].hex, "806.002", "未标的是 806.001 与 806.002 之间的格边")
eq(unknown_edge.trajectory[3].edge.known, false, "逐格标出格边未标")

local direction_unmarked = ricochet.trajectory({ hexes = { "804.001", "806.002" }, from = "800.001" })
eq(direction_unmarked.status, "missing", "坡种已标但上下坡方向未标 → 报缺")
eq(direction_unmarked.undetermined[1].reason, "slope_edge_direction_unmarked")

local reservoir = ricochet.trajectory({ hexes = { "804.001", "804.002" }, from = "800.001" })
eq(reservoir.status, "missing", "Water 码未区分是否水库格 → 终止策略未定，报缺")
eq(reservoir.undetermined[1].reason, "ricochet_stop_policy_undetermined")
eq(reservoir.trajectory[2].terrain, "Water", "仍报出地形代码，便于回核")

-- 水库格已另码 Reservoir/Mill（#166 维护者指定 5 格）：4.18 明文终止跳弹，
-- 可跳入该格但不能继续跳弹——与森林等同口径，不再是未定。
local reservoir_coded = ricochet.trajectory({ hexes = { "803.001", "804.003" }, from = "800.001" })
eq(reservoir_coded.status, "ok", "水库格已映射 → 给出结论")
eq(reservoir_coded.trajectory[2].terrain, "Reservoir/Mill")
eq(reservoir_coded.trajectory[2].stops_ricochet, true, "4.18 水库格终止跳弹")
eq(reservoir_coded.trajectory[2].stop_reasons[1], "terrain", "纯地形终止")
eq(reservoir_coded.trajectory[2].stop_rules, "4.7/4.18", "条号登记（4.7 禁入 + 4.18 终止）")
eq(reservoir_coded.stops_at, 2, "终止在水库格")

-- 首格缺起点格：不评估该格的进入边，但地形判定照出，并如实标出未评估
local no_start = ricochet.trajectory({ hexes = { "801.002" } })
eq(no_start.status, "ok", "只有一格且地形已知")
eq(no_start.trajectory[1].edge_evaluated, false, "未给起点格 → 该格进入边未评估")
eq(no_start.trajectory[1].edge_reason, "start_hex_missing")
eq(no_start.trajectory[1].stops_ricochet, true, "地形仍按 4.18 判定")

-- 入参形状错误一律报出
eq(ricochet.trajectory({}).reason, "trajectory_hexes_missing")
eq(ricochet.trajectory({ hexes = {} }).reason, "trajectory_hexes_missing")
eq(ricochet.trajectory({ hexes = { 5 } }).status, "invalid")
eq(ricochet.trajectory({ hexes = { {} } }).reason, "trajectory_hex_missing")

-- ④ 端到端：交 core/an_xxx/rules/artillery.lua 的 M.ricochet，逐格重算走本模块回调
-- 合成射击表与目标（虚构数值），只验证接线与「阴影格无影响」「阻断格之后不延伸」。
local function fireTable()
    return { id = "synth-ricochet-fire", version = 1,
        cells = { ["42"] = { kind = "result", code = "SYNTH-HIT", effects = { losses = 1 } } } }
end
local function target()
    return { firepower = 10, defense = 7, dice = 42, table = fireTable() }
end

local shadowRun = ricochet.resolve({
    hexes = { { hex = "805.001", empty = true }, { hex = "805.002", empty = true },
        { hex = "806.002", empty = true } },
    from = "800.001", distance_start = 1, has_ammo = true,
})
eq(shadowRun.status, "ok", "端到端跳弹")
eq(shadowRun.core_delegated, true, "已转交通规 18.9 节点")
eq(shadowRun.targets[2].reason, "ricochet_shadow_hex", "4.18.1 阴影格显式「无影响」")
eq(shadowRun.targets[2].no_effect, true)
eq(shadowRun.targets[2].losses, 0, "阴影格不产生损失，但不是当作「本格无单位」")
eq(shadowRun.targets[2].shadow_hex, true)
eq(shadowRun.targets[2].rule, "4.18.1")
eq(shadowRun.targets[2].empty_hex, nil, "不伪装成空格")
eq(shadowRun.targets[3].reason, "ricochet_stopped_by_terrain", "第三格 4.18 终止，不产生火力结果")

local stopRun = ricochet.resolve({
    hexes = { { hex = "801.001", empty = true }, { hex = "801.002", empty = true },
        { hex = "802.001", empty = true } },
    from = "800.001", distance_start = 2, has_ammo = true,
})
eq(stopRun.status, "ok")
eq(stopRun.stops_at, 2, "第二格森林终止")
eq(stopRun.skipped[1].hex, "802.001", "阻断格之后不再延伸")
eq(stopRun.skipped[1].reason, "trajectory_stopped")
eq(stopRun.ammo_deducted, 1, "一条弹道只扣一次弹")
eq(stopRun.targets[1].ammo_spent, 1, "首格扣弹")
eq(stopRun.targets[2].ammo_spent, 0, "后续格不扣弹")

-- 阴影格与真实目标：阴影格即便有目标也不结算
local shadowWithTarget = ricochet.resolve({
    hexes = { { hex = "805.001", empty = true }, { hex = "805.002", target = target() },
        { hex = "806.002", empty = true } },
    from = "800.001", distance_start = 1, has_ammo = true,
})
eq(shadowWithTarget.targets[2].reason, "ricochet_shadow_hex", "阴影格内即便标了目标也不产生射击结果")
eq(shadowWithTarget.targets[2].losses, 0)

-- 缺映射时不得放下任何结论：unknown 直接交给调用方，不转交通规
local blocked = ricochet.resolve({ hexes = { "806.001", "806.002" }, from = "800.001",
    distance_start = 1, has_ammo = true })
eq(blocked.status, "missing", "未标格边时整条弹道报缺")
eq(blocked.core_delegated, false, "缺数据时不代通规下结论")

-- 通规回调仍可独立调用：阴影判定只在 shadow 标记上生效
eq(ricochet.recompute({ hex = "805.002" }, 2, nil).status, "missing",
    "无 shadow 标记时原样转交通规（缺目标即报缺，不当 0）")
eq(ricochet.recompute("805.002", 2, nil).reason, "hex_entry_must_be_a_table")

-- ⑤ 通规 18.9.4：射击处于上坡的最初目标不会终止弹道路径 -------------------------
-- 806.001 → 805.001 是上行陡坡、且 805.001（土垒）本身不在 4.18 终止清单内，
-- 故「是否终止」只取决于 18.9.4 对最初目标的豁免。
local uphillInitial = ricochet.trajectory({ hexes = { "806.001", "805.001" }, from = "800.001",
    initial_target_index = 2 })
eq(uphillInitial.status, "ok", "上行陡坡进土垒，地形本身不终止")
eq(uphillInitial.trajectory[2].edge.steep, true, "上行陡坡已标")
eq(uphillInitial.trajectory[2].uphill_initial_target, true, "最初目标处于上坡 → 按 18.9.4 豁免")
eq(uphillInitial.trajectory[2].stop_waived_by, "18.9.4", "豁免条号留痕")
eq(uphillInitial.trajectory[2].stop_waived_reason, "uphill_slope_edge")
eq(uphillInitial.trajectory[2].stops_ricochet, false, "18.9.4：最初目标在上坡不停下弹道")
eq(uphillInitial.stops_at, nil, "整条弹道无终止格")

-- 同一对格，但最初目标是第 1 格：第 2 格只是后续格，上行坡边照 4.18.1 终止。
local uphillLater = ricochet.trajectory({ hexes = { "806.001", "805.001" }, from = "800.001" })
eq(uphillLater.trajectory[2].uphill_initial_target, nil, "非最初目标不豁免")
eq(uphillLater.trajectory[2].stops_ricochet, true, "非最初目标的上行坡边仍终止")
eq(uphillLater.trajectory[2].stop_reasons[1], "uphill_slope_edge")

-- 端到端：豁免后弹道继续结算到该格，且只扣一次弹
local uphillRun = ricochet.resolve({ hexes = { { hex = "806.001", empty = true }, { hex = "805.001", empty = true } },
    from = "800.001", distance_start = 2, has_ammo = true, initial_target_index = 2 })
eq(uphillRun.status, "ok")
eq(uphillRun.stops_at, nil, "18.9.4 后无终止格")
eq(uphillRun.targets[2].hex, "805.001", "最初目标格照常结算")
eq(uphillRun.ammo_deducted, 1, "18.9.6 一条弹道只扣一次弹")

-- ⑥ 通规 18.9.5：格脊对由调用方显式声明，缺数据报缺、不按几何反推 ----------------
local ridgeTrace = ricochet.trajectory({ hexes = {
    { hex = "800.001", ridge_targets = { { hex = "800.001" }, { hex = "801.001" } } },
    { hex = "802.001" } }, from = "800.001" })
eq(ridgeTrace.status, "ok", "格脊对已声明")
eq(ridgeTrace.trajectory[1].ridge, true)
eq(ridgeTrace.trajectory[1].ridge_pair[2], "801.001")
eq(ridgeTrace.trajectory[1].ridge_source, "caller_declared", "来源如实标为调用方声明")
eq(ridgeTrace.trajectory[1].ridge_verified, false,
    "本作格库无 ridge 字段 → 无地图证据，如实标未核验（不因此放行成普通格）")
eq(ridgeTrace.trajectory[1].ridge_rules, "18.9.5")
eq(ridgeTrace.ridge_hexes[1].index, 1)

local ridgeMissing = ricochet.trajectory({ hexes = {
    { hex = "800.001", ridge_targets = { { hex = "800.001" } } } }, from = "800.001" })
eq(ridgeMissing.status, "missing", "格脊只给了一格 → 报缺")
eq(ridgeMissing.undetermined[1].reason, "ridge_targets_missing")

-- 端到端：两格各一次攻击、火力减半；两格合计仍只扣一弹
local function ridgeFireTable()
    return { id = "synth-ricochet-ridge", version = 1,
        columns = { { id = "c1", numerator = 1, denominator = 4 }, { id = "c2", numerator = 1, denominator = 1 } },
        rows = { [42] = {
            c1 = { kind = "result", code = "SYNTH-HIT-HALF", effects = { losses = 1 } },
            c2 = { kind = "result", code = "SYNTH-HIT-FULL", effects = { losses = 2 } } } } }
end
local function ridgeTarget()
    return { firepower = 10, defense = 7, dice = 42, table = ridgeFireTable() }
end
local ridgeRun = ricochet.resolve({ hexes = {
    { hex = "800.001", ridge_targets = {
        { hex = "800.001", target = ridgeTarget() }, { hex = "801.001", target = ridgeTarget() } } },
    { hex = "802.001", empty = true } }, from = "800.001", distance_start = 3, has_ammo = true })
eq(ridgeRun.status, "ok", "格脊端到端")
eq(#ridgeRun.targets, 3, "格脊两格 + 后续一格")
eq(ridgeRun.targets[1].hex, "800.001")
eq(ridgeRun.targets[1].result_code, "SYNTH-HIT-HALF", "10:7 减半成 5:7 → 落到低一列")
eq(ridgeRun.targets[1].firepower_used, 5, "½ 火力按非整数直接查同一张表")
eq(ridgeRun.targets[2].hex, "801.001")
eq(ridgeRun.targets[2].result_code, "SYNTH-HIT-HALF")
eq(ridgeRun.targets[2].half_firepower, true)
eq(ridgeRun.ammo_deducted, 1, "18.9.6 格脊两格合计仍只扣一弹")
eq(ridgeRun.targets[1].ammo_spent, 1, "只有第一格记扣弹")
eq(ridgeRun.targets[2].ammo_spent, 0)

print("OK: moscowa ricochet -- 4.18/4.18.1 跳弹终止地形、上行坡边终止、下行坡边一格阴影、"
    .. "T21 未知地形/未标格边/坡向未标/水库格未标一律报缺不当零")
