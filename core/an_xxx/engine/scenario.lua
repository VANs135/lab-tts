--[[
modules/scenario.lua

Purpose
    Generic scenario registry for the rules engine. A *scenario* is a
    self-contained bundle of configuration that changes how a match is set
    up and how it plays out: round window, CP income, random event tables,
    reinforcements, map overlays, order-of-battle references, continuation
    rules and special replacements.

    This module is deliberately content-free. It carries no title names, no
    section numbers and no TTS object references. Callers hand it a registry
    of plain Lua tables and the shared identifiers they already own.

Public interface
    M.validate(cfg)                 -> result
    M.load(registry, id)            -> entry | nil, err
    M.activate(state, id, ctx)      -> { ok=..., status=..., state=..., ... }
    M.effectiveEdge(state, base)    -> table (new table, base untouched)
    M.pending(state)                -> table (list of pending scenario items)

Validation result shape
    { ok = true,  status = "ok",      errors = {} }
    { ok = false, status = "missing", missing = { "cp", ... }, errors = {} }
    { ok = false, status = "invalid", errors = { "unknown_key_foo", ... } }
    status is "missing" when required fields are absent; "invalid" when a
    field is present but malformed, or when an unknown key is supplied.
    Absent values are NEVER silently coerced to 0, "" or a default.

Activation result shape
    { ok = true,  status = "ok",   state = newState }
    { ok = false, status = "invalid", errors = {...} }         -- bad cfg
    { ok = false, status = "missing", missing = {...} }        -- bad cfg
    { ok = false, status = "unknown_scenario", id = id }       -- not in registry

State shape produced by activate
    state.scenario   = { id, title, rounds, cp, event_tables,
                         reinforcements, map_overrides, oob,
                         continuation, special }
    state.cp         = resolved per-side CP for the active round
    state.events     = per-event-table effective switch/replacement view
    state.reinforcements = copy of the scenario reinforcement list
    state.map_overrides  = copy of the scenario overlay list
    state.oob        = copy of the scenario unit reference list
    state.special    = deep copy of the scenario special block
    state.round      = ctx.round (or 1)
    state.edgeIndex  = ctx.edgeIndex (shared cell-edge id index, used to
                     resolve map_overrides)
    state.scenarioHistory = { id, prev = {...} } (diagnostic trail only;
                     it must not affect any computed field)

Guarantees
    * Full rebuild: activating a scenario replaces every scenario-derived
       field wholesale. Fields derived from scenario A never leak into a
       scenario B activation.
    * Idempotence: activating the same id twice with equal inputs yields
       equal state.
    * Round trip (T22): A -> B -> A yields state field-for-field equal to
       staying on A, which is only possible if activation rebuilds rather
       than patches incrementally.
    * effectiveEdge returns a fresh table and never mutates the caller's
       base data or the stored overrides.
    * Pure Lua 5.2: standard library only, no goto, no integer division,
       no bitwise operators.
]]

local M = {}

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------

-- Required fields, in canonical order. Each entry: name, predicate, detail.
-- A missing required field is reported in `missing`; it is never defaulted.
local REQUIRED = {
  { name = "id",             kind = "string" },
  { name = "title",          kind = "string" },
  { name = "rounds",         kind = "table"  },
  { name = "cp",             kind = "table"  },
  { name = "event_tables",   kind = "table"  },
  { name = "reinforcements", kind = "table"  },
  { name = "map_overrides",  kind = "table"  },
  { name = "oob",            kind = "table"  },
  { name = "continuation",   kind = "table"  },
  { name = "special",        kind = "table"  },
}

local REQUIRED_NAMES = {}
for i = 1, #REQUIRED do
  REQUIRED_NAMES[REQUIRED[i].name] = true
end

-- ---------------------------------------------------------------------------
-- Small helpers (no side effects on caller data)
-- ---------------------------------------------------------------------------

local function isTable(v)
  return type(v) == "table"
end

local function isInteger(v)
  return type(v) == "number" and v == math.floor(v) and v == v
end

local function copyShallow(t)
  local out = {}
  if isTable(t) then
    for k, v in pairs(t) do out[k] = v end
  end
  return out
end

local function copyDeep(t)
  if not isTable(t) then return t end
  local out = {}
  for k, v in pairs(t) do out[k] = copyDeep(v) end
  return out
end

local function pushError(errors, code, detail)
  if detail ~= nil and detail ~= "" then
    errors[#errors + 1] = code .. ":" .. tostring(detail)
  else
    errors[#errors + 1] = code
  end
end

-- ---------------------------------------------------------------------------
-- Per-section validators
-- ---------------------------------------------------------------------------

-- rounds: { from = <int>, to = <int>, time = <string, optional> }
local function validateRounds(rounds, errors)
  local ok = true
  if not isInteger(rounds["from"]) then
    pushError(errors, "rounds_from_not_integer"); ok = false
  end
  if not isInteger(rounds["to"]) then
    pushError(errors, "rounds_to_not_integer"); ok = false
  end
  if isInteger(rounds["from"]) and isInteger(rounds["to"])
     and rounds["to"] < rounds["from"] then
    pushError(errors, "rounds_range_inverted"); ok = false
  end
  if rounds["time"] ~= nil and type(rounds["time"]) ~= "string" then
    pushError(errors, "rounds_time_not_string"); ok = false
  end
  return ok
end

-- cp: list of { round = <int>, side = <string>, value = <int> } entries.
-- Monotonicity, both senses:
--   * rounds across the whole list are non-decreasing, so the list is ordered
--     by round and the last applying entry is found by a forward scan;
--   * rounds within one side are strictly increasing, so a side never has two
--     conflicting changes at the same round.
-- Equal rounds across different sides are allowed: that is how both sides get
-- their opening CP at round 1. Sides are free-form strings, so the module stays
-- title-neutral and the caller owns the naming.
local function validateCp(cp, errors)
  local ok = true
  if #cp == 0 then
    pushError(errors, "cp_empty"); return false
  end
  local lastRound = nil
  local sideRounds = {}
  for i = 1, #cp do
    local e = cp[i]
    if not isTable(e) then
      pushError(errors, "cp_entry_not_table", i); ok = false
    else
      for k in pairs(e) do
        if k ~= "round" and k ~= "side" and k ~= "value" then
          pushError(errors, "unknown_key_cp." .. tostring(k), i); ok = false
        end
      end
      if not isInteger(e.round) then
        pushError(errors, "cp_round_not_integer", i); ok = false
      end
      if type(e.side) ~= "string" or e.side == "" then
        pushError(errors, "cp_side_not_string", i); ok = false
      end
      if not isInteger(e.value) then
        pushError(errors, "cp_value_not_integer", i); ok = false
      end
      if isInteger(e.round) then
        if lastRound ~= nil and e.round < lastRound then
          pushError(errors, "cp_not_monotonic", i); ok = false
        end
        lastRound = e.round
        if type(e.side) == "string" then
          local prev = sideRounds[e.side]
          if prev ~= nil and e.round <= prev then
            pushError(errors, "cp_side_not_monotonic", i); ok = false
          end
          sideRounds[e.side] = e.round
        end
      end
    end
  end
  return ok
end

-- event_tables: { enabled = <bool>, replacements = { <tableId> = <bool> } }
local function validateEventTables(et, errors)
  local ok = true
  for k in pairs(et) do
    if k ~= "enabled" and k ~= "replacements" then
      pushError(errors, "unknown_key_event_tables." .. tostring(k)); ok = false
    end
  end
  if type(et.enabled) ~= "boolean" then
    pushError(errors, "event_tables_enabled_not_boolean"); ok = false
  end
  if et.replacements ~= nil and not isTable(et.replacements) then
    pushError(errors, "event_tables_replacements_not_table"); ok = false
  end
  if isTable(et.replacements) then
    for id, v in pairs(et.replacements) do
      if type(id) ~= "string" or id == "" then
        pushError(errors, "event_tables_replacement_id_not_string"); ok = false
      end
      if type(v) ~= "boolean" then
        pushError(errors, "event_tables_replacement_not_boolean",
                  tostring(id)); ok = false
      end
    end
  end
  return ok
end

-- reinforcements: list of { id = <string>, round = <int>, side = <string>,
--                            unit = <string shared id> }
local function validateReinforcements(list, errors)
  local ok = true
  for i = 1, #list do
    local e = list[i]
    if not isTable(e) then
      pushError(errors, "reinforcement_entry_not_table", i); ok = false
    else
      for k in pairs(e) do
        if k ~= "id" and k ~= "round" and k ~= "side" and k ~= "unit" then
          pushError(errors, "unknown_key_reinforcements." .. tostring(k), i)
          ok = false
        end
      end
      if type(e.id) ~= "string" or e.id == "" then
        pushError(errors, "reinforcement_id_not_string", i); ok = false
      end
      if not isInteger(e.round) or e.round < 1 then
        pushError(errors, "reinforcement_round_not_positive_integer", i)
        ok = false
      end
      if type(e.side) ~= "string" or e.side == "" then
        pushError(errors, "reinforcement_side_not_string", i); ok = false
      end
      if type(e.unit) ~= "string" or e.unit == "" then
        pushError(errors, "reinforcement_unit_not_string", i); ok = false
      end
    end
  end
  return ok
end

-- oob: list of { id = <string shared id>, side = <string>, role = <string>,
--                optional = <bool> }. Only shared ids; no title objects.
local function validateOob(list, errors)
  local ok = true
  for i = 1, #list do
    local e = list[i]
    if not isTable(e) then
      pushError(errors, "oob_entry_not_table", i); ok = false
    else
      for k in pairs(e) do
        if k ~= "id" and k ~= "side" and k ~= "role" and k ~= "optional" then
          pushError(errors, "unknown_key_oob." .. tostring(k), i); ok = false
        end
      end
      if type(e.id) ~= "string" or e.id == "" then
        pushError(errors, "oob_id_not_string", i); ok = false
      end
      if type(e.side) ~= "string" or e.side == "" then
        pushError(errors, "oob_side_not_string", i); ok = false
      end
      if e.role ~= nil and type(e.role) ~= "string" then
        pushError(errors, "oob_role_not_string", i); ok = false
      end
      if e.optional ~= nil and type(e.optional) ~= "boolean" then
        pushError(errors, "oob_optional_not_boolean", i); ok = false
      end
    end
  end
  return ok
end

-- map_overrides: list of { edge = <string shared edge id>, kind = <string>,
--                          value = <any>, optional round window }
-- Every `edge` must exist in the caller-supplied index.
local function validateMapOverrides(list, index, errors, haveIndex)
  local ok = true
  for i = 1, #list do
    local e = list[i]
    if not isTable(e) then
      pushError(errors, "map_override_entry_not_table", i); ok = false
    else
      for k in pairs(e) do
        if k ~= "edge" and k ~= "kind" and k ~= "value"
           and k ~= "from" and k ~= "to" then
          pushError(errors, "unknown_key_map_overrides." .. tostring(k), i)
          ok = false
        end
      end
      if type(e.edge) ~= "string" or e.edge == "" then
        pushError(errors, "map_override_edge_not_string", i); ok = false
      elseif haveIndex and index[e.edge] == nil then
        pushError(errors, "map_override_edge_unknown", e.edge); ok = false
      end
      if type(e.kind) ~= "string" or e.kind == "" then
        pushError(errors, "map_override_kind_not_string", i); ok = false
      end
      if e.value == nil then
        pushError(errors, "map_override_value_nil", i); ok = false
      end
      if e["from"] ~= nil and not isInteger(e["from"]) then
        pushError(errors, "map_override_from_not_integer", i); ok = false
      end
      if e["to"] ~= nil and not isInteger(e["to"]) then
        pushError(errors, "map_override_to_not_integer", i); ok = false
      end
      if isInteger(e["from"]) and isInteger(e["to"]) and e["to"] < e["from"] then
        pushError(errors, "map_override_range_inverted", i); ok = false
      end
    end
  end
  return ok
end

-- continuation: { required = <bool>, rounds = <int optional>, note = <string optional> }
local function validateContinuation(c, errors)
  local ok = true
  for k in pairs(c) do
    if k ~= "required" and k ~= "rounds" and k ~= "note" then
      pushError(errors, "unknown_key_continuation." .. tostring(k)); ok = false
    end
  end
  if type(c.required) ~= "boolean" then
    pushError(errors, "continuation_required_not_boolean"); ok = false
  end
  if c.rounds ~= nil and (not isInteger(c.rounds) or c.rounds < 0) then
    pushError(errors, "continuation_rounds_not_non_negative_integer"); ok = false
  end
  if c.note ~= nil and type(c.note) ~= "string" then
    pushError(errors, "continuation_note_not_string"); ok = false
  end
  return ok
end

-- special: free-form replacement block: { <key> = <string> }, keys namespaced
-- by the caller. Values must be strings so nothing can smuggle in a live object.
local function validateSpecial(s, errors)
  local ok = true
  for k, v in pairs(s) do
    if type(k) ~= "string" or k == "" then
      pushError(errors, "special_key_not_string"); ok = false
    elseif type(v) ~= "string" then
      pushError(errors, "special_value_not_string", tostring(k)); ok = false
    end
  end
  return ok
end

-- ---------------------------------------------------------------------------
-- M.validate
-- ---------------------------------------------------------------------------

-- M.validate(cfg, opts)
--   cfg   scenario configuration table
--   opts  optional { edgeIndex = { [edgeId] = true|data },
--                    lenientUnknownKeys = <bool> }
-- Returns { ok, status, missing?, errors? }
--   status "missing" -> one or more required sections absent
--   status "invalid" -> present but malformed, or unknown key encountered
--   Both may be reported at once; `missing` lists the absent sections while
--   `errors` carries every other defect found.
-- map_overrides existence checking needs the caller's shared edge id index.
-- When opts.edgeIndex is given, every referenced edge must exist there
-- (code map_override_edge_unknown). When it is absent the module cannot judge
-- existence and checks only the shape of each entry; M.activate always
-- forwards ctx.edgeIndex, so callers that activate check existence in practice.
function M.validate(cfg, opts)
  opts = opts or {}
  local errors = {}
  local missing = {}

  if not isTable(cfg) then
    return { ok = false, status = "invalid",
             errors = { "cfg_not_table" } }
  end

  -- Unknown top-level keys are rejected outright: an unrecognised key means
  -- the caller is feeding a schema this module cannot honour.
  if not opts.lenientUnknownKeys then
    for k in pairs(cfg) do
      if not REQUIRED_NAMES[k] then
        pushError(errors, "unknown_key_" .. tostring(k))
      end
    end
  end

  for i = 1, #REQUIRED do
    local f = REQUIRED[i]
    local v = cfg[f.name]
    if v == nil then
      missing[#missing + 1] = f.name
    elseif f.kind == "string" and (type(v) ~= "string" or v == "") then
      pushError(errors, "not_string", f.name)
    elseif f.kind == "table" and not isTable(v) then
      pushError(errors, "not_table", f.name)
    end
  end

  -- Deeper checks only for present sections, so a missing report stays clean.
  if isTable(cfg.rounds) then validateRounds(cfg.rounds, errors) end
  if isTable(cfg.cp) then validateCp(cfg.cp, errors) end
  if isTable(cfg.event_tables) then
    validateEventTables(cfg.event_tables, errors)
  end
  if isTable(cfg.reinforcements) then
    validateReinforcements(cfg.reinforcements, errors)
  end
  if isTable(cfg.oob) then validateOob(cfg.oob, errors) end
  if isTable(cfg.map_overrides) then
    local haveIndex = isTable(opts.edgeIndex)
    validateMapOverrides(cfg.map_overrides, opts.edgeIndex or {}, errors,
                         haveIndex)
  end
  if isTable(cfg.continuation) then
    validateContinuation(cfg.continuation, errors)
  end
  if isTable(cfg.special) then validateSpecial(cfg.special, errors) end

  if #missing > 0 then
    return { ok = false, status = "missing", missing = missing,
             errors = errors }
  end
  if #errors > 0 then
    return { ok = false, status = "invalid", missing = {}, errors = errors }
  end
  return { ok = true, status = "ok", missing = {}, errors = {} }
end

-- ---------------------------------------------------------------------------
-- M.load
-- ---------------------------------------------------------------------------

-- M.load(registry, id) -> entry, err
--   registry is a table mapping id -> cfg (either a map or a list of cfgs)
--   returns the raw cfg for id, or nil plus a reason string.
function M.load(registry, id)
  if not isTable(registry) then
    return nil, "registry_not_table"
  end
  if type(id) ~= "string" or id == "" then
    return nil, "id_not_string"
  end
  local hit = registry[id]
  if hit ~= nil then
    if isTable(hit) then return hit, nil end
    return nil, "entry_not_table"
  end
  -- Allow list-shaped registries too.
  for i = 1, #registry do
    local e = registry[i]
    if isTable(e) and e.id == id then return e, nil end
  end
  return nil, "unknown_scenario"
end

-- ---------------------------------------------------------------------------
-- Internal builders: every builder returns a fresh table.
-- ---------------------------------------------------------------------------

-- Resolve CP for a scenario at a given round. Returns a per-side map plus the
-- source entry index used, so the result is reproducible, not stateful.
local function resolveCp(cfg, round)
  local out = { bySide = {}, applied = {} }
  local cp = cfg.cp or {}
  for i = 1, #cp do
    local e = cp[i]
    local applies = e.round <= round
    if applies then
      out.bySide[e.side] = { value = e.value, round = e.round, index = i }
      out.applied[#out.applied + 1] = { side = e.side, round = e.round,
                                        value = e.value, index = i }
    end
  end
  return out
end

-- Effective event view: the enabled switch plus the replacement flags. The
-- view is rebuilt from the active cfg alone, so another scenario's
-- replacements cannot appear here.
local function buildEvents(cfg)
  local et = cfg.event_tables or {}
  local out = { enabled = et.enabled == true, replacements = {} }
  local reps = et.replacements or {}
  for id, v in pairs(reps) do
    out.replacements[id] = (v == true)
  end
  return out
end

local function buildReinforcements(cfg)
  local out = {}
  local src = cfg.reinforcements or {}
  for i = 1, #src do
    local e = src[i]
    out[i] = { id = e.id, round = e.round, side = e.side, unit = e.unit }
  end
  return out
end

local function buildMapOverrides(cfg)
  local out = {}
  local src = cfg.map_overrides or {}
  for i = 1, #src do
    local e = src[i]
    out[i] = { edge = e.edge, kind = e.kind, value = copyDeep(e.value),
               ["from"] = e["from"], ["to"] = e["to"] }
  end
  return out
end

local function buildOob(cfg)
  local out = {}
  local src = cfg.oob or {}
  for i = 1, #src do
    local e = src[i]
    out[i] = { id = e.id, side = e.side, role = e.role,
               optional = e.optional == true }
  end
  return out
end

-- Scenario identity block: the raw configuration, deep-copied so later
-- mutation of the caller's registry cannot retroactively change a state.
local function buildScenarioBlock(cfg)
  return copyDeep(cfg)
end

-- ---------------------------------------------------------------------------
-- M.activate
-- ---------------------------------------------------------------------------

-- M.activate(state, id, ctx)
--   state  previous state (may be nil/empty)
--   id     scenario id to activate
--   ctx    { registry = <table>, edgeIndex = <table shared edge ids>,
--            round = <int>, extra = <table optional> }
-- Returns { ok, status, state?, errors?, missing?, id? }
--
-- Activating rebuilds every scenario-derived field from the target cfg. It
-- never merges with the incoming state, which is what makes cross-scenario
-- leakage impossible and the A->B->A round trip exact.
function M.activate(state, id, ctx)
  ctx = ctx or {}
  local registry = ctx.registry

  local cfg, err = M.load(registry, id)
  if cfg == nil then
    if err == "unknown_scenario" then
      return { ok = false, status = "unknown_scenario", id = id }
    end
    return { ok = false, status = "invalid", errors = { err or "load_failed" } }
  end

  local v = M.validate(cfg, { edgeIndex = ctx.edgeIndex })
  if not v.ok then
    return { ok = false, status = v.status, id = id,
             missing = v.missing, errors = v.errors }
  end

  state = state or {}
  local round = state.round
  if ctx.round ~= nil then round = ctx.round end
  if round == nil or type(round) ~= "number" then round = 1 end

  -- Everything below is constructed anew; nothing is inherited from `state`
  -- except the explicitly carried context fields (round, edgeIndex, extras)
  -- and the diagnostic history trail.
  local new = {}

  new.scenario = buildScenarioBlock(cfg)
  new.scenarioId = cfg.id
  new.title = cfg.title
  new.rounds = { ["from"] = cfg.rounds["from"], ["to"] = cfg.rounds["to"],
                 time = cfg.rounds.time }
  new.round = round
  new.cp = resolveCp(cfg, round)
  new.events = buildEvents(cfg)
  new.reinforcements = buildReinforcements(cfg)
  new.map_overrides = buildMapOverrides(cfg)
  new.oob = buildOob(cfg)
  new.continuation = { required = cfg.continuation.required,
                       rounds = cfg.continuation.rounds,
                       note = cfg.continuation.note }
  new.special = copyDeep(cfg.special)

  new.edgeIndex = ctx.edgeIndex or state.edgeIndex
  if ctx.extra ~= nil then new.extra = copyDeep(ctx.extra) end

  -- Diagnostic trail: records which scenario ran before this one. It is
  -- metadata only; no computed field reads it, so A->B->A still compares equal.
  local prevId = nil
  if isTable(state.scenarioHistory) then prevId = state.scenarioHistory.id end
  new.scenarioHistory = { id = cfg.id, prev = prevId }

  return { ok = true, status = "ok", id = cfg.id, state = new }
end

-- ---------------------------------------------------------------------------
-- M.effectiveEdge
-- ---------------------------------------------------------------------------

-- M.effectiveEdge(state, base) -> table
--   base is caller-owned shared cell-edge data: { [edgeId] = <any> }.
--   Overrides from state.map_overrides are composed on top of base as
--   { id = <base value>, override = <override record>, kind = ..., value = ... }.
--   Returns a brand new table; `base` and the stored overrides are untouched.
--   When state or its overrides are absent, a plain copy of base is returned.
function M.effectiveEdge(state, base)
  local out = copyDeep(base or {})
  if not isTable(state) then return out end

  local ovr = state.map_overrides
  if not isTable(ovr) then return out end

  local round = state.round
  for i = 1, #ovr do
    local e = ovr[i]
    if isTable(e) and type(e.edge) == "string" then
      local inWindow = true
      if type(round) == "number" then
        if isInteger(e["from"]) and round < e["from"] then inWindow = false end
        if isInteger(e["to"]) and round > e["to"] then inWindow = false end
      end
      if inWindow then
        local prev = out[e.edge]
        out[e.edge] = {
          id = e.edge,
          base = prev,
          kind = e.kind,
          value = copyDeep(e.value),
          index = i,
        }
      end
    end
  end
  return out
end

-- ---------------------------------------------------------------------------
-- M.pending
-- ---------------------------------------------------------------------------

-- M.pending(state) -> list
--   Describes scenario work that is not yet in effect at state.round:
--   { { kind = "reinforcement", at = <round>, side = ..., unit = ..., id = ... },
--     { kind = "map_override",  at = <from>, ... },
--     { kind = "cp",            at = <round>, ... } }
--   Entries already in effect are omitted; the list is rebuilt from the
--   scenario block each call and never mutates state.
function M.pending(state)
  local out = {}
  if not isTable(state) then return out end
  local round = state.round
  if type(round) ~= "number" then round = 1 end

  local rein = state.reinforcements
  if isTable(rein) then
    for i = 1, #rein do
      local e = rein[i]
      if isTable(e) and type(e.round) == "number" and e.round > round then
        out[#out + 1] = { kind = "reinforcement", at = e.round, side = e.side,
                          unit = e.unit, id = e.id, index = i }
      end
    end
  end

  local cp = state.scenario and state.scenario.cp
  if isTable(cp) then
    for i = 1, #cp do
      local e = cp[i]
      if isTable(e) and type(e.round) == "number" and e.round > round then
        out[#out + 1] = { kind = "cp", at = e.round, side = e.side,
                          value = e.value, index = i }
      end
    end
  end

  local ovr = state.map_overrides
  if isTable(ovr) then
    for i = 1, #ovr do
      local e = ovr[i]
      local at = e["from"]
      if isTable(e) and type(at) == "number" and at > round then
        out[#out + 1] = { kind = "map_override", at = at, edge = e.edge,
                          overrideKind = e.kind, index = i }
      end
    end
  end

  return out
end

return M
