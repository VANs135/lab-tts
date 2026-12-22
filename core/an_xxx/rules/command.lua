-- 通规 7.1–7.2、8.3–8.10：指挥、CP、MU、行动签、增援与回合阶段。
-- 只接收数据，不读取作品目录、TTS 对象或外部时钟；不自动抽下一个签，不自动摆放增援，
-- 也不替玩家选择 MU 或宣布胜负。规则依据：
--   7.1/7.2  阶段顺序、MU 创建、行动签、将领翻面与恢复
--   8.3      指挥范围与指挥状态；CP 收支
--   8.4      MU 指派、组成、军激活、副官、附属单位、弹药车、突击钉住、抽出时重判
--   8.5      轻骑兵主动检定与范围
--   8.6–8.8  行军纵队、行政行军、静止状态 MU 类型
--   8.9      行动签（将领、重整、炮兵、增援）
--   8.10     增援到达、入场修正与放置（只列出，不强制摆放）
-- 返回 status：ok / missing / invalid / blocked。
local M = {}

local function deepcopy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[deepcopy(k)] = deepcopy(v) end
    return out
end

local function nonEmpty(v)
    return type(v) == "string" and v ~= ""
end

local function integer(v)
    return type(v) == "number" and v == math.floor(v)
end

local function fail(reason, extra)
    local out = { ok = false, status = "invalid", reason = reason }
    if extra then for k, v in pairs(extra) do out[k] = v end end
    return out
end

local function missing(reason, extra)
    local out = { ok = false, status = "missing", reason = reason }
    if extra then for k, v in pairs(extra) do out[k] = v end end
    return out
end

local function blocked(reason, extra)
    local out = { ok = false, status = "blocked", reason = reason }
    if extra then for k, v in pairs(extra) do out[k] = v end end
    return out
end

M.PHASES = { "command", "movement", "fire", "assault", "reorganization", "turn_end" }
M.PHASE_NAMES = {
    command = "指挥阶段", movement = "机动阶段", fire = "火力战阶段",
    assault = "突击阶段", reorganization = "重整阶段", turn_end = "回合结算阶段"
}
M.ACTION_CHITS = { leader = true, reorganization = true, artillery = true, reinforcement = true }
M.MU_KINDS = {
    normal = true, march_column = true, admin_march = true, static = true, light_cavalry = true
}
-- 8.3.1 通规给出的范围；专规可用 span_table 覆盖。键为“上级-下级”。
M.DEFAULT_SPANS = {
    army_corps = 10, corps_division = 6, corps_brigade = 6, division_brigade = 3,
    army_division = 10, army_brigade = 10, army_unit = 10, corps_unit = 6,
    division_unit = 3, brigade_unit = 3, light_cavalry = 1
}

local function phaseIndex(name)
    for i, p in ipairs(M.PHASES) do
        if p == name then return i end
    end
    return nil
end

local function ensureSide(state, side)
    if state.sides and state.sides[side] then return true end
    return false
end

local function ensureCp(state, side)
    state.cp = state.cp or {}
    local cp = state.cp[side]
    if not cp then
        cp = { income = 0, spent = 0, remaining = 0, ledger = {} }
        state.cp[side] = cp
    end
    cp.income = cp.income or 0
    cp.spent = cp.spent or 0
    cp.remaining = cp.remaining or 0
    cp.ledger = cp.ledger or {}
    return cp
end

-- 状态初始化 ---------------------------------------------------------------

-- opts = { sides = {"FR","RU"}, turn?, last_turn?, hour?, minute?, minutes_per_turn?,
--          scenario?, span_table?, cp = {FR=4,RU=3} }
function M.newState(opts)
    opts = opts or {}
    local sides = opts.sides or { "FR", "RU" }
    local state = {
        version = 1,
        turn = opts.turn or 1,
        last_turn = opts.last_turn,
        phase = M.PHASES[1],
        phase_index = 1,
        hour = opts.hour,
        minute = opts.minute,
        minutes_per_turn = opts.minutes_per_turn,
        sides = {},
        cp = {},
        cup = { chits = {}, order = {}, drawn = {}, used = {} },
        current_chit = nil,
        used_chits = {},
        mus = {},
        mu_seq = 0,
        leaders = {},
        leaders_moved = {},
        units = {},
        units_moved = {},
        flags = {
            phase_done = {}, reorg_done = {}, artillery_done = {}, reinforcement_done = {},
            leader_phase_done = {}, movement_done = {}, turn_end_done = {}
        },
        log = {},
        scenario = deepcopy(opts.scenario or { id = "base", cp = {}, random_events = {} }),
        span_table = deepcopy(opts.span_table or {}),
        ended = false,
        at_last_turn = opts.at_last_turn == true
    }
    for _, side in ipairs(sides) do
        state.sides[side] = { id = side }
        local cp = ensureCp(state, side)
        cp.ledger[#cp.ledger + 1] = { type = "seed", amount = 0, reason = "initial", turn = state.turn }
    end
    if opts.cp then
        for side, amount in pairs(opts.cp) do
            if integer(amount) and amount > 0 then
                ensureCp(state, side)
                M.seedCP(state, side, amount, "scenario_start")
            elseif type(amount) == "table" then
                ensureCp(state, side)
                for _, entry in ipairs(amount.sources or {}) do
                    M.seedCP(state, side, entry.amount or 0, entry.source or "scenario", entry)
                end
            end
        end
    end
    return state
end

-- 剧本切换：只影响给出的 CP 与随机事件开关，不把上一剧本的覆盖留在基础配置里。
function M.configureScenario(base, scenario)
    local out = deepcopy(base or {})
    out.cp = out.cp or {}
    out.random_events = out.random_events or {}
    out.scenario_id = scenario and scenario.id or "base"
    if type(scenario) == "table" then
        for side, amount in pairs(scenario.cp or {}) do out.cp[side] = amount end
        for side, flag in pairs(scenario.random_events or {}) do out.random_events[side] = flag end
        for side, flag in pairs(scenario.event_switches or {}) do out.random_events[side] = flag end
        out.overrides = deepcopy(scenario.overrides or {})
    end
    return out
end

-- CP -----------------------------------------------------------------------

function M.seedCP(state, side, amount, source, extra)
    if type(state) ~= "table" or not nonEmpty(side) then return fail("state_and_side_required") end
    if not integer(amount) or amount < 0 then return fail("cp_amount_must_be_non_negative_integer") end
    local cp = ensureCp(state, side)
    cp.income = cp.income + amount
    cp.remaining = cp.income - cp.spent
    local entry = {
        type = "cp_income", side = side, amount = amount, source = source or "manual",
        turn = state.turn, phase = state.phase,
        ref = extra and extra.ref or nil
    }
    cp.ledger[#cp.ledger + 1] = entry
    return { ok = true, status = "ok", side = side, amount = amount, entry = entry, balance = M.cpBalance(state, side) }
end

function M.cpBalance(state, side)
    local cp = state.cp and state.cp[side]
    if not cp then return nil end
    local income, spent, total = 0, 0, 0
    for _, entry in ipairs(cp.ledger or {}) do
        if entry.type == "cp_income" then
            income = income + (entry.amount or 0)
            total = total + (entry.amount or 0)
        elseif entry.type == "cp_spend" then
            spent = spent + (entry.amount or 0)
            total = total - (entry.amount or 0)
        end
    end
    return {
        side = side, income = income, spent = spent, remaining = total,
        stored_income = cp.income, stored_spent = cp.spent, stored_remaining = cp.remaining
    }
end

-- 记录一笔 CP 支出；不允透支。任何 CP 可用于该方任意 MU（8.3.3）。
function M.spendCP(state, side, amount, reason, ref)
    if type(state) ~= "table" or not nonEmpty(side) then return fail("state_and_side_required") end
    if not integer(amount) or amount <= 0 then return fail("cp_amount_must_be_positive_integer") end
    local bal = M.cpBalance(state, side)
    if not bal then return fail("unknown_side") end
    if bal.remaining < amount then
        return blocked("insufficient_cp", { available = bal.remaining, required = amount })
    end
    local cp = ensureCp(state, side)
    cp.spent = cp.spent + amount
    cp.remaining = cp.income - cp.spent
    local entry = {
        type = "cp_spend", side = side, amount = amount, reason = reason or "mu",
        ref = ref, turn = state.turn, phase = state.phase
    }
    cp.ledger[#cp.ledger + 1] = entry
    return { ok = true, status = "ok", side = side, amount = amount, entry = entry, balance = M.cpBalance(state, side) }
end

-- 核对收支：账本逐笔合计必须等于收入、支出和余额，且余额不得为负。
function M.reconcileCP(state, side)
    local cp = state.cp and state.cp[side]
    if not cp then return missing("cp_pool_missing") end
    local income, spent, running = 0, 0, 0
    local overdraw = false
    for _, entry in ipairs(cp.ledger or {}) do
        if entry.type == "cp_income" then
            income = income + entry.amount
            running = running + entry.amount
        elseif entry.type == "cp_spend" then
            spent = spent + entry.amount
            running = running - entry.amount
            if running < 0 then overdraw = true end
        end
    end
    local ok = (income == cp.income and spent == cp.spent
        and running == cp.remaining and cp.remaining >= 0 and not overdraw)
    return {
        ok = ok, status = ok and "ok" or "invalid",
        side = side, income = income, spent = spent, remaining = running,
        stored = { income = cp.income, spent = cp.spent, remaining = cp.remaining },
        conserved = ok, reason = ok and nil or "cp_ledger_mismatch"
    }
end

-- 8.3.2：位于地图上的指定将领产生 CP；本回合作为增援到达的将领不计入。
function M.collectCP(state, side, spec)
    spec = spec or {}
    local leaders = spec.leaders or {}
    local total = 0
    local entries = {}
    for _, leader in ipairs(leaders) do
        if leader.side == side then
            local onMap = leader.on_map == true
            local arrivesTurn = leader.arrives_turn
            -- 8.3.2：预定在本回合作为增援到达的将领不计入 CP，即使记录上仍替其预留了位置。
            local isReinforcementThisTurn = (arrivesTurn ~= nil and arrivesTurn == state.turn)
            if onMap and not isReinforcementThisTurn then
                local value = leader.cp or 0
                if not integer(value) or value < 0 then return fail("leader_cp_invalid", { leader = leader.id }) end
                if value > 0 then
                    total = total + value
                    entries[#entries + 1] = { leader = leader.id, cp = value }
                end
            end
        end
    end
    if total > 0 then M.seedCP(state, side, total, "leaders_on_map", { ref = entries }) end
    return { ok = true, status = "ok", side = side, total = total, leaders = entries }
end

-- 指挥范围 -----------------------------------------------------------------

local function normalizeSpanKey(upLevel, downLevel)
    return tostring(upLevel) .. "_" .. tostring(downLevel)
end

local function resolveSpan(spec)
    if spec.span ~= nil then return spec.span end
    local up, down = spec.superior_level, spec.level or spec.target_level
    local table_ = spec.span_table or {}
    local key = normalizeSpanKey(up, down)
    if table_[key] ~= nil then return table_[key] end
    local direct = spec.span_table and spec.span_table[down]
    if type(direct) == "number" and table_ == spec.span_table and up == nil then return direct end
    local defaults = spec.default_spans or M.DEFAULT_SPANS
    if up == nil then
        if down == "division" or down == "brigade" then return defaults.division_brigade end
        return nil
    end
    if table_[up .. "_unit"] ~= nil then return table_[up .. "_unit"] end
    if up == "brigade" then return table_.brigade_unit or defaults.brigade_unit end
    if up == "division" then
        if down == "unit" or down == nil then return table_.division_unit or defaults.division_unit end
        return table_.division_brigade or defaults.division_brigade
    end
    if up == "corps" then
        if down == "division" then return table_.corps_division or defaults.corps_division end
        if down == "brigade" then return table_.corps_brigade or defaults.corps_brigade end
        return table_.corps_unit or defaults.corps_unit
    end
    if up == "army" then
        if down == "corps" then return table_.army_corps or defaults.army_corps end
        if down == "division" then return table_.army_division or defaults.army_division end
        if down == "brigade" then return table_.army_brigade or defaults.army_brigade end
        return table_.army_unit or defaults.army_unit
    end
    return defaults[key]
end

-- 8.3.1 判定一个战斗单位/下级将领是否处于直属上级指挥范围。
-- spec = { level?, superior_level?, span?, span_table?, distance?, distances?,
--          state? ("good"/"disorder"/"pgd"), pgd?, blocks? { {hex=, different_command=true} },
--          path? same, same_higher_command?, attachment?, aaw_adjacent_to_in_command?,
--          assault_pinned?, multihex? }
-- 边界包含：距离 == span 仍在范围内；span+1 或更远脱离指挥。
function M.commandRange(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.assault_pinned == true then
        return { ok = false, status = "ok", in_command = false, reason = "assault_pinned", trace = { rule = "8.4.3.5" } }
    end
    if spec.attachment == true and spec.assigned_to_superior_in_command == false then
        -- 附属单位配属给下级将领时，按下级将领判定（由其调用方传入）；此处显式报缺。
        return missing("attachment_chain_missing")
    end
    if spec.aaw_adjacent_to_in_command == true then
        return { ok = true, status = "ok", in_command = true, reason = "aaw_adjacent", trace = { rule = "8.3.1.2" } }
    end
    if spec.state == "pgd" or spec.pgd == true then
        return { ok = true, status = "ok", in_command = false, reason = "pgd", trace = { rule = "8.3.1" } }
    end
    if spec.state ~= nil and spec.state ~= "good" and spec.state ~= "disorder" then
        return fail("unknown_unit_state")
    end
    local distances = spec.distances
    if distances == nil and spec.distance ~= nil then distances = { spec.distance } end
    if type(distances) ~= "table" or #distances == 0 then
        return missing("distance_missing")
    end
    for _, d in ipairs(distances) do
        if type(d) ~= "number" or d < 0 then return fail("distance_must_be_non_negative") end
    end
    local span = resolveSpan(spec)
    if span == nil then return missing("command_span_missing", { level = spec.level, superior_level = spec.superior_level }) end
    if type(span) ~= "number" or span < 0 then return fail("command_span_invalid") end
    -- 8.3.1.3：多格单位只需其中一个格子处于指挥。
    local best = math.huge
    for _, d in ipairs(distances) do if d < best then best = d end end
    local trace = { rule = "8.3.1", span = span, distance = best, multihex = #distances > 1 }
    if best > span then
        return { ok = true, status = "ok", in_command = false, reason = "out_of_range", trace = trace }
    end
    local blocks = spec.blocks or spec.path or {}
    for _, item in ipairs(blocks) do
        local different = item.different_command == true or item.different == true
        if different and spec.same_higher_command ~= true and item.same_higher_command ~= true
            and item.same_formation ~= true then
            return { ok = true, status = "ok", in_command = false, reason = "path_blocked_by_other_command", trace = trace }
        end
    end
    return { ok = true, status = "ok", in_command = true, reason = "in_range", trace = trace }
end

-- 8.3.1.2/8.3.1.3/8.4.3.x：逐单位判定；专规可根据等级覆盖 span_table。
function M.commandStatus(unit, leader, opts)
    opts = opts or {}
    if type(unit) ~= "table" or type(leader) ~= "table" then return missing("unit_and_leader_required") end
    local spec = {
        level = opts.level or unit.level or "unit",
        superior_level = opts.superior_level or leader.level or leader.superior_level,
        span = opts.span, span_table = opts.span_table or leader.span_table,
        distance = opts.distance or unit.distance, distances = opts.distances or unit.distances,
        state = unit.state, pgd = unit.pgd, blocks = unit.path_blocks or unit.blocks,
        same_higher_command = (opts.same_higher_command == true) or unit.same_higher_command,
        attachment = unit.attachment, assigned_to_superior_in_command = unit.assigned_to_superior_in_command,
        aaw_adjacent_to_in_command = unit.aaw_adjacent_to_in_command,
        assault_pinned = unit.assault_pinned
    }
    local res = M.commandRange(spec)
    if res.status == "missing" then return res end
    return {
        ok = res.ok, status = res.status, unit = unit.id, leader = leader.id,
        in_command = res.in_command, reason = res.reason, trace = res.trace
    }
end

-- 8.5 轻骑兵主动 -----------------------------------------------------------

function M.lightCavalryInitiative(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.in_superior_range == true then
        return blocked("lighthorse_in_superior_range")
    end
    if spec.cp_all_spent ~= true then
        return blocked("cp_not_all_spent")
    end
    if spec.already_has_mu == true or spec.cp_spent_on_unit == true then
        return blocked("lighthorse_unit_already_has_mu")
    end
    if spec.roll == nil then return missing("dice_missing") end
    if not integer(spec.roll) or spec.roll < 1 or spec.roll > 6 then return fail("dice_must_be_d6") end
    local bonus = spec.cavalry_melee_bonus
    if bonus == nil then bonus = 0 end
    if type(bonus) ~= "number" then return fail("cavalry_melee_bonus_invalid") end
    local initiative = bonus
    if initiative < 1 then initiative = 1 end
    if initiative > 5 then initiative = 5 end
    local passed = spec.roll <= initiative
    return {
        ok = true, status = "ok", passed = passed, initiative = initiative,
        range = initiative, roll = spec.roll, cp_generated = passed and 1 or 0,
        creates_cp = passed, trace = { rule = "8.5.1.1" }
    }
end

-- MU 与行动签 --------------------------------------------------------------

function M.leaderCanCreateMU(leader, opts)
    opts = opts or {}
    if type(leader) ~= "table" then return missing("leader_missing") end
    if leader.assault_pinned then return blocked("leader_assault_pinned") end
    if opts.activated_required and leader.corps_active ~= true then return blocked("corps_not_activated") end
    if opts.kind == "light_cavalry" then
        if leader.light_cavalry ~= true then return blocked("not_light_cavalry") end
        if opts.light_cavalry_passed ~= true then return blocked("light_cavalry_initiative_not_passed") end
    end
    if opts.kind == "march_column" and opts.leader_stacked_with_head ~= true then
        return blocked("march_column_leader_not_with_head")
    end
    return { ok = true, status = "ok" }
end

-- 8.4.3.1 军激活判定：军团将领在指挥阶段开始时与军将领同格，或后续在军团将领范围内。
function M.corpsActivation(spec)
    local leader = spec and spec.corps_leader
    if type(leader) ~= "table" then return missing("corps_leader_missing") end
    if leader.assault_pinned then
        return { ok = true, status = "ok", active = false, reason = "assault_pinned" }
    end
    if spec.same_hex_at_phase_start == true then
        return { ok = true, status = "ok", active = true, reason = "stacked_at_phase_start" }
    end
    if spec.in_army_range == true then
        return { ok = true, status = "ok", active = true, reason = "in_army_range" }
    end
    return { ok = true, status = "ok", active = false, reason = "not_in_army_range" }
end

-- 8.4.3.4 弹药车指挥：与同一指挥且处于指挥的单位相邻；或与另一辆已如此处于指挥的 AAW 相邻（链）。
function M.aawCommandStatus(spec)
    local aaw = spec and spec.aaw
    if type(aaw) ~= "table" then return missing("aaw_missing") end
    if aaw.assault_pinned then
        return { ok = true, status = "ok", in_command = false, reason = "assault_pinned" }
    end
    if aaw.leader_stacked then
        return { ok = true, status = "ok", in_command = true, reason = "leader_stacked" }
    end
    local visited = {}
    local queue = { { id = aaw.id, adjacent_to = aaw.adjacent_to } }
    while #queue > 0 do
        local cur = table.remove(queue, 1)
        for _, other in ipairs(cur.adjacent_to or {}) do
            if other.same_command == true and other.in_command == true and other.kind ~= "aaw" then
                return { ok = true, status = "ok", in_command = true, reason = "adjacent_in_command_unit" }
            end
            if other.kind == "aaw" and other.in_command == true then
                return { ok = true, status = "ok", in_command = true, reason = "adjacent_in_command_aaw" }
            end
            if other.kind == "aaw" and not visited[other.id] then
                visited[other.id] = true
                queue[#queue + 1] = { id = other.id, adjacent_to = other.adjacent_to }
            end
        end
        if not aaw.adjacent_to then break end
    end
    return { ok = true, status = "ok", in_command = false, reason = "no_in_command_neighbour" }
end

-- 8.4.2/8.4.3：给出成员是否可纳入 MU，不自动剔除；调用方据结果决定。
function M.muEligibility(spec)
    local res = { ok = true, status = "ok", eligible = {}, excluded = {}, warnings = {} }
    if type(spec) ~= "table" or type(spec.members) ~= "table" then return missing("members_missing") end
    for _, member in ipairs(spec.members) do
        local id = member.id
        local reason = nil
        if member.assault_pinned == true then
            reason = "assault_pinned"
        elseif member.kind ~= "leader" and member.kind ~= "adjutant" and member.in_command ~= true then
            reason = "out_of_command"
        elseif member.moved_this_turn == true then
            reason = "already_moved_this_turn"
        elseif spec.kind == "normal" and member.kind == "leader" and member.assault_pinned then
            reason = "leader_assault_pinned"
        end
        if reason then
            res.excluded[#res.excluded + 1] = { id = id, reason = reason }
        else
            res.eligible[#res.eligible + 1] = id
        end
    end
    if spec.kind == "march_column" and spec.components_same_command ~= true then
        res.warnings[#res.warnings + 1] = "march_column_mixed_command"
    end
    if spec.kind == "light_cavalry" then
        for _, member in ipairs(spec.members) do
            if member.arm and member.arm ~= "cavalry" and member.arm ~= "horse_artillery"
                and member.kind ~= "leader" and member.kind ~= "adjutant" then
                res.warnings[#res.warnings + 1] = "light_cavalry_unit_ineligible:" .. tostring(member.id)
            end
        end
    end
    res.can_create = #res.eligible > 0
    return res
end

function M.newCup()
    return { chits = {}, order = {}, drawn = {}, used = {} }
end

local function cupEnsure(state)
    state.cup = state.cup or M.newCup()
    state.cup.chits = state.cup.chits or {}
    state.cup.order = state.cup.order or {}
    state.cup.drawn = state.cup.drawn or {}
    state.cup.used = state.cup.used or {}
    return state.cup
end

local function findChit(cup, id)
    for i, chit in ipairs(cup.chits) do
        if chit.id == id then return chit, i end
    end
    return nil, nil
end

local function addChitToCup(state, chit)
    local cup = cupEnsure(state)
    if not nonEmpty(chit.id) then return fail("chit_id_required") end
    if findChit(cup, chit.id) then return blocked("duplicate_chit_id", { chit = chit.id }) end
    local copy = deepcopy(chit)
    cup.chits[#cup.chits + 1] = copy
    cup.order[#cup.order + 1] = copy.id
    return copy
end

-- 8.4.1：每花费 1 CP 创建一个 MU，并把同编号重复签放入抽取杯。
-- spec = { id?, side, leader, kind?, members?, cp_cost?, leader_stacked_with_head?, ... }
function M.createMU(state, spec)
    if type(state) ~= "table" or type(spec) ~= "table" then return missing("state_and_spec_required") end
    if not nonEmpty(spec.side) or not ensureSide(state, spec.side) then return fail("unknown_side") end
    if type(spec.leader) ~= "table" or not nonEmpty(spec.leader.id) then return missing("leader_missing") end
    local kind = spec.kind or "normal"
    if not M.MU_KINDS[kind] then return fail("unknown_mu_kind") end
    if not nonEmpty(spec.id) then
        state.mu_seq = (state.mu_seq or 0) + 1
        spec = deepcopy(spec)
        spec.id = spec.side .. "-MU-" .. tostring(state.mu_seq)
    end
    if state.mus[spec.id] then return blocked("duplicate_mu_id", { mu = spec.id }) end
    local leader = spec.leader
    local leaderCheck = M.leaderCanCreateMU(leader, {
        kind = kind, activated_required = (kind == "normal" and leader.level == "corps" and spec.activated_required == true),
        light_cavalry_passed = spec.light_cavalry_passed,
        leader_stacked_with_head = spec.leader_stacked_with_head
    })
    if not leaderCheck.ok then return leaderCheck end
    local members = spec.members or {}
    local eligibility = M.muEligibility({
        members = members, kind = kind, components_same_command = spec.components_same_command
    })
    if not eligibility.ok then return eligibility end
    if spec.require_all_members_command and #eligibility.excluded > 0 then
        return blocked("member_out_of_command", { excluded = eligibility.excluded })
    end
    local cost = spec.cp_cost or 1
    if not integer(cost) or cost <= 0 then return fail("cp_cost_must_be_positive_integer") end
    local pay = M.spendCP(state, spec.side, cost, "create_mu", spec.id)
    if not pay.ok then return pay end
    local mu = {
        id = spec.id, side = spec.side, leader = leader.id, kind = kind, cp_cost = cost,
        members = deepcopy(members), status = "pending", turn = state.turn,
        created_phase = state.phase, chit_id = "mu:" .. spec.id,
        excluded = deepcopy(eligibility.excluded), warnings = deepcopy(eligibility.warnings)
    }
    state.mus[mu.id] = mu
    local chit = { id = mu.chit_id, kind = "mu", mu_id = mu.id, side = mu.side, leader = mu.leader }
    addChitToCup(state, chit)
    state.log[#state.log + 1] = { type = "mu_created", mu = mu.id, side = mu.side, cp_cost = cost, turn = state.turn }
    return {
        ok = true, status = "ok", mu = deepcopy(mu), chit = deepcopy(chit),
        cp = pay.balance, eligibility = eligibility
    }
end

-- 8.4.1.4/8.9：行动签是全局签，没有固定归属时可省略 side。
function M.addActionChit(state, kind, opts)
    opts = opts or {}
    if not M.ACTION_CHITS[kind] then return fail("unknown_action_chit") end
    local id = opts.id or ("action:" .. kind)
    local chit = { id = id, kind = "action", action = kind, side = opts.side }
    local added = addChitToCup(state, chit)
    if not added then return added end
    return { ok = true, status = "ok", chit = deepcopy(chit) }
end

function M.addAllActionChits(state, opts)
    opts = opts or {}
    local added = {}
    for _, kind in ipairs({ "leader", "reorganization", "artillery", "reinforcement" }) do
        local res = M.addActionChit(state, kind, opts)
        if not res.ok then return res end
        added[#added + 1] = res.chit
    end
    return { ok = true, status = "ok", chits = added }
end

-- 8.4.3.6：抽出时重新读取位置与状态；返回保留/剔除成员，不修改传入单位。
function M.recheckMU(state, muId, spec)
    spec = spec or {}
    local mu = state.mus and state.mus[muId]
    if not mu then return missing("mu_missing", { mu = muId }) end
    local members = spec.members or mu.members
    local eligibility = M.muEligibility({
        members = members, kind = mu.kind, components_same_command = spec.components_same_command
    })
    if not eligibility.ok then return eligibility end
    return {
        ok = true, status = "ok", mu = muId, eligible = eligibility.eligible,
        excluded = eligibility.excluded, can_activate = #eligibility.eligible > 0,
        trace = { rule = "8.4.3.6" }
    }
end

-- 取签：必须显式给出杯中的签号（不自动抽下一枚）。
function M.takeChit(state, spec)
    if type(state) ~= "table" or type(spec) ~= "table" then return missing("state_and_spec_required") end
    local cup = cupEnsure(state)
    if spec.side and not ensureSide(state, spec.side) then return fail("unknown_side") end
    if state.current_chit then
        return blocked("chit_in_progress", { current = state.current_chit })
    end
    local id = spec.chit_id or spec.chit
    if not nonEmpty(id) then return missing("chit_id_required") end
    local chit = findChit(cup, id)
    if not chit then
        if cup.used[id] or (state.used_chits and state.used_chits[id]) then
            return blocked("chit_already_used", { chit = id })
        end
        return blocked("chit_not_in_cup", { chit = id })
    end
    if chit.side and spec.side and chit.side ~= spec.side then
        return blocked("wrong_side", { chit = id, expected = chit.side })
    end
    state.current_chit = id
    cup.drawn[#cup.drawn + 1] = id
    local out = { ok = true, status = "ok", chit = deepcopy(chit), current_chit = id }
    if chit.kind == "mu" then
        local mu = state.mus[chit.mu_id]
        if not mu then return missing("mu_missing", { mu = chit.mu_id }) end
        mu.status = "active"
        local recheck = M.recheckMU(state, mu.id, spec)
        out.recheck = recheck
        out.mu = deepcopy(mu)
        if recheck.status == "ok" then
            mu.active_members = recheck.eligible
            mu.void = not recheck.can_activate
        else
            mu.void = true
        end
        out.void = mu.void
    end
    return out
end

function M.currentChit(state)
    if type(state) ~= "table" or not state.current_chit then return nil end
    local cup = cupEnsure(state)
    local chit = findChit(cup, state.current_chit)
    return chit and deepcopy(chit) or nil
end

function M.usedChits(state)
    local out = {}
    local used = state and state.used_chits or {}
    for id, record in pairs(used) do
        out[#out + 1] = { chit = id, kind = record.kind, action = record.action, result = deepcopy(record.result) }
    end
    table.sort(out, function(a, b) return (a.seq or 0) < (b.seq or 0) end)
    return out
end

-- 结算当前签并登记。同一签重复提交同一结果幂等；换结果被拒。
-- spec = { chit_id?, result?, moved_units?, moved_leaders?, resolution? }
function M.resolveChit(state, spec)
    spec = spec or {}
    if type(state) ~= "table" then return missing("state_missing") end
    local cup = cupEnsure(state)
    local id = spec.chit_id or state.current_chit
    if not nonEmpty(id) then return missing("chit_id_required") end
    state.used_chits = state.used_chits or {}
    local payload = spec.result or spec.resolution
    local existing = state.used_chits[id]
    if existing then
        local same = (payload == nil) or (existing.result == nil)
        if not same and payload ~= nil and existing.result ~= nil then
            same = true
            -- 逐字段比较结果（写进日志的公开结果）。函数不参与比较。
            local function eq(a, b)
                if type(a) ~= type(b) then return false end
                if type(a) ~= "table" then return a == b end
                for k, v in pairs(a) do if not eq(v, b[k]) then return false end end
                for k, v in pairs(b) do if not eq(a[k], v) then return false end end
                return true
            end
            same = eq(existing.result, payload)
        end
        if not same then
            return blocked("chit_already_resolved", { chit = id, previous = deepcopy(existing.result) })
        end
        return { ok = true, status = "ok", duplicate = true, chit = id, record = deepcopy(existing) }
    end
    if state.current_chit and state.current_chit ~= id then
        return blocked("another_chit_current", { current = state.current_chit })
    end
    local chit = findChit(cup, id)
    if not chit then return blocked("chit_not_in_cup", { chit = id }) end
    local record = {
        chit = id, kind = chit.kind, action = chit.action,
        side = spec.side or chit.side, result = deepcopy(payload),
        turn = state.turn, phase = state.phase, rev = 1
    }
    if chit.kind == "mu" then
        local mu = state.mus[chit.mu_id]
        if not mu then return missing("mu_missing", { mu = chit.mu_id }) end
        local moved = spec.moved_units or {}
        for _, unitId in ipairs(moved) do
            if state.units_moved[unitId] and spec.allow_double_move ~= true then
                return blocked("unit_already_moved", { unit = unitId })
            end
        end
        if mu.leader and spec.moved_leaders then
            for _, leaderId in ipairs(spec.moved_leaders) do
                if leaderId == mu.leader and state.leaders_moved[leaderId] then
                    return blocked("leader_already_moved", { leader = leaderId })
                end
            end
        end
        for _, unitId in ipairs(moved) do state.units_moved[unitId] = true end
        for _, leaderId in ipairs(spec.moved_leaders or (mu.leader and { mu.leader } or {})) do
            state.leaders_moved[leaderId] = true
        end
        mu.status = "done"
        mu.moved_units = deepcopy(moved)
        record.mu = mu.id
        record.moved_units = deepcopy(moved)
    elseif chit.kind == "action" then
        local action = chit.action
        if action == "leader" then
            for _, leaderId in ipairs(spec.moved_leaders or {}) do
                if state.leaders_moved[leaderId] then
                    return blocked("leader_already_moved", { leader = leaderId })
                end
            end
            for _, leaderId in ipairs(spec.moved_leaders or {}) do
                state.leaders_moved[leaderId] = true
                state.flags.leader_phase_done[leaderId] = true
            end
            record.moved_leaders = deepcopy(spec.moved_leaders or {})
        elseif action == "reorganization" then
            if state.flags.reorg_done[record.side or ""] then
                -- 同一方一次重整签只结算一次；不同方各自记录。
            end
            state.flags.reorg_done[record.side or "any"] = true
        elseif action == "artillery" then
            state.flags.artillery_done[record.side or "any"] = true
            record.simultaneous = spec.simultaneous ~= false
        elseif action == "reinforcement" then
            local arrivals = spec.arrivals
            if arrivals == nil then
                local ar = M.reinforcements(state, spec.reinforcement or {})
                if ar.ok then arrivals = ar.entries else return ar end
            end
            state.flags.reinforcement_done[record.side or "any"] = true
            record.arrivals = deepcopy(arrivals)
        else
            return fail("unknown_action_chit")
        end
    else
        return fail("unknown_chit_kind")
    end
    -- 从杯中移除并登记到已用清单。
    for i = #cup.chits, 1, -1 do
        if cup.chits[i].id == id then table.remove(cup.chits, i) break end
    end
    state.used_chits[id] = record
    cup.used[#cup.used + 1] = id
    state.current_chit = nil
    state.log[#state.log + 1] = { type = "chit_resolved", chit = id, action = chit.action, turn = state.turn }
    return { ok = true, status = "ok", duplicate = false, chit = id, record = deepcopy(record) }
end

-- 8.6/8.7/8.8：MU 类型资格辅助。不强制行动权，只回答“按条文是否可建”。
function M.marchColumnEligibility(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.same_command ~= true then return { ok = true, status = "ok", eligible = false, reason = "mixed_command" } end
    if spec.leader_with_head ~= true then return { ok = true, status = "ok", eligible = false, reason = "leader_not_with_head" } end
    if spec.corps_level and spec.corps_active ~= true then return { ok = true, status = "ok", eligible = false, reason = "corps_not_active" } end
    if spec.scenario_allows_corps == false then return { ok = true, status = "ok", eligible = false, reason = "corps_size_not_allowed" } end
    return { ok = true, status = "ok", eligible = true, reason = "ok" }
end

function M.adminMarchEligibility(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.leader_moved == true then return { ok = true, status = "ok", eligible = false, reason = "leader_already_moved" } end
    if spec.in_supply == true then return { ok = true, status = "ok", eligible = false, reason = "no_supply_line_needed" } end
    if spec.region_allows ~= true then return { ok = true, status = "ok", eligible = false, reason = "scenario_not_allowed" } end
    return { ok = true, status = "ok", eligible = true, reason = "ok" }
end

-- 8.10 增援：按剧本时间、抽签结果列出到期者；不强制摆放，不自动放到格子。
-- spec = { turn?, draw?, schedule = { {turn, side, unit, leader?, entry_hex?, road_hexes?,
--          entry_index?, mp?, requires_draw?, draw_key?, draw_value?, entry_delay_turns?,
--          arrives_on_draw?, side_entered?=...}, ... } }
-- 入口规则：8.10.1 在道路/小径入口格一半 MP 内（向下取整）每侧可用；
-- 8.10.2 入场不耗 MP；8.10.3 可在迟到、等待抽签或玩家选择入口之间处理，不自动决定。
function M.reinforcements(state, spec)
    if type(state) ~= "table" or type(spec) ~= "table" then return missing("state_and_spec_required") end
    local turn = spec.turn or state.turn
    local schedule = spec.schedule
    if type(schedule) ~= "table" then return missing("reinforcement_schedule_missing") end
    local draw = spec.draw or {}
    local entries = {}
    for _, item in ipairs(schedule) do
        if type(item) ~= "table" or not nonEmpty(item.unit) then
            return invalid_or_missing("reinforcement_unit_missing")
        end
        local dueTurn = item.turn
        if not integer(dueTurn) then return fail("reinforcement_turn_invalid") end
        if dueTurn <= turn then
            local blockedDraw = false
            if item.requires_draw == true then
                local key = item.draw_key or item.unit
                local got = draw[key]
                if got == nil then
                    -- 缺少抽签结果：不推断为到达，显式列出待补。
                    blockedDraw = true
                elseif item.draw_value ~= nil and got ~= item.draw_value then
                    blockedDraw = true
                end
            end
            if not blockedDraw then
                local entry = {
                    unit = item.unit, leader = item.leader, side = item.side, turn = turn,
                    scheduled_turn = dueTurn, entry_hex = item.entry_hex,
                    mp_bonus = 0, entry_halves = 0,
                    can_delay = true, can_admin_march = true,
                    may_assault = false, may_charge = false,
                    artillery_must_limber = true,
                    requires_player_placement = true
                }
                local mp = item.mp or 0
                local road = item.road_hexes
                if item.entry_hex and type(road) == "table" and road[item.entry_index or 1] == item.entry_hex then
                    local idx = item.entry_index or 1
                    -- 8.10.1：沿入场道路，自入口格起一半 MP 以内（不计入场格本身）。
                    local reach = math.floor((mp or 0) / 2 + 1e-9)
                    local options = { item.entry_hex }
                    local left, right = idx, idx
                    local used = 0
                    while used < reach do
                        local moved = false
                        if left - 1 >= 1 then left = left - 1; used = used + 1; options[#options + 1] = road[left]; moved = true end
                        if used < reach and right + 1 <= #road then right = right + 1; used = used + 1; options[#options + 1] = road[right]; moved = true end
                        if not moved then break end
                    end
                    entry.entry_halves = reach
                    entry.entry_hexes = options
                    entry.entry_hex = nil -- 位置由玩家从候选里选，不自动决定
                elseif item.entry_hex then
                    entry.entry_hexes = { item.entry_hex }
                end
                entries[#entries + 1] = entry
            else
                entries[#entries + 1] = {
                    unit = item.unit, leader = item.leader, side = item.side,
                    scheduled_turn = dueTurn, delayed = true, reason = "draw_pending",
                    requires_player_placement = true
                }
            end
        end
    end
    return { ok = true, status = "ok", turn = turn, entries = entries }
end

function invalid_or_missing(reason)
    return missing(reason)
end

-- 阶段与时钟 ---------------------------------------------------------------

local function resetTurnFlags(state)
    state.leaders_moved = {}
    state.units_moved = {}
    state.used_chits = {}
    state.current_chit = nil
    state.flags = {
        phase_done = {}, reorg_done = {}, artillery_done = {}, reinforcement_done = {},
        leader_phase_done = {}, movement_done = {}, turn_end_done = {}
    }
    state.cup = M.newCup()
    for _, mu in pairs(state.mus or {}) do
        if mu.turn ~= state.turn or mu.status ~= "pending" then
            -- 旧 MU 不再进入新回合抽取杯；对象记录保留但标记过期。
            mu.expired = true
        end
    end
end

-- 推进阶段：不自动抽签、不自动胜负、不跳到下一回合除非处于 turn_end。
-- opts = { turn_start_chits?, no_auto_reset? }
function M.advancePhase(state, opts)
    opts = opts or {}
    if type(state) ~= "table" then return missing("state_missing") end
    if state.ended then return blocked("scenario_ended") end
    local idx = phaseIndex(state.phase)
    if not idx then return fail("unknown_phase") end
    local events = {}
    local from = state.phase
    if from == "movement" then
        -- 7.2.3：机动阶段结束把已移动将领翻回通用面。
        state.leaders_moved = {}
        state.flags.movement_done.turn = state.turn
        events[#events + 1] = "leaders_flipped_back"
    elseif from == "reorganization" then
        state.leaders_moved = {}
        events[#events + 1] = "reorganization_end"
    elseif from == "turn_end" then
        -- 7.6：回合结束，推进时间记录轨；不自动宣布胜负。
        local nextTurn = (state.turn or 1) + 1
        if state.last_turn ~= nil and state.turn >= state.last_turn then
            state.at_last_turn = true
            state.ended = false -- 由玩家按 7.6 / finishScenario 宣布
            return {
                ok = true, status = "ok", turn = state.turn, phase = "turn_end",
                at_last_turn = true, ended = false, auto_victory = false,
                next_turn = nextTurn, events = { "last_turn_reached" }
            }
        end
        state.turn = nextTurn
        state.phase = M.PHASES[1]
        state.phase_index = 1
        if state.minutes_per_turn then
            local minute = (state.minute or 0) + state.minutes_per_turn
            if state.hour ~= nil then
                state.hour = state.hour + math.floor(minute / 60)
            end
            state.minute = minute % 60
        end
        if not opts.no_auto_reset then resetTurnFlags(state) end
        events[#events + 1] = "turn_started"
        return {
            ok = true, status = "ok", turn = state.turn, phase = state.phase,
            phase_index = 1, hour = state.hour, minute = state.minute,
            at_last_turn = (state.last_turn ~= nil and state.turn >= state.last_turn),
            ended = false, auto_victory = false, events = events
        }
    end
    local nextIdx = idx + 1
    if nextIdx > #M.PHASES then nextIdx = #M.PHASES end
    state.phase = M.PHASES[nextIdx]
    state.phase_index = nextIdx
    events[#events + 1] = "phase_advanced"
    return {
        ok = true, status = "ok", turn = state.turn, phase = state.phase,
        phase_index = nextIdx, events = events
    }
end

function M.phaseInfo(state)
    if type(state) ~= "table" then return missing("state_missing") end
    return {
        ok = true, status = "ok", turn = state.turn, phase = state.phase,
        phase_index = phaseIndex(state.phase), phase_name = M.PHASE_NAMES[state.phase],
        hour = state.hour, minute = state.minute,
        at_last_turn = state.at_last_turn == true or (state.last_turn ~= nil and state.turn >= state.last_turn),
        ended = state.ended == true
    }
end

-- 收尾：结束剧本由玩家给胜方，模块只记录。
function M.finishScenario(state, spec)
    if type(state) ~= "table" then return missing("state_missing") end
    spec = spec or {}
    state.ended = true
    state.scenario_result = { winner = spec.winner, ended_by = "player" }
    return { ok = true, status = "ok", ended = true, winner = spec.winner, auto_victory = false }
end

return M