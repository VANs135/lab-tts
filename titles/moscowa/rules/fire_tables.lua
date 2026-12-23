-- Title-specific verified-data adapter for the ordinary single-counter infantry
-- fire slice. Class/terrain identity must be available; never infer them from names.
local M={}
local function fail(reason,detail)return {ok=false,reason=reason,detail=detail} end
local function copy(v)
    if type(v)~="table" then return v end
    local t={};for k,x in pairs(v)do t[k]=copy(x)end;return t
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
    local rows={["infantry|line"]={cells={}},["infantry|column"]={cells={}}}
    for code,label in pairs(terrainCols)do
        local l,c=tonumber(line.cells[label]),tonumber(col.cells[label])
        if not l or not c or l<1 or c<1 then return fail("ordinary_fire_defense_missing",code)end
        for _,facing in ipairs({"front","flank","rear"})do
            rows["infantry|line"].cells[code.."|"..facing]={defense=(facing=="flank" and code~="Village") and c or l}
            rows["infantry|column"].cells[code.."|"..facing]={defense=c}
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
function M.fireValue(doc,valueDoc,unit)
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
        return {ok=true,row={mode="multiplier",multiplier=multiplier},firing_points=math.min(cap,unit.strength)}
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
    for _,t in ipairs(spec.targets)do
        local st=panel:unitState(t.guid)
        if not st or st.state~="good"or not formations[st.formation]or st.in_assault~=false or st.assault_target~=false then
            return fail("title_target_state_or_assault_status_missing",t.guid)end
        local terrain=map.terrain(st.hex)
        if type(terrain)~="table"or not terrainCols[terrain.terrain]or (terrain.sub~=nil and terrain.sub~="")then
            return fail("title_special_terrain_fire_required",t.guid)end
        if not defense.rows["infantry|"..st.formation]then return fail("title_formation_defense_missing",t.guid)end
        if type(st.strength)~="number"then return fail("target_strength_missing",t.guid)end
        maxTarget=math.max(maxTarget,st.strength)
        out.targets[#out.targets+1]={guid=t.guid,terrain=terrain.terrain,facing=t.facing}
    end
    local values={id="moscowa.fire_effect",version="proofread",rows={}}
    for _,d in ipairs(spec.shooters)do
        local st=panel:unitState(d.guid)
        if not st or st.in_assault~=false or st.assault_target~=false then return fail("title_shooter_assault_status_missing",d.guid)end
        local v=M.fireValue(api.table("moscowa.fire_effect"),api.table("anxxx.fire_value"),st)
        if not v.ok then return v end
        local rec=copy(d)
        rec.fire_row=d.guid; rec.firing_points=v.firing_points;rec.printed_fire=v.printed_fire
        rec.ranges={short=1}
        values.rows[d.guid]=v.row
        out.shooters[#out.shooters+1]=rec
    end
    local density=M.density(api.table("anxxx.fire_roll_mods"),maxTarget)
    if not density.ok then return density end
    out.inject={fire_table=combat,fire_defense=defense,fire_value=values,density=density}
    return {ok=true,spec=out}
end
return M
