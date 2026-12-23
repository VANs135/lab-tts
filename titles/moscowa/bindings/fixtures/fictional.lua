-- 测试夹具：全部为单位与 GUID 均为虚构值，不得替换为真实存档数据。
-- 唯一用途是覆盖 T19（表示与统计）与 T20（待决状态恢复）两类行为。
return {
    units = {
        -- 团级 + 三个营级替代 + 一枚备件：完整的团营转换样本。
        {
            id = "tst-FR-101",
            side = "FR",
            kind = "步兵",
            strength = 12,
            battalions = { 4, 4, 4 },
            copies = 1,
        },
        -- 两个营的骑兵团，用于验证份额不等时的守恒。
        {
            id = "tst-RU-201",
            side = "RU",
            kind = "骑兵",
            strength = 9,
            battalions = { 2, 7 },
            copies = 1,
        },
        -- 无营级替代：只能整团使用。
        {
            id = "tst-RU-202",
            side = "RU",
            kind = "炮兵",
            strength = 4,
            battalions = {},
            copies = 1,
        },
    },
    binds = {
        { guid = "tst-guid-01", instance = "tst-FR-101/regiment" },
        { guid = "tst-guid-02", instance = "tst-FR-101/copy-1" },
        { guid = "tst-guid-03", instance = "tst-FR-101/battalion-1" },
        { guid = "tst-guid-04", instance = "tst-FR-101/battalion-2" },
        { guid = "tst-guid-05", instance = "tst-FR-101/battalion-3" },
        { guid = "tst-guid-06", instance = "tst-RU-201/regiment" },
        { guid = "tst-guid-07", instance = "tst-RU-201/copy-1" },
    },
    reactions = {
        {
            id = "tst-act-01",
            step = "declare-reaction",
            side = "RU",
            options = { "resist", "retreat" },
            markers = {
                { id = "pgd", present = true, guid = "tst-marker-01" },
                { id = "ammo", present = true, guid = "tst-marker-02" },
            },
        },
    },
}
