-- Composition root. The builder injects the selected modules.
-- 纯 Lua 模块在这里装配；真实 TTS 回调由生成包顶层包装函数转入 onGlobalEvent，
-- 已有 Global 回调由包装函数保留并继续分发。
return function(dice, night, policy, tts)
    local api = {}
    api.shiftRoll = dice.shift

    function api.nightCavalry(unit)
        return night.cavalry(unit, policy)
    end

    if tts then
        api.session = tts.session
        api.panel = tts.panel
        api.opportunity = tts.opportunity
        api.fire = tts.fire
        api.shooting = tts.shooting
        api.artillery = tts.artillery
        api.coords = tts.coords
        api.adapter = tts.adapter
        api.roster = tts.roster
        api.pending = tts.pending
        api.titleBindings = tts.bindings or {}
        api.adapterInstance = nil
        api.pendingLoad = nil

        -- TTS 在 Global 加载后立即调用 onLoad；若适配器尚未安装，先留住存档串，
        -- 等 createAdapter 拿到 roster 状态后再恢复，不丢待决决定与骰点。
        function api.onGlobalEvent(name, ...)
            local instance = api.adapterInstance
            if not instance then
                if name == "onLoad" then
                    local saved = ...
                    if saved ~= nil and saved ~= "" then
                        api.pendingLoad = saved
                    end
                end
                return nil
            end
            return instance:dispatch(name, ...)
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
    end

    return api
end