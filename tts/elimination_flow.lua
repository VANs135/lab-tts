-- Zero-strength physical counters are moved off-board by their side, checked
-- against the calibrated grid, then retired without destroying the object.
local M={}
local function fail(reason) return {ok=false,reason=reason} end
local function equal(a,b)
    if type(a)~=type(b) then return false end
    if type(a)~="table" then return a==b end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
function M.present(panel,player,guid)
    if not panel or not panel.sharedRuleUnits or not panel.adapter then return fail("shared adapter required") end
    if type(guid)~="string" or guid=="" or guid:find("|",1,true) then return fail("counter GUID required") end
    local st=panel:unitState(guid)
    if not st or panel:resolvePlayerSide(player,{})~=st.side then return fail("wrong or unmapped elimination player") end
    local id="eliminate-"..guid
    if panel.ruleReceipts[id] then return {ok=true,duplicate=true} end
    local current=panel.current and panel.current.action
    if current and current.id==id and current.rule_commit then return {ok=true,duplicate=true,action_id=id} end
    if panel.pendingWriteback then return fail("panel writeback pending") end
    local checked=panel.adapter:checkElimination(guid)
    if not checked.ok then return checked end
    local batch=panel.fireBatch
    if batch and (batch.stage=="open" or batch.stage=="presented") then return fail("fire losses not yet applied") end
    local fireId
    if batch and batch.stage=="applied" and batch.expected[guid] then
        if not batch.postExpected or not equal(batch.postExpected[guid],st) then return fail("post fire snapshot changed") end
        fireId=batch.id
    end
    local action=panel.session.newAction({id=id,step="elimination",side=st.side,
        options={{id="apply",label="确认移除零兵力算子（不销毁实体）"}},
        rule_commit={kind="elimination",guid=guid,fire_batch_id=fireId,expected={[guid]=st}},
        effects={units={{guid=guid,removed=true}},log="零兵力算子移除 "..guid}})
    local shown=panel:present(action)
    if not shown.ok then return shown end
    return {ok=true,action_id=id,panel=shown}
end
return M
