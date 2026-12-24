-- 12.9 方阵：12.9.2 每进入一格另付 +1 MP；12.9.3 注与 12.9.4.2 同格炮兵必须放列；
-- 18.5.2 与步兵同格的炮兵 1 点视作 6 点步兵参与 18 点上限。
dofile("dist/moscowa/Global.lua")
local m = LAB.title_movement
local map = {
    terrain = function(h) return { hex = h, terrain = "Clear" } end,
    crossing = function()
        return { known = true, side = "E", slope = 0, river = 0, stream = 0, bridge = 0,
            ferry = 0, road = 0, path = 0 }
    end,
}
local function u(id, arm, formation, points)
    return { id = id, arm = arm, side = "FR", hex = "901.000", formation = formation,
        state = "good", facing = "E", points = points, remaining_mp = 8, echelon = "battalion" }
end
local step = { actionId = "sq-1", player = "FR", from = "901.000", to = "902.000", step = 1 }

-- 12.9.2 方阵 +1 MP。
local cost = m.stepCost(LAB, map, u("inf", "infantry", "square", 6), "901.000", "902.000", {})
assert(cost == 2, "square move cost: " .. tostring(cost))
cost = m.stepCost(LAB, map, u("inf", "infantry", "line", 6), "901.000", "902.000", {})
-- 12.6.4：横队每进入一格另付 +1 MP，所以横队是 2；纵队才是表上的 1。
assert(cost == 2, "line move cost: " .. tostring(cost))
cost = m.stepCost(LAB, map, u("inf", "infantry", "column", 6), "901.000", "902.000", {})
assert(cost == 1, "column move cost: " .. tostring(cost))

local function ctx(mover, existing)
    return m.context(LAB, step, mover, { map = map, zones = {}, enemy_combat_hexes = {},
        existing_units = existing })
end

-- 方阵 + 放列炮兵：合法。
local ok = ctx(u("inf", "infantry", "square", 6), { u("art", "artillery", "unlimbered", 2) })
assert(ok.ok ~= false, "square with unlimbered artillery: " .. tostring(ok.reason))
-- 方阵 + 挂车炮兵：禁止。
local bad = ctx(u("inf", "infantry", "square", 6), { u("art", "artillery", "limbered", 2) })
assert(bad.ok == false and bad.kind == "invalid"
    and bad.reason == "title_square_requires_unlimbered_artillery", "limbered in square: " .. tostring(bad.reason))
-- 反向：挂车炮兵进入已有方阵的格，同样禁止。
local bad2 = ctx(u("art", "artillery", "limbered", 2), { u("inf", "infantry", "square", 6) })
assert(bad2.ok == false and bad2.reason == "title_square_requires_unlimbered_artillery",
    "artillery entering square: " .. tostring(bad2.reason))

-- 18.5.2 与横队步兵混堆：6 点步兵 + 2 点炮兵 = 18，正好在上限；7 点则超。
local atLimit = ctx(u("inf", "infantry", "line", 6), { u("art", "artillery", "unlimbered", 2) })
assert(atLimit.ok ~= false, "6+2*6=18 must fit: " .. tostring(atLimit.reason))
local moved = LAB.moveFlow.prepare(LAB.move, step, u("inf", "infantry", "line", 6), atLimit)
assert(moved.ok, "6+2*6 movement: " .. tostring(moved.reason))
local over = ctx(u("inf", "infantry", "line", 7), { u("art", "artillery", "unlimbered", 2) })
assert(over.ok ~= false, "context itself must not decide the limit: " .. tostring(over.reason))
local overMove = LAB.moveFlow.prepare(LAB.move, step, u("inf", "infantry", "line", 7), over)
assert(not overMove.ok and overMove.kind == "choice",
    "7+2*6=19 must be a stacking violation: " .. tostring(overMove.reason))
print("PASS square: 12.9.2 +1 MP, 12.9.3/12.9.4.2 unlimbered artillery, 18.5.2 mixed 18-point cap")