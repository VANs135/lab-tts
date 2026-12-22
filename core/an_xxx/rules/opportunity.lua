-- 通规 10（影响区与机会反应）、15.6（机会射击）、18.8／18.14（抵近与炮兵弹药）、19.7（组成方阵）。
-- 只接收数据（单位属性、阵型、格与格边关系、注入的方阵组建表），不读取作品路径、剧本名或 TTS 对象，
-- 不替玩家判定 LOS、不替玩家选目标或选是否尝试。
--
-- 规则依据：
--   10.1     战斗单位向正面格边紧邻的格子施加影响区域（ZOI）；行军队列、PGD、挂车炮兵、弹药车、
--            将领不施加；没有弹药补给的放列炮兵不施加。地形阻挡由调用方在 front 列表用 allowed 标注。
--   10.1.3   在影响区域内消耗 MP、自愿离开影响区域、穿行行列可能触发机会反应；进入影响区域不触发
--            （MP 在进入之前消耗）；非自愿移动（溃退、畏缩、弹回）与从混乱恢复不触发；将领不触发。
--            机会反应发生在动作完成之前：变阵按旧阵型、离开按原格。
--   10.1.3.2 同一格内消耗多点 MP 只触发一次；多种反应按机会射击 → 反应移动 → 机会冲锋排序。
--   10.4     在影响区域内变阵触发机会反应；改朝向不触发，除非该改向消耗 MP（如多格横队摆转）。
--   10.5     非自愿移动从敌方影响区撤出：每离开一个此类格子，每堆叠损失 1 兵力点；
--            多个敌方堆叠投射同一格不叠加；穿过友军单位时由友军抵消（10.5.1.1）。
--   15.6     机会射击以 ½ 强度实施，所有火力强度合并为一个火力值；不消耗弹药，但无弹药补给不能实施。
--   15.6.3   骑兵散兵数值不是火力强度，不能用于机会射击。
--   18.8     炮兵（含与其他单位协同）射击相邻格时火力表向右移两列；18.8.1 机会射击同样享有；
--            18.8.2 防御射击即使抵抗掷骰导致混乱也享有。
--   18.14    火力战、炮兵签与每次防御射击消耗弹药；机会射击不消耗弹药。
--   19.7     横队或纵队、未与挂车炮兵堆叠的步兵在敌方骑兵 4 格以内自愿消耗 MP 时可尝试组方阵；
--            须由玩家判定 LOS；不必是冲锋目标；按国籍与距离查方阵组建表，骰点修正取表底；
--            一个堆叠每次冲锋一次，或每个骑兵单位的每次移动一次，大冲锋视为一次冲锋。
--   19.7.2   行军队列或散兵阵型步兵改为尝试组成重整方阵。
--   12.9.1   方阵六条正面格边（相邻六格）均投射影响区；12.9.3 组成方阵至少 3 个步兵兵力点。
--
-- 返回 status：
--   ok       已得出结论
--   none     对外不施加影响区域（zones）
--   result   查表命中（squareTable／reformedSquare）
--   missing  缺少必要数据或全部攻击者被排除，显式报缺，不推断
--   invalid  数据非法（类型、取值、越界）
--
-- 19.7.2 重整方阵需要一次 20.1 士气检定，因此由构建时注入 morale 模块。
local function make(morale)
    assert(type(morale) == "table" and type(morale.newEvent) == "function"
        and type(morale.addReason) == "function" and type(morale.resolve) == "function",
        "morale module required")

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
-- 六进制进位下 16 之后是 21，因此合法骰点里不存在 57–60 这类码。
local function valid_die(value)
    if not integer(value) or value < 11 or value > 66 then return false end
    local tens, ones = math.floor(value / 10), value % 10
    return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
end

local function die_index(value)
    return (math.floor(value / 10) - 1) * 6 + (value % 10) - 1
end

local function contains(list, value)
    for _, item in ipairs(list) do
        if item == value then return true end
    end
    return false
end

local UNIT_KINDS = { infantry = true, cavalry = true, artillery = true, caisson = true, general = true }
local FIRE_ARMS = { infantry = true, artillery = true }
local ZONE_ARMS = { infantry = true, artillery = true, cavalry = true }
local ACTIONS = {
    enter = true, inside_mp = true, formation_change = true,
    facing_change = true, leave = true, retreat_leave = true
}
local ARTILLERY_STATES = { deployed = true, limbered = true }
-- 单位士气状态用词与 morale.lua 一致（20.1.4）：good／disorder／pgd。
local UNIT_STATES = { good = true, disorder = true, pgd = true }

-- 影响区（10.1、10.1.2、12.9.1）---------------------------------------------

-- spec = { id, side?, kind, formation, state?, artillery_state?, has_ammo?, front = { hex | {hex=, allowed=} } }
-- front 是调用方按地图几何给出的「正面格边紧邻格」；方阵传相邻六格。allowed=false 表示 10.1.2 的地形阻挡。
function M.zones(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if not nonEmpty(spec.kind) then
        return result("missing", "unit_kind_missing")
    end
    if not UNIT_KINDS[spec.kind] then
        return result("invalid", "unknown_unit_kind")
    end
    local trace = {
        unit = spec.id, kind = spec.kind, formation = spec.formation,
        state = spec.state, artillery_state = spec.artillery_state, has_ammo = spec.has_ammo
    }
    if spec.state ~= nil and not UNIT_STATES[spec.state] then
        return result("invalid", "unknown_unit_state", trace)
    end
    if spec.kind == "caisson" then
        return result("none", "caisson_has_no_zone", trace, { zone = {} })
    end
    if spec.kind == "general" then
        return result("none", "general_has_no_zone", trace, { zone = {} })
    end
    if spec.formation == "march_column" then
        return result("none", "march_column_has_no_zone", trace, { zone = {} })
    end
    if spec.state == "pgd" then
        return result("none", "pgd_has_no_zone", trace, { zone = {} })
    end
    if spec.kind == "artillery" then
        if spec.artillery_state == nil then
            return result("missing", "artillery_state_missing", trace)
        end
        if not ARTILLERY_STATES[spec.artillery_state] then
            return result("invalid", "unknown_artillery_state", trace)
        end
        if spec.artillery_state == "limbered" then
            return result("none", "limbered_artillery_has_no_zone", trace, { zone = {} })
        end
        if type(spec.has_ammo) ~= "boolean" then
            return result("missing", spec.has_ammo == nil and "ammo_supply_missing" or "ammo_supply_must_be_boolean", trace)
        end
        if not spec.has_ammo then
            return result("none", "no_ammo_supply_no_zone", trace, { zone = {} })
        end
    end

    local front = spec.front
    if type(front) ~= "table" or #front == 0 then
        return result("missing", "front_hexes_missing", trace)
    end
    local zone, blocked = {}, {}
    local seen = {}
    for index, entry in ipairs(front) do
        local hex, allowed
        if type(entry) == "string" then
            hex, allowed = entry, true
        elseif type(entry) == "table" then
            hex = entry.hex
            allowed = entry.allowed
            if allowed == nil then allowed = true end
        else
            return result("invalid", "invalid_front_entry_" .. index, trace)
        end
        if not nonEmpty(hex) then
            return result("invalid", "invalid_front_entry_" .. index, trace)
        end
        if type(allowed) ~= "boolean" then
            return result("invalid", "front_allowed_must_be_boolean", trace)
        end
        if not seen[hex] then
            seen[hex] = true
            if allowed then
                zone[#zone + 1] = hex
            else
                blocked[#blocked + 1] = hex
            end
        end
    end
    if #zone == 0 then
        return result("none", "zone_blocked_by_terrain", trace, { zone = zone, blocked = blocked })
    end
    return result("ok", nil, trace, { zone = zone, blocked = blocked })
end

-- 机会反应判定（10.1.3、10.1.3.2、10.4、10.5）---------------------------------

local function covering(zones, hex)
    local out = {}
    for _, zone in ipairs(zones) do
        if zone.hex == hex then out[#out + 1] = zone end
    end
    return out
end

local function splitSources(entries, hex)
    local fire, reaction = {}, {}
    for _, entry in ipairs(entries) do
        if FIRE_ARMS[entry.arm] then
            fire[#fire + 1] = { unit = entry.unit, side = entry.side, arm = entry.arm, hex = hex }
        elseif entry.arm == "cavalry" then
            -- 骑兵影响区不产生机会射击（15.6 只列步兵与炮兵），列为机会冲锋候选。
            reaction[#reaction + 1] = {
                unit = entry.unit, side = entry.side, arm = entry.arm,
                kind = "opportunity_charge", rule = "10.1.3", hex = hex
            }
        end
    end
    return fire, reaction
end

-- spec = {
--   mover = { id, side, kind, state?, formation? },
--   action = "enter" | "inside_mp" | "formation_change" | "facing_change" | "leave" | "retreat_leave",
--   from = hex, to = hex, mp_paid = bool（facing_change 用）,
--   left = { hex, ... }（retreat_leave 用）, through_friendly = { [hex]=true },
--   zones = { { unit, side, hex, arm = "infantry"|"artillery"|"cavalry" }, ... }
-- }
function M.check(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local mover = spec.mover
    if type(mover) ~= "table" then
        return result("missing", "mover_missing")
    end
    if not nonEmpty(mover.kind) then
        return result("missing", "mover_kind_missing")
    end
    if not UNIT_KINDS[mover.kind] then
        return result("invalid", "unknown_unit_kind")
    end
    if not nonEmpty(mover.side) then
        return result("missing", "mover_side_missing")
    end
    if not nonEmpty(spec.action) then
        return result("missing", "action_missing")
    end
    if not ACTIONS[spec.action] then
        return result("invalid", "unknown_action")
    end
    if type(spec.zones) ~= "table" then
        return result("missing", "zones_missing")
    end
    for index, zone in ipairs(spec.zones) do
        if type(zone) ~= "table" or not nonEmpty(zone.hex) or not ZONE_ARMS[zone.arm] then
            return result("invalid", "invalid_zone_entry_" .. index)
        end
    end

    local trace = { mover = mover.id, kind = mover.kind, action = spec.action, from = spec.from, to = spec.to }
    local base = {
        action = spec.action, mover = mover.id, at_hex = nil,
        opportunity_fire = false, fire_sources = {},
        opportunity_reactions = false, reaction_sources = {},
        retreat_loss = 0, lost_hexes = {}
    }

    if mover.kind == "general" then
        return result("ok", nil, trace, base)
    end

    if spec.action == "enter" then
        if not nonEmpty(spec.to) then
            return result("missing", "to_hex_missing", trace)
        end
        -- 进入影响区域不触发：MP 在进入该格之前消耗（10.1.3 注意、15.6）。
        base.entered_zone = #covering(spec.zones, spec.to) > 0
        trace.rule = "10.1.3"
        return result("ok", nil, trace, base)
    end

    if spec.action == "retreat_leave" then
        if type(spec.left) ~= "table" then
            return result("missing", "left_hexes_missing", trace)
        end
        local friendly = spec.through_friendly or {}
        local seen, cancelled = {}, {}
        for index, hex in ipairs(spec.left) do
            if not nonEmpty(hex) then
                return result("invalid", "invalid_left_hex_" .. index, trace)
            end
            if not seen[hex] then
                seen[hex] = true
                if #covering(spec.zones, hex) > 0 then
                    if friendly[hex] then
                        cancelled[#cancelled + 1] = hex
                    else
                        base.retreat_loss = base.retreat_loss + 1
                        base.lost_hexes[#base.lost_hexes + 1] = hex
                    end
                end
            end
        end
        -- 非自愿移动不触发机会反应，改按 10.5 计每堆叠每离开一格 1 点损失。
        base.cancelled_hexes = cancelled
        trace.rule = "10.5"
        return result("ok", nil, trace, base)
    end

    -- 以下动作都以原格结算（10.1.3：动作完成之前、离开时仍在影响区内）。
    if not nonEmpty(spec.from) then
        return result("missing", "from_hex_missing", trace)
    end
    local formation = spec.formation or mover.formation
    local trigger = true
    if spec.action == "facing_change" then
        -- 10.4：改变朝向不触发，除非该改向消耗 MP。
        if spec.mp_paid == nil then
            return result("missing", "facing_mp_missing", trace)
        end
        if type(spec.mp_paid) ~= "boolean" then
            return result("invalid", "facing_mp_must_be_boolean", trace)
        end
        trigger = spec.mp_paid
    end
    if not trigger then
        base.at_hex = spec.from
        trace.rule = "10.4"
        return result("ok", nil, trace, base)
    end

    if spec.action == "leave" and not nonEmpty(spec.to) then
        return result("missing", "to_hex_missing", trace)
    end

    local entries = covering(spec.zones, spec.from)
    local fire, reaction = splitSources(entries, spec.from)
    if #fire > 0 and not nonEmpty(formation) then
        return result("missing", "formation_missing", trace)
    end
    base.at_hex = spec.from
    base.formation = formation
    if #fire > 0 then
        base.opportunity_fire = true
        base.fire_sources = fire
    end
    if #reaction > 0 then
        base.opportunity_reactions = true
        base.reaction_sources = reaction
    end
    if spec.action == "formation_change" or spec.action == "facing_change" then
        trace.rule = "10.1.3"
        trace.formation = formation
    end
    return result("ok", nil, trace, base)
end

-- 机会射击与防御射击（15.6、15.6.2、15.6.3、18.8、18.8.1、18.8.2、18.14）----------

local function resolveFire(spec, kind)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if kind ~= "opportunity" and kind ~= "defensive" then
        return result("invalid", "unknown_fire_kind")
    end
    local attackers = spec.attackers
    if type(attackers) ~= "table" or #attackers == 0 then
        return result("missing", "attackers_missing")
    end
    if type(spec.adjacent) ~= "boolean" then
        return result("missing", spec.adjacent == nil and "target_adjacent_missing" or "target_adjacent_must_be_boolean")
    end

    local trace = {
        kind = kind, adjacent = spec.adjacent,
        rule = kind == "opportunity" and "15.6" or "18.14"
    }
    local used, blocked, prompts = {}, {}, {}
    local function block(unit, reason)
        blocked[#blocked + 1] = { unit = unit, reason = reason }
        if not contains(prompts, reason) then prompts[#prompts + 1] = reason end
    end

    local total = 0
    local hasArtillery = false
    for index, attacker in ipairs(attackers) do
        if type(attacker) ~= "table" then
            return result("invalid", "invalid_attacker_" .. index, trace)
        end
        local unit = attacker.unit or ("#" .. index)
        if not nonEmpty(attacker.kind) then
            return result("missing", "attacker_kind_missing", trace)
        end
        if attacker.kind ~= "infantry" and attacker.kind ~= "cavalry" and attacker.kind ~= "artillery" then
            return result("invalid", "unknown_attacker_kind", trace)
        end
        local eligible = true
        if attacker.kind == "cavalry" then
            -- 15.6.3：骑兵散兵数值不是火力强度，不能用于机会射击。
            block(unit, "cavalry_has_no_firepower")
            eligible = false
        elseif attacker.kind == "artillery" then
            if attacker.artillery_state == nil then
                return result("missing", "artillery_state_missing", trace)
            end
            if not ARTILLERY_STATES[attacker.artillery_state] then
                return result("invalid", "unknown_artillery_state", trace)
            end
            if attacker.artillery_state == "limbered" then
                block(unit, "artillery_limbered")
                eligible = false
            else
                if type(attacker.has_ammo) ~= "boolean" then
                    if attacker.has_ammo == nil then
                        return result("missing", "ammo_supply_missing", trace)
                    end
                    return result("invalid", "ammo_supply_must_be_boolean", trace)
                end
                if not attacker.has_ammo then
                    block(unit, "artillery_no_ammo_supply")
                    eligible = false
                end
            end
        end
        if eligible then
            if attacker.base_firepower == nil then
                return result("missing", "attacker_firepower_missing", trace)
            end
            if type(attacker.base_firepower) ~= "number" or attacker.base_firepower <= 0 then
                return result("invalid", "attacker_firepower_invalid", trace)
            end
            total = total + attacker.base_firepower
            used[#used + 1] = { unit = unit, kind = attacker.kind, base_firepower = attacker.base_firepower }
            if attacker.kind == "artillery" then hasArtillery = true end
        end
    end

    if #used == 0 then
        return result("missing", "no_eligible_attackers", trace, {
            blocked = blocked, prompts = prompts, used = used,
            ammo_spent = false, ammo_consumed = {}
        })
    end

    local halved = kind == "opportunity"
    local denominator = halved and 2 or 1
    local columnShift = 0
    if spec.adjacent and hasArtillery then
        -- 18.8：炮兵参与射击相邻格时向右移两列；18.8.1 机会射击同样享有；18.8.2 防御射击混乱时仍享有。
        columnShift = 2
    end
    local ammoConsumed = {}
    if kind == "defensive" then
        -- 18.14：每次防御射击消耗弹药；机会射击不消耗（15.6.2），由弹药车扣弹留给调用方按来源落实。
        for _, entry in ipairs(used) do
            if entry.kind == "artillery" then
                ammoConsumed[#ammoConsumed + 1] = { unit = entry.unit, amount = 1 }
            end
        end
    end
    return result("ok", nil, trace, {
        kind = kind,
        firepower = total,
        effective_firepower = { numerator = total, denominator = denominator },
        effective_value = total / denominator,
        halved = halved,
        column_shift = columnShift,
        artillery = hasArtillery,
        ammo_spent = #ammoConsumed > 0,
        ammo_consumed = ammoConsumed,
        used = used,
        blocked = blocked,
        prompts = prompts
    })
end

-- 15.6：机会射击，½ 强度、不耗弹、无补给不能实施。
function M.opportunityFire(spec)
    return resolveFire(spec, "opportunity")
end

-- 18.14：普通防御射击（含突击第二轮）按每次攻击消耗炮兵弹药。
function M.defensiveFire(spec)
    return resolveFire(spec, "defensive")
end

function M.fire(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if spec.kind ~= "opportunity" and spec.kind ~= "defensive" then
        return result("missing", spec.kind == nil and "fire_kind_missing" or "unknown_fire_kind")
    end
    return resolveFire(spec, spec.kind)
end

-- 组成方阵提醒、尝试记录与查表（19.7、19.7.2、12.9.3）------------------------------

local SQUARE_MODES = {
    line = "square", column = "square",
    march_column = "reformed_square", skirmish = "reformed_square"
}

local function moveKey(move)
    if move.kind == "charge" then
        return move.charge_id or move.id
    end
    return move.id
end

-- 19.7：敌方骑兵在步兵 4 格以内自愿消耗 MP（含冲锋移动）时提醒；玩家自行判 LOS；
-- 不必是冲锋目标；同一次移动或冲锋不重复尝试（冲锋按 charge_id，大冲锋视为一次）。
function M.squarePrompt(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local move = spec.move
    if type(move) ~= "table" then
        return result("missing", "move_missing")
    end
    if not nonEmpty(move.kind) or (move.kind ~= "voluntary" and move.kind ~= "charge" and move.kind ~= "involuntary") then
        return result("missing", move.kind == nil and "move_kind_missing" or "unknown_move_kind")
    end
    if move.charge_id ~= nil and not nonEmpty(move.charge_id) then
        return result("invalid", "charge_id_must_be_non_empty_string")
    end
    -- 冲锋移动（含 19.16 大冲锋）按 charge_id 去重，可只给 charge_id 不给 id；其余移动必须有 id。
    local key = moveKey(move)
    if not nonEmpty(key) then
        return result("missing", move.kind == "charge" and "charge_id_missing" or "move_id_missing")
    end
    if type(move.cavalry) ~= "table" or not nonEmpty(move.cavalry.side) then
        return result("missing", "cavalry_side_missing")
    end
    if type(spec.infantry) ~= "table" then
        return result("missing", "infantry_missing")
    end
    local trace = {
        rule = "19.7", move_id = move.id, move_key = key, move_kind = move.kind,
        cavalry = move.cavalry.unit, charge_id = move.charge_id
    }
    if move.kind == "involuntary" then
        return result("ok", nil, trace, {
            prompt = false, candidates = {}, excluded = {},
            move_key = key, reason = "involuntary_move_does_not_prompt"
        })
    end

    local attempts = {}
    if type(spec.attempts) == "table" then
        for _, entry in ipairs(spec.attempts) do
            if type(entry) == "table" and nonEmpty(entry.unit) and nonEmpty(entry.move_id) then
                attempts[entry.unit] = attempts[entry.unit] or {}
                attempts[entry.unit][entry.move_id] = true
            end
        end
    end

    local candidates, excluded = {}, {}
    local function exclude(unit, reason, extra)
        local item = { unit = unit, reason = reason }
        if extra then
            for k, v in pairs(extra) do item[k] = v end
        end
        excluded[#excluded + 1] = item
    end

    for index, unit in ipairs(spec.infantry) do
        if type(unit) ~= "table" or not nonEmpty(unit.unit) then
            return result("invalid", "invalid_infantry_entry_" .. index, trace)
        end
        local id = unit.unit
        if not nonEmpty(unit.side) then
            return result("missing", "infantry_side_missing", trace)
        end
        if not nonEmpty(unit.kind) then
            return result("missing", "infantry_kind_missing", trace)
        end
        if unit.kind ~= "infantry" then
            exclude(id, "not_infantry")
        elseif unit.side == move.cavalry.side then
            exclude(id, "same_side")
        elseif unit.state ~= nil and not UNIT_STATES[unit.state] then
            return result("invalid", "unknown_unit_state", trace)
        elseif unit.state == "pgd" then
            exclude(id, "pgd_cannot_form_square")
        elseif unit.state == "disorder" then
            -- 19.3：混乱单位必须尝试抵抗，不得尝试组成方阵。
            exclude(id, "disordered_cannot_form_square")
        elseif unit.limbered_artillery_stacked then
            -- 19.7：未与挂车状态炮兵堆叠的步兵才可尝试。
            exclude(id, "limbered_artillery_stacked")
        elseif not nonEmpty(unit.formation) then
            return result("missing", "infantry_formation_missing", trace)
        elseif not SQUARE_MODES[unit.formation] and unit.formation ~= "square" and unit.formation ~= "general" then
            return result("invalid", "unknown_formation", trace)
        elseif unit.formation == "square" then
            exclude(id, "already_in_square")
        elseif unit.formation == "general" then
            exclude(id, "general_order_auto_resist")
        else
            if type(unit.strength) ~= "number" then
                return result("missing", "infantry_strength_missing", trace)
            end
            if unit.distance == nil then
                return result("missing", "infantry_distance_missing", trace)
            end
            if type(unit.distance) ~= "number" or not integer(unit.distance) or unit.distance < 0 then
                return result("invalid", "distance_must_be_non_negative_integer", trace)
            end
            if unit.distance > 4 then
                exclude(id, "beyond_4_hexes", { distance = unit.distance })
            elseif unit.strength < 3 then
                -- 12.9.3：组成方阵至少需要 3 个步兵兵力点（炮兵不计）。
                exclude(id, "below_minimum_3_points", { strength = unit.strength })
            elseif attempts[id] and attempts[id][key] then
                exclude(id, "already_attempted_for_this_move")
            else
                local los = unit.los
                if los ~= nil and type(los) ~= "boolean" then
                    return result("invalid", "infantry_los_must_be_boolean", trace)
                end
                candidates[#candidates + 1] = {
                    unit = id, side = unit.side, distance = unit.distance,
                    formation = unit.formation, mode = SQUARE_MODES[unit.formation],
                    rule = SQUARE_MODES[unit.formation] == "reformed_square" and "19.7.2" or "19.7",
                    target_of_charge = unit.target_of_charge == true,
                    los = los == true and "clear" or (los == false and "blocked" or "pending"),
                    needs_los = los == nil,
                    eligible = los ~= false,
                    can_attempt = los == true
                }
            end
        end
    end

    local prompted = false
    for _, candidate in ipairs(candidates) do
        if candidate.eligible then prompted = true end
    end
    return result("ok", nil, trace, {
        prompt = prompted, candidates = candidates, excluded = excluded, move_key = key
    })
end

-- 记录一次「尝试组成方阵」：同一单位同一移动（或同一 charge_id）只记一次。
-- attempts 是调用方持有的列表 { { unit, move_id }, ... }，与 squarePrompt 的 spec.attempts 同形。
function M.recordSquareAttempt(attempts, unitId, move)
    if type(attempts) ~= "table" or not nonEmpty(unitId) or type(move) ~= "table" then
        return { ok = false, status = "invalid", reason = "attempts_unit_and_move_required" }
    end
    local key = moveKey(move)
    if not nonEmpty(key) then
        return { ok = false, status = "missing", reason = "move_id_missing" }
    end
    for _, entry in ipairs(attempts) do
        if type(entry) == "table" and entry.unit == unitId and entry.move_id == key then
            return { ok = true, duplicate = true, unit = unitId, move_key = key }
        end
    end
    attempts[#attempts + 1] = { unit = unitId, move_id = key }
    return { ok = true, duplicate = false, unit = unitId, move_key = key }
end

local function shiftDice(raw, steps)
    local tens, ones = math.floor(raw / 10), raw % 10
    local index = (tens - 1) * 6 + ones - 1 + steps
    if index < 0 or index >= 36 then
        return nil, index
    end
    local shifted = (math.floor(index / 6) + 1) * 10 + (index % 6 + 1)
    return shifted, index
end

-- 19.7.1：按国籍与距离查注入的方阵结成表；骰点修正由玩家按表底选择后作为 dice_shift 传入。
-- 方阵结成表表注：修正后骰点超过 66 的按 66 处理；低于 11 的表上未规定，仍显式报缺。
-- table = { id, version, cells = { [nationality] = { [distance] = {
--     { kind = "square"|"disorder"|"pgd", from = <dice>, to = <dice> }, ...
-- } } } }
-- 范围端点必须是合法有序双骰（11–66），按六进制序号比较；范围不得重叠，可不铺满 36 格，未命中即报缺。
-- 19.7.2（重整方阵）走 reformedSquare，不查国籍表。
local SQUARE_KINDS = { square = true, disorder = true, pgd = true }

local function validate_square_ranges(ranges, trace)
    if type(ranges) ~= "table" or #ranges == 0 then
        return false, "square_cell_must_be_a_range_list"
    end
    local previous_to
    for index, range in ipairs(ranges) do
        trace.range_index = index
        if type(range) ~= "table" then
            return false, "square_range_must_be_a_table"
        end
        if not SQUARE_KINDS[range.kind] then
            return false, "unknown_square_range_kind"
        end
        if not valid_die(range.from) or not valid_die(range.to) then
            return false, "square_range_endpoints_must_be_ordered_2d6"
        end
        local from_index, to_index = die_index(range.from), die_index(range.to)
        if from_index > to_index then
            return false, "square_range_from_after_to"
        end
        if previous_to ~= nil and from_index <= previous_to then
            return false, "square_ranges_not_ascending_or_overlap"
        end
        previous_to = to_index
    end
    trace.range_index = nil
    return true
end

function M.squareTable(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if spec.mode ~= nil and spec.mode ~= "square" then
        return result("invalid", "square_table_handles_19_7_1_only")
    end
    if not nonEmpty(spec.nationality) then
        return result("missing", "nationality_missing")
    end
    if spec.distance == nil then
        return result("missing", "distance_missing")
    end
    if not integer(spec.distance) or spec.distance < 1 or spec.distance > 4 then
        return result("invalid", "distance_must_be_1_to_4")
    end
    local raw = spec.dice
    if not valid_die(raw) then
        return result("invalid", "dice_must_be_an_ordered_2d6_value")
    end
    local diceShift = spec.dice_shift or 0
    if not integer(diceShift) then
        return result("invalid", "dice_shift_must_be_integer")
    end
    local tableData = spec.table
    if type(tableData) ~= "table" then
        return result("missing", "table_missing", {
            nationality = spec.nationality, distance = spec.distance, raw_dice = raw
        })
    end
    local trace = {
        table_id = tableData.id, table_version = tableData.version,
        nationality = spec.nationality, distance = spec.distance,
        raw_dice = raw, dice_shift = diceShift, rule = "19.7.1"
    }
    local modified, diceIndex = shiftDice(raw, diceShift)
    local clampedAbove66 = false
    if diceIndex >= 36 then
        modified = 66
        diceIndex = 35
        clampedAbove66 = true
    end
    trace.dice_index = diceIndex
    trace.modified_dice = modified
    if clampedAbove66 then
        trace.dice_clamped = "above_66"
    end
    if not modified then
        return result("missing", "dice_shift_out_of_range", trace)
    end
    if type(tableData.cells) ~= "table" then
        return result("missing", "table_cells_missing", trace)
    end
    local row = tableData.cells[spec.nationality]
    if type(row) ~= "table" then
        return result("missing", "nationality_row_missing", trace)
    end
    local ranges = row[spec.distance]
    if ranges == nil then
        return result("missing", "square_table_cell_missing", trace)
    end
    local ranges_ok, ranges_error = validate_square_ranges(ranges, trace)
    if not ranges_ok then
        return result("invalid", ranges_error, trace)
    end
    local hit
    for _, range in ipairs(ranges) do
        if die_index(range.from) <= diceIndex and diceIndex <= die_index(range.to) then
            hit = range
            break
        end
    end
    if not hit then
        return result("missing", "square_table_result_missing", trace)
    end
    trace.cell_kind = hit.kind
    return result("result", nil, trace, {
        outcome = hit.kind,
        formed = hit.kind == "square",
        disordered = hit.kind == "disorder",
        pgd = hit.kind == "pgd",
        range = hit
    })
end

-- 19.7.2 组成重整方阵：该堆叠进行一次士气检定（20.1），按表适用距离修正与道路纵队修正；
-- 通过者组成方阵（占据多格时合并至 1 格），失败者按表得到失败结果（混乱或 PGD）；部分通过时失败者位移（11.1.5）。
-- table = { id, version, road_column_per_hex = <整数>, cells = { [distance] = {
--     modifier = <整数>, failure = "disorder"|"pgd" } } }
-- stack 条目同 morale.resolve；可选 road_column_hexes 为该单位在道路纵队中的部署格数。
function M.reformedSquare(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if not nonEmpty(spec.event_id) then
        return result("missing", "event_id_missing")
    end
    if spec.distance == nil then
        return result("missing", "distance_missing")
    end
    if not integer(spec.distance) or spec.distance < 1 or spec.distance > 4 then
        return result("invalid", "distance_must_be_1_to_4")
    end
    if spec.dice == nil then
        return result("missing", "dice_missing")
    end
    if not valid_die(spec.dice) then
        return result("invalid", "dice_must_be_an_ordered_2d6_value")
    end
    if type(spec.stack) ~= "table" or #spec.stack == 0 then
        return result("missing", "stack_missing")
    end
    local tableData = spec.table
    if type(tableData) ~= "table" then
        return result("missing", "table_missing", {
            distance = spec.distance, raw_dice = spec.dice
        })
    end
    local trace = {
        table_id = tableData.id, table_version = tableData.version,
        rule = "19.7.2", distance = spec.distance, raw_dice = spec.dice
    }
    if type(tableData.cells) ~= "table" then
        return result("missing", "table_cells_missing", trace)
    end
    local cell = tableData.cells[spec.distance]
    if cell == nil then
        return result("missing", "reformed_square_cell_missing", trace)
    end
    if type(cell) ~= "table" then
        return result("invalid", "cell_must_be_a_table", trace)
    end
    if not integer(cell.modifier) then
        return result("invalid", "reformed_square_modifier_must_be_integer", trace)
    end
    if cell.failure ~= "disorder" and cell.failure ~= "pgd" then
        return result("invalid", "unknown_reformed_square_failure", trace)
    end
    trace.distance_modifier = cell.modifier
    trace.failure = cell.failure

    local roadModifier = tableData.road_column_per_hex
    local roadApplies = false
    for index, unit in ipairs(spec.stack) do
        trace.unit_index = index
        if type(unit) ~= "table" then
            return result("invalid", "unit_must_be_a_table", trace)
        end
        if not nonEmpty(unit.id) then
            return result("missing", "unit_id_missing", trace)
        end
        if unit.road_column_hexes ~= nil then
            if not integer(unit.road_column_hexes) or unit.road_column_hexes < 0 then
                return result("invalid", "road_column_hexes_must_be_non_negative_integer", trace)
            end
            if unit.road_column_hexes > 0 then roadApplies = true end
        end
    end
    trace.unit_index = nil
    if roadApplies then
        if not integer(roadModifier) then
            return result("missing", "road_column_modifier_missing", trace)
        end
        trace.road_column_per_hex = roadModifier
    end

    local event = morale.newEvent({ id = spec.event_id, cause = spec.cause or "reformed_square" })
    for _, unit in ipairs(spec.stack) do
        local added = morale.addReason(event, {
            unit = unit.id, source = "reformed_square_distance",
            value = cell.modifier, rules = { "19.7.2" }
        })
        if not added.ok then
            return result("invalid", "morale_reason_" .. tostring(added.reason), trace)
        end
        if unit.road_column_hexes ~= nil and unit.road_column_hexes > 0 then
            local roadAdded = morale.addReason(event, {
                unit = unit.id, source = "reformed_square_road_column",
                value = roadModifier * unit.road_column_hexes, rules = { "19.7.2" }
            })
            if not roadAdded.ok then
                return result("invalid", "morale_reason_" .. tostring(roadAdded.reason), trace)
            end
        end
    end
    local checked = morale.resolve(event, { dice = spec.dice, stack = spec.stack })
    if checked.status ~= "ok" then
        return result(checked.status, checked.reason, trace, { morale = checked })
    end

    local outcomes, passed, failed = {}, {}, {}
    for index, entry in ipairs(checked.results) do
        local item = { id = entry.id, morale_entry = entry }
        if entry.outcome == "pass" then
            item.outcome = "square"
            item.formed = true
            -- 19.7.2 表注：如占据多格，则合并至 1 格（具体格由所属玩家选择）。
            item.collapse_to_one_hex = true
            passed[#passed + 1] = entry.id
        else
            item.outcome = cell.failure
            item.disordered = cell.failure == "disorder"
            item.pgd = cell.failure == "pgd"
            failed[#failed + 1] = entry.id
        end
        outcomes[index] = item
    end
    local mixed = #passed > 0 and #failed > 0
    return result("result", nil, trace, {
        rule = "19.7.2",
        event_id = spec.event_id,
        failure = cell.failure,
        passed = passed,
        failed = failed,
        mixed = mixed,
        displace = mixed and failed or {},
        outcomes = outcomes,
        morale = checked
    })
end

return M
end

return make
