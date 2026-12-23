-- 18.5 第 1 项异格炮兵合射（目标与所有射手相邻）+ 18.8 抵近射击：
-- 两个相邻射击格的炮连并成一次攻击、一次骰、各自扣一弹；无资格时显式拒绝。
dofile("dist/moscowa/Global.lua")
local g1,g2,rg="xh-g1","xh-g2","xh-ru"
local hc="020.020"
local grid=LAB.titleBindings.grid
local h1=LAB.coords.neighbor(hc,"NW",grid)
local h2=LAB.coords.neighbor(hc,"W",grid)
assert(h1 and h2 and h1~=h2,"fictional adjacent firing hexes")
local function facing(from,to)
    for _,d in ipairs({"E","SE","SW","W","NW","NE"}) do if LAB.coords.neighbor(from,d,grid)==to then return d end end
end
local function gun(id,hex)
    return {id=id,arm="artillery",side="FR",hex=hex,formation="line",facing=facing(hex,hc),
        strength=3,points=3,base=6,echelon="battery",morale=33,state="good",artillery_state="deployed",
        nationality="FR",caliber="8",mounted=false,max_range=8,ammo=1,printed_melee=4,
        printed_fire_short=16,printed_fire_medium=12,printed_fire_long=8,first_fire_used=false,
        in_assault=false,assault_target=false}
end
local function infantry(id,side,hex)
    return {id=id,arm="infantry",side=side,hex=hex,facing="NW",formation="line",
        strength=5,points=5,base=5,echelon="battalion",morale=33,state="good",
        fire_group="俄国",fire_class="火枪兵",printed_fire=8,first_fire_used=false,
        in_assault=false,assault_target=false}
end
local positions={[g1]=h1,[g2]=h2,[rg]=hc}
local units={[g1]=gun(g1,h1),[g2]=gun(g2,h2),[rg]=infantry(rg,"RU",hc)}
local function install()
    local ad=LAB.installAdapter({ruleUnits=units,positions=positions,validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local map={exists=function(hex)
        local c,r=LAB.coords.parseHex(hex)
        return c and LAB.coords.inGrid(c,r,ad.grid)
    end,
    terrain=function()return {terrain="Clear",sub=""}end,
    crossing=function()return {known=true,slope=0}end}
local function declaration(id)
    return {guid=id,target_hex=hc,facing="front",direction="front",arc={"front"},
        supply={source="inherent",context_reviewed=true,evidence="fictional inherent magazine"},
        coordinated={g1,g2}}
end
local spec={id="cross-hex",finish_side="FR",map=map,shooters={declaration(g1),declaration(g2)},
    targets={{guid=rg,facing="front"}},
    coordination={reviewed=true,evidence="fictional both firing hexes adjacent to the target"}}
local began=LAB.beginTitleFirePhase(spec)
assert(began.ok,began.reason)
local hit=LAB.resolveFireAttack("Blue",{id="joined",guid=g1,target_hex=hc,dice=51})
assert(hit.ok,tostring(hit.reason).."|"..tostring(hit.detail and hit.detail.reason))
assert(#hit.result.shooters==2,"two guns join one attack")
-- 两炮同值（印刷短距 16，base 6／strength 3 折算 8），合射合计 16 而不是只算一门。
assert(hit.result.firepower==16,"combined firepower is the sum of both guns")
assert(p.fireBatch.shots[1].request.column_shift==2,"18.8 adjacent artillery shifts two columns")
assert(hit.ammo_items and #hit.ammo_items==2,"each gun draws one shell from its own source")
for _,item in ipairs(hit.ammo_items) do assert(item.spent==1) end
local wrong=LAB.resolveFireAttack("Blue",{id="joined2",guid=g2,target_hex=hc,dice=51})
assert(not wrong.ok and wrong.reason=="cross_hex_combined_shot_requires_anchor_guid",tostring(wrong.reason))
local done=LAB.presentFirePhase()
assert(done.ok,done.reason)
assert(labPanelClick("Blue","fire-cross-hex|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[g1].ammo==0 and ad.ruleUnits[g2].ammo==0,"both magazines spent once")
assert(p:undoLast().ok and ad.ruleUnits[g1].ammo==1 and ad.ruleUnits[g2].ammo==1,"undo restores both magazines")

-- 无资格：目标只与 g1 相邻、g2 在 2 格外，且没有炮兵将领 → 18.5 第 1–3 项均不成立。
dofile("dist/moscowa/Global.lua")
local far=LAB.coords.neighbor(h2,"W",grid)
positions[g2]=far
units[g2]=gun(g2,far)
ad,p=install()
map.exists=function(hex)
    local c,r=LAB.coords.parseHex(hex)
    return c and LAB.coords.inGrid(c,r,ad.grid)
end
local denied={id="cross-hex-far",finish_side="FR",map=map,shooters={declaration(g1),declaration(g2)},
    targets={{guid=rg,facing="front"}},
    coordination={reviewed=true,evidence="fictional far second gun without any artillery general"}}
local beganDenied=LAB.beginTitleFirePhase(denied)
assert(beganDenied.ok,beganDenied.reason)
local refused=LAB.resolveFireAttack("Blue",{id="far",guid=g1,target_hex=hc,dice=51})
assert(not refused.ok and refused.reason=="cross_hex_artillery_coordination_unqualified",
    tostring(refused.reason).."|"..tostring(refused.detail and refused.detail.reason))
print("PASS cross-hex artillery 18.5 item 1, one combined attack and one die, "
    .."18.8 two-column shift, per-gun shells, unqualified refusal and undo")