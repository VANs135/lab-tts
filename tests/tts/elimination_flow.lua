-- A genuine simultaneous casualty event eliminates a fictional counter.
-- A calibrated, observed off-board physical location is required; no
-- original board assets and no object destruction.
dofile("dist/moscowa/Global.lua")
local a,b="elim-a","elim-b"
local h1,h2="010.010","011.011"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local function world(hex)
    local center=LAB.coords.hexCenter(hex,grid)
    return {x=center.x,y=1,z=center.y}
end
local anchors={}
for _,hex in ipairs({"006.010","040.005","025.090"}) do anchors[#anchors+1]={hex=hex,world=world(hex)} end
local off={x=-100000,z=-100000,y=1}
local objects={[a]={position=world(h1)},[b]={position=world(h2)}}
local function unit(id,side,hex)
    return {id=id,arm="infantry",side=side,hex=hex,formation="line",facing="SE",state="good",
        points=5,strength=5,base=5,echelon="battalion",morale=33,first_fire_used=false}
end
local failGuid
local function install()
    local ad=LAB.installAdapter({grid=grid,anchors=anchors,positions={[a]=h1,[b]=h2},ruleUnits={
        [a]=unit(a,"FR",h1),[b]=unit(b,"RU",h2)},validateObjects=false,
        runtime={getObject=function(guid)return objects[guid]end,place=function(guid,w)objects[guid].position=w;return true end}})
    local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function(guid)if guid==failGuid then return {ok=false,reason="fictional write failure"} end return {ok=true}end,
        setXml=function()return {ok=true}end,show=function()return {ok=true}end,
        hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,p
end
local ad,p=install()
local spec={id="elimination-fire",finish_side="FR",
    shooters={{guid=a,target_hex=h2,fire_row="line",facing="front",direction="front",arc={"front"},ranges={short=2}}},
    targets={{guid=b,terrain="open",facing="front"}},inject={
        fire_value={rows={line={mode="multiplier",multiplier=2}}},
        fire_defense={rows={["infantry|line"]={cells={["open|front"]={defense=7}}}}},
        density={cells={{lower=10,upper=12,modifier=3}}},
        fire_table={id="fictional",version="1",columns={{id="1:3",numerator=1,denominator=3},
            {id="1:1",numerator=1,denominator=1},{id="10:1",numerator=10,denominator=1}},
            rows={[46]={["1:1"]={kind="result",code="SYN-5",effects={losses=5,state="disorder"}}}}}
}}
assert(LAB.beginFirePhase(spec).ok)
assert(LAB.resolveFireAttack("Blue",{id="loss",guid=a,target_hex=h2,dice=46}).ok)
local shown=LAB.presentFirePhase()
assert(shown.ok and shown.losses==5,shown.reason)
assert(labPanelClick("Blue","fire-elimination-fire|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].points==0 and ad.positions[b]==h2)
assert(not LAB.presentElimination("Red",b).ok) -- still on board
assert(not LAB.firePhaseDispatch("eliminate", b, "Red").ok) -- 收尾屏命令同样要求先拖到盘外
assert(not ad:declareMove("RU",{id="dead",guid=b,side="RU"}).ok)
local nextSpec={id="next",finish_side="FR",shooters={{}},targets={{}},inject={}}
assert(LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
objects[b].position=off
assert(ad:onDrop("RU",b,off).kind=="elimination_pending")
assert(not LAB.presentElimination("Blue",b).ok)
assert(not LAB.firePhaseDispatch("eliminate", b, "Blue").ok) -- 不是本方玩家
local start=LAB.firePhaseDispatch("eliminate", b, "Red")
assert(start.ok,start.reason)
local click=start.action_id.."|option:apply"
assert(not labPanelClick("Blue",click,"labBtn1").ok)
-- A stale physical placement cannot confirm removal.
objects[b].position=world(h2)
assert(not labPanelClick("Red",click,"labBtn1").ok)
objects[b].position=off
failGuid=b
local partial=labPanelClick("Red",click,"labBtn1")
assert(partial.ok and partial.retry and not partial.writeback.ok)
assert(ad.positions[b]==h2 and not ad.ruleUnits[b].removed)
failGuid=nil
assert(p:retryWriteback().ok)
assert(ad.ruleUnits[b].removed and ad.positions[b]==nil and ad:stackAt(h2).count==0)
assert(p.fireBatch.eliminations[b] and LAB.beginFirePhase(nextSpec).reason~="fire_followups_pending")
assert(LAB.presentElimination("Red",b).duplicate)
assert(not ad:onClick("RU",b,world(h2)).ok)
assert(not ad:onDrop("RU",b,world(h2)).ok)
assert(ad.positions[b]==nil)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,p=install()
assert(onLoad(saved).ok)
assert(ad.ruleUnits[b].removed and not ad.positions[b] and p.fireBatch.eliminations[b])
assert(p:undoLast().ok)
assert(ad.positions[b]==h2 and not ad.ruleUnits[b].removed and ad.ruleUnits[b].points==0)
assert(not p.fireBatch.eliminations[b] and LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
assert(not labPanelClick("Red",click,"labBtn1").ok) -- must move the physical counter off board again
objects[b].position=off
assert(labPanelClick("Red",click,"labBtn1").writeback.ok)
assert(ad.positions[b]==nil and ad.ruleUnits[b].removed)
print("PASS elimination of zero-strength counter after actual fire event, physical location validation, no fake morale/shift, retry, save and undo")

-- Multi-hex units eliminated with a collapse patch (fire displacement / assault
-- retreat elimination) must follow elimination only; the multi-hex collapse
-- relocation path must not pull the off-board counter back onto the map.
do
    local m="elim-multi"
    local hm="012.012"
    local extra=LAB.coords.neighbor(hm,"SE",grid)
    local off={x=-100000,z=-100000,y=1}
    local placed=0
    local objects2={[m]={position=off}}
    local mu={id=m,arm="infantry",side="RU",hex=hm,formation="line",facing="SE",state="good",
        points=3,strength=3,base=3,echelon="battalion",morale=33,first_fire_used=false,
        cells={hm,extra},multi_hex=true,deployed_hexes=2}
    local ad2=LAB.installAdapter({grid=grid,anchors=anchors,positions={[m]=hm},ruleUnits={[m]=mu},validateObjects=false,
        runtime={getObject=function(guid)return objects2[guid]end,
            place=function(guid,w)placed=placed+1;objects2[guid].position=w;return true end}})
    local p2=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={
        applyUnit=function()return {ok=true}end,setXml=function()return {ok=true}end,
        show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
    local action=LAB.session.newAction({id="elimination-multi-collapse",step="elimination",side="RU",
        options={{id="apply",label="确认多格单位消灭并等待实体移除"}},
        effects={units={{guid=m,strength=0,removed=true,cells={hm},multi_hex=false}},
            log="多格单位零兵力移除"}})
    assert(p2:present(action).ok)
    local applied=labPanelClick("Red",action.id.."|option:apply","labBtn1")
    assert(applied.ok and applied.writeback.ok,tostring(applied.reason))
    assert(placed==0,"multi-hex elimination must not place the off-board counter back")
    assert(objects2[m].position==off,"eliminated multi-hex counter stays off board")
    assert(ad2.ruleUnits[m].removed==true and ad2.positions[m]==nil and ad2:stackAt(hm).count==0,
        "eliminated multi-hex unit keeps removal state and clears board stack")
end
print("PASS multi-hex elimination with collapse patch stays off board")
