-- Composition root. The builder injects the selected modules.
return function(dice, night, policy, fire, fireGroups, fireState, pieceDefinitions)
    local api = {}
    local liveFireState = nil
    api.shiftRoll = dice.shift
    api.resolveFire = fire.resolve
    api.resolveFireGroup = function(input)
        return fireGroups.resolve(input, fire)
    end
    api.newFireState = fireState.new

    function api.initializeFireState(adapter, saved)
        liveFireState = fireState.new(adapter, saved)
        for guid, definition in pairs(pieceDefinitions or {}) do
            if not liveFireState.get(guid) then liveFireState.register(guid, definition) end
        end
        return {ok=true, registered=liveFireState.snapshot()}
    end

    function api.updateFirePiece(guid, patch)
        if not liveFireState then return {ok=false, reason="fire_state_not_initialized"} end
        return liveFireState.update(guid, patch)
    end

    function api.applyFireLoss(guid, losses)
        if not liveFireState then return {ok=false, reason="fire_state_not_initialized"} end
        return liveFireState.applyLoss(guid, losses)
    end

    function api.getFirePiece(guid)
        if not liveFireState then return nil end
        return liveFireState.get(guid)
    end

    function api.saveFireState()
        if not liveFireState then return "" end
        return liveFireState.save()
    end

    function api.nightCavalry(unit)
        return night.cavalry(unit, policy)
    end

    return api
end
