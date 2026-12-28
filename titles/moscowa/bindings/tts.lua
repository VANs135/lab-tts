-- 《莫斯科瓦》图板与格网常量（来源：titles/moscowa/map/README.md）。
-- 真实存档的图板锚点属于 private/ 校准数据，不进公开仓库；开局由适配器 calibrate() 注入。
-- 本文件只提供数据，不调用 TTS 接口，也不含任何真实存档痕迹。
return {
    -- 格边和格角交替。每次增量旋转走一档，两档保持原朝向类型。
    rotationStep = 30,
    -- 1812 年，16.4.2 及 anxxx.roll_to_close_en 脚注 2–4。
    -- “法国盟友”混有葡萄牙等不同体系，不能按阵营统一推定。
    assaultStyles = { FR = { ["法国"]="french" }, RU = { ["俄国"]="french" } },
    grid = {
        -- 地图／标定口径（与 titles/moscowa/map/README.md 的「格心」一节、图板标定件
        --   02_地图标定/莫斯科瓦地图_六角格标定.json 的 _grid_fit 一致）：
        --   cx = 138.1236 + 121.5 × (col − 1) + (奇数行 ? 60.75 : 0)，cy = 12813.3178 − 105.22208656 × row。
        --   标定件的原点是「列 0」的格心（origin_rc00_px = [138.1236, 12813.3178]），
        --   本仓库的格号列从 1 起、M.center 按 COL × col 计，故 ox 取列 0 的格心：
        --   138.1236 − 121.5 = 16.6236。代入后逐格等于标定件的 center_px
        --   （titles/moscowa/map/hexes.csv，8168/8168 格，最大差 0.03px，只受 center_px 取 1 位小数所限）。
        ox = 16.6236,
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
        -- 行间错位（地图／标定口径）：奇数行（1,3,…,119）的格心在偶数行格心以东半格
        --   0.5 × COL = 60.75px，即标定件的 global.protrudeLR = "right"；偶数行不动。
        --   在场棋子实测（646 枚，用同一副格网落格）：错位取对一侧时中位残差 8.13px(0.14in)、
        --   命中 616/646；取反一侧时中位残差 58.72px（正好半格）。故取 odd + 0.5（向东）。
        stagger = { parity = "odd", offset = 0.5 },
    },
    -- 至少三个不共线同名格心锚点：
    -- { hex = "034.060", world = { x = <世界坐标>, z = <世界坐标> } }
    anchors = {},
    edgeTolerance = 0.75,
}
