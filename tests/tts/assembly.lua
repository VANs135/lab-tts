local session = dofile("tts/session.lua")
local panel = dofile("tts/panel.lua")
local assembly = dofile("tts/assembly.lua")

local function deepcopy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[deepcopy(k)] = deepcopy(v) end
    return out
end

local function assertEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function assertTruthy(value, label)
    if not value then error(label or "expected truthy", 2) end
end

local function newRuntime()
    local rt = {
        calls = { units = {}, adds = {}, removes = {}, xml = {}, shown = {}, hidden = {}, logs = {} },
        failGuid = nil,
        failMarker = nil,
    }
    function rt.setXml(xml)
        rt.calls.xml[#rt.calls.xml + 1] = xml
        return { ok = true }
    end
    function rt.show(id)
        rt.calls.shown[#rt.calls.shown + 1] = id
        return { ok = true }
    end
    function rt.hide(id)
        rt.calls.hidden[#rt.calls.hidden + 1] = id
        return { ok = true }
    end
    function rt.broadcast(text)
        rt.calls.logs[#rt.calls.logs + 1] = text
    end
    function rt.getInputValue(id)
        return rt.input and rt.input[id or "labInput"] or nil
    end
    function rt.applyUnit(guid, afterState, beforeState, changes)
        rt.calls.units[#rt.calls.units + 1] = {
            guid = guid, after = afterState, before = beforeState, changes = changes,
        }
        if rt.failGuid == guid then
            return false, "simulated unit writeback failure"
        end
        return { ok = true }
    end
    function rt.addMarker(record)
        rt.calls.adds[#rt.calls.adds + 1] = record
        if rt.failMarker and (rt.failMarker == record.id or rt.failMarker == record.guid) then
            return false, "simulated marker add failure"
        end
        return { ok = true }
    end
    function rt.removeMarker(record)
        rt.calls.removes[#rt.calls.removes + 1] = record
        if rt.failMarker and (rt.failMarker == record.id or rt.failMarker == record.guid) then
            return false, "simulated marker remove failure"
        end
        return { ok = true }
    end
    return rt
end

local function baseOpts(rt)
    return {
        session = session,
        panel = panel,
        runtime = rt,
        sideColors = { FR = "Blue", RU = "Red" },
        units = {
            ["g-fr-inf"] = {
                instance = "fr-inf/regiment",
                strength = 12,
                formation = "line",
                facing = "N",
                flipped = false,
                ammo = 5,
            },
            ["g-ru-inf"] = {
                instance = "ru-inf/regiment",
                strength = 9,
                formation = "column",
                facing = "S",
                flipped = false,
                ammo = 3,
            },
        },
        markers = {
            { id = "old", guid = "g-marker-old", target = "g-fr-inf", present = true },
        },
    }
end

-- 1. Real UI.setXml/UI.show, side colors, authorization, writeback, idempotency.
do
    local rt = newRuntime()
    local a = assembly.new(baseOpts(rt))
    local action = session.newAction({
        id = "tst-a30",
        step = "combat",
        side = "FR",
        options = { { id = "hold", label = "保持" }, { id = "assault", label = "突击" } },
        effects = {
            units = { { guid = "g-fr-inf", strength = 10, formation = "square",
                facing = "SW", flipped = true, ammoDelta = -1 } },
            markers = {
                add = { { id = "pgd", guid = "g-marker-pgd", target = "g-fr-inf" } },
                remove = { { id = "old", guid = "g-marker-old", target = "g-fr-inf" } },
            },
            log = "FR 步兵突击",
        },
    })
    local shown = a:present(action)
    assertTruthy(shown.ok, "present ok")
    assertEq(#rt.calls.xml, 1, "setXml called")
    assertEq(rt.calls.shown[1], "labPanel", "show panel")
    assertTruthy(shown.xml:find('color="#2A6FDB"', 1, true), "FR blue color applied")
    assertTruthy(shown.xml:find("作答方 FR", 1, true), "panel shows answering side")

    local wrong = a:onButtonClick("Red", "tst-a30|option:hold", "labBtn1")
    assertEq(wrong.ok, false, "wrong color rejected")
    assertTruthy(wrong.reason:find("wrong answering side", 1, true), "wrong side reason")
    assertEq(#rt.calls.units, 0, "wrong color no writeback")

    local res = a:onButtonClick("Blue", "tst-a30|option:hold", "labBtn1")
    assertTruthy(res.ok, "right color accepted")
    assertEq(res.result.kind, "done", "result done")
    assertEq(res.result.decision, "hold", "decision recorded")
    assertTruthy(res.writeback and res.writeback.ok, "writeback ok")
    assertEq(#rt.calls.units, 1, "unit written once")
    assertEq(#rt.calls.adds, 1, "marker added once")
    assertEq(#rt.calls.removes, 1, "marker removed once")
    assertEq(rt.calls.units[1].after.strength, 10, "strength written")
    assertEq(rt.calls.units[1].after.formation, "square", "formation written")
    assertEq(rt.calls.units[1].after.facing, "SW", "facing written")
    assertEq(rt.calls.units[1].after.flipped, true, "flip written")
    assertEq(rt.calls.units[1].after.ammo, 4, "ammo written")
    assertEq(a:unitState("g-fr-inf").ammo, 4, "local ammo state")
    assertEq(a:markerState("pgd|g-fr-inf").present, true, "marker added state")
    assertEq(a:markerState("old|g-fr-inf").present, false, "marker removed state")
    assertEq(res.panel.result.kind, "done", "done panel re-rendered")

    local dup = a:onButtonClick("Blue", "tst-a30|option:hold", "labBtn1")
    assertTruthy(dup.ok and dup.duplicate, "duplicate click is idempotent")
    assertEq(#rt.calls.units, 1, "duplicate does not rewrite unit")
    assertEq(#rt.calls.adds, 1, "duplicate does not re-add marker")
    assertEq(#rt.calls.removes, 1, "duplicate does not re-remove marker")

    local changed = a:onButtonClick("Blue", "tst-a30|option:assault", "labBtn2")
    assertEq(changed.ok, false, "cannot reselect after decision")
    assertEq(changed.reason, "already decided", "reselect reason")
    assertEq(#rt.calls.units, 1, "reselect does not rewrite")

    local ack = a:onButtonClick("Blue", "tst-a30|ack:ack", "labBtn1")
    assertTruthy(ack.ok and ack.ack, "ack accepted")
    assertEq(a.panelVisible, false, "panel hidden after ack")
    assertTruthy(#rt.calls.hidden >= 1, "UI.hide called")
end

-- 2. Writeback failure preserves settled decision/roll and retries without rerolling.
do
    local rt = newRuntime()
    rt.failMarker = "pgd-fail"
    local a = assembly.new(baseOpts(rt))
    local action = session.newAction({
        id = "tst-fail",
        step = "reaction",
        side = "FR",
        options = { { id = "fire", label = "射击" } },
        effects = {
            units = { { guid = "g-fr-inf", strength = 11, ammoDelta = -1 } },
            markers = {
                add = { { id = "pgd-fail", guid = "g-marker-fail", target = "g-fr-inf" } },
            },
        },
    })
    a:present(action)
    local rolled = a:roll(3, 4)
    assertTruthy(rolled.ok and rolled.raw == 34, "roll recorded")

    local res = a:onButtonClick("Blue", "tst-fail|option:fire", "labBtn1")
    assertTruthy(res.ok, "decision settled despite writeback failure")
    assertEq(res.result.kind, "done", "settled result preserved")
    assertEq(res.result.decision, "fire", "settled decision preserved")
    assertEq(res.result.roll, 34, "settled roll preserved")
    assertEq(res.writeback.ok, false, "writeback failure reported")
    assertTruthy(res.retry, "retry flag set")
    assertEq(#rt.calls.units, 1, "unit writeback ran once before marker failure")
    assertEq(#rt.calls.adds, 1, "failed marker add attempted once")
    assertEq(a:unitState("g-fr-inf").strength, 11, "unit state kept after failure")
    assertTruthy(a.pendingWriteback ~= nil, "pending writeback stored")

    local dup = a:onButtonClick("Blue", "tst-fail|option:fire", "labBtn1")
    assertTruthy(dup.ok and dup.duplicate, "duplicate still idempotent while retrying")
    assertEq(#rt.calls.units, 1, "duplicate no unit write")
    assertEq(#rt.calls.adds, 1, "duplicate no marker attempt")

    rt.failMarker = nil
    local retry = a:retryWriteback()
    assertTruthy(retry.ok, "retry succeeds")
    assertEq(#rt.calls.units, 1, "retry does not rewrite successful unit")
    assertEq(#rt.calls.adds, 2, "retry repeats only failed marker add")
    assertEq(a:unitState("g-fr-inf").ammo, 4, "ammo written once")
    assertEq(a.result.kind, "done", "result still done after retry")
    assertEq(a.result.roll, 34, "retry does not reroll")
    assertEq(a.current.action.roll.raw, 34, "action roll unchanged")
    assertEq(a:unitState("g-fr-inf").strength, 11, "strength still set once")
    assertEq(a.pendingWriteback, nil, "pending cleared after retry")
    assertEq(#a.undoStack, 1, "undo recorded only after complete writeback")
end

-- 3. Save/load restores pending decision, roll, supplies and done result.
do
    local rt = newRuntime()
    local a = assembly.new(baseOpts(rt))
    local action = session.newAction({
        id = "tst-save",
        step = "reaction",
        side = "RU",
        options = { { id = "go", label = "执行" }, { id = "pass", label = "放弃" } },
        missing = { { key = "range", label = "距离" } },
        effects = {
            units = { { guid = "g-ru-inf", strength = 8, ammoDelta = -1 } },
            markers = { add = { { id = "ru-pgd", guid = "g-ru-pgd", target = "g-ru-inf" } } },
        },
    })
    a:present(action)
    assertEq(a.result.kind, "missing", "starts missing")
    assertTruthy(a.lastPanel.xml:find('id="labInput"', 1, true), "missing panel exposes input field")
    a:roll(2, 5)
    local savedMissing = a:onSave()
    assertTruthy(type(savedMissing) == "string" and #savedMissing > 0, "save string")

    local rt2 = newRuntime()
    local b = assembly.new(baseOpts(rt2))
    local loaded = b:onLoad(savedMissing)
    assertTruthy(loaded.ok and loaded.restored, "load restored")
    assertEq(b.result.kind, "missing", "loaded missing result")
    assertEq(b.current.action.roll.raw, 25, "loaded roll preserved")
    assertEq(rt2.calls.shown[1], "labPanel", "loaded panel shown")

    rt2.input = { labInput = "3" }
    local supplied = b:onButtonClick("Red", "tst-save|supply:range", "labBtn1")
    assertTruthy(supplied.ok, "supply after load accepted through real 3-arg callback")
    assertEq(supplied.result.kind, "choice", "supply moves to choice")
    assertEq(supplied.result.rev, 1, "supply does not reroll/revision")
    assertEq(b.current.action.supplied.range, "3", "supplied value kept")

    local savedChoice = b:onSave()
    local rt3 = newRuntime()
    local c = assembly.new(baseOpts(rt3))
    local loadedChoice = c:onLoad(savedChoice)
    assertTruthy(loadedChoice.ok and loadedChoice.restored, "choice load restored")
    assertEq(c.result.kind, "choice", "loaded choice")
    assertEq(c.current.action.supplied.range, "3", "loaded supplied data")
    assertEq(c.current.action.roll.raw, 25, "loaded roll still preserved")

    local decided = c:onButtonClick("Red", "tst-save|option:go", "labBtn1")
    assertTruthy(decided.ok and decided.writeback and decided.writeback.ok, "decision after load writes back")
    assertEq(decided.result.kind, "done", "done after load")
    assertEq(decided.result.roll, 25, "same roll after load")
    assertEq(#rt3.calls.units, 1, "writeback once after load")
    assertEq(rt3.calls.units[1].after.strength, 8, "strength after load writeback")

    local savedDone = c:onSave()
    local rt4 = newRuntime()
    local d = assembly.new(baseOpts(rt4))
    local loadedDone = d:onLoad(savedDone)
    assertTruthy(loadedDone.ok and loadedDone.restored, "done load restored")
    assertEq(d.result.kind, "done", "loaded done result")
    assertEq(d.result.decision, "go", "loaded decision")
    assertEq(d.result.roll, 25, "loaded done roll")
    assertEq(#rt4.calls.units, 0, "load does not replay writeback")
    assertEq(rt4.calls.shown[1], "labPanel", "done panel shown on load")
end

-- 4. Undo reverts unit/marker/ammo/decision together, keeps public roll, redo reuses roll.
do
    local rt = newRuntime()
    local a = assembly.new(baseOpts(rt))
    local action = session.newAction({
        id = "tst-undo",
        step = "combat",
        side = "FR",
        options = { { id = "assault", label = "突击" } },
        effects = {
            units = {
                { guid = "g-fr-inf", strength = 10, formation = "square",
                    facing = "SW", flipped = true, ammoDelta = -1 },
                { guid = "g-ru-inf", strength = 7, formation = "column",
                    facing = "SE", flipped = true, ammoDelta = -1 },
            },
            markers = {
                add = { { id = "pgd", guid = "g-marker-pgd", target = "g-fr-inf" } },
                remove = { { id = "old", guid = "g-marker-old", target = "g-fr-inf" } },
            },
            log = "双方交战",
        },
    })
    a:present(action)
    a:roll(3, 6)
    local res = a:onButtonClick("Blue", "tst-undo|option:assault", "labBtn1")
    assertTruthy(res.ok and res.writeback.ok, "undo setup action complete")
    assertEq(#rt.calls.units, 2, "two units written")
    assertEq(#rt.calls.adds, 1, "marker added")
    assertEq(#rt.calls.removes, 1, "marker removed")
    assertEq(a:unitState("g-fr-inf").strength, 10, "fr strength changed")
    assertEq(a:unitState("g-ru-inf").strength, 7, "ru strength changed")
    assertEq(a:markerState("old|g-fr-inf").present, false, "old marker gone")
    assertEq(a:markerState("pgd|g-fr-inf").present, true, "new marker present")

    local rollLogsBefore = 0
    for _, entry in ipairs(a.log) do
        if entry.event == "roll" then rollLogsBefore = rollLogsBefore + 1 end
    end
    assertEq(rollLogsBefore, 1, "public roll logged")

    local undone = a:undoLast()
    assertTruthy(undone.ok and undone.undone, "undo succeeded")
    assertEq(#rt.calls.units, 4, "undo restored two units")
    assertEq(a:unitState("g-fr-inf").strength, 12, "fr strength restored")
    assertEq(a:unitState("g-fr-inf").formation, "line", "fr formation restored")
    assertEq(a:unitState("g-fr-inf").facing, "N", "fr facing restored")
    assertEq(a:unitState("g-fr-inf").flipped, false, "fr flip restored")
    assertEq(a:unitState("g-fr-inf").ammo, 5, "fr ammo restored")
    assertEq(a:unitState("g-ru-inf").strength, 9, "ru strength restored")
    assertEq(a:unitState("g-ru-inf").ammo, 3, "ru ammo restored")
    assertEq(a:markerState("old|g-fr-inf").present, true, "old marker restored")
    local removedMarker = a:markerState("pgd|g-fr-inf")
    assertTruthy(removedMarker == nil or removedMarker.present == false, "new marker removed on undo")
    assertEq(a.result.kind, "choice", "decision reopened after undo")
    assertEq(a.result.actionId, "tst-undo", "same action pending")
    assertEq(a.current.action.decision, nil, "decision cleared")
    assertEq(a.current.action.roll.raw, 36, "roll retained on pending action")
    assertEq(a.current.action.ammo.spent, 0, "ammo lock restored")
    assertEq(#a.undoStack, 0, "undo stack popped")

    local rollLogsAfter = 0
    for _, entry in ipairs(a.log) do
        if entry.event == "roll" then rollLogsAfter = rollLogsAfter + 1 end
        assertEq(entry.event == "undo" and entry.actionId or "", entry.event == "undo" and "tst-undo" or "", "undo log")
    end
    assertEq(rollLogsAfter, 1, "public roll not retracted by undo")
    assertEq(a.log[#a.log].event, "undo", "undo logged")
    assertEq(a.log[#a.log].actionId, "tst-undo", "undo log has action id")

    local redo = a:onButtonClick("Blue", "tst-undo|option:assault", "labBtn1")
    assertTruthy(redo.ok and redo.writeback and redo.writeback.ok, "redo complete")
    assertEq(redo.result.kind, "done", "redo done")
    assertEq(redo.result.roll, 36, "redo reuses public roll")
    assertEq(#rt.calls.units, 6, "redo writes units again")
    assertEq(a:unitState("g-fr-inf").strength, 10, "redo strength")
    assertEq(a:unitState("g-fr-inf").ammo, 4, "redo ammo")
    assertEq(#a.undoStack, 1, "redo records undo again")
end

-- 5. Violation panel override applies state through session and undo restores it.
do
    local rt = newRuntime()
    local a = assembly.new(baseOpts(rt))
    local state = {
        units = { ["fr-inf"] = { mp = 4, spent = 0, hex = "h1" } },
        log = {},
    }
    local v = session.violation({
        id = "tst-vio",
        side = "FR",
        step = "move",
        kind = "over_mp",
        limit = 2,
        requested = 3,
        rule = "13.1.1",
        unit = "fr-inf",
        to = "h2",
        cost = 2,
    })
    local shown = a:present(v, { violationState = state })
    assertTruthy(shown.ok, "violation panel shown")
    assertTruthy(shown.xml:find("移动力越界", 1, true), "violation text rendered")
    assertTruthy(shown.xml:find('id="labInput"', 1, true), "violation panel exposes reason input")
    local noReason = a:onButtonClick("Blue", "tst-vio|option:override", "labBtn3")
    assertEq(noReason.ok, false, "override needs reason")
    rt.input = { labInput = "必须前进" }
    local over = a:onButtonClick("Blue", "tst-vio|option:override", "labBtn3")
    assertTruthy(over.ok and over.result.kind == "done", "override settled")
    assertEq(state.units["fr-inf"].mp, 2, "violation state mp spent")
    assertEq(state.units["fr-inf"].spent, 2, "violation state spent recorded")
    assertEq(state.units["fr-inf"].hex, "h2", "violation state moved")
    assertEq(#state.log, 1, "violation state log recorded")
    local undone = a:undoLast()
    assertTruthy(undone.ok and undone.undone, "violation undo")
    assertEq(state.units["fr-inf"].mp, 4, "violation undo restores mp")
    assertEq(state.units["fr-inf"].spent, 0, "violation undo restores spent")
    assertEq(state.units["fr-inf"].hex, "h1", "violation undo restores hex")
    assertEq(#state.log, 0, "violation undo restores state log")
    assertEq(a.result.kind, "choice", "violation decision reopened")
end

-- 6. Adapter snapshot/load is included and rosterState stays shared after load.
do
    local rt = newRuntime()
    local adapter = {
        rosterState = {
            instances = { ["fr-inf/regiment"] = { id = "fr-inf/regiment", strength = 12, base = 12, losses = 0 } },
            byGuid = { ["g-fr-inf"] = "fr-inf/regiment" },
        },
    }
    function adapter.snapshot()
        return {
            version = 1,
            positions = { ["g-fr-inf"] = "0101" },
            roster = deepcopy(adapter.rosterState),
        }
    end
    function adapter:onLoad(data)
        adapter.rosterState = deepcopy(data.roster)
        return { ok = true, restored = true }
    end
    local a = assembly.new({
        session = session,
        panel = panel,
        runtime = rt,
        adapterInstance = adapter,
        sideColors = { FR = "Blue" },
        units = { ["g-fr-inf"] = { instance = "fr-inf/regiment", strength = 12, ammo = 4 } },
    })
    local action = session.newAction({
        id = "tst-adapter",
        step = "combat",
        side = "FR",
        options = { { id = "hit", label = "命中" } },
        effects = {
            units = { ["g-fr-inf"] = { strength = 8, ammoDelta = -1 } },
            markers = { add = { id = "hit-marker", guid = "g-hit-marker", target = "g-fr-inf" } },
        },
    })
    a:present(action)
    local res = a:onButtonClick("Blue", "tst-adapter|option:hit", "labBtn1")
    assertTruthy(res.ok and res.writeback.ok, "adapter action complete")
    assertEq(adapter.rosterState.instances["fr-inf/regiment"].strength, 8, "roster strength synced")
    assertEq(adapter.rosterState.instances["fr-inf/regiment"].losses, 4, "roster losses synced")
    local saved = a:onSave()
    assertTruthy(saved:find("roster", 1, true), "adapter snapshot included")

    local rt2 = newRuntime()
    local adapter2 = {
        rosterState = {
            instances = { ["fr-inf/regiment"] = { id = "fr-inf/regiment", strength = 12, base = 12, losses = 0 } },
            byGuid = { ["g-fr-inf"] = "fr-inf/regiment" },
        },
    }
    function adapter2.snapshot() return adapter.snapshot() end
    function adapter2:onLoad(data)
        adapter2.rosterState = deepcopy(data.roster)
        return { ok = true, restored = true }
    end
    local b = assembly.new({
        session = session,
        panel = panel,
        runtime = rt2,
        adapterInstance = adapter2,
        sideColors = { FR = "Blue" },
        units = { ["g-fr-inf"] = { instance = "fr-inf/regiment", strength = 8, ammo = 3 } },
    })
    local loaded = b:onLoad(saved)
    assertTruthy(loaded.ok and loaded.restored, "adapter combined load")
    assertEq(b.rosterState, adapter2.rosterState, "roster state reference resynced to adapter")
    assertEq(b.rosterState.instances["fr-inf/regiment"].strength, 8, "loaded roster strength")
    assertEq(b:unitState("g-fr-inf").ammo, 3, "loaded unit ammo")
    assertEq(#rt2.calls.units, 0, "load does not replay unit writeback")
end

-- 7. A configured side color is reserved; the other side gets a different palette color.
do
    local rt = newRuntime()
    local a = assembly.new({
        session = session, panel = panel, runtime = rt,
        sideColors = { FR = "Blue" },
        units = { ["g1"] = { strength = 5 } },
    })
    local action = session.newAction({
        id = "tst-color", step = "react", side = "RU",
        options = { { id = "ok", label = "好" } },
    })
    local shown = a:present(action)
    assertTruthy(shown.ok and shown.color ~= "#2A6FDB", "auto color must not collide with configured side color")
    local res = a:onButtonClick("White", "tst-color|option:ok", "labBtn1")
    assertTruthy(res.ok and res.result.kind == "done" and res.writeback.ok,
        "unmapped solo player can answer the other side")

    local rt2 = newRuntime()
    local b = assembly.new({
        session = session, panel = panel, runtime = rt2,
        sideColors = { FR = "#2A6FDB" },
        units = { ["g1"] = { strength = 5 } },
    })
    local action2 = session.newAction({
        id = "tst-color-hex", step = "react", side = "RU",
        options = { { id = "ok", label = "好" } },
    })
    local shown2 = b:present(action2)
    assertTruthy(shown2.ok and shown2.color ~= "#2A6FDB",
        "configured hex color is reserved from the palette")
    local denied = b:onButtonClick("#2A6FDB", "tst-color-hex|option:ok", "labBtn1")
    assertEq(denied.ok, false, "configured hex owner cannot answer the other side")
end

-- 8. Saved rosterState is restored even when the loaded adapter has no roster snapshot.
do
    local rt = newRuntime()
    local adapter = {}
    function adapter.snapshot() return { version = 1, positions = {} } end
    function adapter:onLoad(data) return { ok = true, restored = true } end
    local initialRoster = function()
        return {
            units = {},
            instances = { ["fr-inf/regiment"] = { id = "fr-inf/regiment", unitId = "fr-inf",
                base = 10, strength = 10, losses = 0 } },
            byGuid = { ["g-fr-inf"] = "fr-inf/regiment" },
        }
    end
    local a = assembly.new({
        session = session, panel = panel, runtime = rt, adapterInstance = adapter,
        rosterState = initialRoster(),
        sideColors = { FR = "Blue" },
        units = { ["g-fr-inf"] = { instance = "fr-inf/regiment", strength = 10, ammo = 2 } },
    })
    local action = session.newAction({
        id = "tst-roster-load", step = "combat", side = "FR",
        options = { { id = "ok", label = "好" } },
        effects = { units = { { guid = "g-fr-inf", strength = 8 } } },
    })
    a:present(action)
    local res = a:onButtonClick("Blue", "tst-roster-load|option:ok", "labBtn1")
    assertTruthy(res.ok and res.writeback.ok, "roster load setup complete")
    local saved = a:onSave()
    local rt2 = newRuntime()
    local b = assembly.new({
        session = session, panel = panel, runtime = rt2, adapterInstance = adapter,
        rosterState = initialRoster(),
        sideColors = { FR = "Blue" },
        units = { ["g-fr-inf"] = { instance = "fr-inf/regiment", strength = 8, ammo = 2 } },
    })
    local rosterRef = b.rosterState
    local loaded = b:onLoad(saved)
    assertTruthy(loaded.ok and loaded.restored, "roster load restored")
    assertEq(b.rosterState, rosterRef, "existing roster state table stays shared")
    assertEq(b.rosterState.instances["fr-inf/regiment"].strength, 8, "saved roster strength restored")
    assertEq(b:unitState("g-fr-inf").strength, 8, "unit strength matches restored roster")

    local sharedAdapter = {}
    sharedAdapter.rosterState = initialRoster()
    function sharedAdapter.snapshot() return { version = 1, positions = {} } end
    function sharedAdapter:onLoad(data) return { ok = true, restored = true } end
    local sharedRoster = sharedAdapter.rosterState
    local c = assembly.new({
        session = session, panel = panel, runtime = newRuntime(), adapterInstance = sharedAdapter,
        sideColors = { FR = "Blue" },
        units = { ["g-fr-inf"] = { instance = "fr-inf/regiment", strength = 8, ammo = 2 } },
    })
    local loadedC = c:onLoad(saved)
    assertTruthy(loadedC.ok and loadedC.restored, "shared adapter roster load restored")
    assertEq(c.rosterState, sharedRoster, "shared adapter roster table stays shared")
    assertEq(c.rosterState.instances["fr-inf/regiment"].strength, 8,
        "saved rosterState wins when adapter snapshot has no roster")
    assertEq(sharedAdapter.rosterState.instances["fr-inf/regiment"].strength, 8,
        "shared adapter roster updates in place")
    assertEq(c:unitState("g-fr-inf").strength, 8, "shared adapter unit strength matches restored roster")
end

-- 9. An incomplete writeback cannot be discarded by presenting another action.
do
    local rt = newRuntime()
    rt.failMarker = "bad"
    local a = assembly.new(baseOpts(rt))
    local first = session.newAction({
        id = "tst-pending-a", step = "combat", side = "FR",
        options = { { id = "ok", label = "好" } },
        effects = {
            units = { { guid = "g-fr-inf", strength = 10 } },
            markers = { add = { { id = "bad", guid = "g-marker-bad", target = "g-fr-inf" } } },
        },
    })
    a:present(first)
    local failed = a:onButtonClick("Blue", "tst-pending-a|option:ok", "labBtn1")
    assertTruthy(failed.ok and failed.writeback.ok == false and a.pendingWriteback ~= nil,
        "pending writeback stored")
    local second = session.newAction({
        id = "tst-pending-b", step = "combat", side = "FR",
        options = { { id = "ok", label = "好" } },
        effects = { units = { { guid = "g-fr-inf", strength = 7 } } },
    })
    local blocked = a:present(second)
    assertEq(blocked.ok, false, "present blocked while writeback pending")
    assertTruthy(blocked.retry and blocked.writeback == a.pendingWriteback, "blocked result points to pending writeback")
    assertEq(a.current.action.id, "tst-pending-a", "active panel remains on failed action")
    rt.failMarker = nil
    local retried = a:retryWriteback()
    assertTruthy(retried.ok and a.pendingWriteback == nil, "retry clears pending writeback")
    assertEq(a:markerState("bad|g-fr-inf").present, true, "pending marker written on retry")
end

-- 10. Violation cancel/revise do not apply effects; only override writes them.
do
    local rt = newRuntime()
    local a = assembly.new(baseOpts(rt))
    local v = session.violation({
        id = "tst-vio-effects", side = "FR", step = "move", kind = "over_mp",
        limit = 2, requested = 3, rule = "13.1.1", unit = "fr-inf", to = "h2", cost = 2,
        effects = { units = { { guid = "g-fr-inf", strength = 5, ammoDelta = -1 } } },
    })
    a:present(v)
    local res = a:onButtonClick("Blue", "tst-vio-effects|option:cancel", "labBtn2")
    assertTruthy(res.ok and res.result.kind == "done", "cancel settled")
    assertEq(#rt.calls.units, 0, "cancel must not write effects")
    assertEq(a:unitState("g-fr-inf").strength, 12, "cancel keeps unit strength")
    assertEq(a:unitState("g-fr-inf").ammo, 5, "cancel keeps unit ammo")
end

-- 11. Unknown unitId becomes a retryable writeback failure instead of throwing.
do
    local rt = newRuntime()
    local roster = {
        active = function() error("unknown unit missing-unit") end,
    }
    local a = assembly.new({
        session = session, panel = panel, runtime = rt, roster = roster,
        rosterState = { units = {}, instances = {}, byGuid = {} },
        sideColors = { FR = "Blue" },
        units = { ["g1"] = { strength = 10 } },
    })
    local action = session.newAction({
        id = "tst-unknown-unit", step = "combat", side = "FR",
        options = { { id = "ok", label = "好" } },
        effects = { units = { { unitId = "missing-unit", strength = 5 } } },
    })
    a:present(action)
    local ok, res = pcall(function()
        return a:onButtonClick("Blue", "tst-unknown-unit|option:ok", "labBtn1")
    end)
    assertTruthy(ok, "unknown unit target must not throw")
    assertTruthy(res.ok and res.result.kind == "done", "decision remains settled")
    assertTruthy(res.writeback and res.writeback.ok == false and res.retry,
        "unknown unit target is a retryable writeback failure")
    assertTruthy(a.pendingWriteback ~= nil, "unknown target stays pending for recovery")
end

-- 12. panel.render(result) without opts keeps the original default text color.
do
    local action = session.newAction({
        id = "tst-default-color", step = "react", side = "FR",
        options = { { id = "ok", label = "好" } },
    })
    local rendered = panel.render(session.result(action))
    assertTruthy(rendered.xml:find('color="#F0E6D0"', 1, true), "default text color preserved")
end

-- 13. 士气状态掉档（good → disorder）自动生成混乱标记；缺资产时只跳过盘面贴片。
do
    local rt = newRuntime()
    rt.markerAssets = { disorder = "g-bag-disorder" }
    local a = assembly.new(baseOpts(rt))
    local action = session.newAction({
        id = "tst-auto-marker", step = "combat", side = "FR",
        options = { { id = "apply", label = "结算" } },
        effects = { units = { { guid = "g-fr-inf", state = "disorder" } } },
    })
    a:present(action)
    local res = a:onButtonClick("Blue", "tst-auto-marker|option:apply", "labBtn1")
    assertTruthy(res.writeback and res.writeback.ok, "auto marker writeback ok")
    assertEq(#rt.calls.adds, 1, "disorder marker spawned once")
    assertEq(rt.calls.adds[1].asset, "disorder", "marker carries pack asset")
    assertEq(rt.calls.adds[1].target, "g-fr-inf", "marker bound to the unit")
    assertEq(a:unitState("g-fr-inf").state, "disorder", "unit state written")
    assertEq(a:markerState("disorder|g-fr-inf").present, true, "marker recorded as present")
end

-- 14. 没有注册标记资产时，状态照样写回，只是不生成盘面贴片。
do
    local rt = newRuntime()
    local a = assembly.new(baseOpts(rt))
    local action = session.newAction({
        id = "tst-auto-marker-gap", step = "combat", side = "FR",
        options = { { id = "apply", label = "结算" } },
        effects = { units = { { guid = "g-fr-inf", state = "pgd" } } },
    })
    a:present(action)
    local res = a:onButtonClick("Blue", "tst-auto-marker-gap|option:apply", "labBtn1")
    assertTruthy(res.writeback and res.writeback.ok, "state writeback ok without assets")
    assertEq(#rt.calls.adds, 0, "no marker op without registered asset")
    assertEq(a:unitState("g-fr-inf").state, "pgd", "state still written")
end

-- 15. 共享单位表：带 position_moves 收据的移动才允许改 hex，并落到 adapter。
do
    local rt = newRuntime()
    local adapter = {
        ruleUnits = {},
        positions = { ["g-fr-inf"] = "h1" },
        moved = nil,
    }
    function adapter:syncPosition(guid, hex)
        self.moved = { guid = guid, hex = hex }
        self.positions[guid] = hex
    end
    function adapter:placeRestoredCounter(guid, hex)
        self.placed = { guid = guid, hex = hex }
        return { ok = true }
    end
    local opts = baseOpts(rt)
    opts.adapterInstance = adapter
    opts.units = { ["g-fr-inf"] = { strength = 12, hex = "h1" } }
    local a = assembly.new(opts)
    assertEq(a.sharedRuleUnits, true, "adapter.ruleUnits makes units shared")
    -- 没有收据时移动被拒
    local bare = session.newAction({
        id = "tst-move-bare", step = "move", side = "FR",
        options = { { id = "go", label = "移动" } },
        effects = { units = { { guid = "g-fr-inf", hex = "h2" } } },
    })
    a:present(bare)
    local denied = a:onButtonClick("Blue", "tst-move-bare|option:go", "labBtn1")
    assertTruthy(denied.ok, "decision still settles")
    assertEq(denied.result.missing, nil, "no missing gate")
    assertTruthy(denied.writeback and denied.writeback.ok == false,
        "move without receipt is a retryable writeback failure")
    assertEq(a:unitState("g-fr-inf").hex, "h1", "unit keeps its hex without receipt")
    a.pendingWriteback = nil
    -- 带正确收据时移动生效
    local ok = session.newAction({
        id = "tst-move-ok", step = "move", side = "FR",
        options = { { id = "go", label = "移动" } },
        rule_commit = {
            kind = "move",
            position_moves = { ["g-fr-inf"] = { from = "h1", to = "h2" } },
        },
        effects = { units = { { guid = "g-fr-inf", hex = "h2" } } },
    })
    a:present(ok)
    local moved = a:onButtonClick("Blue", "tst-move-ok|option:go", "labBtn1")
    assertTruthy(moved.writeback and moved.writeback.ok, "receipt-backed move writes")
    assertEq(a:unitState("g-fr-inf").hex, "h2", "unit hex updated")
    assertTruthy(adapter.moved, "adapter asked to move the counter")
    assertEq(adapter.moved.guid, "g-fr-inf", "moved guid")
    assertEq(adapter.moved.hex, "h2", "moved to target hex")
end

-- 16. 存档去重：adapter 不再重复写 roster/ruleUnits，加载后状态与保存时一致。
do
    local rt = newRuntime()
    local adapter = {
        ruleUnits = {},
        positions = { ["g-fr-inf"] = "h1" },
        rosterState = { units = { u1 = { id = "u1" } }, instances = {}, byGuid = { ["g-fr-inf"] = "u1" } },
    }
    function adapter:snapshot()
        return {
            version = 1,
            positions = self.positions,
            ruleUnits = self.ruleUnits,
            roster = self.rosterState,
        }
    end
    function adapter:onLoad(data)
        self.positions = data.positions or self.positions
        self.ruleUnits = data.ruleUnits or self.ruleUnits
        self.rosterState = data.roster or self.rosterState
        return { ok = true }
    end
    function adapter:syncPosition(guid, hex)
        self.positions[guid] = hex
    end
    function adapter:placeRestoredCounter()
        return { ok = true }
    end
    local opts = baseOpts(rt)
    opts.adapterInstance = adapter
    opts.rosterState = { units = { u1 = { id = "u1" } }, instances = {}, byGuid = { ["g-fr-inf"] = "u1" } }
    opts.units = { ["g-fr-inf"] = { strength = 12, hex = "h1", state = "disorder" } }
    local a = assembly.new(opts)
    assertEq(a.sharedRuleUnits, true, "shared mode for dedup case")
    local saved = a:onSave()
    assertTruthy(type(saved) == "string" and #saved > 0, "save encodes to a string")
    local decoded = a:_decodeSave(saved)
    -- 重复的两份被去掉，顶层那份保留
    assertEq(decoded.adapter.roster, nil, "adapter roster deduped away")
    assertEq(decoded.adapter.ruleUnits, nil, "adapter ruleUnits deduped away")
    assertTruthy(decoded.adapter.dedupRoster, "roster dedup flagged")
    assertTruthy(decoded.adapter.dedupUnits, "units dedup flagged")
    assertTruthy(type(decoded.rosterState) == "table", "top-level roster kept")
    assertTruthy(type(decoded.units) == "table", "top-level units kept")
    -- 改状态再加载，应回到保存时
    a.units["g-fr-inf"].state = "pgd"
    local loaded = a:onLoad(saved)
    assertTruthy(loaded.ok and loaded.restored, "load restores panel state")
    assertEq(a:unitState("g-fr-inf").state, "disorder", "state restored from save")
    assertTruthy(type(a.adapter.rosterState) == "table", "adapter roster refilled")
    assertTruthy(a.adapter.ruleUnits["g-fr-inf"] ~= nil, "adapter ruleUnits refilled")
end

-- 17. 存档不得清可达域：TTS 自动存档会随时触发 onSave。早先高亮用 spawn 色块时
--     在 onSave 里调 adapter._clearReach 防绿块进档；现在高亮是矢量线，不清。
--     这一清会把玩家正在拖的算子的可达域与移动力范围抹掉（声明的行动却还挂着）。
do
    local cleared = 0
    local adapter = {
        ruleUnits = {},
        positions = { ["g-fr-inf"] = "h1" },
        rosterState = { units = {}, instances = {}, byGuid = {} },
        reach = { guid = "g-fr-inf", from = "h1", list = { { hex = "h2" } } },
    }
    function adapter:snapshot()
        return { version = 1, positions = self.positions, ruleUnits = self.ruleUnits, roster = self.rosterState }
    end
    function adapter:onLoad(data) return { ok = true } end
    function adapter._clearReach(self)
        cleared = cleared + 1
    end
    local opts = baseOpts(newRuntime())
    opts.adapterInstance = adapter
    opts.units = { ["g-fr-inf"] = { strength = 12, hex = "h1" } }
    local a = assembly.new(opts)
    local saved = a:onSave()
    assertTruthy(type(saved) == "string" and #saved > 0, "onSave still encodes a payload")
    assertEq(cleared, 0, "onSave must not clear the reachable domain")
    assertTruthy(adapter.reach ~= nil and adapter.reach.guid == "g-fr-inf",
        "reach survives an autosave")
end

print("PASS: Issue #30 TTS panel assembly -- real UI.setXml/show, side colors and authorization, unit/marker/ammo writeback, failure retry, save/load, undo with preserved roll")
-- TTS checkpoints: skip the duplicate adapter payload, never cache stale
-- state between ticks, and handle hosts with missing or broken JSON support.
do
    local oldJSON = JSON
    local adapterModule = dofile("tts/adapter.lua")
    local roster = {instances={one={id="one",strength=5}}, byGuid={abc="one"}, units={}}
    local ad = adapterModule.new({rosterState=roster, ruleUnits={abc={strength=5,hex="h1"}}})
    local opts = {session=session, panel=panel, adapterInstance=ad, showOnLoad=false}
    local a = assembly.new(opts)
    local api = dofile("tts/global.lua")({}, {}, {}, {})
    api.adapterInstance, api.panelRuntime = ad, a
    local calls = 0
    local adapterSave = ad.onSave
    function ad:onSave()
        calls = calls + 1
        return adapterSave(self)
    end
    local encoded = {}
    JSON = {encode=function(t)
        encoded[t]=true
        return assembly._json.encode(t)
    end}
    local detached = a:snapshot()
    assert(detached.adapter.roster and detached.adapter.ruleUnits)
    local old = api.onGlobalEvent("onSave")
    assert(calls==0 and encoded[a.units] and encoded[roster.instances] and not encoded[roster], "shared tables encoded directly, adapter saves once via panel")
    local decoded = a:_decodeSave(old)
    assert(decoded.adapter.dedupRoster and decoded.adapter.dedupUnits)
    a.units.abc.strength=3
    a.units.abc.points=3
    roster.instances.one.strength=3
    a.undoStack[1]={complete=true,before={units=detached.units,rosterState=detached.rosterState}}
    a.ruleReceipts.test={used=true}
    assert(detached.adapter.ruleUnits.abc.strength==5 and detached.rosterState.instances.one.strength==5)
    local changed=api.onGlobalEvent("onSave")
    local cur=a:_decodeSave(changed)
    assert(cur.units.abc.strength==3 and cur.rosterState.instances.one.strength==3)
    assert(cur.undoStack[1].before.units.abc.strength==5 and cur.ruleReceipts.test.used)
    encoded = {}
    a.units.abc.ammo=2
    local repeated=a:_decodeSave(api.onGlobalEvent("onSave"))
    assert(not encoded[detached.units] and repeated.units.abc.ammo==2 and repeated.undoStack[1].complete)
    a.undoStack[1]={complete=true,before={units={abc={strength=8}}}}
    assert(a:_decodeSave(api.onGlobalEvent("onSave")).undoStack[1].before.units.abc.strength==8)
    assert(a:onLoad(old).restored and ad.ruleUnits.abc.strength==5 and not a._checkpointUndo)
    assert(a:onLoad(changed).restored and ad.ruleUnits.abc.strength==3 and ad.rosterState.instances.one.strength==3)
    JSON.encode=function(t)
        if t==a.units then error("host refused record") end
        return assembly._json.encode(t)
    end
    assert(a:_decodeSave(a:onSave()).units.abc.strength==3, "data-specific host error falls back")
    JSON.encode=function() return "null" end
    assert(a:_decodeSave(a:onSave()).units.abc.strength==3, "invalid probe falls back")
    JSON=oldJSON
    api.panelRuntime=nil
    local alone=api.onGlobalEvent("onSave")
    assert(calls==1 and a:_decodeSave(alone).roster.instances.one.strength==3, "standalone adapter still saves")
end
print("PASS: checkpoint sharing, in-place mutations, undo, native fallback and standalone adapter")

do
    local old=JSON
    JSON={encode=assembly._json.encode}
    local a=assembly.new({session=session,panel=panel,showOnLoad=false})
    local function entry(n)
        return {complete=true,before={rosterState={value=n},units={x={strength=n}}},afterUnits={x={strength=4}}}
    end
    a.undoStack={entry(3),entry(3),entry(3),entry(2)}
    local raw=a:onSave()
    local d=assembly._json.decode(raw)
    assert(d.version==2 and d.undoStack[3].before.rosterState==2 and d.undoStack[2].before.units==1)
    assert(d.undoStack[4].before.units.x.strength==2 and d.undoStack[4].afterUnits==3)
    local b=assembly.new({session=session,panel=panel,showOnLoad=false})
    assert(b:onLoad(raw).ok and #b.undoStack==4)
    b.undoStack[1].before.units.x.strength=99
    assert(b.undoStack[3].before.units.x.strength==3)
    d.undoStack[2].before.rosterState=4
    assert(not b:onLoad(d).ok and b.undoStack[1].before.units.x.strength==99)
    a.undoStack[1]=entry(5)
    assert(b:onLoad(a:onSave()).ok and b.undoStack[2].before.rosterState.value==3)
    a.undoStack={entry(3)}
    assert(assembly._json.decode(a:onSave()).version==1 and b:onLoad(a:onSave()).ok)
    JSON=old
end
print("PASS compact checkpoint: chained references, invalid forward link, replacement and legacy save")

-- Moving a counter updates positions and panel state, not the large OOB.
-- Use real roster operations and count encoder calls instead of timing CI.
do
    local oldJSON, encodes = JSON, 0
    local module = dofile("titles/moscowa/bindings/roster.lua")
    local r = module.new({{id="r",strength=6,battalions={3,3}}})
    local id = "r/regiment"
    assert(module.bind(r,"a",id).ok)
    local ad = dofile("tts/adapter.lua").new({roster=module,rosterState=r,
        ruleUnits={a={hex="001.001", strength=6, ammo=2}}})
    local p = assembly.new({session=session,panel=panel,adapterInstance=ad,roster=module,showOnLoad=false})
    JSON = {encode=function(value)
        if value == r.instances then encodes=encodes+1 end
        return assembly._json.encode(value)
    end}
    local function saved()
        local data = p:_decodeSave(p:onSave())
        assert(data.adapter.dedupRoster)
        return data
    end
    p:warmRosterCheckpoint()
    local old = p:onSave()
    ad.positions.a="001.002"
    p.units.a.ammo=1
    local moved=saved()
    assert(moved.adapter.positions.a=="001.002" and moved.units.a.ammo==1 and encodes==1)
    assert(module.applyLossInstance(r,id,1).ok and saved().rosterState.instances[id].strength==5)
    assert(module.split(r,"r").ok and saved().rosterState.units.r.form=="battalion")
    assert(module.applyLoss(r,"r",1).ok and saved().rosterState.units.r.battalions[1].state=="onmap")
    assert(module.merge(r,"r").ok and saved().rosterState.instances[id].strength==4)
    p:_updateRoster("a",{strength=3})
    assert(saved().rosterState.instances[id].losses==3)
    assert(module.rebind(r,"b",id).ok and saved().rosterState.byGuid.b==id)
    assert(module.unbind(r,"b").ok and not saved().rosterState.byGuid.b)
    assert(module.bind(r,"a",id).ok and saved().rosterState.byGuid.a==id)
    assert(p:onLoad(old).restored and saved().rosterState.instances[id].strength==6)
    JSON=oldJSON
end
print("PASS: unchanged roster reused, live positions, ammo, losses, split, merge, binding and load")

-- #217 (T06/A11): 三个时间点另存读回与写回失败恢复闭环。
-- 移动中、反应待决、凭证已消费三个时间点各另存一次；读回后核对宿主原有数据
-- （位置/编成引用）、撤销深度、位置、兵力、MP、弹药和骰点；写回失败后另存读回
-- 必须保留 pending，恢复后重试只补失败项、重试只执行一次，且完整撤销历史可用。
do
    local function moveAdapter(initialHex)
        local adapter = {
            ruleUnits = {},
            positions = { ["g-fr-inf"] = initialHex },
            rosterState = { units = {}, instances = {}, byGuid = {} },
            placed = nil,
            syncs = {},
        }
        function adapter:snapshot()
            return { version = 1, positions = self.positions, ruleUnits = self.ruleUnits, roster = self.rosterState }
        end
        function adapter:onLoad(data)
            self.positions = deepcopy(data.positions or self.positions)
            self.ruleUnits = deepcopy(data.ruleUnits or self.ruleUnits)
            self.rosterState = deepcopy(data.roster or self.rosterState)
            return { ok = true, restored = true }
        end
        function adapter:syncPosition(guid, hex)
            self.syncs[#self.syncs + 1] = { guid = guid, hex = hex }
            self.positions[guid] = hex
        end
        function adapter:placeRestoredCounter(guid, hex)
            self.placed = { guid = guid, hex = hex }
            return { ok = true }
        end
        return adapter
    end

    -- A. 移动中（已声明未确认）：另存读回复原面板与起点位置，读回实例可继续确认。
    do
        local rt = newRuntime()
        local adapter = moveAdapter("h1")
        local opts = baseOpts(rt)
        opts.adapterInstance = adapter
        opts.units = { ["g-fr-inf"] = { strength = 12, hex = "h1", remaining_mp = 4 } }
        local a = assembly.new(opts)
        local action = session.newAction({
            id = "tst-move-pending", step = "move", side = "FR",
            options = { { id = "confirm", label = "确认" } },
            rule_commit = {
                kind = "move",
                position_moves = { ["g-fr-inf"] = { from = "h1", to = "h2" } },
            },
            effects = { units = { { guid = "g-fr-inf", hex = "h2", remaining_mp = 1 } },
                log = "FR 步兵移动" },
        })
        a:present(action)
        assertEq(#rt.calls.units, 0, "declared move writes nothing yet")
        local saved = a:onSave()
        assertTruthy(type(saved) == "string" and #saved > 0, "mid-move save encodes")

        local rt2 = newRuntime()
        local adapter2 = moveAdapter("h1")
        local opts2 = baseOpts(rt2)
        opts2.adapterInstance = adapter2
        opts2.units = { ["g-fr-inf"] = { strength = 12, hex = "h1", remaining_mp = 4 } }
        local b = assembly.new(opts2)
        local loaded = b:onLoad(saved)
        assertTruthy(loaded.ok and loaded.restored, "mid-move load restored")
        assertEq(adapter2.positions["g-fr-inf"], "h1", "host position unchanged while move pending")
        assertEq(b:unitState("g-fr-inf").remaining_mp, 4, "declared MP not yet spent")
        assertEq(b:unitState("g-fr-inf").hex, "h1", "panel hex still origin")
        assertEq(#b.undoStack, 0, "no undo depth before confirmation")
        assertEq(adapter2.placed, nil, "load must not replay the move placement")
        local confirmed = b:onButtonClick("Blue", "tst-move-pending|option:confirm", "labBtn1")
        assertTruthy(confirmed.ok and confirmed.writeback and confirmed.writeback.ok,
            "mid-move confirmation after load writes back")
        assertEq(b:unitState("g-fr-inf").hex, "h2", "confirmed hex applied")
        assertEq(b:unitState("g-fr-inf").remaining_mp, 1, "confirmed MP applied")
        assertEq(adapter2.positions["g-fr-inf"], "h2", "host position follows the move")
        assertEq(#b.undoStack, 1, "confirmation records one undo entry")
        local undone = b:undoLast()
        assertTruthy(undone.ok, "move undo after load works")
        assertEq(b:unitState("g-fr-inf").hex, "h1", "undo restores origin hex")
        assertEq(b:unitState("g-fr-inf").remaining_mp, 4, "undo restores MP")
        assertEq(adapter2.positions["g-fr-inf"], "h1", "undo restores host position")
    end

    -- B. 反应待决：完整撤销历史读回后仍可逐条撤销，兵力/弹药复原。
    for _,external in ipairs({false,true}) do
        local rt = newRuntime()
        local a = assembly.new(baseOpts(rt))
        for i, effects in ipairs({
            { guid = "g-fr-inf", strength = 11, ammoDelta = -1 },
            { guid = "g-fr-inf", strength = 10, ammoDelta = -1 },
        }) do
            local past = session.newAction({
                id = "tst-hist-" .. i, step = "combat", side = "FR",
                options = { { id = "ok", label = "好" } },
                effects = not external and { units = { effects } } or nil,
            })
            a:present(past,external and {effects={units={effects}}} or nil)
            local done = a:onButtonClick("Blue", "tst-hist-" .. i .. "|option:ok", "labBtn1")
            assertTruthy(done.ok and done.writeback.ok, "history action " .. i .. " completes")
        end
        assertEq(#a.undoStack, 2, "two completed actions recorded")
        assertEq(a:unitState("g-fr-inf").ammo, 3, "ammo spent across history")

        local pending = session.newAction({
            id = "tst-reaction-pending", step = "reaction", side = "RU",
            options = { { id = "fire", label = "射击" } },
            effects = { units = { { guid = "g-ru-inf", strength = 8 } } },
        })
        a:present(pending)
        a:roll(1, 2)
        local saved = a:onSave()

        local rt2 = newRuntime()
        local b = assembly.new(baseOpts(rt2))
        local loaded = b:onLoad(saved)
        assertTruthy(loaded.ok and loaded.restored, "reaction-pending load restored")
        assertEq(#b.undoStack, 2, "undo depth preserved across load")
        assertEq(b.current.action.roll.raw, 12, "pending roll preserved")
        assertEq(b:unitState("g-fr-inf").ammo, 3, "host ammo preserved")
        assertEq(b:unitState("g-fr-inf").strength, 10, "host strength preserved")
        -- 读档后撤销历史必须仍然可用：逐条撤销回到最初状态。
        for depth = 2, 1, -1 do
            local undone = b:undoLast()
            assertTruthy(undone.ok, "undo " .. depth .. " after load works")
            assertEq(#b.undoStack, depth - 1, "undo depth decreases")
        end
        assertEq(b:unitState("g-fr-inf").ammo, 5, "undo history restores starting ammo")
        assertEq(b:unitState("g-fr-inf").strength, 12, "undo history restores starting strength")
        local redo = b:onButtonClick("Blue", "tst-hist-1|option:ok", "labBtn1")
        assertTruthy(redo.ok and redo.writeback.ok, "redo after loaded-undo works")
        assertEq(b:unitState("g-fr-inf").strength, 11, "redo re-applies the first history step")
        assertEq(b:unitState("g-fr-inf").ammo, 4, "redo spends only the original ammunition")
        assertEq(b:unitState("g-ru-inf").strength, 9, "redo cannot inherit the pending opponent's effects")
        assertEq(#b.undoStack, 1, "redo records its undo entry again")
    end

    -- C. 凭证已消费：used 状态进档，读回后该条不可撤销，骰点保持。
    do
        local rt = newRuntime()
        local a = assembly.new(baseOpts(rt))
        local first = session.newAction({
            id = "tst-consumed", step = "move", side = "FR",
            options = { { id = "confirm", label = "确认" } },
            rule_commit = {
                kind = "move",
                position_moves = { ["g-fr-inf"] = { from = "h1", to = "h2" } },
            },
            effects = { units = { { guid = "g-fr-inf", hex = "h2", remaining_mp = 2 } } },
        })
        local opts = baseOpts(rt)
        local adapter = moveAdapter("h1")
        opts.adapterInstance = adapter
        opts.units = { ["g-fr-inf"] = { strength = 12, hex = "h1", remaining_mp = 4 } }
        local c = assembly.new(opts)
        c:present(first)
        c:roll(4, 5)
        local res = c:onButtonClick("Blue", "tst-consumed|option:confirm", "labBtn1")
        assertTruthy(res.ok and res.writeback.ok, "consumed setup completes")
        assertTruthy(c.ruleReceipts["tst-consumed"] ~= nil, "rule receipt recorded")
        -- 模拟下游行动已消费该凭证（如机会反应）。
        c.ruleReceipts["tst-consumed"].used = true
        assertEq(c:undoLast().ok, false, "consumed receipt cannot be undone")
        local saved = c:onSave()

        local rt2 = newRuntime()
        local adapter2 = moveAdapter("h2")
        local opts2 = baseOpts(rt2)
        opts2.adapterInstance = adapter2
        opts2.units = { ["g-fr-inf"] = { strength = 12, hex = "h2", remaining_mp = 2 } }
        local d = assembly.new(opts2)
        local loaded = d:onLoad(saved)
        assertTruthy(loaded.ok and loaded.restored, "consumed-receipt load restored")
        assertTruthy(d.ruleReceipts["tst-consumed"].used, "used flag preserved across load")
        assertEq(d.current.action.roll.raw, 45, "consumed-action roll preserved")
        local blocked = d:undoLast()
        assertEq(blocked.ok, false, "loaded used receipt still blocks undo")
        assertTruthy(blocked.reason:find("cannot undo receipt", 1, true), "block reason names the receipt")
    end

    -- D. 写回失败：另存读回保留 pending，恢复后重试只补失败项且只执行一次。
    do
        local rt = newRuntime()
        rt.failMarker = "pgd-hang"
        local a = assembly.new(baseOpts(rt))
        local action = session.newAction({
            id = "tst-hang", step = "combat", side = "FR",
            options = { { id = "fire", label = "射击" } },
            effects = {
                units = { { guid = "g-fr-inf", strength = 11, ammoDelta = -1 } },
                markers = { add = { { id = "pgd-hang", guid = "g-marker-hang", target = "g-fr-inf" } } },
            },
        })
        a:present(action)
        a:roll(2, 3)
        local res = a:onButtonClick("Blue", "tst-hang|option:fire", "labBtn1")
        assertTruthy(res.ok and res.writeback.ok == false and res.retry, "writeback failure reported")
        assertEq(a.result.roll, 23, "settled roll kept despite failure")
        assertEq(a:unitState("g-fr-inf").strength, 11, "unit op stays applied")
        assertEq(#rt.calls.adds, 1, "failed marker attempted once")
        local saved = a:onSave()

        local rt2 = newRuntime()
        rt2.failMarker = "pgd-hang" -- 宿主故障在新会话延续：读回后仍不可写回
        local b = assembly.new(baseOpts(rt2))
        local loaded = b:onLoad(saved)
        assertTruthy(loaded.ok and loaded.restored, "pending-failure load restored")
        assertTruthy(b.pendingWriteback ~= nil and b.pendingWriteback.complete == false,
            "pending writeback restored from save")
        assertEq(b.result.roll, 23, "settled roll preserved across load")
        local refused = b:present(session.newAction({
            id = "tst-hang-next", step = "combat", side = "FR",
            options = { { id = "ok", label = "好" } },
        }))
        assertEq(refused.ok, false, "new action stays blocked until recovery")
        local failedRetry = b:retryWriteback()
        assertTruthy(failedRetry.ok == false, "retry under host failure stays pending")
        assertEq(b.pendingWriteback ~= nil, true, "pending kept after failed retry")
        assertEq(#rt2.calls.adds, 1, "failed retry attempted once")

        rt2.failMarker = nil
        local retry = b:retryWriteback()
        assertTruthy(retry.ok, "retry succeeds after host recovers")
        assertEq(b.pendingWriteback, nil, "pending cleared")
        assertEq(#rt2.calls.adds, 2, "retry repeats only the failed marker add")
        assertEq(#rt2.calls.units, 0, "restored retry skips the already-applied unit op")
        assertEq(b:unitState("g-fr-inf").ammo, 4, "ammo written once across attempts")
        assertEq(#b.undoStack, 1, "undo recorded once after complete writeback")
        assertEq(b:retryWriteback().nothingToRetry, true, "second retry is a no-op")
        assertEq(#rt2.calls.adds, 2, "no-op retry writes nothing")
        local savedAgain = b:onSave()
        local rt3 = newRuntime()
        local e = assembly.new(baseOpts(rt3))
        local reloaded = e:onLoad(savedAgain)
        assertTruthy(reloaded.ok and reloaded.restored, "post-recovery save reloads")
        assertEq(e.pendingWriteback, nil, "recovered save carries no pending writeback")
        assertEq(#e.undoStack, 1, "undo depth preserved across reload")
        assertEq(e:unitState("g-fr-inf").ammo, 4, "host ammo consistent across reload")
    end
    print("PASS #217 three save-time checkpoints (move pending, reaction pending, receipt consumed),")
    print("     failure save/load retry closes once, full undo history usable after reload")
end
