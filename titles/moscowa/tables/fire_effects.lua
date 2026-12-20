-- Moscowa supplement p.1: infantry firing coefficients by nationality/class.
-- "printed" means use the unit's printed fire value. NP means cannot fire.
return {
    id = "moscowa-infantry-fire-effects",
    version = "Moscowa-supplement-v1",
    coefficients = {
        FR = {
            line_engineer = { line=3, square=3, column="printed", general="printed", skirmish=false },
            light = { line=3, square=3, column="printed", general="printed", skirmish=3 },
            guard_grenadier = { line=5, square=5, column="printed", general="printed", skirmish=false },
            guard_hunter = { line=5, square=5, column="printed", general="printed", skirmish=5 },
            guard_voltigeur_sniper_fusilier = { line=4, square=4, column="printed", general="printed", skirmish=4 },
            ally_line = { line=4, square=4, column="printed", general="printed", skirmish=false },
            ally_light = { line=4, square=4, column="printed", general="printed", skirmish=3 },
            ally_reserve = { line=3, square=3, column="printed", general="printed", skirmish=false },
            ally_light_misc = { line=3, square=3, column="printed", general="printed", skirmish=3 }
        },
        RU = {
            firelock = { line=3, square=3, column="printed", general="printed", skirmish=false },
            grenadier = { line=4, square=3, column="printed", general="printed", skirmish=false },
            hunter = { line=3, square=3, column="printed", general="printed", skirmish=3 },
            guards = { line=4, square=4, column="printed", general="printed", skirmish=false },
            guard_hunter = { line=4, square=4, column="printed", general="printed", skirmish=4 },
            militia = { line=false, square=false, column="printed", general="printed", skirmish=false }
        }
    }
}
