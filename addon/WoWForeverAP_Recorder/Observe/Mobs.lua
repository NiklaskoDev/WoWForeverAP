-- Zone levels from the creatures the player meets: the level of one ordinary, hostile, non-player creature kind per
-- map and level. The creature id only makes the once-per-session key and is never stored; no name is read.
local _, ns = ...

local Store = ns.Store

-- UnitCreatureType ids that say nothing about a zone: critter, totem, non-combat pet, gas cloud
local IGNORED_TYPES = { [8] = true, [11] = true, [12] = true, [13] = true }
local seen = {} -- ["npcId:map:level"] = true for this session

--- True when the client answers exactly `expected` and the answer is not secret.
local function isPlain(value, expected)
    return not ns.isSecret(value) and value == expected
end

local function isOrdinaryHostile(unit)
    if not isPlain(ns.tryCall(IsInInstance), false) then
        return false
    end
    local isPlayer, isControlled = ns.tryCall(UnitIsPlayer, unit), ns.tryCall(UnitPlayerControlled, unit)
    if not (isPlain(isPlayer, false) and isPlain(isControlled, false)) then
        return false
    end
    if not isPlain(ns.tryCall(UnitCanAttack, "player", unit), true) then
        return false
    end
    return isPlain(ns.tryCall(UnitClassification, unit), "normal")
end

local function creatureTypeIsUseful(unit)
    local _, typeId = ns.tryCall(UnitCreatureType, unit)
    return type(typeId) == "number" and not ns.isSecret(typeId) and not IGNORED_TYPES[typeId]
end

--- Counts the unit's level on the current map when it passes every filter; returns 1 for a new sighting.
local function countUnit(unit)
    if type(unit) ~= "string" or not Store.dataset() then
        return nil
    end
    if not (isOrdinaryHostile(unit) and creatureTypeIsUseful(unit)) then
        return nil
    end
    local level = ns.tryCall(UnitLevel, unit)
    if type(level) ~= "number" or ns.isSecret(level) or level <= 0 then
        return nil
    end
    local kind, npcId = ns.unitNpc(unit)
    local uiMapId = ns.currentMap()
    if kind ~= "npc" or not uiMapId then
        return nil
    end
    local key = npcId .. ":" .. uiMapId .. ":" .. level
    if seen[key] then
        return nil
    end
    local record = Store.record("maps", uiMapId)
    if not record then
        return nil
    end
    seen[key] = true
    Store.addCount(record, "mobLevels", level)
    return 1
end

ns.observe("mobs", "NAME_PLATE_UNIT_ADDED", countUnit)
ns.observe("mobs", "PLAYER_TARGET_CHANGED", function() return countUnit("target") end)
ns.observe("mobs", "UPDATE_MOUSEOVER_UNIT", function() return countUnit("mouseover") end)
