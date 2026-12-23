-- 通规 18.1–18.15、7.5.6 炮兵全套规则（验收 T09 炮兵部分、T21）。
-- 除 15.4 的比率算例外，本文件不含任何原版表值：所有夹具都是自造的最小合成表
-- （虚构 id／version／代号，条件串一律用虚构英文键），且每个夹具都经 synthetic() 检查
-- id 前缀，防止把作品表值误抄进用例——通规不得读 titles/ 或任何 moscowa.* 作品表，
-- 作品数据只能由调用方（专规段，第三段）注入。
local fire = dofile("core/an_xxx/engine/fire.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local shootingMake = dofile("core/an_xxx/rules/shooting.lua")
local artilleryMake = dofile("core/an_xxx/rules/artillery.lua")

local shooting = shootingMake({ fire = fire })
-- 主实例：注入 fire + shooting。
local artillery = artilleryMake({ fire = fire, shooting = shooting })
-- 连 shooting 都不注入：验证 18.7 转发分支不本地近似，直接报缺（T21）。
local bare = artilleryMake({ fire = fire })
-- 注入真实 rules/morale.lua：7.5.6 与既有士气模块的衔接事实。
local withMorale = artilleryMake({ fire = fire, shooting = shooting, morale = morale })
-- 桩 morale：按布尔 failed 回答，用来验收 7.5.6 条文歧义①的开关语义本身。
local stubMorale = {
    resolve = function(event, input)
        return { status = "ok", failed = input.failed == true }
    end
}
local withStubMorale = artilleryMake({ fire = fire, shooting = shooting, morale = stubMorale })

-- 第三段接线用例：真实 casualty（18.9 逐格落损）与桩 opportunity／桩 shooting（只验转发与转换）。
local stubOpportunity = {
    opportunityFire = function(spec)
        return { status = "ok", marker = spec.marker, delegated = "opportunity.opportunityFire" }
    end,
    defensiveFire = function(spec)
        return { status = "ok", marker = spec.marker, delegated = "opportunity.defensiveFire" }
    end
}
local withAll = artilleryMake({ fire = fire, shooting = shooting, casualty = casualty, morale = morale,
    opportunity = stubOpportunity })
local recordedShots = {}
local stubShooting = {
    create = function(spec)
        return { status = "ok", reason = nil, phase = { phase_id = spec.phase_id, stub = true } }
    end,
    resolveAttack = function(phase, spec)
        recordedShots[#recordedShots + 1] = spec
        return { status = "ok", reason = nil, phase_id = phase.phase_id, target_hex = spec.target_hex,
            attacks = {}, losses = 0 }
    end,
    endPhase = function(phase)
        return { status = "ok", reason = nil, finalized = true, phase_id = phase.phase_id }
    end
}
local withCommit = artilleryMake({ fire = fire, shooting = stubShooting, casualty = casualty })

local checks = 0
local function check(label, condition)
    checks = checks + 1
    assert(condition, "炮兵用例失败：" .. label)
end

-- 统一断言 status／reason 对：只查 status 会漏掉条款标签与「缺数据 vs 无事」的区别。
local function expect(out, status, reason, label)
    local ok = type(out) == "table" and out.status == status
    if reason ~= nil then ok = ok and out.reason == reason end
    check(label .. " → " .. status .. (reason and ("/" .. reason) or ""), ok)
end

-- T21：缺数据不得被当作 0／false；关键数值字段必须保持 nil。
local function nilNotZero(value, label)
    check(label, value == nil)
end

-- 自造夹具 ---------------------------------------------------------------------

local function tableOf(id, cells)
    return { id = id, version = 1, cells = cells }
end

-- 数据纪律守卫：夹具必须是自造表。
local function synthetic(table_data, label)
    check("夹具「" .. label .. "」是自造最小合成表",
        type(table_data) == "table" and type(table_data.id) == "string"
            and table_data.id:sub(1, 6) == "synth-")
    return table_data
end

-- 18.6 反炮兵：含空白格与明确无事格，用来区分「无事」与「缺数据」。
local function counterBatteryTable()
    return tableOf("synth-counter-battery", {
        ["11"] = { kind = "blank" },
        ["65"] = { kind = "result", code = "SYNTH-CB-EXPLOSION", effects = { loss = 2, target_gun = true } },
        ["66"] = { kind = "no_effect", code = "SYNTH-CB-NONE" }
    })
end

local function counterBatteryRangesTable()
    return { id = "synth-counter-battery-ranges", version = 1, ranges = {
        { lower = 11, upper = 15, kind = "blank" },
        { lower = 61, upper = 66, kind = "result", code = "SYNTH-CB-HIGH" }
    } }
end

-- 18.11／18.12 毁炮：单骰 cells 版与行式 rows 版（条件串是虚构英文键）。
local function destroyCellsTable()
    return tableOf("synth-destroy", {
        ["1"] = { kind = "result", code = "SYNTH-DESTROYED", effects = { gun_destroyed = true } },
        ["5"] = { kind = "blank" }
    })
end

local function spikeRowsTable()
    return { id = "synth-spike-guns", version = 1, rows = {
        { table = "spike", condition = "fictional_infantry_assault", dice = "2-3", code = "SYNTH-SPIKED" },
        { table = "spike", condition = "fictional_cavalry_charge", dice = "2", code = "SYNTH-SPIKED" }
    } }
end

-- 18.15.2 散射表：cells 版带方向（虚构方位名），行式版只有 drift_hexes、没有方向。
local function driftCellsTable()
    return tableOf("synth-howitzer-drift", {
        ["41"] = { kind = "result", code = "SYNTH-DRIFT", direction = "synth_north", distance = 2 }
    })
end

local function driftNoDirectionTable()
    return tableOf("synth-howitzer-drift-no-direction", {
        ["41"] = { kind = "result", code = "SYNTH-DRIFT", distance = 2 }
    })
end

local function driftNoDistanceTable()
    return tableOf("synth-howitzer-drift-no-distance", {
        ["41"] = { kind = "result", code = "SYNTH-DRIFT", direction = "synth_north" }
    })
end

local function driftBlankTable()
    return tableOf("synth-howitzer-drift-blank", { ["41"] = { kind = "blank" } })
end

-- 与已转录散射表同形：0–9 刻度、只有 drift_hexes、另有一行按 table 键区分。
local function driftRowsTable()
    return { id = "synth-howitzer-drift-rows", version = 1, rows = {
        { table = "drift", dice = "0-2", drift_hexes = "1" },
        { table = "modifier", condition = "fictional_no_los", modifier = "+2" }
    } }
end

local function secondaryTable()
    return tableOf("synth-secondary-explosion", {
        ["65"] = { kind = "result", code = "SYNTH-BLAST", effects = { loss = 1 } }
    })
end

local function resupplyRowsTable()
    return { id = "synth-ammo-resupply", version = 1, rows = {
        { table = "resupply", dice = "5-6", resupplied = true },
        { table = "resupply", dice = "1", resupplied = false },
        { table = "resupply", condition = "fictional_caisson", dice = "5-6", resupplied = true }
    } }
end

-- 18.1–18.15 通用射程段（自造边界，不是原版射程）。
local RANGES = { short = 2, medium = 5, long = 8 }

local function gunTable(id, extra)
    local gun = { unit = id, kind = "artillery", state = "deployed", has_ammo = true }
    if extra then for key, value in pairs(extra) do gun[key] = value end end
    return gun
end

local function gunAmmo(extra)
    local gun = { unit = "g1", kind = "artillery", nationality = "FR", caliber = "12", ammo_remaining = 2 }
    if extra then for key, value in pairs(extra) do gun[key] = value end end
    return gun
end

local function caisson(extra)
    local supply = { source = "caisson", distance = 3, max_distance = 5, nationality = "FR", caliber = "12",
        route = { "h1", "h2" } }
    if extra then for key, value in pairs(extra) do supply[key] = value end end
    return supply
end

-- [1] 可选开关（硬性要求 A）：18.15.2 默认关闭、白名单、取值类型、按名字典序报错 ---------

local oDefault = artillery.options()
expect(oDefault, "ok", nil, "options() 缺省")
check("缺省不启用任何可选项", next(oDefault.optional) == nil)
check("登记的唯一可选项是 howitzer（18.13 刻意不登记）",
    #oDefault.trace.supported == 1 and oDefault.trace.supported[1] == "howitzer")
local oEmpty = artillery.options({ optional = {} })
check("optional = {} 不等于开启", oEmpty.status == "ok" and next(oEmpty.optional) == nil)
local oOn = artillery.options({ optional = { howitzer = true } })
check("显式 true 才启用", oOn.status == "ok" and oOn.optional.howitzer == true)
local oOff = artillery.options({ optional = { howitzer = false } })
check("显式 false 记进 explicit_off", oOff.status == "ok" and oOff.explicit_off[1] == "howitzer")
check("显式 false 不产生效果", oOff.optional.howitzer == nil)
local oUnknown = artillery.options({ optional = { volunteer_gunners = true } })
expect(oUnknown, "invalid", "unknown_optional_rule", "未登记开关（18.13 志愿炮手不是可选）")
check("未登记名回报名字", oUnknown.optional_rule == "volunteer_gunners")
local oBad = artillery.options({ optional = { howitzer = "yes" } })
expect(oBad, "invalid", "optional_rule_must_be_boolean", "非布尔取值")
check("非布尔取值回报名字", oBad.optional_rule == "howitzer")
-- 多个非法项时按规则名字典序报第一个（"bogus" < "volunteer_gunners"），不随 pairs 顺序漂移。
local oOrder = artillery.options({ optional = { volunteer_gunners = true, bogus = true } })
check("错误按规则名字典序报出", oOrder.status == "invalid" and oOrder.optional_rule == "bogus")
expect(artillery.options("howitzer"), "invalid", "opts_must_be_a_table", "opts 非表")
expect(artillery.options({ optional = true }), "invalid", "opts_optional_must_be_a_table", "optional 非表")

-- [2] 18.1–18.2 放列／挂车、15.5.5 弹药证据 -------------------------------------------

local deployed = artillery.state({ unit = "g1", kind = "artillery", state = "deployed", action = "fire", has_ammo = true })
expect(deployed, "ok", nil, "放列有弹可射击")
check("放列有弹 can_fire = true", deployed.can_fire == true)
local limbered = artillery.state({ unit = "g1", kind = "artillery", state = "limbered", action = "fire", has_ammo = true })
expect(limbered, "none", "limbered_artillery_cannot_fire", "18.2 挂车不可射击")
check("18.2 条款标签与提醒", limbered.rule == "18.2" and limbered.prompts[1] == "artillery_limbered")
local empty = artillery.state({ unit = "g1", state = "deployed", action = "fire", has_ammo = false })
expect(empty, "none", "artillery_has_no_ammo", "15.5.5 无弹不可射击")
check("15.5.5 条款标签与提醒", empty.rule == "15.5.5" and empty.prompts[1] == "artillery_no_ammo_supply")
-- T21：action = fire 却缺 has_ammo 证据 → missing，can_fire 保持 nil（不是 false、更不是 0）。
local noEvidence = artillery.state({ unit = "g1", state = "deployed", action = "fire" })
expect(noEvidence, "missing", "has_ammo_missing", "缺弹药证据")
nilNotZero(noEvidence.can_fire, "缺弹药证据时 can_fire 不得当成 false/0")
expect(artillery.state({ unit = "g1", state = "deployed", action = "move" }), "ok", nil, "移动不读弹药证据")
expect(artillery.state({ unit = "g1" }), "missing", "artillery_state_missing", "缺状态")
expect(artillery.state({ unit = "g1", state = "packed" }), "invalid", "unknown_artillery_state", "未知状态")
expect(artillery.state({ unit = "g1", kind = "infantry", state = "deployed" }),
    "invalid", "not_an_artillery_unit", "非炮兵单位")
expect(artillery.state({ unit = "g1", state = "deployed", action = "fly" }),
    "invalid", "unknown_artillery_action", "未知动作")
-- 18.1 只判可射击性；炮连编号缺失由上层（planAttack／ammo）报，这里不重复造一个理由。

-- [3] 18.7 射程段：转发 shooting.range，缺模块显式报缺 --------------------------------

local short = artillery.band({ ranges = RANGES, distance = 1 })
expect(short, "ok", nil, "18.7 近距")
check("近距段与条款标签", short.band == "short" and short.rule == "18.7"
    and short.trace.delegated_to == "shooting.range" and short.trace.clause == "18.7")
check("中距段", artillery.band({ ranges = RANGES, distance = 3 }).band == "medium")
check("远距段", artillery.band({ ranges = RANGES, distance = 6 }).band == "long")
expect(artillery.band({ ranges = RANGES, distance = 9 }), "missing", "distance_out_of_range", "超出全部射程段")
expect(artillery.band({ ranges = RANGES, distance = 0 }),
    "invalid", "distance_must_be_a_positive_integer", "距离非正整数")
expect(artillery.band({ distance = 1 }), "missing", "ranges_missing", "缺射程段")
expect(artillery.band({ ranges = RANGES }), "missing", "distance_missing", "缺距离")
expect(artillery.band({ ranges = { short = 5, medium = 2 }, distance = 3 }),
    "invalid", "range_bounds_must_ascend", "射程段倒序")
local bareBand = bare.band({ ranges = RANGES, distance = 3 })
expect(bareBand, "missing", "shooting_module_not_injected", "未注入 shooting 模块")
nilNotZero(bareBand.band, "缺 shooting 模块时不得本地近似出射程段")

-- [4] 18.3–18.4 合射条件、同格步炮（15.7.1 第 4 项） ---------------------------------

local c2 = artillery.combine({
    target = { hex = "t9", kind = "infantry" }, ranges = RANGES,
    guns = { gunTable("g1", { distance = 4, printed_fire = 12 }),
             gunTable("g2", { distance = 4, printed_fire = 9 }) }
})
expect(c2, "ok", nil, "两炮同目标合射")
check("合射合计 = 12 + 9", c2.firepower_total == 21 and c2.combined == true)
check("逐炮给出射程段", #c2.eligible == 2 and c2.eligible[1].band == "medium" and c2.eligible[2].band == "medium")
check("同一射程段 uniform_band = true", c2.uniform_band == true)

local cMix = artillery.combine({
    target = { hex = "t9" }, ranges = RANGES,
    guns = {
        gunTable("g1", { distance = 4, printed_fire = 12 }),
        gunTable("g2", { distance = 4, printed_fire = 9, state = "limbered" }),
        gunTable("g3", { distance = 4, printed_fire = 6, has_ammo = false }),
        gunTable("g4", { distance = 4, printed_fire = 6, los = false }),
        gunTable("g5", { distance = 9, printed_fire = 6 }),
        { unit = "i1", kind = "infantry", state = "deployed", has_ammo = true, distance = 4, printed_fire = 6 }
    },
    cooperating = { { unit = "i2", kind = "infantry", strength = 6, hex = "t9" } }
})
expect(cMix, "ok", nil, "逐项排除后仍可结算")
check("只有 g1 合格", #cMix.eligible == 1 and cMix.eligible[1].unit == "g1")
check("合格数不足不成合射", cMix.combined == false and cMix.firepower_total == 12)
check("挂车排除 = 18.2", cMix.excluded[1].unit == "g2"
    and cMix.excluded[1].reason == "limbered_artillery_cannot_fire" and cMix.excluded[1].clause == "18.2")
check("无弹排除 = 15.5.5", cMix.excluded[2].unit == "g3"
    and cMix.excluded[2].reason == "artillery_has_no_ammo" and cMix.excluded[2].clause == "15.5.5")
check("无 LOS 排除 = 15.5.1", cMix.excluded[3].unit == "g4"
    and cMix.excluded[3].reason == "no_los" and cMix.excluded[3].clause == "15.5.1")
check("超程排除 = 18.3", cMix.excluded[4].unit == "g5" and cMix.excluded[4].reason == "out_of_range")
check("非炮兵不并入合射", cMix.excluded[5].unit == "i1" and cMix.excluded[5].reason == "not_artillery")
check("同格步兵单独结算", cMix.same_hex[1].unit == "i2" and cMix.same_hex[1].separate_attack == true
    and cMix.same_hex[1].clause == "15.7.1")
check("同格步兵火力不进炮兵合计", cMix.firepower_total == 12)

-- T21：任一炮连缺字段即整体 missing，合计保持 nil 而不当作 0 火力。
local cMissing = artillery.combine({
    target = { hex = "t9" }, ranges = RANGES,
    guns = {
        gunTable("g1", { distance = 4, printed_fire = 12 }),
        gunTable("g2", { distance = 4 }),
        { unit = "g3", state = "deployed", has_ammo = true, printed_fire = 6 },
        { unit = "g4", has_ammo = true, distance = 4, printed_fire = 6 },
        { unit = "g5", state = "deployed", distance = 4, printed_fire = 6 }
    }
})
expect(cMissing, "missing", "gun_fields_missing", "逐炮缺字段")
nilNotZero(cMissing.firepower_total, "缺字段时 firepower_total 不得当作 0")
check("缺字段逐个回报", #cMissing.missing_fields == 4
    and cMissing.missing_fields[1].field == "printed_fire"
    and cMissing.missing_fields[2].field == "distance"
    and cMissing.missing_fields[3].field == "state"
    and cMissing.missing_fields[4].field == "has_ammo")
expect(artillery.combine({ ranges = RANGES, guns = { gunTable("g1", { distance = 1, printed_fire = 1 }) } }),
    "missing", "target_hex_missing", "缺目标格")
expect(artillery.combine({ target = { hex = "t9" }, ranges = RANGES, guns = {} }),
    "missing", "guns_missing", "缺炮连列表")
expect(artillery.combine({ target = { hex = "t9" }, ranges = RANGES,
    guns = { gunTable("g1", { distance = 1, printed_fire = 1, state = "packed" }) } }),
    "invalid", "unknown_artillery_state", "合射中未知放列状态")

-- 18.4 条文歧义③：跨射程段合射只标注 uniform_band，不拒绝（当前取值，见 spec.md）。
local cBands = artillery.combine({
    target = { hex = "t9" }, ranges = RANGES,
    guns = { gunTable("g1", { distance = 1, printed_fire = 12 }),
             gunTable("g2", { distance = 6, printed_fire = 9 }) }
})
expect(cBands, "ok", nil, "18.4 跨射程段合射")
check("跨射程段只标注不拒绝", cBands.uniform_band == false and #cBands.bands == 2 and cBands.bands[1] == "short")

-- [5] 18.5 可用次数与弹药耗尽状态 ------------------------------------------------

local shots = artillery.availableShots({ guns = {
    { unit = "g1", shots_limit = 4, shots_used = 4 },
    { unit = "g2", shots_limit = 3, shots_used = 1 }
} })
expect(shots, "ok", nil, "逐炮可用次数")
check("耗尽炮连记入 exhausted_units", shots.any_exhausted == true and shots.exhausted_units[1] == "g1")
check("逐炮剩余与耗尽标记", shots.guns[1].remaining == 0 and shots.guns[1].exhausted == true
    and shots.guns[2].remaining == 2 and shots.guns[2].exhausted == false)
check("剩余合计", shots.remaining_total == 2 and shots.rule == "18.5")
local shotsMissing = artillery.availableShots({ guns = { { unit = "g1", shots_limit = 4 } } })
expect(shotsMissing, "missing", "shots_fields_missing", "缺 shots_used")
check("缺字段回报字段名", shotsMissing.missing_fields[1].unit == "g1"
    and shotsMissing.missing_fields[1].field == "shots_used")
local shotsNoLimit = artillery.availableShots({ guns = { { unit = "g1", shots_used = 1 } } })
expect(shotsNoLimit, "missing", "shots_fields_missing", "缺 shots_limit")
check("缺上限也回报字段名", shotsNoLimit.missing_fields[1].field == "shots_limit")
expect(artillery.availableShots({ guns = { { unit = "g1", shots_limit = 2, shots_used = 3 } } }),
    "invalid", "shots_used_exceeds_limit", "已用超出上限")

-- [6] 18.8／18.8.1／18.8.2 抵近右移两列 --------------------------------------------

local shift = artillery.adjacentShift({ artillery = true, target_adjacent = true, fire_kind = "offensive" })
expect(shift, "ok", nil, "18.8 抵近")
check("抵近右移两列", shift.column_shift == 2 and shift.rule == "18.8")
check("机会射击分支 = 18.8.1",
    artillery.adjacentShift({ artillery = true, target_adjacent = true, fire_kind = "opportunity" }).rule == "18.8.1")
check("防御射击分支 = 18.8.2",
    artillery.adjacentShift({ artillery = true, target_adjacent = true, fire_kind = "defensive" }).rule == "18.8.2")
local shiftFar = artillery.adjacentShift({ artillery = true, target_adjacent = false, fire_kind = "offensive" })
check("不相邻不右移", shiftFar.status == "ok" and shiftFar.column_shift == 0
    and shiftFar.reason == "target_not_adjacent")
check("无炮兵参战不右移",
    artillery.adjacentShift({ artillery = false, target_adjacent = true, fire_kind = "offensive" })
        .reason == "no_artillery_participating")
expect(artillery.adjacentShift({ target_adjacent = true, fire_kind = "offensive" }),
    "missing", "artillery_participation_missing", "缺参战证据")
expect(artillery.adjacentShift({ artillery = true, fire_kind = "offensive" }),
    "missing", "target_adjacency_missing", "缺相邻证据")
expect(artillery.adjacentShift({ artillery = true, target_adjacent = true }),
    "missing", "fire_kind_missing", "缺射击种类")
expect(artillery.adjacentShift({ artillery = true, target_adjacent = true, fire_kind = "banzai" }),
    "invalid", "unknown_fire_kind", "未知射击种类")
expect(artillery.adjacentShift({ artillery = "yes", target_adjacent = true, fire_kind = "offensive" }),
    "invalid", "artillery_participation_must_be_boolean", "参战证据非布尔")

-- [7] 18.14 扣弹／不扣弹／弹药耗尽与弹药车补给 -------------------------------------

local opp = artillery.ammo({ gun = gunAmmo({ ammo_remaining = 2 }), has_ammo = true, fire_kind = "opportunity" })
expect(opp, "ok", "opportunity_fire_consumes_no_ammo", "15.6／18.14 机会射击不扣弹")
check("机会射击弹耗 0、余弹不变", opp.ammo_spent == 0 and opp.remaining == 2 and opp.rule == "18.14")
local off = artillery.ammo({ gun = gunAmmo({ ammo_remaining = 2 }), has_ammo = true, fire_kind = "offensive",
    supply = { source = "inherent" } })
expect(off, "ok", nil, "进攻射击扣弹")
check("进攻射击扣 1", off.ammo_spent == 1 and off.remaining == 1 and off.exhausted == false)
local defensive = artillery.ammo({ gun = gunAmmo({ ammo_remaining = 3 }), has_ammo = true, fire_kind = "defensive",
    supply = { source = "inherent" } })
check("防御射击同样扣 1", defensive.ammo_spent == 1 and defensive.remaining == 2)
local lastRound = artillery.ammo({ gun = gunAmmo({ ammo_remaining = 1 }), has_ammo = true, fire_kind = "defensive",
    supply = { source = "inherent" } })
check("打完最后一发即 exhausted", lastRound.ammo_spent == 1 and lastRound.remaining == 0
    and lastRound.exhausted == true)
local dry = artillery.ammo({ gun = gunAmmo({ ammo_remaining = 0 }), has_ammo = true, fire_kind = "offensive",
    supply = { source = "inherent" } })
expect(dry, "incomplete", "ammo_insufficient", "弹药不足")
check("弹药不足报 shortfall 不静默", dry.shortfall == 1 and dry.ammo_spent == 1 and dry.remaining == 0)
-- 显式无弹（明确的「无事」）与缺证据（缺数据）必须分开。
local noAmmo = artillery.ammo({ gun = gunAmmo({}), has_ammo = false, fire_kind = "offensive" })
expect(noAmmo, "none", "artillery_has_no_ammo", "显式无弹")
check("显式无弹的弹耗是明确的 0", noAmmo.ammo_spent == 0 and noAmmo.exhausted == true
    and noAmmo.rule == "15.5.5")

expect(artillery.ammo({ gun = { unit = "g1" }, fire_kind = "offensive", supply = { source = "inherent" } }),
    "missing", "has_ammo_missing", "缺弹药证据")
expect(artillery.ammo({ gun = { unit = "g1" }, has_ammo = "yes", fire_kind = "offensive" }),
    "invalid", "has_ammo_must_be_boolean", "弹药证据非布尔")
expect(artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, supply = { source = "inherent" } }),
    "missing", "fire_kind_missing", "缺射击种类")
expect(artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "banzai" }),
    "invalid", "unknown_fire_kind", "未知射击种类")
local noSupply = artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "offensive" })
expect(noSupply, "missing", "supply_missing", "缺补给项")
nilNotZero(noSupply.ammo_spent, "缺补给时 ammo_spent 不得为 0")
expect(artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "offensive", supply = {} }),
    "missing", "supply_source_missing", "缺补给来源")
expect(artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "offensive", supply = { source = "wagon" } }),
    "invalid", "unknown_supply_source", "未知补给来源")
expect(artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "offensive", supply = { source = "inherent" } }),
    "missing", "ammo_remaining_missing", "缺余弹证据")
expect(artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "opportunity" }),
    "missing", "ammo_remaining_missing", "机会射击仍须余弹证据")
local untracked = artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "offensive",
    supply = { source = "inherent" }, track_remaining = false })
check("不跟踪余弹时 remaining = nil 而弹耗仍为 1",
    untracked.status == "ok" and untracked.ammo_spent == 1 and untracked.remaining == nil)
expect(artillery.ammo({ gun = {}, has_ammo = true, fire_kind = "offensive" }),
    "missing", "gun_unit_missing", "缺炮连编号")
expect(artillery.ammo({ gun = { unit = "g1", kind = "infantry" }, has_ammo = true, fire_kind = "offensive" }),
    "invalid", "not_an_artillery_unit", "非炮兵单位")
expect(artillery.ammo({ gun = { unit = "g1", ammo_remaining = -1 }, has_ammo = true, fire_kind = "offensive",
    supply = { source = "inherent" } }),
    "invalid", "ammo_remaining_must_be_a_non_negative_integer", "余弹为负")

-- 弹药车（AAW）：距离、国籍、口径、路线、禁行边、ZOI 逐项核验。
local okSupply = artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive", supply = caisson() })
check("弹药车核验通过即扣弹", okSupply.status == "ok" and okSupply.ammo_spent == 1
    and okSupply.supply.source == "caisson")
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive",
    supply = caisson({ distance = 6 }) }), "none", "supply_out_of_range", "弹药车超距")
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive",
    supply = caisson({ nationality = "RU" }) }), "none", "supply_nationality_mismatch", "弹药车国籍不符")
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive",
    supply = caisson({ caliber = "6" }) }), "none", "supply_caliber_mismatch", "弹药车口径不符")
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive",
    supply = caisson({ forbidden_edges = { "h1|h2" } }) }),
    "none", "supply_route_crosses_forbidden_edge", "补给路线越禁行边")
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive",
    supply = caisson({ zoi_hexes = { "h2" } }) }), "none", "supply_route_crosses_zoi", "补给路线越 ZOI")

local noDistance = caisson(); noDistance.distance = nil
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive", supply = noDistance }),
    "missing", "supply_distance_missing", "缺弹药车距离")
local noMax = caisson(); noMax.max_distance = nil
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive", supply = noMax }),
    "missing", "supply_max_distance_missing", "缺弹药车补给上限")
local noNationality = caisson(); noNationality.nationality = nil
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive", supply = noNationality }),
    "missing", "supply_nationality_missing", "缺弹药车国籍")
local noCaliber = caisson(); noCaliber.caliber = nil
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive", supply = noCaliber }),
    "missing", "supply_caliber_missing", "缺弹药车口径")
local noRoute = caisson(); noRoute.route = nil
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive", supply = noRoute }),
    "missing", "supply_route_missing", "缺补给路线")
expect(artillery.ammo({ gun = gunAmmo({}), has_ammo = true, fire_kind = "offensive",
    supply = caisson({ route = { "h1" } }) }), "missing", "supply_route_missing", "补给路线不足两个格")

-- [8] 18.6 反炮兵：只认自然骰，无事与缺数据分开 -------------------------------------

local cbTable = synthetic(counterBatteryTable(), "18.6 反炮兵")
local cbHit = artillery.counterBattery({ table = cbTable, dice = 65 })
expect(cbHit, "result", nil, "反炮兵命中")
check("自然高点标记与效果", cbHit.natural_high == true and cbHit.code == "SYNTH-CB-EXPLOSION"
    and cbHit.effects.loss == 2 and cbHit.trace.clause == "18.6")
local cbNoEffect = artillery.counterBattery({ table = cbTable, dice = 66 })
expect(cbNoEffect, "ok", "no_effect", "表内明确无事")
local cbBlank = artillery.counterBattery({ table = cbTable, dice = 11 })
expect(cbBlank, "none", "table_blank", "表内空白格")
nilNotZero(cbBlank.code, "空白格不携带结果代号")
expect(artillery.counterBattery({ table = cbTable, dice = 62 }),
    "missing", "table_cell_missing", "未命中单元格")
expect(artillery.counterBattery({ dice = 65 }), "missing", "table_missing", "缺表")
expect(artillery.counterBattery({ table = { id = "synth-empty", version = 1 }, dice = 65 }),
    "missing", "table_has_no_cells", "空表")
expect(artillery.counterBattery({ table = cbTable, dice = 65, dice_shift = 1 }),
    "invalid", "counter_battery_uses_natural_dice_only", "18.6 拒绝骰移（条文歧义②的当前取值）")
expect(artillery.counterBattery({ table = cbTable }), "missing", "dice_missing", "缺骰点")
expect(artillery.counterBattery({ table = cbTable, dice = 7 }),
    "invalid", "dice_must_be_an_ordered_2d6", "非法骰点")
expect(artillery.counterBattery({ table = tableOf("synth-cb-kindless", { ["65"] = { code = "X" } }), dice = 65 }),
    "missing", "table_cell_kind_missing", "cells 条目缺 kind")

local cbRanges = synthetic(counterBatteryRangesTable(), "18.6 反炮兵区间表")
check("区间式表命中", artillery.counterBattery({ table = cbRanges, dice = 63 }).code == "SYNTH-CB-HIGH")
check("区间式表空白", artillery.counterBattery({ table = cbRanges, dice = 12 }).reason == "table_blank")
expect(artillery.counterBattery({ table = cbRanges, dice = 41 }),
    "missing", "table_cell_missing", "区间式表未命中")
-- 注：查表阶段的失败（含畸形表）一律走 missing + 具体 reason，只有入参与证据类型错才走 invalid。
-- 区间重叠属「表本身畸形」，当前归为 missing/ranges_not_strictly_ascending。
expect(artillery.counterBattery({ table = { id = "synth-cb-overlap", version = 1, ranges = {
    { lower = 61, upper = 66, kind = "result" }, { lower = 60, upper = 62, kind = "blank" } } }, dice = 41 }),
    "missing", "ranges_not_strictly_ascending", "区间重叠的畸形表也显式报缺")

-- [9] 18.9 跳弹：逐格重算但一条弹道只扣一次弹 ---------------------------------------

local ricLog = {}
local ricochet = artillery.ricochet({
    has_ammo = true, distance_start = 1, ranges = RANGES,
    trajectory = { { hex = "h1" }, { hex = "h2" }, { hex = "h3", stops_ricochet = true }, { hex = "h4" } },
    recompute = function(entry, index, ctx)
        ricLog[#ricLog + 1] = { hex = entry.hex, index = index, ammo_spent = ctx.ammo_spent,
            band = ctx.band, distance = ctx.distance }
        return { status = "result", code = "SYNTH-HIT-" .. index }
    end
})
expect(ricochet, "ok", nil, "跳弹逐格结算")
check("单条弹道只扣一次弹", ricochet.ammo_deducted == 1 and ricochet.ammo_spent == 1
    and ricochet.single_charge == true and ricochet.rule == "18.9")
check("首格扣弹、后续格不扣弹", ricLog[1].ammo_spent == 1 and ricLog[2].ammo_spent == 0
    and ricLog[3].ammo_spent == 0)
check("逐格距离由近到远递增", ricLog[1].distance == 1 and ricLog[2].distance == 2 and ricLog[3].distance == 3)
check("逐格重算射程段", ricLog[1].band == "short" and ricLog[2].band == "short" and ricLog[3].band == "medium")
check("阻断格之后不再延伸", #ricochet.targets == 3 and #ricochet.skipped == 1
    and ricochet.skipped[1].hex == "h4" and ricochet.skipped[1].reason == "trajectory_stopped"
    and ricochet.stopped_at == 3)
check("逐格结果带格号与单次扣弹标记", ricochet.targets[1].hex == "h1" and ricochet.targets[1].ammo_spent == 1
    and ricochet.targets[2].ammo_spent == 0 and ricochet.targets[3].code == "SYNTH-HIT-3")

expect(artillery.ricochet({ has_ammo = true, trajectory = { { hex = "h1" } } }),
    "missing", "recompute_not_injected", "缺逐格重算回调")
expect(artillery.ricochet({ trajectory = { { hex = "h1" } }, recompute = function() return { status = "result" } end }),
    "missing", "has_ammo_missing", "缺弹药证据")
expect(artillery.ricochet({ has_ammo = "yes", trajectory = {}, recompute = function() return nil end }),
    "invalid", "has_ammo_must_be_boolean", "弹药证据非布尔")
local dryRicochet = artillery.ricochet({ has_ammo = false, trajectory = { { hex = "h1" } } })
expect(dryRicochet, "none", "artillery_has_no_ammo", "无弹不跳弹")
check("无弹时弹耗是明确的 0", dryRicochet.ammo_deducted == 0)
expect(artillery.ricochet({ has_ammo = true, recompute = function() return nil end }),
    "missing", "trajectory_missing", "缺弹道")
expect(artillery.ricochet({ has_ammo = true, trajectory = { { hex = "h1" } }, recompute = function() return nil end }),
    "missing", "distance_start_missing", "缺起始距离")
expect(artillery.ricochet({ has_ammo = true, distance_start = 1, trajectory = { { hex = "h1" }, {} },
    recompute = function() return nil end }), "missing", "trajectory_hex_missing", "弹道格缺格号")
local partial = artillery.ricochet({ has_ammo = true, distance_start = 1,
    trajectory = { { hex = "h1" }, { hex = "h2" } },
    recompute = function(entry, index)
        if index == 2 then return { status = "missing", reason = "table_cell_missing" } end
        return { status = "result", code = "SYNTH-HIT" }
    end })
expect(partial, "incomplete", "some_trajectory_hexes_unresolved", "逐格无法结算整体报 incomplete")
check("未结算格登记原因", #partial.unresolved == 1 and partial.unresolved[1].hex == "h2"
    and partial.unresolved[1].reason == "table_cell_missing")
check("已结算格仍带单次扣弹标记", #partial.targets == 1 and partial.targets[1].ammo_spent == 1)
local noResult = artillery.ricochet({ has_ammo = true, distance_start = 1, trajectory = { { hex = "h1" } },
    recompute = function() return nil end })
check("回调不返回结果也进 unresolved", noResult.status == "incomplete"
    and noResult.unresolved[1].reason == "recompute_returned_no_result")

-- [9b] 18.5 第 1–3 项：异格合射资格（缺省不判异格，行为与旧版一致）-----------------

-- 合成邻接：h1—h2—h3 一字排开；t1 与 h1、h2 相邻而与 h3 不相邻；t2 只与 h3 相邻；t3 与谁都不相邻。
local ADJ = {
    h1 = { h2 = true, t1 = true },
    h2 = { h1 = true, h3 = true, t1 = true },
    h3 = { h2 = true, t2 = true },
    t1 = { h1 = true, h2 = true },
    t2 = { h3 = true },
    t3 = {},
}
local function adjacent(a, b)
    return type(ADJ[a]) == "table" and ADJ[a][b] == true
end

local cross2 = artillery.combine({
    target = { hex = "t1" }, ranges = RANGES, adjacent = adjacent,
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h2" }) }
})
expect(cross2, "ok", nil, "18.5 第 1 项：目标与所有射手相邻 → 两格可合并")
check("异格合射标记与合计", cross2.cross_hex == true and cross2.combined == true
    and cross2.firepower_total == 21 and cross2.coordinated_by == "adjacent_target")
check("按射击格分组", type(cross2.hex_groups) == "table" and cross2.hex_groups["h1"][1] == "g1"
    and cross2.hex_groups["h2"][1] == "g2")
check("第 1 项无需将领，故不标记将领加成", cross2.general_bonus_initial_only == false
    and cross2.general_bonus_excludes_ricochet == false)

local crossDenied = artillery.combine({
    target = { hex = "t3" }, ranges = RANGES, adjacent = adjacent,
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h2" }) }
})
expect(crossDenied, "invalid", "cross_hex_combination_not_allowed", "18.5：无资格即不得合并成一次攻击")
nilNotZero(crossDenied.firepower_total, "不得给出跨格合计")
check("拒绝时回报各格与相邻事实", crossDenied.clause == "18.5"
    and #crossDenied.adjacent_to == 2 and crossDenied.adjacent_to[1].adjacent == false)

local crossGeneral = artillery.combine({
    target = { hex = "t3" }, ranges = RANGES, adjacent = adjacent,
    commanders = { { unit = "nap", hex = "h2", artillery_bonus = true } },
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h2" }) }
})
expect(crossGeneral, "ok", nil, "18.5 第 2 项：相邻两堆叠 + 炮兵加成将领")
check("将领协调的来源与所在格", crossGeneral.coordinated_by == "artillery_general"
    and crossGeneral.general_hex == "h2")
check("18.5.1 将领加成只修正最初目标、不修正后续跳弹", crossGeneral.general_bonus_initial_only == true
    and crossGeneral.general_bonus_excludes_ricochet == true)

-- 第 2 项的两个堆叠必须彼此相邻：h1 与 h3 不相邻，故即使有将领也不得合并。
local crossFar = artillery.combine({
    target = { hex = "t3" }, ranges = RANGES, adjacent = adjacent,
    commanders = { { unit = "nap", hex = "h1", artillery_bonus = true } },
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h3" }) }
})
expect(crossFar, "invalid", "cross_hex_combination_not_allowed", "18.5 第 2 项要求两个堆叠相邻")

local crossThreeNoGeneral = artillery.combine({
    target = { hex = "t3" }, ranges = RANGES, adjacent = adjacent,
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h2" }),
             gunTable("g3", { distance = 4, printed_fire = 6, hex = "h3" }) }
})
expect(crossThreeNoGeneral, "invalid", "cross_hex_combination_not_allowed", "18.5 第 3 项：三格无中央特殊将领不合并")

local crossThree = artillery.combine({
    target = { hex = "t3" }, ranges = RANGES, adjacent = adjacent,
    commanders = { { unit = "davout", hex = "h2", artillery_bonus = true, special_artillery = true } },
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h2" }),
             gunTable("g3", { distance = 4, printed_fire = 6, hex = "h3" }) }
})
expect(crossThree, "ok", nil, "18.5 第 3 项：中央堆叠有特殊能力炮兵将领 → 三个炮兵堆叠并入同一次攻击")
check("三格合计与来源", crossThree.firepower_total == 27
    and crossThree.coordinated_by == "special_artillery_general" and crossThree.general_hex == "h2"
    and #crossThree.hex_groups["h1"] + #crossThree.hex_groups["h2"] + #crossThree.hex_groups["h3"] == 3)

-- 中央将领必须在**中央**：把特殊将领放在 h1（只与 h2 相邻、与 h3 不相邻）不算中央。
local crossNotCentral = artillery.combine({
    target = { hex = "t3" }, ranges = RANGES, adjacent = adjacent,
    commanders = { { unit = "davout", hex = "h1", special_artillery = true } },
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h2" }),
             gunTable("g3", { distance = 4, printed_fire = 6, hex = "h3" }) }
})
expect(crossNotCentral, "invalid", "cross_hex_combination_not_allowed", "18.5 第 3 项要求将领在中央堆叠")

expect(artillery.combine({
    target = { hex = "t1" }, ranges = RANGES,
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9, hex = "h2" }) }
}), "missing", "hex_adjacency_not_injected", "异格合射缺邻接注入 → 报缺，不猜相邻")
expect(artillery.combine({
    target = { hex = "t1" }, ranges = RANGES, adjacent = adjacent,
    guns = { gunTable("g1", { distance = 4, printed_fire = 12, hex = "h1" }),
             gunTable("g2", { distance = 4, printed_fire = 9 }) }
}), "missing", "gun_hex_missing", "部分炮连缺射击格 → 报缺，不按同格放行")

-- 同格（不给 hex）保持旧行为：不判异格资格，也不要求 adjacent。
local sameHexLegacy = artillery.combine({
    target = { hex = "t1" }, ranges = RANGES,
    guns = { gunTable("g1", { distance = 4, printed_fire = 12 }),
             gunTable("g2", { distance = 4, printed_fire = 9 }) }
})
expect(sameHexLegacy, "ok", nil, "同格合射不受异格资格影响")
check("同格不标 cross_hex", sameHexLegacy.cross_hex == false and sameHexLegacy.hex_groups == nil)

-- [9c] 18.9.5／18.9.6：格脊双格各一次攻击、火力减半、仍只扣一弹 ---------------------

local ridgeLog = {}
local ridgeShot = artillery.ricochet({
    has_ammo = true, distance_start = 3, ranges = RANGES,
    trajectory = {
        { hex = "r1", ridge_targets = {
            { hex = "r1", target = { firepower = 12, defense = 6, dice = 33 } },
            { hex = "r2", target = { firepower = 12, defense = 6, dice = 33 } } } },
        { hex = "r3" },
    },
    recompute = function(entry, index, ctx)
        ridgeLog[#ridgeLog + 1] = { hex = entry.hex, half = ctx.half_firepower, ridge = ctx.ridge,
            peer = ctx.ridge_peer, ammo_spent = ctx.ammo_spent, clause = ctx.clause }
        return { status = "ok", losses = 0 }
    end
})
expect(ridgeShot, "ok", nil, "18.9.5 格脊两格各结算一次")
check("共用格脊的两格都下单，弹道继续到后续格", #ridgeShot.targets == 3
    and ridgeShot.targets[1].hex == "r1" and ridgeShot.targets[2].hex == "r2"
    and ridgeShot.targets[3].hex == "r3")
check("两格都按 ½ 火力并要求标记", ridgeLog[1].half == true and ridgeLog[2].half == true
    and ridgeShot.targets[1].half_firepower == true and ridgeShot.targets[2].half_firepower == true)
check("两格互为 ridge_peer 且登记格脊对", ridgeLog[1].peer == "r2" and ridgeLog[2].peer == "r1"
    and ridgeShot.targets[1].ridge_hexes[2] == "r2" and ridgeShot.targets[1].ridge_index == 1)
check("18.9.6 一条弹道只扣一次弹（格脊两格合计仍为 1）", ridgeShot.ammo_deducted == 1
    and ridgeShot.ammo_spent == 1 and ridgeShot.single_charge == true
    and ridgeShot.targets[1].ammo_spent == 1 and ridgeShot.targets[2].ammo_spent == 0)
check("格脊格标 18.9.5 条号", ridgeLog[1].clause == "18.9.5")

expect(artillery.ricochet({ has_ammo = true, distance_start = 1,
    trajectory = { { hex = "r1", ridge_targets = { { hex = "r1" } } } },
    recompute = function() return { status = "ok" } end }),
    "invalid", "ridge_targets_must_hold_two_hexes", "格脊必须恰好两格")
expect(artillery.ricochet({ has_ammo = true, distance_start = 1,
    trajectory = { { hex = "r1", ridge_targets = { { hex = "r1" }, { hex = "r1" } } } },
    recompute = function() return { status = "ok" } end }),
    "invalid", "ridge_targets_must_be_two_distinct_hexes", "格脊两格不得同号")
expect(artillery.ricochet({ has_ammo = true, distance_start = 1,
    trajectory = { { hex = "r1", ridge_targets = { { hex = "r1" }, {} } } },
    recompute = function() return { status = "ok" } end }),
    "missing", "ridge_target_hex_missing", "格脊格缺格号")

-- 半火力在默认回调里落到同一张表的同一列比较上（不另造表、不取整）。
local halfTable = synthetic({ id = "synth-half-fire", version = 1,
    columns = { { id = "c1", numerator = 1, denominator = 4 }, { id = "c2", numerator = 1, denominator = 2 },
                { id = "c3", numerator = 1, denominator = 1 } },
    rows = { [33] = { c1 = { kind = "result", code = "SYNTH-H1", effects = { losses = 1 } },
                      c2 = { kind = "result", code = "SYNTH-H2", effects = { losses = 2 } },
                      c3 = { kind = "result", code = "SYNTH-H3", effects = { losses = 3 } } } } },
    "18.9.5 半火力")
local fullShot = artillery.ricochetRecompute({ hex = "r1",
    target = { firepower = 12, defense = 10, dice = 33, table = halfTable } }, 1, { band = "short" })
expect(fullShot, "ok", nil, "未减半的火力走原列")
check("12:10 落在 c3", fullShot.result_code == "SYNTH-H3" and fullShot.firepower_used == 12
    and fullShot.half_firepower == nil)
local halfShot = artillery.ricochetRecompute({ hex = "r1",
    target = { firepower = 12, defense = 10, dice = 33, table = halfTable } }, 1,
    { band = "short", half_firepower = true, ridge_hexes = { "r1", "r2" }, ridge_peer = "r2" })
expect(halfShot, "ok", nil, "18.9.5 格脊格按 ½ 火力结算")
check("½ 后 6:10 落在 c2，且保留印刷值与实算值", halfShot.result_code == "SYNTH-H2"
    and halfShot.firepower_used == 6 and halfShot.printed_firepower == 12
    and halfShot.half_firepower == true and halfShot.losses == 2 and halfShot.ridge_peer == "r2")

-- [10] 18.11／18.12 毁炮（单骰）与刺塞火炮行式表 -----------------------------------

local destroyTable = synthetic(destroyCellsTable(), "18.11 毁炮")
local destroyed = artillery.destroy({ table = destroyTable, die = 1, gun = { unit = "g1" } })
expect(destroyed, "result", nil, "毁炮查表命中")
check("毁炮结果与条款标签", destroyed.code == "SYNTH-DESTROYED" and destroyed.effects.gun_destroyed == true
    and destroyed.die == 1 and destroyed.trace.clause[1] == "18.11" and destroyed.trace.clause[2] == "18.12")
expect(artillery.destroy({ table = destroyTable, die = 5, gun = { unit = "g1" } }),
    "none", "table_blank", "毁炮表空白格")
expect(artillery.destroy({ table = destroyTable, die = 65, gun = { unit = "g1" } }),
    "invalid", "die_must_be_a_single_d6", "合法的有序双骰 65 不算单骰")
expect(artillery.destroy({ table = destroyTable, die = 6, gun = { unit = "g1" } }),
    "missing", "table_cell_missing", "毁炮未命中")
expect(artillery.destroy({ die = 1, gun = { unit = "g1" } }), "missing", "table_missing", "缺毁炮表")
expect(artillery.destroy({ table = destroyTable, die = 1 }), "missing", "gun_unit_missing", "缺炮连")
expect(artillery.destroy({ table = destroyTable, gun = { unit = "g1" } }), "missing", "die_missing", "缺毁炮骰")

local spike = synthetic(spikeRowsTable(), "18.12 刺塞火炮行式表")
check("18.12 行式表按 condition 命中",
    artillery.destroy({ table = spike, die = 2, gun = { unit = "g1" },
        condition = "fictional_infantry_assault" }).code == "SYNTH-SPIKED")
check("区间串 2-3 覆盖 3",
    artillery.destroy({ table = spike, die = 3, gun = { unit = "g1" },
        condition = "fictional_infantry_assault" }).code == "SYNTH-SPIKED")
check("单值串 2 只覆盖 2",
    artillery.destroy({ table = spike, die = 2, gun = { unit = "g1" },
        condition = "fictional_cavalry_charge" }).code == "SYNTH-SPIKED")
expect(artillery.destroy({ table = spike, die = 3, gun = { unit = "g1" },
    condition = "fictional_cavalry_charge" }), "missing", "table_cell_missing", "条件不符不命中")
check("缺 kind 但可读字段齐全时补成 result",
    artillery.destroy({ table = spike, die = 2, gun = { unit = "g1" },
        condition = "fictional_infantry_assault" }).cell.synthesized_kind == true)
expect(artillery.destroy({ table = { id = "synth-spike-kindless", version = 1,
    rows = { { dice = "1-6" } } }, die = 1, gun = { unit = "g1" } }),
    "missing", "table_row_kind_missing", "行既无 kind 又无可读字段")
-- 已转录表里「6-射程」这类解析不出的区间串会被跳过，不得误命中。
expect(artillery.destroy({ table = { id = "synth-spike-unparsed", version = 1,
    rows = { { dice = "6-range", code = "X" } } }, die = 6, gun = { unit = "g1" } }),
    "missing", "table_cell_missing", "解析不出的区间串不误命中")

-- [11] 18.13 志愿炮手：常规条文，前提是证据不是开关 ---------------------------------

expect(artillery.volunteerGunners({ gun = { unit = "g1" } }),
    "missing", "napoleon_presence_missing", "缺拿破仑在场证据")
expect(artillery.volunteerGunners({ gun = { unit = "g1" }, napoleon_present = true }),
    "missing", "old_guard_evidence_missing", "缺老近卫军身份证据")
expect(artillery.volunteerGunners({ gun = { unit = "g1" }, napoleon_present = false, old_guard = true }),
    "none", "napoleon_not_present", "拿破仑不在场")
expect(artillery.volunteerGunners({ gun = { unit = "g1" }, napoleon_present = true, old_guard = false }),
    "none", "not_old_guard_unit", "非老近卫军")
expect(artillery.volunteerGunners({ gun = { unit = "g1" }, napoleon_present = true, old_guard = true,
    pool = { strength_points = 6 } }), "missing", "gunner_losses_missing", "缺可征召伤亡数")
expect(artillery.volunteerGunners({ gun = { unit = "g1", gunner_losses = 3 }, napoleon_present = true,
    old_guard = true }), "missing", "volunteer_strength_pool_missing", "缺可折算兵力")
expect(artillery.volunteerGunners({ gun = { unit = "g1", gunner_losses = 3 }, napoleon_present = "yes",
    old_guard = true, pool = { strength_points = 6 } }),
    "invalid", "napoleon_present_must_be_boolean", "在场证据非布尔")

local volunteers = artillery.volunteerGunners({ gun = { unit = "g1", gunner_losses = 3 },
    napoleon_present = true, old_guard = true, pool = { strength_points = 6 } })
expect(volunteers, "ok", nil, "18.13 志愿炮手结算")
check("17.4 默认 2 兵力点补 1 点", volunteers.ratio == 2 and volunteers.strength_points_spent == 6
    and volunteers.casualties_restored == 3 and volunteers.rule == "18.13")
check("18.13 不登记为可选条文", volunteers.trace.optional == false)
local volunteersRatio = artillery.volunteerGunners({ gun = { unit = "g1", gunner_losses = 2 },
    napoleon_present = true, old_guard = true, pool = { strength_points = 9 },
    ratio = { strength_points_per_casualty = 3 } })
check("倍数可由调用方覆盖", volunteersRatio.ratio == 3 and volunteersRatio.strength_points_spent == 6)
local volunteersShort = artillery.volunteerGunners({ gun = { unit = "g1", gunner_losses = 3 },
    napoleon_present = true, old_guard = true, pool = { strength_points = 4 } })
expect(volunteersShort, "incomplete", "insufficient_strength_points", "可折算兵力不足")
check("兵力不足报差额且不虚报补员", volunteersShort.shortfall == 2
    and volunteersShort.casualties_restored == 0)

-- [12] 18.15.2 榴弹炮分队：可选开关默认关闭，开启后散射与次级爆炸 ---------------------

local OPTS_ON = { optional = { howitzer = true } }
local drift = synthetic(driftCellsTable(), "18.15.2 散射")
local driftRows = synthetic(driftRowsTable(), "18.15.2 行式散射")
local howitzerOff = artillery.howitzer({ dice = 41, table = drift })
expect(howitzerOff, "none", "optional_rule_not_enabled", "可选规则默认关闭")
check("默认关闭给出标准流程标签且不产出散射", howitzerOff.default == "standard_flow"
    and howitzerOff.drift == nil and howitzerOff.optional_rule == "howitzer")

local howitzerOn = artillery.howitzer({ opts = OPTS_ON, dice = 41, table = drift, target = { hex = "t9" } })
expect(howitzerOn, "result", nil, "开启后散射查表")
check("方向来自表单元格", howitzerOn.drift.direction == "synth_north"
    and howitzerOn.drift.direction_source == "table")
check("格数取自单元格 distance", howitzerOn.drift.distance == 2
    and howitzerOn.drift.dice_scale == "order_2d6")
check("未要求次级爆炸时不报缺也不当无爆炸", howitzerOn.secondary_status == "not_requested"
    and howitzerOn.secondary_explosion == nil and howitzerOn.rule == "18.15.2")
-- 开启不改变未开启者的结果：缺省态与显式 false 态逐字段一致。
local howitzerExplicitOff = artillery.howitzer({ opts = { optional = { howitzer = false } }, dice = 41, table = drift })
check("显式 false 与缺省态结果一致", howitzerExplicitOff.status == howitzerOff.status
    and howitzerExplicitOff.reason == howitzerOff.reason and howitzerExplicitOff.default == howitzerOff.default)
expect(artillery.howitzer({ opts = { optional = { howitzer = 1 } }, dice = 41, table = drift }),
    "invalid", "optional_rule_must_be_boolean", "开关取值非法即拒绝，不静默")
expect(artillery.howitzer({ opts = OPTS_ON }), "missing", "dice_missing", "缺散射骰")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 41 }), "missing", "table_missing", "缺散射表")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 41, table = driftNoDirectionTable() }),
    "missing", "drift_direction_missing", "方向两者都缺")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 41, table = driftNoDistanceTable() }),
    "missing", "drift_distance_missing", "格数两者都缺")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 41, table = driftBlankTable() }),
    "none", "table_blank", "散射空白格")

local blast = synthetic(secondaryTable(), "18.15.2 次级爆炸")
local howitzerSecondary = artillery.howitzer({ opts = OPTS_ON, dice = 41, table = drift,
    secondary = { dice = 65, table = blast } })
check("次级爆炸结算", howitzerSecondary.secondary_status == "result"
    and howitzerSecondary.secondary_explosion.code == "SYNTH-BLAST")
check("缺次级爆炸骰点时显式报缺而不是当成无爆炸",
    artillery.howitzer({ opts = OPTS_ON, dice = 41, table = drift, secondary = { table = blast } })
        .secondary_reason == "secondary_dice_missing")
check("缺次级爆炸表时报 table_missing",
    artillery.howitzer({ opts = OPTS_ON, dice = 41, table = drift, secondary = { dice = 65 } })
        .secondary_reason == "table_missing")

-- 已转录散射表同形的行式表：0–9 刻度、只有 drift_hexes、没有方向（薄适配层要补的两件事）。
local howitzerRows = artillery.howitzer({ opts = OPTS_ON, dice = 1, dice_scale = "zero_to_nine",
    table = driftRows, target = { hex = "t9" }, direction = "synth_east" })
check("行式表 drift_hexes 转成格数", howitzerRows.drift.distance == 1)
check("方向由 spec.direction 补上并标注来源", howitzerRows.drift.direction == "synth_east"
    and howitzerRows.drift.direction_source == "caller")
check("0–9 刻度显式声明后可用", howitzerRows.drift.dice_scale == "zero_to_nine")
check("行式表按 row_table 默认筛 drift 行，不误命中 modifier 行",
    howitzerRows.drift.cell.table == "drift" and howitzerRows.drift.cell.modifier == nil)
expect(artillery.howitzer({ opts = OPTS_ON, dice = 7, dice_scale = "zero_to_nine", table = driftRows,
    direction = "synth_east" }), "missing", "table_cell_missing", "行式表未命中")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 1, dice_scale = "percentile", table = driftRows,
    direction = "synth_east" }), "invalid", "unknown_dice_scale", "未知骰刻度")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 41, dice_scale = "zero_to_nine", table = driftRows,
    direction = "synth_east" }), "invalid", "dice_out_of_scale_zero_to_nine", "骰点越过刻度")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 1, dice_scale = "zero_to_nine", table = driftRows }),
    "missing", "drift_direction_missing", "行式表无方向且调用方也没给")
expect(artillery.howitzer({ opts = OPTS_ON, dice = 12, table = drift, dice_scale = "order_2d6",
    direction = "synth_east" }), "missing", "table_cell_missing", "方向有但单元格未命中")

-- [13] 18.15.5 起火（自然 65/66、不叠加、空格也放标记）与 7.5.6 灭火 ------------------

local fireOnTown = artillery.ignition({ attack = "howitzer", dice = 65, event_id = "E-ART-1",
    target = { hex = "t9", terrain = "town", units = {} } })
expect(fireOnTown, "result", "natural_65_or_66", "自然 65 火烧城镇")
check("起火标记", fireOnTown.ignited == true and fireOnTown.marker_added == true
    and fireOnTown.marker.kind == "fire" and fireOnTown.marker.hex == "t9")
check("空格起火也放标记", fireOnTown.empty_hex_marked == true and fireOnTown.occupied == false
    and fireOnTown.occupancy_unknown == false)
check("起火登记士气交接但不猜修正", fireOnTown.morale_hook.event_id == "E-ART-1"
    and fireOnTown.morale_hook.cause == "fire" and fireOnTown.morale_hook.clause == "18.15.5"
    and fireOnTown.morale_hook.modifier == "missing")
local fireOnVillage = artillery.ignition({ attack = "howitzer", dice = 66,
    target = { hex = "t10", terrain = "village", units = { { unit = "u1" } } } })
check("自然 66 火烧村庄且非空格不放「空格」标记", fireOnVillage.ignited == true
    and fireOnVillage.empty_hex_marked == false and fireOnVillage.occupied == true)
local fireOccupancyUnknown = artillery.ignition({ attack = "howitzer", dice = 65,
    target = { hex = "t11", terrain = "town" } })
check("格内占位未知时不猜成空格", fireOccupancyUnknown.ignited == true
    and fireOccupancyUnknown.occupancy_unknown == true and fireOccupancyUnknown.empty_hex_marked == false)
local fireDuplicate = artillery.ignition({ attack = "howitzer", dice = 66,
    target = { hex = "t10", terrain = "village", already_lit = true } })
expect(fireDuplicate, "ok", "already_lit_no_stacking", "已有火标记不重复叠加")
check("不叠加：不再加标记也不重复触发", fireDuplicate.duplicate == true
    and fireDuplicate.marker_added == false and fireDuplicate.ignited == false)
check("不叠加时仍报出起火格（供显示层去重）", fireDuplicate.fire_hexes[1] == "t10")
local fireNot6566 = artillery.ignition({ attack = "howitzer", dice = 61, target = { hex = "t9", terrain = "town" } })
expect(fireNot6566, "ok", "dice_not_65_or_66", "非 65/66 不起火")
check("非 65/66 是明确的未起火", fireNot6566.ignited == false and fireNot6566.marker_added == false)
expect(artillery.ignition({ attack = "howitzer", dice = 65, target = { hex = "t9", terrain = "open" } }),
    "none", "terrain_not_ignitable", "非可燃地形")
expect(artillery.ignition({ attack = "infantry", dice = 65, target = { hex = "t9", terrain = "town" } }),
    "none", "only_howitzer_attacks_ignite", "只有榴弹炮攻击起火")
local fireNoDice = artillery.ignition({ attack = "howitzer", target = { hex = "t9", terrain = "town" } })
expect(fireNoDice, "missing", "dice_missing", "缺自然骰")
nilNotZero(fireNoDice.ignited, "缺骰点时不猜成未起火")
expect(artillery.ignition({ attack = "howitzer", dice = 65, target = { hex = "t9", terrain = "town" },
    dice_shift = 1 }), "invalid", "ignition_uses_natural_dice_only", "起火只认自然骰")
expect(artillery.ignition({ attack = "howitzer", dice = 7, target = { hex = "t9", terrain = "town" } }),
    "invalid", "dice_must_be_an_ordered_2d6", "非法骰点")
expect(artillery.ignition({ attack = "howitzer", dice = 65, target = { hex = "t9" } }),
    "missing", "target_terrain_missing", "缺地形")
expect(artillery.ignition({ attack = "howitzer", dice = 65, target = { terrain = "town" } }),
    "missing", "target_hex_missing", "缺格号")
expect(artillery.ignition({ dice = 65, target = { hex = "t9", terrain = "town" } }),
    "missing", "attack_kind_missing", "缺攻击种类")
expect(artillery.ignition({ attack = "howitzer", dice = 65, target = { hex = "t9", terrain = "town",
    occupied = "maybe" } }), "invalid", "occupied_must_be_boolean", "占位证据非布尔")
check("未给事件号时不登记士气交接",
    artillery.ignition({ attack = "howitzer", dice = 65, target = { hex = "t9", terrain = "town" } }).morale_hook == nil)

local extinguish = artillery.extinguish({ hexes = { { hex = "t9", die = 5 }, { hex = "t10", die = 2 },
    { hex = "t11", die = 6 } } })
expect(extinguish, "ok", nil, "逐格掷灭火单骰")
check("5／6 灭火、其余不灭", #extinguish.extinguished_hexes == 2
    and extinguish.extinguished_hexes[1] == "t9" and extinguish.extinguished_hexes[2] == "t11")
check("逐格报出掷骰结果与原因", extinguish.hexes[2].rolled == true
    and extinguish.hexes[2].extinguished == false and extinguish.hexes[2].reason == "die_below_5"
    and extinguish.hexes[2].clause == "7.5.6")
check("没有士气输入就不做士气检定", extinguish.morale_checked == false and extinguish.rule == "7.5.6")
local extinguishMissingDie = artillery.extinguish({ hexes = { { hex = "t9", die = 5 }, { hex = "t10" } } })
expect(extinguishMissingDie, "missing", "fire_hex_die_missing", "缺灭火单骰")
check("缺单骰定位到具体格", extinguishMissingDie.missing_fields[1].hex == "t10"
    and extinguishMissingDie.missing_fields[1].field == "die")
expect(artillery.extinguish({ hexes = { { hex = "t9", die = 9 } } }),
    "invalid", "die_must_be_a_single_d6", "非法灭火骰")
expect(artillery.extinguish({ hexes = { { die = 5 } } }), "missing", "fire_hex_missing", "缺格号")
expect(artillery.extinguish({ hexes = {} }), "missing", "fire_hexes_missing", "缺起火格列表")
expect(artillery.extinguish({ hexes = { { hex = "t9", die = 5 } }, morale_event = { id = "E-ART-2" },
    morale_input = { dice = 21, stack = {} } }),
    "missing", "morale_module_not_injected", "有士气输入但缺 morale 模块")

-- 桩 morale：验收 7.5.6 条文歧义①的开关语义本身（默认不掷、可覆盖）。
local stubFail = withStubMorale.extinguish({ hexes = { { hex = "t9", die = 5 } },
    morale_event = { id = "E-ART-3" }, morale_input = { failed = true } })
check("士气失败默认不再掷灭火单骰", stubFail.morale_failed == true and stubFail.rolled == false)
check("士气失败时逐格报 morale_failed 且不灭火", stubFail.hexes[1].rolled == false
    and stubFail.hexes[1].reason == "morale_failed" and #stubFail.extinguished_hexes == 0)
local stubOverride = withStubMorale.extinguish({ hexes = { { hex = "t9", die = 5 } },
    morale_event = { id = "E-ART-4" }, morale_input = { failed = true }, roll_if_morale_fails = true })
check("roll_if_morale_fails 覆盖后仍掷骰", stubOverride.rolled == true
    and stubOverride.hexes[1].extinguished == true)
local stubPass = withStubMorale.extinguish({ hexes = { { hex = "t9", die = 5 } },
    morale_event = { id = "E-ART-5" }, morale_input = { failed = false } })
check("士气通过则照常掷灭火单骰", stubPass.morale_checked == true and stubPass.rolled == true
    and stubPass.hexes[1].extinguished == true)

-- [14] 与真实 rules/morale.lua 的衔接（第三段已修：按 failed 数组语义判定） ----------------

local realEvent = morale.newEvent({ id = "E-ART-REAL", cause = "fire" })
local realExtinguish = withMorale.extinguish({ hexes = { { hex = "t9", die = 5 } }, morale_event = realEvent,
    morale_input = { dice = 21, stack = { { id = "u-fire", morale = 24 } } } })
check("真实 morale 完成一次士气检定", realExtinguish.status == "ok" and realExtinguish.morale_checked == true)
check("整堆叠士气失败已记录", realExtinguish.morale.results[1].outcome == "fail"
    and realExtinguish.morale.failed[1] == "u-fire")
check("真实 morale 的失败名单是数组而非布尔",
    type(realExtinguish.morale.failed) == "table" and #realExtinguish.morale.failed == 1)
-- 第三段修复：morale.lua 的 failed 是数组（{ "u-fire" }），artillery 现在读 #failed > 0，
-- 因此真实 morale 下整堆叠失败会挡住掷灭火单骰（不再出现 morale_failed=false、rolled=true）。
check("整堆叠士气失败 → 不掷灭火单骰", realExtinguish.morale_failed == true
    and realExtinguish.rolled == false and realExtinguish.hexes[1].rolled == false
    and realExtinguish.hexes[1].reason == "morale_failed" and #realExtinguish.extinguished_hexes == 0)
-- 对照：整堆叠通过（空 failed 数组）→ 照常掷灭火单骰。
local realPassEvent = morale.newEvent({ id = "E-ART-REAL-PASS", cause = "fire" })
local realPass = withMorale.extinguish({ hexes = { { hex = "t9", die = 5 } }, morale_event = realPassEvent,
    morale_input = { dice = 21, stack = { { id = "u-pass", morale = 11, auto_pass = true } } } })
check("整堆叠士气通过已记录", realPass.morale.results[1].outcome == "pass" and #realPass.morale.failed == 0)
check("整堆叠士气通过 → 照常掷灭火单骰", realPass.morale_failed == false and realPass.rolled == true
    and realPass.hexes[1].extinguished == true)
-- roll_if_morale_fails 覆盖仍然管用：真实 morale 判定失败，但显式要求仍掷。
local realOverride = withMorale.extinguish({ hexes = { { hex = "t9", die = 5 } },
    morale_event = morale.newEvent({ id = "E-ART-REAL-OVERRIDE", cause = "fire" }),
    morale_input = { dice = 21, stack = { { id = "u-fire", morale = 24 } } }, roll_if_morale_fails = true })
check("真实 morale 失败但覆盖开关打开 → 仍掷骰", realOverride.morale_failed == true
    and realOverride.rolled == true and realOverride.hexes[1].extinguished == true)

-- [15] 18.14.3 再补给：成功点数不写死在通规 ----------------------------------------

local resupplyOk = artillery.resupply({ die = 5, success_dice = { 5, 6 } })
expect(resupplyOk, "ok", "resupplied", "调用方给出成功点数")
check("成功点数来自调用方", resupplyOk.resupplied == true
    and resupplyOk.source == "caller_success_dice" and resupplyOk.rule == "18.14.3")
local resupplyFail = artillery.resupply({ die = 3, success_dice = { 5, 6 } })
expect(resupplyFail, "ok", "resupply_failed", "调用方成功点数未命中")
check("未命中是明确的失败而非缺数据", resupplyFail.resupplied == false)
expect(artillery.resupply({ die = 5 }), "missing", "table_missing", "既无表又无成功点数")
expect(artillery.resupply({}), "missing", "die_missing", "缺再补给骰")
expect(artillery.resupply({ die = 7, success_dice = { 5 } }),
    "invalid", "die_must_be_a_single_d6", "再补给骰非单骰")
expect(artillery.resupply({ die = 5, success_dice = { 0 } }),
    "invalid", "success_dice_must_be_single_d6s", "成功点数含非法骰")
local resupplyRows = synthetic(resupplyRowsTable(), "18.14.3 再补给行式表")
check("行式表成功", artillery.resupply({ die = 6, table = resupplyRows }).resupplied == true)
check("行内可显式否定", artillery.resupply({ die = 1, table = resupplyRows }).resupplied == false)
check("行式表按 condition 筛中",
    artillery.resupply({ die = 5, table = resupplyRows, condition = "fictional_caisson" }).resupplied == true)
expect(artillery.resupply({ die = 2, table = resupplyRows }), "missing", "table_cell_missing", "行式表未命中")
expect(artillery.resupply({ die = 5, table = resupplyRows, condition = "fictional_other" }),
    "missing", "table_cell_missing", "条件不符不命中")
check("缺 kind 但有 ammo 字段时补成 result",
    artillery.resupply({ die = 3, table = { id = "synth-resupply-synth", version = 1,
        rows = { { table = "resupply", dice = "3", ammo = 2 } } } }).resupplied == true)

-- [16] planAttack：步骤、待办、表需求与开关冻结（第二段接线的统一入口） ----------------

local function planSpec(extra)
    local spec = {
        gun = { unit = "g1", kind = "artillery", state = "deployed", has_ammo = true,
            ammo_remaining = 2, distance = 4 },
        target = { hex = "t9", terrain = "town", adjacent = true },
        ranges = RANGES, fire_kind = "offensive", supply = { source = "inherent" }
    }
    if extra then for key, value in pairs(extra) do spec[key] = value end end
    return spec
end

local freezeOpts = { optional = { howitzer = true } }
local plan = artillery.planAttack(planSpec({ opts = freezeOpts }))
expect(plan, "ok", nil, "完整计划")
check("步骤按 18.1→18.2→18.7→18.8→18.14→18.15.2 排序", #plan.steps == 5
    and plan.steps[1].step == "state" and plan.steps[2].step == "band"
    and plan.steps[3].step == "adjacent_shift" and plan.steps[4].step == "ammo"
    and plan.steps[5].step == "howitzer")
check("计划给出射程段／列移／弹耗／余弹", plan.plan.band == "medium" and plan.plan.column_shift == 2
    and plan.plan.ammo_spent == 1 and plan.plan.remaining == 1)
check("登记要注入的四张火力表 + 已启用的散射表", plan.table_requirements[1] == "fire_table"
    and plan.table_requirements[4] == "density" and plan.table_requirements[5] == "artillery_howitzer_drift")
check("选列与损失交回既有模块", plan.delegates.ratio_and_lookup == "engine/fire.lua (15.4)"
    and plan.delegates.casualties == "rules/casualty.lua (17.1、17.1.1.1、18.10.5)"
    and plan.delegates.morale == "rules/morale.lua (20.1)"
    and plan.delegates.opportunity_fire == "rules/opportunity.lua (15.6、18.8.1、18.14)")
check("起火登记为待办（通规不注入该表）",
    plan.pending[4] == "ignition_check_18_15_5_injected_table_none")
-- 开关随计划冻结：计划产出后改调用方的 opts 表不影响本次计划。
freezeOpts.optional.howitzer = false
check("开关随计划冻结", plan.trace.frozen_optional.howitzer == true
    and plan.plan.optional.howitzer == true)
check("开启但本次未要求榴弹炮 → not_requested 且不算问题", plan.plan.howitzer_enabled == true
    and plan.plan.howitzer_requested == false and plan.plan.howitzer_status == "not_requested"
    and #plan.problems == 0)

local planPlain = artillery.planAttack(planSpec({}))
check("未开启可选规则时其余各步结果一致", planPlain.status == "ok"
    and planPlain.plan.band == plan.plan.band and planPlain.plan.ammo_spent == plan.plan.ammo_spent
    and planPlain.plan.column_shift == plan.plan.column_shift
    and planPlain.plan.howitzer_status == "disabled"
    and planPlain.table_requirements[5] == nil)
local planRequestedOff = artillery.planAttack(planSpec({ howitzer = { dice = 41, table = drift } }))
check("要求榴弹炮但规则未开 → none 且不记问题", planRequestedOff.status == "ok"
    and planRequestedOff.plan.howitzer_status == "none" and #planRequestedOff.problems == 0)
local planRequestedOn = artillery.planAttack(planSpec({ opts = { optional = { howitzer = true } },
    howitzer = { dice = 41, table = drift } }))
check("要求且开启 → 计划内结算散射", planRequestedOn.status == "ok"
    and planRequestedOn.plan.howitzer_status == "result")
local planMissingTable = artillery.planAttack(planSpec({ opts = { optional = { howitzer = true } },
    howitzer = { dice = 41 } }))
expect(planMissingTable, "missing", "some_attack_steps_unresolved", "要求榴弹炮但缺散射表")
check("问题定位到 howitzer 步", planMissingTable.problems[1].step == "howitzer"
    and planMissingTable.problems[1].reason == "table_missing")

-- T21：缺射程段 → missing，且不编造射程段。
local planNoRanges = artillery.planAttack({ gun = { unit = "g1", state = "deployed", has_ammo = true,
    ammo_remaining = 1, distance = 4 }, target = { hex = "t9" }, fire_kind = "offensive",
    supply = { source = "inherent" } })
expect(planNoRanges, "missing", "some_attack_steps_unresolved", "缺射程段")
check("问题定位到 band 步且不编造射程段", planNoRanges.problems[1].step == "band"
    and planNoRanges.problems[1].reason == "ranges_or_distance_missing" and planNoRanges.plan.band == nil)
expect(artillery.planAttack({ target = { hex = "t9" }, ranges = RANGES, fire_kind = "offensive" }),
    "missing", "gun_missing", "缺炮连")
expect(artillery.planAttack(planSpec({ opts = { optional = { volunteer_gunners = true } } })),
    "invalid", "unknown_optional_rule", "计划阶段同样拒绝未登记开关")

-- [17] T21 汇总：缺数据一律 missing|invalid + reason，关键数值字段保持 nil ----------------

local t21Cases = {
    { label = "缺炮连编号", out = artillery.ammo({ gun = {}, has_ammo = true, fire_kind = "offensive" }),
      status = "missing", reason = "gun_unit_missing", field = "ammo_spent" },
    { label = "缺补给项", out = artillery.ammo({ gun = { unit = "g1" }, has_ammo = true, fire_kind = "offensive" }),
      status = "missing", reason = "supply_missing", field = "ammo_spent" },
    { label = "合射缺印刷火力值", out = artillery.combine({ target = { hex = "t9" }, ranges = RANGES,
        guns = { gunTable("g1", { distance = 4 }) } }),
      status = "missing", reason = "gun_fields_missing", field = "firepower_total" },
    { label = "缺可用次数", out = artillery.availableShots({ guns = { { unit = "g1", shots_limit = 2 } } }),
      status = "missing", reason = "shots_fields_missing", field = "remaining_total" },
    { label = "缺射程段", out = artillery.band({ distance = 1 }), status = "missing", reason = "ranges_missing",
      field = "band" },
    { label = "缺逐格重算回调", out = artillery.ricochet({ has_ammo = true, trajectory = { { hex = "h1" } } }),
      status = "missing", reason = "recompute_not_injected", field = "ammo_deducted" },
    { label = "缺反炮兵表", out = artillery.counterBattery({ dice = 65 }), status = "missing",
      reason = "table_missing", field = "code" },
    { label = "缺毁炮表", out = artillery.destroy({ die = 1, gun = { unit = "g1" } }), status = "missing",
      reason = "table_missing", field = "code" },
    { label = "缺再补给表", out = artillery.resupply({ die = 5 }), status = "missing", reason = "table_missing",
      field = "resupplied" },
    { label = "散射缺表", out = artillery.howitzer({ opts = OPTS_ON, dice = 41 }), status = "missing",
      reason = "table_missing", field = "drift" },
    { label = "散射缺方向", out = artillery.howitzer({ opts = OPTS_ON, dice = 41,
        table = driftNoDirectionTable() }), status = "missing", reason = "drift_direction_missing", field = "drift" },
    { label = "起火缺自然骰", out = artillery.ignition({ attack = "howitzer",
        target = { hex = "t9", terrain = "town" } }), status = "missing", reason = "dice_missing", field = "ignited" },
    { label = "缺可折算兵力", out = artillery.volunteerGunners({ gun = { unit = "g1", gunner_losses = 3 },
        napoleon_present = true, old_guard = true }), status = "missing",
      reason = "volunteer_strength_pool_missing", field = "strength_points_spent" },
    { label = "缺目标格", out = artillery.combine({ ranges = RANGES,
        guns = { gunTable("g1", { distance = 1, printed_fire = 1 }) } }), status = "missing",
      reason = "target_hex_missing", field = "firepower_total" },
    { label = "缺弹药证据", out = artillery.state({ unit = "g1", state = "deployed", action = "fire" }),
      status = "missing", reason = "has_ammo_missing", field = "can_fire" },
    { label = "缺放列状态", out = artillery.state({ unit = "g1" }), status = "missing",
      reason = "artillery_state_missing", field = "can_fire" },
    { label = "燃烧格缺灭火骰", out = artillery.extinguish({ hexes = { { hex = "t9" } } }), status = "missing",
      reason = "fire_hex_die_missing", field = "extinguished_hexes" },
    { label = "未知放列状态", out = artillery.state({ unit = "g1", state = "packed" }), status = "invalid",
      reason = "unknown_artillery_state", field = "can_fire" },
    { label = "已用次数超上限", out = artillery.availableShots({ guns = { { unit = "g1", shots_limit = 1,
        shots_used = 2 } } }), status = "invalid", reason = "shots_used_exceeds_limit", field = "remaining_total" },
    { label = "开关取值非法", out = artillery.options({ optional = { howitzer = 1 } }), status = "invalid",
      reason = "optional_rule_must_be_boolean", field = "optional" }
}
for _, case in ipairs(t21Cases) do
    check("T21 " .. case.label .. " → " .. case.status .. "/" .. case.reason,
        case.out.status == case.status and case.out.reason == case.reason)
    nilNotZero(case.out[case.field], "T21 " .. case.label .. " 的 " .. case.field .. " 不得当成 0／false／空")
end

-- [18] 第三段接线：18.9 默认逐格重算回调（fire.resolve + casualty.allocate） ----------------

local function ricochetFireTable()
    return synthetic({
        id = "synth-ricochet-fire", version = 1,
        columns = {
            { id = "1:1", numerator = 1, denominator = 1 },
            { id = "2.5:1", numerator = 5, denominator = 2 }
        },
        rows = {
            [46] = { ["1:1"] = { kind = "result", code = "SYNTH-R1", effects = { losses = 1 } } },
            [11] = { ["1:1"] = { kind = "no_loss", code = "SYNTH-NL", losses = 0 } },
            [61] = { ["1:1"] = { kind = "blank" } }
        }
    }, "跳弹自造火力表")
end

local function ricochetTarget()
    return { firepower = 10, defense = 7, dice = 46, table = ricochetFireTable(),
        stack = { { id = "rg1", kind = "artillery", state = "deployed", strength = 2, base = 2,
                echelon = "company" },
            { id = "ri1", kind = "infantry", strength = 4, base = 4, echelon = "battalion" } } }
end

local ricochetOut = withAll.ricochet({
    trajectory = {
        { hex = "h1", target = ricochetTarget(), attack = { event = "E-RIC-1", kind = "artillery" } },
        { hex = "h2", empty = true },
        { hex = "h3", target = ricochetTarget() },
        { hex = "h4", stops_ricochet = true },
        { hex = "h5", target = ricochetTarget() }
    },
    distance_start = 3, ranges = RANGES, has_ammo = true, recompute = withAll.ricochetRecompute
})
expect(ricochetOut, "ok", nil, "18.9 默认逐格重算回调可注入")
check("一条弹道只扣一次弹，后续格记 0", ricochetOut.ammo_deducted == 1
    and ricochetOut.targets[1].ammo_spent == 1 and ricochetOut.targets[2].ammo_spent == 0)
check("逐格带出距离与射程段（18.7 转发）", ricochetOut.targets[1].distance == 3
    and ricochetOut.targets[1].band == "medium" and ricochetOut.targets[3].distance == 5)
check("命中格经 fire.resolve 后交 casualty.allocate 落损", ricochetOut.targets[1].status == "ok"
    and ricochetOut.targets[1].fire_status == "result" and ricochetOut.targets[1].losses == 1
    and ricochetOut.targets[1].casualty_status == "ok" and ricochetOut.targets[1].casualty.applied == 1)
check("空格显式声明才作无事，损失为 0", ricochetOut.targets[2].reason == "no_target_in_hex"
    and ricochetOut.targets[2].empty_hex == true and ricochetOut.targets[2].losses == 0)
check("未给 attack 的格只查火力、伤亡留给调用方", ricochetOut.targets[3].losses == 1
    and ricochetOut.targets[3].casualty_status == nil)
check("阻断格不产生火力结果，其后格记 skipped", ricochetOut.targets[4].reason == "ricochet_stopped_by_terrain"
    and ricochetOut.targets[4].trajectory_stops == true and ricochetOut.skipped[1].hex == "h5"
    and ricochetOut.skipped[1].reason == "trajectory_stopped")

local unknownHex = withAll.ricochet({ trajectory = { { hex = "h1" } }, distance_start = 3,
    ranges = RANGES, has_ammo = true, recompute = withAll.ricochetRecompute })
expect(unknownHex, "incomplete", "some_trajectory_hexes_unresolved", "有无单位未知不得当作无损失")
check("占用未知被记进 unresolved 并报缺", unknownHex.unresolved[1].reason == "target_or_empty_hex_missing")

local noFireTable = withAll.ricochet({ trajectory = { { hex = "h1",
    target = { firepower = 10, defense = 7, dice = 46 } } }, distance_start = 3,
    ranges = RANGES, has_ammo = true, recompute = withAll.ricochetRecompute })
expect(noFireTable, "incomplete", "some_trajectory_hexes_unresolved", "缺火力表不得当无事")
check("缺火力表定位到 table_missing", noFireTable.unresolved[1].reason == "table_missing")

local noCasualtyModule = artillery.ricochet({ trajectory = { { hex = "h1", target = ricochetTarget(),
    attack = { event = "E-RIC-2", kind = "artillery" } } }, distance_start = 3, ranges = RANGES,
    has_ammo = true, recompute = artillery.ricochetRecompute })
expect(noCasualtyModule, "incomplete", "some_trajectory_hexes_unresolved", "给了 attack 却缺 casualty 模块")
check("缺 casualty 模块显式报缺", noCasualtyModule.unresolved[1].reason == "casualty_module_not_injected")

check("回调可直接调用并落损", withAll.ricochetRecompute({ hex = "h1", target = ricochetTarget(),
    attack = { event = "E-RIC-3", kind = "artillery" } }, 1, { band = "medium" }).casualty_status == "ok")
check("回调对非表入参报 invalid",
    withAll.ricochetRecompute("h1", 1, nil).reason == "hex_entry_must_be_a_table")

-- [19] 第三段接线：planAttack → shooting 的薄转发与 opportunity 转发 -------------------------

local bridgeOut = withCommit.resolveAttackPlan({ plan = plan, phase = { phase_id = "p-stub" },
    shooter_hex = "h1", shooter_side = "FR", dice = 46, target_kind = "infantry" })
expect(bridgeOut, "ok", nil, "计划接到 shooting.resolveAttack")
check("列移取 plan.column_shift、attack.band 取 plan.band", recordedShots[1].column_shift == 2
    and recordedShots[1].target_band == "medium" and recordedShots[1].shooter_hex == "h1")
check("target_hex 缺省取 plan.target_hex", recordedShots[1].target_hex == "t9")
check("结果带出扣弹与射程段供调用方记账", bridgeOut.attack_band == "medium"
    and bridgeOut.ammo_spent == 1 and bridgeOut.delegated_to == "shooting.resolveAttack")

withCommit.resolveAttackPlan({ plan = plan, phase = { phase_id = "p-stub-2" }, shooter_hex = "h1",
    shooter_side = "FR", dice = 46, target_kind = "infantry", column_shift = 0 })
check("调用方可用 column_shift 覆盖计划列移", recordedShots[2].column_shift == 0)

withCommit.resolveAttackPlan({ plan = plan.plan, phase = { phase_id = "p-stub-3" }, shooter_hex = "h1",
    shooter_side = "FR", dice = 46, target_kind = "infantry" })
check("也接受 planAttack 返回里的 .plan 表", recordedShots[3].target_band == "medium")

expect(bare.resolveAttackPlan({ plan = plan, phase = {}, shooter_hex = "h1", shooter_side = "FR", dice = 46 }),
    "missing", "shooting_module_not_injected", "缺 shooting 模块时计划接线报缺")
expect(withCommit.resolveAttackPlan({ phase = {}, shooter_hex = "h1", shooter_side = "FR", dice = 46 }),
    "missing", "plan_missing", "缺计划")
expect(withCommit.resolveAttackPlan({ plan = plan, phase = "not-a-table", shooter_hex = "h1",
    shooter_side = "FR", dice = 46 }), "missing", "phase_missing", "缺射击环节快照")
expect(withCommit.resolveAttackPlan({ plan = { target_hex = "t9", column_shift = 0 }, phase = {},
    shooter_hex = "h1", shooter_side = "FR", dice = 46 }),
    "missing", "plan_band_missing", "计划缺射程段不得当 short")
expect(withCommit.resolveAttackPlan({ plan = { target_hex = "t9", band = "extreme", column_shift = 0 },
    phase = {}, shooter_hex = "h1", shooter_side = "FR", dice = 46 }),
    "invalid", "plan_band_must_be_short_medium_or_long", "射程段名非法")
expect(withCommit.resolveAttackPlan({ plan = { target_hex = "t9", band = "short" }, phase = {},
    shooter_hex = "h1", shooter_side = "FR", dice = 46 }),
    "missing", "plan_column_shift_missing", "计划缺列移且调用方未给")

expect(withCommit.createPhase({ phase_id = "p-stub-4" }), "ok", nil, "转发 shooting.create")
expect(withCommit.endPhase({ phase_id = "p-stub-4" }), "ok", nil, "转发 shooting.endPhase")
expect(bare.createPhase({}), "missing", "shooting_module_not_injected", "缺 shooting 时建快照报缺")
expect(bare.endPhase({}), "missing", "shooting_module_not_injected", "缺 shooting 时收尾报缺")

check("机会射击转发给 opportunity.opportunityFire", withAll.opportunityFire({ marker = "opp-1" }).marker == "opp-1")
check("防御射击转发给 opportunity.defensiveFire",
    withAll.defensiveFire({ marker = "def-1" }).delegated == "opportunity.defensiveFire")
expect(bare.opportunityFire({}), "missing", "opportunity_module_not_injected", "缺 opportunity 时机会射击报缺")
expect(bare.defensiveFire({}), "missing", "opportunity_module_not_injected", "缺 opportunity 时防御射击报缺")

print(string.format("PASS: T09/T21 artillery -- 18.1-18.15 and 7.5.6: deployment states, range bands, combined fire, "
    .. "available shots, adjacent shift, ammo/supply, counter-battery, ricochet single charge, destroy/spike guns, "
    .. "volunteer gunners, howitzer optional gating, ignition/extinguish fire, plan steps; %d checks, "
    .. "explicit missing/invalid instead of zero", checks))
