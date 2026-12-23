-- 剧本注册表用例（T21 校验口径 + T22 往返）。全部使用自造合成配置：虚构剧本 id、
-- 虚构共享格边 id（tst-edge-*）、虚构单位 id，不涉及任何作品内容。
local scenario = dofile("core/an_xxx/engine/scenario.lua")

local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

local function has(list, value)
    for i = 1, #list do if list[i] == value then return true end end
    return false
end

-- 深比较：返回是否相等，以及顶层不等的键名清单。用于 T22 逐字段相等断言。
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

-- 共享格边索引（调用方持有），只用于判定 map_overrides 引用是否存在。
local edgeIndex = {
    ["tst-edge-1"] = { id = "tst-edge-1" },
    ["tst-edge-2"] = { id = "tst-edge-2" },
    ["tst-edge-3"] = { id = "tst-edge-3" },
}

local cfgA = {
    id = "tst-scn-a",
    title = "TST-A",
    rounds = { from = 1, to = 12, time = "tst-clock-a" },
    cp = {
        { round = 1, side = "tst-red", value = 3 },
        { round = 1, side = "tst-blue", value = 2 },
        { round = 6, side = "tst-red", value = 4 },
        { round = 9, side = "tst-blue", value = 5 },
    },
    event_tables = {
        enabled = true,
        replacements = { ["tst-event-a"] = true, ["tst-event-shared"] = true },
    },
    reinforcements = {
        { id = "tst-reinf-a1", round = 4, side = "tst-red", unit = "tst-unit-a1" },
        { id = "tst-reinf-a2", round = 8, side = "tst-blue", unit = "tst-unit-a2" },
    },
    map_overrides = {
        { edge = "tst-edge-1", kind = "bridge", value = true },
        { edge = "tst-edge-2", kind = "terrain", value = "tst-terrain-woods", ["from"] = 5 },
    },
    oob = {
        { id = "tst-unit-a1", side = "tst-red", role = "line" },
        { id = "tst-unit-a2", side = "tst-blue", role = "guard", optional = true },
    },
    continuation = { required = true, rounds = 3, note = "tst-note-a" },
    special = { ["tst-special-key"] = "tst-special-value-a" },
}

local cfgB = {
    id = "tst-scn-b",
    title = "TST-B",
    rounds = { from = 2, to = 6, time = "tst-clock-b" },
    cp = { { round = 1, side = "tst-red", value = 1 } },
    event_tables = { enabled = false, replacements = { ["tst-event-b"] = true } },
    reinforcements = {
        { id = "tst-reinf-b1", round = 2, side = "tst-blue", unit = "tst-unit-b1" },
    },
    map_overrides = { { edge = "tst-edge-3", kind = "road", value = "tst-road-1" } },
    oob = { { id = "tst-unit-b1", side = "tst-blue", role = "line" } },
    continuation = { required = false, note = "tst-note-b" },
    special = { ["tst-special-key-b"] = "tst-special-value-b" },
}

local registry = { ["tst-scn-a"] = cfgA, ["tst-scn-b"] = cfgB }
local ctxA = { registry = registry, edgeIndex = edgeIndex, round = 3 }

-- 1) 校验通过：两个合成剧本都 ok，且不返回缺项。
local vA = scenario.validate(cfgA, { edgeIndex = edgeIndex })
check(vA.ok == true and vA.status == "ok", "validate(cfgA) 应为 ok，实际 " .. tostring(vA.status))
check(#vA.missing == 0 and #vA.errors == 0, "validate(cfgA) 不应有 missing/errors")
local vB = scenario.validate(cfgB, { edgeIndex = edgeIndex })
check(vB.ok == true and vB.status == "ok", "validate(cfgB) 应为 ok，实际 " .. tostring(vB.status))

-- 2) 缺项：绝不补 0 或默认值，逐项报 missing。
local missingCfg = {}
for k, v in pairs(cfgA) do missingCfg[k] = v end
missingCfg.cp = nil
missingCfg.oob = nil
missingCfg.special = nil
local vM = scenario.validate(missingCfg, { edgeIndex = edgeIndex })
check(vM.ok == false and vM.status == "missing", "缺三项应为 missing")
check(#vM.missing == 3, "missing 清单应恰好 3 项，实际 " .. tostring(#vM.missing))
check(has(vM.missing, "cp") and has(vM.missing, "oob") and has(vM.missing, "special"),
      "missing 应逐项列出 cp/oob/special")
check(vM.cp == nil and vM.oob == nil and vM.special == nil, "缺项不得被补成默认值")

-- 3) 未知键一律 invalid/unknown_key_<名>（顶层与各节内部）。
local unknownCfg = {}
for k, v in pairs(cfgA) do unknownCfg[k] = v end
unknownCfg.bogus_switch = 1
local vU = scenario.validate(unknownCfg, { edgeIndex = edgeIndex })
check(vU.ok == false and vU.status == "invalid", "未知顶层键应为 invalid")
check(has(vU.errors, "unknown_key_bogus_switch"), "应报 unknown_key_bogus_switch，实际 " .. table.concat(vU.errors, ","))
check(#vU.missing == 0, "未知键不应被当作缺项")

local nestedCfg = {}
for k, v in pairs(cfgA) do nestedCfg[k] = v end
nestedCfg.cp = { { round = 1, side = "tst-red", value = 3, extra = 1 } }
local vN = scenario.validate(nestedCfg, { edgeIndex = edgeIndex })
check(vN.status == "invalid" and has(vN.errors, "unknown_key_cp.extra:1"),
      "节内未知键应为 invalid/unknown_key_cp.extra:1")

-- 4) 非法值：类型、单调性、格边引用。
local bad = {}
for k, v in pairs(cfgA) do bad[k] = v end
bad.rounds = { ["from"] = "one", to = 12 }
check(scenario.validate(bad, { edgeIndex = edgeIndex }).status == "invalid",
      "rounds.from 非整数应为 invalid")
check(has(scenario.validate(bad, { edgeIndex = edgeIndex }).errors, "rounds_from_not_integer"),
      "应报 rounds_from_not_integer")

local inverted = {}
for k, v in pairs(cfgA) do inverted[k] = v end
inverted.rounds = { ["from"] = 9, to = 3 }
check(scenario.validate(inverted, { edgeIndex = edgeIndex }).status == "invalid",
      "rounds 区间倒置应为 invalid")

local unordered = {}
for k, v in pairs(cfgA) do unordered[k] = v end
unordered.cp = {
    { round = 6, side = "tst-red", value = 4 },
    { round = 1, side = "tst-red", value = 3 },
}
local vO = scenario.validate(unordered, { edgeIndex = edgeIndex })
check(vO.status == "invalid" and has(vO.errors, "cp_not_monotonic:2"), "cp 列表必须按回合单调")

local dupSide = {}
for k, v in pairs(cfgA) do dupSide[k] = v end
dupSide.cp = {
    { round = 1, side = "tst-red", value = 3 },
    { round = 1, side = "tst-red", value = 4 },
}
local vD = scenario.validate(dupSide, { edgeIndex = edgeIndex })
check(vD.status == "invalid" and has(vD.errors, "cp_side_not_monotonic:2"), "同一方同回合不得重复变更 CP")

local noEdge = {}
for k, v in pairs(cfgA) do noEdge[k] = v end
noEdge.map_overrides = { { edge = "tst-edge-nope", kind = "bridge", value = true } }
local vE = scenario.validate(noEdge, { edgeIndex = edgeIndex })
check(vE.status == "invalid" and has(vE.errors, "map_override_edge_unknown:tst-edge-nope"),
      "map_overrides 必须引用存在的格边 ID")

local badEnabled = {}
for k, v in pairs(cfgA) do badEnabled[k] = v end
badEnabled.event_tables = { enabled = "yes" }
check(scenario.validate(badEnabled, { edgeIndex = edgeIndex }).status == "invalid",
      "event_tables.enabled 非布尔应为 invalid")

local badSpecial = {}
for k, v in pairs(cfgA) do badSpecial[k] = v end
badSpecial.special = { ["tst-special-key"] = { nested = true } }
local vS = scenario.validate(badSpecial, { edgeIndex = edgeIndex })
check(vS.status == "invalid" and has(vS.errors, "special_value_not_string:tst-special-key"),
      "special 值必须是字符串，不得夹带活对象")

-- 5) load：映射式与列表式注册表都能取；未知 id 显式报错。
local loaded, loadErr = scenario.load(registry, "tst-scn-a")
check(loaded == cfgA and loadErr == nil, "load 应取回 cfgA")
local none, noneErr = scenario.load(registry, "tst-scn-none")
check(none == nil and noneErr == "unknown_scenario", "load 未知 id 应返回 unknown_scenario")
check(select(2, scenario.load(nil, "tst-scn-a")) == "registry_not_table", "load 非表注册表应报 registry_not_table")
local listRegistry = { cfgA, cfgB }
check(scenario.load(listRegistry, "tst-scn-b") == cfgB, "列表式注册表也应可取回")

-- 6) 切换重建：整体重建 CP、事件开关、增援、覆盖、OOB。
local actA = scenario.activate(nil, "tst-scn-a", ctxA)
check(actA.ok == true and actA.status == "ok", "激活 A 应 ok")
local stateA = actA.state
check(stateA.scenarioId == "tst-scn-a" and stateA.title == "TST-A", "state 应记录剧本身份")
check(stateA.round == 3, "ctx.round 应写入 state.round")
check(stateA.cp.bySide["tst-red"].value == 3 and stateA.cp.bySide["tst-blue"].value == 2,
      "第 3 回合应按回合解析双方 CP")
check(stateA.events.enabled == true and stateA.events.replacements["tst-event-a"] == true,
      "A 的事件开关与替换应生效")
check(#stateA.reinforcements == 2 and stateA.reinforcements[1].unit == "tst-unit-a1", "A 的增援表应重建")
check(#stateA.map_overrides == 2 and stateA.map_overrides[1].edge == "tst-edge-1", "A 的覆盖表应重建")
check(#stateA.oob == 2 and stateA.oob[2].optional == true, "A 的 OOB 应重建")
check(stateA.continuation.required == true and stateA.continuation.rounds == 3, "A 的续战条件应重建")
check(stateA.special["tst-special-key"] == "tst-special-value-a", "A 的特殊替换应重建")

-- 第 6 回合：按回合变更的 CP 生效。
local actA6 = scenario.activate(nil, "tst-scn-a", { registry = registry, edgeIndex = edgeIndex, round = 6 })
check(actA6.state.cp.bySide["tst-red"].value == 4, "第 6 回合 red CP 应按列表变更到 4")
check(actA6.state.cp.bySide["tst-red"].round == 6, "CP 应记录生效来源回合")

-- 7) 重复激活同一剧本幂等（含诊断字段 scenarioHistory）：已是 A 的状态再激活 A，
--    输出与上一次激活逐字段相同，即达到定点。
local idem1 = scenario.activate(stateA, "tst-scn-a", ctxA)
local idem2 = scenario.activate(idem1.state, "tst-scn-a", ctxA)
check(deepEqual(idem1.state, idem2.state), "重复激活同一剧本必须幂等（定点）")
check(idem2.state.scenarioId == "tst-scn-a"
      and deepEqual(withoutKey(idem2.state, "scenarioHistory"), withoutKey(stateA, "scenarioHistory")),
      "幂等重激活除诊断字段外与首次激活相同")

-- 8) 互不串用：A 的替换事件、增援、覆盖、OOB、特殊块都不得在 B 生效。
local actB = scenario.activate(stateA, "tst-scn-b", { registry = registry, edgeIndex = edgeIndex, round = 3 })
check(actB.ok == true, "激活 B 应 ok")
local stateB = actB.state
check(stateB.events.enabled == false, "B 的事件开关应关闭")
check(stateB.events.replacements["tst-event-b"] == true, "B 自己的替换应生效")
check(stateB.events.replacements["tst-event-a"] == nil, "A 的替换事件不得在 B 生效")
check(stateB.events.replacements["tst-event-shared"] == nil, "A 独有的共享键替换不得在 B 生效")
check(#stateB.reinforcements == 1 and stateB.reinforcements[1].id == "tst-reinf-b1", "B 的增援表不得含 A 条目")
check(#stateB.map_overrides == 1 and stateB.map_overrides[1].edge == "tst-edge-3", "B 的覆盖表不得含 A 条目")
check(#stateB.oob == 1 and stateB.oob[1].id == "tst-unit-b1", "B 的 OOB 不得含 A 单位")
check(stateB.special["tst-special-key"] == nil and stateB.special["tst-special-key-b"] == "tst-special-value-b",
      "B 的特殊块不得含 A 键")
check(stateB.cp.bySide["tst-red"].value == 1, "B 的 CP 应重建为 1 而不是沿用 A 的 3")
check(stateB.rounds["from"] == 2 and stateB.rounds["to"] == 6, "B 的回合窗应重建")
check(stateB.continuation.required == false and stateB.continuation.rounds == nil, "B 的续战条件应重建")

-- 激活 B 不得改写传入的 A 状态。
check(stateA.cp.bySide["tst-red"].value == 3 and stateA.map_overrides[1].edge == "tst-edge-1"
      and stateA.special["tst-special-key"] == "tst-special-value-a",
      "activate 不得就地改写入参 state")

-- 9) T22 往返：A → B → A 与「从未离开 A」逐字段相等（仅诊断字段不同）。
local back = scenario.activate(stateB, "tst-scn-a", ctxA)
check(back.ok == true, "返回 A 应 ok")
local fresh = scenario.activate(nil, "tst-scn-a", ctxA)
local stayed = scenario.activate(stateA, "tst-scn-a", ctxA).state
local diff = differingKeys(withoutKey(back.state, "scenarioHistory"), withoutKey(fresh.state, "scenarioHistory"))
check(#diff == 0, "T22 往返应在 scenarioHistory 之外逐字段相等，实际不等键：" .. table.concat(diff, ","))
check(deepEqual(withoutKey(back.state, "scenarioHistory"), withoutKey(fresh.state, "scenarioHistory")),
      "T22 往返与从零激活 A 深比较相等")
check(deepEqual(withoutKey(back.state, "scenarioHistory"), withoutKey(stayed, "scenarioHistory")),
      "T22 往返与一直留在 A 上再次激活的结果相等")
check(back.state.scenarioHistory.prev == "tst-scn-b" and fresh.state.scenarioHistory.prev == nil,
      "唯一允许的差异是诊断用的上一剧本痕迹")
check(back.state.events.replacements["tst-event-a"] == true and back.state.events.replacements["tst-event-b"] == nil,
      "返程后 A 的替换事件应重新生效且 B 的不残留")
check(back.state.cp.bySide["tst-red"].value == 3, "返程后 CP 应重建为 A 的值")

-- 10) effectiveEdge：叠加覆盖、不改写原表与原覆盖。
local base = {
    ["tst-edge-1"] = "tst-base-plain",
    ["tst-edge-2"] = "tst-base-plain",
    ["tst-edge-3"] = "tst-base-plain",
}
local eff = scenario.effectiveEdge(stateA, base)
check(eff["tst-edge-1"].kind == "bridge" and eff["tst-edge-1"].value == true, "第 3 回合应叠加 bridge 覆盖")
check(eff["tst-edge-1"].base == "tst-base-plain" and eff["tst-edge-1"].id == "tst-edge-1",
      "覆盖记录应保留原值与格边 id")
check(eff["tst-edge-2"] == "tst-base-plain", "from=5 的覆盖在第 3 回合不应生效")
check(eff["tst-edge-3"] == "tst-base-plain", "A 不覆盖 tst-edge-3")
check(base["tst-edge-1"] == "tst-base-plain", "effectiveEdge 不得改写调用方的原表")
eff["tst-edge-1"].value = "tst-tamper"
check(stateA.map_overrides[1].value == true, "改写返回值不得影响已存覆盖")
local eff5 = scenario.effectiveEdge(
    scenario.activate(nil, "tst-scn-a", { registry = registry, edgeIndex = edgeIndex, round = 5 }).state, base)
check(eff5["tst-edge-2"].kind == "terrain" and eff5["tst-edge-2"].value == "tst-terrain-woods",
      "第 5 回合 from=5 的覆盖应生效")
check(base["tst-edge-2"] == "tst-base-plain", "第二次调用后原表仍未被改写")

-- 11) pending：列出尚未生效的剧本事项，且不改写 state。
local pend = scenario.pending(stateA)
check(#pend == 5, "第 3 回合应剩 5 项未生效事项，实际 " .. tostring(#pend))
local kinds = { reinforcement = 0, cp = 0, map_override = 0 }
for i = 1, #pend do kinds[pend[i].kind] = (kinds[pend[i].kind] or 0) + 1 end
check(kinds.reinforcement == 2 and kinds.cp == 2 and kinds.map_override == 1, "pending 应按类型分类列出")
check(deepEqual(pend, scenario.pending(stateA)), "pending 应为纯查询，重复调用结果一致")
check(#scenario.pending(scenario.activate(nil, "tst-scn-a",
      { registry = registry, edgeIndex = edgeIndex, round = 12 }).state) == 0, "回合窗末尾应无待生效事项")

-- 12) 错误路径：未知剧本、非法配置在激活时原样上报，不做部分生效。
local actUnknown = scenario.activate(stateA, "tst-scn-none", ctxA)
check(actUnknown.ok == false and actUnknown.status == "unknown_scenario", "激活未知剧本应显式报错")
local badRegistry = { ["tst-scn-bad"] = missingCfg }
local actBad = scenario.activate(nil, "tst-scn-bad", { registry = badRegistry, edgeIndex = edgeIndex })
check(actBad.ok == false and actBad.status == "missing" and #actBad.missing == 3,
      "激活缺项剧本应返回 missing 且不产出 state")
check(actBad.state == nil, "校验失败不得返回半成品 state")

print("PASS: T21/T22 scenario registry " .. tostring(checks) .. " assertions (validate missing/invalid/unknown_key, cp monotonic and per-side monotonic, edge id index, activate full rebuild, cross-scenario isolation, idempotent reactivation, A-B-A round trip, effectiveEdge overlay without mutating base, pending future items)")
