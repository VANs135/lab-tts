-- T14 / T15 / T21：地图样区的固定输入与期望。数据全部自造（901+ 段），不含原始地图资料。
local Area = dofile("titles/moscowa/map/area.lua")

local function eq(got, want, msg)
    assert(got == want, msg .. "：期望 " .. tostring(want) .. "，实际 " .. tostring(got))
end
local function yes(v, msg) assert(v, msg) end

-- ① 格边标明方向：上下坡归属格、工事正面归属格（从两侧查询得到同一条边）
local e1 = Area.edge("902.102", "NE")
eq(e1.slope, 2, "边 902.102|NE 应为陡坡")
eq(e1.slope_up_hex, "902.102", "陡坡高侧应为守方格")
eq(e1.front_hex, nil, "该格边不是工事正面")
local e2 = Area.edge("902.102", "W")
eq(e2.slope, 2, "边 902.102|W 应为陡坡")
eq(e2.front_hex, "902.102", "箭堡正面应归属守方格")
eq(Area.edge("901.102", "E").slope_up_hex, "901.102", "同一条格边从攻方侧查询，高侧应为攻方格")

-- ② T15：全体跨陡坡与仅部分跨陡坡
local all = Area.attack("902.102", { { hex = "902.101" }, { hex = "901.102" } })
yes(all.all_steep, "两名攻方都跨陡坡时应判为全体跨陡坡")
eq(all.steep_count, 2, "跨陡坡的攻方人数")
local part = Area.attack("902.102", { { hex = "902.101" }, { hex = "901.102" }, { hex = "902.103" } })
yes(part.any_steep, "至少一名攻方跨陡坡")
yes(not part.all_steep, "加入只跨斜坡的攻方后，不应再判为全体跨陡坡")
eq(part.per_attacker[3].slope, 1, "第三名攻方跨的是斜坡")
eq(part.per_attacker[3].steep, false, "斜坡不计入陡坡")
yes(Area.crossing("901.102", "902.102").downhill, "处于高侧的攻方应为下坡")
yes(Area.crossing("902.101", "902.102").uphill, "处于低侧的攻方应为上坡")

-- ③ T21：未标格边不得当平地
local u = Area.crossing("901.101", "902.102")
yes(not u.known, "未标格边应返回 known=false")
eq(u.slope, nil, "未标格边不得给出坡种（不得当平地）")
local atk = Area.attack("902.102", { { hex = "902.101" }, { hex = "901.101" } })
eq(#atk.unknown, 1, "应报出 1 条未知格边")
yes(not atk.all_steep, "含未知格边时不得直接给出全体跨陡坡的结论")

-- ④ 桥渡
eq(Area.crossing("903.102", "902.102").bridge, 1, "该格边应有桥")
eq(Area.crossing("903.102", "902.102").river, 1, "该格边应有河")
eq(Area.crossing("903.103", "902.102").stream, 1, "该格边应有溪")

-- ⑤ T14 相关：工事正面与剧本独立覆盖
eq(Area.effective("902.102", "E", nil, nil).bridge, 1, "基础库中桥可用")
eq(Area.effective("902.102", "E", "sample_scenario", "1812-09-08").bridge, 0,
   "该剧本自指定日期起停用木桥")
eq(Area.effective("902.102", "E", "sample_scenario", "1812-09-06").bridge, 1,
   "生效日期之前桥仍可用")

-- ⑥ 剧本覆盖只有一套口径：core 的 map_overrides，样区旧写法折算成同一记录
local sample = dofile("titles/moscowa/scenarios/sample_scenario.lua")
local ov = Area.overridesOf(sample)
eq(#ov, 1, "样区旧写法应折算出 1 条覆盖")
eq(ov[1].edge, "902.102|903.102", "折算出共享格边 id（两格字典序小者在前）")
eq(ov[1].kind, "bridge", "折出的覆盖字段名")
eq(ov[1].value, 0, "折出的覆盖取值")
eq(ov[1].from_date, "1812-09-07", "旧写法的生效日期保留")

-- core 口径直接生效：回合窗口内改值，窗口外回基础值
local coreScenario = {
    id = "tst-core-window",
    map_overrides = {
        { edge = "902.102|903.102", kind = "bridge", value = 0, ["from"] = 5, to = 10 },
    },
}
eq(#Area.overridesOf(coreScenario), 1, "core 口径应规整出 1 条覆盖")
eq(Area.effective("902.102", "E", coreScenario, 4).bridge, 1, "回合窗口之前应为基础值")
eq(Area.effective("902.102", "E", coreScenario, 7).bridge, 0, "回合窗口内应生效")
eq(Area.effective("902.102", "E", coreScenario, 11).bridge, 1, "回合窗口之后应回基础值")
eq(Area.effective("902.102", "E", coreScenario, 7).overridden_by, "tst-core-window",
   "生效的格边应记录覆盖来源")

-- 真实剧本按 id 能读到（id → 文件名），没写 map_overrides 时不覆盖也不报错
local real = Area.scenario("moscowa-schevardino")
yes(real ~= nil, "真实剧本应能按 id 读到")
eq(real and real.id, "moscowa-schevardino", "读到的应是舍瓦尔季诺")
eq(#Area.overridesOf(real), 0, "8.1.2 格边未定位，不应凭空产出覆盖")
eq(Area.effective("902.102", "E", "moscowa-schevardino", 3).bridge, 1,
   "无覆盖时取基础值，不报错")

-- 第 9 章同样按 id 能读到，且它的空 map_overrides 表示「条文无地图差异」
local real9 = Area.scenario("moscowa-borodino")
yes(real9 ~= nil, "莫斯科河会战应能按 id 读到")
eq(real9 and real9.id, "moscowa-borodino", "读到的应是莫斯科河会战")
eq(#Area.overridesOf(real9), 0, "第 9 章条文没有地图差异，空表不产出覆盖")
eq(Area.effective("902.102", "E", "moscowa-borodino", 20).bridge, 1,
   "第 9 章整局不覆盖格边，任何回合都取基础值")

-- 未知名与路径注入都不得读文件
eq(Area.scenario("no_such_scenario_here"), nil, "未知名应返回 nil")
eq(Area.scenario("../secrets"), nil, "带路径的 name 应被拒绝")
eq(Area.scenario(""), nil, "空名应返回 nil")
eq(Area.effective("902.102", "E", "no_such_scenario_here", 1).bridge, 1,
   "读不到剧本时取基础值")

print("OK: moscowa map sample -- 方向性格边、全体/部分跨陡坡、未知格边不当平地、桥渡与剧本覆盖")
