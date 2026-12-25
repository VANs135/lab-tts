-- 胜利点数台账（专规 7.0–7.2）：只按规则算，不替玩家判胜负。
--
-- 原文 7.0：
--   胜利点数 = 敌方单位加权损失点数 / 10 + 控制地点所得胜利点数
-- 净差取「法军胜利点数 − 俄军胜利点数」，再查剧本自己的胜利条件表（8.2 / 9.2 / 10.2 /
-- 11.2 / 12.2.2 / 13.3）。7.6 写明胜负由玩家按这张表判定，所以本模块只把数值和档位
-- 算出来，不改 turnState.ended、不自动结束剧本。
--
-- 谁损失了多少：两条账并记。
--   manual（玩家手录）：7.1.1–7.1.4 的四个特殊栏是点名部队（贝西埃尔所部骑兵、罗盖所部步兵、
--     普拉托夫与卡尔波夫所部哥萨克、马尔科夫所部民兵），盘面单位名推不出来，一律手录。
--   auto（按盘面重算）：只有能确定的才自动算——按单位类别落到步兵/骑兵/炮兵三栏，
--     用编制展示板的实例「起始兵力 − 当前兵力」；名字命中特殊部队（哥萨克/民兵/老近卫/
--     近卫骑兵）的单位不自动归类，单独列出来交给玩家按 7.1.1–7.1.4 手录，免得算错权重。
-- 合计 = manual + auto；重算只覆盖 auto 段，不动玩家已经手录的数值。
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

-- 新台账：每方一份「手录损失半点」「自动损失半点」与地点 VP 合计。
function M.new()
    local ledger = {}
    for _, side in ipairs(M.SIDES) do
        local bucket = { half = {}, auto = {}, loc = 0 }
        for _, category in ipairs(M.CATEGORIES) do
            bucket.half[category.key] = 0
            bucket.auto[category.key] = 0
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
                local auton = tonumber((type(src.auto) == "table" and src.auto[category.key]) or 0)
                ledger[side].auto[category.key] = math.max(0, math.floor(auton + 0.5))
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
    local auto = (type(bucket.auto) == "table" and bucket.auto[category]) or 0
    return { ok = true, half = bucket.half[category], added_half = add,
        weighted = (bucket.half[category] + auto) / 2, manual_weighted = bucket.half[category] / 2 }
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

-- 单位类别（OOB 的 kind 用中文写）→ 7.1 的三栏基础权重；将领与「特殊」不产生胜利点数。
M.KIND_CATEGORY = { ["步兵"] = "infantry", ["骑兵"] = "cavalry", ["炮兵"] = "artillery" }
M.SIDE_SET = { FR = true, RU = true }

-- 7.1.1–7.1.4 点名部队：权重是 3（近卫骑兵、老年近卫军）或 1/2（莫斯科民兵），
-- 跟基础栏不同，误归会直接算错分。只要名字命中就不自动归类，列成待手录清单。
-- 法军步兵里凡带「近卫」的一律不自动（青年近卫军与前中老近卫军名字上分不干净）。
function M.specialOf(name, kind, side)
    if type(name) ~= "string" or name == "" then
        return nil
    end
    if side == "FR" then
        if kind == "骑兵" and name:find("近卫", 1, true) then
            return "guard_cavalry"
        end
        if kind == "骑兵" and (name:find("老近卫", 1, true) or name:find("老近", 1, true)) then
            return "guard_cavalry"
        end
        if kind == "炮兵" and (name:find("老近卫", 1, true) or name:find("老近", 1, true)) then
            return "old_guard"
        end
        if kind == "步兵" and name:find("近卫", 1, true) then
            return "old_guard"
        end
        return nil
    end
    if side == "RU" then
        if name:find("哥萨克", 1, true) then
            return "cossack"
        end
        if name:find("民兵", 1, true) then
            return "militia"
        end
    end
    return nil
end

-- 按盘面重算损失：roster 实例上「起始兵力 base − 当前兵力 strength」就是该实例已损失的
-- 兵力点数。编成展示板上的实例 strength 为 0，于是整营按全损计入；盒中备件与营份实例
-- base = strength，差值自然为 0，不会重复计。只看步兵/骑兵/炮兵三类，将领不计分。
-- 返回 points[side][category] = 该栏损失的兵力点数（未加权），由 setAuto 折算。
function M.autoFromInstances(rosterState)
    if type(rosterState) ~= "table" or type(rosterState.instances) ~= "table" then
        return { ok = false, reason = "roster_state_missing" }
    end
    local out = {
        ok = true,
        points = { FR = {}, RU = {} },
        deferred = { FR = {}, RU = {} },
        counted = 0, skipped = 0, lossTotal = 0, noName = 0, noUnit = 0,
    }
    for _, side in ipairs(M.SIDES) do
        for _, category in ipairs(M.CATEGORIES) do
            out.points[side][category.key] = 0
        end
    end
    local instances = rosterState.instances
    local units = rosterState.units or {}
    for _, inst in pairs(instances) do
        local base, strength = tonumber(inst.base), tonumber(inst.strength)
        if base ~= nil and strength ~= nil and base > strength then
            local unit = units[inst.unitId]
            local side = unit and unit.side
            local kind = unit and unit.kind
            local loss = base - strength
            out.lossTotal = out.lossTotal + loss
            if unit == nil then
                out.noUnit = out.noUnit + 1
            elseif not M.SIDE_SET[side] then
                out.skipped = out.skipped + 1
            else
                local category = M.KIND_CATEGORY[kind]
                local special = M.specialOf(unit.name, kind, side)
                if special then
                    local bucket = out.deferred[side][special]
                    if bucket == nil then
                        bucket = { count = 0, points = 0 }
                        out.deferred[side][special] = bucket
                    end
                    bucket.count = bucket.count + 1
                    bucket.points = bucket.points + loss
                elseif category == nil then
                    out.skipped = out.skipped + 1
                else
                    out.points[side][category] = out.points[side][category] + loss
                    if type(unit.name) ~= "string" or unit.name == "" then
                        out.noName = out.noName + 1
                    end
                    out.counted = out.counted + 1
                end
            end
        end
    end
    return out
end

-- 用自动重算的结果覆盖 auto 段（手录段一律不动）。
function M.setAuto(ledger, points)
    if type(ledger) ~= "table" then
        return { ok = false, reason = "ledger_missing" }
    end
    for _, side in ipairs(M.SIDES) do
        local bucket = ledger[side]
        for _, category in ipairs(M.CATEGORIES) do
            local raw = points and points[side] and tonumber(points[side][category.key]) or 0
            if raw < 0 then raw = 0 end
            bucket.auto[category.key] = math.floor(raw * category.weight * 2 + 0.5)
        end
    end
    return { ok = true }
end

-- 清空自动段（手录保留）。
function M.clearAuto(ledger)
    return M.setAuto(ledger, nil)
end

-- 待手录清单（7.1.1–7.1.4）：只写非空的项，不让面板出现空行。
function M.deferredLines(auto)
    local out = {}
    if type(auto) ~= "table" or type(auto.deferred) ~= "table" then
        return out
    end
    for _, side in ipairs(M.SIDES) do
        local list = auto.deferred[side] or {}
        for _, category in ipairs(M.CATEGORIES) do
            local bucket = list[category.key]
            if type(bucket) == "table" and bucket.count > 0 then
                out[#out + 1] = string.format("%s%s：%d 个单位已损失 %s 点，未自动归类（%s）",
                    sideName(side), category.label, bucket.count, tostring(bucket.points), category.rule)
            end
        end
    end
    return out
end

-- 该方某一栏的半点数（手录 + 自动）。
function M.categoryHalf(bucket, key)
    if type(bucket) ~= "table" then
        return 0
    end
    local manual = (type(bucket.half) == "table" and bucket.half[key]) or 0
    local auto = (type(bucket.auto) == "table" and bucket.auto[key]) or 0
    return manual + auto
end

-- 该方自身损失的加权点数（7.1 加权后求和，不除以 10）。
function M.lossPoints(ledger, side)
    local bucket = ledger and ledger[side]
    if type(bucket) ~= "table" then
        return 0
    end
    local half = 0
    for _, category in ipairs(M.CATEGORIES) do
        half = half + M.categoryHalf(bucket, category.key)
    end
    return half / 2
end

-- 手录与自动各占多少（面板上分开写，玩家能看出哪部分是程序算的）。
function M.lossSplit(ledger, side)
    local bucket = ledger and ledger[side]
    local manual, auto = 0, 0
    if type(bucket) == "table" then
        for _, category in ipairs(M.CATEGORIES) do
            manual = manual + ((type(bucket.half) == "table" and bucket.half[category.key]) or 0)
            auto = auto + ((type(bucket.auto) == "table" and bucket.auto[category.key]) or 0)
        end
    end
    return manual / 2, auto / 2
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
        local half = M.categoryHalf(bucket, category.key)
        if half > 0 then
            local auto = (type(bucket.auto) == "table" and bucket.auto[category.key]) or 0
            local label = category.label
            if auto > 0 then
                label = label .. (half == auto and "〔自动〕" or "〔含自动〕")
            end
            parts[#parts + 1] = string.format("%s %s", label, tostring(half / 2))
        end
    end
    if #parts > 0 then
        local manual, auto = M.lossSplit(ledger, side)
        out[#out + 1] = string.format("%s损失：%s（加权合计 %s，其中自动 %s / 手录 %s）",
            sideName(side), table.concat(parts, " / "), tostring(M.lossPoints(ledger, side)),
            tostring(auto), tostring(manual))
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