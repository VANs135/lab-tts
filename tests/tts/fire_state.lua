local stateModule = dofile("tts/fire_state.lua")
local objects = {}
local adapter = {
    encode=function(v) return "JSON:" .. tostring(v.version or 0) end,
    decode=function(v)
        if type(v) == "table" then return v end
        return {version=1,pieces={}}
    end,
    getObjectFromGUID=function(guid) return objects[guid] end
}
local state = stateModule.new(adapter)
objects["tst-001"] = {
    notes="",
    getGMNotes=function(self) return self.notes end,
    setGMNotes=function(self, value) self.notes=value end
}
assert(state.register("tst-001", {
    unitId="tst-unit", side="FR", kind="步兵", name="测试步兵",
    initialStrength=8, role="display"
}, {formation="column",terrain="plain",hex="H1"}).ok)
assert(objects["tst-001"].notes:find("LAB_STATE:",1,true))
local loss=state.applyLoss("tst-001",3)
assert(loss.ok and loss.applied==3 and loss.strength==5)
assert(state.get("tst-001").losses==3)
assert(state.update("tst-001",{formation="line",hex="H2"}).ok)
assert(state.get("tst-001").hex=="H2")
assert(state.applyLoss("tst-unknown",1).reason=="unknown_guid")
assert(state.update("tst-001",{unknownField=1}).ok==false)
assert(state.applyLoss("tst-001",1.5).ok==false)

local backup=stateModule.new(adapter)
assert(backup.register("tst-copy", {
    unitId="tst-unit",kind="步兵",initialStrength=8,role="copy"
}).ok)
assert(backup.applyLoss("tst-copy",1).reason=="piece_is_not_active")
local saved=state.save()
local restored=stateModule.new(adapter,saved)
assert(restored.get("tst-001")==nil, "fake JSON adapter intentionally does not deserialize strings")
local snapshot=state.snapshot()
assert(snapshot["tst-001"].strength==5 and snapshot["tst-001"].losses==3)
print("PASS: TTS piece state updates, active-piece loss guard and persistence snapshot")
