-- T19 表示与统计、T20 待决状态恢复。全部使用 bindings/fixtures 的虚构数据。
-- 规则依据：12.1 呈现形式互斥、12.1.2 强制拆分、12.1.4 拆分按损失平均分配。
local roster = dofile("titles/moscowa/bindings/roster.lua")
local pending = dofile("titles/moscowa/bindings/pending.lua")
local fixtures = dofile("titles/moscowa/bindings/fixtures/fictional.lua")

local r = roster.new(fixtures.units)
for _, bind in ipairs(fixtures.binds) do
    assert(roster.bind(r, bind.guid, bind.instance).ok, "fixture bind failed")
end

-- T19 同图两份团算子：团与备件同名同面，只算团这一份。
assert(roster.counted(r).units == 3)
assert(roster.counted(r).strength == 12 + 9 + 4)
assert(roster.resolve(r, "tst-guid-02").repr == "copy")

-- 12.1.4 拆分按损失平均分配：三营团损失 7 点时第 1 营 3 点、其余各 2 点。
local p7 = roster.splitStrength({ 4, 4, 4 }, 7)
assert(table.concat(p7, ",") == "1,2,2", "rule 12.1.4 example")
local p2 = roster.splitStrength({ 4, 4, 4 }, 2)
assert(table.concat(p2, ",") == "3,3,4")
local short, left = roster.splitStrength({ 1, 1 }, 5)
assert(table.concat(short, ",") == "0,0" and left == 3, "shortfall reported, not hidden")

-- 12.1.1 呈现形式互斥：团上地图时营在编制展示板，拆开后相反。
assert(roster.instance(r, "tst-FR-101/battalion-1").state == "display")
local split = roster.split(r, "tst-FR-101")
assert(split.ok and split.total == 12)
assert(table.concat(split.parts, ",") == "4,4,4")
assert(roster.instance(r, "tst-FR-101/regiment").state == "display")
assert(roster.instance(r, "tst-FR-101/battalion-1").state == "onmap")
local after = roster.counted(r)
assert(after.units == 3 and after.instances == 5 and after.strength == 25)

-- 不等份额也守恒：9 拆成 2 + 7。
local ru = roster.split(r, "tst-RU-201")
assert(ru.ok and table.concat(ru.parts, ",") == "2,7" and ru.total == 9)

-- 伤亡只落在当前表示上，拆合前后总数守恒。
local loss = roster.applyLoss(r, "tst-FR-101", 2)
assert(loss.ok and loss.applied == 2)
assert(roster.counted(r).strength == 23)
local merged = roster.merge(r, "tst-FR-101")
assert(merged.ok and merged.strength == 10)
assert(roster.instance(r, "tst-FR-101/regiment").losses == 2)
assert(roster.instance(r, "tst-FR-101/battalion-1").state == "display")
assert(roster.counted(r).strength == 23)

-- 12.1.2 非自愿拆分：团损失达 50% 必须拆，9 个兵力点及以下的团不强制。
local forced = roster.new(fixtures.units)
roster.applyLoss(forced, "tst-FR-101", 6)
assert(roster.mustSplit(forced, "tst-FR-101").required)
local small = roster.new(fixtures.units)
roster.applyLoss(small, "tst-RU-201", 5)
local exempt = roster.mustSplit(small, "tst-RU-201")
assert(exempt.required == false and exempt.reason == "9 points or less")

-- 非当前表示拒收伤亡与反应：接入层把展示板上的营误同步成 onmap 也不能绕过。
local b1 = roster.instance(r, "tst-FR-101/battalion-1")
b1.state = "onmap"
assert(roster.canReactInstance(r, "tst-FR-101/battalion-1") == false)
local stale = roster.applyLossInstance(r, "tst-FR-101/battalion-1", 2)
assert(not stale.ok and stale.reason == "not the active representation")
assert(roster.counted(r).strength == 23, "stale representation must not consume losses")
b1.state = "display"

-- 备件不吃伤亡，也不发起反应。
local copyLoss = roster.applyLossInstance(r, "tst-FR-101/copy-1", 1)
assert(not copyLoss.ok and copyLoss.reason == "backup piece does not take losses")
assert(roster.instance(r, "tst-FR-101/copy-1").strength == 12)
assert(roster.canReactInstance(r, "tst-FR-101/copy-1") == false)
assert(roster.canReact(r, "tst-FR-101") == true)
assert(not roster.split(r, "tst-RU-202").ok, "a unit without battalions cannot split")
assert(not roster.merge(r, "tst-FR-101").ok, "merge without split must be refused")

-- 重绑不改已有状态：团已损 2 点，换 GUID 后仍是 10。
local reb = roster.rebind(r, "tst-guid-99", "tst-FR-101/regiment")
assert(reb.ok and reb.preserved)
assert(reb.strength == 10)
assert(roster.resolve(r, "tst-guid-01") == nil, "old guid released")
assert(roster.resolve(r, "tst-guid-99").losses == 2)

-- T20 保存再加载回到同一决定。
local spec = fixtures.reactions[1]
local p = pending.new(spec)
assert(pending.choose(p, "resist", "RU").ok)
assert(pending.roll(p, 4, 3).raw == 43)
assert(pending.spendAmmo(p, 1).ok)
assert(pending.loseMarker(p, "pgd").ok)

local restored = pending.load(pending.save(p))
assert(pending.sameDecision(p, restored))
assert(restored.roll.raw == 43)
assert(restored.ammo.spent == 1)
assert(restored.markers[1].present == false)

-- 重复点击：同项返回重复，改选被拒，都不改变原决定。
local again = pending.choose(restored, "resist", "RU")
assert(again.ok and again.duplicate)
assert(pending.choose(restored, "retreat", "RU").ok == false)
assert(restored.decision.option == "resist")

-- 已掷骰、已扣弹不重复。
local reroll = pending.roll(restored, 1, 1)
assert(reroll.reused and reroll.raw == 43)
assert(pending.spendAmmo(restored, 1).ok == false)
assert(restored.ammo.spent == 1)

-- 补标记只修展示，不重算，不递增结算版本。
local repaired = pending.repairMarker(restored, "pgd", "tst-marker-09")
assert(repaired.ok and repaired.recompute == false)
assert(repaired.rev == p.rev)
assert(repaired.roll == 43 and repaired.decision == "resist" and repaired.spent == 1)
assert(pending.sameDecision(p, restored))

print("PASS: T19 representation and T20 pending state")
