-- 统一动作状态机、子反应挂起/恢复、幂等、读档与整条撤销（Issue #19）。
local action = dofile("core/an_xxx/engine/action.lua")

local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[deepcopy(k)] = deepcopy(val) end
    return out
end

local function makeState()
    return {
        units = {
            inf1 = { id = "inf1", hex = "h1", points = 4, ammo = 2, mp = 4 },
            cav1 = { id = "cav1", hex = "h2", points = 3, ammo = 0, mp = 6 }
        },
        markers = {},
        log = {},
        phase = "movement"
    }
end

local function baseSpec(id, kind)
    return {
        id = id, kind = kind, player = "FR", participants = { "inf1" },
        target = "h2", path = { "h1", "h2" }, time = { turn = 1, phase = "movement" },
        rules_version = "v1", snapshot = { label = "snap" }
    }
end

local counters = { precheck = 0, apply = 0, fire_apply = 0, nested_apply = 0, after = 0 }
local hooks = {}
hooks.assault = {
    precheck = function(ctx)
        counters.precheck = counters.precheck + 1
        if ctx.getSupplied("route") == nil then
            return { missing = { { key = "route", label = "路线补录" } } }
        end
        return { ok = true }
    end,
    reactions = function(ctx)
        return {
            { id = "fire1", type = "opportunity_fire", side = "RU", label = "俄军机会射击",
              kind = "reaction_fire", action = { participants = { "cav1" } } }
        }
    end,
    afterReaction = function(ctx, child)
        counters.after = counters.after + 1
        assert(child.kind == "done" and child.reaction == true)
        -- 回到父动作前重新读取局面：子动作已把 inf1 推到 h3。
        assert(ctx.state.units.inf1.hex == "h3", "parent must re-read refreshed state")
        return { next_step = "reactions" }
    end,
    apply = function(ctx)
        counters.apply = counters.apply + 1
        local r = ctx.roll("combat", 3, 4)
        local a = ctx.spendAmmo("shot", 1, "inf1")
        assert(r.ok and a.ok)
        ctx.apply({
            logs = { { type = "assault_resolved", roll = r.raw } },
            casualties = { { unit = "inf1", hits = 1 } },
            markers = { { unit = "inf1", id = "assaulted" } },
            costs = { { unit = "inf1", mp = 1 } }
        })
        return { ok = true, result = { roll = r.raw, ammo_spent = a.spent } }
    end
}
hooks.reaction_fire = {
    precheck = function() return { ok = true } end,
    reactions = function()
        -- 子动作自身的必做且唯一的反应：不提供放弃权，自动插入。
        return {
            { id = "nested1", type = "opportunity_charge", side = "RU", required = true,
              kind = "nested_move", action = { participants = { "inf1" }, target = "h3", path = { "h3" } } }
        }
    end,
    apply = function(ctx)
        counters.fire_apply = counters.fire_apply + 1
        ctx.apply({ logs = { { type = "fire_resolved" } }, markers = { { unit = "cav1", id = "fired" } } })
        return { ok = true, result = { fire = true } }
    end
}
hooks.nested_move = {
    precheck = function() return { ok = true } end,
    apply = function(ctx)
        counters.nested_apply = counters.nested_apply + 1
        ctx.apply({
            units = { inf1 = { hex = "h3" } },
            logs = { { type = "nested_move" } },
            markers = { { unit = "inf1", id = "nested" } }
        })
        return { ok = true, result = { moved = true } }
    end
}

local state = makeState()
local initial = deepcopy(state)
local session = action.newSession(state, hooks)
local r1 = action.start(session, baseSpec("A1", "assault"))
assert(r1.kind == "missing" and r1.status == "missing")
assert(#r1.missing == 1 and r1.missing[1].key == "route")
assert(#state.log == 0 and state.units.inf1.hex == "h1")
local r2 = action.supply(session, "route", { "h2" })
assert(r2.kind == "choice" and r2.step == "reaction" and r2.side == "RU")
assert(#r2.options == 2 and r2.options[1].id == "fire1" and r2.options[2].id == "decline")
assert(#state.log == 0, "state must stay untouched while suspended")

-- 读档后回到同一待决选择。
local saved = action.save(session)
local loadState = deepcopy(state)
local session2 = action.load(saved, loadState, hooks)
local pending2 = action.result(session2.active)
assert(pending2.kind == "choice" and pending2.options[1].id == "fire1")
assert(action.choose(session2, "fire1", "FR").reason == "wrong_answering_side")
assert(action.choose(session2, "nope", "RU").reason == "unknown_option:nope")

local done = action.choose(session2, "fire1", "RU")
assert(done.ok and done.kind == "done" and done.duplicate == false)
assert(done.result.roll == 34 and done.result.ammo_spent == 1)
assert(done.notices and done.notices[1].type == "auto_reaction")
assert(loadState.units.inf1.hex == "h3" and loadState.units.inf1.points == 3)
assert(loadState.units.inf1.ammo == 1 and loadState.units.inf1.mp == 3)
assert(loadState.markers["inf1:assaulted"] and loadState.markers["inf1:nested"] and loadState.markers["cav1:fired"])
assert(#loadState.log == 3)
assert(loadState.log[1].type == "nested_move")
assert(loadState.log[2].type == "fire_resolved")
assert(loadState.log[3].type == "assault_resolved")
assert(counters.precheck == 2 and counters.apply == 1 and counters.fire_apply == 1
    and counters.nested_apply == 1 and counters.after == 1)

-- 同一选择重复提交：幂等，不重做子反应、不重扣弹。
local dup = action.choose(session2, "fire1", "RU")
assert(dup.ok and dup.duplicate == true and dup.actionId == "A1")
assert(counters.apply == 1 and loadState.units.inf1.ammo == 1 and #loadState.log == 3)

-- 撤销最近一次完整动作：局面、日志、标记、消耗全部回到行动前。
local undone = action.undo(session2)
assert(undone.ok and undone.undone and undone.actionId == "A1")
assert(#loadState.log == 0)
assert(next(loadState.markers) == nil)
assert(loadState.units.inf1.hex == "h1" and loadState.units.inf1.points == 4
    and loadState.units.inf1.ammo == 2 and loadState.units.inf1.mp == 4)
assert(loadState.units.cav1.points == 3)
assert(action.undo(session2).reason == "no_completed_action")

-- 多候选反应排序：机会射击 → 反应移动 → 机会冲锋；始终保留放弃权。
local orderHooks = { ordering = {
    precheck = function() return { ok = true } end,
    reactions = function()
        return {
            { id = "charge", type = "opportunity_charge", side = "RU" },
            { id = "fire", type = "opportunity_fire", side = "RU" },
            { id = "move", type = "reaction_move", side = "RU" }
        }
    end
} }
local orderState = makeState()
local orderSession = action.newSession(orderState, orderHooks)
local order = action.start(orderSession, baseSpec("A-order", "ordering"))
assert(order.kind == "choice" and #order.options == 4)
assert(order.options[1].id == "fire" and order.options[2].id == "move"
    and order.options[3].id == "charge" and order.options[4].id == "decline")
local declined = action.choose(orderSession, "decline", "RU")
assert(declined.kind == "done" and #orderState.log == 0)
-- 放弃后不再次触发同一机会。
assert(action.undo(orderSession).ok)

-- 必做且唯一的反应自动执行并通知，不增设放弃权。
hooks.mandatory = {
    precheck = function() return { ok = true } end,
    reactions = function()
        return { { id = "forced", type = "opportunity_fire", side = "RU", required = true,
                   kind = "nested_move", action = { participants = { "inf1" }, target = "h3", path = { "h3" } } } }
    end
}
local autoState = makeState()
local autoSession = action.newSession(autoState, hooks)
local autoRes = action.start(autoSession, baseSpec("A-auto", "mandatory"))
assert(autoRes.kind == "done" and autoRes.notices[1].type == "auto_reaction")
assert(autoRes.notices[1].parent == "A-auto")
assert(autoState.units.inf1.hex == "h3" and autoState.markers["inf1:nested"])

-- 读档后续跑：已掷骰/已扣弹不重算；回写失败保留已结算结果，不重掷。
local retryCounters = { apply = 0, roll = 0, ammo = 0, writeback = 0, die = { 2, 5 } }
local retryHooks = { retry = {
    precheck = function() return { ok = true } end,
    apply = function(ctx)
        retryCounters.apply = retryCounters.apply + 1
        local r = ctx.roll("attack", retryCounters.die[1], retryCounters.die[2])
        if not r.reused then retryCounters.roll = retryCounters.roll + 1 end
        local a = ctx.spendAmmo("ammo", 1, "inf1")
        if not a.reused then retryCounters.ammo = retryCounters.ammo + 1 end
        ctx.apply({ logs = { { type = "retry_applied" } }, casualties = { { unit = "inf1", hits = 1 } } })
        return { ok = true, result = { raw = r.raw } }
    end,
    writeback = function(ctx)
        retryCounters.writeback = retryCounters.writeback + 1
        if ctx.getSupplied("writeback") ~= true then
            return { ok = false, reason = "marker_write_failed" }
        end
        return { ok = true }
    end
} }
local retryState = makeState()
local retryOriginal = deepcopy(retryState)
local retrySession = action.newSession(retryState, retryHooks)
local wbFail = action.start(retrySession, baseSpec("A-retry", "retry"))
assert(wbFail.kind == "missing" and wbFail.missing[1].key == "writeback")
assert(retryCounters.apply == 1 and retryCounters.roll == 1 and retryCounters.ammo == 1)
-- 回写未成功，外部状态保持行动前。
assert(retryState.units.inf1.points == 4 and retryState.units.inf1.ammo == 2 and #retryState.log == 0)
local savedRetry = action.save(retrySession)
local loadedState = deepcopy(retryOriginal)
local loadedSession = action.load(savedRetry, loadedState, retryHooks)
local stillFail = action.result(loadedSession.active)
assert(stillFail.kind == "missing" and stillFail.missing[1].key == "writeback")
local retried = action.supply(loadedSession, "writeback", true)
assert(retried.kind == "done" and retried.result.raw == 25)
assert(retryCounters.apply == 1 and retryCounters.roll == 1 and retryCounters.ammo == 1)
assert(retryCounters.writeback == 2)
assert(loadedState.units.inf1.points == 3 and loadedState.units.inf1.ammo == 1)
assert(#loadedState.log == 1 and loadedState.log[1].type == "retry_applied")

-- 在 table 步骤等待选择时读档：前半已掷骰/扣弹，后半重新读取该步，缓存复用不重算。
local midCounters = { roll = 0, ammo = 0, apply = 0 }
local midHooks = { mid = {
    precheck = function() return { ok = true } end,
    apply = function(ctx)
        midCounters.apply = midCounters.apply + 1
        local r = ctx.roll("attack", 4, 2)
        if not r.reused then midCounters.roll = midCounters.roll + 1 end
        local a = ctx.spendAmmo("ammo", 1, "inf1")
        if not a.reused then midCounters.ammo = midCounters.ammo + 1 end
        if ctx.decision("table:choice") == nil then
            return { choice = {
                step = "table", key = "table:choice", side = "FR",
                options = { { id = "resolve" }, { id = "cancel" } }
            } }
        end
        if ctx.decision("table:choice") == "resolve" then
            ctx.apply({ logs = { { type = "mid_done", roll = r.raw } } })
            return { ok = true, result = { roll = r.raw, reused = r.reused } }
        end
        return { ok = true, result = { cancelled = true } }
    end
} }
local midState = makeState()
local midSession = action.newSession(midState, midHooks)
local midPending = action.start(midSession, baseSpec("A-mid", "mid"))
assert(midPending.kind == "choice" and midPending.step == "table" and midPending.key == "table:choice")
assert(midCounters.apply == 1 and midCounters.roll == 1 and midCounters.ammo == 1)
local savedMid = action.save(midSession)
local midLoadedState = deepcopy(midState)
local midLoaded = action.load(savedMid, midLoadedState, midHooks)
local midDone = action.choose(midLoaded, "resolve", "FR")
assert(midDone.kind == "done" and midDone.result.roll == 42 and midDone.result.reused == true)
assert(midCounters.roll == 1 and midCounters.ammo == 1 and midCounters.apply == 2)
assert(midLoadedState.units.inf1.ammo == 1 and #midLoadedState.log == 1)

-- 宣告阶段缺项逐个补录，不猜值；补完才继续。
local declState = makeState()
local declSession = action.newSession(declState, {})
local decl = action.start(declSession, { id = "A-decl", kind = "generic", player = "FR" })
assert(decl.kind == "missing" and #decl.missing == 5)
assert(action.supply(declSession, "unknown_key", 1).ok == false)
assert(action.supply(declSession, "participants", { "inf1" }).kind == "missing")
assert(action.supply(declSession, "target", "h2").kind == "missing")
assert(action.supply(declSession, "path", { "h1", "h2" }).kind == "missing")
assert(action.supply(declSession, "time", 12).kind == "missing")
local declDone = action.supply(declSession, "rules_version", "v1")
assert(declDone.ok and declDone.kind == "done" and declDone.actionId == "A-decl")
local declNext = action.start(declSession, baseSpec("A-decl2", "generic"))
assert(declNext.kind == "done")

-- 两次完整动作：撤销只回退最近一次。
local stackState = makeState()
local stackSession = action.newSession(stackState, {})
local first = action.start(stackSession, baseSpec("S1", "generic"))
assert(first.kind == "done")
stackState.units.inf1.hex = "h2"
local second = action.start(stackSession, baseSpec("S2", "generic"))
assert(second.kind == "done")
stackState.units.inf1.hex = "h3"
local u1 = action.undo(stackSession)
assert(u1.ok and u1.actionId == "S2" and stackState.units.inf1.hex == "h2")
local u2 = action.undo(stackSession)
assert(u2.ok and u2.actionId == "S1" and stackState.units.inf1.hex == "h1")

-- 预检/应用返回 ok=false 时立即中止，不得进入反应或回写（动作状态机失败路径）。
local preDeny = { precheck = 0, reactions = 0, apply = 0 }
local preDenyState = makeState()
local preDenySession = action.newSession(preDenyState, { deny_pre = {
    precheck = function() preDeny.precheck = preDeny.precheck + 1; return { ok = false, reason = "precheck_denied" } end,
    reactions = function() preDeny.reactions = preDeny.reactions + 1; return {} end,
    apply = function() preDeny.apply = preDeny.apply + 1; return { ok = true } end
} })
local preDenyRes = action.start(preDenySession, baseSpec("A-deny-pre", "deny_pre"))
assert(preDenyRes.ok == false and preDenyRes.reason == "precheck_denied" and preDenyRes.kind == "failed")
assert(preDeny.precheck == 1 and preDeny.reactions == 0 and preDeny.apply == 0)
assert(preDenySession.active == nil and #preDenyState.log == 0 and preDenyState.units.inf1.hex == "h1")
local applyDeny = { apply = 0, writeback = 0 }
local applyDenyState = makeState()
local applyDenySession = action.newSession(applyDenyState, { deny_apply = {
    precheck = function() return { ok = true } end,
    apply = function(ctx)
        applyDeny.apply = applyDeny.apply + 1
        ctx.apply({ logs = { { type = "must_not_commit" } }, units = { inf1 = { hex = "h3" } } })
        return { ok = false, reason = "apply_denied" }
    end,
    writeback = function() applyDeny.writeback = applyDeny.writeback + 1; return { ok = true } end
} })
local applyDenyRes = action.start(applyDenySession, baseSpec("A-deny-apply", "deny_apply"))
assert(applyDenyRes.ok == false and applyDenyRes.reason == "apply_denied" and applyDenyRes.kind == "failed")
assert(applyDeny.apply == 1 and applyDeny.writeback == 0)
assert(applyDenySession.active == nil and #applyDenyState.log == 0 and applyDenyState.units.inf1.hex == "h1")
assert(#applyDenySession.history == 0)

-- 已记录选择后 hook 失败：中止必须清掉本次动作的选择记录，重试不得误报 done。
local choiceDeny = { applies = 0 }
local choiceDenyState = makeState()
local choiceDenySession = action.newSession(choiceDenyState, { deny_choice = {
    precheck = function() return { ok = true } end,
    apply = function(ctx)
        choiceDeny.applies = choiceDeny.applies + 1
        if ctx.decision("table:choice") == nil then
            return { choice = { step = "table", key = "table:choice", side = "FR",
                options = { { id = "resolve" }, { id = "cancel" } } } }
        end
        return { ok = false, reason = "choice_apply_denied" }
    end
} })
local choiceDenyPending = action.start(choiceDenySession, baseSpec("A-deny-choice", "deny_choice"))
assert(choiceDenyPending.kind == "choice")
local choiceDenyRes = action.choose(choiceDenySession, "resolve", "FR")
assert(choiceDenyRes.ok == false and choiceDenyRes.reason == "choice_apply_denied" and choiceDenyRes.kind == "failed")
assert(choiceDenySession.active == nil and #choiceDenySession.choices == 0 and #choiceDenySession.history == 0)
assert(#choiceDenyState.log == 0 and choiceDenyState.units.inf1.hex == "h1")
local choiceRetry = action.choose(choiceDenySession, "resolve", "FR")
assert(choiceRetry.ok == false and choiceRetry.reason == "no_active_action")

-- onChoice 返回 ok=false 的对称路径同样不得遗留选择记录。
local onChoiceSession = action.newSession(makeState(), { deny_on_choice = {
    precheck = function() return { ok = true } end,
    apply = function(ctx)
        if ctx.decision("table:choice") == nil then
            return { choice = { step = "table", key = "table:choice", side = "FR",
                options = { { id = "resolve" } } } }
        end
        return { ok = true }
    end,
    onChoice = function() return { ok = false, reason = "choice_hook_denied" } end
} })
local onChoicePending = action.start(onChoiceSession, baseSpec("A-deny-on-choice", "deny_on_choice"))
assert(onChoicePending.kind == "choice" and #onChoiceSession.choices == 0)
local onChoiceRes = action.choose(onChoiceSession, "resolve", "FR")
assert(onChoiceRes.ok == false and onChoiceRes.reason == "choice_hook_denied" and onChoiceRes.kind == "failed")
assert(onChoiceSession.active == nil and #onChoiceSession.choices == 0)
local onChoiceRetry = action.choose(onChoiceSession, "resolve", "FR")
assert(onChoiceRetry.ok == false and onChoiceRetry.reason == "no_active_action")

-- TTS 会话层衔接接口复用同一状态机，不破坏原单步 action 接口。
local ttsSession = dofile("tts/session.lua").setActionEngine(action)
local bound = ttsSession.newActionSession(makeState(), {})
local boundRes = ttsSession.startAction(bound, baseSpec("TTS-1", "generic"))
assert(boundRes.kind == "done" and boundRes.actionId == "TTS-1")
assert(ttsSession.actionResult(bound).kind == "done")
assert(ttsSession.undoAction(bound).ok)
assert(ttsSession.undoAction(bound).reason == "no_completed_action")

print("PASS tests/core/action.lua")