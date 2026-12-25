-- tests/titles/moscowa/scenarios_real2.lua
-- 真实作品数据验收（续）：专规第 10 章巴格拉季昂箭堡、第 11 章大多面堡、第 12 章乌季察、
-- 第 13 章巴克莱接管指挥变体（titles/moscowa/scenarios/fleches.lua、great_redoubt.lua、
-- utitsa.lua、barclay.lua）。
-- 只验「专规原文 → 结构化字段」这一层：回合窗口、CP、初设 OOB、增援波次、重复实体、显式待核项。
-- 第 13 章是自由初设变体，正文无固定单位清单且无每回合 CP，core 判定 missing(cp) 是预期结果。
local init = dofile("titles/moscowa/scenarios/init.lua")
local scenario = dofile("core/an_xxx/engine/scenario.lua")
local area = dofile("titles/moscowa/map/area.lua")

local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end
local function eq(got, want, msg)
    check(got == want, (msg or "断言") .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end

local function load(file, id)
    local asm = init.new({
        files = { [file] = dofile("titles/moscowa/scenarios/" .. file) },
        core = scenario,
    })
    local ids = init.ids(asm)
    eq(#ids, 1, file .. " 单独装配一个剧本")
    eq(ids[1], id, file .. " 的剧本 id")
    return asm, ids[1], init.entry(asm, ids[1]), init.work(asm, ids[1]), init.validate(asm, ids[1])
end

local function auditOob(entry, cfg, chapter)
    local seen = {}
    local n = { RU = 0, FR = 0 }
    for i = 1, #cfg.oob do
        local u = cfg.oob[i]
        check(seen[u.id] == nil, "第 " .. chapter .. " 章 OOB 不得重复登记同一单位：" .. tostring(u.id))
        seen[u.id] = true
        check(u.side == "RU" or u.side == "FR", "第 " .. chapter .. " 章 OOB 只有 RU/FR：" .. tostring(u.side))
        check(u.role ~= nil and u.role ~= "", "第 " .. chapter .. " 章 OOB 每项要有 role")
        n[u.side] = n[u.side] + 1
    end
    return seen, n
end

-- ① 第 10 章巴格拉季昂箭堡
local asm10, id10, entry10, work10, v10 = load("fleches.lua", "moscowa-fleches")
eq(work10.chapter, 10, "chapter 登记为第 10 章")
eq(v10.status, "ok", "第 10 章字段齐备，core 应判 ok（实际 " ..
    table.concat(v10.missing or {}, ",") .. " | " .. table.concat(v10.errors or {}, ",") .. "）")
eq(#v10.errors, 0, "第 10 章字段不应有错：" .. table.concat(v10.errors or {}, ","))
eq(#v10.missing, 0, "第 10 章不应缺项")

local cfg10 = entry10.cfg
eq(cfg10.rounds.from, 1, "第 10 章第一回合")
eq(cfg10.rounds.to, 19, "第 10 章 19 回合")
eq(cfg10.rounds.time, "06:00", "第 10 章 6:00 开始")
eq(cfg10.event_tables.enabled, false, "10.1.1 不用随机事件表")
eq(cfg10.continuation.required, false, "10.0 条文没有续战条件")
eq(#cfg10.cp, 2, "第 10 章 CP 两条恒定值")
eq(cfg10.cp[1].side, "FR", "第 10 章第一条 CP 属法军")
eq(cfg10.cp[1].value, 4, "10.1.1 法军每回合 4 点 CP")
eq(cfg10.cp[2].side, "RU", "第 10 章第二条 CP 属俄军")
eq(cfg10.cp[2].value, 3, "10.1.1 俄军每回合 3 点 CP")
eq(#cfg10.map_overrides, 0, "第 10 章条文无地图差异")

local seen10, n10 = auditOob(entry10, cfg10, 10)
eq(#cfg10.oob, 70, "第 10 章初设 70 个单位")
eq(n10.RU, 43, "第 10 章初设俄军 43")
eq(n10.FR, 27, "第 10 章初设法军 27")

-- 同名两条按上下文定向：10.3 第 2 整合掷弹兵师炮兵块的第 21 轻炮连 = 库内 sub=2CG 那条
local has21 = false
for i = 1, #cfg10.oob do
    if cfg10.oob[i].id == "mos-RU-9064bbb8c017" then has21 = true end
    check(cfg10.oob[i].id ~= "mos-RU-0493562b5d68",
        "10.3 第 2 整合掷弹兵师的第 21 轻炮连不得取增援那条（sub=R）")
end
check(has21, "10.3 第 21 轻炮连必须入表为 mos-RU-9064bbb8c017（sub=2CG）")

-- 10.5 增援：十次「自抽出增援签时」，round 是最早可用回合
eq(#cfg10.reinforcements, 106, "第 10 章增援 106 条（符腾堡三个整合营逐营入表）")
local byRound10 = {}
for i = 1, #cfg10.reinforcements do
    local r = cfg10.reinforcements[i]
    check(r.round >= 2 and r.round <= 19, "第 10 章增援回合应在 2..19：" .. tostring(r.round))
    check(string.sub(r.unit, 1, 7) == "mos-" .. r.side .. "-", "第 10 章增援单位与 side 自洽：" .. tostring(r.unit))
    check(seen10[r.unit] == nil, "第 10 章增援与初设不得重叠：" .. tostring(r.unit))
    byRound10[r.round] = (byRound10[r.round] or 0) + 1
end
eq(byRound10[4], 45, "7:00（第 4 回合）法军 45 个（第 25 师符腾堡三个整合营逐营入表）")
eq(byRound10[6], 2, "7:40（第 6 回合）俄军 2 个")
eq(byRound10[8], 4, "8:20（第 8 回合）俄军 4 个")
eq(byRound10[9], 4, "8:40（第 9 回合）俄军 4 个")
eq(byRound10[10], 8, "9:00（第 10 回合）俄军 8 个")
eq(byRound10[11], 4, "9:20（第 11 回合）俄军 4 个")
eq(byRound10[13], 7, "10:00（第 13 回合）法军 4 + 俄军 3")
eq(byRound10[14], 18, "10:20（第 14 回合）法军 18 个")
eq(byRound10[16], 14, "11:00（第 16 回合）俄军 14 个")

local t10 = table.concat(work10.verify, "\n")
check(string.find(t10, "Kombiniert", 1, true) ~= nil,
    "第 10 章 verify 要说明符腾堡三个整合营按印面营号（1/2 Kombiniert、3 Komb. Lei.）入表")
check(string.find(t10, "19", 1, true) ~= nil, "第 10 章 verify 要覆盖回合数取 19 的理由")

-- ② 第 11 章大多面堡
local asm11, id11, entry11, work11, v11 = load("great_redoubt.lua", "moscowa-great-redoubt")
eq(work11.chapter, 11, "chapter 登记为第 11 章")
eq(v11.status, "ok", "第 11 章字段齐备，core 应判 ok（实际 " ..
    table.concat(v11.missing or {}, ",") .. " | " .. table.concat(v11.errors or {}, ",") .. "）")
eq(#v11.errors, 0, "第 11 章字段不应有错")

local cfg11 = entry11.cfg
eq(cfg11.rounds.to, 20, "第 11 章 20 回合")
eq(cfg11.rounds.time, "09:40", "第 11 章 9:40 开始")
eq(cfg11.event_tables.enabled, false, "11.1.1 不用随机事件表")
eq(#cfg11.cp, 3, "第 11 章 CP 三条（法军分两段 + 俄军）")
eq(cfg11.cp[1].value, 2, "11.1.1 法军第 1 回合 2 点")
eq(cfg11.cp[2].value, 3, "11.1.1 俄军每回合 3 点")
eq(cfg11.cp[3].round, 4, "11.1.1 法军 10:40（第 4 回合）起加 CP")
eq(cfg11.cp[3].value, 3, "11.1.1 法军第 4 回合起 3 点")

local seen11, n11 = auditOob(entry11, cfg11, 11)
eq(#cfg11.oob, 61, "第 11 章初设 61 个单位")
eq(n11.RU, 27, "第 11 章初设俄军 27")
eq(n11.FR, 34, "第 11 章初设法军 34")

eq(#cfg11.reinforcements, 125, "第 11 章增援 125 条（近卫候补步兵团按 1/2 营入表）")
local byRound11, seenR11, dupKey = {}, {}, {}
for i = 1, #cfg11.reinforcements do
    local r = cfg11.reinforcements[i]
    check(seenR11[r.unit] == nil, "第 11 章增援不得重复登记同一单位：" .. tostring(r.unit))
    seenR11[r.unit] = true
    check(seen11[r.unit] == nil, "第 11 章增援与初设不得重叠：" .. tostring(r.unit))
    local key = tostring(r.round) .. "|" .. r.side
    byRound11[key] = (byRound11[key] or 0) + 1
end
eq(byRound11["2|RU"], 6, "10:00（第 2 回合）俄军 6 个")
eq(byRound11["3|RU"], 3, "10:20（第 3 回合）俄军 3 个")
eq(byRound11["5|RU"], 3, "11:00（第 5 回合）俄军 3 个")
eq(byRound11["8|FR"], 26, "12:00（第 8 回合）法军 26 个")
eq(byRound11["8|RU"], 16, "12:00（第 8 回合）俄军 16 个")
eq(byRound11["11|FR"], 15, "13:00（第 11 回合）法军 15 个（意大利王家近卫师，含近卫候补步兵团 1/2 营）")
eq(byRound11["11|RU"], 13, "13:00（第 11 回合）俄军 13 个")
eq(byRound11["14|FR"], 28, "14:00（第 14 回合）法军 28 个")
eq(byRound11["14|RU"], 5, "14:00（第 14 回合）俄军 5 个")
eq(byRound11["16|RU"], 10, "14:40（第 16 回合）俄军 10 个")
-- 11.5 12:00 法军近卫炮兵块：「第 3 近卫师第 1 步炮连（青近）」在库内的名字是「老近卫军第 1 步炮连（青近）」，
-- 裸炮连名兜底会误落到「青年近卫军第 1 步炮连（老近）」，必须按括注指定。
check(seenR11["mos-FR-ec8a4c1e80e6"] == true,
    "12:00 法军应含「老近卫军第 1 步炮连（青近）」（mos-FR-ec8a4c1e80e6）")
check(seenR11["mos-FR-b1e9f60efa28"] == nil,
    "12:00 法军不得误收「青年近卫军第 1 步炮连（老近）」")

local t11 = table.concat(work11.verify, "\n")
check(string.find(t11, "第 2 步炮团第 2 连", 1, true) ~= nil,
    "第 11 章库缺条目必须逐条点名（第 2 步炮团第 2 连）")
check(string.find(t11, "近卫候补步兵团", 1, true) ~= nil,
    "第 11 章库缺条目必须逐条点名（近卫候补步兵团）")
check(string.find(t11, "只收最早一处", 1, true) ~= nil,
    "11.5 原文重复列出同一枚算子时必须登记只收最早一处")
-- 11.5 的 14:00 / 14:40 两个俄军块原文没有「自抽出增援签」字样，verify 必须分述而不是一律写抽签入场。
check(string.find(t11, "原文未写「自抽出增援签」", 1, true) ~= nil,
    "第 11 章 verify 必须分述 14:00/14:40 两块按定时到场")
check(cfg11.special and cfg11.special["moscowa.fixed_battery"] ~= nil,
    "11.3 固定炮兵连规则要进 special")

-- ③ 第 12 章乌季察
local asm12, id12, entry12, work12, v12 = load("utitsa.lua", "moscowa-utitsa")
eq(work12.chapter, 12, "chapter 登记为第 12 章")
eq(v12.status, "ok", "第 12 章字段齐备，core 应判 ok（实际 " ..
    table.concat(v12.missing or {}, ",") .. " | " .. table.concat(v12.errors or {}, ",") .. "）")
eq(#v12.errors, 0, "第 12 章字段不应有错")

local cfg12 = entry12.cfg
eq(cfg12.rounds.to, 25, "第 12 章 25 回合")
eq(cfg12.rounds.time, "09:00", "第 12 章 9:00 开始")
eq(cfg12.event_tables.enabled, false, "12.1.1 不用随机事件表")
eq(#cfg12.cp, 2, "第 12 章 CP 两条恒定值")
eq(cfg12.cp[1].value, 2, "12.1.1 法军每回合 2 点")
eq(cfg12.cp[2].value, 1, "12.1.1 俄军每回合 1 点")

local seen12, n12 = auditOob(entry12, cfg12, 12)
eq(#cfg12.oob, 45, "第 12 章初设 45 个单位")
eq(n12.RU, 29, "第 12 章初设俄军 29")
eq(n12.FR, 16, "第 12 章初设法军 16")

eq(#cfg12.reinforcements, 20, "第 12 章增援 20 条")
local byRound12 = {}
for i = 1, #cfg12.reinforcements do
    local r = cfg12.reinforcements[i]
    check(seen12[r.unit] == nil, "第 12 章增援与初设不得重叠：" .. tostring(r.unit))
    byRound12[r.round] = (byRound12[r.round] or 0) + 1
end
eq(byRound12[5], 7, "10:20（第 5 回合）法军 7 个")
eq(byRound12[7], 6, "11:00（第 7 回合）俄军 6 个")
eq(byRound12[10], 4, "12:00（第 10 回合）法军 4 个")
eq(byRound12[16], 3, "14:00（第 16 回合）俄军 3 个")

local t12 = table.concat(work12.verify, "\n")
check(string.find(t12, "莫斯科民兵", 1, true) ~= nil,
    "第 12 章库缺条目必须逐条点名（莫斯科民兵）")
check(string.find(t12, "12.0", 1, true) ~= nil, "第 12 章初设线语义含混要登记")

-- ④ 第 13 章巴克莱接管指挥（自由初设变体）
local asm13, id13, entry13, work13, v13 = load("barclay.lua", "moscowa-barclay")
eq(work13.chapter, 13, "chapter 登记为第 13 章")
eq(v13.status, "missing", "第 13 章无每回合 CP，core 应报 missing")
eq(#v13.missing, 1, "第 13 章应恰好缺 1 项，实际 " .. tostring(#v13.missing))
eq(v13.missing[1], "cp", "第 13 章缺的是 cp")
eq(#v13.errors, 0, "第 13 章字段不应有错：" .. table.concat(v13.errors or {}, ","))

local cfg13 = entry13.cfg
eq(cfg13.rounds.from, 1, "第 13 章第一回合")
eq(cfg13.rounds.to, 48, "13.0 共 48 回合")
eq(cfg13.rounds.time, "06:00", "第 13 章 6:00 开始")
eq(cfg13.event_tables.enabled, true, "13.2 每个指挥阶段查随机事件表")
eq(cfg13.continuation.required, false, "13.1.1 续战需双方同意，不是强制")
eq(cfg13.continuation.rounds, 48, "13.1.1 续战再 48 回合")
eq(cfg13.cp, nil, "第 13 章条文没有每回合 CP，不得补成默认值")
eq(#cfg13.oob, 0, "13.4/13.5 自由初设，OOB 留空表")
eq(#cfg13.reinforcements, 0, "13.5 南部进场按回合选择，不生成固定增援波次")
eq(#cfg13.map_overrides, 0, "第 13 章条文无地图差异")

local t13 = table.concat(work13.verify, "\n")
check(string.find(t13, "13.4", 1, true) ~= nil, "第 13 章 verify 要点名 13.4 部署线")
check(string.find(t13, "13.5", 1, true) ~= nil, "第 13 章 verify 要点名 13.5 法军部署与南部进场")
check(string.find(t13, "自由初设", 1, true) ~= nil, "第 13 章 verify 要说明自由初设")
check(cfg13.special["moscowa.vp.source"] ~= nil, "13.3 胜利条件引用 9.0 要进 special")
check(cfg13.special["moscowa.reinf.south"] ~= nil, "13.5 南部增援规则要进 special")

-- ⑤ 四个新剧本都要能按 id 通过地图样区层装载（SCENARIO_FILES 映射补齐）
for _, pair in ipairs({ { "moscowa-fleches", "moscowa-fleches" },
                        { "moscowa-great-redoubt", "moscowa-great-redoubt" },
                        { "moscowa-utitsa", "moscowa-utitsa" },
                        { "moscowa-barclay", "moscowa-barclay" } }) do
    local mod = area.scenario(pair[1])
    check(mod ~= nil, "area.scenario 应能装载 " .. pair[1])
    eq(mod.id, pair[2], "area.scenario 装载的 id 与请求一致")
end
check(area.scenario("../secrets") == nil, "area.scenario 仍拒绝非法名字")

print("PASS: 箭堡/大多面堡/乌季察/巴克莱真实剧本配置 " .. tostring(checks)
    .. " assertions (第 10 章 19 回合 OOB 70(俄 43 法 27) 增援 106、第 11 章 20 回合 OOB 61(俄 27 法 34) 增援 125 且跨波次去重、"
    .. "第 12 章 25 回合 OOB 45(俄 29 法 16) 增援 20、第 13 章 48 回合自由初设 core 判 missing(cp), 四章 id 均可经 area.scenario 装载)")