-- titles/moscowa/scenarios/fixtures/scenarios.lua
-- 六个虚构剧本配置，对应作品第 8–13 章（舍瓦尔季诺／莫斯科河会战／巴格拉季昂箭堡／
-- 大多面堡／乌季察／巴克莱接管指挥）。
--
-- 红线：
--   * 全部数值、单位 ID、格边 ID、事件键均为虚构（tst-*），真实日期 / 真实 CP /
--     真实 OOB / 真实地名资料一律不入库；
--   * 剧本差异只在本文件里独立覆盖，不改共用底图（titles/moscowa/map/）与底表；
--   * 缺项与待核项用 loose 字段 verify 显式标注，绝不用 0 或默认值顶替。
-- 本文件是纯数据：装配与判定交给 titles/moscowa/scenarios/init.lua 与 core。

local function cpList(redA, blueA, redB, blueB)
  return {
    { round = 1, side = "tst-red", value = redA },
    { round = 1, side = "tst-blue", value = blueA },
    { round = 6, side = "tst-red", value = redB },
    { round = 9, side = "tst-blue", value = blueB },
  }
end

-- 虚构索引（对应 init.lua 的「调用方索引」入口；不必来自真实作品数据）。
local edges = {}
local units = {}
local function addEdge(id)
  edges[id] = { id = id }
  return id
end
local function addUnit(id)
  units[id] = { id = id }
  return id
end

local sharedEdge = addEdge("tst-edge-shared-1")

-- 第 08 章：舍瓦尔季诺（虚构）
local ch08 = {
  id = "tst-scn-ch08-shevardino",
  title = "TST 第08章 舍瓦尔季诺（虚构）",
  chapter = 8,
  chapter_title = "舍瓦尔季诺（虚构）",
  note = "虚构剧本：只用 tst-* 数值，真实资料未入库。",
  verify = { "date", "time_window", "cp_table", "oob_names", "event_keys" },
  rounds = { ["from"] = 1, to = 12, time = "tst-clock-ch08" },
  cp = cpList(3, 2, 4, 5),
  event_tables = { enabled = true, replacements = { ["tst-event-ch08-a"] = true } },
  reinforcements = {
    { id = "tst-reinf-ch08-1", round = 4, side = "tst-red", unit = addUnit("tst-unit-ch08-a1") },
  },
  map_overrides = {
    { edge = sharedEdge, kind = "bridge", value = true },
    { edge = addEdge("tst-edge-ch08-2"), kind = "terrain", value = "tst-terrain-ch08", ["from"] = 5 },
  },
  oob = {
    { id = "tst-unit-ch08-a1", side = "tst-red", role = "line" },
    { id = "tst-unit-ch08-b1", side = "tst-blue", role = "guard", optional = true },
  },
  continuation = { required = true, rounds = 3, note = "tst-note-ch08" },
  special = { ["tst-special-ch08"] = "tst-value-ch08" },
}

-- 第 09 章：莫斯科河会战（虚构）
local ch09 = {
  id = "tst-scn-ch09-moskva-river",
  title = "TST 第09章 莫斯科河会战（虚构）",
  chapter = 9,
  chapter_title = "莫斯科河会战（虚构）",
  note = "虚构剧本：跨河通行与事件开关均为 tst-* 占位。",
  verify = { "date", "time_window", "cp_table", "oob_names", "river_edges" },
  rounds = { ["from"] = 1, to = 12, time = "tst-clock-ch09" },
  cp = cpList(4, 3, 5, 6),
  event_tables = { enabled = false, replacements = { ["tst-event-ch09-a"] = true, ["tst-event-ch09-b"] = true } },
  reinforcements = {
    { id = "tst-reinf-ch09-1", round = 2, side = "tst-blue", unit = addUnit("tst-unit-ch09-b1") },
    { id = "tst-reinf-ch09-2", round = 8, side = "tst-red", unit = addUnit("tst-unit-ch09-a1") },
  },
  map_overrides = {
    { edge = addEdge("tst-edge-ch09-1"), kind = "river", value = "tst-river-ch09" },
  },
  oob = {
    { id = "tst-unit-ch09-a1", side = "tst-red", role = "line" },
    { id = "tst-unit-ch09-b1", side = "tst-blue", role = "artillery" },
  },
  continuation = { required = false, note = "tst-note-ch09" },
  special = { ["tst-special-ch09"] = "tst-value-ch09" },
}

-- 第 10 章：巴格拉季昂箭堡（虚构）—— T22 往返的起点 / 终点
local ch10 = {
  id = "tst-scn-ch10-fleches",
  title = "TST 第10章 巴格拉季昂箭堡（虚构）",
  chapter = 10,
  chapter_title = "巴格拉季昂箭堡（虚构）",
  note = "虚构剧本：箭堡格与棱线格边均为 tst-* 占位。",
  verify = { "date", "time_window", "cp_table", "oob_names", "fleche_edges" },
  rounds = { ["from"] = 1, to = 12, time = "tst-clock-ch10" },
  cp = cpList(2, 5, 3, 6),
  event_tables = { enabled = true, replacements = { ["tst-event-ch10-a"] = true, ["tst-event-shared"] = true } },
  reinforcements = {
    { id = "tst-reinf-ch10-1", round = 3, side = "tst-red", unit = addUnit("tst-unit-ch10-a1") },
    { id = "tst-reinf-ch10-2", round = 7, side = "tst-blue", unit = addUnit("tst-unit-ch10-b1") },
  },
  map_overrides = {
    { edge = sharedEdge, kind = "terrain", value = "tst-terrain-ch10-fleche" },
    { edge = addEdge("tst-edge-ch10-2"), kind = "ridge", value = "tst-ridge-ch10" },
  },
  oob = {
    { id = "tst-unit-ch10-a1", side = "tst-red", role = "line" },
    { id = "tst-unit-ch10-b1", side = "tst-blue", role = "line", optional = true },
  },
  continuation = { required = true, rounds = 2, note = "tst-note-ch10" },
  special = { ["tst-special-ch10"] = "tst-value-ch10" },
}

-- 第 11 章：大多面堡（虚构）
local ch11 = {
  id = "tst-scn-ch11-redoubt",
  title = "TST 第11章 大多面堡（虚构）",
  chapter = 11,
  chapter_title = "大多面堡（虚构）",
  note = "虚构剧本：堡内外地形与陡坡正面均为 tst-* 占位。",
  verify = { "date", "time_window", "cp_table", "oob_names", "redoubt_edges" },
  rounds = { ["from"] = 1, to = 12, time = "tst-clock-ch11" },
  cp = cpList(5, 1, 6, 2),
  event_tables = { enabled = true, replacements = { ["tst-event-ch11-a"] = true } },
  reinforcements = {
    { id = "tst-reinf-ch11-1", round = 5, side = "tst-blue", unit = addUnit("tst-unit-ch11-b1") },
  },
  map_overrides = {
    { edge = addEdge("tst-edge-ch11-1"), kind = "terrain", value = "tst-terrain-ch11-redoubt" },
  },
  oob = {
    { id = "tst-unit-ch11-b1", side = "tst-blue", role = "guard" },
    { id = "tst-unit-ch11-a1", side = "tst-red", role = "line" },
  },
  continuation = { required = true, rounds = 4, note = "tst-note-ch11" },
  special = { ["tst-special-ch11"] = "tst-value-ch11" },
}

-- 第 12 章：乌季察（虚构）
local ch12 = {
  id = "tst-scn-ch12-utitsa",
  title = "TST 第12章 乌季察（虚构）",
  chapter = 12,
  chapter_title = "乌季察（虚构）",
  note = "虚构剧本：南翼林区与土岗均为 tst-* 占位。",
  verify = { "date", "time_window", "cp_table", "oob_names", "utitsa_edges" },
  rounds = { ["from"] = 1, to = 12, time = "tst-clock-ch12" },
  cp = cpList(1, 4, 2, 5),
  event_tables = { enabled = false, replacements = { ["tst-event-ch12-a"] = true } },
  reinforcements = {
    { id = "tst-reinf-ch12-1", round = 6, side = "tst-red", unit = addUnit("tst-unit-ch12-a1") },
  },
  map_overrides = {
    { edge = addEdge("tst-edge-ch12-1"), kind = "woods", value = "tst-woods-ch12" },
  },
  oob = {
    { id = "tst-unit-ch12-a1", side = "tst-red", role = "line", optional = true },
    { id = "tst-unit-ch12-b1", side = "tst-blue", role = "line" },
  },
  continuation = { required = false, rounds = 1, note = "tst-note-ch12" },
  special = { ["tst-special-ch12"] = "tst-value-ch12" },
}

-- 第 13 章：巴克莱接管指挥（虚构）—— T22 往返的中间站
local ch13 = {
  id = "tst-scn-ch13-barclay",
  title = "TST 第13章 巴克莱接管指挥（虚构）",
  chapter = 13,
  chapter_title = "巴克莱接管指挥（虚构）",
  note = "虚构剧本：指挥权移交写进 special，真实人名 / 日期不入库。",
  verify = { "date", "time_window", "cp_table", "oob_names", "command_transfer" },
  rounds = { ["from"] = 1, to = 12, time = "tst-clock-ch13" },
  cp = cpList(6, 2, 6, 4),
  event_tables = { enabled = true, replacements = { ["tst-event-ch13-a"] = true } },
  reinforcements = {
    { id = "tst-reinf-ch13-1", round = 9, side = "tst-red", unit = addUnit("tst-unit-ch13-a1") },
  },
  map_overrides = {
    { edge = addEdge("tst-edge-ch13-1"), kind = "road", value = "tst-road-ch13" },
  },
  oob = {
    { id = "tst-unit-ch13-a1", side = "tst-red", role = "command" },
    { id = "tst-unit-ch13-b1", side = "tst-blue", role = "line" },
  },
  continuation = { required = false, note = "tst-note-ch13" },
  special = {
    ["tst-special-ch13-command"] = "tst-barclay-transfer",
    ["tst-special-ch13-note"] = "tst-value-ch13",
  },
}

return {
  dir = "titles/moscowa/scenarios/fixtures",
  chapter_map = {
    [8] = "tst-scn-ch08-shevardino",
    [9] = "tst-scn-ch09-moskva-river",
    [10] = "tst-scn-ch10-fleches",
    [11] = "tst-scn-ch11-redoubt",
    [12] = "tst-scn-ch12-utitsa",
    [13] = "tst-scn-ch13-barclay",
  },
  order = {
    "ch08_shevardino.lua",
    "ch09_moskva_river.lua",
    "ch10_fleches.lua",
    "ch11_redoubt.lua",
    "ch12_utitsa.lua",
    "ch13_barclay.lua",
  },
  files = {
    ["ch08_shevardino.lua"] = ch08,
    ["ch09_moskva_river.lua"] = ch09,
    ["ch10_fleches.lua"] = ch10,
    ["ch11_redoubt.lua"] = ch11,
    ["ch12_utitsa.lua"] = ch12,
    ["ch13_barclay.lua"] = ch13,
  },
  units = units,
  edges = edges,
  edgeIndex = edges,
}
