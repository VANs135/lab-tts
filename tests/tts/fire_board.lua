-- 炮兵签/射击环节的双方指定面板：状态、确认闸门与同时结算快照。
local board = dofile("tts/fire_board.lua")

local b = board.new({ mode = "phase" })
assert(b:count("FR") == 0 and b:count("RU") == 0, "board starts empty")

-- 两击序列：先选射手，再指目标
assert(b:selectShooter("FR", "g-fr-gun1").ok, "select shooter")
local shot = b:designate("FR", "g-fr-gun1", "hex-a")
assert(shot.ok and shot.count == 1, "first designation recorded")

-- 同一射手再次指定 = 覆盖，不新增
local again = b:designate("FR", "g-fr-gun1", "hex-b")
assert(again.ok and again.count == 1, "same shooter overwrites")
assert(b.sides.FR.shots[1].target == "hex-b", "target replaced")

-- 一方确认后不得再改
assert(b:confirm("FR").ok, "FR confirms")
assert(not b:designate("FR", "g-fr-gun2", "hex-c").ok, "confirmed side is locked")
assert(b:unconfirm("FR").ok, "FR may unconfirm before the other side confirms")

-- 双方都确认前不得结算
assert(not b:settle().ok, "settle blocked until both sides confirm")
b:confirm("FR")
b:selectShooter("RU", "g-ru-gun1")
assert(b:designate("RU", "g-ru-gun1", "hex-x").ok, "RU designates")
assert(not b:bothConfirmed(), "RU still open")
b:confirm("RU")
assert(b:bothConfirmed(), "both sides confirmed")

local settled = b:settle()
assert(settled.ok, "settle passes")
assert(#settled.payload.sides.FR == 1 and #settled.payload.sides.RU == 1, "payload keeps both sides")
assert(settled.payload.sides.FR[1].shooter == "g-fr-gun1", "payload keeps shooter")
assert(settled.payload.sides.FR[1].side == "FR", "payload tags side")
assert(not b:settle().ok, "settle is one-shot")

-- 非法阵营与空射手
assert(not b:selectShooter("XX", "g").ok, "unknown side rejected")
assert(not b:selectShooter("FR", "").ok, "empty shooter rejected")

-- 校验器拒绝要原样传出，不落库
local strict = board.new({
    mode = "chit",
    validator = function(_, _, target)
        if target == "hex-illegal" then
            return { ok = false, reason = "target_out_of_range" }
        end
        return { ok = true }
    end,
})
strict:selectShooter("FR", "g1")
local rejected = strict:designate("FR", "g1", "hex-illegal")
assert(not rejected.ok and rejected.reason == "target_out_of_range", "validator veto propagates")
assert(strict:count("FR") == 0, "vetoed designation is not stored")

-- 回调只认 fire| 前缀
assert(b:onClick("Blue", "other|option:x") == nil, "foreign values fall through")
local unknown = b:onClick("Blue", "fire|bogus")
assert(not unknown.ok and unknown.reason == "fire_board_unknown_action", "unknown verb rejected")

-- 渲染包含两侧标题；双方确认后才出现结算按钮
local fresh = board.new({})
fresh:selectShooter("FR", "g1")
fresh:designate("FR", "g1", "hex-1")
local xml = fresh:xml()
assert(xml:find("法军", 1, true) and xml:find("俄军", 1, true), "both sides rendered")
assert(not xml:find("fire|settle", 1, true), "settle button hidden while unconfirmed")
fresh:confirm("FR")
fresh:confirm("RU")
assert(fresh:xml():find("fire|settle", 1, true), "settle button appears when both confirmed")

-- 清空单条
local clearable = board.new({})
clearable:selectShooter("FR", "g1")
clearable:designate("FR", "g1", "hex-1")
local cleared = clearable:onClick("Blue", "fire|clear:FR")
assert(cleared and cleared.ok and clearable:count("FR") == 0, "clear removes the pending shot")

-- 快照转玩家层声明：15.4.1 / 15.5.1 / 18.5 三条硬校验
local function payloadOf(pairsBySide, order)
    local payload = { mode = "phase", sides = {}, order = order or { "FR", "RU" } }
    for side, list in pairs(pairsBySide) do
        payload.sides[side] = {}
        for _, item in ipairs(list) do
            payload.sides[side][#payload.sides[side] + 1] = { shooter = item[1], target = item[2], side = side }
        end
    end
    return payload
end

local function ctx(overrides)
    local base = {
        id = "phase-1",
        finish_side = "FR",
        mode = "phase",
        resolveShooter = function(guid)
            return ({ g1 = { hex = "h1", side = "FR" }, g2 = { hex = "h2", side = "FR" },
                g3 = { hex = "h1", side = "FR" } })[guid]
        end,
        resolveTarget = function(hex) return { guid = "u-" .. hex } end,
        adjacent = function(a, b) return (a == "h1" and b == "h2") or (a == "h2" and b == "h1") end,
        adjacentEnemy = function() return false end,
        seenTargets = {},
    }
    for key, value in pairs(overrides or {}) do
        base[key] = value
    end
    return base
end

local okSpec = board.toPhaseSpec(payloadOf({ FR = { { "g1", "h2" } } }), ctx())
assert(okSpec.ok, "plain designation converts")
assert(#okSpec.spec.shooters == 1 and okSpec.spec.shooters[1].target_hex == "h2", "shooter keeps target hex")
assert(#okSpec.spec.targets == 1 and okSpec.spec.targets[1].guid == "u-h2", "target resolved to unit guid")

-- 15.5.1："若有可能"由玩家判定。玩家判定相邻格可射时不能挑远处目标
local blocked = board.toPhaseSpec(payloadOf({ FR = { { "g1", "h9" } } }),
    ctx({ adjacentShootable = function() return true end }))
assert(not blocked.ok and blocked.reason == "adjacent_target_required", "player-judged adjacent target forces adjacent")
assert(board.toPhaseSpec(payloadOf({ FR = { { "g1", "h2" } } }),
    ctx({ adjacentShootable = function() return true end })).ok, "adjacent target still allowed")

-- 玩家判定相邻格打不到（射程/弧/LOS 不满足）时不强制相邻
assert(board.toPhaseSpec(payloadOf({ FR = { { "g1", "h9" } } }),
    ctx({ adjacentShootable = function() return false end })).ok,
    "player says adjacent hex is unshootable, distant target allowed")

-- 没有玩家判断时不干预（判定权在玩家）
assert(board.toPhaseSpec(payloadOf({ FR = { { "g1", "h9" } } }), ctx({})).ok,
    "no player judgement does not block the designation")

-- 15.4.1：射击环节一格只能被有意选一次，且跨方也约束
local twice = board.toPhaseSpec(payloadOf({ FR = { { "g1", "h2" } }, RU = { { "r1", "h2" } } }), ctx({
    resolveShooter = function(guid)
        return ({ g1 = { hex = "h1", side = "FR" }, r1 = { hex = "hr", side = "RU" } })[guid]
    end,
}))
assert(not twice.ok and twice.reason == "target_already_fired_this_phase", "same target rejected twice in one phase")
assert(board.toPhaseSpec(payloadOf({ FR = { { "g1", "h2" } } }), ctx({ seenTargets = { h2 = true } })).ok == false,
    "target already fired earlier in phase is rejected")

-- 炮兵签不受 15.4.1 / 15.5.1 约束
local chit = board.toPhaseSpec(payloadOf({ FR = { { "g1", "h2" }, { "g2", "h2" } }, RU = { { "r1", "h2" } } }), ctx({
    mode = "chit",
    resolveShooter = function(guid)
        return ({ g1 = { hex = "h1", side = "FR" }, g2 = { hex = "h2", side = "FR" }, r1 = { hex = "hr", side = "RU" } })[guid]
    end,
    adjacentEnemy = function() return true end,
}))
assert(chit.ok, "artillery chit allows repeat targets and non-adjacent fire")

-- 同格限制：射击环节引 15.5.2，炮兵签引 18.5（条文不同，结论同为不得一格外打两个目标）
local split = board.toPhaseSpec(payloadOf({ FR = { { "g1", "h1" }, { "g3", "h5" } } }), ctx({
    resolveShooter = function(guid)
        return ({ g1 = { hex = "h1", side = "FR" }, g3 = { hex = "h1", side = "FR" } })[guid]
    end,
}))
assert(not split.ok and split.reason == "same_hex_single_attack_required", "phase: one shot per hex (15.5.2)")
local splitChit = board.toPhaseSpec(payloadOf({ FR = { { "g1", "h1" }, { "g3", "h5" } } }), ctx({
    mode = "chit",
    resolveShooter = function(guid)
        return ({ g1 = { hex = "h1", side = "FR" }, g3 = { hex = "h1", side = "FR" } })[guid]
    end,
}))
assert(not splitChit.ok and splitChit.reason == "same_hex_artillery_same_target_required",
    "chit: same-hex artillery must share target (18.5)")

-- 阵营不符与未知位置
assert(not board.toPhaseSpec(payloadOf({ FR = { { "g1", "h2" } } }),
    ctx({ resolveShooter = function() return { hex = "h1", side = "RU" } end })).ok, "side mismatch rejected")
assert(not board.toPhaseSpec(payloadOf({ FR = { { "nope", "h2" } } }), ctx()).ok, "unknown shooter rejected")
assert(not board.toPhaseSpec(payloadOf({}), ctx()).ok, "empty payload rejected")

-- 桌面两击点选：第一次点己方算子记射手，第二次点敌方即完成指定（并发 lastShooter）
local picked = board.new({ mode = "phase", ui = { setXml = function() end, show = function() end } })
local p1 = picked:objectPicked("FR", "g1", "h1", true)
assert(p1.ok and picked.pending and picked.pending.shooter == "g1", "friendly pick selects shooter")
local p2 = picked:objectPicked("FR", "r1", "h2", false)
assert(p2.ok and p2.count == 1 and picked.pending == nil, "enemy pick designates and clears pending")
assert(picked.sides.FR.shots[1].shooter == "g1" and picked.sides.FR.shots[1].target == "h2", "picked shot recorded")
assert(picked.lastShooter == "g1" and picked.lastShooterSide == "FR", "lastShooter recorded after pick")
assert(picked:clearShot("FR", picked.lastShooter).ok, "clear works with lastShooter after pick")
assert(not picked:objectPicked("FR", "r1", "h2", false).ok, "enemy pick without pending rejected")
assert(picked:objectPicked("FR", "g1", "h1", true).ok, "can pick shooter again after clear")

print("PASS fire board: two-side designation, confirm gate, simultaneous payload, rules-to-phase-spec and render")