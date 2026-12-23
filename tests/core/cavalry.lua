local cavalry = dofile("core/an_xxx/rules/cavalry.lua")

-- ---------------------------------------------------------------------------
-- 合成数据用例：通规 19.1–19.19，验收编号 T11 与 T12。
-- 所有单位、格边、骰点与表均为用例自造，不含任何作品资料。
-- T21 口径：缺单位／缺阵型／缺上级／缺表／缺格边一律显式 missing 或 invalid，
-- 绝不当 0 或默认值。
-- ---------------------------------------------------------------------------

local function unit(id, side, kind, extra)
    local record = { id = id, side = side, kind = kind }
    if extra then
        for key, value in pairs(extra) do record[key] = value end
    end
    return record
end

local function cavalryUnit(id, side, extra)
    local base = { formation = "line", readiness = "ready", cavalry_class = "light",
        printed_movement = 14, printed_melee = 20, state = "good" }
    if extra then
        for key, value in pairs(extra) do base[key] = value end
    end
    return unit(id, side, "cavalry", base)
end

local function diceDeps(value, extra)
    local deps = { die_roll = function() return { value = value } end }
    if extra then
        for key, item in pairs(extra) do deps[key] = item end
    end
    return deps
end

-- 单行地图：格名 "n" 与 "n-1"/"n+1" 相邻，代价由 costs 显式给出，缺项即不可通行。
local function lineMap(costs, blocked)
    local ctx = { costs = costs, blocked = blocked or {} }
    local deps = {
        neighbors = function(self, hex)
            local out = {}
            local index = tonumber(hex:match("(%d+)"))
            if index == nil then return out end
            for _, delta in ipairs({ -1, 1 }) do
                local to = "h" .. tostring(index + delta)
                local cost = ctx.costs[hex .. ">" .. to]
                if cost == nil then cost = ctx.costs[to .. ">" .. hex] end
                if cost ~= nil and not ctx.blocked[to] then out[#out + 1] = to end
            end
            return out
        end,
        step_cost = function(self, from, to)
            local cost = ctx.costs[from .. ">" .. to]
            if cost == nil then cost = ctx.costs[to .. ">" .. from] end
            return cost
        end
    }
    return deps, ctx
end

local function outcome(entry)
    return entry.outcome
end

local function hasKind(list, kind)
    for _, item in ipairs(list) do
        if item.kind == kind then return item end
    end
    return nil
end

local checks = 0
local function ok(value, what)
    checks = checks + 1
    assert(type(value) == "table", "expected a result table for " .. what)
end

-- ---------------------------------------------------------------------------
-- T11-1（19.2.1／19.2.2／19.2.3）：冲锋宣告、冲锋区构形与潜在目标
-- ---------------------------------------------------------------------------

local light = cavalryUnit("cv-light", "FR", { printed_movement = 14, cavalry_class = "light" })
local hexFace = {
    { hex = "f1", depth = 1 }, { hex = "f2", depth = 2 }, { hex = "f3", depth = 3 },
    { hex = "f4", depth = 4 }, { hex = "f5", depth = 5 }
}
local zone = cavalry.zone({ kind = "charge", unit = light, hexes = hexFace })
ok(zone, "light charge zone")
assert(zone.status == "ok", zone.reason)
assert(zone.depth == 5, "轻骑兵冲锋区纵深 5 格")
assert(#zone.zone == 5)
assert(zone.trace.column_head_relaxation == nil)

-- 19.15.4：疲劳轻骑兵的冲锋区只有 3 格。
local fatiguedLight = cavalryUnit("cv-fat", "FR", { readiness = "fatigued", cavalry_class = "light" })
local fatZone = cavalry.zone({ kind = "charge", unit = fatiguedLight,
    hexes = { { hex = "f1", depth = 1 }, { hex = "f2", depth = 2 }, { hex = "f3", depth = 3 } } })
assert(fatZone.status == "ok", fatZone.reason)
assert(fatZone.depth == 3, "疲劳轻骑兵冲锋区 3 格")

-- 19.15.5：力竭骑兵不得发起任何类型的冲锋。
local exhausted = cavalryUnit("cv-exh", "FR", { readiness = "exhausted" })
local exhZone = cavalry.zone({ kind = "charge", unit = exhausted, hexes = hexFace })
assert(exhZone.status == "none" and exhZone.reason == "exhausted_cannot_charge", exhZone.reason)

-- 19.2.2：只有横队与骑兵连纵队可冲锋；行军纵队报 invalid。
local badFormation = cavalryUnit("cv-march", "FR", { formation = "march_column" })
local badZone = cavalry.zone({ kind = "charge", unit = badFormation, hexes = hexFace })
assert(badZone.status == "invalid" and badZone.reason == "charge_requires_line_or_cavalry_column",
    badZone.reason)

-- 缺印刷移动力／缺阵型／缺骑兵类别：missing，不按 0 或默认轻骑兵处理。
local noMovement = cavalryUnit("cv-nomp", "FR")
noMovement.printed_movement = nil
local noMoveZone = cavalry.zone({ kind = "charge", unit = noMovement, hexes = hexFace })
assert(noMoveZone.status == "missing" and noMoveZone.reason == "printed_movement_missing_or_invalid",
    noMoveZone.reason)
local noClass = cavalryUnit("cv-noclass", "FR")
noClass.cavalry_class = nil
local noClassReach = cavalry.reach({ unit = noClass, origin = "h1", zone = zone.zone,
    deps = { neighbors = function() return {} end, step_cost = function() return nil end } })
assert(noClassReach.status == "missing" and noClassReach.reason == "unit_cavalry_class_missing_or_unknown",
    noClassReach.reason)
local noFormation = cavalryUnit("cv-nof", "FR")
noFormation.formation = nil
local noFormationZone = cavalry.zone({ kind = "charge", unit = noFormation, hexes = hexFace })
assert(noFormationZone.status == "missing" and noFormationZone.reason == "unit_formation_missing",
    noFormationZone.reason)

-- 缺格边：missing；深度越界：invalid（都不通约成 0）。
local noHexes = cavalry.zone({ kind = "charge", unit = light, hexes = {} })
assert(noHexes.status == "missing" and noHexes.reason == "front_edge_hexes_empty", noHexes.reason)
local noDepth = cavalry.zone({ kind = "charge", unit = light, hexes = { { hex = "f1" } } })
assert(noDepth.status == "missing" and noDepth.reason == "hex_depth_missing", noDepth.reason)
local tooDeep = cavalry.zone({ kind = "charge", unit = light, hexes = { { hex = "f6", depth = 6 } } })
assert(tooDeep.status == "invalid" and tooDeep.reason == "hex_depth_beyond_zone_limit", tooDeep.reason)

-- 19.17.1／19.18.2：反应区与机会冲锋区（机会冲锋区深度固定为 2）。
local reactionZone = cavalry.zone({ kind = "reaction", unit = fatiguedLight,
    hexes = { { hex = "r1", depth = 1 }, { hex = "r2", depth = 2 }, { hex = "r3", depth = 3 } } })
assert(reactionZone.status == "ok" and reactionZone.depth == 3, reactionZone.reason)
local oppZone = cavalry.zone({ kind = "opportunity", unit = light,
    hexes = { { hex = "o1", depth = 1 }, { hex = "o2", depth = 2 } } })
assert(oppZone.status == "ok" and oppZone.depth == 2, "机会冲锋区深度 2 格")

-- 19.2.1：冲锋区内可达格受 5 MP 上限限制；19.2.5：禁止地形不得进入。
local reachDeps = lineMap({
    ["h1>h2"] = 1, ["h2>h3"] = 2, ["h3>h4"] = 3, ["h4>h5"] = 4
})
local reach = cavalry.reach({ unit = light, origin = "h1", charge_id = "ch-1",
    zone = { { hex = "h2", depth = 1 }, { hex = "h3", depth = 2 }, { hex = "h4", depth = 3 },
        { hex = "h5", depth = 4 }, { hex = "h6", depth = 5 } },
    deps = reachDeps })
assert(reach.status == "ok", reach.reason)
assert(reach.mp["h2"] == 1 and reach.mp["h3"] == 3 and reach.mp["h4"] == 6, "逐格累计 MP")
local reachableHexes = {}
for _, item in ipairs(reach.reachable) do reachableHexes[item.hex] = item.mp end
assert(reachableHexes["h4"] == nil, "6 MP 超过 5 MP 上限，不得进入")
assert(reachableHexes["h3"] == 3)
-- 19.2.1：不得离开冲锋区。
local leaveZone = cavalry.reach({ unit = light, origin = "h1", charge_id = "ch-1b",
    zone = { { hex = "h2", depth = 1 } },
    deps = lineMap({ ["h1>h2"] = 1, ["h2>h3"] = 1 }) })
local leaveList = {}
for _, item in ipairs(leaveZone.reachable) do leaveList[item.hex] = true end
assert(leaveList["h3"] == nil, "冲锋区外格不可达")
-- 允许离开冲锋区时（冲锋区边缘仍可冲锋）由调用方显式声明。
local leaveAllowed = cavalry.reach({ unit = light, origin = "h1", charge_id = "ch-1c",
    zone = { { hex = "h2", depth = 1 } }, allow_leave_zone = true,
    deps = lineMap({ ["h1>h2"] = 1, ["h2>h3"] = 1 }) })
local allowedList = {}
for _, item in ipairs(leaveAllowed.reachable) do allowedList[item.hex] = true end
assert(allowedList["h3"] == true, "显式允许后才可越出冲锋区")
-- 19.2.5：禁止地形不得进入（blocked 显式声明）。
local blocked = cavalry.reach({ unit = light, origin = "h1", charge_id = "ch-1d",
    zone = { { hex = "h2", depth = 1 }, { hex = "h3", depth = 2 } },
    blocked = { h3 = true }, deps = lineMap({ ["h1>h2"] = 1, ["h2>h3"] = 1 }) })
local blockedList = {}
for _, item in ipairs(blocked.reachable) do blockedList[item.hex] = true end
assert(blockedList["h2"] == true and blockedList["h3"] == nil, "禁止地形被排除")
-- 缺 neighbors／step_cost：missing，不当作「原地不动」。
local noDeps = cavalry.reach({ unit = light, origin = "h1", charge_id = "ch-1e", zone = zone.zone, deps = {} })
assert(noDeps.status == "missing" and noDeps.reason == "dependency_missing", noDeps.reason)
local noOrigin = cavalry.reach({ unit = light, charge_id = "ch-1f", zone = zone.zone, deps = reachDeps })
assert(noOrigin.status == "missing" and noOrigin.reason == "origin_hex_missing", noOrigin.reason)
-- 格边代价非法（负值）报 invalid。
local badCost = cavalry.reach({ unit = light, origin = "h1", charge_id = "ch-1g",
    zone = { { hex = "h2", depth = 1 } }, deps = lineMap({ ["h1>h2"] = -1 }) })
assert(badCost.status == "invalid" and badCost.reason == "step_cost_must_be_a_non_negative_integer",
    badCost.reason)

-- 19.2.7：只有正面且在冲锋区内的敌方战斗单位可为目标；2 格以内须宣布。
local infantryTarget = unit("inf-1", "RU", "infantry", { formation = "line", state = "good" })
local friendly = unit("fr-1", "FR", "infantry", { formation = "line" })
local farCavalry = cavalryUnit("cv-ru", "RU", { formation = "line", cavalry_class = "heavy",
    printed_movement = 12 })
local targets = cavalry.targets({ unit = light, charge_id = "ch-1",
    zone = { { hex = "f2", depth = 2 }, { hex = "f3", depth = 3 }, { hex = "f4", depth = 4 } },
    already_charged = { ["inf-old"] = true },
    candidates = {
        { unit = infantryTarget, hex = "f2", distance = 2, front = true, los = true },
        { unit = friendly, hex = "f1", distance = 1, front = true },
        { unit = farCavalry, hex = "f3", distance = 3, front = true },
        { unit = unit("inf-back", "RU", "infantry", { formation = "line" }), hex = "f2", distance = 2, front = false },
        { unit = unit("inf-out", "RU", "infantry", { formation = "line" }), hex = "x9", distance = 4, front = true },
        { unit = unit("inf-old", "RU", "infantry", { formation = "line" }), hex = "f4", distance = 4, front = true }
    } })
assert(targets.status == "ok", targets.reason)
assert(#targets.eligible == 2, "正面并在冲锋区内的敌方单位两个：inf-1、cv-ru（inf-old 另按已冲锋排除）")
assert(targets.must_declare_count == 1, "2 格以内必须宣布的目标恰一个")
local excludedReasons = {}
for _, item in ipairs(targets.excluded) do excludedReasons[item.unit] = item.reason end
assert(excludedReasons["fr-1"] == "friendly_unit")
assert(excludedReasons["inf-back"] == "not_in_front")
assert(excludedReasons["inf-out"] == "outside_charge_zone")
assert(excludedReasons["inf-old"] == "already_charged_this_turn")
-- 19.2.7.1：不得冲锋已在等待近战的目标（大冲锋例外）。
local waiting = cavalry.targets({ unit = light, charge_id = "ch-1h",
    zone = { { hex = "f2", depth = 2 } },
    candidates = { { unit = unit("inf-w", "RU", "infantry", { formation = "line" }),
        hex = "f2", distance = 2, front = true, waiting_melee = true } } })
assert(waiting.status == "missing" and waiting.reason == "no_potential_target", waiting.reason)
local withGrand = cavalry.targets({ unit = light, charge_id = "ch-1i", grand_charge = true,
    zone = { { hex = "f2", depth = 2 } },
    candidates = { { unit = unit("inf-w", "RU", "infantry", { formation = "line" }),
        hex = "f2", distance = 2, front = true, waiting_melee = true } } })
assert(withGrand.status == "ok" and #withGrand.eligible == 1, "大冲锋可冲锋已等待近战的目标")
-- 缺格／缺距离／缺正面标记：missing。
local noHexCand = cavalry.targets({ unit = light, charge_id = "ch-1j", zone = { { hex = "f2", depth = 2 } },
    candidates = { { unit = infantryTarget, distance = 1, front = true } } })
assert(noHexCand.status == "missing" and noHexCand.reason == "candidate_hex_missing", noHexCand.reason)
local noDistance = cavalry.targets({ unit = light, charge_id = "ch-1k", zone = { { hex = "f2", depth = 2 } },
    candidates = { { unit = infantryTarget, hex = "f2", front = true } } })
assert(noDistance.status == "missing" and noDistance.reason == "candidate_distance_missing",
    noDistance.reason)
local noFront = cavalry.targets({ unit = light, charge_id = "ch-1l", zone = { { hex = "f2", depth = 2 } },
    candidates = { { unit = infantryTarget, hex = "f2", distance = 2 } } })
assert(noFront.status == "missing" and noFront.reason == "candidate_front_flag_missing", noFront.reason)
-- 19.2.3：冲锋区内没有潜在目标时不得宣布冲锋。
local noTarget = cavalry.targets({ unit = light, charge_id = "ch-1m",
    zone = { { hex = "f2", depth = 2 } }, candidates = {} })
assert(noTarget.status == "missing" and noTarget.reason == "no_potential_target", noTarget.reason)
-- 缺冲锋区：missing。
local noZone = cavalry.targets({ unit = light, charge_id = "ch-1n", candidates = {} })
assert(noZone.status == "missing" and noZone.reason == "charge_zone_missing", noZone.reason)

-- 19.2.2.2：横队冲锋期间的延伸／收拢，每格一次士气检定，失败则冲锋结束且混乱＋疲劳。
local extendUnit = cavalryUnit("cv-ext", "FR", { printed_movement = 13 })
local extendPass = cavalry.extendLine({ unit = extendUnit, steps = 2, kind = "extend",
    morale = { status = "ok", results = { { outcome = "pass" }, { outcome = "pass" } } } })
assert(extendPass.status == "ok" and extendPass.charge_ended == false, extendPass.reason)
assert(extendPass.hexes_changed == 2)
local extendFail = cavalry.extendLine({ unit = extendUnit, steps = 2, kind = "contract",
    morale = { status = "ok", results = { { outcome = "pass" }, { outcome = "fail" } } } })
assert(extendFail.status == "ok" and extendFail.charge_ended == true, "失败即冲锋结束")
assert(extendFail.state_after == "disorder", "失败即混乱")
assert(extendFail.readiness_after == "fatigued", "因进行过冲锋标记疲劳")
local extendNoMorale = cavalry.extendLine({ unit = extendUnit, steps = 1 })
assert(extendNoMorale.status == "missing" and extendNoMorale.reason == "extend_morale_result_missing",
    extendNoMorale.reason)
local extendBadSteps = cavalry.extendLine({ unit = extendUnit, steps = 0,
    morale = { status = "ok", results = { { outcome = "pass" } } } })
assert(extendBadSteps.status == "invalid" and extendBadSteps.reason == "extend_steps_missing_or_invalid",
    extendBadSteps.reason)
-- 非横队不得延伸。
local columnUnit = cavalryUnit("cv-col", "FR", { formation = "cavalry_column" })
local extendColumn = cavalry.extendLine({ unit = columnUnit, steps = 1,
    morale = { status = "ok", results = { { outcome = "pass" } } } })
assert(extendColumn.status == "invalid" and extendColumn.reason == "extend_requires_line_formation",
    extendColumn.reason)

-- ---------------------------------------------------------------------------
-- T12-1（19.6／19.6.3）：单独有补给的放列炮兵自动抵抗
-- ---------------------------------------------------------------------------

local artillery = unit("art-alone", "RU", "artillery",
    { formation = "line", artillery_state = "deployed", state = "good", printed_melee = 12 })
local artilleryReactions = cavalry.reactions({ charge = { id = "ch-T12", kind = "cavalry", unit = light },
    target = artillery, has_ammo = true })
assert(artilleryReactions.status == "ok", artilleryReactions.reason)
assert(artilleryReactions.auto_resist == true, "单独有补给的放列炮兵自动抵抗")
assert(artilleryReactions.trace.auto_resist_reason == "supplied_deployed_artillery")
assert(#artilleryReactions.forced == 1 and artilleryReactions.forced[1].kind == "auto_resist")
-- 19.6.3：自动抵抗仍须掷骰，决定是否实施有效防御射击与防御性位移。
local resistAuto = cavalry.resistCheck({ unit = artillery, auto_resist = true,
    auto_resist_source = "deployed_artillery_with_ammo", dice = 6, firepower = 9 })
assert(resistAuto.status == "ok", resistAuto.reason)
assert(resistAuto.passed == true and resistAuto.outcome == "auto_resist")
assert(resistAuto.defensive_shift == 2, "骰点 6 → 向左位移 2 列")
assert(resistAuto.firepower_multiplier == 2, "通过则火力值翻倍")
assert(resistAuto.defensive_firepower == 18, "9 × 2 = 18")
assert(resistAuto.auto_resist_roll == 6)
-- 自动抵抗也允许由调用方给出骰点；缺骰且无依赖：missing。
local resistNoDice = cavalry.resistCheck({ unit = artillery, auto_resist = true })
assert(resistNoDice.status == "missing" and resistNoDice.reason == "deps_missing", resistNoDice.reason)
-- 无补给的单独放列炮兵溃退（18.10.3）。
local noAmmo = cavalry.reactions({ charge = { id = "ch-T12b", kind = "cavalry", unit = light },
    target = artillery, has_ammo = false })
assert(noAmmo.status == "ok" and noAmmo.forced[1].kind == "must_rout")
assert(noAmmo.forced[1].rule == "18.10.3")
-- 缺补给状态：missing，不默认「有补给」。
local ammoMissing = cavalry.reactions({ charge = { id = "ch-T12c", kind = "cavalry", unit = light },
    target = artillery })
assert(ammoMissing.status == "missing" and ammoMissing.reason == "artillery_ammo_supply_missing",
    ammoMissing.reason)
-- 18.10.2：单独位于一格的挂车炮兵接触时变为 PGD。
local limberedAlone = unit("art-limber", "RU", "artillery",
    { formation = "line", artillery_state = "limbered", state = "good" })
local limberedReaction = cavalry.reactions({ charge = { id = "ch-T12d", kind = "cavalry", unit = light },
    target = limberedAlone, has_ammo = true })
assert(limberedReaction.status == "ok" and limberedReaction.forced[1].kind == "must_rout")
assert(limberedReaction.forced[1].rule == "18.10.2")
-- 缺炮兵状态：missing。
local noGunState = unit("art-nostate", "RU", "artillery", { formation = "line" })
local gunStateMissing = cavalry.reactions({ charge = { id = "ch-T12e", kind = "cavalry", unit = light },
    target = noGunState })
assert(gunStateMissing.status == "missing" and gunStateMissing.reason == "artillery_state_missing",
    gunStateMissing.reason)

-- ---------------------------------------------------------------------------
-- T12-2（19.3／19.7／19.7.2）：步炮同格按条件提示是否随步兵入方阵
-- ---------------------------------------------------------------------------

-- 与挂车炮兵同格的横队步兵：19.7 不得尝试组方阵，19.3 该堆叠必须进行抵抗掷骰。
local lineInfantry = unit("inf-line", "RU", "infantry",
    { formation = "line", state = "good", printed_melee = 16 })
local stackedWithLimbered = cavalry.reactions({
    charge = { id = "ch-T12f", kind = "cavalry", unit = light },
    target = lineInfantry, has_ammo = true,
    stacked_infantry = { unit = "inf-line", limbered_artillery_stacked = true } })
assert(stackedWithLimbered.status == "ok", stackedWithLimbered.reason)
assert(stackedWithLimbered.trace.square_prompt == false, "步炮同格（挂车炮兵）不提示组成方阵")
assert(#stackedWithLimbered.forced == 1
    and stackedWithLimbered.forced[1].kind == "resist_roll"
    and stackedWithLimbered.forced[1].note == "limbered_artillery_stack_cannot_form_square",
    "该堆叠必须进行抵抗掷骰")
-- 未与挂车炮兵同格的横队步兵：提示组方阵或抵抗，二者由玩家选择。
local plainInfantry = cavalry.reactions({
    charge = { id = "ch-T12g", kind = "cavalry", unit = light },
    target = lineInfantry, los = true })
assert(plainInfantry.trace.square_prompt == true, "横队步兵提示组成方阵")
assert(hasKind(plainInfantry.candidates, "square_attempt") ~= nil, "19.7 组方阵候选")
assert(hasKind(plainInfantry.candidates, "resist_roll") ~= nil, "19.6 抵抗候选")
assert(plainInfantry.must_choose == true, "两个候选都非强制，由玩家选择")
-- 19.7：组方阵须有清晰 LOS，由玩家确认（本模块只记录，不代判）。
local losFalse = cavalry.reactions({ charge = { id = "ch-T12h", kind = "cavalry", unit = light },
    target = lineInfantry, los = false })
assert(losFalse.status == "ok"
    and losFalse.trace.los_note == "square_requires_los_by_player_confirmation", losFalse.reason)
-- 19.7.2：行军队列与散兵改试重整方阵。
local marchColumn = unit("inf-march", "RU", "infantry", { formation = "march_column", state = "good" })
local marchReactions = cavalry.reactions({ charge = { id = "ch-T12i", kind = "cavalry", unit = light },
    target = marchColumn, los = true })
assert(hasKind(marchReactions.candidates, "reformed_square_attempt") ~= nil, "19.7.2 重整方阵候选")
-- 19.3：混乱单位必须抵抗且不得尝试组成方阵。
local disordered = unit("inf-dis", "RU", "infantry", { formation = "line", state = "disorder" })
local disorderReactions = cavalry.reactions({ charge = { id = "ch-T12j", kind = "cavalry", unit = light },
    target = disordered, los = true })
assert(disorderReactions.forced[1].kind == "resist_roll"
    and disorderReactions.forced[1].note == "disordered_must_resist")
-- 19.6.3：方阵／通用阵型／特殊建筑自动抵抗。
for _, formation in ipairs({ "square", "general" }) do
    local autoInf = cavalry.reactions({ charge = { id = "ch-T12k-" .. formation, kind = "cavalry", unit = light },
        target = unit("inf-" .. formation, "RU", "infantry", { formation = formation, state = "good" }) })
    assert(autoInf.forced[1].kind == "auto_resist", formation .. " 自动抵抗")
end
-- 19.3：与将领及正在组成方阵的步兵堆叠的放列炮兵可成为方阵的一部分。
local gunWithLeader = cavalry.reactions({ charge = { id = "ch-T12l", kind = "cavalry", unit = light },
    target = artillery, has_ammo = true, stacked_leader = true,
    stacked_infantry = { unit = "inf-line" } })
assert(hasKind(gunWithLeader.candidates, "join_square") ~= nil, "19.3 炮兵可加入方阵")
assert(gunWithLeader.forced[1].kind == "resist_roll", "该堆叠仍须抵抗掷骰")
-- 19.18.5：机会冲锋的目标不得结成方阵。
local oppTarget = cavalry.reactions({ charge = { id = "ch-T12m", kind = "opportunity", unit = light },
    target = lineInfantry, los = true })
assert(oppTarget.trace.opportunity_target_no_square == true, "机会冲锋目标不得组方阵")
-- 缺目标／缺冲锋：missing。
local noTargetReaction = cavalry.reactions({ charge = { id = "ch-T12n", kind = "cavalry", unit = light } })
assert(noTargetReaction.status == "missing" and noTargetReaction.reason == "target_missing",
    noTargetReaction.reason)
local noCharge = cavalry.reactions({ target = lineInfantry })
assert(noCharge.status == "missing" and noCharge.reason == "charge_missing", noCharge.reason)
-- 19.6 失败：已混乱则溃退；多格单位抵抗失败须收拢（19.6.2）。
local resistFail = cavalry.resistCheck({ unit = infantryTarget, dice = 4,
    morale = { status = "ok", results = { { outcome = "fail" } } } })
assert(resistFail.status == "ok" and resistFail.passed == false and resistFail.state_after == "disorder")
assert(resistFail.defensive_shift == 0 and resistFail.firepower_multiplier == 1)
assert(resistFail.effective_defensive_fire == false)
local resistSecondFail = cavalry.resistCheck({ unit = disordered, dice = 3,
    morale = { status = "ok", results = { { outcome = "fail" } } } })
assert(resistSecondFail.state_after == "pgd", "已混乱则溃退")
local multiHexFail = cavalry.resistCheck({ unit = cavalryUnit("inf-multi", "RU",
        { formation = "line", state = "good", hexes = 2 }), dice = 2,
    morale = { status = "ok", results = { { outcome = "fail" } } } })
assert(multiHexFail.must_consolidate == true and multiHexFail.consolidate_rule == "19.6.2")
-- 缺士气结果：missing（不假定通过）。
local noMorale = cavalry.resistCheck({ unit = infantryTarget, dice = 4 })
assert(noMorale.status == "missing" and noMorale.reason == "morale_result_missing", noMorale.reason)
-- 位移骰非法：invalid。
local badShiftDie = cavalry.resistCheck({ unit = infantryTarget, dice = 7, firepower = 5,
    morale = { status = "ok", results = { { outcome = "pass" } } } })
assert(badShiftDie.status == "invalid" and badShiftDie.reason == "defensive_shift_die_must_be_1_to_6",
    badShiftDie.reason)

-- ---------------------------------------------------------------------------
-- T11-2（19.3／19.5／19.17）：骑兵目标的抵抗、冲锋前撤退与反应冲锋分支
-- ---------------------------------------------------------------------------

local heavyCavalry = cavalryUnit("cv-heavy", "RU", { formation = "line", cavalry_class = "heavy",
    printed_movement = 12, readiness = "ready" })
-- 19.5.1：印制移动力高于冲锋者 → 可冲锋前撤退或抵抗（两者皆非强制）。
local retreatOrResist = cavalry.reactions({ charge = { id = "ch-T11a", kind = "cavalry", unit = light },
    target = heavyCavalry, target_movement = 15, cavalry_movement = 14 })
assert(retreatOrResist.status == "ok", retreatOrResist.reason)
assert(hasKind(retreatOrResist.candidates, "pre_charge_retreat") ~= nil)
assert(hasKind(retreatOrResist.candidates, "resist_roll") ~= nil)
assert(retreatOrResist.must_choose == true)
-- 印制移动力不高于冲锋者：只能抵抗，且骑兵被冲锋时自动抵抗（仍掷抵抗骰看防御射击）。
local slowerCavalry = cavalryUnit("cv-slow", "RU", { formation = "line", cavalry_class = "heavy",
    printed_movement = 11 })
local onlyResist = cavalry.reactions({ charge = { id = "ch-T11b", kind = "cavalry", unit = light },
    target = slowerCavalry, target_movement = 11, cavalry_movement = 14 })
assert(#onlyResist.candidates == 1 and onlyResist.forced[1].kind == "resist_roll"
    and onlyResist.forced[1].note == "cavalry_auto_resist")
-- 19.5.1：力竭的骑兵不得冲锋前撤退，只能抵抗。
local exhaustedTarget = cavalryUnit("cv-exht", "RU", { readiness = "exhausted", printed_movement = 15 })
local exhaustedReaction = cavalry.reactions({ charge = { id = "ch-T11c", kind = "cavalry", unit = light },
    target = exhaustedTarget, target_movement = 15, cavalry_movement = 14 })
assert(#exhaustedReaction.candidates == 1
    and exhaustedReaction.forced[1].note == "exhausted_target_cannot_retreat")
-- 19.17.3：反应冲锋的目标不得进行冲锋前撤退（该候选项被排除）。
local reactionTarget = cavalry.reactions({ charge = { id = "ch-T11d", kind = "reaction", unit = light },
    target = heavyCavalry, target_movement = 12, cavalry_movement = 14 })
assert(reactionTarget.status == "ok", reactionTarget.reason)
assert(hasKind(reactionTarget.candidates, "pre_charge_retreat") == nil, "反应冲锋目标不可撤退")
-- 缺目标印制移动力：missing，不按 0 处理。
local noTargetMovement = cavalry.reactions({ charge = { id = "ch-T11e", kind = "cavalry", unit = light },
    target = heavyCavalry, cavalry_movement = 14 })
assert(noTargetMovement.status == "missing" and noTargetMovement.reason == "target_movement_missing",
    noTargetMovement.reason)
-- 缺冲锋骑兵印制移动力：missing。
local noChargerMovement = cavalry.reactions({ charge = { id = "ch-T11f", kind = "cavalry", unit = light },
    target = heavyCavalry, target_movement = 12 })
assert(noChargerMovement.status == "missing" and noChargerMovement.reason == "charge_movement_missing",
    noChargerMovement.reason)
-- 19.3：PGD 或行军队列的目标接触即溃退并受追击。
local pgdTarget = unit("inf-pgd", "RU", "infantry", { formation = "line", state = "pgd" })
local routReaction = cavalry.reactions({ charge = { id = "ch-T11g", kind = "cavalry", unit = light },
    target = pgdTarget })
assert(routReaction.forced[1].kind == "must_rout" and routReaction.forced[1].rule == "19.3")
-- 19.6.1：已成功抵抗的目标视为已抵抗。
local quietReaction = cavalry.reactions({ charge = { id = "ch-T11h", kind = "cavalry", unit = light },
    target = infantryTarget, target_is_quiet = true })
assert(quietReaction.trace.already_resisted == true and quietReaction.forced[1].note == "already_resisted")
-- 缺冲锋骑兵：missing。
local noCharger = cavalry.reactions({ charge = { id = "ch-T11i", kind = "cavalry" },
    target = infantryTarget })
assert(noCharger.status == "missing" and noCharger.reason == "charge_unit_missing", noCharger.reason)

-- ---------------------------------------------------------------------------
-- T11-3（19.8／19.8.1／19.8.2）：召回
-- ---------------------------------------------------------------------------

local recallTable = { id = "synthetic.cavalry_recall", version = 1,
    rows = { [1] = { success = false }, [2] = { success = false }, [3] = { success = false },
        [4] = { success = true }, [5] = { success = true }, [6] = { success = true } } }
local recallSuccess = cavalry.recall({ unit = light, reason = "target_formed_square",
    dice = 5, table = recallTable })
assert(recallSuccess.status == "ok" and recallSuccess.success == true, recallSuccess.reason)
assert(recallSuccess.may_choose_new_target == true and recallSuccess.may_ride_over_square == true)
-- 19.8：召回想定失败时，继续冲锋、追击或近战即为强制。
local recallFail = cavalry.recall({ unit = light, reason = "target_pre_charge_retreat",
    dice = 2, table = recallTable, pursuit = true })
assert(recallFail.status == "ok" and recallFail.success == false and recallFail.forced == true)
assert(recallFail.must_continue_charge == true and recallFail.must_pursue == true)
-- 19.8.2：只有轻骑兵可在接触目标前任意时点召回。
local heavyRecall = cavalry.recall({ unit = heavyCavalry, reason = "light_cavalry_anytime_before_contact",
    dice = 5, table = recallTable })
assert(heavyRecall.status == "invalid" and heavyRecall.reason == "only_light_cavalry_may_recall_before_contact",
    heavyRecall.reason)
local lightRecall = cavalry.recall({ unit = light, reason = "light_cavalry_anytime_before_contact",
    dice = 3, table = recallTable })
assert(lightRecall.status == "ok" and lightRecall.success == false)
-- 19.16.12：参与大冲锋的骑兵不得召回。
local grandRecall = cavalry.recall({ unit = light, reason = "target_formed_square",
    dice = 5, table = recallTable, grand_charge = true })
assert(grandRecall.status == "none" and grandRecall.reason == "grand_charge_cannot_recall")
-- 19.11.3：追击中的召回只能在追击步骤开始时尝试。
local pursuitRecall = cavalry.recall({ unit = light, reason = "pursuit_option",
    dice = 4, table = recallTable, pursuit = true })
assert(pursuitRecall.status == "ok" and pursuitRecall.success == true)
assert(pursuitRecall.trace.note == "at_pursuit_step_start")
-- 缺召回表：missing；表内缺格：missing（不当作成功或失败）。
local noRecallTable = cavalry.recall({ unit = light, reason = "target_formed_square", dice = 4 })
assert(noRecallTable.status == "missing" and noRecallTable.reason == "recall_table_missing",
    noRecallTable.reason)
local sparseTable = { id = "synthetic.sparse", rows = { [1] = { success = false } } }
local missingCell = cavalry.recall({ unit = light, reason = "target_formed_square", dice = 5,
    table = sparseTable })
assert(missingCell.status == "missing" and missingCell.reason == "recall_table_cell_missing",
    missingCell.reason)
local badCell = { id = "synthetic.bad", rows = { [4] = { success = "yes" } } }
local badCellResult = cavalry.recall({ unit = light, reason = "target_formed_square", dice = 4,
    table = badCell })
assert(badCellResult.status == "invalid" and badCellResult.reason == "recall_cell_success_must_be_boolean",
    badCellResult.reason)
-- 缺触发原因：missing。
local noReason = cavalry.recall({ unit = light, dice = 4, table = recallTable })
assert(noReason.status == "missing" and noReason.reason == "recall_reason_missing", noReason.reason)

-- ---------------------------------------------------------------------------
-- T11-4（19.9／19.14／19.15）：骑兵近战修正、比率、骰点与备战度
-- ---------------------------------------------------------------------------

local modifierTable = { id = "synthetic.cavalry_melee_mods", version = 1, rows = {
    heavy_vs_light = { amount = 2, kind = "multiplier", rules = { "19.14.1" } },
    flank_charge = { amount = 2, kind = "multiplier", rules = { "19.14.5" } },
    charge_distance = { amount = 2, kind = "multiplier", rules = "19.14.4" },
    short_charge = { amount = 0.5, kind = "multiplier", rules = "19.14.4.1" },
    in_column_or_skirmish = { amount = 0.5, kind = "multiplier", rules = "12.10.9" }
} }
-- 重骑兵对轻骑兵 ×2 与侧翼 ×2 累计（除表注外所有修正累计）。
local modified = cavalry.modifiers({ unit = heavyCavalry, modifiers = modifierTable, attacking = true,
    base_melee = 18, shots = { { code = "heavy_vs_light" }, { code = "flank_charge" } } })
assert(modified.status == "ok", modified.reason)
assert(modified.multiplier == 4, "×2 与 ×2 累计为 ×4")
assert(modified.value == 72, "18 × 4 = 72")
assert(#modified.modifiers == 2)
-- 19.14.3：长枪加成只加在进攻方，且不受其他近战修正影响（17.2.2 每损失 3 点减 1）。
local lance = cavalry.modifiers({ unit = light, modifiers = modifierTable, attacking = true,
    base_melee = 20, shots = { { code = "lance_bonus", amount = 4 } } })
assert(lance.status == "ok" and lance.additive == 4 and lance.value == 24, "长枪加成加在近战值上")
-- 19.2.9：多格单位部分格参战，近战值按参战格数比例。
local partial = cavalry.modifiers({ unit = light, modifiers = modifierTable, base_melee = 33,
    hexes = 3, melee_hexes = 1 })
assert(partial.status == "ok" and partial.hex_ratio == 1 / 3)
assert(partial.value == 11, "33 × 1/3 = 11（19.2.9 每波近战值）")
-- 缺表：missing；缺行：missing；缺金额：missing（都不当 0）。
local noModTable = cavalry.modifiers({ unit = light, base_melee = 20, shots = { { code = "flank_charge" } } })
assert(noModTable.status == "missing" and noModTable.reason == "melee_modifier_table_missing",
    noModTable.reason)
local missingRow = cavalry.modifiers({ unit = light, modifiers = modifierTable, base_melee = 20,
    shots = { { code = "no_such_condition" } } })
assert(missingRow.status == "missing" and missingRow.reason == "modifier_row_missing", missingRow.reason)
local missingAmount = cavalry.modifiers({ unit = light, modifiers = { id = "t", rows = {
    some_condition = { kind = "multiplier" } } }, base_melee = 20,
    shots = { { code = "some_condition" } } })
assert(missingAmount.status == "missing" and missingAmount.reason == "modifier_amount_missing",
    missingAmount.reason)
-- 缺印刷近战值：missing，不按 0。
local noMeleeUnit = cavalryUnit("cv-nomelee", "FR")
noMeleeUnit.printed_melee = nil
local noMelee = cavalry.modifiers({ unit = noMeleeUnit, modifiers = modifierTable, shots = {} })
assert(noMelee.status == "missing" and noMelee.reason == "printed_melee_missing", noMelee.reason)
-- 19.2.9：多格但未给出参战格数：missing。
local partialMissing = cavalry.modifiers({ unit = light, modifiers = modifierTable, base_melee = 33, hexes = 3 })
assert(partialMissing.status == "missing" and partialMissing.reason == "melee_hexes_missing",
    partialMissing.reason)

local meleeColumns = {
    { id = "1:3", numerator = 1, denominator = 3 },
    { id = "1:2", numerator = 1, denominator = 2 },
    { id = "1:1", numerator = 1, denominator = 1 },
    { id = "3:2", numerator = 3, denominator = 2 },
    { id = "2:1", numerator = 2, denominator = 1 },
    { id = "3:1", numerator = 3, denominator = 1 },
    { id = "5:1", numerator = 5, denominator = 1 }
}
-- 19.9.1：比率向下取整到不超过实际值的最大列（48 : 24 → 2:1）。
local odds = cavalry.odds({ attacker_melee = 48, defender_melee = 24, columns = meleeColumns })
assert(odds.status == "ok" and odds.column == "2:1", odds.reason)
assert(odds.column_index == 5 and odds.exact_ratio == 2)
-- 防御性位移向左移列（2:1 左移一列到 3:2）。
local shiftedOdds = cavalry.odds({ attacker_melee = 48, defender_melee = 24, column_shift = 1,
    columns = meleeColumns })
assert(shiftedOdds.column == "3:2" and shiftedOdds.printed_column == "2:1")
-- 19.9.1：低于 1:3 按 1:3，高于 5:1 按 5:1。
local below = cavalry.odds({ attacker_melee = 5, defender_melee = 60, columns = meleeColumns })
assert(below.status == "ok" and below.column == "1:3")
local above = cavalry.odds({ attacker_melee = 100, defender_melee = 2, columns = meleeColumns })
assert(above.status == "ok" and above.column == "5:1")
-- 位移越出表左端：invalid，不回绕。
local overShift = cavalry.odds({ attacker_melee = 5, defender_melee = 60, column_shift = 2,
    columns = meleeColumns })
assert(overShift.status == "invalid" and overShift.reason == "defensive_shift_leaves_table",
    overShift.reason)
-- 缺近战值／缺表：missing。
local noAttacker = cavalry.odds({ defender_melee = 24, columns = meleeColumns })
assert(noAttacker.status == "missing" and noAttacker.reason == "attacker_melee_missing_or_invalid",
    noAttacker.reason)
local noColumns = cavalry.odds({ attacker_melee = 48, defender_melee = 24 })
assert(noColumns.status == "missing" and noColumns.reason == "melee_columns_missing", noColumns.reason)

-- 19.1.2 第 5 步：骰点 + 防御射击每点伤亡 -6 修正后查表。
local meleeTable = { id = "synthetic.melee_table", cells = {
    ["1:1"] = { [11] = { result = "AS" }, [14] = { result = "DR" }, [41] = { result = "blank" },
        [66] = { result = "DD2" } },
    ["3:2"] = { [14] = { result = "DR" } }
} }
local roll = cavalry.meleeRoll({ dice = 41, dice_shift = 0, column = "1:1", table = meleeTable })
assert(roll.status == "ok" and roll.result == "blank", roll.reason)
local shiftedRoll = cavalry.meleeRoll({ dice = 24, dice_shift = -6, column = "1:1", table = meleeTable })
assert(shiftedRoll.status == "ok" and shiftedRoll.modified_dice == 14, "24 位移 -6 得 14")
local outOfRange = cavalry.meleeRoll({ dice = 11, dice_shift = -6, column = "1:1", table = meleeTable })
assert(outOfRange.status == "invalid" and outOfRange.reason == "modified_melee_roll_out_of_range",
    outOfRange.reason)
-- 缺表／缺列／缺格：missing，不当作空白。
local noTable = cavalry.meleeRoll({ dice = 41, column = "1:1" })
assert(noTable.status == "missing" and noTable.reason == "melee_table_missing", noTable.reason)
local noColumn = cavalry.meleeRoll({ dice = 41, table = meleeTable })
assert(noColumn.status == "missing" and noColumn.reason == "melee_column_missing", noColumn.reason)
local noCell = cavalry.meleeRoll({ dice = 11, column = "3:2", table = meleeTable })
assert(noCell.status == "missing" and noCell.reason == "melee_table_cell_missing", noCell.reason)
-- 骰点非法：invalid。
local badDice = cavalry.meleeRoll({ dice = 57, column = "1:1", table = meleeTable })
assert(badDice.status == "invalid" and badDice.reason == "melee_roll_must_be_ordered_2d6", badDice.reason)

-- 19.9.3：空白＝弹回印制移动力的 1/3，随后士气检定：通过则混乱，已混乱则 PGD。
local bouncePass = cavalry.bounce({ unit = light, printed_movement = 14,
    morale = { status = "ok", results = { { outcome = "pass" } } } })
assert(bouncePass.status == "ok" and bouncePass.mp == 4, "14/3 = 4")
assert(bouncePass.state == "disorder", "通过则混乱")
local bounceFail = cavalry.bounce({ unit = light, printed_movement = 14,
    morale = { status = "ok", results = { { outcome = "fail" } } } })
assert(bounceFail.state == "pgd" and bounceFail.rout_mp == 18, "失败溃退，14 + 4 = 18")
local bouncedAgain = cavalry.bounce({ unit = cavalryUnit("cv-dis", "FR", { state = "disorder" }),
    printed_movement = 12, morale = { status = "ok", results = { { outcome = "pass" } } } })
assert(bouncedAgain.state == "pgd", "已混乱则溃退")
local bounceNoMorale = cavalry.bounce({ unit = light, printed_movement = 14 })
assert(bounceNoMorale.status == "missing" and bounceNoMorale.reason == "morale_result_missing",
    bounceNoMorale.reason)

-- 19.15：有效值与失去／恢复
local readiness = cavalry.readiness({ unit = light })
assert(readiness.status == "ok", readiness.reason)
assert(readiness.movement == 14 and readiness.melee == 20, "就绪：印刷值")
local fatReady = cavalry.readiness({ unit = cavalryUnit("cv-fat2", "FR", { readiness = "fatigued" }) })
assert(fatReady.movement == 7 and fatReady.melee == 10, "疲劳：1/2")
local exhReady = cavalry.readiness({ unit = exhausted })
assert(exhReady.movement == math.floor(14 / 3) and exhReady.melee == 20 / 3, "力竭：1/3")
assert(exhReady.can_charge == false and exhReady.can_reaction_charge == false
    and exhReady.can_reaction_move == false, "19.15.5：力竭不得任何冲锋与反应移动")
assert(cavalry.readiness({ unit = cavalryUnit("cv-f3", "FR", { readiness = "fatigued" }) }).can_charge == false,
    "19.15.4：疲劳不得冲锋")
-- 混乱叠乘（19.15.4 示例：疲劳且混乱即 1/4）。
local confused = cavalry.readiness({ unit = cavalryUnit("cv-conf", "FR", { readiness = "fatigued",
    state = "disorder" }), confusion = true })
assert(confused.melee == 5, "20 × 1/2 × 1/2 = 5")
-- 19.14.1：印制移动力与声明类别冲突时报 invalid。
local conflict = cavalry.readiness({ unit = cavalryUnit("cv-conflict", "FR",
    { cavalry_class = "light", printed_movement = 12 }) })
assert(conflict.status == "invalid" and conflict.reason == "cavalry_class_conflicts_with_printed_movement",
    conflict.reason)
-- 缺印刷移动力／缺读数：missing。
local noPrinted = cavalry.readiness({ unit = noMovement })
assert(noPrinted.status == "missing" and noPrinted.reason == "printed_movement_missing_or_invalid",
    noPrinted.reason)
local noReadiness = cavalryUnit("cv-nord", "FR")
noReadiness.readiness = nil
assert(cavalry.readiness({ unit = noReadiness }).status == "missing", "缺备战度报 missing")

-- 19.15.1：参与近战与进行骑兵冲锋各失一级，两者同时满足失两级；目标与机会／反应冲锋不计。
local loseBoth = cavalry.loseReadiness({ unit = light, melee = true, charged = { cavalry = true } })
assert(loseBoth.status == "ok" and loseBoth.from == "ready" and loseBoth.readiness == "exhausted"
    and loseBoth.levels == 2, "两级")
local loseOne = cavalry.loseReadiness({ unit = light, melee = true, charged = { opportunity = true } })
assert(loseOne.readiness == "fatigued" and loseOne.levels == 1, "机会冲锋不计入")
local loseNone = cavalry.loseReadiness({ unit = light, melee = false, charged = { reaction = true } })
assert(loseNone.status == "none" and loseNone.levels == 0)
-- 19.15.1.1：已达力竭不再下降。
local capped = cavalry.loseReadiness({ unit = exhausted, melee = true, charged = { cavalry = true } })
assert(capped.status == "none" and capped.capped == true, capped.reason)
-- 19.15.1.3：反应移动／撤退耗费超过半数移动力则以力竭结束。
local retreatHeavy = cavalry.retreatFatigue({ unit = light, available_mp = 14, mp_spent = 8,
    kind = "pre_charge_retreat" })
assert(retreatHeavy.status == "ok" and retreatHeavy.readiness == "exhausted")
local retreatLight = cavalry.retreatFatigue({ unit = light, available_mp = 14, mp_spent = 7,
    kind = "reaction_move" })
assert(retreatLight.status == "none" and retreatLight.reason == "retreat_within_half_mp")
local retreatMissing = cavalry.retreatFatigue({ unit = light, kind = "reaction_move" })
assert(retreatMissing.status == "missing" and retreatMissing.reason == "available_mp_missing_or_invalid",
    retreatMissing.reason)
-- 19.15.3：恢复备战度；缺标准一律 missing。
local recover = cavalry.recoverReadiness({ unit = cavalryUnit("cv-rec", "FR", { readiness = "exhausted" }),
    criteria = { mp_half_or_less = true, charged = false, retreat_over_half = false,
        reaction_move_over_half = false, melee_without_keeping_readiness = false } })
assert(recover.status == "ok" and recover.readiness == "ready" and recover.levels == 2,
    "19.15.3.2：完全未移动恢复全部")
local recoverOne = cavalry.recoverReadiness({ unit = cavalryUnit("cv-rec2", "FR", { readiness = "fatigued" }),
    criteria = { mp_half_or_less = false, charged = false, retreat_over_half = false,
        reaction_move_over_half = false, melee_without_keeping_readiness = false } })
assert(recoverOne.status == "ok" and recoverOne.readiness == "fatigued" and recoverOne.levels == 0,
    "19.15.3.1：移动不超过半数恢复一级；已就绪则不变")
local noRecover = cavalry.recoverReadiness({ unit = light,
    criteria = { mp_half_or_less = true, charged = true, retreat_over_half = false,
        reaction_move_over_half = false, melee_without_keeping_readiness = false } })
assert(noRecover.status == "none" and noRecover.reason == "recovery_conditions_not_met", noRecover.reason)
local recoverMissing = cavalry.recoverReadiness({ unit = light,
    criteria = { mp_half_or_less = true, charged = false } })
assert(recoverMissing.status == "missing"
    and recoverMissing.reason == "recovery_criterion_missing"
    and recoverMissing.trace.criterion ~= nil, "缺恢复标准报 missing 并指出缺哪一项")

-- ---------------------------------------------------------------------------
-- T11-5（19.10／19.11／19.12）：推进、追击、集结
-- ---------------------------------------------------------------------------

local advance = cavalry.advance({ unit = light, empty_hexes = { { hex = "e1" } } })
assert(advance.status == "ok" and advance.must_advance == true and advance.state_after == "disorder")
assert(advance.note_disorder == true and advance.triggers_opportunity == true)
local advanceNoEmpty = cavalry.advance({ unit = light, empty_hexes = {} })
assert(advanceNoEmpty.status == "none" and advanceNoEmpty.reason == "no_hex_emptied_no_advance")
local advanceMissing = cavalry.advance({ unit = light })
assert(advanceMissing.status == "missing" and advanceMissing.reason == "empty_target_hexes_missing",
    advanceMissing.reason)
local lineAdvance = cavalry.advance({ unit = cavalryUnit("cv-line2", "FR", { hexes = 2 }),
    empty_hexes = { { hex = "e1" } } })
assert(#lineAdvance.notes == 1 and lineAdvance.notes[1].triggers_opportunity == true,
    "19.10：横队收拢可触发机会反应")

-- 19.11：DD# 畏缩格数或 PGD 后最多 3 格；轻骑兵额外 1 点，最多 4 点。
local pursuitDd = cavalry.pursuit({ unit = cavalryUnit("cv-heavy2", "FR", { cavalry_class = "heavy",
    printed_movement = 12 }), retreat_kind = "dd", dd_hexes = 2, target_strength = 5 })
assert(pursuitDd.status == "ok" and pursuitDd.hexes == 2 and pursuitDd.losses == 2, pursuitDd.reason)
local pursuitLight = cavalry.pursuit({ unit = light, retreat_kind = "pgd", target_strength = 9 })
assert(pursuitLight.hexes == 3 and pursuitLight.losses == 4, "轻骑兵 3 格 + 1 点，最多 4 点")
local pursuitCapped = cavalry.pursuit({ unit = light, retreat_kind = "dd", dd_hexes = 2,
    target_strength = 1 })
assert(pursuitCapped.losses == 1, "目标被消灭则追击立即结束")
local pursuitDestroyed = cavalry.pursuit({ unit = light, retreat_kind = "pgd", target_strength = 2 })
assert(pursuitDestroyed.losses == 2)
-- 19.11.2：不得追击进入禁止地形；进入敌方骑兵影响区即刻结束。
local pursuitBlocked = cavalry.pursuit({ unit = light, retreat_kind = "pgd", terrain_blocked = true })
assert(pursuitBlocked.status == "none" and pursuitBlocked.reason == "pursuit_blocked")
assert(pursuitBlocked.reason_code == "terrain")
local pursuitZoc = cavalry.pursuit({ unit = light, retreat_kind = "pgd", blocked_by_zoc = true })
assert(pursuitZoc.reason_code == "enemy_cavalry_zoc")
-- 缺撤退类型／缺 DD#：missing。
local noRetreatKind = cavalry.pursuit({ unit = light })
assert(noRetreatKind.status == "missing" and noRetreatKind.reason == "retreat_kind_missing_or_unknown",
    noRetreatKind.reason)
local noDd = cavalry.pursuit({ unit = light, retreat_kind = "dd" })
assert(noDd.status == "missing" and noDd.reason == "dd_hexes_missing_or_invalid", noDd.reason)

-- 19.12：骑兵重新集结每堆叠最多 5 MP，自愿，可触发机会反应。
local regroup = cavalry.regroup({ unit = light, mp_spent = 5 })
assert(regroup.status == "ok" and regroup.mp_limit == 5 and regroup.triggers_opportunity == true)
assert(cavalry.regroup({ unit = cavalryUnit("cv-pgd2", "FR", { state = "pgd" }) }).status == "none",
    "19.12：溃退或弹回者不得集结")
local regroupOver = cavalry.regroup({ unit = light, mp_spent = 6 })
assert(regroupOver.status == "invalid" and regroupOver.reason == "mp_spent_exceeds_regroup_limit",
    regroupOver.reason)

-- ---------------------------------------------------------------------------
-- T11-6（19.1.1／19.13）：同一 MU 两次冲锋都推进到近战前，随后玩家选战斗
-- ---------------------------------------------------------------------------

local chargeOne = cavalryUnit("cv-mu-1", "FR", { formation = "line", printed_movement = 14 })
local chargeTwo = cavalryUnit("cv-mu-2", "FR", { formation = "line", printed_movement = 14 })
local muCharges = {
    { id = "ch-T11-1", declaration = { unit = chargeOne, target = "inf-alpha",
        formation = "line", facing = "north" }, keep_readiness = true, order = 1,
        reach = cavalry.reach({ unit = chargeOne, origin = "h1", charge_id = "ch-T11-1",
            zone = { { hex = "h2", depth = 1 }, { hex = "h3", depth = 2 } },
            deps = lineMap({ ["h1>h2"] = 1, ["h2>h3"] = 1 }) }) },
    { id = "ch-T11-2", declaration = { unit = chargeTwo, target = "cav-beta",
        formation = "line", facing = "north" }, keep_readiness = false, order = 2,
        reach = cavalry.reach({ unit = chargeTwo, origin = "h1", charge_id = "ch-T11-2",
            zone = { { hex = "h2", depth = 1 }, { hex = "h3", depth = 2 } },
            deps = lineMap({ ["h1>h2"] = 1, ["h2>h3"] = 1 }) }) }
}
local preMelee = {}
for index, entry in ipairs(muCharges) do
    local step = cavalry.sequence(entry)
    assert(step.status == "ok", "冲锋 " .. entry.id .. " 应推进至近战前：" .. tostring(step.reason))
    assert(step.pre_melee.status == "awaiting_melee")
    assert(step.pre_melee.charge_id == entry.id)
    assert(#step.stages == 6, "19.1.1 六步程序齐备")
    assert(step.stages[1].name == "declare" and step.stages[2].name == "charge_movement"
        and step.stages[3].name == "reaction" and step.stages[4].name == "melee"
        and step.stages[5].name == "regroup" and step.stages[6].name == "complete")
    preMelee[#preMelee + 1] = step.pre_melee
end
assert(#preMelee == 2, "同一 MU 的两次冲锋都在近战前待决")
assert(preMelee[1].order == 1 and preMelee[2].order == 2, "待决顺序由玩家指定（当前行动方先选）")
assert(preMelee[1].keep_readiness == true and preMelee[2].keep_readiness == false,
    "19.15.2 保持备战度的决定在宣布冲锋时做出")
-- 缺宣布：missing。
local noDeclaration = cavalry.sequence({ id = "ch-T11-3" })
assert(noDeclaration.status == "missing" and noDeclaration.reason == "declaration_missing",
    noDeclaration.reason)
-- 19.2.7：缺宣布目标（非轻骑兵免宣布情形）报 missing。
local noTargetDeclared = cavalry.sequence({ id = "ch-T11-4", declaration = {
    unit = cavalryUnit("cv-mu-3", "FR", { cavalry_class = "heavy", printed_movement = 12,
        formation = "line" }) } })
assert(noTargetDeclared.status == "missing" and noTargetDeclared.reason == "declared_target_missing",
    noTargetDeclared.reason)
-- 19.15.4／19.15.5：疲劳与力竭不得发起骑兵冲锋。
local fatigueCharge = cavalry.sequence({ id = "ch-T11-5", declaration = {
    unit = cavalryUnit("cv-fat4", "FR", { readiness = "fatigued" }), target = "inf-alpha" } })
assert(fatigueCharge.status == "none" and fatigueCharge.reason == "fatigued_cannot_charge")
local exhaustedCharge = cavalry.sequence({ id = "ch-T11-6", declaration = {
    unit = cavalryUnit("cv-exh4", "FR", { readiness = "exhausted" }), target = "inf-alpha" } })
assert(exhaustedCharge.status == "none" and exhaustedCharge.reason == "exhausted_cannot_charge")
-- 19.8：召回成功的冲锋跳过近战，直接进入集结与完成。
local recalled = cavalry.sequence({ id = "ch-T11-7", declaration = {
    unit = cavalryUnit("cv-mu-4", "FR"), target = "inf-gamma" }, recall = { success = true } })
assert(recalled.status == "ok" and recalled.ended_by_recall == true and recalled.skip_to_step == 5)
local forced = cavalry.sequence({ id = "ch-T11-8", declaration = {
    unit = cavalryUnit("cv-mu-5", "FR"), target = "inf-delta" }, recall = { success = false } })
assert(forced.status == "ok" and forced.ready_for_melee == true, "召回想定失败则继续冲锋为强制")

-- 19.13：冲锋完成后备战度下降与冲锋标记翻面。
local complete = cavalry.completeCharges({ phase = "charge", units = {
    { unit = cavalryUnit("cv-c1", "FR"), melee = true, charge_kind = { cavalry = true } },
    { unit = cavalryUnit("cv-c2", "FR"), melee = true, charge_kind = { reaction = true } },
    { unit = cavalryUnit("cv-c3", "FR"), melee = false, charge_kind = { cavalry = true } }
} })
assert(complete.status == "ok", complete.reason)
assert(#complete.updates == 3 and #complete.markers == 3)
assert(complete.updates[1].levels == 2 and complete.updates[1].to == "exhausted",
    "近战 + 骑兵冲锋 = 两级")
assert(complete.updates[2].levels == 1 and complete.updates[2].to == "fatigued",
    "仅近战（反应冲锋不计入）= 一级")
assert(complete.updates[3].levels == 1 and complete.updates[3].to == "fatigued", "仅冲锋 = 一级")
assert(complete.markers[1].marker == "charge_flipped"
    and complete.markers[1].remove_phase == "rally", "19.13.2 冲锋标记在重整阶段移除")
local completeNoKind = cavalry.completeCharges({ units = { { unit = cavalryUnit("cv-c4", "FR"),
    melee = true } } })
assert(completeNoKind.status == "missing" and completeNoKind.reason == "charge_kind_missing",
    completeNoKind.reason)
local completeNoUnits = cavalry.completeCharges({})
assert(completeNoUnits.status == "missing" and completeNoUnits.reason == "units_missing",
    completeNoUnits.reason)

print("PASS: cavalry synthetic cases (T11 charge/movement/reaction/recall/readiness/melee/pursuit/regroup, "
    .. "T12 supplied deployed artillery auto-resist and infantry+artillery square prompt), "
    .. checks .. " assertions, missing/invalid never coerced to 0")
