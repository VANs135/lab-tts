-- 6.0–6.1. Keep the raw roll separate from modifier steps.
local M = {}

local function face(n)
    assert(type(n) == "number" and n % 1 == 0 and n >= 1 and n <= 6, "invalid d6")
    return n
end

function M.shift(tens, ones, steps)
    assert(type(steps) == "number" and steps % 1 == 0, "integer modifier required")
    local index = (face(tens) - 1) * 6 + face(ones) - 1 + steps
    local roll = { raw = 10 * tens + ones, index = index }
    -- The table resolver owns underflow and overflow policy.
    if index >= 0 and index < 36 then
        roll.value = (math.floor(index / 6) + 1) * 10 + (index % 6 + 1)
    end
    return roll
end

return M
