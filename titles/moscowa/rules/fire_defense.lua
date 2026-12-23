-- 《莫斯科瓦》专规 4.29／4.46／6.19：把本作**地形／朝向／兵种**映射成通规
-- `core/an_xxx/rules/shooting.lua` 的 `M.fireDefense` 调用方键。
--
-- 通规 15.2 只查表：行键 = `兵种…|阵型`（＋调用方可选的行键第三段 `row_suffix`），格键 =
-- `地形|朝向`。本模块做两件作品侧的事：
--   1. 把已入库的 `tables/db/moscowa.fire_defense.json`（经 titles/moscowa/tables/db.lua 装入）
--      转成通规 `lookup = { id, version, rows = { [row_key] = { cells = { [地形|朝向] = { defense } } } } }`
--      ——表卡的列名/行标签是中文，键一律换成调用方（通规）词表；
--   2. 按条号改写调用输入：工事正面／非正面、斜坡格取「其他地形」、大多面堡斜杠二选一、
--      自另一大多面堡格射击、骑兵散兵（6.19，30 年规则可选项）。
--
-- 通规只见到 `personnel/formation/terrain/facing/row_suffix` 与表值，见不到作品名、格号、
-- 条号或中文标签；作品语义只在本文件与 titles/moscowa/tables/ 的数据里。
--
-- 未知不等于零（T21）：列名没有对应地形代码、行标签没有对应键、单元格取值解析不出、
-- 地形代码未映射、斜坡格缺「其他地形」、缺朝向 → 一律显式报缺，绝不当 0；
-- 缺映射的列/行/格**逐项列在 lookup.unmapped 里**，供回核与补录。
--
-- 口径（写入 spec.md，待回核）：
--   * 4.29 正文「遭到侧面格或后方格射击时火力防御值等同平地上的纵队」取作默认
--     （平地列 + 纵队阵型）；表卡脚注 3（E4.2.9）的「使用该格原本地形」作为
--     `alternate_terrain` 一并报出，调用方可显式选用。
--   * 大多面堡斜杠值只在**正面**用左、其余（侧面／后方／正面+侧面同时）用右（脚注 4）；
--     后方未在条文中单列，暂按右值处理。
--   * 表卡的「混乱／大混乱PGD／炮兵牵引与架设／炮兵伴随步兵」是**状态行**，不是阵型行：
--     本作以 `carrier_formation`（general）作阵型载体 + `row_suffix`（disorder／pgd／
--     limbered／deployed／accompanying_infantry）寻址。通规 `fireDefense` 目前没有
--     `state`／`artillery_state` 形参，这是本段的替代口径；若将来通规加入状态语义，可直接平移。
--
-- 构造式注入（与 core 各模块同风格）：
--   local fireDefense = dofile("titles/moscowa/rules/fire_defense.lua")({
--       db = <titles/moscowa/tables/db.lua>,
--       terrain = <titles/moscowa/tables/terrain.lua 地形语义数据>,
--       keys = <titles/moscowa/tables/fire_defense_keys.lua 键映射数据>,
--       fire_defense = <core shooting.fireDefense 函数>,
--       optional = { cavalry_skirmish = <布尔> },   -- 可缺省＝关闭（通规可选项默认关闭）
--   })

local function make(deps)
    assert(type(deps) == "table", "injected deps required")
    assert(type(deps.db) == "table" and type(deps.db.load) == "function"
        and type(deps.db.rows) == "function" and type(deps.db.parse_integer) == "function"
        and type(deps.db.alternates) == "function",
        "table loader (titles/moscowa/tables/db.lua) must be injected")
    assert(type(deps.terrain) == "table" and type(deps.terrain.hexes) == "table"
        and type(deps.terrain.columns) == "table",
        "title terrain data must be injected")
    assert(type(deps.keys) == "table" and type(deps.keys.personnel) == "table"
        and type(deps.keys.formation) == "table" and type(deps.keys.suffix) == "table",
        "title key map must be injected")
    assert(type(deps.fire_defense) == "function",
        "core shooting.fireDefense function must be injected")

    local db, terrainData, keyData, coreFireDefense = deps.db, deps.terrain, deps.keys, deps.fire_defense
    local optionalDefault = deps.optional or {}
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

    -- 地形代码 ↔ 表卡列名的双向索引（由地形语义数据推出，不重复登记）。
    local codes_by_column = {}
    for code, entry in pairs(terrainData.hexes) do
        local column = entry.fire_defense_column
        if nonEmpty(column) then
            codes_by_column[column] = codes_by_column[column] or {}
            codes_by_column[column][#codes_by_column[column] + 1] = code
        end
    end
    for _, codes in pairs(codes_by_column) do
        table.sort(codes)
    end

    local function column_for_code(code)
        if not nonEmpty(code) then return nil, "terrain_code_missing" end
        local entry = terrainData.hexes[code]
        if type(entry) ~= "table" then return nil, "terrain_code_unmapped" end
        if not nonEmpty(entry.fire_defense_column) then
            return nil, "terrain_column_undetermined"
        end
        return entry.fire_defense_column, nil
    end

    local function code_for_column(column)
        local codes = codes_by_column[column]
        if type(codes) ~= "table" or #codes == 0 then return nil end
        return codes[1]
    end

    -- 表卡一行 → 通规行键（中文标签换成调用方键）
    local function row_key_of(group, formation)
        local kind = keyData.personnel[group]
        if not nonEmpty(kind) then
            return nil, "unmapped_group_label", { label = group }
        end
        local core_formation = keyData.formation[formation]
        if nonEmpty(core_formation) then
            return kind .. "|" .. core_formation, nil
        end
        local suffix = keyData.suffix[formation]
        if nonEmpty(suffix) then
            -- 状态行／装备状态行／混编行：以 carrier_formation 作阵型载体 + row_suffix 寻址。
            local kinds_list = keyData.mixed_kinds_for_suffix and keyData.mixed_kinds_for_suffix[suffix]
            if kinds_list ~= nil then
                -- 混编行的兵种段按通规规范顺序登记；分组标签必须确实是混编兵种之一。
                local is_mixed_kind = false
                for _, one in ipairs(kinds_list) do
                    if one == kind then is_mixed_kind = true end
                end
                if not is_mixed_kind then
                    return nil, "mixed_row_group_label_not_a_mixed_kind", { label = group }
                end
                return table.concat(kinds_list, "+") .. "|" .. keyData.carrier_formation
                    .. "|" .. suffix, nil
            end
            return kind .. "|" .. keyData.carrier_formation .. "|" .. suffix, nil
        end
        return nil, "unmapped_formation_label", { label = formation }
    end

    -- 表卡单元格取值 → 逐朝向的防御值（斜杠二选一：正面用左，其余用右）。
    local function cells_of_value(row_key, column, raw, unmapped, cells)
        local codes = codes_by_column[column]
        if type(codes) ~= "table" or #codes == 0 then
            unmapped[#unmapped + 1] = {
                row_key = row_key, column = column, raw = raw,
                reason = "column_not_mapped_to_a_terrain_code",
            }
            return
        end
        local alternates = db.alternates({ raw = raw })
        if alternates.status == "ok" then
            for _, code in ipairs(codes) do
                for facing, side in pairs(keyData.facing_alternates) do
                    local value = (side == "left") and alternates.left or alternates.right
                    cells[code .. "|" .. facing] = { defense = value, raw = raw, column = column }
                end
            end
            return
        end
        local parsed = db.parse_integer({ raw = raw })
        if parsed.status ~= "ok" then
            unmapped[#unmapped + 1] = {
                row_key = row_key, column = column, raw = raw,
                reason = "cell_value_" .. tostring(parsed.reason),
            }
            return
        end
        for _, code in ipairs(codes) do
            for facing in pairs(keyData.facing_alternates) do
                cells[code .. "|" .. facing] = { defense = parsed.value, raw = raw, column = column }
            end
        end
    end

    -- 1) 表 JSON → 通规 lookup。
    -- spec = { table = <已解好的表> } | { data = <db.load 的结果> } | { text = … } | { id = … }
    function M.lookup(spec)
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table") end
        local data = spec.table
        if data == nil and type(spec.data) == "table" and spec.data.status == "ok" then
            data = spec.data.data
        end
        if data == nil then
            local loaded = db.load(spec)
            if loaded.status ~= "ok" then return loaded end
            data = loaded.data
        end
        if type(data) ~= "table" or type(data.rows) ~= "table" then
            return result("missing", "table_rows_missing", { id = data and data.id })
        end
        local rows, unmapped, cells_count = {}, {}, 0
        for index = 1, #data.rows do
            local row = data.rows[index]
            if type(row) ~= "table" then
                return result("invalid", "table_row_must_be_a_table", { index = index })
            end
            local row_key, row_reason, detail = row_key_of(row.group, row.formation)
            if row_key == nil then
                unmapped[#unmapped + 1] = {
                    index = index, group = row.group, formation = row.formation,
                    reason = row_reason, label = detail and detail.label,
                }
            else
                local cells = {}
                for column, raw in pairs(row.cells or {}) do
                    cells_of_value(row_key, column, raw, unmapped, cells)
                end
                if next(cells) == nil then
                    unmapped[#unmapped + 1] = {
                        index = index, row_key = row_key, group = row.group,
                        formation = row.formation, reason = "row_has_no_mapped_cells",
                    }
                else
                    rows[row_key] = {
                        cells = cells,
                        source = {
                            group = row.group, formation = row.formation, index = index,
                            note = row.note,
                        },
                    }
                    cells_count = cells_count + 1
                end
            end
        end
        if next(rows) == nil then
            return result("missing", "no_rows_mapped", { id = data.id }, {
                unmapped = unmapped, rows = rows,
            })
        end
        return result("ok", nil, { id = data.id, columns = data.columns }, {
            id = data.id, version = data.status, kind = data.kind,
            columns = data.columns, rows = rows, unmapped = unmapped,
            mapped_rows = cells_count, footnotes = data.footnotes,
            source = data.source, rules = keyData.provenance,
        })
    end

    -- 2) 把调用输入映射成通规键（不改表、不猜值）。
    -- spec = { hex = { terrain = , slope = , other_terrain = , sub = } | terrain = <字符串>,
    --          personnel = { "infantry" … }, formation = "line"|…, facing = "front"|"flank"|"rear",
    --          state = "good"|"disorder"|"pgd", artillery_state = "limbered"|"deployed",
    --          from_hex_terrain = <射击方所在格地形代码>, optional = { cavalry_skirmish = true } }
    function M.keys(spec)
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table") end
        local notes, rules = {}, {}

        local personnel = spec.personnel
        if type(personnel) ~= "table" or #personnel == 0 then
            return result("missing", "personnel_missing")
        end
        for _, kind in ipairs(personnel) do
            if not nonEmpty(keyData.group_of_kind[kind]) then
                return result("missing", "no_row_for_personnel_" .. tostring(kind),
                    { personnel = personnel })
            end
        end

        if not nonEmpty(spec.facing) then
            -- 表卡按地形列 + 朝向分格；朝向未知无法选格，报缺（T21）。
            return result("missing", "facing_missing")
        end

        -- 地形代码：斜坡格（4.46）用该格「其他地形」。
        local code = spec.terrain
        local hex = spec.hex
        if type(hex) == "table" then
            if hex.slope == true then
                if nonEmpty(hex.other_terrain) then
                    code = hex.other_terrain
                    notes[#notes + 1] = "slope_hex_uses_other_terrain"
                    rules[#rules + 1] = "4.46"
                else
                    return result("missing", "slope_hex_other_terrain_missing", { hex = hex })
                end
            elseif nonEmpty(hex.terrain) then
                code = hex.terrain
            end
        end
        if not nonEmpty(code) then return result("missing", "terrain_missing") end
        local column, column_reason = column_for_code(code)
        if column == nil then
            return result("missing", column_reason, { terrain = code })
        end

        local kind = nil
        local is_mixed = false
        if #personnel == 1 then
            kind = personnel[1]
        else
            local seen_infantry, seen_artillery = false, false
            for _, one in ipairs(personnel) do
                if one == "infantry" then seen_infantry = true end
                if one == "artillery" then seen_artillery = true end
            end
            if seen_infantry and seen_artillery and #personnel == 2 then
                is_mixed = true
            else
                return result("missing", "personnel_combination_not_in_table", { personnel = personnel })
            end
        end

        local formation, row_suffix
        local ignored = {}
        if nonEmpty(spec.state) then
            local suffix = keyData.state_suffix[spec.state]
            if not nonEmpty(suffix) then
                return result("invalid", "unknown_state", { state = spec.state })
            end
            formation, row_suffix = keyData.carrier_formation, suffix
            notes[#notes + 1] = "state_row_addressed_via_row_suffix"
            if nonEmpty(spec.formation) then ignored[#ignored + 1] = "formation" end
        elseif nonEmpty(spec.artillery_state) then
            local suffix = keyData.artillery_state_suffix[spec.artillery_state]
            if not nonEmpty(suffix) then
                return result("invalid", "unknown_artillery_state", { artillery_state = spec.artillery_state })
            end
            if not (kind == "artillery" or is_mixed) then
                return result("invalid", "artillery_state_requires_artillery_personnel",
                    { personnel = personnel })
            end
            formation, row_suffix = keyData.carrier_formation, suffix
            notes[#notes + 1] = "artillery_state_row_addressed_via_row_suffix"
            if nonEmpty(spec.formation) then ignored[#ignored + 1] = "formation" end
        elseif is_mixed then
            -- 15.7.1 第 4 项／脚注 7：步炮同格用「炮兵伴随步兵」行。
            formation, row_suffix = keyData.carrier_formation, keyData.mixed_personnel_suffix.suffix
            notes[#notes + 1] = "mixed_infantry_artillery_row"
            rules[#rules + 1] = keyData.mixed_personnel_suffix.rules
            if nonEmpty(spec.formation) then ignored[#ignored + 1] = "formation" end
        else
            if not nonEmpty(spec.formation) then return result("missing", "formation_missing") end
            formation = spec.formation
            -- 6.19：骑兵散兵状态行只在 30 年规则（可选项）下生效。
            if formation == "skirmish" and kind == "cavalry" then
                local enabled = optionalDefault.cavalry_skirmish
                if type(spec.optional) == "table" and spec.optional.cavalry_skirmish ~= nil then
                    enabled = spec.optional.cavalry_skirmish == true
                end
                if enabled ~= true then
                    return result("none", "optional_rule_not_enabled", { required = keyData.optional.cavalry_skirmish },
                        { rules = { keyData.optional.cavalry_skirmish } })
                end
                rules[#rules + 1] = keyData.optional.cavalry_skirmish
            end
        end

        local mapped = {
            personnel = personnel, formation = formation, terrain = code,
            facing = spec.facing, row_suffix = row_suffix,
        }

        -- 4.29 工事：正面用土垒列；非正面取平地列 + 纵队阵型（脚注 3 的口径另行报出）。
        if column == terrainData.columns.earthwork then
            if spec.facing == "front" then
                notes[#notes + 1] = "earthwork_front_column"
                rules[#rules + 1] = terrainData.earthwork.rules
            else
                local alternate_code = code
                code = code_for_column(terrainData.earthwork.non_front_column)
                if code == nil then
                    return result("missing", "earthwork_non_front_column_unmapped")
                end
                mapped.terrain = code
                mapped.formation = terrainData.earthwork.non_front_formation
                notes[#notes + 1] = "earthwork_non_front_as_open_column"
                rules[#rules + 1] = terrainData.earthwork.non_front_column_rules
                mapped.alternate_terrain = alternate_code
                mapped.alternate_rules = terrainData.earthwork.non_front_alternate_rules
            end
        end

        -- E4.1.6：自另一个大多面堡格射击 → 平地上的纵队防御值。
        if column == terrainData.columns.great_redoubt then
            if nonEmpty(spec.from_hex_terrain) and spec.from_hex_terrain == "Great Redoubt" then
                local open_code = code_for_column(terrainData.redoubt_shot.from_redoubt_column)
                if open_code == nil then
                    return result("missing", "redoubt_from_redoubt_column_unmapped")
                end
                mapped.terrain = open_code
                mapped.formation = terrainData.redoubt_shot.from_redoubt_formation
                notes[#notes + 1] = "shot_from_another_great_redoubt"
                rules[#rules + 1] = terrainData.redoubt_shot.from_redoubt_rules
            else
                notes[#notes + 1] = "great_redoubt_alternate_by_facing"
                rules[#rules + 1] = terrainData.redoubt_shot.rules
            end
        end

        return result("ok", nil, { mapped = mapped, ignored = ignored }, {
            personnel = mapped.personnel, formation = mapped.formation,
            terrain = mapped.terrain, facing = mapped.facing, row_suffix = mapped.row_suffix,
            column = column, row_key = table.concat(mapped.personnel, "+") .. "|" .. mapped.formation
                .. (mapped.row_suffix and ("|" .. mapped.row_suffix) or ""),
            ignored_inputs = ignored, notes = notes, rules = rules,
            alternate_terrain = mapped.alternate_terrain,
            alternate_rules = mapped.alternate_rules,
            core_spec = {
                personnel = mapped.personnel, formation = mapped.formation,
                terrain = mapped.terrain, facing = mapped.facing, row_suffix = mapped.row_suffix,
            },
        })
    end

    -- 3) 端到端：映射键 → 交通规 shooting.fireDefense。
    -- spec = M.keys 的输入 + { lookup = <已建好的 lookup> } 或 { table|data|text|id = … }
    function M.defense(spec)
        if type(spec) ~= "table" then return result("invalid", "spec_must_be_a_table") end
        local lookup = spec.lookup
        if lookup == nil then
            local built = M.lookup(spec)
            if built.status ~= "ok" then return built end
            lookup = built
        end
        local keys = M.keys(spec)
        if keys.status ~= "ok" then
            return result(keys.status, keys.reason, keys.trace, {
                mapped = nil, keys = keys, rules = keys.rules,
            })
        end
        local out = coreFireDefense(lookup, keys.core_spec)
        out.mapped = {
            personnel = keys.personnel, formation = keys.formation, terrain = keys.terrain,
            facing = keys.facing, row_suffix = keys.row_suffix,
        }
        out.rules = keys.rules
        out.notes = keys.notes
        out.alternate_terrain = keys.alternate_terrain
        if out.status == "ok" then out.defense = out.defense end
        return out
    end

    return M
end

return make
