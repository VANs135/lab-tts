-- 通规 18.6／18.6.1／18.12 + 17.1.4 + 20.1.6 + 8.2 的连锁结算骨架用例（Issue #94 第一段）。
-- 不含任何作品表值：所有夹具都是自造最小合成表（id 前缀 synth-），且每个夹具都经 synthetic() 复核；
-- 需要「未校读」场景时显式把 status 写成 transcribed_needs_proofread，验证链条 blocked 而不是猜值。
local fire = dofile("core/an_xxx/engine/fire.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local casualty = dofile("core/an_xxx/rules/casualty.lua")
local leaderMake = dofile("core/an_xxx/rules/leader.lua")
local shootingMake = dofile("core/an_xxx/rules/shooting.lua")
local artilleryMake = dofile("core/an_xxx/rules/artillery.lua")
local chainMake = dofile("core/an_xxx/rules/artillery_chain.lua")

local shooting = shootingMake({ fire = fire })
local artillery = artilleryMake({ fire = fire, shooting = shooting })
local leader = leaderMake(morale)
local chain = chainMake({ artillery = artillery, casualty = casualty, morale = morale, leader = leader })
-- 只注入 artillery：验证缺 casualty／morale／leader 能力时显式报缺，不本地近似。
local bareChain = chainMake({ artillery = artillery })

local checks = 0
local function check(label, condition)
    checks = checks + 1
    assert(condition, "炮兵连锁用例失败：" .. label)
end

local function expectStatus(out, status, reason, label)
    local ok = type(out) == "table" and out.status == status
    if reason ~= nil then ok = ok and out.reason == reason end
    check(label .. " → " .. status .. (reason and ("/" .. reason) or ""), ok)
    return out
end

-- 缺表／缺输入一律 blocked，且不得给出任何「当作 0」的数值。
local function expectBlocked(out, blocked_reason, label)
    check(label .. " → blocked/" .. blocked_reason,
        type(out) == "table" and out.status == "blocked" and out.blocked_reason == blocked_reason
            and out.reason == blocked_reason)
    check(label .. " 未发明数值（applied／ammo_spent 保持缺省）",
        type(out) == "table" and out.steps ~= nil
            and (out.steps.losses == nil or out.steps.losses.applied == nil))
    return out
end

-- 自造夹具 ---------------------------------------------------------------------

local function tableOf(id, cells, extra)
    local out = { id = id, version = 1, cells = cells }
    if extra then
        for key, value in pairs(extra) do out[key] = value end
    end
    return out
end

local function synthetic(table_data, label)
    check("夹具「" .. label .. "」是自造最小合成表",
        type(table_data) == "table" and type(table_data.id) == "string"
            and table_data.id:sub(1, 6) == "synth-")
    return table_data
end

-- 18.6 反炮兵表：空白格、无事格、命中爆炸格各一，用来区分「无事」与「缺数据」。
local function counterBatteryTable()
    return synthetic(tableOf("synth-counter-battery-chain", {
        ["11"] = { kind = "blank" },
        ["65"] = { kind = "result", code = "SYNTH-CB-EXPLOSION",
            effects = { loss = 2, explosion = true } },
        ["66"] = { kind = "no_effect", code = "SYNTH-CB-NONE" }
    }), "反炮兵表")
end

-- 18.6.1 弹药车爆炸结果表：值全部是自造代号，没有作品表值。
local function explosionTable(status)
    return synthetic(tableOf("synth-ammo-explosion", {
        ["12"] = { kind = "blank" },
        ["21"] = { kind = "result", code = "SYNTH-EX-CAISSON-NOUNIT",
            effects = { caisson_destroyed = true } },
        ["61"] = { kind = "no_effect", code = "SYNTH-EX-NONE" },
        ["62"] = { kind = "result", code = "SYNTH-EX-GUN",
            effects = { losses = 2, gun_destroyed = true } },
        ["63"] = { kind = "result", code = "SYNTH-EX-FULL",
            effects = { losses = 3, gun_destroyed = true, caisson_destroyed = true,
                caisson_unit = "caisson-1", adjacent = true } },
        ["64"] = { kind = "result", code = "SYNTH-EX-NOEFFECTS" }
    }, { scale = "order_2d6", status = status }), "爆炸结果表")
end

-- 邻格适用条件表：命中格、带修正格、明文无事格、缺 morale_check 字段格。
local function adjacencyTable()
    return synthetic(tableOf("synth-explosion-adjacency", {
        ["h2"] = { kind = "result", code = "SYNTH-ADJ-CHECK", morale_check = true },
        ["h3"] = { kind = "result", code = "SYNTH-ADJ-MOD", morale_check = true, morale_modifier = -2 },
        ["h4"] = { kind = "no_effect", code = "SYNTH-ADJ-NONE" },
        ["h5"] = { kind = "result", code = "SYNTH-ADJ-UNSTATED" }
    }), "邻格适用条件表")
end

-- 18.11／18.12 毁炮表（单骰）。
local function destroyTable()
    return synthetic(tableOf("synth-destroy-chain", {
        ["3"] = { kind = "result", code = "SYNTH-DESTROYED", effects = { gun_destroyed = true } },
        ["5"] = { kind = "blank" }
    }), "毁炮表")
end

-- 8.2 将领伤亡表（单骰，行式）。
local function leaderTable()
    return synthetic({ id = "synth-leader-casualty-chain", version = 1, rows = {
        { dice = 3, outcome = { effect = "arm", severity = "wounded" } },
        { dice = 6, outcome = { effect = "none", severity = "none" } }
    } }, "将领伤亡表")
end

local function gunUnit(id)
    return { id = id, kind = "artillery", state = "deployed", strength = 4, base = 4, echelon = "battery" }
end

local function infantryUnit(id, strength)
    return { id = id, kind = "infantry", strength = strength, base = strength, echelon = "battalion" }
end

local function moraleUnit(id, value)
    return { id = id, morale = value, state = "good" }
end

local function ammoGun()
    return { unit = "gun-1", kind = "artillery", state = "deployed", nationality = "FR",
        caliber = "12", ammo_remaining = 2 }
end

local function baseSpec(overrides)
    local spec = {
        event_id = "E-CHAIN-1",
        counter_battery = { dice = 65, table = counterBatteryTable(),
            target = { guid = "gun-1", kind = "artillery" } },
        explosion = { dice = 63, table = explosionTable() },
        destroy = { die = 3, table = destroyTable() },
        adjacency = { table = adjacencyTable() },
        adjacent_units = {},
        target_gun = { unit = "gun-1", kind = "artillery", state = "deployed" },
        caisson = { unit = "caisson-1" },
        stack = { gunUnit("gun-1"), infantryUnit("inf-1", 4) },
        stack_hex = "h1",
        morale_stack = { moraleUnit("gun-1", 41), moraleUnit("inf-1", 42) },
        morale = { dice = 51 },
        loss_cause = "fire_combat",
        attack = { kind = "artillery", band = "short" },
        ammo = { charges = { { source_guid = "caisson-1", cause = "counter_battery", gun = ammoGun(),
            has_ammo = true, fire_kind = "offensive", supply = { source = "inherent" } } } }
    }
    for key, value in pairs(overrides or {}) do spec[key] = value end
    return spec
end

-- 1) 单炮自然骰爆炸消灭 --------------------------------------------------------
local single = chain.settle(baseSpec({
    stack = { gunUnit("gun-1") },
    morale_stack = { moraleUnit("gun-1", 41) },
    explosion = { dice = 62, table = explosionTable() }
}))
expectStatus(single, "ok", nil, "T94-1 单炮爆炸消灭整链")
check("T94-1 反炮兵自然骰命中结果格",
    single.steps.counter_battery.status == "result" and single.steps.counter_battery.code == "SYNTH-CB-EXPLOSION")
check("T94-1 爆炸结果格按注入表读取",
    single.steps.explosion.triggered == true and single.steps.explosion.status == "result"
        and single.steps.explosion.losses == 2 and single.steps.explosion.table_id == "synth-ammo-explosion")
check("T94-1 火炮损毁由 18.11／18.12 查表确认",
    single.steps.destroy.status == "result" and single.steps.destroy.destroyed_by_table == true
        and single.steps.destroy.die == 3)
check("T94-1 混栈损失把正常伤亡与附加爆炸一次结算（2+2=4）",
    single.steps.losses.status == "ok" and single.steps.losses.requested == 4
        and single.steps.losses.components.counter_battery == 2
        and single.steps.losses.components.explosion == 2)
check("T94-1 火炮退场只登记一次（爆炸表 18.6.1 与毁炮表 18.11/18.12 同结论被去重）",
    #single.removals == 1 and single.removals[1].unit == "gun-1"
        and single.removals[1].reason == "gun_destroyed"
        and single.steps.removals.duplicate_removals == 1)
check("T94-1 弹药只扣 1 点", single.ammo_spent == 1 and single.steps.ammo.spent == 1)
check("T94-1 17.1.4 混栈士气检定成立", single.steps.losses.morale.required == true
    and single.steps.morale.events[1].status == "ok" and single.steps.morale.events[1].event == "E-CHAIN-1:morale:losses")

-- 2) 混栈（含共源弹药被毁）与相邻多个单位 -------------------------------------
local mixed = chain.settle(baseSpec({
    ammo = { charges = {
        { source_guid = "caisson-1", cause = "counter_battery", gun = ammoGun(),
            has_ammo = true, fire_kind = "offensive", supply = { source = "inherent" } },
        { source_guid = "caisson-1", cause = "ammo_explosion", gun = ammoGun(),
            has_ammo = true, fire_kind = "offensive", supply = { source = "inherent" } }
    } },
    adjacent_units = {
        { hex = "h2", dice = 41, stack = { moraleUnit("inf-2", 43) } },
        { hex = "h3", dice = 42, stack = { moraleUnit("inf-3", 44) } },
        { hex = "h4", dice = 43, stack = { moraleUnit("inf-4", 45) } }
    }
}))
expectStatus(mixed, "ok", nil, "T94-2 混栈爆炸连锁")
check("T94-2 混栈损失 5 点落到炮兵/步兵（17.1.1.1）",
    mixed.steps.losses.status == "ok" and mixed.steps.losses.requested == 5
        and mixed.steps.losses.components.counter_battery == 2
        and mixed.steps.losses.components.explosion == 3)
check("T94-2 单位级损失明细可见",
    type(mixed.steps.losses.losses) == "table" and #mixed.steps.losses.losses == 2)
check("T94-2 共源弹药只扣一次（第二次同来源判重复）",
    mixed.steps.ammo.duplicate_charges == 1 and mixed.ammo_spent == 1
        and mixed.steps.ammo.charges[2].duplicate == true
        and mixed.steps.ammo.charges[2].reason == "ammo_source_already_charged_for_this_event")
check("T94-2 火炮与弹药车同时退场（共源弹药被毁）",
    #mixed.removals == 2 and mixed.removals[1].reason == "gun_destroyed"
        and mixed.removals[2].unit == "caisson-1" and mixed.removals[2].reason == "caisson_destroyed")
check("T94-2 相邻格按注入条件表筛出 2 格（h4 明文无事不检定）",
    mixed.steps.adjacent.affected_hexes == 2 and #mixed.steps.adjacent.entries == 3
        and mixed.steps.adjacent.entries[3].kind == "no_effect")
check("T94-2 相邻格士气各自掷一次，混栈事件在 h1、相邻两格各一",
    #mixed.steps.morale.events == 3 and mixed.steps.morale.events[1].hex == "h1"
        and mixed.steps.morale.events[1].id == "E-CHAIN-1:morale:losses"
        and mixed.steps.morale.events[2].hex == "h2"
        and mixed.steps.morale.events[2].modifier_stated == false
        and mixed.steps.morale.events[3].hex == "h3"
        and mixed.steps.morale.events[3].registered == 1
        and mixed.steps.morale.events[3].modifier_stated == true
        and mixed.steps.morale.events[3].modifier == -2)
check("T94-2 相邻两格各自使用自己的骰点事件 id",
    mixed.steps.morale.events[2].id == "E-CHAIN-1:morale:adj:h2"
        and mixed.steps.morale.events[3].id == "E-CHAIN-1:morale:adj:h3")

-- 3) 同一来源只结算一次（跨调用续用账本） -------------------------------------
local ledger = {}
local dedupe_spec = baseSpec()
dedupe_spec.ledger = ledger
local first_run = chain.settle(dedupe_spec)
local second_run = chain.settle(dedupe_spec)
expectStatus(first_run, "ok", nil, "T94-3 首次结算")
expectStatus(second_run, "ok", "already_settled_for_this_event", "T94-3 第二次同事件调用")
check("T94-3 第二次直接判重复且不再扣弹、不再退场",
    second_run.duplicate == true and second_run.ammo_spent == 0 and #second_run.removals == 0)
check("T94-3 账本内弹药来源只有一个",
    (function()
        local count = 0
        for _ in pairs(ledger.ammo) do count = count + 1 end
        return count
    end)() == 1)
check("T94-3 账本内退场记录只有两条（火炮 + 共源弹药车各一次）",
    (function()
        local count = 0
        for _ in pairs(ledger.removals) do count = count + 1 end
        return count
    end)() == 2)
check("T94-3 首次已把同源重复记入账本", second_run.ledger.duplicates > 0)

-- 4) 有／无将领的结果区分 -----------------------------------------------------
local with_leader = chain.settle(baseSpec({
    explosion = { dice = 62, table = explosionTable() },
    leader_check = { event = "fire", leaders = { { id = "L1", stacked_with_unit = true } },
        selection = "L1", die = 3, table = leaderTable() }
}))
expectStatus(with_leader, "ok", nil, "T94-4 有将领")
check("T94-4 有将领：8.2 按自然骰触发并查表落伤",
    with_leader.steps.leader.triggered == true and with_leader.steps.leader.casualty == true
        and with_leader.steps.leader.severity == "wounded"
        and with_leader.steps.leader.natural_dice == 65)
check("T94-4 有将领：将领退场登记（8.2.3）",
    (function()
        for _, entry in ipairs(with_leader.removals) do
            if entry.unit == "L1" and entry.reason == "wounded" and entry.clause == "8.2" then return true end
        end
        return false
    end)())

local without_leader = chain.settle(baseSpec({
    explosion = { dice = 62, table = explosionTable() },
    leader_check = { event = "fire", leaders = {} }
}))
expectStatus(without_leader, "ok", nil, "T94-4 无将领")
check("T94-4 无将领：显式不触发且不需要将领伤亡表",
    without_leader.steps.leader.triggered == false
        and without_leader.steps.leader.reason == "no_eligible_leader_with_unit")
check("T94-4 无将领：退场里没有将领",
    (function()
        for _, entry in ipairs(without_leader.removals) do
            if entry.unit == "L1" then return false end
        end
        return true
    end)())

-- 5) 缺表／缺输入一律 blocked，不当 0 ----------------------------------------
local no_explosion_table = chain.settle(baseSpec({ explosion = { dice = 63 } }))
expectBlocked(no_explosion_table, "unproofread_table", "T94-5a 爆炸结果表未注入")
check("T94-5a 指名缺哪张表", no_explosion_table.requires_tables[1] == "artillery_ammo_explosion")

local unproofread = chain.settle(baseSpec({
    explosion = { dice = 63, table = explosionTable("transcribed_needs_proofread") }
}))
expectBlocked(unproofread, "unproofread_table", "T94-5b 爆炸结果表标为未校读")
check("T94-5b 报出表状态", unproofread.blocked_status == "transcribed_needs_proofread"
    and unproofread.blocked_detail == "table_status_not_proofread")

local no_cb_table = chain.settle(baseSpec({ counter_battery = { dice = 65 } }))
expectBlocked(no_cb_table, "unproofread_table", "T94-5c 反炮兵表未注入")
check("T94-5c 指名 artillery_counter_battery", no_cb_table.requires_tables[1] == "artillery_counter_battery")

local no_destroy_spec = baseSpec({ explosion = { dice = 62, table = explosionTable() } })
no_destroy_spec.destroy = nil
local no_destroy = chain.settle(no_destroy_spec)
expectBlocked(no_destroy, "unproofread_table", "T94-5d 毁炮表未注入")
check("T94-5d 指名 artillery_destroy", no_destroy.requires_tables[1] == "artillery_destroy")

local no_adjacency_spec = baseSpec()
no_adjacency_spec.adjacency = nil
local no_adjacency = chain.settle(no_adjacency_spec)
expectBlocked(no_adjacency, "unproofread_table", "T94-5e 邻格适用条件表未注入")
check("T94-5e 指名 artillery_explosion_adjacency",
    no_adjacency.requires_tables[1] == "artillery_explosion_adjacency")

local no_cause_spec = baseSpec()
no_cause_spec.loss_cause = nil
local no_cause = chain.settle(no_cause_spec)
expectBlocked(no_cause, "required_input_missing", "T94-5f 损失原因未声明")
check("T94-5f 指名 loss_cause", no_cause.requires_inputs[1] == "loss_cause")

local no_effects = chain.settle(baseSpec({ explosion = { dice = 64, table = explosionTable() } }))
expectBlocked(no_effects, "required_table_field_missing", "T94-5g 爆炸结果格未写 effects")
check("T94-5g 指名要读的字段", no_effects.requires_fields[1] == "artillery_ammo_explosion:effects")

local no_check_field = chain.settle(baseSpec({
    adjacent_units = { { hex = "h5", dice = 41, stack = { moraleUnit("inf-5", 46) } } }
}))
expectBlocked(no_check_field, "required_table_field_missing", "T94-5h 邻格格子未声明 morale_check")
check("T94-5h 指名要读的字段",
    no_check_field.requires_fields[1] == "artillery_explosion_adjacency:h5:morale_check")

local no_caisson_spec = baseSpec({ explosion = { dice = 21, table = explosionTable() } })
no_caisson_spec.caisson = nil
local no_caisson_unit = chain.settle(no_caisson_spec)
expectBlocked(no_caisson_unit, "required_input_missing", "T94-5i 弹药车单位未声明")
check("T94-5i 指名 caisson", no_caisson_unit.requires_inputs[1] == "caisson")

-- 6) 不混用修正骰与自然骰 -----------------------------------------------------
local shifted = chain.settle(baseSpec({
    counter_battery = { dice = 65, dice_shift = -1, table = counterBatteryTable() }
}))
expectStatus(shifted, "invalid", "chain_uses_natural_dice_only", "T94-6a 骰移被拒")
check("T94-6a 记下被拒的骰移", shifted.dice_shift == -1)

local modified = chain.settle(baseSpec({
    counter_battery = { dice = 65, modified_dice = 63, table = counterBatteryTable() }
}))
expectStatus(modified, "invalid", "chain_uses_natural_dice_only", "T94-6b 修正骰被拒")
check("T94-6b 记下被拒的修正骰", modified.modified_dice == 63)

-- 7) 无事／空白不发明数值 -----------------------------------------------------
local blank_cb = chain.settle(baseSpec({ counter_battery = { dice = 11, table = counterBatteryTable() } }))
expectStatus(blank_cb, "ok", "table_blank", "T94-7a 反炮兵空白格")
check("T94-7a 爆炸未触发且损失分量保持 nil（不当 0）",
    blank_cb.steps.explosion.triggered == false
        and blank_cb.steps.losses.components.counter_battery == nil
        and blank_cb.steps.losses.components.explosion == nil)

local no_effect_cb = chain.settle(baseSpec({ counter_battery = { dice = 66, table = counterBatteryTable() } }))
expectStatus(no_effect_cb, "ok", "no_effect", "T94-7b 反炮兵无事格")
check("T94-7b 无事格不产生退场与损失",
    #no_effect_cb.removals == 0 and no_effect_cb.steps.explosion.triggered == false)

local blank_explosion = chain.settle(baseSpec({ explosion = { dice = 12, table = explosionTable() } }))
expectStatus(blank_explosion, "ok", "table_blank", "T94-7c 爆炸结果空白格")
check("T94-7c 只结算反炮兵自己声明的 2 点损失",
    blank_explosion.steps.losses.requested == 2
        and blank_explosion.steps.losses.components.explosion == nil)

local no_effect_explosion = chain.settle(baseSpec({ explosion = { dice = 61, table = explosionTable() } }))
expectStatus(no_effect_explosion, "ok", nil, "T94-7d 爆炸无事格")
check("T94-7d 无事结论留在爆炸步骤里（整链仍按反炮兵损失结算）",
    no_effect_explosion.steps.explosion.reason == "no_effect"
        and no_effect_explosion.steps.explosion.triggered == true
        and #no_effect_explosion.removals == 0
        and no_effect_explosion.steps.losses.requested == 2)

-- 8) 缺下游能力显式报缺 -------------------------------------------------------
local bare = bareChain.settle(baseSpec())
expectStatus(bare, "missing", "casualty_module_missing", "T94-8 缺 casualty 模块")
check("T94-8 报出要补的模块", bare.requires_module == "core/an_xxx/rules/casualty.lua")

print("PASS: Issue #94 first stage — 18.6/18.6.1/18.12 counter-battery chain (natural dice only, "
    .. "ammo-cart explosion, gun destroy, mixed-stack losses, adjacent morale, 8.2 leader casualty, "
    .. "single-source dedupe incl. no double ammo charge, explicit blocked/unproofread gating, "
    .. checks .. " checks)")
