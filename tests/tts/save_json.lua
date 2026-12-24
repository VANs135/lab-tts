-- 存档编解码回归：重写后的 LC-JSON 必须与旧存档字节兼容、并能读回旧格式。
local assembly = dofile("tts/assembly.lua")
local json = assembly._json

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

-- ① 标量与转义：输出必须与旧实现逐字节相同。
assertEq(json.encode(nil), "null", "null")
assertEq(json.encode(true), "true", "true")
assertEq(json.encode(false), "false", "false")
assertEq(json.encode(7), "7", "integer")
assertEq(json.encode(-3), "-3", "negative integer")
assertEq(json.encode(0.5), "0.5", "float")
assertEq(json.encode("plain"), '"plain"', "plain string")
assertEq(json.encode('a"b'), '"a\\"b"', "quote escape")
assertEq(json.encode("a\\b"), '"a\\\\b"', "backslash escape")
assertEq(json.encode("a\nb\tc"), '"a\\nb\\tc"', "control escape")
assertEq(json.encode("中文"), '"中文"', "utf8 passthrough")

-- ② 对象键必须按 tostring 升序，和旧实现一致（旧实现用 table.sort + tostring 比较）。
assertEq(json.encode({ b = 1, a = 2, c = 3 }), '{"a":2,"b":1,"c":3}', "object key order")
assertEq(json.encode({ [10] = "x", [2] = "y", [1] = "z" }),
    '{"1":"z","10":"x","2":"y"}', "numeric keys sorted as strings")
-- 空表在旧实现里也判成数组（无键 → isArray 保持 true），这里锁住同一行为。
assertEq(json.encode({}), "[]", "empty table encodes as array")
assertEq(json.encode({ 1, 2, 3 }), "[1,2,3]", "array")
assertEq(json.encode({ [1] = "a", [2] = "b", [4] = "d" }),
    '{"1":"a","2":"b","4":"d"}', "sparse table encodes as object")
assertEq(json.encode({ { a = 1 }, { a = 2 } }), '[{"a":1},{"a":2}]', "nested array of objects")

-- ③ round-trip：普通数据整体还原。
local round = function(value)
    return json.decode(json.encode(value))
end
local function deepEqual(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not deepEqual(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end
local sample = {
    turn = 3, phase = "movement", ratio = 0.125,
    flags = { movement_done = true, artillery_done = false },
    list = { "a", "b", "c" },
    nested = { deep = { deeper = { 1, 2, { 3 } } } },
    text = "射手\n第二行\t制表 \\ 反斜杠 \" 引号",
    zh = "约瑟夫·拿破仑团第 2 营",
}
assertTruthy(deepEqual(round(sample), sample), "round-trip sample")

-- ④ 旧存档兼容：旧实现写出的 \u 转义与新实现的转义都能读回。
assertEq(json.decode('"a\\u0041b"'), "aAb", "unicode escape ascii")
assertEq(json.decode('"\\u00e9"'), "\195\169", "unicode escape latin1 range")
assertEq(json.decode('"\\u4e2d"'), "\228\184\173", "unicode escape cjk")
assertEq(json.decode('"\\/"'), "/", "slash escape")

-- ⑤ 数字/字面量与错误路径。
local arr2 = json.decode(" [ 1 , 2 ] ")
assertEq(#arr2, 2, "array with spaces")
assertEq(arr2[2], 2, "array element")
assertEq(json.decode("-1.5e3"), -1500, "exponent number")
assertEq(json.decode('{"a":null}').a, nil, "null decodes to nil")
-- 注意 pcall 要用逗号传参：pcall(f, x) 才会把 f 的抛错包住，
-- pcall(f(x)) 是先执行 f(x)，错误照样往外抛。
local okDeep = pcall(json.decode, string.rep("[", 70) .. string.rep("]", 70))
assertEq(okDeep, false, "nesting limit enforced")
local okTrail = pcall(json.decode, "{} x")
assertEq(okTrail, false, "trailing content rejected")
local okBad = pcall(json.decode, '{"a"}')
assertEq(okBad, false, "missing colon rejected")
local okTrunc = pcall(json.decode, '{"a":')
assertEq(okTrunc, false, "truncated object rejected")
local okBadEsc = pcall(json.decode, '"\\q"')
assertEq(okBadEsc, false, "bad escape rejected")

-- ⑥ 顺序无关：同一份数据两次编码必须给出完全一致的字节（存档去重依赖它）。
local a = json.encode(sample)
local b = json.encode(sample)
assertEq(a, b, "stable encoding")

print("  save_json: ok")