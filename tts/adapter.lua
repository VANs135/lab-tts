-- 真实 TTS 事件适配器（Issue #25）：选子、拖子落格、逐格移动、坐标换算、
-- GUID <-> 实例绑定与可公开日志。
-- 本文件只做事件与物件的薄适配；规则判断、伤害与反应结算仍由纯 Lua 模块负责。
-- TTS 接口通过 opts.runtime 注入（默认读 TTS 全局），测试可用虚构 runtime 重放事件。
local M = {}

local SAVE_VERSION = 1

local function fail(reason, extra)
    local res = { ok = false, reason = reason }
    if extra then
        for k, v in pairs(extra) do
            res[k] = v
        end
    end
    return res
end

local function deepcopy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[deepcopy(k)] = deepcopy(v)
    end
    return out
end

local function replaceTable(dst, src)
    for k in pairs(dst) do
        dst[k] = nil
    end
    for k, v in pairs(src) do
        dst[k] = v
    end
end

local function contains(list, value)
    for _, item in ipairs(list or {}) do
        if item == value then
            return true
        end
    end
    return false
end

-- 静态编成字段（单位名/兵种/阵营/军归属/营等值）属于构建数据，不属于存档进度。
-- 旧图包/旧存档带来的 rosterState 快照可能缺这些字段（当时 DEFS 没写名与归属）；
-- 读档时把当前构建的静态字段补进缺项，动态字段（兵力/损失/位置）仍以存档为准。
local ROSTER_STATIC_FIELDS = { "name", "kind", "side", "corps", "beq" }
-- 单步被规则拦下时盘面只是无声弹回原格，玩家会当成"拖不动"。按结算理由给一句人话。
local MOVE_REJECT_TEXT = {
    only_front_edge_allowed = "该格不在正面格边内（13.1.6 / 9.3）；要换方向先把算子原地转向，再拖过来",
    line_cannot_enter_from_rear = "横队不能经背面格边进入相邻格（9.3）",
    facing_relation_missing = "读不出朝向对应的格边（朝向/阵型缺）——先把算子摆正再拖",
    facing_ambiguous = "朝向不明确——先把算子摆正到格边或格角再拖",
    enter_enemy_combat_hex = "不能进入敌方战斗单位所在格（13.1.4）",
    terrain_forbidden = "该地形禁止进入（13.1.7.1）",
    infantry_cannot_zone_to_zone = "步兵不能从影响区直接走进另一个影响区（10.2）",
    cavalry_cannot_cavalry_zone_to_zone = "骑兵不能从敌方骑兵影响区直接进另一个（10.2）",
    artillery_cannot_zone_to_zone = "炮兵不能从影响区直接走进另一个影响区（10.2）",
    road_disconnected = "没有沿道路/小径格边行进（12.8.3 / 13.1.7.2）",
}
local function carryRosterStatic(state, freshUnits)
    local units = type(state) == "table" and state.units or nil
    if type(units) ~= "table" or type(freshUnits) ~= "table" then return 0 end
    local filled = 0
    for id, unit in pairs(units) do
        local src = freshUnits[id]
        if type(unit) == "table" and type(src) == "table" then
            for _, field in ipairs(ROSTER_STATIC_FIELDS) do
                if unit[field] == nil and src[field] ~= nil then
                    unit[field] = src[field]
                    filled = filled + 1
                end
            end
        end
    end
    return filled
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t or {}) do
        keys[#keys + 1] = k
    end
    table.sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    return keys
end

local function finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- 极简 JSON 编解码（保存动态记录用；TTS 的 JSON 全局存在时也可由 runtime 覆盖）。
local function jsonEncode(value)
    local t = type(value)
    if value == nil then
        return "null"
    elseif t == "boolean" then
        return value and "true" or "false"
    elseif t == "number" then
        if not finite(value) then
            error("cannot encode non-finite number")
        end
        if value % 1 == 0 then
            return string.format("%d", value)
        end
        return tostring(value)
    elseif t == "string" then
        return '"' .. value:gsub('[%c"\\]', function(ch)
            if ch == '"' then return '\\"' end
            if ch == "\\" then return "\\\\" end
            if ch == "\n" then return "\\n" end
            if ch == "\r" then return "\\r" end
            if ch == "\t" then return "\\t" end
            if ch == "\b" then return "\\b" end
            if ch == "\f" then return "\\f" end
            return string.format("\\u%04x", string.byte(ch))
        end) .. '"'
    elseif t == "table" then
        local count, maxIndex, isArray = 0, 0, true
        for k in pairs(value) do
            count = count + 1
            if type(k) == "number" and k % 1 == 0 and k >= 1 then
                if k > maxIndex then maxIndex = k end
            else
                isArray = false
            end
        end
        if isArray and maxIndex == count then
            local parts = {}
            for i = 1, maxIndex do
                parts[i] = jsonEncode(value[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = sortedKeys(value)
        local parts = {}
        for _, k in ipairs(keys) do
            parts[#parts + 1] = jsonEncode(tostring(k)) .. ":" .. jsonEncode(value[k])
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("cannot encode " .. t)
end

local function jsonDecode(text)
    if type(text) ~= "string" then
        error("json text required")
    end
    local pos = 1
    local length = #text
    local function err(msg)
        error("json: " .. msg .. " at " .. tostring(pos), 0)
    end
    local function skip()
        while pos <= length and text:sub(pos, pos):match("%s") do
            pos = pos + 1
        end
    end
    local parseValue
    local function parseString()
        if text:sub(pos, pos) ~= '"' then
            err("string expected")
        end
        pos = pos + 1
        local out = {}
        while pos <= length do
            local ch = text:sub(pos, pos)
            if ch == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif ch == "\\" then
                pos = pos + 1
                local esc = text:sub(pos, pos)
                local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/",
                    b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
                if esc == "u" then
                    local hex = text:sub(pos + 1, pos + 4)
                    local code = tonumber(hex, 16)
                    if not code or #hex ~= 4 then
                        err("bad unicode escape")
                    end
                    pos = pos + 4
                    if code < 0x80 then
                        out[#out + 1] = string.char(code)
                    elseif code < 0x800 then
                        out[#out + 1] = string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40)
                    else
                        out[#out + 1] = string.char(0xE0 + math.floor(code / 0x1000),
                            0x80 + math.floor((code % 0x1000) / 0x40), 0x80 + code % 0x40)
                    end
                elseif map[esc] then
                    out[#out + 1] = map[esc]
                    pos = pos + 1
                else
                    err("bad escape")
                end
            else
                out[#out + 1] = ch
                pos = pos + 1
            end
        end
        err("unterminated string")
    end
    parseValue = function(depth)
        if depth > 64 then
            err("nesting too deep")
        end
        skip()
        local ch = text:sub(pos, pos)
        if ch == '"' then
            return parseString()
        elseif ch == "{" then
            pos = pos + 1
            local obj = {}
            skip()
            if text:sub(pos, pos) == "}" then
                pos = pos + 1
                return obj
            end
            while true do
                skip()
                local key = parseString()
                skip()
                if text:sub(pos, pos) ~= ":" then
                    err("colon expected")
                end
                pos = pos + 1
                obj[key] = parseValue(depth + 1)
                skip()
                local sep = text:sub(pos, pos)
                if sep == "," then
                    pos = pos + 1
                elseif sep == "}" then
                    pos = pos + 1
                    return obj
                else
                    err("object separator expected")
                end
            end
        elseif ch == "[" then
            pos = pos + 1
            local arr = {}
            skip()
            if text:sub(pos, pos) == "]" then
                pos = pos + 1
                return arr
            end
            while true do
                arr[#arr + 1] = parseValue(depth + 1)
                skip()
                local sep = text:sub(pos, pos)
                if sep == "," then
                    pos = pos + 1
                elseif sep == "]" then
                    pos = pos + 1
                    return arr
                else
                    err("array separator expected")
                end
            end
        elseif text:sub(pos, pos + 3) == "true" then
            pos = pos + 4
            return true
        elseif text:sub(pos, pos + 4) == "false" then
            pos = pos + 5
            return false
        elseif text:sub(pos, pos + 3) == "null" then
            pos = pos + 4
            return nil
        else
            local start = pos
            while pos <= length and text:sub(pos, pos):match("[-+0-9%.eE]") do
                pos = pos + 1
            end
            if pos == start then
                err("value expected")
            end
            local num = tonumber(text:sub(start, pos - 1))
            if not num then
                err("bad number")
            end
            return num
        end
    end
    local value = parseValue(1)
    skip()
    if pos <= length then
        err("trailing content")
    end
    return value
end

local function defaultRuntime()
    local runtime = {}
    function runtime.getObject(guid)
        if type(_G.getObjectFromGUID) == "function" then
            return _G.getObjectFromGUID(guid)
        end
        return nil
    end
    function runtime.broadcast(text)
        if type(_G.broadcastToAll) == "function" then
            _G.broadcastToAll(text)
        end
    end
    -- The saved hex roster omits leaders, markers and setup cards. Measure
    -- the physical footprint at release, not just the number of rule units.
    local frame, placed
    local function landing(guid, obj, point)
        local bounds = obj.getBounds()
        local shape = obj.getBoundsNormalized()
        local pivot = obj.getPosition().y
        local bottom = pivot - bounds.center.y + bounds.size.y / 2
        local yaw = obj.getRotation().y
        local tick = Time and Time.frame_count
        if not tick or tick ~= frame then frame, placed = tick, {} end
        local hits = Physics.cast({
            type = 3, origin = {point.x, point.y + 32, point.z},
            size = {shape.size.x, 0.02, shape.size.z}, orientation = {0, yaw, 0},
            direction = {0, -1, 0}, max_distance = 34, debug = false,
        })
        if type(hits) ~= "table" then return false end
        local top
        for _, hit in ipairs(hits) do
            local other = hit.hit_object
            if other and other ~= obj and not other.held_by_color then
                local id = other.getGUID()
                if id ~= guid and not placed[id] then
                    local b = other.getBounds()
                    local y = b.center.y + b.size.y / 2
                    -- A broad board mesh can be uneven. Its overall bounds
                    -- are not the local playing surface at this hex.
                    if b.size.x > 5 * shape.size.x and b.size.z > 5 * shape.size.z
                        and hit.point and finite(hit.point.y) then y = hit.point.y end
                    if not top or y > top then top = y end
                end
            end
        end
        -- Physics may still report the old transform when multiple pieces
        -- are written in one frame. Reserve each successful placement once.
        for id, slot in pairs(placed) do
            if id ~= guid and math.abs(slot.x-point.x) < (slot.width + shape.size.x)/2
                and math.abs(slot.z-point.z) < (slot.depth + shape.size.z)/2 then
                top = math.max(top or slot.top, slot.top)
            end
        end
        if top then point.y = math.max(point.y, top + bottom + 0.015) end
        return {x=point.x, z=point.z, width=shape.size.x, depth=shape.size.z,
            top=point.y - bottom + bounds.size.y}
    end

    function runtime.place(guid, world, hex)
        local obj = runtime.getObject(guid)
        if obj and obj.setPosition then
            -- setPosition 是物件方法，pcall 里不能再传 obj；位置表必须 x/y/z 齐全，
            -- 否则 TTS 报 "Error converting Table to Vector"。
            local point = {
                x = world.x,
                y = type(world.y) == "number" and world.y or (M.SURFACE_Y or 1.5),
                z = world.z,
            }
            local slot
            if hex and Physics and type(Physics.cast) == "function" then
                local measured, result = pcall(landing, guid, obj, point)
                -- A failed query must never teleport a piece into a stack.
                if not measured or not result then return false end
                slot = result
            end
            local ok, moved = pcall(obj.setPosition, point)
            if not ok or moved == false then return false end
            if slot then
                placed[guid] = slot
                -- Kill drag momentum on the incoming piece only.
                pcall(obj.setVelocity, {0,0,0})
                pcall(obj.setAngularVelocity, {0,0,0})
            end
            return true
        end
        return false
    end
    -- 扫盘用：盘面全部对象与各自的位置。宿主未提供时返回空表，
    -- 由调用方据空结果判定"无法扫盘"，不静默假装装配成功。
    function runtime.listObjects()
        if type(_G.getAllObjects) == "function" then
            local ok, list = pcall(_G.getAllObjects)
            if ok then
                return list
            end
        end
        return {}
    end
    function runtime.position(guid)
        local obj = runtime.getObject(guid)
        if obj == nil then
            return nil
        end
        if type(obj.getPosition) == "function" then
            local ok, point = pcall(obj.getPosition, obj)
            if ok then
                return point
            end
        end
        return obj.position
    end
    -- 管理员判定（TTS 里 host 是坐在 Black 座位上的玩家）。拿不到 Player 表就按"不是管理员"，
    -- 不让面板因此以为任何人都能改阶段。
    function runtime.isHost(playerColor)
        if playerColor == nil then
            return false
        end
        local players = _G.Player
        -- 实机 TTS 的 Player 是 userdata（LuaGlobalPlayer）不是 table，不能按类型挡；
        -- 直接 pcall 索引试座位，取不到就按"不是管理员"。
        if players == nil then
            return false
        end
        local okSeat, seat = pcall(function() return players[tostring(playerColor)] end)
        if not okSeat or seat == nil then
            return false
        end
        local okHost, host = pcall(function() return seat.host end)
        return okHost and host == true
    end
    return runtime
end

local function worldXY(point)
    if type(point) ~= "table" then
        return nil
    end
    if finite(point.x) and finite(point.z) then
        return point
    end
    if finite(point.x) and finite(point.y) then
        return { x = point.x, z = point.y, y = point.y }
    end
    return nil
end

function M.new(opts)
    assert(type(opts) == "table", "adapter options required")
    local self = setmetatable({}, { __index = M })
    self.opts = opts
    self.coords = opts.coords
    self.grid = opts.grid or (opts.bindings and opts.bindings.grid)
    self.roster = opts.roster or opts.rosterModule
    self.rosterState = opts.state or opts.rosterState
    self.runtime = opts.runtime
    if self.runtime == nil then
        self.runtime = defaultRuntime()
    end
    self.edgeTolerance = opts.edgeTolerance
        or (opts.bindings and opts.bindings.edgeTolerance)
        or (self.grid and self.grid.edgeTolerance)
    self.transform = opts.transform or nil
    self.calibration = nil
    self.positions = {}
    self.spans = {}
    self.spanCheck = opts.spanCheck
    self.spanRejects = {}
    self.ruleUnits = opts.ruleUnits and deepcopy(opts.ruleUnits) or nil
    self.stacks = {}
    self.selected = nil
    self.held = nil
    self.action = nil
    self.preview = nil
    self.mode = "free"
    self.log = {}
    self.seq = 0
    self.bindingIssues = {}

    if not self.transform and opts.anchors and self.coords and self.grid then
        local res = self.coords.affine(opts.anchors, self.grid, opts)
        if res.ok then
            self.transform = res
            self.calibration = res
        else
            self.calibration = res
        end
    end
    if opts.positions then
        for guid, hex in pairs(opts.positions) do
            self.positions[guid] = hex
        end
    end
    self:rebuildStacks()
    if opts.selectedHex then
        self:selectHex(opts.selectedHex)
    end
    return self
end

function M:calibrate(anchors, opts)
    if not self.coords or not self.grid then
        return fail("coords and grid required")
    end
    local res = self.coords.affine(anchors, self.grid, opts or self.opts)
    self.calibration = res
    if res.ok then
        self.transform = res
    end
    return res
end

function M:_log(event, fields, quiet)
    self.seq = self.seq + 1
    local entry = fields and deepcopy(fields) or {}
    entry.seq = self.seq
    entry.event = event
    self.log[#self.log + 1] = entry
    if not quiet and self.runtime and self.runtime.broadcast then
        local parts = { tostring(event) }
        for _, key in ipairs({ "guid", "from", "to", "hex", "kind", "actionId", "instance" }) do
            if entry[key] ~= nil then
                parts[#parts + 1] = key .. "=" .. tostring(entry[key])
            end
        end
        self.runtime.broadcast(table.concat(parts, " "))
    end
    return entry
end

function M:logEntries()
    return deepcopy(self.log)
end

function M:rebuildStacks()
    self.stacks = {}
    for _, guid in ipairs(sortedKeys(self.positions)) do
        local hex = self.positions[guid]
        if type(hex) == "string" then
            local list = self.stacks[hex]
            if not list then
                list = {}
                self.stacks[hex] = list
            end
            if not contains(list, guid) then
                list[#list + 1] = guid
            end
        end
    end
end

function M:syncPosition(guid, hex, restoringEliminated, span)
    if self.ruleUnits and self.ruleUnits[guid] and self.ruleUnits[guid].removed==true and not restoringEliminated then
        return fail("eliminated counter cannot occupy a hex")
    end
    if type(guid) ~= "string" or guid == "" then
        return fail("guid required")
    end
    if not self.coords or not self.coords.parseHex(hex) then
        return fail("hex required")
    end
    -- 落子时挂起的跨格信息：只有落在同一格上才取用，之后清掉。
    if span == nil and self.spanPending then
        local pend = self.spanPending[guid]
        if pend and pend.hex == hex then
            span = pend.span
        end
        self.spanPending[guid] = nil
    end
    -- 跨格阵型：算子压在一条格边上就同时占据这两格（延展标记再往外延长，
    -- 那是标记侧的事，这里只认算子自身压住的这两格）。
    if span ~= nil then
        if type(span) ~= "table" or not self.coords.parseHex(span.a)
            or not self.coords.parseHex(span.b) then
            return fail("span needs two hexes")
        end
        if not self.coords.adjacent(span.a, span.b, self.grid) then
            return fail("span hexes must be adjacent")
        end
    end
    local old = self.positions[guid]
    if old and self.stacks[old] then
        local list = self.stacks[old]
        for i = #list, 1, -1 do
            if list[i] == guid then
                table.remove(list, i)
            end
        end
        if #list == 0 then
            self.stacks[old] = nil
        end
    end
    self.positions[guid] = hex
    if span ~= nil then
        self.spans[guid] = {
            a = span.a, b = span.b, side = span.side,
            cells = { span.a, span.b },
        }
        local unit = self.ruleUnits and self.ruleUnits[guid] or nil
        if type(unit) == "table" then
            unit.cells = { span.a, span.b }
            unit.deployed_hexes = 2
        end
    elseif self.spans[guid] ~= nil then
        self.spans[guid] = nil
        local unit = self.ruleUnits and self.ruleUnits[guid] or nil
        if type(unit) == "table" then
            unit.cells = nil
            unit.deployed_hexes = 1
        end
    end
    -- 移动后算子只压住新的两格，延展标记还摆在外面：位置变了就按新的端格重挂一次，
    -- 沿轴接不上的那部分不再算进这个单位。
    if self.spans[guid] ~= nil and self.extensions and type(self.extensions[guid]) == "table"
        and type(self.extensions[guid].hexes) == "table" then
        self:extendCells(guid, self.extensions[guid].hexes)
    end
    local list = self.stacks[hex]
    if not list then
        list = {}
        self.stacks[hex] = list
    end
    if not contains(list, guid) then
        list[#list + 1] = guid
    end
    return { ok = true, guid = guid, from = old, hex = hex }
end

-- 12.3 / 12.6.1 / 12.6.2：多格横队再往外延长靠延展标记表达——玩家把标记摆进
-- 下一个格。只认沿横队轴向的那一格（两端都行），延长后不得超过兵种格数上限：
-- 步兵至多 2 格，骑兵为 ⌈兵力/4⌉ 格。接不上的标记原样退回，不猜归属。
function M:extendCells(guid, hexes)
    local span = self.spans and self.spans[guid] or nil
    local unit = self.ruleUnits and self.ruleUnits[guid] or nil
    if type(span) ~= "table" or type(span.a) ~= "string" or type(span.b) ~= "string" then
        return fail("extension_requires_multi_cell_unit")
    end
    if type(unit) ~= "table" then
        return fail("unit_missing")
    end
    -- 姿态可能还没解析出来（扫盘阶段），这时按横队接；明确不是横队才拒。
    -- 道路纵队的延展标记是另一套（12.8.2：每格 4 点兵力，尾格可不足 4），也在这里接。
    if unit.formation ~= nil and unit.formation ~= "line" and unit.formation ~= "march_column" then
        return fail("extension_requires_line")
    end
    local coords, g = self.coords, self.grid
    local axis = span.side
    if not coords or not axis or not coords.OPPOSITE[axis] then
        return fail("extension_axis_missing")
    end
    local arm = unit.arm or unit.kind
    local maxCells
    if unit.formation == "march_column" then
        -- 12.8.2：道路纵队每格最多 4 点步兵/骑兵，或 1 点炮兵；尾格可以不足。
        local points = tonumber(unit.points)
        if not points or points <= 0 then return fail("march_column_points_missing") end
        if arm == "artillery" then
            maxCells = math.max(1, math.ceil(points))
        else
            maxCells = math.max(1, math.ceil(points / 4))
        end
    elseif arm == "infantry" then
        maxCells = 2
    elseif arm == "cavalry" then
        local points = tonumber(unit.points)
        if not points or points <= 0 then return fail("cavalry_points_missing") end
        maxCells = math.ceil(points / 4)
    else
        return fail("extension_only_for_infantry_or_cavalry_line")
    end
    -- 起点带上已经挂上的延展，重复调用不会把上一次延长的那一格弄丢。
    local cells = {}
    local seed = span.cells or { span.a, span.b }
    for i, hex in ipairs(seed) do cells[i] = hex end
    local pending = {}
    for _, hex in ipairs(hexes or {}) do
        if not coords.parseHex(hex) then return fail("extension_hex_invalid") end
        pending[#pending + 1] = hex
    end
    local changed = true
    while changed do
        changed = false
        for i = #pending, 1, -1 do
            local hex = pending[i]
            if coords.neighbor(cells[#cells], axis, g) == hex then
                cells[#cells + 1] = hex
                table.remove(pending, i)
                changed = true
            elseif coords.neighbor(cells[1], coords.OPPOSITE[axis], g) == hex then
                table.insert(cells, 1, hex)
                table.remove(pending, i)
                changed = true
            end
        end
    end
    if #cells > maxCells then
        return fail("extension_exceeds_cell_limit", { cells = cells, max_cells = maxCells })
    end
    span.cells = cells
    unit.cells = deepcopy(cells)
    unit.deployed_hexes = #cells
    return { ok = true, guid = guid, cells = cells, unassigned = pending,
        max_cells = maxCells, rule = "12.3 / 12.6.1 / 12.6.2" }
end

-- 12.8.2.1：道路纵队的延展标记随单位算子一起走，落到算子刚空出的格；
-- 收缩时相反（标记收回来要付全额移动消耗，那条在变阵账里处理）。
-- 只在道路纵队上做：横队的延展标记代表阵型宽度，玩家自己摆，不跟着走。
function M:_followRoadColumnMarkers(guid, from, to)
    local slot = self.extensions and self.extensions[guid] or nil
    if type(slot) ~= "table" or type(slot.hexes) ~= "table" or #slot.hexes == 0 then
        return nil
    end
    local unit = self.ruleUnits and self.ruleUnits[guid] or nil
    if type(unit) ~= "table" or unit.formation ~= "march_column" then
        return nil
    end
    local coords, g = self.coords, self.grid
    if not coords or not g or type(from) ~= "string" or type(to) ~= "string" then
        return nil
    end
    local dir = nil
    for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
        local ok, nb = pcall(coords.neighbor, from, side, g)
        if ok and nb == to then dir = side; break end
    end
    if not dir then return nil end
    local moved = {}
    for i, hex in ipairs(slot.hexes) do
        local ok, nextHex = pcall(coords.neighbor, hex, dir, g)
        if ok and type(nextHex) == "string" then
            slot.hexes[i] = nextHex
            local marker = slot.guids and slot.guids[i] or nil
            if marker then
                self:_placeObject(marker, nextHex)
            end
            moved[#moved + 1] = { guid = marker, from = hex, to = nextHex }
        end
    end
    return moved
end

-- 跨格阵型读回：该算子压在一条格边上时返回 { a, b, side, cells }，单格单位返回 nil。
function M:spanOf(guid)
    local span = self.spans and self.spans[guid] or nil
    if type(span) ~= "table" then
        return nil
    end
    return deepcopy(span)
end

-- 12.6.3 / 12.6.6.1：横队的受击面。两格时轴向取 span 的 a→b 方向，单格时没有轴；
-- 朝向取算子盘面朝向，地形由装配时注入的 terrainOf 交给规则层（村庄等格没有侧翼）。
-- 规则判定在 core formation.lineSides，这里只做盘面到规则的转接。
function M:lineSides(guid)
    local span = self.spans and self.spans[guid] or nil
    local labels = nil
    local cells = 1
    if type(span) == "table" then
        local CELL_LABELS = { "a", "b", "c", "d", "e", "f" }
        local list = span.cells or { span.a, span.b }
        cells = #list
        labels = {}
        for i = 1, cells do labels[i] = CELL_LABELS[i] end
    end
    local unit = self.ruleUnits and self.ruleUnits[guid] or nil
    if type(unit) ~= "table" then
        return nil, "unit_missing"
    end
    local facing = unit.facing
    if type(facing) ~= "string" and type(facing) ~= "table" then
        return nil, "facing_missing"
    end
    local rules = self.opts and self.opts.formation or nil
    if type(rules) ~= "table" or type(rules.lineSides) ~= "function" then
        return nil, "formation_module_missing"
    end
    local hex = (type(span) == "table" and span.a) or (self.positions and self.positions[guid]) or unit.hex
    local terrain = nil
    if type(self.opts.terrainOf) == "function" and hex then
        terrain = self.opts.terrainOf(hex)
    end
    local res = rules.lineSides({
        cells = cells,
        labels = labels,
        axis = type(span) == "table" and span.side or nil,
        facing = facing,
        terrain = terrain,
    })
    if type(res) ~= "table" or res.status ~= "ok" then
        return nil, (type(res) == "table" and res.reason) or "line_sides_failed"
    end
    return res
end

-- 12.6.6：把横队的每条侧翼边判成"防御侧翼（按前方）"还是真侧翼。
-- 侧翼格内若是同为横队的相邻友军，且该格正是它的前方格，这条边就算防御侧翼。
function M:defenseSides(guid)
    local base, reason = self:lineSides(guid)
    if type(base) ~= "table" then
        return nil, reason
    end
    local rules = self.opts and self.opts.formation or nil
    if type(rules) ~= "table" or type(rules.refusedFlank) ~= "function" then
        return nil, "formation_module_missing"
    end
    local coords = self.coords
    local grid = self.grid
    if type(coords) ~= "table" or type(coords.neighbor) ~= "function" or type(grid) ~= "table" then
        return nil, "coords_missing"
    end
    local span = self.spans and self.spans[guid] or nil
    local out = {
        cells = base.cells, labels = base.labels, front = {}, rear = base.rear, flank = {},
        refused_flank = {}, facing_edges = base.facing_edges,
        no_flank = base.no_flank, rule = base.rule,
    }
    for _, f in ipairs(base.front) do
        out.front[#out.front + 1] = { cell = f.cell, side = f.side }
    end
    local spanCells = type(span) == "table" and (span.cells or { span.a, span.b }) or nil
    local labelIndex = {}
    for i = 1, #(base.labels or {}) do labelIndex[base.labels[i]] = i end
    for _, f in ipairs(base.flank) do
        local hex
        if type(spanCells) == "table" then
            local idx = labelIndex[f.cell]
            hex = idx and spanCells[idx] or nil
        else
            hex = (self.positions and self.positions[guid])
                or (self.ruleUnits[guid] and self.ruleUnits[guid].hex)
        end
        local to = hex and coords.neighbor(hex, f.side, grid) or nil
        local verdict = { cell = f.cell, side = f.side, refused = false, by = nil, hex = to }
        local mine = self.ruleUnits[guid] and self.ruleUnits[guid].side or nil
        if to then
            local stack = self:stackAt(to)
            for _, other in ipairs(stack.guids) do
                local u = self.ruleUnits and self.ruleUnits[other] or nil
                if u and u.formation == "line" and mine ~= nil and u.side == mine then
                    local theirs = self:lineSides(other)
                    if type(theirs) == "table" then
                        local fr = rules.refusedFlank({ side = f.side, friend_front = theirs.front })
                        if type(fr) == "table" and fr.status == "ok" and fr.refused then
                            verdict.refused = true
                            verdict.by = other
                            break
                        end
                    end
                end
            end
        end
        if verdict.refused then
            out.front[#out.front + 1] = { cell = f.cell, side = f.side }
            out.refused_flank[#out.refused_flank + 1] = verdict
        else
            out.flank[#out.flank + 1] = verdict
        end
    end
    return out
end

-- 跨格资格：交给装配时注入的 spanCheck（走 12.6.1/12.6.2 的格数规则）。
-- 没有注入就一律放行——adapter 自己不懂规则，不擅自拦。
function M:checkSpan(guid, span)
    if type(self.spanCheck) ~= "function" then
        return true
    end
    local unit = self.ruleUnits and self.ruleUnits[guid] or nil
    if type(unit) ~= "table" then
        return true
    end
    local ok, why = self.spanCheck(unit, span)
    if ok == false then
        return false, why or "span_not_allowed"
    end
    return true
end

function M:describeGuid(guid)
    local info = { guid = guid }
    if self.roster and self.rosterState then
        local inst = self.roster.resolve(self.rosterState, guid)
        if inst then
            info.instance = inst.id
            info.unitId = inst.unitId
            info.repr = inst.repr
            info.state = inst.state
            local unit = self.rosterState.units and self.rosterState.units[inst.unitId]
            if unit then
                info.side = unit.side
                info.kind = unit.kind
            end
        end
    end
    local span = self:spanOf(guid)
    if span then
        info.cells = span.cells
        info.spanSide = span.side
    end
    return info
end

function M:stackAt(hex)
    local out = { hex = hex, guids = {}, instances = {}, unitIds = {}, count = 0 }
    for _, guid in ipairs(self.stacks[hex] or {}) do
        local info = self:describeGuid(guid)
        out.guids[#out.guids + 1] = guid
        if info.instance then
            out.instances[#out.instances + 1] = info.instance
        end
        if info.unitId and not contains(out.unitIds, info.unitId) then
            out.unitIds[#out.unitIds + 1] = info.unitId
        end
    end
    out.count = #out.guids
    return out
end

function M:selectHex(hex)
    self.selected = self:stackAt(hex)
    return deepcopy(self.selected)
end

function M:selectedStack()
    return self.selected and deepcopy(self.selected) or nil
end

function M:_object(object, explicitWorld)
    local obj = object
    local guid
    if type(object) == "string" then
        guid = object
        if self.runtime and self.runtime.getObject then
            local ok, got = pcall(self.runtime.getObject, object)
            obj = ok and got or nil
        end
    elseif object ~= nil then
        -- table 与 userdata 都走这里：实机 TTS 的物件是 userdata（LuaGameObjectScript），
        -- 对未知字段索引会直接抛错，所以取 guid 的每一步都要 pcall 兜底。
        local okGuid, got = pcall(function()
            if type(object.getGUID) == "function" then
                return object:getGUID()
            end
            return object.guid or object.GUID or object.id
        end)
        if okGuid and type(got) == "string" then
            guid = got
        end
    end
    if type(guid) ~= "string" or guid == "" then
        return nil, nil, nil
    end
    local world = explicitWorld
    if not world and obj ~= nil then
        -- 位置同样兼容 userdata：先试 getPosition（TTS 返回 x/y/z 表），
        -- 再退 position/world 字段，最后试物件本身是不是坐标点。
        local okPos, got = pcall(function()
            if type(obj.getPosition) == "function" then
                return obj:getPosition()
            end
            return nil
        end)
        if okPos and got ~= nil then
            world = got
        else
            local okField, field = pcall(function() return obj.position or obj.world end)
            if okField and field ~= nil then
                world = field
            else
                local okX, hasX = pcall(function() return obj.x ~= nil end)
                if okX and hasX then
                    world = obj
                end
            end
        end
    end
    return guid, obj, worldXY(world)
end

function M:_hexFromWorld(world, opts)
    if not world or not self.coords or not self.grid or not self.transform then
        return fail("calibrated board transform and world point required")
    end
    local o = { edgeTolerance = self.edgeTolerance }
    if opts then
        for k, v in pairs(opts) do
            o[k] = v
        end
    end
    return self.coords.worldToHex(world, self.transform, self.grid, o)
end

function M:_worldOfHex(hex)
    if not self.coords or not self.grid or not self.transform then
        return nil
    end
    local c = self.coords.hexCenter(hex, self.grid)
    if not c then
        return nil
    end
    return self.coords.imageToWorld(c, self.transform)
end

function M:_placeObject(guid, hex)
    if not self.runtime or type(self.runtime.place) ~= "function" then
        return
    end
    local world = self:_worldOfHex(hex)
    if world then
        local ok, result = pcall(self.runtime.place, guid, world, hex)
        return ok and result ~= false and not (type(result) == "table" and result.ok == false)
    end
end

-- 被动标记要摆到单位所在格的格心，这里对外给出该格的 world 坐标。
-- 内部 _worldOfHex 只给图面平面坐标（x/z），TTS 的 setPosition 需要完整 x/y/z，
-- 缺 y 会报 "Error converting Table to Vector"，所以要补上棋盘表面高度。
function M:worldOfHex(hex)
    local p = self:_worldOfHex(hex)
    if type(p) ~= "table" then
        return nil
    end
    local y = type(p.y) == "number" and p.y or (self.surfaceY or M.SURFACE_Y or 1.5)
    return { x = p.x, y = y, z = p.z }
end

-- Removal preserves the physical counter and binding. The user moves it
-- off the calibrated board; only that observed location permits removal.
function M:checkElimination(guid,opts)
    local unit=self.ruleUnits and self.ruleUnits[guid]
    local kind=unit and (unit.arm or unit.kind)
    local pendingZero=type(opts)=="table" and opts.zero_on_apply==true
    if not unit or (kind~="infantry" and kind~="artillery" and kind~="cavalry")
        or (not pendingZero and (unit.points~=0 or unit.strength~=0))
        or unit.removed==true or self.positions[guid]~=unit.hex then
        return fail("destroyed bound counter required")
    end
    local action=self:_actionActive()
    if action and contains(self:_actionGuids(action),guid) then return fail("finish or cancel active move before elimination") end
    local _,obj,point=self:_object(guid)
    if not obj or not point or not self.transform then return fail("calibrated counter position required") end
    local located=self:_hexFromWorld(point)
    if located.ok or located.reason~="outside map" then return fail("place destroyed counter outside calibrated map") end
    return {ok=true,hex=unit.hex}
end
-- A spent but intact caisson is sent to the battery box, not destroyed.
function M:checkAmmoWagonRetirement(guid)
    local unit=self.ruleUnits and self.ruleUnits[guid]
    if not unit or (unit.arm or unit.kind)~="caisson" or unit.ammo~=0 or unit.removed==true
        or unit.destroyed==true or unit.wrecked==true or self.positions[guid]~=unit.hex then
        return fail("exhausted bound intact caisson required")
    end
    local action=self:_actionActive()
    if action and contains(self:_actionGuids(action),guid) then return fail("finish or cancel active move before caisson retirement") end
    local _,obj,point=self:_object(guid)
    if not obj or not point or not self.transform then return fail("calibrated caisson position required") end
    local located=self:_hexFromWorld(point)
    if located.ok or located.reason~="outside map" then return fail("move exhausted caisson to its off-board battery box") end
    return {ok=true,hex=unit.hex}
end
function M:observeAmmoWagonOffboard(guid)
    local unit=self.ruleUnits and self.ruleUnits[guid]
    if not unit or (unit.arm or unit.kind)~="caisson" or unit.removed~=true
        or unit.ammo_status~="reinforcement_pending" or unit.ammo~=0 or self.positions[guid]~=nil then
        return fail("reinforcement pending caisson required")
    end
    local _,obj,point=self:_object(guid)
    if not obj or not point or not finite(point.y) or not self.transform then return fail("calibrated battery box world point required") end
    local located=self:_hexFromWorld(point)
    if located.ok or located.reason~="outside map" then return fail("caisson must still be in battery box") end
    return {ok=true,point={x=point.x,y=point.y,z=point.z}}
end
function M:placeAmmoWagonOffboard(guid,point)
    if type(point)~="table" or not finite(point.x) or not finite(point.y) or not finite(point.z) then return fail("battery box point missing") end
    local located=self:_hexFromWorld(point)
    if located.ok or located.reason~="outside map" then return fail("battery box point no longer verified") end
    if not self.runtime or type(self.runtime.place)~="function" then return fail("battery box placement unavailable") end
    local ok,res=pcall(self.runtime.place,guid,point)
    if not ok or res==false or (type(res)=="table" and res.ok==false) then return fail("battery box placement failed") end
    return {ok=true}
end
function M:forgetEliminatedPosition(guid)
    local old=self.positions[guid]
    self.positions[guid]=nil
    self:rebuildStacks()
    if self.selected and old==self.selected.hex then
        self.selected=self.stacks[old] and self:stackAt(old) or nil
    end
    if self.held and self.held.guid==guid then self.held=nil end
    if self.preview and self.preview.guid==guid then self.preview=nil end
    return {ok=true}
end
function M:placeRestoredCounter(guid,hex)
    local world=self:_worldOfHex(hex)
    if not world or not self.runtime or type(self.runtime.place)~="function" then return fail("restore counter placement unavailable") end
    local ok,res=pcall(self.runtime.place,guid,world,hex)
    if not ok or res==false or (type(res)=="table" and res.ok==false) then return fail("restore counter placement failed") end
    return {ok=true}
end

function M:onClick(player, object, world)
    local guid, _obj, point = self:_object(object, world)
    if not guid then
        return fail("object guid required")
    end
    if self.ruleUnits and self.ruleUnits[guid] and self.ruleUnits[guid].removed==true then return fail("counter eliminated") end
    local hex = self.positions[guid]
    if not hex and point then
        local located = self:_hexFromWorld(point)
        if located.ok and not located.ambiguous then
            hex = located.hex
            self:syncPosition(guid, hex)
        end
    end
    if hex then
        self:selectHex(hex)
    else
        local info = self:describeGuid(guid)
        self.selected = {
            hex = nil,
            guids = { guid },
            instances = info.instance and { info.instance } or {},
            unitIds = info.unitId and { info.unitId } or {},
            count = 1,
        }
    end
    return {
        ok = true,
        kind = "select",
        guid = guid,
        selected = deepcopy(self.selected),
        declared = false,
        actionActive = self:_actionActive() ~= nil,
        changed = false,
        moved = false,
        triggeredOpportunity = false,
    }
end

-- 按每枚算子的旋转事件累计目标。手持时调整宿主的目标档位，
-- 松手后再按最终姿态测量堆顶。不用逐帧扫描全桌。
local function counterYaw(self, guid, obj)
    local step = self.opts.bindings and self.opts.bindings.rotationStep
    local unit = self.ruleUnits and self.ruleUnits[guid]
    if not finite(step) or step <= 0 or not unit or unit.removed then return end
    local ok, yaw = pcall(function() return obj.getRotation().y end)
    if ok and finite(yaw) then return (math.floor(yaw / step + 0.5) * step) % 360 end
end

local function previewSpin(self, guid, obj, pending)
    -- TTS 的 held_spin_index 固定分为 24 档，每档 15°，与玩家工具栏档位无关。
    -- 原生输入在事件后仍会写一次档位。下一帧只应用同一枚算子最新的请求。
    if not Wait or not Wait.frames or pending.y % 15 ~= 0 then return end
    Wait.frames(function()
        if not self._spins or self._spins[guid] ~= pending then return end
        local unit = self.ruleUnits and self.ruleUnits[guid]
        if not unit or unit.removed then return end
        pcall(function()
            if not obj.held_by_color or obj.held_by_color == "" then return end
            local index = pending.y / 15
            if obj.held_spin_index ~= index then obj.held_spin_index = index end
        end)
    end, 1)
end

local function applySpin(self, guid, obj, pending)
    if not pending or not self._spins or self._spins[guid] ~= pending then return end
    self._spins[guid] = nil
    local unit = self.ruleUnits and self.ruleUnits[guid]
    if not unit or unit.removed then return end
    -- 保留实体的正反面和倾角，避免本次朝向校正触发翻面。
    pcall(function()
        local r = obj.getRotation()
        if math.abs((r.y - pending.y + 180) % 360 - 180) > 0.1 then
            obj.setRotation({x=r.x, y=pending.y, z=r.z})
        end
    end)
end

function M:onRotate(object, spin, flip, player, oldSpin, oldFlip)
    local step = self.opts.bindings and self.opts.bindings.rotationStep
    if not step or not finite(spin) or not finite(oldSpin) then return end
    local guid, obj = self:_object(object)
    local unit = guid and self.ruleUnits and self.ruleUnits[guid]
    if not unit or unit.removed or not obj then return end
    local delta = (spin - oldSpin + 180) % 360 - 180
    -- F 翻面也会把实体吸到个人档位，即使新旧 spin 都报 135°，实体可能仍是 120°。
    local flipping = flip ~= nil and oldFlip ~= nil and flip ~= oldFlip
    if not flipping and math.abs(delta) < 0.1 then return end
    self._spins = self._spins or {}
    local prior = self._spins[guid]
    -- oldSpin 是宿主按个人档位取整后的值，不能拿来当实际起始朝向。
    local start = prior and prior.y or counterYaw(self, guid, obj)
    if not start then return end
    local held = obj.held_by_color and obj.held_by_color ~= ""
    local pending = {y=flipping and start or (start + (delta > 0 and step or -step)) % 360}
    self._spins[guid] = pending
    if held then
        previewSpin(self, guid, obj, pending)
        return
    end
    -- Q/E 原地旋转没有松手事件。只让连续按键的最后一次回调生效。
    local function finish() applySpin(self, guid, obj, pending) end
    if Wait and Wait.time then Wait.time(finish, 0.3) else finish() end
end

-- 选子/拾起：只记录选中堆叠与拖动起点，不创建行动、不宣告、不触发反应。
-- 移动反应绑定原算子和落点。换手、放回原格或换路径都不能抹掉已掷的检定。
function M:pendingRuleMove()
    local active=self:_actionActive()
    local pending=active and active.rulePending
    if pending and pending.reason=="reaction_or_morale_pending" and pending.detail
        and self.panel and self.panel.movementPrompt then return active end
end

function M:onPickUp(player, object, world)
    if self.limitChoice and self.limitChoice.request.player==player then
        self.limitChoice=nil
        if self.panel then self.panel:showPhase() end
    end
    local guid, _obj, point = self:_object(object, world)
    if not guid then
        return fail("object guid required")
    end
    if self.ruleUnits and self.ruleUnits[guid] and self.ruleUnits[guid].removed==true then return fail("counter eliminated") end
    if self._dropDedupe then self._dropDedupe[guid] = nil end
    local waiting=self:pendingRuleMove()
    if waiting and self.ruleUnits[guid] and not contains(self:_actionGuids(waiting),guid) then
        return fail("finish pending movement reaction first")
    end
    -- TTS 的两个拾取回调会连发。先记住原角度，只搬动时也能抵消宿主的 45° 取整。
    local prior = self._spins and self._spins[guid]
    local yaw = prior and prior.y or counterYaw(self, guid, _obj)
    if yaw then
        self._spins = self._spins or {}
        self._spins[guid] = {y=yaw}
        previewSpin(self, guid, _obj, self._spins[guid])
    end
    -- 非算子物件（阵型标记、签、卡片）被拎起来了：面板的阵型标记扫描缓存作废。
    if not (self.ruleUnits and self.ruleUnits[guid]) then
        self:_invalidatePostureMarkers()
    end
    if self.spanPending then
        self.spanPending[guid] = nil
    end
    -- 换了一枚算子就撤掉上一枚的可达高亮。但整堆拿起（粘滞提示牌压在堆叠上、
    -- TTS 一次拎起一串）会连发多个拾起事件：手里已经有东西时属于同一批，
    -- 不清上一枚的可达域，否则声明还在、高亮却没了，落回原格也撤不掉声明。
    local sameBatch = self.held ~= nil
    if self.reach and self.reach.guid ~= guid and not sameBatch then
        self:_clearReach()
    end
    -- 换手＝上一枚算子的移动就此收尾（面板没有单独的"结束移动"入口，玩家去拾下一枚
    -- 就是这一步结束）。不收尾的话残留的 declared/moving 会挡住后面每一枚算子的
    -- 自动声明与可达域：实机里一步被规则拦下后，其余算子拾起全无高亮、落子走自由摆放。
    if not sameBatch then
        self:_closeMoveForSwitch(guid)
    end
    local hex = self.positions[guid]
    if hex then
        -- 若该格已有同堆叠索引，保留；否则补登记。
        local list = self.stacks[hex]
        if not list then
            self:syncPosition(guid, hex)
        elseif not contains(list, guid) then
            self:syncPosition(guid, hex)
        end
    elseif point then
        local located = self:_hexFromWorld(point)
        if located.ok and not located.ambiguous then
            hex = located.hex
            self:syncPosition(guid, hex)
        end
    end
    if hex then
        self:selectHex(hex)
    else
        local info = self:describeGuid(guid)
        self.selected = {
            hex = nil,
            guids = { guid },
            instances = info.instance and { info.instance } or {},
            unitIds = info.unitId and { info.unitId } or {},
            count = 1,
        }
    end
    self.held = { guid = guid, hex = hex, player = player }
    self.lastPickPlayer = player
    local autoMove = nil
    if hex then
        autoMove = self:_beginAutoMove(player, guid, hex)
    end
    return {
        ok = true,
        kind = "select",
        guid = guid,
        player = player,
        hex = hex,
        selected = deepcopy(self.selected),
        declared = autoMove ~= nil and autoMove.ok == true,
        autoMove = autoMove,
        actionActive = self:_actionActive() ~= nil,
        changed = false,
        moved = false,
        triggeredOpportunity = false,
    }
end

-- 拾起即开始移动：能走规则通道的单位自动声明一次移动并算出可达域，
-- 落格交给 _moveDrop 逐格结算（反应射击在同一处中断）。
-- 通道不齐（没有相对移动规则或上下文）就不自动声明，保持原来的自由摆放。
-- 阵型与朝向都是盘面状态（标记/翻面/朝向由玩家按规则摆出来），程序不推断：
-- 拾起时先让面板按盘面重读一次（tts/posture.lua），读得出来就直接声明移动；
-- 读不出来才 pending，由面板提示玩家摆正后点「重新读取」。
local function readBoardPosture(panel, guid, unit)
    local arm = unit and (unit.arm or unit.kind) or nil
    if arm ~= "infantry" and arm ~= "cavalry" and arm ~= "artillery" then
        -- 将领不决定阵型与朝向（9.1），不需要读。
        return nil
    end
    if not panel or type(panel.readPosture) ~= "function" then
        return nil
    end
    local ok, res = pcall(panel.readPosture, panel, guid)
    if ok and type(res) == "table" and res.ok == true then
        return nil
    end
    return (ok and type(res) == "table" and res.undetermined) or "posture_read_failed"
end

-- 该单位当前压着的格（多格阵型靠盘面跨格/延展标记给出）。
local function unitCellList(self, guid, unit)
    local span = self.spans and self.spans[guid] or nil
    if type(span) == "table" then
        local list = span.cells or { span.a, span.b }
        if type(list) == "table" and #list > 0 then return list end
    end
    local cells = unit and unit.cells
    if type(cells) == "table" and #cells > 0 then return cells end
    if type(unit) == "table" and type(unit.hex) == "string" then return { unit.hex } end
    return {}
end

-- 12.2 / 12.3.7：玩家在盘面上把算子摆成另一个阵型，就是主动变阵，要按阵型改变消耗表花 MP；
-- 多格骑兵横队与连纵队的原地 90° 互换（连半回旋）由规则层自动按 1MP 结算。
-- 12.3.6：占格数一起变了（横队延展/收缩、多格阵型之间直接变阵）时，另付通过地形的 MP。
-- 结账口径：adapter 记一份"已结清的阵型 + 占格"基线，本局第一次见到该单位视为已结清
-- （部署不收费），之后每次读到不一样的摆法就挂一笔账，等下一次移动用 pre_cost 一并扣掉。
function M:_settleFormation(guid)
    local unit = self.ruleUnits and self.ruleUnits[guid] or nil
    if type(unit) ~= "table" then return nil end
    self.formationPaid = self.formationPaid or {}
    local nowCells = unitCellList(self, guid, unit)
    local now = unit.formation
    local paid = self.formationPaid[guid]
    if type(paid) == "string" then paid = { formation = paid } end
    if paid == nil then
        self.formationPaid[guid] = { formation = now, cells = deepcopy(nowCells) }
        return nil
    end
    local paidCells = type(paid.cells) == "table" and paid.cells or {}
    -- 基线里没记过阵型（那时盘面读不出来）不算"变阵"，只补记。
    local formationChanged = false
    if paid.formation == nil then
        paid.formation = now
    elseif now ~= nil and now ~= paid.formation then
        formationChanged = true
    end
    -- 只有多格阵型才有"延展/收缩"；单格单位换格是移动，不是变阵。
    local multiCell = #paidCells > 1 or #nowCells > 1
    local added, removed = {}, {}
    local cellsChanged = false
    if multiCell then
        local paidSet, nowSet = {}, {}
        for _, h in ipairs(paidCells) do if type(h) == "string" then paidSet[h] = true end end
        for _, h in ipairs(nowCells) do if type(h) == "string" then nowSet[h] = true end end
        for _, h in ipairs(nowCells) do if not paidSet[h] then added[#added + 1] = h end end
        for _, h in ipairs(paidCells) do if not nowSet[h] then removed[#removed + 1] = h end end
        cellsChanged = #added > 0 or #removed > 0 or #paidCells ~= #nowCells
    end
    if not formationChanged and not cellsChanged then return nil end
    local arm = unit.arm or unit.kind
    -- 12.3.4 / 12.3.1：延展或收缩的成本是"通过"这些格的 MP。各格是同时往外/往里推的，
    -- 所以一段连续推移只按最远端那条链计一次（12.3.1 原文：5 格横队收缩到中央格花 2MP，
    -- 因为最外侧骑兵需通过 2 格；收缩到最左格花 4MP）。两端同时往中间收时取两支的较大者。
    -- 步兵每格另 +1（12.3.4.1）。地形成本取不到就明确报缺，不拿 0 顶。
    local extendTotal, extensionCells = 0, 0
    -- 12.8.2.1：道路纵队收缩时，每个延展标记"花费全额移动消耗以重新加入单位算子
    -- （依然视为使用道路/小路移动）"——按道路值全额计，不按该格实际地形，也不加步兵 +1。
    local roadColumn = (paid.formation == "march_column") or (now == "march_column")
    local costRule = nil
    if #added > 0 or #removed > 0 then
        local costOf = self.opts.terrainMoveCost
        if type(costOf) ~= "function" then
            return { ok = false, reason = "extension_terrain_cost_missing", from = paid.formation, to = now,
                added = added, removed = removed }
        end
        local function chainCost(list, contracting)
            local sum = 0
            local road = roadColumn and contracting == true
            for _, hex in ipairs(list) do
                local base
                if road then
                    base = costOf(hex, arm, "道路")
                else
                    base = costOf(hex, arm)
                end
                if type(base) ~= "number" then return nil, hex end
                sum = sum + base + ((arm == "infantry" and not road) and 1 or 0)
            end
            return sum, #list
        end
        local function segments(fromList, keepSet)
            local head, tail = {}, {}
            local i = 1
            while i <= #fromList and type(fromList[i]) == "string" and not keepSet[fromList[i]] do
                head[#head + 1] = fromList[i]; i = i + 1
            end
            local j = #fromList
            while j >= i and type(fromList[j]) == "string" and not keepSet[fromList[j]] do
                tail[#tail + 1] = fromList[j]; j = j - 1
            end
            return head, tail
        end
        local paidSet, nowSet = {}, {}
        for _, h in ipairs(paidCells) do if type(h) == "string" then paidSet[h] = true end end
        for _, h in ipairs(nowCells) do if type(h) == "string" then nowSet[h] = true end end
        -- 收缩链（paid 里有、now 里没有的格）与延展链分开算，只有收缩链走 12.8.2.1
        local chains = {}
        if #removed > 0 then
            local head, tail = segments(paidCells, nowSet)
            chains[#chains + 1] = { cells = head, contracting = true }
            chains[#chains + 1] = { cells = tail, contracting = true }
        end
        if #added > 0 then
            local head, tail = segments(nowCells, paidSet)
            chains[#chains + 1] = { cells = head, contracting = false }
            chains[#chains + 1] = { cells = tail, contracting = false }
        end
        for _, chain in ipairs(chains) do
            if #chain.cells > 0 then
                local sum, errHex = chainCost(chain.cells, chain.contracting)
                if sum == nil then
                    return { ok = false, reason = "extension_terrain_cost_missing",
                        hex = errHex, from = paid.formation, to = now }
                end
                if sum > extendTotal then
                    extendTotal = sum; extensionCells = #chain.cells
                    costRule = (roadColumn and chain.contracting) and "12.8.2.1" or nil
                end
            end
        end
    end
    local spec = {
        arm = arm, from = paid.formation, to = now,
        cells = #nowCells > 0 and #nowCells or nil,
        cells_from = #paidCells > 0 and #paidCells or nil,
        cells_to = #nowCells > 0 and #nowCells or nil,
        extend_cost_total = extendTotal > 0 and extendTotal or nil,
        points = unit.points or unit.strength,
    }
    local fn = self.opts.formationChange
    if type(fn) ~= "function" then
        return { ok = false, reason = "formation_change_rule_missing", from = paid.formation, to = now }
    end
    local ok, res = pcall(fn, spec)
    if not ok or type(res) ~= "table" then
        return { ok = false, reason = "formation_change_failed", from = paid.formation, to = now }
    end
    if res.ok ~= true then
        return {
            ok = false, reason = res.reason or "formation_change_rejected",
            detail = res.detail, from = paid.formation, to = now,
        }
    end
    if type(res.cost) ~= "number" or res.cost < 0 then
        return { ok = false, reason = "formation_change_cost_invalid", from = paid.formation, to = now }
    end
    self.formationPaid[guid] = { formation = now, cells = deepcopy(nowCells) }
    if res.cost == 0 then return nil end
    return {
        ok = true, cost = res.cost, from = paid.formation, to = now,
        quarter_turn = res.quarter_turn == true, rule = res.rule or "12.2",
        extension_cost = res.extension_cost, road_column_exit = res.road_column_exit,
        extension_rule = costRule,
        cells_from = spec.cells_from, cells_to = spec.cells_to,
    }
end

-- 变阵账挂在 formationPending 上，等下一次移动一并扣。同一动作里连转两次就累加，
-- 不会因为后一笔覆盖前一笔而白转。
function M:_queueFormationDue(guid, due)
    if type(due) ~= "table" or due.ok ~= true then return nil end
    if type(due.cost) ~= "number" or due.cost <= 0 then return nil end
    self.formationPending = self.formationPending or {}
    local prev = self.formationPending[guid]
    if type(prev) == "table" then
        due.cost = (tonumber(prev.cost) or 0) + due.cost
        if type(prev.from) == "string" then due.from = prev.from end
        due.quarter_turn = (prev.quarter_turn == true) and (due.quarter_turn == true)
    end
    self.formationPending[guid] = due
    return due
end

-- 阶段闸门的宿主入口：由 tts/global.lua 在装配时注入（读 panelRuntime.turnState
-- 与 turnFlow）。没有注入 = 这一局没启用回合流程，一律放行。
function M:_phaseGate(kind)
    if type(self.opts.phaseGate) ~= "function" then
        return nil
    end
    local ok, res = pcall(self.opts.phaseGate, kind)
    if not ok or type(res) ~= "table" then
        return nil
    end
    if res.ok then
        return nil
    end
    return res
end

function M:_inSetup()
    -- 初设（7.0 之前）由剧本方自由布设：只判"这一局有没有启用流程、现在是不是初设"，
    -- 没启用流程（旧档、自由摆盘、单测）一律按非初设处理，行为和以前一致。
    if type(self.opts.isSetup) ~= "function" then
        return false
    end
    local ok, res = pcall(self.opts.isSetup)
    return ok and res == true
end

function M:_beginAutoMove(player, guid, hex)
    if self.opts.autoMove == false then
        return nil
    end
    -- 初设摆盘不走移动：还没有回合与阶段，MP、可达域、临机反应一概不触发，
    -- 落子交给自由摆放通道（半自动：摆哪儿由玩家按剧本自己决定）。
    if self:_inSetup() then
        return nil
    end
    -- 通规 7.0「每个行动只有在被允许时才发生」：不在机动阶段就不许拾起移动。
    -- 已经开着的行动不重复拦（它本来就是在合法阶段起的）。
    local phaseGate = self:_phaseGate("move")
    if phaseGate then
        return phaseGate
    end
    if type(self.opts.reachable) ~= "function"
        or type(self.opts.ruleMove) ~= "table"
        or type(self.opts.moveContext) ~= "function" then
        return nil
    end
    local unit = self.ruleUnits and self.ruleUnits[guid]
    if type(unit) ~= "table" or unit.removed == true then
        return nil
    end
    local arm = unit.arm or unit.kind
    if arm ~= "infantry" and arm ~= "artillery" and arm ~= "cavalry"
        and arm ~= "leader" and arm ~= "general" then
        return nil
    end
    if (arm == "infantry" or arm == "artillery" or arm == "cavalry")
        and type(unit.points) == "number" and unit.points <= 0 then
        return nil
    end
    if unit.charge_active == true then
        return nil
    end
    local active = self:_actionActive()
    if active then
        if contains(self:_actionGuids(active), guid) then
            -- 同一枚接着走：声明还在而高亮中途丢了（例如整堆拾起时被清掉），
            -- 按当前剩余 MP 把可达域补画回来；机会反应待结算时不动盘面提示。
            if active.status ~= "interrupted" and (self.reach == nil or self.reach.guid ~= guid) then
                self:_refreshReach(guid)
            end
            return { ok = true, actionId = active.id, resumed = true, reach = self.reach }
        end
        return nil
    end
    -- 阵型/朝向是盘面状态：先按盘面重读一次。读出来了才继续；读不出来就 pending，
    -- 把可达域画出来让玩家看到能走哪，同时提示摆正。
    local postureGap = readBoardPosture(self.panel, guid, unit)
    -- 12.2 / 12.3.7：重读之后若阵型变了（玩家在盘面上把算子摆成了别的阵型），
    -- 先结这笔变阵账，再按扣完变阵费的预算算可达域。
    local formationDue = nil
    if postureGap == nil then
        local due = self:_settleFormation(guid)
        if type(due) == "table" and due.ok == false then
            self:_log("move.auto_formation_rejected", {
                guid = guid, player = player, reason = due.reason,
                from = due.from, to = due.to,
            })
            if self.panel and type(self.panel._broadcast) == "function" then
                pcall(self.panel._broadcast, self.panel,
                    "变阵不成立：" .. tostring(due.reason))
            end
            return {
                ok = false, needsFormation = true, formationReason = due.reason,
                reason = due.reason, from = due.from, to = due.to,
            }
        end
        if type(due) == "table" and due.ok == true then
            formationDue = self:_queueFormationDue(guid, due)
            self:_log("move.auto_formation_due", {
                guid = guid, player = player, cost = formationDue and formationDue.cost or due.cost,
                from = due.from, to = due.to, rule = due.rule,
            })
        end
    end
    local ok, reach = pcall(self.opts.reachable, self, guid)
    if not ok or type(reach) ~= "table" or reach.ok ~= true then
        return nil
    end
    local pending = postureGap and "posture" or nil
    if pending ~= nil then
        self.reach = {
            guid = guid,
            from = hex,
            side = unit.side,
            pending = pending,
            budget = reach.budget,
            hexes = reach.hexes,
            list = reach.list,
            skipped = reach.skipped,
        }
        if type(self.opts.highlighter) == "table" and type(self.opts.highlighter.show) == "function" then
            pcall(self.opts.highlighter.show, self.reach, self)
        end
        self:_log("move.auto_need_posture", {
            guid = guid, player = player, hex = hex, reason = postureGap,
            budget = reach.budget, reachable = #(reach.list or {}),
        })
        -- 提示交给面板（只在盘面上摆正 + 重读，不给玩家选阵型）；
        -- 玩家点「重新读取」后 refreshPosture 会再走一次声明。
        if self.panel and type(self.panel.promptUnitState) == "function" then
            pcall(self.panel.promptUnitState, self.panel, guid, "posture")
        end
        return {
            ok = false,
            needsPosture = true,
            postureReason = postureGap,
            pending = pending,
            reach = self.reach,
            reachable = #(reach.list or {}),
            budget = reach.budget,
        }
    end
    self.autoSeq = (self.autoSeq or 0) + 1
    local declared = self:declareMove(player, {
        id = "auto-" .. tostring(guid) .. "-" .. tostring(self.autoSeq),
        guid = guid,
        side = unit.side,
        from = hex,
    })
    if not declared or declared.ok ~= true then
        return nil
    end
    self.reach = {
        guid = guid,
        from = hex,
        actionId = declared.actionId,
        side = unit.side,
        budget = reach.budget,
        hexes = reach.hexes,
        list = reach.list,
        skipped = reach.skipped,
    }
    if type(self.opts.highlighter) == "table" and type(self.opts.highlighter.show) == "function" then
        pcall(self.opts.highlighter.show, self.reach, self)
    end
    self:_log("move.auto_begin", {
        actionId = declared.actionId,
        player = player,
        guid = guid,
        hex = hex,
        budget = reach.budget,
        reachable = #(reach.list or {}),
    })
    return {
        ok = true,
        actionId = declared.actionId,
        reach = self.reach,
        reachable = #(reach.list or {}),
        budget = reach.budget,
        skipped = reach.skipped,
    }
end

function M:_clearReach()
    if self.reach == nil then return end
    if type(self.opts.highlighter) == "table" and type(self.opts.highlighter.clear) == "function" then
        pcall(self.opts.highlighter.clear, self.reach, self)
    end
    self.reach = nil
end

-- 阵型由玩家在面板上选定后，用同一枚棋子把拾起流程再走一遍：
-- 可达域重算、移动照常声明，玩家不必再拾起一次。
function M:retryAutoMove(guid, player)
    if type(guid) ~= "string" or guid == "" then
        return nil
    end
    local hex = self.positions and self.positions[guid] or nil
    local unit = self.ruleUnits and self.ruleUnits[guid] or nil
    if type(hex) ~= "string" or type(unit) ~= "table" or unit.removed == true then
        return nil
    end
    -- 面板点击时算子多半已经放回盘面（held 已清），玩家要沿用它拾起时登记的那一方，
    -- 否则重建出来的声明没有 player，落子会被 "wrong move player" 拦掉。
    player = player
        or (self.held and self.held.guid == guid and self.held.player or nil)
        or self.lastPickPlayer
        or nil
    local active = self:_actionActive()
    if active then
        return nil
    end
    self:_clearReach()
    return self:_beginAutoMove(player, guid, hex)
end

function M:_refreshReach(guid)
    if type(self.opts.reachable) ~= "function" then
        self:_clearReach()
        return
    end
    local ok, reach = pcall(self.opts.reachable, self, guid)
    if not ok or type(reach) ~= "table" or reach.ok ~= true then
        self:_clearReach()
        return
    end
    local unit = self.ruleUnits and self.ruleUnits[guid]
    self.reach = {
        guid = guid,
        from = reach.start or (unit and unit.hex),
        actionId = self.action and self.action.id,
        side = unit and unit.side,
        budget = reach.budget,
        hexes = reach.hexes,
        list = reach.list,
        skipped = reach.skipped,
    }
    if type(self.opts.highlighter) == "table" and type(self.opts.highlighter.show) == "function" then
        pcall(self.opts.highlighter.show, self.reach, self)
    end
end

function M:reachStatus()
    local reach = self.reach
    if not reach then return nil end
    return {
        guid = reach.guid,
        from = reach.from,
        actionId = reach.actionId,
        budget = reach.budget,
        reachable = #(reach.list or {}),
        skipped = deepcopy(reach.skipped),
    }
end

function M:onObjectPickedUp(player, object, world)
    return self:onPickUp(player, object, world)
end

function M:_actionActive()
    local a = self.action
    if a and a.kind == "move" and (a.status == "declared" or a.status == "moving" or a.status == "interrupted") then
        return a
    end
    return nil
end

function M:_actionGuids(action)
    if action.guids then
        return action.guids
    end
    if action.guid then
        return { action.guid }
    end
    return {}
end

-- 盘面上的非算子物件被动过：让面板把阵型标记（方阵/道路纵队）的扫描缓存作废。
function M:_invalidatePostureMarkers()
    if self.panel and type(self.panel.invalidatePostureMarkers) == "function" then
        pcall(self.panel.invalidatePostureMarkers, self.panel)
    end
end

-- 拾起另一枚算子时把上一枚还在走的移动收尾（面板没有单独的"结束移动"入口）：
--   只声明、一步未走 → 算放弃：撤销声明（不耗 MP），记 move.cancel；
--   已经走过格（moving）→ 按移动结束处理，剩余 MP 作废，记 move.finish。
-- 机会反应/士气待结算（interrupted）不收尾：那边要等面板结算，不能被换手绕过。
function M:_closeMoveForSwitch(nextGuid)
    -- 只认规则算子换手：拎起一张签/一个标记不算"去走下一枚"。
    if not (self.ruleUnits and self.ruleUnits[nextGuid]) then return nil end
    local active = self:_actionActive()
    if not active or active.status == "interrupted" then return nil end
    if contains(self:_actionGuids(active), nextGuid) then return nil end
    local firstGuid = active.guids and active.guids[1] or active.guid
    local hex = firstGuid and self.positions[firstGuid] or nil
    self.preview = nil
    self.mode = "free"
    if active.status == "declared" and (active.step or 0) == 0 then
        active.status = "cancelled"
        self:_log("move.cancel", {
            actionId = active.id, player = active.player, reason = "switched to another counter",
        })
    else
        active.status = "done"
        self:_log("move.finish", {
            actionId = active.id, player = active.player, status = "done", hex = hex,
        })
    end
    self.action = nil
    self:_clearReach()
    return active.id
end

function M:_freeDrop(player, guid, from, hex, reason)
    -- 自由摆放是绕过规则通道的入口，所以盘上算子被拖走时也要闸：不在机动阶段
    -- （且不是初设摆盘）就把算子放回原格再回绝，否则玩家拖一下就能白走一格。
    -- 半自动口径：盘外算子首次上盘（增援进场、初设摆放）没有"从哪一格走到哪一格"，
    -- 不受阶段闸门约束——进场时机、是否抽到增援签、进哪个格都由玩家自己负责，
    -- 程序只在落子后登记位置，结算时才按盘面取值。
    local entering = from == nil
    local inSetup = self:_inSetup()
    -- 注意别写 `(a or b) and nil or gate`：Lua 里 `x and nil or y` 恒取 y，闸门会被误唤起。
    local phaseGate = nil
    if not entering and not inSetup then
        phaseGate = self:_phaseGate("move")
    end
    if phaseGate and from and from ~= hex then
        self:_placeObject(guid, from)
        self.held = nil
        self:_clearReach()
        phaseGate.from = from
        phaseGate.to = hex
        phaseGate.kind = "phase"
        phaseGate.declared = false
        phaseGate.changed = false
        return phaseGate
    end
    local wasSelected = self.selected and contains(self.selected.guids, guid)
    self.held = nil
    -- 自由摆放也吸附到格心：算子停在半格上，后面所有按格判断都会跟着歪。
    if self:_placeObject(guid, hex) == false then
        if from and from ~= hex then self:_placeObject(guid, from) end
        return fail("不能安全确认堆顶，取消本次吸附")
    end
    self:syncPosition(guid, hex)
    if self.reach and self.reach.guid == guid then
        self:_clearReach()
    end
    if self.ruleUnits and self.ruleUnits[guid] then self.ruleUnits[guid].hex = hex end
    if wasSelected or not self.selected then
        self:selectHex(hex)
    end
    self:rebuildStacks()
    local entry = self:_log("drop.free", {
        kind = entering and "enter" or "free",
        entering = entering or nil,
        player = player,
        guid = guid,
        from = from,
        to = hex,
        hex = hex,
        reason = reason or (entering and "enter board" or "free placement"),
        triggeredOpportunity = false,
        combat = false,
    })
    return {
        ok = true,
        kind = "free",
        free = true,
        entering = entering or nil,
        declared = false,
        enteredStateMachine = false,
        guid = guid,
        player = player,
        from = from,
        to = hex,
        hex = hex,
        changed = from ~= hex,
        triggeredOpportunity = false,
        opportunityFire = false,
        combat = false,
        selected = deepcopy(self.selected),
        log = deepcopy(entry),
    }
end

function M:_restoreAfterPreview(guid, from)
    if from and self.opts.restoreOnPreview ~= false then
        self:_placeObject(guid, from)
    end
end

function M:_preview(kind, player, guid, from, targetHex, extra)
    local route = nil
    if from and targetHex and self.coords then
        local res = self.coords.route(from, targetHex, self.grid)
        if res.ok then
            route = res.route
        end
    end
    local record = {
        kind = "preview",
        previewKind = kind,
        player = player,
        guid = guid,
        from = from,
        to = targetHex,
        hex = targetHex,
        route = route,
        needsConfirm = true,
        changed = false,
        actionId = self.action and self.action.id or nil,
    }
    if extra then
        for k, v in pairs(extra) do
            record[k] = v
        end
    end
    self.preview = deepcopy(record)
    self:_log("drop.preview", {
        kind = kind,
        player = player,
        guid = guid,
        from = from,
        to = targetHex,
        needsConfirm = true,
        actionId = record.actionId,
    })
    local out = deepcopy(record)
    out.ok = true
    out.enteredStateMachine = record.actionId ~= nil
    out.triggeredOpportunity = false
    out.combat = false
    out.declared = record.actionId ~= nil
    return out
end

-- A reach preview may exclude an affordable-to-override adjacent move.
-- Only a fresh rule plan can offer a choice. Never treat a miss as permission.
local function sameLimitStack(before, current)
    if #before~=#current then return false end
    for i,u in ipairs(before) do
        local v=current[i]
        if not v or u.id~=v.id or u.points~=v.points or u.formation~=v.formation
            or u.state~=v.state or u.side~=v.side then return false end
    end
    return true
end

local function limitReason(result)
    local plan=result and result.detail
    if not plan or result.kind~="choice" or not contains(result.options or {},"override") then return end
    local reasons={}
    for _,v in ipairs(plan.violations or {}) do
        if v.overridable~=true then return end
        if v.kind=="over_mp" then
            reasons[#reasons+1]="移动力不足 "..tostring(v.difference).." MP"
        elseif v.kind=="over_stack" then
            reasons[#reasons+1]="堆叠超限 "..tostring(v.difference).." 点"
        else return end
    end
    if #reasons>0 then return table.concat(reasons,"，") end
end

function M:_step(guid, from, to, target, limit)
    if not self.coords or not self.coords.adjacent(from, to, self.grid) then
        return fail("not adjacent: " .. tostring(from) .. " -> " .. tostring(to))
    end
    local action = self:_actionActive()
    if self.ruleUnits and self.ruleUnits[guid] and type(self.ruleWritebackPending)=="function"
        and self.ruleWritebackPending() then
        self:_restoreAfterPreview(guid,from)
        return fail("panel writeback incomplete; retry first")
    end
    local checked = nil
    -- 12.2 / 12.3.7：玩家可能在上一步之后把算子转成别的阵型（移动中旋转 90°）。
    -- 落一步之前先结这笔账，交首步 pre_cost 扣 MP 并触发影响区临机反应。
    if type(self.ruleUnits) == "table" and self.ruleUnits[guid] then
        local due = self:_settleFormation(guid)
        if type(due) == "table" and due.ok == false then
            self:_restoreAfterPreview(guid, from)
            return fail("formation change rejected: " .. tostring(due.reason), {
                needsFormation = true, formationReason = due.reason,
                from = due.from, to = due.to,
            })
        end
        if type(due) == "table" and due.ok == true then
            self:_queueFormationDue(guid, due)
            self:_log("move.step_formation_due", {
                guid = guid, cost = due.cost, from = due.from, to = due.to, rule = due.rule,
            })
        end
    end
    if self.ruleUnits or self.opts.ruleMove then
        if not action or #self:_actionGuids(action) ~= 1 or not self.ruleUnits
            or not self.opts.ruleMove or type(self.opts.moveContext) ~= "function" then
            self:_restoreAfterPreview(guid, from)
            return fail("rule move requires single unit and configured context")
        end
        local request={actionId=action.id,player=action.player,side=action.side,guid=guid,
            from=from,to=to,step=(action.step or 0)+1}
        local ok, context=pcall(self.opts.moveContext, deepcopy(request), self)
        if not ok then self:_restoreAfterPreview(guid,from); return fail("movement context failed") end
        -- A composed panel owns the reaction receipts; a standalone adapter
        -- can still accept an explicitly injected rule caller's resolution.
        local receipt
        if self.ruleReactionReceipt and type(context)=="table" then
            local adjusted={}
            for k,v in pairs(context) do adjusted[k]=v end
            adjusted.resolution=nil
            context=adjusted
        end
        checked=self.opts.ruleMove.prepare(self.opts.move,request,self.ruleUnits[guid],context)
        local reason=limitReason(checked)
        if limit and limit.probe and not reason then
            return fail("target outside reachable domain")
        end
        if limit and limit.accept then
            local prior=limit.accept
            if not reason or reason~=prior.reason or prior.cost~=checked.detail.total_cost
                or prior.available~=checked.detail.available_mp or prior.shortfall~=checked.detail.shortfall
                or not sameLimitStack(prior.stack,context.stacking.existing_units) then
                self:_restoreAfterPreview(guid,from)
                return fail("移动条件已变化，请重新落子")
            end
            local approved={}
            for k,v in pairs(context) do approved[k]=v end
            approved.approval=deepcopy(request)
            approved.approval.reason="玩家确认："..reason
            approved.approval.shortfall=checked.detail.shortfall
            context=approved
            checked=self.opts.ruleMove.prepare(self.opts.move,request,self.ruleUnits[guid],context)
        end
        if not checked.ok and checked.reason=="reaction_or_morale_pending" and self.ruleReactionReceipt then
            receipt=self.ruleReactionReceipt(request,checked.detail)
            if receipt.ok then
                context.resolution=receipt.resolution
                checked=self.opts.ruleMove.prepare(self.opts.move,request,self.ruleUnits[guid],context)
            elseif receipt.blocked then
                checked.reason=receipt.reason
            else
                checked.reaction_status=receipt.reason
            end
        end
        if not checked.ok then
            self:_restoreAfterPreview(guid,from)
            action.rulePending=deepcopy(checked)
            if reason and not (limit and limit.accept) and self.panel and self.panel.showPhase
                and not self.panel.current and not self:pendingRuleMove() then
                self.limitSerial=(self.limitSerial or 0)+1
                self.limitChoice={action=action,request=request,reason=reason,token=tostring(self.limitSerial),
                    stack=deepcopy(context.stacking.existing_units),
                    cost=checked.detail.total_cost,available=checked.detail.available_mp,shortfall=checked.detail.shortfall}
                self.panel:showPhase()
            end
            self:_log("move.rule_pending",{actionId=action.id,player=action.player,guid=guid,from=from,to=to,reason=checked.reason})
            -- 机会反应/士气待结算不是"走不了"，而是"先结算再走"：把窗口交给面板，
            -- 否则玩家只会看到算子弹回原格，不知道要做什么。
            if checked.reason=="reaction_or_morale_pending" and self.panel
                and type(self.panel.presentReactionPending)=="function" then
                pcall(self.panel.presentReactionPending, self.panel, guid, checked)
            end
            return checked
        end
        -- Confirm placement before state mutation. Failed host placement leaves MP
        -- unchanged and reports failure rather than completing the step.
        local world=self:_worldOfHex(to)
        if not world or not self.runtime or type(self.runtime.place)~="function" then
            self:_restoreAfterPreview(guid,from); return fail("move placement unavailable")
        end
        local placed,value=pcall(self.runtime.place,guid,world,to)
        if not placed or value==false or (type(value)=="table" and value.ok==false) then
            self:_restoreAfterPreview(guid,from); return fail("move placement failed")
        end
        action.rulePending=nil
        self.ruleUnits[guid]=deepcopy(checked.after)
        -- 半自动口径：超堆叠与 11.1.2 自动混乱不阻断落子，只留记录（标记由玩家自己放）。
        if type(checked.stack_warning)=="table" then
            for _,w in ipairs(checked.stack_warning) do
                self:_log("move.stack_warning", {
                    guid = guid, hex = w.hex or to, kind = w.kind,
                    difference = w.difference, max_points = w.max_points,
                    points = w.points, rule = w.rule,
                })
            end
        end
        if checked.formation_change and self.formationPending then
            -- 变阵费已经在首步里扣掉，账清掉，别在下一步再收一次。
            self.formationPending[guid]=nil
        end
        if receipt and receipt.ok and self.consumeRuleReaction then self.consumeRuleReaction(receipt.ids) end
    end
    -- 12.8.2.1：道路纵队的延展标记跟着算子走，先搬标记再重挂，否则重挂还按旧格算。
    self:_followRoadColumnMarkers(guid, from, to)
    for _, g in ipairs(action and self:_actionGuids(action) or {}) do
        local gFrom = self.positions[g]
        if gFrom == from or gFrom == nil then
            self:syncPosition(g, to)
        end
    end
    if not self.positions[guid] then
        self:syncPosition(guid, to)
    end
    if action then
        action.current = to
        action.step = (action.step or 0) + 1
        if action.path and action.path[action.step + 1] then
            action.next = action.path[action.step + 1]
        end
        local destination = action.destination or action.to
        if (checked and checked.stopped) or (destination and destination == to) then
            action.status = "done"
            self.mode = "free"
        else
            action.status = "moving"
        end
    end
    local stepRecord = {
        actionId = action and action.id or nil,
        guid = guid,
        from = from,
        to = to,
        hex = to,
        step = action and action.step or nil,
        timing = "enter",
        triggeredOpportunity = false,
        interrupted = false,
    }
    local reaction = nil
    if checked then
        stepRecord.rule = deepcopy(checked)
        stepRecord.triggeredOpportunity = checked.reaction_resolved == true
    elseif type(self.opts.onMoveStep) == "function" then
        reaction = self.opts.onMoveStep(deepcopy(stepRecord), self)
        if type(reaction) == "table" then
            stepRecord.reaction = deepcopy(reaction)
            stepRecord.triggeredOpportunity = reaction.triggeredOpportunity == true
                or reaction.opportunity == true
            if reaction.pending ~= nil and action then
                action.pending = deepcopy(reaction.pending)
            end
            if reaction.interrupt == true or reaction.stop == true or reaction.pending ~= nil then
                stepRecord.interrupted = true
                if action then
                    action.status = "interrupted"
                end
            end
        end
    end
    if not checked then self:_placeObject(guid, to) end
    if self.selected and contains(self.selected.guids, guid) then
        self:selectHex(to)
    end
    self:_log("move.step", {
        actionId = stepRecord.actionId,
        player = (action and action.player) or (self.held and self.held.player) or nil,
        guid = guid,
        from = from,
        to = to,
        step = stepRecord.step,
        kind = "move",
        triggeredOpportunity = stepRecord.triggeredOpportunity,
        rule = deepcopy(stepRecord.rule),
    })
    stepRecord.status = action and action.status or "done"
    stepRecord.ok = true
    return stepRecord
end

function M:answerMoveLimit(player,token,choice)
    local c=self.limitChoice
    local q=c and c.request
    if not q or self.held or c.token~=token or player~=q.player or self:_actionActive()~=c.action
        or self.positions[q.guid]~=q.from or (c.action.step or 0)+1~=q.step
        or (choice~="cancel" and choice~="override") then return fail("移动确认无效") end
    self.limitChoice=nil
    c.action.rulePending=nil
    if choice=="cancel" then return {ok=true,cancelled=true} end
    if self.opts.entryDenied and self.opts.entryDenied(q.to) then return fail("目标格不可进入") end
    return self:_moveDrop(player,q.guid,q.from,q.to,nil,nil,{accept=c})
end

function M:_moveDrop(player, guid, from, hex, world, targetInfo, limit)
    local action = self:_actionActive()
    if not action or not contains(self:_actionGuids(action), guid) then
        return self:_freeDrop(player, guid, from, hex)
    end
    if self.ruleUnits and action.player and player ~= action.player then
        self:_restoreAfterPreview(guid,from)
        return fail("wrong move player")
    end
    if action.status == "interrupted" then
        return fail("move interrupted; resolve pending reaction first", {
            actionId = action.id,
            status = action.status,
            pending = action.pending and deepcopy(action.pending) or nil,
        })
    end
    -- 新的落子会取代旧预览，避免确认时执行过期路线。
    self.preview = nil
    if not from then
        from = action.current or action.from
    end
    if not from then
        return fail("move has no current hex")
    end
    local expected = action.expected or (action.path and action.path[(action.step or 0) + 2])
    if expected and hex ~= expected then
        -- 已声明路线或落点偏离当前路线：给出预览让玩家确认改道，不擅自改变路线。
        local p = self:_preview("route", player, guid, from, hex, {
            expected = expected,
            routeChanged = true,
            world = world,
        })
        self:_restoreAfterPreview(guid, from)
        return p
    end
    if hex == from then
        self.held = nil
        -- 一步都没走过就放回起点格＝放弃这次移动（与可达域通道同口径）：撤掉声明，
        -- 免得残留的 declared 挡住后面所有拾起自动声明（可达域被整堆拾起清掉时走这里）。
        if (action.step or 0) == 0 and hex == action.from then
            self:_placeObject(guid, hex)
            self:syncPosition(guid, hex)
            self:_clearReach()
            self:cancelAction("returned to origin")
            self.action = nil
            self:rebuildStacks()
            return {
                ok = true, kind = "move_cancelled", guid = guid,
                from = from, to = hex, hex = hex, cancelled = true,
            }
        end
        return {
            ok = true,
            kind = "move",
            declared = true,
            enteredStateMachine = true,
            changed = false,
            guid = guid,
            actionId = action.id,
            from = from,
            to = hex,
            hex = hex,
            status = action.status,
            route = { from },
            triggeredOpportunity = false,
        }
    end
    if not self.coords.adjacent(from, hex, self.grid) then
        local p = self:_preview("route", player, guid, from, hex, {
            world = world,
            routeChanged = true,
        })
        self:_restoreAfterPreview(guid, from)
        return p
    end
    self.held = nil
    -- 落格前先按盘面重读姿态：玩家可能刚刚转过算子或翻了面（9.2 朝向不耗 MP）。
    if self.panel and type(self.panel.readPosture) == "function" then
        pcall(self.panel.readPosture, self.panel, guid)
    end
    local step = self:_step(guid, from, hex, targetInfo, limit)
    if not step.ok then
        -- 朝向读不出来是盘面状态问题，不是路线问题：让玩家在盘面上摆正再重读，
        -- 已声明的移动与可达高亮都留着，点完原地再落一次即可。
        local unit = self.ruleUnits and self.ruleUnits[guid] or nil
        local hasFacing = type(unit) == "table" and (
            type(unit.facing) == "string"
            or (type(unit.facing) == "table" and next(unit.facing) ~= nil))
        if type(step.reason) == "string" and step.reason:find("facing", 1, true)
            and type(unit) == "table" and not hasFacing
            and self.panel and type(self.panel.promptUnitState) == "function" then
            pcall(self.panel.promptUnitState, self.panel, guid, "posture")
            local out = {}
            for k, v in pairs(step) do out[k] = v end
            out.needsPosture = true
            out.hex = from
            return out
        end
        -- 规则拦下这一步时算子无声弹回原格，玩家会当成"拖不动"：用一句人话说明原因。
        -- 机会反应/士气待结算（reaction_or_morale_pending）已经弹了反应窗口，不重复播报。
        if step.reason ~= "reaction_or_morale_pending"
            and self.panel and type(self.panel._broadcast) == "function" then
            pcall(self.panel._broadcast, self.panel,
                "移动未执行：" .. (MOVE_REJECT_TEXT[step.reason] or tostring(step.reason or "规则不允许")))
        end
        return step
    end
    -- 逐格移动会消耗 MP：走完就撤掉高亮，没走完按新的剩余 MP 重算一次。
    if self.reach and self.reach.guid == guid then
        if action and action.status == "done" then
            self:_clearReach()
        else
            self:_refreshReach(guid)
        end
    end
    return {
        ok = true,
        kind = "move",
        declared = true,
        enteredStateMachine = true,
        guid = guid,
        player = player,
        actionId = action.id,
        from = from,
        to = hex,
        hex = hex,
        route = { from, hex },
        step = step.step,
        steps = { step },
        status = action.status,
        changed = true,
        triggeredOpportunity = step.triggeredOpportunity,
        opportunityFire = step.triggeredOpportunity,
        combat = false,
        interrupted = step.interrupted,
        reaction = step.reaction,
        pending = action.pending and deepcopy(action.pending) or nil,
        selected = deepcopy(self.selected),
    }
end

-- 落子事件：先换算到格号。没有已宣告行动时按自由摆放只同步位置、不触发机会射击、
-- 不进入战斗；有已宣告行动时，邻格落子进入移动状态机，跨格落子给预览路线待确认。
-- TTS 2.0 对同一次落子连发两个回调（实机埋点证实）：onObjectDrop（别名）在松手瞬间先到，
-- onObjectDropped（正名）约数秒后物件物理停稳才到。以松手点（玩家意图）结算一次，
-- 停稳回调对同物件的近期别名记录只回放结果不重算——否则重复事件会把"拒收弹回"的
-- 算子又自由摆放回去。窗口要盖住停稳延迟（实测约 5s）。新的物理落子总是别名先到，不受影响。
function M:onDrop(player, object, world)
    local evName = self._dropEventName
    self._dropEventName = nil
    local guid, _obj, point = self:_object(object, world)
    if guid and point then
        local now = os.clock()
        -- A stack can release A, B, C before A has settled. A single
        -- last-event slot would snap the lower counters a second time.
        local recent = self._dropDedupe or {}
        for id, prior in pairs(recent) do
            if now - prior.t >= 8.0 then recent[id] = nil end
        end
        if evName == "onObjectDropped" and recent[guid] then
            return recent[guid].result
        end
        if self._spins then applySpin(self, guid, _obj, self._spins[guid]) end
        local result = self:_onDropImpl(player, object, world)
        if evName == "onObjectDrop" then
            recent[guid] = { t = now, result = result }
            self._dropDedupe = recent
        end
        return result
    end
    return self:_onDropImpl(player, object, world)
end

function M:_onDropImpl(player, object, world)
    local guid, _obj, point = self:_object(object, world)
    if not guid then
        return fail("object guid required")
    end
    if not point then
        return fail("world position required")
    end
    -- 非算子物件（阵型标记等）落到了盘面上：面板的阵型标记扫描缓存作废，下次读姿态重扫。
    if not (self.ruleUnits and self.ruleUnits[guid]) then
        self:_invalidatePostureMarkers()
    end
    local held = self.held and self.held.guid == guid and self.held or nil
    local from = (held and held.hex) or self.positions[guid]
    if self.ruleUnits and self.ruleUnits[guid] and type(self.ruleWritebackPending)=="function"
        and self.ruleWritebackPending() then
        self:_restoreAfterPreview(guid,from)
        return fail("panel writeback incomplete; retry first")
    end
    local located = self:_hexFromWorld(point)
    local waiting=self:pendingRuleMove()
    if waiting and self.ruleUnits[guid] then
        local path=waiting.rulePending.detail.path
        if not contains(self:_actionGuids(waiting),guid) or player~=waiting.player
            or not located.ok or located.ambiguous or not path or located.hex~=path[1] then
            self.held=nil
            self:_restoreAfterPreview(guid,from)
            return fail("finish original movement reaction first")
        end
    end
    -- 压在格边上＝跨格阵型（两格）。先挂起，由随后任何一次 syncPosition
    -- 落到同一格时取用；规则结算本轮仍按主格 span.a 走。
    local span = nil
    if self.coords and self.transform and self.grid then
        span = self.coords.spanAtWorld(point, self.transform, self.grid)
        -- 摆成两格却不符合横队/散兵的格数规则（例如 3 点步兵摆两格横队），
        -- 不认这次跨格：落回单格，并把原因留给面板显示。
        if span ~= nil then
            local allowed, why = self:checkSpan(guid, span)
            if not allowed then
                self.spanRejects[guid] = why
                span = nil
            else
                self.spanRejects[guid] = nil
            end
        end
        if span and located.ok and span.a == located.hex then
            self.spanPending = self.spanPending or {}
            self.spanPending[guid] = { hex = span.a, span = span }
        elseif self.spanPending then
            self.spanPending[guid] = nil
        end
    end
    local unit=self.ruleUnits and self.ruleUnits[guid]
    if unit and unit.removed==true then return fail("counter eliminated; undo removal to restore it") end
    if unit and (unit.arm or unit.kind)=="caisson" and unit.ammo==0 and unit.wrecked~=true and unit.destroyed~=true then
        self.held=nil
        if located.reason=="outside map" then return {ok=true,kind="caisson_retirement_pending",guid=guid,from=from} end
        self:_restoreAfterPreview(guid,from)
        return fail("exhausted caisson must be retired to battery box")
    end
    if unit and unit.charge_active==true then
        self:_restoreAfterPreview(guid,from)
        return fail("charge movement requires the validated charge panel")
    end
    if unit and (unit.arm=="infantry" or unit.arm=="artillery" or unit.arm=="cavalry"
            or unit.kind=="infantry" or unit.kind=="artillery" or unit.kind=="cavalry") and unit.points==0 then
        self.held=nil
        if located.reason=="outside map" then return {ok=true,kind="elimination_pending",guid=guid,from=from} end
        self:_restoreAfterPreview(guid,from)
        return fail("destroyed counter must be removed off map")
    end
    if not located.ok then
        return fail(located.reason or "outside map", {
            guid = guid,
            image = located.image,
            nearest = located.nearest,
        })
    end
    local hex = located.hex
    -- 初设摆盘：不进动作状态机，直接按自由摆放落格（吸附格心、登记位置）。
    if self:_inSetup() then
        return self:_freeDrop(player, guid, from, hex, "setup placement")
    end
    local action = self:_actionActive()
    if action and action.status == "interrupted" and contains(self:_actionGuids(action), guid) then
        local current = self.positions[guid] or from
        if current then
            self:_placeObject(guid, current)
        end
        return fail("move interrupted; resolve pending reaction first", {
            guid = guid,
            actionId = action.id,
            status = action.status,
            pending = action.pending and deepcopy(action.pending) or nil,
        })
    end
    if self.preview and self.preview.guid == guid then
        self.preview = nil
    end
    -- 落在两格正中时会被判成"格边不明确"，但盘面口径里这正是跨格阵型，
    -- 不该反问玩家选哪一格；只有既不成跨格又贴边的情况才要确认。
    if located.ambiguous and not span then
        local p = self:_preview("ambiguous", player, guid, from, hex, {
            ambiguous = true,
            candidates = deepcopy(located.candidates or {}),
            image = located.image,
            world = { x = point.x, z = point.z },
            reason = "hex edge ambiguous",
        })
        p.ambiguous = true
        p.candidates = deepcopy(located.candidates or {})
        p.reason = "hex edge ambiguous"
        self:_restoreAfterPreview(guid, from)
        return p
    end
    -- 拾起时自动开的移动：落在可达域外不受理，棋子吸附回原格；
    -- 放回原格等于放弃这次移动，顺带撤掉声明与高亮。
    local reach = self.reach
    if reach and reach.guid == guid then
        if reach.pending == "posture" then
            -- 盘面摆得读不出阵型/朝向：不接受落格，物件回原位，
            -- 等玩家在盘面上摆正、点「重新读取」后再走。
            self.held = nil
            if from then
                self:_placeObject(guid, from)
                self:syncPosition(guid, from)
            end
            self:_clearReach()
            self:rebuildStacks()
            return fail("unit posture unreadable; put the counter in formation on the board first", {
                guid = guid, from = from, to = hex, reason = reach.postureReason,
                budget = reach.budget, reachable = #(reach.list or {}),
            })
        end
        local inside = hex == reach.from or (reach.hexes and reach.hexes[hex] ~= nil)
        if not inside then
            self.held = nil
            if action and action.player==player and self.panel and self.opts.ruleMove and self.ruleUnits and self.ruleUnits[guid]
                and not action.path and from and not self.limitChoice
                and not self:pendingRuleMove() and not span and not located.ambiguous
                and self.coords.adjacent(from,hex,self.grid) and contains(self:_actionGuids(action),guid)
                and (not self.opts.entryDenied or not self.opts.entryDenied(hex)) then
                local probe=self:_step(guid,from,hex,located,{probe=true})
                if self.limitChoice then return probe end
            end
            if from then
                self:_placeObject(guid, from)
                self:syncPosition(guid, from)
            end
            self:_clearReach()
            self:cancelAction("target outside reachable domain")
            self.action = nil
            self:rebuildStacks()
            -- 落点若是作品明文禁入的格（专规 4.7 水库格），拒收提示带上条号，
            -- 别让玩家只看到笼统的"不在可达域里"。
            local deny = nil
            if type(self.opts.entryDenied) == "function" then
                local okD, d = pcall(self.opts.entryDenied, hex)
                if okD and type(d) == "table" then deny = d end
            end
            self:_log("move.auto_rejected", {
                guid = guid, player = player, from = from, to = hex,
                budget = reach.budget, reachable = #(reach.list or {}),
                denied_rule = deny and deny.rule or nil,
            })
            return fail("target outside reachable domain", {
                guid = guid,
                from = from,
                to = hex,
                budget = reach.budget,
                reachable = #(reach.list or {}),
                skipped = deepcopy(reach.skipped),
                message = deny and (deny.message or deny.reason) or nil,
                rule = deny and deny.rule or nil,
                rule_set = deny and deny.rule_set or nil,
            })
        end
        if hex == reach.from then
            self.held = nil
            self:_placeObject(guid, hex)
            self:syncPosition(guid, hex)
            self:_clearReach()
            self:cancelAction("returned to origin")
            self.action = nil
            self:rebuildStacks()
            return {
                ok = true, kind = "move_cancelled", guid = guid,
                from = from, to = hex, hex = hex, cancelled = true,
            }
        end
    end
    if action and contains(self:_actionGuids(action), guid) then
        return self:_moveDrop(player, guid, from, hex, point, located)
    end
    return self:_freeDrop(player, guid, from, hex)
end

function M:onObjectDropped(player, object, world)
    return self:onDrop(player, object, world)
end

function M:declareMove(player, spec)
    assert(type(spec) == "table", "move spec required")
    if type(spec.id) ~= "string" or spec.id == "" then
        return fail("action id required")
    end
    local guid = spec.guid or (spec.guids and spec.guids[1])
    if type(guid) ~= "string" or guid == "" then
        return fail("guid required")
    end
    local unit=self.ruleUnits and self.ruleUnits[guid]
    if unit and (unit.arm or unit.kind)=="caisson" and unit.ammo==0 and unit.wrecked~=true and unit.destroyed~=true then
        return fail("exhausted caisson must be retired")
    end
    if unit and unit.charge_active==true then return fail("charge movement requires the validated charge panel") end
    if unit and (unit.removed==true or ((unit.arm=="infantry" or unit.arm=="artillery" or unit.arm=="cavalry"
        or unit.kind=="infantry" or unit.kind=="artillery" or unit.kind=="cavalry") and unit.points==0)) then
        return fail("destroyed counter cannot declare move")
    end
    local existing = self:_actionActive()
    if existing and not spec.replace then
        return fail("action already active: " .. tostring(existing.id))
    end
    if self.roster and self.rosterState then
        local inst = self.roster.resolve(self.rosterState, guid)
        if not inst then
            return fail("guid is not bound to a unit instance: " .. guid)
        end
        if self.roster.isActive and not self.roster.isActive(self.rosterState, inst.id) then
            return fail("not the active representation: " .. inst.id)
        end
    end
    local from = spec.from or self.positions[guid]
    if not from and not spec.from then
        local info, _obj, point = self:_object(guid)
        if point then
            local located = self:_hexFromWorld(point)
            if located.ok and not located.ambiguous then
                from = located.hex
            end
        end
    end
    if not from or not self.coords or not self.coords.parseHex(from) then
        return fail("start hex required")
    end
    if spec.to and not self.coords.parseHex(spec.to) then
        return fail("invalid destination hex")
    end
    local guids = spec.guids and deepcopy(spec.guids) or { guid }
    if not contains(guids, guid) then
        guids[1] = guid
    end
    local side = spec.side
    if not side and self.roster and self.rosterState then
        local inst = self.roster.resolve(self.rosterState, guid)
        local unit = inst and self.rosterState.units and self.rosterState.units[inst.unitId]
        side = unit and unit.side or nil
    end
    if type(side) ~= "string" or side == "" then
        return fail("side required")
    end
    local path = spec.path and deepcopy(spec.path) or nil
    if path then
        if path[1] ~= from then
            path[1] = from
        end
        for i = 2, #path do
            if not self.coords.adjacent(path[i - 1], path[i], self.grid) then
                return fail("declared path is not adjacent at step " .. tostring(i - 1))
            end
        end
        if spec.to and path[#path] ~= spec.to then
            return fail("declared path does not end at destination")
        end
    end
    if not self.positions[guid] then
        self:syncPosition(guid, from)
    end
    self.action = {
        id = spec.id,
        side = side,
        kind = "move",
        player = player,
        guids = guids,
        from = from,
        current = from,
        destination = spec.to,
        path = path,
        route = path and deepcopy(path) or nil,
        step = 0,
        status = "declared",
        pending = spec.pending and deepcopy(spec.pending) or nil,
        declaredAt = spec.at,
    }
    self.mode = "move"
    self.preview = nil
    self:_log("move.declare", {
        actionId = spec.id,
        player = player,
        guid = guid,
        from = from,
        to = spec.to,
        kind = "move",
        side = side,
    })
    return {
        ok = true,
        kind = "declare",
        declared = true,
        actionId = spec.id,
        status = "declared",
        from = from,
        destination = spec.to,
        side = side,
        guids = deepcopy(guids),
        route = path and deepcopy(path) or nil,
    }
end

function M:resumeMove()
    local action = self.action
    if not action or action.kind ~= "move" then
        return fail("no move action")
    end
    if action.status == "interrupted" then
        local destination = action.destination or action.to
        if destination and action.current == destination then
            -- 已抵达声明终点时，反应结算后直接结束该次移动，不得继续越界。
            action.status = "done"
            self.mode = "free"
        else
            action.status = "moving"
            self.mode = "move"
        end
        self:_log("move.resume", { actionId = action.id, player = self.action.player, status = action.status })
    end
    return { ok = true, actionId = action.id, status = action.status }
end

function M:finishMove(result)
    local action = self.action
    if not action then
        return fail("no action")
    end
    if action.status ~= "done" and action.status ~= "cancelled" then
        action.status = result or "done"
    end
    self.mode = "free"
    self.preview = nil
    self.held = nil
    self:_log("move.finish", {
        actionId = action.id,
        player = action.player,
        status = action.status,
        hex = self.positions[action.guids and action.guids[1] or action.guid],
    })
    return {
        ok = true,
        actionId = action.id,
        status = action.status,
        hex = self.positions[action.guids and action.guids[1] or action.guid],
        action = deepcopy(action),
    }
end

function M:cancelAction(reason)
    self.preview = nil
    self.held = nil
    self.mode = "free"
    self:_clearReach()
    local action = self.action
    if not action then
        return { ok = true, cancelled = false }
    end
    action.status = "cancelled"
    self:_log("move.cancel", { actionId = action.id, player = action.player, reason = reason })
    return { ok = true, cancelled = true, actionId = action.id, reason = reason }
end

function M:confirmRoute(opts)
    opts = opts or {}
    if not self.preview then
        return fail("no preview to confirm")
    end
    local p = self.preview
    local currentPos = self.positions[p.guid]
    if p.from and currentPos and currentPos ~= p.from then
        self.preview = nil
        return fail("preview is stale; unit position changed", {
            guid = p.guid,
            from = p.from,
            current = currentPos,
        })
    end
    if p.ambiguous or p.previewKind == "ambiguous" then
        local targetHex = opts.hex or p.to
        if p.candidates and #p.candidates > 0 and not contains(p.candidates, targetHex) then
            return fail("chosen hex is not a candidate: " .. tostring(targetHex))
        end
        self.preview = nil
        local action = self.action
        if action and contains(self:_actionGuids(action), p.guid) then
            return self:_moveDrop(p.player, p.guid, p.from, targetHex, p.world, nil)
        end
        local res = self:_freeDrop(p.player, p.guid, p.from, targetHex, "confirmed ambiguous hex")
        if res and res.ok then
            -- 预览阶段已把桌面物件退回旧格，确认后必须同步把物件放回所选候选格。
            self:_placeObject(p.guid, targetHex)
        end
        return res
    end
    local action = self.action
    if not action or action.id ~= p.actionId then
        return fail("preview action is no longer active")
    end
    local route = p.route
    if type(route) ~= "table" or #route < 2 then
        return fail("preview has no route")
    end
    self.preview = nil
    if p.routeChanged or p.expected then
        -- 玩家确认改道后不再保留旧途径；后续可重新选择相邻格或再次预览路线。
        action.path = nil
        action.route = deepcopy(route)
        action.expected = nil
    end
    local steps = {}
    local interrupted = false
    local triggered = false
    for i = 2, #route do
        local from = route[i - 1]
        local to = route[i]
        local step = self:_step(p.guid, from, to, nil)
        if not step.ok then
            step.steps=steps
            step.changed=#steps>0
            step.hex=self.positions[p.guid]
            self.held=nil
            return step
        end
        steps[#steps + 1] = deepcopy(step)
        if step.triggeredOpportunity then
            triggered = true
        end
        if step.interrupted or action.status == "interrupted" then
            interrupted = true
            break
        end
        if action.status == "done" or (action.destination and action.current == action.destination) then
            break
        end
    end
    self.held = nil
    local finalHex = self.positions[p.guid]
    local entry = self:_log("drop.route", {
        kind = "move",
        actionId = action.id,
        player = p.player,
        guid = p.guid,
        from = p.from,
        to = finalHex,
        steps = #steps,
        triggeredOpportunity = triggered,
    })
    return {
        ok = true,
        kind = "move.route",
        declared = true,
        enteredStateMachine = true,
        confirmed = true,
        guid = p.guid,
        actionId = action.id,
        from = p.from,
        to = finalHex,
        hex = finalHex,
        route = deepcopy(route),
        steps = steps,
        changed = #steps > 0,
        status = action.status,
        interrupted = interrupted,
        triggeredOpportunity = triggered,
        pending = action.pending and deepcopy(action.pending) or nil,
        log = deepcopy(entry),
    }
end

function M:confirmDrop(opts)
    return self:confirmRoute(opts)
end

function M:cancelPreview()
    if not self.preview then
        return fail("no preview to cancel")
    end
    local p = self.preview
    self.preview = nil
    self:_placeObject(p.guid, p.from)
    return { ok = true, cancelled = true, guid = p.guid, from = p.from }
end

function M:bind(guid, instanceId)
    if not self.roster or not self.rosterState then
        return fail("roster state required")
    end
    local res = self.roster.bind(self.rosterState, guid, instanceId)
    if res.ok then
        self:_log("bind", { guid = guid, instance = instanceId, kind = "bind" })
    end
    return res
end

function M:rebind(guid, instanceId, opts)
    opts = opts or {}
    if not self.roster or not self.rosterState then
        return fail("roster state required")
    end
    local ok, inst = pcall(self.roster.instance, self.rosterState, instanceId)
    if not ok or not inst then
        return fail("unknown instance " .. tostring(instanceId))
    end
    local current = self.roster.resolve(self.rosterState, guid)
    local conflict = (current and current.id ~= instanceId) or (inst.guid and inst.guid ~= guid)
    if conflict and not opts.confirm then
        local res = fail("rebinding requires player confirmation", {
            requiresConfirmation = true,
            guid = guid,
            instance = instanceId,
            currentInstance = current and current.id or nil,
            currentGuid = inst.guid,
        })
        self:_log("binding.pending", {
            guid = guid,
            instance = instanceId,
            currentInstance = res.currentInstance,
            currentGuid = res.currentGuid,
        }, true)
        return res
    end
    local previousGuid = inst.guid
    local res = self.roster.rebind(self.rosterState, guid, instanceId)
    if res.ok then
        res.guid = guid
        res.instance = instanceId
        res.confirmed = conflict == true
        res.requiresConfirmation = false
        -- 同一实例换 GUID：把桌面位置与选中记录迁到新 GUID，避免旧 GUID 残留。
        if previousGuid and previousGuid ~= guid then
            if self.positions[previousGuid] then
                if not self.positions[guid] then
                    self.positions[guid] = self.positions[previousGuid]
                end
                self.positions[previousGuid] = nil
            end
            if self.held and self.held.guid == previousGuid then
                self.held.guid = guid
            end
            if self.selected and contains(self.selected.guids, previousGuid) then
                for i, g in ipairs(self.selected.guids) do
                    if g == previousGuid then
                        self.selected.guids[i] = guid
                    end
                end
            end
            self:rebuildStacks()
        end
        self:_log("rebind", {
            guid = guid,
            instance = instanceId,
            kind = "rebind",
            released = res.released,
            preserved = res.preserved,
            strength = res.strength,
            losses = res.losses,
        })
    end
    return res
end

function M:unbind(guid)
    if not self.roster or not self.rosterState then
        return fail("roster state required")
    end
    local res = self.roster.unbind(self.rosterState, guid)
    if res.ok then
        self:_log("unbind", { guid = guid, instance = res.instance })
    end
    return res
end

-- The panel can embed this snapshot and own the two shared tables.
-- A standalone adapter snapshot always remains complete.
local function borrowField(value) return value end

function M:snapshot(owner, borrow)
    -- Only the synchronous panel encoder borrows these fields. It still
    -- sanitizes them into fresh tables before handing them to the host.
    local copy = owner and borrow and borrowField or deepcopy
    local sharedUnits = owner and self.ruleUnits ~= nil and self.ruleUnits == owner.units
    local sharedRoster = owner and self.rosterState ~= nil and self.rosterState == owner.rosterState
    local snap = {
        version = SAVE_VERSION,
        positions = copy(self.positions),
        dedupUnits = sharedUnits or nil,
        dedupRoster = sharedRoster or nil,
        selected = copy(self.selected),
        action = copy(self.action),
        preview = copy(self.preview),
        mode = self.mode,
        log = copy(self.log),
        seq = self.seq,
        bindingIssues = copy(self.bindingIssues),
    }
    if not sharedUnits then snap.ruleUnits = deepcopy(self.ruleUnits) end
    if self.rosterState and not sharedRoster then
        snap.roster = deepcopy(self.rosterState)
    end
    if type(self.opts.saveExtra) == "function" then
        snap.extra = deepcopy(self.opts.saveExtra(self))
    end
    return snap
end

-- 返回 JSON 字符串交给 TTS onSave；不调用任何存档写入接口。
function M:onSave()
    local snap = self:snapshot()
    local encode = self.runtime and self.runtime.encode
    local ok, text
    if type(encode) == "function" then
        ok, text = pcall(encode, snap)
    else
        ok, text = pcall(jsonEncode, snap)
    end
    if not ok then
        return nil
    end
    return text
end

-- TTS onLoad 传入存档字符串；只恢复动态记录，不改写存档，不覆盖桌面物件。
function M:onLoad(data)
    self.limitChoice=nil
    self._dropDedupe = nil
    self._spins = nil
    if data == nil or data == "" then
        return { ok = true, fresh = true, restored = false, issues = {} }
    end
    local snap = data
    if type(data) == "string" then
        local decode = self.runtime and self.runtime.decode
        local ok, parsed
        if type(decode) == "function" then
            ok, parsed = pcall(decode, data)
        else
            ok, parsed = pcall(jsonDecode, data)
        end
        if not ok or type(parsed) ~= "table" then
            return fail("invalid saved state")
        end
        snap = parsed
    end
    if type(snap) ~= "table" then
        return fail("saved state must be a table or JSON string")
    end
    if snap.version ~= SAVE_VERSION then
        return fail("unsupported save version " .. tostring(snap.version))
    end
    if type(snap.positions) ~= "table" then
        return fail("saved state lost positions")
    end
    local positions = {}
    local issues = {}
    for guid, hex in pairs(snap.positions) do
        if not self.coords or not self.coords.parseHex(hex) then
            issues[#issues + 1] = { kind = "position", guid = guid, reason = "invalid hex " .. tostring(hex) }
        elseif self.grid and not self.coords.inGrid(select(1, self.coords.parseHex(hex)),
                select(2, self.coords.parseHex(hex)), self.grid) then
            issues[#issues + 1] = { kind = "position", guid = guid, reason = "hex outside map " .. tostring(hex) }
        else
            positions[guid] = hex
        end
    end
    if type(snap.roster) == "table" then
        if self.rosterState then
            -- 存档里的 roster 以动态进度为准；缺的静态编成字段（name/corps/beq）
            -- 从当前构建的 rosterState 补回去（旧图包快照就缺这些字段）。
            local freshUnits = self.rosterState.units
            replaceTable(self.rosterState, deepcopy(snap.roster))
            carryRosterStatic(self.rosterState, freshUnits)
        else
            self.rosterState = deepcopy(snap.roster)
        end
    end
    self.positions = positions
    if type(snap.ruleUnits)=="table" then
        if type(self.ruleUnits)=="table" then replaceTable(self.ruleUnits,deepcopy(snap.ruleUnits))
        else self.ruleUnits=deepcopy(snap.ruleUnits) end
    end
    self.selected = deepcopy(snap.selected)
    self.action = deepcopy(snap.action)
    self.preview = deepcopy(snap.preview)
    self.held = nil
    -- 可达域不随存档保存（高亮是矢量线，不进存档也不生成物件）：读档后不沿用旧
    -- 的 reach，由下一次拾起按盘面重新声明与重画。
    self.reach = nil
    self.mode = snap.mode or ((self:_actionActive() and "move") or "free")
    self.log = deepcopy(snap.log or {})
    self.seq = snap.seq or #self.log
    self.bindingIssues = deepcopy(snap.bindingIssues or {})
    for _, issue in ipairs(issues) do
        self.bindingIssues[#self.bindingIssues + 1] = deepcopy(issue)
    end
    if self.action and self.action.status == "cancelled" then
        self.action = nil
    end
    self:rebuildStacks()

    if self.opts.validateObjects ~= false and self.runtime and type(self.runtime.getObject) == "function" then
        local guids = {}
        if self.rosterState and type(self.rosterState.byGuid) == "table" then
            for guid in pairs(self.rosterState.byGuid) do
                guids[#guids + 1] = guid
            end
        else
            for guid in pairs(self.positions) do
                guids[#guids + 1] = guid
            end
        end
        table.sort(guids)
        for _, guid in ipairs(guids) do
            local okObj, obj = pcall(self.runtime.getObject, guid)
            if not okObj or obj == nil then
                local issue = { kind = "binding", guid = guid, reason = "object not found in loaded game" }
                issues[#issues + 1] = issue
                self.bindingIssues[#self.bindingIssues + 1] = issue
            end
        end
    end
    if type(self.opts.loadExtra) == "function" and snap.extra ~= nil then
        self.opts.loadExtra(deepcopy(snap.extra), self)
    end
    self:_log("load", {
        kind = "load",
        restored = true,
        issues = #issues,
        actionId = self.action and self.action.id or nil,
    }, true)
    return {
        ok = true,
        fresh = false,
        restored = true,
        issues = deepcopy(issues),
        selected = deepcopy(self.selected),
        action = deepcopy(self.action),
        actionId = self.action and self.action.id or nil,
        positions = deepcopy(self.positions),
    }
end

-- 统一事件入口：适配 TTS 回调名与 issue 中的简写名。
M.SURFACE_Y = 1.5
M.EVENTS = {
    onLoad = "onLoad",
    onSave = "onSave",
    onPickUp = "onPickUp",
    onObjectPickedUp = "onPickUp",
    onDrop = "onDrop",
    onObjectDrop = "onDrop",
    onObjectDropped = "onDrop",
    onObjectRotate = "onRotate",
    onClick = "onClick",
    onObjectClick = "onClick",
}

function M:dispatch(name, ...)
    local method = M.EVENTS[name]
    if not method or type(self[method]) ~= "function" then
        return fail("unknown event " .. tostring(name))
    end
    -- 落子去重要知道这次是哪个回调名进来的（TTS 2.0 正名/别名连发）。
    if method == "onDrop" then
        self._dropEventName = name
    end
    return self[method](self, ...)
end

return M
