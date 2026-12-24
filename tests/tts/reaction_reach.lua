-- 射程与射界自动判定：够不着、朝向不对都要报出原因；LOS 不判。
local reach = dofile("tts/reaction_reach.lua")
local shooting = dofile("core/an_xxx/rules/shooting.lua")({
    fire = { resolve = function() return { ok = false } end, shift_dice = function() return 0 end },
})
-- 朝向关系只取"正面/非正面"这一个结论，真实 edgeRelation 由 core 用例覆盖。
local move = {
    edgeRelation = function(facing, side)
        if facing == nil then return nil end
        if facing == side then return "front" end
        return nil
    end,
}

local api = { shooting = shooting, move = move }

-- 最小几何桩：a 的东邻是 b，东南邻是 c，a 到 c 距离 5。
local coords = {
    neighbor = function(from, side)
        if from == "a" and side == "E" then return "b" end
        if from == "a" and side == "SE" then return "c" end
        if from == "a" and side == "NE" then return "d" end
        return nil
    end,
    route = function(from, to)
        if from == "a" and to == "b" then return { ok = true, steps = 1 } end
        if from == "a" and to == "d" then return { ok = true, steps = 1 } end
        if from == "a" and to == "c" then return { ok = true, steps = 5 } end
        return { ok = false }
    end,
}

local function panelWith(unit)
    local panel = {
        adapter = { positions = { gun = "a" }, coords = coords, grid = nil, runtime = {} },
        units = { gun = unit },
    }
    function panel:unitState(guid) return self.units[guid] end
    return panel
end

local gun = {
    side = "FR", arm = "artillery", facing = "E",
    ranges = { short = 2, medium = 3, long = 4 },
}

-- 正前方、射程内：可以射击
local okPanel = panelWith(gun)
local hit = reach.reach(api, okPanel, "gun", "b")
assert(hit.ok and hit.distance == 1 and hit.direction == "E", "front target within range is shootable")

-- 朝向不对：同距离但不在正面弧内
local flank = reach.reach(api, panelWith(gun), "gun", "d")
assert(not flank.ok and flank.reason == "outside_front_arc", "target outside front arc is refused")

-- 超出射程
local near = { side = "FR", arm = "artillery", facing = "E", ranges = { short = 1, medium = 2, long = 3 } }
local far = reach.reach(api, panelWith(near), "gun", "c")
assert(not far.ok and far.reason == "distance_out_of_range", "target beyond range is refused")

-- 缺射程表要报缺，不当作够得着
local noRanges = reach.reach(api, panelWith({ side = "FR", arm = "artillery", facing = "E" }), "gun", "b")
assert(not noRanges.ok and noRanges.reason == "ranges_missing", "missing range table is reported, not assumed")

-- 缺朝向要报缺
local noFacing = reach.reach(api, panelWith({ side = "FR", arm = "artillery", ranges = { short = 2, long = 4 } }), "gun", "b")
assert(not noFacing.ok and noFacing.reason == "facing_missing", "missing facing is reported")

-- 单位不存在、位置不存在
assert(reach.reach(api, panelWith(gun), "missing", "b").reason == "unit_missing", "unknown unit refused")

-- 资格过滤：能打的进 can，打不到的带原因进 cannot
local eligible = reach.eligible(api, panelWith(gun), {
    { unit = { id = "gun" }, side = "FR", arm = "artillery", hex = "a" },
    { unit = { id = "missing" }, side = "FR", arm = "artillery", hex = "a" },
}, "b")
assert(#eligible.can == 1 and eligible.can[1].guid == "gun", "eligible keeps shootable source")
assert(#eligible.cannot == 1 and eligible.cannot[1].reason == "unit_missing", "ineligible keeps the reason")

-- 高亮：没有 TTS 运行时对象时要如实返回未标记，不假装高亮过
local marked = reach.highlight(panelWith(gun), { "gun" })
assert(marked.ok and #marked.marked == 0, "no runtime object means nothing marked")

local faked = panelWith(gun)
local hits = { on = 0, off = 0 }
local counter = {
    highlightOn = function() hits.on = hits.on + 1 end,
    highlightOff = function() hits.off = hits.off + 1 end,
}
faked.adapter.runtime = { getObject = function() return counter end }
assert(#reach.highlight(faked, { "gun" }).marked == 1 and hits.on == 1, "highlight reaches the object")
assert(#reach.clear(faked, { "gun" }).cleared == 1 and hits.off == 1, "clear turns the highlight off")

-- 左键脚本：装上、不重装、收尾按原文写回
local scripts = { current = "" }
local scripted = {
    getGUID = function() return "gun" end,
    setLuaScript = function(_, text) scripts.current = text end,
    getLuaScript = function() return scripts.current end,
}
local clickPanel = panelWith(gun)
clickPanel.adapter.runtime = { getObject = function() return scripted end }
local attached = reach.attachClick(clickPanel, { "gun" })
assert(#attached.attached == 1 and attached.originals.gun == "", "attach writes the click script and remembers the empty original")
assert(scripts.current:find("LAB 机会射击", 1, true), "script is the click entry")
assert(scripts.current:find('"pick|"', 1, true) and scripts.current:find("labPanelClick", 1, true),
    "script forwards pick|<guid> through the panel click channel")
local markedBefore = scripts.current
local again = reach.attachClick(clickPanel, { "gun" })
assert(scripts.current == markedBefore and again.originals.gun == nil, "already attached script is not rewritten nor re-backed-up")
assert(#reach.detachClick(clickPanel, { gun = "" }).detached == 1 and scripts.current == "", "detach restores the empty original")

-- 玩家自己写过脚本的炮：追加而不是覆盖，收尾原样写回
scripts.current = "-- 玩家自己的脚本\nfunction onLoad() end"
local ownPanel = panelWith(gun)
ownPanel.adapter.runtime = { getObject = function() return scripted end }
local own = reach.attachClick(ownPanel, { "gun" })
assert(own.originals.gun == "-- 玩家自己的脚本\nfunction onLoad() end", "player script is backed up verbatim")
assert(scripts.current:find("玩家自己的脚本", 1, true) and scripts.current:find("LAB 机会射击", 1, true),
    "player script is kept and the click entry appended")
reach.detachClick(ownPanel, own.originals)
assert(scripts.current == "-- 玩家自己的脚本\nfunction onLoad() end", "detach writes the player script back exactly")