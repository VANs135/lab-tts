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

-- #30 面板运行时接入：onLoad 先挂起，installPanel 补恢复，labPanelClick 统一分发。
local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")
local assembly = dofile("tts/assembly.lua")
local function fakePanelRuntime(tag, calls)
    return {
        setXml = function(xml) calls[tag].xml = xml; return { ok = true } end,
        show = function(id) calls[tag].shown = id; return { ok = true } end,
        hide = function(id) calls[tag].hidden = id; return { ok = true } end,
        broadcast = function(text) calls[tag].broadcast = text end,
        applyUnit = function(guid, afterState)
            calls[tag].units[#calls[tag].units + 1] = { guid = guid, after = afterState }
            return { ok = true }
        end,
        addMarker = function() return { ok = true } end,
        removeMarker = function() return { ok = true } end,
    }
end
local calls = { p1 = { units = {} }, p2 = { units = {} } }
local LAB3 = compose(dice, night, policy, {
    session = session, panel = panel, assembly = assembly,
}, bundle)
LAB3.assembly = assembly
local runtime1 = fakePanelRuntime("p1", calls)
local pr1 = LAB3.installPanel({
    runtime = runtime1,
    sideColors = { FR = "Blue", RU = "Red" },
    units = { ["g-global"] = { strength = 8, ammo = 2 } },
})
local gAction = session.newAction({
    id = "g30", step = "react", side = "FR",
    options = { { id = "yes", label = "是" } },
    effects = { units = { { guid = "g-global", strength = 6, ammoDelta = -1 } } },
})
assert(pr1:present(gAction).ok)
local gSaved = pr1:onSave()
assert(type(gSaved) == "string" and gSaved:find("lab-panel-runtime", 1, true))

LAB3.panelRuntime = nil
assert(LAB3.onGlobalEvent("onLoad", gSaved) == nil)
assert(LAB3.pendingPanelLoad == gSaved)
local runtime2 = fakePanelRuntime("p2", calls)
local pr2 = LAB3.installPanel({
    runtime = runtime2,
    sideColors = { FR = "Blue", RU = "Red" },
    units = { ["g-global"] = { strength = 8, ammo = 2 } },
})
assert(pr2 == LAB3.panelRuntime)
assert(pr2.bootLoad and pr2.bootLoad.ok and pr2.bootLoad.restored)
assert(pr2.result.kind == "choice" and pr2.current.action.id == "g30")
assert(calls.p2.shown == "labPanel")
assert(LAB3.onGlobalEvent("labPanelClick", "Red", "g30|option:yes", "labBtn1").ok == false)
local gClick = LAB3.onGlobalEvent("labPanelClick", "Blue", "g30|option:yes", "labBtn1")
assert(gClick.ok and gClick.result.kind == "done")
assert(#calls.p2.units == 1 and calls.p2.units[1].after.strength == 6)
assert(calls.p2.units[1].after.ammo == 1)
local savedAgain = LAB3.onGlobalEvent("onSave")
assert(type(savedAgain) == "string" and savedAgain:find("lab-panel-runtime", 1, true))

print("PASS: T21/#28 LAB data entry -- text/json/csv, title-relative path, cache, table id collision, module aliases, event dispatch, adapter install and panel runtime")