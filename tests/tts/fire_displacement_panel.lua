-- 20.1.1 战后位移面板入口（真实链路）：用打包后的 dist Global.lua + 真实图包地图
-- （api.ensureTitleMap("raw") / api.boardZones）验「20.1.1 整堆士气部分通过/部分失败 → 11.1.5 / 13.2.4
-- 位移一格」的收尾屏按钮全流程：
--   ① 离开影响区域（11.1.5.1）：位移 → 方向选择屏（13.2.4 多个更远候选）→ 返回 → 再进 →
--      选目的格 → 自动提出拟位移 → 落实提案 → 收尾屏出防守方「放弃机会反应」按钮（10.1.3）→
--      错方被拒 → 防守方放弃 → 再点位移 → 保持朝向阵型位移动作 → 落实 → 位移登记、收尾屏退场；
--      撤销后回到待位移、可重新落实。
--   ② 不离开影响区域：方向选完直接出位移动作，不走提案/放弃。
--   ③ 脚本代掷骰的随机种子：Global.lua 加载时显式播种 math.random。
dofile("dist/moscowa/Global.lua")

local a, b, c = "stack-shooter", "stack-top", "stack-bottom"
local h1, h2 = "009.008", "008.008"   -- 真实图包上的相邻两格 Clear 格（h1 在 h2 的东侧）
local grid = LAB.titleBindings.grid
local map = LAB.ensureTitleMap("raw")

local function world(hex)
    local p = LAB.coords.hexCenter(hex, grid)
    return { x = p.x, z = p.y, y = 1 }
end
local anchors = {}
for _, h in ipairs({ "006.010", "040.005", "025.090" }) do anchors[#anchors + 1] = { hex = h, world = world(h) } end
local function unit(id, side, hex, strength, morale, facing)
    return { id = id, arm = "infantry", side = side, hex = hex, formation = "line", facing = facing or "E",
        state = "good", points = strength, strength = strength, base = strength, echelon = "battalion", morale = morale,
        remaining_mp = 4, fire_group = "法国", fire_class = "线列步兵、工兵", printed_fire = 8,
        first_fire_used = false, in_assault = false, assault_target = false, nationality = side, corps = "I", old_guard = false }
end
local objects
local function install(shooterFacing)
    objects = { [a] = { position = world(h1) }, [b] = { position = world(h2) }, [c] = { position = world(h2) } }
    local ad = LAB.installAdapter({
        ruleUnits = { [a] = unit(a, "FR", h1, 5, 33, shooterFacing), [b] = unit(b, "RU", h2, 3, 11), [c] = unit(c, "RU", h2, 3, 66) },
        positions = { [a] = h1, [b] = h2, [c] = h2 }, grid = grid, anchors = anchors, validateObjects = false,
        runtime = { getObject = function(g) return objects[g] end,
            place = function(g, w) objects[g].position = w; return true end } })
    local panel = LAB.installPanel({ strictPlayers = true, playerSides = { Blue = "FR", Red = "RU" },
        runtime = { applyUnit = function() return { ok = true } end, setXml = function() return { ok = true } end,
            show = function() return { ok = true } end, hide = function() return { ok = true } end, broadcast = function() end } })
    return ad, panel
end

-- 跑到「整堆士气已检定、stack-bottom 待位移」的收尾屏（真实开火 → 统一结算 → 脚本代掷士气骰）。
local function toDisplaceScreen(ad, panel, batchId)
    local target = { guid = b, facing = "front", stack = { b, c }, stack_order_reviewed = true,
        stack_evidence = "reviewed top-to-bottom" }
    local spec = { id = batchId, finish_side = "FR", map = map,
        shooters = { { guid = a, target_hex = h2, facing = "front", direction = "front", arc = { "front" } } }, targets = { target } }
    local begun = LAB.beginTitleFirePhase(spec)
    assert(begun.ok, tostring(begun.reason))
    local shot = LAB.resolveFireAttack("Blue", { id = "shot", guid = a, target_hex = h2, dice = 51 })
    assert(shot.ok and shot.result.effects.losses == 1, "骰 51 打 1 点损失")
    local shown = LAB.presentFirePhase()
    assert(shown.ok and shown.losses == 1, tostring(shown.reason))
    assert(labPanelClick("Blue", "fire-" .. batchId .. "|option:apply", "labBtn1").writeback.ok, "落实伤亡")
    assert(ad.ruleUnits[b].strength == 2 and ad.ruleUnits[c].strength == 3, "只最上方 b 吃 1 点损失")
    local event = shown.followups.morale[1]
    assert(event and event.required and #event.check_units == 2, "整堆一个必需战后士气事件")
    panel.fireRollDice = function() return 55 end
    local rolled = labPanelClick("Red", "fire|morale:" .. event.event_id, "labBtn1")
    assert(rolled.ok, "脚本代掷 55：b 通过、c 失败：" .. tostring(rolled.reason))
    assert(ad.ruleUnits[b].state == "good" and ad.ruleUnits[c].state == "disorder", "b 保持良好秩序，c 转 disorder")
    local settled = panel.fireBatch.moraleSettled[event.event_id]
    assert(settled.result.displace and #settled.result.displace == 1 and settled.result.displace[1] == c,
        "20.1.1 部分通过部分失败 → c 待位移")
    return event.event_id
end

local function buttonValues(screen)
    local out = {}
    for _, btn in ipairs(screen and screen.buttons or {}) do out[#out + 1] = btn.value end
    return out
end
local function hasButtonValue(screen, value)
    for _, v in ipairs(buttonValues(screen)) do if v == value then return true end end
    return false
end

-- ③ Global.lua 加载时显式播种 math.random（TTS 不保证自动播种，否则读档后骰序重复）
do
    local seeded, seedValue = false, nil
    local original = math.randomseed
    math.randomseed = function(n) seeded = true; seedValue = n; return original(n) end
    dofile("dist/moscowa/Global.lua")
    local time, clock, convert = os.time, os.clock, tonumber
    tonumber = function(value, base)
        if base == 16 and value == "" then error("unsupported host conversion") end
        return convert(value, base)
    end
    os.clock = function() error("clock unavailable") end
    os.time = function() return 1234.25 end
    dofile("dist/moscowa/Global.lua")
    local first = seedValue
    os.time = function() return 1234.75 end
    dofile("dist/moscowa/Global.lua")
    os.time, os.clock, tonumber = time, clock, convert
    assert(first ~= seedValue, "单个时间源失败时仍应使用宿主时间，不能每次读档都播相同种子")
    math.randomseed = original
    assert(seeded and type(seedValue) == "number" and seedValue > 0, "Global.lua 加载时应显式播种正数种子")
    for _ = 1, 100 do
        local v = math.random(1, 6)
        assert(v >= 1 and v <= 6 and v % 1 == 0, "播种后 math.random(1,6) 应在 1..6")
    end
end

-- ① 离开影响区域（a 面朝 W，h2 在它的正面影响区域内 → 11.1.5.1 机会反应）
dofile("dist/moscowa/Global.lua")
do
    local ad, panel = install("W")
    local ev = toDisplaceScreen(ad, panel, "stacked")
    local follow = panel:fireFollowupsResult()
    assert(follow and follow.text:find("待位移 1 项", 1, true), "收尾屏列出待位移 1 项")
    local displaceValue = "fire|displace:" .. ev .. "|" .. c
    assert(hasButtonValue(follow, displaceValue), "收尾屏给「位移」按钮")
    -- 错方（法军）点位移：被拒，状态不变
    local wrongPlayer = labPanelClick("Blue", displaceValue, "labBtn1")
    assert(wrongPlayer.ok == false and wrongPlayer.reason:find("wrong_or_unmapped_displacement_player", 1, true),
        "只有待位移单位一方能点：" .. tostring(wrongPlayer.reason))
    assert(panel:fireDisplaceChoiceResult() == nil, "被拒不进方向屏")
    -- 正确一方（俄军）点位移：多个更远候选 → 13.2.4 方向选择屏
    local click = labPanelClick("Red", displaceValue, "labBtn1")
    assert(click.ok == false and click.status == "retreat_choice", "多个候选要选方向：" .. tostring(click.reason))
    local choice = panel:fireDisplaceChoiceResult()
    assert(choice and choice.title == "射击节（15.5）· 战后位移方向", "方向选择屏")
    local options = panel.fireDisplaceChoice.options
    assert(#options == 3, "开阔地三个更远邻格，实际 " .. tostring(#options))
    local dest = nil
    for _, btn in ipairs(choice.buttons) do
        local hex = tostring(btn.value):match("|([^|]+)$")
        if hex and hex ~= "displace_back" then dest = hex break end
    end
    assert(dest and hasButtonValue(choice, "fire|displace_to:" .. ev .. "|" .. c .. "|" .. dest), "方向按钮带事件号与目的格")
    assert(hasButtonValue(choice, "fire|displace_back"), "方向屏有返回")
    -- 返回：回到收尾屏，未改任何状态
    local back = labPanelClick("Red", "fire|displace_back", "labBtn1")
    assert(back.ok, "返回收尾屏")
    assert(panel:fireDisplaceChoiceResult() == nil, "返回清掉方向屏")
    assert(panel:fireFollowupsResult() and hasButtonValue(panel:fireFollowupsResult(), displaceValue), "返回后仍是待位移收尾屏")
    -- 再点位移 → 选方向 → 落在 a 的影响区域内 → 自动提出拟位移（11.1.5.1）
    assert(labPanelClick("Red", displaceValue, "labBtn1").status == "retreat_choice", "再进方向屏")
    local chosen = labPanelClick("Red", "fire|displace_to:" .. ev .. "|" .. c .. "|" .. dest, "labBtn1")
    assert(chosen.ok and chosen.action_id == "fire-displace-stacked-1-2-proposal",
        "提出拟位移动作：" .. tostring(chosen.reason) .. "/" .. tostring(chosen.action_id))
    assert(panel.fireDisplaceChoice == nil, "选完方向清掉方向屏")
    assert(panel.current and panel.current.action.id == "fire-displace-stacked-1-2-proposal", "挂拟位移动作面板")
    local propId = panel.current.action.id
    assert(labPanelClick("Red", propId .. "|option:apply", "labBtn1").writeback.ok, "本方落实拟位移提案")
    assert(labPanelClick("Red", propId .. "|ack:ack", "labBtn1").ok, "知道了")
    assert(ad.positions[c] == h2, "提案只登记不改盘面")
    -- 收尾屏：等待防守方放弃机会反应（10.1.3）；错方被拒
    local waiting = panel:fireFollowupsResult()
    local declineValue = "fire|displace_decline:" .. ev .. "|" .. c
    assert(waiting and hasButtonValue(waiting, declineValue), "收尾屏给防守方「放弃机会反应」按钮")
    local noteText = table.concat(waiting.notes or {}, "\n")
    assert(noteText:find("拟位移至 " .. dest, 1, true) and noteText:find("等待法军决定机会反应", 1, true),
        "收尾屏写明拟位移目的地与等待方：" .. noteText)
    assert(not hasButtonValue(waiting, displaceValue), "等待表态期间不再给「位移」按钮")
    local wrongDecline = labPanelClick("Red", declineValue, "labBtn1")
    assert(wrongDecline.ok == false and wrongDecline.reason:find("wrong_or_unmapped_displacement_reaction_player", 1, true),
        "只有防守方能放弃：" .. tostring(wrongDecline.reason))
    local declineClick = labPanelClick("Blue", declineValue, "labBtn1")
    assert(declineClick.ok and declineClick.action_id == "fire-displace-stacked-1-2-decline", "防守方放弃动作：" .. tostring(declineClick.reason))
    local declineId = panel.current.action.id
    assert(labPanelClick("Blue", declineId .. "|option:apply", "labBtn1").writeback.ok, "防守方落实放弃")
    assert(labPanelClick("Blue", declineId .. "|ack:ack", "labBtn1").ok, "知道了")
    -- 放弃后收尾屏重新给「位移」按钮
    local afterDecline = panel:fireFollowupsResult()
    assert(afterDecline and hasButtonValue(afterDecline, displaceValue), "放弃后重新给「位移」按钮")
    assert(table.concat(afterDecline.notes or {}, "\n"):find("机会反应已放弃", 1, true), "写明机会反应已放弃")
    -- 再点位移：直接出「保持朝向阵型位移」动作 → 落实 → 登记、收尾屏退场
    local again = labPanelClick("Red", displaceValue, "labBtn1")
    assert(again.ok and again.action_id == "fire-displace-stacked-1-2", "位移动作：" .. tostring(again.reason) .. "/" .. tostring(again.action_id))
    local moveId = panel.current.action.id
    assert(labPanelClick("Red", moveId .. "|option:apply", "labBtn1").writeback.ok, "落实位移")
    assert(labPanelClick("Red", moveId .. "|ack:ack", "labBtn1").ok, "知道了")
    assert(ad.positions[c] == dest and ad.ruleUnits[c].hex == dest, "c 已落到 " .. dest)
    assert(ad.positions[b] == h2 and ad.ruleUnits[b].state == "good", "通过检定的 b 留在原格")
    assert(ad.ruleUnits[c].state == "disorder" and ad.ruleUnits[c].facing == "E" and ad.ruleUnits[c].formation == "line"
        and ad.ruleUnits[c].strength == 3, "位移保持朝向与阵型（11.1.5）")
    assert(panel.fireBatch.displacements[ev] and panel.fireBatch.displacements[ev][c], "位移已登记")
    assert(panel:fireFollowupsResult() == nil, "位移完成后收尾屏退场")
    local nextSpec = { id = "next", finish_side = "FR", shooters = { {} }, targets = { {} }, inject = {} }
    assert(LAB.beginFirePhase(nextSpec).reason ~= "fire_followups_pending", "不再被未完成收尾拦住")
    -- 撤销位移：回到待位移，可重新落实
    assert(panel:undoLast().ok, "撤销位移")
    assert(ad.positions[c] == h2 and ad.ruleUnits[c].hex == h2, "撤销后 c 回原格")
    assert(panel.fireBatch.displacements[ev] == nil or panel.fireBatch.displacements[ev][c] == nil, "位移登记撤销")
    assert(labPanelClick("Red", moveId .. "|option:apply", "labBtn1").writeback.ok, "撤销后可重新落实同一位移动作")
    assert(labPanelClick("Red", moveId .. "|ack:ack", "labBtn1").ok, "知道了")
    assert(ad.positions[c] == dest and panel.fireBatch.displacements[ev][c], "重新落实后 c 又在 " .. dest)
    assert(panel:fireFollowupsResult() == nil, "收尾屏再次退场")
end

-- ② 不离开影响区域（a 面朝 E，正面不含 h2）：方向选完直接出位移动作，没有提案/放弃
dofile("dist/moscowa/Global.lua")
do
    local ad, panel = install("E")
    local ev = toDisplaceScreen(ad, panel, "stacked")
    local click = labPanelClick("Red", "fire|displace:" .. ev .. "|" .. c, "labBtn1")
    assert(click.ok == false and click.status == "retreat_choice", "先选方向：" .. tostring(click.reason))
    local choice = panel:fireDisplaceChoiceResult()
    local dest = tostring(choice.buttons[1].value):match("|([^|]+)$")
    local chosen = labPanelClick("Red", "fire|displace_to:" .. ev .. "|" .. c .. "|" .. dest, "labBtn1")
    assert(chosen.ok and chosen.action_id == "fire-displace-stacked-1-2",
        "无机会反应时直接出位移动作：" .. tostring(chosen.reason) .. "/" .. tostring(chosen.action_id))
    assert(chosen.result and chosen.result.status == "ok" and chosen.result.to == dest, "位移结果带目的格")
    local opp = chosen.result and chosen.result.opportunity
    assert(type(opp) == "table" and opp.status == "ok" and not opp.opportunity_fire and not opp.opportunity_reactions,
        "检查结果：无机会反应触发")
    assert(chosen.result.reaction_resolved == nil and not chosen.result.opportunity_declined, "没走机会反应路径")
    local proposalCount = 0
    for _, r in ipairs(panel.ruleReceipts or {}) do if r.kind == "fire_displacement_proposal" then proposalCount = proposalCount + 1 end end
    assert(proposalCount == 0, "不离开影响区域时不该有拟位移提案")
    local moveId = panel.current.action.id
    assert(labPanelClick("Red", moveId .. "|option:apply", "labBtn1").writeback.ok, "落实位移")
    assert(labPanelClick("Red", moveId .. "|ack:ack", "labBtn1").ok, "知道了")
    assert(ad.positions[c] == dest and ad.ruleUnits[c].hex == dest, "c 落到 " .. dest)
    assert(panel.fireBatch.displacements[ev] and panel.fireBatch.displacements[ev][c], "位移已登记")
    assert(panel:fireFollowupsResult() == nil, "收尾屏退场")
    local nextSpec = { id = "next", finish_side = "FR", shooters = { {} }, targets = { {} }, inject = {} }
    assert(LAB.beginFirePhase(nextSpec).reason ~= "fire_followups_pending", "不再被未完成收尾拦住")
end

print("PASS fire displacement panel: 20.1.1 mixed morale → panel displace button, 13.2.4 direction choice, 11.1.5.1 proposal/decline via defender button, keep facing+formation, undo/reapply, no-opportunity path, and math.random explicit seeding")
