-- Ordinary single-counter infantry assault declaration and first-round
-- approach/resistance through the real core state machine. Later unresolved
-- stages remain explicit pending choices; no fake successful adapters.
local M={}
local function hexDistance(adapter,from,to)
    if adapter.coords.distance then return adapter.coords.distance(from,to,adapter.grid) end
    local route=adapter.coords.route(from,to,adapter.grid)
    return route.ok and route.steps or nil
end
local function copy(v)
    if type(v)~="table" then return v end
    local r={};for k,x in pairs(v) do r[k]=copy(x) end;return r
end
local function equal(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~="table" then return a==b end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
-- Optional flags such as charge_targeted are absent on untouched counters
-- and explicitly false after a finished charge. Treat those as the same
-- no-flag state without ignoring true values or any other field.
local function sameState(a,b)
    if equal(a,b) then return true end
    if type(a)~="table" or type(b)~="table" then return false end
    local function norm(t)
        local out={}
        for k,v in pairs(t) do if v~=false then out[k]=copy(v) end end
        return out
    end
    return equal(norm(a),norm(b))
end
local function fail(reason,detail)return {ok=false,reason=reason,detail=detail}end
local function token(v)return type(v)=="string" and v~="" and not v:find("|",1,true)end
local function key(id,step)return "assault-"..#id..":"..id..":"..step end
local function roundKey(id,step,round)return key(id,round==2 and "r2-"..step or step) end
local function specialReactionChain(panel,proposalId,ids,startExpected,requireUsed)
    local seen={}
    local decision,casualty
    for _,rid in ipairs(ids or {}) do
        if rid~=proposalId then
            if type(rid)~="string" or seen[rid] then return nil,"special reaction receipt list invalid" end
            seen[rid]=true
            local rr=panel.ruleReceipts[rid]
            if not rr or rr.special_proposal_id~=proposalId or (requireUsed and rr.used~=true) then
                return nil,"special reaction receipt missing or unused"
            end
            if rr.kind=="opportunity_casualty_morale" then
                if casualty then return nil,"special reaction duplicate morale receipt" end
                casualty=rr
            elseif rr.kind=="opportunity_shot" or rr.kind=="opportunity_decline" then
                if decision then return nil,"special reaction duplicate decision receipt" end
                decision=rr
            else
                return nil,"special reaction unexpected receipt kind"
            end
        end
    end
    if not decision then return nil,"special reaction decision missing" end
    local chain=copy(startExpected)
    if not equal(decision.expected,chain) then return nil,"special reaction decision board changed" end
    chain=copy(decision.postExpected or decision.expected)
    if casualty then
        if decision.kind~="opportunity_shot" or not equal(casualty.expected,chain) then
            return nil,"special reaction morale board changed"
        end
        chain=copy(casualty.postExpected or casualty.expected)
    end
    return chain
end
-- An optional multi-reserve decision consists of independently locked
-- attempts followed by an explicit close of that side's remaining choices.
local function reserveAttempts(panel,id,role)
    local out={}
    for _,receipt in pairs(panel.ruleReceipts) do
        local req=receipt.request
        if receipt.kind=="assault_reserve_attempt" and req and req.id==id and req.role==role then
            if not receipt.result or type(receipt.result.sequence)~="number" then return nil end
            out[#out+1]=receipt
        end
    end
    table.sort(out,function(a,b)return a.result.sequence<b.result.sequence end)
    for i,r in ipairs(out) do if r.result.sequence~=i then return nil end end
    return out
end
local function phaseRound(panel,id)
    if panel.ruleReceipts[key(id,"reserves-attacker")] and panel.ruleReceipts[key(id,"reserves-defender")] then return 2 end
    return 1
end
local function bound(panel,guid,st)
    if not panel.adapter or panel.adapter.positions[guid]~=st.hex then return false end
    for other,hex in pairs(panel.adapter.positions) do if other~=guid and hex==st.hex then return false end end
    return true
end
local completedAdvanceInterruption
local findCompletedAdvanceInterruption
local pendingAdvanceInterruption
-- A cohex is supported only by an exact confirmed 16.8.2/11.2
-- receipt order, not by an arbitrary list of nearby counters.
local function assaultStackOrder(panel,id,hex)
    local actual={}
    for guid,pos in pairs(panel.adapter.positions) do if pos==hex then actual[#actual+1]=guid end end
    if #actual==1 then return actual end
    local match
    for _,receipt in pairs(panel.ruleReceipts) do
        if receipt.request and receipt.request.id==id and (receipt.kind=="assault_reserve_attempt" or receipt.kind=="assault_reserve_commit" or receipt.kind=="assault_reserve_decline") then
            for _,u in ipairs(receipt.result.committed or {}) do
                local ordered=u.joined_order
                if type(ordered)=="table" then
                    local current={}
                    for _,guid in ipairs(ordered) do if panel.adapter.positions[guid]==hex then current[#current+1]=guid end end
                    if #current==#actual then
                        local seen={};for _,guid in ipairs(current) do seen[guid]=true end
                        local ok=true;for _,guid in ipairs(actual) do if not seen[guid] then ok=false end end
                        if ok then
                            if match and not equal(match,current) then return nil end
                            match=copy(current)
                        end
                    end
                end
            end
        end
    end
    if not match then
        for _,receipt in pairs(panel.ruleReceipts) do
            if receipt.kind=="assault_declare" and receipt.request and receipt.request.id==id and receipt.result
                and type(receipt.result.defender_stack)=="table" then
                local current={}
                for _,guid in ipairs(receipt.result.defender_stack) do if panel.adapter.positions[guid]==hex then current[#current+1]=guid end end
                if #current==#actual then
                    local seen={};for _,guid in ipairs(current) do seen[guid]=true end
                    local ok=true;for _,guid in ipairs(actual) do if not seen[guid] then ok=false end end
                    if ok then
                        if match and not equal(match,current) then return nil end
                        match=copy(current)
                    end
                end
            end
        end
    end
    return match
end
local function assaultBound(panel,id,guid,st)
    if not st or panel.adapter.positions[guid]~=st.hex then return false end
    local order=assaultStackOrder(panel,id,st.hex)
    if not order then return false end
    for _,g in ipairs(order) do if g==guid then return true end end
    return false
end
-- Real TTS must agree with logical top-to-bottom order. Movement uses
-- hex-center placement, so an actual reserve can physically land on top.
-- Verify actual calibrated hex and strictly descending world heights
-- before the next check/fire. Synthetic fixtures may explicitly opt in.
local function physicalStackOrder(panel,order)
    if #order<2 then return true end
    local previous
    for _,guid in ipairs(order) do
        local expected=panel.adapter.positions[guid]
        if not expected then return false,"stack counter not positioned" end
        local _,obj,point=panel.adapter:_object(guid)
        if not obj or type(point)~="table" or type(point.y)~="number" or point.y~=point.y or point.y==math.huge or point.y==-math.huge then
            return false,"physical stack height unavailable"
        end
        local loc=panel.adapter:_hexFromWorld(point)
        if not loc.ok or loc.ambiguous or loc.hex~=expected then return false,"physical stack counter outside confirmed hex" end
        if previous and previous<=point.y+0.0001 then return false,"rearrange physical stack: verified top counter must be above next counter" end
        previous=point.y
    end
    return true
end
local function verifyPhysicalGroups(panel,orders)
    for _,order in pairs(orders or {}) do
        local byHex={}
        for _,guid in ipairs(order) do
            local hex=panel.adapter.positions[guid]
            if hex then byHex[hex]=byHex[hex] or {};byHex[hex][#byHex[hex]+1]=guid end
        end
        for _,stack in pairs(byHex) do
            local ok,why=physicalStackOrder(panel,stack)
            if not ok then return false,why end
        end
    end
    return true
end
local function ordinary(st,verifiedBuilding)
    return st and (st.arm or st.kind)=="infantry" and (st.formation=="line" or st.formation=="column" or verifiedBuilding==true and st.formation=="general")
        and (st.echelon=="battalion" or st.echelon=="regiment") and not st.multi_hex and not st.removed
        and type(st.strength)=="number" and st.strength>0 and st.points==st.strength
        and (st.state=="good" or st.state=="disorder") and st.morale~=nil
end
-- 16.2.7.4: a multi-hex infantry unit is a legal assault target when all its
-- occupied cells lie in the attacker front. Road-column/march-column cannot
-- assault but, as target, uses its own fire-defense row.
local function multiHexInfantry(st)
    return st and (st.arm or st.kind)=="infantry"
        and (st.formation=="line" or st.formation=="march_column")
        and (st.echelon=="battalion" or st.echelon=="regiment")
        and type(st.cells)=="table" and #st.cells>1 and not st.removed
        and type(st.strength)=="number" and st.strength>0 and st.points==st.strength
        and (st.state=="good" or st.state=="disorder") and st.morale~=nil
end
local function defenderOrdinary(st,verifiedBuilding,multiHex)
    return ordinary(st,verifiedBuilding) or (multiHex==true and multiHexInfantry(st))
end
-- 16.2.8 / 16.5.2 / 19.14.7: ordinary infantry may assault a single-counter
-- cavalry target that could not retreat before assault. It resists
-- automatically, never fires defensively, fights melee at half value while
-- resisting in place, and yields no assault momentum (16.9.3.5). Only the
-- verified line/column fire-defense rows exist for cavalry, and dense
-- targets (>9 points) keep their dedicated resolver. Declaration still
-- requires a good target; disorder is only accepted afterwards so the bound
-- target stays valid once a DD flinch has disordered it (as ordinary targets).
local function cavalryTarget(st)
    return st and (st.arm or st.kind)=="cavalry"
        and (st.formation=="line" or st.formation=="column")
        and (st.echelon=="battalion" or st.echelon=="regiment")
        and not st.multi_hex and not st.removed
        and type(st.strength)=="number" and st.strength>0 and st.strength<=9 and st.points==st.strength
        and (st.state=="good" or st.state=="disorder") and st.morale~=nil
end
-- 4.18 / 16.8.3: open and village-type terrain share the proofread fire
-- defense column; Forest/Marsh/Church force general order and bar reserves.
local function ordinaryAssaultTerrain(terrain)
    if type(terrain)~="table" or (terrain.sub~=nil and terrain.sub~="") then return false end
    return ({Clear=true,Orchard=true,Cultivated=true,Brush=true,Village=true})[terrain.terrain]==true
end
local function specialBuildingDefense(api,defense,terrain)
    local title=api.title_terrain
    local lookup=title and title.special_building_defense_row
    local raw=title and title.provenance and api.table(title.provenance.table)
    local value
    if lookup and raw and raw.status=="proofread" then for _,row in ipairs(raw.rows) do
        if row.group==lookup.group and row.formation==lookup.formation then value=tonumber(row.cells[title.columns.special_building]) end
    end end
    if not value or value<=0 then return false end
    defense.rows["infantry|general"]=defense.rows["infantry|general"] or {cells={}}
    for _,dir in ipairs({"front","flank","rear"}) do defense.rows["infantry|general"].cells[terrain.."|"..dir]={defense=value} end
    return true
end
local function existing(panel,id,request,side,player)
    local receipt=panel.ruleReceipts[id]
    local current=panel.current and panel.current.action
    if not receipt and current and current.id==id then receipt=current.rule_commit end
    if not receipt then return nil end
    if panel:resolvePlayerSide(player,{})~=side then return fail("wrong or unmapped assault player") end
    if not equal(receipt.request,request) then return fail("assault receipt conflict") end
    return {ok=true,duplicate=true,action_id=id,result=copy(receipt.result)}
end
-- 13.2.6: 溃退单位用剩余移动力尝试抵达距所有敌方战斗单位至少 15 格的掩蔽处。
-- 一旦路径出现 ≥15 格的格子，其后每一格都必须保持该距离（不得再折回 15 格内）。
-- 返回 true（进入 ≥15 段）、false（全程 <15）或 nil,reason。
local function routStaysBeyond15(path,enemies,distance)
    local crossed=false
    for _,hex in ipairs(path) do
        local nearest
        for _,enemy in ipairs(enemies) do
            local n=distance(hex,enemy.hex)
            if not n then return nil,"distance_missing" end
            nearest=not nearest and n or math.min(nearest,n)
        end
        if not nearest then return nil,"distance_missing" end
        if nearest>=15 then crossed=true
        elseif crossed then return nil,"reentered" end
    end
    return crossed
end
function M.declare(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or not token(spec.id) or not token(spec.attacker)
        or not token(spec.defender) or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed assault declaration required")
    end
    local attacker,defender=panel:unitState(spec.attacker),panel:unitState(spec.defender)
    if not attacker or not defender or attacker.side==defender.side or panel:resolvePlayerSide(player,{})~=attacker.side then
        return fail("wrong or unmapped assault player")
    end
    local special=spec.special_building_reviewed==true
    local buildingTerrain,defenderStack
    if special then
        local map=spec.map or api.newTitleMap(spec.edge_review)
        local t=map and map.terrain(defender.hex)
        local title=api.title_terrain
        local row=title and title.hexes and type(t)=="table" and title.hexes[t.terrain]
        if defender.formation~="general" or not row or not title.columns
            or row.fire_defense_column~=title.columns.special_building or (t.sub~=nil and t.sub~="") then
            return fail("verified title special building and general defender required")
        end
        buildingTerrain=t.terrain
        local cohex={}
        for guid,hex in pairs(panel.adapter.positions) do
            if hex==defender.hex and guid~=spec.attacker then cohex[#cohex+1]=guid end
        end
        if #cohex==1 then
            if spec.defender_stack~=nil or spec.defender_stack_reviewed~=nil or spec.defender_stack_evidence~=nil then
                return fail("defender stack evidence unnecessary for a lone counter")
            end
            defenderStack={spec.defender}
        else
            local given=spec.defender_stack
            local givenList=type(given)=="table"
            if givenList then for i=1,#cohex do if given[i]==nil then givenList=false end end end
            if not givenList or #given~=#cohex or given[1]~=spec.defender
                or spec.defender_stack_reviewed~=true or not token(spec.defender_stack_evidence) then
                return fail("reviewed top-to-bottom special-building defender stack required")
            end
            local actualSet={};for _,guid in ipairs(cohex) do actualSet[guid]=true end
            local seen={}
            for _,guid in ipairs(given) do
                if seen[guid] or not actualSet[guid] then return fail("defender stack does not match cohex counters",guid) end
                seen[guid]=true
                local st=panel:unitState(guid)
                if not ordinary(st,true) or st.state~="good" or st.side~=defender.side
                    or st.formation~="general" or not equal(st.facing,defender.facing) then
                    return fail("special-building defender stack must share verified general order and facing",guid)
                end
            end
            local physicalRequired=panel.adapter.opts and panel.adapter.opts.validateObjects~=false
            if physicalRequired then
                local ok,why=physicalStackOrder(panel,given);if not ok then return fail(why) end
            end
            defenderStack=copy(given)
        end
    end
    local request={id=spec.id,attacker=spec.attacker,defender=spec.defender,context_reviewed=true,evidence=spec.evidence,special_building_reviewed=spec.special_building_reviewed,
        defender_stack=copy(spec.defender_stack),defender_stack_reviewed=spec.defender_stack_reviewed,defender_stack_evidence=spec.defender_stack_evidence}
    local id=key(spec.id,"declare")
    local duplicate=existing(panel,id,request,attacker.side,player)
    if duplicate then return duplicate end
    local multiDef=false
    if not special and multiHexInfantry(defender) then
        local seenCell,cellOrder={},{}
        for _,cell in ipairs(defender.cells) do
            if seenCell[cell] or cell==attacker.hex or not panel.adapter.coords.parseHex(cell) then return fail("multi-hex defender cells invalid",cell) end
            if #cellOrder>0 and not panel.adapter.coords.adjacent(cellOrder[#cellOrder],cell,panel.adapter.grid) then
                return fail("multi-hex defender cells must be contiguous",cell)
            end
            seenCell[cell]=true;cellOrder[#cellOrder+1]=cell
            local direction
            for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
                if panel.adapter.coords.neighbor(attacker.hex,dir,panel.adapter.grid)==cell then direction=dir end
            end
            if not direction or api.move.edgeRelation(attacker.facing,direction)~="front" then
                return fail("16.2.7.4 multi-hex defender requires every occupied cell in attacker front",cell)
            end
        end
        if not seenCell[defender.hex] then return fail("multi-hex defender anchor cell missing from cells",defender.hex) end
        for otherGuid,hex in pairs(panel.adapter.positions) do
            if otherGuid~=spec.defender and seenCell[hex] then
                local other=panel:unitState(otherGuid)
                local arm=other and (other.arm or other.kind)
                if arm=="infantry" or arm=="cavalry" or arm=="artillery" then return fail("multi-hex defender cell occupied",otherGuid) end
            end
        end
        multiDef=true
    end
    local attackerAlone=special and #defenderStack==1 or not special
    if multiHexInfantry(attacker) then
        return fail("16.2.7.1 multi-hex attacker split-target assault resolver required")
    end
    local cavalryDef=not special and not multiDef and not ordinary(defender) and cavalryTarget(defender)
    if not ordinary(attacker) or not (special and ordinary(defender,special) or multiDef or ordinary(defender) or cavalryDef) or attacker.state~="good" or defender.state~="good"
        or not bound(panel,spec.attacker,attacker) or not (attackerAlone and bound(panel,spec.defender,defender) or special)
        or attacker.in_assault~=false or attacker.assault_target~=false or defender.in_assault~=false or defender.assault_target~=false then
        return fail("ordinary single-counter assault state required")
    end
    if not special and not multiDef and spec.defender_stack~=nil then return fail("ordinary terrain joined defender uses reserve commitment") end
    for _,guid in ipairs(defenderStack or {spec.defender}) do
        local st=panel:unitState(guid)
        if st.in_assault~=false or st.assault_target~=false then return fail("ordinary single-counter assault state required",guid) end
    end
    local nearest
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or not token(st.side) then return fail("complete board combat identities required",guid) end
        local arm=st.arm or st.kind
        if st.side~=attacker.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and not st.removed then
            if type(st.strength)~="number" then return fail("enemy strength missing",guid) end
            if st.strength>0 then
                local steps=hexDistance(panel.adapter,attacker.hex,hex)
                if not steps or steps<1 then return fail("approach distance unresolved",guid) end
                nearest=not nearest and steps or math.min(nearest,steps)
            end
        end
    end
    if not nearest or nearest>6 then return fail("ordinary approach distance outside 1–6") end
    local result={status="declared",assault_id=spec.id,attacker=spec.attacker,defender=spec.defender,
        target_hex=defender.hex,approach_distance=nearest,special_building=special or nil,building_terrain=buildingTerrain,
        multi_hex_defender=multiDef or nil,defender_cells=multiDef and copy(defender.cells) or nil,
        cavalry_target=cavalryDef or nil,
        defender_stack=(special and #defenderStack>1) and copy(defenderStack) or nil}
    local expected={[spec.attacker]=attacker}
    local effects={{guid=spec.attacker,in_assault=true}}
    for _,guid in ipairs(defenderStack or {spec.defender}) do
        expected[guid]=panel:unitState(guid)
        effects[#effects+1]={guid=guid,assault_target=true}
    end
    local receipt={kind="assault_declare",request=request,result=result,expected=expected}
    local action=panel.session.newAction({id=id,step="assault_declare",side=attacker.side,
        options={{id="apply",label="宣告突击及接近距离 "..nearest}},rule_commit=receipt,
        effects={units=effects,log="突击宣告 "..spec.id.." 接近距离 "..nearest}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local multiAdvanceProgress
local function groupAdvancePrefix(groupId)return "group-advance-"..#groupId..":"..groupId.."-" end
local function verifiedPendingInterruption(panel,id,guid,st,api)
    if not st or not (st.strength==0 or st.state=="pgd") then return false end
    for proposalId,proposal in pairs(panel.ruleReceipts) do
        if type(proposal)=="table" and proposal.kind=="assault_advance_proposal"
            and proposal.request and proposal.request.id==id and proposal.guid==guid then
            if proposal.used~=true then
                local proof=completedAdvanceInterruption(api,panel,proposalId,guid)
                if proof.ok and proof.mover_state and sameState(st,proof.mover_state) then return true end
                if proposal.request.sequence~=nil then
                    for _,rec in pairs(panel.ruleReceipts) do
                        if rec.special_proposal_id==proposalId and rec.used~=true and rec.postExpected
                            and ((st.strength==0 and rec.kind=="opportunity_shot") or (st.state=="pgd" and rec.kind=="opportunity_casualty_morale"))
                            and equal(rec.postExpected[guid],st) and panel.adapter.positions[guid]==st.hex then return true end
                    end
                end
            end
            -- After the cancellation receipt is confirmed the proposal is used;
            -- the durable interruption proof still binds the removed/PGD mover
            -- to this assault until cleanup completes.
            for _,rec in pairs(panel.ruleReceipts) do
                if type(rec)=="table" and (rec.kind=="assault_advance" or rec.kind=="assault_fire_vacancy_advance")
                    and rec.request and rec.request.id==id and type(rec.result)=="table" then
                    local proof=rec.result.interruption or rec.result.interrupted
                    local receiptPid=rec.reaction_proposal_id or rec.result.proposal_id
                    if type(proof)=="table" and proof.ok and receiptPid==proposalId
                        and proof.mover_state and sameState(st,proof.mover_state) then return true end
                end
            end
        end
    end
    return false
end
pendingAdvanceInterruption=function(api,panel,id,guid)
    local best
    for proposalId,proposal in pairs(panel.ruleReceipts or {}) do
        if type(proposal)=="table" and proposal.kind=="assault_advance_proposal" and proposal.used~=true
            and proposal.request and proposal.request.id==id and proposal.guid==guid then
            local proof=completedAdvanceInterruption(api,panel,proposalId,guid)
            if proof.ok then
                local seq=tonumber(proposal.request.sequence or 1) or 1
                if not best or seq<best.sequence or (seq==best.sequence and proposalId<best.proposal_id) then
                    best={proof=proof,proposal_id=proposalId,proposal=proposal,sequence=seq}
                end
            end
        end
    end
    if best then return best.proof,best.proposal_id,best.proposal end
end
-- 16.1.1: an independent group without an attacker after simultaneous
-- fire has no melee. Preserve its original members for cleanup, and only
-- exclude a fully extinguished, single-counter attack when every other
-- counter in its independent group is still present. Other zero-strength
-- layouts (including a vacant defender hex) require separate resolvers.
local function partialGroupedFire(panel,id)
    if phaseRound(panel,id)~=2 then return nil end
    local grouped=panel.ruleReceipts[key(id,"group-plan")]
    local ex=panel.ruleReceipts[roundKey(id,"fire-exchange",2)]
    if not grouped or grouped.kind~="assault_group_plan" or not ex or ex.kind~="assault_multi_exchange"
        or not ex.postExpected then return nil end
    local dead,excluded,pending,vacant={},{},{},{}
    local live=0
    local eliminatedRole
    for _,g in ipairs(grouped.result.groups) do
        if #g.attacker~=1 then return nil end
        local special=g.special_building==true
        if not special and #g.defender~=1 then return nil end
        local a=ex.postExpected[g.attacker[1]]
        if not a or a.strength<0 then return nil end
        local deadDefs={};local liveDefs=0
        for _,dguid in ipairs(g.defender) do
            local b=ex.postExpected[dguid]
            if not b or b.strength<0 then return nil end
            if b.strength==0 then deadDefs[#deadDefs+1]={id=dguid,st=b} else liveDefs=liveDefs+1 end
        end
        if special and #deadDefs>0 and liveDefs>0 then return nil end
        if a.strength==0 then
            if liveDefs==0 and #deadDefs>0 then return nil end
            if eliminatedRole=="defender" then return nil end
            eliminatedRole="attacker";dead[g.attacker[1]]=a;excluded[g.id]=true
        elseif liveDefs==0 and #deadDefs>0 then
            if eliminatedRole=="attacker" then return nil end
            eliminatedRole="defender";excluded[g.id]=true;vacant[g.id]=true
            for _,entry in ipairs(deadDefs) do dead[entry.id]=entry.st end
        else live=live+1 end
    end
    if not next(dead) or live==0 then return nil end
    for guid,expected in pairs(dead) do
        local now=panel:unitState(guid)
        local gone=panel.ruleReceipts["eliminate-"..guid]
        if now and now.removed then
            if not gone or gone.kind~="elimination" or panel.adapter.positions[guid]~=nil
                or not equal(gone.expected[guid],expected) or not equal(gone.postExpected[guid],now) then
                return nil,fail("partial group fire removal proof missing",guid)
            end
        elseif gone or not equal(now,expected) or panel.adapter.positions[guid]~=expected.hex then
            return nil,fail("partial group fire casualty changed",guid)
        else pending[#pending+1]=guid end
    end
    table.sort(pending)
    return {dead=dead,excluded=excluded,pending=pending,vacant=vacant,eliminated_role=eliminatedRole}
end
local function declaration(panel,id,api)
    local d=panel.ruleReceipts[key(id,"declare")]
    if not d then return nil,nil,nil,fail("confirmed assault declaration required") end
    local a,b=panel:unitState(d.result.attacker),panel:unitState(d.result.defender)
    local applied=panel.ruleReceipts[roundKey(id,"outcome",phaseRound(panel,id))] or panel.ruleReceipts[key(id,"outcome")]
    local surrendered=applied and applied.result.surrender_guid
    local routed=applied and applied.result.rout_guid
    local groupRouted,groupSurrendered,groupAdvancing,groupMomentumRemoved,groupEliminated={},{},{},{},{}
    for _,role in ipairs({"attacker","defender"}) do
        local result=panel.ruleReceipts[key(id,"group-results-"..role)]
        if result then
            for guid in pairs(result.result.routed_guids or {}) do groupRouted[guid]=true end
            for guid in pairs(result.result.surrender_guids or {}) do groupSurrendered[guid]=true end
            -- 13.2.4/13.2.7/16.7.3+10.5：组结果撤退消灭走 removed=true 收据，不是投降移除。
            for guid in pairs(result.result.eliminated_guids or {}) do groupEliminated[guid]=true end
        end
    end
    local grouped=panel.ruleReceipts[key(id,"group-plan")]
    if grouped then
        for _,g in ipairs(grouped.result.groups) do
            local p=multiAdvanceProgress(panel,id,groupAdvancePrefix(g.id))
            if p then
                for _,guid in ipairs(g.attacker) do groupAdvancing[guid]=true end
                for guid,kind in pairs(p.progress.interrupted or {}) do if kind=="eliminated" then groupSurrendered[guid]=true elseif kind=="pgd" then groupRouted[guid]=true end end
                for guid in pairs(p.defender_removals or {}) do groupSurrendered[guid]=true;groupMomentumRemoved[guid]=true end
                if p.progress.defender_eliminated and not next(p.defender_removals or {}) then groupSurrendered[g.defender[1]]=true;groupMomentumRemoved[g.defender[1]]=true end
            end
        end
    end
    local advance=multiAdvanceProgress(panel,id)
    local momentumRemoval=advance and advance.progress and advance.progress.defender_eliminated
    if momentumRemoval then surrendered=d.result.defender end
    if advance then for guid,kind in pairs(advance.progress.interrupted or {}) do if kind=="eliminated" then groupSurrendered[guid]=true elseif kind=="pgd" then groupRouted[guid]=true end end end
    local fire,fireError=partialGroupedFire(panel,id)
    if fireError then return nil,nil,nil,fireError end
    local function valid(guid,st,flag)
        if fire and fire.dead[guid] then return true end
        if flag=="in_assault" and verifiedPendingInterruption(panel,id,guid,st,api) then return true end
        if surrendered==guid or groupSurrendered[guid] or (applied and applied.result.surrender_guids and applied.result.surrender_guids[guid]) then
            local position=st and (assaultBound(panel,id,guid,st) or ((momentumRemoval and guid==d.result.defender or groupMomentumRemoved[guid]) and panel.adapter.positions[guid]==st.hex))
            return st and st.strength==0 and st.points==0 and st[flag]==false
                and (st.removed==true and panel.adapter.positions[guid]==nil or st.removed~=true and position)
        end
        if groupEliminated[guid] or (applied and applied.result.eliminated_guids and applied.result.eliminated_guids[guid]) then
            return st and st.strength==0 and st.points==0 and st[flag]==false
                and st.removed==true and panel.adapter.positions[guid]==nil
        end
        if routed==guid or groupRouted[guid] or (applied and applied.result.routed_guids and applied.result.routed_guids[guid]) then
            return st and st.strength>0 and st.points==st.strength and st.state=="pgd" and st.formation=="pgd"
                and st[flag]==true and assaultBound(panel,id,guid,st)
        end
        local staged=flag=="in_assault" and panel.ruleReceipts[key(id,"multi-advance-plan")]
        local positioned=st and ((staged or groupAdvancing[guid]) and panel.adapter.positions[guid]==st.hex or assaultBound(panel,id,guid,st))
        local verifiedSpecial=flag=="assault_target" and d.result.special_building or flag=="in_assault" and panel.ruleReceipts[roundKey(id,"advance",phaseRound(panel,id))] and panel.ruleReceipts[roundKey(id,"advance",phaseRound(panel,id))].result.special_building
        local targetShaped=defenderOrdinary(st,verifiedSpecial,flag=="assault_target" and d.result.multi_hex_defender)
            or (flag=="assault_target" and d.result.cavalry_target==true and cavalryTarget(st))
        return targetShaped and st[flag]==true and positioned
    end
    if not valid(d.result.attacker,a,"in_assault") or not valid(d.result.defender,b,"assault_target")
        or (not applied and not (fire and fire.dead[d.result.defender]) and b.hex~=d.result.target_hex) then
        return nil,nil,nil,fail("assault contact changed; special resolver required")
    end
    return d,a,b
end
-- 16.2.7.2: separate attacker stacks versus one ordinary defender.
-- A single-hex line has only two fronts (12.6.3); a column has three
-- consecutive fronts (12.4.1). Other layouts remain explicitly pending.
local function multiPlan(api,panel,id,d,a,b)
    local attack=panel.ruleReceipts[key(id,"reserves-attacker")]
    local defend=panel.ruleReceipts[key(id,"reserves-defender")]
    if not attack or not defend or #(defend.result.committed or {})~=0 then return nil end
    local committed=attack.result.committed or {}
    if #committed<1 or #committed>2 or not ordinary(a) or not ordinary(b) then return nil end
    local dirs={"E","SE","SW","W","NW","NE"}
    local function frontal(from,to)
        if not panel.adapter.coords.adjacent(from.hex,to.hex,panel.adapter.grid) then return false end
        for _,dir in ipairs(dirs) do
            if panel.adapter.coords.neighbor(from.hex,dir,panel.adapter.grid)==to.hex then
                return api.move.edgeRelation(from.facing,dir)=="front"
            end
        end
        return false
    end
    if #committed==2 then
        if b.formation~="column" or type(b.facing)~="table" then return nil end
        local center=b.facing.edge or b.facing.front_edge
        local valid=false
        for i,dir in ipairs(dirs) do
            if dir==center then
                local fronts={[dirs[(i+4)%6+1]]=true,[dir]=true,[dirs[i%6+1]]=true}
                valid=true
                for _,edge in ipairs(dirs) do
                    if (api.move.edgeRelation(b.facing,edge)=="front")~=(fronts[edge]==true) then valid=false end
                end
            end
        end
        if not valid then return nil end
    end
    local plan={attacker={d.result.attacker},defender={d.result.defender},states={[d.result.attacker]=a,[d.result.defender]=b}}
    if a.hex==b.hex or not frontal(a,b) or not frontal(b,a) then return nil end
    local occupied={[a.hex]=d.result.attacker,[b.hex]=d.result.defender}
    for _,entry in ipairs(committed) do
        local guid=entry.id
        if not token(guid) or plan.states[guid] then return nil end
        local unit=panel:unitState(guid)
        if not ordinary(unit) or unit.side~=a.side or unit.in_assault~=true or not bound(panel,guid,unit)
            or occupied[unit.hex] or not frontal(unit,b) or not frontal(b,unit) then return nil end
        occupied[unit.hex]=guid
        plan.attacker[#plan.attacker+1]=guid
        plan.states[guid]=unit
    end
    if #committed==2 then
        -- Never treat a larger stack as if its other counters did not exist.
        for guid,hex in pairs(panel.adapter.positions) do
            if occupied[hex] and occupied[hex]~=guid then return nil end
        end
    end
    return plan
end
-- The reserve opportunity is bound to the original commitment ID;
-- its receipts are not consumed or shared with post-assault advances.
local function pendingReserveReaction(panel,id)
    local found,foundId,foundIndex
    for k,r in pairs(panel.ruleReceipts) do
        if r.kind=="assault_reserve_reaction_proposal" and r.request.id==id and not panel.ruleReceipts[r.result.commit_id] and r.used~=true then
            local index=r.result.window_index or 1
            if found then
                if index==foundIndex then return nil,nil,fail("multiple pending reserve reactions") end
                if index>foundIndex then found,foundId,foundIndex=r,k,index end
            else found,foundId,foundIndex=r,k,index end
        end
    end
    return found,foundId
end
local function pendingChoice(name)
    return {status="pending",reason=name.."_pending",pending_choice={decision_id=name,options={}}}
end
-- Durable staged advance: the initial entry and any mandatory displacement
-- are separately committed physical moves. A pending reaction may be resolved
-- only against its original proposal, never by editing the earlier outcome.
local positionSnapshot
-- One proposal per actual opportunity, all bound to the same advance.
-- A later window exists only after the preceding receipt was consumed.
local function advanceWindow(panel,root)
    local current,rec,index=root,panel.ruleReceipts[root],1
    while rec and rec.used and rec.result and rec.result.window_count and index<rec.result.window_count do
        index=index+1
        local nextId=root.."-window-"..index.."-proposal"
        local nextRec=panel.ruleReceipts[nextId]
        if not nextRec or not nextRec.consumed_receipts or nextRec.consumed_receipts[1]~=current
            or not equal(nextRec.request,rec.request) or nextRec.guid~=rec.guid then break end
        current,rec=nextId,nextRec
    end
    return current,rec,index
end

multiAdvanceProgress=function(panel,id,prefix)
    prefix=prefix or "multi-advance-"
    local plan=panel.ruleReceipts[key(id,prefix.."plan")]
    if not plan then return nil end
    local latest=plan
    local nextSeq=1
    local momentumRemoval
    local interruptions,defenderRemovals={},{}
    while panel.ruleReceipts[key(id,prefix.."step-"..nextSeq)] do
        latest=panel.ruleReceipts[key(id,prefix.."step-"..nextSeq)]
        if latest.result.progress.defender_eliminated and not momentumRemoval then momentumRemoval=latest end
        for guid,kind in pairs(latest.result.progress.interrupted or {}) do if not interruptions[guid] then interruptions[guid]={kind=kind,receipt=latest} end end
        for guid in pairs(latest.result.progress.momentum_surrendered or {}) do if not defenderRemovals[guid] then defenderRemovals[guid]=latest end end
        nextSeq=nextSeq+1
        if nextSeq>30 then return nil end
    end
    return {plan=plan,latest=latest,next_sequence=nextSeq,progress=copy(latest.result.progress),momentum_removal=momentumRemoval,interruptions=interruptions,defender_removals=defenderRemovals}
end
-- 16.1.1 steps 3b, 6 and 8: simultaneous fire can leave no attackers.
-- Do not roll melee for a nonexistent side, or represent the casualties as
-- a fake AS/DS table result. Each zero-strength object still needs its own
-- exact confirmed physical-elimination receipt before cleanup is allowed.
local function terminalOrdinaryFire(api,panel,id)
    if phaseRound(panel,id)~=1 then return nil end
    local d=panel.ruleReceipts[key(id,"declare")]
    local ex=panel.ruleReceipts[key(id,"fire-exchange")]
    if not d or d.kind~="assault_declare" or not ex or ex.kind~="assault_fire_exchange"
        or not ex.postExpected then return nil end
    local a,b=d.result.attacker,d.result.defender
    local beforeA,beforeB=ex.postExpected[a],ex.postExpected[b]
    if not beforeA or not beforeB or (beforeA.strength~=0 and beforeB.strength~=0) then return nil end
    if panel.ruleReceipts[key(id,"melee")] or panel.ruleReceipts[key(id,"outcome")] then
        return fail("terminal fire cannot have melee or outcome receipts")
    end
    local pending={}
    local previous,sequence=nil,0
    local function isChargeCancel(rec)
        if not rec or type(rec.result)~="table" then return false end
        return rec.result.cancelled=="opportunity_charge"
            or (rec.result.cancelled==true and type(rec.result.progress)=="table"
                and rec.result.progress.cancelled=="opportunity_charge")
    end
    if beforeA.strength>0 and beforeB.strength==0 then
        while panel.ruleReceipts[key(id,"fire-advance-"..sequence)] do
            local rec=panel.ruleReceipts[key(id,"fire-advance-"..sequence)]
            local old=previous and previous.postExpected[a] or beforeA
            if previous and isChargeCancel(previous) then
                return fail("fire advance receipt chain invalid")
            end
            local cancelledCharge=isChargeCancel(rec)
            if rec.kind~="assault_fire_vacancy_advance" or not rec.expected or not rec.postExpected
                or rec.request.sequence~=sequence then return fail("fire advance receipt chain invalid") end
            if not cancelledCharge then
                if not sameState(rec.expected[a],old) then return fail("fire advance receipt chain invalid") end
            else
                local proof=rec.result.interruption
                if type(proof)~="table" or proof.ok~=true
                    or not rec.result.progress or rec.result.progress.complete~=true then
                    return fail("fire advance charge cancellation proof missing")
                end
            end
            previous=rec;sequence=sequence+1
            if sequence>20 then return fail("fire advance receipt sequence too long") end
        end
    end
    local advance=beforeA.strength>0 and beforeB.strength==0
    local cancelledPrevious=isChargeCancel(previous)
    for _,guid in ipairs({a,b}) do
        local expected,current=ex.postExpected[guid],panel:unitState(guid)
        if guid==a and previous and not cancelledPrevious then expected=previous.postExpected[a] end
        if not current then return fail("terminal fire participant missing",guid) end
        local charged=false
        if guid==a and cancelledPrevious then
            local proof=previous.result.interruption
            local mover=proof and proof.mover_state
            if mover then
                if not sameState(current,mover)
                    or (mover.removed and panel.adapter.positions[guid]~=nil)
                    or (not mover.removed and (not mover.hex or panel.adapter.positions[guid]~=mover.hex)) then
                    return fail("terminal fire charge mover changed",guid)
                end
            else
                local st=previous.postExpected[a]
                if not st or not sameState(current,st) or not bound(panel,guid,current) then
                    return fail("terminal fire charge mover changed",guid)
                end
            end
            charged=true
        end
        if not charged then
            if not expected then return fail("terminal fire snapshot missing",guid) end
            if expected.strength==0 then
                local gone=panel.ruleReceipts["eliminate-"..guid]
                if current.removed then
                    if not gone or gone.kind~="elimination" or panel.adapter.positions[guid]~=nil
                        or not equal(gone.expected[guid],expected) or not equal(gone.postExpected[guid],current) then
                        return fail("terminal fire elimination receipt missing or changed",guid)
                    end
                elseif gone or not sameState(current,expected) or not bound(panel,guid,current) then
                    return fail("terminal fire casualty snapshot changed",guid)
                else pending[#pending+1]=guid end
            elseif not sameState(current,expected) or not bound(panel,guid,current) then
                local proof=guid==a and advance and pendingAdvanceInterruption(api,panel,id,guid) or nil
                local mover=type(proof)=="table" and proof.mover_state or nil
                if not mover or not sameState(current,mover)
                    or (mover.removed and panel.adapter.positions[guid]~=nil)
                    or (not mover.removed and (not mover.hex or panel.adapter.positions[guid]~=mover.hex)) then
                    return fail("terminal fire survivor snapshot changed",guid)
                end
            end
        end
    end
    local complete=previous and (previous.result.progress.complete==true or cancelledPrevious)
    return {ok=true,assault_id=id,round=1,stage=#pending>0 and "fire_elimination_removal" or advance and not complete and "post_advance" or "cleanup",
        guid=pending[1],guids=pending,terminal_fire=true,fire_vacancy=advance,next_sequence=sequence,
        progress=previous and copy(previous.result.progress) or nil,
        reason=advance and "all_defenders_eliminated_by_fire" or "all_attackers_eliminated_by_fire"}
end
-- Second-round grouped simultaneous fire may remove every attacker.
-- 16.1.1: no surviving attackers means no melee roll; use the exact
-- exchange ledger and confirmed real removals, not a fabricated AS.
local function terminalGroupedFire(panel,id)
    if phaseRound(panel,id)~=2 then return nil end
    local grouped=panel.ruleReceipts[key(id,"group-plan")]
    local ex=panel.ruleReceipts[roundKey(id,"fire-exchange",2)]
    if not grouped or grouped.kind~="assault_group_plan" or not ex or ex.kind~="assault_multi_exchange"
        or not ex.postExpected or not grouped.result.participants then return nil end
    local participants=grouped.result.participants
    if #participants.attacker==0 or #participants.defender==0 then return fail("terminal grouped fire participants missing") end
    for _,guid in ipairs(participants.attacker) do
        local st=ex.postExpected[guid]
        if not st then return fail("terminal grouped attacker receipt missing",guid) end
        if st.strength~=0 then return nil end
    end
    if panel.ruleReceipts[roundKey(id,"melee",2)] or panel.ruleReceipts[roundKey(id,"outcome",2)]
        or panel.ruleReceipts[key(id,"group-results-attacker")] or panel.ruleReceipts[key(id,"group-results-defender")] then
        return fail("terminal grouped fire must not have melee or outcome receipts")
    end
    local expected=copy(ex.postExpected)
    local pending={}
    for _,role in ipairs({"attacker","defender"}) do
        for _,guid in ipairs(participants[role]) do
            local st,now=ex.postExpected[guid],panel:unitState(guid)
            if not st or not now then return fail("terminal grouped fire participant missing",guid) end
            if st.strength==0 then
                local gone=panel.ruleReceipts["eliminate-"..guid]
                if now.removed then
                    if not gone or gone.kind~="elimination" or panel.adapter.positions[guid]~=nil
                        or not equal(gone.expected[guid],st) or not equal(gone.postExpected[guid],now) then
                        return fail("terminal grouped fire physical removal missing",guid)
                    end
                    expected[guid]=nil
                elseif gone or not equal(now,st) or panel.adapter.positions[guid]~=st.hex then
                    return fail("terminal grouped fire zero-strength snapshot changed",guid)
                else pending[#pending+1]=guid end
            elseif not equal(now,st) or panel.adapter.positions[guid]~=st.hex then return fail("terminal grouped fire survivor snapshot changed",guid) end
        end
    end
    local board=positionSnapshot(panel)
    if not board or not equal(board,expected) then return fail("terminal grouped fire board changed") end
    if grouped.result.physical_order_required then
        local ok,why=verifyPhysicalGroups(panel,grouped.result.stack_orders)
        if not ok then return fail(why) end
    end
    table.sort(pending)
    return {ok=true,assault_id=id,round=2,stage=#pending>0 and "fire_elimination_removal" or "cleanup",
        guid=pending[1],guids=pending,terminal_fire=true,multi_unit=true,multi_group=true,
        groups=copy(grouped.result.groups),participants=copy(participants),reason="all_grouped_attackers_eliminated_by_fire"}
end
-- 16.9: all independent defender hexes vacated by actual round-two
-- simultaneous fire, without a melee result. In this slice each group
-- contains one ordinary attacker and defender, with no other live enemy.
-- Require actual removals, then lock and finish each group's advance in
-- original group order. Don't use invented DS or alter surviving order.
local function groupedFirePrefix(gid)return "group-fire-advance-"..#gid..":"..gid.."-" end
local function vacancyOutcomeSide(code)
    if code=="AS" or code=="AR" or code=="AD1" or code:match("^AD[1-9]%d*$") then return "attacker" end
    if code=="DS" or code=="DR" or code=="DD1" or code:match("^DD[1-9]%d*$") then return "defender" end
    return nil
end
local function vacancySurvivorsSide(melee,wanted)
    if not melee or melee.kind~="assault_group_melee" or #melee.result.outcomes==0 then return false end
    local found=false
    for _,r in ipairs(melee.result.outcomes) do
        if r.code~="blank" then
            local side=vacancyOutcomeSide(r.code)
            if not side then return false end
            if side==wanted then found=true end
        end
    end
    return found
end
local function vacancySurvivorsAttackerLoss(melee)
    return vacancySurvivorsSide(melee,"attacker")
end
-- Independent ordinary defender defeats can share the same surviving blank
-- groups with attacker losses (16.1.1 step 5d applies all group results
-- simultaneously). Other live enemy combat units may exist outside the
-- fire-vacated groups; their actual post-melee state supplies the influence
-- geometry later, so they no longer invalidate the loser own result family.
local function vacancySurvivorsDefenderLoss(panel,id,melee)
    if not melee or melee.kind~="assault_group_melee" or #melee.result.outcomes==0 then return false end
    local gp=panel.ruleReceipts[key(id,"group-plan")]
    local ex=panel.ruleReceipts[roundKey(id,"fire-exchange",2)]
    if not gp or not ex or not ex.postExpected then return false end
    local defenders,side={},nil
    for _,g in ipairs(gp.result.groups) do
        if g.special_building then
            local live=false
            for _,dguid in ipairs(g.defender) do
                local b=ex.postExpected[dguid]
                if not b or b.strength<0 then return false end
                if b.strength>0 then live=true end
            end
            if live then return false end
        else
            if #g.attacker~=1 or #g.defender~=1 then return false end
            local a,b=ex.postExpected[g.attacker[1]],ex.postExpected[g.defender[1]]
            if not ordinary(a) or not b or (b.strength~=0 and not ordinary(b)) or (side and side~=a.side) then return false end
            side=a.side
            defenders[g.defender[1]]=b.strength>0
        end
    end
    local seen,found={},false
    for _,r in ipairs(melee.result.outcomes) do
        local def=r.group and r.group.defender
        if not def or #def~=1 or not defenders[def[1].id] or seen[def[1].id] then return false end
        seen[def[1].id]=true
        if r.code~="blank" then
            local outcomeSide=vacancyOutcomeSide(r.code)
            if not outcomeSide then return false end
            if outcomeSide=="defender" then found=true end
        end
    end
    return found
end
local function vacancyEnemyInfluenceState(u)
    local arm=u and (u.arm or u.kind)
    if arm~="infantry" and arm~="cavalry" and arm~="artillery" then return nil end
    if u.state=="pgd" then
        if u.formation=="pgd" and type(u.facing)=="table" and u.facing.all_around==true and u.remaining_mp==0 then return "pgd" end
        return nil
    end
    if u.removed or type(u.strength)~="number" or u.strength<=0 then return nil end
    if u.formation~="line" and u.formation~="column" then return nil end
    if u.state=="good" or u.state=="disorder" then return u.state end
    return nil
end
local function pendingGroupAdvanceReaction(api,panel,id,g,sequence,expected)
    local proposalId=key(id,groupedFirePrefix(g.id)..sequence).."-proposal"
    local proposal=panel.ruleReceipts[proposalId]
    if not proposal then return nil,nil end
    if proposal.kind~="assault_advance_proposal" or proposal.used==true
        or type(proposal.expected)~="table" or not equal(proposal.expected,expected)
        or type(proposal.result)~="table" or type(proposal.result.opportunity)~="table"
        or not token(proposal.guid) then
        return nil,"group fire vacancy pending proposal invalid"
    end
    local proof=completedAdvanceInterruption(api,panel,proposalId,proposal.guid)
    if proof.ok then
        local board=positionSnapshot(panel)
        if not board then return nil,"group fire vacancy opportunity charge board missing" end
        return copy(board),nil
    end
    local step={actionId=proposalId,step=1,guid=proposal.guid,from=proposal.result.from,to=proposal.result.to,side=proposal.side}
    local res=api.reactionFlow.receipt(panel,step,{opportunity=proposal.result.opportunity,morale_checks={},
        special={proposal_id=proposalId,record=proposal}})
    if not res.ok then
        -- A shot applies before its casualty morale check: fold the confirmed
        -- reaction/partial morale board so status stays readable while pending.
        local ids={proposalId}
        for rid,rr in pairs(panel.ruleReceipts) do
            if type(rr)=="table" and rid~=proposalId and rr.special_proposal_id==proposalId then ids[#ids+1]=rid end
        end
        if #ids==1 then return nil,nil end
        local chain,why=specialReactionChain(panel,proposalId,ids,expected,false)
        if not chain then return nil,why end
        return chain,nil
    end
    if not res.resolution then return nil,"group fire vacancy pending reaction missing" end
    if res.resolution.cancelled=="opportunity_charge" then
        local proof=completedAdvanceInterruption(api,panel,proposalId,proposal.guid)
        if not proof.ok then return nil,"group fire vacancy opportunity charge resolution pending" end
        local board=positionSnapshot(panel)
        if not board then return nil,"group fire vacancy opportunity charge board missing" end
        return copy(board),nil
    end
    local chain,why=specialReactionChain(panel,proposalId,res.ids,expected,false)
    if not chain then return nil,why end
    return chain,nil
end
local function groupedFireVacancy(api,panel,id)
    if phaseRound(panel,id)~=2 then return nil end
    local gp=panel.ruleReceipts[key(id,"group-plan")]
    local ex=panel.ruleReceipts[roundKey(id,"fire-exchange",2)]
    if not gp or gp.kind~="assault_group_plan" or not ex or ex.kind~="assault_multi_exchange" or not ex.postExpected then return nil end
    local allGroups=gp.result.groups
    if #allGroups<2 then return nil end
    local side,groups,liveGroups=nil,{},{}
    for _,g in ipairs(allGroups) do
        if #g.attacker~=1 then return nil end
        local special=g.special_building==true
        if not special and #g.defender~=1 then return nil end
        local a=ex.postExpected[g.attacker[1]]
        if not ordinary(a) then return nil end
        if side and side~=a.side then return fail("group fire vacancy attacker sides changed") end
        side=a.side
        local dead,live=false,false
        for _,dguid in ipairs(g.defender) do
            local b=ex.postExpected[dguid]
            if not b or b.strength<0 or (b.strength>0 and not ordinary(b,special)) then return nil end
            if b.strength==0 then dead=true else live=true end
        end
        if live then
            if special then return nil end
            liveGroups[g.id]=g
        elseif dead then groups[#groups+1]=g end
    end
    if #groups==0 then return nil end
    local partial=next(liveGroups)~=nil
    local melee=panel.ruleReceipts[roundKey(id,"melee",2)]
    local outcome=panel.ruleReceipts[roundKey(id,"outcome",2)]
    local attack=panel.ruleReceipts[key(id,"group-results-attacker")]
    local defend=panel.ruleReceipts[key(id,"group-results-defender")]
    local losses=partial and vacancySurvivorsAttackerLoss(melee)
    local wins=partial and vacancySurvivorsDefenderLoss(panel,id,melee)
    if partial and not outcome and not ((losses or wins) and attack and defend) then return nil end
    if (attack or defend) and not ((losses or wins) and attack and defend and not outcome) then
        return fail("group fire vacancy nonblank survivor result requires resolver")
    end
    local surrender,retreat,winning={},{},{}
    local attackerSurrender,attackerRetreat,defenderSurrender,defenderRetreat={},{},{},{}
    if partial then
        if not melee or melee.kind~="assault_group_melee"
            or (not losses and not wins and (not melee.result.all_blank or not outcome or outcome.kind~="assault_group_blank")) then
            return fail("group fire vacancy remaining melee not confirmed")
        end
        for _,r in ipairs(melee.result.outcomes) do
            local g=liveGroups[r.group.id]
            if (not losses and not wins and r.code~="blank") or not g
                or #r.group.attacker~=1 or #r.group.defender~=1 or r.group.attacker[1].id~=g.attacker[1]
                or r.group.defender[1].id~=g.defender[1] then return fail("group fire vacancy surviving melee identity changed") end
            local who=vacancyOutcomeSide(r.code)
            if losses and who=="attacker" then
                if r.code=="AS" then
                    surrender[g.attacker[1]]=true;attackerSurrender[g.attacker[1]]=true
                else
                    retreat[g.attacker[1]]=r.code;attackerRetreat[g.attacker[1]]=r.code
                end
            end
            if wins and who=="defender" then
                if r.code=="DS" then
                    surrender[g.defender[1]]=true;defenderSurrender[g.defender[1]]=true
                else
                    retreat[g.defender[1]]=r.code;defenderRetreat[g.defender[1]]=r.code
                end
                winning[#winning+1]=g
            end
            liveGroups[r.group.id]=nil
        end
        if next(liveGroups) then return fail("group fire vacancy surviving melee missing") end
    elseif melee or outcome then return fail("group fire vacancy cannot have melee or outcome receipts") end
    local expected=copy(ex.postExpected)
    local pending={}
    for _,g in ipairs(groups) do
        for _,guid in ipairs(g.defender) do
            local st,now=ex.postExpected[guid],panel:unitState(guid)
            local gone=panel.ruleReceipts["eliminate-"..guid]
            if now and now.removed then
                if not gone or gone.kind~="elimination" or panel.adapter.positions[guid]~=nil
                    or not equal(gone.expected[guid],st) or not equal(gone.postExpected[guid],now) then
                    return fail("group fire vacancy physical removal missing",guid)
                end
                expected[guid]=nil
            elseif gone or not equal(now,st) or panel.adapter.positions[guid]~=st.hex then
                return fail("group fire vacancy casualty changed",guid)
            else pending[#pending+1]=guid end
        end
    end
    if partial and (#pending>0 or not equal(melee.expected,expected) or not equal(melee.postExpected,expected)) then
        return fail("group fire vacancy surviving melee receipt board changed")
    end
    local postAttack=copy(expected)
    if losses then
        local routed={};for uid,code in pairs(attackerRetreat) do if code=="AR" or expected[uid].state=="disorder" then routed[uid]=true end end
        if attack.kind~="assault_group_results" or attack.request.role~="attacker" or not equal(attack.expected,expected)
            or not equal(attack.result.surrender_guids,attackerSurrender) or not equal(attack.result.routed_guids,routed)
            or #attack.result.winning_groups~=0 or not attack.result.applied or attack.result.applied.status~="ok" then
            return fail("group fire vacancy attacker loss result receipts changed")
        end
        local post=attack.postExpected
        if type(post)~="table" then return fail("group fire vacancy attacker loss snapshot missing") end
        for uid,st in pairs(expected) do
            if attackerSurrender[uid] then
                local defeated=post[uid];local now=panel:unitState(uid)
                local removal=panel.ruleReceipts["eliminate-"..uid]
                if not defeated or defeated.hex~=st.hex or defeated.strength~=0 or defeated.points~=0 or defeated.in_assault~=false
                    or not now or not now.removed or panel.adapter.positions[uid]~=nil or not removal or removal.kind~="elimination"
                    or not equal(removal.expected[uid],defeated) or not equal(removal.postExpected[uid],now) then
                    return fail("group fire vacancy actual surviving attacker AS removal missing",uid)
                end
            elseif attackerRetreat[uid] then
                local moved=post[uid]
                local rec=attack.result.paths[uid]
                local path=rec and rec.verified
                local pos=attack.position_moves and attack.position_moves[uid]
                local code=attackerRetreat[uid]
                if not moved or not path or path.status~="ok" or path.removed or type(path.path)~="table"
                    or path.path[1]~=st.hex or path.path[#path.path]~=path.final_hex or #path.path~=path.retreated_hexes+1
                    or not pos or pos.from~=st.hex or pos.to~=path.final_hex or rec.from~=st.hex or rec.to~=path.final_hex
                    or moved.hex~=path.final_hex or moved.strength~=st.strength-path.retreat_loss or moved.strength<=0
                    or moved.in_assault~=true or moved.state~=(routed[uid] and "pgd" or "disorder") then
                    return fail("group fire vacancy actual retreat receipt changed",uid)
                end
                for i=2,#path.path do
                    if not panel.adapter.coords.adjacent(path.path[i-1],path.path[i],panel.adapter.grid) then return fail("group fire vacancy actual retreat path changed",uid) end
                end
                if routed[uid] then
                    local printed=st.printed_movement or st.printed_mp
                    if path.mode~="rout" or type(printed)~="number" or path.total_cost~=math.floor(printed*1.5+0.5)
                        or path.remaining_mp~=0 or moved.formation~="pgd" or moved.remaining_mp~=0
                        or type(moved.facing)~="table" or moved.facing.all_around~=true then return fail("group fire vacancy actual PGD budget changed",uid) end
                elseif path.mode~="flinch" or path.retreated_hexes~=tonumber(code:sub(3)) or moved.formation~=st.formation
                    or not equal(moved.facing,st.facing) then return fail("group fire vacancy actual flinch path changed",uid) end
                expected[uid]=copy(moved)
            elseif not equal(post[uid],st) then return fail("group fire vacancy other unit changed",uid) end
        end
        for uid in pairs(attack.result.paths or {}) do if not attackerRetreat[uid] then return fail("group fire vacancy unexpected retreat path",uid) end end
        for uid in pairs(post) do if not expected[uid] then return fail("group fire vacancy attacker loss unexpected unit",uid) end end
        for uid in pairs(attackerSurrender) do expected[uid]=nil end
        postAttack=copy(expected)
    elseif wins then
        if attack.kind~="assault_group_results" or attack.request.role~="attacker"
            or not equal(attack.expected,expected) or not equal(attack.postExpected,expected)
            or next(attack.result.surrender_guids or {}) or next(attack.result.routed_guids or {})
            or next(attack.result.paths or {}) or #attack.result.winning_groups~=0 then
            return fail("group fire vacancy defender loss results changed")
        end
        postAttack=copy(expected)
    end
    if wins then
        local ids,routed={},{};for _,g in ipairs(winning) do ids[#ids+1]=g.id end
        for uid,code in pairs(defenderRetreat) do if code=="DR" or postAttack[uid].state=="disorder" then routed[uid]=true end end
        local preDefend=copy(postAttack)
        expected=copy(preDefend)
        if not equal(defend.expected,preDefend) or not equal(defend.result.surrender_guids,defenderSurrender)
            or not equal(defend.result.winning_groups,ids) or not equal(defend.result.routed_guids,routed)
            or not defend.result.applied or defend.result.applied.status~="ok" or type(defend.postExpected)~="table" then
            return fail("group fire vacancy defender loss results changed")
        end
        for uid,st in pairs(preDefend) do
            local defeated=defend.postExpected[uid]
            if defenderSurrender[uid] then
                local now=panel:unitState(uid)
                if not defeated or defeated.hex~=st.hex or defeated.strength~=0 or defeated.points~=0 or defeated.assault_target~=false then
                    return fail("group fire vacancy DS snapshot changed",uid)
                end
                if now and not now.removed then return nil end -- ordinary surrender-removal stage
                local gone=panel.ruleReceipts["eliminate-"..uid]
                if not now or not gone or gone.kind~="elimination" or panel.adapter.positions[uid]~=nil
                    or not equal(gone.expected[uid],defeated) or not equal(gone.postExpected[uid],now) then
                    return fail("group fire vacancy actual surviving defender DS removal missing",uid)
                end
            elseif defenderRetreat[uid] then
                local rec=defend.result.paths[uid];local path=rec and rec.verified
                local pos=defend.position_moves and defend.position_moves[uid]
                local printed=st.printed_movement or st.printed_mp
                if not defeated or not path or path.status~="ok" or path.removed
                    or type(path.path)~="table" or path.path[1]~=st.hex or path.path[#path.path]~=path.final_hex
                    or #path.path~=path.retreated_hexes+1 or not pos or pos.from~=st.hex or pos.to~=path.final_hex
                    or rec.from~=st.hex or rec.to~=path.final_hex or defeated.hex~=path.final_hex
                    or defeated.strength~=st.strength-path.retreat_loss or defeated.strength<=0 or defeated.assault_target~=true then
                    return fail("group fire vacancy actual defender retreat receipt changed",uid)
                end
                if routed[uid] then
                    if path.mode~="rout" or type(printed)~="number" or path.total_cost~=math.floor(printed*1.5+0.5) or path.remaining_mp~=0
                        or defeated.state~="pgd" or defeated.formation~="pgd" or defeated.remaining_mp~=0
                        or type(defeated.facing)~="table" or defeated.facing.all_around~=true then
                        return fail("group fire vacancy actual defender PGD budget changed",uid)
                    end
                elseif path.mode~="flinch" or path.retreated_hexes~=tonumber(defenderRetreat[uid]:sub(3))
                    or defeated.state~="disorder" or defeated.formation~=st.formation or not equal(defeated.facing,st.facing) then
                    return fail("group fire vacancy actual defender flinch changed",uid)
                end
                for i=2,#path.path do
                    if not panel.adapter.coords.adjacent(path.path[i-1],path.path[i],panel.adapter.grid) then return fail("group fire vacancy defender DR path changed",uid) end
                end
                expected[uid]=copy(defeated)
            elseif not equal(defeated,st) then return fail("group fire vacancy other unit changed",uid) end
        end
        for uid in pairs(defend.result.paths or {}) do if not defenderRetreat[uid] then return fail("group fire vacancy unexpected defender retreat",uid) end end
        for uid in pairs(defend.postExpected) do if not expected[uid] then return fail("group fire vacancy defender loss unexpected unit",uid) end end
        for uid in pairs(defenderSurrender) do expected[uid]=nil end
        -- Finish each real melee winner first, with independent confirmed
        -- order/entry/momentum receipts. The fire-vacant group retains its
        -- original state and uses its separate advance afterwards.
        for _,g in ipairs(winning) do
            local prefix=groupAdvancePrefix(g.id)
            local p=multiAdvanceProgress(panel,id,prefix)
            if not p or not p.progress.complete then return nil end
            for seq=0,p.next_sequence-1 do
                local r=seq==0 and p.plan or panel.ruleReceipts[key(id,prefix.."step-"..seq)]
                if not r or r.kind~=(seq==0 and "assault_multi_advance_plan" or "assault_multi_advance_step")
                    or r.request.id~=id or r.request.group_id~=g.id or r.request.sequence~=seq
                    or not equal(r.request.order,g.attacker) or #r.request.zones~=0 or not equal(r.expected,expected)
                    or not r.postExpected or not equal(r.result.participants,{attacker=g.attacker,defender=g.defender})
                    or next(r.result.progress.interrupted or {}) then
                    return fail("group fire vacancy winning advance chain changed",g.id)
                end
                expected=copy(r.postExpected)
                -- Normal momentum may take the last actual point from a
                -- routed defender. Respect the real removal transaction
                -- before comparing the next confirmed board.
                for uid in pairs(r.result.progress.momentum_surrendered or {}) do
                    if uid~=g.defender[1] or not defenderRetreat[uid] then return fail("group fire vacancy unexpected momentum target",uid) end
                    if expected[uid] then
                        local zero=expected[uid];local now=panel:unitState(uid);local gone=panel.ruleReceipts["eliminate-"..uid]
                        if zero.strength~=0 or zero.assault_target~=false then return fail("group fire vacancy momentum zero changed",uid) end
                        if now and not now.removed then return nil end
                        if not now or not gone or gone.kind~="elimination" or not equal(gone.expected[uid],zero)
                            or not equal(gone.postExpected[uid],now) or panel.adapter.positions[uid]~=nil then
                            return fail("group fire vacancy momentum removal missing",uid)
                        end
                        expected[uid]=nil
                    end
                end
            end
            if p.progress.entered~=1 or not expected[g.attacker[1]] or expected[g.attacker[1]].hex~=p.progress.current
                or expected[g.attacker[1]].state~="disorder" then return fail("group fire vacancy winning entry missing",g.id) end
        end
    elseif losses then
        if defend.kind~="assault_group_results" or defend.request.role~="defender"
            or not equal(defend.expected,postAttack) or not equal(defend.postExpected,postAttack)
            or next(defend.result.surrender_guids or {}) or next(defend.result.routed_guids or {})
            or next(defend.result.paths or {}) or #defend.result.winning_groups~=0 then
            return fail("group fire vacancy attacker loss final board changed")
        end
    elseif partial and (not equal(outcome.expected,expected) or not equal(outcome.postExpected,expected)) then
        return fail("group fire vacancy blank receipt board changed")
    end
    for guid,u in pairs(expected) do
        local arm=u.arm or u.kind
        if u.side~=side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and u.strength>0 then
            if not vacancyEnemyInfluenceState(u) then return fail("group fire vacancy other enemy influence requires resolver",guid) end
        end
    end
    local current,sequence,progress
    local canceledRemoval={}
    for _,g in ipairs(groups) do
        local n,previous=0,nil
        local prefix=groupedFirePrefix(g.id)
        while panel.ruleReceipts[key(id,prefix..n)] do
            local r=panel.ruleReceipts[key(id,prefix..n)]
            local chargeCancel=r.result and (r.result.cancelled=="opportunity_charge"
                or (type(r.result.progress)=="table" and r.result.progress.cancelled=="opportunity_charge"))
            if #pending>0 or current or (previous and previous.result.progress.complete)
                or r.kind~="assault_fire_vacancy_advance" or not r.request or r.request.id~=id or r.request.group_id~=g.id
                or r.request.sequence~=n or not r.result or not r.result.progress or not r.postExpected then
                return fail("group fire vacancy advance receipt chain invalid",g.id)
            end
            if r.reaction_proposal_id or (r.consumed_receipts and #r.consumed_receipts>0) then
                local proposalId=r.reaction_proposal_id
                local proposal=token(proposalId) and panel.ruleReceipts[proposalId]
                if not proposal or proposal.kind~="assault_advance_proposal" or proposal.used~=true
                    or not equal(proposal.expected,expected)
                    or type(r.consumed_receipts)~="table" or #r.consumed_receipts==0
                    or r.consumed_receipts[1]~=proposalId then
                    return fail("group fire vacancy opportunity proposal chain invalid",g.id)
                end
                if chargeCancel then
                    local uid=g.attacker[1]
                    local proof=r.result.interruption
                    if type(proof)~="table" or proof.ok~=true or not token(proof.rider)
                        or type(proof.ids)~="table" or #proof.ids<1 then
                        return fail("group fire vacancy opportunity charge proof missing",g.id)
                    end
                    local consumedSeen={}
                    for _,rid in ipairs(r.consumed_receipts) do consumedSeen[rid]=true end
                    for _,rid in ipairs(proof.ids) do
                        if not consumedSeen[rid] or not panel.ruleReceipts[rid] then
                            return fail("group fire vacancy opportunity charge receipt missing",g.id)
                        end
                    end
                    local proofMover=type(proof)=="table" and proof.mover_state or nil
                    if proofMover then
                        if proofMover.removed then
                            if r.expected[uid]~=nil then
                                return fail("group fire vacancy opportunity charge board chain invalid",g.id)
                            end
                        elseif not sameState(r.expected[uid],proofMover) then
                            return fail("group fire vacancy opportunity charge board chain invalid",g.id)
                        end
                    elseif not r.expected or not sameState(r.expected[uid],expected[uid]) then
                        return fail("group fire vacancy opportunity charge board chain invalid",g.id)
                    end
                else
                    local chain,why=specialReactionChain(panel,proposalId,r.consumed_receipts,expected,true)
                    if not chain then return fail(why or "group fire vacancy opportunity receipt chain invalid",g.id) end
                    if not equal(chain,r.expected) then return fail("group fire vacancy opportunity board chain invalid",g.id) end
                end
            elseif not equal(r.expected,expected) then
                return fail("group fire vacancy advance receipt chain invalid",g.id)
            end
            expected=copy(r.postExpected);previous=r;n=n+1
            if r.result.cancelled then
                local uid=g.attacker[1]
                local st=expected[uid]
                if chargeCancel then
                    local proof=type(r.result)=="table" and r.result.interruption or nil
                    local proofMover=type(proof)=="table" and proof.mover_state or nil
                    local now=panel:unitState(uid)
                    if proofMover and proofMover.removed then
                        if not now or not now.removed or panel.adapter.positions[uid]~=nil
                            or not sameState(now,proofMover) then
                            return fail("group fire vacancy canceled charge attacker changed",uid)
                        end
                        expected[uid]=nil
                    elseif not st or type(st.strength)~="number" or st.strength<=0
                        or not now or now.removed or not equal(now,st) or panel.adapter.positions[uid]~=st.hex then
                        return fail("group fire vacancy canceled charge attacker changed",uid)
                    end
                else
                if not st or st.strength~=0 then return fail("group fire vacancy canceled attacker state invalid",g.id) end
                local now=panel:unitState(uid)
                local gone=panel.ruleReceipts["eliminate-"..uid]
                if now and now.removed then
                    if not gone or gone.kind~="elimination" or panel.adapter.positions[uid]~=nil
                        or not equal(gone.expected[uid],st) or not equal(gone.postExpected[uid],now) then
                        return fail("group fire vacancy canceled attacker removal missing",uid)
                    end
                    expected[uid]=nil
                elseif gone or not now or not equal(now,st) or panel.adapter.positions[uid]~=st.hex then
                    return fail("group fire vacancy canceled attacker changed",uid)
                else
                    canceledRemoval[#canceledRemoval+1]=uid
                end
                end
            end
            if n>20 then return fail("group fire vacancy sequence too long") end
        end
        if not current and (not previous or previous.result.progress.complete~=true) then
            local folded,why=pendingGroupAdvanceReaction(api,panel,id,g,n,expected)
            if why then return fail(why,g.id) end
            if folded then expected=copy(folded) end
            current=g.id;sequence=n;progress=previous and copy(previous.result.progress) or nil
        end
    end
    local board=positionSnapshot(panel)
    if not board or not equal(board,expected) then return fail("group fire vacancy board changed") end
    if gp.result.physical_order_required then
        local ok,why=verifyPhysicalGroups(panel,gp.result.stack_orders)
        if not ok then return fail(why) end
    end
    for _,uid in ipairs(canceledRemoval) do pending[#pending+1]=uid end
    table.sort(pending)
    return {ok=true,assault_id=id,round=2,stage=#pending>0 and "fire_elimination_removal" or current and "post_advance" or "cleanup",
        guid=pending[1],guids=pending,terminal_fire=true,fire_vacancy=true,multi_unit=true,multi_group=true,
        groups=copy(groups),participants=copy(gp.result.participants),current_group=current,next_sequence=sequence,progress=progress,
        partial_fire_vacancy=partial,reason=partial and "some_grouped_defenders_eliminated_by_fire" or "all_grouped_defenders_eliminated_by_fire"}
end
function M.status(api,panel,id)
    if not panel or not token(id) then return fail("assault ID required") end
    local cleaned=panel.ruleReceipts[key(id,"cleanup")]
    if cleaned then return {ok=true,assault_id=id,stage="complete",round=cleaned.result.round or 1} end
    local terminal=terminalOrdinaryFire(api,panel,id) or terminalGroupedFire(panel,id) or groupedFireVacancy(api,panel,id)
    if terminal then return terminal end
    local reserveProposal,reserveId,reserveError=pendingReserveReaction(panel,id)
    if reserveError then return reserveError end
    if reserveProposal then
        local decided=panel.ruleReceipts[reserveProposal.result.opportunity.reaction_proposals[1].."-decided"]
        if decided and decided.decision~="decline" then
            local board=positionSnapshot(panel)
            local battleId=reserveProposal.result.opportunity.reaction_proposals[1].."-decided"
            if decided.kind~="cavalry_reaction_decision" or decided.guid~=reserveProposal.result.rider_guid or not board then return fail("successful reserve opportunity contact changed") end
            local proof=api.reactionFlow.completedOpportunityAS(panel,reserveId,reserveProposal.guid)
            if not proof.ok then proof=api.reactionFlow.completedOpportunityDS(panel,reserveId,reserveProposal.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityAD(panel,reserveId,reserveProposal.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityAR(panel,reserveId,reserveProposal.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityBounce(panel,reserveId,reserveProposal.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityDD(panel,reserveId,reserveProposal.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityDR(panel,reserveId,reserveProposal.guid) end
            if proof.ok then
                return {ok=true,assault_id=id,round=1,stage="reserve_reaction_result_pending",
                    reserve_reaction={proposal_id=reserveId,guid=reserveProposal.guid,rider=decided.guid,stage="battle_complete",battle_id=battleId}}
            end
            -- During genuine combat the two counters can change; don't
            -- demand the stale pre-combat board, or permit any new reserve.
            for guid,u in pairs(reserveProposal.expected) do
                if guid~=reserveProposal.guid and guid~=decided.guid and not equal(board[guid],u) then return fail("reserve opportunity other participant changed",guid) end
            end
            for guid in pairs(board) do if not reserveProposal.expected[guid] then return fail("reserve opportunity new participant",guid) end end
            if not equal(board,decided.postExpected) and not panel.ruleReceipts["charge-"..#battleId..":"..battleId..":resist"] then
                return fail("successful reserve opportunity contact changed")
            end
            return {ok=true,assault_id=id,round=1,stage="reserve_reaction_contact_pending",
                reserve_reaction={proposal_id=reserveId,guid=reserveProposal.guid,rider=decided.guid,stage="contact_pending",battle_id=battleId}}
        end
    end
    local d,a,b,err=declaration(panel,id,api)
    if not d then return err end
    local round=phaseRound(panel,id)
    -- A confirmed multi-stack attacker flinch has broken the frontal contact
    -- geometry. Replay its frozen participants instead of rebuilding contact.
    local multiRetreat=panel.ruleReceipts[roundKey(id,"outcome",2)]
    if multiRetreat and multiRetreat.kind=="assault_multi_retreat" then
        local participants=multiRetreat.result.participants
        local surrendered=multiRetreat.result.surrender_guids or {}
        local routed=multiRetreat.result.routed_guids or {}
        local eliminated=multiRetreat.result.eliminated_guids or {}
        local pending={}
        if not participants or #participants.attacker<2 or #participants.attacker>3 or #participants.defender~=1 or not multiRetreat.postExpected then return fail("multi-retreat participants missing") end
        for guid,st in pairs(multiRetreat.postExpected) do
            local now=panel:unitState(guid)
            if surrendered[guid] and now and now.removed then
                local receipt=panel.ruleReceipts["eliminate-"..guid]
                if not receipt or receipt.kind~="elimination" or not equal(receipt.expected[guid],st) or not equal(receipt.postExpected[guid],now)
                    or panel.adapter.positions[guid]~=nil then return fail("multi-surrender removal receipt missing",guid) end
            elseif eliminated[guid] then
                if not now or not now.removed or now.strength~=0 or not equal(now,st)
                    or panel.adapter.positions[guid]~=nil then return fail("multi-retreat elimination proof missing",guid) end
            elseif not equal(now,st) or panel.adapter.positions[guid]~=st.hex then
                return fail("multi-retreat snapshot changed",guid)
            end
        end
        for _,guid in ipairs(participants.attacker) do
            local st=panel:unitState(guid)
            if surrendered[guid] then
                if not st or st.strength~=0 or st.points~=0 or st.in_assault~=false then return fail("multi-surrender attacker changed",guid) end
                if not st.removed then pending[#pending+1]=guid end
            elseif eliminated[guid] then
                if not st or st.strength~=0 or st.points~=0 or st.in_assault~=false or not st.removed then return fail("multi-eliminated attacker changed",guid) end
            elseif routed[guid] then
                if not st or st.state~="pgd" or st.formation~="pgd" or st.strength<=0 or st.in_assault~=true or not bound(panel,guid,st) then return fail("multi-rout attacker changed",guid) end
            elseif not ordinary(st) or st.state~="disorder" or st.in_assault~=true or not bound(panel,guid,st) then return fail("multi-retreat attacker changed",guid) end
        end
        if #pending>0 then return {ok=true,assault_id=id,round=2,stage="surrender_removal",guid=pending[1],guids=pending,multi_unit=true,participants=copy(participants)} end
        return {ok=true,assault_id=id,round=2,stage="cleanup",multi_unit=true,participants=copy(participants)}
    end
    if multiRetreat and multiRetreat.kind=="assault_multi_defender_result" then
        local participants=multiRetreat.result.participants
        if not participants or #participants.attacker<2 or #participants.attacker>3 or #participants.defender~=1 or not multiRetreat.postExpected then return fail("multi-defender participants missing") end
        local staged=multiAdvanceProgress(panel,id)
        if staged then
            local progress=staged.progress
            if not progress or not equal(staged.plan.result.participants,participants) then return fail("multi-advance participants changed") end
            local nextId,pending=advanceWindow(panel,key(id,"multi-advance-step-"..staged.next_sequence).."-proposal")
            local pendingRemoval={}
            if not pending then
                local now=positionSnapshot(panel)
                local expected=copy(staged.latest.postExpected)
                for guid,interrupted in pairs(staged.interruptions or {}) do
                    if interrupted.kind=="eliminated" then
                        local st=panel:unitState(guid)
                        if not st or st.strength~=0 then return fail("interrupted counter strength changed",guid) end
                        if st.removed then
                            local removal=panel.ruleReceipts["eliminate-"..guid]
                            local ds=progress.cavalry_ds_interruptions and progress.cavalry_ds_interruptions[guid]
                            local chase=progress.cavalry_ad_interruptions and progress.cavalry_ad_interruptions[guid]
                            local proof=ds or chase and chase.defender_removed and chase
                            if not removal or removal.kind~="elimination" or (proof and not equal(proof.mover_state,st) or not proof and not equal(removal.expected[guid],interrupted.receipt.postExpected[guid]))
                                or not equal(removal.postExpected[guid],st) then return fail("interrupted physical removal not verified",guid) end
                            expected[guid]=nil
                        else pendingRemoval[#pendingRemoval+1]=guid end
                    end
                end
                if progress.defender_eliminated and b.removed then
                    local removal=panel.ruleReceipts["eliminate-"..d.result.defender]
                    -- If the last progress receipt was recorded after removal,
                    -- its board is already free of the defender.
                    if expected[d.result.defender] then
                        if not removal or removal.kind~="elimination" or not equal(removal.expected[d.result.defender],expected[d.result.defender])
                            or not equal(removal.postExpected[d.result.defender],b) then return fail("momentum elimination receipt missing") end
                        expected[d.result.defender]=nil
                    elseif not removal or not equal(removal.postExpected[d.result.defender],b) then return fail("momentum elimination receipt changed") end
                end
                if not now or not equal(now,expected) then return fail("multi-advance board changed") end
                if progress.defender_eliminated and not b.removed then
                    return {ok=true,assault_id=id,round=2,stage="surrender_removal",guid=d.result.defender,multi_unit=true,participants=copy(participants)}
                end
            elseif pending.used or pending.kind~="assault_advance_proposal" then return fail("multi-advance proposal invalid") end
            for _,guid in ipairs(participants.attacker) do
                local st=panel:unitState(guid)
                local interrupted=progress.interrupted and progress.interrupted[guid]
                if not interrupted and pending and pending.guid==guid and st and st.removed then
                    local proof=api.reactionFlow.completedOpportunityDS(panel,nextId,guid)
                    if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityDefenderPGD(panel,nextId,guid) end
                    if proof.ok and (proof.ds or proof.defender_removed) then interrupted="eliminated" end
                end
                if not st or st.side~=a.side or (interrupted=="eliminated" and (st.strength~=0 or st.in_assault~=false))
                    or (interrupted~="eliminated" and st.in_assault~=true) then return fail("multi-advance attacker changed",guid) end
            end
            if #pendingRemoval>0 then table.sort(pendingRemoval);return {ok=true,assault_id=id,round=2,stage="surrender_removal",guid=pendingRemoval[1],guids=pendingRemoval,multi_unit=true,participants=copy(participants)} end
            return {ok=true,assault_id=id,round=2,stage=progress.complete and "cleanup" or "multi_advance_pending",
                multi_unit=true,participants=copy(participants),target_hex=d.result.target_hex,
                next_sequence=staged.next_sequence,advance_progress=progress}
        end
        local surrender=multiRetreat.result.surrender_guid
        local removed=false
        for guid,st in pairs(multiRetreat.postExpected) do
            local now=panel:unitState(guid)
            if guid==surrender and now and now.removed then
                local receipt=panel.ruleReceipts["eliminate-"..guid]
                if not receipt or receipt.kind~="elimination" or not equal(receipt.expected[guid],st) or not equal(receipt.postExpected[guid],now)
                    or panel.adapter.positions[guid]~=nil then return fail("multi-defender surrender receipt missing",guid) end
                removed=true
            elseif not equal(now,st) or panel.adapter.positions[guid]~=st.hex then
                return fail("multi-defender result snapshot changed",guid)
            end
        end
        for _,guid in ipairs(participants.attacker) do
            local st=panel:unitState(guid)
            if not ordinary(st) or st.in_assault~=true or st.side~=a.side or not bound(panel,guid,st) then return fail("multi-defender attacker changed",guid) end
        end
        if surrender and not removed then return {ok=true,assault_id=id,round=2,stage="surrender_removal",guid=surrender,multi_unit=true,participants=copy(participants)} end
        -- All attacking stacks must advance under 16.9. We have not
        -- resolved common-hex capacity, formation/order, or reactions yet.
        -- Never fall back to the single-counter advance or cleanup.
        return {ok=true,assault_id=id,round=2,stage="multi_advance_pending",multi_unit=true,participants=copy(participants),target_hex=d.result.target_hex}
    end
    local grouped=panel.ruleReceipts[key(id,"group-plan")]
    if grouped then
        if grouped.result.physical_order_required then
            local ok,why=verifyPhysicalGroups(panel,grouped.result.stack_orders)
            if not ok then return fail(why) end
        end
        local checkD=panel.ruleReceipts[roundKey(id,"resistance",2)]
        local checkA=panel.ruleReceipts[roundKey(id,"approach",2)]
        local exchange=panel.ruleReceipts[roundKey(id,"fire-exchange",2)]
        local melee=panel.ruleReceipts[roundKey(id,"melee",2)]
        local outcome=panel.ruleReceipts[roundKey(id,"outcome",2)]
        local attack=panel.ruleReceipts[key(id,"group-results-attacker")]
        local defend=panel.ruleReceipts[key(id,"group-results-defender")]
        local latest=defend or attack or outcome or melee or exchange or checkA or checkD or grouped
        local currentGroup,currentProgress
        local advRemovals={}
        if defend then
            for _,gid in ipairs(defend.result.winning_groups) do
                local g
                for _,candidate in ipairs(grouped.result.groups) do if candidate.id==gid then g=candidate end end
                if not g then return fail("winning group identity missing",gid) end
                local p=multiAdvanceProgress(panel,id,groupAdvancePrefix(gid))
                if p then
                    latest=p.latest
                    if p.momentum_removal and not next(p.defender_removals or {}) then advRemovals[g.defender[1]]=p.momentum_removal end
                    for guid,rec in pairs(p.defender_removals or {}) do advRemovals[guid]=rec end
                    for guid,interrupted in pairs(p.interruptions or {}) do if interrupted.kind=="eliminated" then advRemovals[guid]=interrupted.receipt end end
                end
                local target=panel:unitState(g.defender[1])
                local pendingAttackerRemoval=false;local pendingDefenderRemoval=false
                if p then for guid in pairs(p.defender_removals or {}) do local st=panel:unitState(guid);if not st or not st.removed then pendingDefenderRemoval=true end end end
                if p then for guid,interrupted in pairs(p.interruptions or {}) do
                    local st=panel:unitState(guid);if interrupted.kind=="eliminated" and st and not st.removed then pendingAttackerRemoval=true end
                end end
                if not p or not p.progress.complete or pendingAttackerRemoval or pendingDefenderRemoval or (p.progress.defender_eliminated and not target.removed) then
                    currentGroup=gid;currentProgress=p;break
                end
            end
        end
        local now=positionSnapshot(panel);local expected=copy(latest.postExpected)
        local fire,fireError=partialGroupedFire(panel,id)
        if fireError then return fireError end
        if fire then
            if #fire.pending>0 and (melee or outcome or attack or defend) then return fail("partial group removal required before melee") end
            for guid in pairs(fire.dead) do if panel:unitState(guid).removed then expected[guid]=nil end end
        end
        local pending={}
        for _,rec in ipairs({attack or false,defend or false}) do
            if rec then
                for guid in pairs(rec.result.surrender_guids or {}) do
                    local st=panel:unitState(guid)
                    if not st or st.strength~=0 then return fail("group surrendered strength changed",guid) end
                    if st.removed then
                        local removal=panel.ruleReceipts["eliminate-"..guid]
                        if not removal or removal.kind~="elimination" or not equal(removal.expected[guid],rec.postExpected[guid])
                            or not equal(removal.postExpected[guid],st) or panel.adapter.positions[guid]~=nil then
                            return fail("group surrender removal proof missing",guid)
                        end
                        expected[guid]=nil
                    else pending[#pending+1]=guid end
                end
                for guid in pairs(rec.result.eliminated_guids or {}) do
                    local st=panel:unitState(guid)
                    if not st or st.strength~=0 or st.points~=0 then return fail("group retreat-eliminated strength changed",guid) end
                    if not st.removed or not equal(rec.postExpected[guid],st) or panel.adapter.positions[guid]~=nil then
                        return fail("group retreat elimination proof missing",guid)
                    end
                    expected[guid]=nil
                end
            end
        end
        for guid,rec in pairs(advRemovals) do
            local st=panel:unitState(guid)
            if not st or st.strength~=0 then return fail("group momentum defeated target changed",guid) end
            if st.removed then
                local removal=panel.ruleReceipts["eliminate-"..guid]
                if not removal or removal.kind~="elimination" or not equal(removal.expected[guid],rec.postExpected[guid])
                    or not equal(removal.postExpected[guid],st) or panel.adapter.positions[guid]~=nil then return fail("group momentum physical removal missing",guid) end
                expected[guid]=nil
            else pending[#pending+1]=guid end
        end
        local proposal
        if currentProgress then
            local _,active=advanceWindow(panel,key(id,groupAdvancePrefix(currentGroup).."step-"..currentProgress.next_sequence).."-proposal")
            proposal=active
        end
        if proposal then
            if proposal.used or proposal.kind~="assault_advance_proposal" then return fail("group advance proposal invalid") end
        elseif not now or not equal(now,expected) then return fail("grouped assault board changed") end
        table.sort(pending)
        if fire and #fire.pending>0 then
            return {ok=true,assault_id=id,round=2,stage="fire_elimination_removal",multi_unit=true,multi_group=true,
                groups=copy(grouped.result.groups),participants=copy(grouped.result.participants),guid=fire.pending[1],guids=copy(fire.pending),
                fire_excluded_groups=copy(fire.excluded)}
        end
        local stage=not checkD and "resistance" or not checkA and "approach" or not exchange and "fire_exchange" or not melee and "melee"
            or fire and next(fire.vacant) and not melee.result.all_blank and not vacancySurvivorsAttackerLoss(melee) and not vacancySurvivorsDefenderLoss(panel,id,melee) and "group_fire_nonblank_pending"
            or outcome and "cleanup" or melee.result.all_blank and "apply_results" or #pending>0 and "surrender_removal"
            or not attack and "round2_group_results_pending" or not defend and "group_defender_results"
            or currentGroup and "group_advances_pending" or "cleanup"
        return {ok=true,assault_id=id,round=2,stage=stage,multi_unit=true,multi_group=true,use_fire_fight=false,
            groups=copy(grouped.result.groups),participants=copy(grouped.result.participants),
            fire_excluded_groups=fire and copy(fire.excluded) or nil,
            guid=pending[1],guids=pending,winning_groups=defend and copy(defend.result.winning_groups) or nil,
            current_group=currentGroup,next_sequence=currentProgress and currentProgress.next_sequence or currentGroup and 0 or nil,
            advance_progress=currentProgress and currentProgress.progress or nil}
    end
    local function receipt(step,r) return panel.ruleReceipts[roundKey(id,step,r or round)] end
    local approach,resistance,exchange,melee,applied,advance=receipt("approach"),receipt("resistance"),receipt("fire-exchange"),receipt("melee"),receipt("outcome"),receipt("advance")
    local attackAttempts=reserveAttempts(panel,id,"attacker")
    local defendAttempts=reserveAttempts(panel,id,"defender")
    if not attackAttempts or not defendAttempts then return fail("reserve attempt sequence invalid") end
    local reserveLatest=panel.ruleReceipts[key(id,"reserves-defender")] or defendAttempts[#defendAttempts]
        or panel.ruleReceipts[key(id,"reserves-attacker")] or attackAttempts[#attackAttempts]
    local latestPath=nil
    for keyName,rec in pairs(panel.ruleReceipts) do
        if type(keyName)=="string" and type(rec)=="table"
            and rec.kind=="assault_advance_path" and rec.request and rec.request.id==id
            and (rec.request.round or 1)==round and type(rec.result)=="table" then
            if not latestPath or (rec.result.step_target or 1)>(latestPath.result.step_target or 1) then
                latestPath=rec
            end
        end
    end
    local latest=(round==1 and reserveLatest) or advance or latestPath or applied or melee or exchange or (round==2 and (approach or resistance) or (resistance or approach))
        or reserveLatest or receipt("outcome",1)
    local surrender=applied and applied.result.surrender_guid
    -- 16.6/16.7.1: a joined special-building defender stack surrenders as a
    -- whole; every member needs its own physical elimination receipt.
    local surrenderList={}
    if applied then
        local order=applied.result.surrender_order
        if type(order)=="table" and #order>0 then
            for _,member in ipairs(order) do surrenderList[#surrenderList+1]=member end
        elseif surrender then surrenderList[1]=surrender end
    end
    local pendingSurrender={}
    for _,member in ipairs(surrenderList) do
        local st=panel:unitState(member)
        local receipt=panel.ruleReceipts["eliminate-"..member]
        if st and st.removed then
            if not receipt or receipt.kind~="elimination" or not equal(receipt.expected[member],applied.postExpected[member])
                or not equal(receipt.postExpected[member],st) then return fail("assault surrender removal receipt missing",member) end
        elseif receipt then return fail("assault surrender removal snapshot changed",member)
        else pendingSurrender[#pendingSurrender+1]=member end
    end
    if latest then
        local pendingCharge,pendingChargeId=nil,nil
        for guid,st in pairs(latest.postExpected or latest.expected) do
            local now=panel:unitState(guid)
            local surrenderedMember=false
            for _,member in ipairs(surrenderList) do if member==guid then surrenderedMember=true end end
            local gone=surrenderedMember and now and now.removed==true
            if not gone and not sameState(now,st) then
                if guid==d.result.attacker and not pendingCharge then
                    pendingCharge,pendingChargeId=pendingAdvanceInterruption(api,panel,id,guid)
                end
                local mover=type(pendingCharge)=="table" and pendingCharge.mover_state or nil
                local matched=mover and now and sameState(now,mover)
                    and ((mover.removed and panel.adapter.positions[guid]==nil)
                        or (not mover.removed and mover.hex and panel.adapter.positions[guid]==mover.hex))
                if not matched then return fail("assault check snapshot changed",guid) end
            end
        end
    end
    if #pendingSurrender>0 then return {ok=true,assault_id=id,round=round,stage="surrender_removal",guid=pendingSurrender[1],guids=pendingSurrender} end
    local route=panel.adapter.coords.route(a.hex,b.hex,panel.adapter.grid)
    local function replay(ctx,step,field)
        local r=receipt(step,ctx.round)
        return r and copy(r.result[field]) or pendingChoice(step=="fire-exchange" and "fire_exchange" or step=="outcome" and "apply_results" or step)
    end
    local deps={
        declare=function()return {status="ok",distance=d.result.approach_distance}end,
        auto_advance=function()if receipt("approach",1) or (route.ok and route.steps==1) then return {status="ok",contact=true} end return pendingChoice("approach_movement") end,
        pre_assault_retreat=function()return {status="ok",formed_single_infantry_not_eligible=true}end,
        approach=function(ctx)return replay(ctx,"approach","checked") end,
        resistance=function(ctx)return replay(ctx,"resistance","checked") end,
        fire_exchange=function(ctx)return replay(ctx,"fire-exchange","exchange")end,
        melee=function(ctx)return replay(ctx,"melee","core")end,
        commit_reserves=function(_,side)
            local r=panel.ruleReceipts[key(id,"reserves-"..side)]
            return r and {status="ok",committed=copy(r.result.committed)} or pendingChoice("commit_reserves_"..side)
        end,
        apply_results=function(ctx)return replay(ctx,"outcome","applied")end,
        post_advance=function(ctx)
            local adv=receipt("advance",ctx.round)
            local out=receipt("outcome",ctx.round)
            if adv then return copy(adv.result.applied) end
            if out and b.hex==d.result.target_hex and not b.removed then return {status="ok",not_required=true,target_occupied=true} end
            return pendingChoice("post_advance")
        end,
        cleanup=function()return pendingChoice("cleanup")end
    }
    local made=api.assault.new(deps,{id=id,target_hex=b.hex,attacker={a},defender={b}})
    if made.status~="ok" then return fail("assault state machine unavailable",made) end
    local resolved=api.assault.resolve(made.assault)
    local multi
    if resolved.status=="ok" and resolved.next_round==2 then
        if (made.assault.committed_reserves or 0)>0 then
            multi=multiPlan(api,panel,id,d,a,b)
            if not multi then
                return {ok=true,assault_id=id,round=2,stage="round2_multi_unit_pending",
                    committed_reserves=made.assault.committed_reserves,use_fire_fight=false,history=copy(made.assault.history)}
            end
        end
        resolved=api.assault.resolve(made.assault)
    end
    if resolved.status~="pending" then return fail("assault state machine blocked",resolved.reason) end
    local proposal,proposalId,proposalError=pendingReserveReaction(panel,id)
    if proposalError then return proposalError end
    local reserveReaction
    if proposal then
        local decided=panel.ruleReceipts[proposal.result.opportunity.reaction_proposals[1].."-decided"]
        reserveReaction={proposal_id=proposalId,guid=proposal.guid,rider=proposal.result.rider_guid,
            stage=not decided and "decision_pending" or decided.decision=="decline" and "commitment_continuation" or "contact_pending"}
    end
    return {ok=true,assault_id=id,round=made.assault.round,stage=resolved.pending_choice.decision_id,reserve_reaction=reserveReaction,
        approach_distance=d.result.approach_distance,history=copy(resolved.history or made.assault.history),
        melee_modifier=made.assault.modifiers.melee,defensive_shift=resistance and resistance.result.defensive_shift or nil,use_fire_fight=made.assault.use_fire_fight==true,
        multi_unit=multi~=nil,participants=multi and {attacker=copy(multi.attacker),defender=copy(multi.defender)} or nil}
end
local function elite(st)
    return st.morale==11 or st.morale==12 or st.morale==13 or st.morale=="-" or st.morale=="~"
end
-- 16.8: both sides must decide in order; this slice only supports
-- explicitly declining reserves. No implicit guess that no reserves exist.
function M.presentReserveDecline(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or (spec.role~="attacker" and spec.role~="defender") or spec.decline~=true then
        return fail("explicit reviewed reserve decline required")
    end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return err end
    local st=spec.role=="attacker" and a or b
    if panel:resolvePlayerSide(player,{})~=st.side then return fail("wrong reserve decision player") end
    local id=key(spec.id,"reserves-"..spec.role)
    local request={id=spec.id,role=spec.role,decline=true,context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,st.side,player);if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.round~=1 or status.stage~="commit_reserves_"..spec.role then return fail("reserve decision order required",status) end
    if status.reserve_reaction then return fail("actual reserve reaction must be resolved first",status.reserve_reaction) end
    local attempts=reserveAttempts(panel,spec.id,spec.role)
    if not attempts then return fail("reserve attempt sequence invalid") end
    local result={status="ok",committed={},failed={},declined=#attempts==0,attempts=#attempts}
    for _,attempt in ipairs(attempts) do
        for _,unit in ipairs(attempt.result.committed or {}) do result.committed[#result.committed+1]=copy(unit) end
        for _,unit in ipairs(attempt.result.failed or {}) do result.failed[#result.failed+1]=copy(unit) end
        if attempt.result.interrupted then
            result.interrupted=result.interrupted or {}
            for _,unit in ipairs(attempt.result.interrupted) do result.interrupted[#result.interrupted+1]=copy(unit) end
        end
    end
    local expected={}
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=hex then return fail("reserve decision board snapshot missing",guid) end
        expected[guid]=st
    end
    local receipt={kind="assault_reserve_decline",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions)}
    local action=panel.session.newAction({id=id,step="assault_reserve_decline",side=st.side,
        options={{id="apply",label=#attempts>0 and "结束本方剩余预备队投入" or "确认本方不投入预备队"}},rule_commit=receipt,effects={log="突击 "..spec.id.." 放弃预备队 "..spec.role}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentCheck(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or (spec.step~="approach" and spec.step~="resistance")
        or spec.context_reviewed~=true or not token(spec.evidence) or type(spec.general_morale_modifier)~="number"
        or spec.general_morale_modifier%1~=0 then return fail("reviewed assault check inputs required") end
    local round=spec.round or 1
    if round~=1 and round~=2 then return fail("assault round must be 1 or 2") end
    local d,a,b,err=declaration(panel,spec.id,api)
    if not d then return err end
    local attackerCheck=spec.step=="approach"
    local st=attackerCheck and a or b
    local guid=attackerCheck and d.result.attacker or d.result.defender
    if panel:resolvePlayerSide(player,{})~=st.side then return fail("wrong or unmapped assault player") end
    local request={id=spec.id,round=spec.round,step=spec.step,dice=spec.dice,context_reviewed=true,evidence=spec.evidence,
        general_morale_modifier=spec.general_morale_modifier,target_higher_terrain=spec.target_higher_terrain,
        frontal_contact_confirmed=spec.frontal_contact_confirmed,target_facing=spec.target_facing,resistance_die=spec.resistance_die}
    local id=roundKey(spec.id,spec.step,round)
    local duplicate=existing(panel,id,request,st.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.multi_unit or status.round~=round or status.stage~=spec.step then return fail("assault check order or contact pending",status) end
    if st.state~="good" then return fail("disordered approach or resistance requires retreat resolver") end
    local mods={round=round,elite=elite(st),general_morale_modifier=spec.general_morale_modifier}
    local suppress=false
    if attackerCheck then
        if spec.frontal_contact_confirmed~=true or type(spec.target_higher_terrain)~="boolean"
            or not token(st.assault_style) then return fail("attacker contact terrain and army style required") end
        if round==1 then mods.distance=d.result.approach_distance;mods.army_style=st.assault_style end
        if round==2 then
            local prior=panel.ruleReceipts[roundKey(spec.id,"resistance",round)]
            suppress=not prior.result.passed
        end
        mods.british_prussian_column=a.formation=="column" and (st.assault_style=="british" or st.assault_style=="prussian")
        mods.target_higher_terrain=spec.target_higher_terrain
        local infantryTarget=(b.arm or b.kind)=="infantry"
        mods.target_infantry_lt2_no_artillery_assault_strength_ge4=infantryTarget and b.strength<2 and a.strength>=4
        mods.target_infantry_ge4_assault_strength_lt2=infantryTarget and b.strength>=4 and a.strength<2
    else
        if spec.target_facing~="front" and spec.target_facing~="flank" and spec.target_facing~="rear" then return fail("defender relative facing required") end
        local infantryTarget=(b.arm or b.kind)=="infantry"
        mods.target_infantry_lt2_no_artillery_assault_strength_gt4=infantryTarget and b.strength<2 and a.strength>4
        mods.target_infantry_ge4_assault_strength_lt2=infantryTarget and b.strength>=4 and a.strength<2
        mods.target_not_line_or_kgl_huzzah=b.formation~="line"
        mods.target_flank_assault=spec.target_facing=="flank";mods.target_rear_assault=spec.target_facing=="rear"
        mods.assaulting_hexes=1;mods.defending_hexes=d.result.multi_hex_defender and #d.result.defender_cells or 1
        if round==1 then
            local prior=panel.ruleReceipts[roundKey(spec.id,"approach",round)]
            suppress=not prior.result.passed
        end
    end
    local automaticResist=not attackerCheck and (d.result.special_building==true or d.result.cavalry_target==true)
    if automaticResist then suppress=true end -- 16.5.4 / 16.2.8 auto-resist; roll only doubles fire/shift
    local fn=attackerCheck and api.assaultCombat.approachCheck or api.assaultCombat.resistanceCheck
    local checked=fn({event_id=id,dice=spec.dice,stack={{id=guid,morale=st.morale,state=st.state}},
        modifiers=mods,suppress_state_on_failure=suppress})
    if checked.status~="ok" or not checked.results or #checked.results~=1 then return fail("assault check unresolved",checked) end
    local outcome=checked.results[1]
    local pass=outcome.outcome=="pass"
    local shift=0
    if not attackerCheck and pass then
        local die=spec.resistance_die
        if type(die)~="number" or die%1~=0 or die<1 or die>6 then return fail("defensive shift d6 required on passed resistance") end
        shift=die==6 and 2 or die>=4 and 1 or 0
    end
    local result={status="ok",checked=checked,passed=pass,defensive_shift=shift,suppressed=suppress,
        fire_multiplier=pass and 2 or 1,automatic_resist=automaticResist or nil}
    local receipt={kind="assault_check",request=request,result=result,
        expected={[d.result.attacker]=a,[d.result.defender]=b}}
    local action=panel.session.newAction({id=id,step="assault_"..spec.step,side=st.side,
        options={{id="apply",label=attackerCheck and "落实接近检定" or "落实抵抗检定"}},rule_commit=receipt,
        effects={units={{guid=guid,state=suppress and st.state or outcome.next_state or st.state}},
        log="突击 "..spec.id.." "..spec.step.." 骰点 "..tostring(spec.dice).." "..outcome.outcome}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- Keep both players' dice distinct; the subsequent simultaneous exchange is
-- calculated once from identical live pre-fire state and the two receipts.
-- 面板在投骰前使用同一状态门，避免规则层已支持混乱而面板仍拒绝。
function M.canExchangeFire(a,b)
    return a and b and (a.state=="good" or a.state=="disorder")
        and (b.state=="good" or b.state=="disorder")
end
function M.presentFireRoll(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.fire)~="boolean"
        or (spec.role~="attacker" and spec.role~="defender") then return fail("assault fire roll data required") end
    local round=spec.round or 1
    if round~=1 and round~=2 then return fail("assault round must be 1 or 2") end
    local d,a,b,err=declaration(panel,spec.id,api)
    if not d then return err end
    local shooter=spec.role=="attacker" and a or b
    local id=roundKey(spec.id,"fire-roll-"..spec.role,round)
    if panel:resolvePlayerSide(player,{})~=shooter.side then return fail("wrong or unmapped assault firing player") end
    local duplicate=existing(panel,id,{id=spec.id,round=spec.round,role=spec.role,fire=spec.fire,dice=spec.dice},shooter.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.multi_unit or status.round~=round or status.stage~="fire_exchange" then return fail("assault fire exchange not pending") end
    -- 16.1.1 3b/5c: a failed approach or resistance check disorders the unit
    -- but the exchange still happens (12.11.3: it then fires at half printed
    -- value). Only PGD stays barred; 12.12.3 already routed it away at step 1b.
    if not M.canExchangeFire(a,b) then
        return fail("disorder fire defense/value adapter required") end
    local resistance=panel.ruleReceipts[roundKey(spec.id,"resistance",round)]
    -- 16.2.8: a cavalry target never fires defensively in the exchange.
    local eligible=spec.role=="attacker" or (resistance.request.target_facing=="front" and d.result.cavalry_target~=true)
    if eligible~=spec.fire then return fail("assault fire eligibility mismatch") end
    if spec.fire then
        local die=spec.dice
        if type(die)~="number" or die%1~=0 or die<11 or die>66 or die%10<1 or die%10>6 then return fail("ordered assault fire dice required") end
    elseif spec.dice~=nil then return fail("ineligible assault shooter cannot roll") end
    local result={status="recorded",role=spec.role,fire=spec.fire,dice=spec.dice}
    local request={id=spec.id,round=spec.round,role=spec.role,fire=spec.fire,dice=spec.dice}
    local rollExpected={[d.result.attacker]=a,[d.result.defender]=b}
    if d.result.defender_stack then
        for _,guid in ipairs(d.result.defender_stack) do if guid~=d.result.defender then rollExpected[guid]=panel:unitState(guid) end end
    end
    local receipt={kind="assault_fire_roll",request=request,result=result,expected=rollExpected}
    local action=panel.session.newAction({id=id,step="assault_fire_roll",side=shooter.side,
        options={{id="apply",label=spec.fire and "记录本方火力骰点" or "确认无正面防御火力"}},
        rule_commit=receipt,effects={log="突击 "..spec.id.." "..spec.role.." 火力 "..tostring(spec.dice or "不具资格")}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local function combatUnit(guid,st,role,kind)
    kind=kind or "infantry"
    -- A cavalry target never fires in the exchange (16.2.8), so its printed
    -- fire value may be absent; infantry attackers still need one.
    if kind=="infantry" and (type(st.printed_fire)~="number" or st.printed_fire<=0) then return nil end
    if type(st.printed_melee)~="number" or st.printed_melee<=0
        or type(st.base)~="number" or st.base<st.strength then return nil end
    -- 16.2.7.4: all occupied cells of a multi-hex counter participate and are
    -- merged into the single assault calculation.
    local cellCount=type(st.cells)=="table" and #st.cells>1 and #st.cells or 1
    local unit={id=guid,kind=kind,side=role,hex=st.hex,formation=st.formation,facing="front",arc={"front"},direction="front",
        fire_row=guid,strength=st.strength,base=st.base,echelon=st.echelon,morale=st.morale,state=st.state,
        fire=st.printed_fire,melee=st.printed_melee,first_fire_used=st.first_fire_used,in_assault=true,
        deployed_hexes=cellCount,participating_hexes=cellCount}
    if kind=="cavalry" then
        -- 16.2.8 / 19.14.7: the target did not counter-charge; it resists in
        -- place at half melee. A title without a lance column means no lance.
        unit.readiness=st.readiness
        unit.printed_movement=st.printed_movement or st.printed_mp or st.movement
        unit.lance=st.lance~=nil and st.lance or "-"
        unit.cavalry_class=st.cavalry_class
        if role=="defender" then unit.resisted_in_place=true end
    end
    return unit
end
function M.presentExchange(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true
        or not token(spec.evidence) or spec.additional_dice_shift~=0 then return fail("reviewed ordinary assault fire context required") end
    local round=spec.round or 1
    if round~=1 and round~=2 then return fail("assault round must be 1 or 2") end
    local d,a,b,err=declaration(panel,spec.id,api)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong or unmapped assault player") end
    local id=roundKey(spec.id,"fire-exchange",round)
    local request={id=spec.id,round=spec.round,context_reviewed=true,evidence=spec.evidence,additional_dice_shift=0}
    local duplicate=existing(panel,id,request,a.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    -- 12.11.3: disordered participants keep exchanging fire (at half printed
    -- value); PGD cannot (12.12.3 routes it away before the exchange).
    if not status.ok or status.multi_unit or status.round~=round or status.stage~="fire_exchange"
        or not M.canExchangeFire(a,b) then return fail("ordinary assault fire exchange not pending") end
    local rolls={attacker=panel.ruleReceipts[roundKey(spec.id,"fire-roll-attacker",round)],defender=panel.ruleReceipts[roundKey(spec.id,"fire-roll-defender",round)]}
    local expected={[d.result.attacker]=a,[d.result.defender]=b}
    local defenderUnitGuids={d.result.defender}
    if d.result.defender_stack then
        defenderUnitGuids={}
        for _,guid in ipairs(d.result.defender_stack) do
            local st=guid==d.result.defender and b or panel:unitState(guid)
            -- 12.11.3: a disordered infantry stack keeps only its top counter
            -- firing; lower members stay in the stack as targets, so disorder
            -- among them must not invalidate the frozen exchange.
            if not st or (st.state~="good" and st.state~="disorder") or not ordinary(st,true) then return fail("special-building defender stack changed during fire exchange",guid) end
            expected[guid]=st;defenderUnitGuids[#defenderUnitGuids+1]=guid
        end
    end
    for _,role in ipairs({"attacker","defender"}) do
        if not rolls[role] or not equal(rolls[role].postExpected or rolls[role].expected,expected) then return fail("both unchanged assault fire roll receipts required") end
    end
    local cavalryDef=d.result.cavalry_target==true
    local defenderArm=cavalryDef and "cavalry" or "infantry"
    local lookup=copy(expected)
    if cavalryDef then lookup[d.result.defender]=nil end -- 16.2.8: a cavalry target never fires in the exchange
    if d.result.special_building then for _,guid in ipairs(defenderUnitGuids) do lookup[guid].formation="column" end end -- general infantry uses original printed fire (12.7.3)
    -- 12.11.3 value adapter: the title lookup resolves the good-order table
    -- row only; the shooters below retain disorder so the core applies 1/2
    -- (15.3). A disordered infantry unit at its last strength point is halved
    -- by the lookup (17.2.1) and halved again by the core.
    for _,u in pairs(lookup) do if u and u.state=="disorder" then u.state="good" end end
    local tables=api.title_fire_tables.assaultLookups(api,lookup)
    if not tables.ok then return tables end
    local combat,defense,density=tables.combat,copy(tables.defense),tables.density
    if d.result.special_building then
        if not specialBuildingDefense(api,defense,d.result.building_terrain) then return fail("proofread special-building defense missing") end
    end
    local defenderTotal=0
    for _,guid in ipairs(defenderUnitGuids) do defenderTotal=defenderTotal+expected[guid].strength end
    if a.strength>9 or defenderTotal>9 or b.strength>9 then return fail("dense assault requires special fire defense") end
    if cavalryDef then
        -- The defender is excluded from fire values, so rank density by the
        -- largest counter taking part in the exchange (both are <=9 here).
        density=api.title_fire_tables.density(api.table("anxxx.fire_roll_mods"),math.max(a.strength,defenderTotal))
        if not density.ok then return density end
    end
    local map=spec.map or api.newTitleMap()
    if not map or type(map.terrain)~="function" then return fail("assault map unavailable") end
    local resistance=panel.ruleReceipts[roundKey(spec.id,"resistance",round)]
    local approach=panel.ruleReceipts[roundKey(spec.id,"approach",round)]
    local sides={{role="attacker",guid=d.result.attacker,state=a,facing="front",check=approach.result},
        {role="defender",guid=d.result.defender,state=b,facing=resistance.request.target_facing,check=resistance.result}}
    local values={id="proofread-assault-values",version="proofread",rows={}}
    local disorderDefense=false
    local shooters,targets,attacks,live={},{},{},{}
    local defenderUnits={}
    for _,guid in ipairs(defenderUnitGuids) do
        local st=expected[guid];local unit=combatUnit(guid,st,"defender",defenderArm)
        if not unit then return fail("printed assault combat values required",guid) end
        defenderUnits[#defenderUnits+1]=unit
    end
    for index,side in ipairs(sides) do
        local st=side.state
        local terrain=map.terrain(st.hex)
        local arm=side.role=="defender" and defenderArm or "infantry"
        local targetArm=side.role=="attacker" and defenderArm or "infantry"
        local row,defenseFormation=defense.rows[arm.."|"..st.formation],st.formation
        if st.state=="disorder" then
            -- 12.11/15.3: a disordered target defends on the proofread
            -- disordered general row of its arm; unknown arms keep the
            -- explicit row lookup and fail plainly if their state has no row.
            local disorderRow=arm=="infantry" and "infantry|general|disorder"
                or arm=="cavalry" and "cavalry|general|disorder" or nil
            if not disorderRow or not defense.rows or not defense.rows[disorderRow] then
                return fail("proofread disordered "..arm.." defense missing")
            end
            local generalRow=arm.."|general"
            defense.rows[generalRow]=copy(defense.rows[disorderRow])
            -- The alias replaced the whole general row, so rebuild any
            -- special-building defense cells the row previously carried.
            if d.result.special_building and not specialBuildingDefense(api,defense,d.result.building_terrain) then
                return fail("proofread special-building defense missing")
            end
            row,defenseFormation,disorderDefense=defense.rows[generalRow],"general",
                "12.11/15.3 proofread "..arm.." general disorder row"
        end
        if type(terrain)~="table" or type(terrain.terrain)~="string" or (terrain.sub~=nil and terrain.sub~="") or not row
            or not row.cells[terrain.terrain.."|"..side.facing] then return fail("ordinary assault terrain defense missing") end
        local unit=side.role=="defender" and copy(defenderUnits[1]) or combatUnit(side.guid,st,side.role)
        if not unit then return fail("printed assault combat values required",side.guid) end
        live[index]=unit
        local targetStack={}
        for _,member in ipairs(side.role=="defender" and defenderUnits or {unit}) do targetStack[#targetStack+1]=member end
        targets[#targets+1]={hex=st.hex,side=side.role,personnel={targetArm},formation=defenseFormation,
            terrain=terrain.terrain,facing=side.facing,strength=side.role=="defender" and defenderTotal or st.strength,stack=targetStack}
        if rolls[side.role].result.fire then
            local v=tables.values[side.guid]
            if not v or not v.ok then return fail("assault fire value missing") end
            local rowValue=copy(v.row)
            local shoot=copy(unit)
            if rowValue.mode=="multiplier" then rowValue.multiplier=rowValue.multiplier*side.check.fire_multiplier
            elseif rowValue.mode=="printed" then shoot.printed_fire=v.printed_fire*side.check.fire_multiplier
            else return fail("unsupported assault fire value") end
            shoot.firing_points=v.firing_points
            values.rows[side.guid]=rowValue
            shooters[#shooters+1]=shoot
            local other=sides[3-index]
            attacks[#attacks+1]={shooter_hex=st.hex,shooter_side=side.role,shooter_unit=side.guid,
                target_hex=other.state.hex,target_side=other.role,dice=rolls[side.role].result.dice,
                target_kind=targetArm,target_band="short",event_id=id.."|"..side.role,rule="16.1.1"}
        end
    end
    local exchange=api.assaultCombat.fireExchange({phase_id=id,shooters=shooters,targets=targets,attacks=attacks,
        inject={fire_value=values,fire_defense=defense,density=density,fire_table=combat}})
    if exchange.status~="ok" or type(exchange.strength_ledger)~="table" or #(exchange.casualty_detail.unallocated or {})>0 then
        local dt=exchange and exchange.detail and exchange.detail.trace
        return fail("assault fire exchange unresolved ("..tostring(exchange.status)..":"..tostring(exchange.reason)..";fp="..tostring(dt and dt.firepower)..";def="..tostring(dt and dt.defense)..")",exchange)
    end
    local patches={}
    local after={}
    local attackerAfter=combatUnit(d.result.attacker,a,"attacker")
    for index,side in ipairs(sides) do
        if side.role=="attacker" then
            local n=exchange.strength_ledger[side.state.hex] and exchange.strength_ledger[side.state.hex][side.guid] or side.state.strength
            if type(n)~="number" or n<0 or n>side.state.strength then return fail("assault fire ledger invalid") end
            local patch={guid=side.guid,strength=n}
            if rolls[side.role].result.fire then patch.first_fire_used=true end
            patches[#patches+1]=patch
            attackerAfter=combatUnit(side.guid,side.state,side.role)
            attackerAfter.strength=d.result.special_building and math.min(6,n) or n
            if d.result.special_building then attackerAfter.actual_strength=n;attackerAfter.special_building_points=math.min(6,n) end
        else
            local remaining=6
            for _,guid in ipairs(defenderUnitGuids) do
                local st=expected[guid]
                local n=exchange.strength_ledger[st.hex] and exchange.strength_ledger[st.hex][guid] or st.strength
                if type(n)~="number" or n<0 or n>st.strength then return fail("assault fire ledger invalid",guid) end
                local patch={guid=guid,strength=n}
                if guid==side.guid and rolls[side.role].result.fire then patch.first_fire_used=true end
                patches[#patches+1]=patch
                local unit=combatUnit(guid,st,"defender",defenderArm)
                if not unit then return fail("printed assault combat values required",guid) end
                if d.result.special_building then
                    local pts=math.min(remaining,n);unit.strength=pts;unit.actual_strength=n;unit.special_building_points=pts;remaining=remaining-pts
                else unit.strength=n end
                after[#after+1]=unit
            end
        end
    end
    exchange.melee_groups={{id="ordinary",attacker={attackerAfter},defender=copy(after),
        attacker_context={target_direction=resistance.request.target_facing},target_hex=b.hex,special_building=d.result.special_building==true}}
    -- 16.1.1 3b: assault fire casualties do not generate morale checks for
    -- participants. Keep the underlying core events as evidence, not tasks.
    local result={status="ok",exchange=exchange,casualty_morale_suppressed="16.1.1 3b",
        disorder_defense_basis=disorderDefense,
        attacker_losses=exchange.attacker_losses,defender_losses=exchange.defender_losses}
    local receipt={kind="assault_fire_exchange",request=request,result=result,expected=expected}
    local action=panel.session.newAction({id=id,step="assault_fire_exchange",side=a.side,
        options={{id="apply",label="同时落实攻防火力伤亡"}},
        rule_commit=receipt,effects={units=patches,log="突击 "..spec.id.." 双方同时火力伤亡"}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end
function M.presentMelee(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or type(spec.commander_dice_modifier)~="number" or spec.commander_dice_modifier%1~=0 then
        return fail("reviewed ordinary assault melee context required")
    end
    local round=spec.round or 1
    if round~=1 and round~=2 then return fail("assault round must be 1 or 2") end
    local d,a,b,err=declaration(panel,spec.id,api)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong or unmapped assault melee player") end
    local id=roundKey(spec.id,"melee",round)
    local request={id=spec.id,round=spec.round,dice=spec.dice,context_reviewed=true,evidence=spec.evidence,commander_dice_modifier=spec.commander_dice_modifier}
    local duplicate=existing(panel,id,request,a.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.multi_unit or status.round~=round or status.stage~="melee" then return fail("assault melee not pending",status) end
    local exchange=panel.ruleReceipts[roundKey(spec.id,"fire-exchange",round)]
    local group=exchange.result.exchange.melee_groups[1]
    local resolved=api.assaultCombat.meleeForAssault({use_fire_fight=status.use_fire_fight==true},copy(group),{
        dice=spec.dice,dice_modifier=status.melee_modifier+spec.commander_dice_modifier,defense_shifts=status.defensive_shift,
        huzzah_shifts=0,attacker_modifier=0,defender_modifier=0})
    if resolved.status~="result" and resolved.status~="blank" and resolved.status~="ok" then return fail("assault melee table unresolved",resolved) end
    local code=resolved.code or resolved.kind or resolved.result
    if type(code)~="string" then return fail("assault melee result code missing") end
    local core={status="ok",code=code,detail=resolved}
    local result={status="ok",core=core,code=code,table_result=resolved}
    local receipt={kind="assault_melee",request=request,result=result,expected={[d.result.attacker]=a,[d.result.defender]=b}}
    local action=panel.session.newAction({id=id,step="assault_melee",side=a.side,
        options={{id="apply",label="记录近战结果，等待位移或后续"}},
        rule_commit=receipt,effects={log="突击 "..spec.id.." 近战 "..code}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- Actual 16.7 flinch path resolution: the owning player supplies choices
-- only where the move core finds a tie. Every candidate edge is reviewed;
-- no occupied destination or unverified harassment is silently accepted.
positionSnapshot=function(panel)
    local expected={}
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or st.hex~=hex or not token(st.side) then return nil end
        expected[guid]=st
    end
    return expected
end
local function list(t)
    if type(t)~="table" then return false end
    for k in pairs(t) do if type(k)~="number" or k%1~=0 or k<1 or k>#t then return false end end
    for i=1,#t do if t[i]==nil then return false end end
    return true
end
local function zonesFor(panel,st,zones)
    local out={}
    for _,z in ipairs(zones) do
        if type(z)~="table" or z.side==st.side or not token(z.hex) then return nil end
        local source=type(z.unit)=="table" and (z.unit.guid or z.unit.id) or z.unit
        -- 每个影响区单独计数。只接受能唯一定位到盘面算子的来源。
        local found,count=nil,0
        for guid,u in pairs(panel.units) do
            if guid==source or u.id==source then
                found=guid
                count=count+1
            end
        end
        if count~=1 then return nil end
        local u=panel:unitState(found)
        if not u or u.side~=z.side or (u.arm or u.kind)~=z.arm or u.removed
            or not panel.adapter.positions[found] or not panel.adapter.coords.adjacent(u.hex,z.hex,panel.adapter.grid) then return nil end
        out[#out+1]={unit={id=found},side=u.side,arm=z.arm,hex=z.hex}
    end
    return out
end
-- 16.8 ordinary one-counter reserve, advancing into a vacant clear hex
-- next to a round-one combatant. Full path, half printed MP, all reviewed
-- influence zones and one locked morale die precede any actual placement.
function M.presentReserveCommit(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or not token(spec.guid)
        or (spec.role~="attacker" and spec.role~="defender") or spec.context_reviewed~=true or not token(spec.evidence)
        or (spec.charge_zone_clear~=true and spec.reserve_reaction~=true) or not list(spec.path) or #spec.path<1 or #spec.path>2
        or not list(spec.zones) or not list(spec.modifiers) or (spec.reaction_order~=nil and not list(spec.reaction_order))
        then return fail("reviewed ordinary reserve path and die required") end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return err end
    local side=spec.role=="attacker" and a.side or b.side
    local st=panel:unitState(spec.guid)
    if not st or st.side~=side or panel:resolvePlayerSide(player,{})~=side then return fail("wrong or unmapped reserve player") end
    local attempts=reserveAttempts(panel,spec.id,spec.role)
    if not attempts then return fail("reserve attempt sequence invalid") end
    if spec.more~=nil and type(spec.more)~="boolean" then return fail("reserve continuation decision must be boolean") end
    local intermediate=spec.more==true
    local id=key(spec.id,intermediate and ("reserve-attempt-"..spec.role..":"..#spec.guid..":"..spec.guid) or "reserves-"..spec.role)
    local request={id=spec.id,guid=spec.guid,role=spec.role,dice=spec.dice,context_reviewed=true,evidence=spec.evidence,
        charge_zone_clear=spec.reserve_reaction~=true and true or nil,reserve_reaction=spec.reserve_reaction==true and true or nil,
        path=copy(spec.path),zones=copy(spec.zones),modifiers=copy(spec.modifiers),stack_order_reviewed=spec.stack_order_reviewed,stack_evidence=spec.stack_evidence,
        reaction_order=spec.reaction_order and copy(spec.reaction_order) or nil}
    if intermediate then request.more=true end
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.round~=1 or (status.stage~="commit_reserves_"..spec.role and status.stage~="reserve_reaction_result_pending") then return fail("reserve commitment order required",status) end
    local proposal,proposalId,proposalError=pendingReserveReaction(panel,spec.id)
    if proposalError then return proposalError end
    if proposal and (proposal.result.commit_id~=id or not equal(proposal.request,request)) then return fail("reserve reaction commitment is locked") end
    local reactionDecision
    if proposal then
        reactionDecision=panel.ruleReceipts[proposal.result.opportunity.reaction_proposals[1].."-decided"]
        if reactionDecision and reactionDecision.decision~="decline" then
            local proof=api.reactionFlow.completedOpportunityAS(panel,proposalId,spec.guid)
            if not proof.ok then proof=api.reactionFlow.completedOpportunityDS(panel,proposalId,spec.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityAD(panel,proposalId,spec.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityAR(panel,proposalId,spec.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityBounce(panel,proposalId,spec.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityDD(panel,proposalId,spec.guid) end
            if not proof.ok then proof=api.reactionFlow.completedReserveOpportunityDR(panel,proposalId,spec.guid) end
            if status.stage~="reserve_reaction_result_pending" or not proof.ok then return fail("successful reserve opportunity contact requires actual battle",status.reserve_reaction) end
            -- 19.18.3 step 6: even if the reacting rider surrendered,
            -- the target may not continue the voluntary reserve entry.
            -- Record a distinct interruption, not a failed reserve die
            -- or a fake decline. This commitment's own ID is final.
            local expected=positionSnapshot(panel)
            if not expected then return fail("reserve interruption board missing") end
            if proof.ds or proof.defender_removed then
                if not st.removed or st.strength~=0 or panel.adapter.positions[spec.guid]~=nil or not equal(st,proof.mover_state) then return fail("reserve opportunity physical removal changed") end
            elseif (not proof.dr and not ordinary(st)) or (proof.dr and (st.removed or (st.arm or st.kind)~="infantry"
                    or st.state~="pgd" or st.formation~="pgd" or st.remaining_mp~=0 or st.multi_hex or st.points~=st.strength
                    or st.strength<=0 or type(st.facing)~="table" or st.facing.all_around~=true or not equal(st,proof.mover_state)))
                or st.in_assault~=false or st.assault_target~=false or st.charge_targeted~=false
                or panel.adapter.positions[spec.guid]~=((proof.dd or proof.dr) and proof.mover_state.hex or proposal.result.from) then return fail("reserve interruption survivor changed") end
            local result={status="ok",committed={},failed={},interrupted={{id=spec.guid,reason=proof.ds and "opportunity_combat_DS" or (proof.ad or proof.ar or proof.bounce or proof.dd or proof.dr) and ("opportunity_combat_"..proof.code) or "opportunity_combat_AS",battle_id=proof.decision_id}},
                reserve_reaction_decision=proof.decision_id,opportunity_finish=proof.finish_id}
            if intermediate then result.sequence=#attempts+1 end
            local receipt={kind=intermediate and "assault_reserve_attempt" or "assault_reserve_commit",request=request,result=result,
                expected=expected,position_snapshot=copy(panel.adapter.positions)}
            local action=panel.session.newAction({id=id,step="assault_reserve_commit",side=side,
                options={{id="apply",label="实际机会冲锋结束，原预备投入中断"}},
                rule_commit=receipt,effects={units=(proof.ds or proof.defender_removed) and {} or {{guid=spec.guid,remaining_mp=0}},log="预备队机会冲锋中断 "..spec.guid}})
            local shown=panel:present(action);if not shown.ok then return shown end
            return {ok=true,action_id=id,result=copy(result),panel=shown}
        end
    end
    if #attempts>0 and not intermediate then return fail("finalize multiple reserve attempts with explicit no-more-reserves decision") end
    for _,attempt in ipairs(attempts) do if attempt.request.guid==spec.guid then return fail("reserve candidate already attempted") end end
    if not ordinary(st) or st.state~="good" or st.in_assault~=false or st.assault_target~=false or st.charge_targeted==true or st.charge_active==true or not bound(panel,spec.guid,st) then
        return fail("ordinary eligible reserve counter required")
    end
    local printed=st.printed_movement or st.printed_mp
    if type(printed)~="number" or printed<=0 or (st.printed_movement and st.printed_mp and st.printed_movement~=st.printed_mp) then
        return fail("reserve printed movement missing")
    end
    local expected=positionSnapshot(panel);if not expected then return fail("complete reserve board occupancy required") end
    local zones=zonesFor(panel,st,spec.zones);if not zones then return fail("reserve influence source invalid") end
    local function influence(hex)for _,zone in ipairs(zones) do if zone.hex==hex then return true end end;return false end
    if influence(st.hex) then return fail("reserve starts in enemy influence") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local ctx=api.title_movement.retreatContext(api,map,st);if not ctx.ok then return ctx end
    local function adjacentRound1(hex)
        return panel.adapter.coords.adjacent(hex,a.hex,panel.adapter.grid) or panel.adapter.coords.adjacent(hex,b.hex,panel.adapter.grid)
    end
    local function adjacentCommitted(hex)
        for _,role in ipairs({"attacker","defender"}) do
            local prior=reserveAttempts(panel,spec.id,role)
            if not prior then return false end
            local committed={}
            for _,attempt in ipairs(prior) do for _,u in ipairs(attempt.result.committed or {}) do committed[#committed+1]=u end end
            local final=panel.ruleReceipts[key(spec.id,"reserves-"..role)]
            for _,u in ipairs(final and final.result.committed or {}) do committed[#committed+1]=u end
            for _,unit in ipairs(committed) do
                local pos=panel.adapter.positions[unit.id]
                if pos and panel.adapter.coords.adjacent(hex,pos,panel.adapter.grid) then return true end
            end
        end
        return false
    end
    local function commitment(hex)
        local route=panel.adapter.coords.route(st.hex,hex,panel.adapter.grid)
        if not route.ok or route.steps<1 or route.steps>2 then return false end
        for _,direction in ipairs({"E","SE","SW","W","NW","NE"}) do
            if api.move.edgeRelation(st.facing,direction)=="front" then
                local near=panel.adapter.coords.neighbor(st.hex,direction,panel.adapter.grid)
                local onward=near and panel.adapter.coords.route(near,hex,panel.adapter.grid)
                if onward and onward.ok and onward.steps==route.steps-1 then return true end
            end
        end
        return false
    end
    local from,spent,steps=st.hex,0,{}
    local joinedOrder,joinedFormation,joinedFacing,arrivedSeq
    local seen={[from]=true}
    for index,to in ipairs(spec.path) do
        if not token(to) or seen[to] or not panel.adapter.coords.adjacent(from,to,panel.adapter.grid) or not commitment(to) then
            return fail("reserve path leaves valid front commitment zone",to)
        end
        local terrain=map.terrain(to)
        if not ordinaryAssaultTerrain(terrain) then
            return fail("reserve path forbidden or special terrain requires dedicated resolver",to)
        end
        local occupants,enemyOccupied={},false
        for guid,u in pairs(expected) do if u.hex==to then occupants[#occupants+1]=u;if u.side~=side then enemyOccupied=true end end end
        if enemyOccupied then return fail("reserve path crosses enemy occupied hex",to) end
        local arrival=copy(st)
        if #occupants>0 then
            local original=spec.role=="attacker" and d.result.attacker or d.result.defender
            if index~=#spec.path or spec.stack_order_reviewed~=true or not token(spec.stack_evidence)
                or panel.adapter.positions[original]~=to then return fail("reserve must join reviewed friendly first-round stack",to) end
            joinedOrder=assaultStackOrder(panel,spec.id,to)
            if not joinedOrder or joinedOrder[1]~=original then return fail("reserve stack order unresolved",to) end
            local top=expected[original]
            -- Ordinary column stack uses precisely the top counter's defensive
            -- and offensive fire; line stack and special formations stay pending.
            if top.formation~="column" and top.formation~="line" then return fail("ordinary line or column reserve join required") end
            joinedFormation=top.formation;joinedFacing=copy(top.facing);arrivedSeq=0
            for _,u in ipairs(occupants) do
                if not ordinary(u) or u.state~="good" or u.side~=side or u.formation~=joinedFormation
                    or not equal(u.facing,joinedFacing) or u[spec.role=="attacker" and "in_assault" or "assault_target"]~=true then
                    return fail("reserve target stack incompatible",to)
                end
                arrivedSeq=math.max(arrivedSeq,u.arrived_seq or 0)
            end
            joinedOrder[#joinedOrder+1]=spec.guid
            arrival.formation=joinedFormation;arrival.facing=joinedFacing
        end
        local title=api.title_movement.context(api,{from=from,to=to},arrival,{map=map,existing_units=occupants,zones={},enemy_combat_hexes={}})
        if not title.stacking then return fail("reserve stack capacity missing",title) end
        local all={arrival};for _,u in ipairs(occupants) do all[#all+1]=u end
        local checkedStack=api.stacking.checkStack({units=all,terrain=terrain.terrain,chart=title.stacking.chart})
        if checkedStack.status~="ok" then return fail("reserve destination stack illegal",checkedStack) end
        local cost=api.move.stepCost({map=ctx.map,chart=ctx.chart,unit=st,from=from,to=to,voluntary=true})
        if cost.status~="ok" then return fail("reserve movement cost unresolved",cost) end
        local reaction=api.opportunity.check({mover={id=spec.guid,side=side,kind="infantry",state=st.state,formation=st.formation},
            action="leave",from=from,to=to,zones=zones})
        if reaction.status~="ok" or reaction.opportunity_fire or reaction.opportunity_reactions then
            return fail("reserve opportunity reaction pending",reaction)
        end
        spent=spent+cost.cost
        steps[#steps+1]={hex=to,enemy_occupied=false,generic_formation_terrain=false,in_commitment_zone=true,
            enemy_influence=influence(to),adjacent_to_round1=adjacentRound1(to),adjacent_to_committed=adjacentCommitted(to),cost=cost.cost}
        from=to;seen[to]=true
    end
    if not joinedOrder and not adjacentRound1(from) then return fail("reserve destination must adjoin a first-round participant") end
    local reasons,known={},{}
    for _,mod in ipairs(spec.modifiers) do
        if type(mod)~="table" or not token(mod.source) or known[mod.source] or type(mod.value)~="number" or mod.value%1~=0 then
            return fail("reserve morale modifier invalid or duplicate")
        end
        known[mod.source]=true;reasons[#reasons+1]={unit=spec.guid,source=mod.source,value=mod.value}
    end
    local candidate={id=spec.guid,kind="infantry",formation=st.formation,in_enemy_influence=false,in_commitment_zone=true,
        printed_mp=printed,path_cost=spent,path=steps,destination={hex=from,empty=joinedOrder==nil,friendly_round1_stack=joinedOrder~=nil,stack_legal=true},
        stack={{id=spec.guid,kind="infantry",state=st.state,morale=st.morale}},morale_reasons=reasons}
    local result=api.assaultReserves.make({morale=api.morale,move=function(c,path)
        return {status="ok",from=st.hex,to=c.destination.hex,path=copy(path),physically_pending=true}
    end}).commit({side=side,candidates={candidate},choices={spec.guid},dice_by_id={[spec.guid]=spec.dice},event_id=id})
    if result.status~="ok" or #result.committed+#result.failed~=1 then return fail("reserve rule unresolved",result) end
    local moved=#result.committed==1
    -- Don't let the older reviewed-clear assertion skip an opportunity
    -- that is already known from this supported straight frontal geometry.
    if moved and spec.reserve_reaction~=true then
        for guid,u in pairs(expected) do
            if u.side~=side and (u.arm or u.kind)=="cavalry" and u.formation=="line" and u.state=="good"
                and u.readiness=="ready" and u.charge_active==false and u.charge_contact==false and u.charge_flipped==false
                and type(u.strength)=="number" and u.strength>4 and type(u.facing)=="table" then
                local front=u.facing.edges or u.facing.front
                if list(front) and #front==2 then for _,dir in ipairs(front) do
                    local h=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
                    if h and panel.adapter.coords.neighbor(h,dir,panel.adapter.grid)==st.hex then
                        return fail("actual reserve cavalry opportunity requires reserve_reaction",guid)
                    end
                end end
            end
        end
    end
    if moved and spec.reserve_reaction==true then
        -- 19.18.2/3: one ordinary reserve starts two straight frontal hexes
        -- from a ready line rider, outside all initial adjacent combat zones.
        -- The supported window locks the first leaving step (before any
        -- placement); a two-step path may finish after decline/failed morale,
        -- but a rider whose zone only covers a later step needs a staged move
        -- receipt that does not exist yet.
        if joinedOrder then return fail("reserve opportunity requires single empty entry") end
        local function straightCavalryAt(hex)
            local out={}
            for guid,u in pairs(expected) do
                local arm=u.arm or u.kind
                if u.side~=side and arm=="cavalry" and u.formation=="line" and u.state=="good"
                    and u.readiness=="ready" and u.charge_active==false and u.charge_contact==false and u.charge_flipped==false
                    and type(u.strength)=="number" and u.strength>4 and type(u.facing)=="table" then
                    local front=u.facing.edges or u.facing.front
                    if list(front) and #front==2 then
                        local dirs={"E","SE","SW","W","NW","NE"};local valid=false
                        for i,dir in ipairs(dirs) do local nextDir=dirs[i%6+1]
                            if (front[1]==dir and front[2]==nextDir) or (front[2]==dir and front[1]==nextDir) then valid=true end
                        end
                        if valid then for _,dir in ipairs(front) do
                            local h=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
                            if h and panel.adapter.coords.neighbor(h,dir,panel.adapter.grid)==hex then out[#out+1]=guid end
                        end end
                    end
                end
            end
            return out
        end
        local stepFrom=st.hex
        for index,to in ipairs(spec.path) do
            local found=straightCavalryAt(stepFrom)
            if #found>0 and index>1 then return fail("reserve later-step cavalry opportunity requires dedicated resolver",found[1]) end
            stepFrom=to
        end
        local riders={}
        local dirs={"E","SE","SW","W","NW","NE"}
        for guid,u in pairs(expected) do
            local arm=u.arm or u.kind
            if u.side~=side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and u.strength>0 then
                local fromRoute=panel.adapter.coords.route(u.hex,st.hex,panel.adapter.grid)
                local toRoute=panel.adapter.coords.route(u.hex,from,panel.adapter.grid)
                if not fromRoute.ok or not toRoute.ok then return fail("reserve opportunity actual distance missing",guid) end
                if fromRoute.steps<=1 then return fail("reserve start adjacent enemy requires influence resolver",guid) end
                if arm=="cavalry" and (fromRoute.steps<=2 or toRoute.steps<=2) then
                    if fromRoute.steps~=2 or u.formation~="line" or u.state~="good" or u.readiness~="ready"
                        or u.charge_active~=false or u.charge_contact~=false or u.charge_flipped~=false or u.strength<=4
                        or not bound(panel,guid,u) then return fail("reserve complex cavalry opportunity pending",guid) end
                    local front=type(u.facing)=="table" and (u.facing.edges or u.facing.front)
                    if not list(front) or #front~=2 then return fail("reserve rider front missing",guid) end
                    local valid=false
                    for i,dir in ipairs(dirs) do local nextDir=dirs[i%6+1]
                        if (front[1]==dir and front[2]==nextDir) or (front[2]==dir and front[1]==nextDir) then valid=true end
                    end
                    if not valid then return fail("reserve rider front invalid",guid) end
                    local middle
                    for _,dir in ipairs(front) do
                        local h=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
                        if h and panel.adapter.coords.neighbor(h,dir,panel.adapter.grid)==st.hex then middle=h end
                    end
                    if not middle then return fail("reserve non-straight cavalry opportunity pending",guid) end
                    for _,other in pairs(expected) do if other.hex==middle then return fail("reserve rider path occupied",guid) end end
                    local terrain=map.terrain(middle)
                    local edge=terrain and api.move.edgeInfo(map,u.hex,middle)
                    if type(terrain)~="table" or terrain.terrain~="Clear" or (terrain.sub and terrain.sub~="") or not edge
                        or edge.slope~=0 or edge.river~=0 or edge.stream~=0 then return fail("reserve rider path unverified",guid) end
                    riders[#riders+1]={guid=guid,hex=middle,side=u.side}
                end
            end
        end
        if #riders==0 then return fail("no supported actual reserve cavalry opportunity") end
        if spec.reaction_order~=nil then
            if #spec.reaction_order~=#riders then return fail("reserve reaction order incomplete") end
            local ranks={}
            for i,g in ipairs(spec.reaction_order) do
                if not token(g) or ranks[g] then return fail("reserve reaction order invalid") end
                ranks[g]=i
            end
            for _,r in ipairs(riders) do if not ranks[r.guid] then return fail("reserve reaction order missing source",r.guid) end end
            table.sort(riders,function(a,b) return ranks[a.guid]<ranks[b.guid] end)
        else
            table.sort(riders,function(a,b) return a.guid<b.guid end)
        end
        local root=id.."-reserve-proposal"
        local function windowPid(index) return index==1 and root or root.."-window-"..index.."-proposal" end
        local function previousPid(index) if index>1 then return windowPid(index-1) end return nil end
        local function freeze(index)
            local r=riders[index];local pid=windowPid(index)
            return {status="pending",commit_id=id,reserve=copy(result),from=st.hex,to=from,mover_guid=spec.guid,mover_side=side,
                rider_guid=r.guid,rider_to=r.hex,window_index=index,window_count=#riders,candidates=copy(riders),
                previous_proposal_id=previousPid(index),
                opportunity={opportunity_fire=false,opportunity_reactions=true,
                reaction_proposals={pid.."-"..r.side},reaction_sources={{unit={id=r.guid},side=r.side,arm="cavalry",hex=st.hex}}}}
        end
        local function issue(index,frozen)
            local pid=windowPid(index)
            local action=panel.session.newAction({id=pid,step="assault_reserve_reaction_proposal",side=side,
                options={{id="apply",label=index==1 and "锁定已通过投入检定及实际机会反应" or "确认下一支骑兵机会反应"}},
                rule_commit={kind="assault_reserve_reaction_proposal",guid=spec.guid,request=request,result=frozen,expected=expected,
                    position_snapshot=copy(panel.adapter.positions)},effects={log="预备队投入机会反应 "..spec.guid.."（"..index.."/"..#riders.."）"}})
            local shown=panel:present(action);if not shown.ok then return shown end
            return {ok=true,action_id=pid,result=copy(frozen),panel=shown}
        end
        if proposal then
            local index=proposal.result.window_index or 1
            local r=riders[index]
            local recorded=proposal.result.candidates
            if recorded==nil and index==1 then
                local source=proposal.result.opportunity and proposal.result.opportunity.reaction_sources and proposal.result.opportunity.reaction_sources[1]
                recorded={{guid=proposal.result.rider_guid,hex=proposal.result.rider_to,side=source and source.side}}
            end
            if not r or proposalId~=windowPid(index) or (proposal.result.window_count or 1)~=#riders
                or not equal(proposal.expected,expected) or not equal(proposal.result.reserve,result)
                or not equal(recorded,riders)
                or proposal.result.rider_guid~=r.guid or proposal.result.rider_to~=r.hex
                or proposal.result.previous_proposal_id~=previousPid(index) then
                return fail("reserve opportunity snapshot changed")
            end
            if not reactionDecision then return {ok=true,duplicate=true,action_id=proposalId,result=copy(proposal.result)} end
            if reactionDecision.kind~="cavalry_reaction_decision" or reactionDecision.guid~=r.guid or reactionDecision.decision~="decline"
                or not equal(reactionDecision.expected,expected) or not equal(reactionDecision.postExpected,expected) then return fail("reserve opportunity decline proof changed") end
            if index<#riders then return issue(index+1,freeze(index+1)) end
            result.reserve_reaction_decision=proposal.result.opportunity.reaction_proposals[1].."-decided"
        else
            return issue(1,freeze(1))
        end
    end
    local patches,moves={},{}
    if moved then
        local patch={guid=spec.guid,hex=from}
        if joinedOrder then patch.formation=joinedFormation;patch.facing=joinedFacing;patch.arrived_seq=arrivedSeq+1;result.committed[1].joined_order=copy(joinedOrder) end
        patch[spec.role=="attacker" and "in_assault" or "assault_target"]=true
        patches[1]=patch;moves[spec.guid]={from=st.hex,to=from}
    end
    if intermediate then result.sequence=#attempts+1 end
    local receipt={kind=intermediate and "assault_reserve_attempt" or "assault_reserve_commit",request=request,result=result,expected=expected,
        position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    local action=panel.session.newAction({id=id,step="assault_reserve_commit",side=side,
        options={{id="apply",label=moved and "投入预备队至 "..from or "投入检定失败，留在原地"}},
        rule_commit=receipt,effects={units=patches,log="预备队投入检定 "..spec.guid.." "..tostring(spec.dice)}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 13.2.6: during a rout a hex counts as cover only when it is one of the
-- listed non-open terrain types (never open ground).
local function retreatIsCover(map,hex)
    local t=map.terrain(hex);local name=type(t)=="table" and t.terrain or t
    name=tostring(name or ""):lower()
    return name=="forest" or name=="marsh" or name=="orchard" or name=="cultivated"
        or name=="village" or name=="church" or name=="town" or name=="building"
        or name=="woods" or name=="swamp"
end
function M.presentResult(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed assault result inputs required")
    end
    local round=spec.round or 1
    if round~=1 and round~=2 then return fail("assault round must be 1 or 2") end
    local d,a,b,err=declaration(panel,spec.id,api)
    if not d then return err end
    local melee=panel.ruleReceipts[roundKey(spec.id,"melee",round)]
    if not melee then return fail("confirmed melee result required") end
    local code=melee.result.code
    local surrender=code=="AS" or code=="DS"
    local attackerLost=code:match("^AD%d*$")~=nil or code=="AS" or code=="AR"
    local defenderLost=code:match("^DD%d*$")~=nil or code=="DS" or code=="DR"
    if not attackerLost and not defenderLost and code~="blank" then return fail("unsupported melee result",code) end
    local guid=attackerLost and d.result.attacker or defenderLost and d.result.defender
    local losing=attackerLost and a or defenderLost and b or a
    local rout=code=="AR" or code=="DR" or (not surrender and guid~=nil and losing.state=="disorder")
    local noFlinch=defenderLost and d.result.special_building and not surrender and not rout and code:match("^DD%d+$")~=nil
    if panel:resolvePlayerSide(player,{})~=losing.side then return fail("wrong or unmapped melee result player") end
    local id=roundKey(spec.id,"outcome",round)
    local request={id=spec.id,round=spec.round,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices),zones=copy(spec.zones),harassment_clear=spec.harassment_clear}
    local duplicate=existing(panel,id,request,losing.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.round~=round or status.stage~="apply_results" then return fail("melee result application not pending",status) end
    local defenderOrder
    if defenderLost and type(d.result.defender_stack)=="table" and #d.result.defender_stack>1 then
        -- 16.7.1 exception: every counter of a joined stack inside a special
        -- building never flinches; DD# disorders the whole stack in place and
        -- DS surrenders the whole stack. Rout of a joined stack stays blocked.
        if not (noFlinch or surrender) then
            return fail("special-building joined defender stack rout requires grouped result resolver")
        end
        if d.result.defender_stack[1]~=d.result.defender then return fail("defender stack order changed",d.result.defender_stack[1]) end
        defenderOrder=d.result.defender_stack
    end
    local multi
    if status.multi_unit then
        if round~=2 or not defenderLost then return fail("multi-attacker loss requires dedicated multi-retreat",status) end
        multi=multiPlan(api,panel,spec.id,d,a,b)
        if not multi then return fail("multi-defender group changed") end
    end
    local expected=positionSnapshot(panel)
    if not expected then return fail("complete board occupancy required") end
    local pathPlan
    local group={id="ordinary",attacker={combatUnit(d.result.attacker,a,"attacker")},
        defender={combatUnit(d.result.defender,b,"defender",d.result.cavalry_target and "cavalry" or "infantry")}}
    if not group.attacker[1] or not group.defender[1] then return fail("printed combat data missing") end
    if defenderOrder then
        for i=2,#defenderOrder do
            local member=defenderOrder[i]
            local st=expected[member]
            if not st or st.hex~=b.hex or st.side~=b.side or not ordinary(st,true) then return fail("joined special-building defender changed",member) end
            local cu=combatUnit(member,st,"defender")
            if not cu then return fail("printed combat data missing",member) end
            group.defender[i]=cu
        end
    end
    if multi then
        for i=2,#multi.attacker do
            local guid=multi.attacker[i]
            group.attacker[i]=combatUnit(guid,multi.states[guid],"attacker")
            if not group.attacker[i] then return fail("printed additional attacker data missing",guid) end
        end
    end
    if noFlinch then group.special_building=true end
    if guid and not surrender and not noFlinch then
        if (losing.state~="good" and losing.state~="disorder") or not list(spec.choices) or not list(spec.zones) or spec.harassment_clear~=true then
            return fail("ordered retreat choices, reviewed influence zones and no harassment required")
        end
        local zones=zonesFor(panel,losing,spec.zones)
        if not zones then return fail("retreat influence source invalid") end
        local enemies={}
        for other,u in pairs(expected) do
            local arm=u.arm or u.kind
            if u.side~=losing.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") then
                if type(u.strength)~="number" then return fail("enemy strength missing") end
                if u.strength>0 then enemies[#enemies+1]={id=other,hex=u.hex,kind=arm} end
            end
        end
        local map=spec.map or api.newTitleMap(spec.edge_review)
        local ctx=api.title_movement.retreatContext(api,map,losing,{cover_ok=rout})
        if not ctx.ok then return ctx end
        local spaces=tonumber(code:sub(3)) or 0
        local mover=copy(losing)
        local allowance
        if rout then
            local printed=losing.printed_movement or losing.printed_mp
            if type(printed)~="number" or printed<=0 or (losing.printed_movement and losing.printed_mp and losing.printed_movement~=losing.printed_mp) then
                return fail("verified printed general-side movement required for rout")
            end
            allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
            if allowance.status~="ok" then return fail("rout movement allowance unavailable",allowance) end
            mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
        end
        local function distance(x,y)return hexDistance(panel.adapter,x,y) end
        local function isCover(hex) return retreatIsCover(map,hex) end
        local collapse=losing.multi_hex==true or (type(losing.cells)=="table" and #losing.cells>1)
        local startHex=spec.collapse_hex or losing.hex
        if collapse and type(losing.cells)=="table" then
            local member=false
            for _,h in ipairs(losing.cells) do if h==startHex then member=true end end
            if not member and startHex~=losing.hex then return fail("multi_hex retreat collapse hex not in formation",startHex) end
        end
        local planned
        if guid and not surrender and (losing.arm or losing.kind)=="artillery"
            and (losing.artillery_state=="unlimbered" or losing.artillery_state=="deployed" or losing.formation=="unlimbered") then
            local reason="deployed_artillery_forced_displacement"
            local patch={guid=guid,strength=0,removed=true}
            if attackerLost then patch.in_assault=false else patch.assault_target=false end
            if collapse then patch.cells={startHex};patch.multi_hex=false end
            local receipt={kind="assault_result",request=request,result={status="ok",code=code,retreat_eliminated=true,
                retreat_reason=reason,retreat_guid=guid,path=nil},expected=expected,position_snapshot=copy(panel.adapter.positions)}
            local action=panel.session.newAction({id=id,step="assault_result",side=losing.side,
                options={{id="apply",label="确认放列炮兵被迫位移消灭并等待实体移除"}},rule_commit=receipt,
                effects={units={patch},log="突击 "..spec.id.." 结果 "..code.."："..reason}})
            local shown=panel:present(action);if not shown.ok then return shown end
            return {ok=true,action_id=id,result=copy(receipt.result),panel=shown}
        end
        planned=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=startHex,mode=rout and "rout" or "flinch",
            steps=not rout and spaces or nil,use_all_mp=rout,remaining_mp=allowance and allowance.allowance,
            choices=spec.choices,zones=zones,enemies=enemies,through_friendly={},distance=distance,
            stop_at_distance=rout and 15 or nil,is_cover=rout and isCover or nil,cover_hex=rout and spec.cover_hex or nil})
        if planned.status~="ok" then return fail(planned.reason or "retreat path unresolved",planned) end
        if planned.removed or (not rout and planned.retreated_hexes~=spaces) or planned.retreat_loss>=losing.strength then
            local reason=planned.removed and (planned.off_map and "off_map_elimination" or "no_legal_retreat_elimination")
                or "retreat_loss_elimination"
            local patch={guid=guid,strength=0,removed=true}
            if attackerLost then patch.in_assault=false else patch.assault_target=false end
            if collapse then patch.cells={startHex};patch.multi_hex=false end
            local receipt={kind="assault_result",request=request,result={status="ok",code=code,retreat_eliminated=true,
                retreat_reason=reason,retreat_guid=guid,path=nil},expected=expected,position_snapshot=copy(panel.adapter.positions)}
            local action=panel.session.newAction({id=id,step="assault_result",side=losing.side,
                options={{id="apply",label="确认撤退消灭并等待实体移除"}},rule_commit=receipt,
                effects={units={patch},log="突击 "..spec.id.." 结果 "..code.."："..reason}})
            local shown=panel:present(action);if not shown.ok then return shown end
            return {ok=true,action_id=id,result=copy(receipt.result),panel=shown}
        end
        local reached15=planned.ended=="distance_15" or planned.ended=="cover_reached"
        local beyond15=false
        if rout then
            if planned.retreated_hexes==0 and not reached15 then return fail("rout incomplete movement budget",planned) end
            if planned.remaining_mp~=0 and not reached15 then return fail("rout incomplete movement budget",planned) end
            if not reached15 then
                local ok,why=routStaysBeyond15(planned.path,enemies,distance)
                if ok==nil then
                    return fail(why=="distance_missing" and "rout enemy distance missing" or "rout seeking cover unresolved",planned)
                end
                beyond15=ok==true
            end
            planned.allowance=allowance
            if reached15 then planned.cover_reached=planned.ended=="cover_reached" end
            if beyond15 then planned.cover_seek=true end
        end
        for i,choice in ipairs(spec.choices or {}) do
            if planned.path[i+1]==nil then
                if not (rout and (reached15 or beyond15)) then return fail("retreat choice does not match verified path",planned) end
            elseif planned.path[i+1]~=choice then return fail("retreat choice does not match verified path",planned) end
        end
        for i=2,#planned.path do
            for other,u in pairs(expected) do if other~=guid and u.hex==planned.path[i] then return fail("retreat occupied hex requires stack resolver",planned.path[i]) end end
        end
        pathPlan={status="ok",verified=planned,path=copy(planned.path),left=copy(planned.departed),through_friendly={},
            zones=zones,from=losing.hex,to=planned.final_hex,mover={id=guid,side=losing.side,kind="infantry",state=mover.state,formation=mover.formation},collapse=collapse}
    end
    local function unsupported()return {status="missing",reason="other assault result requires dedicated resolver"}end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,
        plan_retreat=function(_,_,opts)
            if not pathPlan or opts.mode~=(rout and "rout" or "flinch") then return unsupported() end
            return copy(pathPlan)
        end,
        apply_retreat=function(_,stack,plan)
            stack[1].hex=plan.to
            if rout then stack[1].state="pgd";stack[1].formation="pgd";stack[1].facing={all_around=true} end
            return {status="ok",moved_to=plan.to}
        end,
        remove_stack=function(_,stack,reason)
            if not surrender or reason~="surrender" then return unsupported() end
            if defenderOrder then
                if #stack~=#defenderOrder then return unsupported() end
                for i,member in ipairs(defenderOrder) do if stack[i].id~=member then return unsupported() end end
                for _,u in ipairs(stack) do u.strength=0 end
                return {status="ok",surrendered=true,units=copy(defenderOrder),physical_removal_pending=true}
            end
            if #stack~=1 or stack[1].id~=guid then return unsupported() end
            stack[1].strength=0
            return {status="ok",surrendered=true,unit=guid,physical_removal_pending=true}
        end,destroy_artillery=unsupported,plan_advance=unsupported,apply_move=unsupported,
        resolve_opportunity=unsupported,
        commander_injury=function()return {status="ok",not_applicable=true,reason="no leader in either single-counter stack"}end})
    local applied=resolver.applyMeleeResults({id=spec.id,round=spec.round,state={}},{{code=code,group=group,detail=melee.result.table_result}})
    if applied.status~="ok" then return fail("melee result rule unresolved",applied) end
    local patches,moves={},{}
    if guid then
        local losingUnits=attackerLost and group.attacker or group.defender
        if surrender then
            for _,after in ipairs(losingUnits) do
                if after.strength~=0 then return fail("surrender rule did not clear strength",after.id) end
                local patch={guid=after.id,strength=0}
                patch[attackerLost and "in_assault" or "assault_target"]=false
                patches[#patches+1]=patch
            end
        elseif noFlinch then
            for _,after in ipairs(losingUnits) do
                local before=expected[after.id]
                if after.state~="disorder" or not before or after.hex~=before.hex or after.strength~=before.strength then return fail("special building disorder without flinch mismatch",after.id) end
                patches[#patches+1]={guid=after.id,state="disorder"}
            end
        else
            local after=losingUnits[1]
            if after.strength~=losing.strength-pathPlan.verified.retreat_loss or after.hex~=pathPlan.to then return fail("retreat damage or position mismatch") end
            patches[1]={guid=guid,strength=after.strength,state=after.state,hex=after.hex}
            if pathPlan.collapse then patches[1].cells={after.hex};patches[1].multi_hex=false end
            if rout then
                patches[1].formation=after.formation;patches[1].facing=after.facing;patches[1].remaining_mp=0
            end
            if after.hex~=losing.hex then moves[guid]={from=losing.hex,to=after.hex} end
        end
    end
    local surrenderGuids
    if surrender and defenderOrder then
        surrenderGuids={}
        for _,member in ipairs(defenderOrder) do surrenderGuids[member]=true end
    end
    local result={status="ok",applied=applied,path=pathPlan and pathPlan.verified or nil,code=code,special_building_no_flinch=noFlinch or nil,
        surrender_guid=surrender and guid or nil,surrender_guids=surrenderGuids,surrender_order=surrender and defenderOrder or nil,rout_guid=rout and guid or nil}
    if multi then result.participants={attacker=copy(multi.attacker),defender=copy(multi.defender)} end
    local receipt={kind=multi and "assault_multi_defender_result" or "assault_result",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),
        position_moves=moves}
    local action=panel.session.newAction({id=id,step="assault_result",side=losing.side,
        options={{id="apply",label=surrender and "落实投降，等待实体移除" or noFlinch and "特殊建筑内陷入混乱，不畏缩" or guid and (rout and "落实溃退至 " or "落实畏缩至 ")..pathPlan.to or (round==1 and "确认空白进入预备队阶段" or "确认第二轮空白，进入清理")}},
        rule_commit=receipt,effects={units=patches,log="突击 "..spec.id.." 结果 "..code}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 16.9 ordinary post-melee advance from the stored defender retreat path.
-- 16.9 / 16.9.3.2: fire (not a melee result) vacated the target.
-- Preserve the attacker's state; confirm each physical entry separately.
-- Unsupported opportunity/terrain/stack paths fail closed, never issue DS.
-- Actual DD disorder has all six front sides (12.11.1/10.1).
-- Scope is the already verified ordinary defender-loss subset only.
local function vacancyGoodEnemyZones(api,panel,guid,u,map)
    local dirs={"E","SE","SW","W","NW","NE"}
    local fronts={}
    if u.formation=="column" then
        local center=type(u.facing)=="string" and u.facing or type(u.facing)=="table" and (u.facing.edge or u.facing.front_edge)
        for i,dir in ipairs(dirs) do if dir==center then
            fronts={[dirs[(i+4)%6+1]]=true,[dir]=true,[dirs[i%6+1]]=true}
        end end
        if next(fronts)==nil then return nil,"partial vacancy missing column facing" end
        if type(u.facing)=="table" and u.facing.front then for _,dir in ipairs(dirs) do
            if (api.move.edgeRelation(u.facing,dir)=="front")~=(fronts[dir]==true) then return nil,"partial vacancy conflicting column facing" end
        end end
    elseif u.formation=="line" then
        local front=type(u.facing)=="table" and (u.facing.edges or u.facing.front)
        if not list(front) or #front~=2 then return nil,"partial vacancy missing line facing" end
        for i,dir in ipairs(dirs) do
            local second=dirs[i%6+1]
            if (front[1]==dir and front[2]==second) or (front[2]==dir and front[1]==second) then fronts={[dir]=true,[second]=true} end
        end
        if next(fronts)==nil then return nil,"partial vacancy invalid line facing" end
        for _,dir in ipairs(dirs) do
            if (api.move.edgeRelation(u.facing,dir)=="front")~=(fronts[dir]==true) then return nil,"partial vacancy conflicting line facing" end
        end
    end
    local zones={}
    for dir in pairs(fronts) do
        local hex=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
        if hex then
            local terrain=map and map.terrain(hex)
            local edge=terrain and api.move.edgeInfo(map,u.hex,hex)
            if type(terrain)~="table" or not ordinaryAssaultTerrain(terrain) or not edge or edge.slope~=0
                or edge.river~=0 or edge.stream~=0 then return nil,"partial vacancy live influence edge unverified" end
            zones[#zones+1]={unit={id=guid},side=u.side,arm=u.arm or u.kind,hex=hex}
        end
    end
    return zones
end
local function vacancyOrdinaryInfluenceZones(api,panel,guid,u,map)
    local state=vacancyEnemyInfluenceState(u)
    if not state then return nil,"partial vacancy enemy influence unverified" end
    if state=="pgd" then return {} end
    if state=="good" then return vacancyGoodEnemyZones(api,panel,guid,u,map) end
    local zones={}
    for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
        local h=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
        if h then
            local terrain=type(map)=="table" and map.terrain(h)
            local edge=type(map)=="table" and api.move.edgeInfo(map,u.hex,h)
            if type(terrain)~="table" or not ordinaryAssaultTerrain(terrain) then
                return nil,"partial vacancy DD influence edge unverified"
            end
            if not edge or edge.slope~=0 or edge.river~=0 or edge.stream~=0 then
                return nil,"partial vacancy DD influence edge unverified"
            end
            zones[#zones+1]={unit={id=guid},side=u.side,arm=u.arm or u.kind,hex=h}
        end
    end
    return zones
end
local function vacancyBoardEnemyZones(api,panel,expected,side,map)
    local zones={}
    for guid,u in pairs(expected) do
        local arm=u.arm or u.kind
        if u.side~=side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and u.strength>0 then
            local z,why=vacancyOrdinaryInfluenceZones(api,panel,guid,u,map)
            if not z then return nil,why end
            for _,zone in ipairs(z) do zones[#zones+1]=zone end
        end
    end
    table.sort(zones,function(a,b) if a.unit.id==b.unit.id then return a.hex<b.hex end return a.unit.id<b.unit.id end)
    return zones
end
local function vacancyDefenderAdvanceZones(api,panel,id,expected,side,map)
    local defeat=panel.ruleReceipts[key(id,"group-results-defender")]
    if not defeat or defeat.kind~="assault_group_results" then return nil,"partial vacancy defender result missing" end
    local zones={}
    for guid,u in pairs(expected) do
        local arm=u.arm or u.kind
        if u.side~=side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and u.strength>0 then
            local state=vacancyEnemyInfluenceState(u)
            if not state then return nil,"partial vacancy enemy aftermath unverified" end
            if defeat.result.paths and defeat.result.paths[guid] then
                if defeat.result.routed_guids and defeat.result.routed_guids[guid] then
                    if state~="pgd" then return nil,"partial vacancy routed enemy changed" end
                else
                    if state~="disorder" then return nil,"partial vacancy disordered enemy changed" end
                    local z,why=vacancyOrdinaryInfluenceZones(api,panel,guid,u,map)
                    if not z then return nil,why end
                    for _,zone in ipairs(z) do zones[#zones+1]=zone end
                end
            else
                local z,why=vacancyOrdinaryInfluenceZones(api,panel,guid,u,map)
                if not z then return nil,why end
                for _,zone in ipairs(z) do zones[#zones+1]=zone end
            end
        end
    end
    table.sort(zones,function(a,b) if a.unit.id==b.unit.id then return a.hex<b.hex end return a.unit.id<b.unit.id end)
    return zones
end
completedAdvanceInterruption=function(api,panel,proposalId,guid)
    local proof=api.reactionFlow.completedOpportunityAS(panel,proposalId,guid)
    if not proof.ok then proof=api.reactionFlow.completedOpportunityDS(panel,proposalId,guid) end
    if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityAR(panel,proposalId,guid) end
    if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityAD(panel,proposalId,guid) end
    if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityBounce(panel,proposalId,guid) end
    if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityDefenderPGD(panel,proposalId,guid) end
    return proof
end
findCompletedAdvanceInterruption=function(api,panel,rootId,request,guid)
    local keys={}
    if token(rootId) then
        keys[#keys+1]=rootId
        for keyName,rec in pairs(panel.ruleReceipts or {}) do
            if type(keyName)=="string" and keyName:sub(1,#rootId+8)==rootId.."-window-"
                and keyName:match("%-proposal$") then keys[#keys+1]=keyName end
        end
    else
        for keyName,rec in pairs(panel.ruleReceipts or {}) do
            if type(keyName)=="string" and type(rec)=="table" and rec.kind=="assault_advance_proposal"
                and rec.used~=true and rec.guid==guid and rec.request and equal(rec.request,request) then
                keys[#keys+1]=keyName
            end
        end
    end
    table.sort(keys)
    for _,keyName in ipairs(keys) do
        local rec=panel.ruleReceipts[keyName]
        if type(rec)=="table" and rec.kind=="assault_advance_proposal" and rec.used~=true and rec.guid==guid
            and rec.request and equal(rec.request,request) then
            local proof=completedAdvanceInterruption(api,panel,keyName,guid)
            if proof.ok then return proof,keyName,rec end
        end
    end
end
-- 19.18.2: a light cavalry line whose front projects straight through an
-- empty Clear middle hex to the mover's hex has a depth-2 opportunity zone.
-- The zone is real board evidence; callers may hand it to the core check as
-- a synthetic entry hexed on the mover's hex so the core invokes the resolver.
local function advanceTwoHexContacts(api,panel,expected,from,moverSide,map)
    local dirs={"E","SE","SW","W","NW","NE"}
    local contacts={}
    for guid,u in pairs(expected) do
        if u.side~=moverSide and (u.arm or u.kind)=="cavalry" and u.state=="good"
            and u.formation=="line" and u.readiness=="ready" and type(u.strength)=="number" and u.strength>4
            and u.charge_active==false and u.charge_contact==false and u.charge_flipped==false
            and type(u.facing)=="table" then
            local front=u.facing.edges or u.facing.front
            if list(front) and #front==2 then
                local valid=false
                for i,dir in ipairs(dirs) do
                    local n=dirs[i%6+1]
                    if (front[1]==dir and front[2]==n) or (front[2]==dir and front[1]==n) then valid=true end
                end
                if valid then
                    for _,dir in ipairs(front) do
                        local mid=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
                        if mid and panel.adapter.coords.neighbor(mid,dir,panel.adapter.grid)==from then
                            if not bound(panel,guid,u) then return nil,"two-hex cavalry source unbound" end
                            for other,occupant in pairs(expected) do
                                if other~=guid and occupant.hex==mid then
                                    return nil,"two-hex cavalry opportunity contact path occupied"
                                end
                            end
                            local terrain=type(map)=="table" and map.terrain(mid)
                            local edge=type(map)=="table" and api.move.edgeInfo(map,u.hex,mid)
                            if type(terrain)~="table" or terrain.terrain~="Clear" or (terrain.sub and terrain.sub~="")
                                or not edge or edge.slope~=0 or edge.river~=0 or edge.stream~=0 then
                                return nil,"two-hex cavalry opportunity contact path unverified"
                            end
                            contacts[#contacts+1]={guid=guid,side=u.side,mid=mid,
                                zone={unit={id=guid},side=u.side,arm="cavalry",hex=from}}
                        end
                    end
                end
            end
        end
    end
    return contacts
end
local function appendExistingProposalZones(panel,baseKey,from,addZone)
    local function one(key)
        local rec=(panel.ruleReceipts or {})[key]
        if type(rec)=="table" and rec.kind=="assault_advance_proposal" and type(rec.result)=="table"
            and type(rec.result.opportunity)=="table" then
            for _,src in ipairs(rec.result.opportunity.reaction_sources or {}) do
                addZone({unit=type(src.unit)=="table" and copy(src.unit) or {id=src.unit},
                    side=src.side,arm=src.arm or "cavalry",hex=from})
            end
        end
    end
    one(baseKey)
    for n=2,8 do one(baseKey.."-window-"..n.."-proposal") end
end
-- 10.1.3.2 / 19.18.1: one advance step may offer one fire window followed by
-- each eligible cavalry stack in a locked order. Each window is a real
-- proposal; once a window is cleared the next proposal consumes its receipts,
-- so save/load and undo stay bound to the actual board.
local function advanceOpportunityWindows(api,panel,op,opts)
    local windows,sources,seen,approaches={},{},{},{}
    local moverSide=opts.moverSide or opts.side
    if not token(moverSide) then return nil,"advance opportunity mover side missing" end
    local function addSource(src)
        local guid=type(src.unit)=="table" and (src.unit.guid or src.unit.id) or src.unit
        if not token(guid) or not token(src.side) or src.side==moverSide then return false end
        if not seen[guid] then
            sources[#sources+1]={guid=guid,side=src.side,source=copy(src)}
            seen[guid]=true
        end
        return true
    end
    if op.opportunity_fire then
        local shot=copy(op)
        shot.opportunity_reactions=false;shot.reaction_sources={}
        local side
        for _,src in ipairs(shot.fire_sources or {}) do
            if not token(src.side) or src.side==moverSide or (side and side~=src.side) then
                return nil,opts.multiSideReason or "advance multi-side opportunity requires resolver"
            end
            side=src.side
        end
        if not side or #(shot.fire_sources or {})==0 then return nil,"advance opportunity source missing" end
        windows[#windows+1]={op=shot,side=side,fire=true}
    end
    for _,src in ipairs(op.reaction_sources or {}) do
        if not addSource(src) then return nil,"advance reaction source invalid" end
    end
    if opts.allowTwoHex~=false then
        local contacts,why=advanceTwoHexContacts(api,panel,opts.expected,opts.from,moverSide,opts.map)
        if not contacts then return nil,why end
        for _,c in ipairs(contacts) do
            approaches[c.guid]=c.mid
            if not addSource(c.zone) then return nil,"two-hex cavalry source invalid" end
        end
    end
    local ranks={}
    if opts.reactionOrder~=nil then
        if not list(opts.reactionOrder) then return nil,"reviewed reaction order required" end
        for i,guid in ipairs(opts.reactionOrder) do
            if not token(guid) or ranks[guid] then return nil,"duplicate reaction order" end
            ranks[guid]=i
        end
        if #sources~=#opts.reactionOrder then return nil,"incomplete cavalry order" end
        for _,src in ipairs(sources) do if not ranks[src.guid] then return nil,"missing cavalry source" end end
    end
    table.sort(sources,function(a,b)
        if opts.reactionOrder then return ranks[a.guid]<ranks[b.guid] end
        return a.guid<b.guid
    end)
    for _,src in ipairs(sources) do
        if approaches[src.guid]==nil and token(opts.rootId) and type(panel.ruleReceipts)=="table" then
            for keyName,rec in pairs(panel.ruleReceipts) do
                if type(keyName)=="string" and (keyName==opts.rootId or keyName:sub(1,#opts.rootId+8)==opts.rootId.."-window-")
                    and type(rec)=="table" and rec.kind=="assault_advance_proposal" and type(rec.result)=="table"
                    and rec.result.mover_guid==opts.guid and rec.result.rider_guid==src.guid
                    and token(rec.result.rider_to) then
                    approaches[src.guid]=rec.result.rider_to;break
                end
            end
        end
        local reaction=copy(op)
        reaction.opportunity_fire=false;reaction.fire_sources={}
        reaction.opportunity_reactions=true;reaction.reaction_sources={copy(src.source)}
        windows[#windows+1]={op=reaction,side=src.side,rider=src.guid,to=approaches[src.guid]}
    end
    return windows
end
local function advanceOpportunityChain(api,panel,opts)
    local windows,why=advanceOpportunityWindows(api,panel,opts.op,opts)
    if not windows then return {status="missing",reason=why} end
    local kept=copy(opts.initialConsumed or {})
    local board=opts.expected
    local index=1
    local lastPid
    while index<=#windows do
        local w=windows[index]
        local pid=index==1 and opts.rootId or opts.rootId.."-window-"..index.."-proposal"
        if w.rider then w.op.reaction_proposals={pid.."-"..w.side} end
        local record=panel.ruleReceipts[pid]
        if record then
            local idx=record.result and (record.result.window_index or 1) or 1
            if record.used==true then
                if record.kind~="assault_advance_proposal" or record.guid~=opts.guid
                    or not equal(record.request,opts.request) or idx~=index then
                    return {status="missing",reason="advance opportunity proposal conflict"}
                end
                index=index+1
            else
                if record.kind~="assault_advance_proposal" or record.guid~=opts.guid or record.side~=opts.side
                    or type(record.result)~="table" or record.result.from~=opts.from or record.result.to~=opts.to
                    or not token(record.result.mover_guid) or record.result.mover_guid~=opts.guid
                    or idx~=index or (record.result.window_count or 1)~=#windows
                    or record.result.active_rider~=w.rider or record.result.rider_to~=w.to
                    or (w.to and record.result.rider_guid~=w.rider)
                    or not equal(record.request,opts.request)
                    or not equal(record.result.opportunity,w.op) then
                    return {status="missing",reason="advance opportunity proposal conflict"}
                end
                local step={actionId=pid,step=1,guid=opts.guid,from=opts.from,to=opts.to,side=opts.side}
                local res=api.reactionFlow.receipt(panel,step,{opportunity=record.result.opportunity,morale_checks={},
                    special={proposal_id=pid,record=record}})
                if not res.ok then
                    return {status="missing",reason=opts.pendingReason or "advance opportunity resolution pending",
                        detail=res,proposal_id=pid,record=record}
                end
                local ids=copy(res.ids or {})
                for _,rid in ipairs(ids) do kept[#kept+1]=rid end
                lastPid=pid
                if res.resolution and res.resolution.allow_move==false then
                    if res.resolution.cancelled=="opportunity_charge" then
                        return {status="interrupted",proposal_id=pid,record=record,res=res,consumed=kept,
                            rider=res.resolution.reaction_rider}
                    end
                    return {status="cancelled",cancelled=res.resolution.cancelled,proposal_id=pid,record=record,
                        res=res,consumed=kept}
                end
                local mover=panel:unitState(opts.guid)
                if not mover or mover.removed==true or type(mover.strength)~="number" or mover.strength<=0
                    or not ordinary(mover) then
                    return {status="missing",reason="advance opportunity changed mover"}
                end
                board=positionSnapshot(panel)
                if not board then return {status="missing",reason="advance opportunity board missing"} end
                index=index+1
            end
        else
            if index==1 and opts.propose~=true then
                return {status="missing",reason=opts.pendingReason or "advance opportunity resolution pending",
                    detail={ok=false,reason="opportunity proposal required"}}
            end
            local current=positionSnapshot(panel)
            if not current then return {status="missing",reason="complete board occupancy required"} end
            local pending={status="pending",from=opts.from,to=opts.to,opportunity=copy(w.op),reaction_side=w.side,
                mover_side=opts.side,mover_guid=opts.guid,formation=opts.formation,mover_state=opts.state,
                advance_kind=opts.advanceKind,zones=copy(opts.zones or {}),window_index=index,window_count=#windows,
                active_rider=w.rider,rider_guid=w.to and w.rider or nil,rider_to=w.to,fire_window=w.fire==true}
            local receipt={kind="assault_advance_proposal",guid=opts.guid,side=opts.side,request=opts.request,
                result=pending,expected=current,position_snapshot=copy(panel.adapter.positions)}
            if #kept>0 then receipt.consumed_receipts=copy(kept) end
            local action=panel.session.newAction({id=pid,step="assault_advance_proposal",side=opts.side,
                options={{id="apply",label=w.fire and "确认拟推进，等候机会射击" or "确认拟推进，等候骑兵反应"}},
                rule_commit=receipt,
                effects={log=(w.fire and "拟推进至 " or "拟推进至 ")..opts.to.."，等候机会反应"}})
            local shown=panel:present(action);if not shown.ok then return {status="error",detail=shown} end
            return {status="pending_created",action_id=pid,result=copy(pending),panel=shown}
        end
    end
    return {status="cleared",consumed=kept,proposal_id=lastPid}
end
local function presentFireVacancyAdvance(api,panel,player,spec,status)
    local d=panel.ruleReceipts[key(spec.id,"declare")]
    local prefix="fire-advance-"
    if status.multi_group then
        local g
        for _,candidate in ipairs(status.groups) do if candidate.id==spec.group_id then g=candidate end end
        if not g then return fail("fire vacancy group ID required") end
        local ex=panel.ruleReceipts[roundKey(spec.id,"fire-exchange",2)]
        d={result={attacker=g.attacker[1],defender=g.defender[1],target_hex=ex.postExpected[g.defender[1]].hex,
            special_building=g.special_building==true,building_terrain=g.building_terrain}}
        prefix=groupedFirePrefix(g.id)
        if #spec.zones~=0 then return fail("group fire vacancy derives influence from actual board") end
    elseif spec.group_id~=nil then return fail("unexpected fire vacancy group ID") end
    local a=panel:unitState(d.result.attacker)
    if not a or panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong fire vacancy player") end
    if type(spec.sequence)~="number" or spec.sequence%1~=0 or spec.sequence<0 then return fail("fire advance sequence required") end
    local id=key(spec.id,prefix..spec.sequence)
    local request={id=spec.id,sequence=spec.sequence,group_id=spec.group_id,to=spec.to,context_reviewed=true,evidence=spec.evidence,
        zones=copy(spec.zones),charge_zone_clear=true,momentum_die=spec.momentum_die,momentum_facing=copy(spec.momentum_facing)}
    local prior=existing(panel,id,request,a.side,player);if prior then return prior end
    if not status.ok or status.stage~="post_advance" or status.next_sequence~=spec.sequence or (status.multi_group and status.current_group~=spec.group_id) then return fail("fire advance step not pending",status) end
    local completedProof,completedProposalId,completedProposal=findCompletedAdvanceInterruption(api,panel,id.."-proposal",request,d.result.attacker)
    if completedProof then
        if spec.interruption~=true then
            return fail("cavalry contact interrupts advance; actual combat resolution pending",completedProof)
        end
        local post=positionSnapshot(panel);if not post then return fail("complete board occupancy required") end
        local progressNow=copy(status.progress or {entered=false,steps=0,visited={}})
        progressNow.complete=true;progressNow.cancelled="opportunity_charge"
        local ids,seen={},{}
        local function addId(rid)
            if token(rid) and not seen[rid] then ids[#ids+1]=rid;seen[rid]=true end
        end
        addId(completedProposalId)
        for _,rid in ipairs(completedProposal.consumed_receipts or {}) do addId(rid) end
        for _,rid in ipairs(completedProof.ids or {}) do addId(rid) end
        local result={status="cancelled",progress=progressNow,fire_vacancy=true,cancelled=true,
            rule="16.9/16.9.4",interruption=completedProof}
        local receipt={kind="assault_fire_vacancy_advance",request=request,result=result,expected=post,
            position_snapshot=copy(panel.adapter.positions),position_moves={}}
        if #ids>0 then receipt.consumed_receipts=ids;receipt.reaction_proposal_id=completedProposalId end
        local patchesNow={}
        local current=panel:unitState(d.result.attacker)
        if current and not current.removed and type(current.strength)=="number" and current.strength>0 then
            patchesNow[1]={guid=d.result.attacker,remaining_mp=0}
        end
        local action=panel.session.newAction({id=id,step="assault_fire_vacancy_advance",side=a.side,
            options={{id="apply",label="确认推进被机会冲锋中断"}},rule_commit=receipt,
            effects={units=patchesNow,log="火力腾空推进被机会冲锋中断 "..d.result.attacker}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(result),panel=shown}
    end
    local pendingProposal=panel.ruleReceipts[id.."-proposal"]
    local fatalReaction=pendingProposal and pendingProposal.kind=="assault_advance_proposal" and pendingProposal.used~=true
        and pendingProposal.guid==d.result.attacker and type(a.strength)=="number" and a.strength==0 and not a.removed
    if (not ordinary(a) and not fatalReaction) or not bound(panel,d.result.attacker,a) then return fail("fire vacancy special formation resolver required") end
    local expected=positionSnapshot(panel);if not expected then return fail("complete board occupancy required") end
    local zones=zonesFor(panel,a,spec.zones);if not zones then return fail("fire advance influence source invalid") end
    local progress=copy(status.progress or {entered=false,steps=0,visited={}})
    local map=spec.map or api.newTitleMap(spec.edge_review)
    if status.partial_fire_vacancy then
        local why
        if panel.ruleReceipts[key(spec.id,"group-results-defender")] then
            zones,why=vacancyDefenderAdvanceZones(api,panel,spec.id,expected,a.side,map)
        else
            zones,why=vacancyBoardEnemyZones(api,panel,expected,a.side,map)
        end
        if not zones then return fail(why) end
        if progress.automatic_zones and not equal(progress.automatic_zones,zones) then return fail("partial vacancy defender influence changed") end
        progress.automatic_zones=copy(zones)
    end
    local function influence(hex) for _,z in ipairs(zones) do if z.hex==hex then return true end end return false end
    local patches,moves={},{ }
    local consumed,reactionProposalId=nil,nil
    local label
    if progress.entered and influence(a.hex) then
        if spec.to~=nil or spec.momentum_die~=nil or spec.momentum_facing~=nil then return fail("fire advance reached enemy influence") end
        progress.complete=true;label="推进结束：敌军影响区"
    elseif progress.entered and progress.die==nil then
        local die=spec.momentum_die
        if type(die)~="number" or die%1~=0 or die<1 or die>6 or spec.to~=nil or spec.momentum_facing~=nil then return fail("lock one momentum die before movement") end
        local doc=api.table("anxxx.assault_advance")
        if type(doc)~="table" or doc.status~="proofread" then return fail("proofread momentum table missing") end
        local spaces
        for _,row in ipairs(doc.rows) do
            local x,y=tostring(row.dice):match("^(%d)%-(%d)$");if not x then x=tostring(row.dice):match("^(%d)$");y=x end
            if x and die>=tonumber(x) and die<=tonumber(y) then
                if spaces~=nil then return fail("momentum table overlap") end
                spaces=row.result=="无推进" and 0 or tonumber(tostring(row.result):match("^推进(%d+)格$"))
            end
        end
        if spaces==nil then return fail("momentum table cell missing") end
        progress.die=die;progress.spaces=spaces;progress.complete=spaces==0
        label="锁定火力全灭后的冲力骰"
    else
        if spec.momentum_die~=nil then return fail("no new momentum die during movement") end
        local initial=not progress.entered
        local to=spec.to
        if not token(to) or initial and to~=d.result.target_hex or progress.visited[to]
            or not panel.adapter.coords.adjacent(a.hex,to,panel.adapter.grid) then return fail("fire advance destination invalid") end
        if not initial and (not progress.die or progress.steps>=progress.spaces) then return fail("fire advance momentum budget exhausted") end
        for guid,st in pairs(expected) do if guid~=d.result.attacker and st.hex==to then return fail("occupied fire vacancy advance requires stack resolver",guid) end end
        local terrain=map and map.terrain(to)
        if d.result.special_building and initial and to==d.result.target_hex then
            if type(terrain)~="table" or terrain.terrain~=d.result.building_terrain or (terrain.sub~=nil and terrain.sub~="") then
                return fail("fire vacancy special building terrain mismatch")
            end
        elseif type(terrain)~="table" or not ordinaryAssaultTerrain(terrain) then
            return fail("fire vacancy advance currently requires verified ordinary assault terrain")
        end
        local ctx=api.title_movement.retreatContext(api,map,a,{cover_ok=d.result.special_building==true});if not ctx.ok then return ctx end
        local edge=api.move.edgeInfo(ctx.map,a.hex,to)
        if not edge then return fail("fire advance edge unverified") end
        local mover=copy(a)
        local facing
        if api.move.edgeRelation(a.facing,edge.side)~="front" then
            if initial then return fail("initial fire vacancy entry requires front") end
            local turn=spec.momentum_facing
            if type(turn)~="table" then return fail("choose legal momentum facing") end
            local dirs={"E","SE","SW","W","NW","NE"}
            if a.formation=="column" then
                for i,dir in ipairs(dirs) do if turn.edge==dir then
                    facing={edge=dir,front={dirs[(i+4)%6+1],dir,dirs[i%6+1]},flank={dirs[(i+3)%6+1],dirs[(i+1)%6+1]},rear={dirs[(i+2)%6+1]}}
                end end
            elseif a.formation=="line" and list(turn.edges) and #turn.edges==2 then
                for i,dir in ipairs(dirs) do local second=dirs[i%6+1]
                    if (turn.edges[1]==dir and turn.edges[2]==second) or (turn.edges[2]==dir and turn.edges[1]==second) then
                        facing={edges={dir,second},front={dir,second},flank={dirs[(i+4)%6+1],dirs[(i+1)%6+1]},rear={dirs[(i+2)%6+1],dirs[(i+3)%6+1]}}
                    end
                end
            end
            if not facing or api.formation.checkFacing({formation=a.formation,facing=facing}).status~="ok"
                or api.move.edgeRelation(facing,edge.side)~="front" then return fail("invalid fire vacancy momentum facing") end
            mover.facing=facing
        elseif spec.momentum_facing~=nil then return fail("unnecessary momentum facing change") end
        local cost=api.move.stepCost({map=ctx.map,chart=ctx.chart,unit=mover,from=a.hex,to=to,voluntary=false})
        if cost.status~="ok" then return fail("fire vacancy edge unavailable",cost) end
        -- 16.2.5.3: assault units and their targets may not opportunity fire.
        -- Their influence still stops momentum (16.9.3), but it is not a
        -- source for the opportunity-fire window.
        local fireZones={}
        for _,z in ipairs(zones) do
            local zg=type(z.unit)=="table" and (z.unit.guid or z.unit.id) or z.unit
            local zu=type(zg)=="string" and expected[zg] or nil
            if not (zu and (zu.in_assault==true or zu.assault_target==true)) then fireZones[#fireZones+1]=z end
        end
        local opZones,seenZone=copy(fireZones),{}
        local function addZone(z)
            local unit=type(z.unit)=="table" and z.unit or {id=z.unit}
            local guid=unit.id or unit.guid
            if not token(guid) or not token(z.side) or not token(z.hex) then return end
            local zkey=tostring(guid)..":"..tostring(z.side)..":"..tostring(z.hex)..":"..tostring(z.arm)
            if not seenZone[zkey] then opZones[#opZones+1]=z;seenZone[zkey]=true end
        end
        local contacts,whyC=advanceTwoHexContacts(api,panel,expected,a.hex,a.side,map)
        if not contacts then return fail(whyC) end
        for _,c in ipairs(contacts) do addZone(c.zone) end
        appendExistingProposalZones(panel,id.."-proposal",a.hex,addZone)
        local op=api.opportunity.check({action="leave",from=a.hex,to=to,zones=opZones,
            mover={id=d.result.attacker,side=a.side,kind="infantry",state=a.state,formation=a.formation}})
        if op.status~="ok" then return fail("fire vacancy opportunity unresolved",op) end
        do
            local ch=advanceOpportunityChain(api,panel,{
                rootId=id.."-proposal",request=request,guid=d.result.attacker,side=a.side,expected=expected,
                from=a.hex,to=to,formation=a.formation,state=a.state,advanceKind="fire_vacancy",
                zones=copy(zones),op=op,map=map,propose=spec.propose_opportunity==true,
                pendingReason="fire vacancy opportunity resolution pending",
                multiSideReason="fire vacancy multi-side opportunity requires resolver",
                reactionOrder=spec.reaction_order,
                expected=expected,
            })
            if ch.status=="error" then return ch.detail end
            if ch.status=="pending_created" then
                return {ok=true,action_id=ch.action_id,result=copy(ch.result),panel=ch.panel}
            end
            if ch.status=="missing" then return fail(ch.reason,ch.detail) end
            if ch.status=="cancelled" or ch.status=="interrupted" then
                local proposalId=ch.proposal_id or (id.."-proposal")
                local charge=ch.status=="interrupted" or ch.cancelled=="opportunity_charge"
                local proof,consumedNow
                if charge then
                    if spec.interruption~=true then
                        return fail("cavalry contact interrupts advance; actual combat resolution pending",ch.res)
                    end
                    proof=completedAdvanceInterruption(api,panel,proposalId,d.result.attacker)
                    if not proof.ok then
                        return fail("cavalry contact interrupts advance; actual combat resolution pending",proof)
                    end
                    consumedNow=copy(ch.consumed or {})
                    local seen={}
                    for _,rid in ipairs(consumedNow) do seen[rid]=true end
                    for _,rid in ipairs(proof.ids or {}) do
                        if not seen[rid] then consumedNow[#consumedNow+1]=rid;seen[rid]=true end
                    end
                else
                    consumedNow=copy(ch.consumed or {})
                end
                local post=positionSnapshot(panel);if not post then return fail("fire vacancy post-reaction board missing") end
                consumed=consumedNow;reactionProposalId=proposalId
                local canceled=copy(progress)
                canceled.complete=true
                canceled.cancelled=charge and "opportunity_charge" or (ch.cancelled or "target_eliminated")
                local result={status="cancelled",progress=canceled,fire_vacancy=true,cancelled=true,
                    rule="16.9/16.9.4"}
                if proof then result.interruption=proof end
                local receipt={kind="assault_fire_vacancy_advance",request=request,result=result,expected=post,
                    position_snapshot=copy(panel.adapter.positions),position_moves={}}
                if consumed and #consumed>0 then
                    receipt.consumed_receipts=copy(consumed);receipt.reaction_proposal_id=reactionProposalId
                end
                local patchesNow={}
                if charge then
                    local current=panel:unitState(d.result.attacker)
                    if current and not current.removed and type(current.strength)=="number" and current.strength>0 then
                        patchesNow[1]={guid=d.result.attacker,remaining_mp=0}
                    end
                end
                local label=charge and "确认推进被机会冲锋中断" or "确认推进因机会射击取消"
                local action=panel.session.newAction({id=id,step="assault_fire_vacancy_advance",side=a.side,
                    options={{id="apply",label=label}},rule_commit=receipt,
                    effects={units=patchesNow,log=(charge and "火力腾空推进被机会冲锋中断 " or "火力腾空推进因机会射击取消 ")..d.result.attacker}})
                local shown=panel:present(action);if not shown.ok then return shown end
                return {ok=true,action_id=id,result=copy(result),panel=shown}
            end
            if ch.status=="cleared" then
                consumed=copy(ch.consumed or {})
                reactionProposalId=ch.proposal_id
                if reactionProposalId then
                    local refreshed=panel:unitState(d.result.attacker)
                    if not refreshed or refreshed.removed==true or refreshed.hex~=a.hex or type(refreshed.strength)~="number"
                        or refreshed.strength<=0 or not ordinary(refreshed) then
                        return fail("fire vacancy opportunity changed mover; dedicated resolver pending")
                    end
                    local post=positionSnapshot(panel);if not post then return fail("fire vacancy post-reaction board missing") end
                    expected=post
                    a=refreshed
                end
            else
                return fail("fire vacancy opportunity resolution pending",ch)
            end
        end
        patches[1]={guid=d.result.attacker,hex=to};if facing then patches[1].facing=facing end
        moves[d.result.attacker]={from=a.hex,to=to}
        progress.visited[a.hex]=true;progress.visited[to]=true
        if initial then progress.entered=true else progress.steps=progress.steps+1 end
        if influence(to) or not initial and progress.steps>=progress.spaces or d.result.special_building or d.result.cavalry_target then progress.complete=true end
        if d.result.special_building then progress.no_momentum_reason="16.9.3.4" elseif d.result.cavalry_target then progress.no_momentum_reason="16.9.3.5" end
        label=initial and "实际进入火力腾空格（保持状态）" or "实际全灭后自由方向冲力"
    end
    local result={status="ok",progress=progress,fire_vacancy=true,rule="16.9/16.9.3.2"}
    local receipt={kind="assault_fire_vacancy_advance",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves}
    if consumed and #consumed>0 then receipt.consumed_receipts=copy(consumed);receipt.reaction_proposal_id=reactionProposalId end
    local action=panel.session.newAction({id=id,step="assault_fire_vacancy_advance",side=a.side,options={{id="apply",label=label}},
        rule_commit=receipt,effects={units=patches,log=label}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentAdvance(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.zones) or spec.charge_zone_clear~=true then return fail("reviewed post-assault advance context required") end
    local round=spec.round or 1
    if round~=1 and round~=2 then return fail("assault round must be 1 or 2") end
    local terminal=round==1 and terminalOrdinaryFire(api,panel,spec.id) or round==2 and groupedFireVacancy(api,panel,spec.id)
    if terminal then
        if not terminal.ok then return terminal end
        if terminal.fire_vacancy then return presentFireVacancyAdvance(api,panel,player,spec,terminal) end
    end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong or unmapped advance player") end
    local id=roundKey(spec.id,"advance",round)
    local request={id=spec.id,round=spec.round,context_reviewed=true,evidence=spec.evidence,zones=copy(spec.zones),
        charge_zone_clear=true,momentum_die=spec.momentum_die}
    local duplicate=existing(panel,id,request,a.side,player);if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.multi_unit or status.round~=round or status.stage~="post_advance" then return fail("post assault advance not pending",status) end
    local outcome=panel.ruleReceipts[roundKey(spec.id,"outcome",round)]
    local retreat=outcome and outcome.result.path
    local surrendered=outcome and outcome.result.code=="DS" and b.removed==true
    if not surrendered and (not outcome or (not outcome.result.code:match("^DD[1-9]%d*$") and outcome.result.code~="DR") or not retreat or #retreat.path<2
        or retreat.path[1]~=d.result.target_hex or retreat.final_hex~=b.hex) then return fail("ordinary defender flinch or confirmed surrender required") end
    local completedProof,completedProposalId,completedProposal=findCompletedAdvanceInterruption(api,panel,nil,request,d.result.attacker)
    if completedProof then
        if spec.interruption~=true then
            return fail("cavalry contact interrupts advance; actual combat resolution pending",completedProof)
        end
        local post=positionSnapshot(panel);if not post then return fail("complete board occupancy required") end
        local ids,seen={},{}
        local function addId(rid)
            if token(rid) and not seen[rid] then ids[#ids+1]=rid;seen[rid]=true end
        end
        addId(completedProposalId)
        for _,rid in ipairs(completedProposal.consumed_receipts or {}) do addId(rid) end
        for _,rid in ipairs(completedProof.ids or {}) do addId(rid) end
        local pathRows={}
        for keyName,rec in pairs(panel.ruleReceipts) do
            if type(keyName)=="string" and keyName:sub(1,#id+6)==id.."-path-" and rec
                and rec.kind=="assault_advance_path" and rec.request and rec.request.id==spec.id
                and (rec.request.round or 1)==round then pathRows[#pathRows+1]={key=keyName,step=rec.result and rec.result.step_target or 1} end
        end
        table.sort(pathRows,function(x,y) return x.step<y.step end)
        for _,row in ipairs(pathRows) do addId(row.key) end
        local result={status="ok",from=a.hex,to=a.hex,interrupted=completedProof,proposal_id=completedProposalId,
            applied={status="ok",interrupted=true},special_building=d.result.special_building==true}
        local receipt={kind="assault_advance",request=request,result=result,expected=post,
            position_snapshot=copy(panel.adapter.positions),position_moves={}}
        if #ids>0 then receipt.consumed_receipts=ids;receipt.reaction_proposal_id=completedProposalId end
        local patches={}
        local st=panel:unitState(d.result.attacker)
        if st and not st.removed and type(st.strength)=="number" and st.strength>0 then
            patches[1]={guid=d.result.attacker,remaining_mp=0}
            if st.state~="disorder" and st.state~="pgd" then patches[1].state="disorder" end
        end
        local action=panel.session.newAction({id=id,step="assault_advance",side=a.side,
            options={{id="apply",label="确认机会冲锋中断突击推进"}},rule_commit=receipt,
            effects={units=patches,log="突击推进被机会冲锋中断 "..spec.id}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(result),panel=shown}
    end
    local expected=positionSnapshot(panel);if not expected then return fail("complete board occupancy required") end
    local zones=zonesFor(panel,a,spec.zones);if not zones then return fail("advance influence source invalid") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local ctx=api.title_movement.retreatContext(api,map,a,{cover_ok=d.result.special_building==true});if not ctx.ok then return ctx end
    local function influence(h)
        for _,zone in ipairs(zones) do if zone.hex==h then return true end end
        return false
    end
    local function segment(from,to)
        local occupants={}
        for guid,st in pairs(expected) do if guid~=d.result.attacker and st.hex==to then occupants[#occupants+1]=st end end
        if #occupants>0 then
            for _,other in ipairs(occupants) do
                if a.formation~=nil and other.formation~=nil and a.formation~=other.formation then
                    return nil,"advance destination stack formation mismatch pending"
                end
                if a.facing~=nil and other.facing~=nil and not equal(a.facing,other.facing) then
                    return nil,"advance destination stack facing mismatch pending"
                end
            end
            local title=api.title_movement.context(api,{from=from,to=to},a,{map=map,existing_units=occupants,
                zones={},enemy_combat_hexes={}})
            if type(title)~="table" or title.ok==false or not title.stacking then
                return nil,"advance destination stack context pending"
            end
            local terrain=map.terrain(to)
            local terrainName=type(terrain)=="table" and terrain.terrain or terrain
            local units={copy(a)}
            for _,other in ipairs(occupants) do local rec=copy(other);rec.id=rec.id or rec.guid;units[#units+1]=rec end
            local checkedStack=api.stacking.checkStack({units=units,terrain=terrainName,chart=title.stacking.chart,
                voluntary=false,hex=to})
            if checkedStack.status~="ok" then
                return nil,checkedStack.reason=="over_limit" and "advance destination stack capacity exceeded pending"
                    or "advance destination stack incompatible pending"
            end
        end
        local checked=api.move.stepCost({map=ctx.map,chart=ctx.chart,unit=a,from=from,to=to,voluntary=false})
        if checked.status~="ok" then return nil,checked.reason end
        local info=api.move.edgeInfo(ctx.map,from,to)
        if not info or api.move.edgeRelation(a.facing,info.side)~="front" then return nil,"advance requiring facing change needs resolver" end
        local expected=positionSnapshot(panel)
        if not expected then return nil,"advance board occupancy incomplete" end
        local opZones,seenZone=copy(zones),{}
        local function addZone(z)
            local unit=type(z.unit)=="table" and z.unit or {id=z.unit}
            local guid=unit.id or unit.guid
            if not token(guid) or not token(z.side) or not token(z.hex) then return end
            local key=tostring(guid)..":"..tostring(z.side)..":"..tostring(z.hex)..":"..tostring(z.arm)
            if not seenZone[key] then opZones[#opZones+1]=z;seenZone[key]=true end
        end
        local contacts,whyC=advanceTwoHexContacts(api,panel,expected,from,a.side,ctx.map)
        if not contacts then return nil,whyC end
        for _,c in ipairs(contacts) do addZone(c.zone) end
        local baseKey=(from==a.hex and to==d.result.target_hex) and (id.."-proposal") or (id.."-proposal-"..from.."-"..to)
        appendExistingProposalZones(panel,baseKey,from,addZone)
        return {from=from,to=to,formation=a.formation,mover={id=d.result.attacker,side=a.side,kind="infantry",state="disorder",formation=a.formation},zones=opZones}
    end
    -- 16.9.4 staged momentum: a verified opportunity window at a later
    -- momentum hex requires the already-traversed path to be physically
    -- present on the board before the reaction proposal can freeze it.
    local pathReceiptIds,pathReceipt=nil,nil
    for keyName,rec in pairs(panel.ruleReceipts) do
        if type(keyName)=="string" and keyName:sub(1,#id+6)==id.."-path-" and rec
            and rec.kind=="assault_advance_path" and rec.request and rec.request.id==spec.id
            and (rec.request.round or 1)==round and type(rec.result)=="table" then
            if not pathReceipt or (rec.result.step_target or 1)>(pathReceipt.result.step_target or 1) then
                pathReceipt=rec
            end
        end
    end
    local staged=pathReceipt and pathReceipt.result or nil
    if staged then
        if staged.to~=a.hex or type(staged.step_target)~="number" then return fail("staged advance path board changed") end
    end
    local initial
    if not staged then
        local why0
        initial,why0=segment(a.hex,d.result.target_hex)
        if not initial then return fail(why0) end
    end
    local tableDoc=api.table("anxxx.assault_advance")
    if type(tableDoc)~="table" or tableDoc.status~="proofread" or type(tableDoc.rows)~="table" then return fail("proofread momentum table missing") end
    local chart={}
    for _,row in ipairs(tableDoc.rows) do
        local x,y=tostring(row.dice):match("^(%d)%-(%d)$")
        if not x then x=tostring(row.dice):match("^(%d)$");y=x end
        local n=row.result=="无推进" and 0 or tonumber(tostring(row.result):match("^推进(%d+)格$"))
        if not x or n==nil then return fail("momentum table cell invalid") end
        for die=tonumber(x),tonumber(y) do if chart[die]~=nil then return fail("momentum table overlap") end;chart[die]=n end
    end
    for die=1,6 do if chart[die]==nil then return fail("momentum table incomplete") end end
    local needMomentum=true
    if not staged then
        needMomentum=not d.result.special_building and not d.result.cavalry_target and not influence(initial.to)
    end
    if needMomentum and chart[spec.momentum_die]==nil then return fail("momentum die required") end
    if not needMomentum and spec.momentum_die~=nil then return fail("momentum not allowed here (enemy influence zone, special building or cavalry target)") end
    local currentHex=a.hex
    local defender=not surrendered and combatUnit(d.result.defender,b,"defender",d.result.cavalry_target and "cavalry" or "infantry") or nil
    if not surrendered and not defender then return fail("defender combat state missing") end
    -- The core postAdvance mutates the live defender table as it commits each
    -- momentum step. Keep the pre-call baseline so a segmented path stages
    -- only the steps of THIS call that are still uncommitted (never replay
    -- losses already applied by the core, which double-charges the defender).
    local defenderBase=defender and copy(defender) or nil
    local originalDefenderStrength=staged and staged.original_defender_strength or (defender and defender.strength)
    local retreatStack=defender and {defender} or {}
    local function unsupported()return {status="missing",reason="special advance or opportunity resolver required"}end
    local pendingProposal,canceledProposal,pathPending,interruptionProof=nil,nil,nil,nil
    local consumedReceipts,pathIds={},{}
    if pathReceipt then pathIds[#pathIds+1]=id.."-path-"..tostring(pathReceipt.result.step_target) end
    local plannedMomentum={}
    local function proposalKey(segment)
        if segment.from==a.hex and segment.to==d.result.target_hex then return id.."-proposal" end
        return id.."-proposal-"..tostring(segment.from).."-"..tostring(segment.to)
    end
    local function stageBefore(segment)
        if segment.momentum_index==nil or segment.momentum_index<=0 then
            return {status="missing",reason="advance stage before initial opportunity unavailable"}
        end
        local steps={}
        if not staged and initial then steps[#steps+1]=initial end
        for _,st in ipairs(plannedMomentum) do steps[#steps+1]=st end
        local stageDefender=copy(defenderBase)
        local cur=a.hex
        local reached=false
        for _,st in ipairs(steps) do
            if st.step_index==segment.step_index then reached=true;break end
            if st.from~=cur then return {status="missing",reason="advance path continuity changed"} end
            if st.momentum_index and st.momentum_index>0 then
                local loss=api.casualty.allocate({event=id.."-path-"..tostring(st.step_index),cause="involuntary_move",
                    losses=1,stack={stageDefender}})
                if loss.status~="ok" then return {status="missing",reason="advance path loss unresolved",detail=loss} end
                for _,item in ipairs(loss.losses or {}) do
                    if item.id==stageDefender.id then stageDefender.strength=item.strength_after end
                end
                local derived=api.casualty.derive(stageDefender)
                if derived.status~="ok" then return {status="missing",reason="advance path defender derive failed",detail=derived} end
                for _,field in ipairs({"fire","melee","skirmish","lance"}) do
                    if derived[field]~=nil then stageDefender[field]=derived[field] end
                end
                if type(stageDefender.strength)~="number" or stageDefender.strength<=0 then
                    return {status="missing",reason="momentum elimination requires removal before opportunity"}
                end
            end
            cur=st.to
        end
        if not reached or cur~=segment.from then return {status="missing",reason="advance path target changed"} end
        local board=positionSnapshot(panel);if not board then return {status="missing",reason="complete board occupancy required"} end
        local pathId=id.."-path-"..tostring(segment.step_index)
        local pathResult={status="path",from=a.hex,to=segment.from,step_target=segment.step_index,
            momentum_done=(segment.momentum_index or 0)-1,momentum_die=spec.momentum_die,
            original_defender_strength=originalDefenderStrength,defender_strength=stageDefender.strength}
        local patches={{guid=d.result.attacker,hex=segment.from,state="disorder"}}
        if defender then patches[#patches+1]={guid=defender.id,strength=stageDefender.strength} end
        local receipt={kind="assault_advance_path",request=request,result=pathResult,expected=board,
            position_snapshot=copy(panel.adapter.positions),position_moves={[d.result.attacker]={from=a.hex,to=segment.from}}}
        local consumed={}
        for _,pid in ipairs(pathIds) do consumed[#consumed+1]=pid end
        if #consumed>0 then receipt.consumed_receipts=copy(consumed) end
        pathIds[#pathIds+1]=pathId
        local action=panel.session.newAction({id=pathId,step="assault_advance_path",side=a.side,
            options={{id="apply",label="确认推进至 "..segment.from.."，抵达下一机会反应格"}},
            rule_commit=receipt,effects={units=patches,log="突击推进路径 "..a.hex.." -> "..segment.from}})
        local shown=panel:present(action);if not shown.ok then return {status="missing",reason=shown.reason,detail=shown} end
        pathPending={action_id=pathId,result=copy(pathResult),panel=shown}
        return {status="missing",reason="advance path staged before opportunity"}
    end
    local function resolveOpportunity(_,checked,segment,kind)
        if segment.from~=a.hex then return stageBefore(segment) end
        local proposalId=proposalKey(segment)
        local initialConsumed=copy(consumedReceipts)
        for _,pid in ipairs(pathIds) do initialConsumed[#initialConsumed+1]=pid end
        local ch=advanceOpportunityChain(api,panel,{rootId=proposalId,request=request,guid=d.result.attacker,
            side=a.side,from=segment.from,to=segment.to,formation=segment.formation,state=segment.mover and segment.mover.state or "disorder",
            advanceKind=kind,zones=copy(segment.zones or {}),op=checked,map=map,expected=positionSnapshot(panel),
            propose=spec.propose_opportunity==true,pendingReason="assault advance opportunity resolution pending",
            multiSideReason="multi-side advance opportunity requires resolver",reactionOrder=spec.reaction_order,
            initialConsumed=initialConsumed})
        if ch.status=="error" then return {status="missing",reason="advance opportunity proposal failed",detail=ch.detail} end
        if ch.status=="pending_created" then
            pendingProposal={action_id=ch.action_id,result=ch.result,panel=ch.panel}
            return {status="missing",reason="assault advance opportunity proposal created"}
        end
        if ch.status=="missing" then
            return {status="missing",reason=ch.reason,detail=ch.detail}
        end
        if ch.status=="cleared" then
            for _,rid in ipairs(ch.consumed or {}) do consumedReceipts[#consumedReceipts+1]=rid end
            return {status="ok",proposal_id=ch.proposal_id,evidence="staged opportunity cleared"}
        end
        if ch.status=="cancelled" and ch.cancelled~="opportunity_charge" then
            canceledProposal={proposal_id=ch.proposal_id,res=ch.res,consumed=copy(ch.consumed or {})}
            return {status="ok",interrupted=true,cancelled=true}
        end
        if ch.status=="interrupted" or (ch.status=="cancelled" and ch.cancelled=="opportunity_charge") then
            if spec.interruption~=true then
                return {status="missing",reason="cavalry contact interrupts advance; actual combat resolution pending",detail=ch.res}
            end
            local proof=completedAdvanceInterruption(api,panel,ch.proposal_id,d.result.attacker)
            if not proof.ok then
                return {status="missing",reason="cavalry contact interrupts advance; actual combat resolution pending",detail=proof}
            end
            local ids=copy(ch.consumed or {})
            local seen={}
            for _,rid in ipairs(ids) do seen[rid]=true end
            for _,rid in ipairs(proof.ids or {}) do if not seen[rid] then ids[#ids+1]=rid;seen[rid]=true end end
            interruptionProof={proof=proof,ids=ids,proposal_id=ch.proposal_id}
            return {status="interrupted",reason="movement_interrupted_by_opportunity_reaction"}
        end
        return {status="missing",reason="assault advance opportunity resolution pending",detail=ch}
    end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,
        plan_retreat=unsupported,apply_retreat=unsupported,remove_stack=unsupported,destroy_artillery=unsupported,
        plan_advance=function()
            if staged then return {status="ok",segments={},momentum_events=needMomentum and {{die=spec.momentum_die}} or {}} end
            initial.step_index=1;initial.momentum_index=0
            return {status="ok",segments={initial},momentum_events=needMomentum and {{die=spec.momentum_die}} or {}}
        end,
        apply_move=function(_,move)
            if move.from~=currentHex then return {status="invalid",reason="advance continuity mismatch"} end
            currentHex=move.to;return {status="ok",from=move.from,to=move.to}
        end,
        momentum_table=chart,plan_momentum=function(_,_,spaces)
            local segments={}
            local from=staged and staged.to or initial.to
            local startN=staged and (staged.momentum_done or 0) or 0
            if surrendered and spaces>0 then return {status="missing",reason="free direction momentum after surrender requires dedicated resolver"} end
            for n=startN+1,spaces do
                if influence(from) then break end
                local to=retreat.path[n+1]
                if not to or to==b.hex or n>=originalDefenderStrength then return {status="missing",reason="momentum contact or elimination requires dedicated resolver"} end
                local step,reason=segment(from,to)
                if not step then return {status="missing",reason=reason} end
                step.retreat_stack=retreatStack;step.momentum_index=n;step.step_index=1+n
                segments[#segments+1]=step;from=to
            end
            plannedMomentum=segments
            return {status="ok",segments=segments}
        end,resolve_opportunity=resolveOpportunity})
    local applied=resolver.postAdvance({id=spec.id,round=spec.round,state={}},{{code=outcome.result.code}})
    if pathPending then
        return {ok=true,action_id=pathPending.action_id,result=copy(pathPending.result),panel=pathPending.panel}
    end
    if pendingProposal then
        return {ok=true,action_id=pendingProposal.action_id,result=copy(pendingProposal.result),panel=pendingProposal.panel}
    end
    if canceledProposal then
        if api.reactionFlow.consume then api.reactionFlow.consume(panel,canceledProposal.consumed or canceledProposal.res.ids or {}) end
        return fail("assault_advance_cancelled_target_eliminated",canceledProposal.res)
    end
    if interruptionProof then
        local proof=interruptionProof.proof
        local post=positionSnapshot(panel);if not post then return fail("complete board occupancy required") end
        local ids=copy(interruptionProof.ids or {})
        local seen={}
        for _,rid in ipairs(ids) do seen[rid]=true end
        for _,rid in ipairs(pathIds) do if not seen[rid] then ids[#ids+1]=rid;seen[rid]=true end end
        local result={status="ok",from=a.hex,to=a.hex,interrupted=proof,proposal_id=interruptionProof.proposal_id,
            applied={status="ok",interrupted=true},special_building=d.result.special_building==true}
        local receipt={kind="assault_advance",request=request,result=result,expected=post,
            position_snapshot=copy(panel.adapter.positions),position_moves={}}
        if #ids>0 then receipt.consumed_receipts=ids;receipt.reaction_proposal_id=interruptionProof.proposal_id end
        local patches={}
        local st=panel:unitState(d.result.attacker)
        if st and not st.removed and type(st.strength)=="number" and st.strength>0 then
            patches[1]={guid=d.result.attacker,remaining_mp=0}
            if st.state~="disorder" and st.state~="pgd" then patches[1].state="disorder" end
        end
        local action=panel.session.newAction({id=id,step="assault_advance",side=a.side,
            options={{id="apply",label="确认机会冲锋中断突击推进"}},rule_commit=receipt,
            effects={units=patches,log="突击推进被机会冲锋中断 "..spec.id}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(result),panel=shown}
    end
    if applied.status~="ok" then return fail("post assault advance unresolved",applied) end
    expected=positionSnapshot(panel);if not expected then return fail("complete board occupancy required") end
    local result={status="ok",applied=applied,from=a.hex,to=currentHex,defender_losses=defender and originalDefenderStrength-defender.strength or 0,
        momentum_die=spec.momentum_die,special_building=d.result.special_building==true}
    local receipt={kind="assault_advance",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),
        position_moves={[d.result.attacker]={from=a.hex,to=currentHex}}}
    local allConsumed=copy(consumedReceipts)
    for _,pid in ipairs(pathIds) do allConsumed[#allConsumed+1]=pid end
    if #allConsumed>0 then receipt.consumed_receipts=allConsumed end
    local patches={{guid=d.result.attacker,hex=currentHex,state="disorder"}}
    if d.result.special_building then
        -- 12.7 exception: newly disordered units do not convert to general on entry.
        -- 16.9 still marks them disorder before advancing, and 16.9.3.4 bars momentum.
        result.no_momentum_reason="16.9.3.4";result.formation_basis="12.7 disordered exception"
    elseif d.result.cavalry_target then
        -- 16.9.3.5: no assault momentum after assaulting cavalry.
        result.no_momentum_reason="16.9.3.5"
    end
    if defender then patches[#patches+1]={guid=d.result.defender,strength=defender.strength} end
    local action=panel.session.newAction({id=id,step="assault_advance",side=a.side,
        options={{id="apply",label="落实突击后推进至 "..currentHex}},rule_commit=receipt,
        effects={units=patches,log="突击后推进 "..spec.id.." 至 "..currentHex}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 16.2.7.2/16.1.1 round two, ordinary mutually frontal group.
-- Each stack checks independently, each source's actual fire value is
-- frozen, and combined offensive fire receives one die, not two.
-- 16.1.1 step 5d / 16.2.7: all committed participants are assigned
-- exactly once to legal groups. More than one attacking stack may attack
-- one defender, never a multi-vs-multi roll. This entry supports distinct
-- ordinary single-counter hexes; cohex, multihex, and special formations
-- remain explicit pending rather than silently losing counters.
function M.presentGroupPlan(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or not list(spec.groups) or #spec.groups<1 then return fail("reviewed separate melee group choices required") end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong group planning player") end
    local id=key(spec.id,"group-plan")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,groups=copy(spec.groups),require_physical_order=spec.require_physical_order}
    local duplicate=existing(panel,id,request,a.side,player);if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.stage~="round2_multi_unit_pending" then return fail("separate round-two groups not pending",status) end
    local participants={attacker={d.result.attacker},defender={d.result.defender}}
    if d.result.defender_stack then
        for _,guid in ipairs(d.result.defender_stack) do if guid~=d.result.defender then participants.defender[#participants.defender+1]=guid end end
    end
    for _,role in ipairs({"attacker","defender"}) do
        local receipt=panel.ruleReceipts[key(spec.id,"reserves-"..role)]
        if not receipt then return fail("both reserve choices must be complete") end
        for _,u in ipairs(receipt.result.committed or {}) do
            local dup=false;for _,known in ipairs(participants[role]) do if known==u.id then dup=true end end
            if not dup then participants[role][#participants[role]+1]=u.id end
        end
    end
    local board=positionSnapshot(panel);if not board then return fail("group board missing") end
    local wanted,occupied,stackOrders={},{},{}
    for _,role in ipairs({"attacker","defender"}) do
        for _,guid in ipairs(participants[role]) do
            local st=board[guid]
            local verifiedBuilding=role=="defender" and d.result.special_building==true and st.hex==d.result.target_hex
            if wanted[guid] or not ordinary(st,verifiedBuilding) or st.state~="good" or not assaultBound(panel,spec.id,guid,st) or (occupied[st.hex] and occupied[st.hex]~=role)
                or st.side~=(role=="attacker" and a.side or b.side)
                or st[role=="attacker" and "in_assault" or "assault_target"]~=true then return fail("invalid group participant",guid) end
            wanted[guid]=role;occupied[st.hex]=role
            stackOrders[st.hex]=assaultStackOrder(panel,spec.id,st.hex)
        end
    end
    local function relation(from,to)
        for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
            if panel.adapter.coords.neighbor(from.hex,dir,panel.adapter.grid)==to.hex then return api.move.edgeRelation(from.facing,dir) end
        end
    end
    local seen,ids,groups,directions,attackerDirections={},{},{},{},{}
    for hex,order in pairs(stackOrders) do
        if #order>1 then
            local top=board[order[1]]
            local specialGeneral=top.formation=="general" and top.hex==d.result.target_hex and d.result.special_building==true
            if top.formation~="column" and top.formation~="line" and not specialGeneral then return fail("joined formation unsupported") end
            for _,guid in ipairs(order) do
                local u=board[guid]
                if wanted[guid]~=occupied[hex] or u.formation~=top.formation or not equal(u.facing,top.facing) then return fail("joined stack incompatible",guid) end
            end
        end
    end
    local function verifyWholeStacks(members,role)
        local stacks,seenHex={},{}
        for _,guid in ipairs(members) do
            if wanted[guid]~=role or seen[guid] then return nil end
            seen[guid]=true
            local hex=board[guid].hex
            if not seenHex[hex] then stacks[#stacks+1]=stackOrders[hex];seenHex[hex]=true end
        end
        local flat={}
        for _,stack in ipairs(stacks) do for _,guid in ipairs(stack) do flat[#flat+1]=guid end end
        if not equal(flat,members) then return nil end
        return stacks
    end
    for _,g in ipairs(spec.groups) do
        if type(g)~="table" or not token(g.id) or ids[g.id] or not list(g.attacker) or #g.attacker<1
            or not list(g.defender) or #g.defender<1 then return fail("16.2.7 legal group required") end
        ids[g.id]=true
        local as,ds=verifyWholeStacks(g.attacker,"attacker"),verifyWholeStacks(g.defender,"defender")
        if not as or not ds or #ds~=1 then return fail("one defender stack, complete ordered stacks required",g.id) end
        local def=ds[1][1]
        local special=def==d.result.defender and d.result.special_building==true
        -- 16.2.7.2: a complete joined ordinary column/line plus
        -- independent frontal singles. Special-building joined attacks
        -- and multiple joined stacks still require separate verification.
        if #as>1 then
            local joined=0
            for _,stack in ipairs(as) do if #stack>1 then
                joined=joined+1
                if joined>1 or (board[stack[1]].formation~="column" and board[stack[1]].formation~="line") then
                    return fail("mixed advancing joined formation requires dedicated resolver")
                end
            end end
        end
        if special then
            for _,guid in ipairs(g.defender) do
                if board[guid].formation~="general" then return fail("verified special building general defender stack required",guid) end
            end
        end
        local dirSet,targetDirections={},{}
        for _,stack in ipairs(as) do
            local guid=stack[1]
            if relation(board[guid],board[def])~="front" then return fail("attacker not frontal or adjacent",guid) end
            local reverse=relation(board[def],board[guid])
            if reverse~="front" and reverse~="flank" and reverse~="rear" then return fail("defender contact direction missing",guid) end
            if not dirSet[reverse] then dirSet[reverse]=true;targetDirections[#targetDirections+1]=reverse end
            for _,member in ipairs(stack) do
                directions[member]="front"
                attackerDirections[member]=reverse
            end
        end
        -- 15.7.1: a line under any flank shot uses column fire defense
        -- even when the same combined attack also comes from front/rear.
        local defenseFacing=dirSet.flank and "flank" or dirSet.rear and "rear" or "front"
        for _,member in ipairs(ds[1]) do directions[member]=defenseFacing end
        local uniform=#targetDirections==1 and targetDirections[1] or nil
        groups[#groups+1]={id=g.id,attacker=copy(g.attacker),defender=copy(g.defender),
            target_direction=uniform or defenseFacing,target_directions=targetDirections,
            defense_facing=defenseFacing,front_contact=dirSet.front==true,attacker_stacks=as,defender_stacks=ds,
            special_building=special or nil,building_terrain=special and d.result.building_terrain or nil}
    end
    for guid in pairs(wanted) do if not seen[guid] then return fail("group plan omitted participant",guid) end end
    local physicalRequired=spec.require_physical_order==true or (panel.adapter.opts and panel.adapter.opts.validateObjects~=false)
    if physicalRequired then local ok,why=verifyPhysicalGroups(panel,stackOrders);if not ok then return fail(why) end end
    local result={status="ok",groups=groups,participants=participants,directions=directions,attacker_directions=attackerDirections,
        stack_orders=stackOrders,physical_order_required=physicalRequired==true,logical_only=not physicalRequired}
    local action=panel.session.newAction({id=id,step="assault_group_plan",side=a.side,
        options={{id="apply",label="确认全部参战堆叠的合法独立近战组"}},
        rule_commit={kind="assault_group_plan",request=request,result=result,expected=board,position_snapshot=copy(panel.adapter.positions)},
        effects={log="突击二轮分组 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local function multiContext(api,panel,player,spec,stage,role)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence) then
        return nil,nil,fail("reviewed multi-round context required")
    end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return nil,nil,err end
    local grouped=panel.ruleReceipts[key(spec.id,"group-plan")]
    local plan
    if grouped then
        plan=copy(grouped.result.participants);plan.groups=copy(grouped.result.groups);plan.directions=copy(grouped.result.directions);plan.attacker_directions=copy(grouped.result.attacker_directions);plan.stack_orders=copy(grouped.result.stack_orders);plan.states={};plan.special_buildings={}
        for _,g in ipairs(plan.groups) do if g.special_building then
            for _,guid in ipairs(g.defender) do plan.special_buildings[guid]=g.building_terrain end
        end end
        local fire,fireError=partialGroupedFire(panel,spec.id)
        if fireError then return nil,nil,fireError end
        if fire and #fire.pending>0 then return nil,nil,fail("physical fire casualty removal required") end
        for _,role0 in ipairs({"attacker","defender"}) do
            for _,guid in ipairs(plan[role0]) do
                if not (fire and fire.dead[guid]) then
                    local st=panel:unitState(guid)
                    if not ordinary(st,plan.special_buildings[guid]~=nil) or not assaultBound(panel,spec.id,guid,st) then return nil,nil,fail("group participant no longer ordinary",guid) end
                    plan.states[guid]=st
                end
            end
        end
    else plan=multiPlan(api,panel,spec.id,d,a,b) end
    if not plan then return nil,nil,fail("supported mutually frontal attacker group required") end
    local side=role=="defender" and b.side or a.side
    if panel:resolvePlayerSide(player,{})~=side then return nil,nil,fail("wrong multi-round player") end
    local status=M.status(api,panel,spec.id)
    if not status.ok or not status.multi_unit or status.round~=2 then
        return nil,nil,fail("multi-round group not pending",status)
    end
    return plan,status,nil,side
end
function M.presentMultiCheck(api,panel,player,spec)
    if not spec or (spec.step~="resistance" and spec.step~="approach") or type(spec.rolls)~="table" then return fail("multi-round check rolls required") end
    local role=spec.step=="resistance" and "defender" or "attacker"
    local plan,status,err,side=multiContext(api,panel,player,spec,spec.step,role);if not plan then return err end
    local id=roundKey(spec.id,spec.step,2)
    local request={id=spec.id,step=spec.step,round=2,context_reviewed=true,evidence=spec.evidence,rolls=copy(spec.rolls)}
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    if status.stage~=spec.step then return fail("multi-round stage not pending",status) end
    local byGuid,patches,results,passed,failed={},{},{},{},{}
    local checked={status="ok",results=results,passed=passed,failed=failed}
    local shift=0
    local suppress=false
    if role=="attacker" then
        local prior=panel.ruleReceipts[roundKey(spec.id,"resistance",2)]
        if not prior then return fail("multi-round resistance receipt missing") end
        suppress=#prior.result.checked.passed==0
        if plan.special_buildings and next(plan.special_buildings) then suppress=false end
    end
    local ids,stackFor={},{}
    for _,guid in ipairs(plan[role]) do
        local order=plan.stack_orders and plan.stack_orders[plan.states[guid].hex] or {guid}
        if order[1]==guid then ids[#ids+1]=guid;stackFor[guid]=order end
    end
    for guid in pairs(spec.rolls) do
        local found=false;for _,wanted in ipairs(ids) do if guid==wanted then found=true end end
        if not found then return fail("extra multi-round check roll",guid) end
    end
    for _,guid in ipairs(ids) do
        local unit=plan.states[guid];local roll=spec.rolls[guid]
        if unit.state~="good" or type(roll)~="table" or type(roll.general_morale_modifier)~="number" or roll.general_morale_modifier%1~=0 then
            return fail("ordinary checked unit roll required",guid)
        end
        local mods={round=2,elite=elite(unit),general_morale_modifier=roll.general_morale_modifier}
        local fn=role=="attacker" and api.assaultCombat.approachCheck or api.assaultCombat.resistanceCheck
        local autoResist=role=="defender" and plan.special_buildings and plan.special_buildings[guid]~=nil
        local localSuppress=suppress or autoResist
        local result=fn({event_id=id..":"..guid,dice=roll.dice,stack={{id=guid,morale=unit.morale,state=unit.state}},
            modifiers=mods,suppress_state_on_failure=localSuppress})
        if result.status~="ok" or not result.results or #result.results~=1 then return fail("multi-round check unresolved",result) end
        local one=result.results[1];local pass=one.outcome=="pass"
        results[#results+1]=one
        local dest=pass and passed or failed
        for _,member in ipairs(stackFor[guid]) do
            if plan.states[member].state~="good" then return fail("disordered stack check pending",member) end
            dest[#dest+1]=member
            byGuid[member]={checked=result,passed=pass,fire_multiplier=pass and 2 or 1,top=guid,automatic_resist=autoResist or nil}
            patches[#patches+1]={guid=member,state=localSuppress and plan.states[member].state or one.next_state or plan.states[member].state}
        end
        if role=="defender" and pass then
            local die=roll.resistance_die
            if type(die)~="number" or die%1~=0 or die<1 or die>6 then return fail("defensive shift d6 required") end
            shift=die==6 and 2 or die>=4 and 1 or 0
            byGuid[guid].defensive_shift=shift
        end
        -- Lower units automatically share their top counter’s assault check.
    end
    local result={status="ok",checked=checked,by_guid=byGuid,defensive_shift=shift,suppressed=suppress}
    local action=panel.session.newAction({id=id,step="assault_multi_check",side=side,
        options={{id="apply",label="落实本方各独立堆叠检定"}},
        rule_commit={kind="assault_multi_check",request=request,result=result,expected=plan.groups and positionSnapshot(panel) or plan.states},
        effects={units=patches,log="第二轮分堆检定 "..spec.id.." "..role}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentMultiFireRoll(api,panel,player,spec)
    if not spec or (spec.role~="attacker" and spec.role~="defender") then return fail("multi-round fire role required") end
    local plan,status,err,side=multiContext(api,panel,player,spec,"fire_exchange",spec.role);if not plan then return err end
    local id=roundKey(spec.id,"fire-roll-"..spec.role,2)
    local request={id=spec.id,round=2,role=spec.role,dice=spec.dice,target_guid=spec.target_guid,rolls=copy(spec.rolls),context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    if status.stage~="fire_exchange" then return fail("multi-round stage not pending",status) end
    for _,st in pairs(plan.states) do if st.state~="good" and not (plan.groups and st.state=="disorder") then return fail("multi-round special fire state pending") end end
    local result
    local function validDice(dice)return type(dice)=="number" and dice%1==0 and dice>=11 and dice<=66 and dice%10>=1 and dice%10<=6 end
    if plan.groups then
        if type(spec.rolls)~="table" or spec.dice~=nil or spec.target_guid~=nil then return fail("one fire decision per group required") end
        local got,rolls={},{}
        for _,g in ipairs(plan.groups) do
            local roll=spec.rolls[g.id]
            if type(roll)~="table" then return fail("missing group fire decision",g.id) end
            got[g.id]=true
            local canFire=spec.role=="attacker" or g.front_contact==true or g.target_direction=="front"
            if not canFire then
                if roll.fire~=false or roll.dice~=nil or roll.target_guid~=nil then return fail("defender with no front contact cannot fire",g.id) end
            else
                local targets=spec.role=="attacker" and g.defender or g.attacker
                local eligible=false;for _,guid in ipairs(targets) do if roll.target_guid==guid then eligible=true end end
                if not eligible or (plan.stack_orders and plan.stack_orders[plan.states[roll.target_guid].hex][1]~=roll.target_guid)
                    or not validDice(roll.dice) or roll.fire~=true then return fail("valid group fire target top and dice required",g.id) end
            end
            rolls[g.id]=copy(roll)
        end
        for id0 in pairs(spec.rolls) do if not got[id0] then return fail("unexpected group fire decision",id0) end end
        result={status="recorded",role=spec.role,rolls=rolls}
    else
        local eligible=false
        local targets=spec.role=="attacker" and plan.defender or plan.attacker
        for _,guid in ipairs(targets) do if guid==spec.target_guid then eligible=true end end
        if not eligible or not validDice(spec.dice) then return fail("valid multi-round fire target and ordered dice required") end
        result={status="recorded",role=spec.role,target_guid=spec.target_guid,dice=spec.dice}
    end
    local action=panel.session.newAction({id=id,step="assault_multi_fire_roll",side=side,
        options={{id="apply",label="锁定本方目标及火力骰点"}},
        rule_commit={kind="assault_multi_fire_roll",request=request,result=result,expected=plan.groups and positionSnapshot(panel) or plan.states},
        effects={log="二轮联合火力骰 "..spec.id.." "..spec.role}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentMultiExchange(api,panel,player,spec)
    local plan,status,err,side=multiContext(api,panel,player,spec,"fire_exchange","attacker");if not plan then return err end
    local id=roundKey(spec.id,"fire-exchange",2)
    local request={id=spec.id,round=2,context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    if status.stage~="fire_exchange" then return fail("multi-round stage not pending",status) end
    local rolls={}
    for _,role in ipairs({"attacker","defender"}) do
        local r=panel.ruleReceipts[roundKey(spec.id,"fire-roll-"..role,2)]
        if not r or not equal(r.expected,plan.groups and positionSnapshot(panel) or plan.states) then return fail("both unchanged multi-round fire rolls required") end
        rolls[role]=r.result
    end
    -- Title lookup resolves the base printed fire value, not a fire action.
    -- For a disordered grouped stack obtain its good-order table row only;
    -- the actual shooter below retains disorder so the core applies 1/2.
    local lookupUnits=copy(plan.states)
    if plan.groups then for guid,u in pairs(lookupUnits) do
        if u.state=="disorder" then u.state="good" end
        if plan.special_buildings[guid] then u.formation="column" end -- printed general infantry fire
    end end
    local tables=api.title_fire_tables.assaultLookups(api,lookupUnits);if not tables.ok then return tables end
    local map=spec.map or api.newTitleMap();if not map then return fail("multi-round map missing") end
    local values={id="proofread-multi-assault-values",rows={}}
    local shooters,targets,combat,attacks={},{},{},{}
    local eligibleByGuid={}
    local targetByHex,maxDensity={},0
    local defense=copy(tables.defense);local disorderAlias=false
    for _,terrain in pairs(plan.special_buildings or {}) do
        if not specialBuildingDefense(api,defense,terrain) then return fail("proofread special-building defense missing") end
    end
    for _,role in ipairs({"attacker","defender"}) do
        local check=panel.ruleReceipts[roundKey(spec.id,role=="attacker" and "approach" or "resistance",2)]
        if not check or not check.result.by_guid then return fail("multi-round check receipt missing") end
        for _,guid in ipairs(plan[role]) do
            local st=plan.states[guid]
            local terrain=map.terrain(st.hex)
            local ordinaryGroupTerrain=ordinaryAssaultTerrain(terrain)
            local building=plan.special_buildings and plan.special_buildings[guid]
            local verifiedBuilding=building and type(terrain)=="table" and terrain.terrain==building and st.formation=="general"
            if (st.state~="good" and not (plan.groups and st.state=="disorder")) or type(terrain)~="table" or (terrain.sub~=nil and terrain.sub~="")
                or (not ordinaryGroupTerrain and not verifiedBuilding) or (building and not verifiedBuilding) then
                return fail("multi-round special terrain or disorder requires resolver")
            end
            local cu=combatUnit(guid,st,role);if not cu then return fail("multi-round printed combat state missing",guid) end
            combat[guid]=cu
            local order=plan.stack_orders and plan.stack_orders[st.hex] or {guid}
            if not targetByHex[st.hex] then
                local defenseFormation=st.formation
                if st.state=="disorder" then
                    if not defense.rows or not defense.rows["infantry|general|disorder"] then return fail("proofread disordered infantry defense missing") end
                    defense.rows["infantry|general"]=copy(defense.rows["infantry|general|disorder"])
                    for _,buildingTerrain in pairs(plan.special_buildings or {}) do
                        if not specialBuildingDefense(api,defense,buildingTerrain) then return fail("proofread special-building defense missing") end
                    end
                    defenseFormation="general";disorderAlias=true
                end
                targetByHex[st.hex]={hex=st.hex,side=role,personnel={"infantry"},formation=defenseFormation,
                    terrain=terrain.terrain,facing=plan.directions and plan.directions[guid] or "front",strength=0,stack={}}
                targets[#targets+1]=targetByHex[st.hex]
            end
            targetByHex[st.hex].strength=targetByHex[st.hex].strength+st.strength
            maxDensity=math.max(maxDensity,targetByHex[st.hex].strength)
            local value=tables.values[guid]
            local row=copy(value.row)
            local shoot=copy(cu)
            local multiplier=check.result.by_guid[guid].fire_multiplier
            if row.mode=="multiplier" then row.multiplier=row.multiplier*multiplier
            elseif row.mode=="printed" then shoot.printed_fire=value.printed_fire*multiplier
            else return fail("multi-round fire value mode unresolved") end
            shoot.firing_points=value.firing_points
            local eligible=order[1]==guid
            if st.formation=="line" and #order>1 then
                -- 12.6.5: a line hex fires no more than four strength
                -- points; allocate top-to-bottom and never count them twice.
                local remaining=4
                for _,member in ipairs(order) do
                    if member==guid then break end
                    remaining=math.max(0,remaining-plan.states[member].strength)
                end
                shoot.firing_points=math.min(value.firing_points,remaining)
                eligible=shoot.firing_points>0
            end
            values.rows[guid]=row;if eligible then shooters[#shooters+1]=shoot;eligibleByGuid[guid]=true end
        end
        local function appendAttack(ids,target,dice,groupId)
            local actual,hexes={},{}
            local repeated,distinct=false,0
            for _,guid in ipairs(ids) do if eligibleByGuid[guid] then
                actual[#actual+1]=guid
                local hex=plan.states[guid].hex
                if hexes[hex] then repeated=true else distinct=distinct+1;hexes[hex]=true end
            end end
            if #actual==0 then return false end
            local sources
            if distinct>1 then
                sources={}
                for _,guid in ipairs(actual) do sources[#sources+1]={hex=plan.states[guid].hex,unit=guid} end
            end
            local first=actual[1]
            attacks[#attacks+1]={shooter_hex=plan.states[first].hex,shooter_side=role,shooter_unit=not sources and not repeated and first or nil,shooter_sources=sources,
                assault_line_sources=sources and repeated or nil,
                target_hex=plan.states[target].hex,target_side=role=="attacker" and "defender" or "attacker",dice=dice,
                target_kind="infantry",target_band="short",event_id=id.."|"..role.."|"..groupId,rule="16.1.1"}
            return true
        end
        if plan.groups then
            for _,g in ipairs(plan.groups) do
                local roll=rolls[role].rolls[g.id]
                if roll.fire and not appendAttack(g[role],roll.target_guid,roll.dice,g.id) then return fail("group fire source missing",g.id) end
            end
        elseif not appendAttack(plan[role],rolls[role].target_guid,rolls[role].dice,"single") then return fail("multi-round fire source missing") end
    end
    for _,target in ipairs(targets) do
        local order=plan.stack_orders and plan.stack_orders[target.hex]
        if order then for _,guid in ipairs(order) do target.stack[#target.stack+1]=combat[guid] end
        else for _,u in pairs(combat) do if u.hex==target.hex then target.stack[#target.stack+1]=u end end end
    end
    local density=api.title_fire_tables.density(api.table("anxxx.fire_roll_mods"),maxDensity)
    if not density.ok then return density end
    local exchange=api.assaultCombat.fireExchange({phase_id=id,shooters=shooters,targets=targets,attacks=attacks,
        inject={fire_value=values,fire_defense=defense,density=density,fire_table=tables.combat}})
    if exchange.status~="ok" or type(exchange.strength_ledger)~="table" or #(exchange.casualty_detail.unallocated or {})>0 then
        return fail("multi-round fire ledger unresolved",exchange)
    end
    local fired={}
    for _,attack in ipairs(exchange.results or {}) do for _,shooter in ipairs(attack.resolution.shooters or {}) do fired[shooter.unit]=true end end
    local patches,groups,after={},{attacker={},defender={}},{ }
    for _,role in ipairs({"attacker","defender"}) do
        for _,guid in ipairs(plan[role]) do
            local st=plan.states[guid]
            local n=exchange.strength_ledger[st.hex] and exchange.strength_ledger[st.hex][guid] or st.strength
            if type(n)~="number" or n<0 or n>st.strength then return fail("multi-round fire ledger invalid",guid) end
            patches[#patches+1]={guid=guid,strength=n,first_fire_used=fired[guid] and true or nil}
            local unit=combatUnit(guid,st,role);unit.strength=n
            groups[role][#groups[role]+1]=unit;after[guid]=unit
        end
    end
    if plan.groups then
        exchange.melee_groups={};exchange.group_modifiers={}
        for _,g in ipairs(plan.groups) do
            local attack,defense={},{}
            local al,dl=0,0
            for _,guid in ipairs(g.attacker) do
                local unit=copy(after[guid])
                -- 16.2.7.2 + 16.6.3/4: only a mixed-direction combined group needs
                -- per-stack sides; uniform groups keep the shared context path.
                if g.target_directions and #g.target_directions>1 then
                    local direction=plan.attacker_directions and plan.attacker_directions[guid]
                    if direction~=nil then unit.target_direction=direction end
                end
                attack[#attack+1]=unit
                al=al+plan.states[guid].strength-after[guid].strength
            end
            for _,guid in ipairs(g.defender) do defense[#defense+1]=after[guid];dl=dl+plan.states[guid].strength-after[guid].strength end
            exchange.group_modifiers[g.id]=6*(dl-al)
            if g.special_building then
                -- Player-confirmed complete stack order apportions the six
                -- participating points per side. Actual ledger stays intact.
                local function cap(units)
                    local out,remaining={},6
                    for _,u in ipairs(units) do
                        local v=copy(u);v.actual_strength=u.strength;v.strength=math.min(remaining,u.strength)
                        v.special_building_points=v.strength;remaining=remaining-v.strength;out[#out+1]=v
                    end
                    return out
                end
                attack,defense=cap(attack),cap(defense)
            end
            exchange.melee_groups[#exchange.melee_groups+1]={id=g.id,attacker=attack,defender=defense,
                attacker_context={target_direction=g.target_direction},target_hex=plan.states[g.defender[1]].hex,special_building=g.special_building}
        end
    else
        exchange.melee_groups={{id=#groups.attacker==2 and "two-attacker-one-defender" or "three-attacker-one-defender",attacker=groups.attacker,defender=groups.defender,
            attacker_context={target_direction="front"},target_hex=plan.states[plan.defender[1]].hex}}
    end
    local result={status="ok",exchange=exchange,casualty_morale_suppressed="16.1.1 5c / 3b",
        disorder_defense_basis=disorderAlias and "12.11/15.3 proofread infantry general disorder row" or nil,
        attacker_losses=exchange.attacker_losses,defender_losses=exchange.defender_losses}
    local action=panel.session.newAction({id=id,step="assault_multi_exchange",side=side,
        options={{id="apply",label="同时落实多攻一守火力损失"}},
        rule_commit={kind="assault_multi_exchange",request=request,result=result,expected=plan.groups and positionSnapshot(panel) or plan.states},
        effects={units=patches,log="二轮多攻一守火力交换 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentMultiMelee(api,panel,player,spec)
    local plan,status,err,side=multiContext(api,panel,player,spec,"melee","attacker");if not plan then return err end
    if not plan.groups and (type(spec.commander_dice_modifier)~="number" or spec.commander_dice_modifier%1~=0) then return fail("reviewed multi-round commander modifier required") end
    local id=roundKey(spec.id,"melee",2)
    local request={id=spec.id,round=2,context_reviewed=true,evidence=spec.evidence,dice=spec.dice,commander_dice_modifier=spec.commander_dice_modifier,rolls=copy(spec.rolls)}
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    if status.stage~="melee" then return fail("multi-round stage not pending",status) end
    local exchange=panel.ruleReceipts[roundKey(spec.id,"fire-exchange",2)]
    if not exchange then return fail("multi-round exchange receipt missing") end
    if plan.groups then
        if type(spec.rolls)~="table" or spec.dice~=nil or spec.commander_dice_modifier~=nil then return fail("separate melee dice required") end
        local checked=panel.ruleReceipts[roundKey(spec.id,"resistance",2)]
        local outcomes,seen,allBlank={},{},true
        for _,group in ipairs(exchange.result.exchange.melee_groups) do
            if not (status.fire_excluded_groups and status.fire_excluded_groups[group.id]) then
            local roll=spec.rolls[group.id]
            if type(roll)~="table" or type(roll.commander_dice_modifier)~="number" or roll.commander_dice_modifier%1~=0 then return fail("group melee modifier missing",group.id) end
            seen[group.id]=true
            local def=group.defender[1].id
            local shift=checked.result.by_guid[def].defensive_shift or 0
            local resolved=api.assaultCombat.meleeForAssault({use_fire_fight=false},copy(group),{
                dice=roll.dice,dice_modifier=exchange.result.exchange.group_modifiers[group.id]+roll.commander_dice_modifier,
                defense_shifts=shift,huzzah_shifts=0,attacker_modifier=0,defender_modifier=0})
            if resolved.status~="result" and resolved.status~="blank" and resolved.status~="ok" then return fail("group melee unresolved",resolved) end
            local code=resolved.code or resolved.kind or resolved.result
            if code~="blank" then allBlank=false end
            outcomes[#outcomes+1]={group=copy(group),code=code,detail=resolved}
            end
        end
        if #outcomes==0 then return fail("no surviving melee groups") end
        for id0 in pairs(spec.rolls) do if not seen[id0] then return fail("unexpected melee group dice",id0) end end
        local result={status="ok",outcomes=outcomes,all_blank=allBlank}
        local action=panel.session.newAction({id=id,step="assault_group_melee",side=side,options={{id="apply",label="锁定所有独立近战组结果"}},
            rule_commit={kind="assault_group_melee",request=request,result=result,expected=positionSnapshot(panel)},effects={log="独立近战组骰 "..spec.id}})
        local shown=panel:present(action);if not shown.ok then return shown end
        return {ok=true,action_id=id,result=copy(result),panel=shown}
    end
    local group=exchange.result.exchange.melee_groups[1]
    local resolved=api.assaultCombat.meleeForAssault({use_fire_fight=false},copy(group),{
        dice=spec.dice,dice_modifier=status.melee_modifier+spec.commander_dice_modifier,defense_shifts=status.defensive_shift,
        huzzah_shifts=0,attacker_modifier=0,defender_modifier=0})
    if resolved.status~="result" and resolved.status~="blank" and resolved.status~="ok" then return fail("multi-round melee lookup unresolved",resolved) end
    local code=resolved.code or resolved.kind or resolved.result
    local result={status="ok",code=code,core={status="ok",code=code,detail=resolved},table_result=resolved}
    local action=panel.session.newAction({id=id,step="assault_multi_melee",side=side,
        options={{id="apply",label="记录多攻一守近战结果"}},
        rule_commit={kind="assault_multi_melee",request=request,result=result,expected=plan.states},
        effects={log="二轮多攻一守近战 "..spec.id.." "..code}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentMultiBlank(api,panel,player,spec)
    local plan,status,err,side=multiContext(api,panel,player,spec,"apply_results","attacker");if not plan then return err end
    local id=roundKey(spec.id,"outcome",2)
    local request={id=spec.id,round=2,context_reviewed=true,evidence=spec.evidence}
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    if status.stage~="apply_results" then return fail("multi-round stage not pending",status) end
    local melee=panel.ruleReceipts[roundKey(spec.id,"melee",2)]
    local exchange=panel.ruleReceipts[roundKey(spec.id,"fire-exchange",2)]
    if not melee or not exchange or (plan.groups and not melee.result.all_blank) or (not plan.groups and melee.result.code~="blank") then return fail("multi-round nonblank needs all-stack movement resolver") end
    local function unsupported()return {status="missing",reason="multi-round special result requires resolver"}end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,plan_retreat=unsupported,apply_retreat=unsupported,
        remove_stack=unsupported,destroy_artillery=unsupported,plan_advance=unsupported,apply_move=unsupported,resolve_opportunity=unsupported,
        commander_injury=function()return {status="ok",not_applicable=true}end})
    local outcomes=plan.groups and copy(melee.result.outcomes) or {{code="blank",group=copy(exchange.result.exchange.melee_groups[1]),detail=melee.result.table_result}}
    local applied=resolver.applyMeleeResults({id=spec.id,state={}},outcomes)
    if applied.status~="ok" then return fail("multi-round blank unresolved",applied) end
    local result={status="ok",applied=applied,code="blank"}
    local action=panel.session.newAction({id=id,step="assault_multi_blank",side=side,options={{id="apply",label="确认第二轮空白，无第三轮"}},
        rule_commit={kind=plan.groups and "assault_group_blank" or "assault_multi_blank",request=request,result=result,expected=plan.groups and positionSnapshot(panel) or plan.states},effects={log="二轮空白 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 16.7.1/10.5: different hexes are independent stacks.
-- A single recorded AD result applies once to each stack; never pool losses.
-- This slice accepts only good-order attackers, disjoint empty retreat paths.
-- 16.1.1 5d: both sides' MELEE dice are locked first. Apply attacker
-- results as a batch; only after actual removals may defender retreat
-- paths be computed against the now-current board. Distinct hex stacks
-- each take their own ZOI loss, never one pooled group loss.
-- Actual enemy influence for surviving-group retreat and fire-vacancy
-- advances: good order projects its true front, disorder projects all six
-- sides (12.11.1), and PGD projects none (12.12.3). Non-ordinary enemy
-- formations remain unresolved until their dedicated slice.
local function vacancyRetreatZones(api,panel,expected,side,map)
    return vacancyBoardEnemyZones(api,panel,expected,side,map)
end
function M.presentGroupResults(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or (spec.role~="attacker" and spec.role~="defender")
        or spec.context_reviewed~=true or not token(spec.evidence) or spec.harassment_clear~=true
        or type(spec.choices)~="table" or not list(spec.zones) then return fail("reviewed group retreat choices and role required") end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return err end
    local side=spec.role=="attacker" and a.side or b.side
    if panel:resolvePlayerSide(player,{})~=side then return fail("wrong losing-side group result player") end
    local id=key(spec.id,"group-results-"..spec.role)
    local request={id=spec.id,role=spec.role,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices),zones=copy(spec.zones),harassment_clear=true}
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    local wanted=spec.role=="attacker" and "round2_group_results_pending" or "group_defender_results"
    if not status.ok or not status.multi_group or status.stage~=wanted then return fail("group result ordering required",status) end
    local groupPlan=panel.ruleReceipts[key(spec.id,"group-plan")]

    local melee=panel.ruleReceipts[roundKey(spec.id,"melee",2)]
    local expected=positionSnapshot(panel);if not expected then return fail("group result board missing") end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local fire,fireError=partialGroupedFire(panel,spec.id)
    if fireError then return fireError end
    local auto=spec.role=="attacker" and fire and next(fire.vacant)~=nil and vacancySurvivorsAttackerLoss(melee)
    local defeated=fire and next(fire.vacant)~=nil and vacancySurvivorsDefenderLoss(panel,spec.id,melee)
    if defeated and spec.role=="defender" then auto=true end
    if (auto or defeated) and #spec.zones~=0 then return fail("partial vacancy retreat derives actual enemy influence") end
    local enemies={}
    for guid,st in pairs(expected) do
        local arm=st.arm or st.kind
        if st.side~=side and (arm=="infantry" or arm=="artillery" or arm=="cavalry") then
            if type(st.strength)~="number" then return fail("enemy strength missing",guid) end
            if st.strength>0 then enemies[#enemies+1]={id=guid,hex=st.hex,kind=arm} end
        end
    end
    local paths,losers,groups,outcomes,routed,surrendered,seen,winning,members,noFlinch,eliminated,modes={},{},{},{},{},{},{},{},{},{},{},{}
    local function distance(x,y)return hexDistance(panel.adapter,x,y) end
    for _,outcome in ipairs(melee.result.outcomes) do
        local code=outcome.code
        local losing=(code=="AS" or code=="AR" or code:match("^AD%d+$")) and "attacker"
            or (code=="DS" or code=="DR" or code:match("^DD%d+$")) and "defender" or nil
        if losing==spec.role then
            local groupBuilding=losing=="defender" and outcome.group.special_building==true
            local defender=expected[outcome.group.defender[1].id]
            local stays=groupBuilding and defender and defender.state=="good" and code:match("^DD%d+$")~=nil
            if losing=="defender" and not stays then winning[#winning+1]=outcome.group.id end
            for _,entry in ipairs(outcome.group[losing]) do
                local guid=entry.id;local st=expected[guid]
                local order=groupPlan.result.stack_orders and groupPlan.result.stack_orders[entry.hex] or {guid}
                if order[1]==guid then
                if losers[guid] or not ordinary(st,groupBuilding) or st.side~=side or not list(spec.choices[guid]) then return fail("missing independent losing stack choice",guid) end
                losers[guid]=true;members[guid]=copy(order)
                local total=0
                for _,member in ipairs(order) do
                    local u=expected[member]
                    if not ordinary(u,groupBuilding) or u.hex~=st.hex or u.side~=side or u.state~=st.state or u.formation~=st.formation or not equal(u.facing,st.facing) then
                        return fail("losing stack membership or formation changed",member)
                    end
                    total=total+u.strength
                end
                local surrender=code=="AS" or code=="DS"
                local route=code=="AR" or code=="DR" or (not surrender and st.state=="disorder")
                if surrender then
                    if #spec.choices[guid]~=0 then return fail("surrender has no retreat path",guid) end
                    for _,member in ipairs(order) do surrendered[member]=true end
                elseif stays then
                    if #spec.choices[guid]~=0 then return fail("special-building flinch stays in place",guid) end
                    for _,member in ipairs(order) do noFlinch[member]=true end
                else
                    local mover=copy(st);local allowance;local printed
                    if route then
                        -- 13.1.3.1: 一个堆叠的移动力取堆叠中任何单位的最低移动力。
                        for _,member in ipairs(order) do
                            local u=expected[member]
                            local mp=u.printed_movement or u.printed_mp
                            if type(mp)~="number" or mp<=0 or (u.printed_movement and u.printed_mp and u.printed_movement~=u.printed_mp) then
                                return fail("verified printed movement required",member)
                            end
                            if not printed or mp<printed then printed=mp end
                        end
                        if not printed then return fail("verified printed movement required",guid) end
                        allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
                        if allowance.status~="ok" then return fail("group rout allowance missing",guid) end
                        mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
                    end
                    local zones=zonesFor(panel,st,spec.zones);if not zones then return fail("group retreat influence wrong",guid) end
                    if auto then
                        local why;zones,why=vacancyRetreatZones(api,panel,expected,side,map)
                        if not zones then return fail(why,guid) end
                    end
                    local ctx=api.title_movement.retreatContext(api,map,st,{cover_ok=route});if not ctx.ok then return ctx end
                    local spaces=tonumber(code:sub(3))
                    local p=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=st.hex,mode=route and "rout" or "flinch",
                        steps=not route and spaces or nil,use_all_mp=route,remaining_mp=allowance and allowance.allowance,
                        choices=spec.choices[guid],zones=zones,enemies=enemies,through_friendly={},distance=distance,
                        stop_at_distance=route and 15 or nil,is_cover=route and function(hex) return retreatIsCover(map,hex) end or nil,
                        cover_hex=route and spec.cover_hex or nil})
                    if p.status~="ok" then return fail(p.reason or "group retreat unresolved",{guid=guid,path=p.path,options=p.options,detail=p}) end
                    local reached15=route and (p.ended=="distance_15" or p.ended=="cover_reached")
                    -- 13.2.4 无路可退投降 / 13.2.7 出图消灭 / 16.7.3+10.5 区域控制损失达到全堆兵力。
                    local wiped=p.removed or p.retreat_loss>=total
                    local eliminatedReason=wiped and (p.removed and (p.ended=="off_map" and "off_map" or "no_legal_retreat_hex") or "retreat_loss") or nil
                    -- 火力腾空并存组目前只接受正常退移/投降；撤退消灭留给统一解析器，避免先落收据后状态机卡死。
                    if fire and eliminatedReason then return fail("group fire vacancy retreat elimination requires dedicated resolver",guid) end
                    if not wiped and ((route and (p.remaining_mp~=0 or p.retreated_hexes==0) and not reached15)
                        or (not route and p.retreated_hexes~=spaces)) then
                        return fail("group special retreat requires dedicated resolver",guid)
                    end
                    local beyond15=false
                    if route then
                        p.allowance=allowance;p.stack_printed_mp=printed
                        if reached15 then p.cover_reached=p.ended=="cover_reached" end
                        if not reached15 and not wiped then
                            local ok,why=routStaysBeyond15(p.path,enemies,distance)
                            if ok==nil then
                                return fail(why=="distance_missing" and "retreat distance missing" or "group special cover route pending",guid)
                            end
                            if ok then beyond15=true;p.cover_seek=true end
                        end
                        modes[guid]="rout"
                    else
                        modes[guid]="flinch"
                    end
                    for index,choice in ipairs(spec.choices[guid]) do
                        if p.path[index+1]==nil then
                            if not (reached15 or beyond15) then return fail("group retreat path mismatch",guid) end
                        elseif p.path[index+1]~=choice then return fail("group retreat path mismatch",guid) end
                    end
                    for index=2,#p.path do
                        local hex=p.path[index]
                        if seen[hex] then return fail("simultaneous retreat paths overlap",hex) end
                        for other,u in pairs(expected) do if other~=guid and u.hex==hex then return fail("group retreat occupied hex",hex) end end
                        seen[hex]=true
                    end
                    if eliminatedReason then
                        for _,member in ipairs(order) do eliminated[member]=eliminatedReason end
                    elseif route then
                        for _,member in ipairs(order) do routed[member]=true end
                    end
                    paths[guid]={status="ok",verified=p,path=copy(p.path),left=copy(p.departed),through_friendly={},zones=zones,
                        from=st.hex,to=p.final_hex,mover={id=guid,side=side,kind="infantry",state=mover.state,formation=mover.formation}}
                end
                local g=copy(outcome.group);g.id=g.id..":"..guid;g[losing]={};g.special_building=stays or nil
                for _,member in ipairs(order) do
                    local cu=combatUnit(member,expected[member],losing)
                    if not cu then return fail("group combat unit unavailable",member) end
                    g[losing][#g[losing]+1]=cu
                end
                groups[guid]=g;outcomes[#outcomes+1]={code=code,group=g,detail=outcome.detail}
                end
            end
        end
    end
    for guid in pairs(spec.choices) do if not losers[guid] then return fail("extra group retreat choice",guid) end end
    local function unsupported()return {status="missing",reason="group special result pending"}end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,
        plan_retreat=function(_,stack,opts)
            local guid=stack[1] and stack[1].id
            if not guid or not paths[guid] or #stack~=#members[guid] or opts.mode~=modes[guid] then return unsupported() end
            for index,u in ipairs(stack) do if u.id~=members[guid][index] then return unsupported() end end
            return copy(paths[guid])
        end,
        apply_retreat=function(_,stack,p)
            for _,u in ipairs(stack) do
                u.hex=p.to
                if routed[u.id] then u.state="pgd";u.formation="pgd";u.facing={all_around=true} end
            end
            return {status="ok",moved_to=p.to}
        end,
        remove_stack=function(_,stack,reason)
            if reason~="surrender" then return unsupported() end
            for _,u in ipairs(stack) do if not surrendered[u.id] then return unsupported() end;u.strength=0 end
            return {status="ok",surrendered=true,physical_removal_pending=true}
        end,destroy_artillery=unsupported,plan_advance=unsupported,apply_move=unsupported,resolve_opportunity=unsupported,
        commander_injury=function()return {status="ok",not_applicable=true}end})
    local applied=resolver.applyMeleeResults({id=spec.id,round=2,state={}},outcomes)
    if applied.status~="ok" or #applied.applied~=#outcomes then return fail("group result rule unresolved",applied) end
    local patches,moves={},{}
    for top,g in pairs(groups) do
        local p=paths[top];local losses=0;local total=0
        for _,after in ipairs(g[spec.role]) do
            local guid=after.id;local st=expected[guid]
            total=total+st.strength
            local flag=spec.role=="attacker" and "in_assault" or "assault_target"
            if surrendered[guid] then
                if after.strength~=0 then return fail("group surrender strength mismatch",guid) end
                patches[#patches+1]={guid=guid,strength=0,[flag]=false}
            elseif noFlinch[guid] then
                if after.strength~=st.strength or after.hex~=st.hex or after.state~="disorder" then return fail("special-building flinch changed position or strength",guid) end
                patches[#patches+1]={guid=guid,state="disorder"}
            elseif eliminated[guid] or (p and after.strength<=0) then
                -- 13.2.4 无路可退投降 / 13.2.7 出图消灭 / 16.7.3+10.5 区域控制损失清零：
                -- removed=true 与 strength=0 让实体算子先移出盘面再由本收据核销。
                if fire then return fail("group fire vacancy retreat elimination requires dedicated resolver",guid) end
                if not p then return fail("group retreat elimination path missing",guid) end
                if not p.verified.removed then
                    if after.strength~=0 or after.hex~=p.to then
                        return fail("group stack retreat damage or position mismatch",guid)
                    end
                end
                eliminated[guid]=eliminated[guid] or "retreat_loss"
                routed[guid]=nil
                losses=losses+st.strength
                patches[#patches+1]={guid=guid,strength=0,removed=true,[flag]=false}
            else
                if not p or after.strength>st.strength or after.hex~=p.to or after.state~=(routed[guid] and "pgd" or "disorder") then
                    return fail("group stack retreat damage or position mismatch",guid)
                end
                losses=losses+st.strength-after.strength
                local patch={guid=guid,strength=after.strength,state=after.state,hex=after.hex}
                if routed[guid] then patch.facing=after.facing;patch.formation=after.formation;patch.remaining_mp=0 end
                patches[#patches+1]=patch;moves[guid]={from=st.hex,to=after.hex}
            end
        end
        if p then
            local expectedLoss=p.verified.removed and total or math.min(p.verified.retreat_loss,total)
            if losses~=expectedLoss then return fail("one loss per stack not preserved",top) end
        end
    end
    local result={status="ok",applied=applied,routed_guids=routed,surrender_guids=surrendered,eliminated_guids=eliminated,winning_groups=winning,paths=paths,special_building_no_flinch=noFlinch}
    local action=panel.session.newAction({id=id,step="assault_group_results",side=side,options={{id="apply",label="批量落实 "..spec.role.." 各组已锁定近战结果"}},
        rule_commit={kind="assault_group_results",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves},
        effects={units=patches,log="各组 "..spec.role.." 近战结果 "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentMultiRetreat(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or type(spec.choices)~="table" or not list(spec.zones) or spec.harassment_clear~=true then return fail("reviewed multi-stack retreat required") end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return err end
    local side=a.side
    if panel:resolvePlayerSide(player,{})~=side then return fail("wrong multi-round retreat player") end
    local id=roundKey(spec.id,"outcome",2)
    local request={id=spec.id,round=2,context_reviewed=true,evidence=spec.evidence,choices=copy(spec.choices),zones=copy(spec.zones),harassment_clear=true}
    local duplicate=existing(panel,id,request,side,player);if duplicate then return duplicate end
    local plan,status,why=multiContext(api,panel,player,spec,"apply_results","attacker");if not plan then return why end
    if plan.groups or status.stage~="apply_results" then return fail("multi-round result not pending",status) end
    local melee=panel.ruleReceipts[roundKey(spec.id,"melee",2)]
    local code=melee and melee.result.code
    local spaces=type(code)=="string" and tonumber(code:match("^AD([1-9]%d*)$"))
    local surrender=code=="AS"
    if not spaces and code~="AR" and not surrender then return fail("ordinary multi-stack attacker loss required",code) end
    local expected=positionSnapshot(panel);if not expected then return fail("complete board occupancy required") end
    for guid in pairs(spec.choices) do
        local found=false;for _,wanted in ipairs(plan.attacker) do if wanted==guid then found=true end end
        if not found then return fail("unexpected retreat choice stack",guid) end
    end
    local enemies={}
    for guid,st in pairs(expected) do
        local arm=st.arm or st.kind
        if st.side~=side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") then
            if type(st.strength)~="number" then return fail("enemy strength missing",guid) end
            if st.strength>0 then enemies[#enemies+1]={id=guid,hex=st.hex,kind=arm} end
        end
    end
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local paths,groups,outcomes,seen={},{},{},{}
    local routed,surrendered,eliminated,modes={},{},{},{}
    if surrender and #spec.zones~=0 then return fail("surrender does not require retreat zones") end
    local function distance(x,y)return hexDistance(panel.adapter,x,y) end
    for _,guid in ipairs(plan.attacker) do
        local st=plan.states[guid]
        if not list(spec.choices[guid]) then return fail("ordered retreat choices required",guid) end
        local route=code=="AR" or (spaces~=nil and st.state=="disorder")
        if surrender then
            if #spec.choices[guid]~=0 then return fail("surrender does not require retreat path",guid) end
            surrendered[guid]=true
        else
        local mover=copy(st)
        local allowance
        if route then
            local printed=st.printed_movement or st.printed_mp
            if type(printed)~="number" or printed<=0 or (st.printed_movement and st.printed_mp and st.printed_movement~=st.printed_mp) then return fail("verified printed movement required for rout",guid) end
            allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
            if allowance.status~="ok" then return fail("multi-rout allowance missing",guid) end
            mover.state="pgd";mover.formation="pgd";mover.facing={all_around=true}
        end
        local zones=zonesFor(panel,st,spec.zones);if not zones then return fail("retreat influence source invalid",guid) end
        local ctx=api.title_movement.retreatContext(api,map,st,{cover_ok=route});if not ctx.ok then return ctx end
        local p=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=st.hex,mode=route and "rout" or "flinch",
            steps=not route and spaces or nil,use_all_mp=route,remaining_mp=allowance and allowance.allowance,
            choices=spec.choices[guid],zones=zones,enemies=enemies,through_friendly={},distance=distance,
            stop_at_distance=route and 15 or nil,is_cover=route and function(hex) return retreatIsCover(map,hex) end or nil,
            cover_hex=route and spec.cover_hex or nil})
        if p.status~="ok" then return fail(p.reason or "multi-retreat path unresolved",{guid=guid,path=p.path,options=p.options,detail=p}) end
        local reached15=route and (p.ended=="distance_15" or p.ended=="cover_reached")
        -- 13.2.4 无路可退投降 / 13.2.7 出图消灭 / 16.7.3+10.5 区域控制损失清零。
        local wiped=p.removed or p.retreat_loss>=st.strength
        local eliminatedReason=wiped and (p.removed and (p.ended=="off_map" and "off_map" or "no_legal_retreat_hex") or "retreat_loss") or nil
        if not wiped and (not route and p.retreated_hexes~=spaces) then return fail("multi-retreat special removal required",guid) end
        local beyond15=false
        if route then
            modes[guid]="rout"
            if not wiped then
                if (p.remaining_mp~=0 or p.retreated_hexes==0) and not reached15 then return fail("multi-rout incomplete movement budget",guid) end
                if not reached15 then
                    local ok,why=routStaysBeyond15(p.path,enemies,distance)
                    if ok==nil then
                        return fail(why=="distance_missing" and "multi-rout enemy distance missing" or "multi-rout seeking cover requires dedicated resolver",guid)
                    end
                    if ok then beyond15=true;p.cover_seek=true end
                end
            end
            p.allowance=allowance
            if reached15 then p.cover_reached=p.ended=="cover_reached" end
        else
            modes[guid]="flinch"
        end
        for i,choice in ipairs(spec.choices[guid]) do
            if p.path[i+1]==nil then
                if not (reached15 or beyond15) then return fail("retreat choice mismatch",guid) end
            elseif p.path[i+1]~=choice then return fail("retreat choice mismatch",guid) end
        end
        for i=2,#p.path do
            local hex=p.path[i]
            if seen[hex] then return fail("retreat paths overlap",hex) end
            for other,u in pairs(expected) do if other~=guid and u.hex==hex then return fail("retreat occupied hex requires stack resolver",hex) end end
            seen[hex]=true
        end
        if eliminatedReason then eliminated[guid]=eliminatedReason elseif route then routed[guid]=true end
        paths[guid]={status="ok",verified=p,path=copy(p.path),left=copy(p.departed),through_friendly={},zones=zones,
            from=st.hex,to=p.final_hex,mover={id=guid,side=side,kind="infantry",state=mover.state,formation=mover.formation}}
        end
        local group={id="retreat-"..guid,attacker={combatUnit(guid,st,"attacker")},defender={combatUnit(d.result.defender,b,"defender")}}
        if not group.attacker[1] or not group.defender[1] then return fail("printed combat data missing",guid) end
        groups[guid]=group
        outcomes[#outcomes+1]={code=code,group=group,detail=melee.result.table_result}
    end
    local function unsupported()return {status="missing",reason="other multi-round result requires dedicated resolver"}end
    local resolver=api.assaultResults.make({casualty=api.casualty,opportunity=api.opportunity,
        plan_retreat=function(_,stack,opts)
            if #stack~=1 or not paths[stack[1].id] or opts.mode~=modes[stack[1].id] then return unsupported() end
            return copy(paths[stack[1].id])
        end,
        apply_retreat=function(_,stack,p)
            stack[1].hex=p.to
            if routed[stack[1].id] then stack[1].state="pgd";stack[1].formation="pgd";stack[1].facing={all_around=true} end
            return {status="ok",moved_to=p.to}
        end,
        remove_stack=function(_,stack,reason)
            if #stack~=1 or not surrendered[stack[1].id] or reason~="surrender" then return unsupported() end
            stack[1].strength=0;return {status="ok",surrendered=true,unit=stack[1].id,physical_removal_pending=true}
        end,destroy_artillery=unsupported,plan_advance=unsupported,apply_move=unsupported,
        resolve_opportunity=unsupported,commander_injury=function()return {status="ok",not_applicable=true}end})
    local applied=resolver.applyMeleeResults({id=spec.id,round=2,state={}},outcomes)
    if applied.status~="ok" or #applied.applied~=#plan.attacker then return fail("multi-retreat rule unresolved",applied) end
    local patches,moves={},{}
    local verified={}
    for _,guid in ipairs(plan.attacker) do
        local after=groups[guid].attacker[1];local p=paths[guid];local st=plan.states[guid]
        if surrendered[guid] then
            if after.strength~=0 then return fail("multi-surrender strength mismatch",guid) end
            patches[#patches+1]={guid=guid,strength=0,in_assault=false}
        elseif eliminated[guid] then
            if not p then return fail("multi-retreat elimination path missing",guid) end
            if not p.verified.removed then
                if after.strength~=0 or after.hex~=p.to then return fail("multi-retreat damage or position mismatch",guid) end
            end
            -- 13.2.4/13.2.7/16.7.3+10.5: 撤退消灭，实体算子移到盘外后由本收据核销。
            patches[#patches+1]={guid=guid,strength=0,removed=true,in_assault=false}
            verified[guid]=p.verified
        else
            if after.strength~=st.strength-p.verified.retreat_loss or after.hex~=p.to or after.state~=(routed[guid] and "pgd" or "disorder") then return fail("multi-retreat damage or position mismatch",guid) end
            local patch={guid=guid,strength=after.strength,state=after.state,hex=after.hex}
            if routed[guid] then patch.formation=after.formation;patch.facing=after.facing;patch.remaining_mp=0 end
            patches[#patches+1]=patch
            moves[guid]={from=st.hex,to=after.hex};verified[guid]=p.verified
        end
    end
    local result={status="ok",applied=applied,code=code,paths=verified,routed_guids=routed,surrender_guids=surrendered,eliminated_guids=eliminated,participants={attacker=copy(plan.attacker),defender=copy(plan.defender)}}
    local action=panel.session.newAction({id=id,step="assault_multi_retreat",side=side,options={{id="apply",label=surrender and "分别落实各堆投降，等待实体移除" or code=="AR" and "分别落实各堆溃退" or "分别落实各堆撤退"}},
        rule_commit={kind="assault_multi_retreat",request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves},
        effects={units=patches,log="二轮各堆畏缩 "..spec.id.." "..code}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
-- 16.9 / 16.9.2, 11.1.5: all attack stacks actually enter, then
-- the most recent arrivals must return to their original hexes until the
-- target hex has a legal stack. Each move has its own durable receipt.
-- The player chooses entry order before seeing any opportunity dice.
function M.presentMultiAdvance(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true
        or not token(spec.evidence) or not list(spec.order) or not list(spec.zones)
        or spec.charge_zone_clear~=true or type(spec.sequence)~="number" or spec.sequence%1~=0 or spec.sequence<0 then
        return fail("reviewed multi-advance sequence, order and zones required")
    end
    local d,a,b,err=declaration(panel,spec.id,api);if not d then return err end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong multi-advance player") end
    if spec.group_id~=nil and not token(spec.group_id) then return fail("invalid advance group ID") end
    local prefix=spec.group_id and groupAdvancePrefix(spec.group_id) or "multi-advance-"
    local id=key(spec.id,prefix..(spec.sequence==0 and "plan" or "step-"..spec.sequence))
    local request={id=spec.id,sequence=spec.sequence,group_id=spec.group_id,context_reviewed=true,evidence=spec.evidence,order=copy(spec.order),
        reaction_order=copy(spec.reaction_order),
        zones=copy(spec.zones),charge_zone_clear=true,momentum_die=spec.momentum_die,momentum_path=copy(spec.momentum_path),momentum_facing=copy(spec.momentum_facing),
        interruption=spec.interruption,interruption_choices=copy(spec.interruption_choices),interruption_zones=copy(spec.interruption_zones),harassment_clear=spec.harassment_clear}
    local duplicate=existing(panel,id,request,a.side,player);if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or not status.multi_unit then return fail("multi-advance not pending",status) end
    local outcome,stackMembers,partialDefeat
    if spec.group_id then
        if status.stage~="group_advances_pending" or status.current_group~=spec.group_id then return fail("winning group advance order required",status) end
        local plan=panel.ruleReceipts[key(spec.id,"group-plan")]
        local defeat=panel.ruleReceipts[key(spec.id,"group-results-defender")]
        local melee=panel.ruleReceipts[roundKey(spec.id,"melee",2)]
        local g,actual
        for _,candidate in ipairs(plan.result.groups) do if candidate.id==spec.group_id then g=candidate end end
        for _,candidate in ipairs(melee.result.outcomes) do if candidate.group.id==spec.group_id then actual=candidate end end
        if not g or not actual or not defeat then return fail("winning group records missing") end
        local fire,fireError=partialGroupedFire(panel,spec.id)
        if fireError then return fireError end
        partialDefeat=fire and next(fire.vacant)~=nil and vacancySurvivorsDefenderLoss(panel,spec.id,melee)
        if partialDefeat and #spec.zones~=0 then return fail("partial vacancy defender advance derives actual enemy influence") end
        local guid=g.defender[1]
        local p=defeat.result.paths[guid]
        outcome={result={participants={attacker=copy(g.attacker),defender=copy(g.defender)},path=p and p.verified or nil,code=actual.code}}
        stackMembers={}
        for _,stack in ipairs(g.attacker_stacks or {}) do stackMembers[stack[1]]=copy(stack) end
        d={result={attacker=g.attacker[1],defender=guid,target_hex=actual.group.target_hex,special_building=g.special_building,building_terrain=g.building_terrain}}
        a,b=panel:unitState(d.result.attacker),panel:unitState(d.result.defender)
    else
        if status.stage~="multi_advance_pending" then return fail("multi-advance not pending",status) end
        outcome=panel.ruleReceipts[roundKey(spec.id,"outcome",2)]
        if not outcome or outcome.kind~="assault_multi_defender_result" then return fail("confirmed multi-defender outcome required") end
    end
    local participants=outcome.result.participants
    if not stackMembers or next(stackMembers)==nil then stackMembers={};for _,guid in ipairs(participants.attacker) do stackMembers[guid]={guid} end end
    local target=d.result.target_hex
    local map=spec.map or api.newTitleMap(spec.edge_review)
    local expected=positionSnapshot(panel);if not expected then return fail("complete multi-advance board required") end
    local staged=multiAdvanceProgress(panel,spec.id,prefix)
    local actualZones
    if partialDefeat then
        local why;actualZones,why=vacancyDefenderAdvanceZones(api,panel,spec.id,expected,a.side,map)
        if not actualZones then return fail(why) end
        if staged then
            local prior={}
            for _,z in ipairs(staged.progress.vacancy_zones or {}) do
                local u=panel:unitState(z.unit.id)
                if u and not u.removed and u.strength>0 then prior[#prior+1]=z end
            end
            if not equal(prior,actualZones) then return fail("partial vacancy winning defender influence changed") end
        end
    end
    local progress,origins
    local patches,moves,consumed={},{},{}
    local label
    if not staged then
        local count=0;for _ in pairs(stackMembers) do count=count+1 end
        if spec.sequence~=0 or #spec.order~=count or spec.momentum_die~=nil or spec.momentum_path~=nil or spec.momentum_facing~=nil then return fail("first confirm entry order only") end
        -- The joined stack enters first; any over-limit return therefore
        -- displaces the latest separately entering singleton, not an
        -- entire joined stack when only one counter must be displaced.
        if count>1 then for top,members in pairs(stackMembers) do
            if #members>1 and spec.order[1]~=top then return fail("joined stack must enter before independent stacks") end
        end end
        local seen={};origins={}
        for _,guid in ipairs(spec.order) do
            local stack=stackMembers[guid]
            local st=expected[guid]
            if not stack or seen[guid] or not ordinary(st) or not panel.adapter.coords.adjacent(st.hex,target,panel.adapter.grid) then
                return fail("every attacker stack top must appear exactly once in entry order",guid)
            end
            seen[guid]=true;origins[guid]=st.hex
            for _,member in ipairs(stack) do
                local u=expected[member]
                if not ordinary(u) or u.hex~=st.hex then return fail("advance stack member changed",member) end
                patches[#patches+1]={guid=member,state="disorder"}
            end
        end
        for guid,st in pairs(expected) do
            if st.hex==target then return fail("target hex not empty before collective advance",guid) end
        end
        progress={entered=0,displaced={},momentum_steps=0,current=target,vacancy_zones=copy(actualZones)}
        label="确认共同推进顺序，各攻堆先陷入混乱"
    else
        if spec.sequence~=staged.next_sequence or not equal(spec.order,staged.plan.request.order)
            or not equal(spec.zones,staged.plan.request.zones) then return fail("multi-advance order, zones or sequence changed") end
        progress=staged.progress;origins=staged.plan.result.origins;stackMembers=staged.plan.result.stack_members or stackMembers
        if partialDefeat then progress.vacancy_zones=copy(actualZones) end
        local effectiveZones,defenders={},{}
        local completedCombat
        local root=id.."-proposal"
        local windowId,windowRecord,windowIndex=advanceWindow(panel,root)
        if spec.interruption==true then
            local record=windowRecord
            if record and record.result and record.result.opportunity and record.result.opportunity.opportunity_reactions then
                local proof=api.reactionFlow.completedOpportunityAS(panel,windowId,record.guid)
                if not proof.ok then proof=api.reactionFlow.completedOpportunityDS(panel,windowId,record.guid) end
                if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityAR(panel,windowId,record.guid) end
                if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityAD(panel,windowId,record.guid) end
                if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityBounce(panel,windowId,record.guid) end
                if not proof.ok then proof=api.reactionFlow.completedAdvanceOpportunityDefenderPGD(panel,windowId,record.guid) end
                if not proof.ok then return proof end
                completedCombat=proof
            end
        end
        local removedSources={}
        for _,proof in pairs(progress.cavalry_interruptions or {}) do
            local gone=panel.ruleReceipts[proof.removal_id]
            local unit=panel:unitState(proof.rider)
            if not gone or gone.kind~="elimination" or not unit or not unit.removed
                or not equal(gone.postExpected[proof.rider],unit) or panel.adapter.positions[proof.rider]~=nil then
                return fail("previous opportunity cavalry removal changed",proof.rider)
            end
            removedSources[proof.rider]=true
        end
        local dsProofs=copy(progress.cavalry_ds_interruptions or {})
        local arProofs=copy(progress.cavalry_ar_interruptions or {})
        local adProofs=copy(progress.cavalry_ad_interruptions or {})
        if completedCombat and completedCombat.ds then dsProofs[panel.ruleReceipts[id.."-proposal"].guid]=completedCombat
        elseif completedCombat and completedCombat.eliminated then removedSources[completedCombat.rider]=true
        elseif completedCombat and (completedCombat.ar or completedCombat.bounce and completedCombat.rider_state.state=="pgd") then arProofs[panel.ruleReceipts[id.."-proposal"].guid]=completedCombat
        elseif completedCombat and (completedCombat.ad or completedCombat.defender_pgd or completedCombat.bounce and completedCombat.rider_state.state=="disorder") then adProofs[panel.ruleReceipts[id.."-proposal"].guid]=completedCombat
        elseif completedCombat then removedSources[completedCombat.rider]=true end
        local pgdSources={}
        for _,proof in pairs(arProofs) do
            local rider=panel:unitState(proof.rider)
            local finish=panel.ruleReceipts[proof.finish_id]
            if not rider or rider.removed or not equal(rider,proof.rider_state) or not finish or finish.kind~="cavalry_charge_finish"
                or not equal(finish.postExpected[proof.rider],rider) or panel.adapter.positions[proof.rider]~=rider.hex
                or rider.state~="pgd" or rider.formation~="pgd" or rider.remaining_mp~=0
                or type(rider.facing)~="table" or rider.facing.all_around~=true then return fail("AR rider aftermath changed") end
            -- 10.1: this actual living PGD counter projects no influence.
            pgdSources[proof.rider]=true
        end
        local adSources={}
        for moverGuid,proof in pairs(adProofs) do
            if proof.defender_removed then
                local dead=panel:unitState(moverGuid);local gone=panel.ruleReceipts[proof.removal_id]
                if not dead or not dead.removed or dead.strength~=0 or not equal(dead,proof.mover_state)
                    or not gone or gone.kind~="elimination" or not equal(gone.postExpected[moverGuid],dead)
                    or panel.adapter.positions[moverGuid]~=nil then return fail("pursuit target removal changed") end
            end
            local rider=panel:unitState(proof.rider)
            local finish=panel.ruleReceipts[proof.finish_id]
            if not rider or rider.removed or not equal(rider,proof.rider_state) or not finish or finish.kind~="cavalry_charge_finish"
                or not equal(finish.postExpected[proof.rider],rider) or panel.adapter.positions[proof.rider]~=rider.hex
                or rider.state~="disorder" or rider.formation~="line" or rider.readiness~="fatigued"
                or rider.charge_active or rider.charge_contact then return fail("AD rider aftermath changed") end
            local refreshed={}
            -- 9.0/10.1: living disordered cavalry covers all six sides;
            -- still not eligible to make another opportunity charge.
            for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
                local hex=panel.adapter.coords.neighbor(rider.hex,dir,panel.adapter.grid)
                if hex then
                    local terrain=map.exists(hex) and map.terrain(hex)
                    local edge=terrain and api.move.edgeInfo(map,rider.hex,hex)
                    if type(terrain)~="table" or not ordinaryAssaultTerrain(terrain)
                        or not edge or edge.slope~=0 or edge.river~=0 or edge.stream~=0 then
                        return fail("AD rider influence requires verified ordinary flat sides")
                    end
                    refreshed[#refreshed+1]={unit={id=proof.rider},side=rider.side,arm="cavalry",hex=hex}
                end
            end
            if proof.revised_zones and not equal(proof.revised_zones,refreshed) then return fail("AD rider influence changed after confirmation") end
            proof.revised_zones=copy(refreshed)
            adSources[proof.rider]=true
            for _,z in ipairs(refreshed) do effectiveZones[#effectiveZones+1]=z end
        end
        local dsSources={}
        for _,proof in pairs(dsProofs) do
            local rider=panel:unitState(proof.rider)
            if not equal(rider,proof.rider_state) or panel.adapter.positions[proof.rider]~=rider.hex
                or rider.formation~="line" or rider.state~="disorder" then return fail("DS rider aftermath changed") end
            dsSources[proof.rider]=true
            if api.formation.checkFacing({formation="line",facing=rider.facing}).status~="ok" then return fail("DS rider facing unverified") end
            local refreshed={}
            -- 12.11.1 / 10.1: a victorious but disordered rider has all
            -- six fronts, not just the original two line-facing sides.
            for _,dir in ipairs({"E","SE","SW","W","NW","NE"}) do
                local hex=panel.adapter.coords.neighbor(rider.hex,dir,panel.adapter.grid)
                if hex then
                    local terrain=map.exists(hex) and map.terrain(hex)
                    local edge=terrain and api.move.edgeInfo(map,rider.hex,hex)
                    if type(terrain)~="table" or not ordinaryAssaultTerrain(terrain)
                        or not edge or edge.slope~=0 or edge.river~=0 or edge.stream~=0 then
                        return fail("DS rider influence requires verified ordinary flat sides")
                    end
                    refreshed[#refreshed+1]={unit={id=proof.rider},side=rider.side,arm="cavalry",hex=hex}
                end
            end
            if proof.revised_zones and not equal(proof.revised_zones,refreshed) then return fail("DS rider influence changed after confirmation") end
            proof.revised_zones=copy(refreshed)
            for _,z in ipairs(refreshed) do effectiveZones[#effectiveZones+1]=z end
        end
        for _,guid in ipairs(participants.defender) do defenders[guid]=true end
        for _,z in ipairs(actualZones or spec.zones) do
            local source=type(z.unit)=="table" and (z.unit.guid or z.unit.id) or z.unit
            local src=defenders[source] and panel:unitState(source)
            if not removedSources[source] and not pgdSources[source] and not adSources[source] and not dsSources[source] and not (src and src.removed) then effectiveZones[#effectiveZones+1]=z end
        end
        local zones=zonesFor(panel,a,effectiveZones);if not zones then return fail("invalid multi-advance influence sources") end
        local function influence(hex)
            for _,z in ipairs(zones) do if z.hex==hex and not (progress.momentum_surrendered and progress.momentum_surrendered[z.unit.id])
                and not (progress.defender_eliminated and defenders[z.unit.id]) then return true end end
            return false
        end
        local function defenderStack()
            local order={}
            for _,guid in ipairs(participants.defender) do
                local st=panel:unitState(guid)
                if st and not st.removed and st.strength>0 then order[#order+1]={guid=guid,st=st} end
            end
            local total=0;local hex=order[1] and order[1].st.hex
            for _,entry in ipairs(order) do if entry.st.hex~=hex then return nil,nil,nil end;total=total+entry.st.strength end
            return order,total,hex
        end
        local function unitsAt(hex,excluding)
            local out={}
            for guid,st in pairs(expected) do if st.hex==hex and not (excluding and excluding[guid]) then out[#out+1]=st end end
            return out
        end
        local function verifyStack(units,hex)
            if #units==0 then return true end
            local first=units[1]
            for _,st in ipairs(units) do
                if not ordinary(st) or st.side~=a.side then return nil,"unresolved stack occupant" end
                if st.formation~=first.formation or not equal(st.facing,first.facing) then return false,"incompatible formations or facings" end
            end
            local terrain=map.terrain(hex);local name=type(terrain)=="table" and terrain.terrain or terrain
            local chart=api.title_movement.displacementStackChart(api,name,units)
            if not chart then return nil,"missing stack chart" end
            local checked=api.stacking.checkStack({units=units,terrain=name,chart=chart,voluntary=false,hex=hex})
            if checked.status=="ok" then return true end
            if checked.status=="violation" then return false,checked.reason end
            return nil,checked.reason
        end
        local function move(guids,from,to,kind,turn)
            if not panel.adapter.coords.adjacent(from,to,panel.adapter.grid) then return fail("multi-advance step not adjacent") end
            local first=expected[guids[1]]
            local ctx=api.title_movement.retreatContext(api,map,first,{cover_ok=d.result.special_building==true});if not ctx.ok then return ctx end
            local facingPatch
            local dirs={"E","SE","SW","W","NW","NE"}
            local function canonicalFacing(st,edge)
                if type(turn)~="table" then return nil end
                local faces={}
                if st.formation=="column" then
                    if not token(turn.edge) then return nil end
                    for index,dir in ipairs(dirs) do if dir==turn.edge then
                        faces={edge=dir,front={dirs[(index+4)%6+1],dir,dirs[index%6+1]},
                            flank={dirs[(index+3)%6+1],dirs[(index+1)%6+1]},rear={dirs[(index+2)%6+1]}}
                    end end
                elseif st.formation=="line" and list(turn.edges) and #turn.edges==2 then
                    for index,dir in ipairs(dirs) do
                        local second=dirs[index%6+1]
                        if (turn.edges[1]==dir and turn.edges[2]==second) or (turn.edges[2]==dir and turn.edges[1]==second) then
                            faces={edges={dir,second},front={dir,second},flank={dirs[(index+4)%6+1],dirs[(index+1)%6+1]},
                                rear={dirs[(index+2)%6+1],dirs[(index+3)%6+1]}}
                        end
                    end
                end
                if api.formation.checkFacing({formation=st.formation,facing=faces}).status~="ok"
                    or api.move.edgeRelation(faces,edge)~="front" then return nil end
                return faces
            end
            for _,guid in ipairs(guids) do
                local st=expected[guid]
                if not ordinary(st) or st.state~="disorder" or st.hex~=from then return fail("multi-advance mover changed",guid) end
                local edge=api.move.edgeInfo(ctx.map,from,to)
                if not edge then return fail("multi-advance edge unverified",guid) end
                local mover=copy(st)
                if kind~="displacement" and api.move.edgeRelation(st.facing,edge.side)~="front" then
                    if kind~="momentum" then return fail("initial advance requires verified original front",guid) end
                    local face=canonicalFacing(st,edge.side)
                    if not face or (facingPatch and not equal(facingPatch,face)) then return fail("momentum needs player-selected legal facing",guid) end
                    facingPatch=face;mover.facing=face
                elseif turn~=nil then return fail("unnecessary momentum facing change",guid) end
                local cost=api.move.stepCost({map=ctx.map,chart=ctx.chart,unit=mover,from=from,to=to,voluntary=false})
                if cost.status~="ok" then return fail("multi-advance edge or facing pending",guid) end
            end
            local proposal,record=windowId,windowRecord
            local mover={id=guids[1],side=a.side,kind="infantry",state="disorder",formation=first.formation}
            local reactionZones={};for _,z in ipairs(zones) do
                local src=expected[z.unit.id]
                if not dsSources[z.unit.id] and not adSources[z.unit.id] and not (src and (src.in_assault==true or src.assault_target==true)) then
                    reactionZones[#reactionZones+1]=z
                end
            end
            local op=api.opportunity.check({action="leave",from=from,to=to,zones=reactionZones,mover=mover})
            if op.status~="ok" then return fail("multi-advance opportunity unresolved",op) end
            -- 10.4: a free facing change generates no extra reaction.
            -- The facing is held in the request and applied only on entry.
            -- 19.18.2: the two-hex opportunity-charge zone is not a
            -- normal adjacent influence projection. Derive the supported
            -- straight one-step contact from the actual board; never add
            -- a fabricated two-hex ZOI to spec.zones.
            local approaches={}
            if kind=="entry" and not spec.group_id and #guids==1 then
                for guid,u in pairs(expected) do
                    if u.side~=a.side and (u.arm or u.kind)=="cavalry" and u.state=="good"
                        and u.formation=="line" and u.readiness=="ready" and u.strength>4
                        and u.charge_active==false and u.charge_contact==false and u.charge_flipped==false
                        and type(u.facing)=="table" then
                        local front=u.facing.edges or u.facing.front
                        if list(front) and #front==2 then
                            local valid=false
                            for i,dir in ipairs(dirs) do
                                local n=dirs[i%6+1]
                                if (front[1]==dir and front[2]==n) or (front[2]==dir and front[1]==n) then valid=true end
                            end
                            if valid then for _,dir in ipairs(front) do
                                local mid=panel.adapter.coords.neighbor(u.hex,dir,panel.adapter.grid)
                                if mid and panel.adapter.coords.neighbor(mid,dir,panel.adapter.grid)==from then
                                    if not bound(panel,guid,u) then return fail("two-hex cavalry source unbound",guid) end
                                    for _,occupant in pairs(expected) do if occupant.hex==mid then
                                        return fail("two-hex cavalry opportunity contact path occupied",guid)
                                    end end
                                    local terrain=map.terrain(mid);local edge=terrain and api.move.edgeInfo(map,u.hex,mid)
                                    if type(terrain)~="table" or terrain.terrain~="Clear" or terrain.sub and terrain.sub~=""
                                        or not edge or edge.slope~=0 or edge.river~=0 or edge.stream~=0 then
                                        return fail("two-hex cavalry opportunity contact path unverified",guid)
                                    end
                                    approaches[guid]=mid
                                end
                            end end
                        end
                    end
                end
            end
            -- 15.6 combines fire into one shot. 19.18.1 permits every
            -- eligible stack to try once, stopping at the first success.
            local windows,sources,seen={},{},{}
            if op.opportunity_fire then
                local shot=copy(op)
                shot.opportunity_reactions=false;shot.reaction_sources={}
                for _,src in ipairs(shot.fire_sources) do
                    if not token(src.side) or src.side==a.side or src.side~=shot.fire_sources[1].side then
                        return fail("invalid defending fire side")
                    end
                end
                windows[1]={op=shot,side=shot.fire_sources[1].side}
            end
            local function addSource(src)
                local guid=type(src.unit)=="table" and src.unit.id or src.unit
                if not token(guid) or not token(src.side) or src.side==a.side then return false end
                if not seen[guid] then
                    sources[#sources+1]={guid=guid,side=src.side,source=copy(src)}
                    seen[guid]=true
                end
                return true
            end
            for _,src in ipairs(op.reaction_sources or {}) do if not addSource(src) then return fail("invalid cavalry source") end end
            for guid in pairs(approaches) do
                addSource({unit={id=guid},side=expected[guid].side,arm="cavalry",hex=from})
            end
            -- Use a stable default order across saved games and
            -- allow a complete explicit order where several stacks qualify.
            local ranks={}
            if spec.reaction_order~=nil then
                if not list(spec.reaction_order) then return fail("reviewed reaction order required") end
                for i,guid in ipairs(spec.reaction_order) do
                    if not token(guid) or ranks[guid] then return fail("duplicate reaction order") end
                    ranks[guid]=i
                end
                if not record and #sources~=#spec.reaction_order then return fail("incomplete cavalry order") end
                for _,src in ipairs(sources) do if not ranks[src.guid] then return fail("missing cavalry source",src.guid) end end
            end
            table.sort(sources,function(a,b)
                if spec.reaction_order then return ranks[a.guid]<ranks[b.guid] end
                return a.guid<b.guid
            end)
            for _,src in ipairs(sources) do
                if #guids~=1 then return fail("joined-stack cavalry reaction requires actual stack combat") end
                local reaction=copy(op)
                reaction.opportunity_fire=false;reaction.fire_sources={}
                reaction.opportunity_reactions=true;reaction.reaction_sources={src.source}
                windows[#windows+1]={op=reaction,side=src.side,rider=src.guid,to=approaches[src.guid]}
            end
            local function offer(index,ids)
                local w=windows[index]
                local pid=index==1 and root or root.."-window-"..index.."-proposal"
                if w.rider then w.op.reaction_proposals={pid.."-"..w.side} end
                local pending={status="pending",from=from,to=to,opportunity=w.op,reaction_side=w.side,mover_side=a.side,
                    mover_guid=guids[1],formation=first.formation,mover_state="disorder",advance_kind=kind,zones=copy(zones),
                    window_index=index,window_count=#windows,active_rider=w.rider,rider_guid=w.to and w.rider or nil,rider_to=w.to}
                local action=panel.session.newAction({id=pid,step="assault_advance_proposal",side=a.side,
                    options={{id="apply",label=w.rider and "确认推进，等待骑兵反应" or "确认推进，等待机会射击"}},
                    rule_commit={kind="assault_advance_proposal",guid=guids[1],side=a.side,request=request,result=pending,
                        consumed_receipts=ids,expected=expected,position_snapshot=copy(panel.adapter.positions)},effects={log="拟多堆突击推进 "..to}})
                local shown=panel:present(action);if not shown.ok then return shown end
                return {ok=true,action_id=pid,result=pending,panel=shown}
            end
            local w=windows[windowIndex]
            if record then
                if record.used or not equal(record.request,request) or record.guid~=guids[1] or record.result.from~=from or record.result.to~=to then
                    return fail("multi-advance opportunity proposal conflict")
                end
                local res=api.reactionFlow.receipt(panel,{actionId=proposal,step=1,guid=guids[1],from=from,to=to,side=a.side},
                    {opportunity=record.result.opportunity,morale_checks={},special={proposal_id=proposal,record=record}})
                if not res.ok then return res end
                -- Successful contact changes the source geometry. It can
                -- only cancel the locked attempt, never open a fresh window.
                if record.result.opportunity.opportunity_reactions and not res.resolution.allow_move then
                    return fail("cavalry contact interrupts advance; actual combat resolution pending",res)
                end
                if not w or (record.result.window_index and record.result.active_rider~=w.rider) or (record.result.window_count or 1)~=#windows then
                    return fail("multi-advance reaction sources changed")
                end
                if record.result.opportunity.opportunity_reactions then
                    local decided=panel.ruleReceipts[proposal.."-"..tostring(record.result.reaction_side).."-decided"]
                    if not decided or decided.kind~="cavalry_reaction_decision" or decided.guid~=w.rider then
                        return fail("cavalry decision must be from actual opportunity source")
                    end
                    if w.to~=record.result.rider_to then return fail("two-hex declined opportunity geometry changed") end
                    if decided.decision~="decline" then return fail("cavalry reaction movement requires updated verified influence before advancing",res) end
                    if not equal(record.position_snapshot,panel.adapter.positions) then return fail("declined cavalry reaction changed positions") end
                elseif not res.resolution.allow_move then return fail("advance canceled; confirm the actual casualty interruption",res) end
                consumed=copy(res.ids or {})
                expected=positionSnapshot(panel);if not expected then return fail("multi-advance post-reaction board missing") end
                for _,guid in ipairs(guids) do
                    local st=expected[guid]
                    if not ordinary(st) or st.state~="disorder" or st.hex~=from then return fail("advance canceled; confirm the actual morale interruption",guid) end
                end
                if windows[windowIndex+1] then return offer(windowIndex+1,consumed) end
            elseif w then
                return offer(1)
            end
            for _,guid in ipairs(guids) do
                patches[#patches+1]={guid=guid,hex=to,state="disorder",facing=facingPatch and copy(facingPatch) or nil}
                moves[guid]={from=from,to=to}
            end
            return nil
        end
        if spec.interruption==true then
            -- Resolve only the actual already-locked #91 reaction on this
            -- stage. A normal failed morale from disorder is PGD; never
            -- continue a canceled movement or reuse its consumed dice.
            local proposalId,record=windowId,windowRecord
            if not record or record.kind~="assault_advance_proposal" or record.used or not record.result then return fail("confirmed interruption proposal required") end
            local guid=record.guid;local st=expected[guid]
            if (not st and not (completedCombat and (completedCombat.ds or completedCombat.defender_removed))) or not stackMembers[guid] or #stackMembers[guid]~=1 then return fail("interrupted joined-stack reaction requires shared stack resolver") end
            if completedCombat then
                -- 19.18.3: this was a successful real opportunity charge,
                -- even though its cavalry lost. The original step is canceled,
                -- never converted into a decline. Other stacks continue.
                if record.result.advance_kind~="entry" or spec.group_id~=nil or (not completedCombat.ds and not completedCombat.defender_pgd and (not ordinary(st) or st.state~="disorder" or st.hex~=record.result.from))
                    or (completedCombat.defender_pgd and not completedCombat.defender_removed and (not equal(st,completedCombat.mover_state) or st.state~="pgd" or st.hex==record.result.from))
                    or (completedCombat.defender_removed and (st~=nil or not completedCombat.mover_state.removed))
                    or progress.entered>=#spec.order or spec.order[progress.entered+1]~=guid then
                    return fail("opportunity combat aftermath outside ordinary initial entry")
                end
                progress.interrupted=progress.interrupted or {}
                if progress.interrupted[guid] then return fail("attacker interruption already resolved") end
                if completedCombat.ds then
                    progress.interrupted[guid]="eliminated"
                    progress.cavalry_ds_interruptions=progress.cavalry_ds_interruptions or {}
                    progress.cavalry_ds_interruptions[guid]=copy(completedCombat)
                else
                    progress.interrupted[guid]=completedCombat.defender_removed and "eliminated" or completedCombat.defender_pgd and "pgd" or "cavalry_stopped"
                    if not completedCombat.eliminated and (completedCombat.ar or completedCombat.bounce and completedCombat.rider_state.state=="pgd") then
                        progress.cavalry_ar_interruptions=progress.cavalry_ar_interruptions or {}
                        progress.cavalry_ar_interruptions[guid]=copy(completedCombat)
                    elseif not completedCombat.eliminated and (completedCombat.ad or completedCombat.defender_pgd or completedCombat.bounce and completedCombat.rider_state.state=="disorder") then
                        progress.cavalry_ad_interruptions=progress.cavalry_ad_interruptions or {}
                        progress.cavalry_ad_interruptions[guid]=copy(completedCombat)
                    else
                        progress.cavalry_interruptions=progress.cavalry_interruptions or {}
                        progress.cavalry_interruptions[guid]=copy(completedCombat)
                    end
                    if not completedCombat.defender_removed then patches[#patches+1]={guid=guid,remaining_mp=0} end
                end
                consumed=copy(completedCombat.ids)
                progress.entered=progress.entered+1
                label="真实机会冲锋结束：取消本攻堆推进，锁剩余移动力"
            else
            local res=api.reactionFlow.receipt(panel,{actionId=proposalId,step=1,guid=guid,from=record.result.from,to=record.result.to,side=a.side},
                {opportunity=record.result.opportunity,morale_checks={},special={proposal_id=proposalId,record=record}})
            if not res.ok then return res end
            if st.strength~=0 and st.state~="pgd" then return fail("opportunity did not interrupt this advance") end
            progress.interrupted=progress.interrupted or {}
            if progress.interrupted[guid] then return fail("attacker interruption already resolved") end
            consumed=copy(res.ids or {})
            if st.strength==0 then
                patches[#patches+1]={guid=guid,strength=0,in_assault=false}
                progress.interrupted[guid]="eliminated"
            else
                if not list(spec.interruption_choices) or not list(spec.interruption_zones) or spec.harassment_clear~=true then return fail("actual PGD retreat choices and reviewed influence required") end
                local printed=st.printed_movement or st.printed_mp
                if type(printed)~="number" or printed<=0 or (st.printed_movement and st.printed_mp and st.printed_movement~=st.printed_mp) then return fail("verified printed movement required") end
                local allowance=api.formation.movementAllowance({printed_mp=printed,state="pgd"})
                if allowance.status~="ok" then return fail("PGD allowance missing") end
                local enemies={}
                for other,u in pairs(expected) do
                    local arm=u.arm or u.kind
                    if u.side~=st.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and type(u.strength)=="number" and u.strength>0 then
                        enemies[#enemies+1]={id=other,hex=u.hex,kind=arm}
                    end
                end
                local rz=zonesFor(panel,st,spec.interruption_zones);if not rz then return fail("PGD influence source invalid") end
                local ctx=api.title_movement.retreatContext(api,map,st);if not ctx.ok then return ctx end
                local mover=copy(st);mover.formation="pgd";mover.facing={all_around=true}
                local function distance(x,y)return hexDistance(panel.adapter,x,y) end
                local route=api.move.retreatPath({map=ctx.map,chart=ctx.chart,unit=mover,start=st.hex,mode="rout",use_all_mp=true,
                    remaining_mp=allowance.allowance,choices=spec.interruption_choices,zones=rz,enemies=enemies,through_friendly={},distance=distance})
                if route.status~="ok" then return fail(route.reason,route) end
                if route.removed or route.retreat_loss>=st.strength or route.remaining_mp~=0 then return fail("interrupted special PGD removal/cover requires dedicated resolver",route) end
                for index,choice in ipairs(spec.interruption_choices) do if route.path[index+1]~=choice then return fail("PGD path not verified",route) end end
                for index=2,#route.path do
                    for other,u in pairs(expected) do if other~=guid and u.hex==route.path[index] then return fail("PGD occupied hex requires stack resolver",route.path[index]) end end
                    local nearest
                    for _,enemy in ipairs(enemies) do local n=distance(route.path[index],enemy.hex);if not n then return fail("PGD distance missing") end;nearest=not nearest and n or math.min(nearest,n) end
                    if not nearest or nearest>=15 then return fail("interrupted PGD cover route pending",route) end
                end
                local allocation=api.casualty.allocate({event=id,cause="involuntary_move",losses=route.retreat_loss,
                    stack={{id=guid,kind="infantry",strength=st.strength,base=st.base,echelon=st.echelon,morale=st.morale}}})
                if allocation.status~="ok" or allocation.applied~=route.retreat_loss then return fail("PGD casualty allocation unresolved") end
                patches[#patches+1]={guid=guid,hex=route.final_hex,strength=st.strength-route.retreat_loss,state="pgd",formation="pgd",facing={all_around=true},remaining_mp=0}
                moves[guid]={from=st.hex,to=route.final_hex};progress.interrupted[guid]="pgd"
                progress.interruption_paths=progress.interruption_paths or {};progress.interruption_paths[guid]=route
            end
            if record.result.advance_kind=="entry" then progress.entered=progress.entered+1 end
            label="落实机会射击中断，取消本攻堆推进"
            end
        elseif progress.entered<#spec.order then
            if spec.momentum_die~=nil or spec.momentum_path~=nil or spec.momentum_facing~=nil then return fail("complete initial entries before momentum") end
            local guid=spec.order[progress.entered+1]
            for _,occupant in ipairs(unitsAt(target)) do if occupant.side~=a.side then return fail("initial entry now occupied by enemy") end end
            local stop=move(stackMembers[guid],origins[guid],target,"entry");if stop then return stop end
            progress.entered=progress.entered+1
            label="落实攻堆进入原守方格"
        else
            local retained={}
            for _,guid in ipairs(spec.order) do if not progress.displaced[guid] and not (progress.interrupted and progress.interrupted[guid]) then retained[#retained+1]=guid end end
            local units,retainedMembers={},{}
            for _,top in ipairs(retained) do
                for _,guid in ipairs(stackMembers[top]) do
                    local st=expected[guid];if not ordinary(st) or st.hex~=progress.current then return fail("retained attacker position changed",guid) end
                    units[#units+1]=st;retainedMembers[#retainedMembers+1]=guid
                end
            end
            local legal,why=verifyStack(units,progress.current)
            if legal==nil then return fail("retained stack not verified",why) end
            if #retained==0 then progress.complete=true;label="所有攻堆已中断，不再推进"
            elseif not legal then
                if #retained<2 or progress.momentum_steps>0 or spec.momentum_die~=nil or spec.momentum_path~=nil or spec.momentum_facing~=nil then return fail("stack capacity requires prior displacement",why) end
                local guid=retained[#retained]
                if #unitsAt(origins[guid])>0 then return fail("displacement origin occupied; dedicated resolver pending",guid) end
                local stop=move(stackMembers[guid],target,origins[guid],"displacement");if stop then return stop end
                progress.displaced[guid]=true
                label="按最新进入顺序位移回原格"
            elseif d.result.special_building or influence(progress.current) then
                if spec.momentum_die~=nil or spec.momentum_path~=nil or spec.momentum_facing~=nil then return fail("momentum not allowed in special building or enemy influence zone") end
                progress.complete=true;progress.no_momentum_reason=d.result.special_building and "16.9.3.4" or nil;label="合法初始推进完成，无冲力"
            else
                if not progress.momentum_die then
                    local doc=api.table("anxxx.assault_advance")
                    if type(doc)~="table" or doc.status~="proofread" then return fail("proofread momentum chart required") end
                    local die=spec.momentum_die
                    if type(die)~="number" or die%1~=0 or die<1 or die>6 then return fail("momentum die required") end
                    local spaces
                    for _,row in ipairs(doc.rows) do
                        local x,y=tostring(row.dice):match("^(%d)%-(%d)$");if not x then x=tostring(row.dice):match("^(%d)$");y=x end
                        if x and die>=tonumber(x) and die<=tonumber(y) then spaces=row.result=="无推进" and 0 or tonumber(tostring(row.result):match("^推进(%d+)格$")) end
                    end
                    if spaces==nil then return fail("momentum table cell missing") end
                    progress.momentum_die=die;progress.momentum_spaces=spaces
                    local live=defenderStack();if not live then return fail("defender stack separated") end
                    if #live==0 and spaces>0 and spec.momentum_path~=nil then
                        if not list(spec.momentum_path) or #spec.momentum_path~=spaces then return fail("free-direction path must supply every remaining step") end
                        progress.free_path=copy(spec.momentum_path);progress.free_start=0
                    elseif spec.momentum_path~=nil then return fail("free direction only after all defenders removed") end
                    if spaces==0 then progress.complete=true end
                    label="锁定共同堆叠突击冲力骰"
                elseif spec.momentum_die~=nil and spec.momentum_die~=progress.momentum_die then return fail("momentum die already locked")
                elseif progress.momentum_steps>=progress.momentum_spaces then progress.complete=true;label="突击冲力完成"
                else
                    local live,total,targetNow=defenderStack();if not live then return fail("defender stack separated") end
                    local free=#live==0
                    if free and not progress.free_path then
                        local remain=progress.momentum_spaces-progress.momentum_steps
                        if not list(spec.momentum_path) or #spec.momentum_path~=remain then return fail("choose complete free-direction path after defender removal") end
                        progress.free_path=copy(spec.momentum_path);progress.free_start=progress.momentum_steps
                        label="锁定全灭后自由方向冲力路径"
                    else
                        if spec.momentum_path~=nil and (not free or not equal(spec.momentum_path,progress.free_path)) then return fail("momentum path already locked") end
                        local retreat=outcome.result.path
                        local nextHex=free and progress.free_path[progress.momentum_steps-progress.free_start+1]
                            or retreat and retreat.path[progress.momentum_steps+2]
                        if not nextHex then return fail("momentum path missing") end
                        local terminal=not free and nextHex==targetNow
                        local occupants=unitsAt(nextHex)
                        local stopReason
                        if terminal and total>1 then stopReason="13.1.4 活敌占格"
                        elseif terminal and #occupants~=1 then return fail("terminal momentum occupied by additional counters")
                        elseif not terminal and #occupants>0 then
                            for _,st in ipairs(occupants) do if st.side~=a.side then stopReason="13.1.4 活敌占格" end end
                            if not stopReason then
                                local combined=copy(units);for _,st in ipairs(occupants) do combined[#combined+1]=st end
                                local can,reason=verifyStack(combined,nextHex)
                                if can==nil then return fail("momentum destination unresolved",reason) end
                                if not can then stopReason=reason end
                            end
                        end
                        if stopReason then
                            progress.complete=true;progress.stop_reason=stopReason;label="冲力到达合法上限"
                        else
                            local visited=progress.visited or {[target]=true}
                            if visited[nextHex] then return fail("momentum path may not revisit a hex") end
                            local stop=move(retainedMembers,progress.current,nextHex,"momentum",spec.momentum_facing);if stop then return stop end
                            if not free then
                                local alive,liveTotal=defenderStack()
                                if not alive or liveTotal<=0 then return fail("momentum target strength changed") end
                                local casualtyStack={}
                                for _,entry in ipairs(alive) do
                                    local st=entry.st
                                    casualtyStack[#casualtyStack+1]={id=entry.guid,kind="infantry",strength=st.strength,base=st.base,echelon=st.echelon,morale=st.morale}
                                end
                                local alloc=api.casualty.allocate({event=id,cause="involuntary_move",losses=1,stack=casualtyStack})
                                if alloc.status~="ok" or alloc.applied~=1 then return fail("momentum casualty allocation unresolved",alloc) end
                                -- 17.1.2: one point from the top of the actual
                                -- retreating stack. Remove that counter before
                                -- the next step, even if the lower one survives.
                                for _,loss in ipairs(alloc.losses or {}) do
                                    local patch={guid=loss.id,strength=loss.strength_after}
                                    if patch.strength==0 then
                                        patch.assault_target=false
                                        progress.momentum_surrendered=progress.momentum_surrendered or {}
                                        progress.momentum_surrendered[loss.id]=true
                                        if liveTotal==1 then progress.defender_eliminated=true end
                                        table.insert(patches,1,patch)
                                    else patches[#patches+1]=patch end
                                end
                            end
                            progress.momentum_steps=progress.momentum_steps+1;progress.current=nextHex
                            visited[nextHex]=true;progress.visited=visited
                            if progress.momentum_steps>=progress.momentum_spaces or influence(nextHex) then progress.complete=true end
                            label=free and "落实全灭后自由方向冲力" or "落实共同堆叠冲力及单次守方损失"
                        end
                    end
                end
            end
        end
    end
    local result={status="ok",participants=copy(participants),origins=copy(origins),stack_members=copy(stackMembers),progress=progress}
    local receipt={kind=spec.sequence==0 and "assault_multi_advance_plan" or "assault_multi_advance_step",
        request=request,result=result,expected=expected,position_snapshot=copy(panel.adapter.positions),position_moves=moves,consumed_receipts=consumed}
    local action=panel.session.newAction({id=id,step=receipt.kind,side=a.side,options={{id="apply",label=label}},rule_commit=receipt,
        effects={units=patches,log=label.." "..spec.id}})
    local shown=panel:present(action);if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
function M.presentCleanup(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) then return fail("assault cleanup ID required") end
    local cleaned=panel.ruleReceipts[key(spec.id,"cleanup")]
    if cleaned then
        if panel:resolvePlayerSide(player,{})~=cleaned.request.side then return fail("wrong or unmapped assault player") end
        return {ok=true,duplicate=true}
    end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.stage~="cleanup" then return fail("assault cleanup not pending",status) end
    local d,a,b,err
    if status.terminal_fire then
        d=panel.ruleReceipts[key(spec.id,"declare")]
        a,b=panel:unitState(d.result.attacker),panel:unitState(d.result.defender)
    else
        d,a,b,err=declaration(panel,spec.id,api)
        if not d then return err end
    end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong or unmapped assault player") end
    local id=key(spec.id,"cleanup")
    local request={id=spec.id,side=a.side}
    local expected,patches={},{}
    if not a.removed then expected[d.result.attacker]=a;patches[#patches+1]={guid=d.result.attacker,in_assault=false} end
    if not b.removed then expected[d.result.defender]=b;patches[#patches+1]={guid=d.result.defender,assault_target=false} end
    if not status.multi_group and not status.multi_unit and type(d.result.defender_stack)=="table" then
        local outcome=panel.ruleReceipts[roundKey(spec.id,"outcome",phaseRound(panel,spec.id))] or panel.ruleReceipts[key(spec.id,"outcome")]
        local surrenderOrder=outcome and outcome.result.surrender_order or nil
        for _,guid in ipairs(d.result.defender_stack) do
            if guid~=d.result.defender then
                local st=panel:unitState(guid)
                local gone=false
                if type(surrenderOrder)=="table" then for _,member in ipairs(surrenderOrder) do if member==guid then gone=true end end end
                if gone then
                    if not st or not st.removed or st.strength~=0 or st.assault_target~=false then
                        return fail("special-building defender cleanup surrender not removed",guid)
                    end
                else
                    if not st or not ordinary(st,true) or st.side~=b.side or not assaultBound(panel,spec.id,guid,st) then
                        return fail("special-building defender cleanup participant changed",guid)
                    end
                    expected[guid]=st;patches[#patches+1]={guid=guid,assault_target=false}
                end
            end
        end
    end
    if status.multi_group then
        local specialMembers={}
        local groupPlan=panel.ruleReceipts[key(spec.id,"group-plan")]
        for _,g in ipairs(groupPlan and groupPlan.result.groups or {}) do
            if g.special_building then for _,guid in ipairs(g.defender or {}) do specialMembers[guid]=true end end
        end
        for _,role in ipairs({"attacker","defender"}) do
            for _,guid in ipairs(status.participants[role]) do
                if guid~=d.result.attacker and guid~=d.result.defender then
                    local st=panel:unitState(guid)
                    local outcome=panel.ruleReceipts[key(spec.id,"group-results-"..role)]
                    local surrendered=outcome and outcome.result.surrender_guids[guid]
                    local eliminated=outcome and outcome.result.eliminated_guids and outcome.result.eliminated_guids[guid]
                    local routed=outcome and outcome.result.routed_guids[guid]
                    if surrendered or eliminated or (st and st.removed and st.strength==0 and panel.ruleReceipts["eliminate-"..guid]) then
                        if not st or not st.removed or st.strength~=0 or panel.adapter.positions[guid]~=nil then return fail("group cleanup surrender not removed",guid) end
                    else
                        if not (ordinary(st,specialMembers[guid]==true) or (routed and st and st.state=="pgd" and st.formation=="pgd" and st.strength>0))
                            or panel.adapter.positions[guid]~=st.hex then return fail("group cleanup participant changed",guid) end
                        expected[guid]=st;patches[#patches+1]={guid=guid,[role=="attacker" and "in_assault" or "assault_target"]=false}
                    end
                end
            end
        end
    elseif status.multi_unit then
        local participants=status.participants
        if not participants or #participants.attacker<2 or #participants.attacker>3 then return fail("multi-round cleanup participants missing") end
        for _,guid in ipairs(participants.attacker) do
            if guid~=d.result.attacker then
                local st=panel:unitState(guid)
                local outcome=panel.ruleReceipts[roundKey(spec.id,"outcome",2)]
                local result=outcome and outcome.result or {}
                local staged=multiAdvanceProgress(panel,spec.id)
                local interrupted=staged and staged.progress.interrupted and staged.progress.interrupted[guid]
                if result.surrender_guids and result.surrender_guids[guid] or interrupted=="eliminated" then
                    if not st or not st.removed or st.strength~=0 then return fail("multi-round surrendered stack not removed",guid) end
                elseif result.eliminated_guids and result.eliminated_guids[guid] then
                    if not st or not st.removed or st.strength~=0 or st.points~=0 or st.in_assault~=false
                        or panel.adapter.positions[guid]~=nil then return fail("multi-round retreat-eliminated stack not removed",guid) end
                else
                    local routed=result.routed_guids and result.routed_guids[guid] or interrupted=="pgd"
                    local valid=ordinary(st) or (routed and st and st.state=="pgd" and st.formation=="pgd" and st.strength>0)
                    local staged=multiAdvanceProgress(panel,spec.id)
                    local positioned=staged and staged.progress.complete and panel.adapter.positions[guid]==st.hex or bound(panel,guid,st)
                    if not valid or not positioned or st.in_assault~=true or st.side~=a.side then return fail("multi-round cleanup stack changed",guid) end
                    expected[guid]=st;patches[#patches+1]={guid=guid,in_assault=false}
                end
            end
        end
    end
    local receipt={kind="assault_cleanup",request=request,result={status="ok",round=status.round},expected=expected}
    local action=panel.session.newAction({id=id,step="assault_cleanup",side=a.side,options={{id="apply",label="清理突击及目标标记"}},
        rule_commit=receipt,effects={units=patches,
        log="突击完成 "..spec.id}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,panel=shown}
end
return M
