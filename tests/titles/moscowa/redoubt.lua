-- 专规 4.11／4.12 与验收 T14：大多面堡守军「抵抗失败仍抵抗」。
-- 地图用自造夹具 800 段（含 804.001 大多面堡格与自下而上的陡坡正面格边）；
-- 士气检定的修正来自 titles/moscowa/rules/assault.lua（4.31／4.47／4.48）输出；
-- 通规侧用真实的 core/an_xxx/rules/morale.lua（含 forced_outcome 与 on_failure 扩展点）。
local MapView = dofile("titles/moscowa/rules/fixtures/map_view.lua")
local rawMap = dofile("titles/moscowa/rules/fixtures/ricochet_map.lua")
local assaultMods = dofile("titles/moscowa/rules/fixtures/assault_mods.lua")
local terrainData = dofile("titles/moscowa/tables/terrain.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local assault = dofile("titles/moscowa/rules/assault.lua")({ area = MapView.view(rawMap),
    modifiers = assaultMods })
local build = dofile("titles/moscowa/rules/redoubt.lua")

local area = MapView.view(rawMap)
local redoubt = build({ area = area, terrain = terrainData, morale = morale })

local function eq(got, want, msg)
    assert(got == want, (msg or "断言") .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function yes(value, msg) assert(value, (msg or "断言")) end

-- ⓪ 注入契约
yes(not pcall(function() return build({ terrain = terrainData, morale = morale }) end),
    "缺地图视图必须报错")
yes(not pcall(function() return build({ area = area, morale = morale }) end),
    "缺地形语义数据必须报错")
yes(not pcall(function() return build({ area = area, terrain = terrainData }) end),
    "缺通规士气模块必须报错")

-- ① 守军是否在大多面堡格（4.11／4.12 的适用前提）
local inRedoubt = redoubt.state({ hex = "804.001" })
eq(inRedoubt.status, "ok")
eq(inRedoubt.in_redoubt, true)
eq(inRedoubt.terrain, "Great Redoubt")
eq(inRedoubt.rules[1], "4.12")
eq(redoubt.state({ hex = "803.001" }).in_redoubt, false, "平地格不适用")
eq(redoubt.state({ hex = "808.001" }).reason, "hex_terrain_unknown", "格地形未登记 → 报缺")
eq(redoubt.state({ hex = "807.001" }).reason, "terrain_code_unmapped", "地形代码未映射 → 报缺")
eq(redoubt.state({ hex = "804.002" }).reason, "terrain_column_undetermined",
    "水格列未定 → 报缺，不得当作「不在堡内」")
eq(redoubt.state({}).reason, "hex_missing")
eq(redoubt.state({ terrain = "Great Redoubt" }).in_redoubt, true, "也可直接给地形代码")
eq(redoubt.autoResist({ hex = "804.001" }).auto_resist, true)

-- ② 4.12 主用例（T14）：抵抗检定**失败**，但守军仍抵抗、状态不变
local failed = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 55, state = "good" },
    action = "assault", dice = 11, event_id = "E-T14-FAIL",
})
eq(failed.status, "ok")
eq(failed.outcome, "fail", "掷骰判定失败")
eq(failed.resisted, true, "T14：抵抗失败仍抵抗")
eq(failed.auto_resist, true, "4.12 自动抵抗")
eq(failed.state_kept, true, "不施加 20.1.4 的状态迁移")
eq(failed.next_state, "good", "保持原士气状态")
eq(failed.fire_doubled, false, "防御射击不加倍")
eq(failed.fire_effectiveness, "not_doubled")
eq(failed.fire_reason, "4.12")
eq(failed.column_shift, 0, "不做纵队位移")
eq(failed.rules[1], "4.12")
eq(failed.morale_result.results[1].state_kept, true)
eq(failed.morale_result.results[1].outcome, "fail")
eq(failed.morale_result.results[1].next_state, "good")
eq(failed.morale_result.failed[1], "redoubt-garrison")
eq(failed.morale_result.trace.event, "E-T14-FAIL")

-- 对照：同一掷点、同一士气的**普通格**守军走通用条文（失败 → 迁移为混乱）
local plain = redoubt.rollToStand({
    defender = { unit = "open-ground-garrison", hex = "803.001", morale = 55, state = "good" },
    action = "assault", dice = 11, event_id = "E-PLAIN",
})
eq(plain.status, "none")
eq(plain.reason, "not_great_redoubt")
eq(plain.general_rules_unchanged, true)
eq(plain.morale_result, nil, "不适用时不得代通规做检定")

-- ③ 4.12 另一半：掷骰**通过** → 防御射击加倍，位移档数原样带出
local passed = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 21, state = "good" },
    action = "assault", dice = 65, column_shift = 2, event_id = "E-T14-PASS",
})
eq(passed.status, "ok")
eq(passed.outcome, "pass")
eq(passed.resisted, true)
eq(passed.fire_doubled, true, "防御射击加倍")
eq(passed.fire_effectiveness, "doubled")
eq(passed.column_shift, 2, "未失败时位移档数原样带出")
eq(passed.column_shift_source, "per_general_rules")
eq(passed.state_kept, nil, "通过时不涉及状态替换")
eq(passed.next_state, nil)

-- ④ 与 4.31／4.47／4.48 的输出对接：陡坡正面进攻时守方抵抗 +6
local reasons = assault.reasons({
    defender = { hex = "804.001", unit = "redoubt-garrison" },
    attackers = { { unit = "attacker-1", hex = "800.002", kind = "infantry" } },
})
eq(reasons.status, "ok", "突击检定修正应能算出")
eq(#reasons.resistance, 1)
eq(reasons.resistance[1].value, 6, "4.47：全体自陡坡上行 → 守方抵抗 +6")
eq(reasons.resistance[1].unit, "redoubt-garrison")
yes(#reasons.approach == 1, "攻方接近修正合成一条")
eq(reasons.approach[1].value, -9, "自下而上跨陡坡（4.47 −6）且攻工事正面（4.31 −3）")

-- 把 assault.reasons() 的**整体输出**交进来：守方条目被采纳，攻方条目被搁置
local withReasons = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 44, state = "disorder" },
    action = "charge", dice = 62, event_id = "E-T14-MODS",
    reasons = (function()
        local list = {}
        for _, item in ipairs(reasons.approach) do list[#list + 1] = item end
        for _, item in ipairs(reasons.resistance) do list[#list + 1] = item end
        for _, item in ipairs(reasons.general) do list[#list + 1] = item end
        return list
    end)(),
})
eq(withReasons.status, "ok")
eq(withReasons.outcome, "pass", "44 + 6 = 50 > 44 → 通过")
eq(withReasons.morale_result.results[1].total_modifier, 6)
eq(#withReasons.applied_reasons, 1, "守方条目被采纳")
eq(withReasons.applied_reasons[1].rules, "4.47")
eq(#withReasons.foreign_reasons, 1, "攻方条目被搁置并如实报出")
eq(withReasons.foreign_reasons[1].unit, "attacker-1")
eq(withReasons.fire_doubled, true)
eq(withReasons.state_kept, nil)

-- 同一组修正下掷低点：失败仍抵抗，且**混乱状态保持为混乱**（不迁移到大混乱）
local disorderKept = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 44, state = "disorder" },
    action = "charge", dice = 11, event_id = "E-T14-KEEP",
    reasons = { { unit = "redoubt-garrison", source = "moscowa.4.47.resistance", value = 6,
        rules = "4.47" } },
})
eq(disorderKept.status, "ok")
eq(disorderKept.outcome, "fail")
eq(disorderKept.state_kept, true)
eq(disorderKept.next_state, "disorder", "保持混乱，不迁移到大混乱")
eq(disorderKept.resisted, true)

-- 自然 11：通用条文下必失败；本条不改变「抵抗」，但防御射击同样不加倍
local natural11 = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 66, state = "good" },
    action = "assault", dice = 11, event_id = "E-T14-11",
})
eq(natural11.outcome, "fail")
eq(natural11.morale_result.results[1].natural_11, true)
eq(natural11.resisted, true, "抵抗与否与掷骰成败无关（4.12）")
eq(natural11.fire_doubled, false)

-- ⑤ 状态未知时不假设为良好秩序
local unknownState = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 55 },
    action = "assault", dice = 12, event_id = "E-T14-UNKNOWN-STATE",
})
eq(unknownState.outcome, "fail")
eq(unknownState.state_kept, true)
eq(unknownState.state_unknown, true, "状态未知只报「未迁移」，不猜 good")
eq(unknownState.next_state, nil)

-- ⑥ 强制结果（局部替换）：override 掉的正是这次掷骰 → 拒绝推断射击效果
local forced = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 55, state = "good" },
    action = "assault", dice = 11, forced_outcome = "fail", event_id = "E-T14-FORCED",
})
eq(forced.status, "ok")
eq(forced.outcome, "fail", "声明为失败，不受骰点影响")
eq(forced.forced, true)
eq(forced.forced_outcome, "fail")
eq(forced.resisted, true)
eq(forced.state_kept, true)
eq(forced.fire_doubled, nil, "不推断加倍")
eq(forced.fire_effectiveness, "not_evaluated")
eq(forced.fire_reason, "fire_effectiveness_not_evaluated_in_forced_mode")
eq(forced.column_shift, nil)
eq(forced.morale_result.results[1].forced_skips_natural_11, true, "自然 11 标记照旧带出")

local forcedPass = redoubt.rollToStand({
    defender = { unit = "redoubt-garrison", hex = "804.001", morale = 55, state = "good" },
    action = "assault", dice = 11, forced_outcome = "pass", event_id = "E-T14-FORCED-PASS",
})
eq(forcedPass.outcome, "pass")
eq(forcedPass.fire_effectiveness, "not_evaluated")
eq(forcedPass.resisted, true)

-- 强制结果与其它输入冲突时交回通规报错（不得静默纠正）
local conflict = redoubt.rollToStand({
    defender = { unit = "elite-guard", hex = "804.001", morale = "-", state = "good" },
    action = "assault", dice = 22, forced_outcome = "fail", event_id = "E-T14-CONFLICT",
})
eq(conflict.status, "invalid")
eq(conflict.reason, "forced_outcome_conflicts_with_no_morale_value",
    "无印刷士气值的单位不接受强制失败")
eq(conflict.resisted, nil, "报错时不得给结论")

-- 无印刷士气值的守军（"-"）走 20.1.2 总是通过
local elite = redoubt.rollToStand({
    defender = { unit = "elite-guard", hex = "804.001", morale = "-", state = "good" },
    action = "assault", dice = 11, event_id = "E-T14-ELITE",
})
eq(elite.status, "ok")
eq(elite.outcome, "pass", "无印刷士气值 → 总是通过")
eq(elite.morale_result.results[1].auto, "no_morale_value")
eq(elite.resisted, true)

-- ⑦ 缺料一律报缺（T21）
eq(redoubt.rollToStand({}).reason, "defender_missing")
eq(redoubt.rollToStand({ defender = { hex = "804.001", morale = 55 },
    action = "assault", dice = 11 }).reason, "defender_unit_missing")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001" },
    action = "assault", dice = 11 }).reason, "defender_morale_missing")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001", morale = 55 },
    dice = 11 }).reason, "action_missing")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001", morale = 55 },
    action = "melee", dice = 11 }).reason, "unknown_action",
    "条文只覆盖突击与冲锋，近战不给本条的自动抵抗")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001", morale = 55 },
    action = "assault" }).reason, "dice_missing")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001", morale = 55 },
    action = "assault", dice = 11, forced_outcome = "maybe" }).reason, "unknown_forced_outcome")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "808.001", morale = 55 },
    action = "assault", dice = 11 }).reason, "hex_terrain_unknown",
    "格地形未知时不得当「不在堡内」而走通用条文")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001", morale = 55 },
    action = "assault", dice = 99 }).reason, "dice_must_be_an_ordered_2d6_value")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001", morale = 55 },
    action = "assault", dice = 11, reasons = { 5 } }).reason, "reason_must_be_a_table")
eq(redoubt.rollToStand({ defender = { unit = "u", hex = "804.001", morale = 55 },
    action = "assault", dice = 11, reasons = { { unit = "u", source = "", value = 1 } } }).status,
    "invalid", "来源为空的修正不得静默通过")

print("OK: moscowa great redoubt -- 4.12 自动抵抗：抵抗失败仍抵抗、保持士气状态、防御射击不加倍"
    .. "且不做位移；通过则加倍并原样带出位移档数；T14 与 4.31/4.47/4.48 修正对接；"
    .. "强制结果模式拒绝推断射击效果；缺料一律报缺")
