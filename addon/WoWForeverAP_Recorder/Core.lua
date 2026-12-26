-- WoWForeverAP Recorder: namespace, the event dispatcher and the helpers every other file shares. This addon loads
-- on its own, so it carries its own copies of the main addon's tryCall, Events and exploredAreaIds (the shared spec
-- runs the same cases against both). Nothing here prints, shows a frame or touches UI state.
local addonName, ns = ...

ns.name = addonName
ns.refused = {} -- [source] = { [event] = true } for events the client refused to register
ns.registered = {} -- [source] = number of events that were registered

--- Drops the success flag of a pcall and keeps every other value: a table plus `unpack` would stop at a nil.
local function results(ok, ...)
    if ok then
        return ...
    end
end

--- Calls `fn` when it exists and returns its results; a missing function or an error (for example from
--- restricted values) counts as "no answer" and returns nothing.
function ns.tryCall(fn, ...)
    if type(fn) ~= "function" then
        return
    end
    return results(pcall(fn, ...))
end

--- `tryCall` for a function of a Blizzard table that may itself be missing: `ns.call(C_Map, "GetMapInfo", id)`.
function ns.call(owner, name, ...)
    if type(owner) ~= "table" then
        return
    end
    return ns.tryCall(owner[name], ...)
end

local Events = {}
ns.Events = Events

local handlers = {}
local frame

local function reportError(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

--- Calls every handler of `event`; one failing handler must not keep the others from running.
function Events.dispatch(event, ...)
    for _, handler in ipairs(handlers[event] or {}) do
        local ok, err = pcall(handler, ...)
        if not ok then
            reportError(err)
        end
    end
end

--- Registers `handler(...)` for a game event; the frame is created on first use.
function Events.register(event, handler)
    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", function(_, firedEvent, ...)
            Events.dispatch(firedEvent, ...)
        end)
    end
    handlers[event] = handlers[event] or {}
    handlers[event][#handlers[event] + 1] = handler
    frame:RegisterEvent(event)
end

--- Like register, for an event the client may not know: skips it (and returns false) when the client reports it as
--- invalid or refuses the registration, so one missing event cannot stop the rest of the file from loading.
function Events.tryRegister(event, handler)
    local isEventValid = C_EventUtils and C_EventUtils.IsEventValid
    if type(isEventValid) == "function" and isEventValid(event) ~= true then
        return false
    end
    return (pcall(Events.register, event, handler))
end

--- True for a value the client hides from addons (a "secret"); such a value is never compared, stored or printed.
function ns.isSecret(value)
    return type(issecretvalue) == "function" and issecretvalue(value) == true
end

local NPC_KINDS = { Creature = "npc", Vehicle = "npc", GameObject = "object" }
local GUID_ID_FIELD = 6

--- Kind ("npc" or "object") and numeric id of a creature, vehicle or object GUID. Players, pets, secrets and
--- anything that is not a GUID string give nothing. The GUID itself is never returned or stored.
function ns.idFromGuid(guid)
    if type(guid) ~= "string" or ns.isSecret(guid) then
        return nil
    end
    local fields = {}
    for field in guid:gmatch("[^-]+") do
        fields[#fields + 1] = field
    end
    local kind = NPC_KINDS[fields[1]]
    local id = tonumber(fields[GUID_ID_FIELD])
    if not kind or not id then
        return nil
    end
    return kind, id
end

--- Kind and id of the creature or object behind a unit token ("npc", "questnpc", "target", ...).
function ns.unitNpc(unit)
    return ns.idFromGuid(ns.tryCall(UnitGUID, unit))
end

local function plainText(value)
    return type(value) == "string" and not ns.isSecret(value) and value or nil
end

--- The player's level, faction ("Alliance" or "Horde") and the race and class files. Secrets and anything else
--- the client does not answer with the expected type are left out. No name and no GUID is read.
function ns.character()
    local level = ns.tryCall(UnitLevel, "player")
    if type(level) ~= "number" or ns.isSecret(level) then
        level = nil
    end
    local faction = plainText((ns.tryCall(UnitFactionGroup, "player")))
    if faction ~= "Alliance" and faction ~= "Horde" then
        faction = nil
    end
    local _, raceFile = ns.tryCall(UnitRace, "player")
    local _, classFile = ns.tryCall(UnitClass, "player")
    return { level = level, faction = faction, race = plainText(raceFile), class = plainText(classFile) }
end

--- The map the player stands on, or nil.
function ns.currentMap()
    local uiMapId = ns.call(C_Map, "GetBestMapForUnit", "player")
    if type(uiMapId) == "number" and not ns.isSecret(uiMapId) then
        return uiMapId
    end
    return nil
end

--- Area ids the client reports as explored at the player's position, ascending, plus the map they were read on.
--- Both the map APIs and the exploration API are optional: a missing or failing call gives an empty list.
function ns.exploredAreaIds()
    if not (C_Map and C_MapExplorationInfo) then
        return {}
    end
    local uiMapId = ns.tryCall(C_Map.GetBestMapForUnit, "player")
    -- The position (a Vector2D) goes to the exploration call unchanged, as Blizzard's own MapUtil does.
    local position = uiMapId and ns.tryCall(C_Map.GetPlayerMapPosition, uiMapId, "player")
    local answer = position and ns.tryCall(C_MapExplorationInfo.GetExploredAreaIDsAtPosition, uiMapId, position)
    local areaIds = {}
    for _, areaId in ipairs(type(answer) == "table" and answer or {}) do
        if type(areaId) == "number" then
            areaIds[#areaIds + 1] = areaId
        end
    end
    table.sort(areaIds)
    return areaIds, uiMapId
end

--- Registers `handler` for `event` as one of the observation `source`s. The handler returns the number of facts it
--- stored (0 is allowed) or nil for "nothing to report now" (it queued a job, filtered the unit out, or there is no
--- dataset yet). A number or a Lua error is reported to the store; an error never reaches the game.
function ns.observe(source, event, handler)
    local registered = Events.tryRegister(event, function(...)
        local ok, result = pcall(handler, ...)
        if not ok then
            pcall(ns.Store.noteObservation, source, nil, result)
        elseif type(result) == "number" then
            pcall(ns.Store.noteObservation, source, result)
        end
    end)
    if registered then
        ns.registered[source] = (ns.registered[source] or 0) + 1
    else
        ns.refused[source] = ns.refused[source] or {}
        ns.refused[source][event] = true
    end
    return registered
end
