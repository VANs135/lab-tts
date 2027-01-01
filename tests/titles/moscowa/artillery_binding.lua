-- A07（T04）炮兵核对与可运行装配用例。
-- 用户确认口径：口径（5.1.6 最大射程）、步骑（18.14.1 步炮 3 格／骑炮 5 格）、
-- 当前弹药（18.14.1／18.14.2 开局 12 发、法国帝国近卫军 16 发，打一次少一次）
-- 不再作为逐枚待核数据。AAW 弹药车是通用编制标记，不绑定具体炮兵单位。
-- 只用仓库自带稳定单位键（unitId）与 tst-* 虚构标识；不含 GUID、贴图、存档或真实剧本日期。
-- 详见 titles/moscowa/units/炮兵口径与弹药绑定核对.md。
dofile("dist/moscowa/Global.lua")

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- ---------------------------------------------------------------------------
-- ① 源表：133 枚炮兵，四段印刷值齐全；口径/步骑/弹药由规则推导或在流程记账，
--    源表不另设逐枚待核列。
-- ---------------------------------------------------------------------------
local rows = LAB.csv("units/units.csv")
assert(rows and rows.headers[1] == "unitId" and rows.count == 988, "单位表表头与行数")
local headers = {}
for _, h in ipairs(rows.headers) do headers[h] = true end
for _, forbidden in ipairs({ "caliber", "mounted", "ammo", "initial_ammo", "aaw_group" }) do
    assert(not headers[forbidden], "units.csv 不按单位承载口径/弹药/弹药车绑定：" .. forbidden)
end
assert(headers.fireClose and headers.fireMedium and headers.fireLong and headers.maxRange, "四段印刷值列")
local guns, rowById = {}, {}
local rangeCounts = {}
for _, row in ipairs(rows.rows) do
    if row.kind == "炮兵" then
        local s, m, l, r = tonumber(row.fireClose), tonumber(row.fireMedium),
            tonumber(row.fireLong), tonumber(row.maxRange)
        assert(s and m and l and r and s > 0 and m > 0 and l > 0 and r >= 6 and r % 1 == 0,
            "三段印刷火力与最大射程须齐全：" .. tostring(row.unitId))
        assert(r == 8 or r == 9 or r == 12, "最大射程只取三档：" .. tostring(row.unitId))
        guns[row.unitId] = { side = row.side, range = r }
        rowById[row.unitId] = row
        rangeCounts[r] = (rangeCounts[r] or 0) + 1
    end
end
assert(count(guns) == 133, "133 枚炮兵")
assert(rangeCounts[8] == 12 and rangeCounts[9] == 86 and rangeCounts[12] == 35,
    "最大射程分布应为 8=12／9=86／12=35")
assert(guns["mos-FR-83691f3bdb76"] and guns["mos-FR-83691f3bdb76"].range == 12, "样本 12 磅炮在册")

-- ---------------------------------------------------------------------------
-- ② 军 × 口径索引：6 个粗组 / 46 个规则配对组；最大射程就是 5.1.6 的 AAW 口径
-- ---------------------------------------------------------------------------
local CORPS = {}
for _, c in ipairs({ "I", "II", "III", "IV", "V", "VI", "VII", "VIII",
    "Ic", "IIc", "IIIc", "IVc", "JG", "VG", "GA", "GC", "1W", "2W" }) do CORPS[c] = true end
local function normCorps(c)
    c = (c or ""):gsub("%s+", "")
    local head = c:sub(1, #c - 1)
    if #c >= 2 and c == c:upper() and c:sub(-1) == "C"
        and (head == "I" or head == "II" or head == "III" or head == "IV") then
        return head .. "c"
    end
    return c
end
local own = LAB.csv("units/归属派生.csv")
assert(own and own.headers[1] == "rowid" and own.count == 988, "归属派生表")
local perUnit, derived = {}, 0
for _, r in ipairs(own.rows) do
    if r.kind == "炮兵" then
        local cg, dm = normCorps(r.corpsGroup), normCorps(r.divisionMark)
        local corps = CORPS[dm] and dm or cg
        assert(CORPS[corps], "军标记须落在已登记的军号集合里：" .. tostring(r.unitId))
        perUnit[r.unitId] = { corps = corps, src = r.corpsSource }
        if r.corpsSource ~= "图印" then derived = derived + 1 end
    end
end
assert(count(perUnit) == 133, "归属派生覆盖 133 枚炮兵")
assert(derived == 36, "军归属为行号块派生的炮兵数（非印面读出）")
local coarse, groups = {}, {}
for id, g in pairs(guns) do
    coarse[g.side .. "/" .. g.range] = true
    local p = perUnit[id]
    assert(p, "归属派生缺该炮兵：" .. id)
    groups[g.side .. "/" .. p.corps .. "/" .. g.range] = true
end
assert(count(coarse) == 6, "阵营 × 口径 = 6 个粗组")
assert(count(groups) == 46, "阵营 × 军 × 口径 = 46 个规则配对组")

-- ---------------------------------------------------------------------------
-- ③ 弹药车只在标记库里有载体；46 组 / 134 枚；单位侧四张表都不承载弹药车
-- ---------------------------------------------------------------------------
local lib = LAB.csv("units/markers/标记库.csv")
assert(lib, "标记库在包内")
local aawGroups, aawPieces = {}, 0
for _, r in ipairs(lib.rows) do
    if r["类别"] == "弹药车" then
        local corps, cal = (r["原文"] or ""):match("^AAW%s+([^/]+)/(%d+)$")
        assert(corps and cal, "弹药车原文应为「AAW <军>/<磅数>」：" .. tostring(r.markerId))
        assert(cal == "8" or cal == "9" or cal == "12", "弹药车磅数只取三档：" .. tostring(r.markerId))
        assert(r["阵营"] == "法" or r["阵营"] == "俄", "弹药车阵营写法：" .. tostring(r.markerId))
        local side = (r["阵营"] == "法") and "FR" or "RU"
        aawGroups[side .. "/" .. normCorps(corps) .. "/" .. cal] = true
        aawPieces = aawPieces + tonumber(r["游戏内枚数"])
    end
end
assert(count(aawGroups) == 46, "46 个弹药车组")
assert(aawPieces == 134, "134 枚弹药车")
-- 同阵营、同军、同口径即可补给；AAW 是通用标记，不绑定到具体炮连。
for k in pairs(groups) do
    assert(aawGroups[k], "规则配对弹药车组缺失：" .. k)
end
for _, path in ipairs({ "units/units.csv", "units/编制树.csv", "units/归属派生.csv", "units/战区分层.csv" }) do
    local t = LAB.csv(path)
    assert(t, "包内应有：" .. path)
    for _, r in ipairs(t.rows) do
        for _, v in pairs(r) do
            if type(v) == "string" then
                assert(not v:find("弹药车", 1, true), path .. " 不得承载弹药车单位")
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- ④ printedGuns 只出印刷值；口径/步骑/开局弹药由装配层按规则推导
-- ---------------------------------------------------------------------------
local printed = LAB.title_fire_tables.printedGuns(LAB)
assert(count(printed) == 133, "printedGuns 覆盖 133 枚")
for id, g in pairs(printed) do
    assert(g.caliber == nil and g.ammo == nil and g.artillery_state == nil and g.mounted == nil,
        "印刷值表不重复派生字段：" .. id)
    assert(g.side == guns[id].side and g.max_range == guns[id].range, "印刷值与源表一致：" .. id)
end
assert(printed["mos-FR-83691f3bdb76"].max_range == 12 and printed["mos-FR-83691f3bdb76"].caliber == nil,
    "口径由装配层从最大射程派生，不混入印刷值表")
local schema = LAB.text("units/schema.json")
assert(schema, "schema.json 在包内")
assert(not schema:find("口径须逐枚印面核定", 1, true), "schema.json 不得再要求逐枚核口径")
assert(schema:find("装配层派生 caliber=最大射程", 1, true), "schema.json 须按 5.1.6 写明最大射程即口径")

-- ---------------------------------------------------------------------------
-- ⑤ 装配态：133 枚炮兵全部有口径、步骑分类、开局弹药；显式字段可覆盖推导
-- ---------------------------------------------------------------------------
local defs, ids, positions = {}, {}, {}
for _, row in ipairs(rows.rows) do
    if row.kind == "炮兵" then
        local mp = tonumber(row.mp)
        local strength = tonumber(row.initialStrength)
        local melee = tonumber(row.melee)
        defs[#defs + 1] = { id = row.unitId, side = row.side, kind = row.kind, name = row.name,
            nationality = row.side, mp = mp, printed_movement = mp,
            strength = strength, base = strength, melee = melee, printed_melee = melee,
            state = "good", old_guard = false }
        ids[row.unitId] = row.unitId .. "/battery"
        positions[row.unitId] = "010.010"
    end
end
assert(#defs == 133, "133 条炮兵定义")
local units = LAB.buildRuleUnits(defs, ids, positions)
local n, mountedCount, footCount, guardCount = 0, 0, 0, 0
for _, u in pairs(units) do
    n = n + 1
    local row = rowById[u.id]
    assert(row and u.arm == "artillery", "兵种映射与源行：" .. tostring(u.id))
    assert(u.caliber == tostring(guns[u.id].range),
        "口径须等于印刷最大射程（5.1.6）：" .. tostring(u.id))
    local expectedMounted = tonumber(row.mp) >= 8
    assert(u.mounted == expectedMounted, "步炮/骑炮按印制移动力判定：" .. tostring(u.id))
    if u.mounted then mountedCount = mountedCount + 1 else footCount = footCount + 1 end
    local isGuard = row.side == "FR" and row.name:find("近卫军", 1, true) ~= nil
    if isGuard then guardCount = guardCount + 1 end
    assert(u.ammo == (isGuard and 16 or 12),
        "开局弹药须按 18.14.1／18.14.2 给满：" .. tostring(u.id))
    assert(type(u.max_range) == "number" and u.max_range == guns[u.id].range,
        "最大射程必须有且与源表一致：" .. tostring(u.id))
    assert(u.artillery_state == nil,
        "展开状态由盘面操作在运行时设置，不是数据缺口：" .. tostring(u.id))
end
assert(n == 133, "133 枚装配态炮兵")
assert(mountedCount == 51 and footCount == 82, "51 枚骑炮／82 枚步炮")
assert(guardCount == 15, "15 枚法国帝国近卫军炮兵（开局 16 发）")
do
    local over = LAB.buildRuleUnits(
        { { id = "tst-battery", side = "RU", kind = "炮兵", name = "测试骑炮连",
            nationality = "RU", mp = 10, caliber = "12", mounted = false, ammo = 3,
            strength = 2, base = 2, melee = 4, printed_melee = 4, state = "good" } },
        { ["tst-battery"] = "tst-battery/1" }, { ["tst-battery"] = "010.010" })
    local u = over["tst-battery"]
    assert(u and u.caliber == "12" and u.mounted == false and u.ammo == 3,
        "显式口径/步骑/弹药覆盖默认推导")
end

-- ---------------------------------------------------------------------------
-- ⑥ 规则入口回退与真缺印刷值阻断：有最大射程即可得口径，不要求预录口径列
-- ---------------------------------------------------------------------------
local grid = { ox = 138.1236, oy = 12813.3178, col = 121.5, row = 105.22208655980927,
    radius = 70.14805770653952, half = 60.75, colMin = 1, colMax = 68, rowMin = 0, rowMax = 120,
    edgeTolerance = 0.75 }
local h0, h1 = "009.010", "010.010"
local function gun(extra)
    local u = { id = "tst-gun", arm = "artillery", side = "RU", hex = h0, formation = "line",
        facing = "SE", state = "good", artillery_state = "deployed", mounted = false,
        nationality = "RU", points = 3, strength = 3, base = 6, echelon = "battery", morale = 33,
        max_range = 9, printed_fire_short = 12, printed_fire_medium = 8, printed_fire_long = 4,
        printed_melee = 4, ammo = 1, first_fire_used = false, in_assault = false, assault_target = false }
    for k, v in pairs(extra or {}) do u[k] = v end
    return u
end
local ad = LAB.installAdapter({ grid = grid, ruleUnits = { ["tst-gun"] = gun() },
    positions = { ["tst-gun"] = h0 }, validateObjects = false })
local p = LAB.installPanel({ strictPlayers = true, playerSides = { Blue = "FR", Red = "RU" }, runtime = {
    applyUnit = function() return { ok = true } end, setXml = function() return { ok = true } end,
    show = function() return { ok = true } end, hide = function() return { ok = true } end,
    broadcast = function() end } })
local function participant()
    return LAB.title_fire_tables.artilleryParticipant(LAB, p, { guid = "tst-gun", target_hex = h1,
        supply = { source = "inherent", context_reviewed = true, evidence = "fictional inherent magazine" } })
end
local fallback = participant()
assert(fallback.ok and fallback.shooter.artillery.source_guid == "tst-gun",
    "只有印刷最大射程时由规则取口径：" .. tostring(fallback.reason))
ad.ruleUnits["tst-gun"] = gun()
ad.ruleUnits["tst-gun"].max_range = nil
ad.ruleUnits["tst-gun"].caliber = nil
local missing = participant()
assert(not missing.ok and missing.reason == "ordinary_deployed_artillery_state_or_printed_value_missing",
    "连最大射程也没有才显式报缺：" .. tostring(missing.reason))
ad.ruleUnits["tst-gun"] = gun({ caliber = "9" })
ad.ruleUnits["tst-gun"].max_range = nil
local noRange = participant()
assert(not noRange.ok and noRange.reason == "proofread_artillery_range_or_max_missing",
    "没有最大射程也无法计算射程带：" .. tostring(noRange.reason))

-- ---------------------------------------------------------------------------
-- ⑦ 真实装配炮兵：普通火力使用固有弹药，开局 12 发按规则扣为 11 发
-- ---------------------------------------------------------------------------
do
    dofile("dist/moscowa/Global.lua")
    local realRow
    for _, row in ipairs(rows.rows) do
        if row.kind == "炮兵" and row.side == "RU" and tonumber(row.initialStrength) > 0 then
            realRow = row
            break
        end
    end
    assert(realRow, "取一枚真实俄军炮连做样本")
    local realGun = realRow.unitId
    local target = "tst-a07-target"
    local hg, ht = "009.010", "010.010"
    local function world(hex)
        local c = LAB.coords.hexCenter(hex, grid)
        return { x = c.x, y = 1, z = c.y }
    end
    local objects = { [realGun] = { position = world(hg) }, [target] = { position = world(ht) } }
    local built = LAB.buildRuleUnits(
        { { id = realRow.unitId, side = realRow.side, kind = realRow.kind, name = realRow.name,
            nationality = realRow.side, mp = tonumber(realRow.mp),
            printed_movement = tonumber(realRow.mp), strength = tonumber(realRow.initialStrength),
            base = tonumber(realRow.initialStrength), melee = tonumber(realRow.melee),
            printed_melee = tonumber(realRow.melee), state = "good", old_guard = false } },
        { [realRow.unitId] = realRow.unitId .. "/battery" }, { [realRow.unitId] = hg })
    local gunState = built[realGun]
    assert(gunState and gunState.caliber == tostring(guns[realGun].range) and gunState.ammo == 12,
        "真实炮连装配后自带口径与 12 发开局弹药")
    gunState.artillery_state = "deployed"
    gunState.formation = "line"
    gunState.facing = "SE"
    local targetState = { id = target, arm = "infantry", side = "FR", hex = ht, formation = "line",
        facing = "NW", state = "good", points = 5, strength = 5, base = 5, echelon = "battalion",
        morale = 33, in_assault = false, assault_target = false }
    local anchors = {}
    for _, hex in ipairs({ "006.010", "040.005", "025.090" }) do
        anchors[#anchors + 1] = { hex = hex, world = world(hex) }
    end
    local ad2 = LAB.installAdapter({ grid = grid, anchors = anchors,
        positions = { [realGun] = hg, [target] = ht },
        ruleUnits = { [realGun] = gunState, [target] = targetState }, validateObjects = false,
        runtime = { getObject = function(guid) return objects[guid] end,
            place = function(guid, w) objects[guid].position = w; return true end } })
    local p2 = LAB.installPanel({ strictPlayers = true, playerSides = { Blue = "FR", Red = "RU" }, runtime = {
        applyUnit = function() return { ok = true } end, setXml = function() return { ok = true } end,
        show = function() return { ok = true } end, hide = function() return { ok = true } end,
        broadcast = function() end } })
    local supply = { source = "inherent", context_reviewed = true, evidence = "fictional inherent magazine" }
    local shown = LAB.title_fire_tables.artilleryParticipant(LAB, p2, { guid = realGun, target_hex = ht,
        supply = supply })
    assert(shown.ok and shown.shooter.artillery.source_guid == realGun,
        "真实炮连无需预录口径/弹药即可成为射击单位：" .. tostring(shown.reason))
    local spec = { id = "a07-real-gun", finish_side = "RU",
        map = { terrain = function() return { terrain = "Clear", sub = "" } end },
        shooters = { { guid = realGun, target_hex = ht, facing = "front", direction = "front",
            arc = { "front" }, supply = supply } },
        targets = { { guid = target, facing = "front" } } }
    local begun = LAB.beginTitleFirePhase(spec)
    assert(begun.ok, begun.reason)
    local shot = { id = "a07-shot", guid = realGun, target_hex = ht, dice = 11, distance = 1 }
    local resolved = LAB.resolveFireAttack("Red", shot)
    assert(resolved.ok, resolved.reason)
    assert(resolved.ammo and resolved.ammo.source_guid == realGun and resolved.ammo.spent == 1,
        "普通火力消耗 1 发固有弹药")
    local phasePanel = LAB.presentFirePhase()
    assert(phasePanel.ok, phasePanel.reason)
    local click = "fire-a07-real-gun|option:apply"
    local applied = labPanelClick("Red", click, "labBtn1")
    assert(applied.writeback and applied.writeback.ok,
        tostring(applied.reason or (applied.writeback and applied.writeback.reason)))
    assert(ad2.ruleUnits[realGun].ammo == 11,
        "打一次少一次：12 发变 11 发，实际=" .. tostring(ad2.ruleUnits[realGun].ammo))
end

print("PASS A07 artillery: 133 guns derive caliber from max range (8/9/12) and 51 mounted / 82 foot, "
    .. "ammo starts 12 (15 French Guard 16) and ordinary fire spends 1, 46 generic AAW groups / 134 markers "
    .. "need no unit binding, and only truly missing printed max range blocks")
