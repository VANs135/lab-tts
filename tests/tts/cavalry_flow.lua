-- Fictional cavalry counters: generated package invokes the author's core,
-- then the actual shared panel writes calculated readiness only once.
dofile("dist/moscowa/Global.lua")
assert(LAB.modules.cavalry==LAB.cavalry)
local a,b="cv-fixture-a","cv-fixture-b"
local h1,h2="010.010","011.011"
local failedGuid
local function unit(guid,hex)
    return {id=guid,arm="cavalry",side="FR",hex=hex,formation="line",facing="SE",
        readiness="ready",cavalry_class="light",printed_movement=14,printed_melee=20,
        strength=5,points=5,state="good",charge_flipped=false}
end
local function install()
    local ad=LAB.installAdapter({ruleUnits={[a]=unit(a,h1),[b]=unit(b,h2)},positions={[a]=h1,[b]=h2},validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},
        runtime={applyUnit=function(guid)
            if guid==failedGuid then return {ok=false,reason="fictional write failure"} end
            return {ok=true}
        end,setXml=function()return {ok=true}end,show=function()return {ok=true}end,
        hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local spec={phase_id="synthetic-phase-1",side="FR",units={
    {guid=a,melee=true,charge_kind={cavalry=true},steps_completed=true,marker_flipped=true,evidence="fictional charge and melee"},
    {guid=b,melee=false,charge_kind={grand=true},steps_completed=true,marker_flipped=true,evidence="fictional completed grand charge"}
}}
assert(not LAB.presentCavalryComplete("Red",spec).ok)
spec.units[1].marker_flipped=false
assert(not LAB.presentCavalryComplete("Blue",spec).ok)
spec.units[1].marker_flipped=true
local started=LAB.presentCavalryComplete("Blue",spec)
assert(started.ok,started.reason)
assert(started.result.updates[1].to=="exhausted" and started.result.updates[2].to=="fatigued")
assert(ad.ruleUnits[a].readiness=="ready" and ad.ruleUnits[b].charge_flipped==false)
assert(LAB.presentCavalryComplete("Blue",spec).duplicate)
local click=started.action_id.."|option:apply"
assert(not labPanelClick("Red",click,"labBtn1").ok)
-- Changes after presentation invalidate the precomputed result.
ad.ruleUnits[a].state="disorder"
assert(not labPanelClick("Blue",click,"labBtn1").ok)
ad.ruleUnits[a].state="good"
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
failedGuid=b
local partial=labPanelClick("Blue",click,"labBtn1")
assert(partial.ok and partial.retry and not partial.writeback.ok)
assert(not p.ruleReceipts[started.action_id])
failedGuid=nil
assert(p:retryWriteback().ok)
assert(ad.ruleUnits[a].readiness=="exhausted" and ad.ruleUnits[b].readiness=="fatigued")
assert(ad.ruleUnits[a].charge_flipped and ad.ruleUnits[b].charge_flipped)
assert(LAB.presentCavalryComplete("Blue",spec).duplicate)
spec.units[1].melee=false
assert(not LAB.presentCavalryComplete("Blue",spec).ok)
spec.units[1].melee=true
saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
assert(LAB.presentCavalryComplete("Blue",spec).duplicate)
assert(p:undoLast().ok)
assert(ad.ruleUnits[a].readiness=="ready" and ad.ruleUnits[b].readiness=="ready")
assert(not ad.ruleUnits[a].charge_flipped and not p.ruleReceipts[started.action_id])
assert(labPanelClick("Blue",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[a].readiness=="exhausted")
print("PASS generated cavalry core, completion/readiness with explicit receipts, stale snapshot, save/retry/undo")
