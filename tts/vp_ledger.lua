-- 胜利点数台账（专规 7.0–7.2）：只按规则算，不替玩家判胜负。
--
-- 原文 7.0：
--   胜利点数 = 敌方单位加权损失点数 / 10 + 控制地点所得胜利点数
-- 净差取「法军胜利点数 − 俄军胜利点数」，再查剧本自己的胜利条件表（8.2 / 9.2 / 10.2 /
-- 11.2 / 12.2.2 / 13.3）。7.6 写明胜负由玩家按这张表判定，所以本模块只把数值和档位
-- 算出来，不改 turnState.ended、不自动结束剧本。
--
-- 谁损失、损失了多少由玩家自己录：7.1.1–7.1.4 的四个特殊栏是点名部队（贝西埃尔所部骑兵、
-- 罗盖所部步兵、普拉托夫与卡尔波夫所部哥萨克、马尔科夫所部民兵），盘面单位名推不出来，
-- 所以不按单位名自动归类，一律按栏录入。
local M = {}

-- 7.1 各种单位损失的胜利点数权重（原文表，照抄；民兵是 1/2）。
-- 内部用「半点」整数累计，避免 0.5 的浮点误差。
M.CATEGORIES = {
    { key = "infantry", label = "步兵", weight = 1, rule = "7.1" },
    { key = "cavalry", label = "骑兵", weight = 2, rule = "7.1" },
    { key = "artillery", label = "炮兵", weight = 2, rule = "7.1" },
    { key = "cossack", label = "哥萨克", weight = 1, rule = "7.1.3" },
    { key = "militia", label = "俄军莫斯科民兵", weight = 0.5, rule = "7.1.4" },
    { key = "guard_cavalry", label = "法军近卫骑兵", weight = 3, rule = "7.1.1" },
    { key = "old_guard", label = "法军老年近卫军", weight = 3, rule = "7.1.2" },
}

M.CATEGORY_BY_KEY = {}
for _, category in ipairs(M.CATEGORIES) do
    M.CATEGORY_BY_KEY[category.key] = category
end

M.SIDES = { "FR", "RU" }
M.SIDE_NAMES = { FR = "法军", RU = "俄军" }

-- 7.1.1–7.1.4 点名了哪几支部队走特殊栏，写清楚免得玩家录错栏。
M.CATEGORY_NOTES = {
    cossack = "普拉托夫、卡尔波夫所部及哥萨克第 2、3 旅（7.1.3）",
    militia = "马尔科夫所部民兵（7.1.4）",
    guard_cavalry = "贝西埃尔所部骑兵（7.1.1）",
    old_guard = "罗盖所部步兵与老近卫乘骑军乐队（7.1.2）",
}

local function sideName(side)
    return M.SIDE_NAMES[side] or tostring(side)
end

local function round1(value)
    if value >= 0 then
        return math.floor(value * 10 + 0.5) / 10
    end
    return -math.floor(-value * 10 + 0.5) / 10
end

-- 新台账：每方一份「损失半点」计数与地点 VP 合计。
function M.new()
    local ledger = {}
    for _, side in ipairs(M.SIDES) do
        local bucket = { half = {}, loc = 0 }
        for _, category in ipairs(M.CATEGORIES) do
            bucket.half[category.key] = 0
        end
        ledger[side] = bucket
    end
    return ledger
end

-- 读档回来的旧台账补齐结构：缺栏补 0，缺方补空，不猜已丢的数值。
function M.normalize(raw)
    local ledger = M.new()
    if type(raw) ~= "table" then
        return ledger
    end
    for _, side in ipairs(M.SIDES) do
        local src = raw[side]
        if type(src) == "table" then
            for _, category in ipairs(M.CATEGORIES) do
                local value = tonumber((type(src.half) == "table" and src.half[category.key]) or 0)
                ledger[side].half[category.key] = math.max(0, math.floor(value + 0.5))
            end
            ledger[side].loc = tonumber(src.loc) or 0
        end
    end
    return ledger
end

-- 记一次损失：side = 损失方，category = 7.1 的栏，points = 该栏损失的兵力点数。
-- 返回 {ok=true, half=该栏新的半点数} 或 {ok=false, reason=...}。
function M.addLoss(ledger, side, category, points)
    if type(ledger) ~= "table" or type(ledger[side]) ~= "table" then
        return { ok = false, reason = "unknown_side" }
    end
    local spec = M.CATEGORY_BY_KEY[category]
    if spec == nil then
        return { ok = false, reason = "unknown_category" }
    end
    local amount = tonumber(points)
    if amount == nil or amount <= 0 then
        return { ok = false, reason = "invalid_points" }
    end
    local add = math.floor(amount * spec.weight * 2 + 0.5)
    if add <= 0 then
        return { ok = false, reason = "invalid_points" }
    end
    local bucket = ledger[side]
    bucket.half[category] = (bucket.half[category] or 0) + add
    return { ok = true, half = bucket.half[category], added_half = add,
        weighted = bucket.half[category] / 2 }
end

-- 记控制地点：7.2 只写了"控制地点得 VP"，各地点的点数印在剧本/地图上，由玩家自己报。
function M.addLocation(ledger, side, points)
    if type(ledger) ~= "table" or type(ledger[side]) ~= "table" then
        return { ok = false, reason = "unknown_side" }
    end
    local amount = tonumber(points)
    if amount == nil then
        return { ok = false, reason = "invalid_points" }
    end
    ledger[side].loc = (ledger[side].loc or 0) + amount
    return { ok = true, loc = ledger[side].loc }
end

-- 该方自身损失的加权点数（7.1 加权后求和，不除以 10）。
function M.lossPoints(ledger, side)
    local bucket = ledger and ledger[side]
    if type(bucket) ~= "table" then
        return 0
    end
    local half = 0
    for _, category in ipairs(M.CATEGORIES) do
        half = half + (bucket.half[category.key] or 0)
    end
    return half / 2
end

-- 该方得到的胜利点数（7.0）：对手的损失加权 / 10 + 自己控制的地点。
function M.awarded(ledger, side)
    local other = side == "FR" and "RU" or "FR"
    local enemyLoss = M.lossPoints(ledger, other)
    local loc = tonumber(ledger and ledger[side] and ledger[side].loc) or 0
    return round1(enemyLoss / 10 + loc), enemyLoss, loc
end

-- 净差：法军 − 俄军（7.0 原文的扣减方向）。
function M.net(ledger)
    local fr = M.awarded(ledger, "FR")
    local ru = M.awarded(ledger, "RU")
    return round1(fr - ru), fr, ru
end

-- 面板上的一行文字（不给明细按钮留空行：没录就没有这一行）。
function M.lines(ledger, side)
    local out = {}
    local bucket = ledger and ledger[side]
    if type(bucket) ~= "table" then
        return out
    end
    local parts = {}
    for _, category in ipairs(M.CATEGORIES) do
        local half = bucket.half[category.key] or 0
        if half > 0 then
            parts[#parts + 1] = string.format("%s %s", category.label, tostring(half / 2))
        end
    end
    if #parts > 0 then
        out[#out + 1] = string.format("%s损失：%s（加权合计 %s）",
            sideName(side), table.concat(parts, " / "), tostring(M.lossPoints(ledger, side)))
    end
    if (bucket.loc or 0) ~= 0 then
        out[#out + 1] = string.format("%s控制地点：%s 点（7.2）", sideName(side), tostring(bucket.loc))
    end
    return out
end

-- 存档/读档用的浅拷贝（面板会整体写进 save 段）。
function M.export(ledger)
    return M.normalize(ledger)
end

M.round1 = round1
M.sideName = sideName

return M