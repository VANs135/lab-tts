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
local READINESS_STATES={ready=true,fatigued=true,exhausted=true}
-- 19.13／19.15：备战度与冲锋标记是盘面状态，只能由图包初设或盘上实际标记带来。
-- 缺项时一律照旧中止；这里只把缺的是哪几项列清楚，供调用方打印缺失清单，
-- 判定、默认值与状态改动都与此表无关（不设默认、不补值、不改已提交记录）。
local function riderInputGaps(st,allowDisorder)
    local gaps={}
    if type(st)~="table" then return {"unit_state"} end
    if (st.arm or st.kind)~="cavalry" then gaps[#gaps+1]="kind=cavalry" end
    if st.formation~="line" then gaps[#gaps+1]="formation=line" end
    if st.state~="good" and not (allowDisorder and st.state=="disorder") then
        gaps[#gaps+1]=(st.state==nil) and "state_missing" or ("state="..tostring(st.state))
    end
    if not READINESS_STATES[st.readiness] then
        gaps[#gaps+1]=(st.readiness==nil) and "readiness_missing" or ("readiness="..tostring(st.readiness))
    end
    if type(st.strength)~="number" or st.strength<=0 then gaps[#gaps+1]="strength" end
    if st.points~=st.strength then gaps[#gaps+1]="points" end
    if type(st.charge_flipped)~="boolean" then gaps[#gaps+1]="charge_flipped_missing"
    elseif st.charge_flipped then gaps[#gaps+1]="charge_marker_back" end
    if type(st.charge_active)~="boolean" then gaps[#gaps+1]="charge_active_missing"
    elseif st.charge_active then gaps[#gaps+1]="charge_active" end
    if type(st.charge_contact)~="boolean" then gaps[#gaps+1]="charge_contact_missing"
    elseif st.charge_contact then gaps[#gaps+1]="charge_contact" end
    if st.in_assault~=false then gaps[#gaps+1]="in_assault" end
    return gaps
end
local function counterStateGaps(panel,guid,unit,side)
    local gaps={}
    if type(unit)~="table" then return {"unit_state"} end
    if (unit.arm or unit.kind)~="cavalry" then gaps[#gaps+1]="kind=cavalry" end
    if unit.side~=side then gaps[#gaps+1]="side" end
    if not token(unit.hex) then gaps[#gaps+1]="hex" end
    if type(unit.strength)~="number" or unit.strength<=0 then gaps[#gaps+1]="strength" end
    if unit.points~=unit.strength then gaps[#gaps+1]="points" end
    if type(unit.charge_flipped)~="boolean" then gaps[#gaps+1]="charge_flipped_missing"
    elseif unit.charge_flipped then gaps[#gaps+1]="charge_marker_back" end
    if unit.charge_active==true then gaps[#gaps+1]="charge_active" end
    if not panel.adapter.positions or panel.adapter.positions[guid]~=unit.hex then gaps[#gaps+1]="position" end
    return gaps
end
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
        local gaps=counterStateGaps(panel,entry.guid,unit,spec.side)
        if #gaps>0 then return fail("cavalry_counter_state_or_marker_missing",{guid=entry.guid,state_inputs=gaps}) end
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
local function eligibleRider(st,allowDisorder)
    return st and (st.arm or st.kind)=="cavalry" and st.formation=="line" and (st.state=="good" or (allowDisorder and st.state=="disorder")) and st.readiness=="ready"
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
        or type(target.strength)~="number" or target.strength<=0 then
        -- 中止原因保持不变；只把骑兵这一侧缺的状态输入列出来，便于打印缺失清单。
        local gaps=riderInputGaps(rider)
        if rider and rider.charge_active then gaps[#gaps+1]="charge_active" end
        if rider and rider.charge_contact then gaps[#gaps+1]="charge_contact" end
        if rider and rider.in_assault~=false then gaps[#gaps+1]="in_assault" end
        if rider and not single(panel,spec.guid,rider) then gaps[#gaps+1]="stacked_or_multi_hex" end
        if #gaps>0 then return fail("ordinary single line cavalry and formed infantry target required",
            {guid=spec.guid,state_inputs=gaps,side="rider"}) end
        return fail("ordinary single line cavalry and formed infantry target required",
            {guid=spec.target,side="target"})
    end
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
-- 19.18.3: a successful adjacent opportunity charge is already in
-- contact. Derive the combat context from its actual confirmed decision;
-- do not insert fictional ordinary declare/move receipts or charge twice.
local function opportunityContact(panel,id)
    local rec=panel.ruleReceipts[id]
    if not rec or rec.kind~="cavalry_reaction_decision" or rec.decision~="opportunity_charge"
        or rec.used==true or type(rec.expected)~="table" or type(rec.postExpected)~="table" then return nil end
    local guid=rec.guid
    local pre=rec.expected[guid];local post=rec.postExpected[guid]
    if not eligibleRider(pre) or not post or not post.charge_active or not post.charge_contact or not post.charge_flipped
        or post.readiness~="fatigued" then return nil end
    local suffix="-"..pre.side
    if type(rec.proposal_id)~="string" or rec.proposal_id:sub(-#suffix)~=suffix
        or id~=rec.proposal_id.."-decided" then return nil end
    local pid=rec.proposal_id:sub(1,#rec.proposal_id-#suffix)
    local proposal=panel.ruleReceipts[pid]
    if not proposal or (proposal.kind~="assault_advance_proposal" and proposal.kind~="assault_reserve_reaction_proposal") or proposal.used==true or not proposal.result
        or not proposal.result.opportunity or not proposal.result.opportunity.opportunity_reactions then return nil end
    local reserve=proposal.kind=="assault_reserve_reaction_proposal"
    local listed=false
    for _,source in ipairs(proposal.result.opportunity.reaction_sources or {}) do
        local sourceGuid=type(source.unit)=="table" and source.unit.id or source.unit
        if sourceGuid==guid and source.side==pre.side then listed=true end
    end
    if not listed then return nil end
    local target=proposal.result.mover_guid
    local beforeTarget=rec.expected[target];local afterTarget=rec.postExpected[target]
    if not beforeTarget or not afterTarget or beforeTarget.side==pre.side or (beforeTarget.arm or beforeTarget.kind)~="infantry"
        or beforeTarget.formation~="line" and beforeTarget.formation~="column"
        or beforeTarget.state~="good" and beforeTarget.state~="disorder"
        or afterTarget.hex~=beforeTarget.hex or afterTarget.charge_targeted~=true then return nil end
    if not rec.result or not rec.result.core or not rec.result.morale or not rec.result.morale.results or not rec.result.morale.results[1]
        or rec.result.morale.results[1].outcome~="pass" or rec.result.core.readiness_loss~=1 then return nil end
    local straight=1
    local advanceStep=not reserve and proposal.result.rider_guid==guid and proposal.result.rider_to~=nil
    if reserve or advanceStep then
        -- The reserve window was actually created before the proposed
        -- entry, and the acting rider moved one verified straight hex.
        -- No ordinary declaration or fictional movement is inserted.
        local move=rec.position_moves and rec.position_moves[guid]
        if proposal.result.rider_guid~=guid or proposal.guid~=target or proposal.result.from~=beforeTarget.hex
            or post.hex~=proposal.result.rider_to or not move or move.from~=pre.hex or move.to~=post.hex
            or not equal(proposal.expected,rec.expected) or not equal(proposal.position_snapshot,rec.position_snapshot)
            or rec.result.core.move_hexes~=1
            or (reserve and (beforeTarget.in_assault~=false or beforeTarget.assault_target~=false or beforeTarget.state~="good"))
            or (advanceStep and (beforeTarget.in_assault~=true
                or (proposal.result.advance_kind=="entry" and beforeTarget.state~="disorder")
                or (beforeTarget.state~="good" and beforeTarget.state~="disorder")))
            or not panel.adapter.coords.adjacent(post.hex,beforeTarget.hex,panel.adapter.grid) then return nil end
        local dir
        for _,side in ipairs({"E","SE","SW","W","NW","NE"}) do
            if panel.adapter.coords.neighbor(pre.hex,side,panel.adapter.grid)==post.hex
                and panel.adapter.coords.neighbor(post.hex,side,panel.adapter.grid)==beforeTarget.hex then dir=side end
        end
        if not dir then return nil end
        straight=2
    elseif post.hex~=pre.hex or not panel.adapter.coords.adjacent(pre.hex,beforeTarget.hex,panel.adapter.grid) or rec.result.core.move_hexes~=0 then return nil end
    return {opportunity=true,source_id=id,source=rec,proposal=proposal,request={id=id,guid=guid,target=target,keep_readiness=false},
        result={origin=pre.hex,target_hex=beforeTarget.hex,opportunity_straight=straight},postExpected=rec.postExpected}
end
-- 19.18.2：这次真实机会冲锋是否来自多堆共同推进（含两格机会区一格接敌），
-- 而不是储备入场窗口；两者的自动退路影响来源不同。
local function fromAdvanceProposal(d)
    return d.opportunity==true and d.proposal and d.proposal.kind=="assault_advance_proposal" and true or false
end
local function charge(panel,id)
    local d=panel.ruleReceipts[key(id,"declare")] or opportunityContact(panel,id)
    if not d then return nil,nil,nil,fail("confirmed charge declaration or actual adjacent opportunity contact required") end
    local rider,target=panel:unitState(d.request.guid),panel:unitState(d.request.target)
    local outcome=panel.ruleReceipts[key(id,"outcome")]
    local bounce=panel.ruleReceipts[key(id,"bounce-morale")]
    local bounceMove=panel.ruleReceipts[key(id,"bounce-move")]
    local bounceRout=panel.ruleReceipts[key(id,"bounce-rout")]
    local surrendered=outcome and (outcome.result.surrender_guid or outcome.result.retreat_eliminated and outcome.result.retreat_guid)
        or bounceRout and bounceRout.result.eliminated_guid or bounceMove and bounceMove.result.eliminated_guid
    local pursuit=panel.ruleReceipts[key(id,"pursuit")]
    local pursuitEliminated=pursuit and pursuit.result.eliminated_guid
    -- 19.11.1: if the last actual pursuit step itself eliminates the
    -- target, the zero-strength counter may briefly share the destination
    -- before its own side confirms physical removal. No live enemy stacking.
    local terminalPair=pursuitEliminated==d.request.target and pursuit.result.contact_elimination==true
        and rider and target and not target.removed and target.strength==0 and target.points==0
        and rider.hex==target.hex and pursuit.result.hex==rider.hex
        and panel.adapter.positions[d.request.guid]==rider.hex and panel.adapter.positions[d.request.target]==target.hex
    if terminalPair then
        for guid,hex in pairs(panel.adapter.positions) do
            if hex==rider.hex and guid~=d.request.guid and guid~=d.request.target then terminalPair=false end
        end
    end
    local function validSurrender(guid,st)
        return st and st.strength==0 and st.points==0
            and (st.removed==true and panel.adapter.positions[guid]==nil or st.removed~=true and (single(panel,guid,st) or (terminalPair and guid==d.request.target)))
    end
    local riderValid
    if surrendered==d.request.guid then
        riderValid=validSurrender(d.request.guid,rider) and rider.charge_active==false and rider.charge_contact==false
    elseif (outcome and outcome.result.rout_guid==d.request.guid) or bounceRout then
        riderValid=rider and rider.strength>0 and rider.points==rider.strength and rider.state=="pgd" and rider.formation=="pgd"
            and rider.readiness==(d.opportunity and d.postExpected[d.request.guid].readiness or "ready")
            and rider.charge_active and rider.charge_contact and rider.charge_flipped==(d.opportunity==true)
            and single(panel,d.request.guid,rider)
    else
        local basis=copy(rider)
        if d.opportunity and basis and basis.readiness==d.postExpected[d.request.guid].readiness and basis.charge_flipped==true then
            basis.readiness=d.source.expected[d.request.guid].readiness;basis.charge_flipped=false
        end
        riderValid=eligibleRider(basis,outcome~=nil or bounce~=nil) and rider.charge_active and (single(panel,d.request.guid,rider) or terminalPair)
    end
    local targetValid
    if surrendered==d.request.target or pursuitEliminated==d.request.target then
        targetValid=validSurrender(d.request.target,target) and target.charge_targeted==false
    else
        targetValid=single(panel,d.request.target,target)
    end
    if not riderValid or not targetValid or (not outcome and target.hex~=d.result.target_hex) then return nil,nil,nil,fail("charge contact changed") end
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
    -- Title rule 4.9.1: cavalry may not charge into melee across a steep slope hexside.
    local contactEdge=map and type(map.crossing)=="function" and map.crossing(current,target.hex)
    if type(contactEdge)=="table" and contactEdge.slope==2 then return fail("charge_steep_slope_forbidden_4_47") end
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
    local finish=panel.ruleReceipts[key(id,"finish")]
    if finish then return {ok=true,stage="complete",result=copy(finish.result)} end
    local d,rider,target,err=charge(panel,id)
    if not d then return err end
    local outcome=panel.ruleReceipts[key(id,"outcome")]
    if outcome then
        local advance=panel.ruleReceipts[key(id,"advance")]
        local recall=panel.ruleReceipts[key(id,"recall")]
        local pursuit=panel.ruleReceipts[key(id,"pursuit")]
        local regroup=panel.ruleReceipts[key(id,"regroup")]
        local latest=regroup or pursuit or recall or advance or outcome
        local post=latest.postExpected or latest.expected
        local pursuitEliminated=pursuit and pursuit.result.eliminated_guid
        local surrendered=outcome.result.surrender_guid or (outcome.result.retreat_eliminated and outcome.result.retreat_guid) or pursuitEliminated
        local removalSource=pursuitEliminated and pursuit or outcome
        local removed=false
        if surrendered then
            local st=panel:unitState(surrendered)
            local receipt=panel.ruleReceipts["eliminate-"..surrendered]
            if st.removed then
                if not receipt or receipt.kind~="elimination" or not equal(receipt.expected[surrendered],removalSource.postExpected[surrendered])
                    or not equal(receipt.postExpected[surrendered],st) then return fail("charge surrender removal receipt missing") end
                removed=true
            elseif receipt then return fail("charge surrender removal snapshot changed") end
        end
        if not (removed and surrendered==d.request.guid) and not equal(rider,post[d.request.guid]) then return fail("charge result snapshot changed") end
        if not (removed and surrendered==d.request.target) and not equal(target,post[d.request.target]) then return fail("charge result snapshot changed") end
        if surrendered and not removed then return {ok=true,stage=pursuitEliminated and "pursuit_removal" or "surrender_removal",guid=surrendered,result=copy(removalSource.result)} end
        local stage
        if surrendered==d.request.guid then stage="finish"
        elseif surrendered==d.request.target and not pursuitEliminated then stage=regroup and "finish" or advance and "regroup" or "advance"
        else stage=(outcome.result.code:match("^AD") or outcome.result.code=="AR") and "finish" or (regroup and "finish" or (pursuit or recall and recall.result.recalled) and "regroup" or recall and "pursuit" or advance and "recall" or "advance") end
        return {ok=true,stage=stage,result=copy(latest.result)}
    end
    local bounceMove=panel.ruleReceipts[key(id,"bounce-move")]
    local bounceMorale=panel.ruleReceipts[key(id,"bounce-morale")]
    if bounceMove then
        local bounceRout=panel.ruleReceipts[key(id,"bounce-rout")]
        local latest=bounceRout or bounceMorale or bounceMove
        local post=latest.postExpected or latest.expected
        local bounceRemoval=bounceRout and bounceRout.result.eliminated_guid and bounceRout or bounceMove.result.eliminated_guid and bounceMove
        if bounceRemoval then
            if not equal(target,post[d.request.target]) then return fail("charge bounce target snapshot changed") end
            if rider.removed then
                local removed=panel.ruleReceipts["eliminate-"..d.request.guid]
                if not removed or removed.kind~="elimination" or not equal(removed.expected[d.request.guid],post[d.request.guid])
                    or not equal(removed.postExpected[d.request.guid],rider) then return fail("bounce removal receipt missing") end
            else
                if not equal(rider,post[d.request.guid]) then return fail("bounce defeated rider snapshot changed") end
                return {ok=true,stage="bounce_removal",guid=d.request.guid,result=copy(bounceRemoval.result)}
            end
        elseif not equal(rider,post[d.request.guid]) or not equal(target,post[d.request.target]) then return fail("charge bounce snapshot changed") end
        return {ok=true,stage=(bounceRemoval or bounceRout) and "finish" or bounceMorale and (bounceMorale.result.passed and "finish" or "bounce_rout_pending") or "bounce_morale",result=copy(latest.result)}
    end
    local moved=panel.ruleReceipts[key(id,"move")] or (d.opportunity and d.source)
    if not moved then return {ok=true,stage="charge_movement",stages=copy(d.result.stages)} end
    if not rider.charge_contact or not target.charge_targeted or not panel.adapter.coords.adjacent(rider.hex,target.hex,panel.adapter.grid) then return fail("charge contact changed") end
    local resisted=panel.ruleReceipts[key(id,"resist")]
    local fired=panel.ruleReceipts[key(id,"defensive-fire")]
    local melee=panel.ruleReceipts[key(id,"melee")]
    local latest=melee or fired or resisted or moved
    local post=latest.postExpected or latest.expected
    if not equal(rider,post[d.request.guid]) or not equal(target,post[d.request.target]) then return fail("charge contact snapshot changed") end
    if melee then return {ok=true,stage="apply_results",result=copy(melee.result)} end
    if fired then return {ok=true,stage="melee",result=copy(fired.result)} end
    if resisted then return {ok=true,stage="defensive_fire",result=copy(resisted.result)} end
    if d.opportunity then
        local front=false
        for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
            if panel.adapter.coords.neighbor(rider.hex,dir,panel.adapter.grid)==target.hex and api.move.edgeRelation(rider.facing,dir)=="front" then front=true end
        end
        if not front then return fail("opportunity charge actual rider front not verified") end
    end
    local options=api.cavalry.reactions({charge={id=id,kind=d.opportunity and "opportunity" or "cavalry",unit=normalized(d.request.guid,rider)},
        target=normalized(d.request.target,target),distance=1})
    if options.status~="ok" then return fail("charge reactions unresolved",options) end
    if d.opportunity then
        local choices={};for _,candidate in ipairs(options.candidates) do if candidate.kind=="resist_roll" then choices[#choices+1]=candidate end end
        if #choices~=1 then return fail("ordinary opportunity target resistance unresolved") end
        return {ok=true,stage="reaction",options=choices,opportunity_source=d.source_id}
    end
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
    if not status.ok or status.stage~="reaction" or target.state~="good" and not (d.opportunity and target.state=="disorder") then return fail("ordinary formed resistance not pending") end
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
local morale=api.morale.resolve(event,{dice=spec.dice,stack={{id=d.request.target,morale=target.morale,state=target.state,formation=target.formation}}})
    local resisted=api.cavalry.resistCheck({unit=normalized(d.request.target,target),morale=morale,auto_resist=false,dice=spec.defensive_die,charge_kind=d.opportunity and "opportunity" or "cavalry"})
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
-- 19.1.2: defensive fire takes place before melee and causes -6 per
-- casualty. Only a verified ordinary frontal infantry shot is supported.
local function actualContactDirection(api,panel,defender,attacker)
    for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
        if panel.adapter.coords.neighbor(defender.hex,dir,panel.adapter.grid)==attacker.hex then
            return api.move.edgeRelation(defender.facing,dir)
        end
    end
end
function M.presentDefensiveFire(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.fire)~="boolean"
        or type(spec.defender_front_verified)~="boolean" or spec.context_reviewed~=true
        or not token(spec.evidence) or spec.additional_dice_shift~=0 then return fail("reviewed charge defensive fire decision required") end
    local d,rider,target,err=charge(panel,spec.id)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=target.side then return fail("wrong charge defender") end
    local id=key(spec.id,"defensive-fire")
    local request={id=spec.id,fire=spec.fire,defender_front_verified=spec.defender_front_verified,dice=spec.dice,
        context_reviewed=true,evidence=spec.evidence,additional_dice_shift=0}
    local duplicate=existing(panel,id,request,player,target.side)
    if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="defensive_fire" or target.state~="good" and not (d.opportunity and target.state=="disorder") then return fail("ordinary defensive fire not pending; disorder rules required") end
    if d.opportunity then
        local direction=actualContactDirection(api,panel,target,rider)
        if direction~="front" and direction~="flank" and direction~="rear" then return fail("opportunity defender actual facing incomplete") end
        if (direction=="front")~=spec.defender_front_verified then return fail("opportunity defensive fire actual facing mismatch") end
    end
    if spec.fire~=spec.defender_front_verified then return fail("defensive fire requires frontal contact") end
    local result={status="ok",fired=false,losses=0,melee_dice_shift=0}
    local patches={}
    if spec.fire then
        local map=spec.map or api.newTitleMap()
        local ft=api.title_fire_tables
        local defense=map and ft.cavalryDefense(api,rider,map.terrain(rider.hex))
        local lookups=ft.assaultLookups(api,{[d.request.target]=target})
        if not defense or not defense.ok or not lookups.ok then return fail("ordinary cavalry defense or fire table missing") end
        local v=lookups.values[d.request.target]
        local row=copy(v.row)
        local printed=v.printed_fire
        local multiplier=status.result.resistance.firepower_multiplier
        if row.mode=="multiplier" then row.multiplier=row.multiplier*multiplier
        elseif row.mode=="printed" then printed=printed*multiplier
        else return fail("unsupported defensive fire value") end
        local value=api.shooting.fireValue({rows={[d.request.target]=row}},{kind="infantry",formation=target.formation,
            row_key=d.request.target,firing_points=v.firing_points,strength=target.strength,printed_fire=printed,
            state=target.state,first_fire_used=target.first_fire_used,in_assault=false})
        if value.status~="ok" then return fail("defensive fire value unresolved") end
        local shot=api.fire.resolve({firepower=value.value,defense=defense.defense,dice=spec.dice,table=lookups.combat})
        if shot.status~="result" and shot.status~="no_loss" then return fail("defensive fire table unresolved",shot) end
        local loss=shot.effects and shot.effects.losses
        if type(loss)~="number" or loss%1~=0 or loss<0 then return fail("defensive fire loss missing") end
        local allocated=api.casualty.allocate({event=id,cause="defensive_fire",losses=loss,
            stack={{id=d.request.guid,kind="cavalry",strength=rider.strength,base=rider.base,echelon=rider.echelon,capabilities=rider.capabilities}}})
        if allocated.status~="ok" or allocated.unallocated~=0 then return fail("defensive casualty allocation unresolved",allocated) end
        result={status="ok",fired=true,losses=loss,melee_dice_shift=-6*loss,firepower=value.value,defense=defense,shot=shot,allocation=allocated}
        patches={{guid=d.request.guid,strength=rider.strength-loss},{guid=d.request.target,first_fire_used=true}}
    elseif spec.dice~=nil then return fail("ineligible defensive fire must not roll") end
    local receipt={kind="cavalry_defensive_fire",request=request,result=result,expected={[d.request.guid]=rider,[d.request.target]=target}}
    local action=panel.session.newAction({id=id,step="cavalry_defensive_fire",side=target.side,
        options={{id="apply",label=spec.fire and "落实冲锋防御火力" or "确认无正面防御火力"}},
        rule_commit=receipt,effects={units=patches,log="骑兵冲锋防御火力 "..spec.id.." 伤亡 "..result.losses}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local function measuredCharge(panel,d,moved)
    local route={d.result.origin}
    for _,h in ipairs(moved.result.path) do route[#route+1]=h end
    route[#route+1]=d.result.target_hex
    local last,count=nil,0
    for i=#route,2,-1 do
        local found
        for _,side in ipairs({"E","SE","SW","W","NW","NE"}) do
            if panel.adapter.coords.neighbor(route[i-1],side,panel.adapter.grid)==route[i] then found=side;break end
        end
        if not found then return nil end
        if last and last~=found then break end
        last=found;count=count+1
    end
    return count
end
local function tableForCavalry(raw)
    if type(raw)~="table" or type(raw.columns)~="table" or type(raw.rows)~="table" then return nil end
    local cells={}
    for _,col in ipairs(raw.columns) do cells[col.id]={} end
    for dice,row in pairs(raw.rows) do
        for col,cell in pairs(row) do
            if cells[col] then cells[col][dice]={result=cell.kind=="blank" and "blank" or cell.code,kind=cell.kind} end
        end
    end
    return {id=raw.id,cells=cells,columns=raw.columns,status=raw.status}
end
local function meleeValue(api,st,guid,context,other)
    local u=normalized(guid,st)
    u.melee=st.printed_melee;u.fire=st.printed_fire;u.deployed_hexes=1;u.participating_hexes=1
    local derived=api.casualty.derive(u)
    if derived.status~="ok" then return nil,derived end
    u.melee=derived.melee;u.lance=derived.lance or u.lance
    context.opposing_stack={other}
    return api.assaultUnitModifiers.derive(u,context)
end
function M.presentMelee(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or (spec.target_direction~="front" and spec.target_direction~="flank" and spec.target_direction~="rear") or (spec.time_of_day~="day" and spec.time_of_day~="dusk" and spec.time_of_day~="night")
        or type(spec.leader_modifier)~="number" or spec.leader_modifier%1~=0 then return fail("reviewed frontal cavalry melee context required") end
    local d,rider,target,err=charge(panel,spec.id)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge player") end
    local id=key(spec.id,"melee")
    local request={id=spec.id,dice=spec.dice,context_reviewed=true,evidence=spec.evidence,target_direction=spec.target_direction,
        time_of_day=spec.time_of_day,leader_modifier=spec.leader_modifier}
    local duplicate=existing(panel,id,request,player,rider.side)
    if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="melee" then return fail("charge melee not pending") end
    if d.opportunity then
        if actualContactDirection(api,panel,target,rider)~=spec.target_direction then return fail("opportunity melee actual target direction mismatch") end
    elseif spec.target_direction~="front" then return fail("ordinary charge side/rear entry requires separate resolver") end
    local moved=panel.ruleReceipts[key(spec.id,"move")]
    local straight=d.opportunity and d.result.opportunity_straight or measuredCharge(panel,d,moved)
    if not straight then return fail("straight charge distance unresolved") end
    local fire=panel.ruleReceipts[key(spec.id,"defensive-fire")]
    local resist=panel.ruleReceipts[key(spec.id,"resist")]
    local combatRider=copy(rider)
    if d.opportunity then combatRider.readiness=d.source.expected[d.request.guid].readiness end
    local attack,attackErr=meleeValue(api,combatRider,d.request.guid,{role="attacker",target_direction=spec.target_direction,target_formation=target.formation,
        short_charge=straight<3,straight_charge_hexes=straight,maintained_readiness=d.request.keep_readiness,
        time_of_day=spec.time_of_day,require_complete=true,is_stack_top=true},normalized(d.request.target,target))
    local defend,defendErr=meleeValue(api,target,d.request.target,{role="defender",target_formation=rider.formation,
        require_complete=true,is_stack_top=true},normalized(d.request.guid,rider))
    if not attack or attack.status~="ok" or not defend or defend.status~="ok" then return fail("cavalry melee value unresolved",attackErr or defendErr or attack or defend) end
    -- Author odds expects integers; preserve exact fractional ratio by a
    -- common scale (base strengths and simple ordinary multipliers).
    local scale=rider.base*target.base*36
    local function exactInt(v)local n=v*scale;local r=math.floor(n+0.5);return math.abs(n-r)<1e-6 and r or nil end
    local av,dv=exactInt(attack.melee),exactInt(defend.melee)
    if not av or not dv or av<=0 or dv<=0 then return fail("cavalry exact melee ratio unresolved") end
    local chart=tableForCavalry(api.assaultMeleeTable)
    if not chart then return fail("assault melee table missing") end
    local odds=api.cavalry.odds({attacker_melee=av,defender_melee=dv,column_shift=resist.result.resistance.defensive_shift,columns=chart.columns})
    if odds.status~="ok" then return fail("cavalry odds unresolved",odds) end
    local rolled=api.cavalry.meleeRoll({dice=spec.dice,dice_shift=fire.result.melee_dice_shift+spec.leader_modifier,
        leader_modifier=spec.leader_modifier,column=odds.column,table=chart})
    if rolled.status~="ok" then return fail("cavalry melee table unresolved",rolled) end
    local result={status="ok",code=rolled.result,attack=attack,defend=defend,straight_charge_hexes=straight,
odds=odds,rolled=rolled,source_status=chart.status or "transcribed_needs_proofread",opportunity_source=d.source_id,target_direction=spec.target_direction}
    local receipt={kind="cavalry_charge_melee",request=request,result=result,expected={[d.request.guid]=rider,[d.request.target]=target}}
    local action=panel.session.newAction({id=id,step="cavalry_charge_melee",side=rider.side,
        options={{id="apply",label="记录骑兵近战结果，等待后续落实"}},
        rule_commit=receipt,effects={log="骑兵近战 "..spec.id.." "..rolled.result}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 19.1.2 uses the same involuntary flinch priority as infantry assault.
-- Keep outcomes, movement and finishing distinct; a losing cavalry stack
-- is ineligible for regrouping, so no artificial movement is inserted.
-- 19.9.3 gives one third of printed MP. 13.1.1.1 explicitly rounds
-- every adjusted MP to the nearest integer (half up). The printed-11
-- example's formula 11/3=4 and 17-4=13 agrees; its solitary "3 MP"
-- wording conflicts. Keep the author floor as diagnostic only.
-- A lost point occurs on leaving its ZOI hex (10.5). If the final
-- point is lost before the planned route ends, stop at that actual
-- departure, not at a later fictitious destination.
local function eliminatedRetreatPrefix(planned,strength)
    if not planned or type(strength)~="number" or strength%1~=0 or strength<=0 then return nil end
    if planned.retreat_loss>=strength then
        local killed=planned.lost_hexes and planned.lost_hexes[strength]
        if not killed then return nil end
        for index,hex in ipairs(planned.path or {}) do
            if hex==killed then
                local last=math.min(index+1,#planned.path)
                local prefix={};for n=1,last do prefix[n]=planned.path[n] end
                return {path=prefix,final_hex=prefix[#prefix],reason="retreat_loss_elimination"}
            end
        end
        return nil
    elseif planned.removed then
        return {path=copy(planned.path),final_hex=planned.final_hex,reason=planned.ended=="off_map" and "off_map" or "no_legal_retreat"}
    end
    return nil
end
local function bounceBudget(printed)
    if type(printed)~="number" or printed<=0 or printed%1~=0 then return nil end
    return math.floor(printed/3+0.5)
end
-- Actual blank-melee bounce precedes the separately locked morale roll.
-- Derive real ordinary infantry influence for actual one-step reserve battle retreats.
local function reserveRetreatZones(api,panel,expected,enemies,map,spec,allowCavalry,allowDisorder)
    if #spec.zones~=0 or spec.cover_hex~=nil or spec.collapse_hex~=nil or not map or type(map.terrain)~="function" or type(map.crossing)~="function" then
        return nil,fail("reserve opportunity retreat uses verified automatic influence and cover")
    end
    local zones={}
    for _,enemy in ipairs(enemies) do
        local u=expected[enemy.id]
        if (enemy.kind~="infantry" and not (allowCavalry and enemy.kind=="cavalry" and u.formation=="line"))
            or u.multi_hex or (type(u.cells)=="table" and #u.cells>1)
            or (u.state~="good" and not (allowDisorder and u.state=="disorder" and enemy.kind=="infantry"))
            or (u.formation~="line" and u.formation~="column") then
            return nil,fail("reserve opportunity flinch special enemy influence pending",enemy.id)
        end
        local dirs={"E","SE","SW","W","NW","NE"}
        local actualFronts={}
        if u.state=="disorder" then
            for _,dir in ipairs(dirs) do actualFronts[dir]=true end
        elseif u.formation=="column" then
            local center=type(u.facing)=="string" and u.facing or type(u.facing)=="table" and (u.facing.edge or u.facing.front_edge)
            for i,dir in ipairs(dirs) do if dir==center then
                actualFronts={[dirs[(i+4)%6+1]]=true,[dir]=true,[dirs[i%6+1]]=true}
            end end
            if type(u.facing)=="table" and u.facing.front then for _,dir in ipairs(dirs) do
                if (api.move.edgeRelation(u.facing,dir)=="front")~=(actualFronts[dir]==true) then
                    return nil,fail("reserve opportunity conflicting column facing",enemy.id)
                end
            end end
        else
            local front=type(u.facing)=="table" and (u.facing.edges or u.facing.front)
            if not list(front) or #front~=2 then return nil,fail("reserve opportunity line facing unverified",enemy.id) end
            for i,dir in ipairs(dirs) do
                local second=dirs[i%6+1]
                if (front[1]==dir and front[2]==second) or (front[2]==dir and front[1]==second) then actualFronts={[dir]=true,[second]=true} end
            end
        end
        local fronts=0
        for _,dir in ipairs(dirs) do
            if actualFronts[dir] then
                fronts=fronts+1
                local h=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
                if h then
                    local terrain=map.terrain(h);local edge=map.crossing(u.hex,h)
                    if type(terrain)~="table" or terrain.terrain~="Clear" or terrain.sub and terrain.sub~=""
                        or type(edge)~="table" or edge.known~=true or edge.slope~=0 or edge.stream~=0 or edge.river~=0 then
                        return nil,fail("reserve opportunity flinch enemy front terrain unverified",enemy.id)
                    end
                    zones[#zones+1]={unit={id=enemy.id},side=u.side,arm=enemy.kind,hex=h}
                end
            end
        end
        if fronts~=(u.state=="disorder" and 6 or u.formation=="line" and 2 or 3) then return nil,fail("reserve opportunity flinch enemy facing unverified",enemy.id) end
    end
    return zones
end
function M.presentBounceMove(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.choices) or not list(spec.zones) or spec.harassment_clear~=true then return fail("reviewed bounce retreat context required") end
    local d,rider,target,err=charge(panel,spec.id);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong bounce player") end
    local id=key(spec.id,"bounce-move")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices),zones=copy(spec.zones),harassment_clear=true}
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    local melee=panel.ruleReceipts[key(spec.id,"melee")]
    if not status.ok or status.stage~="apply_results" or not melee or melee.result.code~="blank" or rider.state~="good" then
        return fail("ordinary blank cavalry bounce not pending")
    end
    local printed=rider.printed_movement
    local budget=bounceBudget(printed)
    if not budget or budget<=0 then return fail("verified printed bounce movement required") end
    local expected=board(panel)
    local zones=zoneSources(panel,rider,spec.zones)
    if not expected or not zones then return fail("bounce occupancy or influence missing") end
    local enemies={}
    for guid,u in pairs(expected) do
        local arm=u.arm or u.kind
        if u.side~=rider.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") then
            if type(u.strength)~="number" then return fail("enemy strength missing") end
            if u.strength>0 then enemies[#enemies+1]={id=guid,hex=u.hex,kind=arm} end
        end
    end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local automaticRetreatZones
    if d.opportunity and (d.result.opportunity_straight==2 or d.result.opportunity_straight==1) then
        local why
        zones,why=reserveRetreatZones(api,panel,expected,enemies,map,spec,false,d.result.opportunity_straight==1 or fromAdvanceProposal(d))
        if not zones then return why end
        automaticRetreatZones=copy(zones)
    end
    local ctx=api.title_movement.retreatContext(api,map,rider)
    if not ctx.ok then return ctx end
    local planned=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=rider,start=rider.hex,mode="bounce",
        use_all_mp=true,remaining_mp=budget,choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},
        distance=function(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end})
    if planned.status~="ok" then return fail(planned.reason or "bounce path unresolved",planned) end
    local eliminated=planned.removed==true or planned.retreat_loss>=rider.strength
    local removal=eliminated and eliminatedRetreatPrefix(planned,rider.strength)
    if eliminated and not removal then return fail("fatal bounce prefix unresolved",planned) end
    if not eliminated and (planned.remaining_mp~=0 or planned.retreated_hexes==0) then return fail("bounce incomplete movement budget",planned) end
    local actualPath=removal and removal.path or planned.path
    local finalHex=removal and removal.final_hex or planned.final_hex
    for index,choice in ipairs(spec.choices) do if planned.path[index+1]~=choice then return fail("bounce choice mismatch") end end
    for index=2,#actualPath do
        for guid,u in pairs(expected) do if guid~=d.request.guid and u.hex==actualPath[index] then return fail("bounce occupied hex requires stack resolver",actualPath[index]) end end
    end
    local allocated
    if not eliminated then
        allocated=api.casualty.allocate({event=id,cause="involuntary_move",losses=planned.retreat_loss,
            stack={{id=d.request.guid,kind="cavalry",strength=rider.strength,base=rider.base,echelon=rider.echelon,morale=rider.morale}}})
        if allocated.status~="ok" or allocated.applied~=planned.retreat_loss then return fail("bounce loss allocation unresolved",allocated) end
    end
    local result={status="ok",code="blank",budget=budget,printed=printed,budget_basis="13.1.1.1/19.9.3",author_floor=math.floor(printed/3),path=planned,allocation=allocated,
        automatic_retreat_zones=automaticRetreatZones,eliminated_guid=eliminated and d.request.guid or nil,retreat_reason=removal and removal.reason or nil,actual_path=copy(actualPath),actual_final_hex=finalHex}
    local patch={guid=d.request.guid,hex=finalHex,strength=eliminated and 0 or rider.strength-planned.retreat_loss}
    if eliminated then patch.charge_active=false;patch.charge_contact=false end
    local moves={};if finalHex~=rider.hex then moves[d.request.guid]={from=rider.hex,to=finalHex} end
    local receipt={kind="cavalry_bounce_move",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="cavalry_bounce_move",side=rider.side,
        options={{id="apply",label=eliminated and "落实弹回消灭并等待实体退场" or "落实弹回 "..tostring(budget).." MP 后检定士气"}},
        rule_commit=receipt,effects={units={patch},log="骑兵弹回 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentBounceMorale(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.modifiers) then return fail("reviewed bounce morale required") end
    local d,rider,target,err=charge(panel,spec.id);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong bounce player") end
    local id=key(spec.id,"bounce-morale")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,dice=spec.dice,modifiers=copy(spec.modifiers)}
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    local moved=panel.ruleReceipts[key(spec.id,"bounce-move")]
    if not status.ok or status.stage~="bounce_morale" or not moved then return fail("bounce morale not pending") end
    if d.opportunity and (d.result.opportunity_straight==2 or d.result.opportunity_straight==1) then
        local before=moved.expected[d.request.guid]
        local loss=moved.result.path.retreat_loss
        local adjacent=d.result.opportunity_straight==1
        -- 19.18.2：多堆推进一格接敌后弹回，与相邻接触同样在离格时按 10.5 损兵；
        -- 储备入场（straight=2 且不是推进提案）无离格损兵。
        local advanceOneStep=fromAdvanceProposal(d)
        -- 10.5: actual departure from enemy influence costs strength. 17.3.3/4:
        -- the unmodified check is supported only below both half-loss thresholds.
        if #spec.modifiers~=0 or not before or type(loss)~="number" or loss<0
            or ((adjacent or advanceOneStep) and (before.strength~=before.base or rider.strength~=before.strength-loss
                or rider.strength*2<=rider.base or loss*2>=before.strength))
            or (not adjacent and not advanceOneStep and (loss~=0 or rider.strength~=rider.base)) then
            return fail("reserve bounce morale other modifiers pending")
        end
        for _,u in pairs(board(panel) or {}) do
            if u.side==rider.side and ((u.arm or u.kind)=="general" or (u.arm or u.kind)=="leader") then
                return fail("reserve bounce leader morale modifier pending")
            end
        end
    end
    local event=api.morale.newEvent({id=id,cause="cavalry_bounce"})
    local known={}
    for _,reason in ipairs(spec.modifiers) do
        if type(reason)~="table" or not token(reason.source) or known[reason.source] then return fail("bounce morale modifier duplicate or invalid") end
        known[reason.source]=true
        if not api.morale.addReason(event,{unit=d.request.guid,source=reason.source,value=reason.value}).ok then return fail("bounce morale modifier invalid") end
    end
    local checked=api.morale.resolve(event,{dice=spec.dice,stack={{id=d.request.guid,morale=rider.morale,state=rider.state,formation=rider.formation}}})
    if checked.status~="ok" then return fail("bounce morale unresolved",checked) end
    local rule=api.cavalry.bounce({unit=normalized(d.request.guid,rider),morale=checked})
    local budget=bounceBudget(rider.printed_movement)
    if not budget or rule.status~="ok" or rule.mp~=math.floor(rider.printed_movement/3)
        or budget~=moved.result.budget or budget~=moved.result.path.total_cost then return fail("author bounce rule or actual expenditure unresolved",rule) end
    local passed=rule.state=="disorder"
    -- Preserve the author result and actual expenditure, never reroll.
    local result={status="ok",rule=rule,checked=checked,passed=passed,rout_pending=not passed,
        rounded_bounce_mp=budget,author_bounce_mp=rule.mp,budget_basis="13.1.1.1/19.9.3"}
    local patches=passed and {{guid=d.request.guid,state="disorder"}} or {}
    local action=panel.session.newAction({id=id,step="cavalry_bounce_morale",side=rider.side,
        options={{id="apply",label=passed and "弹回检定通过，陷入混乱；不能集结" or "锁定失败检定，等待严重混乱溃退处理"}},
        rule_commit={kind="cavalry_bounce_morale",request=request,result=result,expected={[d.request.guid]=rider,[d.request.target]=target}},
        effects={units=patches,log="骑兵弹回士气 "..spec.id.." "..tostring(spec.dice)}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 19.9.3 and glossary 24.0: failed bounce spends the full PGD
-- allowance (12.12.2) minus the *actual* preceding bounce expenditure.
-- The author module supplies the locked morale result, but its rout_mp
-- adds a third of the printed rate; use the already verified formation
-- allowance instead and expose both quantities; the preceding bounce
-- uses the general MP rounding rule (13.1.1.1), not the author's floor.
function M.presentBounceRout(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.choices) or not list(spec.zones) or spec.harassment_clear~=true then return fail("reviewed bounce rout context required") end
    local d,rider,target,err=charge(panel,spec.id);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong bounce rout player") end
    local id=key(spec.id,"bounce-rout")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices),zones=copy(spec.zones),harassment_clear=true}
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    local moved=panel.ruleReceipts[key(spec.id,"bounce-move")]
    local morale=panel.ruleReceipts[key(spec.id,"bounce-morale")]
    if not status.ok or status.stage~="bounce_rout_pending" or not moved or not morale or morale.result.passed or morale.result.rule.state~="pgd" then
        return fail("confirmed failed bounce morale required")
    end
    local printed=rider.printed_movement
    local spent=moved.result.path.total_cost
    local rounded=bounceBudget(printed)
    if not rounded or spent~=rounded or spent~=moved.result.budget then
        return fail("verified preceding bounce expenditure required")
    end
    local allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
    if allowance.status~="ok" or allowance.allowance<=spent then return fail("bounce rout allowance unresolved",allowance) end
    local budget=allowance.allowance-spent
    local expected=board(panel);local zones=zoneSources(panel,rider,spec.zones)
    if not expected or not zones then return fail("bounce rout occupancy or influence missing") end
    local enemies={}
    for guid,u in pairs(expected) do
        local arm=u.arm or u.kind
        if u.side~=rider.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") then
            if type(u.strength)~="number" then return fail("enemy strength missing") end
            if u.strength>0 then enemies[#enemies+1]={id=guid,hex=u.hex,kind=arm} end
        end
    end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local automaticRetreatZones
    if d.opportunity and (d.result.opportunity_straight==2 or d.result.opportunity_straight==1) then
        local why
        zones,why=reserveRetreatZones(api,panel,expected,enemies,map,spec,false,d.result.opportunity_straight==1 or fromAdvanceProposal(d))
        if not zones then return why end
        automaticRetreatZones=copy(zones)
    end
    local ctx=api.title_movement.retreatContext(api,map,rider,{cover_ok=true});if not ctx.ok then return ctx end
    local mover=copy(rider);mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
    local function distance(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end
    local function isCover(hex)
        local t=map.terrain(hex);local name=type(t)=="table" and t.terrain or t
        name=tostring(name or ""):lower()
        return name=="forest" or name=="marsh" or name=="orchard" or name=="cultivated" or name=="village"
            or name=="church" or name=="town" or name=="building" or name=="woods" or name=="swamp"
    end
    local planned=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=rider.hex,mode="rout",use_all_mp=true,
        remaining_mp=budget,choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},distance=distance,
        stop_at_distance=15,is_cover=isCover})
    if planned.status~="ok" then return fail(planned.reason or "bounce rout unresolved",planned) end
    local eliminated=planned.removed==true or planned.retreat_loss>=rider.strength
    local removal=eliminated and eliminatedRetreatPrefix(planned,rider.strength)
    if eliminated and not removal then return fail("fatal retreat prefix unresolved",planned) end
    local actualPath=removal and removal.path or planned.path
    local finalHex=removal and removal.final_hex or planned.final_hex
    local cover=not eliminated and planned.ended=="cover_reached"
    if not eliminated and not cover and (planned.remaining_mp~=0 or planned.retreated_hexes==0) then
        return fail("bounce rout remaining movement or nearest cover unresolved",planned)
    end
    if cover then
        if not isCover(planned.final_hex) then return fail("cover terrain not verified") end
        for _,enemy in ipairs(enemies) do
            local n=distance(planned.final_hex,enemy.hex);if not n or n<15 then return fail("cover not 15 hexes from every enemy") end
        end
    end
    for index,choice in ipairs(spec.choices) do if planned.path[index+1]~=choice then return fail("bounce rout choice mismatch") end end
    for index=2,#actualPath do
        for guid,u in pairs(expected) do if guid~=d.request.guid and u.hex==actualPath[index] then return fail("bounce rout occupied hex requires stack resolver",actualPath[index]) end end
    end
    local allocated
    if not eliminated then
        allocated=api.casualty.allocate({event=id,cause="involuntary_move",losses=planned.retreat_loss,
            stack={{id=d.request.guid,kind="cavalry",strength=rider.strength,base=rider.base,echelon=rider.echelon,morale=rider.morale}}})
        if allocated.status~="ok" or allocated.applied~=planned.retreat_loss then return fail("bounce rout loss allocation unresolved",allocated) end
    end
    local result={status="ok",budget=budget,printed=printed,bounce_spent=spent,full_allowance=allowance,author_rout_mp=morale.result.rule.rout_mp,
        budget_basis="12.12.2/13.1.1.1/19.9.3/24.0",automatic_retreat_zones=automaticRetreatZones,path=planned,allocation=allocated,cover_reached=cover,
        eliminated_guid=eliminated and d.request.guid or nil,
        retreat_reason=removal and removal.reason or nil,actual_path=copy(actualPath),actual_final_hex=finalHex}
    local patch={guid=d.request.guid,hex=finalHex,strength=eliminated and 0 or rider.strength-planned.retreat_loss,
        state="pgd",formation="pgd",facing={all_around=true},remaining_mp=0}
    if eliminated then patch.charge_active=false;patch.charge_contact=false end
    local moves={};if finalHex~=rider.hex then moves[d.request.guid]={from=rider.hex,to=finalHex} end
    local action=panel.session.newAction({id=id,step="cavalry_bounce_rout",side=rider.side,
        options={{id="apply",label=eliminated and "落实撤退消灭，等待实体退场" or cover and "落实 PGD 寻掩蔽" or "落实失败弹回后的PGD溃退"}},
        rule_commit={kind="cavalry_bounce_rout",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves},
        effects={units={patch},log="骑兵失败弹回后溃退 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentOutcome(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.choices) or not list(spec.zones) or spec.harassment_clear~=true then return fail("reviewed charge retreat context required") end
    local d,rider,target,err=charge(panel,spec.id)
    if not d then return err end
    local melee=panel.ruleReceipts[key(spec.id,"melee")]
    if not melee then return fail("charge melee result required") end
    local code=melee.result.code
    local surrender=code=="AS" or code=="DS"
    local attacker=code:match("^AD%d*$")~=nil or code=="AS" or code=="AR"
    local defender=code:match("^DD%d*$")~=nil or code=="DS" or code=="DR"
    if not attacker and not defender then return fail("charge bounce requires dedicated resolver",code) end
    local guid=attacker and d.request.guid or d.request.target
    local losing=attacker and rider or target
    local rout=code=="AR" or code=="DR" or (not surrender and losing.state=="disorder")
    if panel:resolvePlayerSide(player,{})~=losing.side then return fail("wrong charge retreat player") end
    local id=key(spec.id,"outcome")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices),zones=copy(spec.zones),harassment_clear=true}
    local duplicate=existing(panel,id,request,player,losing.side)
    if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="apply_results" or (losing.state~="good" and losing.state~="disorder") then return fail("ordinary charge outcome not pending") end
    local expected=board(panel)
    if not expected then return fail("charge outcome occupancy missing") end
    local planned,pathPlan,automaticRetreatZones
    if not surrender then
    local zones=zoneSources(panel,losing,spec.zones)
    if not zones then return fail("charge retreat zones missing") end
    local enemies={}
    for other,u in pairs(expected) do
        local arm=u.arm or u.kind
        if u.side~=losing.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") then
            if type(u.strength)~="number" then return fail("enemy strength missing") end
            if u.strength>0 then enemies[#enemies+1]={id=other,hex=u.hex,kind=arm} end
        end
    end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local advanceSide=d.result.opportunity_straight==1 or fromAdvanceProposal(d)
    local reserveDefender=d.opportunity and d.result.opportunity_straight==2 and not fromAdvanceProposal(d) and (code=="DR" or code:match("^DD%d+$") and not rout)
    local advanceDefender=d.opportunity and advanceSide and defender and rout
    local advanceRetreat=d.opportunity and advanceSide and (code=="AR" or code:match("^AD%d+$") and not rout or advanceDefender)
    if d.opportunity and d.result.opportunity_straight==2 and (code=="AR" or code:match("^AD%d+$") and not rout or reserveDefender) or advanceRetreat then
        local why
        zones,why=reserveRetreatZones(api,panel,expected,enemies,map,spec,reserveDefender or advanceDefender,advanceRetreat)
        if not zones then return why end
        automaticRetreatZones=copy(zones)
    end
    local ctx=api.title_movement.retreatContext(api,map,losing,{cover_ok=rout})
    if not ctx.ok then return ctx end
    local spaces=tonumber(code:sub(3)) or 0
    local mover=copy(losing)
    local allowance
    if rout then
        local printed=losing.printed_movement or losing.printed_mp
        if type(printed)~="number" or printed<=0 or (losing.printed_movement and losing.printed_mp and losing.printed_movement~=losing.printed_mp) then
            return fail("verified printed general-side movement required for charge rout")
        end
        allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
        if allowance.status~="ok" then return fail("charge rout allowance unavailable",allowance) end
        mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
    end
    local function distance(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end
    local function isCover(hex)
        local t=map.terrain(hex);local name=type(t)=="table" and t.terrain or t
        name=tostring(name or ""):lower()
        return name=="forest" or name=="marsh" or name=="orchard" or name=="cultivated"
            or name=="village" or name=="church" or name=="town" or name=="building"
            or name=="woods" or name=="swamp"
    end
    local collapse=losing.multi_hex==true or (type(losing.cells)=="table" and #losing.cells>1)
    local startHex=spec.collapse_hex or losing.hex
    if collapse and type(losing.cells)=="table" then
        local member=false
        for _,h in ipairs(losing.cells) do if h==startHex then member=true end end
        if not member and startHex~=losing.hex then return fail("multi_hex retreat collapse hex not in formation",startHex) end
    end
    if (losing.arm or losing.kind)=="artillery"
        and (losing.artillery_state=="unlimbered" or losing.artillery_state=="deployed" or losing.formation=="unlimbered") then
        local reason="deployed_artillery_forced_displacement"
        local patch={guid=guid,strength=0}
        if attacker then patch.charge_active=false;patch.charge_contact=false else patch.charge_targeted=false end
        if collapse then patch.cells={startHex};patch.multi_hex=false end
        local result={status="ok",code=code,retreat_eliminated=true,retreat_reason=reason,retreat_guid=guid,path=nil}
        local receipt={kind="cavalry_charge_outcome",request=request,result=result,expected=expected,
            position_snapshot=copy(panel.adapter.positions)}
        local action=panel.session.newAction({id=id,step="cavalry_charge_outcome",side=losing.side,
            options={{id="apply",label="确认放列炮兵被迫位移消灭并等待实体移除"}},rule_commit=receipt,
            effects={units={patch},log="骑兵近战结果 "..spec.id.." "..code.."："..reason}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(result),panel=shown}
    end
    planned=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=startHex,mode=rout and "rout" or "flinch",
        steps=not rout and spaces or nil,use_all_mp=rout,remaining_mp=allowance and allowance.allowance,
        choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},distance=distance,
        stop_at_distance=rout and 15 or nil,is_cover=rout and isCover or nil,cover_hex=rout and spec.cover_hex or nil})
    if planned.status~="ok" then return fail(planned.reason or "charge retreat unresolved",planned) end
    if not rout and not planned.removed and planned.retreated_hexes~=spaces and planned.retreat_loss<losing.strength then return fail("charge retreat incomplete",planned) end
    if planned.removed or planned.retreat_loss>=losing.strength then
        local reason=planned.removed and (planned.ended=="off_map" and "off_map_elimination" or "no_legal_retreat_elimination")
            or "retreat_loss_elimination"
        local patch={guid=guid,strength=0}
        if attacker then patch.charge_active=false;patch.charge_contact=false else patch.charge_targeted=false end
        if collapse then patch.cells={startHex};patch.multi_hex=false end
        local moves={}
        local removal=eliminatedRetreatPrefix(planned,losing.strength)
        if not removal then return fail("fatal retreat prefix unresolved",planned) end
        for index=2,#removal.path do
            for other,u in pairs(expected) do if other~=guid and u.hex==removal.path[index] then return fail("charge eliminated retreat occupied hex requires stack resolver",removal.path[index]) end end
        end
        if removal.final_hex~=losing.hex then patch.hex=removal.final_hex;moves[guid]={from=losing.hex,to=removal.final_hex} end
        if removal.reason=="retreat_loss_elimination" then reason=removal.reason end
        local result={status="ok",code=code,retreat_eliminated=true,retreat_reason=reason,retreat_guid=guid,path=planned,
            actual_path=removal.path,actual_final_hex=removal.final_hex}
        local receipt={kind="cavalry_charge_outcome",request=request,result=result,expected=expected,
            position_snapshot=copy(panel.adapter.positions),position_moves=moves}
        local action=panel.session.newAction({id=id,step="cavalry_charge_outcome",side=losing.side,
            options={{id="apply",label="确认骑兵近战撤退消灭并等待实体移除"}},rule_commit=receipt,
            effects={units={patch},log="骑兵近战结果 "..spec.id.." "..code.."："..reason}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(result),panel=shown}
    end
    local reached15=planned.ended=="distance_15" or planned.ended=="cover_reached"
    if rout then
        if planned.retreated_hexes==0 and not reached15 then return fail("charge rout incomplete movement budget",planned) end
        if planned.remaining_mp~=0 and not reached15 then return fail("charge rout incomplete movement budget",planned) end
        if not reached15 then
            for _,hex in ipairs(planned.path) do
                local nearest
                for _,enemy in ipairs(enemies) do
                    local n=distance(hex,enemy.hex)
                    if not n then return fail("charge rout enemy distance missing") end
                    nearest=not nearest and n or math.min(nearest,n)
                end
                if not nearest or nearest>=15 then return fail("charge rout seeking cover unresolved",hex) end
            end
        end
        planned.allowance=allowance
        if reached15 then planned.cover_reached=planned.ended=="cover_reached" end
    end
    for i,choice in ipairs(spec.choices or {}) do
        if planned.path[i+1]==nil then
            if not (rout and reached15) then return fail("retreat choice does not match verified path",planned) end
        elseif planned.path[i+1]~=choice then return fail("retreat choice does not match verified path",planned) end
    end
    for i=2,#planned.path do
        for other,u in pairs(expected) do if other~=guid and u.hex==planned.path[i] then return fail("charge retreat occupied hex requires stack resolver",planned.path[i]) end end
    end
    pathPlan={status="ok",verified=planned,path=copy(planned.path),left=copy(planned.departed),through_friendly={},
        zones=zones,from=losing.hex,to=planned.final_hex,mover=normalized(guid,mover),collapse=collapse}
    elseif #spec.choices~=0 or #spec.zones~=0 then return fail("surrender does not require retreat path") end
    local function printed(g,st)
        local u=normalized(g,st);u.melee=st.printed_melee;u.fire=st.printed_fire;return u
    end
    local group={id="ordinary-charge",attacker={printed(d.request.guid,rider)},defender={printed(d.request.target,target)}}
    local function unsupported()return {status="missing",reason="other charge result requires dedicated resolver"}end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,
        plan_retreat=function(_,_,opts)if not pathPlan or opts.mode~=(rout and "rout" or "flinch") then return unsupported() end return copy(pathPlan)end,
        apply_retreat=function(_,stack,plan)
            stack[1].hex=plan.to
            if rout then stack[1].state="pgd";stack[1].formation="pgd";stack[1].facing={all_around=true} end
            return {status="ok",moved_to=plan.to}
        end,
        remove_stack=function(_,stack,reason)
            if not surrender or reason~="surrender" or #stack~=1 or stack[1].id~=guid then return unsupported() end
            stack[1].strength=0
            return {status="ok",surrendered=true,unit=guid,physical_removal_pending=true}
        end,destroy_artillery=unsupported,plan_advance=unsupported,apply_move=unsupported,
        resolve_opportunity=unsupported,commander_injury=function()return {status="ok",not_applicable=true}end})
    local applied=resolver.applyMeleeResults({id=spec.id,state={}},{{code=code,group=group,detail=melee.result.rolled}})
    if applied.status~="ok" then return fail("charge outcome rule unresolved",applied) end
    local after=attacker and group.attacker[1] or group.defender[1]
    local moves,patch={}, {guid=guid,strength=after.strength}
    if surrender then
        if after.strength~=0 then return fail("charge surrender failed to clear strength") end
        if attacker then patch.charge_active=false;patch.charge_contact=false else patch.charge_targeted=false
            if d.opportunity then patch.in_assault=false;patch.remaining_mp=0 end
        end
    else
        if after.strength~=losing.strength-planned.retreat_loss or after.hex~=planned.final_hex then return fail("charge retreat damage or position mismatch") end
        patch.state=after.state;patch.hex=after.hex
        if pathPlan.collapse then patch.cells={after.hex};patch.multi_hex=false end
        if rout then patch.formation=after.formation;patch.facing=after.facing;patch.remaining_mp=0 end
        if after.hex~=losing.hex then moves[guid]={from=losing.hex,to=after.hex} end
    end
    local result={status="ok",code=code,applied=applied,path=planned,surrender_guid=surrender and guid or nil,rout_guid=rout and guid or nil,automatic_retreat_zones=automaticRetreatZones}
    local receipt={kind="cavalry_charge_outcome",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="cavalry_charge_outcome",side=losing.side,
        options={{id="apply",label=surrender and "落实投降，等待实体移除" or (rout and "落实骑兵近战溃退至 " or "落实骑兵近战畏缩至 ")..after.hex}},rule_commit=receipt,
        effects={units={patch},log="骑兵近战结果 "..spec.id.." "..code}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 19.10-12: ordinary post-melee advance, recall/pursuit and voluntary regroup.
-- Every move is validated from an actual stored position and confirmed by the
-- owner side. Unknown terrain, contact/stacking and opportunity reactions
-- remain pending, never silently waived.
local function postContext(api,panel,rider,spec)
    if not list(spec.zones) or spec.charge_zone_clear~=true then return nil,fail("reviewed opportunity context required") end
    local expected=board(panel)
    local zones=zoneSources(panel,rider,spec.zones)
    if not expected or not zones then return nil,fail("charge board or zone snapshot missing") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if not map then return nil,fail("charge map missing") end
    local outcome=spec.id and panel.ruleReceipts[key(spec.id,"outcome")]
    local d=spec.id and charge(panel,spec.id)
    local auto=d and d.opportunity and (d.result.opportunity_straight==2 or d.result.opportunity_straight==1) and outcome
        and not outcome.result.retreat_eliminated and
        ((outcome.result.code:match("^DD%d+$") and not outcome.result.rout_guid)
         or ((outcome.result.code=="DR" or outcome.result.code:match("^DD%d+$")) and outcome.result.rout_guid==d.request.target))
    if auto then
        local enemies={}
        for uid,u in pairs(expected) do
            local arm=u.arm or u.kind
            if u.side~=rider.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") then
                if type(u.strength)~="number" then return nil,fail("reserve pursuit enemy strength missing",uid) end
                if u.strength>0 then
                    if outcome.result.rout_guid==d.request.target and uid==d.request.target then
                        -- 10.1: only the actual defeated PGD target has no influence.
                        -- Any other unhandled enemy still blocks this narrow resolver.
                        if arm~="infantry" or u.state~="pgd" or u.formation~="pgd" or u.multi_hex
                            or type(u.facing)~="table" or u.facing.all_around~=true or u.remaining_mp~=0
                            or u.hex~=outcome.result.path.final_hex then return nil,fail("reserve DR actual PGD target changed",uid) end
                    else enemies[#enemies+1]={id=uid,hex=u.hex,kind=arm} end
                end
            end
        end
        local why
        zones,why=reserveRetreatZones(api,panel,expected,enemies,map,spec,false,true)
        if not zones then return nil,why end
    end
    return {expected=expected,zones=zones,map=map,automatic_post_zones=auto and copy(zones) or nil}
end
local function postStep(api,panel,rider,guid,ctx,from,to,voluntary,opt)
    if not panel.adapter.coords.adjacent(from,to,panel.adapter.grid) then return nil,fail("charge post-move must be adjacent") end
    for other,u in pairs(ctx.expected) do
        if other~=guid and u.hex==to and not (opt and opt.terminal_target==other and u.side~=rider.side) then
            return nil,fail("charge post-move occupied hex requires dedicated resolver",to)
        end
    end
    local cost=api.title_movement.chargeStep(api,ctx.map,rider,from,to)
    if not cost.ok then return nil,cost end
    local edge
    for _,side in ipairs({"E","SE","SW","W","NW","NE"}) do
        if panel.adapter.coords.neighbor(from,side,panel.adapter.grid)==to then edge=side end
    end
    if not edge or api.move.edgeRelation(rider.facing,edge)~="front" then
        return nil,fail("charge post-move turning requires dedicated resolver")
    end
    local check=api.opportunity.check({action="leave",from=from,to=to,zones=ctx.zones,
        mover={id=guid,side=rider.side,kind="cavalry",state=rider.state,formation=rider.formation}})
    if check.status~="ok" then return nil,fail("charge post-move opportunity resolution pending",check) end
    if check.opportunity_fire or check.opportunity_reactions then
        if not opt or type(opt.resolve)~="function" then
            return nil,fail("charge post-move opportunity resolution pending",check)
        end
        local stopped=opt.resolve(check,from,to)
        if stopped~=nil then return nil,stopped end
    end
    if voluntary then
        for _,zone in ipairs(ctx.zones) do if zone.hex==from or zone.hex==to then
            return nil,fail("regroup in enemy influence zone requires dedicated resolver")
        end end
    end
    return {cost=cost.cost,check=check,from=from,to=to}
end
local function opportunityResolver(api,panel,spec,rider,guid,ctx,request,proposalId,kind,state)
    local function resolve(checked,from,to)
        if checked.opportunity_reactions then
            -- 19.17／19.18／19.19：每个反应方各出一份决定收据 <proposal>-<side>-decided。
            local pids,seen={},{}
            for _,source in ipairs(checked.reaction_sources or {}) do
                if not token(source.side) or source.side==rider.side then
                    return fail("charge reaction source side invalid",source)
                end
                if not seen[source.side] then
                    seen[source.side]=true
                    pids[#pids+1]=proposalId.."-"..source.side
                end
            end
            if #pids==0 then return fail("charge opportunity sources missing") end
            local record=panel.ruleReceipts[proposalId]
            if record then
                if record.kind~=kind or record.guid~=guid or not record.result
                    or record.result.from~=from or record.result.to~=to then
                    return fail("charge opportunity proposal conflict")
                end
                local step={actionId=proposalId,step=1,guid=guid,from=from,to=to,side=rider.side}
                local res=api.reactionFlow.receipt(panel,step,{opportunity=record.result.opportunity,
                    morale_checks={},special={proposal_id=proposalId,record=record}})
                if not res.ok then return fail("charge post-move reaction resolution pending",res) end
                if res.resolution and res.resolution.allow_move==false then
                    state.canceled={proposal_id=proposalId,res=res}
                    return fail("charge post-move cancelled by reaction charge",res)
                end
                for _,rid in ipairs(res.ids or {}) do state.consumed[#state.consumed+1]=rid end
                if api.reactionFlow.consume then api.reactionFlow.consume(panel,res.ids or {}) end
                return nil
            end
            if spec.propose_opportunity~=true then return fail("charge post-move reaction proposal pending") end
            if type(ctx.expected)~="table" then return fail("complete charge board snapshot required") end
            local opportunity=copy(checked)
            opportunity.reaction_proposals=pids
            local pending={status="pending",from=from,to=to,opportunity=opportunity,reaction=true,
                mover_side=rider.side,mover_guid=guid,formation=rider.formation,
                mover_state=rider.state or state.state,reaction_proposals=pids}
            local action=panel.session.newAction({id=proposalId,step=kind,side=rider.side,
                options={{id="reaction_charge",label="反应冲锋（19.17）"},
                    {id="opportunity_charge",label="机会冲锋（19.18）"},
                    {id="reaction_move",label="反应移动（19.19）"},
                    {id="decline",label="放弃反应"}},
                rule_commit={kind=kind,guid=guid,side=rider.side,request=copy(request),result=pending,
                    expected=copy(ctx.expected),position_snapshot=copy(panel.adapter.positions)},
                effects={log="拟骑兵移动 "..guid.." → "..to.."，等待敌方反应决定"}})
            local shown=panel:present(action);if not shown.ok then return shown end
            state.created={ok=true,action_id=proposalId,result=pending,panel=shown}
            return fail("charge reaction proposal created")
        end
        if not checked.opportunity_fire then return nil end
        local record=panel.ruleReceipts[proposalId]
        if record then
            if record.kind~=kind or record.guid~=guid
                or not record.result or record.result.from~=from or record.result.to~=to then
                return fail("charge opportunity proposal conflict")
            end
            local step={actionId=proposalId,step=1,guid=guid,from=from,to=to,side=rider.side}
            local res=api.reactionFlow.receipt(panel,step,{opportunity=record.result.opportunity,morale_checks={},
                special={proposal_id=proposalId,record=record}})
            if not res.ok then return fail("charge post-move opportunity resolution pending",res) end
            if res.resolution and res.resolution.allow_move==false then
                state.canceled={proposal_id=proposalId,res=res}
                return fail("charge post-move cancelled by opportunity fire",res)
            end
            for _,rid in ipairs(res.ids or {}) do state.consumed[#state.consumed+1]=rid end
            if api.reactionFlow.consume then api.reactionFlow.consume(panel,res.ids or {}) end
            return nil
        end
        if spec.propose_opportunity~=true then return fail("charge post-move opportunity resolution pending") end
        if type(ctx.expected)~="table" then return fail("complete charge board snapshot required") end
        local side
        for _,sources in ipairs({checked.fire_sources or {},checked.reaction_sources or {}}) do
            for _,source in ipairs(sources) do
                if not token(source.side) or source.side==rider.side or (side and source.side~=side) then
                    return fail("multi-side charge opportunity requires resolver")
                end
                side=source.side
            end
        end
        if not side then return fail("charge opportunity sources missing") end
        local pending={status="pending",from=from,to=to,opportunity=checked,reaction_side=side,mover_side=rider.side,
            mover_guid=guid,formation=rider.formation,mover_state=rider.state or state.state}
        local action=panel.session.newAction({id=proposalId,step=kind,side=rider.side,
            options={{id="apply",label="确认拟移动至 "..to.."，等待敌方机会反应"}},
            rule_commit={kind=kind,guid=guid,side=rider.side,request=copy(request),result=pending,
                expected=copy(ctx.expected),position_snapshot=copy(panel.adapter.positions)},
            effects={log="拟骑兵移动 "..guid.." → "..to.."，等待敌方反应"}})
        local shown=panel:present(action);if not shown.ok then return shown end
        state.created={ok=true,action_id=proposalId,result=pending,panel=shown}
        return fail("charge opportunity proposal created")
    end
    return resolve
end
function M.presentAdvance(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed charge advance required")
    end
    local d,rider,target,err=charge(panel,spec.id);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge player") end
    local id=key(spec.id,"advance")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,zones=copy(spec.zones),charge_zone_clear=spec.charge_zone_clear}
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    local outcome=panel.ruleReceipts[key(spec.id,"outcome")]
    local surrendered=outcome and (outcome.result.code=="DS" or (outcome.result.retreat_eliminated and outcome.result.retreat_guid==d.request.target)) and target.removed==true
    if not status.ok or status.stage~="advance" or not outcome or (not surrendered and ((not outcome.result.code:match("^DD[1-9]%d*$") and outcome.result.code~="DR")
        or not outcome.result.path or outcome.result.path.path[1]~=d.result.target_hex or target.hex==d.result.target_hex)) then
        return fail("ordinary defender flinch or confirmed surrender advance not pending")
    end
    local ctx,problem=postContext(api,panel,rider,spec);if not ctx then return problem end
    local rules=api.cavalry.advance({unit=normalized(d.request.guid,rider),empty_hexes={{hex=d.result.target_hex}}})
    if rules.status~="ok" or not rules.must_advance or rules.hexes~=1 then return fail("charge advance rule unresolved",rules) end
    local mover=copy(rider);mover.state=rules.state_after
    local opportunity={consumed={},state=rules.state_after}
    local resolve=opportunityResolver(api,panel,spec,mover,d.request.guid,ctx,request,key(spec.id,"advance-proposal"),
        "cavalry_advance_proposal",opportunity)
    local step,why=postStep(api,panel,mover,d.request.guid,ctx,rider.hex,d.result.target_hex,false,{resolve=resolve})
    if opportunity.created then return opportunity.created end
    if opportunity.canceled then
        for _,rid in ipairs(opportunity.consumed) do api.reactionFlow.consume(panel,{rid}) end
        api.reactionFlow.consume(panel,opportunity.canceled.res.ids or {})
        return fail("cavalry_advance_cancelled_target_eliminated",opportunity.canceled.res)
    end
    if not step then return why end
    ctx.expected=board(panel);if not ctx.expected then return fail("complete charge board snapshot required") end
    local result={status="ok",rules=rules,step=step,automatic_post_zones=ctx.automatic_post_zones}
    local receipt={kind="cavalry_charge_advance",request=request,result=result,expected=ctx.expected,
        position_snapshot=copy(panel.adapter.positions),position_moves={[d.request.guid]={from=rider.hex,to=step.to}}}
    if #opportunity.consumed>0 then receipt.consumed_receipts=copy(opportunity.consumed) end
    local action=panel.session.newAction({id=id,step="cavalry_charge_advance",side=rider.side,
        options={{id="apply",label="占领原目标格并陷入混乱"}},rule_commit=receipt,
        effects={units={{guid=d.request.guid,hex=step.to,state=rules.state_after}},log="骑兵近战后推进 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- Persist the decision and any recall die before attempting pursuit.
function M.presentRecall(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or type(spec.attempt_recall)~="boolean" then return fail("reviewed charge recall decision required") end
    local d,rider,target,err=charge(panel,spec.id);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge player") end
    local id=key(spec.id,"recall")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,zones=copy(spec.zones),charge_zone_clear=spec.charge_zone_clear,
        attempt_recall=spec.attempt_recall,recall_die=spec.recall_die,nationality=spec.nationality,recall_group=spec.recall_group,guard=spec.guard}
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="recall" then return fail("charge recall not pending") end
    local ctx,problem=postContext(api,panel,rider,spec);if not ctx then return problem end
    local blocked=false
    for _,zone in ipairs(ctx.zones) do if zone.hex==rider.hex and zone.arm=="cavalry" then blocked=true end end
    local recalled
    if spec.attempt_recall then
        if blocked then return fail("pursuit already blocked by cavalry zone") end
        local table=api.title_movement.recallTable(api,rider,spec)
        if not table then return fail("reviewed proofread recall identity or table missing") end
        recalled=api.cavalry.recall({unit=normalized(d.request.guid,rider),reason="pursuit_option",pursuit=true,
            dice=spec.recall_die,table=table})
        if recalled.status~="ok" then return fail("recall rule unresolved",recalled) end
    elseif spec.recall_die~=nil then return fail("unexpected recall dice") end
    local result={status="ok",recalled=recalled and recalled.success or false,recall=recalled,blocked=blocked,automatic_post_zones=ctx.automatic_post_zones}
    local receipt={kind="cavalry_charge_recall",request=request,result=result,expected=ctx.expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="cavalry_charge_recall",side=rider.side,
        options={{id="apply",label="锁定召回决定及骰点"}},rule_commit=receipt,
        effects={log="骑兵召回 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentPursuit(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed charge pursuit context required")
    end
    local d,rider,target,err=charge(panel,spec.id);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge player") end
    local id=key(spec.id,"pursuit")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,zones=copy(spec.zones),charge_zone_clear=spec.charge_zone_clear}
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    local outcome=panel.ruleReceipts[key(spec.id,"outcome")]
    local recall=panel.ruleReceipts[key(spec.id,"recall")]
    if not status.ok or status.stage~="pursuit" or not outcome or not recall or recall.result.recalled
        or rider.hex~=d.result.target_hex then return fail("charge pursuit not pending") end
    if not equal(spec.zones,recall.request.zones) then return fail("pursuit zone snapshot changed") end
    local ctx,problem=postContext(api,panel,rider,spec);if not ctx then return problem end
    local function cavalryZone(hex)
        for _,zone in ipairs(ctx.zones) do if zone.hex==hex and zone.arm=="cavalry" then return true end end
        return false
    end
    local path=outcome.result.path.path
    local retreatKind=outcome.result.rout_guid==d.request.target and "pgd" or "dd"
    if path[1]~=rider.hex or path[#path]~=target.hex then return fail("pursuit retreat path changed") end
    local rule,steps=nil,{}
    local contactElimination=false
    local contactBlocked=false
    local opportunity={consumed={},state=rider.state}
    local current=rider.hex
    if cavalryZone(current) then
        rule=api.cavalry.pursuit({unit=normalized(d.request.guid,rider),retreat_kind=retreatKind,dd_hexes=#path-1,blocked_by_zoc=true})
        if rule.status~="none" then return fail("pursuit block unresolved",rule) end
    else
        local max=math.min(3,#path-1)
        local riderUnit=normalized(d.request.guid,rider)
        for index=1,max do
            local to=path[index+1]
            local terminalTarget
            if to==target.hex then
                local projected=api.cavalry.pursuit({unit=riderUnit,retreat_kind=retreatKind,dd_hexes=#path-1,
                    max_hexes=#steps+1,target_strength=target.strength})
                if projected.status~="ok" or projected.hexes~=#steps+1 then return fail("terminal pursuit projection unresolved",projected) end
                if projected.losses<target.strength then
                    -- 13.1.4 forbids entering a living enemy combat unit;
                    -- 19.11.3 requires pursuit only to the permitted limit.
                    -- Do not take a fictional last step or charge its loss.
                    contactBlocked=true
                    if not rule then
                        rule={status="none",hexes=0,losses=0,reason_code="occupied_live_enemy",rule="13.1.4/19.11.3"}
                    end
                    break
                end
                terminalTarget=d.request.target
            end
            ctx.expected=board(panel);if not ctx.expected then return fail("complete charge board snapshot required") end
            local proposalId=key(spec.id,"pursuit-proposal-"..tostring(index))
            local resolve=opportunityResolver(api,panel,spec,rider,d.request.guid,ctx,request,proposalId,
                "cavalry_pursuit_proposal",opportunity)
            local step,why=postStep(api,panel,rider,d.request.guid,ctx,current,to,false,{resolve=resolve,terminal_target=terminalTarget})
            if opportunity.created then return opportunity.created end
            if opportunity.canceled then
                for _,rid in ipairs(opportunity.consumed) do api.reactionFlow.consume(panel,{rid}) end
                api.reactionFlow.consume(panel,opportunity.canceled.res.ids or {})
                return fail("cavalry_pursuit_cancelled_target_eliminated",opportunity.canceled.res)
            end
            if not step then return why end
            steps[#steps+1]=step;current=to
            -- 19.11.1: stop on the first actual pursuit hex that exhausts
            -- the target's strength, not at the originally planned maximum.
            -- Reuse the author rule's cumulative light bonus (only once).
            rule=api.cavalry.pursuit({unit=riderUnit,retreat_kind=retreatKind,dd_hexes=#path-1,max_hexes=#steps,target_strength=target.strength})
            if rule.status~="ok" or rule.hexes~=#steps then return fail("pursuit rule unresolved",rule) end
            if terminalTarget then
                if rule.losses<target.strength then return fail("terminal target no longer eliminated") end
                contactElimination=true
            end
            if rule.losses>=target.strength or cavalryZone(current) then break end
        end
        if (#steps==0 and not contactBlocked) or not rule then return fail("pursuit path unresolved") end
    end
    local losses=rule and rule.losses or 0
    local targetAfter=target.strength
    if losses>0 then
        local allocated=api.casualty.allocate({event=id,cause="involuntary_move",losses=losses,
            stack={{id=d.request.target,kind=target.arm or target.kind,strength=target.strength,base=target.base,echelon=target.echelon,morale=target.morale}}})
        if allocated.status~="ok" or allocated.applied~=losses then return fail("pursuit casualty allocation unresolved",allocated) end
        targetAfter=target.strength-losses
    end
    local moves={};if current~=rider.hex then moves[d.request.guid]={from=rider.hex,to=current} end
    ctx.expected=board(panel);if not ctx.expected then return fail("complete charge board snapshot required") end
    local eliminated=targetAfter==0
    local targetPatch={guid=d.request.target,strength=targetAfter}
    if eliminated then
        targetPatch.charge_targeted=false
        -- An actual zero-strength opportunity target can be a currently
        -- assaulting counter. Retire its active assault flag with the loss.
        if target.in_assault==true then targetPatch.in_assault=false end
    end
    local result={status="ok",rules=rule,steps=steps,losses=losses,hex=current,eliminated_guid=eliminated and d.request.target or nil,contact_elimination=contactElimination,contact_blocked=contactBlocked,automatic_post_zones=ctx.automatic_post_zones,
        stop_reason=contactBlocked and "13.1.4 occupied live enemy; 19.11.3 permitted pursuit limit" or nil}
    local receipt={kind="cavalry_charge_pursuit",request=request,result=result,expected=ctx.expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    if #opportunity.consumed>0 then receipt.consumed_receipts=copy(opportunity.consumed) end
    local patches={{guid=d.request.guid,hex=current},targetPatch}
    if contactElimination then patches={targetPatch,patches[1]} end -- atomic writeback: zero the opponent before entering
    local action=panel.session.newAction({id=id,step="cavalry_charge_pursuit",side=rider.side,
        options={{id="apply",label=eliminated and "落实追击全灭，等待实体移除" or contactBlocked and "按合法上限停止追击" or "落实追击"}},rule_commit=receipt,
        effects={units=patches,log="骑兵追击结算 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentRegroup(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.path) then return fail("reviewed charge regroup decision required") end
    local d,rider,target,err=charge(panel,spec.id);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge player") end
    local id=key(spec.id,"regroup")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,zones=copy(spec.zones),charge_zone_clear=spec.charge_zone_clear,path=copy(spec.path)}
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="regroup" then return fail("charge regroup not pending") end
    local ctx,problem=postContext(api,panel,rider,spec);if not ctx then return problem end
    local current,spent,steps=rider.hex,0,{}
    local seen={[current]=true}
    for _,to in ipairs(spec.path) do
        if seen[to] then return fail("regroup may not revisit a hex") end
        local step,why=postStep(api,panel,rider,d.request.guid,ctx,current,to,true)
        if not step then return why end
        spent=spent+step.cost;current=to;seen[to]=true;steps[#steps+1]=step
    end
    local rule=api.cavalry.regroup({unit=normalized(d.request.guid,rider),mp_spent=spent})
    if rule.status~="ok" or not rule.allowed then return fail("regroup rule unresolved",rule) end
    local moves={};if current~=rider.hex then moves[d.request.guid]={from=rider.hex,to=current} end
    local result={status="ok",rules=rule,steps=steps,hex=current,declined=#steps==0,automatic_post_zones=ctx.automatic_post_zones}
    local receipt={kind="cavalry_charge_regroup",request=request,result=result,expected=ctx.expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="cavalry_charge_regroup",side=rider.side,
        options={{id="apply",label=#steps==0 and "放弃重新集结" or "落实重新集结"}},rule_commit=receipt,
        effects={units={{guid=d.request.guid,hex=current}},log="骑兵重新集结 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentFinish(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.marker_flipped)~="boolean" or not token(spec.evidence) then
        return fail("verified charge completion evidence required")
    end
    local finish=panel.ruleReceipts[key(spec.id,"finish")]
    if finish then
        if panel:resolvePlayerSide(player,{})~=finish.request.side then return fail("wrong charge player") end
        return existing(panel,key(spec.id,"finish"),{id=spec.id,side=finish.request.side,marker_flipped=spec.marker_flipped,evidence=spec.evidence},player,finish.request.side)
    end
    local d,rider,target,err=charge(panel,spec.id)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong charge player") end
    local id=key(spec.id,"finish")
    local outcome=panel.ruleReceipts[key(spec.id,"outcome")]
    local bouncedRout=panel.ruleReceipts[key(spec.id,"bounce-rout")]
    local bouncedMove=panel.ruleReceipts[key(spec.id,"bounce-move")]
    local attackerSurrender=outcome and (outcome.result.code=="AS" or outcome.result.retreat_eliminated and outcome.result.retreat_guid==d.request.guid)
        or bouncedRout and bouncedRout.result.eliminated_guid==d.request.guid or bouncedMove and bouncedMove.result.eliminated_guid==d.request.guid
    local pursuit=panel.ruleReceipts[key(spec.id,"pursuit")]
    local defenderSurrender=(outcome and (outcome.result.code=="DS" or outcome.result.retreat_eliminated and outcome.result.retreat_guid==d.request.target)) or (pursuit and pursuit.result.eliminated_guid==d.request.target)
    if (attackerSurrender and spec.marker_flipped) or (not attackerSurrender and not spec.marker_flipped) then
        return fail("actual marker required for surviving rider; no marker for removed rider")
    end
    local request={id=spec.id,side=rider.side,marker_flipped=spec.marker_flipped,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,rider.side)
    if duplicate then return duplicate end
    local status=M.chargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="finish" then return fail("charge retreats/pursuit/regroup not completed",status) end
    -- 19.15.2: maintaining readiness suppresses the one level due to melee,
    -- but the ordinary charge still causes the other level.
    local result,patches,expected
    if attackerSurrender then
        result={status="ok",updates={},attacker_removed=true}
        patches={{guid=d.request.target,charge_targeted=false}}
        expected={[d.request.target]=target}
    elseif d.opportunity then
        if rider.readiness~=d.postExpected[d.request.guid].readiness or not rider.charge_flipped then return fail("opportunity readiness receipt changed") end
        result={status="ok",updates={},readiness_already_recorded=true,opportunity_source=d.source_id}
        patches={{guid=d.request.guid,charge_active=false,charge_contact=false}}
        expected={[d.request.guid]=rider}
        if not defenderSurrender then patches[#patches+1]={guid=d.request.target,charge_targeted=false};expected[d.request.target]=target end
    else
        local chargedUnit=normalized(d.request.guid,rider)
        local bouncedRout=panel.ruleReceipts[key(spec.id,"bounce-rout")]
        if (outcome and outcome.result.rout_guid==d.request.guid) or bouncedRout then
            -- The author's readiness calculation describes the charge just completed,
            -- not the now-PGD counter's ability to initiate a new charge.
            local original=d.postExpected[d.request.guid]
            if not original or original.formation~="line" or chargedUnit.formation~="pgd" then return fail("charge formation receipt missing") end
            chargedUnit.formation=original.formation
        end
        result=api.cavalry.completeCharges({phase=d.request.turn_id,units={{unit=chargedUnit,
            melee=not d.request.keep_readiness,charge_kind={cavalry=true}}}})
        if result.status~="ok" or #result.updates~=1 then return fail("charge readiness unresolved",result) end
        if (outcome and outcome.result.rout_guid==d.request.guid) or bouncedRout then result.formation_basis="confirmed_original_charge" end
        patches={{guid=d.request.guid,readiness=result.updates[1].to,charge_flipped=true,charge_active=false,charge_contact=false}}
        expected={[d.request.guid]=rider}
        if not defenderSurrender then patches[#patches+1]={guid=d.request.target,charge_targeted=false};expected[d.request.target]=target end
    end
    local receipt={kind="cavalry_charge_finish",request=request,result=result,expected=expected}
    local action=panel.session.newAction({id=id,step="cavalry_charge_finish",side=rider.side,
        options={{id="apply",label=attackerSurrender and "确认败方骑兵退场，清理冲锋目标标记" or "完成冲锋及备战度标记"}},
        rule_commit=receipt,effects={units=patches,log="骑兵冲锋实际完成 "..spec.id}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 19.17／19.18／19.19：反应方对「拟移动」提案作出的四种决定之一。
-- 反应冲锋与机会冲锋必须先过士气检定（19.17.2／19.18.3）：未通过只是原地不动，不会混乱。
local REACTION_DECISIONS={decline=true,reaction_charge=true,opportunity_charge=true,reaction_move=true}
local NEXT_READINESS={ready="fatigued",fatigued="exhausted"}

local function reactionLedger(panel,proposalId)
    local attempts,taken={},false
    for _,rec in pairs(panel.ruleReceipts or {}) do
        if rec.kind=="cavalry_reaction_decision" and type(rec.proposal_id)=="string"
            and rec.proposal_id:sub(1,#proposalId+1)==proposalId.."-" and type(rec.guid)=="string" then
            attempts[rec.proposal_id.."|"..rec.guid]=true
            if rec.decision=="reaction_charge" or rec.decision=="opportunity_charge" then taken=true end
        end
    end
    return attempts,taken
end

local function movedBoard(expected,moves)
    local out={}
    for guid,state in pairs(expected) do
        local item=copy(state)
        if moves[guid] then item.hex=moves[guid].to end
        out[guid]=item
    end
    return out
end

function M.presentReactionDecision(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.proposal) or not token(spec.guid)
        or not token(spec.decision) or not REACTION_DECISIONS[spec.decision]
        or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed cavalry reaction decision required")
    end
    local proposal=panel.ruleReceipts[spec.proposal]
    if not proposal or type(proposal.result)~="table" or type(proposal.result.opportunity)~="table"
        or proposal.result.opportunity.opportunity_reactions~=true then return fail("cavalry reaction proposal required") end
    local opportunity=proposal.result.opportunity
    if proposal.result.active_rider and proposal.result.active_rider~=spec.guid then
        return fail("wrong rider for this opportunity window")
    end
    local rider=panel:unitState(spec.guid)
    if not rider or (rider.arm or rider.kind)~="cavalry" then return fail("reaction rider must be cavalry") end
    if panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong reaction player") end
    local pid=spec.proposal.."-"..rider.side
    local listed=false
    for _,candidate in ipairs(opportunity.reaction_proposals or {}) do if candidate==pid then listed=true end end
    if not listed then return fail("reaction proposal for this side missing") end
    local decisionId=pid.."-decided"
    local request={proposal=pid,guid=spec.guid,decision=spec.decision,dice=spec.dice,context_reviewed=true,evidence=spec.evidence}
    local reserve=proposal.kind=="assault_reserve_reaction_proposal"
    local advanceStep=proposal.kind=="assault_advance_proposal" and proposal.result.rider_to~=nil
    if reserve or advanceStep then
        if reserve and panel.ruleReceipts[proposal.result.commit_id] then return fail("reserve opportunity already completed") end
        if spec.guid~=proposal.result.rider_guid or (spec.decision~="decline" and spec.decision~="opportunity_charge") then
            return fail("actual one-step reaction rider or decision invalid")
        end
        request.depth=spec.depth;request.trigger_kind=spec.trigger_kind;request.voluntary=spec.voluntary
        request.modifiers=copy(spec.modifiers);request.move=copy(spec.move);request.positions=copy(spec.positions)
    end
    local current=panel.current and panel.current.action
    local prior=panel.ruleReceipts[decisionId] or (current and current.id==decisionId and current.rule_commit)
    if prior and type(prior.request)=="table" and not equal(prior.request,request) then
        -- 同一提案同一反应方只能有一次决定，改主意不得覆盖既有决定。
        return fail("reaction already decided")
    end
    local duplicate=existing(panel,decisionId,request,player,rider.side)
    if duplicate then return duplicate end
    if panel.ruleReceipts[decisionId] then return fail("reaction already decided") end
    local moverGuid=proposal.result.mover_guid
    local mover=moverGuid and panel:unitState(moverGuid)
    if not mover or not token(proposal.result.mover_side) or mover.side~=proposal.result.mover_side
        or mover.hex~=proposal.result.from then return fail("reaction mover changed") end
    local expected=board(panel)
    if not expected or not expected[spec.guid] or expected[spec.guid].hex~=rider.hex then
        return fail("complete reaction occupancy required")
    end
    if reserve or advanceStep then
        if not equal(proposal.expected,expected) or not equal(proposal.position_snapshot,panel.adapter.positions) then
            return fail("one-step reaction board changed")
        end
        if spec.decision=="opportunity_charge" and (spec.depth~=2 or spec.trigger_kind~="leave_attempt" or spec.voluntary~=true
            or spec.rider_charging~=false or spec.target_square_attempt~=false or spec.target_reform_attempt~=false or spec.target_retreating~=false
            or not equal(spec.move,{adjacent_before=false,adjacent_after=true,move_hexes=1})
            or not equal(spec.positions,{rider=proposal.result.rider_to})) then return fail("actual rider one-step contact proof required") end
    end
    if spec.decision~="decline" and spec.depth==nil then return fail("reaction trigger depth required") end
    local attempts,taken=reactionLedger(panel,spec.proposal)
    local decision=spec.decision
    local trigger={kind=spec.trigger_kind or (decision=="reaction_charge" and "charge_move" or "leave_attempt"),
        mover={id=moverGuid,kind=mover.arm or mover.kind,side=mover.side,hex=mover.hex},
        zone={hex=mover.hex,depth=spec.depth},voluntary=spec.voluntary,adjacent_intent=spec.adjacent_intent}
    local function place(guid,from,to,steps)
        if not token(to) then return nil,"reaction destination required" end
        local route=panel.adapter.coords.route(from,to,panel.adapter.grid)
        if not route.ok then return nil,"reaction destination unreachable" end
        if steps and route.steps~=steps then return nil,"reaction destination wrong distance" end
        for other,state in pairs(expected) do
            if other~=guid and state.hex==to then return nil,"reaction destination occupied" end
        end
        return to
    end
    local function moraleFor(cause)
        if spec.dice==nil then return nil,"reaction morale dice required" end
        if not list(spec.modifiers) then return nil,"reviewed reaction morale modifiers required" end
        local event=api.morale.newEvent({id=decisionId,cause=cause})
        local known={}
        for _,mod in ipairs(spec.modifiers) do
            if type(mod)~="table" or not token(mod.source) or known[mod.source] then
                return nil,"invalid or repeated reaction morale modifier"
            end
            known[mod.source]=true
            if not api.morale.addReason(event,{unit=spec.guid,source=mod.source,value=mod.value}).ok then
                return nil,"invalid reaction morale modifier"
            end
        end
        local morale=api.morale.resolve(event,{dice=spec.dice,stack={{id=spec.guid,morale=rider.morale,state=rider.state}}})
        if morale.status~="ok" then return nil,"reaction morale unresolved",morale end
        return morale
    end
    local unit=normalized(spec.guid,rider)
    local core,morale,moves,patches,label={},nil,{},{},nil
    if decision=="decline" then
        if spec.dice~=nil then return fail("declared decline must not roll") end
        core={status="ok",decision="decline"}
        label="放弃反应"
    elseif decision=="reaction_charge" then
        local checked=api.cavalry.reactionCharge({rider=unit,trigger=trigger,contact=spec.contact,
            participant=spec.participant,attempt_key=decisionId,attempts=attempts,
            target_reaction_taken=taken,meeting=spec.meeting})
        if checked.status~="ok" then return fail("reaction charge not qualified",checked) end
        local rolled,problem,detail=moraleFor("reaction_charge")
        if not rolled then return fail(problem,detail) end
        morale=rolled
        if rolled.results[1].outcome~="pass" then
            -- 19.17.2：士气检定未通过只是原地不动，不会混乱。
            decision="decline"
            core={status="ok",decision="decline",reason="morale_failed",charge=checked}
            label="反应冲锋士气未通过，原地不动"
        else
            local positions=spec.positions or {}
            local riderHex,why=place(spec.guid,rider.hex,positions.rider,checked.rider_moves)
            if not riderHex then return fail(why) end
            local chargerHex,why2=place(moverGuid,mover.hex,positions.charger,checked.charger_moves)
            if not chargerHex then return fail(why2) end
            local next=checked.readiness_loss==1 and NEXT_READINESS[rider.readiness] or rider.readiness
            if checked.readiness_loss==1 and not next then return fail("reaction readiness loss unresolved") end
            core=checked
            moves[spec.guid]={from=rider.hex,to=riderHex}
            moves[moverGuid]={from=mover.hex,to=chargerHex}
            patches={{guid=spec.guid,hex=riderHex,readiness=next,charge_active=true,charge_contact=true,charge_flipped=true},
                {guid=moverGuid,hex=chargerHex,charge_contact=true}}
            label="反应冲锋（19.17）"
        end
    elseif decision=="opportunity_charge" then
        local checked=api.cavalry.opportunityCharge({rider=unit,trigger=trigger,rider_charging=spec.rider_charging,
            target_square_attempt=spec.target_square_attempt,target_reform_attempt=spec.target_reform_attempt,
            target_retreating=spec.target_retreating,reaction_move_chosen=false,
            attempt_key=decisionId,attempts=attempts,target_reaction_taken=taken,move=spec.move})
        if checked.status~="ok" then return fail("opportunity charge not qualified",checked) end
        local rolled,problem,detail=moraleFor("opportunity_charge")
        if not rolled then return fail(problem,detail) end
        morale=rolled
        if rolled.results[1].outcome~="pass" then
            -- 19.18.3：士气检定未通过只是原地不动，不会混乱。
            decision="decline"
            core={status="ok",decision="decline",reason="morale_failed",charge=checked}
            label="机会冲锋士气未通过，原地不动"
        else
            local next=checked.readiness_loss==1 and NEXT_READINESS[rider.readiness] or rider.readiness
            if checked.readiness_loss==1 and not next then return fail("reaction readiness loss unresolved") end
            core=checked
            local riderHex=rider.hex
            if checked.move_hexes==1 then
                local placed,why=place(spec.guid,rider.hex,(spec.positions or {}).rider,1)
                if not placed then return fail(why) end
                riderHex=placed
                moves[spec.guid]={from=rider.hex,to=placed}
            end
            patches={{guid=spec.guid,hex=riderHex,readiness=next,charge_active=true,charge_contact=true,charge_flipped=true},
                {guid=moverGuid,charge_targeted=true}}
            label="机会冲锋（19.18）"
        end
    else
        local checked=api.cavalry.reactionMove({rider=unit,trigger=trigger,
            enemy_cavalry_zoc=spec.enemy_cavalry_zoc,opportunity_charge_chosen=false,move=spec.move})
        if checked.status~="ok" then return fail("reaction move not qualified",checked) end
        local placed,why=place(spec.guid,rider.hex,(spec.positions or {}).rider)
        if not placed then return fail(why) end
        core=checked
        moves[spec.guid]={from=rider.hex,to=placed}
        patches={{guid=spec.guid,hex=placed,readiness=checked.ends_readiness}}
        label="反应移动（19.19）"
    end
    local result={decision=decision,requested=spec.decision,core=core,morale=morale,
        positions=spec.positions and copy(spec.positions) or nil,locks={mp_locked=core.target_mp_locked==true,
        movement_stops=core.target_movement_stops==true}}
    local receipt={kind="cavalry_reaction_decision",proposal_id=pid,guid=spec.guid,decision=decision,
        request=request,result=result,expected=copy(expected),moves=moves,position_moves=moves,
        postExpected=movedBoard(expected,moves),
        position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=decisionId,step="cavalry_reaction_decision",side=rider.side,
        options={{id="apply",label="落实反应决定："..label}},rule_commit=receipt,
        effects={units=patches,log="骑兵反应 "..spec.guid.." "..label}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=decisionId,result=copy(result),panel=shown}
end

-- 19.16 first actual multi-counter slice. Ordinary clear/slope line
-- movement only; no simulated overrun, reaction combat, or melee outcomes.
-- The command-state input must be the player's actual currently drawn MU.
local function grandKey(id,step)return "grand-charge-"..#id..":"..id..":"..step end
local function grandActivation(api,state,muId,side,guids,leader)
    if type(state)~="table" or state.phase~="movement" or not api.command or type(api.command.currentChit)~="function" then return nil end
    local chit=api.command.currentChit(copy(state))
    local mu=state.mus and state.mus[muId]
    if not chit or chit.kind~="mu" or chit.mu_id~=muId or chit.side~=side or not mu or mu.status~="active"
        or mu.void==true or mu.side~=side or mu.turn~=state.turn or mu.kind~="normal" or not list(mu.active_members) then return nil end
    local members={}
    for _,id in ipairs(mu.active_members) do members[id]=true end
    if mu.leader~=leader and not members[leader] then return nil end
    for _,id in ipairs(guids) do if not members[id] or state.units_moved and state.units_moved[id] then return nil end end
    return {mu_id=muId,chit_id=chit.id,turn=state.turn,side=side,leader=mu.leader,members=copy(mu.active_members)}
end
local function grandLatest(panel,id)
    local d=panel.ruleReceipts[grandKey(id,"declare")]
    if not d then return nil,nil,nil end
    local latest=d
    local n=1
    while panel.ruleReceipts[grandKey(id,"step-"..n)] do latest=panel.ruleReceipts[grandKey(id,"step-"..n)];n=n+1 end
    return d,latest,n
end
local function grandStage(progress)
    if progress.pending_rout then return "grand_capacity_rout_pending" end
    if next(progress.active) then return "grand_movement" end
    if next(progress.contacts) then return "grand_melee_pending" end
    return "grand_regroup_pending"
end
local function grandCombatant(st)
    local kind=st.arm or st.kind
    return (kind=="infantry" or kind=="cavalry" or kind=="artillery") and not st.removed and type(st.strength)=="number" and st.strength>0
end
function M.declareGrandCharge(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or not token(spec.id)
        or not token(spec.mu_id) or not token(spec.leader) or not token(spec.leader_stack)
        or not token(spec.direction) or not list(spec.participants) or #spec.participants<2
        or type(spec.keep_readiness)~="table" or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed grand charge group and active MU required")
    end
    local expected=board(panel)
    local leader=expected and expected[spec.leader]
    if not leader or leader.removed or ((leader.arm or leader.kind)~="leader" and (leader.arm or leader.kind)~="general")
        or panel:resolvePlayerSide(player,{})~=leader.side then return fail("wrong grand charge leader or player") end
    local side=leader.side
    local activation=grandActivation(api,spec.command_state,spec.mu_id,side,spec.participants,spec.leader)
    if not activation then return fail("actual drawn active MU membership required") end
    local desc=panel.adapter:describeGuid(spec.leader)
    if desc.unitId and leader.unitId and desc.unitId~=leader.unitId then return fail("grand leader identity binding mismatch") end
    local unitId=desc.unitId or leader.unitId
    if not token(unitId) then return fail("verified grand leader roster key required") end
    local officer=api.title_movement.grandChargeLeader and api.title_movement.grandChargeLeader(api,unitId)
    if not officer or not officer.ok or officer.side~=side then return fail("title special cavalry leader required",officer) end
    local id=grandKey(spec.id,"declare")
    local request={id=spec.id,activation=activation,leader=spec.leader,leader_stack=spec.leader_stack,
        direction=spec.direction,participants=copy(spec.participants),keep_readiness=copy(spec.keep_readiness),context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,side);if duplicate then return duplicate end
    local seen,hexes,remaining,active,origins={},{},{},{},{}
    local minMP,facing
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if not map or type(map.terrain)~="function" or type(map.crossing)~="function" then return fail("grand charge verified map required") end
    for _,guid in ipairs(spec.participants) do
        local st=expected[guid]
        local mp=st and st.printed_movement
        if not token(guid) or seen[guid] or not eligibleRider(st) or st.side~=side or st.multi_hex or st.removed
            or st.charge_active or st.charge_contact or st.in_assault~=false or st.charge_targeted==true
            or type(mp)~="number" or mp%1~=0 or mp<=0
            or type(spec.keep_readiness[guid])~="boolean"
            or api.move.edgeRelation(st.facing,spec.direction)~="front"
            or (facing and not equal(facing,st.facing)) then return fail("ineligible or incompatible grand cavalry",guid) end
        if st.hex~=leader.hex and not panel.adapter.coords.adjacent(st.hex,leader.hex,panel.adapter.grid) then
            return fail("grand cavalry outside leader adjacency",guid)
        end
        -- Order within a starting hex is the reviewed top-to-bottom roster.
        -- Never split off a counter by silently dropping it from the MU.
        local total=st.strength
        for other,u in pairs(expected) do if other~=guid and other~=spec.leader and u.hex==st.hex then
            local member=false
            for _,candidate in ipairs(spec.participants) do if candidate==other then member=true end end
            if not member or not eligibleRider(u) or u.side~=side then return fail("grand starting stack incomplete",other) end
            total=total+u.strength
        end end
        if total>st.strength then
            local limit=api.title_movement.grandLineCapacity(api,map,st.hex)
            if not limit.ok or total>limit.max_points then return fail("grand starting stack over capacity",guid) end
        end
        facing=copy(st.facing);minMP=not minMP and mp or math.min(minMP,mp)
        seen[guid]=true;hexes[st.hex]=true;origins[guid]=st.hex;remaining[guid]=mp;active[guid]=true
    end
    for guid in pairs(spec.keep_readiness) do if not seen[guid] then return fail("extra grand readiness choice",guid) end end
    if not seen[spec.leader_stack] or origins[spec.leader_stack]~=leader.hex then return fail("reviewed leader stack must actually contain leader") end
    local connected={[spec.participants[1]]=true}
    for _=1,#spec.participants do
        for _,a in ipairs(spec.participants) do if connected[a] then
            for _,b in ipairs(spec.participants) do if origins[a]==origins[b] or panel.adapter.coords.adjacent(origins[a],origins[b],panel.adapter.grid) then connected[b]=true end end
        end end
    end
    for guid in pairs(seen) do if not connected[guid] then return fail("grand cavalry fronts must be contiguous",guid) end end
    -- Restricted initial forward lanes: actual title costs, slowest printed
    -- MP zone, no ordinary 5-MP cap and no compulsory two-hex target choice.
    local possible={}
    for _,guid in ipairs(spec.participants) do
        local st=expected[guid];local from,spent,depth=st.hex,0,0
        while spent<minMP do
            local to=panel.adapter.coords.neighbor(from,spec.direction,panel.adapter.grid)
            if not to or (map.exists and not map.exists(to)) then break end
            local step=api.title_movement.chargeStep(api,map,st,from,to)
            if not step.ok or spent+step.cost>minMP then break end
            spent=spent+step.cost;depth=depth+1
            local occupied=false
            for other,u in pairs(expected) do if u.hex==to then
                if u.side~=side and grandCombatant(u) then
                    local selected=api.cavalry.targets({unit=normalized(guid,st),charge_id=spec.id,
                        zone={{hex=to,depth=depth}},candidates={{unit=normalized(other,u),hex=to,distance=depth,depth=depth,front=true,
                            adjacent=depth==1,waiting_melee=u.charge_targeted==true}},grand_charge=true})
                    if selected.status=="ok" then possible[#possible+1]={rider=guid,target=other,hex=to,mp=spent} end
                end
                occupied=true
            end end
            if occupied then break end
            from=to
        end
    end
    if #possible==0 then return fail("no verified potential enemy in grand charge forward lanes") end
    local progress={active=active,remaining=remaining,contacts={},stopped={},leader_spent=0,steps=0}
    local result={status="declared",rule="19.16.1-4",side=side,leader=officer,zone_mp=minMP,
        direction=spec.direction,origins=origins,potential_targets=possible,progress=progress}
    local patches={};for _,guid in ipairs(spec.participants) do patches[#patches+1]={guid=guid,charge_active=true} end
    local receipt={kind="grand_charge_declare",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="grand_charge_declare",side=side,options={{id="apply",label="确认大冲锋编组及全移动力"}},
        rule_commit=receipt,effects={units=patches,log="大冲锋宣告 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- Separate actual contact pairs, ordered by the declared MU roster.
-- 19.16.8: group by actual defender, preserving declared order within each battle.
local function grandContactGroups(d,movement)
    local groups,seen={},{}
    for _,guid in ipairs(d.request.participants) do
        local c=movement.result.progress.contacts[guid]
        if c then
            local g=seen[c.target]
            if not g then
                g={rider=guid,target=c.target,riders={}}
                groups[#groups+1]=g;seen[c.target]=g
            end
            g.riders[#g.riders+1]=guid
        end
    end
    return groups
end
local function grandMember(group,guid)
    for _,member in ipairs(group.riders) do if member==guid then return true end end
    return false
end
local function grandAfterFire(g,fire)
    if g and #g.riders>1 and fire and fire.result.eliminated_guid==g.rider then
        table.remove(g.riders,1)
        g.rider=g.riders[1]
        return true
    end
end
local function grandBattleKey(id,step,target,multi)
    return grandKey(id,multi and ("target-"..#target..":"..target..":"..step) or step)
end
local function grandMultiScope(panel,id,target)
    local d,movement=grandLatest(panel,id)
    if not d then return nil,"grand charge declaration required" end
    local groups,why=grandContactGroups(d,movement)
    if not groups then return nil,why end
    if #groups<2 then
        local g=groups[1]
        local fire=panel.ruleReceipts[grandKey(id,"defensive-fire")]
        grandAfterFire(g,fire)
        return {multi=false,d=d,group=g}
    end
    if not token(target) then return nil,"grand multiple contacts require explicit target ID" end
    for _,g in ipairs(groups) do if g.target==target then
        grandAfterFire(g,panel.ruleReceipts[grandBattleKey(id,"defensive-fire",target,true)])
        return {multi=true,d=d,group=g,groups=groups}
    end end
    return nil,"grand target is not an actual contact"
end
-- Blank results involve every participating cavalry stack, including
-- the opposing rider in a cavalry battle. Freeze influence at melee time
-- for simultaneous bounces, then resolve checks and routs from live data.
local function jointKey(id,step,guid)
    return grandKey(id,step..":"..#guid..":"..guid)
end
local function jointBounceStatus(panel,id,d,melee,n,chain)
    local latest=melee
    local snap=copy(chain and chain.snap or melee.postExpected)
    local removed,failed=chain and chain.removed or {},{}
    local function status(stage,guid)
        if not equal(snap,board(panel)) then return fail("joint bounce board changed") end
        return {ok=true,joint=true,stage=stage,current_target=melee.result.target,multi_contact=chain~=nil,current_rider=guid,sequence=n,participants=copy(d.request.participants),
            removed_guids=copy(removed),result=copy(latest.result)}
    end
    for _,step in ipairs({"outcome","bounce-morale","bounce-rout"}) do
        for _,guid in ipairs(melee.result.bounce_order) do
            if not removed[guid] and (step~="bounce-rout" or failed[guid]) then
                local rec=panel.ruleReceipts[jointKey(id,step,guid)]
                if not rec then
                    return status(step=="outcome" and "grand_apply_results_pending" or
                        step=="bounce-morale" and "grand_bounce_morale_pending" or "grand_bounce_rout_pending",guid)
                end
                if not equal(snap,rec.expected) or rec.result.rider~=guid or not rec.postExpected
                    or not equal(melee.result.progress,rec.result.progress) then return fail("joint bounce receipt changed") end
                snap=copy(rec.postExpected);latest=rec
                if step=="bounce-morale" then failed[guid]=not rec.result.passed end
                if rec.result.eliminated_guid then
                    local gone=panel.ruleReceipts["eliminate-"..guid]
                    if not gone then return status("grand_bounce_removal_pending",guid) end
                    if gone.kind~="elimination" or gone.guid~=guid or not equal(gone.expected[guid],snap[guid])
                        or not equal(gone.postExpected[guid],panel:unitState(guid)) or panel.adapter.positions[guid] then
                        return fail("joint bounce removal changed")
                    end
                    removed[guid]=true;snap[guid]=nil
                end
            end
        end
    end
    if chain then return {ok=true,resolved=true,snap=snap,latest=latest} end
    for _,step in ipairs({"regroup","finish"}) do
        local rec=panel.ruleReceipts[grandKey(id,step)]
        if not rec then return status("grand_"..step.."_pending") end
        if not equal(snap,rec.expected) or not rec.postExpected then return fail("joint closeout changed") end
        snap=rec.postExpected;latest=rec
    end
    return status("complete")
end

local function grandMultiStatus(panel,id,d,movement,n,groups)
    local progress=movement.result.progress
    if next(progress.active) or #groups<2 or next(progress.square_overruns or {}) then
        return fail("grand multiple contact shape requires separate resolver")
    end
    local snap=copy(movement.postExpected)
    local latest=movement
    local removed,done,victories={},{},{}
    local function status(stage,g,guid)
        local now=board(panel)
        if not now or not equal(now,snap) then return fail("grand multi-contact board changed") end
        return {ok=true,stage=stage,sequence=n,result=copy(latest.result),participants=copy(d.request.participants),
            multi_contact=true,contact_groups=copy(groups),current_target=g and g.target or nil,current_rider=g and g.rider or nil,
            removed_guid=guid,removed_guids=copy(removed)}
    end
    local function consume(rec,kind,g)
        if not rec or rec.kind~=kind or not rec.postExpected or not equal(rec.expected,snap)
            or rec.request.id~=id or rec.request.target~=g.target or rec.result.target~=g.target
            or rec.result.rider~=g.rider or not equal(rec.result.progress,progress) then return false end
        latest=rec;snap=copy(rec.postExpected);return true
    end
    local function physical(rec,g,member)
        local guid=member or rec.result.eliminated_guid
        local loser=(rec.result.code=="DS" or rec.kind=="grand_charge_pursuit") and g.target or g.rider
        if (guid~=loser and not (rec.result.code=="AS" and grandMember(g,guid))) or not snap[guid] or snap[guid].strength~=0 then return nil,"grand multi-contact unexpected removal" end
        local st=panel:unitState(guid)
        local gone=panel.ruleReceipts["eliminate-"..guid]
        if st and not st.removed and not gone then return false end
        if not st or not st.removed or not gone or gone.kind~="elimination" or gone.guid~=guid
            or not equal(gone.expected[guid],snap[guid]) or not equal(gone.postExpected[guid],st)
            or panel.adapter.positions[guid]~=nil then return nil,"grand multi-contact physical removal missing" end
        snap[guid]=nil;removed[guid]=true;done[g.target]=true
        return true
    end
    for _,g in ipairs(groups) do
        local r=panel.ruleReceipts[grandBattleKey(id,"resist",g.target,true)]
        if not r then return status("grand_melee_pending",g) end
        if not consume(r,"grand_charge_resist",g) then return fail("grand multi-contact resistance chain changed") end
    end
    for _,g in ipairs(groups) do
        local r=panel.ruleReceipts[grandBattleKey(id,"defensive-fire",g.target,true)]
        if not r then return status("grand_defensive_fire_pending",g) end
        if not consume(r,"grand_charge_defensive_fire",g) then return fail("grand multi-contact fire chain changed") end
        if r.result.eliminated_guid then
            local yes,why=physical(r,g)
            if yes==nil then return fail(why) elseif not yes then return status("grand_defensive_removal_pending",g,r.result.eliminated_guid) end
            if grandAfterFire(g,r) then done[g.target]=nil end
        end
    end
    for _,g in ipairs(groups) do if not done[g.target] then
        local r=panel.ruleReceipts[grandBattleKey(id,"melee",g.target,true)]
        if not r then return status("grand_melee_roll_pending",g) end
        if not consume(r,"grand_charge_melee",g) then return fail("grand multi-contact melee chain changed") end
    end end
    for _,g in ipairs(groups) do if not done[g.target] then
        local melee=panel.ruleReceipts[grandBattleKey(id,"melee",g.target,true)]
        local code=melee.result.code
        local attackerRetreat=code=="AR" or code:match("^AD%d+$")~=nil
        local defenderRetreat=code=="DR" or code:match("^DD%d+$")~=nil
        if code~="blank" and code~="AS" and code~="DS" and not attackerRetreat and not defenderRetreat then return status("grand_multi_outcome_pending",g) end
        if melee.result.bounce_order then
            local joint=jointBounceStatus(panel,id,d,melee,n,{snap=snap,removed=removed})
            if not joint.resolved then return joint end
            snap=joint.snap;latest=joint.latest;done[g.target]=true
        else
            local r=panel.ruleReceipts[grandBattleKey(id,"outcome",g.target,true)]
            if not r then return status("grand_apply_results_pending",g) end
            if not consume(r,"grand_charge_outcome",g) or r.result.code~=code then return fail("grand multi-contact outcome chain changed") end
            if code=="blank" then
                local beforeRider,riderAfter=r.expected[g.rider],snap[g.rider]
                local moves=r.position_moves and r.position_moves[g.rider]
                local path=r.result.path
                local actual=r.result.actual_path
                -- A fatal bounce patches strength to 0 at the actual prefix end even
                -- when the rider never moved (13.2.4 surrender / 13.2.7 off-map), so
                -- the surviving-rider arithmetic only applies when it was not eliminated.
                local fatal=r.result.eliminated_guid~=nil
                local moved=riderAfter~=nil and beforeRider~=nil and riderAfter.hex~=beforeRider.hex
                if not r.result.bounce or r.result.retreat_guid~=g.rider or r.result.rout_guid~=nil
                    or not beforeRider or not riderAfter or not path or path.status~="ok" or path.mode~="bounce"
                    or type(path.path)~="table" or type(actual)~="table" or #actual<(fatal and 1 or 2) or #actual>#path.path
                    or path.path[1]~=beforeRider.hex or riderAfter.hex~=r.result.actual_final_hex or actual[#actual]~=riderAfter.hex
                    or type(path.retreat_loss)~="number"
                    or (moved and (not moves or moves.from~=beforeRider.hex or moves.to~=riderAfter.hex))
                    or (not moved and moves~=nil)
                    or (not fatal and (not moves or riderAfter.strength<=0 or riderAfter.strength~=beforeRider.strength-path.retreat_loss)) then
                    return fail("grand multi-contact bounce retreat changed") end
                for i=1,#actual do if actual[i]~=path.path[i] then return fail("grand multi-contact bounce prefix changed") end end
                if fatal then
                    if r.result.eliminated_guid~=g.rider or riderAfter.strength~=0 then return fail("grand multi-contact fatal bounce changed") end
                    local yes,why=physical(r,g)
                    if yes==nil then return fail(why) elseif not yes then return status("grand_bounce_removal_pending",g,g.rider) end
                    done[g.target]=true
                else
                    if riderAfter.strength<=0 or riderAfter.state~="good" then return fail("grand multi-contact bounce rider changed") end
                    local mi=panel.ruleReceipts[grandBattleKey(id,"bounce-morale",g.target,true)]
                    if not mi then return status("grand_bounce_morale_pending",g) end
                    if not consume(mi,"grand_charge_bounce_morale",g) or not mi.result.checked or mi.result.checked.status~="ok" then
                        return fail("grand multi-contact bounce morale chain changed") end
                    if mi.result.passed then
                        local st=snap[g.rider]
                        if not st or st.state~="disorder" or st.strength<=0 then return fail("grand multi-contact bounce disorder changed") end
                        done[g.target]=true
                    else
                        local ro=panel.ruleReceipts[grandBattleKey(id,"bounce-rout",g.target,true)]
                        if not ro then return status("grand_bounce_rout_pending",g) end
                        if not consume(ro,"grand_charge_bounce_rout",g) or not ro.result.bounce or ro.result.code~="blank"
                            or ro.result.retreat_guid~=g.rider or ro.result.rout_guid~=g.rider then
                            return fail("grand multi-contact bounce rout changed") end
                        local rb,ra=ro.expected[g.rider],snap[g.rider]
                        local rpath=ro.result.path
                        local rmove=ro.position_moves and ro.position_moves[g.rider]
                        if not rb or not ra or not rpath or type(rpath.path)~="table" or type(ra.strength)~="number" then
                            return fail("grand multi-contact bounce rout changed") end
                        local fatal=ro.result.eliminated_guid~=nil
                        local moved=ra.hex~=rb.hex
                        if rpath.path[1]~=rb.hex or ra.hex~=ro.result.actual_final_hex
                            or (moved and (not rmove or rmove.from~=rb.hex or rmove.to~=ra.hex))
                            or (not moved and rmove~=nil)
                            or type(rpath.retreat_loss)~="number"
                            or (not fatal and (not moved or ra.strength<=0 or ra.strength~=rb.strength-rpath.retreat_loss)) then
                            return fail("grand multi-contact bounce rout retreat changed") end
                        if ro.result.eliminated_guid then
                            if ro.result.eliminated_guid~=g.rider or ra.strength~=0 then return fail("grand multi-contact fatal bounce rout changed") end
                            local yes,why=physical(ro,g)
                            if yes==nil then return fail(why) elseif not yes then return status("grand_bounce_removal_pending",g,g.rider) end
                            done[g.target]=true
                        else
                            if ra.state~="pgd" or ra.formation~="pgd" or ra.strength<=0 or ra.remaining_mp~=0
                                or type(ra.facing)~="table" or ra.facing.all_around~=true then return fail("grand multi-contact bounce rout rider changed") end
                            done[g.target]=true
                        end
                    end
                end
            elseif attackerRetreat or defenderRetreat then
                local loser=attackerRetreat and g.rider or g.target
                local before,after=r.expected[loser],snap[loser]
                local moves=r.position_moves and r.position_moves[loser]
                local path=r.result.path
                if r.result.retreat_guid~=loser or not before or not after or not moves or not path
                    or path.path[1]~=before.hex or path.final_hex~=after.hex or moves.from~=before.hex or moves.to~=after.hex
                    or after.strength~=before.strength-path.retreat_loss or after.strength<=0
                    or (r.result.rout_guid==loser and (after.state~="pgd" or after.formation~="pgd"))
                    or (not r.result.rout_guid and after.state~="disorder")
                    or (r.result.rout_guid and r.result.rout_guid~=loser)
                    or ((code=="AR" or code=="DR") and r.result.rout_guid~=loser)
                    or (r.result.rout_guid==loser and (after.remaining_mp~=0
                        or type(after.facing)~="table" or after.facing.all_around~=true))
                    or (not r.result.rout_guid and path.retreated_hexes~=tonumber(code:match("^[AD]D(%d+)$"))) then
                    return fail("grand multi-contact actual retreat changed") end
                done[g.target]=true
                if defenderRetreat~=(melee.result.reaction==true) then victories[#victories+1]=g end
            else
                local waiting
                for _,guid in ipairs(code=="AS" and g.riders or {g.target}) do
                    local yes,why=physical(r,g,guid)
                    if yes==nil then return fail(why) elseif not yes then waiting=waiting or guid end
                end
                if waiting then return status("grand_surrender_removal_pending",g,waiting) end
                if (code=="DS")~=(melee.result.reaction==true) then victories[#victories+1]=g end
            end
        end
    end end
    -- All real outcomes and removals precede winner movement, so another
    -- defeated target cannot supply a false surviving influence source.
    for _,g in ipairs(victories) do
        local outcome=panel.ruleReceipts[grandBattleKey(id,"outcome",g.target,true)]
        local contact=progress.contacts[g.rider]
        local cavalry=contact.reaction or contact.cavalry
        local winner=contact.reaction and g.target or g.rider
        local loser=contact.reaction and g.rider or g.target
        local surrender=outcome.result.code==(contact.reaction and "AS" or "DS")
        local r=panel.ruleReceipts[grandBattleKey(id,"advance",g.target,true)]
        if not r then return status("grand_advance_pending",g) end
        if not consume(r,"grand_charge_advance",g) or r.result.pursuit~=(cavalry and "cavalry_no_pursuit"
            or surrender and "target_removed_no_pursuit" or "grand_mandatory_pursuit_pending")
            or not r.position_moves or not r.position_moves[winner]
            or r.position_moves[winner].from~=movement.postExpected[winner].hex
            or r.position_moves[winner].to~=movement.postExpected[loser].hex
            or not snap[winner] or snap[winner].state~="disorder"
            or snap[winner].hex~=movement.postExpected[loser].hex then return fail("grand multi-contact advance changed") end
        if not surrender and not cavalry then
            local p=panel.ruleReceipts[grandBattleKey(id,"pursuit",g.target,true)]
            if not p then return status("grand_pursuit_pending",g) end
            if not consume(p,"grand_charge_pursuit",g) or p.result.recall~="prohibited_19_16_12"
                or not p.result.steps or not p.result.rules or p.result.rules.hexes~=#p.result.steps
                or type(p.result.losses)~="number" or p.result.rules.losses~=p.result.losses or p.result.losses<0
                or #p.result.steps>3 or not snap[g.rider] or snap[g.rider].hex~=p.result.hex
                or not snap[g.target] or snap[g.target].strength~=p.expected[g.target].strength-p.result.losses
                or snap[g.target].hex~=outcome.result.path.final_hex
                or (snap[g.target].strength==0)~=(p.result.eliminated_guid==g.target)
                or p.result.eliminated_guid and p.result.eliminated_guid~=g.target then return fail("grand multi-contact actual pursuit changed") end
            local path=outcome.result.path.path
            for i,step in ipairs(p.result.steps) do
                if step.from~=path[i] or step.to~=path[i+1] then return fail("grand multi-contact pursuit path changed") end
            end
            local pm=p.position_moves and p.position_moves[g.rider]
            if p.result.hex~=path[#p.result.steps+1]
                or (#p.result.steps>0 and (not pm or pm.from~=path[1] or pm.to~=p.result.hex))
                or (#p.result.steps==0 and pm) then return fail("grand multi-contact pursuit displacement changed") end
            if p.result.eliminated_guid then
                local yes,why=physical(p,g)
                if yes==nil then return fail(why) elseif not yes then return status("grand_pursuit_removal_pending",g,p.result.eliminated_guid) end
            end
        end
    end
    local regroup=panel.ruleReceipts[grandKey(id,"regroup")]
    if not regroup then return status("grand_regroup_pending") end
    if regroup.kind~="grand_charge_regroup" or not equal(regroup.expected,snap) or not regroup.postExpected
        or not equal(regroup.result.progress,progress) then return fail("grand multi-contact regroup chain changed") end
    latest=regroup;snap=copy(regroup.postExpected)
    local finish=panel.ruleReceipts[grandKey(id,"finish")]
    if not finish then return status("grand_finish_pending") end
    if finish.kind~="grand_charge_finish" or not equal(finish.expected,snap) or not finish.postExpected
        or not equal(finish.result.progress,progress) then return fail("grand multi-contact finish chain changed") end
    latest=finish;snap=copy(finish.postExpected)
    return status("complete")
end
function M.grandChargeStatus(api,panel,id)
    if not panel or not token(id) then return fail("grand charge ID required") end
    local d,latest,n=grandLatest(panel,id)
    if not d then return fail("grand charge declaration required") end
    if not next(latest.result.progress.active) and not latest.result.progress.pending_rout then
        local groups,why=grandContactGroups(d,latest)
        if not groups then return fail(why) end
        if #groups>1 then return grandMultiStatus(panel,id,d,latest,n,groups) end
    end
    local pendingSquare=panel.ruleReceipts[grandKey(id,"square-window-"..n)]
    local squareMorale=panel.ruleReceipts[grandKey(id,"square-morale-"..n)]
    local squarePgd=panel.ruleReceipts[grandKey(id,"square-formation-pgd-"..n)]
    local resistance=panel.ruleReceipts[grandKey(id,"resist")]
    local fired=panel.ruleReceipts[grandKey(id,"defensive-fire")]
    local melee=panel.ruleReceipts[grandKey(id,"melee")]
    if melee and melee.result.bounce_order then return jointBounceStatus(panel,id,d,melee,n) end
    local outcome=panel.ruleReceipts[grandKey(id,"outcome")]
    local advance=panel.ruleReceipts[grandKey(id,"advance")]
    local pursuit=panel.ruleReceipts[grandKey(id,"pursuit")]
    local bounceMorale=panel.ruleReceipts[grandKey(id,"bounce-morale")]
    local bounceRout=panel.ruleReceipts[grandKey(id,"bounce-rout")]
    local regroup=panel.ruleReceipts[grandKey(id,"regroup")]
    local finish=panel.ruleReceipts[grandKey(id,"finish")]
    latest=finish or regroup or bounceRout or bounceMorale or pursuit or advance or outcome or melee or fired or resistance or squarePgd or squareMorale or pendingSquare or latest
    local now=board(panel)
    local snap=copy(latest.postExpected or latest.expected)
    local removed=false
    local source=(bounceRout and bounceRout.result.eliminated_guid and bounceRout) or (pursuit and pursuit.result.eliminated_guid and pursuit) or outcome or (fired and fired.result.eliminated_guid and fired) or (pendingSquare and pendingSquare.result.eliminated_guid and pendingSquare)
    -- A first shot may have removed one rider several synchronous steps ago.
    local prior=latest.result.progress.square_casualty
    if prior then
        local first=panel.ruleReceipts[grandKey(id,"square-window-"..prior.sequence)]
        local removal=panel.ruleReceipts["eliminate-"..prior.guid]
        if not first or first.result.eliminated_guid~=prior.guid or not removal or removal.kind~="elimination"
            or removal.guid~=prior.guid or not equal(removal.expected[prior.guid],first.postExpected[prior.guid])
            or not equal(removal.postExpected[prior.guid],panel:unitState(prior.guid))
            or panel.adapter.positions[prior.guid]~=nil then return fail("grand square prior removal changed") end
    end
    if melee and source==fired then source=nil end
    local loser=source and source.result.eliminated_guid
    local removedLanes=copy(latest.result.progress.flank_removed or {})
    removed=loser~=nil
    for _,loser in ipairs(source and source.result.eliminated_guids or {loser}) do
        local st=panel:unitState(loser)
        local removal=panel.ruleReceipts["eliminate-"..loser]
        if st and st.removed then
            if not removal or removal.kind~="elimination" or removal.guid~=loser
                or not equal(removal.expected[loser],(source.postExpected or source.expected)[loser])
                or not equal(removal.postExpected[loser],st) or panel.adapter.positions[loser]~=nil then
                return fail("grand charge physical removal receipt missing")
            end
            snap[loser]=nil;removedLanes[loser]=true
        elseif removal or (advance and source~=pursuit) or regroup or finish then return fail("grand charge removal snapshot changed")
        else removed=false end
    end
    local survivor=false
    if fired and fired.result.eliminated_guid then
        local dead=fired.result.eliminated_guid
        for guid,contact in pairs(fired.result.progress.contacts) do
            if guid~=dead and contact.target==fired.result.target then survivor=true end
        end
        if survivor and (source==fired and removed or melee) then
            local gone=panel.ruleReceipts["eliminate-"..dead]
            if not gone or gone.kind~="elimination" or gone.guid~=dead
                or not equal(gone.expected[dead],fired.postExpected[dead])
                or not equal(gone.postExpected[dead],panel:unitState(dead)) or panel.adapter.positions[dead] then
                return fail("shared fire removal changed")
            end
            removedLanes[dead]=true
        end
    end
    if not squarePgd then
        local formations={}
        for _,r in pairs(panel.ruleReceipts) do
            if type(r)=="table" and (r.kind=="grand_square_formation" or r.kind=="grand_square_flank") and r.request and r.request.id==id
                and r.request.sequence==n and r.expected and r.postExpected then
                formations[#formations+1]=r
            end
        end
        if #formations>0 then
            local used={}
            local progressed=true
            while progressed do
                progressed=false
                for i,r in ipairs(formations) do
                    if not used[i] and equal(snap,r.expected) then
                        used[i]=true;snap=copy(r.postExpected);progressed=true;break
                    end
                end
            end
            for i=1,#formations do if not used[i] then return fail("grand square formation chain changed") end end
        end
    end
    local flankPending=false
    if prior then removedLanes[prior.guid]=true end
    for _,guid in ipairs(d.request.participants) do
        local r=panel.ruleReceipts[grandKey(id,"square-window-"..n..":flank:"..guid)]
        if r and r.result.eliminated_guid==guid then
            local receipt=panel.ruleReceipts["eliminate-"..guid]
            if receipt then
                if receipt.kind~="elimination" or receipt.guid~=guid
                    or not equal(receipt.expected[guid],r.postExpected[guid])
                    or not equal(receipt.postExpected[guid],panel:unitState(guid))
                    or panel.adapter.positions[guid]~=nil then return fail("parallel square removal changed") end
                snap[guid]=nil;removedLanes[guid]=true
            else flankPending=true end
        end
    end
    if not now or not equal(now,snap) then return fail("grand charge board changed; real reaction resolver required") end
    local stage
    if finish then stage="complete"
    elseif regroup then stage="grand_finish_pending"
    elseif flankPending then stage="grand_square_removal_pending"
    elseif squarePgd then stage="grand_square_pgd_pending"
    elseif pendingSquare then
        stage=pendingSquare.result.eliminated_guid and (removed and grandStage(pendingSquare.result.progress) or "grand_square_removal_pending")
            or pendingSquare.result.morale_required and (not squareMorale and "grand_square_morale_pending"
                or not squareMorale.result.passed and not squareMorale.result.disorder_crossing and "grand_square_disorder_pending" or "grand_movement")
            or "grand_movement"
    elseif bounceRout then stage=bounceRout.result.eliminated_guid and not removed and "grand_bounce_removal_pending" or "grand_regroup_pending"
    elseif bounceMorale then stage=bounceMorale.result.passed and "grand_regroup_pending" or "grand_bounce_rout_pending"
    elseif outcome and outcome.result.bounce then
        stage=outcome.result.eliminated_guid and (removed and "grand_regroup_pending" or "grand_bounce_removal_pending") or "grand_bounce_morale_pending"
    elseif pursuit then stage=pursuit.result.eliminated_guid and not removed and "grand_pursuit_removal_pending" or "grand_regroup_pending"
    elseif advance then stage=outcome.result.retreat_guid and not melee.result.cavalry and "grand_pursuit_pending" or "grand_regroup_pending"
    elseif outcome and outcome.result.retreat_guid and not outcome.result.eliminated_guid then
        stage=((outcome.result.retreat_guid==outcome.result.target)~=(melee.result.reaction==true)) and "grand_advance_pending" or "grand_regroup_pending"
    elseif source==fired and survivor and removed then stage="grand_melee_roll_pending"
    elseif source then
        if not removed then stage=outcome and "grand_surrender_removal_pending" or "grand_defensive_removal_pending"
        elseif outcome and (outcome.result.code=="DS")~=(melee.result.reaction==true) then stage="grand_advance_pending"
        else stage="grand_regroup_pending" end
    else
        stage=melee and "grand_apply_results_pending" or fired and "grand_melee_roll_pending" or
            resistance and "grand_defensive_fire_pending" or grandStage(latest.result.progress)
    end
    return {ok=true,stage=stage,sequence=n,result=copy(latest.result),participants=copy(d.request.participants),removed_guid=removed and loser or nil,
        removed_guids=next(removedLanes) and removedLanes or nil}
end
-- 19.16.6.2: one crossing lane and parallel movers, single enemy square.
-- Verify both steps before fire and check combined capacity after
-- a firing window is shown. A leader may not cross with the rider.
local function grandSquareInfo(api,panel,d,latest,map,guid,morale)
    local expected=board(panel)
    local disorder=morale and morale.result.disorder_crossing and morale.result.window.rider==guid
    local progress=disorder and morale.result.progress or latest.result.progress
    if not expected or not map or type(map.terrain)~="function" or type(map.crossing)~="function" then return nil,"grand square verified map required" end
    if not progress.active[guid] then return nil,"grand square rider inactive" end
    local rider=expected[guid]
    if not eligibleRider(rider,disorder) or disorder and rider.state~="disorder" or rider.multi_hex or not rider.charge_active or rider.charge_contact then return nil,"grand square rider changed" end
    local hex=panel.adapter.coords.neighbor(rider.hex,d.request.direction,panel.adapter.grid)
    local rear=hex and panel.adapter.coords.neighbor(hex,d.request.direction,panel.adapter.grid)
    if not hex or not rear or map.exists and (not map.exists(hex) or not map.exists(rear)) then return nil,"grand square rear unverified" end
    local target
    for other,u in pairs(expected) do
        if other~=guid and u.hex==rider.hex or u.hex==rear then return nil,"grand square approach or exit occupied" end
        if u.hex==hex then
            if target or u.side==rider.side or (u.arm or u.kind)~="infantry" or u.formation~="square"
                or u.state~="good" or u.multi_hex or u.charge_targeted or type(u.strength)~="number" or u.strength<3 then
                return nil,"grand square special stack requires resolver"
            end
            target=other
        end
    end
    if not target then return nil,"grand square actual target missing" end
    -- Other enemies remain in the ordinary step's ZOI and reaction scan.
    -- Only this square is exempted by the matching first-fire receipt.
    local eligible=false
    for _,p in ipairs(d.result.potential_targets) do if p.rider==guid and p.target==target and p.hex==hex then eligible=true end end
    if not eligible or progress.square_overruns and progress.square_overruns[target] then return nil,"grand square first original window required" end
    local entry=api.title_movement.chargeStep(api,map,rider,rider.hex,hex)
    local exit=api.title_movement.chargeStep(api,map,rider,hex,rear)
    if not entry.ok or not exit.ok or entry.cost+exit.cost>progress.remaining[guid] then return nil,"grand square actual two-step costs unresolved" end
    local cap=api.title_movement.grandSquareCapacity(api)
    if not cap.ok then return nil,"grand square capacity unverified" end
    local leader=expected[d.request.leader]
    if not leader or leader.hex==rider.hex or leader.hex==hex or leader.hex==rear
        or not panel.adapter.coords.adjacent(rider.hex,leader.hex,panel.adapter.grid) then return nil,"grand square separate leader location required" end
    return {rider=guid,target=target,from=rider.hex,hex=hex,rear=rear,entry_cost=entry.cost,exit_cost=exit.cost,capacity=cap.max_points}
end

-- 19.7 / 19.16.5: an infantry stack in line or column may attempt to form
-- square once per grand charge while an active charging cavalry unit is within
-- four hexes. The defender certifies LOS; the +6 grand-charge modifier is
-- applied once and any reviewed table-bottom modifiers are added explicitly.
-- A PGD result needs the immediate rout/pursuit resolver and is locked as a
-- pending outcome; it must not be rerolled. Formation attempts use their own
-- receipt key and never consume the shared grand-movement step sequence.
local function grandSquareDistance(panel,from,to)
    if from==to then return 0 end
    local seen={[from]=0};local queue={from};local head=1
    while head<=#queue do
        local h=queue[head];head=head+1;local d=seen[h]
        if d<4 then
            for _,side in ipairs({"NE","E","SE","SW","W","NW"}) do
                local n=panel.adapter.coords.neighbor(h,side,panel.adapter.grid)
                if n and not seen[n] then
                    seen[n]=d+1
                    if n==to then return d+1 end
                    queue[#queue+1]=n
                end
            end
        end
    end
    return nil
end
local function grandSquareCells(unit)
    local cells,seen={},{}
    if type(unit.cells)=="table" and #unit.cells>0 then
        for _,h in ipairs(unit.cells) do
            if token(h) and not seen[h] then seen[h]=true;cells[#cells+1]=h end
        end
    end
    if token(unit.hex) and not seen[unit.hex] then cells[#cells+1]=unit.hex end
    return cells
end
local function grandSquareMulti(unit)
    local cells=grandSquareCells(unit)
    return unit.multi_hex==true or #cells>1,cells
end
local function grandSquareUnitDistance(panel,unit,otherHex)
    local best
    for _,hex in ipairs(grandSquareCells(unit)) do
        local d=grandSquareDistance(panel,hex,otherHex)
        if d and (not best or d<best) then best=d end
    end
    return best
end
local function grandSquareCollapseHex(unit,cells,multi,requested)
    if requested~=nil and not token(requested) then return nil,"grand square formation collapse hex invalid" end
    local member=requested and cells and #cells>1
    if member then
        member=false
        for _,h in ipairs(cells) do if h==requested then member=true;break end end
    end
    if requested~=nil and not multi then
        if requested~=unit.hex then return nil,"grand square formation collapse hex must be an occupied hex" end
        return unit.hex
    end
    if multi and #cells<2 then return nil,"grand square formation multi-hex occupied cells missing" end
    if requested~=nil and not member then return nil,"grand square formation collapse hex must be an occupied hex" end
    if multi then return requested end
    return unit.hex
end
local function grandSquareSharedCell(expected,unitGuid,targetCells)
    local target=expected[unitGuid]
    for other,u in pairs(expected) do
        if other~=unitGuid and not u.removed then
            local ucells=grandSquareCells(u)
            for _,th in ipairs(targetCells) do
                if th~=target.hex or u.hex~=th then
                    for _,h in ipairs(ucells) do if h==th then return other end end
                end
            end
        end
    end
    return nil
end
local function grandSquareNationality(raw)
    if raw=="法国" or raw=="法兰西" or raw=="FR" then return "法国" end
    if raw=="俄国" or raw=="俄罗斯" or raw=="RU" then return "俄国" end
    return nil
end
function M.presentGrandSquareFormation(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.sequence)~="number"
        or spec.sequence%1~=0 or spec.sequence<1 or not token(spec.unit) or type(spec.dice)~="number"
        or spec.los~=true or not token(spec.los_rider) or spec.context_reviewed~=true
        or not token(spec.evidence) or spec.modifiers~=nil and not list(spec.modifiers)
        or spec.collapse_hex~=nil and not token(spec.collapse_hex) then
        return fail("reviewed grand square formation attempt required")
    end
    local d,latest,n=grandLatest(panel,spec.id)
    if not d then return fail("grand charge declaration required") end
    local unit=panel:unitState(spec.unit)
    if not unit or unit.side==d.result.side or panel:resolvePlayerSide(player,{})~=unit.side then
        return fail("wrong grand square defending player")
    end
    local modifiers,known={},{}
    for _,m in ipairs(spec.modifiers or {}) do
        if type(m)~="table" or not token(m.source) or known[m.source] or m.source=="grand_charge_19_16_5"
            or m.value==6 or type(m.value)~="number" or m.value%1~=0 then
            return fail("reviewed grand square formation modifiers required")
        end
        known[m.source]=true
        modifiers[#modifiers+1]={source=m.source,value=m.value}
    end
    local id=grandKey(spec.id,"square-formation-"..spec.unit)
    local pendingId=grandKey(spec.id,"square-formation-pgd-"..spec.sequence)
    local prior=panel.ruleReceipts[id] or panel.ruleReceipts[pendingId]
    local stackHex=unit.hex
    if type(prior)=="table" and type(prior.request)=="table" and prior.request.id==spec.id
        and prior.request.unit==spec.unit and token(prior.request.stack_hex) then
        stackHex=prior.request.stack_hex
    end
    local request={id=spec.id,sequence=spec.sequence,unit=spec.unit,stack_hex=stackHex,
        collapse_hex=spec.collapse_hex,dice=spec.dice,los=true,los_rider=spec.los_rider,modifiers=copy(modifiers),
        context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,unit.side);if duplicate then return duplicate end
    duplicate=existing(panel,pendingId,request,player,unit.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_movement" or spec.sequence~=n then
        return fail("grand square formation not pending during movement",status)
    end
    local expected=board(panel);local progress=status.result and copy(status.result.progress)
    if not expected or type(progress)~="table" then return fail("grand square formation board unavailable") end
    local target=expected[spec.unit]
    if not target or (target.arm or target.kind)~="infantry" or target.state~="good"
        or (target.formation~="line" and target.formation~="column")
        or target.removed or type(target.strength)~="number" or target.strength<=0 then
        return fail("grand square formation infantry line or column required")
    end
    local targetMulti,targetCells=grandSquareMulti(target)
    local collapseHex,why=grandSquareCollapseHex(target,targetCells,targetMulti,spec.collapse_hex)
    if why then return fail(why) end
    local shared=grandSquareSharedCell(expected,spec.unit,targetCells)
    if shared then return fail("grand square formation shared occupied hex requires resolver",shared) end
    for _,r in pairs(panel.ruleReceipts) do
        if type(r)=="table" and r.kind=="grand_square_formation" and r.request
            and r.request.id==spec.id and r.request.stack_hex==target.hex then
            return fail("grand square formation already attempted by stack")
        end
    end
    local infantry,totalStrength={},0
    for other,u in pairs(expected) do
        if u.hex==target.hex and not u.removed then
            local arm=u.arm or u.kind
            if u.side~=target.side then return fail("grand square formation mixed enemy hex")
            elseif arm=="infantry" then
                local otherMulti=u.multi_hex or (type(u.cells)=="table" and #u.cells>1)
                if u.state~="good" or (u.formation~="line" and u.formation~="column")
                    or (other~=spec.unit and otherMulti) then
                    return fail("grand square formation stack infantry state requires resolver",other)
                end
                infantry[#infantry+1]=other;totalStrength=totalStrength+(type(u.strength)=="number" and u.strength or 0)
            elseif arm=="artillery" then
                if u.artillery_state=="limbered" or u.formation=="limbered" then
                    return fail("limbered artillery stacked with square attempt prohibited")
                end
            elseif arm~="leader" and arm~="general" then
                return fail("grand square formation stack composition requires resolver",other)
            end
        end
    end
    if targetMulti and #infantry>1 then
        return fail("grand square formation multi-hex stack requires resolver")
    end
    if totalStrength<3 then return fail("grand square formation requires three infantry points") end
    local nearest=nil
    for guid in pairs(progress.active) do
        local rider=expected[guid]
        if rider and not rider.removed and rider.hex then
            local dist=grandSquareUnitDistance(panel,target,rider.hex)
            if dist and dist>=1 and dist<=4 and (not nearest or dist<nearest) then
                nearest=dist
            end
        end
    end
    if not nearest then return fail("no active grand charge cavalry within four hexes") end
    local losRider=expected[spec.los_rider]
    if not losRider or not progress.active[spec.los_rider]
        or grandSquareUnitDistance(panel,target,losRider.hex)~=nearest then
        return fail("reviewed square formation LOS rider must be a nearest active charger")
    end
    local nationality=grandSquareNationality(target.nationality)
    if not nationality then return fail("grand square formation nationality missing or unsupported") end
    local tableData=api.title_movement.squareFormationTable and api.title_movement.squareFormationTable(api)
    if not tableData then return fail("proofread square formation table missing") end
    local shift=6
    for _,m in ipairs(modifiers) do shift=shift+m.value end
    local checked=api.opportunity.squareTable({nationality=nationality,distance=nearest,dice=spec.dice,
        dice_shift=shift,table=tableData})
    if checked.status~="result" then return fail("grand square formation roll unresolved",checked) end
    if checked.outcome=="pgd" then
        local result={status="pgd_pending",outcome="pgd",pgd=true,progress=copy(progress),checked=checked,
            dice_shift=shift,modifiers=copy(modifiers),formed=false,disordered=false,nationality=nationality,
            distance=nearest,los_rider=spec.los_rider,stack=copy(infantry),evidence=spec.evidence,
            occupied_hexes=copy(targetCells),multi_hex=targetMulti}
        local receipt={kind="grand_square_formation_pgd",request=request,result=result,expected=expected,
            position_snapshot=copy(panel.adapter.positions)}
        local action=panel.session.newAction({id=pendingId,step="grand_square_formation_pgd",side=target.side,
            options={{id="apply",label="锁定大冲锋方阵 PGD 结果（待溃退处理）"}},rule_commit=receipt,
            effects={units={},log="大冲锋方阵结成 PGD 待处理 "..spec.id.." / "..spec.unit}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=pendingId,result=copy(result),pgd_pending=true,panel=shown}
    end
    if checked.outcome=="square" and targetMulti and not collapseHex then
        return fail("grand square formation multi-hex collapse hex required")
    end
    local patches={}
    for _,guid in ipairs(infantry) do
        if checked.outcome=="square" then
            local patch={guid=guid,formation="square",facing={all_around=true}}
            if guid==spec.unit and targetMulti then
                patch.hex=collapseHex;patch.cells={collapseHex};patch.multi_hex=false
            end
            patches[#patches+1]=patch
        else
            patches[#patches+1]={guid=guid,state="disorder"}
        end
    end
    local result={status=checked.outcome=="square" and "formed" or "disordered",outcome=checked.outcome,
        progress=progress,checked=checked,dice_shift=shift,modifiers=modifiers,formed=checked.formed,
        disordered=checked.disordered,nationality=nationality,distance=nearest,los_rider=spec.los_rider,
        stack=copy(infantry),evidence=spec.evidence,occupied_hexes=copy(targetCells),multi_hex=targetMulti,
        collapse_hex=checked.outcome=="square" and targetMulti and collapseHex or nil}
    local receipt={kind="grand_square_formation",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions)}
    if checked.outcome=="square" and targetMulti and collapseHex~=target.hex then
        receipt.position_moves={[spec.unit]={from=target.hex,to=collapseHex}}
    end
    local label=checked.outcome=="square" and "方阵结成" or "方阵结成失败，原地混乱"
    local action=panel.session.newAction({id=id,step="grand_square_formation",side=target.side,
        options={{id="apply",label="落实大冲锋方阵结成："..label}},rule_commit=receipt,
        effects={units=patches,log="大冲锋方阵结成 "..spec.id.." / "..spec.unit.."："..label}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- 19.7.2: infantry in march column or skirmish may instead attempt to form a
-- reformed square. All 19.7 limits apply, so the attempt is once per grand
-- charge per stack and uses the same movement window and nearest-charger LOS
-- certification. One morale test is made for the stack; distance and road
-- column modifiers come from the proofread table, and 12.8.5's march-column
-- morale modifier is applied by the core morale resolver. A single infantry
-- unit occupying multiple hexes collapses into any chosen occupied hex on a
-- successful formation (the table note); multi-hex stacks, mixed-morale stacks
-- and other morale modifiers still need dedicated resolvers and are explicitly
-- blocked. PGD locks the roll as a pending outcome, just like 19.7.1, so it can
-- never be rerolled.
function M.presentGrandReformedSquare(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.sequence)~="number"
        or spec.sequence%1~=0 or spec.sequence<1 or not token(spec.unit) or type(spec.dice)~="number"
        or spec.los~=true or not token(spec.los_rider) or spec.context_reviewed~=true
        or not token(spec.evidence) or spec.collapse_hex~=nil and not token(spec.collapse_hex) then
        return fail("reviewed grand reformed square attempt required")
    end
    local d,latest,n=grandLatest(panel,spec.id)
    if not d then return fail("grand charge declaration required") end
    local unit=panel:unitState(spec.unit)
    if not unit or unit.side==d.result.side or panel:resolvePlayerSide(player,{})~=unit.side then
        return fail("wrong grand reformed square defending player")
    end
    local id=grandKey(spec.id,"reformed-square-formation-"..spec.unit)
    local pendingId=grandKey(spec.id,"square-formation-pgd-"..spec.sequence)
    local prior=panel.ruleReceipts[id] or panel.ruleReceipts[pendingId]
    local stackHex=unit.hex
    if type(prior)=="table" and type(prior.request)=="table" and prior.request.id==spec.id
        and prior.request.unit==spec.unit and token(prior.request.stack_hex) then
        stackHex=prior.request.stack_hex
    end
    local request={id=spec.id,sequence=spec.sequence,unit=spec.unit,stack_hex=stackHex,
        mode="reformed_square",collapse_hex=spec.collapse_hex,dice=spec.dice,los=true,los_rider=spec.los_rider,
        context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,unit.side);if duplicate then return duplicate end
    duplicate=existing(panel,pendingId,request,player,unit.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_movement" or spec.sequence~=n then
        return fail("grand reformed square not pending during movement",status)
    end
    local expected=board(panel);local progress=status.result and copy(status.result.progress)
    if not expected or type(progress)~="table" then return fail("grand reformed square board unavailable") end
    local target=expected[spec.unit]
    if not target or (target.arm or target.kind)~="infantry" or target.state~="good"
        or (target.formation~="march_column" and target.formation~="skirmish")
        or target.removed or not target.hex or type(target.strength)~="number" or target.strength<=0 then
        return fail("grand reformed square infantry march column or skirmish required")
    end
    local targetMulti,targetCells=grandSquareMulti(target)
    if target.formation=="skirmish" and targetMulti then
        return fail("grand reformed square skirmish multi-hex state requires resolver")
    end
    local collapseHex,why=grandSquareCollapseHex(target,targetCells,targetMulti,spec.collapse_hex)
    if why then return fail(why) end
    local shared=grandSquareSharedCell(expected,spec.unit,targetCells)
    if shared then return fail("grand reformed square shared occupied hex requires resolver",shared) end
    if target.morale==nil then return fail("grand reformed square morale value missing") end
    for _,r in pairs(panel.ruleReceipts) do
        if type(r)=="table" and r.kind=="grand_square_formation" and r.request
            and r.request.id==spec.id and r.request.stack_hex==target.hex then
            return fail("grand square formation already attempted by stack")
        end
    end
    local infantry,totalStrength={},0
    for other,u in pairs(expected) do
        if u.hex==target.hex and not u.removed then
            local arm=u.arm or u.kind
            if u.side~=target.side then return fail("grand reformed square mixed enemy hex")
            elseif arm=="infantry" then
                local otherMulti=u.multi_hex or (type(u.cells)=="table" and #u.cells>1)
                if u.state~="good" or u.formation~=target.formation
                    or (other~=spec.unit and otherMulti)
                    or type(u.strength)~="number" or u.strength<=0 then
                    return fail("grand reformed square stack infantry state requires resolver",other)
                end
                if u.morale~=target.morale then
                    return fail("grand reformed square mixed morale stack requires resolver",other)
                end
                infantry[#infantry+1]=other;totalStrength=totalStrength+u.strength
            elseif arm=="artillery" then
                if u.artillery_state=="limbered" or u.formation=="limbered" then
                    return fail("limbered artillery stacked with square attempt prohibited")
                end
            else
                return fail("grand reformed square leader or stack composition requires resolver",other)
            end
        end
    end
    if targetMulti and #infantry>1 then
        return fail("grand reformed square multi-hex stack requires resolver")
    end
    if #infantry>1 and target.formation=="march_column" then
        return fail("grand reformed square road column stack requires resolver")
    end
    if totalStrength<3 then return fail("grand reformed square requires three infantry points") end
    local nearest=nil
    for guid in pairs(progress.active) do
        local rider=expected[guid]
        if rider and not rider.removed and rider.hex then
            local dist=grandSquareUnitDistance(panel,target,rider.hex)
            if dist and dist>=1 and dist<=4 and (not nearest or dist<nearest) then
                nearest=dist
            end
        end
    end
    if not nearest then return fail("no active grand charge cavalry within four hexes") end
    local losRider=expected[spec.los_rider]
    if not losRider or not progress.active[spec.los_rider]
        or grandSquareUnitDistance(panel,target,losRider.hex)~=nearest then
        return fail("reviewed square formation LOS rider must be a nearest active charger")
    end
    local tableData=api.title_movement.reformedSquareTable and api.title_movement.reformedSquareTable(api)
    if not tableData then return fail("proofread reformed square table missing") end
    local stack={}
    for _,guid in ipairs(infantry) do
        local u=expected[guid]
        stack[#stack+1]={id=guid,morale=u.morale,state=u.state,formation=u.formation,
            road_column_hexes=u.formation=="march_column" and #grandSquareCells(u) or 0}
    end
    local checked=api.opportunity.reformedSquare({event_id="grand_reformed_square:"..spec.id..":"..spec.sequence..":"..spec.unit,
        cause="reformed_square",distance=nearest,dice=spec.dice,stack=stack,table=tableData})
    if checked.status~="result" then return fail("grand reformed square morale roll unresolved",checked) end
    if checked.mixed then return fail("grand reformed square mixed result requires resolver",checked) end
    local outcome=checked.outcomes[1] and checked.outcomes[1].outcome
    if outcome~="square" and outcome~="disorder" and outcome~="pgd" then
        return fail("grand reformed square result unknown",checked)
    end
    if outcome=="pgd" then
        local result={status="pgd_pending",outcome="pgd",mode="reformed_square",pgd=true,progress=copy(progress),
            checked=checked,formed=false,disordered=false,formation=target.formation,
            distance=nearest,los_rider=spec.los_rider,stack=copy(infantry),evidence=spec.evidence,
            occupied_hexes=copy(targetCells),multi_hex=targetMulti}
        local receipt={kind="grand_square_formation_pgd",request=request,result=result,expected=expected,
            position_snapshot=copy(panel.adapter.positions)}
        local action=panel.session.newAction({id=pendingId,step="grand_square_formation_pgd",side=target.side,
            options={{id="apply",label="锁定大冲锋方阵 PGD 结果（待溃退处理）"}},rule_commit=receipt,
            effects={units={},log="大冲锋重整方阵 PGD 待处理 "..spec.id.." / "..spec.unit}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=pendingId,result=copy(result),pgd_pending=true,panel=shown}
    end
    if outcome=="square" and targetMulti and not collapseHex then
        return fail("grand reformed square multi-hex collapse hex required")
    end
    local patches={}
    for _,guid in ipairs(infantry) do
        if outcome=="square" then
            local patch={guid=guid,formation="square",facing={all_around=true}}
            if guid==spec.unit and targetMulti then
                patch.hex=collapseHex;patch.cells={collapseHex};patch.multi_hex=false
            end
            patches[#patches+1]=patch
        else
            patches[#patches+1]={guid=guid,state="disorder"}
        end
    end
    local result={status=outcome=="square" and "formed" or "disordered",outcome=outcome,mode="reformed_square",
        progress=progress,checked=checked,formed=outcome=="square",disordered=outcome=="disorder",
        formation=target.formation,distance=nearest,los_rider=spec.los_rider,stack=copy(infantry),
        evidence=spec.evidence,occupied_hexes=copy(targetCells),multi_hex=targetMulti,
        collapse_hex=outcome=="square" and targetMulti and collapseHex or nil}
    local receipt={kind="grand_square_formation",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions)}
    if outcome=="square" and targetMulti and collapseHex~=target.hex then
        receipt.position_moves={[spec.unit]={from=target.hex,to=collapseHex}}
    end
    local label=outcome=="square" and "重整方阵组成" or "重整方阵失败，原地混乱"
    local action=panel.session.newAction({id=id,step="grand_square_formation",side=target.side,
        options={{id="apply",label="落实大冲锋重整方阵："..label}},rule_commit=receipt,
        effects={units=patches,log="大冲锋重整方阵 "..spec.id.." / "..spec.unit.."："..label}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- The defending player makes the first actual square opportunity decision.
-- A shot uses the verified square value /3, real half opportunity power,
-- real cavalry defense and combat chart; no caller-provided result.
function M.presentGrandChargeSquareReaction(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or not token(spec.rider) or not token(spec.target)
        or type(spec.sequence)~="number" or type(spec.fire)~="boolean" or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed grand square first opportunity decision required") end
    local d,latest,n=grandLatest(panel,spec.id)
    if not d then return fail("grand charge declaration required") end
    local target=panel:unitState(spec.target)
    if not target or panel:resolvePlayerSide(player,{})~=target.side or target.side==d.result.side then return fail("wrong grand square defending player") end
    local flank=spec.parallel==true
    local key0=grandKey(spec.id,"square-window-"..spec.sequence..(flank and ":flank:"..spec.rider or ""))
    local request={id=spec.id,sequence=spec.sequence,rider=spec.rider,target=spec.target,fire=spec.fire,dice=spec.dice,
        context_reviewed=true,evidence=spec.evidence}
    if flank then request.parallel=true;request.morale_dice=spec.morale_dice end
    local duplicate=existing(panel,key0,request,player,target.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_movement" or spec.sequence~=n then return fail("grand square window not pending",status) end
    local activation=grandActivation(api,spec.command_state,d.request.activation.mu_id,d.result.side,d.request.participants,d.request.leader)
    if not equal(activation,d.request.activation) then return fail("grand square active MU changed") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local window,why
    if flank then
        local first=panel.ruleReceipts[grandKey(spec.id,"square-window-"..n)]
        local prior=latest.result.progress.square_overruns or {}
        local casualty=latest.result.progress.square_casualty
        local crossing=first and first.result.window or prior[spec.target] or casualty
        local st=panel:unitState(spec.rider)
        if not crossing or crossing.target~=spec.target or crossing.rider==spec.rider
            or not latest.result.progress.active[spec.rider] or not eligibleRider(st)
            or target.formation~="square" or not panel.adapter.coords.adjacent(st.hex,target.hex,panel.adapter.grid)
            then return fail("parallel square opportunity not available") end
        local to=panel.adapter.coords.neighbor(st.hex,d.request.direction,panel.adapter.grid)
        if not to or to==target.hex then return fail("parallel square movement missing") end
        local entry=api.title_movement.grandChargeEntry(api,map,st,st.hex,to)
        if not entry.ok or entry.blocked or entry.cost>latest.result.progress.remaining[spec.rider] then
            return fail("parallel square movement not verified")
        end
        window={rider=spec.rider,target=spec.target,from=st.hex,to=to}
    else
        window,why=grandSquareInfo(api,panel,d,latest,map,spec.rider)
    end
    if not window or window.target~=spec.target then return fail(why or "grand square target changed") end
    local expected=board(panel);local rider=expected[spec.rider]
    local result={status="declined",progress=copy(latest.result.progress),window=window,remaining=rider.strength,morale_required=false,losses=0}
    local patches={}
    if spec.fire then
        local value=api.title_fire_tables.grandSquareFire(api,target)
        local defense=api.title_fire_tables.cavalryDefense(api,rider,map.terrain(rider.hex))
        if not value.ok or not defense.ok then return fail("grand square actual fire or cavalry defense missing") end
        local power=api.artillery.opportunityFire({attackers={{unit=spec.target,kind="infantry",base_firepower=value.value}},adjacent=true})
        if power.status~="ok" then return fail("grand square opportunity power unresolved",power) end
        local shot=api.fire.resolve({firepower=power.effective_value,defense=defense.defense,column_shift=power.column_shift,dice=spec.dice,table=value.combat})
        if shot.status~="result" and shot.status~="no_loss" then return fail("grand square actual fire unresolved",shot) end
        local loss=shot.effects and shot.effects.losses
        if type(loss)~="number" or loss%1~=0 or loss<0 then return fail("grand square actual losses missing") end
        local allocated=api.casualty.allocate({event=key0,cause="fire_combat",losses=loss,
            stack={{id=spec.rider,kind="cavalry",strength=rider.strength,base=rider.base,echelon=rider.echelon,capabilities=rider.capabilities}}})
        if allocated.status~="ok" or allocated.unallocated~=0 then return fail("grand square casualty allocation unresolved",allocated) end
        local remaining=rider.strength-loss
        result.status="fired";result.square=value.value;result.power=power;result.defense=defense.defense
        result.shot=shot;result.losses=loss;result.allocation=allocated;result.remaining=remaining
        result.morale_required=allocated.morale.required==true and remaining>0
        result.eliminated_guid=remaining==0 and spec.rider or nil
        patches={{guid=spec.rider,strength=remaining},{guid=spec.target,first_fire_used=true}}
        if remaining==0 then
            patches[1].charge_active=false;patches[1].charge_contact=false
            -- Other lanes resume after physical removal.
            -- No entry or melee is possible; require its actual removal.
            result.progress.active[spec.rider]=nil
            result.progress.stopped[spec.rider]="square_opportunity_eliminated"
        end
    elseif spec.dice~=nil then return fail("grand square owner decline must not roll") end
    if flank and result.morale_required then
        local event=api.morale.newEvent({id=key0,cause="grand_square_opportunity_fire"})
        local modifier=d.result.leader.morale_check_modifier
        if type(modifier)~="number" or not api.morale.addReason(event,{unit=spec.rider,
            source="special_grand_leader_19_16_2",value=modifier}).ok then return fail("grand leader morale modifier unresolved") end
        local check=api.morale.resolve(event,{dice=spec.morale_dice,stack={{id=spec.rider,morale=rider.morale,state=rider.state}}})
        if check.status~="ok" then return fail("parallel square casualty morale roll required") end
        result.morale=check
        if check.results[1].outcome~="pass" then
            patches[1].state="disorder"
            result.disorder=true
        end
    end
    local receipt={kind=flank and "grand_square_flank" or "grand_square_window",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=key0,step="grand_square_window",side=target.side,
        options={{id="apply",label=spec.fire and "落实方阵机会射击" or "确认方阵放弃机会射击"}},
        rule_commit=receipt,effects={units=patches,log="大冲锋方阵首次机会 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=key0,result=copy(result),panel=shown}
end

function M.presentGrandChargeSquareMorale(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.sequence)~="number"
        or spec.context_reviewed~=true or not token(spec.evidence) or not list(spec.modifiers) or #spec.modifiers~=0 then
        return fail("reviewed grand square casualty morale required") end
    local d,latest,n=grandLatest(panel,spec.id)
    if not d or panel:resolvePlayerSide(player,{})~=d.result.side then return fail("wrong grand square morale player") end
    local key0=grandKey(spec.id,"square-morale-"..spec.sequence)
    local request={id=spec.id,sequence=spec.sequence,dice=spec.dice,context_reviewed=true,evidence=spec.evidence,modifiers={}}
    local duplicate=existing(panel,key0,request,player,d.result.side);if duplicate then return duplicate end
    local shot=panel.ruleReceipts[grandKey(spec.id,"square-window-"..n)]
    local status=M.grandChargeStatus(api,panel,spec.id)
    if spec.sequence~=n or not status.ok or status.stage~="grand_square_morale_pending" or not shot then return fail("actual grand square shot morale not pending",status) end
    local expected=board(panel);local guid=shot.result.window.rider;local rider=expected[guid]
    if not eligibleRider(rider) or rider.strength~=shot.result.remaining then return fail("actual grand square casualty snapshot changed") end
    local event=api.morale.newEvent({id=key0,cause="grand_square_opportunity_fire"})
    local modifier=d.result.leader.morale_check_modifier
    if type(modifier)~="number" or not api.morale.addReason(event,{unit=guid,source="special_grand_leader_19_16_2",value=modifier}).ok then return fail("grand leader morale modifier unresolved") end
    local checked=api.morale.resolve(event,{dice=spec.dice,stack={{id=guid,morale=rider.morale,state=rider.state}}})
    if checked.status~="ok" then return fail("grand square casualty morale unresolved",checked) end
    local passed=checked.results[1].outcome=="pass"
    local result={status="ok",progress=copy(shot.result.progress),window=copy(shot.result.window),passed=passed,
        checked=checked,leader_modifier=modifier}
    if not passed then
        -- 12.11.2 and 13.1.1.1 halve remaining MP, rounding halves up.
        -- First implement the exact affordable entry and mandatory exit
        -- under 19.7.4; never fake a pass or leave a rider inside a square.
        local before=result.progress.remaining[guid]
        result.remaining_before_disorder=before
        result.progress.remaining[guid]=math.floor(before/2+0.5)
        result.disorder_crossing=result.progress.remaining[guid]==result.window.entry_cost+result.window.exit_cost
    end
    local receipt={kind="grand_square_morale",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=key0,step="grand_square_morale",side=d.result.side,
        options={{id="apply",label=passed and "方阵机会射击士气通过" or result.disorder_crossing and "方阵机会射击士气失败，剩余MP减半继续碾越" or "方阵机会射击士气失败，等待特殊混乱碾越"}},
        rule_commit=receipt,effects={units=passed and {} or {{guid=guid,state="disorder"}},log="大冲锋方阵伤亡士气 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=key0,result=copy(result),panel=shown}
end

-- 19.16.7 / 19.17.2. A successful countercharge joins the synchronous
-- movement ledger. The defender never supplies MP, a result or a destination.
local function grandReactionPlan(api,panel,d,progress,map,units,enemy,guid)
    local src,rider=units[enemy],units[guid]
    if not src or not rider or not progress.active[guid] or src.side==rider.side or not single(panel,enemy,src)
        or src.state~="good" or src.charge_flipped or src.charge_active or src.charge_contact or src.charge_targeted
        or src.in_assault or src.multi_hex or not map or (src.arm or src.kind)~="cavalry" then return nil,"grand reaction participants unavailable" end
    local coords,grid=panel.adapter.coords,panel.adapter.grid
    local distance=coords.route(src.hex,rider.hex,grid)
    if not distance.ok or distance.steps<2 then return nil,"grand reaction needs space" end
    for other in pairs(progress.active) do
        local otherDistance=coords.route(src.hex,units[other].hex,grid)
        if not otherDistance.ok or otherDistance.steps<distance.steps then return nil,"nearest charging part must accept" end
    end
    local gap=distance.steps-1
    local count=math.floor(gap/2)
    local path={rider.hex}
    local function free(hex)
        if not hex or map.exists and not map.exists(hex) then return false end
        for _,u in pairs(units) do if u.hex==hex then return false end end
        return true
    end
    for k=1,gap-count do
        path[k+1]=coords.neighbor(path[k],d.request.direction,grid)
        if not free(path[k+1]) then return nil,"grand reaction approach occupied" end
    end
    -- 19.17.2: keep the group on its declared lane. Search the defender's
    -- actual front for a shortest clear approach, then face the contact.
    local meeting=path[#path]
    local dirs={"E","SE","SW","W","NW","NE"}
    local function approach(hex,left,spent)
        local dist=coords.route(hex,meeting,grid)
        if not dist.ok or dist.steps~=left+1 or spent>5 then return false end
        path[gap-count+2+left]=hex
        if left==0 then
            return actualContactDirection(api,panel,{hex=hex,facing=src.facing},{hex=meeting})=="front"
                and api.title_movement.chargeStep(api,map,src,hex,meeting).ok
        end
        local first
        for i,dir in ipairs(dirs) do if dir==d.request.direction then first=(i+2)%6+1 end end
        for k=0,5 do
            local dir=dirs[(first+k-1)%6+1]
            if api.move.edgeRelation(src.facing,dir)=="front" then
            local nextHex=coords.neighbor(hex,dir,grid)
            if free(nextHex) then
                local step=api.title_movement.chargeStep(api,map,src,hex,nextHex)
                if step.ok and approach(nextHex,left-1,spent+step.cost) then return true end
            end
        end end
        return false
    end
    if distance.steps>5 or not approach(src.hex,count,0) then return nil,"grand reaction needs verified opposing fronts" end
    local face
    local opposite=path[gap-count+2]
    if actualContactDirection(api,panel,{hex=meeting,facing=rider.facing},{hex=opposite})~="front" then
        for i,dir in ipairs(dirs) do if coords.neighbor(meeting,dir,grid)==opposite then
            local j=dirs[i%6+1]==d.request.direction and i or (i+4)%6+1
            if dirs[j]~=d.request.direction and dirs[j%6+1]~=d.request.direction then return nil,"grand reaction turn outside forward arc" end
            face={front={dirs[j],dirs[j%6+1]},rear={dirs[(j+2)%6+1],dirs[(j+3)%6+1]},
                flank={dirs[(j+4)%6+1],dirs[(j+1)%6+1]}}
        end end
        if not face then return nil,"grand reaction facing unavailable" end
    end
    local mp,cost=0,0
    local counter,forward={},{}
    for i=1,count do
        local a,b=path[#path-i+1],path[#path-i]
        local edge=api.title_movement.chargeStep(api,map,src,a,b)
        if not edge.ok then return nil,"grand reaction path unverified" end
        mp=mp+edge.cost;counter[i]=b
    end
    for i=1,gap-count do
        local edge=api.title_movement.chargeStep(api,map,rider,path[i],path[i+1])
        if not edge.ok then return nil,"grand accepting path unverified" end
        cost=cost+edge.cost;forward[i]=path[i+1]
    end
    local contact=api.title_movement.chargeStep(api,map,src,counter[count] or src.hex,forward[#forward])
    if not contact.ok or cost>progress.remaining[guid] then return nil,"grand reaction contact unreachable" end
    local rule=api.cavalry.reactionCharge({rider=normalized(enemy,src),
        trigger={kind="charge_move",mover=normalized(guid,rider),zone={hex=rider.hex,depth=distance.steps}},
        contact=false,participant=false,attempt_key=enemy,attempts={},target_reaction_taken=false,
        meeting={distance=gap,rider_moves=count,charger_moves=gap-count,rider_mp=mp,rider_zone_clear=true,
            charger_zone_clear=true,forbidden_terrain_clear=true,stacking_clear=true,both_fronts=true}})
    if rule.status~="ok" then return nil,rule.reason end
    return {enemy=enemy,rider=guid,facing=face,counter=counter,forward=forward,entry_cost=contact.cost,rule=rule,index=1}
end

local function grandReactionKey(id,n,enemy)
    return grandKey(id,"reaction-"..n..":"..enemy)
end

function M.presentGrandReaction(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or not token(spec.enemy) or not token(spec.rider)
        or type(spec.sequence)~="number" or type(spec.attempt)~="boolean" or spec.context_reviewed~=true
        or not token(spec.evidence) then return fail("grand reaction decision required") end
    local d,latest,n=grandLatest(panel,spec.id)
    local enemy=panel:unitState(spec.enemy)
    if not d or not enemy or panel:resolvePlayerSide(player,{})~=enemy.side or enemy.side==d.result.side then
        return fail("wrong grand reaction side")
    end
    local request={id=spec.id,sequence=spec.sequence,enemy=spec.enemy,rider=spec.rider,
        attempt=spec.attempt,dice=spec.dice,evidence=spec.evidence}
    local key0=grandReactionKey(spec.id,spec.sequence,spec.enemy)
    local dup=existing(panel,key0,request,player,enemy.side);if dup then return dup end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_movement" or n~=spec.sequence then return fail("grand reaction window closed") end
    local progress=latest.result.progress
    if (progress.countercharges or {})[spec.enemy] then return fail("grand reaction attempt already spent") end
    local activation=grandActivation(api,spec.command_state,d.request.activation.mu_id,d.result.side,d.request.participants,d.request.leader)
    if not equal(activation,d.request.activation) then return fail("grand reaction MU changed") end
    local expected=board(panel)
    local plan,why=grandReactionPlan(api,panel,d,progress,spec.map or api.newTitleMap(spec.edge_review),expected,spec.enemy,spec.rider)
    if not plan then return fail(why) end
    local result={attempt=spec.attempt,plan=plan,passed=false}
    if spec.attempt then
        for other in pairs(expected) do
            local rec=panel.ruleReceipts[grandReactionKey(spec.id,n,other)]
            local prev=rec and rec.result or (progress.countercharges or {})[other]
            if prev and prev.passed and prev.plan.rider==spec.rider then return fail("grand rider already intercepted") end
        end
        local event=api.morale.newEvent({id=key0,cause="reaction_charge"})
        local checked=api.morale.resolve(event,{dice=spec.dice,stack={{id=spec.enemy,morale=enemy.morale,state=enemy.state}}})
        if checked.status~="ok" then return fail("grand reaction morale required",checked) end
        result.checked=checked;result.passed=checked.results[1].outcome=="pass"
    elseif spec.dice~=nil then return fail("declined reaction must not roll") end
    local receipt={kind="grand_reaction",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=key0,step="grand_reaction",side=enemy.side,rule_commit=receipt,
        options={{id="apply",label=result.passed and "落实反应冲锋" or "继续大冲锋"}},effects={units={},log="反应冲锋 "..spec.enemy}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=key0,result=copy(result),panel=shown}
end

function M.presentGrandChargeStep(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.sequence)~="number" or spec.sequence%1~=0 or spec.sequence<1
        or spec.context_reviewed~=true or not token(spec.evidence) or not list(spec.zones)
        or spec.general_facing~=nil and type(spec.general_facing)~="table"
        or spec.leader_to~=nil and not token(spec.leader_to)
        or spec.shared_contacts~=nil and type(spec.shared_contacts)~="table"
        or spec.bypass~=nil and type(spec.bypass)~="table" then return fail("reviewed grand charge step required") end
    local d,latest,n=grandLatest(panel,spec.id)
    if not d then return fail("grand charge declaration required") end
    local side=d.result.side
    if panel:resolvePlayerSide(player,{})~=side then return fail("wrong grand charge player") end
    local activation=grandActivation(api,spec.command_state,d.request.activation.mu_id,side,d.request.participants,d.request.leader)
    if not equal(activation,d.request.activation) then return fail("grand charge active MU changed") end
    local id=grandKey(spec.id,"step-"..spec.sequence)
    local request={id=spec.id,sequence=spec.sequence,activation=activation,zones=copy(spec.zones),general_facing=copy(spec.general_facing or {}),leader_to=spec.leader_to,bypass=copy(spec.bypass or {}),shared_contacts=copy(spec.shared_contacts),capacity_dice=copy(spec.capacity_dice),context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_movement" or spec.sequence~=n then return fail("grand charge step not pending",status) end
    local expected=board(panel);local progress=copy(latest.result.progress)
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if not map or type(map.terrain)~="function" or type(map.crossing)~="function" then return fail("grand charge verified map required") end
    local squareWindow=panel.ruleReceipts[grandKey(spec.id,"square-window-"..n)]
    local squareMorale=panel.ruleReceipts[grandKey(spec.id,"square-morale-"..n)]
    if squareMorale and squareMorale.result.disorder_crossing then progress=copy(squareMorale.result.progress) end
    if squareWindow and squareWindow.result.eliminated_guid then
        progress=copy(squareWindow.result.progress)
        progress.square_casualty={guid=squareWindow.result.eliminated_guid,sequence=n,target=squareWindow.result.window.target}
    elseif squareWindow then
        local actual,why=grandSquareInfo(api,panel,d,latest,map,squareWindow.result.window.rider,squareMorale)
        if not actual or not equal(actual,squareWindow.result.window) then return fail(why or "grand square verified firing window changed") end
    end
    for _,guid in ipairs(d.request.participants) do
        local shot=panel.ruleReceipts[grandKey(spec.id,"square-window-"..n..":flank:"..guid)]
        if shot and shot.result.eliminated_guid then
            if not status.removed_guids or not status.removed_guids[guid] then return fail("parallel removal pending") end
            progress.flank_removed=progress.flank_removed or {}
            progress.flank_removed[guid]=true
            progress.active[guid]=nil;progress.stopped[guid]="square_opportunity_eliminated"
        elseif shot and shot.result.disorder then
            progress.flank_disorder=progress.flank_disorder or {}
            progress.flank_disorder[guid]=true
            progress.remaining[guid]=math.floor(progress.remaining[guid]/2+0.5)
        end
    end
    local anchor=d.request.leader_stack
    local leader=expected[d.request.leader]
    local moving,contacts,patches,moves,targets={}, {},{}, {},{}
    local blockedBy,bypassUsed,squareBlocked={},{},{}
    local function sameSideAdjacent(x,y)return x==y or panel.adapter.coords.adjacent(x,y,panel.adapter.grid) end
    for _,guid in ipairs(d.request.participants) do if progress.active[guid] then
        local st=expected[guid]
        local inside
        for _,window in pairs(progress.square_overruns or {}) do if window.rider==guid and not window.exited then inside=window end end
        local disorderCrossing=squareMorale and squareMorale.result.disorder_crossing and squareMorale.result.window.rider==guid
            or inside and inside.disorder_crossing==true or progress.flank_disorder and progress.flank_disorder[guid]
        if not eligibleRider(st,disorderCrossing) or disorderCrossing and st.state~="disorder" or not st.charge_active or st.charge_contact or st.multi_hex
            or not sameSideAdjacent(st.hex,leader.hex) or api.move.edgeRelation(st.facing,d.request.direction)~="front" then
            return fail("grand moving participant changed",guid)
        end
        local to=panel.adapter.coords.neighbor(st.hex,d.request.direction,panel.adapter.grid)
        -- A second front edge may contact the same enemy. No sidestep,
        -- original lane occupied, intervening bypass or longer path allowed.
        local shared=(spec.shared_contacts or {})[guid]
        if shared then
            local enemy=expected[shared]
            local route=enemy and panel.adapter.coords.route(d.result.origins[guid],enemy.hex,panel.adapter.grid)
            if inside or progress.bypasses and progress.bypasses[guid] or not route or not route.ok
                or route.steps~=progress.steps+1 or enemy.side==side or enemy.formation=="square"
                or actualContactDirection(api,panel,st,enemy)~="front" then
                return fail("unverified shared grand contact",guid)
            end
            for _,u in pairs(expected) do if u.hex==to then return fail("shared contact cannot bypass occupant") end end
            to=enemy.hex
        end
        if inside then
            if st.hex~=inside.hex or to~=inside.rear or (map.exists and not map.exists(to)) then return fail("grand square mandatory rear exit changed",guid) end
            for other,u in pairs(expected) do if other~=guid and u.hex==to then return fail("grand square mandatory rear exit occupied",guid) end end
            local verified=api.title_movement.chargeStep(api,map,st,st.hex,to)
            if not verified.ok or verified.cost~=inside.exit_cost or verified.cost>progress.remaining[guid] then
                return fail("grand square mandatory rear exit cost changed",guid)
            end
        end
        if not to then
            progress.active[guid]=nil;progress.stopped[guid]="board_edge"
        elseif map.exists and not map.exists(to) then
            return fail("grand charge map cell unverified",to)
        else
            local enemy,friend
            for other,u in pairs(expected) do if other~=d.request.leader and u.hex==to then
                if u.side==side then friend=other
                elseif enemy or not grandCombatant(u) then return fail("grand charge complex target stack pending",to)
                else enemy=other end
            end end
            if friend then
                if enemy then return fail("grand charge mixed occupied hex requires resolver",to) end
                blockedBy[guid]=friend
            elseif enemy then
                local target=expected[enemy]
                local cavalry=(target.arm or target.kind)=="cavalry" and target.formation=="line"
                    and not target.charge_active and not target.charge_contact and not target.multi_hex
                if not cavalry and (target.arm or target.kind)~="infantry" or target.state~="good" or target.formation~="line" and target.formation~="column" and target.formation~="square" then
                    return fail("grand charge special target contact pending",enemy)
                end
                local eligible=false
                for _,p in ipairs(d.result.potential_targets) do if (p.rider==guid or shared==enemy or progress.bypasses and progress.bypasses[guid]) and p.target==enemy and p.hex==to then eligible=true end end
                if not eligible then return fail("grand charge contact beyond verified original zone",enemy) end
                local edge=api.title_movement.chargeStep(api,map,st,st.hex,to)
                if not edge.ok then return fail("grand charge contact edge or terrain unverified",edge) end
                if shared and (edge.cost>progress.remaining[guid] or
                    st.printed_movement-progress.remaining[guid]+edge.cost>d.result.zone_mp) then
                    return fail("shared contact exceeds grand zone")
                end
                if target.charge_targeted then
                    local same=false;for _,g in pairs(progress.contacts) do if g.target==enemy then same=true end end
                    if not same then return fail("grand charge target already committed elsewhere",enemy) end
                end
                if target.formation=="square" then
                    -- 19.16.6.1: do not equate every square with contact.
                    -- Prove the hex behind is actually blocked before using
                    -- the same original-front bypass check as a stopped part.
                    local behind=panel.adapter.coords.neighbor(to,d.request.direction,panel.adapter.grid)
                    local reason,blocker
                    if not behind then reason="board_edge"
                    elseif map.exists and not map.exists(behind) then return fail("grand square rear hex not verified",behind)
                    else
                        for other,u in pairs(expected) do
                            if other~=enemy and u.hex==behind and grandCombatant(u) then
                                reason="combat_unit_behind";blocker=other;break
                            end
                        end
                        if not reason then
                            local exit=api.title_movement.grandChargeEntry(api,map,st,to,behind)
                            if not exit.ok then return fail("grand square rear crossing unresolved",exit) end
                            if exit.blocked then reason="prohibited_rear_terrain"
                            elseif exit.general_formation then reason="generic_rear_terrain" end
                        end
                    end
                    if not reason then
                        local window,why=grandSquareInfo(api,panel,d,latest,map,guid,squareMorale)
                        local shot=panel.ruleReceipts[grandKey(spec.id,"square-window-"..n)]
                        if not window then return fail(why,enemy) end
                        if not shot or not equal(window,shot.result.window) then return fail("grand square mandatory overrun opportunity fire pending",enemy) end
                        moving[guid]={from=st.hex,to=to,cost=edge.cost,terrain="Clear",square_enter=window,disorder_crossing=disorderCrossing==true}
                    else
                        blockedBy[guid]=enemy
                        squareBlocked[guid]={target=enemy,from=st.hex,target_hex=to,rear_hex=behind,
                            square_blocked=true,block_reason=reason,rear_combatant=blocker,entry_cost=edge.cost,rule="19.16.6.1"}
                    end
                else contacts[guid]={target=enemy,from=st.hex,target_hex=to,entry_cost=edge.cost,cavalry=cavalry or nil} end
            else
                local cost=api.title_movement.grandChargeEntry(api,map,st,st.hex,to)
                if not cost.ok then return fail("grand charge terrain/edge unresolved; do not treat as a legal stop",cost) end
                if cost.blocked then
                    progress.active[guid]=nil;progress.stopped[guid]="prohibited_terrain"
                    progress.blocked=progress.blocked or {};progress.blocked[guid]={hex=to,terrain=cost.terrain,entry=cost.entry}
                elseif cost.cost>progress.remaining[guid] then progress.active[guid]=nil;progress.stopped[guid]="insufficient_mp"
                else
                    if inside and (st.hex~=inside.hex or to~=inside.rear or cost.cost~=inside.exit_cost or cost.general_formation) then
                        return fail("grand square mandatory exit changed",guid)
                    end
                    moving[guid]={from=st.hex,to=to,cost=cost.cost,general=cost.general_formation==true,terrain=cost.terrain,square_exit=inside}
                end
            end
        end
    end end
    -- 19.16.4.4: resolve direct stops first, then let a following
    -- component go around the actual stopped member in an original front
    -- direction. No facing change, unrelated friendly stack or jumping.
    for _,guid in ipairs(d.request.participants) do if blockedBy[guid] then
        local blocker=blockedBy[guid]
        if not squareBlocked[guid] and not d.result.origins[blocker] then return fail("grand charge blocked by unrelated friendly unit",blocker) end
        if not squareBlocked[guid] and progress.active[blocker] and not contacts[blocker] then
            return fail("grand charge advancing friendly lane requires separate simultaneous occupancy resolver",blocker)
        end
        local st=expected[guid]
        local options,uncertain={},false
        for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
            if dir~=d.request.direction and api.move.edgeRelation(st.facing,dir)=="front" then
                local dest=panel.adapter.coords.neighbor(st.hex,dir,panel.adapter.grid)
                if dest then
                    if map.exists and not map.exists(dest) then uncertain=true
                    else
                        local occupied=false
                        for other,u in pairs(expected) do
                            if other~=d.request.leader and u.hex==dest then occupied=true end
                        end
                        if not occupied then
                            local entry=api.title_movement.grandChargeEntry(api,map,st,st.hex,dest)
                            if not entry.ok then uncertain=true
                            elseif not entry.blocked and entry.cost<=progress.remaining[guid] then
                                options[dir]={from=st.hex,to=dest,cost=entry.cost,general=entry.general_formation==true,
                                    terrain=entry.terrain,bypass=dir,blocker=blocker}
                            end
                        end
                    end
                end
            end
        end
        local chosen=(spec.bypass or {})[guid]
        if chosen~=nil then
            if not token(chosen) or not options[chosen] then return fail("grand bypass must choose a verified free original front",guid) end
            moving[guid]=options[chosen];bypassUsed[guid]=true
        elseif next(options) then
            return fail("choose verified grand charge bypass direction",options)
        elseif uncertain then return fail("grand bypass alternate edge or terrain unverified",guid)
        elseif squareBlocked[guid] then contacts[guid]=squareBlocked[guid]
        else
            progress.active[guid]=nil;progress.stopped[guid]="no_legal_bypass"
            progress.blocked=progress.blocked or {};progress.blocked[guid]={hex=expected[blocker].hex,blocked_by=blocker}
        end
    end end
    for guid in pairs(spec.bypass or {}) do if not bypassUsed[guid] then return fail("extra grand bypass choice",guid) end end
    for guid,enemy in pairs(spec.shared_contacts or {}) do
        local primary
        for other,c in pairs(contacts) do
            if c.target==enemy and not spec.shared_contacts[other] then primary=other end
        end
        if not primary or not contacts[guid] or contacts[guid].target~=enemy
            or actualContactDirection(api,panel,expected[enemy],expected[guid])~=
               actualContactDirection(api,panel,expected[enemy],expected[primary]) then
            return fail("shared contact requires simultaneous matching edge",guid)
        end
        contacts[guid].shared=true
    end
    local destinations,loads={},{}
    for guid,m in pairs(moving) do
        loads[m.to]=(loads[m.to] or 0)+expected[guid].strength
        local prior=destinations[m.to]
        if prior then
            local cap=api.title_movement.grandLineCapacity(api,map,m.to)
            if m.from~=moving[prior].from or d.result.origins[guid]~=d.result.origins[prior]
                or m.general or m.square_enter or not cap.ok or loads[m.to]>cap.max_points then
                return fail("grand simultaneous destination collision",m.to)
            end
        end
        destinations[m.to]=guid
    end
    -- A synchronous advancing group pays the highest actual entering cost.
    -- A slower part unable to pay that step drops out, never gets free MP.
    local max
    repeat
        max=0;for _,m in pairs(moving) do max=math.max(max,m.cost) end
        local dropped=false
        for guid,m in pairs(moving) do
            if m.square_enter and progress.remaining[guid]<max+m.square_enter.exit_cost
                or m.square_exit and progress.remaining[guid]<max then
                return fail("grand square group cost prevents mandatory exit",guid)
            end
        end
        for guid in pairs(moving) do if progress.remaining[guid]<max then
            moving[guid]=nil;progress.active[guid]=nil;progress.stopped[guid]="insufficient_group_mp";dropped=true
        end end
        if not dropped then break end
    until false
    -- 12.9.5: use surviving strength *after* first fire. The mandatory
    -- exit clears the transient stack. Never accept a caller's total.
    local capacity
    for guid,m in pairs(moving) do if m.square_enter then
        local w=m.square_enter
        local rider,square=expected[guid],expected[w.target]
        if rider.strength+square.strength>w.capacity then
            local chart=api.stacking.violationResult({table=api.table("anxxx.stacking_violation"),
                states={rider.state,square.state},passive_movement=true})
            if chart.status~="ok" or not chart.all_units_morale_check or chart.effect~="transfer" then
                return fail("grand square violation table unresolved",chart)
            end
            if type(spec.capacity_dice)~="table" then return fail("grand square requires both capacity morale checks",{rider=guid,square=w.target}) end
            capacity={checks={},total=rider.strength+square.strength,limit=w.capacity,chart=chart}
            for _,unit in ipairs({guid,w.target}) do
                local u=expected[unit]
                local event=api.morale.newEvent({id=id..":capacity:"..unit,cause="stacking_violation"})
                local mod=unit==guid and d.result.leader.morale_check_modifier or 6
                if not api.morale.addReason(event,{unit=unit,source=unit==guid and "special_grand_leader_19_16_2" or "square_morale",value=mod}).ok then
                    return fail("grand square capacity modifier unavailable")
                end
                local check=api.morale.resolve(event,{dice=spec.capacity_dice[unit],stack={{id=unit,morale=u.morale,state=u.state}}})
                if check.status~="ok" then return fail("grand capacity morale missing",unit) end
                capacity.checks[unit]=check
                if check.results[1].outcome=="fail" then
                    if unit==guid then
                        if u.state=="disorder" then
                            progress.pending_rout={guid=guid,square=w.target}
                        else
                            m.disorder_crossing=true
                            progress.remaining[guid]=max+math.floor((progress.remaining[guid]-max)/2+0.5)
                            if progress.remaining[guid]<w.exit_cost then return fail("grand square insufficient MP for compulsory exit") end
                        end
                    else patches[#patches+1]={guid=unit,state="disorder"} end
                end
            end
        end
    end end
    if spec.capacity_dice~=nil then
        if not capacity then return fail("unexpected capacity dice") end
        for unit in pairs(spec.capacity_dice) do if not capacity.checks[unit] then return fail("extra capacity roll") end end
    end
    local general={}
    local dirs={"E","SE","SW","W","NW","NE"}
    for guid,m in pairs(moving) do if m.general then
        local edge=(spec.general_facing or {})[guid];local face
        if token(edge) and api.move.edgeRelation(expected[guid].facing,edge)=="front" then
            for i,dir in ipairs(dirs) do if dir==edge then
                local rear=dirs[(i+2)%6+1]
                local fronts={};for _,q in ipairs(dirs) do if q~=rear then fronts[#fronts+1]=q end end
                face={edge=edge,front=fronts,rear={rear}}
            end end
        end
        if not face or api.formation.checkFacing({formation="general",facing=face}).status~="ok" then
            return fail("choose actual general formation facing within original front",guid)
        end
        general[guid]=face
    end end
    for guid in pairs(spec.general_facing or {}) do if not general[guid] then return fail("extra grand general facing choice",guid) end end
    -- 19.16.1/4.4 and 13.1.6: the special officer need not remain
    -- stacked with the original rider after that part stops. An explicit
    -- adjacent officer destination must keep every advancing rider in range.
    local leaderTo=spec.leader_to or (moving[anchor] and moving[anchor].to or leader.hex)
    local leaderCost=0
    if spec.leader_to and not next(moving) then return fail("grand officer redistribution requires advancing riders") end
    if leaderTo~=leader.hex then
        if not sameSideAdjacent(leader.hex,leaderTo) then return fail("grand leader move not adjacent") end
        if spec.leader_to then
            local entry=api.title_movement.grandChargeOfficerStep(api,map,leader.hex,leaderTo)
            if not entry.ok then return fail("grand officer crossing not verified",entry) end
            for guid,u in pairs(expected) do
                if guid~=d.request.leader then
                    local final=moving[guid] and moving[guid].to or u.hex
                    if final==leaderTo and (u.side~=side or not d.result.origins[guid]) then
                        return fail("grand officer destination has unverified occupant",guid)
                    end
                end
            end
            leaderCost=entry.cost
            if type(leaderCost)~="number" or leaderCost<=0 then return fail("proofread grand officer movement cost missing") end
        else leaderCost=max end
        if progress.leader_spent+leaderCost>d.result.leader.printed_movement then return fail("grand special leader movement budget exhausted") end
    end
    local counters,exempt={},{}
    progress.countercharges=progress.countercharges or {}
    for enemy in pairs(expected) do
        local rec=panel.ruleReceipts[grandReactionKey(spec.id,n,enemy)]
        if rec then
            local plan=rec.result.plan
            local fresh=grandReactionPlan(api,panel,d,progress,map,expected,enemy,plan.rider)
            if not fresh or not equal(plan,fresh) then return fail("grand reaction path changed",enemy) end
            if rec.result.attempt then progress.countercharges[enemy]=copy(rec.result) end
            exempt[enemy]=true
        end
    end
    for enemy,result in pairs(progress.countercharges) do
        exempt[enemy]=true
        if result.passed and not result.met then
            local plan=result.plan
            local guid,k=plan.rider,plan.index
            local m=moving[guid]
            if not m or m.to~=plan.forward[k] then return fail("grand charger must accept countercharge",guid) end
            local from=expected[enemy].hex
            local to=plan.counter[k] or from
            if to~=from then
                local edge=api.title_movement.chargeStep(api,map,expected[enemy],from,to)
                if not edge.ok or destinations[to] or to==leaderTo then return fail("grand countercharge lane blocked",enemy) end
                for _,unit in pairs(expected) do if unit.hex==to then return fail("grand countercharge occupied",to) end end
                destinations[to]=enemy
                moves[enemy]={from=from,to=to}
            end
            local met=k==#plan.forward
            local patch={guid=enemy,hex=to,charge_active=true}
            if met then
                if not panel.adapter.coords.adjacent(m.to,to,panel.adapter.grid) then return fail("grand meeting not adjacent") end
                counters[guid]={target=enemy,from=m.to,target_hex=to,entry_cost=plan.entry_cost,reaction=true,
                    reaction_moves=#plan.counter,facing=copy(plan.facing)}
                patch.charge_targeted=true;patch.charge_contact=true
                result.met=true
            end
            patches[#patches+1]=patch
            plan.index=k+1
        end
    end
    for guid,m in pairs(moving) do
        if not sameSideAdjacent(m.to,leaderTo) then return fail("grand leader redistribution required before advance",guid) end
        local st=expected[guid]
        local zones=zoneSources(panel,st,spec.zones)
        if not zones then return fail("grand charge influence source missing or changed") end
        local resolvedSquare=m.square_enter and m.square_enter.target or m.square_exit and m.square_exit.target
        if not resolvedSquare then
            for enemy,window in pairs(progress.square_overruns or {}) do
                if window.rider==guid and window.rear==m.from then resolvedSquare=enemy end
            end
        end
        -- A different lane leaves the adjacent ZOI independently (example 23).
        local crossing=squareWindow and squareWindow.result.window or progress.square_casualty
        for _,w in pairs(progress.square_overruns or {}) do crossing=w end
        if crossing and not resolvedSquare and crossing.rider~=guid
            and panel.adapter.coords.adjacent(m.from,expected[crossing.target].hex,panel.adapter.grid) then
            local flank=panel.ruleReceipts[grandKey(spec.id,"square-window-"..n..":flank:"..guid)]
            if not flank or not equal(flank.result.window,{rider=guid,target=crossing.target,from=m.from,to=m.to}) then
                return fail("parallel square opportunity pending",{parallel=true,rider=guid,target=crossing.target,sequence=n})
            end
            resolvedSquare=crossing.target
        end
        if resolvedSquare or next(exempt) then
            local filtered={}
            for _,zone in ipairs(zones) do if zone.unit.id~=resolvedSquare and not exempt[zone.unit.id] then filtered[#filtered+1]=zone end end
            zones=filtered
        end
        local op=api.opportunity.check({mover=normalized(guid,st),action="leave",from=m.from,to=m.to,zones=zones})
        if op.status~="ok" or op.opportunity_fire or op.opportunity_reactions then return fail("grand charge shared opportunity reaction pending",op) end
        -- Do not allow a player-provided empty zone list to suppress a real
        -- adjacent frontal source or a plausible enemy cavalry reaction.
        for other,u in pairs(expected) do if other~=resolvedSquare and u.side~=side and grandCombatant(u) then
            local distance=panel.adapter.coords.route(u.hex,m.from,panel.adapter.grid)
            if distance.ok and distance.steps>=1 then
                local front=false
                for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do if api.move.edgeRelation(u.facing,dir)=="front" then
                    local near=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
                    local route=near and panel.adapter.coords.route(near,m.from,panel.adapter.grid)
                    if route and route.ok and route.steps==distance.steps-1 then front=true end
                end end
                if distance.steps==1 and (front or u.facing==nil) then return fail("grand charge actual adjacent enemy influence must resolve",other) end
                if (u.arm or u.kind)=="cavalry" and u.state=="good" and u.readiness~="exhausted" and distance.steps>=2 and not exempt[other] and (front or u.facing==nil) then
                    local z=api.cavalry.zone({kind="reaction",unit=normalized(other,u),hexes={{hex=m.from,depth=distance.steps}}})
                    if z.status=="ok" or z.status~="none" and z.reason~="hex_depth_beyond_zone_limit" then return fail("grand charge cavalry reaction must resolve",other) end
                end
            end
        end end
    end
    for _,guid in ipairs(d.request.participants) do
        local c=contacts[guid];local m=moving[guid]
        if c then
            progress.active[guid]=nil;progress.contacts[guid]=c;progress.stopped[guid]="contact"
            patches[#patches+1]={guid=guid,charge_contact=true}
            if not targets[c.target] then patches[#patches+1]={guid=c.target,charge_targeted=true};targets[c.target]=true end
        elseif m then
            progress.remaining[guid]=progress.remaining[guid]-max
            moves[guid]={from=m.from,to=m.to}
            if m.bypass then
                progress.bypasses=progress.bypasses or {};progress.bypasses[guid]=progress.bypasses[guid] or {}
                progress.bypasses[guid][#progress.bypasses[guid]+1]={from=m.from,to=m.to,direction=m.bypass,blocked_by=m.blocker,group_mp=max}
            end
            local patch={guid=guid,hex=m.to}
            if counters[guid] then
                progress.active[guid]=nil;progress.contacts[guid]=counters[guid]
                progress.stopped[guid]="reaction_contact";patch.charge_contact=true;patch.facing=copy(counters[guid].facing)
            end
            if m.square_enter then
                if leaderTo==m.to then return fail("grand leader cannot share enemy square") end
                progress.square_overruns=progress.square_overruns or {}
                progress.square_overruns[m.square_enter.target]=copy(m.square_enter)
                progress.square_overruns[m.square_enter.target].first_window=grandKey(spec.id,"square-window-"..n)
                if m.disorder_crossing then
                    progress.square_overruns[m.square_enter.target].disorder_crossing=true
                    patch.state="disorder"
                    progress.square_overruns[m.square_enter.target].morale_receipt=squareMorale and grandKey(spec.id,"square-morale-"..n) or id
                end
            elseif m.square_exit then
                progress.square_overruns[m.square_exit.target].exited=true
                progress.square_overruns[m.square_exit.target].exit_sequence=n
            end
            if m.general then
                patch.formation="general";patch.facing=general[guid]
                progress.active[guid]=nil;progress.stopped[guid]="generic_formation"
                progress.general_entries=progress.general_entries or {};progress.general_entries[guid]={hex=m.to,terrain=m.terrain,cost=m.cost}
            elseif progress.remaining[guid]==0 then progress.active[guid]=nil;progress.stopped[guid]="mp_used" end
            patches[#patches+1]=patch
        end
    end
    if leaderTo~=leader.hex then
        moves[d.request.leader]={from=leader.hex,to=leaderTo};patches[#patches+1]={guid=d.request.leader,hex=leaderTo}
        progress.leader_spent=progress.leader_spent+leaderCost
    end
    progress.steps=progress.steps+1
    local result={status=grandStage(progress),capacity=capacity,progress=progress,group_mp=max,leader_mp=leaderCost,leader_to=leaderTo,contacts=contacts,moves=copy(moves)}
    local receipt={kind="grand_charge_step",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="grand_charge_step",side=side,options={{id="apply",label="落实大冲锋同步一步"}},
        rule_commit=receipt,effects={units=patches,log="大冲锋推进 "..spec.id.." / "..spec.sequence}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- 19.16.10/11: only after ALL components have finished movement, resolve
-- an isolated formed infantry target once, using the actual contact.
-- Require identical directions and elevation for a shared resistance.
-- A blocked square stands automatically but still checks fire bonuses.
-- 19.6 General Morale Check Chart: charging cavalry on higher ground -3.
-- Title rule 4.47 forbids cavalry charging across a steep slope; a gentle
-- slope contact stays legal and is read from the actual crossed hexside.
-- Clear-terrain-only and stream gates remain explicit.
local function grandResistanceEdge(map,riderHex,targetHex)
    local edge=map.crossing(riderHex,targetHex)
    local terrain=map.terrain(targetHex)
    local attackerTerrain=map.terrain(riderHex)
    if type(edge)~="table" or edge.known~=true or type(edge.slope)~="number"
        or edge.slope<0 or edge.slope>2 or type(edge.stream)~="number" or edge.stream~=0
        or type(terrain)~="table" or terrain.terrain~="Clear"
        or type(attackerTerrain)~="table" or attackerTerrain.terrain~="Clear" then
        return nil,"grand terrain or elevation resistance modifiers pending"
    end
    if edge.slope==2 then return nil,"grand steep slope contact prohibited by 4.47" end
    local higher=false
    if edge.slope==1 then
        if edge.uphill==edge.downhill then return nil,"grand resistance slope direction unverified" end
        higher=edge.downhill==true
    end
    return edge,higher
end
function M.presentGrandChargeResist(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or not token(spec.target)
        or spec.context_reviewed~=true or not token(spec.evidence) or not list(spec.modifiers) then
        return fail("reviewed grand resistance context and modifiers list required")
    end
    local mods={}
    for _,mod in ipairs(spec.modifiers) do
        if type(mod)~="table" or not token(mod.source) or type(mod.value)~="number" or mod.value%1~=0 then
            return fail("grand resistance morale modifier invalid")
        end
        -- 19.16.10: a grand charge ignores the cavalry type forming it.
        if mod.source=="cavalry_type" or mod.source:match("^cavalry_type[:_]") then
            return fail("grand charge resistance ignores cavalry type (19.16.10)")
        end
        mods[#mods+1]={source=mod.source,value=mod.value}
    end
    local d,latest,n=grandLatest(panel,spec.id)
    if not d then return fail("grand charge declaration required") end
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local id=grandBattleKey(spec.id,"resist",spec.target,scope.multi)
    local original=(latest.postExpected or latest.expected)[spec.target]
    if not original or panel:resolvePlayerSide(player,{})~=original.side or original.side==d.result.side then
        return fail("wrong grand charge defender")
    end
    local request={id=spec.id,target=spec.target,dice=spec.dice,defensive_die=spec.defensive_die,
        context_reviewed=true,evidence=spec.evidence,modifiers=copy(mods)}
    local duplicate=existing(panel,id,request,player,original.side)
    if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_melee_pending" or scope.multi and status.current_target~=spec.target then return fail("all grand charge movement must finish before resistance in target order",status) end
    local progress=latest.result.progress
    local g=scope.group
    if not g or g.target~=spec.target then return fail("actual grand charge contact required") end
    local riderGuid,contact=g.rider,progress.contacts[g.rider]
    local expected=board(panel)
    local rider,target=expected[riderGuid],expected[spec.target]
    if contact.reaction or contact.cavalry then
        if spec.dice or spec.defensive_die or #mods>0 or not target or not target.charge_targeted
            or contact.reaction and (not target.charge_active or not target.charge_contact)
            or not rider or not rider.charge_contact or not single(panel,spec.target,target)
            then return fail("cavalry contact cannot roll resistance") end
        local direction=actualContactDirection(api,panel,target,rider)
        if not direction or contact.reaction and direction~="front" then return fail("unverified cavalry front") end
        local result={status="ok",progress=copy(progress),target=spec.target,rider=riderGuid,direction=direction,
            reaction=contact.reaction,cavalry=true,resistance={defensive_shift=0}}
        local receipt={kind="grand_charge_resist",request=request,result=result,expected=expected,
            position_snapshot=copy(panel.adapter.positions)}
        local action=panel.session.newAction({id=id,step="grand_charge_resist",side=target.side,
            options={{id="apply",label="骑兵自动抵抗"}},rule_commit=receipt,effects={units={},log="反应冲锋接战"}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(result),panel=shown}
    end
    local square=target and target.formation=="square"
    if square and (not contact.square_blocked or type(target.strength)~="number" or target.strength<3 or type(target.facing)~="table" or target.facing.all_around~=true) then
        return fail("grand square resistance requires actual blocked rear and no legal bypass")
    end
    if not eligibleRider(rider) or not rider.charge_contact or not rider.charge_active
        or not single(panel,spec.target,target) or not target.charge_targeted or target.state~="good"
        or (target.arm or target.kind)~="infantry" or (target.formation~="line" and target.formation~="column" and not square)
        or target.in_assault~=false or type(target.morale)~="number" or target.morale<=13
        or contact.from~=rider.hex or contact.target_hex~=target.hex
        or not panel.adapter.coords.adjacent(rider.hex,target.hex,panel.adapter.grid) then
        return fail("ordinary non-elite formed grand infantry target required")
    end
    local dir=actualContactDirection(api,panel,target,rider)
    if dir~="front" and dir~="flank" and dir~="rear" then return fail("actual grand resistance direction unresolved") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if not map or type(map.crossing)~="function" or type(map.terrain)~="function" then return fail("verified grand resistance map required") end
    local edge,higherOrWhy=grandResistanceEdge(map,rider.hex,target.hex)
    if not edge then return fail(higherOrWhy) end
    local higherGround=higherOrWhy==true
    for i=2,#g.riders do
        local guid=g.riders[i]
        local u,c=expected[guid],progress.contacts[guid]
        if not eligibleRider(u) or not u.charge_contact or not u.charge_active or c.from~=u.hex
            or c.target_hex~=target.hex or actualContactDirection(api,panel,target,u)~=dir then
            return fail("shared rider contact changed",guid)
        end
        local ok,h=grandResistanceEdge(map,u.hex,target.hex)
        if not ok or (h==true)~=higherGround then return fail("shared resistance terrain unresolved",guid) end
    end
    local event=api.morale.newEvent({id=id,cause="grand_charge_resistance"})
    api.morale.addReason(event,{unit=spec.target,source="grand_charge_19_16_10",value=-12})
    -- 19.6.3: a square stands automatically, but still checks whether
    -- it earns doubled defensive fire and column shifts. The common
    -- morale chart gives the actual square +6. A failing check preserves
    -- the square (the author resistCheck's square failure branch).
    if square then api.morale.addReason(event,{unit=spec.target,source="square_morale",value=6}) end
    if dir=="flank" or dir=="rear" then
        api.morale.addReason(event,{unit=spec.target,source="charge_from_"..dir,value=dir=="flank" and -12 or -6})
    end
    if higherGround then
        api.morale.addReason(event,{unit=spec.target,source="cavalry_charge_higher_ground_19_6",value=-3,rules="19.6"})
    end
    for _,mod in ipairs(mods) do
        local added=api.morale.addReason(event,{unit=spec.target,source=mod.source,value=mod.value})
        if not added.ok or added.duplicate then return fail("grand resistance morale modifier invalid or duplicate",mod.source) end
    end
    local morale=api.morale.resolve(event,{dice=spec.dice,stack={{id=spec.target,morale=target.morale,state=target.state}}})
    local resisted=api.cavalry.resistCheck({unit=normalized(spec.target,target),morale=morale,
        auto_resist=false,dice=spec.defensive_die,charge_kind="grand"})
    if resisted.status~="ok" then return fail("grand resistance unresolved",resisted) end
    local result={status="ok",rule="19.16.10/11",progress=copy(progress),target=spec.target,rider=riderGuid,
        direction=dir,morale=morale,resistance=resisted,automatic_square_resistance=square==true,
        higher_ground=higherGround}
    local receipt={kind="grand_charge_resist",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="grand_charge_resist",side=target.side,
        options={{id="apply",label="落实大冲锋抵抗检定"}},rule_commit=receipt,
        effects={units={{guid=spec.target,state=resisted.state_after}},log="大冲锋抵抗 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- 19.1.2/19.16.11: actual defensive fire and melee use the one
-- completed grand resistance, with no fabricated ordinary charge ID.
function M.presentGrandChargeDefensiveFire(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true
        or not token(spec.evidence) or type(spec.fire)~="boolean" or spec.additional_dice_shift~=0 then
        return fail("reviewed grand defensive fire decision required")
    end
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local resist=panel.ruleReceipts[grandBattleKey(spec.id,"resist",spec.target,scope.multi)]
    if not resist then return fail("actual grand resistance required") end
    local targetGuid,riderGuid=resist.result.target,resist.result.rider
    local target,rider=panel:unitState(targetGuid),panel:unitState(riderGuid)
    if not target or not rider or panel:resolvePlayerSide(player,{})~=target.side then return fail("wrong grand defender") end
    local id=grandBattleKey(spec.id,"defensive-fire",spec.target,scope.multi)
    local request={id=spec.id,target=scope.multi and spec.target or nil,fire=spec.fire,dice=spec.dice,additional_dice_shift=0,context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,target.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_defensive_fire_pending" or scope.multi and status.current_target~=spec.target then return fail("grand defensive fire not pending",status) end
    local direction=actualContactDirection(api,panel,target,rider)
    if direction~=resist.result.direction or spec.fire~=(direction=="front" and not resist.result.cavalry) then return fail("actual grand contact requires frontal defensive fire only") end
    local expected=board(panel)
    local result={status="ok",progress=copy(resist.result.progress),rider=riderGuid,target=targetGuid,direction=direction,
        fired=false,losses=0,melee_dice_shift=0}
    local patches={}
    if spec.fire then
        if target.state~="good" then return fail("disordered frontal grand defensive fire pending") end
        local map=spec.map or api.newTitleMap(spec.edge_review)
        local ft=api.title_fire_tables
        if not map or type(map.crossing)~="function" or type(map.terrain)~="function" then
            return fail("grand defensive fire terrain changed or unverified")
        end
        local terrain=map.terrain(rider.hex)
        if not grandResistanceEdge(map,rider.hex,target.hex) then
            return fail("grand defensive fire terrain changed or unverified")
        end
        local defense=ft.cavalryDefense(api,rider,terrain)
        if not defense.ok then return fail("grand cavalry defense missing") end
        local value,combat
        local mult=resist.result.resistance.firepower_multiplier
        if target.formation=="square" then
            if not resist.result.automatic_square_resistance then return fail("actual blocked square resistance required") end
            local v=ft.grandSquareFire(api,target)
            if not v.ok then return fail("grand square defense fire value missing",v) end
            value={status="ok",value=v.value*mult};combat=v.combat
        else
            local lookups=ft.assaultLookups(api,{[targetGuid]=target})
            if not lookups.ok then return fail("grand fire table missing") end
            local v=lookups.values[targetGuid]
            local row=copy(v.row);local printed=v.printed_fire
            if row.mode=="multiplier" then row.multiplier=row.multiplier*mult
            elseif row.mode=="printed" then printed=printed*mult
            else return fail("grand defensive fire value unsupported") end
            value=api.shooting.fireValue({rows={[targetGuid]=row}},{kind="infantry",formation=target.formation,
                row_key=targetGuid,firing_points=v.firing_points,strength=target.strength,printed_fire=printed,
                state=target.state,first_fire_used=target.first_fire_used,in_assault=false})
            combat=lookups.combat
        end
        if value.status~="ok" then return fail("grand defensive fire value unresolved") end
        local shot=api.fire.resolve({firepower=value.value,defense=defense.defense,dice=spec.dice,table=combat})
        if shot.status~="result" and shot.status~="no_loss" then return fail("grand defensive fire result unresolved",shot) end
        local loss=shot.effects and shot.effects.losses
        if type(loss)~="number" or loss%1~=0 or loss<0 then return fail("grand defensive fire loss missing") end
        local allocated=api.casualty.allocate({event=id,cause="defensive_fire",losses=loss,
            stack={{id=riderGuid,kind="cavalry",strength=rider.strength,base=rider.base,echelon=rider.echelon,capabilities=rider.capabilities}}})
        if allocated.status~="ok" or allocated.unallocated~=0 then return fail("grand defensive casualty allocation unresolved",allocated) end
        result.fired=true;result.losses=loss;result.melee_dice_shift=-6*loss
        result.firepower=value.value;result.defense=defense;result.shot=shot;result.allocation=allocated
        if loss==rider.strength then result.eliminated_guid=riderGuid end
        patches={{guid=riderGuid,strength=rider.strength-loss},{guid=targetGuid,first_fire_used=true}}
        if result.eliminated_guid then patches[1].charge_active=false;patches[1].charge_contact=false end
    elseif spec.dice~=nil then return fail("non-frontal grand target must not roll defensive fire") end
    local receipt={kind="grand_charge_defensive_fire",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="grand_charge_defensive_fire",side=target.side,
        options={{id="apply",label=spec.fire and "落实大冲锋防御火力" or "确认大冲锋无正面防御火力"}},
        rule_commit=receipt,effects={units=patches,log="大冲锋防御火力 "..spec.id.." 伤亡 "..result.losses}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

function M.presentGrandChargeMelee(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or spec.time_of_day~="day" then return fail("reviewed daytime grand charge melee required") end
    local d,movement,n=grandLatest(panel,spec.id)
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local resist=panel.ruleReceipts[grandBattleKey(spec.id,"resist",spec.target,scope.multi)]
    local fire=panel.ruleReceipts[grandBattleKey(spec.id,"defensive-fire",spec.target,scope.multi)]
    if not d or not resist or not fire then return fail("actual grand resistance and fire required") end
    local actingSide=resist.result.reaction and panel:unitState(resist.result.target).side or d.result.side
    if panel:resolvePlayerSide(player,{})~=actingSide then return fail("wrong grand attacker") end
    local id=grandBattleKey(spec.id,"melee",spec.target,scope.multi)
    local request={id=spec.id,target=scope.multi and spec.target or nil,dice=spec.dice,time_of_day=spec.time_of_day,context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,actingSide);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_melee_roll_pending" or scope.multi and status.current_target~=spec.target then return fail("grand melee not pending",status) end
    local expected=board(panel)
    local riderGuid,targetGuid=scope.group.rider,resist.result.target
    local rider,target=expected[riderGuid],expected[targetGuid]
    if not eligibleRider(rider) or not target or target.strength<=0 or not target.charge_targeted
        or not rider.charge_contact or d.result.leader.cavalry_melee_modifier~=0 then return fail("ordinary grand melee participants unresolved") end
    local direction=actualContactDirection(api,panel,target,rider)
    if direction~=resist.result.direction then return fail("grand melee contact direction changed") end
    local function approach(riderGuid,rider)
        -- Reconstruct the actual movement receipt chain, including the final
        -- adjacent contact edge. Count only its final straight segment.
        local path,costs={},{};local from=d.result.origins[riderGuid]
        for i=1,n-1 do
            local rec=panel.ruleReceipts[grandKey(spec.id,"step-"..i)]
            local m=rec and rec.result.moves[riderGuid]
            if m then
                if m.from~=from or not panel.adapter.coords.adjacent(m.from,m.to,panel.adapter.grid) then return fail("grand actual movement chain changed") end
                local paid=rec.result.group_mp
                if type(paid)~="number" or paid%1~=0 or paid<=0 then return fail("actual grand group movement cost missing") end
                path[#path+1]=m.to;costs[#costs+1]=paid;from=m.to
            end
        end
        if from~=rider.hex then return fail("grand melee movement endpoint changed") end
        local straight=measuredCharge(panel,{result={origin=d.result.origins[riderGuid],target_hex=target.hex}},{result={path=path}})
        if not straight or straight<1 then return fail("grand straight charge distance unresolved") end
        -- 19.14.4, 19.16.4.2: the actual highest entering MP paid by
        -- the group, not merely the number of straight edges, qualifies
        -- heavy momentum. An expensive straight approach is not a short
        -- charge: suppress only the x2 momentum, never invent the x1/2.
        local contact=resist.result.progress.contacts[riderGuid]
        local momentum=false
        local lastCosts={}
        if straight>=3 then
            if not contact or type(contact.entry_cost)~="number" or contact.entry_cost%1~=0 or contact.entry_cost<=0
                or #costs<2 then return fail("grand final three charge costs require verified contact and movement receipts") end
            lastCosts={costs[#costs-1],costs[#costs],contact.entry_cost}
            momentum=lastCosts[1]<=1 and lastCosts[2]<=1 and lastCosts[3]<=1
        end
        return {ok=true,straight=straight,momentum=momentum,costs=lastCosts,contact=contact}
    end
    local lead=approach(riderGuid,rider)
    if not lead.ok then return lead end
    local straight,momentum,lastCosts,contact=lead.straight,lead.momentum,lead.costs,lead.contact
    if contact.reaction then
        -- 19.17.2: the countercharger attacks. Normalize the result back
        -- to the original MU perspective only after the real table lookup.
        rider,target=target,rider
        riderGuid,targetGuid=targetGuid,riderGuid
        straight=contact.reaction_moves+1
        momentum=false
        lastCosts={}
    end
    local attack,attackErr=meleeValue(api,rider,riderGuid,{role="attacker",target_direction=direction,target_formation=target.formation,
        short_charge=not resist.result.cavalry and straight<3,straight_charge_hexes=not resist.result.cavalry and momentum and straight or nil,maintained_readiness=d.request.keep_readiness[riderGuid],
        time_of_day=spec.time_of_day,require_complete=true,is_stack_top=true},normalized(targetGuid,target))
    local defend,defendErr=meleeValue(api,target,targetGuid,{role="defender",target_formation=rider.formation,
        require_complete=true,is_stack_top=true},normalized(riderGuid,rider))
    if not attack or attack.status~="ok" or not defend or defend.status~="ok" then return fail("grand melee values unresolved",attackErr or defendErr or attack or defend) end
    local scale=rider.base*target.base*36
    local contributions={[riderGuid]={melee=attack.melee,straight=straight,momentum=momentum}}
    for i=2,#scope.group.riders do
        local guid=scope.group.riders[i]
        local u=expected[guid]
        if not eligibleRider(u) or not u.charge_contact or actualContactDirection(api,panel,target,u)~=direction
            then return fail("shared grand melee rider changed",guid) end
        local path=approach(guid,u)
        if not path.ok then return path end
        local value,why=meleeValue(api,u,guid,{role="attacker",target_direction=direction,target_formation=target.formation,
            short_charge=path.straight<3,straight_charge_hexes=path.momentum and path.straight or nil,
            maintained_readiness=d.request.keep_readiness[guid],time_of_day=spec.time_of_day,
            require_complete=true,is_stack_top=true},normalized(targetGuid,target))
        if not value or value.status~="ok" then return fail("shared melee value unresolved",why or value) end
        contributions[guid]={melee=value.melee,straight=path.straight,momentum=path.momentum,costs=path.costs}
        scale=scale*u.base
    end
    local function exact(v)local x=v*scale;local r=math.floor(x+0.5);return math.abs(x-r)<1e-6 and r or nil end
    local av,dv=0,exact(defend.melee)
    for _,v in pairs(contributions) do
        local value=exact(v.melee)
        if not value or value<=0 then return fail("grand contribution unresolved") end
        av=av+value
    end
    if not av or not dv or av<=0 or dv<=0 then return fail("grand exact melee ratio unresolved") end
    local chart=tableForCavalry(api.assaultMeleeTable)
    if not chart then return fail("grand assault melee table missing") end
    local odds=api.cavalry.odds({attacker_melee=av,defender_melee=dv,column_shift=resist.result.resistance.defensive_shift,columns=chart.columns})
    if odds.status~="ok" then return fail("grand melee odds unresolved",odds) end
    local rolled=api.cavalry.meleeRoll({dice=spec.dice,dice_shift=fire.result.melee_dice_shift,leader_modifier=0,column=odds.column,table=chart})
    if rolled.status~="ok" then return fail("grand melee roll unresolved",rolled) end
    local code=rolled.result
    if contact.reaction then
        riderGuid,targetGuid=targetGuid,riderGuid
        code=code:gsub("^[AD]",{A="D",D="A"})
    end
    local result={status="ok",progress=copy(resist.result.progress),rider=riderGuid,target=targetGuid,direction=direction,
        code=code,contributions=contributions,cavalry=resist.result.cavalry,reaction=contact.reaction,attack=attack,defend=defend,straight_charge_hexes=straight,
        last_charge_costs=lastCosts,momentum_eligible=momentum,odds=odds,rolled=rolled,source_status=chart.status}
    if code=="blank" and (#scope.group.riders>1 or result.cavalry) then
        result.bounce_order=copy(scope.group.riders)
        if result.cavalry then table.insert(result.bounce_order,result.reaction and 1 or #result.bounce_order+1,targetGuid) end
    end
    local receipt={kind="grand_charge_melee",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="grand_charge_melee",side=rider.side,
        options={{id="apply",label="记录大冲锋近战结果，等待落实"}},rule_commit=receipt,
        effects={log="大冲锋近战 "..spec.id.." "..rolled.result}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- Actual ordinary attacker AD/AR retreat from a single grand battle.
-- Derive the only live enemy's real ordinary ZOI; caller cannot omit it.
-- Ordinary clear/flat front influence, derived from actual board facing.
local function grandOrdinaryZones(api,panel,guid,u,map)
    local arm=u.arm or u.kind
    if u.state=="pgd" then return {} end
    local all=u.state=="disorder" or u.formation=="square" and u.facing and u.facing.all_around
    if (arm~="infantry" and arm~="cavalry") or u.multi_hex
        or (u.formation~="line" and not all and (u.formation~="column" or arm~="infantry"))
        or (u.state~="good" and u.state~="disorder") then return nil,"grand special influence requires resolver" end
    local fronts,zones=0,{}
    for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
        if all or api.move.edgeRelation(u.facing,dir)=="front" then
            fronts=fronts+1
            local h=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
            if h then
                local terrain=map.terrain(h);local edge=map.crossing(u.hex,h)
                if type(terrain)~="table" or terrain.terrain~="Clear" or terrain.sub and terrain.sub~=""
                    or type(edge)~="table" or edge.known~=true or edge.slope~=0 or edge.stream~=0 or edge.river~=0 then
                    return nil,"grand influence terrain unverified"
                end
                zones[#zones+1]={unit={id=guid},side=u.side,arm=arm,hex=h}
            end
        end
    end
    if fronts~=(all and 6 or (u.formation=="line" and 2 or 3)) then return nil,"grand actual ordinary facing unresolved" end
    return zones
end
-- A second failed check already has a committed roll. Resolve the actual
-- rout in a separate transaction. It does not consume another group MP.
function M.presentGrandSquareRout(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.sequence)~="number"
        or not list(spec.choices) or not token(spec.evidence) or spec.context_reviewed~=true then
        return fail("reviewed square rout required")
    end
    local d,last,n=grandLatest(panel,spec.id)
    if not d or panel:resolvePlayerSide(player,{})~=d.result.side then return fail("wrong rout side") end
    local id=grandKey(spec.id,"step-"..spec.sequence)
    local request={id=spec.id,sequence=spec.sequence,choices=copy(spec.choices),evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,d.result.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or n~=spec.sequence or status.stage~="grand_capacity_rout_pending" then return fail("capacity rout not pending") end
    local progress=copy(last.result.progress)
    local pending=progress.pending_rout
    local guid=pending.guid
    local before=board(panel)
    local rider=before[guid]
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local ctx=api.title_movement.retreatContext(api,map,rider,{cover_ok=true})
    if not ctx.ok then return ctx end
    local enemies,zones={},{}
    for other,u in pairs(before) do if grandCombatant(u) and u.side~=rider.side then
        enemies[#enemies+1]={id=other,hex=u.hex,kind=u.arm or u.kind}
        local actual,why=grandOrdinaryZones(api,panel,other,u,map)
        if not actual then return fail(why) end
        for _,z in ipairs(actual) do zones[#zones+1]=z end
    end end
    local allowance=api.formation.movementAllowance({printed_mp=rider.printed_movement,state="pgd"})
    if allowance.status~="ok" then return fail("rout allowance missing") end
    local mover=copy(rider);mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
    local cover={Forest=true,Marsh=true,Orchard=true,Cultivated=true,Village=true,Church=true,Town=true,Building=true}
    local path=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=rider.hex,mode="rout",
        use_all_mp=true,remaining_mp=allowance.allowance,choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},
        distance=function(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end,
        stop_at_distance=15,is_cover=function(hex)return cover[map.terrain(hex).terrain]==true end})
    if path.status~="ok" then return fail(path.reason or "grand rout path required",path) end
    for i,hex in ipairs(spec.choices) do if path.path[i+1]~=hex then return fail("unverified rout choice") end end
    for i=2,#path.path do
        for _,u in pairs(before) do if u.hex==path.path[i] then return fail("rout path occupied",path.path[i]) end end
    end
    if path.removed or path.retreat_loss>=rider.strength then return fail("fatal rout requires removal") end
    local allocation=api.casualty.allocate({event=id,cause="involuntary_move",losses=path.retreat_loss,
        stack={{id=guid,kind="cavalry",strength=rider.strength,base=rider.base,echelon=rider.echelon,morale=rider.morale}}})
    if allocation.status~="ok" or allocation.applied~=path.retreat_loss then return fail("rout losses unresolved") end
    progress.pending_rout=nil;progress.active[guid]=nil;progress.stopped[guid]="pgd";progress.remaining[guid]=0
    progress.capacity_routs=progress.capacity_routs or {};progress.capacity_routs[guid]=id
    progress.square_overruns[pending.square].exited=true
    local result={status=grandStage(progress),progress=progress,path=path,allocation=allocation,moves={}}
    local patch={guid=guid,state="pgd",formation="pgd",facing={all_around=true},remaining_mp=0,
        strength=rider.strength-path.retreat_loss,hex=path.final_hex}
    local action=panel.session.newAction({id=id,step="grand_capacity_rout",side=rider.side,
        options={{id="apply",label="落实越阵溃退与离区损失"}},
        rule_commit={kind="grand_capacity_rout",request=request,result=result,expected=before,
            position_snapshot=copy(panel.adapter.positions),position_moves={[guid]={from=rider.hex,to=path.final_hex}}},
        effects={units={patch},log="大冲锋越阵溃退 "..guid}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

local function grandRetreat(api,panel,player,spec,melee,scope,planning)
    local code=melee.result.code
    local attacker=code=="AR" or code:match("^AD%d+$")~=nil
    local riderGuid,targetGuid=melee.result.rider,melee.result.target
    local guid=attacker and riderGuid or targetGuid
    local losing=panel:unitState(guid)
    local rout=code=="AR" or code=="DR" or (losing and losing.state=="disorder")
    local spaces=tonumber(code:match("^[AD]D(%d+)$"))
    if not rout and (not spaces or spaces<1) then return fail("grand retreat code required",code) end
    if not list(spec.choices) then return fail("actual grand retreat path choices required") end
    if not losing or panel:resolvePlayerSide(player,{})~=losing.side then return fail("wrong grand retreat player") end
    local id=grandBattleKey(spec.id,"outcome",spec.target,scope.multi)
    local request={id=spec.id,target=scope.multi and spec.target or nil,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices),rider_choices=copy(spec.rider_choices)}
    local duplicate=existing(panel,id,request,player,losing.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_apply_results_pending" or scope.multi and status.current_target~=spec.target then return fail("grand retreat not pending",status) end
    local expected=board(panel)
    local rider,target=expected[riderGuid],expected[targetGuid]
    if not eligibleRider(rider) or not target or (target.arm or target.kind)~=(melee.result.cavalry and "cavalry" or "infantry")
        or (target.state~="good" and target.state~="disorder") or target.multi_hex
        or (target.formation~="line" and target.formation~="column") then return fail("grand ordinary retreat participants required") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if not map or type(map.terrain)~="function" or type(map.crossing)~="function" then return fail("grand retreat verified map required") end
    local zones,enemies,allowed={},{},{}
    local d=grandLatest(panel,spec.id)
    local sources=attacker and {targetGuid} or {}
    if not attacker then
        for _,other in ipairs(d.request.participants) do
            if expected[other] then sources[#sources+1]=other
            elseif not (status.removed_guids and status.removed_guids[other]) then return fail("grand missing retreat source",other) end
        end
    end
    if scope.multi then
        if not attacker and code~="DR" and not code:match("^DD%d+$") then return fail("grand multi-contact defender retreat requires separate resolver") end
        sources={}
        for _,g in ipairs(status.contact_groups) do
            local source=attacker and g.target or g.rider
            local u=expected[source]
            if u and grandCombatant(u) then
                if (u.arm or u.kind)~=(attacker and not melee.result.progress.contacts[g.rider].reaction and not melee.result.progress.contacts[g.rider].cavalry and "infantry" or "cavalry") then
                    return fail("grand multi-contact ordinary enemy retreat context required",source)
                end
                if u.state=="pgd" then
                    -- The other engagement may already have routed this real
                    -- enemy. Keep its real position in the retreat-distance
                    -- calculation, but only a consumed and corroborated rout
                    -- receipt can authorize its zero influence.
                    local previous=panel.ruleReceipts[grandBattleKey(spec.id,"outcome",g.target,true)]
                    local previousCode=previous and previous.result.code
                    local correctCode=previousCode and (attacker
                        and (previousCode=="DR" or previousCode:match("^DD%d+$"))
                        or not attacker and (previousCode=="AR" or previousCode:match("^AD%d+$")))
                    if source==(attacker and targetGuid or riderGuid) or not previous or previous.kind~="grand_charge_outcome"
                        or not correctCode or previous.result.retreat_guid~=source or previous.result.rout_guid~=source
                        or not previous.result.path or previous.result.path.final_hex~=u.hex
                        or panel.adapter.positions[source]~=u.hex or not previous.postExpected
                        or not equal(previous.postExpected[source],u) or u.formation~="pgd" or u.remaining_mp~=0
                        or type(u.facing)~="table" or u.facing.all_around~=true then
                        return fail("grand multi-contact actual routed enemy receipt required",source)
                    end
                elseif u.state~="good" and u.state~="disorder" then
                    return fail("grand multi-contact ordinary enemy retreat context required",source)
                end
                sources[#sources+1]=source
                if not attacker then
                    for i=2,#g.riders do
                        local other=g.riders[i]
                        if expected[other] then sources[#sources+1]=other end
                    end
                end
            elseif source==(attacker and targetGuid or riderGuid) or not status.removed_guids[source] then return fail("grand multi-contact enemy source missing",source) end
        end
    end
    for _,other in ipairs(sources) do
        local u=expected[other]
        if not u or not grandCombatant(u) or u.side==losing.side then return fail("grand retreat source changed",other) end
        local actual,why=grandOrdinaryZones(api,panel,other,u,map)
        if not actual then return fail(why,other) end
        allowed[other]=true;enemies[#enemies+1]={id=other,hex=u.hex,kind=u.arm or u.kind}
        for _,z in ipairs(actual) do zones[#zones+1]=z end
    end
    for other,u in pairs(expected) do
        if u.side~=losing.side and grandCombatant(u) and not allowed[other] then return fail("grand extra enemy retreat influence requires resolver",other) end
    end
    local ctx=api.title_movement.retreatContext(api,map,losing,{cover_ok=rout});if not ctx.ok then return ctx end
    local mover=copy(losing);local allowance
    if rout then
        allowance=api.formation.movementAllowance({printed_mp=losing.printed_movement,state="pgd"})
        if allowance.status~="ok" then return fail("grand rout allowance unavailable",allowance) end
        mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
    end
    local function distance(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end
    local function isCover(hex)
        local t=map.terrain(hex);local name=type(t)=="table" and t.terrain or t
        name=tostring(name or ""):lower()
        return name=="forest" or name=="marsh" or name=="orchard" or name=="cultivated"
            or name=="village" or name=="church" or name=="town" or name=="building"
            or name=="woods" or name=="swamp"
    end
    local planned=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=losing.hex,mode=rout and "rout" or "flinch",
        steps=not rout and spaces or nil,use_all_mp=rout,remaining_mp=allowance and allowance.allowance,
        choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},distance=distance,
        stop_at_distance=rout and 15 or nil,is_cover=rout and isCover or nil})
    if planned.status~="ok" then return fail(planned.reason or "grand retreat unresolved",planned) end
    if planned.removed or planned.retreat_loss>=losing.strength then return fail("fatal grand retreat requires physical removal resolver",planned) end
    if not rout and planned.retreated_hexes~=spaces then return fail("grand flinch incomplete",planned) end
    if rout then
        local reached=planned.ended=="distance_15" or planned.ended=="cover_reached"
        if not reached and planned.remaining_mp~=0 then return fail("grand rout incomplete movement budget",planned) end
        if not reached then
            for _,hex in ipairs(planned.path) do
                local nearest
                for _,enemy in ipairs(enemies) do
                    local n=distance(hex,enemy.hex)
                    if not n then return fail("grand rout enemy distance unresolved",hex) end
                    nearest=not nearest and n or math.min(nearest,n)
                end
                if not nearest or nearest>=15 then return fail("grand rout seeking cover unresolved",hex) end
            end
        else planned.cover_reached=planned.ended=="cover_reached" end
        planned.allowance=allowance
    end
    for i,choice in ipairs(spec.choices) do if planned.path[i+1]~=choice then return fail("grand retreat choice does not match actual path",planned) end end
    for i=2,#planned.path do
        for other,u in pairs(expected) do if other~=guid and u.hex==planned.path[i] then return fail("grand retreat occupied path requires stack resolver",planned.path[i]) end end
    end
    local pathPlan={status="ok",verified=planned,path=copy(planned.path),left=copy(planned.departed),through_friendly={},
        zones=zones,from=losing.hex,to=planned.final_hex,mover=normalized(guid,mover)}
    local function printed(g,st)local u=normalized(g,st);u.melee=st.printed_melee;u.fire=st.printed_fire;return u end
    local group={id="grand-charge",attacker={printed(riderGuid,rider)},defender={printed(targetGuid,target)}}
    local function unsupported()return {status="missing",reason="grand retreat special result requires resolver"}end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,
        plan_retreat=function(_,_,opts)if opts.mode~=(rout and "rout" or "flinch") then return unsupported() end return copy(pathPlan)end,
        apply_retreat=function(_,stack,plan)
            stack[1].hex=plan.to
            if rout then stack[1].state="pgd";stack[1].formation="pgd";stack[1].facing={all_around=true} end
            return {status="ok",moved_to=plan.to}
        end,
        remove_stack=unsupported,destroy_artillery=unsupported,plan_advance=unsupported,apply_move=unsupported,
        resolve_opportunity=unsupported,commander_injury=function()return {status="ok",not_applicable=true}end})
    local applied=resolver.applyMeleeResults({id=spec.id,state={}},{{code=code,group=group,detail=melee.result.rolled}})
    local after=attacker and group.attacker[1] or group.defender[1]
    if applied.status~="ok" or after.strength~=losing.strength-planned.retreat_loss or after.hex~=planned.final_hex then
        return fail("grand actual retreat mismatch",applied)
    end
    local patch={guid=guid,strength=after.strength,state=after.state,hex=after.hex}
    if rout then patch.formation=after.formation;patch.facing=after.facing;patch.remaining_mp=0 end
    local moves={};if after.hex~=losing.hex then moves[guid]={from=losing.hex,to=after.hex} end
    local result={status="ok",progress=copy(melee.result.progress),code=code,rider=riderGuid,target=targetGuid,
        retreat_guid=guid,rout_guid=rout and guid or nil,path=planned,actual_zones=zones,applied=applied}
    if planning then return {ok=true,patch=patch,result=result,moves=moves} end
    local patches={patch}
    if attacker and #scope.group.riders>1 then
        if type(spec.rider_choices)~="table" then return fail("individual grand retreat choices required") end
        result.retreats={[guid]=planned}
        local destinations={[after.hex]=true}
        for i=2,#scope.group.riders do
            local other=scope.group.riders[i]
            local battle={result=copy(melee.result)}
            battle.result.rider=other
            local opts={id=spec.id,target=spec.target,context_reviewed=true,evidence=spec.evidence,map=map,choices=spec.rider_choices[other]}
            local plan=grandRetreat(api,panel,player,opts,battle,scope,true)
            if not plan.ok then plan.rider=other;return plan end
            if destinations[plan.patch.hex] then return fail("grand retreat endpoint collision",other) end
            destinations[plan.patch.hex]=true
            result.retreats[other]=plan.result.path
            moves[other]=plan.moves[other];patches[#patches+1]=plan.patch
        end
        for other in pairs(spec.rider_choices) do
            if other==guid or not result.retreats[other] then return fail("extra grand retreat choices") end
        end
    end
    local receipt={kind="grand_charge_outcome",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="grand_charge_outcome",side=losing.side,
        options={{id="apply",label=rout and "落实大冲锋溃退" or "落实大冲锋畏缩"}},rule_commit=receipt,
        effects={units=patches,log="大冲锋近战结果 "..spec.id.." "..code}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- 19.9.3: an actual blank matrix cell bounces the contacting rider
-- by one third printed MP, then locks a separate morale result. Only
-- the actual special officer bonus (19.16.2) is injected.
local function grandBouncePath(api,panel,spec,melee,rout,moved,morale,scope)
    local d=grandLatest(panel,spec.id)
    local expected=board(panel)
    local guid,targetGuid=melee.result.rider,melee.result.target
    local joint=melee.result.bounce_order~=nil
    if joint then
        guid=spec.rider
        if guid==targetGuid then targetGuid=melee.result.rider end
    end
    local rider,target=expected[guid],expected[targetGuid]
    if not eligibleRider(rider) or not target or not grandCombatant(target) then return fail("grand bounce participants changed") end
    local multi=scope and scope.multi==true
    if multi and not joint and (not scope.group or scope.group.rider~=guid or scope.group.target~=targetGuid or spec.target~=targetGuid) then
        return fail("grand multi-contact bounce scope changed") end
    local enemyList={}
    local sources=joint and not rout and melee.expected or expected
    for other,u in pairs(sources) do if other~=guid and u.side~=rider.side and grandCombatant(u) then
        if joint then
            local verified=d.result.origins[other]
            for _,c in pairs(melee.result.progress.contacts) do if c.target==other then verified=true end end
            if not verified then return fail("joint bounce unverified enemy") end
        elseif not multi and other~=targetGuid then return fail("grand bounce unrelated enemy influence requires resolver") end
        enemyList[#enemyList+1]={id=other,hex=u.hex,kind=u.arm or u.kind,unit=u}
    end end
    if multi and not joint then
        local targets={}
        for _,g in ipairs(scope.groups or {}) do targets[g.target]=true end
        if not next(targets) then targets[targetGuid]=true end
        for _,enemy in ipairs(enemyList) do
            if not targets[enemy.id] then return fail("grand bounce unrelated enemy influence requires resolver") end
        end
        if #enemyList<1 or #enemyList>(scope.groups and #scope.groups or 2) then return fail("grand multi-contact bounce enemies changed") end
    end
    table.sort(enemyList,function(a,b) return a.id<b.id end)
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if not map or type(map.terrain)~="function" or type(map.crossing)~="function" then return fail("grand bounce verified map required") end
    local zones={}
    for _,enemy in ipairs(enemyList) do
        local one,why=grandOrdinaryZones(api,panel,enemy.id,enemy.unit,map)
        if not one then return fail(why) end
        for _,zone in ipairs(one) do zones[#zones+1]=zone end
    end
    local printed=rider.printed_movement
    local rounded=bounceBudget(printed)
    if not rounded or rounded<=0 then return fail("verified grand bounce printed MP required") end
    local budget=rounded
    local mover=copy(rider)
    local allowance
    if rout then
        if not moved or not morale or morale.result.passed or moved.result.path.total_cost~=rounded then return fail("grand failed bounce and actual preceding MP required") end
        allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
        if allowance.status~="ok" or allowance.allowance<=rounded then return fail("grand bounce remaining rout allowance unresolved") end
        budget=allowance.allowance-rounded
        mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
    end
    local ctx=api.title_movement.retreatContext(api,map,rider,{cover_ok=rout});if not ctx.ok then return ctx end
    local enemies={}
    for _,enemy in ipairs(enemyList) do enemies[#enemies+1]={id=enemy.id,hex=enemy.hex,kind=enemy.kind} end
    local function distance(x,y)local r=panel.adapter.coords.route(x,y,panel.adapter.grid);return r.ok and r.steps or nil end
    local function isCover(hex)
        local t=map.terrain(hex);local name=type(t)=="table" and t.terrain or t
        name=tostring(name or ""):lower()
        return name=="forest" or name=="marsh" or name=="orchard" or name=="cultivated"
            or name=="village" or name=="church" or name=="town" or name=="building" or name=="woods" or name=="swamp"
    end
    local planned=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=rider.hex,mode=rout and "rout" or "bounce",
        use_all_mp=true,remaining_mp=budget,choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},
        distance=distance,stop_at_distance=rout and 15 or nil,is_cover=rout and isCover or nil})
    if planned.status~="ok" then return fail(planned.reason or "grand bounce retreat unresolved",planned) end
    local eliminated=planned.removed==true or planned.retreat_loss>=rider.strength
    local removal=eliminated and eliminatedRetreatPrefix(planned,rider.strength)
    if eliminated and not removal then return fail("grand fatal bounce prefix unresolved",planned) end
    local actualPath=removal and removal.path or planned.path
    local finalHex=removal and removal.final_hex or planned.final_hex
    local cover=rout and not eliminated and planned.ended=="cover_reached"
    if not eliminated and not cover and (planned.remaining_mp~=0 or planned.retreated_hexes==0) then
        return fail("grand bounce remaining movement or nearest cover unresolved",planned)
    end
    if cover then
        local nearest
        for _,enemy in ipairs(enemyList) do
            local n=distance(finalHex,enemy.hex)
            if not n then return fail("grand actual cover not verified") end
            if not nearest or n<nearest then nearest=n end
        end
        if not nearest or nearest<15 or not isCover(finalHex) then return fail("grand actual cover not verified") end
    end
    for index,choice in ipairs(spec.choices) do if planned.path[index+1]~=choice then return fail("grand bounce choice mismatch") end end
    for index=2,#actualPath do
        local sources=joint and not rout and melee.expected or expected
    for other,u in pairs(sources) do if other~=guid and u.hex==actualPath[index] then return fail("grand bounce occupied hex requires resolver",actualPath[index]) end end
    end
    local id=multi and grandBattleKey(spec.id,rout and "bounce-rout" or "outcome",spec.target,true)
        or grandKey(spec.id,rout and "bounce-rout" or "outcome")
    if joint then id=jointKey(spec.id,rout and "bounce-rout" or "outcome",guid) end
    local allocation
    if not eliminated then
        allocation=api.casualty.allocate({event=id,cause="involuntary_move",losses=planned.retreat_loss,
            stack={{id=guid,kind="cavalry",strength=rider.strength,base=rider.base,echelon=rider.echelon,morale=rider.morale}}})
        if allocation.status~="ok" or allocation.applied~=planned.retreat_loss then return fail("grand bounce loss allocation unresolved",allocation) end
    end
    local result={status="ok",progress=copy(melee.result.progress),code="blank",bounce=true,rider=guid,target=targetGuid,
        retreat_guid=guid,rout_guid=rout and guid or nil,budget=budget,printed=printed,rounded_bounce_mp=rounded,
        full_allowance=allowance,bounce_spent=rout and rounded or nil,path=planned,allocation=allocation,
        actual_zones=zones,eliminated_guid=eliminated and guid or nil,actual_path=copy(actualPath),actual_final_hex=finalHex}
    local patch={guid=guid,hex=finalHex,strength=eliminated and 0 or rider.strength-planned.retreat_loss}
    if rout then patch.state="pgd";patch.formation="pgd";patch.facing={all_around=true};patch.remaining_mp=0 end
    if eliminated then patch.charge_active=false;patch.charge_contact=false end
    local moves={};if finalHex~=rider.hex then moves[guid]={from=rider.hex,to=finalHex} end
    local request={id=spec.id,rider=joint and guid or nil,target=multi and spec.target or nil,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices)}
    local receipt={kind=rout and "grand_charge_bounce_rout" or "grand_charge_outcome",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step=receipt.kind,side=rider.side,
        options={{id="apply",label=eliminated and "落实弹回实际消灭，等待实体退场" or rout and "落实失败弹回后的实际PGD退移" or "落实大冲锋弹回，等待士气"}},
        rule_commit=receipt,effects={units={patch},log="大冲锋弹回 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local function grandBounceMove(api,panel,player,spec,melee)
    if not list(spec.choices) then return fail("actual grand bounce choices required") end
    local d=grandLatest(panel,spec.id)
    local joint=melee.result.bounce_order~=nil
    local unit=joint and token(spec.rider) and panel:unitState(spec.rider)
    local side=unit and unit.side or d.result.side
    if joint and not unit or panel:resolvePlayerSide(player,{})~=side then return fail("wrong grand bounce player") end
    local request={id=spec.id,rider=joint and spec.rider or nil,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices)}
    local key0=joint and jointKey(spec.id,"outcome",spec.rider) or grandKey(spec.id,"outcome")
    local duplicate=existing(panel,key0,request,player,side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_apply_results_pending" or melee.result.code~="blank"
        or joint and (status.current_rider~=spec.rider or status.current_target~=melee.result.target) then return fail("actual grand blank melee not pending",status) end
    return grandBouncePath(api,panel,spec,melee,false)
end
-- 19.16.8：多路独立接触各自结算（不限两路）；空白结果的骑兵按 19.9.3 弹回，逐目标登记收据。
local function grandMultiBounceMove(api,panel,player,spec,melee,scope)
    if not list(spec.choices) then return fail("actual grand bounce choices required") end
    local d=grandLatest(panel,spec.id)
    if not d or panel:resolvePlayerSide(player,{})~=d.result.side then return fail("wrong grand bounce player") end
    local id=grandBattleKey(spec.id,"outcome",spec.target,true)
    local request={id=spec.id,target=spec.target,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices)}
    local duplicate=existing(panel,id,request,player,d.result.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_apply_results_pending" or status.current_target~=spec.target or melee.result.code~="blank" then
        return fail("actual grand blank melee not pending",status)
    end
    return grandBouncePath(api,panel,spec,melee,false,nil,nil,scope)
end
function M.presentGrandChargeBounceMorale(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.modifiers) or #spec.modifiers~=0 then return fail("reviewed isolated grand bounce morale without other modifiers required") end
    local d=grandLatest(panel,spec.id)
    local battle=panel.ruleReceipts[grandKey(spec.id,"melee")]
        or token(spec.target) and panel.ruleReceipts[grandBattleKey(spec.id,"melee",spec.target,true)]
    local joint=battle and battle.result.bounce_order
    local unit=joint and token(spec.rider) and panel:unitState(spec.rider)
    local side=unit and unit.side or d and d.result.side
    if not d or joint and not unit or panel:resolvePlayerSide(player,{})~=side then return fail("wrong grand bounce morale player") end
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local multi=scope.multi==true
    local target=multi and spec.target or nil
    local key0=joint and jointKey(spec.id,"bounce-morale",spec.rider) or multi and grandBattleKey(spec.id,"bounce-morale",target,true) or grandKey(spec.id,"bounce-morale")
    local request={id=spec.id,rider=joint and spec.rider or nil,target=target,context_reviewed=true,evidence=spec.evidence,dice=spec.dice,modifiers={}}
    local duplicate=existing(panel,key0,request,player,side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    local moved=panel.ruleReceipts[joint and jointKey(spec.id,"outcome",spec.rider) or multi and grandBattleKey(spec.id,"outcome",target,true) or grandKey(spec.id,"outcome")]
    if not status.ok or joint and status.current_rider~=spec.rider or status.stage~="grand_bounce_morale_pending" or (multi and status.current_target~=target)
        or not moved or not moved.result.bounce then return fail("actual grand bounce morale not pending",status) end
    local expected=board(panel);local guid=moved.result.rider;local rider=expected[guid]
    if multi and not joint and scope.group.rider~=guid then return fail("grand multi-contact bounce morale rider changed") end
    local modifier=side==d.result.side and d.result.leader.morale_check_modifier or 0
    if not eligibleRider(rider) or type(modifier)~="number" or modifier%1~=0 then return fail("grand bounce leader or rider missing") end
    local event=api.morale.newEvent({id=key0,cause="grand_cavalry_bounce"})
    local reason=api.morale.addReason(event,{unit=guid,source="special_grand_leader_19_16_2",value=modifier})
    if not reason.ok then return fail("grand bounce morale leader modifier unresolved") end
    local checked=api.morale.resolve(event,{dice=spec.dice,stack={{id=guid,morale=rider.morale,state=rider.state}}})
    if checked.status~="ok" then return fail("grand bounce morale unresolved",checked) end
    local rule=api.cavalry.bounce({unit=normalized(guid,rider),morale=checked})
    if rule.status~="ok" or rule.mp~=math.floor(rider.printed_movement/3) or moved.result.path.total_cost~=moved.result.budget then return fail("grand bounce rule or expenditure unresolved",rule) end
    local passed=rule.state=="disorder"
    local result={status="ok",progress=copy(moved.result.progress),rider=guid,target=moved.result.target,
        checked=checked,rule=rule,passed=passed,leader_modifier=modifier,rounded_bounce_mp=moved.result.budget}
    local action=panel.session.newAction({id=key0,step="grand_charge_bounce_morale",side=side,
        options={{id="apply",label=passed and "弹回士气通过，骑兵混乱，不能集结" or "弹回士气失败，等待实际PGD退移"}},
        rule_commit={kind="grand_charge_bounce_morale",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)},
        effects={units=passed and {{guid=guid,state="disorder"}} or {},log="大冲锋弹回士气 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=key0,result=copy(result),panel=shown}
end
function M.presentGrandChargeBounceRout(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.choices) then return fail("actual grand bounce rout choices required") end
    local d=grandLatest(panel,spec.id)
    local battle=panel.ruleReceipts[grandKey(spec.id,"melee")]
        or token(spec.target) and panel.ruleReceipts[grandBattleKey(spec.id,"melee",spec.target,true)]
    local joint=battle and battle.result.bounce_order
    local unit=joint and token(spec.rider) and panel:unitState(spec.rider)
    local side=unit and unit.side or d and d.result.side
    if not d or joint and not unit or panel:resolvePlayerSide(player,{})~=side then return fail("wrong grand bounce rout player") end
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local multi=scope.multi==true
    local target=multi and spec.target or nil
    local request={id=spec.id,rider=joint and spec.rider or nil,target=target,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices)}
    local duplicate=existing(panel,joint and jointKey(spec.id,"bounce-rout",spec.rider) or multi and grandBattleKey(spec.id,"bounce-rout",target,true) or grandKey(spec.id,"bounce-rout"),request,player,side);if duplicate then return duplicate end
    local melee=panel.ruleReceipts[multi and grandBattleKey(spec.id,"melee",target,true) or grandKey(spec.id,"melee")]
    local moved=panel.ruleReceipts[joint and jointKey(spec.id,"outcome",spec.rider) or multi and grandBattleKey(spec.id,"outcome",target,true) or grandKey(spec.id,"outcome")]
    local morale=panel.ruleReceipts[joint and jointKey(spec.id,"bounce-morale",spec.rider) or multi and grandBattleKey(spec.id,"bounce-morale",target,true) or grandKey(spec.id,"bounce-morale")]
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or joint and status.current_rider~=spec.rider or status.stage~="grand_bounce_rout_pending" or (multi and status.current_target~=target)
        or not melee or not moved or not morale then return fail("actual failed grand bounce morale required",status) end
    return grandBouncePath(api,panel,spec,melee,true,moved,morale,multi and scope or nil)
end

-- Single actual AS/DS cell: losing side applies the real matrix result,
-- then the ordinary physical elimination panel must independently retire
-- the zero-strength counter. The other parts of the grand charge remain.
function M.presentGrandChargeOutcome(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed grand charge outcome required")
    end
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local melee=panel.ruleReceipts[grandBattleKey(spec.id,"melee",spec.target,scope.multi)]
    if not melee then return fail("actual grand melee result required") end
    local code=melee.result.code
    if scope.multi and code~="blank" and code~="AS" and code~="DS" and code~="AR" and code~="DR" and not code:match("^[AD]D%d+$") then return fail("grand multiple contact outcome requires separate resolver",code) end
    if melee.result.bounce_order then return grandBounceMove(api,panel,player,spec,melee) end
    if code=="blank" and scope.multi then return grandMultiBounceMove(api,panel,player,spec,melee,scope) end
    if code=="blank" then return grandBounceMove(api,panel,player,spec,melee) end
    if code=="AR" or code=="DR" or code:match("^[AD]D%d+$") then return grandRetreat(api,panel,player,spec,melee,scope) end
    if code~="AS" and code~="DS" then return fail("grand retreat or bounce result requires dedicated resolver",code) end
    local riderGuid,targetGuid=melee.result.rider,melee.result.target
    local loser=code=="AS" and riderGuid or targetGuid
    local losing=panel:unitState(loser)
    if not losing or panel:resolvePlayerSide(player,{})~=losing.side then return fail("wrong grand surrender player") end
    local id=grandBattleKey(spec.id,"outcome",spec.target,scope.multi)
    local request={id=spec.id,target=scope.multi and spec.target or nil,context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,player,losing.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_apply_results_pending" or scope.multi and status.current_target~=spec.target then return fail("grand surrender is not pending",status) end
    local expected=board(panel)
    local function printed(g,st)local u=normalized(g,st);u.melee=st.printed_melee;u.fire=st.printed_fire;return u end
    local group={id="grand-charge",attacker={printed(riderGuid,expected[riderGuid])},defender={printed(targetGuid,expected[targetGuid])}}
    local losers={loser}
    if code=="AS" then
        for i=2,#scope.group.riders do
            local other=scope.group.riders[i]
            losers[i]=other
            group.attacker[i]=printed(other,expected[other])
        end
    end
    local function unsupported()return {status="missing",reason="grand result needs dedicated resolver"}end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,
        plan_retreat=unsupported,apply_retreat=unsupported,destroy_artillery=unsupported,plan_advance=unsupported,
        apply_move=unsupported,resolve_opportunity=unsupported,commander_injury=function()return {status="ok",not_applicable=true}end,
        remove_stack=function(_,stack,reason)
            if reason~="surrender" or #stack~=#losers then return unsupported() end
            for i,u in ipairs(stack) do
                if u.id~=losers[i] then return unsupported() end
                u.strength=0
            end
            return {status="ok",surrendered=true,unit=loser,physical_removal_pending=true}
        end})
    local applied=resolver.applyMeleeResults({id=spec.id,state={}},{{code=code,group=group,detail=melee.result.rolled}})
    local after=code=="AS" and group.attacker[1] or group.defender[1]
    if applied.status~="ok" or after.strength~=0 then return fail("grand surrender rule unresolved",applied) end
    local patches={}
    for _,guid in ipairs(losers) do
        local patch={guid=guid,strength=0}
        if code=="AS" or melee.result.reaction then patch.charge_active=false;patch.charge_contact=false end
        if code=="DS" then patch.charge_targeted=false end
        patches[#patches+1]=patch
    end
    local result={status="ok",progress=copy(melee.result.progress),code=code,eliminated_guid=loser,eliminated_guids=losers,
        rider=riderGuid,target=targetGuid,applied=applied}
    local receipt={kind="grand_charge_outcome",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="grand_charge_outcome",side=losing.side,
        options={{id="apply",label="落实大冲锋投降，等待实体移除"}},rule_commit=receipt,
        effects={units=patches,log="大冲锋近战结果 "..spec.id.." "..code}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- 19.10/11/19.16.12: DS target actually removed; advance into the empty
-- hex. No pursuit or recall roll against a removed unit. A live unrelated
-- enemy requires the separate opportunity resolver; never trust empty zones.
-- A separately retreated defender is still a real source. Its PGD
-- ending has no ZOI; its actual disorder ending has six verified sides.
local function grandMultiRetreatedTarget(panel,id,status,guid,u)
    if not status.multi_contact or (u.arm or u.kind)~="infantry" then return false end
    for _,g in ipairs(status.contact_groups) do if g.target==guid then
        local r=panel.ruleReceipts[grandBattleKey(id,"outcome",guid,true)]
        if not r or r.kind~="grand_charge_outcome" or r.result.retreat_guid~=guid
            or not r.result.path or r.result.path.final_hex~=u.hex or panel.adapter.positions[guid]~=u.hex then return false end
        if r.result.rout_guid==guid then
            return (r.result.code=="DR" or r.result.code:match("^DD%d+$")) and u.state=="pgd"
                and u.formation=="pgd" and u.remaining_mp==0 and type(u.facing)=="table" and u.facing.all_around==true
        end
        local spaces=tonumber(r.result.code:match("^DD(%d+)$"))
        return spaces and spaces==r.result.path.retreated_hexes and u.state=="disorder"
    end end
    return false
end
local function grandMultiWinningDefender(panel,id,status,guid,u,expected)
    if not status.multi_contact or (u.arm or u.kind)~="infantry" or (u.state~="good" and u.state~="disorder") then return false end
    for _,g in ipairs(status.contact_groups) do
        if g.target==guid then
            local resolved=panel.ruleReceipts[grandBattleKey(id,"outcome",guid,true)]
            if resolved and resolved.result.code=="AS" and resolved.result.eliminated_guid==g.rider
                and status.removed_guids[g.rider] then return true
            elseif resolved and (resolved.result.code=="AR" or resolved.result.code:match("^AD%d+$"))
                and resolved.result.retreat_guid==g.rider and not status.removed_guids[g.rider] then
                local defeated=expected[g.rider]
                return defeated and resolved.postExpected and equal(defeated,resolved.postExpected[g.rider])
                    and resolved.result.path and defeated.hex==resolved.result.path.final_hex
            end
        end
    end
    return false
end
-- 19.9.3 blank bounce leaves the contacted ordinary defender in place: it
-- stays a real surviving influence source for later advances and pursuits.
local function grandMultiBouncedDefender(panel,id,status,guid,u)
    if not status.multi_contact or (u.arm or u.kind)~="infantry" then return false end
    for _,g in ipairs(status.contact_groups) do
        if g.target==guid then
            local resolved=panel.ruleReceipts[grandBattleKey(id,"outcome",guid,true)] or panel.ruleReceipts[jointKey(id,"outcome",g.rider)]
            if resolved and resolved.kind=="grand_charge_outcome" and resolved.result.code=="blank"
                and resolved.result.bounce and resolved.result.target==guid and not resolved.result.rout_guid
                and resolved.result.retreat_guid==g.rider then
                local after=resolved.postExpected and resolved.postExpected[guid]
                return after~=nil and equal(u,after)
            end
        end
    end
    return false
end
function M.presentGrandChargeAdvance(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.zones) or spec.charge_zone_clear~=true then return fail("reviewed grand advance required") end
    local d=grandLatest(panel,spec.id)
    if not d then return fail("grand declaration required") end
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local id=grandBattleKey(spec.id,"advance",spec.target,scope.multi)
    local request={id=spec.id,target=scope.multi and spec.target or nil,context_reviewed=true,evidence=spec.evidence,zones=copy(spec.zones),charge_zone_clear=true}
    local status=M.grandChargeStatus(api,panel,spec.id)
    local outcome=panel.ruleReceipts[grandBattleKey(spec.id,"outcome",spec.target,scope.multi)]
    if not outcome then return fail("grand outcome required") end
    local reaction=outcome.result.progress.contacts[outcome.result.rider].reaction
    local guid=reaction and outcome.result.target or outcome.result.rider
    local defeated=reaction and outcome.result.rider or outcome.result.target
    local rider=panel:unitState(guid)
    if not rider or panel:resolvePlayerSide(player,{})~=rider.side then return fail("wrong grand advance player") end
    local duplicate=existing(panel,id,request,player,rider.side);if duplicate then return duplicate end
    if not status.ok or status.stage~="grand_advance_pending" or not outcome or scope.multi and status.current_target~=spec.target then
        return fail("grand defender physical retreat or surrender must finish first",status)
    end
    local target=panel:unitState(defeated)
    local surrender=outcome.result.code==(reaction and "AS" or "DS")
    local dest=surrender and target and target.hex or outcome.result.path and outcome.result.path.path[1]
    if not target or not dest or (surrender and not target.removed) or (not surrender and (target.removed or target.hex==dest))
        or not eligibleRider(rider) or not rider.charge_contact then return fail("grand advance participants changed") end
    local expected=board(panel)
    local ctx,problem=postContext(api,panel,rider,spec);if not ctx then return problem end
    if #ctx.zones~=0 then return fail("grand advance uses automatically derived target influence") end
    local survivingSources={}
    for other,u in pairs(expected) do
        if u.side~=rider.side and grandCombatant(u) and (surrender or other~=defeated) then
            -- Only a separately resolved actual winning ordinary defender
            -- can supply this context. Never assume a surviving enemy absent.
            local retreated=scope.multi and grandMultiRetreatedTarget(panel,spec.id,status,other,u)
            local survivor=retreated or scope.multi and grandMultiWinningDefender(panel,spec.id,status,other,u,expected)
                or scope.multi and grandMultiBouncedDefender(panel,spec.id,status,other,u)
            if not (reaction and d.result.origins[other]) and (not survivor or (u.arm or u.kind)~="infantry" or (not retreated and u.state~="good" and u.state~="disorder")) then
                return fail("grand advance unrelated live enemy opportunity requires resolver",other)
            end
            local actual,reason=grandOrdinaryZones(api,panel,other,u,ctx.map)
            if not actual then return fail(reason,other) end
            survivingSources[#survivingSources+1]=other
            for _,z in ipairs(actual) do ctx.zones[#ctx.zones+1]=z end
        end
    end
    if not surrender then
        local actual,why=grandOrdinaryZones(api,panel,defeated,target,ctx.map)
        if not actual then return fail(why) end
        for _,z in ipairs(actual) do ctx.zones[#ctx.zones+1]=z end
    end
    local rule=api.cavalry.advance({unit=normalized(guid,rider),empty_hexes={{hex=dest}}})
    if rule.status~="ok" or not rule.must_advance or rule.hexes~=1 then return fail("grand advance rule unresolved",rule) end
    local mover=copy(rider);mover.state=rule.state_after
    local step,why=postStep(api,panel,mover,guid,ctx,rider.hex,dest,false);if not step then return why end
    local moves={[guid]={from=rider.hex,to=step.to}}
    local patches={{guid=guid,hex=step.to,state=rule.state_after}}
    local displaced={}
    if #scope.group.riders>1 then
        local cap=api.title_movement.grandLineCapacity(api,ctx.map,dest)
        local total=rider.strength
        for i=2,#scope.group.riders do
            local other=scope.group.riders[i]
            local u=expected[other]
            if not eligibleRider(u) or not u.charge_contact then return fail("shared advancing rider changed",other) end
            total=total+u.strength
            local r=api.cavalry.advance({unit=normalized(other,u),empty_hexes={{hex=dest}}})
            if r.status~="ok" or not r.must_advance or r.hexes~=1 then return fail("shared advance unresolved") end
            local unit=copy(u);unit.state=r.state_after
            local nextStep,problem=postStep(api,panel,unit,other,ctx,u.hex,dest,false)
            if not nextStep then return problem end
            moves[other]={from=u.hex,to=dest}
            patches[#patches+1]={guid=other,hex=dest,state=r.state_after}
        end
        if not cap.ok then return fail("shared advance capacity unverified") end
        -- 19.10.1: displace latest arrivals back to their own origin until
        -- the stack fits. Their advance still causes disorder.
        for i=#patches,2,-1 do
            if total<=cap.max_points then break end
            local patch=patches[i]
            local u=expected[patch.guid]
            displaced[patch.guid]={from=dest,to=u.hex}
            patch.hex=u.hex;moves[patch.guid]=nil;total=total-u.strength
        end
    end
    local result={status="ok",progress=copy(outcome.result.progress),rider=outcome.result.rider,target=outcome.result.target,advancing_guid=guid,displaced=displaced,
        rules=rule,step=step,surviving_influence_sources=survivingSources,automatic_zones=copy(ctx.zones),pursuit=(reaction or outcome.result.progress.contacts[guid].cavalry) and "cavalry_no_pursuit" or surrender and "target_removed_no_pursuit" or "grand_mandatory_pursuit_pending"}
    local receipt={kind="grand_charge_advance",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="grand_charge_advance",side=rider.side,
        options={{id="apply",label="大冲锋占原目标格并陷入混乱"}},rule_commit=receipt,
        effects={units=patches,log="大冲锋推进 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- 19.11/19.16.12: no recall or player-selected shorter limit. Track
-- the actual path of the surviving defender and only legal entered hexes.
function M.presentGrandChargePursuit(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.zones) or spec.charge_zone_clear~=true or spec.attempt_recall~=nil then return fail("actual grand pursuit context required; recall prohibited") end
    local d=grandLatest(panel,spec.id)
    if not d or panel:resolvePlayerSide(player,{})~=d.result.side then return fail("wrong grand pursuit player") end
    local scope,why=grandMultiScope(panel,spec.id,spec.target)
    if not scope then return fail(why) end
    local id=grandBattleKey(spec.id,"pursuit",spec.target,scope.multi)
    local request={id=spec.id,target=scope.multi and spec.target or nil,context_reviewed=true,evidence=spec.evidence,zones=copy(spec.zones),charge_zone_clear=true}
    local duplicate=existing(panel,id,request,player,d.result.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    local outcome=panel.ruleReceipts[grandBattleKey(spec.id,"outcome",spec.target,scope.multi)]
    if not status.ok or status.stage~="grand_pursuit_pending" or not outcome or not outcome.result.path
        or scope.multi and status.current_target~=spec.target then return fail("grand pursuit not pending",status) end
    local guid,targetGuid=outcome.result.rider,outcome.result.target
    local rider,target=panel:unitState(guid),panel:unitState(targetGuid)
    local path=outcome.result.path.path
    if not eligibleRider(rider,true) or not target or target.removed or path[1]~=rider.hex or path[#path]~=target.hex then return fail("grand actual pursuit path changed") end
    local ctx,problem=postContext(api,panel,rider,spec);if not ctx then return problem end
    if #ctx.zones~=0 then return fail("grand pursuit uses automatically derived target influence") end
    local survivingSources={}
    for other,u in pairs(ctx.expected) do if other~=targetGuid and u.side~=rider.side and grandCombatant(u) then
        if not scope.multi or not (grandMultiRetreatedTarget(panel,spec.id,status,other,u)
            or grandMultiWinningDefender(panel,spec.id,status,other,u,ctx.expected)
            or grandMultiBouncedDefender(panel,spec.id,status,other,u)) then
            return fail("grand pursuit unrelated enemy opportunity requires resolver",other)
        end
        local zones,reason=grandOrdinaryZones(api,panel,other,u,ctx.map)
        if not zones then return fail(reason,other) end
        survivingSources[#survivingSources+1]=other
        for _,z in ipairs(zones) do ctx.zones[#ctx.zones+1]=z end
    end end
    local actual,why=grandOrdinaryZones(api,panel,targetGuid,target,ctx.map)
    if not actual then return fail(why) end
    for _,z in ipairs(actual) do ctx.zones[#ctx.zones+1]=z end
    local retreatKind=outcome.result.rout_guid==targetGuid and "pgd" or "dd"
    local max=math.min(3,#path-1)
    local rule,steps,current,blocked=nil,{},rider.hex,false
    local displaced=panel.ruleReceipts[grandBattleKey(spec.id,"advance",spec.target,scope.multi)].result.displaced or {}
    local riderUnit=normalized(guid,rider)
    -- 19.11.1: light cavalry adds one loss to the stack, never one per rider.
    for _,member in ipairs(scope.group.riders) do
        local unit=ctx.expected[member]
        if not displaced[member] and unit and unit.cavalry_class=="light" then riderUnit=normalized(member,unit);break end
    end
    for index=1,max do
        local to=path[index+1]
        local projected=api.cavalry.pursuit({unit=riderUnit,retreat_kind=retreatKind,dd_hexes=#path-1,max_hexes=#steps+1,target_strength=target.strength})
        if projected.status~="ok" or projected.hexes~=#steps+1 then return fail("grand actual pursuit projection unresolved",projected) end
        if to==target.hex then
            if projected.losses>=target.strength then return fail("grand terminal same-hex pursuit elimination requires resolver") end
            blocked=true;break
        end
        -- 9.0 and 19.10.1: after actual melee advance the rider is
        -- disordered (all-around facing). Follow the actual retreat edge,
        -- rather than pretending the original charge heading still limits
        -- it. Occupancy, verified terrain and opportunity checks stay on.
        local mover=copy(rider)
        if mover.state~="disorder" then return fail("grand post-melee pursuit requires disordered rider") end
        mover.facing={all_around=true}
        local step,err=postStep(api,panel,mover,guid,ctx,current,to,false)
        if not step then return err end
        steps[#steps+1]=step;current=to;rule=projected
        if rule.losses>=target.strength then break end
    end
    if not rule and not blocked then return fail("grand pursuit movement unresolved") end
    local losses=rule and rule.losses or 0
    local after=target.strength-losses
    if losses>0 then
        local allocation=api.casualty.allocate({event=id,cause="involuntary_move",losses=losses,
            stack={{id=targetGuid,kind=target.arm or target.kind,strength=target.strength,base=target.base,echelon=target.echelon,morale=target.morale}}})
        if allocation.status~="ok" or allocation.applied~=losses then return fail("grand pursuit casualty allocation unresolved",allocation) end
    end
    local targetPatch={guid=targetGuid,strength=after}
    if after==0 then targetPatch.charge_targeted=false end
    local moves={};if current~=rider.hex then moves[guid]={from=rider.hex,to=current} end
    -- One loss per target stack and entered hex, even with two pursuers.
    local patches={{guid=guid,hex=current},targetPatch}
    for i=2,#scope.group.riders do
        local other=scope.group.riders[i]
        if not displaced[other] then
            local u=ctx.expected[other]
            if not eligibleRider(u,true) or u.state~="disorder" or u.hex~=rider.hex then
                return fail("shared pursuit participants changed",other)
            end
            local mover=copy(u);mover.facing={all_around=true}
            for _,step in ipairs(steps) do
                local ok,err=postStep(api,panel,mover,other,ctx,step.from,step.to,false)
                if not ok then return err end
            end
            if current~=u.hex then moves[other]={from=u.hex,to=current} end
            patches[#patches+1]={guid=other,hex=current}
        end
    end
    local result={status="ok",progress=copy(outcome.result.progress),rider=guid,target=targetGuid,
        rules=rule,steps=steps,losses=losses,hex=current,contact_blocked=blocked,
        surviving_routed_sources=survivingSources,automatic_zones=copy(ctx.zones),
        eliminated_guid=after==0 and targetGuid or nil,recall="prohibited_19_16_12"}
    local receipt={kind="grand_charge_pursuit",request=request,result=result,expected=ctx.expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="grand_charge_pursuit",side=d.result.side,
        options={{id="apply",label="落实大冲锋强制追击的实际合法上限"}},rule_commit=receipt,
        effects={units=patches,log="大冲锋追击 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

-- 19.12/19.16.13: each surviving ordinary component explicitly chooses
-- its regroup path (including a real empty decision). Keep forward
-- single-counter, disjoint clear routes only; live enemy reactions remain
-- blocked rather than silently waived. Readiness is a separate closeout.
function M.presentGrandChargeRegroup(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or type(spec.paths)~="table" or not list(spec.zones) or spec.charge_zone_clear~=true then return fail("reviewed grand regroup choices required") end
    local d=grandLatest(panel,spec.id)
    if not d or panel:resolvePlayerSide(player,{})~=d.result.side then return fail("wrong grand regroup player") end
    local id=grandKey(spec.id,"regroup")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,paths=copy(spec.paths),zones=copy(spec.zones),charge_zone_clear=true}
    local duplicate=existing(panel,id,request,player,d.result.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    local outcome=panel.ruleReceipts[grandKey(spec.id,"outcome")]
    local fire=panel.ruleReceipts[grandKey(spec.id,"defensive-fire")]
    local progress=status.ok and status.result.progress
    local noContact=progress and not next(progress.active) and not next(progress.contacts) and not outcome and not fire
    if not status.ok or status.stage~="grand_regroup_pending" or not (status.joint or status.multi_contact or noContact or outcome or fire and fire.result.eliminated_guid) then
        return fail("grand movement or battle aftermath not complete",status)
    end
    local expected=board(panel)
    local liveEnemy=false
    for _,u in pairs(expected) do if u.side~=d.result.side and grandCombatant(u) then liveEnemy=true end end
    local seen,moves,patches,decisions,reserved={},{},{},{},{}
    for _,guid in ipairs(d.request.participants) do
        local rider=expected[guid]
        local actualOutcome=status.joint and panel.ruleReceipts[jointKey(spec.id,"outcome",guid)] or outcome
        if status.multi_contact then
            for _,g in ipairs(status.contact_groups) do if grandMember(g,guid) then
                actualOutcome=panel.ruleReceipts[grandBattleKey(spec.id,"outcome",g.target,true)] or panel.ruleReceipts[jointKey(spec.id,"outcome",guid)]
            end end
        end
        if rider and progress.capacity_routs and progress.capacity_routs[guid] then
            if spec.paths[guid] or rider.state~="pgd" then return fail("routed rider cannot regroup") end
            decisions[guid]={ineligible=true,reason="rout"}
        elseif rider and actualOutcome and (actualOutcome.result.retreat_guid==guid or actualOutcome.result.retreats and actualOutcome.result.retreats[guid]) then
            local bounceRout=panel.ruleReceipts[status.joint and jointKey(spec.id,"bounce-rout",guid) or grandKey(spec.id,"bounce-rout")]
            if status.multi_contact then
                for _,g in ipairs(status.contact_groups) do if grandMember(g,guid) then
                    bounceRout=panel.ruleReceipts[grandBattleKey(spec.id,"bounce-rout",g.target,true)] or panel.ruleReceipts[jointKey(spec.id,"bounce-rout",guid)] or bounceRout
                end end
            end
            local routed=actualOutcome.result.rout_guid==guid or actualOutcome.result.retreats and actualOutcome.result.retreats[guid] and rider.state=="pgd" or bounceRout and bounceRout.result.rout_guid==guid
            if spec.paths[guid]~=nil or not rider.charge_active or
                (routed and rider.state~="pgd") or (not routed and rider.state~="disorder") then return fail("grand defeated rider cannot regroup",guid) end
            decisions[guid]={ineligible=true,reason=routed and "rout" or actualOutcome.result.bounce and "bounce" or "flinch"}
        elseif rider then
            if not eligibleRider(rider,true) or not rider.charge_active or not list(spec.paths[guid]) then
                return fail("explicit surviving ordinary rider regroup choice required",guid)
            end
            seen[guid]=true
            local current,spent,steps=rider.hex,0,{}
            local path=spec.paths[guid]
            if #path>0 then
                if liveEnemy then return fail("grand regroup live enemy opportunity requires resolver",guid) end
                local ctx,problem=postContext(api,panel,rider,spec);if not ctx then return problem end
                if #ctx.zones~=0 then return fail("grand regroup zone context changed") end
                local visited={[current]=true}
                for _,to in ipairs(path) do
                    if visited[to] or reserved[to] then return fail("grand regroup routes must be disjoint",guid) end
                    local step,why=postStep(api,panel,rider,guid,ctx,current,to,true);if not step then return why end
                    spent=spent+step.cost;current=to;visited[to]=true;reserved[to]=guid;steps[#steps+1]=step
                end
            end
            local rule=api.cavalry.regroup({unit=normalized(guid,rider),mp_spent=spent,mp_limit=5})
            if rule.status~="ok" or not rule.allowed then return fail("grand regroup rule unresolved",rule) end
            decisions[guid]={rules=rule,steps=steps,declined=#path==0,hex=current}
            if current~=rider.hex then
                moves[guid]={from=rider.hex,to=current};patches[#patches+1]={guid=guid,hex=current}
            end
        elseif status.removed_guid~=guid and not (status.removed_guids and status.removed_guids[guid]) then return fail("grand member removal not verified",guid) end
    end
    for guid in pairs(spec.paths) do if not seen[guid] then return fail("extra grand regroup choice",guid) end end
    local result={status="ok",progress=copy(status.result.progress),decisions=decisions}
    local receipt={kind="grand_charge_regroup",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="grand_charge_regroup",side=d.result.side,
        options={{id="apply",label="落实大冲锋各存活分部重新集结"}},rule_commit=receipt,
        effects={units=patches,log="大冲锋重新集结 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

function M.presentGrandChargeFinish(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or not token(spec.evidence) or type(spec.marker_flipped)~="table" then
        return fail("verified grand charge readiness marker choices required")
    end
    local d=grandLatest(panel,spec.id)
    if not d or panel:resolvePlayerSide(player,{})~=d.result.side then return fail("wrong grand finish player") end
    local id=grandKey(spec.id,"finish")
    local request={id=spec.id,evidence=spec.evidence,marker_flipped=copy(spec.marker_flipped)}
    local duplicate=existing(panel,id,request,player,d.result.side);if duplicate then return duplicate end
    local status=M.grandChargeStatus(api,panel,spec.id)
    if not status.ok or status.stage~="grand_finish_pending" then return fail("grand regroup required before finishing",status) end
    local expected=board(panel)
    local melee=panel.ruleReceipts[grandKey(spec.id,"melee")]
    local fire=panel.ruleReceipts[grandKey(spec.id,"defensive-fire")]
    local regroup=panel.ruleReceipts[grandKey(spec.id,"regroup")]
    local outcome=panel.ruleReceipts[grandKey(spec.id,"outcome")]
    local units,patches,seen={},{},{}
    for _,guid in ipairs(d.request.participants) do
        local rider=expected[guid]
        if rider then
            local decision=regroup.result.decisions[guid]
            local bounceRout=panel.ruleReceipts[status.joint and jointKey(spec.id,"bounce-rout",guid) or grandKey(spec.id,"bounce-rout")]
            local actualOutcome=status.joint and panel.ruleReceipts[jointKey(spec.id,"outcome",guid)] or outcome
            if status.multi_contact then
                for _,g in ipairs(status.contact_groups) do if grandMember(g,guid) then
                    actualOutcome=panel.ruleReceipts[grandBattleKey(spec.id,"outcome",g.target,true)] or panel.ruleReceipts[jointKey(spec.id,"outcome",guid)]
                    bounceRout=panel.ruleReceipts[grandBattleKey(spec.id,"bounce-rout",g.target,true)] or panel.ruleReceipts[jointKey(spec.id,"bounce-rout",guid)] or bounceRout
                end end
            end
            local routed=regroup.result.progress.capacity_routs and regroup.result.progress.capacity_routs[guid] or actualOutcome and (actualOutcome.result.rout_guid==guid or actualOutcome.result.retreats and actualOutcome.result.retreats[guid] and rider.state=="pgd") or bounceRout and bounceRout.result.rout_guid==guid
            local charged=normalized(guid,rider)
            if routed then
                local original=d.postExpected[guid]
                if not decision or not decision.ineligible or rider.state~="pgd" or rider.formation~="pgd"
                    or not original or original.formation~="line" then return fail("grand routed original formation receipt missing",guid) end
                charged.formation=original.formation
            elseif not eligibleRider(rider,true) then return fail("grand surviving rider invalid",guid) end
            if not decision or not rider.charge_active or spec.marker_flipped[guid]~=true then
                return fail("grand surviving marker and regroup receipt required",guid)
            end
            local actualMelee=melee~=nil and (melee.result.rider==guid or melee.result.contributions and melee.result.contributions[guid]~=nil)
            if status.multi_contact then
                for _,g in ipairs(status.contact_groups) do if grandMember(g,guid) then
                    actualMelee=panel.ruleReceipts[grandBattleKey(spec.id,"melee",g.target,true)]~=nil
                end end
            end
            units[#units+1]={unit=charged,
                melee=actualMelee and not d.request.keep_readiness[guid],charge_kind={grand=true}}
            seen[guid]=true
        elseif (status.removed_guid~=guid and not (status.removed_guids and status.removed_guids[guid])) or spec.marker_flipped[guid]~=false then
            return fail("grand removed rider cannot have a flipped marker",guid)
        else seen[guid]=true end
    end
    for guid in pairs(spec.marker_flipped) do if not seen[guid] then return fail("extra grand finish marker choice",guid) end end
    local completed=api.cavalry.completeCharges({phase=d.request.activation.turn,units=units})
    if completed.status~="ok" or #completed.updates~=#units then return fail("grand readiness unresolved",completed) end
    for _,u in ipairs(completed.updates) do
        patches[#patches+1]={guid=u.unit,readiness=u.to,charge_flipped=true,charge_active=false,charge_contact=false}
    end
    local target=melee and melee.result.target or fire and fire.result.target
    if target and expected[target] then patches[#patches+1]={guid=target,charge_targeted=false} end
    if status.multi_contact then
        for _,g in ipairs(status.contact_groups) do if expected[g.target] then patches[#patches+1]={guid=g.target,charge_targeted=false} end end
    end
    for guid,rc in pairs(regroup.result.progress.countercharges or {}) do
        if rc.met and expected[guid] then
            for _,patch in ipairs(patches) do if patch.guid==guid then
                patch.charge_active=false;patch.charge_contact=false;patch.charge_flipped=true
                patch.readiness=expected[guid].readiness=="ready" and "fatigued" or "exhausted"
            end end
        end
    end
    local result={status="complete",progress=copy(regroup.result.progress),readiness=completed,removed_guid=status.removed_guid,removed_guids=copy(status.removed_guids)}
    local receipt={kind="grand_charge_finish",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="grand_charge_finish",side=d.result.side,
        options={{id="apply",label="完成大冲锋群组并落实备战度标记"}},rule_commit=receipt,
        effects={units=patches,log="完成大冲锋 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end

return M
