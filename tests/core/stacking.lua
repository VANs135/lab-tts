-- 合成数据测试：通规 11 堆叠（stacking.lua）。不依赖作品文件。
local stacking = dofile("core/an_xxx/rules/stacking.lua")
local function eq(actual, expected, msg)
    if actual ~= expected then error((msg or "assert eq failed") .. ": got=" .. tostring(actual) .. " expected=" .. tostring(expected), 2) end
end
local function truthy(v, msg) if not v then error(msg or "expected truthy", 2) end end

local function findViolation(res, kind)
    for _, v in ipairs(res.violations or {}) do if v.kind == kind then return v end end
    return nil
end

-- effectivePoints：与步兵混堆时炮兵 1 点按 6 点；将领/支援/AAW 不计。
local pts, err = stacking.effectivePoints({ { arm = "infantry", points = 3 }, { arm = "artillery", points = 1 }, { arm = "leader" } })
eq(err, nil, "effectivePoints err")
eq(pts, 9, "infantry 3 + artillery 1*6")
pts = stacking.effectivePoints({ { arm = "cavalry", points = 4 }, { arm = "artillery", points = 1 } })
eq(pts, 5, "cavalry+artillery raw points")
pts = stacking.effectivePoints({ { arm = "infantry", points = 3 }, { arm = "aaw", points = 0 }, { arm = "support" } })
eq(pts, 3, "aaw/support excluded")
local p2, perr = stacking.effectivePoints({ { arm = "infantry" } })
eq(p2, nil); eq(perr, "unit_points_missing")

-- stackLimit：地形上限、剧本覆盖、缺表缺地形。
local stackChart = {
    terrains = {
        clear = { max_points = 6, max_battalions = 1 },
        forest = { max_points = 4, max_battalions = 1 },
        hill = 8,
    },
    overrides = {
        { scenario = "alt", terrain = "hill", limits = { max_points = 10 } },
        { terrain = "forest", from_date = "1807-01-01", limits = { max_points = 5 } },
    }
}
local lim = stacking.stackLimit({ chart = stackChart, terrain = "clear" })
eq(lim.status, "ok"); eq(lim.max_points, 6); eq(lim.max_battalions, 1)
eq(stacking.stackLimit({ chart = stackChart, terrain = "hill" }).max_points, 8)
eq(stacking.stackLimit({ chart = stackChart, terrain = "hill", scenario = "alt" }).max_points, 10)
eq(stacking.stackLimit({ chart = stackChart, terrain = "hill", scenario = "other" }).max_points, 8, "override scenario isolated")
eq(stacking.stackLimit({ chart = stackChart, terrain = "forest", date = "1806-12-31" }).max_points, 4)
eq(stacking.stackLimit({ chart = stackChart, terrain = "forest", date = "1807-01-01" }).max_points, 5)
eq(stacking.stackLimit({ chart = stackChart, terrain = "unknown" }).reason, "stacking_limit_missing")
eq(stacking.stackLimit({ terrain = "clear" }).reason, "stacking_chart_missing")

-- checkStack：超限差额、营例外、混堆、AAW、自愿自动混乱、PGD 混堆。
local function cs(units, terrain, extra)
    local spec = { units = units, terrain = terrain or "clear", chart = stackChart, voluntary = true, hex = "101.101" }
    if extra then for k, v in pairs(extra) do spec[k] = v end end
    return stacking.checkStack(spec)
end
local r = cs({ { id = "i1", arm = "infantry", points = 3, state = "good", echelon = "battalion" },
               { id = "a1", arm = "artillery", points = 1, state = "good" } })
eq(r.status, "violation", "9 effective > 6")
local ov = findViolation(r, "over_limit")
eq(ov.difference, 3); eq(ov.effective_points, 9); eq(ov.max_points, 6)

-- 「N 点或一个营」：一个营自身 7 点仍在 clear 豁免（只要整格仅此营）。
r = cs({ { id = "b1", arm = "infantry", points = 7, state = "good", echelon = "battalion" } })
eq(r.status, "ok", "one battalion exception")
-- 两个营 6+1 点：营例外不成立，超限。
r = cs({ { id = "b1", arm = "infantry", points = 6, state = "good", echelon = "battalion" },
         { id = "b2", arm = "infantry", points = 1, state = "good", echelon = "battalion" } })
eq(r.status, "violation")

r = cs({ { id = "i1", arm = "infantry", points = 3, state = "good", echelon = "battalion" },
         { id = "c1", arm = "cavalry", points = 2, state = "good", echelon = "regiment" } })
truthy(findViolation(r, "infantry_cavalry_mix"))
r = cs({ { id = "c1", arm = "cavalry", points = 3, state = "good", echelon = "regiment" },
         { id = "a1", arm = "artillery", points = 1, state = "good" } })
truthy(findViolation(r, "cavalry_artillery_mix"))
r = cs({ { id = "i1", arm = "infantry", points = 3, state = "good", echelon = "battalion", formation = "line" },
         { id = "s1", arm = "infantry", points = 2, state = "good", echelon = "company", formation = "skirmish" } })
truthy(findViolation(r, "skirmish_mix"))
r = cs({ { id = "i1", arm = "infantry", points = 2, state = "good", echelon = "battalion" },
         { id = "w1", arm = "aaw", points = 0, state = "good" } })
truthy(findViolation(r, "aaw_stack"))
-- 11.1.1/11.1.2：将领/副官无堆叠值，不占营例外名额，也不构成 AAW 冲突。
r = cs({ { id = "b1", arm = "infantry", points = 7, state = "good", echelon = "battalion" },
         { id = "ld", arm = "leader" } })
eq(r.status, "ok", "one battalion plus leader")
r = cs({ { id = "w1", arm = "aaw", points = 0, state = "good" },
         { id = "ld", arm = "leader" } })
eq(r.status, "ok", "aaw plus leader")
-- AAW 的数量本身仍受 11.1.2 限制：两个 AAW 不得同堆。
r = cs({ { id = "w1", arm = "aaw", points = 0, state = "good" },
         { id = "w2", arm = "aaw", points = 0, state = "good" } })
truthy(findViolation(r, "aaw_stack"))

-- 良好+混乱自愿：终局自动混乱，不判堆叠违规。
r = cs({ { id = "g1", arm = "infantry", points = 2, state = "good", echelon = "battalion" },
         { id = "d1", arm = "infantry", points = 2, state = "disorder", echelon = "battalion" } })
eq(r.status, "ok", "good+disorder voluntary allowed")
eq(r.auto_disorder, true); eq(r.resulting_states.g1, "disorder"); eq(r.resulting_states.d1, "disorder")
-- 良好+PGD 非法混堆。
r = cs({ { id = "g1", arm = "infantry", points = 2, state = "good", echelon = "battalion" },
         { id = "p1", arm = "infantry", points = 2, state = "pgd", echelon = "battalion" } })
truthy(findViolation(r, "pgd_mix"))
-- 混乱+PGD 同样非法混堆。
r = cs({ { id = "d1", arm = "infantry", points = 2, state = "disorder", echelon = "battalion" },
         { id = "p1", arm = "infantry", points = 2, state = "pgd", echelon = "battalion" } })
truthy(findViolation(r, "pgd_mix"))
-- 缺战斗单位点数显式 missing。
r = cs({ { id = "i1", arm = "infantry", state = "good" } })
eq(r.status, "missing"); eq(r.reason, "unit_points_missing")
-- 缺地形表数据显式 missing。
eq(stacking.checkStack({ units = {}, terrain = "clear" }).reason, "stacking_chart_missing")
eq(stacking.checkStack({ units = {}, terrain = "clear", chart = stackChart, date = "bad" }).status, "ok")

-- 多格阵型排他。
local mr = stacking.checkMultiHex({ units = {
    { id = "line1", arm = "infantry", multi_hex = true, cells = { "h1", "h2" } },
    { id = "i2", arm = "infantry", points = 2, cells = { "h2" } },
} })
eq(mr.status, "violation"); truthy(findViolation(mr, "multi_hex_exclusive"))
mr = stacking.checkMultiHex({ units = {
    { id = "line1", arm = "infantry", multi_hex = true, cells = { "h1", "h2" } },
    { id = "art1", arm = "artillery", points = 1, cells = { "h1", "h2" } },
} })
eq(mr.status, "violation"); truthy(findViolation(mr, "multi_hex_support_multi_cell"))
mr = stacking.checkMultiHex({ units = {
    { id = "line1", arm = "infantry", multi_hex = true, cells = { "h1", "h2" } },
    { id = "art1", arm = "artillery", points = 1, cells = { "h1" } },
} })
eq(mr.status, "ok", "artillery may occupy one cell of multi-hex line")
mr = stacking.checkMultiHex({ units = {
    { id = "l1", arm = "infantry", multi_hex = true, cells = { "a", "b" }, stack_group = "S" },
    { id = "l2", arm = "infantry", multi_hex = true, cells = { "b", "c" }, stack_group = "S" },
} })
eq(mr.status, "ok", "same stack group may share")
mr = stacking.checkMultiHex({ units = { { id = "l1", arm = "infantry", multi_hex = true } } })
eq(mr.status, "missing"); eq(mr.reason, "multi_hex_cells_missing")

-- 11.1.4 违规结果表。
local vt = { rows = {
    { states = { "good", "good" }, effect = "transfer" },
    { states = { "good", "disorder" }, effect = "transfer" },
    { states = { "good", "pgd" }, effect = "morale_check", modifier = -12 },
    { states = { "disorder", "pgd" }, effect = "pgd_retreat" },
    { states = { "pgd", "pgd" }, effect = "pgd_retreat" },
} }
local vl = stacking.violationLookup({ table = vt, states = { "pgd", "good" } })
eq(vl.status, "ok"); eq(vl.pair, "good+pgd"); eq(vl.effect, "morale_check"); eq(vl.modifier, -12)
eq(stacking.violationLookup({ table = vt, states = { "good", "good" } }).effect, "transfer")
eq(stacking.violationLookup({ table = vt, states = { "bad", "good" } }).status, "invalid")
eq(stacking.violationLookup({ table = { rows = {} }, states = { "good", "good" } }).reason, "stacking_violation_row_missing")
local vr = stacking.violationResult({ table = vt, states = { "good", "pgd" } })
eq(vr.status, "ok"); eq(vr.morale_check_required, true); eq(vr.all_units_morale_check, true); eq(vr.modifier, -12)
vr = stacking.violationResult({ table = vt, states = { "good", "good" }, passive_movement = true })
eq(vr.transfer_required, true); eq(vr.all_units_morale_check, true)
vr = stacking.violationResult({ table = vt, states = { "pgd", "pgd" }, terrain = "open", nearest_enemy_distance = 20 })
eq(vr.pgd_retreat, true); eq(vr.exempt, false)
vr = stacking.violationResult({ table = vt, states = { "pgd", "pgd" }, terrain = "forest", nearest_enemy_distance = 16 })
eq(vr.exempt, true); eq(vr.pgd_retreat, false); eq(vr.effect, "none")
eq(stacking.violationResult({ table = vt, states = { "pgd", "pgd" } }).reason, "footnote3_data_missing")
-- 真实通规表第一行包含「，或」，同时匹配良好+良好与混乱+混乱（11.1.4）。
local realConditionRows = { rows = {
    { condition = "良好秩序与良好秩序，或混乱与混乱", result = "转移^1,2" },
    { condition = "良好秩序与混乱", result = "转移^1,2" },
    { condition = "良好秩序与PGD(溃退)", result = "士气检定^2 且有掷骰修正-12" },
    { condition = "混乱与PGD(溃退)", result = "PGD(溃退)" },
    { condition = "PGD(溃退)与PGD(溃退)", result = "PGD(溃退)^3" },
} }
for _, st in ipairs({ { "good", "good" }, { "disorder", "disorder" } }) do
    local realvl = stacking.violationLookup({ table = realConditionRows, states = st })
    eq(realvl.status, "ok"); eq(realvl.effect, "transfer"); eq(realvl.text, "转移^1,2")
end
eq(stacking.violationLookup({ table = realConditionRows, states = { "good", "pgd" } }).modifier, -12)
-- 地形的空地判定忽略大小写：Clear 属空地，不享受脚注 3 的非空地豁免。
vr = stacking.violationResult({ table = vt, states = { "pgd", "pgd" }, terrain = "Clear", nearest_enemy_distance = 20 })
eq(vr.pgd_retreat, true); eq(vr.exempt, false)
vr = stacking.violationResult({ table = vt, states = { "pgd", "pgd" }, terrain = "Forest", nearest_enemy_distance = 20 })
eq(vr.exempt, true); eq(vr.pgd_retreat, false)
vr = stacking.violationResult({ table = vt, states = { "pgd", "pgd" }, terrain = "Forest", nearest_enemy_distance = 15 })
eq(vr.exempt, false); eq(vr.pgd_retreat, true)

-- 11.1.3 无将领堆叠士气 -3/每多一个营团。
local cm = stacking.commandStackModifier({ has_leader = false, units = {
    { id = "b1", arm = "infantry", echelon = "battalion" },
    { id = "b2", arm = "infantry", echelon = "battalion" },
    { id = "c1", arm = "infantry", echelon = "company" },
} })
eq(cm.status, "ok"); eq(cm.modifier, -3); eq(cm.extra_units, 1)
eq(stacking.commandStackModifier({ has_leader = true, units = {} }).modifier, 0)
eq(stacking.commandStackModifier({ has_leader = false, units = { { id = "b", arm = "infantry" } } }).reason, "unit_echelon_missing")
-- 炮兵也计为战斗单位；骑炮混堆或步炮混堆均按超出第一个的单位数 -3。
local cmArt = stacking.commandStackModifier({ has_leader = false, units = {
    { id = "b1", arm = "infantry", echelon = "battalion" },
    { id = "a1", arm = "artillery" },
} })
eq(cmArt.modifier, -3); eq(#cmArt.counted, 2)
local cmArt2 = stacking.commandStackModifier({ has_leader = false, units = {
    { id = "b1", arm = "infantry", echelon = "battalion" },
    { id = "b2", arm = "infantry", echelon = "battalion" },
    { id = "a1", arm = "artillery" },
} })
eq(cmArt2.modifier, -6); eq(#cmArt2.counted, 3)

-- 11.3 建制/国籍混堆 -6；共同将领或老近卫军在上例外。
local mixed = {
    { id = "i1", arm = "infantry", corps = "I", nationality = "FR" },
    { id = "i2", arm = "infantry", corps = "II", nationality = "FR" },
}
local mm = stacking.corpsMoraleModifier({ units = mixed })
eq(mm.modifier, -6)
eq(stacking.corpsMoraleModifier({ units = mixed, common_commander = true }).modifier, 0)
local og = stacking.corpsMoraleModifier({ units = {
    { id = "og", arm = "infantry", corps = "G", nationality = "FR", old_guard = true },
    { id = "i2", arm = "infantry", corps = "II", nationality = "FR" },
} })
eq(og.modifier, 0); eq(og.per_unit_bonus.i2, 6)
local ogBelow = stacking.corpsMoraleModifier({ units = {
    { id = "i2", arm = "infantry", corps = "II", nationality = "FR" },
    { id = "og", arm = "infantry", corps = "G", nationality = "FR", old_guard = true },
} })
eq(ogBelow.modifier, -6); eq(ogBelow.per_unit_bonus.i2, nil)
-- 无堆叠值的将领在堆叠顶部时不改变老近卫军的相对先后。
local ogLeaderTop = stacking.corpsMoraleModifier({ units = {
    { id = "ld", arm = "leader" },
    { id = "og", arm = "infantry", corps = "G", nationality = "FR", old_guard = true },
    { id = "i2", arm = "infantry", corps = "II", nationality = "FR" },
} })
eq(ogLeaderTop.modifier, 0); eq(ogLeaderTop.ignored_by_old_guard_above, true); eq(ogLeaderTop.per_unit_bonus.i2, 6)
local ogLeaderBelow = stacking.corpsMoraleModifier({ units = {
    { id = "ld", arm = "leader" },
    { id = "i2", arm = "infantry", corps = "II", nationality = "FR" },
    { id = "og", arm = "infantry", corps = "G", nationality = "FR", old_guard = true },
} })
eq(ogLeaderBelow.modifier, -6); eq(ogLeaderBelow.ignored_by_old_guard_above, false); eq(ogLeaderBelow.per_unit_bonus.i2, nil)

-- 位移顺序与执行：PGD 先，再混乱，再良好；同秩序最近进入先；炮兵与步兵混堆按 6 点折算。
local order = stacking.displacementOrder({
    { id = "g1", state = "good", arrived_seq = 9 },
    { id = "d1", state = "disorder", arrived_seq = 2 },
    { id = "p1", state = "pgd", arrived_seq = 1 },
    { id = "g2", state = "good", arrived_seq = 5 },
})
eq(table.concat(order, ","), "p1,d1,g1,g2")
local disp = stacking.chooseDisplaced({ limit = 3, units = {
    { id = "i1", arm = "infantry", points = 3, state = "good", arrived_seq = 1 },
    { id = "a1", arm = "artillery", points = 1, state = "good", arrived_seq = 2 },
    { id = "p1", arm = "infantry", points = 2, state = "pgd", arrived_seq = 0 },
} })
eq(disp.status, "ok"); eq(disp.displaced_ids[1], "p1")
truthy(disp.displaced[1].keep_facing and disp.displaced[1].keep_formation)

-- 11.2 加入堆叠置底，阵型不同需变阵（非免费）；11.2.1 改堆叠顺序需全员可自愿且有余 MP。
local js = stacking.joinStack({ stack = { { id = "top", formation = "line" } }, moving = { id = "m1", formation = "column" } })
eq(js.status, "ok"); eq(js.stack[2].id, "m1"); eq(js.formation_change_required, true); eq(js.new_formation, "line")
local co = stacking.canChangeOrder({ units = {
    { id = "a", voluntary_eligible = true, remaining_mp = 2 },
    { id = "b", voluntary_eligible = true, remaining_mp = 1 },
}, in_zoi = true })
eq(co.status, "ok"); eq(co.opportunity_reaction, true)
eq(stacking.canChangeOrder({ units = { { id = "a", voluntary_eligible = true, remaining_mp = 0 } } }).status, "invalid")

print("stacking PASS")