-- 测试样区（虚构数据）：格号取 901/902/903 段，与实际作品格号不重叠。
-- 只用于地图库接口的固定输入：主地形、上下坡方向、桥渡、工事正面，以及一条**故意不登记**的格边。
-- 列名与 titles/moscowa/map/edges.csv、hexes.csv 一致，便于 1:1 对照。
return {
    name = "sample-area",
    note = "全部为自造最小数据；缺记录的格边表示未标（unknown），不是平地。",
    -- 邻接与方向：与地图库同一套尖顶六角格网
    sides = { "E", "SE", "SW", "W", "NW", "NE" },
    opposite = { E = "W", W = "E", SE = "NW", NW = "SE", SW = "NE", NE = "SW" },
    step = { E = { 1, 0 }, SE = { 1, 1 }, SW = { 0, 1 }, W = { -1, 0 }, NW = { -1, -1 }, NE = { 0, -1 } },
    hexes = {
        { hex = "901.101", terrain = "Clear",  role = "攻方④：自西北接近，该格边故意未标" },
        { hex = "901.102", terrain = "Clear",  role = "攻方②：自西侧跨陡坡，正对工事正面" },
        { hex = "902.101", terrain = "Clear",  role = "攻方①：自东北侧跨陡坡" },
        { hex = "902.102", terrain = "Fleche", role = "守方：箭堡，工事正面朝西" },
        { hex = "902.103", terrain = "Clear",  role = "攻方③：自西南跨斜坡（非陡坡）" },
        { hex = "903.102", terrain = "Woods",  role = "河东岸：与守方格之间为跨河桥" },
        { hex = "903.103", terrain = "Clear",  role = "守方东南侧：格边为溪" },
    },
    -- 一条共享边一条记录；方向性属性（slope_up_hex / front_hex）标明归属格
    edges = {
        { hex_a = "902.102", side_a = "NE", hex_b = "902.101", side_b = "SW",
          road = 0, path = 0, rail = 0, bridge = 0, ferry = 0, river = 0, stream = 0,
          slope = 2, slope_up_hex = "902.102",
          note = "陡坡，守方在高处" },
        { hex_a = "902.102", side_a = "W", hex_b = "901.102", side_b = "E",
          road = 1, path = 0, rail = 0, bridge = 0, ferry = 0, river = 0, stream = 0,
          slope = 2, slope_up_hex = "901.102", front_hex = "902.102",
          note = "陡坡，攻方在高处；箭堡正面归属守方格" },
        { hex_a = "902.102", side_a = "SW", hex_b = "902.103", side_b = "NE",
          road = 0, path = 0, rail = 0, bridge = 0, ferry = 0, river = 0, stream = 0,
          slope = 1, slope_up_hex = "902.102",
          note = "斜坡（非陡坡），守方在高处" },
        { hex_a = "902.102", side_a = "E", hex_b = "903.102", side_b = "W",
          road = 2, path = 0, rail = 0, bridge = 1, ferry = 0, river = 1, stream = 0,
          slope = 0, note = "跨河桥（剧本可停用，见 scenarios/sample_scenario.lua）" },
        { hex_a = "902.102", side_a = "SE", hex_b = "903.103", side_b = "NW",
          road = 0, path = 0, rail = 0, bridge = 0, ferry = 0, river = 0, stream = 1,
          slope = 0, note = "溪" },
        -- 902.102 的 NW 格边（与 901.101 之间）故意不登记：T21 用它验证"未知不当平地"
    },
}
