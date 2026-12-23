-- 通规 19.1–19.19 骑兵冲锋、反应、召回、备战度与骑兵近战（T11、T12）。
-- 纯数据规则层：地图格边代价、骰点、近战表与方阵表全部由调用方注入；本模块只按条文
-- 组装候选、强制项与顺序，并把缺失数据显式报为 missing／invalid（T21 口径），
-- 绝不把缺表、缺单位、缺阵型、缺上级或缺格边当作 0 或默认值。
--
-- 规则依据：
--   19.1／19.1.1  冲锋程序的六步：宣布（含是否保持备战度 19.15.2）→ 冲锋移动（5 MP，
--                 2 格内必须宣布目标 19.2.7）→ 敌方反应（a 方阵／b 反应冲锋／c 骑兵散兵
--                 ／d 冲锋前撤退）→ 近战结算 → 骑兵重新集结 → 冲锋完成（19.13）。
--   19.1.2        对步兵与放列炮兵：无补给炮兵溃退（18.10.3）→ 抵抗掷骰（19.6）→ 防御
--                 射击（火力 ×2，每点伤亡近战骰 -6）→ 算比率 → 掷 2 骰查近战表 → 推进。
--   19.1.3／19.1.4 对骑兵、对 PGD 的两条近战程序。
--   19.2.1        冲锋区：自正面格边外扩 5 格；冲锋移动 5 MP；多格横队以 MP 上限为准。
--   19.2.1.1      骑兵连纵队 5 MP 只限队首。
--   19.2.2        只有横队与骑兵连纵队可冲锋；冲锋期间不得自愿改阵型／朝向。
--   19.2.3        宣布冲锋无需 LOS，但冲锋区内必须有潜在目标。
--   19.2.4／19.2.5 通用阵型地形中止冲锋；禁止地形不得进入。
--   19.2.6        可穿过友军散兵与骑兵散兵，可骑越方阵；不得穿过其他阵型。
--   19.2.7        只有宣布时刻冲锋区内或与其相邻、且位于正面的敌方战斗单位可为目标；
--                 2 格以内有 LOS 必须宣布是否为该次冲锋的目标；未接触则冲锋结束；
--                 耗尽 5 MP 仍未相邻则混乱且冲锋结束。
--   19.2.7.1      不得冲锋已在等待近战的目标（大冲锋例外，由调用方声明）。
--   19.2.7.2      与冲锋骑兵相邻的冲锋目标不得机会射击。
--   19.2.8        多格横队可冲锋多个堆叠：各自抵抗／方阵／撤退，分别近战，取最差结果。
--   19.2.9        骑兵连纵队：近战次数 = 占据格数，每波近战值 = 总值／格数。
--   19.3          防御方选择：骑兵自动抵抗；混乱必须抵抗且不得组方阵；方阵／通用阵型自动抵抗。
--   19.4／19.5    冲锋前撤退：散兵必须尝试，骑兵按印制移动力比较，撤退超半额则混乱／力竭。
--   19.6          抵抗掷骰：通过则火力翻倍并掷 1 骰取防御性位移（1-3=0，4-5=1，6=2）；
--                 失败则混乱，已混乱则溃退；19.6.3 方阵／通用阵型／特殊建筑自动抵抗但仍掷骰。
--   19.6.1        同一堆叠一次成功抵抗即视为已抵抗。
--   19.6.2        多格单位抵抗失败须收拢进单格。
--   19.7／19.7.2  组成方阵与重整方阵（表与流程交 opportunity.lua）。
--   19.7.4        骑越方阵：付 MP 进入，之后可尝试近战或继续冲锋。
--   19.8／19.8.1／19.8.2 召回：条件与「召回想定失败则强制」；轻骑兵可在接触前任意时点尝试。
--   19.9／19.9.1  近战比率 = 双方近战值之比，向下取整到表列，防御性位移左移；<1:3 与 >5:1 夹取。
--   19.9.3        空白＝弹回印刷移动力 1/3，随后士气检定：通过则混乱，已混乱则 PGD。
--   19.10／19.10.1 目标空出必须推进；推进后混乱（原本混乱则无进一步效果）。
--   19.11         追击：DD# 畏缩格数或 PGD 后最多 3 格；每格每目标堆叠损失 1 兵力点，
--                 轻骑兵额外 1 点，最多 4 点；19.11.2 限制；19.11.1 目标被消灭则无追击。
--   19.12         骑兵重新集结：每堆叠最多 5 MP，自愿，可触发机会反应。
--   19.13／19.13.1／19.13.2 冲锋完成：备战度下降与冲锋标记翻面（重整阶段移除）。
--   19.14.x       骑兵近战修正表（重骑对轻骑 ×2、多格横队 ×3/2、长枪加成、冲锋距离 ×2 或
--                 ×1/2、侧翼 ×2、背后 ×3/2、原地抵抗 ×1/2、多格部分参战按格数比例、
--                 伤亡百分比 -近战值%……全表由调用方注入，本模块只做查表与判定标记）。
--   19.15.x       就绪／疲劳／力竭：有效移动与近战值倍率、失去与恢复备战度、保持备战度。
--   19.16.x       大冲锋：扩展冲锋区、+6 方阵、-12 抵抗骰、不得召回、碾过方阵。
--   19.17.x       反应冲锋：反应区（轻 5／重 3，疲劳 3／2）、士气检定、失败不混乱。
--   19.18.x       机会冲锋：机会冲锋区深度 2 格、目标不得组方阵。
--   19.19.x       反应移动：可移动全部移动力，超半额则力竭。
--
-- 公开接口（全部返回 { status, reason, trace, ... }）：
--   status = ok       已完成
--            pending  需要玩家选择，返回 pending_choice（状态机暂停，不代选默认项）
--            none     本条对外不产生结果
--            missing  缺少必要数据（表、单位、阵型、上级、格边……），显式报缺
--            invalid  数据非法（类型、取值、越界、自相矛盾）
--   M.zone(spec)                  19.2.1／19.17.1／19.18.2 冲锋区、反应区、机会冲锋区
--   M.reach(spec)                 19.2.1 冲锋区内可达格；19.2.2.2 横队扩展／收拢上限
--   M.targets(spec)               19.2.7 潜在目标与必须宣布的目标
--   M.readiness(spec)             19.15.1–19.15.5 有效移动／近战值、失去与恢复备战度
--   M.resistCheck(spec)           19.6 抵抗掷骰（自动抵抗仍掷骰决定防御射击与位移）
--   M.reactions(spec)             19.3 防御方可选／强制反应的候选与排除
--   M.recall(spec)                19.8 召回（条件、骰点、失败强制）
--   M.modifiers(spec)             19.14 骑兵近战修正的组装（表由调用方注入）
--   M.melee(spec)                 19.9／19.2.8／19.2.9 近战次序、比率与逐场结算
--   M.pursuit(spec)               19.11 追击格数、每格损失与召回
--   M.regroup(spec)               19.12 骑兵重新集结
--   M.sequence(spec)              19.1.1 冲锋程序：宣布→移动→近战前待决→近战→集结→完成
--
-- 依赖注入（deps）：neighbors(hex, ctx) → { hex, ... }；step_cost(from, to, ctx) → MP 或 nil；
--   die_roll(ctx, purpose, sizes) → { value = <1-6 或有序 11-66> }；morale 观察器与
--   fire_defense／近战表由调用方在 spec 内显式传入。缺失一律 missing，不推断。
local M = {}

local KINDS = { infantry = true, cavalry = true, artillery = true, caisson = true, general = true }
local READINESS = { ready = true, fatigued = true, exhausted = true }
local CAVALRY_CLASSES = { light = true, heavy = true }
local CHARGES = { cavalry = true, grand = true, reaction = true, opportunity = true }
-- 19.2.1／19.17.1／19.18.2：区的种类（charge／reaction／opportunity）与宣告种类（CHARGES）不同。
local ZONE_KINDS = { charge = true, reaction = true, opportunity = true }
local FORMATIONS = {
    line = true, column = true, cavalry_column = true, march_column = true,
    skirmish = true, square = true, general = true
}
local CAVALRY_FORMATIONS = { line = true, cavalry_column = true }
local MOVEMENT_ACTIONS = { voluntary = true, charge = true, involuntary = true }
local PURPOSES = { d6 = true, d66 = true }
-- 单位状态用词与 morale.lua 一致（20.1.4）；用词错误报 invalid，缺失另行报 missing。
local UNIT_STATES = { good = true, disorder = true, pgd = true }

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

local function positiveInteger(value)
    return integer(value) and value > 0
end

local function nonEmpty(value)
    return type(value) == "string" and value ~= ""
end

local function valid_die(value)
    if not integer(value) or value < 11 or value > 66 then return false end
    local tens, ones = math.floor(value / 10), value % 10
    return tens >= 1 and tens <= 6 and ones >= 1 and ones <= 6
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = copy(item) end
    return out
end

local function pending(decision_id, prompt, options, extra)
    local out = { decision_id = decision_id, prompt = prompt, options = options or {} }
    if extra then
        for key, value in pairs(extra) do out[key] = value end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- 注入依赖的取值包装（缺函数＝missing，抛错或形状不对＝invalid）
-- ---------------------------------------------------------------------------

local function call(deps, name, ctx, ...)
    local fn = deps and deps[name]
    if type(fn) ~= "function" then
        return nil, result("missing", "dependency_missing", { dependency = name })
    end
    local ok, value = pcall(fn, ctx, ...)
    if not ok then
        return nil, result("invalid", "dependency_failed",
            { dependency = name, error = tostring(value) })
    end
    return value
end

-- 骰点：d6 用于防御性位移与召回，d66 用于士气与近战表；值非法即 invalid。
local function roll(deps, ctx, purpose, size)
    local value, problem = call(deps, "die_roll", ctx, purpose, size)
    if problem then return nil, problem end
    if type(value) ~= "table" or value.value == nil then
        return nil, result("invalid", "die_roll_must_return_a_value",
            { dependency = "die_roll", purpose = purpose })
    end
    if purpose == "d6" then
        if not integer(value.value) or value.value < 1 or value.value > 6 then
            return nil, result("invalid", "d6_must_be_1_to_6", { purpose = purpose, value = value.value })
        end
    elseif not valid_die(value.value) then
        return nil, result("invalid", "ordered_d66_must_be_11_to_66",
            { purpose = purpose, value = value.value })
    end
    return value.value
end

-- ---------------------------------------------------------------------------
-- 单位数据校验（19.2.2、19.15）：错误用词与缺字段分别报 invalid／missing
-- ---------------------------------------------------------------------------

local function validateUnit(unit, role, trace)
    if type(unit) ~= "table" then
        return result("missing", role .. "_missing", trace)
    end
    if not nonEmpty(unit.id) then
        return result("missing", role .. "_id_missing", trace)
    end
    if not nonEmpty(unit.side) then
        return result(unit.side == nil and "missing" or "invalid",
            role .. "_side_missing_or_invalid", trace, { side = unit.side })
    end
    if not nonEmpty(unit.kind) or not KINDS[unit.kind] then
        return result(unit.kind == nil and "missing" or "invalid",
            role .. "_kind_missing_or_unknown", trace, { kind = unit.kind })
    end
    if unit.formation == nil then
        return result("missing", role .. "_formation_missing", trace)
    end
    if not FORMATIONS[unit.formation] then
        return result("invalid", "unknown_formation", trace, { formation = unit.formation })
    end
    if unit.state ~= nil and not UNIT_STATES[unit.state] then
        -- 混乱状态用词与 morale.lua 一致（20.1.4）：good／disorder／pgd。
        return result("invalid", "unknown_unit_state", trace, { state = unit.state })
    end
    if unit.artillery_state ~= nil
        and unit.artillery_state ~= "deployed" and unit.artillery_state ~= "limbered" then
        return result("invalid", "unknown_artillery_state", trace, { artillery_state = unit.artillery_state })
    end
    return nil
end

local function validateCavalry(unit, role, trace)
    local problem = validateUnit(unit, role, trace)
    if problem then return problem end
    if unit.kind ~= "cavalry" then
        return result("invalid", role .. "_must_be_cavalry", trace, { kind = unit.kind })
    end
    if not READINESS[unit.readiness] then
        return result(unit.readiness == nil and "missing" or "invalid",
            role .. "_readiness_missing_or_unknown", trace, { readiness = unit.readiness })
    end
    if not CAVALRY_CLASSES[unit.cavalry_class] then
        return result(unit.cavalry_class == nil and "missing" or "invalid",
            role .. "_cavalry_class_missing_or_unknown", trace, { cavalry_class = unit.cavalry_class })
    end
    if unit.formation ~= nil and not CAVALRY_FORMATIONS[unit.formation] then
        return result("invalid", role .. "_charge_formation_not_allowed",
            trace, { formation = unit.formation })
    end
    return nil
end

-- 19.15.4／19.15.5：疲劳与力竭的有效值倍率（印刷值必须显式给出，不假设）。
local readinessMultiplier = { ready = 1, fatigued = 1 / 2, exhausted = 1 / 3 }

-- 19.14.1：重骑兵＝印制移动力 ≤ 12，轻骑兵＝≥ 13；两侧不一致时以显式 cavalry_class 为准，
-- 但数据自相矛盾（印制移动力与声明类别冲突且未声明 override）报 invalid。
local function classFromMovement(printedMovement)
    if printedMovement <= 12 then return "heavy" end
    return "light"
end

local function unitTrace(unit, extra)
    local trace = { unit = unit and unit.id, side = unit and unit.side, kind = unit and unit.kind,
        formation = unit and unit.formation, readiness = unit and unit.readiness,
        cavalry_class = unit and unit.cavalry_class }
    if extra then
        for key, value in pairs(extra) do trace[key] = value end
    end
    return trace
end

-- ---------------------------------------------------------------------------
-- 19.2.1／19.17.1／19.18.2：冲锋区、反应区、机会冲锋区
-- ---------------------------------------------------------------------------

local CHARGE_DEPTH = {
    ready = { light = 5, heavy = 3 },
    fatigued = { light = 3, heavy = 2 },
    exhausted = { light = 0, heavy = 0 }
}

-- 19.2.1.1／19.17.1.1：处于骑兵连纵队的单位拥有延伸区（纵队区 + 侧面横队头部区）。
-- 每格不超过 4 兵力点的横队同理；是否满足由调用方按兵力点显式声明，不由本模块推断。
local function extendedZone(unit, spec)
    if type(spec) == "table" and spec.extended ~= nil then return spec.extended == true end
    if not nonEmpty(unit.formation) then return nil end
    if unit.formation == "cavalry_column" then return true end
    if unit.formation == "line" then
        if type(unit.strength) ~= "number" or type(unit.hexes) ~= "number" or unit.hexes <= 0 then
            return nil
        end
        return unit.strength / unit.hexes <= 4
    end
    return false
end

-- spec = { kind = "charge"|"reaction"|"opportunity", unit = <骑兵>, hexes = <正面格边外扩形状>,
--          extended = <可选布尔，覆盖 19.17.1.1 推断>, rule = <可选条文号> }
-- hexes 是调用方按地图几何给出的「自每个正面格边向外延伸」的格子集合，形如
--   { { hex = <键>, depth = <格数>, edge_index = <可选正面格边序号> }, ... }。
-- depth 缺失时报 missing（不通约成 0）；depth 大于本条深度上限或非整数时报 invalid。
function M.zone(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if not nonEmpty(spec.kind) or not ZONE_KINDS[spec.kind] then
        return result(spec.kind == nil and "missing" or "invalid",
            "zone_kind_missing_or_unknown", { kind = spec.kind })
    end
    local unit = spec.unit
    -- 19.2.2：非冲锋阵型（如行军纵队）在本条已有专门理由，须先于通用单位校验报出；
    -- 两者同为 invalid，仅理由不同，故不改变其它入口的既有判定。
    if spec.kind == "charge" and type(unit) == "table"
        and unit.formation ~= nil and not CAVALRY_FORMATIONS[unit.formation] then
        return result("invalid", "charge_requires_line_or_cavalry_column",
            unitTrace(unit, { zone_kind = spec.kind, rule = spec.rule }), { formation = unit.formation })
    end
    local problem = validateCavalry(unit, "unit", { zone_kind = spec.kind })
    if problem then return problem end
    local trace = unitTrace(unit, { zone_kind = spec.kind, rule = spec.rule })
    if unit.readiness == "exhausted" then
        -- 19.15.5：力竭骑兵不得发起任何类型的冲锋（含反应冲锋），也不得进行反应移动。
        return result("none", "exhausted_cannot_charge", trace, { zone = {}, depth = 0 })
    end
    if spec.kind == "charge" then
        if unit.formation ~= "line" and unit.formation ~= "cavalry_column" then
            return result("invalid", "charge_requires_line_or_cavalry_column",
                trace, { formation = unit.formation })
        end
        if not positiveInteger(unit.printed_movement) then
            return result(unit.printed_movement == nil and "missing" or "invalid",
                "printed_movement_missing_or_invalid", trace, { printed_movement = unit.printed_movement })
        end
    end
    if type(spec.hexes) ~= "table" then
        return result("missing", "front_edge_hexes_missing", trace)
    end
    if #spec.hexes == 0 then
        return result("missing", "front_edge_hexes_empty", trace)
    end

    local depth
    if spec.kind == "charge" then
        depth = CHARGE_DEPTH[unit.readiness][unit.cavalry_class]
        if unit.formation == "cavalry_column" then
            -- 19.2.1.1：5 MP 上限只适用于队首；其余各波即使超出仍可命中。
            trace.column_head_relaxation = true
        end
    elseif spec.kind == "reaction" then
        depth = CHARGE_DEPTH[unit.readiness][unit.cavalry_class]
    else
        -- 19.18.2：机会冲锋区形状同反应区，深度仅 2 格。
        depth = math.min(2, CHARGE_DEPTH[unit.readiness][unit.cavalry_class])
    end
    trace.depth_limit = depth
    trace.extended = extendedZone(unit, spec)

    if spec.kind ~= "charge" and spec.kind ~= "reaction" then
        -- 机会冲锋只需要形状；延伸区对机会冲锋同样成立，但深度仍为 2。
    end

    local zone, seen = {}, {}
    for index, entry in ipairs(spec.hexes) do
        if type(entry) ~= "table" then
            return result("invalid", "front_edge_hexes_entry_must_be_a_table", trace, { index = index })
        end
        if entry.hex == nil then
            return result("missing", "front_edge_hex_missing", trace, { index = index })
        end
        if not nonEmpty(entry.hex) then
            return result("invalid", "front_edge_hex_must_be_a_non_empty_string", trace, { index = index })
        end
        if entry.depth == nil then
            return result("missing", "hex_depth_missing", trace, { hex = entry.hex, index = index })
        end
        if not integer(entry.depth) or entry.depth < 0 then
            return result("invalid", "hex_depth_must_be_a_non_negative_integer",
                trace, { hex = entry.hex, depth = entry.depth })
        end
        if entry.depth > depth then
            return result("invalid", "hex_depth_beyond_zone_limit",
                trace, { hex = entry.hex, depth = entry.depth, limit = depth })
        end
        if not seen[entry.hex] then
            seen[entry.hex] = true
            zone[#zone + 1] = { hex = entry.hex, depth = entry.depth, edge_index = entry.edge_index }
        end
    end
    return result("ok", nil, trace, { zone = zone, depth = depth, kind = spec.kind })
end

-- ---------------------------------------------------------------------------
-- 19.2.1／19.2.2.2：冲锋移动的可达格与横队扩展／收拢上限
-- ---------------------------------------------------------------------------

local function hexSet(zone)
    local set = {}
    for _, entry in ipairs(zone) do set[entry.hex] = entry.depth end
    return set
end

-- spec = { unit = <骑兵>, origin = <格>, charge_id, zone = <M.zone 的 zone>,
--          deps = { neighbors, step_cost }, mp_limit = <可选，默认 5>, allow_leave_zone = <默认 false>,
--          blocked = <可选 { [hex]=true } 禁止地形>, prohibits_entry = <可选函数或表> }
-- 19.2.5：禁止地形不得进入；19.2.4：通用阵型地形中止冲锋；两者都由调用方在
-- spec.blocked／deps.step_cost 中声明，本模块只按声明排除，不猜地形。
function M.reach(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if type(spec.deps) ~= "table" then
        return result("missing", "deps_missing", { dependency = "deps" })
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "reach" })
    if problem then return problem end
    local trace = unitTrace(unit, { stage = "charge_movement", charge_id = spec.charge_id })
    if unit.readiness == "exhausted" then
        return result("none", "exhausted_cannot_charge", trace, { reachable = {} })
    end
    if not nonEmpty(spec.origin) then
        return result("missing", "origin_hex_missing", trace)
    end
    if type(spec.zone) ~= "table" then
        return result("missing", "charge_zone_missing", trace)
    end
    if #spec.zone == 0 then
        return result("missing", "charge_zone_empty", trace)
    end
    local mp_limit = spec.mp_limit
    if mp_limit == nil then mp_limit = 5 end
    if not positiveInteger(mp_limit) then
        return result("invalid", "mp_limit_must_be_a_positive_integer", trace, { mp_limit = mp_limit })
    end
    if unit.formation == "cavalry_column" and spec.wave ~= nil then
        -- 19.2.1.1：后续各波即使超出 5 MP 上限仍可命中。
        if not positiveInteger(spec.wave) then
            return result("invalid", "wave_must_be_a_positive_integer", trace, { wave = spec.wave })
        end
    end

    local zone_depth = hexSet(spec.zone)
    local blocked = spec.blocked or {}
    local best, order = { [spec.origin] = 0 }, { spec.origin }
    local head = 1
    local frontier = { spec.origin }
    while head <= #frontier do
        local from = frontier[head]
        head = head + 1
        local spent = best[from]
        local neighbors, nproblem = call(spec.deps, "neighbors", spec, from)
        if nproblem then return nproblem end
        if type(neighbors) ~= "table" then
            return result("invalid", "neighbors_must_return_a_table",
                trace, { hex = from, value = type(neighbors) })
        end
        for _, to in ipairs(neighbors) do
            if not nonEmpty(to) then
                return result("invalid", "neighbor_hex_must_be_a_non_empty_string", trace, { hex = from })
            end
            if blocked[to] then
                -- 19.2.5：禁止地形不得进入；不进入即不继续扩张。
            else
                local cost, cproblem = call(spec.deps, "step_cost", spec, from, to)
                if cproblem then return cproblem end
                if cost ~= nil then
                    if not integer(cost) or cost < 0 then
                        return result("invalid", "step_cost_must_be_a_non_negative_integer",
                            trace, { from = from, to = to, cost = cost })
                    end
                    local total = spent + cost
                    if (not spec.allow_leave_zone) and zone_depth[to] == nil and to ~= spec.origin then
                        -- 19.2.1：骑兵不得离开其冲锋区（冲锋区边缘仍可冲锋，见此检查之外）。
                    elseif total <= mp_limit then
                        if best[to] == nil or total < best[to] then
                            best[to] = total
                            order[#order + 1] = to
                            frontier[#frontier + 1] = to
                        end
                    elseif best[to] == nil then
                        -- 19.2.1：超过 mp_limit 的格不得进入，也不由它继续扩张；
                        -- 但逐格累计 MP 仍如实记入 mp（该格不进 reachable）。
                        best[to] = total
                    end
                end
            end
        end
    end

    local reachable = {}
    for _, hex in ipairs(order) do
        if hex ~= spec.origin then
            reachable[#reachable + 1] = { hex = hex, mp = best[hex], depth = zone_depth[hex] }
        end
    end
    trace.origin = spec.origin
    trace.mp_limit = mp_limit
    return result("ok", nil, trace, { reachable = reachable, mp = best })
end

-- 19.2.2.2：横队冲锋期间每向前 1 格可尝试延伸或收拢 1 格，每格一次士气检定。
-- 失败即冲锋结束且陷入混乱，并因进行过冲锋而疲劳（19.15.1）。
function M.extendLine(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "extend_line" })
    if problem then return problem end
    local trace = unitTrace(unit, { stage = "extend_line", rule = "19.2.2.2" })
    if unit.formation ~= "line" then
        return result("invalid", "extend_requires_line_formation", trace, { formation = unit.formation })
    end
    if not positiveInteger(spec.steps) then
        return result(spec.steps == nil and "missing" or "invalid",
            "extend_steps_missing_or_invalid", trace, { steps = spec.steps })
    end
    if spec.kind ~= nil and spec.kind ~= "extend" and spec.kind ~= "contract" then
        return result("invalid", "unknown_extend_kind", trace, { kind = spec.kind })
    end
    local kind = spec.kind or "extend"
    -- 每一格收拢／扩张都要一次 20.1 士气检定；检定由调用方的 morale 模块完成，本模块只收结果。
    if type(spec.morale) ~= "table" or type(spec.morale.status) ~= "string" then
        return result("missing", "extend_morale_result_missing", trace)
    end
    local results = spec.morale.results
    if type(results) ~= "table" then
        return result("missing", "extend_morale_results_missing", trace)
    end
    local checks, failed = {}, false
    for step = 1, spec.steps do
        local entry = results[step]
        if type(entry) ~= "table" or not nonEmpty(entry.outcome) then
            return result("missing", "extend_morale_outcome_missing", trace, { step = step })
        end
        if entry.outcome ~= "pass" and entry.outcome ~= "fail" then
            return result("invalid", "unknown_morale_outcome", trace, { step = step, outcome = entry.outcome })
        end
        checks[#checks + 1] = { step = step, outcome = entry.outcome, rules = { "19.2.2.2" } }
        if entry.outcome == "fail" then
            failed = true
            break
        end
    end
    if failed then
        -- 19.2.2.2：失败则该次冲锋结束、该骑兵陷入混乱，并因进行过冲锋而被标记为疲劳。
        return result("ok", nil, trace, {
            kind = kind, hexes_changed = #checks - 1, checks = checks,
            charge_ended = true, state_after = "disorder",
            readiness_after = (unit.readiness == "ready" and "fatigued" or unit.readiness)
        })
    end
    return result("ok", nil, trace, {
        kind = kind, hexes_changed = spec.steps, checks = checks, charge_ended = false
    })
end

-- ---------------------------------------------------------------------------
-- 19.2.7／19.2.7.1／19.2.7.2：潜在目标与必须宣布的目标
-- ---------------------------------------------------------------------------

-- spec = { unit = <冲锋骑兵>, charge_id, zone = <M.zone 的 zone 或 hex 集合>,
--          candidates = { { unit=<敌单位>, hex=, distance=, depth=, front=<bool>, los=<bool>,
--                           waiting_melee=<bool>, adjacent=<bool> }, ... },
--          targets = <可选，本次冲锋已宣布/已选择的目标堆叠 id 或格>,
--          already_charged = <可选，本回合已被本单位冲锋过的单位集合 { [id]=true }>,
--          grand_charge = <可选布尔> }
function M.targets(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "targets" })
    if problem then return problem end
    if type(spec.candidates) ~= "table" then
        return result("missing", "target_candidates_missing", { charge_id = spec.charge_id })
    end
    if type(spec.zone) ~= "table" then
        return result("missing", "charge_zone_missing", { charge_id = spec.charge_id })
    end
    local trace = unitTrace(unit, { stage = "targets", rule = "19.2.7", charge_id = spec.charge_id })
    local zone_depth = {}
    for _, entry in ipairs(spec.zone) do
        if type(entry) == "table" and entry.hex ~= nil then
            zone_depth[entry.hex] = entry.depth
        elseif nonEmpty(entry) then
            zone_depth[entry] = 0
        end
    end
    if next(zone_depth) == nil then
        return result("missing", "charge_zone_empty", trace)
    end

    local eligible, excluded, must_declare = {}, {}, {}
    for index, entry in ipairs(spec.candidates) do
        if type(entry) ~= "table" then
            return result("invalid", "candidate_must_be_a_table", trace, { index = index })
        end
        local target = entry.unit
        local targetProblem = validateUnit(target, "target", trace)
        if targetProblem then return targetProblem end
        local id = target.id
        local base = { unit = id, hex = entry.hex, rule = "19.2.7" }
        if entry.hex == nil then
            return result("missing", "candidate_hex_missing", trace, { unit = id })
        end
        if not nonEmpty(entry.hex) then
            return result("invalid", "candidate_hex_must_be_a_non_empty_string", trace, { unit = id })
        end
        if entry.distance == nil then
            return result("missing", "candidate_distance_missing", trace, { unit = id })
        end
        if not integer(entry.distance) or entry.distance < 0 then
            return result("invalid", "candidate_distance_must_be_a_non_negative_integer",
                trace, { unit = id, distance = entry.distance })
        end
        if entry.front == nil then
            return result("missing", "candidate_front_flag_missing", trace, { unit = id })
        end
        if type(entry.front) ~= "boolean" then
            return result("invalid", "candidate_front_flag_must_be_boolean", trace, { unit = id })
        end
        local inZone = zone_depth[entry.hex] ~= nil
        if entry.depth ~= nil and inZone then
            zone_depth[entry.hex] = entry.depth
        end
        if target.side == unit.side then
            excluded[#excluded + 1] = { unit = id, reason = "friendly_unit" }
        elseif not inZone then
            excluded[#excluded + 1] = { unit = id, reason = "outside_charge_zone" }
        elseif not entry.front then
            -- 19.2.7：只有位于冲锋单位正面的敌方战斗单位才可作为目标。
            excluded[#excluded + 1] = { unit = id, reason = "not_in_front" }
        elseif entry.waiting_melee and not spec.grand_charge then
            -- 19.2.7.1：不得冲锋已在等待近战的目标（大冲锋例外）。
            excluded[#excluded + 1] = { unit = id, reason = "already_waiting_melee" }
        elseif spec.already_charged and spec.already_charged[id] then
            excluded[#excluded + 1] = { unit = id, reason = "already_charged_this_turn" }
        else
            local item = { unit = id, hex = entry.hex, distance = entry.distance,
                depth = zone_depth[entry.hex], front = true, los = entry.los,
                adjacent = entry.adjacent == true, kind = target.kind, formation = target.formation }
            eligible[#eligible + 1] = item
            -- 19.2.7：位于 2 格以内且有 LOS 时必须宣布该单位是否为该次冲锋的目标。
            if entry.distance <= 2 then
                must_declare[#must_declare + 1] = item
            end
        end
    end
    if #eligible == 0 then
        -- 19.2.3：冲锋区内必须存在潜在目标，否则不得宣布冲锋。
        return result("missing", "no_potential_target", trace, { eligible = {}, excluded = excluded })
    end
    -- 19.2.7：宣布的目标必须是本次冲锋的潜在目标；未宣布者本回合不得再被同一骑兵冲锋。
    local want = spec.targets
    if want ~= nil then
        if type(want) ~= "table" or #want == 0 then
            return result("invalid", "declared_targets_must_be_a_non_empty_list", trace)
        end
        local keys = {}
        for index, entry in ipairs(want) do
            local key
            if type(entry) == "table" then key = entry.unit or entry.hex end
            if key == nil then key = entry end
            if not nonEmpty(key) then
                return result("invalid", "declared_target_key_must_be_a_non_empty_string",
                    trace, { index = index })
            end
            keys[key] = true
        end
        local declared = {}
        for _, item in ipairs(eligible) do
            if keys[item.unit] or keys[item.hex] then
                declared[item.unit] = { unit = item.unit, hex = item.hex }
            end
        end
        if next(declared) == nil then
            return result("invalid", "declared_target_not_among_potential_targets", trace,
                { targets = want })
        end
        trace.declared = declared
    end
    return result("ok", nil, trace, {
        eligible = eligible, excluded = excluded, must_declare = must_declare,
        must_declare_count = #must_declare
    })
end

-- ---------------------------------------------------------------------------
-- 19.15：就绪、疲劳与力竭
-- ---------------------------------------------------------------------------

-- spec = { unit = <骑兵>, printed_movement, printed_melee, lance_bonus?, hexes?, mp_spent?,
--          melee_hexes?, basic_order?, confusion?, night? }
-- 返回有效移动与有效近战值；缺印刷值报 missing，不按 0 计算。
function M.readiness(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "readiness" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.15" })
    local printedMovement = spec.printed_movement
    if printedMovement == nil then printedMovement = unit.printed_movement end
    if not positiveInteger(printedMovement) then
        return result(printedMovement == nil and "missing" or "invalid",
            "printed_movement_missing_or_invalid", trace, { printed_movement = printedMovement })
    end
    local printedMelee = spec.printed_melee
    if printedMelee == nil then printedMelee = unit.printed_melee end
    if not positiveInteger(printedMelee) then
        return result(printedMelee == nil and "missing" or "invalid",
            "printed_melee_missing_or_invalid", trace, { printed_melee = printedMelee })
    end
    -- 19.14.1：印制移动力 12 或更少为重骑兵，13 或更多为轻骑兵；与声明类别冲突时报 invalid。
    local derived = classFromMovement(printedMovement)
    trace.derived_class = derived
    if unit.cavalry_class ~= derived and spec.class_override ~= true then
        return result("invalid", "cavalry_class_conflicts_with_printed_movement",
            trace, { declared = unit.cavalry_class, derived = derived })
    end

    local multiplier = readinessMultiplier[unit.readiness]
    local movement = math.floor(printedMovement * multiplier)
    local melee = printedMelee
    if unit.readiness == "fatigued" then
        melee = printedMelee / 2
    elseif unit.readiness == "exhausted" then
        melee = printedMelee / 3
    end
    if spec.confusion then
        -- 12.11.3：混乱单位近战值 ×1/2（疲劳且混乱即 1/4，力竭且混乱即 1/6）。
        if spec.confusion ~= true then
            return result("invalid", "confusion_flag_must_be_boolean", trace, { confusion = spec.confusion })
        end
        melee = melee / 2
    end
    if spec.basic_order then
        if spec.basic_order ~= true then
            return result("invalid", "basic_order_flag_must_be_boolean", trace)
        end
        -- 12.7.4：一般队形骑兵近战值 ×1/3。
        melee = melee / 3
    end
    trace.multiplier = multiplier
    -- 19.15.4／19.15.5：疲劳不得发起冲锋；力竭不得进行任何类型的冲锋与反应移动。
    local abilities = {
        can_charge = unit.readiness == "ready",
        can_reaction_charge = unit.readiness ~= "exhausted",
        can_opportunity_charge = unit.readiness ~= "exhausted",
        can_reaction_move = unit.readiness ~= "exhausted",
        can_pre_charge_retreat = unit.readiness ~= "exhausted",
        can_form_square = false
    }
    for key, value in pairs(abilities) do trace[key] = value end
    return result("ok", nil, trace, {
        movement = movement, melee = melee, multiplier = multiplier,
        printed_movement = printedMovement, printed_melee = printedMelee,
        can_charge = abilities.can_charge,
        can_reaction_charge = abilities.can_reaction_charge,
        can_opportunity_charge = abilities.can_opportunity_charge,
        can_reaction_move = abilities.can_reaction_move,
        can_pre_charge_retreat = abilities.can_pre_charge_retreat,
        can_form_square = abilities.can_form_square
    })
end

-- 19.15.1：参与近战（1）与进行骑兵冲锋／大冲锋（2）各失去一级；两者同时满足失去两级。
-- 目标身份或进行机会／反应冲锋不算「进行冲锋」。
function M.loseReadiness(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "lose_readiness" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.15.1" })
    if spec.melee ~= nil and type(spec.melee) ~= "boolean" then
        return result("invalid", "melee_flag_must_be_boolean", trace, { melee = spec.melee })
    end
    local charged = false
    if spec.charged ~= nil then
        if type(spec.charged) ~= "table" then
            return result("invalid", "charged_flag_must_be_boolean_or_charge_kind_table", trace)
        end
        if type(spec.charged) == "boolean" then
            charged = spec.charged
        else
            -- 只有「骑兵冲锋」与「大冲锋」计入；机会冲锋／反应冲锋不计（19.15.1）。
            charged = (spec.charged.cavalry == true) or (spec.charged.grand == true)
        end
    end
    local order = { ready = "fatigued", fatigued = "exhausted" }
    local levels = 0
    if spec.melee == true then levels = levels + 1 end
    if charged then levels = levels + 1 end
    if levels == 0 then
        return result("none", "no_readiness_loss_event", trace,
            { readiness = unit.readiness, levels = 0 })
    end
    local state = unit.readiness
    for _ = 1, levels do
        if order[state] then state = order[state] end
    end
    trace.levels = levels
    if state == unit.readiness then
        -- 19.15.1.1：不得自愿执行会超过力竭状态的行为；已达力竭则不再下降。
        return result("none", "already_exhausted", trace,
            { readiness = unit.readiness, levels = levels, capped = true })
    end
    return result("ok", nil, trace, { readiness = state, from = unit.readiness, levels = levels })
end

-- 19.15.1.3：反应移动、突击前撤退或冲锋前撤退耗费超过半数移动力者以力竭状态结束移动。
function M.retreatFatigue(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "retreat_fatigue" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.15.1.3", kind = spec.kind })
    if not positiveInteger(spec.available_mp) then
        return result(spec.available_mp == nil and "missing" or "invalid",
            "available_mp_missing_or_invalid", trace, { available_mp = spec.available_mp })
    end
    if spec.mp_spent == nil then
        return result("missing", "mp_spent_missing", trace)
    end
    if not integer(spec.mp_spent) or spec.mp_spent < 0 then
        return result("invalid", "mp_spent_must_be_a_non_negative_integer", trace, { mp_spent = spec.mp_spent })
    end
    if spec.kind ~= nil and spec.kind ~= "reaction_move"
        and spec.kind ~= "pre_assault_retreat" and spec.kind ~= "pre_charge_retreat" then
        return result("invalid", "unknown_retreat_kind", trace, { kind = spec.kind })
    end
    if spec.mp_spent * 2 > spec.available_mp then
        if unit.readiness == "exhausted" then
            return result("none", "already_exhausted", trace, { readiness = "exhausted" })
        end
        return result("ok", nil, trace, { readiness = "exhausted", from = unit.readiness })
    end
    return result("none", "retreat_within_half_mp", trace, { readiness = unit.readiness })
end

-- 19.15.3：重整阶段恢复备战度。criteria 由调用方显式给出（不得由本模块推断「未移动」）。
-- spec = { unit, criteria = { mp_half_or_less = <bool>, charged = <bool>,
--          retreat_over_half = <bool>, reaction_move_over_half = <bool>,
--          melee_without_keeping_readiness = <bool> }, printed_movement }
function M.recoverReadiness(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "recover_readiness" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.15.3" })
    local criteria = spec.criteria
    if type(criteria) ~= "table" then
        return result("missing", "recovery_criteria_missing", trace)
    end
    local fields = { "mp_half_or_less", "charged", "retreat_over_half",
        "reaction_move_over_half", "melee_without_keeping_readiness" }
    for _, name in ipairs(fields) do
        if criteria[name] == nil then
            -- trace 里也点出缺项，供调用方直接读取。
            trace.criterion = name
            return result("missing", "recovery_criterion_missing", trace, { criterion = name })
        end
        if type(criteria[name]) ~= "boolean" then
            return result("invalid", "recovery_criterion_must_be_boolean", trace, { criterion = name })
        end
    end
    local zeroMovement = criteria.mp_half_or_less == true
        and criteria.charged ~= true and criteria.retreat_over_half ~= true
        and criteria.reaction_move_over_half ~= true
        and criteria.melee_without_keeping_readiness ~= true
    local target, levels = unit.readiness, 0
    if criteria.charged == true or criteria.retreat_over_half == true
        or criteria.reaction_move_over_half == true or criteria.melee_without_keeping_readiness == true then
        trace.reason_code = "no_recovery_this_turn"
        return result("none", "recovery_conditions_not_met", trace,
            { readiness = unit.readiness, levels = 0 })
    end
    -- 19.15.3.2：完全未移动、未冲锋且未参与近战者恢复全部备战度。
    if zeroMovement then
        levels = ({ ready = 0, fatigued = 1, exhausted = 2 })[unit.readiness] or 0
        target = "ready"
        trace.zero_movement = true
    else
        -- 19.15.3.1：本次移动超过半数者不恢复，保持原备战度（报 ok 且 levels = 0）。
        target = unit.readiness
        levels = 0
    end
    if levels == 0 and target == unit.readiness and unit.readiness == "ready" then
        return result("none", "already_ready", trace, { readiness = unit.readiness, levels = 0 })
    end
    return result("ok", nil, trace, { readiness = target, from = unit.readiness, levels = levels })
end

-- ---------------------------------------------------------------------------
-- 19.6：对骑兵冲锋的抵抗掷骰
-- ---------------------------------------------------------------------------

local SHIFT_BY_D6 = { [1] = 0, [2] = 0, [3] = 0, [4] = 1, [5] = 1, [6] = 2 }

-- spec = { unit = <目标堆叠最上方单位>, deps = { die_roll }, stack = <morale 堆叠条目>,
--          morale = <morale.resolve 的返回值（已由调用方完成检定）>,
--          auto_resist = <可选布尔：方阵／通用阵型／特殊建筑 19.6.3>,
--          auto_resist_source = <可选字符串>, dice = <1-6，防御性位移骰>,
--          firepower = <该堆叠的防御射击火力值>，game_charge = <可选布尔，大冲锋 19.16.10>,
--          square_attempt = <可选结果>，leader_stacked = <可选布尔 19.3> }
-- 通过 → 火力值翻倍 + 位移 0/1/2；失败 → 混乱（已混乱则溃退）。
-- 自动抵抗仍需掷骰以决定其是否实施有效防御射击与位移（19.6.3）。
function M.resistCheck(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateUnit(unit, "target", { step = "resist_check", rule = "19.6" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.6", charge_kind = spec.charge_kind })
    if spec.auto_resist ~= nil and type(spec.auto_resist) ~= "boolean" then
        return result("invalid", "auto_resist_flag_must_be_boolean", trace)
    end
    local autoResist = spec.auto_resist == true
    if autoResist and spec.auto_resist_source ~= nil and not nonEmpty(spec.auto_resist_source) then
        return result("invalid", "auto_resist_source_must_be_a_non_empty_string", trace)
    end
    local dice = spec.dice
    if dice == nil then
        if type(spec.deps) ~= "table" then
            return result("missing", "deps_missing", { dependency = "deps" })
        end
        local rolled, rproblem = roll(spec.deps, spec, "d6", 6)
        if rproblem then return rproblem end
        dice = rolled
    end
    if not integer(dice) or dice < 1 or dice > 6 then
        return result("invalid", "defensive_shift_die_must_be_1_to_6", trace, { dice = dice })
    end
    if spec.firepower ~= nil and not integer(spec.firepower) then
        return result("invalid", "firepower_must_be_an_integer", trace, { firepower = spec.firepower })
    end
    trace.auto_resist = autoResist
    trace.auto_resist_source = spec.auto_resist_source
    trace.defensive_shift_die = dice

    local outcome, passed
    if autoResist then
        passed = true
        outcome = "auto_resist"
    else
        if type(spec.morale) ~= "table" or type(spec.morale.status) ~= "string" then
            return result("missing", "morale_result_missing", trace)
        end
        if spec.morale.status ~= "ok" then
            return result(spec.morale.status, spec.morale.reason or "morale_result_not_ok",
                trace, { morale = spec.morale })
        end
        local entry = spec.morale.results and spec.morale.results[1]
        if type(entry) ~= "table" or not nonEmpty(entry.outcome) then
            return result("missing", "morale_outcome_missing", trace)
        end
        if entry.outcome ~= "pass" and entry.outcome ~= "fail" then
            return result("invalid", "unknown_morale_outcome", trace, { outcome = entry.outcome })
        end
        passed = entry.outcome == "pass"
        outcome = passed and "pass" or "fail"
    end
    -- 19.16.10：面对大冲锋的抵抗掷骰士气检定 -12，且忽略骑兵「类型」；修正由调用方注入。
    local columnShift = SHIFT_BY_D6[dice]
    if not passed then
        -- 19.6 失败：陷入混乱；若已处于混乱则溃退。19.6.3 方阵／通用阵型／特殊建筑失败不混乱，
        -- 但其火力不翻倍，也不会获得任何防御性位移。
        local after = "disorder"
        if unit.state == "disorder" then after = "pgd" end
        if unit.formation == "square" or unit.formation == "general" then
            after = unit.state or "good"
        end
        local mustConsolidate = (unit.hexes ~= nil and unit.hexes > 1)
            and (after == "disorder" or after == "pgd")
        return result("ok", nil, trace, {
            passed = false, outcome = outcome, defensive_shift = 0, firepower_multiplier = 1,
            effective_defensive_fire = false,
            state_after = after, disordered = after == "disorder", pgd = after == "pgd",
            must_consolidate = mustConsolidate,
            consolidate_rule = mustConsolidate and "19.6.2" or nil
        })
    end
    local firepowerMultiplier = 2
    local doubled = spec.firepower and (spec.firepower * firepowerMultiplier) or nil
    local fields = {
        passed = true, outcome = outcome, defensive_shift = columnShift,
        firepower_multiplier = firepowerMultiplier, defensive_firepower = doubled,
        effective_defensive_fire = true,
        state_after = unit.state
    }
    if outcome == "auto_resist" then
        -- 19.6.3：自动抵抗仍须掷骰，决定其是否实施有效防御射击并获得位移。
        fields.auto_resist_roll = dice
    end
    return result("ok", nil, trace, fields)
end

-- ---------------------------------------------------------------------------
-- 19.3／19.4／19.5／19.7：防御方的反应候选与强制项
-- ---------------------------------------------------------------------------

local RESIST_KINDS = {
    auto_resist = true, resist_roll = true, reaction_charge = true,
    pre_charge_retreat = true, square_attempt = true, reformed_square_attempt = true,
    must_rout = true, cannot_retreat_rout = true, join_square = true, spike_guns = true
}

-- spec = { charge = { id, kind, unit }, target = <敌单位>, distance = <可选>,
--          cavalry_movement = <冲锋骑兵印制移动力>, target_movement = <目标印制移动力>,
--          stacked_infantry = <可选 { unit=, limbered_artillery_stacked=<bool> }>,
--          stacked_leader = <可选布尔>, skirmish_can_rally = <可选布尔>,
--          target_is_quiet = <可选布尔：目标已成功抵抗 19.6.1>, los = <可选布尔> }
function M.reactions(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if type(spec.charge) ~= "table" then
        return result("missing", "charge_missing")
    end
    local charger = spec.charge.unit
    local problem = validateCavalry(charger, "charge_unit", { step = "reactions" })
    if problem then return problem end
    local target = spec.target
    local targetProblem = validateUnit(target, "target", { step = "reactions" })
    if targetProblem then return targetProblem end
    local trace = unitTrace(target, { rule = "19.3", charge_id = spec.charge.id,
        charge_kind = spec.charge.kind, charger = charger.id })
    if spec.charge.kind ~= nil and not CHARGES[spec.charge.kind] then
        return result("invalid", "unknown_charge_kind", trace, { kind = spec.charge.kind })
    end
    if spec.stacked_infantry ~= nil then
        if type(spec.stacked_infantry) ~= "table" or not nonEmpty(spec.stacked_infantry.unit) then
            return result("invalid", "stacked_infantry_must_be_a_unit_record", trace)
        end
        if spec.stacked_infantry.limbered_artillery_stacked ~= nil
            and type(spec.stacked_infantry.limbered_artillery_stacked) ~= "boolean" then
            return result("invalid", "limbered_artillery_flag_must_be_boolean", trace)
        end
    end

    local candidates, forced = {}, {}
    local function offer(kind, mandatory, rule, note)
        local item = { kind = kind, mandatory = mandatory == true, rule = rule, note = note }
        candidates[#candidates + 1] = item
        if item.mandatory then forced[#forced + 1] = item end
    end

    -- 布尔标志一律显式校验：nil 与 false 在规则含义上不同，不得互相顶替。
    local FLAGS = { "target_is_quiet", "los", "has_ammo", "stacked_leader" }
    for _, name in ipairs(FLAGS) do
        if spec[name] ~= nil and type(spec[name]) ~= "boolean" then
            return result("invalid", name .. "_flag_must_be_boolean", trace,
                { flag = name, value = spec[name] })
        end
    end
    if spec.charge.kind == "opportunity" and target.kind ~= "cavalry" then
        -- 19.18.5：作为机会冲锋目标的单位不得针对该机会冲锋尝试结成方阵或集结方阵。
        trace.opportunity_target_no_square = true
    end

    if spec.target_is_quiet == true then
        -- 19.6.1：一旦成功抵抗即视为已抵抗，即使又被其他冲锋单位冲锋。
        trace.already_resisted = true
        offer("resist_roll", true, "19.6", "already_resisted")
    elseif target.state == "pgd"
        or (target.formation == "march_column" and target.kind ~= "infantry") then
        -- 19.3：已处于 PGD、或（步兵以外的）行军队列的单位接触时变为 PGD 并溃退，受追击（19.11）影响。
        -- 19.7.2：行军队列步兵改试重整方阵，见下方步兵分支。
        offer("must_rout", true, "19.3", "pgd_or_march_column")
    elseif target.kind == "cavalry" then
        if target.state == "disorder" then
            -- 19.3：处于混乱的战斗单位必须尝试抵抗，且不得尝试组成方阵。
            offer("resist_roll", true, "19.6", "disordered_must_resist")
        elseif target.formation == "square" or target.formation == "general" then
            offer("auto_resist", true, "19.6.3", "auto_resist_still_rolls")
        elseif target.formation == "skirmish" then
            -- 19.3／19.4.2：骑兵散兵必须尝试集结并抵抗，否则溃退。
            offer("resist_roll", true, "19.3", "cavalry_skirmisher_must_rally_or_rout")
        else
            -- 19.5.1：良好秩序、未力竭、印制移动力高于冲锋骑兵者可冲锋前撤退或抵抗。
            -- 两侧印制移动力都必须由调用方显式给出（T21：缺料报缺，不代取单位字段）。
            local movement = spec.target_movement
            local chargerMovement = spec.cavalry_movement
            if movement == nil then
                return result("missing", "target_movement_missing", trace, { unit = target.id })
            end
            if chargerMovement == nil then
                return result("missing", "charge_movement_missing", trace, { unit = charger.id })
            end
            if not integer(movement) or not integer(chargerMovement) then
                return result("invalid", "movement_values_must_be_integers", trace,
                    { target_movement = movement, cavalry_movement = chargerMovement })
            end
            trace.target_movement = movement
            trace.charger_movement = chargerMovement
            if target.readiness == "exhausted" then
                offer("resist_roll", true, "19.5.1", "exhausted_target_cannot_retreat")
            elseif movement > chargerMovement then
                offer("pre_charge_retreat", false, "19.5.1")
                offer("resist_roll", false, "19.6")
            else
                -- 印制移动力不高于冲锋者：只能抵抗（骑兵被冲锋时自动抵抗，仍掷抵抗骰看防御射击）。
                offer("resist_roll", true, "19.6", "cavalry_auto_resist")
            end
            if spec.charge.kind == "opportunity" then
                -- 19.18.5：机会冲锋的目标不得尝试结成方阵或集结方阵。
                trace.opportunity_target_no_square = true
            end
        end
        if spec.charge.kind == "reaction" then
            -- 19.17.3：反应冲锋的目标不得进行冲锋前撤退。
            local kept = {}
            for _, item in ipairs(candidates) do
                if item.kind == "pre_charge_retreat" then
                    item.excluded = "reaction_charge_target_cannot_retreat"
                else
                    kept[#kept + 1] = item
                end
            end
            candidates = kept
        end
    elseif target.kind == "infantry" then
        if target.state == "disorder" then
            offer("resist_roll", true, "19.6", "disordered_must_resist")
        elseif target.formation == "square" or target.formation == "general" then
            offer("auto_resist", true, "19.6.3", "auto_resist_still_rolls")
        elseif target.formation == "march_column" then
            offer("reformed_square_attempt", false, "19.7.2")
            offer("resist_roll", false, "19.6")
        elseif target.formation == "skirmish" then
            offer("pre_charge_retreat", true, "19.4.1", "skirmisher_must_retreat")
            offer("reformed_square_attempt", false, "19.7.2")
        elseif target.formation == "line" or target.formation == "column" then
            local stacked = spec.stacked_infantry
            if stacked and stacked.limbered_artillery_stacked == true then
                -- 19.7：与挂车状态炮兵堆叠的步兵不得组成方阵；19.3 该堆叠必须进行抵抗掷骰。
                offer("resist_roll", true, "19.3", "limbered_artillery_stack_cannot_form_square")
                trace.square_prompt = false
            else
                offer("square_attempt", false, "19.7")
                offer("resist_roll", false, "19.6")
                trace.square_prompt = true
                if spec.los == false then
                    trace.los_note = "square_requires_los_by_player_confirmation"
                end
            end
        else
            return result("invalid", "unsupported_infantry_formation", trace, { formation = target.formation })
        end
    elseif target.kind == "artillery" then
        if target.artillery_state == nil then
            return result("missing", "artillery_state_missing", trace, { unit = target.id })
        end
        if target.artillery_state == "deployed" then
            if spec.stacked_infantry then
                -- 19.3：放列炮兵必须抵抗，或与将领及正在组成方阵的步兵堆叠则成为方阵一部分。
                if spec.stacked_leader == true then
                    offer("join_square", false, "19.3", "leader_and_square_infantry")
                end
                offer("resist_roll", true, "19.6")
                trace.artillery_in_stack = true
            else
                -- 19.1.2 第 1 步／18.10.3：无补给的放列炮兵单独位于一格则溃退。
                if spec.has_ammo == nil then
                    return result("missing", "artillery_ammo_supply_missing", trace, { unit = target.id })
                end
                if spec.has_ammo == false then
                    offer("must_rout", true, "18.10.3", "no_ammo_supply_deployed_artillery")
                else
                    -- T12：单独有补给的放列炮兵自动抵抗（仍掷骰决定有效防御射击）。
                    offer("auto_resist", true, "19.6", "supplied_deployed_artillery_auto_resist")
                    trace.auto_resist_reason = "supplied_deployed_artillery"
                end
            end
        elseif target.artillery_state == "limbered" then
            if spec.stacked_infantry then
                offer("resist_roll", true, "19.3", "limbered_artillery_with_infantry")
            else
                -- 18.10.2：单独位于一格的挂车炮兵接触时变为 PGD。
                offer("must_rout", true, "18.10.2", "limbered_artillery_alone")
            end
        else
            return result("invalid", "unknown_artillery_state", trace,
                { artillery_state = target.artillery_state })
        end
        if spec.stacked_leader ~= nil and type(spec.stacked_leader) ~= "boolean" then
            return result("invalid", "stacked_leader_flag_must_be_boolean", trace)
        end
    elseif target.kind == "caisson" then
        -- 弹药车不是战斗单位：19.2.7 的目标限于战斗单位。
        offer("no_reaction", true, "19.2.7", "caisson_is_not_a_combat_unit")
    else
        return result("invalid", "unsupported_target_kind", trace, { kind = target.kind })
    end

    for _, item in ipairs(candidates) do
        if not RESIST_KINDS[item.kind] then
            return result("invalid", "unknown_reaction_kind", trace, { kind = item.kind })
        end
    end
    trace.candidate_count = #candidates
    return result("ok", nil, trace, {
        candidates = candidates, forced = forced,
        must_choose = #candidates > 1,
        auto_resist = #forced == 1 and forced[1].kind == "auto_resist",
        retreat_eligible = false
    })
end

-- ---------------------------------------------------------------------------
-- 19.8 召回
-- ---------------------------------------------------------------------------

-- spec = { unit = <骑兵>, reason = <19.8.1 的触发>, deps = { die_roll }, dice = <可选 d6>,
--          table = <注入的召回表 { id, rows = { [die] = { success = <bool>|<roll> } } }>,
--          grand_charge = <可选布尔>, pursuit = <可选布尔> }
-- 成功结束冲锋／可换目标／可骑越；失败则继续冲锋、追击或近战为强制。
function M.recall(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "recall" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.8", reason = spec.reason,
        pursuit = spec.pursuit == true, grand_charge = spec.grand_charge == true })
    if spec.grand_charge == true then
        -- 19.16.12：参与大冲锋的骑兵单位不得召回。
        return result("none", "grand_charge_cannot_recall", trace, { allowed = false })
    end
    local reason = spec.reason
    if not nonEmpty(reason) then
        return result("missing", "recall_reason_missing", trace)
    end
    local allowed, note
    if reason == "target_pre_charge_retreat" then
        allowed, note = true, "before_first_pursuit_hex"
    elseif reason == "retreat_through_friendly_unit" then
        allowed, note = true, "friendly_unit_crossed"
    elseif reason == "target_pgd_after_resist_or_melee" then
        allowed, note = true, "at_pursuit_start"
    elseif reason == "target_pgd_after_square_attempt" then
        allowed, note = true, "at_square_attempt_result"
    elseif reason == "target_formed_square" then
        allowed, note = true, "at_square_result"
    elseif reason == "light_cavalry_anytime_before_contact" then
        -- 19.8.2：轻骑兵无需先宣布目标。
        if unit.cavalry_class ~= "light" then
            return result("invalid", "only_light_cavalry_may_recall_before_contact", trace,
                { cavalry_class = unit.cavalry_class })
        end
        allowed, note = true, "light_cavalry_before_contact"
    elseif reason == "pursuit_option" then
        if spec.pursuit ~= true then
            return result("invalid", "pursuit_recall_requires_pursuit_flag", trace)
        end
        -- 19.11.3：只能在近战程序的追击步骤开始时尝试。
        allowed, note = true, "at_pursuit_step_start"
    else
        return result("invalid", "unknown_recall_reason", trace, { reason = reason })
    end
    if not allowed then
        return result("none", "recall_not_allowed_here", trace, { allowed = false })
    end
    trace.note = note
    if type(spec.table) ~= "table" then
        return result("missing", "recall_table_missing", trace)
    end
    local rows = spec.table.rows
    if type(rows) ~= "table" then
        return result("missing", "recall_table_rows_missing", trace, { table = spec.table.id })
    end
    local die = spec.dice
    if die == nil then
        if type(spec.deps) ~= "table" then
            return result("missing", "deps_missing", { dependency = "deps" })
        end
        local rolled, rproblem = roll(spec.deps, spec, "d6", 6)
        if rproblem then return rproblem end
        die = rolled
    end
    if not integer(die) or die < 1 or die > 6 then
        return result("invalid", "recall_die_must_be_1_to_6", trace, { dice = die })
    end
    local row = rows[die]
    if row == nil then row = rows[tostring(die)] end
    if type(row) ~= "table" then
        return result("missing", "recall_table_cell_missing", trace,
            { die = die, table = spec.table.id })
    end
    if row.success == nil then
        return result("missing", "recall_cell_success_missing", trace, { die = die })
    end
    if type(row.success) ~= "boolean" then
        return result("invalid", "recall_cell_success_must_be_boolean", trace, { die = die })
    end
    trace.die = die
    if row.success then
        return result("ok", nil, trace, { success = true, die = die,
            may_end_charge = true, may_choose_new_target = true, may_ride_over_square = true })
    end
    return result("ok", nil, trace, { success = false, die = die, forced = true,
        must_continue_charge = true, must_pursue = spec.pursuit == true })
end

-- ---------------------------------------------------------------------------
-- 19.14 骑兵近战修正
-- ---------------------------------------------------------------------------

-- spec = { unit = <骑兵>, modifiers = <注入的修正表 {columns=..., rows={{code=,amount=,kind=...}} }>,
--          shots = <可选，已判定的逐条修正 { { code=, amount=, kind=, rules= }, ... }>,
--          conditions = <可选 { heavy_vs_light=<bool>, ... }>,
--          lance_bonus = <可选整数 19.14.3>, lance_hexes = <可选整数>, attacking = <bool>,
--          hexes = <可选参战与部署格数>, melee_hexes = <可选>, casualties_percent = <可选> }
-- 表内行按 code 查；本模块不做文字解析，也绝不为缺失行填 0。
function M.modifiers(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "modifiers" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.14", attacking = spec.attacking == true })
    if type(spec.modifiers) ~= "table" then
        return result("missing", "melee_modifier_table_missing", trace)
    end
    local rows = spec.modifiers.rows
    if type(rows) ~= "table" then
        return result("missing", "melee_modifier_rows_missing", trace, { table = spec.modifiers.id })
    end
    local entries, seen = {}, {}
    local function add(code, amount, kind, rules, note)
        if code == nil then
            return result("missing", "modifier_code_missing", trace)
        end
        if amount == nil then
            return result("missing", "modifier_amount_missing", trace, { code = code })
        end
        if not integer(amount) then
            return result("invalid", "modifier_amount_must_be_an_integer", trace, { code = code, amount = amount })
        end
        entries[#entries + 1] = { code = code, amount = amount, kind = kind or "linear",
            rules = rules, note = note }
        return nil
    end
    if spec.shots ~= nil then
        if type(spec.shots) ~= "table" then
            return result("invalid", "shots_must_be_a_table", trace)
        end
        for index, shot in ipairs(spec.shots) do
            if type(shot) ~= "table" or shot.code == nil then
                return result("invalid", "shot_entry_requires_code", trace, { index = index })
            end
            local row = rows[shot.code]
            local amount = shot.amount
            if amount == nil then
                -- 只有缺金额时才必须查表；shot 自带 amount（如 19.14.3 长枪加成）无需表行。
                if row == nil then
                    return result("missing", "modifier_row_missing", trace, { code = shot.code })
                end
                amount = row.amount
            end
            if amount == nil then
                return result("missing", "modifier_amount_missing", trace, { code = shot.code })
            end
            local kind = shot.kind or (row and row.kind) or "linear"
            local problemAdd = add(shot.code, amount, kind, (row and row.rules) or shot.rules, shot.note)
            if problemAdd then return problemAdd end
            seen[shot.code] = true
        end
    end
    for code, row in pairs(rows) do
        if not seen[code] and type(row) == "table" and row.active == true then
            local problemAdd = add(code, row.amount, row.kind, row.rules, row.note)
            if problemAdd then return problemAdd end
            seen[code] = true
        end
    end

    local meleeValue = spec.base_melee
    if meleeValue == nil then meleeValue = unit.printed_melee end
    if meleeValue == nil then
        return result("missing", "printed_melee_missing", trace)
    end
    if not integer(meleeValue) or meleeValue <= 0 then
        return result("invalid", "base_melee_must_be_a_positive_integer", trace, { base_melee = meleeValue })
    end
    local multiplier, additive, ratio = 1, 0, 1
    for _, entry in ipairs(entries) do
        if entry.code == "lance_bonus" then
            additive = additive + entry.amount
        else
            multiplier = multiplier * entry.amount
        end
    end
    local value = meleeValue * multiplier
    if spec.hexes ~= nil then
        if unit.formation == "cavalry_column" or unit.formation == "line" or unit.formation == "skirmish" then
            if spec.melee_hexes == nil then
                return result("missing", "melee_hexes_missing", trace, { code = "partial_hexes" })
            end
            if not positiveInteger(spec.melee_hexes) or not positiveInteger(spec.hexes) then
                return result("invalid", "hex_counts_must_be_positive_integers", trace,
                    { hexes = spec.hexes, melee_hexes = spec.melee_hexes })
            end
            if spec.melee_hexes > spec.hexes then
                return result("invalid", "melee_hexes_exceed_deployed_hexes", trace,
                    { hexes = spec.hexes, melee_hexes = spec.melee_hexes })
            end
            ratio = spec.melee_hexes / spec.hexes
            value = value * ratio
        end
    end
    trace.additive = additive
    trace.multiplier = multiplier
    trace.ratio = ratio
    return result("ok", nil, trace, {
        modifiers = entries, additive = additive, multiplier = multiplier,
        base_melee = meleeValue, hex_ratio = ratio,
        value = value + additive,
        rule = "19.14"
    })
end

-- ---------------------------------------------------------------------------
-- 19.9／19.2.8／19.2.9 近战次序与逐场结算
-- ---------------------------------------------------------------------------

-- 19.9.1：比率向下取整到突击近战表最接近的比率列，并按防御性位移左移列。
-- spec = { attacker_melee, defender_melee, column_shift = <防御性位移数>,
--          columns = <注入的列定义 { {id=, numerator=, denominator=}, ... }> 或 engine/fire 的表 }
function M.odds(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if not positiveInteger(spec.attacker_melee) then
        return result(spec.attacker_melee == nil and "missing" or "invalid",
            "attacker_melee_missing_or_invalid", { attacker_melee = spec.attacker_melee })
    end
    if not positiveInteger(spec.defender_melee) then
        return result(spec.defender_melee == nil and "missing" or "invalid",
            "defender_melee_missing_or_invalid", { defender_melee = spec.defender_melee })
    end
    local shift = spec.column_shift or 0
    if not integer(shift) or shift < 0 then
        return result("invalid", "defensive_shift_must_be_a_non_negative_integer",
            { column_shift = spec.column_shift })
    end
    if type(spec.columns) ~= "table" or #spec.columns == 0 then
        return result("missing", "melee_columns_missing", { rule = "19.9.1" })
    end
    local attacker, defender = spec.attacker_melee, spec.defender_melee
    for index, column in ipairs(spec.columns) do
        if type(column) ~= "table" or not nonEmpty(column.id)
            or not (type(column.numerator) == "number" and column.numerator > 0)
            or not (type(column.denominator) == "number" and column.denominator > 0) then
            return result("invalid", "invalid_melee_column", { index = index })
        end
    end
    -- 19.9.1：低于 1:3 按 1:3；高于 5:1 按 5:1；其余取不超过实际比值的最大列。
    local exact = attacker / defender
    local printed, printedIndex = spec.columns[1], 1
    for position, column in ipairs(spec.columns) do
        if attacker * column.denominator >= defender * column.numerator then
            printed, printedIndex = column, position
        else
            break
        end
    end
    local chosen = printed
    local index = printedIndex - shift
    if index < 1 then
        return result("invalid", "defensive_shift_leaves_table", {
            column_shift = shift, column = chosen.id, columns = #spec.columns
        })
    end
    local final = spec.columns[index]
    return result("ok", nil, {
        attacker_melee = attacker, defender_melee = defender,
        exact_ratio = exact, printed_column = chosen.id, column_shift = shift,
        rule = "19.9.1"
    }, {
        column = final.id, column_index = index, printed_column = chosen.id,
        column_shift = shift, exact_ratio = exact,
        numerator = final.numerator, denominator = final.denominator
    })
end

-- 19.1.2 第 5 步：掷 2 骰 + 防御射击修正 + 将领近战修正，查突击近战表。
-- spec = { deps = { die_roll }, dice = <可选 d66>, dice_shift = <每点伤亡 -6 等>,
--          table = <注入的近战表>, column = <列 id>, leader_modifier = <可选> }
function M.meleeRoll(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local dice = spec.dice
    if dice == nil then
        if type(spec.deps) ~= "table" then
            return result("missing", "deps_missing", { dependency = "deps" })
        end
        local rolled, rproblem = roll(spec.deps, spec, "d66", 36)
        if rproblem then return rproblem end
        dice = rolled
    end
    if not valid_die(dice) then
        return result("invalid", "melee_roll_must_be_ordered_2d6", { dice = dice })
    end
    local shift = spec.dice_shift or 0
    if not integer(shift) then
        return result("invalid", "dice_shift_must_be_an_integer", { dice_shift = spec.dice_shift })
    end
    local leader = spec.leader_modifier or 0
    if not integer(leader) then
        return result("invalid", "leader_modifier_must_be_an_integer", { leader_modifier = spec.leader_modifier })
    end
    local tens, ones = math.floor(dice / 10), dice % 10
    local index = (tens - 1) * 6 + ones - 1 + shift
    if index < 0 or index >= 36 then
        return result("invalid", "modified_melee_roll_out_of_range",
            { dice = dice, dice_shift = shift, index = index })
    end
    local modified = (math.floor(index / 6) + 1) * 10 + (index % 6 + 1)
    if type(spec.table) ~= "table" then
        return result("missing", "melee_table_missing", { dice = dice })
    end
    local cells = spec.table.cells
    if type(cells) ~= "table" then
        return result("missing", "melee_table_cells_missing", { table = spec.table.id })
    end
    if not nonEmpty(spec.column) then
        return result("missing", "melee_column_missing", { table = spec.table.id })
    end
    local columnCells = cells[spec.column]
    if type(columnCells) ~= "table" then
        return result("missing", "melee_table_column_missing",
            { table = spec.table.id, column = spec.column })
    end
    local cell = columnCells[modified]
    if cell == nil then cell = columnCells[tostring(modified)] end
    if type(cell) ~= "table" then
        return result("missing", "melee_table_cell_missing",
            { table = spec.table.id, column = spec.column, dice = modified })
    end
    if not nonEmpty(cell.result) then
        return result("missing", "melee_cell_result_missing",
            { table = spec.table.id, column = spec.column, dice = modified })
    end
    return result("ok", nil, {
        raw_dice = dice, modified_dice = modified, dice_shift = shift,
        leader_modifier = leader, column = spec.column, table = spec.table.id,
        rule = "19.1.2"
    }, {
        raw_dice = dice, modified_dice = modified, result = cell.result,
        result_kind = cell.kind, shift = shift, column = spec.column
    })
end

-- 19.9.3：空白＝弹回（撤退印刷移动力 1/3），随后士气检定：通过则混乱，已混乱则 PGD。
function M.bounce(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "bounce" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.9.3" })
    local movement = spec.printed_movement
    if movement == nil then movement = unit.printed_movement end
    if not positiveInteger(movement) then
        return result(movement == nil and "missing" or "invalid",
            "printed_movement_missing_or_invalid", trace, { printed_movement = movement })
    end
    local mp = math.floor(movement / 3)
    trace.printed_movement = movement
    trace.bounce_mp = mp
    if type(spec.morale) ~= "table" then
        return result("missing", "morale_result_missing", trace)
    end
    local entry = spec.morale.results and spec.morale.results[1]
    if type(entry) ~= "table" or not nonEmpty(entry.outcome) then
        return result("missing", "morale_outcome_missing", trace)
    end
    if entry.outcome == "pass" then
        if unit.state == "disorder" then
            return result("ok", nil, trace, { mp = mp, state = "pgd", rout_mp = movement + mp })
        end
        return result("ok", nil, trace, { mp = mp, state = "disorder" })
    end
    -- 失败：溃退（PGD），溃退距离为全程减去已因弹回消耗的 MP。
    return result("ok", nil, trace, { mp = mp, state = "pgd", rout_mp = movement + mp })
end

-- ---------------------------------------------------------------------------
-- 19.10／19.11／19.12：推进、追击、骑兵重新集结
-- ---------------------------------------------------------------------------

-- spec = { unit = <骑兵>, target = <被冲锋单位>, target_hex, empty_hexes = <空出的格集合>,
--          formation = <骑兵当前阵型>, casualty = <可选注入器> }
function M.advance(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "advance" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.10" })
    if type(spec.empty_hexes) ~= "table" then
        return result("missing", "empty_target_hexes_missing", trace)
    end
    local empty = 0
    for index, entry in ipairs(spec.empty_hexes) do
        if type(entry) ~= "table" or entry.hex == nil then
            return result("invalid", "empty_hex_entry_requires_hex", trace, { index = index })
        end
        if not nonEmpty(entry.hex) then
            return result("invalid", "empty_hex_must_be_a_non_empty_string", trace, { index = index })
        end
        empty = empty + 1
    end
    if empty == 0 then
        return result("none", "no_hex_emptied_no_advance", trace, { must_advance = false })
    end
    local notes = {}
    if unit.formation == "line" and (unit.hexes or 0) > 1 then
        notes[#notes + 1] = { rule = "19.10", note = "line_must_contract_into_target_hex_if_needed",
            triggers_opportunity = true }
    end
    -- 19.10.1：所有在近战后推进的骑兵均陷入混乱，除非原本已处于混乱（则无进一步效果）。
    local alreadyDisordered = unit.state == "disorder"
    return result("ok", nil, trace, {
        must_advance = true, hexes = empty,
        state_after = "disorder",
        note_disorder = not alreadyDisordered,
        already_disordered = alreadyDisordered,
        notes = notes, triggers_opportunity = true
    })
end

-- 19.11：追击格数与每格损失；轻骑兵额外 1 点，最多 4 点；目标被消灭则结束。
-- spec = { unit = <骑兵>, retreat_kind = "dd"|"pgd", dd_hexes = <DD# 的 #>,
--          target_hexes = <可选每格的目标堆叠数>, target_strength = <可选>,
--          max_hexes = <可选>, blocked_by_zoc = <可选布尔>, terrain_blocked = <可选布尔> }
function M.pursuit(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "pursuit" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.11", retreat_kind = spec.retreat_kind })
    local kind = spec.retreat_kind
    if kind ~= "dd" and kind ~= "pgd" then
        return result(kind == nil and "missing" or "invalid",
            "retreat_kind_missing_or_unknown", trace, { retreat_kind = kind })
    end
    local hexes
    if kind == "dd" then
        if not positiveInteger(spec.dd_hexes) then
            return result(spec.dd_hexes == nil and "missing" or "invalid",
                "dd_hexes_missing_or_invalid", trace, { dd_hexes = spec.dd_hexes })
        end
        hexes = spec.dd_hexes
    else
        hexes = 3
    end
    if spec.target_strength ~= nil and not positiveInteger(spec.target_strength) then
        return result("invalid", "target_strength_must_be_a_positive_integer", trace,
            { target_strength = spec.target_strength })
    end
    if spec.blocked_by_zoc == true or spec.terrain_blocked == true then
        return result("none", "pursuit_blocked", trace,
            { hexes = 0, losses = 0, reason_code = spec.blocked_by_zoc and "enemy_cavalry_zoc" or "terrain" })
    end
    local maxHexes = spec.max_hexes
    if maxHexes ~= nil then
        if not positiveInteger(maxHexes) then
            return result("invalid", "max_hexes_must_be_a_positive_integer", trace, { max_hexes = maxHexes })
        end
        hexes = math.min(hexes, maxHexes)
    end
    local losses = hexes
    if unit.cavalry_class == "light" then losses = losses + 1 end
    if losses > 4 then losses = 4 end
    if spec.target_strength ~= nil and losses > spec.target_strength then
        losses = spec.target_strength
    end
    trace.pursuit_hexes = hexes
    trace.losses = losses
    return result("ok", nil, trace, {
        hexes = hexes, losses = losses,
        light_bonus = unit.cavalry_class == "light" and 1 or 0,
        ends_when_target_destroyed = true,
        supplement_to_zoc_losses = true,
        may_recall = true
    })
end

-- 19.12：骑兵重新集结，每堆叠最多 5 MP，自愿，可触发机会反应。
function M.regroup(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    local unit = spec.unit
    local problem = validateCavalry(unit, "unit", { step = "regroup" })
    if problem then return problem end
    local trace = unitTrace(unit, { rule = "19.12" })
    -- 19.12：溃退（PGD）或弹回者不得重新集结，取决于单位自身状态，不由调用方开关。
    if unit.state == "pgd" then
        return result("none", "pgd_cannot_regroup", trace, { allowed = false })
    end
    if unit.bounced then
        return result("none", "bounced_cannot_regroup", trace, { allowed = false })
    end
    local mpLimit = spec.mp_limit
    if mpLimit == nil then mpLimit = 5 end
    if not positiveInteger(mpLimit) or mpLimit > 5 then
        return result("invalid", "regroup_mp_limit_must_be_1_to_5", trace, { mp_limit = mpLimit })
    end
    if spec.mp_spent ~= nil and (not integer(spec.mp_spent) or spec.mp_spent < 0) then
        return result("invalid", "mp_spent_must_be_a_non_negative_integer", trace, { mp_spent = spec.mp_spent })
    end
    if spec.mp_spent ~= nil and spec.mp_spent > mpLimit then
        return result("invalid", "mp_spent_exceeds_regroup_limit", trace,
            { mp_spent = spec.mp_spent, mp_limit = mpLimit })
    end
    trace.mp_limit = mpLimit
    return result("ok", nil, trace, {
        allowed = true, mp_limit = mpLimit, mp_spent = spec.mp_spent or 0,
        voluntary = true, triggers_opportunity = true
    })
end

-- ---------------------------------------------------------------------------
-- 19.1.1 冲锋程序：宣布 → 冲锋移动 → 近战前待决 → 近战 → 集结 → 完成
-- ---------------------------------------------------------------------------

local PROGRAMS = {
    pre_melee = "19.1.2", pre_melee_rout = "19.1.4", cavalry = "19.1.3"
}

-- spec = { id, side, kind = "cavalry"|"grand"|"reaction"|"opportunity",
--          unit = <骑兵>, origin, formation, facing, targets = <声明目标（可空，19.8.2）>,
--          keep_readiness = <宣布时是否保持备战度 19.15.2>, target_hex, target_kind,
--          mp_limit = <可选>, reach = <可选 M.reach 结果>, reaction = <可选 M.reactions 结果>,
--          recall = <可选 M.recall 结果>, grand_charge = <可选布尔> }
function M.sequence(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if type(spec.declaration) ~= "table" then
        return result("missing", "declaration_missing", { rule = "19.1.1" })
    end
    local charge = spec.charge or spec.declaration
    local unit = charge.unit
    local problem = validateCavalry(unit, "charge_unit", { step = "sequence" })
    if problem then return problem end
    -- 19.1.1：冲锋标识由 spec.id 给出（declaration 内如也带 id 则作为回退）。
    local chargeId = spec.id
    if chargeId == nil then chargeId = charge.id end
    local trace = unitTrace(unit, { rule = "19.1.1", charge_id = chargeId,
        charge_kind = charge.kind, declaration = spec.declaration })
    if not nonEmpty(chargeId) then
        return result("missing", "charge_id_missing", trace)
    end
    local kind = spec.charge_kind or charge.kind or "cavalry"
    if not CHARGES[kind] then
        return result("invalid", "unknown_charge_kind", trace, { kind = kind })
    end
    if spec.keep_readiness ~= nil and type(spec.keep_readiness) ~= "boolean" then
        return result("invalid", "keep_readiness_must_be_boolean", trace)
    end
    if unit.readiness == "exhausted" and kind == "cavalry" then
        return result("none", "exhausted_cannot_charge", trace)
    end
    if unit.readiness == "fatigued" and kind == "cavalry" then
        return result("none", "fatigued_cannot_charge", trace, { rule = "19.15.4" })
    end
    if (unit.formation ~= "line" and unit.formation ~= "cavalry_column") and kind ~= "reaction" then
        return result("invalid", "charge_requires_line_or_cavalry_column", trace,
            { formation = unit.formation })
    end
    local stages = {
        { step = 1, name = "declare", rule = "19.1.1", keep_readiness = spec.keep_readiness },
        { step = 2, name = "charge_movement", rule = "19.2.1" },
        { step = 3, name = "reaction", rule = "19.3" },
        { step = 4, name = "melee", rule = PROGRAMS[spec.target_program] or "19.9" },
        { step = 5, name = "regroup", rule = "19.12" },
        { step = 6, name = "complete", rule = "19.13" }
    }
    trace.stages = stages
    if spec.recall ~= nil then
        if type(spec.recall) ~= "table" or type(spec.recall.success) ~= "boolean" then
            return result("invalid", "recall_result_must_carry_success", trace)
        end
        trace.recall_success = spec.recall.success
        if spec.recall.success then
            -- 19.8：成功召回结束冲锋或换目标；仍按第 5、6 步结束。
            return result("ok", nil, trace, {
                stages = stages, ended_by_recall = true, skip_to_step = 5,
                target_change_allowed = spec.target_change_allowed == true,
                readiness = spec.readiness or nil
            })
        end
        trace.recall_forced = true
    end
    if spec.target_formed_square == true then
        -- 19.1.1 第 3 步 a：目标成功组成方阵后，骑兵选择召回、骑越或近战方阵。
        if trace.recall_success then
            return result("ok", nil, trace, {
                stages = stages, ended_by_recall = true, skip_to_step = 5,
                square_ride_over_allowed = true, target_change_allowed = true
            })
        end
        trace.square_choice_pending = true
    end
    if spec.reach ~= nil and type(spec.reach) == "table" and spec.reach.status ~= "ok" then
        return result(spec.reach.status, spec.reach.reason or "reach_not_ok", trace, { reach = spec.reach })
    end
    local declaredTarget = spec.declaration.target
    if declaredTarget == nil and kind ~= "reaction" and kind ~= "opportunity" then
        -- 19.2.7：除 19.8.2 允许轻骑兵先不宣布目标外，冲锋必须有宣布的目标。
        if not (unit.cavalry_class == "light" and spec.recall_pending == true) then
            return result("missing", "declared_target_missing", trace, { rule = "19.2.7" })
        end
    end
    return result("ok", nil, trace, {
        stages = stages,
        pre_melee = {
            charge_id = chargeId,
            unit = unit.id,
            status = "awaiting_melee",
            order = spec.order,
            forced_follow = spec.forced_follow == true,
            keep_readiness = spec.keep_readiness == true
        },
        ready_for_melee = true
    })
end

-- ---------------------------------------------------------------------------
-- 19.13：冲锋完成后的备战度下降与冲锋标记
-- ---------------------------------------------------------------------------

-- spec = { units = { { unit=, melee=<bool>, charge_kind=<{cavalry=, grand=}>, side= }, ... },
--          phase = <阶段名> }
-- 19.15.1：在本阶段参与近战者失一级；进行过骑兵冲锋／大冲锋者失一级；两项同时满足失两级。
function M.completeCharges(spec)
    if type(spec) ~= "table" then
        return result("invalid", "input_must_be_a_table")
    end
    if type(spec.units) ~= "table" then
        return result("missing", "units_missing", { rule = "19.13" })
    end
    local trace = { rule = "19.13", phase = spec.phase }
    local updates, markers = {}, {}
    for index, entry in ipairs(spec.units) do
        if type(entry) ~= "table" then
            return result("invalid", "unit_entry_must_be_a_table", trace, { index = index })
        end
        local charged = entry.charged
        if charged == nil then
            -- 19.15.1：只有「骑兵冲锋」与「大冲锋」计入备战度损失；目标身份与机会／反应冲锋不计。
            local kindOf = entry.charge_kind
            if kindOf == nil then
                return result("missing", "charge_kind_missing", trace, { unit = entry.unit and entry.unit.id })
            end
            if type(kindOf) ~= "table" then
                return result("invalid", "charge_kind_must_be_a_table", trace,
                    { unit = entry.unit and entry.unit.id })
            end
            charged = { cavalry = kindOf.cavalry == true, grand = kindOf.grand == true }
        end
        local attempt = {
            unit = entry.unit, melee = entry.melee, charged = charged
        }
        local loss = M.loseReadiness(attempt)
        if loss.status ~= "ok" and loss.status ~= "none" then
            return loss
        end
        updates[#updates + 1] = { unit = entry.unit.id, from = entry.unit.readiness,
            to = loss.readiness or entry.unit.readiness, levels = loss.levels or 0,
            reason = loss.reason }
        markers[#markers + 1] = {
            unit = entry.unit.id, marker = "charge_flipped",
            remove_phase = "rally",
            rule = "19.13.2"
        }
    end
    return result("ok", nil, trace, { updates = updates, markers = markers })
end

return M
