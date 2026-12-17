-- 21.1.2. Only these two fields are covered by this initial example.
local M = {}

function M.cavalry(unit, overrides)
    local policy = overrides or {}
    return {
        mp = unit.mp + (policy.mpDelta or -6),
        melee = unit.melee * (policy.numerator or 1) / (policy.denominator or 3)
    }
end

return M
