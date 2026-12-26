-- 《莫斯科瓦》**地形语义数据**（作品侧数据，不是通规）。
--
-- 只登记「本作地形代码 → 语义」这一层机械映射：火力防御列（专规 4.29／4.46／E4.2.9／E4.1.6、
-- 表卡 `tables/db/moscowa.fire_defense.json` 的列名）与跳弹终止（专规 4.18／4.18.1）。
-- 代码取值来自 `titles/moscowa/map/hexes.csv` 的 `terrain` 列（结构数据，已入库）；
-- 不含图包原图、扫描件、算子 GUID，也不含任何格号。
--
-- 口径（T21，见 titles/moscowa/map/README.md）：
--   * `stops_ricochet = true`  → 4.18 明文列出的终止跳弹地形；
--   * `stops_ricochet = false` → 不在 4.18 清单内，条文明文只列这些，故**不**终止；
--   * `stop_policy = "undetermined"` → 无法判定（`Water` 格是否即 4.18 的「水库格」在本作地图
--     导出里未区分；水库格已另码 `Reservoir/Mill`，见下），消费方必须报缺，不得当 0；
--   * `fire_defense_column = nil` 且 `column_policy = "undetermined"` → 表卡未给该地形的列，
--     不得推断（表卡自带说明「空白单元格 = 表上未列该组合，不得推断为任何数值」）。
--
-- 待核（写入 spec.md，不影响当前取值可测）：
--   * 4.29 正文说非正面射击「等同平地上的纵队」，同表脚注 3（E4.2.9）说「使用该格原本地形」；
--     本数据取正文口径作默认（`non_front_column`），把脚注口径作为 `non_front_alternate` 保留。
--   * 4.49「特殊建筑」在本作导出里只有 `Church` 一种，是否还有未识别建筑待回核。
return {
    id = "moscowa.terrain_effects",
    version = "title-1",
    note = "作品地形语义映射；数值/列名出处见表卡与专规条号，格号不在本文件内。",
    provenance = {
        ricochet = { "4.18", "4.18.1" },
        fire_defense = { "4.29", "4.46", "6.19", "E4.2.9", "E4.1.6", "15.7.1" },
        table = "moscowa.fire_defense",
    },
    -- 作品表的特殊建筑步兵通用阵型防御行；由通用接入层按本作元数据查表。
    special_building_defense_row = { group = "步兵", formation = "通用阵型" },
    -- 六列表名（与 tables/db/moscowa.fire_defense.json 的 columns 逐字一致）
    columns = {
        open = "平地",
        village = "村庄、农庄、果园、耕地、灌木",
        forest_marsh = "森林、沼泽",
        special_building = "特殊建筑",
        earthwork = "土垒",
        great_redoubt = "大多面堡",
    },
    hexes = {
        Clear = { fire_defense_column = "平地", stops_ricochet = false, rules = "4.18" },
        Village = { fire_defense_column = "村庄、农庄、果园、耕地、灌木", stops_ricochet = false, rules = "4.18" },
        Orchard = { fire_defense_column = "村庄、农庄、果园、耕地、灌木", stops_ricochet = false, rules = "4.18" },
        Cultivated = { fire_defense_column = "村庄、农庄、果园、耕地、灌木", stops_ricochet = false, rules = "4.18" },
        Brush = {
            fire_defense_column = "村庄、农庄、果园、耕地、灌木",
            stops_ricochet = true, rules = "4.18",
            note = "4.18 灌木格；火力防御仍按村庄／灌木列（表卡把灌木并入该列）。",
        },
        Forest = { fire_defense_column = "森林、沼泽", stops_ricochet = true, rules = "4.18" },
        Marsh = { fire_defense_column = "森林、沼泽", stops_ricochet = true, rules = "4.18" },
        Church = {
            fire_defense_column = "特殊建筑",
            stops_ricochet = true, rules = "4.18",
            note = "4.49 特殊建筑；本作 map/hexes.csv 只有 Church 一种特殊建筑代码。",
        },
        Fleche = {
            fire_defense_column = "土垒",
            stops_ricochet = false, rules = "4.18",
            note = "4.19 土垒（箭堡／月牙堡／多面堡等）；土垒不在 4.18 终止清单内。",
        },
        ["Great Redoubt"] = {
            fire_defense_column = "大多面堡",
            stops_ricochet = true, rules = "4.18",
        },
        Water = {
            column_policy = "undetermined",
            stop_policy = "undetermined",
            rules = "4.18",
            note = "本作 map/hexes.csv 的 Water（莫斯科河沿线 64 格）未区分是否含 4.18 的水库格；"
                .. "水库格已另码 Reservoir/Mill（5 格，#166 维护者指定），其余 Water 格报缺。",
        },
        -- 专规 4.7（规则书 p8，2026-12-25 核原文）：「任何单位不能进入水库格。水坝也不可以
        -- 视做跨过溪流、沃伊纳溪和科洛恰河的桥梁。ZOI 不能进入或跨过水库格。」
        -- 4.18（p10）：水库格终止跳弹——跳弹可以跳入该格但不能继续跳弹。
        -- 地图导出把 5 个水库格码为 Reservoir/Mill（006.026/007.079/021.064/025.074/033.101，
        -- #166 收口评论指定为水库格）；代码字面含「水车」，但水车属 4.10 特殊建筑、
        -- 本作导出只有 Church 码，这 5 格按维护者指定取水库口径。
        ["Reservoir/Mill"] = {
            impassable = true,
            zoi_blocked = true,
            stops_ricochet = true,
            column_policy = "undetermined",
            rules = "4.7/4.18",
            note = "4.7 任何单位不能进入、ZOI 不能进入或跨过；4.18 终止跳弹（可跳入不能继续）。"
                .. "格内不可能有单位，火力防御列表卡未给水库格列，报缺不推断。",
        },
    },
    -- 格边语义（4.18.1）：上行斜坡边终止跳弹；下行斜坡边（陡坡／常规斜坡都算）给一格阴影。
    edges = {
        uphill_slope = { stops_ricochet = true, rules = "4.18.1" },
        downhill_slope = { shadow_hex = true, rules = "4.18.1" },
        shadow_note = "跳弹遇到下行斜坡边时，进入的那一格为阴影区：直接穿过、不产生影响。",
    },
    -- 4.29 工事：正面格射击用土垒列；非正面按正文口径视同平地纵队（脚注口径另行保留）。
    earthwork = {
        front_column = "土垒",
        non_front_column = "平地",
        non_front_column_rules = "4.29",
        non_front_alternate = "该格原本地形",
        non_front_alternate_rules = "E4.2.9",
        non_front_formation = "column",
        rules = "4.29",
    },
    -- E4.1.6：自另一个大多面堡格射击时，使用平地上的纵队防御值。
    redoubt_shot = {
        front_alternate = "left",
        flank_alternate = "right",
        from_redoubt_column = "平地",
        from_redoubt_formation = "column",
        from_redoubt_rules = "E4.1.6",
        rules = "E4.1.6",
    },
}
