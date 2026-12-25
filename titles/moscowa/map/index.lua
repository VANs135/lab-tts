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
-- Issue #166 F：水库／阻塞水线层。两个列名与取值都沿用地图编辑器的词汇
-- （05_地图编辑器 的补丁与 apply_patch.py）：water_class 是契约列 w 的导出名
-- （""/river/lake），water_kind 是判据列 wk（0 未标 / 1 格边河流 / 2 湖岸 /
-- 3 干河床 / 4 渡口 / 5 阻塞水线）。词表**只增不改**：2026-12-25 追加了
-- wk=5（blocked_waterline，阻塞水线），既有 0..4 的含义一字未动。
-- 阻塞水线**独立于湖线**：编辑器「水」页的「阻塞水线」画笔只写 wk=5、不写契约列 w，
-- 所以它既不是 lake 也不是 river；水库/湖岸水线仍走 wk=2（lake_shore）与 water_class=lake。
local waterFields = {"water_class","water_kind"}
local WKIND_NAME = {[0]="",[1]="hexside_river",[2]="lake_shore",[3]="dry_streambed",[4]="ford",
                    [5]="blocked_waterline"}

-- 对面格以图板格网为准。edges.csv 由 tools/rebuild_moscowa_map.py 按同一格网导出，
-- 所以 M.normalize 现在是不动点；这里仍按 (hex_a, side_a) 与格网 stagger 重算对面格，
-- 是为了挡住"外部出口件用错行偏移方向"的情况——那种表整表 hex_b/side_b 会差半格
-- （旧口径的实例：001.000 的 SE 被写成 002.001，009 列 120 条行间边整列缺失）。
-- 重算只换对面格；属性一律沿用原行，缺行不补值、方向字段对不上就留空，
-- 交由 crossing() 显式报缺。
-- STEP 表给出"未偏移行"的六向列差；某行被偏移半格时它的斜边整体挪半格：地图口径
-- （奇数行向东偏）把该行的 NE/NW 列号 +1、未偏移行的 SE/SW 列号 −1；偏移方向相反
-- （旧口径 offset=-0.5）时两组互换。判别式见 stepOf。
local STEP = {E={1,0},SE={1,1},SW={0,1},W={-1,0},NW={-1,-1},NE={0,-1}}
local edgeFields = {"road","path","rail","bridge","ferry","river","stream","slope"}
local dirFields = {"slope_up_hex","front_hex"}

local function stepOf(side, row, grid)
    local s = STEP[side]
    if not s then return nil end
    local dc, dr = s[1], s[2]
    local st = grid and grid.stagger
    if type(st) ~= "table" or not st.offset or st.offset == 0 or dr == 0 then
        return dc, dr
    end
    local sign = st.offset < 0 and -1 or 1
    local odd = (row % 2) == 1
    local parity = st.parity or "odd"
    local shifted = (parity == "odd" and odd) or (parity == "even" and not odd)
    if shifted == (sign > 0) then
        if dr < 0 then dc = dc + 1 end
    else
        if dr > 0 then dc = dc - 1 end
    end
    return dc, dr
end

-- other 是该行原本记录的对面格在新表里对应的格；只做"同一语义换格号"，
-- 认不出的方向直接清空，不猜。
local function makeEdge(h, s, b, sb, border, row0, other)
    local e = {hex_a=h, side_a=s, hex_b=b, side_b=sb, border=border}
    for _, k in ipairs(edgeFields) do
        e[k] = (row0 and row0[k]) or ""
    end
    -- 水线层是人工标注状态，逐字沿用，不按邻居或对称推。
    for _, k in ipairs(waterFields) do
        e[k] = (row0 and row0[k]) or ""
    end
    for _, k in ipairs(dirFields) do
        local v = (row0 and row0[k]) or ""
        if v ~= "" then
            if v == h or (row0 and v == row0.hex_a) then
                -- 方向指的是本格，保持
            elseif row0 and v == row0.hex_b then
                v = other or ""
            else
                v = ""
            end
        end
        e[k] = v
    end
    return e
end

--- 按格网重算每条边的对面格，返回 (hexRows, edgeRows)。
-- grid 无 stagger 时原样返回，行为与旧路径完全一致。
function M.normalize(hexRows, edgeRows, grid)
    local st = grid and grid.stagger
    if type(st) ~= "table" or not st.offset or st.offset == 0 then
        return hexRows, edgeRows
    end
    local cells = {}
    for _, r in ipairs(hexRows) do cells[r.hex] = r end
    local src = {}
    for _, r in ipairs(edgeRows) do
        if r.hex_a and r.side_a then src[r.hex_a .. "|" .. r.side_a] = r end
    end
    local out, order = {}, {}
    for h in pairs(cells) do order[#order + 1] = h end
    table.sort(order)
    for _, h in ipairs(order) do
        local cell = cells[h]
        if cell.on_map == "1" then
            local col, row = tonumber(h:sub(1, 3)), tonumber(h:sub(5, 7))
            for _, s in ipairs(sides) do
                local dc, dr = stepOf(s, row, grid)
                local b = string.format("%03d.%03d", col + dc, row + dr)
                local tgt = cells[b]
                if tgt == nil or tgt.on_map ~= "1" then
                    out[#out + 1] = makeEdge(h, s, "", "", "1", src[h .. "|" .. s], nil)
                elseif h < b then
                    local os = opposite[s]
                    local own = src[h .. "|" .. s]
                    local r0, other = own, b
                    if not r0 then
                        r0 = src[b .. "|" .. os]
                        other = h
                    end
                    out[#out + 1] = makeEdge(h, s, b, os, "0", r0, other)
                end
            end
        end
    end
    return hexRows, out
end

-- 水线层状态：把编辑器的词汇翻成“有没有标、算不算不通行”。
-- marked=false 一律表示**尚未标记**（未知），不是“确认没有”；词表外的值也报未标，
-- 并带上自己的 reason，绝不悄悄当成 0。
-- 水库／阻塞水线／湖岸／海／运河都不通行；格边河流、干河床、渡口不算不通行水线
-- （专规 4.3–4.8.3 由 rule 层按 river/stream 判，这里只给该层的事实）。
local function waterState(e)
    local class, kind = e.water_class, e.water_kind
    local classSet = type(class)=="string" and class~=""
    local kindSet = type(kind)=="number" and kind~=0
    if not classSet and not kindSet then
        return {marked=false, reason="edge_water_unmarked"}
    end
    local classBlocked, kindBlocked
    if classSet then
        if class=="lake" then classBlocked=true
        elseif class=="river" then classBlocked=false
        else return {marked=false, reason="edge_water_class_invalid", value=class} end
    end
    if kindSet then
        if kind==2 then kindBlocked=true
        -- 5 = blocked_waterline 阻塞水线（2026-12-25 追加的水类码，**独立于湖线**：
        -- 它只在判据列 wk 上，water_class 一般留空，所以不会与 lake 撞成矛盾）
        elseif kind==5 then kindBlocked=true
        elseif kind==1 or kind==3 or kind==4 then kindBlocked=false
        else return {marked=false, reason="edge_water_kind_invalid", value=kind} end
    end
    if classSet and kindSet and classBlocked~=kindBlocked then
        return {marked=false, reason="edge_water_conflict", class=class, kind=kind}
    end
    local blocked
    if classSet then blocked=classBlocked else blocked=kindBlocked end
    return {marked=true, blocked=blocked and true or false,
            class=class or "", kind=kind or 0, kind_name=WKIND_NAME[kind or 0] or ""}
end

local installMethods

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
        -- 水线层不在 numeric 里：它不参与 crossing() 的“数值字段齐全”检查，
        -- 未标的水线由水线层自己显式报缺。空/0 ＝ 尚未标记，转成 nil。
        for _,k in ipairs(waterFields) do
            local v=e[k]
            if v==nil or v=="" then e[k]=nil
            elseif k=="water_kind" then e[k]=tonumber(v) or v end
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
    return installMethods(map, cells, bySide, index, review)
end
-- 地图查询接口（exists/terrain/hexes/edge/neighbour/crossing/rawCrossing）。
-- M.new（CSV 路径）与 fromNormalizedPacked（构建期归一化的打包路径）共用同一份
-- 定义，保证两条路径的查询语义逐条一致。
installMethods = function(map, cells, bySide, index, review)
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
        local reviewed = type(proof)=="table" and type(proof.evidence)=="string"
            and proof.evidence~=""
        -- Issue #166 F：水库／阻塞水线层。标过的边由该层给出 blocked_waterline；
        -- 没标的边显式报缺（edge_water_unmarked），不把 0 当“确认没有”，也不批量
        -- 标“已核”。复核记录里的 blocked_waterline 仍是一条独立来源，两者必须一致。
        local water=waterState(e)
        local proofBlocked
        if type(proof)=="table" and type(proof.blocked_waterline)=="boolean" then
            proofBlocked=proof.blocked_waterline
        end
        if water.marked and proofBlocked~=nil and proofBlocked~=water.blocked then
            return {known=false,reason="edge_water_conflict",id=id,from=from,to=to,
                    water_class=water.class,water_kind=water.kind,
                    review_blocked_waterline=proofBlocked}
        end
        if not water.marked and proofBlocked==nil then
            return {known=false,reason=water.reason,id=id,from=from,to=to,
                    water_class=water.class,water_kind=water.kind}
        end
        local blocked_waterline
        if water.marked then blocked_waterline=water.blocked else blocked_waterline=proofBlocked end
        -- A reviewer must explicitly confirm all incomplete layers. No default zeros.
        if not reviewed then
            return {known=false,reason="edge_review_pending",id=id,from=from,to=to,
                    blocked_waterline=blocked_waterline,
                    water_class=water.class,water_kind=water.kind,
                    water_kind_name=water.kind_name}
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
        out.blocked_waterline=blocked_waterline
        out.water_class=water.class; out.water_kind=water.kind
        out.water_kind_name=water.kind_name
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
        -- 未标的水线层在这里**不出现**（nil），消费方不能把它读成 0。
        local water=waterState(e)
        if water.marked then
            out.blocked_waterline=water.blocked
            out.water_class=water.class
            out.water_kind=water.kind
            out.water_kind_name=water.kind_name
        else
            out.water_layer_missing=water.reason
        end
        return out
    end
    return map
end
function M.fromBundle(api,review)
    local hexes,err=api.csv("map/hexes.csv")
    if not hexes then return nil,err end
    local edges,why=api.csv("map/edges.csv")
    if not edges then return nil,why end
    local grid=api.titleBindings and api.titleBindings.grid
    local hexRows,edgeRows=M.normalize(hexes.rows,edges.rows,grid)
    return M.new(hexRows,edgeRows,review)
end
-- 盘面用的地图索引：build.py 把两张 CSV 预先摊成定长串，运行时按下标直取。
-- TTS 是纯解释器，逐字符解析 1.4MB CSV 会把主线程锁死一分钟以上，所以实机
-- 不能走 fromBundle。
-- 构建期归一化过的打包表（tools/build.py 在 bindings 有 grid.stagger 时写
-- normalized=1）：对面格已按格网重算，共享边只在字典序小的一侧出现一条（flag 1），
-- 出界侧是边界边（flag 0），不存在的格是 flag 9，坡度/正面朝向的 1/2 码已经指好。
-- 这里直接建最终索引，不再解码成行表、也不再跑 normalize()/M.new 的拷贝。
-- 动因：TTS 的 MoonSharp 逐字符 sub/tonumber 解 2.4 万条边 + normalize 要十几秒，
-- 拾起算子时首次懒建地图索引会把整桌卡住；这条路径只做一次 string.byte 批量取数。
function M.fromNormalizedPacked(p, review)
    local colMin, rowMin = p.colMin, p.rowMin
    local cols, rows = p.cols, p.rows
    local cellLen, edgeLen = p.cellLen, p.edgeLen
    local sidesP = p.sides
    local terrains = p.terrains or {}
    assert(type(cols) == "number" and type(rows) == "number"
        and type(cellLen) == "number" and type(edgeLen) == "number"
        and type(sidesP) == "table" and #sidesP == #sides, "packed map header invalid")
    local cellCount = cols * rows
    local cellStr, edgeStr = p.cells, p.edges
    assert(type(cellStr) == "string" and type(edgeStr) == "string", "packed map required")
    assert(#cellStr == cellCount * cellLen, "packed cell string width mismatch")
    assert(#edgeStr == cellCount * #sides * edgeLen, "packed edge string width mismatch")
    for i = 1, #sides do
        assert(sidesP[i] == sides[i], "packed side order mismatch")
    end
    review = review or {}
    local colText, rowText = {}, {}
    for i = 0, cols - 1 do colText[i] = string.format("%03d", colMin + i) end
    for i = 0, rows - 1 do rowText[i] = string.format("%03d", rowMin + i) end
    local nSides = #sides
    local stride = edgeLen * nSides
    local cells, bySide, index = {}, {}, {}
    local map = {sides = sides, edgeIndex = index, hexCount = 0, edgeCount = 0}
    for ci = 0, cols - 1 do
        local ctext = colText[ci]
        for ri = 0, rows - 1 do
            local at = ci * rows + ri
            local off = at * cellLen
            local flag = cellStr:byte(off + 1)
            assert(flag == 48 or flag == 49, "packed cell flag invalid")
            if flag == 49 then
                local ti = (cellStr:byte(off + 2) - 48) * 10 + (cellStr:byte(off + 3) - 48)
                assert(terrains[ti + 1], "packed terrain index invalid")
                local h = ctext .. "." .. rowText[ri]
                cells[h] = {
                    hex = h, col = colMin + ci, row = rowMin + ri,
                    terrain = terrains[ti + 1], sub = "", settlement = "",
                    settlement_name = "", terrain_zh = "", on_map = "1",
                }
                map.hexCount = map.hexCount + 1
            end
        end
    end
    for ci = 0, cols - 1 do
        local ctext = colText[ci]
        for ri = 0, rows - 1 do
            local base = (ci * rows + ri) * stride
            local here
            for si = 1, nSides do
                local off = base + (si - 1) * edgeLen
                local flag, c1, c2, r1, r2, r3, l1, l2, l3, l4, l5, l6, l7, l8,
                    up, fr, bd, wk, wc = edgeStr:byte(off + 1, off + 18)
                assert(flag == 48 or flag == 49 or flag == 57, "packed edge flag invalid")
                if flag ~= 57 then
                    if here == nil then here = ctext .. "." .. rowText[ri] end
                    local paired = flag == 49
                    local other, sideB = "", ""
                    if paired then
                        local bcol = (c1 - 48) * 10 + (c2 - 48)
                        local brow = (r1 - 48) * 100 + (r2 - 48) * 10 + (r3 - 48)
                        other = colText[bcol - colMin] .. "." .. rowText[brow - rowMin]
                        sideB = opposite[sides[si]]
                    end
                    local upc, frc = up - 48, fr - 48
                    local e = {
                        hex_a = here, side_a = sides[si],
                        hex_b = other, side_b = sideB,
                        road = l1 - 48, path = l2 - 48, rail = l3 - 48,
                        bridge = l4 - 48, ferry = l5 - 48, river = l6 - 48,
                        stream = l7 - 48, slope = l8 - 48,
                        slope_up_hex = upc == 1 and here or (upc == 2 and other or ""),
                        front_hex = frc == 1 and here or (frc == 2 and other or ""),
                        border = paired and "0" or "1",
                        water_kind = wk - 48,
                        water_class = wc == 49 and "river" or (wc == 50 and "lake" or nil),
                    }
                    if paired then
                        local id = here .. "|" .. other -- 归一化后 here 恒为字典序小的一侧
                        e.id = id
                        assert(not index[id], "duplicate shared edge")
                        index[id] = e
                        bySide[other .. "|" .. sideB] = e
                    end
                    local key = here .. "|" .. sides[si]
                    assert(not bySide[key], "duplicate hex side: " .. key)
                    bySide[key] = e
                    map.edgeCount = map.edgeCount + 1
                end
            end
        end
    end
    return installMethods(map, cells, bySide, index, review)
end
-- 旧格式打包表（没有构建期归一化）：解码成行表后仍走 normalize()+M.new。
-- 字段语义与 M.new 完全一致，两条打包路径与 CSV 路径逐条相同。
function M.fromPacked(p, review, grid)
    if type(p) == "table" and p.normalized == 1 then
        return M.fromNormalizedPacked(p, review)
    end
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
                    -- 水线层（#166 F）：第 18 位 wk、第 19 位 wc，与 CSV 路径同源；
                    -- 不带这两列的旧打包记录在这里会直接断言失败，不静默当未标。
                    local wk = tonumber(rec:sub(18, 18))
                    local wc = tonumber(rec:sub(19, 19))
                    assert(wk and wk >= 0 and wk <= 5, "packed water kind invalid")
                    assert(wc and wc >= 0 and wc <= 2, "packed water class invalid")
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
                        water_kind = tostring(wk),
                        water_class = ({ "", "river", "lake" })[wc + 1],
                    }
                end
            end
        end
    end
    local hexRows2,edgeRows2 = M.normalize(hexRows, edgeRows, grid)
    return M.new(hexRows2, edgeRows2, review)
end
return M
