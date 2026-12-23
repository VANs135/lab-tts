-- The cavalry core is composed, never reimplemented. Player-confirmed charge
-- facts are imported once per side/phase, then rule 19.13 calculates readiness.
-- This is a closeout of a completed charge, not a substitute for its six steps.
local M={}
local function copy(v)
    if type(v)~="table" then return v end
    local r={}; for k,x in pairs(v) do r[k]=copy(x) end; return r
end
local function equal(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~="table" then return a==b end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
local function fail(reason,detail) return {ok=false,reason=reason,detail=detail} end
local function token(s) return type(s)=="string" and s~="" and not s:find("|",1,true) end
function M.presentComplete(cavalry,panel,player,spec)
    if not panel or not panel.sharedRuleUnits then return fail("shared_unit_state_required") end
    if type(spec)~="table" or not token(spec.phase_id) or not token(spec.side)
        or type(spec.units)~="table" or #spec.units==0 then return fail("cavalry_phase_data_required") end
    if panel:resolvePlayerSide(player,{})~=spec.side then return fail("wrong_or_unmapped_cavalry_player") end
    if panel.pendingWriteback then return fail("panel_writeback_pending") end
    if panel.fireBatch and (panel.fireBatch.stage=="open" or panel.fireBatch.stage=="presented") then return fail("fire_phase_pending") end
    local id="cavalry-complete-"..#spec.phase_id..":"..spec.phase_id..":"..spec.side
    local request={phase_id=spec.phase_id,side=spec.side,units=copy(spec.units)}
    local receipt=panel.ruleReceipts[id]
    if receipt then
        if not equal(receipt.request,request) then return fail("cavalry_phase_conflicting_receipt") end
        return {ok=true,duplicate=true,result=copy(receipt.result)}
    end
    local current=panel.current and panel.current.action
    if current and current.id==id and current.rule_commit then
        if not equal(current.rule_commit.request,request) then return fail("cavalry_phase_conflicting_receipt") end
        return {ok=true,duplicate=true,result=copy(current.rule_commit.result)}
    end
    local expected,input,guids={},{},{}
    for index,entry in ipairs(spec.units) do
        if type(entry)~="table" or not token(entry.guid) or expected[entry.guid]
            or type(entry.melee)~="boolean" or type(entry.charge_kind)~="table"
            or entry.steps_completed~=true or entry.marker_flipped~=true or not token(entry.evidence) then
            return fail("cavalry_completion_evidence_missing_or_duplicate",index)
        end
        local count=0
        for k,v in pairs(entry.charge_kind) do
            if (k~="cavalry" and k~="grand" and k~="reaction" and k~="opportunity") or type(v)~="boolean" then
                return fail("cavalry_charge_kind_invalid",index)
            end
            if v then count=count+1 end
        end
        if count==0 then return fail("cavalry_charge_kind_missing",index) end
        local unit=panel:unitState(entry.guid)
        if not unit or (unit.arm or unit.kind)~="cavalry" or unit.side~=spec.side or not token(unit.hex)
            or type(unit.strength)~="number" or unit.strength<=0 or unit.points~=unit.strength
            or type(unit.charge_flipped)~="boolean" or unit.charge_flipped or unit.charge_active==true
            or not panel.adapter.positions or panel.adapter.positions[entry.guid]~=unit.hex then
            return fail("cavalry_counter_state_or_marker_missing",entry.guid)
        end
        expected[entry.guid]=copy(unit)
        local u=copy(unit);u.id=entry.guid;u.kind="cavalry"
        input[index]={unit=u,melee=entry.melee,charge_kind=copy(entry.charge_kind)}
        guids[entry.guid]=true
    end
    local result=cavalry.completeCharges({phase=spec.phase_id,units=input})
    if result.status~="ok" then return fail("cavalry_rule_unresolved",result) end
    local patches={}
    for _,update in ipairs(result.updates) do
        if not guids[update.unit] then return fail("cavalry_result_not_bound") end
        patches[#patches+1]={guid=update.unit,readiness=update.to,charge_flipped=true}
    end
    local action=panel.session.newAction({id=id,step="cavalry_complete",side=spec.side,
        options={{id="apply",label="落实骑兵备战度及冲锋标记记录"}},
        rule_commit={request=request,result=result,expected=expected},
        effects={units=patches,log="骑兵冲锋完成 "..spec.phase_id.." / "..spec.side}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,result=copy(result),panel=shown,action_id=id}
end
-- Staged ordinary line charge. The author's pure rules remain the source of
-- zone depth, target eligibility, reachability, reaction choices and resist.
local function key(id,step)return "charge-"..#id..":"..id..":"..step end
local function list(t)
    if type(t)~="table" then return false end
    for k in pairs(t) do if type(k)~="number" or k%1~=0 or k<1 or k>#t then return false end end
    for i=1,#t do if t[i]==nil then return false end end
    return true
end
local function board(panel)
    local out={}
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=hex or not token(st.side) then return nil end
        out[guid]=st
    end
    return out
end
local function single(panel,guid,unit)
    if not unit or panel.adapter.positions[guid]~=unit.hex or unit.removed or unit.multi_hex then return false end
    for other,hex in pairs(panel.adapter.positions) do if other~=guid and hex==unit.hex then return false end end
    return true
end
local function normalized(guid,st)
    local t=copy(st);t.id=guid;t.kind=st.arm or st.kind;return t
end
local function eligibleRider(st)
    return st and (st.arm or st.kind)=="cavalry" and st.formation=="line" and st.state=="good" and st.readiness=="ready"
        and type(st.strength)=="number" and st.strength>0 and st.points==st.strength and st.charge_flipped==false
        and type(st.charge_active)=="boolean" and type(st.charge_contact)=="boolean"
end
local function existing(panel,id,request,player,side)
    local r=panel.ruleReceipts[id]
    local current=panel.current and panel.current.action
    if not r and current and current.id==id then r=current.rule_commit end
    if not r then return nil end
    if panel:resolvePlayerSide(player,{})~=side then return fail("wrong charge player") end
    if not equal(r.request,request) then return fail("charge receipt conflict") end
    return {ok=true,duplicate=true,action_id=id,result=copy(r.result)}
end
function M.declareCharge(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or not token(spec.id) or not token(spec.turn_id)
        or not token(spec.guid) or not token(spec.target) or type(spec.keep_readiness)~="boolean"
        or spec.context_reviewed~=true or not token(spec.evidence) or not list(spec.zone) or not list(spec.candidates) then
        return fail("reviewed charge declaration required")
    end
    local rider,target=panel:unitState(spec.guid),panel:unitState(spec.target)
    if not rider or not target or rider.side==target.side or panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge player") end
    local id=key(spec.id,"declare")
    local request={id=spec.id,turn_id=spec.turn_id,guid=spec.guid,target=spec.target,keep_readiness=spec.keep_readiness,
        context_reviewed=true,evidence=spec.evidence,zone=copy(spec.zone),candidates=copy(spec.candidates)}
    local duplicate=existing(panel,id,request,player,rider.side)
    if duplicate then return duplicate end
    if not eligibleRider(rider) or rider.charge_active or rider.charge_contact or rider.in_assault~=false
        or not single(panel,spec.guid,rider) or not single(panel,spec.target,target)
        or (target.arm or target.kind)~="infantry" or (target.formation~="line" and target.formation~="column")
        or target.state~="good" or target.charge_targeted~=false or target.assault_target~=false
        or type(target.strength)~="number" or target.strength<=0 then return fail("ordinary single line cavalry and formed infantry target required") end
    local expected=board(panel)
    if not expected then return fail("complete charge occupancy required") end
    local unit=normalized(spec.guid,rider)
    local zone=api.cavalry.zone({kind="charge",unit=unit,hexes=spec.zone})
    if zone.status~="ok" then return fail("charge zone unresolved",zone) end
    local depths={}
    for _,entry in ipairs(zone.zone) do
        local route=panel.adapter.coords.route(rider.hex,entry.hex,panel.adapter.grid)
        if not route.ok or route.steps~=entry.depth or entry.depth<1 then return fail("zone depth not consistent with actual grid",entry.hex) end
        local forward=false
        for _,side in ipairs({"E","SE","SW","W","NW","NE"}) do
            if api.move.edgeRelation(rider.facing,side)=="front" then
                local near=panel.adapter.coords.neighbor(rider.hex,side,panel.adapter.grid)
                local r=near and panel.adapter.coords.route(near,entry.hex,panel.adapter.grid)
                if r and r.ok and r.steps==entry.depth-1 then forward=true end
            end
        end
        if not forward then return fail("declared zone outside forward geometry",entry.hex) end
        depths[entry.hex]=entry.depth
    end
    local declared,seen,candidates={}, {}, {}
    for _,entry in ipairs(spec.candidates) do
        if type(entry)~="table" or not token(entry.guid) or type(entry.selected)~="boolean" or type(entry.los)~="boolean"
            or type(entry.front)~="boolean" or seen[entry.guid] then return fail("explicit charge candidate decision required") end
        local st=expected[entry.guid]
        if not st or st.side==rider.side or not depths[st.hex] or type(st.strength)~="number" or st.strength<=0 then return fail("charge candidate not in actual zone") end
        local kind=st.arm or st.kind
        if kind~="infantry" and kind~="artillery" and kind~="cavalry" then return fail("candidate not a combat counter") end
        seen[entry.guid]=true
        if entry.selected then declared[#declared+1]=entry.guid end
        candidates[#candidates+1]={unit=normalized(entry.guid,st),hex=st.hex,distance=depths[st.hex],depth=depths[st.hex],
            front=entry.front,los=entry.los,adjacent=depths[st.hex]==1,waiting_melee=st.charge_targeted==true or st.assault_target==true}
    end
    for guid,st in pairs(expected) do
        local arm=st.arm or st.kind
        if depths[st.hex] and st.side~=rider.side and (arm=="infantry" or arm=="artillery" or arm=="cavalry")
            and type(st.strength)=="number" and st.strength>0 and not seen[guid] then return fail("unanswered enemy charge candidate",guid) end
    end
    if #declared~=1 or declared[1]~=spec.target then return fail("one explicit ordinary charge target required") end
    local banned={}
    for _,r in pairs(panel.ruleReceipts) do
        if r.kind=="cavalry_charge_declare" and r.request.turn_id==spec.turn_id and r.request.guid==spec.guid then
            for _,entry in ipairs(r.request.candidates) do banned[entry.guid]=true end
        end
    end
    local selected=api.cavalry.targets({unit=unit,charge_id=spec.id,zone=zone.zone,candidates=candidates,targets=declared,already_charged=banned})
    if selected.status~="ok" then return fail("charge target unresolved",selected) end
    local sequence=api.cavalry.sequence({id=spec.id,declaration={kind="cavalry",unit=unit,target=spec.target},
        keep_readiness=spec.keep_readiness})
    if sequence.status~="ok" then return fail("charge declaration rule unresolved",sequence) end
    local result={status="declared",origin=rider.hex,target_hex=target.hex,zone=zone,targets=selected,stages=sequence.stages}
    local receipt={kind="cavalry_charge_declare",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="cavalry_charge_declare",side=rider.side,
        options={{id="apply",label="确认骑兵冲锋宣告"}},rule_commit=receipt,
        effects={units={{guid=spec.guid,charge_active=true}},log="骑兵冲锋宣告 "..spec.id}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local function charge(panel,id)
    local d=panel.ruleReceipts[key(id,"declare")]
    if not d then return nil,nil,nil,fail("confirmed charge declaration required") end
    local rider,target=panel:unitState(d.request.guid),panel:unitState(d.request.target)
    if not eligibleRider(rider) or not rider.charge_active or not single(panel,d.request.guid,rider)
        or not single(panel,d.request.target,target) or target.hex~=d.result.target_hex then return nil,nil,nil,fail("charge contact changed") end
    return d,rider,target
end
local function zoneSources(panel,rider,zones)
    local out={}
    for _,z in ipairs(zones) do
        if type(z)~="table" or not token(z.guid) or not token(z.hex) then return nil end
        local st=panel:unitState(z.guid)
        if not st or st.side==rider.side or not panel.adapter.positions[z.guid] or not panel.adapter.coords.adjacent(st.hex,z.hex,panel.adapter.grid) then return nil end
        out[#out+1]={unit={id=z.guid},side=st.side,arm=st.arm or st.kind,hex=z.hex}
    end
    return out
end
function M.presentChargeMove(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or not list(spec.path) or not list(spec.zones)
        or spec.context_reviewed~=true or not token(spec.evidence) or spec.reaction_clear~=true or spec.frontal_contact_confirmed~=true then
        return fail("reviewed charge path and reaction context required")
    end
    local d,rider,target,err=charge(panel,spec.id)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge moving player") end
    local id=key(spec.id,"move")
    local request={id=spec.id,path=copy(spec.path),zones=copy(spec.zones),context_reviewed=true,evidence=spec.evidence,
        reaction_clear=true,frontal_contact_confirmed=true}
    local duplicate=existing(panel,id,request,player,rider.side)
    if duplicate then return duplicate end
    if rider.charge_contact or rider.hex~=d.result.origin or not equal(rider,d.postExpected[d.request.guid])
        or target.charge_targeted~=false or target.assault_target~=false or target.state~="good" then return fail("charge origin or target changed") end
    local expected=board(panel)
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local zones=zoneSources(panel,rider,spec.zones)
    if not expected or not zones then return fail("charge occupancy or reaction sources missing") end
    local current=rider.hex
    local nextStep,costs,visited={},{},{[current]=true}
    local unit=normalized(d.request.guid,rider)
    local spent=0
    for _,to in ipairs(spec.path) do
        if not token(to) or visited[to] or not panel.adapter.coords.adjacent(current,to,panel.adapter.grid) then return fail("charge path not contiguous") end
        for _,st in pairs(expected) do if st.hex==to then return fail("occupied charge path requires crossing/stack resolver",to) end end
        local cost=api.title_movement.chargeStep(api,map,rider,current,to)
        if not cost.ok then return cost end
        local active={}
        for _,z in ipairs(zones) do
            if z.unit.id~=d.request.target or not panel.adapter.coords.adjacent(current,target.hex,panel.adapter.grid) then active[#active+1]=z end
        end
        local reaction=api.opportunity.check({mover=unit,action="leave",from=current,to=to,zones=active})
        if reaction.status~="ok" or reaction.opportunity_fire or reaction.opportunity_reactions then return fail("charge movement reaction must resolve first",reaction) end
        nextStep[current]=to;costs[current]=cost.cost;visited[to]=true;spent=spent+cost.cost;current=to
    end
    if not panel.adapter.coords.adjacent(current,target.hex,panel.adapter.grid) then return fail("charge contact not reached") end
    local reach=api.cavalry.reach({unit=unit,origin=rider.hex,charge_id=spec.id,zone=d.result.zone.zone,
        deps={neighbors=function(_,from)return nextStep[from] and {nextStep[from]} or {} end,
            step_cost=function(_,from,to)if nextStep[from]==to then return costs[from] end end}})
    if reach.status~="ok" or spent>5 or (#spec.path>0 and reach.mp[current]~=spent) then return fail("charge MP or zone unresolved",reach) end
    local reachable=#spec.path==0
    for _,h in ipairs(reach.reachable or {}) do if h.hex==current and h.mp==spent then reachable=true end end
    if not reachable then return fail("charge destination not reachable",reach) end
    local result={status="contact",spent=spent,path=copy(spec.path),contact_hex=current,target_hex=target.hex,reach=reach}
    local moves={}
    if current~=rider.hex then moves[d.request.guid]={from=rider.hex,to=current} end
    local receipt={kind="cavalry_charge_move",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="cavalry_charge_move",side=rider.side,
        options={{id="apply",label="落实冲锋移动 "..spent.." MP 至 "..current}},
        rule_commit=receipt,effects={units={{guid=d.request.guid,hex=current,charge_contact=true},{guid=d.request.target,charge_targeted=true}},
        log="骑兵冲锋接敌 "..spec.id}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.chargeStatus(api,panel,id)
    if not panel or not token(id) then return fail("charge ID required") end
    local d,rider,target,err=charge(panel,id)
    if not d then return err end
    local moved=panel.ruleReceipts[key(id,"move")]
    if not moved then return {ok=true,stage="charge_movement",stages=copy(d.result.stages)} end
    if not rider.charge_contact or not target.charge_targeted or not panel.adapter.coords.adjacent(rider.hex,target.hex,panel.adapter.grid) then return fail("charge contact changed") end
    local resisted=panel.ruleReceipts[key(id,"resist")]
    local latest=resisted or moved
    local post=latest.postExpected or latest.expected
    if not equal(rider,post[d.request.guid]) or not equal(target,post[d.request.target]) then return fail("charge contact snapshot changed") end
    if resisted then return {ok=true,stage="defensive_fire",result=copy(resisted.result)} end
    local options=api.cavalry.reactions({charge={id=id,kind="cavalry",unit=normalized(d.request.guid,rider)},
        target=normalized(d.request.target,target),distance=1})
    if options.status~="ok" then return fail("charge reactions unresolved",options) end
    return {ok=true,stage="reaction",options=copy(options.candidates)}
end
function M.presentResist(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.choice~="resist_roll" or spec.context_reviewed~=true
        or not token(spec.evidence) or not list(spec.modifiers) then return fail("explicit reviewed resistance decision required") end
    local d,rider,target,err=charge(panel,spec.id)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=target.side then return fail("wrong charge defender") end
    local id=key(spec.id,"resist")
    local request={id=spec.id,choice=spec.choice,dice=spec.dice,defensive_die=spec.defensive_die,context_reviewed=true,evidence=spec.evidence,modifiers=copy(spec.modifiers)}
    local duplicate=existing(panel,id,request,player,target.side)
    if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="reaction" or target.state~="good" then return fail("ordinary formed resistance not pending") end
    local allowed
    for _,candidate in ipairs(status.options) do if candidate.kind=="resist_roll" then allowed=true end end
    if not allowed then return fail("resistance not offered by cavalry rules") end
    local event=api.morale.newEvent({id=id,cause="charge_resistance"})
    local known={}
    for _,mod in ipairs(spec.modifiers) do
        if type(mod)~="table" or not token(mod.source) or known[mod.source] then return fail("invalid or repeated resistance modifier") end
        known[mod.source]=true
        if not api.morale.addReason(event,{unit=d.request.target,source=mod.source,value=mod.value}).ok then return fail("invalid resistance modifier") end
    end
    local morale=api.morale.resolve(event,{dice=spec.dice,stack={{id=d.request.target,morale=target.morale,state=target.state}}})
    local resisted=api.cavalry.resistCheck({unit=normalized(d.request.target,target),morale=morale,auto_resist=false,dice=spec.defensive_die,charge_kind="cavalry"})
    if resisted.status~="ok" then return fail("charge resistance unresolved",resisted) end
    local result={status="ok",morale=morale,resistance=resisted}
    local receipt={kind="cavalry_charge_resist",request=request,result=result,expected={[d.request.guid]=rider,[d.request.target]=target}}
    local action=panel.session.newAction({id=id,step="cavalry_charge_resist",side=target.side,
        options={{id="apply",label="落实冲锋抵抗检定"}},rule_commit=receipt,
        effects={units={{guid=d.request.target,state=resisted.state_after}},log="骑兵冲锋抵抗 "..spec.id}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
return M
