-- Generic fire-ratio column selection and injected-table lookup.
-- No title-specific values or TTS objects belong in this module.
--
-- Public helpers reused by rules/shooting.lua (15.4–15.5): the ordered-dice shift must stay
-- in one place, so the shooting flow calls M.shift_dice instead of re-deriving 36-grid indices.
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

local function valid_die(value)
    if not integer(value) or value < 11 or value > 66 then return false end
    local tens, ones = math.floor(value / 10), value % 10
    return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
end

local function ratio_at_least(firepower, defense, column)
    return firepower * column.denominator >= defense * column.numerator
end

local function validate_columns(columns)
    if type(columns) ~= "table" or #columns == 0 then
        return false, "table_has_no_columns"
    end
    local previous
    for index, column in ipairs(columns) do
        if type(column) ~= "table"
            or type(column.id) ~= "string" or column.id == ""
            or not (type(column.numerator) == "number" and column.numerator > 0)
            or not (type(column.denominator) == "number" and column.denominator > 0) then
            return false, "invalid_column_" .. index
        end
        if previous and column.numerator * previous.denominator
            <= previous.numerator * column.denominator then
            return false, "columns_not_strictly_ascending"
        end
        previous = column
    end
    return true
end

-- 6.0–6.1: an ordered 2d6 roll (11–66) lives on a 36-cell grid indexed from 0 as
-- (tens-1)*6 + ones-1. Returns shifted roll and index, or nil when the shift leaves the grid.
-- The table resolver owns underflow and overflow policy; callers just get both values.
function M.shift_dice(raw, steps)
    local tens, ones = math.floor(raw / 10), raw % 10
    local index = (tens - 1) * 6 + ones - 1 + steps
    if index < 0 or index >= 36 then
        return nil, index
    end
    local shifted = (math.floor(index / 6) + 1) * 10 + (index % 6 + 1)
    return shifted, index
end

-- input = {firepower, defense, column_shift, dice, dice_shift, table}
-- Table columns are ascending exact ratios; rows are indexed by legal ordered 2d6.
-- Cell kinds: result, blank, or no_loss. Missing data is never inferred as no-loss.
function M.resolve(input)
    if type(input) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end

    local firepower, defense = input.firepower, input.defense
    if type(firepower) ~= "number" or firepower <= 0
        or type(defense) ~= "number" or defense <= 0 then
        return result("invalid", "firepower_and_defense_must_be_positive")
    end

    local column_shift = input.column_shift or 0
    local dice_shift = input.dice_shift or 0
    if not integer(column_shift) or not integer(dice_shift) then
        return result("invalid", "shifts_must_be_integers")
    end
    if not valid_die(input.dice) then
        return result("invalid", "dice_must_be_an_ordered_2d6_value")
    end

    local table_data = input.table
    if type(table_data) ~= "table" then
        return result("missing", "table_missing", {
            raw_dice = input.dice, dice_shift = dice_shift
        })
    end

    local columns_ok, columns_error = validate_columns(table_data.columns)
    if not columns_ok then
        return result("missing", columns_error, {
            table_id = table_data.id, table_version = table_data.version
        })
    end

    local base_index
    for index, column in ipairs(table_data.columns) do
        if ratio_at_least(firepower, defense, column) then
            base_index = index
        else
            break
        end
    end
    if not base_index then
        return result("missing", "ratio_below_minimum_column", {
            exact_firepower = firepower, exact_defense = defense
        })
    end

    local effective_index = base_index + column_shift
    local trace = {
        table_id = table_data.id,
        table_version = table_data.version,
        firepower = firepower,
        defense = defense,
        exact_ratio = { numerator = firepower, denominator = defense },
        base_column_index = base_index,
        base_column_id = table_data.columns[base_index].id,
        column_shift = column_shift,
        effective_column_index = effective_index,
        raw_dice = input.dice,
        dice_shift = dice_shift
    }

    if effective_index < 1 or effective_index > #table_data.columns then
        return result("missing", "column_shift_out_of_range", trace)
    end
    local effective_column = table_data.columns[effective_index]
    trace.effective_column_id = effective_column.id
    trace.effective_column_ratio = {
        numerator = effective_column.numerator,
        denominator = effective_column.denominator
    }

    local modified_dice, dice_index = M.shift_dice(input.dice, dice_shift)
    trace.dice_index = dice_index
    trace.modified_dice = modified_dice
    if not modified_dice then
        return result("missing", "dice_shift_out_of_range", trace)
    end

    if type(table_data.rows) ~= "table" then
        return result("missing", "table_rows_missing", trace)
    end
    local row = rawget(table_data.rows, modified_dice)
    if type(row) ~= "table" then
        return result("missing", "dice_row_missing", trace)
    end
    local cell = rawget(row, effective_column.id)
    if cell == nil then
        return result("missing", "table_cell_missing", trace)
    end
    if type(cell) ~= "table" then
        return result("invalid", "cell_must_use_an_explicit_kind", trace)
    end

    trace.cell_kind = cell.kind
    if cell.kind == "blank" then
        return result("blank", nil, trace, { cell = cell })
    end
    if cell.kind == "no_loss" then
        if cell.losses ~= 0 then
            return result("invalid", "no_loss_cell_must_have_zero_losses", trace)
        end
        return result("no_loss", nil, trace, {
            result_code = cell.code or "NO_LOSS",
            effects = cell.effects or { losses = 0 },
            cell = cell
        })
    end
    if cell.kind == "result" then
        if type(cell.code) ~= "string" or cell.code == "" then
            return result("invalid", "result_cell_requires_a_code", trace)
        end
        return result("result", nil, trace, {
            result_code = cell.code,
            effects = cell.effects,
            cell = cell
        })
    end
    return result("invalid", "unknown_cell_kind", trace)
end

return M
