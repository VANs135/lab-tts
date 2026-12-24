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
