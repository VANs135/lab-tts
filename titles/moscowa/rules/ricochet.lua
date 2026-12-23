-- 《莫斯科瓦》专规 4.18／4.18.1：地形与火炮跳弹（跳弹终止地形、上下坡边、一格阴影）。
--
-- 作品侧职责：读作品**格库**（`titles/moscowa/map/` 的格地形）与**格边库**（`slope` 与
-- `slope_up_hex` 推出的上／下坡），把结果映射成通规 `core/an_xxx/rules/artillery.lua`
-- 既有的 `M.ricochet` 契约：
--   trajectory[].stops_ricochet = true   —— 4.18 终止地形、4.18.1 上行斜坡边（跳入该格即终止）；
--   trajectory[].shadow       = true     —— 4.18.1 下行斜坡边（陡坡／常规斜坡都算）产生一格阴影区：
--                                           跳弹直接穿过该格、不产生影响，但**弹道继续**；
--   recompute                 = M.recompute —— 逐格重算回调：阴影格返回显式的「无影响」，
--                                            其余格原样转交通规的 `artillery.ricochetRecompute`。
--
-- 通规只见到 `stops_ricochet` / `shadow` 与回调，见不到作品名、格号或坡向元数据；本模块不读
-- TTS、不判 LOS、不判胜负。剧本与地图覆盖仍由 titles/moscowa/scenarios/ 与
-- titles/moscowa/map/area.lua::effective 承担（共用底图不改）。
--
-- 未知不等于零（T21）：格地形未登记、地形代码未映射、格边未标、坡边方向未标、
-- 4.18「水库格」在本作未标 → 一律 status = "missing" 并逐项列出，**不给整条弹道结论**；
-- 已可判定的逐格条目仍照原样带出，供调用方补录后重算。
--
-- 口径（写入 spec.md）：
--   * 4.18 的终止地形清单是穷举（土垒、平地、村庄等不在清单即不终止），记为
--     `terrain_stops = false` 并附条号，与「未知」显式区分；
--   * 阴影格与终止地形同时命中时**阴影优先**（4.18.1 明文「直接穿过该格而不会产生影响」），
--     并在条目上标 `stop_suppressed_by_shadow` 与 `suppressed_stop_rules` 供回核；
--   * 通规 18.9.4：`index` 等于 `spec.initial_target_index`（缺省 1）的条目遇上行斜坡边**不终止**，
--     记 `uphill_initial_target` 与 `stop_waived_by = "18.9.4"`；其余格仍按 4.18 终止；
--   * 通规 18.9.5：格脊对由调用方在条目上用 `ridge_targets`（两格各自的目标数据）显式给出，
--     本作格库没有 ridge 字段，故本模块只校验并留痕（`ridge_verified` 由地图边证据给出），
--     缺数据记入 `undetermined` 的 `ridge_targets_missing`，不按几何反推格脊。
--
-- 构造式注入（与 core 各模块同风格）：
--   local ricochet = injectedRicochetFactory({
--       area = <实现 crossing(from,to) 与 terrain(hex) 的地图视图>,
--       terrain = <titles/moscowa/tables/terrain.lua 地形语义数据>,
--       core = <core/an_xxx/rules/artillery.lua 模块（用 M.ricochet 与 M.ricochetRecompute）> })

local function make(deps)
    assert(type(deps) == "table", "injected deps required")
    assert(type(deps.area) == "table" and type(deps.area.crossing) == "function"
        and type(deps.area.terrain) == "function",
        "map area view (crossing(from, to) and terrain(hex)) must be injected")
    assert(type(deps.terrain) == "table" and type(deps.terrain.hexes) == "table"
        and type(deps.terrain.edges) == "table", "title terrain data must be injected")
    assert(type(deps.core) == "table" and type(deps.core.ricochet) == "function"
        and type(deps.core.ricochetRecompute) == "function",
        "core artillery ricochet interface must be injected")

    local area, terrainData, core = deps.area, deps.terrain, deps.core
    local M = {}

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

    local RICOCHET_RULES = (terrainData.provenance and terrainData.provenance.ricochet)
        or { "4.18", "4.18.1" }

    -- 格地形 → 本作地形语义条目；未登记或未映射一律返回 nil（调用方报缺，不得当平地）。
    local function terrain_of(hex)
        local view = area.terrain(hex)
        if type(view) ~= "table" then return nil, "hex_terrain_unknown" end
        local code = view.terrain
        if not nonEmpty(code) then return nil, "terrain_code_missing" end
        local entry = terrainData.hexes[code]
        if type(entry) ~= "table" then return nil, "terrain_code_unmapped" end
        return { hex = hex, code = code, entry = entry, view = view }, nil
    end

    -- 跨边 → 上／下坡信息（4.18.1）。from 缺省时该格边不参与判定并如实标出。
    local function hop_of(from, to)
        if not nonEmpty(from) then
            return { evaluated = false, reason = "start_hex_missing" }
        end
        local crossing = area.crossing(from, to)
        if type(crossing) ~= "table" then
            return { evaluated = false, reason = "crossing_view_invalid" }
        end
        if crossing.known ~= true then
            return { evaluated = true, known = false, reason = crossing.reason or "edge_unmarked" }
        end
        local out = {
            evaluated = true, known = true, from = from, to = to,
            slope = crossing.slope, steep = crossing.steep == true, gentle = crossing.gentle == true,
        }
        local uphill, downhill = crossing.uphill == true, crossing.downhill == true
        if uphill then
            local rule = terrainData.edges.uphill_slope
            if type(rule) == "table" and rule.stops_ricochet == true then
                out.stops_ricochet = true
                out.stop_reason = "uphill_slope_edge"
                out.stop_rules = rule.rules
            else
                out.rule_undetermined = "uphill_slope"
            end
        end
        if downhill then
            local rule = terrainData.edges.downhill_slope
            if type(rule) == "table" and rule.shadow_hex == true then
                out.shadow = true
                out.shadow_reason = "downhill_slope_edge"
                out.shadow_rules = rule.rules
            else
                out.rule_undetermined = "downhill_slope"
            end
        end
        -- slope 已标但上下坡方向未标（slope_up_hex 空）：无法判上行还是下行，报缺。
        if (out.steep or out.gentle) and not uphill and not downhill then
            out.direction_unknown = true
        end
        return out
    end

    -- 输入归一：元素可以是格号字符串，也可以是带调用方字段的表（target／empty／attack…）。
    local function normalize(entry)
        if nonEmpty(entry) then return { hex = entry }, nil end
        if type(entry) == "table" then
            if not nonEmpty(entry.hex) then return nil, "trajectory_hex_missing" end
            local out = {}
            for key, value in pairs(entry) do out[key] = value end
            return out, nil
        end
        return nil, "trajectory_entry_must_be_a_hex_or_a_table"
    end

    -- 4.18／4.18.1：把格号序列映射成通规 `trajectory[]`。
    -- spec = { hexes = { "格号" 或 { hex = , target = , empty = , attack = … } }, from = 起点格（可选） }
    function M.trajectory(spec)
        local trace = { clauses = RICOCHET_RULES }
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table", trace) end
        local list = spec.hexes
        if type(list) ~= "table" or #list == 0 then
            return result("missing", "trajectory_hexes_missing", trace)
        end
        local trajectory, unknown_hexes, unknown_edges, undetermined = {}, {}, {}, {}
        local ridge_hexes = {}

        local function add_stop(entry, stop_reason, rules)
            entry.stops_ricochet = true
            entry.stop_reasons = entry.stop_reasons or {}
            entry.stop_rules_list = entry.stop_rules_list or {}
            entry.stop_reasons[#entry.stop_reasons + 1] = stop_reason
            if rules ~= nil then entry.stop_rules_list[#entry.stop_rules_list + 1] = rules end
        end

        for index = 1, #list do
            local entry, entry_reason = normalize(list[index])
            if entry == nil then
                return result("invalid", entry_reason, trace, { index = index })
            end
            local previous = index > 1 and trajectory[index - 1].hex or spec.from
            -- 通规 18.9.4 的对象：射击处于上坡的最初目标（index 由调用方给，缺省第 1 格）。
            local initial_target = (spec.initial_target_index == nil and index == 1)
                or spec.initial_target_index == index
            -- 首个条目与起点格相同（弹道自起点格续算的常见调用形状）：不重复取该格的进入边。
            if previous == entry.hex then previous = nil end
            local hop = hop_of(previous, entry.hex)
            if hop.direction_unknown then
                undetermined[#undetermined + 1] = {
                    hex = entry.hex, index = index, reason = "slope_edge_direction_unmarked",
                    from = previous, rules = "4.18.1",
                }
            elseif hop.evaluated and hop.known == false then
                unknown_edges[#unknown_edges + 1] = {
                    hex = entry.hex, index = index, from = hop.from, reason = hop.reason,
                }
            elseif hop.rule_undetermined ~= nil then
                undetermined[#undetermined + 1] = {
                    hex = entry.hex, index = index,
                    reason = hop.rule_undetermined .. "_rule_undetermined",
                }
            elseif hop.stops_ricochet then
                if initial_target and hop.stop_reason == "uphill_slope_edge" then
                    -- 通规 18.9.4：射击处于上坡的最初目标不会终止弹道路径。
                    entry.uphill_initial_target = true
                    entry.stop_waived_by = "18.9.4"
                    entry.stop_waived_reason = hop.stop_reason
                else
                    add_stop(entry, hop.stop_reason, hop.stop_rules)
                end
            elseif hop.shadow then
                entry.shadow = true
                entry.shadow_reason = hop.shadow_reason
                entry.shadow_rules = hop.shadow_rules
            end
            if hop.evaluated then
                entry.edge = {
                    from = hop.from, to = hop.to, known = hop.known == true,
                    slope = hop.slope, steep = hop.steep, gentle = hop.gentle,
                }
                if hop.reason ~= nil then entry.edge_reason = hop.reason end
            else
                entry.edge_evaluated = false
                entry.edge_reason = hop.reason
            end

            local info, info_reason = terrain_of(entry.hex)
            if info == nil then
                entry.terrain_unknown = true
                entry.terrain_stops = "undetermined"
                entry.stop_policy = "undetermined"
                unknown_hexes[#unknown_hexes + 1] = {
                    hex = entry.hex, index = index, reason = info_reason,
                }
            else
                entry.terrain = info.code
                local rule = info.entry
                if rule.stop_policy == "undetermined" then
                    entry.terrain_stops = "undetermined"
                    entry.stop_policy = "undetermined"
                    undetermined[#undetermined + 1] = {
                        hex = entry.hex, index = index,
                        reason = "ricochet_stop_policy_undetermined",
                        terrain = info.code, rules = rule.rules,
                    }
                elseif rule.stops_ricochet == true then
                    entry.terrain_stops = true
                    if entry.shadow == true then
                        -- 4.18.1 阴影优先：明文「直接穿过该格而不会产生影响」。
                        entry.stop_suppressed_by_shadow = true
                        entry.stops_ricochet = false
                        entry.suppressed_stop_rules = rule.rules
                    else
                        add_stop(entry, "terrain", rule.rules)
                    end
                else
                    entry.terrain_stops = false
                    if entry.stops_ricochet ~= true then entry.stops_ricochet = false end
                end
            end
            -- 通规 18.9.5 格脊：本作格库（map/index.lua 的 numeric 边字段只有 road/path/rail/bridge/
            -- ferry/river/stream/slope/border）没有 ridge 通道，格脊对只能由调用方按实测地图
            -- 显式声明（entry.ridge_targets = 共用该格脊的两格各自的目标数据）。此处只校验与留痕，
            -- 不按 geometry 反推格脊；缺数据即记入 undetermined，不当作普通格。
            if entry.ridge_targets ~= nil then
                local ridge_targets = entry.ridge_targets
                if type(ridge_targets) ~= "table" or #ridge_targets ~= 2 then
                    undetermined[#undetermined + 1] = {
                        hex = entry.hex, index = index, reason = "ridge_targets_missing", rules = "18.9.5",
                    }
                else
                    local pair = {}
                    for ridge_index = 1, 2 do
                        local sub = ridge_targets[ridge_index]
                        if type(sub) ~= "table" or not nonEmpty(sub.hex) then
                            return result("invalid", "ridge_target_hex_missing", trace,
                                { index = index, ridge_index = ridge_index })
                        end
                        pair[ridge_index] = sub.hex
                    end
                    if pair[1] == pair[2] then
                        return result("invalid", "ridge_targets_must_be_two_distinct_hexes", trace, { index = index })
                    end
                    local shared = area.crossing(pair[1], pair[2])
                    local verified = type(shared) == "table" and shared.known == true and shared.ridge == true
                    entry.ridge = true
                    entry.ridge_pair = pair
                    entry.ridge_source = "caller_declared"
                    entry.ridge_verified = verified
                    entry.ridge_rules = "18.9.5"
                    ridge_hexes[#ridge_hexes + 1] = { index = index, hexes = pair, verified = verified }
                end
            end
            if entry.stops_ricochet == true and type(entry.stop_rules_list) == "table" then
                entry.stop_rules = table.concat(entry.stop_rules_list, "+")
            end
            trajectory[index] = entry
        end

        local stops_at
        for index = 1, #trajectory do
            if trajectory[index].stops_ricochet == true and stops_at == nil then stops_at = index end
        end
        local shadow_hexes = {}
        for index = 1, #trajectory do
            if trajectory[index].shadow == true then
                shadow_hexes[#shadow_hexes + 1] = trajectory[index].hex
            end
        end
        local status = "ok"
        local reason = nil
        if #unknown_hexes > 0 then
            status, reason = "missing", "hex_terrain_unknown"
        elseif #unknown_edges > 0 or #undetermined > 0 then
            status, reason = "missing", "trajectory_undetermined"
        end
        return result(status, reason, trace, {
            trajectory = trajectory, stops_at = stops_at,
            stop_hex = stops_at and trajectory[stops_at].hex or nil,
            unknown_hexes = unknown_hexes, unknown_edges = unknown_edges,
            undetermined = undetermined, shadow_hexes = shadow_hexes,
            ridge_hexes = ridge_hexes,
            rules = RICOCHET_RULES,
        })
    end

    -- 4.18.1：逐格重算回调。阴影格显式返回「无影响」（不是「本格无单位」，也不当 0 损失），
    -- 其余格原样转交通规的 artillery.ricochetRecompute。
    function M.recompute(hex_entry, index, ctx)
        local trace = {
            clause = "4.18.1", index = index,
            hex = type(hex_entry) == "table" and hex_entry.hex or nil,
        }
        if type(hex_entry) ~= "table" then
            return result("invalid", "hex_entry_must_be_a_table", trace)
        end
        if hex_entry.shadow == true then
            return result("ok", "ricochet_shadow_hex", trace, {
                shadow_hex = true, no_effect = true, losses = 0, rule = "4.18.1",
                stop_suppressed_by_shadow = hex_entry.stop_suppressed_by_shadow == true,
            })
        end
        return core.ricochetRecompute(hex_entry, index, ctx)
    end

    -- 端到端：建弹道 → 交 core.ricochet（逐格重算走本模块回调）。
    function M.resolve(spec)
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table") end
        local built = M.trajectory(spec)
        if built.status ~= "ok" then
            return result(built.status, built.reason, built.trace, {
                trajectory = built.trajectory, stops_at = built.stops_at,
                unknown_hexes = built.unknown_hexes, unknown_edges = built.unknown_edges,
                undetermined = built.undetermined, shadow_hexes = built.shadow_hexes,
                ridge_hexes = built.ridge_hexes,
                rules = built.rules, core_delegated = false,
            })
        end
        local out = core.ricochet({
            trajectory = built.trajectory,
            distance_start = spec.distance_start,
            ranges = spec.ranges,
            has_ammo = spec.has_ammo,
            guns = spec.guns,
            recompute = M.recompute,
        })
        out.trajectory, out.stops_at = built.trajectory, built.stops_at
        out.stop_hex, out.shadow_hexes = built.stop_hex, built.shadow_hexes
        out.unknown_hexes, out.unknown_edges = built.unknown_hexes, built.unknown_edges
        out.undetermined, out.rules = built.undetermined, built.rules
        out.ridge_hexes = built.ridge_hexes
        out.core_delegated = true
        return out
    end

    return M
end

return make
