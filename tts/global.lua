-- Composition root. The builder injects the selected modules.
return function(dice, night, policy, fire, fireGroups, casualties, fireState, pieceDefinitions)
    local api = {}
    local liveFireState = nil
    api.shiftRoll = dice.shift
    api.resolveFire = fire.resolve
    api.resolveFireGroup = function(input)
        return fireGroups.resolve(input, fire)
    end
    api.resolveCasualties = casualties.resolve
    api.chooseCasualtyDecision = casualties.choose
    function api.applyCasualtyPlan(plan)
        if not liveFireState then return {ok=false, reason="fire_state_not_initialized"} end
        if type(plan) ~= "table" or plan.status ~= "resolved" then
            return {ok=false, reason="casualty_plan_not_resolved"}
        end
        local applied = {}
        for _,decision in ipairs(plan.decisions or {}) do
            if decision.type == "close_hex" and decision.guid then
                local piece = liveFireState.get(decision.guid)
                if piece then
                    local occupied = piece.occupiedHexes or {piece.hex}
                    local remaining = {}
                    for _,hex in ipairs(occupied) do if hex ~= decision.hex then remaining[#remaining+1]=hex end end
                    local update = liveFireState.update(decision.guid,{occupiedHexes=remaining,hex=remaining[1]})
                    if not update.ok then return {ok=false,reason=update.reason} end
                end
            elseif decision.type == "presentation_selected" and decision.guid then
                local update = liveFireState.update(decision.guid,{presentation=decision.presentation})
                if not update.ok then return {ok=false,reason=update.reason} end
            end
        end
        for _,change in ipairs(plan.allocations or {}) do
            local guid = change.guid
            if not guid then return {ok=false, reason="casualty_guid_missing"} end
            local result = liveFireState.applyCasualtyChange(guid, change)
            if not result.ok then return {ok=false, reason=result.reason, applied=applied} end
            applied[#applied+1] = result
        end
        return {ok=true, applied=applied, morale_checks=plan.morale_checks,
            stack_morale_check=plan.stack_morale_check}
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
