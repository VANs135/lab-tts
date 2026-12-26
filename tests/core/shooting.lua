-- 通规 15.1–15.5、15.7 完整射击流程与 15.5 同时射击快照（验收 T07、T02、T21）。
-- 全部为虚构编号与合成数据：火力表、火力值表、火力防御表、密度表都是自造夹具，
-- 除 15.4 的 18／7→2.5:1→43+3→46→1 点伤亡算例外不含原版表值。
local fire = dofile("core/an_xxx/engine/fire.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local shootingMake = dofile("core/an_xxx/rules/shooting.lua")
local shooting = shootingMake({ fire = fire, casualty = casualty, morale = morale })

-- 自造夹具 ---------------------------------------------------------------------

-- 15.4 算例用的最小列集：1:3 之下不可射击，10:1 之上按 10:1 处理。
-- 为让 T07（火力 10 / 火防 7 → 1:1）也有结果，补齐 1:1 列；空白格保留在 2.5:1 列。
local function fireTable()
    return {
        id = "synthetic-shooting-table",
        version = "1",
        columns = {
            { id = "1:3", numerator = 1, denominator = 3 },
            { id = "1:1", numerator = 1, denominator = 1 },
            { id = "2.5:1", numerator = 5, denominator = 2 },
            { id = "10:1", numerator = 10, denominator = 1 }
        },
        rows = {
            [11] = { ["2.5:1"] = { kind = "no_loss", code = "SYNTH-NL", losses = 0 },
                     ["1:3"] = { kind = "no_loss", code = "SYNTH-NL", losses = 0 } },
            [46] = { ["1:1"] = { kind = "result", code = "SYNTH-1",
                        effects = { losses = 1, state = "disorder" } },
                     ["2.5:1"] = { kind = "result", code = "SYNTH-1",
                        effects = { losses = 1, state = "disorder" } } },
            [61] = { ["2.5:1"] = { kind = "blank" } },
            [43] = { ["10:1"] = { kind = "result", code = "SYNTH-CAP",
                effects = { losses = 2 } } },
            [36] = { ["10:1"] = { kind = "result", code = "SYNTH-CAP",
                effects = { losses = 2 } } }
        }
    }
end

-- 15.3 火力值表的自造行：加个倍数列、印刷值列、明确不可射击列。
local function fireValueTable()
    return {
        id = "synthetic-fire-value",
        version = "1",
        rows = {
            line_infantry = { mode = "multiplier", multiplier = 2 },
            skirmish_infantry = { mode = "multiplier", multiplier = 3 },
            printed_artillery = { mode = "printed" },
            no_fire_row = { mode = "none" }
        }
    }
end

-- 15.2 火力防御表的自造行：唯一值、按地形／朝向分格、兵种顺序无关。
local function defenseTable()
    return {
        id = "synthetic-fire-defense",
        version = "1",
        rows = {
            -- 步炮同格（15.7.1 第 4 项）在表上单独一行。
            ["infantry+artillery|line"] = { defense = 7 },
            ["infantry|line"] = {
                cells = {
                    ["open|front"] = { defense = 7 },
                    ["open|flank"] = { defense = 4 },
                    ["woods|front"] = { defense = 10 }
                }
            },
            ["cavalry|line"] = { defense = 6 },
            ["infantry|column"] = { defense = 4 },
            ["infantry|square"] = { defense = 8 }
        }
    }
end

-- 15.7 密度表的自造区间（数值取自条文示例的 +3／+12，其余为合成区间）。
local function densityTable()
    return {
        id = "synthetic-density",
        version = "1",
        cells = {
            { lower = 10, upper = 12, modifier = 3 },
            { lower = 13, upper = 15, modifier = 6 },
            { lower = 16, upper = 18, modifier = 12 },
            { lower = 19, upper = 24, modifier = 18 }
        }
    }
end

-- extra 里给 false 表示「显式移除这张表」，用于检验缺表报缺；给 nil 在 Lua 里等于没写。
local function inject(extra)
    local base = {
        fire_table = fireTable(),
        fire_value = fireValueTable(),
        fire_defense = defenseTable(),
        density = densityTable()
    }
    if extra then
        for key, value in pairs(extra) do
            if value == false then
                base[key] = nil
            else
                base[key] = value
            end
        end
    end
    return base
end

-- 一个两格横队步兵：5 点分布在两格，正面朝向。T07 的主角。
local function lineShooter(id, hex)
    return {
        id = id, side = "FR", hex = hex, kind = "infantry", formation = "line",
        facing = "front", arc = { "front", "flank" }, direction = "front",
        strength = 5, fire_row = "line_infantry", first_fire_used = false
    }
end

-- 15.5.1 射程与射击弧 ------------------------------------------------------------

local range = shooting.range({ ranges = { short = 2, medium = 5 }, distance = 1 })
assert(range.status == "ok" and range.band == "short" and range.limit == 2)
assert(shooting.range({ ranges = { short = 2, medium = 5 }, distance = 4 }).band == "medium")
-- 超出全部已声明射程段：报缺，不当作长程。
local far = shooting.range({ ranges = { short = 2 }, distance = 3 })
assert(far.status == "missing" and far.reason == "distance_out_of_range")
-- 缺射程、缺距离、射程段倒序都不静默通过。
assert(shooting.range({ distance = 1 }).reason == "ranges_missing")
assert(shooting.range({ ranges = { short = 2 } }).reason == "distance_missing")
assert(shooting.range({ ranges = { short = 5, medium = 2 }, distance = 3 }).reason == "range_bounds_must_ascend")
assert(shooting.range({ ranges = { short = 2 }, distance = 0 }).reason == "distance_must_be_a_positive_integer")

local arcOk = shooting.arc({ front_arc = { "front", "flank" }, direction = "front" })
assert(arcOk.status == "ok" and arcOk.allowed == true and arcOk.flank == false)
-- 背面格边不在正面弧内：15.5.1 不得射击。
local arcNo = shooting.arc({ front_arc = { "front" }, direction = "rear" })
assert(arcNo.status == "none" and arcNo.reason == "outside_front_arc")
local arcFlank = shooting.arc({ front_arc = { "front", "flank" }, direction = "flank" })
assert(arcFlank.status == "ok" and arcFlank.flank == true)
-- T21：朝向关系未知一律报缺，不默认「算作正面」。
assert(shooting.arc({ direction = "front" }).reason == "front_arc_missing")
assert(shooting.arc({ front_arc = { "front" } }).reason == "shot_direction_missing")
assert(shooting.arc({ front_arc = { "front" }, direction = "side" }).reason == "unknown_shot_direction")

-- 15.2 火力防御 ----------------------------------------------------------------

local defense = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "line", terrain = "open", facing = "front"
})
assert(defense.status == "ok" and defense.defense == 7 and defense.row_key == "infantry|line")
assert(defense.cell_key == "open|front")
-- 15.7.1 第 1 项：侧射按纵队同等对待，由火力防御表的分格给出（合成表里是 4）。
local flankDefense = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "line", terrain = "open", facing = "flank"
})
assert(flankDefense.defense == 4)
-- 15.7.1 第 4 项：步炮同格用单独一行。
local mixedDefense = shooting.fireDefense(defenseTable(), {
    personnel = { "artillery", "infantry" }, formation = "line", terrain = "open", facing = "front"
})
assert(mixedDefense.status == "ok" and mixedDefense.defense == 7
    and mixedDefense.row_key == "infantry+artillery|line")
-- 兵种顺序不影响行键。
local mixedReversed = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry", "artillery" }, formation = "line", terrain = "open", facing = "front"
})
assert(mixedReversed.row_key == mixedDefense.row_key and mixedReversed.defense == 7)
-- 12.8.4：道路纵队的射击防御同纵队，防御表没有独立道路纵队行，取纵队行。
local roadColumnDefense = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "march_column", terrain = "open", facing = "front"
})
assert(roadColumnDefense.status == "ok" and roadColumnDefense.defense == 4
    and roadColumnDefense.row_key == "infantry|column"
    and roadColumnDefense.trace.row_formation == "column"
    and roadColumnDefense.trace.formation_rule == "12.8.4")
-- T21：缺表、缺行、缺格、缺朝向、缺地形都显式报缺。
assert(shooting.fireDefense(nil, { personnel = { "infantry" }, formation = "line",
    terrain = "open" }).reason == "fire_defense_table_missing")
local missingRow = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "skirmish", terrain = "open", facing = "front" })
assert(missingRow.status == "missing" and missingRow.reason == "fire_defense_row_missing"
    and missingRow.trace.row_key == "infantry|skirmish")
local missingCell = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "line", terrain = "marsh", facing = "front" })
assert(missingCell.reason == "fire_defense_cell_missing" and missingCell.cell_key == "marsh|front")
local missingFacing = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "line", terrain = "open" })
assert(missingFacing.reason == "target_facing_missing")
assert(shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "line" }).reason == "target_terrain_missing")
assert(shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "bogus", terrain = "open" }).reason == "unknown_target_formation")

-- 15.7 密集目标 ----------------------------------------------------------------

assert(shooting.density({ strength = 9 }, densityTable()).modifier == 0)
assert(shooting.density({ strength = 9 }, densityTable()).dense == false)
-- 15.4 算例：11 个兵力点 → +3；条文示例：16 个兵力点 → +12。
assert(shooting.density({ strength = 11 }, densityTable()).modifier == 3)
assert(shooting.density({ strength = 16 }, densityTable()).modifier == 12)
assert(shooting.density({ strength = 24 }, densityTable()).modifier == 18)
-- T21：兵力未知、表缺失、区间未覆盖都显式报缺，不当作 0 修正。
assert(shooting.density({}, densityTable()).reason == "target_strength_missing")
assert(shooting.density({ strength = 11 }, nil).reason == "density_table_missing")
local uncovered = shooting.density({ strength = 40 }, densityTable())
assert(uncovered.status == "missing" and uncovered.reason == "density_band_missing")
local overlapping = shooting.density({ strength = 11 }, {
    cells = { { lower = 5, upper = 12, modifier = 3 }, { lower = 12, upper = 20, modifier = 6 } } })
assert(overlapping.status == "invalid" and overlapping.reason == "density_cells_not_ascending_or_overlap")
assert(shooting.density({ strength = -1 }, densityTable()).reason
    == "target_strength_must_be_a_non_negative_integer")
-- 边界：10–12 的两端都命中 +3。
assert(shooting.density({ strength = 10 }, densityTable()).modifier == 3)
assert(shooting.density({ strength = 12 }, densityTable()).modifier == 3)

-- 15.7.1 目标密度效果：第 2、3 项只由整格兵力点与阵型决定，故由本模块直接改判。
assert(shooting.denseDefense({ formation = "line", strength = 6 }).row_formation == "line")
local denseLine = shooting.denseDefense({ formation = "line", strength = 7 })
assert(denseLine.row_formation == "column" and denseLine.rule == "15.7.1.2")
local denseSquare = shooting.denseDefense({ formation = "square", strength = 10 })
assert(denseSquare.defense == 4 and denseSquare.requires_table == false
    and denseSquare.rule == "15.7.1.3")
-- 恰好 9 点的方阵不算大方阵；恰好 6 点的横队不算双列。
assert(shooting.denseDefense({ formation = "square", strength = 9 }).defense == nil)
assert(shooting.denseDefense({ formation = "column", strength = 11 }).rule == nil)
-- T21：缺兵力或非法阵型显式报出，不当作不密集。
assert(shooting.denseDefense({ formation = "line" }).reason == "target_strength_missing")
assert(shooting.denseDefense({ formation = "wedge", strength = 10 }).reason
    == "unknown_target_formation")
-- 15.7.1 第 3 项：大方阵的火防由条文直接给出，注入里故意不放火力防御表也能结算。
local denseSquarePhase = shooting.create({
    phase_id = "dense-square", shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "square", terrain = "open",
        facing = "front", strength = 10,
        stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                    echelon = "battalion", morale = 20 } } } },
    inject = inject({ fire_defense = false }) })
assert(denseSquarePhase.status == "ok", denseSquarePhase.reason)
local denseSquareShot = shooting.resolveAttack(denseSquarePhase.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(denseSquareShot.status == "result" and denseSquareShot.defense == 4
    and denseSquareShot.defense_detail.rule == "15.7.1.3"
    and denseSquareShot.defense_detail.table_used == false,
    tostring(denseSquareShot.status) .. "/" .. tostring(denseSquareShot.reason))

-- 15.3 火力值 ------------------------------------------------------------------

local value = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5
})
assert(value.status == "ok" and value.value == 6 and value.multiplier == 2 and value.points == 3)
assert(value.value_formula == "multiplier_times_points" and value.first_fire == false)
-- 15.3：混乱 ×1/2（火力修正是累积的）。
local disorderValue = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, state = "disorder"
})
assert(disorderValue.value == 3 and disorderValue.value_formula == "multiplier_times_points_half_disorder")
-- 印刷值行：命中 printed 时用印刷火力值；混乱再减半。
local printed = shooting.fireValue(fireValueTable(), {
    kind = "artillery", formation = "general", row_key = "printed_artillery",
    firing_points = 2, strength = 3, printed_fire = 8,
    artillery_state = "deployed", has_ammo = true
})
assert(printed.status == "ok" and printed.value == 8 and printed.value_formula == "printed")
local printedDisorder = shooting.fireValue(fireValueTable(), {
    kind = "artillery", formation = "general", row_key = "printed_artillery",
    firing_points = 2, strength = 3, printed_fire = 8, state = "disorder",
    artillery_state = "deployed", has_ammo = true
})
assert(printedDisorder.value == 4 and printedDisorder.value_formula == "printed_half_disorder")
-- 缺印刷值时显式报缺，不当作 0。
assert(shooting.fireValue(fireValueTable(), {
    kind = "artillery", formation = "general", row_key = "printed_artillery",
    firing_points = 2, strength = 3, artillery_state = "deployed",
    has_ammo = true }).reason == "printed_fire_missing")
-- 明文不可射击的行与状态：none，且带规则依据。
local noneRow = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "no_fire_row",
    firing_points = 3, strength = 5
})
assert(noneRow.status == "none" and noneRow.reason == "table_row_has_no_fire_value")
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, state = "pgd" }).reason == "pgd_cannot_fire")
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "march_column", row_key = "line_infantry",
    firing_points = 3, strength = 5 }).reason == "march_column_cannot_fire")
-- 15.5.4：突击中的步兵在射击环节不进行火力战。
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, in_assault = true }).reason
    == "in_assault_does_not_fire_in_fire_phase")
-- 15.5.5：炮兵必须有弹药补给。挂车炮兵射击值为 none。
assert(shooting.fireValue(fireValueTable(), {
    kind = "artillery", formation = "general", row_key = "printed_artillery",
    firing_points = 2, strength = 3, printed_fire = 8, artillery_state = "deployed",
    has_ammo = false }).reason == "artillery_without_ammo_cannot_fire")
assert(shooting.fireValue(fireValueTable(), {
    kind = "artillery", formation = "general", row_key = "printed_artillery",
    firing_points = 2, strength = 3, printed_fire = 8, artillery_state = "limbered"
}).reason == "limbered_artillery_has_no_fire_value")
assert(shooting.fireValue(fireValueTable(), {
    kind = "artillery", formation = "general", row_key = "printed_artillery",
    firing_points = 2, strength = 3, printed_fire = 8, artillery_state = "deployed"
}).reason == "ammo_supply_missing")
-- 15.6.3：骑兵棋面上的散兵值不是火力强度。
assert(shooting.fireValue(fireValueTable(), {
    kind = "cavalry", formation = "skirmish", row_key = "skirmish_infantry",
    firing_points = 2, strength = 4 }).reason == "unit_has_no_fire_value")
-- T21：行缺失、行键缺失、火力值表缺失、参与点数超过现有兵力、负值都显式报出。
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "absent_row",
    firing_points = 3, strength = 5 }).reason == "fire_value_row_missing")
assert(shooting.fireValue(nil, {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5 }).reason == "fire_value_table_missing")
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line",
    firing_points = 3, strength = 5 }).reason == "fire_value_row_key_missing")
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 6, strength = 5 }).reason == "firing_points_above_strength")
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = -1, strength = 5 }).reason == "firing_points_must_be_a_non_negative_integer")
assert(shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 0, strength = 5 }).reason == "no_firing_points_left")

-- 15.3.1 可选首发射击：开／关两态（硬性要求）------------------------------------

-- 关（默认，不传 opts）：标准流程，倍数不 +1。
local firstFireOff = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, first_fire_used = false
})
assert(firstFireOff.status == "ok" and firstFireOff.value == 6 and firstFireOff.multiplier == 2)
assert(firstFireOff.first_fire == false and firstFireOff.trace.rule == "15.3")
-- 显式 optional = {} 与显式 false 也等于没开。
local explicitEmpty = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, first_fire_used = false, opts = { optional = {} }
})
assert(explicitEmpty.value == 6 and explicitEmpty.first_fire == false)
local explicitFalse = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, first_fire_used = false,
    opts = { optional = { first_fire = false } }
})
assert(explicitFalse.value == 6 and explicitFalse.first_fire == false)
-- 开：显式 first_fire = true 才生效，倍数 +1（合成表 x2 → x3）。
local firstFireOn = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, first_fire_used = false,
    opts = { optional = { first_fire = true } }
})
assert(firstFireOn.status == "ok" and firstFireOn.value == 9 and firstFireOn.multiplier == 3)
assert(firstFireOn.first_fire == true and firstFireOn.trace.rule == "15.3.1")
-- 15.3.1 只限横队步兵；已射击过、非横队、非步兵都不加成。
local firstFireUsed = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 3, strength = 5, first_fire_used = true,
    opts = { optional = { first_fire = true } }
})
assert(firstFireUsed.value == 6 and firstFireUsed.first_fire == false)
local firstFireColumn = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "column", row_key = "line_infantry",
    firing_points = 3, strength = 5, first_fire_used = false,
    opts = { optional = { first_fire = true } }
})
assert(firstFireColumn.value == 6 and firstFireColumn.first_fire == false)
assert(shooting.options({ optional = { first_fire = true } }).optional.first_fire == true)
assert(shooting.options(nil).optional.first_fire == nil)
-- 未知可选规则名与非法取值显式报错，不猜。
assert(shooting.options({ optional = { first_volley = true } }).reason == "unknown_optional_rule")
assert(shooting.options({ optional = { first_fire = 1 } }).reason == "optional_rule_must_be_boolean")
assert(shooting.options({ optional = "yes" }).reason == "opts_optional_must_be_a_table")
assert(shooting.options("yes").reason == "opts_must_be_a_table")

-- 开可选但未用的场合：结果与关闭态逐字段一致（证明开关不改变既有结果）。
local plainOff = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 4, strength = 4, first_fire_used = true, state = "disorder"
})
local plainOn = shooting.fireValue(fireValueTable(), {
    kind = "infantry", formation = "line", row_key = "line_infantry",
    firing_points = 4, strength = 4, first_fire_used = true, state = "disorder",
    opts = { optional = { first_fire = true } }
})
assert(plainOff.value == plainOn.value and plainOff.value == 4)
assert(plainOff.multiplier == plainOn.multiplier and plainOff.first_fire == plainOn.first_fire)

-- 15.4 合并、列移、15.4.3 范围（与 engine/fire.lua 对齐，不重写查表）-----------

-- T02：火力 18、火防 7 → 2.5:1；原骰 43 经密度 +3 修正为 46 → 1 点伤亡。
local t02 = shooting.combine({
    firepower = 18, defense = 7, dice = 43, roll_modifier = 3, table = fireTable()
})
assert(t02.status == "result", t02.reason)
assert(t02.trace.base_column_id == "2.5:1" and t02.trace.effective_column_id == "2.5:1")
assert(t02.trace.modified_dice == 46 and t02.result_code == "SYNTH-1"
    and t02.effects.losses == 1)
assert(t02.trace.ratio_limits.capped_to_10_to_1 == false)
assert(t02.trace.ratio_limits.minimum_column == "1:3"
    and t02.trace.ratio_limits.maximum_column == "10:1")
-- 15.4.3：比率低于最低列（1:3）显式报缺，不当作 0 伤亡。2 对 7 低于 1:3。
local belowMinimum = shooting.combine({ firepower = 2, defense = 7, dice = 43, table = fireTable() })
assert(belowMinimum.status == "missing" and belowMinimum.reason == "ratio_below_minimum_column"
    and belowMinimum.minimum_column == "1:3")
-- 15.4.3：真实比率落在表内时不做上限标记（18:7 不足 10:1）。
assert(t02.trace.ratio_limits.capped_to_10_to_1 == false)
-- 15.4.3：比率高于 10:1 时按 10:1 处理：落在表上最高的 10:1 列，并留下上限标记。
local capped = shooting.combine({ firepower = 70, defense = 1, dice = 43, table = fireTable() })
assert(capped.status == "result" and capped.trace.ratio_limits.capped_to_10_to_1 == true
    and capped.trace.effective_column_id == "10:1"
    and capped.trace.ratio_limits.maximum_column == "10:1")
-- 恰好在 1:3 上不算低于最低列。
assert(shooting.combine({ firepower = 3, defense = 9, dice = 11, table = fireTable() }).status == "no_loss")
-- 骰点修正越过 36 格栅格：显式报缺，不当成 66 或无损。
local diceOverflow = shooting.combine({ firepower = 18, defense = 7, dice = 66,
    roll_modifier = 3, table = fireTable() })
assert(diceOverflow.status == "missing" and diceOverflow.reason == "dice_shift_out_of_range")
-- 15.4.1／T13：表内空白与明确无损分开。
assert(shooting.combine({ firepower = 18, defense = 7, dice = 61, table = fireTable() }).status == "blank")
assert(shooting.combine({ firepower = 18, defense = 7, dice = 11, table = fireTable() }).status == "no_loss")
-- T21：缺表、缺行、缺格都显式报缺。
assert(shooting.combine({ firepower = 18, defense = 7, dice = 43 }).reason == "table_missing")
assert(shooting.combine({ firepower = 18, defense = 7, dice = 43,
    table = { columns = fireTable().columns, rows = {} } }).reason == "dice_row_missing")
assert(shooting.combine({ firepower = 18, defense = 7, dice = 46,
    table = { columns = fireTable().columns, rows = { [46] = {} } } }).reason == "table_cell_missing")
assert(shooting.combine({ firepower = 18, defense = 7, dice = 43,
    column_shift = 5, table = fireTable() }).reason == "column_shift_out_of_range")
-- 输入校验。
assert(shooting.combine({ defense = 7, dice = 43, table = fireTable() }).reason == "firepower_missing")
assert(shooting.combine({ firepower = 0, defense = 7, dice = 43,
    table = fireTable() }).reason == "firepower_must_be_positive")
assert(shooting.combine({ firepower = 18, dice = 43, table = fireTable() }).reason == "defense_missing")
assert(shooting.combine({ firepower = 18, defense = 7.5, dice = 43,
    table = fireTable() }).reason == "defense_must_be_a_positive_integer")
assert(shooting.combine({ firepower = 18, defense = 7, table = fireTable() }).reason == "dice_missing")
assert(shooting.combine({ firepower = 18, defense = 7, dice = 70,
    table = fireTable() }).reason == "dice_must_be_an_ordered_2d6_value")
assert(shooting.combine({ firepower = 18, defense = 7, dice = 43, roll_modifier = 1.5,
    table = fireTable() }).reason == "shifts_must_be_integers")

-- 15.5 同时射击快照 --------------------------------------------------------------

-- 两格横队：h1 与 h2，共 5 点（快照时点 = 环节开始）。h1 格的射击者先受损 1 点，
-- h2 格仍是 5 点横队；目标格有 11 点，故密度 +3。
local function t07Phase(extraOpts)
    local spec = {
        phase_id = "fire-phase-1",
        shooters = {
            lineShooter("s1", "h1"),
            {
                id = "s2", side = "FR", hex = "h2", kind = "infantry", formation = "line",
                facing = "front", arc = { "front" }, direction = "front",
                strength = 5, fire_row = "line_infantry", first_fire_used = false
            }
        },
        targets = {
            { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
              facing = "front", strength = 11,
              stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                          echelon = "battalion", morale = 20 } } }
        },
        inject = inject()
    }
    if extraOpts then spec.opts = extraOpts end
    return shooting.create(spec)
end

local phaseBuilt = t07Phase()
assert(phaseBuilt.status == "ok", phaseBuilt.reason)
local phase = phaseBuilt.phase
-- 快照真的冻结：h1 的单位在快照后又被扣 1 点，但快照里的兵力仍是 5。
local s1frozen = phase.shooters_by_hex["FR@h1"][1]
s1frozen.strength = 5
phase.inject.mutated_strength_after_snapshot = 4

local attack = shooting.resolveAttack(phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1",
    dice = 43, target_kind = "infantry", target_band = "short",
    event_id = "T07-event", rule = "15.5"
})
assert(attack.status == "result", attack.reason)
-- 还击用快照的 5 点与原阵型：火力 5×2=10（无首发射击）。目标格 11 点在横队上，
-- 按 15.7.1 第 2 项视为密集，火力防御按纵队查表（合成表里是 4）→ 10 对 4 取 2.5:1 列。
assert(attack.firepower == 10 and attack.defense == 4)
assert(attack.defense_detail.rule == "15.7.1.2"
    and attack.defense_detail.reclassified == true
    and attack.defense_detail.row_key == "infantry|column", tostring(attack.defense_detail.rule))
assert(attack.trace.density_modifier == 3 and attack.trace.modified_dice == 46)
assert(attack.effects.losses == 1 and attack.pending.target_hex == "t1")
-- 快照的冻结兵力未被任何计算改动。
assert(s1frozen.strength == 5 and s1frozen.formation == "line")

-- 15.4.1：同一目标格本环节再次被有意射击 → 显式拒绝。
local repeatTarget = shooting.resolveAttack(phase, {
    shooter_hex = "h2", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short"
})
assert(repeatTarget.status == "invalid" and repeatTarget.reason == "target_hex_already_attacked")
-- 15.5.2：h1 格本环节已经射击过，换目标格也被拒。
local repeatShooter = shooting.resolveAttack(phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t2", dice = 43,
    target_kind = "infantry", target_band = "short"
})
assert(repeatShooter.status == "missing" and repeatShooter.reason == "target_hex_not_in_snapshot")
-- 快照外的目标格报缺，不隐式新建。
assert(shooting.resolveAttack(phase, {
    shooter_hex = "h9", shooter_side = "FR", target_hex = "t1", dice = 43
}).reason == "shooter_hex_not_in_snapshot")
-- 指定的射击者不在该格：报缺。
assert(shooting.resolveAttack(phase, {
    shooter_hex = "h1", shooter_side = "FR", shooter_unit = "s2", target_hex = "t1", dice = 43
}).reason == "shooter_not_in_snapshot_hex")
-- 骰点非法、列移非法都显式拒绝。
assert(shooting.resolveAttack(phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 70
}).reason == "dice_must_be_an_ordered_2d6_value")
-- 环节结束：损失只扣一次，且位移／状态变化进待办（15.5）。
local endPhase = shooting.endPhase(phase)
assert(endPhase.status == "ok", endPhase.reason)
assert(endPhase.losses_total == 1 and #endPhase.applied == 1)
assert(endPhase.applied[1].losses[1].id == "d1" and endPhase.applied[1].losses[1].taken == 1)
assert(endPhase.applied[1].losses[1].strength_after == 4)
-- T07：环节结束落实 4 点、进入混乱并完成收拢（状态变化是待办，不在环节内生效）。
assert(endPhase.pending_shifts[1].shifts.state == "disorder")
assert(endPhase.strength_ledger["t1"]["d1"] == 4)
-- 重复调用不重复扣损。
local again = shooting.endPhase(phase)
assert(again.already_finalized == true and again.losses_total == 1)
assert(again.strength_ledger["t1"]["d1"] == 4)
-- 快照仍可读，且没有被写改。
assert(phase.targets_by_hex["t1"].strength == 11 and phase.targets_by_hex["t1"].formation == "line")
assert(phase.shooters_by_hex["FR@h1"][1].strength == 5)
-- 17.1.4 士气交接：事件已登记、单位清单齐全，掷骰仍归 morale.lua。
assert(#endPhase.morale == 1 and endPhase.morale[1].event_id == "T07-event")
assert(endPhase.morale[1].required == true and #endPhase.morale[1].check_units == 1)

-- 15.5：同时射击的顺序无关性。同一批射击，改变遍历顺序结果必须完全相同。
local function orderRun(order)
    local built = shooting.create({
        phase_id = "order-" .. table.concat(order, "-"),
        shooters = {
            lineShooter("a", "h1"), lineShooter("b", "h2"), lineShooter("c", "h3")
        },
        targets = {
            { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
              facing = "front", strength = 11,
              stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                          echelon = "battalion", morale = 20 } },
              allow_repeat = true }
        },
        inject = inject()
    })
    assert(built.status == "ok", built.reason)
    local outcomes = {}
    for _, hex in ipairs(order) do
        local shot = shooting.resolveAttack(built.phase, {
            shooter_hex = hex, shooter_side = "FR", target_hex = "t1", dice = 43,
            target_kind = "infantry", target_band = "short"
        })
        outcomes[hex] = { status = shot.status, firepower = shot.firepower,
            defense = shot.defense, modified_dice = shot.trace and shot.trace.modified_dice,
            losses = shot.effects and shot.effects.losses }
    end
    -- 每个射击格都是独立的合成攻击（15.5.3），各自用同一批冻结值。
    for _, hex in ipairs(order) do
        local outcome = outcomes[hex]
        assert(outcome.status == "result", hex)
        assert(outcome.firepower == 10 and outcome.defense == 4, hex)
        assert(outcome.modified_dice == 46 and outcome.losses == 1, hex)
    end
    return outcomes
end

local forward = orderRun({ "h1", "h2", "h3" })
local backward = orderRun({ "h3", "h2", "h1" })
local shuffled = orderRun({ "h2", "h3", "h1" })
for _, hex in ipairs({ "h1", "h2", "h3" }) do
    local a, b, c = forward[hex], backward[hex], shuffled[hex]
    assert(a.status == b.status and b.status == c.status, hex)
    assert(a.firepower == b.firepower and b.firepower == c.firepower, hex)
    assert(a.defense == b.defense and b.defense == c.defense, hex)
    assert(a.modified_dice == b.modified_dice and b.modified_dice == c.modified_dice, hex)
    assert(a.losses == b.losses and b.losses == c.losses, hex)
end

-- 顺序无关的第二层证明：先把某一格扣损再让另一格射击，结果不变（损失回头不影响本环节）。
local ledgerRun = shooting.create({
    phase_id = "ledger-order", shooters = { lineShooter("a", "h1"), lineShooter("b", "h2") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11, allow_repeat = true,
        stack = { { id = "d1", kind = "infantry", strength = 4, base = 6,
                    echelon = "battalion", morale = 20 } } } },
    inject = inject()
})
assert(ledgerRun.status == "ok", ledgerRun.reason)
local firstShot = shooting.resolveAttack(ledgerRun.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
-- 类比 T07：h1 先受损 1 点（写进台账），h2 仍以快照的 5 点还击。
ledgerRun.phase.queue.strength_ledger["t1"] = { d1 = 4 }
local secondShot = shooting.resolveAttack(ledgerRun.phase, {
    shooter_hex = "h2", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(firstShot.firepower == secondShot.firepower and secondShot.firepower == 10)
assert(firstShot.trace.modified_dice == secondShot.trace.modified_dice
    and secondShot.trace.modified_dice == 46)
assert(ledgerRun.phase.shooters_by_hex["FR@h2"][1].strength == 5)

-- 15.5 快照内的可选规则取值一起冻结：开可选后两格横队都拿到 +1 倍数。
local function optionalPhase(optional)
    local built = shooting.create({
        phase_id = "optional-freeze",
        shooters = { lineShooter("a", "h1"), lineShooter("b", "h2") },
        targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
            facing = "front", strength = 11, allow_repeat = true,
            stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                        echelon = "battalion", morale = 20 } } } },
        opts = optional and { optional = { first_fire = true } } or nil,
        inject = inject()
    })
    assert(built.status == "ok", built.reason)
    return built
end

local offPhase = optionalPhase(false)
local offShot = shooting.resolveAttack(offPhase.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(offShot.status == "result" and offShot.firepower == 10)
assert(offShot.shooters[1].first_fire == false and offShot.shooters[1].multiplier == 2)

local onPhase = optionalPhase(true)
local onShot = shooting.resolveAttack(onPhase.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(onShot.status == "result" and onShot.firepower == 15)
assert(onShot.shooters[1].first_fire == true and onShot.shooters[1].multiplier == 3
    and onShot.shooters[1].rule == "15.3.1")
-- 开启可选不改变「未用可选者」的结果：两态快照的可选取值各自独立。
assert(onPhase.phase.optional.first_fire == true and offPhase.phase.optional.first_fire == nil)

-- 快照同时冻结可选规则取值：环节创建后再改调用方传入的 opts 表，本环节仍按创建时取值计算。
local mutableOpts = { optional = { first_fire = true } }
local frozenPhase = shooting.create({
    phase_id = "optional-freeze-2", shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11,
        stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                    echelon = "battalion", morale = 20 } } } },
    opts = mutableOpts, inject = inject()
})
assert(frozenPhase.status == "ok", frozenPhase.reason)
mutableOpts.optional.first_fire = false
mutableOpts.optional.second_rule = true
local frozenOptional = shooting.resolveAttack(frozenPhase.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(frozenOptional.status == "result" and frozenOptional.firepower == 15)
assert(frozenOptional.shooters[1].first_fire == true)

-- 15.5.3 两格横队对两个不同目标格：各自独立掷骰，不算重复射击。
local twoHex = shooting.create({
    phase_id = "two-hex", shooters = { lineShooter("a", "h1") },
    targets = {
        { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
          facing = "front", strength = 11,
          stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                      echelon = "battalion", morale = 20 } } },
        { hex = "t2", kind = "infantry", formation = "line", terrain = "open",
          facing = "front", strength = 11,
          stack = { { id = "d2", kind = "infantry", strength = 5, base = 6,
                      echelon = "battalion", morale = 20 } } }
    },
    inject = inject()
})
assert(twoHex.status == "ok", twoHex.reason)
local shotT1 = shooting.resolveAttack(twoHex.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(shotT1.status == "result")
-- 同一射手格对第二个目标格：15.5.3「同一单位不得对同一单位打两次」的例外，同一格却要报重复。
local shotT2 = shooting.resolveAttack(twoHex.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t2", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(shotT2.status == "invalid" and shotT2.reason == "shooting_hex_already_fired")

-- 15.5.3 多格射击单位：两格横队共用同一单位身份，可各自射击不同目标，
-- 但不得对同一目标单位打两次。目标格允许重复攻击（15.4.1 放开）以便单独检验 15.5.3。
local multiHex = shooting.create({
    phase_id = "multi-hex-unit",
    shooters = {
        { id = "multi", side = "FR", hex = "h1", kind = "infantry", formation = "line",
          facing = "front", arc = { "front" }, direction = "front", strength = 5,
          fire_row = "line_infantry" },
        { id = "multi", side = "FR", hex = "h2", kind = "infantry", formation = "line",
          facing = "front", arc = { "front" }, direction = "front", strength = 5,
          fire_row = "line_infantry" }
    },
    targets = {
        { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
          facing = "front", strength = 11, allow_repeat = true,
          stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                      echelon = "battalion", morale = 20 } } },
        { hex = "t2", kind = "infantry", formation = "line", terrain = "open",
          facing = "front", strength = 11, allow_repeat = true,
          stack = { { id = "d2", kind = "infantry", strength = 5, base = 6,
                      echelon = "battalion", morale = 20 } } }
    },
    inject = inject()
})
assert(multiHex.status == "ok", multiHex.reason)
local multiFirst = shooting.resolveAttack(multiHex.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(multiFirst.status == "result")
-- 第二个射击格打同一目标：15.5.3 拦住（同一单位不得两次打同一单位）。
local multiRepeat = shooting.resolveAttack(multiHex.phase, {
    shooter_hex = "h2", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(multiRepeat.status == "invalid"
    and multiRepeat.reason == "unit_already_fired_at_this_target"
    and multiRepeat.rule == "15.5.3", tostring(multiRepeat.status) .. "/" .. tostring(multiRepeat.reason))
-- 第二个射击格打另一个目标：15.5.3 明确允许，两次独立掷骰。
local multiOther = shooting.resolveAttack(multiHex.phase, {
    shooter_hex = "h2", shooter_side = "FR", target_hex = "t2", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(multiOther.status == "result")

-- 15.5.2：同一个射击格每环节只能射击一次，allow_repeat 也不例外。
local repeatPhase = shooting.create({
    phase_id = "square-repeat",
    shooters = {
        { id = "sq", side = "FR", hex = "h1", kind = "infantry", formation = "square",
          facing = "front", arc = { "front" }, direction = "front",
          strength = 9, fire_row = "line_infantry" }
    },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11, allow_repeat = true,
        stack = { { id = "d1", kind = "infantry", strength = 5, base = 6,
                    echelon = "battalion", morale = 20 } } } },
    inject = inject()
})
assert(repeatPhase.status == "ok", repeatPhase.reason)
local squareFirst = shooting.resolveAttack(repeatPhase.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(squareFirst.status == "result")
-- 同一射击格对同一目标第二次：15.5.2 先拦住（格限制强于单位限制）。
local squareSecond = shooting.resolveAttack(repeatPhase.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43,
    target_kind = "infantry", target_band = "short" })
assert(squareSecond.status == "invalid" and squareSecond.reason == "shooting_hex_already_fired"
    and squareSecond.rule == "15.5.2",
    tostring(squareSecond.status) .. "/" .. tostring(squareSecond.reason))

-- 快照与射击输入的自检边界（T21）-----------------------------------------------

-- 兵力缺失、朝向缺失、兵力为 0、非法取值一律显式报出，不按 0 冻结。
assert(shooting.create({ phase_id = "b1", shooters = { { id = "x", side = "FR", hex = "h1",
    kind = "infantry", formation = "line", facing = "front" } } }).reason
    == "shooter_strength_missing")
assert(shooting.create({ phase_id = "b2", shooters = { { id = "x", side = "FR", hex = "h1",
    kind = "infantry", formation = "line", strength = 5 } } }).reason
    == "shooter_facing_missing")
assert(shooting.create({ phase_id = "b3", shooters = { { id = "x", side = "FR", hex = "h1",
    kind = "infantry", formation = "line", strength = -1, facing = "front" } } }).reason
    == "shooter_strength_must_be_a_non_negative_integer")
assert(shooting.create({ phase_id = "b4", shooters = {} }).status == "ok")
assert(shooting.create({}).reason == "phase_id_missing")
assert(shooting.create({ phase_id = "b5", named_wrong = 1 }).reason == "unknown_phase_field")
-- 兵力为 0 的单位不进快照（17.3.5 明文结果，不是缺数据）。
local zeroPhase = shooting.create({ phase_id = "b6", shooters = { { id = "z", side = "FR",
    hex = "h1", kind = "infantry", formation = "line", strength = 0, facing = "front" } } })
assert(zeroPhase.status == "ok" and #zeroPhase.phase.shooters == 0)
assert(zeroPhase.skipped_shooters[1].reason == "destroyed_has_no_strength")
-- 目标格兵力未知、地形未知都显式报缺。
assert(shooting.create({ phase_id = "b7", targets = { { hex = "t1", kind = "infantry",
    formation = "line", terrain = "open" } } }).reason == "target_strength_missing")
assert(shooting.create({ phase_id = "b8", targets = { { hex = "t1", kind = "infantry",
    formation = "line", strength = 5 } } }).reason == "target_terrain_missing")
-- 缺火力防御表：整次攻击报缺，不当作火防 0。
local noDefenseTable = shooting.create({ phase_id = "b9",
    shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = { fire_table = fireTable(), fire_value = fireValueTable(), density = densityTable() } })
assert(noDefenseTable.status == "ok", noDefenseTable.reason)
assert(shooting.resolveAttack(noDefenseTable.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 }).reason == "fire_defense_table_missing")
-- 缺密度表：显式报缺，不当作 +0。
local noDensity = shooting.create({ phase_id = "b10", shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = inject({ density = false }) })
assert(noDensity.status == "ok", noDensity.reason)
assert(shooting.resolveAttack(noDensity.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 }).reason == "density_table_missing")
-- 缺火力值表：显式报缺。
local noValueTable = shooting.create({ phase_id = "b11", shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = inject({ fire_value = false }) })
assert(noValueTable.status == "ok", noValueTable.reason)
assert(shooting.resolveAttack(noValueTable.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 }).reason == "fire_value_table_missing")
-- 无有资格射击者：none 并列出逐单位原因。
local noShooter = shooting.create({ phase_id = "b12",
    shooters = { { id = "c", side = "FR", hex = "h1", kind = "cavalry", formation = "skirmish",
        facing = "front", arc = { "front" }, direction = "front", strength = 4,
        fire_row = "skirmish_infantry" } },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = inject() })
assert(noShooter.status == "ok", noShooter.reason)
local noneShot = shooting.resolveAttack(noShooter.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 })
assert(noneShot.status == "none" and noneShot.reason == "no_eligible_shooters")
assert(noneShot.none_fire[1].reason == "unit_has_no_fire_value")
-- 背面射击不在正面弧内：none 且带 15.5.1。
local backShot = shooting.create({ phase_id = "b13",
    shooters = { { id = "a", side = "FR", hex = "h1", kind = "infantry", formation = "line",
        facing = "front", arc = { "front" }, direction = "rear", strength = 5,
        fire_row = "line_infantry" } },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = inject() })
assert(backShot.status == "ok", backShot.reason)
local rear = shooting.resolveAttack(backShot.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 })
assert(rear.status == "none" and rear.none_fire[1].rule == "15.5.1")
-- 行键缺失（上层的国籍／部队类型行没给）：显式报缺。
local noRowKey = shooting.create({ phase_id = "b14",
    shooters = { { id = "a", side = "FR", hex = "h1", kind = "infantry", formation = "line",
        facing = "front", arc = { "front" }, direction = "front", strength = 5 } },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = inject() })
assert(noRowKey.status == "ok", noRowKey.reason)
assert(shooting.resolveAttack(noRowKey.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 }).reason == "fire_value_row_key_missing")

-- 缺失的损失数据不当成零伤亡：result 单元格没有 effects 时显式报缺。
local noEffects = shooting.create({ phase_id = "b15", shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = inject({ fire_table = {
        id = "synthetic-no-effects", version = "1",
        columns = fireTable().columns,
        rows = { [46] = { ["2.5:1"] = { kind = "result", code = "SYNTH-X" } } }
    } }) })
assert(noEffects.status == "ok", noEffects.reason)
-- 火力 10 对 7 落在 1:1 列，命中没有 effects 的结果格。
local noEffectsShot = shooting.resolveAttack(noEffects.phase, {
    shooter_hex = "h1", shooter_side = "FR", target_hex = "t1", dice = 43 })
assert(noEffectsShot.status == "missing" and noEffectsShot.reason == "effects_missing",
    tostring(noEffectsShot.reason))

-- 堆叠兵力不足以吸收损失：环节结束返回 incomplete 与差额，不静默截断。（火力 10 对 7 落在 1:1 列。）
local thinStack = shooting.create({ phase_id = "b16", shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11,
        stack = { { id = "d1", kind = "infantry", strength = 1, base = 6,
                    echelon = "battalion", morale = 20 } } } },
    inject = inject({ fire_table = {
        id = "synthetic-heavy", version = "1",
        columns = fireTable().columns,
        rows = { [46] = { ["2.5:1"] = { kind = "result", code = "SYNTH-3",
            effects = { losses = 3 } } } }
    } }) })
assert(thinStack.status == "ok", thinStack.reason)
local thinShot = shooting.resolveAttack(thinStack.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 })
assert(thinShot.status == "result" and thinShot.effects.losses == 3)
local thinEnd = shooting.endPhase(thinStack.phase)
assert(thinEnd.status == "incomplete" and thinEnd.reason == "stack_strength_insufficient")
assert(thinEnd.unallocated[1].unallocated == 2 and thinEnd.losses_total == 3)
-- 堆叠缺失（奇袭／意外受击且调用方没给堆叠）：显式报缺，不当作无损。
local noStack = shooting.create({ phase_id = "b17", shooters = { lineShooter("a", "h1") },
    targets = { { hex = "t1", kind = "infantry", formation = "line", terrain = "open",
        facing = "front", strength = 11 } },
    inject = inject() })
assert(noStack.status == "ok", noStack.reason)
assert(shooting.resolveAttack(noStack.phase, { shooter_hex = "h1", shooter_side = "FR",
    target_hex = "t1", dice = 43 }).status == "result")
local noStackEnd = shooting.endPhase(noStack.phase)
assert(noStackEnd.status == "ok" and #noStackEnd.missing == 1
    and noStackEnd.missing[1].reason == "target_stack_missing")
assert(noStackEnd.losses_total == 0 and noStackEnd.losses_queued == 1
    and #noStackEnd.applied == 0)

-- 15.2 通用扩展点 row_suffix：调用方行键的第三段（`兵种…|阵型|后缀`），通规不解释其含义。
-- 专规用它让「同一兵种同一阵型但另有印刷行」的组合可寻址（如本条把某类状态单独列行）。
local suffixTable = {
    id = "synthetic-fire-defense-suffix",
    version = "1",
    rows = {
        ["artillery|general"] = { cells = { ["open|front"] = { defense = 9 } } },
        ["artillery|general|limbered"] = { cells = { ["open|front"] = { defense = 6 } } },
        ["artillery|general|deployed"] = { cells = { ["open|front"] = { defense = 8 } } }
    }
}
local suffixed = shooting.fireDefense(suffixTable, {
    personnel = { "artillery" }, formation = "general", terrain = "open", facing = "front",
    row_suffix = "limbered"
})
assert(suffixed.status == "ok" and suffixed.defense == 6)
assert(suffixed.row_key == "artillery|general|limbered")
assert(suffixed.trace.row_suffix == "limbered")
local suffixed2 = shooting.fireDefense(suffixTable, {
    personnel = { "artillery" }, formation = "general", terrain = "open", facing = "front",
    row_suffix = "deployed"
})
assert(suffixed2.status == "ok" and suffixed2.defense == 8)
-- 不给后缀时行键与既有形状逐字相同，不会误命中带后缀的行。
local noSuffix = shooting.fireDefense(suffixTable, {
    personnel = { "artillery" }, formation = "general", terrain = "open", facing = "front" })
assert(noSuffix.status == "ok" and noSuffix.defense == 9 and noSuffix.trace.row_suffix == nil)
local suffixMissingRow = shooting.fireDefense(defenseTable(), {
    personnel = { "infantry" }, formation = "line", terrain = "open", facing = "front",
    row_suffix = "limbered" })
assert(suffixMissingRow.status == "missing"
    and suffixMissingRow.reason == "fire_defense_row_missing")
assert(suffixMissingRow.trace.row_key == "infantry|line|limbered")
-- 后缀非法（空串／非字符串）显式报非法，不当成「没有后缀」。
assert(shooting.fireDefense(suffixTable, { personnel = { "artillery" }, formation = "general",
    terrain = "open", facing = "front", row_suffix = "" }).reason
    == "row_suffix_must_be_a_non_empty_string")
assert(shooting.fireDefense(suffixTable, { personnel = { "artillery" }, formation = "general",
    terrain = "open", facing = "front", row_suffix = 5 }).reason
    == "row_suffix_must_be_a_non_empty_string")

print("PASS: T07/T02/T21 shooting flow -- 15.1 range and arc, 15.2 fire defense lookup, 15.3 fire value, 15.3.1 optional first fire (both gated states), 15.4 combine/column caps, 15.5 simultaneous snapshot and order independence, 15.7 dense target and fire-defense cells, explicit missing/invalid instead of zero")

-- Optional reviewed assault-line aggregate: three real shooters, two actual
-- hexes. Never relax the default duplicate-hex guard for ordinary shooting.
do
    local function make(pointsB,omit)
        local a=lineShooter("mixed-a","h1");a.firing_points=2
        local b=lineShooter("mixed-b","h1");b.firing_points=pointsB
        local c=lineShooter("mixed-c","h2");c.firing_points=5
        local list={a,b,c}
        if omit then local d=lineShooter("mixed-d","h1");d.firing_points=1;list[#list+1]=d end
        local p=shooting.create({phase_id="mixed-line",shooters=list,targets={{hex="t1",kind="infantry",formation="line",
            terrain="open",facing="front",strength=11,stack={{id="d1",kind="infantry",strength=5,base=6,echelon="battalion",morale=20}}}},
            inject=inject()})
        assert(p.status=="ok",p.reason);return p.phase
    end
    local req={shooter_hex="h1",shooter_side="FR",target_hex="t1",dice=43,target_kind="infantry",target_band="short",rule="16.1.1",
        shooter_sources={{hex="h1",unit="mixed-a"},{hex="h1",unit="mixed-b"},{hex="h2",unit="mixed-c"}}}
    local p=make(2,false)
    assert(shooting.resolveAttack(p,req).reason=="combined_source_duplicate_or_invalid")
    req.assault_line_sources=true;req.rule="15.4.2"
    assert(shooting.resolveAttack(p,req).reason=="assault_line_sources_require_assault_context")
    req.rule="16.1.1"
    local over=shooting.resolveAttack(make(3,false),req)
    assert(over.reason=="assault_line_hex_firing_points_exceeded",over.reason)
    assert(shooting.resolveAttack(make(2,true),req).reason=="assault_line_source_omitted")
    local dupe=req.shooter_sources[2].unit;req.shooter_sources[2].unit="mixed-a"
    assert(shooting.resolveAttack(p,req).reason=="combined_source_duplicate_or_invalid")
    req.shooter_sources[2].unit=dupe
    local shot=shooting.resolveAttack(p,req)
    assert(shot.status=="result" and shot.firepower==18 and #shot.shooters==3,shot.reason)
    assert(p.shooters_by_hex["FR@h1"][1].fired_hexes.h1 and p.shooters_by_hex["FR@h1"][2].fired_hexes.h1 and p.shooters_by_hex["FR@h2"][1].fired_hexes.h2)
end
print("PASS explicit assault line sources cap four per joined hex; default still rejects repeated hex, three authentic shooters combine one shot")
