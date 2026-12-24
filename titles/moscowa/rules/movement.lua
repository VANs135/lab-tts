-- Read proofread title tables, never replace an unrecognised cell by zero.
local M = {}
local terrainRows = {Clear="平地",Brush="灌木",Forest="森林、沼泽^3",Marsh="森林、沼泽^3",
    Orchard="果园、耕地、城镇",Cultivated="果园、耕地、城镇",Village="果园、耕地、城镇",
    Church="教堂、水车^3,4",Water="莫斯科河、水库、大坝",
    road="道路^5",path="小路^5"}
local columns={infantry="步兵",cavalry="骑兵",artillery="炮兵",leader="将领",general="将领",
    skirmish_infantry="散兵状态、步兵连"}
local open={Clear=true,Brush=true,Orchard=true,Cultivated=true,Village=true}
local function missing(reason) return {ok=false,kind="missing",reason=reason} end
local function row(doc,key,value)
    if type(doc)~="table" or doc.status~="proofread" then return nil end
    local found
    for _,r in ipairs(doc.rows or {}) do
        if r[key]==value then if found then return nil end; found=r end
    end
    return found
end
local function parse(value,edge)
    if type(value)~="string" then return nil end
    local plain=value:gsub("%^%d[%d,]*$","")
    if plain=="NP" or plain=="OT" then return plain end
    if plain=="-" then if edge then return 0 end; return nil end
    local a,b=plain:match("^(%d+)/(%d+)$")
    if a and tonumber(b)>0 then return tonumber(a)/tonumber(b) end
    local n=plain:match("^%+?(%d+)$")
    return n and tonumber(n) or nil
end
function M.cell(doc,key,arm,edge)
    local r=row(doc,"terrain",key)
    local raw=r and r.cells and r.cells[columns[arm]]
    return parse(raw,edge),raw
end
function M.movementValue(doc,terrain,arm)
    local key=terrainRows[terrain]
    if not key then return nil end
    return M.cell(doc,key,arm,false)
end
local function column(unit)
    local arm=unit.arm or unit.kind
    if arm=="infantry" and unit.formation=="skirmish" then
        -- Only explicitly identified skirmishing companies use this column.
        if unit.echelon~="company" then return nil end
        return "skirmish_infantry"
    end
    return columns[arm] and arm or nil
end
function M.context(api,step,unit,opts)
    opts=opts or {}
    local map=opts.map
    if type(unit)~="table" or not map or type(map.crossing)~="function" or type(map.terrain)~="function" then
        return missing("title_move_map_or_unit_missing")
    end
    local to=map.terrain(step.to)
    local terrain=type(to)=="table" and to.terrain or to
    -- The special-terrain rows have compulsory formation changes, conditional
    -- road passage, or fortification-facing constraints. Do not simplify them.
    if not open[terrain] then return missing("title_special_terrain_rules_required") end
    local edge=map.crossing(step.from,step.to)
    if not edge or not edge.known then return missing("title_edge_review_pending") end
    if (edge.river or 0)>0 or (edge.stream or 0)>0 or (edge.bridge or 0)>0 or (edge.ferry or 0)>0 then
        return missing("title_water_crossing_rule_required")
    end
    local arm=column(unit)
    if not arm then return missing("title_unit_column_missing") end
    if unit.formation=="march_column" then return missing("title_march_column_stacking_required") end
    local movement=api.table("moscowa.movement")
    local stacking=api.table("moscowa.stacking")
    local base=M.movementValue(movement,terrain,arm)
    if type(base)~="number" then return missing("title_movement_cell_missing") end
    local extra=0
    if (edge.slope or 0)>0 then
        if edge.uphill==edge.downhill then return missing("title_slope_direction_missing") end
        local prefix=edge.slope==2 and "陡坡" or "斜坡"
        local color=edge.slope==2 and "黑色" or "棕色"
        local label=prefix..(edge.uphill and "上行" or "下行").."格子边（"..color.."）^6"
        extra=M.cell(movement,label,arm,true)
        if type(extra)~="number" then return missing("title_slope_cost_missing_or_forbidden") end
    end
    if type(opts.existing_units)~="table" or type(opts.zones)~="table" or type(opts.enemy_combat_hexes)~="table" then
        return missing("title_occupancy_or_zones_missing")
    end
    local inf=row(stacking,"unit_type","步兵")
    local art=row(stacking,"unit_type","炮兵^4")
    local key="平地、耕地、城镇、果园、灌木"
    local infText=inf and inf.cells and inf.cells[key]
    local artText=art and art.cells and art.cells[key]
    local infMax=infText and tonumber(infText:match("或(%d+)点纵队"))
    local skiMax=infText and tonumber(infText:match("或(%d+)点散兵"))
    local artMax=artText and tonumber(artText:match("^(%d+)点牵引炮兵"))
    if not infMax or not skiMax or not artMax then return missing("title_stacking_cell_missing") end
    local all={unit}
    for _,u in ipairs(opts.existing_units) do all[#all+1]=u end
    local infantry,artillery,skirmish,combat=0,0,0,0
    for _,u in ipairs(all) do
        local a=u.arm or u.kind
        if a=="infantry" then
            infantry=infantry+1; combat=combat+1
            if u.formation=="skirmish" then skirmish=skirmish+1
            elseif u.formation~="column" and u.formation~="line" and u.formation~="square" then return missing("title_infantry_formation_limit_required") end
        elseif a=="artillery" then
            artillery=artillery+1; combat=combat+1
            if u.formation~="limbered" and u.formation~="unlimbered" then return missing("title_artillery_formation_required") end
        elseif a~="leader" and a~="general" then return missing("title_other_arm_stacking_required") end
    end
    if skirmish>0 and (infantry~=skirmish or artillery>0) then return missing("title_mixed_skirmish_stack_required") end
    if infantry>0 and artillery>0 then return missing("title_mixed_artillery_stack_required") end
    local limit={max_points=infantry>0 and (skirmish>0 and skiMax or infMax) or artMax}
    if combat==1 and infantry==1 and skirmish==0 then
        for _,u in ipairs(all) do if (u.arm or u.kind)=="infantry" and u.echelon=="regiment" then limit.max_battalions=1 end end
    end
    local cost={costs={[arm]={[terrain]=base}},edge_costs=function() return extra end}
    return {map=map,chart=cost,zones=opts.zones,enemy_combat_hexes=opts.enemy_combat_hexes,
        stacking={existing_units=opts.existing_units,chart={terrains={[terrain]=limit}}},
        approval=opts.approval,resolution=opts.resolution}
end
-- Ordinary nonvoluntary infantry path search checks all candidate edges,
-- without treating missing water/special terrain as a legal zero-cost edge.
function M.retreatContext(api,map,unit,opts)
    opts=opts or {}
    local arm=type(unit)=="table" and (unit.arm or unit.kind)
    if (arm~="infantry" and arm~="cavalry" and arm~="artillery") or not map
        or type(map.neighbour)~="function" or type(map.exists)~="function"
        or type(map.crossing)~="function" or type(map.terrain)~="function" then
        return missing("retreat_map_or_unit_missing")
    end
    local doc=api.table("moscowa.movement")
    local costs={}
    for terrain in pairs(terrainRows) do
        if terrain~="road" and terrain~="path" and terrain~="Water" then
            local n=M.movementValue(doc,terrain,arm)
            if type(n)=="number" then costs[terrain]=n end
        end
    end
    for terrain in pairs(open) do
        if type(costs[terrain])~="number" then return missing("retreat_movement_cell_missing") end
    end
    local coverOk=opts.cover_ok==true
    local wrapped={sides=map.sides,neighbour=map.neighbour,exists=map.exists,terrain=map.terrain}
    function wrapped.crossing(a,b)
        local edge=map.crossing(a,b)
        local to=map.terrain(b)
        local terrain=type(to)=="table" and to.terrain or to
        local allowed=open[terrain] or (coverOk and type(costs[terrain])=="number")
        if not edge or not edge.known or not allowed or (not coverOk and type(to)=="table" and to.sub~=nil and to.sub~="")
            or edge.river~=0 or edge.stream~=0 or edge.bridge~=0 or edge.ferry~=0
            or type(edge.slope)~="number" or (edge.slope>0 and edge.uphill==edge.downhill) then
            return {known=false,reason="retreat_edge_or_special_terrain_unverified"}
        end
        return edge
    end
    local function edgeCost(_,info)
        if (info.slope or 0)==0 then return 0 end
        local prefix=info.slope==2 and "陡坡" or "斜坡"
        local color=info.slope==2 and "黑色" or "棕色"
        local label=prefix..(info.uphill and "上行" or "下行").."格子边（"..color.."）^6"
        return M.cell(doc,label,arm,true)
    end
    return {ok=true,map=wrapped,chart={costs={[arm]=costs},edge_costs=edgeCost}}
end
-- Ordinary single-counter charge: verified clear terrain and edge only.
-- The cavalry core accepts integral MP; special terrain stays unresolved.
function M.chargeStep(api,map,unit,from,to)
    if not map or type(map.terrain)~="function" or type(map.crossing)~="function"
        or not unit or (unit.arm or unit.kind)~="cavalry" or unit.formation~="line" then
        return missing("ordinary_cavalry_charge_map_or_unit_missing")
    end
    local terrain=map.terrain(to)
    if type(terrain)~="table" or terrain.terrain~="Clear" or (terrain.sub~=nil and terrain.sub~="") then
        return missing("charge_special_terrain_requires_rule")
    end
    local edge=map.crossing(from,to)
    if not edge or not edge.known or edge.river~=0 or edge.stream~=0 or edge.bridge~=0 or edge.ferry~=0
        or type(edge.slope)~="number" or edge.slope<0 or edge.slope>2 then return missing("charge_edge_unverified") end
    local doc=api.table("moscowa.movement")
    local base=M.movementValue(doc,"Clear","cavalry")
    if type(base)~="number" then return missing("charge_movement_cell_missing") end
    local extra=0
    if edge.slope>0 then
        if edge.uphill==edge.downhill then return missing("charge_slope_direction_missing") end
        local prefix=edge.slope==2 and "陡坡" or "斜坡"
        local color=edge.slope==2 and "黑色" or "棕色"
        extra=M.cell(doc,prefix..(edge.uphill and "上行" or "下行").."格子边（"..color.."）^6","cavalry",true)
        if type(extra)~="number" then return missing("charge_slope_cost_missing") end
    end
    local cost=base+extra
    if cost%1~=0 or cost<=0 then return missing("charge_integral_mp_required") end
    return {ok=true,cost=cost}
end
-- 19.2.5 / 19.16.4.4: a proofread NP cell, with a confirmed
-- absence of the road/path passage exceptions, stops that part.
-- Unknown terrain or crossing is not a legal stop and must stay pending.
function M.grandChargeEntry(api,map,unit,from,to)
    if map and type(map.terrain)=="function" and type(map.crossing)=="function" then
        local terrain=map.terrain(to);local edge=map.crossing(from,to)
        if type(terrain)=="table" and (terrain.sub==nil or terrain.sub=="") and edge and edge.known
            and edge.road==0 and edge.path==0 and edge.river==0 and edge.stream==0 and edge.bridge==0 and edge.ferry==0 then
            local value,raw=M.movementValue(api.table("moscowa.movement"),terrain.terrain,"cavalry")
            if value=="NP" then return {ok=true,blocked=true,reason="verified_no_entry",terrain=terrain.terrain,entry=raw} end
            -- Title forest/marsh clauses require general formation.
            -- Only known flat, roadless entry for this cut; the printed
            -- movement cost is charged before involuntary charge-end.
            if (terrain.terrain=="Forest" or terrain.terrain=="Marsh") and edge.slope==0
                and type(value)=="number" and value>0 and value%1==0 then
                return {ok=true,cost=value,general_formation=true,terrain=terrain.terrain,entry=raw,rule="19.2.4"}
            end
        end
    end
    return M.chargeStep(api,map,unit,from,to)
end
-- Title rule 5.3.8 identifies the four special cavalry officers.
-- Match the stable roster key, not an unverified printed name or GUID.
-- 19.16.2 uses the actual morale-check modifier, never cavalry melee bonus.
-- 13.1.6/19.16.1: a special officer can use a reviewed clear flat
-- adjacent hex to maintain the grand charge's command range. Other terrain
-- or edge types stay pending instead of borrowing the cavalry's MP cost.
function M.grandChargeOfficerStep(api,map,from,to)
    if map.exists and not map.exists(to) then return missing("grand_officer_destination_not_verified") end
    local terrain=map.terrain(to)
    local edge=map.crossing(from,to)
    if type(terrain)~="table" or terrain.terrain~="Clear" or terrain.sub and terrain.sub~=""
        or not edge or edge.known~=true or edge.slope~=0 or edge.river~=0 or edge.stream~=0
        or edge.bridge~=0 or edge.ferry~=0 then return missing("grand_officer_clear_flat_crossing_not_verified") end
    local cost=M.movementValue(api.table("moscowa.movement"),"Clear","leader")
    if type(cost)~="number" or cost<=0 then return missing("grand_officer_movement_cell_missing") end
    return {ok=true,cost=cost}
end
function M.grandChargeLeader(api,unitId)
    local officers={["mos-FR-1906eaf1d65d"]=true,["mos-FR-5ca077f0a9fc"]=true,
        ["mos-FR-bb6482beedde"]=true,["mos-FR-80938762aa71"]=true}
    if not officers[unitId] then return missing("grand_charge_special_leader_not_listed") end
    local units=api.csv("units/units.csv")
    if not units or type(units.rows)~="table" then return missing("grand_charge_leader_roster_missing") end
    local found
    for _,row in ipairs(units.rows) do if row.unitId==unitId then
        if found then return missing("grand_charge_leader_roster_duplicate") end
        found=row
    end end
    local mp=found and tonumber(found.mp);local morale=found and tonumber(found.moraleCheckMod)
    if not found or found.kind~="将领" or not mp or mp<=0 or not morale then return missing("grand_charge_leader_values_missing") end
    return {ok=true,unitId=unitId,side=found.side,printed_movement=mp,morale_check_modifier=morale,
        cavalry_melee_modifier=0,rule="5.3.8/19.16.2"}
end
-- The source recall chart separates national contingents and guard modifiers.
-- A single counter has no stacked leader. Require reviewed identity rather
-- than infer it merely from the owning player's side.
function M.recallTable(api,rider,spec)
    if type(rider.nationality)~="string" or rider.nationality=="" or spec.nationality~=rider.nationality or type(spec.guard)~="boolean" then return nil end
    local group=({["法国"]="法国及其盟友（除了萨克森）",["萨克森"]="萨克森",["俄罗斯"]="俄罗斯",["俄国"]="俄罗斯"})[rider.nationality]
    if not group or spec.recall_group~=group then return nil end
    local doc=api.table("moscowa.cavalry_recall")
    if type(doc)~="table" or doc.status~="proofread" or type(doc.rows)~="table" then return nil end
    local low,high,modifier
    for _,row in ipairs(doc.rows) do
        if row.table=="success_range" and row.nationality==group then
            if low then return nil end
            local a,b=tostring(row.range):match("^(%d)%-(%d)$");low,high=tonumber(a),tonumber(b)
        elseif row.table=="modifier" and row.condition=="如果是近卫骑兵单位^1" then modifier=tonumber(row.modifier) end
    end
    if not low or not high or not modifier then return nil end
    local rows={}
    for die=1,6 do
        local effective=math.max(1,die+(spec.guard and modifier or 0))
        rows[die]={success=effective>=low and effective<=high}
    end
    return {id=doc.id,rows=rows}
end
-- 6.12 applies the 30-year general caisson resupply rule 18.14.3.2.
-- Overnight and other scenario-specific exceptions must be reviewed separately.
function M.caissonResupplyRule(spec)
    if spec.edition~="30_year" or spec.ordinary_resupply~=true then return nil end
    return {rule="6.12 / 18.14.3.2",success_dice={5,6}}
end
-- 4.17 identifies supply stations by named roads, not coordinate IDs. Until
-- their map data is reviewed, require explicit station/corps confirmation.
function M.caissonReturnRule(unit,spec,map)
    if not unit or type(unit.corps)~="string" or unit.corps=="" or spec.station_corps~=unit.corps or spec.station_side~=unit.side
        or spec.station_verified~=true or type(spec.imperial_guard)~="boolean" or type(unit.nationality)~="string" or unit.nationality==""
        or not map or type(map.exists)~="function" or not map.exists(spec.station_hex) or type(map.terrain)~="function" then return nil end
    local terrain=map.terrain(spec.station_hex)
    if type(terrain)~="table" or terrain.terrain~="Clear" or (terrain.sub~=nil and terrain.sub~="") then return nil end
    if spec.imperial_guard and unit.nationality~="FR" and unit.nationality~="法国" then return nil end
    return {rule="4.17 / 6.12 / 18.14.1 / 18.14.3.2",capacity=spec.imperial_guard and 16 or 12}
end
function M.displacementStackChart(api,terrainName,units)
    local doc=api.table("moscowa.stacking")
    -- Proofread special-building column: any one battalion OR six
    -- general-formation infantry points. Disorder retains its old formation
    -- on entry (12.7); the same physical stacking limit still applies.
    if terrainName=="Church" then
        if type(doc)~="table" or doc.status~="proofread" then return nil end
        for _,u in ipairs(units) do
            if (u.arm or u.kind)~="infantry" or (u.formation~="general" and u.state~="disorder") then return nil end
        end
        for _,row in ipairs(doc.rows or {}) do
            if row.unit_type=="步兵" then
                local cell=row.cells and row.cells["特殊建筑"]
                local n=type(cell)=="string" and tonumber(cell:match("^任意1个营或(%d+)点通用阵型%^7$"))
                if n then return {terrains={[terrainName]={max_points=n,max_battalions=1}}} end
            end
        end
        return nil
    end
    local key=(terrainName=="Clear" or terrainName=="Brush" or terrainName=="Orchard"
        or terrainName=="Cultivated" or terrainName=="Village") and "平地、耕地、城镇、果园、灌木"
        or ((terrainName=="Forest" or terrainName=="Marsh") and "森林、沼泽" or nil)
    if not key or type(doc)~="table" or doc.status~="proofread" then return nil end
    local function cellText(prefix)
        for _,r in ipairs(doc.rows or {}) do
            if type(r.unit_type)=="string" and r.unit_type:sub(1,#prefix)==prefix then
                return r.cells and r.cells[key]
            end
        end
        return nil
    end
    local infText,cavText,artText=cellText("步兵"),cellText("骑兵"),cellText("炮兵")
    local infMax=infText and tonumber(infText:match("或(%d+)点纵队")) or nil
    local skiMax=infText and tonumber(infText:match("或(%d+)点散兵")) or nil
    local cavMax=cavText and tonumber(cavText:match("或(%d+)点纵队")) or nil
    local cavSkiMax=cavText and tonumber(cavText:match("或(%d+)点散兵")) or nil
    local artMax=artText and tonumber(artText:match("^(%d+)点牵引炮兵")) or nil
    if not infMax or not skiMax or not cavMax or not cavSkiMax or not artMax then return nil end
    local hasInfantry,hasCavalry,hasArtillery=false,false,false
    for _,u in ipairs(units) do
        local arm=u.arm or u.kind
        if arm=="infantry" then hasInfantry=true
        elseif arm=="cavalry" then hasCavalry=true
        elseif arm=="artillery" then hasArtillery=true end
    end
    if hasCavalry then
        return {terrains={[terrainName]={max_points=cavMax,max_battalions=1}}}
    elseif hasInfantry then
        local allSkirmish=true
        for _,u in ipairs(units) do
            if (u.arm or u.kind)=="infantry" and u.formation~="skirmish" then allSkirmish=false end
        end
        return {terrains={[terrainName]={max_points=allSkirmish and skiMax or infMax,max_battalions=1}}}
    elseif hasArtillery then
        return {terrains={[terrainName]={max_points=artMax}}}
    end
    return {terrains={[terrainName]={max_points=math.max(infMax,cavMax),max_battalions=1}}}
end
-- 12.9.5/19.7.4: ordinary clear-hex combined point cap for a single
-- infantry square and one crossing cavalry counter. Both title cells
-- must agree; never import an inferred capacity.
function M.grandSquareCapacity(api)
    local doc=api.table("moscowa.stacking")
    local a=row(doc,"unit_type","步兵");local b=row(doc,"unit_type","骑兵")
    local key="平地、耕地、城镇、果园、灌木"
    local av=a and a.cells and a.cells[key];local bv=b and b.cells and b.cells[key]
    local x=type(av)=="string" and tonumber(av:match("或(%d+)点纵队"))
    local y=type(bv)=="string" and tonumber(bv:match("或(%d+)点纵队"))
    if not x or x~=y then return missing("proofread_grand_square_capacity_missing") end
    return {ok=true,max_points=x,rule="12.9.5"}
end

return M
