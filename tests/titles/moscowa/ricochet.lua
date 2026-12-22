-- T21 与专规 4.74、4.75：跳弹终止地形与上／下坡边**端到端**接入通规 18.9 跳弹节点。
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

-- ① 4.74 终止地形：森林／沼泽／灌木／特殊建筑／大多面堡；跳入该格即终止（可跳入不可续跳）
local forest = ricochet.trajectory({ hexes = { "801.001", "801.002" }, from = "800.001" })
eq(forest.status, "ok", "已标格边与地形应给出结论")
eq(forest.trajectory[1].terrain_stops, false, "801.001 是平地：不在 4.74 清单内，不终止")
eq(forest.trajectory[2].terrain, "Forest", "地形代码取自作品格库")
eq(forest.trajectory[2].stops_ricochet, true, "4.74 森林格终止跳弹")
eq(forest.trajectory[2].stop_reasons[2], "terrain", "终止原因：地形")
eq(forest.trajectory[2].stop_rules, "4.75+4.74", "森林格 + 上行坡边两条都登记（按命中顺序拼接）")
eq(forest.stops_at, 2, "终止格序号")
eq(forest.stop_hex, "801.002", "终止格号")

local marsh = ricochet.trajectory({ hexes = { "802.001", "802.002" }, from = "800.001" })
eq(marsh.status, "ok", "常规斜坡下行进入沼泽：方向已标")
eq(marsh.trajectory[2].terrain, "Marsh")
eq(marsh.trajectory[2].terrain_stops, true, "4.74 沼泽格本可终止")
eq(marsh.trajectory[2].shadow, true, "4.75 下行斜坡边产生阴影格")
eq(marsh.trajectory[2].stop_suppressed_by_shadow, true, "阴影优先：明文直接穿过、不产生影响")
eq(marsh.trajectory[2].suppressed_stop_rules, "4.74", "被让位的终止条号仍登记")
eq(marsh.trajectory[2].stops_ricochet, false, "阴影优先时不停下弹道")
eq(marsh.shadow_hexes[1], "802.002", "阴影格登记")

local church = ricochet.trajectory({ hexes = { "805.002", "806.002" }, from = "805.001" })
eq(church.status, "ok", "平地进特殊建筑")
eq(church.trajectory[2].stops_ricochet, true, "4.74 特殊建筑格终止")

local redoubt = ricochet.trajectory({ hexes = { "800.001", "804.001" }, from = "800.001" })
eq(redoubt.status, "ok", "起点格与首个条目相同：不重复取该格进入边")
eq(redoubt.trajectory[1].edge_evaluated, false, "首格进入边未评估")
eq(redoubt.trajectory[2].stops_ricochet, true, "4.74 大多面堡格终止")

-- 不在 4.74 清单内的地形：**明确**判为不终止（记条号），不是「未知」
local brush = ricochet.trajectory({ hexes = { "803.001", "803.002" }, from = "800.001" })
eq(brush.status, "ok", "平地进入灌木：无坡向歧义")
eq(brush.trajectory[2].stops_ricochet, true, "4.74 灌木格终止")
eq(brush.trajectory[2].stop_reasons[1], "terrain", "纯地形终止原因")
eq(brush.trajectory[2].stop_rules, "4.74", "条号登记")

local fleche = ricochet.trajectory({ hexes = { "805.001", "805.002" }, from = "800.001" })
eq(fleche.trajectory[1].terrain, "Fleche")
eq(fleche.trajectory[1].terrain_stops, false, "土垒不在 4.74 清单内 → 不终止")
eq(fleche.trajectory[1].stops_ricochet, false)
eq(fleche.trajectory[2].terrain, "Village")

-- ② 4.75 上／下坡边：上行斜坡边终止；下行斜坡边产生一格阴影、弹道继续穿过
local uphill = ricochet.trajectory({ hexes = { "801.001", "801.002" }, from = "800.001" })
eq(uphill.trajectory[2].edge.steep, true, "陡坡已标")
eq(uphill.trajectory[2].edge.from, "801.001")
eq(uphill.trajectory[2].stop_reasons[1], "uphill_slope_edge", "4.75 上行斜坡边终止")
eq(uphill.trajectory[2].stop_rules, "4.75+4.74", "同时是 4.74 森林格，两条都登记")
eq(uphill.trajectory[2].shadow, nil, "上行边不产生阴影")

-- 阴影格之后仍继续：805.002 是阴影格，806.002 照常结算
local through = ricochet.trajectory({ hexes = { "805.001", "805.002", "806.002" }, from = "800.001" })
eq(through.status, "ok", "阴影格后仍可判定")
eq(through.trajectory[2].shadow, true, "下行斜坡进入村庄 = 阴影格")
eq(through.shadow_hexes[1], "805.002")
eq(through.stops_at, 3, "阴影格不停下弹道，终止出现在下一格（特殊建筑）")
eq(through.trajectory[3].stops_ricochet, true)
eq(through.trajectory[3].stop_reasons[1], "terrain", "第三格按 4.74 地形终止")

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
eq(reservoir.status, "missing", "4.74「水库格」在本作未标 → 终止策略未定，报缺")
eq(reservoir.undetermined[1].reason, "ricochet_stop_policy_undetermined")
eq(reservoir.trajectory[2].terrain, "Water", "仍报出地形代码，便于回核")

-- 首格缺起点格：不评估该格的进入边，但地形判定照出，并如实标出未评估
local no_start = ricochet.trajectory({ hexes = { "801.002" } })
eq(no_start.status, "ok", "只有一格且地形已知")
eq(no_start.trajectory[1].edge_evaluated, false, "未给起点格 → 该格进入边未评估")
eq(no_start.trajectory[1].edge_reason, "start_hex_missing")
eq(no_start.trajectory[1].stops_ricochet, true, "地形仍按 4.74 判定")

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
eq(shadowRun.targets[2].reason, "ricochet_shadow_hex", "4.75 阴影格显式「无影响」")
eq(shadowRun.targets[2].no_effect, true)
eq(shadowRun.targets[2].losses, 0, "阴影格不产生损失，但不是当作「本格无单位」")
eq(shadowRun.targets[2].shadow_hex, true)
eq(shadowRun.targets[2].rule, "4.75")
eq(shadowRun.targets[2].empty_hex, nil, "不伪装成空格")
eq(shadowRun.targets[3].reason, "ricochet_stopped_by_terrain", "第三格 4.74 终止，不产生火力结果")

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

print("OK: moscowa ricochet -- 4.74/4.75 跳弹终止地形、上行坡边终止、下行坡边一格阴影、"
    .. "T21 未知地形/未标格边/坡向未标/水库格未标一律报缺不当零")
