-- 通规 16.6：突击近战赔率、列移与权威表格查找。
-- 赔率使用 casualty.derive 的当前实战近战值；表格由作品数据注入，不在通规模块伪造。
local M = {}

local function result(status, reason, trace, fields)
    local out = { status = status, reason = reason, trace = trace or {} }
    if fields then for key, value in pairs(fields) do out[key] = value end end
    return out
end

local function integer(value)
    return type(value) == "number" and value == math.floor(value)
end

local function sumMelee(stack, casualty, unitModifiers, side, modifier, context)
    if type(stack) ~= "table" or #stack == 0 then
        return nil, result("missing", side .. "_stack_missing")
    end
    if type(modifier) ~= "number" then
        return nil, result("invalid", side .. "_modifier_must_be_numeric")
    end
    local total, detail = 0, {}
    for index, unit in ipairs(stack) do
        if type(unit) ~= "table" then
            return nil, result("invalid", "unit_must_be_a_table", { side = side, index = index })
        end
        local derived = casualty.derive(unit)
        if derived.status ~= "ok" then
            return nil, result(derived.status, derived.reason,
                { side = side, index = index, unit = unit.id, detail = derived })
        end
        if type(derived.melee) ~= "number" then
            return nil, result("missing", "effective_melee_missing",
                { side = side, index = index, unit = unit.id })
        end
        local combatUnit = {}
        for key, value in pairs(unit) do combatUnit[key] = value end
        combatUnit.melee = derived.melee
        combatUnit.lance = derived.lance or unit.lance
        local unitContext = {}
        for key, value in pairs(context or {}) do unitContext[key] = value end
        -- 16.6.3/16.6.4: mixed-direction combined assault applies each
        -- stack's own contact side to that stack only.
        if unit.target_direction ~= nil then unitContext.target_direction = unit.target_direction end
        unitContext.role = side
        unitContext.is_stack_top = index == 1
        if unitContext.short_charge == nil then unitContext.short_charge = unit.short_charge == true end
        if unitContext.resisted_in_place == nil then unitContext.resisted_in_place = unit.resisted_in_place == true end
        if unitContext.straight_charge_hexes == nil then
            unitContext.straight_charge_hexes = unit.straight_charge_hexes
        end
        local adjusted = unitModifiers.derive(combatUnit, unitContext)
        if adjusted.status ~= "ok" then
            return nil, result(adjusted.status, adjusted.reason,
                { side = side, index = index, unit = unit.id, detail = adjusted })
        end
        total = total + adjusted.melee
        detail[#detail + 1] = { id = unit.id, printed = unit.melee,
            casualty_adjusted = derived.melee, effective = adjusted.melee,
            modifier_trace = adjusted.trace, strength = unit.strength, base = unit.base }
    end
    total = total + modifier
    if total <= 0 then
        return nil, result("invalid", side .. "_melee_total_must_be_positive",
            { side = side, total = total })
    end
    return { total = total, units = detail, modifier = modifier }
end

function M.make(deps)
    assert(type(deps) == "table" and type(deps.fire) == "table"
        and type(deps.fire.resolve) == "function", "engine/fire.lua required")
    assert(type(deps.casualty) == "table"
        and type(deps.casualty.derive) == "function", "rules/casualty.lua required")
    assert(type(deps.unit_modifiers) == "table"
        and type(deps.unit_modifiers.derive) == "function", "rules/assault_unit_modifiers.lua required")
    local fire, casualty, unitModifiers = deps.fire, deps.casualty, deps.unit_modifiers
    local api = {}

    -- input = {
    --   attacker, defender: 自上而下的单位栈（含 base/strength/melee/fire 等字段）
    --   table: 突击近战表（columns/rows），或使用 make 时注入的 deps.table
    --   dice: 有序双骰；defense_shifts: 防御偏移；huzzah_shifts: 英军 Huzzah 右移
    --   dice_modifier: 16.1.1 进攻/防御火力伤亡及将领等规则修正的合计
    --   attacker_modifier/defender_modifier: 16.6.1 单位近战值修正表的合计
    function api.resolve(input)
        if type(input) ~= "table" then return result("invalid", "input_must_be_a_table") end
        local trace = { raw_dice = input.dice }
        local attackerContext = {}
        for key, value in pairs(input.attacker_context or {}) do attackerContext[key] = value end
        attackerContext.opposing_stack = input.defender
        if attackerContext.target_formation == nil and type(input.defender) == "table" and input.defender[1] then
            attackerContext.target_formation = input.defender[1].formation
        end
        local defenderContext = {}
        for key, value in pairs(input.defender_context or {}) do defenderContext[key] = value end
        defenderContext.opposing_stack = input.attacker
        if defenderContext.target_formation == nil and type(input.attacker) == "table" and input.attacker[1] then
            defenderContext.target_formation = input.attacker[1].formation
        end
        local attacker, err = sumMelee(input.attacker, casualty, unitModifiers, "attacker",
            input.attacker_modifier or 0, attackerContext)
        if not attacker then return err end
        -- 16.2.7.1: a multi-hex attacker fights each target with half its
        -- melee value. Apply the divisor after all attacker modifiers but
        -- before odds capping and table lookup.
        local divisor = input.attacker_melee_divisor or 1
        if type(divisor) ~= "number" or divisor <= 0 then
            return result("invalid", "attacker_melee_divisor_must_be_positive", { side = "attacker", divisor = divisor })
        end
        if divisor ~= 1 then
            attacker.undivided_total = attacker.total
            attacker.total = attacker.total / divisor
            attacker.divisor = divisor
        end
        local defender
        defender, err = sumMelee(input.defender, casualty, unitModifiers, "defender",
            input.defender_modifier or 0, defenderContext)
        if not defender then return err end
        if not integer(input.dice) then
            return result("missing", "melee_dice_missing")
        end
        local defenseShifts = input.defense_shifts or 0
        local huzzahShifts = input.huzzah_shifts or 0
        local diceModifier = input.dice_modifier or 0
        if not integer(defenseShifts) or not integer(huzzahShifts)
            or not integer(diceModifier) then
            return result("invalid", "melee_modifiers_must_be_integers")
        end
        local tableData = input.table or deps.table
        if type(tableData) ~= "table" then
            return result("missing", "assault_melee_table_missing")
        end

        -- 16.1.1：若攻防双方均未投入预备队，不论赔率均使用表格 Fire-Fight 栏。
        local commanderInjurySide
        if input.dice == 11 or input.dice == 12 then commanderInjurySide = "attacker"
        elseif input.dice == 64 or input.dice == 65 or input.dice == 66 then commanderInjurySide = "defender" end
        trace.commander_injury_side = commanderInjurySide
        trace.source_status = tableData.status
        if input.use_fire_fight == true then
            local modifiedDice, diceIndex = fire.shift_dice(input.dice, diceModifier)
            if not modifiedDice then
                return result("missing", "fire_fight_dice_shift_out_of_range",
                    { raw_dice = input.dice, dice_modifier = diceModifier, dice_index = diceIndex })
            end
            local code = tableData.fire_fight and tableData.fire_fight[modifiedDice]
            if code == nil then
                return result("missing", "assault_fire_fight_row_missing",
                    { modified_dice = modifiedDice, table_id = tableData.id })
            end
            trace.modified_dice = modifiedDice
            trace.fire_fight = true
            trace.dice_index = diceIndex
            trace.fire_fight_code = code
            return result("ok", nil, trace, {
                code = code, fire_fight_code = code, commander_injury_side = commanderInjurySide,
                source_status = tableData.status, table_status = "fire_fight",
                table = { table_id = tableData.id, modified_dice = modifiedDice }
            })
        end

        -- 16.6：赔率限制在 1:3 至 5:1。engine.fire.resolve 选取不高于实际赔率的列。
        local firepower, defense = attacker.total, defender.total
        if firepower / defense < 1 / 3 then firepower = defense / 3 end
        if firepower / defense > 5 then firepower = defense * 5 end
        local columnShift = -defenseShifts + huzzahShifts
        trace.attacker = attacker
        trace.defender = defender
        trace.raw_ratio = { numerator = attacker.total, denominator = defender.total }
        trace.capped_ratio = { numerator = firepower, denominator = defense }
        trace.defense_shifts = defenseShifts
        trace.huzzah_shifts = huzzahShifts
        trace.column_shift = columnShift
        trace.dice_modifier = diceModifier

        local lookup = {
            firepower = firepower,
            defense = defense,
            column_shift = columnShift,
            dice = input.dice,
            dice_shift = diceModifier,
            table = tableData
        }
        local resolved = fire.resolve(lookup)
        -- 16.6 的上下限也适用于移列后的近战赔率。只在表中确有对应端列时截断。
        if resolved.reason == "column_shift_out_of_range" then
            local columns = tableData.columns
            local low = resolved.trace.effective_column_index < 1
            local bound = low and 1 or #columns
            local edge = columns[bound]
            if (low and edge.numerator * 3 == edge.denominator)
                or (not low and edge.numerator == 5 * edge.denominator) then
                lookup.column_shift = bound - resolved.trace.base_column_index
                trace.applied_column_shift = lookup.column_shift
                resolved = fire.resolve(lookup)
            end
        end
        if resolved.status ~= "blank" and resolved.status ~= "result" then
            return result(resolved.status, resolved.reason, {
                melee = trace, table = resolved.trace
            }, { detail = resolved })
        end
        local effectiveDice = resolved.trace and resolved.trace.modified_dice
        local fireFightCode = tableData.fire_fight and tableData.fire_fight[effectiveDice]
        if tableData.fire_fight ~= nil and fireFightCode == nil then
            return result("missing", "assault_fire_fight_row_missing",
                { melee = trace, modified_dice = effectiveDice, table_id = tableData.id })
        end
        trace.modified_dice = effectiveDice
        trace.fire_fight_code = fireFightCode
        if resolved.status == "blank" then
            return result("ok", nil, trace, {
                code = "blank", fire_fight_code = fireFightCode,
                source_status = tableData.status, table_status = "blank", table = resolved.trace,
                cell = resolved.cell
            })
        end
        return result("ok", nil, trace, {
            code = resolved.result_code,
            fire_fight_code = fireFightCode,
            commander_injury_side = commanderInjurySide,
            source_status = tableData.status, table_status = resolved.status,
            effects = resolved.effects,
            cell = resolved.cell,
            table = resolved.trace
        })
    end
    return api
end

return M
