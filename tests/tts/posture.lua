-- 盘面姿态（阵型/朝向）读取：角度几何、翻面判据、按盘面的阵型判定。
-- 规则条号见 tts/posture.lua 顶部注释；这里只验算盘面事实到阵型的映射。
local posture = dofile("tts/posture.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertNear(actual, expected, tol, label)
    if math.abs((actual or 0) - expected) > tol then
        error(string.format("%s: expected %.2f±%.2f, got %s", label, expected, tol, tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

-- ① rotation → 顶端方位角与翻面。真实盘面：全部算子 rot=(359.95,180.00,359.82)。
local deg, normalY = posture.angleFromRotation({ x = 359.95, y = 180.00, z = 359.82 })
assertNear(deg, 90, 0.5, "初设朝向 90°")
assertTruthy(normalY > 0.9, "通用面朝上 normalY>0")

-- 圆整的六向：E=0 SE=60 SW=120 W=180 NW=240 NE=300
assertNear(select(1, posture.angleFromRotation({ x = 0, y = 180, z = 0 })), 90, 0.01, "y=180 → 90°")
assertNear(select(1, posture.angleFromRotation({ x = 0, y = 270, z = 0 })), 0, 0.01, "y=270 → 0°")
assertNear(select(1, posture.angleFromRotation({ x = 0, y = 90, z = 0 })), 180, 0.01, "y=90 → 180°")
assertNear(select(1, posture.angleFromRotation({ x = 0, y = 0, z = 0 })), 270, 0.01, "y=0 → 270°")

-- ③ 翻面：实测 rot=(359.95,180.00,180.17) 是具体面朝上（绕局部 z 轴翻，物理顶端不变，
--    但看得见的那一面是背面，其图像顶端与正面相反 —— 规则 1041 的"棋子顶端"按看得见的面算）。
local fdeg, fNormalY = posture.angleFromRotation({ x = 359.95, y = 180.00, z = 180.17 })
assertTruthy(fNormalY < -0.9, "翻面后 normalY<0")
assertNear(fdeg, 90, 1.0, "绕 z 翻面时物理顶端仍是 90°")
assertNear(posture.resolve({ arm = "infantry", flipped = true, deg = 90 }).face_deg, 270, 1.0,
    "翻面后按背面算的顶端是 270°")

-- ② 角度 → 格边 / 格角 / 不明确。
local edge = posture.classifyDeg(90) -- 90° 是顶点，不是格边
assertEq(edge.kind, "vertex", "90° 是格角")
assertEq(edge.vertex, 90, "90° 顶点")
assertEq(edge.edges[1], "SE", "90° 的第一条正面格边")
assertEq(edge.edges[2], "SW", "90° 的第二条正面格边")

local e0 = posture.classifyDeg(0)
assertEq(e0.kind, "edge", "0° 是格边")
assertEq(e0.side, "E", "0° = E")

local e300 = posture.classifyDeg(300)
assertEq(e300.kind, "edge", "300° 是格边")
assertEq(e300.side, "NE", "300° = NE")

-- 摆歪 5° 仍判格边（容差 12°），摆歪到中间 15° 判不明确。
assertEq(posture.classifyDeg(5).kind, "edge", "5° 仍算 E")
assertEq(posture.classifyDeg(15).kind, "ambiguous", "15° 判不明确")

-- ④ 步兵：通用面朝上 + 对格边 = 纵队（12.4.1）
local column = posture.resolve({ arm = "infantry", flipped = false, deg = 0 })
assertEq(column.ok, true, "纵队 ok")
assertEq(column.formation, "column", "对格边是纵队")
assertEq(column.facing, "E", "纵队朝一条格边")

-- 通用面朝上 + 对格角 = 横队（12.6.3），朝向是两条相邻格边
local line = posture.resolve({ arm = "infantry", flipped = false, deg = 90 })
assertEq(line.formation, "line", "对格角是横队")
assertEq(line.facing.edges[1], "SE", "横队第一条正面边")
assertEq(line.facing.edges[2], "SW", "横队第二条正面边")

-- 翻面 = 散兵（12.10），且必须朝格角（12.10.1）
local skirmish = posture.resolve({ arm = "infantry", flipped = true, deg = 330 })
assertEq(skirmish.formation, "skirmish", "翻面是散兵")
assertEq(skirmish.facing.edges[2], "W", "散兵朝格角 SW|W（背面顶端 150°）")

-- 方阵标记 → 方阵，全方位（5.3.4 / 12.9.1）
local square = posture.resolve({ arm = "infantry", flipped = false, deg = 90,
    markers = { square = true } })
assertEq(square.formation, "square", "方阵标记")
assertEq(square.facing.all_around, true, "方阵全方位")

-- 炮兵：通用面朝上 = 挂车，具体面朝上 = 放列（18.2）
local limbered = posture.resolve({ arm = "artillery", flipped = false, deg = 180 })
assertEq(limbered.formation, "limbered", "通用面朝上挂车")
assertEq(limbered.facing, "W", "挂车朝格边")
local unlimbered = posture.resolve({ arm = "artillery", flipped = true, deg = 180 })
assertEq(unlimbered.formation, "unlimbered", "具体面朝上是放列")
local badGun = posture.resolve({ arm = "artillery", flipped = false, deg = 90 })
assertEq(badGun.ok, false, "炮兵摆到格角读不出来")
assertEq(badGun.undetermined, "facing_vertex_for_edge_formation", "炮兵格角原因")

-- 骑兵同口径：对格边纵队、对格角横队、翻面散兵
assertEq(posture.resolve({ arm = "cavalry", flipped = false, deg = 60 }).formation, "column", "骑兵纵队")
assertEq(posture.resolve({ arm = "cavalry", flipped = false, deg = 270 }).formation, "line", "骑兵横队")
assertEq(posture.resolve({ arm = "cavalry", flipped = true, deg = 30 }).formation, "skirmish", "骑兵散兵")

-- 侧立（法线贴在纸面上）读不出来，交回玩家摆平，不当散兵也不当横队
local tilted = posture.resolve({ arm = "infantry", flipped = false, normalY = 0.02, deg = 90 })
assertEq(tilted.ok, false, "侧立的算子读不出来")
assertEq(tilted.undetermined, "counter_not_flat", "侧立原因")
assertEq(posture.resolve({ arm = "infantry", flipped = true, normalY = -1, deg = 90 }).formation,
    "skirmish", "平放的背面正常判散兵")

-- 方阵只能步兵成（12.9 1745「组成方阵的是步兵」）：骑兵身上贴方阵标记不算方阵
assertEq(posture.resolve({ arm = "cavalry", flipped = false, deg = 90,
    markers = { square = true } }).formation, "line", "骑兵不吃方阵标记")

-- 5.3.6 / 12.6.6 / 12.8.2 的延伸标记不安阵型，绝不冒充行军队列
assertEq(posture.markerKind("延展标记"), nil, "延伸标记不当阵型标记")
assertEq(posture.markerKind("法军空心方阵"), "square", "法军方阵标记")
assertEq(posture.markerKind("俄军空心方阵"), "square", "俄军方阵标记")
assertEq(posture.markerKind("停止冲锋"), nil, "停止冲锋不是阵型标记")
-- 图包里的道路纵队标记物件名就是「道路纵队」（pack-base.json 实清点），
-- 名字认不出来时整条 12.8 链路都是死代码，这里逐名钉住
assertEq(posture.markerKind("道路纵队"), "march_column", "图包道路纵队标记")
assertEq(posture.markerKind("行军纵队"), "march_column", "规则译名行军纵队")
assertEq(posture.markerKind("俄军道路纵队"), "march_column", "带阵营前缀的道路纵队")
-- 贴在道路纵队单位上、朝格边的步兵 → march_column（12.8.1）
local roadCol = posture.resolve({ arm = "infantry", flipped = false, deg = 0,
    markers = { march_column = true } })
assertEq(roadCol.formation, "march_column", "道路纵队标记生效")
assertEq(roadCol.facing, "E", "道路纵队朝向格边")
-- 12.8.1 行军队列有正面/背面格，必须朝格边；玩家摆成格角时交回盘面摆正，不替玩家选
local roadColV = posture.resolve({ arm = "infantry", flipped = false, deg = 90,
    markers = { march_column = true } })
assertEq(roadColV.ok, false, "道路纵队朝格角不成立")
assertEq(roadColV.undetermined, "facing_vertex_for_edge_formation", "交回盘面摆正")

-- 朝向歪到读不出来时按 9.0 末段视为纵队，并记下 assumed
local tilted = posture.resolve({ arm = "infantry", flipped = false, deg = 15 })
assertEq(tilted.formation, "column", "朝向不明确按纵队")
assertEq(tilted.assumed, "column_ambiguous_facing", "assumed 标记")
assertTruthy(tilted.facing == "E" or tilted.facing == "SE", "取最近格边")

print("LUA_RUN_OK")