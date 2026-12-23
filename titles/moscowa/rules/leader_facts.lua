-- 莫斯科瓦将领事实（18.5 炮兵将领合射 / 18.5.1 骰点修正）。
-- 由 tools/export_moscowa_leaders.py 从 titles/moscowa/units/units.csv 生成，请勿手改。
-- artillery_bonus：印面 artilleryMod 原值，仅转录；“-”是“无该修正”，不写该字段而不是记 0。
-- special_artillery：专规 5.3.8（法）/ 5.4.11（俄）“炮兵军官”名单，用于 18.5 第 3 项。
local M = {}

M.SOURCE = "titles/moscowa/units/units.csv"
M.SPECIAL_RULE = "5.3.8 / 5.4.11"

M.leaders = {
    ["mos-FR-2423b2d99cb3"] = { side = "FR", name = "德鲁奥", artillery_bonus = 4, special_artillery = true },
    ["mos-FR-26d5a0d7a5db"] = { side = "FR", name = "贝尔特泽纳【旅级将军】", artillery_bonus = 1 },
    ["mos-FR-2a89e3031761"] = { side = "FR", name = "福歇", artillery_bonus = 2 },
    ["mos-FR-2f6d3a4857e4"] = { side = "FR", name = "居约【师级将军】", artillery_bonus = 1 },
    ["mos-FR-31df31e279df"] = { side = "FR", name = "热拉尔【师级将军】", artillery_bonus = 1 },
    ["mos-FR-377ff02815d0"] = { side = "FR", name = "勒菲弗【帝国元帅】", artillery_bonus = 1 },
    ["mos-FR-49c470a813f7"] = { side = "FR", name = "莫朗【师级将军】", artillery_bonus = 3 },
    ["mos-FR-4ddc9b5280c7"] = { side = "FR", name = "达武【帝国元帅】", artillery_bonus = 6 },
    ["mos-FR-51ab7f7f1656"] = { side = "FR", name = "拉普【师级将军/副官】", artillery_bonus = 1 },
    ["mos-FR-5c4e69525be6"] = { side = "FR", name = "布鲁西耶【师级将军】", artillery_bonus = 1 },
    ["mos-FR-5ca077f0a9fc"] = { side = "FR", name = "缪拉【帝国元帅】", artillery_bonus = 1 },
    ["mos-FR-5fd8e1ff94a3"] = { side = "FR", name = "内伊【帝国元帅】", artillery_bonus = 3 },
    ["mos-FR-723751cb0fa4"] = { side = "FR", name = "罗盖【师级将军】", artillery_bonus = 1 },
    ["mos-FR-728fdca5f6d9"] = { side = "FR", name = "拉勒芒", artillery_bonus = 4 },
    ["mos-FR-80938762aa71"] = { side = "FR", name = "拉图尔-莫堡【军长】", artillery_bonus = 1 },
    ["mos-FR-83b83fbca702"] = { side = "FR", name = "努里【旅级将军】", artillery_bonus = 3 },
    ["mos-FR-a0f86539e398"] = { side = "FR", name = "弗里昂【师级将军】", artillery_bonus = 3 },
    ["mos-FR-a17a8d9d2070"] = { side = "FR", name = "格鲁希【军长】", artillery_bonus = 2 },
    ["mos-FR-a41283d0b933"] = { side = "FR", name = "孔庞【师级将军】", artillery_bonus = 1 },
    ["mos-FR-b29ed7414a7d"] = { side = "FR", name = "圣莫里斯【旅级将军】", artillery_bonus = 4 },
    ["mos-FR-b56f91e15ea0"] = { side = "FR", name = "欧仁【军长】", artillery_bonus = 1 },
    ["mos-FR-ba15df7a0ce0"] = { side = "FR", name = "索尔比耶【师级将军】", artillery_bonus = 6, special_artillery = true },
    ["mos-FR-bb6482beedde"] = { side = "FR", name = "蒙布兰【军长】", artillery_bonus = 1 },
    ["mos-FR-bc7fa7652de3"] = { side = "FR", name = "马尔尚【师级将军】", artillery_bonus = 2 },
    ["mos-FR-bcdfa80ea2f6"] = { side = "FR", name = "佩尔内蒂", artillery_bonus = 3 },
    ["mos-FR-bd333c3dec86"] = { side = "FR", name = "穆顿【师级将军/副官】", artillery_bonus = 3 },
    ["mos-FR-bddb2585bb62"] = { side = "FR", name = "莫蒂埃【帝国元帅】", artillery_bonus = 2 },
    ["mos-FR-c550b419e374"] = { side = "FR", name = "古尔斯基上校", artillery_bonus = 1 },
    ["mos-FR-d54f0aca8df0"] = { side = "FR", name = "安图瓦尔【师级将军】", artillery_bonus = 2 },
    ["mos-FR-d965d4003606"] = { side = "FR", name = "拿破仑一世【皇帝】", artillery_bonus = 12, special_artillery = true },
    ["mos-FR-da82bb6e11d9"] = { side = "FR", name = "德拉博尔德【师级将军】", artillery_bonus = 1 },
    ["mos-FR-e37e055b098b"] = { side = "FR", name = "勒德吕【师级将军】", artillery_bonus = 2 },
    ["mos-FR-f80276556ef7"] = { side = "FR", name = "古尔戈【上校/副官】", artillery_bonus = 3 },
    ["mos-FR-fda0004468c2"] = { side = "FR", name = "巴伊【旅级将军/副官】", artillery_bonus = 1 },
    ["mos-FR-febefbe288d6"] = { side = "FR", name = "洛里斯东【师级将军/副官】", artillery_bonus = 3, special_artillery = true },
    ["mos-RU-001087c2dde9"] = { side = "RU", name = "巴赫梅季耶夫三世【师长】", artillery_bonus = 1 },
    ["mos-RU-2b0a0c2f71bd"] = { side = "RU", name = "拉耶夫斯基【军长】", artillery_bonus = 3 },
    ["mos-RU-2b79853a9944"] = { side = "RU", name = "巴格拉季昂【军团司令】", artillery_bonus = 4 },
    ["mos-RU-3091f308068e"] = { side = "RU", name = "瓦西里奇科夫一世【师长】", artillery_bonus = 1 },
    ["mos-RU-36b3eb7f94c1"] = { side = "RU", name = "巴克莱【军团司令】", artillery_bonus = 5 },
    ["mos-RU-3a91e287315d"] = { side = "RU", name = "卡普采维奇【师长】", artillery_bonus = 3 },
    ["mos-RU-401c3535070c"] = { side = "RU", name = "托尔斯泰【军长】", artillery_bonus = 3 },
    ["mos-RU-50c058b1d257"] = { side = "RU", name = "图奇科夫一世【军长】", artillery_bonus = 2 },
    ["mos-RU-79143b333c9f"] = { side = "RU", name = "乌瓦罗夫【军长】", artillery_bonus = 1 },
    ["mos-RU-7c70760d5cd1"] = { side = "RU", name = "勒文施特恩【指挥官】", artillery_bonus = 4, special_artillery = true },
    ["mos-RU-7d4d03a91c07"] = { side = "RU", name = "叶尔莫洛夫【军需总监】", artillery_bonus = 5, special_artillery = true },
    ["mos-RU-806dde5173d8"] = { side = "RU", name = "马尔科夫【中将】", artillery_bonus = 2 },
    ["mos-RU-818dbdb7d6bc"] = { side = "RU", name = "米洛拉多维奇【司令】", artillery_bonus = 2 },
    ["mos-RU-9221d1cb8d17"] = { side = "RU", name = "戈利岑五世【骑兵总监】", artillery_bonus = 1 },
    ["mos-RU-97acf8e6aaaf"] = { side = "RU", name = "罗森【旅长】", artillery_bonus = 1 },
    ["mos-RU-a185f4aebab5"] = { side = "RU", name = "奥尔苏菲耶夫一世【师长】", artillery_bonus = 1 },
    ["mos-RU-aa5b8c5b71e3"] = { side = "RU", name = "库泰索夫【炮兵主任】", artillery_bonus = 5, special_artillery = true },
    ["mos-RU-aec9dd84acc8"] = { side = "RU", name = "多赫图罗夫【司令】", artillery_bonus = 1 },
    ["mos-RU-bcec778ce055"] = { side = "RU", name = "本尼希森骑兵【参谋长】", artillery_bonus = 2 },
    ["mos-RU-bf0bd9da8d58"] = { side = "RU", name = "巴戈武特【军长】", artillery_bonus = 2 },
    ["mos-RU-d9bcec8535ee"] = { side = "RU", name = "圣普列斯特【参谋长】", artillery_bonus = 1 },
    ["mos-RU-f0bec6461631"] = { side = "RU", name = "符腾堡【师长】", artillery_bonus = 2 },
    ["mos-RU-f7072a4527aa"] = { side = "RU", name = "涅韦罗夫斯基【师长】", artillery_bonus = 1 },
    ["mos-RU-fad9081517ad"] = { side = "RU", name = "科诺夫尼岑【师长】", artillery_bonus = 1 },
}

-- 专规名单里在本作棋子表中找不到的将领（剧本无该棋子，不是数据缺失）：
M.SPECIAL_NOT_IN_UNITS = {
    { side = "RU", name = "欧拉" },
}

-- 依据单位 ID 取将领事实；未知 ID 返回 nil。
function M.byUnitId(unitId)
    if type(unitId) ~= "string" then
        return nil
    end
    return M.leaders[unitId]
end

-- 18.5.1 的骰点修正值；没有炮兵加成返回 nil，不当作 0。
function M.artilleryBonus(unitId)
    local facts = M.byUnitId(unitId)
    return facts and facts.artillery_bonus or nil
end

-- 18.5 第 3 项：是否“具有特殊能力的炮兵将领”；只认专规名单。
function M.specialArtilleryLeader(unitId)
    local facts = M.byUnitId(unitId)
    if not facts then
        return nil, "unknown_leader"
    end
    if facts.special_artillery then
        return true
    end
    return false
end

return M
