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
-- 专规 4.6：溪与干河床对移动无影响，不该拦也不该加价。
ctx=m.context(LAB,step,unit,opts)
assert(ctx.ok~=false, "brook must not block: "..tostring(ctx.reason))
result=LAB.moveFlow.prepare(LAB.move,step,unit,ctx)
assert(result.ok and result.spent==4, "brook step keeps the same cost: "..tostring(result.reason))
-- 河流与渡口仍等 4.3–4.8 的专门条文，不按平地放过。
edge.river=1
assert(m.context(LAB,step,unit,opts).reason=="title_water_crossing_rule_required")
edge.river=nil
print("PASS proofread title movement values, fractions, directional slope and special-rule missing gates")

-- 骑兵普通移动：堆叠表的骑兵行同样给出"18 点纵队 / 3 点散兵"的每格上限，
-- 不能把骑兵当"其它兵种"一律报缺；但表里没有骑兵与步兵/炮兵的混堆上限，
-- 这种组合必须显式报缺，不许放行。
local cav={id="cav",hex=step.from,arm="cavalry",side="FR",formation="line",state="good",
    facing="E",points=5,remaining_mp=12}
local flat={known=true,side="E",slope=0,uphill=false,downhill=false}
local flatMap={crossing=function()return flat end,terrain=function()return {terrain="Clear"} end}
local function cavCtx(units)
    return m.context(LAB,step,cav,{map=flatMap,zones={},enemy_combat_hexes={},existing_units=units or {}})
end
local single=cavCtx()
assert(single.ok~=false, tostring(single.reason))
local moved=LAB.moveFlow.prepare(LAB.move,step,cav,single)
assert(moved.ok and moved.spent==1 and moved.after.remaining_mp==11, tostring(moved.reason))
assert(cavCtx({{id="cav2",arm="cavalry",formation="line",points=13}}).ok~=false,
    "13+5 点骑兵仍在 18 点上限内")
local twenty=cavCtx({{id="cav2",arm="cavalry",formation="line",points=14}})
local blocked=LAB.moveFlow.prepare(LAB.move,step,cav,twenty)
assert(not blocked.ok and blocked.kind=="choice", "19 点骑兵堆叠必须被拦下："..tostring(blocked.reason))
local mixed=cavCtx({{id="inf2",arm="infantry",formation="column",points=3}})
assert(mixed.reason=="title_cavalry_mixed_stack_required", tostring(mixed.reason))
local skimCtx=cavCtx({{id="cav3",arm="cavalry",formation="skirmish",points=3}})
assert(skimCtx.reason=="title_mixed_skirmish_stack_required", "散兵骑兵不能与横队骑兵同格："..tostring(skimCtx.reason))
print("PASS cavalry ordinary move: stacking chart cavalry row, mixed-stack and formation gates")
-- 12.6.4：多格横队骑兵冲锋每进一格另付 +1 MP。
local chargeEdge={known=true,side="E",slope=0,river=0,stream=0,bridge=0,ferry=0,uphill=false,downhill=false}
local chargeMap={crossing=function()return chargeEdge end,terrain=function()return {terrain="Clear"} end}
local spanCav={id="cavSpan",arm="cavalry",formation="line",facing="E",points=6,remaining_mp=8,cells=2}
local spanCost=m.chargeStep(LAB,chargeMap,spanCav,"101.101","102.101")
assert(spanCost.ok and spanCost.cost==2, "两格横队骑兵冲锋每格 2 MP，得到 "..tostring(spanCost.cost or spanCost.reason))
local singleCost=m.chargeStep(LAB,chargeMap,cav,"101.101","102.101")
assert(singleCost.ok and singleCost.cost==1, "单格横队骑兵冲锋仍是 1 MP")
print("PASS chargeStep line surcharge")
do
    local cap=m.grandLineCapacity(LAB,{terrain=function()return {terrain="Clear"} end},"101.101")
    assert(cap.ok and cap.max_points==18)
    assert(not m.grandLineCapacity(LAB,{terrain=function()return {terrain="Unreviewed"} end},"101.101").ok)
    print("PASS grand line capacity follows title stacking table and rejects unknown terrain")
end
-- 专规 4.47：骑兵冲锋不得跨陡坡；普通坡仍按斜坡费用放行。
local steepCharge={known=true,side="E",slope=2,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0}
local steepCost=m.chargeStep(LAB,{crossing=function()return steepCharge end,terrain=function()return {terrain="Clear"} end},cav,"101.101","102.101")
assert(not steepCost.ok and steepCost.reason=="charge_steep_slope_forbidden_4_47", tostring(steepCost.reason))
local gentleCharge={known=true,side="E",slope=1,uphill=true,downhill=false,river=0,stream=0,bridge=0,ferry=0}
local gentleCost=m.chargeStep(LAB,{crossing=function()return gentleCharge end,terrain=function()return {terrain="Clear"} end},cav,"101.101","102.101")
assert(gentleCost.ok and gentleCost.cost==2, "骑兵上常规坡冲锋为 1+1=2 MP，得到 "..tostring(gentleCost.cost or gentleCost.reason))
print("PASS chargeStep 4.47 steep slope forbidden, gentle slope cost")
-- 专规 19.7.1 / 19.16.5：方阵组建表由经校对的专表转换为核心 cells 结构。
local sq=m.squareFormationTable(LAB)
assert(sq and sq.cells["法国"] and sq.cells["俄国"])
assert(sq.cells["俄国"][1][1].kind=="square" and sq.cells["俄国"][1][1].to==36)
assert(sq.cells["俄国"][1][3].kind=="pgd" and sq.cells["俄国"][1][3].from==61)
assert(sq.cells["法国"][4][1].to==64 and sq.cells["法国"][4][2].from==65)
assert(sq.cells["法国"][4][3]==nil)
print("PASS squareFormationTable 19.7.1 conversion")
-- 专规 19.7.2：组成重整方阵表（通用表）转为核心 reformedSquare 结构。
local rs=m.reformedSquareTable(LAB)
assert(rs and rs.road_column_per_hex==-1)
assert(rs.cells[1].modifier==-12 and rs.cells[1].failure=="pgd")
assert(rs.cells[2].modifier==-9 and rs.cells[2].failure=="disorder")
assert(rs.cells[3].modifier==-6 and rs.cells[3].failure=="disorder")
assert(rs.cells[4].modifier==-3 and rs.cells[4].failure=="disorder")
print("PASS reformedSquareTable 19.7.2 conversion")



