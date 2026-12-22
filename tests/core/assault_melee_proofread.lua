-- 逐格校对：逐行/逐列的独立期望值，来源为用户提供的《30年规则》近战表第6页扫描图。
local tableData = dofile("tables/db/anxxx.assault_melee.lua")
local columns = { "1:3", "1:2", "1:1.5", "1:1", "1.5:1", "2:1", "3:1", "4:1", "5:1" }
local expected = {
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
assert(tableData.status == "proofread_against_user_scan", "table transcription must be marked proofread")
local rowCount, cellCount = 0, 0
for roll, cells in pairs(expected) do
    rowCount = rowCount + 1
    local actual = assert(tableData.rows[roll], "missing row " .. roll)
    for index, column in ipairs(columns) do
        local expectedCode = cells[index]
        local actualCell = assert(actual[column], "missing cell " .. roll .. "/" .. column)
        local actualCode = actualCell.kind == "blank" and "-" or actualCell.code
        assert(actualCode == expectedCode,
            "table mismatch at " .. roll .. "/" .. column .. ": expected "
            .. expectedCode .. ", got " .. tostring(actualCode))
        cellCount = cellCount + 1
    end
end
assert(rowCount == 36 and cellCount == 324)
for roll, expectedCode in pairs(fireFight) do
    assert(tableData.fire_fight[roll] == expectedCode,
        "Fire-Fight mismatch at " .. roll .. ": expected " .. expectedCode
        .. ", got " .. tostring(tableData.fire_fight[roll]))
end
print("PASS: 324 melee odds cells and 36 Fire-Fight entries proofread against user scan")
