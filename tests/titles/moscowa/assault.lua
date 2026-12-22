-- T15 / T21 与专规 4.31、4.47、4.48：斜坡与工事正面修正**端到端**接入通规士气检定节点。
-- 数据全部自造：地图用 titles/moscowa/map/area.lua 的合成样区（901–903 段，Issue #4 夹具），
-- 参数用 titles/moscowa/rules/fixtures/assault_mods.lua（虚构最小参数表）。
-- 不含原始地图资料、真实表卡数值或算子 GUID。通规侧零改动，只用既有 morale 注入点。
local Area = dofile("titles/moscowa/map/area.lua")
local Mods = dofile("titles/moscowa/rules/fixtures/assault_mods.lua")
local build = dofile("titles/moscowa/rules/assault.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")

local assault = build({ area = Area, modifiers = Mods })

local function eq(got, want, msg)
    assert(got == want, msg .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function yes(value, msg) assert(value, msg) end

local defender = { hex = "902.102", unit = "tst-RU-901" }

-- ⓪ 注入契约：缺地图视图/参数表必须在装配时报错，不得静默降级成平地
yes(not pcall(function() return build({ modifiers = Mods }) end), "缺地图视图时必须报错")
yes(not pcall(function() return build({ area = Area }) end), "缺参数表时必须报错")

-- ① 4.31 工事正面 + 4.47 陡坡：同一次进攻按条文叠加，且方向性属性归位
local direct = assault.approach({
    defender = defender,
    attackers = { { unit = "tst-FR-911", hex = "901.102", kind = "infantry" } },
})
eq(direct.status, "ok", "已知格边应给出结论")
eq(direct.per_attacker[1].steep, true, "901.102 跨的是陡坡")
eq(direct.per_attacker[1].front, true, "该格边是箭堡正面（front_hex 归属守方格）")
eq(direct.per_attacker[1].approach_modifier, -9, "4.47 的 −6 与 4.31 的 −3 叠加")
eq(direct.per_attacker[1].rules, "4.47+4.31", "两条条文都要登记来源")
eq(direct.per_attacker[1].attacker_higher_ground, true, "slope_up_hex 归攻方：攻方在高处")
eq(direct.per_attacker[1].defender_higher_ground, false, "守方不在高处")
eq(#direct.unknown_edges, 0, "该次进攻没有未标格边")

-- ② T15：只有**全体且自下而上**跨陡坡才给守方 +6；方向不全或部分跨坡都不给
local all_uphill = assault.approach({
    defender = defender,
    attackers = { { unit = "tst-FR-912", hex = "902.101", kind = "infantry" } },
})
eq(all_uphill.defender.all_steep, true, "全体攻方跨陡坡")
eq(all_uphill.defender.all_steep_uphill, true, "slope_up_hex 归守方格：自下而上")
eq(all_uphill.defender.resistance.applies, true, "4.47 的抵抗修正应生效")
eq(all_uphill.defender.resistance.value, 6, "全体自下而上跨陡坡 → 守方 +6")
eq(all_uphill.defender.resistance.rules, "4.47", "来源条号")
eq(all_uphill.per_attacker[1].approach_modifier, -6, "同一名攻方接近 −6")

local mixed_direction = assault.approach({
    defender = defender,
    attackers = {
        { unit = "tst-FR-912", hex = "902.101", kind = "infantry" },
        { unit = "tst-FR-911", hex = "901.102", kind = "infantry" },
    },
})
eq(mixed_direction.defender.all_steep, true, "两名攻方都跨陡坡")
eq(mixed_direction.defender.all_steep_uphill, false, "其中一名自高处下来，不是全体自下而上")
eq(mixed_direction.defender.resistance.applies, false, "方向不全时不得套 +6")
eq(mixed_direction.defender.resistance.value, nil, "不适用时不得写成 0")
eq(mixed_direction.defender.resistance.reason, "condition_not_met", "与「未知」区分：条件已确认不成立")

local partial = assault.approach({
    defender = defender,
    attackers = {
        { unit = "tst-FR-912", hex = "902.101", kind = "infantry" },
        { unit = "tst-FR-914", hex = "902.103", kind = "infantry" },
    },
})
eq(partial.defender.all_steep, false, "第二名只跨常规斜坡")
eq(partial.defender.any_steep, true, "仍有攻方跨陡坡")
eq(partial.defender.resistance.applies, false, "部分跨陡坡不给 +6")
eq(partial.per_attacker[2].approach_modifier, -3, "4.48 常规斜坡接近 −3")
eq(partial.per_attacker[2].rules, "4.48", "条号登记")
eq(partial.per_attacker[2].attacker_higher_ground, false, "该格边高侧归守方")

-- ③ T21：未标格边不得当平地，也不得给结论
local unknown = assault.approach({
    defender = defender,
    attackers = {
        { unit = "tst-FR-912", hex = "902.101", kind = "infantry" },
        { unit = "tst-FR-915", hex = "901.101", kind = "infantry" },
    },
})
eq(unknown.status, "missing", "含未标格边时整体报缺")
eq(unknown.reason, "edge_unmarked", "缺项原因")
eq(#unknown.unknown_edges, 1, "应报出 1 条未标格边")
eq(unknown.unknown_edges[1].hex, "901.101", "未标格边所在的攻方格")
eq(unknown.defender.all_steep, nil, "含未标格边时不得给出「全体跨陡坡」结论")
eq(unknown.defender.all_steep_uphill, nil, "也不得给出方向结论")
eq(unknown.defender.resistance.value, nil, "不得猜成 0，也不得猜成 +6")
eq(unknown.defender.policy_undetermined, true, "结论待补数据")
eq(unknown.per_attacker[2].slope, nil, "未标格边不得给出坡种")
eq(unknown.per_attacker[1].approach_modifier, -6, "已知的那名攻方仍可逐条报出修正")

-- ④ 兵种是 4.47/4.48 的适用条件：缺兵种不得当步兵，未知兵种报非法
eq(assault.approach({ defender = defender, attackers = { { hex = "902.101" } } }).reason,
   "attacker_kind_missing", "缺兵种不得当步兵")
eq(assault.approach({ defender = defender, attackers = { { hex = "902.101", kind = "elephant" } } }).reason,
   "unknown_attacker_kind", "未知兵种报非法")

-- ⑤ 已知格边但条件不成立：显式「本作无此类修正」，与「未知」和「平地 0」都区分
local flat = assault.approach({
    defender = defender,
    attackers = { { unit = "tst-FR-916", hex = "903.103", kind = "infantry" } },
})
eq(flat.status, "ok", "溪边格边已标，应给出结论")
eq(flat.per_attacker[1].slope, 0, "该格边确认为平地")
eq(flat.per_attacker[1].approach_modifier, nil, "无条件命中时不给数值（不得写成 0）")
eq(flat.per_attacker[1].modifier_source, "no_title_modifier_applies", "与「未知」显式区分")

-- ⑥ 4.47 骑兵门禁：跨陡坡不得冲锋/近战/追击；未标格边不得当可通行
local blocked = assault.cavalry({ from = "902.101", to = "902.102", action = "charge" })
eq(blocked.status, "none", "骑兵跨陡坡冲锋应被禁止")
eq(blocked.reason, "cavalry_cannot_cross_steep", "禁止原因")
eq(blocked.rules, "4.47", "条号")
eq(assault.cavalry({ from = "902.101", to = "902.102", action = "pursuit" }).status, "none", "追击同样禁止")
eq(assault.cavalry({ from = "902.102", to = "902.103", action = "charge" }).status, "ok",
   "常规斜坡不在 4.47 的禁止范围")
eq(assault.cavalry({ from = "901.101", to = "902.102", action = "charge" }).reason,
   "edge_unmarked", "未标格边不得当可通行")
eq(assault.cavalry({ from = "902.101", to = "902.102", action = "hop" }).reason,
   "unknown_cavalry_action", "未知动作报非法")

-- ⑥b 骑兵/炮兵在接近修正上与步兵不同：4.47/4.48 只写步兵；参数表以空节显式表态
local cavalry_steep = assault.approach({
    defender = defender,
    attackers = { { unit = "tst-FR-917", hex = "902.101", kind = "cavalry" } },
})
eq(cavalry_steep.status, "ok", "骑兵跨陡坡本身是门禁问题，不影响格边判定")
eq(cavalry_steep.per_attacker[1].illegal_crossing, "4.47", "跨陡坡的骑兵进攻应标出禁止条文")
eq(cavalry_steep.per_attacker[1].approach_modifier, nil, "不得套用步兵的 −6")
eq(cavalry_steep.per_attacker[1].modifier_source, "crossing_not_allowed", "禁止与「无修正」区分")
local cavalry_gentle = assault.approach({
    defender = defender,
    attackers = { { unit = "tst-FR-917", hex = "902.103", kind = "cavalry" } },
})
eq(cavalry_gentle.per_attacker[1].approach_modifier, nil, "常规斜坡的 −3 只写步兵")
eq(cavalry_gentle.per_attacker[1].modifier_source, "no_title_modifier_applies", "该兵种本作无此类修正")

-- ⑥c 参数表缺节/缺项/条件名未知都必须报出，不得静默当 0
local bare = build({ area = Area, modifiers = { approach = {} } })
eq(bare.approach({ defender = defender, attackers = { { hex = "902.101", kind = "infantry" } } }).reason,
   "modifier_section_missing", "缺兵种修正节应报缺")
local malformed = build({ area = Area, modifiers = { approach = { infantry = { steep = { value = "x" } } } } })
local bad = malformed.approach({ defender = defender, attackers = { { hex = "901.102", kind = "infantry" } } })
eq(bad.status, "missing", "条目非法应报缺")
eq(bad.reason, "modifier_entry_missing", "缺项原因")
eq(bad.condition, "steep", "报出缺失的条件名")
local no_resistance = build({ area = Area, modifiers = {
    approach = { infantry = { steep = { value = -6, rules = "4.47" } } },
    resistance = {},
} })
eq(no_resistance.approach({ defender = defender, attackers = { { hex = "902.101", kind = "infantry" } } }).condition,
   "resistance.all_steep_uphill", "命中条件却缺 +6 条目时不得当 0 修正")
local typo = build({ area = Area, modifiers = { approach = { infantry = { hillside = { value = 1 } } } } })
local typoResult = typo.approach({ defender = defender, attackers = { { hex = "902.101", kind = "infantry" } } })
eq(typoResult.status, "invalid", "未登记的条件名报非法")
eq(typoResult.reason, "unknown_condition_hillside", "报出条件名，便于校对参数表")

-- ⑦ 端到端：作品数据 → 通规参数 → core/an_xxx/rules/morale.lua 的检定结果翻转
local tuned = assault.reasons({
    defender = defender,
    attackers = { { unit = "tst-FR-912", hex = "902.101", kind = "infantry" } },
}, { { unit = "tst-RU-901", source = "general_higher_ground_defender", value = 3, rules = "16.5" } })
eq(tuned.status, "ok", "已知格边应产出条目")
eq(#tuned.approach, 1, "逐攻方一条接近来源")
eq(tuned.approach[1].value, -6, "接近 −6（4.47）")
eq(#tuned.resistance, 1, "守方一条抵抗来源")
eq(tuned.resistance[1].value, 6, "抵抗 +6（4.47）")
eq(tuned.resistance[1].unit, "tst-RU-901", "修正落在守方单位")
eq(#tuned.dropped, 1, "4.47 的 +6 取代通规自高处修正")
eq(tuned.dropped[1].source, "general_higher_ground_defender", "被取代的来源")
eq(#tuned.general, 0, "被取代者不得同时生效")
eq(tuned.replaces[1], "general_higher_ground_defender", "取代清单可回溯")

-- 抵抗检定：守方印刷士气 16（序号 5），骰 12（序号 1）。+6 后通过；无修正时同一骰点失败。
local resist = morale.newEvent({ id = "tst-resist-01", cause = "assault_resistance" })
yes(morale.addReason(resist, tuned.resistance[1]).ok, "专规条目应能被通规节点登记")
local resistResult = morale.resolve(resist, { dice = 12, stack = { { id = "tst-RU-901", morale = 16 } } })
eq(resistResult.status, "ok", "检定应完成")
eq(resistResult.passed[1], "tst-RU-901", "专规 +6 使该次抵抗检定通过")
eq(resistResult.results[1].total_modifier, 6, "修正来自作品参数表")

local baseResist = morale.newEvent({ id = "tst-resist-base", cause = "assault_resistance" })
local baseResult = morale.resolve(baseResist, { dice = 12, stack = { { id = "tst-RU-901", morale = 16 } } })
eq(baseResult.failed[1], "tst-RU-901", "同一骰点、同一士气，无专规修正则失败（证明差异确由作品数据带来）")

-- 接近检定：攻方印刷士气 21（序号 6），骰 22（序号 7）。无修正通过；−6 后失败。
local approachEvent = morale.newEvent({ id = "tst-approach-01", cause = "assault_approach" })
yes(morale.addReason(approachEvent, tuned.approach[1]).ok, "接近条目应能被登记")
local approachResult = morale.resolve(approachEvent, { dice = 22, stack = { { id = "tst-FR-912", morale = 21 } } })
eq(approachResult.failed[1], "tst-FR-912", "专规 −6 使该次接近检定失败")

local baseApproach = morale.newEvent({ id = "tst-approach-base", cause = "assault_approach" })
local baseApproachResult = morale.resolve(baseApproach, { dice = 22, stack = { { id = "tst-FR-912", morale = 21 } } })
eq(baseApproachResult.passed[1], "tst-FR-912", "无专规修正时同一骰点通过")

-- 20.1.2 精英例外由通规负责：士气 11 的精英单位不受负修正影响，作品只提供数据
local eliteEvent = morale.newEvent({ id = "tst-approach-elite", cause = "assault_approach" })
yes(morale.addReason(eliteEvent, { unit = "tst-FR-913", source = tuned.approach[1].source, value = -6, rules = "4.47" }).ok,
   "负修正可登记")
local eliteResult = morale.resolve(eliteEvent, { dice = 22, stack = { { id = "tst-FR-913", morale = 11 } } })
eq(eliteResult.passed[1], "tst-FR-913", "精英单位忽略负修正（20.1.2，通规语义不变）")

-- 缺数据时不得产出任何来源：调用方必须先补数据，不得按空表当 0 修正
local missing = assault.reasons({
    defender = defender,
    attackers = { { unit = "tst-FR-915", hex = "901.101", kind = "infantry" } },
})
eq(missing.status, "missing", "未标格边时整体报缺")
eq(missing.reason, "edge_unmarked", "缺项原因")
eq(#missing.approach, 0, "缺数据时不得登记接近来源")
eq(#missing.resistance, 0, "缺数据时不得登记抵抗来源")

print("OK: moscowa assault terrain -- 4.31/4.47/4.48 接近与抵抗修正、T15 全体陡坡 +6、工事正面 −3、T21 未知不当零")
