-- Ordinary single-counter infantry assault declaration and first-round
-- approach/resistance through the real core state machine. Later unresolved
-- stages remain explicit pending choices; no fake successful adapters.
local M={}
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
local function fail(reason,detail)return {ok=false,reason=reason,detail=detail}end
local function token(v)return type(v)=="string" and v~="" and not v:find("|",1,true)end
local function key(id,step)return "assault-"..#id..":"..id..":"..step end
local function bound(panel,guid,st)
    if not panel.adapter or panel.adapter.positions[guid]~=st.hex then return false end
    for other,hex in pairs(panel.adapter.positions) do if other~=guid and hex==st.hex then return false end end
    return true
end
local function ordinary(st)
    return st and (st.arm or st.kind)=="infantry" and (st.formation=="line" or st.formation=="column")
        and (st.echelon=="battalion" or st.echelon=="regiment") and not st.multi_hex and not st.removed
        and type(st.strength)=="number" and st.strength>0 and st.points==st.strength
        and (st.state=="good" or st.state=="disorder") and st.morale~=nil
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
function M.declare(api,panel,player,spec)
    if not panel or not panel.sharedRuleUnits or type(spec)~="table" or not token(spec.id) or not token(spec.attacker)
        or not token(spec.defender) or spec.context_reviewed~=true or not token(spec.evidence) then
        return fail("reviewed assault declaration required")
    end
    local attacker,defender=panel:unitState(spec.attacker),panel:unitState(spec.defender)
    if not attacker or not defender or attacker.side==defender.side or panel:resolvePlayerSide(player,{})~=attacker.side then
        return fail("wrong or unmapped assault player")
    end
    local request={id=spec.id,attacker=spec.attacker,defender=spec.defender,context_reviewed=true,evidence=spec.evidence}
    local id=key(spec.id,"declare")
    local duplicate=existing(panel,id,request,attacker.side,player)
    if duplicate then return duplicate end
    if not ordinary(attacker) or not ordinary(defender) or attacker.state~="good" or defender.state~="good"
        or not bound(panel,spec.attacker,attacker) or not bound(panel,spec.defender,defender)
        or attacker.in_assault~=false or attacker.assault_target~=false or defender.in_assault~=false or defender.assault_target~=false then
        return fail("ordinary single-counter assault state required")
    end
    local nearest
    for guid,hex in pairs(panel.adapter.positions) do
        local st=panel:unitState(guid)
        if not st or not token(st.side) then return fail("complete board combat identities required",guid) end
        local arm=st.arm or st.kind
        if st.side~=attacker.side and (arm=="infantry" or arm=="cavalry" or arm=="artillery") and not st.removed then
            if type(st.strength)~="number" then return fail("enemy strength missing",guid) end
            if st.strength>0 then
                local route=panel.adapter.coords.route(attacker.hex,hex,panel.adapter.grid)
                if not route.ok or route.steps<1 then return fail("approach distance unresolved",guid) end
                nearest=not nearest and route.steps or math.min(nearest,route.steps)
            end
        end
    end
    if not nearest or nearest>6 then return fail("ordinary approach distance outside 1–6") end
    local result={status="declared",assault_id=spec.id,attacker=spec.attacker,defender=spec.defender,
        target_hex=defender.hex,approach_distance=nearest}
    local receipt={kind="assault_declare",request=request,result=result,
        expected={[spec.attacker]=attacker,[spec.defender]=defender}}
    local action=panel.session.newAction({id=id,step="assault_declare",side=attacker.side,
        options={{id="apply",label="宣告突击及接近距离 "..nearest}},rule_commit=receipt,
        effects={units={{guid=spec.attacker,in_assault=true},{guid=spec.defender,assault_target=true}},
            log="突击宣告 "..spec.id.." 接近距离 "..nearest}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local function declaration(panel,id)
    local d=panel.ruleReceipts[key(id,"declare")]
    if not d then return nil,nil,nil,fail("confirmed assault declaration required") end
    local a,b=panel:unitState(d.result.attacker),panel:unitState(d.result.defender)
    if not ordinary(a) or not ordinary(b) or not a.in_assault or not b.assault_target
        or not bound(panel,d.result.attacker,a) or not bound(panel,d.result.defender,b) or b.hex~=d.result.target_hex then
        return nil,nil,nil,fail("assault contact changed; special resolver required")
    end
    return d,a,b
end
local function pendingChoice(name)
    return {status="pending",reason=name.."_pending",pending_choice={decision_id=name,options={}}}
end
function M.status(api,panel,id)
    if not panel or not token(id) then return fail("assault ID required") end
    local d,a,b,err=declaration(panel,id)
    if not d then return err end
    local approach=panel.ruleReceipts[key(id,"approach")]
    local resistance=panel.ruleReceipts[key(id,"resistance")]
    local exchange=panel.ruleReceipts[key(id,"fire-exchange")]
    local melee=panel.ruleReceipts[key(id,"melee")]
    local latest=melee or exchange or resistance or approach
    if latest then
        for guid,st in pairs(latest.postExpected or latest.expected) do
            if not equal(panel:unitState(guid),st) then return fail("assault check snapshot changed",guid) end
        end
    end
    local route=panel.adapter.coords.route(a.hex,b.hex,panel.adapter.grid)
    local deps={
        declare=function()return {status="ok",distance=d.result.approach_distance}end,
        auto_advance=function()if route.ok and route.steps==1 then return {status="ok",contact=true} end return pendingChoice("approach_movement") end,
        pre_assault_retreat=function()return {status="ok",formed_single_infantry_not_eligible=true}end,
        approach=function()return approach and copy(approach.result.checked) or pendingChoice("approach") end,
        resistance=function()return resistance and copy(resistance.result.checked) or pendingChoice("resistance") end,
        fire_exchange=function()return exchange and copy(exchange.result.exchange) or pendingChoice("fire_exchange")end,
        melee=function()return melee and copy(melee.result.core) or pendingChoice("melee")end,
        commit_reserves=function()return pendingChoice("commit_reserves")end,
        apply_results=function()return pendingChoice("apply_results")end,
        post_advance=function()return pendingChoice("post_advance")end,
        cleanup=function()return pendingChoice("cleanup")end
    }
    local made=api.assault.new(deps,{id=id,target_hex=b.hex,attacker={a},defender={b}})
    if made.status~="ok" then return fail("assault state machine unavailable",made) end
    local resolved=api.assault.resolve(made.assault)
    if resolved.status~="pending" then return fail("assault state machine blocked",resolved.reason) end
    return {ok=true,assault_id=id,round=made.assault.round,stage=resolved.pending_choice.decision_id,
        approach_distance=d.result.approach_distance,history=copy(resolved.history or made.assault.history),
        melee_modifier=made.assault.modifiers.melee,defensive_shift=resistance and resistance.result.defensive_shift or nil}
end
local function elite(st)
    return st.morale==11 or st.morale==12 or st.morale==13 or st.morale=="-" or st.morale=="~"
end
function M.presentCheck(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or (spec.step~="approach" and spec.step~="resistance")
        or spec.context_reviewed~=true or not token(spec.evidence) or type(spec.general_morale_modifier)~="number"
        or spec.general_morale_modifier%1~=0 then return fail("reviewed assault check inputs required") end
    local d,a,b,err=declaration(panel,spec.id)
    if not d then return err end
    local attackerCheck=spec.step=="approach"
    local st=attackerCheck and a or b
    local guid=attackerCheck and d.result.attacker or d.result.defender
    if panel:resolvePlayerSide(player,{})~=st.side then return fail("wrong or unmapped assault player") end
    local request={id=spec.id,step=spec.step,dice=spec.dice,context_reviewed=true,evidence=spec.evidence,
        general_morale_modifier=spec.general_morale_modifier,target_higher_terrain=spec.target_higher_terrain,
        frontal_contact_confirmed=spec.frontal_contact_confirmed,target_facing=spec.target_facing,resistance_die=spec.resistance_die}
    local id=key(spec.id,spec.step)
    local duplicate=existing(panel,id,request,st.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.stage~=spec.step then return fail("assault check order or contact pending",status) end
    if st.state~="good" then return fail("disordered approach or resistance requires retreat resolver") end
    local mods={round=1,elite=elite(st),general_morale_modifier=spec.general_morale_modifier}
    local suppress=false
    if attackerCheck then
        if spec.frontal_contact_confirmed~=true or type(spec.target_higher_terrain)~="boolean"
            or not token(st.assault_style) then return fail("attacker contact terrain and army style required") end
        mods.distance=d.result.approach_distance;mods.army_style=st.assault_style
        mods.british_prussian_column=a.formation=="column" and (st.assault_style=="british" or st.assault_style=="prussian")
        mods.target_higher_terrain=spec.target_higher_terrain
        mods.target_infantry_lt2_no_artillery_assault_strength_ge4=b.strength<2 and a.strength>=4
        mods.target_infantry_ge4_assault_strength_lt2=b.strength>=4 and a.strength<2
    else
        if spec.target_facing~="front" and spec.target_facing~="flank" and spec.target_facing~="rear" then return fail("defender relative facing required") end
        mods.target_infantry_lt2_no_artillery_assault_strength_gt4=b.strength<2 and a.strength>4
        mods.target_infantry_ge4_assault_strength_lt2=b.strength>=4 and a.strength<2
        mods.target_not_line_or_kgl_huzzah=b.formation~="line"
        mods.target_flank_assault=spec.target_facing=="flank";mods.target_rear_assault=spec.target_facing=="rear"
        mods.assaulting_hexes=1;mods.defending_hexes=1
        local prior=panel.ruleReceipts[key(spec.id,"approach")]
        suppress=not prior.result.passed
    end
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
        fire_multiplier=pass and 2 or 1}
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
function M.presentFireRoll(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or type(spec.fire)~="boolean"
        or (spec.role~="attacker" and spec.role~="defender") then return fail("assault fire roll data required") end
    local d,a,b,err=declaration(panel,spec.id)
    if not d then return err end
    local shooter=spec.role=="attacker" and a or b
    local id=key(spec.id,"fire-roll-"..spec.role)
    if panel:resolvePlayerSide(player,{})~=shooter.side then return fail("wrong or unmapped assault firing player") end
    local duplicate=existing(panel,id,{id=spec.id,role=spec.role,fire=spec.fire,dice=spec.dice},shooter.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.stage~="fire_exchange" then return fail("assault fire exchange not pending") end
    if a.state~="good" or b.state~="good" then return fail("disorder fire defense/value adapter required") end
    local resistance=panel.ruleReceipts[key(spec.id,"resistance")]
    local eligible=spec.role=="attacker" or resistance.request.target_facing=="front"
    if eligible~=spec.fire then return fail("assault fire eligibility mismatch") end
    if spec.fire then
        local die=spec.dice
        if type(die)~="number" or die%1~=0 or die<11 or die>66 or die%10<1 or die%10>6 then return fail("ordered assault fire dice required") end
    elseif spec.dice~=nil then return fail("ineligible assault shooter cannot roll") end
    local result={status="recorded",role=spec.role,fire=spec.fire,dice=spec.dice}
    local request={id=spec.id,role=spec.role,fire=spec.fire,dice=spec.dice}
    local receipt={kind="assault_fire_roll",request=request,result=result,expected={[d.result.attacker]=a,[d.result.defender]=b}}
    local action=panel.session.newAction({id=id,step="assault_fire_roll",side=shooter.side,
        options={{id="apply",label=spec.fire and "记录本方火力骰点" or "确认无正面防御火力"}},
        rule_commit=receipt,effects={log="突击 "..spec.id.." "..spec.role.." 火力 "..tostring(spec.dice or "不具资格")}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,result=copy(result),panel=shown}
end
local function combatUnit(guid,st,role)
    if type(st.printed_fire)~="number" or st.printed_fire<=0 or type(st.printed_melee)~="number" or st.printed_melee<=0
        or type(st.base)~="number" or st.base<st.strength then return nil end
    return {id=guid,kind="infantry",side=role,hex=st.hex,formation=st.formation,facing="front",arc={"front"},direction="front",
        fire_row=guid,strength=st.strength,base=st.base,echelon=st.echelon,morale=st.morale,state=st.state,
        fire=st.printed_fire,melee=st.printed_melee,first_fire_used=st.first_fire_used,in_assault=true,
        deployed_hexes=1,participating_hexes=1}
end
function M.presentExchange(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true
        or not token(spec.evidence) or spec.additional_dice_shift~=0 then return fail("reviewed ordinary assault fire context required") end
    local d,a,b,err=declaration(panel,spec.id)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong or unmapped assault player") end
    local id=key(spec.id,"fire-exchange")
    local request={id=spec.id,context_reviewed=true,evidence=spec.evidence,additional_dice_shift=0}
    local duplicate=existing(panel,id,request,a.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.stage~="fire_exchange" or a.state~="good" or b.state~="good" then return fail("ordinary assault fire exchange not pending") end
    local rolls={attacker=panel.ruleReceipts[key(spec.id,"fire-roll-attacker")],defender=panel.ruleReceipts[key(spec.id,"fire-roll-defender")]}
    local expected={[d.result.attacker]=a,[d.result.defender]=b}
    for _,role in ipairs({"attacker","defender"}) do
        if not rolls[role] or not equal(rolls[role].postExpected or rolls[role].expected,expected) then return fail("both unchanged assault fire roll receipts required") end
    end
    local ft=api.title_fire_tables
    local combat,defense=ft.combat(api.table("anxxx.fire_combat")),ft.defense(api.table("moscowa.fire_defense"))
    local density=ft.density(api.table("anxxx.fire_roll_mods"),math.max(a.strength,b.strength))
    if not combat.ok or not defense.ok or not density.ok then return fail("proofread ordinary assault tables missing") end
    if a.strength>9 or b.strength>9 then return fail("dense assault requires special fire defense") end
    local map=spec.map or api.newTitleMap()
    if not map or type(map.terrain)~="function" then return fail("assault map unavailable") end
    local resistance=panel.ruleReceipts[key(spec.id,"resistance")]
    local approach=panel.ruleReceipts[key(spec.id,"approach")]
    local sides={{role="attacker",guid=d.result.attacker,state=a,facing="front",check=approach.result},
        {role="defender",guid=d.result.defender,state=b,facing=resistance.request.target_facing,check=resistance.result}}
    local values={id="proofread-assault-values",version="proofread",rows={}}
    local shooters,targets,attacks,live={},{},{},{}
    for index,side in ipairs(sides) do
        local st=side.state
        local terrain=map.terrain(st.hex)
        local row=defense.rows["infantry|"..st.formation]
        if type(terrain)~="table" or type(terrain.terrain)~="string" or (terrain.sub~=nil and terrain.sub~="") or not row
            or not row.cells[terrain.terrain.."|"..side.facing] then return fail("ordinary assault terrain defense missing") end
        local unit=combatUnit(side.guid,st,side.role)
        if not unit then return fail("printed assault combat values required",side.guid) end
        live[index]=unit
        targets[#targets+1]={hex=st.hex,side=side.role,personnel={"infantry"},formation=st.formation,
            terrain=terrain.terrain,facing=side.facing,strength=st.strength,stack={unit}}
        if rolls[side.role].result.fire then
            local v=ft.fireValue(api.table("moscowa.fire_effect"),api.table("anxxx.fire_value"),st)
            if not v.ok then return v end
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
                target_kind="infantry",target_band="short",event_id=id.."|"..side.role,rule="16.1.1"}
        end
    end
    local exchange=api.assaultCombat.fireExchange({phase_id=id,shooters=shooters,targets=targets,attacks=attacks,
        inject={fire_value=values,fire_defense=defense,density=density,fire_table=combat}})
    if exchange.status~="ok" or type(exchange.strength_ledger)~="table" or #(exchange.casualty_detail.unallocated or {})>0 then
        return fail("assault fire exchange unresolved",exchange)
    end
    local patches={}
    local after={}
    for index,side in ipairs(sides) do
        local n=exchange.strength_ledger[side.state.hex] and exchange.strength_ledger[side.state.hex][side.guid] or side.state.strength
        if type(n)~="number" or n<0 or n>side.state.strength then return fail("assault fire ledger invalid") end
        local patch={guid=side.guid,strength=n}
        if rolls[side.role].result.fire then patch.first_fire_used=true end
        patches[#patches+1]=patch
        -- The combat module updates derived values on its copied targets.
        -- For subsequent melee preserve the original printed values, so
        -- casualty.derive is not applied twice to an already-scaled figure.
        after[index]=combatUnit(side.guid,side.state,side.role)
        after[index].strength=n
    end
    exchange.melee_groups={{id="ordinary",attacker={after[1]},defender={after[2]},
        attacker_context={target_direction=resistance.request.target_facing},target_hex=b.hex}}
    -- 16.1.1 3b: assault fire casualties do not generate morale checks for
    -- participants. Keep the underlying core events as evidence, not tasks.
    local result={status="ok",exchange=exchange,casualty_morale_suppressed="16.1.1 3b",
        attacker_losses=exchange.attacker_losses,defender_losses=exchange.defender_losses}
    local receipt={kind="assault_fire_exchange",request=request,result=result,expected=expected}
    local action=panel.session.newAction({id=id,step="assault_fire_exchange",side=a.side,
        options={{id="apply",label="同时落实攻防火力伤亡"}},
        rule_commit=receipt,effects={units=patches,log="突击 "..spec.id.." 双方同时火力伤亡"})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,result=copy(result),action_id=id,panel=shown}
end
function M.presentMelee(api,panel,player,spec)
    if not panel or type(spec)~="table" or not token(spec.id) or spec.context_reviewed~=true or not token(spec.evidence)
        or type(spec.commander_dice_modifier)~="number" or spec.commander_dice_modifier%1~=0 then
        return fail("reviewed ordinary assault melee context required")
    end
    local d,a,b,err=declaration(panel,spec.id)
    if not d then return err end
    if panel:resolvePlayerSide(player,{})~=a.side then return fail("wrong or unmapped assault melee player") end
    local id=key(spec.id,"melee")
    local request={id=spec.id,dice=spec.dice,context_reviewed=true,evidence=spec.evidence,commander_dice_modifier=spec.commander_dice_modifier}
    local duplicate=existing(panel,id,request,a.side,player)
    if duplicate then return duplicate end
    local status=M.status(api,panel,spec.id)
    if not status.ok or status.stage~="melee" then return fail("assault melee not pending",status) end
    local exchange=panel.ruleReceipts[key(spec.id,"fire-exchange")]
    local group=exchange.result.exchange.melee_groups[1]
    local resolved=api.assaultCombat.meleeForAssault({use_fire_fight=false},copy(group),{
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
return M
