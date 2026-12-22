-- 《莫斯科瓦》专规 4.11／4.12（并覆盖验收 T14：大多面堡守军抵抗失败仍抵抗）。
--
-- 4.12 明文：大多面堡（Great Redoubt）内的守军遭到突击／冲锋时**自动抵抗**，不需要靠士气
-- 检定成败来决定是否抵抗；但仍要掷骰判定其**防御射击是否有效**：
--   * 掷骰通过 → 防御射击加倍、照常做纵队位移（具体档数由通规通用条文给）；
--   * 掷骰失败 → 防御射击不加倍、不做纵队位移，但该单位**不变为混乱**，保持其士气状态。
--
-- 本条不是「改数值」而是「改结果」：本模块只调用通规 core/an_xxx/rules/morale.lua 的通用
-- 扩展点（堆叠条目的 `forced_outcome`（强制结果）与 `on_failure = { state = "keep" }`
-- （失败后果的局部替换）），通规里没有作品名、格号或条号，作品语义只在本文件里给出。
--
-- 未知不等于零（T21）：格地形未登记／地形代码未映射／行为（突击或冲锋）未给／骰点未给／
-- 守军缺印刷士气值时的强制结果冲突 → 一律显式报缺或报错；**不给**「抵抗成功」的结论，
-- 更不默认防御射击加倍。
--
-- 口径（写入 spec.md，待回核）：
--   * `on_failure = { state = "keep" }` 只挡住 20.1.4 的状态迁移；检定本身仍如实记为 fail，
--     "仍抵抗"体现为 `resisted = true` + `state_kept = true`（4.12 未提士气状态以外的后果）。
--   * 4.12 未规定位移（displacement）：通规结果里的 `displace` 原样带出，不解释。
--   * 强制结果模式下（`forced_outcome`）本模块**拒绝**推断防御射击是否加倍
--     （`fire_effectiveness = "not_evaluated"`），因为 override 的正是这次掷骰。
--
-- 构造式注入（与 core 各模块同风格）：
--   local redoubt = dofile("titles/moscowa/rules/redoubt.lua")({
--       area = <实现 terrain(hex) 的地图视图>,
--       terrain = <titles/moscowa/tables/terrain.lua 地形语义数据>,
--       morale = <core/an_xxx/rules/morale.lua 模块>,
--   })

local function make(deps)
    assert(type(deps) == "table", "injected deps required")
    assert(type(deps.area) == "table" and type(deps.area.terrain) == "function",
        "map area view (terrain(hex)) must be injected")
    assert(type(deps.terrain) == "table" and type(deps.terrain.hexes) == "table"
        and type(deps.terrain.columns) == "table", "title terrain data must be injected")
    assert(type(deps.morale) == "table" and type(deps.morale.newEvent) == "function"
        and type(deps.morale.addReason) == "function" and type(deps.morale.resolve) == "function",
        "core morale module must be injected")

    local area, terrainData, morale = deps.area, deps.terrain, deps.morale
    local M = {}

    local AUTO_RESIST_RULES = { "4.12" }
    local ACTIONS = { assault = true, charge = true }

    local function result(status, reason, trace, fields)
        local out = { status = status, reason = reason, trace = trace or {} }
        if fields then
            for key, value in pairs(fields) do out[key] = value end
        end
        return out
    end

    local function nonEmpty(value)
        return type(value) == "string" and value ~= ""
    end

    local function hex_of(entry)
        if type(entry) == "string" then return entry end
        if type(entry) == "table" then return entry.hex end
        return nil
    end

    -- 地形代码 → 是否大多面堡列（由地形语义数据推出，不另登记格号）。
    local function redoubt_of(code)
        if not nonEmpty(code) then return nil, "terrain_code_missing" end
        local entry = terrainData.hexes[code]
        if type(entry) ~= "table" then return nil, "terrain_code_unmapped" end
        if not nonEmpty(entry.fire_defense_column) then
            return nil, "terrain_column_undetermined"
        end
        return entry.fire_defense_column == terrainData.columns.great_redoubt, nil
    end

    -- 4.11／4.12：守军是否位于大多面堡格。spec = { hex = "格号" } | { terrain = <代码> }
    function M.state(spec)
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table") end
        local hex = hex_of(spec)
        local code = spec.terrain
        if not nonEmpty(code) then
            if not nonEmpty(hex) then return result("missing", "hex_missing") end
            local view = area.terrain(hex)
            if type(view) ~= "table" then
                return result("missing", "hex_terrain_unknown", { hex = hex })
            end
            code = view.terrain
        end
        local in_redoubt, reason = redoubt_of(code)
        if in_redoubt == nil then
            return result("missing", reason, { hex = hex, terrain = code })
        end
        return result("ok", nil, { hex = hex, terrain = code }, {
            in_redoubt = in_redoubt, terrain = code, hex = hex,
            rules = AUTO_RESIST_RULES,
        })
    end

    -- 只要「是否自动抵抗」这个标志时的便捷入口。
    function M.autoResist(spec)
        local state = M.state(spec)
        if state.status ~= "ok" then return state end
        return result("ok", nil, state.trace, {
            in_redoubt = state.in_redoubt, auto_resist = state.in_redoubt,
            terrain = state.terrain, hex = state.hex, rules = AUTO_RESIST_RULES,
        })
    end

    -- 4.12：掷骰判定「防御射击是否有效」，并施加失败后果的局部替换。
    -- spec = {
    --   defender = { unit = "算子标识", hex = "格号" | terrain = <代码>, morale = <印刷士气值或 "-">,
    --                state = "good"|"disorder"|"pgd"（可选，缺则如实报 state_unknown） },
    --   action = "assault" | "charge"（必给：条文只覆盖这两种情形）,
    --   dice = <有序双骰 11–66>,            -- 强制结果模式下同样记录（自然 11 规则照旧）
    --   reasons = { { unit = ? , source = , value = , rules = ? }, … },  -- 例：assault.reasons() 的输出
    --   forced_outcome = "pass"|"fail"（可选：局部替换这次掷骰的结果）,
    --   column_shift = <可选：未失败时本应做的纵队位移档数，仅原样带出>,
    --   event_id = "事件标识"（可选）,
    -- }
    function M.rollToStand(spec)
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table") end
        local defender = spec.defender
        if type(defender) ~= "table" then return result("missing", "defender_missing") end
        if not nonEmpty(defender.unit) then return result("missing", "defender_unit_missing") end
        if defender.morale == nil then return result("missing", "defender_morale_missing",
            { unit = defender.unit }) end
        if not nonEmpty(spec.action) then return result("missing", "action_missing",
            { unit = defender.unit }) end
        if not ACTIONS[spec.action] then
            return result("invalid", "unknown_action", { action = spec.action },
                { supported = { "assault", "charge" } })
        end
        if spec.dice == nil then return result("missing", "dice_missing", { unit = defender.unit }) end
        if spec.forced_outcome ~= nil and spec.forced_outcome ~= "pass"
            and spec.forced_outcome ~= "fail" then
            return result("invalid", "unknown_forced_outcome",
                { unit = defender.unit }, { forced_outcome = spec.forced_outcome })
        end

        local state = M.state({ hex = defender.hex, terrain = defender.terrain })
        if state.status ~= "ok" then
            return result(state.status, state.reason, state.trace, { defender = defender })
        end
        if not state.in_redoubt then
            -- 不在大多面堡格：4.12 不适用，通用条文原样生效。
            return result("none", "not_great_redoubt", { terrain = state.terrain },
                { in_redoubt = false, auto_resist = false, general_rules_unchanged = true,
                  rules = AUTO_RESIST_RULES })
        end

        local event = morale.newEvent({
            id = spec.event_id or ("moscowa.redoubt." .. defender.unit),
            cause = "great_redoubt_auto_resist",
        })
        local applied, foreign, duplicates = {}, {}, {}
        for index = 1, #(spec.reasons or {}) do
            local item = spec.reasons[index]
            if type(item) ~= "table" then
                return result("invalid", "reason_must_be_a_table", { index = index })
            end
            if item.unit ~= nil and item.unit ~= defender.unit then
                -- 例：把 assault.reasons() 的整体输出交进来时，攻方单位的条目在此搁置。
                foreign[#foreign + 1] = item
            else
                local added = morale.addReason(event, {
                    unit = defender.unit, source = item.source, value = item.value,
                    rules = item.rules,
                })
                if added.ok ~= true then
                    return result("invalid", added.reason or "reason_not_accepted", { index = index })
                end
                if added.duplicate then duplicates[#duplicates + 1] = item.source end
                applied[#applied + 1] = item
            end
        end

        local resolved = morale.resolve(event, {
            dice = spec.dice,
            stack = { {
                id = defender.unit,
                morale = defender.morale,
                state = defender.state,
                on_failure = { state = "keep" },
                forced_outcome = spec.forced_outcome,
            } },
        })
        if resolved.status ~= "ok" then
            return result(resolved.status, resolved.reason, resolved.trace, {
                defender = defender, event = event, morale_result = resolved,
            })
        end

        local entry = resolved.results[1]
        local forced = spec.forced_outcome ~= nil
        local fire_doubled, fire_effectiveness, column_shift, fire_reason
        if forced then
            -- 被 override 的正是这次掷骰：不推断防御射击的加倍与位移。
            fire_doubled, fire_effectiveness = nil, "not_evaluated"
            column_shift = nil
            fire_reason = "fire_effectiveness_not_evaluated_in_forced_mode"
        elseif entry.outcome == "pass" then
            fire_doubled, fire_effectiveness = true, "doubled"
            column_shift = spec.column_shift
        else
            fire_doubled, fire_effectiveness = false, "not_doubled"
            column_shift = 0
            fire_reason = "4.12"
        end

        return result("ok", nil, {
            event = event.id, cause = event.cause, dice = spec.dice,
            action = spec.action, outcome = entry.outcome,
            unit = defender.unit, terrain = state.terrain,
        }, {
            -- 4.12：无论检定成败，守军都抵抗（自动抵抗），失败只影响防御射击与位移。
            resisted = true, auto_resist = true,
            outcome = entry.outcome, forced = forced, forced_outcome = spec.forced_outcome,
            state_kept = entry.state_kept, next_state = entry.next_state,
            state_unknown = entry.state_unknown,
            fire_doubled = fire_doubled, fire_effectiveness = fire_effectiveness,
            fire_reason = fire_reason,
            column_shift = column_shift,
            column_shift_source = (entry.outcome == "pass" and not forced)
                and "per_general_rules" or nil,
            displace = resolved.displace,
            applied_reasons = applied, foreign_reasons = foreign, duplicate_sources = duplicates,
            morale_result = resolved, event = event,
            in_redoubt = true, rules = AUTO_RESIST_RULES,
        })
    end

    return M
end

return make
