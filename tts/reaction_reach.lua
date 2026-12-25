-- 机会射击／火力战的可射击性：自动判射程与射界，LOS 不判（归玩家）。
-- 15.5.1 只允许通过正面朝向射击；18.x 炮兵射程按印表分档。
-- 这里只回答"这门炮在几何上够不够得着、朝向对不对"，不替玩家判视线遮挡，
-- 也不决定打谁。
local M = {}

local DIRECTIONS = { "E", "SE", "SW", "W", "NW", "NE" }

local function directionOf(panel, from, to)
    local coords = panel.adapter and panel.adapter.coords
    if not coords or not coords.neighbor then
        return nil
    end
    for _, direction in ipairs(DIRECTIONS) do
        if coords.neighbor(from, direction, panel.adapter.grid) == to then
            return direction
        end
    end
    return nil
end

local function rangesOf(st)
    if type(st) ~= "table" then
        return nil
    end
    local ranges = st.ranges or st.fire_ranges
    if type(ranges) == "table" then
        return ranges
    end
    return nil
end

-- 返回 {ok=true, distance, band, direction} 或 {ok=false, reason, ...}
function M.reach(api, panel, guid, targetHex)
    if not panel or not panel.adapter or type(targetHex) ~= "string" then
        return { ok = false, reason = "invalid_arguments" }
    end
    local st = panel:unitState(guid)
    if type(st) ~= "table" then
        return { ok = false, reason = "unit_missing" }
    end
    if st.removed == true then
        return { ok = false, reason = "unit_removed" }
    end
    local from = panel.adapter.positions[guid]
    if not from then
        return { ok = false, reason = "position_missing" }
    end
    local coords = panel.adapter.coords
    local route = coords.route(from, targetHex, panel.adapter.grid)
    if not route or route.ok ~= true then
        return { ok = false, reason = "unreachable_hex" }
    end
    local distance = route.steps

    -- 射程：印表分档，缺表就明确报缺，不当作够得着。
    local ranges = rangesOf(st)
    if not ranges then
        return { ok = false, reason = "ranges_missing", distance = distance }
    end
    local ranged = api.shooting.range({ ranges = ranges, distance = distance })
    if ranged.status ~= "ok" then
        return { ok = false, reason = ranged.reason or "out_of_range", distance = distance }
    end

    -- 射界：只能打正面弧（15.5.1）。朝向缺失同样报缺。
    local direction = directionOf(panel, from, targetHex)
    if not direction then
        return { ok = false, reason = "direction_unresolved", distance = distance }
    end
    if not st.facing then
        return { ok = false, reason = "facing_missing", distance = distance }
    end
    local relation = api.move.edgeRelation(st.facing, direction)
    if relation ~= "front" then
        return { ok = false, reason = "outside_front_arc", distance = distance, band = ranged.band, direction = direction }
    end
    return { ok = true, distance = distance, band = ranged.band, direction = direction }
end

-- 过滤一份机会射击源清单，保留几何上真能射击的，其余连原因一起带回。
-- sources: { {unit={id=guid}|guid, side, arm, hex}, ... }
function M.eligible(api, panel, sources, targetHex)
    local can, cannot = {}, {}
    for _, source in ipairs(sources or {}) do
        local guid = type(source.unit) == "table" and (source.unit.guid or source.unit.id) or source.unit
        local reach = guid and M.reach(api, panel, guid, targetHex) or { ok = false, reason = "unit_missing" }
        if reach.ok then
            can[#can + 1] = { guid = guid, side = source.side, arm = source.arm, hex = source.hex,
                distance = reach.distance, band = reach.band }
        else
            cannot[#cannot + 1] = { guid = guid, side = source.side, arm = source.arm, reason = reach.reason }
        end
    end
    return { can = can, cannot = cannot }
end

local function objectOf(panel, guid)
    local runtime = panel.adapter and panel.adapter.runtime
    if not runtime or type(runtime.getObject) ~= "function" then
        return nil
    end
    local ok, obj = pcall(runtime.getObject, guid)
    -- 实机物件是 userdata 不是 table，只判拿没拿到；方法存在性由调用方 pcall 兜底。
    if ok and obj ~= nil then
        return obj
    end
    return nil
end

-- 高亮可反应的炮，让玩家直接看见哪些炮能打。
function M.highlight(panel, guids, color)
    local marked = {}
    for _, guid in ipairs(guids or {}) do
        local obj = objectOf(panel, guid)
        if obj and type(obj.highlightOn) == "function" then
            local ok = pcall(obj.highlightOn, obj, color or { 1, 0.55, 0 })
            if ok then
                marked[#marked + 1] = guid
            end
        end
    end
    return { ok = true, marked = marked }
end

function M.clear(panel, guids)
    local cleared = {}
    for _, guid in ipairs(guids or {}) do
        local obj = objectOf(panel, guid)
        if obj and type(obj.highlightOff) == "function" then
            pcall(obj.highlightOff, obj)
            cleared[#cleared + 1] = guid
        end
    end
    return { ok = true, cleared = cleared }
end

-- 物件脚本：左键点这门炮就转投 Global 的面板点击通道，不拿起算子。
-- Global 侧按 "pick|<guid>" 认这门炮，玩家颜色由 TTS 传入，故不会替别人指定。
M.CLICK_SCRIPT = table.concat({
    "-- LAB 机会射击：点这门炮即指定它射击，由 Global.lua 统一处理。",
    "function onClick(player_color)",
    "    local guid = self.getGUID()",
    "    if Global and Global.call then",
    "        Global.call(\"labPanelClick\", { player_color = player_color, value = \"pick|\" .. guid })",
    "    end",
    "end",
}, "\n")

-- 给可反应的炮装上左键脚本。别人的脚本一律保留：装之前先存原文，收尾按原文写回。
-- 返回 originals 就是"这台机器上由我们改动过"的 GUID→原文，没改动的不会出现在里面。
function M.attachClick(panel, guids)
    local attached, skipped, originals = {}, {}, {}
    for _, guid in ipairs(guids or {}) do
        local obj = objectOf(panel, guid)
        if not obj or type(obj.setLuaScript) ~= "function" then
            skipped[#skipped + 1] = guid
        else
            local existing = ""
            if type(obj.getLuaScript) == "function" then
                local ok, text = pcall(obj.getLuaScript, obj)
                if ok and type(text) == "string" then
                    existing = text
                end
            end
            if existing:find("LAB 机会射击", 1, true) then
                attached[#attached + 1] = guid
            else
                local merged = existing == "" and M.CLICK_SCRIPT or (existing .. "\n" .. M.CLICK_SCRIPT)
                if pcall(obj.setLuaScript, obj, merged) then
                    attached[#attached + 1] = guid
                    originals[guid] = existing
                else
                    skipped[#skipped + 1] = guid
                end
            end
        end
    end
    return { ok = true, attached = attached, skipped = skipped, originals = originals }
end

-- 收尾时按原文写回（原先没有脚本的写空），不在图包里留下无人认领的点击入口。
function M.detachClick(panel, originals)
    local detached = {}
    if type(originals) ~= "table" then
        return { ok = true, detached = detached }
    end
    for guid, restore in pairs(originals) do
        local obj = objectOf(panel, guid)
        if obj and type(obj.setLuaScript) == "function" then
            local ok = pcall(obj.setLuaScript, obj, type(restore) == "string" and restore or "")
            if ok then
                detached[#detached + 1] = guid
            end
        end
    end
    return { ok = true, detached = detached }
end

return M