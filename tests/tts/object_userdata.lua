-- 实机物件形态回归：真实 TTS 的物件是 userdata（LuaGameObjectScript），不是 table，
-- 且对未知字段索引直接抛错。事件主通道 _object 曾只认 string/table，
-- 导致实机拾起/落子事件（onObjectPickedUp/onObjectDropped 带 userdata 物件）整条被拒；
-- reaction_reach.objectOf 同样把 userdata 挡掉，反应炮高亮/点击脚本在实机静默失效。
-- 用"非 table 但可索引、未知字段抛错"的替身（带 __index 元表的函数）复现实机形态。
local adapter = dofile("tts/adapter.lua")
local reactionReach = dofile("tts/reaction_reach.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

-- userdata 形态的物件替身：只暴露 TTS 真实存在的方法，未知字段抛错。
local function makeObjectProxy(guid, position, extra)
    local methods = {
        getGUID = function() return guid end,
        getPosition = function() return position end,
    }
    for k, v in pairs(extra or {}) do methods[k] = v end
    local proxy = function() end
    debug.setmetatable(proxy, {
        __index = function(_, key)
            local m = methods[key]
            if m == nil then
                error("cannot access field " .. tostring(key) .. " of userdata<LuaGameObjectScript>")
            end
            return m
        end,
    })
    return proxy
end

local ad = adapter.new({})

-- 1) _object 直接收 userdata 物件：guid 与位置都要取到。
local pos = { x = 10.5, y = 1.5, z = -4.25 }
local proxy = makeObjectProxy("abc123", pos)
local guid, obj, world = ad:_object(proxy)
assertEq(guid, "abc123", "_object userdata: guid via getGUID")
assertEq(obj, proxy, "_object userdata: object passthrough")
assertEq(world and world.x, 10.5, "_object userdata: world x")
assertEq(world and world.z, -4.25, "_object userdata: world z")

-- 2) 字符串 guid 经 runtime.getObject 拿回 userdata：位置也要取到（落子结算要用）。
local ad2 = adapter.new({ runtime = { getObject = function(g)
    assertEq(g, "abc123", "runtime.getObject arg")
    return proxy
end } })
local guid2, _, world2 = ad2:_object("abc123")
assertEq(guid2, "abc123", "_object string->userdata: guid")
assertEq(world2 and world2.x, 10.5, "_object string->userdata: world x")
assertEq(world2 and world2.z, -4.25, "_object string->userdata: world z")

-- 3) 事件入口带 userdata 物件不再报 "object guid required"。
local pick = ad:dispatch("onObjectPickedUp", "White", proxy)
assert(pick == nil or pick.reason ~= "object guid required",
    "pickup with userdata object must not fail on guid extraction")

-- 4) 未知字段抛错的物件不会把 _object 炸掉（pcall 兜底）。
local badProxy = function() end
debug.setmetatable(badProxy, { __index = function(_, key)
    error("cannot access field " .. tostring(key) .. " of userdata")
end })
local badGuid = ad:_object(badProxy)
assertEq(badGuid, nil, "_object opaque userdata: nil instead of crash")

-- 5) 反应炮高亮：userdata 物件也要能 highlightOn。
local highlighted = {}
local gunProxy = makeObjectProxy("gun001", { x = 0, y = 1.5, z = 0 }, {
    highlightOn = function(_, color) highlighted[#highlighted + 1] = color end,
})
local panel = { adapter = { runtime = { getObject = function(g)
    assertEq(g, "gun001", "reaction getObject arg")
    return gunProxy
end } } }
local res = reactionReach.highlight(panel, { "gun001" })
assertEq(res.ok, true, "reaction highlight ok")
assertEq(#res.marked, 1, "reaction highlight marks userdata gun")
assertEq(res.marked[1], "gun001", "reaction highlight guid")
assertEq(#highlighted, 1, "highlightOn called once")

-- 6) 点击脚本装卸同样认 userdata。
local scriptText = ""
local clickProxy = makeObjectProxy("gun002", { x = 0, y = 1.5, z = 0 }, {
    getLuaScript = function() return scriptText end,
    setLuaScript = function(_, text) scriptText = text return true end,
})
local panel2 = { adapter = { runtime = { getObject = function() return clickProxy end } } }
local att = reactionReach.attachClick(panel2, { "gun002" })
assertEq(#att.attached, 1, "attachClick on userdata gun")
assert(scriptText:find("LAB 机会射击", 1, true), "click script installed")
local det = reactionReach.detachClick(panel2, att.originals)
assertEq(#det.detached, 1, "detachClick on userdata gun")
assertEq(scriptText, "", "original script restored")

print("PASS: userdata-shaped TTS objects accepted by _object, pickup dispatch and reaction reach")