-- 地图样区接口：固定输入 -> 明确输出。供 T14/T15/T21 用例与地图库消费者复用。
-- 未知格边返回 known = false，并**不给出** slope，避免调用方把未标当平地（T21）。
local Fx = dofile("titles/moscowa/map/fixtures/sample_area.lua")
local M = {}

local OPP, STEP = Fx.opposite, Fx.step

local function split(h)
    local c, r = string.match(h, "^(%d+)%.(%d+)$")
    if not c then return nil end
    return tonumber(c), tonumber(r)
end

local function join(c, r) return string.format("%03d.%03d", c, r) end

function M.neighbour(hex, side)
    local c, r = split(hex)
    local s = STEP[side]
    if not c or not s then return nil end
    return join(c + s[1], r + s[2])
end

-- 每条样区边按 (格|边) 双向登记
local idx = {}
for _, e in ipairs(Fx.edges) do
    idx[e.hex_a .. "|" .. e.side_a] = e
    if e.hex_b and e.hex_b ~= "" then
        idx[e.hex_b .. "|" .. OPP[e.side_a]] = e
    end
end

function M.hexes() return Fx.hexes end

-- 格地形视图：格号 → { terrain, sub, settlement, ... }；未登记的格返回 nil。
-- 未知不等于平地（T21）：调用方拿到 nil 必须报缺，不得当作 Clear。
local terrain_idx = {}
for _, h in ipairs(Fx.hexes) do
    terrain_idx[h.hex] = {
        hex = h.hex, terrain = h.terrain, sub = h.sub, settlement = h.settlement,
        note = h.role,
    }
end

function M.terrain(hex) return terrain_idx[hex] end

-- 原始记录（含方向性属性）；未标返回 nil
function M.edge(hex, side) return idx[hex .. "|" .. side] end

-- 从 from 跨向 to：坡种、上下坡方向、工事正面、桥渡，以及是否已知
function M.crossing(from, to)
    local side
    for s in pairs(STEP) do
        if M.neighbour(from, s) == to then side = s end
    end
    if not side then return { known = false, from = from, to = to, reason = "两格不相邻" } end
    local e = M.edge(from, side)
    if not e then
        return { known = false, from = from, to = to, side = side, reason = "格边未标" }
    end
    local slope = e.slope or 0
    local up = e.slope_up_hex
    return {
        known = true, from = from, to = to, side = side,
        slope = slope, steep = (slope == 2), gentle = (slope == 1), flat = (slope == 0),
        uphill = (up == to), downhill = (up == from),
        front = (e.front_hex == to),
        bridge = e.bridge or 0, ferry = e.ferry or 0,
        river = e.river or 0, stream = e.stream or 0,
    }
end

-- 一次进攻：逐名攻方给出穿越结果，并汇总"全体/部分跨陡坡"；未知格边单独列出
function M.attack(defender, attackers)
    local per, unknown, steep = {}, {}, 0
    for i, a in ipairs(attackers) do
        local c = M.crossing(a.hex or a, defender)
        per[i] = c
        if not c.known then unknown[#unknown + 1] = c end
        if c.steep then steep = steep + 1 end
    end
    local n = #attackers
    return {
        per_attacker = per, unknown = unknown, total = n, steep_count = steep,
        any_steep = steep > 0,
        all_steep = (n > 0 and steep == n),
        any_unknown = (#unknown > 0),
    }
end

-- 剧本覆盖：基础库不动，按剧本与日期得到生效值（专规 8.1.2/4.8.1 同类做法）
function M.scenario(id) return dofile("titles/moscowa/scenarios/" .. id .. ".lua") end

local function same_edge(o, hex, side)
    if o.hex_a == hex and o.side_a == side then return true end
    local partner = M.neighbour(o.hex_a, o.side_a)
    return (partner == hex and OPP[o.side_a] == side)
end

function M.effective(hex, side, scenario_id, date)
    local e = M.edge(hex, side)
    if not e then return nil end
    local out = {}
    for k, v in pairs(e) do out[k] = v end
    out.scenario = scenario_id or "base"
    if scenario_id then
        local sc = M.scenario(scenario_id)
        for _, o in ipairs(sc.overrides or {}) do
            local in_time = (not o.from_date) or (date and date >= o.from_date)
            if in_time and same_edge(o, hex, side) then
                for k, v in pairs(o.set or {}) do out[k] = v end
                out.overridden_by = sc.id
            end
        end
    end
    return out
end

return M
