-- 16 章：普通相邻步兵突击。界面只收集选择，结算、写回和撤销仍走 assault_flow。
local M={}
local function fail(reason) return {ok=false,reason=reason} end
local function refresh(p)
    return {ok=true,panel=p:showPhase()}
end
local function receipt(p,d,step)
    return p.ruleReceipts["assault-"..#d.id..":"..d.id..":"..step]
end

-- 旧桌把四种实体签也记进 positions，突击会将它们误认为身份不明的部队。
-- 只识别完整签名且没有单位记录的物件，未知物件仍由规则层拦截。
local function isSign(p,g,o)
    if not p.chitFlow or p.units[g] or p.adapter.ruleUnits[g] then return false end
    local ok,name=pcall(function() return o.getName() end)
    if ok then
        for _,pair in ipairs(p.chitFlow.NAME_TO_SIGN or {}) do
            if name==pair[1] then return true end
        end
    end
    return false
end
local function clearOldSigns(p)
    local a=p.adapter
    local changed=false
    for g in pairs(a.positions) do
        if not p.units[g] and a.runtime and a.runtime.getObject then
            local ok,obj=pcall(a.runtime.getObject,g)
            if ok and obj and isSign(p,g,obj) then
                a.positions[g]=nil
                changed=true
            end
        end
    end
    if changed then a:rebuildStacks() end
end

function M.object(p,key,color,obj)
    local a=p.adapter
    if not a or not obj then return end
    local g,o=a:_object(obj)
    if not g then return end
    if isSign(p,g,o) then return {ok=true} end
    local d=p.assaultDesk
    local picks=p.assaultPicks or {}
    if key=="onObjectDropped" and picks[g] then
        local hex=picks[g]
        picks[g]=nil
        if not a:_placeObject(g,hex) then
            p:_broadcast("突击指定后未能复位，请核对 "..hex)
            return fail("restore failed")
        end
        return {ok=true}
    end
    if not d or p.current or receipt(p,d,"declare") or not a.positions[g] then return end
    if key=="onObjectDropped" or picks[g] then return {ok=true} end
    p.assaultPicks=picks
    picks[g]=a.positions[g]
    if p:resolvePlayerSide(color,{})~=d.side then return fail("只有发起方可以指定") end
    local u=p:unitState(g)
    if not u or u.arm~="infantry" or u.removed then return fail("请选择在场步兵") end
    if u.side==d.side then
        d.attacker=g
        d.defender=nil
    elseif d.attacker then
        d.defender=g
    else return fail("请先拿起己方步兵") end
    d.note=nil
    return refresh(p)
end

local steps={
    approach="接近检定",resistance="抵抗检定",
    ["fire-attacker"]="攻方射击",["fire-defender"]="守方射击",
    exchange="同时结算射击",melee="近战检定",
    commit_reserves_attacker="攻方放弃预备队",commit_reserves_defender="守方放弃预备队",
    apply_results="落实近战结果",post_advance="确认推进",cleanup="清理突击"
}
local function nextStep(p,d)
    if not receipt(p,d,"declare") then return "select",d.side,1 end
    local status=p.assaultApi.assaultStatus(d.id)
    if not status.ok then return "blocked",d.side,1,status.reason end
    local step,r=status.stage,status.round or 1
    local prefix=r==2 and "r2-" or ""
    local function got(k) return receipt(p,d,prefix..k) end
    if status.multi_unit or status.reserve_reaction then return "blocked",d.side,r,"需先处理多组或预备队反应" end
    if step=="fire_exchange" then
        if not got("fire-roll-attacker") then step="fire-attacker"
        elseif not got("fire-roll-defender") then step="fire-defender"
        else step="exchange" end
    end
    local code=got("melee") and got("melee").result.code
    local defending=step=="resistance" or step=="fire-defender" or step=="commit_reserves_defender"
        or (step=="apply_results" and code and code:sub(1,1)=="D")
    local u=p:unitState(defending and d.defender or d.attacker)
    return step,u and u.side or d.side,r,code
end
local function command(d,step,r)
    return "assault|"..d.id.."|"..r.."|"..step.."|"..(d.rev or 0).."|"
end
function M.screen(p)
    local d=p.assaultDesk
    local step,side,r,info=nextStep(p,d)
    if step=="complete" then p.assaultDesk=nil;return end
    local buttons,notes={},{}
    local function button(k,label)
        buttons[#buttons+1]={value=command(d,step,r)..k,label=label}
    end
    local function name(g)
        local u=g and p:unitState(g)
        return u and tostring(u.hex) or "未选"
    end
    if step=="select" then
        notes[1]="依次拿放己方步兵、相邻敌步兵。仅限单枚、同高平地、双方正面。"
        notes[2]="确认无将领、无额外修正。视线与地形由玩家核对。"
        if d.defender then button("go","确认普通正面突击") end
        button("cancel","取消指定")
    else
        notes[1]="第 "..r.." 轮 · "..(steps[step] or step)..(info and (" · "..info) or "")
        if d.options then
            for _,h in ipairs(d.options) do button("to:"..h,"退至 "..h) end
            button("reset","重选退路")
        elseif steps[step] then
            if step=="apply_results" then notes[2]="原始格边标注。核对无骚扰后逐格选退路。"
            elseif step=="post_advance" then notes[2]="原始格边标注。请确认无冲锋区干预。"
            elseif step:match("^commit_reserves") then notes[2]="如需投入预备队，请暂停。此处只支持主动放弃。" end
            button("go",steps[step])
        else notes[2]="当前组合暂不支持，请保留局面。" end
        button("undo","撤销上一步")
    end
    if d.note then notes[#notes+1]=d.note end
    return {kind="status",actionId="turn",title="普通突击 · 等待"..(p:_sideName(side) or side),
        text="攻 "..name(d.attacker).." → 守 "..name(d.defender),side=side,
        buttons=buttons,notes=notes,panel_height=240+48*#buttons}
end

local function run(p,d,player,step,r,side)
    local api=p.assaultApi
    local s={id=d.id,round=r,context_reviewed=true,evidence="玩家确认相邻单枚步兵正面同高平地，无将领及额外修正"}
    if step=="select" then
        local a,b=p:unitState(d.attacker),p:unitState(d.defender)
        if not a or not b or not p.adapter.coords.adjacent(a.hex,b.hex,p.adapter.grid) then return fail("请指定相邻步兵") end
        s.attacker,s.defender=d.attacker,d.defender
        return api.presentAssaultDeclaration(player,s)
    end
    -- 未成功呈现的投骰也必须随桌面保存。同一轮同一步重试只使用第一次结果。
    d.rolls=d.rolls or {}
    local key=r..":"..step
    local function single()
        local k=key..":single"
        if not d.rolls[k] then d.rolls[k]=math.random(1,6) end
        return d.rolls[k]
    end
    local function roll()
        if d.rolls[key] then return d.rolls[key] end
        local x,y=p:_fireRollDice({id=d.id,round=r,step=step})
        if x then d.rolls[key]=x*10+y end
        return d.rolls[key]
    end
    if step=="approach" or step=="resistance" then
        s.step,s.general_morale_modifier=step,0
        s.frontal_contact_confirmed,s.target_higher_terrain,s.target_facing=true,false,"front"
        s.dice=roll()
        if step=="resistance" then s.resistance_die=single() end
        return api.presentAssaultCheck(player,s)
    elseif step=="fire-attacker" or step=="fire-defender" then
        if not api.assaultFlow.canExchangeFire(p:unitState(d.attacker),p:unitState(d.defender)) then
            return fail("仅良好或混乱的单位可以交换射击，已停止，未掷骰")
        end
        s.role,s.fire,s.dice=step:sub(6),true,roll()
        return api.presentAssaultFireRoll(player,s)
    elseif step=="exchange" then
        s.additional_dice_shift=0
        return api.presentAssaultFireExchange(player,s)
    elseif step=="melee" then
        s.commander_dice_modifier,s.dice=0,roll()
        return api.presentAssaultMelee(player,s)
    elseif step=="commit_reserves_attacker" or step=="commit_reserves_defender" then
        s.role,s.decline=step:match("reserves_(.+)"),true
        return api.presentAssaultReserveDecline(player,s)
    elseif step=="apply_results" or step=="post_advance" then
        local map=api.ensureTitleMap("raw")
        if not map then return fail("缺少地图") end
        s.map=map
        s.evidence=s.evidence.."，按地图原始格边标注"
        s.zones=api.boardZones(p.adapter,side,map)
        if step=="post_advance" then
            s.charge_zone_clear=true
            local result=api.presentAssaultAdvance(player,s)
            if result.reason=="momentum die required" then
                s.momentum_die=single()
                return api.presentAssaultAdvance(player,s)
            end
            return result
        end
        s.choices,s.harassment_clear=d.choices or {},true
        return api.presentAssaultResult(player,s)
    elseif step=="cleanup" then return api.presentAssaultCleanup(player,s) end
    return fail("不支持该步骤")
end

function M.click(p,player,value)
    if p.current or not p.turnState or p.turnState.phase~="assault" or p.turnState.setup or p.turnState.ended or p.chitState then
        return fail("当前不能操作突击")
    end
    local side=p:resolvePlayerSide(player,{})
    if not side then return fail("请先选择阵营") end
    local d=p.assaultDesk
    if not d then
        if value~="assault|open" then return fail("突击已结束") end
        clearOldSigns(p)
        p:_log("assault.open",{side=side})
        p.assaultDesk={side=side,id="desk-"..p.seq}
        return refresh(p)
    end
    local step,owner,r=nextStep(p,d)
    if owner~=side then return fail("等待另一方操作") end
    local prefix=command(d,step,r)
    if value:sub(1,#prefix)~=prefix then return fail("突击步骤已改变") end
    local cmd=value:sub(#prefix+1)
    if cmd=="cancel" and step=="select" then p.assaultDesk=nil;return refresh(p) end
    if cmd=="undo" and step~="select" then
        d.options,d.choices,d.note=nil,nil,nil
        return p:undoLast()
    end
    if cmd=="reset" and d.options then
        d.options,d.choices=nil,nil
        d.rev=(d.rev or 0)+1
        return refresh(p)
    end
    if d.options then
        local picked
        for _,h in ipairs(d.options) do if cmd=="to:"..h then picked=h end end
        if not picked then return fail("请选择合法退路") end
        d.choices[#d.choices+1]=picked
        d.options=nil
    elseif cmd~="go" or (step=="select" and not d.defender) then return fail("尚未完成指定") end
    d.note=nil
    local result=run(p,d,player,step,r,side)
    if result.ok then d.options,d.choices=nil,nil;return result end
    local detail=result.detail
    if step=="apply_results" and type(detail)=="table" and detail.options and #detail.options>0 then
        d.choices,d.options={},{}
        for i=2,#detail.path do table.insert(d.choices,detail.path[i]) end
        for _,o in ipairs(detail.options) do table.insert(d.options,o.next_hex) end
        d.rev=(d.rev or 0)+1
        return refresh(p)
    end
    d.choices=nil
    local die=d.rolls and d.rolls[r..":"..step]
    d.note=(die and ("骰点 "..die.." 已锁定 · ") or "")..tostring(result.reason)
    if type(detail)=="table" and detail.reason then d.note=d.note.." · "..tostring(detail.reason) end
    refresh(p)
    return result
end
return M
