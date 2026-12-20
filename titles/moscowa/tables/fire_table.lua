-- La Bataille de la Moscowa / 30-year rules fire table.
-- Transcribed from the user-provided 30-year rules firing chart (page 5).
-- Each ratio column has an explicit cell for every ordered 2d6 result.
local M = {
    id = "moscowa-infantry-fire",
    version = "30-year-rules+Moscowa-supplement-v1",
    source = "30年规则射击表；莫斯科瓦专规射击效果表",
    columns = {
        { id="1:3", numerator=1, denominator=3 },
        { id="1:2.5", numerator=2, denominator=5 },
        { id="1:2", numerator=1, denominator=2 },
        { id="1:1.5", numerator=2, denominator=3 },
        { id="1:1", numerator=1, denominator=1 },
        { id="1.5:1", numerator=3, denominator=2 },
        { id="2:1", numerator=2, denominator=1 },
        { id="2.5:1", numerator=5, denominator=2 },
        { id="3:1", numerator=3, denominator=1 },
        { id="4:1", numerator=4, denominator=1 },
        { id="5:1", numerator=5, denominator=1 },
        { id="6:1", numerator=6, denominator=1 },
        { id="7:1", numerator=7, denominator=1 },
        { id="8:1", numerator=8, denominator=1 },
        { id="9:1", numerator=9, denominator=1 },
        { id="10:1", numerator=10, denominator=1 }
    },
    rows = {}
}

local ranges = {
    ["1:3"]   = { {65,66,1} },
    ["1:2.5"] = { {64,66,1} },
    ["1:2"]   = { {62,66,1} },
    ["1:1.5"] = { {55,66,1} },
    ["1:1"]   = { {51,66,1} },
    ["1.5:1"] = { {42,66,1} },
    ["2:1"]   = { {33,66,1} },
    ["2.5:1"] = { {26,63,1}, {64,66,2} },
    ["3:1"]   = { {22,55,1}, {56,66,2} },
    ["4:1"]   = { {13,53,1}, {54,66,2} },
    ["5:1"]   = { {11,44,1}, {45,65,2}, {66,66,3} },
    ["6:1"]   = { {11,32,1}, {33,61,2}, {62,66,3} },
    ["7:1"]   = { {11,22,1}, {23,51,2}, {52,66,3} },
    ["8:1"]   = { {11,14,1}, {15,44,2}, {45,65,3}, {66,66,4} },
    ["9:1"]   = { {11,41,2}, {42,62,3}, {63,66,4} },
    ["10:1"]  = { {11,25,2}, {26,54,3}, {55,64,4}, {65,66,5} }
}

local function valid_die(die)
    if type(die) ~= "number" or die % 1 ~= 0 then return false end
    local tens, ones = math.floor(die / 10), die % 10
    return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
end

for tens = 1, 6 do
    for ones = 1, 6 do
        local die = tens * 10 + ones
        M.rows[die] = {}
        for _, column in ipairs(M.columns) do
            M.rows[die][column.id] = { kind = "blank" }
        end
    end
end

for ratio, entries in pairs(ranges) do
    for _, entry in ipairs(entries) do
        local first, last, losses = entry[1], entry[2], entry[3]
        for tens = 1, 6 do
            for ones = 1, 6 do
                local die = tens * 10 + ones
                if valid_die(die) and die >= first and die <= last then
                    M.rows[die][ratio] = {
                        kind = "result",
                        code = "LOSS_" .. losses,
                        effects = { losses = losses }
                    }
                end
            end
        end
    end
end

return M
