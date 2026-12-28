-- 通规 5 算子与表示：单位定义、参战实例、桌面绑定的三层关系（T19）。
-- 规则依据：12.1 呈现形式（团与营只能一种在地图上，另一种在编制展示板）、
-- 12.1.2 损失达 50% 必须拆分（9 兵点及以下例外）、12.1.4 拆分时按损失平均分配。
-- 只处理数据，不接触 TTS 对象；GUID 在此仅为不透明字符串。
local M = {}

-- Only mutations through this module and panel writeback change the live
-- roster. Keep the generation outside the saved data. A write on another
-- board sharing this module can only force an extra encode.
local generation = 0
function M.markChanged()
    generation = generation + 1
end

function M.checkpointRevision()
    return generation
end

local function int(n, name)
    assert(type(n) == "number" and n % 1 == 0, name .. " must be an integer")
    return n
end

local function fail(reason)
    return { ok = false, reason = reason }
end

local function byStrength(a, b)
    if a.strength ~= b.strength then
        return a.strength > b.strength
    end
    return (a.index or 0) < (b.index or 0)
end

-- 12.1.4：拆分前累积的损失在各营之间尽可能平均地分配；无法平均时从编号最老的
-- 营（第 1 营）开始逐营多扣一点。返回各营兵力与未能分配的损失。
function M.splitStrength(shares, losses)
    assert(type(shares) == "table" and #shares > 0, "shares required")
    int(losses, "losses")
    assert(losses >= 0, "losses must not be negative")
    local n = #shares
    local parts = {}
    for i, share in ipairs(shares) do
        parts[i] = int(share, "share")
    end
    local left = losses
    local each = math.floor(losses / n)
    for i = 1, n do
        local take = math.min(each, parts[i])
        parts[i] = parts[i] - take
        left = left - take
    end
    for i = 1, n do
        if left == 0 then
            break
        end
        if parts[i] > 0 then
            parts[i] = parts[i] - 1
            left = left - 1
        end
    end
    -- 份额不足以吸收全部损失时继续按老幼次序扣，剩余计入 shortfall 交上层报告。
    local guard = 0
    while left > 0 do
        local picked = false
        for i = 1, n do
            if parts[i] > 0 then
                parts[i] = parts[i] - 1
                left = left - 1
                picked = true
                break
            end
        end
        if not picked then
            break
        end
        guard = guard + 1
        assert(guard < 100000, "loss distribution runaway")
    end
    return parts, left
end

local function addInstance(r, inst)
    assert(r.instances[inst.id] == nil, "duplicate instance " .. inst.id)
    r.instances[inst.id] = inst
    return inst
end

-- 状态：onmap 在地图上；display 在编制展示板（3.3、12.1）；box 在盒中（备件）。
function M.addUnit(r, def)
    M.markChanged()
    assert(type(def.id) == "string" and def.id ~= "", "unit id required")
    assert(r.units[def.id] == nil, "duplicate unit " .. def.id)
    int(def.strength, "strength")
    local u = {
        id = def.id,
        side = def.side,
        kind = def.kind,
        name = def.name,
        -- 通规 20.3：编队归属与营等值随编成带进来（titles/<title>/units/corps_equiv.csv），
        -- 军士气等级面板就靠这两个字段统计，没有就是这批数据没进来。
        corps = def.corps,
        beq = def.beq,
        form = "regiment",
        regiment = nil,
        battalions = {},
        copies = {},
    }
    u.regiment = addInstance(r, {
        id = def.id .. "/regiment",
        unitId = def.id,
        repr = "regiment",
        strength = def.strength,
        base = def.strength,
        losses = 0,
        state = "onmap",
        guid = nil,
    })
    for i, share in ipairs(def.battalions or {}) do
        u.battalions[i] = addInstance(r, {
            id = string.format("%s/battalion-%d", def.id, i),
            unitId = def.id,
            repr = "battalion",
            index = i,
            share = int(share, "share"),
            strength = 0,
            base = 0,
            losses = 0,
            state = "display",
            guid = nil,
        })
    end
    for i = 1, (def.copies or 1) do
        u.copies[i] = addInstance(r, {
            id = string.format("%s/copy-%d", def.id, i),
            unitId = def.id,
            repr = "copy",
            index = i,
            strength = def.strength,
            base = def.strength,
            losses = 0,
            state = "box",
            guid = nil,
        })
    end
    r.units[def.id] = u
    return u
end

function M.new(defs)
    local r = { defs = defs or {}, units = {}, instances = {}, byGuid = {} }
    for _, def in ipairs(r.defs) do
        M.addUnit(r, def)
    end
    return r
end

function M.unit(r, unitId)
    local u = r.units[unitId]
    assert(u, "unknown unit " .. tostring(unitId))
    return u
end

function M.instance(r, instId)
    local inst = r.instances[instId]
    assert(inst, "unknown instance " .. tostring(instId))
    return inst
end

-- 当前参战表示：团级为团，营级为在场各营；备件永不入选。
function M.active(r, unitId)
    local u = M.unit(r, unitId)
    local out = {}
    if u.form == "regiment" then
        if u.regiment.state == "onmap" then
            out[1] = u.regiment
        end
    else
        for _, b in ipairs(u.battalions) do
            if b.state == "onmap" then
                out[#out + 1] = b
            end
        end
    end
    return out
end

-- 12.1：只有当前呈现形式且在地图上的实例才是参战表示。
function M.isActive(r, instId)
    local inst = r.instances[instId]
    if not inst then
        return false
    end
    local u = r.units[inst.unitId]
    if not u or inst.repr == "copy" or inst.state ~= "onmap" then
        return false
    end
    if u.form == "regiment" then
        return inst.repr == "regiment"
    end
    return inst.repr == "battalion"
end

-- 统计口径：按单位去重，只累计当前参战表示的兵力。
function M.counted(r)
    local res = { units = 0, instances = 0, strength = 0 }
    for id in pairs(r.units) do
        local list = M.active(r, id)
        if #list > 0 then
            res.units = res.units + 1
            for _, inst in ipairs(list) do
                res.instances = res.instances + 1
                res.strength = res.strength + inst.strength
            end
        end
    end
    return res
end

-- 12.1.1 自愿拆分：团上展示板，各营上地图。
function M.split(r, unitId)
    M.markChanged()
    local u = M.unit(r, unitId)
    if u.form == "battalion" then
        return fail("already split")
    end
    if #u.battalions == 0 then
        return fail("no battalion representation")
    end
    local shares = {}
    for i, b in ipairs(u.battalions) do
        shares[i] = b.share
    end
    local total = u.regiment.strength
    local losses = u.regiment.base - total
    local parts, shortfall = M.splitStrength(shares, losses)
    for i, b in ipairs(u.battalions) do
        b.strength = parts[i]
        b.base = b.share
        b.losses = b.share - parts[i]
        b.state = "onmap"
    end
    u.regiment.state = "display"
    u.form = "battalion"
    return { ok = true, total = total, parts = parts, shortfall = shortfall }
end

-- 12.1.1 重组：各营上展示板，团回地图；兵力取各营之和。
function M.merge(r, unitId)
    M.markChanged()
    local u = M.unit(r, unitId)
    if u.form ~= "battalion" then
        return fail("not split")
    end
    local total = 0
    for _, b in ipairs(u.battalions) do
        total = total + b.strength
        b.state = "display"
    end
    u.regiment.strength = total
    u.regiment.losses = u.regiment.base - total
    u.regiment.state = "onmap"
    u.form = "regiment"
    return { ok = true, strength = total }
end

-- 12.1.2：团损失达 50% 必须立即拆分；9 个兵力点或更少的团不强制，玩家可保持团形态。
function M.mustSplit(r, unitId)
    local u = M.unit(r, unitId)
    if u.form ~= "regiment" then
        return { required = false, reason = "already split" }
    end
    if #u.battalions == 0 then
        return { required = false, reason = "no battalion representation" }
    end
    local losses = u.regiment.base - u.regiment.strength
    if u.regiment.base <= 9 then
        return { required = false, reason = "9 points or less", losses = losses }
    end
    if losses * 2 >= u.regiment.base then
        return { required = true, reason = "50% losses", losses = losses }
    end
    return { required = false, losses = losses }
end

-- 从当前表示扣损：营形态下每次取兵力最大者扣一点，仅用于未定位到具体算子的损失。
function M.applyLoss(r, unitId, n)
    M.markChanged()
    int(n, "losses")
    assert(n >= 0, "losses must not be negative")
    local list = M.active(r, unitId)
    if #list == 0 then
        return fail("no active representation")
    end
    local order = {}
    for i, inst in ipairs(list) do
        order[i] = inst
    end
    local applied, taken = 0, {}
    for _ = 1, n do
        table.sort(order, byStrength)
        local target = nil
        for _, inst in ipairs(order) do
            if inst.strength > 0 then
                target = inst
                break
            end
        end
        if not target then
            break
        end
        target.strength = target.strength - 1
        target.losses = target.losses + 1
        taken[target.id] = (taken[target.id] or 0) + 1
        applied = applied + 1
    end
    return { ok = true, applied = applied, taken = taken }
end

-- 针对某一枚算子的损失投递：备件与非当前表示拒收（T19）。
function M.applyLossInstance(r, instId, n)
    M.markChanged()
    int(n, "losses")
    local inst = M.instance(r, instId)
    if inst.repr == "copy" then
        return fail("backup piece does not take losses")
    end
    if not M.isActive(r, instId) then
        return fail("not the active representation")
    end
    local loss = math.min(n, inst.strength)
    inst.strength = inst.strength - loss
    inst.losses = inst.losses + loss
    return { ok = true, applied = loss, strength = inst.strength }
end

function M.canReactInstance(r, instId)
    local inst = r.instances[instId]
    if not inst then
        return false, "unknown instance"
    end
    if inst.repr == "copy" then
        return false, "backup piece does not react"
    end
    if not M.isActive(r, instId) then
        return false, "not the active representation"
    end
    if inst.strength <= 0 then
        return false, "no strength left"
    end
    return true
end

function M.canReact(r, unitId)
    for _, inst in ipairs(M.active(r, unitId)) do
        if M.canReactInstance(r, inst.id) then
            return true, inst.id
        end
    end
    return false, "no active representation"
end

function M.bind(r, guid, instId)
    M.markChanged()
    local inst = M.instance(r, instId)
    local holder = r.byGuid[guid]
    if holder and holder ~= instId then
        return fail("guid already bound to " .. holder)
    end
    if inst.guid and inst.guid ~= guid then
        return fail("instance already bound to " .. inst.guid)
    end
    r.byGuid[guid] = instId
    inst.guid = guid
    return { ok = true }
end

function M.unbind(r, guid)
    M.markChanged()
    local instId = r.byGuid[guid]
    if not instId then
        return fail("guid not bound")
    end
    local inst = r.instances[instId]
    if inst and inst.guid == guid then
        inst.guid = nil
    end
    r.byGuid[guid] = nil
    return { ok = true, instance = instId }
end

-- 重绑只改映射：兵力、损失、状态原样保留。
function M.rebind(r, guid, instId)
    M.markChanged()
    local inst = M.instance(r, instId)
    local released = nil
    local holder = r.byGuid[guid]
    if holder and holder ~= instId then
        local old = r.instances[holder]
        if old and old.guid == guid then
            old.guid = nil
        end
        released = holder
    end
    if inst.guid and inst.guid ~= guid then
        r.byGuid[inst.guid] = nil
    end
    r.byGuid[guid] = instId
    inst.guid = guid
    return {
        ok = true,
        preserved = true,
        released = released,
        strength = inst.strength,
        losses = inst.losses,
        state = inst.state,
    }
end

function M.resolve(r, guid)
    local instId = r.byGuid[guid]
    if not instId then
        return nil
    end
    return r.instances[instId]
end

return M
