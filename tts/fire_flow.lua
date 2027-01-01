-- Simultaneous infantry fire bridge. Unit state comes from the panel/adapter;
-- caller supplies selected target, relative arc, reviewed lookup tables and dice.
-- Store a typed data-only recipe, not Lua functions or aliased phase internals.
local M={}
local function copy(v)
    if type(v)~="table" then return v end
    local t={}; for k,x in pairs(v) do t[k]=copy(x) end; return t
end
local function equal(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~="table" then return a==b end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local function fail(reason,detail)
    return {ok=false,reason=reason,detail=detail}
end
local function pack(v,seen)
    local t=type(v)
    if t=="string" or t=="number" or t=="boolean" then return {scalar=v} end
    assert(t=="table","fire input must be data-only")
    seen=seen or {}; assert(not seen[v],"cyclic fire input"); seen[v]=true
    local items={}
    for k,x in pairs(v) do
        assert(type(k)=="number" or type(k)=="string","invalid fire input key")
        items[#items+1]={key=k,value=pack(x,seen)}
    end
    seen[v]=nil
    return {items=items}
end
local function unpackValue(p)
    if p.items==nil then return p.scalar end
    local out={}
    for _,entry in ipairs(p.items) do out[entry.key]=unpackValue(entry.value) end
    return out
end
local function nonempty(s) return type(s)=="string" and s~="" end
local function current(panel)
    return panel and panel.fireBatch
end
local function validUnit(st)
    return type(st)=="table" and (st.arm or st.kind)=="infantry" and not st.multi_hex
        and (not st.cells or (type(st.cells)=="table" and #st.cells<=1)) and nonempty(st.hex) and nonempty(st.side)
        and nonempty(st.formation) and type(st.strength)=="number" and st.strength>0
        and (st.points==nil or st.points==st.strength)
end
local function caliberOf(st)
    if type(st)~="table" then return nil end
    if type(st.caliber)=="string" and st.caliber~="" then return st.caliber end
    if type(st.caliber)=="number" then return tostring(st.caliber) end
    local maxRange=tonumber(st.max_range or st.maxRange)
    if maxRange then return tostring(maxRange) end
    return nil
end
local function validGun(st)
    return type(st)=="table" and (st.arm or st.kind)=="artillery" and st.artillery_state=="deployed"
        and st.state=="good" and not st.multi_hex and (not st.cells or (type(st.cells)=="table" and #st.cells<=1)) and nonempty(st.hex)
        and nonempty(st.side) and nonempty(st.formation) and type(st.strength)=="number" and st.strength>0
        and st.points==st.strength and nonempty(st.nationality) and caliberOf(st)~=nil
end
-- 多格单位当受击方：12.6.5.1 的"以相应格内部分兵力"只约束射手，受击方按整单位结算；
-- 12.8.4 道路纵队的射击防御同纵队。多格单位的 cells 有多格，被射击的格（防御行、地形、
-- 朝向、射界都以该格为准）必须由玩家在 t.aimed_hex 指明，不替玩家猜。
local function multiCellTarget(st)
    return type(st)=="table" and (st.arm or st.kind)=="infantry"
        and type(st.cells)=="table" and #st.cells>1
        and nonempty(st.hex) and nonempty(st.side) and nonempty(st.formation)
        and type(st.strength)=="number" and st.strength>0
        and (st.points==nil or st.points==st.strength)
end
-- 受击方可接受的状态：单格（含方阵）或多格（横队 / 道路纵队）。
local function targetState(st)
    return validUnit(st) or multiCellTarget(st)
end
-- 被射击的格：单格单位就是 st.hex；多格单位必须是 cells 里的一格。
local function aimedHex(st, t)
    local aim = type(t)=="table" and t.aimed_hex or nil
    if type(aim) ~= "string" or aim == "" then return st.hex, true end
    for _, h in ipairs(st.cells or {}) do if h == aim then return aim, true end end
    return nil, false
end
-- 12.6.5 / 12.6.5.1：多格横队的步兵单位可以射击，用的是各格那部分兵力。
-- 只放横队：道路纵队 12.8.4 严禁射击（roadColumn 另判），方阵本来就是单格。
local function multiCellShooter(st)
    return type(st)=="table" and (st.arm or st.kind)=="infantry" and st.formation=="line"
        and type(st.cells)=="table" and #st.cells>1
        and nonempty(st.hex) and nonempty(st.side)
        and type(st.strength)=="number" and st.strength>0
        and (st.points==nil or st.points==st.strength)
end
-- 本次射击用哪一格：多格横队可给 d.firing_hex；不给就是整单位一起打同一目标（两格合射）。
-- 第三个返回值表示"这一发用的是非主格"，用来把声明键分开。
local function firingHex(st, d)
    local hex = type(d)=="table" and d.firing_hex or nil
    if type(hex) ~= "string" or hex == "" then return st.hex, true, false end
    for _, h in ipairs(st.cells or {}) do
        if h == hex then return hex, true, hex ~= st.hex end
    end
    return nil, false, false
end
-- 一次射击的声明：分格射击时按 guid@格 取，其余按 guid。
local function shotDeclared(batch, shot)
    local hex = shot and shot.firing_hex
    if type(hex)=="string" and hex~="" then
        local hit = batch.declared[shot.guid.."@"..hex]
        if hit then return hit end
    end
    return batch.declared[shot.guid]
end
-- 12.8.4：道路纵队的单位不能射击、不能突击或冲锋。这条只管射手；同一单位作为
-- 受击方完全合法（后半句「射击防御同纵队」），所以不能塞进 validUnit/validGun，
-- 那两个判据也用于受击方与战后幸存单位的复核。
local function roadColumn(st)
    return type(st)=="table" and st.formation=="march_column"
end
-- 11.1.5/18.10.4: displacement can move displaced infantry, cavalry,
-- limbered/unlimbered artillery (including PGD guns awaiting elimination),
-- and multi-hex formations. Keep the binding requirements, but do not reject
-- the legitimate PGD/disorder state before the rule dispatcher sees it.
local function validDisplacementState(st)
    local arm=type(st)=="table" and (st.arm or st.kind)
    return (arm=="infantry" or arm=="cavalry" or arm=="artillery")
        and nonempty(st.hex) and nonempty(st.side) and nonempty(st.formation)
        and type(st.strength)=="number" and st.strength>=0 and st.removed~=true
        and (st.points==nil or st.points==st.strength)
        and (arm~="artillery" or st.artillery_state~=nil or st.formation=="limbered" or st.formation=="unlimbered")
end
-- 18.5.1：射击格里站着协调射击的将领是合法的；将领不参射、不占射击名额，
-- 所以堆叠绑定只看参射单位，遇到将领放行。
local function leaderInStack(panel,guid)
    local st=panel.units and panel.units[guid]
    local arm=st and (st.arm or st.kind)
    return arm=="leader" or arm=="general"
end
local function singleBound(panel,guid,st)
    local positions=panel.adapter and panel.adapter.positions
    if type(positions)~="table" or positions[guid]~=st.hex then return false end
    for other,h in pairs(positions) do
        if other~=guid and h==st.hex and not leaderInStack(panel,other) then return false end
    end
    return true
end
local function groupBound(panel,guids,hex)
    local positions=panel.adapter and panel.adapter.positions
    if type(positions)~="table" then return false end
    local seen={}
    for _,guid in ipairs(guids) do
        if seen[guid] or positions[guid]~=hex then return false end
        seen[guid]=true
    end
    for guid,h in pairs(positions) do
        if h==hex and not seen[guid] and not leaderInStack(panel,guid) then return false end
    end
    return true
end
local function includes(list,guid)
    for _,id in ipairs(list or {}) do if id==guid then return true end end
    return false
end
local function unchanged(panel,batch)
    if batch.positionSnapshot and not equal(batch.positionSnapshot,panel.adapter.positions) then return false,"trajectory_occupancy" end
    for guid,st in pairs(batch.expected) do
        if not equal(panel:unitState(guid),st) or not groupBound(panel,(batch.bindingGroups or {})[guid] or {guid},st.hex) then return false,guid end
    end
    return true
end
-- A batch cannot disappear into history while required rule consequences remain.
-- Empty shift records are emitted by the shooting core for ordinary losses.
local function outstanding(batch)
    local follow=batch.final and batch.final.followups
    if not follow then return true end
    local eliminated=batch.eliminations or {}
    for _,guid in ipairs(batch.final.elimination_required or {}) do if not eliminated[guid] then return true end end
    for _,guid in ipairs(batch.final.ammo_exhausted or {}) do
        local st=batch.expected[guid]
        if st and (st.arm or st.kind)=="caisson" and not (batch.ammoRetired and batch.ammoRetired[guid]) then return true end
    end
    for _,check in ipairs(follow.morale or {}) do
        local allGone=#(check.check_units or {})>0
        for _,guid in ipairs(check.check_units or {}) do if not eliminated[guid] then allGone=false end end
        if check.required and not allGone and not (batch.moraleSettled and batch.moraleSettled[check.event_id]) then
            return true
        end
    end
    for _,record in pairs(batch.moraleSettled or {}) do
        for _,guid in ipairs(record.result.displace or {}) do
            if not (batch.displacements and batch.displacements[record.event_id] and batch.displacements[record.event_id][guid]) then return true end
        end
    end
    for _,entry in ipairs(follow.shifts or {}) do
        local target=batch.targets and batch.targets[entry.target_hex]
        local allGone=target~=nil
        if target then for _,guid in ipairs(target.guids or {target.guid}) do if not eliminated[guid] then allGone=false end end end
        if entry.shifts and next(entry.shifts) and not allGone then return true end
    end
    return false
end
local function accepted(res)
    return (res.status=="result" or res.status=="no_loss" or res.status=="blank")
        and #(res.missing_fire or {})==0
end
local function replay(shooting,batch)
    local out=shooting.create(unpackValue(batch.recipe))
    if out.status~="ok" then return nil,fail("fire_snapshot_failed",out) end
    local phase,results=out.phase,{}
    for _,shot in ipairs(batch.shots) do
        local res=shooting.resolveAttack(phase,copy(shot.request))
        if not accepted(res) then return nil,fail("fire_replay_failed",res) end
        results[shot.id]=res
    end
    return phase,results
end
local occupiedHowitzerPending
function M.begin(shooting,panel,spec)
    if not panel or not panel.sharedRuleUnits then return fail("shared unit state required") end
    if not spec or not nonempty(spec.id) or spec.id:find("|",1,true) or not nonempty(spec.finish_side)
        or type(spec.shooters)~="table" or type(spec.targets)~="table" or type(spec.inject)~="table"
        or #spec.shooters==0 or #spec.targets==0 then return fail("fire_phase_data_missing") end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    if occupiedHowitzerPending(panel) then return fail("occupied howitzer consequences pending") end
    local batch=current(panel)
    panel.fireHistory=panel.fireHistory or {}
    if panel.fireHistory[spec.id] or (batch and batch.id==spec.id) then return fail("fire_phase_id_already_used") end
    if batch and batch.stage~="applied" and batch.stage~="cancelled" then return fail("fire_phase_already_open") end
    if batch and batch.stage=="applied" and outstanding(batch) then return fail("fire_followups_pending") end
    local recipe={phase_id=spec.id,shooters={},targets={},opts=spec.opts,inject={}}
    for _,key in ipairs({"fire_table","fire_value","fire_defense","density"}) do recipe.inject[key]=spec.inject[key] end
    local expected,declared,targetByHex,seenShootHex,bindingGroups,shooterTargets={},{},{},{},{},{}
    local trajectoryTargets,normalTargets,hasTrajectory={},{},false
    for _,t in ipairs(spec.targets) do
        if type(t)~="table" or not nonempty(t.guid) then return fail("target_guid_missing") end
        local st=panel:unitState(t.guid)
        local guids=t.stack or {t.guid}
        local aim,aimOk=aimedHex(st,t)
        if (not targetState(st) and not ((t.mixed==true or t.counter_battery==true) and validGun(st))) or type(guids)~="table" or guids[1]~=t.guid or not groupBound(panel,guids,st.hex)
            or not nonempty(t.terrain) or not nonempty(t.facing) or not aimOk or targetByHex[aim] then
            return fail("target_infantry_state_missing_or_duplicate",t.guid) end
        if t.stack and (#guids<2 or t.stack_order_reviewed~=true or not nonempty(t.stack_evidence)) then
            return fail("target_stack_order_required",t.guid) end
        local stack,total={},0
        local infantryCount,gunCount=0,0
        for _,guid in ipairs(guids) do
            local u=panel:unitState(guid)
            local gun=u and (u.arm or u.kind)=="artillery"
            if expected[guid] or (not targetState(u) and not ((t.mixed==true or t.counter_battery==true) and validGun(u))) or u.hex~=st.hex or u.side~=st.side or u.formation~=st.formation or not equal(u.facing,st.facing)
                or type(u.base)~="number" or not nonempty(u.echelon) or type(u.morale)~="number" then
                return fail("target_stack_member_invalid",guid) end
            if #guids>1 and (u.state~="good" or (gun and u.echelon~="battery" or not gun and u.echelon~="battalion") or not nonempty(u.nationality)
                or not nonempty(u.corps) or type(u.old_guard)~="boolean") then return fail("target_stack_morale_data_missing",guid) end
            expected[guid]=u
            if #guids>1 then bindingGroups[guid]=copy(guids) end
            stack[#stack+1]={id=guid,kind=gun and "artillery" or "infantry",artillery_state=gun and u.artillery_state or nil,
                strength=u.strength,base=u.base,echelon=u.echelon,morale=u.morale,formation=u.formation}
            if gun then gunCount=gunCount+1 else infantryCount=infantryCount+1 end
            total=total+u.strength
        end
        if t.mixed and (gunCount~=1 or infantryCount~=1) then return fail("mixed_target_stack_invalid") end
        if t.counter_battery and (#guids~=1 or gunCount~=1 or not nonempty(t.counter_battery_evidence)
            or type(spec.inject.counter_battery)~="table") then return fail("counter_battery_target_unverified") end
        targetByHex[aim]={guid=t.guid,guids=copy(guids),side=st.side,stack_evidence=t.stack_evidence,mixed=t.mixed==true,
            counter_battery=t.counter_battery==true,counter_battery_evidence=t.counter_battery_evidence,aimed_hex=aim}
        recipe.targets[#recipe.targets+1]={hex=aim,kind=t.counter_battery and "artillery" or "infantry",
            personnel=t.mixed and {"infantry","artillery"} or nil,formation=st.formation,
            terrain=t.terrain,facing=t.facing,strength=total,unit_id=t.guid,stack=stack}
    end
    for _,d in ipairs(spec.shooters) do
        if type(d)~="table" or not nonempty(d.guid) then return fail("shooter_guid_missing") end
        local st=panel:unitState(d.guid)
        local gun=d.artillery~=nil
        if gun and type(d.artillery)~="table" then return fail("artillery_declaration_invalid",d.guid) end
        local group=d.stack or {d.guid}
        if roadColumn(st) then return fail("road_column_cannot_fire_12_8_4",d.guid) end
        local shootHex,shootOk,otherCell=firingHex(st,d)
        local multiCell=multiCellShooter(st)
        local declarationKey=otherCell and (d.guid.."@"..shootHex) or d.guid
        if (gun and not validGun(st) or not gun and not validUnit(st) and not multiCell) or not shootOk
            or type(group)~="table" or not includes(group,d.guid) or (multiCell and d.stack) or (multiCell and d.volley)
            or not groupBound(panel,group,st.hex) or not nonempty(d.fire_row) or not nonempty(d.facing)
            or not nonempty(d.direction) or type(d.arc)~="table" or type(d.ranges)~="table"
            or not targetByHex[d.target_hex] or declared[declarationKey] then return fail("shooter_data_missing_or_duplicate",d.guid) end
        if d.volley and (gun or d.stack or d.ricochet or type(d.volley)~="table" or #d.volley<2 or not includes(d.volley,d.guid)
            or d.volley_reviewed~=true or not nonempty(d.volley_evidence)) then return fail("reviewed_adjacent_infantry_volley_required") end
        if d.stack and (#group<2 or d.stack_order_reviewed~=true or not nonempty(d.stack_evidence) or d.ricochet) then
            return fail("short_artillery_stack_context_required")
        end
        -- 18.5 第 1–3 项：异格炮兵合射由 d.coordinated 声明（首元素为锚点炮连），
        -- 与同格堆叠（d.stack）、步兵齐射（d.volley）互斥。
        if d.coordinated and (not gun or type(d.coordinated)~="table" or #d.coordinated<2
            or not includes(d.coordinated,d.guid) or d.stack or d.volley or d.ricochet) then
            return fail("cross_hex_artillery_declaration_invalid",d.guid)
        end
        -- 12.6.5.1：多格横队对同一个目标只能有一条声明（两格点数相加＝合射），
        -- 分格各写一条会对同一目标结算两次，必须拒。
        local shotKey=d.guid..">"..d.target_hex
        if shooterTargets[shotKey] then return fail("multi_cell_same_target_requires_combined_shot",d.guid) end
        shooterTargets[shotKey]=true
        if seenShootHex[shootHex] and (not d.stack or not equal(seenShootHex[shootHex],group)) then return fail("shooter_stack_conflict",d.guid) end
        if spec.opts and spec.opts.optional and spec.opts.optional.first_fire==true and type(st.first_fire_used)~="boolean" then
            return fail("first_fire_history_missing",d.guid)
        end
        if targetByHex[d.target_hex].side==st.side then return fail("declared_target_same_side") end
        if gun and targetByHex[d.target_hex].mixed then return fail("counter_battery_requires_dedicated_resolver") end
        if targetByHex[d.target_hex].counter_battery and (not gun or d.stack or d.ricochet) then
            return fail("ordinary_single_gun_counter_battery_required")
        end
        seenShootHex[shootHex]=copy(group)
        expected[d.guid]=st
        if d.stack then bindingGroups[d.guid]=copy(group) end
        declared[declarationKey]={hex=shootHex,side=st.side,target_hex=d.target_hex,ranges=copy(d.ranges),
            printed_fire=d.printed_fire,caliber=d.caliber or caliberOf(st),
            group=d.stack and copy(group) or nil,volley=d.volley and copy(d.volley) or nil,volley_evidence=d.volley_evidence,
            coordinated=d.coordinated and copy(d.coordinated) or nil,
            firing_hex=otherCell and shootHex or nil,shoot_cells=d.shoot_cells}
        -- 兼容：declared[guid] 永远指向该射手的第一条声明（其余 16 处按键取值的地方不用改）。
        if not declared[d.guid] then declared[d.guid]=declared[declarationKey] end
        if gun then
            local source=panel:unitState(d.artillery.source_guid)
            local supplyGroup=d.artillery.source_guid==d.guid and group or {d.artillery.source_guid}
            if not source or not groupBound(panel,supplyGroup,source.hex) or source.side~=st.side
                or type(source.ammo)~="number" or source.ammo%1~=0 or source.ammo<=0 or type(d.artillery.supply)~="table" then
                return fail("artillery_ammo_source_missing_or_empty",d.guid)
            end
            if (d.artillery.supply.source=="inherent" and d.artillery.source_guid~=d.guid)
                or (d.artillery.supply.source=="caisson" and ((source.arm or source.kind)~="caisson"
                or source.nationality~=st.nationality or caliberOf(source)~=caliberOf(st)))
                or (d.artillery.supply.source~="inherent" and d.artillery.supply.source~="caisson") then
                return fail("artillery_ammo_source_mismatch",d.guid)
            end
            expected[d.artillery.source_guid]=source
            declared[d.guid].artillery=copy(d.artillery)
            if d.ricochet then
                if type(d.ricochet)~="table" or type(d.ricochet.trajectory)~="table" or #d.ricochet.trajectory==0
                    or type(d.ricochet.values)~="table" then return fail("ricochet_recipe_invalid") end
                hasTrajectory=true
                declared[d.guid].ricochet=copy(d.ricochet)
                for _,entry in ipairs(d.ricochet.trajectory) do
                    local covered={}
                    if entry.target_guid then covered[#covered+1]={hex=entry.hex,target_guid=entry.target_guid} end
                    -- 18.9.5 格脊：一个弹道点覆盖共用格脊的两格，两格都要有目标数据。
                    if entry.ridge~=nil then
                        if type(entry.ridge)~="table" or not nonempty(entry.ridge.hex) or entry.ridge.hex==entry.hex
                            or not nonempty(entry.ridge.target_guid) then
                            return fail("ricochet_ridge_declaration_invalid",entry.hex)
                        end
                        if not entry.target_guid then return fail("ricochet_ridge_declaration_invalid",entry.hex) end
                        covered[#covered+1]={hex=entry.ridge.hex,target_guid=entry.ridge.target_guid,ridge=true}
                    end
                    for _,spot in ipairs(covered) do
                        local prior=trajectoryTargets[spot.hex]
                        -- 18.9.8：不同弹道可以在同一格交汇（该格会被攻击多次，这是唯一允许的多次打击）；
                        -- 同一条弹道内不得重复登记同一格，也不得指向同格的不同单位。
                        if (prior and (prior.target_guid~=spot.target_guid or prior.guid==d.guid))
                            or not targetByHex[spot.hex] or targetByHex[spot.hex].guid~=spot.target_guid
                            or #targetByHex[spot.hex].guids>1 or targetByHex[spot.hex].counter_battery then
                            return fail("ricochet_intersection_or_target_invalid",spot.hex)
                        end
                        trajectoryTargets[spot.hex]={target_guid=spot.target_guid,guid=d.guid}
                    end
                end
            end
        end
        if not d.ricochet then
            local firingGroup=d.volley and d.volley[1] or d.coordinated and d.coordinated[1] or d.stack and group[1] or d.guid
            if normalTargets[d.target_hex] and normalTargets[d.target_hex]~=firingGroup then
                return fail("one_target_requires_combined_attack",d.target_hex)
            end
            normalTargets[d.target_hex]=firingGroup
        end
        recipe.shooters[#recipe.shooters+1]={id=d.guid,side=st.side,hex=shootHex,kind=gun and "artillery" or "infantry",
            artillery_state=gun and st.artillery_state or nil,has_ammo=gun and true or nil,
            formation=st.formation,facing=d.facing,arc=copy(d.arc),direction=d.direction,
            strength=st.strength,state=st.state,fire_row=d.fire_row,first_fire_used=st.first_fire_used,
            firing_points=d.firing_points,printed_fire=d.printed_fire,in_assault=st.in_assault,
            cells=multiCell and #st.cells or nil,shoot_cells=d.shoot_cells}
    end
    for guid,d in pairs(declared) do
        if d.volley then
            local seenHex={}
            for _,source in ipairs(d.volley) do
                local member=declared[source]
                if not member or member.artillery or member.group or member.side~=d.side or member.target_hex~=d.target_hex
                    or not equal(member.volley,d.volley) or member.volley_evidence~=d.volley_evidence or seenHex[member.hex]
                    or not panel.adapter.coords.adjacent(member.hex,d.target_hex,panel.adapter.grid) then return fail("infantry_volley_declaration_incomplete",guid) end
                seenHex[member.hex]=true
            end
        end
        if d.group then
            local top=declared[d.group[1]]
            if not top or not top.artillery then return fail("artillery_stack_top_gun_required") end
            for index,id in ipairs(d.group) do
                local member=declared[id]
                if not member or not equal(member.group,d.group) or member.hex~=d.hex or member.side~=d.side or member.target_hex~=d.target_hex
                    or (member.artillery and not equal(member.ranges,top.ranges)) then return fail("artillery_stack_declaration_incomplete",guid) end
                if not member.artillery and (#d.group~=2 or index~=2 or not panel.adapter.coords.adjacent(d.hex,d.target_hex,panel.adapter.grid)) then
                    return fail("mixed_stack_adjacent_top_gun_required")
                end
            end
        end
        if d.coordinated then
            -- 18.5：异格合射必须是纯粹的炮兵协同，同一格内的多炮仍走 d.stack。
            local anchor=declared[d.coordinated[1]]
            local seenMemberHex={}
            if not anchor or not anchor.artillery or anchor.target_hex~=d.target_hex then
                return fail("cross_hex_artillery_coordination_incomplete",guid)
            end
            for _,id in ipairs(d.coordinated) do
                local member=declared[id]
                if not member or not member.artillery or member.group or member.volley or member.ricochet
                    or member.side~=d.side or member.target_hex~=d.target_hex
                    or not equal(member.coordinated,d.coordinated) or not equal(member.ranges,anchor.ranges)
                    or seenMemberHex[member.hex] then
                    return fail("cross_hex_artillery_coordination_incomplete",guid)
                end
                seenMemberHex[member.hex]=true
            end
            if not seenMemberHex[d.hex] then return fail("cross_hex_artillery_coordination_incomplete",guid) end
            -- 资格本身（相邻／将领）在开火时按地图与算子事实判定；这里先要求复核证据。
            if type(spec.coordination)~="table" or spec.coordination.reviewed~=true
                or not nonempty(spec.coordination.evidence) then
                return fail("cross_hex_artillery_coordination_evidence_required",guid)
            end
        end
    end
    for hex in pairs(trajectoryTargets) do if normalTargets[hex] then return fail("ricochet_and_regular_target_overlap",hex) end end
    -- 18.5.1：炮兵将领的炮兵加成以 title 层印面事实为准。调用方只能按 unit_id 指认将领，
    -- 阵营与加成值一律由 leaderFacts 覆盖；没有事实表就报缺，不得凭调用方自报数值放行。
    local coordination, reviewedGenerals
    if type(spec.coordination)=="table" then
        coordination=copy(spec.coordination)
        if spec.coordination.generals~=nil then
            if type(spec.coordination.generals)~="table" then return fail("artillery_leader_declaration_invalid") end
            local facts=panel.leaderFacts
            if type(facts)~="table" or type(facts.byUnitId)~="function" then return fail("leader_facts_missing") end
            reviewedGenerals={}
            for index,commander in ipairs(spec.coordination.generals) do
                if type(commander)~="table" or not nonempty(commander.unit_id) then
                    return fail("artillery_leader_unit_id_missing",index)
                end
                local known=facts.byUnitId(commander.unit_id)
                if not known then return fail("artillery_leader_unknown",commander.unit_id) end
                if commander.side~=nil and commander.side~=known.side then
                    return fail("artillery_leader_side_mismatch",commander.unit_id)
                end
                if commander.artillery_bonus~=nil and commander.artillery_bonus~=known.artillery_bonus then
                    return fail("artillery_leader_bonus_mismatch",commander.unit_id)
                end
                local entry=copy(commander)
                entry.side=known.side
                entry.artillery_bonus=known.artillery_bonus
                entry.name=known.name
                -- 18.5 第 3 项只认专规名单（5.3.8 / 5.4.11）里的炮兵军官。
                entry.special_artillery=known.special_artillery==true
                reviewedGenerals[#reviewedGenerals+1]=entry
            end
            coordination.generals=reviewedGenerals
        end
    end
    local valid,packed=pcall(pack,recipe)
    if not valid then return fail("fire_recipe_not_serializable",tostring(packed)) end
    local nextBatch={id=spec.id,finish_side=spec.finish_side,stage="open",recipe=packed,
        expected=expected,declared=declared,targets=targetByHex,bindingGroups=bindingGroups,shots={},ricochetShots={},
        coordination=coordination,
        positionSnapshot=hasTrajectory and copy(panel.adapter.positions) or nil,
        counterBatteryTable=copy(spec.inject.counter_battery)}
    local phase,err=replay(shooting,nextBatch)
    if not phase then return err end
    if batch then panel.fireHistory[batch.id]=copy(batch) end
    panel.fireBatch=nextBatch
    return {ok=true,id=spec.id,stage="open"}
end
local function ammoItems(record)
    return record.ammo_items or (record.ammo and {record.ammo} or {})
end
local function fired(record,guid)
    return record.request.shooter_unit==guid or includes(record.guids,guid) or record.guid==guid
end
function M.attack(shooting,panel,player,shot,artillery,artilleryChain)
    local batch=current(panel)
    if not batch or batch.stage~="open" then return fail("no_open_fire_phase") end
    if not shot or not nonempty(shot.id) then return fail("shot_id_required") end
    local d=shotDeclared(batch,shot)
    if not d or d.target_hex~=shot.target_hex then return fail("shot_not_declared_in_snapshot") end
    if d.ricochet then return fail("use_ricochet_attack_for_trajectory") end
    if d.group and shot.guid~=d.group[1] then return fail("artillery_stack_shot_requires_top_guid") end
    if d.coordinated and shot.guid~=d.coordinated[1] then return fail("cross_hex_combined_shot_requires_anchor_guid") end
    if d.volley and shot.guid~=d.volley[1] then return fail("infantry_volley_requires_anchor_guid") end
    for _,r in ipairs(batch.ricochetShots or {}) do if r.id==shot.id then return fail("shot_id_conflicting_request") end end
    if panel:resolvePlayerSide(player,{})~=d.side then return fail("wrong_or_unmapped_shooting_player") end
    local stable,guid=unchanged(panel,batch)
    if not stable then return fail("unit_state_changed_since_fire_snapshot",guid) end
    local ad=panel.adapter
    local route=ad and ad.coords and ad.coords.route and ad.coords.route(d.hex,d.target_hex,ad.grid)
    if not route or not route.ok or type(route.steps)~="number" then return fail("shot_distance_missing") end
    if shot.distance~=nil and shot.distance~=route.steps then return fail("shot_distance_mismatch") end
    local range=shooting.range({ranges=d.ranges,distance=route.steps})
    if range.status~="ok" then return fail("shot_range_missing_or_invalid",range) end
    local columnShift=shot.column_shift
    -- 18.5.1：对最初目标的这一掷，骰点由炮兵将领的炮兵加成（印面 artilleryMod）修正；
    -- 因此炮兵射击的额外骰点修正只有一个合法来源。没有将领事实时报缺，不当作 0 放行。
    local function leaderShiftProblem()
        local shift=shot.dice_shift
        if shift==nil or shift==0 then return nil end
        if type(shift)~="number" or shift%1~=0 or shift<0 then return "artillery_dice_shift_invalid" end
        local commanders=type(batch.coordination)=="table" and batch.coordination.generals or nil
        if type(commanders)~="table" then return "artillery_leader_bonus_unqualified" end
        local hexes={}
        for _,guid in ipairs(d.group or d.coordinated or {shot.guid}) do
            local member=batch.declared[guid]
            if member and member.hex then hexes[#hexes+1]=member.hex end
        end
        local sawLeader,sawValue,numeric=false,false,false
        for _,commander in ipairs(commanders) do
            if type(commander)=="table" and type(commander.hex)=="string" then
                local inReach=false
                for _,hex in ipairs(hexes) do
                    if hex==commander.hex then inReach=true
                    elseif ad and ad.coords and ad.coords.adjacent and ad.coords.adjacent(hex,commander.hex,ad.grid) then inReach=true end
                end
                if inReach and commander.side==d.side
                    and (commander.artillery_bonus==true or type(commander.artillery_bonus)=="number"
                    or commander.special_artillery==true) then
                    sawLeader=true
                    if type(commander.artillery_bonus)=="number" then
                        numeric=true
                        if commander.artillery_bonus==shift then sawValue=true end
                    end
                end
            end
        end
        if sawValue then return nil end
        if sawLeader and numeric then return "artillery_leader_bonus_mismatch" end
        if sawLeader then return "artillery_leader_bonus_value_missing" end
        return "artillery_leader_bonus_unqualified"
    end
    local coordinatedRoutes
    if d.coordinated then
        -- 18.5／18.9.7：异格合射仍是一次攻击；每炮按自己到目标格的距离取射程段。
        coordinatedRoutes={}
        for _,guid in ipairs(d.coordinated) do
            local member=batch.declared[guid]
            local memberRoute=ad and ad.coords and ad.coords.route and ad.coords.route(member.hex,d.target_hex,ad.grid)
            if not memberRoute or not memberRoute.ok or type(memberRoute.steps)~="number" then
                return fail("shot_distance_missing",guid)
            end
            local memberRange=shooting.range({ranges=member.ranges,distance=memberRoute.steps})
            if memberRange.status~="ok" then return fail("shot_range_missing_or_invalid",memberRange) end
            if memberRange.band~="short" then return fail("artillery_ricochet_flow_required",guid) end
            coordinatedRoutes[#coordinatedRoutes+1]={guid=guid,hex=member.hex,steps=memberRoute.steps}
        end
        -- 18.8：攻击中有炮兵对相邻格射击即整次攻击右移两列。
        local anyAdjacent=false
        for _,item in ipairs(coordinatedRoutes) do if item.steps==1 then anyAdjacent=true end end
        local shift=anyAdjacent and 2 or 0
        if shot.column_shift~=nil and shot.column_shift~=shift then return fail("artillery_column_shift_mismatch") end
        local why=leaderShiftProblem()
        if why then return fail(why) end
        columnShift=shift
    elseif d.artillery then
        if range.band~="short" then return fail("artillery_ricochet_flow_required") end
        local shift=route.steps==1 and 2 or 0
        if shot.column_shift~=nil and shot.column_shift~=shift then return fail("artillery_column_shift_mismatch") end
        local why=leaderShiftProblem()
        if why then return fail(why) end
        columnShift=shift
    end
    local sources
    if d.volley then
        sources={}
        for _,guid in ipairs(d.volley) do sources[#sources+1]={hex=batch.declared[guid].hex,unit=guid} end
    elseif d.coordinated then
        sources={}
        for _,item in ipairs(coordinatedRoutes or {}) do sources[#sources+1]={hex=item.hex,unit=item.guid} end
    end
    local request={shooter_hex=d.hex,shooter_side=d.side,shooter_unit=not d.group and not d.volley and not d.coordinated and shot.guid or nil,shooter_sources=sources,
        target_hex=d.target_hex,dice=shot.dice,target_kind=d.artillery and "artillery" or "infantry",target_band=range.band,
        event_id=batch.id.."|"..shot.id,rule="15.5",column_shift=columnShift,dice_shift=shot.dice_shift}
    local phase,results=replay(shooting,batch)
    if not phase then return results end
    for _,record in ipairs(batch.shots) do
        if record.id==shot.id then
            if not equal(record.request,request) then return fail("shot_id_conflicting_request") end
            return {ok=true,duplicate=true,result=results[record.id],ammo=copy(record.ammo),ammo_items=copy(record.ammo_items),counter_battery=copy(record.counter_battery),counter_battery_chain=copy(record.counter_battery_chain)}
        end
    end
    local ammo,items
    if d.artillery then
        if not artillery then return fail("artillery_module_missing") end
        if d.coordinated then
            -- 18.5 第 1–3 项：按地图邻接与已复核的将领事实核资格，不合格即不得合并成一次攻击。
            local guns={}
            for _,item in ipairs(coordinatedRoutes) do
                local st=batch.expected[item.guid]
                local decl=batch.declared[item.guid]
                -- 印刷火力按各自到目标格的距离段，取开火快照里登记的那一段（18.5）。
                guns[#guns+1]={unit=item.guid,kind="artillery",state=st.artillery_state,has_ammo=true,
                    distance=item.steps,printed_fire=decl and decl.printed_fire or st.printed_fire,
                    caliber=decl and decl.caliber or caliberOf(st),hex=item.hex}
            end
            local combined=artillery.combine({target={hex=d.target_hex},ranges=d.ranges,guns=guns,
                commanders=type(batch.coordination)=="table" and batch.coordination.generals or nil,
                adjacent=function(a,b) return ad.coords.adjacent(a,b,ad.grid)==true end})
            if combined.status~="ok" or #(combined.eligible or {})~=#coordinatedRoutes then
                return fail("cross_hex_artillery_coordination_unqualified",combined)
            end
        end
        items={}
        for _,guid in ipairs(d.group or d.coordinated or {shot.guid}) do
            local declaration=batch.declared[guid]
            local gun=batch.expected[guid]
            if declaration.artillery then
            local source=batch.expected[declaration.artillery.source_guid]
            local available=source.ammo
            for _,previous in ipairs(batch.shots) do
                if fired(previous,guid) then return fail("artillery_already_fired_this_phase") end
                for _,entry in ipairs(ammoItems(previous)) do if entry.source_guid==declaration.artillery.source_guid then available=available-entry.spent end end
            end
            for _,previous in ipairs(batch.ricochetShots or {}) do
                if previous.guid==guid then return fail("artillery_already_fired_this_phase") end
                if previous.ammo.source_guid==declaration.artillery.source_guid then available=available-previous.ammo.spent end
            end
            for _,entry in ipairs(items) do if entry.source_guid==declaration.artillery.source_guid then available=available-entry.spent end end
            local plan=artillery.planAttack({gun={unit=guid,kind="artillery",state=gun.artillery_state,has_ammo=available>0,
                ammo_remaining=available,distance=route.steps,nationality=gun.nationality,caliber=caliberOf(gun)},
                target={hex=d.target_hex,kind=batch.targets[d.target_hex].counter_battery and "artillery" or "infantry",adjacent=route.steps==1},ranges=declaration.ranges,
                fire_kind="offensive",supply=declaration.artillery.supply,track_remaining=true})
            if plan.status~="ok" or #(plan.problems or {})>0 or plan.plan.ammo_spent~=1
                or plan.plan.band~="short" or plan.plan.column_shift~=columnShift then return fail("artillery_attack_or_ammo_unresolved",plan) end
            items[#items+1]={source_guid=declaration.artillery.source_guid,spent=plan.plan.ammo_spent}
            end
        end
        if not d.group and not d.coordinated then ammo=items[1];items=nil end
    end
    local res=shooting.resolveAttack(phase,request)
    if not accepted(res) then return fail("shot_unresolved",res) end
    if d.group and #(res.shooters or {})~=#d.group then return fail("artillery_stack_incomplete_shot") end
    if d.coordinated and #(res.shooters or {})~=#d.coordinated then return fail("cross_hex_artillery_incomplete_shot") end
    if d.volley and #(res.shooters or {})~=#d.volley then return fail("infantry_volley_incomplete_shot") end
    local cb,chain
    if batch.targets[d.target_hex].counter_battery then
        -- 18.6.1: actual raw dice, never the shifted ordinary fire result.
        -- Delegate the verified lone-gun case to the authored #94 chain.
        -- Normal fire owns its existing ammo reservation/ordinary losses.
        -- The chain must not duplicate those; complex explosion effects
        -- remain blocked pending dedicated combined-ledger integration.
        local target={guid=batch.targets[d.target_hex].guid,kind="artillery"}
        local counter={dice=shot.dice,table=batch.counterBatteryTable,target=target}
        if artilleryChain then
            chain=artilleryChain.settle({event_id=request.event_id,counter_battery=counter})
            if chain.status~="ok" then return fail("counter_battery_chain_unresolved",chain) end
            if chain.explosion_triggered or (chain.ammo_spent or 0)~=0 or #(chain.removals or {})>0
                or chain.steps and chain.steps.losses and chain.steps.losses.components
                   and (chain.steps.losses.components.counter_battery~=nil or chain.steps.losses.components.explosion~=nil) then
                return fail("counter_battery_complex_chain_requires_actual_combined_ledger",chain)
            end
            cb=chain.steps and copy(chain.steps.counter_battery)
            -- The chain step reports the table result; bind its target from the actual frozen attack.
            if cb then cb.target=copy(target) end
        else cb=artillery.counterBattery(counter) end
        if not cb or cb.status~="result" and not (cb.status=="none" and cb.reason=="table_blank") then return fail("counter_battery_unresolved",cb) end
    end
    batch.shots[#batch.shots+1]={id=shot.id,request=copy(request),ammo=ammo,ammo_items=items,guids=(d.group or d.volley or d.coordinated) and copy(d.group or d.volley or d.coordinated) or nil,counter_battery=copy(cb),
        counter_battery_chain=copy(chain)}
    return {ok=true,result=res,ammo=copy(ammo),ammo_items=copy(items),counter_battery=copy(cb),counter_battery_chain=copy(chain)}
end
-- A trajectory is one fire attack, calculated independently of ordinary
-- shooting's per-hex quota, but all losses stay frozen until the common panel.
function M.ricochet(api,panel,player,shot)
    local batch=current(panel)
    if not batch or batch.stage~="open" or not shot or not nonempty(shot.id) or type(shot.dice_by_hex)~="table" then return fail("ricochet_shot_data_missing") end
    local d=batch.declared[shot.guid]
    if not d or not d.ricochet or not d.artillery then return fail("ricochet_not_declared_in_snapshot") end
    if panel:resolvePlayerSide(player,{})~=d.side then return fail("wrong_or_unmapped_shooting_player") end
    local stable,guid=unchanged(panel,batch)
    if not stable then return fail("unit_state_changed_since_fire_snapshot",guid) end
    local request={guid=shot.guid,dice_by_hex=copy(shot.dice_by_hex)}
    -- 18.5.1：最初目标之后的跳弹火力不享受将领的炮兵加成；传了就该拒绝，不能静默忽略。
    if shot.dice_shift~=nil and shot.dice_shift~=0 then return fail("ricochet_ignores_leader_bonus") end
    local available=batch.expected[d.artillery.source_guid].ammo
    batch.ricochetShots=batch.ricochetShots or {}
    for _,record in ipairs(batch.ricochetShots) do
        if record.id==shot.id then
            if not equal(record.request,request) then return fail("shot_id_conflicting_request") end
            return {ok=true,duplicate=true,result=copy(record.result),ammo=copy(record.ammo)}
        end
        if record.guid==shot.guid then return fail("artillery_already_fired_this_phase") end
        if record.ammo.source_guid==d.artillery.source_guid then available=available-record.ammo.spent end
    end
    for _,record in ipairs(batch.shots) do
        if record.id==shot.id or fired(record,shot.guid) then return fail("artillery_shot_conflict") end
        for _,entry in ipairs(ammoItems(record)) do if entry.source_guid==d.artillery.source_guid then available=available-entry.spent end end
    end
    local gun=batch.expected[shot.guid]
    local plan=api.artillery.planAttack({gun={unit=shot.guid,kind="artillery",state=gun.artillery_state,has_ammo=available>0,
        ammo_remaining=available,distance=d.ricochet.distance_start,nationality=gun.nationality,caliber=caliberOf(gun)},
        target={hex=d.target_hex,kind="infantry",adjacent=false},ranges=d.ranges,fire_kind="offensive",supply=d.artillery.supply,track_remaining=true})
    if plan.status~="ok" or #(plan.problems or {})>0 or plan.plan.ammo_spent~=1 or plan.plan.band=="short" then return fail("ricochet_supply_or_range_unresolved",plan) end
    local recipe=unpackValue(batch.recipe)
    local targets={}
    for _,target in ipairs(recipe.targets) do targets[target.hex]=target end
    local diceUsed={}
    -- 18.9.5 格脊：一个弹道点覆盖共用格脊的两格，两格各自要一颗骰（各做一次火力攻击）。
    local trajectory={}
    for _,source in ipairs(d.ricochet.trajectory) do
        local entry=copy(source)
        if entry.ridge~=nil then
            local spots={{hex=entry.hex,target_guid=entry.target_guid},
                {hex=entry.ridge.hex,target_guid=entry.ridge.target_guid}}
            entry.ridge_targets={}
            for ridge_index,spot in ipairs(spots) do
                local sub={}
                for key,value in pairs(entry) do sub[key]=value end
                sub.hex,sub.target_guid,sub.ridge,sub.ridge_targets=spot.hex,spot.target_guid,nil,nil
                entry.ridge_targets[ridge_index]=sub
            end
        end
        trajectory[#trajectory+1]=entry
    end
    for _,entry in ipairs(trajectory) do
        local points={entry}
        if entry.ridge_targets then points=entry.ridge_targets end
        for _,point in ipairs(points) do
            if point.target_guid and not point.shadow then
                if shot.dice_by_hex[point.hex]==nil then return fail("ricochet_target_dice_missing",point.hex) end
                diceUsed[point.hex]=true
            end
        end
    end
    for h in pairs(shot.dice_by_hex) do if not diceUsed[h] then return fail("unexpected_ricochet_dice",h) end end
    local rolled=api.artillery.ricochet({trajectory=trajectory,distance_start=d.ricochet.distance_start,
        ranges=d.ranges,guns={{unit=shot.guid,state=gun.artillery_state,has_ammo=true}},has_ammo=true,
        recompute=function(entry,index,ctx)
            if entry.shadow then return {status="ok",shadow_hex=true,no_effect=true,losses=0,rule="title_shadow"} end
            if not entry.target_guid then return api.artillery.ricochetRecompute(entry,index,ctx) end
            local target=targets[entry.hex]
            local st=batch.expected[entry.target_guid]
            if not target or not st or type(d.ricochet.values[ctx.band])~="number" then return {status="missing",reason="ricochet_target_or_band_missing"} end
            if st.strength>9 or (st.formation=="line" and st.strength>6) then return {status="missing",reason="dense_ricochet_defense_required"} end
            local defense=api.shooting.fireDefense(recipe.inject.fire_defense,{personnel={target.kind},formation=target.formation,
                terrain=target.terrain,facing=target.facing})
            local density=api.shooting.density({strength=st.strength},recipe.inject.density)
            if defense.status~="ok" or density.status~="ok" then return {status="missing",reason="ricochet_defense_or_density_missing"} end
            entry.target={firepower=d.ricochet.values[ctx.band],defense=defense.defense,dice=shot.dice_by_hex[entry.hex],
                table=recipe.inject.fire_table,dice_shift=density.modifier,stack=copy(target.stack)}
            entry.attack={event=batch.id.."|"..shot.id.."|"..entry.target_guid,kind="artillery",band=ctx.band}
            -- 18.9.5 的 ½ 火力由核心按 ctx.half_firepower 施加（ricochetRecompute 内），
            -- 这里只把本格的单位身份带回来，供伤亡台账按格核对。
            local out=api.artillery.ricochetRecompute(entry,index,ctx)
            out.ridge_target_guid=entry.target_guid
            return out
        end})
    if rolled.status~="ok" or rolled.ammo_deducted~=1 then return fail("ricochet_trajectory_unresolved",rolled) end
    local losses,ledger,followups=0,{},{}
    for _,target in ipairs(rolled.targets) do
        if target.casualty and #(target.casualty.losses or {})>0 then
            local entry=d.ricochet.trajectory[target.index]
            -- 18.9.5：格脊的一次弹道点在两格各留一次战果，身份按各格自己的单位取。
            local targetGuid=target.ridge and target.ridge_target_guid or (entry and entry.target_guid)
            for _,loss in ipairs(target.casualty.losses) do
                if not targetGuid or loss.id~=targetGuid or ledger[loss.id]~=nil then
                    return fail("ricochet_loss_ledger_invalid",loss.id)
                end
                ledger[loss.id]=loss.strength_after;losses=losses+loss.taken
            end
            local m=target.casualty.morale
            if m and m.required then
                local eventId=batch.id.."|"..shot.id.."|"..targetGuid
                local event=api.morale.newEvent({id=eventId,cause="fire_combat"})
                for _,reason in ipairs(m.reasons or {}) do if not api.morale.addReason(event,reason).ok then return fail("ricochet_morale_reason_invalid") end end
                followups[#followups+1]={event_id=eventId,check_units=copy(m.check_units),trigger_units=copy(m.trigger_units),required=true,event=event}
            end
        end
    end
    local record={id=shot.id,guid=shot.guid,request=request,result=rolled,losses=losses,ledger=ledger,followups=followups,
        ammo={source_guid=d.artillery.source_guid,spent=1}}
    batch.ricochetShots[#batch.ricochetShots+1]=record
    return {ok=true,result=copy(rolled),losses=losses,ammo=copy(record.ammo)}
end
function M.present(shooting,panel)
    local batch=current(panel)
    if not batch or batch.stage~="open" or (#batch.shots==0 and #(batch.ricochetShots or {})==0) then return fail("no_fire_results_to_present") end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    if panel.current and panel.result and panel.result.kind~="done" then return fail("other_panel_choice_pending") end
    local stable,guid=unchanged(panel,batch)
    if not stable then return fail("unit_state_changed_since_fire_snapshot",guid) end
    local phase,results=replay(shooting,batch)
    if not phase then return results end
    local final=shooting.endPhase(phase)
    if final.status~="ok" or #(final.missing or {})>0 or #(final.unallocated or {})>0
        or final.losses_total~=final.losses_queued then return fail("fire_phase_unallocated_or_missing",final) end
    local patches={}
    local ordinaryStrength={}
    for hex,ledger in pairs(final.strength_ledger or {}) do
        local t=batch.targets[hex]
        for id,n in pairs(ledger) do
            if not t or not includes(t.guids or {t.guid},id) or type(n)~="number" or n<0 or n>batch.expected[id].strength then
                return fail("fire_ledger_not_bound_to_snapshot",id)
            end
            patches[id]={guid=id,strength=n}
            ordinaryStrength[id]=n
        end
    end
    local followups={morale=copy(final.morale or {}),shifts=copy(final.pending_shifts or {})}
    for _,record in ipairs(batch.shots) do
        local res=results[record.id]
        for _,st in ipairs(res.shooters or {}) do
            patches[st.unit]=patches[st.unit] or {guid=st.unit}
            patches[st.unit].first_fire_used=true
        end
        if not res.pending and res.shifts and next(res.shifts) then
            followups.shifts[#followups.shifts+1]={target_hex=record.request.target_hex,shifts=copy(res.shifts)}
        end
    end
    local totalLosses=final.losses_total
    local explosions={}
    for _,shot in ipairs(batch.shots) do
        local cb=shot.counter_battery
        if cb and cb.status=="result" then
            if not cb.effects or cb.effects.gun_destroyed~=true or not cb.target or not batch.expected[cb.target.guid] then
                return fail("counter_battery_result_unbound",cb)
            end
            local guid=cb.target.guid
            local remaining=patches[guid] and patches[guid].strength or batch.expected[guid].strength
            if type(remaining)~="number" or remaining<0 then return fail("counter_battery_ledger_invalid") end
            patches[guid]=patches[guid] or {guid=guid};patches[guid].strength=0
            totalLosses=totalLosses+remaining
            explosions[#explosions+1]={guid=guid,natural_dice=cb.dice,additional_losses=remaining}
        end
    end
    -- 18.9.8：不同弹道可在同一格交汇，同一单位一阶段内可能被多条弹道各打一次。
    -- 每条弹道的台账是「该弹道自己的快照 → 余量」，故按差值累计扣减，最后一次写成结算值。
    local ricochetTaken={}
    for _,shot in ipairs(batch.ricochetShots or {}) do
        totalLosses=totalLosses+shot.losses
        for guid,n in pairs(shot.ledger) do
            local before=batch.expected[guid]
            if not before or type(n)~="number" or n<0 or n>before.strength or ordinaryStrength[guid]~=nil then
                return fail("ricochet_combined_ledger_invalid",guid)
            end
            local taken=before.strength-n
            ricochetTaken[guid]=(ricochetTaken[guid] or 0)+taken
            if ricochetTaken[guid]>before.strength then return fail("ricochet_combined_ledger_invalid",guid) end
            patches[guid]=patches[guid] or {guid=guid}
            patches[guid].strength=before.strength-ricochetTaken[guid]
        end
        patches[shot.guid]=patches[shot.guid] or {guid=shot.guid};patches[shot.guid].first_fire_used=true
        for _,event in ipairs(shot.followups) do followups.morale[#followups.morale+1]=copy(event) end
    end
    local ammoSpent,ammoExhausted={},{}
    for _,shot in ipairs(batch.ricochetShots or {}) do
        local source=shot.ammo.source_guid;ammoSpent[source]=(ammoSpent[source] or 0)+shot.ammo.spent
    end
    for _,shot in ipairs(batch.shots) do
        for _,entry in ipairs(ammoItems(shot)) do
            local source=entry.source_guid
            ammoSpent[source]=(ammoSpent[source] or 0)+entry.spent
        end
    end
    for source,n in pairs(ammoSpent) do
        local before=batch.expected[source]
        if not before or type(before.ammo)~="number" or before.ammo<n then return fail("artillery_ammo_ledger_invalid",source) end
        patches[source]=patches[source] or {guid=source}
        patches[source].ammo=before.ammo-n
        if patches[source].ammo==0 then ammoExhausted[#ammoExhausted+1]=source end
    end
    local act=panel.session.newAction({id="fire-"..batch.id,step="simultaneous_fire_end",side=batch.finish_side,
        options={{id="apply",label="落实本环节伤亡、弹药与首发记录"}},
        fire_phase_id=batch.id,fire_followups=followups,
        effects={units=patches,log="同时射击环节 "..batch.id.."：伤亡 "..tostring(totalLosses)}})
    local shown=panel:present(act)
    if not shown.ok then return shown end
    batch.stage="presented"
    local eliminationRequired={}
    for guid,patch in pairs(patches) do if patch.strength==0 then eliminationRequired[#eliminationRequired+1]=guid end end
    batch.final={losses=totalLosses,followups=followups,ammo_spent=ammoSpent,ammo_exhausted=ammoExhausted,
        explosions=explosions,elimination_required=eliminationRequired}
    return {ok=true,stage=batch.stage,losses=totalLosses,followups=copy(followups),ammo_spent=copy(ammoSpent),
        ammo_exhausted=copy(ammoExhausted),explosions=copy(explosions),elimination_required=copy(eliminationRequired),panel=shown}
end
-- Resolve one required single-counter morale event, after simultaneous
-- casualties have been written. The caller must explicitly review situational
-- modifiers (army morale, leaders, scenario effects etc.); absence is not zero.
-- Casualty reasons are already registered by the core and cannot be reapplied.
function M.presentMorale(morale,panel,player,request,stacking)
    local batch=current(panel)
    if not batch or batch.stage~="applied" then return fail("fire_losses_not_applied") end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    if type(request)~="table" or not nonempty(request.event_id)
        or request.context_reviewed~=true or not nonempty(request.evidence)
        or type(request.modifiers)~="table" then return fail("morale_context_required") end
    local selected,selectedIndex
    for index,check in ipairs(batch.final.followups.morale or {}) do
        if check.event_id==request.event_id then
            if selected then return fail("duplicate_morale_event_id") end
            selected,selectedIndex=check,index
        end
    end
    if not selected or not selected.required or #selected.check_units==0 then
        return fail("required_morale_event_missing")
    end
    local top=selected.check_units[1]
    local initial=batch.expected[top]
    if not initial or panel:resolvePlayerSide(player,{})~=initial.side then return fail("wrong_or_unmapped_morale_player") end
    for key in pairs(request.modifiers) do
        if type(key)~="number" or key%1~=0 or key<1 or key>#request.modifiers then return fail("morale_modifiers_must_be_a_list") end
    end
    for index=1,#request.modifiers do
        if request.modifiers[index]==nil then return fail("morale_modifiers_must_be_a_list") end
    end
    local normalized={event_id=request.event_id,dice=request.dice,context_reviewed=true,
        evidence=request.evidence,modifiers=copy(request.modifiers)}
    local previous=batch.moraleSettled and batch.moraleSettled[request.event_id]
    if previous then
        if not equal(previous.request,normalized) then return fail("morale_event_conflicting_request") end
        return {ok=true,duplicate=true,result=copy(previous.result)}
    end
    if batch.pendingMorale then
        if not equal(batch.pendingMorale.request,normalized) then return fail("fire_morale_panel_pending") end
        return {ok=true,duplicate=true,result=copy(batch.pendingMorale.result)}
    end
    if panel.current and panel.result and panel.result.kind~="done" then return fail("other_panel_choice_pending") end
    local original=(batch.bindingGroups or {})[top] or {top}
    if not equal(original,selected.check_units) then return fail("morale_check_order_not_bound") end
    local guids,expected,stack,units={},{},{},{}
    for _,guid in ipairs(original) do
        local st=panel:unitState(guid)
        if not batch.postExpected or not equal(st,batch.postExpected[guid]) then return fail("post_fire_snapshot_changed",guid) end
        if batch.eliminations and batch.eliminations[guid] then
            if not st or st.strength~=0 or not st.removed or panel.adapter.positions[guid] then return fail("elimination_snapshot_changed",guid) end
        else
            if (not targetState(st) and not validGun(st)) or not nonempty(st.state) or st.hex~=initial.hex then return fail("surviving_unit_state_required",guid) end
            guids[#guids+1]=guid;expected[guid]=st
            stack[#stack+1]={id=guid,morale=st.morale,state=st.state,formation=st.formation}
            local unit=copy(st);unit.id=guid;units[#units+1]=unit
        end
    end
    if #guids==0 or not groupBound(panel,guids,initial.hex) then return fail("post_fire_stack_changed") end
    for _,entry in ipairs(batch.final.followups.shifts or {}) do
        if entry.target_hex==initial.hex and entry.shifts and next(entry.shifts) then return fail("fire_result_shift_pending",top) end
    end
    for _,check in ipairs(batch.final.followups.morale or {}) do
        if check==selected then break end
        for _,id in ipairs(check.check_units) do
            if includes(guids,id) and check.required then
                local settled=batch.moraleSettled and batch.moraleSettled[check.event_id]
                if not settled then return fail("earlier_morale_event_pending",check.event_id) end
                for _,displaced in ipairs(settled.result.displace or {}) do
                    if not (batch.displacements and batch.displacements[check.event_id] and batch.displacements[check.event_id][displaced]) then
                        return fail("earlier_morale_displacement_pending",check.event_id)
                    end
                end
            end
        end
    end
    local event=copy(selected.event)
    if type(event)~="table" or type(event.reasons)~="table" then return fail("morale_event_missing") end
    local command,corps
    if #original>1 then
        if not stacking then return fail("stacking_morale_resolver_missing") end
        command=stacking.commandStackModifier({units=units,has_leader=false})
        corps=stacking.corpsMoraleModifier({units=units,common_commander=false})
        if command.status~="ok" or corps.status~="ok" then return fail("stacking_morale_modifier_missing") end
    end
    local known={}
    for _,guid in ipairs(guids) do
        local st=expected[guid]
        known[guid]={}
        for _,reason in ipairs((event.reasons[guid] or {}).list or {}) do known[guid][reason.source]=true end
        local stateMod=({disorder=-3,pgd=-6})[st.state]
        local computed={current_morale_state=stateMod or 0}
        if command then
            computed.command_stack=command.modifier
            computed.corps_stack=corps.modifier
            computed.old_guard_stack=corps.per_unit_bonus[guid] or 0
        end
        for source,value in pairs(computed) do
            if known[guid][source] then return fail("computed_morale_modifier_conflict",source) end
            known[guid][source]=true
            if value~=0 then
                local add=morale.addReason(event,{unit=guid,source=source,value=value})
                if not add.ok then return fail("computed_morale_modifier_invalid",add) end
            end
        end
    end
    for _,reason in ipairs(normalized.modifiers) do
        local guid=type(reason)=="table" and (reason.unit or (#guids==1 and guids[1]))
        if not guid or not known[guid] or not nonempty(reason.source) or known[guid][reason.source] then
            return fail("morale_modifier_invalid_or_duplicate")
        end
        known[guid][reason.source]=true
        local add=morale.addReason(event,{unit=guid,source=reason.source,value=reason.value})
        if not add.ok then return fail("morale_modifier_invalid",add) end
    end
    local result=morale.resolve(event,{dice=request.dice,stack=stack})
    if result.status~="ok" then return fail("morale_unresolved",result) end
    local patches={}
    for index,outcome in ipairs(result.results) do
        local guid=guids[index]
        patches[#patches+1]={guid=guid,state=outcome.next_state or expected[guid].state}
    end
    local guid=guids[1]
    local record={event_id=request.event_id,guid=guid,guids=guids,request=normalized,result=result,
        expected=expected[guid],expected_units=expected}
    local act=panel.session.newAction({id="fire-morale-"..batch.id.."-"..tostring(selectedIndex),step="fire_morale",side=initial.side,options={{id="apply",label="落实射击后士气检定"}},
        fire_morale_batch=batch.id,fire_morale=record,
        effects={units=patches,log="射击后士气 "..request.event_id.." 骰点 "..tostring(request.dice)}})
    local oldCurrent,oldResult=panel.current,panel.result
    local shown=panel:present(act)
    if not shown.ok then panel.current, panel.result=oldCurrent,oldResult; return shown end
    batch.pendingMorale=copy(record)
    return {ok=true,result=copy(result),panel=shown}
end
-- 11.1.5 / 13.2.4 / 18.10.4: displace by retreat priority; legal friendly
-- stacks are joined bottom-most without changing facing/formation, while
-- illegal stacks, missing title data and removal stay explicit pending results.
local function displacementStep(api,panel,map,u,origin,expected,enemies,spec,choices)
    return api.move.retreatStep({map=map,chart=spec.chart,unit=u,start=origin,mode="flinch",
        choices=choices or {},enemies=enemies,visited=spec.visited or {},
        distance=function(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end})
end
local function isLeaderUnit(st)
    local arm=st and (st.arm or st.kind)
    return arm=="leader" or arm=="general"
end
local function validateDisplacementStack(api,panel,map,u,guid,origin,to,occupants)
    local terrain=map.terrain(to)
    local terrainName=type(terrain)=="table" and terrain.terrain or terrain
    local battle={}
    for _,other in ipairs(occupants) do
        if not isLeaderUnit(other) then battle[#battle+1]=other end
    end
    if #battle==0 then
        return {ok=true,stack={status="ok",reason="single_or_leaders_only"}}
    end
    for _,other in ipairs(battle) do
        if u.formation~=nil and other.formation~=nil and u.formation~=other.formation then
            return fail("displacement_stack_incompatible",{reason="formation_mismatch",unit=other.id or other.guid})
        end
        if u.facing~=nil and other.facing~=nil and not equal(u.facing,other.facing) then
            return fail("displacement_stack_incompatible",{reason="facing_mismatch",unit=other.id or other.guid})
        end
    end
    local title=api.title_movement.context(api,{from=origin,to=to},u,{map=map,existing_units=occupants,
        zones={},enemy_combat_hexes={}})
    local mover=copy(u);mover.id=guid
    local units={mover}
    for _,other in ipairs(occupants) do
        local rec=copy(other);rec.id=rec.id or rec.guid;units[#units+1]=rec
    end
    local chart=type(title)=="table" and title.ok~=false and title.stacking and title.stacking.chart or nil
    if not chart and api.title_movement and type(api.title_movement.displacementStackChart)=="function" then
        chart=api.title_movement.displacementStackChart(api,terrainName,units)
    end
    if not chart then return fail("displacement_stack_context_missing",title) end
    local checked=api.stacking.checkStack({units=units,terrain=terrainName,chart=chart,
        voluntary=false,hex=to})
    if checked.status~="ok" then
        if checked.reason=="over_limit" then return fail("displacement_stack_capacity_exceeded",checked) end
        return fail("displacement_stack_incompatible",checked)
    end
    if api.stacking.checkMultiHex then
        local multi=api.stacking.checkMultiHex({units=units})
        if multi and multi.status~="ok" and multi.status~="missing" then
            return fail("displacement_stack_incompatible",multi)
        end
    end
    return {ok=true,stack=checked}
end
function M.displace(api,panel,player,spec)
    local batch=current(panel)
    if not batch or batch.stage~="applied" or type(spec)~="table" or not nonempty(spec.event_id)
        or not nonempty(spec.guid) or spec.context_reviewed~=true or not nonempty(spec.evidence)
        or type(spec.zones)~="table" or spec.charge_zone_clear~=true then return fail("reviewed_displacement_context_required") end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    local settled=batch.moraleSettled and batch.moraleSettled[spec.event_id]
    if not settled or not includes(settled.result.displace,spec.guid) then return fail("mixed_morale_displacement_not_pending") end
    local u=panel:unitState(spec.guid)
    if not u or panel:resolvePlayerSide(player,{})~=u.side then return fail("wrong_or_unmapped_displacement_player") end
    local arm=u.arm or u.kind
    if arm~="infantry" and arm~="cavalry" and arm~="artillery" then return fail("displacement_requires_battle_unit") end
    local index,rank
    for n,check in ipairs(batch.final.followups.morale) do if check.event_id==spec.event_id then index=n end end
    for n,guid in ipairs(settled.guids or {}) do if guid==spec.guid then rank=n end end
    if not index or not rank then return fail("displacement_receipt_unbound") end
    local id="fire-displace-"..batch.id.."-"..tostring(index).."-"..tostring(rank)
    local request={event_id=spec.event_id,guid=spec.guid,to=spec.to,context_reviewed=true,evidence=spec.evidence,
        zones=copy(spec.zones),charge_zone_clear=true,path=copy(spec.path)}
    local previous=panel.ruleReceipts[id]
    local proposal=panel.ruleReceipts[id.."-proposal"]
    if proposal and not equal(proposal.request,request) then return fail("displacement_proposal_conflict") end
    if previous then
        if not equal(previous.request,request) then return fail("displacement_request_conflict") end
        return {ok=true,duplicate=true,action_id=id,result=copy(previous.result)}
    end
    if panel.current and panel.result and panel.result.kind~="done" then
        local active=panel.current.action
        if active and (active.id==id or active.id==id.."-proposal") and active.rule_commit and equal(active.rule_commit.request,request) then
            return {ok=true,duplicate=true,action_id=active.id,result=copy(active.rule_commit.result)}
        end
        return fail("other_panel_choice_pending")
    end
    local done=(batch.displacements or {})[spec.event_id] or {}
    local remaining,guids={},{}
    local origin=settled.expected.hex
    -- 17.1.4 的整堆士气回执会改写同格其它单位的状态（含 PGD 连带的阵型）。这类已落账的变更
    -- 不算快照漂移，但除 state/formation 外必须与批次快照一致，且下一状态必须出自回执结果。
    local function receiptedMoraleState(guid,st,expected)
        if type(expected)~="table" then return false end
        local explained=false
        for _,rec in pairs(panel.ruleReceipts or {}) do
            if rec.kind=="opportunity_casualty_morale" and type(rec.result)=="table"
                and type(rec.result.results)=="table" then
                for _,entry in ipairs(rec.result.results) do
                    if entry.id==guid and st.state==(entry.next_state or expected.state) then explained=true end
                end
            end
        end
        if not explained then return false end
        local differing=false
        for key,value in pairs(st) do
            if key~="state" and key~="formation" and not equal(value,expected[key]) then differing=true end
        end
        for key,value in pairs(expected) do
            if key~="state" and key~="formation" and st[key]==nil and value~=nil then differing=true end
        end
        return not differing
    end
    for _,guid in ipairs(settled.guids) do
        if not done[guid] then
            local st=panel:unitState(guid)
            local reacting=guid==spec.guid and proposal~=nil
            if (not reacting and not equal(st,batch.postExpected[guid]) and not receiptedMoraleState(guid,st,batch.postExpected[guid]))
                or not validDisplacementState(st) or st.hex~=origin then
                return fail("displacement_stack_snapshot_changed",guid)
            end
            local rec=copy(st);rec.id=guid;remaining[#remaining+1]=rec;guids[#guids+1]=guid
        end
    end
    if not groupBound(panel,guids,origin) then return fail("displacement_stack_occupancy_changed") end
    local order=api.stacking.displacementOrder(remaining)
    local nextGuid
    for _,guid in ipairs(order or {}) do if includes(settled.result.displace,guid) then nextGuid=guid;break end end
    if nextGuid~=spec.guid then return fail("displacement_order_required",nextGuid) end
    local multiHex=u.multi_hex==true or (type(u.cells)=="table" and #u.cells>1)
    local startHex=spec.collapse_hex or origin
    if multiHex and type(u.cells)=="table" then
        local member=false
        for _,h in ipairs(u.cells) do if h==startHex then member=true end end
        if not member and startHex~=origin then return fail("multi_hex_displacement_collapse_hex_invalid",startHex) end
    end
    local resolved
    local eliminate
    local expected,enemies={},{}
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=hex or not nonempty(st.side) then return fail("board_occupancy_state_missing",guid) end
        expected[guid]=st
        local enemyArm=st.arm or st.kind
        if st.side~=u.side and (enemyArm=="infantry" or enemyArm=="cavalry" or enemyArm=="artillery") then
            if type(st.strength)~="number" or st.strength<=0 then return fail("enemy_unit_state_missing",guid) end
            enemies[#enemies+1]={id=guid,hex=hex,kind=enemyArm}
        end
    end
    -- 位移收场（零兵力、放列炮兵被迫位移、无合法撤退、出图、机会射击击毙）统一走这里：
    -- 生成 fire_displacement 回执，assembly 才会把 batch.displacements 记为已完成。
    eliminate=function(reason,planned)
        local receipt={kind="fire_displacement",fire_batch_id=batch.id,event_id=spec.event_id,guid=spec.guid,request=request,
            result={status="eliminated",reason=reason,removed=true,from=origin,step=planned},
            expected=expected,position_snapshot=copy(panel.adapter.positions)}
        if resolved then receipt.consumed_receipts=resolved.ids end
        local eliminatePatch={guid=spec.guid,strength=0,removed=true}
        if multiHex then eliminatePatch.cells={startHex};eliminatePatch.multi_hex=false end
        local action=panel.session.newAction({id=id,step="fire_displacement",side=u.side,
            options={{id="apply",label="确认位移结果：消灭并等待实体移除"}},rule_commit=receipt,
            effects={units={eliminatePatch},
                log="位移消灭 "..spec.guid.."（"..tostring(reason).."）"}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(receipt.result),panel=shown}
    end
    local zones={}
    for k,z in pairs(spec.zones) do
        if type(k)~="number" or k%1~=0 or k<1 or k>#spec.zones or type(z)~="table" then return fail("invalid_displacement_zones") end
    end
    for _,z in ipairs(spec.zones) do
        local st=expected[z.guid]
        local zarm=st and (st.arm or st.kind)
        if not st or st.side==u.side or (zarm~="infantry" and zarm~="artillery" and zarm~="cavalry")
            or not nonempty(z.hex) or not panel.adapter.coords.adjacent(st.hex,z.hex,panel.adapter.grid) then
            return fail("invalid_displacement_zone_source",z.guid)
        end
        zones[#zones+1]={unit={id=z.guid},side=st.side,arm=zarm,hex=z.hex}
    end
    if proposal then
        local step={actionId=id.."-proposal",step=1,guid=spec.guid,from=proposal.result.from or startHex,to=proposal.result.to,side=u.side}
        local res=api.reactionFlow.receipt(panel,step,{opportunity=proposal.result.opportunity,morale_checks={},
            special={proposal_id=id.."-proposal",record=proposal}})
        if not res.ok then return fail("displacement_opportunity_resolution_pending",res) end
        resolved=res
        u=panel:unitState(spec.guid)
        if u then expected[spec.guid]=u end
        -- 机会射击把被位移单位打掉时，位移这一步仍然要落账：必须走 eliminate 生成
        -- fire_displacement 回执，assembly 才会把 batch.displacements 记为已完成。
        -- 只 consume 后 return fail 会让该批次永久停在「待位移」，既不能位移也不能取消。
        if not u or u.removed==true or (type(u.strength)=="number" and u.strength<=0) then
            return eliminate("opportunity_fire_eliminated",nil)
        end
        arm=u.arm or u.kind
    end
    if type(u.strength)=="number" and u.strength<=0 then return eliminate("zero_strength",nil) end
    if arm=="artillery" and (u.artillery_state=="unlimbered" or u.formation=="unlimbered") then
        return eliminate("deployed_artillery_forced_displacement",nil) -- 16.7.5 / 18.10.4
    end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local retreatCtx=api.title_movement.retreatContext(api,map,u)
    if not retreatCtx.ok then return retreatCtx end
    local pathChoices=spec.path or (spec.to and {spec.to} or {})
    local planned=displacementStep(api,panel,retreatCtx.map,u,startHex,expected,enemies,
        {chart=retreatCtx.chart,visited=spec.visited or {}},pathChoices)
    if planned.status=="choice" or planned.status=="invalid" then
        return fail(planned.reason or "displacement_priority_choice_required",planned)
    end
    if planned.status~="ok" then return fail(planned.reason or "displacement_priority_unresolved",planned) end
    if planned.removed or planned.off_map or planned.surrender or not planned.next_hex then
        return eliminate(planned.off_map and "off_map" or "no_legal_retreat",planned)
    end
    local to=planned.next_hex
    if spec.to and spec.to~=to then return fail("explicit_displacement_destination_required",planned) end
    if spec.path and type(spec.path)=="table" and #spec.path>0 and spec.path[1]~=to then
        return fail("explicit_displacement_destination_required",planned)
    end
    if resolved and proposal.result.to~=to then return fail("displacement_opportunity_snapshot_changed",planned) end
    local occupants={}
    for other,st in pairs(expected) do
        if other~=spec.guid and st.hex==to and st.removed~=true then occupants[#occupants+1]=st end
    end
    local joined=validateDisplacementStack(api,panel,map,u,spec.guid,startHex,to,occupants)
    if not joined.ok then return joined end
    local check=api.opportunity.check({mover={id=spec.guid,side=u.side,kind=arm,state=u.state,formation=u.formation},
        action="leave",from=startHex,to=to,zones=zones})
    if check.status~="ok" then return fail("displacement_opportunity_resolution_pending",check) end
    local triggered=check.opportunity_fire or check.opportunity_reactions
    if resolved and not equal(check,proposal.result.opportunity) then
        return fail("displacement_opportunity_snapshot_changed",check)
    end
    if triggered and not resolved then
        if proposal then return fail("displacement_opportunity_resolution_pending") end
        if spec.propose_opportunity~=true then return fail("displacement_opportunity_resolution_pending",check) end
        local side
        for _,sources in ipairs({check.fire_sources or {},check.reaction_sources or {}}) do
            for _,source in ipairs(sources) do
                if not nonempty(source.side) or source.side==u.side or (side and source.side~=side) then
                    return fail("multi_side_displacement_opportunity_requires_resolver")
                end
                side=source.side
            end
        end
        if not side then return fail("displacement_opportunity_sources_missing") end
        local pending={status="pending",from=startHex,to=to,step=planned,opportunity=check,reaction_side=side,mover_side=u.side}
        local action=panel.session.newAction({id=id.."-proposal",step="fire_displacement_proposal",side=u.side,
            options={{id="apply",label="确认拟位移至 "..to.."，等待敌方机会反应"}},
            rule_commit={kind="fire_displacement_proposal",fire_batch_id=batch.id,event_id=spec.event_id,guid=spec.guid,
                side=u.side,request=request,result=pending,expected=expected,position_snapshot=copy(panel.adapter.positions)},
            effects={log="拟位移 "..spec.guid.." 至 "..to.."，等待敌方反应"}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id.."-proposal",result=copy(pending),panel=shown,stack_joined=#occupants}
    end
    if not triggered and proposal and not resolved then return fail("displacement_opportunity_snapshot_changed") end
    local result={status="ok",from=startHex,to=to,step=planned,opportunity=check,stack_joined=#occupants}
    if resolved then
        result.reaction_evidence=resolved.resolution and resolved.resolution.evidence or nil
        result.opportunity_declined=resolved.resolution and resolved.resolution.legacy_declined==true or false
        result.reaction_resolved=true
    end
    local receipt={kind="fire_displacement",fire_batch_id=batch.id,event_id=spec.event_id,guid=spec.guid,request=request,
        result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),
        position_moves={[spec.guid]={from=origin,to=to}}}
    if resolved then receipt.consumed_receipts=copy(resolved.ids) end
    local movePatch={guid=spec.guid,hex=to}
    if multiHex then movePatch.cells={to};movePatch.multi_hex=false end
    local action=panel.session.newAction({id=id,step="fire_displacement",side=u.side,
        options={{id="apply",label="保持朝向阵型位移至 "..to}},rule_commit=receipt,
        effects={units={movePatch},log="混合士气位移 "..spec.guid.." → "..to}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- Only the actually affected opposing player may explicitly decline all
-- sources of a proposed special displacement. No dice/casualties are invented.
function M.declineDisplacement(api,panel,player,spec)
    local batch=current(panel)
    if not batch or batch.stage~="applied" or type(spec)~="table" or not nonempty(spec.event_id)
        or not nonempty(spec.guid) or spec.decline~=true or not nonempty(spec.evidence) then
        return fail("explicit_displacement_reaction_decline_required")
    end
    local proposalId,proposal
    for id,record in pairs(panel.ruleReceipts) do
        if record.kind=="fire_displacement_proposal" and record.fire_batch_id==batch.id
            and record.event_id==spec.event_id and record.guid==spec.guid then
            if proposal then return fail("duplicate_displacement_proposal") end
            proposalId,proposal=id,record
        end
    end
    if not proposal or panel:resolvePlayerSide(player,{})~=proposal.result.reaction_side then
        return fail("wrong_or_unmapped_displacement_reaction_player")
    end
    local id=proposalId:gsub("%-proposal$","-decline")
    local request={proposal_id=proposalId,decline=true,evidence=spec.evidence}
    local existing=panel.ruleReceipts[id]
    if existing then
        if not equal(existing.request,request) then return fail("displacement_decline_conflict") end
        return {ok=true,duplicate=true,action_id=id,result=copy(existing.result)}
    end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    if not equal(proposal.position_snapshot,panel.adapter.positions) then return fail("displacement_proposal_position_changed") end
    for guid,expected in pairs(proposal.expected) do
        if not equal(panel:unitState(guid),expected) then return fail("displacement_proposal_state_changed",guid) end
    end
    local result={status="ok",declined=true,opportunity=copy(proposal.result.opportunity),from=proposal.result.from,to=proposal.result.to}
    local action=panel.session.newAction({id=id,step="fire_displacement_decline",side=proposal.result.reaction_side,
        options={{id="apply",label="明确放弃本次位移触发的所有机会反应"}},
        rule_commit={kind="fire_displacement_decline",fire_batch_id=batch.id,event_id=spec.event_id,guid=spec.guid,
            request=request,result=result,expected=copy(proposal.expected),position_snapshot=copy(proposal.position_snapshot)},
        effects={log="敌方放弃拟位移至 "..proposal.result.to.." 的机会反应"}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 18.14.1: only a caisson whose last shot was actually expended (not a
-- combat-damaged wreck) may retire to the battery box and be resupplied.
local function ammoReceipt(panel,id,request)
    local existing=panel.ruleReceipts[id]
    local current=panel.current and panel.current.action
    if not existing and current and current.id==id then existing=current.rule_commit end
    if not existing then return nil end
    if not equal(existing.request,request) then return fail("ammo_receipt_conflict") end
    return {ok=true,duplicate=true,action_id=id,result=copy(existing.result)}
end
function M.retireCaisson(panel,player,spec)
    local batch=current(panel)
    if not batch or batch.stage~="applied" or type(spec)~="table" or not nonempty(spec.guid) or spec.guid:find("|",1,true)
        or spec.battery_box_verified~=true or not nonempty(spec.evidence) then return fail("reviewed_exhausted_caisson_retirement_required") end
    local guid=spec.guid
    local st=panel:unitState(guid)
    if not st or panel:resolvePlayerSide(player,{})~=st.side then return fail("wrong_caisson_player") end
    local request={guid=guid,batch_id=batch.id,battery_box_verified=true,evidence=spec.evidence}
    local id="ammo-retire-"..batch.id.."-"..guid
    local duplicate=ammoReceipt(panel,id,request);if duplicate then return duplicate end
    if not includes(batch.final.ammo_exhausted,guid) or not batch.final.ammo_spent[guid] or not batch.postExpected
        or not equal(batch.postExpected[guid],st) or (st.arm or st.kind)~="caisson" or st.ammo~=0
        or st.wrecked==true or st.destroyed==true or st.removed==true then return fail("intact_exhausted_caisson_from_fire_phase_required") end
    local checked=panel.adapter:checkAmmoWagonRetirement(guid);if not checked.ok then return checked end
    local result={status="ok",guid=guid,rule="18.14.1",destination="battery_box"}
    local action=panel.session.newAction({id=id,step="retire_caisson",side=st.side,
        options={{id="apply",label="确认完整耗尽弹药车进入炮连栏"}},
        rule_commit={kind="ammo_wagon_retire",guid=guid,fire_batch_id=batch.id,request=request,result=result,expected={[guid]=st}},
        effects={units={{guid=guid,removed=true,ammo_status="battery_box"}},log="耗尽弹药车退至炮连栏 "..guid}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.resupplyCaisson(api,panel,player,spec)
    if not panel or type(spec)~="table" or not nonempty(spec.guid) or spec.guid:find("|",1,true)
        or not nonempty(spec.turn_id) or spec.turn_id:find("|",1,true) or spec.context_reviewed~=true or not nonempty(spec.evidence)
        or spec.phase~="reorganization" then return fail("reviewed_reorganization_turn_required") end
    local st=panel:unitState(spec.guid)
    if not st or panel:resolvePlayerSide(player,{})~=st.side then return fail("wrong_caisson_player") end
    local id="ammo-resupply-"..#spec.turn_id..":"..spec.turn_id..":"..spec.guid
    local request={guid=spec.guid,turn_id=spec.turn_id,phase=spec.phase,dice=spec.dice,evidence=spec.evidence,
        context_reviewed=true,edition=spec.edition,ordinary_resupply=spec.ordinary_resupply}
    local duplicate=ammoReceipt(panel,id,request);if duplicate then return duplicate end
    local batch=current(panel)
    if batch and (batch.stage~="applied" and batch.stage~="cancelled" or batch.stage=="applied" and outstanding(batch)) then
        return fail("fire_phase_followups_pending")
    end
    if (st.arm or st.kind)~="caisson" or st.ammo~=0 or st.removed~=true or st.ammo_status~="battery_box"
        or panel.adapter.positions[spec.guid] or st.wrecked==true or st.destroyed==true then return fail("intact_caisson_in_battery_box_required") end
    local retired
    for _,receipt in pairs(panel.ruleReceipts) do
        if receipt.kind=="ammo_wagon_retire" and receipt.guid==spec.guid then retired=true end
    end
    if not retired then return fail("caisson_retirement_receipt_missing") end
    local rule=api.title_movement.caissonResupplyRule(spec)
    if not rule then return fail("title_resupply_context_unverified") end
    local result=api.artillery.resupply({gun={unit=spec.guid},die=spec.dice,success_dice=rule.success_dice})
    if result.status~="ok" then return fail("caisson_resupply_rule_unresolved",result) end
    result.title_rule=rule.rule;result.next_phase=result.resupplied and "reinforcement" or nil
    local patches={}
    if result.resupplied then patches[1]={guid=spec.guid,ammo_status="reinforcement_pending"} end
    local action=panel.session.newAction({id=id,step="resupply_caisson",side=st.side,
        options={{id="apply",label=result.resupplied and "再补给成功，等待下次增援签返场" or "再补给失败，本回合不得重试"}},
        rule_commit={kind="ammo_resupply",guid=spec.guid,request=request,result=result,expected={[spec.guid]=st}},
        effects={units=patches,log="弹药车再补给 "..spec.turn_id.." "..tostring(spec.dice)}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.returnCaisson(api,panel,player,spec)
    if not panel or type(spec)~="table" or not nonempty(spec.guid) or spec.guid:find("|",1,true)
        or not nonempty(spec.resupply_turn_id) or spec.resupply_turn_id:find("|",1,true)
        or not nonempty(spec.draw_id) or spec.draw_id:find("|",1,true) or spec.phase~="reinforcement"
        or spec.next_draw_verified~=true or spec.context_reviewed~=true or not nonempty(spec.evidence)
        or not nonempty(spec.station_hex) or spec.station_verified~=true then return fail("reviewed_next_reinforcement_station_required") end
    local guid=spec.guid
    local st=panel:unitState(guid)
    if not st or panel:resolvePlayerSide(player,{})~=st.side then return fail("wrong_caisson_player") end
    local id="ammo-return-"..#spec.resupply_turn_id..":"..spec.resupply_turn_id..":"..guid
    local request={guid=guid,resupply_turn_id=spec.resupply_turn_id,draw_id=spec.draw_id,phase=spec.phase,next_draw_verified=true,
        context_reviewed=true,evidence=spec.evidence,station_hex=spec.station_hex,station_verified=true,
        station_side=spec.station_side,station_corps=spec.station_corps,imperial_guard=spec.imperial_guard}
    local duplicate=ammoReceipt(panel,id,request);if duplicate then return duplicate end
    local resupply=panel.ruleReceipts["ammo-resupply-"..#spec.resupply_turn_id..":"..spec.resupply_turn_id..":"..guid]
    if not resupply or not resupply.result.resupplied or not equal(resupply.postExpected[guid],st) then
        return fail("successful_resupply_receipt_required")
    end
    local batch=current(panel)
    if batch and (batch.stage~="applied" and batch.stage~="cancelled" or batch.stage=="applied" and outstanding(batch)) then
        return fail("fire_phase_followups_pending")
    end
    local checked=panel.adapter:observeAmmoWagonOffboard(guid)
    if not checked.ok then return checked end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local rule=api.title_movement.caissonReturnRule(st,spec,map)
    if not rule then return fail("verified_matching_corps_station_and_capacity_required") end
    for other,hex in pairs(panel.adapter.positions) do if hex==spec.station_hex then return fail("reinforcement_station_occupied",other) end end
    local result={status="ok",rule=rule.rule,hex=spec.station_hex,capacity=rule.capacity}
    local action=panel.session.newAction({id=id,step="return_caisson",side=st.side,
        options={{id="apply",label="增援签：返场并补满 "..tostring(rule.capacity).." 发"}},
        rule_commit={kind="ammo_return",guid=guid,request=request,result=result,expected={[guid]=st},
            position_snapshot=copy(panel.adapter.positions),offboard_position=checked.point},
        effects={units={{guid=guid,hex=spec.station_hex,ammo=rule.capacity,ammo_status="on_board",removed=false}},
            log="增援签弹药车返场 "..guid.." 至 "..spec.station_hex}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.cancel(panel)
    local batch=current(panel)
    if not batch or batch.stage=="applied" or panel.pendingWriteback then return fail("fire_phase_not_cancellable") end
    if panel.current and panel.current.action and panel.current.action.fire_phase_id==batch.id then
        if panel.current.action.decision then return fail("fire_phase_already_decided") end
        panel.current=nil; panel.result=nil; panel:hidePanel()
    end
    batch.stage="cancelled"
    return {ok=true,id=batch.id}
end

-- 18.15.2–3 optional detachment: prepare a genuine three-battery
-- attack and lock actual scatter dice. The eventual fire/ignition action
-- is a separate stage: never consume ammo or inflict synthetic losses here.
function M.presentHowitzerPlan(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or not nonempty(spec.id) or spec.id:find("|",1,true)
        or not nonempty(spec.side) or panel:resolvePlayerSide(player,{})~=spec.side or type(spec.guns)~="table" or #spec.guns~=3
        or not nonempty(spec.target_hex) or type(spec.directions)~="table" or #spec.directions~=6
        or spec.context_reviewed~=true or spec.marker_reviewed~=true or not nonempty(spec.evidence) then
        return fail("reviewed three-battery howitzer plan required")
    end
    local option=api.howitzerFire.options(spec.opts)
    if option.status~="ok" or option.optional.howitzer~=true then return fail("howitzer optional rule not enabled",option) end
    local command=spec.command_state
    if type(command)~="table" or type(command.turn)~="number" or command.turn%1~=0 or type(command.hour)~="number"
        or command.minute~=0 then return fail("actual whole-hour command phase required") end
    local chit=api.command.currentChit(copy(command))
    if command.phase~="fire" and not (command.phase=="movement" and chit and chit.kind=="action" and chit.action=="artillery"
        and (not chit.side or chit.side==spec.side)) then return fail("howitzer attack requires fire phase or actual artillery chit") end
    local function die(n)return type(n)=="number" and n%1==0 and n>=1 and n<=6 end
    if not die(spec.direction_die) or not die(spec.distance_die) or spec.directions[1]~=spec.marker_one_edge then
        return fail("actual scatter marker orientation and two distinct d6 rolls required")
    end
    local geometry={"E","SE","SW","W","NW","NE"}
    local order={};for i,d in ipairs(geometry) do order[d]=i end
    local step
    for i,d in ipairs(spec.directions) do
        if not order[d] then return fail("invalid scatter marker edge",d) end
        local nextDir=spec.directions[i%6+1]
        if not order[nextDir] then return fail("invalid scatter marker edge",nextDir) end
        local n=(order[nextDir]-order[d])%6
        if (n~=1 and n~=5) or (step and n~=step) then return fail("scatter marker directions must cover six cyclic edges") end
        step=n
    end
    local id="howitzer-plan-"..#spec.id..":"..spec.id
    local request={id=spec.id,side=spec.side,turn=command.turn,hour=command.hour,phase=command.phase,chit=chit and chit.id or nil,
        guns=copy(spec.guns),target_hex=spec.target_hex,optional=copy(option.optional),directions=copy(spec.directions),
        marker_one_edge=spec.marker_one_edge,direction_die=spec.direction_die,distance_die=spec.distance_die,
        context_reviewed=true,marker_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id]
    local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then
        if not equal(prior.request,request) then return fail("howitzer plan receipt conflict") end
        return {ok=true,duplicate=true,result=copy(prior.result),action_id=id}
    end
    if occupiedHowitzerPending(panel) then return fail("occupied howitzer consequences pending") end
    local expected={}
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=hex or not nonempty(st.side) then return fail("complete actual howitzer board required") end
        expected[guid]=st
    end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if not map or type(map.exists)~="function" or type(map.terrain)~="function" or not map.exists(spec.target_hex) then
        return fail("verified howitzer target map required")
    end
    local seen,hexes,participants={}, {},{}
    local longFire,noLos,far,special=0,false,false,false
    for k in pairs(spec.guns) do if type(k)~="number" or k%1~=0 or k<1 or k>3 then return fail("three-battery list must be dense") end end
    for _,d in ipairs(spec.guns) do
        if type(d)~="table" or not nonempty(d.guid) then return fail("howitzer gun ID required") end
        local st=expected[d.guid]
        if not validGun(st) or seen[d.guid] or st.side~=spec.side or type(d.los)~="boolean"
            or hexes[st.hex] or not singleBound(panel,d.guid,st) then return fail("distinct bound deployed howitzer detachment guns required",d.guid) end
        seen[d.guid]=true;hexes[st.hex]=true
        for _,receipt in pairs(panel.ruleReceipts) do
            if receipt.kind=="howitzer_plan" and receipt.request.turn==command.turn then
                for _,old in ipairs(receipt.request.guns) do if old.guid==d.guid then return fail("battery already assigned to howitzer this turn",d.guid) end end
            end
        end
        local part=api.title_fire_tables.howitzerParticipant(api,panel,{guid=d.guid,target_hex=spec.target_hex,supply=d.supply})
        if not part.ok then return part end
        for guid,u in pairs(expected) do
            local arm=u.arm or u.kind
            if u.side~=st.side and (arm=="infantry" or arm=="artillery" or arm=="cavalry") and not u.removed
                and type(u.strength)=="number" and u.strength>0 then
                local route=panel.adapter.coords.route(st.hex,u.hex,panel.adapter.grid)
                if not route.ok then return fail("howitzer enemy distance unverified",guid) end
                if route.steps<=part.range.short then return fail("enemy within battery short range",d.guid) end
            elseif u.side==st.side and (arm=="leader" or arm=="general") and u.hex==st.hex and not u.removed then
                local desc=panel.adapter:describeGuid(guid)
                if desc.unitId and u.unitId and desc.unitId~=u.unitId then return fail("howitzer leader binding conflict",guid) end
                local facts=panel.leaderFacts
                local key=desc.unitId or u.unitId
                local fact=type(facts)=="table" and type(facts.byUnitId)=="function" and key and facts.byUnitId(key)
                if not fact or fact.side~=st.side then return fail("howitzer stacked leader facts unverified",guid) end
                if fact.special_artillery then special=true end
            end
        end
        participants[#participants+1]=part;longFire=longFire+part.long_fire
        noLos=noLos or not d.los;far=far or part.distance>=6
    end
    -- 18.15.3: raw direction die and a separately modified distance die.
    -- Only the verified printed drift table determines the distance.
    local shift=(noLos and 2 or 0)+(far and 1 or 0)-(special and 1 or 0)
    local modified=spec.distance_die+shift
    local direction=spec.directions[spec.direction_die]
    local drift=api.howitzerFire.scatter({opts=spec.opts,dice=modified,dice_scale="zero_to_nine",
        table=api.table("anxxx.howitzer_drift"),direction=direction,target={hex=spec.target_hex}})
    if drift.status~="result" or not drift.drift or type(drift.drift.distance)~="number" then return fail("howitzer scatter table unresolved",drift) end
    local landing=spec.target_hex
    local path={landing}
    for _=1,drift.drift.distance do
        landing=panel.adapter.coords.neighbor(landing,direction,panel.adapter.grid)
        if not landing or not map.exists(landing) then return fail("howitzer scattered outside verified map",path) end
        path[#path+1]=landing
    end
    local terrain=map.terrain(landing)
    if type(terrain)~="table" or not nonempty(terrain.terrain) then return fail("howitzer landing terrain unknown") end
    local occupants={}
    for guid,u in pairs(expected) do if u.hex==landing then occupants[#occupants+1]=guid end end
    table.sort(occupants)
    local result={status="scatter_resolved_fire_pending",participants=participants,long_fire=longFire,ammo_spent=0,
        original_target=spec.target_hex,target_hex=landing,terrain=copy(terrain),occupants=occupants,path=path,drift=drift.drift,
        distance_die=spec.distance_die,modified_distance=modified,direction_die=spec.direction_die,shift=shift,
        modifiers={no_los=noLos,range_six_or_more=far,special_artillery_leader=special},optional=copy(option.optional)}
    local action=panel.session.newAction({id=id,step="howitzer_plan",side=spec.side,options={{id="apply",label="确认榴弹炮分队散射目标 "..landing}},
        rule_commit={kind="howitzer_plan",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)},
        effects={log="榴弹炮散射方案 "..spec.id.." / "..landing}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end


-- 18.15.3/5 empty scatter hex: no casualties, but still a natural
-- fire roll and a real marker when a verified town/village ignites.
function M.presentHowitzerEmptyResult(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or not nonempty(spec.plan_id)
        or spec.context_reviewed~=true or not nonempty(spec.evidence) then return fail("reviewed howitzer empty-result inputs required") end
    local planId="howitzer-plan-"..#spec.plan_id..":"..spec.plan_id
    local plan=panel.ruleReceipts[planId]
    if not plan or plan.kind~="howitzer_plan" or panel:resolvePlayerSide(player,{})~=plan.request.side then
        return fail("confirmed howitzer plan and correct player required")
    end
    local id="howitzer-result-"..#spec.plan_id..":"..spec.plan_id
    local request={plan_id=spec.plan_id,dice=spec.dice,marker_guid=spec.marker_guid,marker_reviewed=spec.marker_reviewed,context_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id]
    local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then
        if not equal(request,prior.request) then return fail("howitzer result receipt conflict") end
        return {ok=true,duplicate=true,result=copy(prior.result),action_id=id}
    end
    if plan.result.status~="scatter_resolved_fire_pending" or #(plan.result.occupants or {})~=0 then
        return fail("occupied scatter target requires combined real fire casualties")
    end
    local expected={}
    local hex=plan.result.target_hex
    for guid,pos in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=pos or pos==hex then return fail("scatter target occupancy changed",guid) end
        expected[guid]=st
    end
    if not equal(expected,plan.postExpected or plan.expected) then return fail("howitzer plan board snapshot changed") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local terrain=map and map.terrain(hex)
    if not equal(terrain,plan.result.terrain) then return fail("howitzer landing terrain changed") end
    local flammable=api.title_fire_tables.howitzerFlammable(api,terrain)
    if flammable==nil then return fail("howitzer landing flammability not verified") end
    local burning
    for _,marker in pairs(panel.markers or {}) do
        if marker.kind=="fire" and marker.hex==hex and marker.present~=false and marker.state=="burning" then
            if burning then return fail("duplicate physical fire markers") end
            burning=marker
        end
    end
    local result=api.howitzerFire.ignition({opts={optional=plan.result.optional},attack="howitzer",turn=plan.request.turn,
        target={hex=hex,terrain=terrain.terrain,terrain_flammable=flammable,already_lit=burning~=nil,units={}},dice=spec.dice})
    if result.status~="result" and result.status~="ok" and result.status~="none" then return fail("howitzer ignition unresolved",result) end
    local markers={}
    if result.marker_added then
        local guid=spec.marker_guid
        if spec.marker_reviewed~=true or not nonempty(guid) or panel.adapter.positions[guid] then return fail("reviewed actual separate fire marker GUID required") end
        for _,marker in pairs(panel.markers or {}) do if marker.guid==guid and marker.present~=false then return fail("fire marker already used") end end
        local _,obj,point=panel.adapter:_object(guid)
        local place=point and panel.adapter:_hexFromWorld(point)
        if not obj or not place or not place.ok or place.hex~=hex then return fail("actual fire marker must be at scattered hex",hex) end
        local marker=copy(result.marker);marker.id="howitzer-fire:"..hex;marker.guid=guid;marker.kind="fire"
        markers.add={marker};result.actual_marker=copy(marker);result.marker_key=marker.id.."|"..guid
    elseif spec.marker_guid~=nil then return fail("no extra fire marker without new ignition") end
    result.target_hex=hex;result.ammo_spent=0;result.ordinary_casualties=0
    local action=panel.session.newAction({id=id,step="howitzer_empty_result",side=plan.request.side,
        options={{id="apply",label=result.marker_added and "落实空格起火标记" or "落实空格榴弹炮结果"}},
        rule_commit={kind="howitzer_empty_result",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)},
        effects={markers=markers,log="榴弹炮空格结算 "..hex.." / "..tostring(spec.dice)}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end


-- Optional detached howitzer: a single ordinary column on verified Clear
-- terrain has direction-independent defense. The agreed scatter receipt
-- supplies the *only* firepower and landing hex (18.15.2.1/3/4).
local function howitzerId(id)
    if not nonempty(id) or id:find("|",1,true) then return nil end
    return "howitzer-result-"..#id..":"..id
end
local function howitzerBoard(panel)
    local expected={}
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=hex or not nonempty(st.side) then return nil end
        expected[guid]=st
    end
    return expected
end
function M.howitzerOccupiedStatus(panel,planId)
    local id=howitzerId(planId)
    local rec=id and panel and panel.ruleReceipts[id]
    if not rec or rec.kind~="howitzer_occupied_result" then return fail("confirmed occupied howitzer result required") end
    local guid=rec.result.target_guid
    if rec.result.strength_after==0 then
        local removal=panel.ruleReceipts["eliminate-"..guid]
        local st=panel:unitState(guid)
        if removal and removal.kind=="elimination" and equal(removal.expected[guid],rec.postExpected[guid])
            and equal(removal.postExpected[guid],st) and st.removed and not panel.adapter.positions[guid] then
            return {ok=true,stage="complete",guid=guid}
        end
        return {ok=true,stage="removal_pending",guid=guid}
    end
    -- 18.15.5/12.12.2: an already-disordered occupant routs immediately
    -- on a new ignition, independently of any casualty morale die.
    local rout=panel.ruleReceipts[id.."-rout"]
    if rec.result.automatic_fire_rout and (not rout or rout.kind~="howitzer_occupied_rout") then
        return {ok=true,stage="rout_pending",guid=guid,automatic_fire_rout=true}
    end
    if rec.result.morale_required then
        local morale=panel.ruleReceipts[id.."-morale"]
        if not morale or morale.kind~="howitzer_occupied_morale" then return {ok=true,stage="morale_pending",guid=guid} end
        if not rec.result.automatic_fire_rout and morale.result.results[1].next_state=="pgd" then
            if not rout or rout.kind~="howitzer_occupied_rout" then return {ok=true,stage="rout_pending",guid=guid} end
        end
    end
    return {ok=true,stage="complete",guid=guid}
end
occupiedHowitzerPending=function(panel)
    for _,rec in pairs(panel.ruleReceipts or {}) do
        if rec.kind=="howitzer_occupied_result" then
            local status=M.howitzerOccupiedStatus(panel,rec.request.plan_id)
            if not status.ok or status.stage~="complete" then return true end
        end
    end
    return false
end
function M.presentHowitzerOccupiedResult(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or spec.context_reviewed~=true
        or not nonempty(spec.evidence) then return fail("reviewed occupied howitzer result required") end
    local id=howitzerId(spec.plan_id)
    local plan=id and panel.ruleReceipts["howitzer-plan-"..#spec.plan_id..":"..spec.plan_id]
    if not plan or plan.kind~="howitzer_plan" or panel:resolvePlayerSide(player,{})~=plan.request.side then
        return fail("confirmed howitzer plan and correct player required") end
    local request={plan_id=spec.plan_id,dice=spec.dice,marker_guid=spec.marker_guid,marker_reviewed=spec.marker_reviewed,context_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id]
    local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then
        if prior.kind~="howitzer_occupied_result" or not equal(request,prior.request) then return fail("howitzer result receipt conflict") end
        return {ok=true,duplicate=true,result=copy(prior.result),action_id=id}
    end
    local batch=current(panel)
    if occupiedHowitzerPending(panel) or batch and (batch.stage=="open" or batch.stage=="presented" or batch.stage=="applied" and outstanding(batch)) then
        return fail("other actual fire consequences pending") end
    if plan.result.status~="scatter_resolved_fire_pending" or #(plan.result.occupants or {})~=1 then
        return fail("single actual occupied scatter target required") end
    local guid=plan.result.occupants[1];local hex=plan.result.target_hex
    local expected=howitzerBoard(panel)
    if not expected or not equal(expected,plan.postExpected or plan.expected) then return fail("howitzer plan board snapshot changed") end
    local target=expected[guid];local map=spec.map or api.newTitleMap(spec.edge_review)
    local terrain=map and map.terrain(hex)
    if not equal(terrain,plan.result.terrain) or type(terrain)~="table" or (terrain.terrain~="Clear" and terrain.terrain~="Village")
        or api.title_fire_tables.howitzerFlammable(api,terrain)==nil then return fail("occupied target terrain unresolved") end
    local alreadyDisordered=target and target.state=="disorder" and terrain.terrain=="Village" and (spec.dice==65 or spec.dice==66)
    if not validUnit(target) or target.hex~=hex or target.formation~="column" or (target.state~="good" and not alreadyDisordered)
        or target.in_assault~=false or target.assault_target~=false or not singleBound(panel,guid,target)
        or target.morale==nil then return fail("single ordinary bound good infantry column required") end
    -- No assumption about additional artillery leader fire bonuses. This
    -- narrow path accepts only batteries with no stacked officer at all.
    for _,gun in ipairs(plan.result.participants) do
        for _,u in pairs(expected) do
            if u.hex==gun.hex and (u.arm=="leader" or u.arm=="general" or u.kind=="leader" or u.kind=="general") then
                return fail("occupied howitzer leader fire bonus requires separate review") end
        end
    end
    local lookup=api.title_fire_tables.howitzerColumnLookups(api,target,terrain.terrain)
    if not lookup.ok then return lookup end
    local shot=api.fire.resolve({firepower=plan.result.long_fire,defense=lookup.defense,dice=spec.dice,table=lookup.combat,dice_shift=lookup.density})
    if not accepted(shot) or not shot.effects or type(shot.effects.losses)~="number" then return fail("occupied howitzer combat unresolved",shot) end
    local allocation=api.casualty.allocate({event=id,cause="fire_combat",losses=shot.effects.losses,
        stack={{id=guid,kind="infantry",strength=target.strength,base=target.base,echelon=target.echelon,capabilities=copy(target.capabilities)}},
        attack={kind="artillery",band="long"}})
    if (allocation.status~="ok" and allocation.status~="incomplete") or allocation.applied~=math.min(shot.effects.losses,target.strength) then
        return fail("occupied howitzer loss allocation unresolved",allocation) end
    local strength=target.strength-allocation.applied
    local result={status="ok",target_guid=guid,target_hex=hex,target_side=target.side,firepower=plan.result.long_fire,defense=lookup.defense,
        rolled=shot,allocation=allocation,strength_after=strength,ammo_spent=0,morale_required=strength>0 and allocation.morale.required==true}
    -- Natural dice are independent of the fire combat modifier. A new
    -- fire immediately disorders the surviving good-order occupant (18.15.5).
    -- 17.3.1 casualty morale follows against that actual current state.
    local burning
    for _,marker in pairs(panel.markers or {}) do
        if marker.kind=="fire" and marker.hex==hex and marker.present~=false and marker.state=="burning" then
            if burning then return fail("duplicate physical fire markers") end
            local _,obj,point=panel.adapter:_object(marker.guid)
            local place=point and panel.adapter:_hexFromWorld(point)
            if not obj or not place or not place.ok or place.hex~=hex then return fail("existing fire marker not at scatter hex") end
            burning=marker
        end
    end
    local ignition=api.howitzerFire.ignition({opts={optional=plan.result.optional},attack="howitzer",turn=plan.request.turn,
        target={hex=hex,terrain=terrain.terrain,terrain_flammable=api.title_fire_tables.howitzerFlammable(api,terrain),
            already_lit=burning~=nil,units={guid}},dice=spec.dice})
    if ignition.status~="result" and ignition.status~="ok" and ignition.status~="none" then return fail("occupied ignition unresolved",ignition) end
    if alreadyDisordered and not ignition.marker_added then return fail("disordered target requires new actual ignition") end
    local markers={}
    if ignition.marker_added then
        local markerGuid=spec.marker_guid
        if spec.marker_reviewed~=true or not nonempty(markerGuid) or panel.adapter.positions[markerGuid] then return fail("reviewed actual separate fire marker GUID required") end
        for _,marker in pairs(panel.markers or {}) do if marker.guid==markerGuid and marker.present~=false then return fail("fire marker already used") end end
        local _,obj,point=panel.adapter:_object(markerGuid)
        local place=point and panel.adapter:_hexFromWorld(point)
        if not obj or not place or not place.ok or place.hex~=hex then return fail("actual fire marker must be at scattered hex",hex) end
        local marker=copy(ignition.marker);marker.id="howitzer-fire:"..hex;marker.guid=markerGuid;marker.kind="fire"
        markers.add={marker};ignition.actual_marker=copy(marker);ignition.marker_key=marker.id.."|"..markerGuid
    elseif spec.marker_guid~=nil then return fail("no extra fire marker without new ignition") end
    result.ignition=ignition
    result.automatic_fire_rout=alreadyDisordered and ignition.marker_added and strength>0 or nil
    result.state_after=result.automatic_fire_rout and "pgd" or ignition.marker_added and strength>0 and "disorder" or target.state
    local patches={}
    if allocation.applied>0 or result.state_after~=target.state then
        patches[1]={guid=guid,strength=strength,state=result.state_after}
        if result.automatic_fire_rout then patches[1].formation="pgd";patches[1].facing={all_around=true};patches[1].remaining_mp=0 end
    end
    local action=panel.session.newAction({id=id,step="howitzer_occupied_result",side=plan.request.side,
        options={{id="apply",label="落实散射格联合火力损失"}},rule_commit={kind="howitzer_occupied_result",request=request,result=result,
            expected=expected,position_snapshot=copy(panel.adapter.positions)},effects={units=patches,markers=markers,log="榴弹炮分队实际火力 "..hex}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end
function M.presentHowitzerOccupiedMorale(api,panel,player,spec)
    if not panel or type(spec)~="table" or spec.context_reviewed~=true or not nonempty(spec.evidence)
        or type(spec.modifiers)~="table" then return fail("reviewed occupied howitzer morale required") end
    local resultId=howitzerId(spec.plan_id)
    local rec=resultId and panel.ruleReceipts[resultId]
    if not rec or rec.kind~="howitzer_occupied_result" or panel:resolvePlayerSide(player,{})~=rec.result.target_side then
        return fail("confirmed occupied fire result and target player required") end
    local id=resultId.."-morale";local request={plan_id=spec.plan_id,dice=spec.dice,modifiers=copy(spec.modifiers),context_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id]
    local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then
        if not equal(prior.request,request) then return fail("howitzer morale receipt conflict") end
        return {ok=true,duplicate=true,result=copy(prior.result),action_id=id}
    end
    local expected=howitzerBoard(panel);local guid=rec.result.target_guid
    local status=M.howitzerOccupiedStatus(panel,spec.plan_id)
    local basis=rec
    if rec.result.automatic_fire_rout then
        basis=panel.ruleReceipts[resultId.."-rout"]
        if not basis or basis.kind~="howitzer_occupied_rout" then return fail("automatic fire rout must precede casualty morale") end
    end
    if not status.ok or status.stage~="morale_pending" or not expected or not equal(expected,basis.postExpected)
        or not validUnit(expected[guid]) or expected[guid].state~=(rec.result.state_after or "good") then return fail("howitzer morale snapshot or stage changed") end
    local event=api.morale.newEvent({id=id,cause="fire_combat"});local seen={current_morale_state=true}
    local stateMod=expected[guid].state=="disorder" and -3 or expected[guid].state=="pgd" and -6 or nil
    if stateMod and not api.morale.addReason(event,{unit=guid,source="current_morale_state",value=stateMod}).ok then return fail("current morale state unresolved") end
    for _,reason in ipairs(rec.result.allocation.morale.reasons or {}) do
        if not api.morale.addReason(event,reason).ok then return fail("howitzer loss morale reason invalid") end
        seen[reason.source]=true
    end
    for k in pairs(spec.modifiers) do if type(k)~="number" or k%1~=0 or k<1 or k>#spec.modifiers then return fail("morale modifiers must be a list") end end
    for _,reason in ipairs(spec.modifiers) do
        if type(reason)~="table" or not nonempty(reason.source) or seen[reason.source] or reason.unit and reason.unit~=guid
            or not api.morale.addReason(event,{unit=guid,source=reason.source,value=reason.value}).ok then return fail("howitzer morale modifier invalid or duplicate") end
        seen[reason.source]=true
    end
    local outcome=api.morale.resolve(event,{dice=spec.dice,stack={{id=guid,morale=expected[guid].morale,state=expected[guid].state}}})
    if outcome.status~="ok" or #outcome.results~=1 then return fail("howitzer morale unresolved",outcome) end
    local patch={guid=guid,state=outcome.results[1].next_state or expected[guid].state}
    if patch.state=="pgd" then patch.formation="pgd";patch.facing={all_around=true};patch.remaining_mp=0 end
    local action=panel.session.newAction({id=id,step="howitzer_occupied_morale",side=rec.result.target_side,
        options={{id="apply",label="落实榴弹炮火力伤亡后士气"}},rule_commit={kind="howitzer_occupied_morale",request=request,result=outcome,
            expected=expected,position_snapshot=copy(panel.adapter.positions)},effects={units={patch},log="榴弹炮伤亡士气"}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,result=copy(outcome),action_id=id,panel=shown}
end

-- 20.1.4 / 12.12.2: actual PGD caused by casualty morale after
-- new ignition needs displacement before the fire event can be complete.
-- Only survivable, fully verified ordinary paths are accepted; map exit,
-- distant cover and fatal/complex stacking remain explicit pending cases.
local function ordinaryFireRout(api,panel,spec,expected,guid,st,id)
    local printed=st.printed_movement or st.printed_mp
    if type(printed)~="number" or printed<=0 or st.printed_movement and st.printed_mp and st.printed_movement~=st.printed_mp then
        return nil,fail("verified printed movement required") end
    local allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
    if allowance.status~="ok" then return nil,fail("PGD allowance unresolved",allowance) end
    local enemies,zones={},{}
    for other,u in pairs(expected) do
        local arm=u.arm or u.kind
        if u.side~=st.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") then
            if type(u.strength)~="number" then return nil,fail("enemy strength required",other) end
            if u.strength>0 then enemies[#enemies+1]={id=other,hex=u.hex,kind=arm} end
        end
    end
    local function dense(xs) for k in pairs(xs) do if type(k)~="number" or k%1~=0 or k<1 or k>#xs then return false end end;return true end
    if not dense(spec.zones) or not dense(spec.choices) then return nil,fail("PGD choices and zones require dense lists") end
    for _,z in ipairs(spec.zones) do
        local source=type(z)=="table" and z.guid
        local u=source and expected[source]
        if not u or u.side==st.side or not nonempty(z.hex) or not panel.adapter.coords.adjacent(u.hex,z.hex,panel.adapter.grid)
            or ((u.arm or u.kind)~="infantry" and (u.arm or u.kind)~="artillery" and (u.arm or u.kind)~="cavalry") then return nil,fail("PGD influence source invalid") end
        zones[#zones+1]={unit={id=source},side=u.side,arm=u.arm or u.kind,hex=z.hex}
    end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local ctx=api.title_movement.retreatContext(api,map,st);if not ctx.ok then return nil,ctx end
    local function distance(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end
    local path=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=st,start=st.hex,mode="rout",use_all_mp=true,
        remaining_mp=allowance.allowance,choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},distance=distance})
    if path.status~="ok" then return nil,fail(path.reason,path) end
    if path.removed or path.retreat_loss>=st.strength or path.remaining_mp~=0 then return nil,fail("howitzer fatal/cover PGD requires dedicated resolver",path) end
    for i,choice in ipairs(spec.choices) do if path.path[i+1]~=choice then return nil,fail("PGD choice mismatch",path) end end
    for i=2,#path.path do
        for other,u in pairs(expected) do if other~=guid and u.hex==path.path[i] then return nil,fail("PGD occupied path requires stack resolver",other) end end
        local nearest
        for _,enemy in ipairs(enemies) do local n=distance(path.path[i],enemy.hex);if not n then return nil,fail("PGD distance missing") end;nearest=not nearest and n or math.min(nearest,n) end
        if not nearest or nearest>=15 then return nil,fail("PGD distant cover requires separate resolver",path) end
    end
    local allocated=api.casualty.allocate({event=id,cause="involuntary_move",losses=path.retreat_loss,
        stack={{id=guid,kind="infantry",strength=st.strength,base=st.base,echelon=st.echelon}}})
    if allocated.status~="ok" or allocated.applied~=path.retreat_loss then return nil,fail("PGD losses unresolved") end
    return {status="ok",path=path,allocation=allocated,allowance=allowance}
end
function M.presentHowitzerOccupiedRout(api,panel,player,spec)
    if not panel or type(spec)~="table" or spec.context_reviewed~=true or not nonempty(spec.evidence)
        or spec.harassment_clear~=true or type(spec.choices)~="table" or type(spec.zones)~="table" then return fail("reviewed howitzer PGD context required") end
    local resultId=howitzerId(spec.plan_id)
    local rec=resultId and panel.ruleReceipts[resultId]
    local morale=resultId and panel.ruleReceipts[resultId.."-morale"]
    if not rec or rec.kind~="howitzer_occupied_result" or (not rec.result.automatic_fire_rout and not morale)
        or panel:resolvePlayerSide(player,{})~=rec.result.target_side then
        return fail("confirmed fire morale or automatic ignition rout and target player required") end
    local id=resultId.."-rout"
    local request={plan_id=spec.plan_id,choices=copy(spec.choices),zones=copy(spec.zones),context_reviewed=true,
        evidence=spec.evidence,harassment_clear=true}
    local prior=panel.ruleReceipts[id];local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then
        if not equal(prior.request,request) then return fail("howitzer PGD receipt conflict") end
        return {ok=true,duplicate=true,result=copy(prior.result),action_id=id}
    end
    local status=M.howitzerOccupiedStatus(panel,spec.plan_id)
    local expected=howitzerBoard(panel);local guid=rec.result.target_guid;local st=expected and expected[guid]
    local basis=rec.result.automatic_fire_rout and rec or morale
    if not status.ok or status.stage~="rout_pending" or not equal(expected,basis.postExpected) or not validUnit(st)
        or st.state~="pgd" or st.formation~="pgd" or not singleBound(panel,guid,st) then return fail("howitzer PGD board or stage changed") end
    local result,problem=ordinaryFireRout(api,panel,spec,expected,guid,st,id)
    if not result then return problem end
    local path=result.path
    local action=panel.session.newAction({id=id,step="howitzer_occupied_rout",side=st.side,options={{id="apply",label="落实榴弹炮火灾后溃退"}},
        rule_commit={kind="howitzer_occupied_rout",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),
            position_moves={[guid]={from=st.hex,to=path.final_hex}}},effects={units={{guid=guid,hex=path.final_hex,strength=st.strength-path.retreat_loss,remaining_mp=0}},log="榴弹炮火灾后溃退"}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end

-- 7.5.6/18.15.5: all occupants of all burning hexes must finish
-- fire morale and any resulting retreat before any extinction roll.
-- Freeze actual marker and unit identities for the entire reorg turn.
local function reorgTurn(spec)
    local c=type(spec)=="table" and spec.command_state
    if type(c)=="table" and c.phase=="reorganization" and type(c.turn)=="number" and c.turn%1==0 then return c.turn end
end
local function fireToken(id)return id:gsub(".",function(c)return string.format("%02x",string.byte(c))end) end
local function reorgKey(turn)return "fire-reorg-"..turn end
local function reorgCheckKey(turn,markerId)return reorgKey(turn).."-morale-"..fireToken(markerId) end
local function fireMarkerPhysical(panel,marker)
    if not marker or marker.kind~="fire" or marker.present==false or marker.state~="burning" or not nonempty(marker.guid) or not nonempty(marker.hex) then return false end
    local _,obj,point=panel.adapter:_object(marker.guid);local hex=point and panel.adapter:_hexFromWorld(point)
    return obj and hex and hex.ok and hex.hex==marker.hex
end
local function reorgProgress(panel,turn)
    local plan=panel.ruleReceipts[reorgKey(turn)]
    if not plan or plan.kind~="fire_reorg_plan" then return fail("confirmed fire reorganization plan required") end
    local expected=copy(plan.postExpected or plan.expected);local markers={};local pendingMorale,pendingRout,pendingDice={}, {},{}
    local allEffects={}
    for _,entry in ipairs(plan.result.entries) do
        local markerId,guid=entry.marker_id,entry.guid
        local key=reorgCheckKey(turn,markerId)
        if guid then
            local morale=panel.ruleReceipts[key]
            if not morale then pendingMorale[markerId]=guid
            elseif morale.kind~="fire_reorg_morale" or not morale.postExpected[guid] then return fail("fire morale receipt invalid",guid)
            else
                expected[guid]=morale.postExpected[guid]
                if morale.result.results[1].next_state=="pgd" then
                    local rout=panel.ruleReceipts[key.."-rout"]
                    if not rout then pendingRout[markerId]=guid
                    elseif rout.kind~="fire_reorg_rout" or not equal(rout.expected[guid],expected[guid]) then return fail("fire retreat receipt invalid",guid)
                    else expected[guid]=rout.postExpected[guid] end
                end
            end
        end
        local die=panel.ruleReceipts["fire-extinguish-"..fireToken(markerId)..":"..turn]
        local marker=panel:markerState(markerId)
        if die then
            if die.kind~="fire_reorg_extinguish" or not die.result.hexes or not die.result.hexes[1] then return fail("fire extinction receipt conflict") end
            allEffects[markerId]=die.result.hexes[1]
        else pendingDice[markerId]=true end
        if not die or not die.result.hexes[1].extinguished then
            if not equal(marker,entry.marker) or not fireMarkerPhysical(panel,marker) then return fail("burning marker changed",markerId) end
            markers[markerId]=true
        elseif marker and marker.present~=false then return fail("extinguished marker still present",markerId) end
    end
    for markerId,marker in pairs(panel.markers or {}) do
        if marker.kind=="fire" and marker.present~=false and marker.state=="burning" and not markers[markerId] then return fail("unplanned burning marker",markerId) end
    end
    if not equal(howitzerBoard(panel),expected) then return fail("fire reorganization board changed outside its receipts") end
    local stage=next(pendingMorale) and "morale_pending" or next(pendingRout) and "rout_pending" or next(pendingDice) and "extinguish_pending" or "complete"
    -- A pending rout must be handled before later morale/any extinction.
    if next(pendingRout) then stage="rout_pending" end
    return {ok=true,stage=stage,plan=plan,expected=expected,pending_morale=pendingMorale,pending_rout=pendingRout,pending_dice=pendingDice,effects=allEffects}
end
function M.fireReorganizationStatus(panel,turn)
    if not panel or type(turn)~="number" then return fail("fire reorganization turn required") end
    local out=reorgProgress(panel,turn);if not out.ok then return out end
    return {ok=true,stage=out.stage,morale=copy(out.pending_morale),rout=copy(out.pending_rout),extinguish=copy(out.pending_dice),effects=copy(out.effects)}
end
function M.presentFireReorganization(api,panel,player,spec)
    local turn=reorgTurn(spec)
    if not panel or not turn or not nonempty(spec.side) or panel:resolvePlayerSide(player,{})~=spec.side
        or spec.context_reviewed~=true or not nonempty(spec.evidence) then return fail("reviewed reorganization phase required") end
    local id=reorgKey(turn);local request={turn=turn,side=spec.side,context_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id];local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then if not equal(prior.request,request) then return fail("fire reorganization plan conflict") end
        return {ok=true,duplicate=true,action_id=id,result=copy(prior.result)} end
    if occupiedHowitzerPending(panel) then return fail("earlier occupied howitzer consequences pending") end
    for _,rec in pairs(panel.ruleReceipts) do
        if rec.kind=="empty_fire_extinguish" and rec.request.turn==turn then return fail("extinction already rolled before reorganization plan") end
    end
    local expected=howitzerBoard(panel);if not expected then return fail("complete actual fire board required") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local entries,seen={},{}
    for markerId,marker in pairs(panel.markers or {}) do
        if marker.kind=="fire" and marker.present~=false and marker.state=="burning" then
            if not fireMarkerPhysical(panel,marker) or seen[marker.hex] or type(marker.lit_turn)~="number" or marker.lit_turn>turn then return fail("actual burning markers unresolved") end
            seen[marker.hex]=true
            local terrain=map and map.terrain(marker.hex)
            if not terrain or terrain.terrain~="Village" or api.title_fire_tables.howitzerFlammable(api,terrain)~=true then return fail("verified burning Village required") end
            local guid
            for uid,st in pairs(expected) do if st.hex==marker.hex then
                if guid or not validUnit(st) or st.formation~="column" or (st.state~="good" and st.state~="disorder")
                    or st.in_assault~=false or st.assault_target~=false or st.morale==nil then return fail("burning stack requires dedicated morale resolver",uid) end
                guid=uid
            end end
            entries[#entries+1]={marker_id=markerId,marker=copy(marker),guid=guid}
        end
    end
    if #entries==0 then return fail("no actual burning markers") end
    table.sort(entries,function(a,b)return a.marker_id<b.marker_id end)
    local result={entries=entries,status="ok"}
    local action=panel.session.newAction({id=id,step="fire_reorg_plan",side=spec.side,options={{id="apply",label="锁定所有着火格及待检定单位"}},
        rule_commit={kind="fire_reorg_plan",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)},effects={log="重整火灾清单"}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end
function M.presentFireReorgMorale(api,panel,player,spec)
    local turn=reorgTurn(spec)
    if not panel or not turn or not nonempty(spec.marker_id) or spec.context_reviewed~=true or not nonempty(spec.evidence) or type(spec.modifiers)~="table" then return fail("reviewed fire morale required") end
    local plan=panel.ruleReceipts[reorgKey(turn)]
    local entry
    for _,e in ipairs(plan and plan.result.entries or {}) do if e.marker_id==spec.marker_id then entry=e end end
    local guid=entry and entry.guid;local st=guid and panel:unitState(guid)
    if not st or panel:resolvePlayerSide(player,{})~=st.side then return fail("target owner fire morale required") end
    local id=reorgCheckKey(turn,spec.marker_id)
    local request={turn=turn,marker_id=spec.marker_id,dice=spec.dice,modifiers=copy(spec.modifiers),recovery_edge=spec.recovery_edge,context_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id];local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then if not equal(prior.request,request) then return fail("fire morale receipt conflict") end
        return {ok=true,duplicate=true,action_id=id,result=copy(prior.result)} end
    local progress=reorgProgress(panel,turn)
    if not progress.ok or progress.stage~="morale_pending" or progress.pending_morale[spec.marker_id]~=guid then return fail("fire morale not pending",progress) end
    local event=api.morale.newEvent({id=id,cause="fire_reorganization"});local seen={current_morale_state=true}
    if st.state=="disorder" and not api.morale.addReason(event,{unit=guid,source="current_morale_state",value=-3}).ok then return fail("fire morale state modifier unresolved") end
    for k in pairs(spec.modifiers) do if type(k)~="number" or k%1~=0 or k<1 or k>#spec.modifiers then return fail("morale modifiers must be a list") end end
    for _,reason in ipairs(spec.modifiers) do
        if type(reason)~="table" or not nonempty(reason.source) or seen[reason.source] or reason.unit and reason.unit~=guid
            or not api.morale.addReason(event,{unit=guid,source=reason.source,value=reason.value}).ok then return fail("fire morale modifier invalid") end
        seen[reason.source]=true
    end
    local result=api.morale.resolve(event,{dice=spec.dice,stack={{id=guid,morale=st.morale,state=st.state}}})
    if result.status~="ok" or #result.results~=1 then return fail("fire morale roll unresolved",result) end
    local patch={guid=guid,state=result.results[1].next_state or st.state}
    -- 20.1.5/20.2.1/20.2.4: a successful test in reorganization
    -- restores an eligible disordered infantry to column, owner chooses facing.
    local adjacent=false
    for _,u in pairs(progress.expected) do
        local arm=u.arm or u.kind
        if u.side~=st.side and (arm=="infantry" or arm=="artillery" or arm=="cavalry") then
            if type(u.strength)~="number" then return fail("enemy strength unavailable") end
            if u.strength>0 and panel.adapter.coords.adjacent(st.hex,u.hex,panel.adapter.grid) then adjacent=true end
        end
    end
    if result.results[1].outcome=="pass" and st.state=="disorder" and not adjacent then
        local dirs={"E","SE","SW","W","NW","NE"};local facing
        for i,dir in ipairs(dirs) do if dir==spec.recovery_edge then
            facing={edge=dir,front={dirs[(i+4)%6+1],dir,dirs[i%6+1]},flank={dirs[(i+3)%6+1],dirs[(i+1)%6+1]},rear={dirs[(i+2)%6+1]}} end end
        if not facing then return fail("player selected recovery facing required") end
        patch.state="good";patch.formation="column";patch.facing=facing;result.recovered=true
    elseif spec.recovery_edge~=nil then return fail("recovery facing not applicable") end
    if patch.state=="pgd" then patch.formation="pgd";patch.facing={all_around=true};patch.remaining_mp=0 end
    local action=panel.session.newAction({id=id,step="fire_reorg_morale",side=st.side,options={{id="apply",label="落实着火格士气检定"}},
        rule_commit={kind="fire_reorg_morale",request=request,result=result,expected=progress.expected,position_snapshot=copy(panel.adapter.positions)},effects={units={patch},log="着火格士气"}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end
function M.presentFireReorgRout(api,panel,player,spec)
    local turn=reorgTurn(spec)
    if not panel or not turn or not nonempty(spec.marker_id) or spec.context_reviewed~=true or not nonempty(spec.evidence)
        or spec.harassment_clear~=true or type(spec.choices)~="table" or type(spec.zones)~="table" then return fail("reviewed fire reorganization retreat required") end
    local plan=panel.ruleReceipts[reorgKey(turn)];local guid
    for _,e in ipairs(plan and plan.result.entries or {}) do if e.marker_id==spec.marker_id then guid=e.guid end end
    local st=guid and panel:unitState(guid)
    if not st or panel:resolvePlayerSide(player,{})~=st.side then return fail("target owner fire retreat required") end
    local id=reorgCheckKey(turn,spec.marker_id).."-rout"
    local request={turn=turn,marker_id=spec.marker_id,choices=copy(spec.choices),zones=copy(spec.zones),context_reviewed=true,evidence=spec.evidence,harassment_clear=true}
    local prior=panel.ruleReceipts[id];local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then if not equal(prior.request,request) then return fail("fire retreat receipt conflict") end
        return {ok=true,duplicate=true,action_id=id,result=copy(prior.result)} end
    local progress=reorgProgress(panel,turn)
    if not progress.ok or progress.stage~="rout_pending" or progress.pending_rout[spec.marker_id]~=guid or st.state~="pgd" or st.formation~="pgd" then return fail("fire retreat not pending",progress) end
    local result,problem=ordinaryFireRout(api,panel,spec,progress.expected,guid,st,id)
    if not result then return problem end
    local path=result.path
    for i=2,#path.path do for _,e in ipairs(plan.result.entries) do
        if path.path[i]==e.marker.hex then return fail("retreat through other burning hex requires dedicated resolver") end
    end end
    local action=panel.session.newAction({id=id,step="fire_reorg_rout",side=st.side,options={{id="apply",label="落实重整火灾PGD溃退"}},
        rule_commit={kind="fire_reorg_rout",request=request,result=result,expected=progress.expected,position_snapshot=copy(panel.adapter.positions),
            position_moves={[guid]={from=st.hex,to=path.final_hex}}},effects={units={{guid=guid,hex=path.final_hex,strength=st.strength-path.retreat_loss,remaining_mp=0}},log="重整火灾溃退"}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end
function M.presentFireReorgExtinguish(api,panel,player,spec)
    local turn=reorgTurn(spec)
    if not panel or not turn or not nonempty(spec.marker_id) or not nonempty(spec.side) or panel:resolvePlayerSide(player,{})~=spec.side
        or spec.context_reviewed~=true or not nonempty(spec.evidence) then return fail("reviewed fire extinction required") end
    local plan=panel.ruleReceipts[reorgKey(turn)]
    if not plan or plan.request.side~=spec.side then return fail("confirmed fire reorganization player required") end
    local id="fire-extinguish-"..fireToken(spec.marker_id)..":"..turn
    local request={turn=turn,marker_id=spec.marker_id,side=spec.side,die=spec.die,context_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id];local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then if prior.kind~="fire_reorg_extinguish" or not equal(prior.request,request) then return fail("fire extinction receipt conflict") end
        return {ok=true,duplicate=true,action_id=id,result=copy(prior.result)} end
    local progress=reorgProgress(panel,turn)
    if not progress.ok or progress.stage~="extinguish_pending" or not progress.pending_dice[spec.marker_id] then return fail("all burning hex morale and retreats must finish before extinction",progress) end
    local marker=panel:markerState(spec.marker_id)
    local check=api.howitzerFire.fireCheck({fire=marker,turn=turn})
    if check.status~="ok" or not check.due then return fail("fire extinction not due",check) end
    -- 18.15.5 requires a die for each hex after *all* morale checks,
    -- including failures. Use actual receipted morale, not caller booleans.
    local morale
    for _,e in ipairs(plan.result.entries) do if e.marker_id==spec.marker_id and e.guid then morale=panel.ruleReceipts[reorgCheckKey(turn,e.marker_id)].result end end
    local result=api.howitzerFire.extinguish({fire={hex=marker.hex,die=spec.die},morale=morale,roll_if_morale_fails=true,turn=turn})
    if result.status~="ok" or not result.hexes or not result.hexes[1] or not result.hexes[1].rolled then return fail("fire extinction unresolved",result) end
    local markers={};if result.hexes[1].extinguished then markers.remove={marker} end
    local action=panel.session.newAction({id=id,step="fire_reorg_extinguish",side=spec.side,options={{id="apply",label="落实着火格灭火骰"}},
        rule_commit={kind="fire_reorg_extinguish",request=request,result=result,expected=progress.expected,position_snapshot=copy(panel.adapter.positions)},effects={markers=markers,log="重整火灾灭火"}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end

-- 7.5.6/18.15.5 empty burning hex in the actual reorganization
-- phase. Occupied hexes must first resolve actual stack morale/retreat;
-- no caller booleans may replace that event.
function M.presentEmptyFireExtinguish(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or not nonempty(spec.marker_id) or not nonempty(spec.side)
        or panel:resolvePlayerSide(player,{})~=spec.side or spec.context_reviewed~=true or not nonempty(spec.evidence) then
        return fail("reviewed fire extinguish inputs required")
    end
    local command=spec.command_state
    if type(command)~="table" or command.phase~="reorganization" or type(command.turn)~="number" or command.turn%1~=0 then
        return fail("actual reorganization turn required")
    end
    local markerToken=spec.marker_id:gsub(".",function(c)return string.format("%02x",string.byte(c))end)
    local id="fire-extinguish-"..markerToken..":"..command.turn
    local request={marker_id=spec.marker_id,side=spec.side,turn=command.turn,die=spec.die,context_reviewed=true,evidence=spec.evidence}
    local prior=panel.ruleReceipts[id]
    local active=panel.current and panel.current.action
    if not prior and active and active.id==id then prior=active.rule_commit end
    if prior then
        if not equal(prior.request,request) then return fail("fire hex already checked for this turn") end
        return {ok=true,duplicate=true,result=copy(prior.result),action_id=id}
    end
    if panel.ruleReceipts[reorgKey(command.turn)] then return fail("use confirmed fire reorganization plan") end
    for _,fire in pairs(panel.markers or {}) do
        if fire.kind=="fire" and fire.present~=false and fire.state=="burning" then
            for _,hex in pairs(panel.adapter.positions) do if hex==fire.hex then return fail("all occupied burning hex morale requires a fire reorganization plan") end end
        end
    end
    local marker=panel:markerState(spec.marker_id)
    if not marker or marker.kind~="fire" or marker.present==false or marker.state~="burning" or not nonempty(marker.guid) or not nonempty(marker.hex)
        or type(marker.lit_turn)~="number" or marker.lit_turn>command.turn then return fail("confirmed actual burning marker required") end
    local _,obj,point=panel.adapter:_object(marker.guid);local place=point and panel.adapter:_hexFromWorld(point)
    if not obj or not place or not place.ok or place.hex~=marker.hex then return fail("actual burning marker location changed") end
    local expected={}
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=hex then return fail("complete actual fire occupancy required") end
        if hex==marker.hex then return fail("occupied burning hex requires actual morale before extinction dice",guid) end
        expected[guid]=st
    end
    local check=api.howitzerFire.fireCheck({fire=marker,turn=command.turn})
    if check.status~="ok" or not check.due then return fail("fire hex check not due",check) end
    local result=api.howitzerFire.extinguish({fire={hex=marker.hex,die=spec.die},morale_failed=false,turn=command.turn})
    if result.status~="ok" and result.status~="result" then return fail("fire extinction unresolved",result) end
    local hexes=result.hexes or result.fires
    local effect=hexes and hexes[1]
    if not effect or effect.hex~=marker.hex or type(effect.extinguished)~="boolean" or not effect.rolled then
        return fail("fire extinction table result unresolved",result)
    end
    local markers={}
    if effect.extinguished then markers.remove={marker} end
    local action=panel.session.newAction({id=id,step="empty_fire_extinguish",side=spec.side,
        options={{id="apply",label=effect.extinguished and "落实灭火" or "火仍燃烧，本回合已检定"}},
        rule_commit={kind="empty_fire_extinguish",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)},
        effects={markers=markers,log="空格灭火 "..marker.hex.." / "..tostring(spec.die)}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

return M
