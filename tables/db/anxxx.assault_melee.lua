-- 转录自用户提供的《30年规则》突击近战结果表（第 6 页）。
-- 空白格明确存为 kind="blank"；fire_fight 为同一骰点行的独立 Fire-Fight 列。
local columns = {
    { id = "1:3", numerator = 1, denominator = 3 },
    { id = "1:2", numerator = 1, denominator = 2 },
    { id = "1:1.5", numerator = 2, denominator = 3 },
    { id = "1:1", numerator = 1, denominator = 1 },
    { id = "1.5:1", numerator = 3, denominator = 2 },
    { id = "2:1", numerator = 2, denominator = 1 },
    { id = "3:1", numerator = 3, denominator = 1 },
    { id = "4:1", numerator = 4, denominator = 1 },
    { id = "5:1", numerator = 5, denominator = 1 },
}
local raw = {
    [11] = { "AS", "AR", "AR", "AR", "AD3", "AD2", "AD2", "AD1", "-" },
    [12] = { "AS", "AR", "AR", "AR", "AD3", "AD2", "AD1", "-", "-" },
    [13] = { "AR", "AR", "AR", "AR", "AD2", "AD2", "AD1", "-", "DD1" },
    [14] = { "AR", "AR", "AR", "AD3", "AD2", "AD1", "-", "-", "DD1" },
    [15] = { "AR", "AR", "AD3", "AD3", "AD2", "AD1", "-", "-", "DD2" },
    [16] = { "AR", "AR", "AD3", "AD3", "AD1", "-", "-", "-", "DD2" },
    [21] = { "AR", "AR", "AD3", "AD2", "AD1", "-", "-", "-", "DD3" },
    [22] = { "AR", "AD3", "AD2", "AD2", "AD1", "-", "-", "DD1", "DD3" },
    [23] = { "AR", "AD3", "AD2", "AD1", "-", "-", "-", "DD1", "DD3" },
    [24] = { "AR", "AD3", "AD2", "AD1", "-", "-", "-", "DD2", "DR" },
    [25] = { "AR", "AD3", "AD1", "AD1", "-", "-", "-", "DD2", "DR" },
    [26] = { "AR", "AD3", "AD1", "-", "-", "-", "-", "DD2", "DR" },
    [31] = { "AR", "AD2", "AD1", "-", "-", "-", "-", "DD3", "DR" },
    [32] = { "AR", "AD2", "-", "-", "-", "-", "DD1", "DD3", "DR" },
    [33] = { "AD3", "AD1", "-", "-", "-", "-", "DD1", "DD3", "DR" },
    [34] = { "AD3", "AD1", "-", "-", "-", "-", "DD1", "DD3", "DR" },
    [35] = { "AD3", "-", "-", "-", "-", "-", "DD2", "DD3", "DR" },
    [36] = { "AD3", "-", "-", "-", "-", "-", "DD2", "DD3", "DR" },
    [41] = { "AD2", "-", "-", "-", "-", "-", "DD2", "DR", "DR" },
    [42] = { "AD2", "-", "-", "-", "-", "-", "DD3", "DR", "DR" },
    [43] = { "AD2", "-", "-", "-", "-", "DD1", "DD3", "DR", "DR" },
    [44] = { "-", "-", "-", "-", "-", "DD1", "DD3", "DR", "DR" },
    [45] = { "-", "-", "-", "-", "-", "DD1", "DD3", "DR", "DR" },
    [46] = { "-", "-", "-", "-", "DD1", "DD2", "DD3", "DR", "DR" },
    [51] = { "-", "-", "-", "-", "DD1", "DD2", "DR", "DR", "DR" },
    [52] = { "-", "-", "-", "-", "DD1", "DD2", "DR", "DR", "DR" },
    [53] = { "-", "-", "-", "-", "DD2", "DD3", "DR", "DR", "DR" },
    [54] = { "-", "-", "-", "DD1", "DD2", "DD3", "DR", "DR", "DR" },
    [55] = { "-", "-", "-", "DD1", "DD2", "DD3", "DR", "DR", "DR" },
    [56] = { "-", "-", "DD1", "DD1", "DD2", "DD3", "DR", "DR", "DR" },
    [61] = { "-", "-", "DD1", "DD2", "DD3", "DR", "DR", "DR", "DR" },
    [62] = { "-", "DD1", "DD1", "DD2", "DD3", "DR", "DR", "DR", "DS" },
    [63] = { "-", "DD1", "DD2", "DD2", "DD3", "DR", "DR", "DR", "DS" },
    [64] = { "DD1", "DD1", "DD2", "DD3", "DR", "DR", "DR", "DR", "DS" },
    [65] = { "DD1", "DD2", "DD2", "DD3", "DR", "DR", "DR", "DS", "DS" },
    [66] = { "DD2", "DD2", "DD3", "DR", "DR", "DR", "DR", "DS", "DS" },
}
local fireFight = {
    [11] = "AD3",
    [12] = "AD2",
    [13] = "AD2",
    [14] = "AD2",
    [15] = "AD2",
    [16] = "AD1",
    [21] = "AD1",
    [22] = "AD1",
    [23] = "AD1",
    [24] = "blank",
    [25] = "blank",
    [26] = "blank",
    [31] = "blank",
    [32] = "blank",
    [33] = "blank",
    [34] = "blank",
    [35] = "blank",
    [36] = "blank",
    [41] = "blank",
    [42] = "blank",
    [43] = "blank",
    [44] = "blank",
    [45] = "blank",
    [46] = "blank",
    [51] = "blank",
    [52] = "blank",
    [53] = "blank",
    [54] = "DD1",
    [55] = "DD1",
    [56] = "DD1",
    [61] = "DD1",
    [62] = "DD2",
    [63] = "DD2",
    [64] = "DD2",
    [65] = "DD2",
    [66] = "DD3",
}
local tableData = {
    id = "anxxx-assault-melee",
    version = "30-year-rules-pack-page-6",
    source = "TTS pack card ~6~ (Melee Results Chart), ObjectStates[42]",
    status = "proofread_against_user_scan",
    columns = columns, rows = {}, fire_fight = fireFight,
    footnotes = {
        "Original unmodified roll 11 or 12: attacking commander is wounded (8.2).",
        "Original unmodified roll 64, 65 or 66: defending commander is wounded (8.2).",
        "Limbered artillery that routs or flinches is eliminated (18.4, 18.10.4).",
        "Each enemy ZOI hex exited during rout/flinch causes one strength loss per stack (10.5).",
        "Defenders in special buildings do not retreat due to flinch (16.5.4).",
        "First-round infantry Fire-Fight blank leads to round 2; a second blank ends the assault."
    }
}
for roll, cells in pairs(raw) do
    local row = {}
    for index, code in ipairs(cells) do
        if code == "-" then row[columns[index].id] = { kind = "blank" }
        else row[columns[index].id] = { kind = "result", code = code } end
    end
    tableData.rows[roll] = row
end
return tableData
