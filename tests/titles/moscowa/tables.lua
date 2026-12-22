-- 作品侧薄加载器（titles/moscowa/tables/json.lua、tables/db.lua）的用例。
-- 数据全部自造：JSON 文本是本地合成串，`id` 用 synth.* 前缀，不含真实表卡内容。
-- 重点：解析得出与解析不出**分开报**；缺文件／缺读取回调／非法 JSON／空白取值一律报缺，
-- 绝不默认 0（T21）。
local json = dofile("titles/moscowa/tables/json.lua")
local db = dofile("titles/moscowa/tables/db.lua")

local function eq(got, want, msg)
    assert(got == want, (msg or "断言") .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function yes(value, msg) assert(value, msg) end

-- ① JSON 解码：对象／数组／字面量／数字／转义（含 \uXXXX 与代理对）
local SAMPLE = [==[
{
  "id": "synth.table",
  "kind": "matrix",
  "status": "synthetic",
  "columns": ["平地", "土垒"],
  "flags": [true, false, null],
  "numbers": [0, -3, 12, 1.5, 2e2],
  "escapes": "tab\tnewline\nquote\"back\\slash\u00e9\ud83d\ude00",
  "empty_object": {},
  "empty_array": [],
  "rows": [
    { "group": "步兵", "dice": "1-2", "cells": { "平地": 6 } },
    { "group": "骑兵", "dice": "6^5", "cells": { "平地": "16/12" } },
    { "group": "炮兵", "dice": "六", "cells": { "土垒": "—" } }
  ]
}
]==]

local sample = json.decode(SAMPLE)
yes(sample ~= nil, "合成 JSON 必须解得出来")
eq(sample.id, "synth.table")
eq(sample.kind, "matrix")
eq(sample.columns[1], "平地")
eq(sample.columns[2], "土垒")
eq(#sample.columns, 2)
eq(sample.flags[1], true)
eq(sample.flags[2], false)
eq(sample.flags[3], json.null, "null 用哨兵表示，不折成 nil（nil 会与缺失混淆）")
eq(sample.empty_object and next(sample.empty_object), nil)
eq(#sample.empty_array, 0)
eq(sample.numbers[1], 0)
eq(sample.numbers[2], -3)
eq(sample.numbers[3], 12)
eq(sample.numbers[4], 1.5)
eq(sample.numbers[5], 200)
local escapes = sample.escapes
eq(string.find(escapes, "\t", 1, true) ~= nil, true, "制表转义")
eq(string.find(escapes, "\n", 1, true) ~= nil, true, "换行转义")
eq(string.find(escapes, '"', 1, true) ~= nil, true, "引号转义")
eq(string.find(escapes, "\\", 1, true) ~= nil, true, "反斜杠转义")
eq(#escapes - #('tab\tnewline\nquote"back\\slash'), 6, "\\u00e9 两字节 + 代理对四字节")
eq(sample.rows[2].cells["平地"], "16/12", "斜杠二选一按原串带出，由调用方决定怎么解析")
eq(sample.rows[3].cells["土垒"], "—", "横杠原样带出")

-- 解码失败必须报出（带位置），不得返回半个值
local bad = {
    { text = "{", name = "截断的对象" },
    { text = '{"a":1,}', name = "尾逗号" },
    { text = '{"a":tru}', name = "半个字面量" },
    { text = '{"a" 1}', name = "缺冒号" },
    { text = '[1,2]x', name = "尾随内容" },
    { text = '"unterminated', name = "未闭合字符串" },
    { text = "[01]", name = "数字前导零" },
    { text = "[1.]", name = "小数点后无数字" },
    { text = '["a\nb"]', name = "字符串内裸控制符" },
    { text = "", name = "空文本" },
    { text = '{"a":1}extra', name = "对象后尾随" },
}
for _, case in ipairs(bad) do
    local value, reason = json.decode(case.text)
    eq(value, nil, case.name .. "：必须解不出")
    eq(type(reason), "string", case.name .. "：必须给出原因")
    yes(#reason > 0, case.name .. "：原因不得为空")
end
eq(json.decode("null"), json.null, "根为 null 时给哨兵")
eq(json.decode("[null]")[1], json.null)

-- ② 路径与读取：文本／回调／缺回调一律如实报出
eq(db.path_of("moscowa.fire_defense"), "tables/db/moscowa.fire_defense.json")
eq(db.path_of(""), nil)
eq(db.read({ text = "{}" }).source, "text")

local seen_path
local from_reader = db.read({
    id = "synth.rows",
    read_file = function(path) seen_path = path; return '{"id":"synth.rows"}' end,
})
eq(from_reader.status, "ok")
eq(seen_path, "tables/db/synth.rows.json", "路径由 id 推出并交给读取回调")
eq(from_reader.path, "tables/db/synth.rows.json")

local reader_fail = db.read({
    id = "synth.rows",
    read_file = function() return nil, "file_not_readable", "文件不存在" end,
})
eq(reader_fail.status, "missing")
eq(reader_fail.reason, "file_not_readable")
eq(reader_fail.trace.detail, "文件不存在", "原因细节原样带出")

local no_reader = db.read({ id = "no_such_table_zzz" })
eq(no_reader.status, "missing", "缺表必须报缺")
yes(no_reader.reason == "no_file_reader" or no_reader.reason == "file_not_readable",
    "缺表原因只能是「没有读取能力」或「读不到」，实际 " .. tostring(no_reader.reason))
eq(db.read({}).status, "missing")
eq(db.read({}).reason, "table_source_missing")
eq(db.read("x").status, "invalid")

-- ③ 装载：文本／已解表／非法 JSON／无 rows 的表
local loaded = db.load({ text = SAMPLE })
eq(loaded.status, "ok")
eq(loaded.has_rows, true)
eq(loaded.rows_count, 3)
eq(loaded.id, "synth.table")

local worse = db.load({ text = "{bad" })
eq(worse.status, "invalid", "非法 JSON 必须报错")
eq(worse.reason, "json_parse_error")
eq(type(worse.detail), "string", "并带出解码原因")

local root_array = db.load({ text = "[1,2]" })
eq(root_array.status, "invalid", "根不是对象时也要报出")
eq(root_array.reason, "json_root_must_be_an_object")

local no_rows = db.load({ text = '{"id":"synth.index"}' })
eq(no_rows.status, "ok")
eq(no_rows.has_rows, false, "无 rows 的表可以载入，但如实标出没有行")
eq(db.load({ table = 5 }).reason, "table_source_must_be_a_table")

local described = db.describe({ text = SAMPLE })
eq(described.status, "ok")
eq(described.id, "synth.table")
eq(described.table_status, "synthetic")
eq(described.rows_count, 3)
eq(described.columns[1], "平地")

-- ④ 脚注与取值解析
local stripped, footnote = db.strip_footnote("6^5")
eq(stripped, "6")
eq(footnote, 5)
eq(db.strip_footnote(" 12 "), "12")
eq(db.strip_footnote(12), 12)

local ranges = {
    { raw = "1-2", lower = 1, upper = 2, shape = "range" },
    { raw = "9", lower = 9, upper = 9, shape = "single" },
    { raw = 65, lower = 65, upper = 65, shape = "single" },
    { raw = "12^3", lower = 12, upper = 12, shape = "single" },
}
for _, case in ipairs(ranges) do
    local parsed = db.parse_range({ raw = case.raw })
    eq(parsed.status, "ok", "区间 " .. tostring(case.raw) .. " 应可解析")
    eq(parsed.lower, case.lower)
    eq(parsed.upper, case.upper)
    eq(parsed.shape, case.shape)
end

local open = db.parse_range({ raw = "6-射程" })
eq(open.status, "ok", "上界是文字：下界照解，上界开区间")
eq(open.lower, 6)
eq(open.upper, nil)
eq(open.upper_unbounded, true)
eq(open.upper_label, "射程", "上界原文带出，由调用方补上限，不猜")

local range_bad = {
    { raw = "—", status = "missing", reason = "range_missing" },
    { raw = "", status = "missing", reason = "range_missing" },
    { raw = nil, status = "missing", reason = "range_missing" },
    { raw = "abc", status = "missing", reason = "range_unparsable" },
    { raw = "5-3", status = "invalid", reason = "range_bounds_descend" },
    { raw = -1, status = "invalid", reason = "range_must_be_a_non_negative_integer" },
}
for _, case in ipairs(range_bad) do
    local parsed = db.parse_range({ raw = case.raw })
    eq(parsed.status, case.status, "区间 " .. tostring(case.raw))
    eq(parsed.reason, case.reason, "区间 " .. tostring(case.raw))
end

local values = {
    { raw = "12", value = 12 },
    { raw = 12, value = 12 },
    { raw = "6^5", value = 6, footnote = 5 },
}
for _, case in ipairs(values) do
    local parsed = db.parse_integer({ raw = case.raw })
    eq(parsed.status, "ok", "取值 " .. tostring(case.raw))
    eq(parsed.value, case.value)
    if case.footnote then eq(parsed.footnote, case.footnote, "脚注号带出") end
end
local value_bad = {
    { raw = "—", status = "missing", reason = "value_missing" },
    { raw = nil, status = "missing", reason = "value_missing" },
    { raw = "16/12", status = "invalid", reason = "value_has_alternates" },
    { raw = "x", status = "invalid", reason = "value_not_an_integer" },
    { raw = "1.5", status = "invalid", reason = "value_not_an_integer" },
    { raw = true, status = "invalid", reason = "value_not_an_integer" },
}
for _, case in ipairs(value_bad) do
    local parsed = db.parse_integer({ raw = case.raw })
    eq(parsed.status, case.status, "取值 " .. tostring(case.raw))
    eq(parsed.reason, case.reason, "取值 " .. tostring(case.raw))
end

local alternate = db.alternates({ raw = "16/12" })
eq(alternate.status, "ok")
eq(alternate.left, 16)
eq(alternate.right, 12)
eq(db.alternates({ raw = "12" }).reason, "value_has_no_alternates")
eq(db.alternates({ raw = 12 }).reason, "value_has_no_alternates")
eq(db.alternates({ raw = "x/12" }).reason, "alternate_left_value_not_an_integer")
eq(db.alternates({ raw = "12/x" }).reason, "alternate_right_value_not_an_integer")

-- ⑤ 行式表选行：解析不出的行**单独列出**且不参与命中
local data = db.load({ text = SAMPLE }).data
local rows = db.rows({ table = data, range_field = "dice" })
eq(rows.status, "ok")
eq(#rows.rows, 2, "1-2 与 6^5 可解析")
eq(rows.rows[2].raw_range, "6^5")
eq(rows.rows[2].upper, 6, "脚注剥离后再解区间")
eq(#rows.unparsable, 1, "「六」解析不出，单独列出")
eq(rows.unparsable[1].reason, "range_unparsable")
eq(rows.unparsable[1].raw_range, "六")
eq(rows.filtered, 0)

local open_row = db.rows({ table = data, match = { group = "炮兵" }, range_field = "dice" })
eq(open_row.status, "missing", "只剩解析不出的行 → 没有可命中的行")
eq(open_row.reason, "no_rows_match")
eq(#open_row.unparsable, 1, "仍如实报出解析不出的行")
eq(open_row.filtered, 2)

local filtered = db.rows({ table = data, match = { group = "步兵" } })
eq(filtered.status, "ok")
eq(#filtered.rows, 1)
eq(filtered.filtered, 2)

local by_key = db.rows({ table = { id = "synth.tw", rows = {
    { table = "A", dice = "1" }, { table = "B", dice = "2" },
} }, table_key = "A", range_field = "dice" })
eq(by_key.status, "ok")
eq(#by_key.rows, 1)
eq(by_key.rows[1].row.table, "A")

eq(db.rows({ table = { id = "synth.none" } }).reason, "table_rows_missing")
eq(db.rows({}).status, "missing", "没给表源 → 报缺（不是空表）")

print("OK: moscowa tables -- 薄加载器 JSON 解码、缺表/非法 JSON/空白取值一律报缺不当零、"
    .. "区间与斜杠二选一分列、脚注标记、行选择把解析不出的行单独列出")
