-- 专规参数夹具（**虚构最小数据**）：只给 tests/titles/moscowa/assault.lua 注入用。
-- 结构是「条件 → 修正值」的纯参数表，不含格号、单位 ID、作品对象；通规不认识本文件。
-- 数值取自条文正文（专规 4.31 −3、4.47 −6/+6、4.48 −3），不是表卡抄录：
-- 生产值应来自 tables/db/moscowa.roll_to_stand_mods.json（status = transcribed_needs_proofread，
-- 含脚注「该修正取代通规中关于自高处发起突击的修正」）与
-- tables/db/anxxx.roll_to_stand_vs_assault_en.json（通规一般表）。
-- JSON → Lua 注入形状的加载器属待办；本夹具不得替换为真实表值。
return {
    id = "fixture-moscowa-assault-mods",
    version = "fixture-1",
    note = "自造最小参数表；仅覆盖 4.31/4.47/4.48 用到的条件。",
    approach = {
        infantry = {
            steep = { value = -6, rules = "4.47" },
            gentle = { value = -3, rules = "4.48" },
            earthwork_front = { value = -3, rules = "4.31" },
        },
        -- 骑兵/炮兵在本作没有对应的接近修正；表里显式留空，避免调用方猜成 0。
        cavalry = {},
        artillery = {},
    },
    resistance = {
        all_steep_uphill = {
            value = 6,
            rules = "4.47",
            replaces = {
                "general_higher_ground_defender",
                "general_higher_ground_attacker",
            },
        },
    },
    cavalry = {
        charge_across_steep = false,
        melee_across_steep = false,
        pursue_across_steep = false,
        rules = "4.47",
    },
    provenance = {
        title = "moscowa.roll_to_stand_mods",
        general = "anxxx.roll_to_stand_vs_assault_en",
        status = "fixture",
        clauses = { "4.31", "4.47", "4.48" },
    },
}
