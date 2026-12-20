-- TTS-facing, save-safe piece state. TTS objects are accessed only through injected adapters.
local M = {}

local allowed = {
    strength=true, losses=true, lossMarkers=true, formation=true, terrain=true, hex=true,
    order=true, ammo=true, status=true, prone=true, facing=true, position=true,
    fire=true, melee=true, skirmish=true, lance=true, occupiedHexes=true, presentation=true,
    fireClose=true, fireMedium=true, fireLong=true, moralePending=true
}

local function copy(source)
    local out = {}
    for k, v in pairs(source or {}) do out[k] = v end
    return out
end

local function validState(s)
    if type(s) ~= "table" then return false, "piece_state_must_be_table" end
    if s.strength ~= nil and (type(s.strength) ~= "number" or s.strength < 0) then
        return false, "invalid_strength"
    end
    if s.losses ~= nil and (type(s.losses) ~= "number" or s.losses < 0) then
        return false, "invalid_losses"
    end
    return true
end

function M.new(adapter, saved)
    assert(type(adapter) == "table" and type(adapter.encode) == "function"
        and type(adapter.decode) == "function", "JSON adapter required")
    local data = {version=1, pieces={}}
    if saved ~= nil and saved ~= "" then
        local decoded = type(saved) == "string" and adapter.decode(saved) or saved
        if type(decoded) == "table" and decoded.version == 1 and type(decoded.pieces) == "table" then
            data = decoded
        end
    end

    local api = {}
    local function mirror(guid)
        local piece = data.pieces[guid]
        if not piece or type(adapter.getObjectFromGUID) ~= "function" then return end
        local object = adapter.getObjectFromGUID(guid)
        if not object or type(object.setGMNotes) ~= "function" then return end
        if piece.originalGMNotes == nil and type(object.getGMNotes) == "function" then
            piece.originalGMNotes = object.getGMNotes() or ""
        end
        local marker = "LAB_STATE:" .. adapter.encode(piece)
        object.setGMNotes((piece.originalGMNotes or "") .. (piece.originalGMNotes and piece.originalGMNotes ~= "" and "\n" or "") .. marker)
    end

    function api.register(guid, definition, initial)
        assert(type(guid) == "string" and guid ~= "", "guid required")
        assert(type(definition) == "table" and type(definition.unitId) == "string", "unit definition required")
        if data.pieces[guid] then return {ok=false, reason="guid_already_registered"} end
        local piece = {
            guid=guid, unitId=definition.unitId, role=definition.role or "display",
            kind=definition.kind, side=definition.side, name=definition.name,
            initialStrength=definition.initialStrength,
            strength=(initial and initial.strength) or definition.initialStrength,
            losses=(initial and initial.losses) or 0,
            lossMarkers=(initial and initial.lossMarkers) or 0,
            fire=definition.fire, melee=definition.melee,
            skirmish=definition.skirmish, lance=definition.lance,
            fireClose=definition.fireClose, fireMedium=definition.fireMedium,
            fireLong=definition.fireLong,
            initialFire=definition.fire, initialMelee=definition.melee,
            initialSkirmish=definition.skirmish, initialLance=definition.lance,
            initialFireClose=definition.fireClose, initialFireMedium=definition.fireMedium,
            initialFireLong=definition.fireLong,
            formation=(initial and initial.formation),
            terrain=(initial and initial.terrain),
            hex=(initial and initial.hex),
            status=(initial and initial.status) or "unplaced"
        }
        local ok, reason = validState(piece)
        if not ok then return {ok=false, reason=reason} end
        data.pieces[guid] = piece
        mirror(guid)
        return {ok=true, piece=copy(piece)}
    end

    function api.get(guid)
        local piece = data.pieces[guid]
        return piece and copy(piece) or nil
    end

    function api.update(guid, patch)
        local piece = data.pieces[guid]
        if not piece then return {ok=false, reason="unknown_guid"} end
        if type(patch) ~= "table" then return {ok=false, reason="patch_must_be_table"} end
        for key, value in pairs(patch) do
            if not allowed[key] then return {ok=false, reason="unsupported_state_field_" .. tostring(key)} end
            piece[key] = value
        end
        local ok, reason = validState(piece)
        if not ok then return {ok=false, reason=reason} end
        mirror(guid)
        return {ok=true, piece=copy(piece)}
    end

    function api.applyLoss(guid, losses)
        local piece = data.pieces[guid]
        if not piece then return {ok=false, reason="unknown_guid"} end
        if type(losses) ~= "number" or losses < 0 or losses % 1 ~= 0 then
            return {ok=false, reason="losses_must_be_nonnegative_integer"}
        end
        if piece.role == "copy" or piece.status ~= "onmap" then
            return {ok=false, reason="piece_is_not_active"}
        end
        if type(piece.strength) ~= "number" then return {ok=false, reason="strength_missing"} end
        local applied = math.min(losses, piece.strength)
        piece.strength = piece.strength - applied
        piece.losses = (piece.losses or 0) + applied
        if piece.strength == 0 then piece.status = "eliminated" end
        mirror(guid)
        return {ok=true, applied=applied, strength=piece.strength, status=piece.status}
    end

    function api.applyCasualtyChange(guid, change)
        local piece = data.pieces[guid]
        if not piece then return {ok=false, reason="unknown_guid"} end
        if piece.role == "copy" or piece.status ~= "onmap" then
            return {ok=false, reason="piece_is_not_active"}
        end
        if type(change) ~= "table" or type(change.strength) ~= "number"
            or type(change.loss_markers) ~= "number" then
            return {ok=false, reason="invalid_casualty_change"}
        end
        piece.strength = change.strength
        piece.lossMarkers = change.loss_markers
        piece.losses = (piece.losses or 0) + (change.actual_strength_loss or 0)
        for _,key in ipairs({"fire","melee","skirmish","lance","fireClose","fireMedium","fireLong"}) do
            if change[key] ~= nil then piece[key] = change[key] end
        end
        if piece.strength <= 0 then piece.status = "eliminated" end
        mirror(guid)
        return {ok=true, guid=guid, strength=piece.strength, losses=piece.losses,
            lossMarkers=piece.lossMarkers, status=piece.status}
    end

    function api.save()
        return adapter.encode(data)
    end

    function api.load(savedData)
        local decoded = adapter.decode(savedData)
        if type(decoded) ~= "table" or decoded.version ~= 1 or type(decoded.pieces) ~= "table" then
            return {ok=false, reason="invalid_saved_fire_state"}
        end
        data = decoded
        for guid in pairs(data.pieces) do mirror(guid) end
        return {ok=true}
    end

    function api.snapshot()
        return copy(data.pieces)
    end

    return api
end

return M
