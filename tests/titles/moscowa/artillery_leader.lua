-- 18.5.1 炮兵将领协调：将领事实取自印面 artilleryMod（title 层 leader_facts），
-- 骰点修正只认这一来源；缺事实、错阵营、错数值、无将领申报都要显式拒绝。
dofile("dist/moscowa/Global.lua")
local facts=dofile("titles/moscowa/rules/leader_facts.lua")
assert(facts and type(facts.byUnitId)=="function","title leader facts must load")
-- 德鲁奥：印面 artilleryMod = 4（炮兵专家）。数值只做转录核对，不做推断。
local drouot="mos-FR-2423b2d99cb3"
assert(facts.artilleryBonus(drouot)==4,"Drouot artillery bonus transcribed as printed")
LAB.setLeaderFacts(facts)

local g1,g2,g3,rg,ld="al-g1","al-g2","al-g3","al-ru","al-ld"
local hc="020.020"
local grid=LAB.titleBindings.grid
local h1=LAB.coords.neighbor(hc,"NW",grid)
local h2=LAB.coords.neighbor(hc,"W",grid)
local h3=LAB.coords.neighbor(h2,"NW",grid)
assert(h1 and h2 and h1~=h2,"fictional adjacent firing hexes")
assert(h3 and h3~=h1 and h3~=h2,"third hex must be distinct")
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
local positions={[g1]=h1,[g2]=h2,[g3]=h3,[rg]=hc,[ld]=h1}
local units={[g1]=gun(g1,h1),[g2]=gun(g2,h2),[g3]=gun(g3,h3),[rg]=infantry(rg,"RU",hc),
    [ld]={id=ld,arm="leader",side="FR",hex=h1,formation="line",facing="NW",strength=0,points=0,base=0,
        echelon="leader",morale=33,state="good",in_assault=false,assault_target=false}}
local function install(opts)
    opts=opts or {}
    local ad=LAB.installAdapter({ruleUnits=units,positions=positions,validateObjects=false})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},
        leaderFacts=opts.leaderFacts,runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local map={exists=function(hex)
        local c,r=LAB.coords.parseHex(hex)
        return c and LAB.coords.inGrid(c,r,ad.grid)
    end,
    terrain=function()return {terrain="Clear",sub=""}end,
    crossing=function()return {known=true,slope=0}end}
local function declaration(id,coordinated)
    return {guid=id,target_hex=hc,facing="front",direction="front",arc={"front"},
        supply={source="inherent",context_reviewed=true,evidence="fictional inherent magazine"},
        coordinated=coordinated}
end
local function beginSpec(id,generals,coordinated)
    local spec={id=id,finish_side="FR",map=map,
        shooters={declaration(g1,coordinated or {g1,g2}),declaration(g2,coordinated or {g1,g2})},
        targets={{guid=rg,facing="front"}},
        coordination={reviewed=true,evidence="fictional both firing hexes adjacent to the target"}}
    if generals~=nil then spec.coordination.generals=generals end
    return spec
end

-- 1) 没有将领事实表：不得凭调用方自报数值放行。
local ad0,p0=install({leaderFacts=false})
local noFacts=LAB.beginTitleFirePhase(beginSpec("al-nofacts",{{unit_id=drouot,hex=h1}}))
assert(not noFacts.ok and noFacts.reason=="leader_facts_missing",tostring(noFacts.reason))

local ad,p=install()

-- 2) 将领 ID 不在印面数据里。
local unknown=LAB.beginTitleFirePhase(beginSpec("al-unknown",{{unit_id="mos-FR-notreal",hex=h1}}))
assert(not unknown.ok and unknown.reason=="artillery_leader_unknown",tostring(unknown.reason))

-- 3) 调用方自报的加成与印面不符：拒绝，而不是采信自报值。
local forged=LAB.beginTitleFirePhase(beginSpec("al-forged",{{unit_id=drouot,hex=h1,artillery_bonus=1}}))
assert(not forged.ok and forged.reason=="artillery_leader_bonus_mismatch",tostring(forged.reason))

-- 4) 合法：德鲁奥在 g1 格，18.5 第 1 项成立，骰点 +4。
local began=LAB.beginTitleFirePhase(beginSpec("al-ok",{{unit_id=drouot,hex=h1}}))
assert(began.ok,began.reason)
assert(p.fireBatch.coordination.generals[1].artillery_bonus==4,"bonus comes from printed facts")
assert(p.fireBatch.coordination.generals[1].side=="FR","side comes from printed facts")
local hit=LAB.resolveFireAttack("Blue",{id="al-shot",guid=g1,target_hex=hc,dice=51,dice_shift=4})
assert(hit.ok,tostring(hit.reason).."|"..tostring(hit.detail and hit.detail.reason))
assert(hit.result and hit.result.shooters and #hit.result.shooters==2,"one combined attack")
assert(p.fireBatch.shots[1].request.dice_shift==4,"the leader bonus reaches the single attack die")
LAB.presentFirePhase()

-- 5) 申报的骰点修正与印面加成不一致。
local ad2,p2=install()
assert(LAB.beginTitleFirePhase(beginSpec("al-badshift",{{unit_id=drouot,hex=h1}})).ok)
local bad=LAB.resolveFireAttack("Blue",{id="al-shot2",guid=g1,target_hex=hc,dice=51,dice_shift=2})
assert(not bad.ok and bad.reason=="artillery_leader_bonus_mismatch",tostring(bad.reason))

-- 6) 完全没有将领申报却要加成。
local ad3,p3=install()
assert(LAB.beginTitleFirePhase(beginSpec("al-noleader",nil)).ok)
local solo=LAB.resolveFireAttack("Blue",{id="al-shot3",guid=g1,target_hex=hc,dice=51,dice_shift=4})
assert(not solo.ok and solo.reason=="artillery_leader_bonus_unqualified",tostring(solo.reason))
-- 同一批里，没有加成的正常射击仍然可以打。
local plain=LAB.resolveFireAttack("Blue",{id="al-shot4",guid=g1,target_hex=hc,dice=51})
assert(plain.ok,tostring(plain.reason).."|"..tostring(plain.detail and plain.detail.reason))

-- 7) 敌方将领不得协调我方炮击（即使数字对得上）。
local raevsky="mos-RU-2b0a0c2f71bd"
assert(facts.artilleryBonus(raevsky)==3,"Raevsky artillery bonus transcribed as printed")
local ad4,p4=install()
local enemyLeader=LAB.beginTitleFirePhase(beginSpec("al-enemy",{{unit_id=raevsky,hex=h2}}))
assert(enemyLeader.ok,"declaring a foreign leader id is not itself an error")
local enemy=LAB.resolveFireAttack("Blue",{id="al-shot5",guid=g1,target_hex=hc,dice=51,dice_shift=3})
assert(not enemy.ok and enemy.reason=="artillery_leader_bonus_unqualified",tostring(enemy.reason))

-- 8) 18.5 第 3 项：中央堆叠有专规名单里的炮兵军官（索尔比耶）时，三格可并成一次攻击。
local sorbier="mos-FR-ba15df7a0ce0"
local roguet="mos-FR-723751cb0fa4"
assert(facts.specialArtilleryLeader(sorbier)==true,"Sorbier is a special artillery leader (5.3.8)")
assert(facts.specialArtilleryLeader(roguet)==false,"Roguet is not on the special list")
assert(facts.specialArtilleryLeader(drouot)==true,"Drouot is a special artillery leader (5.3.8)")
local function threeSpec(id,generals)
    local function declared(guid)
        return {guid=guid,target_hex=hc,facing="front",direction="front",arc={"front"},
            supply={source="inherent",context_reviewed=true,evidence="fictional inherent magazine"},
            coordinated={g1,g2,g3}}
    end
    return {id=id,finish_side="FR",map=map,shooters={declared(g1),declared(g2),declared(g3)},
        targets={{guid=rg,facing="front"}},
        coordination={reviewed=true,evidence="fictional three batteries, leader in the central hex",
            generals=generals}}
end
local ad5,p5=install()
local three=LAB.beginTitleFirePhase(threeSpec("al-three",{{unit_id=sorbier,hex=h2}}))
assert(three.ok,three.reason)
assert(p5.fireBatch.coordination.generals[1].special_artillery==true,"special flag comes from the title list")
local threeShot=LAB.resolveFireAttack("Blue",{id="al-shot6",guid=g1,target_hex=hc,dice=51,dice_shift=6})
assert(threeShot.ok,tostring(threeShot.reason).."|"..tostring(threeShot.detail and threeShot.detail.reason))
assert(#threeShot.result.shooters==3,"three batteries form one attack")
assert(p5.fireBatch.shots[1].request.dice_shift==6,"Sorbier's printed +6 rides the same die")

-- 9) 三格齐射但中央只是一位普通炮兵加成将领（罗盖，不在名单）→ 不得三格合并。
local ad6,p6=install()
local threeNoSpecial=LAB.beginTitleFirePhase(threeSpec("al-three-plain",{{unit_id=roguet,hex=h2}}))
assert(threeNoSpecial.ok,threeNoSpecial.reason)
assert(p6.fireBatch.coordination.generals[1].special_artillery==false,"plain leader is not special")
local rejected=LAB.resolveFireAttack("Blue",{id="al-shot7",guid=g1,target_hex=hc,dice=51})
assert(not rejected.ok and rejected.reason=="cross_hex_artillery_coordination_unqualified",tostring(rejected.reason))

print("PASS artillery leader bonus (18.5.1): printed facts only, missing table blocked, forged or wrong bonus rejected, single die carries the bonus")