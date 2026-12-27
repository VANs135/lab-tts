-- 通规 15.1–15.5、15.7 完整射击流程，以及 15.5 的同时射击快照（验收 T07）。
-- 与 15.6 机会射击（rules/opportunity.lua）衔接；射击环节内的比值选列与查表委托给
-- engine/fire.lua，本模块只做流程、输入与快照，不重写选列与查表。
-- 只接收数据（单位属性、阵型、格与朝向关系、注入的火力表与防御／密度／火力值查表），
-- 不读取作品路径、剧本名、TTS 对象，不替玩家判定 LOS、不替玩家选目标。
--
-- 规则依据：
--   15.1     射击针对格子；把所有攻击该格的单位火力与目标格地形、阵型相比较后查表。
--   15.2     火力防御按「目标类型 → 阵型 → 格地形」逐项查出；侧射与目标规模另有修正。
--            具体表值由调用方注入（fire_defense 查表），通规不内置作品数值。
--   15.3     火力值 = 火力倍数 × 射击兵力点；查表结果为 printed 时用印刷火力值；
--            混乱 ×1/2；PGD、行军队列不可射击。
--   15.3.1   首发射击为可选规则：横队且本剧本此前未射击过的步兵，火力倍数 +1。
--            默认关闭；只有调用方显式 opts.optional.first_fire = true 才生效（见 M.options）。
--   15.4     总火力 ÷ 火力防御 = 比率，向下取整到较低列；15.4.1 同一格每环节只被有意射击一次；
--            15.4.2 各射击单位火力合并为一次攻击；15.4.3 不得低于 1:3，高于 10:1 按 10:1 处理。
--   15.5     火力战同时发生：以射击环节开始时的兵力、朝向与阵型射击，暂时无视本环节此前
--            所受损失及由此要求的强制变阵、混乱或溃退；这些在环节结束时统一落实，损失只扣一次。
--   15.5.1   只能通过正面朝向射击，且须对不相邻目标拥有 LOS；射程内任意目标格可被射击。
--   15.5.2   每个射击格每环节一次火力攻击；方阵与骑兵散兵为例外。
--   15.5.3   处于两格的横队／散兵步兵可让每格打不同目标，各自独立掷骰，但不得对同一单位打两次。
--   15.5.4   突击中的步兵及其目标在射击环节不进行火力战（本模块按 in_assault 显式报出）。
--   15.5.5   炮兵须有弹药补给才能进行任何火力战（18.14）。
--   15.7     超过 9 个兵力点的目标格是密集目标（炮兵兵力点不按 6 倍折算），骰点按注入的
--            密度表修正；15.7.1 侧射、双列、大方阵、步炮同格改按注入的防御查表结果。
--
-- 返回 status：
--   ok           已得出结论
--   result       查表命中（combine 与 phase.resolveAttack 的命中态）
--   no_loss      明确无损
--   blank        火力表内空白（不等同于无损，见 contracts/README.md）
--   none         明文规定不可射击（PGD、行军队列、挂车炮兵、无弹药炮兵、突击中的步兵等）
--   missing      缺少必要数据（表、行、格、射程、朝向、兵力、弹药、堆叠等），显式报缺，不当作 0
--   invalid      数据非法（类型、取值、越界、违反 15.4.1／15.5.2）
--
-- 依赖注入：make({ fire = ..., casualty = ..., morale = ..., finalize_pending = fn })
--   fire             engine/fire.lua，必需；选列、列移、骰移与查表全部委托给它
--   casualty         rules/casualty.lua，可选；只有 endPhase 的损失落实用到
--   morale           rules/morale.lua，可选；只用于把 17.1.4／17.3.1 的检定交接登记到事件对象
--   finalize_pending 可选替换：fn(phase, pool, ledger, pending) -> outcome，
--                    便于作品或上层按 17.1 之外的方式落实损失；缺省走 casualty.allocate
local function make(deps)
    assert(type(deps) == "table" and type(deps.fire) == "table"
        and type(deps.fire.resolve) == "function" and type(deps.fire.shift_dice) == "function",
        "fire module required")

    local fire = deps.fire
    local casualty = deps.casualty
    local moraleMod = deps.morale
    local finalizePending = deps.finalize_pending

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

    local function copyTable(source)
        local out = {}
        if type(source) == "table" then
            for key, value in pairs(source) do out[key] = value end
        end
        return out
    end

    -- 6.0–6.1：有序双骰 11–66 与 0 起 36 格序号（与 engine/dice.lua 同一约定）。
    local function valid_die(value)
        if not integer(value) or value < 11 or value > 66 then return false end
        local tens, ones = math.floor(value / 10), value % 10
        return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
    end

    -- 24.0：损失只由战斗单位承担；射击方只可能是步兵与炮兵（15.6.3 骑兵散兵不算火力强度）。
    local UNIT_KINDS = { infantry = true, cavalry = true, artillery = true, caisson = true }
    local FIRE_ARMS = { infantry = true, artillery = true }
    -- 行键的规范兵种顺序：15.7.1 第 4 项的同格组合表要按稳定顺序拼键，避免调用方顺序影响查表。
    local KIND_ORDER = { infantry = 1, cavalry = 2, artillery = 3, caisson = 4 }
    -- 阵型用词：横队 line、纵队 column、方阵 square、散兵 skirmish、通用 general、
    -- 行军队列 march_column（12.8.4 不可射击）。
    local FORMATIONS = {
        line = true, column = true, square = true, skirmish = true,
        general = true, march_column = true
    }
    local ARTILLERY_STATES = { deployed = true, limbered = true }
    local UNIT_STATES = { good = true, disorder = true, pgd = true }
    -- 18.7：短程（相邻或两格）、中程（3 至 5 格）、长程（6 格至最大射程）。
    local BANDS = { short = true, medium = true, long = true }
    local BAND_ORDER = { "short", "medium", "long" }
    -- 15.5.1：正面、侧翼、背面格边；射击弧由调用方按地图几何给出合法朝向列表。
    local DIRECTIONS = { front = true, flank = true, rear = true }

    -- 15.3.1：可选规则只认「首发射击」一项。显式加项，默认全关（标准流程）。
    local OPTIONAL_RULES = { first_fire = true }

    -- ---------------------------------------------------------------------------
    -- 可选规则开关（15.3.1）
    -- ---------------------------------------------------------------------------

    -- opts = { optional = { first_fire = true } }
    -- 不传、传 nil、传 {} 或 optional 为空表都等于标准流程；只有显式 true 才启用。
    -- 未知可选规则名与非法取值显式报错，不猜、不静默当作开启或关闭。
    function M.options(opts)
        local trace = { supported = { "first_fire" } }
        if opts == nil then
            return result("ok", nil, trace, { optional = {} })
        end
        if type(opts) ~= "table" then
            return result("invalid", "opts_must_be_a_table", trace)
        end
        local declared = opts.optional
        if declared == nil then
            return result("ok", nil, trace, { optional = {} })
        end
        if type(declared) ~= "table" then
            return result("invalid", "opts_optional_must_be_a_table", trace)
        end
        local optional, explicit_off = {}, {}
        for name, value in pairs(declared) do
            if not OPTIONAL_RULES[name] then
                return result("invalid", "unknown_optional_rule", trace, { optional_rule = name })
            end
            if type(value) ~= "boolean" then
                return result("invalid", "optional_rule_must_be_boolean", trace, { optional_rule = name })
            end
            if value then
                optional[name] = true
            else
                -- 显式写 false 等于没开：接受但报出，便于调用方核对配置。
                explicit_off[#explicit_off + 1] = name
            end
        end
        return result("ok", nil, trace, { optional = optional, explicit_off = explicit_off })
    end

    local function readOptions(opts)
        local parsed = M.options(opts)
        if parsed.status ~= "ok" then return parsed, nil end
        return parsed, parsed.optional
    end

    local function firstFireOn(optional)
        return type(optional) == "table" and optional.first_fire == true
    end

    -- ---------------------------------------------------------------------------
    -- 15.5.1 射程段与射击弧
    -- ---------------------------------------------------------------------------

    -- spec = { ranges = { short = 最大格数, medium = …, long = … }, distance = 3 }
    -- 逐段比对，未落在任何已声明射程段内即报缺，不当作长程、也不把射程当无限。
    function M.range(spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local trace = { ranges = spec.ranges, distance = spec.distance }
        if spec.ranges == nil then
            return result("missing", "ranges_missing", trace)
        end
        if type(spec.ranges) ~= "table" then
            return result("invalid", "ranges_must_be_a_table", trace)
        end
        if spec.distance == nil then
            return result("missing", "distance_missing", trace)
        end
        if not integer(spec.distance) or spec.distance < 1 then
            return result("invalid", "distance_must_be_a_positive_integer", trace)
        end
        trace.distance = spec.distance
        local bounds = {}
        for index, band in ipairs(BAND_ORDER) do
            local bound = spec.ranges[band]
            if bound ~= nil then
                if not integer(bound) or bound < 1 then
                    return result("invalid", "range_bound_must_be_a_positive_integer", trace, { band = band })
                end
                bounds[band] = bound
            end
        end
        if next(bounds) == nil then
            return result("missing", "ranges_have_no_band", trace)
        end
        local reached, previous
        for _, band in ipairs(BAND_ORDER) do
            local bound = bounds[band]
            if bound ~= nil then
                if previous ~= nil and bound <= previous then
                    return result("invalid", "range_bounds_must_ascend", trace, { band = band })
                end
                previous = bound
                if reached == nil and spec.distance <= bound then reached = band end
            end
        end
        if reached == nil then
            return result("missing", "distance_out_of_range", trace, { limits = bounds })
        end
        return result("ok", nil, { ranges = spec.ranges, distance = spec.distance, band = reached },
            { band = reached, limit = bounds[reached], rule = "18.7" })
    end

    -- 15.5.1：只能通过正面朝向射击。front_arc 是调用方按地图几何给出的合法目标朝向集合；
    -- 未给朝向关系时报 missing，不默认「算作正面」。
    function M.arc(spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local trace = { front_arc = spec.front_arc, direction = spec.direction }
        if spec.front_arc == nil then
            return result("missing", "front_arc_missing", trace)
        end
        if type(spec.front_arc) ~= "table" or #spec.front_arc == 0 then
            return result("invalid", "front_arc_must_be_a_non_empty_list", trace)
        end
        for index, direction in ipairs(spec.front_arc) do
            if type(direction) ~= "string" or not DIRECTIONS[direction] then
                return result("invalid", "unknown_front_arc_direction", trace, { index = index })
            end
        end
        if spec.direction == nil then
            return result("missing", "shot_direction_missing", trace)
        end
        if type(spec.direction) ~= "string" or not DIRECTIONS[spec.direction] then
            return result("invalid", "unknown_shot_direction", trace, { direction = spec.direction })
        end
        local allowed = false
        for _, direction in ipairs(spec.front_arc) do
            if direction == spec.direction then allowed = true end
        end
        if not allowed then
            return result("none", "outside_front_arc", trace, { allowed = false, rule = "15.5.1" })
        end
        return result("ok", nil, trace,
            { allowed = true, flank = spec.direction == "flank", rule = "15.5.1" })
    end

    -- ---------------------------------------------------------------------------
    -- 15.2 火力防御
    -- ---------------------------------------------------------------------------

    -- lookup = { id, version, rows = { [row_key] = {
    --     order = "printed"|"sorted"（默认 sorted，兵种顺序无关）,
    --     defense = <正整数>,                                          -- 唯一值行
    --     cells = { [地形 .. "|" .. 朝向] = { defense = <正整数> } }    -- 依赖地形／侧射的行
    -- } } }
    -- spec = { personnel = { "infantry", "artillery" }, formation = "line",
    --          terrain = "open", facing = "front", row_suffix = <可选字符串> }
    -- 15.7.1 已经针对「侧射」改判的防御（侧射视同纵队、步炮同格行）仍由调用方在行键或
    -- 地形／朝向格上声明，本模块只查表；能由冻结兵力点直接算出的第 2、3 项见 M.denseDefense。
    --
    -- row_suffix 是**通用**扩展点：调用方行键的第三段（`兵种…|阵型|后缀`），通规不解释它的
    -- 含义，只按原样拼键、原样回填 trace.row_suffix。调用方用它让「同一兵种同一阵型但在本条
    -- 下另有印刷行」的组合可寻址（例如本条把某类状态或装备状态单独列行时，由调用方在自己的
    -- 行键里声明该段，并在公开词表里给出取值）。缺省时不加该段，与既有行键完全一致。
    function M.fireDefense(lookup, spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local trace = { personnel = spec.personnel, formation = spec.formation,
            terrain = spec.terrain, row_suffix = spec.row_suffix }
        if type(lookup) ~= "table" then
            return result("missing", "fire_defense_table_missing", trace)
        end
        local personnel = spec.personnel
        if type(personnel) ~= "table" or #personnel == 0 then
            return result("missing", "target_personnel_missing", trace)
        end
        for index, kind in ipairs(personnel) do
            if type(kind) ~= "string" or not UNIT_KINDS[kind] then
                return result("invalid", "unknown_target_kind", trace, { index = index })
            end
        end
        if not nonEmpty(spec.formation) then
            return result("missing", "target_formation_missing", trace)
        end
        if not FORMATIONS[spec.formation] then
            return result("invalid", "unknown_target_formation", trace, { formation = spec.formation })
        end
        -- 12.8.4：道路纵队的射击防御按纵队算（原文「射击防御同纵队」）。防御表里没有
        -- 独立的道路纵队行，所以查表时换到纵队行，并在 trace 里留痕。
        local row_formation = spec.formation
        if row_formation == "march_column" then
            row_formation = "column"
            trace.defense_formation = row_formation
            trace.formation_rule = "12.8.4"
        end
        if not nonEmpty(spec.terrain) then
            return result("missing", "target_terrain_missing", trace)
        end
        if spec.facing ~= nil and (type(spec.facing) ~= "string" or not DIRECTIONS[spec.facing]) then
            return result("invalid", "unknown_target_facing", trace, { facing = spec.facing })
        end
        if spec.row_suffix ~= nil and not nonEmpty(spec.row_suffix) then
            return result("invalid", "row_suffix_must_be_a_non_empty_string", trace,
                { row_suffix = spec.row_suffix })
        end
        -- 行键第三段只在调用方显式给出时才拼上；`兵种…|阵型` 的既有形状不变。
        local suffix = ""
        if spec.row_suffix ~= nil then suffix = "|" .. spec.row_suffix end

        local kinds, seen = {}, {}
        for _, kind in ipairs(personnel) do
            if not seen[kind] then
                seen[kind] = true
                kinds[#kinds + 1] = kind
            end
        end
        -- 行键 = 兵种列表 + 阵型。单兵种时两种顺序一致；多兵种（15.7.1 第 4 项步炮同格）
        -- 先按调用方给出的顺序查，再退回通规的规范顺序，避免调用方顺序改变结果。
        local printed_key = table.concat(kinds, "+") .. "|" .. row_formation .. suffix
        local canonical_kinds = {}
        for _, kind in ipairs({ "infantry", "cavalry", "artillery", "caisson" }) do
            if seen[kind] then canonical_kinds[#canonical_kinds + 1] = kind end
        end
        local canonical_key = table.concat(canonical_kinds, "+") .. "|" .. row_formation .. suffix
        trace.printed_row_key = printed_key
        trace.canonical_row_key = canonical_key

        local rows = lookup.rows
        if type(rows) ~= "table" then
            return result("missing", "fire_defense_rows_missing", trace)
        end
        local key, row = printed_key, rows[printed_key]
        if row == nil and canonical_key ~= printed_key then
            key, row = canonical_key, rows[canonical_key]
        end
        trace.row_key = key
        if row == nil then
            return result("missing", "fire_defense_row_missing", trace)
        end
        if type(row) ~= "table" then
            return result("invalid", "fire_defense_row_must_be_a_table", trace)
        end
        if row.order ~= nil and row.order ~= "sorted" and row.order ~= "printed" then
            return result("invalid", "unknown_row_order", trace, { order = row.order })
        end

        local defense, cell_key
        if row.cells ~= nil then
            if type(row.cells) ~= "table" then
                return result("invalid", "fire_defense_cells_must_be_a_table", trace)
            end
            if spec.facing == nil then
                return result("missing", "target_facing_missing", trace)
            end
            cell_key = spec.terrain .. "|" .. spec.facing
            local cell = row.cells[cell_key]
            if cell == nil then
                return result("missing", "fire_defense_cell_missing", trace, { cell_key = cell_key })
            end
            if type(cell) ~= "table" then
                return result("invalid", "fire_defense_cell_must_be_a_table", trace)
            end
            defense = cell.defense
        else
            defense = row.defense
        end
        if not integer(defense) or defense < 1 then
            return result("missing", "fire_defense_value_missing", trace, { cell_key = cell_key })
        end
        return result("ok", nil, {
            row_key = key, cell_key = cell_key, formation = spec.formation,
            row_formation = row_formation, formation_rule = trace.formation_rule,
            terrain = spec.terrain, facing = spec.facing, row_suffix = spec.row_suffix,
            table_id = lookup.id, table_version = lookup.version
        }, { defense = defense, cell_key = cell_key, row_key = key, rule = "15.2" })
    end

    -- ---------------------------------------------------------------------------
    -- 15.7.1 目标密度效果（可由冻结兵力点直接算出的第 2、3 项）
    -- ---------------------------------------------------------------------------

    -- 15.7.1.3 条文直述大方阵「其火力防御为四」，是规则常数而非某张表的格子值。
    local DENSE_SQUARE_DEFENSE = 4

    -- 15.7 的目标密度按「整格兵力点」算；15.7.1 的第 2、3 项只看整格兵力点与阵型，
    -- 不依赖地形或朝向，因此由本模块改判，不交给调用方。
    -- spec = { formation, strength }（strength 是该格全部兵力点，含 15.7 的炮兵折算规则）
    -- 第 1 项（侧射）与第 4 项（步炮同格）仍由调用方的行键／格键声明，见 M.fireDefense。
    function M.denseDefense(spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        if not nonEmpty(spec.formation) then
            return result("missing", "target_formation_missing")
        end
        if not FORMATIONS[spec.formation] then
            return result("invalid", "unknown_target_formation", nil, { formation = spec.formation })
        end
        if spec.strength == nil then
            return result("missing", "target_strength_missing")
        end
        if not integer(spec.strength) or spec.strength < 0 then
            return result("invalid", "target_strength_must_be_a_non_negative_integer")
        end
        local trace = { formation = spec.formation, strength = spec.strength }
        -- 15.7.1.3：超过 9 个兵力点的方阵，火力防御固定为 4。
        if spec.formation == "square" and spec.strength > 9 then
            return result("ok", "dense_square_defense_four", trace,
                { defense = DENSE_SQUARE_DEFENSE, row_formation = "square",
                  requires_table = false, rule = "15.7.1.3" })
        end
        -- 15.7.1.2：超过 6 个横队兵力点的格子，按纵队计算火力防御（仍查火力防御表）。
        if spec.formation == "line" and spec.strength > 6 then
            return result("ok", "dense_line_defense_as_column", trace,
                { row_formation = "column", requires_table = true, rule = "15.7.1.2" })
        end
        return result("ok", nil, trace,
            { row_formation = spec.formation, requires_table = true })
    end

    -- ---------------------------------------------------------------------------
    -- 15.7 密集目标（目标密度）
    -- ---------------------------------------------------------------------------

    -- table_data = { id, version, cells = { { lower = 10, upper = 12, modifier = 3 }, ... } }
    -- spec = { strength = 11 }
    -- 15.7：只有超过 9 个兵力点的格子才算密集目标。未命中任何区间且兵力 ≤ 9 时返回
    -- modifier = 0 并写明 density_below_dense_threshold（这是条文基线）；兵力 > 9 却
    -- 未命中区间说明密度表覆盖不全，显式报缺，不当作 0。
    function M.density(spec, table_data)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local trace = {
            table_id = type(table_data) == "table" and table_data.id or nil,
            table_version = type(table_data) == "table" and table_data.version or nil
        }
        if spec.strength == nil then
            return result("missing", "target_strength_missing", trace)
        end
        if not integer(spec.strength) or spec.strength < 0 then
            return result("invalid", "target_strength_must_be_a_non_negative_integer", trace)
        end
        trace.strength = spec.strength
        if type(table_data) ~= "table" then
            return result("missing", "density_table_missing", trace)
        end
        if type(table_data.cells) ~= "table" or #table_data.cells == 0 then
            return result("missing", "density_cells_missing", trace)
        end
        local previous_upper
        for index, cell in ipairs(table_data.cells) do
            trace.cell_index = index
            if type(cell) ~= "table" then
                return result("invalid", "density_cell_must_be_a_table", trace)
            end
            if not integer(cell.lower) or not integer(cell.upper) or cell.lower > cell.upper then
                return result("invalid", "density_cell_bounds_invalid", trace)
            end
            if not integer(cell.modifier) then
                return result("invalid", "density_cell_modifier_must_be_integer", trace)
            end
            if previous_upper ~= nil and cell.lower <= previous_upper then
                return result("invalid", "density_cells_not_ascending_or_overlap", trace)
            end
            previous_upper = cell.upper
        end
        trace.cell_index = nil
        for _, cell in ipairs(table_data.cells) do
            if spec.strength >= cell.lower and spec.strength <= cell.upper then
                return result("ok", nil, { strength = spec.strength,
                    table_id = table_data.id, table_version = table_data.version, cell = cell }, {
                    modifier = cell.modifier, dense = true, cell = cell, rule = "15.7"
                })
            end
        end
        if spec.strength <= 9 then
            return result("ok", nil, { strength = spec.strength, table_id = table_data.id },
                { modifier = 0, dense = false, reason = "density_below_dense_threshold", rule = "15.7" })
        end
        return result("missing", "density_band_missing", trace, { strength = spec.strength })
    end

    -- ---------------------------------------------------------------------------
    -- 15.3 火力值
    -- ---------------------------------------------------------------------------

    -- lookup = { id, version, rows = { [row_key] = { mode = "multiplier", multiplier = 3 }
    --                                              | { mode = "printed" } | { mode = "none" } } }
    -- spec = {
    --   kind = "infantry"|"artillery", formation = "line",
    --   row_key = 上层结构表行键（国籍／部队类型／阵型；通规不内置作品值）,
    --   firing_points = 参与射击的兵力点, strength = 该格现有兵力点,
    --   printed_fire（mode = printed 时必需）, state = "good"|"disorder"|"pgd"|nil,
    --   artillery_state, has_ammo, in_assault,
    --   first_fire_used = true 表示本剧本此前已射击过（15.3.1）,
    --   opts = { optional = { first_fire = true } }
    -- }
    -- 结果：value（火力值）、multiplier（有效火力倍数，含 15.3.1 的 +1）、points、
    --       first_fire、value_formula。未知与缺项一律返回 missing／invalid；
    --       PGD、行军队列、挂车炮兵、无弹药炮兵、非可射击兵种、突击中的步兵返回 none。
    function M.fireValue(lookup, spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local trace = {
            table_id = type(lookup) == "table" and lookup.id or nil,
            table_version = type(lookup) == "table" and lookup.version or nil,
            row_key = spec.row_key, formation = spec.formation
        }
        local parsed, optional = readOptions(spec.opts)
        if parsed.status ~= "ok" then
            return result(parsed.status, parsed.reason, trace, { optional_rule = parsed.optional_rule })
        end
        trace.optional = optional

        if not nonEmpty(spec.kind) then
            return result("missing", "firing_unit_kind_missing", trace)
        end
        if not UNIT_KINDS[spec.kind] then
            return result("invalid", "unknown_firing_unit_kind", trace, { kind = spec.kind })
        end
        if not FIRE_ARMS[spec.kind] then
            -- 15.6.3：骑兵散兵数值不是火力强度；骑兵横队／纵队不可射击。
            return result("none", "unit_has_no_fire_value", trace, { rule = "15.6.3" })
        end
        if not nonEmpty(spec.formation) then
            return result("missing", "firing_formation_missing", trace)
        end
        if not FORMATIONS[spec.formation] then
            return result("invalid", "unknown_firing_formation", trace, { formation = spec.formation })
        end
        if spec.state ~= nil and (type(spec.state) ~= "string" or not UNIT_STATES[spec.state]) then
            return result("invalid", "unknown_unit_state", trace, { state = spec.state })
        end
        trace.state = spec.state
        if spec.state == "pgd" then
            return result("none", "pgd_cannot_fire", trace, { rule = "12.12.3" })
        end
        if spec.formation == "march_column" then
            return result("none", "march_column_cannot_fire", trace, { rule = "12.8.4" })
        end
        if spec.in_assault == true then
            -- 15.5.4：突击中的步兵及其目标在射击环节不进行火力战。
            return result("none", "in_assault_does_not_fire_in_fire_phase", trace, { rule = "15.5.4" })
        end
        if spec.kind == "artillery" then
            if spec.artillery_state == nil then
                return result("missing", "artillery_state_missing", trace)
            end
            if type(spec.artillery_state) ~= "string" or not ARTILLERY_STATES[spec.artillery_state] then
                return result("invalid", "unknown_artillery_state", trace,
                    { artillery_state = spec.artillery_state })
            end
            if spec.artillery_state == "limbered" then
                return result("none", "limbered_artillery_has_no_fire_value", trace, { rule = "18.2" })
            end
            if type(spec.has_ammo) ~= "boolean" then
                return result("missing", spec.has_ammo == nil and "ammo_supply_missing"
                    or "ammo_supply_must_be_boolean", trace)
            end
            if not spec.has_ammo then
                -- 15.5.5：炮兵必须拥有弹药补给，才能进行任何类型的火力战。
                return result("none", "artillery_without_ammo_cannot_fire", trace, { rule = "15.5.5" })
            end
        end
        if spec.firing_points == nil then
            return result("missing", "firing_points_missing", trace)
        end
        if not integer(spec.firing_points) or spec.firing_points < 0 then
            return result("invalid", "firing_points_must_be_a_non_negative_integer", trace)
        end
        if spec.strength == nil then
            return result("missing", "strength_missing", trace)
        end
        if not integer(spec.strength) or spec.strength < 0 then
            return result("invalid", "strength_must_be_a_non_negative_integer", trace)
        end
        if spec.firing_points > spec.strength then
            return result("invalid", "firing_points_above_strength", trace)
        end
        if spec.first_fire_used ~= nil and type(spec.first_fire_used) ~= "boolean" then
            return result("invalid", "first_fire_used_must_be_boolean", trace)
        end
        if type(lookup) ~= "table" then
            return result("missing", "fire_value_table_missing", trace)
        end
        if not nonEmpty(spec.row_key) then
            return result("missing", "fire_value_row_key_missing", trace)
        end
        local rows = lookup.rows
        if type(rows) ~= "table" then
            return result("missing", "fire_value_rows_missing", trace)
        end
        local row = rows[spec.row_key]
        if row == nil then
            return result("missing", "fire_value_row_missing", trace, { row_key = spec.row_key })
        end
        if type(row) ~= "table" then
            return result("invalid", "fire_value_row_must_be_a_table", trace)
        end
        trace.row_mode = row.mode

        if spec.firing_points == 0 then
            -- 明文结果：本格没有可参与射击的兵力点，不推断火力值。
            return result("none", "no_firing_points_left", trace, { rule = "15.3" })
        end

        if row.mode == "none" then
            -- 明文的不可射击行，不是缺表。
            return result("none", "table_row_has_no_fire_value", trace)
        elseif row.mode == "printed" then
            if spec.printed_fire == nil then
                return result("missing", "printed_fire_missing", trace)
            end
            if type(spec.printed_fire) ~= "number" or spec.printed_fire < 0 then
                return result("invalid", "printed_fire_must_be_a_non_negative_number", trace)
            end
            local value = spec.printed_fire
            local formula = "printed"
            if spec.state == "disorder" then
                -- 15.3：火力修正是累积的，混乱 ×1/2 叠加在印刷值上。
                value = spec.printed_fire / 2
                formula = "printed_half_disorder"
            end
            return result("ok", nil, {
                multiplier = nil, points = spec.firing_points, value_formula = formula,
                row_key = spec.row_key, formation = spec.formation,
                value = value, first_fire = false, rule = "15.3"
            }, { value = value, multiplier = nil, points = spec.firing_points,
                value_formula = formula, first_fire = false, rule = "15.3" })
        elseif row.mode == "multiplier" then
            local multiplier = row.multiplier
            if not integer(multiplier) or multiplier < 1 then
                return result("missing", "fire_multiplier_missing", trace)
            end
            local points = spec.firing_points
            local formula = "multiplier_times_points"
            local first_fire = false
            if firstFireOn(optional)
                and spec.kind == "infantry" and spec.formation == "line"
                and spec.first_fire_used ~= true then
                -- 15.3.1：可选首发射击，火力倍数 +1。
                multiplier = multiplier + 1
                first_fire = true
                formula = "multiplier_plus_first_fire_times_points"
            end
            local value = multiplier * points
            if spec.state == "disorder" then
                -- 15.3：混乱 ×1/2（可与其他火力修正累积）。
                value = value / 2
                formula = formula .. "_half_disorder"
            end
            return result("ok", nil, {
                multiplier = multiplier, points = points, value_formula = formula,
                row_key = spec.row_key, formation = spec.formation, optional = optional,
                value = value, first_fire = first_fire, rule = first_fire and "15.3.1" or "15.3"
            }, { value = value, multiplier = multiplier, points = points, value_formula = formula,
                first_fire = first_fire, rule = first_fire and "15.3.1" or "15.3" })
        end
        return result("invalid", "unknown_fire_value_row_mode", trace, { mode = row.mode })
    end

    -- ---------------------------------------------------------------------------
    -- 15.4 与 engine/fire.lua 的接口衔接（选列、列移、骰移与查表不在本模块重写）
    -- ---------------------------------------------------------------------------

    -- 15.4.3：最低 1:3，最高 10:1。用同一套 columns 精确比较，不使用浮点近似。
    local function ratio_at_least(firepower, defense, column)
        return firepower * column.denominator >= defense * column.numerator
    end

    -- 15.4.3：不得低于 1:3，高于 10:1 按 10:1 处理。选到哪一列完全由 engine/fire.lua
    -- 决定（它取不高于真实比率的最高列）。按 15.4.3，注入表的最高列就是 10:1 上限列，
    -- 因此超出 10:1 的攻击自然落在最高列上；本模块不重算一份上限逻辑，只在 trace 里
    -- 报出使用的上下限列与「真实比率已超过最高列、按最高列处理」的标记。
    local function ratio_capped(firepower, defense, columns)
        local top = columns[#columns]
        if top == nil then return false end
        return firepower * top.denominator > defense * top.numerator
    end

    -- spec = {
    --   firepower（合并后的总火力值，15.4.2）, defense（目标格火力防御，见 M.fireDefense）,
    --   table（注入的火力表，同 engine/fire.lua）, dice（原始有序双骰 11–66）,
    --   roll_modifier（骰点修正，含 15.7 密度）, column_shift（列移）
    -- }
    -- 选列、列移、骰移与查表全部交给 fire.resolve；本模块只做 15.4.3 的比率范围检查、
    -- 修正骰点与结果状态转述（result／no_loss／blank／missing）。
    function M.combine(spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local trace = {
            table_id = type(spec.table) == "table" and spec.table.id or nil,
            table_version = type(spec.table) == "table" and spec.table.version or nil
        }
        if spec.firepower == nil then
            return result("missing", "firepower_missing", trace)
        end
        if type(spec.firepower) ~= "number" or spec.firepower <= 0 then
            return result("invalid", "firepower_must_be_positive", trace)
        end
        if spec.defense == nil then
            return result("missing", "defense_missing", trace)
        end
        if not integer(spec.defense) or spec.defense < 1 then
            return result("invalid", "defense_must_be_a_positive_integer", trace)
        end
        if spec.dice == nil then
            return result("missing", "dice_missing", trace)
        end
        if not valid_die(spec.dice) then
            return result("invalid", "dice_must_be_an_ordered_2d6_value", trace)
        end
        local roll_modifier = spec.roll_modifier or 0
        local column_shift = spec.column_shift or 0
        if not integer(roll_modifier) or not integer(column_shift) then
            return result("invalid", "shifts_must_be_integers", trace)
        end
        local table_data = spec.table
        if type(table_data) ~= "table" then
            trace.firepower = spec.firepower
            trace.defense = spec.defense
            trace.dice = spec.dice
            trace.roll_modifier = roll_modifier
            return result("missing", "table_missing", trace)
        end
        if type(table_data.columns) ~= "table" or #table_data.columns == 0 then
            return result("missing", "table_has_no_columns", trace)
        end

        -- 15.4.3：真实比率低于表上最低列时报缺；高于最高列（10:1）时只做标记，
        -- 列的选择与 15.4.1 的越界处理仍由 engine/fire.lua 负责。
        if not ratio_at_least(spec.firepower, spec.defense, table_data.columns[1]) then
            trace.firepower = spec.firepower
            trace.defense = spec.defense
            return result("missing", "ratio_below_minimum_column", trace,
                { rule = "15.4.3", minimum_column = table_data.columns[1].id })
        end
        local ratio_limits = {
            minimum_column = table_data.columns[1].id,
            maximum_column = table_data.columns[#table_data.columns].id,
            capped_to_10_to_1 = ratio_capped(spec.firepower, spec.defense, table_data.columns)
        }

        local modified_dice, dice_index = fire.shift_dice(spec.dice, roll_modifier)
        trace.raw_dice = spec.dice
        trace.roll_modifier = roll_modifier
        trace.modified_dice = modified_dice
        trace.dice_index = dice_index
        if not modified_dice then
            return result("missing", "dice_shift_out_of_range", trace, { rule = "15.4" })
        end

        local resolved = fire.resolve({
            firepower = spec.firepower,
            defense = spec.defense,
            column_shift = column_shift,
            dice = spec.dice,
            dice_shift = roll_modifier,
            table = table_data
        })
        local merged = copyTable(trace)
        for key, value in pairs(resolved.trace or {}) do
            if merged[key] == nil then merged[key] = value end
        end
        -- 本模块自己的 15.4.3 结论优先于查表模块的 trace（两者都可能写同名键）。
        merged.ratio_limits = ratio_limits
        local fields = {
            status_detail = resolved.status,
            fire = resolved,
            ratio_limits = ratio_limits,
            result_code = resolved.result_code,
            effects = resolved.effects,
            cell = resolved.cell
        }
        if resolved.status == "missing" then
            -- 缺表、缺行、缺格、列移越界的理由原样带回，不推断为零伤亡。
            return result("missing", resolved.reason, merged, fields)
        end
        if resolved.status == "invalid" then
            return result("invalid", resolved.reason, merged, fields)
        end
        return result(resolved.status, nil, merged, fields)
    end

    -- ---------------------------------------------------------------------------
    -- 15.5 同时射击快照
    -- ---------------------------------------------------------------------------

    -- 快照把射击环节开始时各射击单位的兵力、阵型、朝向、状态、弹药、射击弧与
    -- 「本剧本是否已射击」一次性冻结，目标格同时冻结兵力点、兵力构成、阵型、地形与朝向。
    -- 之后本环节内对单位的任何损失、强制变阵、混乱或溃退都不改变本次同时射击的计算。
    -- snapshot.spec = {
    --   phase_id（必填）, shooters = { { id|unit, side, hex, kind, formation, facing,
    --     arc = {"front", ...}, direction, strength, printed_fire, state, artillery_state,
    --     has_ammo, fire_row | row_key, in_assault, first_fire_used } },
    --   targets = { { hex, personnel = {..}|kind, formation, terrain, facing, strength,
    --     stack, allow_repeat } },
    --   opts = { optional = { ... } }（可选规则取值随快照一起冻结）,
    --   inject = { fire_table, fire_value, fire_defense, density, strength_ledger }
    -- }
    function M.snapshot(spec)
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        if not nonEmpty(spec.phase_id) then
            return result("missing", "phase_id_missing")
        end
        local parsed, optional = readOptions(spec.opts)
        if parsed.status ~= "ok" then
            return result(parsed.status, parsed.reason)
        end

        local shooters, shooters_by_hex, skipped = {}, {}, {}
        local given = spec.shooters
        if given ~= nil and type(given) ~= "table" then
            return result("invalid", "shooters_must_be_a_table", { phase_id = spec.phase_id })
        end
        local count = given and #given or 0
        for index = 1, count do
            local unit = given[index]
            local trace = { phase_id = spec.phase_id, unit_index = index }
            if type(unit) ~= "table" then
                return result("invalid", "shooter_must_be_a_table", trace)
            end
            local id = unit.id or unit.unit
            trace.unit = id
            if not nonEmpty(id) then
                return result("missing", "shooter_id_missing", trace)
            end
            if not nonEmpty(unit.side) then
                return result("missing", "shooter_side_missing", trace)
            end
            if not nonEmpty(unit.hex) then
                return result("missing", "shooter_hex_missing", trace)
            end
            if not nonEmpty(unit.kind) then
                return result("missing", "shooter_kind_missing", trace)
            end
            if not UNIT_KINDS[unit.kind] then
                return result("invalid", "unknown_unit_kind", trace, { kind = unit.kind })
            end
            if not nonEmpty(unit.formation) then
                return result("missing", "shooter_formation_missing", trace)
            end
            if not FORMATIONS[unit.formation] then
                return result("invalid", "unknown_formation", trace, { formation = unit.formation })
            end
            if unit.strength == nil then
                return result("missing", "shooter_strength_missing", trace)
            end
            if not integer(unit.strength) or unit.strength < 0 then
                return result("invalid", "shooter_strength_must_be_a_non_negative_integer", trace)
            end
            if unit.first_fire_used ~= nil and type(unit.first_fire_used) ~= "boolean" then
                return result("invalid", "first_fire_used_must_be_boolean", trace)
            end
            if unit.strength == 0 then
                -- 17.3.5：兵力为 0 的单位被消灭，不进入快照；不是缺数据。
                skipped[#skipped + 1] = { id = id, reason = "destroyed_has_no_strength" }
            else
                if unit.facing == nil then
                    return result("missing", "shooter_facing_missing", trace)
                end
                if type(unit.facing) ~= "string" or not DIRECTIONS[unit.facing] then
                    return result("invalid", "unknown_shooter_facing", trace, { facing = unit.facing })
                end
                if unit.direction ~= nil
                    and (type(unit.direction) ~= "string" or not DIRECTIONS[unit.direction]) then
                    return result("invalid", "unknown_shot_direction", trace, { direction = unit.direction })
                end
                if unit.state ~= nil and (type(unit.state) ~= "string" or not UNIT_STATES[unit.state]) then
                    return result("invalid", "unknown_unit_state", trace, { state = unit.state })
                end
                if unit.kind == "artillery" then
                    if unit.artillery_state == nil then
                        return result("missing", "artillery_state_missing", trace)
                    end
                    if type(unit.artillery_state) ~= "string"
                        or not ARTILLERY_STATES[unit.artillery_state] then
                        return result("invalid", "unknown_artillery_state", trace,
                            { artillery_state = unit.artillery_state })
                    end
                    if unit.artillery_state == "deployed" and type(unit.has_ammo) ~= "boolean" then
                        return result("missing", unit.has_ammo == nil and "ammo_supply_missing"
                            or "ammo_supply_must_be_boolean", trace)
                    end
                end
                local frozen = {
                    id = id, side = unit.side, hex = unit.hex, kind = unit.kind,
                    formation = unit.formation, facing = unit.facing,
                    arc = unit.arc, direction = unit.direction,
                    strength = unit.strength, firing_points = unit.firing_points,
                    printed_fire = unit.printed_fire,
                    state = unit.state, artillery_state = unit.artillery_state,
                    has_ammo = unit.has_ammo, skirmish = unit.skirmish,
                    fire_row = unit.fire_row or unit.row_key,
                    in_assault = unit.in_assault,
                    -- 15.3.1 的「本剧本此前是否射击过」只读取一次；本环节内的记录不回改快照。
                    first_fire_used = unit.first_fire_used == true,
                    fired_hexes = {}, fired_targets = {}
                }
                shooters[#shooters + 1] = frozen
                local key = unit.side .. "@" .. unit.hex
                shooters_by_hex[key] = shooters_by_hex[key] or {}
                shooters_by_hex[key][#shooters_by_hex[key] + 1] = frozen
            end
        end

        local targets, targets_by_hex = {}, {}
        local target_given = spec.targets
        if target_given ~= nil and type(target_given) ~= "table" then
            return result("invalid", "targets_must_be_a_table", { phase_id = spec.phase_id })
        end
        local target_count = target_given and #target_given or 0
        for index = 1, target_count do
            local target = target_given[index]
            local trace = { phase_id = spec.phase_id, target_index = index }
            if type(target) ~= "table" then
                return result("invalid", "target_must_be_a_table", trace)
            end
            if not nonEmpty(target.hex) then
                return result("missing", "target_hex_missing", trace)
            end
            local personnel = target.personnel or (nonEmpty(target.kind) and { target.kind } or nil)
            if type(personnel) ~= "table" or #personnel == 0 then
                return result("missing", "target_personnel_missing", trace)
            end
            for _, kind in ipairs(personnel) do
                if type(kind) ~= "string" or not UNIT_KINDS[kind] then
                    return result("invalid", "unknown_target_kind", trace, { kind = kind })
                end
            end
            if not nonEmpty(target.formation) then
                return result("missing", "target_formation_missing", trace)
            end
            if not FORMATIONS[target.formation] then
                return result("invalid", "unknown_target_formation", trace,
                    { formation = target.formation })
            end
            if not nonEmpty(target.terrain) then
                return result("missing", "target_terrain_missing", trace)
            end
            if target.strength == nil then
                return result("missing", "target_strength_missing", trace)
            end
            if not integer(target.strength) or target.strength < 0 then
                return result("invalid", "target_strength_must_be_a_non_negative_integer", trace)
            end
            if target.facing ~= nil
                and (type(target.facing) ~= "string" or not DIRECTIONS[target.facing]) then
                return result("invalid", "unknown_target_facing", trace, { facing = target.facing })
            end
            if target.stack ~= nil and type(target.stack) ~= "table" then
                return result("invalid", "target_stack_must_be_a_table", trace)
            end
            if target.allow_repeat ~= nil and type(target.allow_repeat) ~= "boolean" then
                return result("invalid", "target_allow_repeat_must_be_boolean", trace)
            end
            if target.unit_id ~= nil and not nonEmpty(target.unit_id) then
                return result("invalid", "target_unit_id_must_be_a_string", trace)
            end
            local frozen = {
                hex = target.hex, personnel = personnel, formation = target.formation,
                terrain = target.terrain, facing = target.facing, strength = target.strength,
                stack = target.stack, kind = personnel[1],
                -- 15.5.3 的「同一单位」按目标单位身份判定；上层给不出单位身份时退回按目标格判定。
                unit_id = target.unit_id,
                allow_repeat = target.allow_repeat == true,
                attacks = {}
            }
            targets[#targets + 1] = frozen
            local existing = targets_by_hex[target.hex]
            if existing == nil then
                targets_by_hex[target.hex] = frozen
            else
                -- 同一格重复登记：合并兵力点，便于 15.7 按整格算密度。
                existing.strength = existing.strength + target.strength
            end
        end

        return result("ok", nil, {
            phase_id = spec.phase_id, optional = optional,
            shooters = shooters, targets = targets, skipped = skipped
        }, {
            phase_id = spec.phase_id,
            optional = optional,
            shooters = shooters,
            targets = targets,
            shooters_by_hex = shooters_by_hex,
            targets_by_hex = targets_by_hex,
            skipped_shooters = skipped,
            inject = spec.inject or {}
        })
    end

    -- ---------------------------------------------------------------------------
    -- 阶段对象
    -- ---------------------------------------------------------------------------

    local PHASE_FIELDS = { parse = true, phase_id = true, shooters = true, targets = true,
        opts = true, inject = true }

    function M.create(spec)
        local input = spec
        if input == nil then input = {} end
        if type(input) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        for key in pairs(input) do
            if not PHASE_FIELDS[key] then
                return result("invalid", "unknown_phase_field", nil, { field = key })
            end
        end
        local frozen = M.snapshot(input)
        if frozen.status ~= "ok" then
            return frozen
        end
        local phase = {
            phase_id = frozen.phase_id,
            optional = frozen.optional,
            shooters = frozen.shooters,
            targets = frozen.targets,
            shooters_by_hex = frozen.shooters_by_hex,
            targets_by_hex = frozen.targets_by_hex,
            skipped_shooters = frozen.skipped_shooters,
            inject = frozen.inject,
            queue = {
                phase_id = frozen.phase_id,
                optional = frozen.optional,
                pending = {},
                attacks = {},
                skipped = {},
                shot_units = {},
                -- 15.5.3：按「射击单位」记录已攻击过的目标单位／目标格。
                unit_targets = {},
                hex_attacks = {},
                applied = {},
                missing = {},
                losses_total = 0,
                losses_queued = 0,
                finalized = false,
                strength_ledger = {}
            }
        }
        return result("ok", nil, { phase_id = phase.phase_id, optional = phase.optional }, {
            phase = phase,
            phase_id = phase.phase_id,
            optional = phase.optional,
            frozen = true,
            skipped_shooters = frozen.skipped_shooters
        })
    end

    local function hexAttacked(phase, hex)
        return phase.queue.hex_attacks[hex] ~= nil
    end

    -- 15.4.1／15.5.2／15.5.3 的射击次数规则；只在攻击确实成立时提交记录，
    -- 否则失败的尝试会污染后续同格攻击。
    local function commitFire(phase, target, used)
        local pool = phase.queue
        -- 15.5.3 的目标身份：上层给了目标单位身份就按单位判，否则退回按目标格判。
        local target_key = target.unit_id or target.hex
        if #target.attacks > 0 and not target.allow_repeat then
            return { status = "invalid", reason = "target_hex_already_attacked", rule = "15.4.1" }
        end
        for _, frozen in ipairs(used) do
            -- 15.5.2：每个射击格每环节一次火力攻击。这是对「格」的限制，
            -- allow_repeat 也不放开，否则同一格会重复开火。
            if frozen.fired_hexes[frozen.hex] then
                return { status = "invalid", reason = "shooting_hex_already_fired",
                    rule = "15.5.2", unit = frozen.id, hex = frozen.hex }
            end
        end
        -- 15.5.3 恒常生效：allow_repeat 只放开 15.4.1 的「同一目标格第二次攻击」，
        -- 不放开「同一射击单位对同一目标单位打两次」。
        for _, frozen in ipairs(used) do
            local seen = pool.unit_targets[frozen.id]
            if seen ~= nil and seen[target_key] then
                return { status = "invalid", reason = "unit_already_fired_at_this_target",
                    rule = "15.5.3", unit = frozen.id, target = target_key }
            end
        end
        for _, frozen in ipairs(used) do
            frozen.fired_hexes[frozen.hex] = true
            frozen.fired_targets[target_key] = true
            pool.unit_targets[frozen.id] = pool.unit_targets[frozen.id] or {}
            pool.unit_targets[frozen.id][target_key] = true
            pool.shot_units[frozen.id] = pool.shot_units[frozen.id] or {}
            pool.shot_units[frozen.id][target.hex] = true
        end
        pool.hex_attacks[target.hex] = pool.hex_attacks[target.hex] or {}
        pool.hex_attacks[target.hex][#pool.hex_attacks[target.hex] + 1] =
            { hex = used[1] and used[1].hex, shooters = used }
        return { status = "ok" }
    end

    -- spec = {
    --   shooter_hex, shooter_side, shooter_unit（同格多单位时用于指定）, target_hex, dice,
    --   column_shift, dice_shift（额外骰点修正）, rule, event_id,
    --   target_kind / target_band / target_state（17.1 分配与士气交接）,
    --   target_stack（本次意外受击的堆叠；缺省用快照冻结的堆叠）, attack = { kind, band }
    -- }
    -- 一律用快照的冻结值计算（兵力、阵型、朝向、防御、密度）；同一目标格的攻击合并
    -- 该格所有有资格的射击者（15.4.2）。命中只登记为待落实，不立即扣损（15.5）。
    function M.resolveAttack(phase, spec)
        if type(phase) ~= "table" or type(phase.shooters_by_hex) ~= "table"
            or type(phase.queue) ~= "table" then
            return result("invalid", "snapshot_required")
        end
        if type(spec) ~= "table" then
            return result("invalid", "input_must_be_a_table")
        end
        local phase_id = phase.phase_id
        if not nonEmpty(spec.shooter_hex) then
            return result("missing", "shooter_hex_missing", { phase_id = phase_id })
        end
        if not nonEmpty(spec.shooter_side) then
            return result("missing", "shooter_side_missing", { phase_id = phase_id })
        end
        if not nonEmpty(spec.target_hex) then
            return result("missing", "target_hex_missing", { phase_id = phase_id })
        end
        local target = phase.targets_by_hex[spec.target_hex]
        if target == nil then
            return result("missing", "target_hex_not_in_snapshot",
                { phase_id = phase_id, target_hex = spec.target_hex })
        end
        if spec.dice == nil then
            return result("missing", "dice_missing", { phase_id = phase_id })
        end
        if not valid_die(spec.dice) then
            return result("invalid", "dice_must_be_an_ordered_2d6_value", { phase_id = phase_id })
        end
        local explicit_shift = spec.column_shift or 0
        if not integer(explicit_shift) then
            return result("invalid", "column_shift_must_be_integer", { phase_id = phase_id })
        end
        local extra_roll = spec.dice_shift or 0
        if not integer(extra_roll) then
            return result("invalid", "dice_shift_must_be_integer", { phase_id = phase_id })
        end

        local hex_key = spec.shooter_side .. "@" .. spec.shooter_hex
        local registry = phase.shooters_by_hex[hex_key]
        if registry == nil then
            return result("missing", "shooter_hex_not_in_snapshot",
                { phase_id = phase_id, hex = spec.shooter_hex, side = spec.shooter_side })
        end
        -- 15.4.2: a caller may explicitly supply multiple firing hexes for
        -- one combined attack. Only ordinary infantry sources here; title
        -- adapters must check adjacency/LOS and geometry before calling.
        local multi=spec.shooter_sources
        -- 16.1.1 / 12.6.5: a reviewed assault may combine a complete
        -- line hex (at most four firing points apportioned to real counters)
        -- with other infantry hexes. Default 15.4.2 behaviour is unchanged.
        local lineCombined=spec.assault_line_sources==true
        if spec.assault_line_sources~=nil and type(spec.assault_line_sources)~="boolean" then
            return result("invalid","assault_line_sources_must_be_boolean")
        end
        if lineCombined and (multi==nil or spec.rule~="16.1.1" or spec.target_band~="short") then
            return result("invalid","assault_line_sources_require_assault_context")
        end
        if multi~=nil then
            if type(multi)~="table" or #multi<2 or spec.shooter_unit~=nil or type(multi[1])~="table"
                or multi[1].hex~=spec.shooter_hex then return result("invalid","combined_shooter_sources_required") end
            local selected,seenHex,seenUnit,byHex={},{},{},{}
            for key in pairs(multi) do if type(key)~="number" or key%1~=0 or key<1 or key>#multi then
                return result("invalid","combined_shooter_sources_must_be_list")
            end end
            for _,entry in ipairs(multi) do
                if type(entry)~="table" or not nonEmpty(entry.hex) or not nonEmpty(entry.unit)
                    or (seenHex[entry.hex] and not lineCombined) or seenUnit[entry.unit] then return result("invalid","combined_source_duplicate_or_invalid") end
                local at=phase.shooters_by_hex[spec.shooter_side.."@"..entry.hex]
                local found
                for _,frozen in ipairs(at or {}) do if frozen.id==entry.unit then found=frozen end end
                -- 15.4.2：多射击格的合并攻击由调用方（专规／TTS）先核资格；核心只认快照里
                -- 存在的射击者。炮兵同样可以作为来源，用于 18.5 第 1–3 项的跨格合射。
                if not found or (found.kind ~= "infantry" and found.kind ~= "artillery") then
                    return result("missing", "combined_source_not_in_snapshot",
                        { phase_id = phase_id, unit = entry.unit, hex = entry.hex })
                end
                if lineCombined and found.kind~="infantry" then return result("invalid","assault_line_sources_require_infantry") end
                selected[#selected+1]=found;seenUnit[entry.unit]=true;seenHex[entry.hex]=true
                byHex[entry.hex]=byHex[entry.hex] or {};byHex[entry.hex][#byHex[entry.hex]+1]=found
            end
            if lineCombined then
                local distinct,repeated=0,false
                for hex,stack in pairs(byHex) do
                    distinct=distinct+1
                    if #stack>1 then
                        repeated=true
                        local total=0
                        for _,unit in ipairs(stack) do
                            local points=unit.firing_points
                            if unit.formation~="line" or type(points)~="number" or points<=0 or type(unit.strength)~="number" or points>unit.strength then
                                return result("invalid","assault_line_sources_require_valid_line_points")
                            end
                            total=total+points
                        end
                        if total>4 then return result("invalid","assault_line_hex_firing_points_exceeded") end
                        for _,unit in ipairs(phase.shooters_by_hex[spec.shooter_side.."@"..hex]) do
                            if not seenUnit[unit.id] and (unit.firing_points or unit.strength or 0)>0 then
                                return result("invalid","assault_line_source_omitted")
                            end
                        end
                    end
                end
                if distinct<2 or not repeated then return result("invalid","assault_line_sources_require_mixed_hexes") end
            end
            registry=selected
        end

        local used, values, none_fire, missing_fire = {}, {}, {}, {}
        local total = 0
        local matched_shooter = false
        for _, frozen in ipairs(registry) do
            if spec.shooter_unit == nil or frozen.id == spec.shooter_unit then
                matched_shooter = true
                do
                    local arc_check = M.arc({ front_arc = frozen.arc, direction = frozen.direction })
                    if arc_check.status == "missing" or arc_check.status == "invalid" then
                        return result(arc_check.status, arc_check.reason,
                            { phase_id = phase_id, unit = frozen.id })
                    end
                    if arc_check.status == "none" then
                        none_fire[#none_fire + 1] = { unit = frozen.id,
                            reason = "outside_front_arc", rule = "15.5.1" }
                    else
                        local lookup = phase.inject and phase.inject.fire_value or nil
                        local value = M.fireValue(lookup, {
                            kind = frozen.kind, formation = frozen.formation,
                            row_key = frozen.fire_row,
                            firing_points = frozen.firing_points or frozen.strength,
                            strength = frozen.strength, printed_fire = frozen.printed_fire,
                            state = frozen.state, artillery_state = frozen.artillery_state,
                            has_ammo = frozen.has_ammo, in_assault = frozen.in_assault,
                            first_fire_used = frozen.first_fire_used == true,
                            opts = { optional = phase.optional }
                        })
                        if value.status == "ok" then
                            total = total + value.value
                            values[#values + 1] = {
                                unit = frozen.id, kind = frozen.kind, formation = frozen.formation,
                                firing_points = value.points, value = value.value,
                                multiplier = value.multiplier, first_fire = value.first_fire,
                                rule = value.rule
                            }
                            used[#used + 1] = frozen
                        elseif value.status == "none" then
                            none_fire[#none_fire + 1] = { unit = frozen.id,
                                reason = value.reason, rule = value.rule }
                        elseif value.status == "missing"
                            and (value.reason == "fire_value_table_missing"
                                or value.reason == "fire_value_rows_missing"
                                or value.reason == "fire_value_row_key_missing") then
                            -- 缺少整套火力值表：显式报缺，整次攻击不继续。
                            return result("missing", value.reason,
                                { phase_id = phase_id, unit = frozen.id })
                        elseif value.status == "missing" then
                            missing_fire[#missing_fire + 1] = { unit = frozen.id,
                                reason = value.reason }
                        else
                            return result(value.status, value.reason,
                                { phase_id = phase_id, unit = frozen.id })
                        end
                    end
                end
            end
        end

        if spec.shooter_unit ~= nil and not matched_shooter then
            -- 指定的射击者不在该格：报缺，不悄悄改打别处或改由同格其他单位射击。
            return result("missing", "shooter_not_in_snapshot_hex",
                { phase_id = phase_id, unit = spec.shooter_unit, hex = spec.shooter_hex })
        end

        if multi and #used~=#registry then
            return result("missing","combined_sources_ineligible",{phase_id=phase_id},{none_fire=none_fire,missing_fire=missing_fire})
        end
        if #used == 0 then
            return result("none", "no_eligible_shooters", {
                phase_id = phase_id, target_hex = target.hex
            }, { none_fire = none_fire, missing_fire = missing_fire,
                rule = missing_fire[1] and "T21" or nil })
        end

        -- 15.7.1 第 2、3 项：整格兵力点超过阈值时由本模块改判（>6 横队按纵队、>9 方阵火防为 4）。
        local dense = M.denseDefense({ formation = target.formation, strength = target.strength })
        if dense.status ~= "ok" then
            return result(dense.status, dense.reason,
                { phase_id = phase_id, target_hex = target.hex },
                { dense_detail = dense })
        end
        -- 15.2：用快照冻结的目标类型、阵型、地形与朝向查防御，不用本环节中途变更后的值。
        local defense_check
        if dense.requires_table == false then
            -- 15.7.1.3 直接给出数值，不需要火力防御表；缺表时不因此报缺。
            defense_check = result("ok", dense.reason, {
                formation = dense.row_formation, rule = dense.rule
            }, { defense = dense.defense, rule = dense.rule,
                 dense_rule = dense.reason, table_used = false })
        else
            defense_check = M.fireDefense(phase.inject and phase.inject.fire_defense or nil, {
                personnel = target.personnel, formation = dense.row_formation,
                terrain = target.terrain, facing = target.facing
            })
            if defense_check.status == "ok" and dense.rule ~= nil then
                defense_check.rule = dense.rule
            end
        end
        if defense_check.status ~= "ok" then
            return result(defense_check.status, defense_check.reason,
                { phase_id = phase_id, target_hex = target.hex },
                { defense_detail = defense_check, dense_detail = dense })
        end
        defense_check.dense_rule = dense.reason
        defense_check.defense_was_reclassified = (dense.rule ~= nil)

        -- 15.7：密度按冻结的整格兵力点算，炮兵不按 6 倍折算。
        local density_check = M.density({ strength = target.strength },
            phase.inject and phase.inject.density or nil)
        if density_check.status ~= "ok" then
            return result(density_check.status, density_check.reason,
                { phase_id = phase_id, target_strength = target.strength })
        end

        local roll_modifier = density_check.modifier + extra_roll
        local resolved = M.combine({
            firepower = total,
            defense = defense_check.defense,
            dice = spec.dice,
            roll_modifier = roll_modifier,
            column_shift = explicit_shift,
            table = phase.inject and phase.inject.fire_table or nil
        })
        if resolved.status ~= "result" and resolved.status ~= "no_loss"
            and resolved.status ~= "blank" then
            return result(resolved.status, resolved.reason, {
                phase_id = phase_id, target_hex = target.hex, firepower = total,
                defense = defense_check.defense, dice = spec.dice,
                roll_modifier = roll_modifier
            }, { detail = resolved })
        end

        local committed = commitFire(phase, target, used)
        if committed.status ~= "ok" then
            return result(committed.status, committed.reason, {
                phase_id = phase_id, target_hex = target.hex,
                unit = committed.unit, hex = committed.hex
            }, { rule = committed.rule })
        end

        local record = {
            phase_id = phase_id,
            target_hex = target.hex,
            shooter_hex = spec.shooter_hex,
            shooter_side = spec.shooter_side,
            dice = spec.dice,
            firepower = total,
            defense = defense_check.defense,
            density_modifier = density_check.modifier,
            roll_modifier = roll_modifier,
            column_shift = explicit_shift,
            result_code = resolved.result_code,
            status_detail = resolved.status,
            rule = spec.rule,
            event_id = spec.event_id,
            target_kind = spec.target_kind,
            target_band = spec.target_band,
            target_state = spec.target_state,
            shooters = values
        }

        local pending, shifts
        if resolved.status == "result" then
            local effects = resolved.effects
            if type(effects) ~= "table" then
                return result("missing", "effects_missing",
                    { phase_id = phase_id, result_code = resolved.result_code })
            end
            if effects.losses == nil then
                return result("missing", "effects_losses_missing",
                    { phase_id = phase_id, result_code = resolved.result_code })
            end
            if not integer(effects.losses) or effects.losses < 0 then
                return result("invalid", "effects_losses_must_be_a_non_negative_integer",
                    { phase_id = phase_id, result_code = resolved.result_code })
            end
            shifts = {}
            if nonEmpty(effects.order) then shifts.order = effects.order end
            if nonEmpty(effects.facing) then shifts.facing = effects.facing end
            if nonEmpty(effects.formation) then shifts.formation = effects.formation end
            if nonEmpty(effects.state) then shifts.state = effects.state end
            if effects.losses > 0 then
                pending = {
                    phase_id = phase_id, rule = "15.5",
                    target_hex = target.hex,
                    losses = effects.losses,
                    result_code = resolved.result_code,
                    attack = spec.attack
                        or (nonEmpty(spec.target_kind)
                            and { kind = spec.target_kind, band = spec.target_band } or nil),
                    target_stack = spec.target_stack or target.stack,
                    event_id = spec.event_id,
                    shifts = shifts
                }
                phase.queue.pending[#phase.queue.pending + 1] = pending
            end
        else
            record.losses = 0
            phase.queue.skipped[#phase.queue.skipped + 1] = {
                phase_id = phase_id, target_hex = target.hex,
                status_detail = resolved.status, result_code = resolved.result_code, losses = 0
            }
        end
        phase.queue.attacks[#phase.queue.attacks + 1] = record
        target.attacks[#target.attacks + 1] = record

        return result(resolved.status, nil, {
            phase_id = phase_id,
            target_hex = target.hex,
            fire_ratio = { numerator = total, denominator = defense_check.defense },
            base_column_id = resolved.trace and resolved.trace.base_column_id,
            effective_column_id = resolved.trace and resolved.trace.effective_column_id,
            raw_dice = spec.dice,
            density_modifier = density_check.modifier,
            roll_modifier = roll_modifier,
            modified_dice = resolved.trace and resolved.trace.modified_dice,
            result_code = resolved.result_code
        }, {
            status_detail = resolved.status,
            fire = resolved.fire,
            result_code = resolved.result_code,
            effects = resolved.effects,
            cell = resolved.cell,
            firepower = total,
            defense = defense_check.defense,
            defense_detail = {
                rule = defense_check.rule,
                dense_rule = defense_check.dense_rule,
                row_key = defense_check.row_key,
                cell_key = defense_check.cell_key,
                table_used = defense_check.table_used,
                reclassified = defense_check.defense_was_reclassified == true
            },
            dense_detail = dense,
            shooters = values,
            none_fire = none_fire,
            missing_fire = missing_fire,
            density = density_check,
            column_shift = explicit_shift,
            roll_modifier = roll_modifier,
            modified_dice = resolved.trace and resolved.trace.modified_dice,
            base_column_id = resolved.trace and resolved.trace.base_column_id,
            effective_column_id = resolved.trace and resolved.trace.effective_column_id,
            attack = record,
            pending = pending,
            shifts = shifts
        })
    end

    -- ---------------------------------------------------------------------------
    -- 环节结束：损失落实与待办（15.5）
    -- ---------------------------------------------------------------------------

    local function ledgerFor(phase)
        local pool = phase.queue
        local deployed = phase.inject and phase.inject.strength_ledger
        if type(deployed) == "table" then
            for key, value in pairs(deployed) do
                if pool.strength_ledger[key] == nil then pool.strength_ledger[key] = value end
            end
        end
        return pool.strength_ledger
    end

    local function effectiveStrength(ledger, hex, unit_id, fallback)
        local hex_table = ledger[hex]
        local value = hex_table and hex_table[unit_id]
        if value == nil then value = fallback end
        if value == nil then value = 0 end
        return value
    end

    local function defaultFinalize(phase, pool, ledger, entry)
        if casualty == nil or type(casualty.allocate) ~= "function" then
            return { status = "missing", reason = "casualty_module_missing" }
        end
        local stack = entry.target_stack
        if type(stack) ~= "table" or #stack == 0 then
            return { status = "missing", reason = "target_stack_missing" }
        end
        local current = {}
        for index, unit in ipairs(stack) do
            local copy = copyTable(unit)
            if copy.strength ~= nil then
                copy.strength = effectiveStrength(ledger, entry.target_hex, unit.id, copy.strength)
            end
            current[index] = copy
        end
        local ok, allocated = pcall(casualty.allocate, {
            event = entry.event_id or (phase.phase_id .. "-" .. entry.target_hex),
            cause = "fire_combat",
            losses = entry.losses,
            attack = entry.attack,
            stack = current
        })
        if not ok then
            return { status = "missing", reason = "casualty_allocate_error" }
        end
        if allocated.status ~= "ok" and allocated.status ~= "incomplete" then
            return { status = "missing", reason = allocated.reason }
        end
        for _, loss in ipairs(allocated.losses or {}) do
            local hex_table = ledger[entry.target_hex]
            if hex_table == nil then
                hex_table = {}
                ledger[entry.target_hex] = hex_table
            end
            hex_table[loss.id] = loss.strength_after
        end
        return {
            status = allocated.status,
            target_hex = entry.target_hex,
            applied = allocated.applied,
            unallocated = allocated.unallocated,
            losses = allocated.losses,
            morale = allocated.morale,
            event_id = entry.event_id
        }
    end

    -- 15.5：环节结束才落实。损失只扣一次（同格多次射击按注入台账顺序累加），
    -- 位移、变阵与状态变化进入待办队列交调用方执行。快照本身不改动，可重复读取。
    function M.endPhase(phase)
        if type(phase) ~= "table" or type(phase.queue) ~= "table" then
            return result("invalid", "snapshot_required")
        end
        local pool = phase.queue
        if pool.finalized == true then
            return result("ok", nil, { phase_id = phase.phase_id }, {
                phase_id = phase.phase_id, already_finalized = true,
                applied = pool.applied, losses_total = pool.losses_total,
                losses_queued = pool.losses_queued,
                unallocated = pool.unallocated, pending_shifts = pool.pending_shifts,
                morale = pool.morale, strength_ledger = pool.strength_ledger,
                attacks = pool.attacks, skipped = pool.skipped
            })
        end
        local ledger = ledgerFor(phase)
        local finalize = finalizePending or defaultFinalize

        local applied, unmet = {}, {}
        local queued = 0
        for _, entry in ipairs(pool.pending) do
            queued = queued + (entry.losses or 0)
            local outcome = finalize(phase, pool, ledger, entry)
            if outcome.status == "ok" or outcome.status == "incomplete" then
                applied[#applied + 1] = outcome
                pool.losses_total = pool.losses_total + (entry.losses or 0)
                if outcome.status == "incomplete" then
                    unmet[#unmet + 1] = { target_hex = entry.target_hex, losses = entry.losses,
                        unallocated = outcome.unallocated, rule = "17.1" }
                end
            else
                pool.missing[#pool.missing + 1] = { target_hex = entry.target_hex,
                    reason = outcome.reason, rule = "17.1" }
            end
        end
        pool.applied = applied
        pool.unallocated = unmet
        pool.losses_queued = queued

        local shifts = {}
        for _, entry in ipairs(pool.pending) do
            shifts[#shifts + 1] = {
                target_hex = entry.target_hex, shifts = entry.shifts or {},
                losses = entry.losses, result_code = entry.result_code,
                at = "end_of_fire_phase", rule = entry.rule
            }
        end
        pool.pending_shifts = shifts
        pool.finalized = true

        -- 士气交接登记点（17.1.4／17.3.x）：本模块只把事件、原因与受影响单位登记到事件对象；
        -- 掷骰与通过与否仍由 morale.lua 决定，同一事件只掷一次。
        local deferred_morale = {}
        if moraleMod ~= nil and type(moraleMod.newEvent) == "function" then
            for _, outcome in ipairs(applied) do
                if type(outcome.morale) == "table" then
                    local event_id = outcome.event_id or (phase.phase_id .. "-losses")
                    local event = moraleMod.newEvent({ id = event_id, cause = "fire_combat" })
                    for _, reason in ipairs(outcome.morale.reasons or {}) do
                        moraleMod.addReason(event, reason)
                    end
                    deferred_morale[#deferred_morale + 1] = {
                        event_id = event_id,
                        trigger_units = outcome.morale.trigger_units or {},
                        check_units = outcome.morale.check_units or {},
                        required = outcome.morale.required == true,
                        event = event
                    }
                end
            end
        end
        pool.morale = deferred_morale

        return result(#unmet > 0 and "incomplete" or "ok",
            #unmet > 0 and "stack_strength_insufficient" or nil,
            { phase_id = phase.phase_id, ledger = ledger }, {
                phase_id = phase.phase_id,
                applied = applied,
                -- losses_total 是「本环节实际落实的损失」；losses_queued 是火力结果产生的损失总数。
                -- 二者不等说明有损失未能落实（见 missing／unallocated），绝不静默抹平。
                losses_total = pool.losses_total,
                losses_queued = pool.losses_queued,
                unallocated = unmet,
                missing = pool.missing,
                pending_shifts = shifts,
                morale = deferred_morale,
                strength_ledger = ledger,
                attacks = pool.attacks,
                skipped = pool.skipped
            })
    end

    return M
end

return make
