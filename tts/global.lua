-- Composition root. The builder injects the selected modules.
return function(dice, night, policy, fire)
    local api = {}
    api.shiftRoll = dice.shift
    api.resolveFire = fire.resolve

    function api.nightCavalry(unit)
        return night.cavalry(unit, policy)
    end

    return api
end
