-- 反应提示的待决状态（T20）：保存再加载回到同一决定，重复点击、重复掷骰、
-- 重复扣弹只生效一次；标记丢失只修展示，不触发重算。
local M = {}

local function fail(reason)
    return { ok = false, reason = reason }
end

local function deepcopy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[deepcopy(k)] = deepcopy(v)
    end
    return out
end

function M.new(spec)
    assert(type(spec.id) == "string" and spec.id ~= "", "action id required")
    assert(type(spec.step) == "string" and spec.step ~= "", "step required")
    assert(type(spec.side) == "string" and spec.side ~= "", "answering side required")
    local options = spec.options or {}
    assert(#options > 0, "at least one option required")
    local p = {
        id = spec.id,
        step = spec.step,
        side = spec.side,
        options = deepcopy(options),
        decision = nil,
        roll = nil,
        ammo = { spent = 0, locked = false },
        markers = deepcopy(spec.markers or {}),
        rev = 1,
    }
    p.ammoSkips = 0
    return p
end

function M.option(p, optionId)
    for _, option in ipairs(p.options) do
        local id = type(option) == "table" and option.id or option
        if id == optionId then
            return id
        end
    end
    return nil
end

-- 同一选择重复提交视为重复点击，不改变决定；改选另一项被拒。
function M.choose(p, optionId, by)
    local known = M.option(p, optionId)
    if not known then
        return fail("unknown option " .. tostring(optionId))
    end
    if by ~= p.side then
        return fail("wrong answering side " .. tostring(by))
    end
    if p.decision then
        if p.decision.option == known and p.decision.by == by then
            return { ok = true, duplicate = true, option = known, rev = p.decision.rev }
        end
        return {
            ok = false,
            reason = "already decided",
            option = p.decision.option,
            rev = p.decision.rev,
        }
    end
    p.decision = { option = known, by = by, rev = p.rev }
    return { ok = true, duplicate = false, option = known, rev = p.rev }
end

-- 已掷出的骰点复用，不重掷。
function M.roll(p, tens, ones)
    if p.roll then
        return { ok = true, reused = true, raw = p.roll.raw, rev = p.roll.rev }
    end
    assert(type(tens) == "number" and tens % 1 == 0 and tens >= 1 and tens <= 6, "invalid d6")
    assert(type(ones) == "number" and ones % 1 == 0 and ones >= 1 and ones <= 6, "invalid d6")
    p.roll = { tens = tens, ones = ones, raw = tens * 10 + ones, rev = p.rev }
    return { ok = true, reused = false, raw = p.roll.raw, rev = p.rev }
end

-- 已扣弹的锁定，重复扣弹既不加也不减。
function M.spendAmmo(p, n)
    assert(type(n) == "number" and n % 1 == 0 and n >= 0, "invalid ammo amount")
    if p.ammo.locked then
        p.ammoSkips = p.ammoSkips + 1
        return { ok = false, reason = "ammo already spent", spent = p.ammo.spent }
    end
    p.ammo.spent = n
    p.ammo.locked = true
    return { ok = true, spent = n }
end

function M.marker(p, markerId)
    for _, marker in ipairs(p.markers) do
        if marker.id == markerId then
            return marker
        end
    end
    return nil
end

function M.loseMarker(p, markerId)
    local marker = M.marker(p, markerId)
    if not marker then
        return fail("unknown marker " .. tostring(markerId))
    end
    marker.present = false
    marker.guid = nil
    return { ok = true, present = false, recompute = false, rev = p.rev }
end

-- 补一枚标记只恢复展示；已掷骰、已扣弹、已定决定一律沿用。
function M.repairMarker(p, markerId, guid)
    local marker = M.marker(p, markerId)
    if not marker then
        return fail("unknown marker " .. tostring(markerId))
    end
    marker.present = true
    marker.guid = guid
    return {
        ok = true,
        present = true,
        recompute = false,
        rev = p.rev,
        roll = p.roll and p.roll.raw or nil,
        decision = p.decision and p.decision.option or nil,
        spent = p.ammo.locked and p.ammo.spent or nil,
    }
end

function M.save(p)
    return deepcopy(p)
end

function M.load(data)
    assert(type(data) == "table", "saved record required")
    local p = deepcopy(data)
    assert(type(p.id) == "string", "saved record lost its action id")
    assert(type(p.step) == "string", "saved record lost its step")
    assert(type(p.rev) == "number", "saved record lost its revision")
    p.ammo = p.ammo or { spent = 0, locked = false }
    p.markers = p.markers or {}
    p.options = p.options or {}
    p.ammoSkips = p.ammoSkips or 0
    return p
end

function M.sameDecision(a, b)
    if a.id ~= b.id or a.step ~= b.step or a.side ~= b.side then
        return false
    end
    if (a.decision == nil) ~= (b.decision == nil) then
        return false
    end
    if a.decision then
        if a.decision.option ~= b.decision.option or a.decision.rev ~= b.decision.rev then
            return false
        end
    end
    if (a.roll == nil) ~= (b.roll == nil) then
        return false
    end
    if a.roll and a.roll.raw ~= b.roll.raw then
        return false
    end
    if a.ammo.locked ~= b.ammo.locked or a.ammo.spent ~= b.ammo.spent then
        return false
    end
    return true
end

return M
