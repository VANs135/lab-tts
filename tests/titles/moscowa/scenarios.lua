-- tests/titles/moscowa/scenarios.lua
-- 作品侧剧本装配验收：六个虚构剧本（第 8–13 章）装载 / 激活 / 互不串用，
-- 以及 T22 作品侧往返「箭堡 → 巴克莱 → 箭堡」。
-- 全部使用 fixtures 里的虚构 tst-* 数据；真实作品资料不参与本用例。
-- core 判定模块按本仓库惯例用 dofile 注入（见 tests/core/scenario.lua）。
local init = dofile("titles/moscowa/scenarios/init.lua")
local fixtures = dofile("titles/moscowa/scenarios/fixtures/scenarios.lua")
local scenario = dofile("core/an_xxx/engine/scenario.lua")

local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end
local function eq(got, want, msg)
    check(got == want, (msg or "断言") .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function yes(value, msg) check(value and true or false, msg) end
local function has(list, value)
    if type(list) ~= "table" then return false end
    for i = 1, #list do if list[i] == value then return true end end
    return false
end

-- 深比较：只用类型无关的逐字段比较，避免依赖 state 的内部形状。
local function deepEqual(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not deepEqual(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

-- 唯一允许的差异是诊断字段 scenarioHistory，其余不等键必须为空集合。
local function differingKeys(a, b)
    local seen, out = {}, {}
    for k in pairs(a) do seen[k] = true end
    for k in pairs(b) do seen[k] = true end
    for k in pairs(seen) do
        if not deepEqual(a[k], b[k]) then out[#out + 1] = k end
    end
    table.sort(out)
    return out
end

local function withoutKey(t, key)
    local out = {}
    for k, v in pairs(t) do if k ~= key then out[k] = v end end
    return out
end

local function withoutScenarioHistory(t)
    return withoutKey(t, "scenarioHistory")
end

local function idsOf(list, field)
    local out = {}
    for i = 1, #list do out[#out + 1] = list[i][field] end
    return out
end

local function anyIn(list, values)
    for i = 1, #values do
        if has(list, values[i]) then return true end
    end
    return false
end

-- ① 装配：注入目录 + 文件表 → 注册表；作品字段 loose；单位 / 格边索引注入。
local assembly = init.new({
    dir = fixtures.dir,
    files = fixtures.files,
    order = fixtures.order,
    units = fixtures.units,
    edges = fixtures.edges,
    edgeIndex = fixtures.edgeIndex,
    core = scenario,
})

local ids = init.ids(assembly)
eq(#ids, 6, "六个剧本都应该进注册表，实际 " .. tostring(#ids))
yes(#init.pending_review(assembly) >= 6, "六个剧本都应有待核登记")

local chapters = { 8, 9, 10, 11, 12, 13 }
for i = 1, 6 do
    local id = ids[i]
    local entry = init.entry(assembly, id)
    yes(entry ~= nil, "条目应存在：" .. tostring(id))
    local work = init.work(assembly, id)
    eq(work.chapter, chapters[i], "chapter 应按第 08-13 章顺序登记：" .. tostring(id))
    eq(entry.cfg.chapter, nil, "chapter 是作品字段，不得进 core 配置")
    eq(entry.cfg.verify, nil, "verify 是作品字段，不得进 core 配置")
    eq(entry.cfg.id, id, "注册表条目应保留剧本 id")
    yes(type(entry.work.verify) == "table" and #entry.work.verify >= 1,
        "剧本 " .. tostring(id) .. " 必须显式标注待核项，不得当 0 处理")
    local pr = init.pending_review(assembly, id)
    yes(has(pr.fields, "verify:" .. entry.work.verify[1]),
        "待核清单应逐项列出 verify 项：" .. tostring(id))
    for j = 1, #entry.work.verify do
        local field = entry.work.verify[j]
        eq(entry.cfg[field], nil, "待核项 " .. tostring(field) .. " 不得被补成默认值")
    end
end
eq(init.ids(assembly)[1], "tst-scn-ch08-shevardino", "读取顺序应为第 08 章起")
eq(init.ids(assembly)[6], "tst-scn-ch13-barclay", "读取顺序应到第 13 章止")

-- 索引注入：格边 ID 走调用方索引；缺失时不得编造空表冒充完整索引。
yes(assembly.indexes.edgeIndex ~= nil, "应注入格边索引")
yes(assembly.indexes.units ~= nil, "应注入单位索引")
local dropped = init.new({ files = fixtures.files, order = fixtures.order, core = scenario })
eq(dropped.indexes.edgeIndex, nil, "未注入格边索引时应为 nil，不得伪造空表")
yes(#dropped.indexes.notes >= 1 and has(dropped.indexes.notes, "edge_index_missing:caller_must_inject"),
    "缺格边索引必须显式标注待核")
local noCore = init.new({ core = scenario, files = {} })
eq(init.ids(noCore)[1], nil, "空文件表应产出空注册表")

local point = init.entry_point(assembly)
eq(point.module, "titles.moscowa.scenarios", "作品入口应指向作品侧装配模块")
eq(#point.ids, 6, "作品入口应暴露全部剧本 id")
yes(has(point.loose, "chapter"), "作品入口应列出 loose 字段 chapter")
yes(not has(point.loose, "cp"), "core 字段不得混进 loose 列表")
eq(point.registry[ids[1]].id, ids[1], "作品入口应带出注册表")

-- 作品入口 from_fixtures：同一份夹具走模块装配，结果应与注入式一致。
local viaFixtures = init.from_fixtures({ core = scenario })
yes(viaFixtures ~= nil, "from_fixtures 应能装配夹具模块")
eq(#init.ids(viaFixtures), 6, "from_fixtures 应装配六个剧本")
check(deepEqual(viaFixtures.registry[ids[3]], assembly.registry[ids[3]]),
    "from_fixtures 与注入式装配的配置应一致")
check(deepEqual(viaFixtures.indexes.edgeIndex, fixtures.edges),
    "from_fixtures 应注入夹具格边索引（重新 dofile 后按内容比较）")
eq(viaFixtures.indexes.edgeIndex["tst-edge-shared-1"].id, "tst-edge-shared-1",
    "from_fixtures 注入的格边索引应保留共用格边 id")
eq(init.work(viaFixtures, ids[3]).chapter, 10, "from_fixtures 应保留作品字段 chapter")

-- ② 校验与装载：六个剧本都 ok；未知 id 显式报错。
for i = 1, 6 do
    local id = ids[i]
    local v = init.validate(assembly, id)
    yes(v.ok == true and v.status == "ok", "validate 应为 ok：" .. tostring(id) .. " → " .. tostring(v.status))
    eq(#v.missing, 0, "不应缺项：" .. tostring(id))
    eq(#v.errors, 0, "不应有错误：" .. tostring(id))
    local cfg, err = init.load(assembly, id)
    yes(cfg == assembly.registry[id] and err == nil, "load 应原样取回该剧本配置：" .. tostring(id))
    eq(err, nil, "load 不应报错：" .. tostring(id))
    eq(cfg.id, id, "load 应取回对应 id 的配置")
end
local none, noneErr = init.load(assembly, "tst-scn-not-here")
eq(none, nil, "未知 id 不应取回配置")
eq(noneErr, "unknown_scenario", "未知 id 应报 unknown_scenario")

-- ③ 每个剧本都能激活，且按自身配置整体重建。
local function ctx(round)
    return { registry = assembly.registry, edgeIndex = assembly.indexes.edgeIndex, round = round }
end

local fresh = {}
for i = 1, 6 do
    local id = ids[i]
    local act = init.activate(assembly, id, nil, ctx(3))
    yes(act.ok == true and act.status == "ok", "激活应 ok：" .. tostring(id))
    local state = act.state
    fresh[id] = state
    eq(state.scenarioId, id, "state 应记录剧本身份：" .. tostring(id))
    eq(state.title, assembly.registry[id].title, "state.title 应来自该剧本配置")
    eq(state.round, 3, "ctx.round 应写入 state.round")
    eq(state.cp.bySide["tst-red"].value, assembly.registry[id].cp[1].value,
        "第 3 回合 red CP 应取本剧本第 1 条")
    eq(state.cp.bySide["tst-blue"].value, assembly.registry[id].cp[2].value,
        "第 3 回合 blue CP 应取本剧本第 2 条")
    eq(state.events.enabled, assembly.registry[id].event_tables.enabled, "事件开关应来自本剧本")
    eq(#state.reinforcements, #assembly.registry[id].reinforcements, "增援表应重建为本剧本条目")
    eq(#state.map_overrides, #assembly.registry[id].map_overrides, "覆盖表应重建为本剧本条目")
    eq(#state.oob, #assembly.registry[id].oob, "OOB 应重建为本剧本条目")
    eq(state.continuation.required, assembly.registry[id].continuation.required, "续战条件应来自本剧本")
end

-- 共用格边的覆盖互相独立（同一 tst-edge-shared-1 按剧本取值不同）。
eq(fresh[ids[1]].map_overrides[1].edge, "tst-edge-shared-1", "第 08 章覆盖共用格边")
eq(fresh[ids[1]].map_overrides[1].value, true, "第 08 章共用格边取 bridge=true")
eq(fresh[ids[3]].map_overrides[1].edge, "tst-edge-shared-1", "第 10 章覆盖同一共用格边")
eq(fresh[ids[3]].map_overrides[1].value, "tst-terrain-ch10-fleche", "第 10 章共用格边取自己的地形值")

-- ④ 互不串用：从上一剧本切过来，除诊断字段外与本剧本从零激活逐字段相等，不等键为空；
--    并且逐表断言「恰为本剧本自己的条目」。
local isolated = 0
for i = 1, 6 do
    local id = ids[i]
    local prev = ids[(i + 5) % 6 + 1]
    local cfg = assembly.registry[id]
    local cross = init.activate(assembly, id, fresh[prev], ctx(3))
    yes(cross.ok == true, "切换激活应 ok：" .. tostring(prev) .. " → " .. tostring(id))
    local diff = differingKeys(withoutScenarioHistory(cross.state), withoutScenarioHistory(fresh[id]))
    isolated = isolated + #diff
    eq(#diff, 0, "④ 切换后除 scenarioHistory 外不得有不等键（" .. tostring(id) .. "）："
        .. table.concat(diff, ","))
    check(deepEqual(idsOf(cross.state.reinforcements, "id"), idsOf(cfg.reinforcements, "id")),
        "④ 增援表应恰为本剧本条目：" .. tostring(id))
    check(deepEqual(idsOf(cross.state.map_overrides, "edge"), idsOf(cfg.map_overrides, "edge")),
        "④ 覆盖表应恰为本剧本条目：" .. tostring(id))
    check(deepEqual(idsOf(cross.state.oob, "id"), idsOf(cfg.oob, "id")),
        "④ OOB 应恰为本剧本条目：" .. tostring(id))
    check(deepEqual(cross.state.special, cfg.special),
        "④ special 恰好为本剧本键：" .. tostring(id))
    check(deepEqual(cross.state.events.replacements, cfg.event_tables.replacements),
        "④ 替换事件恰好为本剧本键：" .. tostring(id))
    eq(cross.state.events.enabled, cfg.event_tables.enabled, "④ 事件开关应为本剧本值：" .. tostring(id))
    eq(cross.state.cp.bySide["tst-red"].value, cfg.cp[1].value, "④ CP 应为本剧本值：" .. tostring(id))
end
eq(isolated, 0, "④ 六次切换都不应留下别家字段")

-- ⑤ T22 作品侧往返：箭堡（第 10 章）→ 巴克莱（第 13 章）→ 箭堡。
local fleches = fixtures.chapter_map[10]
local barclay = fixtures.chapter_map[13]
local cfgFleches = assembly.registry[fleches]
local cfgBarclay = assembly.registry[barclay]

local fleches1 = init.activate(assembly, fleches, nil, ctx(3))
local barclayState = init.activate(assembly, barclay, fleches1.state, ctx(3))
eq(barclayState.state.scenarioId, barclay, "中间站应为巴克莱接管指挥")
eq(barclayState.state.special["tst-special-ch13-command"], "tst-barclay-transfer",
    "中间站应生效自己的 special，而不是箭堡的")
eq(barclayState.state.special["tst-special-ch10"], nil, "中间站不得残留箭堡 special")
eq(barclayState.state.cp.bySide["tst-red"].value, cfgBarclay.cp[1].value, "中间站 CP 应取巴克莱配置")
eq(barclayState.state.events.enabled, cfgBarclay.event_tables.enabled, "中间站事件开关应取巴克莱配置")
eq(anyIn(idsOf(barclayState.state.reinforcements, "id"), idsOf(cfgFleches.reinforcements, "id")), false,
    "中间站增援表不得残留箭堡条目")

local back = init.activate(assembly, fleches, barclayState.state, ctx(3))
local replay = init.activate(assembly, fleches, nil, ctx(3))
local stayed = init.activate(assembly, fleches, fleches1.state, ctx(3))

local backNoHist = withoutScenarioHistory(back.state)
local replayNoHist = withoutScenarioHistory(replay.state)
local stayedNoHist = withoutScenarioHistory(stayed.state)

local diffBack = differingKeys(backNoHist, replayNoHist)
eq(#diffBack, 0, "T22 往返后除 scenarioHistory 外不得有不等键，实际：" ..
    table.concat(diffBack, ","))
check(deepEqual(backNoHist, replayNoHist), "T22 往返后与从零激活箭堡深比较相等")
check(deepEqual(backNoHist, stayedNoHist), "T22 往返后与一直在箭堡再激活深比较相等")
eq(back.state.scenarioHistory.prev, barclay, "唯一允许的差异是诊断用的上一剧本痕迹")
eq(replay.state.scenarioHistory.prev, nil, "从零激活不应有上一剧本痕迹")

-- 往返后与箭堡自身配置逐项一致（不只与另一次激活一致）。
eq(back.state.scenarioId, fleches, "往返后剧本身份应回到箭堡")
eq(back.state.title, cfgFleches.title, "往返后标题应回到箭堡配置")
eq(back.state.round, 3, "往返后回合应保持")
eq(back.state.cp.bySide["tst-red"].value, cfgFleches.cp[1].value, "往返后 CP 应回到箭堡配置")
eq(back.state.cp.bySide["tst-blue"].value, cfgFleches.cp[2].value, "往返后蓝方 CP 应回到箭堡配置")
eq(back.state.cp.bySide["tst-red"].value ~= cfgBarclay.cp[1].value, true, "往返后 CP 不得沿用巴克莱")
eq(back.state.events.enabled, cfgFleches.event_tables.enabled, "往返后事件开关应回到箭堡配置")
eq(back.state.events.replacements["tst-event-ch10-a"], true, "往返后箭堡替换事件应重新生效")
eq(back.state.events.replacements["tst-event-ch13-a"], nil, "往返后巴克莱替换事件不得残留")
eq(#back.state.reinforcements, #cfgFleches.reinforcements, "往返后增援表应回到箭堡条目数")
eq(anyIn(idsOf(back.state.reinforcements, "id"), idsOf(cfgBarclay.reinforcements, "id")), false,
    "往返后增援表不得残留巴克莱条目")
eq(#back.state.map_overrides, #cfgFleches.map_overrides, "往返后覆盖表应回到箭堡条目数")
eq(back.state.map_overrides[1].edge, cfgFleches.map_overrides[1].edge, "往返后共用格边覆盖应回到箭堡")
eq(back.state.map_overrides[1].value, cfgFleches.map_overrides[1].value, "往返后共用格边取值应回到箭堡")
eq(#back.state.oob, #cfgFleches.oob, "往返后 OOB 应回到箭堡条目数")
eq(anyIn(idsOf(back.state.oob, "id"), idsOf(cfgBarclay.oob, "id")), false, "往返后 OOB 不得残留巴克莱单位")
eq(back.state.special["tst-special-ch10"], cfgFleches.special["tst-special-ch10"], "往返后 special 应回到箭堡")
eq(back.state.special["tst-special-ch13-command"], nil, "往返后巴克莱 special 不得残留")

-- 第二次往返仍是定点，且再次经过巴克莱时取值不变。
local back2 = init.activate(assembly, fleches, init.activate(assembly, barclay, back.state, ctx(3)).state, ctx(3))
check(deepEqual(withoutScenarioHistory(back2.state), withoutScenarioHistory(stayed.state)),
    "第二次往返仍应定点在箭堡配置上")

-- ⑥ 切换不得就地改写传入的 state。
eq(fleches1.state.cp.bySide["tst-red"].value, cfgFleches.cp[1].value, "activate 不得就地改写箭堡状态")
eq(fleches1.state.map_overrides[1].value, cfgFleches.map_overrides[1].value, "activate 不得就地改写覆盖")

-- ⑦ 作品侧包装的 effectiveEdge / pending 仍只输出 core 语义，不改写原表。
local base = { ["tst-edge-shared-1"] = "tst-base-plain", ["tst-edge-ch10-2"] = "tst-base-plain" }
local eff = init.effectiveEdge(assembly, fresh[fleches], base)
eq(eff["tst-edge-shared-1"].id, "tst-edge-shared-1", "覆盖记录应保留格边 id")
eq(eff["tst-edge-shared-1"].base, "tst-base-plain", "覆盖记录应保留原值")
eq(eff["tst-edge-shared-1"].kind, "terrain", "第 10 章应叠加 terrain 覆盖")
eq(eff["tst-edge-shared-1"].value, "tst-terrain-ch10-fleche", "第 10 章覆盖值应生效")
eq(base["tst-edge-shared-1"], "tst-base-plain", "effectiveEdge 不得改写调用方原表")

local pend = init.pending(assembly, fresh[fleches])
yes(type(pend) == "table", "pending 应返回列表")
yes(#pend > 0, "第 3 回合箭堡应仍有未生效事项")
for i = 1, #pend do
    check(pend[i].kind == "cp" or pend[i].kind == "reinforcement" or pend[i].kind == "map_override",
        "pending 类型只能是 cp/reinforcement/map_override，实际 " .. tostring(pend[i].kind))
end
check(deepEqual(pend, init.pending(assembly, fresh[fleches])), "pending 应为纯查询")

-- ⑧ 缺条目 / 待核项：显式报缺，绝不补 0。
local incompleteRaw = {}
for k, v in pairs(fixtures.files["ch10_fleches.lua"]) do incompleteRaw[k] = v end
incompleteRaw.id = "tst-scn-ch10-incomplete"
incompleteRaw.cp = nil
incompleteRaw.oob = nil
local asm2 = init.new({
    files = { ["ch10_incomplete.lua"] = incompleteRaw },
    units = fixtures.units,
    edges = fixtures.edges,
    edgeIndex = fixtures.edgeIndex,
    core = scenario,
})
eq(#init.ids(asm2), 1, "缺项剧本仍应进注册表（缺项由 core 判定）")
local v2 = init.validate(asm2, "tst-scn-ch10-incomplete")
yes(v2.ok == false and v2.status == "missing", "缺 cp/oob 应为 missing，实际 " .. tostring(v2.status))
eq(#v2.missing, 2, "应恰好缺 2 项，实际 " .. tostring(#v2.missing))
yes(has(v2.missing, "cp") and has(v2.missing, "oob"), "应逐项列出 cp/oob")
eq(v2.cp, nil, "缺 cp 不得被补成 0")
eq(v2.oob, nil, "缺 oob 不得被补成 0")
eq(asm2.registry["tst-scn-ch10-incomplete"].cp, nil, "注册表里也不得留下补出来的 cp")
local pr2 = init.pending_review(asm2, "tst-scn-ch10-incomplete")
yes(has(pr2.fields, "cp") and has(pr2.fields, "oob"), "待核清单应显式列出 cp/oob")
local act2 = init.activate(asm2, "tst-scn-ch10-incomplete", nil, ctx(3))
yes(act2.ok == false and act2.status == "missing", "缺项剧本激活应失败并报 missing")
eq(act2.state, nil, "校验失败不得产出半成品 state")

-- 缺 id 的条目不得被补出默认 id；未知作品键标为待核但不进 core 配置。
local asm3 = init.new({ files = { ["noid.lua"] = { title = "TST 无 id（虚构）" } }, core = scenario })
eq(#init.ids(asm3), 0, "无 id 条目不得进注册表")
local pr3 = init.pending_review(asm3)
eq(pr3[1].fields[1], "id", "无 id 应显式登记待核 id")

local bogus = {
    id = "tst-scn-bogus",
    title = "TST 未知键（虚构）",
    rounds = { ["from"] = 1, to = 2, time = "tst-clock-bogus" },
    cp = { { round = 1, side = "tst-red", value = 1 } },
    event_tables = { enabled = true, replacements = {} },
    reinforcements = {},
    map_overrides = {},
    oob = {},
    continuation = { required = false },
    special = { ["tst-special-bogus"] = "tst-value-bogus" },
    bogus_field = 1,
}
local asm4 = init.new({ files = { ["bogus.lua"] = bogus }, core = scenario })
eq(asm4.registry["tst-scn-bogus"].bogus_field, nil, "未知键不得进 core 配置")
local pr4 = init.pending_review(asm4, "tst-scn-bogus")
yes(has(pr4.fields, "unknown_key_bogus_field"), "未知键应显式登记为待核")

print("PASS: T22 moscowa 作品侧剧本装配 " .. tostring(checks)
    .. " assertions (第 08-13 章六个虚构剧本装载/校验/激活, chapter 等作品字段 loose, "
    .. "调用方单位与格边索引注入及缺失显式待核, 切换后 CP/事件开关/增援/覆盖/OOB 按剧本重建且互不串用, "
    .. "T22 箭堡→巴克莱→箭堡往返除 scenarioHistory 外与各自配置深比较相等, 缺条目显式报缺不补 0)")
