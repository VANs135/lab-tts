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
    "river","stream","slope","slope_up_hex","front_hex","border"}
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
-- 行偏移方向，整表会差半格，同列行间边还会整列缺失。这里用合成格网锁住
-- normalize() 的口径，并检查真实盘面上每条边都有对偶、不出现单端孤边。
local gg={stagger={parity="odd",offset=-0.5}}
local cells2={{hex="901.000",on_map="1"},{hex="901.001",on_map="1"}}
local _,rows2=loader.normalize(cells2,{},gg)
local seen2={}
for _,r in ipairs(rows2) do seen2[r.hex_a.."|"..r.side_a]=r end
assert(seen2["901.000|SW"] and seen2["901.000|SW"].hex_b=="901.001"
    and seen2["901.000|SW"].side_b=="NE",
    "normalize: 同列行间边必须按格网补出来且对侧方向闭合")
assert(seen2["901.000|SE"] and seen2["901.000|SE"].hex_b==""
    and seen2["901.000|SE"].border=="1", "normalize: 出界侧必须是边界边")
local m2=loader.new(cells2,rows2)
assert(m2.neighbour("901.000","SW")=="901.001", "normalize: 同列行间边没接上")
assert(m2.neighbour("901.001","NE")=="901.000", "normalize: 对侧方向没闭合")
assert(m2.edge("901.000","SE").border==1, "normalize: 出界侧没标边界")
assert(m2.edge("901.000","SW").border==0, "normalize: 相邻侧被误标成边界")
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
