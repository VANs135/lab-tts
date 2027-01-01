-- Composition root and data entry. The builder injects the selected modules and
-- a bundle table; this layer never opens files or touches a TTS save.
local function parseCsv(text)
    if text:sub(1, 3) == "\239\187\191" then
        text = text:sub(4)
    end
    local records, row, field = {}, {}, {}
    local inQuotes = false
    local function addField()
        row[#row + 1] = table.concat(field)
        field = {}
    end
    local function addRecord()
        addField()
        if not (#row == 1 and row[1] == "") then
            records[#records + 1] = row
        end
        row = {}
    end
    local i, n = 1, #text
    while i <= n do
        if inQuotes then
            local q = text:find('"', i, true)
            if not q then
                field[#field + 1] = text:sub(i)
                i = n + 1
            else
                if q > i then
                    field[#field + 1] = text:sub(i, q - 1)
                end
                if text:sub(q + 1, q + 1) == '"' then
                    field[#field + 1] = '"'
                    i = q + 2
                else
                    inQuotes = false
                    i = q + 1
                end
            end
        else
            local p = text:find('[,"\r\n]', i)
            if not p then
                field[#field + 1] = text:sub(i)
                i = n + 1
            else
                if p > i then
                    field[#field + 1] = text:sub(i, p - 1)
                end
                local ch = text:sub(p, p)
                if ch == '"' then
                    if #field == 0 then
                        inQuotes = true
                    else
                        field[#field + 1] = '"'
                    end
                    i = p + 1
                elseif ch == ',' then
                    addField()
                    i = p + 1
                else
                    if ch == '\r' and text:sub(p + 1, p + 1) == '\n' then
                        i = p + 2
                    else
                        i = p + 1
                    end
                    addRecord()
                end
            end
        end
    end
    if inQuotes then
        error("unterminated quoted CSV field")
    end
    if #field > 0 or #row > 0 then
        addRecord()
    end
    return records
end

local function namedRecords(records)
    local headers = records[1] or {}
    local rows = {}
    for r = 2, #records do
        local record = records[r]
        local obj = {}
        local count = math.max(#headers, #record)
        for c = 1, count do
            local key = headers[c]
            if key == nil or key == "" then
                key = tostring(c)
            end
            if obj[key] == nil then
                obj[key] = record[c] or ""
            end
        end
        rows[#rows + 1] = obj
    end
    return { headers = headers, rows = rows, count = #rows }
end

-- Composition root. The builder injects selected modules and packaged data.
return function(dice, night, policy, tts, bundle)
    local api = {}
    api.shiftRoll = dice.shift

    function api.nightCavalry(unit)
        return night.cavalry(unit, policy)
    end

    local meta = bundle and bundle.meta or {
        id = "unknown",
        title = "unknown",
        displayName = "unknown",
        api = 1,
        dataPath = "",
    }
    local files = bundle and bundle.files or {}
    local documents = bundle and bundle.documents or {}
    local index = bundle and bundle.index or {}
    local csvCache = {}

    api.meta = meta
    api.id = meta.id
    api.title = meta.title or meta.id
    api.displayName = meta.displayName or meta.id
    api.dataPath = meta.dataPath or ""
    api.NULL = bundle and bundle.null or nil
    api.packedMap = bundle and bundle.packedMap or nil
    api.files = files
    api.documents = documents
    api.index = index

    local function resolve(path)
        if type(path) ~= "string" or path == "" then
            return nil
        end
        path = path:gsub("^%./", "")
        if files[path] ~= nil or documents[path] ~= nil then
            return path
        end
        if api.dataPath ~= "" then
            local candidate = api.dataPath .. "/" .. path
            if files[candidate] ~= nil or documents[candidate] ~= nil then
                return candidate
            end
        end
        return nil
    end

    function api.text(path)
        local key = resolve(path)
        if not key then
            return nil
        end
        return files[key]
    end

    function api.json(path)
        local key = resolve(path)
        if not key then
            return nil
        end
        return documents[key]
    end

    function api.csv(path)
        local key = resolve(path)
        if not key then
            return nil, "missing file " .. tostring(path)
        end
        local cached = csvCache[key]
        if cached ~= nil then
            return cached
        end
        local raw = files[key]
        if raw == nil then
            return nil, "not a text file " .. tostring(path)
        end
        local ok, parsed = pcall(function()
            if bundle.unitRecords and key==resolve("units/units.csv") then
                return namedRecords(bundle.unitRecords)
            end
            return namedRecords(parseCsv(raw))
        end)
        if not ok then
            return nil, parsed
        end
        csvCache[key] = parsed
        return parsed
    end

    api.tables = {}
    for _, entry in ipairs(index) do
        if entry.kind == "tables" and entry.format == "json" then
            local doc = documents[entry.path]
            if doc ~= nil then
                local stem = entry.path:match("([^/]+)%.json$")
                if stem and api.tables[stem] == nil then
                    api.tables[stem] = doc
                end
            end
        end
    end
    -- Only fill missing IDs: a compatibility/derived document sharing an ID
    -- with a real table file must not overwrite that file's stem entry.
    for _, entry in ipairs(index) do
        if entry.kind == "tables" and entry.format == "json" then
            local doc = documents[entry.path]
            if type(doc) == "table" and type(doc.id) == "string"
                    and api.tables[doc.id] == nil then
                api.tables[doc.id] = doc
            end
        end
    end

    function api.table(id)
        return api.tables[id]
    end

    api.data = {
        tables = api.tables,
        files = files,
        documents = documents,
        index = index,
    }

    api.modules = {}
    if tts then
        for name, value in pairs(tts) do
            api[name] = value
            api.modules[name] = value
        end
        if tts.reformFactory and tts.morale and tts.casualty and tts.moraleLevel and tts.opportunity then
            api.reform = tts.reformFactory.make({
                morale = tts.morale, casualty = tts.casualty,
                morale_level = tts.moraleLevel, opportunity = tts.opportunity
            })
        end
        if tts.assaultCombatFactory and tts.assaultMeleeFactory and tts.morale and tts.casualty and tts.assaultMeleeTable then
            api.assaultMelee = tts.assaultMeleeFactory.make({
                fire = tts.fire, casualty = tts.casualty, table = tts.assaultMeleeTable,
                unit_modifiers = tts.assaultUnitModifiers
            })
            api.assaultCombat = tts.assaultCombatFactory.make({
                shooting_factory = tts.shootingFactory, fire = tts.fire,
                casualty = tts.casualty, morale = tts.morale,
                melee = api.assaultMelee, assault_modifiers = tts.assaultModifiers
            })
        end
    end

    -- Keep title-specific scenario setup separate from the common registry.
    function api.titleMoveContext(step, unit, opts)
        assert(api.title_movement, "title movement module not bundled")
        return api.title_movement.context(api, step, unit, opts)
    end
    function api.newTitleMap(review)
        assert(api.title_map, "title map module not bundled")
        -- 实机走预索引：CSV 在 TTS 里解析要一分钟以上，盘面等不起。
        if type(api.packedMap) == "table" and type(api.title_map.fromPacked) == "function" then
            local grid = api.titleBindings and api.titleBindings.grid
            local ok, map = pcall(api.title_map.fromPacked, api.packedMap, review, grid)
            if ok and map then
                api.titleMapSource = "packed"
                return map
            end
            api.titleMapPackError = ok and "fromPacked returned no map" or tostring(map)
        end
        api.titleMapSource = "csv"
        return api.title_map.fromBundle(api, review)
    end
    function api.newScenarioAssembly(opts)
        assert(api.title_scenarios and api.scenario, "scenario modules not bundled")
        local merged = {}
        for k, v in pairs(opts or {}) do merged[k] = v end
        merged.core = merged.core or api.scenario
        if merged.map and not merged.edgeIndex then merged.edgeIndex = merged.map.edgeIndex end
        return api.title_scenarios.new(merged)
    end
    api.titleBindings = tts and tts.bindings or {}
    api.adapterInstance = nil
    api.panelRuntime = nil
    api.pendingLoad = nil
    api.pendingPanelLoad = nil

    -- 盘面使用的标题地图。默认走"原始标注"：边数值来自 edges.csv，逐条齐全，
    -- 但复核签名还没做（校读范畴），正式 crossing() 会一律返回 known=false。
    -- 这不是把边标成已核，只是给盘面高亮与逐格结算一条可走的通道；
    -- 面板与日志都会标明当前口径，复核表补齐后可直接切回 review。
    function api.rawEdgeMap(map)
        assert(type(map) == "table" and type(map.crossing) == "function", "map index required")
        local wrapper = {}
        for k, v in pairs(map) do wrapper[k] = v end
        wrapper.crossing = function(from, to)
            local e = type(map.rawCrossing) == "function" and map.rawCrossing(from, to) or nil
            if not e then
                return { known = false, reason = "edge_missing", from = from, to = to }
            end
            e.known = true
            return e
        end
        wrapper.reviewMode = "raw"
        return wrapper
    end

    function api.ensureTitleMap(mode)
        if api.titleMapInstance == nil and api.newTitleMap then
            local ok, map = pcall(api.newTitleMap)
            api.titleMapInstance = ok and map or nil
            if not ok then api.titleMapError = tostring(map) end
        end
        if api.titleMapInstance == nil then return nil end
        if mode == "review" then return api.titleMapInstance end
        if api.titleMapRaw == nil then
            api.titleMapRaw = api.rawEdgeMap(api.titleMapInstance)
        end
        return api.titleMapRaw
    end

    -- 10.1 影响区域：战斗单位向正面格边紧邻的格子施加。
    -- 行军队列 / PGD / 挂车炮兵 / 弹药车 / 无弹药放列炮兵不施加；将领不施加。
    -- 10.1.2 不延伸至该单位被禁止进入的格，这里按地形可通行性过滤。
    function api.boardZones(adapter, side, map)
        local zones = {}
        if type(adapter) ~= "table" or type(adapter.ruleUnits) ~= "table" then return zones end
        map = map or api.ensureTitleMap("raw")
        if not map then return zones end
        for guid, unit in pairs(adapter.ruleUnits) do
            if unit.side ~= side and unit.removed ~= true then
                local arm = unit.arm or unit.kind
                local exempt = arm == "leader" or arm == "general"
                    or unit.state == "pgd"
                    or unit.formation == "march_column"
                    or arm == "caisson"
                    or (arm == "artillery" and unit.formation == "limbered")
                    or (arm == "artillery" and unit.ammo == 0)
                local facing = unit.facing
                local hex = unit.hex
                if not exempt and type(hex) == "string" and type(facing) == "string"
                    and facing ~= "all_around" then
                    local ahead = map.neighbour and map.neighbour(hex, facing)
                    if ahead then
                        local terrain = map.terrain(ahead)
                        local name = type(terrain) == "table" and terrain.terrain or nil
                        -- 只能进入的地形才谈得上被施加影响区域；判不出的格不施加。
                        if name and api.title_movement and api.title_movement.movementValue then
                            local probe = api.table(api.id .. ".movement")
                            local value = probe and api.title_movement.movementValue(probe, name, "infantry")
                            if type(value) == "number" or value == "NP" then
                                zones[#zones + 1] = { hex = ahead, side = unit.side, arm = arm, guid = guid, unit = guid }
                            end
                        end
                    end
                end
            end
        end
        return zones
    end

    -- 13.1.4 敌方战斗单位所在格，不得进入。
    function api.boardEnemyCombatHexes(adapter, side)
        local set = {}
        if type(adapter) ~= "table" or type(adapter.ruleUnits) ~= "table" then return set end
        for _, unit in pairs(adapter.ruleUnits) do
            local arm = unit.arm or unit.kind
            if unit.side ~= side and unit.removed ~= true and type(unit.hex) == "string"
                and (arm == "infantry" or arm == "artillery" or arm == "cavalry") then
                set[unit.hex] = true
            end
        end
        return set
    end

    -- 终点格上已有的单位（11.x 堆叠），排除正在移动的这一枚。
    function api.boardOccupants(adapter, hex, excludeGuid)
        local out = {}
        if type(adapter) ~= "table" or type(adapter.ruleUnits) ~= "table" then return out end
        for guid, unit in pairs(adapter.ruleUnits) do
            if guid ~= excludeGuid and unit.hex == hex and unit.removed ~= true then
                out[#out + 1] = unit
            end
        end
        table.sort(out, function(a, b) return tostring(a.id) < tostring(b.id) end)
        return out
    end

    -- 盘面单步移动上下文：把标题移动表、地图、影响区域与占用一起交出去。
    function api.boardMoveContext(request, adapter)
        if type(request) ~= "table" then
            return { ok = false, kind = "missing", reason = "move_request_missing" }
        end
        local map = api.ensureTitleMap("raw")
        if not map then
            return { ok = false, kind = "missing", reason = "title_map_missing" }
        end
        if type(api.title_movement) ~= "table" then
            return { ok = false, kind = "missing", reason = "title_movement_missing" }
        end
        local unit = type(adapter) == "table" and type(adapter.ruleUnits) == "table"
            and adapter.ruleUnits[request.guid] or nil
        if type(unit) ~= "table" then
            return { ok = false, kind = "missing", reason = "unit_missing" }
        end
        local zones = api.boardZones(adapter, unit.side, map)
        local enemies = api.boardEnemyCombatHexes(adapter, unit.side)
        local occupants = api.boardOccupants(adapter, request.to, request.guid)
        -- 12.6.4.2：落在格边上时，这一步要按横队压着的两格里较贵的地形扣 MP。
        local cellsAfter = nil
        if type(adapter) == "table" and type(adapter.spanPending) == "table" then
            local pending = adapter.spanPending[request.guid]
            if type(pending) == "table" and type(pending.span) == "table" then
                local list = pending.span.cells or { pending.span.a, pending.span.b }
                cellsAfter = {}
                for i, hex in ipairs(list) do cellsAfter[i] = hex end
            end
        end
        -- 12.6.7：多格横队冲进的资格从盘面算——动之前两格里只有一格贴着敌方战斗单位，
        -- 这一步走完仍保持接触（回旋是"靠近"，不是借机走开）。
        local impetus = nil
        local coords = type(adapter) == "table" and adapter.coords or nil
        if type(cellsAfter) == "table" and type(coords) == "table"
            and type(coords.neighbor) == "function" then
            local function engaged(hexes)
                local n = 0
                for _, hex in ipairs(hexes) do
                    if type(hex) == "string" then
                        for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
                            local near = coords.neighbor(hex, side, adapter.grid)
                            if near and enemies[near] then n = n + 1 break end
                        end
                    end
                end
                return n
            end
            local before = { request.from }
            if type(adapter.spans) == "table" then
                local span = adapter.spans[request.guid]
                if type(span) == "table" and type(span.a) == "string" and type(span.b) == "string" then
                    before = { span.a, span.b }
                end
            end
            impetus = {
                cells = #before,
                engaged_cells = engaged(before),
                engaged_after = engaged(cellsAfter),
            }
        end
        -- 9.2.1 回旋：多格横队一侧留在格里、另一侧转入相邻格，算子是一次挪到斜对格，
-- from/to 本身不相邻。按经过的中间格拆成两段算，不能当成"未登记的格边"拒掉。
        local path = nil
        if type(cellsAfter) == "table" and #cellsAfter >= 2 and type(adapter) == "table"
            and type(adapter.coords) == "table" and type(adapter.coords.adjacent) == "function"
            and type(request.from) == "string" and type(request.to) == "string"
            and request.from ~= request.to
            and not adapter.coords.adjacent(request.from, request.to, adapter.grid) then
            for _, side in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
                local mid = adapter.coords.neighbor(request.from, side, adapter.grid)
                if mid and adapter.coords.adjacent(mid, request.to, adapter.grid) then
                    path = { mid, request.to }
                    break
                end
            end
        end
        local ctx = api.title_movement.context(api, { from = request.from, to = request.to }, unit, {
            map = map,
            zones = zones,
            enemy_combat_hexes = enemies,
            existing_units = occupants,
            cells_after = cellsAfter,
            impetus = impetus,
            path = path,
        })
        if type(ctx) == "table" then
            ctx.ok = ctx.ok ~= false and ctx.reason == nil
            ctx.reviewMode = map.reviewMode
            ctx.zones_count = #zones
            -- 12.2 / 12.3.7：本动作开始前玩家已经摆成的变阵，MP 在首步一次性花。
            local due = type(adapter) == "table" and type(adapter.formationPending) == "table"
                and adapter.formationPending[request.guid] or nil
            if type(due) == "table" and type(due.cost) == "number" then
                ctx.formation_change = {
                    cost = due.cost, from = due.from, to = due.to,
                    quarter_turn = due.quarter_turn == true, rule = due.rule,
                }
            end
        end
        return ctx
    end

    -- 拾起时的可达域：给盘面高亮与"能走多远"的即时反馈，不参与裁决。
    function api.boardReachable(adapter, guid)
        local map = api.ensureTitleMap("raw")
        if not map or type(api.title_movement) ~= "table" or type(api.reachable) ~= "table" then
            return nil
        end
        local unit = type(adapter) == "table" and type(adapter.ruleUnits) == "table"
            and adapter.ruleUnits[guid] or nil
        if type(unit) ~= "table" or type(unit.hex) ~= "string" then return nil end
        local doc = api.table(api.id .. ".movement")
        if type(doc) ~= "table" then return nil end
        local budget = unit.remaining_mp
        if type(budget) ~= "number" then budget = unit.mp end
        if type(budget) ~= "number" then return nil end
        -- 12.2 / 12.3.7：已经摆好但还没付的变阵费要从可达域的预算里先扣掉，
        -- 免得高亮画出一格玩家其实走不到。
        local due = type(adapter) == "table" and type(adapter.formationPending) == "table"
            and adapter.formationPending[guid] or nil
        if type(due) == "table" and type(due.cost) == "number" and due.cost > 0 then
            budget = budget - due.cost
            if budget < 0 then budget = 0 end
        end
        return api.reachable.compute({
            map = map, movement = api.title_movement, doc = doc,
            unit = unit, from = unit.hex, budget = budget, api = api,
        })
    end

    -- 可达域高亮：用矢量线（Global.setVectorLines）在格心画小方框，拾起时铺、放下/取消时收。
    -- 为什么不用 spawnObject 铺色块：每拾起一次要同步生成上百个带物理的 BlockRectangle，
    -- 放下再逐个 destruct，Unity 反复加载/卸载上千资源（实测每次约 120ms），盘面一拾起就卡。
    -- 矢量线由渲染器批量画，不生成物件、不进存档、不碰物理，几百格也是一次调用，无卡顿。
    -- 宿主没有矢量线能力（纯规则测试）就静默跳过——规则判定不依赖它。
    function api.makeHighlighter(opts)
        opts = opts or {}
        local limit = opts.limit or 800
        local size = opts.size or 0.22
        local thickness = opts.thickness or 0.06
        local color = opts.color or { r = 0.25, g = 0.95, b = 0.35 }
        local liveCount = 0
        local highlighter = {}
        -- 矢量线入口：测试可注入 opts.setVectorLines；实机走 Global.setVectorLines
        -- （Global 是 userdata，不能按 table 判，直接取方法）。
        local function resolveSetLines()
            if type(opts.setVectorLines) == "function" then return opts.setVectorLines end
            local g = _G.Global
            if g ~= nil then
                local ok, fn = pcall(function() return g.setVectorLines end)
                if ok and type(fn) == "function" then return fn end
            end
            if type(_G.setVectorLines) == "function" then return _G.setVectorLines end
            return nil
        end
        local function applyLines(lines)
            local fn = resolveSetLines()
            if type(fn) ~= "function" then return false end
            return pcall(fn, lines)
        end
        function highlighter.clear()
            applyLines({})
            liveCount = 0
        end
        -- 读档/重开：矢量线本身不进存档，清掉当前绘制即可；旧档若残留早年生成的
        -- labReachHighlight 色块物件，按名字扫一遍删掉（只在读档时做一次，不影响拾起）。
        function highlighter.purge()
            highlighter.clear()
            local markName = opts.name or "labReachHighlight"
            local all = type(_G.getObjects) == "function" and _G.getObjects() or nil
            if type(all) ~= "table" then return 0 end
            local removed = 0
            for _, obj in ipairs(all) do
                local ok, name = pcall(function() return obj.getName() end)
                if ok and name == markName and type(obj.destruct) == "function" then
                    if pcall(obj.destruct) then removed = removed + 1 end
                end
            end
            return removed
        end
        function highlighter.show(reach, adapter)
            highlighter.clear()
            if type(reach) ~= "table" or type(reach.list) ~= "table" then return 0 end
            if adapter == nil or type(adapter.worldOfHex) ~= "function" then return 0 end
            if type(resolveSetLines()) ~= "function" then return 0 end
            local lines = {}
            local drawn = 0
            local s = size
            for _, item in ipairs(reach.list) do
                if drawn >= limit then break end
                local pos = adapter:worldOfHex(item.hex)
                if type(pos) == "table" then
                    local x, z = pos.x, pos.z
                    local y = (pos.y or 1.5) + 0.08
                    -- 格心一个小方框（4 段矢量线）标出可达格。
                    local p1 = { x = x - s, y = y, z = z - s }
                    local p2 = { x = x + s, y = y, z = z - s }
                    local p3 = { x = x + s, y = y, z = z + s }
                    local p4 = { x = x - s, y = y, z = z + s }
                    lines[#lines + 1] = { points = { p1, p2 }, color = color, thickness = thickness }
                    lines[#lines + 1] = { points = { p2, p3 }, color = color, thickness = thickness }
                    lines[#lines + 1] = { points = { p3, p4 }, color = color, thickness = thickness }
                    lines[#lines + 1] = { points = { p4, p1 }, color = color, thickness = thickness }
                    drawn = drawn + 1
                end
            end
            if applyLines(lines) then liveCount = drawn else liveCount = 0 end
            return drawn
        end
        function highlighter.count()
            return liveCount
        end
        return highlighter
    end

    local eventAliases = {
        onObjectPickUp = "onObjectPickedUp",
        onObjectDrop = "onObjectDropped",
    }
    local function canonicalEvent(name)
        return eventAliases[name] or name
    end

    api.handlers = {}
    function api.onEvent(name, handler)
        api.handlers[canonicalEvent(name)] = handler
    end

    function api.onGlobalEvent(name, ...)
        local key = canonicalEvent(name)
        local instance = api.adapterInstance
        local panel = api.panelRuntime
        local handler = api.handlers[key]

        if key == "labPanelClick" then
            local playerColor, value, buttonId = ...
            -- 物件脚本用 Global.call 转投时只带一个表，这里与生成的 labPanelClick 一样解包。
            if type(playerColor) == "table" and value == nil and buttonId == nil then
                local args = playerColor
                playerColor = args.player_color or args.player or args.color
                value = args.value
                buttonId = args.id
            end
            -- XML 按钮传 Player userdata。先取实际座位，避免按无阵营玩家放行，
            -- 也避免把不可序列化的 Player 对象写入签和行动日志。
            if type(playerColor) == "userdata" or type(playerColor) == "table" then
                local ok, color = pcall(function() return playerColor.color end)
                if not ok or type(color) ~= "string" or color == "" then
                    return {ok=false, reason="player_color_required"}
                end
                playerColor = color
            end
            -- 射击节（15.5）桌面点选：物件脚本转投 "fbp|<guid>"（先点己方算子，再点敌方堆叠）。
            if type(value) == "string" and value:sub(1, 4) == "fbp|" then
                return api.fireBoardPick(playerColor, value:sub(5))
            end
            -- 盘面上点炮（物件 onClick 脚本转投这里）与面板"机会射击"按钮共用一条通道。
            if type(value) == "string" and value:sub(1, 5) == "pick|" then
                local cmd = value:sub(6)
                if cmd == "arm" then
                    return api.armReactionPick()
                elseif cmd == "cancel" then
                    return api.closeReactionPick()
                elseif cmd == "fire" then
                    return api.submitReactionPick(playerColor)
                elseif cmd ~= "" then
                    return api.reactionPick(cmd, playerColor)
                end
            end
            -- "fire|" 按钮（射击节开/确认/结算/掷骰/落实）由常驻面板统一处理；
            -- 没有面板运行时才退回 fire_board 自己的 onClick。
            local board = api.fireBoardRuntime
            if board and type(value) == "string" and value:sub(1, 5) == "fire|"
                    and not (panel and type(panel.onButtonClick) == "function") then
                local boardResult = board:onClick(playerColor, value)
                if boardResult ~= nil then
                    return boardResult
                end
            end
            local panelResult = panel and panel:onButtonClick(playerColor, value, buttonId) or nil
            local handlerResult = type(handler) == "function" and handler(...) or nil
            if panelResult ~= nil then
                return panelResult
            end
            if handlerResult ~= nil then
                return handlerResult
            end
            return instance and instance:dispatch(key, ...) or nil
        end

        -- 抽取杯（通规 5.3.11 / 8.9）：玩家从「MU判定袋」拖出物件就是抽签。
        -- TTS 的签名是 onObjectLeaveContainer(container, object)，没有玩家颜色参数；
        -- 面板自己从 object.held_by_color 推抽取方，推不出来就按"未识别"显示。
        if key == "onObjectLeaveContainer" then
            local container, object = ...
            local runtime = api.panelRuntime
            if runtime and type(runtime.onObjectLeftContainer) == "function" then
                local drawn = runtime:onObjectLeftContainer(container, object)
                if drawn ~= nil then
                    return drawn
                end
            end
        end

        if panel and instance and (key=="onObjectPickedUp" or key=="onObjectDropped") then
            local color,obj=...
            local handled=api.assaultPanel and api.assaultPanel.object(panel,key,color,obj)
            if handled then return handled end
        end
        -- 射击指定只处理全局拿放事件。不要给整桌算子改写脚本。
        -- 两套回调名可在一次拿放中连发，按物件去重，放下仍回登记格。
        if panel and panel.fireBoardOpen and api.fireBoardRuntime and instance
                and (key == "onObjectPickedUp" or key == "onObjectDropped") then
            local player, object = ...
            local guid = instance:_object(object)
            local hex = guid and instance.positions[guid]
            if hex then
                local picks = api.firePicks
                if key == "onObjectPickedUp" then
                    if not picks[guid] then
                        picks[guid] = true
                        return api.fireBoardPick(player, guid)
                    end
                elseif picks[guid] then
                    picks[guid] = nil
                    if not instance:_placeObject(guid, hex) then
                        panel:_broadcast("射击指定后未能复位，请核对登记格 " .. hex)
                        return {ok=false, reason="fire_pick_restore_failed"}
                    end
                end
                return {ok=true}
            end
        end

        if key == "onLoad" then
            local saved = ...
            -- 待读档状态必须在装配前挂上：createAdapter / createPanelRuntime 在各自
            -- 末尾消费 pendingLoad / pendingPanelLoad。装配后再挂就没人消费了——
            -- 那会让读档后阶段回到指挥阶段、兵力与 MP 全回默认（位置因重扫盘面还在）。
            if saved ~= nil and saved ~= "" then
                if not api.adapterInstance then api.pendingLoad = saved end
                if not api.panelRuntime then api.pendingPanelLoad = saved end
            end
            -- 图包带装配配置时，加载即扫盘并起面板（不依赖外部脚本先跑一遍）
            local booted = api.autoBootIfConfigured()
            if booted then
                api.lastBoot = booted
            end
            -- 装配可能新建了面板/适配器：重取引用，顶部捕获的旧引用可能已失效。
            local instance = api.adapterInstance
            local panel = api.panelRuntime
            -- 上一次会话可能没来得及清可达高亮：那些绿块是辅助物件，会跟着存档
            -- 一起被读回来（旧档里就有）。这里按名字扫一遍删掉，免得盘上一片绿。
            local hl = instance and instance.opts and instance.opts.highlighter
            if type(hl) == "table" and type(hl.purge) == "function" then
                local okPurge, purged = pcall(hl.purge)
                if okPurge then api.purgedHighlights = purged end
            end
            local handlerResult = type(handler) == "function" and handler(...) or nil
            local panelResult = nil
            if panel and saved ~= nil and saved ~= "" then
                -- 装配时已消费 pendingPanelLoad 的话直接用其结果，避免重复 onLoad。
                panelResult = panel.bootLoad or panel:onLoad(saved)
                if panelResult and (panelResult.restored or panelResult.adapterOnly) then
                    -- Pay the first roster encode during loading, before any drag.
                    if panel.warmRosterCheckpoint then pcall(panel.warmRosterCheckpoint, panel) end
                    if handlerResult ~= nil then
                        return handlerResult
                    end
                    return panelResult
                end
            end
            if instance then
                local dispatched = instance:dispatch(key, ...)
                if handlerResult == nil then
                    handlerResult = dispatched
                end
                return handlerResult
            end
            if handlerResult ~= nil then
                return handlerResult
            end
            return panelResult
        end

        local result = nil
        if type(handler) == "function" then
            result = handler(...)
        end

        if key == "onSave" and result == nil and panel then
            result = panel:onSave()
            -- The panel already saved this adapter. Dispatching again builds a
            -- second full JSON payload whose return value would be discarded.
            if type(result) == "string" and panel.adapter == instance then return result end
        end

        if instance then
            -- 传原始回调名（不是归一化后的 key）：TTS 2.0 对同一次落子连发
            -- onObjectDropped 与 onObjectDrop，适配器靠名字区分做重复去重。
            local dispatched = instance:dispatch(name, ...)
            if result == nil then
                result = dispatched
            end
        end
        return result
    end

    -- 注入作品常量（格网、锚点、容差）与运行期依赖（roster、state、runtime），
    -- 创建适配器实例并作为 Global 事件的统一收件人。
    function api.createAdapter(opts)
        opts = opts or {}
        local bindings = opts.bindings or api.titleBindings or {}
        local merged = {}
        for k, v in pairs(opts) do
            merged[k] = v
        end
        merged.coords = merged.coords or api.coords
        -- 规则移动依赖在这一层就挂上：ruleUnits 要等装配扫盘后才建，
        -- 若等到创建 adapter 时才判断，盘面拾起会永远拿不到 ruleMove。
        -- 是否真走规则移动由 adapter 自己的 ruleUnits 决定，这里只提供通道。
        merged.ruleMove = merged.ruleMove or api.moveFlow
        merged.move = merged.move or api.move
        merged.bindings = bindings
        -- 盘面移动通道：标题移动表 + 原始边标注地图。缺件就留空，
        -- 拾起不会自动开移动，一切照旧走自由摆放。
        if merged.moveContext == nil and type(api.title_movement) == "table" then
            merged.moveContext = function(request, instance)
                return api.boardMoveContext(request, instance)
            end
        end
        if merged.reachable == nil and type(api.reachable) == "table" then
            merged.reachable = function(instance, guid)
                return api.boardReachable(instance, guid)
            end
        end
        if merged.highlighter == nil then
            merged.highlighter = api.makeHighlighter({})
        end
        -- 阶段闸门：adapter 只认一个回调，真正的判定在 panelRuntime 的 turn 状态上。
        -- 渲染期 panelRuntime 可能还没建，所以回调里每次现取，不缓存状态引用。
        if merged.phaseGate == nil then
            merged.phaseGate = function(kind)
                local runtime = api.panelRuntime
                if runtime == nil then return nil end
                if type(runtime.phaseGate) ~= "function" then return nil end
                return runtime.phaseGate(kind)
            end
        end
        if merged.isSetup == nil then
            merged.isSetup = function()
                local runtime = api.panelRuntime
                local st = runtime and runtime.turnState
                return type(st) == "table" and st.setup == true
            end
        end
        if merged.grid == nil then
            merged.grid = bindings.grid
        end
        if merged.anchors == nil then
            merged.anchors = bindings.anchors
        end
        if merged.edgeTolerance == nil then
            merged.edgeTolerance = bindings.edgeTolerance
        end
        -- 作品自带的分段标定（bindings/calibration.lua，作为 api.calibration 注入）
        -- 优先于 private/ 锚点。bindings 只放数据，函数不放进去。
        -- 调用方自定 grid 时不套用作品标定：两套坐标系混用会把格判成图外。
        if merged.transform == nil and opts.grid == nil
            and api.calibration and api.calibration.transform then
            merged.transform = api.calibration.transform
        end
        -- 跨格阵型的盘面资格：摆成两格就要满足横队/散兵的格数规则
        -- （12.6.1 步兵两格至少 5 点、12.6.2 骑兵最多 ceil(点/4) 格、纵队与方阵只能单格）。
        -- 缺兵力/缺地形属于数据待核，不在这里拦，交给规则面板。
        if merged.spanCheck == nil then
            merged.spanCheck = function(unit, span)
                -- 作品明文禁入的格（专规 4.7 水库格）：两格阵型任何一格压上去都不行。
                if type(merged.entryDenied) == "function" then
                    for _, hex in ipairs({ span and span.a, span and span.b }) do
                        if type(hex) == "string" then
                            local okD, deny = pcall(merged.entryDenied, hex)
                            if okD and type(deny) == "table" then
                                return false, deny.message or deny.reason or "terrain_denied"
                            end
                        end
                    end
                end
                local formation = api.formation
                if type(formation) ~= "table" or type(formation.validateFormation) ~= "function" then
                    return true
                end
                local arm = unit.arm or unit.kind
                local strength = unit.points
                if arm == nil or type(strength) ~= "number" then
                    return true
                end
                local terrains = nil
                local map = api.ensureTitleMap and api.ensureTitleMap("raw") or nil
                if map and type(map.terrain) == "function" then
                    local t1 = map.terrain(span.a)
                    local t2 = map.terrain(span.b)
                    local n1 = t1 and t1.terrain or nil
                    local n2 = t2 and t2.terrain or nil
                    if n1 and n2 then
                        -- 只带地形名：开阔地 formation 模块直接放行并继续查格数，
                        -- 其他地形缺"允许哪些阵型"的数据时会显式 missing（放行），不猜。
                        terrains = { { name = n1 }, { name = n2 } }
                    end
                end
                local res = formation.validateFormation({
                    arm = arm, strength = strength,
                    formation = unit.formation or "line",
                    cells = 2, terrains = terrains, facing = unit.facing,
                })
                if res and res.status == "violation" then
                    return false, res.reason
                end
                return true
            end
        end
        if merged.formation == nil then
            merged.formation = api.formation
        end
        -- 12.2 / 12.3.7：玩家在盘面上把算子摆成另一个阵型时，主动变阵要花 MP。
        -- 价钱交给 title 层（阵型改变消耗表 + 连半回旋自动判定），adapter 只负责结账。
        if merged.formationChange == nil then
            merged.formationChange = function(spec)
                local movement = api.title_movement
                if type(movement) ~= "table" or type(movement.formationChange) ~= "function" then
                    return { ok = false, reason = "formation_change_rule_missing" }
                end
                return movement.formationChange(api, spec)
            end
        end
        -- 作品条文明文禁入的格（专规 4.7 水库格）：盘面强行落子被拒的提示、
        -- 两格阵型另一格压上去的校验，都走作品层的这一份口径。
        if merged.entryDenied == nil then
            merged.entryDenied = function(hex)
                local movement = api.title_movement
                if type(movement) ~= "table" or type(movement.entryDenied) ~= "function" then
                    return nil
                end
                local map = api.ensureTitleMap and api.ensureTitleMap("raw") or nil
                return movement.entryDenied(api, map, hex)
            end
        end
        -- 12.6.6.1：横队受击面要按格地形判"有没有侧翼"，村庄、农舍与房屋格没有。
        if merged.terrainOf == nil then
            merged.terrainOf = function(hex)
                local map = api.ensureTitleMap and api.ensureTitleMap("raw") or nil
                if map and type(map.terrain) == "function" then
                    local t = map.terrain(hex)
                    if type(t) == "table" then
                        return t.terrain or t.name
                    end
                end
                return nil
            end
        end
        -- 12.3.4 / 12.3.6：延展或收缩一格的地形成本（不含格边附加），按移动表取该格地形值。
        -- 步兵在调用方另加 +1（12.3.4.1），这里只给纯地形成本。
        -- force_terrain：12.8.2.1 道路纵队收缩"依然视为使用道路/小路移动"，
        -- 调用方指定按哪种地形的值取（"道路"），不看该格实际地形。
        if merged.terrainMoveCost == nil then
            merged.terrainMoveCost = function(hex, arm, force_terrain)
                local map = api.ensureTitleMap and api.ensureTitleMap("raw") or nil
                local doc = api.table and api.table(api.id .. ".movement") or nil
                local movement = api.title_movement
                if not map or type(map.terrain) ~= "function" or type(doc) ~= "table"
                    or type(movement) ~= "table" or type(movement.movementValue) ~= "function" then
                    return nil
                end
                local terrain = force_terrain
                if type(terrain) ~= "string" then
                    terrain = map.terrain(hex)
                    if type(terrain) == "table" then terrain = terrain.terrain or terrain.name end
                end
                if type(terrain) ~= "string" then return nil end
                local value = movement.movementValue(doc, terrain, arm)
                if type(value) ~= "number" then return nil end
                return value, terrain
            end
        end
        local instance = api.adapter.new(merged)
        api.adapterInstance = instance
        if api.pendingLoad ~= nil then
            local saved = api.pendingLoad
            api.pendingLoad = nil
            local ok, loaded = pcall(instance.onLoad, instance, saved)
            instance.bootLoad = ok and loaded or { ok = false, reason = tostring(loaded) }
        end
        return instance
    end

    function api.installAdapter(opts)
        return api.createAdapter(opts)
    end

    -- 加载即装配：扫一遍盘面，把每枚棋子的世界坐标落成格号（positions），
    -- 再以 rosterState 建立 guid -> OOB 单位映射，最后交 createAdapter。
    -- 盘外对象（盒里、桌上散放）只记录不报错；无法扫盘时明确返回失败。
    function api.bootBoard(opts)
        opts = opts or {}
        local function point3(p)
            if type(p) ~= "table" or type(p.x) ~= "number" then
                return nil
            end
            if type(p.z) == "number" then
                return { x = p.x, z = p.z, y = p.y }
            end
            if type(p.y) == "number" then
                return { x = p.x, z = p.y, y = p.y }
            end
            return nil
        end
        local adapterOpts = opts.adapter or {}
        if adapterOpts.rosterState == nil then
            adapterOpts.rosterState = opts.rosterState
        end
        if adapterOpts.roster == nil then
            adapterOpts.roster = opts.roster or api.roster
        end
        if adapterOpts.ruleUnits == nil then
            adapterOpts.ruleUnits = opts.ruleUnits
        end
        adapterOpts.validateObjects = opts.validateObjects ~= nil and opts.validateObjects or false
        local ad = api.adapterInstance or api.createAdapter(adapterOpts)
        local runtime = ad.runtime or {}
        -- 物件中文名在 Nickname；assembly 导出同一份取名实现，扫盘与面板口径必须一致。
        local lookupName = (api.assembly and api.assembly.objectName) or function(obj)
            if obj == nil then return nil end
            local ok, nick = pcall(function() return obj.getNickname() end)
            if ok and type(nick) == "string" and nick ~= "" then return nick end
            local okName, name = pcall(function() return obj.getName() end)
            if okName and type(name) == "string" then return name end
            return nil
        end
        if type(runtime.listObjects) ~= "function" then
            return { ok = false, reason = "board listing unavailable" }
        end
        local listed = runtime.listObjects()
        local positions, outside = {}, {}
        local spans = {}
        -- 延展标记：多格横队再往外延长的那一格（12.3/12.6.1/12.6.2）。
        local looseExtensions = {}
        local markerAssets = {}
        local scanned, unbound = 0, 0
        -- 有 rosterState 时只认它登记过的 guid（棋子）；否则按"全部有坐标对象"处理，
        -- 由调用方自行判断结果是否可信。已装配的 adapter 自带的 rosterState 也算数。
        local boundState = adapterOpts.rosterState or ad.rosterState
        local byGuid = boundState and boundState.byGuid or nil

        -- TTS 的物件是 userdata，取 GUID 只能走方法；写死 type(obj)=="table" 会一个都取不到。
        local function guidOf(obj)
            if type(obj) == "string" then
                return obj
            end
            if obj == nil then
                return nil
            end
            local okField, field = pcall(function() return obj.guid end)
            if okField and type(field) == "string" and field ~= "" then
                return field
            end
            local okMeth, meth = pcall(function() return obj:getGUID() end)
            if okMeth and type(meth) == "string" and meth ~= "" then
                return meth
            end
            return nil
        end

        for _, obj in pairs(listed or {}) do
            local guid = guidOf(obj)
            if guid then
                scanned = scanned + 1
                -- 中文名都在 Nickname，getName() 只给类型名（"Custom_Tile"/"Infinite_Bag"），
                -- 认名一律走 assembly 的同一份实现，别各写一套。
                local objName = lookupName(obj)
                -- 图包把被动状态标记做成无限袋（"大混乱"等），取贴片要靠它的 guid。
                local okTag, tag = pcall(function() return obj.tag end)
                if okTag and tag == "Infinite" then
                    local nm = objName or ""
                    if nm:find("混乱") and markerAssets.disorder == nil then
                        markerAssets.disorder = guid
                    end
                end
                if byGuid and not byGuid[guid] then
                    -- 延展标记也是未绑定物件，但它不是棋子：按名字认出来，落格后挂到横队上。
                    if objName and objName:find("延展", 1, true) then
                        local point = type(runtime.position) == "function" and runtime.position(guid) or nil
                        local world = point and point3(point) or nil
                        local located = world and ad:_hexFromWorld(world) or nil
                        if located and located.ok then
                            looseExtensions[#looseExtensions + 1] = { guid = guid, hex = located.hex }
                        else
                            unbound = unbound + 1
                        end
                    else
                        -- 地图 tile、桌面、骰子、盒子里没绑定的物件：不算棋子，只计数
                        unbound = unbound + 1
                    end
                else
                    local point = type(runtime.position) == "function" and runtime.position(guid) or nil
                    local world = point and point3(point) or nil
                    -- 压在格边上＝两格阵型（盘面口径，延展标记再往外延长）。
                    -- 先试跨格，认定不了才按单格落格。
                    local span = world and ad.coords and ad.transform
                        and ad.coords.spanAtWorld(world, ad.transform, ad.grid) or nil
                    if span then
                        positions[guid] = span.a
                        spans[guid] = { a = span.a, b = span.b, side = span.side,
                            cells = { span.a, span.b } }
                    else
                        local located = world and ad:_hexFromWorld(world) or nil
                        if located and located.ok then
                            positions[guid] = located.hex
                        else
                            outside[#outside + 1] = guid
                        end
                    end
                end
            end
        end
        local onBoard = 0
        -- positions 表示"盘面此刻在哪"，重复扫盘必须重建，否则旧的落格会累积成脏数据。
        if opts.merge ~= true then
            ad.positions = {}
            ad.spans = {}
        end
        if ad.spans == nil then
            ad.spans = {}
        end
        local spanCount = 0
        for guid, hex in pairs(positions) do
            ad.positions[guid] = hex
            onBoard = onBoard + 1
        end
        for guid, span in pairs(spans) do
            ad.spans[guid] = span
            spanCount = spanCount + 1
        end
        -- 延展标记归到沿横队轴向紧挨着的那个单位（两端都认）；接不上的只计数，
        -- 不猜归属、也不改任何单位。格数上限留给装配期的阵型校验兜住。
        local extensionCount, extensionUnassigned = 0, 0
        if #looseExtensions > 0 then
            if opts.merge ~= true then ad.extensions = {} end
            ad.extensions = ad.extensions or {}
            for _, ext in ipairs(looseExtensions) do
                local owner = nil
                for guid, span in pairs(ad.spans) do
                    local axis = span.side
                    local cells = span.cells or {}
                    if axis and ad.coords and ad.coords.OPPOSITE[axis] and #cells >= 2 then
                        if ad.coords.neighbor(cells[#cells], axis, ad.grid) == ext.hex
                            or ad.coords.neighbor(cells[1], ad.coords.OPPOSITE[axis], ad.grid) == ext.hex then
                            owner = guid
                            break
                        end
                    end
                end
                if owner then
                    local span = ad.spans[owner]
                    local cells = span.cells or { span.a, span.b }
                    if ad.coords.neighbor(cells[#cells], span.side, ad.grid) == ext.hex then
                        cells[#cells + 1] = ext.hex
                    else
                        table.insert(cells, 1, ext.hex)
                    end
                    span.cells = cells
                    local unit = ad.ruleUnits and ad.ruleUnits[owner] or nil
                    if type(unit) == "table" then
                        local copy = {}
                        for i, hex in ipairs(cells) do copy[i] = hex end
                        unit.cells = copy
                        unit.deployed_hexes = #cells
                    end
                    ad.extensions[owner] = ad.extensions[owner] or { guids = {}, hexes = {} }
                    local slot = ad.extensions[owner]
                    slot.guids[#slot.guids + 1] = ext.guid
                    slot.hexes[#slot.hexes + 1] = ext.hex
                    extensionCount = extensionCount + 1
                else
                    extensionUnassigned = extensionUnassigned + 1
                end
            end
        end
        ad.bootScan = { ok = true, scanned = scanned, onBoard = onBoard, outside = #outside,
            unbound = unbound, rosterBound = byGuid ~= nil, spans = spanCount,
            extensions = extensionCount, extensionsUnassigned = extensionUnassigned }
        if next(markerAssets) ~= nil then
            ad.markerAssets = markerAssets
            ad.bootScan.markerAssets = markerAssets
        end
        return ad.bootScan
    end

    -- 由 OOB 单位定义 + 图包 guid->unitId 清单构造 rosterState。
    -- 一个单位可能有多枚棋子（regiment + 营 + 副本），按 guid 稳定排序依次占位；
    -- 单位没定义、或棋子比实例多时，把多出来的 guid 列进 skippedGuids，不猜。
    function api.buildRosterState(defs, byGuid)
        assert(type(api.roster) == "table" and type(api.roster.new) == "function",
            "roster module not bundled")
        assert(type(defs) == "table", "unit definitions required")
        local state = api.roster.new(defs)
        local groups = {}
        for guid, unitId in pairs(byGuid or {}) do
            local list = groups[unitId]
            if not list then
                list = {}
                groups[unitId] = list
            end
            list[#list + 1] = guid
        end
        local bound, skipped = 0, {}
        for unitId, guids in pairs(groups) do
            table.sort(guids)
            local unit = state.units[unitId]
            local slots = {}
            if unit then
                if unit.regiment then slots[#slots + 1] = unit.regiment.id end
                for _, copy in ipairs(unit.copies or {}) do slots[#slots + 1] = copy.id end
                for _, bn in ipairs(unit.battalions or {}) do slots[#slots + 1] = bn.id end
            end
            for i, guid in ipairs(guids) do
                local slotId = slots[i]
                local res = slotId and api.roster.bind(state, guid, slotId) or nil
                if type(res) == "table" and res.ok then
                    bound = bound + 1
                else
                    skipped[#skipped + 1] = guid
                end
            end
        end
        state.boundCount = bound
        state.skippedCount = #skipped
        state.skippedGuids = skipped
        return state
    end

    -- 图包注入侧把装配数据放在 LAB.bootConfig（rosterState/ruleUnits/panelOpts），
    -- 没配置就什么都不做，不猜任何单位数据。
    -- 静态 OOB 属性 × 图包 guid 清单 × 扫盘位置 -> 面板的单位状态表。
    -- 只写有依据的字段：没有定义或不在盘上的 guid 进 skipped，朝向/阵型等盘面状态
    -- 不在这里凭空给默认值。
    function api.buildRuleUnits(defs, byGuid, positions)
        local ad = api.adapterInstance
        local pos = positions or (ad and ad.positions) or {}
        local state = ad and ad.rosterState
        local byId = {}
        for _, def in ipairs(defs or {}) do
            if type(def) == "table" and def.id then byId[def.id] = def end
        end
        -- rosterState.byGuid 存的是 instance id（如 "mos-RU-xxx/copy-1"），
        -- 要从实例上取回 OOB 的 unitId，不能直接拿去和 def.id 比。
        local function unitIdOf(value)
            if type(value) ~= "string" then return nil end
            local inst = state and state.instances and state.instances[value]
            if inst and inst.unitId then return inst.unitId end
            return value:match("^([^/]+)")
        end
        local units = {}
        local skipped, reasons = 0, { noUnit = 0, noDef = 0, noPosition = 0 }
        -- 初始面状态从物件自身读（TTS 双面棋子 state 2 = 背面），读不到就不设，
        -- 不拿"默认正面"顶替。
        local rt = ad and ad.runtime
        -- TTS 的 LuaObject 访问不存在的字段会直接抛错，不是返回 nil，
-- 所以任何属性探测都要包 pcall。
        local function methodOf(obj, name)
            local ok, fn = pcall(function() return obj[name] end)
            if ok and type(fn) == "function" then return fn end
            return nil
        end
        -- 翻面在 TTS 里是绕轴物理翻转，物件没有 getState；用旋转角判断正反面
        -- （翻过去之后 x 轴会接近 180°）。
        local function flippedOf(guid)
            if not (rt and type(rt.getObject) == "function") then return nil end
            local okObj, obj = pcall(rt.getObject, guid)
            if not okObj or not obj then return nil end
            local fn = methodOf(obj, "getRotation")
            if not fn then return nil end
            local okRot, rot = pcall(fn)
            if not okRot or type(rot) ~= "table" then return nil end
            local x = tonumber(rot.x) or 0
            local z = tonumber(rot.z) or 0
            -- 旋转角要归一化到 [-180,180] 再判：359.9° 是 -0.1°，也就是正面，
            -- 直接拿 |x|>90 会把"几乎没转"的正面判成背面。
            local function tilted(v)
                local n = v % 360
                if n > 180 then n = n - 360 end
                return math.abs(n) > 90
            end
            return tilted(x) or tilted(z)
        end
        local printedGuns
        for guid, value in pairs(byGuid or {}) do
            local unitId = unitIdOf(value)
            local def = unitId and byId[unitId] or nil
            local hex = pos[guid]
            if unitId and def and hex then
                -- 规则层的兵种键是英文；表里只有中文 kind，一一对应地翻过来。
                -- "特殊"没有对应规则兵种，留空——不拿别的兵种顶替。
                local ARM = { ["步兵"] = "infantry", ["骑兵"] = "cavalry", ["炮兵"] = "artillery", ["将领"] = "leader", ["弹药车"] = "caisson" }
                local styles = api.titleBindings and api.titleBindings.assaultStyles
                local entry = styles and styles[def.nationality]
                local printedMove = def.printed_movement or def.printed_mp or def.mp
                local moveValue = tonumber(printedMove)
                local isCavalry = def.kind == "骑兵"
                local isArtillery = def.kind == "炮兵"
                local isCaisson = def.kind == "弹药车" or def.arm == "caisson"
                -- 5.3.3／5.3.8：骑兵开局就绪且未翻冲锋标记；备战度、疲劳与冲锋标记都是
                -- 通用盘面状态，不需要逐枚单位数据绑定，也不因单位表缺列而阻断。
                local readiness = def.readiness
                if readiness == nil and isCavalry then readiness = "ready" end
                local chargeFlipped = def.charge_flipped
                if chargeFlipped == nil and isCavalry then chargeFlipped = false end
                -- 19.14.1：无专规例外时按印制移动力判重骑兵（≤12）或轻骑兵（≥13）；
                -- 专规例外可直接在 def.cavalry_class 给出并覆盖这里。
                local cavalryClass = def.cavalry_class
                if cavalryClass == nil and isCavalry and moveValue then
                    if moveValue <= 12 then cavalryClass = "heavy"
                    elseif moveValue >= 13 then cavalryClass = "light" end
                end
                -- 18.14.1：口径按 5.1.6 取印面右上角最大射程（printedGuns 注入后落 caliber）；
                -- 步骑分类用于 AAW 补给半径（18.14.1 步炮 3 格／骑炮 5 格），
                -- 现有印刷移动力分布 5/6 为步炮、8/10 为骑炮，显式字段可覆盖。
                local caliber = def.caliber
                if caliber ~= nil then caliber = tostring(caliber) end
                local mounted = def.mounted
                if mounted == nil and isArtillery then
                    if moveValue then
                        mounted = moveValue >= 8
                    elseif type(def.name) == "string" then
                        if def.name:find("骑炮", 1, true) then mounted = true
                        elseif def.name:find("步炮", 1, true) then mounted = false end
                    end
                end
                -- 18.14.1／18.14.2：弹药不逐枚预录为待核数据；开局按规则给满弹药
                -- （法帝国近卫军 16 发、其余 12 发），每次非机会射击由流程扣 1 发。
                local ammo = def.ammo
                if ammo == nil then ammo = def.initial_ammo end
                local guardAmmo = def.side == "FR" and (
                    def.old_guard == true or def.old_guard == "1" or def.old_guard == 1
                    or (type(def.name) == "string" and def.name:find("近卫军", 1, true) ~= nil))
                if ammo == nil and (isArtillery or isCaisson) then
                    ammo = guardAmmo and 16 or 12
                end
                local function flag(name)
                    local value = def[name]
                    if value == nil then return false end
                    return value
                end
                units[guid] = {
                    guid = guid,
                    -- 规则层的单位号就是 OOB 的 unitId；移动通道按 unit.id 判单位身份。
                    id = unitId,
                    unitId = unitId,
                    side = def.side,
                    kind = def.kind,
                    arm = ARM[def.kind],
                    -- 点数即印刷兵力，两张表里同一个意思。
                    points = def.strength,
                    strength = def.strength,
                    fire = def.fire,
                    melee = def.melee,
                    morale = def.morale,
                    range = def.range,
                    mp = def.mp,
                    hex = hex,
                    flipped = flippedOf(guid),
                    -- 规则字段全部由图包 bootConfig.unitDefs 带来（unit_rules.csv
                    -- 从 OOB 与核对过的射击效果表派生）；缺什么就留 nil，让规则层
                    -- 显式报缺，不在这里凭空给默认值。
                    echelon = def.echelon,
                    nationality = def.nationality,
                    old_guard = def.old_guard,
                    base = def.base,
                    printed_fire = def.printed_fire,
                    printed_melee = def.printed_melee or def.melee,
                    printed_movement = printedMove,
                    assault_style = def.assault_style or (entry and entry[def.fire_group]),
                    fire_group = def.fire_group,
                    fire_class = def.fire_class,
                    state = def.state,
                    in_assault = flag("in_assault"),
                    assault_target = flag("assault_target"),
                    first_fire_used = flag("first_fire_used"),
                    charge_active = flag("charge_active"),
                    charge_contact = flag("charge_contact"),
                    charge_targeted = flag("charge_targeted"),
                    readiness = readiness,
                    charge_flipped = chargeFlipped,
                    cavalry_class = cavalryClass,
                    caliber = caliber,
                    mounted = mounted,
                    ammo = ammo,
                }
                if units[guid].arm=="artillery" and api.title_fire_tables and api.title_fire_tables.printedGuns then
                    printedGuns=printedGuns or api.title_fire_tables.printedGuns(api)
                    local gun=printedGuns[unitId]
                    if gun and gun.side==def.side then
                        for _,field in ipairs({"printed_fire_short","printed_fire_medium","printed_fire_long","max_range"}) do
                            units[guid][field]=gun[field]
                        end
                    end
                end
                local builtUnit=units[guid]
                if builtUnit.arm=="artillery" then
                    -- 5.1.6：印面右上角最大射程就是 AAW 口径，不另设逐枚待核字段。
                    if builtUnit.caliber==nil and type(builtUnit.max_range)=="number" then
                        builtUnit.caliber=tostring(builtUnit.max_range)
                    end
                    if builtUnit.mounted==nil and moveValue then mounted=moveValue>=8; builtUnit.mounted=mounted end
                    if builtUnit.ammo==nil then builtUnit.ammo=ammo end
                elseif builtUnit.arm=="caisson" then
                    if builtUnit.ammo==nil then builtUnit.ammo=ammo end
                end
            else
                skipped = skipped + 1
                if not unitId then reasons.noUnit = reasons.noUnit + 1
                elseif not def then reasons.noDef = reasons.noDef + 1
                else reasons.noPosition = reasons.noPosition + 1 end
            end
        end
        local count = 0
        for _ in pairs(units) do count = count + 1 end
        return units, {
            count = count,
            skipped = skipped,
            skippedNoUnit = reasons.noUnit,
            skippedNoDef = reasons.noDef,
            skippedNoPosition = reasons.noPosition,
        }
    end

    function api.autoBootIfConfigured()
        local cfg = api.bootConfig
        if type(cfg) ~= "table" then
            return nil
        end
        local scan = api.bootBoard(cfg)
        if not scan or not scan.ok then
            return scan
        end
        -- 面板要有单位状态才谈得上写回：静态属性来自注入的 defs，
        -- hex 来自刚扫出来的盘面位置。
        local rosterState = api.adapterInstance and api.adapterInstance.rosterState
        local byGuid = rosterState and rosterState.byGuid or nil
        local units, summary = api.buildRuleUnits(cfg.unitDefs, byGuid)
        scan.ruleUnits = summary
        if cfg.panel ~= false and api.panelRuntime == nil then
            local panelOpts = {}
            for k, v in pairs(cfg.panelOpts or {}) do panelOpts[k] = v end
            if panelOpts.units == nil then panelOpts.units = units end
            local ok, res = pcall(api.createPanelRuntime, panelOpts)
            scan.panel = ok and "ready" or tostring(res)
            -- 起好面板就先把阶段条贴出来：玩家一进图就知道现在第几回合、该点哪里开局。
            if ok and api.panelRuntime then
                local shown = api.panelRuntime:showPhase()
                if shown and shown.ok then
                    scan.phase = shown.noop and tostring(shown.reason or "noop") or "shown"
                else
                    scan.phase = shown and tostring(shown.reason) or "failed"
                end
            end
        else
            scan.panel = api.panelRuntime ~= nil and "existing" or "skipped"
        end
        -- 地图索引（packed → cells/bySide/index）在 TTS 的 MoonSharp 下首次构建很慢，
        -- 放在加载装配时一次性做完并记时；之后拾起算子走 reachable 就直接命中，
        -- 不会在拖动瞬间卡整桌。纯预热，失败不影响装配结果（调用处仍会懒建/报错）。
        if api.title_map and api.packedMap then
            local t0 = os.clock()
            local ok, res = pcall(api.ensureTitleMap, "raw")
            scan.mapMs = math.floor((os.clock() - t0) * 1000 + 0.5)
            if not ok then
                scan.mapError = tostring(res)
            end
        end
        return scan
    end

    -- 新增真实 TTS 面板装配（Issue #30）：注入 session/panel/runtime，
    -- 并自动复用当前 adapterInstance 与 rosterState。
    -- 18.5.1 将领事实（title 层数据）：面板用它核对炮兵将领的炮兵加成值。
    api.leaderFacts = api.title_leader_facts
    function api.setLeaderFacts(facts)
        assert(type(facts) == "table", "leader facts table required")
        api.leaderFacts = facts
    end

    function api.createPanelRuntime(opts)
        opts = opts or {}
        assert(type(api.assembly) == "table" and type(api.assembly.new) == "function",
            "panel assembly module not bundled")
        local merged = {}
        for k, v in pairs(opts) do
            merged[k] = v
        end
        if merged.leaderFacts == nil then
            merged.leaderFacts = api.leaderFacts
        end
        merged.session = merged.session or api.session
        merged.panel = merged.panel or api.panel
        if merged.adapterInstance == nil then
            merged.adapterInstance = api.adapterInstance
        end
        if merged.roster == nil then
            merged.roster = api.roster
        end
        if merged.rosterState == nil and api.adapterInstance then
            merged.rosterState = api.adapterInstance.rosterState
        end
        if merged.markerAssets == nil and api.adapterInstance then
            merged.markerAssets = api.adapterInstance.markerAssets
        end
        -- 回合流程（通规 7.0–7.6）：调用方可以自带 turnState（存档/剧本初设），
        -- 否则按 bootConfig.turn 建一份；两个都没给就不启用闸门，行为与以前一致。
        if merged.turnFlow == nil then
            merged.turnFlow = api.turnFlow
        end
        merged.movementAllowance = merged.movementAllowance or (api.formation and api.formation.movementAllowance)
        -- 抽取杯（5.3.11 / 8.9）：只做"抽到哪张签、这张签期间允许什么动作"，
        -- 与回合流程一起用；缺件时退回纯阶段闸门。
        if merged.chitFlow == nil then
            merged.chitFlow = api.chitFlow
        end
        -- 胜利点数台账（专规 7.0–7.2）：vpLedger 是通用折算模块，victory 是作品层的
        -- 剧本胜利条件表（作品层 rules/victory.lua，经 manifest 的 title_victory 打包）。
        if merged.vpLedger == nil then
            merged.vpLedger = api.vpLedger
        end
        if merged.victory == nil then
            merged.victory = api.title_victory
        end
        -- 军士气等级（通规 20.3）：moralePanel 只管盘面统计与轨表对接，查表走 core 的
        -- moraleLevel；两样都在才出现阶段条上的「军士气（20.3）」。
        if merged.moralePanel == nil then
            merged.moralePanel = api.moralePanel
        end
        if merged.moraleTracks == nil then
            merged.moraleTracks = api.moraleTracks
        end
        -- 军士气标记联动：把等级报告接到盘面 CORPS 标记（随损失自动移到当前等级框）。
        if merged.moraleMarkers == nil then
            merged.moraleMarkers = api.moraleMarkers
        end
        -- 盘面姿态（阵型/朝向）：由 tts/posture.lua 从算子朝向、翻面与同格标记推出。
        if merged.posture == nil then
            merged.posture = api.posture
        end
        if merged.turnModule == nil then
            merged.turnModule = api.command
        end
        if merged.turnState == nil then
            local boot = api.bootConfig and api.bootConfig.turn
            if type(boot) == "table" then
                local made, err = api.turnFlow.new(api.command, boot)
                if made then
                    merged.turnState = made
                else
                    api.turnBootError = err
                end
            end
        end
        -- 面板与 adapter 必须共用同一份单位表：移动/消灭这类收据校验走的是
        -- sharedRuleUnits 分支，若 adapter.ruleUnits 是 nil，面板会退回"注册模式"，
        -- 于是所有带 position_moves 的移动都会被拒成 "validated rule move required"。
        if merged.adapterInstance and type(merged.adapterInstance.ruleUnits) ~= "table" then
            merged.adapterInstance.ruleUnits = {}
        end
        local runtime = api.assembly.new(merged)
        api.panelRuntime = runtime
        -- 前次退出遗留的射击节指定屏（会话态）：重建面板时一并关掉，免得残留点击脚本。
        if api.fireBoardRuntime then
            pcall(api.closeFireBoard)
        end
        -- adapter 通过 createAdapter 注入的 phaseGate 回调转到这里：判定口径只有一套
        -- （tts/turn_flow.lua），盘面与面板不会各说各话。
        runtime.phaseGate = function(kind)
            return runtime:_phaseGate(kind)
        end
        -- 盘面缺阵型时由面板问玩家：adapter 拾起后要能直接弹这块面板。
        if runtime.adapter and runtime.adapter.panel == nil then
            runtime.adapter.panel = runtime
        end
        if runtime.sharedRuleUnits and runtime.adapter and api.reactionFlow then
            runtime.adapter.ruleReactionReceipt=function(step,plan) return api.reactionFlow.receipt(runtime,step,plan) end
            runtime.adapter.consumeRuleReaction=function(ids) api.reactionFlow.consume(runtime,ids) end
            runtime.movementPrompt=api.reactionFlow.movementPrompt
            runtime.halveRemaining=api.formation and api.formation.halveRemaining
            runtime.reactionDispatch=function(cmd, player)
                return api.reactionFlow.movementChoice(api,runtime,cmd,player)
            end
        end
        -- 射击节（15.5）实机入口：面板上的"射击节/掷骰/结算"按钮转到这里。
        runtime.assaultUI=api.assaultPanel
        runtime.assaultApi=api
        runtime.fireBoardDispatch = function(cmd, arg, playerColor, input)
            return api.firePhaseDispatch(cmd, arg, playerColor, input)
        end
        if api.pendingPanelLoad ~= nil then
            local saved = api.pendingPanelLoad
            api.pendingPanelLoad = nil
            local ok, loaded = pcall(runtime.onLoad, runtime, saved)
            runtime.bootLoad = ok and loaded or { ok = false, reason = tostring(loaded) }
        end
        return runtime
    end

    function api.installPanel(opts)
        return api.createPanelRuntime(opts)
    end

    function api.presentAssaultDeclaration(player,spec)
        return api.assaultFlow.declare(api,api.panelRuntime,player,spec)
    end
    function api.assaultStatus(assaultId)
        return api.assaultFlow.status(api,api.panelRuntime,assaultId)
    end
    function api.presentAssaultReserveCommit(player,spec)
        return api.assaultFlow.presentReserveCommit(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultReserveDecline(player,spec)
        return api.assaultFlow.presentReserveDecline(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultCheck(player,spec)
        return api.assaultFlow.presentCheck(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultFireRoll(player,spec)
        return api.assaultFlow.presentFireRoll(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultFireExchange(player,spec)
        return api.assaultFlow.presentExchange(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMelee(player,spec)
        return api.assaultFlow.presentMelee(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultResult(player,spec)
        return api.assaultFlow.presentResult(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultAdvance(player,spec)
        return api.assaultFlow.presentAdvance(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultGroupPlan(player,spec)
        return api.assaultFlow.presentGroupPlan(api,api.panelRuntime,player,spec)
    end

    function api.presentAssaultMultiCheck(player,spec)
        return api.assaultFlow.presentMultiCheck(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiFireRoll(player,spec)
        return api.assaultFlow.presentMultiFireRoll(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiExchange(player,spec)
        return api.assaultFlow.presentMultiExchange(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiMelee(player,spec)
        return api.assaultFlow.presentMultiMelee(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiBlank(player,spec)
        return api.assaultFlow.presentMultiBlank(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultGroupResults(player,spec)
        return api.assaultFlow.presentGroupResults(api,api.panelRuntime,player,spec)
    end

    function api.presentAssaultMultiRetreat(player,spec)
        return api.assaultFlow.presentMultiRetreat(api,api.panelRuntime,player,spec)
    end

    function api.presentAssaultMultiAdvance(player,spec)
        return api.assaultFlow.presentMultiAdvance(api,api.panelRuntime,player,spec)
    end

    function api.presentAssaultCleanup(player,spec)
        return api.assaultFlow.presentCleanup(api,api.panelRuntime,player,spec)
    end

    function api.presentLeaveZoneMorale(player,spec)
        return api.reactionFlow.presentMorale(api.morale,api.panelRuntime,player,spec)
    end
    function api.presentOpportunityDecline(player)
        return api.reactionFlow.presentDecline(api.panelRuntime,player)
    end
    function api.presentOpportunityFire(player,spec)
        return api.reactionFlow.presentFire(api,api.panelRuntime,player,spec)
    end
    function api.presentOpportunityMorale(player,spec)
        return api.reactionFlow.presentCasualtyMorale(api.morale,api.panelRuntime,player,spec)
    end

    function api.presentElimination(player,guid)
        return api.eliminationFlow.present(api.panelRuntime,player,guid)
    end

    function api.presentGrandCavalryCharge(player,spec)
        return api.cavalryFlow.declareGrandCharge(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryReaction(player,spec)
        return api.cavalryFlow.presentGrandReaction(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeSquareReaction(player,spec)
        return api.cavalryFlow.presentGrandChargeSquareReaction(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeSquareFormation(player,spec)
        return api.cavalryFlow.presentGrandSquareFormation(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeReformedSquare(player,spec)
        return api.cavalryFlow.presentGrandReformedSquare(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeSquareRout(player,spec)
        return api.cavalryFlow.presentGrandSquareRout(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeSquareMorale(player,spec)
        return api.cavalryFlow.presentGrandChargeSquareMorale(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeStep(player,spec)
        return api.cavalryFlow.presentGrandChargeStep(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeResist(player,spec)
        return api.cavalryFlow.presentGrandChargeResist(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeDefensiveFire(player,spec)
        return api.cavalryFlow.presentGrandChargeDefensiveFire(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeMelee(player,spec)
        return api.cavalryFlow.presentGrandChargeMelee(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeOutcome(player,spec)
        return api.cavalryFlow.presentGrandChargeOutcome(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeBounceMorale(player,spec)
        return api.cavalryFlow.presentGrandChargeBounceMorale(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeBounceRout(player,spec)
        return api.cavalryFlow.presentGrandChargeBounceRout(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeAdvance(player,spec)
        return api.cavalryFlow.presentGrandChargeAdvance(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargePursuit(player,spec)
        return api.cavalryFlow.presentGrandChargePursuit(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeRegroup(player,spec)
        return api.cavalryFlow.presentGrandChargeRegroup(api,api.panelRuntime,player,spec)
    end
    function api.presentGrandCavalryChargeFinish(player,spec)
        return api.cavalryFlow.presentGrandChargeFinish(api,api.panelRuntime,player,spec)
    end
    function api.grandCavalryChargeStatus(chargeId)
        return api.cavalryFlow.grandChargeStatus(api,api.panelRuntime,chargeId)
    end
    function api.presentFireReorganization(player,spec)
        return api.fireFlow.presentFireReorganization(api,api.panelRuntime,player,spec)
    end
    function api.fireReorganizationStatus(turn)
        return api.fireFlow.fireReorganizationStatus(api.panelRuntime,turn)
    end
    function api.presentFireReorgMorale(player,spec)
        return api.fireFlow.presentFireReorgMorale(api,api.panelRuntime,player,spec)
    end
    function api.presentFireReorgRout(player,spec)
        return api.fireFlow.presentFireReorgRout(api,api.panelRuntime,player,spec)
    end
    function api.presentFireReorgExtinguish(player,spec)
        return api.fireFlow.presentFireReorgExtinguish(api,api.panelRuntime,player,spec)
    end
    function api.presentEmptyFireExtinguish(player,spec)
        return api.fireFlow.presentEmptyFireExtinguish(api,api.panelRuntime,player,spec)
    end
    function api.presentHowitzerOccupiedResult(player,spec)
        return api.fireFlow.presentHowitzerOccupiedResult(api,api.panelRuntime,player,spec)
    end
    function api.presentHowitzerOccupiedMorale(player,spec)
        return api.fireFlow.presentHowitzerOccupiedMorale(api,api.panelRuntime,player,spec)
    end
    function api.presentHowitzerOccupiedRout(player,spec)
        return api.fireFlow.presentHowitzerOccupiedRout(api,api.panelRuntime,player,spec)
    end
    function api.howitzerOccupiedStatus(planId)
        return api.fireFlow.howitzerOccupiedStatus(api.panelRuntime,planId)
    end
    function api.presentHowitzerEmptyResult(player,spec)
        return api.fireFlow.presentHowitzerEmptyResult(api,api.panelRuntime,player,spec)
    end
    function api.presentHowitzerPlan(player,spec)
        return api.fireFlow.presentHowitzerPlan(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryCharge(player,spec)
        return api.cavalryFlow.declareCharge(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryChargeMove(player,spec)
        return api.cavalryFlow.presentChargeMove(api,api.panelRuntime,player,spec)
    end
    function api.cavalryChargeStatus(chargeId)
        return api.cavalryFlow.chargeStatus(api,api.panelRuntime,chargeId)
    end
    function api.presentCavalryResist(player,spec)
        return api.cavalryFlow.presentResist(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryDefensiveFire(player,spec)
        return api.cavalryFlow.presentDefensiveFire(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryMelee(player,spec)
        return api.cavalryFlow.presentMelee(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryBounceMove(player,spec)
        return api.cavalryFlow.presentBounceMove(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryBounceMorale(player,spec)
        return api.cavalryFlow.presentBounceMorale(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryBounceRout(player,spec)
        return api.cavalryFlow.presentBounceRout(api,api.panelRuntime,player,spec)
    end

    function api.presentCavalryOutcome(player,spec)
        return api.cavalryFlow.presentOutcome(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryAdvance(player,spec)
        return api.cavalryFlow.presentAdvance(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryRecall(player,spec)
        return api.cavalryFlow.presentRecall(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryPursuit(player,spec)
        return api.cavalryFlow.presentPursuit(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryRegroup(player,spec)
        return api.cavalryFlow.presentRegroup(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryFinish(player,spec)
        return api.cavalryFlow.presentFinish(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryComplete(player,spec)
        return api.cavalryFlow.presentComplete(api.cavalry,api.panelRuntime,player,spec)
    end
    function api.presentCavalryReaction(player,spec)
        return api.cavalryFlow.presentReactionDecision(api,api.panelRuntime,player,spec)
    end

    -- 炮兵签 / 射击环节：两方各自指定，双方确认后同时结算（8.9「视为同时」+ 15.5）。
    function api.openFireBoard(opts)
        opts = type(opts) == "table" and opts or {}
        local merged = {
            ui = api.ui,
            mode = opts.mode or "phase",
            labels = opts.labels,
            order = opts.order,
            validator = opts.validator,
            onSettle = opts.onSettle,
        }
        local board = api.fireBoard.new(merged)
        api.fireBoardRuntime = board
        board:render()
        return { ok = true, board = board }
    end
    function api.closeFireBoard()
        local board = api.fireBoardRuntime
        api.fireBoardRuntime = nil
        api.firePicks = nil
        if board then
            board:hide()
        end
        return { ok = true }
    end
    -- 桌面点选：先点己方单位（记为射手），再点敌方堆叠即完成一次指定。
    function api.designateByPick(playerColor, guid, hexOf, isFriendly)
        local board = api.fireBoardRuntime
        if not board then
            return { ok = false, reason = "fire_board_not_open" }
        end
        local side = api.panelRuntime and api.panelRuntime:resolvePlayerSide(playerColor) or nil
        if not side then
            return { ok = false, reason = "unknown player color " .. tostring(playerColor) }
        end
        return board:objectPicked(side, guid, hexOf, isFriendly)
    end

    -- 双方确认后落地：快照 → 玩家层声明 → beginTitleFirePhase（同时结算由后者负责）。
    -- opts: {id, finish_side, opts, coordination, inject, map, seenTargets, stack_evidence}
    function api.settleFireBoard(opts)
        opts = type(opts) == "table" and opts or {}
        local board = api.fireBoardRuntime
        if not board then
            return { ok = false, reason = "fire_board_not_open" }
        end
        local adapter = api.adapterInstance
        if not adapter or type(adapter.positions) ~= "table" then
            return { ok = false, reason = "adapter_missing" }
        end
        local settled = board:settle()
        if not settled.ok then
            return settled
        end
        local adjacent
        adjacent = function(a, b)
            if not a or not b then
                return false
            end
            if adapter.coords and type(adapter.coords.adjacent) == "function" then
                return adapter.coords.adjacent(a, b, adapter.grid) == true
            end
            return false
        end
        local ctx = {
            id = opts.id,
            finish_side = opts.finish_side,
            mode = opts.mode or board.mode,
            opts = opts.opts,
            coordination = opts.coordination,
            inject = opts.inject,
            map = opts.map,
            seenTargets = opts.seenTargets,
            resolveShooter = function(guid)
                local hex = adapter.positions[guid]
                if not hex then
                    return nil
                end
                local st = api.panelRuntime and api.panelRuntime:unitState(guid) or nil
                return { hex = hex, side = st and st.side or nil }
            end,
            resolveTarget = function(hex)
                local stack = adapter:stackAt(hex)
                if not stack or stack.count == 0 then
                    return nil
                end
                local entry = { guid = stack.guids[1] }
                if stack.count > 1 then
                    entry.stack = stack.guids
                    local evidence = opts.stack_evidence and opts.stack_evidence[hex] or nil
                    if type(evidence) == "string" and evidence ~= "" then
                        entry.stack_order_reviewed = true
                        entry.stack_evidence = evidence
                    end
                end
                return entry
            end,
            adjacent = adjacent,
            adjacentEnemy = function(hex, side)
                for guid, otherHex in pairs(adapter.positions) do
                    if otherHex ~= hex and adjacent(hex, otherHex) then
                        local st = api.panelRuntime and api.panelRuntime:unitState(guid) or nil
                        if st and st.side and side and st.side ~= side then
                            return true
                        end
                    end
                end
                return false
            end,
        }
        local converted = api.fireBoard.toPhaseSpec(settled.payload, ctx)
        if not converted.ok then
            return converted
        end
        local begun = api.beginTitleFirePhase(converted.spec)
        if type(begun) == "table" then
            begun.spec = converted.spec
            -- 15.5.1 的"若有可能"归玩家判定：射程、射击弧、LOS 都是玩家按盘面自判的
            -- 内容（通规如此，shooting.lua 亦写明不替玩家判 LOS）。面板不注入
            -- ctx.adjacentShootable，即不替玩家下这个结论。
            begun.adjacent_rule = "player_judged"
        end
        return begun
    end

    -- 射击节（15.5）实机入口：面板按钮/桌面点选都走 api.fireBoardDispatch。
    -- fire_board 自己的 xml 面板在 TTS 里会和常驻面板抢同一份 UI.setXml（整份替换），
    -- 所以这里只把它当状态机用，界面由 assembly 按 api.fireBoardSummary() 画进常驻面板。
    api.ui = api.ui or {
        setXml = function() return { ok = true, noop = true } end,
        show = function() return { ok = true, noop = true } end,
        hide = function() return { ok = true, noop = true } end,
    }

    function api.fireBoardSummary()
        local board = api.fireBoardRuntime
        if not board then return { open = false } end
        local out = { open = true, mode = board.mode, message = board.message,
            settled = board.settled == true, order = {}, sides = {} }
        for _, side in ipairs(board.order or {}) do
            local bucket = (board.sides and board.sides[side]) or {}
            local shots = {}
            for _, s in ipairs(bucket.shots or {}) do
                shots[#shots + 1] = { shooter = s.shooter, target = s.target }
            end
            out.order[#out.order + 1] = side
            out.sides[side] = { confirmed = bucket.confirmed == true, shots = shots }
        end
        if type(board.pending) == "table" then
            out.pending = { side = board.pending.side, shooter = board.pending.shooter }
        end
        return out
    end

    -- 桌面点选算子（物件脚本转投 "fbp|<guid>"）：先点己方算子再点敌方堆叠即完成一次指定。
    function api.fireBoardPick(playerColor, guid)
        local board = api.fireBoardRuntime
        local panel = api.panelRuntime
        if not board then return { ok = false, reason = "fire_board_not_open" } end
        if not panel then return { ok = false, reason = "panel_missing" } end
        local side = panel:resolvePlayerSide(playerColor, {})
        if side == nil then return { ok = false, reason = "unknown_player_color" } end
        local adapter = api.adapterInstance
        local hex = adapter and adapter.positions and adapter.positions[guid]
        if not hex then return { ok = false, reason = "unit_off_board" } end
        local st = panel:unitState(guid)
        local friendly = st ~= nil and st.side == side
        local res = board:objectPicked(side, guid, hex, friendly)
        if type(panel.showPhase) == "function" then pcall(panel.showPhase, panel) end
        return res
    end

    api.fireBoardDispatch = nil
    -- 输入框里的双骰点数：51 / 5,1（每颗 1–6）。只给射击节面板的士气检定用。
    local function parseDiceInput(input)
        local raw = tostring(input or ""):gsub("%s+", "")
        local tens, ones
        if raw:match("^%d%d$") then
            tens, ones = tonumber(raw:sub(1, 1)), tonumber(raw:sub(2, 2))
        elseif raw:match("^%d,%d$") then
            tens, ones = tonumber(raw:sub(1, 1)), tonumber(raw:sub(3, 3))
        end
        if not tens or not ones or tens < 1 or tens > 6 or ones < 1 or ones > 6 then
            return nil
        end
        return tens * 10 + ones
    end
    function api.firePhaseDispatch(cmd, arg, playerColor, input)
        local panel = api.panelRuntime
        local adapter = api.adapterInstance
        if cmd == "board_open" or cmd == "board_restore" then
            if api.fireBoardRuntime then
                api.closeFireBoard()
            end
            local board = api.fireBoard.new({
                ui = api.ui,
                mode = "phase",
                labels = { FR = "法军", RU = "俄军" },
                order = { "FR", "RU" },
            })
            if cmd == "board_restore" then
                if type(arg) ~= "table" or type(arg.sides) ~= "table" or arg.settled then
                    return {ok=false, reason="invalid_fire_board"}
                end
                for _, side in ipairs(board.order) do
                    local b = arg.sides[side]
                    if not b or type(b.shots) ~= "table" then return {ok=false, reason="invalid_fire_side"} end
                    for _, shot in ipairs(b.shots) do
                        local unit = panel.units[shot.shooter]
                        if not unit or unit.side ~= side or not board:designate(side,shot.shooter,shot.target).ok then
                            return {ok=false, reason="invalid_fire_shot"}
                        end
                    end
                    if b.confirmed then board:confirm(side) end
                end
                if arg.pending then
                    local selected = board:selectShooter(arg.pending.side, arg.pending.shooter)
                    if not selected.ok then return selected end
                end
                board.message = arg.message
            end
            api.fireBoardRuntime = board
            api.firePicks = {}
            return { ok = true }
        end
        if cmd == "board_close" then
            api.closeFireBoard()
            return { ok = true }
        end
        if cmd == "board_summary" then
            return api.fireBoardSummary()
        end
        if cmd == "board_click" then
            local board = api.fireBoardRuntime
            if not board then return { ok = false, reason = "fire_board_not_open" } end
            local value = tostring(arg or "")
            local side = value:match("^fire|confirm:(%u%u)$") or value:match("^fire|clear:(%u%u)$")
            if side and panel then
                local mapped = panel:resolvePlayerSide(playerColor, {})
                if mapped ~= side then
                    return { ok = false, reason = "wrong_side_player" }
                end
            end
            local res = board:onClick(playerColor, value)
            return res or { ok = false, reason = "fire_board_unknown_action" }
        end
        if cmd == "board_settle" then
            local board = api.fireBoardRuntime
            if not board then return { ok = false, reason = "fire_board_not_open" } end
            if not panel or not adapter or type(adapter.positions) ~= "table" then
                return { ok = false, reason = "adapter_missing" }
            end
            local map = api.ensureTitleMap and api.ensureTitleMap("raw") or nil
            if not map or type(map.terrain) ~= "function" then
                return { ok = false, reason = "title_map_missing" }
            end
            if next(api.firePicks or {}) then return {ok=false, reason="请先放下射击算子"} end
            local settled = board:settle()
            if not settled.ok then return settled end
            local function resetBoard()
                board.settled = false
                board.message = nil
            end
            local payload = settled.payload
            local function adjacent(a, b)
                return adapter.coords and type(adapter.coords.adjacent) == "function"
                    and adapter.coords.adjacent(a, b, adapter.grid) == true
            end
            local history = panel.fireHistory or {}
            local phaseId = nil
            for n = 1, 9999 do
                local candidate = "fire-live-" .. n
                if not history[candidate]
                    and not (panel.fireBatch and panel.fireBatch.id == candidate) then
                    phaseId = candidate
                    break
                end
            end
            if not phaseId then resetBoard(); return { ok = false, reason = "fire_phase_id_exhausted" } end
            local finishSide = panel:resolvePlayerSide(playerColor, {})
            if finishSide ~= "FR" and finishSide ~= "RU" then
                finishSide = (payload.order and payload.order[1]) or "FR"
            end
            local ctx = {
                id = phaseId,
                finish_side = finishSide,
                mode = "phase",
                resolveShooter = function(guid)
                    local hex = adapter.positions[guid]
                    if not hex then return nil end
                    local st = panel:unitState(guid)
                    return { hex = hex, side = st and st.side or nil }
                end,
                resolveTarget = function(hex)
                    local stack = adapter:stackAt(hex)
                    if not stack or stack.count == 0 then return nil end
                    local entry = { guid = stack.guids[1] }
                    if stack.count > 1 then
                        entry.stack = stack.guids
                        entry.stack_order_reviewed = true
                        entry.stack_evidence = "盘面堆叠自上而下：" .. table.concat(stack.guids, ",")
                    end
                    return entry
                end,
                adjacent = adjacent,
            }
            local converted = api.fireBoard.toPhaseSpec(payload, ctx)
            if not converted.ok then resetBoard(); return converted end
            local spec = converted.spec
            local directions = { "E", "SE", "SW", "W", "NW", "NE" }
            local function neighborDirection(fromHex, toHex)
                if not fromHex or not toHex or not adapter.coords then return nil end
                for _, dir in ipairs(directions) do
                    if adapter.coords.neighbor(fromHex, dir, adapter.grid) == toHex then return dir end
                end
                return nil
            end
            -- 朝向/阵型是盘面状态：初始摆盘后还没读过姿态时先读一次（12.4/12.6），
            -- 否则 unitState 里没有 facing，正面射界永远判不过。
            local function unitWithPosture(guid)
                local st = panel:unitState(guid)
                if type(st) == "table" and (st.facing == nil or st.formation == nil)
                    and type(panel.readPosture) == "function" then
                    pcall(panel.readPosture, panel, guid)
                    st = panel:unitState(guid)
                end
                return st
            end
            -- 射手：朝向差（front/flank/rear，15.5.1 只许正面）+ 射击弧 {front}；
            -- 炮兵按自带弹药声明补给来源（现地默认，改弹药车供给不在本入口范围）。
            for _, shooter in ipairs(spec.shooters) do
                local st = unitWithPosture(shooter.guid)
                local hex = adapter.positions[shooter.guid]
                if not st or not hex then resetBoard(); return { ok = false, reason = "shooter_state_missing", shooter = shooter.guid } end
                local dir = neighborDirection(hex, shooter.target_hex)
                local rel = dir and api.move.edgeRelation(st.facing, dir) or nil
                if rel ~= "front" then
                    resetBoard()
                    return { ok = false, reason = "shooter_outside_front_arc", shooter = shooter.guid }
                end
                shooter.facing = rel
                shooter.direction = rel
                shooter.arc = { "front" }
                if (st.arm or st.kind) == "artillery" then
                    shooter.supply = { source = "inherent", context_reviewed = true, evidence = "炮连自带弹药" }
                end
            end
            -- 目标：地形名 + 受击面（目标朝向对着射手来向，正面/侧翼/后方）。
            for _, target in ipairs(spec.targets) do
                local st = unitWithPosture(target.guid)
                if not st then resetBoard(); return { ok = false, reason = "target_state_missing", target = target.guid } end
                local terrain = map.terrain(st.hex)
                if type(terrain) ~= "table" or type(terrain.terrain) ~= "string" then
                    resetBoard(); return { ok = false, reason = "target_terrain_missing", target = target.guid }
                end
                target.terrain = terrain.terrain
                local facingRel = nil
                for _, shooter in ipairs(spec.shooters) do
                    if shooter.target_hex == st.hex then
                        local fromHex = adapter.positions[shooter.guid]
                        local dir = neighborDirection(st.hex, fromHex)
                        facingRel = dir and api.move.edgeRelation(st.facing, dir) or nil
                        break
                    end
                end
                if facingRel == nil then
                    resetBoard(); return { ok = false, reason = "target_facing_unverified", target = target.guid }
                end
                target.facing = facingRel
                local arm = st.arm or st.kind
                if target.stack == nil and arm == "artillery" then
                    target.counter_battery_reviewed = true
                    target.counter_battery_evidence = "单个架设炮兵（18.6 反击炮表）"
                end
            end
            local begun = api.beginTitleFirePhase(spec)
            if not (type(begun) == "table" and begun.ok) then
                resetBoard()
                return begun
            end
            api.closeFireBoard()
            begun.board_closed = true
            return begun
        end
        if cmd == "roll" then
            local guid = tostring(arg or "")
            local batch = panel and panel.fireBatch or nil
            if not batch or batch.stage ~= "open" then return { ok = false, reason = "no_open_fire_phase" } end
            local declaration = batch.declared and batch.declared[guid] or nil
            if type(declaration) ~= "table" then return { ok = false, reason = "shot_not_declared" } end
            local raw = tostring(input or ""):gsub("%s+", "")
            local tens, ones = nil, nil
            if raw:match("^%d%d$") then
                tens, ones = tonumber(raw:sub(1, 1)), tonumber(raw:sub(2, 2))
            elseif raw:match("^%d%,%d$") then
                tens, ones = tonumber(raw:sub(1, 1)), tonumber(raw:sub(3, 3))
            end
            if not tens or not ones then
                return { ok = false, reason = "dice_input_invalid", hint = "输入框填双骰结果（如 51 或 5,1）" }
            end
            local res = api.fireFlow.attack(api.shooting, panel, playerColor,
                { id = guid, guid = guid, target_hex = declaration.target_hex, dice = tens * 10 + ones }, api.artillery)
            if type(res) == "table" then res.dice = tens * 10 + ones end
            return res
        end
        if cmd == "present" then
            return api.presentFirePhase()
        end
        if cmd == "morale" then
            local eventId = tostring(arg or "")
            local batch = panel and panel.fireBatch or nil
            if not batch or batch.stage ~= "applied" then
                return { ok = false, reason = "fire_losses_not_applied" }
            end
            if eventId == "" then
                return { ok = false, reason = "morale_event_missing" }
            end
            local dice = parseDiceInput(input)
            if not dice then
                return { ok = false, reason = "dice_input_invalid", hint = "输入框填双骰结果（如 51 或 5,1）" }
            end
            -- 面板按钮表示玩家已核对除伤亡与当前混乱/PGD 外的其他修正为零；
            -- 有额外修正时仍走 LAB.presentFireMorale 手工提交。
            return api.presentFireMorale(playerColor, {
                event_id = eventId,
                dice = dice,
                context_reviewed = true,
                evidence = "射击节面板：玩家核对无额外修正",
                modifiers = {},
            })
        end
        if cmd == "eliminate" then
            local guid = tostring(arg or "")
            local batch = panel and panel.fireBatch or nil
            if not batch or batch.stage ~= "applied" then
                return { ok = false, reason = "fire_losses_not_applied" }
            end
            if guid == "" then
                return { ok = false, reason = "elimination_guid_missing" }
            end
            -- 收尾屏按钮：实体算子须已被玩家拖到盘外（presentElimination 自己再校验一次）。
            return api.presentElimination(playerColor, guid)
        end
        if cmd == "caisson_retire" then
            local guid = tostring(arg or "")
            local batch = panel and panel.fireBatch or nil
            if not batch or batch.stage ~= "applied" then
                return { ok = false, reason = "fire_losses_not_applied" }
            end
            if guid == "" then
                return { ok = false, reason = "caisson_guid_missing" }
            end
            -- 收尾屏按钮：完整耗尽的弹药车已被玩家拖到本方炮连栏（盘外）。
            return api.presentCaissonRetirement(playerColor, {
                guid = guid,
                battery_box_verified = true,
                evidence = "射击节面板：完整耗尽弹药车退至炮连栏（18.14.1）",
            })
        end
        if cmd == "displace" or cmd == "displace_to" then
            -- 收尾屏的战后位移（20.1.1 整堆士气部分通过/部分失败 → 11.1.5 / 13.2.4 位移一格）：
            -- 影响区域按盘面自动算（与本层拾起移动同一口径 api.boardZones），方向多选时由
            -- 上层给 displace_to 指定目的格（第 4 个参数 input）；撞上 11.1.5.1 机会反应时
            -- 自动提出拟位移，交防守方在收尾屏放弃（displace_decline）或自行机会射击。
            if not panel or not adapter or type(adapter.positions) ~= "table" then
                return { ok = false, reason = "adapter_missing" }
            end
            local batch = panel.fireBatch
            if type(batch) ~= "table" or batch.stage ~= "applied" then
                return { ok = false, reason = "fire_losses_not_applied" }
            end
            local raw = tostring(arg or "")
            local eventId, guid = raw:match("^(.*)|([^|]+)$")
            if not eventId or eventId == "" or not guid or guid == "" then
                return { ok = false, reason = "displacement_target_invalid" }
            end
            local map = api.ensureTitleMap and api.ensureTitleMap("raw") or nil
            if not map or type(map.terrain) ~= "function" then
                return { ok = false, reason = "title_map_missing" }
            end
            local st = panel:unitState(guid)
            if type(st) ~= "table" then
                return { ok = false, reason = "displacement_unit_missing" }
            end
            local rawZones = api.boardZones(adapter, st.side, map)
            -- 只留盘面上有位置的对象（fireFlow.displace 的 zones 要与盘面占用逐一核对）。
            local onBoard = {}
            for otherGuid in pairs(adapter.positions) do onBoard[otherGuid] = true end
            local zones = {}
            for _, zone in ipairs(rawZones) do
                if onBoard[zone.guid] then zones[#zones + 1] = zone end
            end
            -- 影响区域源按 guid 排序：拟位移提案要求前后两次提交的 zones 完全一致，
            -- 而 pairs 的遍历顺序在读档重建表之后不保证不变。
            table.sort(zones, function(a, b)
                local ga, gb = tostring(a.guid), tostring(b.guid)
                if ga ~= gb then return ga < gb end
                return tostring(a.hex) < tostring(b.hex)
            end)
            local to = nil
            if cmd == "displace_to" then
                to = tostring(input or "")
                if to == "" then
                    return { ok = false, reason = "displacement_destination_missing" }
                end
            end
            -- 已提出拟位移（等防守方对机会反应表态）时，目的地一律沿提案登记值原样重交，
            -- 否则 fireFlow.displace 的请求一致性校验会判 displacement_proposal_conflict。
            local proposal = nil
            for _, rec in pairs(panel.ruleReceipts or {}) do
                if rec.kind == "fire_displacement_proposal" and rec.fire_batch_id == batch.id
                    and rec.event_id == eventId and rec.guid == guid then
                    proposal = rec
                end
            end
            if proposal and type(proposal.request) == "table" then
                to = proposal.request.to
            end
            local spec = {
                event_id = eventId, guid = guid, to = to, map = map, zones = zones,
                context_reviewed = true, charge_zone_clear = true,
                evidence = "射击节面板：20.1.1 整堆士气部分通过/部分失败，按 11.1.5 / 13.2.4 位移一格",
            }
            local res = api.presentFireDisplacement(playerColor, spec)
            -- 第一次撞上影响区域（11.1.5.1）：按规则提出拟位移等防守方决定（10.1.3）。
            if type(res) == "table" and not res.ok
                and res.reason == "displacement_opportunity_resolution_pending"
                and not proposal and type(res.detail) == "table" and res.detail.status == "ok"
                and (res.detail.opportunity_fire or res.detail.opportunity_reactions) then
                spec.propose_opportunity = true
                res = api.presentFireDisplacement(playerColor, spec)
            end
            return res
        end
        if cmd == "displace_decline" then
            if not panel then return { ok = false, reason = "panel_missing" } end
            local raw = tostring(arg or "")
            local eventId, guid = raw:match("^(.*)|([^|]+)$")
            if not eventId or eventId == "" or not guid or guid == "" then
                return { ok = false, reason = "displacement_target_invalid" }
            end
            -- 收尾屏按钮：只有拟位移的对方玩家可以放弃这次机会反应（10.1.3）。
            return api.presentFireDisplacementDecline(playerColor, {
                event_id = eventId, guid = guid, decline = true,
                evidence = "射击节面板：防守方明确放弃本次位移触发的机会反应（11.1.5.1 / 10.1.3）",
            })
        end
        if cmd == "cancel" then
            return api.cancelFirePhase()
        end
        return { ok = false, reason = "unknown_fire_command" }
    end

    -- 机会射击／火力战的几何可射击性：射程与射界自动判，LOS 归玩家。
    -- 模块本身挂在 api.reactionReach（reach/eligible/highlight/clear），这里只做取面板的包装。
    function api.fireReachFor(guid, hex)
        local panel = api.panelRuntime
        if not panel then
            return { ok = false, reason = "panel_missing" }
        end
        return api.reactionReach.reach(api, panel, guid, hex)
    end
    function api.fireEligible(sources, hex)
        local panel = api.panelRuntime
        if not panel then
            return { can = {}, cannot = {} }
        end
        return api.reactionReach.eligible(api, panel, sources, hex)
    end
    -- 高亮出能打的炮；玩家看着盘面点炮即可，不必自己算射程射界。
    function api.highlightShooters(guids, color)
        local panel = api.panelRuntime
        if not panel then
            return { ok = false, reason = "panel_missing", marked = {} }
        end
        return api.reactionReach.highlight(panel, guids, color)
    end
    function api.clearShooters(guids)
        local panel = api.panelRuntime
        if not panel then
            return { ok = false, reason = "panel_missing", cleared = {} }
        end
        return api.reactionReach.clear(panel, guids)
    end

    -- 机会射击窗口：算出现下真能打的那几门炮并高亮，给每门炮挂一个"机会射击"
    -- 右键项。玩家点（右键）哪门炮，就等于指定哪门炮射击；不点就是不打算射击。
    function api.armReactionPick()
        local panel = api.panelRuntime
        if not panel then
            return { ok = false, reason = "panel_missing" }
        end
        local step, plan = api.reactionFlow.pendingWindow(panel)
        if not step or type(plan) ~= "table" then
            return { ok = false, reason = "reaction_window_missing" }
        end
        local sources = {}
        local opportunity = plan.opportunity or {}
        for _, event in ipairs(opportunity.events or {}) do
            for _, source in ipairs(event.fire_sources or {}) do
                sources[#sources + 1] = source
            end
        end
        if #sources == 0 then
            for _, source in ipairs(opportunity.fire_sources or {}) do
                sources[#sources + 1] = source
            end
        end
        local eligible = api.reactionReach.eligible(api, panel, sources, step.from)
        -- 15.5.2/presentFire 需要每门炮声明"目标相对它的受击面"，这里按目标单位
        -- 的朝向与目标→射手的反方向算好，省得玩家自己填。
        local mover = panel:unitState(step.guid)
        local function targetFacing(guid)
            local shooterHex = panel.adapter.positions[guid]
            local moverHex = mover and panel.adapter.positions[step.guid]
            if not shooterHex or not moverHex or not mover or not mover.facing then
                return nil
            end
            local coords = panel.adapter.coords
            for _, direction in ipairs({ "E", "SE", "SW", "W", "NW", "NE" }) do
                if coords.neighbor(moverHex, direction, panel.adapter.grid) == shooterHex then
                    return api.move.edgeRelation(mover.facing, direction)
                end
            end
            return nil
        end
        for _, entry in ipairs(eligible.can) do
            entry.target_facing = targetFacing(entry.guid)
        end
        local guids = {}
        for _, entry in ipairs(eligible.can) do
            guids[#guids + 1] = entry.guid
        end
        api.highlightShooters(guids)
        api.reactionPickState = {
            target = step.from, side = step.side, can = eligible.can, cannot = eligible.cannot,
            picks = {}, highlighted = guids,
        }
        local runtime = panel.adapter and panel.adapter.runtime
        for _, guid in ipairs(guids) do
            local obj = runtime and type(runtime.getObject) == "function" and runtime.getObject(guid) or nil
            if obj and type(obj.addContextMenu) == "function" then
                pcall(obj.addContextMenu, obj, "机会射击", function(player_color)
                    api.reactionPick(guid, player_color)
                end)
            end
        end
        -- 左键点炮：给这几门炮装物件脚本，点一下即转投 labPanelClick。
        local clicks = api.reactionReach.attachClick(panel, guids)
        api.reactionPickState.clickScripts = clicks.attached
        api.reactionPickState.clickOriginals = clicks.originals
        -- 面板上挂操作条：点亮了几门炮、点了几门、确认或取消。
        panel.reactionControls = {
            text = table.concat({ "机会射击：点亮的炮点一下即指定（已点 ", tostring(#api.reactionPickState.picks),
                " / ", tostring(#guids), "）；点完按确认开火，一门不点就是放弃" }),
            buttons = {
                { value = "pick|arm", label = "重新点亮可射击的炮" },
                { value = "pick|fire", label = "确认开火" },
                { value = "pick|cancel", label = "放弃本次机会射击" },
            },
        }
        if type(panel.renderCurrent) == "function" then
            pcall(panel.renderCurrent, panel)
        end
        return { ok = true, target = step.from, can = eligible.can, cannot = eligible.cannot, highlighted = guids }
    end

    -- 玩家点了某门炮：记入本次机会射击的射手清单。
    function api.reactionPick(guid, player)
        local panel = api.panelRuntime
        local state = api.reactionPickState
        if not state then
            return { ok = false, reason = "reaction_pick_not_armed" }
        end
        local st = panel and panel:unitState(guid)
        if not st then
            return { ok = false, reason = "unit_missing" }
        end
        local allowed = false
        for _, entry in ipairs(state.can) do
            if entry.guid == guid then
                allowed = true
            end
        end
        if not allowed then
            return { ok = false, reason = "shooter_not_eligible" }
        end
        if panel:resolvePlayerSide(player, {}) ~= st.side then
            return { ok = false, reason = "wrong_side_player" }
        end
        for index, pick in ipairs(state.picks) do
            if pick.guid == guid then
                return { ok = true, shots = state.picks, already = true }
            end
        end
        state.picks[#state.picks + 1] = {
            guid = guid, side = st.side, player = player, target = state.target,
            arm = st.arm or st.kind,
        }
        return { ok = true, shots = state.picks }
    end

    -- 面板"确认开火"：把点过的炮交给 presentFire；一门没点就是放弃本次机会射击。
    function api.submitReactionPick(player)
        local panel = api.panelRuntime
        if not panel then
            return { ok = false, reason = "panel_missing" }
        end
        local state = api.reactionPickState
        if not state then
            return { ok = false, reason = "reaction_pick_not_armed" }
        end
        local closed = api.closeReactionPick()
        if not closed.ok then
            return closed
        end
        if #closed.shots == 0 then
            return api.reactionFlow.presentDecline(panel, player)
        end
        local shooters = {}
        for _, shot in ipairs(closed.shots) do
            local facing = nil
            for _, entry in ipairs(state.can) do
                if entry.guid == shot.guid then
                    facing = entry.target_facing
                end
            end
            shooters[#shooters + 1] = { guid = shot.guid, target_facing = facing }
        end
        local evidence = {}
        for _, shot in ipairs(closed.shots) do
            evidence[#evidence + 1] = tostring(shot.guid)
        end
        return api.reactionFlow.presentFire(api, panel, player, {
            shooters = shooters,
            context_reviewed = true,
            evidence = "fire-pick:" .. table.concat(evidence, ","),
            additional_dice_shift = 0,
            decline_others = true,
        })
    end

    -- 反悔：撤掉已点的炮，并把高亮收回去。
    function api.reactionUnpick(guid)
        local state = api.reactionPickState
        if not state then
            return { ok = false, reason = "reaction_pick_not_armed" }
        end
        for index, pick in ipairs(state.picks) do
            if pick.guid == guid then
                table.remove(state.picks, index)
                return { ok = true, shots = state.picks }
            end
        end
        return { ok = false, reason = "shooter_not_picked" }
    end

    -- 收尾：清高亮并交回本次点选结果，交给 presentFire 的 shooters。
    function api.closeReactionPick()
        local panel = api.panelRuntime
        local state = api.reactionPickState
        if not state then
            return { ok = false, reason = "reaction_pick_not_armed" }
        end
        api.clearShooters(state.highlighted)
        if type(state.clickOriginals) == "table" then
            api.reactionReach.detachClick(panel, state.clickOriginals)
        end
        if panel then
            panel.reactionControls = nil
            if type(panel.renderCurrent) == "function" then
                pcall(panel.renderCurrent, panel)
            end
        end
        api.reactionPickState = nil
        return { ok = true, shots = state.picks, target = state.target, side = state.side }
    end

    function api.beginTitleFirePhase(spec)
        local prepared=api.title_fire_tables.recipeWithArtillery(api,api.panelRuntime,spec)
        if not prepared.ok then return prepared end
        return api.beginFirePhase(prepared.spec)
    end
    function api.beginFirePhase(spec)
        return api.fireFlow.begin(api.shooting,api.panelRuntime,spec)
    end
    function api.resolveFireAttack(player,shot)
        return api.fireFlow.attack(api.shooting,api.panelRuntime,player,shot,api.artillery,api.artilleryChain)
    end
    function api.resolveRicochetAttack(player,shot)
        return api.fireFlow.ricochet(api,api.panelRuntime,player,shot)
    end
    function api.presentFirePhase()
        return api.fireFlow.present(api.shooting,api.panelRuntime)
    end
    function api.presentFireMorale(player,request)
        return api.fireFlow.presentMorale(api.morale,api.panelRuntime,player,request,api.stacking)
    end
    function api.presentFireDisplacementDecline(player,spec)
        return api.fireFlow.declineDisplacement(api,api.panelRuntime,player,spec)
    end
    function api.presentFireDisplacement(player,spec)
        return api.fireFlow.displace(api,api.panelRuntime,player,spec)
    end
    function api.presentCaissonRetirement(player,spec)
        return api.fireFlow.retireCaisson(api.panelRuntime,player,spec)
    end
    function api.presentCaissonResupply(player,spec)
        return api.fireFlow.resupplyCaisson(api,api.panelRuntime,player,spec)
    end
    function api.presentCaissonReturn(player,spec)
        return api.fireFlow.returnCaisson(api,api.panelRuntime,player,spec)
    end
    function api.cancelFirePhase()
        return api.fireFlow.cancel(api.panelRuntime)
    end

    return api
end
