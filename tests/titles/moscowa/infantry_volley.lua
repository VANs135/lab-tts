-- 15.4.2 two distinct adjacent ordinary infantry sources, single target
-- and one combined dice. Fictional board counters and actual title tables.
dofile("dist/moscowa/Global.lua")
local a,b,c="volley-a","volley-b","volley-defender"
local hc="011.011"
local grid={ox=138.1236,oy=12813.3178,col=121.5,row=105.22208655980927,
    radius=70.14805770653952,half=60.75,colMin=1,colMax=68,rowMin=0,rowMax=120,edgeTolerance=0.75}
local ha=LAB.coords.neighbor(hc,"NW",grid)
local hb=LAB.coords.neighbor(hc,"W",grid)
local function direction(from,to)
    for _,d in ipairs({"E","SE","SW","W","NW","NE"}) do if LAB.coords.neighbor(from,d,grid)==to then return d end end
end
local function unit(id,side,hex,face,formation)
    return {id=id,arm="infantry",side=side,hex=hex,facing=face,formation=formation,state="good",
        strength=4,points=4,base=4,echelon="battalion",morale=33,fire_group="法国",fire_class="线列步兵、工兵",
        printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
end
local ad=LAB.installAdapter({grid=grid,ruleUnits={[a]=unit(a,"FR",ha,direction(ha,hc),"line"),
    [b]=unit(b,"FR",hb,direction(hb,hc),"line"),[c]=unit(c,"RU",hc,"NW","column")},
    positions={[a]=ha,[b]=hb,[c]=hc},validateObjects=false})
local p=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},runtime={applyUnit=function()return {ok=true}end,
    setXml=function()return {ok=true}end,show=function()return {ok=true}end,hide=function()return {ok=true}end,broadcast=function()end}})
local function shooter(guid)
    return {guid=guid,target_hex=hc,facing="front",direction="front",arc={"front"},volley={a,b},volley_reviewed=true,
        volley_evidence="fictional adjacent actual frontal geometry and one shared target"}
end
local spec={id="volley",finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},
    shooters={shooter(a),shooter(b)},targets={{guid=c,facing="front"}}}
local bad={id="incomplete",finish_side=spec.finish_side,map=spec.map,shooters={shooter(a)},targets=spec.targets}
assert(not LAB.beginTitleFirePhase(bad).ok)
local began=LAB.beginTitleFirePhase(spec)
assert(began.ok,began.reason)
assert(not LAB.resolveFireAttack("Blue",{id="wrong",guid=b,target_hex=hc,dice=51}).ok)
local shot={id="combined",guid=a,target_hex=hc,dice=51}
local hit=LAB.resolveFireAttack("Blue",shot)
assert(hit.ok,hit.reason)
assert(hit.result.firepower==24 and #hit.result.shooters==2)
assert(LAB.resolveFireAttack("Blue",shot).duplicate)
assert(ad.ruleUnits[c].strength==4)
local done=LAB.presentFirePhase()
assert(done.ok and done.losses==hit.result.effects.losses)
assert(labPanelClick("Blue","fire-volley|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[a].first_fire_used and ad.ruleUnits[b].first_fire_used and ad.ruleUnits[c].strength==4-done.losses)
assert(p:undoLast().ok and ad.ruleUnits[c].strength==4)
print("PASS two actual adjacent infantry firing hexes 15.4.2, one combined 24 firepower and one target attack, undo")
