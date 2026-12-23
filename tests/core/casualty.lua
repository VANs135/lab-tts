local casualty = dofile("core/an_xxx/rules/casualty.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local fire = dofile("core/an_xxx/engine/fire.lua")

-- 固定输入与期望，覆盖 T06 与 T21。只用自造最小数据。
local function byId(losses)
    local map = {}
    for _, entry in ipairs(losses) do map[entry.id] = entry end
    return map
end

local function infantry(id, strength, base)
    return { id = id, kind = "infantry", strength = strength, base = base or strength, echelon = "battalion" }
end

local function deployed_gun(id, strength, base)
    return {
        id = id, kind = "artillery", state = "deployed",
        strength = strength, base = base or strength, echelon = "company"
    }
end

-- T06（17.1.1.1）：放列炮兵与步兵同格，普通火力造成 3 点损失 → 步兵 2、炮兵 1。
local t06_deployed = casualty.allocate({
    event = "E-T06-A",
    cause = "fire_combat",
    losses = 3,
    attack = { kind = "infantry", band = "short" },
    stack = { deployed_gun("art-1", 2), infantry("inf-1", 4) }
})
assert(t06_deployed.status == "ok", t06_deployed.reason)
assert(t06_deployed.rule == "17.1.1.1" and t06_deployed.distribution == "odd_even")
assert(t06_deployed.applied == 3 and t06_deployed.unallocated == 0)
local t06 = byId(t06_deployed.losses)
assert(t06["inf-1"].taken == 2 and t06["art-1"].taken == 1)
assert(t06["inf-1"].strength_after == 2 and t06["art-1"].strength_after == 1)
assert(t06["art-1"].destroyed == false)
-- 17.1.4：火力战损失使整个堆叠检定；17.3.4/17.3.3 的 -6 只给营级与团级。
assert(t06_deployed.morale.required == true)
assert(#t06_deployed.morale.check_units == 2)
assert(#t06_deployed.morale.trigger_units == 2)
assert(#t06_deployed.morale.reasons == 1)
assert(t06_deployed.morale.reasons[1].unit == "inf-1")
assert(t06_deployed.morale.reasons[1].source == "major_losses")
assert(t06_deployed.morale.reasons[1].value == -6)
assert(t06_deployed.morale.reasons[1].rules[1] == "17.3.4")

-- 同一奇数/偶数规则在更大的步炮堆叠上同样成立（步兵 2、炮兵 1）。
local t06_single = casualty.allocate({
    event = "E-T06-A2",
    cause = "fire_combat",
    losses = 3,
    stack = { deployed_gun("art-1", 5), infantry("inf-1", 5) }
})
assert(t06_single.rule == "17.1.1.1")
assert(byId(t06_single.losses)["art-1"].taken == 1)
assert(byId(t06_single.losses)["inf-1"].taken == 2)

-- T06（18.10.5）：近战中的炮兵承担全部损失，兵力用尽后按栈序继续向下。
local t06_melee = casualty.allocate({
    event = "E-T06-B",
    cause = "melee",
    losses = 3,
    stack = { infantry("inf-1", 5), deployed_gun("art-1", 2) }
})
assert(t06_melee.status == "ok")
assert(t06_melee.rule == "18.10.5" and t06_melee.distribution == "artillery_takes_all")
local melee = byId(t06_melee.losses)
assert(melee["art-1"].taken == 2 and melee["inf-1"].taken == 1)
-- 近战不触发 17.1.4 的整个堆叠检定。
assert(t06_melee.morale.required == false)
assert(t06_melee.morale.reason == "cause_does_not_trigger_stack_check")

-- T06（17.1.2）：没有炮兵时，近战损失归堆叠顶部。
local t06_melee_top = casualty.allocate({
    event = "E-T06-C",
    cause = "melee",
    losses = 2,
    stack = { infantry("top", 3), { id = "below", kind = "cavalry", strength = 4, base = 4, echelon = "squadron" } }
})
assert(t06_melee_top.rule == "17.1.2" and t06_melee_top.distribution == "top_unit")
assert(byId(t06_melee_top.losses)["top"].taken == 2)

-- T06（17.1.1）：中程或长程炮兵射击造成多点伤亡时，自上而下尽可能平均地分摊。
local t06_spread = casualty.allocate({
    event = "E-T06-D",
    cause = "fire_combat",
    losses = 4,
    attack = { kind = "artillery", band = "medium" },
    stack = { infantry("a", 3), infantry("b", 3), infantry("c", 3) }
})
assert(t06_spread.rule == "17.1.1" and t06_spread.distribution == "even")
local spread = byId(t06_spread.losses)
assert(spread["a"].taken == 2 and spread["b"].taken == 1 and spread["c"].taken == 1)

-- 短程炮击与普通火力不适用分摊，仍归顶部。
local t06_close = casualty.allocate({
    event = "E-T06-E",
    cause = "fire_combat",
    losses = 4,
    attack = { kind = "artillery", band = "short" },
    stack = { infantry("a", 3), infantry("b", 3), infantry("c", 3) }
})
assert(t06_close.distribution == "top_unit")
local close = byId(t06_close.losses)
assert(close["a"].taken == 3 and close["b"].taken == 1 and close["c"] == nil)

-- T06（17.2）：损失后重算火力与近战。
local inf_full = casualty.derive({ id = "inf", kind = "infantry", base = 6, strength = 6, fire = 8, melee = 15 })
assert(inf_full.status == "ok")
assert(inf_full.fire == 8 and inf_full.melee == 15)
local inf_hurt = casualty.derive({ id = "inf", kind = "infantry", base = 6, strength = 2, fire = 8, melee = 15 })
assert(inf_hurt.fire == 8 and inf_hurt.melee == 5)
local inf_last = casualty.derive({ id = "inf", kind = "infantry", base = 6, strength = 1, fire = 8, melee = 15 })
assert(inf_last.fire == 4 and inf_last.melee == 2.5)
local gun = casualty.derive({ id = "art", kind = "artillery", base = 3, strength = 2, fire = 12, melee = 6 })
assert(gun.fire == 8 and gun.melee == 4)
local horse = casualty.derive({
    id = "cav", kind = "cavalry", base = 11, strength = 8, melee = 11, skirmish = 4, lance = 4
})
assert(horse.melee == 8 and horse.skirmish == 3 and horse.lance == 3)
local horse_spent = casualty.derive({
    id = "cav", kind = "cavalry", base = 11, strength = 1, melee = 11, skirmish = 2, lance = 2
})
assert(horse_spent.skirmish == 1 and horse_spent.lance == 1)
local horse_no_skirmish = casualty.derive({
    id = "cav", kind = "cavalry", base = 8, strength = 8, melee = 8, skirmish = "-"
})
assert(horse_no_skirmish.status == "ok" and horse_no_skirmish.skirmish == nil)
local gone = casualty.derive({ id = "inf", kind = "infantry", base = 6, strength = 0, fire = 8, melee = 15 })
assert(gone.status == "ok" and gone.destroyed == true and gone.fire == 0 and gone.melee == 0)

-- T21：缺失数据不得当成 0，也不能按「无效果」静默通过。
local no_fire = casualty.derive({ id = "art", kind = "artillery", base = 3, strength = 2, melee = 6 })
assert(no_fire.status == "missing" and no_fire.reason == "unit_fire_missing")
local no_melee = casualty.derive({ id = "inf", kind = "infantry", base = 6, strength = 3, fire = 8 })
assert(no_melee.status == "missing" and no_melee.reason == "unit_melee_missing")
local no_kind = casualty.derive({ id = "x", base = 3, strength = 2, fire = 1, melee = 1 })
assert(no_kind.status == "missing" and no_kind.reason == "unit_kind_missing")
local no_strength = casualty.derive({ id = "inf", kind = "infantry", base = 6, fire = 8, melee = 15 })
assert(no_strength.status == "missing" and no_strength.reason == "unit_strength_missing")
local no_base = casualty.derive({ id = "inf", kind = "infantry", strength = 6, fire = 8, melee = 15 })
assert(no_base.status == "missing" and no_base.reason == "unit_base_missing")
local caisson = casualty.derive({ id = "aaw", kind = "caisson", base = 2, strength = 2 })
assert(caisson.status == "missing" and caisson.reason == "kind_not_covered_by_chapter_17")

local missing_losses = casualty.allocate({
    event = "E-T21-1", cause = "fire_combat", stack = { infantry("inf-1", 4) }
})
assert(missing_losses.status == "missing" and missing_losses.reason == "losses_missing")
local unknown_cause = casualty.allocate({
    event = "E-T21-2", cause = "sniper", losses = 1, stack = { infantry("inf-1", 4) }
})
assert(unknown_cause.status == "missing" and unknown_cause.reason == "unknown_cause")
local no_event = casualty.allocate({ cause = "fire_combat", losses = 1, stack = { infantry("inf-1", 4) } })
assert(no_event.status == "missing" and no_event.reason == "event_missing")
local empty_stack = casualty.allocate({ event = "E-T21-3", cause = "fire_combat", losses = 1, stack = {} })
assert(empty_stack.status == "missing" and empty_stack.reason == "stack_empty")
local unknown_kind = casualty.allocate({
    event = "E-T21-4", cause = "fire_combat", losses = 1,
    stack = { { id = "x", kind = "dragon", strength = 3, base = 3, echelon = "battalion" } }
})
assert(unknown_kind.status == "missing" and unknown_kind.reason == "unit_kind_unknown")
local no_strength_unit = casualty.allocate({
    event = "E-T21-5", cause = "fire_combat", losses = 1,
    stack = { { id = "x", kind = "infantry", base = 3, echelon = "battalion" } }
})
assert(no_strength_unit.status == "missing" and no_strength_unit.reason == "unit_strength_missing")
local no_echelon = casualty.allocate({
    event = "E-T21-6", cause = "fire_combat", losses = 1,
    stack = { { id = "x", kind = "infantry", strength = 3, base = 3 } }
})
assert(no_echelon.status == "missing" and no_echelon.reason == "unit_echelon_missing")
local bad_echelon = casualty.allocate({
    event = "E-T21-7", cause = "fire_combat", losses = 1,
    stack = { { id = "x", kind = "infantry", strength = 3, base = 3, echelon = "brigade" } }
})
assert(bad_echelon.status == "invalid" and bad_echelon.reason == "unknown_unit_echelon")
local unknown_state = casualty.allocate({
    event = "E-T21-8", cause = "fire_combat", losses = 1,
    stack = { { id = "art", kind = "artillery", strength = 2, base = 2, echelon = "company" },
        infantry("inf", 3) }
})
assert(unknown_state.status == "missing" and unknown_state.reason == "artillery_state_unknown")
local no_attack = casualty.allocate({
    event = "E-T21-9", cause = "fire_combat", losses = 2,
    stack = { infantry("a", 3), infantry("b", 3) }
})
assert(no_attack.status == "missing" and no_attack.reason == "attack_missing")
local no_band = casualty.allocate({
    event = "E-T21-10", cause = "fire_combat", losses = 2, attack = { kind = "artillery" },
    stack = { infantry("a", 3), infantry("b", 3) }
})
assert(no_band.status == "missing" and no_band.reason == "attack_band_missing")
local unknown_band = casualty.allocate({
    event = "E-T21-10b", cause = "fire_combat", losses = 2, attack = { kind = "artillery", band = "extreme" },
    stack = { infantry("a", 3), infantry("b", 3) }
})
assert(unknown_band.status == "invalid" and unknown_band.reason == "unknown_attack_band")
local exhausted = casualty.allocate({
    event = "E-T21-11", cause = "fire_combat", losses = 5,
    stack = { infantry("a", 2) }
})
assert(exhausted.status == "incomplete")
assert(exhausted.reason == "stack_strength_insufficient")
assert(exhausted.applied == 2 and exhausted.unallocated == 3)
assert(byId(exhausted.losses)["a"].destroyed == true)
local zero = casualty.allocate({
    event = "E-T21-12", cause = "fire_combat", losses = 0, stack = { infantry("a", 3) }
})
assert(zero.status == "ok" and zero.applied == 0 and #zero.losses == 0)
assert(zero.morale.required == false and zero.morale.reason == "no_casualties_applied")

-- T06/17.3.1：能力标签声明只在偶数损失时检定的单位，奇数损失不触发检定。
local even_only_odd = casualty.allocate({
    event = "E-T06-F", cause = "fire_combat", losses = 1,
    stack = { { id = "garde", kind = "infantry", strength = 6, base = 6, echelon = "battalion",
        capabilities = { even_losses_only = true } } }
})
assert(even_only_odd.status == "ok")
assert(even_only_odd.morale.required == false)
assert(#even_only_odd.morale.trigger_units == 0)
assert(even_only_odd.morale.reason == "even_losses_exception_only")
local even_only_even = casualty.allocate({
    event = "E-T06-G", cause = "fire_combat", losses = 2,
    stack = { { id = "garde", kind = "infantry", strength = 6, base = 6, echelon = "battalion",
        capabilities = { even_losses_only = true } } }
})
assert(even_only_even.morale.required == true)

-- T05（20.1.6）：同一事件的重大损失与将领致命伤归并成一次检定。
local t05_alloc = casualty.allocate({
    event = "E-T05-D", cause = "fire_combat", losses = 4,
    attack = { kind = "infantry", band = "short" },
    stack = { infantry("inf", 8) }
})
assert(t05_alloc.morale.required == true)
assert(#t05_alloc.morale.reasons == 1)
assert(t05_alloc.morale.reasons[1].source == "major_losses")
assert(t05_alloc.morale.reasons[1].value == -6)
local t05_event = morale.newEvent({ id = t05_alloc.trace.event, cause = t05_alloc.morale.cause })
for _, reason in ipairs(t05_alloc.morale.reasons) do
    assert(morale.addReason(t05_event, reason).ok)
end
assert(morale.addReason(t05_event, { unit = "inf", source = "leader_fatal", value = -3 }).ok)
local t05_check = morale.resolve(t05_event, {
    dice = 43, stack = { { id = "inf", morale = 34, state = "good" } }
})
assert(t05_check.rolls == 1)
assert(#t05_check.results[1].modifiers == 2)
assert(t05_check.results[1].total_modifier == -9)
assert(t05_check.results[1].outcome == "fail")

-- T02 衔接：查表结果直接作为本次事件的伤亡输入，再走一次应有的士气流程。
local table_fixture = {
    id = "synthetic-fire-test",
    version = "1",
    columns = { { id = "2.5:1", numerator = 5, denominator = 2 } },
    rows = { [46] = { ["2.5:1"] = { kind = "result", code = "SYNTH-1", effects = { losses = 1 } } } }
}
local shot = fire.resolve({ firepower = 18, defense = 7, dice = 43, dice_shift = 3, table = table_fixture })
assert(shot.status == "result" and shot.effects.losses == 1)
local hit = casualty.allocate({
    event = "E-T02", cause = "fire_combat", losses = shot.effects.losses,
    attack = { kind = "infantry", band = "short" },
    stack = { infantry("inf", 11) }
})
assert(hit.status == "ok" and hit.applied == 1 and hit.unallocated == 0)
assert(hit.morale.required == true and #hit.morale.reasons == 0)
local hit_event = morale.newEvent({ id = hit.trace.event, cause = hit.morale.cause })
for _, reason in ipairs(hit.morale.reasons) do
    assert(morale.addReason(hit_event, reason).ok)
end
local hit_check = morale.resolve(hit_event, {
    dice = 43, stack = { { id = "inf", morale = 24, state = "good" } }
})
assert(hit_check.status == "ok" and hit_check.results[1].outcome == "pass")

-- T13 integration: casualty allocation must preserve morale state and read artillery deployment separately.
local morale_state_loss = casualty.allocate({
    event = "E-T13-morale-state", cause = "involuntary_move", losses = 1,
    stack = { { id = "inf-state", kind = "infantry", strength = 4, base = 4,
        echelon = "battalion", state = "good" } }
})
assert(morale_state_loss.status == "ok" and morale_state_loss.losses[1].strength_after == 3)
local artillery_state_loss = casualty.allocate({
    event = "E-T13-artillery-state", cause = "involuntary_move", losses = 1,
    stack = { { id = "gun-state", kind = "artillery", strength = 2, base = 2,
        echelon = "company", state = "good", artillery_state = "deployed" } }
})
assert(artillery_state_loss.status == "ok")
