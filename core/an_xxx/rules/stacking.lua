-- 通规 11.0–11.3 堆叠：上限、炮兵折算、非法混堆、多格阵型排他、违规查表与位移优先级。
-- 只接收数据（单位堆叠、地形、注入的堆叠表/违规表），不读取作品路径/DOM/TTS 对象；
-- 缺表、缺地形、数据不足一律显式 missing，不把未知当无限堆叠或合法。
--
-- 规则依据：
--   11.1.1   堆叠表上限；「六个，或一个营」= 最多 6 点或一个任意点数的营。
--   11.1.1.1 与步兵堆叠时，炮兵 1 点按 6 点计。
--   11.1.2   良好与混乱自愿堆叠结束时自动混乱且不触发堆叠违规；步骑/骑炮不得自愿混堆；
--            散兵不得与不处于散兵阵型的战斗单位同堆叠结束；AAW 不得自愿与任何有堆叠值的东西同堆叠。
--   11.1.2.1 多格阵型只有在没有其他单位位于或延伸入这些格子时才能跨格；炮兵/将领只能占其中一格。
--   11.1.3   无将领的堆叠，超出一个战斗单位每多一个士气 -3；小于营的步兵/小于团的骑兵不计。
--   11.1.4   违规查表；被动移动造成的违规全员士气检定；仍违规则按 11.1.5 位移。
--   11.1.5   位移优先：最近进入 → 非良好秩序 → 秩序最差（PGD 比混乱差）；保持朝向与阵型。
--   11.2     移动单位加入堆叠置于底部；只有所有单位都符合自愿移动且均有剩余 MP 才能改堆叠顺序。
--   11.3     不同军或不同国籍混堆士气 -6；共同将领堆叠、老近卫军在上时忽略；非老近卫军位于老近卫军步兵之下 +6。
local M = {}

local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[deepcopy(k)] = deepcopy(val) end
    return out
end

local function nonEmpty(v) return type(v) == "string" and v ~= "" end
local function integer(v) return type(v) == "number" and v == math.floor(v) end

local function result(status, reason, fields)
    local out = { ok = status == "ok", status = status, reason = reason }
    if fields then for k, v in pairs(fields) do out[k] = v end end
    return out
end
local function missing(reason, fields) return result("missing", reason, fields) end
local function invalid(reason, fields) return result("invalid", reason, fields) end

local ARM_ALIASES = {
    infantry = "infantry", inf = "infantry", ["步兵"] = "infantry",
    cavalry = "cavalry", cav = "cavalry", ["骑兵"] = "cavalry",
    artillery = "artillery", art = "artillery", ["炮兵"] = "artillery",
    aaw = "aaw", caisson = "aaw", ammo_wagon = "aaw", ["弹药车"] = "aaw",
    leader = "leader", general = "leader", ["将领"] = "leader",
    support = "support", adjutant = "support",["副官"] = "support", info = "support", marker = "support"
}
local function normArm(arm)
    if type(arm) ~= "string" then return nil end
    return ARM_ALIASES[arm] or ARM_ALIASES[string.lower(arm)]
end
M.normalizeArm = normArm

local STATE_RANK = { good = 0, disorder = 1, pgd = 2 }

-- 从堆叠表取地形上限：支持结构化 limits / terrains，支持按剧本与日期覆盖。
-- chart = {
--   terrains = { plain = { max_points = 6, max_battalions = nil }, ... },
--   overrides = { { scenario=, from_date=, terrain=, limits={...} }, ... }
-- }
function M.stackLimit(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local chart = spec.chart or spec.stacking_chart or spec.table
    if type(chart) ~= "table" then return missing("stacking_chart_missing") end
    if not nonEmpty(spec.terrain) then return missing("terrain_missing") end
    local terrains = chart.terrains or chart.limits or chart
    local raw = terrains[spec.terrain]
    if raw == nil then return missing("stacking_limit_missing", { terrain = spec.terrain }) end
    local limit
    if type(raw) == "number" then
        limit = { max_points = raw }
    elseif type(raw) == "table" then
        limit = deepcopy(raw)
        if limit.max_points == nil then
            limit.max_points = limit.points or limit.max or limit.point_limit
        end
        if limit.max_battalions == nil then
            limit.max_battalions = limit.battalions or limit.max_battalion or limit.one_battalion
        end
    else
        return invalid("stacking_limit_invalid")
    end
    -- 剧本覆盖：只应用同地形且生效的覆盖，不修改基础表。
    for _, ov in ipairs(chart.overrides or {}) do
        local ok = true
        if ov.scenario ~= nil and ov.scenario ~= spec.scenario then ok = false end
        if ov.from_date ~= nil then
            if type(spec.date) ~= "string" or spec.date < ov.from_date then ok = false end
        end
        if ov.terrain ~= nil and ov.terrain ~= spec.terrain then ok = false end
        if ok and type(ov.limits) == "table" then
            for k, v in pairs(ov.limits) do limit[k] = deepcopy(v) end
            if ov.limits.max_points == nil and ov.limits.points ~= nil then
                limit.max_points = ov.limits.points
            end
        end
    end
    return result("ok", nil, {
        terrain = spec.terrain, limit = limit,
        max_points = limit.max_points,
        max_battalions = limit.max_battalions,
        unlimited = limit.unlimited == true
    })
end

local function unitPoints(unit, arm)
    if unit.points == nil then return nil end
    if not integer(unit.points) and not (type(unit.points) == "number" and unit.points >= 0) then return nil end
    if unit.points < 0 then return nil end
    return unit.points
end

-- 12.3：多格阵型的单位在每格的兵力视为平均分配（例：7 点压两格，每格 3.5 点）。
-- 堆叠上限判的是"这一格压了多少点"，所以多格单位按格分摊，而不是整单位点数压一格。
local function unitCellPoints(unit)
    local pts = unitPoints(unit)
    if pts == nil then return nil end
    local cells = unit.cells
    local n = nil
    if type(cells) == "table" then n = #cells elseif type(cells) == "number" then n = cells end
    if type(n) == "number" and n > 1 then return pts / n end
    return pts
end

-- 计算有效堆叠点数：与步兵混堆时炮兵 1 点按 6 点计；将领/副官/信息标记无堆叠值。
-- 返回 points 或 nil, reason。
function M.effectivePoints(units)
    if type(units) ~= "table" then return nil, "units_missing" end
    local hasInfantry = false
    local points = 0
    for i, unit in ipairs(units) do
        if type(unit) ~= "table" then return nil, "unit_must_be_a_table" end
        local arm = normArm(unit.arm or unit.kind)
        if not arm then return nil, "unit_arm_missing" end
        if arm == "aaw" then
            -- AAW 的堆叠值单列，不参与普通点数上限折算。
        elseif arm == "infantry" or arm == "cavalry" or arm == "artillery" then
            local pts = unitPoints(unit)
            if pts == nil then return nil, "unit_points_missing" end
            if arm == "infantry" and pts > 0 then hasInfantry = true end
            if arm == "artillery" and hasInfantry == false then
                -- 步兵可能出现在后面，先记录，末尾统一折算。
            end
        elseif arm == "support" or arm == "leader" then
            -- 不计入堆叠上限。
        else
            return nil, "unknown_unit_arm"
        end
    end
    -- 第二遍做炮兵折算，避免堆叠顺序影响。
    for _, unit in ipairs(units) do
        local arm = normArm(unit.arm or unit.kind)
        if arm == "infantry" or arm == "cavalry" then
            points = points + unitCellPoints(unit)
        elseif arm == "artillery" then
            local pts = unitCellPoints(unit)
            if hasInfantry then points = points + pts * 6
            else points = points + pts end
        end
    end
    return points, nil, hasInfantry
end

-- 11.1.2 非法混堆与自动混乱；11.1.1 上限。
-- spec = { units = { {id, arm, points, state, formation, echelon, old_guard, ...}, ... },
--          terrain, chart, voluntary = true|false (默认 true), hex?, scenario?, date?
--          allow_override? (仅由上层裁决，不改变本函数判定) }
function M.checkStack(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if type(spec.units) ~= "table" then return missing("units_missing") end
    local voluntary = spec.voluntary ~= false
    local violations, warnings = {}, {}
    local arms, infantryCount, cavalryCount, artilleryCount, aawCount, skirmishCount = {}, 0, 0, 0, 0, 0, 0
    local nonSkirmishBattle, battleUnits, battalionCount = 0, 0, 0
    local hasInfantry, hasCavalry, hasArtillery, hasAAW = false, false, false, false
    local states = {}

    for i, unit in ipairs(spec.units) do
        if type(unit) ~= "table" then return invalid("unit_must_be_a_table", { index = i }) end
        local arm = normArm(unit.arm or unit.kind)
        if not arm then return missing("unit_arm_missing", { index = i, unit = unit.id }) end
        arms[i] = arm
        local formation = unit.formation
        local isSkirmish = formation == "skirmish" or unit.skirmish == true
        local isSupport = (arm == "leader" or arm == "support")
        local isBattle = (arm == "infantry" or arm == "cavalry" or arm == "artillery")
        if unit.state ~= nil and STATE_RANK[unit.state] == nil then
            return invalid("unknown_unit_state", { unit = unit.id })
        end
        if arm == "infantry" then hasInfantry = true; infantryCount = infantryCount + 1
        elseif arm == "cavalry" then hasCavalry = true; cavalryCount = cavalryCount + 1
        elseif arm == "artillery" then hasArtillery = true; artilleryCount = artilleryCount + 1
        elseif arm == "aaw" then hasAAW = true; aawCount = aawCount + 1 end
        if isSkirmish then skirmishCount = skirmishCount + 1 end
        if isBattle or arm == "aaw" then
            if unit.points == nil then return missing("unit_points_missing", { unit = unit.id }) end
            if type(unit.points) ~= "number" or unit.points < 0 then return invalid("unit_points_invalid", { unit = unit.id }) end
        end
        if isBattle then
            battleUnits = battleUnits + 1
            if not isSkirmish then nonSkirmishBattle = nonSkirmishBattle + 1 end
            local e = unit.echelon
            if e == "battalion" or e == "regiment" then battalionCount = battalionCount + 1 end
        end
        if unit.state then states[#states + 1] = { id = unit.id, state = unit.state, arm = arm, isBattle = isBattle } end
        if unit.cells ~= nil and type(unit.cells) ~= "table" then return invalid("unit_cells_invalid", { unit = unit.id }) end
    end

    local points, perr = M.effectivePoints(spec.units)
    if not points then return missing(perr) end

    -- 11.1.1 / 11.1.1.1 地形上限
    local limitInfo = nil
    local overLimit = false
    local difference = 0
    if nonEmpty(spec.terrain) then
        local lim = M.stackLimit({ chart = spec.chart or spec.stacking_chart or spec.table,
            terrain = spec.terrain, scenario = spec.scenario, date = spec.date })
        if lim.status == "missing" then return lim end
        if lim.status ~= "ok" then return lim end
        limitInfo = lim
        if not lim.unlimited and lim.max_points ~= nil then
            local withinBattalionException = false
            if lim.max_battalions ~= nil and battleUnits > 0 then
                -- 「N 点或一个营」：仅按战斗单位计；将领/副官等无堆叠值单位不占营名额。
                withinBattalionException = (battleUnits <= lim.max_battalions and battalionCount == battleUnits
                    and not hasAAW)
            end
            if points > lim.max_points and not withinBattalionException then
                overLimit = true
                difference = points - lim.max_points
            elseif lim.max_battalions ~= nil and battleUnits > lim.max_battalions and points > lim.max_points then
                overLimit = true
                difference = points - lim.max_points
            end
        elseif lim.max_battalions ~= nil and lim.max_points == nil then
            if battleUnits > lim.max_battalions then
                overLimit = true
                difference = battleUnits - lim.max_battalions
            end
        end
    elseif (spec.chart or spec.stacking_chart or spec.table) ~= nil then
        return missing("terrain_missing")
    else
        return missing("stacking_chart_missing")
    end

    if overLimit then
        violations[#violations + 1] = {
            kind = "over_limit", reason = "over_limit",
            hex = spec.hex, difference = difference,
            effective_points = points, max_points = limitInfo.max_points,
            battle_units = battleUnits, max_battalions = limitInfo.max_battalions,
            voluntary = voluntary
        }
    end

    -- 11.1.2 兵种/阵型混堆
    if hasInfantry and hasCavalry then
        violations[#violations + 1] = { kind = "infantry_cavalry_mix", reason = "infantry_cavalry_mix", voluntary_forbidden = voluntary }
    end
    if hasCavalry and hasArtillery then
        violations[#violations + 1] = { kind = "cavalry_artillery_mix", reason = "cavalry_artillery_mix", voluntary_forbidden = voluntary }
    end
    if skirmishCount > 0 and nonSkirmishBattle > 0 then
        violations[#violations + 1] = { kind = "skirmish_mix", reason = "skirmish_mix", voluntary_forbidden = voluntary }
    end
    if hasAAW and (battleUnits + aawCount > 1) then
        violations[#violations + 1] = { kind = "aaw_stack", reason = "aaw_stack", voluntary_forbidden = voluntary }
    end

    -- 秩序：良好与混乱自愿终局自动混乱，不触发堆叠违规；PGD 混堆属非法堆叠。
    local goodCount, disorderCount, pgdCount = 0, 0, 0
    for _, u in ipairs(states) do
        if u.isBattle then
            if u.state == "good" then goodCount = goodCount + 1
            elseif u.state == "disorder" then disorderCount = disorderCount + 1
            elseif u.state == "pgd" then pgdCount = pgdCount + 1 end
        end
    end
    local autoDisorder = false
    local resultingStates = {}
    for _, u in ipairs(states) do resultingStates[u.id] = u.state end
    if voluntary and goodCount > 0 and disorderCount > 0 and pgdCount == 0 then
        autoDisorder = true
        for _, u in ipairs(states) do
            if u.isBattle and u.state == "good" then resultingStates[u.id] = "disorder" end
        end
    end
    if pgdCount > 0 and (goodCount > 0 or disorderCount > 0) then
        violations[#violations + 1] = {
            kind = "pgd_mix", reason = "pgd_mix", voluntary_forbidden = voluntary,
            good = goodCount, disorder = disorderCount, pgd = pgdCount
        }
    end

    local status = (#violations > 0) and "violation" or "ok"
    return result(status, (#violations > 0) and violations[1].reason or nil, {
        points = points, effective_points = points, has_infantry = hasInfantry,
        limit = limitInfo and limitInfo.limit or nil,
        max_points = limitInfo and limitInfo.max_points or nil,
        max_battalions = limitInfo and limitInfo.max_battalions or nil,
        violations = violations, warnings = warnings,
        auto_disorder = autoDisorder, resulting_states = resultingStates,
        auto_disorder_rule = autoDisorder and "11.1.2" or nil
    })
end

-- 11.1.2.1 多格阵型排他：多格阵型范围格内不得有别的单位；炮兵/将领只能占其中一格。
-- spec = { units = { {id, arm, cells = {"h1","h2"}, multi_hex=true, stack_group="same"}, ... } }
function M.checkMultiHex(spec)
    if type(spec) ~= "table" or type(spec.units) ~= "table" then return missing("units_missing") end
    local violations = {}
    for i, unit in ipairs(spec.units) do
        if type(unit) ~= "table" then return invalid("unit_must_be_a_table") end
        local cells = unit.cells
        if cells ~= nil and type(cells) ~= "table" then return invalid("unit_cells_invalid") end
        if unit.multi_hex and (type(cells) ~= "table" or #cells < 2) then
            return missing("multi_hex_cells_missing", { unit = unit.id })
        end
    end
    local multi = {}
    for i, unit in ipairs(spec.units) do
        local cells = unit.cells or {}
        if unit.multi_hex then
            local set = {}
            for _, h in ipairs(cells) do set[h] = true end
            multi[#multi + 1] = { index = i, unit = unit, set = set, all = cells }
        end
    end
    for _, m in ipairs(multi) do
        for j, other in ipairs(spec.units) do
            if j ~= m.index and not other.multi_hex then
                local arm = normArm(other.arm or other.kind)
                local overlap = false
                for _, h in ipairs(other.cells or {}) do if m.set[h] then overlap = true end end
                if overlap then
                    if arm == "artillery" or arm == "leader" or arm == "support" then
                        if (other.cells and #other.cells > 1) or (other.cell and other.cell ~= m.unit.cells[1]) then
                            violations[#violations + 1] = {
                                kind = "multi_hex_support_multi_cell", reason = "multi_hex_support_multi_cell",
                                unit = other.id, formation_unit = m.unit.id
                            }
                        end
                    else
                        violations[#violations + 1] = {
                            kind = "multi_hex_exclusive", reason = "multi_hex_exclusive",
                            unit = other.id, formation_unit = m.unit.id, hex = (other.cells or {})[1]
                        }
                    end
                end
            elseif j ~= m.index and other.multi_hex then
                -- 两个多格阵型不得共享格子，除非属于同一个堆叠组（同组视为同一堆叠的延伸）。
                if other.stack_group == nil or m.unit.stack_group == nil
                    or other.stack_group ~= m.unit.stack_group then
                    for _, h in ipairs(other.cells or {}) do
                        if m.set[h] then
                            violations[#violations + 1] = {
                                kind = "multi_hex_exclusive", reason = "multi_hex_exclusive",
                                unit = other.id, formation_unit = m.unit.id, hex = h
                            }
                            break
                        end
                    end
                end
            end
        end
    end
    -- 炮兵/将领与多格阵型同堆叠但自身列了多个格：只能占其中一格。
    for _, m in ipairs(multi) do
        for _, other in ipairs(spec.units) do
            if other ~= m.unit and other.multi_hex == true and other.stack_group == m.unit.stack_group
                and (normArm(other.arm or other.kind) == "artillery" or normArm(other.arm or other.kind) == "leader") then
                if type(other.cells) == "table" and #other.cells > 1 then
                    violations[#violations + 1] = {
                        kind = "multi_hex_support_multi_cell", reason = "multi_hex_support_multi_cell",
                        unit = other.id, formation_unit = m.unit.id
                    }
                end
            end
        end
    end
    if #violations > 0 then
        return result("violation", violations[1].reason, { violations = violations })
    end
    return result("ok", nil, { violations = {} })
end

-- 11.1.4 违规结果表（anxxx.stacking_violation.json 结构）。
-- table = { rows = { {condition=...,result=...}, ... }, notes={...} }
-- 也接受结构化 rows：{ states = {"good","disorder"}, effect="transfer"|"morale_check"|"pgd_retreat", modifier=-12 }
local function pairKey(states)
    local a, b = states[1], states[2]
    if not STATE_RANK[a] or not STATE_RANK[b] then return nil end
    if STATE_RANK[a] > STATE_RANK[b] then a, b = b, a end
    return a .. "+" .. b
end
local PAIR_LABEL = {
    ["good+good"] = "良好秩序与良好秩序", ["disorder+disorder"] = "混乱与混乱",
    ["good+disorder"] = "良好秩序与混乱", ["good+pgd"] = "良好秩序与PGD",
    ["disorder+pgd"] = "混乱与PGD", ["pgd+pgd"] = "PGD与PGD"
}
local function countOccurrences(text, needle)
    local n, pos = 0, 1
    while true do
        local s = string.find(text, needle, pos, true)
        if not s then break end
        n = n + 1
        pos = s + #needle
    end
    return n
end
local function statesFromCondition(text)
    if type(text) ~= "string" then return nil end
    local t = text
    -- 计数关键词出现次数（PGD 写作 PGD 或 PGD(溃退)；严重混乱按 PGD 计）。
    local g = countOccurrences(t, "良好秩序")
    local p = countOccurrences(t, "PGD") + countOccurrences(t, "严重混乱")
    local d, pos = 0, 1
    while true do
        local s = string.find(t, "混乱", pos, true)
        if not s then break end
        local before = string.sub(t, s - 6, s - 1)
        if before ~= "严重" then d = d + 1 end
        pos = s + 2
    end
    if g + d + p ~= 2 then return nil end
    local list = {}
    for _ = 1, g do list[#list + 1] = "good" end
    for _ = 1, d do list[#list + 1] = "disorder" end
    for _ = 1, p do list[#list + 1] = "pgd" end
    return list
end
-- 表中允许一行覆盖多个状态对，例如「良好秩序与良好秩序，或混乱与混乱」。
local function conditionPairs(text)
    if type(text) ~= "string" then return {} end
    local out = {}
    for part in string.gmatch(text, "[^，,；;]+") do
        local cleaned = string.gsub(part, "^%s*或%s*", "")
        local st = statesFromCondition(cleaned)
        local k = st and pairKey(st)
        if k then out[#out + 1] = k end
    end
    return out
end
local function parseRawResult(text)
    if type(text) ~= "string" then return nil end
    if string.find(text, "转移", 1, true) then
        return { effect = "transfer", text = text }
    end
    if string.find(text, "士气检定", 1, true) then
        local mod = string.match(text, "%-%s*(%d+)") or string.match(text, "−%s*(%d+)") or string.match(text, "-(%d+)")
        if not mod then
            mod = string.match(text, "(%d+)")
        end
        if not mod then return nil end
        return { effect = "morale_check", modifier = -tonumber(mod), text = text }
    end
    if string.find(text, "PGD", 1, true) then
        return { effect = "pgd_retreat", text = text }
    end
    if string.find(text, "无", 1, true) then
        return { effect = "none", text = text }
    end
    return nil
end
function M.violationLookup(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local tbl = spec.table or spec.violation_table
    if type(tbl) ~= "table" or type(tbl.rows) ~= "table" then return missing("stacking_violation_table_missing") end
    local states = spec.states
    if type(states) ~= "table" or #states ~= 2 then return missing("states_pair_missing") end
    local key = pairKey(states)
    if not key then return invalid("unknown_unit_state") end
    local found, parsed = nil, nil
    for _, row in ipairs(tbl.rows) do
        local rowKey = nil
        if type(row.states) == "table" and #row.states == 2 then rowKey = pairKey(row.states)
        elseif type(row.pair) == "string" then
            local a, b = string.match(row.pair, "^(%w+)%+(%w+)$")
            if a and b then rowKey = pairKey({ a, b }) end
        end
        if rowKey == nil and type(row.condition) == "string" then
            for _, pk in ipairs(conditionPairs(row.condition)) do
                if pk == key then rowKey = key; break end
            end
            -- 无显式状态文本时用表内固定中文标签比对。
            if rowKey == nil and row.condition == PAIR_LABEL[key] then rowKey = key end
        end
        if rowKey == key then found = row; break end
    end
    if not found then return missing("stacking_violation_row_missing", { pair = key }) end
    local effect, parsedRes
    if found.effect ~= nil or found.modifier ~= nil then
        effect = found.effect
        parsedRes = { effect = effect, modifier = found.modifier, text = found.result or found.text }
        if effect == "transfer" and found.modifier == nil then parsedRes.modifier = nil end
    else
        parsedRes = parseRawResult(found.result or found.text)
        if not parsedRes then return missing("stacking_violation_result_unparsed", { pair = key }) end
    end
    return result("ok", nil, {
        pair = key, row = deepcopy(found), effect = parsedRes.effect,
        modifier = parsedRes.modifier, text = parsedRes.text,
        raw = found.result or found.text, notes = deepcopy(tbl.notes or tbl.footnotes or {})
    })
end

-- 11.1.4 完整裁决：查表 → 脚注例外/全员检定 → 结果。
-- spec = { states={"good","pgd"}, table, passive_movement=true?, terrain="open"|..., nearest_enemy_distance=N?,
--          still_violating? }。良/PGD 为士气检定 -12（footnote 2 一般修正也适用），
--          被动移动全员检定（footnote 1），PGD 溃退在非空地且距最近敌 >15 不受限（footnote 3）。
function M.violationResult(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    local lookup = M.violationLookup(spec)
    if lookup.status ~= "ok" then return lookup end
    local base = {
        pair = lookup.pair, effect = lookup.effect, modifier = lookup.modifier,
        text = lookup.text, raw = lookup.raw, notes = lookup.notes,
        all_units_morale_check = false, transfer_required = false,
        pgd_retreat = false, exempt = false, morale_check_required = false
    }
    if lookup.effect == "transfer" then
        base.transfer_required = true
        base.all_units_morale_check = spec.passive_movement == true
        base.morale_check_required = base.all_units_morale_check
        base.transfer_if_still_violating = true
    elseif lookup.effect == "morale_check" then
        base.morale_check_required = true
        base.all_units_morale_check = true
        base.transfer_if_still_violating = true
    elseif lookup.effect == "pgd_retreat" then
        -- 脚注 3：溃退单位若不处于空地且离最近敌方单位超过 15 格，不受此堆叠规则限制。
        if spec.terrain == nil or spec.nearest_enemy_distance == nil then
            return missing("footnote3_data_missing", { pair = lookup.pair })
        end
        base.pgd_retreat = true
        local terrainKey = string.lower(string.gsub(tostring(spec.terrain or ""), "^%s*(.-)%s*$", "%1"))
        local openTerrain = terrainKey == "open" or terrainKey == "clear" or terrainKey == "plain"
            or terrainKey == "平地" or terrainKey == "空地" or terrainKey == "开阔" or terrainKey == "开阔地"
        if not openTerrain and spec.nearest_enemy_distance > 15 then
            base.exempt = true
            base.pgd_retreat = false
            base.effect = "none"
        end
    end
    base.after_morale_still_violating = spec.still_violating
    return result("ok", nil, base)
end

-- 11.1.3 无将领堆叠士气惩罚：每个超出第一个且不小于营/团规模的战斗单位 -3。
function M.commandStackModifier(spec)
    if type(spec) ~= "table" then return missing("spec_missing") end
    if spec.has_leader == nil then return missing("has_leader_missing") end
    if type(spec.units) ~= "table" then return missing("units_missing") end
    if spec.has_leader == true then
        return result("ok", nil, { modifier = 0, counted = {}, uncounted = {} })
    end
    local counted, uncounted = {}, {}
    for _, unit in ipairs(spec.units) do
        local arm = normArm(unit.arm or unit.kind)
        if not arm then return missing("unit_arm_missing") end
        if arm == "infantry" or arm == "cavalry" then
            local e = unit.echelon or unit.size_class
            if e == nil then return missing("unit_echelon_missing", { unit = unit.id }) end
            local smaller = false
            if arm == "infantry" then
                smaller = (e == "company" or e == "half_battalion" or e == "wing" or e == "battalion_half"
                    or unit.smaller_than_battalion == true)
            elseif arm == "cavalry" then
                smaller = (e == "squadron" or e == "company" or unit.smaller_than_regiment == true)
            end
            if smaller then uncounted[#uncounted + 1] = unit.id
            else counted[#counted + 1] = unit.id end
        elseif arm == "artillery" then
            counted[#counted + 1] = unit.id
        end
    end
    local extra = math.max(0, #counted - 1)
    return result("ok", nil, {
        modifier = -3 * extra, extra_units = extra, counted = counted, uncounted = uncounted,
        rule = "11.1.3"
    })
end

-- 11.3 / 11.3.1 建制与国籍混堆修正，以及老近卫军加成。
-- spec = { units = 自上而下 { {id, arm, corps, nationality, old_guard, old_guard_infantry, is_leader}, ... },
--          common_commander = true? (同一将领为堆叠所有单位共同指挥) }
-- 返回 modifier（用于该格所有士气检定）、reasons、per_unit_bonus（老近卫军 +6）。
function M.corpsMoraleModifier(spec)
    if type(spec) ~= "table" or type(spec.units) ~= "table" then return missing("units_missing") end
    local battle, corpsSet, natSet, corps, nats = {}, {}, {}, 0, 0
    local hasOldGuardInfantry = false
    local firstOldGuardInfantryIndex = nil
    local nonOldGuardBelow = {}
    for i, unit in ipairs(spec.units) do
        local arm = normArm(unit.arm or unit.kind)
        if not arm then return missing("unit_arm_missing") end
        if arm == "infantry" or arm == "cavalry" or arm == "artillery" then
            local battleIndex = #battle + 1
            battle[#battle + 1] = { index = battleIndex, unit = unit, arm = arm }
            if unit.corps == nil or unit.nationality == nil then return missing("unit_corps_or_nationality_missing") end
            if not corpsSet[unit.corps] then corpsSet[unit.corps] = true; corps = corps + 1 end
            if not natSet[unit.nationality] then natSet[unit.nationality] = true; nats = nats + 1 end
            if unit.old_guard_infantry == true or (unit.old_guard == true and arm == "infantry") then
                hasOldGuardInfantry = true
                if not firstOldGuardInfantryIndex then firstOldGuardInfantryIndex = battleIndex end
            end
        end
    end
    if #battle == 0 then return result("ok", nil, { modifier = 0, reasons = {}, per_unit_bonus = {}, old_guard_infantry = false }) end
    local mixed = (corps > 1) or (nats > 1)
    -- 例外 1：与军团或军将领同堆叠，且该将领是堆叠所有单位的共同将领（由调用方确认）。
    local sharedCommander = spec.common_commander == true
    -- 例外 2：非老近卫军单位位于老近卫军单位之下（老近卫军在上/在前）。
    local oldGuardAboveAll = hasOldGuardInfantry and firstOldGuardInfantryIndex == 1
    local ignoreMixed = sharedCommander or oldGuardAboveAll
    local modifier = (mixed and not ignoreMixed) and -6 or 0

    local perUnitBonus = {}
    if hasOldGuardInfantry then
        for i, b in ipairs(battle) do
            local isOG = b.unit.old_guard_infantry == true or (b.unit.old_guard == true and b.arm == "infantry")
            if not isOG and firstOldGuardInfantryIndex and b.index > firstOldGuardInfantryIndex then
                perUnitBonus[b.unit.id] = 6
            end
        end
    end
    return result("ok", nil, {
        modifier = modifier, mixed_corps_or_nationality = mixed,
        ignored_by_common_commander = sharedCommander,
        ignored_by_old_guard_above = oldGuardAboveAll and mixed,
        old_guard_infantry = hasOldGuardInfantry,
        per_unit_bonus = perUnitBonus, rule = "11.3"
    })
end

-- 11.1.5 位移优先级：非良好秩序优先（PGD 比混乱差），同秩序按最近进入（arrived_seq 高者先）。
-- 返回排序后的单位 id 列表（最该先被位移的在前）。
function M.displacementOrder(units)
    if type(units) ~= "table" then return nil, "units_missing" end
    local list = {}
    for i, u in ipairs(units) do
        if type(u) ~= "table" then return nil, "unit_must_be_a_table" end
        local state = u.state or "good"
        if STATE_RANK[state] == nil then return nil, "unknown_unit_state" end
        list[#list + 1] = { id = u.id, index = i, state = state, seq = u.arrived_seq or u.arrival_seq or 0 }
    end
    table.sort(list, function(a, b)
        if STATE_RANK[a.state] ~= STATE_RANK[b.state] then return STATE_RANK[a.state] > STATE_RANK[b.state] end
        if a.seq ~= b.seq then return a.seq > b.seq end
        return a.index > b.index
    end)
    local ids = {}
    for i, u in ipairs(list) do ids[i] = u.id end
    return ids
end

-- 11.2 加入堆叠：移动单位置于底部，并须与最上方单位阵型一致（变阵不是免费）。
function M.joinStack(spec)
    if type(spec) ~= "table" or type(spec.stack) ~= "table" or type(spec.moving) ~= "table" then
        return missing("stack_or_moving_missing")
    end
    local new = {}
    for i, u in ipairs(spec.stack) do new[i] = deepcopy(u) end
    local top = new[1]
    local moving = deepcopy(spec.moving)
    local changeRequired = false
    local oldFormation = moving.formation
    if top and top.formation and moving.formation and top.formation ~= moving.formation then
        changeRequired = true
        moving.formation = top.formation
    end
    new[#new + 1] = moving
    return result("ok", nil, {
        stack = new, placement = "bottom", moving_id = moving.id,
        formation_change_required = changeRequired,
        old_formation = oldFormation, new_formation = moving.formation,
        top_formation = top and top.formation or nil,
        formation_change_not_free = changeRequired,
        rule = "11.1.2 / 11.2"
    })
end

-- 11.2.1 / 11.2.1.1 / 11.1.5.1：改变堆叠顺序或穿行行列。
function M.canChangeOrder(spec)
    if type(spec) ~= "table" or type(spec.units) ~= "table" or #spec.units == 0 then
        return missing("units_missing")
    end
    local reasons = {}
    for _, u in ipairs(spec.units) do
        if u.voluntary_eligible ~= true then reasons[#reasons + 1] = "not_voluntary_eligible:" .. tostring(u.id) end
        if type(u.remaining_mp) ~= "number" or u.remaining_mp <= 0 then
            reasons[#reasons + 1] = "no_remaining_mp:" .. tostring(u.id)
        end
    end
    if #reasons > 0 then
        return invalid("stack_order_change_requirements_not_met", { reasons = reasons })
    end
    local reaction = spec.in_zoi == true
    return result("ok", nil, {
        allowed = true, mp_cost = 0,
        opportunity_reaction = reaction, rule = reaction and "11.2.1.1" or "11.2.1",
        passage_of_lines = spec.passage_of_lines == true
    })
end

-- 11.1.5 位移执行：按优先顺序移出超限/非法堆叠的单位，保持朝向与阵型。
-- spec = { units = { {id, points, effective_points?, state, arrived_seq, facing, formation}, ... },
--          needed_points (需要移出的有效点数) 或 keep_ids = {...} }
-- 简化：按单位自身有效点数扣除，直到剩余点数 <= limit；由调用方确认其余单位合法。
function M.chooseDisplaced(spec)
    if type(spec) ~= "table" or type(spec.units) ~= "table" then return missing("units_missing") end
    if spec.limit == nil or type(spec.limit) ~= "number" then return missing("limit_missing") end
    local order, err = M.displacementOrder(spec.units)
    if not order then return invalid(err) end
    local byId = {}
    for _, u in ipairs(spec.units) do byId[u.id] = u end
    -- 有效点数折算：与步兵混堆时炮兵 *6（调用方也可直接给 effective_points）。
    local hasInfantry = false
    for _, u in ipairs(spec.units) do
        local arm = normArm(u.arm or u.kind)
        if arm == "infantry" and (u.points or 0) > 0 then hasInfantry = true end
    end
    local function eff(u)
        if u.effective_points ~= nil then return u.effective_points end
        local arm = normArm(u.arm or u.kind)
        if arm == "artillery" and hasInfantry then return (u.points or 0) * 6 end
        if arm == "leader" or arm == "support" then return 0 end
        return u.points or 0
    end
    local total = 0
    for _, u in ipairs(spec.units) do total = total + eff(u) end
    local displaced, remaining_order = {}, order
    while total > spec.limit and #remaining_order > 0 do
        local id = table.remove(remaining_order, 1)
        local u = byId[id]
        displaced[#displaced + 1] = {
            id = id, effective_points = eff(u), state = u.state or "good",
            keep_facing = true, keep_formation = true,
            facing = u.facing, formation = u.formation, rule = "11.1.5"
        }
        total = total - eff(u)
    end
    if total > spec.limit then
        return missing("displacement_insufficient")
    end
    return result("ok", nil, {
        displaced = displaced, remaining_points = total, limit = spec.limit,
        displaced_ids = (function() local ids = {} for i, d in ipairs(displaced) do ids[i] = d.id end return ids end)()
    })
end

return M