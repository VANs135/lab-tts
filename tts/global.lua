-- Composition root. The builder injects the selected modules.
return function(dice, night, policy, fire, fireGroups, fireState)
    local api = {}
    api.shiftRoll = dice.shift
    api.resolveFire = fire.resolve
    api.resolveFireGroup = function(input)
        return fireGroups.resolve(input, fire)
    end
    api.newFireState = fireState.new

    function api.nightCavalry(unit)
        return night.cavalry(unit, policy)
    end

    return api
end
