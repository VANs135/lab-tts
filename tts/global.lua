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
        api.assault = tts.assault
        api.assaultCombatFactory = tts.assaultCombatFactory
        api.assaultMeleeFactory = tts.assaultMeleeFactory
        api.assaultModifiers = tts.assaultModifiers
        api.assaultReserves = tts.assaultReserves
        api.assaultResults = tts.assaultResults
        api.assaultMeleeTable = tts.assaultMeleeTable
        api.assaultUnitModifiers = tts.assaultUnitModifiers
        api.moraleLevel = tts.moraleLevel
        api.moraleTracks = tts.moraleTracks
        api.reformFactory = tts.reformFactory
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

    return api
end