dofile("dist/moscowa/Global.lua")
local m=LAB.title_movement
local chart=LAB.table("moscowa.movement")
assert(m.movementValue(chart,"Clear","infantry")==1)
assert(m.movementValue(chart,"road","infantry")==0.5)
assert(m.movementValue(chart,"path","artillery")==0.75)
assert(m.movementValue(chart,"Water","infantry")=="NP")
assert(m.movementValue(chart,"unknown","infantry")==nil)
assert(m.cell(chart,"斜坡上行格子边（棕色）^6","infantry",true)==0)
local step={actionId="synthetic",player="FR",from="901.001",to="902.001",step=1}
local unit={id="inf",hex=step.from,arm="infantry",side="FR",formation="column",state="good",facing="E",points=3,remaining_mp=6}
local edge={known=true,side="E",slope=2,uphill=true,downhill=false}
local opts={map={crossing=function()return edge end,terrain=function()return {terrain="Clear"} end},
    zones={},enemy_combat_hexes={},existing_units={}}
local ctx=m.context(LAB,step,unit,opts)
local result=LAB.moveFlow.prepare(LAB.move,step,unit,ctx)
assert(result.ok and result.spent==5 and result.after.remaining_mp==1)
edge.uphill=false;edge.downhill=true
ctx=m.context(LAB,step,unit,opts)
result=LAB.moveFlow.prepare(LAB.move,step,unit,ctx)
assert(result.ok and result.spent==4)
edge.known=false
assert(m.context(LAB,step,unit,opts).reason=="title_edge_review_pending")
edge.known=true;edge.stream=1
assert(m.context(LAB,step,unit,opts).reason=="title_water_crossing_rule_required")
print("PASS proofread title movement values, fractions, directional slope and special-rule missing gates")
