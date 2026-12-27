-- Read proofread title tables, never replace an unrecognised cell by zero.
local M = {}
local terrainRows = {Clear="平地",Brush="灌木",Forest="森林、沼泽^3",Marsh="森林、沼泽^3",
    Orchard="果园、耕地、城镇",Cultivated="果园、耕地、城镇",Village="果园、耕地、城镇",
    Church="教堂、水车^3,4",Water="莫斯科河、水库、大坝",
    road="道路^5",path="小路^5"}
local columns={infantry="步兵",cavalry="骑兵",artillery="炮兵",leader="将领",general="将领",
    skirmish_infantry="散兵状态、步兵连"}
local open={Clear=true,Brush=true,Orchard=true,Cultivated=true,Village=true}
-- 4.16：大多面堡、土垒、特殊建筑、沼泽、森林会把结阵单位强制变为通用阵型。
-- 其中土垒与大多面堡按格内属性与正面格边判定（尚未接入），这里先接按格地形
-- 就能判定的森林、沼泽与特殊建筑（4.10：博罗季诺、乌斯片斯科耶的教堂与水车）。
local generalOrder={Forest=true,Marsh=true,Church=true}
-- 4.11.2/4.15.2：只有森林与沼泽额外要求“结阵单位”，特殊建筑没有这条限制。
local formedRequired={Forest=true,Marsh=true}
-- 堆叠表按地形分列，不是每格都用平地域那一列。
local stackColumn={Clear="平地、耕地、城镇、果园、灌木",Brush="平地、耕地、城镇、果园、灌木",
    Orchard="平地、耕地、城镇、果园、灌木",Cultivated="平地、耕地、城镇、果园、灌木",
    Village="平地、耕地、城镇、果园、灌木",Forest="森林、沼泽",Marsh="森林、沼泽",
    Church="特殊建筑"}
local formationLabel={infantry="步兵",cavalry="骑兵",artillery="炮兵(18.2)"}
local function missing(reason) return {ok=false,kind="missing",reason=reason} end
-- 规则明确禁止的情形与“表里没有这一格”不同，前者按无效处理而不是待核。
local hardReject={title_general_order_terrain_requires_formed_unit=true,
    title_artillery_cannot_unlimber_in_terrain=true,
    title_artillery_terrain_requires_road=true,
    title_square_requires_unlimbered_artillery=true,
    title_artillery_general_order_stacking_required=true,
    title_terrain_not_permitted=true}
local function reject(reason)
    if hardReject[reason] then return {ok=false,kind="invalid",reason=reason} end
    return missing(reason)
end
function M.isGeneralOrderTerrain(terrain) return generalOrder[terrain]==true end
-- 12.2 阵型变换消耗表：步兵 1、炮兵 2、骑兵 3。
function M.formationChangeCost(api,arm)
    local label=formationLabel[arm]
    if not label or not api or type(api.table)~="function" then return nil end
    local doc=api.table("anxxx.formation_change_cost")
    if type(doc)~="table" or doc.status~="proofread" then return nil end
    local found
    for _,r in ipairs(doc.rows or {}) do
        if r.unit_type==label then
            if found then return nil end
            found=r
        end
    end
    local text=found and found.cost
    if type(text)~="string" then return nil end
    local n=text:match("^(%d+)")
    return n and tonumber(n) or nil
end
-- 12.2 / 12.3.7 / 12.6.4.3：主动变阵的 MP。骑兵多格横队与连纵队的原地 90° 互换由
-- core formation.changeCost 按"每格不超过 4 点"自动判成连半回旋（1MP），其余阵型按
-- 阵型改变消耗表（步兵 1、炮兵 2、骑兵 3）。
function M.formationChange(api,spec)
    if type(spec)~="table" then return missing("formation_change_spec_missing") end
    local rules=api and api.formation or nil
    if type(rules)~="table" or type(rules.changeCost)~="function" then
        return missing("formation_module_missing")
    end
    local doc=nil
    if api and type(api.table)=="function" then doc=api.table("anxxx.formation_change_cost") end
    if type(doc)~="table" or doc.status~="proofread" then
        return missing("formation_change_chart_missing")
    end
    local res=rules.changeCost({
        arm=spec.arm,from=spec.from,to=spec.to,
        cells=spec.cells,cells_from=spec.cells_from,cells_to=spec.cells_to,
        extend_cost_per_cell=spec.extend_cost_per_cell,
        extend_cost_total=spec.extend_cost_total,
        points=spec.points,
        involuntary=spec.involuntary==true,chart=doc,
    })
    if type(res)~="table" then return missing("formation_change_failed") end
    if res.status~="ok" then
        return {ok=false,kind=res.status,reason=res.reason,detail=res}
    end
    return {ok=true,cost=res.cost,reason=res.reason,quarter_turn=res.quarter_turn==true,
        from=res.from,to=res.to,cells_from=res.cells_from,cells_to=res.cells_to,
        formation_cost=res.formation_cost,extension_cost=res.extension_cost,
        road_column_exit=res.road_column_exit,
        rule=res.rule}
end
-- 12.3.4：延展或收缩一格的 MP。步兵在格的地形成本上 +1，骑兵就是地形成本。
function M.extensionCost(api,arm,terrain_cost)
    local rules=api and api.formation or nil
    if type(rules)~="table" or type(rules.extensionCost)~="function" then
        return missing("formation_module_missing")
    end
    local res=rules.extensionCost(arm,terrain_cost)
    if type(res)~="table" or res.status~="ok" then
        return {ok=false,reason=(type(res)=="table" and res.reason) or "extension_cost_failed"}
    end
    return {ok=true,cost=res.cost,rule=res.rule}
end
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
-- 作品条文明文禁止进入的格：专规 4.7 水库格（Reservoir/Mill，5 格）。
-- 盘面强行落子被拒、两格阵型另一格压水库格，都回这一份提示口径。
function M.entryDenied(api,map,hex)
    if type(map)~="table" or type(map.terrain)~="function" then return nil end
    local cell=map.terrain(hex)
    local terrain=type(cell)=="table" and cell.terrain or nil
    if terrain=="Reservoir/Mill" then
        return {rule="4.7",rule_set="专规",reason="title_terrain_not_permitted",
                message="水库格不能进入（专规 4.7）"}
    end
    return nil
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
-- 单步进入代价（不含堆叠）：地形表、坡、以及 12.7 通用阵型地形进出的变阵代价。
-- 返回 (cost, reason, edge, info)；reason 非空表示不可进入。
function M.stepCost(api,map,unit,from,to,opts)
    opts=opts or {}
    local toCell=map.terrain(to)
    local fromCell=map.terrain(from)
    if type(toCell)~="table" then return nil,"title_move_map_or_unit_missing" end
    local terrain=toCell.terrain
    -- 专规 4.7：任何单位不能进入水库格（水坝不视作桥，ZOI 也不能进入或跨过）。
    -- 5 个水库格在地图导出里码为 Reservoir/Mill（#166 维护者指定）；这是明文禁止，
    -- 不是「表里没填」，按无效处理而不是待核。
    if terrain=="Reservoir/Mill" then return nil,"title_terrain_not_permitted" end
    local inGO=type(fromCell)=="table" and generalOrder[fromCell.terrain]==true
    local outGO=generalOrder[terrain]==true
    if not open[terrain] and not outGO then return nil,"title_special_terrain_rules_required" end
    local arm=column(unit)
    if not arm then return nil,"title_unit_column_missing" end
    local edge=map.crossing(from,to)
    if not edge or not edge.known then return nil,"title_edge_review_pending" end
    -- 专规 4.6：溪与干河床对移动无影响，不额外加价也不拦；河流（含其上的桥）
    -- 与渡口的通行还要按 4.3–4.8 的专门条文结算，未接入前一律报缺，不按平地放过。
    if (edge.river or 0)>0 or (edge.ferry or 0)>0 then
        return nil,"title_water_crossing_rule_required"
    end
    local movement=api.table("moscowa.movement")
    local baseTerrain=terrain
    if formedRequired[terrain] then
        -- 4.11.2/4.15.2：森林与沼泽只收结阵单位（散兵、混乱、PGD 不得进入）。
        if unit.formation=="skirmish" or unit.state=="disorder" or unit.state=="pgd" then
            return nil,"title_general_order_terrain_requires_formed_unit"
        end
        -- 4.11.4/4.15.4：炮兵除经道路或小路外不得进入，且不得在格内架设。
        if arm=="artillery" then
            if unit.formation=="unlimbered" then return nil,"title_artillery_cannot_unlimber_in_terrain" end
            local byRoad=(edge.road or 0)>0
            local byPath=(edge.path or 0)>0
            -- 边上有道路或小路，就按专规“经道路或小路”进入处理，代价取道路/小路行。
            if not (byRoad or byPath) then
                return nil,"title_artillery_terrain_requires_road"
            end
            baseTerrain=byRoad and "road" or "path"
        end
    end
    local base=M.movementValue(movement,baseTerrain,arm)
    -- 移动表写 NP 是规则明确禁止进入（如 4.10 的骑兵与炮兵不得进入特殊建筑），
    -- 与“这一格没填”不同。
    if base=="NP" or base=="OT" then return nil,"title_terrain_not_permitted" end
    if type(base)~="number" then return nil,"title_movement_cell_missing" end
    local slopeExtra=0
    if (edge.slope or 0)>0 then
        if edge.uphill==edge.downhill then return nil,"title_slope_direction_missing" end
        local prefix=edge.slope==2 and "陡坡" or "斜坡"
        local color=edge.slope==2 and "黑色" or "棕色"
        local label=prefix..(edge.uphill and "上行" or "下行").."格子边（"..color.."）^6"
        slopeExtra=M.cell(movement,label,arm,true)
        if type(slopeExtra)~="number" then return nil,"title_slope_cost_missing_or_forbidden" end
    end
    -- 12.7.2：离开通用阵型地形必须同时付阵型变更代价。挂车炮兵不付。
    local change=0
    if inGO and not outGO and not (arm=="artillery" and unit.formation=="limbered") then
        change=M.formationChangeCost(api,arm)
        if type(change)~="number" then return nil,"title_formation_change_cost_missing" end
    end
    -- 12.6.4.2：多格横队同时压在两种地形上时，平移按所经过的最昂贵地形扣。
    -- 另一格由落子后的盘面给出（opts.cells_after）；没给就不猜、也不加价。
    if unit.formation == "line" and type(opts.cells_after) == "table" and #opts.cells_after >= 2 then
        for _, hx in ipairs(opts.cells_after) do
            if hx ~= to then
                local otherCell = map.terrain(hx)
                if type(otherCell) ~= "table" then return nil, "title_move_map_or_unit_missing" end
                -- 4.7：两格横队的另一格压在水库格上同样禁止（任何单位不能进入）。
                if otherCell.terrain == "Reservoir/Mill" then return nil, "title_terrain_not_permitted" end
                local otherBase = M.movementValue(movement, otherCell.terrain, arm)
                if otherBase == "NP" or otherBase == "OT" then return nil, "title_terrain_not_permitted" end
                if type(otherBase) ~= "number" then return nil, "title_movement_cell_missing" end
                if otherBase > base then base = otherBase end
            end
        end
    end
    -- 阵型附加 MP：与 core 的 move.stepCost 共用同一个 formation.movementSurcharge，
    -- 横队步兵/老近卫军 12.6.4、多格横队骑兵 12.6.4、方阵 12.9.2 都在这里出值。
    if type(api.formation) ~= "table" or type(api.formation.movementSurcharge) ~= "function" then
        return nil, "title_formation_module_missing"
    end
    local sc = api.formation.movementSurcharge({
        arm = arm, formation = unit.formation,
        cells = unit.cells or unit.cell_count or 1,
        old_guard = unit.old_guard == true,
    })
    if sc.status == "invalid" then return nil, "title_formation_surcharge_forbidden" end
    if sc.status ~= "ok" then return nil, "title_formation_surcharge_missing" end
    local surcharge = sc.surcharge_per_hex or 0
    return base+slopeExtra+change+surcharge,nil,edge,{terrain=terrain,baseTerrain=baseTerrain,arm=arm,surcharge=surcharge}
end
function M.context(api,step,unit,opts)
    opts=opts or {}
    local map=opts.map
    if type(unit)~="table" or not map or type(map.crossing)~="function" or type(map.terrain)~="function" then
        return missing("title_move_map_or_unit_missing")
    end
    -- 9.2.1 回旋：一步挪到斜对格时，盘面给的是经过中间格的两段。两段都要能走，
    -- 代价按两段累加（9.2.1 按"移动经过的最大距离"），地形与堆叠取最后落点那一格。
    local path=type(opts.path)=="table" and opts.path or nil
    local total,why,edge,info
    if path and #path>=2 then
        local sum=0
        local cur=step.from
        local failed=nil
        for _,nxt in ipairs(path) do
            local seg,segWhy,segEdge,segInfo=M.stepCost(api,map,unit,cur,nxt,opts)
            if not seg then failed=segWhy break end
            sum=sum+seg
            total=sum
            edge=segEdge
            info=segInfo
            cur=nxt
        end
        if failed then return reject(failed) end
    else
        total,why,edge,info=M.stepCost(api,map,unit,step.from,step.to,opts)
        if not total then return reject(why) end
    end
    local terrain=info.terrain
    local arm=info.arm
    if unit.formation=="march_column" then return missing("title_march_column_stacking_required") end
    local stacking=api.table("moscowa.stacking")
    if type(opts.existing_units)~="table" or type(opts.zones)~="table" or type(opts.enemy_combat_hexes)~="table" then
        return missing("title_occupancy_or_zones_missing")
    end
    local inf=row(stacking,"unit_type","步兵")
    local cav=row(stacking,"unit_type","骑兵")
    local art=row(stacking,"unit_type","炮兵^4")
    local key=stackColumn[terrain]
    if not key then return missing("title_stacking_terrain_column_missing") end
    local infText=inf and inf.cells and inf.cells[key]
    local cavText=cav and cav.cells and cav.cells[key]
    local artText=art and art.cells and art.cells[key]
    local function limits(text)
        if type(text)~="string" then return nil end
        local max=tonumber(text:match("或(%d+)点纵队")) or tonumber(text:match("或(%d+)点通用阵型"))
        local ski=tonumber(text:match("或(%d+)点散兵"))
        return max,ski
    end
    local artMax=artText and tonumber(artText:match("^(%d+)点牵引炮兵"))
    if artMax==nil then artMax=tonumber(artText and artText:match("或(%d+)点牵引炮兵")) end
    -- 森林与沼泽列对炮兵只写“禁止进入”加脚注（经道路或小路以道路纵队进入、
    -- 不得在格内架设），没有给出与他单位共格的数值，因此炮兵只能单独占一格。
    local artilleryAlone=formedRequired[terrain]==true
    local infMax,skiMax,cavMax,cavSki
    if artilleryAlone then
        infMax,skiMax=limits(infText)
        cavMax,cavSki=limits(cavText)
        if not artMax then
            local flatText=art and art.cells and art.cells[stackColumn.Clear]
            artMax=flatText and tonumber(flatText:match("^(%d+)点牵引炮兵"))
        end
    else
        infMax,skiMax=limits(infText)
        cavMax,cavSki=limits(cavText)
    end
    local all={unit}
    for _,u in ipairs(opts.existing_units) do all[#all+1]=u end
    local infantry,cavalry,artillery,skirmish,cavSkirmish,combat=0,0,0,0,0,0
    for _,u in ipairs(all) do
        local a=u.arm or u.kind
        if a=="infantry" then
            infantry=infantry+1; combat=combat+1
            if u.formation=="skirmish" then skirmish=skirmish+1
            elseif u.formation~="column" and u.formation~="line" and u.formation~="square" then return missing("title_infantry_formation_limit_required") end
        elseif a=="cavalry" then
            cavalry=cavalry+1; combat=combat+1
            if u.formation=="skirmish" then cavSkirmish=cavSkirmish+1
            elseif u.formation~="column" and u.formation~="line" and u.formation~="square"
                and u.formation~="cavalry_column" and u.formation~="march_column" then
                return missing("title_cavalry_formation_limit_required")
            end
        elseif a=="artillery" then
            artillery=artillery+1; combat=combat+1
            if u.formation~="limbered" and u.formation~="unlimbered" then return missing("title_artillery_formation_required") end
        elseif a~="leader" and a~="general" then return missing("title_other_arm_stacking_required") end
    end
    -- 堆叠表按兵种分行，没有一行同时给出骑兵与步兵/炮兵的混堆上限。
    if cavalry>0 and (infantry>0 or artillery>0) then return missing("title_cavalry_mixed_stack_required") end
    if skirmish>0 and (infantry~=skirmish or artillery>0 or cavalry>0) then return missing("title_mixed_skirmish_stack_required") end
    if cavSkirmish>0 and (cavalry~=cavSkirmish or infantry>0 or artillery>0) then return missing("title_mixed_skirmish_stack_required") end
    -- 12.9.3 注 / 12.9.4.2：方阵里的炮兵必须放列，挂车炮兵不得与方阵步兵同格。
    if infantry>0 and artillery>0 then
        local square=false
        for _,u in ipairs(all) do
            if (u.arm or u.kind)=="infantry" and u.formation=="square" then square=true end
        end
        if square then
            for _,u in ipairs(all) do
                if (u.arm or u.kind)=="artillery" and u.formation=="limbered" then
                    return reject("title_square_requires_unlimbered_artillery")
                end
            end
        end
    end
    -- 18.5.2：与步兵同格的炮兵 1 点视作 6 点步兵，上限仍取该地形步兵那一格。
    if artilleryAlone and artillery>0 and combat>1 then return reject("title_artillery_general_order_stacking_required") end
    local maxPoints,need
    if cavalry>0 then
        if cavSkirmish>0 then maxPoints=cavSki; need="title_stacking_skirmish_cell_missing"
        else maxPoints=cavMax; need="title_stacking_cell_missing" end
    elseif infantry>0 then
        if skirmish>0 then maxPoints=skiMax; need="title_stacking_skirmish_cell_missing"
        else maxPoints=infMax; need="title_stacking_cell_missing" end
    else
        maxPoints=artMax; need="title_stacking_artillery_cell_missing"
    end
    -- 只在实际用到的兵种缺格时报缺：特殊建筑列没有散兵值，散兵进该格仍属未定，
    -- 但普通步兵进该格不必因为缺一行散兵数据被一起挡住。
    if maxPoints==nil then return missing(need) end
    local limit={max_points=maxPoints}
    if combat==1 and infantry==1 and skirmish==0 then
        for _,u in ipairs(all) do if (u.arm or u.kind)=="infantry" and u.echelon=="regiment" then limit.max_battalions=1 end end
    end
    local cost={costs={[arm]={[terrain]=total}},edge_costs=function() return 0 end}
    return {map=map,chart=cost,zones=opts.zones,enemy_combat_hexes=opts.enemy_combat_hexes,
        stacking={existing_units=opts.existing_units,chart={terrains={[terrain]=limit}}},
        -- 12.6.7：多格横队的冲进资格由盘面给出，移动流程要原样带到计划里。
        impetus=opts.impetus,
        -- 9.2.1 回旋：盘面把一次回旋拆成经过中间格的两段，交给移动计划按两段计。
        path=opts.path,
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
    -- 专规 4.47：骑兵不得跨陡坡冲锋（常规坡按斜坡费用照常）。
    if edge.slope==2 then return missing("charge_steep_slope_forbidden_4_47") end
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
    -- 12.6.4：部署在多格横队的骑兵每进入另一个格子另付 +1 MP，冲锋同样照收。
    local sc=api.formation and api.formation.movementSurcharge
        and api.formation.movementSurcharge({arm="cavalry",formation=unit.formation,
            cells=unit.cells or unit.cell_count or 1,old_guard=unit.old_guard==true}) or nil
    if type(sc)~="table" or sc.status~="ok" then return missing("charge_formation_surcharge_missing") end
    cost=cost+(sc.surcharge_per_hex or 0)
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
-- 11.1 and 19.10.1: same-facing line cavalry, by destination terrain.
function M.grandLineCapacity(api,map,hex)
    local cell=map and map.terrain and map.terrain(hex)
    local key=type(cell)=="table" and stackColumn[cell.terrain]
    local cavalry=row(api.table("moscowa.stacking"),"unit_type","骑兵")
    local text=key and cavalry and cavalry.cells and cavalry.cells[key]
    local max=type(text)=="string" and text:find("横队") and tonumber(text:match("或(%d+)点纵队"))
    if not max then return missing("grand_line_capacity_unverified") end
    return {ok=true,max_points=max}
end

-- 12.9.5/19.7.4: combined point cap for one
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

-- 19.7.1 / 19.16.5 square formation chart converted from the proofread
-- title table into the injected cells shape used by core opportunity.
function M.squareFormationTable(api)
    local doc=api and type(api.table)=="function" and api.table("moscowa.square_formation")
    if type(doc)~="table" or doc.status~="proofread" or type(doc.rows)~="table" then
        return nil
    end
    local distanceLabel={["临格"]=1,["2格"]=2,["3格"]=3,["4格"]=4}
    local columns={{"形成方阵","square"},{"混乱","disorder"},{"大混乱","pgd"}}
    local cells={}
    for _,r in ipairs(doc.rows) do
        if type(r)=="table" and r.table=="square_dice" then
            local n=type(r.distance)=="string" and distanceLabel[r.distance] or nil
            local nat=type(r.nationality)=="string" and r.nationality or nil
            if not n or not nat or cells[nat] and cells[nat][n] then return nil end
            local ranges={}
            for _,col in ipairs(columns) do
                local raw=r[col[1]]
                if type(raw)=="string" and raw~="-" and raw~="" then
                    local a,b=raw:match("^(%d+)%-(%d+)$")
                    if not a then a=raw:match("^(%d+)$");b=a end
                    a,b=tonumber(a),tonumber(b)
                    if not a or not b then return nil end
                    ranges[#ranges+1]={kind=col[2],from=a,to=b}
                end
            end
            if #ranges==0 then return nil end
            cells[nat]=cells[nat] or {};cells[nat][n]=ranges
        end
    end
    if not cells["法国"] or not cells["俄国"] then return nil end
    return {id=doc.id or "moscowa.square_formation",version=doc.edition or doc.status,cells=cells}
end

-- 19.7.2：组成重整方阵表（通用通规表 anxxx.reformed_square）转为核心 reformedSquare 结构。
function M.reformedSquareTable(api)
    local doc=api and type(api.table)=="function" and api.table("anxxx.reformed_square")
    if type(doc)~="table" or doc.status~="proofread" or type(doc.rows)~="table" then
        return nil
    end
    local distanceLabel={["邻格"]=1,["2格"]=2,["3格"]=3,["4格"]=4}
    local failureLabel={["混乱"]="disorder",["PGD（溃败）"]="pgd"}
    local cells,road={},nil
    for _,r in ipairs(doc.rows) do
        if type(r)=="table" and r.table=="dice" then
            local n=type(r.distance)=="string" and distanceLabel[r.distance] or nil
            local raw=type(r.modifier)=="string" and r.modifier:match("^([+-]?%d+)$") or nil
            local modifier=raw and tonumber(raw) or nil
            local failure=type(r.failure)=="string" and failureLabel[r.failure] or nil
            if not n or not modifier or not failure or cells[n] then return nil end
            cells[n]={modifier=modifier,failure=failure}
        elseif type(r)=="table" and r.table=="modifier" then
            local raw=r.condition=="道路纵队的单位，每1个布置格" and type(r.modifier)=="string"
                and r.modifier:match("^([+-]?%d+)$") or nil
            local modifier=raw and tonumber(raw) or nil
            if not modifier or road~=nil then return nil end
            road=modifier
        else
            return nil
        end
    end
    for n=1,4 do if not cells[n] then return nil end end
    if road==nil then return nil end
    return {id=doc.id or "anxxx.reformed_square",version=doc.edition or doc.status,
        road_column_per_hex=road,cells=cells}
end

return M
