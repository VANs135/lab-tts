-- 盘面姿态读取：从 TTS 物件的朝向（rotation）、面（flip）与同格标记推出 LAB 的阵型与朝向。
-- 纯函数，不碰 _G、不读作品路径；TTS 侧的取物件与取标记在 tts/assembly.lua。
--
-- 规则依据（core/an_xxx/rules/LAB核心规则_中文.md，行号为该文件）：
--   1041  纵队/通用阵型/行军队列 → 棋子顶端朝一条格边；横队/散兵 → 朝格角；混乱/PGD/方阵 → 全方位。
--   1059  同一格朝向由最上方战斗单位决定；「朝向不明确的单位应视为处于纵队阵型」。
--   531   5.3.4 方阵把方阵标记置于单位之上。
--   1395  12.2.2 通用阵型是移入某些地形时自动进入的非自愿阵型。
--   1531  12.4.1 纵队朝一条格边。
--   1599  12.6.3 横队朝格角。
--   1669  12.7.1 通用阵型面向一条格边。
--   1689  12.8  行军队列由标记标示（本图包未见该标记物件，名字表留空即不判）。
--   1697  12.8.1 行军队列有正面格与背面格。
--   1735  12.9.1 方阵六条正面格边、全方位。
--   1835  12.10 段首：散兵没有信息标记，改为把棋子翻面放置、使其具体面朝上。
--   1845  12.10.1 散兵始终面向格角。
--   3041  18.2 炮兵只有挂车/放列两种自愿阵型。
--   3043  18.2 挂车以通用面朝上部署；放列以具体面（火炮面）朝上部署。
--
-- 几何口径：与 tts/coords.lua 的 neighbor 同一套 side 命名，实机在奇数行与偶数行各测一次，
-- 六向一致（世界方位角 atan2(z, x)，0° = 图面右 / +x，90° = 图面上 / +z）：
--   E=0  SE=60  SW=120  W=180  NW=240  NE=300；顶点（格角）落在 30/90/150/210/270/330。
-- 棋子顶端方向取 rotation 的局部 -z：TTS 的旋转顺序为 YXZ，
--   顶端水平分量 x = -cos(rx)·sin(ry)，z = -cos(rx)·cos(ry)；
--   法线 y = cos(rz)·cos(rx)，小于 0 即具体面（背面）朝上。
local M = {}

M.SIDE_DEG = { E = 0, SE = 60, SW = 120, W = 180, NW = 240, NE = 300 }
M.ORDER = { "E", "SE", "SW", "W", "NW", "NE" }
M.VERTEX_EDGES = {
    [30] = { "E", "SE" },
    [90] = { "SE", "SW" },
    [150] = { "SW", "W" },
    [210] = { "W", "NW" },
    [270] = { "NW", "NE" },
    [330] = { "NE", "E" },
}
-- 玩家摆得歪到这个度数以内才算对齐；格边与格角相差 30°，所以窗口留 12° 两侧共 24°，
-- 中间 6° 判「不明确」，交给 9.0 末段的纵队兜底。
M.TOLERANCE = 12

local function normDeg(d)
    d = d % 360
    if d < 0 then d = d + 360 end
    return d
end

-- TTS 是 Lua 5.1 有 math.atan2；本地测试用的 5.3+ 只留双参 math.atan。
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

local function angleDiff(a, b)
    return math.abs(((a - b + 180) % 360) - 180)
end

-- rotation {x,y,z}（度）→ 顶端世界方位角（度）、法线 y 分量、绕 x/z 的倾角。
function M.angleFromRotation(rot)
    rot = rot or {}
    local th = math.rad(tonumber(rot.y) or 0)
    local ph = math.rad(tonumber(rot.z) or 0)
    local ps = math.rad(tonumber(rot.x) or 0)
    local cpsi = math.cos(ps)
    local xw = -cpsi * math.sin(th)
    local zw = -cpsi * math.cos(th)
    local deg = normDeg(math.deg(atan2(zw, xw)))
    local normalY = math.cos(ph) * cpsi
    local tilt = math.deg(math.acos(math.max(-1, math.min(1, math.abs(normalY)))))
    return deg, normalY, tilt
end

-- 角度 → 格边 / 格角 / 不明确。格角给两条相邻正面格边（12.6.3 与 formation.lua 的 vertex 口径）。
function M.classifyDeg(deg)
    deg = normDeg(deg)
    local bestEdge, bestEdgeErr = nil, 999
    for side, sd in pairs(M.SIDE_DEG) do
        local d = angleDiff(deg, sd)
        if d < bestEdgeErr then bestEdgeErr, bestEdge = d, side end
    end
    local bestVertex, bestVertexErr = nil, 999
    for vd in pairs(M.VERTEX_EDGES) do
        local d = angleDiff(deg, vd)
        if d < bestVertexErr then bestVertexErr, bestVertex = d, vd end
    end
    if bestEdgeErr <= M.TOLERANCE and bestEdgeErr <= bestVertexErr then
        return {
            kind = "edge", side = bestEdge, edges = { bestEdge },
            deg = deg, error = bestEdgeErr, nearest_vertex = bestVertex,
        }
    end
    if bestVertexErr <= M.TOLERANCE then
        return {
            kind = "vertex", vertex = bestVertex, edges = M.VERTEX_EDGES[bestVertex],
            deg = deg, error = bestVertexErr, nearest_edge = bestEdge,
        }
    end
    return {
        kind = "ambiguous", deg = deg,
        error = math.min(bestEdgeErr, bestVertexErr),
        nearest_edge = bestEdge, nearest_vertex = bestVertex,
    }
end

local ARM = {
    infantry = "infantry", inf = "infantry", ["步兵"] = "infantry",
    cavalry = "cavalry", cav = "cavalry", ["骑兵"] = "cavalry",
    artillery = "artillery", art = "artillery", ["炮兵"] = "artillery",
    leader = "leader", general = "leader", ["将领"] = "leader",
}
local function normArm(arm)
    if type(arm) ~= "string" then return nil end
    return ARM[arm] or ARM[string.lower(arm)]
end
M.normalizeArm = normArm

-- 由盘面事实推出阵型与朝向。
-- spec = {
--   arm       = 兵种（infantry/cavalry/artillery/leader）
--   flipped   = 具体面（背面）朝上
--   deg       = 顶端世界方位角（M.angleFromRotation 的第一个返回值）
--   markers   = { square = true, march_column = true }  同格标记
--   terrain_general = true  该格地形强制通用阵型（12.2.2 + 地形效果表）
-- }
-- 返回 { ok, formation, facing, flipped, deg, classify, sources, assumed, undetermined }
-- undetermined 非空表示盘面状态摆得读不出来（朝向歪得不明确，或阵型与朝向类型不匹配），
-- 调用方应提示玩家在盘面上摆正，而不是替玩家选一个。
function M.resolve(spec)
    spec = spec or {}
    local arm = normArm(spec.arm)
    local deg = tonumber(spec.deg)
    if not deg then
        return { ok = false, undetermined = "rotation_missing" }
    end
    local flipped = spec.flipped == true
    local cls = M.classifyDeg(deg)
    local markers = type(spec.markers) == "table" and spec.markers or {}
    local out = { flipped = flipped, deg = deg, classify = cls, arm = arm, sources = {} }
    if flipped then
        -- TTS 按 F 是绕局部 z 轴翻（实测 rotation.z 由 0 变 180）：纸面在空间里没转，
        -- 但玩家看到的是背面的图像，其顶端方向与正面相反。规则 1041「棋子顶端朝向」
        -- 指看得见那一面的顶端，所以按背面算要把顶端方向翻 180°。
        out.face_deg = normDeg(deg + 180)
        cls = M.classifyDeg(out.face_deg)
        out.classify = cls
    else
        out.face_deg = deg
    end

    local function done(formation, facing, source)
        out.ok = true
        out.formation = formation
        out.facing = facing
        if source then out.sources[#out.sources + 1] = source end
        return out
    end
    local function stop(reason, source)
        out.ok = false
        out.undetermined = reason
        if source then out.sources[#out.sources + 1] = source end
        return out
    end

    -- 算子必须平放在盘面上：法线几乎贴在纸面上（被竖起来）时既不是通用面也不是具体面，
    -- 读出来的顶端方向也没有意义，直接交回玩家摆平，不猜。
    local normalY = tonumber(spec.normalY)
    if normalY ~= nil and math.abs(normalY) < 0.5 then
        return stop("counter_not_flat", "算子被竖起来了，法线不在纸面法向上")
    end

    if arm == "artillery" then
        -- 18.2：炮兵只有挂车/放列，两者都朝一条格边（formation.lua 的 FACING_TYPE）。
        local formation = flipped and "unlimbered" or "limbered"
        out.sources[#out.sources + 1] = flipped and "18.2 具体面（火炮面）朝上 → 放列"
            or "18.2 通用面朝上 → 挂车"
        if cls.kind == "edge" then
            return done(formation, cls.side)
        end
        if cls.kind == "vertex" then
            return stop("facing_vertex_for_edge_formation", "炮兵阵型朝格边，盘面却摆在格角")
        end
        return stop("facing_ambiguous", "棋子顶端既不对格边也不对格角")
    end

    if arm ~= "infantry" and arm ~= "cavalry" then
        -- 将领不决定朝向（9.1），但移动要用朝向：按格边给，歪了取最近格边。
        local facing = cls.kind == "edge" and cls.side
            or (cls.kind == "vertex" and cls.edges[1] or cls.nearest_edge)
        return done("column", facing, "将领不决定阵型（9.1），朝向按最近格边")
    end

    if markers.square == true and arm == "infantry" then
        -- 12.9 / 12.9.1：方阵是步兵的事（1745「组成方阵的是步兵」），
        -- 标记在单位上时六条正面格边、全方位（5.3.4）。
        return done("square", { all_around = true }, "方阵标记在单位上（5.3.4 / 12.9.1）")
    end

    if markers.march_column == true then
        -- 12.8.1：行军队列有正面格与背面格。
        if cls.kind == "edge" then
            return done("march_column", cls.side, "道路纵队标记（12.8）")
        end
        return stop("facing_vertex_for_edge_formation", "行军队列朝格边，盘面却摆在格角")
    end

    if flipped then
        -- 12.10 段首 + 12.10.1：散兵靠翻面标示，始终面向格角。
        if cls.kind == "vertex" then
            return done("skirmish", { edges = cls.edges }, "具体面朝上（12.10）")
        end
        if cls.kind == "edge" then
            return stop("facing_edge_for_vertex_formation", "散兵朝格角，盘面却摆在格边")
        end
        return stop("facing_ambiguous", "散兵棋子顶端既不对格边也不对格角")
    end

    if cls.kind == "vertex" then
        -- 12.6.3：横队朝格角。
        return done("line", { edges = cls.edges }, "通用面朝上且对格角（12.6.3）")
    end
    if cls.kind == "edge" then
        -- 12.4.1 与 12.7.1 都是朝格边，几何上不可区分；通用阵型是 12.2.2 的非自愿阵型，
        -- 只有地形强制时才取它，否则是纵队。
        if spec.terrain_general == true then
            return done("general", cls.side, "地形强制通用阵型（12.2.2 / 12.7.1）")
        end
        return done("column", cls.side, "通用面朝上且对格边（12.4.1）")
    end
    -- 1059：朝向不明确的单位视为纵队。
    out.assumed = "column_ambiguous_facing"
    return done("column", cls.nearest_edge, "朝向不明确按纵队（9.0 末段）")
end

-- 同格标记的名字表。图包里的物件名（Custom_Tile / Infinite_Bag 昵称，2026-12-25 按
-- pack-base.json 全量清点核对）：
--   方阵：法军空心方阵 / 俄军空心方阵（各有一枚 Custom_Tile 与一个 Infinite_Bag）。
--   道路纵队：物件名就是「道路纵队」（Custom_Tile + Infinite_Bag），规则书译名另有
--   「行军纵队 / 行军队列」，三个名字都收，免得改名后静默失效。
--   延展标记不是阵型标记，绝不拿它冒充（它另有三种用途：5.3.6 多格展开、12.6.6
--   缩回侧翼、12.8.2 行军队列延伸）。
M.MARKER_NAMES = {
    square = { "空心方阵" },
    march_column = { "道路纵队", "行军纵队", "行军队列" },
}

-- 物件名 → 标记类别（nil 表示不是阵型标记）
function M.markerKind(name)
    if type(name) ~= "string" or name == "" then return nil end
    for kind, list in pairs(M.MARKER_NAMES) do
        for _, word in ipairs(list) do
            if string.find(name, word, 1, true) then return kind end
        end
    end
    return nil
end

return M