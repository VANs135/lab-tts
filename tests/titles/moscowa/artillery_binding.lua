-- A07（T04）炮兵口径、弹药与弹药车（AAW）绑定的核对结论固化用例。
-- 本作的结论是「不可核」：口径只核了 1 枚、步骑只核了 3 枚、弹药车关系 0 枚已核，
-- 所以本用例钉住的是**计数**与**缺绑定时的安全阻断**（不扣弹、不造成伤亡、不生成收据、拒绝重放）。
-- 只用仓库自带的稳定单位键（unitId）与 tst-* 虚构标识；不含 GUID、贴图、存档或真实剧本日期。
-- 详见 titles/moscowa/units/炮兵口径与弹药绑定核对.md。
dofile("dist/moscowa/Global.lua")

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- ---------------------------------------------------------------------------
-- ① 源表：133 枚炮兵，四段印刷值齐全，且源表根本没有口径/弹药类列
-- ---------------------------------------------------------------------------
local rows = LAB.csv("units/units.csv")
assert(rows and rows.headers[1] == "unitId" and rows.count == 988, "单位表表头与行数")
local headers = {}
for _, h in ipairs(rows.headers) do headers[h] = true end
for _, forbidden in ipairs({ "caliber", "mounted", "ammo", "initial_ammo", "aaw_group" }) do
    assert(not headers[forbidden], "units.csv 不得承载口径/弹药字段：" .. forbidden)
end
assert(headers.fireClose and headers.fireMedium and headers.fireLong and headers.maxRange, "四段印刷值列")
local guns = {}
for _, row in ipairs(rows.rows) do
    if row.kind == "炮兵" then
        local s, m, l, r = tonumber(row.fireClose), tonumber(row.fireMedium),
            tonumber(row.fireLong), tonumber(row.maxRange)
        assert(s and m and l and r and s > 0 and m > 0 and l > 0 and r >= 6 and r % 1 == 0,
            "三段印刷火力与最大射程须齐全：" .. tostring(row.unitId))
        -- 最大射程只取 8/9/12，与弹药车磅数档同值——这是巧合/设计，不是口径依据。
        assert(r == 8 or r == 9 or r == 12, "最大射程只取三档：" .. tostring(row.unitId))
        guns[row.unitId] = { side = row.side, range = r }
    end
end
assert(count(guns) == 133, "133 枚炮兵")
assert(guns["mos-FR-83691f3bdb76"] and guns["mos-FR-83691f3bdb76"].range == 12, "唯一已核口径的样本在册")

-- ---------------------------------------------------------------------------
-- ② 军 × 候选索引（最大射程）：6 个粗组 / 46 个候选组，全部为候选、0 组已核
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
assert(count(coarse) == 6, "阵营 × 最大射程 = 6 个粗组")
assert(count(groups) == 46, "阵营 × 军 × 最大射程 = 46 个候选组")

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
-- 每个候选组都能找到弹药车组——但这是**候选**，不是已核：见文档 §2.1 的 0 已核。
for k in pairs(groups) do
    assert(aawGroups[k], "候选弹药车组缺失：" .. k)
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
-- ④ printedGuns 只出印刷值：最大射程不得外泄成口径/弹药/展开状态/步骑
-- ---------------------------------------------------------------------------
local printed = LAB.title_fire_tables.printedGuns(LAB)
assert(count(printed) == 133, "printedGuns 覆盖 133 枚")
for id, g in pairs(printed) do
    assert(g.caliber == nil and g.ammo == nil and g.artillery_state == nil and g.mounted == nil,
        "印刷值里不得出现口径/弹药/展开状态/步骑：" .. id)
    assert(g.side == guns[id].side and g.max_range == guns[id].range, "印刷值与源表一致：" .. id)
end
assert(printed["mos-FR-83691f3bdb76"].max_range == 12 and printed["mos-FR-83691f3bdb76"].caliber == nil,
    "唯一已核口径仍须走核定层新增字段，不在 printedGuns 内")
-- 文档层不得再声称最大射程兼作口径（冲突 C4 已修）
local schema = LAB.text("units/schema.json")
assert(schema, "schema.json 在包内")
assert(not schema:find("同时用作弹药车口径档", 1, true), "schema.json 不得声称最大射程兼作口径档")
assert(schema:find("口径须逐枚印面核定", 1, true), "schema.json 须写明口径须逐枚核定")

-- ---------------------------------------------------------------------------
-- ⑤ 装配态：133 枚炮兵均无口径/步骑/弹药/展开状态 —— 安全阻断保持
-- ---------------------------------------------------------------------------
do
    local defs, ids, positions = {}, {}, {}
    for _, row in ipairs(rows.rows) do
        if row.kind == "炮兵" then
            defs[#defs + 1] = { id = row.unitId, side = row.side, kind = row.kind }
            ids[row.unitId] = row.unitId .. "/battery"
            positions[row.unitId] = "010.010"
        end
    end
    assert(#defs == 133, "133 条炮兵定义")
    local units = LAB.buildRuleUnits(defs, ids, positions)
    local n = 0
    for _, u in pairs(units) do
        n = n + 1
        assert(u.arm == "artillery", "兵种映射")
        assert(u.caliber == nil and u.mounted == nil and u.ammo == nil and u.artillery_state == nil,
            "装配态不得凭空给未核字段：" .. tostring(u.id))
        assert(type(u.max_range) == "number" and u.max_range == guns[u.id].range,
            "最大射程必须有且与源表一致：" .. tostring(u.id))
    end
    assert(n == 133, "133 枚装配态炮兵")
end

-- ---------------------------------------------------------------------------
-- ⑥ 缺口径 → 显式阻断；口径只能显式给，规则层不与最大射程互校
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
local noCaliber = participant()
assert(not noCaliber.ok and noCaliber.reason == "ordinary_deployed_artillery_state_or_printed_value_missing",
    "缺口径须显式报缺：" .. tostring(noCaliber.reason))
ad.ruleUnits["tst-gun"] = gun({ caliber = "9" })
local okCaliber = participant()
assert(okCaliber.ok and okCaliber.shooter.artillery.source_guid == "tst-gun", "显式口径后放行")
-- 规则层不与最大射程互校：射程 9 配口径 12 一样通过 —— 所以口径必须来自印面，不能来自射程。
ad.ruleUnits["tst-gun"] = gun({ caliber = "12" })
assert(participant().ok, "口径与最大射程在规则层互不校验（正因如此才不得由射程推导）")
ad.ruleUnits["tst-gun"] = gun({ max_range = 12 })
assert(not participant().ok, "只有最大射程、没有口径时仍须阻断")

-- ---------------------------------------------------------------------------
-- ⑦ 完整反应路径：真源表炮兵 + 虚构弹药车，缺绑定 → 不扣弹、不造成伤亡、不收据、重放同样阻断
-- ---------------------------------------------------------------------------
do
    dofile("dist/moscowa/Global.lua")
    local realGun
    for _, row in ipairs(rows.rows) do
        if row.kind == "炮兵" and row.side == "RU" and tonumber(row.initialStrength) > 0 and realGun == nil then
            realGun = row.unitId
        end
    end
    assert(realGun, "取一枚真实俄军炮连做样本")
    local mover, caisson = "tst-mover", "tst-aaw"
    local hm, hs, hc = "010.010", "011.011", "009.010"
    local hw = "009.011"
    local function world(hex)
        local c = LAB.coords.hexCenter(hex, grid)
        return { x = c.x, y = 1, z = c.y }
    end
    local anchors = {}
    for _, hex in ipairs({ "006.010", "040.005", "025.090" }) do
        anchors[#anchors + 1] = { hex = hex, world = world(hex) }
    end
    local objects = { [mover] = { position = world(hm) }, [realGun] = { position = world(hc) },
        [caisson] = { position = world(hw) } }
    local map = { terrain = function() return "clear" end,
        crossing = function() return { known = true, side = "SE", slope = 0, river = 0, stream = 0, bridge = 0, ferry = 0 } end }
    local titleMap = { terrain = function() return { terrain = "Clear", sub = "" } end }
    local function context()
        return { map = map, chart = { costs = { infantry = { clear = 2 } } },
            zones = { { unit = { id = realGun }, side = "RU", hex = hm, arm = "artillery" } },
            enemy_combat_hexes = {},
            stacking = { existing_units = {}, chart = { terrains = { clear = { max_points = 6 } } } } }
    end
    local function infantry(id, side, hex)
        return { id = id, arm = "infantry", side = side, hex = hex,
            formation = side == "FR" and "column" or "line", facing = "SE", points = 5, strength = 5,
            base = 5, echelon = "battalion", morale = 33, state = "good", remaining_mp = 6,
            fire_group = "法国", fire_class = "线列步兵、工兵", printed_fire = 8,
            first_fire_used = false, in_assault = false, assault_target = false }
    end
    local built = LAB.buildRuleUnits({ { id = realGun, side = "RU", kind = "炮兵" } },
        { [realGun] = realGun .. "/battery" }, { [realGun] = hc })
    local ruleUnits = { [mover] = infantry(mover, "FR", hm), [realGun] = built[realGun],
        [caisson] = { id = caisson, arm = "caisson", side = "RU", hex = hw, nationality = "RU", caliber = "12", ammo = 1 } }
    local ad2 = LAB.installAdapter({ grid = grid, anchors = anchors,
        positions = { [mover] = hm, [realGun] = hc, [caisson] = hw }, ruleUnits = ruleUnits,
        moveContext = context, validateObjects = false,
        runtime = { getObject = function(guid) return objects[guid] end,
            place = function(guid, w) objects[guid].position = w; return true end } })
    local p2 = LAB.installPanel({ strictPlayers = true, playerSides = { Blue = "FR", Red = "RU" }, runtime = {
        applyUnit = function() return { ok = true } end, setXml = function() return { ok = true } end,
        show = function() return { ok = true } end, hide = function() return { ok = true } end,
        broadcast = function() end } })
    local st = ad2.ruleUnits[realGun]
    assert(st.arm == "artillery" and st.caliber == nil and st.ammo == nil and st.artillery_state == nil,
        "真源表炮兵缺口径/弹药/展开状态")
    local function drop()
        objects[mover].position = world(hs)
        return ad2:onDrop("Blue", mover, world(hs))
    end
    assert(ad2:declareMove("Blue", { id = "a07", guid = mover, side = "FR" }).ok, "申报移动")
    assert(not drop().ok, "首次落子即触发反应窗口")
    local check = LAB.presentLeaveZoneMorale("Blue", { context_reviewed = true,
        evidence = "fictional isolated daytime unit without additional modifiers", modifiers = {}, dice = 66 })
    assert(check.ok, check.reason)
    assert(labPanelClick("Blue", check.action_id .. "|option:apply", "labBtn1").writeback.ok, "离区士气落账")
    local route = LAB.coords.route(hc, hw, grid)
    assert(route.ok and route.steps <= 3, "虚构补给路线可用")
    local function request()
        return { dice = 11, context_reviewed = true,
            evidence = "fictional ordinary adjacent artillery, no additional shifts",
            additional_dice_shift = 0, decline_others = false,
            shooters = { { guid = realGun, target_facing = "front", supply = { source = "caisson",
                guid = caisson, context_reviewed = true, evidence = "fictional unobstructed supply",
                route = route.route, forbidden_edges = {}, zoi_hexes = {} } } },
            map = titleMap }
    end
    local beforeAmmo, beforeStrength, beforeHex = ad2.ruleUnits[caisson].ammo,
        ad2.ruleUnits[mover].strength, ad2.positions[mover]
    local receiptsBefore = count(p2.ruleReceipts)
    local blocked = LAB.presentOpportunityFire("Red", request())
    assert(not blocked.ok, "缺绑定须阻断机会射击")
    assert(ad2.ruleUnits[caisson].ammo == beforeAmmo, "缺绑定不得扣弹")
    assert(ad2.ruleUnits[mover].strength == beforeStrength, "缺绑定不得造成伤亡")
    assert(ad2.positions[mover] == beforeHex, "缺绑定不得改变落点")
    assert(count(p2.ruleReceipts) == receiptsBefore, "缺绑定不得新增收据")
    assert(blocked.action_id == nil, "缺绑定不得产出行动面板")
    -- 拒绝重放：同一请求再来一次，仍是同样的显式阻断，且状态一律不变。
    local replay = LAB.presentOpportunityFire("Red", request())
    assert(not replay.ok and replay.reason == blocked.reason, "重放须被同样阻断")
    assert(count(p2.ruleReceipts) == receiptsBefore, "重放不得新增收据")
    assert(ad2.ruleUnits[caisson].ammo == beforeAmmo and ad2.ruleUnits[mover].strength == beforeStrength,
        "重放后弹药与兵力不变")
end

print("PASS A07 artillery binding: 133 guns / 46 candidate groups / 1 verified caliber / 3 verified mounted / "
    .. "0 verified caisson, printed bands never leak into caliber, missing binding blocks without spending "
    .. "ammunition or causing casualties, and replay is refused")
