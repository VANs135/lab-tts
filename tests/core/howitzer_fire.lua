-- 通规 18.15（可选榴弹炮：曲射骨架、散射转发）、18.15.5／7.5.6 起火与灭火、
-- 18.14 弹药记账（含机会射击与专规通道豁免），以及「专规补给」差异契约（Issue #95 第一段）。
-- 数据纪律：本文件不含任何原版表值或站点坐标。所有夹具都是自造的最小合成表
-- （id 前缀 synth-、状态 proofread），并另造「未校读」夹具验证 blocked 分支；
-- 未校读的站点坐标一律走 blocked，用例只断言「报了缺什么」，不假装知道坐标。
local fire = dofile("core/an_xxx/engine/fire.lua")
local morale = dofile("core/an_xxx/rules/morale.lua")
local shootingMake = dofile("core/an_xxx/rules/shooting.lua")
local artilleryMake = dofile("core/an_xxx/rules/artillery.lua")
local howitzerMake = dofile("core/an_xxx/rules/howitzer_fire.lua")

local shooting = shootingMake({ fire = fire })
local artillery = artilleryMake({ fire = fire, shooting = shooting })
-- 主实例：注入 artillery（散射／射程段／弹药记账都转发它）与 morale（7.5.6 的士气检定）。
local hf = howitzerMake({ artillery = artillery, morale = morale })
-- 什么都不注入：验证「缺模块一律显式报缺」，不在本层复制一份查表实现。
local bare = howitzerMake({})

local checks = 0
local function check(label, condition)
    checks = checks + 1
    assert(condition, "榴弹炮／火灾用例失败：" .. label)
end

local function expect(out, status, reason, label)
    local ok = type(out) == "table" and out.status == status
    if reason ~= nil then ok = ok and out.reason == reason end
    check(label .. " → " .. status .. (reason and ("/" .. reason) or ""), ok)
end

-- T21：缺数据不得被当作 0／false；关键数值字段必须保持 nil。
local function nilNotZero(value, label)
    check(label, value == nil)
end

local function blockedWith(out, reason, table_name, label)
    local hit = false
    for index = 1, #(out.required or {}) do
        if out.required[index].table == table_name then hit = true end
    end
    check(label .. "（blocked=" .. reason .. "，required 列出 " .. table_name .. "）",
        out.status == "blocked" and out.blocked == true and out.reason == reason and hit)
end

-- 自造最小合成表 ------------------------------------------------------------------

local function synthetic(table_data, label)
    check("夹具「" .. label .. "」是自造最小合成表",
        type(table_data) == "table" and type(table_data.id) == "string"
            and table_data.id:sub(1, 6) == "synth-")
    return table_data
end

-- 18.7 射程段：artillery.band 只读 short／medium／long；status 是本层的校读声明。
local function synthRanges()
    return synthetic({ id = "synth-hf-ranges", version = 1, status = "proofread",
        short = 2, medium = 5, long = 8 }, "射程段")
end

local function synthRangesUnproofread()
    return synthetic({ id = "synth-hf-ranges-raw", version = 1,
        status = "transcribed_needs_proofread", short = 2, medium = 5, long = 8 }, "未校读射程段")
end

-- 曲射允许地形掩码（作品地形代码 → 是否允许曲射）。
local function synthAllowedTerrain()
    return synthetic({ id = "synth-hf-allowed-terrain", version = 1, status = "proofread",
        clear = true, town = true, forest = false }, "曲射允许地形")
end

-- 可燃地形掩码（专规侧注入，覆盖 18.15.5 的城镇／村庄口径）。
local function synthFlam()
    return synthetic({ id = "synth-hf-flammable", version = 1, status = "proofread",
        town = true, village = true, clear = false }, "可燃地形")
end

-- 大多面堡格集合 / 补给站格（坐标一律是自造的合成值，不是原版地图格号）。
local function synthRedoubt()
    return synthetic({ id = "synth-hf-redoubt", version = 1, status = "proofread",
        ["synth-hex-in"] = true, ["synth-hex-out"] = false }, "大多面堡格集合")
end

local function synthStations()
    return synthetic({ id = "synth-hf-stations", version = 1, status = "proofread",
        ["synth-station-a"] = true }, "补给站格")
end

-- 18.15.2 散射表：cells 版（direction + distance，与 artillery.howitzer 同形）。
local function synthDrift()
    return synthetic({ id = "synth-hf-drift", version = 1, status = "proofread", cells = {
        ["41"] = { kind = "result", code = "SYNTH-HF-DRIFT", direction = "synth_north", distance = 2 }
    } }, "散射表")
end

local function synthDriftSingle()
    return synthetic({ id = "synth-hf-drift-single", version = 1, status = "proofread", cells = {
        ["6"] = { kind = "result", code = "SYNTH-HF-DRIFT", direction = "synth_north", distance = 1 }
    } }, "单骰刻度散射表")
end

local function synthDriftNoDirection()
    return synthetic({ id = "synth-hf-drift-no-direction", version = 1, status = "proofread", cells = {
        ["41"] = { kind = "result", code = "SYNTH-HF-DRIFT", distance = 2 }
    } }, "无方向散射表")
end

local function synthDriftNoDistance()
    return synthetic({ id = "synth-hf-drift-no-distance", version = 1, status = "proofread", cells = {
        ["41"] = { kind = "result", code = "SYNTH-HF-DRIFT", direction = "synth_north" }
    } }, "无格数散射表")
end

local function synthDriftUnproofread()
    return synthetic({ id = "synth-hf-drift-raw", version = 1, status = "transcribed_needs_proofread",
        cells = { ["41"] = { kind = "result", direction = "synth_north", distance = 2 } } }, "未校读散射表")
end

local function synthSecondary()
    return synthetic({ id = "synth-hf-secondary", version = 1, status = "proofread", cells = {
        ["65"] = { kind = "result", code = "SYNTH-HF-BLAST", effects = { loss = 1 } }
    } }, "次级爆炸表")
end

local ON = { optional = { howitzer = true } }
local OFF = { optional = { howitzer = false } }

-- [1] 18.15.2 可选开关：默认关闭、白名单、类型、字典序（开／关两态都测） -----------------

local oDefault = hf.options()
expect(oDefault, "ok", nil, "options() 缺省")
check("缺省不启用任何可选项", next(oDefault.optional) == nil)
check("本层只登记 howitzer（18.15.2）", #oDefault.trace.supported == 1
    and oDefault.trace.supported[1] == "howitzer" and oDefault.trace.layer == "howitzer_fire")
local oEmpty = hf.options({ optional = {} })
check("optional = {} 不等于开启", oEmpty.status == "ok" and next(oEmpty.optional) == nil)
local oNil = hf.options(nil)
check("opts = nil 等于默认关闭", oNil.status == "ok" and next(oNil.optional) == nil)
local oOn = hf.options(ON)
check("显式 true 才启用", oOn.status == "ok" and oOn.optional.howitzer == true)
local oOff = hf.options(OFF)
check("显式 false 只记进 explicit_off", oOff.status == "ok"
    and oOff.explicit_off[1] == "howitzer" and oOff.optional.howitzer == nil)
-- 本层与射击层各自持有 OPTIONAL_RULES，互不合并：first_fire 属射击层，本层必须拒绝。
local oOtherLayer = hf.options({ optional = { first_fire = true } })
expect(oOtherLayer, "invalid", "unknown_optional_rule", "别的层的开关名（first_fire）在本层是未登记名")
check("未登记名回报名字", oOtherLayer.optional_rule == "first_fire")
local oVolunteer = hf.options({ optional = { volunteer_gunners = true } })
expect(oVolunteer, "invalid", "unknown_optional_rule", "18.13 志愿炮手不是可选条文")
local oBad = hf.options({ optional = { howitzer = "yes" } })
expect(oBad, "invalid", "optional_rule_must_be_boolean", "非布尔取值")
check("非布尔取值回报名字", oBad.optional_rule == "howitzer")
expect(hf.options({ optional = { howitzer = 1 } }), "invalid", "optional_rule_must_be_boolean", "数字取值")
local oOrder = hf.options({ optional = { zzz = true, aaa = true } })
check("错误按规则名字典序报出", oOrder.status == "invalid" and oOrder.optional_rule == "aaa")
expect(hf.options("howitzer"), "invalid", "opts_must_be_a_table", "opts 非表")
expect(hf.options({ optional = true }), "invalid", "opts_optional_must_be_a_table", "optional 非表")
expect(hf.options({ optional = { [1] = true } }), "invalid", "optional_rule_name_must_be_a_string",
    "规则名非字符串")

-- [2] 冻结进快照：照抄 shooting／artillery 的字段名（optional／frozen_optional） ---------

local mutableOpts = { optional = { howitzer = true } }
local liveFire = hf.newFire("synth-hex-a", 3)
local snap = hf.snapshot({ opts = mutableOpts, fires = { liveFire } })
expect(snap, "ok", nil, "snapshot 冻结")
check("快照写入 optional 与 frozen_optional", snap.optional.howitzer == true
    and snap.frozen_optional.howitzer == true and snap.enabled == true)
check("两个副本互不共享", snap.optional ~= snap.frozen_optional)
mutableOpts.optional.howitzer = false
mutableOpts.optional.extra = true
check("之后改调用方 opts 不影响已冻结值", snap.optional.howitzer == true
    and snap.frozen_optional.howitzer == true and snap.optional.extra == nil)
liveFire.state = "extinguished"
check("火灾标记是深拷贝进快照，改原表不影响快照", snap.fires[1].state == "burning")
local snapOff = hf.snapshot({ opts = OFF })
check("关闭态也冻结（enabled = false 且不含该键）",
    snapOff.status == "ok" and snapOff.enabled == false and snapOff.optional.howitzer == nil)
local snapNone = hf.snapshot({})
check("不传 opts 的快照等于默认关闭", snapNone.status == "ok" and snapNone.enabled == false)
expect(hf.snapshot({ opts = { optional = { bogus = true } } }), "invalid", "unknown_optional_rule",
    "快照入口同样拒绝未登记开关")
local restored = hf.fromSnapshot(snap)
check("从快照恢复启用状态", restored.status == "ok" and restored.enabled == true)
check("从裸 optional 片段也能恢复", hf.fromSnapshot({ howitzer = true }).enabled == true)
check("缺省快照恢复为关闭", hf.fromSnapshot({}).enabled == false
    and hf.fromSnapshot(nil).enabled == false)
check("显式 false 的快照恢复为关闭", hf.fromSnapshot({ optional = { howitzer = false } }).enabled == false)

-- [3] 曲射骨架：弹道种类、射程段（转发 artillery.band）、允许地形 ------------------------

local arcOff = hf.arc({ opts = OFF, arc = "high", distance = 1, target = { terrain = "town" } })
expect(arcOff, "none", "optional_rule_not_enabled", "关闭时曲射骨架不适用")
check("关闭时不给出 band", arcOff.band == nil)
local arcDefault = hf.arc({ arc = "high", distance = 1, target = { terrain = "town" } })
expect(arcDefault, "none", "optional_rule_not_enabled", "缺省关闭（无 opts）")
expect(hf.arc({ opts = ON, arc = "low", distance = 1 }), "none", "low_arc_uses_standard_trajectory",
    "平射走普通弹道")
expect(hf.arc({ opts = ON, distance = 1 }), "missing", "arc_missing", "缺弹道种类")
expect(hf.arc({ opts = ON, arc = "curved", distance = 1 }), "invalid", "unknown_arc", "未知弹道种类")
expect(hf.arc({ opts = ON, arc = "high" }), "missing", "distance_missing", "缺距离")
expect(hf.arc({ opts = ON, arc = "high", distance = "3" }), "invalid",
    "distance_must_be_a_non_negative_integer", "距离非整数")
expect(hf.arc({ opts = ON, arc = "high", distance = -1 }), "invalid",
    "distance_must_be_a_non_negative_integer", "距离为负")
-- 未注入射程段表 → blocked（列出表名与字段），不本地近似。
local arcNoTable = hf.arc({ opts = ON, arc = "high", distance = 1 })
blockedWith(arcNoTable, "unproofread_or_missing_table", "artillery_fire_range", "缺射程段表")
check("blocked 结果列出所需字段", #arcNoTable.required[1].fields == 2)
nilNotZero(arcNoTable.band, "缺射程段表时不得本地近似出 band")
-- 已转录未校读的表：即使注入也不采用。
blockedWith(hf.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRangesUnproofread() }),
    "unproofread_or_missing_table", "artillery_fire_range", "未校读射程段表")
-- 派生对象的并列校读声明也要走闸门：没声明同样 blocked。
blockedWith(hf.arc({ opts = ON, arc = "high", distance = 1, ranges = { short = 2, medium = 5, long = 8 } }),
    "unproofread_or_missing_table", "artillery_fire_range", "无校读声明的射程段")
local arcShort = hf.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRanges(),
    target = { terrain = "town" }, allowed_terrain = synthAllowedTerrain() })
expect(arcShort, "ok", nil, "高爆曲射近距")
check("射程段来自注入表且 arc = high", arcShort.band == "short" and arcShort.arc == "high")
check("中距段", hf.arc({ opts = ON, arc = "high", distance = 3, ranges = synthRanges() }).band == "medium")
check("远距段", hf.arc({ opts = ON, arc = "high", distance = 6, ranges = synthRanges() }).band == "long")
expect(hf.arc({ opts = ON, arc = "high", distance = 9, ranges = synthRanges() }),
    "missing", "distance_out_of_range", "超出全部射程段（转发 band 的判定）")
-- 允许地形掩码：缺注入 blocked；列出该地形为 false → none；掩码不全 → blocked。
local arcNoMask = hf.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRanges(),
    target = { terrain = "town" } })
blockedWith(arcNoMask, "unproofread_or_missing_table", "howitzer_allowed_terrain", "缺允许地形掩码")
expect(hf.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRanges(),
    target = { terrain = "forest" }, allowed_terrain = synthAllowedTerrain() }),
    "none", "terrain_not_allowed_for_high_arc", "地形不允许曲射")
blockedWith(hf.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRanges(),
    target = { terrain = "synth-swamp" }, allowed_terrain = synthAllowedTerrain() }),
    "allowed_terrain_entry_missing", "howitzer_allowed_terrain", "掩码里没有该地形代码")
expect(hf.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRanges(),
    target = { terrain = 7 }, allowed_terrain = synthAllowedTerrain() }),
    "invalid", "terrain_must_be_a_string", "地形代码非字符串")
-- 不给地形时只判射程段（地形不是缺数据）。
expect(hf.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRanges() }), "ok", nil,
    "不给地形只判射程段")
local bareArc = bare.arc({ opts = ON, arc = "high", distance = 1, ranges = synthRanges() })
expect(bareArc, "missing", "module_not_injected", "未注入 artillery 模块")
check("缺模块时写明转发目标", bareArc.delegate == "artillery.band")
nilNotZero(bareArc.band, "缺 artillery 模块时不得本地近似出射程段")

-- [4] 18.15.2 散射：本层闸门 + 转发 artillery.howitzer（不复制查表实现） ------------------

expect(hf.scatter({ opts = OFF, dice = 41, table = synthDrift() }),
    "none", "optional_rule_not_enabled", "关闭时无散射")
check("关闭时不给 drift", hf.scatter({ opts = OFF, dice = 41, table = synthDrift() }).drift == nil)
expect(hf.scatter({ opts = ON, table = synthDrift() }), "missing", "dice_missing", "缺骰点")
blockedWith(hf.scatter({ opts = ON, dice = 41 }), "unproofread_or_missing_table",
    "artillery_howitzer_drift", "缺散射表")
blockedWith(hf.scatter({ opts = ON, dice = 41, table = synthDriftUnproofread() }),
    "unproofread_or_missing_table", "artillery_howitzer_drift", "未校读散射表")
check("未校读散射表不给出 drift",
    hf.scatter({ opts = ON, dice = 41, table = synthDriftUnproofread() }).drift == nil)
local sc = hf.scatter({ opts = ON, dice = 41, table = synthDrift() })
expect(sc, "result", nil, "散射命中")
check("方向来自表单元格", sc.drift.direction == "synth_north"
    and sc.drift.direction_source == "table")
check("格数来自表单元格", sc.drift.distance == 2)
check("结果标注本层", sc.layer == "howitzer_fire")
local scCaller = hf.scatter({ opts = ON, dice = 41, table = synthDriftNoDirection(),
    direction = "synth_east" })
expect(scCaller, "result", nil, "方向来自调用方")
check("方向来源标记为 caller", scCaller.drift.direction_source == "caller"
    and scCaller.drift.direction == "synth_east")
expect(hf.scatter({ opts = ON, dice = 41, table = synthDriftNoDirection() }),
    "missing", "drift_direction_missing", "表与调用方都没有方向")
expect(hf.scatter({ opts = ON, dice = 41, table = synthDriftNoDistance() }),
    "missing", "drift_distance_missing", "表里没有格数")
expect(hf.scatter({ opts = ON, dice = 41, table = synthDrift(), dice_scale = "bogus" }),
    "invalid", "unknown_dice_scale", "未知骰刻度")
expect(hf.scatter({ opts = ON, dice = 6, table = synthDriftSingle(), dice_scale = "single_d6" }),
    "result", nil, "显式单骰刻度可用")
expect(hf.scatter({ opts = ON, dice = 66, table = synthDrift(), dice_scale = "single_d6" }),
    "invalid", "dice_out_of_scale_single_d6", "骰点越过声明的刻度")
local scSecondary = hf.scatter({ opts = ON, dice = 41, table = synthDrift() })
check("未要求次级爆炸时不报缺也不当无爆炸",
    scSecondary.secondary_status == "not_requested" and scSecondary.secondary_explosion == nil)
check("要求了但没给骰点则显式报缺",
    hf.scatter({ opts = ON, dice = 41, table = synthDrift(), secondary = { table = synthSecondary() } })
        .secondary_reason == "secondary_dice_missing")
check("要求了但没给表则显式报缺",
    hf.scatter({ opts = ON, dice = 41, table = synthDrift(), secondary = { dice = 65 } })
        .secondary_reason == "table_missing")
local scBlast = hf.scatter({ opts = ON, dice = 41, table = synthDrift(),
    secondary = { dice = 65, table = synthSecondary() } })
check("次级爆炸结算原样转发", scBlast.secondary_status == "result"
    and scBlast.secondary_explosion.code == "SYNTH-HF-BLAST" and scBlast.layer == "howitzer_fire")
expect(hf.scatter({ opts = { optional = { bogus = true } }, dice = 41, table = synthDrift() }),
    "invalid", "unknown_optional_rule", "未登记开关在散射入口同样报错")
expect(bare.scatter({ opts = ON, dice = 41, table = synthDrift() }),
    "missing", "module_not_injected", "未注入 artillery 时散射显式报缺")

-- [5] 18.15.5 点火触发与火灾状态流转 ---------------------------------------------------

local ignOff = hf.ignition({ opts = OFF, attack = "howitzer", target = { hex = "synth-hex-a", terrain = "town" },
    dice = 65 })
expect(ignOff, "none", "optional_rule_not_enabled", "关闭时 18.15.5 不适用")
check("关闭时不点火也不放标记", ignOff.ignited == false and ignOff.marker_added == false)
local ignDefault = hf.ignition({ attack = "howitzer", target = { hex = "synth-hex-a", terrain = "town" },
    dice = 65 })
expect(ignDefault, "none", "optional_rule_not_enabled", "缺省关闭时 18.15.5 不适用")
expect(hf.ignition({ opts = ON, attack = "infantry", target = { hex = "synth-hex-a", terrain = "town" },
    dice = 65 }), "none", "only_howitzer_attacks_ignite", "非榴弹炮攻击不起火")
expect(hf.ignition({ opts = ON, attack = "howitzer", dice = 65 }),
    "missing", "target_hex_missing", "缺目标格")
expect(hf.ignition({ opts = ON, attack = "howitzer", target = { hex = "synth-hex-a", terrain = "town" } }),
    "missing", "dice_missing", "缺骰点")
expect(hf.ignition({ opts = ON, attack = "howitzer", target = { hex = "synth-hex-a", terrain = "town" },
    dice = 6 }), "invalid", "dice_must_be_an_ordered_2d6", "6 不是有序双骰")
expect(hf.ignition({ opts = ON, attack = "howitzer", target = { hex = "synth-hex-a", terrain = "town" },
    dice = 65, dice_shift = 1 }), "invalid", "ignition_uses_natural_dice_only", "起火只看自然骰")
local ignTown = hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town", occupied = false }, dice = 65, turn = 3 })
expect(ignTown, "result", "natural_65_or_66", "城镇＋自然 65 起火")
check("火灾标记形状", ignTown.marker ~= nil and ignTown.marker.state == "burning"
    and ignTown.marker.hex == "synth-hex-a" and ignTown.marker.lit_turn == 3
    and ignTown.marker.attempts == 0)
check("空格也放标记", ignTown.empty_hex_marked == true and ignTown.fire_hexes[1] == "synth-hex-a")
check("可燃性来源标注为条文", ignTown.flammability_source == "clause_18_15_5")
check("自然 66 也起火", hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "village" }, dice = 66 }).ignited == true)
local ignMiss = hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town" }, dice = 64 })
expect(ignMiss, "ok", "dice_not_65_or_66", "非 65／66 不起火")
check("非 65／66 不放标记", ignMiss.ignited == false and ignMiss.marker_added == false
    and #ignMiss.fire_hexes == 0 and ignMiss.marker == nil)
expect(hf.ignition({ opts = ON, attack = "howitzer", target = { hex = "synth-hex-a", terrain = "clear" },
    dice = 65 }), "none", "terrain_not_ignitable", "明文口径下清水格不可燃")
expect(hf.ignition({ opts = ON, attack = "howitzer", target = { hex = "synth-hex-a" }, dice = 65 }),
    "missing", "target_terrain_missing", "既没地形也没可燃性证据")
local ignDup = hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town", already_lit = true }, dice = 65 })
expect(ignDup, "ok", "already_lit_no_stacking", "已有标记不重复叠加")
check("不重复时不加标记", ignDup.duplicate == true and ignDup.marker_added == false
    and ignDup.ignited == false)
-- 注入掩码优先于条文：掩码是唯一口径。
local ignMaskedTown = hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town" }, dice = 65, flam_terrain = synthFlam() })
check("掩码覆盖条文：掩码说 town 可燃就起火", ignMaskedTown.ignited == true
    and ignMaskedTown.flammability_source == "injected_mask")
expect(hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "clear" }, dice = 65, flam_terrain = synthFlam() }),
    "none", "terrain_not_ignitable", "掩码说 clear 不可燃就不起火")
blockedWith(hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town" }, dice = 65,
    flam_terrain = { id = "synth-hf-flammable-raw", status = "transcribed_needs_proofread", town = true } }),
    "unproofread_or_missing_table", "flammable_terrain", "未校读可燃地形掩码")
blockedWith(hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "synth-swamp" }, dice = 65, flam_terrain = synthFlam() }),
    "flammable_terrain_entry_missing", "flammable_terrain", "掩码里没有该地形代码")
expect(hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town" }, dice = 65,
    flam_terrain = { id = "synth-hf-flammable-bad", status = "proofread", town = "yes" } }),
    "invalid", "flammable_flag_must_be_boolean", "掩码取值非布尔")
expect(hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town", occupied = "no" }, dice = 65 }),
    "invalid", "occupied_must_be_boolean", "占用证据非布尔")
check("不给占用证据不算缺数据（空格也放标记）", hf.ignition({ opts = ON, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town" }, dice = 65 }).occupancy_unknown == true)
expect(hf.ignition({ opts = { optional = { bogus = true } }, attack = "howitzer",
    target = { hex = "synth-hex-a", terrain = "town" }, dice = 65 }),
    "invalid", "unknown_optional_rule", "未登记开关在起火入口同样报错")

-- [6] 7.5.6 何时检定、失败如何、扑灭条件 -----------------------------------------------

local burning = hf.newFire("synth-hex-a", 3)
check("新标记在燃烧", hf.isBurning(burning) == true and burning.attempts == 0)
local due = hf.fireCheck({ fire = burning, turn = 5 })
expect(due, "ok", nil, "重整阶段应检定")
check("检定次数与士气优先", due.due == true and due.morale_first == true
    and due.single_die == true and due.extinguish_dice[1] == 5 and due.extinguish_dice[2] == 6)
local checked = hf.markChecked(burning, 5).fire
check("markChecked 不改原表（纯函数）", burning.checked_turn == nil and checked.checked_turn == 5
    and checked.attempts == 1)
expect(hf.fireCheck({ fire = checked, turn = 5 }), "ok", "already_checked_this_turn", "同回合不重复检定")
check("同回合不重复检定 due = false", hf.fireCheck({ fire = checked, turn = 5 }).due == false)
check("换回合可以再检定", hf.fireCheck({ fire = checked, turn = 6 }).due == true)
local out1 = hf.markExtinguished(burning, "engineer", 6)
expect(out1, "ok", nil, "显式灭火")
check("灭火后状态流转", out1.fire.state == "extinguished" and out1.fire.why == "engineer"
    and out1.fire.extinguished_turn == 6 and hf.isBurning(out1.fire) == false)
expect(hf.fireCheck({ fire = out1.fire, turn = 7 }), "none", "target_not_burning", "已灭火不再检定")
expect(hf.markExtinguished(out1.fire), "none", "target_not_burning", "重复灭火报 none")
expect(hf.fireCheck({}), "missing", "fire_marker_missing", "缺火灾标记")
expect(hf.fireCheck({ fire = burning, turn = "5" }), "invalid", "turn_must_be_an_integer", "回合非整数")
expect(hf.markChecked("x"), "missing", "fire_marker_missing", "标记非表")
-- 灭火判定：5／6 扑灭，其余继续燃烧（失败绝不清标记）。
expect(hf.extinguish({}), "missing", "fire_hexes_missing", "缺起火格清单")
local ext5 = hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } }, turn = 5 })
expect(ext5, "ok", nil, "单骰 5 灭火")
check("灭火结果与条款", ext5.extinguished_hexes[1] == "synth-hex-a" and ext5.still_burning == false
    and ext5.hexes[1].reason == "die_5_or_6" and ext5.hexes[1].state == "extinguished")
check("单骰 6 也灭火", hf.extinguish({ fires = { { hex = "synth-hex-a", die = 6 } } })
    .extinguished_hexes[1] == "synth-hex-a")
local ext4 = hf.extinguish({ fires = { { hex = "synth-hex-a", die = 4 } }, turn = 5 })
expect(ext4, "ok", nil, "单骰 4 不灭火")
check("失败继续燃烧、绝不静默清除", ext4.still_burning == true
    and ext4.burning_hexes[1] == "synth-hex-a" and ext4.hexes[1].state == "burning"
    and ext4.hexes[1].reason == "die_below_5_keeps_burning")
expect(hf.extinguish({ fires = { { hex = "synth-hex-a", die = 7 } } }),
    "invalid", "die_must_be_a_single_d6", "骰点越界")
expect(hf.extinguish({ fires = { { hex = "synth-hex-a" } } }),
    "missing", "fire_hex_die_missing", "缺灭火骰")
check("缺骰时逐格列出缺什么",
    hf.extinguish({ fires = { { hex = "synth-hex-a" } } }).missing_fields[1].field == "die")
expect(hf.extinguish({ fires = { { die = 5 } } }), "missing", "fire_hex_missing", "缺格号")
local multi = hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 }, { hex = "synth-hex-b", die = 2 } } })
check("多格逐一判定", multi.extinguished_hexes[1] == "synth-hex-a"
    and multi.burning_hexes[1] == "synth-hex-b" and multi.still_burning == true)
local moraleFail = hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } }, morale_failed = true })
expect(moraleFail, "ok", nil, "士气失败不掷灭火骰")
check("士气失败只是不掷骰，火继续烧", moraleFail.rolled == false and moraleFail.still_burning == true
    and moraleFail.hexes[1].reason == "morale_failed" and moraleFail.hexes[1].extinguished == false)
local moraleForced = hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } },
    morale_failed = true, roll_if_morale_fails = true })
check("调用方显式要求时仍可掷骰", moraleForced.rolled == true and moraleForced.still_burning == false)
check("morale 结果里的失败名单（非空数组）算失败", hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } },
    morale = { status = "ok", failed = { "synth-unit" } } }).rolled == false)
check("空失败名单不算失败", hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } },
    morale = { status = "ok", failed = {} } }).rolled == true)
check("status = failed 也算失败", hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } },
    morale = { status = "failed" } }).rolled == false)
expect(hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } },
    morale = { status = "missing", reason = "stack_missing" } }), "missing", "stack_missing",
    "士气模块报缺时原样透出")
expect(hf.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } }, morale_failed = "yes" }),
    "invalid", "morale_failed_must_be_boolean", "士气失败标记非布尔")
expect(bare.extinguish({ fires = { { hex = "synth-hex-a", die = 5 } },
    morale_event = { id = "synth-event" }, morale_input = { stack = {} } }),
    "missing", "module_not_injected", "未注入 morale 时转发分支显式报缺")

-- [7] 18.14 弹药消耗：机会射击 0 发、进攻／防御 1 发、缺弹 incomplete --------------------

local function gunAmmo(extra)
    local gun = { unit = "synth-gun-1", kind = "artillery", nationality = "synth-fr", caliber = "synth-12",
        ammo_remaining = 2 }
    if extra then for key, value in pairs(extra) do gun[key] = value end end
    return gun
end

local function caisson(extra)
    local supply = { source = "caisson", distance = 1, max_distance = 3, nationality = "synth-fr",
        caliber = "synth-12", route = { "synth-hex-a", "synth-hex-b" } }
    if extra then for key, value in pairs(extra) do supply[key] = value end end
    return supply
end

expect(bare.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive", supply = caisson() }),
    "missing", "module_not_injected", "未注入 artillery 时弹药记账显式报缺")
local ammoOff1 = hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive",
    supply = caisson(), track_remaining = true })
expect(ammoOff1, "ok", nil, "进攻射击扣 1 发")
check("扣弹准确：2 → 1", ammoOff1.ammo_spent == 1 and ammoOff1.remaining == 1
    and ammoOff1.exhausted == false and ammoOff1.layer == "howitzer_fire")
local ammoOpp = hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "opportunity",
    track_remaining = true })
expect(ammoOpp, "ok", "opportunity_fire_consumes_no_ammo", "机会射击不扣弹")
check("机会射击 0 发且余弹不变", ammoOpp.ammo_spent == 0 and ammoOpp.remaining == 2
    and ammoOpp.opportunity_no_cost == true)
local ammoDef = hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "defensive",
    supply = caisson(), track_remaining = true })
check("防御射击同样扣 1 发", ammoDef.ammo_spent == 1 and ammoDef.remaining == 1)
local ammoLast = hf.ammo({ gun = gunAmmo({ ammo_remaining = 1 }), has_ammo = true,
    fire_kind = "offensive", supply = caisson(), track_remaining = true })
check("最后一发用尽即 exhausted", ammoLast.ammo_spent == 1 and ammoLast.remaining == 0
    and ammoLast.exhausted == true)
local ammoEmpty = hf.ammo({ gun = gunAmmo({ ammo_remaining = 0 }), has_ammo = true,
    fire_kind = "offensive", supply = caisson(), track_remaining = true })
expect(ammoEmpty, "incomplete", "ammo_insufficient", "无弹可扣")
check("缺弹报 shortfall 而不是当作 0", ammoEmpty.shortfall == 1 and ammoEmpty.ammo_spent == 1)
expect(hf.ammo({ gun = gunAmmo(), has_ammo = false, fire_kind = "offensive", supply = caisson() }),
    "none", "artillery_has_no_ammo", "15.5.5 无弹不可射击")
expect(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive" }),
    "missing", "supply_missing", "缺补给来源")
expect(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive",
    supply = caisson({ distance = 4 }) }), "none", "supply_out_of_range", "补给超出回溯距离")

-- [8] 专规补给：大多面堡通道豁免与「未校读一律 blocked」 --------------------------------

local corridorBase = {
    side = "russian", redoubt_table = synthRedoubt(), hex = "synth-hex-in",
    corridor = { hexes = { "synth-hex-in", "synth-hex-b" }, zoi_hexes = {},
        depot_hex = "synth-station-a" },
    depot_table = synthStations()
}
local exempt = hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive",
    supply = caisson(), corridor = corridorBase })
expect(exempt, "ok", "great_redoubt_corridor_supply", "堡内俄军通道补给不扣弹")
check("豁免时 0 发且不改余弹", exempt.ammo_spent == 0 and exempt.exemption.exempt == true)
nilNotZero(exempt.remaining, "豁免时不得凭空给出余弹数字")
local fr = {}
for key, value in pairs(corridorBase) do fr[key] = value end
fr.side = "french"
local frOut = hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive",
    supply = caisson(), corridor = fr })
check("法军炮兵永远消耗弹药（豁免不扩散）", frOut.status == "ok" and frOut.ammo_spent == 1
    and frOut.corridor.exempt == false and frOut.corridor.reason == "special_supply_russian_only")
local outsideRedoubt = {}
for key, value in pairs(corridorBase) do outsideRedoubt[key] = value end
outsideRedoubt.hex = "synth-hex-out"
local outRedoubt = hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive",
    supply = caisson(), corridor = outsideRedoubt })
check("堡外照常扣弹", outRedoubt.ammo_spent == 1
    and outRedoubt.corridor.reason == "outside_great_redoubt")
local zoiCut = {}
for key, value in pairs(corridorBase) do zoiCut[key] = value end
zoiCut.corridor = { hexes = { "synth-hex-in", "synth-hex-b" }, zoi_hexes = { "synth-hex-b" },
    depot_hex = "synth-station-a" }
local zoiOut = hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive",
    supply = caisson(), corridor = zoiCut })
check("通道被敌方 ZOI 触及即失效", zoiOut.ammo_spent == 1
    and zoiOut.corridor.reason == "corridor_crosses_enemy_zoi")
blockedWith(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive", supply = caisson(),
    corridor = { side = "russian" } }), "great_redoubt_membership_unverified",
    "redoubt_membership", "缺大多面堡格集合")
blockedWith(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive", supply = caisson(),
    corridor = { side = "russian", redoubt_table = synthRedoubt(), hex = "synth-hex-in" } }),
    "corridor_path_unverified", "corridor_path", "缺通道数据")
blockedWith(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive", supply = caisson(),
    corridor = { side = "russian", redoubt_table = synthRedoubt(), hex = "synth-hex-in",
        corridor = { hexes = { "synth-hex-in", "synth-hex-b" }, zoi_hexes = {} } } }),
    "corridor_depot_hex_unverified", "station_hex_table", "缺已核实的备用站格")
blockedWith(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive", supply = caisson(),
    corridor = { side = "russian", redoubt_table = synthRedoubt(), hex = "synth-hex-in",
        corridor = { hexes = { "synth-hex-in", "synth-hex-b" }, zoi_hexes = {},
            depot_hex = "synth-station-guessed" }, depot_table = synthStations() } }),
    "corridor_depot_hex_unverified", "station_hex_table", "站点格不在校读表里就不认")
blockedWith(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive", supply = caisson(),
    corridor = {} }), "special_supply_side_unknown", "unit_state", "缺阵营（国籍门）")
expect(hf.ammo({ gun = gunAmmo(), has_ammo = true, fire_kind = "offensive", supply = caisson(),
    corridor = { side = 7 } }), "invalid", "side_must_be_a_string", "阵营非字符串")

-- [9] 专规补给差异契约与待核清单（不猜、不硬编码坐标） -----------------------------------

local contract = hf.supplyContract()
expect(contract, "blocked", "special_scenario_supply_not_reviewed", "特殊剧本补给未校读即 blocked")
check("blocked 标记为真", contract.blocked == true)
check("普通口径可数扣弹", contract.ordinary.accounting == "countable_per_shot"
    and contract.ordinary.consumes_on.opportunity == 0 and contract.ordinary.consumes_on.offensive == 1)
check("特殊口径是通道布尔态", contract.special.kinds[1].id == "great_redoubt_corridor"
    and contract.special.kinds[1].accounting == "boolean_corridor_state")
check("第二天补给规则未被猜成已知", contract.special.kinds[2].accounting == "unknown")
check("差异点逐条列出 accounting", contract.differences[1].field == "accounting"
    and #contract.differences >= 5)
check("每个待核项都列出表名与字段", #contract.required >= 6
    and type(contract.required[1].table) == "string" and #contract.required[1].fields >= 2)
local function requirementNamed(name)
    for index = 1, #contract.required do
        if contract.required[index].table == name then return true end
    end
    return false
end
check("待核：补给站位置表", requirementNamed("depot_locations"))
check("待核：站点格映射（尚不存在）", requirementNamed("station_hex_table"))
check("待核：大多面堡格集合", requirementNamed("redoubt_membership"))
check("待核：通道路径", requirementNamed("corridor_path"))
check("待核：弹药表", requirementNamed("anxxx.artillery_ammo"))
check("待核：增援签", requirementNamed("scenario_reinforcement_chits"))
check("待核清单非空", #contract.open_questions >= 5)
check("契约里不出现任何具体坐标（只列字段）",
    tostring(contract.required[2].fields[1]) == "side"
    and tostring(contract.required[2].fields[3]) == "hex")

-- [10] 18.14.3.2 增援签返场：站点未核实一律 blocked ------------------------------------

local stationSpec = { station_hex = "synth-station-a", station_table = synthStations(),
    station_verified = true, draw_id = "synth-reinforcement-next", side = "russian" }
blockedWith(hf.reinforcementStation({}), "reinforcement_station_unverified",
    "station_hex_table", "缺站点格")
blockedWith(hf.reinforcementStation({ station_hex = "synth-station-a" }),
    "reinforcement_station_unverified", "station_hex_table", "没有校读站点表")
blockedWith(hf.reinforcementStation({ station_hex = "synth-station-guessed", station_table = synthStations(),
    station_verified = true, draw_id = "synth-reinforcement-next" }),
    "reinforcement_station_not_in_reviewed_table", "station_hex_table", "站点格不在表里")
blockedWith(hf.reinforcementStation({ station_hex = "synth-station-a", station_table = synthStations(),
    draw_id = "synth-reinforcement-next" }), "reinforcement_station_verification_missing",
    "station_hex_table", "缺逐格核实证据")
blockedWith(hf.reinforcementStation({ station_hex = "synth-station-a", station_table = synthStations(),
    station_verified = true }), "reinforcement_draw_chit_missing",
    "scenario_reinforcement_chits", "缺增援签抽取记录")
expect(hf.reinforcementStation({ station_hex = 42 }), "invalid", "station_hex_must_be_a_string",
    "站点格非字符串")
local occupiedStation = {}
for key, value in pairs(stationSpec) do occupiedStation[key] = value end
occupiedStation.station_occupied = true
expect(hf.reinforcementStation(occupiedStation), "none", "reinforcement_station_occupied",
    "站点格被占用")
local placed = hf.reinforcementStation(stationSpec)
expect(placed, "ok", nil, "已核实的站点格可返场")
check("返场形式是增援签", placed.returns_as == "reinforcement_chit"
    and placed.station_hex == "synth-station-a" and placed.draw_id == "synth-reinforcement-next")
check("闸门可独立调用并区分未校读",
    hf.proofreadGate({ id = "synth-x", status = "transcribed_needs_proofread" }, "synth-table", {}) == false)
check("闸门接受 proofread", hf.proofreadGate({ id = "synth-x", status = "proofread" }, "synth-table", {}) == true)
check("闸门接受并列声明", hf.proofreadGate({ id = "synth-x" }, "synth-table", {}, "proofread") == true)

print("PASS: Issue #95 first stage — 18.15.2 optional howitzer gate (default off, whitelist, "
    .. "unknown_optional_rule / optional_rule_must_be_boolean, both gated states, snapshot freeze), "
    .. "18.15 high-arc skeleton (arc kinds, range bands forwarded to artillery.band, allowed-terrain mask), "
    .. "18.15.2 scatter forwarding with proofread gating, 18.15.5 ignition and 7.5.6 extinguish fire "
    .. "life-cycle (natural 65/66, empty hex marker, no stacking, morale-first, die 5/6, failure keeps "
    .. "burning), 18.14 ammo accounting (offensive/defensive 1, opportunity 0, shortfall not zero, "
    .. "great-redoubt corridor exemption), special-scenario supply difference contract and "
    .. "unreviewed-station blocking; " .. checks .. " checks")
