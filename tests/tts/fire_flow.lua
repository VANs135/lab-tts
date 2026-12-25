-- Generated package end-to-end simultaneous fire with fictional counters and
-- lookup tables; no real saved game. Both sides fire before either loses strength.
dofile("dist/moscowa/Global.lua")
local a,b="tst-fire-fr","tst-fire-ru"
-- 地图口径下的相邻格对：偶数行 (010.010) 的行间邻格在东侧，即 010.011（旧口径奇数行左偏
-- 时 010.010 与 011.011 才是相邻；翻正以后那一对隔两步、不再是 1 步距离）。
local h1,h2="010.010","010.011"
local function units()
    return {
        [a]={id="u-a",arm="infantry",side="FR",hex=h1,formation="line",facing="SE",state="good",points=5,base=5,echelon="battalion",morale=20,remaining_mp=4,first_fire_used=false},
        [b]={id="u-b",arm="infantry",side="RU",hex=h2,formation="line",facing="NW",state="good",points=5,base=5,echelon="battalion",morale=20,remaining_mp=4,first_fire_used=false}
    }
end
local calls,failedGuid=0,nil
local runtime={
    applyUnit=function(guid)
        calls=calls+1
        if failedGuid==guid then return false,"synthetic writeback failure" end
        return {ok=true}
    end,
    setXml=function()return {ok=true}end,show=function()return {ok=true}end,
    hide=function()return {ok=true}end,broadcast=function()end
}
local function install()
    local ad=LAB.installAdapter({ruleUnits=units(),positions={[a]=h1,[b]=h2},validateObjects=false,
        runtime={getObject=function() return {} end,broadcast=function()end}})
    local p=LAB.installPanel({runtime=runtime,strictPlayers=true,playerSides={Blue="FR",Red="RU"}})
    assert(p.units==ad.ruleUnits)
    return ad,p
end
local ad,panel=install()
local spec={id="batch-one",finish_side="FR",shooters={
    {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}},
    {guid=b,target_hex=h1,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
},targets={{guid=a,terrain="open",facing="front"},{guid=b,terrain="open",facing="front"}},inject={
    fire_value={rows={line={mode="multiplier",multiplier=2}}},
    fire_defense={rows={["infantry|line"]={cells={["open|front"]={defense=7}}}}},
    density={cells={{lower=10,upper=12,modifier=3}}},
    fire_table={id="fictional",version="1",columns={{id="1:3",numerator=1,denominator=3},
        {id="1:1",numerator=1,denominator=1},{id="10:1",numerator=10,denominator=1}},
        rows={[46]={["1:1"]={kind="result",code="SYN-1",effects={losses=1,state="disorder"}}}}}
}}
local begun=LAB.beginFirePhase(spec)
assert(begun.ok,begun.reason)
local fr={id="shot-fr",guid=a,target_hex=h2,dice=46,distance=1}
local ru={id="shot-ru",guid=b,target_hex=h1,dice=46,distance=1}
assert(not LAB.resolveFireAttack("Red",fr).ok)
local wrong={id="wrong-range",guid=a,target_hex=h2,dice=46,distance=3}
assert(not LAB.resolveFireAttack("Blue",wrong).ok)
local first=LAB.resolveFireAttack("Blue",fr)
assert(first.ok,first.reason)
assert(first.result.firepower==10 and first.result.effects.losses==1)
assert(LAB.resolveFireAttack("Blue",fr).duplicate)
assert(panel:unitState(b).strength==5 and calls==0)
-- Save before the return fire. Numeric dice-row keys must survive JSON.
local saved=onSave()
assert(type(saved)=="string")
dofile("dist/moscowa/Global.lua")
ad,panel=install()
local loaded=onLoad(saved)
assert(loaded and loaded.ok,loaded and loaded.reason)
assert(panel.fireBatch.stage=="open" and #panel.fireBatch.shots==1)
local second=LAB.resolveFireAttack("Red",ru)
assert(second.ok,second.reason)
assert(second.result.firepower==10 and second.result.effects.losses==1)
assert(panel:unitState(a).strength==5 and panel:unitState(b).strength==5)
local shown=LAB.presentFirePhase()
assert(shown.ok,shown.reason)
assert(shown.losses==2 and #shown.followups.morale==2 and #shown.followups.shifts==2)
assert(not LAB.presentFirePhase().ok and calls==0)
-- Save after the results were computed but before the panel confirms them.
saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,panel=install()
assert(onLoad(saved).ok)
assert(panel.fireBatch.stage=="presented")
local click="fire-batch-one|option:apply"
assert(not labPanelClick("Red",click,"labBtn1").ok)
failedGuid=b
local partial=labPanelClick("Blue",click,"labBtn1")
assert(partial.ok and partial.retry and not partial.writeback.ok)
assert(panel.fireBatch.stage=="presented")
failedGuid=nil
assert(panel:retryWriteback().ok)
assert(panel.fireBatch.stage=="applied")
assert(ad.ruleUnits[a].points==4 and ad.ruleUnits[b].points==4)
assert(ad.ruleUnits[a].first_fire_used and ad.ruleUnits[b].first_fire_used)
assert(ad.ruleUnits[a].state=="good") -- morale and shifts remain explicit followups
local beforeDup=calls
assert(labPanelClick("Blue",click,"labBtn1").duplicate and calls==beforeDup)
assert(panel:undoLast().ok)
assert(panel.fireBatch.stage=="presented" and ad.ruleUnits[a].points==5 and ad.ruleUnits[b].points==5)
assert(labPanelClick("Blue",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[a].points==4 and ad.ruleUnits[b].points==4)
assert(not LAB.beginFirePhase(spec).ok) -- phase ID cannot be reused
print("PASS generated simultaneous fire: frozen return fire, numeric table recipes, two-save continuation, side authorization, retry, undo and followups")

-- 12.8.4：道路纵队不能射击。这条只管射手：同一支部队作为受击方是合法的，
-- 否则道路纵队挨打之后连战后士气复核都过不去。
do
    ad,panel=install()
    panel.units[a].formation="march_column"
    local roadColumn=LAB.beginFirePhase({id="batch-road-column",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(not roadColumn.ok,"road column unit must not join a fire batch")
    assert(roadColumn.reason=="road_column_cannot_fire_12_8_4",tostring(roadColumn.reason))
    -- 反过来：道路纵队作为目标必须进得了批次（12.8.4 后半句，防御按纵队算）。
    ad,panel=install()
    panel.units[b].formation="march_column"
    local asTarget=LAB.beginFirePhase({id="batch-road-column-target",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(asTarget.ok,tostring(asTarget.reason))
    print("PASS 12.8.4 road column cannot fire but can be fired at")
end

-- 12.6.5.1 / 12.8.4：多格单位当受击方。12.6.5.1 的"以相应格内部分兵力"只约束射手，
-- 受击方按整单位结算，但被射击的是哪一格必须由玩家指明（防御行、地形、射界都按该格）。
do
    local h3="010.011"
    -- 两格横队被射击：aimed_hex 指第二格，射手也打那一格
    ad,panel=install()
    panel.units[b].cells={h2,h3}
    local multi=LAB.beginFirePhase({id="batch-multi-target",finish_side="FR",shooters={
        {guid=a,target_hex=h3,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front",aimed_hex=h3}},inject=spec.inject})
    assert(multi.ok,tostring(multi.reason))
    local shot=LAB.resolveFireAttack("Blue",{id="shot-multi",guid=a,target_hex=h3,dice=46,distance=1})
    assert(shot.ok,shot.reason)
    assert(shot.result.firepower==10,"两格横队按整单位兵力结算："..tostring(shot.result.firepower))
    -- 不给 aimed_hex 时按单位所在格（向后兼容单格调用方）
    ad,panel=install()
    panel.units[b].cells={h2,h3}
    local implicit=LAB.beginFirePhase({id="batch-multi-implicit",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(implicit.ok,tostring(implicit.reason))
    -- 两格道路纵队被射击（12.8.4 后半句：防御同纵队）
    ad,panel=install()
    panel.units[b].cells={h2,h3}
    panel.units[b].formation="march_column"
    local roadMulti=LAB.beginFirePhase({id="batch-multi-roadcol",finish_side="FR",shooters={
        {guid=a,target_hex=h3,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front",aimed_hex=h3}},inject=spec.inject})
    assert(roadMulti.ok,tostring(roadMulti.reason))
    -- aimed_hex 不在该单位的 cells 里：不替玩家猜，直接拒
    ad,panel=install()
    panel.units[b].cells={h2,h3}
    local badAim=LAB.beginFirePhase({id="batch-bad-aim",finish_side="FR",shooters={
        {guid=a,target_hex="099.099",fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front",aimed_hex="099.099"}},inject=spec.inject})
    assert(not badAim.ok and badAim.reason=="target_infantry_state_missing_or_duplicate",
        "瞄准格不属于该单位必须拒："..tostring(badAim.reason))
    -- 12.6.5 / 12.6.5.1：多格横队作射手。不给 firing_hex＝整单位一起打同一目标（两格点数相加），
    -- 给 firing_hex＝只用那一格的兵力打，同一个 guid 因此可以有两份声明（键 guid@格）。
    ad,panel=install()
    local cell2="012.013"
    panel.units[a].cells={h1,cell2}
    local asShooter=LAB.beginFirePhase({id="batch-multi-shooter",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(asShooter.ok,tostring(asShooter.reason))
    local declA=panel.fireBatch.declared[a]
    assert(declA and declA.hex==h1 and declA.target_hex==h2,"多格射手缺省以单位所在格开火，整单位一起打同一目标")
    -- 分格射击：同一单位两次声明，各用一格、各打一个目标
    ad,panel=install()
    panel.units[a].cells={h1,cell2}
    local splitShooter=LAB.beginFirePhase({id="batch-multi-split",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2},
            firing_hex=h1,shoot_cells=1},
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2},
            firing_hex=cell2,shoot_cells=1}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(not splitShooter.ok and splitShooter.reason=="multi_cell_same_target_requires_combined_shot",
        "同一目标两格分射要走合射，不能被当成两次攻击："..tostring(splitShooter.reason))
    -- 分格分目标：两格各打一个不同目标，两份声明各自成立
    ad,panel=install()
    panel.units[a].cells={h1,cell2}
    local otherB="tst-fire-ru2"
    panel.units[otherB]={id="u-b2",arm="infantry",side="RU",hex="011.012",formation="line",facing="NW",
        state="good",points=5,strength=5,base=5,echelon="battalion",morale=20,remaining_mp=4,first_fire_used=false,
        in_assault=false,assault_target=false}
    panel.adapter.ruleUnits[otherB]=panel.units[otherB]
    panel.adapter.positions[otherB]="011.012"
    local splitTargets=LAB.beginFirePhase({id="batch-multi-split-targets",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2},
            firing_hex=h1,shoot_cells=1},
        {guid=a,target_hex="011.012",fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2},
            firing_hex=cell2,shoot_cells=1}
    },targets={{guid=b,terrain="open",facing="front"},{guid=otherB,terrain="open",facing="front"}},inject=spec.inject})
    assert(splitTargets.ok,tostring(splitTargets.reason))
    assert(panel.fireBatch.declared[a.."@"..cell2] and panel.fireBatch.declared[a.."@"..cell2].hex==cell2,
        "第二格声明按 guid@格 单独成键")
    assert(panel.fireBatch.declared[a].hex==h1,"guid 键保留第一条声明以兼容旧取值")
    -- firing_hex 不在该单位 cells 里：不替玩家猜，直接拒
    ad,panel=install()
    panel.units[a].cells={h1,cell2}
    local badHex=LAB.beginFirePhase({id="batch-bad-firing-hex",finish_side="FR",shooters={
        {guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2},
            firing_hex="099.099"}
    },targets={{guid=b,terrain="open",facing="front"}},inject=spec.inject})
    assert(not badHex.ok and badHex.reason=="shooter_data_missing_or_duplicate",
        "射击格不属于该单位必须拒："..tostring(badHex.reason))
    print("PASS 12.6.5.1 multi-cell target with aimed hex; multi-cell shooter split fields")
end

-- 多格受击路径的持久化与撤销：aimed_hex 让 targetByHex 用瞄准格而非单位所在格做键，
-- 存档往返与 undo 都必须把它带回来，否则读档后这一发打不出去或账对不上。
-- 注意：受击方 b 是多格单位，读档后它仍是多格，所以这一发只由单格的 a 单向射击。
do
    local h3="010.011"
    ad,panel=install()
    panel.units[b].cells={h2,h3}
    local multiSpec={id="batch-multi-persist",finish_side="FR",shooters={
        {guid=a,target_hex=h3,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}
    },targets={{guid=b,terrain="open",facing="front",aimed_hex=h3}},inject=spec.inject}
    local begunMulti=LAB.beginFirePhase(multiSpec)
    assert(begunMulti.ok,tostring(begunMulti.reason))
    local savedMulti=onSave()
    assert(type(savedMulti)=="string")
    dofile("dist/moscowa/Global.lua")
    ad,panel=install()
    assert(onLoad(savedMulti).ok)
    assert(panel.fireBatch.stage=="open","读档后批次仍停在 open")
    assert(panel:unitState(b).cells and #panel:unitState(b).cells==2,"读档后两格仍在")
    local shotFr=LAB.resolveFireAttack("Blue",{id="shot-mp-fr",guid=a,target_hex=h3,dice=46,distance=1})
    assert(shotFr.ok,"读档后按瞄准格仍能结算："..tostring(shotFr.reason))
    assert(shotFr.result.firepower==10)
    assert(LAB.presentFirePhase().ok)
    local clickMulti="fire-batch-multi-persist|option:apply"
    assert(labPanelClick("Blue",clickMulti,"labBtn1").writeback.ok)
    -- 单向射击：只有受击方掉 1 点，射手不扣兵力
    assert(ad.ruleUnits[a].points==5 and ad.ruleUnits[b].points==4)
    assert(panel:undoLast().ok)
    assert(ad.ruleUnits[a].points==5 and ad.ruleUnits[b].points==5,"undo 把两格目标与射手都还原")
    print("PASS multi-cell target survives save/load and undo")
end
