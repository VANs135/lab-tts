-- 《莫斯科瓦》火力防御查表**键映射数据**（作品侧数据）。
--
-- 专规 4.29／4.46／6.19 与表卡 `tables/db/moscowa.fire_defense.json` 的列名／行标签 → 通规
-- `shooting.fireDefense` 的调用方键。这里只放**标签到键**的机械映射（不含数值、不含格号），
-- 数值一律来自已入库的表 JSON，经 titles/moscowa/tables/db.lua 原地解析。
--
-- 行键形状（通规 15.2 契约）：
--   `兵种…|阵型`                —— 表卡上有阵型行的组合；
--   `兵种…|阵型|row_suffix`     —— 表卡按状态／装备状态／混编单独列行时，作品侧用第三段寻址，
--                                 阵型段用 carrier_formation 作载体（通规不解释第三段含义）。
--
-- 待核（写入 spec.md）：表卡脚注 5（方阵兵力 > 9 时防御降为 4）由通规
-- `shooting.denseDefense` 按 15.7.1.3 处理，本映射不重复登记。
return {
    id = "moscowa.fire_defense_keys",
    version = "title-1",
    table = "moscowa.fire_defense",
    provenance = { rules = { "15.2", "15.7.1", "4.29", "4.46", "6.19", "E4.2.9", "E4.1.6" } },
    -- 表卡「兵种」分组标签 ↔ 通规 personnel 键
    personnel = { ["步兵"] = "infantry", ["骑兵"] = "cavalry", ["炮兵"] = "artillery" },
    group_of_kind = { infantry = "步兵", cavalry = "骑兵", artillery = "炮兵" },
    -- 表卡「阵型」行标签 → 通规 formation 键
    formation = {
        ["纵队"] = "column",
        ["横队"] = "line",
        ["方阵"] = "square",
        ["散兵状态"] = "skirmish",
        ["通用阵型"] = "general",
    },
    -- 表卡按状态／装备状态／混编单独列的行 → 调用方行键第三段
    suffix = {
        ["牵引状态"] = "limbered",
        ["架设状态"] = "deployed",
        ["伴随步兵"] = "accompanying_infantry",
        ["混乱"] = "disorder",
        ["大混乱PGD"] = "pgd",
    },
    -- 状态行的载体阵型：通规契约要求 formation 合法；真正的行由 row_suffix 表达。
    carrier_formation = "general",
    -- 通规 spec.state 词（与 morale.lua 同词）→ 行键第三段
    state_suffix = { disorder = "disorder", pgd = "pgd" },
    -- 炮兵装备状态 → 行键第三段（表卡炮兵只按此二态列行）
    artillery_state_suffix = { limbered = "limbered", deployed = "deployed" },
    -- 大多面堡斜杠二选一（脚注 4）：正面用左，侧面／同时正面+侧面用右
    facing_alternates = { front = "left", flank = "right", rear = "right" },
    -- 步炮同格（15.7.1 第 4 项、脚注 7）：用炮兵伴随步兵行
    mixed_personnel_suffix = { infantry = true, artillery = true,
        suffix = "accompanying_infantry", rules = "15.7.1" },
    -- 混编行的**行键兵种段**：通规 fireDefense 的规范顺序是 infantry／cavalry／artillery／caisson
    -- （见 core/an_xxx/rules/shooting.lua 的行键拼接），本作照此登记，避免调用方顺序改变结果。
    mixed_kinds_for_suffix = { accompanying_infantry = { "infantry", "artillery" } },
    -- 30 年规则可选项：6.19 骑兵散兵状态行只在开启时可用
    optional = { cavalry_skirmish = "6.19" },
}
