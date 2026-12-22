-- Composition root. The builder injects the selected modules.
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
    end

    return api
end