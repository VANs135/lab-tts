-- 通规 18.1–18.15 炮兵全套规则的衔接层（Issue #26；验收 T09 部分已有、T21）。
-- 只接收数据（炮种与口径、挂车或放列、弹药与补给来源、目标与弹道、自然骰、注入的表），
-- 不读取作品路径、剧本名或 TTS 对象，不替玩家选牵引、放列、参射炮连、目标或弹道。
--
-- 本模块只做炮兵专属的判定与衔接，**不重写**既有实现：
--   18.7   射程段边界判定 → 已在 rules/shooting.lua 的 range() 与 rules/casualty.lua 的 BANDS
--          实现；M.band 只转发到 shooting.range 并标注条款（缺注入时显式 missing）。
--   18.8.1 机会射击的相邻抵近右移两列 → 已在 rules/opportunity.lua 的 opportunityFire/fire 实现；
--          M.adjacentShift 只提供统一入口与校验（18.8.2 防御射击同样享有）。
--   18.10.5 近战中炮兵承担全部损失 → 已在 rules/casualty.lua 实现；本模块不复制，
--          仅在 M.planAttack 的步骤清单里标注该条为 casualty 的职责。
--   15.5.5 无弹药炮兵不可射击、18.14 机会射击不扣弹 → 已在 rules/shooting.lua 的 fireValue
--          与 rules/opportunity.lua 的 fire/defensiveFire 实现；M.ammo 只做补给核验与扣弹记账。
--   15.4   比率选列、列移与骰移、单元格判定 → 一律走 engine/fire.lua（M.planAttack 的
--          table_requirements 只登记需要注入哪些表，不在本模块选列）。
--
-- 规则依据：
--   18.1     炮兵有挂车（limbered）与放列（deployed）两种状态；牵引与放列由玩家选择，MP 由调用方扣。
--   18.2     挂车炮兵不能射击（放列才能射击）；无弹药补给同样不能射击（15.5.5）。
--   18.3-18.5 射程段内的炮兵可对同一目标格合射；可用射击次数由专规给出，用尽的炮连不再参射。
--             同一格内与步兵同格时，步兵按自己的兵种行单独结算（15.7.1 第 4 项）。
--   18.6     反炮兵以**自然骰**检查爆炸，不应用骰移；结果由注入的表给出。
--   18.8     炮兵（含与其他单位协同）射击相邻格时火力表右移两列；18.8.1 机会射击同享；
--             18.8.2 防御射击即使抵抗掷骰导致混乱也享有。
--   18.9     跳弹沿弹道逐格重算射程段、地形、火力与伤亡；**同一条弹道只扣一次弹药**，
--             后续目标格不再各扣一次；遇到阻断地形的格不再向后延伸。
--   18.11    毁炮以单个骰点查注入的毁炮表，结果可为毁炮、炮手损失或无事。
--   18.13    志愿炮手为常规条文（非可选）：须有「拿破仑棋子在场」且该单位为专规指定的
--             老近卫军；按 17.4 老近卫军损失减半的倍数，扣 2 个兵力点补 1 个炮兵伤亡点。
--             缺少在场／身份／可征召伤亡数的证据时不适用并显式报缺，不用开关打开。
--   18.14    弹药补给须核验距离、国籍、口径、路线、禁行边与 ZOI；火力战与防御射击各扣 1 点，
--             机会射击不扣弹但仍须有补给。
--   18.15.2  「榴弹炮分队」为**可选条文**（M.OPTIONAL_RULES 里唯一登记项）：散射与次级爆炸
--             默认关闭，须显式 opts.optional.howitzer = true；18.15 其余部分按标准流程。
--   18.15.5 城镇或村庄遭榴弹炮攻击且**自然骰为 65 或 66** 时起火；空格也放标记；不重复叠加。
--   7.5.6   重整时先检定士气，再对每个起火格掷单骰，5 或 6 灭火。
--
-- 返回 status：
--   ok          已得出结论
--   result      查表命中
--   none        明文规定不可用（挂车炮兵、无弹药、非榴弹炮攻击、非可燃地形等）
--   missing     缺少必要数据（状态、补给、表、骰点、证据等），一律显式报缺，不当作 0
--   invalid     数据非法（类型、取值、越界）
--   incomplete  数据够但不足（弹药不够扣、兵力点不够征召）
--
-- 依赖注入：make({ fire = ..., shooting = ..., casualty = ..., morale = ..., opportunity = ... })
--   fire         engine/fire.lua，必需（比率选列、列移、骰移的唯一实现）
--   shooting     rules/shooting.lua，可选；M.band 与 15.4 前的分段转发用；缺则显式 missing
--   casualty     rules/casualty.lua，可选；18.10.5 与 17.1.1.1 的落损由其执行，本模块只登记职责
--   morale       rules/morale.lua，可选；7.5.6 重整灭火前的士气检定用；缺则显式 missing
--   opportunity  rules/opportunity.lua，可选；18.8.1／18.14 机会射击分支已在其实现，本模块只校验
local function make(deps)
    assert(type(deps) == "table" and type(deps.fire) == "table"
        and type(deps.fire.resolve) == "function" and type(deps.fire.shift_dice) == "function",
        "fire module required")

    local fire = deps.fire
    local shooting = deps.shooting
    local casualty = deps.casualty
    local morale = deps.morale
    local opportunity = deps.opportunity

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

-- 6.0–6.1：有序双骰 11–66 与 0 起 36 格序号（与 engine/dice.lua 同一约定）。
local function valid_die(value)
    if not integer(value) or value < 11 or value > 66 then return false end
    local tens, ones = math.floor(value / 10), value % 10
    return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
end

-- 18.11、7.5.6：单骰 1–6，与有序双骰分开校验，避免把 6 当 16。
local function valid_die6(value)
    return integer(value) and value >= 1 and value <= 6
end

-- 7.5.6：判定一次士气检定是否「失败」。
-- rules/morale.lua 的 resolve 把失败名单放在 failed 里，是**数组**（失败单位的 id 列表，
-- 例如 { "u-fire" }，另有 passed／mixed／results 相伴），而不是布尔；历史上也有过
-- failed == true 与 status == "failed" 两种形状。只把「真、非空数组、非空串」当作失败，
-- 否则整堆叠失败也会被当成未失败而误掷灭火骰（空数组与 nil 都不是失败）。
local function moraleFailed(morale_result)
    if type(morale_result) ~= "table" then return false end
    if morale_result.status == "failed" then return true end
    local failed = morale_result.failed
    if failed == true then return true end
    if type(failed) == "table" then return #failed > 0 end
    if type(failed) == "string" then return failed ~= "" end
    return false
end

-- 18.1：放列与挂车。
local STATES = { limbered = true, deployed = true }
-- 18.14：火力战（进攻射击）与防御射击各扣 1 点；机会射击不扣弹。
local FIRE_KINDS = { offensive = true, defensive = true, opportunity = true }
-- 15.7.1 第 1、4 项、18.15.5：只对城镇或村庄的榴弹炮攻击起火。
local IGNITABLE_TERRAIN = { town = true, village = true }
-- 18.7、17.1.1.1：射程段名（与 shooting.range／casualty 的 BANDS 同一套取值）。
local BANDS = { short = true, medium = true, long = true }
local SUPPLY_SOURCES = { inherent = true, caisson = true }
-- 18.15.2 的散射骰刻度由调用方声明，通规不假定：默认走本仓有序双骰 11–66（6.0–6.1），
-- 已转录的散射表用 0–9 刻度（status = transcribed_needs_proofread），故显式提供该档。
-- 未知刻度名返回 invalid / unknown_dice_scale，不猜。
local DICE_SCALES = {
    order_2d6 = function(value) return valid_die(value) end,
    sum_2d6 = function(value) return integer(value) and value >= 2 and value <= 12 end,
    single_d6 = function(value) return valid_die6(value) end,
    zero_to_nine = function(value) return integer(value) and value >= 0 and value <= 9 end
}
-- 18.15.2：唯一登记的可选条文，默认关闭（显式 opts.optional.howitzer = true 才生效）。
local OPTIONAL_RULES = {
    howitzer = { clause = "18.15.2", note = "榴弹炮分队的散射与次级爆炸（含 18.15.5 起火）" }
}

-- ---------------------------------------------------------------------------
-- 可选规则开关（18.15.2）
-- ---------------------------------------------------------------------------

-- opts = { optional = { howitzer = true } }
-- 不传、传 nil、传 {} 或 optional 为空表都等于标准流程；只有显式 true 才启用。
-- 未知规则名与非法取值显式报错，不猜、不静默当作开启或关闭。
function M.options(opts)
    local trace = { supported = { "howitzer" }, clause = "18.15.2" }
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
    -- 先按名字排序再校验，保证多个非法项时报错可复现，而不是随 pairs 顺序漂移。
    local names = {}
    for name in pairs(declared) do
        if type(name) ~= "string" or name == "" then
            return result("invalid", "optional_rule_name_must_be_a_string", trace)
        end
        names[#names + 1] = name
    end
    table.sort(names)
    local optional, explicit_off = {}, {}
    for _, name in ipairs(names) do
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

local function howitzerOn(optional)
    return type(optional) == "table" and optional.howitzer == true
end

-- ---------------------------------------------------------------------------
-- 注入表的通用查法：先按键（有序双骰或单骰）取 cells，再按 ranges 取区间
-- ---------------------------------------------------------------------------

-- cells 的键是有序双骰的字符串形式（如 "65"），值可以是任意表，但必须显式声明 kind。
-- ranges 形如 { {lower = 11, upper = 22, kind = "result", code = "..."}, ... }，区间递增不重叠。
-- rows 形如 { {table = "drift", dice = "0-3", drift_hexes = "0"}, ... }，dice／range 可以是整数、
--   区间字符串（"1-2"）或单值字符串（"9"），可选 condition 与 table 作为筛选键；这种行式表
--   与仓库 tables/db 下已转录的炮兵表同形，缺 kind 时按「有可读字段即 result」补齐并标
--   synthesized_kind，缺任何可读字段则显式报缺。
-- 缺表、缺键、未命中区间一律显式报缺，不推断成无事发生。
local function parseDiceRange(value)
    if integer(value) then return value, value end
    if type(value) ~= "string" then return nil, nil end
    local lower, upper = value:match("^(%d+)%s*%-%s*(%d+)$")
    if lower ~= nil then return tonumber(lower), tonumber(upper) end
    local single = value:match("^%s*(%d+)%s*$")
    if single ~= nil then return tonumber(single), tonumber(single) end
    return nil, nil
end

local function rowHasPayload(row)
    return row.code ~= nil or row.effects ~= nil or row.drift_hexes ~= nil or row.ammo ~= nil
        or row.modifier ~= nil or row.resupplied ~= nil or row.destroyed ~= nil
end

local function lookupRows(rows, dice, filter)
    for index, row in ipairs(rows) do
        if type(row) ~= "table" then return nil, "invalid_row_" .. index end
        local skip = false
        if type(filter) == "table" then
            if filter.row_table ~= nil and row.table ~= filter.row_table then skip = true end
            if filter.condition ~= nil and row.condition ~= filter.condition then skip = true end
        end
        if not skip then
            local lower, upper = parseDiceRange(row.dice)
            if lower == nil then lower, upper = parseDiceRange(row.range) end
            if lower == nil and integer(row.lower) and integer(row.upper) then lower, upper = row.lower, row.upper end
            if lower ~= nil and dice >= lower and dice <= upper then
                local cell = {}
                for key, value in pairs(row) do cell[key] = value end
                if cell.kind == nil then
                    if rowHasPayload(row) then
                        cell.kind = "result"
                        cell.synthesized_kind = true
                    else
                        return nil, "table_row_kind_missing"
                    end
                end
                return cell, nil, "row"
            end
        end
    end
    return nil, "table_cell_missing"
end

local function lookupTable(table_data, dice, filter)
    if type(table_data) ~= "table" then return nil, "table_missing" end
    local cells = table_data.cells
    local ranges = table_data.ranges
    local rows = table_data.rows
    if type(cells) ~= "table" and type(ranges) ~= "table" and type(rows) ~= "table" then
        return nil, "table_has_no_cells"
    end
    if type(cells) == "table" then
        local cell = cells[dice]
        if cell == nil then cell = cells[tostring(dice)] end
        if cell ~= nil then
            if type(cell) ~= "table" or not nonEmpty(cell.kind) then return nil, "table_cell_kind_missing" end
            return cell, nil, "cell"
        end
    end
    if type(rows) == "table" then
        local cell, reason, match = lookupRows(rows, dice, filter)
        if cell ~= nil then return cell, nil, match end
        if reason ~= "table_cell_missing" then return nil, reason end
    end
    if type(ranges) == "table" then
        local previous_upper
        for index, range in ipairs(ranges) do
            if type(range) ~= "table" or not integer(range.lower) or not integer(range.upper)
                or range.lower > range.upper or not nonEmpty(range.kind) then
                return nil, "invalid_range_" .. index
            end
            if previous_upper and range.lower <= previous_upper then
                return nil, "ranges_not_strictly_ascending"
            end
            previous_upper = range.upper
            if dice >= range.lower and dice <= range.upper then return range, nil, "range" end
        end
    end
    return nil, "table_cell_missing"
end

-- 把查表结果转成统一返回；kind 语义与 engine/fire.lua 的单元格一致。
local function tableResult(cell, match, trace, fields)
    if cell.kind == "result" then
        local merged = fields or {}
        merged.cell = cell
        merged.code = cell.code
        merged.effects = cell.effects
        return result("result", nil, trace, merged)
    end
    if cell.kind == "no_effect" then
        local merged = fields or {}
        merged.cell = cell
        merged.code = cell.code
        return result("ok", "no_effect", trace, merged)
    end
    if cell.kind == "blank" then
        local merged = fields or {}
        merged.cell = cell
        return result("none", "table_blank", trace, merged)
    end
    return result("invalid", "unknown_table_cell_kind", trace, { cell = cell, match = match })
end

local function tableTrace(table_data, match, dice, clause)
    return {
        table_id = type(table_data) == "table" and table_data.id or nil,
        table_version = type(table_data) == "table" and table_data.version or nil,
        match = match,
        dice = dice,
        clause = clause
    }
end

-- ---------------------------------------------------------------------------
-- 18.1–18.2 挂车与放列
-- ---------------------------------------------------------------------------

-- spec = { unit, kind, state = "limbered"|"deployed", action = "fire"|"limber"|"deploy"|"move", has_ammo = bool }
-- 只判定可射击性；牵引／放列的 MP 费用由调用方（移动模块）扣，本模块不代替移动规则。
function M.state(spec)
    local trace = { clause = { "18.1", "18.2" } }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if spec.kind ~= nil and spec.kind ~= "artillery" then
        return result("invalid", "not_an_artillery_unit", trace, { kind = spec.kind })
    end
    if spec.state == nil then return result("missing", "artillery_state_missing", trace) end
    if not STATES[spec.state] then
        return result("invalid", "unknown_artillery_state", trace, { state = spec.state })
    end
    local action = spec.action or "fire"
    if action ~= "fire" and action ~= "limber" and action ~= "deploy" and action ~= "move" then
        return result("invalid", "unknown_artillery_action", trace, { action = action })
    end
    if action == "fire" and spec.has_ammo == nil then
        -- 15.5.5：炮兵须有弹药补给才能进行任何火力战；缺证据显式报缺，不当作有弹。
        return result("missing", "has_ammo_missing", trace, { state = spec.state, action = action })
    end
    local can_fire, reason, rule, prompts = false, nil, nil, {}
    if spec.state == "limbered" then
        reason, rule = "limbered_artillery_cannot_fire", "18.2"
        prompts[#prompts + 1] = "artillery_limbered"
    elseif spec.has_ammo == false then
        reason, rule = "artillery_has_no_ammo", "15.5.5"
        prompts[#prompts + 1] = "artillery_no_ammo_supply"
    else
        can_fire = true
    end
    local status = "ok"
    if not can_fire and reason then status = "none" end
    return result(status, reason, trace, {
        unit = spec.unit, state = spec.state, action = action, can_fire = can_fire,
        rule = rule, prompts = prompts
    })
end

-- ---------------------------------------------------------------------------
-- 18.7 射程段（转发给 shooting.range，不重写边界判定）
-- ---------------------------------------------------------------------------

-- spec = { ranges = { short = n, medium = n, long = n }, distance = n }
-- shooting 模块缺注入时显式 missing，不用本地近似值顶替。
function M.band(spec)
    local trace = { clause = "18.7" }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if type(shooting) ~= "table" or type(shooting.range) ~= "function" then
        return result("missing", "shooting_module_not_injected", trace, { delegate = "shooting.range" })
    end
    local out = shooting.range(spec)
    if type(out) ~= "table" then
        return result("missing", "shooting_range_returned_no_result", trace, { delegate = "shooting.range" })
    end
    out.trace = out.trace or {}
    out.trace.clause = "18.7"
    out.trace.delegated_to = "shooting.range"
    if out.status == "ok" then out.rule = "18.7" end
    return out
end

-- ---------------------------------------------------------------------------
-- 18.3–18.5 合射条件、同格步炮、可用次数
-- ---------------------------------------------------------------------------

-- spec = {
--   target = { hex = "h9", kind = "infantry" },
--   ranges = { short = 2, medium = 5, long = 8 },
--   guns = { { unit = "g1", kind = "artillery", state = "deployed", has_ammo = true,
--              distance = 4, printed_fire = 12, los = true }, ... },
--   cooperating = { { unit = "i1", kind = "infantry", strength = 6, hex = "h9" }, ... }
-- }
-- 18.5.1：将领的炮兵加成值。取值可以是布尔 true（旧式：只表示资格成立、
-- 数值未核定，不得推出任何骰点修正）或正整数（印面 artilleryMod 原值）。
local function bonusValue(commander)
    if type(commander) ~= "table" then return nil end
    local v = commander.artillery_bonus
    if type(v) == "number" and v % 1 == 0 and v > 0 then return v end
    return nil
end

local function hasArtilleryBonus(commander)
    if type(commander) ~= "table" then return false end
    return commander.artillery_bonus == true or bonusValue(commander) ~= nil
end

-- 只判「哪些炮连可以并进同一次攻击」与火力合计；比率选列仍由 engine/fire.lua 做。
function M.combine(spec)
    local trace = { clause = { "18.3", "18.4", "18.5", "15.7.1" } }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if type(spec.guns) ~= "table" or #spec.guns == 0 then
        return result("missing", "guns_missing", trace)
    end
    if type(spec.target) ~= "table" or not nonEmpty(spec.target.hex) then
        return result("missing", "target_hex_missing", trace)
    end
    local eligible, excluded, missing_fields, firepower_total = {}, {}, {}, 0
    local firepower_known = true
    for index, gun in ipairs(spec.guns) do
        if type(gun) ~= "table" then
            return result("invalid", "gun_must_be_a_table", trace, { index = index })
        end
        if not nonEmpty(gun.unit) then
            return result("missing", "gun_unit_missing", trace, { index = index })
        end
        if gun.kind ~= nil and gun.kind ~= "artillery" then
            excluded[#excluded + 1] = { unit = gun.unit, reason = "not_artillery", clause = "18.3" }
        elseif gun.state == nil then
            missing_fields[#missing_fields + 1] = { unit = gun.unit, field = "state" }
        elseif not STATES[gun.state] then
            return result("invalid", "unknown_artillery_state", trace, { unit = gun.unit, state = gun.state })
        elseif gun.state == "limbered" then
            excluded[#excluded + 1] = { unit = gun.unit, reason = "limbered_artillery_cannot_fire", clause = "18.2" }
        elseif gun.has_ammo == nil then
            missing_fields[#missing_fields + 1] = { unit = gun.unit, field = "has_ammo" }
        elseif gun.has_ammo == false then
            excluded[#excluded + 1] = { unit = gun.unit, reason = "artillery_has_no_ammo", clause = "15.5.5" }
        elseif gun.los == false then
            -- 15.5.1：须对不相邻目标拥有 LOS；LOS 由选择行动的一方判定，通规只服从传入结论。
            excluded[#excluded + 1] = { unit = gun.unit, reason = "no_los", clause = "15.5.1" }
        else
            if gun.distance == nil then
                missing_fields[#missing_fields + 1] = { unit = gun.unit, field = "distance" }
            else
                if not integer(gun.distance) or gun.distance < 0 then
                    return result("invalid", "gun_distance_must_be_a_non_negative_integer",
                        trace, { unit = gun.unit, distance = gun.distance })
                end
                if type(spec.ranges) == "table" and integer(spec.ranges.long) and gun.distance > spec.ranges.long then
                    excluded[#excluded + 1] = { unit = gun.unit, reason = "out_of_range", clause = "18.3" }
                else
                    local entry = { unit = gun.unit, printed_fire = gun.printed_fire, distance = gun.distance }
                    if gun.caliber ~= nil then entry.caliber = gun.caliber end
                    -- 18.5：给射击格才能判「异格合射」资格；缺省即按同格处理（旧行为不变）。
                    if gun.hex ~= nil then entry.hex = gun.hex end
                    if gun.printed_fire == nil then
                        -- 缺印刷火力值就不能合计，显式报缺；不当作 0 火力。
                        missing_fields[#missing_fields + 1] = { unit = gun.unit, field = "printed_fire" }
                        firepower_known = false
                    else
                        firepower_total = firepower_total + gun.printed_fire
                    end
                    if type(shooting) == "table" and type(shooting.range) == "function"
                        and type(spec.ranges) == "table" then
                        local band = shooting.range({ ranges = spec.ranges, distance = gun.distance })
                        if band.status == "ok" then
                            entry.band = band.band
                        else
                            entry.band = nil
                            entry.band_status = band.status
                            entry.band_reason = band.reason
                        end
                    end
                    eligible[#eligible + 1] = entry
                end
            end
        end
    end
    local bands, uniform_band = {}, true
    for _, entry in ipairs(eligible) do
        if entry.band then
            local seen = false
            for _, known in ipairs(bands) do if known == entry.band then seen = true end end
            if not seen then bands[#bands + 1] = entry.band end
        end
    end
    if #bands > 1 then uniform_band = false end
    -- 15.7.1 第 4 项：与炮兵同格的步兵按自己的行单独结算，不并入炮兵这次合射。
    local same_hex = {}
    if type(spec.cooperating) == "table" then
        for _, unit in ipairs(spec.cooperating) do
            if type(unit) ~= "table" then
                return result("invalid", "cooperating_unit_must_be_a_table", trace)
            end
            if not nonEmpty(unit.unit) then
                return result("missing", "cooperating_unit_id_missing", trace)
            end
            same_hex[#same_hex + 1] = {
                unit = unit.unit, kind = unit.kind, strength = unit.strength, hex = unit.hex,
                separate_attack = true, clause = "15.7.1"
            }
        end
    end
    -- 18.5 第 1–3 项：异格炮连能否并入同一次攻击。
    -- 同格合射的「同目标、同弹道路径」由调用方按 18.5 首段保证；核心只判异格资格。
    local cross_hex, hex_groups, hex_order, coordinated_by, general_hex = false, {}, {}, nil, nil
    local hex_units, no_hex_units = 0, {}
    for _, entry in ipairs(eligible) do
        if entry.hex == nil then
            no_hex_units[#no_hex_units + 1] = entry.unit
        else
            hex_units = hex_units + 1
        end
    end
    if hex_units > 0 and #no_hex_units > 0 then
        -- 一部分给了射击格、一部分没给：资格无从判定，显式报缺而不猜同格。
        return result("missing", "gun_hex_missing", trace, { units = no_hex_units, clause = "18.5" })
    end
    local commanders = type(spec.commanders) == "table" and spec.commanders or {}
    local general_hex, general_bonus, general_bonus_value = nil, false, nil
    if hex_units > 0 then
        for _, entry in ipairs(eligible) do
            if hex_groups[entry.hex] == nil then
                hex_groups[entry.hex] = {}
                hex_order[#hex_order + 1] = entry.hex
            end
            local group = hex_groups[entry.hex]
            group[#group + 1] = entry.unit
        end
        -- 18.5.1：将领的炮兵加成只修正最初目标那一掷，与合射因何获准无关；
        -- 只要射击格里确实有这么一位将领，就把它标出来，供跳弹阶段排除加成。
        for _, commander in ipairs(commanders) do
            if type(commander) == "table" and hex_groups[commander.hex] ~= nil
                and (hasArtilleryBonus(commander) or commander.special_artillery == true) then
                general_hex, general_bonus = commander.hex, true
                general_bonus_value = bonusValue(commander)
                break
            end
        end
    end
    if hex_units > 0 and #hex_order > 1 then
        cross_hex = true
        local adjacency = type(spec.adjacent) == "function" and spec.adjacent or nil
        if adjacency == nil then
            -- 邻接必须由调用方按地图注入；核心不推坐标、不猜相邻。
            return result("missing", "hex_adjacency_not_injected", trace, {
                hexes = hex_order, hex_groups = hex_groups, clause = "18.5"
            })
        end
        local all_adjacent, adjacent_to = true, {}
        for _, hex in ipairs(hex_order) do
            local adjacent = adjacency(hex, spec.target.hex) == true
            adjacent_to[#adjacent_to + 1] = { hex = hex, adjacent = adjacent }
            if not adjacent then all_adjacent = false end
        end
        if all_adjacent then
            -- 18.5 第 1 项：目标与所有射击单位相邻。
            coordinated_by = "adjacent_target"
        end
        if coordinated_by == nil and #hex_order == 2 and adjacency(hex_order[1], hex_order[2]) == true then
            -- 18.5 第 2 项：两个相邻且含炮兵的堆叠，其一有炮兵加成将领。
            for _, commander in ipairs(commanders) do
                if hasArtilleryBonus(commander)
                    and (commander.hex == hex_order[1] or commander.hex == hex_order[2]) then
                    coordinated_by, general_hex = "artillery_general", commander.hex
                    general_bonus, general_bonus_value = true, bonusValue(commander)
                    break
                end
            end
        end
        if coordinated_by == nil and #hex_order == 3 then
            -- 18.5 第 3 项：中央堆叠有特殊能力炮兵将领时，三格可并入同一次攻击。
            for _, commander in ipairs(commanders) do
                if type(commander) == "table" and commander.special_artillery == true
                    and hex_groups[commander.hex] ~= nil then
                    local others = {}
                    for _, hex in ipairs(hex_order) do
                        if hex ~= commander.hex then others[#others + 1] = hex end
                    end
                    if #others == 2 and adjacency(commander.hex, others[1]) == true
                        and adjacency(commander.hex, others[2]) == true then
                        coordinated_by, general_hex = "special_artillery_general", commander.hex
                        general_bonus, general_bonus_value = true, bonusValue(commander)
                        break
                    end
                end
            end
        end
        if coordinated_by == nil then
            -- 18.5：无上述资格者不得合并为一次攻击，且不给出跨格合计。
            return result("invalid", "cross_hex_combination_not_allowed", trace, {
                hexes = hex_order, hex_groups = hex_groups, adjacent_to = adjacent_to, clause = "18.5"
            })
        end
    end
    if #missing_fields > 0 then
        -- 数据不全时不给出合计，避免把未知火力当 0。
        return result("missing", "gun_fields_missing", trace, {
            eligible = eligible, excluded = excluded, missing_fields = missing_fields,
            same_hex = same_hex, bands = bands, uniform_band = uniform_band,
            cross_hex = cross_hex, hex_groups = cross_hex and hex_groups or nil
        })
    end
    return result("ok", nil, trace, {
        eligible = eligible, excluded = excluded, missing_fields = missing_fields,
        combined = #eligible > 1, firepower_total = firepower_known and firepower_total or nil,
        bands = bands, uniform_band = uniform_band, same_hex = same_hex,
        cross_hex = cross_hex, hex_groups = cross_hex and hex_groups or nil,
        coordinated_by = coordinated_by, general_hex = general_hex,
        -- 18.5.1：将领的炮兵加成只修正最初目标那一掷；后续跳弹（18.9）不再加。
        -- general_bonus_value 为印面加成原值；布尔式资格（true）不带数值时为 nil，
        -- 调用方不得把 nil 当成 0 去修正骰点。
        general_bonus_initial_only = general_bonus,
        general_bonus_excludes_ricochet = general_bonus,
        general_bonus_value = general_bonus_value,
        rule = "18.3-18.5"
    })
end

-- 18.5：可用射击次数（由专规按炮连／口径给出；用尽的炮连不再参射）。
-- spec = { guns = { { unit = "g1", shots_limit = 4, shots_used = 4 }, ... } }
function M.availableShots(spec)
    local trace = { clause = "18.5" }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if type(spec.guns) ~= "table" or #spec.guns == 0 then
        return result("missing", "guns_missing", trace)
    end
    local guns, missing_fields, total, exhausted_units = {}, {}, 0, {}
    for index, gun in ipairs(spec.guns) do
        if type(gun) ~= "table" or not nonEmpty(gun.unit) then
            return result("missing", "gun_unit_missing", trace, { index = index })
        end
        local limit_known = integer(gun.shots_limit) and gun.shots_limit >= 0
        local used_known = integer(gun.shots_used) and gun.shots_used >= 0
        if not limit_known then
            if gun.shots_limit == nil then
                missing_fields[#missing_fields + 1] = { unit = gun.unit, field = "shots_limit" }
            else
                return result("invalid", "shots_limit_must_be_a_non_negative_integer",
                    trace, { unit = gun.unit, shots_limit = gun.shots_limit })
            end
        end
        if not used_known then
            if gun.shots_used == nil then
                missing_fields[#missing_fields + 1] = { unit = gun.unit, field = "shots_used" }
            else
                return result("invalid", "shots_used_must_be_a_non_negative_integer",
                    trace, { unit = gun.unit, shots_used = gun.shots_used })
            end
        end
        if limit_known and used_known then
            if gun.shots_used > gun.shots_limit then
                return result("invalid", "shots_used_exceeds_limit", trace, {
                    unit = gun.unit, shots_limit = gun.shots_limit, shots_used = gun.shots_used
                })
            end
            local remaining = gun.shots_limit - gun.shots_used
            if remaining == 0 then exhausted_units[#exhausted_units + 1] = gun.unit end
            total = total + remaining
            guns[#guns + 1] = {
                unit = gun.unit, shots_limit = gun.shots_limit, shots_used = gun.shots_used,
                remaining = remaining, exhausted = remaining == 0
            }
        end
    end
    if #missing_fields > 0 then
        return result("missing", "shots_fields_missing", trace, { guns = guns, missing_fields = missing_fields })
    end
    return result("ok", nil, trace, {
        guns = guns, remaining_total = total,
        exhausted_units = exhausted_units,
        any_exhausted = #exhausted_units > 0,
        rule = "18.5"
    })
end

-- ---------------------------------------------------------------------------
-- 18.8／18.8.1／18.8.2 抵近右移两列
-- ---------------------------------------------------------------------------

-- spec = { artillery = true, target_adjacent = true, fire_kind = "...", disorder_by_resistance = bool }
-- 18.8.1 的机会射击分支已在 rules/opportunity.lua 实现；此处只给统一入口与条款标注，避免两处各算一次。
function M.adjacentShift(spec)
    local trace = { clause = { "18.8", "18.8.1", "18.8.2" },
        already_implemented = "opportunity.opportunityFire/defensiveFire (18.8.1)" }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if spec.artillery == nil then return result("missing", "artillery_participation_missing", trace) end
    if type(spec.artillery) ~= "boolean" then
        return result("invalid", "artillery_participation_must_be_boolean", trace, { artillery = spec.artillery })
    end
    if spec.target_adjacent == nil then return result("missing", "target_adjacency_missing", trace) end
    if type(spec.target_adjacent) ~= "boolean" then
        return result("invalid", "target_adjacency_must_be_boolean", trace, { target_adjacent = spec.target_adjacent })
    end
    if spec.fire_kind == nil then return result("missing", "fire_kind_missing", trace) end
    if not FIRE_KINDS[spec.fire_kind] then
        return result("invalid", "unknown_fire_kind", trace, { fire_kind = spec.fire_kind })
    end
    local shift, rule, reason = 0, nil, "shift_not_applicable"
    if spec.artillery and spec.target_adjacent then
        shift, rule = 2, "18.8"
        if spec.fire_kind == "opportunity" then rule = "18.8.1"
        elseif spec.fire_kind == "defensive" then rule = "18.8.2" end
        reason = nil
    elseif not spec.artillery then
        reason = "no_artillery_participating"
    else
        reason = "target_not_adjacent"
    end
    return result("ok", reason, trace, {
        column_shift = shift, rule = rule, fire_kind = spec.fire_kind,
        disorder_by_resistance = spec.disorder_by_resistance == true,
        disorder_does_not_cancel_shift = spec.fire_kind == "defensive"
    })
end

-- ---------------------------------------------------------------------------
-- 18.14 弹药与补给
-- ---------------------------------------------------------------------------

-- spec = {
--   gun = { unit, kind, state, nationality = "FR", caliber = "12", ammo_remaining = 2 },
--   has_ammo = true,
--   fire_kind = "offensive"|"defensive"|"opportunity",
--   supply = { source = "inherent" }
--           | { source = "caisson", distance = 3, max_distance = 5, nationality = "FR",
--               caliber = "12", route = { "h1", "h2" },
--               forbidden_edges = { "h1|h2" }, zoi_hexes = { "h2" } },
--   track_remaining = true
-- }
-- 18.14：火力战与防御射击各扣 1 点；机会射击不扣弹但仍须有补给（15.5.5、18.14）。
function M.ammo(spec)
    local trace = { clause = { "18.14", "15.5.5" } }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if type(spec.gun) ~= "table" or not nonEmpty(spec.gun.unit) then
        return result("missing", "gun_unit_missing", trace)
    end
    if spec.gun.kind ~= nil and spec.gun.kind ~= "artillery" then
        return result("invalid", "not_an_artillery_unit", trace, { kind = spec.gun.kind })
    end
    if spec.has_ammo == nil then return result("missing", "has_ammo_missing", trace) end
    if type(spec.has_ammo) ~= "boolean" then
        return result("invalid", "has_ammo_must_be_boolean", trace, { has_ammo = spec.has_ammo })
    end
    if not spec.has_ammo then
        return result("none", "artillery_has_no_ammo", trace, {
            ammo_spent = 0, exhausted = true, rule = "15.5.5",
            prompts = { "artillery_no_ammo_supply" }
        })
    end
    if spec.fire_kind == nil then return result("missing", "fire_kind_missing", trace) end
    if not FIRE_KINDS[spec.fire_kind] then
        return result("invalid", "unknown_fire_kind", trace, { fire_kind = spec.fire_kind })
    end
    local track = spec.track_remaining ~= false
    local function remainingValue()
        if not track then return nil, nil end
        if spec.gun.ammo_remaining == nil then return nil, "missing" end
        if not integer(spec.gun.ammo_remaining) or spec.gun.ammo_remaining < 0 then return nil, "invalid" end
        return spec.gun.ammo_remaining, nil
    end
    if spec.fire_kind == "opportunity" then
        -- 15.6／18.14：机会射击不消耗弹药（但仍须有补给，已在上面判定）。
        local known, problem = remainingValue()
        if problem == "missing" then
            return result("missing", "ammo_remaining_missing", trace, { unit = spec.gun.unit })
        end
        if problem == "invalid" then
            return result("invalid", "ammo_remaining_must_be_a_non_negative_integer",
                trace, { unit = spec.gun.unit, ammo_remaining = spec.gun.ammo_remaining })
        end
        return result("ok", "opportunity_fire_consumes_no_ammo", trace, {
            ammo_spent = 0, rule = "18.14",
            remaining = known, supply_checked = false
        })
    end
    local supply = spec.supply
    if type(supply) ~= "table" then return result("missing", "supply_missing", trace, { unit = spec.gun.unit }) end
    if supply.source == nil then return result("missing", "supply_source_missing", trace, { unit = spec.gun.unit }) end
    if not SUPPLY_SOURCES[supply.source] then
        return result("invalid", "unknown_supply_source", trace, { source = supply.source })
    end
    local supply_trace = {
        source = supply.source, distance = supply.distance, max_distance = supply.max_distance,
        nationality = supply.nationality, caliber = supply.caliber,
        route = supply.route, forbidden_edges = supply.forbidden_edges, zoi_hexes = supply.zoi_hexes
    }
    if supply.source == "caisson" then
        -- 弹药车（AAW）补给：距离、国籍、口径、路线、禁行边与 ZOI 逐项核验，缺一项显式报缺。
        if not integer(supply.distance) or supply.distance < 0 then
            if supply.distance == nil then return result("missing", "supply_distance_missing", trace, { supply = supply_trace }) end
            return result("invalid", "supply_distance_must_be_a_non_negative_integer", trace, { distance = supply.distance })
        end
        if not integer(supply.max_distance) or supply.max_distance < 0 then
            if supply.max_distance == nil then return result("missing", "supply_max_distance_missing", trace, { supply = supply_trace }) end
            return result("invalid", "supply_max_distance_must_be_a_non_negative_integer", trace, { max_distance = supply.max_distance })
        end
        if supply.distance > supply.max_distance then
            return result("none", "supply_out_of_range", trace, {
                supply = supply_trace, distance = supply.distance, max_distance = supply.max_distance
            })
        end
        if not nonEmpty(supply.nationality) then return result("missing", "supply_nationality_missing", trace, { supply = supply_trace }) end
        if not nonEmpty(supply.caliber) then return result("missing", "supply_caliber_missing", trace, { supply = supply_trace }) end
        if nonEmpty(spec.gun.nationality) and spec.gun.nationality ~= supply.nationality then
            return result("none", "supply_nationality_mismatch", trace, {
                gun_nationality = spec.gun.nationality, supply_nationality = supply.nationality
            })
        end
        if nonEmpty(spec.gun.caliber) and spec.gun.caliber ~= supply.caliber then
            return result("none", "supply_caliber_mismatch", trace, {
                gun_caliber = spec.gun.caliber, supply_caliber = supply.caliber
            })
        end
        if type(supply.route) ~= "table" or #supply.route < 2 then
            return result("missing", "supply_route_missing", trace, { supply = supply_trace })
        end
        local function edge(a, b)
            return (nonEmpty(a) and nonEmpty(b)) and (a .. "|" .. b) or nil
        end
        if type(supply.forbidden_edges) == "table" then
            for index = 1, #supply.route - 1 do
                local from, to = supply.route[index], supply.route[index + 1]
                if not nonEmpty(from) or not nonEmpty(to) then
                    return result("missing", "supply_route_hex_missing", trace, { index = index })
                end
                for _, forbidden in ipairs(supply.forbidden_edges) do
                    if forbidden == edge(from, to) or forbidden == edge(to, from) then
                        return result("none", "supply_route_crosses_forbidden_edge", trace, {
                            from = from, to = to, edge = forbidden
                        })
                    end
                end
            end
        end
        if type(supply.zoi_hexes) == "table" then
            for _, hex in ipairs(supply.route) do
                for _, zoi in ipairs(supply.zoi_hexes) do
                    if hex == zoi then
                        return result("none", "supply_route_crosses_zoi", trace, { hex = hex })
                    end
                end
            end
        end
    end
    local spent, remaining, overdraw, shortfall = 1, nil, false, 0
    if track then
        local known, problem = remainingValue()
        if problem == "missing" then
            return result("missing", "ammo_remaining_missing", trace, { unit = spec.gun.unit })
        end
        if problem == "invalid" then
            return result("invalid", "ammo_remaining_must_be_a_non_negative_integer",
                trace, { unit = spec.gun.unit, ammo_remaining = spec.gun.ammo_remaining })
        end
        if known < spent then
            return result("incomplete", "ammo_insufficient", trace, {
                ammo_spent = spent, remaining = known,
                shortfall = spent - known, supply = supply_trace
            })
        end
        remaining = known - spent
        if remaining < 0 then overdraw, remaining = true, 0 end
    end
    return result("ok", nil, trace, {
        ammo_spent = spent, remaining = remaining, exhausted = remaining == 0 or overdraw,
        overdraw = overdraw, shortfall = shortfall, supply = supply_trace, rule = "18.14"
    })
end

-- ---------------------------------------------------------------------------
-- 18.14.3 弹药再补给（单骰）
-- ---------------------------------------------------------------------------

-- spec = { die = 1–6, gun = {...}, table = ..., condition = "...", success_dice = { 5, 6 } }
-- 成功骰点由注入表（cells／rows，命中该骰即为成功；行内写 resupplied = false 可显式否定）或
-- 调用方给出的 success_dice 列表决定。通规不写死具体成功点数（原表 status = transcribed_needs_proofread）。
function M.resupply(spec)
    local trace = { clause = "18.14.3", single_die = true }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if spec.die == nil then return result("missing", "die_missing", trace) end
    if not valid_die6(spec.die) then
        return result("invalid", "die_must_be_a_single_d6", trace, { die = spec.die })
    end
    if spec.gun ~= nil and (type(spec.gun) ~= "table" or not nonEmpty(spec.gun.unit)) then
        return result("missing", "gun_unit_missing", trace)
    end
    if type(spec.success_dice) == "table" then
        local resupplied = false
        for index, value in ipairs(spec.success_dice) do
            if not valid_die6(value) then
                return result("invalid", "success_dice_must_be_single_d6s", trace, { index = index, die = value })
            end
            if value == spec.die then resupplied = true end
        end
        return result("ok", resupplied and "resupplied" or "resupply_failed", trace, {
            resupplied = resupplied, die = spec.die, source = "caller_success_dice", gun = spec.gun, rule = "18.14.3"
        })
    end
    local cell, reason, match = lookupTable(spec.table, spec.die, { condition = spec.condition })
    if not cell then
        if reason == "table_missing" or reason == "table_has_no_cells" then
            return result("missing", reason, trace, { delegate_table = "artillery_ammo_resupply_dice" })
        end
        return result("missing", reason, trace, { die = spec.die })
    end
    local resupplied = cell.resupplied
    if resupplied == nil then resupplied = cell.kind == "result" end
    if type(resupplied) ~= "boolean" then
        return result("missing", "resupply_outcome_missing", trace, { cell = cell })
    end
    return result("ok", resupplied and "resupplied" or "resupply_failed",
        tableTrace(spec.table, match, spec.die, "18.14.3"), {
        resupplied = resupplied, die = spec.die, cell = cell, source = "table", gun = spec.gun, rule = "18.14.3"
    })
end

-- ---------------------------------------------------------------------------
-- 18.6 反炮兵（自然骰，不应用骰移）
-- ---------------------------------------------------------------------------

-- spec = { table = { id, version, cells = { ["65"] = { kind = "result", code = "...", effects = {} } } },
--          dice = 65, target = {...} }
-- 「以自然骰检查爆炸」：本接口只认自然骰，不接受骰移；要改骰点请调用方自行算好再传入。
function M.counterBattery(spec)
    local trace = { clause = "18.6", natural_roll_only = true }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if spec.dice == nil then return result("missing", "dice_missing", trace) end
    if not valid_die(spec.dice) then
        return result("invalid", "dice_must_be_an_ordered_2d6", trace, { dice = spec.dice })
    end
    if spec.dice_shift ~= nil then
        -- 18.6 明文以自然骰检查，传入骰移即拒绝，避免静默改变结果。
        return result("invalid", "counter_battery_uses_natural_dice_only", trace, { dice_shift = spec.dice_shift })
    end
    local cell, reason, match = lookupTable(spec.table, spec.dice, nil)
    if not cell then
        if reason == "table_missing" or reason == "table_has_no_cells" then
            return result("missing", reason, trace, { delegate_table = "artillery_counter_battery" })
        end
        return result("missing", reason, trace, { dice = spec.dice })
    end
    local fields = {
        dice = spec.dice, target = spec.target, natural_high = spec.dice == 65 or spec.dice == 66
    }
    return tableResult(cell, match, tableTrace(spec.table, match, spec.dice, "18.6"), fields)
end

-- ---------------------------------------------------------------------------
-- 18.9 跳弹
-- ---------------------------------------------------------------------------

-- spec = {
--   trajectory = { { hex = "h1", terrain = "...", stops_ricochet = false }, { hex = "h2" }, ... },
--   distance_start = 4,                        -- 炮到弹道第一格的距离；后续格按序号递增
--   ranges = { short = 2, medium = 5, long = 8 },
--   guns = { { unit = "g1", state = "deployed", has_ammo = true } },
--   has_ammo = true,
--   recompute = function(hex_entry, index, ctx) -> { status, ... }   -- 由调用方接到 shooting/fire/casualty
-- }
-- 跳弹的核心约束：逐格重算，但**同一条弹道只扣一次弹药**；阻断格之后的格子不再延伸。
function M.ricochet(spec)
    local trace = { clause = "18.9", single_charge = true }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if spec.has_ammo == nil then return result("missing", "has_ammo_missing", trace) end
    if type(spec.has_ammo) ~= "boolean" then
        return result("invalid", "has_ammo_must_be_boolean", trace, { has_ammo = spec.has_ammo })
    end
    if not spec.has_ammo then
        return result("none", "artillery_has_no_ammo", trace, { ammo_deducted = 0, rule = "15.5.5" })
    end
    if type(spec.trajectory) ~= "table" or #spec.trajectory == 0 then
        return result("missing", "trajectory_missing", trace)
    end
    if type(spec.recompute) ~= "function" then
        -- 逐格重算射程、地形、火力与伤亡要用的表与算程由调用方注入，本模块不复制。
        return result("missing", "recompute_not_injected", trace, { delegate = "shooting.resolveAttack/fire.resolve" })
    end
    if spec.distance_start == nil then return result("missing", "distance_start_missing", trace) end
    if not integer(spec.distance_start) or spec.distance_start < 0 then
        return result("invalid", "distance_start_must_be_a_non_negative_integer",
            trace, { distance_start = spec.distance_start })
    end
    local results, unresolved, skipped, stopped = {}, {}, {}, false
    for index, hex_entry in ipairs(spec.trajectory) do
        if type(hex_entry) ~= "table" or not nonEmpty(hex_entry.hex) then
            return result("missing", "trajectory_hex_missing", trace, { index = index })
        end
        if stopped then
            skipped[#skipped + 1] = { hex = hex_entry.hex, index = index, reason = "trajectory_stopped" }
        else
            local distance = spec.distance_start + index - 1
            local band_ctx
            if type(spec.ranges) == "table" and type(shooting) == "table" and type(shooting.range) == "function" then
                local band = shooting.range({ ranges = spec.ranges, distance = distance })
                band_ctx = { status = band.status, band = band.status == "ok" and band.band or nil,
                    reason = band.reason }
            end
            local ridge_targets = hex_entry.ridge_targets
            if ridge_targets ~= nil then
                -- 18.9.5：弹道路径与格脊重合时，对共用该格脊的两个格子各做一次火力攻击，
                -- 火力值减半（½）施加于这两个格子。两格各自的单位／表数据由调用方按格给出，
                -- 核心只负责把同一条弹道的两次攻击都按 ½ 火力下达，且仍只扣一次弹（18.9.6）。
                if type(ridge_targets) ~= "table" or #ridge_targets ~= 2 then
                    return result("invalid", "ridge_targets_must_hold_two_hexes", trace, { index = index })
                end
                local ridge_hexes = {}
                for ridge_index = 1, 2 do
                    local sub = ridge_targets[ridge_index]
                    if type(sub) ~= "table" or not nonEmpty(sub.hex) then
                        return result("missing", "ridge_target_hex_missing", trace,
                            { index = index, ridge_index = ridge_index })
                    end
                    ridge_hexes[ridge_index] = sub.hex
                end
                if ridge_hexes[1] == ridge_hexes[2] then
                    return result("invalid", "ridge_targets_must_be_two_distinct_hexes", trace, { index = index })
                end
                for ridge_index = 1, 2 do
                    local sub = ridge_targets[ridge_index]
                    local ctx = {
                        index = index, hex = sub.hex, distance = distance,
                        -- 18.9.6：同一条弹道只扣一次弹，格脊的两格同属这一次射击，故只有第一格记 1。
                        ammo_spent = (index == 1 and ridge_index == 1) and 1 or 0,
                        single_charge = true, clause = "18.9.5",
                        ridge = true, ridge_index = ridge_index, ridge_hexes = ridge_hexes,
                        ridge_peer = ridge_hexes[ridge_index == 1 and 2 or 1], half_firepower = true
                    }
                    if band_ctx then
                        if band_ctx.band ~= nil then ctx.band = band_ctx.band else
                            ctx.band_status, ctx.band_reason = band_ctx.status, band_ctx.reason
                        end
                    end
                    local out = spec.recompute(sub, index, ctx)
                    if type(out) ~= "table" then
                        unresolved[#unresolved + 1] = { hex = sub.hex, index = index,
                            ridge_index = ridge_index, reason = "recompute_returned_no_result" }
                    elseif out.status == "missing" or out.status == "incomplete" or out.status == "invalid" then
                        unresolved[#unresolved + 1] = { hex = sub.hex, index = index,
                            ridge_index = ridge_index, status = out.status, reason = out.reason }
                    else
                        out.index, out.hex, out.distance = index, sub.hex, distance
                        out.ammo_spent = ctx.ammo_spent
                        out.ridge, out.ridge_index, out.ridge_hexes = true, ridge_index, ridge_hexes
                        out.half_firepower = true
                        results[#results + 1] = out
                    end
                end
            else
                local ctx = {
                    index = index, hex = hex_entry.hex, distance = distance,
                    ammo_spent = index == 1 and 1 or 0, single_charge = true, clause = "18.9"
                }
                if band_ctx then
                    if band_ctx.band ~= nil then ctx.band = band_ctx.band else
                        ctx.band_status, ctx.band_reason = band_ctx.status, band_ctx.reason
                    end
                end
                local out = spec.recompute(hex_entry, index, ctx)
                if type(out) ~= "table" then
                    unresolved[#unresolved + 1] = { hex = hex_entry.hex, index = index, reason = "recompute_returned_no_result" }
                elseif out.status == "missing" or out.status == "incomplete" or out.status == "invalid" then
                    unresolved[#unresolved + 1] = {
                        hex = hex_entry.hex, index = index, status = out.status, reason = out.reason
                    }
                else
                    out.index, out.hex, out.distance = index, hex_entry.hex, distance
                    out.ammo_spent = ctx.ammo_spent
                    results[#results + 1] = out
                end
            end
            if hex_entry.stops_ricochet == true then stopped = true end
        end
    end
    -- 一条弹道只扣一次弹：扣弹发生在第一格，后续格 ammo_spent = 0。
    local status = #unresolved > 0 and "incomplete" or "ok"
    return result(status, #unresolved > 0 and "some_trajectory_hexes_unresolved" or nil, trace, {
        ammo_deducted = 1, ammo_spent = 1, single_charge = true,
        targets = results, unresolved = unresolved, skipped = skipped,
        stopped_at = stopped and #results or nil, rule = "18.9"
    })
end

-- 18.9：默认的逐格重算回调（用法 `M.ricochet({ ..., recompute = M.ricochetRecompute })`）。
-- 把每一格接回 engine/fire.lua 的选列与查表（15.4 的唯一实现，本模块不复制），
-- 并在调用方给了 `hex_entry.attack` 时把伤亡交 casualty.lua 的 allocate（17.1／17.1.1.1）。
-- 逐格数据仍由调用方给，本模块只按 `hex_entry` 读，不猜：
--   hex_entry = { hex, terrain, stops_ricochet,
--                 empty／occupied／units 之一显式声明「本格无单位」,
--                 target = { firepower, defense, dice, table, column_shift?, dice_shift?, stack? },
--                 attack = { event, kind, cause?, band? }  -- 给了才落损，band 缺省取 ctx.band }
-- ctx 由 M.ricochet 填好（index、hex、distance、band（注入了 ranges 才有）、ammo_spent）。
function M.ricochetRecompute(hex_entry, index, ctx)
    local trace = { clause = "18.9", index = index,
        hex = type(hex_entry) == "table" and hex_entry.hex or nil }
    if type(hex_entry) ~= "table" then return result("invalid", "hex_entry_must_be_a_table", trace) end
    if ctx ~= nil and type(ctx) ~= "table" then return result("invalid", "ctx_must_be_a_table", trace) end
    local ctx_band = type(ctx) == "table" and ctx.band or nil
    local empty = hex_entry.empty == true or hex_entry.occupied == false
        or (type(hex_entry.units) == "table" and #hex_entry.units == 0)
    if hex_entry.stops_ricochet == true and hex_entry.target == nil then
        -- 阻断地形的格且本格无目标：弹道到此为止，本格不产生火力结果；
        -- 后续格由 M.ricochet 记进 skipped / trajectory_stopped。
        return result("none", "ricochet_stopped_by_terrain", trace, { trajectory_stops = true, clause = "18.9" })
    end
    if hex_entry.target == nil then
        if empty then
            return result("ok", "no_target_in_hex", trace, { empty_hex = true, losses = 0, clause = "18.9" })
        end
        -- 「本格明确无单位」与「有无单位未知」分开（T21）：未知不当作 0 损失。
        return result("missing", "target_or_empty_hex_missing", trace)
    end
    local target = hex_entry.target
    if type(target.firepower) ~= "number" then return result("missing", "firepower_missing", trace) end
    if type(target.defense) ~= "number" then return result("missing", "defense_missing", trace) end
    if target.dice == nil then return result("missing", "dice_missing", trace) end
    if type(target.table) ~= "table" then return result("missing", "table_missing", trace) end
    -- 18.9.5：格脊格的火力值减半。engine/fire.lua 的选列按比例比较，允许非整数火力，
    -- 故此处不取整，直接把 ½ 值交给同一张表，避免在半值上另造一张表或另行舍入。
    local firepower = target.firepower
    local half_firepower = type(ctx) == "table" and ctx.half_firepower == true
    if half_firepower then firepower = firepower / 2 end
    local out = fire.resolve({
        firepower = firepower, defense = target.defense,
        column_shift = target.column_shift or 0, dice = target.dice,
        dice_shift = target.dice_shift or 0, table = target.table
    })
    local fields = { fire_status = out.status, result_code = out.result_code, effects = out.effects,
        losses = 0, band = ctx_band, fire_trace = out.trace, clause = half_firepower and "18.9.5" or "18.9",
        firepower_used = firepower, printed_firepower = target.firepower }
    if half_firepower then
        fields.half_firepower = true
        fields.ridge = true
        fields.ridge_hexes = type(ctx) == "table" and ctx.ridge_hexes or nil
        fields.ridge_peer = type(ctx) == "table" and ctx.ridge_peer or nil
    end
    if out.status == "result" then
        if type(out.effects) ~= "table" or out.effects.losses == nil then
            return result("missing", "effects_losses_missing", trace, fields)
        end
        fields.losses = out.effects.losses
    elseif out.status ~= "no_loss" and out.status ~= "blank" then
        local status = out.status
        if status ~= "missing" and status ~= "invalid" and status ~= "incomplete" then status = "missing" end
        return result(status, out.reason, trace, fields)
    end
    if hex_entry.attack ~= nil then
        if type(hex_entry.attack) ~= "table" then return result("invalid", "attack_must_be_a_table", trace) end
        if type(casualty) ~= "table" or type(casualty.allocate) ~= "function" then
            return result("missing", "casualty_module_not_injected", trace, { delegate = "casualty.allocate" })
        end
        if fields.losses > 0 then
            -- 17.1.1.1：炮兵的中／远距攻击损失要按 `attack.band` 均匀分配。
            local allocated = casualty.allocate({
                event = hex_entry.attack.event, cause = hex_entry.attack.cause or "fire_combat",
                losses = fields.losses,
                attack = { kind = hex_entry.attack.kind,
                    band = hex_entry.attack.band ~= nil and hex_entry.attack.band or ctx_band },
                stack = target.stack
            })
            if type(allocated) ~= "table" then
                return result("missing", "casualty_returned_no_result", trace, fields)
            end
            fields.casualty = allocated
            fields.casualty_status = allocated.status
            if allocated.status == "incomplete" then
                return result("incomplete", allocated.reason, trace, fields)
            end
            if allocated.status ~= "ok" then
                local status = allocated.status == "invalid" and "invalid" or "missing"
                return result(status, allocated.reason, trace, fields)
            end
        else
            fields.casualty = { status = "ok", reason = "no_losses", losses = {} }
            fields.casualty_status = "ok"
        end
    end
    return result("ok", nil, trace, fields)
end

-- ---------------------------------------------------------------------------
-- 18.11 毁炮（单个骰点）
-- ---------------------------------------------------------------------------

-- spec = { table = { id, version, cells = { ["3"] = { kind = "result", code = "destroyed" } } },
--          die = 3, gun = { unit, kind, state, crew = ... }, condition = "..." }
-- 18.12 的刺塞火炮表以 condition（如步兵突击／骑兵冲锋）分行，行式表可用 condition 筛选。
function M.destroy(spec)
    local trace = { clause = { "18.11", "18.12" }, single_die = true }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    local die = spec.die
    if die == nil then return result("missing", "die_missing", trace) end
    if not valid_die6(die) then
        return result("invalid", "die_must_be_a_single_d6", trace, { die = die })
    end
    if type(spec.gun) ~= "table" or not nonEmpty(spec.gun.unit) then
        return result("missing", "gun_unit_missing", trace)
    end
    local cell, reason, match = lookupTable(spec.table, die, { condition = spec.condition })
    if not cell then
        if reason == "table_missing" or reason == "table_has_no_cells" then
            return result("missing", reason, trace, { delegate_table = "artillery_destroy" })
        end
        return result("missing", reason, trace, { die = die })
    end
    return tableResult(cell, match, tableTrace(spec.table, match, die, trace.clause), { die = die, gun = spec.gun })
end

-- ---------------------------------------------------------------------------
-- 18.13 志愿炮手（常规条文，非可选；前提由调用方传入证据）
-- ---------------------------------------------------------------------------

-- spec = {
--   gun = { unit, kind = "artillery", gunner_losses = 3 },   -- 可征召的炮兵伤亡点数
--   napoleon_present = true,        -- 拿破仑棋子在场（专规指定，通规只接受结论）
--   old_guard = true,               -- 该单位为专规指定的老近卫军
--   pool = { strength_points = 8 }, -- 可用于折算的步兵兵力点（证据由调用方给）
--   ratio = { strength_points_per_casualty = 2 }  -- 17.4 老近卫军损失减半 → 2 点兵力补 1 点炮兵伤亡
-- }
-- 缺「在场／身份／可征召伤亡数／可折算兵力」任一项即 missing，不用开关代替证据。
function M.volunteerGunners(spec)
    local trace = { clause = { "18.13", "17.4" }, optional = false }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if type(spec.gun) ~= "table" or not nonEmpty(spec.gun.unit) then
        return result("missing", "gun_unit_missing", trace)
    end
    if spec.napoleon_present == nil then return result("missing", "napoleon_presence_missing", trace) end
    if type(spec.napoleon_present) ~= "boolean" then
        return result("invalid", "napoleon_present_must_be_boolean", trace, { napoleon_present = spec.napoleon_present })
    end
    if spec.old_guard == nil then return result("missing", "old_guard_evidence_missing", trace) end
    if type(spec.old_guard) ~= "boolean" then
        return result("invalid", "old_guard_must_be_boolean", trace, { old_guard = spec.old_guard })
    end
    if not spec.napoleon_present then
        return result("none", "napoleon_not_present", trace, { applicable = false, clause = "18.13" })
    end
    if not spec.old_guard then
        return result("none", "not_old_guard_unit", trace, { applicable = false, clause = "18.13" })
    end
    if not integer(spec.gun.gunner_losses) or spec.gun.gunner_losses < 0 then
        if spec.gun.gunner_losses == nil then
            return result("missing", "gunner_losses_missing", trace, { unit = spec.gun.unit })
        end
        return result("invalid", "gunner_losses_must_be_a_non_negative_integer",
            trace, { gunner_losses = spec.gun.gunner_losses })
    end
    local per = 2
    if type(spec.ratio) == "table" and spec.ratio.strength_points_per_casualty ~= nil then
        if not integer(spec.ratio.strength_points_per_casualty) or spec.ratio.strength_points_per_casualty <= 0 then
            return result("invalid", "strength_points_per_casualty_must_be_a_positive_integer",
                trace, { ratio = spec.ratio.strength_points_per_casualty })
        end
        per = spec.ratio.strength_points_per_casualty
    end
    if type(spec.pool) ~= "table" or not integer(spec.pool.strength_points) or spec.pool.strength_points < 0 then
        if type(spec.pool) ~= "table" or spec.pool.strength_points == nil then
            return result("missing", "volunteer_strength_pool_missing", trace, { unit = spec.gun.unit })
        end
        return result("invalid", "strength_points_must_be_a_non_negative_integer",
            trace, { strength_points = spec.pool.strength_points })
    end
    local needed = spec.gun.gunner_losses * per
    if spec.pool.strength_points < needed then
        return result("incomplete", "insufficient_strength_points", trace, {
            applicable = true, casualties_restored = 0,
            strength_points_needed = needed, strength_points_available = spec.pool.strength_points,
            shortfall = needed - spec.pool.strength_points, ratio = per, clause = "18.13"
        })
    end
    return result("ok", nil, trace, {
        applicable = true, casualties_restored = spec.gun.gunner_losses,
        strength_points_spent = needed, strength_points_needed = needed,
        ratio = per, rule = "18.13", note = "17.4 老近卫军损失减半的倍数"
    })
end

-- ---------------------------------------------------------------------------
-- 18.15.2 榴弹炮分队（可选：散射与次级爆炸）
-- ---------------------------------------------------------------------------

-- spec = { opts = { optional = { howitzer = true } },
--          table = { id, version, cells = { ["41"] = { kind = "result", code = "drift", direction = "..", distance = 2 } } },
--          dice = 41, target = { hex = "h9" },
--          secondary = { table = ..., dice = 65 } -- 次级爆炸的骰点表（可缺，缺则显式报缺而不当 0）
--        }
function M.howitzer(spec)
    local trace = { clause = "18.15.2", optional_rule = "howitzer" }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    local parsed, optional = readOptions(spec.opts)
    if parsed.status ~= "ok" then return parsed end
    trace.explicit_off = parsed.explicit_off
    trace.frozen_optional = optional
    if not howitzerOn(optional) then
        return result("none", "optional_rule_not_enabled", trace, {
            optional_rule = "howitzer", default = "standard_flow", clause = "18.15.2"
        })
    end
    local scale = spec.dice_scale or "order_2d6"
    if DICE_SCALES[scale] == nil then
        return result("invalid", "unknown_dice_scale", trace, { dice_scale = spec.dice_scale })
    end
    trace.dice_scale = scale
    if spec.dice == nil then return result("missing", "dice_missing", trace) end
    if not DICE_SCALES[scale](spec.dice) then
        local reason = scale == "order_2d6" and "dice_must_be_an_ordered_2d6" or ("dice_out_of_scale_" .. scale)
        return result("invalid", reason, trace, { dice = spec.dice, dice_scale = scale })
    end
    local cell, reason, match = lookupTable(spec.table, spec.dice, {
        row_table = spec.row_table or "drift", condition = spec.condition
    })
    if not cell then
        if reason == "table_missing" or reason == "table_has_no_cells" then
            return result("missing", reason, trace, { delegate_table = "artillery_howitzer_drift" })
        end
        return result("missing", reason, trace, { dice = spec.dice })
    end
    local trace_out = tableTrace(spec.table, match, spec.dice, "18.15.2")
    trace_out.dice_scale = scale
    if cell.kind ~= "result" then
        return tableResult(cell, match, trace_out, { dice = spec.dice, target = spec.target })
    end
    -- 已转录的散射表不含方向（只有 drift_hexes）；方向由调用方给出时记为 caller，两者都缺才报缺。
    local direction, direction_source = cell.direction, "table"
    if not nonEmpty(direction) and nonEmpty(spec.direction) then
        direction, direction_source = spec.direction, "caller"
    end
    if not nonEmpty(direction) then
        return result("missing", "drift_direction_missing", trace_out, { cell = cell })
    end
    local distance = cell.distance
    if distance == nil and cell.drift_hexes ~= nil then distance = tonumber(cell.drift_hexes) end
    if distance == nil then return result("missing", "drift_distance_missing", trace_out, { cell = cell }) end
    if not integer(distance) or distance < 0 then
        return result("invalid", "drift_distance_must_be_a_non_negative_integer", trace_out, { distance = distance })
    end
    -- 次级爆炸：同一可选条文的一部分；没给表就显式报缺，不当作「无爆炸」。
    local secondary, secondary_status, secondary_reason = nil, "not_requested", nil
    if spec.secondary ~= nil then
        if type(spec.secondary) ~= "table" then
            return result("invalid", "secondary_must_be_a_table", trace_out)
        end
        if spec.secondary.dice == nil then
            secondary_status, secondary_reason = "missing", "secondary_dice_missing"
        elseif not valid_die(spec.secondary.dice) then
            return result("invalid", "secondary_dice_must_be_an_ordered_2d6", trace_out, { dice = spec.secondary.dice })
        else
            local cell2, reason2, match2 = lookupTable(spec.secondary.table, spec.secondary.dice,
                { condition = spec.condition })
            if not cell2 then
                secondary_status, secondary_reason = "missing", reason2
            else
                secondary_status = "result"
                secondary = { cell = cell2, code = cell2.code, effects = cell2.effects,
                    table_id = type(spec.secondary.table) == "table" and spec.secondary.table.id or nil,
                    match = match2, dice = spec.secondary.dice }
            end
        end
    end
    return result("result", nil, trace_out, {
        code = cell.code, effects = cell.effects, dice = spec.dice, target = spec.target,
        drift = { direction = direction, distance = distance, direction_source = direction_source,
            dice_scale = scale, cell = cell },
        scatter_hex = spec.target and spec.target.hex or nil,
        secondary_explosion = secondary, secondary_status = secondary_status,
        secondary_reason = secondary_reason, rule = "18.15.2"
    })
end

-- ---------------------------------------------------------------------------
-- 18.15.5 + 7.5.6 火灾
-- ---------------------------------------------------------------------------

-- spec = { attack = "howitzer", dice = 65 (自然骰), event_id = "e1",
--          target = { hex = "h9", terrain = "town"|"village", occupied = true|false|nil, units = {...} },
--          stack = {...} }  -- 需要士气检定时的堆叠（由调用方按 20.1 传给 morale）
function M.ignition(spec)
    local trace = { clause = { "18.15.5", "7.5.6" }, natural_roll_only = true }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if spec.attack == nil then return result("missing", "attack_kind_missing", trace) end
    if spec.attack ~= "howitzer" then
        return result("none", "only_howitzer_attacks_ignite", trace, { attack = spec.attack, clause = "18.15.5" })
    end
    if type(spec.target) ~= "table" or not nonEmpty(spec.target.hex) then
        return result("missing", "target_hex_missing", trace)
    end
    if spec.target.terrain == nil then return result("missing", "target_terrain_missing", trace) end
    if not nonEmpty(spec.target.terrain) then
        return result("invalid", "target_terrain_must_be_a_string", trace, { terrain = spec.target.terrain })
    end
    if spec.dice == nil then return result("missing", "dice_missing", trace) end
    if not valid_die(spec.dice) then
        return result("invalid", "dice_must_be_an_ordered_2d6", trace, { dice = spec.dice })
    end
    if spec.dice_shift ~= nil then
        return result("invalid", "ignition_uses_natural_dice_only", trace, { dice_shift = spec.dice_shift })
    end
    local hex = spec.target.hex
    -- 「空格起火也放标记」：不要求目标格有单位，units 缺失或为空都不算缺数据。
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
        -- 不重复叠加：已有起火标记时不再加标记，也不重复触发后果。
        return result("ok", "already_lit_no_stacking", trace, {
            ignited = false, duplicate = true, marker_added = false,
            fire_hexes = { hex }, dice = spec.dice, clause = "18.15.5"
        })
    end
    if not IGNITABLE_TERRAIN[spec.target.terrain] then
        return result("none", "terrain_not_ignitable", trace, {
            ignited = false, marker_added = false, target_terrain = spec.target.terrain, clause = "18.15.5"
        })
    end
    local lit = spec.dice == 65 or spec.dice == 66
    local fields = {
        dice = spec.dice, ignited = lit, marker_added = lit,
        marker = lit and { kind = "fire", hex = hex } or nil,
        fire_hexes = lit and { hex } or {},
        occupied = occupied, occupancy_unknown = occupancy_unknown,
        empty_hex_marked = lit and occupied == false,
        duplicate = false, rule = "18.15.5"
    }
    -- 起火后对格内堆叠的士气后果交 morale（20.1 合并同一事件），本模块不猜修正值。
    if lit and spec.event_id ~= nil then
        fields.morale_hook = {
            event_id = spec.event_id, cause = "fire", clause = "18.15.5",
            stack = spec.stack, modifier = "missing",
            note = "起火引起的混乱或溃退修正由专规/表给出，通规不推断数值"
        }
    end
    return result(lit and "result" or "ok", lit and "natural_65_or_66" or "dice_not_65_or_66", trace, fields)
end

-- spec = { event_id, morale_event = {...}, morale_input = { stack = {...}, dice = 66 },
--          hexes = { { hex = "h9", die = 5 }, ... }, roll_if_morale_fails = false }
-- 7.5.6：重整时先检定士气，再对每个起火格掷单骰，5 或 6 灭火。
function M.extinguish(spec)
    local trace = { clause = "7.5.6", morale_first = true }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if type(spec.hexes) ~= "table" or #spec.hexes == 0 then
        return result("missing", "fire_hexes_missing", trace)
    end
    local morale_result, morale_failed, hexes, missing_fields = nil, false, {}, {}
    if spec.morale_event ~= nil or spec.morale_input ~= nil then
        if type(morale) ~= "table" or type(morale.resolve) ~= "function" then
            return result("missing", "morale_module_not_injected", trace, { delegate = "morale.resolve" })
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
        if morale_result.status == "missing" or morale_result.status == "invalid" then
            return result(morale_result.status, morale_result.reason, trace, { morale = morale_result })
        end
        -- failed 是数组（失败单位 id 列表），按数组语义读；兼容 status／布尔两种历史形状。
        morale_failed = moraleFailed(morale_result)
    end
    local rolled = not (morale_failed and spec.roll_if_morale_fails ~= true)
    for index, entry in ipairs(spec.hexes) do
        if type(entry) ~= "table" or not nonEmpty(entry.hex) then
            return result("missing", "fire_hex_missing", trace, { index = index })
        end
        if not rolled then
            hexes[#hexes + 1] = { hex = entry.hex, extinguished = false, rolled = false,
                reason = "morale_failed", clause = "7.5.6" }
        elseif entry.die == nil then
            missing_fields[#missing_fields + 1] = { hex = entry.hex, field = "die" }
        elseif not valid_die6(entry.die) then
            return result("invalid", "die_must_be_a_single_d6", trace, { hex = entry.hex, die = entry.die })
        else
            local out = entry.die == 5 or entry.die == 6
            hexes[#hexes + 1] = { hex = entry.hex, die = entry.die, extinguished = out, rolled = true,
                reason = out and "die_5_or_6" or "die_below_5", clause = "7.5.6" }
        end
    end
    if #missing_fields > 0 and rolled then
        return result("missing", "fire_hex_die_missing", trace, {
            hexes = hexes, missing_fields = missing_fields, morale = morale_result
        })
    end
    local extinguished_hexes = {}
    for index = 1, #hexes do
        if hexes[index].extinguished then extinguished_hexes[#extinguished_hexes + 1] = hexes[index].hex end
    end
    return result("ok", nil, trace, {
        hexes = hexes, morale = morale_result, morale_checked = morale_result ~= nil,
        morale_failed = morale_failed, rolled = rolled,
        extinguished_hexes = extinguished_hexes,
        rule = "7.5.6"
    })
end

-- ---------------------------------------------------------------------------
-- 一次炮兵攻击的接口约定（planAttack）：把上面各步串成有序步骤；接线入口见文件末的
-- M.createPhase／M.resolveAttackPlan／M.endPhase（shooting）与 M.opportunityFire／M.defensiveFire
-- ---------------------------------------------------------------------------

-- spec = {
--   gun = { unit, kind = "artillery", state, has_ammo, ammo_remaining, distance,
--           printed_fire, nationality, caliber },
--   target = { hex, terrain, adjacent = true, kind = "infantry" },
--   ranges = { short, medium, long },
--   fire_kind = "offensive"|"defensive"|"opportunity",
--   supply = {...}, opts = { optional = { howitzer = true } },
--   howitzer = { dice = 41, table = ..., secondary = {...} }  -- 可选条文启用时才读
-- }
-- 本接口只产出「该注入哪些表、按哪些条款走、有哪些待办」，不选列、不查火力表、不落损：
-- 15.4 的比率选列与查表交 engine/fire.lua，损失交 casualty.lua，士气交 morale.lua。
function M.planAttack(spec)
    local trace = { clause = { "18.1", "18.2", "18.7", "18.8", "18.14", "18.15.2" } }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    local parsed, optional = readOptions(spec.opts)
    if parsed.status ~= "ok" then return parsed end
    trace.frozen_optional = optional
    trace.explicit_off = parsed.explicit_off
    if type(spec.gun) ~= "table" then return result("missing", "gun_missing", trace) end
    if type(spec.target) ~= "table" or not nonEmpty(spec.target.hex) then
        return result("missing", "target_hex_missing", trace)
    end
    local problems, steps = {}, {}
    local state_out = M.state({
        unit = spec.gun.unit, kind = spec.gun.kind, state = spec.gun.state,
        action = "fire", has_ammo = spec.gun.has_ammo
    })
    steps[#steps + 1] = { step = "state", clause = "18.1-18.2", status = state_out.status, reason = state_out.reason }
    if state_out.status ~= "ok" then
        problems[#problems + 1] = { step = "state", status = state_out.status, reason = state_out.reason }
    end
    local band_out = nil
    if type(spec.ranges) == "table" and spec.gun.distance ~= nil then
        band_out = M.band({ ranges = spec.ranges, distance = spec.gun.distance })
        steps[#steps + 1] = { step = "band", clause = "18.7", status = band_out.status, reason = band_out.reason }
        if band_out.status ~= "ok" then
            problems[#problems + 1] = { step = "band", status = band_out.status, reason = band_out.reason }
        end
    else
        band_out = result("missing", "ranges_or_distance_missing", { clause = "18.7" })
        steps[#steps + 1] = { step = "band", clause = "18.7", status = "missing", reason = "ranges_or_distance_missing" }
        problems[#problems + 1] = { step = "band", status = "missing", reason = "ranges_or_distance_missing" }
    end
    local shift_out = nil
    if spec.fire_kind ~= nil then
        shift_out = M.adjacentShift({
            artillery = true,
            target_adjacent = spec.target.adjacent == true,
            fire_kind = spec.fire_kind,
            disorder_by_resistance = spec.disorder_by_resistance
        })
        steps[#steps + 1] = { step = "adjacent_shift", clause = shift_out.trace.clause[1],
            status = shift_out.status, reason = shift_out.reason, column_shift = shift_out.column_shift }
        if shift_out.status ~= "ok" then
            problems[#problems + 1] = { step = "adjacent_shift", status = shift_out.status, reason = shift_out.reason }
        end
    else
        shift_out = result("missing", "fire_kind_missing", { clause = "18.8" })
        steps[#steps + 1] = { step = "adjacent_shift", clause = "18.8", status = "missing", reason = "fire_kind_missing" }
    end
    local ammo_out = M.ammo({
        gun = spec.gun, has_ammo = spec.gun.has_ammo, fire_kind = spec.fire_kind,
        supply = spec.supply, track_remaining = spec.track_remaining
    })
    steps[#steps + 1] = { step = "ammo", clause = "18.14", status = ammo_out.status, reason = ammo_out.reason,
        ammo_spent = ammo_out.ammo_spent }
    if ammo_out.status ~= "ok" then
        problems[#problems + 1] = { step = "ammo", status = ammo_out.status, reason = ammo_out.reason }
    end
    local howitzer_out = nil
    local howitzer_enabled, howitzer_requested = howitzerOn(optional), spec.howitzer ~= nil
    if howitzer_requested then
        -- 只有本次攻击显式要求榴弹炮模式时才去查散射表；规则开启本身不使计划残缺。
        howitzer_out = M.howitzer({
            opts = spec.opts,
            table = spec.howitzer.table,
            dice = spec.howitzer.dice,
            target = spec.target, secondary = spec.howitzer.secondary
        })
        steps[#steps + 1] = { step = "howitzer", clause = "18.15.2", status = howitzer_out.status,
            reason = howitzer_out.reason, optional = true, requested = true }
        if howitzer_out.status ~= "ok" and howitzer_out.status ~= "result"
            and howitzer_out.status ~= "none" then
            problems[#problems + 1] = { step = "howitzer", status = howitzer_out.status, reason = howitzer_out.reason }
        end
    else
        steps[#steps + 1] = { step = "howitzer", clause = "18.15.2", status = "none",
            reason = howitzer_enabled and "howitzer_not_requested_for_this_attack" or "optional_rule_not_enabled",
            optional = true, requested = false }
    end
    -- 表需求清单：只登记需要注入什么，选列与查表仍在 engine/fire.lua。
    local table_requirements = { "fire_table", "fire_value", "fire_defense", "density" }
    if howitzerOn(optional) then table_requirements[#table_requirements + 1] = "artillery_howitzer_drift" end
    local pending = { "ratio_column_via_engine_fire", "chart_lookup_via_engine_fire",
        "casualty_allocation_via_casualty_17_1_and_18_10_5" }
    if spec.target.terrain ~= nil then pending[#pending + 1] = "ignition_check_18_15_5_injected_table_none" end
    local status = "ok"
    local any_invalid, any_missing = false, false
    for _, problem in ipairs(problems) do
        if problem.status == "invalid" then any_invalid = true end
        if problem.status == "missing" then any_missing = true end
    end
    if any_invalid then status = "invalid" elseif any_missing then status = "missing" end
    return result(status, #problems > 0 and "some_attack_steps_unresolved" or nil, trace, {
        plan = {
            unit = spec.gun.unit, target_hex = spec.target.hex, fire_kind = spec.fire_kind,
            optional = optional, explicit_off = parsed.explicit_off,
            band = band_out.band, column_shift = shift_out and shift_out.column_shift or nil,
            ammo_spent = ammo_out.ammo_spent, remaining = ammo_out.remaining,
            howitzer_enabled = howitzer_enabled, howitzer_requested = howitzer_requested,
            howitzer_status = howitzer_requested and howitzer_out.status
                or (howitzer_enabled and "not_requested" or "disabled")
        },
        steps = steps, problems = problems,
        table_requirements = table_requirements, pending = pending,
        delegates = {
            ratio_and_lookup = "engine/fire.lua (15.4)",
            casualties = "rules/casualty.lua (17.1、17.1.1.1、18.10.5)",
            morale = "rules/morale.lua (20.1)",
            opportunity_fire = "rules/opportunity.lua (15.6、18.8.1、18.14)"
        },
        rule = "18.1-18.15"
    })
end

-- ---------------------------------------------------------------------------
-- 与 shooting／opportunity 环节的接线（薄转发；选列、列移与骰移仍只在 engine/fire.lua）
-- ---------------------------------------------------------------------------

-- 15.5：建立同时射击快照（shooting.create）。只转发并标注条款，不复制快照逻辑。
function M.createPhase(spec)
    if type(shooting) ~= "table" or type(shooting.create) ~= "function" then
        return result("missing", "shooting_module_not_injected",
            { clause = "15.5", delegate = "shooting.create" })
    end
    return shooting.create(spec)
end

-- 18.7／18.8／15.4：把 M.planAttack 的计划接到 shooting.resolveAttack。
-- spec = { plan = <planAttack 的返回或其 .plan>、phase、shooter_hex、shooter_side、dice、
--          shooter_unit?、target_hex?（缺省取 plan.target_hex）、column_shift?（覆盖计划）、
--          dice_shift?、rule?、event_id?、target_kind?／target_state?／target_stack?、attack? }
-- `attack.band` 直接取 `plan.band`（short|medium|long），列移取 `plan.column_shift`；
-- 扣弹不在本接口做（`plan.ammo_spent` 只随结果带出，由调用方记账，18.14）。
function M.resolveAttackPlan(spec)
    local trace = { clause = { "18.7", "18.8", "15.4" }, delegate = "shooting.resolveAttack" }
    if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
    if type(shooting) ~= "table" or type(shooting.resolveAttack) ~= "function" then
        return result("missing", "shooting_module_not_injected", trace)
    end
    local plan = spec.plan
    if type(plan) ~= "table" then return result("missing", "plan_missing", trace) end
    if type(plan.plan) == "table" then plan = plan.plan end
    if type(spec.phase) ~= "table" then return result("missing", "phase_missing", trace) end
    if plan.band == nil then
        -- 18.7：射程段未定不猜 0，直接报缺（T21）。
        return result("missing", "plan_band_missing", trace)
    end
    if not BANDS[plan.band] then
        return result("invalid", "plan_band_must_be_short_medium_or_long", trace, { band = plan.band })
    end
    local column_shift = spec.column_shift
    if column_shift == nil then column_shift = plan.column_shift end
    if column_shift == nil then return result("missing", "plan_column_shift_missing", trace) end
    if not integer(column_shift) then
        return result("invalid", "column_shift_must_be_integer", trace, { column_shift = column_shift })
    end
    local target_hex = spec.target_hex
    if target_hex == nil then target_hex = plan.target_hex end
    local out = shooting.resolveAttack(spec.phase, {
        shooter_hex = spec.shooter_hex, shooter_side = spec.shooter_side, shooter_unit = spec.shooter_unit,
        target_hex = target_hex, dice = spec.dice, column_shift = column_shift, dice_shift = spec.dice_shift,
        rule = spec.rule, event_id = spec.event_id, attack = spec.attack,
        target_kind = spec.target_kind, target_band = spec.target_band or plan.band,
        target_state = spec.target_state, target_stack = spec.target_stack
    })
    if type(out) ~= "table" then return result("missing", "shooting_returned_no_result", trace) end
    local fields = {}
    for key, value in pairs(out) do
        if key ~= "trace" then fields[key] = value end
    end
    fields.attack_band = plan.band
    fields.ammo_spent = plan.ammo_spent
    fields.delegated_to = "shooting.resolveAttack"
    fields.shooting_trace = out.trace
    if type(spec.phase) == "table" then trace.phase_id = spec.phase.phase_id end
    return result(out.status, out.reason, trace, fields)
end

-- 15.5：环节结束统一落实（shooting.endPhase → casualty.allocate，18.10.5 的炮兵承损由其执行）。
function M.endPhase(phase)
    if type(shooting) ~= "table" or type(shooting.endPhase) ~= "function" then
        return result("missing", "shooting_module_not_injected",
            { clause = "15.5", delegate = "shooting.endPhase" })
    end
    return shooting.endPhase(phase)
end

-- 15.6／18.8.1：机会射击的 ½ 强度、不耗弹与相邻抵近右移两列仍只在 opportunity 实现，
-- 这里只转发（缺注入时显式报缺），不在炮模块重算列移或扣弹。
function M.opportunityFire(spec)
    if type(opportunity) ~= "table" or type(opportunity.opportunityFire) ~= "function" then
        return result("missing", "opportunity_module_not_injected",
            { clause = { "15.6", "18.8.1" }, delegate = "opportunity.opportunityFire" })
    end
    return opportunity.opportunityFire(spec)
end

-- 18.14／18.8.2：普通防御射击（含突击第二轮）按次扣炮兵弹药，同样交 opportunity.defensiveFire。
function M.defensiveFire(spec)
    if type(opportunity) ~= "table" or type(opportunity.defensiveFire) ~= "function" then
        return result("missing", "opportunity_module_not_injected",
            { clause = { "18.14", "18.8.2" }, delegate = "opportunity.defensiveFire" })
    end
    return opportunity.defensiveFire(spec)
end

return M
end

return make
