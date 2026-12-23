-- Verify that the generated title bundle really wires both authored
-- artillery extensions to the existing shared engine modules. This is
-- a packaged entry smoke, not a claim of actual fire-flow integration.
dofile("dist/moscowa/Global.lua")
assert(LAB.artilleryChain and type(LAB.artilleryChain.settle)=="function")
assert(LAB.howitzerFire and type(LAB.howitzerFire.options)=="function")
local missing=LAB.artilleryChain.settle({event_id="fictional-chain",counter_battery={dice=65}})
assert(missing.status=="blocked" and missing.requires_tables[1]=="artillery_counter_battery")
local off=LAB.howitzerFire.options({})
assert(off.status=="ok" and off.optional.howitzer~=true)
local on=LAB.howitzerFire.options({optional={howitzer=true}})
assert(on.status=="ok" and on.optional.howitzer==true)
local invalid=LAB.howitzerFire.options({optional={howitzer="true"}})
assert(invalid.status=="invalid")
local supply=LAB.howitzerFire.supplyContract()
assert(supply.status=="blocked" and #supply.required>0)
print("PASS packaged #94/#95 artillery extension APIs retain explicit data blockers and default-off option")
