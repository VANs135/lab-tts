-- 18.5.1：炮兵将领的炮兵加成值只有印面事实一种来源；布尔式"资格成立但无值"
-- 不得被当成 0，也不得被当成任意数值。
local fire=dofile("core/an_xxx/engine/fire.lua")
local artillery=dofile("core/an_xxx/rules/artillery.lua")({fire=fire})
local RANGES={short=2,medium=5,long=8}
local function gun(unit,hex,distance,fire)
    return {unit=unit,kind="artillery",state="deployed",has_ammo=true,distance=distance,
        printed_fire=fire,hex=hex,los=true}
end
-- 三格一条直线：h1—h2—h3，h1 与 h3 不相邻。
local function adjacent(a,b)
    local pair=a.."|"..b
    return pair=="h1|h2" or pair=="h2|h1" or pair=="h2|h3" or pair=="h3|h2"
end
local function combine(guns,commanders)
    return artillery.combine({target={hex="t9",kind="infantry"},ranges=RANGES,guns=guns,
        commanders=commanders,adjacent=adjacent})
end

-- 18.5 第 2 项：两个相邻堆叠，其一带炮兵加成将领 → 加成值随结果输出。
local two=combine({gun("g1","h1",3,12),gun("g2","h2",3,9)},
    {{unit="L1",hex="h1",artillery_bonus=4}})
assert(two.status=="ok",two.reason)
assert(two.coordinated_by=="artillery_general","two adjacent stacks with an artillery leader")
assert(two.general_hex=="h1" and two.general_bonus_initial_only==true,"leader tagged for the first die only")
assert(two.general_bonus_value==4,"printed artillery bonus value is carried through")
assert(two.firepower_total==21,"combined firepower is the sum of both guns")

-- 旧式布尔资格（没有核定数值）：资格成立，但不得推出任何骰点修正。
local boolean=combine({gun("g1","h1",3,12),gun("g2","h2",3,9)},
    {{unit="L1",hex="h1",artillery_bonus=true}})
assert(boolean.status=="ok",boolean.reason)
assert(boolean.general_bonus_initial_only==true,"boolean form still marks the leader")
assert(boolean.general_bonus_value==nil,"boolean form carries no numeric bonus")

-- 没有将领的两格炮兵：18.5 第 1–3 项都不成立，不得合并。
local none=combine({gun("g1","h1",3,12),gun("g2","h2",3,9)},nil)
assert(none.status=="invalid" and none.reason=="cross_hex_combination_not_allowed",none.reason)

-- 18.5 第 3 项：中央堆叠有特殊能力炮兵将领 → 三格可合并，并按该将领加成修正首掷。
local three=combine({gun("g1","h1",3,12),gun("g2","h2",3,9),gun("g3","h3",3,7)},
    {{unit="L2",hex="h2",special_artillery=true,artillery_bonus=2}})
assert(three.status=="ok",three.reason)
assert(three.coordinated_by=="special_artillery_general","three stacks through a central special leader")
assert(three.general_bonus_value==2,"special leader bonus also comes from printed facts")

-- 三格但没有特殊能力将领：即使有炮兵加成将领也不能三格合并。
local threeNoSpecial=combine({gun("g1","h1",3,12),gun("g2","h2",3,9),gun("g3","h3",3,7)},
    {{unit="L1",hex="h2",artillery_bonus=3}})
assert(threeNoSpecial.status=="invalid" and threeNoSpecial.reason=="cross_hex_combination_not_allowed",
    tostring(threeNoSpecial.reason))

print("PASS artillery leader facts (18.5/18.5.1): two- and three-stack qualification, printed bonus value carried, boolean form never becomes a number")