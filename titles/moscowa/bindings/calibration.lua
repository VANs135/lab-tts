-- 《莫斯科瓦》图板标定：图面像素 <-> TTS 世界坐标（分段）。
--
-- 依据（图包实物实测，见 README 的标定一节）：
--   地图由 4 块 Tile 拼成 2x2，整图 8419 x 13000 px，实地 145.9074 x 224.0259 in
--   x 方向左右两列 4270 / 4149 px，与实地 73.9941 / 71.9133 in 同比例（57.7 px/in）
--   z 方向上排 6535 px 只铺 112.0014 in（等比应 113.24 in），比下排短 1.1%
-- 所以 x 单一比例、z 按 splitCy 分段；行间半格错位写在 bindings/tts.lua 的 grid 里。
local M = {}

local C = {
    x0 = -72.6721,
    x1 = 73.2353,
    zTop = 127.3237,
    zBottom = -96.6927,
    splitCy = 6535,
    splitZ = 15.47,
    imageW = 8419,
    imageH = 13000,
}

C.sx = (C.x1 - C.x0) / C.imageW
C.szUp = (C.zTop - C.splitZ) / C.splitCy
C.szDown = (C.splitZ - C.zBottom) / (C.imageH - C.splitCy)

M.constants = C

function M.imageToWorld(p)
    local cx, cy = p.x, p.y
    local x = C.x0 + cx * C.sx
    local z
    if cy <= C.splitCy then
        z = C.zTop - cy * C.szUp
    else
        z = C.splitZ - (cy - C.splitCy) * C.szDown
    end
    return { x = x, z = z }
end

function M.worldToImage(p)
    local cx = (p.x - C.x0) / C.sx
    local cy
    if p.z >= C.splitZ then
        cy = (C.zTop - p.z) / C.szUp
    else
        cy = C.splitCy + (C.splitZ - p.z) / C.szDown
    end
    return { x = cx, y = cy }
end

-- 交给 coords 的变换对象：ok 置位，imageToWorld / worldToImage 为函数，
-- 由 tts/coords.lua 的对应分支直接调用，绕过单一仿射。
M.transform = {
    ok = true,
    source = "moscowa-piecewise",
    imageToWorld = M.imageToWorld,
    worldToImage = M.worldToImage,
    a = C.sx, b = 0, c = C.x0,
    d = 0, e = -C.szDown, f = C.splitZ,
    determinant = C.sx * C.szDown,
}

return M