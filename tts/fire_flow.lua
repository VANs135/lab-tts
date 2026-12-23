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
local function singleBound(panel,guid,st)
    local positions=panel.adapter and panel.adapter.positions
    if type(positions)~="table" or positions[guid]~=st.hex then return false end
    for other,h in pairs(positions) do if other~=guid and h==st.hex then return false end end
    return true
end
local function unchanged(panel,batch)
    for guid,st in pairs(batch.expected) do
        if not equal(panel:unitState(guid),st) or not singleBound(panel,guid,st) then return false,guid end
    end
    return true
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
function M.begin(shooting,panel,spec)
    if not panel or not panel.sharedRuleUnits then return fail("shared unit state required") end
    if not spec or not nonempty(spec.id) or spec.id:find("|",1,true) or not nonempty(spec.finish_side)
        or type(spec.shooters)~="table" or type(spec.targets)~="table" or type(spec.inject)~="table"
        or #spec.shooters==0 or #spec.targets==0 then return fail("fire_phase_data_missing") end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    local batch=current(panel)
    panel.fireHistory=panel.fireHistory or {}
    if panel.fireHistory[spec.id] or (batch and batch.id==spec.id) then return fail("fire_phase_id_already_used") end
    if batch and batch.stage~="applied" and batch.stage~="cancelled" then return fail("fire_phase_already_open") end
    local recipe={phase_id=spec.id,shooters={},targets={},opts=spec.opts,inject={}}
    for _,key in ipairs({"fire_table","fire_value","fire_defense","density"}) do recipe.inject[key]=spec.inject[key] end
    local expected,declared,targetByHex,seenShootHex={},{},{},{}
    for _,t in ipairs(spec.targets) do
        if type(t)~="table" or not nonempty(t.guid) then return fail("target_guid_missing") end
        local st=panel:unitState(t.guid)
        if not validUnit(st) or not singleBound(panel,t.guid,st) or not nonempty(t.terrain) or not nonempty(t.facing)
            or type(st.base)~="number" or not nonempty(st.echelon) or type(st.morale)~="number"
            or targetByHex[st.hex] then return fail("target_single_infantry_state_missing_or_duplicate",t.guid) end
        expected[t.guid]=st
        targetByHex[st.hex]={guid=t.guid,side=st.side}
        recipe.targets[#recipe.targets+1]={hex=st.hex,kind="infantry",formation=st.formation,
            terrain=t.terrain,facing=t.facing,strength=st.strength,unit_id=t.guid,
            stack={{id=t.guid,kind="infantry",strength=st.strength,base=st.base,echelon=st.echelon,morale=st.morale}}}
    end
    for _,d in ipairs(spec.shooters) do
        if type(d)~="table" or not nonempty(d.guid) then return fail("shooter_guid_missing") end
        local st=panel:unitState(d.guid)
        if not validUnit(st) or not singleBound(panel,d.guid,st) or not nonempty(d.fire_row) or not nonempty(d.facing)
            or not nonempty(d.direction) or type(d.arc)~="table" or type(d.ranges)~="table"
            or not targetByHex[d.target_hex] or seenShootHex[st.hex] then return fail("shooter_single_infantry_data_missing_or_duplicate",d.guid) end
        if spec.opts and spec.opts.optional and spec.opts.optional.first_fire==true and type(st.first_fire_used)~="boolean" then
            return fail("first_fire_history_missing",d.guid)
        end
        if targetByHex[d.target_hex].side==st.side then return fail("declared_target_same_side") end
        seenShootHex[st.hex]=true
        expected[d.guid]=st
        declared[d.guid]={hex=st.hex,side=st.side,target_hex=d.target_hex,ranges=copy(d.ranges)}
        recipe.shooters[#recipe.shooters+1]={id=d.guid,side=st.side,hex=st.hex,kind="infantry",
            formation=st.formation,facing=d.facing,arc=copy(d.arc),direction=d.direction,
            strength=st.strength,state=st.state,fire_row=d.fire_row,first_fire_used=st.first_fire_used,
            firing_points=d.firing_points,printed_fire=d.printed_fire,in_assault=st.in_assault}
    end
    local valid,packed=pcall(pack,recipe)
    if not valid then return fail("fire_recipe_not_serializable",tostring(packed)) end
    local nextBatch={id=spec.id,finish_side=spec.finish_side,stage="open",recipe=packed,
        expected=expected,declared=declared,targets=targetByHex,shots={}}
    local phase,err=replay(shooting,nextBatch)
    if not phase then return err end
    if batch then panel.fireHistory[batch.id]=copy(batch) end
    panel.fireBatch=nextBatch
    return {ok=true,id=spec.id,stage="open"}
end
function M.attack(shooting,panel,player,shot)
    local batch=current(panel)
    if not batch or batch.stage~="open" then return fail("no_open_fire_phase") end
    if not shot or not nonempty(shot.id) then return fail("shot_id_required") end
    local d=batch.declared[shot.guid]
    if not d or d.target_hex~=shot.target_hex then return fail("shot_not_declared_in_snapshot") end
    if panel:resolvePlayerSide(player,{})~=d.side then return fail("wrong_or_unmapped_shooting_player") end
    local stable,guid=unchanged(panel,batch)
    if not stable then return fail("unit_state_changed_since_fire_snapshot",guid) end
    local ad=panel.adapter
    local route=ad and ad.coords and ad.coords.route and ad.coords.route(d.hex,d.target_hex,ad.grid)
    if not route or not route.ok or type(route.steps)~="number" then return fail("shot_distance_missing") end
    if shot.distance~=nil and shot.distance~=route.steps then return fail("shot_distance_mismatch") end
    local range=shooting.range({ranges=d.ranges,distance=route.steps})
    if range.status~="ok" then return fail("shot_range_missing_or_invalid",range) end
    local request={shooter_hex=d.hex,shooter_side=d.side,shooter_unit=shot.guid,
        target_hex=d.target_hex,dice=shot.dice,target_kind="infantry",target_band=range.band,
        event_id=batch.id.."|"..shot.id,rule="15.5",column_shift=shot.column_shift,dice_shift=shot.dice_shift}
    local phase,results=replay(shooting,batch)
    if not phase then return results end
    for _,record in ipairs(batch.shots) do
        if record.id==shot.id then
            if not equal(record.request,request) then return fail("shot_id_conflicting_request") end
            return {ok=true,duplicate=true,result=results[record.id]}
        end
    end
    local res=shooting.resolveAttack(phase,request)
    if not accepted(res) then return fail("shot_unresolved",res) end
    batch.shots[#batch.shots+1]={id=shot.id,request=copy(request)}
    return {ok=true,result=res}
end
function M.present(shooting,panel)
    local batch=current(panel)
    if not batch or batch.stage~="open" or #batch.shots==0 then return fail("no_fire_results_to_present") end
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
    for hex,ledger in pairs(final.strength_ledger or {}) do
        local t=batch.targets[hex]
        for id,n in pairs(ledger) do
            if not t or id~=t.guid or type(n)~="number" or n<0 or n>batch.expected[id].strength then
                return fail("fire_ledger_not_bound_to_snapshot",id)
            end
            patches[id]={guid=id,strength=n}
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
    local act=panel.session.newAction({id="fire-"..batch.id,step="simultaneous_fire_end",side=batch.finish_side,
        options={{id="apply",label="落实本环节伤亡与首发记录"}},
        fire_phase_id=batch.id,fire_followups=followups,
        effects={units=patches,log="同时射击环节 "..batch.id.."：伤亡 "..tostring(final.losses_total)}})
    local shown=panel:present(act)
    if not shown.ok then return shown end
    batch.stage="presented"
    batch.final={losses=final.losses_total,followups=followups}
    return {ok=true,stage=batch.stage,losses=final.losses_total,followups=copy(followups),panel=shown}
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
return M
