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
        -- 真实图板相邻行错开半格：STEP 里下方 SE/SW 两个邻格等距，只有错位才成立。
        -- 实测 646 枚在场棋子：奇数行左偏半格时中位残差 8.13px(0.14in)、命中 616/646；
        -- 偶数行左偏时中位残差 58.72px（正好半格），故取 odd。
        stagger = { parity = "odd", offset = -0.5 },
    },
    -- 至少三个不共线同名格心锚点：
    -- { hex = "034.060", world = { x = <世界坐标>, z = <世界坐标> } }
    anchors = {},
    edgeTolerance = 0.75,
}