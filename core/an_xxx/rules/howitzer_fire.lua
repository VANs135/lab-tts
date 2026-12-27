-- 通规 18.15 榴弹炮（曲射／间接射击、散射与距离、允许地形）与 18.15.5／7.5.6 起火、灭火
-- 的**本层**实现（Issue #95 第一段）。与 rules/artillery.lua 的分工：
--   artillery.lua 持有 18.1–18.15 的炮兵全链（状态、合射、反炮兵、弹药与再补给、毁炮、
--   志愿炮手、单次 `howitzer` 散射查表、`ignition`／`extinguish`）。
--   本模块不重写上述任何判定，只补三块此前没有独立契约的东西，并把它们锁进**本层自己的**
--   可选开关与快照：
--     1) 本层可选开关（18.15.2）与冻结：默认关闭，`opts.optional.howitzer = true` 才启用；
--        未登记名 → invalid / unknown_optional_rule，非布尔 → invalid /
--        optional_rule_must_be_boolean（照抄 shooting.lua:111–154 与 artillery.lua:135–190）。
--     2) 曲射骨架：弹道种类（高爆曲射 vs 平射）、射程段（转发 artillery.band，不本地近似）、
--        以及「允许地形」掩码的判定入口。
--     3) 火灾生命周期：点火触发、**何时**检定、失败如何（继续燃烧，绝不静默熄灭）、扑灭条件，
--        以及点火／灭火两端的快照形状。
--   另附「专规补给」的结构差异契约与待核清单（M.supplyContract）与特殊剧本补给的判入口
--   （M.scenarioSupply／M.reinforcementStation）。
--
-- 数据纪律（本仓硬性要求）：
--   `tables/` 下 `status = "transcribed_needs_proofread"` 的表一律**视为未校读**，本模块
--   不内置任何一条这类表值，也不内置任何站点坐标。凡需要这类数据的判定，一律返回
--   status = "blocked" 并在 `required` 里列出「需要哪张表、哪些字段」。注入的表必须自带
--   `status = "proofread"` 才会被采用（M.proofreadGate），缺 status 同样 blocked。
--   条文文本常量（18.15.5 自然骰 65／66 起火、7.5.6 单骰 5／6 灭火、可燃地形为城镇／村庄）
--   是规则书明文，不是转录表值，照 artillery.lua:113／1237／1300 的既有口径使用，且可被
--   注入值覆盖。
--
-- 返回 status（在 artillery.lua 的 ok／result／none／missing／invalid／incomplete 之外，
-- 本层多一个 blocked，专门表示「需要未校读的表／未核实的站点坐标」）：
--   ok          已得出结论
--   result      查表命中（散射／起火）
--   none        明文规定不适用（规则未开启、非榴弹炮攻击、不可燃地形、士气失败不掷灭火骰）
--   missing     缺少**调用方本可直接提供**的输入（骰点、格子、地形、状态）
--   invalid     数据非法（类型、取值、越界）
--   incomplete  数据够但不足（弹药不够扣）
--   blocked     需要未校读的表／未核实的站点坐标；`required` 逐项列出表名与字段
--
-- 依赖注入：make({ artillery = ..., morale = ... })
--   artillery  rules/artillery.lua，可选。射程段（M.band）、散射查表（M.howitzer）、
--              点火骰口径、弹药记账（M.ammo）都转发它；缺则显式 missing / module_not_injected，
--              不在本层复制一份查表实现。
--   morale     rules/morale.lua，可选。7.5.6「先检定士气再掷灭火骰」用；缺则只接受调用方
--              已给出的 morale_failed 布尔，不自己推断。
local function make(deps)
    deps = deps or {}
    assert(type(deps) == "table", "deps must be a table")
    local artillery = deps.artillery
    local morale = deps.morale

    local M = {}

    local function result(status, reason, trace, fields)
        local out = { status = status, reason = reason, trace = trace or {} }
        if fields then
            for key, value in pairs(fields) do out[key] = value end
        end
        return out
    end

    -- blocked：需要未校读的表／未核实的站点坐标。required 是「要什么表、要哪些字段」。
    local function blockedOut(reason, trace, required, fields)
        local out = result("blocked", reason, trace, fields)
        out.blocked = true
        out.required = required or {}
        return out
    end

    local function integer(value)
        return type(value) == "number" and value == math.floor(value)
    end

    local function nonEmpty(value)
        return type(value) == "string" and value ~= ""
    end

    -- 6.0–6.1：有序双骰 11–66（与 engine/dice.lua、artillery.lua 同一约定）。
    local function valid_die(value)
        if not integer(value) or value < 11 or value > 66 then return false end
        local tens, ones = math.floor(value / 10), value % 10
        return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
    end

    local function valid_die6(value)
        return integer(value) and value >= 1 and value <= 6
    end

    local function copy(value)
        if type(value) ~= "table" then return value end
        local out = {}
        for key, item in pairs(value) do out[key] = copy(item) end
        return out
    end

    -- 7.5.6：士气失败的形状有三种历史（status == "failed"／failed == true／failed 是非空数组），
    -- 与 artillery.lua 的 moraleFailed 同口径：空数组与 nil 都不算失败。
    local function moraleFailed(morale_result)
        if type(morale_result) ~= "table" then return false end
        if morale_result.status == "failed" then return true end
        local failed = morale_result.failed
        if failed == true then return true end
        if type(failed) == "table" then return #failed > 0 end
        if type(failed) == "string" then return failed ~= "" end
        return false
    end

    -- 未校读闸门：注入的表必须自带 status = "proofread" 才可采用；派生对象（例如
    -- `{short, medium, long}` 射程段）允许由调用方用并列的 *_status 字段声明其来源已校读。
    -- 返回 ok、原因、以及「这张表还缺什么」的说明（供 blocked 的 required 使用）。
    local function proofreadGate(data, table_name, fields, declared_status)
        local entry = { table = table_name, fields = fields or {}, status = "proofread" }
        if type(data) ~= "table" then
            entry.problem = "table_not_injected"
            return false, "unproofread_or_missing_table", entry
        end
        local status = data.status
        if status == nil then status = declared_status end
        if status == nil then
            entry.problem = "table_status_missing"
            return false, "unproofread_or_missing_table", entry
        end
        if status ~= "proofread" then
            entry.problem = "table_status_" .. tostring(status)
            return false, "unproofread_or_missing_table", entry
        end
        return true, nil, entry
    end

    -- 18.15.5 明文：只有城镇／村庄会被榴弹炮攻击点燃（条文文本，不是表值）。
    local RULE_FLAMMABLE = { town = true, village = true }
    -- 18.15.5：自然骰 65 或 66；7.5.6：重整时单骰 5 或 6 灭火（均为条文文本，可被 spec 覆盖）。
    local RULE_IGNITION_DICE = { 65, 66 }
    local RULE_EXTINGUISH_DICE = { 5, 6 }
    -- 18.15.2：本层唯一登记的可选条文，默认关闭。
    local OPTIONAL_RULES = {
        howitzer = { clause = "18.15.2", note = "榴弹炮的曲射（间接）射击、散射与次级爆炸（含 18.15.5 起火）" }
    }

    -- -----------------------------------------------------------------------
    -- 一、本层可选开关（18.15.2）与冻结
    -- -----------------------------------------------------------------------

    -- opts = { optional = { howitzer = true } }
    -- 不传、传 nil、传 {} 或 optional 为空表都等于标准流程；只有显式 true 才启用。
    -- 未登记名与非布尔取值显式报错，不猜、不静默当作开启或关闭。错误按规则名字典序报出。
    function M.options(opts)
        local trace = { supported = { "howitzer" }, clause = "18.15.2", layer = "howitzer_fire" }
        if opts == nil then
            return result("ok", nil, trace, { optional = {}, explicit_off = {} })
        end
        if type(opts) ~= "table" then
            return result("invalid", "opts_must_be_a_table", trace)
        end
        local declared = opts.optional
        if declared == nil then
            return result("ok", nil, trace, { optional = {}, explicit_off = {} })
        end
        if type(declared) ~= "table" then
            return result("invalid", "opts_optional_must_be_a_table", trace)
        end
        local names = {}
        for name in pairs(declared) do
            if not nonEmpty(name) then
                return result("invalid", "optional_rule_name_must_be_a_string", trace)
            end
            names[#names + 1] = name
        end
        table.sort(names)
        local optional, explicit_off = {}, {}
        for index = 1, #names do
            local name = names[index]
            if not OPTIONAL_RULES[name] then
                return result("invalid", "unknown_optional_rule", trace, { optional_rule = name })
            end
            local value = declared[name]
            if type(value) ~= "boolean" then
                return result("invalid", "optional_rule_must_be_boolean", trace, { optional_rule = name })
            end
            if value then
                optional[name] = true
            else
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

    local function howitzerOn(optional)
        return type(optional) == "table" and optional.howitzer == true
    end

    -- 把已启用的可选项**复制**进快照：之后调用方再改 opts 表不影响本次冻结值。
    -- 字段名照抄 shooting.lua（phase.optional）与 artillery.lua（trace.frozen_optional／
    -- plan.optional）：快照同时写 `optional` 与 `frozen_optional`，两者是各自独立的副本。
    local function freezeOptionals(optional)
        local frozen = {}
        for name, value in pairs(optional or {}) do
            if OPTIONAL_RULES[name] then frozen[name] = value == true end
        end
        return frozen
    end

    -- spec = { opts = { optional = { howitzer = true } }, fires = { <fire>… } }
    -- 返回快照片段：optional／frozen_optional（本层开关）+ fires（火灾标记的深拷贝）。
    function M.snapshot(spec)
        spec = spec or {}
        local parsed, optional = readOptions(spec.opts)
        if parsed.status ~= "ok" then return parsed end
        local frozen = freezeOptionals(optional)
        local fires = {}
        if type(spec.fires) == "table" then
            for index = 1, #spec.fires do fires[#fires + 1] = copy(spec.fires[index]) end
        end
        local out = result("ok", nil, { clause = "18.15.2", layer = "howitzer_fire" }, {
            optional = frozen, frozen_optional = copy(frozen),
            enabled = frozen.howitzer == true, fires = fires
        })
        return out
    end

    -- 从快照（或快照里的 optional 片段）恢复启用状态；缺省一律 false（默认关闭）。
    function M.fromSnapshot(snapshot)
        local block = snapshot
        if type(block) == "table" and type(block.optional) == "table" then block = block.optional end
        if type(block) ~= "table" then
            return result("ok", nil, { clause = "18.15.2" }, { enabled = false, optional = {} })
        end
        local enabled = howitzerOn(block)
        return result("ok", nil, { clause = "18.15.2" }, {
            enabled = enabled, optional = { howitzer = enabled }
        })
    end

    -- -----------------------------------------------------------------------
    -- 二、曲射骨架：弹道种类、射程段、允许地形（18.15）
    -- -----------------------------------------------------------------------

    -- spec = { opts, arc = "high"|"low", target = { hex, terrain }, allowed_terrain = <校读掩码>,
    --          distance, ranges = { short, medium, long } }
    -- 「允许地形」是曲射与平射的**结构差异**：曲射可越过掩蔽、按允许地形掩码判定，
    -- 平射走普通弹道。掩码属专规数据（作品地形代码 → 是否允许曲射），一律注入。
    function M.arc(spec)
        local trace = { clause = "18.15", layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        local parsed, optional = readOptions(spec.opts)
        if parsed.status ~= "ok" then
            return result(parsed.status, parsed.reason, trace, { optional_rule = parsed.optional_rule })
        end
        trace.frozen_optional = freezeOptionals(optional)
        if not howitzerOn(optional) then
            return result("none", "optional_rule_not_enabled", trace, {
                optional_rule = "howitzer", default = "standard_flow", arc = spec.arc
            })
        end
        if spec.arc == nil then return result("missing", "arc_missing", trace) end
        if spec.arc ~= "high" and spec.arc ~= "low" then
            return result("invalid", "unknown_arc", trace, { arc = spec.arc })
        end
        if spec.arc == "low" then
            return result("none", "low_arc_uses_standard_trajectory", trace, { arc = "low" })
        end
        -- 高爆曲射：射程段由校读表注入，本层不近似。
        if spec.distance == nil then return result("missing", "distance_missing", trace) end
        if not integer(spec.distance) or spec.distance < 0 then
            return result("invalid", "distance_must_be_a_non_negative_integer", trace,
                { distance = spec.distance })
        end
        local table_name = spec.ranges_table_name or "artillery_fire_range"
        local ok, reason, entry = proofreadGate(spec.ranges, table_name, { "band", "distance" },
            spec.ranges_status)
        if not ok then
            return blockedOut(reason, trace, { entry }, { arc = "high", distance = spec.distance })
        end
        if type(artillery) ~= "table" or type(artillery.band) ~= "function" then
            return result("missing", "module_not_injected", trace, { delegate = "artillery.band" })
        end
        local band = artillery.band({ ranges = spec.ranges, distance = spec.distance })
        if type(band) ~= "table" then
            return result("missing", "artillery_band_returned_no_result", trace)
        end
        if band.status ~= "ok" then
            return result(band.status, band.reason, trace, { band = band, arc = "high" })
        end
        -- 允许地形掩码：缺注入即 blocked，不假定任何地形可曲射。
        local allowed = spec.allowed_terrain
        local terrain = type(spec.target) == "table" and spec.target.terrain or spec.terrain
        if terrain ~= nil then
            if not nonEmpty(terrain) then
                return result("invalid", "terrain_must_be_a_string", trace, { terrain = terrain })
            end
            local mask_ok, mask_reason, mask_entry = proofreadGate(
                allowed, spec.allowed_terrain_table_name or "howitzer_allowed_terrain",
                { "<terrain_code> = true|false" }, spec.allowed_terrain_status)
            if not mask_ok then
                return blockedOut(mask_reason, trace, { mask_entry, entry },
                    { arc = "high", distance = spec.distance, terrain = terrain, band = band.band })
            end
            if allowed[terrain] == nil then
                return blockedOut("allowed_terrain_entry_missing", trace,
                    { { table = mask_entry.table, fields = { terrain }, problem = "terrain_code_absent" } },
                    { arc = "high", terrain = terrain, band = band.band })
            end
            if allowed[terrain] ~= true then
                return result("none", "terrain_not_allowed_for_high_arc", trace, {
                    arc = "high", terrain = terrain, band = band.band
                })
            end
        end
        return result("ok", nil, trace, { arc = "high", band = band.band, distance = spec.distance })
    end

    -- spec = { opts, table = <校读散射表>, dice, dice_scale, direction, distance, target, secondary,
    --          row_table, condition }
    -- 散射（drift）本身仍由 artillery.howitzer 查表：本层不复制查表实现，只做本层开关、
    -- 未校读闸门与形状转发。表未注入或未校读 → blocked（列出表名与字段）。
    function M.scatter(spec)
        local trace = { clause = "18.15.2", layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        local parsed, optional = readOptions(spec.opts)
        if parsed.status ~= "ok" then
            return result(parsed.status, parsed.reason, trace, { optional_rule = parsed.optional_rule })
        end
        trace.frozen_optional = freezeOptionals(optional)
        if not howitzerOn(optional) then
            return result("none", "optional_rule_not_enabled", trace, {
                optional_rule = "howitzer", default = "standard_flow", clause = "18.15.2"
            })
        end
        if spec.dice == nil then return result("missing", "dice_missing", trace) end
        local table_name = spec.table_name or "artillery_howitzer_drift"
        local ok, reason, entry = proofreadGate(spec.table, table_name,
            { "rows", "dice", "direction 或 drift_hexes", "row_table（默认 drift）" }, spec.table_status)
        if not ok then return blockedOut(reason, trace, { entry }, { dice = spec.dice }) end
        if type(artillery) ~= "table" or type(artillery.howitzer) ~= "function" then
            return result("missing", "module_not_injected", trace, { delegate = "artillery.howitzer" })
        end
        local out = artillery.howitzer({
            opts = spec.opts, dice = spec.dice, dice_scale = spec.dice_scale,
            table = spec.table, row_table = spec.row_table, condition = spec.condition,
            direction = spec.direction, target = spec.target, secondary = spec.secondary
        })
        if type(out) ~= "table" then
            return result("missing", "artillery_howitzer_returned_no_result", trace)
        end
        -- 未启用／缺表两种结果在 artillery 层已有明确 reason，原样透出，只加层标记。
        out.layer = "howitzer_fire"
        out.trace = out.trace or trace
        return out
    end

    -- -----------------------------------------------------------------------
    -- 三、火灾生命周期（18.15.5 起火 / 7.5.6 重整灭火）
    -- -----------------------------------------------------------------------

    -- 火灾标记是纯数据，复制即快照：{ hex, state, lit_turn, checked_turn, attempts, why }
    function M.newFire(hex, turn)
        return { hex = hex, state = "burning", lit_turn = turn, checked_turn = nil, attempts = 0 }
    end

    function M.isBurning(fire)
        return type(fire) == "table" and fire.state == "burning"
    end

    -- 目标格是否给出过任何可判可燃性的信息（避免把「没给」当成不可燃）。
    local function criterionAvailable(spec)
        return nonEmpty(spec.target and spec.target.terrain)
    end

    -- spec = { opts, attack = "howitzer", target = { hex, terrain, terrain_flammable, already_lit,
    --          units | occupied }, dice, dice_shift, flam_terrain = <注入掩码>, turn }
    -- 触发条件：18.15.5 明文——榴弹炮攻击 + 可燃地形（城镇／村庄）+ 自然骰 65 或 66；
    -- 空格也放标记；已有标记不重复叠加。规则未开启时 18.15.5 根本不适用 → none。
    function M.ignition(spec)
        local trace = { clause = { "18.15.5", "18.15.2" }, natural_roll_only = true, layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        local parsed, optional = readOptions(spec.opts)
        if parsed.status ~= "ok" then
            return result(parsed.status, parsed.reason, trace, { optional_rule = parsed.optional_rule })
        end
        trace.frozen_optional = freezeOptionals(optional)
        if not howitzerOn(optional) then
            return result("none", "optional_rule_not_enabled", trace, {
                optional_rule = "howitzer", default = "standard_flow", clause = "18.15.2",
                ignited = false, marker_added = false
            })
        end
        if spec.attack == nil then return result("missing", "attack_kind_missing", trace) end
        if spec.attack ~= "howitzer" then
            return result("none", "only_howitzer_attacks_ignite", trace,
                { attack = spec.attack, ignited = false, marker_added = false })
        end
        if type(spec.target) ~= "table" or not nonEmpty(spec.target.hex) then
            return result("missing", "target_hex_missing", trace)
        end
        if spec.dice == nil then return result("missing", "dice_missing", trace) end
        if not valid_die(spec.dice) then
            return result("invalid", "dice_must_be_an_ordered_2d6", trace, { dice = spec.dice })
        end
        if spec.dice_shift ~= nil then
            return result("invalid", "ignition_uses_natural_dice_only", trace, { dice_shift = spec.dice_shift })
        end
        local hex = spec.target.hex
        -- 「空格起火也放标记」：目标格有无单位都不算缺数据，但绝不能把未知当 0／false。
        local occupied, occupancy_unknown = nil, true
        if type(spec.target.units) == "table" then
            occupied, occupancy_unknown = #spec.target.units > 0, false
        elseif spec.target.occupied ~= nil then
            if type(spec.target.occupied) ~= "boolean" then
                return result("invalid", "occupied_must_be_boolean", trace, { occupied = spec.target.occupied })
            end
            occupied, occupancy_unknown = spec.target.occupied, false
        end
        if spec.target.already_lit == true then
            return result("ok", "already_lit_no_stacking", trace, {
                ignited = false, duplicate = true, marker_added = false, fire_hexes = { hex },
                dice = spec.dice, clause = "18.15.5"
            })
        end
        -- 可燃性：注入掩码优先（作品地形代码 → 可燃属专规），否则用 18.15.5 条文（城镇／村庄）。
        local flam, flam_source = nil, nil
        if spec.target.terrain ~= nil and not nonEmpty(spec.target.terrain) then
            return result("invalid", "target_terrain_must_be_a_string", trace,
                { terrain = spec.target.terrain })
        end
        if type(spec.flam_terrain) == "table" then
            local mask_ok, mask_reason, mask_entry = proofreadGate(spec.flam_terrain,
                spec.flam_terrain_table_name or "flammable_terrain", { "<terrain_code> = true|false" },
                spec.flam_terrain_status)
            if not mask_ok then
                return blockedOut(mask_reason, trace, { mask_entry }, { target_hex = hex, dice = spec.dice })
            end
            -- 校读掩码按契约是全量映射：没列出该地形代码就是掩码不全 → blocked，不当作不可燃。
            local masked = spec.flam_terrain[spec.target.terrain]
            if masked == nil then
                return blockedOut("flammable_terrain_entry_missing", trace, {
                    { table = mask_entry.table, fields = { spec.target.terrain },
                      problem = "terrain_code_absent_from_proofread_mask" }
                }, { target_hex = hex, terrain = spec.target.terrain, dice = spec.dice })
            end
            if type(masked) ~= "boolean" then
                return result("invalid", "flammable_flag_must_be_boolean", trace,
                    { terrain = spec.target.terrain, value = masked })
            end
            flam, flam_source = masked, "injected_mask"
        elseif spec.target.terrain_flammable ~= nil then
            if type(spec.target.terrain_flammable) ~= "boolean" then
                return result("invalid", "terrain_flammable_must_be_boolean", trace,
                    { terrain_flammable = spec.target.terrain_flammable })
            end
            flam, flam_source = spec.target.terrain_flammable, "caller"
        elseif criterionAvailable(spec) then
            flam, flam_source = RULE_FLAMMABLE[spec.target.terrain], "clause_18_15_5"
        else
            return result("missing", "target_terrain_missing", trace)
        end
        local ignition_dice = spec.ignition_dice or RULE_IGNITION_DICE
        local lit = false
        for index = 1, #ignition_dice do
            if spec.dice == ignition_dice[index] then lit = true break end
        end
        if not flam then lit = false end
        local fields = {
            dice = spec.dice, ignited = lit, marker_added = lit,
            marker = lit and M.newFire(hex, spec.turn) or nil,
            fire_hexes = lit and { hex } or {},
            occupied = occupied, occupancy_unknown = occupancy_unknown,
            empty_hex_marked = lit and occupied == false,
            duplicate = false, terrain = spec.target.terrain, flammable = flam,
            flammability_source = flam_source, rule = "18.15.5"
        }
        if lit then
            return result("result", "natural_65_or_66", trace, fields)
        end
        if not flam then
            return result("none", "terrain_not_ignitable", trace, fields)
        end
        return result("ok", "dice_not_65_or_66", trace, fields)
    end

    -- spec = { fire = <标记> | hexes = {...}, turn }
    -- 「何时检定」：只在重整阶段对**仍燃烧**的标记掷一次；同一回合不重复检定。
    function M.fireCheck(spec)
        local trace = { clause = "7.5.6", when = "reorganization_phase", layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        local fire = spec.fire
        if fire == nil and type(spec.fire_hexes) == "table" then fire = { hex = spec.fire_hexes[1] } end
        if type(fire) ~= "table" then return result("missing", "fire_marker_missing", trace) end
        if not nonEmpty(fire.hex) then return result("missing", "fire_hex_missing", trace) end
        if fire.state ~= "burning" then
            return result("none", "target_not_burning", trace, { hex = fire.hex, due = false })
        end
        if spec.turn ~= nil then
            if not integer(spec.turn) then
                return result("invalid", "turn_must_be_an_integer", trace, { turn = spec.turn })
            end
            if fire.checked_turn ~= nil and fire.checked_turn >= spec.turn then
                return result("ok", "already_checked_this_turn", trace, { hex = fire.hex, due = false })
            end
        end
        return result("ok", nil, trace, {
            hex = fire.hex, due = true, morale_first = true, single_die = true,
            extinguish_dice = RULE_EXTINGUISH_DICE
        })
    end

    -- spec = { opts, fires = { { hex, die } … } | fire = {hex, die}, morale = <morale.resolve 结果>,
    --          morale_failed = <布尔>, roll_if_morale_fails = <布尔>, turn }
    -- 扑灭条件：7.5.6——重整阶段**先**检定士气；士气失败则不掷灭火骰（除非调用方显式要求）；
    -- 通过则对每个起火格掷单骰，5 或 6 扑灭。失败只是「继续燃烧」，绝不静默清标记。
    function M.extinguish(spec)
        local trace = { clause = "7.5.6", morale_first = true, layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        local entries = spec.fires
        if entries == nil and type(spec.fire) == "table" then entries = { spec.fire } end
        if entries == nil and type(spec.hexes) == "table" then
            entries = {}
            for index = 1, #spec.hexes do entries[index] = copy(spec.hexes[index]) end
        end
        if type(entries) ~= "table" or #entries == 0 then
            return result("missing", "fire_hexes_missing", trace)
        end
        local morale_result, morale_failed = spec.morale, nil
        -- 注入 morale 时可直接转发 7.5.6 的「先检定士气」（与 artillery.extinguish 同口径）；
        -- 未注入则只接受调用方已给出的 spec.morale_failed，不自己推断。
        if morale_result == nil and (spec.morale_event ~= nil or spec.morale_input ~= nil) then
            if type(morale) ~= "table" or type(morale.resolve) ~= "function" then
                return result("missing", "module_not_injected", trace, { delegate = "morale.resolve" })
            end
            if type(spec.morale_event) ~= "table" then
                return result("missing", "morale_event_missing", trace, { delegate = "morale.newEvent" })
            end
            if type(spec.morale_input) ~= "table" then
                return result("missing", "morale_input_missing", trace)
            end
            morale_result = morale.resolve(spec.morale_event, spec.morale_input)
            if type(morale_result) ~= "table" then
                return result("missing", "morale_returned_no_result", trace)
            end
        end
        if morale_result ~= nil then
            if type(morale_result) ~= "table" then
                return result("invalid", "morale_result_must_be_a_table", trace)
            end
            if morale_result.status == "missing" or morale_result.status == "invalid" then
                return result(morale_result.status, morale_result.reason, trace, { morale = morale_result })
            end
            morale_failed = moraleFailed(morale_result)
        elseif spec.morale_failed ~= nil then
            if type(spec.morale_failed) ~= "boolean" then
                return result("invalid", "morale_failed_must_be_boolean", trace, { morale_failed = spec.morale_failed })
            end
            morale_failed = spec.morale_failed
        end
        local rolled = not (morale_failed == true and spec.roll_if_morale_fails ~= true)
        local out_hexes, missing_fields = {}, {}
        for index = 1, #entries do
            local entry = entries[index]
            if type(entry) ~= "table" or not nonEmpty(entry.hex) then
                return result("missing", "fire_hex_missing", trace, { index = index })
            end
            if not rolled then
                out_hexes[#out_hexes + 1] = {
                    hex = entry.hex, state = "burning", extinguished = false, rolled = false,
                    reason = "morale_failed", clause = "7.5.6"
                }
            elseif entry.die == nil then
                missing_fields[#missing_fields + 1] = { hex = entry.hex, field = "die" }
            elseif not valid_die6(entry.die) then
                return result("invalid", "die_must_be_a_single_d6", trace, { hex = entry.hex, die = entry.die })
            else
                local extinction_dice = spec.extinguish_dice or RULE_EXTINGUISH_DICE
                local out = false
                for dice_index = 1, #extinction_dice do
                    if entry.die == extinction_dice[dice_index] then out = true break end
                end
                out_hexes[#out_hexes + 1] = {
                    hex = entry.hex, die = entry.die, state = out and "extinguished" or "burning",
                    extinguished = out, rolled = true,
                    reason = out and "die_5_or_6" or "die_below_5_keeps_burning", clause = "7.5.6"
                }
            end
        end
        if #missing_fields > 0 and rolled then
            return result("missing", "fire_hex_die_missing", trace, {
                hexes = out_hexes, missing_fields = missing_fields, morale = morale_result
            })
        end
        local extinguished_hexes, burning_hexes = {}, {}
        for index = 1, #out_hexes do
            if out_hexes[index].extinguished then
                extinguished_hexes[#extinguished_hexes + 1] = out_hexes[index].hex
            else
                burning_hexes[#burning_hexes + 1] = out_hexes[index].hex
            end
        end
        return result("ok", nil, trace, {
            hexes = out_hexes, morale = morale_result, morale_checked = morale_result ~= nil,
            morale_failed = morale_failed == true, rolled = rolled,
            extinguished_hexes = extinguished_hexes, burning_hexes = burning_hexes,
            still_burning = #burning_hexes > 0, rule = "7.5.6"
        })
    end

    -- 灭火标记的状态流转（纯函数，返回新表，便于快照比对）。
    function M.markExtinguished(fire, why, turn)
        if type(fire) ~= "table" then return result("missing", "fire_marker_missing", { clause = "7.5.6" }) end
        if fire.state ~= "burning" then
            return result("none", "target_not_burning", { clause = "7.5.6" }, { hex = fire.hex })
        end
        local out = copy(fire)
        out.state = "extinguished"
        out.why = why or "explicit"
        out.extinguished_turn = turn
        return result("ok", nil, { clause = "7.5.6" }, { fire = out, state = out.state })
    end

    function M.markChecked(fire, turn)
        if type(fire) ~= "table" then return result("missing", "fire_marker_missing", { clause = "7.5.6" }) end
        local out = copy(fire)
        out.checked_turn = turn
        out.attempts = (out.attempts or 0) + 1
        return result("ok", nil, { clause = "7.5.6" }, { fire = out })
    end

    -- -----------------------------------------------------------------------
    -- 四、弹药消耗（18.14）：转发 artillery.ammo，只加本层两条例外
    -- -----------------------------------------------------------------------

    -- spec = { gun = {...}, has_ammo, fire_kind, supply, track_remaining, corridor = { held, … } }
    -- 例外一：18.14 机会射击不扣弹（artillery.ammo 已实现，本层只透出标记）。
    -- 例外二：专规补给（大多面堡通道）成立时不扣弹；通道数据未核实 → blocked。
    function M.ammo(spec)
        local trace = { clause = { "18.14", "15.5.5" }, layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        if type(artillery) ~= "table" or type(artillery.ammo) ~= "function" then
            return result("missing", "module_not_injected", trace, { delegate = "artillery.ammo" })
        end
        local corridor_note = nil
        if spec.corridor ~= nil then
            -- 整份转发通道数据（含 hex／corridor.hexes／zoi_hexes／depot_hex 与各类校读声明），
            -- 只把调用方省写的字段从 gun 上补齐；缺一律由 corridorExemption 显式 blocked。
            local corridor_spec = copy(spec.corridor)
            if corridor_spec.side == nil and type(spec.gun) == "table" then
                corridor_spec.side = spec.gun.side
            end
            if corridor_spec.hex == nil and type(spec.gun) == "table" then
                corridor_spec.hex = spec.gun.hex
            end
            local exemption = M.corridorExemption(corridor_spec)
            if exemption.status == "blocked" then
                exemption.trace.clause = { "18.14", "专规 大多面堡补给" }
                return exemption
            end
            if exemption.status == "invalid" or exemption.status == "missing" then return exemption end
            if exemption.exempt == true then
                local out = result("ok", "great_redoubt_corridor_supply", trace, {
                    ammo_spent = 0, exhausted = false, supply_checked = true,
                    exemption = exemption, rule = "专规：大多面堡内俄军炮兵通道补给"
                })
                return out
            end
            corridor_note = exemption
        end
        local out = artillery.ammo(spec)
        if type(out) ~= "table" then
            return result("missing", "artillery_ammo_returned_no_result", trace)
        end
        out.layer = "howitzer_fire"
        out.opportunity_no_cost = out.reason == "opportunity_fire_consumes_no_ammo"
        if corridor_note ~= nil then out.corridor = corridor_note end
        return out
    end

    -- -----------------------------------------------------------------------
    -- 五、专规补给：结构差异契约 + 待核清单（不猜、不把未校读当 0）
    -- -----------------------------------------------------------------------

    local function requirement(table_name, fields, why)
        return { table = table_name, fields = fields, why = why }
    end

    -- 纯数据契约：普通 AAW 生命周期 vs 特殊剧本补给的结构差异，以及各自的待核项。
    -- 本函数不读任何表、不返回任何坐标；它是第三段（专规）接线的输入清单。
    function M.supplyContract()
        local contract = {
            status = "blocked", blocked = true,
            reason = "special_scenario_supply_not_reviewed",
            trace = { clause = { "18.14", "18.14.1", "18.14.3.2", "专规 大多面堡 / 全剧本第二天" },
                      layer = "howitzer_fire" },
            ordinary = {
                clause = { "18.14", "18.14.1", "18.14.2", "18.14.3.2" },
                source_kinds = { "inherent", "caisson" },
                -- 普通口径：可数弹药；每次非机会射击扣 1；机会射击 0 但仍须有补给。
                accounting = "countable_per_shot",
                consumes_on = { offensive = 1, defensive = 1, opportunity = 0 },
                route = { max_distance = { foot = "≤3 格（18.14.1）", mounted = "≤5 格（18.14.1）" },
                          same_nationality = true, same_caliber = true,
                          no_enemy_zoi = true, no_artillery_forbidden_hex_or_edge = true },
                exhaustion = "ammo 归零 → 移往炮连栏（18.14.3.2），不是损毁",
                return_path = { resupply = "重整阶段单骰 5 或 6（18.14.3.2）",
                                after_success = "作为增援签返场，放在相应军团的任一补给站格" }
            },
            special = {
                clause = { "专规：莫斯科瓦 大多面堡", "专规：舍瓦尔季诺／莫斯科河会战全剧本第二天" },
                kinds = {
                    {
                        id = "great_redoubt_corridor",
                        rule_text = "大多面堡内的俄军炮兵只要始终保持一条不受敌方 ZOI 影响、通往地图东部边缘俄军补给站的连续格通路，开火即不消耗弹药；一旦无法保持，则须消耗合适的 AAW；若弹药耗尽且通路仍未建立，则该炮兵耗尽弹药。仅俄军炮兵适用，法军炮兵总是消耗弹药。",
                        accounting = "boolean_corridor_state",
                        consumes_on = { offensive = 0, defensive = 0, opportunity = 0 },
                        gates = { nationality = "russian_only", location = "inside_great_redoubt",
                                  path = "continuous_hex_path_to_east_edge_russian_depot",
                                  zoi = "enemy_zoi_must_not_touch_path" },
                        fallback = "corridor_broken → 退回普通 AAW／固有弹药记账（每次非机会射击扣 1）"
                    },
                    {
                        id = "full_script_day_two",
                        rule_text = "舍瓦尔季诺与莫斯科河会战全剧本第二天的弹药补给规则参见剧本规则（专规 § 第二天）。",
                        accounting = "unknown",
                        note = "剧本规则尚未转录为本仓数据，本层一律 blocked，不假定与第一天相同"
                    }
                }
            },
            differences = {
                { field = "accounting", ordinary = "countable_per_shot", special = "boolean_corridor_state",
                  impact = "特殊补给下弹药数与 AAW 实物都不参与扣减，扣弹入口须先问通道状态" },
                { field = "source_identity", ordinary = "具体 AAW 棋子（国籍＋口径＋路线）",
                  special = "补给站／通道（按阵营与地图边缘的道路），不看具体 AAW",
                  impact = "普通路径的 route／forbidden_edges／zoi_hexes 校验不能直接套用到通道判定" },
                { field = "gate_nationality", ordinary = "无（任何国家一视同仁）",
                  special = "仅俄军；法军永远消耗弹药", impact = "同一格内混编时不得把豁免扩散到法军炮连" },
                { field = "location_gate", ordinary = "无（只看路线可达）",
                  special = "必须在大多面堡内", impact = "需要大多面堡格集合的校读数据" },
                { field = "exhaustion", ordinary = "弹药归零即耗尽并移往炮连栏",
                  special = "弹药耗尽且通路仍未建立才算耗尽", impact = "不能只按 ammo == 0 判定耗尽" },
                { field = "return_path", ordinary = "18.14.3.2 单骰 5／6 → 增援签返场至军团补给站格",
                  special = "第二天规则未转录 → 未知", impact = "返场时机与站点须由剧本规则给出，不得沿用第一天" }
            },
            required = {
                requirement("depot_locations",
                    { "key（阵营）", "value（地图边缘道路描述）", "status=proofread" },
                    "作品侧现表只给出『西侧／东侧的新斯摩棱斯克大道与旧斯摩棱斯克大道』这类**道路描述**，"
                    .. "不含格号；现有数据里没有任何一个可直接落子的站点坐标（表名由专规层映射，"
                    .. "通规只按 `depot_locations` 这个逻辑名要求）"),
                requirement("station_hex_table",
                    { "side", "corps", "hex", "road_or_edge", "status=proofread", "逐格核实证据" },
                    "18.14.3.2 要求『相应军团的任一补给站格』：需要 阵营／军团 → 格号 的校读映射，"
                    .. "以及每格的人工核实证据；本层不猜、不当 0"),
                requirement("redoubt_membership",
                    { "hex", "in_redoubt=true|false", "status=proofread" },
                    "专规豁免的 location 门：哪些格算『大多面堡内』；作品侧已有 4.11／4.12 红oubt 模块，"
                    .. "但通规不得依赖作品目录，须由调用方注入"),
                requirement("corridor_path",
                    { "hexes（连续）", "zoi_hexes", "forbidden_edges", "depot_hex（东部边缘俄军补给站）" },
                    "通道是否成立需逐格连通性与 ZOI 数据，且站点格同上仍缺坐标"),
                requirement("anxxx.artillery_ammo",
                    { "wagon_supply_range{unit_type,range}", "初始弹药（近卫 16／其他 12，见 18.14.1.2）" },
                    "普通口径的最大回溯距离与初始弹药；表存在但本层不内置其值，一律注入"),
                requirement("scenario_reinforcement_chits",
                    { "phase=reinforcement", "draw_id", "side", "chit_kind", "round", "return_station_hex" },
                    "增援签的抽取次序与返场站点：core/an_xxx/engine/scenario.lua 的 reinforcements 只有"
                    .. "{id,round,side,unit}，不含返场的 AAW 条与站点格；图层侧的返场流程要求"
                    .. "station_verified = true")
            },
            open_questions = {
                "大多面堡内俄军炮兵的通道补给是否也免除 18.14.1.5 的 AAW 承损（AAW 仍会被打爆吗）——条文未明说。",
                "通道豁免下是否仍须放置任何弹药标记（18.14.2 的固有弹药标记是否照放）——条文只说『不消耗弹药』。",
                "『相应军团的任一补给站格』是否允许跨军团取用（18.14.1.4 允许跨编制取弹药）——两者口径可能不同。",
                "全剧本第二天的弹药规则与第一天的差异是否有单独表（目前只有一句『参见剧本规则』）。",
                "生成补图 AAW（法 IV 8 磅 gen_fr_iv_8）与复制件（俄 1W 9 磅 m024）在补给校验里是否与实物同权。"
            }
        }
        return contract
    end

    -- 专规补给判入口：只回答「本次射击是否因大多面堡通道而豁免扣弹」。
    -- 需要：国籍＝俄、位置在堡内（校读格集合）、存在连续且不涉敌 ZOI 的通道到东部边缘俄军补给站。
    -- 任一环的证据不足 → blocked（列出缺哪张表／哪些字段）。
    function M.corridorExemption(spec)
        local trace = { clause = { "专规 大多面堡", "18.14" }, layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        if spec.side == nil then
            return blockedOut("special_supply_side_unknown", trace, {
                requirement("unit_state", { "side", "corps", "hex" }, "国籍门（仅俄军）需要单位阵营")
            })
        end
        if not nonEmpty(spec.side) then
            return result("invalid", "side_must_be_a_string", trace, { side = spec.side })
        end
        local russian = spec.russian_side or "russian"
        if spec.side ~= russian then
            return result("ok", nil, trace, {
                exempt = false, reason = "special_supply_russian_only", side = spec.side
            })
        end
        local membership_ok, membership_reason, membership_entry = proofreadGate(spec.redoubt_table,
            spec.redoubt_table_name or "redoubt_membership",
            { "hex", "in_redoubt=true|false" }, spec.redoubt_table_status)
        if not membership_ok then
            return blockedOut("great_redoubt_membership_unverified", trace, { membership_entry })
        end
        local hex = spec.hex or (type(spec.unit) == "table" and spec.unit.hex)
        if hex == nil then
            return blockedOut("unit_hex_unknown", trace, {
                requirement("unit_state", { "hex" }, "位置门（大多面堡内）需要单位所在格")
            })
        end
        if spec.redoubt_table[hex] == nil then
            return blockedOut("redoubt_membership_entry_missing", trace, {
                { table = membership_entry.table, fields = { hex }, problem = "hex_absent" }
            })
        end
        if spec.redoubt_table[hex] ~= true then
            return result("ok", nil, trace, { exempt = false, reason = "outside_great_redoubt", hex = hex })
        end
        local corridor = spec.corridor or {}
        if type(corridor.hexes) ~= "table" or #corridor.hexes < 2 then
            return blockedOut("corridor_path_unverified", trace, {
                requirement("corridor_path", { "hexes（连续）", "zoi_hexes", "depot_hex" },
                    "通道是否成立必须逐格验证，不能假定成立")
            }, { hex = hex })
        end
        if type(corridor.zoi_hexes) ~= "table" then
            return blockedOut("corridor_zoi_unverified", trace, {
                requirement("corridor_path", { "zoi_hexes" }, "通道不得被敌方 ZOI 触及")
            }, { hex = hex })
        end
        for index = 1, #corridor.hexes do
            local step = corridor.hexes[index]
            if not nonEmpty(step) then
                return result("missing", "corridor_route_hex_missing", trace, { index = index })
            end
            for zoi_index = 1, #corridor.zoi_hexes do
                if corridor.zoi_hexes[zoi_index] == step then
                    return result("ok", nil, trace, {
                        exempt = false, reason = "corridor_crosses_enemy_zoi", hex = step
                    })
                end
            end
        end
        local depot = corridor.depot_hex
        if depot == nil then
            return blockedOut("corridor_depot_hex_unverified", trace, {
                requirement("station_hex_table",
                    { "side=俄国", "hex", "road_or_edge=东部边缘" },
                    "通道终点必须是地图东部边缘的俄军补给站格；"
                    .. "作品侧现表只有道路描述，没有格号")
            }, { hex = hex })
        end
        local depot_ok, depot_reason, depot_entry = proofreadGate(spec.depot_table,
            spec.depot_table_name or "station_hex_table",
            { "side", "corps", "hex", "status=proofread" }, spec.depot_table_status)
        if not depot_ok then
            return blockedOut("corridor_depot_hex_unverified", trace,
                { depot_entry, requirement("station_hex_table",
                    { "side=俄国", "hex", "road_or_edge=东部边缘" },
                    "通道终点必须是地图东部边缘的俄军补给站格；"
                    .. "作品侧现表只有道路描述，没有格号") }, { hex = hex })
        end
        if spec.depot_table[depot] ~= true then
            return blockedOut("corridor_depot_hex_unverified", trace, {
                { table = depot_entry.table, fields = { depot }, problem = "hex_absent_or_unverified" }
            }, { hex = hex, depot_hex = depot })
        end
        return result("ok", nil, trace, {
            exempt = true, hex = hex, depot_hex = depot, accounting = "boolean_corridor_state",
            consumes_on = { offensive = 0, defensive = 0, opportunity = 0 }
        })
    end

    -- 18.14.3.2 返场：再补给成功后的 AAW 作为增援签返回，须落在**已核实**的军团补给站格，
    -- 且该格为空。站点坐标未校读 → blocked；本层不内置任何坐标。
    function M.reinforcementStation(spec)
        local trace = { clause = "18.14.3.2", layer = "howitzer_fire" }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        if spec.station_hex == nil then
            return blockedOut("reinforcement_station_unverified", trace, {
                requirement("station_hex_table",
                    { "side", "corps", "hex", "road_or_edge", "status=proofread" },
                    "返场站点格：作品侧现表只给道路描述，没有可直接落子的格号")
            })
        end
        if not nonEmpty(spec.station_hex) then
            return result("invalid", "station_hex_must_be_a_string", trace, { station_hex = spec.station_hex })
        end
        local table_ok, table_reason, table_entry = proofreadGate(spec.station_table,
            spec.station_table_name or "station_hex_table",
            { "side", "corps", "hex" }, spec.station_table_status)
        if not table_ok then
            return blockedOut("reinforcement_station_unverified", trace, { table_entry },
                { station_hex = spec.station_hex })
        end
        if spec.station_table[spec.station_hex] ~= true then
            return blockedOut("reinforcement_station_not_in_reviewed_table", trace, {
                { table = table_entry.table, fields = { spec.station_hex }, problem = "hex_absent" }
            }, { station_hex = spec.station_hex })
        end
        if spec.station_verified ~= true then
            return blockedOut("reinforcement_station_verification_missing", trace, {
                { table = table_entry.table, fields = { "逐格核实证据" }, problem = "verification_missing" }
            }, { station_hex = spec.station_hex })
        end
        if spec.draw_id == nil or not nonEmpty(spec.draw_id) then
            return blockedOut("reinforcement_draw_chit_missing", trace, {
                requirement("scenario_reinforcement_chits",
                    { "phase=reinforcement", "draw_id", "side", "chit_kind" },
                    "18.14.3.2 的返场必须由增援签触发；抽取记录不可缺")
            }, { station_hex = spec.station_hex })
        end
        if spec.station_occupied == true then
            return result("none", "reinforcement_station_occupied", trace,
                { station_hex = spec.station_hex })
        end
        return result("ok", nil, trace, {
            station_hex = spec.station_hex, draw_id = spec.draw_id,
            returns_as = "reinforcement_chit", rule = "18.14.3.2"
        })
    end

    M.OPTIONAL_RULES = OPTIONAL_RULES
    M.RULE_FLAMMABLE = RULE_FLAMMABLE
    M.RULE_IGNITION_DICE = RULE_IGNITION_DICE
    M.RULE_EXTINGUISH_DICE = RULE_EXTINGUISH_DICE
    M.proofreadGate = proofreadGate

    return M
end

return make
