-- 在 TTS 主机、初设盘面静止时以 tts lua run --file tools/check_setup.lua 执行。
-- 只读核对实物、登记格、面板和装配定义。不要用它重写对局存档。
local ad, panel = LAB and LAB.adapterInstance, LAB and LAB.panelRuntime
assert(ad and panel and panel.turnState and panel.turnState.setup, "initial setup required")
local count, errors, examples = 0, 0, {}
local function issue(guid, message)
    errors = errors + 1
    if #examples < 8 then examples[#examples+1] = guid .. " " .. message end
end
local defs = {}
local guns = LAB.title_fire_tables and LAB.title_fire_tables.printedGuns
    and LAB.title_fire_tables.printedGuns(LAB)
local verifiedGuns = 0
for _, def in ipairs(LAB.bootConfig.unitDefs) do defs[def.id] = def end
for guid, hex in pairs(ad.positions) do
    count = count + 1
    local obj, unit = getObjectFromGUID(guid), panel.units[guid]
    if not obj then
        issue(guid, "missing object")
    else
        local p = obj.getPosition()
        local world = {x=p.x, y=p.y, z=p.z}
        local span = ad.coords.spanAtWorld(world, ad.transform, ad.grid)
        local hit = ad:_hexFromWorld(world)
        if not hit.ok or (hit.hex ~= hex and not (span and (span.a == hex or span.b == hex))) then
            issue(guid, hex .. " -> " .. tostring(hit.hex or hit.reason))
        end
    end
    if not unit or unit.hex ~= hex then
        issue(guid, "panel position")
    elseif not defs[unit.unitId] or defs[unit.unitId].kind ~= unit.kind then
        issue(guid, "unit kind")
    elseif guns and unit.arm=="artillery" then
        local row=guns[unit.unitId]
        if not row or row.side~=unit.side or row.printed_fire_short~=unit.printed_fire_short
            or row.printed_fire_medium~=unit.printed_fire_medium or row.printed_fire_long~=unit.printed_fire_long
            or row.max_range~=unit.max_range then
            issue(guid,"printed artillery values")
        else
            verifiedGuns=verifiedGuns+1
        end
    end
end
for guid, unit in pairs(panel.units) do
    if unit.hex and not ad.positions[guid] then issue(guid, "unregistered panel position") end
end
local boot = LAB.lastBoot or {}
if boot.onBoard ~= count or count == 0 then issue("board", "scan count " .. tostring(boot.onBoard)) end
for _ in pairs(ad.bindingIssues or {}) do issue("board", "binding issue") end
return string.format("%s setup=%s registered=%d errors=%d artillery=%d %s",
    tostring(LAB.packVersion), tostring(panel.turnState.setup), count, errors, verifiedGuns, table.concat(examples, ", "))
