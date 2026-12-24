local morale = dofile("core/an_xxx/rules/morale.lua")

-- 固定输入与期望，覆盖 T03–T05。骰点由用例注入，模块本身不掷骰。
local function unit(id, morale_value, extra)
    local record = { id = id, morale = morale_value }
    if extra then
        for key, value in pairs(extra) do record[key] = value end
    end
    return record
end

local function event(id, cause)
    return morale.newEvent({ id = id, cause = cause or "fire_combat" })
end

-- T03（20.1）：普通非精英士气 24；骰点必须超过士气值，平手失败。
local t03_fail = morale.resolve(event("E-T03-24"), { dice = 24, stack = { unit("inf", 24) } })
assert(t03_fail.status == "ok", t03_fail.reason)
assert(t03_fail.rolls == 1)
assert(t03_fail.results[1].outcome == "fail")
assert(t03_fail.results[1].roll.value == 24)
local t03_pass = morale.resolve(event("E-T03-25"), { dice = 25, stack = { unit("inf", 24) } })
assert(t03_pass.status == "ok")
assert(t03_pass.results[1].outcome == "pass")

-- 比较的是修正后的骰点：21 + 3 = 24 失败，22 + 3 = 25 通过。
local shift_fail = event("E-T03-shift-fail")
assert(morale.addReason(shift_fail, { unit = "inf", source = "leader", value = 3 }).ok)
local shifted_fail = morale.resolve(shift_fail, { dice = 21, stack = { unit("inf", 24) } })
assert(shifted_fail.results[1].total_modifier == 3)
assert(shifted_fail.results[1].roll.value == 24)
assert(shifted_fail.results[1].outcome == "fail")
local shift_pass = event("E-T03-shift-pass")
assert(morale.addReason(shift_pass, { unit = "inf", source = "leader", value = 3 }).ok)
local shifted_pass = morale.resolve(shift_pass, { dice = 22, stack = { unit("inf", 24) } })
assert(shifted_pass.results[1].roll.value == 25)
assert(shifted_pass.results[1].outcome == "pass")

-- T03（20.1.2）：精英单位（–、11、12、13）永不适用负修正，正修正照常叠加。
local elite_event = event("E-T03-elite")
assert(morale.addReason(elite_event, { unit = "garde", source = "major_losses", value = -6 }).ok)
assert(morale.addReason(elite_event, { unit = "garde", source = "steady", value = 3 }).ok)
local elite = morale.resolve(elite_event, { dice = 21, stack = { unit("garde", 13) } })
assert(elite.results[1].total_modifier == 3)
assert(elite.results[1].roll.value == 24)
assert(elite.results[1].outcome == "pass")
local plain_event = event("E-T03-plain")
assert(morale.addReason(plain_event, { unit = "inf", source = "major_losses", value = -6 }).ok)
assert(morale.addReason(plain_event, { unit = "inf", source = "steady", value = 3 }).ok)
local plain = morale.resolve(plain_event, { dice = 25, stack = { unit("inf", 24) } })
assert(plain.results[1].total_modifier == -3)
assert(plain.results[1].roll.value == 22)
assert(plain.results[1].outcome == "fail")

-- 20.1：修正后的骰点必须超过印刷士气值；夹到 66 只用于显示，不能把 66 以上的结果变成与 66 平手。
local max_event = event("E-T03-max66")
assert(morale.addReason(max_event, { unit = "inf", source = "leader", value = 1 }).ok)
local max_shifted = morale.resolve(max_event, { dice = 66, stack = { unit("inf", 66) } })
assert(max_shifted.results[1].roll.shifted_index == 36 and max_shifted.results[1].roll.out_of_range == true)
assert(max_shifted.results[1].outcome == "pass")
local max_tie = morale.resolve(event("E-T03-max66-tie"), { dice = 66, stack = { unit("inf", 66) } })
assert(max_tie.results[1].outcome == "fail")

-- T03（20.1.3）：自然 11 总是失败，除非没有士气值，或士气 11/12 且正修正足以通过。
local natural_event = event("E-T03-natural11")
assert(morale.addReason(natural_event, { unit = "inf", source = "band", value = 9 }).ok)
assert(morale.addReason(natural_event, { unit = "inf", source = "leader", value = 5 }).ok)
local natural = morale.resolve(natural_event, { dice = 11, stack = { unit("inf", 31) } })
assert(natural.results[1].roll.value == 33)
assert(natural.results[1].natural_11 == true)
assert(natural.results[1].outcome == "fail")
local elite_natural = event("E-T03-natural11-elite")
assert(morale.addReason(elite_natural, { unit = "garde", source = "steady", value = 3 }).ok)
local rescued = morale.resolve(elite_natural, { dice = 11, stack = { unit("garde", 12) } })
assert(rescued.results[1].natural_11 == true)
assert(rescued.results[1].natural_11_exception == "morale_11_or_12_with_positive_modifiers")
assert(rescued.results[1].outcome == "pass")
local elite_bare = morale.resolve(event("E-T03-natural11-elite-bare"),
    { dice = 11, stack = { unit("garde", 12) } })
assert(elite_bare.results[1].outcome == "fail")
local valueless = morale.resolve(event("E-T03-natural11-dash"),
    { dice = 11, stack = { unit("garde", "-") } })
assert(valueless.results[1].outcome == "pass")
assert(valueless.results[1].auto == "no_morale_value")
assert(valueless.results[1].natural_11_exception == "no_morale_value")

-- T04（20.1.1）：普通三单位堆叠只掷一次；顶层通过后逐层 +3，失败则其下全部失败。
local t04_mid_fail = morale.resolve(event("E-T04-mid-fail"), {
    dice = 24,
    stack = { unit("top", 21), unit("mid", 31), unit("bottom", 21) }
})
assert(t04_mid_fail.rolls == 1)
assert(t04_mid_fail.results[1].outcome == "pass")
assert(t04_mid_fail.results[1].total_modifier == 0)
assert(t04_mid_fail.results[2].outcome == "fail")
assert(t04_mid_fail.results[2].total_modifier == 3)
assert(t04_mid_fail.results[2].roll.value == 31)
assert(t04_mid_fail.results[3].outcome == "fail")
assert(t04_mid_fail.results[3].chain == "stack_failure_above")
assert(#t04_mid_fail.passed == 1 and #t04_mid_fail.failed == 2)
assert(t04_mid_fail.mixed == true and #t04_mid_fail.displace == 2)

local t04_all_pass = morale.resolve(event("E-T04-all-pass"), {
    dice = 22,
    stack = { unit("top", 21), unit("mid", 21), unit("bottom", 21) }
})
assert(t04_all_pass.results[1].total_modifier == 0)
assert(t04_all_pass.results[2].total_modifier == 3)
assert(t04_all_pass.results[3].total_modifier == 6)
assert(t04_all_pass.results[3].outcome == "pass")
assert(t04_all_pass.mixed == false and #t04_all_pass.displace == 0)

-- T05（20.1.6）：同一事件对同一单位只检定一次，修正合并；同一事件重复检定不重掷。
local ev_a = event("E-T05-A")
assert(morale.addReason(ev_a, {
    unit = "inf", source = "major_losses", value = -6, rules = { "17.3.4" }
}).ok)
assert(morale.addReason(ev_a, {
    unit = "inf", source = "leader_fatal", value = -3, rules = { "8.1" }
}).ok)
local t05_a = morale.resolve(ev_a, { dice = 43, stack = { unit("inf", 34) } })
assert(t05_a.rolls == 1)
assert(#t05_a.results[1].modifiers == 2)
assert(t05_a.results[1].total_modifier == -9)
assert(t05_a.results[1].roll.value == 26)
assert(t05_a.results[1].outcome == "fail")
local t05_repeat = morale.resolve(ev_a, { dice = 66, stack = { unit("inf", 34) } })
assert(t05_repeat.status == "already_resolved")
assert(t05_repeat.result.dice == 43 and t05_repeat.result.rolls == 1)
assert(morale.addReason(ev_a, { unit = "inf", source = "late", value = 1 }).ok == false)

-- 同一来源在同一事件内只生效一次。
local ev_b = event("E-T05-B")
assert(morale.addReason(ev_b, { unit = "inf", source = "major_losses", value = -6 }).ok)
local duplicate = morale.addReason(ev_b, { unit = "inf", source = "major_losses", value = -6 })
assert(duplicate.duplicate == true)
assert(morale.reasons(ev_b, "inf").total == -6)
assert(morale.reasons(ev_b, "inf").duplicates == 1)
assert(morale.addReason(ev_b, { unit = "inf" }).reason == "reason_source_required")
assert(morale.addReason(ev_b, { unit = "inf", source = "x", value = 1.5 }).reason
    == "reason_value_must_be_an_integer")

-- 另一场战斗可再次触发。
local ev_c = event("E-T05-C")
assert(morale.addReason(ev_c, { unit = "inf", source = "major_losses", value = -6 }).ok)
local t05_c = morale.resolve(ev_c, { dice = 46, stack = { unit("inf", 34) } })
assert(t05_c.status == "ok" and t05_c.rolls == 1)
assert(t05_c.results[1].outcome == "pass")

-- T21（20.1.4、20.1.2）：失败后的状态按已知状态迁移；状态未知时不假设为良好秩序。
local known_good = morale.resolve(event("E-T21-good"),
    { dice = 24, stack = { unit("inf", 24, { state = "good" }) } })
assert(known_good.results[1].outcome == "fail")
assert(known_good.results[1].next_state == "disorder")
local known_disorder = morale.resolve(event("E-T21-disorder"),
    { dice = 24, stack = { unit("inf", 24, { state = "disorder" }) } })
assert(known_disorder.results[1].next_state == "pgd")
local unknown_state = morale.resolve(event("E-T21-unknown-state"),
    { dice = 24, stack = { unit("inf", 24) } })
assert(unknown_state.results[1].outcome == "fail")
assert(unknown_state.results[1].next_state == nil)
assert(unknown_state.results[1].state_unknown == true)
local auto = morale.resolve(event("E-T21-auto-pass"),
    { dice = 11, stack = { unit("inf", 24, { auto_pass = true }) } })
assert(auto.results[1].outcome == "pass")
assert(auto.results[1].auto == "auto_pass")

-- T21：缺失或非法的数据一律显式报出，不当成通过、0 或「无修正」。
local missing_morale = morale.resolve(event("E-T21-morale-missing"), { dice = 25, stack = { { id = "inf" } } })
assert(missing_morale.status == "missing" and missing_morale.reason == "morale_value_missing")
local missing_dice = morale.resolve(event("E-T21-dice-missing"), { stack = { unit("inf", 24) } })
assert(missing_dice.status == "missing" and missing_dice.reason == "dice_missing")
local bad_dice = morale.resolve(event("E-T21-dice-bad"), { dice = 17, stack = { unit("inf", 24) } })
assert(bad_dice.status == "invalid")
assert(bad_dice.reason == "dice_must_be_an_ordered_2d6_value")
local bad_morale = morale.resolve(event("E-T21-morale-bad"), { dice = 25, stack = { unit("inf", 47) } })
assert(bad_morale.status == "invalid")
assert(bad_morale.reason == "morale_value_must_be_an_ordered_2d6_value_or_dash")
local empty_stack = morale.resolve(event("E-T21-stack-empty"), { dice = 25, stack = {} })
assert(empty_stack.status == "missing" and empty_stack.reason == "stack_empty")
local no_id = morale.resolve(event("E-T21-no-id"), { dice = 25, stack = { { morale = 24 } } })
assert(no_id.status == "missing" and no_id.reason == "unit_id_missing")
local bad_state = morale.resolve(event("E-T21-bad-state"),
    { dice = 25, stack = { unit("inf", 24, { state = "shaken" }) } })
assert(bad_state.status == "invalid" and bad_state.reason == "unknown_morale_state")
assert(not pcall(morale.newEvent, { cause = "fire_combat" }))
assert(not pcall(morale.newEvent))

-- 通用扩展点（20.1.1／20.1.4 的强制结果与局部替换）：专规用参数声明「本条规定该堆叠
-- 本次自动抵抗」「失败不改状态」，通规只按参数执行，不认识任何作品条件。
local forced_pass = morale.resolve(event("E-HOOK-forced-pass"),
    { dice = 24, stack = { unit("inf", 24, { forced_outcome = "pass" }) } })
assert(forced_pass.status == "ok" and forced_pass.results[1].outcome == "pass")
assert(forced_pass.results[1].forced == true)
assert(forced_pass.results[1].forced_outcome == "pass")
assert(forced_pass.results[1].roll == nil)
-- 强制结果不介入自然 11（20.1.3）：明确报出被跳过，不静默改写。
local forced_natural_11 = morale.resolve(event("E-HOOK-forced-11"),
    { dice = 11, stack = { unit("inf", 24, { forced_outcome = "pass" }) } })
assert(forced_natural_11.results[1].outcome == "pass")
assert(forced_natural_11.results[1].forced_skips_natural_11 == true)
-- 强制失败照旧参与 20.1.1 链式语义：其下单位一并失败。
local forced_fail = morale.resolve(event("E-HOOK-forced-fail"),
    { dice = 66, stack = { unit("top", 24, { forced_outcome = "fail" }), unit("below", 24) } })
assert(forced_fail.results[1].outcome == "fail" and forced_fail.results[1].forced == true)
assert(forced_fail.results[2].outcome == "fail")
assert(forced_fail.results[2].chain == "stack_failure_above")
-- 上方已失败时强制结果让位于链式语义，但绝不静默丢弃调用方的声明。
local deferred = morale.resolve(event("E-HOOK-deferred"),
    { dice = 24, stack = { unit("top", 24), unit("below", 24, { forced_outcome = "pass" }) } })
assert(deferred.results[1].outcome == "fail")
assert(deferred.results[2].outcome == "fail")
assert(deferred.results[2].forced_deferred_to_stack_failure == true)
assert(deferred.results[2].forced_outcome == "pass")
-- 20.1.2 没有印刷士气值的单位总是通过：强制失败与条文冲突，显式报非法。
local conflict_no_value = morale.resolve(event("E-HOOK-no-value"),
    { dice = 24, stack = { unit("inf", "-", { forced_outcome = "fail" }) } })
assert(conflict_no_value.status == "invalid")
assert(conflict_no_value.reason == "forced_outcome_conflicts_with_no_morale_value")
local conflict_auto = morale.resolve(event("E-HOOK-auto"),
    { dice = 24, stack = { unit("inf", 24, { auto_pass = true, forced_outcome = "fail" }) } })
assert(conflict_auto.status == "invalid")
assert(conflict_auto.reason == "forced_outcome_conflicts_with_auto_pass")
local bad_forced = morale.resolve(event("E-HOOK-bad-forced"),
    { dice = 24, stack = { unit("inf", 24, { forced_outcome = "maybe" }) } })
assert(bad_forced.status == "invalid" and bad_forced.reason == "unknown_forced_outcome")

-- 局部替换（20.1.4）：失败只如实记为 fail，状态迁移被替换为「保持当前状态」。
local kept = morale.resolve(event("E-HOOK-keep"),
    { dice = 24, stack = { unit("inf", 24, { state = "good", on_failure = { state = "keep" } }) } })
assert(kept.results[1].outcome == "fail")
assert(kept.results[1].state_kept == true)
assert(kept.results[1].next_state == "good")
assert(kept.failed[1] == "inf")
local kept_unknown = morale.resolve(event("E-HOOK-keep-unknown"),
    { dice = 24, stack = { unit("inf", 24, { on_failure = { state = "keep" } }) } })
assert(kept_unknown.results[1].state_kept == true)
assert(kept_unknown.results[1].next_state == nil and kept_unknown.results[1].state_unknown == true)
local bad_on_failure = morale.resolve(event("E-HOOK-bad-keep"),
    { dice = 24, stack = { unit("inf", 24, { on_failure = { state = "wipe" } }) } })
assert(bad_on_failure.status == "invalid" and bad_on_failure.reason == "unknown_on_failure_state")
local bad_on_failure_key = morale.resolve(event("E-HOOK-bad-keep-key"),
    { dice = 24, stack = { unit("inf", 24, { on_failure = { rout = true } }) } })
assert(bad_on_failure_key.status == "invalid"
    and bad_on_failure_key.reason == "unknown_on_failure_key_rout")
local bad_on_failure_type = morale.resolve(event("E-HOOK-bad-keep-type"),
    { dice = 24, stack = { unit("inf", 24, { on_failure = "keep" }) } })
assert(bad_on_failure_type.status == "invalid" and bad_on_failure_type.reason == "on_failure_must_be_a_table")


-- 12.8.5：道路纵队做士气检定，骰点另修正 -12（原文示例：PGD 通过道路纵队格 -24 = -12 + -12）。
local march_event = event("E-12.8.5-march")
local march = morale.resolve(march_event,
    { dice = 25, stack = { unit("inf", 24, { formation = "march_column" }) } })
assert(march.status == "ok", march.reason)
assert(march.results[1].total_modifier == -12)
assert(march.results[1].modifiers[1].source == "march_column_morale_12_8_5")
assert(march.results[1].outcome == "fail")
-- 与其他修正叠加：-12 再加将领 +3 = -9
local march_leader = event("E-12.8.5-march-leader")
assert(morale.addReason(march_leader, { unit = "inf", source = "leader", value = 3 }).ok)
local mixed = morale.resolve(march_leader,
    { dice = 25, stack = { unit("inf", 24, { formation = "march_column" }) } })
assert(mixed.results[1].total_modifier == -9)
-- 精英值忽略负修正（20.1.2），-12 同样不加
local march_elite = morale.resolve(event("E-12.8.5-elite"),
    { dice = 21, stack = { unit("garde", 13, { formation = "march_column" }) } })
assert(march_elite.results[1].total_modifier == 0)
-- 非道路纵队不加这条
local plain_form = morale.resolve(event("E-12.8.5-line"),
    { dice = 25, stack = { unit("inf", 24, { formation = "line" }) } })
assert(plain_form.results[1].total_modifier == 0)
print("PASS 12.8.5 road column morale -12")
