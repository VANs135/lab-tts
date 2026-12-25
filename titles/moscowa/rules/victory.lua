-- 作品层：各剧本的胜利条件表（专规 8.2 / 9.2 / 10.2 / 11.2 / 12.2.2 / 13.3），逐条照抄原文。
--
-- 这张表只做"净差落在哪一档"的查表，不判胜负、不结束剧本：专规 7.0 末句写明由玩家拿
-- 净差查表定胜负。原文里数值重叠的地方（11.2 的"俄军战术胜利 -3 至 1"与"平局 1 至 10"
-- 都含 1）原样保留，不擅自改数；查询时按表内顺序先命中先算，重叠处会在 notes 里提示。
local M = {}

-- rows: { 下界, 上界, 档位名 }；上下界都含。下界用 -1e9 表示"或更低"，上界用 1e9 表示"或更高"。
local function row(lo, hi, label, rule)
    return { lo = lo, hi = hi, label = label, rule = rule }
end

local INF = 1e9

M.TABLES = {
    ["moscowa-schevardino"] = {
        rule = "8.2",
        label = "舍瓦尔季诺",
        rows = {
            row(-INF, -5, "俄军决定性胜利", "8.2"),
            row(-4, -3, "俄军胜利", "8.2"),
            row(-2, -1, "俄军战术胜利", "8.2"),
            row(0, 5, "平局", "8.2"),
            row(6, 8, "法军战术胜利", "8.2"),
            row(9, 11, "法军胜利", "8.2"),
            row(12, INF, "法军决定性胜利", "8.2"),
        },
    },
    -- 9.2 是两列：从 9 月 5 日（含舍瓦尔季诺）起局取左列，从 9 月 7 日（会战）起局取右列。
    ["moscowa-borodino"] = {
        rule = "9.2",
        label = "莫斯科河会战（9 月 7 日起）",
        rows = {
            row(-INF, -21, "俄军决定性胜利", "9.2"),
            row(-20, -6, "俄军胜利", "9.2"),
            row(-5, 4, "俄军战术胜利", "9.2"),
            row(5, 25, "平局", "9.2"),
            row(26, 35, "法军战术胜利", "9.2"),
            row(36, 50, "法军胜利", "9.2"),
            row(51, INF, "法军决定性胜利", "9.2"),
        },
    },
    ["moscowa-borodino-from-schevardino"] = {
        rule = "9.2",
        label = "莫斯科河会战（9 月 5 日起，两剧本累计）",
        rows = {
            row(-INF, -22, "俄军决定性胜利", "9.2"),
            row(-21, -5, "俄军胜利", "9.2"),
            row(-4, 7, "俄军战术胜利", "9.2"),
            row(8, 33, "平局", "9.2"),
            row(34, 46, "法军战术胜利", "9.2"),
            row(47, 64, "法军胜利", "9.2"),
            row(65, INF, "法军决定性胜利", "9.2"),
        },
    },
    ["moscowa-fleches"] = {
        rule = "10.2",
        label = "箭堡",
        rows = {
            row(-INF, -8, "俄军决定性胜利", "10.2"),
            row(-7, -3, "俄军胜利", "10.2"),
            row(-2, 1, "俄军战术胜利", "10.2"),
            row(2, 11, "平局", "10.2"),
            row(12, 17, "法军战术胜利", "10.2"),
            row(18, 22, "法军胜利", "10.2"),
            row(23, INF, "法军决定性胜利", "10.2"),
        },
    },
    ["moscowa-great-redoubt"] = {
        rule = "11.2",
        label = "大多面堡",
        rows = {
            row(-INF, -9, "俄军决定性胜利", "11.2"),
            row(-8, -4, "俄军胜利", "11.2"),
            row(-3, 1, "俄军战术胜利", "11.2"),
            -- 原文 11.2 把平局写作「1 至 10」，与上一档的 1 重叠；照抄，不擅自改数。
            row(1, 10, "平局", "11.2"),
            row(11, 15, "法军战术胜利", "11.2"),
            row(16, 20, "法军胜利", "11.2"),
            row(21, INF, "法军决定性胜利", "11.2"),
        },
        overlaps = { { value = 1, labels = { "俄军战术胜利", "平局" } } },
    },
    ["moscowa-utitsa"] = {
        rule = "12.2.2",
        label = "乌季察",
        rows = {
            row(-INF, -6, "俄军决定性胜利", "12.2.2"),
            row(-5, -2, "俄军胜利", "12.2.2"),
            row(-1, 0, "俄军战术胜利", "12.2.2"),
            row(1, 4, "平局", "12.2.2"),
            row(5, 8, "法军战术胜利", "12.2.2"),
            row(9, 12, "法军胜利", "12.2.2"),
            row(13, INF, "法军决定性胜利", "12.2.2"),
        },
    },
    -- 13.3：巴克莱接管指挥剧本直接用大战役（9.2 右列）的胜利条件。
    ["moscowa-barclay"] = {
        rule = "13.3",
        label = "巴克莱接管指挥（用 9.2 右列）",
        aliasOf = "moscowa-borodino",
    },
}

-- 场景 id → 本表键。查不到的剧本不给档位：宁可不说，也不套错表。
M.SCENARIO_TABLE = {
    ["moscowa-schevardino"] = "moscowa-schevardino",
    ["moscowa-borodino"] = "moscowa-borodino",
    ["moscowa-fleches"] = "moscowa-fleches",
    ["moscowa-great-redoubt"] = "moscowa-great-redoubt",
    ["moscowa-utitsa"] = "moscowa-utitsa",
    ["moscowa-barclay"] = "moscowa-barclay",
}

function M.table(tableId)
    local entry = M.TABLES[tableId]
    if type(entry) ~= "table" then
        return nil
    end
    if entry.aliasOf then
        local target = M.TABLES[entry.aliasOf]
        if type(target) ~= "table" then
            return nil
        end
        return { rule = entry.rule, label = entry.label, rows = target.rows, overlaps = target.overlaps }
    end
    return entry
end

-- 按净差查档：命中第一行即返回（重叠处按原文顺序），查不到表就返回 nil。
function M.grade(tableId, net)
    local entry = M.table(tableId or "")
    if entry == nil then
        return nil
    end
    local value = tonumber(net)
    if value == nil then
        return nil
    end
    for _, line in ipairs(entry.rows or {}) do
        if value >= line.lo and value <= line.hi then
            return { label = line.label, rule = line.rule, lo = line.lo, hi = line.hi,
                table_label = entry.label, overlap = M._overlap(entry, value) }
        end
    end
    return nil
end

function M._overlap(entry, value)
    for _, item in ipairs(entry.overlaps or {}) do
        if item.value == value then
            return item.labels
        end
    end
    return nil
end

-- 一组表的自检：每张表行连续、上下界不倒挂（重叠不算错，但要登记在 overlaps 里）。
function M.audit()
    local problems = {}
    for id, entry in pairs(M.TABLES) do
        local rows = M.table(id)
        if rows == nil or type(rows.rows) ~= "table" or #rows.rows == 0 then
            problems[#problems + 1] = id .. ": 无行"
        else
            for index, line in ipairs(rows.rows) do
                if line.lo > line.hi then
                    problems[#problems + 1] = string.format("%s 第 %d 行上下界倒挂", id, index)
                end
                if index > 1 and line.lo <= rows.rows[index - 1].hi then
                    local logged = false
                    for _, item in ipairs(rows.overlaps or {}) do
                        if item.value >= line.lo and item.value <= rows.rows[index - 1].hi then
                            logged = true
                        end
                    end
                    if not logged then
                        problems[#problems + 1] = string.format("%s 第 %d 行与上一行重叠且未登记", id, index)
                    end
                end
            end
        end
    end
    table.sort(problems)
    return problems
end

return M