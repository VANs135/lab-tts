-- titles/moscowa/scenarios/init.lua
-- 作品侧（专规）薄装配层：莫斯科瓦战役剧本装配入口。
--
-- 本层只做三件事：
--   1) 把注入的「目录 + 文件表」读成 core 可用的剧本注册表；
--   2) 注入作品侧单位 / 地图（格边）ID 索引，把 chapter 等作品字段标为 loose；
--   3) 暴露作品入口与「待核清单」。
-- 判定逻辑一律委派给 core 的五个接口：validate / load / activate /
-- effectiveEdge / pending。本层不复制也不改写它们的语义。
--
-- 红线：本层是专规，可读作品数据；但不得写共用底图 / 底表，
-- 也不得把真实作品资料写死进代码或夹具。
-- 纯 Lua 5.2（无 goto / // / 位运算 / 5.3 语义），UTF-8 + LF。

local M = {}

M.TITLE = "moscowa"
M.ENTRY_MODULE = "titles.moscowa.scenarios"
M.DEFAULT_DIR = "titles/moscowa/scenarios"

-- core 配置字段：唯一允许进入注册表的键集合。
M.CORE_KEYS = {
  id = true,
  title = true,
  rounds = true,
  cp = true,
  event_tables = true,
  reinforcements = true,
  map_overrides = true,
  oob = true,
  continuation = true,
  special = true,
}

-- 作品侧字段：留在作品条目里，不进 core 配置（core 视未知键为非法）。
M.LOOSE_FIELDS = {
  chapter = true,
  chapter_title = true,
  source = true,
  note = true,
  notes = true,
  verify = true,
  fixtures = true,
  status = true,
  label = true,
  file = true,
  design_note = true,
  todo = true,
}

-- 装配时逐条检查的字段：缺失一律显式登记为待核，绝不补 0 / 默认值。
M.PENDING_FIELDS = {
  "date",
  "time",
  "cp",
  "oob",
  "reinforcements",
  "map_overrides",
  "event_tables",
}

-- 本仓库通规用例一律用 dofile 注入（见 tests/core/scenario.lua），
-- require 只在打包环境里可用，两条路径都留着，都不改 core 本身。
local CORE_REQUIRE_PATHS = {
  "core.an_xxx.engine.scenario",
  "lab-tts-main.core.an_xxx.engine.scenario",
}

local CORE_DOFILE_PATHS = {
  "core/an_xxx/engine/scenario.lua",
}

local UNIT_REQUIRE_PATHS = {
  "titles.moscowa.units.init",
  "titles.moscowa.units",
  "titles.moscowa.units.index",
}

local MAP_REQUIRE_PATHS = {
  "titles.moscowa.map.init",
  "titles.moscowa.map",
  "titles.moscowa.map.edges",
  "titles.moscowa.map.index",
}

local core_cache = nil

local function try_require(path)
  local ok, mod = pcall(require, path)
  if ok and type(mod) == "table" then
    return mod
  end
  return nil
end

-- 取 core 模块（只读，不修改它）。
function M.core()
  if core_cache then
    return core_cache
  end
  for i = 1, #CORE_REQUIRE_PATHS do
    local mod = try_require(CORE_REQUIRE_PATHS[i])
    if mod then
      core_cache = mod
      return mod
    end
  end
  for i = 1, #CORE_DOFILE_PATHS do
    local ok, mod = pcall(dofile, CORE_DOFILE_PATHS[i])
    if ok and type(mod) == "table" then
      core_cache = mod
      return mod
    end
  end
  error("scenario core module not found: " .. CORE_REQUIRE_PATHS[1], 2)
end

function M.has_core()
  local ok = pcall(M.core)
  return ok
end

local function sorted_keys(t)
  local ks = {}
  for k in pairs(t) do
    ks[#ks + 1] = tostring(k)
  end
  table.sort(ks)
  return ks
end

M.sorted_keys = sorted_keys

-- 拆分作品条目：core 配置 / 作品字段 / 未知键。不复制判定语义，只分拣。
function M.split(raw)
  if type(raw) ~= "table" then
    return nil, nil, { "entry_not_table" }
  end
  local cfg, work, unknown = {}, {}, {}
  for k, v in pairs(raw) do
    if M.CORE_KEYS[k] then
      cfg[k] = v
    elseif M.LOOSE_FIELDS[k] then
      work[k] = v
    else
      unknown[#unknown + 1] = tostring(k)
    end
  end
  table.sort(unknown)
  return cfg, work, unknown
end

local function first_table(mod, keys)
  if type(mod) ~= "table" then
    return nil
  end
  for i = 1, #keys do
    local v = mod[keys[i]]
    if type(v) == "table" then
      return v
    end
  end
  return nil
end

-- 注入单位 / 地图（格边）ID 索引：优先用调用方给的，其次走既有作品数据模块。
function M.collect_indexes(opts)
  opts = opts or {}
  local notes = {}
  local idx = {
    units = opts.units or opts.unitIndex,
    edges = opts.edges or opts.edgeIndex,
    edgeIndex = opts.edgeIndex or opts.edges,
  }

  if idx.units == nil then
    local paths = opts.unitModules or UNIT_REQUIRE_PATHS
    for i = 1, #paths do
      local mod = try_require(paths[i])
      local v = first_table(mod, { "units", "unitIndex", "index", "by_id" })
      if v then
        idx.units = v
        idx.unit_module = paths[i]
        break
      end
    end
  end

  if idx.edges == nil then
    local paths = opts.mapModules or MAP_REQUIRE_PATHS
    for i = 1, #paths do
      local mod = try_require(paths[i])
      local v = first_table(mod, { "edges", "edgeIndex", "index", "by_id" })
      if v then
        idx.edges = v
        idx.edgeIndex = v
        idx.map_module = paths[i]
        break
      end
    end
  end

  idx.edgeIndex = idx.edgeIndex or idx.edges

  if idx.units == nil then
    notes[#notes + 1] = "unit_index_missing:caller_must_inject"
  end
  if idx.edges == nil then
    -- 格边 ID 缺失时显式标注，绝不编造空表冒充完整索引。
    notes[#notes + 1] = "edge_index_missing:caller_must_inject"
  end
  idx.notes = notes
  return idx
end

local function list_entries(files, order)
  local names = {}
  if type(order) == "table" and #order > 0 then
    for i = 1, #order do
      names[#names + 1] = order[i]
    end
    return names, "order"
  end
  if type(files) ~= "table" then
    return names, "empty"
  end
  if files[1] ~= nil then
    for i = 1, #files do
      names[#names + 1] = i
    end
    return names, "array"
  end
  return sorted_keys(files), "map"
end

-- 新装配对象。opts:
--   dir       作品目录（默认 titles/moscowa/scenarios）
--   files     文件表：{ [名] = 条目 } 或 { 条目, ... }
--   order     可选：读取顺序（名 / 下标数组）
--   units/map 可选：调用方注入的 ID 索引
--   core      可选：注入 core 模块（默认先 require 再 dofile）
--   extra     可选：透传给 core.activate 的 ctx.extra
function M.new(opts)
  opts = opts or {}
  local assembly = {
    title = opts.title or M.TITLE,
    dir = opts.dir or M.DEFAULT_DIR,
    core_mod = opts.core or M.core(),
    registry = {},
    entries = {},
    order = {},
    loose = sorted_keys(M.LOOSE_FIELDS),
    pending_review = {},
    core_keys = sorted_keys(M.CORE_KEYS),
    indexes = M.collect_indexes(opts),
    extra = opts.extra,
  }
  local files = opts.files or {}
  local names = list_entries(files, opts.order)
  for i = 1, #names do
    local name = names[i]
    local raw = files[name]
    if raw == nil and type(name) == "table" then
      name = name.id or name.file or tostring(i)
      raw = files[i]
    end
    M.register(assembly, name, raw)
  end
  return assembly
end

-- 登记一个剧本条目。缺 id 或缺字段只登记待核，不补默认值。
function M.register(assembly, name, raw)
  local cfg, work, unknown = M.split(raw)
  if cfg == nil then
    assembly.pending_review[#assembly.pending_review + 1] = {
      id = nil,
      file = tostring(name),
      fields = { "entry_not_table" },
      reason = "pending",
    }
    return nil, "entry_not_table"
  end

  local id = raw.id
  if type(id) ~= "string" or id == "" then
    assembly.pending_review[#assembly.pending_review + 1] = {
      id = nil,
      file = tostring(name),
      fields = { "id" },
      reason = "pending",
    }
    return nil, "missing_id"
  end
  if assembly.registry[id] ~= nil then
    return nil, "duplicate_id"
  end

  local pending = {}
  for i = 1, #M.PENDING_FIELDS do
    local f = M.PENDING_FIELDS[i]
    if cfg[f] == nil and work[f] == nil then
      pending[#pending + 1] = f
    end
  end
  for i = 1, #unknown do
    pending[#pending + 1] = "unknown_key_" .. unknown[i]
  end

  -- 作品侧显式待核清单（loose 字段 verify）也逐项登记，绝不当 0 / 默认值处理。
  local verify = work.verify
  if type(verify) == "table" then
    for i = 1, #verify do
      local item = verify[i]
      local name = nil
      if type(item) == "string" then
        name = item
      elseif type(item) == "table" and type(item.field) == "string" then
        name = item.field
      end
      if name ~= nil then
        pending[#pending + 1] = "verify:" .. name
      end
    end
  end

  assembly.registry[id] = cfg
  assembly.entries[id] = {
    id = id,
    file = tostring(name),
    cfg = cfg,
    work = work,
    loose = sorted_keys(work),
    unknown = unknown,
    pending = pending,
  }
  assembly.order[#assembly.order + 1] = id

  if #pending > 0 then
    assembly.pending_review[#assembly.pending_review + 1] = {
      id = id,
      file = tostring(name),
      fields = pending,
      reason = "pending",
    }
  end
  return cfg
end

function M.ids(assembly)
  local out = {}
  for i = 1, #assembly.order do
    out[i] = assembly.order[i]
  end
  return out
end

function M.entry(assembly, id)
  return assembly.entries[id]
end

-- 作品字段（chapter 等 loose 字段）只在这里暴露，不进 core 配置。
function M.work(assembly, id)
  local e = assembly.entries[id]
  if e == nil then
    return nil
  end
  return e.work
end

function M.pending_review(assembly, id)
  if id == nil then
    local out = {}
    for i = 1, #assembly.pending_review do
      out[i] = assembly.pending_review[i]
    end
    return out
  end
  local e = assembly.entries[id]
  if e == nil then
    return nil
  end
  return { id = id, fields = e.pending, reason = "pending" }
end

local function cfg_of(assembly, id_or_cfg)
  if type(id_or_cfg) == "string" then
    return assembly.registry[id_or_cfg]
  end
  return id_or_cfg
end

-- 以下五个函数只做参数整形 + 委派，判定仍然在 core。
function M.validate(assembly, id_or_cfg, opts)
  local o = { edgeIndex = assembly.indexes.edgeIndex }
  if type(opts) == "table" then
    for k, v in pairs(opts) do
      o[k] = v
    end
  end
  return assembly.core_mod.validate(cfg_of(assembly, id_or_cfg), o)
end

function M.load(assembly, id)
  return assembly.core_mod.load(assembly.registry, id)
end

function M.activate(assembly, id, state, opts)
  local o = opts or {}
  local ctx = {
    registry = assembly.registry,
    edgeIndex = o.edgeIndex or assembly.indexes.edgeIndex,
    round = o.round,
    extra = o.extra or assembly.extra,
  }
  return assembly.core_mod.activate(state, id, ctx)
end

function M.effectiveEdge(assembly, state, base)
  return assembly.core_mod.effectiveEdge(state, base)
end

function M.pending(assembly, state)
  return assembly.core_mod.pending(state)
end

-- 作品入口：供上层（TTS 侧 / 测试）取用。
function M.entry_point(assembly)
  return {
    title = assembly.title,
    module = M.ENTRY_MODULE,
    dir = assembly.dir,
    ids = M.ids(assembly),
    loose = assembly.loose,
    core_keys = assembly.core_keys,
    pending = M.pending_review(assembly),
    index_notes = assembly.indexes.notes,
    registry = assembly.registry,
  }
end

-- 可选：从夹具模块装配（夹具本身仍是纯数据）。
function M.from_fixtures(opts)
  opts = opts or {}
  local path = opts.module or "titles/moscowa/scenarios/fixtures/scenarios.lua"
  local mod = opts.fixtures or try_require("titles.moscowa.scenarios.fixtures.scenarios")
  if mod == nil then
    local ok, loaded = pcall(dofile, path)
    if ok and type(loaded) == "table" then
      mod = loaded
    end
  end
  if mod == nil then
    return nil, "fixtures_not_found"
  end
  local files = mod.files or mod
  local merged = {
    dir = opts.dir or mod.dir or M.DEFAULT_DIR,
    files = files,
    order = opts.order or mod.order,
    units = opts.units or mod.units,
    edges = opts.edges or mod.edges,
    edgeIndex = opts.edgeIndex or mod.edgeIndex,
    core = opts.core,
    extra = opts.extra,
    title = opts.title,
  }
  return M.new(merged)
end

return M
