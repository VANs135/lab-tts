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
    return map
end
function M.fromBundle(api,review)
    local hexes,err=api.csv("map/hexes.csv")
    if not hexes then return nil,err end
    local edges,why=api.csv("map/edges.csv")
    if not edges then return nil,why end
    return M.new(hexes.rows,edges.rows,review)
end
return M
