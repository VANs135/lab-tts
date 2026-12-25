-- tests/titles/moscowa/scenarios_real.lua
-- 真实作品数据验收：专规第 8 章舍瓦尔季诺、第 9 章莫斯科河会战的结构化剧本配置
-- （titles/moscowa/scenarios/schevardino.lua、borodino.lua）。
-- 与 fixtures 版（tests/titles/moscowa/scenarios.lua，全部虚构）分开，避免虚构夹具被真实数据污染。
-- 本用例只验「专规原文 → 结构化字段」这一层：回合窗口、CP、初设 OOB、增援波次、显式待核项。
-- 第 8 章的地图差异（8.1.2 停用桥梁）刻意留空并登记待核，因此 core 判定 missing(map_overrides)；
-- 第 9 章条文没有每回合 CP，因此 core 判定 missing(cp)。两者都是预期结果，不是缺陷。
local init = dofile("titles/moscowa/scenarios/init.lua")
local real = dofile("titles/moscowa/scenarios/schevardino.lua")
local scenario = dofile("core/an_xxx/engine/scenario.lua")

local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end
local function eq(got, want, msg)
    check(got == want, (msg or "断言") .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function has(list, value)
    if type(list) ~= "table" then return false end
    for i = 1, #list do if list[i] == value then return true end end
    return false
end

local assembly = init.new({
    files = { ["schevardino.lua"] = real },
    core = scenario,
})

-- ① 装配与作品字段
local ids = init.ids(assembly)
eq(#ids, 1, "只装配一个真实剧本")
eq(ids[1], "moscowa-schevardino", "剧本身份取专规 8.0 的舍瓦尔季诺")
local entry = init.entry(assembly, ids[1])
check(entry ~= nil, "条目应存在")
eq(init.work(assembly, ids[1]).chapter, 8, "chapter 登记为第 8 章")
eq(entry.cfg.chapter, nil, "chapter 是作品字段，不进 core 配置")
eq(entry.cfg.source, nil, "source 是作品字段，不进 core 配置")
check(type(entry.work.verify) == "table" and #entry.work.verify >= 3, "待核项至少要逐条列出 3 项")

-- ② core 判定：只缺 map_overrides（8.1.2 的格边 ID 待核），其余字段齐备且无错
local v = init.validate(assembly, ids[1])
eq(v.status, "missing", "缺 map_overrides 时应报 missing 而不是 ok")
eq(#v.missing, 1, "应恰好缺 1 项，实际 " .. tostring(#v.missing))
eq(v.missing[1], "map_overrides", "缺项应为 map_overrides")
eq(#v.errors, 0, "除缺项外不应有字段错误，实际 " .. table.concat(v.errors or {}, ","))

local pr = init.pending_review(assembly, ids[1])
check(has(pr.fields, "map_overrides"), "待核清单应含 map_overrides")
local verifyFields = 0
for i = 1, #pr.fields do
    if string.sub(pr.fields[i], 1, 7) == "verify:" then verifyFields = verifyFields + 1 end
end
eq(verifyFields, #entry.work.verify, "待核清单应逐项转写 verify，条数一致")

-- ③ 回合窗口与 CP（8.0 / 8.1.1）
local cfg = assembly.registry[ids[1]]
eq(cfg.rounds.from, 1, "第一回合")
eq(cfg.rounds.to, 30, "8.0 规定共 30 回合")
eq(cfg.rounds.time, "15:00", "8.0 规定下午 3 时开始")
eq(#cfg.cp, 3, "CP 共 3 条：法军 3、俄军 2、俄军晚 8 点后 3")
eq(cfg.cp[1].side, "FR", "法军 CP 在前")
eq(cfg.cp[1].value, 3, "法军每回合 3 CP")
eq(cfg.cp[2].side, "RU", "俄军 CP 在后")
eq(cfg.cp[2].value, 2, "俄军巴格拉季昂抵达前每回合 2 CP")
eq(cfg.cp[3].round, 16, "俄军 CP 升到 3 发生在晚 8 点（第 16 回合）")
eq(cfg.cp[3].value, 3, "俄军晚 8 点后每回合 3 CP")
eq(cfg.event_tables.enabled, false, "8.1.1 明写本剧本不使用随机事件表")
eq(cfg.continuation.required, false, "条文没有续战条件")

-- ④ 初设 OOB：8.3 的俄军 30 个单位，全部为俄军、ID 与 side 自洽、无重复
eq(#cfg.oob, 30, "8.3 俄军初设应为 30 个单位，实际 " .. tostring(#cfg.oob))
local seen = {}
for i = 1, #cfg.oob do
    local u = cfg.oob[i]
    eq(u.side, "RU", "初设只含俄军（第 " .. i .. " 条）")
    check(string.sub(u.id, 1, 7) == "mos-RU-", "初设单位 ID 应为俄军单位：" .. tostring(u.id))
    check(seen[u.id] == nil, "初设 OOB 不得重复登记同一单位：" .. tostring(u.id))
    seen[u.id] = true
    check(u.role == "步兵" or u.role == "骑兵" or u.role == "炮兵", "role 只登记兵种：" .. tostring(u.role))
end

-- ⑤ 增援波次：8.5 的六次法军入场 + 晚 8 点俄军增援
eq(#cfg.reinforcements, 48, "增援条目应为 48 个，实际 " .. tostring(#cfg.reinforcements))
local byRound = {}
local seenR = {}
for i = 1, #cfg.reinforcements do
    local r = cfg.reinforcements[i]
    eq(r.id, cfg.reinforcements[i].id, "增援条目应带自己的 id")
    check(seenR[r.id] == nil, "增援条目 id 不得重复：" .. tostring(r.id))
    seenR[r.id] = true
    byRound[r.round] = (byRound[r.round] or 0) + 1
    if r.side == "FR" then
        check(string.sub(r.unit, 1, 7) == "mos-FR-", "法军增援应引用法军单位：" .. tostring(r.unit))
    else
        check(r.side == "RU", "增援方只能是 FR/RU：" .. tostring(r.side))
        check(string.sub(r.unit, 1, 7) == "mos-RU-", "俄军增援应引用俄军单位：" .. tostring(r.unit))
    end
end
eq(byRound[1], 6, "15:00 波次 6 个单位（孔庞师 4 个步兵团 + 2 个炮连）")
eq(byRound[7], 12, "17:00 波次 12 个单位（弗里昂师 + 克拉辛斯基师）")
eq(byRound[8], 5, "17:20 波次 5 个单位（莫朗师）")
eq(byRound[9], 4, "17:40 波次 4 个单位（吉拉尔丹骑兵）")
eq(byRound[10], 16, "18:00 两个波次合计 16 个单位（布吕耶尔师 + 帕若尔师）")
eq(byRound[16], 5, "20:00 波次 5 个单位（巴格拉季昂增援的 4 个整合掷弹兵营 + 第 3 布格河哥萨克）")
eq(cfg.reinforcements[1].round, 1, "第一条增援即 15:00 波次")
eq(cfg.reinforcements[#cfg.reinforcements].round, 16, "最后一条增援是晚 8 点俄军")

-- ⑥ 待核项不得被补成默认值
for i = 1, #entry.work.verify do
    local field = entry.work.verify[i]
    check(type(field) == "string" and field ~= "", "verify 项必须是非空字符串")
end
eq(cfg.map_overrides, nil, "8.1.2 的桥梁停用没有格边 ID，不得补成空表冒充已核对")

-- ⑦ 第 9 章莫斯科河会战：单独装配一份，避免与第 8 章的条数断言混在一起
local real9 = dofile("titles/moscowa/scenarios/borodino.lua")
local asm9 = init.new({
    files = { ["borodino.lua"] = real9 },
    core = scenario,
})
local ids9 = init.ids(asm9)
eq(#ids9, 1, "第 9 章单独装配一个剧本")
eq(ids9[1], "moscowa-borodino", "剧本身份取专规 9.0 的莫斯科河会战")
local entry9 = init.entry(asm9, ids9[1])
check(entry9 ~= nil, "第 9 章条目应存在")
eq(init.work(asm9, ids9[1]).chapter, 9, "chapter 登记为第 9 章")

-- ⑧ core 判定：第 9 章条文没有每回合 CP，因此只缺 cp；map_overrides 空表是有据的「无覆盖」
local v9 = init.validate(asm9, ids9[1])
eq(v9.status, "missing", "第 9 章未规定 CP，应报 missing")
eq(#v9.missing, 1, "第 9 章应恰好缺 1 项，实际 " .. tostring(#v9.missing))
eq(v9.missing[1], "cp", "缺项应为 cp")
eq(#v9.errors, 0, "第 9 章字段不应有错，实际 " .. table.concat(v9.errors or {}, ","))

local cfg9 = asm9.registry[ids9[1]]
eq(cfg9.rounds.from, 1, "第 9 章第一回合")
eq(cfg9.rounds.to, 48, "9.0 规定共 48 回合")
eq(cfg9.rounds.time, "06:00", "9.0 规定早 6 时开始")
eq(cfg9.event_tables.enabled, true, "9.1 每回合指挥阶段双方各掷两颗骰子查各自事件表")
eq(cfg9.continuation.required, false, "9.1.1 续战需双方同意，不是强制")
eq(cfg9.continuation.rounds, 48, "9.1.1 续战 9 月 8 日再打 48 回合")
eq(type(cfg9.map_overrides), "table", "第 9 章无地图差异，空表表示无覆盖")
eq(#cfg9.map_overrides, 0, "第 9 章 map_overrides 应为空")

local specialKeys = 0
for k, val in pairs(cfg9.special or {}) do
    specialKeys = specialKeys + 1
    check(type(k) == "string" and type(val) == "string", "special 的键与值都必须是字符串：" .. tostring(k))
end
eq(specialKeys, 7, "special 登记 7 条：指挥掷骰 1 条、续战 4 条细则、VP 表、VP 地点")

-- ⑨ 初设 OOB：9.3 俄军 + 9.4 法军
local ru9, fr9 = 0, 0
local seen9 = {}
for i = 1, #cfg9.oob do
    local u = cfg9.oob[i]
    check(seen9[u.id] == nil, "第 9 章 OOB 不得重复登记同一单位：" .. tostring(u.id))
    seen9[u.id] = true
    if u.side == "RU" then
        ru9 = ru9 + 1
        check(string.sub(u.id, 1, 7) == "mos-RU-", "俄军侧应引用俄军单位：" .. tostring(u.id))
    else
        eq(u.side, "FR", "第 9 章 OOB 只有 FR/RU 两方：" .. tostring(u.side))
        fr9 = fr9 + 1
        check(string.sub(u.id, 1, 7) == "mos-FR-", "法军侧应引用法军单位：" .. tostring(u.id))
    end
    check(u.role == "步兵" or u.role == "骑兵" or u.role == "炮兵", "role 只登记兵种：" .. tostring(u.role))
end
eq(ru9, 211, "9.3 俄军部署认出 211 个单位，实际 " .. tostring(ru9))
eq(fr9, 220, "9.4 法军部署认出 220 个单位（符腾堡三个整合营、近卫候补步兵团 1/2 营均已入表），实际 " .. tostring(fr9))
eq(#cfg9.oob, 431, "第 9 章初设合计 431 个单位")

-- ⑩ 增援：9.5 三次法军（第 5 军波兰部队）自旧斯摩棱斯克大道进场
eq(#cfg9.reinforcements, 16, "9.5 增援共 16 条，实际 " .. tostring(#cfg9.reinforcements))
local r9 = {}
for i = 1, #cfg9.reinforcements do
    local r = cfg9.reinforcements[i]
    r9[r.round] = (r9[r.round] or 0) + 1
    eq(r.side, "FR", "9.5 增援全部是法军")
    check(string.sub(r.unit, 1, 7) == "mos-FR-", "法军增援应引用法军单位：" .. tostring(r.unit))
end
eq(r9[7], 4, "8:00（第 7 回合）波次 4 个单位（第 5 军骑兵）")
eq(r9[8], 5, "8:20（第 8 回合）波次 5 个单位（第 16 师）")
eq(r9[9], 7, "8:40（第 9 回合）波次 7 个单位（第 5 军预备炮兵 2 + 第 18 师 5）")

-- 9.5「波兰第 14 骑炮连」按图包实物（背面 14/Pol. AaP 步炮、mp5）入表，不得因库名「重炮连」被跳过
do
    local found = false
    for i = 1, #cfg9.reinforcements do
        local r = cfg9.reinforcements[i]
        if r.unit == "mos-FR-19a7b79e10f3" then
            found = true
            eq(r.round, 9, "波兰第 14 炮连属 8:40（第 9 回合）增援")
        end
    end
    check(found, "9.5「波兰第 14 骑炮连」必须入表（图包实物为步炮 AaP、mp5）")
end

-- ⑪ 第 9 章的待核项同样不得被补成默认值
check(type(entry9.work.verify) == "table" and #entry9.work.verify >= 4, "第 9 章待核项至少 4 条")
for i = 1, #entry9.work.verify do
    local field = entry9.work.verify[i]
    check(type(field) == "string" and field ~= "", "第 9 章 verify 项必须是非空字符串")
end
eq(cfg9.cp, nil, "第 9 章条文没有每回合 CP，不得补成默认值")

-- ⑫ 续战硬数值与库缺条目必须在待核清单里点名，不能只留在 special 字符串里
local verifyText = table.concat(entry9.work.verify, "\n")
check(string.find(verifyText, "9.1.1.2", 1, true) ~= nil,
    "9.1.1.2 的续战移动力削减（步兵 -1、骑兵炮兵 -2）必须登记为待核")
check(string.find(verifyText, "波兰第 14", 1, true) ~= nil,
    "9.5「波兰第 14 骑炮连」与库内「波兰第 14 重炮连」的团种差异必须登记")
check(string.find(verifyText, "第 2 步炮团第 2 连", 1, true) ~= nil,
    "库内没有的单位必须逐条点名，不得只写「将领与编制未入表」")

print("PASS: 舍瓦尔季诺 + 莫斯科河会战真实剧本配置 " .. tostring(checks)
    .. " assertions (第 8 章 8.0–8.5 → rounds/CP/事件开关/OOB 30/增援 48 波次分布, "
    .. "第 9 章 9.0–9.5 → rounds 48/事件表开/续战 48/OOB 431(俄 211 法 220)/增援 16(7-8-9), "
    .. "core 判定第 8 章 missing(map_overrides)、第 9 章 missing(cp) 均为预期, 待核项显式且不补默认值)")