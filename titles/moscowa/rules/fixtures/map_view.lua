-- 合成地图视图构造器（测试夹具用）：把 fixtures 的原始格/边数据装成与
-- `titles/moscowa/map/area.lua` **同形**的视图（`crossing(from, to)` 与 `terrain(hex)`），
-- 供 titles/moscowa/rules/ricochet.lua、redoubt.lua、assault.lua 的用例注入。
-- 只有结构数据与固定输入，不含作品地图资料；未登记的格边返回 known = false 且不给 slope（T21）。
local M = {}

-- raw = { hexes = { { hex, terrain, sub, settlement }, ... },
--         edges = { { a, b, slope, up, front, river, stream, bridge, ferry, road }, ... } }
function M.view(raw)
    assert(type(raw) == "table" and type(raw.hexes) == "table" and type(raw.edges) == "table",
        "raw hex and edge lists required")
    local view = { name = raw.name, note = raw.note }
    local terrain_idx = {}
    for _, h in ipairs(raw.hexes) do
        terrain_idx[h.hex] = {
            hex = h.hex, terrain = h.terrain, sub = h.sub, settlement = h.settlement, note = h.role,
        }
    end

    local edge_idx = {}
    for _, e in ipairs(raw.edges) do
        edge_idx[e.a .. "|" .. e.b] = e
        edge_idx[e.b .. "|" .. e.a] = e
    end
    view.raw = raw

    function view.terrain(hex) return terrain_idx[hex] end

    function view.hexes() return raw.hexes end

    function view.edge(from, to) return edge_idx[from .. "|" .. to] end

    function view.crossing(from, to)
        local e = edge_idx[from .. "|" .. to]
        if e == nil then
            return { known = false, from = from, to = to, reason = "格边未标" }
        end
        local slope = e.slope or 0
        local up = e.up
        return {
            known = true, from = from, to = to,
            slope = slope, steep = (slope == 2), gentle = (slope == 1), flat = (slope == 0),
            uphill = (up == to), downhill = (up == from),
            front = (e.front == to),
            bridge = e.bridge or 0, ferry = e.ferry or 0,
            river = e.river or 0, stream = e.stream or 0,
            direction_unmarked = (slope ~= 0 and up == nil),
        }
    end

    return view
end

return M
