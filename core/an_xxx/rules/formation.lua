-- 通规 9.0–9.3、12.1–12.13 阵型与朝向、阵型变换消耗、士气修正、移动配额取整。
-- 只接收数据（单位兵种/兵力/阵型/格数/地形与注入的阵型变换消耗表），不读取作品路径或 TTS 对象；
-- 缺表、缺地形许可、缺阵型数据显式 missing，不猜阵型成本或地形许可。
--
-- 规则依据：
--   9.0/9.1  良好秩序战斗单位有确定朝向；堆叠朝向由最上方战斗单位决定；朝向不明确按纵队。
--            纵队/通用阵型/行军队列朝格边；横队/散兵朝格角；混乱/PGD/方阵全方位。
--   9.2      改变朝向不耗 MP 但必须尚有剩余 MP；9.2.1 多格横队摆转；9.2.2 向后转免费不触发机会反应。
--   9.3      仅正面格边进入/射击/突击；横队可侧翼行军（9.3.1）不改变朝向。
--   12.2     自愿阵型变换消耗查表；非自愿阵型（混乱/PGD/通用阵型）不耗 MP、不触发机会反应。
--   12.3     多格阵型每格兵力相等；横队延伸/收拢、连纵队、按连四分之一转（骑兵 1 MP）。
--   12.4-6   步兵纵队单格；骑兵连纵队每格最多 4 点；步兵横队单/两格（两格至少 5 点）；
--            骑兵横队最多 ceil(点数/4) 格。
--   12.7     通用阵型单格、朝格边；12.8 行军队列每格 4 步/骑或 1 炮/车。
--   12.9     方阵至少 3 步兵点（炮兵不计）；非自愿降到 3 以下立即混乱。
--   12.10    散兵资格；步兵 <=3 点单格、>=4 点两格；骑兵散兵始终两格。
--   12.11-12 混乱/PGD 单格收拢、全方位；移动力分别 ×½ 与 ×1½（13.1.1.1 ½ 进位）。
local M = {}

local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[deepcopy(k)] = deepcopy(val) end
    return out
end
local function nonEmpty(v) return type(v) == "string" and v ~= "" end
local function integer(v) return type(v) == "number" and v == math.floor(v) end
local function result(status, reason, fields)
    local out = { ok = status == "ok", status = status, reason = reason }
    if fields then for k, v in pairs(fields) do out[k] = v end end
    return out
end
local function missing(reason, fields) return result("missing", reason, fields) end
local function invalid(reason, fields) return result("invalid", reason, fields) end

local ARM = { infantry = "infantry", inf = "infantry", ["步兵"] = "infantry",
    cavalry = "cavalry", cav = "cavalry", ["骑兵"] = "cavalry",
    artillery = "artillery", art = "artillery", ["炮兵"] = "artillery",
    aaw = "aaw", caisson = "aaw", ["弹药车"] = "aaw",
    leader = "leader", general = "leader", ["将领"] = "leader",
    support = "support", adjutant = "support", ["副官"] = "support", info = "support", marker = "support" }
local function normArm(arm)
    if type(arm) ~= "string" then return nil end
    return ARM[arm] or ARM[string.lower(arm)]
end
local FORMATIONS = {
    column = true, line = true, square = true, skirmish = true, march_column = true,
    general = true, disorder = true, pgd = true, limbered = true, unlimbered = true
}
local FACING_TYPE = {
    column = "edge", general = "edge", march_column = "edge", limbered = "edge", unlimbered = "edge",
    line = "vertex", skirmish = "vertex",
    square = "all_around", disorder = "all_around", pgd = "all_around"
}
local function ceil(v) return math.ceil(v) end
local function roundHalfUp(v) return math.floor(v + 0.5) end

function M.normalizeFormation(f)
    if type(f) ~= "string" then return nil end
    return FORMATIONS[f] and f or nil
end
M.normalizeArm = normArm

function M.facingType(formation)
    local f = M.normalizeFormation(formation)
    if not f then return nil end
    return FACING_TYPE[f]
end

-- 9.0 / 12.6.3 / 12.9.1 / 12.10.1 / 12.12.1：朝向类型与朝向合法性。
function M.checkFacing(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local ft = M.facingType(spec.formation)
    if not ft then return missing("formation_missing", { formation = spec.formation }) end
    local facing = spec.facing
    if ft == "all_around" then
        return result("ok", nil, { facing_type = "all_around", facing = facing, all_around = true })
    end
    if facing == nil then return missing("facing_missing", { formation = spec.formation }) end
    local edgeCount = nil
    if type(facing) == "string" then
        if nonEmpty(facing) then edgeCount = 1 end
    elseif type(facing) == "table" then
        if facing.edge ~= nil then
            if not nonEmpty(facing.edge) then return invalid("facing_edge_invalid") end
            edgeCount = 1
        elseif type(facing.edges) == "table" then
            edgeCount = #facing.edges
        elseif facing.all_around == true then
            return invalid("all_around_facing_only_for_all_around_formation", { formation = spec.formation })
        end
    end
    if edgeCount == nil then return invalid("facing_invalid") end
    if ft == "edge" then
        if edgeCount ~= 1 then
            return invalid("edge_facing_requires_one_edge", { formation = spec.formation, edge_count = edgeCount })
        end
    elseif ft == "vertex" then
        if edgeCount ~= 2 then
            return invalid("vertex_facing_requires_two_edges", { formation = spec.formation, edge_count = edgeCount })
        end
    end
    return result("ok", nil, {
        facing_type = ft, facing = facing, edge_count = edgeCount,
        rules = ft == "edge" and { "9.0", "12.4.1", "12.7.1", "12.8.1" } or { "9.0", "12.6.3", "12.10.1" }
    })
end

-- 12.6.3：横队的受击面。横队朝格角，所以每个格各有两条前方边（夹住朝向那个角的
-- 两条边）和与之相对的两条后方边；两格横队沿轴向的两个端边是侧翼。
-- 两格外露 10 条边全部分完：4 前、4 后、2 侧；单格 6 条：2 前、2 后、2 侧。
-- 12.6.6.1：村庄、农舍及房屋格内的横队没有侧翼格边，侧翼视同前方格边。
local OPPOSITE = { E = "W", W = "E", NE = "SW", SW = "NE", NW = "SE", SE = "NW" }
local HEX_SIDES = { "E", "SE", "SW", "W", "NW", "NE" }
local NO_FLANK_TERRAINS = {
    Village = true, Farm = true, Farmhouse = true, Cottage = true, House = true, Building = true,
}

local function sideIndex(side)
    for i, s in ipairs(HEX_SIDES) do
        if s == side then return i end
    end
    return nil
end

local function terrainName(t)
    if type(t) == "string" then return t end
    if type(t) == "table" then return t.name or t.terrain end
    return nil
end

-- 朝向按格角取：两条相邻的边夹出一个角。只给一条边时，两格横队按"前后垂直于轴"
-- 补出同角上的另一条；单格横队没有轴，补不出，交回数据层。
local function facingEdges(facing, axis)
    local given = {}
    if type(facing) == "string" then
        given[1] = facing
    elseif type(facing) == "table" then
        if type(facing.edges) == "table" then
            for _, e in ipairs(facing.edges) do given[#given + 1] = e end
        elseif facing.edge ~= nil then
            given[1] = facing.edge
        end
    end
    if #given == 0 then return nil, "line_facing_missing" end
    if #given > 2 then return nil, "vertex_facing_requires_two_edges" end
    for _, e in ipairs(given) do
        if type(e) ~= "string" or not OPPOSITE[e] then return nil, "facing_edge_invalid" end
        if axis ~= nil and (e == axis or e == OPPOSITE[axis]) then
            -- 朝向落在轴上：两格是前后排，不是横队。
            return nil, "line_facing_parallel_to_axis"
        end
    end
    if #given == 2 then
        local d = (sideIndex(given[2]) - sideIndex(given[1])) % 6
        if d ~= 1 and d ~= 5 then return nil, "line_facing_edges_not_adjacent" end
        return { given[1], given[2] }
    end
    if axis == nil then return nil, "line_facing_edges_ambiguous" end
    local i = sideIndex(given[1])
    for _, c in ipairs({ HEX_SIDES[(i - 2) % 6 + 1], HEX_SIDES[i % 6 + 1] }) do
        if c ~= axis and c ~= OPPOSITE[axis] then return { given[1], c } end
    end
    return nil, "line_facing_parallel_to_axis"
end

local CELL_LABELS = { "a", "b", "c", "d", "e", "f" }

function M.lineSides(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local labels = spec.labels
    local cells = spec.cells or (type(labels) == "table" and #labels) or 2
    if type(cells) ~= "number" or cells < 1 or cells ~= math.floor(cells) then
        return invalid("line_sides_cells_invalid", { cells = cells })
    end
    if cells > 6 then return invalid("line_sides_too_many_cells", { cells = cells }) end
    if type(labels) ~= "table" then
        labels = {}
        for i = 1, cells do labels[i] = CELL_LABELS[i] end
    end
    if #labels ~= cells then return invalid("line_sides_labels_mismatch", { cells = cells }) end
    local axis = spec.axis
    if cells >= 2 and (type(axis) ~= "string" or not OPPOSITE[axis]) then
        return missing("line_axis_missing")
    end
    local edges, why = facingEdges(spec.facing, cells >= 2 and axis or nil)
    if not edges then
        if why == "line_facing_parallel_to_axis" then
            return invalid(why, { axis = axis })
        elseif why == "line_facing_edges_ambiguous" then
            return missing(why)
        end
        return invalid(why)
    end
    local e1, e2 = edges[1], edges[2]
    local r1, r2 = OPPOSITE[e1], OPPOSITE[e2]
    local side = function(cell, s) return { cell = cell, side = s } end
    local front, rear, flank = {}, {}, {}
    for i = 1, cells do
        local cell = labels[i]
        front[#front + 1] = side(cell, e1)
        front[#front + 1] = side(cell, e2)
        rear[#rear + 1] = side(cell, r1)
        rear[#rear + 1] = side(cell, r2)
    end
    if cells == 1 then
        for _, s in ipairs(HEX_SIDES) do
            if s ~= e1 and s ~= e2 and s ~= r1 and s ~= r2 then
                flank[#flank + 1] = side(labels[1], s)
            end
        end
    else
        -- 多格横队沿轴向只剩两个端边：首格朝轴反方向、末格朝轴方向。
        flank[1] = side(labels[1], OPPOSITE[axis])
        flank[2] = side(labels[cells], axis)
    end
    local no_flank = NO_FLANK_TERRAINS[terrainName(spec.terrain) or ""] == true
    if no_flank then
        for _, f in ipairs(flank) do front[#front + 1] = { cell = f.cell, side = f.side } end
        flank = {}
    end
    return result("ok", nil, {
        cells = cells, labels = labels, front = front, rear = rear, flank = flank,
        facing_edges = { e1, e2 }, no_flank = no_flank,
        rule = no_flank and "12.6.3,12.6.6.1" or "12.6.3",
    })
end

-- 旧入口：只做两格横队，12.6.3 的收尾用它。
function M.lineDefenseSides(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local cells = spec.cells or 2
    if cells ~= 2 then
        return invalid("line_defense_sides_requires_two_cells", { cells = cells })
    end
    local copy = {}
    for k, v in pairs(spec) do copy[k] = v end
    copy.cells = 2
    copy.labels = { "a", "b" }
    return M.lineSides(copy)
end

-- 12.6.6：防御侧翼。侧翼格若正是相邻友军横队的前方格，该侧翼格在所有方面
-- 按前方格边处理。side 是本单位朝侧翼格看过去的边名，友军那张表里的格边
-- 方向与之相反，所以比 opp(side)。
function M.refusedFlank(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local side = spec.side
    if type(side) ~= "string" or not OPPOSITE[side] then
        return invalid("side_invalid", { side = side })
    end
    local front = spec.friend_front
    if type(front) ~= "table" then return missing("friend_front_missing") end
    local want = OPPOSITE[side]
    for _, f in ipairs(front) do
        local s = f
        if type(f) == "table" then s = f.side end
        if s == want then
            return result("ok", nil, { refused = true, as = "front", rule = "12.6.6" })
        end
    end
    return result("ok", nil, { refused = false, as = "flank", rule = "12.6.6" })
end

-- 9.1 堆叠朝向由最上方战斗单位决定；朝向不明确按纵队。
function M.stackFacing(units)
    if type(units) ~= "table" or #units == 0 then return missing("units_missing") end
    for _, u in ipairs(units) do
        local arm = normArm(u.arm or u.kind)
        local formation = u.formation
        local facing = u.facing
        -- 9.0：良好秩序战斗单位；将领不决定朝向。
        if arm ~= nil and arm ~= "leader" and formation ~= nil and facing ~= nil then
            if formation == "skirmish" or formation == "line" or formation == "column" or formation == "square"
                or formation == "march_column" or formation == "general" then
                return result("ok", nil, {
                    unit_id = u.id, formation = formation, facing = deepcopy(facing),
                    ambiguous_facing = false, rule = "9.1"
                })
            end
        end
    end
    -- 朝向不明确：按纵队，面向由调用方传入的默认朝向或保持 nil 显式报告。
    local fallback = nil
    for _, u in ipairs(units) do
        if u.facing ~= nil and normArm(u.arm or u.kind) ~= "leader" then fallback = u.facing; break end
    end
    if fallback == nil then
        return result("ok", nil, {
            formation = "column", facing = nil, ambiguous_facing = true,
            assumed_formation = "column", rule = "9.1", facing_unresolved = true
        })
    end
    return result("ok", nil, {
        formation = "column", facing = deepcopy(fallback), ambiguous_facing = true,
        assumed_formation = "column", rule = "9.1"
    })
end

-- 12.2 / 12.3.7 阵型变换消耗表解析（中文表或结构化表）。
-- table = { rows = { {unit_type="步兵", cost="1"}, {unit_type="炮兵(18.2)", cost="2^1"}, ... }, footnotes={...} }
function M.costChart(chart)
    if type(chart) ~= "table" then return nil, "formation_cost_chart_missing" end
    if type(chart.costs) == "table" then return chart.costs, nil end
    if type(chart.rows) ~= "table" then return nil, "formation_cost_chart_rows_missing" end
    local costs, notes = {}, chart.footnotes or chart.notes or {}
    for _, row in ipairs(chart.rows) do
        local arm = nil
        if row.arm ~= nil then arm = normArm(row.arm) end
        if arm == nil and type(row.unit_type) == "string" then
            if string.find(row.unit_type, "步兵", 1, true) then arm = "infantry"
            elseif string.find(row.unit_type, "骑兵", 1, true) then arm = "cavalry"
            elseif string.find(row.unit_type, "炮兵", 1, true) then arm = "artillery" end
        end
        local cost = row.cost
        if type(cost) == "string" then
            local n = string.match(cost, "^(%d+)")
            if not n then n = string.match(cost, "(%d+)") end
            cost = n and tonumber(n) or nil
        end
        if arm and type(cost) == "number" then
            costs[arm] = cost
            if type(row.requires_roll) == "boolean" then costs[arm .. "_requires_roll"] = row.requires_roll end
        end
    end
    if costs.infantry == nil and costs.cavalry == nil and costs.artillery == nil then
        return nil, "formation_cost_chart_empty"
    end
    -- 脚注 1：炮兵变为牵引（挂车）须掷 1 骰查牵引表；脚注 2：骑兵 90 度回旋 1 MP。
    for _, note in ipairs(notes) do
        if type(note) == "string" then
            if string.find(note, "炮兵", 1, true) and string.find(note, "牵引", 1, true) then
                costs.artillery_limber_requires_roll = true
            end
        end
    end
    costs._notes = deepcopy(notes)
    return costs, nil
end

-- 12.3.7 / 12.6.4.3：骑兵横队与连纵队的连半回旋（原地旋转 90°）。
-- 条件：多格、不需要在占据格之间重新分配兵力，即每格不超过 4 点兵力；只花 1MP。
-- 单格骑兵横队↔纵队不是连半回旋（连纵队本来就多格），走 12.2 的阵型改变消耗表。
local function quarterTurnEligible(spec, arm, from, to)
    if arm ~= "cavalry" then return false, "quarter_turn_only_for_cavalry" end
    if not ((from == "line" and to == "column") or (from == "column" and to == "line")) then
        return false, "quarter_turn_must_be_line_column_pair"
    end
    local cells = tonumber(spec.cells_to or spec.cells or spec.cell_count)
    if not cells or cells < 2 then return false, "quarter_turn_requires_multi_cell" end
    local points = tonumber(spec.points or spec.strength)
    if not points then return false, "quarter_turn_points_missing" end
    if points > 4 * cells then return false, "quarter_turn_exceeds_4_points_per_cell" end
    return true
end

-- 12.3.4.1 / 12.3.4.2：延展或收缩一格的 MP。步兵在进入/穿过地形成本上 +1，
-- 骑兵就是该格的地形成本（12.3.6 的例子：平地延展一格 1MP）。
function M.extensionCost(arm, terrain_cost)
    local a = normArm(arm)
    if not a then return missing("arm_missing") end
    local t = tonumber(terrain_cost)
    if not t then return missing("terrain_cost_missing") end
    if a == "infantry" then
        return result("ok", nil, { cost = t + 1, arm = a, terrain_cost = t, rule = "12.3.4.1",
            note = "进入或穿过地形的成本 +1" })
    end
    if a == "cavalry" then
        return result("ok", nil, { cost = t, arm = a, terrain_cost = t, rule = "12.3.4.2" })
    end
    return invalid("extension_only_for_infantry_or_cavalry")
end

-- 12.2 / 12.3.7 / 12.7.2：阵型变换 MP 消耗（不变阵 0；非自愿通用/混乱/PGD 0）。
function M.changeCost(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local arm = normArm(spec.arm or spec.kind)
    if not arm then return missing("arm_missing") end
    local from, to = spec.from or spec.from_formation, spec.to or spec.to_formation
    if from == nil or to == nil then return missing("formation_missing") end
    if M.normalizeFormation(from) == nil or M.normalizeFormation(to) == nil then return invalid("unknown_formation") end
    -- 12.3.6：多格阵型之间（或与单格之间）换阵，占格数不同时要另外付"延展或收缩"的地形成本。
    -- 每格成本由调用方按兵种从移动表算（步兵 +1，骑兵即地形成本），多格不同地形时
    -- 直接给总额（extend_cost_total），这里只负责相加。
    local cellsFrom = tonumber(spec.cells_from or spec.cells or spec.cell_count)
    local cellsTo = tonumber(spec.cells_to) or cellsFrom
    local extension = 0
    local extensionCells = 0
    if cellsFrom and cellsTo and cellsFrom ~= cellsTo then
        extensionCells = math.abs(cellsTo - cellsFrom)
        local total = tonumber(spec.extend_cost_total)
        if total then
            if total < 0 then return invalid("extension_cost_invalid") end
            extension = total
        else
            local perCell = tonumber(spec.extend_cost_per_cell)
            if not perCell then
                return missing("extension_terrain_cost_missing", {
                    cells_from = cellsFrom, cells_to = cellsTo, rule = "12.3.4 / 12.3.6",
                })
            end
            extension = extensionCells * perCell
        end
    end
    -- 12.3.6：道路纵队脱离时，后部各格要先"进入下一格"，2/3/4 格分别额外 +1/2、+1、+1 1/2。
    local roadExit = 0
    if cellsFrom and cellsTo and cellsTo == 1 and cellsFrom >= 2
        and (from == "march_column" or spec.from_road_column == true) then
        roadExit = (cellsFrom - 1) * 0.5
    end
    local function done(cost, fields)
        local out = {
            cost = cost + extension + roadExit, formation_cost = cost, extension_cost = extension,
            road_column_exit = roadExit,
            extension_cells = extensionCells, arm = arm, from = from, to = to,
        }
        for k, v in pairs(fields or {}) do out[k] = v end
        return result("ok", nil, out)
    end
    if from == to then
        if extensionCells > 0 then
            -- 12.3.4：同一阵型只是延展或收缩，只付通过地形的那部分 MP。
            return done(0, { reason = "extend_or_contract", cells_from = cellsFrom, cells_to = cellsTo,
                rule = "12.3.4.1 / 12.3.4.2" })
        end
        return result("ok", nil, { cost = 0, reason = "no_change", from = from, to = to, arm = arm })
    end
    if spec.quarter_turn == true then
        if arm ~= "cavalry" then return invalid("quarter_turn_only_for_cavalry") end
        local okPair = (from == "line" and to == "column") or (from == "column" and to == "line")
        if not okPair then return invalid("quarter_turn_must_be_line_column_pair") end
        -- 显式声明时：盘面给了格数与兵力就核验 12.3.7 的"每格不超过 4 点"；
        -- 没给也不替玩家猜（保持老调用方只问"连半回旋多少钱"）。
        local eligible, why = quarterTurnEligible(spec, arm, from, to)
        if not eligible and why ~= "quarter_turn_requires_multi_cell" then
            return invalid(why)
        end
        return done(1, {
            reason = "quarter_turn", quarter_turn = true,
            cells_from = cellsFrom, cells_to = cellsTo, rule = "12.3.7", note = "每格不得超过4点兵力"
        })
    end
    -- 12.3.7 / 12.6.4.3：盘面已经给出格数与兵力时，骑兵多格横队与连纵队的互换
    -- 自动按连半回旋结算 1MP，不必再让玩家声明；每格超过 4 点则不成立（12.6.2 的格数上限）。
    if arm == "cavalry" then
        local cells = cellsTo
        local pair = (from == "line" and to == "column") or (from == "column" and to == "line")
        if pair and cells and cells >= 2 then
            local eligible, why = quarterTurnEligible(spec, arm, from, to)
            if eligible then
                return done(1, {
                    reason = "quarter_turn", quarter_turn = true, cells_from = cellsFrom, cells_to = cellsTo,
                    rule = "12.3.7 / 12.6.4.3", note = "每格不超过4点兵力，原地旋转90度"
                })
            end
            return invalid(why, { cells = cells, points = tonumber(spec.points or spec.strength) })
        end
    end
    if (spec.involuntary == true and (to == "general" or to == "disorder" or to == "pgd"))
        or to == "general" then
        return done(0, {
            reason = "nonvoluntary_formation",
            rule = "12.2.2 / 12.7.2", opportunity_reaction = false
        })
    end
    local costs, err = M.costChart(spec.chart or spec.cost_chart or spec.table)
    if not costs then return missing(err or "formation_cost_chart_missing") end
    local cost = costs[arm]
    if cost == nil then return missing("formation_cost_missing", { arm = arm }) end
    return done(cost, {
        requires_limber_roll = (arm == "artillery" and to == "limbered")
            or (costs.artillery_limber_requires_roll == true and arm == "artillery" and to == "limbered"),
        chart_notes = deepcopy(costs._notes or {}),
        rule = "12.2 / 12.3.6"
    })
end

local function terrainAllowed(terrain, formation, arm, index)
    if type(terrain) == "string" then
        if terrain == "open" or terrain == "clear" or terrain == "Clear" or terrain == "平地" or terrain == "开阔" then
            return true, nil
        end
        return nil, "terrain_allowed_formations_missing"
    end
    if type(terrain) ~= "table" then return nil, "terrain_missing" end
    local name = terrain.name or terrain.type or terrain.key
    if name == "open" or name == "clear" or name == "Clear" or name == "平地" or name == "开阔" then
        -- 开阔地允许所有自愿阵型与通用阵型。
        if terrain.allowed_formations then
            for _, f in ipairs(terrain.allowed_formations) do if f == formation then return true, nil end end
            return false, "terrain_forbids_formation"
        end
        return true, nil
    end
    local allowed = terrain.allowed_formations or terrain.allows_formations or terrain.formations
    if type(allowed) == "table" then
        for _, f in ipairs(allowed) do if f == formation then return true, nil end end
        return false, "terrain_forbids_formation"
    end
    if type(terrain.allows) == "function" then
        local ok = terrain.allows(formation, arm)
        if ok == nil then return nil, "terrain_allowed_formations_missing" end
        return ok and true or false, (not ok) and "terrain_forbids_formation" or nil
    end
    local flag = terrain["allows_" .. formation]
    if flag == nil and arm == "artillery" and (formation == "limbered" or formation == "unlimbered") then
        flag = terrain.allows_artillery
    end
    if flag == nil and formation == "march_column" then flag = terrain.allows_march end
    if flag == nil and formation == "general" then flag = terrain.allows_general end
    if flag == true then return true, nil end
    if flag == false then return false, "terrain_forbids_formation" end
    -- 非开阔且没有该阵型许可是缺数据，不能默认允许。
    return nil, "terrain_allowed_formations_missing"
end

-- 12.4–12.12：阵型合法性（地形、格数、最低兵力、散兵资格、行军队列最低呈现形式）。
function M.validateFormation(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local arm = normArm(spec.arm or spec.kind)
    if not arm then return missing("arm_missing") end
    local formation = M.normalizeFormation(spec.formation)
    if not formation then return missing("formation_missing") end
    local strength = spec.strength or spec.points
    if strength == nil then return missing("strength_missing") end
    if type(strength) ~= "number" or strength < 0 then return invalid("strength_invalid") end
    local cells = spec.cells or spec.hexes or 1
    if not integer(cells) or cells < 1 then return invalid("cells_invalid") end
    local violations, notes = {}, {}
    local immediateDisorder = false
    local requiredCells = nil

    -- 地形许可：多格阵型任何一部分占用不允许该阵型的地形都不得存在（12.3.5）。
    local terrains = spec.terrains
    if terrains == nil and spec.terrain ~= nil then terrains = { spec.terrain } end
    if terrains ~= nil then
        if type(terrains) ~= "table" then return invalid("terrains_invalid") end
        if #terrains < cells then return missing("cell_terrains_missing", { cells = cells, terrains = #terrains }) end
        for i = 1, cells do
            local ok, why = terrainAllowed(terrains[i], formation, arm, i)
            if ok == nil then return missing(why, { cell = i }) end
            if ok == false then
                violations[#violations + 1] = { kind = why, reason = why, cell = i, terrain = type(terrains[i]) == "table" and (terrains[i].name or terrains[i].type) or terrains[i] }
            end
        end
    elseif formation == "disorder" or formation == "pgd" then
        -- 混乱/PGD 可在任意地形，无需地形数据。
    elseif formation ~= "column" and formation ~= "line" and formation ~= "square"
        and formation ~= "skirmish" and formation ~= "march_column" and formation ~= "general" then
        -- 炮兵状态等
    else
        -- 12.4-12.10 要求地形数据；缺地形不能默认开阔地。
        return missing("terrain_missing")
    end
    if arm == "aaw" and formation ~= "march_column" and formation ~= "disorder" and formation ~= "pgd" then
        violations[#violations + 1] = { kind = "aaw_formation_invalid", reason = "aaw_formation_invalid" }
    end

    if formation == "column" then
        if arm == "infantry" then
            requiredCells = 1
            if cells ~= 1 then violations[#violations + 1] = { kind = "column_infantry_single_cell", reason = "column_infantry_single_cell" } end
        elseif arm == "cavalry" then
            requiredCells = ceil(strength / 4)
            if requiredCells < 1 then requiredCells = 1 end
            if cells < requiredCells then
                violations[#violations + 1] = { kind = "cavalry_column_cells_too_few", reason = "cavalry_column_cells_too_few", required = requiredCells, cells = cells }
            elseif cells > requiredCells then
                violations[#violations + 1] = { kind = "cavalry_column_cells_too_many", reason = "cavalry_column_cells_too_many", required = requiredCells, cells = cells }
            end
        elseif arm == "artillery" then
            violations[#violations + 1] = { kind = "artillery_form_uses_limbered_unlimbered", reason = "artillery_form_uses_limbered_unlimbered" }
        else
            violations[#violations + 1] = { kind = "formation_arm_invalid", reason = "formation_arm_invalid" }
        end
    elseif formation == "line" then
        if arm == "infantry" then
            if cells ~= 1 and cells ~= 2 then
                violations[#violations + 1] = { kind = "line_infantry_cells_must_be_one_or_two", reason = "line_infantry_cells_must_be_one_or_two" }
            end
            if cells == 2 and strength < 5 then
                violations[#violations + 1] = { kind = "line_infantry_two_cells_requires_5", reason = "line_infantry_two_cells_requires_5", strength = strength }
            end
        elseif arm == "cavalry" then
            requiredCells = ceil(strength / 4)
            if requiredCells < 1 then requiredCells = 1 end
            if cells > requiredCells then
                violations[#violations + 1] = { kind = "line_cavalry_cells_exceed_max", reason = "line_cavalry_cells_exceed_max", max = requiredCells, cells = cells }
            end
            if cells > 1 then notes[#notes + 1] = "multi_hex_line_cavalry_plus_1_mp" end
        elseif arm == "artillery" then
            violations[#violations + 1] = { kind = "artillery_form_uses_limbered_unlimbered", reason = "artillery_form_uses_limbered_unlimbered" }
        else
            violations[#violations + 1] = { kind = "formation_arm_invalid", reason = "formation_arm_invalid" }
        end
    elseif formation == "square" then
        if arm ~= "infantry" then
            violations[#violations + 1] = { kind = "square_requires_infantry", reason = "square_requires_infantry" }
        end
        if cells ~= 1 then
            violations[#violations + 1] = { kind = "square_single_cell", reason = "square_single_cell" }
        end
        local infPoints = spec.infantry_points
        if infPoints == nil and arm == "infantry" then
            infPoints = strength
        end
        if arm ~= "infantry" then
            -- 非步兵方阵已记录 square_requires_infantry，不再要求步兵点数数据。
            infPoints = nil
        end
        if infPoints ~= nil and infPoints < 3 then
            if spec.nonvoluntary == true then
                immediateDisorder = true
                violations[#violations + 1] = {
                    kind = "square_below_minimum_nonvoluntary", reason = "square_below_minimum_nonvoluntary",
                    immediate_disorder = true, infantry_points = infPoints
                }
            else
                violations[#violations + 1] = {
                    kind = "square_requires_3_infantry_points", reason = "square_requires_3_infantry_points",
                    infantry_points = infPoints, artillery_not_counted = true
                }
            end
        end
    elseif formation == "skirmish" then
        local capable = spec.skirmish_capable
        if capable == nil then
            if arm == "infantry" and (spec.range == 2 or spec.cornet == true) then capable = true
            elseif arm == "cavalry" and spec.skirmish_value ~= nil then capable = true end
        end
        if capable == nil then return missing("skirmish_capability_missing") end
        if capable ~= true then
            violations[#violations + 1] = { kind = "not_skirmish_capable", reason = "not_skirmish_capable" }
        end
        if arm == "infantry" then
            requiredCells = strength <= 3 and 1 or 2
            if cells ~= requiredCells then
                violations[#violations + 1] = { kind = "skirmish_infantry_cells_invalid", reason = "skirmish_infantry_cells_invalid", required = requiredCells, cells = cells }
            end
        elseif arm == "cavalry" then
            requiredCells = 2
            if cells ~= 2 then
                violations[#violations + 1] = { kind = "skirmish_cavalry_always_two_cells", reason = "skirmish_cavalry_always_two_cells", required = 2, cells = cells }
            end
        else
            violations[#violations + 1] = { kind = "skirmish_arm_invalid", reason = "skirmish_arm_invalid" }
        end
    elseif formation == "march_column" then
        if spec.presentation_is_minimum == false then
            violations[#violations + 1] = { kind = "march_column_requires_minimum_presentation", reason = "march_column_requires_minimum_presentation" }
        end
        if arm == "infantry" or arm == "cavalry" then
            requiredCells = ceil(strength / 4)
            if requiredCells < 1 then requiredCells = 1 end
        elseif arm == "artillery" then
            requiredCells = ceil(strength)
            if requiredCells < 1 then requiredCells = 1 end
            if spec.artillery_state ~= nil and spec.artillery_state ~= "limbered" then
                violations[#violations + 1] = { kind = "march_column_requires_limbered_artillery", reason = "march_column_requires_limbered_artillery" }
            end
        elseif arm == "aaw" then
            requiredCells = 1
        else
            violations[#violations + 1] = { kind = "march_column_arm_invalid", reason = "march_column_arm_invalid" }
        end
        if requiredCells and cells ~= requiredCells then
            violations[#violations + 1] = {
                kind = "march_column_cells_mismatch", reason = "march_column_cells_mismatch",
                required = requiredCells, cells = cells
            }
        end
        notes[#notes + 1] = "no_zone_and_morale_minus_12"
    elseif formation == "general" then
        if cells ~= 1 then
            violations[#violations + 1] = { kind = "general_formation_single_cell", reason = "general_formation_single_cell" }
        end
    elseif formation == "disorder" or formation == "pgd" then
        if cells ~= 1 then
            violations[#violations + 1] = { kind = "disorder_must_contract_to_single_cell", reason = "disorder_must_contract_to_single_cell", owner_selects_cell = true }
        end
    elseif formation == "limbered" or formation == "unlimbered" then
        if arm ~= "artillery" then
            violations[#violations + 1] = { kind = "artillery_state_only_for_artillery", reason = "artillery_state_only_for_artillery" }
        end
        if cells ~= 1 then
            violations[#violations + 1] = { kind = "artillery_single_cell", reason = "artillery_single_cell" }
        end
    end

    local facingCheck = M.checkFacing({ formation = formation, facing = spec.facing })
    if facingCheck.status == "missing" and formation ~= "disorder" and formation ~= "pgd" and formation ~= "square" then
        -- 朝向缺失是独立缺项，不阻止阵型本身合法性判断，但要在结果中显式列出。
        notes[#notes + 1] = "facing_missing"
    elseif facingCheck.status == "invalid" then
        violations[#violations + 1] = { kind = facingCheck.reason, reason = facingCheck.reason }
    end

    local status = (#violations > 0) and "violation" or "ok"
    return result(status, (#violations > 0) and violations[1].kind or nil, {
        arm = arm, formation = formation, cells = cells,
        required_cells = requiredCells, strength = strength,
        violations = violations, notes = notes,
        immediate_disorder = immediateDisorder,
        facing_type = facingCheck.facing_type,
        line_hex_surcharge = (formation == "line" and arm == "infantry") and 1 or nil,
        old_guard_line = (formation == "line" and arm == "infantry" and spec.old_guard == true) or nil
    })
end

-- 12.6.4 / 12.6.4.1 / 12.9.2 / 12.11.2 / 12.12.2：移动力配额与每格附加消耗。
function M.movementAllowance(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local base = spec.base_mp or spec.printed_mp
    if base == nil then return missing("base_mp_missing") end
    if type(base) ~= "number" or base < 0 then return invalid("base_mp_invalid") end
    local state = spec.state or "good"
    local mult = 1
    if state == "disorder" then mult = 0.5
    elseif state == "pgd" then mult = 1.5
    elseif state ~= "good" then return invalid("unknown_unit_state") end
    local raw = base * mult
    return result("ok", nil, {
        allowance = roundHalfUp(raw), raw = raw, multiplier = mult,
        state = state, printed_mp = base,
        rule = state == "disorder" and "12.11.2" or (state == "pgd" and "12.12.2 / 13.1.1.1" or "13.1.1.1")
    })
end

-- 移动途中陷入混乱：剩余配额减半（½ 进位）。
function M.halveRemaining(remaining)
    if type(remaining) ~= "number" or remaining < 0 then return missing("remaining_mp_missing") end
    return result("ok", nil, { remaining_mp = roundHalfUp(remaining / 2), raw = remaining / 2, rule = "12.11.2" })
end

-- 每格附加 MP：横队步兵 +1/格；多格横队骑兵 +1/格；方阵 +1/格；老近卫军横队步兵同样每格 +1。
function M.movementSurcharge(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local arm = normArm(spec.arm or spec.kind)
    if not arm then return missing("arm_missing") end
    local formation = M.normalizeFormation(spec.formation)
    if not formation then return missing("formation_missing") end
    local cells = spec.cells or 1
    if formation == "pgd" and spec.voluntary ~= false then
        return invalid("pgd_cannot_voluntarily_move", { rule = "12.12.2" })
    end
    local surcharge, rule = 0, nil
    if formation == "line" and arm == "infantry" then
        surcharge, rule = 1, "12.6.4"
        if spec.old_guard == true then
            rule = "12.6.4.1"
        end
    elseif formation == "line" and arm == "cavalry" and cells > 1 then
        surcharge, rule = 1, "12.6.4"
    elseif formation == "square" and arm == "infantry" then
        surcharge, rule = 1, "12.9.2"
    end
    return result("ok", nil, {
        surcharge_per_hex = surcharge, rule = rule, arm = arm, formation = formation,
        old_guard = spec.old_guard == true or nil,
        note = (formation == "line" and arm == "infantry" and spec.old_guard == true) and "每进入另一个格子 +1 MP" or nil
    })
end

-- 12.9.8 / 12.11.4 / 12.12.4 / 12.8.5 / 13.3.4：阵型与状态对士气检定的修正。
-- purpose = "approach" 时方阵的 +6 不适用（12.9.8 例外）；12.9.8 援引。
function M.moraleModifier(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local formation = spec.formation
    local state = spec.state or "good"
    local sources = {}
    local total = 0
    if formation == "square" and spec.purpose ~= "approach" then
        sources[#sources + 1] = { source = "square", value = 6, rule = "12.9.8" }
        total = total + 6
    end
    if formation == "march_column" then
        -- 12.8.5 的 -12 已由 morale.resolve 按单位的 formation 自动计入，这里只作面板
        -- 提示与单选查询用；不要再把这一项塞进 resolve 的 sources，否则会扣两次。
        sources[#sources + 1] = { source = "march_column", value = -12, rule = "12.8.5", auto_in_resolve = true }
        total = total - 12
    end
    if formation == "disorder" or state == "disorder" then
        sources[#sources + 1] = { source = "disorder", value = -3, rule = "12.11.4" }
        total = total - 3
    end
    if formation == "pgd" or state == "pgd" then
        sources[#sources + 1] = { source = "pgd", value = -6, rule = "12.12.4" }
        total = total - 6
    end
    if spec.forced_march == true then
        sources[#sources + 1] = { source = "forced_march", value = -3, rule = "13.3.4" }
        total = total - 3
    end
    return result("ok", nil, { modifier = total, sources = sources })
end

-- 20.1.4 / 12.11.4.1 士气失败后的秩序迁移。
function M.nextStateOnFailure(state)
    if state == "good" then return "disorder" end
    if state == "disorder" then return "pgd" end
    if state == "pgd" then return "pgd" end
    return nil
end

-- 12.11/12.12：多格阵型陷入混乱/PGD时收缩至单个格子，由拥有方选择任意组成格；属于非自愿变阵。
function M.contractToSingleCell(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local formation = spec.state or spec.formation
    if formation ~= "disorder" and formation ~= "pgd" then return invalid("not_disorder_or_pgd") end
    if type(spec.cells) ~= "table" or #spec.cells == 0 then return missing("cells_missing") end
    if spec.chosen_cell ~= nil then
        for _, h in ipairs(spec.cells) do
            if h == spec.chosen_cell then
                return result("ok", nil, { formation = formation, cell = h, cells = { h }, involuntary = true, opportunity_reaction = false, rule = "12.11 / 12.12" })
            end
        end
        return invalid("chosen_cell_not_in_cells")
    end
    if #spec.cells == 1 then
        return result("ok", nil, { formation = formation, cell = spec.cells[1], cells = { spec.cells[1] }, involuntary = true, opportunity_reaction = false, rule = "12.11 / 12.12" })
    end
    return result("ok", nil, {
        formation = formation, needs_owner_choice = true, options = deepcopy(spec.cells),
        involuntary = true, opportunity_reaction = false, rule = "12.11 / 12.12"
    })
end

-- 12.8.4 / 12.11.3 / 12.12.3 战斗与行动限制摘要，供会话/UI 门禁复用。
function M.restrictions(formation, state)
    local restrictions = { can_fire = true, can_assault = true, can_charge = true, can_voluntary_move = true, has_zone = true }
    if formation == "march_column" then
        restrictions.can_fire = false; restrictions.can_assault = false; restrictions.can_charge = false
        restrictions.has_zone = false; restrictions.auto_retreat_when_assaulted = true
    end
    if state == "pgd" or formation == "pgd" then
        restrictions.can_fire = false; restrictions.can_assault = false; restrictions.can_charge = false
        restrictions.can_voluntary_move = false; restrictions.has_zone = false
    end
    if state == "disorder" or formation == "disorder" then
        restrictions.has_zone = true
    end
    if formation == "square" then
        restrictions.zone_all_directions = true
    end
    if formation == "skirmish" and state ~= "disorder" and state ~= "pgd" then
        restrictions.has_zone = true
    end
    return result("ok", nil, restrictions)
end

return M