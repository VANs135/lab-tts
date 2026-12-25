-- Use a synthetic shared edge to check direction, review gate and immutability.
local loader=dofile("titles/moscowa/map/index.lua")
local a,b="901.001","902.001"
local cells={{hex=a,terrain="Clear",on_map="1"},{hex=b,terrain="Clear",on_map="1"}}
local edges={{hex_a=a,side_a="E",hex_b=b,side_b="W",road="2",path="0",rail="0",
bridge="0",ferry="0",river="0",stream="0",slope="2",slope_up_hex=b,front_hex=b,border="0"}}
local id=loader.edgeId(a,b)
assert(id==loader.edgeId(b,a))
local pending=loader.new(cells,edges)
assert(pending.edgeIndex[id] and pending.neighbour(b,"W")==a)
assert(pending.crossing(a,b).known==false and pending.crossing(a,b).slope==nil)
local map=loader.new(cells,edges,{[id]={evidence="synthetic test",blocked_waterline=false}})
local f,r=map.crossing(a,b),map.crossing(b,a)
assert(f.known and f.uphill and f.front and f.steep and f.path==1 and f.road==0)
assert(r.known and r.downhill and not r.front)
f.slope=99; assert(map.crossing(a,b).slope==2 and edges[1].slope=="2")
assert(map.crossing(a,"903.001").known==false)
assert(not pcall(loader.new,cells,{edges[1],edges[1]}))

-- Issue #166 F：水库／阻塞水线层的两态断言。全部是自造合成夹具（904/905 段），
-- 不用任何真实图源数据。列名与取值沿用地图编辑器：water_class ""/river/lake、
-- water_kind 0/1/2/3/4/5（5＝blocked_waterline 阻塞水线，2026-12-25 追加，独立于湖线）；
-- 空/0 ＝**尚未标记**，不是“确认没有”。
local function wsMap(edge_extra, review_extra)
    local c1,c2="904.001","905.001"
    local e={hex_a=c1,side_a="E",hex_b=c2,side_b="W",road="0",path="0",rail="0",bridge="0",
        ferry="0",river="0",stream="0",slope="0",slope_up_hex="",front_hex="",border="0"}
    for k,v in pairs(edge_extra or {}) do e[k]=v end
    local cs={{hex=c1,terrain="Clear",on_map="1"},{hex=c2,terrain="Clear",on_map="1"}}
    local review=review_extra and {[loader.edgeId(c1,c2)]=review_extra} or nil
    return loader.new(cs,{e},review), loader.edgeId(c1,c2), c1, c2
end
local wa,wb="904.001","905.001"
local wmap,wid=wsMap(nil,{evidence="water fixture"})

-- 未标：显式报缺，且**不得**给出 blocked_waterline（未知不等于 0）
local wmiss=wmap.crossing(wa,wb)
assert(wmiss.known==false and wmiss.reason=="edge_water_unmarked",
    "水线未标必须显式报缺 edge_water_unmarked")
assert(wmiss.blocked_waterline==nil, "水线未标时不得给出 blocked_waterline（未知不等于 0）")
local wr=wmap.rawCrossing(wa,wb)
assert(wr.water_layer_missing=="edge_water_unmarked" and wr.blocked_waterline==nil,
    "rawCrossing 对未标水线必须留缺，不得补 0")

-- 已标为不通行水：编辑器 wk=2 湖岸（说明.md §3 的 w=2＝湖线或阻塞水线）
local blk=wsMap({water_kind="2"},{evidence="water fixture"}).crossing(wa,wb)
assert(blk.known==true and blk.blocked_waterline==true and blk.water_kind==2
    and blk.water_kind_name=="lake_shore",
    "wk=2 必须给出 blocked_waterline=true 与 lake_shore")
assert(wsMap({water_kind="2"},{evidence="water fixture"}).rawCrossing(wa,wb).blocked_waterline==true,
    "rawCrossing 也应给出已标水线")

-- 已标为格边河流 wk=1：不是“不通行水线”
local riv=wsMap({water_kind="1"},{evidence="water fixture"}).crossing(wa,wb)
assert(riv.known==true and riv.blocked_waterline==false and riv.water_kind_name=="hexside_river",
    "wk=1 格边河流不得报成阻塞水线")

-- 已标为阻塞水线 wk=5（2026-12-25 追加的水类码，**独立于湖线**）：不通行，
-- 且**不写契约列 water_class**（写了 lake 会与“阻塞水线”撞成 edge_water_conflict）
local bwl=wsMap({water_kind="5"},{evidence="water fixture"}).crossing(wa,wb)
assert(bwl.known==true and bwl.blocked_waterline==true and bwl.water_kind==5
    and bwl.water_kind_name=="blocked_waterline",
    "wk=5 阻塞水线必须给出 blocked_waterline=true 与 blocked_waterline 名")
assert(bwl.water_class=="" , "wk=5 只写判据列，water_class 必须留空")
assert(wsMap({water_kind="5"},{evidence="water fixture"}).rawCrossing(wa,wb).blocked_waterline==true,
    "rawCrossing 也应认出 wk=5 阻塞水线")
-- wk=5 与 water_class=river 并存即自相矛盾：不挑一个当真，按冲突报未标
assert(wsMap({water_class="river",water_kind="5"},{evidence="x"}).crossing(wa,wb).reason
    =="edge_water_conflict", "阻塞水线与格边河并存必须报冲突")
-- 新增一个码**不得**改变既有码的含义：wk=2 仍是湖岸、wk=4 仍是渡口
assert(wsMap({water_kind="4"},{evidence="water fixture"}).crossing(wa,wb).blocked_waterline==false
    and wsMap({water_kind="4"},{evidence="water fixture"}).crossing(wa,wb).water_kind_name=="ford",
    "wk=4 渡口仍是不通行水线之外的既有码")

-- 只标契约列 water_class：lake 不通行、river 通行
assert(wsMap({water_class="lake"},{evidence="water fixture"}).crossing(wa,wb).blocked_waterline==true,
    "water_class=lake 不通行")
assert(wsMap({water_class="river"},{evidence="water fixture"}).crossing(wa,wb).blocked_waterline==false,
    "water_class=river 通行")

-- 两列互相矛盾、词表外的取值：一律显式报缺，绝不悄悄当成 0
assert(wsMap({water_class="lake",water_kind="1"},{evidence="x"}).crossing(wa,wb).reason
    =="edge_water_conflict", "两列矛盾必须报冲突")
assert(wsMap({water_class="sea"},{evidence="x"}).crossing(wa,wb).reason
    =="edge_water_class_invalid", "词表外的水类必须报未标")
assert(wsMap({water_kind="9"},{evidence="x"}).crossing(wa,wb).reason
    =="edge_water_kind_invalid", "词表外的水类码必须报未标")

-- 水线列与复核记录矛盾：报冲突，不挑一个当真
local cconf=wsMap({water_kind="2"},{evidence="water fixture",blocked_waterline=false})
assert(cconf.crossing(wa,wb).reason=="edge_water_conflict",
    "水线列与复核记录的 blocked_waterline 矛盾必须报冲突")
-- 复核记录仍是独立来源：水线列未标而复核记录确认“不是阻塞水线”时照旧放行
local wrev=wsMap(nil,{evidence="water fixture",blocked_waterline=false}).crossing(wa,wb)
assert(wrev.known==true and wrev.blocked_waterline==false,
    "复核记录确认 blocked_waterline=false 时照旧放行")
print("PASS water layer: marked/unmarked/conflict two-state assertions")

-- Actual CSV read is only a structural test. It does not approve annotations.
dofile("dist/moscowa/Global.lua")
local production=assert(LAB.newTitleMap())
assert(production.hexCount>8000 and production.edgeCount>24000)
local first=production.neighbour("001.000","E")
assert(first=="002.000" and not production.crossing("001.000",first).known)
local assembly=LAB.newScenarioAssembly({map=production})
assert(assembly.indexes.edgeIndex==production.edgeIndex)
print("PASS production map indexes; unreviewed crossings remain missing")

-- The packed index (what the table actually loads) must be byte-for-byte the
-- same map the CSVs describe, or a board highlight would disagree with a
-- settled crossing. Compare every hex and every hex side against fromBundle.
assert(LAB.packedMap and LAB.titleMapSource=="packed", "packed map not used")
local csvMap=assert(LAB.title_map.fromBundle(LAB))
assert(csvMap.hexCount==production.hexCount, "packed hex count drifted")
assert(csvMap.edgeCount==production.edgeCount, "packed edge count drifted")
local hexes=csvMap.hexes()
for _,h in ipairs(hexes) do
    local want,got=csvMap.terrain(h),production.terrain(h)
    assert(want and got, "packed terrain missing "..h)
    for _,k in ipairs({"hex","col","row","terrain","sub","settlement","settlement_name","on_map"}) do
        assert(tostring(want[k])==tostring(got[k]),
            "packed cell field "..k.." mismatch at "..h..": "..tostring(want[k]).." vs "..tostring(got[k]))
    end
end
local edgeFields={"hex_a","side_a","hex_b","side_b","road","path","rail","bridge","ferry",
    "river","stream","slope","slope_up_hex","front_hex","border","water_class","water_kind"}
local sides=csvMap.sides
for _,h in ipairs(hexes) do
    for _,s in ipairs(sides) do
        local want,got=csvMap.edge(h,s),production.edge(h,s)
        assert((want==nil)==(got==nil), "packed edge presence mismatch at "..h.."/"..s)
        if want then
            for _,k in ipairs(edgeFields) do
                assert(tostring(want[k])==tostring(got[k]),
                    "packed edge field "..k.." mismatch at "..h.."/"..s..": "
                    ..tostring(want[k]).." vs "..tostring(got[k]))
            end
            assert(production.neighbour(h,s)==csvMap.neighbour(h,s), "packed neighbour mismatch at "..h.."/"..s)
        end
    end
end
print("PASS packed map matches CSV cell by cell and side by side")

-- 边表的对面格必须以图板格网为准，不能照抄 CSV 的 hex_b：外部生成器若用错
-- 行偏移方向，整表会差半格。这里用合成格网锁住 normalize() 的口径：主口径是
-- 地图口径（奇数行向东偏半格，与 bindings/tts.lua 的 stagger 相同），另附一组
-- 向西偏半格的旧口径做对照，确认列差随偏移方向整体反号。最后检查真实盘面上
-- 每条边都有对偶、不出现单端孤边。
local gg={stagger={parity="odd",offset=0.5}}
local cells2={{hex="901.000",on_map="1"},{hex="901.001",on_map="1"}}
local _,rows2=loader.normalize(cells2,{},gg)
local seen2={}
for _,r in ipairs(rows2) do seen2[r.hex_a.."|"..r.side_a]=r end
assert(seen2["901.000|SE"] and seen2["901.000|SE"].hex_b=="901.001"
    and seen2["901.000|SE"].side_b=="NW",
    "normalize: 奇数行东偏时同列行间边应是 (901.000)SE-(901.001)NW")
assert(seen2["901.000|SW"] and seen2["901.000|SW"].hex_b==""
    and seen2["901.000|SW"].border=="1", "normalize: 出界侧必须是边界边")
local m2=loader.new(cells2,rows2)
assert(m2.neighbour("901.000","SE")=="901.001", "normalize: 同列行间边没接上")
assert(m2.neighbour("901.001","NW")=="901.000", "normalize: 对侧方向没闭合")
assert(m2.edge("901.000","SW").border==1, "normalize: 出界侧没标边界")
assert(m2.edge("901.000","SE").border==0, "normalize: 相邻侧被误标成边界")
-- 对照：同一对格、同一张图，偏移方向反过来（旧口径：奇数行向西偏半格）时
-- 同列行间边落到 SW/NE 一侧。两条都要成立，列差才算真的跟偏移方向走。
local gw={stagger={parity="odd",offset=-0.5}}
local _,rows2w=loader.normalize(cells2,{},gw)
local seen2w={}
for _,r in ipairs(rows2w) do seen2w[r.hex_a.."|"..r.side_a]=r end
assert(seen2w["901.000|SW"] and seen2w["901.000|SW"].hex_b=="901.001"
    and seen2w["901.000|SW"].side_b=="NE" and seen2w["901.000|SW"].border=="0",
    "normalize: 奇数行西偏时同列行间边应落在 SW/NE 一侧")
local m2w=loader.new(cells2,rows2w)
assert(m2w.neighbour("901.000","SW")=="901.001" and m2w.neighbour("901.001","NE")=="901.000",
    "normalize: 向西偏半格的对照组没闭合")
local _,same=loader.normalize(cells2,{},nil)
assert(#same==0, "normalize: 没有 stagger 时不得改写")

local holes,odd=0,0
for _,h in ipairs(production.hexes()) do
    for _,s in ipairs(sides) do
        local e=production.edge(h,s)
        if not e then holes=holes+1
        else
            local n=production.neighbour(h,s)
            if n then
                local back=false
                for _,s2 in ipairs(sides) do
                    if production.neighbour(n,s2)==h then back=true end
                end
                if not back then odd=odd+1 end
            end
        end
    end
end
assert(holes==0, "production map: 存在没有边对象的格侧 "..holes)
assert(odd==0, "production map: 存在不成对的邻接 "..odd)
print("PASS edge neighbour follows the board grid; every hex side is paired")

-- Issue #166 F：水线层对整张真实表的不变量。打包记录第 18/19 位带 wk/wc
-- （tools/build.py），fromPacked 还原后与 CSV 路径逐字段一致（上面的对偶循环
-- 已把 water_class/water_kind 纳入比对）。这里检查“已标 ⇔ 给出 blocked_waterline，
-- 未标 ⇔ 显式报缺”，并锁住阻塞水线（wk=5，17 行 → 34 个格侧）真的进了实机路径。
local wmarked, wmissing, wborder, wblocked = 0, 0, 0, 0
for _, h in ipairs(production.hexes()) do
    for _, s in ipairs(sides) do
        local e = production.edge(h, s)
        if e then
            local n = production.neighbour(h, s)
            local marked = (e.water_class ~= nil and e.water_class ~= "")
                or (e.water_kind ~= nil and e.water_kind ~= 0)
            if not n then
                wborder = wborder + 1
            else
                local c = production.crossing(h, n)
                assert((c.blocked_waterline ~= nil) == marked,
                    "水线层状态与 crossing().blocked_waterline 不一致 @ " .. h .. "/" .. s)
                if marked then
                    wmarked = wmarked + 1
                    assert(type(c.blocked_waterline) == "boolean", "已标水线必须给布尔值")
                    assert(not c.water_layer_missing, "已标水线不得再报缺")
                    if c.blocked_waterline then wblocked = wblocked + 1 end
                else
                    wmissing = wmissing + 1
                    assert(c.known == false and c.reason == "edge_water_unmarked",
                        "未标水线必须显式报缺 @ " .. h .. "/" .. s)
                    assert(c.blocked_waterline == nil, "未标水线不得给出 0")
                    assert(production.rawCrossing(h, n).water_layer_missing == "edge_water_unmarked",
                        "rawCrossing 对未标水线必须留缺 @ " .. h .. "/" .. s)
                end
            end
        end
    end
end
assert(wmarked + wmissing + wborder == 2 * production.edgeCount - wborder,
    "水线层遍历应覆盖每条边的两侧（内部边两侧、出界边一侧）")
assert(wmarked + wmissing > 40000, "水线层遍历的格侧数太少：" .. (wmarked + wmissing))
-- wk=5 阻塞水线 17 行（2026-12-25 维护者补丁）每行两侧都该在实机路径判不通行；
-- 湖岸（wc=lake / wk=2）另计，所以这里是下限不是等值。
assert(wblocked >= 34, "实机路径的阻塞水线格侧太少：" .. wblocked)
-- 水库格地形必须随打包格记录进实机（terrain 列表是动态的，这里锁住值本身）。
assert(production.terrain("006.026").terrain == "Reservoir/Mill", "水库格地形没进打包路径")
print("PASS water layer on the real table: " .. wmarked .. " marked sides ("
    .. wblocked .. " blocked), " .. wmissing .. " explicitly missing, "
    .. wborder .. " table-edge sides")
