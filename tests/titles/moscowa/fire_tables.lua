-- Normalised production tables are checked against all existing derived
-- fire-combat cells, then exercised from the packaged title entry.
dofile("dist/moscowa/Global.lua")
local ft=LAB.title_fire_tables
local normalized=ft.combat(LAB.table("anxxx.fire_combat"))
assert(normalized.ok and #normalized.columns==16)
local derived=LAB.table("anxxx.fire_combat.lua_table")
local count=0
for roll,row in pairs(normalized.rows) do
    for col,cell in pairs(row)do
        local expected=derived.rows[tostring(roll)][col]
        assert(expected.kind==cell.kind and expected.effects.losses==cell.effects.losses,tostring(roll).."/"..col)
        count=count+1
    end
end
assert(count==576)
local defense=ft.defense(LAB.table("moscowa.fire_defense"))
assert(defense.rows["infantry|line"].cells["Clear|front"].defense==9)
assert(defense.rows["infantry|line"].cells["Clear|flank"].defense==6)
assert(defense.rows["infantry|line"].cells["Village|flank"].defense==9)
local a,b="synthetic-fr","synthetic-ru"
-- 地图口径下的相邻格对：偶数行 (010.010) 的行间邻格在东侧，即 010.011（旧口径奇数行左偏
-- 时 010.010 与 011.011 才是相邻；翻正以后那一对隔两步，射程档位就不再是“近距”）。
local h1,h2="010.010","010.011"
local function unit(side,hex,group,class)
    return {id=side,arm="infantry",side=side,hex=hex,formation="line",facing="E",state="good",
        points=5,strength=5,base=5,echelon="battalion",morale=33,remaining_mp=4,
        fire_group=group,fire_class=class,printed_fire=8,first_fire_used=false,in_assault=false,assault_target=false}
end
local ua=unit("FR",h1,"法国","线列步兵、工兵")
local ub=unit("RU",h2,"俄国","火枪兵")
local v=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),ua)
assert(v.ok and v.row.multiplier==3 and v.firing_points==4)
-- 12.6.5.1：7 点步兵铺两格，只能以各格 3.5 点射击（12.6.5 的 4 点上限仍管着每一格）。
-- 缺省 shoot_cells=格数＝两格合射同一目标，点数相加 7；分格单射只算 3.5。
local span=unit("FR",h1,"法国","线列步兵、工兵");span.points=7;span.strength=7;span.cells=2
local sv=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),span)
assert(sv.ok and sv.cells==2 and sv.per_cell==3.5 and sv.firing_points==7,
    "两格横队每格 3.5 点，合射相加 7，得到 "..tostring(sv.firing_points).."/"..tostring(sv.per_cell))
local s1=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),span,{shoot_cells=1})
assert(s1.ok and s1.shoot_cells==1 and s1.firing_points==3.5,"只算一格时是 3.5 点")
-- 9 点铺两格 → 每格 4.5，仍被 4 点上限截到 4（合射 8，单格 4）。
local wide=unit("FR",h1,"法国","线列步兵、工兵");wide.points=9;wide.strength=9;wide.cells=2
local wv=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),wide)
assert(wv.ok and wv.per_cell==4.5 and wv.firing_points==8)
assert(ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),wide,{shoot_cells=1}).firing_points==4)
local one=unit("FR",h1,"法国","线列步兵、工兵");one.formation="column";one.strength=1
local cv=ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),one)
assert(cv.ok and cv.printed_fire==4)
one.fire_class="unknown"
assert(not ft.fireValue(LAB.table("moscowa.fire_effect"),LAB.table("anxxx.fire_value"),one).ok)
local failGuid
local function install()
    local ad=LAB.installAdapter({ruleUnits={[a]=ua,[b]=ub},positions={[a]=h1,[b]=h2},validateObjects=false})
    local panel=LAB.installPanel({strictPlayers=true,playerSides={Blue="FR",Red="RU"},
        runtime={applyUnit=function(guid)
            if guid==failGuid then return {ok=false,reason="fictional host failure"} end
            return {ok=true}
        end,setXml=function()return {ok=true}end,show=function()return {ok=true}end,
            hide=function()return {ok=true}end,broadcast=function()end}})
    return ad,panel
end
local ad,panel=install()
-- 12.8.4：行军队列（道路纵队）不能射击，但作为受击方射击防御按纵队算。
ad.ruleUnits[b].formation="march_column"
local marchSpec={id="march-target",finish_side="FR",
    map={terrain=function()return {terrain="Clear",sub=""}end},
    shooters={{guid=a,target_hex=h2,facing="front",direction="front",arc={"front"}}},
    targets={{guid=b,facing="front"}}}
local mr=ft.recipe(LAB,panel,marchSpec)
assert(mr.ok,"12.8.4 march_column 受击应查纵队防御行，实际："..tostring(mr.reason))
ad.ruleUnits[b].formation="line"
local spec={id="title-proofread",finish_side="FR",map={terrain=function()return {terrain="Clear",sub=""}end},
    shooters={{guid=a,target_hex=h2,facing="front",direction="front",arc={"front"}},
        {guid=b,target_hex=h1,facing="front",direction="front",arc={"front"}}},
    targets={{guid=a,facing="front"},{guid=b,facing="front"}}}
local started=LAB.beginTitleFirePhase(spec)
assert(started.ok,started.reason)
local first=LAB.resolveFireAttack("Blue",{id="a",guid=a,target_hex=h2,dice=51})
local second=LAB.resolveFireAttack("Red",{id="b",guid=b,target_hex=h1,dice=51})
assert(first.ok and second.ok)
assert(first.result.firepower==12 and second.result.firepower==12)
assert(first.result.defense==9 and first.result.effects.losses==1)
assert(ad.ruleUnits[a].strength==5 and ad.ruleUnits[b].strength==5)
local shown=LAB.presentFirePhase()
assert(shown.ok and shown.losses==2)
assert(labPanelClick("Blue","fire-title-proofread|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[a].strength==4 and ad.ruleUnits[b].strength==4)
-- The proofread ordinary fire table has losses and no state/formation shifts.
-- Resolve morale only after that simultaneous loss panel, with explicit context.
local events={}
for index,check in ipairs(shown.followups.morale) do
    assert(check.required and #check.check_units==1)
    events[check.check_units[1]]={id=check.event_id,index=index}
end
assert(events[a] and events[b])
local nextSpec={id="next",finish_side="FR",shooters={{}},targets={{}},inject={}}
assert(LAB.beginFirePhase(nextSpec).reason=="fire_followups_pending")
local function request(guid,roll)
    return {event_id=events[guid].id,dice=roll,context_reviewed=true,
        evidence="fictional ordinary daytime isolated counter, no extra modifiers",modifiers={}}
end
local ra=request(a,11)
assert(not LAB.presentFireMorale("Red",ra).ok)
assert(not LAB.presentFireMorale("Blue",{event_id=ra.event_id,dice=11}).ok)
-- 射击节面板入口：输入框双骰 → firePhaseDispatch("morale")，按无额外修正提交。
local badMorale=LAB.firePhaseDispatch("morale",ra.event_id,"Blue","xx")
assert(not badMorale.ok and badMorale.reason=="dice_input_invalid","面板非法骰点应被拒")
local panelRequest={event_id=ra.event_id,dice=11,context_reviewed=true,
    evidence="射击节面板：玩家核对无额外修正",modifiers={}}
local startedMorale=LAB.firePhaseDispatch("morale",ra.event_id,"Blue","11")
assert(startedMorale.ok,startedMorale.reason)
assert(startedMorale.result.results[1].outcome=="fail")
assert(ad.ruleUnits[a].state=="good") -- only confirmation writes the result
assert(LAB.presentFireMorale("Blue",panelRequest).duplicate)
assert(not LAB.presentFireMorale("Blue",request(a,66)).ok)
local saved=onSave()
dofile("dist/moscowa/Global.lua")
ad,panel=install()
assert(onLoad(saved).ok)
local click="fire-morale-title-proofread-"..events[a].index.."|option:apply"
assert(not labPanelClick("Red",click,"labBtn1").ok)
failGuid=a
local failed=labPanelClick("Blue",click,"labBtn1")
assert(failed.ok and failed.retry and not failed.writeback.ok)
assert(panel.fireBatch.pendingMorale and ad.ruleUnits[a].state=="good")
failGuid=nil
assert(panel:retryWriteback().ok)
assert(ad.ruleUnits[a].state=="disorder" and ad.ruleUnits[a].strength==4)
assert(panel.fireBatch.moraleSettled[ra.event_id].result.dice==11)
assert(LAB.presentFireMorale("Blue",panelRequest).duplicate)
assert(not LAB.presentFireMorale("Blue",request(a,66)).ok)
assert(panel:undoLast().ok)
assert(ad.ruleUnits[a].state=="good" and panel.fireBatch.pendingMorale)
assert(not LAB.presentFireMorale("Blue",request(a,66)).ok)
assert(labPanelClick("Blue",click,"labBtn1").writeback.ok)
assert(ad.ruleUnits[a].state=="disorder")
local rb=request(b,66)
local passed=LAB.presentFireMorale("Red",rb)
assert(passed.ok and passed.result.results[1].outcome=="pass")
assert(labPanelClick("Red","fire-morale-title-proofread-"..events[b].index.."|option:apply","labBtn1").writeback.ok)
assert(ad.ruleUnits[b].state=="good")
assert(LAB.beginFirePhase(nextSpec).reason~="fire_followups_pending")
print("PASS production 576 fire cells, density/defense/line cap, actual title fire through bundled panel, morale save/retry/undo and no skipped followups")
