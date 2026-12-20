-- Infantry fire-defense values transcribed from Moscowa supplement, p.1.
-- Unsupported terrain/formation combinations are deliberately absent.
return {
    id = "moscowa-infantry-fire-defense",
    version = "Moscowa-supplement-v1",
    terrain = {
        plain = "平地",
        village = "村庄/农庄/果园/耕地/灌木",
        forest_swamp = "森林/沼泽",
        special_building = "特殊建筑",
        earthwork = "土垒",
        redoubt_front_flank = "大多面堡"
    },
    values = {
        column = { plain=6, village=7 },
        line = { plain=9, village=9 },
        square = { plain=6, village=7 },
        skirmish = { plain=14, village=15, forest_swamp=16 },
        general = { forest_swamp=10, special_building=12, earthwork=12,
            redoubt_front_flank=16 },
        disorder = { plain=8, village=10, forest_swamp=12,
            special_building=14, earthwork=12, redoubt_front_flank=16 },
        pgd = { plain=14, village=16, forest_swamp=16,
            special_building=16, earthwork=12, redoubt_front_flank=16 }
    },
    notes = {
        "方阵兵力超过9点时防御力减少到4。",
        "大多面堡正面/侧面分别使用16/12；此处 redoubt_front_flank=16 为正面值，侧面由调用方显式传入12。",
        "进入特殊地形会使单位强制变为通用阵型。"
    }
}
