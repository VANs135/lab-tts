-- 军士气标记联动（通规 20.3）。把 tts/morale_panel.lua 的等级报告接到盘面实物：
-- 各军 CORPS 标记随损失自动移到士气轨当前等级框。标记与桌面军士气面板共用同一份
-- report（辅助卡联动）——按盘面重算或手调加减后面板刷新即驱动标记；玩家仍可手摆微调，
-- 下次重算会按权威损失重新归位。程序只做「查表得档位 → 移标记」，不判胜负、不改损失。
--
-- 几何标定（实测，2026-12-25 正射截图像素测量）：
--   轨面是 scale 20 的 Custom_Tile，rotY≈180 但世界 x 仍随图面左→右递增（已截图核验）。
--   等级列世界 x = 轨面 liveX + (框中心像素分数 - 0.5) * liveScaleX。
--   行 z 用各军标记原位相对轨心的偏移（图包作者已把标记摆在各行），随轨面拖动一起走。
local M = {}

-- 两张士气轨图块（live 位置/缩放在 sync 时读取，拖动了也跟）。centerZ 是图包原位轨心，
-- 用来把标记原位 z 换算成「相对轨心偏移」。levelFrac = 四个等级框中心 / 图宽（800px）。
M.TRACKS = {
    FR = {
        guid = "fd5872", centerZ = -122.226,
        levelFrac = { 0.4472, 0.595, 0.7428, 0.8903 },
    },
    RU = {
        guid = "d4f6af", centerZ = -120.737,
        levelFrac = { 0.44, 0.5875, 0.735, 0.8819 },
    },
}

-- CORPS 标记 GUID ↔ 军 ↔ 行原位 z。法俄有同名军（第三/四/五/八军），必须靠 GUID 区分，
-- 不能按中文名匹配。corps 键与 morale_track 表 / morale_panel.report 的 row.corps 一致。
M.MARKERS = {
    { guid = "86b631", side = "FR", corps = "I Corps",      z = -112.94 },
    { guid = "2f8b54", side = "FR", corps = "III Corps",    z = -116.27 },
    { guid = "19e043", side = "FR", corps = "IV Corps",     z = -119.22 },
    { guid = "f34e4d", side = "FR", corps = "V Corps",      z = -122.76 },
    { guid = "be1f5d", side = "FR", corps = "VIII Corps",   z = -125.92 },
    { guid = "3dcd93", side = "FR", corps = "Jeune Garde",  z = -129.18 },
    { guid = "3c03a2", side = "FR", corps = "Vielle Garde", z = -132.68 },
    { guid = "d6b0fc", side = "RU", corps = "II Corps",     z = -111.64 },
    { guid = "1c2639", side = "RU", corps = "III Corps",    z = -115.00 },
    { guid = "c0433a", side = "RU", corps = "IV Corps",     z = -118.40 },
    { guid = "5011f9", side = "RU", corps = "V Corps",      z = -121.73 },
    { guid = "df48c0", side = "RU", corps = "VI Corps",     z = -125.04 },
    { guid = "9bf552", side = "RU", corps = "VII Corps",    z = -128.53 },
    { guid = "46fb3b", side = "RU", corps = "VIII Corps",   z = -131.89 },
    { guid = "07c497", side = "RU", corps = "Moscow Militia", z = -135.30 },
}

-- 从 report.rows 取某军的当前档位（0..3）。查不到返回 nil（该军不动）。
function M.levelOf(report, side, corps)
    if type(report) ~= "table" or type(report.rows) ~= "table" then return nil end
    for _, row in ipairs(report.rows) do
        if row.side == side and row.corps == corps then
            return tonumber(row.level)
        end
    end
    return nil
end

-- 算某军标记在给定档位的目标世界坐标。读轨面 live 变换，故轨面被拖动后标记仍跟对行。
-- 关键：Custom_Tile 的视觉宽 ≠ scale.x（基网格约 1.492×2.0，scale20 实宽约 29.84×40.01），
-- 图面像素→世界必须用 getBounds().size.x 当比例尺，用 scale.x 会把等级列间距压扁、落错框。
-- 返回 {x,y,z} 或 nil（轨面对象/档位不可用）。
function M.targetPoint(runtime, marker, level)
    local track = M.TRACKS[marker.side]
    if track == nil or type(level) ~= "number" then return nil end
    local frac = track.levelFrac[level + 1]
    if frac == nil then return nil end
    if type(runtime) ~= "table" or type(runtime.getObject) ~= "function" then return nil end
    local okObj, tile = pcall(runtime.getObject, track.guid)
    if not okObj or tile == nil then return nil end
    local okP, pos = pcall(function() return tile.getPosition() end)
    if not okP or type(pos) ~= "table" then return nil end
    -- 视觉宽优先取 bounds.size.x；取不到再退 scale.x×1.492（Custom_Tile 基网格宽）。
    local spanX
    local okB, bounds = pcall(function() return tile.getBounds() end)
    if okB and type(bounds) == "table" and type(bounds.size) == "table"
        and tonumber(bounds.size.x) then
        spanX = tonumber(bounds.size.x)
    else
        local okS, scale = pcall(function() return tile.getScale() end)
        spanX = ((okS and type(scale) == "table" and tonumber(scale.x)) or 20) * 1.492
    end
    return {
        x = pos.x + (frac - 0.5) * spanX,
        y = (tonumber(pos.y) or 1.5) + 0.15,
        z = pos.z + (marker.z - track.centerZ),
    }
end

-- 把整份报告同步到盘面标记。runtime 需有 getObject/place（adapter.runtime）。
-- 返回 {ok, moved=[{guid,corps,level}], skipped=[{guid,reason}]}；单个标记失败不中断其余。
function M.sync(report, runtime)
    if type(report) ~= "table" or type(report.rows) ~= "table" then
        return { ok = false, reason = "no morale report", moved = {}, skipped = {} }
    end
    if type(runtime) ~= "table" or type(runtime.place) ~= "function" then
        return { ok = false, reason = "placement unavailable", moved = {}, skipped = {} }
    end
    local moved, skipped = {}, {}
    for _, marker in ipairs(M.MARKERS) do
        local level = M.levelOf(report, marker.side, marker.corps)
        if level == nil then
            skipped[#skipped + 1] = { guid = marker.guid, reason = "no level for corps" }
        else
            local point = M.targetPoint(runtime, marker, level)
            if point == nil then
                skipped[#skipped + 1] = { guid = marker.guid, reason = "track tile unavailable" }
            else
                local ok = pcall(runtime.place, marker.guid, point)
                if ok then
                    moved[#moved + 1] = { guid = marker.guid, corps = marker.corps, level = level }
                else
                    skipped[#skipped + 1] = { guid = marker.guid, reason = "marker move failed" }
                end
            end
        end
    end
    return { ok = true, moved = moved, skipped = skipped }
end

return M