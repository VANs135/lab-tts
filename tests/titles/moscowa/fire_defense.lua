-- 专规 4.29／4.46／6.19：火力防御查表的**键注入**端到端用例。
-- 表卡数据全部自造（列名／行标签沿用已入库的词表，数值是合成值，不是真实表卡数值），
-- 通规侧用真实的 core/an_xxx/rules/shooting.lua::fireDefense 接线验证。
local db = dofile("titles/moscowa/tables/db.lua")
local terrainData = dofile("titles/moscowa/tables/terrain.lua")
local keyData = dofile("titles/moscowa/tables/fire_defense_keys.lua")
local fire = dofile("core/an_xxx/engine/fire.lua")
local shooting = dofile("core/an_xxx/rules/shooting.lua")({ fire = fire })
local build = dofile("titles/moscowa/rules/fire_defense.lua")

local OPEN = terrainData.columns.open
local BUSH = terrainData.columns.village
local WOOD = terrainData.columns.forest_marsh
local BUILDING = terrainData.columns.special_building
local EARTHWORK = terrainData.columns.earthwork
local REDOUBT = terrainData.columns.great_redoubt

local function eq(got, want, msg)
    assert(got == want, (msg or "断言") .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function yes(value, msg) assert(value, (msg or "断言")) end

-- 合成表卡：列名与已入库表一致；数值为合成值（平地=9 等仅用于断言接线，非表卡数值）。
local function syntheticTable()
    return {
        id = "synth.fire_defense",
        kind = "matrix",
        status = "synthetic",
        columns = { OPEN, BUSH, WOOD, BUILDING, EARTHWORK, REDOUBT },
        rows = {
            { group = "步兵", formation = "横队", cells = {
                [OPEN] = 9, [BUSH] = 9, [WOOD] = 8, [BUILDING] = 8,
                [EARTHWORK] = 6, [REDOUBT] = "8/4" } },
            { group = "步兵", formation = "纵队", cells = {
                [OPEN] = 6, [BUSH] = 6, [WOOD] = 5, [BUILDING] = 5, [EARTHWORK] = 6 } },
            { group = "骑兵", formation = "散兵状态", cells = { [OPEN] = 7 } },
            { group = "炮兵", formation = "牵引状态", cells = { [OPEN] = 5, [REDOUBT] = "6/3" } },
            { group = "炮兵", formation = "架设状态", cells = { [OPEN] = 6 } },
            { group = "炮兵", formation = "伴随步兵", cells = { [OPEN] = 6 } },
            { group = "步兵", formation = "混乱", cells = { [OPEN] = 4, [REDOUBT] = "4/2" } },
            { group = "步兵", formation = "大混乱PGD", cells = { [OPEN] = 2 } },
            -- 以下四行故意造成「映射不了」，用于验证逐项报缺而不是静默丢弃
            { group = "水兵", formation = "横队", cells = { [OPEN] = 5 } },
            { group = "步兵", formation = "乌龟阵", cells = { [OPEN] = 5 } },
            { group = "骑兵", formation = "横队", cells = { ["天空"] = 5 } },
            { group = "步兵", formation = "方阵", cells = { [OPEN] = "—" } },
        },
        footnotes = { ["3"] = "合成脚注", ["4"] = "合成脚注" },
    }
end

local fireDefense = build({ db = db, terrain = terrainData, keys = keyData,
    fire_defense = shooting.fireDefense })

-- 计入调用次数：用于证明「映射失败/缺表」时**不**代通规下结论
local coreCalls = 0
local spied = build({ db = db, terrain = terrainData, keys = keyData,
    fire_defense = function(lookup, spec) coreCalls = coreCalls + 1; return shooting.fireDefense(lookup, spec) end })

-- ⓪ 注入契约
yes(not pcall(function() return build({ terrain = terrainData, keys = keyData,
    fire_defense = shooting.fireDefense }) end), "缺加载器必须报错")
yes(not pcall(function() return build({ db = db, keys = keyData,
    fire_defense = shooting.fireDefense }) end), "缺地形语义数据必须报错")
yes(not pcall(function() return build({ db = db, terrain = terrainData,
    keys = keyData }) end), "缺通规查表函数必须报错")

-- ① 表卡 → 通规 lookup：行标签／列名换成调用方键，斜杠二选一按朝向分格
local lookup = fireDefense.lookup({ table = syntheticTable() })
eq(lookup.status, "ok", "合成表应能映射出行")
eq(lookup.id, "synth.fire_defense", "表 id 原样带出，便于回溯源")
eq(lookup.version, "synthetic", "校读状态原样带出")
yes(lookup.rows["infantry|line"] ~= nil, "步兵横队行")
eq(lookup.rows["infantry|line"].cells["Clear|front"].defense, 9, "平地列 + 正面")
eq(lookup.rows["infantry|line"].cells["Clear|flank"].defense, 9, "单值格四个朝向都给同一个值")
eq(lookup.rows["infantry|line"].cells["Village|rear"].defense, 9, "村庄／灌木列")
eq(lookup.rows["infantry|line"].cells["Forest|front"].defense, 8, "森林／沼泽列")
eq(lookup.rows["infantry|line"].cells["Church|front"].defense, 8, "特殊建筑列")
eq(lookup.rows["infantry|line"].cells["Fleche|front"].defense, 6, "土垒列")
eq(lookup.rows["infantry|line"].cells["Great Redoubt|front"].defense, 8, "大多面堡：正面取左值")
eq(lookup.rows["infantry|line"].cells["Great Redoubt|flank"].defense, 4, "大多面堡：侧面取右值")
eq(lookup.rows["infantry|line"].cells["Great Redoubt|rear"].defense, 4, "大多面堡：后方同右值")
eq(lookup.rows["infantry|line"].cells["Great Redoubt|front"].raw, "8/4", "原始串带出便于回核")
yes(lookup.rows["cavalry|skirmish"] ~= nil, "6.19 骑兵散兵状态行（表卡上它属阵型行）")
yes(lookup.rows["artillery|general|limbered"] ~= nil, "炮兵牵引状态行 → row_suffix")
yes(lookup.rows["artillery|general|deployed"] ~= nil, "炮兵架设状态行 → row_suffix")
yes(lookup.rows["infantry+artillery|general|accompanying_infantry"] ~= nil,
    "步炮同格行按通规规范兵种顺序登记")
yes(lookup.rows["infantry|general|disorder"] ~= nil, "混乱行 → row_suffix")
yes(lookup.rows["infantry|general|pgd"] ~= nil, "大混乱PGD 行 → row_suffix")
eq(lookup.rows["infantry|line"].source.group, "步兵", "行来源原样保留")

-- 映射不了的逐项列出（不得静默丢弃）
local reasons = {}
for _, item in ipairs(lookup.unmapped) do reasons[item.reason] = (reasons[item.reason] or 0) + 1 end
eq(reasons.unmapped_group_label, 1, "未登记的分组标签报出")
eq(reasons.unmapped_formation_label, 1, "未登记的阵型标签报出")
eq(reasons.column_not_mapped_to_a_terrain_code, 1, "列名没有对应地形代码时报出")
eq(reasons.cell_value_value_missing, 1, "空白／横杠取值报缺（不当 0）")
local found_column
for _, item in ipairs(lookup.unmapped) do
    if item.reason == "column_not_mapped_to_a_terrain_code" then found_column = item.column end
end
eq(found_column, "天空", "未映射的列名带出")
-- 未映射的行/列不得混进可查的行里
yes(lookup.rows["infantry|square"] == nil, "取值缺的行不得进 lookup")
yes(lookup.rows["cavalry|line"] == nil, "列名未映射的行不得进 lookup")

-- 缺表：一律报缺，不默认 0
local no_table = fireDefense.lookup({ id = "no_such_table_zzz" })
eq(no_table.status, "missing", "读不到表必须报缺")
yes(no_table.reason == "no_file_reader" or no_table.reason == "file_not_readable")
eq(fireDefense.lookup({ text = "{bad" }).reason, "json_parse_error")
eq(fireDefense.lookup({ table = { id = "synth.empty" } }).reason, "table_rows_missing")
eq(fireDefense.lookup({}).status, "missing", "没给表源 → 报缺")

-- ② 键映射：地形／朝向／兵种／状态
local flatLine = fireDefense.keys({ terrain = "Clear", personnel = { "infantry" },
    formation = "line", facing = "front" })
eq(flatLine.status, "ok")
eq(flatLine.terrain, "Clear")
eq(flatLine.row_suffix, nil, "普通阵型行不带第三段")
eq(flatLine.row_key, "infantry|line")
eq(flatLine.core_spec.formation, "line")
eq(flatLine.column, OPEN)

-- 4.29 工事：正面用土垒列；非正面按正文口径＝平地 + 纵队（脚注口径另行报出）
local earthworkFront = fireDefense.keys({ terrain = "Fleche", personnel = { "infantry" },
    formation = "line", facing = "front" })
eq(earthworkFront.status, "ok")
eq(earthworkFront.terrain, "Fleche", "正面仍查土垒列")
eq(earthworkFront.formation, "line")
yes(earthworkFront.rules[1] == "4.29")
local earthworkFlank = fireDefense.keys({ terrain = "Fleche", personnel = { "infantry" },
    formation = "line", facing = "flank" })
eq(earthworkFlank.status, "ok")
eq(earthworkFlank.terrain, "Clear", "非正面 → 平地列")
eq(earthworkFlank.formation, "column", "非正面 → 纵队阵型")
eq(earthworkFlank.alternate_terrain, "Fleche", "脚注 3 口径作为备选一并报出")
eq(earthworkFlank.alternate_rules, "E4.2.9")
local earthworkRear = fireDefense.keys({ terrain = "Fleche", personnel = { "infantry" },
    formation = "line", facing = "rear" })
eq(earthworkRear.status, "ok")
eq(earthworkRear.terrain, "Clear", "后方格同样属非正面")

-- 4.46 斜坡格：用该格「其他地形」
local slope = fireDefense.keys({ hex = { terrain = "Clear", slope = true, other_terrain = "Forest" },
    personnel = { "infantry" }, formation = "line", facing = "front" })
eq(slope.status, "ok")
eq(slope.terrain, "Forest", "斜坡格取其他地形")
yes(slope.rules[1] == "4.46")
eq(fireDefense.keys({ hex = { terrain = "Clear", slope = true }, personnel = { "infantry" },
    formation = "line", facing = "front" }).reason, "slope_hex_other_terrain_missing",
    "斜坡格缺「其他地形」→ 报缺，不得当作平地")

-- 大多面堡斜杠二选一 + E4.1.6
local redoubtFront = fireDefense.keys({ terrain = "Great Redoubt", personnel = { "infantry" },
    formation = "line", facing = "front" })
eq(redoubtFront.status, "ok")
eq(redoubtFront.terrain, "Great Redoubt")
eq(redoubtFront.facing, "front", "朝向交由格键选择左值")
local fromRedoubt = fireDefense.keys({ terrain = "Great Redoubt", personnel = { "infantry" },
    formation = "line", facing = "front", from_hex_terrain = "Great Redoubt" })
eq(fromRedoubt.terrain, "Clear", "E4.1.6：自另一个大多面堡格射击用平地列")
eq(fromRedoubt.formation, "column")
yes(fromRedoubt.rules[1] == "E4.1.6")

-- 6.19：骑兵散兵状态行只在 30 年规则（可选项）开启时可用
local cavalrySkirmish = fireDefense.keys({ terrain = "Clear", personnel = { "cavalry" },
    formation = "skirmish", facing = "front" })
eq(cavalrySkirmish.status, "none", "可选项未开启 → 不给结论")
eq(cavalrySkirmish.reason, "optional_rule_not_enabled")
eq(cavalrySkirmish.rules[1], "6.19")
eq(fireDefense.keys({ terrain = "Clear", personnel = { "cavalry" }, formation = "skirmish",
    facing = "front", optional = { cavalry_skirmish = true } }).row_key, "cavalry|skirmish",
    "显式开启后可查")
local optionalByDefault = build({ db = db, terrain = terrainData, keys = keyData,
    fire_defense = shooting.fireDefense, optional = { cavalry_skirmish = true } })
eq(optionalByDefault.keys({ terrain = "Clear", personnel = { "cavalry" }, formation = "skirmish",
    facing = "front" }).status, "ok", "作品级默认开启时可直接查")

-- 状态行与装备状态行（本作约定：carrier_formation + row_suffix）
local disorder = fireDefense.keys({ terrain = "Clear", personnel = { "infantry" },
    formation = "line", facing = "front", state = "disorder" })
eq(disorder.status, "ok")
eq(disorder.row_suffix, "disorder")
eq(disorder.formation, "general", "载体阵型")
eq(disorder.row_key, "infantry|general|disorder")
eq(disorder.ignored_inputs[1], "formation", "状态行时阵型输入被显式忽略并报出")
local limbered = fireDefense.keys({ terrain = "Clear", personnel = { "artillery" },
    artillery_state = "limbered", facing = "front" })
eq(limbered.row_suffix, "limbered")
eq(limbered.row_key, "artillery|general|limbered")
eq(fireDefense.keys({ terrain = "Clear", personnel = { "infantry" },
    artillery_state = "limbered", facing = "front" }).reason,
    "artillery_state_requires_artillery_personnel")
eq(fireDefense.keys({ terrain = "Clear", personnel = { "artillery" },
    artillery_state = "一炮未发", facing = "front" }).reason, "unknown_artillery_state")

-- 步炮同格（15.7.1 第 4 项／脚注 7）
local mixed = fireDefense.keys({ terrain = "Clear", personnel = { "infantry", "artillery" },
    formation = "line", facing = "front" })
eq(mixed.status, "ok")
eq(mixed.row_suffix, "accompanying_infantry")
eq(mixed.row_key, "infantry+artillery|general|accompanying_infantry")
eq(fireDefense.keys({ terrain = "Clear", personnel = { "infantry", "cavalry" },
    formation = "line", facing = "front" }).reason, "personnel_combination_not_in_table")

-- 缺料一律报缺（T21）
eq(fireDefense.keys({ terrain = "Clear", personnel = { "infantry" }, facing = "front" }).reason,
    "formation_missing")
eq(fireDefense.keys({ terrain = "Clear", personnel = { "infantry" }, formation = "line" }).reason,
    "facing_missing")
eq(fireDefense.keys({ personnel = { "infantry" }, formation = "line", facing = "front" }).reason,
    "terrain_missing")
eq(fireDefense.keys({ terrain = "Ravine", personnel = { "infantry" }, formation = "line",
    facing = "front" }).reason, "terrain_code_unmapped")
eq(fireDefense.keys({ terrain = "Water", personnel = { "infantry" }, formation = "line",
    facing = "front" }).reason, "terrain_column_undetermined",
    "本作导出未区分水库，表卡也没给列 → 报缺，不得推断")
eq(fireDefense.keys({ terrain = "Clear", personnel = {}, formation = "line",
    facing = "front" }).reason, "personnel_missing")
eq(fireDefense.keys({ terrain = "Clear", personnel = { "caisson" }, formation = "line",
    facing = "front" }).reason, "no_row_for_personnel_caisson")
eq(fireDefense.keys({ terrain = "Clear", personnel = { "infantry" }, formation = "line",
    facing = "front", state = "睡著" }).reason, "unknown_state")
eq(fireDefense.keys("x").status, "invalid")

-- ③ 端到端：键 → 通规 fireDefense
local flat = fireDefense.defense({ table = syntheticTable(), terrain = "Clear",
    personnel = { "infantry" }, formation = "line", facing = "front" })
eq(flat.status, "ok")
eq(flat.defense, 9)
eq(flat.cell_key, "Clear|front")
eq(flat.trace.row_key, "infantry|line", "通规侧行键")

coreCalls = 0
local earthRun = spied.defense({ table = syntheticTable(), terrain = "Fleche",
    personnel = { "infantry" }, formation = "line", facing = "flank" })
eq(earthRun.status, "ok")
eq(earthRun.defense, 6, "4.29 非正面 → 平地列 × 纵队阵型")
eq(earthRun.cell_key, "Clear|flank")
eq(earthRun.mapped.formation, "column")
eq(coreCalls, 1, "映射成功时才调通规")

coreCalls = 0
local redoubtRun = spied.defense({ table = syntheticTable(), terrain = "Great Redoubt",
    personnel = { "infantry" }, formation = "line", facing = "flank" })
eq(redoubtRun.status, "ok")
eq(redoubtRun.defense, 4, "大多面堡侧面取右值")

coreCalls = 0
local disorderRun = spied.defense({ table = syntheticTable(), terrain = "Clear",
    personnel = { "infantry" }, formation = "line", facing = "front", state = "disorder" })
eq(disorderRun.status, "ok")
eq(disorderRun.defense, 4, "混乱行")
eq(disorderRun.cell_key, "Clear|front")
eq(coreCalls, 1)

-- 缺表／缺料时不得调通规、不得给数值
coreCalls = 0
local missingTable = spied.defense({ id = "no_such_table_zzz", terrain = "Clear",
    personnel = { "infantry" }, formation = "line", facing = "front" })
eq(missingTable.status, "missing")
eq(missingTable.defense, nil, "缺表不得给出任何防御值")
eq(coreCalls, 0, "缺表时不得调通规")

coreCalls = 0
local gated = spied.defense({ table = syntheticTable(), terrain = "Clear",
    personnel = { "cavalry" }, formation = "skirmish", facing = "front" })
eq(gated.status, "none")
eq(gated.defense, nil)
eq(coreCalls, 0, "可选项未开启时不得调通规")

coreCalls = 0
local unmappedCell = spied.defense({ table = syntheticTable(), terrain = "Ravine",
    personnel = { "infantry" }, formation = "line", facing = "front" })
eq(unmappedCell.status, "missing")
eq(coreCalls, 0)

coreCalls = 0
local rowAbsent = spied.defense({ table = syntheticTable(), terrain = "Clear",
    personnel = { "infantry" }, formation = "square", facing = "front" })
eq(rowAbsent.status, "missing")
eq(rowAbsent.trace.row_key, "infantry|square")
eq(rowAbsent.reason, "fire_defense_row_missing", "表上取值缺的行不得给 0")
eq(coreCalls, 1, "键合法时由通规判定缺行（缺什么报什么）")

-- 缺格（表上没列该组合）也不得推断
coreCalls = 0
local cellAbsent = spied.defense({ table = syntheticTable(), terrain = "Great Redoubt",
    personnel = { "infantry" }, formation = "column", facing = "front" })
eq(cellAbsent.status, "missing", "合成表上「大多面堡 + 纵队」是空白单元格 → 报缺，不得当 0")
yes(cellAbsent.cell_key == "Great Redoubt|front", "缺格时通规把格键放在字段里报出")
eq(cellAbsent.reason, "fire_defense_cell_missing")
eq(cellAbsent.defense, nil)
eq(coreCalls, 1)

-- 通规对 row_suffix 的校读：非空字符串
eq(fireDefense.defense({ table = syntheticTable(), terrain = "Clear",
    personnel = { "infantry" }, formation = "line", facing = "front", state = "disorder" }).status,
    "ok")

print("OK: moscowa fire defense -- 4.29/4.46/6.19 键注入：工事正/非正面、斜坡格其他地形、"
    .. "大多面堡斜杠与自另一堡格射击、骑兵散兵可选项、状态行 row_suffix、缺表/缺列/缺格/缺行一律报缺不当零")
