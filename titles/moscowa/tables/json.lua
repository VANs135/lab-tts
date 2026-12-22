-- 作品侧**薄 JSON 解码器**（专规数据装载用）。
--
-- 只做一件事：把 `tables/db/*.json` 这类已入库表格 JSON 的**文本**解成 Lua 值。
-- 纯 Lua 5.2 语法、只用标准库、不读文件、不碰 TTS、不认识任何作品名或格号：
-- 文件读取由调用方经 `read_file` 注入（见 titles/moscowa/tables/db.lua），
-- 因为离线游戏环境（含本仓 Lua 冒烟 VM）不保证有 io 库。
--
-- 口径：
--   * JSON 的 null 解成模块级唯一哨兵 `json.null`，与「键不存在」（nil）显式区分；
--   * 数字只接受 JSON 文法的十进制写法，整数/小数/指数都按 tonumber 还原；
--   * 字符串处理 `\" \\ \/ \b \f \n \r \t` 与 `\uXXXX`（含代理对），
--     未转义的控制字符、孤立低代理、非法 `\u` 一律报错，不静默丢字；
--   * 解析失败返回 `nil, 原因（含字符位置）`，**不返回半成品**，也不当空表。
local M = {}

M.null = setmetatable({}, {
    __tostring = function() return "json.null" end,
})

-- 数组与对象的区分：Lua 里两者都是 table，这里给数组挂一个只读标记元表，
-- 便于调用方（例如要求根必须是对象的装载器）判定，且不给数组添任何可枚举键。
local ARRAY_METATABLE = { __json_array = true }

function M.is_array(value)
    local mt = type(value) == "table" and getmetatable(value) or nil
    return type(mt) == "table" and mt.__json_array == true
end

function M.is_null(value)
    return value == M.null
end

local ESCAPES = {
    ['"'] = '"', ["\\"] = "\\", ["/"] = "/",
    b = "\b", f = "\f", n = "\n", r = "\r", t = "\t",
}

local function utf8_char(code)
    if code < 128 then return string.char(code) end
    if code < 2048 then
        return string.char(192 + math.floor(code / 64), 128 + code % 64)
    end
    if code < 65536 then
        return string.char(224 + math.floor(code / 4096),
            128 + math.floor(code / 64) % 64, 128 + code % 64)
    end
    return string.char(240 + math.floor(code / 262144),
        128 + math.floor(code / 4096) % 64,
        128 + math.floor(code / 64) % 64, 128 + code % 64)
end

local function state(text)
    return { text = text, pos = 1, len = #text }
end

local function peek(st)
    return string.sub(st.text, st.pos, st.pos)
end

local function fail(st, message)
    return nil, message .. "（字符位置 " .. tostring(st.pos) .. "）"
end

local function skip_space(st)
    while st.pos <= st.len do
        local c = peek(st)
        if c == " " or c == "\t" or c == "\n" or c == "\r" then
            st.pos = st.pos + 1
        else
            return
        end
    end
end

local parse_value

local function parse_literal(st, word, value)
    if string.sub(st.text, st.pos, st.pos + #word - 1) ~= word then
        return fail(st, "无法识别的字面量")
    end
    st.pos = st.pos + #word
    return value
end

local function parse_string(st)
    st.pos = st.pos + 1
    local out, chunk_start = {}, st.pos
    while true do
        if st.pos > st.len then return fail(st, "字符串未闭合") end
        local c = peek(st)
        if c == '"' then
            out[#out + 1] = string.sub(st.text, chunk_start, st.pos - 1)
            st.pos = st.pos + 1
            return table.concat(out)
        end
        if c == "\\" then
            out[#out + 1] = string.sub(st.text, chunk_start, st.pos - 1)
            st.pos = st.pos + 1
            local escape = peek(st)
            if ESCAPES[escape] then
                out[#out + 1] = ESCAPES[escape]
                st.pos = st.pos + 1
            elseif escape == "u" then
                local hex = string.sub(st.text, st.pos + 1, st.pos + 4)
                if #hex < 4 or not string.match(hex, "^%x%x%x%x$") then
                    return fail(st, "\\u 转义不是四位十六进制")
                end
                local code = tonumber(hex, 16)
                st.pos = st.pos + 5
                if code >= 55296 and code <= 56319 then
                    -- 高位代理：必须紧跟一个低位代理的 \u 转义。
                    if string.sub(st.text, st.pos, st.pos + 1) ~= "\\u" then
                        return fail(st, "高位代理后缺少低位代理")
                    end
                    local low_hex = string.sub(st.text, st.pos + 2, st.pos + 5)
                    if #low_hex < 4 or not string.match(low_hex, "^%x%x%x%x$") then
                        return fail(st, "低位代理不是四位十六进制")
                    end
                    local low = tonumber(low_hex, 16)
                    if low < 56320 or low > 57343 then
                        return fail(st, "低位代理取值越界")
                    end
                    st.pos = st.pos + 6
                    code = 65536 + (code - 55296) * 1024 + (low - 56320)
                elseif code >= 56320 and code <= 57343 then
                    return fail(st, "出现孤立低位代理")
                end
                out[#out + 1] = utf8_char(code)
            else
                return fail(st, "未知转义 \\" .. tostring(escape))
            end
            chunk_start = st.pos
        elseif string.byte(c) < 32 then
            return fail(st, "字符串含未转义的控制字符")
        else
            st.pos = st.pos + 1
        end
    end
end

local function parse_number(st)
    local s, i = st.text, st.pos
    local start = i
    if string.sub(s, i, i) == "-" then i = i + 1 end
    local digits = 0
    while i <= st.len and string.match(string.sub(s, i, i), "%d") do
        i, digits = i + 1, digits + 1
    end
    if digits == 0 then return fail(st, "数字缺少整数部分") end
    -- JSON 文法不允许前导零（"01"、"-012" 都是非法写法）。
    local first_digit = (string.sub(s, start, start) == "-") and start + 1 or start
    if digits > 1 and string.sub(s, first_digit, first_digit) == "0" then
        return fail(st, "数字不得有前导零")
    end
    if string.sub(s, i, i) == "." then
        i = i + 1
        local fraction = 0
        while i <= st.len and string.match(string.sub(s, i, i), "%d") do
            i, fraction = i + 1, fraction + 1
        end
        if fraction == 0 then return fail(st, "小数缺少小数位") end
    end
    local exponent = string.sub(s, i, i)
    if exponent == "e" or exponent == "E" then
        i = i + 1
        local sign = string.sub(s, i, i)
        if sign == "+" or sign == "-" then i = i + 1 end
        local exponent_digits = 0
        while i <= st.len and string.match(string.sub(s, i, i), "%d") do
            i, exponent_digits = i + 1, exponent_digits + 1
        end
        if exponent_digits == 0 then return fail(st, "指数缺少数字") end
    end
    local raw = string.sub(s, start, i - 1)
    st.pos = i
    return tonumber(raw)
end

function parse_value(st)
    skip_space(st)
    if st.pos > st.len then return fail(st, "内容为空") end
    local c = peek(st)
    if c == "{" then
        st.pos = st.pos + 1
        local out = {}
        skip_space(st)
        if peek(st) == "}" then
            st.pos = st.pos + 1
            return out
        end
        while true do
            skip_space(st)
            if peek(st) ~= '"' then return fail(st, "对象键必须是字符串") end
            local key, key_error = parse_string(st)
            if key == nil then return nil, key_error end
            skip_space(st)
            if peek(st) ~= ":" then return fail(st, "对象键后缺少冒号") end
            st.pos = st.pos + 1
            local value, value_error = parse_value(st)
            if value == nil and value_error ~= nil then return nil, value_error end
            out[key] = value
            skip_space(st)
            local next_char = peek(st)
            if next_char == "," then
                st.pos = st.pos + 1
            elseif next_char == "}" then
                st.pos = st.pos + 1
                return out
            else
                return fail(st, "对象成员后缺少逗号或右花括号")
            end
        end
    elseif c == "[" then
        st.pos = st.pos + 1
        local out = setmetatable({}, ARRAY_METATABLE)
        skip_space(st)
        if peek(st) == "]" then
            st.pos = st.pos + 1
            return out
        end
        while true do
            local value, value_error = parse_value(st)
            if value == nil and value_error ~= nil then return nil, value_error end
            out[#out + 1] = value
            skip_space(st)
            local next_char = peek(st)
            if next_char == "," then
                st.pos = st.pos + 1
            elseif next_char == "]" then
                st.pos = st.pos + 1
                return out
            else
                return fail(st, "数组元素后缺少逗号或右方括号")
            end
        end
    elseif c == '"' then
        return parse_string(st)
    elseif c == "t" then
        return parse_literal(st, "true", true)
    elseif c == "f" then
        return parse_literal(st, "false", false)
    elseif c == "n" then
        return parse_literal(st, "null", M.null)
    elseif c == "-" or string.match(c, "%d") then
        return parse_number(st)
    end
    return fail(st, "无法识别的值起始字符 " .. tostring(c))
end

-- decode(text) -> 值 | nil, 原因
function M.decode(text)
    if type(text) ~= "string" then
        return nil, "json_text_must_be_a_string"
    end
    local st = state(text)
    local value, err = parse_value(st)
    if value == nil and err ~= nil then return nil, err end
    skip_space(st)
    if st.pos <= st.len then
        return fail(st, "JSON 结束后仍有多余内容")
    end
    return value
end

return M
