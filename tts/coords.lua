-- 坐标换算：TTS 世界坐标 -> 图板图像坐标 -> 格号（T19 / 架构「数据与保存」）。
-- 纯 Lua，不读 TTS 全局对象。图板用至少三个不共线的同名格心建立仿射变换；
-- 拼缝两侧共用同一套图面格网，因此跨缝邻格与普通邻格走同一条路径。
local M = {}

M.SIDES = { "E", "SE", "SW", "W", "NW", "NE" }
M.STEP = {
    E = { 1, 0 },
    SE = { 1, 1 },
    SW = { 0, 1 },
    W = { -1, 0 },
    NW = { -1, -1 },
    NE = { 0, -1 },
}
M.OPPOSITE = { E = "W", W = "E", SE = "NW", NW = "SE", SW = "NE", NE = "SW" }

local function fail(reason)
    return { ok = false, reason = reason }
end

local function finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function copyGrid(g)
    assert(type(g) == "table", "grid constants required")
    for _, key in ipairs({ "ox", "oy", "col", "row" }) do
        assert(finite(g[key]), "grid." .. key .. " must be a number")
    end
    assert(g.col > 0 and g.row > 0, "grid spacing must be positive")
    return g
end

function M.parseHex(hex)
    if type(hex) ~= "string" then
        return nil
    end
    local c, r = string.match(hex, "^(%d+)%.(%d+)$")
    if not c then
        return nil
    end
    return tonumber(c), tonumber(r)
end

function M.formatHex(col, row)
    if not finite(col) or not finite(row) or col % 1 ~= 0 or row % 1 ~= 0 then
        return nil
    end
    if col < 0 or row < 0 or col > 999 or row > 999 then
        return nil
    end
    return string.format("%03d.%03d", col, row)
end

function M.inGrid(col, row, g)
    if not finite(col) or not finite(row) then
        return false
    end
    local minC = g.colMin or 0
    local maxC = g.colMax or 999
    local minR = g.rowMin or 0
    local maxR = g.rowMax or 999
    return col >= minC and col <= maxC and row >= minR and row <= maxR
end

-- 图面像素坐标（底图左上为原点，y 向下）。
-- 真实六角图板相邻行错开半格（下方 SE/SW 两个邻格才与正下方等距），
-- 用 g.stagger = { parity = "odd"|"even", offset = <列宽的比例> } 描述。
function M.center(col, row, g)
    copyGrid(g)
    local x = g.ox + g.col * col
    local st = g.stagger
    if type(st) == "table" and st.offset and st.offset ~= 0 then
        local parity = st.parity or "odd"
        local odd = (row % 2) == 1
        if (parity == "odd" and odd) or (parity == "even" and not odd) then
            x = x + st.offset * g.col
        end
    end
    return x, g.oy - g.row * row
end

-- 接受 hex 字符串或 (col, row)。
function M.hexCenter(hexOrCol, rowOrGrid, maybeGrid)
    local col, row, g, opts
    if type(hexOrCol) == "string" then
        col, row = M.parseHex(hexOrCol)
        g = rowOrGrid
    else
        col, row, g = hexOrCol, rowOrGrid, maybeGrid
    end
    if not col or not row or type(g) ~= "table" then
        return nil
    end
    local x, y = M.center(col, row, g)
    return { x = x, y = y }
end

-- 斜向邻格的列差随行偏移方向变化：错位图里从"偏移行"出发与从"不偏移行"
-- 出发，SE/SW 与 NE/NW 的列差各差一格。M.STEP 是"偏移行向东偏半格"（地图口径）
-- 的符号表，不改 M.STEP 本身（area.lua 等仍用它）；有 stagger 时在此按行与
-- 偏移方向修正列差：
--   * 偏移行向东（offset > 0）时，M.STEP 直接成立（SE/SW 各 +1 列）；
--   * 偏移行向西（offset < 0）时，斜向列差整体反号（NE/NW 各 +1 列）；
--   * 不偏移行与偏移行相反。
-- 判别式就是上面两条：shifted ~= (sign > 0) 时把 dr>0 的斜向列差减 1。
-- offset < 0（奇数行左偏的旧口径）下逐值等于改动前的行为，向东偏移才是新分支。
local function staggerSign(g)
    local st = g and g.stagger
    if type(st) ~= "table" or not st.offset or st.offset == 0 then
        return nil
    end
    return (st.offset < 0) and -1 or 1
end

local function isShiftedRow(row, g)
    local st = g and g.stagger
    if type(st) ~= "table" or not st.offset or st.offset == 0 then
        return false
    end
    local odd = (row % 2) == 1
    return (st.parity or "odd") == "odd" and odd or (st.parity == "even" and not odd)
end

-- 返回 { dcol, drow }：side 在 (row, g) 处实际生效的步长。
function M.step(side, row, g)
    local s = M.STEP[side]
    if not s then
        return nil
    end
    local dc, dr = s[1], s[2]
    local sign = staggerSign(g)
    if not sign or dr == 0 then
        return { dc, dr }
    end
    if isShiftedRow(row, g) == (sign > 0) then
        if dr < 0 then
            dc = dc + 1
        end
    else
        if dr > 0 then
            dc = dc - 1
        end
    end
    return { dc, dr }
end

function M.neighbor(hex, side, g)
    local col, row = M.parseHex(hex)
    local step = M.step(side, row, g)
    if not col or not step then
        return nil
    end
    local c, r = col + step[1], row + step[2]
    if g and not M.inGrid(c, r, g) then
        return nil
    end
    return M.formatHex(c, r)
end

function M.adjacent(a, b, g)
    if not M.parseHex(a) or not M.parseHex(b) then
        return false
    end
    for _, side in ipairs(M.SIDES) do
        if M.neighbor(a, side, g) == b then
            return true
        end
    end
    return false
end

-- 只求格距时不展开整张地图。将行偏移转换成轴坐标，三轴差的
-- 最大绝对值即无障碍最短步数。实际移动、退路预览仍用 route。
function M.distance(from, to, g)
    local x, y = M.parseHex(from)
    local u, v = M.parseHex(to)
    if not x or not u or (g and (not M.inGrid(x,y,g) or not M.inGrid(u,v,g))) then
        return nil
    end
    local dx, dy = u-x, v-y
    local sign = staggerSign(g)
    if sign then
        local offset = (isShiftedRow(v,g) and sign or 0) - (isShiftedRow(y,g) and sign or 0)
        dx = dx + (dy + offset) / 2
    end
    return math.max(math.abs(dx), math.abs(dy), math.abs(dx-dy))
end

-- 端点之间的最短相邻格序列（含起止格），用于拖远时预览路线。
function M.route(from, to, g, opts)
    local fc, fr = M.parseHex(from)
    local tc, tr = M.parseHex(to)
    if not fc or not tc then
        return fail("invalid hex")
    end
    if (g and not M.inGrid(fc, fr, g)) or (g and not M.inGrid(tc, tr, g)) then
        return fail("hex outside map")
    end
    if from == to then
        return { ok = true, route = { from }, steps = 0 }
    end
    local limit = opts and opts.maxVisited or 20000
    local queue = { from }
    local head = 1
    local parent = { [from] = false }
    local visited = 1
    while head <= #queue do
        local cur = queue[head]
        head = head + 1
        for _, side in ipairs(M.SIDES) do
            local nxt = M.neighbor(cur, side, g)
            if nxt and parent[nxt] == nil then
                parent[nxt] = cur
                if nxt == to then
                    local rev = { to }
                    local p = cur
                    while p do
                        rev[#rev + 1] = p
                        p = parent[p]
                    end
                    local out = {}
                    for i = #rev, 1, -1 do
                        out[#out + 1] = rev[i]
                    end
                    return { ok = true, route = out, steps = #out - 1 }
                end
                visited = visited + 1
                if visited > limit then
                    return fail("route search limit exceeded")
                end
                queue[#queue + 1] = nxt
            end
        end
    end
    return fail("no route")
end

local function nearestHex(x, y, g)
    local fc = (x - g.ox) / g.col
    local fr = (g.oy - y) / g.row
    local c0 = math.floor(fc + 0.5)
    local r0 = math.floor(fr + 0.5)
    local best, second
    for dc = -1, 1 do
        for dr = -1, 1 do
            local c, r = c0 + dc, r0 + dr
            if M.inGrid(c, r, g) then
                local cx, cy = M.center(c, r, g)
                local d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy))
                local item = { col = c, row = r, cx = cx, cy = cy, d = d, hex = M.formatHex(c, r) }
                if not best or d < best.d then
                    second = best
                    best = item
                elseif not second or d < second.d then
                    second = item
                end
            end
        end
    end
    return best, second
end

local function outsideGrid(best, g, opts)
    local limit = opts.maxDistance or g.maxDistance
        or math.sqrt((g.col / 2) ^ 2 + (g.row / 2) ^ 2)
    return best.d > limit + 1e-6
end

-- 图面像素坐标 -> 格号。接近格边（到两个格心距离几乎相等）时标 ambiguous，
-- 由适配器返回预览让玩家确认，不自动猜一个格。
function M.hexAtImage(x, y, g, opts)
    copyGrid(g)
    if not finite(x) or not finite(y) then
        return fail("image point required")
    end
    opts = opts or {}
    local best, second = nearestHex(x, y, g)
    if not best then
        return fail("outside map")
    end
    if outsideGrid(best, g, opts) then
        return {
            ok = false,
            reason = "outside map",
            outside = true,
            nearest = best.hex,
            distance = best.d,
        }
    end
    local tolerance = opts.edgeTolerance
    if tolerance == nil then
        tolerance = g.edgeTolerance
    end
    if tolerance == nil then
        tolerance = 1e-6
    end
    local ambiguous = second ~= nil and (second.d - best.d) <= tolerance
    local candidates = { best.hex }
    if second then
        candidates[#candidates + 1] = second.hex
    end
    return {
        ok = true,
        hex = best.hex,
        col = best.col,
        row = best.row,
        cx = best.cx,
        cy = best.cy,
        distance = best.d,
        ambiguous = ambiguous,
        candidates = candidates,
    }
end

-- 落点压在一条格边上（到两个相邻格心的距离几乎相等）＝ 两格阵型。
-- 盘面口径：算子摆在格边上就是跨这两格的阵型，再往长里摆就靠延展标记。
-- spanTolerance 是"两格距离差"的绝对容差（图像像素），默认取列宽的六分之一：
-- 摆格心时 |d1-d2| = 格宽，摆边中点时 |d1-d2| = 0。实盘 732 枚在盘算子实测，
-- 距离差中位数 105.6px、p1 71.1px，只有刻意压格边的才会掉到 20px 以内，
-- 所以六分之一格既能认住刻意的跨格摆法，又不会把没摆正的算子误判成两格。
function M.spanAtImage(x, y, g, opts)
    copyGrid(g)
    if not finite(x) or not finite(y) then
        return fail("image point required")
    end
    opts = opts or {}
    local best, second = nearestHex(x, y, g)
    -- 图外预备区也可能与边缘两格等距，不能因此把预备队当成跨格横队。
    if not best or not second or outsideGrid(best, g, opts) then
        return nil
    end
    local tol = opts.spanTolerance or g.spanTolerance or (g.col / 6)
    if second.d - best.d > tol then
        return nil
    end
    if not M.adjacent(best.hex, second.hex, g) then
        return nil
    end
    local side
    for _, s in ipairs(M.SIDES) do
        if M.neighbor(best.hex, s, g) == second.hex then
            side = s
            break
        end
    end
    if not side then
        return nil
    end
    return {
        ok = true,
        a = best.hex,
        b = second.hex,
        side = side,
        cells = { best.hex, second.hex },
        image = { x = x, y = y },
        offset = second.d - best.d,
    }
end

function M.spanAtWorld(world, tf, g, opts)
    local img = M.worldToImage(world, tf)
    if not img then
        return nil
    end
    local span = M.spanAtImage(img.x, img.y, g, opts)
    if not span then
        return nil
    end
    span.world = { x = world.x, z = world.z }
    return span
end

local function solve3(A, b)
    local m = {
        { A[1][1], A[1][2], A[1][3], b[1] },
        { A[2][1], A[2][2], A[2][3], b[2] },
        { A[3][1], A[3][2], A[3][3], b[3] },
    }
    for col = 1, 3 do
        local pivot = col
        for row = col + 1, 3 do
            if math.abs(m[row][col]) > math.abs(m[pivot][col]) then
                pivot = row
            end
        end
        if math.abs(m[pivot][col]) < 1e-14 then
            return nil
        end
        if pivot ~= col then
            m[col], m[pivot] = m[pivot], m[col]
        end
        local d = m[col][col]
        for j = col, 4 do
            m[col][j] = m[col][j] / d
        end
        for row = 1, 3 do
            if row ~= col then
                local f = m[row][col]
                for j = col, 4 do
                    m[row][j] = m[row][j] - f * m[col][j]
                end
            end
        end
    end
    return { m[1][4], m[2][4], m[3][4] }
end

-- 至少三个不共线锚点。anchor = { hex = "034.060", world = {x=, z=} }
-- 或 { image = {x=, y=}, world = {x=, z=} }。返回图面坐标 -> 世界坐标的仿射变换。
function M.affine(anchors, g, opts)
    copyGrid(g)
    if type(anchors) ~= "table" or #anchors < 3 then
        return fail("at least three anchors required")
    end
    local pts = {}
    for i, a in ipairs(anchors) do
        assert(type(a) == "table", "anchor required")
        local u, v
        if a.hex then
            local c = M.hexCenter(a.hex, g)
            if not c then
                return fail("invalid anchor hex " .. tostring(a.hex))
            end
            u, v = c.x, c.y
        elseif type(a.image) == "table" then
            u, v = a.image.x, a.image.y
        end
        local w = a.world
        if not finite(u) or not finite(v) or type(w) ~= "table" or not finite(w.x) or not finite(w.z) then
            return fail("anchor " .. i .. " needs image/hex and world {x,z}")
        end
        pts[#pts + 1] = { u = u, v = v, x = w.x, z = w.z }
    end

    -- 至少存在一个面积非零的三点组，避免三点共线时得到伪变换。
    local maxArea = 0
    local minU, maxU, minV, maxV = pts[1].u, pts[1].u, pts[1].v, pts[1].v
    for i = 1, #pts do
        minU, maxU = math.min(minU, pts[i].u), math.max(maxU, pts[i].u)
        minV, maxV = math.min(minV, pts[i].v), math.max(maxV, pts[i].v)
    end
    for i = 1, #pts - 2 do
        for j = i + 1, #pts - 1 do
            for k = j + 1, #pts do
                local area = math.abs(
                    (pts[j].u - pts[i].u) * (pts[k].v - pts[i].v)
                    - (pts[k].u - pts[i].u) * (pts[j].v - pts[i].v))
                if area > maxArea then
                    maxArea = area
                end
            end
        end
    end
    local extent = math.max(1, maxU - minU) * math.max(1, maxV - minV)
    if maxArea <= 1e-9 * extent then
        return fail("anchors are collinear")
    end

    -- 最小二乘正规方程：超定锚点时也能用。
    local S = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }
    local bx, bz = { 0, 0, 0 }, { 0, 0, 0 }
    for _, p in ipairs(pts) do
        local f = { p.u, p.v, 1 }
        for r = 1, 3 do
            for c = 1, 3 do
                S[r][c] = S[r][c] + f[r] * f[c]
            end
            bx[r] = bx[r] + f[r] * p.x
            bz[r] = bz[r] + f[r] * p.z
        end
    end
    local sx = solve3(S, bx)
    local sz = solve3(S, bz)
    if not sx or not sz then
        return fail("anchors are degenerate")
    end
    local a, b, c = sx[1], sx[2], sx[3]
    local d, e, f = sz[1], sz[2], sz[3]
    local det = a * e - b * d
    local eps = opts and opts.epsilon or 1e-12
    if math.abs(det) <= eps then
        return fail("anchors do not span a plane")
    end
    local maxResidual = 0
    for _, p in ipairs(pts) do
        local gx = a * p.u + b * p.v + c
        local gz = d * p.u + e * p.v + f
        local res = math.sqrt((gx - p.x) * (gx - p.x) + (gz - p.z) * (gz - p.z))
        if res > maxResidual then
            maxResidual = res
        end
    end
    return {
        ok = true,
        a = a, b = b, c = c,
        d = d, e = e, f = f,
        determinant = det,
        imageToWorldDet = det,
        residuals = maxResidual,
        anchors = #pts,
    }
end

function M.imageToWorld(image, tf)
    if not tf or not tf.ok then
        return nil
    end
    local x = image.x or image[1]
    local y = image.y or image[2]
    if not finite(x) or not finite(y) then
        return nil
    end
    -- 图板被非等比拼接时（如上下两块扫描图排版高度不一致），单一仿射不够，
    -- 允许调用方给分段映射：tf.imageToWorld({x=,y=}) -> {x=,z=}。
    if type(tf.imageToWorld) == "function" then
        local p = tf.imageToWorld({ x = x, y = y })
        if type(p) ~= "table" or not finite(p.x) or not finite(p.z) then
            return nil
        end
        return { x = p.x, z = p.z }
    end
    return {
        x = tf.a * x + tf.b * y + tf.c,
        z = tf.d * x + tf.e * y + tf.f,
    }
end

function M.worldToImage(world, tf)
    if not tf or not tf.ok or type(world) ~= "table" then
        return nil
    end
    local x, z = world.x, world.z
    if not finite(x) or not finite(z) then
        return nil
    end
    if type(tf.worldToImage) == "function" then
        local p = tf.worldToImage({ x = x, z = z })
        if type(p) ~= "table" or not finite(p.x) or not finite(p.y) then
            return nil
        end
        return { x = p.x, y = p.y }
    end
    local det = tf.determinant or (tf.a * tf.e - tf.b * tf.d)
    if not finite(det) or math.abs(det) < 1e-14 then
        return nil
    end
    local dx, dz = x - tf.c, z - tf.f
    return {
        x = (tf.e * dx - tf.b * dz) / det,
        y = (-tf.d * dx + tf.a * dz) / det,
    }
end

-- 世界坐标 -> 图板局部（图面像素）-> 格号。
function M.worldToHex(world, tf, g, opts)
    local img = M.worldToImage(world, tf)
    if not img then
        return fail("transform required")
    end
    local res = M.hexAtImage(img.x, img.y, g, opts)
    if not res.ok then
        return res
    end
    res.image = img
    res.world = { x = world.x, z = world.z }
    return res
end

return M
