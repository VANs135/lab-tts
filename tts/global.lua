-- Composition root. The builder injects the selected modules.
return function(dice, night, policy)
    local api = {}
    api.shiftRoll = dice.shift

    function api.nightCavalry(unit)
        return night.cavalry(unit, policy)
    end

    return api
end
