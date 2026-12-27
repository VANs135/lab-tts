local adapterModule = dofile("tts/adapter.lua")
local function near(a,b,eps,msg)
    assert(math.abs(a-b) <= eps, msg .. ": " .. tostring(a) .. " vs " .. tostring(b))
end

-- Snapping must never put a new counter inside the physical stack.
-- The unregistered top marker and board are absent from the rule roster.
do
    local savedPhysics, savedTime, savedGet = Physics, Time, getObjectFromGUID
    local pieces = {}
    local function tile(guid, y, height, pivot)
        local t = { y=y, height=height, calls=0 }
        pieces[guid] = t
        function t.getGUID() return guid end
        function t.getPosition() return {x=0, y=t.y, z=0} end
        function t.getRotation() return {x=0, y=30, z=0} end
        function t.getBounds()
            return {center={y=t.y+pivot},size={x=1.4,y=height,z=1.4}}
        end
        t.getBoundsNormalized = t.getBounds
        function t.setPosition(v) t.calls=t.calls+1; t.y=v.y; t.point=v end
        function t.setVelocity(v) t.velocity=v end
        function t.setAngularVelocity(v) t.angular=v end
        return t
    end
    local base=tile("base",1.5,0.2,0.1)
    local marker=tile("marker",1.7,0.3,0.15)
    local held=tile("hand",8,0.2,0.1)
    held.held_by_color="Blue"
    local a=tile("a",7,0.2,0.1)
    local b=tile("b",6,0.2,-0.1) -- flipped: pivot at the top
    local surface=tile("map",1.5,3,1.5)
    function surface.getBounds() return {center={y=3},size={x=100,y=3,z=100}} end
    getObjectFromGUID=function(guid) return pieces[guid] end
    Time={frame_count=1}
    Physics={cast=function(q)
        assert(q.type==3 and q.direction[2]==-1 and q.orientation[2]==30)
        return {{hit_object=marker},{hit_object=surface,point={y=1.55}},
            {hit_object=a},{hit_object=base},{hit_object=held}}
    end}
    local ad=adapterModule.new({})
    function ad:_worldOfHex() return {x=10,z=20} end
    assert(ad:_placeObject("a","001.001"))
    near(a.y,2.015,1e-6,"landing above unregistered marker, ignoring self and held tile")
    assert(a.point.x==10 and a.point.z==20 and a.velocity[1]==0 and a.angular[2]==0)
    -- Same-frame cast may not see the first piece yet.
    Physics.cast=function() return {{hit_object=marker}} end
    assert(ad:placeRestoredCounter("b","001.001").ok)
    near(b.y,2.43,1e-6,"same frame flipped placement")
    assert(base.calls==0 and marker.calls==0 and not base.velocity and not marker.angular)
    Time.frame_count=2
    Physics.cast=function() return {{hit_object=b},{hit_object=surface,point={y=1.55}}} end
    assert(ad:_placeObject("b","001.001"))
    near(b.y,1.765,1e-6,"old reservations gone and local board height used")
    Physics.cast=function() error("host query failed") end
    assert(not ad:placeRestoredCounter("a","001.001").ok and a.calls==1)
    assert(ad.runtime.place("a",{x=5,y=4,z=3}))
    near(a.y,4,1e-6,"off-board restore keeps explicit coordinates")
    Physics, Time, getObjectFromGUID = savedPhysics, savedTime, savedGet
end
print("PASS physical snap: actual stack, self, tilted board, flipped pivot, same frame, safe failure")

-- Release and settle callbacks from different pieces can interleave.
do
    local ad = adapterModule.new({})
    local count = 0
    function ad:_object(guid) return guid,nil,{x=1,z=2} end
    function ad:_onDropImpl(_,guid)
        count=count+1
        return {guid=guid,index=count}
    end
    local a=ad:dispatch("onObjectDrop","Red","a")
    local b=ad:dispatch("onObjectDrop","Red","b")
    assert(ad:dispatch("onObjectDropped","Red","a")==a)
    assert(ad:dispatch("onObjectDropped","Red","b")==b and count==2)
    assert(ad:dispatch("onObjectDrop","Red","a").index==3)
end
print("PASS drop callbacks: interleaved releases never re-snap a settled stack")
