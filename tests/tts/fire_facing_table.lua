-- 盘面姿态读出的 facing 可能是表（横队 {edges={...}}、方阵 {all_around=true}）。
-- 堆叠校验里的 two unitState 各是深拷贝，朝向必须按值比较，不能按引用比。
dofile("dist/moscowa/Global.lua")
local h1, h2 = "010.010", "010.011"
local function mk(side, hex)
    return {
        arm = "infantry", side = side, hex = hex, formation = "line",
        facing = { edges = { "E", "SE" } }, state = "good",
        points = 5, strength = 5, base = 5, echelon = "battalion", morale = 33,
        remaining_mp = 4, fire_group = "法国", fire_class = "线列步兵、工兵",
        printed_fire = 8, first_fire_used = false, in_assault = false, assault_target = false,
        nationality = side, corps = "I Corps", old_guard = false,
    }
end
local shooter, t1, t2 = "facing-s", "facing-t1", "facing-t2"
local units = { [shooter] = mk("FR", h1), [t1] = mk("RU", h2), [t2] = mk("RU", h2) }
for _, st in pairs(units) do
    st.id = st.side .. st.hex
end
local ad = LAB.installAdapter({
    ruleUnits = units, positions = { [shooter] = h1, [t1] = h2, [t2] = h2 },
    validateObjects = false, runtime = { getObject = function() return {} end, broadcast = function() end },
})
local panel = LAB.installPanel({
    runtime = {
        applyUnit = function() return { ok = true } end,
        setXml = function() return { ok = true } end,
        show = function() return { ok = true } end,
        hide = function() return { ok = true } end,
        broadcast = function() end,
    },
    strictPlayers = true, playerSides = { Blue = "FR", Red = "RU" },
})
assert(panel.units == ad.ruleUnits)
-- 同一格的两个单位朝向表内容相同、引用不同（unitState 每次 deepcopy）。
local u1, u2 = panel:unitState(t1), panel:unitState(t2)
assert(u1.facing ~= u2.facing and u1.facing.edges[1] == u2.facing.edges[1], "fixture uses distinct table copies")
local spec = {
    id = "facing-table-stack", finish_side = "FR",
    map = { terrain = function() return { terrain = "Clear", sub = "" } end },
    shooters = { { guid = shooter, target_hex = h2, facing = "front", direction = "front", arc = { "front" } } },
    targets = { { guid = t1, facing = "front", stack = { t1, t2 }, stack_order_reviewed = true, stack_evidence = "测试自上而下" } },
}
local begun = LAB.beginTitleFirePhase(spec)
assert(begun.ok, begun.reason)
local shot = LAB.resolveFireAttack("Blue", { id = "facing-shot", guid = shooter, target_hex = h2, dice = 51 })
assert(shot.ok, shot.reason)
print("PASS fire facing tables compare by value across stack target checks")