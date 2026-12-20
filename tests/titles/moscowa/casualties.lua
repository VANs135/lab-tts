local casualty = dofile("titles/moscowa/rules/casualties.lua")
local stack = {
 {id="top",kind="步兵",initialStrength=4,strength=4,fire=8,melee=12},
 {id="gun",kind="炮兵",initialStrength=4,strength=4,fireClose=12,fireMedium=8,fireLong=4,melee=4},
 {id="rear",kind="骑兵",initialStrength=6,strength=6,skirmish=3,lance=4,melee=18}
}
local ordinary = casualty.resolve({units=stack,losses=2,attack_type="ordinary_fire"})
assert(ordinary.allocations[1].allocated_markers==2 and #ordinary.allocations==1)
local long = casualty.resolve({units=stack,losses=4,attack_type="artillery_long"})
assert(long.allocation_method=="top_to_bottom_even_distribution")
assert(long.allocations[1].allocated_markers==2 and long.allocations[2].allocated_markers==1
    and long.allocations[3].allocated_markers==1)
assert(long.stack_morale_check==true)
local mixed = casualty.resolve({units={stack[1],stack[2]},losses=3,attack_type="artillery_medium"})
assert(mixed.allocation_method=="emplaced_artillery_infantry_alternating")
assert(mixed.allocations[1].allocated_markers==2 and mixed.allocations[2].allocated_markers==1)
local melee = casualty.resolve({units=stack,losses=2,attack_type="melee"})
assert(melee.allocations[1].allocated_markers==2 and #melee.allocations==1)
local cavalry = casualty.resolve({units={stack[3]},losses=3,attack_type="ordinary_fire"})
assert(cavalry.allocations[1].skirmish==2 and cavalry.allocations[1].lance==3)
local artillery = casualty.resolve({units={stack[2]},losses=1,attack_type="artillery_close"})
assert(artillery.allocations[1].fireClose==9)
local guard = casualty.resolve({units={{id="g",kind="步兵",elite_guard=true,initialStrength=6,
    strength=6,loss_markers=0,fire=6,melee=15}},losses=3,attack_type="ordinary_fire"})
assert(guard.allocations[1].strength==5 and #guard.morale_checks==0)
local closing = casualty.resolve({units=stack,losses=1,attack_type="ordinary_fire",
    closing_ranks={required_hexes=3,available_strength=4,strength_per_hex=2,
        occupied_hexes={"A","B","C"},loss_hex="B"}})
assert(closing.status=="decision_required" and closing.decisions[1].type=="closing_hex")
local presentation = casualty.resolve({units=stack,losses=1,attack_type="ordinary_fire",
    presentation_required=true,presentation_options={"battalion","regiment"}})
assert(presentation.status=="decision_required" and presentation.decisions[1].type=="presentation")
local chosen = casualty.choose(presentation,1,"battalion")
assert(chosen.status=="resolved" and chosen.decisions[1].presentation=="battalion")
local close = casualty.resolve({units=stack,losses=1,attack_type="ordinary_fire",
    closing_ranks={guid="top",required_hexes=3,available_strength=4,strength_per_hex=2,
        occupied_hexes={"A","B","C"},loss_hex="B"}})
assert(close.status=="resolved" and close.decisions[1].hex=="B" and close.decisions[1].automatic)
local harassment = casualty.resolve({units=stack,losses=1,attack_type="harassment"})
assert(harassment.stack_morale_check and #harassment.morale_checks==0)
print("PASS: casualty allocation, elite guard exception, derived combat values, morale and player decisions")
