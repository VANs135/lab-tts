-- 通规 18.6／18.6.1／18.12 与 17.1.4、20.1.6、8.2：反炮兵与弹药车爆炸的连锁结算骨架（Issue #94 第一段）。
--
-- 本模块只做「编排 + 去重」，不写任何表值、不掷骰、不改调用方状态：
--   18.6    反炮兵以自然骰查表（不应用骰移）        → rules/artillery.lua  M.counterBattery
--   18.6.1  弹药车爆炸结果表（骰点→损失/毁炮/邻格）  → 本模块按调用方注入的已校读表查
--   18.12   火炮损毁（单骰，条件分行）              → rules/artillery.lua  M.destroy
--   17.1    混栈损失（正常伤亡 + 附加爆炸合并一次）  → rules/casualty.lua  M.allocate
--   20.1    士气（事件 + (unit, source) 去重）      → rules/morale.lua    newEvent/addReason/resolve
--   8.2     将领伤亡（自然骰、致命伤并入同一 morale_event）→ rules/leader.lua M.resolve
--   退场     本模块只登记 removals（谁因何条款退场），由调用方执行实际移除
--
-- 缺什么一律显式报出，绝不当作 0：
--   blocked / unproofread_table             表未注入，或 status 不是已校读（缺哪张见 requires_tables）
--   blocked / missing_table_cell            表已校读但没有该骰点／该格的格子（requires_tables 同表）
--   blocked / required_input_missing        缺必需输入（骰点、原因、目标单位、相邻格清单）
--   blocked / required_table_field_missing  表格子未声明链条必须读取的字段
--   blocked / unsupported_table_shape       只给了行式表（rows），本骨架未接入
--   missing / *_module_missing              缺下游模块能力（casualty／morale／leader），显式报缺
--
-- 表状态门（TABLE_STATUS_OK）：status = "proofread" 或 "proofread_against_user_scan"。
-- 显式标为非校读（如 "transcribed_needs_proofread"）→ 一律 blocked，不猜数值、不当 0。
-- 通规用例的自造最小表以 id 前缀 "synth-" 声明（与 tests/core/artillery.lua 的 synthetic() 同一约定）：
-- 只有「根本没写 status 字段」的自造表可豁免；写了非校读 status 的自造表同样 blocked。
--
-- 去重键（同一来源只结算一次）：
--   event_id|step|counter_battery_explosion_chain    整条连锁（同一事件第二次调用直接返回重复）
--   event_id|ammo|<弹药来源 guid>                     弹药（正常伤亡与附加爆炸共源时不重复扣弹）
--   event_id|removal|<单位 id>|<退场原因>              实体退场（爆炸表与毁炮表同结论只登记一次）
--   士气修正沿用 rules/morale.lua 的 (unit, source) 去重（20.1.6 同一事件只掷一次）
-- 调用方可传 spec.ledger 跨调用续用账本；不传则本次新建并在结果里回传（result.ledger）。

local function make(deps)
    assert(type(deps) == "table" and type(deps.artillery) == "table"
        and type(deps.artillery.counterBattery) == "function"
        and type(deps.artillery.destroy) == "function"
        and type(deps.artillery.ammo) == "function",
        "artillery module required")

    local artillery = deps.artillery
    local casualty = deps.casualty
    local morale = deps.morale
    local leader = deps.leader

local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then
        for key, value in pairs(fields) do out[key] = value end
    end
    return out
end

local function integer(value)
    return type(value) == "number" and value == math.floor(value)
end

local function nonEmpty(value)
    return type(value) == "string" and value ~= ""
end

local TABLE_STATUS_OK = { proofread = true, proofread_against_user_scan = true }
local SYNTHETIC_PREFIX = "synth-"

local function syntheticTable(table_data)
    return type(table_data) == "table" and type(table_data.id) == "string"
        and table_data.id:sub(1, #SYNTHETIC_PREFIX) == SYNTHETIC_PREFIX
end

-- 表状态门：缺表、显式未校读、未声明校读的（非自造）表一律不许进链条。
local function requireProofreadTable(table_data)
    if type(table_data) ~= "table" then
        return { ok = false, detail = "table_not_injected" }
    end
    if table_data.status ~= nil and not TABLE_STATUS_OK[table_data.status] then
        return { ok = false, detail = "table_status_not_proofread", status = table_data.status }
    end
    if table_data.status == nil and not syntheticTable(table_data) then
        return { ok = false, detail = "table_status_not_declared" }
    end
    if type(table_data.cells) ~= "table" and type(table_data.rows) ~= "table" then
        return { ok = false, detail = "table_has_no_cells_or_rows" }
    end
    return { ok = true, table = table_data }
end

-- 18.15.2 同一套骰刻度；默认走本仓有序双骰 11–66（6.0–6.1），未知刻度名不猜。
local DICE_SCALES = {
    order_2d6 = function(value)
        if not integer(value) or value < 11 or value > 66 then return false end
        local tens, ones = math.floor(value / 10), value % 10
        return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
    end,
    sum_2d6 = function(value) return integer(value) and value >= 2 and value <= 12 end,
    single_d6 = function(value) return integer(value) and value >= 1 and value <= 6 end,
    zero_to_nine = function(value) return integer(value) and value >= 0 and value <= 9 end
}
local DEFAULT_DICE_SCALE = "order_2d6"

-- 本骨架只认 cells[键] 与 cells.default；只有行式表（rows）时显式报形状不支持，不猜行。
local function lookupCell(table_data, value)
    local cells = table_data.cells
    if type(cells) ~= "table" then
        return nil, "unsupported_table_shape", "rows_table_not_supported_by_skeleton"
    end
    local cell = cells[tostring(value)]
    if cell == nil then cell = cells.default end
    if cell == nil then return nil, "missing_table_cell", "table_cell_missing" end
    return cell, nil, nil
end

local function cellKind(cell)
    if type(cell) ~= "table" then return "other" end
    local kind = cell.kind
    if kind == "result" or kind == "no_effect" or kind == "blank" then return kind end
    if cell.code ~= nil or cell.effects ~= nil then return "result" end
    return "other"
end

-- 表格子里明文声明的损失点数（loss／losses）。没写就保持 nil，不补 0。
local function statedLosses(effects)
    if type(effects) ~= "table" then return nil, nil end
    local loss, losses = effects.loss, effects.losses
    if loss ~= nil and losses ~= nil and loss ~= losses then return nil, "conflicting_declared_losses" end
    local value = loss
    if value == nil then value = losses end
    if value == nil then return nil, nil end
    if not integer(value) or value < 0 then return nil, "declared_losses_must_be_a_non_negative_integer" end
    return value, nil
end

local function declaredFlag(source, name)
    if type(source) ~= "table" then return false, nil end
    local value = source[name]
    if value == nil then return false, nil end
    if type(value) ~= "boolean" then return nil, name .. "_must_be_boolean" end
    return value, nil
end

local function newLedger(seed)
    if type(seed) == "table" then
        if type(seed.ammo) ~= "table" then seed.ammo = {} end
        if type(seed.steps) ~= "table" then seed.steps = {} end
        if type(seed.removals) ~= "table" then seed.removals = {} end
        if type(seed.duplicates) ~= "number" then seed.duplicates = 0 end
        return seed
    end
    return { ammo = {}, steps = {}, removals = {}, duplicates = 0 }
end

-- 目标火炮的兜底位置：spec.target_gun 未给时退回 spec.destroy.gun（都缺即 required_input_missing）。
local function fallbackGun(spec)
    if type(spec.destroy) == "table" and type(spec.destroy.gun) == "table" then return spec.destroy.gun end
    return nil
end

local function caissonUnitOf(effects, spec)
    if type(effects) == "table" and nonEmpty(effects.caisson_unit) then return effects.caisson_unit end
    if type(spec.caisson) == "table" and nonEmpty(spec.caisson.unit) then return spec.caisson.unit end
    return nil
end

-- 18.6／18.6.1／18.12 + 17.1.4 + 8.2 的一次连锁结算。
-- spec = {
--   event_id = "cb-1",                          -- 必填：去重与士气事件的根
--   counter_battery = { dice = 65, table = {...}, target = {...} },   -- 必填；禁 dice_shift／modified_dice
--   explosion = { dice = 63, table = {...} },   -- 爆炸结果表（未注入即 blocked/unproofread_table）
--   destroy = { die = 3, table = {...}, condition = "...", gun = {...} },
--   adjacency = { table = {...} },              -- 邻格适用条件表
--   adjacent_units = { { hex = "h2", stack = {...}, dice = 41, leaders = {...} }, ... },
--   target_gun = { unit = "gun-1", kind = "artillery", state = "deployed" },
--   caisson = { unit = "caisson-1" },
--   stack = {...}, stack_hex = "h1",            -- 混栈损失（casualty.allocate 形态）
--   morale_stack = {...},                       -- 同一批单位的 morale 值（morale.resolve 形态）
--   morale = { dice = 43 },                     -- 混栈士气的掷骰
--   loss_cause = "fire_combat",                 -- 17.1 损失原因由调用方声明，本模块不替条文选
--   attack = { kind = "artillery", band = "short" },
--   leader_check = { event = "fire", leaders = {...}, selection = {...}, die = 3, table = {...},
--                    stacked_units = {...}, leader_morale_bonus = 2 },
--   ammo = { charges = { { source_guid = "caisson-1", cause = "counter_battery",
--                         gun = { unit = "gun-1", kind = "artillery", state = "deployed",
--                                 nationality = "FR", caliber = "12", ammo_remaining = 2 },
--                         has_ammo = true, fire_kind = "offensive", supply = { source = "inherent" } } } },
--   ledger = {...}                              -- 可选：跨调用续用的去重账本
-- }
function M.settle(spec)
    local trace = { clause = { "18.6", "18.6.1", "18.12", "17.1.4", "20.1.6", "8.2" }, natural_dice_only = true }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if not nonEmpty(spec.event_id) then return result("missing", "event_id_missing", trace) end
    local event_id = spec.event_id
    trace.event = event_id

    local cb_spec = spec.counter_battery
    if type(cb_spec) ~= "table" then return result("missing", "counter_battery_spec_missing", trace) end
    -- 不混用修正骰与自然骰：链条边界直接拒绝任何骰移／修正骰，不做「按修正值反推自然值」。
    local dice_shift = cb_spec.dice_shift
    if dice_shift == nil then dice_shift = spec.dice_shift end
    local modified_dice = cb_spec.modified_dice
    if modified_dice == nil then modified_dice = spec.modified_dice end
    if dice_shift ~= nil or modified_dice ~= nil then
        return result("invalid", "chain_uses_natural_dice_only", trace,
            { dice_shift = dice_shift, modified_dice = modified_dice })
    end
    if cb_spec.dice == nil then return result("missing", "natural_dice_missing", trace) end
    trace.natural_dice = cb_spec.dice

    local ledger = newLedger(spec.ledger)
    local steps = {}
    local notes = {}
    local dedupe_counts = { steps = 0, ammo = 0, removals = 0 }

    local function key(scope, source)
        return event_id .. "|" .. scope .. "|" .. tostring(source)
    end

    local function firstTime(list, k, counter)
        if list[k] then
            ledger.duplicates = ledger.duplicates + 1
            if counter then dedupe_counts[counter] = dedupe_counts[counter] + 1 end
            return false
        end
        list[k] = true
        return true
    end

    local overall, overall_reason = "ok", nil
    local function noteStatus(status, reason)
        if overall == "ok" and status ~= "ok" then
            overall, overall_reason = status, reason
        end
    end

    local function finish(status, reason, fields)
        local out = result(status, reason, trace, fields)
        out.ledger = ledger
        out.steps = steps
        out.notes = notes
        out.dedupe = {
            key = key("step", "counter_battery_explosion_chain"),
            duplicates = ledger.duplicates,
            steps = dedupe_counts.steps,
            ammo = dedupe_counts.ammo,
            removals = dedupe_counts.removals
        }
        return out
    end

    local function failBlocked(info)
        local fields = {}
        for k, v in pairs(info) do fields[k] = v end
        fields.blocked_reason = info.code
        fields.blocked_detail = info.detail
        if info.requires_tables then fields.requires_tables = info.requires_tables end
        if info.requires_inputs then fields.requires_inputs = info.requires_inputs end
        if info.requires_fields then fields.requires_fields = info.requires_fields end
        return finish("blocked", info.code, fields)
    end

    local function gateTable(table_data, declared_id)
        local check = requireProofreadTable(table_data)
        if check.ok then return check.table, nil end
        return nil, { code = "unproofread_table", detail = check.detail,
            requires_tables = { declared_id }, blocked_status = check.status }
    end

    local function skipped(reason)
        return { status = "ok", reason = reason }
    end

    local function lookupOrBlock(table_data, value, declared_id, extra)
        local cell, code, detail = lookupCell(table_data, value)
        if cell then return cell, nil end
        local info = { code = code, detail = detail, requires_tables = { declared_id } }
        if extra then
            for k, v in pairs(extra) do info[k] = v end
        end
        return nil, info
    end

    -- 同一来源只结算一次：整条连锁在同一事件内只跑一次。
    if not firstTime(ledger.steps, key("step", "counter_battery_explosion_chain"), "steps") then
        return finish("ok", "already_settled_for_this_event", {
            duplicate = true, dedupe_key = key("step", "counter_battery_explosion_chain"),
            removals = {}, ammo_spent = 0
        })
    end

    local removal_list = {}
    local function addRemoval(unit, reason, clause, source)
        if not nonEmpty(unit) then return false end
        if not firstTime(ledger.removals, key("removal", unit .. "|" .. reason), "removals") then
            return false
        end
        removal_list[#removal_list + 1] = { unit = unit, reason = reason, clause = clause, source = source }
        return true
    end

    -- 1) 18.6 反炮兵：自然骰、只查表、不掷骰 ---------------------------------
    local cb_table, cb_block = gateTable(cb_spec.table, "artillery_counter_battery")
    if not cb_table then return failBlocked(cb_block) end
    local cb = artillery.counterBattery({ dice = cb_spec.dice, table = cb_table, target = cb_spec.target })
    if type(cb) ~= "table" then return result("invalid", "counter_battery_returned_non_table", trace) end

    local cb_losses, cb_loss_problem = statedLosses(cb.effects)
    if cb_loss_problem then
        return result("invalid", cb_loss_problem, trace, { table = "artillery_counter_battery" })
    end
    steps.counter_battery = {
        status = cb.status, reason = cb.reason, code = cb.code, effects = cb.effects, cell = cb.cell,
        losses = cb_losses, losses_declared = cb_losses ~= nil, dice = cb_spec.dice, trace = cb.trace
    }

    if cb.status == "missing" then
        if cb.reason == "table_missing" or cb.reason == "table_has_no_cells" then
            return failBlocked({ code = "missing_table_cell", detail = cb.reason,
                requires_tables = { "artillery_counter_battery" } })
        end
        return finish("missing", cb.reason, { delegate = "artillery.counterBattery" })
    end
    if cb.status == "invalid" then
        return finish("invalid", cb.reason, { delegate = "artillery.counterBattery" })
    end

    -- 2) 18.6.1 弹药车爆炸：只在反炮兵结果明文声明爆炸时进入 ------------------
    local explosion_trigger = false
    if type(cb.effects) == "table" then
        local names = { "explosion", "ammo_explosion", "caisson_explosion" }
        for index = 1, #names do
            local flag, problem = declaredFlag(cb.effects, names[index])
            if problem then
                return result("invalid", problem, trace,
                    { table = "artillery_counter_battery", field = names[index] })
            end
            if flag then explosion_trigger = true end
        end
    end

    local explosion_losses
    local explosion_effects
    local gun_destroyed_declared, caisson_destroyed_declared = false, false
    local destroy_check, adjacent_declared = false, false

    if not explosion_trigger then
        steps.explosion = { triggered = false, status = "ok", reason = "no_explosion_declared" }
        steps.destroy = skipped("explosion_not_triggered")
        steps.adjacent = skipped("explosion_not_triggered")
    else
        local ex_spec = spec.explosion
        if type(ex_spec) ~= "table" then return result("missing", "explosion_spec_missing", trace) end
        local ex_table, ex_block = gateTable(ex_spec.table, "artillery_ammo_explosion")
        if not ex_table then return failBlocked(ex_block) end
        local scale = ex_table.scale
        if scale == nil then scale = DEFAULT_DICE_SCALE end
        if not DICE_SCALES[scale] then
            return result("invalid", "unknown_dice_scale", trace, { scale = ex_table.scale })
        end
        if ex_spec.dice == nil then
            return failBlocked({ code = "required_input_missing", detail = "explosion_dice_missing",
                requires_inputs = { "explosion_dice" } })
        end
        if not DICE_SCALES[scale](ex_spec.dice) then
            return result("invalid", "explosion_dice_out_of_scale", trace,
                { dice = ex_spec.dice, scale = scale })
        end
        local cell, cell_block = lookupOrBlock(ex_table, ex_spec.dice, "artillery_ammo_explosion",
            { dice = ex_spec.dice })
        if not cell then return failBlocked(cell_block) end
        local kind = cellKind(cell)
        if kind == "other" then
            return result("invalid", "unknown_table_cell_kind", trace, { cell = cell })
        end
        if kind == "blank" or kind == "no_effect" then
            steps.explosion = { triggered = true, status = kind == "blank" and "none" or "ok",
                reason = kind == "blank" and "table_blank" or "no_effect", code = cell.code, cell = cell,
                dice = ex_spec.dice, table_id = ex_table.id }
            steps.destroy = skipped("explosion_result_has_no_effects")
            steps.adjacent = skipped("explosion_result_has_no_effects")
            notes[#notes + 1] = "explosion_result_has_no_effects"
        else
            local effects = cell.effects
            if type(effects) ~= "table" then
                -- 结果格却没写 effects：链条必须读的声明字段缺失，显式阻断而不是当 false。
                return failBlocked({ code = "required_table_field_missing",
                    detail = "explosion_result_effects_missing",
                    requires_tables = { "artillery_ammo_explosion" },
                    requires_fields = { "artillery_ammo_explosion:effects" } })
            end
            local losses, problem = statedLosses(effects)
            if problem then
                return result("invalid", problem, trace, { table = "artillery_ammo_explosion" })
            end
            explosion_losses = losses
            local fields = { "gun_destroyed", "caisson_destroyed", "destroy_check", "adjacent" }
            local flags = {}
            for index = 1, #fields do
                local flag, flag_problem = declaredFlag(effects, fields[index])
                if flag_problem then
                    return result("invalid", flag_problem, trace,
                        { table = "artillery_ammo_explosion", field = fields[index] })
                end
                flags[fields[index]] = flag
            end
            gun_destroyed_declared = flags.gun_destroyed
            caisson_destroyed_declared = flags.caisson_destroyed
            destroy_check = flags.destroy_check
            adjacent_declared = flags.adjacent
            explosion_effects = effects
            steps.explosion = { triggered = true, status = "result", reason = nil, code = cell.code,
                effects = effects, cell = cell, dice = ex_spec.dice, table_id = ex_table.id,
                losses = explosion_losses, losses_declared = explosion_losses ~= nil,
                gun_destroyed = gun_destroyed_declared, caisson_destroyed = caisson_destroyed_declared,
                destroy_check = destroy_check, adjacent = adjacent_declared }
            if explosion_losses == nil then
                notes[#notes + 1] = "explosion_result_states_no_losses"
            end
        end
    end

    -- 3) 18.11／18.12 火炮损毁 ------------------------------------------------
    if explosion_trigger and steps.explosion.status == "result" then
        if gun_destroyed_declared or caisson_destroyed_declared or destroy_check then
            local gun = spec.target_gun
            if type(gun) ~= "table" then gun = fallbackGun(spec) end
            if gun_destroyed_declared and (type(gun) ~= "table" or not nonEmpty(gun.unit)) then
                return failBlocked({ code = "required_input_missing", detail = "target_gun_unit_missing",
                    requires_inputs = { "target_gun" } })
            end
            if gun_destroyed_declared then
                -- 爆炸结果表直接声明毁炮：先登记 18.6.1 的退场；18.11/18.12 查表若同结论则被去重。
                addRemoval(gun.unit, "gun_destroyed", "18.6.1", "explosion_table")
            end
            if caisson_destroyed_declared then
                local caisson_unit = caissonUnitOf(explosion_effects, spec)
                if not nonEmpty(caisson_unit) then
                    return failBlocked({ code = "required_input_missing", detail = "caisson_unit_missing",
                        requires_inputs = { "caisson" } })
                end
                addRemoval(caisson_unit, "caisson_destroyed", "18.6.1", "explosion_table")
            end
            if destroy_check or gun_destroyed_declared then
                local ds = spec.destroy
                if type(ds) ~= "table" then
                    return failBlocked({ code = "unproofread_table", detail = "destroy_table_not_injected",
                        requires_tables = { "artillery_destroy" } })
                end
                local d_table, d_block = gateTable(ds.table, "artillery_destroy")
                if not d_table then return failBlocked(d_block) end
                if ds.die == nil then
                    return failBlocked({ code = "required_input_missing", detail = "destroy_die_missing",
                        requires_inputs = { "destroy_die" } })
                end
                local destroy = artillery.destroy({ table = d_table, die = ds.die, gun = gun,
                    condition = ds.condition })
                steps.destroy = { status = destroy.status, reason = destroy.reason, code = destroy.code,
                    cell = destroy.cell, effects = destroy.effects, die = ds.die, gun = gun,
                    table_id = d_table.id, trace = destroy.trace }
                if destroy.status == "invalid" then
                    return finish("invalid", destroy.reason, { delegate = "artillery.destroy" })
                end
                if destroy.status == "missing" then
                    return finish("missing", destroy.reason, { delegate = "artillery.destroy" })
                end
                local d_effects = destroy.effects
                if type(d_effects) == "table" and nonEmpty(gun.unit) then
                    local table_destroyed = false
                    local flag, flag_problem = declaredFlag(d_effects, "gun_destroyed")
                    if flag_problem then
                        return result("invalid", flag_problem, trace,
                            { table = "artillery_destroy", field = "gun_destroyed" })
                    end
                    if flag then table_destroyed = true end
                    local destroyed_flag, destroyed_problem = declaredFlag(d_effects, "destroyed")
                    if destroyed_problem then
                        return result("invalid", destroyed_problem, trace,
                            { table = "artillery_destroy", field = "destroyed" })
                    end
                    if destroyed_flag then table_destroyed = true end
                    if table_destroyed then
                        steps.destroy.destroyed_by_table = true
                        addRemoval(gun.unit, "gun_destroyed", "18.11/18.12", "destroy_table")
                    end
                end
            else
                steps.destroy = skipped("destroy_check_not_declared")
            end
        else
            steps.destroy = skipped("no_destruction_declared")
        end
    end

    -- 4) 邻格适用条件（18.6.1 的爆炸波及范围）--------------------------------
    local morale_targets = {}
    if explosion_trigger and steps.explosion.status == "result" and adjacent_declared then
        if type(spec.adjacent_units) ~= "table" then
            return failBlocked({ code = "required_input_missing", detail = "adjacent_units_missing",
                requires_inputs = { "adjacent_units" } })
        end
        local a_table, a_block = gateTable(type(spec.adjacency) == "table" and spec.adjacency.table or nil,
            "artillery_explosion_adjacency")
        if not a_table then return failBlocked(a_block) end
        local entries = {}
        for index = 1, #spec.adjacent_units do
            local entry = spec.adjacent_units[index]
            if type(entry) ~= "table" or not nonEmpty(entry.hex) then
                return result("invalid", "adjacent_unit_hex_missing", trace, { index = index })
            end
            local cell, cell_block = lookupOrBlock(a_table, entry.hex, "artillery_explosion_adjacency",
                { hex = entry.hex })
            if not cell then return failBlocked(cell_block) end
            local kind = cellKind(cell)
            if kind == "other" then
                return result("invalid", "unknown_table_cell_kind", trace, { cell = cell, hex = entry.hex })
            end
            local summary = { hex = entry.hex, kind = kind, code = cell.code, affected = kind == "result" }
            if kind == "result" then
                if cell.morale_check == nil then
                    return failBlocked({ code = "required_table_field_missing",
                        detail = "adjacency_morale_check_not_stated",
                        requires_tables = { "artillery_explosion_adjacency" },
                        requires_fields = { "artillery_explosion_adjacency:" .. entry.hex .. ":morale_check" } })
                end
                local check, check_problem = declaredFlag(cell, "morale_check")
                if check_problem then
                    return result("invalid", check_problem, trace,
                        { table = "artillery_explosion_adjacency", hex = entry.hex })
                end
                local leader_check, leader_problem = declaredFlag(cell, "leader_check")
                if leader_problem then
                    return result("invalid", leader_problem, trace,
                        { table = "artillery_explosion_adjacency", hex = entry.hex })
                end
                local modifier = cell.morale_modifier
                if modifier ~= nil and not integer(modifier) then
                    return result("invalid", "morale_modifier_must_be_an_integer", trace,
                        { hex = entry.hex, morale_modifier = modifier })
                end
                summary.morale_check = check
                summary.leader_check = leader_check
                summary.modifier = modifier
                summary.modifier_stated = modifier ~= nil
                if check then
                    if entry.dice == nil then
                        return result("missing", "adjacent_morale_dice_missing", trace, { hex = entry.hex })
                    end
                    morale_targets[#morale_targets + 1] = { hex = entry.hex, dice = entry.dice,
                        stack = entry.stack, modifier = modifier, modifier_stated = modifier ~= nil,
                        source = "adjacent_explosion", clause = "18.6.1" }
                end
            end
            entries[#entries + 1] = summary
        end
        steps.adjacent = { status = "ok", reason = nil, table_id = a_table.id, entries = entries,
            affected_hexes = #morale_targets }
    elseif explosion_trigger and steps.explosion.status == "result" then
        steps.adjacent = { status = "ok", reason = "adjacency_not_declared", entries = {}, affected_hexes = 0 }
    end

    -- 5) 17.1 混栈损失：正常伤亡与附加爆炸一次结算 ----------------------------
    local total_losses, any_losses = 0, false
    if cb_losses ~= nil then
        total_losses = total_losses + cb_losses
        any_losses = true
    end
    if explosion_losses ~= nil then
        total_losses = total_losses + explosion_losses
        any_losses = true
    end
    local stack_event, stack_event_info = nil, nil
    if not any_losses then
        steps.losses = { status = "ok", reason = "no_losses_declared",
            components = { counter_battery = cb_losses, explosion = explosion_losses } }
    else
        if not nonEmpty(spec.loss_cause) then
            return failBlocked({ code = "required_input_missing", detail = "loss_cause_not_declared",
                requires_inputs = { "loss_cause" } })
        end
        if type(casualty) ~= "table" or type(casualty.allocate) ~= "function" then
            return result("missing", "casualty_module_missing", trace,
                { requires_module = "core/an_xxx/rules/casualty.lua" })
        end
        local cas = casualty.allocate({ event = event_id .. ":losses", cause = spec.loss_cause,
            losses = total_losses, attack = spec.attack, stack = spec.stack })
        steps.losses = { status = cas.status, reason = cas.reason, applied = cas.applied,
            unallocated = cas.unallocated, losses = cas.losses, morale = cas.morale,
            requested = total_losses,
            components = { counter_battery = cb_losses, explosion = explosion_losses },
            event = event_id .. ":losses", trace = cas.trace }
        noteStatus(cas.status, cas.reason)
        local cas_morale = cas.morale
        if type(cas_morale) == "table" and cas_morale.required == true then
            if type(morale) ~= "table" or type(morale.newEvent) ~= "function" then
                return result("missing", "morale_module_missing", trace,
                    { requires_module = "core/an_xxx/rules/morale.lua" })
            end
            stack_event = morale.newEvent({ id = event_id .. ":morale:losses", cause = spec.loss_cause })
            local registered, duplicates = 0, 0
            local reasons = cas_morale.reasons or {}
            for index = 1, #reasons do
                local added = morale.addReason(stack_event, reasons[index])
                if not added.ok then return result("invalid", added.reason, trace) end
                if added.duplicate then duplicates = duplicates + 1 else registered = registered + 1 end
            end
            stack_event_info = { id = stack_event.id, hex = spec.stack_hex, required = true,
                cause = spec.loss_cause, check_units = cas_morale.check_units,
                registered = registered, duplicates = duplicates, event = stack_event }
        elseif type(cas_morale) == "table" then
            stack_event_info = { id = nil, required = false, reason = cas_morale.reason,
                cause = spec.loss_cause, check_units = cas_morale.check_units }
        end
    end

    -- 6) 8.2 将领伤亡（必须早于士气结算：致命伤要并进同一 morale_event）------
    local leader_morale_event = nil
    local leader_request = spec.leader_check
    if type(leader_request) == "table" then
        if type(leader) ~= "table" or type(leader.resolve) ~= "function" then
            return result("missing", "leader_module_missing", trace,
                { requires_module = "core/an_xxx/rules/leader.lua" })
        end
        if leader_request.event == nil then
            return failBlocked({ code = "required_input_missing", detail = "leader_event_missing",
                requires_inputs = { "leader_event" } })
        end
        local ls = {
            event_id = event_id .. ":leader",
            event = leader_request.event,
            natural_dice = cb_spec.dice,
            modified_dice = leader_request.modified_dice,
            target_hex_leaders = leader_request.leaders,
            selection = leader_request.selection,
            table = leader_request.table,
            die = leader_request.die,
            stacked_units = leader_request.stacked_units,
            leader_morale_bonus = leader_request.leader_morale_bonus,
            morale_event = stack_event,
            replacement = leader_request.replacement,
            current_time = leader_request.current_time,
            return_hex = leader_request.return_hex
        }
        local leader_result = leader.resolve(ls)
        steps.leader = { status = leader_result.status, reason = leader_result.reason,
            triggered = leader_result.triggered, casualty = leader_result.casualty,
            leader = leader_result.leader, severity = leader_result.severity,
            removed = leader_result.removed, die = leader_request.die,
            natural_dice = cb_spec.dice, modified_dice = leader_request.modified_dice,
            morale_event_id = leader_result.morale_event_id,
            morale_modifier = leader_result.morale_modifier,
            morale_duplicates = leader_result.morale_duplicates,
            morale_reasons = leader_result.morale_reasons,
            trace = leader_result.trace, delegate = "leader.resolve" }
        noteStatus(leader_result.status, leader_result.reason)
        if leader_result.removed and type(leader_result.leader) == "table"
            and nonEmpty(leader_result.leader.id) then
            addRemoval(leader_result.leader.id, leader_result.severity or "leader_casualty", "8.2", "leader_table")
        end
        if type(leader_result.morale_event) == "table" and leader_result.morale_event ~= stack_event then
            leader_morale_event = leader_result.morale_event
        end
    else
        steps.leader = { status = "ok", reason = "leader_check_not_declared", triggered = false }
    end

    -- 7) 20.1 士气结算（混栈事件、相邻格事件、将领致命伤事件各掷一次）--------
    local morale_events = {}
    local function resolveEvent(info, dice, stack)
        if type(morale) ~= "table" or type(morale.resolve) ~= "function" then
            return { status = "missing", reason = "morale_module_missing" }
        end
        if dice == nil then return { status = "missing", reason = "morale_dice_missing" } end
        local out = morale.resolve(info.event, { dice = dice, stack = stack })
        return { status = out.status, reason = out.reason, failed = out.failed, passed = out.passed,
            mixed = out.mixed, results = out.results, event = info.id, hex = info.hex,
            cause = info.cause, registered = info.registered, duplicates = info.duplicates }
    end

    local morale_dice = spec.morale and spec.morale.dice or nil

    if stack_event_info then
        local entry = { id = stack_event_info.id, hex = stack_event_info.hex,
            required = stack_event_info.required, cause = stack_event_info.cause,
            check_units = stack_event_info.check_units, registered = stack_event_info.registered,
            duplicates = stack_event_info.duplicates, reason = stack_event_info.reason }
        if stack_event_info.required then
            local resolved = resolveEvent(stack_event_info, morale_dice, spec.morale_stack)
            for k, v in pairs(resolved) do entry[k] = v end
            noteStatus(resolved.status, resolved.reason)
        end
        morale_events[#morale_events + 1] = entry
    end

    if #morale_targets > 0 and (type(morale) ~= "table" or type(morale.newEvent) ~= "function") then
        return result("missing", "morale_module_missing", trace,
            { requires_module = "core/an_xxx/rules/morale.lua" })
    end
    for index = 1, #morale_targets do
        local target = morale_targets[index]
        local info = { id = event_id .. ":morale:adj:" .. target.hex, hex = target.hex, required = true,
            cause = target.source, registered = 0, duplicates = 0 }
        local event_obj = morale.newEvent({ id = info.id, cause = target.source })
        info.event = event_obj
        if target.modifier_stated and type(target.stack) == "table" then
            -- 修正按单位登记（morale.addReason 以 (unit, source) 去重），不自行生造单位值。
            for unit_index = 1, #target.stack do
                local unit = target.stack[unit_index]
                local added = morale.addReason(event_obj, { unit = unit.id, source = target.source,
                    value = target.modifier, rules = { target.clause } })
                if not added.ok then return result("invalid", added.reason, trace, { hex = target.hex }) end
                if added.duplicate then info.duplicates = info.duplicates + 1
                else info.registered = info.registered + 1 end
            end
        end
        local resolved = resolveEvent(info, target.dice, target.stack)
        local entry = { id = info.id, hex = target.hex, required = true, cause = target.source,
            modifier = target.modifier, modifier_stated = target.modifier_stated,
            registered = info.registered, duplicates = info.duplicates }
        for k, v in pairs(resolved) do entry[k] = v end
        noteStatus(resolved.status, resolved.reason)
        morale_events[#morale_events + 1] = entry
    end

    if leader_morale_event ~= nil then
        local info = { id = leader_morale_event.id, hex = nil, required = true, cause = "leader_fatal",
            registered = #(steps.leader.morale_reasons or {}),
            duplicates = steps.leader.morale_duplicates or 0, event = leader_morale_event }
        local resolved = resolveEvent(info, morale_dice, spec.morale_stack)
        local entry = { id = info.id, hex = nil, required = true, cause = "leader_fatal",
            clause = "8.2.2", registered = info.registered, duplicates = info.duplicates }
        for k, v in pairs(resolved) do entry[k] = v end
        noteStatus(resolved.status, resolved.reason)
        morale_events[#morale_events + 1] = entry
    end

    steps.morale = { status = "ok", events = morale_events,
        diluted = "one_event_per_hex_roll", clause = { "20.1.6", "17.1.4", "8.2.2" } }

    -- 8) 18.14 弹药：同一来源只扣一次（正常伤亡与附加爆炸共源时不重复扣弹）----
    local charges_out = {}
    local ammo_spent_total, ammo_state = 0, "ok"
    local ammo_spec = spec.ammo
    if type(ammo_spec) == "table" and type(ammo_spec.charges) == "table" then
        for index = 1, #ammo_spec.charges do
            local charge = ammo_spec.charges[index]
            if type(charge) ~= "table" then
                return result("invalid", "ammo_charge_must_be_a_table", trace, { index = index })
            end
            local gun = charge.gun
            local source_guid = charge.source_guid
            if source_guid == nil and type(gun) == "table" then source_guid = gun.unit end
            if not nonEmpty(source_guid) then
                return failBlocked({ code = "required_input_missing", detail = "ammo_source_guid_missing",
                    requires_inputs = { "ammo.charges.source_guid" } })
            end
            if not firstTime(ledger.ammo, key("ammo", source_guid), "ammo") then
                charges_out[#charges_out + 1] = { source_guid = source_guid, cause = charge.cause,
                    duplicate = true, ammo_spent = 0,
                    reason = "ammo_source_already_charged_for_this_event" }
            else
                if type(gun) ~= "table" or not nonEmpty(gun.unit) then
                    return result("missing", "ammo_charge_gun_missing", trace, { index = index })
                end
                local out = artillery.ammo({ gun = gun, has_ammo = charge.has_ammo,
                    fire_kind = charge.fire_kind, supply = charge.supply,
                    track_remaining = charge.track_remaining })
                charges_out[#charges_out + 1] = { source_guid = source_guid, cause = charge.cause,
                    duplicate = false, status = out.status, reason = out.reason,
                    ammo_spent = out.ammo_spent, remaining = out.remaining, exhausted = out.exhausted,
                    rule = out.rule, trace = out.trace }
                if out.status == "ok" and integer(out.ammo_spent) then
                    ammo_spent_total = ammo_spent_total + out.ammo_spent
                end
                if out.status == "missing" or out.status == "invalid" then
                    ammo_state = out.status
                    noteStatus(out.status, out.reason)
                end
            end
        end
    end
    steps.ammo = { status = ammo_state, spent = ammo_spent_total, charges = charges_out,
        duplicate_charges = dedupe_counts.ammo }

    steps.removals = { status = "ok", list = removal_list, duplicate_removals = dedupe_counts.removals }

    -- 汇总：下游报出的缺失／非法一律不降级成 0，也不被后续的 ok 覆盖。
    local final_status, final_reason = "ok", nil
    if overall ~= "ok" then
        final_status, final_reason = overall, overall_reason
    elseif cb.status == "none" then
        final_reason = "table_blank"
    elseif cb.status == "ok" then
        final_reason = cb.reason
    elseif steps.explosion.status == "none" then
        final_reason = "table_blank"
    end
    return finish(final_status, final_reason, {
        natural_dice = cb_spec.dice,
        counter_battery_code = cb.code,
        explosion_triggered = explosion_trigger,
        removals = removal_list,
        ammo_spent = ammo_spent_total,
        stack_hex = spec.stack_hex
    })
end

return M
end

return make
