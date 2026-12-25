-- 通规 20.3 军士气等级：把盘面上的「被消灭营 + PGD 营」按编队数出来，查图包的
-- 士气等级轨（moscowa.morale_track_french / _russian），得到每军的等级与士气检定修正。
--
-- 20.3 只统计步兵营（或其等值）：骑兵与炮兵既不计入也不受影响。编队归属与营等值来自
-- 作品层派生表 titles/<title>/units/corps_equiv.csv（tools/derive_corps_equiv.py 从 OOB
-- 的「营 → 师 → 军」关系生成），随编成写进 rosterState.units 的 corps / beq 两个字段。
-- 本模块不猜任何一个单位的编队；归不到士气轨步兵单位（临时编成、整合营）照实记账并报数，
-- 交报告层汇总成「另有 N 个没有编队归属，未计入」，不静默吞掉。
--
-- 折算与查表仍走 core/an_xxx/rules/morale_level.lua（含 20.3.2 老近卫军加算）。
local M = {}

M.SIDES = { "FR", "RU" }
M.SIDE_NAMES = { FR = "法军", RU = "俄军" }
M.TRACK_KEY = { FR = "french", RU = "russian" }
-- core morale_level.calculate 的 side 是修正表行键（french / russian），不是 FR/RU。
M.LEVEL_SIDE = { FR = "french", RU = "russian" }
M.TRACK_ID = {
    FR = "moscowa.morale_track_french",
    RU = "moscowa.morale_track_russian",
}
M.OLD_GUARD = "Vielle Garde"
M.RULES = { "20.3", "20.3.1", "20.3.2" }
-- 20.3 只算步兵：编成里的 kind 是印面分类的中文名（units.csv 的 kind 列）。
M.INFANTRY = { ["步兵"] = true, ["infantry"] = true }

local moraleLevelModule = nil

local function num(v)
    v = tonumber(v)
    if v == nil or v ~= v then return nil end
    return v
end

local function isInfantry(def)
    return type(def) == "table" and M.INFANTRY[def.kind] == true
end

-- 手调表的键是 "FR:I Corps"（法俄都有 III/IV/V/VIII Corps，只按编队名存会串到对面）。
local function manualKey(side, corps)
    return tostring(side) .. ":" .. tostring(corps)
end
M.manualKey = manualKey

-- 手调一格：兼容 {destroyed=, pgd=} 与旧的纯数字（按已损算）。
local function manualOf(manual, side, corps)
    local v = manual[manualKey(side, corps)]
    if type(v) == "table" then
        return num(v.destroyed) or 0, num(v.pgd) or 0
    end
    return num(v) or 0, 0
end

-- 盘面 → 每方每编队「已消灭营等值」「PGD 营等值」与单位数。
--   编成里每个单位有一枚团算子实例（base = 兵力）与若干盒中备件；只有 base > 0 的实例
--   才代表还能损失的兵力，整单位这些实例全部打到 0 才算被消灭（只是减员的不算）。
--   PGD 读规则单位的 state（tts 层 good / disorder / pgd）。
--   没有编队归属的步兵单位记在 "" 这一格里，由 report 判成「归不到士气轨」。
function M.countFromBoard(rosterState, ruleUnits)
    if type(rosterState) ~= "table" or type(rosterState.instances) ~= "table" then
        return { ok = false, reason = "roster_state_missing" }
    end
    local units = rosterState.units or {}
    local agg, order = {}, {}
    for _, inst in pairs(rosterState.instances) do
        local unitId = inst.unitId
        local def = unitId and units[unitId] or nil
        if isInfantry(def) then
            local base = num(inst.base)
            if base ~= nil and base > 0 then
                local slot = agg[unitId]
                if slot == nil then
                    slot = { n = 0, zero = 0, pgd = 0 }
                    agg[unitId] = slot
                    order[#order + 1] = unitId
                end
                slot.n = slot.n + 1
                local strength = num(inst.strength)
                if strength ~= nil and strength == 0 then slot.zero = slot.zero + 1 end
                local ru = type(ruleUnits) == "table" and inst.guid and ruleUnits[inst.guid] or nil
                if type(ru) == "table" and (ru.state == "pgd" or ru.formation == "pgd") then
                    slot.pgd = slot.pgd + 1
                end
            end
        end
    end

    local counts, detail = {}, {}
    for _, side in ipairs(M.SIDES) do counts[side] = {} end
    local destroyedUnits, pgdUnits = 0, 0
    for _, unitId in ipairs(order) do
        local slot, def = agg[unitId], units[unitId]
        -- 营等值：派生表给 1（营算子）或该团下挂营数（团算子）；没给或给了 0 就按 1 营算，
        -- 让它至少出现在「归不到士气轨」的计数里，而不是人间蒸发。
        local beq = num(def.beq)
        if beq == nil or beq <= 0 then beq = 1 end
        local bucket = counts[def.side]
        if bucket then
            local key = type(def.corps) == "string" and def.corps or ""
            local cell = bucket[key]
            if cell == nil then
                cell = { destroyed = 0, pgd = 0, units = 0 }
                bucket[key] = cell
            end
            cell.units = cell.units + 1
            if slot.n > 0 and slot.zero == slot.n then
                cell.destroyed = cell.destroyed + beq
                destroyedUnits = destroyedUnits + 1
                detail[#detail + 1] = { unitId = unitId, corps = def.corps, beq = beq,
                    name = def.name, why = "destroyed" }
            elseif slot.pgd > 0 then
                cell.pgd = cell.pgd + beq
                pgdUnits = pgdUnits + 1
                detail[#detail + 1] = { unitId = unitId, corps = def.corps, beq = beq,
                    name = def.name, why = "pgd" }
            end
        end
    end
    return {
        ok = true, counts = counts, detail = detail,
        units = #order, destroyedUnits = destroyedUnits, pgdUnits = pgdUnits,
    }
end

-- counts + 玩家手调 → 查轨表。manual 可为负（撤销一次误记）。
--   manual["FR:I Corps"] = { destroyed = +/-n, pgd = +/-m }，旧的纯数字按 destroyed 读。
--   轨表里没有的编队（含完全没归属的 ""）汇总成 unmatched，面板据此报「未计入」。
function M.report(tracks, counts, opts)
    local moraleLevel = moraleLevelModule
    if type(moraleLevel) ~= "table" or type(moraleLevel.calculate) ~= "function" then
        return { ok = false, reason = "morale_level_module_missing" }
    end
    if type(tracks) ~= "table" then
        return { ok = false, reason = "morale_tracks_missing" }
    end
    opts = opts or {}
    local manual = type(opts.manual) == "table" and opts.manual or {}
    local out = { ok = true, sides = {}, rows = {}, missing = {},
        unmatched = { units = 0, destroyed = 0, noCorps = 0, offTrack = 0, bySide = {} } }
    for _, side in ipairs(M.SIDES) do
        local track = tracks[M.TRACK_KEY[side]]
        if type(track) ~= "table" or type(track.rows) ~= "table" then
            return { ok = false, reason = "morale_track_missing:" .. tostring(side) }
        end
        -- 编队顺序照轨表原序（法军 I…VIII、青年/老近卫；俄军 II…VIII、民兵）。
        local entries, used = {}, {}
        local sideCounts = (counts and counts[side]) or {}
        for _, row in ipairs(track.rows) do
            if row.table == "corps" and type(row.corps) == "string" then
                used[row.corps] = true
                local got = sideCounts[row.corps]
                local boardDestroyed = (got and num(got.destroyed)) or 0
                local boardPgd = (got and num(got.pgd)) or 0
                local md, mp = manualOf(manual, side, row.corps)
                local destroyed = boardDestroyed + md
                if destroyed < 0 then destroyed = 0 end
                local pgd = boardPgd + mp
                if pgd < 0 then pgd = 0 end
                entries[#entries + 1] = {
                    corps = row.corps, side = M.LEVEL_SIDE[side],
                    destroyed_battalions = destroyed,
                    surrendered_battalions = 0,
                    pgd_battalions = pgd,
                    track_battalions = tonumber(row.battalions) or 0,
                    manual = md + mp, manual_destroyed = md, manual_pgd = mp,
                    board_destroyed = boardDestroyed, board_pgd = boardPgd,
                }
            end
        end
        -- 轨表外的编队：照实报数，不进等级计算（20.3 只按轨表编队算）。
        local stray = { units = 0, destroyed = 0 }
        for key, cell in pairs(sideCounts) do
            if not used[key] then
                local u = num(cell.units) or 0
                stray.units = stray.units + u
                stray.destroyed = stray.destroyed + (num(cell.destroyed) or 0)
                if key == "" then
                    out.unmatched.noCorps = out.unmatched.noCorps + u
                else
                    out.unmatched.offTrack = out.unmatched.offTrack + u
                end
            end
        end
        if stray.units > 0 then
            out.unmatched.bySide[side] = stray
            out.unmatched.units = out.unmatched.units + stray.units
            out.unmatched.destroyed = out.unmatched.destroyed + stray.destroyed
        end
        local res = moraleLevel.calculate({
            track = track, corps = entries, old_guard_corps = M.OLD_GUARD,
        })
        out.sides[side] = { track_id = track.id, result = res, entries = entries }
        if res.status ~= "ok" then
            out.missing[#out.missing + 1] = {
                side = side, reason = res.reason,
                corps = type(res.corps) == "table" and res.corps.corps or type(res.corps) == "string" and res.corps or nil,
            }
        else
            for index, rec in ipairs(res.corps) do
                local entry = entries[index]
                out.rows[#out.rows + 1] = {
                    side = side, corps = rec.corps,
                    count = rec.count, level = rec.effective_level,
                    base_level = rec.base_level, modifier = rec.morale_modifier,
                    old_guard_bonus = rec.old_guard_bonus or 0,
                    destroyed = rec.destroyed_battalions,
                    pgd = rec.pgd_battalions,
                    board_destroyed = entry and entry.board_destroyed or 0,
                    board_pgd = entry and entry.board_pgd or 0,
                    manual_destroyed = entry and entry.manual_destroyed or 0,
                    manual_pgd = entry and entry.manual_pgd or 0,
                    track_battalions = entry and entry.track_battalions or 0,
                    manual = entry and entry.manual or 0,
                }
            end
        end
    end
    if #out.missing > 0 then
        out.ok = false
        out.reason = "morale_level_incomplete"
    end
    return out
end

-- 从 tts bundle 注入 core 的 morale_level 模块（避免模块间循环引用）。
function M.attach(moraleLevel)
    moraleLevelModule = moraleLevel
    return M
end

return M