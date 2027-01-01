-- Title-specific verified-data adapter for the ordinary single-counter infantry
-- fire slice. Class/terrain identity must be available; never infer them from names.
local M={}
local function fail(reason,detail)return {ok=false,reason=reason,detail=detail} end
local function copy(v)
    if type(v)~="table" then return v end
    local t={};for k,x in pairs(v)do t[k]=copy(x)end;return t
end
-- 盘面姿态的朝向可能是表（横队 {edges={...}} / 方阵 {all_around=true}），两处 unitState 各是深拷贝，不能按引用比。
local function equal(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~="table" then return a==b end
    for k,v in pairs(a)do if not equal(v,b[k])then return false end end
    for k in pairs(b)do if a[k]==nil then return false end end
    return true
end
local function proof(doc)return type(doc)=="table" and doc.status=="proofread" and type(doc.rows)=="table" end
local function dice(n)
    return type(n)=="number" and n%1==0 and math.floor(n/10)>=1 and math.floor(n/10)<=6 and n%10>=1 and n%10<=6
end
local function gcd(a,b)while b~=0 do a,b=b,a%b end;return a end
-- Source is the proofread odds/loss-range table, not an unverified generated mirror.
function M.combat(doc)
    if not proof(doc) or #doc.rows~=16 then return fail("proofread_fire_combat_missing") end
    local rows,columns={},{}
    for tens=1,6 do for ones=1,6 do rows[tens*10+ones]={} end end
    local previous=0
    for _,r in ipairs(doc.rows)do
        local a,b=tostring(r.odds):match("^(%d+%.?%d*)%-(%d+%.?%d*)$")
        a,b=tonumber(a),tonumber(b)
        if not a or not b or a<=0 or b<=0 or a/b<=previous then return fail("invalid_fire_odds") end
        previous=a/b
        local n,d=a*10,b*10
        if n%1~=0 or d%1~=0 then return fail("unsupported_fire_ratio_precision") end
        local divisor=gcd(n,d)
        local id="odds_"..r.odds
        columns[#columns+1]={id=id,numerator=n/divisor,denominator=d/divisor}
        local seen={}
        if type(r.cells)~="table" or next(r.cells)==nil then return fail("fire_loss_cells_missing",r.odds) end
        for k,v in pairs(r.cells)do
            local loss=tonumber(k)
            if not loss or loss%1~=0 or loss<1 or loss>5 or type(v)~="string" then return fail("invalid_fire_loss_cell")end
            if v~="-"then
                local first,last=v:match("^(%d+)%-(%d+)$")
                if not first then first=v:match("^(%d+)$");last=first end
                first,last=tonumber(first),tonumber(last)
                if not dice(first) or not dice(last) or first>last then return fail("invalid_fire_loss_range",v)end
                for roll,row in pairs(rows)do
                    if roll>=first and roll<=last then
                        if seen[roll]then return fail("overlapping_fire_loss_ranges",r.odds)end
                        seen[roll]=true
                        row[id]={kind="result",code="LOSS-"..loss,effects={losses=loss}}
                    end
                end
            end
        end
        if next(seen)==nil then return fail("fire_loss_ranges_missing",r.odds) end
        for roll,row in pairs(rows)do
            if not seen[roll]then row[id]={kind="no_loss",code="NO_LOSS",losses=0,effects={losses=0}}end
        end
    end
    if columns[1].numerator~=1 or columns[1].denominator~=3 or columns[16].numerator~=10 or columns[16].denominator~=1 then
        return fail("fire_odds_bounds_invalid")
    end
    return {ok=true,id=doc.id,version=doc.status,rows=rows,columns=columns}
end
local terrainCols={Clear="平地",Village="村庄、农庄、果园、耕地、灌木",Brush="村庄、农庄、果园、耕地、灌木",
    Orchard="村庄、农庄、果园、耕地、灌木",Cultivated="村庄、农庄、果园、耕地、灌木"}
local formations={line="横队",column="纵队",general="通用阵型"}
local function find(doc,predicate)
    if not proof(doc) then return nil end
    local out
    for _,r in ipairs(doc.rows)do if predicate(r)then if out then return nil end;out=r end end
    return out
end
function M.defense(doc)
    local line=find(doc,function(r)return r.group=="步兵" and r.formation=="横队"end)
    local col=find(doc,function(r)return r.group=="步兵" and r.formation=="纵队"end)
    if not line or not col then return fail("proofread_fire_defense_missing")end
    local mixed=find(doc,function(r)return r.group=="炮兵" and r.formation=="伴随步兵"end)
    local gun=find(doc,function(r)return r.group=="炮兵" and r.formation=="架设状态"end)
    local rows={["infantry|line"]={cells={}},["infantry|column"]={cells={}},
        ["infantry|square"]={cells={}},["infantry|skirmish"]={cells={}},["infantry|general"]={cells={}},
        ["infantry|general|disorder"]={cells={}},["infantry|general|pgd"]={cells={}},
        ["cavalry|line"]={cells={}},["cavalry|column"]={cells={}},
        ["cavalry|skirmish"]={cells={}},["cavalry|general"]={cells={}},
        ["cavalry|general|disorder"]={cells={}},["cavalry|general|pgd"]={cells={}},
        ["artillery|general|deployed"]={cells={}},["artillery|general|limbered"]={cells={}}}
    if gun then rows["artillery|line"]={cells={}};rows["artillery|column"]={cells={}} end
    if mixed then rows["infantry+artillery|line"]={cells={}};rows["infantry+artillery|column"]={cells={}} end
    local function terrainValue(r)
        if not r then return nil end
        local cells={}
        for code,label in pairs(terrainCols)do
            local raw=r.cells[label]
            if type(raw)~="string" then return nil end
            local n=tonumber((raw:gsub("%^%d[%d,]*$","")))
            if not n or n<1 then return nil end
            cells[code]=n
        end
        return cells
    end
    local infSquare=terrainValue(find(doc,function(r)return r.group=="步兵" and r.formation=="方阵"end))
    local infSkirmish=terrainValue(find(doc,function(r)return r.group=="步兵" and r.formation=="散兵状态"end))
    local infGeneral=terrainValue(find(doc,function(r)return r.group=="步兵" and r.formation=="通用阵型"end))
    local infDis=terrainValue(find(doc,function(r)return r.group=="步兵" and r.formation=="混乱"end))
    local infPgd=terrainValue(find(doc,function(r)return r.group=="步兵" and r.formation=="大混乱PGD"end))
    local cavLine=terrainValue(find(doc,function(r)return r.group=="骑兵" and r.formation=="横队"end))
    local cavCol=terrainValue(find(doc,function(r)return r.group=="骑兵" and r.formation=="纵队"end))
    local cavSkirmish=terrainValue(find(doc,function(r)return r.group=="骑兵" and r.formation=="散兵状态"end))
    local cavGeneral=terrainValue(find(doc,function(r)return r.group=="骑兵" and r.formation=="通用阵型"end))
    local cavDis=terrainValue(find(doc,function(r)return r.group=="骑兵" and r.formation=="混乱"end))
    local cavPgd=terrainValue(find(doc,function(r)return r.group=="骑兵" and r.formation=="大混乱PGD"end))
    local gunDep=terrainValue(find(doc,function(r)return r.group=="炮兵" and r.formation=="架设状态"end))
    local gunLim=terrainValue(find(doc,function(r)return r.group=="炮兵" and r.formation=="牵引状态"end))
    if not infSquare or not infSkirmish or not infDis or not infPgd
        or not cavLine or not cavCol or not cavSkirmish or not cavDis or not cavPgd
        or not gunDep or not gunLim then
        return fail("ordinary_fire_defense_missing")
    end
    if not infGeneral then rows["infantry|general"]=nil end
    if not cavGeneral then rows["cavalry|general"]=nil end
    for code,label in pairs(terrainCols)do
        local l,c=tonumber(line.cells[label]),tonumber(col.cells[label])
        if not l or not c or l<1 or c<1 then return fail("ordinary_fire_defense_missing",code)end
        for _,facing in ipairs({"front","flank","rear"})do
            rows["infantry|line"].cells[code.."|"..facing]={defense=(facing=="flank" and code~="Village") and c or l}
            rows["infantry|column"].cells[code.."|"..facing]={defense=c}
            rows["infantry|square"].cells[code.."|"..facing]={defense=infSquare[code]}
            rows["infantry|skirmish"].cells[code.."|"..facing]={defense=infSkirmish[code]}
            if infGeneral then rows["infantry|general"].cells[code.."|"..facing]={defense=infGeneral[code]} end
            rows["infantry|general|disorder"].cells[code.."|"..facing]={defense=infDis[code]}
            rows["infantry|general|pgd"].cells[code.."|"..facing]={defense=infPgd[code]}
            rows["cavalry|line"].cells[code.."|"..facing]={defense=(facing=="flank" and code~="Village") and cavCol[code] or cavLine[code]}
            rows["cavalry|column"].cells[code.."|"..facing]={defense=cavCol[code]}
            rows["cavalry|skirmish"].cells[code.."|"..facing]={defense=cavSkirmish[code]}
            if cavGeneral then rows["cavalry|general"].cells[code.."|"..facing]={defense=cavGeneral[code]} end
            rows["cavalry|general|disorder"].cells[code.."|"..facing]={defense=cavDis[code]}
            rows["cavalry|general|pgd"].cells[code.."|"..facing]={defense=cavPgd[code]}
            rows["artillery|general|deployed"].cells[code.."|"..facing]={defense=gunDep[code]}
            rows["artillery|general|limbered"].cells[code.."|"..facing]={defense=gunLim[code]}
            if gun then
                local n=tonumber(gun.cells[label])
                if not n or n<1 then return fail("ordinary_artillery_fire_defense_missing",code) end
                rows["artillery|line"].cells[code.."|"..facing]={defense=n}
                rows["artillery|column"].cells[code.."|"..facing]={defense=n}
            end
            if mixed then
                local n=tonumber(mixed.cells[label])
                if not n or n<1 then return fail("ordinary_mixed_fire_defense_missing",code) end
                rows["infantry+artillery|line"].cells[code.."|"..facing]={defense=n}
                rows["infantry+artillery|column"].cells[code.."|"..facing]={defense=n}
            end
        end
    end
    return {ok=true,id=doc.id,version=doc.status,rows=rows}
end
function M.density(doc,maxTarget)
    if not proof(doc) then return fail("proofread_density_missing")end
    local patterns={{"目标格堆叠的军力在10-12点",10,12},{"目标格堆叠的军力在13-15点",13,15},
        {"目标格堆叠的军力在16-18点",16,18},{"目标格堆叠的军力>18点",19,math.max(19,maxTarget)}}
    local cells={}
    for _,p in ipairs(patterns)do
        local r=find(doc,function(row)return row.condition==p[1]end)
        local modifier=r and type(r.modifier)=="string" and tonumber(r.modifier:match("^%+(%d+)$"))
        if not modifier then return fail("density_modifier_missing",p[1])end
        cells[#cells+1]={lower=p[2],upper=p[3],modifier=modifier}
    end
    return {ok=true,id=doc.id,version=doc.status,cells=cells}
end
function M.fireValue(doc,valueDoc,unit,opts)
    if not proof(doc) or not proof(valueDoc) then return fail("proofread_fire_value_missing")end
    if type(unit)~="table" or (unit.arm or unit.kind)~="infantry" or unit.state~="good"
        or (unit.formation~="line" and unit.formation~="column")
        or type(unit.strength)~="number" or unit.strength<1 then return fail("ordinary_infantry_fire_state_required")end
    local r=find(doc,function(row)return row.group==unit.fire_group and row.unit==unit.fire_class end)
    local raw=r and r.cells and r.cells[formations[unit.formation]]
    if raw=="NP"then return fail("unit_formation_has_no_fire_value")end
    if unit.formation=="line"then
        local caprow=find(valueDoc,function(row)return row.formation=="步兵横队(12.6.5)"end)
        local cap=caprow and type(caprow.value)=="string" and tonumber(caprow.value:match("^至多(%d+)点"))
        local multiplier=type(raw)=="string" and tonumber(raw:match("^x(%d+)$"))
        if not cap or not multiplier then return fail("fire_class_or_line_cap_missing")end
        -- 12.6.5.1：多格横队只能以各格那部分兵力射击（7 点两格 → 每格 3.5 点），
        -- 每格仍受 12.6.5 的 4 点上限约束。unit.cells 在 TTS 单位状态里是格号数组，
        -- 调用方也可能直接给格数，两种都收。
        local cells=type(unit.cells)=="number" and unit.cells
            or (type(unit.cells)=="table" and #unit.cells) or 1
        if cells<1 then cells=1 end
        -- shoot_cells：本次射击实际用几格。缺省＝整单位一起打同一目标（两格合射，
        -- 点数相加）；分打两个目标时调用方按格传 1。
        local shoot=type(opts)=="table" and tonumber(opts.shoot_cells) or nil
        if shoot==nil then shoot=cells end
        if shoot<1 or shoot>cells then return fail("line_shoot_cells_invalid") end
        local perCell=unit.strength/cells
        return {ok=true,row={mode="multiplier",multiplier=multiplier},
            firing_points=math.min(cap,perCell)*shoot,per_cell=perCell,cells=cells,shoot_cells=shoot,
            total_points=unit.strength}
    end
    if raw~="印刷值"or type(unit.printed_fire)~="number"or unit.printed_fire<=0 then return fail("printed_fire_or_class_missing")end
    return {ok=true,row={mode="printed"},firing_points=unit.strength,
        printed_fire=unit.strength==1 and unit.printed_fire/2 or unit.printed_fire}
end
function M.recipe(api,panel,spec)
    if not panel or not spec or type(spec.shooters)~="table"or type(spec.targets)~="table"then return fail("title_fire_inputs_missing")end
    local map=spec.map or api.newTitleMap()
    if not map or type(map.terrain)~="function"then return fail("title_map_missing")end
    local combat=M.combat(api.table("anxxx.fire_combat"))
    local defense=M.defense(api.table("moscowa.fire_defense"))
    if not combat.ok then return combat end
    if not defense.ok then return defense end
    local out={id=spec.id,finish_side=spec.finish_side,opts=spec.opts,shooters={},targets={}}
    local maxTarget=0
    local counterBattery=false
    local opportunity=spec.opportunity_fire==true
    local oppFormations={line=true,column=true,general=true,square=true,skirmish=true}
    for _,t in ipairs(spec.targets)do
        local st=panel:unitState(t.guid)
        local arm=st and (st.arm or st.kind)
        local stateOk=st and (st.state=="good" or st.state=="disorder" or st.state=="pgd")
        local defenseFormation=st and st.formation
        -- 12.8.4：行军队列（道路纵队）不得射击，但作为受击方射击防御同纵队。
        if defenseFormation=="march_column" then defenseFormation="column" end
        local rowSuffix=nil
        if opportunity and st then
            if st.state=="disorder" or st.state=="pgd" then
                defenseFormation="general";rowSuffix=st.state
            elseif arm=="artillery" and (st.artillery_state=="deployed" or st.artillery_state=="limbered") then
                defenseFormation="general";rowSuffix=st.artillery_state
            end
        end
        local validFormation=opportunity and oppFormations[defenseFormation] or formations[defenseFormation]
        -- 16.2.5.3 bars assault participants from *firing* opportunity shots;
        -- 16.9.4 permits them to be targets during verified post-assault moves.
        -- Do not exempt ordinary fire or unbound declarations.
        local proposal=opportunity and spec.special_proposal_id and panel.ruleReceipts
            and panel.ruleReceipts[spec.special_proposal_id]
        local assaultMover=st and proposal and proposal.kind=="assault_advance_proposal" and proposal.used~=true
            and proposal.guid==t.guid and proposal.result and proposal.result.from==st.hex
            and proposal.result.opportunity and proposal.result.opportunity.opportunity_fire==true
            and proposal.position_snapshot and proposal.position_snapshot[t.guid]==st.hex
            and st.in_assault==true and st.assault_target==false
        if not st or not stateOk or (not opportunity and st.state~="good") or not validFormation
            or (not assaultMover and (st.in_assault~=false or st.assault_target~=false)) then
            return fail("title_target_state_or_assault_status_missing",t.guid)end
        local terrain=map.terrain(st.hex)
        if type(terrain)~="table"or not terrainCols[terrain.terrain]or (terrain.sub~=nil and terrain.sub~="")then
            return fail("title_special_terrain_fire_required",t.guid)end
        local defenseKey=(arm or "infantry").."|"..defenseFormation..(rowSuffix and ("|"..rowSuffix) or "")
        if not defense.rows[defenseKey]then return fail("title_formation_defense_missing",t.guid)end
        if type(st.strength)~="number"then return fail("target_strength_missing",t.guid)end
        local total=st.strength
        local ordered,mixed=nil,false
        local gun=arm=="artillery" and t.stack==nil and not opportunity
        if gun then
            if st.artillery_state~="deployed" or st.echelon~="battery" or terrain.terrain~="Clear" or not defense.rows["artillery|"..st.formation]
                or t.counter_battery_reviewed~=true or type(t.counter_battery_evidence)~="string" or t.counter_battery_evidence=="" then
                return fail("reviewed_single_deployed_artillery_target_required",t.guid)
            end
            counterBattery=true
        end
        if t.stack~=nil then
            if type(t.stack)~="table" or #t.stack<2 or t.stack[1]~=t.guid
                or t.stack_order_reviewed~=true or type(t.stack_evidence)~="string" or t.stack_evidence==""
                or (st.formation~="line" and st.formation~="column") or terrain.terrain~="Clear" then
                return fail("reviewed_ordinary_infantry_stack_required",t.guid)
            end
            local chart=api.table("moscowa.stacking")
            local row=find(chart,function(r)return r.unit_type=="步兵"end)
            local cell=row and row.cells and row.cells["平地、耕地、城镇、果园、灌木"]
            local max=type(cell)=="string" and tonumber(cell:match("或(%d+)点纵队"))
            if not proof(chart) or not max or not api.stacking then return fail("proofread_stack_limit_missing") end
            local seen,units={},{}
            total=0
            local infantryCount,gunCount=0,0
            for _,guid in ipairs(t.stack) do
                local u=panel:unitState(guid)
                local arm=u and (u.arm or u.kind)
                if seen[guid] or not u or (arm~="infantry" and arm~="artillery") or u.hex~=st.hex or u.side~=st.side
                    or u.state~="good" or u.formation~=st.formation or not equal(u.facing,st.facing)
                    or u.in_assault~=false or u.assault_target~=false
                    or (arm=="infantry" and u.echelon~="battalion")
                    or (arm=="artillery" and (u.echelon~="battery" or u.artillery_state~="deployed"))
                    or type(u.strength)~="number" or u.strength<=0 or u.points~=u.strength
                    or type(u.nationality)~="string" or u.nationality=="" or type(u.corps)~="string" or u.corps==""
                    or type(u.old_guard)~="boolean" then return fail("stack_member_data_missing_or_incompatible",guid) end
                if arm=="infantry" then infantryCount=infantryCount+1 else gunCount=gunCount+1 end
                seen[guid]=true;total=total+u.strength
                local rec=copy(u);rec.id=guid;units[#units+1]=rec
            end
            mixed=gunCount>0
            if mixed and (infantryCount~=1 or gunCount~=1 or not defense.rows["infantry+artillery|"..st.formation]) then
                return fail("ordinary_two_counter_mixed_target_required",t.guid)
            end
            local checked=api.stacking.checkStack({units=units,terrain=terrain.terrain,chart={terrains={[terrain.terrain]={max_points=max}}}})
            if checked.status~="ok" then return fail("ordinary_stack_not_legal",checked) end
            ordered=copy(t.stack)
        end
        maxTarget=math.max(maxTarget,total)
        out.targets[#out.targets+1]={guid=t.guid,terrain=terrain.terrain,facing=t.facing,stack=ordered,mixed=mixed,counter_battery=gun,
            counter_battery_evidence=t.counter_battery_evidence,stack_order_reviewed=t.stack_order_reviewed,stack_evidence=t.stack_evidence}
    end
    local values={id="moscowa.fire_effect",version="proofread",rows={}}
    for _,d in ipairs(spec.shooters)do
        local st=panel:unitState(d.guid)
        if not st or st.in_assault~=false or st.assault_target~=false then return fail("title_shooter_assault_status_missing",d.guid)end
        -- 12.6.5.1：多格横队分格射击时由调用方给 shoot_cells=1；合射同一目标时缺省用整单位。
        local v=M.fireValue(api.table("moscowa.fire_effect"),api.table("anxxx.fire_value"),st,
            {shoot_cells=d.shoot_cells})
        if not v.ok then return v end
        local rec=copy(d)
        rec.fire_row=d.guid; rec.firing_points=v.firing_points;rec.printed_fire=v.printed_fire
        rec.ranges={short=1}
        values.rows[d.guid]=v.row
        out.shooters[#out.shooters+1]=rec
    end
    -- 15.4.2: distinct ordinary infantry firing hexes may make one
    -- coordinated attack. Here every source must be adjacent, actually
    -- frontal to its target, and a flank shot must use the flank defense.
    local targetByHex={}
    for _,t in ipairs(out.targets) do local st=panel:unitState(t.guid);targetByHex[st.hex]=t end
    local checkedGroups={}
    for _,d in ipairs(out.shooters) do
        if d.volley then
            if type(d.volley)~="table" or #d.volley<2 or d.volley_reviewed~=true or type(d.volley_evidence)~="string" or d.volley_evidence=="" then
                return fail("reviewed_infantry_volley_required",d.guid)
            end
            if not checkedGroups[d.volley[1]] then
                checkedGroups[d.volley[1]]=true
                local target=targetByHex[d.target_hex];local targetState=target and panel:unitState(target.guid)
                if not targetState then return fail("volley_target_missing") end
                local flank=false
                for _,guid in ipairs(d.volley) do
                    local u=panel:unitState(guid)
                    if not u or not panel.adapter.coords.adjacent(u.hex,d.target_hex,panel.adapter.grid) then return fail("volley_adjacent_only",guid) end
                    local forward,reverse
                    for _,direction in ipairs({"E","SE","SW","W","NW","NE"}) do
                        if panel.adapter.coords.neighbor(u.hex,direction,panel.adapter.grid)==d.target_hex then forward=direction end
                        if panel.adapter.coords.neighbor(d.target_hex,direction,panel.adapter.grid)==u.hex then reverse=direction end
                    end
                    if not forward or api.move.edgeRelation(u.facing,forward)~="front" or not reverse then return fail("volley_source_outside_actual_front",guid) end
                    if targetState.formation=="line" then
                        local relation=api.move.edgeRelation(targetState.facing,reverse)
                        if not relation then return fail("volley_target_facing_unverified",guid) end
                        if relation=="flank" then flank=true end
                    end
                end
                if targetState.formation=="line" and ((flank and target.facing~="flank") or (not flank and target.facing=="flank")) then
                    return fail("volley_target_flank_defense_mismatch")
                end
            end
        end
    end
    local density=M.density(api.table("anxxx.fire_roll_mods"),maxTarget)
    if not density.ok then return density end
    out.inject={fire_table=combat,fire_defense=defense,fire_value=values,density=density}
    if counterBattery then
        -- 18.6.1 gives the exact natural dice for a gun, not a caisson.
        -- No scenario data or unproofread numerical table is invented.
        local cells={}
        for tens=1,6 do for ones=1,6 do
            local die=tens*10+ones
            cells[tostring(die)]=(die==65 or die==66) and {kind="result",code="18.6.1",effects={gun_destroyed=true}} or {kind="blank"}
        end end
        out.inject.counter_battery={id="18.6.1",version="translated_rule",status="proofread",scope="single_deployed_gun_only",cells=cells}
    end
    return {ok=true,spec=out}
end
-- 18.7/18.14: the proofread chart defines bands and wagon radii; gun
-- printed fire values come from the chart. 口径按 5.1.6 取右上最大射程，
-- 步炮/骑炮按印制移动力判（buildRuleUnits 会落字段）；规则层仍保留显式缺省回退。
-- 只读印刷值；未给的动态展开状态与弹药由流程/通用标记带来。
function M.printedGuns(api)
    local csv=api.csv("units/units.csv")
    local guns,seen={},{}
    for _,row in ipairs(csv and csv.rows or {}) do
        local id=row.unitId
        if id and id~="" then
            if seen[id] then
                guns[id]=nil
            elseif row.kind=="炮兵" and (row.side=="FR" or row.side=="RU") then
                local s,m,l,r=tonumber(row.fireClose),tonumber(row.fireMedium),tonumber(row.fireLong),tonumber(row.maxRange)
                if s and m and l and r and s>0 and m>0 and l>0 and r>=6 and r%1==0 then
                    guns[id]={side=row.side,printed_fire_short=s,printed_fire_medium=m,printed_fire_long=l,max_range=r}
                end
            end
            seen[id]=true
        end
    end
    return guns
end

local function ranges(doc,gun)
    if not proof(doc) then return nil end
    local short=find(doc,function(r)return r.band=="近距"end)
    local medium=find(doc,function(r)return r.band=="中距^1"end)
    local long=find(doc,function(r)return r.band=="远距^1"end)
    if not short or short.distance~="1-2" or not medium or medium.distance~="3-5"
        or not long or long.distance~="6-射程" or type(gun.max_range)~="number" or gun.max_range%1~=0 or gun.max_range<6 then return nil end
    return {short=2,medium=5,long=gun.max_range}
end
local function wageRadius(doc,mounted)
    if not proof(doc) or type(mounted)~="boolean" then return nil end
    local row=find(doc,function(r)return r.table=="wagon_supply_range" and r.unit_type==(mounted and "骑兵炮" or "步兵炮") end)
    return row and type(row.range)=="string" and tonumber(row.range:match("^(%d+)格$")) or nil
end
local function caliberOf(gun)
    if type(gun.caliber)=="string" and gun.caliber~="" then return gun.caliber end
    if type(gun.caliber)=="number" then return tostring(gun.caliber) end
    local maxRange=tonumber(gun.max_range or gun.maxRange)
    if maxRange then return tostring(maxRange) end
    return nil
end
local function mountedOf(gun)
    if type(gun.mounted)=="boolean" then return gun.mounted end
    local move=tonumber(gun.printed_movement or gun.printed_mp or gun.mp)
    if move then return move>=8 end
    return nil
end
local function list(t)
    if type(t)~="table" then return false end
    for k,v in pairs(t) do if type(k)~="number" or k%1~=0 or k<1 or k>#t or type(v)~="string" then return false end end
    for i=1,#t do if type(t[i])~="string" then return false end end
    return true
end
local function supply(api,panel,guid,gun,decl)
    if type(decl)~="table" or decl.context_reviewed~=true or type(decl.evidence)~="string" or decl.evidence=="" then
        return fail("reviewed_artillery_supply_required",guid)
    end
    local sourceGuid=guid
    local checked={source=decl.source,evidence=decl.evidence}
    if decl.source=="caisson" then
        sourceGuid=decl.guid
        local wagon=panel:unitState(sourceGuid)
        local radius=wageRadius(api.table("anxxx.artillery_ammo"),mountedOf(gun))
        local gunCaliber,wagonCaliber=caliberOf(gun),wagon and caliberOf(wagon)
        if not wagon or (wagon.arm or wagon.kind)~="caisson" or wagon.side~=gun.side or wagon.nationality~=gun.nationality
            or not wagonCaliber or not gunCaliber or wagonCaliber~=gunCaliber or not radius or not list(decl.route) or #decl.route<2
            or decl.route[1]~=gun.hex or decl.route[#decl.route]~=wagon.hex
            or not list(decl.forbidden_edges) or not list(decl.zoi_hexes) then return fail("caisson_supply_route_or_identity_missing",guid) end
        local seen={}
        for i,h in ipairs(decl.route) do
            if seen[h] or not panel.adapter.coords.parseHex(h)
                or (i>1 and not panel.adapter.coords.adjacent(decl.route[i-1],h,panel.adapter.grid)) then
                return fail("caisson_supply_route_not_contiguous",guid)
            end
            seen[h]=true
        end
        local zoi=copy(decl.zoi_hexes)
        for other,hex in pairs(panel.adapter.positions) do
            local st=panel:unitState(other)
            if not st or not st.side then return fail("supply_route_counter_side_unknown",other) end
            if st.side~=gun.side then zoi[#zoi+1]=hex end
        end
        checked={source="caisson",distance=#decl.route-1,max_distance=radius,nationality=wagon.nationality,
            caliber=wagonCaliber,route=copy(decl.route),forbidden_edges=copy(decl.forbidden_edges),zoi_hexes=zoi,
            evidence=decl.evidence}
    elseif decl.source~="inherent" then return fail("unknown_artillery_supply_source",guid) end
    local source=panel:unitState(sourceGuid)
    if not source or panel.adapter.positions[sourceGuid]~=source.hex or type(source.ammo)~="number" or source.ammo%1~=0 or source.ammo<=0 then return fail("artillery_ammo_empty_or_missing",sourceGuid) end
    local ammo=api.artillery.ammo({gun={unit=guid,kind="artillery",nationality=gun.nationality,caliber=caliberOf(gun),ammo_remaining=source.ammo},
        has_ammo=true,fire_kind="offensive",supply=checked,track_remaining=true})
    if ammo.status~="ok" then return fail("artillery_supply_unresolved",ammo) end
    return {ok=true,source_guid=sourceGuid,supply=checked}
end
-- Optional howitzer detachments are three actual deployed batteries.
-- Long printed fire applies even at medium range; existing supply proof
-- is checked but the detachment does not spend the battery's ammunition.
-- 18.15.5: only town/village can ignite. The title's map code
-- Village includes this category; unknown subterrain requires review.
function M.howitzerFlammable(api,t)
    local title=api.title_terrain
    if type(t)~="table" or (t.sub~=nil and t.sub~="") or not title or not title.hexes or not title.hexes[t.terrain]
        or title.hexes[t.terrain].column_policy=="undetermined" then return nil end
    return t.terrain=="Village"
end
-- The sole supported occupied scatter formation (ordinary column) has
-- direction-independent defense. Title data remains the only source.
function M.howitzerColumnLookups(api,target,terrain)
    if terrain~="Clear" and terrain~="Village" then return fail("ordinary howitzer column terrain required") end
    local combat=M.combat(api.table("anxxx.fire_combat"))
    local defenses=M.defense(api.table("moscowa.fire_defense"))
    local densities=M.density(api.table("anxxx.fire_roll_mods"),target.strength)
    if not combat.ok or not defenses.ok or not densities.ok then return fail("proofread howitzer combat lookups required") end
    local formation,suffix="column",nil
    if target.state=="disorder" then formation="general";suffix="disorder"
    elseif target.state~="good" then return fail("occupied howitzer target morale state unresolved") end
    local defense=api.shooting.fireDefense(defenses,{personnel={"infantry"},formation=formation,row_suffix=suffix,terrain=terrain,facing="front"})
    local density=api.shooting.density({strength=target.strength},densities)
    if defense.status~="ok" or density.status~="ok" then return fail("occupied howitzer defense or density unresolved") end
    return {ok=true,combat=combat,defense=defense.defense,density=density.modifier}
end
function M.howitzerParticipant(api,panel,d)
    local st=panel:unitState(d.guid)
    if not st or (st.arm or st.kind)~="artillery" or st.state~="good" or st.artillery_state~="deployed" or st.in_assault~=false
        or st.assault_target~=false or (st.formation~="line" and st.formation~="column") or st.removed
        or type(st.nationality)~="string" or not caliberOf(st) or type(st.printed_fire_long)~="number"
        or type(st.printed_melee)~="number" then return fail("howitzer_detachment_deployed_gun_required",d.guid) end
    local range=ranges(api.table("anxxx.artillery_fire_range"),st)
    if not range then return fail("proofread_artillery_range_or_max_missing",d.guid) end
    local route=panel.adapter.coords.route(st.hex,d.target_hex,panel.adapter.grid)
    local band=route.ok and api.artillery.band({ranges=range,distance=route.steps})
    if not band or band.status~="ok" or (band.band~="medium" and band.band~="long") then return fail("howitzer_detachment_target_band_invalid",d.guid) end
    local ammo=supply(api,panel,d.guid,st,d.supply);if not ammo.ok then return ammo end
    local derived=api.casualty.derive({id=d.guid,kind="artillery",base=st.base,strength=st.strength,fire=st.printed_fire_long,melee=st.printed_melee})
    if derived.status~="ok" or type(derived.fire)~="number" or derived.fire<=0 then return fail("howitzer_detachment_long_fire_missing",derived) end
    return {ok=true,guid=d.guid,hex=st.hex,range=range,distance=route.steps,band=band.band,long_fire=derived.fire,
        source_guid=ammo.source_guid,supply=ammo.supply}
end
function M.artilleryParticipant(api,panel,d)
    local st=panel:unitState(d.guid)
    if not st or (st.arm or st.kind)~="artillery" or st.state~="good" or st.artillery_state~="deployed" or st.in_assault~=false or st.assault_target~=false
        or type(st.nationality)~="string" or not caliberOf(st) or (st.formation~="line" and st.formation~="column")
        or type(st.printed_fire_short)~="number" or type(st.printed_melee)~="number" then
        return fail("ordinary_deployed_artillery_state_or_printed_value_missing",d.guid)
    end
    local range=ranges(api.table("anxxx.artillery_fire_range"),st)
    if not range then return fail("proofread_artillery_range_or_max_missing",d.guid) end
    local route=panel.adapter.coords.route(st.hex,d.target_hex,panel.adapter.grid)
    local band=route.ok and api.artillery.band({ranges=range,distance=route.steps})
    if not band or band.status~="ok" or band.band~="short" then return fail("artillery_ricochet_flow_required",d.guid) end
    local ammo=supply(api,panel,d.guid,st,d.supply)
    if not ammo.ok then return ammo end
    local derived=api.casualty.derive({id=d.guid,kind="artillery",base=st.base,strength=st.strength,
        fire=st.printed_fire_short,melee=st.printed_melee})
    if derived.status~="ok" or type(derived.fire)~="number" or derived.fire<=0 then return fail("artillery_fire_value_unresolved",derived) end
    local rec=copy(d)
    rec.supply=nil;rec.fire_row=d.guid;rec.ranges=range;rec.printed_fire=derived.fire;rec.firing_points=st.strength
    rec.artillery={source_guid=ammo.source_guid,supply=ammo.supply}
    return {ok=true,shooter=rec,row={mode="printed"}}
end
-- Straight centre-to-centre 18.9 path starting at the third hex. LOS and
-- completeness of physical counter bindings remain explicitly player reviewed.
function M.ricochetParticipant(api,panel,d,map,targets)
    local st=panel:unitState(d.guid)
    local rc=d.ricochet
    if not st or (st.arm or st.kind)~="artillery" or st.state~="good" or st.artillery_state~="deployed" or st.in_assault~=false
        or st.assault_target~=false or (st.formation~="line" and st.formation~="column")
        or type(st.nationality)~="string" or not caliberOf(st) or type(st.printed_melee)~="number"
        or type(rc)~="table" or rc.context_reviewed~=true or rc.los~=true or type(rc.evidence)~="string" or rc.evidence==""
        or api.move.edgeRelation(st.facing,rc.direction)~="front" then return fail("reviewed straight artillery trajectory required") end
    local range=ranges(api.table("anxxx.artillery_fire_range"),st)
    if not range then return fail("proofread_artillery_range_or_max_missing") end
    local ammo=supply(api,panel,d.guid,st,d.supply)
    if not ammo.ok then return ammo end
    local values={}
    for band,printed in pairs({medium=st.printed_fire_medium,long=st.printed_fire_long}) do
        local derive=api.casualty.derive({id=d.guid,kind="artillery",base=st.base,strength=st.strength,fire=printed,melee=st.printed_melee})
        if derive.status~="ok" or type(derive.fire)~="number" or derive.fire<=0 then return fail("ricochet printed fire band missing",band) end
        values[band]=derive.fire
    end
    if not values.medium or not values.long or not map or type(map.exists)~="function" or type(map.terrain)~="function"
        or type(map.crossing)~="function" then return fail("ricochet map or printed bands missing") end
    local adapter=api.title_ricochet({area=map,terrain=api.title_terrain,core=api.artillery})
    local entries,previous={},st.hex
    for distance=1,range.long do
        local h=panel.adapter.coords.neighbor(previous,rc.direction,panel.adapter.grid)
        if not h or not map.exists(h) then break end
        if distance<=3 then
            local edge=map.crossing(previous,h)
            if not edge or not edge.known or edge.slope~=0 then return fail("initial ricochet edge requires verified flat geometry",h) end
            if distance<3 then
                local terrain=map.terrain(h)
                if type(terrain)~="table" or terrain.terrain~="Clear" or (terrain.sub~=nil and terrain.sub~="") then
                    return fail("pre-target ricochet line requires ordinary clear terrain",h)
                end
            elseif h~=d.target_hex then return fail("initial ricochet target must be third hex on declared ray") end
        end
        if distance>=3 then
            local classified=adapter.trajectory({hexes={h},from=previous})
            if classified.status~="ok" then return fail("ricochet terrain or edge unknown",classified) end
            local entry=classified.trajectory[1]
            local occupant
            for guid,hex in pairs(panel.adapter.positions) do
                if hex==h then
                    if occupant then return fail("ricochet stacked target requires stack allocation",h) end
                    occupant=guid
                end
            end
            if occupant and not entry.shadow then
                if not targets[h] or targets[h]~=occupant then return fail("ricochet actual target missing from frozen targets",h) end
                entry.target_guid=occupant
            else entry.empty=occupant==nil end
            if distance==3 and (not entry.target_guid or entry.shadow) then return fail("initial ricochet target missing",h) end
            entries[#entries+1]=entry
            if entry.stops_ricochet then break end
        end
        previous=h
    end
    if #entries==0 then return fail("ricochet trajectory outside map") end
    local rec=copy(d);rec.supply=nil;rec.fire_row=d.guid;rec.ranges=range;rec.printed_fire=values.medium;rec.firing_points=st.strength
    rec.artillery={source_guid=ammo.source_guid,supply=ammo.supply}
    rec.ricochet={trajectory=entries,values=values,distance_start=3,direction=rc.direction,evidence=rc.evidence}
    return {ok=true,shooter=rec,row={mode="printed"}}
end
function M.recipeWithArtillery(api,panel,spec)
    if not panel or type(spec)~="table" or type(spec.shooters)~="table" then return fail("title_fire_inputs_missing") end
    local infantry,guns={},{}
    for _,shooter in ipairs(spec.shooters) do
        local st=type(shooter)=="table" and panel:unitState(shooter.guid)
        if st and (st.arm or st.kind)=="artillery" then guns[#guns+1]=shooter else infantry[#infantry+1]=shooter end
    end
    if #guns==0 then return M.recipe(api,panel,spec) end
    local ordinary={}
    for k,v in pairs(spec) do ordinary[k]=v end
    ordinary.shooters=infantry
    local prepared=M.recipe(api,panel,ordinary)
    if not prepared.ok then return prepared end
    local out=prepared.spec
    -- 18.5 复核信息随阶段传下去：TTS 层据此要求异格合射的复核证据。
    out.coordination=spec.coordination
    local targets={}
    for _,target in ipairs(out.targets) do local st=panel:unitState(target.guid);targets[st.hex]=target.guid end
    local usedTargets,gunByGuid,allByGuid,infantryPrepared,ricochetHexes={},{},{},{},{}
    for _,shooter in ipairs(infantry) do
        if allByGuid[shooter.guid] then return fail("duplicate_shooter_declaration",shooter.guid) end
        allByGuid[shooter.guid]=shooter
        local leader=type(shooter.stack)=="table" and shooter.stack[1] or true
        if usedTargets[shooter.target_hex] and usedTargets[shooter.target_hex]~=leader then return fail("unresolved_mixed_artillery_target") end
        usedTargets[shooter.target_hex]=leader
    end
    for _,shooter in ipairs(out.shooters) do infantryPrepared[shooter.guid]=shooter end
    for _,d in ipairs(guns) do
        if allByGuid[d.guid] then return fail("duplicate_artillery_declaration",d.guid) end
        gunByGuid[d.guid]=d;allByGuid[d.guid]=d
    end
    for _,d in ipairs(guns) do
        local group=d.stack
        -- 18.5 第 1–3 项：异格合射由 d.coordinated 声明，列表首元素为锚点；
        -- 资格（目标与所有射手相邻／将领协调）由 TTS 层按地图邻接与实际将领事实复核。
        local coordinated=type(d.coordinated)=="table" and d.coordinated or nil
        if coordinated~=nil then
            local st=panel:unitState(d.guid)
            local member=false
            for _,id in ipairs(coordinated) do if id==d.guid then member=true end end
            if #coordinated<2 or type(group)=="table" or d.ricochet or not st or not member then
                return fail("cross_hex_artillery_declaration_invalid",d.guid)
            end
        end
        local leader=coordinated and coordinated[1] or type(group)=="table" and group[1] or d.guid
        if not targets[d.target_hex] or (usedTargets[d.target_hex] and usedTargets[d.target_hex]~=leader) then
            return fail("combined_artillery_fire_requires_18_5_resolver",d.guid)
        end
        if group~=nil then
            local st=panel:unitState(d.guid)
            if type(group)~="table" or #group<2 or d.stack_order_reviewed~=true or type(d.stack_evidence)~="string" or d.stack_evidence==""
                or d.ricochet or not st or st.formation~="line" then return fail("reviewed_short_artillery_stack_required",d.guid) end
            local map=spec.map or api.newTitleMap(spec.edge_review)
            local terrain=map and map.terrain(st.hex)
            if type(terrain)~="table" or terrain.terrain~="Clear" or (terrain.sub~=nil and terrain.sub~="") then return fail("artillery_stack_ordinary_terrain_required") end
            local chart=api.table("moscowa.stacking")
            local mixed=not gunByGuid[group[#group]]
            if mixed and (#group~=2 or group[1]~=d.guid or not infantryPrepared[group[2]]
                or not panel.adapter.coords.adjacent(st.hex,d.target_hex,panel.adapter.grid)) then
                return fail("adjacent_mixed_stack_top_gun_required")
            end
            local row=find(chart,function(r)return r.unit_type==(mixed and "步兵" or "炮兵^4")end)
            local cell=row and row.cells and row.cells["平地、耕地、城镇、果园、灌木"]
            local max=type(cell)=="string" and tonumber(cell:match(mixed and "或(%d+)点纵队" or "或(%d+)点架设炮兵"))
            if not proof(chart) or not max or not api.stacking then return fail("proofread_artillery_stack_capacity_missing") end
            local seen,units={},{}
            for _,guid in ipairs(group) do
                local u=panel:unitState(guid);local decl=allByGuid[guid]
                if seen[guid] or not u or not decl or type(decl.stack)~="table" or #decl.stack~=#group
                    or decl.stack_order_reviewed~=true or decl.stack_evidence~=d.stack_evidence
                    or u.hex~=st.hex or u.side~=st.side or u.formation~=st.formation or not equal(u.facing,st.facing)
                    or (gunByGuid[guid] and u.artillery_state~="deployed") or (not mixed and not gunByGuid[guid])
                    or u.state~="good" or decl.target_hex~=d.target_hex
                    or decl.facing~=d.facing or decl.direction~=d.direction or decl.ricochet then return fail("artillery_stack_declaration_mismatch",guid) end
                for n,id in ipairs(group) do if decl.stack[n]~=id then return fail("artillery_stack_order_conflict",guid) end end
                seen[guid]=true;local rec=copy(u);rec.id=guid;units[#units+1]=rec
            end
            if not seen[d.guid] then return fail("artillery_stack_missing_member",d.guid) end
            local checked=api.stacking.checkStack({units=units,terrain=terrain.terrain,chart={terrains={[terrain.terrain]={max_points=max}}}})
            if checked.status~="ok" then return fail("illegal_artillery_stack",checked) end
            if mixed then
                local inf=infantryPrepared[group[2]]
                local doc=api.table("anxxx.fire_value")
                local caprow=find(doc,function(row)return row.formation=="步兵横队(12.6.5)"end)
                local cap=caprow and type(caprow.value)=="string" and tonumber(caprow.value:match("^至多(%d+)点"))
                if not cap or cap<=st.strength then return fail("mixed_stack_infantry_firing_points_missing") end
                inf.firing_points=math.min(inf.firing_points,cap-st.strength)
                if inf.firing_points<=0 then return fail("mixed_stack_no_infantry_firing_points") end
            end
        end
        local preparedGun
        if d.ricochet then
            preparedGun=M.ricochetParticipant(api,panel,d,spec.map or api.newTitleMap(spec.edge_review),targets)
        else
            preparedGun=M.artilleryParticipant(api,panel,d)
        end
        if not preparedGun.ok then return preparedGun end
        local rec=preparedGun.shooter
        if rec.ricochet then
            for _,entry in ipairs(rec.ricochet.trajectory) do
                if entry.target_guid then
                    local seen=ricochetHexes[entry.hex]
                    -- 18.9.8：不同弹道可以在同一格交汇，该格会被各自攻击一次；
                    -- 同一条弹道内重复登记同一格仍属错误。
                    if seen and seen[d.guid] then
                        return fail("intersecting ricochet paths require combined ledger",entry.hex)
                    end
                    seen=seen or {}
                    seen[d.guid]=true
                    ricochetHexes[entry.hex]=seen
                end
            end
        else usedTargets[d.target_hex]=leader end
        out.shooters[#out.shooters+1]=rec
        out.inject.fire_value.rows[d.guid]=preparedGun.row
    end
    return {ok=true,spec=out}
end
-- Title table preparation for the ordinary assault bridge; the generic TTS
-- layer consumes the normalized data without naming this title's tables.
function M.assaultLookups(api,units)
    local combat=M.combat(api.table("anxxx.fire_combat"))
    local defense=M.defense(api.table("moscowa.fire_defense"))
    if not combat.ok then return combat end
    if not defense.ok then return defense end
    local values,maxTarget={},0
    for guid,unit in pairs(units) do
        local v=M.fireValue(api.table("moscowa.fire_effect"),api.table("anxxx.fire_value"),unit)
        if not v.ok then return v end
        values[guid]=v
        maxTarget=math.max(maxTarget,unit.strength)
    end
    local density=M.density(api.table("anxxx.fire_roll_mods"),maxTarget)
    if not density.ok then return density end
    return {ok=true,combat=combat,defense=defense,density=density,values=values}
end
-- 15.7.1: ordinary charging cavalry line, including the double-line
-- defense change above six points. This does not infer special terrain.
function M.cavalryDefense(api,unit,terrain)
    if not unit or (unit.arm or unit.kind)~="cavalry" or unit.formation~="line" or unit.state~="good"
        or type(unit.strength)~="number" or unit.strength>9 or type(terrain)~="table"
        or not terrainCols[terrain.terrain] or (terrain.sub~=nil and terrain.sub~="") then return fail("ordinary_cavalry_defense_missing") end
    local doc=api.table("moscowa.fire_defense")
    local label=terrainCols[terrain.terrain]
    local row=find(doc,function(r)return r.group=="骑兵" and r.formation==(unit.strength>6 and "纵队" or "横队")end)
    local value=row and tonumber(row.cells[label])
    if not value or value<=0 then return fail("proofread_cavalry_defense_missing") end
    return {ok=true,defense=value,terrain=terrain.terrain,formation=unit.strength>6 and "column" or "line"}
end
-- 12.9.6: one single-counter infantry square, no artillery or other
-- stack. Use the proofread title's square multiplier and the core
-- square firing cap/divisor, never the line row or printed fire.
function M.grandSquareFire(api,unit)
    local doc=api.table("moscowa.fire_effect")
    local values=api.table("anxxx.fire_value")
    if not proof(doc) or not proof(values) or not unit or (unit.arm or unit.kind)~="infantry"
        or unit.formation~="square" or unit.state~="good" or type(unit.strength)~="number" or unit.strength<3 then
        return fail("ordinary_grand_square_fire_required")
    end
    local r=find(doc,function(row)return row.group==unit.fire_group and row.unit==unit.fire_class end)
    local raw=r and r.cells and r.cells["方阵"]
    local mult=type(raw)=="string" and tonumber(raw:match("^x(%d+)$"))
    local caprow=find(values,function(row)return row.formation=="方阵(12.9.6)"end)
    local cap,divisor
    if caprow and type(caprow.value)=="string" then
        cap=tonumber(caprow.value:match("至多(%d+)点"));divisor=tonumber(caprow.value:match("/(%d+)$"))
    end
    if not mult or not cap or not divisor or divisor<=0 then return fail("proofread_square_fire_value_missing") end
    local points=math.min(cap,unit.strength)
    local combat=M.combat(api.table("anxxx.fire_combat"));if not combat.ok then return combat end
    return {ok=true,points=points,multiplier=mult,divisor=divisor,value=points*mult/divisor,combat=combat,rule="12.9.6"}
end

return M
