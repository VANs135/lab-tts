-- 通规 20.3 军士气等级：把盘面上的「被消灭营 + PGD 营」按编队数出来，查图包的
-- 士气等级轨（moscowa.morale_track_french / _russian），得到每军的等级与士气检定修正。
--
-- 20.3 只统计步兵营（或其等值）：骑兵与炮兵既不计入也不受影响。编队归属与营等值来自
-- 作品层派生表 titles/<title>/units/corps_equiv.csv（tools/derive_corps_equiv.py 从 OOB
-- 的「营 → 师 → 军」关系生成），随编成写进 rosterState.units 的 corps / beq 两个字段；
-- 本模块不猜任何一个单位的编队，读不到就跳过并在面板里报出来。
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

local moraleLevelModule = nil

local function num(v)
    v = tonumber(v)
    if v == nil or v ~= v then return nil end
    return v
end

-- 盘面 → 每军「已消灭营」「PGD 营」。
--   编成里每个单位有一枚团算子实例（base = 兵力）与若干盒中备件；只有 base > 0 的实例
--   才代表还能损失的兵力，整单位这些实例全部打到 0 才算被消灭（只是减员的不算）。
--   PGD 读规则单位的 state（tts 层 good / disorder / pgd）。
function M.countFromBoard(rosterState, ruleUnits)
    if type(rosterState) ~= "table" or type(rosterState.instances) ~= "table" then
        return { ok = false, reason = "roster_state_missing" }
    end
    local units = rosterState.units or {}
    local agg, order = {}, {}
    for _, inst in pairs(rosterState.instances) do
        local unitId = inst.unitId
        local def = unitId and units[unitId] or nil
        if type(def) == "table" and type(def.corps) == "string" and def.corps ~= "" then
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
    local destroyedUnits, pgdUnits, unassigned = 0, 0, 0
    for _, side in ipairs(M.SIDES) do counts[side] = {} end
    for _, unitId in ipairs(order) do
        local slot, def = agg[unitId], units[unitId]
        local beq = num(def.beq) or 0
        local side = def.side
        local bucket = counts[side]
        if bucket and beq > 0 then
            local cell = bucket[def.corps]
            if cell == nil then
                cell = { destroyed = 0, pgd = 0 }
                bucket[def.corps] = cell
            end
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
        else
            unassigned = unassigned + 1
        end
    end
    return {
        ok = true, counts = counts, detail = detail,
        units = #order, destroyedUnits = destroyedUnits, pgdUnits = pgdUnits,
        unassigned = unassigned,
    }
end

-- counts + 玩家手调 → 查轨表。manual[corps] 可以为负（撤销一次误记）。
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
    local out = { ok = true, sides = {}, rows = {}, missing = {} }
    for _, side in ipairs(M.SIDES) do
        local track = tracks[M.TRACK_KEY[side]]
        if type(track) ~= "table" or type(track.rows) ~= "table" then
            return { ok = false, reason = "morale_track_missing:" .. tostring(side) }
        end
        -- 编队顺序照轨表原序（法军 I…VIII、青年/老近卫；俄军 II…VIII、民兵）。
        local entries = {}
        local sideCounts = (counts and counts[side]) or {}
        for _, row in ipairs(track.rows) do
            if row.table == "corps" and type(row.corps) == "string" then
                local got = sideCounts[row.corps]
                local extra = num(manual[row.corps]) or 0
                local destroyed = (got and num(got.destroyed) or 0) + extra
                if destroyed < 0 then destroyed = 0 end
                entries[#entries + 1] = {
                    corps = row.corps, side = M.LEVEL_SIDE[side],
                    destroyed_battalions = destroyed,
                    surrendered_battalions = 0,
                    pgd_battalions = got and num(got.pgd) or 0,
                    track_battalions = tonumber(row.battalions) or 0,
                    manual = extra,
                }
            end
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