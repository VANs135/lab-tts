-- Production map CSV adapter. Raw annotations are never treated as verified crossings.
local M = {}
local opposite = {E="W", W="E", SE="NW", NW="SE", SW="NE", NE="SW"}
local sides = {"E","SE","SW","W","NW","NE"}
local function copy(row)
    local out = {}
    for k,v in pairs(row or {}) do out[k]=v end
    return out
end
local function validHex(h) return type(h)=="string" and h:match("^%d%d%d%.%d%d%d$") ~= nil end
function M.edgeId(a,b)
    if not validHex(a) or not validHex(b) or a==b then return nil end
    if b<a then a,b=b,a end
    return a.."|"..b
end
local numeric = {"road","path","rail","bridge","ferry","river","stream","slope","border"}
function M.new(hexRows, edgeRows, review)
    assert(type(hexRows)=="table" and type(edgeRows)=="table", "map CSV rows required")
    review = review or {}
    local cells, bySide, index = {}, {}, {}
    local map = {sides=sides, edgeIndex=index, hexCount=0, edgeCount=0}
    for _,r in ipairs(hexRows) do
        assert(validHex(r.hex) and not cells[r.hex], "invalid/duplicate hex: "..tostring(r.hex))
        cells[r.hex]=copy(r)
        map.hexCount=map.hexCount+1
    end
    local function put(h,side,edge)
        local key=h.."|"..side
        assert(not bySide[key], "duplicate hex side: "..key)
        bySide[key]=edge
    end
    for _,r in ipairs(edgeRows) do
        assert(cells[r.hex_a] and opposite[r.side_a], "invalid edge A")
        local e=copy(r)
        for _,k in ipairs(numeric) do
            if e[k]~="" then e[k]=tonumber(e[k]) else e[k]=nil end
        end
        if r.hex_b and r.hex_b~="" then
            assert(cells[r.hex_b] and r.side_b==opposite[r.side_a], "invalid edge B")
            e.id=M.edgeId(r.hex_a,r.hex_b)
            assert(e.id and not index[e.id], "duplicate shared edge")
            index[e.id]=e
            put(r.hex_b,r.side_b,e)
        else
            assert(e.border==1, "unpaired non-border edge")
        end
        put(r.hex_a,r.side_a,e)
        map.edgeCount=map.edgeCount+1
    end
    function map.exists(h) return cells[h]~=nil and cells[h].on_map=="1" end
    function map.terrain(h)
        if not map.exists(h) or cells[h].terrain=="" then return nil end
        return copy(cells[h])
    end
    function map.hexes()
        local out={}
        for h in pairs(cells) do if map.exists(h) then out[#out+1]=h end end
        table.sort(out); return out
    end
    function map.edge(h,s)
        local e=bySide[h.."|"..s]
        return e and copy(e) or nil
    end
    function map.neighbour(h,s)
        local e=bySide[h.."|"..s]
        if not e or not e.id then return nil end
        return e.hex_a==h and e.hex_b or e.hex_a
    end
    function map.crossing(from,to)
        local id=M.edgeId(from,to)
        local e=id and index[id]
        if not e or not map.exists(from) or not map.exists(to) then
            return {known=false,reason="edge_missing",from=from,to=to}
        end
        local proof=review[id]
        -- A reviewer must explicitly confirm all incomplete layers, including the
        -- not-yet-exported reservoir/blocked-waterline layer. No default zeros.
        if type(proof)~="table" or type(proof.evidence)~="string" or proof.evidence==""
            or proof.blocked_waterline~=false then
            return {known=false,reason="edge_review_pending",id=id,from=from,to=to}
        end
        for _,k in ipairs(numeric) do
            if type(e[k])~="number" or e[k]<0 then
                return {known=false,reason="edge_field_missing",id=id,field=k}
            end
        end
        if e.slope>2 or e.road>2 or (e.slope>0 and e.slope_up_hex~=from and e.slope_up_hex~=to)
            or (e.front_hex and e.front_hex~="" and e.front_hex~=from and e.front_hex~=to) then
            return {known=false,reason="edge_direction_missing_or_invalid",id=id}
        end
        local out=copy(e)
        out.known=true; out.from=from; out.to=to
        out.side=e.hex_a==from and e.side_a or e.side_b
        out.road=e.road==1 and 1 or 0
        out.path=(e.road==2 or e.path==1) and 1 or 0
        out.steep=e.slope==2; out.gentle=e.slope==1; out.flat=e.slope==0
        out.uphill=e.slope_up_hex==to; out.downhill=e.slope_up_hex==from
        out.front=e.front_hex==to
        return out
    end
    -- 原始边标注：只确认两个格都在图上、边已配对、数值字段齐全，不看复核签名。
    -- 给盘面高亮这类辅助消费方用，不替代 crossing() 的正式结算入口。
    function map.rawCrossing(from,to)
        local id=M.edgeId(from,to)
        local e=id and index[id]
        if not e then return nil end
        if not map.exists(from) or not map.exists(to) then return nil end
        local out={ok=true,id=id,from=from,to=to}
        for _,k in ipairs(numeric) do
            local v=e[k]
            if type(v)=="number" and v>=0 then out[k]=v end
        end
        out.uphill=e.slope_up_hex==to
        out.downhill=e.slope_up_hex==from
        out.side=e.hex_a==from and e.side_a or e.side_b
        return out
    end
    return map
end
function M.fromBundle(api,review)
    local hexes,err=api.csv("map/hexes.csv")
    if not hexes then return nil,err end
    local edges,why=api.csv("map/edges.csv")
    if not edges then return nil,why end
    return M.new(hexes.rows,edges.rows,review)
end
-- 盘面用的地图索引：build.py 把两张 CSV 预先摊成定长串，运行时按下标直取。
-- TTS 是纯解释器，逐字符解析 1.4MB CSV 会把主线程锁死一分钟以上，所以实机
-- 不能走 fromBundle。这里只做解码，字段语义与 M.new 完全一致，最后仍交给
-- M.new 建索引，保证 exists/terrain/crossing 与 CSV 路径逐条相同。
function M.fromPacked(p, review)
    local packedFields = {"road","path","rail","bridge","ferry","river","stream","slope"}
    assert(type(p) == "table" and type(p.cells) == "string" and type(p.edges) == "string",
        "packed map required")
    local colMin, rowMin = p.colMin, p.rowMin
    local cols, rows = p.cols, p.rows
    local cellLen, edgeLen = p.cellLen, p.edgeLen
    local sidesP = p.sides
    local terrains = p.terrains or {}
    assert(type(cols) == "number" and type(rows) == "number"
        and type(cellLen) == "number" and type(edgeLen) == "number"
        and type(sidesP) == "table" and #sidesP == #sides, "packed map header invalid")
    local cellCount = cols * rows
    assert(#p.cells == cellCount * cellLen, "packed cell string width mismatch")
    assert(#p.edges == cellCount * #sides * edgeLen, "packed edge string width mismatch")
    for i = 1, #sides do
        assert(sidesP[i] == sides[i], "packed side order mismatch")
    end
    local colText, rowText = {}, {}
    for i = 0, cols - 1 do colText[i] = string.format("%03d", colMin + i) end
    for i = 0, rows - 1 do rowText[i] = string.format("%03d", rowMin + i) end
    local hexOf = {}
    for ci = 0, cols - 1 do
        for ri = 0, rows - 1 do
            hexOf[ci * rows + ri] = colText[ci] .. "." .. rowText[ri]
        end
    end
    local hexRows, edgeRows = {}, {}
    for ci = 0, cols - 1 do
        for ri = 0, rows - 1 do
            local at = ci * rows + ri
            local off = at * cellLen
            local flag = p.cells:sub(off + 1, off + 1)
            assert(flag == "0" or flag == "1", "packed cell flag invalid")
            if flag == "1" then
                local ti = tonumber(p.cells:sub(off + 2, off + 3))
                assert(ti and terrains[ti + 1], "packed terrain index invalid")
                hexRows[#hexRows + 1] = {
                    hex = hexOf[at], col = colMin + ci, row = rowMin + ri,
                    terrain = terrains[ti + 1], sub = "", settlement = "",
                    settlement_name = "", terrain_zh = "", on_map = "1",
                }
            end
        end
    end
    for ci = 0, cols - 1 do
        for ri = 0, rows - 1 do
            local at = ci * rows + ri
            local here = hexOf[at]
            local slot = at * #sides
            for si = 1, #sides do
                local off = (slot + si - 1) * edgeLen
                local rec = p.edges:sub(off + 1, off + edgeLen)
                local flag = tonumber(rec:sub(1, 1))
                assert(flag ~= nil, "packed edge flag invalid")
                if flag == 0 or flag == 1 then
                    -- 0 = 该格单侧的边界边；1 = 共享边的低格侧（只从这侧生成一次）。
                    local paired = flag == 1
                    local bcol = tonumber(rec:sub(2, 3))
                    local brow = tonumber(rec:sub(4, 6))
                    local other = ""
                    if paired then
                        assert(bcol and brow, "packed edge neighbour invalid")
                        other = string.format("%03d.%03d", bcol, brow)
                    end
                    local fields = {}
                    for fi = 1, 8 do
                        fields[packedFields[fi]] = tostring(tonumber(rec:sub(6 + fi, 6 + fi)))
                    end
                    local up, front = tonumber(rec:sub(15, 15)), tonumber(rec:sub(16, 16))
                    local function sourceCode(code)
                        if code == 1 then return here end
                        if code == 2 then return other end
                        return ""
                    end
                    edgeRows[#edgeRows + 1] = {
                        hex_a = here, side_a = sides[si],
                        hex_b = other, side_b = paired and opposite[sides[si]] or "",
                        road = fields.road, path = fields.path, rail = fields.rail,
                        bridge = fields.bridge, ferry = fields.ferry, river = fields.river,
                        stream = fields.stream, slope = fields.slope,
                        slope_up_hex = sourceCode(up), front_hex = sourceCode(front),
                        border = tostring(tonumber(rec:sub(17, 17))),
                    }
                end
            end
        end
    end
    return M.new(hexRows, edgeRows, review)
end
return M
