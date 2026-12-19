local fire = dofile("core/an_xxx/engine/fire.lua")

-- Small synthetic fixture only; never copy original table-card values.
local function fixture()
    return {
        id = "synthetic-fire-test",
        version = "1",
        columns = {
            { id = "1:1", numerator = 1, denominator = 1 },
            { id = "1.5:1", numerator = 3, denominator = 2 },
            { id = "2:1", numerator = 2, denominator = 1 },
            { id = "2.5:1", numerator = 5, denominator = 2 },
            { id = "3:1", numerator = 3, denominator = 1 },
            { id = "4:1", numerator = 4, denominator = 1 }
        },
        rows = {
            [46] = {
                ["2.5:1"] = { kind = "result", code = "SYNTH-1",
                    effects = { losses = 1 } }
            },
            [11] = {
                ["2.5:1"] = { kind = "blank" }
            },
            [12] = {
                ["2.5:1"] = { kind = "no_loss", code = "SYNTH-NL",
                    losses = 0 }
            }
        }
    }
end

-- T02: 18 / 7 selects 2.5:1 exactly; ordered 2d6 shift 43 + 3 steps = 46.
local t02 = fire.resolve({
    firepower = 18, defense = 7, column_shift = 0,
    dice = 43, dice_shift = 3, table = fixture()
})
assert(t02.status == "result", t02.reason)
assert(t02.trace.base_column_id == "2.5:1")
assert(t02.trace.effective_column_id == "2.5:1")
assert(t02.trace.modified_dice == 46)
assert(t02.result_code == "SYNTH-1")
assert(t02.effects.losses == 1)

-- Column shifts are independent from dice shifts and are visible in the trace.
local shifted = fire.resolve({
    firepower = 18, defense = 7, column_shift = 1,
    dice = 43, dice_shift = 3, table = fixture()
})
assert(shifted.status == "missing")
assert(shifted.reason == "table_cell_missing")
assert(shifted.trace.effective_column_id == "3:1")

-- T13: a printed blank remains blank; the caller can decide whether to enter
-- the second round. It is not treated as missing data or no-loss.
local t13 = fire.resolve({
    firepower = 18, defense = 7, dice = 11, table = fixture()
})
assert(t13.status == "blank")
assert(t13.result_code == nil)

-- Explicit no-loss is a separate result state.
local no_loss = fire.resolve({
    firepower = 18, defense = 7, dice = 12, table = fixture()
})
assert(no_loss.status == "no_loss")
assert(no_loss.result_code == "SYNTH-NL")
assert(no_loss.effects.losses == 0)

-- T21: absent table, absent row, absent cell, and out-of-range shifts
-- must never silently become a zero-loss result.
local missing_table = fire.resolve({
    firepower = 18, defense = 7, dice = 43
})
assert(missing_table.status == "missing")
assert(missing_table.reason == "table_missing")

local missing_row = fire.resolve({
    firepower = 18, defense = 7, dice = 42, table = fixture()
})
assert(missing_row.status == "missing")
assert(missing_row.reason == "dice_row_missing")

local missing_cell = fire.resolve({
    firepower = 18, defense = 7, dice = 46,
    table = {
        columns = fixture().columns,
        rows = { [46] = {} }
    }
})
assert(missing_cell.status == "missing")
assert(missing_cell.reason == "table_cell_missing")

local shifted_out = fire.resolve({
    firepower = 18, defense = 7, column_shift = 99,
    dice = 43, table = fixture()
})
assert(shifted_out.status == "missing")
assert(shifted_out.reason == "column_shift_out_of_range")

local bad_dice = fire.resolve({
    firepower = 18, defense = 7, dice = 67, table = fixture()
})
assert(bad_dice.status == "invalid")
