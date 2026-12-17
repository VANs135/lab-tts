local dice = dofile("core/an_xxx/engine/dice.lua")
for a = 1, 6 do
    for b = 1, 6 do
        assert(dice.shift(a, b, 0).value == a * 10 + b)
    end
end
assert(dice.shift(3, 5, 9).value == 52)
assert(dice.shift(2, 2, -6).value == 12)
assert(dice.shift(3, 6, 1).value == 41)
assert(dice.shift(6, 6, 1).value == nil)
assert(dice.shift(1, 1, -1).index == -1)
assert(not pcall(dice.shift, 0, 3, 1))
assert(not pcall(dice.shift, 2, 3, 1.5))
