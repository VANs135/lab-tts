-- Composition root and data entry. The builder injects the selected modules and
-- a bundle table; this layer never opens files or touches a TTS save.
local function parseCsv(text)
    if text:sub(1, 3) == "\239\187\191" then
        text = text:sub(4)
    end
    local records, row, field = {}, {}, {}
    local inQuotes = false
    local function addField()
        row[#row + 1] = table.concat(field)
        field = {}
    end
    local function addRecord()
        addField()
        if not (#row == 1 and row[1] == "") then
            records[#records + 1] = row
        end
        row = {}
    end
    local i, n = 1, #text
    while i <= n do
        if inQuotes then
            local q = text:find('"', i, true)
            if not q then
                field[#field + 1] = text:sub(i)
                i = n + 1
            else
                if q > i then
                    field[#field + 1] = text:sub(i, q - 1)
                end
                if text:sub(q + 1, q + 1) == '"' then
                    field[#field + 1] = '"'
                    i = q + 2
                else
                    inQuotes = false
                    i = q + 1
                end
            end
        else
            local p = text:find('[,"\r\n]', i)
            if not p then
                field[#field + 1] = text:sub(i)
                i = n + 1
            else
                if p > i then
                    field[#field + 1] = text:sub(i, p - 1)
                end
                local ch = text:sub(p, p)
                if ch == '"' then
                    if #field == 0 then
                        inQuotes = true
                    else
                        field[#field + 1] = '"'
                    end
                    i = p + 1
                elseif ch == ',' then
                    addField()
                    i = p + 1
                else
                    if ch == '\r' and text:sub(p + 1, p + 1) == '\n' then
                        i = p + 2
                    else
                        i = p + 1
                    end
                    addRecord()
                end
            end
        end
    end
    if inQuotes then
        error("unterminated quoted CSV field")
    end
    if #field > 0 or #row > 0 then
        addRecord()
    end
    local headers = records[1] or {}
    local rows = {}
    for r = 2, #records do
        local record = records[r]
        local obj = {}
        local count = math.max(#headers, #record)
        for c = 1, count do
            local key = headers[c]
            if key == nil or key == "" then
                key = tostring(c)
            end
            if obj[key] == nil then
                obj[key] = record[c] or ""
            end
        end
        rows[#rows + 1] = obj
    end
    return { headers = headers, rows = rows, count = #rows }
end

-- Composition root. The builder injects selected modules and packaged data.
return function(dice, night, policy, tts, bundle)
    local api = {}
    api.shiftRoll = dice.shift

    function api.nightCavalry(unit)
        return night.cavalry(unit, policy)
    end

    local meta = bundle and bundle.meta or {
        id = "unknown",
        title = "unknown",
        displayName = "unknown",
        api = 1,
        dataPath = "",
    }
    local files = bundle and bundle.files or {}
    local documents = bundle and bundle.documents or {}
    local index = bundle and bundle.index or {}
    local csvCache = {}

    api.meta = meta
    api.id = meta.id
    api.title = meta.title or meta.id
    api.displayName = meta.displayName or meta.id
    api.dataPath = meta.dataPath or ""
    api.NULL = bundle and bundle.null or nil
    api.files = files
    api.documents = documents
    api.index = index

    local function resolve(path)
        if type(path) ~= "string" or path == "" then
            return nil
        end
        path = path:gsub("^%./", "")
        if files[path] ~= nil or documents[path] ~= nil then
            return path
        end
        if api.dataPath ~= "" then
            local candidate = api.dataPath .. "/" .. path
            if files[candidate] ~= nil or documents[candidate] ~= nil then
                return candidate
            end
        end
        return nil
    end

    function api.text(path)
        local key = resolve(path)
        if not key then
            return nil
        end
        return files[key]
    end

    function api.json(path)
        local key = resolve(path)
        if not key then
            return nil
        end
        return documents[key]
    end

    function api.csv(path)
        local key = resolve(path)
        if not key then
            return nil, "missing file " .. tostring(path)
        end
        local cached = csvCache[key]
        if cached ~= nil then
            return cached
        end
        local raw = files[key]
        if raw == nil then
            return nil, "not a text file " .. tostring(path)
        end
        local ok, parsed = pcall(parseCsv, raw)
        if not ok then
            return nil, parsed
        end
        csvCache[key] = parsed
        return parsed
    end

    api.tables = {}
    for _, entry in ipairs(index) do
        if entry.kind == "tables" and entry.format == "json" then
            local doc = documents[entry.path]
            if doc ~= nil then
                local stem = entry.path:match("([^/]+)%.json$")
                if stem and api.tables[stem] == nil then
                    api.tables[stem] = doc
                end
            end
        end
    end
    -- Only fill missing IDs: a compatibility/derived document sharing an ID
    -- with a real table file must not overwrite that file's stem entry.
    for _, entry in ipairs(index) do
        if entry.kind == "tables" and entry.format == "json" then
            local doc = documents[entry.path]
            if type(doc) == "table" and type(doc.id) == "string"
                    and api.tables[doc.id] == nil then
                api.tables[doc.id] = doc
            end
        end
    end

    function api.table(id)
        return api.tables[id]
    end

    api.data = {
        tables = api.tables,
        files = files,
        documents = documents,
        index = index,
    }

    api.modules = {}
    if tts then
        for name, value in pairs(tts) do
            api[name] = value
            api.modules[name] = value
        end
        if tts.reformFactory and tts.morale and tts.casualty and tts.moraleLevel and tts.opportunity then
            api.reform = tts.reformFactory.make({
                morale = tts.morale, casualty = tts.casualty,
                morale_level = tts.moraleLevel, opportunity = tts.opportunity
            })
        end
        if tts.assaultCombatFactory and tts.assaultMeleeFactory and tts.morale and tts.casualty and tts.assaultMeleeTable then
            api.assaultMelee = tts.assaultMeleeFactory.make({
                fire = tts.fire, casualty = tts.casualty, table = tts.assaultMeleeTable,
                unit_modifiers = tts.assaultUnitModifiers
            })
            api.assaultCombat = tts.assaultCombatFactory.make({
                shooting_factory = tts.shootingFactory, fire = tts.fire,
                casualty = tts.casualty, morale = tts.morale,
                melee = api.assaultMelee, assault_modifiers = tts.assaultModifiers
            })
        end
    end

    -- Keep title-specific scenario setup separate from the common registry.
    function api.titleMoveContext(step, unit, opts)
        assert(api.title_movement, "title movement module not bundled")
        return api.title_movement.context(api, step, unit, opts)
    end
    function api.newTitleMap(review)
        assert(api.title_map, "title map module not bundled")
        return api.title_map.fromBundle(api, review)
    end
    function api.newScenarioAssembly(opts)
        assert(api.title_scenarios and api.scenario, "scenario modules not bundled")
        local merged = {}
        for k, v in pairs(opts or {}) do merged[k] = v end
        merged.core = merged.core or api.scenario
        if merged.map and not merged.edgeIndex then merged.edgeIndex = merged.map.edgeIndex end
        return api.title_scenarios.new(merged)
    end
    api.titleBindings = tts and tts.bindings or {}
    api.adapterInstance = nil
    api.panelRuntime = nil
    api.pendingLoad = nil
    api.pendingPanelLoad = nil

    local eventAliases = {
        onObjectPickUp = "onObjectPickedUp",
        onObjectDrop = "onObjectDropped",
    }
    local function canonicalEvent(name)
        return eventAliases[name] or name
    end

    api.handlers = {}
    function api.onEvent(name, handler)
        api.handlers[canonicalEvent(name)] = handler
    end

    function api.onGlobalEvent(name, ...)
        local key = canonicalEvent(name)
        local instance = api.adapterInstance
        local panel = api.panelRuntime
        local handler = api.handlers[key]

        if key == "labPanelClick" then
            local playerColor, value, buttonId = ...
            local board = api.fireBoardRuntime
            if board and type(value) == "string" and value:sub(1, 5) == "fire|" then
                local boardResult = board:onClick(playerColor, value)
                if boardResult ~= nil then
                    return boardResult
                end
            end
            local panelResult = panel and panel:onButtonClick(playerColor, value, buttonId) or nil
            local handlerResult = type(handler) == "function" and handler(...) or nil
            if panelResult ~= nil then
                return panelResult
            end
            if handlerResult ~= nil then
                return handlerResult
            end
            return instance and instance:dispatch(key, ...) or nil
        end

        if key == "onLoad" then
            local saved = ...
            if saved ~= nil and saved ~= "" then
                if not instance then
                    api.pendingLoad = saved
                end
                if not panel then
                    api.pendingPanelLoad = saved
                end
            end
            local handlerResult = type(handler) == "function" and handler(...) or nil
            local panelResult = nil
            if panel and saved ~= nil and saved ~= "" then
                panelResult = panel:onLoad(saved)
                if panelResult and (panelResult.restored or panelResult.adapterOnly) then
                    if handlerResult ~= nil then
                        return handlerResult
                    end
                    return panelResult
                end
            end
            if instance then
                local dispatched = instance:dispatch(key, ...)
                if handlerResult == nil then
                    handlerResult = dispatched
                end
                return handlerResult
            end
            if handlerResult ~= nil then
                return handlerResult
            end
            return panelResult
        end

        local result = nil
        if type(handler) == "function" then
            result = handler(...)
        end

        if key == "onSave" and result == nil and panel then
            result = panel:onSave()
        end

        if instance then
            local dispatched = instance:dispatch(key, ...)
            if result == nil then
                result = dispatched
            end
        end
        return result
    end

    -- 注入作品常量（格网、锚点、容差）与运行期依赖（roster、state、runtime），
    -- 创建适配器实例并作为 Global 事件的统一收件人。
    function api.createAdapter(opts)
        opts = opts or {}
        local bindings = opts.bindings or api.titleBindings or {}
        local merged = {}
        for k, v in pairs(opts) do
            merged[k] = v
        end
        merged.coords = merged.coords or api.coords
        if merged.ruleUnits then
            merged.ruleMove = merged.ruleMove or api.moveFlow
            merged.move = merged.move or api.move
        end
        merged.bindings = bindings
        if merged.grid == nil then
            merged.grid = bindings.grid
        end
        if merged.anchors == nil then
            merged.anchors = bindings.anchors
        end
        if merged.edgeTolerance == nil then
            merged.edgeTolerance = bindings.edgeTolerance
        end
        local instance = api.adapter.new(merged)
        api.adapterInstance = instance
        if api.pendingLoad ~= nil then
            local saved = api.pendingLoad
            api.pendingLoad = nil
            local ok, loaded = pcall(instance.onLoad, instance, saved)
            instance.bootLoad = ok and loaded or { ok = false, reason = tostring(loaded) }
        end
        return instance
    end

    function api.installAdapter(opts)
        return api.createAdapter(opts)
    end

    -- 新增真实 TTS 面板装配（Issue #30）：注入 session/panel/runtime，
    -- 并自动复用当前 adapterInstance 与 rosterState。
    -- 18.5.1 将领事实（title 层数据）：面板用它核对炮兵将领的炮兵加成值。
    function api.setLeaderFacts(facts)
        assert(type(facts) == "table", "leader facts table required")
        api.leaderFacts = facts
    end

    function api.createPanelRuntime(opts)
        opts = opts or {}
        assert(type(api.assembly) == "table" and type(api.assembly.new) == "function",
            "panel assembly module not bundled")
        local merged = {}
        for k, v in pairs(opts) do
            merged[k] = v
        end
        if merged.leaderFacts == nil then
            merged.leaderFacts = api.leaderFacts
        end
        merged.session = merged.session or api.session
        merged.panel = merged.panel or api.panel
        if merged.adapterInstance == nil then
            merged.adapterInstance = api.adapterInstance
        end
        if merged.roster == nil then
            merged.roster = api.roster
        end
        if merged.rosterState == nil and api.adapterInstance then
            merged.rosterState = api.adapterInstance.rosterState
        end
        local runtime = api.assembly.new(merged)
        api.panelRuntime = runtime
        if runtime.sharedRuleUnits and runtime.adapter and api.reactionFlow then
            runtime.adapter.ruleReactionReceipt=function(step,plan) return api.reactionFlow.receipt(runtime,step,plan) end
            runtime.adapter.consumeRuleReaction=function(ids) api.reactionFlow.consume(runtime,ids) end
        end
        if api.pendingPanelLoad ~= nil then
            local saved = api.pendingPanelLoad
            api.pendingPanelLoad = nil
            local ok, loaded = pcall(runtime.onLoad, runtime, saved)
            runtime.bootLoad = ok and loaded or { ok = false, reason = tostring(loaded) }
        end
        return runtime
    end

    function api.installPanel(opts)
        return api.createPanelRuntime(opts)
    end

    function api.presentAssaultDeclaration(player,spec)
        return api.assaultFlow.declare(api,api.panelRuntime,player,spec)
    end
    function api.assaultStatus(assaultId)
        return api.assaultFlow.status(api,api.panelRuntime,assaultId)
    end
    function api.presentAssaultReserveCommit(player,spec)
        return api.assaultFlow.presentReserveCommit(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultReserveDecline(player,spec)
        return api.assaultFlow.presentReserveDecline(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultCheck(player,spec)
        return api.assaultFlow.presentCheck(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultFireRoll(player,spec)
        return api.assaultFlow.presentFireRoll(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultFireExchange(player,spec)
        return api.assaultFlow.presentExchange(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMelee(player,spec)
        return api.assaultFlow.presentMelee(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultResult(player,spec)
        return api.assaultFlow.presentResult(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultAdvance(player,spec)
        return api.assaultFlow.presentAdvance(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiCheck(player,spec)
        return api.assaultFlow.presentMultiCheck(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiFireRoll(player,spec)
        return api.assaultFlow.presentMultiFireRoll(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiExchange(player,spec)
        return api.assaultFlow.presentMultiExchange(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiMelee(player,spec)
        return api.assaultFlow.presentMultiMelee(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiBlank(player,spec)
        return api.assaultFlow.presentMultiBlank(api,api.panelRuntime,player,spec)
    end
    function api.presentAssaultMultiRetreat(player,spec)
        return api.assaultFlow.presentMultiRetreat(api,api.panelRuntime,player,spec)
    end

    function api.presentAssaultCleanup(player,spec)
        return api.assaultFlow.presentCleanup(api,api.panelRuntime,player,spec)
    end

    function api.presentLeaveZoneMorale(player,spec)
        return api.reactionFlow.presentMorale(api.morale,api.panelRuntime,player,spec)
    end
    function api.presentOpportunityDecline(player)
        return api.reactionFlow.presentDecline(api.panelRuntime,player)
    end
    function api.presentOpportunityFire(player,spec)
        return api.reactionFlow.presentFire(api,api.panelRuntime,player,spec)
    end
    function api.presentOpportunityMorale(player,spec)
        return api.reactionFlow.presentCasualtyMorale(api.morale,api.panelRuntime,player,spec)
    end

    function api.presentElimination(player,guid)
        return api.eliminationFlow.present(api.panelRuntime,player,guid)
    end

    function api.presentCavalryCharge(player,spec)
        return api.cavalryFlow.declareCharge(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryChargeMove(player,spec)
        return api.cavalryFlow.presentChargeMove(api,api.panelRuntime,player,spec)
    end
    function api.cavalryChargeStatus(chargeId)
        return api.cavalryFlow.chargeStatus(api,api.panelRuntime,chargeId)
    end
    function api.presentCavalryResist(player,spec)
        return api.cavalryFlow.presentResist(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryDefensiveFire(player,spec)
        return api.cavalryFlow.presentDefensiveFire(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryMelee(player,spec)
        return api.cavalryFlow.presentMelee(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryBounceMove(player,spec)
        return api.cavalryFlow.presentBounceMove(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryBounceMorale(player,spec)
        return api.cavalryFlow.presentBounceMorale(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryOutcome(player,spec)
        return api.cavalryFlow.presentOutcome(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryAdvance(player,spec)
        return api.cavalryFlow.presentAdvance(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryRecall(player,spec)
        return api.cavalryFlow.presentRecall(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryPursuit(player,spec)
        return api.cavalryFlow.presentPursuit(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryRegroup(player,spec)
        return api.cavalryFlow.presentRegroup(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryFinish(player,spec)
        return api.cavalryFlow.presentFinish(api,api.panelRuntime,player,spec)
    end
    function api.presentCavalryComplete(player,spec)
        return api.cavalryFlow.presentComplete(api.cavalry,api.panelRuntime,player,spec)
    end

    -- 炮兵签 / 射击环节：两方各自指定，双方确认后同时结算（8.9「视为同时」+ 15.5）。
    function api.openFireBoard(opts)
        opts = type(opts) == "table" and opts or {}
        local merged = {
            ui = api.ui,
            mode = opts.mode or "phase",
            labels = opts.labels,
            order = opts.order,
            validator = opts.validator,
            onSettle = opts.onSettle,
        }
        local board = api.fireBoard.new(merged)
        api.fireBoardRuntime = board
        board:render()
        return { ok = true, board = board }
    end
    function api.closeFireBoard()
        local board = api.fireBoardRuntime
        api.fireBoardRuntime = nil
        if board then
            board:hide()
        end
        return { ok = true }
    end
    -- 桌面点选：先点己方单位（记为射手），再点敌方堆叠即完成一次指定。
    function api.designateByPick(playerColor, guid, hexOf, isFriendly)
        local board = api.fireBoardRuntime
        if not board then
            return { ok = false, reason = "fire_board_not_open" }
        end
        local side = api.panelRuntime and api.panelRuntime:resolvePlayerSide(playerColor) or nil
        if not side then
            return { ok = false, reason = "unknown player color " .. tostring(playerColor) }
        end
        return board:objectPicked(side, guid, hexOf, isFriendly)
    end

    -- 双方确认后落地：快照 → 玩家层声明 → beginTitleFirePhase（同时结算由后者负责）。
    -- opts: {id, finish_side, opts, coordination, inject, map, seenTargets, stack_evidence}
    function api.settleFireBoard(opts)
        opts = type(opts) == "table" and opts or {}
        local board = api.fireBoardRuntime
        if not board then
            return { ok = false, reason = "fire_board_not_open" }
        end
        local adapter = api.adapterInstance
        if not adapter or type(adapter.positions) ~= "table" then
            return { ok = false, reason = "adapter_missing" }
        end
        local settled = board:settle()
        if not settled.ok then
            return settled
        end
        local adjacent
        adjacent = function(a, b)
            if not a or not b then
                return false
            end
            if adapter.coords and type(adapter.coords.adjacent) == "function" then
                return adapter.coords.adjacent(a, b, adapter.grid) == true
            end
            return false
        end
        local ctx = {
            id = opts.id,
            finish_side = opts.finish_side,
            mode = opts.mode or board.mode,
            opts = opts.opts,
            coordination = opts.coordination,
            inject = opts.inject,
            map = opts.map,
            seenTargets = opts.seenTargets,
            resolveShooter = function(guid)
                local hex = adapter.positions[guid]
                if not hex then
                    return nil
                end
                local st = api.panelRuntime and api.panelRuntime:unitState(guid) or nil
                return { hex = hex, side = st and st.side or nil }
            end,
            resolveTarget = function(hex)
                local stack = adapter:stackAt(hex)
                if not stack or stack.count == 0 then
                    return nil
                end
                local entry = { guid = stack.guids[1] }
                if stack.count > 1 then
                    entry.stack = stack.guids
                    local evidence = opts.stack_evidence and opts.stack_evidence[hex] or nil
                    if type(evidence) == "string" and evidence ~= "" then
                        entry.stack_order_reviewed = true
                        entry.stack_evidence = evidence
                    end
                end
                return entry
            end,
            adjacent = adjacent,
            adjacentEnemy = function(hex, side)
                for guid, otherHex in pairs(adapter.positions) do
                    if otherHex ~= hex and adjacent(hex, otherHex) then
                        local st = api.panelRuntime and api.panelRuntime:unitState(guid) or nil
                        if st and st.side and side and st.side ~= side then
                            return true
                        end
                    end
                end
                return false
            end,
        }
        local converted = api.fireBoard.toPhaseSpec(settled.payload, ctx)
        if not converted.ok then
            return converted
        end
        local begun = api.beginTitleFirePhase(converted.spec)
        if type(begun) == "table" then
            begun.spec = converted.spec
            -- 15.5.1 的"若有可能"要先判定相邻格是否构成合法目标（射程／射击弧／LOS）。
            -- 适配器目前没有 LOS 判定，shooting.lua 也明确不替玩家判 LOS，因此这里
            -- 不注入 ctx.isLegalTarget：宁可暂不管这条，也不把未判定的相邻敌军当作禁止理由。
            begun.adjacent_rule = "not_wired"
            begun.adjacent_rule_reason = "los_check_missing"
        end
        return begun
    end

    function api.beginTitleFirePhase(spec)
        local prepared=api.title_fire_tables.recipeWithArtillery(api,api.panelRuntime,spec)
        if not prepared.ok then return prepared end
        return api.beginFirePhase(prepared.spec)
    end
    function api.beginFirePhase(spec)
        return api.fireFlow.begin(api.shooting,api.panelRuntime,spec)
    end
    function api.resolveFireAttack(player,shot)
        return api.fireFlow.attack(api.shooting,api.panelRuntime,player,shot,api.artillery)
    end
    function api.resolveRicochetAttack(player,shot)
        return api.fireFlow.ricochet(api,api.panelRuntime,player,shot)
    end
    function api.presentFirePhase()
        return api.fireFlow.present(api.shooting,api.panelRuntime)
    end
    function api.presentFireMorale(player,request)
        return api.fireFlow.presentMorale(api.morale,api.panelRuntime,player,request,api.stacking)
    end
    function api.presentFireDisplacementDecline(player,spec)
        return api.fireFlow.declineDisplacement(api,api.panelRuntime,player,spec)
    end
    function api.presentFireDisplacement(player,spec)
        return api.fireFlow.displace(api,api.panelRuntime,player,spec)
    end
    function api.presentCaissonRetirement(player,spec)
        return api.fireFlow.retireCaisson(api.panelRuntime,player,spec)
    end
    function api.presentCaissonResupply(player,spec)
        return api.fireFlow.resupplyCaisson(api,api.panelRuntime,player,spec)
    end
    function api.presentCaissonReturn(player,spec)
        return api.fireFlow.returnCaisson(api,api.panelRuntime,player,spec)
    end
    function api.cancelFirePhase()
        return api.fireFlow.cancel(api.panelRuntime)
    end

    return api
end
