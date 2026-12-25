-- host 判定（实机缺陷回归）：真实 TTS 的 Player 全局是 userdata（LuaGlobalPlayer），
-- 不是 table。runtime.isHost 曾按 type(Player)~="table" 直接判"不是管理员"，
-- 导致实机上真 host 也被 only_host_can_set_phase 等 host 限定操作拒绝。
-- 这里用"非 table 但可索引"的 Player 替身（带 __index 元表的函数）复现该形态：
-- 旧守卫在此形态下必错，新实现必须照常按座位 host 旗标判定。
local adapter = dofile("tts/adapter.lua")
local assembly = dofile("tts/assembly.lua")

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

-- 非 table 的 Player 替身：函数 + __index 元表。type() 是 "function"，
-- 与实机 userdata 一样会被旧的 type~="table" 守卫误杀；索引行为与座位表一致。
local seats = {
    White = { host = true },
    Black = { host = false },
}
local playerProxy = function() end
assert(debug and debug.setmetatable, "debug.setmetatable required for non-table Player proxy")
debug.setmetatable(playerProxy, {
    __index = function(_, key)
        local seat = seats[key]
        if seat == nil then
            -- 实机对不存在的座位色直接抛错（cannot access field ... of userdata）。
            error("cannot access field " .. tostring(key) .. " of userdata<LuaGlobalPlayer>")
        end
        return seat
    end,
})
assertEq(type(playerProxy), "function", "proxy must not be a table")

local savedPlayer = _G.Player
_G.Player = playerProxy

-- 适配器默认 runtime（不注入 runtime，走 defaultRuntime 的真实 isHost）。
local ad = adapter.new({})
assertEq(ad.runtime.isHost("White"), true, "adapter isHost: host seat via non-table Player")
assertEq(ad.runtime.isHost("Black"), false, "adapter isHost: non-host seat")
assertEq(ad.runtime.isHost("Nobody"), false, "adapter isHost: unknown seat errors -> false")
assertEq(ad.runtime.isHost(nil), false, "adapter isHost: nil color -> false")

-- 面板装配默认 runtime 与 isHostPlayer 包装层。
local asm = assembly.new({ session = {}, panel = {} })
assertEq(asm.runtime.isHost("White"), true, "assembly isHost: host seat via non-table Player")
assertEq(asm.runtime.isHost("Black"), false, "assembly isHost: non-host seat")
assertEq(asm.runtime.isHost("Nobody"), false, "assembly isHost: unknown seat errors -> false")
assertEq(asm:isHostPlayer("White"), true, "assembly isHostPlayer wrapper: host")
assertEq(asm:isHostPlayer("Black"), false, "assembly isHostPlayer wrapper: non-host")

-- Player 全局缺失时按"不是管理员"，不抛错。
_G.Player = nil
assertEq(ad.runtime.isHost("White"), false, "adapter isHost: missing Player -> false")
assertEq(asm.runtime.isHost("White"), false, "assembly isHost: missing Player -> false")

_G.Player = savedPlayer
print("PASS: host gate accepts non-table (userdata-shaped) Player global")