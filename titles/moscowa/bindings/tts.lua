-- 《莫斯科瓦》图板与格网常量（来源：titles/moscowa/map/README.md）。
-- 真实存档的图板锚点属于 private/ 校准数据，不进公开仓库；开局由适配器 calibrate() 注入。
-- 本文件只提供数据，不调用 TTS 接口，也不含任何真实存档痕迹。
return {
    grid = {
        ox = 138.1236,
        oy = 12813.3178,
        col = 121.5,
        row = 105.22208655980927,
        radius = 70.14805770653952,
        half = 60.75,
        colMin = 1,
        colMax = 68,
        rowMin = 0,
        rowMax = 120,
        imageWidth = 13000,
        imageHeight = 8419,
    },
    -- 至少三个不共线同名格心锚点：
    -- { hex = "034.060", world = { x = <世界坐标>, z = <世界坐标> } }
    anchors = {},
    edgeTolerance = 0.75,
}