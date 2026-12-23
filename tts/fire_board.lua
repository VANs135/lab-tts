-- 炮兵签 / 射击环节的"双方各自指定、双方确认后同时结算"常驻面板。
--
-- 规则依据：
--   8.9  行动签——"从杯中抽出该签的玩家所属的一方先行动""炮兵射击签视为同时"；
--   15.5 交手视作同时发生，以开始时的实力结算；
--   15.4.1 射击环节一个格子只能被有意选为目标一次（炮兵签不适用）；
--   18.5  同格炮兵必须打同一目标且弹道相同；无将领时只有一个合法目标则只能一门射击。
--
-- 只处理状态与面板，不接触 TTS 对象；GUID / 格号在此均为不透明字符串。
local M = {}

local VALID_SIDE = { FR = true, RU = true }

local function fail(reason, extra)
    local base = { ok = false, reason = reason }
    if type(extra) == "table" then
        for key, value in pairs(extra) do
            base[key] = value
        end
    end
    return base
end

local function escape(text)
    return tostring(text or "")
        :gsub("&", "&amp;")
        :gsub("<", "&lt;")
        :gsub(">", "&gt;")
        :gsub('"', "&quot;")
end

local function textLine(id, body, color)
    return string.format(
        '<Text id="%s" fontSize="13" alignment="MiddleLeft" color="%s" resizeTextForBestFit="true">%s</Text>',
        id, escape(color or "#F0E6D0"), escape(body))
end

local function buttonXml(index, value, label)
    return string.format(
        '<Button id="labFireBtn%d" onClick="labPanelClick" value="%s" width="150" height="34" fontSize="13">%s</Button>',
        index, escape(value), escape(label))
end

local runtime = {}
runtime.__index = runtime

-- opts: {ui=, sides={"FR","RU"}, labels=, panelId=, order={"FR","RU"},
--        mode="phase"|"chit", validator=function(side,shooter,target), onSettle=function(state)}
function M.new(opts)
    opts = opts or {}
    local self = setmetatable({}, runtime)
    self.ui = opts.ui
    self.panelId = opts.panelId or "labFireBoard"
    self.labels = opts.labels or { FR = "法军", RU = "俄军" }
    self.mode = opts.mode or "phase"
    self.validator = opts.validator
    self.onSettle = opts.onSettle
    self.order = opts.order or { "FR", "RU" }
    self.sides = {}
    for _, side in ipairs(self.order) do
        assert(VALID_SIDE[side], "unknown side " .. tostring(side))
        self.sides[side] = { shots = {}, confirmed = false, order = {} }
    end
    self.pending = nil       -- {side=, shooter=}
    self.settled = false
    self.message = nil
    return self
end

function M.isSide(side)
    return VALID_SIDE[side] == true
end

-- 把面板快照转成 beginTitleFirePhase 的玩家层声明，并在此处落三条硬校验：
--   15.4.1 射击环节一格只能被有意选为目标一次（炮兵签不适用）；
--   15.5.1 射程内有相邻敌格时必须打相邻格（炮兵签无此规定）；
--   18.5   同一格内的炮兵必须打同一目标。
-- ctx: {id, finish_side, mode, resolveTarget(hex)->{guid,stack,...},
--       resolveShooter(guid)->{hex}, adjacent(a,b), adjacentEnemy(hex),
--       seenTargets={hex=true}（本环节已被选过的目标格）}
function M.toPhaseSpec(payload, ctx)
    if type(payload) ~= "table" or type(payload.sides) ~= "table" then
        return fail("fire_board_payload_missing")
    end
    if type(ctx) ~= "table" or type(ctx.id) ~= "string" or ctx.id == "" then
        return fail("fire_phase_id_missing")
    end
    local mode = ctx.mode or payload.mode or "phase"
    local seen = {}
    for hex in pairs(ctx.seenTargets or {}) do
        seen[hex] = true
    end
    local targets, targetByHex, shooters, shooterByGuid = {}, {}, {}, {}
    local sameHexTarget = {}
    for _, side in ipairs(payload.order or {}) do
        for _, shot in ipairs(payload.sides[side] or {}) do
            local shooter = ctx.resolveShooter and ctx.resolveShooter(shot.shooter) or nil
            if not shooter or not shooter.hex then
                return fail("fire_board_shooter_position_unknown", { shooter = shot.shooter })
            end
            if shooter.side and shooter.side ~= side then
                return fail("fire_board_shooter_side_mismatch", { shooter = shot.shooter })
            end
            -- 同格限制按条文分开引：
            --   射击环节 15.5.2「一个格子在一个射击环节中只能射击一次」（方阵、骑兵散兵例外）；
            --   炮兵签   18.5「一叠完全由炮兵单位组成时…必须射击同一目标，弹道路径相同」。
            local previous = sameHexTarget[shooter.hex]
            if previous and previous ~= shot.target then
                if mode == "chit" then
                    return fail("same_hex_artillery_same_target_required", { hex = shooter.hex })
                end
                return fail("same_hex_single_attack_required", { hex = shooter.hex })
            end
            sameHexTarget[shooter.hex] = shot.target
            -- 15.5.1 例外：条文是"若有可能，所有单位都必须射击相邻单位"。因此只有
            -- 相邻格确实构成合法目标（射程／射击弧／LOS 由调用方判定）时才强制相邻；
            -- 缺该项判定时不强制，避免把"打不到的相邻敌军"当成禁止理由。
            if mode ~= "chit" and ctx.adjacentEnemy and ctx.adjacentEnemy(shooter.hex, side) then
                local adjacentIsShootable = ctx.isLegalTarget and ctx.isLegalTarget(shooter.hex, side, shot.target) == true
                if adjacentIsShootable and not (ctx.adjacent and ctx.adjacent(shooter.hex, shot.target)) then
                    return fail("adjacent_target_required", { shooter = shot.shooter })
                end
            end
            -- 15.4.1：一格一环节只被有意选一次（仅射击环节）
            if mode ~= "chit" and seen[shot.target] then
                return fail("target_already_fired_this_phase", { hex = shot.target })
            end
            seen[shot.target] = true
            if shooterByGuid[shot.shooter] then
                return fail("duplicate_shooter_declaration", { shooter = shot.shooter })
            end
            shooterByGuid[shot.shooter] = true
            shooters[#shooters + 1] = { guid = shot.shooter, target_hex = shot.target }
            if not targetByHex[shot.target] then
                local target = ctx.resolveTarget and ctx.resolveTarget(shot.target) or nil
                if not target or not target.guid then
                    return fail("fire_board_target_unit_unknown", { hex = shot.target })
                end
                targetByHex[shot.target] = target
                local entry = { guid = target.guid }
                if target.stack then
                    entry.stack = target.stack
                    entry.stack_order_reviewed = target.stack_order_reviewed
                    entry.stack_evidence = target.stack_evidence
                end
                if target.mixed then
                    entry.mixed = true
                end
                targets[#targets + 1] = entry
            end
        end
    end
    if #shooters == 0 then
        return fail("fire_board_no_designation")
    end
    return {
        ok = true,
        spec = {
            id = ctx.id,
            finish_side = ctx.finish_side,
            targets = targets,
            shooters = shooters,
            opts = ctx.opts,
            coordination = ctx.coordination,
            inject = ctx.inject or {},
            map = ctx.map,
        },
    }
end

-- 两击序列的第一步：选中自己的射击单位。
function runtime:selectShooter(side, shooter)
    if self.settled then
        return fail("fire_board_already_settled")
    end
    if not VALID_SIDE[side] then
        return fail("fire_board_unknown_side", { side = side })
    end
    if type(shooter) ~= "string" or shooter == "" then
        return fail("fire_board_shooter_required")
    end
    if self.sides[side].confirmed then
        return fail("fire_board_side_confirmed", { side = side })
    end
    self.pending = { side = side, shooter = shooter }
    self.message = string.format("%s：已选射手指向目标", self.labels[side] or side)
    return { ok = true, pending = { side = side, shooter = shooter } }
end

-- 两击序列的第二步：指定目标格。同一射手再次指定即覆盖。
function runtime:designate(side, shooter, target)
    if self.settled then
        return fail("fire_board_already_settled")
    end
    local bucket = self.sides[side]
    if not bucket then
        return fail("fire_board_unknown_side", { side = side })
    end
    if bucket.confirmed then
        return fail("fire_board_side_confirmed", { side = side })
    end
    if type(shooter) ~= "string" or shooter == "" or type(target) ~= "string" or target == "" then
        return fail("fire_board_designation_incomplete")
    end
    if self.validator then
        local verdict = self.validator(side, shooter, target, self)
        if type(verdict) == "table" and verdict.ok == false then
            return verdict
        end
    end
    bucket.byShooter = bucket.byShooter or {}
    if bucket.byShooter[shooter] then
        bucket.shots[bucket.byShooter[shooter]].target = target
        self.message = string.format("%s：改指定 %s → %s", self.labels[side] or side, shooter, target)
    else
        bucket.shots[#bucket.shots + 1] = { shooter = shooter, target = target }
        bucket.byShooter[shooter] = #bucket.shots
        bucket.order[#bucket.order + 1] = shooter
        self.message = string.format("%s：指定 %s → %s", self.labels[side] or side, shooter, target)
    end
    self.pending = nil
    self.lastShooter, self.lastShooterSide = shooter, side
    return { ok = true, count = #bucket.shots }
end

function runtime:clearShot(side, shooter)
    if self.settled then
        return fail("fire_board_already_settled")
    end
    local bucket = self.sides[side]
    if not bucket then
        return fail("fire_board_unknown_side", { side = side })
    end
    if bucket.confirmed then
        return fail("fire_board_side_confirmed", { side = side })
    end
    local index = bucket.byShooter and bucket.byShooter[shooter]
    if not index then
        return fail("fire_board_shot_not_found", { shooter = shooter })
    end
    table.remove(bucket.shots, index)
    bucket.byShooter = {}
    for i, shot in ipairs(bucket.shots) do
        bucket.byShooter[shot.shooter] = i
    end
    self.message = string.format("%s：撤销 %s", self.labels[side] or side, shooter)
    return { ok = true, count = #bucket.shots }
end

function runtime:confirm(side)
    if self.settled then
        return fail("fire_board_already_settled")
    end
    local bucket = self.sides[side]
    if not bucket then
        return fail("fire_board_unknown_side", { side = side })
    end
    bucket.confirmed = true
    self.message = string.format("%s：已确认", self.labels[side] or side)
    return { ok = true, confirmed = true, ready = self:bothConfirmed() }
end

-- 操作层约定（原文未规定）：另一方确认前可撤回，避免一方点错废掉整回合。
function runtime:unconfirm(side)
    if self.settled then
        return fail("fire_board_already_settled")
    end
    local bucket = self.sides[side]
    if not bucket then
        return fail("fire_board_unknown_side", { side = side })
    end
    bucket.confirmed = false
    self.message = string.format("%s：已取消确认", self.labels[side] or side)
    return { ok = true, confirmed = false, ready = false }
end

function runtime:bothConfirmed()
    for _, side in ipairs(self.order) do
        if not self.sides[side].confirmed then
            return false
        end
    end
    return true
end

function runtime:count(side)
    local bucket = self.sides[side]
    return bucket and #bucket.shots or 0
end

-- 双方都确认后才允许结算；返回一份与面板解耦的快照。
function runtime:settle()
    if self.settled then
        return fail("fire_board_already_settled")
    end
    if not self:bothConfirmed() then
        return fail("fire_board_waiting_other_side", {
            FR = { confirmed = self.sides.FR and self.sides.FR.confirmed or false },
            RU = { confirmed = self.sides.RU and self.sides.RU.confirmed or false },
        })
    end
    local payload = { mode = self.mode, sides = {}, order = {} }
    for _, side in ipairs(self.order) do
        local shots = {}
        for _, shot in ipairs(self.sides[side].shots) do
            shots[#shots + 1] = { shooter = shot.shooter, target = shot.target, side = side }
        end
        payload.sides[side] = shots
        payload.order[#payload.order + 1] = side
    end
    if self.onSettle then
        local verdict = self.onSettle(payload, self)
        if type(verdict) == "table" and verdict.ok == false then
            return verdict
        end
    end
    self.settled = true
    self.message = "双方已确认，结算完成"
    return { ok = true, payload = payload }
end

function runtime:reset()
    for _, side in ipairs(self.order) do
        self.sides[side] = { shots = {}, confirmed = false, order = {} }
    end
    self.pending = nil
    self.settled = false
    self.message = nil
    return { ok = true }
end

function runtime:xml()
    local leftColor, rightColor = "#CFE3FF", "#FFD9D9"
    local xml = {
        string.format('<Panel id="%s" active="true" rectAlignment="UpperLeft" width="560" height="300">',
            escape(self.panelId)),
        '<HorizontalLayout childForceExpandHeight="true" spacing="6" padding="8">',
    }
    local index = 0
    for _, side in ipairs(self.order) do
        local bucket = self.sides[side]
        local color = side == "FR" and leftColor or rightColor
        xml[#xml + 1] = string.format('<VerticalLayout childForceExpandWidth="true" spacing="4">')
        xml[#xml + 1] = textLine("labFireTitle" .. side,
            string.format("%s · %d 项 · %s", self.labels[side] or side, #bucket.shots,
                bucket.confirmed and "已确认" or "指定中"), color)
        for i, shot in ipairs(bucket.shots) do
            xml[#xml + 1] = textLine(string.format("labFireShot%s%d", side, i),
                string.format("%d. %s → %s", i, tostring(shot.shooter), tostring(shot.target)), color)
        end
        index = index + 1
        xml[#xml + 1] = buttonXml(index, "fire|confirm:" .. side, bucket.confirmed and "取消确认" or "确认")
        index = index + 1
        xml[#xml + 1] = buttonXml(index, "fire|clear:" .. side, "清空本项")
        xml[#xml + 1] = '</VerticalLayout>'
    end
    xml[#xml + 1] = '</HorizontalLayout>'
    if self.message then
        xml[#xml + 1] = textLine("labFireMsg", self.message)
    end
    if self:bothConfirmed() and not self.settled then
        index = index + 1
        xml[#xml + 1] = buttonXml(index, "fire|settle", "同时结算")
    elseif self.settled then
        xml[#xml + 1] = textLine("labFireDone", "本回合射击已结算")
    end
    xml[#xml + 1] = '</Panel>'
    return table.concat(xml)
end

function runtime:render()
    if not self.ui or type(self.ui.setXml) ~= "function" then
        return fail("UI.setXml unavailable")
    end
    local ok, err = pcall(self.ui.setXml, self:xml())
    if not ok then
        return fail("ui write failed: " .. tostring(err))
    end
    if type(self.ui.show) == "function" then
        pcall(self.ui.show, self.panelId)
    end
    return { ok = true, xml = self:xml(), panelId = self.panelId }
end

function runtime:hide()
    if self.ui and type(self.ui.hide) == "function" then
        pcall(self.ui.hide, self.panelId)
    end
    return { ok = true }
end

-- 按钮回调：只认 "fire|" 前缀，其余交回原面板。
function runtime:onClick(playerColor, value)
    local raw = tostring(value or "")
    local prefix = "fire|"
    if raw:sub(1, #prefix) ~= prefix then
        return nil
    end
    local rest = raw:sub(#prefix + 1)
    local verb, argument = rest:match("^(%w+):(.+)$")
    if not verb then
        verb = rest
    end
    local result
    if verb == "confirm" then
        local bucket = self.sides[argument]
        if not bucket then
            return fail("fire_board_unknown_side", { side = argument })
        end
        result = bucket.confirmed and self:unconfirm(argument) or self:confirm(argument)
    elseif verb == "clear" then
        if self.lastShooter and self.lastShooterSide == argument then
            result = self:clearShot(argument, self.lastShooter)
        else
            return fail("fire_board_nothing_to_clear", { side = argument })
        end
    elseif verb == "settle" then
        result = self:settle()
    else
        return fail("fire_board_unknown_action", { value = raw })
    end
    result.panel = self:render()
    return result
end

-- 桌面点选：第一次点自己的单位记为射手，第二次点敌方堆叠即完成一次指定。
function runtime:objectPicked(side, guid, hexOf, isFriendly)
    if self.settled then
        return fail("fire_board_already_settled")
    end
    if not VALID_SIDE[side] then
        return fail("fire_board_unknown_side", { side = side })
    end
    if self.pending and self.pending.side == side and self.pending.shooter ~= guid
            and isFriendly == false then
        local target = type(hexOf) == "function" and hexOf(guid) or hexOf
        local shot = self:designate(side, self.pending.shooter, target)
        if shot.ok then
            self.lastShooter, self.lastShooterSide = self.pending.shooter, side
        end
        shot.panel = self:render()
        return shot
    end
    if isFriendly then
        local picked = self:selectShooter(side, guid)
        picked.panel = self:render()
        return picked
    end
    return fail("fire_board_pick_friendly_first", { guid = guid })
end

return M