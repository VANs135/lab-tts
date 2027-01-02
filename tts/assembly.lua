-- 真实 TTS 面板装配（Issue #30）：把 panel.lua 产出的 XML 与回调接到 TTS UI，
-- 将结算结果回写到算子/标记/弹药，并提供存读档与撤销。
-- TTS 全局对象全部通过 opts.runtime 注入；默认 runtime 只做薄封装，不读写存档文件。
local M = {}

M.PANEL_ID = "labPanel"
M.CALLBACK = "labPanelClick"
M.SAVE_VERSION = 1
M.FORMAT = "lab-panel-runtime"
M.DEFAULT_PALETTE = { "Blue", "Red", "Green", "Orange", "Purple", "Yellow" }
M.DEFAULT_FACING_ANGLES = {
    N = 0, NE = 45, E = 90, SE = 135, S = 180, SW = 225, W = 270, NW = 315,
    front = 0, flank = 90, rear = 180,
}
M.TTS_COLORS = {
    white = "#FFFFFF",
    black = "#111111",
    blue = "#2A6FDB",
    red = "#D94B4B",
    green = "#3FA34D",
    yellow = "#E0B83F",
    orange = "#E07A2F",
    purple = "#8E5BB5",
    pink = "#D96BA0",
    brown = "#8A5A3B",
    grey = "#888888",
    gray = "#888888",
}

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

local function finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- 脚本代掷（15.5）用 math.random(1,6) 掷双骰。TTS 的 Lua 不保证给随机数生成器自动播种，
-- 不显式播种的话读档后骰序会一直重复（每次加载都是同一串点数）。模块每次加载（读档也会
-- 重新执行脚本）用宿主时间和运行时钟播一次种。TTS 不保证支持表地址的进制转换。
local function seedDiceRandom()
    local function milliseconds(read)
        local ok, value = pcall(read)
        if ok and type(value) == "number" then return math.floor(value * 1000) end
    end
    local now = milliseconds(function() return os.time() end)
    local clock = milliseconds(function() return os.clock() end)
    if not now and not clock then return end
    local seed = ((now or 0) + (clock or 0) * 131) % 2147483646 + 1
    pcall(math.randomseed, seed)
end
seedDiceRandom()

-- 键按字符串形式升序：和旧实现（table.sort + 比较器里 tostring）结果完全一致。
-- 两次实测（TTS 里 1MB 存档）显示，比较器里现算 tostring 的插入排序在
-- 上千键的表（rosterState.byGuid 1237 键）上是 O(n²)，占了 encode 的大半时间，
-- 所以这里先一次性把键名转成字符串，再用下标数组排序，最后还原成键。
local function sortedKeys(t)
    local keys, n = {}, 0
    for k in pairs(t) do
        n = n + 1
        keys[n] = k
    end
    if n < 2 then
        return keys, n
    end
    local strs, idx = {}, {}
    for i = 1, n do
        strs[i] = tostring(keys[i])
        idx[i] = i
    end
    table.sort(idx, function(a, b)
        local sa, sb = strs[a], strs[b]
        if sa == sb then
            return a < b
        end
        return sa < sb
    end)
    local out = {}
    for i = 1, n do
        out[i] = keys[idx[i]]
    end
    return out, n
end

local JSON_ESCAPES = {
    ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r",
    ["\t"] = "\\t", ["\b"] = "\\b", ["\f"] = "\\f",
}

-- 存档里的短字符串高度重复（兵种、方、阵型、脚本名、状态键），而 TTS 的
-- string.find 每次调用有 ~20µs 的固定开销，逐值检测成了 encode 的主要成本。
-- 这里缓存"已确认无需转义"的短串结果，容量到顶就整体丢弃，避免无界增长。
local STRING_CACHE_LIMIT = 8192
local stringCache, stringCacheN = {}, 0

local function jsonString(value)
    local cached = stringCache[value]
    if cached then
        return cached
    end
    local out
    -- 绝大多数存档字符串不含需要转义的字符，先 find 一遍比 gsub 快得多。
    if not string.find(value, '[%c"\\]') then
        out = '"' .. value .. '"'
    else
        local escaped = string.gsub(value, '[%c"\\]', function(ch)
            local known = JSON_ESCAPES[ch]
            if known then
                return known
            end
            return string.format("\\u%04x", string.byte(ch))
        end)
        out = '"' .. escaped .. '"'
    end
    local n = #value
    if n > 0 and n <= 48 then
        if stringCacheN >= STRING_CACHE_LIMIT then
            stringCache, stringCacheN = {}, 0
        end
        stringCache[value] = out
        stringCacheN = stringCacheN + 1
    end
    return out
end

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
        return jsonString(value)
    elseif t == "table" then
        -- 一遍扫完：既判定是否数组，又收集键，省掉第二遍 pairs。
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
        local keys, keyCount = sortedKeys(value)
        local parts = {}
        for i = 1, keyCount do
            local k = keys[i]
            parts[i] = jsonString(tostring(k)) .. ":" .. jsonEncode(value[k])
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("cannot encode " .. t)
end

local JSON_DECODE_UNESCAPES = {
    ['"'] = '"', ["\\"] = "\\", ["/"] = "/",
    b = "\b", f = "\f", n = "\n", r = "\r", t = "\t",
}

local function jsonDecode(text)
    if type(text) ~= "string" then
        error("json text required")
    end
    local pos = 1
    local length = #text
    local byte, sub = string.byte, string.sub
    local function err(msg)
        error("json: " .. msg .. " at " .. tostring(pos), 0)
    end
    -- JSON 的空白只有 0x20/0x09/0x0A/0x0D，都比 33 小，直接比字节比建子串再匹配快很多。
    local function skip()
        while pos <= length and byte(text, pos) <= 32 do
            pos = pos + 1
        end
    end
    local parseValue
    -- 字符串逐字节扫描：TTS 的 string.find 每次调用都有接近毫秒级的固定开销
    -- （实测 200KB 文本逐次 find 要 23 秒，而同样工作逐字节 byte 只要 0.5 秒），
    -- 所以这里不用 find 定位引号，命中后一次 sub 取出整段原文。
    local function parseString()
        if byte(text, pos) ~= 34 then
            err("string expected")
        end
        pos = pos + 1
        local start = pos
        local out, n = nil, 0
        while true do
            local b = 0
            while pos <= length do
                b = byte(text, pos)
                if b == 34 or b == 92 then
                    break
                end
                pos = pos + 1
            end
            if pos > length then
                err("unterminated string")
            end
            if b == 34 then
                local tail = sub(text, start, pos - 1)
                pos = pos + 1
                if not out then
                    return tail
                end
                n = n + 1
                out[n] = tail
                return table.concat(out)
            end
            -- b == 92：反斜杠转义
            n = n + 1
            out = out or {}
            out[n] = sub(text, start, pos - 1)
            local esc = sub(text, pos + 1, pos + 1)
            if esc == "u" then
                local hex = sub(text, pos + 2, pos + 5)
                local code = #hex == 4 and tonumber(hex, 16) or nil
                if not code then
                    err("bad unicode escape")
                end
                n = n + 1
                if code < 0x80 then
                    out[n] = string.char(code)
                elseif code < 0x800 then
                    out[n] = string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40)
                else
                    out[n] = string.char(0xE0 + math.floor(code / 0x1000),
                        0x80 + math.floor((code % 0x1000) / 0x40), 0x80 + code % 0x40)
                end
                pos = pos + 6
            else
                local mapped = JSON_DECODE_UNESCAPES[esc]
                if not mapped then
                    err("bad escape")
                end
                n = n + 1
                out[n] = mapped
                pos = pos + 2
            end
            start = pos
        end
    end
    parseValue = function(depth)
        if depth > 64 then
            err("nesting too deep")
        end
        skip()
        local b = byte(text, pos)
        if b == 34 then
            return parseString()
        elseif b == 123 then
            pos = pos + 1
            local obj = {}
            skip()
            if byte(text, pos) == 125 then
                pos = pos + 1
                return obj
            end
            while true do
                skip()
                local key = parseString()
                skip()
                if byte(text, pos) ~= 58 then
                    err("colon expected")
                end
                pos = pos + 1
                obj[key] = parseValue(depth + 1)
                skip()
                local sep = byte(text, pos)
                if sep == 44 then
                    pos = pos + 1
                elseif sep == 125 then
                    pos = pos + 1
                    return obj
                else
                    err("object separator expected")
                end
            end
        elseif b == 91 then
            pos = pos + 1
            local arr, n = {}, 0
            skip()
            if byte(text, pos) == 93 then
                pos = pos + 1
                return arr
            end
            while true do
                n = n + 1
                arr[n] = parseValue(depth + 1)
                skip()
                local sep = byte(text, pos)
                if sep == 44 then
                    pos = pos + 1
                elseif sep == 93 then
                    pos = pos + 1
                    return arr
                else
                    err("array separator expected")
                end
            end
        elseif b == 116 then
            if sub(text, pos, pos + 3) == "true" then
                pos = pos + 4
                return true
            end
            err("value expected")
        elseif b == 102 then
            if sub(text, pos, pos + 4) == "false" then
                pos = pos + 5
                return false
            end
            err("value expected")
        elseif b == 110 then
            if sub(text, pos, pos + 3) == "null" then
                pos = pos + 4
                return nil
            end
            err("value expected")
        else
            local start = pos
            while pos <= length do
                local nb = byte(text, pos)
                if (nb >= 48 and nb <= 57) or nb == 45 or nb == 43 or nb == 46
                    or nb == 101 or nb == 69 then
                    pos = pos + 1
                else
                    break
                end
            end
            if pos == start then
                err("value expected")
            end
            local num = tonumber(sub(text, start, pos - 1))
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

-- 存档编解码的自测入口（tests/tts/save_json.lua）；运行时只有
-- encodeSave / _decodeSave 会走这两个函数。
M._json = { encode = jsonEncode, decode = jsonDecode }

-- Functions cannot be serialized; drop them instead of failing a save.
local function sanitize(value, seen)
    local t = type(value)
    if t == "function" or t == "userdata" or t == "thread" then
        return nil
    end
    if t ~= "table" then
        return value
    end
    seen = seen or {}
    if seen[value] then
        return nil
    end
    seen[value] = true
    local out = {}
    for k, v in pairs(value) do
        local clean = sanitize(v, seen)
        if clean ~= nil then
            if type(k) == "string" or type(k) == "number" then
                out[k] = clean
            end
        end
    end
    seen[value] = nil
    return out
end

local function normalizeOutcome(ok, value, alt)
    if not ok then
        return fail(tostring(value))
    end
    if value == nil then
        return { ok = true }
    end
    if value == true then
        return { ok = true }
    end
    if value == false then
        return fail(tostring(alt or "operation failed"))
    end
    if type(value) == "table" then
        if value.ok == nil then
            return { ok = true, detail = value }
        end
        if value.ok then
            return value
        end
        return fail(tostring(value.reason or value.error or alt or "operation failed"), value)
    end
    return { ok = true, detail = value }
end

local function callOutcome(fn, ...)
    local ok, value, alt = pcall(fn, ...)
    return normalizeOutcome(ok, value, alt)
end

local function defaultRuntime(opts)
    local runtime = {}
    local facingAngles = (opts and opts.facingAngles) or M.DEFAULT_FACING_ANGLES

    function runtime.getObject(guid)
        if type(_G.getObjectFromGUID) == "function" then
            return _G.getObjectFromGUID(guid)
        end
        return nil
    end

    -- 管理员判定（TTS 里 host 是坐在 Black 座位上的玩家）。拿不到 Player 表就按"不是管理员"，
    -- 免得面板以为谁都能改阶段。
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

    function runtime.setXml(xml)
        local ui = _G.UI
        if ui and type(ui.setXml) == "function" then
            local ok, err = pcall(ui.setXml, xml)
            if not ok then
                return fail(tostring(err))
            end
            return { ok = true }
        end
        return fail("UI.setXml unavailable")
    end

    -- 宿主 JSON 默认不启用：实测 TTS 的 JSON.encode/decode 只认它自己的序列化结构
    -- （普通表会抛 "cannot access field ... of userdata<LuaObject>"），而且万一它
    -- 编出来的不是标准 JSON，存档就会读不回来。要用就显式把 runtime.useHostJson 置 true。
    function runtime.encode(value)
        if not runtime.useHostJson or runtime.hostJsonBroken then return nil end
        local lib = _G.JSON
        if type(lib) == "table" and type(lib.encode) == "function" then
            local ok, res = pcall(lib.encode, value)
            if ok and type(res) == "string" and res ~= "" then
                return res
            end
            runtime.hostJsonBroken = true
        end
        return nil
    end

    function runtime.decode(text)
        if not runtime.useHostJson or runtime.hostJsonBroken then return nil end
        local lib = _G.JSON
        if type(lib) == "table" and type(lib.decode) == "function" then
            local ok, res = pcall(lib.decode, text)
            if ok and type(res) == "table" then
                return res
            end
            runtime.hostJsonBroken = true
        end
        return nil
    end

    function runtime.show(id)
        local ui = _G.UI
        if ui and type(ui.show) == "function" then
            local ok, err = pcall(ui.show, id)
            if not ok then
                return fail(tostring(err))
            end
            return { ok = true }
        end
        return fail("UI.show unavailable")
    end

    function runtime.hide(id)
        local ui = _G.UI
        if ui and type(ui.hide) == "function" then
            local ok, err = pcall(ui.hide, id)
            if not ok then
                return fail(tostring(err))
            end
            return { ok = true }
        end
        return { ok = true, noop = true }
    end

    function runtime.broadcast(text)
        if type(_G.broadcastToAll) == "function" then
            pcall(_G.broadcastToAll, text)
        end
    end

    function runtime.getInputValue(id)
        local ui = _G.UI
        if ui == nil then
            return nil
        end
        local key = id or "labInput"
        -- TTS 的 UI 是 userdata：老版有 getInputValue(id)，TTS 2.0 改叫 getValue /
        -- getAttribute(id,"value")，索引不存在的字段会直接抛错。三个按顺序试，
        -- 取到非空就返回；以前只认 getInputValue，实机上所有手录/补录输入都读空。
        local readers = {
            function() return ui.getInputValue(key) end,
            function() return ui.getValue(key) end,
            function() return ui.getAttribute(key, "value") end,
        }
        for _, read in ipairs(readers) do
            local ok, value = pcall(read)
            if ok then
                if type(value) == "string" and value ~= "" then
                    return value
                end
                if type(value) == "number" then
                    return tostring(value)
                end
            end
        end
        return nil
    end

    -- TTS 的 LuaObject 访问不存在的字段会直接抛错（不是返回 nil），
    -- 所以取方法一律走这里；调用时也不要再传 obj 当 self。
    local function methodOf(obj, name)
        if obj == nil then return nil end
        local ok, fn = pcall(function() return obj[name] end)
        if ok and type(fn) == "function" then return fn end
        return nil
    end

    local function setFields(obj, state)
        local wrote = false
        local keys = { "strength", "points", "formation", "facing", "flipped", "ammo", "present", "state", "first_fire_used", "remaining_mp", "readiness", "charge_flipped", "removed", "in_assault", "assault_target", "charge_active", "charge_contact", "charge_targeted", "ammo_status" }
        local setVar = methodOf(obj, "setVar")
        if setVar then
            for _, key in ipairs(keys) do
                if state[key] ~= nil then
                    local ok = pcall(setVar, "lab_" .. key, state[key])
                    if ok then wrote = true end
                end
            end
        end
        local setTable = methodOf(obj, "setTable")
        if setTable then
            local ok = pcall(setTable, "lab_state", deepcopy(state))
            if ok then
                wrote = true
            end
        end
        return wrote
    end

    function runtime.applyUnit(guid, afterState, beforeState, changes)
        local obj = runtime.getObject(guid)
        if not obj then
            return fail("object not found: " .. tostring(guid))
        end
        local flipWanted = changes and changes.flipped ~= nil and beforeState
            and beforeState.flipped ~= nil
            and changes.flipped ~= beforeState.flipped
        local faceWanted = changes and changes.facing ~= nil
        local angle = nil
        if faceWanted then
            if finite(changes.facing) then
                angle = changes.facing
            elseif facingAngles and facingAngles[changes.facing] ~= nil then
                angle = facingAngles[changes.facing]
            end
        end
        -- 翻面在 TTS 上是绕 x 轴的物理翻转，且是异步动画：flip() 之后立刻
        -- setRotation 会读到还没转完的旧角度，把刚翻过去的面又抹平。所以两件事
        -- 同时要时只发一次 setRotation，x 直接取目标面（背面 180°、正面 0°）。
        if flipWanted and faceWanted and angle ~= nil then
            local setRotation = methodOf(obj, "setRotation")
            if not setRotation then
                return fail("rotation unavailable on object: " .. tostring(guid))
            end
            local tilt = afterState and afterState.flipped and 180 or 0
            local ok, err = pcall(setRotation, { x = tilt, y = angle, z = 0 })
            if not ok then
                return fail("rotation failed: " .. tostring(err))
            end
        else
            if flipWanted then
                -- obj.flip() 自己带 self，pcall 里不能再传 obj。
                local flip = methodOf(obj, "flip")
                if not flip then
                    return fail("flip unavailable on object: " .. tostring(guid))
                end
                local ok, err = pcall(flip)
                if not ok then
                    return fail("flip failed: " .. tostring(err))
                end
            end
            if faceWanted and angle ~= nil then
                local setRotation = methodOf(obj, "setRotation")
                if not setRotation then
                    return fail("rotation unavailable on object: " .. tostring(guid))
                end
                -- 保留当前 x 轴：翻过面的算子 x 接近 180°，重设朝向不能把它抹平。
                local tilt = 0
                local getRotation = methodOf(obj, "getRotation")
                if getRotation then
                    local okRot, rot = pcall(getRotation)
                    if okRot and type(rot) == "table" and tonumber(rot.x) then
                        tilt = rot.x
                    end
                end
                local ok, err = pcall(setRotation, { x = tilt, y = angle, z = 0 })
                if not ok then
                    return fail("rotation failed: " .. tostring(err))
                end
            end
        end
        local wrote = setFields(obj, afterState or {})
        if not wrote then
            return fail("object has no writable state: " .. tostring(guid))
        end
        return { ok = true }
    end

    -- 被动产生的单位状态标记（disorder / pgd）在图包里是无限袋里的贴片：
    -- 取一枚出来摆到该单位所在的格，状态消掉时再收回去。玩家自己拖的标记
    -- 不走这条路（record 里没有 asset）。
    -- TTS 的 setPosition 只认 {x,y,z} 三轴齐全的表，缺 y 会报
    -- "Error converting Table to Vector"，这里统一补一次再下发。
    local function vec3(p, defaultY)
        if type(p) ~= "table" then
            return nil
        end
        local x = p.x
        local y = p.y
        local z = p.z
        if type(x) ~= "number" or type(z) ~= "number" then
            return nil
        end
        if type(y) ~= "number" then
            y = defaultY or 1.5
        end
        return { x = x, y = y, z = z }
    end

    function runtime.spawnMarker(asset, position, rotation)
        local bagGuid = runtime.markerAssets and runtime.markerAssets[asset]
        if not bagGuid then
            return fail("marker asset not registered: " .. tostring(asset))
        end
        local bag = runtime.getObject(bagGuid)
        if not bag then
            return fail("marker asset object not found: " .. tostring(bagGuid))
        end
        local take = methodOf(bag, "takeObject")
        if not take then
            return fail("marker asset cannot be taken: " .. tostring(bagGuid))
        end
        local pos = vec3(position, 1.5)
        -- Infinite 袋的 takeObject 在无 callback 时直接返回物件；取到之后
        -- 用 setPosition 摆到目标格（位置表必须带 y）。
        local ok, obj = pcall(take, { position = pos, rotation = rotation })
        if not ok or obj == nil then
            return fail("marker take failed: " .. tostring(ok and "nil" or obj))
        end
        local guid = nil
        local okG, g = pcall(function() return obj.guid end)
        if okG then guid = g end
        if not guid then
            return fail("spawned marker has no guid")
        end
        local setPosition = methodOf(obj, "setPosition")
        if setPosition and pos then
            local placed, err = pcall(setPosition, pos)
            if not placed then
                return fail("marker position failed: " .. tostring(err))
            end
        end
        local setRotation = methodOf(obj, "setRotation")
        if setRotation and rotation then
            pcall(setRotation, rotation)
        end
        return { ok = true, guid = guid }
    end

    function runtime.releaseMarker(guid)
        local obj = guid and runtime.getObject(guid) or nil
        if not obj then
            return { ok = true, alreadyAbsent = true }
        end
        local destroy = methodOf(obj, "destroy")
        if not destroy then
            return fail("marker object cannot be released: " .. tostring(guid))
        end
        local ok, err = pcall(destroy)
        if not ok then
            return fail("marker release failed: " .. tostring(err))
        end
        return { ok = true }
    end

    function runtime.addMarker(record)
        if record and record.asset then
            local existing = record.guid and runtime.getObject(record.guid) or nil
            if existing then
                -- 同一枚贴片被状态复活时（例如上一轮撤掉后又掉档），要把物件挪回
                -- 目标格，不能只在逻辑里标 present。
                local setPosition = methodOf(existing, "setPosition")
                local pos = vec3(record.position, 1.5)
                if setPosition and pos then
                    local placed, err = pcall(setPosition, pos)
                    if not placed then
                        return fail("marker position failed: " .. tostring(err))
                    end
                end
                local setRotation = methodOf(existing, "setRotation")
                if setRotation and record.rotation then
                    pcall(setRotation, record.rotation)
                end
                return { ok = true, guid = record.guid, reused = true }
            end
            local spawned = runtime.spawnMarker(record.asset, record.position, record.rotation)
            if not spawned.ok then
                return spawned
            end
            return { ok = true, guid = spawned.guid, spawned = true }
        end
        local guid = record and record.guid
        local obj = guid and runtime.getObject(guid) or nil
        if not obj then
            return fail("marker object not found: " .. tostring(guid))
        end
        if not setFields(obj, record or {}) then
            return fail("marker object has no writable state: " .. tostring(guid))
        end
        return { ok = true }
    end

    function runtime.removeMarker(record)
        local guid = record and record.guid
        if record and record.asset then
            return runtime.releaseMarker(guid)
        end
        local obj = guid and runtime.getObject(guid) or nil
        if not obj then
            return { ok = true, alreadyAbsent = true }
        end
        local destroy = methodOf(obj, "destroy")
        if record and record.destroy == true and destroy then
            local ok, err = pcall(destroy)
            if not ok then
                return fail("marker destroy failed: " .. tostring(err))
            end
            return { ok = true }
        end
        local setVar = methodOf(obj, "setVar")
        if setVar then
            pcall(setVar, "lab_present", false)
            return { ok = true }
        end
        return fail("marker object cannot be removed: " .. tostring(guid))
    end

    return runtime
end
-- 测试用：默认 runtime 的 UI 读取（getInputValue/getValue 兼容）要能被直接验。
M._defaultRuntime = defaultRuntime

-- Helpers -----------------------------------------------------------------

local function normalizeColor(color)
    if type(color) ~= "string" or color == "" then
        return color
    end
    if color:sub(1, 1) == "#" then
        return color
    end
    return M.TTS_COLORS[color:lower()] or color
end

local function normalizeEvent(playerColor, value, buttonId)
    if type(playerColor) == "table" then
        local event = playerColor
        return {
            player_color = event.player_color or event.color or event.playerColor,
            value = event.value,
            button_id = event.button_id or event.buttonId or event.id,
            side = event.side,
            answer = event.answer,
            reason = event.reason,
            name = event.name or M.CALLBACK,
        }
    end
    return {
        player_color = playerColor,
        value = value,
        button_id = buttonId,
        name = M.CALLBACK,
    }
end

local function markerKey(record)
    if type(record) ~= "table" then
        return tostring(record)
    end
    local id = record.id or record.marker or record.markerId or record.guid or record.instance
    local target = record.target or record.targetGuid or record.guid
    if id ~= nil and target ~= nil and id ~= record.guid then
        return tostring(id) .. "|" .. tostring(target)
    end
    return tostring(id)
end

local function isRecord(value)
    return type(value) == "table" and (
        value.guid ~= nil or value.id ~= nil or value.instance ~= nil
        or value.instanceId ~= nil or value.unitId ~= nil or value.unit ~= nil
        or value.marker ~= nil or value.markerId ~= nil or value.key ~= nil)
end

local function recordList(value, keyName)
    if value == nil then
        return {}
    end
    if type(value) ~= "table" then
        return { value }
    end
    if isRecord(value) then
        return { value }
    end
    if #value > 0 then
        return value
    end
    local list = {}
    for key, item in pairs(value) do
        if type(item) == "table" then
            local copy = deepcopy(item)
            if keyName and copy[keyName] == nil and type(key) == "string" then
                copy[keyName] = key
            end
            list[#list + 1] = copy
        end
    end
    table.sort(list, function(a, b)
        return tostring(a.guid or a.id or "") < tostring(b.guid or b.id or "")
    end)
    return list
end

local function copyFields(dst, src, fields)
    for _, key in ipairs(fields) do
        if src[key] ~= nil then
            dst[key] = deepcopy(src[key])
        end
    end
end

local function equalValue(a,b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k,v in pairs(a) do if not equalValue(v,b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function diffFields(before, after)
    local changes = {}
    for _, key in ipairs({ "strength", "points", "formation", "facing", "flipped", "ammo", "state", "first_fire_used", "readiness", "charge_flipped", "removed", "remaining_mp", "in_assault", "assault_target", "charge_active", "charge_contact", "charge_targeted", "ammo_status", "hex" }) do
        if after[key] ~= nil and not equalValue(after[key],before[key]) then
            changes[key] = deepcopy(after[key])
        end
    end
    return changes
end

-- One shared record per physical GUID. Legacy split saves may be reconciled
-- only when overlapping values agree; never choose silently between two states.
local function normalizeRuleUnit(guid, unit)
    assert(type(unit)=="table","unit record required")
    local st=deepcopy(unit)
    assert(st.guid==nil or st.guid==guid,"unit GUID mismatch")
    st.guid=guid
    if st.points~=nil and st.strength~=nil then
        assert(st.points==st.strength,"unit strength/points conflict: "..guid)
    end
    st.points=st.points or st.strength
    st.strength=st.strength or st.points
    return st
end
local function mergeRuleUnits(base, extras)
    local merged={}
    for guid,st in pairs(base or {}) do merged[guid]=normalizeRuleUnit(guid,st) end
    for guid,st in pairs(extras or {}) do
        local incoming=normalizeRuleUnit(guid,st)
        local target=merged[guid] or {}
        for k,v in pairs(incoming) do
            assert(target[k]==nil or equalValue(target[k],v),"conflicting rule/panel unit state: "..guid.."/"..k)
            target[k]=deepcopy(v)
        end
        merged[guid]=normalizeRuleUnit(guid,target)
    end
    return merged
end

-- 静态编成字段（单位名/兵种/阵营/军归属/营等值）属于构建数据，不属于存档进度。
-- 早期图包/旧存档里的 rosterState 快照可能没有这些字段（当时 DEFS 还没写进名与归属，
-- 图包自带的 LuaScriptState 就是一份这样的旧快照）；读档时用本次构建的 rosterState
-- 把缺的静态字段补齐，动态字段（兵力/损失/位置）仍以存档为准。
local ROSTER_STATIC_FIELDS = { "name", "kind", "side", "corps", "beq" }
local function snapshotRosterStatic(rosterState)
    local out = {}
    local units = type(rosterState) == "table" and rosterState.units or nil
    if type(units) ~= "table" then return out end
    for id, unit in pairs(units) do
        if type(unit) == "table" then
            local keep = {}
            for _, field in ipairs(ROSTER_STATIC_FIELDS) do
                if unit[field] ~= nil then keep[field] = unit[field] end
            end
            out[id] = keep
        end
    end
    return out
end
local function applyRosterStatic(rosterState, snapshot)
    local units = type(rosterState) == "table" and rosterState.units or nil
    if type(units) ~= "table" then return 0 end
    local filled = 0
    for id, unit in pairs(units) do
        local keep = snapshot[id]
        if type(keep) == "table" then
            for _, field in ipairs(ROSTER_STATIC_FIELDS) do
                if unit[field] == nil and keep[field] ~= nil then
                    unit[field] = keep[field]
                    filled = filled + 1
                end
            end
        end
    end
    return filled
end
M._rosterStatic = { snapshot = snapshotRosterStatic, apply = applyRosterStatic }

-- 规则静态字段与开局初态（15.5 射击效果分类/印刷射击值/层级/国籍/老近卫/基准兵力）
-- 属于图包构建数据，不属于存档进度。旧图包/旧存档里的 ruleUnits 快照没有这些键；
-- 读档时用本次 bootConfig 建出的单位补齐缺失键，存档里已有的一律不动。
local RULE_STATIC_FIELDS = {
    "printed_melee", "printed_movement", "assault_style",
    "printed_fire_short", "printed_fire_medium", "printed_fire_long", "max_range",
    "echelon", "nationality", "old_guard", "base", "printed_fire", "fire_group", "fire_class",
    "caliber", "mounted", "ammo",
    "state", "in_assault", "assault_target", "first_fire_used",
}
local function snapshotRuleStatic(units)
    local outById, outByGuid = {}, {}
    if type(units) ~= "table" then return { byId = outById, byGuid = outByGuid } end
    for guid, unit in pairs(units) do
        if type(unit) == "table" then
            local keep = {}
            for _, field in ipairs(RULE_STATIC_FIELDS) do
                if unit[field] ~= nil then keep[field] = unit[field] end
            end
            keep.unitId = unit.unitId
            outByGuid[guid] = keep
            if type(unit.unitId) == "string" and unit.unitId ~= "" then
                outById[unit.unitId] = keep
            end
        end
    end
    return { byId = outById, byGuid = outByGuid }
end
local function applyRuleStatic(units, snapshot)
    if type(units) ~= "table" or type(snapshot) ~= "table" then return 0 end
    local filled = 0
    for guid, unit in pairs(units) do
        if type(unit) == "table" then
            local keep = (snapshot.byGuid and snapshot.byGuid[guid])
                or (unit.unitId and snapshot.byId and snapshot.byId[unit.unitId])
            if type(keep) == "table" then
                for _, field in ipairs(RULE_STATIC_FIELDS) do
                    if unit[field] == nil and keep[field] ~= nil then
                        unit[field] = keep[field]
                        filled = filled + 1
                    end
                end
            end
        end
    end
    return filled
end
M._ruleStatic = { snapshot = snapshotRuleStatic, apply = applyRuleStatic }

-- Constructor -------------------------------------------------------------

function M.new(opts)
    assert(type(opts) == "table", "assembly options required")
    local self = setmetatable({}, { __index = M })
    self.opts = opts
    self.session = opts.session
    assert(type(self.session) == "table", "session module required")
    self.panel = opts.panel
    assert(type(self.panel) == "table", "panel module required")
    self.runtime = opts.runtime or defaultRuntime(opts)
    -- 被动状态标记用的图包资产（无限袋 guid）来自扫盘；注入 runtime 时也要带上。
    if self.runtime and self.runtime.markerAssets == nil and opts.markerAssets ~= nil then
        self.runtime.markerAssets = opts.markerAssets
    end
    self.adapter = opts.adapterInstance or opts.adapter
    self.roster = opts.roster or opts.rosterModule
    self.rosterState = opts.rosterState or opts.state
        or (self.adapter and self.adapter.rosterState)
    -- 18.5.1 将领事实（title 层提供）；缺省时炮兵将领协调射击按缺失阻断，不默认放行。
    self.leaderFacts = opts.leaderFacts
    self.sideColors = opts.sideColors or opts.colors or {}
    self.playerSides = {}
    for color, side in pairs(opts.playerSides or opts.players or {}) do
        self.playerSides[tostring(color):lower()] = side
    end
    self.palette = opts.palette or M.DEFAULT_PALETTE
    self.assignedColors = {}
    self.strictPlayers = opts.strictPlayers == true
    self.allowUnmappedPlayers = opts.allowUnmappedPlayers ~= false
    self.showOnLoad = opts.showOnLoad ~= false
    self.autoSpendAmmo = opts.autoSpendAmmo ~= false
    -- 回合流程（通规 7.0–7.6）：turnState 来自 core command.newState，
    -- turnFlow 是 tts/turn_flow.lua。两者都在才算启用；缺省时全部放行，
    -- 这样旧存档、单测和纯摆盘不会被闸门挡住。
    self.turnFlow = opts.turnFlow
    self.turnModule = opts.turnModule or opts.command
    self.turnState = opts.turnState
    -- 抽取杯（通规 5.3.11 / 8.9）：chitFlow 是 tts/chit_flow.lua，只管当前抽到哪张签
    -- 与这张签期间允许的动作。没有它时一切照旧，签不会被拦。
    self.chitFlow = opts.chitFlow
    self.chitState = nil
    -- 盘面姿态（阵型/朝向）：由 tts/posture.lua 从算子朝向、翻面与同格标记推出。
    self.posture = opts.posture
    -- 胜利点数台账（专规 7.0–7.2）：vpLedger 是 tts/vp_ledger.lua，victory 是
    -- 作品层 rules/victory.lua 的剧本胜利条件表。两样都在才有计分页；
    -- 缺任何一样就整个不出现（不给半截功能）。
    self.vpLedger = opts.vpLedger
    self.victory = opts.victory
    self.vp = type(opts.vpLedger) == "table" and opts.vpLedger.new() or nil
    self.vpAutoResult = nil
    -- 计分页的子屏：nil = 总览，\"FR\"/\"RU\" = 该方记损失，\"loc:FR\"/\"loc:RU\" = 该方记地点。
    self.vpScreen = nil
    -- 军士气等级（通规 20.3）：moralePanel 是 tts/morale_panel.lua，moraleTracks 是图包
    -- 里法/俄两张士气轨；两样都在才有这一屏。手调值按编队名存，跟存档一起走。
    self.moralePanel = opts.moralePanel
    self.moraleTracks = opts.moraleTracks
    -- 标记联动模块（tts/morale_markers.lua）：重算/手调后把各军 CORPS 标记移到当前等级框。
    self.moraleMarkers = opts.moraleMarkers
    self.moraleManual = {}
    self.moraleOpen = nil
    -- 军士气屏的子屏：nil/"overview" = 汇总，"FR"/"RU" = 该方选军，"FR:I Corps" = 单军手调。
    self.moraleScreen = nil
    self.moraleAuto = nil

    self.units = {}
    self.guidByInstance = {}
    self.instanceByGuid = {}
    self.markers = {}
    self.log = {}
    self.seq = 0
    self.rolls = {}
    self.undoStack = {}
    self.pendingWriteback = nil
    self.fireBatch = nil
    -- 射击节（15.5）实机入口：指定屏是否开着（会话态，不入存档）与最近一次操作失败原因。
    self.fireBoardOpen = nil
    self.fireBoardNote = nil
    -- 战后位移方向选择屏（13.2.4）：同样是会话态，读档后从收尾屏再点一次即可。
    self.fireDisplaceChoice = nil
    self.fireHistory = {}
    self.ruleReceipts = {}
    self.current = nil
    self.result = nil
    self.lastPanel = nil
    self.panelVisible = false

    if self.adapter and type(self.adapter.ruleUnits)=="table" then
        self:_shareRuleUnits(mergeRuleUnits(self.adapter.ruleUnits,opts.units))
    else
        for guid, state in pairs(opts.units or {}) do
            self:registerUnit(guid, state)
        end
    end
    if type(opts.markers) == "table" then
        local list = #opts.markers > 0 and opts.markers or nil
        if not list then
            list = {}
            for _, record in pairs(opts.markers) do
                if type(record) == "table" then
                    list[#list + 1] = record
                end
            end
        end
        for _, record in ipairs(list) do
            if type(record) == "table" then
                local copy = deepcopy(record)
                if copy.present == nil then copy.present = true end
                self.markers[markerKey(copy)] = copy
            end
        end
    end
    if opts.action then
        self:present(opts.action, opts)
    elseif opts.violation then
        self:present(opts.violation, opts)
    end
    return self
end

-- Colors / side answers ---------------------------------------------------

function M:colorForSide(side)
    local configured = self.sideColors[side]
    if configured then
        return normalizeColor(configured)
    end
    if self.assignedColors[side] then
        return normalizeColor(self.assignedColors[side])
    end
    local used = {}
    for _, color in pairs(self.assignedColors) do
        used[tostring(color):lower()] = true
        used[tostring(normalizeColor(color)):lower()] = true
    end
    for _, color in pairs(self.sideColors) do
        used[tostring(color):lower()] = true
        used[tostring(normalizeColor(color)):lower()] = true
    end
    local picked = nil
    for _, color in ipairs(self.palette) do
        local rawKey = tostring(color):lower()
        local normalizedKey = tostring(normalizeColor(color)):lower()
        if not used[rawKey] and not used[normalizedKey] then
            picked = color
            break
        end
    end
    picked = picked or self.palette[(#sortedKeys(self.assignedColors) % #self.palette) + 1]
    self.assignedColors[side] = picked
    return normalizeColor(picked)
end

function M:resolvePlayerSide(playerColor, event)
    if type(playerColor) == "table" and playerColor.color then
        playerColor = playerColor.color
    end
    if type(event) == "table" and event.side and playerColor == nil then
        return event.side
    end
    if playerColor == nil then
        return nil
    end
    local raw = tostring(playerColor)
    local key = raw:lower()
    if self.playerSides[key] then
        return self.playerSides[key]
    end
    local norm = normalizeColor(raw):lower()
    for side, configured in pairs(self.sideColors) do
        local c = tostring(configured):lower()
        if c == key or normalizeColor(configured):lower() == norm then
            return side
        end
    end
    for side, configured in pairs(self.assignedColors) do
        local c = tostring(configured):lower()
        if c == key or normalizeColor(configured):lower() == norm then
            return side
        end
    end
    for side in pairs(self.sideColors) do
        if tostring(side):lower() == key then
            return side
        end
    end
    return nil
end

function M:authorizeClick(expectedSide, event)
    local mapped = self:resolvePlayerSide(event.player_color, event)
    if mapped ~= nil and mapped ~= expectedSide then
        return fail("wrong answering side " .. tostring(mapped), { answering_side = expectedSide })
    end
    if event.side ~= nil and event.side ~= expectedSide then
        return fail("wrong answering side " .. tostring(event.side), { answering_side = expectedSide })
    end
    if mapped == nil and event.side == nil then
        if self.strictPlayers or not self.allowUnmappedPlayers then
            return fail("unknown player color " .. tostring(event.player_color),
                { answering_side = expectedSide })
        end
    end
    return { ok = true, side = expectedSide, player_side = mapped }
end

-- Unit / marker state -----------------------------------------------------

function M:_shareRuleUnits(records)
    assert(self.adapter and type(self.adapter.ruleUnits)=="table","rule adapter required")
    local target=self.adapter.ruleUnits
    local normalized=mergeRuleUnits(records,{})
    for guid in pairs(target) do target[guid]=nil end
    for guid,st in pairs(normalized) do target[guid]=st end
    self.units=target
    self.sharedRuleUnits=true
    self.guidByInstance={}
    self.instanceByGuid={}
    for guid,st in pairs(target) do
        st.instance=st.instance or (self.rosterState and self.rosterState.byGuid and self.rosterState.byGuid[guid])
        if st.instance then
            self.guidByInstance[st.instance]=guid
            self.instanceByGuid[guid]=st.instance
        end
    end
    self.adapter.ruleWritebackPending=function()
        return self.pendingWriteback~=nil and not self.pendingWriteback.complete
    end
end

function M:registerUnit(guid, state)
    assert(type(guid) == "string" and guid ~= "", "unit guid required")
    local st = deepcopy(state or {})
    if self.sharedRuleUnits then
        st=mergeRuleUnits({[guid]=self.units[guid]}, {[guid]=st})[guid]
    end
    st.guid = guid
    if not st.instance and type(self.rosterState) == "table" then
        local instId = self.rosterState.byGuid and self.rosterState.byGuid[guid]
        if instId then
            st.instance = instId
        end
    end
    self.units[guid] = st
    if st.instance then
        self.guidByInstance[st.instance] = guid
        self.instanceByGuid[guid] = st.instance
    end
    return st
end

function M:unitState(guid)
    return deepcopy(self.units[guid])
end

-- 盘面姿态（阵型/朝向）----------------------------------------------------
--
-- 阵型与朝向是盘面状态，按规则由玩家摆出来：
--   12.9.1 / 5.3.4  方阵靠方阵标记（图包里是「法军空心方阵」「俄军空心方阵」）
--   12.10 段首       散兵靠翻面（具体面朝上）
--   18.2            炮兵挂车=通用面朝上，放列=具体面（火炮面）朝上
--   12.4.1/12.6.3   纵队朝格边、横队朝格角；9.0 末段朝向不明确按纵队
-- 判据与几何都在 tts/posture.lua；这里只负责取物件的 rotation、找同格标记、写回单位表。
--
-- 标记归属：一格半径约 1.21 世界单位，标记压在算子上时水平距离≈0，取 1.0 作上限。
local POSTURE_MARKER_RADIUS = 1.0
-- 优先只查本格上方和下方的实体。宿主不支持局部查询时才用全桌扫描缓存。
-- 玩家动过非算子物件或读档时作废，下次读姿态重扫一次。
-- 没走事件的改动（TTS 自带撤销等）靠 TTL 兜底：60 秒后到期重扫。
local POSTURE_MARKER_TTL = 60.0

-- 阵型标记扫描缓存作废（非算子物件被动过时由适配器/抽签回调调用）。
function M:invalidatePostureMarkers()
    self._postureMarkerCache = nil
end

-- 物件给人看/给规则认的名字：图包里中文名都在 Nickname，getName() 只给类型名
-- （"Custom_Tile" / "Bag" / "Infinite_Bag"），拿 getName() 认名永远认不出来。
local function objectName(obj)
    if obj == nil then
        return nil
    end
    -- TTS 2.0 的容器 getObjects() 返回普通 table 描述（name/nickname/guid 字段），
    -- 不是带方法的 userdata。先认 table 描述字段，没有再回落到方法调用
    -- （测试替身是"带方法的 table"仍能走通）。
    if type(obj) == "table" then
        if type(obj.nickname) == "string" and obj.nickname ~= "" then
            return obj.nickname
        end
        if type(obj.name) == "string" and obj.name ~= "" then
            return obj.name
        end
    end
    local okNick, nickname = pcall(function() return obj.getNickname() end)
    if okNick and type(nickname) == "string" and nickname ~= "" then
        return nickname
    end
    local okName, name = pcall(function() return obj.getName() end)
    if okName and type(name) == "string" then
        return name
    end
    return nil
end

M.objectName = objectName

local function postureMarker(posture, obj)
    local ok, tag = pcall(function() return obj.tag end)
    if ok and type(tag) == "string" and not tag:find("Tile", 1, true) then return end
    local kind = posture.markerKind(objectName(obj))
    if kind then return { kind = kind, obj = obj } end
end

local function nearbyMarkers(posture, x, z)
    local diameter = 2 * POSTURE_MARKER_RADIUS
    local hits = Physics.cast({
        type = 3, origin = {x, 64, z}, direction = {0, -1, 0},
        size = {diameter, 0.02, diameter}, orientation = {0, 0, 0},
        max_distance = 128, debug = false,
    })
    -- At least the board or a tile should be present under the counter.
    if type(hits) ~= "table" or #hits == 0 then return nil end
    local list = {}
    for _, hit in ipairs(hits) do
        if not hit.hit_object then return nil end
        local mark = postureMarker(posture, hit.hit_object)
        if mark then list[#list + 1] = mark end
    end
    return list
end

function M:_postureMarkerObjects()
    local cached = self._postureMarkerCache
    local now = os.clock()
    if cached and (now - cached.t) >= 0 and (now - cached.t) < POSTURE_MARKER_TTL then
        return cached.list
    end
    local list = {}
    local okAll, all = pcall(function() return _G.getObjects() end)
    if okAll and type(all) == "table" then
        for _, obj in ipairs(all) do
            local mark = postureMarker(self.posture, obj)
            if mark then list[#list + 1] = mark end
        end
    end
    self._postureMarkerCache = { t = now, list = list }
    return list
end

function M:_postureMarkersAt(point)
    local found = {}
    if type(point) ~= "table" or type(self.posture) ~= "table" then
        return found
    end
    local px, pz = tonumber(point.x) or 0, tonumber(point.z) or 0
    local candidates
    if Physics and type(Physics.cast) == "function" then
        local ok, list = pcall(nearbyMarkers, self.posture, px, pz)
        if ok then candidates = list end
    end
    for _, mark in ipairs(candidates or self:_postureMarkerObjects()) do
        if not found[mark.kind] then
            local okPos, pos = pcall(function() return mark.obj.getPosition() end)
            if okPos and type(pos) == "table" then
                local dx = (tonumber(pos.x) or 0) - px
                local dz = (tonumber(pos.z) or 0) - pz
                if math.sqrt(dx * dx + dz * dz) <= POSTURE_MARKER_RADIUS then
                    found[mark.kind] = true
                end
            end
        end
    end
    return found
end

-- 读一枚算子的盘面姿态并写回单位表（只写 formation/facing/flipped，其余字段不动）。
-- 返回 { ok, formation, facing, flipped, deg, sources, assumed, undetermined, markers }。
function M:readPosture(guid, opts)
    local unit = self.units and self.units[guid] or nil
    if type(unit) ~= "table" then
        return fail("unit not registered: " .. tostring(guid))
    end
    if type(self.posture) ~= "table" then
        return fail("posture module missing")
    end
    local adapter = self.adapter
    if type(adapter) ~= "table" or type(adapter._object) ~= "function" then
        return fail("adapter required for board posture")
    end
    local _, obj, point = adapter:_object(guid)
    -- TTS 的物件是 userdata（不是 table），所以只判有没有拿到东西、方法能不能调。
    if obj == nil then
        return fail("counter object required: " .. tostring(guid))
    end
    local okRot, rot = pcall(function() return obj.getRotation() end)
    if not okRot or type(rot) ~= "table" then
        return fail("counter rotation unavailable: " .. tostring(guid))
    end
    if type(point) ~= "table" or point.x == nil then
        -- 兜底：_object 已兼容 userdata 取位置，这里再读一次防旧运行时缺位（找同格标记要用）。
        local okPos, pos = pcall(function() return obj.getPosition() end)
        if okPos and type(pos) == "table" then
            point = { x = tonumber(pos.x) or 0, z = tonumber(pos.z) or 0 }
        else
            point = nil
        end
    end
    local deg, normalY = self.posture.angleFromRotation(rot)
    local markers = self:_postureMarkersAt(point)
    local res = self.posture.resolve({
        arm = unit.arm or unit.kind,
        flipped = (tonumber(normalY) or 1) < 0,
        normalY = normalY,
        deg = deg,
        markers = markers,
        -- 12.2.2 / 专规 4.16：地形强制通用阵型要在地形效果表与"移入即变阵"那条链路上判，
        -- 这里（读玩家摆放）不替玩家认定通用阵型，留给移动钩子。
        terrain_general = nil,
    })
    res.guid = guid
    res.markers = markers
    if res.ok ~= true then
        self:_log("posture.undetermined", {
            guid = guid, reason = res.undetermined, deg = math.floor(deg), flipped = res.flipped,
        })
        return res
    end
    local before = { formation = unit.formation, facing = unit.facing, flipped = unit.flipped }
    unit.formation = res.formation
    unit.facing = res.facing
    unit.flipped = res.flipped == true
    self:_log("posture.read", {
        guid = guid, formation = res.formation, deg = math.floor(deg),
        flipped = res.flipped, assumed = res.assumed,
        before_formation = before.formation,
    })
    return res
end

-- 供面板按钮与落格后重读用：重读后再试一次移动声明。
function M:refreshPosture(guid, playerColor)
    local res = self:readPosture(guid)
    if res.ok ~= true then
        return res
    end
    if type(self.adapter) == "table" and type(self.adapter.retryAutoMove) == "function" then
        local resumed = self.adapter:retryAutoMove(guid, playerColor)
        if type(resumed) == "table" and resumed.ok == true then
            res.declared = true
            res.actionId = resumed.actionId
            res.reachable = resumed.reachable
        else
            res.declared = false
            res.pending = type(resumed) == "table" and resumed.pending or nil
        end
    end
    return res
end

function M:markerState(id)
    return deepcopy(self.markers[tostring(id)])
end

function M:_resolveGuid(patch)
    if type(patch) ~= "table" then
        return nil
    end
    if patch.guid then
        return patch.guid
    end
    local instanceId = patch.instance or patch.instanceId
    if instanceId then
        if self.guidByInstance[instanceId] then
            return self.guidByInstance[instanceId]
        end
        if type(self.rosterState) == "table" then
            local inst = self.rosterState.instances and self.rosterState.instances[instanceId]
            if inst and inst.guid then
                return inst.guid
            end
        end
        return nil
    end
    local unitId = patch.unitId or patch.unit
    if unitId then
        if type(self.roster) == "table" and type(self.roster.active) == "function"
                and self.rosterState then
            local ok, active = pcall(self.roster.active, self.rosterState, unitId)
            if ok and type(active) == "table" and active[1] and active[1].guid then
                return active[1].guid
            end
        end
        if type(self.rosterState) == "table" then
            for _, inst in pairs(self.rosterState.instances or {}) do
                if inst.unitId == unitId and inst.guid then
                    return inst.guid
                end
            end
        end
    end
    return nil
end

function M:_updateRoster(guid, afterState)
    local instId = self.instanceByGuid[guid]
    if not instId and type(self.rosterState) == "table" and self.rosterState.byGuid then
        instId = self.rosterState.byGuid[guid]
    end
    if not instId then
        return
    end
    self.instanceByGuid[guid] = instId
    self.guidByInstance[instId] = guid
    local inst = self.rosterState and self.rosterState.instances
        and self.rosterState.instances[instId]
    if not inst then
        return
    end
    local strength = afterState.strength
    if inst.guid ~= guid or (strength ~= nil and (inst.strength ~= strength
            or (type(inst.base) == "number" and inst.losses ~= inst.base - strength))) then
        self._checkpointRoster = nil
        if self.roster and self.roster.markChanged then self.roster.markChanged() end
    end
    inst.guid = guid
    if afterState.strength ~= nil then
        inst.strength = afterState.strength
        if type(inst.base) == "number" then
            inst.losses = inst.base - inst.strength
        end
    end
end

-- Runtime bridges ---------------------------------------------------------

function M:_applyUnit(guid, afterState, beforeState, changes)
    local rt = self.runtime
    local outcome
    if type(rt.applyUnit) == "function" then
        outcome = callOutcome(rt.applyUnit, guid, deepcopy(afterState),
            deepcopy(beforeState), deepcopy(changes))
    elseif type(rt.writeback) == "function" then
        outcome = callOutcome(rt.writeback, guid, deepcopy(changes),
            deepcopy(beforeState))
    else
        return fail("runtime.applyUnit unavailable")
    end
    return outcome
end

function M:_markerCall(method, name, record)
    local rt = self.runtime
    if type(rt[method]) == "function" then
        return callOutcome(rt[method], deepcopy(record))
    end
    if type(rt.applyMarker) == "function" then
        return callOutcome(rt.applyMarker, name, deepcopy(record))
    end
    return fail("runtime." .. method .. " unavailable")
end

function M:_setXml(xml)
    local rt = self.runtime
    if type(rt.setXml) == "function" then
        return callOutcome(rt.setXml, xml)
    end
    if type(rt.render) == "function" then
        return callOutcome(rt.render, xml)
    end
    return fail("runtime.setXml unavailable")
end

function M:_show(id)
    local rt = self.runtime
    if type(rt.show) == "function" then
        return callOutcome(rt.show, id)
    end
    return { ok = true, noop = true }
end

function M:_hide(id)
    local rt = self.runtime
    if type(rt.hide) == "function" then
        return callOutcome(rt.hide, id)
    end
    return { ok = true, noop = true }
end

function M:_broadcast(text)
    if type(self.runtime.broadcast) == "function" then
        pcall(self.runtime.broadcast, text)
    end
end

function M:_readInput(id)
    local rt = self.runtime
    local method = type(rt.getInputValue) == "function" and "getInputValue"
        or (type(rt.readInput) == "function" and "readInput" or nil)
    if not method then
        return nil
    end
    local ok, value = pcall(rt[method], id or "labInput")
    if not ok or value == nil then
        return nil
    end
    if type(value) == "string" and value == "" then
        return nil
    end
    if type(value) ~= "string" then
        return tostring(value)
    end
    return value
end

function M:_log(event, fields)
    self.seq = self.seq + 1
    local entry = { seq = self.seq, event = event }
    for k, v in pairs(fields or {}) do
        entry[k] = deepcopy(v)
    end
    self.log[#self.log + 1] = entry
    return entry
end

-- Panel presentation ------------------------------------------------------

function M:_currentSubject()
    if not self.current then
        return nil, nil
    end
    if self.current.kind == "violation" then
        return self.current.violation, "violation"
    end
    return self.current.action, "action"
end

-- 回合流程（通规 7.0–7.6）-----------------------------------------------------

-- 阶段闸门：把"这个动作现在能不能做"交给 turn_flow 判，判不过返回带原因的
-- fail，调用方直接把它回给玩家（面板/日志里能看到需要哪个阶段、通规条号）。
function M:_phaseGate(kind)
    -- 抽取杯优先：机动节里抽到哪张签，只发生那张签允许的动作（5.3.11 / 8.9）。
    -- 注意三种结果：本签放行动作时不再退回阶段机——8.9.3 的炮兵签本来就发生在机动节里；
    -- 抽到 MU 时本签不裁决，照常走阶段机。
    if type(self.chitFlow) == "table" and type(self.chitState) == "table" and self.chitState.done ~= true then
        local phase = type(self.turnState) == "table" and self.turnState.phase or nil
        if phase == nil or phase == "movement" then
            local checked = self.chitFlow.gate({ chit = self.chitState, phase = phase }, kind)
            if checked ~= nil then
                if checked.ok then
                    -- 8.9 的签只决定"这张签允许做什么"；剧本结束（7.6）是另一道闸门，
                    -- 不能被签放行绕过（抽到签没结算就结束剧本的状态是可达的）。
                    if type(self.turnState) == "table" and self.turnState.ended == true then
                        return fail("scenario_ended", { message = "剧本已结束（7.6），不再接受盘面操作" })
                    end
                    return nil
                end
                return checked
            end
        end
    end
    if type(self.turnState) ~= "table" or type(self.turnFlow) ~= "table" then
        return nil
    end
    local checked = self.turnFlow.gate(self.turnState, kind)
    if checked == nil or checked.ok then
        return nil
    end
    return checked
end

function M:_chitGate(kind)
    if type(self.chitFlow) ~= "table" or type(self.chitState) ~= "table" then
        return nil
    end
    local phase = type(self.turnState) == "table" and self.turnState.phase or nil
    local checked = self.chitFlow.gate({ chit = self.chitState, phase = phase }, kind)
    if checked ~= nil and not checked.ok then
        return checked
    end
    return nil
end

function M:phaseInfo()
    if type(self.turnFlow) ~= "table" then
        return { ok = true, enabled = false }
    end
    return self.turnFlow.info(self.turnModule, self.turnState)
end

-- 阶段条的高度：标题 52 + 正文 40 + 每条 note 24 + 每个按钮 40，再加元素间距 8 与上下 padding 20。
-- 写死一个数会在按钮变多时把最后一行挤出面板（实机表现为"按钮看不见"）；
-- 少算 VerticalLayout 的 spacing 会让最后一个按钮贴到 padding 下沿，所以这里按元素个数逐个算。
local function phasePanelHeight(notes, buttons)
    local noteCount, buttonCount = #notes, #buttons
    local height = 52 + 40 + noteCount * 24 + buttonCount * 40
        + 8 * (2 + noteCount + buttonCount - 1)
        + 20
    if height < 200 then
        height = 200
    end
    return height
end

-- 阵营的显示名（盘面口令与面板文案共用一套叫法）。
function M:_sideName(side)
    if side == "FR" then return "法军" end
    if side == "RU" then return "俄军" end
    return nil
end

-- 阶段条的正文与按钮：初设→"开始第 1 回合"，其余→"推进到下一阶段"。
function M:phaseResult()
    local c=self.adapter and self.adapter.limitChoice
    if c and self.adapter.action==c.action then
        local prefix="moveLimit|"..c.token.."|"
        return {kind="status",actionId="moveLimit",title="移动超限",side=c.request.side,
            text=c.request.from.." → "..c.request.to.." · "..c.reason,
            notes={"本步费用 "..c.cost.." MP，剩余 "..c.available.." MP。取消保留原格。"},
            buttons={{label="取消本步",value=prefix.."cancel"},{label="确认超限移动",value=prefix.."override"}}}
    end
    if type(self.turnState) ~= "table" or type(self.turnFlow) ~= "table" then
        return nil
    end
    local state = self.turnState
    local label = self.turnFlow.label(state) or ""
    if self.assaultUI and self.assaultDesk and state.phase=="assault" then
        local screen=self.assaultUI.screen(self)
        if screen then return screen end
    end
    -- 当前行动方（8.9）：抽取杯里抽出签/MU 的那一方先动，这是盘面上真实存在的状态，
    -- 所以只在签还没结算时显示；没有签的阶段本来就双方同时行动（7.3/7.4），不造假状态。
    local activeSide = nil
    if not state.ended and type(self.chitState) == "table" and self.chitState.done ~= true then
        activeSide = self.chitState.side
    end
    local sideName = self:_sideName(activeSide)
    local text = label
    if sideName then
        text = string.format("%s · 当前行动：%s", label, sideName)
    end
    -- 射击节（15.5）实机入口：指定屏 / 逐项掷骰屏优先于常驻阶段条。
    if self.fireBoardOpen then
        local boardScreen = self:fireBoardResult()
        if boardScreen ~= nil then
            return boardScreen
        end
    end
    if self:_fireEntryReady() then
        local displaceScreen = self:fireDisplaceChoiceResult()
        if displaceScreen ~= nil then
            return displaceScreen
        end
        local diceScreen = self:fireDiceResult()
        if diceScreen ~= nil then
            return diceScreen
        end
        local followScreen = self:fireFollowupsResult()
        if followScreen ~= nil then
            return followScreen
        end
    end
    -- 计分页（专规 7.0–7.2）：玩家自己记，程序只按规则算加权点数与净差。
    if self.vpOpen then
        local scored = self:vpResult()
        if scored ~= nil then
            return scored
        end
    end
    -- 军士气等级（通规 20.3）：按盘面统计各军已消灭/PGD 的营，查图包士气轨。
    if self.moraleOpen then
        local morale = self:moraleResult()
        if morale ~= nil then
            return morale
        end
    end
    -- 收起：只留标题与「展开」，把屏幕左下角让给地图（会话态，不入存档）。
    if self.panelMin then
        local buttons = { { value = "turn|expand", label = "展开面板" } }
        return {
            kind = "status", actionId = "turn", title = "回合流程（已收起）",
            text = text, notes = {}, buttons = buttons, side = activeSide,
            panel_height = phasePanelHeight({}, buttons),
        }
    end
    -- 管理员点「设定阶段…」后，阶段条原地换成一排阶段按钮（不另造面板）。
    if self.phasePick and not state.ended then
        local picks = {}
        for _, name in ipairs(self.turnFlow.PHASES or {}) do
            picks[#picks + 1] = {
                value = "turn|set:" .. name,
                label = self.turnFlow.phaseName(name) .. (name == state.phase and "（当前）" or ""),
            }
        end
        picks[#picks + 1] = { value = "turn|pick:off", label = "返回" }
        return {
            kind = "status", actionId = "turn", title = "管理员设定阶段",
            text = text, notes = {}, buttons = picks, side = activeSide,
            panel_height = phasePanelHeight({}, picks),
        }
    end
    local notes = {}
    local button
    if state.ended then
        notes[#notes + 1] = "剧本已结束，" .. tostring((state.scenario_result or {}).winner or "") .. "（7.6）"
    else
        local info = self.turnFlow.info(self.turnModule, state)
        if state.setup then
            button = { value = "turn|advance", label = "开始第 1 回合" }
            notes[#notes + 1] = "摆好初设后开始；开局进入指挥阶段（7.1）"
        elseif info.at_last_turn then
            notes[#notes + 1] = "已到最后一回合，结算后按 7.6 判定胜利"
        else
            local nextPhase = self:_nextPhaseName(state.phase)
            button = { value = "turn|advance", label = "推进到" .. tostring(nextPhase) }
        end
        if info.hour ~= nil then
            notes[#notes + 1] = string.format("时间 %02d:%02d", tonumber(info.hour) or 0, tonumber(info.minute) or 0)
        end
    end
    local buttons = {}
    if button then buttons[#buttons + 1] = button end
    -- 抽取杯（5.3.11 / 8.9）：机动节里把"抽到哪张签、下一步做什么"直接写在阶段条上，
    -- 并把"该签完成"做成按钮——不点它就一直停在这张签的闸门里。
    local chitLine = nil
    if not state.ended and type(self.chitState) == "table" and type(self.chitFlow) == "table" then
        chitLine = self.chitFlow.describe(self.chitState)
        if chitLine then
            -- 抽出物件时推不出颜色（TTS 的容器事件不带玩家），就让玩家点一下先动方。
            if self.chitState.side == nil then
                buttons[#buttons + 1] = { value = "chit|side:FR", label = "法军先动" }
                buttons[#buttons + 1] = { value = "chit|side:RU", label = "俄军先动" }
            end
            buttons[#buttons + 1] = { value = "chit|finish", label = "该签完成，抽下一张" }
            -- 袋里还剩几张签：查不到容器就什么都不写，绝不猜。
            local left = self:_cupSignCount(self.chitState.cup_guid)
            if left ~= nil then
                notes[#notes + 1] = string.format("袋里还剩 %d 张签", left)
            end
        end
    end
    -- 阶段对不上（初设没收尾、上一阶段漏结算）时由管理员自己纠正（7.0）。
    if not state.ended then
        buttons[#buttons + 1] = { value = "turn|undo", label = "撤销上一步" }
        buttons[#buttons + 1] = { value = "turn|pick:on", label = "设定阶段…" }
        -- 计分页：玩家自己记损失与控制地点，程序按 7.0 折算并查剧本胜利条件表。
        if type(self.vpLedger) == "table" and type(self.vp) == "table" then
            buttons[#buttons + 1] = { value = "vp|open", label = "计分（7.0）" }
        end
        -- 军士气等级（20.3）：按盘面统计各军被消灭/PGD 的营，查图包士气轨。
        if self:_moraleReady() then
            buttons[#buttons + 1] = { value = "mor|open", label = "军士气（20.3）" }
        end
        -- 射击节（15.5）：火力战阶段开双方指定屏（点算子指定 → 双方确认 → 逐项掷骰 → 统一结算）。
        if self:_fireEntryReady() and state.phase == "fire" and not state.setup then
            buttons[#buttons + 1] = { value = "fire|open", label = "射击节（15.5）" }
        end
        if self.assaultUI and state.phase=="assault" and not state.setup and not self.chitState then
            buttons[#buttons+1]={value="assault|open",label="普通突击（16）"}
        end
        buttons[#buttons + 1] = { value = "turn|min", label = "收起面板" }
    end
    return {
        kind = "status", actionId = "turn",
        -- 当前签写在标题上最醒目；没有签就是常驻的"回合流程"。
        title = chitLine or "回合流程",
        text = text,
        notes = notes,
        buttons = buttons,
        side = activeSide,
        panel_height = phasePanelHeight(notes, buttons),
    }
end

-- 胜利点数台账（专规 7.0–7.2）-----------------------------------------------
--
-- 7.0：胜利点数 = 敌方单位加权损失点数 / 10 + 控制地点所得胜利点数；
-- 净差取「法军 − 俄军」，再查剧本自己的胜利条件表（8.2 / 9.2 / 10.2 / 11.2 / 12.2.2 / 13.3）。
-- 谁损失了什么、哪些地点在手里归玩家自己录（7.1.1–7.1.4 的四个特殊栏是点名部队，
-- 盘面单位名推不出来）；程序只做折算、汇总和查表，不判胜负、不结束剧本。

-- 用哪张胜利条件表：玩家手选优先，其次按 turnState 的剧本 id 自动认。
function M:vpTableKey()
    if type(self.vpTablePick) == "string" then
        return self.vpTablePick
    end
    local turnState = self.turnState
    local id = type(turnState) == "table" and type(turnState.scenario) == "table"
        and turnState.scenario.id or nil
    if type(id) == "string" and type(self.victory) == "table"
        and type(self.victory.SCENARIO_TABLE) == "table"
        and self.victory.SCENARIO_TABLE[id] then
        return id
    end
    return nil
end

-- 按盘面重算损失（7.1）：读 roster 实例的「起始兵力 − 当前兵力」，按单位类别折进三栏，
-- 名字命中 7.1.1–7.1.4 点名部队的不归类、只登记，由玩家手录。只覆盖 auto 段，手录不动。
function M:vpAuto()
    local ledger = self.vpLedger
    if type(ledger) ~= "table" or type(self.vp) ~= "table" then
        return { ok = false, reason = "vp ledger not enabled" }
    end
    local auto = ledger.autoFromInstances(self.rosterState)
    if auto.ok ~= true then
        return auto
    end
    ledger.setAuto(self.vp, auto.points)
    self.vpAutoResult = auto
    return auto
end

function M:vpResult()
    local ledger = self.vpLedger
    local state = self.vp
    if type(ledger) ~= "table" or type(state) ~= "table" then
        return nil
    end
    local net, fr, ru = ledger.net(state)
    local screen = self.vpScreen

    -- 子屏：某方记损失（7.1 的七个栏）
    if screen == "FR" or screen == "RU" then
        local notes = {}
        local bucket = state[screen]
        for _, category in ipairs(ledger.CATEGORIES) do
            local manual = (type(bucket.half) == "table" and bucket.half[category.key]) or 0
            local auto = (type(bucket.auto) == "table" and bucket.auto[category.key]) or 0
            notes[#notes + 1] = string.format("%s：权重 %s · 自动 %s / 手录 %s 点（%s）",
                category.label, tostring(category.weight), tostring(auto / 2),
                tostring(manual / 2), category.rule)
        end
        -- 自动重算时不认得的特殊部队列出来，提醒按 7.1.1–7.1.4 手录。
        local deferred = self.vpAutoResult and type(self.vpAutoResult.deferred) == "table"
            and self.vpAutoResult.deferred[screen] or nil
        if type(deferred) == "table" then
            for _, category in ipairs(ledger.CATEGORIES) do
                local hit = deferred[category.key]
                if type(hit) == "table" and (hit.count or 0) > 0 then
                    notes[#notes + 1] = string.format("%s：%d 个单位已损失 %s 点未计入，请手录（%s）",
                        category.label, hit.count, tostring(hit.points), category.rule)
                end
            end
        end
        for _, category in ipairs(ledger.CATEGORIES) do
            local text = ledger.CATEGORY_NOTES[category.key]
            if text then
                notes[#notes + 1] = text
            end
        end
        local buttons = {}
        for _, category in ipairs(ledger.CATEGORIES) do
            buttons[#buttons + 1] = {
                value = string.format("vp|loss:%s:%s", screen, category.key),
                label = category.label .. " ＋",
            }
        end
        buttons[#buttons + 1] = { value = "vp|auto", label = "按盘面重算损失（自动）" }
        buttons[#buttons + 1] = { value = "vp|autoclear", label = "清空自动段" }
        buttons[#buttons + 1] = { value = "vp|back", label = "返回计分总览" }
        return {
            kind = "status", actionId = "vp",
            title = ledger.sideName(screen) .. "损失（专规 7.1）",
            text = "程序已按盘面自动记；要补就填兵力点数再点栏名（正数累加到该栏）",
            notes = notes, buttons = buttons, side = screen, input = true,
            panel_height = phasePanelHeight(notes, buttons),
        }
    end

    -- 子屏：某方记控制地点（7.2 只给"控制地点得 VP"，点数由玩家按剧本/地图报）
    local locSide = type(screen) == "string" and screen:match("^loc:(%a+)$") or nil
    if locSide then
        local notes = {
            string.format("%s当前控制地点合计：%s 点", ledger.sideName(locSide),
                tostring(state[locSide].loc or 0)),
            "7.2：只有最后一个进入该格的单位所属势力才视为控制；多格地点要控制所有格子",
        }
        local buttons = {
            { value = "vp|locadd:" .. locSide, label = "记入地点点数" },
            { value = "vp|locreset:" .. locSide, label = "这一方地点归零" },
            { value = "vp|back", label = "返回计分总览" },
        }
        return {
            kind = "status", actionId = "vp",
            title = ledger.sideName(locSide) .. "控制地点（专规 7.2）",
            text = "输入框填该地点的胜利点数，再点「记入地点点数」",
            notes = notes, buttons = buttons, side = locSide, input = true,
            panel_height = phasePanelHeight(notes, buttons),
        }
    end

    -- 子屏：选胜利条件表（剧本 id → 8.2/9.2/… 那张表）
    if screen == "table" then
        local notes = {}
        local current = self:vpTableKey()
        notes[#notes + 1] = current and ("当前：按 " .. tostring(current) .. " 查表")
            or "还没选表：净差只算不查档"
        local buttons = {}
        local ids = {}
        for id in pairs(self.victory.SCENARIO_TABLE or {}) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local entry = self.victory.table(self.victory.SCENARIO_TABLE[id]) or {}
            buttons[#buttons + 1] = {
                value = "vp|tableset:" .. id,
                label = tostring(entry.label or id) .. "（" .. tostring(entry.rule or "?") .. "）",
            }
        end
        buttons[#buttons + 1] = { value = "vp|back", label = "返回计分总览" }
        return {
            kind = "status", actionId = "vp", title = "选择胜利条件表（7.0 末段）",
            text = "净差按所选的剧本表查档", notes = notes, buttons = buttons, side = nil,
            panel_height = phasePanelHeight(notes, buttons),
        }
    end

    -- 总览：双方 VP、净差、分项、档位
    local notes = {}
    for _, side in ipairs(ledger.SIDES) do
        for _, line in ipairs(ledger.lines(state, side)) do
            notes[#notes + 1] = line
        end
    end
    local key = self:vpTableKey()
    local grade = key and type(self.victory) == "table" and self.victory.grade(key, net) or nil
    if self.vpAutoResult and self.vpAutoResult.ok then
        notes[#notes + 1] = string.format(
            "自动段：按盘面 %d 个实例重算，已损 %s 点兵力（特殊部队未归类 %d 组，见各方损失屏）",
            self.vpAutoResult.counted or 0, tostring(self.vpAutoResult.lossTotal or 0),
            (function()
                local n = 0
                for _, side in ipairs(ledger.SIDES) do
                    for _ in pairs((self.vpAutoResult.deferred or {})[side] or {}) do n = n + 1 end
                end
                return n
            end)())
    else
        notes[#notes + 1] = "自动段：还没按盘面重算（点「按盘面重算损失（自动）」）"
    end
    if grade then
        notes[#notes + 1] = string.format("按 %s（%s）：%s", grade.table_label, grade.rule, grade.label)
        if grade.overlap then
            notes[#notes + 1] = "原文此处数值同时落在：" .. table.concat(grade.overlap, "、")
                .. "（照抄未改，由玩家按 7.6 定）"
        end
    else
        notes[#notes + 1] = "未指定剧本：只算净差，不查档（点「选择胜利条件表」）"
    end
    local buttons = {
        { value = "vp|loss:FR", label = "法军记损失" },
        { value = "vp|loss:RU", label = "俄军记损失" },
        { value = "vp|auto", label = "按盘面重算损失（自动）" },
        { value = "vp|loc:FR", label = "法军地点＋" },
        { value = "vp|loc:RU", label = "俄军地点＋" },
        { value = "vp|table", label = "选择胜利条件表" },
        { value = "vp|clear", label = "清零（管理员）" },
        { value = "vp|close", label = "返回阶段条" },
    }
    return {
        kind = "status", actionId = "vp", title = "胜利点数（专规 7.0）",
        text = string.format("法军 %s / 俄军 %s · 净差 %s（正为法军领先）",
            tostring(ledger.round1(fr)), tostring(ledger.round1(ru)), tostring(ledger.round1(net))),
        notes = notes, buttons = buttons, side = nil,
        panel_height = phasePanelHeight(notes, buttons),
    }
end

-- 计分页的按钮：全部走 vp| 前缀，没有活动动作，直接重画阶段条上的这一屏。
function M:vpCommand(event)
    local value = tostring(event.value or "")
    local ledger = self.vpLedger
    if type(ledger) ~= "table" or type(self.vp) ~= "table" then
        return fail("vp ledger not enabled")
    end
    if value == "vp|open" then
        self.vpOpen = true
        self.vpScreen = nil
        -- 打开就按盘面重算一次：玩家的损失本来就在盘面上，别让他一项项手敲。
        self:vpAuto()
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "vp|close" then
        self.vpOpen = nil
        self.vpScreen = nil
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "vp|back" then
        self.vpScreen = nil
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "vp|auto" then
        local res = self:vpAuto()
        if res.ok ~= true then
            self:_broadcast("计分：读不到盘面编制（" .. tostring(res.reason or "?") .. "），自动记账跳过")
            return fail(tostring(res.reason or "auto_failed"), { panel = self:showPhase() })
        end
        self:_log("vp.auto", { counted = res.counted, skipped = res.skipped,
            noUnit = res.noUnit, lossTotal = res.lossTotal })
        self:_broadcast(string.format("计分：按盘面重算，%d 个实例已损 %s 点兵力（自动段已更新，手录保留）",
            res.counted or 0, tostring(res.lossTotal or 0)))
        return { ok = true, status = "ok", auto = res, panel = self:showPhase() }
    end
    if value == "vp|autoclear" then
        ledger.clearAuto(self.vp)
        self.vpAutoResult = nil
        self:_log("vp.autoclear", {})
        self:_broadcast("计分：自动段已清空（手录数值保留）")
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "vp|table" then
        self.vpScreen = "table"
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    local pick = value:match("^vp|tableset:(.+)$")
    if pick then
        if type(self.victory) ~= "table" or type(self.victory.SCENARIO_TABLE) ~= "table"
            or self.victory.SCENARIO_TABLE[pick] == nil then
            return fail("unknown victory table " .. tostring(pick))
        end
        self.vpTablePick = pick
        self.vpScreen = nil
        return { ok = true, status = "ok", table = pick, panel = self:showPhase() }
    end
    local lossScreen = value:match("^vp|loss:(%a+)$")
    if lossScreen then
        self.vpScreen = lossScreen
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    -- 栏键含下划线（old_guard / guard_cavalry），只认 %a 会把这两栏判成未知命令。
    local lossAdd = value:match("^vp|loss:(%a+):([%w_]+)$")
    if lossAdd then
        local side, category = value:match("^vp|loss:(%a+):([%w_]+)$")
        local raw = self:_readInput("labInput")
        local result = ledger.addLoss(self.vp, side, category, raw)
        if not result.ok then
            self:_broadcast("计分：" .. tostring(result.reason) .. "（输入框填正数，单位是兵力点数）")
            return fail(result.reason, { panel = self:showPhase() })
        end
        self:_log("vp.loss", { side = side, category = category, points = tonumber(raw),
            half = result.half, weighted = result.weighted })
        self:_broadcast(string.format("计分：%s %s 损失 %s 点（加权合计 %s）",
            ledger.sideName(side), tostring(category), tostring(raw), tostring(result.weighted)))
        return { ok = true, status = "ok", half = result.half, panel = self:showPhase() }
    end
    local locScreen = value:match("^vp|loc:(%a+)$")
    if locScreen then
        self.vpScreen = "loc:" .. locScreen
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    local locAdd = value:match("^vp|locadd:(%a+)$")
    if locAdd then
        local side = locAdd
        local raw = self:_readInput("labInput")
        local result = ledger.addLocation(self.vp, side, raw)
        if not result.ok then
            self:_broadcast("计分：地点点数要填数字")
            return fail(result.reason, { panel = self:showPhase() })
        end
        self:_log("vp.loc", { side = side, points = tonumber(raw), loc = result.loc })
        self:_broadcast(string.format("计分：%s 控制地点合计 %s 点",
            ledger.sideName(side), tostring(result.loc)))
        return { ok = true, status = "ok", loc = result.loc, panel = self:showPhase() }
    end
    local locReset = value:match("^vp|locreset:(%a+)$")
    if locReset then
        if type(self.vp[locReset]) ~= "table" then
            return fail("unknown side " .. tostring(locReset))
        end
        self.vp[locReset].loc = 0
        self:_log("vp.loc_reset", { side = locReset })
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "vp|clear" then
        -- 清零是破坏性操作：只给管理员，避免有人把双方记的分都抹掉。
        if not self:isHostPlayer(event.player_color) then
            return fail("only_host_can_clear_vp", { message = "只有管理员（host）能清零计分" })
        end
        self.vp = ledger.new()
        self:_log("vp.clear", { by = event.player_color })
        self:_broadcast("计分：台账已清零")
        return { ok = true, status = "ok", cleared = true, panel = self:showPhase() }
    end
    return fail("unknown vp command " .. value)
end

-- 军士气等级（通规 20.3）-----------------------------------------------------
--
-- 20.3：按编队统计「被消灭（伤亡/投降）的营 + PGD 的营」，每军落在轨表四档之一，
-- 档位给士气检定的修正；老近卫军（Vielle Garde）单独成编队，等级加算到其它法军编队
-- （20.3.2）。20.3.1：每小时 :40 的重整阶段重算。
--
-- 归属与营等值来自 OOB 派生表（rosterState.units 的 corps / beq），盘面统计只认「该单位
-- 全部可损失实例都打到 0」= 被消灭、规则单位 state = pgd = PGD；玩家还能对某一军手加减。

function M:_moraleReady()
    return type(self.moralePanel) == "table" and type(self.moraleTracks) == "table"
end

-- 按盘面重算一次（计数与查表都重来，手调值保留）。
function M:moraleRecount()
    if not self:_moraleReady() then
        return { ok = false, reason = "morale panel not enabled" }
    end
    local counts = self.moralePanel.countFromBoard(self.rosterState, self.adapter and self.adapter.ruleUnits or nil)
    if counts.ok ~= true then
        return counts
    end
    local report = self.moralePanel.report(self.moraleTracks, counts.counts, { manual = self.moraleManual })
    self.moraleAuto = { counts = counts, report = report }
    -- 辅助卡联动：等级报告一出就把盘面 CORPS 标记移到当前等级框（随损失自动移动）。
    self.moraleMarkerSync = self:_moraleSyncMarkers(report)
    return { ok = report.ok == true, counts = counts, report = report, reason = report.reason }
end

-- 把等级报告同步到盘面标记。需要标记模块与 adapter 的 runtime（getObject/place）。
-- 任一缺失就静默跳过（面板仍可用，只是不动实物），不阻断重算。
function M:_moraleSyncMarkers(report)
    if type(self.moraleMarkers) ~= "table" or type(self.moraleMarkers.sync) ~= "function" then
        return nil
    end
    local runtime = self.adapter and self.adapter.runtime
    if type(runtime) ~= "table" then return nil end
    local ok, res = pcall(self.moraleMarkers.sync, report, runtime)
    if ok and type(res) == "table" then return res end
    return nil
end

-- 某一方的各行（顺序照轨表：法军 I…VIII、青年/老近卫；俄军 II…VIII、民兵）。
function M:_moraleRows(side)
    local rows = {}
    local auto = self.moraleAuto
    local report = type(auto) == "table" and auto.report or nil
    for _, row in ipairs(type(report) == "table" and report.rows or {}) do
        if row.side == side then rows[#rows + 1] = row end
    end
    return rows
end

-- 汇总屏的一行：短到不换行（440 宽约 26 字），明细留给单军屏。
function M:_moraleLine(row)
    local bonus = (row.old_guard_bonus or 0) > 0
        and string.format("（近卫 +%d）", row.old_guard_bonus) or ""
    return string.format("· %s 损 %d · %d 档 · 修正 %+d%s",
        row.corps, row.count, row.level, row.modifier, bonus)
end

function M:_moraleTitle(text, notes, buttons)
    return {
        kind = "status", actionId = "morale", title = "军士气等级（通规 20.3）",
        text = text, notes = notes, buttons = buttons, side = nil,
        panel_height = phasePanelHeight(notes, buttons),
    }
end

-- 屏 1：汇总。15 个军只列数字，手调进下一屏 —— 一屏堆 48 个按钮会把标题和法军那几行
-- 顶到屏幕外（面板高度按行数算，TTS 不滚动）。
function M:_moraleOverview(counts, report)
    local notes = {}
    for _, side in ipairs({ "FR", "RU" }) do
        local rows = self:_moraleRows(side)
        if #rows > 0 then
            notes[#notes + 1] = self.moralePanel.SIDE_NAMES[side] .. "："
            for _, row in ipairs(rows) do notes[#notes + 1] = self:_moraleLine(row) end
        end
    end
    for _, miss in ipairs(report.missing or {}) do
        notes[#notes + 1] = string.format("· %s：查不到档位（%s）",
            tostring(miss.corps or self.moralePanel.SIDE_NAMES[miss.side] or miss.side),
            tostring(miss.reason))
    end
    local text = string.format("按盘面统计 %d 个步兵单位（消灭 %d / PGD %d）",
        counts.units or 0, counts.destroyedUnits or 0, counts.pgdUnits or 0)
    if not report.ok then
        text = "有编队查不到档位：" .. tostring(report.reason)
    end
    local unmatched = report.unmatched or {}
    if (unmatched.units or 0) > 0 then
        text = text .. string.format("；另有 %d 个没有编队归属，未计入（临时编成/整合营，要算就手调）",
            unmatched.units)
    end
    local buttons = {
        { value = "mor|pick:FR", label = "法军手调" },
        { value = "mor|pick:RU", label = "俄军手调" },
        { value = "mor|recount", label = "按盘面重算" },
        { value = "mor|syncmarkers", label = "标记归位" },
        { value = "mor|<", label = "返回阶段条" },
    }
    -- 标记联动状态：重算后已把几个军的 CORPS 标记移到当前等级框（辅助卡↔盘面）。
    local sync = self.moraleMarkerSync
    if type(sync) == "table" then
        notes[#notes + 1] = string.format("· 盘面标记已归位 %d 个军（随损失自动移动）",
            #(sync.moved or {}))
    end
    return self:_moraleTitle(text, notes, buttons)
end

-- 屏 2：一方各军，点军名进手调（≤8 个编队 + 切对方 + 返回）。
function M:_moralePick(side, report)
    local name = self.moralePanel.SIDE_NAMES[side] or side
    local rows = self:_moraleRows(side)
    local notes = {}
    for _, row in ipairs(rows) do notes[#notes + 1] = self:_moraleLine(row) end
    local buttons = {}
    for _, row in ipairs(rows) do
        buttons[#buttons + 1] = { value = "mor|corps:" .. side .. ":" .. row.corps, label = row.corps }
    end
    local other = side == "FR" and "RU" or "FR"
    buttons[#buttons + 1] = { value = "mor|pick:" .. other,
        label = "切到" .. (self.moralePanel.SIDE_NAMES[other] or other) }
    buttons[#buttons + 1] = { value = "mor|overview", label = "返回汇总" }
    local text = string.format("%s：点军名进入手调（已损 ±1 / PGD +1）", name)
    if #rows == 0 then
        text = string.format("%s：图包士气轨里没有这个阵营的行", name)
    elseif type(report) == "table" and not report.ok then
        text = text .. "；有编队查不到档位：" .. tostring(report.reason)
    end
    return self:_moraleTitle(text, notes, buttons)
end

-- 屏 3：单军明细与手调。盘面 / 手调分开显示，PGD 手加不再混进「消灭」。
function M:_moraleSingle(side, corps, report)
    local row = nil
    for _, item in ipairs(self:_moraleRows(side)) do
        if item.corps == corps then row = item end
    end
    if row == nil then
        -- 编队名对不上（旧屏或拼错）：退回该方列表，不报假数。
        self.moraleScreen = side
        return self:_moralePick(side, report)
    end
    local text = string.format(
        "%s：轨表 %d 营；盘面消灭 %d · PGD %d；手调 已损 %+d · PGD %+d → 合计 %d 营 → %d 档，修正 %+d",
        row.corps, row.track_battalions, row.board_destroyed, row.board_pgd,
        row.manual_destroyed, row.manual_pgd, row.count, row.level, row.modifier)
    local notes = {}
    if (row.old_guard_bonus or 0) > 0 then
        notes[#notes + 1] = string.format("20.3.2：老近卫等级 +%d 已加算进来", row.old_guard_bonus)
    end
    notes[#notes + 1] = "20.3.1：重整阶段（每小时 :40）点「按盘面重算」刷新盘面统计"
    notes[#notes + 1] = "20.3 只算步兵营等值；骑兵与炮兵既不计入也不受影响"
    local key = side .. ":" .. corps
    local buttons = {
        { value = "mor|plus:" .. key, label = "已损 +1" },
        { value = "mor|minus:" .. key, label = "已损 −1" },
        { value = "mor|pgd:" .. key, label = "PGD +1" },
        { value = "mor|clearcorps:" .. key, label = "本军手调归零（管理员）" },
        { value = "mor|recount", label = "按盘面重算" },
        { value = "mor|pick:" .. side, label = "返回" },
    }
    return self:_moraleTitle(text, notes, buttons)
end

function M:moraleResult()
    if not self:_moraleReady() then
        return nil
    end
    local auto = self.moraleAuto
    if type(auto) ~= "table" then
        local res = self:moraleRecount()
        auto = self.moraleAuto
        if type(auto) ~= "table" then
            return self:_moraleTitle(
                "读不到盘面编制：" .. tostring(res and res.reason or "?"), {},
                { { value = "mor|<", label = "返回阶段条" } })
        end
    end
    local counts, report = auto.counts, auto.report
    local screen = self.moraleScreen
    if screen == nil or screen == "overview" then
        return self:_moraleOverview(counts, report)
    end
    local side, corps = tostring(screen):match("^(%a+):(.+)$")
    if side and corps then
        return self:_moraleSingle(side, corps, report)
    end
    return self:_moralePick(tostring(screen), report)
end

function M:moraleCommand(event)
    local value = tostring(event.value or "")
    if not self:_moraleReady() then
        return fail("morale panel not enabled")
    end
    if value == "mor|open" then
        self.moraleOpen = true
        self.moraleScreen = "overview"
        -- 打开即按盘面重算一次：玩家的损失本来就在盘面上。
        self:moraleRecount()
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    -- 返回上一层：单军 → 该方列表 → 汇总 → 阶段条。
    if value == "mor|<" or value == "mor|close" then
        local screen = self.moraleScreen
        local side = type(screen) == "string" and screen:match("^(%a+):") or nil
        if side then
            self.moraleScreen = side
        elseif screen == "FR" or screen == "RU" then
            self.moraleScreen = "overview"
        else
            self.moraleOpen = nil
            self.moraleScreen = nil
        end
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "mor|overview" then
        self.moraleScreen = "overview"
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    local pickSide = value:match("^mor|pick:(%a+)$")
    if pickSide then
        self.moraleScreen = pickSide
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "mor|syncmarkers" then
        -- 标记归位：按当前等级报告把盘面 CORPS 标记重新摆到对应等级框（玩家手摆后一键复位）。
        -- 没有报告就先重算一次；只移标记，不改损失。
        local report = self.moraleAuto and self.moraleAuto.report
        if type(report) ~= "table" then
            local res = self:moraleRecount()
            report = res.report
        end
        local sync = self:_moraleSyncMarkers(report)
        self.moraleMarkerSync = sync
        local n = type(sync) == "table" and #(sync.moved or {}) or 0
        self:_broadcast(string.format("军士气：盘面标记已归位 %d 个军", n))
        self.moraleScreen = "overview"
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "mor|recount" then
        local res = self:moraleRecount()
        if res.ok ~= true then
            self:_broadcast("军士气：重算没有全部查表成功（" .. tostring(res.reason or "?") .. "）")
            return fail(tostring(res.reason or "morale_recount_failed"), { panel = self:showPhase() })
        end
        self:_broadcast("军士气：已按盘面重算（手调值保留）")
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "mor|clear" then
        if not self:isHostPlayer(event.player_color) then
            return fail("only_host_can_clear_morale", { message = "只有管理员（host）能把手调归零" })
        end
        self.moraleManual = {}
        self:moraleRecount()
        self:_log("morale.clear", { by = event.player_color })
        self:_broadcast("军士气：手调值已归零")
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    -- 单军：mor|<op>:<side>:<corps>（编队名带空格，所以 side 与 corps 分开解）。
    local op, side, corps = value:match("^mor|(%a+):(%a+):(.+)$")
    if op then
        if op == "corps" then
            self.moraleScreen = side .. ":" .. corps
            return { ok = true, status = "ok", panel = self:showPhase() }
        end
        if op == "clearcorps" then
            if not self:isHostPlayer(event.player_color) then
                return fail("only_host_can_clear_morale", { message = "只有管理员（host）能把手调归零" })
            end
            self.moraleManual[self.moralePanel.manualKey(side, corps)] = nil
            self:moraleRecount()
            self:_log("morale.clear", { side = side, corps = corps, by = event.player_color })
            self:_broadcast(string.format("军士气：%s 手调值已归零", corps))
            return { ok = true, status = "ok", panel = self:showPhase() }
        end
        if op == "plus" or op == "minus" or op == "pgd" then
            local key = self.moralePanel.manualKey(side, corps)
            local cell = self.moraleManual[key]
            if type(cell) ~= "table" then cell = { destroyed = 0, pgd = 0 } end
            if op == "pgd" then
                -- PGD 手加：记在 PGD 一格，不动「消灭」；玩家自己摆的 PGD 贴片程序认不全时用。
                cell = { destroyed = cell.destroyed or 0, pgd = (cell.pgd or 0) + 1 }
            else
                local step = op == "plus" and 1 or -1
                cell = { destroyed = (cell.destroyed or 0) + step, pgd = cell.pgd or 0 }
            end
            self.moraleManual[key] = cell
            local res = self:moraleRecount()
            self:_log("morale.manual", { key = key, destroyed = cell.destroyed, pgd = cell.pgd })
            self:_broadcast(string.format("军士气：%s %s 手调 已损 %+d / PGD %+d",
                corps, self.moralePanel.SIDE_NAMES[side] or side, cell.destroyed, cell.pgd))
            return { ok = res.ok == true, status = "ok", manual = cell, panel = self:showPhase() }
        end
    end
    return fail("unknown morale command " .. value)
end

function M:_nextPhaseName(phase)
    local flow = self.turnFlow
    if type(flow) ~= "table" or type(flow.PHASES) ~= "table" then
        return "下一阶段"
    end
    for index, name in ipairs(flow.PHASES) do
        if name == phase then
            if index < #flow.PHASES then
                return flow.phaseName(flow.PHASES[index + 1])
            end
            return "下一回合"
        end
    end
    return "下一阶段"
end

-- 常驻阶段条：只在没有待答动作时显示，免得把阵型/射击面板顶掉。
function M:refreshMovementPrompt()
    local move=self.adapter and self.adapter.action
    local pending=move and move.rulePending
    if not self.current and pending and pending.reason=="reaction_or_morale_pending"
        and (move.status=="declared" or move.status=="moving") and self.movementPrompt then
        local shown=self:presentReactionPending(move.guids[1],pending)
        if shown.ok and not shown.noop then return shown end
    end
    self.reactionPrompt=nil
end

function M:showPhase()
    local reaction=self:refreshMovementPrompt()
    if reaction then return reaction end
    local result = self:phaseResult()
    if result == nil then
        return { ok = true, noop = true, reason = "turn flow not enabled" }
    end
    if self.current then
        return { ok = true, noop = true, reason = "action panel active" }
    end
    local opts = { panelId = M.PANEL_ID }
    -- 抽签确定了先动方时，阶段条按该方分色，和行动面板的作答方配色保持一致。
    if result.side ~= nil then
        opts.color = self:colorForSide(result.side)
    end
    local rendered = self.panel.render(result, opts)
    local setRes = self:_setXml(rendered.xml)
    if not setRes.ok then
        return fail("ui write failed: " .. tostring(setRes.reason or "setXml"))
    end
    local showRes = self:_show(rendered.panelId or M.PANEL_ID)
    if not showRes.ok then
        return fail("ui show failed: " .. tostring(showRes.reason or "show"))
    end
    self.buttonData = {}
    for _, record in ipairs(rendered.buttonData or {}) do
        self.buttonData[record.id] = record.value
    end
    self.lastPanel = {
        xml = rendered.xml,
        result = result,
        buttons = rendered.buttons,
        buttonData = self.buttonData,
        panelId = rendered.panelId or M.PANEL_ID,
    }
    self.panelVisible = true
    return { ok = true, xml = rendered.xml, result = result, buttons = rendered.buttons }
end

-- 抽取杯：玩家从「MU判定袋」里把物件拖出来＝抽签（通规 5.3.11 / 8.9）。
-- TTS 的 onObjectLeaveContainer(container, object) 只给容器与物件，没有玩家颜色；
-- 物件还在手上时 held_by_color 能读到抽取方，读不到就留空，面板按"未识别先动方"显示，
-- 由玩家自己按原文处理"抽出该签的一方首先移动"。
function M:onObjectLeftContainer(container, object)
    -- 有东西离开容器（抽签、从袋里拿标记）：盘面上的物件集合变了，姿态标记扫描缓存作废。
    self._postureMarkerCache = nil
    -- TTS 传进来的 container / object 是 userdata，不能用 type(...)=="table" 判，
    -- 否则实机上一个都不放行（与下面 _cupHasSigns 的口径一致）。只挡空值。
    if type(self.chitFlow) ~= "table" or container == nil or object == nil then
        return nil
    end
    local cupName, pieceName, holder
    pcall(function()
        cupName = objectName(container)
        pieceName = objectName(object)
        holder = object.held_by_color
    end)
    if not self.chitFlow.isCup(cupName) then
        return nil
    end
    -- 8.9：一张签代表的行动全部做完，才抽下一个。上一个没结算就抽，物理上拦不住，
    -- 但要说清楚，不能让玩家以为程序认了两张签。
    local previous = nil
    if type(self.chitState) == "table" and self.chitState.done ~= true then
        previous = self.chitFlow.describe(self.chitState)
    end
    local sign = self.chitFlow.signOf(pieceName)
    local side = self:resolvePlayerSide(holder, {})
    local cupGuid = nil
    pcall(function() cupGuid = container.guid end)
    local chit = {
        sign = sign,
        mu = sign == nil,
        name = pieceName,
        side = side,
        player = holder,
        cup_guid = cupGuid,
        turn = type(self.turnState) == "table" and self.turnState.turn or nil,
        phase = type(self.turnState) == "table" and self.turnState.phase or nil,
    }
    self.chitState = chit
    self:_log("chit.draw", {
        sign = chit.sign, mu = chit.mu, name = chit.name, side = side, player = holder,
        turn = chit.turn, previous_unfinished = previous,
    })
    local text = self.chitFlow.describe(chit) or ("机动节：抽到 " .. tostring(pieceName))
    if previous then
        text = text .. "（上一张签还没结算，已按新签处理）"
    end
    self:_broadcast("抽取杯：" .. text)
    if type(self.current) ~= "table" then
        self:showPhase()
    end
    return { ok = true, status = "ok", chit = deepcopy(chit), text = text, previous = previous }
end

-- 玩家点「该签完成」：这张签的行动做完了，回到等待抽下一张（8.9）。
function M:finishChit(playerColor)
    if type(self.chitState) ~= "table" then
        return fail("no_action_chit")
    end
    if self.chitState.done then
        return fail("action_chit_already_finished")
    end
    local label = type(self.chitFlow) == "table" and self.chitFlow.describe(self.chitState) or nil
    local cupGuid = self.chitState.cup_guid
    self.chitState.done = true
    self.chitState.finished_by = playerColor
    self:_log("chit.finish", { sign = self.chitState.sign, mu = self.chitState.mu,
        turn = self.chitState.turn, player = playerColor })
    self.chitState = nil
    -- 8.9：一张做完再抽下一张；袋里已经没有行动签了＝机动节抽签结束，自动进下一阶段。
    -- 查不到容器（旧档、手摆盘面）就只提示、不推进，绝不猜。
    local remaining = self:_cupHasSigns(cupGuid)
    if remaining == false and type(self.turnState) == "table" and type(self.current) ~= "table" then
        local advanced = self:advancePhase(playerColor)
        if advanced and advanced.ok then
            self:_broadcast("抽取杯：" .. tostring(label or "该签已结算") .. "——行动签已抽完，进入下一阶段")
            return { ok = true, status = "ok", label = label, advanced = true,
                phase = advanced.phase, panel = advanced.panel }
        end
        -- 推进被拒（例如剧本已结束）：先把拒因说清楚再刷新面板，
        -- 不能先播"进入下一阶段"、再静默停在原阶段。
        local refused = advanced and advanced.reason or "未知原因"
        self:_broadcast("抽取杯：" .. tostring(label or "该签已结算")
            .. "——行动签已抽完，但阶段推进被拒（" .. tostring(refused) .. "），阶段未变")
        local shown = self:showPhase()
        return { ok = true, status = "ok", label = label, advanced = false,
            advance_reason = advanced and advanced.reason or nil, panel = shown }
    end
    self:_broadcast("抽取杯：" .. tostring(label or "该签已结算") .. "——可以抽下一张")
    local shown = nil
    if type(self.current) ~= "table" then
        shown = self:showPhase()
    end
    return { ok = true, status = "ok", label = label, panel = shown, remaining_signs = remaining }
end

function M:isHostPlayer(playerColor)
    if playerColor == nil then
        return false
    end
    local rt = self.runtime
    if type(rt) == "table" and type(rt.isHost) == "function" then
        local ok, res = pcall(rt.isHost, playerColor)
        return ok and res == true
    end
    return false
end

-- 抽取杯里还剩几张行动签。查不到容器（旧档、手摆盘面）返回 nil——不猜，绝不因为查不到就自动推进。
function M:_cupSignCount(cupGuid)
    if type(cupGuid) ~= "string" or type(self.chitFlow) ~= "table" then
        return nil
    end
    local rt = self.runtime
    local get = type(rt) == "table" and rt.getObject or nil
    if type(get) ~= "function" then
        return nil
    end
    local okCup, cup = pcall(get, cupGuid)
    -- TTS 的物件是 userdata，不能用 type(...)=="table" 判。
    if not okCup or cup == nil then
        return nil
    end
    local okList, list = pcall(function() return cup.getObjects() end)
    if not okList or type(list) ~= "table" then
        return nil
    end
    local count = 0
    for _, obj in ipairs(list) do
        if self.chitFlow.signOf(objectName(obj)) then
            count = count + 1
        end
    end
    return count
end

-- 抽取杯里还剩不剩行动签。返回 true/false；查不到容器就返回 nil。
function M:_cupHasSigns(cupGuid)
    local count = self:_cupSignCount(cupGuid)
    if count == nil then
        return nil
    end
    return count > 0
end

-- 管理员手动设定阶段（7.0）：只对阶段指针，不结算阶段末。
function M:setPhase(playerColor, phase)
    if type(self.turnState) ~= "table" or type(self.turnFlow) ~= "table" then
        return fail("turn flow not enabled")
    end
    if not self:isHostPlayer(playerColor) then
        return fail("only_host_can_set_phase", { message = "只有管理员（host）能手动设定阶段" })
    end
    if type(self.current) == "table" then
        return fail("action panel pending")
    end
    if self.adapter and self.adapter.pendingRuleMove and self.adapter:pendingRuleMove() then
        return fail("move_pending")
    end
    local res = self.turnFlow.setPhase(self.turnModule, self.turnState, phase)
    if res == nil or res.ok == false then
        return fail(tostring((res or {}).reason or "phase not set"), res)
    end
    self.phasePick = nil
    self:_log("turn.set_phase", {
        player = playerColor, previous = res.previous, phase = res.phase,
        from_setup = res.from_setup, turn = self.turnState.turn,
    })
    self:_broadcast(string.format("回合流程：管理员把阶段设为%s", tostring(res.phase_name or res.phase)))
    local shown = self:showPhase()
    return { ok = true, status = "ok", phase = res, panel = shown, label = res.label }
end

-- 抽签事件不带玩家颜色，抽出来才发现认不出先动方时由玩家点一下（法军/俄军）。
function M:setChitSide(playerColor, side)
    if type(self.chitState) ~= "table" then
        return fail("no_action_chit")
    end
    if side ~= "FR" and side ~= "RU" then
        return fail("unknown_side")
    end
    -- 已经能按颜色认人的玩家只许点自己那一方，别把对手的先动权改掉。
    local byColor = self:resolvePlayerSide(playerColor, {})
    if byColor ~= nil and byColor ~= side then
        return fail("not_your_side")
    end
    self.chitState.side = side
    self.chitState.side_by = playerColor
    self:_log("chit.side", { side = side, sign = self.chitState.sign, mu = self.chitState.mu,
        turn = self.chitState.turn, player = playerColor })
    local label = type(self.chitFlow) == "table" and self.chitFlow.describe(self.chitState) or nil
    self:_broadcast("抽取杯：" .. tostring(label or ("先动方：" .. side)))
    local shown = nil
    if type(self.current) ~= "table" then
        shown = self:showPhase()
    end
    return { ok = true, status = "ok", side = side, label = label, panel = shown }
end

-- 玩家点"推进阶段"：阶段末的固定收尾交给 turn_flow 与各流程，这里只落状态、
-- 记日志、刷新面板。规则没给"本阶段做完"的自动判据，所以推进一定是玩家发起。
function M:advancePhase(playerColor)
    if self.assaultDesk then return fail("请先完成或取消突击") end
    if type(self.turnState) ~= "table" or type(self.turnFlow) ~= "table" then
        return fail("turn flow not enabled")
    end
    if self.current then
        return fail("action panel pending")
    end
    local adapter = self.adapter
    local moving = adapter and adapter._actionActive and adapter:_actionActive()
    -- 最后一张签常仍在玩家手里，只有拿着移动中的算子才会妨碍收尾。
    local holdingMover = false
    if moving and adapter.held then
        for _,guid in ipairs(adapter:_actionGuids(moving)) do
            if guid == adapter.held.guid then holdingMover = true end
        end
    end
    if moving and (moving.status == "interrupted" or holdingMover
        or (moving.rulePending and moving.rulePending.reason=="reaction_or_morale_pending")) then
        self:_broadcast("请先放下算子并完成待处理的移动反应")
        return fail("move_pending")
    end
    local previousTurn = self.turnState.turn
    local res = self.turnFlow.advance(self.turnModule, self.turnState)
    if res == nil or res.ok == false then
        return fail(tostring((res or {}).reason or "phase advance rejected"), res)
    end
    if moving then
        adapter:finishMove()
        adapter:_clearReach()
    end
    -- 13.1.1：只在回合号实际递增时发放新配额。切阶段、初设、剧本末回合均不触发。
    if previousTurn and self.turnState.turn > previousTurn and self.opts.movementAllowance then
        local unresolved = 0
        for _, unit in pairs(self.units) do
            if not unit.removed and unit.remaining_mp ~= nil then
                local base = unit.printed_movement or unit.printed_mp or unit.mp
                local simple = (not unit.readiness or unit.readiness == "ready")
                    and not unit.charge_active and not unit.charge_flipped and not unit.in_assault
                local budget = simple and self.opts.movementAllowance({printed_mp=base, state=unit.state})
                if budget and budget.status == "ok" then
                    unit.remaining_mp = budget.allowance
                else
                    unresolved = unresolved + 1
                end
            end
        end
        if unresolved > 0 then
            self:_broadcast(tostring(unresolved) .. " 枚算子有特殊状态或移动力数据不足，未刷新 MP，请核对后再移动")
        end
    end
    self.phasePick = nil
    self:_log("turn.phase", {
        player = playerColor,
        turn = self.turnState.turn,
        phase = self.turnState.phase,
        setup = self.turnState.setup == true,
        events = res.events,
        label = res.label,
    })
    self:_broadcast("回合流程：" .. tostring(res.label or ""))
    local shown = self:showPhase()
    return { ok = true, status = "ok", phase = res, panel = shown, label = res.label }
end

-- 回合流程（通规 7.0–7.6）结束 -------------------------------------------------

function M:_computeResult()
    if not self.current then
        return nil
    end
    if self.current.kind == "violation" then
        return self.session.violationResult(self.current.violation)
    end
    return self.session.result(self.current.action)
end

function M:renderCurrent()
    if not self.current then
        return fail("no active panel")
    end
    local result = self:_computeResult()
    if not result then
        return fail("no panel result")
    end
    -- 18.5 / 18.5.1：把本轮确认的炮兵将领显示在面板上（协调者与印面加成），
    -- 不改动作答语义；将领由宣布射击时的 coordination.generals 指定。
    local batch = self.fireBatch
    if type(result) == "table" and type(batch) == "table" and batch.stage == "open"
            and type(batch.coordination) == "table"
            and type(batch.coordination.generals) == "table" and #batch.coordination.generals > 0 then
        local parts = {}
        for _, commander in ipairs(batch.coordination.generals) do
            local label = tostring(commander.name or commander.unit_id or "将领")
            if commander.artillery_bonus ~= nil then
                label = label .. " +" .. tostring(commander.artillery_bonus)
            end
            if commander.special_artillery == true then
                label = label .. "（炮兵军官）"
            end
            parts[#parts + 1] = label
        end
        result.notes = { "炮兵将领：" .. table.concat(parts, "、") }
    end
    local record=self.current.action and self.current.action.rule_commit
    if self.assaultDesk and record and record.request and record.request.id==self.assaultDesk.id then
        local q,r=record.request,record.result
        local notes={}
        if q.dice then notes[#notes+1]="骰点 "..q.dice end
        if r.passed~=nil then notes[#notes+1]=r.passed and "通过" or "未通过" end
        if q.resistance_die and r.passed then
            notes[#notes+1]="防御骰 "..q.resistance_die.."，左移 "..r.defensive_shift.." 列"
        end
        if r.exchange then
            -- Exchange fields count losses inflicted by each shooter.
            notes[#notes+1]="攻方损失 "..r.exchange.defender_losses.."，守方损失 "..r.exchange.attacker_losses
        end
        if r.code then notes[#notes+1]="战果 "..r.code end
        if #notes>0 then result.notes={table.concat(notes," · ")} end
    end
    if record and record.move_step and record.request and record.request.dice and record.result then
        local r=record.result
        local text="骰点 "..tostring(record.request.dice)
        if record.kind=="opportunity_shot" then
            text=text.." · 有效火力 "..tostring(r.power.effective_value).." 对防御 "..tostring(r.defense)
                .." · 损失 "..tostring(r.shot.effects.losses).." · 移动单位剩余 "..tostring(r.remaining)
        elseif record.kind=="leave_zoi_morale" or record.kind=="opportunity_casualty_morale" then
            for _,check in ipairs(r.results or {}) do
                text=text.." · 士气 "..tostring(check.morale).." 修正 "..tostring(check.total_modifier)
                    ..(check.outcome=="pass" and " 通过" or " 失败")
            end
        end
        result.notes={text}
    end
    local color = self:colorForSide(result.side)
    local opts = { color = color, panelId = M.PANEL_ID }
    -- 兼容独立射手指定面板。
    if type(result) == "table" and self.reactionControls ~= nil then
        opts.reaction = self.reactionControls
    end
    local rendered = self.panel.render(result, opts)
    local setRes = self:_setXml(rendered.xml)
    if not setRes.ok then
        return fail("ui write failed: " .. tostring(setRes.reason or "setXml"), {
            result = result,
            rendered = rendered,
        })
    end
    local showRes = self:_show(rendered.panelId or M.PANEL_ID)
    if not showRes.ok then
        return fail("ui show failed: " .. tostring(showRes.reason or "show"), {
            result = result,
            rendered = rendered,
        })
    end
    self.result = result
    -- TTS 的按钮显示 value，所以 value 只能是给人看的标签；动作编码按 id 存在这里，
    -- 点击时再按 button_id 还原（见 onButtonClick）。
    self.buttonData = {}
    for _, record in ipairs(rendered.buttonData or {}) do
        self.buttonData[record.id] = record.value
    end
    self.lastPanel = {
        xml = rendered.xml,
        result = result,
        color = color,
        buttons = rendered.buttons,
        buttonData = self.buttonData,
        panelId = rendered.panelId or M.PANEL_ID,
    }
    self.panelVisible = true
    return {
        ok = true,
        xml = rendered.xml,
        result = result,
        color = color,
        buttons = rendered.buttons,
        panelId = rendered.panelId or M.PANEL_ID,
    }
end

function M:hidePanel()
    self.panelVisible = false
    self:_hide(M.PANEL_ID)
    return { ok = true }
end

function M:present(subject, opts)
    assert(type(subject) == "table", "panel action or violation required")
    opts = type(opts) == "table" and opts or {}
    if self.pendingWriteback and not self.pendingWriteback.complete then
        return fail("pending writeback must be retried before presenting another panel", {
            retry = true,
            writeback = self.pendingWriteback,
        })
    end
    if self.fireBatch and self.fireBatch.pendingMorale then
        return fail("fire morale decision pending")
    end
    local active=self.current and self.current.action
    if active and active.rule_commit and not active.decision then return fail("rule decision pending") end
    if subject.rule_commit then
        if self.ruleReceipts[subject.id] then return fail("rule receipt already applied") end
        if self.current and self.result and self.result.kind~="done" then return fail("other panel decision pending") end
    end
    local isViolation = subject.kind == "over_mp" or subject.kind == "over_stack"
    local action = subject
    if isViolation then
        self.current = {
            kind = "violation",
            violation = subject,
            effects = opts.effects or subject.effects,
            state = opts.state or subject.state,
            violationState = opts.violationState or subject.violationState or opts.state,
        }
    else
        self.current = {
            kind = "action",
            action = subject,
            effects = opts.effects or subject.effects or subject.writeback,
            effectsFunc = opts.effectsFunc or subject.effectsFunc,
        }
    end
    self.result = nil
    local rendered = self:renderCurrent()
    if not rendered.ok then
        return rendered
    end
    return rendered
end

-- Roll recording ----------------------------------------------------------

function M:roll(tens, ones)
    local subject, kind = self:_currentSubject()
    if not subject or kind ~= "action" then
        return fail("no active action for roll")
    end
    local key = subject.id .. "|" .. tostring(subject.step)
    if subject.roll == nil and self.rolls[key] then
        subject.roll = deepcopy(self.rolls[key])
    end
    local res = self.session.roll(subject, tens, ones)
    if res.ok then
        self.rolls[key] = deepcopy(subject.roll)
        if not res.reused then
            self:_log("roll", { actionId = subject.id, step = subject.step,
                raw = subject.roll.raw, tens = tens, ones = ones })
            self:_broadcast(string.format("行动 %s 骰点 %d", tostring(subject.id), subject.roll.raw))
        end
        if self.current and self.current.kind == "action" then
            self.result = self.session.result(subject)
        end
    end
    return res
end

function M:spendAmmo(n)
    local subject, kind = self:_currentSubject()
    if not subject or kind ~= "action" then
        return fail("no active action for ammo")
    end
    return self.session.spendAmmo(subject, n)
end

-- Effects / writeback plan ------------------------------------------------

local UNIT_FIELDS = { "strength", "formation", "facing", "flipped", "ammo", "state", "first_fire_used", "readiness", "charge_flipped", "removed", "remaining_mp", "in_assault", "assault_target", "charge_active", "charge_contact", "charge_targeted", "ammo_status", "cells", "multi_hex", "arrived_seq" }

function M:_effectsForSettle()
    if not self.current then
        return nil
    end
    local effects = self.current.effects
    if type(effects) == "function" then
        local subject = self:_currentSubject()
        local ok, value = pcall(effects, subject, self.result, self)
        if not ok then
            return nil, tostring(value)
        end
        return value
    end
    if type(self.current.effectsFunc) == "function" then
        local subject = self:_currentSubject()
        local ok, value = pcall(self.current.effectsFunc, subject, self.result, self)
        if not ok then
            return nil, tostring(value)
        end
        return value
    end
    return effects
end

function M:_buildPlan(entry)
    local subject, kind = self:_currentSubject()
    if not subject then
        return nil, "no active action"
    end
    local effects, effectErr = nil, nil
    if not entry.noEffects then
        effects, effectErr = self:_effectsForSettle()
    end
    if effectErr then
        return nil, "effects failed: " .. effectErr
    end
    effects = type(effects) == "table" and effects or {}
    -- 固化本次写回实际采用的效果，包括 present 的外部参数和回调计算结果。
    -- 仅保存可序列化的结果，撤销后不再从当时待决的另一行动借用效果。
    if entry.beforeSnapshot and not entry.noEffects then
        local before=entry.beforeSnapshot
        local saved=before.action or before.violation
        if saved then saved.effects=deepcopy(effects) end
    end
    local ops = {}
    local spend = effects.spendAmmo
    if spend == nil and kind == "action" and self.autoSpendAmmo
            and subject.ammo and subject.ammo.locked and subject.ammo.spent > 0 then
        spend = subject.ammo.spent
    end

    local spendApplied = false
    local units = recordList(effects.units or effects.objects, "guid")
    -- 士气状态掉档（good → disorder / pgd）是被动产生的，玩家不该自己去标记
    -- 堆里找贴片；这里按状态变化自动补一条混乱标记，状态恢复时由 remove 回收。
    local autoStateMarkers = {}
    for _, patch in ipairs(units) do
        if type(patch) == "table" then
            local guid = self:_resolveGuid(patch)
            if not guid then
                return nil, "unknown unit target " .. tostring(patch.guid or patch.instance
                    or patch.unitId or patch.unit)
            end
            local before = deepcopy(self.units[guid] or { guid = guid })
            if not before.guid then before.guid = guid end
            local after = deepcopy(before)
            copyFields(after, patch, UNIT_FIELDS)
            local returning=subject.rule_commit and subject.rule_commit.kind=="ammo_return" and subject.rule_commit.guid==guid
            if returning then
                if not self.sharedRuleUnits or before.removed~=true or before.ammo_status~="reinforcement_pending"
                    or patch.removed~=false or patch.ammo_status~="on_board" or patch.hex~=subject.rule_commit.result.hex
                    or not self.adapter or self.adapter.positions[guid]~=nil then return nil,"validated caisson return required" end
                after.hex=patch.hex
            elseif patch.hex~=nil and patch.hex~=before.hex then
                local move=subject.rule_commit and subject.rule_commit.position_moves and subject.rule_commit.position_moves[guid]
                if not self.sharedRuleUnits or not move or move.from~=before.hex or move.to~=patch.hex
                    or not self.adapter or self.adapter.positions[guid]~=before.hex then return nil,"validated rule move required" end
                after.hex=patch.hex
            end
            if self.sharedRuleUnits and patch.strength~=nil then
                if type(patch.strength)~="number" or patch.strength<0 then return nil,"invalid unit strength" end
                after.points=patch.strength
            end
            local delta = patch.ammoDelta
            if delta == nil and patch.ammoSpent ~= nil then
                delta = -patch.ammoSpent
            end
            if delta ~= nil then
                after.ammo = (before.ammo or 0) + delta
            end
            if spend and spend > 0 and not spendApplied and patch.ammo == nil
                    and delta == nil and before.ammo ~= nil then
                after.ammo = before.ammo - spend
                spendApplied = true
            end
            local changes = diffFields(before, after)
            local stateBefore = type(before.state) == "string" and before.state or "good"
            local stateAfter = type(after.state) == "string" and after.state or "good"
            if stateAfter ~= stateBefore and (stateAfter == "disorder" or stateAfter == "pgd") then
                autoStateMarkers[#autoStateMarkers + 1] = {
                    id = "disorder",
                    target = guid,
                    hex = after.hex or before.hex,
                    asset = "disorder",
                    cause = stateAfter,
                }
            end
            if next(changes) ~= nil then
                ops[#ops + 1] = {
                    kind = "unit",
                    guid = guid,
                    before = before,
                    after = after,
                    changes = changes,
                    returnAmmo=returning and deepcopy(subject.rule_commit.offboard_position) or nil,
                    applied = false,
                }
            end
        end
    end

    local markers = effects.markers or {}
    if type(markers) == "table" then
        for _, record in ipairs(recordList(markers.add or markers[1], "id")) do
            if type(record) == "table" then
                local key = markerKey(record)
                local before = deepcopy(self.markers[key])
                if not before or before.present == false then
                    local after = deepcopy(record)
                    after.present = true
                    ops[#ops + 1] = {
                        kind = "marker.add",
                        key = key,
                        record = after,
                        before = before,
                        applied = false,
                    }
                end
            end
        end
        for _, record in ipairs(recordList(markers.remove, "id")) do
            if type(record) == "table" then
                local key = markerKey(record)
                local before = self.markers[key]
                if not before and record.guid then
                    for mk, mv in pairs(self.markers) do
                        if mv.guid == record.guid then
                            key = mk
                            before = mv
                            break
                        end
                    end
                end
                if before and before.present ~= false then
                    local after = deepcopy(before)
                    after.present = false
                    ops[#ops + 1] = {
                        kind = "marker.remove",
                        key = key,
                        record = after,
                        before = deepcopy(before),
                        applied = false,
                    }
                end
            end
        end
    end

    -- 状态掉档产生的混乱标记：位置取单位所在格格心，写回时从无限袋取贴片。
    -- 没注册对应资产（例如纯规则测试环境、或图包缺这枚贴片）时不生成标记 op：
    -- 士气状态本身照样写回，缺的只是盘面贴片，但要记下缺口便于排查。
    local stateMarkerSkipped = 0
    for _, rec in ipairs(autoStateMarkers) do
        local asset = rec.asset
        local haveAsset = (self.runtime and self.runtime.markerAssets and asset
            and self.runtime.markerAssets[asset] ~= nil)
        if not haveAsset then
            stateMarkerSkipped = stateMarkerSkipped + 1
        else
            local key = markerKey(rec)
            local existing = self.markers[key]
            if not existing or existing.present == false then
                local after = deepcopy(rec)
                after.present = true
                local world = self.adapter and self.adapter.worldOfHex and self.adapter:worldOfHex(after.hex)
                if world then
                    after.position = world
                    after.rotation = { x = 0, y = 0, z = 0 }
                end
                ops[#ops + 1] = {
                    kind = "marker.add",
                    key = key,
                    record = after,
                    before = existing,
                    applied = false,
                }
            end
        end
    end
    if stateMarkerSkipped > 0 then
        entry.stateMarkerSkipped = stateMarkerSkipped
    end

    if effects.log then
        entry.message = tostring(effects.log)
    end
    local plannedSpend = effects.spendAmmo
    if plannedSpend == nil and kind == "action" and self.autoSpendAmmo
            and subject.ammo and subject.ammo.locked and subject.ammo.spent > 0 then
        plannedSpend = subject.ammo.spent
    end
    entry.spendAmmo = plannedSpend
    return ops
end

function M:_runOp(op)
    if op.kind == "unit" then
        local eliminating=op.after.removed==true and op.before.removed~=true
        if eliminating then
            if not self.adapter or not self.adapter.checkElimination then return fail("elimination adapter required") end
            local checked
            if op.after.ammo_status=="battery_box" then
                checked=self.adapter:checkAmmoWagonRetirement(op.guid)
            else checked=self.adapter:checkElimination(op.guid,{zero_on_apply=op.after.strength==0 and op.after.points==0}) end
            if not checked.ok then return checked end
        end
        local function multiHexState(st)
            return type(st)=="table" and (st.multi_hex==true
                or (type(st.cells)=="table" and #st.cells>1))
        end
        -- 收拢多格阵型时即使锚点格不变，也要把算子吸回单格格心并清掉跨格记录；
        -- 消灭转换走 checkElimination/forgetEliminatedPosition，绝不能把盘外算子搬回盘面。
        local collapsing=op.after.removed~=true and multiHexState(op.before) and not multiHexState(op.after)
        local relocating=op.before.hex~=op.after.hex or collapsing
        if op.returnAmmo then
            if not self.adapter or self.adapter.positions[op.guid]~=nil then return fail("caisson return origin changed") end
            if not op.returnPlaced then
                local observed=self.adapter:observeAmmoWagonOffboard(op.guid)
                if not observed.ok or math.abs(observed.point.x-op.returnAmmo.x)>0.1 or math.abs(observed.point.z-op.returnAmmo.z)>0.1 then
                    return fail("battery box position changed before return")
                end
            end
            local placed=self.adapter:placeRestoredCounter(op.guid,op.after.hex)
            if not placed.ok then return placed end
            op.returnPlaced=true
        elseif relocating then
            if not self.adapter or self.adapter.positions[op.guid]~=op.before.hex then return fail("rule movement origin changed") end
            local placed=self.adapter:placeRestoredCounter(op.guid,op.after.hex)
            if not placed.ok then return placed end
        end
        local res = self:_applyUnit(op.guid, op.after, op.before, op.changes)
        if not res.ok then
            return res
        end
        self.units[op.guid] = deepcopy(op.after)
        if eliminating then self.adapter:forgetEliminatedPosition(op.guid) end
        if relocating or op.returnAmmo then self.adapter:syncPosition(op.guid,op.after.hex) end
        self:_updateRoster(op.guid, op.after)
        op.applied = true
        return { ok = true }
    elseif op.kind == "marker.add" then
        local res = self:_markerCall("addMarker", "add", op.record)
        if not res.ok then
            return res
        end
        -- 从无限袋取出来的贴片是新物件，把它的 guid 记进标记记录，
        -- 状态恢复时才能按同一枚回收。
        if res.guid then
            op.record.guid = res.guid
        end
        self.markers[op.key] = deepcopy(op.record)
        op.applied = true
        return { ok = true }
    elseif op.kind == "marker.remove" then
        local res = self:_markerCall("removeMarker", "remove", op.record)
        if not res.ok then
            return res
        end
        self.markers[op.key] = deepcopy(op.record)
        op.applied = true
        return { ok = true }
    end
    return fail("unknown writeback operation " .. tostring(op.kind))
end

function M:_captureSnapshot(subject, kind)
    local snapshot = {
        assaultDesk = deepcopy(self.assaultDesk),
        kind = kind,
        units = deepcopy(self.units),
        markers = deepcopy(self.markers),
        logLen = #self.log,
        rosterState = self.rosterState and deepcopy(self.rosterState) or nil,
        violationState = self.current and self.current.violationState
            and deepcopy(self.current.violationState) or nil,
    }
    if kind == "violation" then
        snapshot.violation = deepcopy(subject)
        snapshot.state = deepcopy(self.current.state)
        snapshot.violation.effects = deepcopy(self.current.effects)
    else
        snapshot.action = deepcopy(subject)
    end
    return snapshot
end

function M:_runWriteback(entry)
    entry.attempts = (entry.attempts or 0) + 1
    if not entry.ops then
        local ops, err = self:_buildPlan(entry)
        if err then
            entry.error = err
            entry.ok = false
            entry.complete = false
            return fail(err, { writeback = entry, retry = true })
        end
        entry.ops = ops or {}
    end
    if entry.spendAmmo and not entry.spendRecorded then
        local subject = entry.action or entry.violation
        if subject and entry.kind ~= "violation" then
            self.session.spendAmmo(subject, entry.spendAmmo)
        end
        entry.spendRecorded = true
    end

    local failed = nil
    for _, op in ipairs(entry.ops) do
        if not op.applied then
            local res = self:_runOp(op)
            if not res.ok then
                failed = res
                entry.error = res.reason
                break
            end
        end
    end
    if failed then
        entry.ok = false
        entry.complete = false
        return fail(failed.reason, {
            writeback = entry,
            retry = true,
            preserving_result = true,
        })
    end
    entry.ok = true
    entry.complete = true
    entry.error = nil
    if entry.action and entry.action.rule_commit then
        local record=entry.action.rule_commit
        self.ruleReceipts[entry.action.id]=deepcopy(record)
        local durable=self.ruleReceipts[entry.action.id]
        durable.postExpected={}
        for guid in pairs(record.expected or {}) do durable.postExpected[guid]=deepcopy(self.units[guid]) end
        for _,receiptId in ipairs(record.consumed_receipts or {}) do
            if self.ruleReceipts[receiptId] then self.ruleReceipts[receiptId].used=true end
        end
        if record.kind=="ammo_wagon_retire" and self.fireBatch and self.fireBatch.id==record.fire_batch_id then
            self.fireBatch.ammoRetired=self.fireBatch.ammoRetired or {}
            self.fireBatch.ammoRetired[record.guid]=true
            self.fireBatch.postExpected[record.guid]=deepcopy(self.units[record.guid])
        end
        if record.kind=="fire_displacement" and self.fireBatch and self.fireBatch.id==record.fire_batch_id then
            self.fireBatch.displacements=self.fireBatch.displacements or {}
            self.fireBatch.displacements[record.event_id]=self.fireBatch.displacements[record.event_id] or {}
            self.fireBatch.displacements[record.event_id][record.guid]=deepcopy(record.result)
            self.fireBatch.postExpected[record.guid]=deepcopy(self.units[record.guid])
        end
        if record.kind=="elimination" and record.fire_batch_id and self.fireBatch and self.fireBatch.id==record.fire_batch_id then
            self.fireBatch.eliminations=self.fireBatch.eliminations or {}
            self.fireBatch.eliminations[record.guid]=true
            self.fireBatch.postExpected[record.guid]=deepcopy(self.units[record.guid])
        end
        -- 机会射击（15.7.1.4 混堆靶）与 17.1.4 整堆士气会改写同格其它单位；这些改动已由回执落账，
        -- 批次快照必须跟着更新，否则后续位移会把它当成未登记的漂移。
        if (record.kind=="opportunity_shot" or record.kind=="opportunity_casualty_morale")
            and self.fireBatch and record.fire_batch_id and self.fireBatch.id==record.fire_batch_id
            and type(self.fireBatch.postExpected)=="table" then
            local touched={}
            if record.kind=="opportunity_shot" then
                for _,target in ipairs((record.result and record.result.targets) or {}) do touched[#touched+1]=target.guid end
            else
                for _,entry in ipairs((record.result and record.result.results) or {}) do touched[#touched+1]=entry.id end
            end
            for _,guid in ipairs(touched) do
                if guid and self.units[guid] and self.fireBatch.postExpected[guid] then
                    self.fireBatch.postExpected[guid]=deepcopy(self.units[guid])
                end
            end
        end
    end
    if entry.action and entry.action.fire_phase_id and self.fireBatch
        and self.fireBatch.id==entry.action.fire_phase_id then
        self.fireBatch.stage="applied"
        self.fireBatch.postExpected={}
        self.fireBatch.moraleSettled={}
        self.fireBatch.displacements={}
        self.fireBatch.ammoRetired={}
        for guid in pairs(self.fireBatch.expected) do self.fireBatch.postExpected[guid]=deepcopy(self.units[guid]) end
    end
    if entry.action and entry.action.fire_morale and self.fireBatch
        and self.fireBatch.id==entry.action.fire_morale_batch then
        local record=entry.action.fire_morale
        self.fireBatch.moraleSettled=self.fireBatch.moraleSettled or {}
        self.fireBatch.moraleSettled[record.event_id]=deepcopy(record)
        for _,guid in ipairs(record.guids or {record.guid}) do self.fireBatch.postExpected[guid]=deepcopy(self.units[guid]) end
        self.fireBatch.pendingMorale=nil
    end
    if not entry.undoRecorded then
        entry.undoRecorded = true
        self.undoStack[#self.undoStack + 1] = {
            actionId = entry.actionId,
            kind = entry.kind,
            before = entry.beforeSnapshot,
            afterUnits = self.sharedRuleUnits and deepcopy(self.units) or nil,
            complete = true,
        }
    end
    self:_log("writeback", {
        actionId = entry.actionId,
        applied = #entry.ops,
        attempts = entry.attempts,
    })
    if entry.message then
        self:_log("result", { actionId = entry.actionId, message = entry.message })
        self:_broadcast(entry.message)
    end
    return { ok = true, applied = #entry.ops, attempts = entry.attempts, writeback = entry }
end

function M:retryWriteback()
    if not self.pendingWriteback then
        return { ok = true, nothingToRetry = true }
    end
    local entry = self.pendingWriteback
    if entry.complete then
        self.pendingWriteback = nil
        return { ok = true, alreadyComplete = true }
    end
    local res = self:_runWriteback(entry)
    if res.ok then
        self.pendingWriteback = nil
    else
        self.pendingWriteback = entry
    end
    self.result = self:_computeResult() or self.result
    return res
end

-- Button callback ---------------------------------------------------------

-- 盘面摆得读不出来时的提示。阵型与朝向都由玩家在盘面上摆出来（标记/翻面/朝向），
-- 所以这里不给"选一个阵型"的选项——只说明按规则该怎么摆，然后让玩家点「重新读取」。
-- 规则：12.4.1 纵队朝格边、12.6.3 横队朝格角、12.10 散兵翻面且朝格角、
-- 5.3.4/12.9.1 方阵放方阵标记、18.2 挂车通用面朝上/放列具体面朝上。
local POSTURE_HINTS = {
    facing_ambiguous = "棋子顶端既不对格边也不对格角：请按阵型转到正对一条格边（纵队/通用阵型/行军队列）或正对一个格角（横队/散兵）",
    facing_vertex_for_edge_formation = "这个阵型要正对一条格边，现在摆在格角上了，请转正",
    facing_edge_for_vertex_formation = "这个阵型要正对一个格角，现在摆在格边上了，请转正",
    rotation_missing = "读不到这枚算子的朝向，请确认它还在盘面上",
    counter_not_flat = "算子被竖起来了：请先把它平放在格内，再按阵型摆朝向",
}

function M:promptUnitState(guid, kind)
    local unit = self.units and self.units[guid] or nil
    if type(unit) ~= "table" then
        return fail("unit not registered: " .. tostring(guid))
    end
    -- 先按当前盘面读一次：读得出来就不需要打扰玩家。
    local read = nil
    if type(self.readPosture) == "function" then
        read = self:readPosture(guid)
    end
    if type(read) == "table" and read.ok == true then
        self.unitStatePrompt = nil
        return { ok = true, kind = "posture_read", guid = guid, formation = read.formation,
            facing = read.facing, declared = false }
    end
    local reason = type(read) == "table" and read.undetermined or "rotation_missing"
    local note = POSTURE_HINTS[reason] or "盘面状态读不出来，请按规则把算子摆正"
    local list = {
        { id = "posture|reread|" .. guid, label = "重新读取盘面阵型" },
    }
    local result = {
        kind = "choice",
        actionId = "阵型",
        step = "请在盘面摆好",
        side = unit.side,
        options = list,
        notes = {
            tostring(unit.instance or guid) .. "：" .. note,
            "摆好之后点下面的按钮，程序按盘面重新判定阵型与朝向并接着走移动。",
        },
    }
    local color = self:colorForSide(unit.side)
    local rendered = self.panel.render(result, { color = color, panelId = M.PANEL_ID })
    local setRes = self:_setXml(rendered.xml)
    if not setRes.ok then
        return fail("ui write failed: " .. tostring(setRes.reason or "setXml"))
    end
    local showRes = self:_show(rendered.panelId or M.PANEL_ID)
    if not showRes.ok then
        return fail("ui show failed: " .. tostring(showRes.reason or "show"))
    end
    self.buttonData = {}
    for _, record in ipairs(rendered.buttonData or {}) do
        self.buttonData[record.id] = record.value
    end
    self.lastPanel = {
        xml = rendered.xml,
        result = result,
        color = color,
        buttons = rendered.buttons,
        buttonData = self.buttonData,
        panelId = rendered.panelId or M.PANEL_ID,
    }
    self.panelVisible = true
    self.unitStatePrompt = { guid = guid, side = unit.side, kind = kind or "posture", reason = reason }
    return { ok = false, kind = "posture_prompt", guid = guid, reason = reason, options = list }
end

function M:promptFormation(guid)
    return self:promptUnitState(guid, "posture")
end

-- 从移动步骤和已提交凭证重建面板，避免读档后沿用旧按钮或旧作答方。
function M:presentReactionPending(guid, checked)
    if self.current or not self.movementPrompt then return fail("reaction not available") end
    local prompt,reason=self:movementPrompt()
    self.reactionPrompt=nil
    if not prompt then
        self:_broadcast(reason or "当前移动反应需要单独核对，尚未结算")
        return fail(reason or "unsupported movement reaction")
    end
    self.unitStatePrompt=nil
    if prompt.ready or prompt.blocked then
        self:_broadcast(prompt.text)
        if prompt.reason=="leave-zone morale failed; no movement" then
            self.adapter:finishMove()
            self.adapter:_clearReach()
        end
        return {ok=true,noop=true}
    end
    local side=prompt.side
    local result = {
        kind="choice", actionId="移动反应", step="结算", side=side,
        options=prompt.options, notes={prompt.text},
    }
    local color = self:colorForSide(side)
    local rendered = self.panel.render(result, { color = color, panelId = M.PANEL_ID })
    local setRes = self:_setXml(rendered.xml)
    if not setRes.ok then
        return fail("ui write failed: " .. tostring(setRes.reason or "setXml"))
    end
    local showRes = self:_show(rendered.panelId or M.PANEL_ID)
    if not showRes.ok then
        return fail("ui show failed: " .. tostring(showRes.reason or "show"))
    end
    self.buttonData = {}
    for _, record in ipairs(rendered.buttonData or {}) do
        self.buttonData[record.id] = record.value
    end
    self.lastPanel = {
        xml = rendered.xml,
        result = result,
        color = color,
        buttons = rendered.buttons,
        buttonData = self.buttonData,
        panelId = rendered.panelId or M.PANEL_ID,
    }
    self.panelVisible = true
    self.reactionPrompt = prompt
    return { ok = true, kind = "reaction_pending", guid = guid }
end

function M:_resolveUnitStateClick(event)
    local prompt = self.unitStatePrompt
    if type(prompt) ~= "table" then
        return nil
    end
    local value = tostring(event.value or "")
    -- 盘面摆好后重读：「重新读取盘面阵型」按钮。
    -- 面板把 option.id 原样当 value（`posture|reread|<guid>`），个别面板会加
    -- `选项名|option:` 前缀，所以从子串起匹配，两种写法都认。
    local rereadGuid = value:match("posture|reread|([%w_%.%-]+)$")
    if rereadGuid then
        if rereadGuid ~= prompt.guid then
            return nil
        end
        local auth = self:authorizeClick(prompt.side, event)
        if not auth.ok then
            return auth
        end
        self.unitStatePrompt = nil
        local res = self:refreshPosture(rereadGuid, event.player_color)
        if type(res) ~= "table" or res.ok ~= true then
            -- 还是读不出来：把面板换成新原因接着提示，别静默丢掉。
            local again = self:promptUnitState(rereadGuid, "posture")
            return {
                ok = false,
                kind = "posture_still_undetermined",
                guid = rereadGuid,
                reason = type(res) == "table" and res.undetermined or nil,
                prompt = again,
            }
        end
        self:_hide(M.PANEL_ID)
        self.panelVisible = false
        return {
            ok = true,
            kind = "posture_read",
            guid = rereadGuid,
            formation = res.formation,
            facing = res.facing,
            flipped = res.flipped,
            assumed = res.assumed,
            declared = res.declared == true,
            actionId = res.actionId,
        }
    end
    return nil
end

-- 射击节（15.5）实机入口 -------------------------------------------------------
-- 界面画在常驻阶段条这一屏里（fire_board 状态机在 tts/global.lua）：
--   点「射击节（15.5）」→ 点己方算子选射手、点敌方堆叠指定 → 双方确认 → 同时结算
--   → 脚本代掷逐发骰并统一结算/落实（逐项掷骰屏只在自动这一步没跑通时兜底）
--   → 战后收尾屏：必需士气检定按钮同样由脚本代掷，只剩零兵力移除/弹药车撤回要动手。

function M:_fireEntryReady()
    return type(self.fireBoardDispatch) == "function"
end

function M:_fireSideName(side)
    if side == "FR" then return "法军" end
    if side == "RU" then return "俄军" end
    return tostring(side)
end

-- 指定屏：读 fire_board 状态机摘要，画成一屏。
function M:fireBoardResult()
    if not self:_fireEntryReady() then
        self.fireBoardOpen = nil
        return nil
    end
    local ok, summary = pcall(self.fireBoardDispatch, "board_summary")
    if not ok or type(summary) ~= "table" or summary.open ~= true then
        self.fireBoardOpen = nil
        return nil
    end
    local notes, buttons, counts = {}, {}, {}
    for _, side in ipairs(summary.order or {}) do
        local bucket = summary.sides[side] or {}
        counts[#counts + 1] = string.format("%s %d 项（%s）", self:_fireSideName(side), #(bucket.shots or {}),
            bucket.confirmed and "已确认" or "指定中")
        for i, shot in ipairs(bucket.shots or {}) do
            notes[#notes + 1] = string.format("%s %d. %s → %s", self:_fireSideName(side), i,
                tostring(shot.shooter), tostring(shot.target))
        end
    end
    if #notes == 1 then
        notes[2] = "先点己方算子选射手，再点敌方堆叠指定目标（15.5.2 同一目标格只指定一次）"
    end
    if type(summary.pending) == "table" then
        notes[#notes + 1] = string.format("%s 已选射手 %s，请点敌方目标格",
            self:_fireSideName(summary.pending.side), tostring(summary.pending.shooter))
    end
    if summary.message ~= nil then notes[#notes + 1] = tostring(summary.message) end
    if self.fireBoardNote then notes[#notes + 1] = tostring(self.fireBoardNote) end
    if #notes == 0 then
        notes[1] = "先点己方算子选射手，再点敌方堆叠指定目标（15.5.2 同一目标格只指定一次）"
    end
    local ready = true
    for _, side in ipairs(summary.order or {}) do
        local bucket = summary.sides[side] or {}
        buttons[#buttons + 1] = { value = "fire|confirm:" .. side,
            label = self:_fireSideName(side) .. (bucket.confirmed and "取消确认" or "确认") }
        buttons[#buttons + 1] = { value = "fire|clear:" .. side,
            label = "撤" .. self:_fireSideName(side) .. "上一项" }
        if not bucket.confirmed then ready = false end
    end
    if ready then
        buttons[#buttons + 1] = { value = "fire|settle", label = "同时结算（15.5）" }
    end
    buttons[#buttons + 1] = { value = "fire|close", label = "关闭射击节" }
    return {
        kind = "status", actionId = "fireboard", title = "射击节（15.5）",
        text = #counts > 0 and table.concat(counts, " · ") or "双方指定射击",
        notes = notes, buttons = buttons, panel_height = phasePanelHeight(notes, buttons),
    }
end

-- 列出已声明但还没掷骰的射手（batch.declared 的别名键去过重）。
function M:firePendingShots()
    local batch = self.fireBatch
    if type(batch) ~= "table" or batch.stage ~= "open" then return nil end
    local seen, keys = {}, {}
    for key, d in pairs(batch.declared or {}) do
        if type(d) == "table" and type(key) == "string"
            and not key:find("@", 1, true) and not seen[d] then
            seen[d] = true
            keys[#keys + 1] = key
        end
    end
    table.sort(keys)
    local done = {}
    for _, record in ipairs(batch.shots or {}) do
        local req = record.request or {}
        if req.shooter_unit then done[req.shooter_unit] = true end
        for _, guid in ipairs(record.guids or {}) do done[guid] = true end
    end
    local pending = {}
    for _, key in ipairs(keys) do
        if not done[key] then
            local d = batch.declared[key]
            pending[#pending + 1] = { guid = key, side = d.side, target_hex = d.target_hex }
        end
    end
    return pending, #keys, batch
end

-- 逐项掷骰屏：射击环节 stage=="open" 时列出每个待掷骰射手与「结算本环节」按钮。
function M:fireDiceResult()
    if not self:_fireEntryReady() then return nil end
    local batch = self.fireBatch
    if type(batch) ~= "table" or batch.stage ~= "open" then return nil end
    local pending, total = self:firePendingShots()
    pending = pending or {}
    local notes, buttons = {}, {}
    notes[#notes + 1] = "自动掷骰停在本环节：可在输入框手填双骰点数（如 51 或 5,1），再点对应射手的按钮（15.5）"
    for _, item in ipairs(pending) do
        notes[#notes + 1] = string.format("%s %s → %s", self:_fireSideName(item.side),
            tostring(item.guid), tostring(item.target_hex))
        buttons[#buttons + 1] = { value = "fire|roll:" .. tostring(item.guid),
            label = "掷骰 " .. tostring(item.guid) .. " → " .. tostring(item.target_hex) }
    end
    if #pending == 0 then
        notes[#notes + 1] = "所有射击均已掷骰，点下方按钮统一结算伤亡与士气"
        buttons[#buttons + 1] = { value = "fire|present", label = "结算本环节（伤亡/士气）" }
    else
        notes[#notes + 1] = string.format("已掷 %d / %d 项", #(batch.shots or {}), total or 0)
    end
    if self.fireBoardNote then notes[#notes + 1] = tostring(self.fireBoardNote) end
    buttons[#buttons + 1] = { value = "fire|cancel", label = "取消本环节" }
    return {
        kind = "status", actionId = "firedice", title = "射击节（15.5）· 逐项掷骰",
        text = "射击环节 " .. tostring(batch.id), notes = notes, buttons = buttons,
        -- 逐项掷骰要玩家手填双骰点数：面板必须带输入框（labInput）。
        input = true,
        panel_height = phasePanelHeight(notes, buttons),
    }
end

function M:_fireUnitLabel(guid)
    local st = self.units and self.units[guid]
    local unitId = st and st.unitId
    local roster = self.rosterState
    local info = unitId and roster and type(roster.units) == "table" and roster.units[unitId] or nil
    local name = type(info) == "table" and info.name or nil
    if type(name) == "string" and name ~= "" then
        return name
    end
    if type(unitId) == "string" and unitId ~= "" then
        return unitId
    end
    return tostring(guid)
end

-- 射击节收尾屏：同时射击的伤亡落实后，逐项列出 outstanding() 还拦着的待办——
-- ① 必需士气事件（点按钮由脚本代掷双骰，按「无额外修正」检定）；② 零兵力待移除
-- （把算子拖到盘外后点按钮）；③ 弹药耗尽的完整弹药车待撤回炮连栏（18.14.1，同样先拖到盘外）；
-- ④ 整堆士气部分通过/部分失败产生的位移待办（20.1.1，暂无面板入口，只列出来说明卡在哪）。
-- 全部清掉后本屏退场，阶段条恢复「射击节（15.5）」可开新环节。
-- 20.1.1 战后位移（11.1.5 / 13.2.4）：按本批次找已登记的拟位移提案（11.1.5.1 机会反应）。
function M:_fireDisplaceProposal(eventId, guid)
    local batch = self.fireBatch
    if type(batch) ~= "table" then return nil, nil end
    for id, record in pairs(self.ruleReceipts or {}) do
        if type(record) == "table" and record.kind == "fire_displacement_proposal"
            and record.fire_batch_id == batch.id and record.event_id == eventId
            and record.guid == guid then
            return id, record
        end
    end
    return nil, nil
end

-- 战后位移方向选择屏（13.2.4）：多个候选目的格时由玩家点一格，再走同一条位移链路。
-- 会话态（self.fireDisplaceChoice）不入存档：读档后从收尾屏再点一次「位移」即可。
function M:fireDisplaceChoiceResult()
    local choice = self.fireDisplaceChoice
    if type(choice) ~= "table" then return nil end
    local batch = self.fireBatch
    if type(batch) ~= "table" or batch.stage ~= "applied" then
        self.fireDisplaceChoice = nil
        return nil
    end
    local st = (batch.postExpected and batch.postExpected[choice.guid])
        or (batch.expected and batch.expected[choice.guid])
        or (self.units and self.units[choice.guid])
        or {}
    local notes, buttons = {}, {}
    notes[#notes + 1] = string.format("%s %s：按 13.2.4 撤退优先级选目的格（位移一格，保持朝向与阵型）",
        self:_fireSideName(st.side or "?"), self:_fireUnitLabel(choice.guid))
    for _, option in ipairs(choice.options or {}) do
        local hex = type(option) == "table" and tostring(option.next_hex or "") or ""
        if hex ~= "" then
            local detail = {}
            if option.cost ~= nil then detail[#detail + 1] = "代价 " .. tostring(option.cost) end
            if option.next_dist ~= nil then detail[#detail + 1] = "离敌 " .. tostring(option.next_dist) .. " 格" end
            if option.farther then detail[#detail + 1] = "更远" end
            notes[#notes + 1] = "可选 " .. hex
                .. (#detail > 0 and ("（" .. table.concat(detail, "，") .. "）") or "")
            buttons[#buttons + 1] = {
                value = "fire|displace_to:" .. tostring(choice.event_id) .. "|" .. tostring(choice.guid) .. "|" .. hex,
                label = "位移至 " .. hex,
            }
        end
    end
    if self.fireBoardNote then notes[#notes + 1] = tostring(self.fireBoardNote) end
    buttons[#buttons + 1] = { value = "fire|displace_back", label = "返回" }
    return {
        kind = "status", actionId = "firefollowup", title = "射击节（15.5）· 战后位移方向",
        text = string.format("待位移 %s：选方向", self:_fireUnitLabel(choice.guid)),
        notes = notes, buttons = buttons,
        panel_height = phasePanelHeight(notes, buttons),
    }
end

function M:fireFollowupsResult()
    if not self:_fireEntryReady() then return nil end
    local batch = self.fireBatch
    if type(batch) ~= "table" or batch.stage ~= "applied" or type(batch.final) ~= "table" then return nil end
    local follow = batch.final.followups
    if type(follow) ~= "table" then return nil end
    local eliminated = batch.eliminations or {}
    local pending, settledCount = {}, 0
    for _, check in ipairs(follow.morale or {}) do
        local allGone = #(check.check_units or {}) > 0
        for _, guid in ipairs(check.check_units or {}) do
            if not eliminated[guid] then allGone = false end
        end
        if check.required and not allGone then
            if batch.moraleSettled and batch.moraleSettled[check.event_id] then
                settledCount = settledCount + 1
            else
                pending[#pending + 1] = check
            end
        end
    end
    -- 零兵力待移除：伤亡落实后 strength 归零的单位，必须把实体算子拖到盘外再确认移除。
    local elimPending = {}
    for _, guid in ipairs(batch.final.elimination_required or {}) do
        if not eliminated[guid] then elimPending[#elimPending + 1] = guid end
    end
    -- 弹药耗尽的完整弹药车待撤回炮连栏（18.14.1）：同样先把算子拖到盘外，再确认。
    local retirePending = {}
    for _, guid in ipairs(batch.final.ammo_exhausted or {}) do
        local st = batch.expected and batch.expected[guid]
        if st and (st.arm or st.kind) == "caisson"
            and not (batch.ammoRetired and batch.ammoRetired[guid]) then
            retirePending[#retirePending + 1] = guid
        end
    end
    if #pending == 0 and #elimPending == 0 and #retirePending == 0 then
        -- 20.1.1：整堆士气检定部分通过/部分失败 → 失败单位按 11.1.5 / 13.2.4 位移一格。
        -- 面板入口：本屏点「位移」由 firePhaseDispatch("displace") 按盘面影响区域推进；
        -- 离开影响区域（11.1.5.1）时先提出拟位移，防守方在本屏放弃机会反应（10.1.3）
        -- 或自行提交机会射击；未登记 displacements 前 outstanding() 会一直拦着下一环节。
        local displacePending = {}
        for _, record in pairs(batch.moraleSettled or {}) do
            for _, guid in ipairs((record.result and record.result.displace) or {}) do
                local done = batch.displacements and batch.displacements[record.event_id]
                    and batch.displacements[record.event_id][guid]
                if not done then
                    displacePending[#displacePending + 1] = { event_id = record.event_id, guid = guid }
                end
            end
        end
        if #displacePending == 0 then return nil end
        table.sort(displacePending, function(a, b)
            if a.event_id ~= b.event_id then return tostring(a.event_id) < tostring(b.event_id) end
            return tostring(a.guid) < tostring(b.guid)
        end)
        local function displacedState(guid)
            return (batch.postExpected and batch.postExpected[guid])
                or (batch.expected and batch.expected[guid])
                or (self.units and self.units[guid])
                or {}
        end
        local dNotes, dBtns = {}, {}
        dNotes[#dNotes + 1] = "战后位移（20.1.1 整堆士气部分通过/部分失败）：点单位按钮，按 11.1.5 / 13.2.4 位移一格（保持朝向与阵型）；离开敌方影响区域时按 11.1.5.1 交防守方决定"
        for _, item in ipairs(displacePending) do
            local st = displacedState(item.guid)
            local label = self:_fireUnitLabel(item.guid)
            local sideName = self:_fireSideName(st.side or "?")
            local proposalId, proposal = self:_fireDisplaceProposal(item.event_id, item.guid)
            local declined = proposalId and self.ruleReceipts[proposalId:gsub("%-proposal$", "-decline")] or nil
            if proposal and proposal.used ~= true and not declined then
                local result = type(proposal.result) == "table" and proposal.result or {}
                local reactionSide = result.reaction_side
                local reactionName = self:_fireSideName(reactionSide or "?")
                dNotes[#dNotes + 1] = string.format("%s %s：拟位移至 %s，等待%s决定机会反应（11.1.5.1 / 10.1.3）",
                    sideName, label, tostring(result.to or "?"), reactionName)
                dBtns[#dBtns + 1] = {
                    value = "fire|displace_decline:" .. tostring(item.event_id) .. "|" .. tostring(item.guid),
                    label = reactionName .. "放弃机会反应 " .. label,
                }
            elseif declined then
                dNotes[#dNotes + 1] = string.format("%s %s：机会反应已放弃，再点「位移」完成位移（%s）",
                    sideName, label, tostring(item.event_id))
                dBtns[#dBtns + 1] = {
                    value = "fire|displace:" .. tostring(item.event_id) .. "|" .. tostring(item.guid),
                    label = "位移 " .. label,
                }
            else
                dNotes[#dNotes + 1] = string.format("%s %s：待位移（%s）",
                    sideName, label, tostring(item.event_id))
                dBtns[#dBtns + 1] = {
                    value = "fire|displace:" .. tostring(item.event_id) .. "|" .. tostring(item.guid),
                    label = "位移 " .. label,
                }
            end
        end
        if self.fireBoardNote then dNotes[#dNotes + 1] = tostring(self.fireBoardNote) end
        dBtns[#dBtns + 1] = { value = "turn|undo", label = "撤销上一步" }
        return {
            kind = "status", actionId = "firefollowup", title = "射击节（15.5）· 战后收尾",
            text = string.format("待位移 %d 项", #displacePending), notes = dNotes, buttons = dBtns,
            panel_height = phasePanelHeight(dNotes, dBtns),
        }
    end
    local function followState(guid)
        return (batch.postExpected and batch.postExpected[guid])
            or (batch.expected and batch.expected[guid])
            or (self.units and self.units[guid])
            or {}
    end
    local notes, buttons = {}, {}
    if #pending > 0 then
        notes[#notes + 1] = "点对应单位的按钮：脚本代掷双骰，按无额外修正检定；有额外修正请用 LAB.presentFireMorale 提交"
        for _, check in ipairs(pending) do
            local top = check.check_units[1]
            local st = followState(top)
            local label = self:_fireUnitLabel(top)
            notes[#notes + 1] = string.format("%s %s：待掷骰（%s）",
                self:_fireSideName(st.side or "?"), label, tostring(check.event_id))
            buttons[#buttons + 1] = { value = "fire|morale:" .. tostring(check.event_id),
                label = "检定 " .. label }
        end
        if settledCount > 0 then
            notes[#notes + 1] = string.format("已检定 %d 项", settledCount)
        end
    end
    if #elimPending > 0 then
        notes[#notes + 1] = "零兵力移除：先把算子拖到盘外，再点对应按钮确认移除（不销毁实体）"
        for _, guid in ipairs(elimPending) do
            local st = followState(guid)
            local label = self:_fireUnitLabel(guid)
            notes[#notes + 1] = string.format("%s %s：兵力 0，待移除", self:_fireSideName(st.side or "?"), label)
            buttons[#buttons + 1] = { value = "fire|eliminate:" .. guid, label = "移除 " .. label }
        end
    end
    if #retirePending > 0 then
        notes[#notes + 1] = "弹药耗尽：把完整弹药车拖到本方炮连栏（盘外），再点对应按钮撤回（18.14.1）"
        for _, guid in ipairs(retirePending) do
            local st = followState(guid)
            local label = self:_fireUnitLabel(guid)
            notes[#notes + 1] = string.format("%s %s：弹药耗尽，待撤回炮连栏", self:_fireSideName(st.side or "?"), label)
            buttons[#buttons + 1] = { value = "fire|retire_caisson:" .. guid, label = "撤回 " .. label }
        end
    end
    if self.fireBoardNote then notes[#notes + 1] = tostring(self.fireBoardNote) end
    local parts = {}
    if #pending > 0 then parts[#parts + 1] = string.format("待检定 %d 项", #pending) end
    if #elimPending > 0 then parts[#parts + 1] = string.format("待移除 %d 个", #elimPending) end
    if #retirePending > 0 then parts[#parts + 1] = string.format("待撤回弹药车 %d 辆", #retirePending) end
    return {
        kind = "status", actionId = "firefollowup", title = "射击节（15.5）· 战后收尾",
        text = table.concat(parts, " · "), notes = notes, buttons = buttons,
        panel_height = phasePanelHeight(notes, buttons),
    }
end

-- 射击节脚本代掷（15.5）--------------------------------------------------------
--
-- 口径（2026-12-26）：双方玩家各自指定射击并确认后，自「同时结算」起骰子全由脚本
-- 代掷，一路把射击相关检定跑完——逐发双骰 → 统一结算伤亡/弹药/首发 → 自动落实 →
-- 逐个必需战后士气事件代掷并落实。只剩两类要玩家在盘面动手的收尾（零兵力移除、
-- 弹药耗尽弹药车撤回）留在收尾屏；任何一步没通过就停下并把原因写回面板，剩下的
-- 仍可按原手填屏兜底继续（不吞错）。

-- 代掷双骰：默认 math.random(1,6) 两颗；测试可用 self.fireRollDice(context) 注入
-- 51 / "51" / {tens,ones}。context 标明这一掷是什么（"shot:<guid>" / "morale:<event>"）。
function M:_fireRollDice(context)
    local value
    if type(self.fireRollDice) == "function" then
        value = self.fireRollDice(context)
    else
        value = { math.random(1, 6), math.random(1, 6) }
    end
    local tens, ones
    if type(value) == "table" then
        tens, ones = tonumber(value[1] or value.tens), tonumber(value[2] or value.ones)
    elseif type(value) == "number" then
        tens, ones = math.floor(value / 10), value % 10
    elseif type(value) == "string" then
        local raw = value:gsub("%s+", "")
        if raw:match("^%d,%d$") then
            tens, ones = tonumber(raw:sub(1, 1)), tonumber(raw:sub(3, 3))
        elseif raw:match("^%d%d$") then
            tens, ones = tonumber(raw:sub(1, 1)), tonumber(raw:sub(2, 2))
        end
    end
    if not tens or not ones or tens < 1 or tens > 6 or ones < 1 or ones > 6 then
        return nil
    end
    return math.floor(tens), math.floor(ones)
end

-- 收尾屏待掷骰的必需士气事件（与 fireFollowupsResult 同一口径）：跳过已消灭单位的
-- 事件和已结算的事件，按 follow.morale 原序取第一个。
function M:_nextPendingFireMorale()
    local batch = self.fireBatch
    if type(batch) ~= "table" or batch.stage ~= "applied" or type(batch.final) ~= "table" then return nil end
    local follow = batch.final.followups
    if type(follow) ~= "table" then return nil end
    local eliminated = batch.eliminations or {}
    for _, check in ipairs(follow.morale or {}) do
        local allGone = #(check.check_units or {}) > 0
        for _, guid in ipairs(check.check_units or {}) do
            if not eliminated[guid] then allGone = false end
        end
        if check.required and not allGone
                and not (batch.moraleSettled and batch.moraleSettled[check.event_id]) then
            return check
        end
    end
    return nil
end

-- 把当前挂着的射击节动作落实并收屏：走玩家点击同一条 onButtonClick 链路（快照校验、
-- 写回、撤销记录都照旧），所以脚本落实和手点落实的账完全一致。返回 true 或失败原因串。
function M:_fireAutoSettleCurrent()
    local subject, kind = self:_currentSubject()
    if kind ~= "action" or type(subject) ~= "table" then
        return "no_fire_action_pending"
    end
    local color = self:colorForSide(subject.side)
    local applied = self:onButtonClick(color, tostring(subject.id) .. "|option:apply")
    if type(applied) ~= "table" or not applied.ok then
        return "apply:" .. tostring(applied and applied.reason or "unknown")
    end
    if self.pendingWriteback and not self.pendingWriteback.complete then
        return "writeback:" .. tostring(applied.writeback and applied.writeback.reason or "unknown")
    end
    local acked = self:onButtonClick(color, tostring(subject.id) .. "|ack:ack")
    if type(acked) ~= "table" or not acked.ok then
        return "ack:" .. tostring(acked and acked.reason or "unknown")
    end
    return true
end

-- 战后士气检定的一句摘要（方、单位名、骰点、结果）；找不到事件时退回只写骰点。
function M:_fireMoraleLine(eventId, text, result)
    local batch = self.fireBatch
    local check = nil
    for _, item in ipairs((batch and batch.final and batch.final.followups
        and batch.final.followups.morale) or {}) do
        if item.event_id == eventId then check = item break end
    end
    local top = check and check.check_units and check.check_units[1] or nil
    local state = (top and ((batch.postExpected and batch.postExpected[top])
        or (batch.expected and batch.expected[top])
        or (self.units and self.units[top]))) or {}
    local line = string.format("%s %s 战后士气：骰 %s",
        self:_fireSideName(state.side or "FR"), top and self:_fireUnitLabel(top) or tostring(eventId), tostring(text))
    local outcome = type(result) == "table" and type(result.results) == "table" and result.results[1] or nil
    if type(outcome) == "table" then
        line = line .. "（" .. tostring(outcome.outcome or "?")
        if outcome.next_state then line = line .. "→" .. tostring(outcome.next_state) end
        line = line .. "）"
    end
    return line
end

-- 同时结算后的全自动结算：逐发掷骰 → 统一结算 → 自动落实 → 逐个必需士气事件代掷并落实。
-- 成功返回 {ok=true, lines={...}, text="…"}；失败返回 {ok=false, reason=…} 并停在失败
-- 时所在的那一步（已掷的骰与已落实的结果都保留在批次与撤销栈里）。
function M:_fireAutoResolve(actorColor)
    local batch = self.fireBatch
    if type(batch) ~= "table" or batch.stage ~= "open" then
        return fail("no_open_fire_phase")
    end
    local lines = {}
    -- ① 逐发射击骰：每个待掷骰射手/炮组一颗双骰（15.5）。
    for _ = 1, 256 do
        local pending = self:firePendingShots()
        if not pending or #pending == 0 then break end
        local item = pending[1]
        local side = item.side or "FR"
        local color = self:colorForSide(side) or actorColor
        local tens, ones = self:_fireRollDice("shot:" .. tostring(item.guid))
        if not tens then return fail("dice_roll_failed", { step = "roll", guid = item.guid, lines = lines }) end
        local text = tostring(tens) .. tostring(ones)
        local res = self.fireBoardDispatch("roll", item.guid, color, text)
        if type(res) ~= "table" or not res.ok then
            return fail("roll:" .. tostring(res and res.reason or "unknown"),
                { step = "roll", guid = item.guid, lines = lines })
        end
        local info = type(res.result) == "table" and res.result or {}
        local effects = type(info.effects) == "table" and info.effects or {}
        local line = string.format("%s %s → %s：骰 %s", self:_fireSideName(side),
            self:_fireUnitLabel(item.guid), tostring(item.target_hex), text)
        if type(info.firepower) == "number" and type(info.defense) == "number" then
            line = line .. string.format("（火力 %d : 防御 %d", math.floor(info.firepower), math.floor(info.defense))
            if type(effects.losses) == "number" then
                line = line .. "，损失 " .. tostring(effects.losses)
            end
            line = line .. "）"
        end
        lines[#lines + 1] = line
    end
    -- ② 统一结算：发出伤亡/弹药/首发的落实动作并立刻落实。
    local presented = self.fireBoardDispatch("present", nil, actorColor)
    if type(presented) ~= "table" or not presented.ok then
        return fail("present:" .. tostring(presented and presented.reason or "unknown"), { step = "present", lines = lines })
    end
    local settled = self:_fireAutoSettleCurrent()
    if settled ~= true then
        return fail(tostring(settled), { step = "apply", lines = lines })
    end
    -- ③ 逐个必需战后士气事件：脚本代掷双骰，按面板口径（无额外修正）检定并落实。
    for _ = 1, 256 do
        local check = self:_nextPendingFireMorale()
        if not check then break end
        local top = check.check_units[1]
        local state = (batch.postExpected and batch.postExpected[top])
            or (batch.expected and batch.expected[top])
            or (self.units and self.units[top]) or {}
        local side = state.side or "FR"
        local color = self:colorForSide(side) or actorColor
        local tens, ones = self:_fireRollDice("morale:" .. tostring(check.event_id))
        if not tens then
            return fail("dice_roll_failed", { step = "morale", event_id = check.event_id, lines = lines })
        end
        local text = tostring(tens) .. tostring(ones)
        local res = self.fireBoardDispatch("morale", check.event_id, color, text)
        if type(res) ~= "table" or not res.ok then
            return fail("morale:" .. tostring(res and res.reason or "unknown"),
                { step = "morale", event_id = check.event_id, lines = lines })
        end
        local line = self:_fireMoraleLine(check.event_id, text, res.result)
        lines[#lines + 1] = line
        local done = self:_fireAutoSettleCurrent()
        if done ~= true then
            return fail(tostring(done), { step = "morale_apply", event_id = check.event_id, lines = lines })
        end
    end
    local text = "射击节（15.5）自动结算：" .. (#lines > 0 and table.concat(lines, "；") or "本环节无射击")
    return { ok = true, lines = lines, text = text }
end

-- fire| 按钮分发：open / close / confirm:XX / clear:XX / settle / roll:<guid> / present / cancel
-- 以及收尾屏上的 morale:<event> / eliminate:<guid> / retire_caisson:<guid>。
function M:fireCommand(event)
    local value = tostring(event.value or "")
    if not self:_fireEntryReady() then return fail("fire phase entry not enabled") end
    local function refresh()
        return { ok = true, status = "ok", panel = self:showPhase() }
    end
    if value == "fire|open" then
        local state = self.turnState
        if type(state) == "table" and type(state.phase) == "string" and state.phase ~= "fire" then
            return fail("fire_phase_only", { message = "射击节（15.5）只在火力战阶段开放" })
        end
        if type(self.fireBatch) == "table" and self.fireBatch.stage == "open" then
            -- 已有进行中的射击环节：直接显示掷骰屏。
            self.fireBoardOpen = nil
            self.fireDisplaceChoice = nil
            return refresh()
        end
        local opened = self.fireBoardDispatch("board_open", nil, event.player_color)
        if type(opened) ~= "table" or not opened.ok then
            return fail(tostring(opened and opened.reason or "fire_board_open_failed"))
        end
        self.fireBoardOpen = true
        self.fireBoardNote = nil
        self.fireDisplaceChoice = nil
        self:_log("fire.board_open", { by = event.player_color })
        self:_broadcast("射击节（15.5）：点己方算子选射手，再点敌方堆叠指定目标")
        return refresh()
    end
    if value == "fire|close" then
        self.fireBoardDispatch("board_close")
        self.fireBoardOpen = nil
        self.fireBoardNote = nil
        return refresh()
    end
    if value == "fire|settle" then
        local res = self.fireBoardDispatch("board_settle", nil, event.player_color)
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "结算未通过：" .. reason
            self:_broadcast("射击节（15.5）结算未通过：" .. reason)
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardOpen = nil
        self.fireBoardNote = nil
        self.fireDisplaceChoice = nil
        self:_log("fire.board_settle", { id = res.id or res.phase_id or res.batch or nil })
        -- 双方已确认：脚本代掷射击骰并把射击相关检定一路跑完；没跑完就停在失败那一步，
        -- 原因写回面板（剩余待办仍可按手填屏兜底继续）。
        local auto = self:_fireAutoResolve(event.player_color)
        if type(auto) ~= "table" or not auto.ok then
            local reason = tostring(auto and auto.reason or "unknown")
            self.fireBoardNote = "自动结算未完成：" .. reason
            self:_broadcast("射击节（15.5）：自动结算未完成（" .. reason .. "），可在面板按提示继续")
            return fail(self.fireBoardNote, { panel = self:showPhase(), auto = auto })
        end
        self.fireBoardNote = nil
        self:_broadcast(auto.text)
        return { ok = true, status = "ok", auto = auto, panel = self:showPhase() }
    end
    local rollGuid = value:match("^fire|roll:(.+)$")
    if rollGuid then
        local input = self:_readInput("labInput")
        local res = self.fireBoardDispatch("roll", rollGuid, event.player_color, input)
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "掷骰未通过：" .. reason
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardNote = nil
        return refresh()
    end
    local moraleEvent = value:match("^fire|morale:(.+)$")
    if moraleEvent then
        -- 收尾屏上的士气检定按钮：脚本代掷双骰（不再让玩家从输入框填点数）。
        local tens, ones = self:_fireRollDice("morale:" .. moraleEvent)
        if not tens then
            self.fireBoardNote = "士气检定未通过：dice_roll_failed"
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        local res = self.fireBoardDispatch("morale", moraleEvent, event.player_color, tostring(tens) .. tostring(ones))
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "士气检定未通过：" .. reason
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        -- 掷完直接落实并收屏，和自动链路一致，玩家不用再点「落实/知道了」。
        local applied = self:_fireAutoSettleCurrent()
        if applied ~= true then
            self.fireBoardNote = "士气检定未通过：" .. tostring(applied)
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardNote = nil
        local line = self:_fireMoraleLine(moraleEvent, tostring(tens) .. tostring(ones), res.result)
        self:_broadcast("射击节（15.5）" .. line)
        return { ok = true, status = "ok", morale = res.result, line = line, panel = self:showPhase() }
    end
    if value == "fire|present" then
        local res = self.fireBoardDispatch("present", nil, event.player_color)
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "统一结算未通过：" .. reason
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardNote = nil
        return res
    end
    local eliminateGuid = value:match("^fire|eliminate:(.+)$")
    if eliminateGuid then
        local res = self.fireBoardDispatch("eliminate", eliminateGuid, event.player_color)
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "零兵力移除未通过：" .. reason
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardNote = nil
        return res
    end
    local retireGuid = value:match("^fire|retire_caisson:(.+)$")
    if retireGuid then
        local res = self.fireBoardDispatch("caisson_retire", retireGuid, event.player_color)
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "弹药车撤回未通过：" .. reason
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardNote = nil
        return res
    end
    if value == "fire|displace_back" then
        -- 位移方向选择屏的「返回」：回到收尾屏（没有改动任何状态）。
        self.fireDisplaceChoice = nil
        self.fireBoardNote = nil
        return refresh()
    end
    local displaceToRaw = value:match("^fire|displace_to:(.+)$")
    local displaceRaw = (not displaceToRaw) and value:match("^fire|displace:(.+)$") or nil
    if displaceRaw or displaceToRaw then
        -- 收尾屏的战后位移（20.1.1 / 11.1.5 / 13.2.4）：事件号里可能带 "|"，
        -- 所以一律从右往左拆字段：displace_to 多一段目的格（从右剥），余下都是 event_id|guid。
        local remainder, cmd, to = displaceRaw, "displace", nil
        if displaceToRaw then
            local rest, hex = displaceToRaw:match("^(.*)|([^|]+)$")
            remainder, cmd, to = rest, "displace_to", hex
        end
        local eventId, guid = nil, nil
        if remainder then
            eventId, guid = remainder:match("^(.*)|([^|]+)$")
        end
        if not eventId or eventId == "" or not guid or guid == "" then
            self.fireBoardNote = "位移未通过：displacement_target_invalid"
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireDisplaceChoice = nil
        local res = self.fireBoardDispatch(cmd, eventId .. "|" .. guid, event.player_color, to)
        if type(res) == "table" and res.ok then
            self.fireBoardNote = nil
            return res
        end
        local reason = tostring(res and res.reason or "unknown")
        local detail = type(res) == "table" and type(res.detail) == "table" and res.detail or res
        if (reason == "retreat_choice_required" or reason == "invalid_retreat_choice")
            and type(detail) == "table" and type(detail.options) == "table" and #detail.options > 0 then
            -- 多个候选目的格（13.2.4）：出方向选择屏，选完再交同一条位移链路。
            local options = {}
            for _, option in ipairs(detail.options) do
                if type(option) == "table" and type(option.next_hex) == "string" then
                    options[#options + 1] = option
                end
            end
            if #options > 0 then
                self.fireBoardNote = nil
                self.fireDisplaceChoice = { event_id = eventId, guid = guid, options = options }
                return { ok = false, status = "retreat_choice", reason = reason, panel = self:showPhase() }
            end
        end
        self.fireBoardNote = "位移未通过：" .. reason
        self:_broadcast("射击节（15.5）位移未通过：" .. reason)
        return fail(self.fireBoardNote, { panel = self:showPhase() })
    end
    local displaceDeclineRaw = value:match("^fire|displace_decline:(.+)$")
    if displaceDeclineRaw then
        local eventId, guid = displaceDeclineRaw:match("^(.*)|([^|]+)$")
        if not eventId or eventId == "" or not guid or guid == "" then
            self.fireBoardNote = "放弃机会反应未通过：displacement_target_invalid"
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        local res = self.fireBoardDispatch("displace_decline", eventId .. "|" .. guid, event.player_color)
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "放弃机会反应未通过：" .. reason
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardNote = nil
        self:_broadcast("射击节（15.5）：防守方放弃本次位移触发的机会反应（11.1.5.1 / 10.1.3）")
        return res
    end
    if value == "fire|cancel" then
        self.fireBoardDispatch("cancel")
        self.fireBoardNote = nil
        self.fireDisplaceChoice = nil
        self:_broadcast("射击节（15.5）：已取消本环节")
        return refresh()
    end
    if value:match("^fire|confirm:") or value:match("^fire|clear:") then
        local res = self.fireBoardDispatch("board_click", value, event.player_color)
        if type(res) ~= "table" or not res.ok then
            local reason = tostring(res and res.reason or "unknown")
            self.fireBoardNote = "操作未通过：" .. reason
            return fail(self.fireBoardNote, { panel = self:showPhase() })
        end
        self.fireBoardNote = nil
        return refresh()
    end
    return fail("unknown fire command " .. value)
end

function M:onButtonClick(playerColor, value, buttonId)
    local event = normalizeEvent(playerColor, value, buttonId)
    -- 面板按钮的 value 是给人看的标签，真实动作编码在 present 时按 id 存过；
    -- 不含 "|" 的值一定不是编码，按 id 还原回来。
    if type(event.value) == "string" and not event.value:find("|", 1, true)
        and event.button_id and self.buttonData then
        local data = self.buttonData[event.button_id]
        if data then event.value = data end
    end
    local token,choice=tostring(event.value):match("^moveLimit|(%d+)|(%a+)$")
    if token then
        local c=self.adapter and self.adapter.limitChoice
        if not c or self.current or self.pendingWriteback then return fail("当前无法确认移动") end
        local auth=self:authorizeClick(c.request.side,event)
        if not auth.ok then return auth end
        local result=self.adapter:answerMoveLimit(event.player_color,token,choice)
        if not result.ok and result.reason~="reaction_or_morale_pending" then self:_broadcast(result.reason) end
        self:showPhase()
        return result
    end
    if self.assaultUI and tostring(event.value):sub(1,8)=="assault|" then
        return self.assaultUI.click(self,event.player_color,event.value)
    end
    -- 计分页（专规 7.0–7.2）：整块走 vp| 前缀，和回合流程一样是常驻页，没有活动动作。
    if tostring(event.value or ""):sub(1, 3) == "vp|" then
        return self:vpCommand(event)
    end
    -- 军士气等级（通规 20.3）：同样整块走 mor| 前缀。
    if tostring(event.value or ""):sub(1, 4) == "mor|" then
        return self:moraleCommand(event)
    end
    -- 射击节（15.5）实机入口：整块走 fire| 前缀（开指定屏/确认/结算/掷骰/落实）。
    if tostring(event.value or ""):sub(1, 5) == "fire|" then
        return self:fireCommand(event)
    end
    -- 常驻阶段条的"推进阶段"按钮：没有活动动作，直接走回合流程。
    if tostring(event.value or "") == "turn|advance" then
        return self:advancePhase(event.player_color)
    end
    -- 抽取杯的"该签完成"：和回合流程一样是常驻阶段条上的按钮，没有活动动作。
    if tostring(event.value or "") == "chit|finish" then
        return self:finishChit(event.player_color)
    end
    -- 抽出签但认不出先动方时，玩家在阶段条上补点一方。
    local chitSide = tostring(event.value or ""):match("^chit|side:(%u%u)$")
    if chitSide then
        return self:setChitSide(event.player_color, chitSide)
    end
    -- 管理员设定阶段：先开一屏阶段按钮，再按选中的阶段落盘。
    if tostring(event.value or "") == "turn|pick:on" then
        if type(self.turnState) ~= "table" or type(self.turnFlow) ~= "table" then
            return fail("turn flow not enabled")
        end
        if not self:isHostPlayer(event.player_color) then
            return fail("only_host_can_set_phase", { message = "只有管理员（host）能手动设定阶段" })
        end
        self.phasePick = true
        return { ok = true, status = "ok", picking = true, panel = self:showPhase() }
    end
    if tostring(event.value or "") == "turn|pick:off" then
        self.phasePick = nil
        return { ok = true, status = "ok", picking = false, panel = self:showPhase() }
    end
    -- 收起 / 展开常驻阶段条：面板固定屏幕左下角，会挡地图，给玩家一个让位开关（会话态，不入存档）。
    if tostring(event.value or "") == "turn|min" then
        self.panelMin = true
        return { ok = true, status = "ok", minimized = true, panel = self:showPhase() }
    end
    if tostring(event.value or "") == "turn|expand" then
        self.panelMin = nil
        return { ok = true, status = "ok", minimized = false, panel = self:showPhase() }
    end
    -- 撤销上一步：结算写错了要能退回来，否则只能读档。失败原因播报到聊天，面板停在阶段条。
    if tostring(event.value or "") == "turn|undo" then
        local undone = self:undoLast()
        if undone and undone.ok then
            self:_broadcast("已撤销上一步")
            return { ok = true, status = "ok", undone = true, panel = self:showPhase() }
        end
        local reason = undone and tostring(undone.reason or "undo failed") or "undo failed"
        self:_broadcast("撤销失败：" .. reason)
        return fail(reason, { panel = self:showPhase() })
    end
    local setPhaseCmd = tostring(event.value or ""):match("^turn|set:([a-z_]+)$")
    if setPhaseCmd then
        return self:setPhase(event.player_color, setPhaseCmd)
    end
    -- 机会射击提示面板没有活动动作，按钮在这里直接转投全局链路。
    local reactionCmd = tostring(event.value or ""):match("^reaction|([a-z]+)$")
    if reactionCmd then
        if not self.reactionPrompt or self.current then return fail("inactive reaction") end
        local auth = self:authorizeClick(self.reactionPrompt.side, event)
        if not auth.ok then
            return auth
        end
        if type(self.reactionDispatch) ~= "function" then
            return fail("reaction dispatch missing")
        end
        local decision=self.reactionDispatch(reactionCmd, event.player_color)
        if decision.ok then self.reactionPrompt=nil
        else self:_broadcast("移动反应未结算："..tostring(decision.reason)) end
        return decision
    end
    -- 阵型/朝向面板没有动作在跑（拾起阶段就开了），必须先于 no-active-panel 分支处理。
    local stateResult = self:_resolveUnitStateClick(event)
    if stateResult ~= nil then
        return stateResult
    end
    if not self.current then
        return fail("no active panel")
    end
    local subject, kind = self:_currentSubject()
    local auth = self:authorizeClick(subject.side, event)
    if not auth.ok then
        return auth
    end

    if kind=="action" and subject.fire_phase_id and not subject.decision then
        local batch=self.fireBatch
        if not batch or batch.id~=subject.fire_phase_id or batch.stage~="presented" then
            return fail("fire phase panel no longer active")
        end
        if batch.positionSnapshot and not equalValue(batch.positionSnapshot,self.adapter.positions) then return fail("trajectory occupancy changed") end
        for guid,st in pairs(batch.expected or {}) do
            if not equalValue(st,self.units[guid]) then return fail("fire snapshot changed; cancel and redeclare",{guid=guid}) end
            if not self.adapter or not self.adapter.positions or self.adapter.positions[guid]~=st.hex then
                return fail("fire snapshot position changed",{guid=guid})
            end
            local group=(batch.bindingGroups or {})[guid] or {guid}
            local members={}
            for _,id in ipairs(group) do
                if self.adapter.positions[id]~=st.hex then return fail("fire snapshot stack changed",{guid=id}) end
                members[id]=true
            end
            for other,hex in pairs(self.adapter.positions) do
                if not members[other] and hex==st.hex then return fail("fire snapshot stack changed",{guid=guid}) end
            end
        end
    end
    if kind=="action" and subject.fire_morale and not subject.decision then
        local batch=self.fireBatch
        local record=subject.fire_morale
        if not batch or batch.id~=subject.fire_morale_batch or batch.stage~="applied"
            or not equalValue(batch.pendingMorale,record) or not equalValue(self.units[record.guid],record.expected) then
            return fail("fire morale snapshot changed")
        end
        local members={}
        for guid,st in pairs(record.expected_units or {[record.guid]=record.expected}) do
            if not equalValue(self.units[guid],st) or not self.adapter or not self.adapter.positions
                or self.adapter.positions[guid]~=st.hex or st.hex~=record.expected.hex then return fail("fire morale position or state changed",{guid=guid}) end
            members[guid]=true
        end
        for other,hex in pairs(self.adapter.positions) do
            if not members[other] and hex==record.expected.hex then return fail("fire morale stack changed") end
        end
    end
    if kind=="action" and subject.rule_commit and not subject.decision then
        if self.ruleReceipts[subject.id] then return fail("rule receipt already applied") end
        if subject.rule_commit.position_snapshot and (not self.adapter or
            not equalValue(self.adapter.positions,subject.rule_commit.position_snapshot)) then return fail("rule map occupancy changed") end
        if subject.rule_commit.move_step and subject.rule_commit.special_move then
            local pid=subject.rule_commit.special_proposal_id
            local proposal=pid and self.ruleReceipts[pid]
            if not proposal or proposal.used then return fail("special movement proposal no longer pending") end
        elseif subject.rule_commit.move_step then
            local step=subject.rule_commit.move_step
            local move=self.adapter and self.adapter.action
            local pending=move and move.rulePending and move.rulePending.detail
            if not move or move.id~=step.actionId or (move.step or 0)+1~=step.step
                or move.current~=step.from or not pending or not pending.path or pending.path[1]~=step.to
                or not equalValue(pending.opportunity,subject.rule_commit.opportunity)
                or not equalValue(pending.morale_checks,subject.rule_commit.morale_checks) then
                return fail("movement reaction snapshot changed")
            end
        end
        if subject.rule_commit.kind=="fire_displacement" or subject.rule_commit.kind=="fire_displacement_proposal"
            or subject.rule_commit.kind=="fire_displacement_decline" then
            local record=subject.rule_commit
            local batch=self.fireBatch
            if not batch or batch.id~=record.fire_batch_id or batch.stage~="applied"
                or not batch.moraleSettled or not batch.moraleSettled[record.event_id]
                or (batch.displacements and batch.displacements[record.event_id] and batch.displacements[record.event_id][record.guid]) then
                return fail("fire displacement no longer pending")
            end
            if record.kind=="fire_displacement_decline" and not self.ruleReceipts[record.request.proposal_id] then
                return fail("fire displacement proposal no longer pending")
            end
            if record.kind=="fire_displacement" and record.result.opportunity_declined and not self.ruleReceipts[subject.id.."-decline"] then
                return fail("fire displacement decline no longer valid")
            end
        end
        if subject.rule_commit.kind=="ammo_return" then
            local record=subject.rule_commit
            local observed=self.adapter:observeAmmoWagonOffboard(record.guid)
            if not observed.ok or math.abs(observed.point.x-record.offboard_position.x)>0.1 or math.abs(observed.point.z-record.offboard_position.z)>0.1 then
                return fail("battery box position changed before confirmation")
            end
            for other,hex in pairs(self.adapter.positions) do if hex==record.result.hex then return fail("reinforcement station no longer empty",{guid=other}) end end
        end
        if subject.rule_commit.kind=="ammo_wagon_retire" then
            local record=subject.rule_commit
            if not self.fireBatch or self.fireBatch.id~=record.fire_batch_id or self.fireBatch.stage~="applied"
                or (self.fireBatch.ammoRetired and self.fireBatch.ammoRetired[record.guid]) then return fail("caisson retirement no longer pending") end
            local checked=self.adapter:checkAmmoWagonRetirement(record.guid)
            if not checked.ok then return checked end
        end
        if subject.rule_commit.kind=="elimination" then
            local checked=self.adapter:checkElimination(subject.rule_commit.guid)
            if not checked.ok then return checked end
        end
        for guid,st in pairs(subject.rule_commit.expected or {}) do
            if not equalValue(self.units[guid],st) then return fail("rule snapshot changed",{guid=guid}) end
            local offboard=st.removed==true and (subject.rule_commit.kind=="ammo_resupply" and st.ammo_status=="battery_box"
                or subject.rule_commit.kind=="ammo_return" and st.ammo_status=="reinforcement_pending")
            if not self.adapter or not self.adapter.positions or (offboard and self.adapter.positions[guid]~=nil)
                or (not offboard and self.adapter.positions[guid]~=st.hex) then
                return fail("rule position changed",{guid=guid})
            end
        end
    end
    local rawValue = tostring(event.value or "")
    local dispatchEvent = {
        name = event.name or M.CALLBACK,
        value = event.value,
        side = subject.side,
        answer = event.answer,
        reason = event.reason,
    }
    if dispatchEvent.answer == nil and rawValue:find("|supply:", 1, true) then
        dispatchEvent.answer = self:_readInput("labInput")
    end
    if kind == "violation" and dispatchEvent.reason == nil
            and rawValue:find("|option:override", 1, true) then
        dispatchEvent.reason = self:_readInput("labInput")
    end
    local preSubject = deepcopy(subject)
    local beforeSnapshot = self:_captureSnapshot(preSubject, kind)
    local preLogLen = #self.log

    local res = self.panel.dispatch(subject, dispatchEvent, self.session)
    if not res.ok then
        return res
    end
    if rawValue:find("|ack:", 1, true) then
        self:hidePanel()
        res.result = res.result or self:_computeResult()
        -- 点「知道了」＝这件事结算完了：把动作状态让给阶段条。
        -- 不清 current 的话 showPhase 会一直 noop，「推进到下一阶段」按钮就再也回不来。
        self.current = nil
        self.result = nil
        res.phasePanel = self:showPhase()
        return res
    end
    if kind == "action" and rawValue:find("|supply:", 1, true) then
        self.result = self.session.result(subject)
        local rendered = self:renderCurrent()
        res.panel = rendered
        return res
    end

    -- A duplicate option click must not rerun writeback or undo recording.
    if res.duplicate then
        self.result = res.result or self:_computeResult()
        res.panel = self.lastPanel and {
            ok = true,
            xml = self.lastPanel.xml,
            result = self.result,
            color = self.lastPanel.color,
            panelId = self.lastPanel.panelId,
        } or nil
        return res
    end

    if kind == "violation" and self.current.violationState
            and self.opts.applyViolation ~= false then
        local applied = self.session.applyViolation(subject, self.current.violationState)
        res.violationApply = applied
    end
    local allowEffects = kind ~= "violation"
        or (subject.answer and subject.answer.choice == "override")

    self.result = res.result or self:_computeResult()
    local entry = {
        actionId = subject.id,
        step = subject.step,
        kind = kind,
        action = kind == "action" and subject or nil,
        violation = kind == "violation" and subject or nil,
        result = deepcopy(self.result),
        beforeSnapshot = beforeSnapshot,
        ops = nil,
        attempts = 0,
        spendAmmo = nil,
        spendRecorded = false,
        noEffects = not allowEffects,
    }
    local wb = self:_runWriteback(entry)
    if wb.ok then
        if self.pendingWriteback == entry then
            self.pendingWriteback = nil
        end
        res.writeback = wb
    else
        self.pendingWriteback = entry
        res.writeback = wb
        res.retry = true
        -- Log the settled decision even when object writeback fails; cursor
        -- stays on done panel so a retry cannot reroll or reselect.
        if preLogLen == #self.log then
            self:_log("settled_pending_writeback", {
                actionId = subject.id,
                reason = wb.reason,
            })
        end
    end
    res.result = self.result
    local rendered = self:renderCurrent()
    res.panel = rendered
    return res
end

-- Undo --------------------------------------------------------------------

function M:undoLast()
    if self.pendingWriteback and not self.pendingWriteback.complete then
        return fail("last action writeback is incomplete; retry first", { retry = true })
    end
    local entry = self.undoStack[#self.undoStack]
    if not entry then
        return fail("nothing to undo")
    end
    local before = entry.before or {}
    if self.fireBatch and self.fireBatch.stage=="open" then return fail("cancel open fire phase before undo") end
    if before.action and before.action.fire_phase_id and (not self.fireBatch or self.fireBatch.id~=before.action.fire_phase_id) then
        return fail("fire phase history changed; cannot undo earlier phase")
    end
    if self.fireBatch and self.fireBatch.pendingMorale then return fail("finish pending fire morale before undo") end
    if before.action and before.action.fire_morale and (not self.fireBatch or self.fireBatch.id~=before.action.fire_morale_batch) then
        return fail("fire morale history changed; cannot undo earlier phase")
    end
    if before.action and before.action.rule_commit and (before.action.rule_commit.kind=="fire_displacement" or before.action.rule_commit.kind=="fire_displacement_proposal" or before.action.rule_commit.kind=="fire_displacement_decline" or before.action.rule_commit.kind=="ammo_wagon_retire")
        and (not self.fireBatch or self.fireBatch.id~=before.action.rule_commit.fire_batch_id) then
        return fail("fire displacement history changed; cannot undo earlier phase")
    end
    local active=self.current and self.current.action
    if active and active.rule_commit and not active.decision then return fail("finish pending rule decision before undo") end
    local commit=before.action and before.action.rule_commit
    -- #98：已消费机会反应凭证的多堆推进步不可撤销，避免把已用掉的收据还原成可再次消费。
    if commit and (commit.kind=="assault_multi_advance_step" or commit.kind=="assault_advance_proposal") and type(commit.consumed_receipts)=="table" and #commit.consumed_receipts>0 then
        return fail("advance step already consumed opportunity receipts; cannot undo")
    end
    if commit and self.ruleReceipts[before.action.id] and self.ruleReceipts[before.action.id].used then
        return fail("movement already used this reaction; cannot undo receipt")
    end
    if commit and commit.fire_batch_id and (not self.fireBatch or self.fireBatch.id~=commit.fire_batch_id) then
        return fail("fire removal history changed; cannot undo earlier phase")
    end
    local failures = {}
    -- A panel undo must not silently undo a newer move (whose physical
    -- position and movement log it does not own). An interrupted undo may
    -- retry records already restored to the before snapshot.
    if self.sharedRuleUnits then
        if type(entry.afterUnits)~="table" then return fail("legacy undo missing shared-state checkpoint") end
        for guid,st in pairs(self.units) do
            if not equalValue(st,entry.afterUnits[guid]) and not equalValue(st,(before.units or {})[guid]) then
                return fail("unit state changed since panel writeback",{guid=guid})
            end
        end
        for guid in pairs(entry.afterUnits) do
            if not self.units[guid] then return fail("unit missing since panel writeback",{guid=guid}) end
        end
    end

    -- Restore units that differ from the snapshot.
    local guids = {}
    for guid in pairs(self.units) do guids[guid] = true end
    for guid in pairs(before.units or {}) do guids[guid] = true end
    local ordered = sortedKeys(guids)
    for _, guid in ipairs(ordered) do
        local current = self.units[guid]
        local target = before.units and before.units[guid]
        if target then
            local changes = current and diffFields(current, target) or diffFields({}, target)
            local restoring=current and current.removed==true and target.removed~=true
            local returnRecord=before.action and before.action.rule_commit
            local undoReturn=returnRecord and returnRecord.kind=="ammo_return" and returnRecord.guid==guid and target.removed==true and current and current.removed~=true
            local relocating=current and current.hex~=target.hex and not restoring and not undoReturn
            local physicalTarget=target
            local placement={ok=true}
            if undoReturn then
                placement=self.adapter and self.adapter:placeAmmoWagonOffboard(guid,returnRecord.offboard_position) or fail("battery box placement unavailable")
            end
            if relocating then
                placement=self.adapter and self.adapter:placeRestoredCounter(guid,target.hex) or fail("rule movement adapter missing")
            end
            if restoring then
                changes.removed=false
                physicalTarget=deepcopy(target);physicalTarget.removed=false
                placement=self.adapter and self.adapter:placeRestoredCounter(guid,target.hex) or fail("elimination adapter missing")
            end
            if not placement.ok then
                failures[#failures + 1]={op="unit",guid=guid,reason=placement.reason}
            elseif not current or next(changes) ~= nil then
                local res = self:_applyUnit(guid, physicalTarget, current or {}, changes)
                if not res.ok then
                    failures[#failures + 1] = { op = "unit", guid = guid, reason = res.reason }
                else
                    self.units[guid] = deepcopy(target)
                    if undoReturn then self.adapter:forgetEliminatedPosition(guid)
                    elseif restoring or relocating then self.adapter:syncPosition(guid,target.hex,true) end
                    self:_updateRoster(guid, target)
                end
            end
        end
    end

    -- Restore markers.
    local keys = {}
    for key in pairs(self.markers) do keys[key] = true end
    for key in pairs(before.markers or {}) do keys[key] = true end
    for _, key in ipairs(sortedKeys(keys)) do
        local current = self.markers[key]
        local target = before.markers and before.markers[key]
        local curPresent = current ~= nil and current.present ~= false
        local tgtPresent = target ~= nil and target.present ~= false
        if curPresent and not tgtPresent then
            local res = self:_markerCall("removeMarker", "remove", current)
            if not res.ok then
                failures[#failures + 1] = { op = "marker.remove", key = key, reason = res.reason }
            else
                if target then
                    self.markers[key] = deepcopy(target)
                    self.markers[key].present = false
                else
                    self.markers[key] = nil
                end
            end
        elseif tgtPresent and not curPresent then
            local res = self:_markerCall("addMarker", "add", target)
            if not res.ok then
                failures[#failures + 1] = { op = "marker.add", key = key, reason = res.reason }
            else
                self.markers[key] = deepcopy(target)
                self.markers[key].present = true
            end
        end
    end

    if #failures > 0 then
        return fail("undo writeback failed", { failures = failures, retry = true })
    end

    -- Restore action/current snapshot; preserve public roll history.
    local liveViolationState = self.current and self.current.violationState or nil
    if before.violationState and liveViolationState then
        for k in pairs(liveViolationState) do liveViolationState[k] = nil end
        for k, v in pairs(deepcopy(before.violationState)) do liveViolationState[k] = v end
    end
    if before.kind == "violation" then
        self.current = {
            kind = "violation",
            violation = deepcopy(before.violation),
            effects = deepcopy(before.violation.effects),
            state = deepcopy(before.state),
            violationState = liveViolationState or (before.violationState
                and deepcopy(before.violationState) or nil),
        }
    elseif before.action then
        self.current = {
            kind = "action",
            action = deepcopy(before.action),
            effects = deepcopy(before.action.effects or before.action.writeback),
        }
    else
        self.current = nil
    end
    if before.rosterState and self.rosterState ~= nil then
        self._checkpointRoster = nil
        -- Replace fields in-place so adapter references stay valid.
        for k in pairs(self.rosterState) do self.rosterState[k] = nil end
        for k, v in pairs(deepcopy(before.rosterState)) do self.rosterState[k] = v end
    end
    while #self.log > (before.logLen or 0) do
        table.remove(self.log)
    end
    self:_log("undo", { actionId = entry.actionId, kind = entry.kind })
    if before.assaultDesk then self.assaultDesk=deepcopy(before.assaultDesk) end
    if self._checkpointUndo then self._checkpointUndo[#self.undoStack] = nil end
    table.remove(self.undoStack)
    if before.action and before.action.rule_commit then
        local record=before.action.rule_commit
        self.ruleReceipts[before.action.id]=nil
        if record.kind=="ammo_wagon_retire" and self.fireBatch and self.fireBatch.id==record.fire_batch_id then
            self.fireBatch.ammoRetired[record.guid]=nil
            self.fireBatch.postExpected[record.guid]=deepcopy(self.units[record.guid])
        end
        if record.kind=="fire_displacement" and self.fireBatch and self.fireBatch.id==record.fire_batch_id then
            self.fireBatch.displacements[record.event_id][record.guid]=nil
            self.fireBatch.postExpected[record.guid]=deepcopy(self.units[record.guid])
        end
        if record.kind=="elimination" and record.fire_batch_id and self.fireBatch then
            self.fireBatch.eliminations[record.guid]=nil
            self.fireBatch.postExpected[record.guid]=deepcopy(self.units[record.guid])
        end
    end
    if before.action and before.action.fire_phase_id and self.fireBatch then
        self.fireBatch.stage="presented"
        self.fireBatch.postExpected=nil
        self.fireBatch.moraleSettled=nil
        self.fireBatch.eliminations=nil
        self.fireBatch.displacements=nil
        self.fireBatch.ammoRetired=nil
    end
    if before.action and before.action.fire_morale and self.fireBatch then
        local record=before.action.fire_morale
        self.fireBatch.moraleSettled[record.event_id]=nil
        self.fireBatch.pendingMorale=deepcopy(record)
        for _,guid in ipairs(record.guids or {record.guid}) do self.fireBatch.postExpected[guid]=deepcopy(self.units[guid]) end
    end
    self.result = self:_computeResult()
    if self.current then
        self:renderCurrent()
    else
        -- 撤销完没有活动动作：收起动作面板后要把阶段条放回来，否则面板整块消失。
        self:hidePanel()
        self:showPhase()
    end
    return {
        ok = true,
        undone = true,
        actionId = entry.actionId,
        kind = entry.kind,
        result = self.result,
    }
end

-- Save / load -------------------------------------------------------------

-- Public snapshots are detached. The synchronous save path may borrow
-- plain data until encoding finishes, without exposing live tables to callers.
local function panelSnapshot(self, saving, borrow)
    local adapterSnapshot = nil
    if self.adapter and type(self.adapter.snapshot) == "function" then
        adapterSnapshot = self.adapter:snapshot(saving and self or nil, borrow)
    elseif self.adapter and type(self.adapter.onSave) == "function" then
        local raw = self.adapter:onSave()
        if type(raw) == "string" and raw ~= "" then
            local ok, decoded = pcall(jsonDecode, raw)
            if ok then adapterSnapshot = decoded end
        end
    end
    local current = nil
    if self.current then
        current = {
            kind = self.current.kind,
            action = self.current.action and deepcopy(self.current.action) or nil,
            violation = self.current.violation and deepcopy(self.current.violation) or nil,
            effects = type(self.current.effects) == "table" and deepcopy(self.current.effects) or nil,
            state = self.current.state and deepcopy(self.current.state) or nil,
            violationState = self.current.violationState and deepcopy(self.current.violationState) or nil,
        }
    end
    return {
        format = M.FORMAT,
        version = M.SAVE_VERSION,
        current = current,
        result = self.result and deepcopy(self.result) or nil,
        units = borrow and self.units or deepcopy(self.units),
        markers = deepcopy(self.markers),
        rolls = deepcopy(self.rolls),
        log = deepcopy(self.log),
        seq = self.seq,
        assignedColors = deepcopy(self.assignedColors),
        undoStack = borrow and self.undoStack or sanitize(self.undoStack),
        pendingWriteback = sanitize(self.pendingWriteback),
        fireBoard = self.fireBoardOpen and self.fireBoardDispatch
            and sanitize(self.fireBoardDispatch("board_summary")) or nil,
        fireBatch = sanitize(self.fireBatch),
        fireHistory = sanitize(self.fireHistory),
        ruleReceipts = sanitize(self.ruleReceipts),
        rosterState = borrow and self.rosterState or sanitize(self.rosterState),
        -- 回合流程状态（turn/phase/cp/mu/抽取杯…）必须进档：不然读档后阶段回到
        -- 第 1 回合指挥阶段，闸门会把玩家挡在错误阶段里。
        turn = self.turnState and sanitize(deepcopy(self.turnState)) or nil,
        -- 抽取杯的当前签也要进档：读档后停在"这张签没做完"，否则闸门会放开一整轮。
        chit = self.chitState and sanitize(deepcopy(self.chitState)) or nil,
        assaultDesk = self.assaultDesk and sanitize(deepcopy(self.assaultDesk)) or nil,
        -- 计分台账（专规 7.0）：双方损失栏与控制地点都要进档，不然读档要重录。
        vp = self.vp and sanitize(deepcopy(self.vp)) or nil,
        vpTable = self.vpTablePick or nil,
        -- 军士气等级（20.3）的手调值：按编队名存的少几个营，读档要还原，不然玩家白调。
        moraleManual = next(self.moraleManual) ~= nil
            and sanitize(deepcopy(self.moraleManual)) or nil,
        adapter = borrow and adapterSnapshot or (adapterSnapshot and sanitize(adapterSnapshot) or nil),
        panel = self.lastPanel and {
            panelId = self.lastPanel.panelId,
            color = self.lastPanel.color,
            visible = self.panelVisible,
            result = deepcopy(self.lastPanel.result),
            -- 存整段 XML 与按钮编码：读档后直接贴回去，按钮才点得动。
            -- （只存 result 的话按钮动作编码在 buttonData 里，读档就丢了。）
            xml = self.panelVisible and self.lastPanel.xml or nil,
            buttonData = self.panelVisible and sanitize(deepcopy(self.lastPanel.buttonData)) or nil,
        } or nil,
    }
end

-- 判断两份存档片段内容是否一致（用于去重；只比标量与嵌套表，不关心键顺序）。
local function sameContent(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then
        return a == b
    end
    for k, v in pairs(a) do
        if not sameContent(v, b[k]) then
            return false
        end
    end
    for k in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end

function M:snapshot()
    return panelSnapshot(self, false, false)
end

local function saveSnapshot(self, borrow)
    local snap = panelSnapshot(self, true, borrow)
    -- 两份都写进去会让存档翻倍（实机 2.03MB 里有 1.02MB 是重复的），
    -- 所以内容完全一致时只留顶层那份，加载时再回填给 adapter。
    if type(snap.adapter) == "table" then
        if snap.adapter.roster ~= nil and sameContent(snap.adapter.roster, snap.rosterState) then
            snap.adapter.roster = nil
            snap.adapter.dedupRoster = true
        end
        if snap.adapter.ruleUnits ~= nil and sameContent(snap.adapter.ruleUnits, snap.units) then
            snap.adapter.ruleUnits = nil
            snap.adapter.dedupUnits = true
        end
    end
    return snap
end

-- TTS versions differ in their handling of ordinary Lua tables. Probe the
-- exact API in use before borrowing anything. Custom runtimes keep their
-- original contract (a detached snapshot, including their own encoder).
local function checkpointEncoder()
    if not JSON or type(JSON.encode) ~= "function" then return nil end
    local probe = { ["001"] = { "汉字", false, 1.25 }, empty = {}, flag = true }
    if sameContent(jsonDecode(JSON.encode(probe)), probe) then return JSON.encode end
end

local function rosterWriter(encode)
    local function block(value)
        local text = encode(value)
        if type(text) ~= "string" or not (
            (text:sub(1,1) == "{" and text:sub(-1) == "}") or
            (text:sub(1,1) == "[" and text:sub(-1) == "]")
        ) then
            error("invalid host checkpoint data")
        end
        return text
    end
    local function roster(value)
        local parts = {}
        for _, key in ipairs(sortedKeys(value)) do
            local item = value[key]
            local text = type(item) == "table" and block(item) or jsonEncode(item)
            parts[#parts + 1] = jsonString(key) .. ":" .. text
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return roster, block
end

-- Reuse only the managed roster. Positions, selected counters, movement,
-- panel units and decisions still come from the current live state.
local function liveRoster(self, value, write)
    local module = self.roster
    if not (module and module.checkpointRevision and module.markChanged) then
        return write(value)
    end
    local revision = module.checkpointRevision()
    local cached = self._checkpointRoster
    if cached and cached.revision == revision and cached.source == value
        and cached.instances == value.instances and cached.units == value.units
        and cached.byGuid == value.byGuid and cached.defs == value.defs then
        return cached.text
    end
    local text = write(value)
    self._checkpointRoster = {source=value, revision=revision, text=text,
        instances=value.instances, units=value.units, byGuid=value.byGuid, defs=value.defs}
    return text
end

function M:warmRosterCheckpoint()
    if self.opts.runtime or self.runtime.useHostJson or not self.rosterState
        or not (self.roster and self.roster.checkpointRevision) then return end
    local encode = checkpointEncoder()
    if encode then liveRoster(self, self.rosterState, rosterWriter(encode)) end
end

local function fastCheckpoint(self, encode)
    local roster, block = rosterWriter(encode)
    local function record(value, fields)
        local parts, rest = {}, {}
        for key, item in pairs(value) do
            local writer = fields[key]
            if writer then
                parts[#parts + 1] = jsonString(key) .. ":" .. writer(item)
            else
                rest[key] = sanitize(item)
            end
        end
        if next(rest) then
            local text = block(rest)
            parts[#parts + 1] = text:sub(2, -2)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    local compact=false
    local function undo(entries)
        -- _runWriteback appends detached, immutable history. Cache only
        -- completed entries, never the live board. Undo/load drop the cache
        -- and a replacement at the same depth has a different identity.
        local parts, cache = {}, {}
        for i, entry in ipairs(entries) do
            local prior = self._checkpointUndo and self._checkpointUndo[i]
            local previous=cache[i-1]
            local current=prior
            if not (entry.complete and prior and prior.entry==entry and prior.previous==(previous and previous.entry)) then
                current={entry=entry,previous=previous and previous.entry}
                -- 只引用紧邻的完整撤销记录，逐字比较序列化结果，不按编制版本猜测。
                local function shared(key,write)
                    return function(value)
                        local text=write(value)
                        if previous and text==previous[key] then
                            current[key]=previous[key]
                            current.compact=true
                            return tostring(i-1)
                        end
                        current[key]=text
                        return text
                    end
                end
                local function before(value)
                    return record(value,{units=shared("units",block),rosterState=shared("roster",roster)})
                end
                current.text=record(entry,{before=before,afterUnits=shared("after",block)})
            end
            parts[i]=current.text
            if current.compact then compact=true end
            if entry.complete then cache[i]=current end
        end
        self._checkpointUndo = cache
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local snap=saveSnapshot(self,true)
    local history=undo(snap.undoStack)
    if compact then snap.version=2 end
    return record(snap, {
        units = block, rosterState = function(value) return liveRoster(self, value, roster) end,
        undoStack = function() return history end,
    })
end

function M:encodeSave()
    if not self.opts.runtime and not self.runtime.useHostJson then
        local available, encode = pcall(checkpointEncoder)
        if available and encode then
            local ok, text = pcall(fastCheckpoint, self, encode)
            if ok then return text end
        end
    end
    local snap = saveSnapshot(self, false)
    if type(self.runtime.encode) == "function" then
        local ok, res = pcall(self.runtime.encode, snap)
        if ok and type(res) == "string" then
            return res
        end
    end
    return jsonEncode(sanitize(snap))
end

function M:onSave()
    -- 这里**不能**清可达域（adapter._clearReach）：那是早先高亮用 spawn 色块时留下的
    -- 做法（怕绿块跟着存档进档）。现在高亮走 Global.setVectorLines 矢量线，不进存档、
    -- 不生成物件；而 TTS 自动存档会随时触发 onSave，一清就把玩家正在拖的那枚算子的
    -- 可达域与高亮抹掉（声明的行动还在，盘面却没有移动力范围）。读档清理由
    -- onLoad 的 highlighter.purge() 与 adapter:onLoad 负责。
    local ok, res = pcall(self.encodeSave, self)
    if not ok then
        return nil
    end
    return res
end

function M:_decodeSave(saved)
    if type(saved) == "table" then
        return deepcopy(saved)
    elseif type(saved) == "string" and saved ~= "" then
        if type(self.runtime.decode) == "function" then
            local ok, res = pcall(self.runtime.decode, saved)
            if ok and type(res) == "table" then
                return res
            end
        end
        local ok, res = pcall(jsonDecode, saved)
        if ok and type(res) == "table" then
            return res
        end
    end
    return nil
end

-- v2 的整数值只允许指向上一条同名字段。先校验再交给原有深拷贝路径。
local function expandHistory(data)
    local stack=data.undoStack
    if type(stack)~="table" then return false end
    for k in pairs(stack) do
        if type(k)~="number" or k<1 or k>#stack or k%1~=0 then return false end
    end
    for i=1,#stack do
        local item,prev=stack[i],stack[i-1]
        if type(item)~="table" or type(item.before)~="table" then return false end
        local function expand(t,key,source)
            if t[key]==nil or type(t[key])=="table" then return true end
            if t[key]~=i-1 or not prev or not prev.complete or type(source[key])~="table" then return false end
            t[key]=source[key]
            return true
        end
        if not expand(item,"afterUnits",prev)
            or not expand(item.before,"units",prev and prev.before)
            or not expand(item.before,"rosterState",prev and prev.before) then return false end
    end
    data.version=M.SAVE_VERSION
    return true
end

function M:onLoad(saved)
    -- 读档换的是另一张盘面：姿态标记扫描缓存不能沿用。
    self._postureMarkerCache = nil
    -- 读档前先记住本次构建（bootConfig）给的规则字段与初态，旧快照缺键时补回去。
    local freshRuleStatic = snapshotRuleStatic(self.units)
    local data = self:_decodeSave(saved)
    if data == nil then
        return { ok = true, restored = false, reason = "no saved state" }
    end
    if data.format==M.FORMAT and data.version==2 and not expandHistory(data) then
        return fail("invalid undo history reference")
    end
    -- 存档里 adapter 的 roster/ruleUnits 与顶层是同一份，encodeSave 已去重；
    -- 这里先回填，下游拿到的结构与去重前的旧存档完全一致。
    if type(data.adapter) == "table" then
        -- 回填时给独立副本：下游会拿 adapter.ruleUnits 与顶层 units 做合并，
        -- 传同一个表引用会让合并在自己身上遍历，结果不可预期。
        if data.adapter.dedupRoster and data.adapter.roster == nil then
            data.adapter.roster = deepcopy(data.rosterState)
        end
        if data.adapter.dedupUnits and data.adapter.ruleUnits == nil then
            data.adapter.ruleUnits = deepcopy(data.units)
        end
    end
    -- A legacy adapter-only save may arrive when the panel runtime replaced
    -- the standalone adapter. Hand it to the adapter without touching saves.
    if data.format ~= M.FORMAT then
        if self.adapter and type(self.adapter.onLoad) == "function" then
            local res = self.adapter:onLoad(deepcopy(data))
            if (res==nil or res.ok~=false) and type(self.adapter.ruleUnits)=="table" then
                applyRuleStatic(self.adapter.ruleUnits, freshRuleStatic)
                self:_shareRuleUnits(self.adapter.ruleUnits)
            end
            return {
                ok = res == nil or res.ok ~= false,
                restored = false,
                adapterOnly = true,
                adapter = res,
            }
        end
        return fail("not a panel runtime save")
    end
    if data.version ~= M.SAVE_VERSION then
        return fail("unsupported panel runtime save version " .. tostring(data.version))
    end

    local sharedSaved=nil
    -- 读档前先记住本次构建的静态编成字段（旧快照缺 name/corps/beq 时补回去）。
    local freshRosterStatic = snapshotRosterStatic(self.rosterState)
    if type(data.adapter)=="table" and type(data.adapter.ruleUnits)=="table" then
        if not self.adapter then return fail("shared rule save requires adapter") end
        local ok,combined=pcall(mergeRuleUnits,data.adapter.ruleUnits,data.units or {})
        if not ok then return fail(tostring(combined)) end
        sharedSaved=combined
        applyRuleStatic(sharedSaved, freshRuleStatic)
    elseif self.sharedRuleUnits then
        return fail("saved panel has no shared rule state")
    end
    self.units = deepcopy(data.units or {})
    if not sharedSaved then applyRuleStatic(self.units, freshRuleStatic) end
    self.guidByInstance = {}
    self.instanceByGuid = {}
    for guid, st in pairs(self.units) do
        if st.instance then
            self.guidByInstance[st.instance] = guid
            self.instanceByGuid[guid] = st.instance
        end
    end
    self.markers = deepcopy(data.markers or {})
    self.rolls = deepcopy(data.rolls or {})
    self.log = deepcopy(data.log or {})
    self.seq = data.seq or #self.log
    self.assignedColors = deepcopy(data.assignedColors or {})
    self._checkpointUndo = nil
    self._checkpointRoster = nil
    self.undoStack = deepcopy(data.undoStack or {})
    self.pendingWriteback = deepcopy(data.pendingWriteback)
    self.fireBatch = deepcopy(data.fireBatch)
    -- 位移方向选择屏是会话态：读档后从收尾屏再点一次「位移」即可重新进入。
    self.fireDisplaceChoice = nil
    self.fireHistory = deepcopy(data.fireHistory or {})
    self.ruleReceipts = deepcopy(data.ruleReceipts or {})
    local adapterLoaded = false
    if self.adapter and type(self.adapter.onLoad) == "function" and data.adapter then
        local adapterRes = self.adapter:onLoad(deepcopy(data.adapter))
        self.adapterLoad = adapterRes
        adapterLoaded = adapterRes == nil or adapterRes.ok ~= false
        if adapterLoaded and self.adapter.rosterState ~= nil then
            self.rosterState = self.adapter.rosterState
        end
    end
    if sharedSaved then
        if not adapterLoaded or type(self.adapter.ruleUnits)~="table" then
            return fail("could not restore shared rule adapter state")
        end
        self:_shareRuleUnits(sharedSaved)
    end
    local adapterHasRoster = adapterLoaded and self.adapter
        and self.adapter.rosterState ~= nil
        and type(data.adapter) == "table" and data.adapter.roster ~= nil
    if data.rosterState and not adapterHasRoster then
        if type(self.rosterState) == "table" then
            for k in pairs(self.rosterState) do self.rosterState[k] = nil end
            for k, v in pairs(deepcopy(data.rosterState)) do self.rosterState[k] = v end
        else
            self.rosterState = deepcopy(data.rosterState)
        end
    end
    -- 旧存档/旧图包快照的 rosterState 可能不带 name/corps/beq（构建数据当存档存了），
    -- 用本次构建的静态字段补齐缺项；存档里已有的动态字段一律不动。
    if next(freshRosterStatic) ~= nil then
        applyRosterStatic(self.rosterState, freshRosterStatic)
    end
    if self.adapter and self.adapter.rosterState ~= self.rosterState then
        applyRosterStatic(self.adapter.rosterState, freshRosterStatic)
    end

    if data.current then
        self.current = {
            kind = data.current.kind,
            action = data.current.action and deepcopy(data.current.action) or nil,
            violation = data.current.violation and deepcopy(data.current.violation) or nil,
            effects = data.current.effects and deepcopy(data.current.effects) or nil,
            state = data.current.state and deepcopy(data.current.state) or nil,
            violationState = data.current.violationState and deepcopy(data.current.violationState) or nil,
        }
        self.result = self:_computeResult() or data.result or nil
    else
        self.current = nil
        self.result = nil
    end
    -- 回合流程状态：旧存档没有这一段，保持 nil（= 不启用闸门），不硬塞默认值。
    if type(data.turn) == "table" then
        self.turnState = deepcopy(data.turn)
    end
    -- 抽取杯的当前签：旧存档没有这一段，保持 nil（= 没有签在结算），不硬塞默认值。
    self.chitState = type(data.chit) == "table" and deepcopy(data.chit) or nil
    self.assaultDesk=type(data.assaultDesk)=="table" and deepcopy(data.assaultDesk) or nil
    self.assaultPicks=nil
    -- 计分台账：旧存档没有这一段就从空台账起算（不猜已有的分）。
    if type(self.vpLedger) == "table" then
        self.vp = self.vpLedger.normalize(data.vp)
    end
    self.vpTablePick = type(data.vpTable) == "string" and data.vpTable or nil
    self.vpOpen = nil
    self.vpScreen = nil
    self.vpAutoResult = nil
    -- 军士气等级（20.3）：手调值进档（键 "FR:I Corps"，法俄同名编队不会串）；盘面统计每次打开重算。
    self.moraleManual = {}
    if type(data.moraleManual) == "table" then
        for key, value in pairs(data.moraleManual) do
            if type(key) == "string" and key:find(":", 1, true) then
                if type(value) == "table" then
                    local destroyed, pgd = tonumber(value.destroyed), tonumber(value.pgd)
                    if destroyed ~= nil or pgd ~= nil then
                        self.moraleManual[key] = { destroyed = destroyed or 0, pgd = pgd or 0 }
                    end
                else
                    local n = tonumber(value)
                    if n ~= nil then self.moraleManual[key] = { destroyed = n, pgd = 0 } end
                end
            end
        end
    end
    self.moraleOpen = nil
    self.moraleScreen = nil
    self.moraleAuto = nil

    if self.fireBoardOpen and self.fireBoardDispatch then self.fireBoardDispatch("board_close") end
    self.fireBoardOpen, self.fireBoardNote = nil, nil
    if data.fireBoard and self.fireBoardDispatch then
        local restored = self.fireBoardDispatch("board_restore", data.fireBoard)
        if not restored or not restored.ok then return fail("invalid_fire_board") end
        self.fireBoardOpen = true
    end
    local ui = nil
    if self.current and self.showOnLoad then
        local rendered = self:renderCurrent()
        ui = rendered
    elseif self.showOnLoad and self.adapter and self.adapter.action and self.adapter.action.rulePending
        and self.adapter.action.rulePending.reason=="reaction_or_morale_pending" then
        ui=self:showPhase()
    elseif self.showOnLoad and type(data.panel) == "table" and data.panel.visible
            and type(data.panel.xml) == "string" and data.panel.xml ~= "" then
        -- 读档后把存档时的面板原样贴回去：XML 和按钮编码都在档里，
        -- 玩家看到的就是存档那一刻的面板，按钮也还能点（点回时按 id 查 buttonData）。
        local setRes = self:_setXml(data.panel.xml)
        if setRes.ok then
            local showRes = self:_show(data.panel.panelId or M.PANEL_ID)
            if showRes.ok then
                self.buttonData = {}
                for id, code in pairs(data.panel.buttonData or {}) do
                    self.buttonData[id] = code
                end
                self.lastPanel = {
                    xml = data.panel.xml,
                    result = deepcopy(data.panel.result),
                    color = data.panel.color,
                    buttonData = self.buttonData,
                    panelId = data.panel.panelId or M.PANEL_ID,
                }
                self.panelVisible = true
                ui = { ok = true, xml = data.panel.xml, result = data.panel.result,
                    panelId = data.panel.panelId or M.PANEL_ID, restored = true }
            end
        end
        if ui == nil then
            -- XML 贴不回去（旧档没存 xml / UI 不可用）就按当前状态重画一次阶段条，
            -- 至少不能读档后面板整块消失。
            local shown = self:showPhase()
            if shown and shown.ok and not shown.noop then
                ui = shown
            end
        end
    elseif self.showOnLoad then
        -- 存档时面板本来就没显示：给回合流程补一条阶段条，玩家一读档就知道在第几回合。
        if type(self.turnState) == "table" then
            local shown = self:showPhase()
            if shown and shown.ok and not shown.noop then
                ui = shown
            end
        end
    end
    return {
        ok = true,
        restored = true,
        result = self.result,
        panel = ui,
        pending = self.current ~= nil and self.result ~= nil and self.result.kind ~= "done" or false,
        action = self.current and self.current.action or nil,
        violation = self.current and self.current.violation or nil,
        turn = self.turnState and {
            turn = self.turnState.turn,
            phase = self.turnState.phase,
            setup = self.turnState.setup == true,
        } or nil,
    }
end

return M
