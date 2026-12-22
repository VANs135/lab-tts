-- T21 / #28 装配数据入口：合成包不读写文件，只验证 LAB 数据访问与事件分发。
local compose = dofile("tts/global.lua")

local dice = { shift = function(tens, ones, steps) return { raw = tens * 10 + ones, steps = steps } end }
local night = { cavalry = function(unit, policy) return unit.mp + policy.nightCavalry end }
local policy = { nightCavalry = -5 }
local csvText = "id,name,note\n1,\"甲,乙\",\"line1\nline2\"\n2,丙,\"带\"\"引号\"\"\"\n"
local files = {
    ["titles/tst/units/a.csv"] = csvText,
    ["titles/tst/rules/a.jsonl"] = "{\"id\":\"1.0\"}\n",
    ["tables/db/t.json"] = "{\"id\":\"t\"}",
}
local documents = {
    ["tables/db/t.json"] = { id = "t", rows = { 1, 2 } },
    ["tables/db/fire.json"] = { id = "fire", status = "proofread", rows = { 1, 2 } },
    ["tables/db/fire.lua_table.json"] = { id = "fire", note = "Derived", rows = { a = 1 } },
}
local index = {
    { kind = "tables", path = "tables/db/t.json", format = "json", bytes = 12 },
    { kind = "tables", path = "tables/db/fire.json", format = "json", bytes = 40 },
    { kind = "tables", path = "tables/db/fire.lua_table.json", format = "json", bytes = 34 },
    { kind = "units", path = "titles/tst/units/a.csv", format = "csv", bytes = #csvText },
}
local bundle = {
    meta = { id = "tst", title = "tst", displayName = "测试包", api = 1, dataPath = "titles/tst" },
    files = files,
    documents = documents,
    index = index,
    null = {},
}
local LAB = compose(dice, night, policy, { session = "S", panel = "P", roster = "R" }, bundle)

assert(LAB.meta.displayName == "测试包")
assert(LAB.displayName == "测试包" and LAB.dataPath == "titles/tst")
assert(LAB.session == "S" and LAB.modules.roster == "R")
assert(LAB.text("units/a.csv") == csvText)
assert(LAB.text("titles/tst/units/a.csv") == csvText)
assert(LAB.text("rules/a.jsonl") == files["titles/tst/rules/a.jsonl"])
assert(LAB.text("missing") == nil)

local csv = LAB.csv("units/a.csv")
assert(csv and csv.headers[1] == "id" and csv.count == 2)
assert(csv.rows[1].name == "甲,乙" and csv.rows[1].note == "line1\nline2")
assert(csv.rows[2].note == '带"引号"')
assert(LAB.csv("units/a.csv") == csv, "CSV should cache after first parse")
local missing, reason = LAB.csv("missing.csv")
assert(missing == nil and type(reason) == "string")

assert(LAB.table("t").rows[2] == 2)
-- 兼容表与主表共用 id 时，主表不得被后面的 lua_table 文档覆盖。
assert(LAB.table("fire").status == "proofread" and #LAB.table("fire").rows == 2)
assert(LAB.table("fire.lua_table").note == "Derived")
assert(LAB.json("tables/db/t.json").id == "t")
assert(LAB.json("missing.json") == nil)

LAB.onEvent("onSave", function() return "saved" end)
assert(LAB.onGlobalEvent("onSave") == "saved")
LAB.onEvent("onObjectDropped", function(color, object) return color .. ":" .. object end)
assert(LAB.onGlobalEvent("onObjectDrop", "white", "unit") == "white:unit")
assert(LAB.onGlobalEvent("onObjectDropped", "white", "unit") == "white:unit")
assert(LAB.onGlobalEvent("unhandled") == nil)

-- #25 适配器装配：onLoad 在 installAdapter 之前到达时先挂起，安装后补恢复。
local restored = {}
local fakeAdapter = {
    new = function(opts)
        assert(opts.coords == "coords" and opts.grid.ox == 1)
        return {
            dispatch = function(self, name, ...)
                if name == "onLoad" then return self:onLoad(...) end
                return { name = name, args = { ... } }
            end,
            onLoad = function(self, saved)
                restored[#restored + 1] = saved
                return { ok = true, restored = true }
            end,
        }
    end,
}
local LAB2 = compose(dice, night, policy, {
    coords = "coords",
    adapter = fakeAdapter,
    bindings = { grid = { ox = 1 } },
}, bundle)
assert(LAB2.onGlobalEvent("onLoad", '{"version":1}') == nil)
assert(LAB2.pendingLoad == '{"version":1}')
local instance = LAB2.installAdapter({})
assert(#restored == 1 and restored[1] == '{"version":1}')
assert(instance.bootLoad.ok and instance.bootLoad.restored)
assert(LAB2.pendingLoad == nil)

print("PASS: T21/#28 LAB data entry -- text/json/csv, title-relative path, cache, table id collision, module aliases, event dispatch and adapter install")