local Adapter = dofile("tts/adapter.lua")
local posture = dofile("tts/posture.lua")
local binding = dofile("titles/moscowa/bindings/tts.lua")
local ad = Adapter.new({bindings=binding, ruleUnits={a={},b={},lost={removed=true}}})
local savedWait, callbacks = Wait, {}
Wait = {time=function(f) callbacks[#callbacks+1]=f end}
local function tile(id, yaw, roll)
    local obj = {guid=id, held_by_color="Blue", position={x=1,y=1,z=2}}
    local r = {x=0,y=yaw,z=roll}
    function obj.getRotation() return r end
    function obj.setRotation(rot) r=rot end
    return obj
end
local function turn(o, prev, nextAngle)
    local r=o.getRotation()
    ad:dispatch("onObjectRotate",o,nextAngle,r.z,"Blue",prev,r.z)
    r.y=nextAngle
end
-- Observe the orientation seen by the placement code, before the physics query.
function ad:_onDropImpl(_,o) return o.getRotation().y end
local function drop(o) return ad:dispatch("onObjectDrop","Blue",o) end
local a,b=tile("a",180,0),tile("b",0,180)
local carry=tile("a",300.9,180)
ad:onPickUp("Blue",carry)
carry.getRotation().y=315
ad:onPickUp("Blue",carry)
assert(drop(carry)==300, "pickup without rotation must not change facing")
ad:onPickUp("Blue",carry)
carry.getRotation().y=315
turn(carry,315,0)
turn(carry,0,45)
assert(drop(carry)==0, "two native ticks from 300 degrees must wrap to zero")
turn(a,180,225)
turn(b,0,315)
turn(a,225,270)
assert(drop(a)==240 and drop(b)==330)
assert(b.getRotation().z==180 and a.getRotation().z==0)
assert(ad:dispatch("onObjectDropped","Blue",a)==240)
for _,dir in ipairs({1,-1}) do
    for n=1,12 do
        local yaw=a.getRotation().y
        turn(a,yaw,(yaw+dir*45)%360)
        local actual=drop(a)
        assert(actual==(240+dir*30*n)%360)
        local deg=posture.angleFromRotation(a.getRotation())
        assert(posture.classifyDeg(deg).kind==(n%2==0 and "vertex" or "edge"))
    end
end
for _,id in ipairs({"marker","lost"}) do
    local o=tile(id,180,0)
    turn(o,180,225)
    assert(drop(o)==225)
end
local q=tile("a",180,0)
q.held_by_color=nil
turn(q,180,225)
turn(q,225,270)
callbacks[1]()
assert(q.getRotation().y==270)
callbacks[2]()
assert(q.getRotation().y==240)
turn(q,240,285)
ad:onLoad("")
callbacks[3]()
assert(q.getRotation().y==285)
ad:dispatch("onObjectRotate",q,285,0,"Blue",285,0)
assert(#callbacks==3)
-- TTS reports both angles rounded to the local 45° setting when flipping at 120°.
for _,face in ipairs({0,180}) do
    local f=tile("a",120,face)
    f.held_by_color=nil
    ad:dispatch("onObjectRotate",f,135,180-face,"Blue",135,face)
    f.getRotation().y=135
    f.getRotation().z=180-face
    callbacks[#callbacks]()
    assert(f.getRotation().y==120 and f.getRotation().z==180-face)
end
-- 不同玩家用不同原生步长，手持时看到同一个目标，松手与预览一致。
local frames={}
Wait.frames=function(f,n) assert(n==1);frames[#frames+1]=f end
local function flush()
    for _,f in ipairs(frames) do f() end
    frames={}
end
for _,degrees in ipairs({15,30,45,60,90}) do
    local o=tile("a",330,180)
    o.held_by_color="Red"
    ad:onPickUp("Red",o)
    o.held_spin_index=21
    flush()
    assert(o.held_spin_index==22)
    for _,dir in ipairs({1,-1}) do
        for n=1,12 do
            local y=o.getRotation().y
            local native=(y+dir*degrees)%360
            ad:dispatch("onObjectRotate",o,native,180,"Red",y,180)
            o.held_spin_index=native/15
            flush()
            assert(o.held_spin_index==(22+dir*2*n)%24)
            o.getRotation().y=o.held_spin_index*15
        end
    end
    assert(drop(o)==330 and o.getRotation().z==180)
end
local fast=tile("a",0,0)
turn(fast,0,45)
turn(fast,45,90)
flush()
assert(fast.held_spin_index==4)
turn(fast,90,45)
assert(drop(fast)==30)
fast.held_spin_index=17
flush()
assert(fast.held_spin_index==17,"released piece must not receive a stale preview")
Wait=savedWait
print("PASS hex rotation in both directions, held stacks, flip, delayed events and load")
