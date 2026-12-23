-- 作品侧**薄加载器**：`tables/db/*.json` → 调用方键。
--
-- 职责只有三件，且都是机械动作：
--   1. 取到 JSON 文本（调用方注入 `read_file`，或直接给 `text`／已解好的 `table`）；
--   2. 解成 Lua 值（titles/moscowa/tables/json.lua），并把表头元数据（id／kind／status／
--      columns／source）原样报出，便于回溯源与校读状态；
--   3. 处理**行式表**（`rows[]` 带 `dice`／`range` 区间串，含 `"6-射程"` 这类上界开区间、
--      `"6^5"` 这类脚注标记、`"16/12"` 这类斜杠二选一）与**单元格取值**，把
--      「解析得出」与「解析不出」分开报，**解析不出的一律报缺，绝不当 0**。
--
-- 映射（中文条件串／表名 → 调用方自己的键）不在本文件里，属各专规模块（例如
-- titles/moscowa/rules/fire_defense.lua）；本文件只提供纯机械的文本/区间/取值解析，
-- 以便 `tables/db/anxxx.*` 与 `tables/db/moscowa.*` 共用同一层，不与任何作品内容绑定。
--
-- 口径（T21，与 core/an_xxx/contracts/README.md 的注入表形状一致）：
--   * 缺文本、缺读取回调、文件读不到、JSON 非法 → status = "missing" / "invalid" + reason；
--   * 区间串解析不出 → 该行进 `unparsable`（带原始串与原因），不参与命中；
--   * 空白/横杠取值 → missing / value_missing；有字但非数值 → invalid / value_not_an_integer。
local json = dofile("titles/moscowa/tables/json.lua")

local M = {}

M.json = json
M.DB_DIR = "tables/db"

local DASHES = { ["-"] = true, ["--"] = true, ["—"] = true, ["–"] = true, ["－"] = true, [""] = true }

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

local function integer(value)
    return type(value) == "number" and value == math.floor(value)
end

-- 默认读取回调：有 io 库才读得到；没有就如实报缺（不假装读到空文件）。
function M.default_read_file(path)
    if type(io) == "table" and type(io.open) == "function" then
        local handle, open_error = io.open(path, "r")
        if not handle then return nil, "file_not_readable", open_error end
        local text = handle:read("*a")
        handle:close()
        if type(text) ~= "string" then return nil, "file_not_readable" end
        return text
    end
    return nil, "no_file_reader"
end

function M.path_of(id)
    if not nonEmpty(id) then return nil end
    return M.DB_DIR .. "/" .. id .. ".json"
end

-- 取文本：spec = { text = ... } | { id = "moscowa.fire_defense", read_file = fn, path = 覆盖 }
function M.read(spec)
    if type(spec) ~= "table" then
        return result("invalid", "spec_must_be_a_table")
    end
    if nonEmpty(spec.text) then
        return result("ok", nil, { source = "text" }, { text = spec.text, source = "text" })
    end
    local path = spec.path or M.path_of(spec.id)
    if not nonEmpty(path) then
        return result("missing", "table_source_missing", { id = spec.id })
    end
    local reader = spec.read_file or M.default_read_file
    if type(reader) ~= "function" then
        return result("invalid", "read_file_must_be_a_function", { path = path })
    end
    local text, reason, detail = reader(path)
    if type(text) ~= "string" then
        return result("missing", reason or "file_not_readable", { path = path, detail = detail })
    end
    return result("ok", nil, { source = "file", path = path },
        { text = text, source = "file", path = path })
end

-- 装载：spec = { text } | { table = <已解好的表> } | { id = "moscowa.fire_defense" }（+ read_file）
function M.load(spec)
    if type(spec) ~= "table" then
        return result("invalid", "spec_must_be_a_table")
    end
    local data, source, path
    if spec.table ~= nil then
        if type(spec.table) ~= "table" then
            return result("invalid", "table_source_must_be_a_table")
        end
        data, source = spec.table, "table"
    else
        local got = M.read(spec)
        if got.status ~= "ok" then return got end
        data, source, path = nil, got.source, got.path
        local decoded, decode_error = json.decode(got.text)
        if decoded == nil then
            return result("invalid", "json_parse_error",
                { source = got.source, path = got.path }, { detail = decode_error })
        end
        if type(decoded) ~= "table" then
            return result("invalid", "json_root_must_be_an_object", { source = got.source })
        end
        if json.is_array(decoded) then
            return result("invalid", "json_root_must_be_an_object",
                { source = got.source, shape = "array" })
        end
        data = decoded
    end
    if type(data.rows) ~= "table" then
        -- 只提供解析与元数据；没有 rows 的表（如纯索引）也可以载入，但如实标出。
        return result("ok", "table_has_no_rows", { source = source, path = path }, {
            data = data, id = data.id, source = source, path = path, has_rows = false,
        })
    end
    return result("ok", nil, { source = source, path = path }, {
        data = data, id = data.id, source = source, path = path, has_rows = true,
        rows_count = #data.rows,
    })
end

-- 表头元数据（来源、校读状态、列）。缺字段照样报出 nil，不补默认值。
function M.describe(spec)
    local loaded = M.load(spec)
    if loaded.status ~= "ok" then return loaded end
    local data = loaded.data
    return result("ok", nil, { id = data.id, source = loaded.source }, {
        id = data.id, title = data.title, kind = data.kind, table_status = data.status,
        columns = data.columns, rows_count = #(data.rows or {}), source = data.source,
        edition = data.edition, notes = data.notes, footnotes = data.footnotes,
        data = data,
    })
end

-- 去掉印刷脚注标记（如 "6^5"、"14^2"）。返回清理后的串与脚注号。
local function strip_footnote(text)
    if type(text) ~= "string" then return text, nil end
    local trimmed = string.match(text, "^%s*(.-)%s*$")
    local body, footnote = string.match(trimmed, "^(.-)%^(%d+)$")
    if body then return body, tonumber(footnote) end
    return trimmed, nil
end

M.strip_footnote = strip_footnote

-- 区间串解析：spec = { raw = "1-2" | "9" | "6-射程" | 65 }
--   ok      → lower／upper（上界为 nil 时 upper_unbounded = true，upper_label 记原字）
--   missing → range_missing（空白或横杠）、range_unparsable（有字但不是区间文法）
--   invalid → range_bounds_descend（上界小于下界）
function M.parse_range(spec)
    if type(spec) ~= "table" then
        return result("invalid", "spec_must_be_a_table")
    end
    local raw = spec.raw
    if raw == nil then return result("missing", "range_missing") end
    if integer(raw) then
        if raw < 0 then return result("invalid", "range_must_be_a_non_negative_integer", nil, { raw = raw }) end
        return result("ok", nil, { raw = raw, shape = "single" }, {
            lower = raw, upper = raw, raw = raw, shape = "single",
        })
    end
    if type(raw) ~= "string" then
        return result("missing", "range_unparsable", nil, { raw = raw })
    end
    local clean = strip_footnote(raw)
    if DASHES[clean] then return result("missing", "range_missing", { raw = raw }) end
    local single = string.match(clean, "^%d+$")
    if single then
        local value = tonumber(clean)
        return result("ok", nil, { raw = raw, shape = "single" }, {
            lower = value, upper = value, raw = raw, shape = "single",
        })
    end
    local lower_raw, upper_raw = string.match(clean, "^(%d+)%-(%d+)$")
    if lower_raw then
        local lower, upper = tonumber(lower_raw), tonumber(upper_raw)
        if upper < lower then
            return result("invalid", "range_bounds_descend", { raw = raw }, { lower = lower, upper = upper })
        end
        return result("ok", nil, { raw = raw, shape = "range" }, {
            lower = lower, upper = upper, raw = raw, shape = "range",
        })
    end
    -- 上界是文字（如 "6-射程"）：下界可解析、上界**开区间**，由调用方补上限，不猜。
    local open_lower, open_label = string.match(clean, "^(%d+)%-(.-)$")
    if open_lower and open_label ~= "" then
        return result("ok", nil, { raw = raw, shape = "open_range" }, {
            lower = tonumber(open_lower), upper = nil, upper_unbounded = true,
            upper_label = open_label, raw = raw, shape = "open_range",
        })
    end
    return result("missing", "range_unparsable", nil, { raw = raw })
end

-- 单元格取值解析：spec = { raw = "12" | "6^5" | 12 | "—" }
-- 斜杠二选一请先走 M.alternates；本接口遇斜杠返回 invalid / value_has_alternates。
function M.parse_integer(spec)
    if type(spec) ~= "table" then
        return result("invalid", "spec_must_be_a_table")
    end
    local raw = spec.raw
    if raw == nil then return result("missing", "value_missing") end
    if integer(raw) then
        return result("ok", nil, { raw = raw }, { value = raw, raw = raw })
    end
    if type(raw) ~= "string" then
        return result("invalid", "value_not_an_integer", nil, { raw = raw })
    end
    local clean, footnote = strip_footnote(raw)
    if DASHES[clean] then return result("missing", "value_missing", { raw = raw }) end
    if string.find(clean, "/", 1, true) then
        return result("invalid", "value_has_alternates", { raw = raw }, { raw = raw })
    end
    local value = tonumber(clean)
    if value == nil or not integer(value) then
        return result("invalid", "value_not_an_integer", nil, { raw = raw })
    end
    return result("ok", nil, { raw = raw }, { value = value, raw = raw, footnote = footnote })
end

-- 斜杠二选一（如火力防御表的 "16/12"）：左／右两侧各自按整数解析。
function M.alternates(spec)
    if type(spec) ~= "table" then
        return result("invalid", "spec_must_be_a_table")
    end
    local raw = spec.raw
    if type(raw) ~= "string" then
        return result("missing", "value_has_no_alternates", nil, { raw = raw })
    end
    local left_raw, right_raw = string.match(raw, "^(.-)%/(.-)$")
    if not left_raw then
        return result("missing", "value_has_no_alternates", nil, { raw = raw })
    end
    local left = M.parse_integer({ raw = left_raw })
    if left.status ~= "ok" then
        return result(left.status, "alternate_left_" .. tostring(left.reason), { raw = raw })
    end
    local right = M.parse_integer({ raw = right_raw })
    if right.status ~= "ok" then
        return result(right.status, "alternate_right_" .. tostring(right.reason), { raw = raw })
    end
    return result("ok", nil, { raw = raw }, {
        left = left.value, right = right.value, raw = raw,
        left_footnote = left.footnote, right_footnote = right.footnote,
    })
end

-- 行式表选行：spec = { table = <已装入的表> | id/…, table_key = 键名筛选值,
--                      match = { 字段 = 期望值 }, range_field = "dice" }
--   ok      → rows（逐行带 row／lower／upper／upper_unbounded／raw_range），filtered 计数，
--             unparsable（区间串解析不出的行，带原因，绝不参与命中）
--   missing → table_rows_missing／no_rows_match
function M.rows(spec)
    if type(spec) ~= "table" then
        return result("invalid", "spec_must_be_a_table")
    end
    local data = spec.table
    if data == nil then
        local loaded = M.load(spec)
        if loaded.status ~= "ok" then return loaded end
        data = loaded.data
    end
    if type(data) ~= "table" or type(data.rows) ~= "table" then
        return result("missing", "table_rows_missing", { id = data and data.id })
    end
    local selected, unparsable, filtered = {}, {}, 0
    for index = 1, #data.rows do
        local row = data.rows[index]
        if type(row) ~= "table" then
            return result("invalid", "table_row_must_be_a_table", { index = index })
        end
        local keep = true
        if spec.table_key ~= nil then
            if spec.table_field ~= nil then
                keep = row[spec.table_field] == spec.table_key
            else
                keep = row.table == spec.table_key
            end
        end
        if keep and type(spec.match) == "table" then
            for field, expected in pairs(spec.match) do
                if row[field] ~= expected then keep = false end
            end
        end
        if keep then
            if spec.range_field ~= nil then
                local parsed = M.parse_range({ raw = row[spec.range_field] })
                if parsed.status == "ok" then
                    selected[#selected + 1] = {
                        row = row, index = index, raw_range = parsed.raw,
                        lower = parsed.lower, upper = parsed.upper,
                        upper_unbounded = parsed.upper_unbounded or false,
                        upper_label = parsed.upper_label, shape = parsed.shape,
                    }
                else
                    unparsable[#unparsable + 1] = {
                        row = row, index = index, reason = parsed.reason,
                        raw_range = row[spec.range_field], detail = parsed.trace,
                    }
                end
            else
                selected[#selected + 1] = { row = row, index = index }
            end
        else
            filtered = filtered + 1
        end
    end
    if #selected == 0 then
        return result("missing", "no_rows_match", { id = data.id }, {
            rows = selected, unparsable = unparsable, filtered = filtered,
        })
    end
    return result("ok", nil, { id = data.id, selected = #selected }, {
        rows = selected, unparsable = unparsable, filtered = filtered, id = data.id,
    })
end

return M
