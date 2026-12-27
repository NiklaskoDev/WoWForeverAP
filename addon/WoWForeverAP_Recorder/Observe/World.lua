-- What the player's own walking shows: new maps, who may fight where (zone faction), the start zones, the instances
-- the player enters (with the zone they came from), and the map areas the client marks as explored.
local _, ns = ...

local Store = ns.Store
local lastOutdoorMap -- session only: the zone map the player stood on before entering an instance
local ZONE_MAP_TYPE = 3

--- The record of the map the player stands on; a map the snapshot has not stored yet gets its basic fields now.
local function storeMap(uiMapId)
    local record = Store.record("maps", uiMapId)
    local info = ns.call(C_Map, "GetMapInfo", uiMapId)
    if record and record.name == nil and type(info) == "table" then
        Store.set(record, "name", info.name)
        Store.set(record, "type", info.mapType)
        Store.set(record, "parent", info.parentMapID)
    end
    return record, type(info) == "table" and info.mapType or nil
end

local function storePvp(record)
    local pvpType, isSubZone = ns.call(C_PvP, "GetZonePVPInfo")
    local faction = ns.character().faction
    if type(pvpType) == "string" and isSubZone ~= true and faction then
        Store.addToSet(record, "pvp", faction, pvpType)
    end
end

--- Records the instance the player stands in (name, size, difficulty, the zone it was entered from).
local function storeInstance(character)
    local name, instanceType, difficultyId, _, maxPlayers, _, _, instanceId, _, lfgDungeonId =
        ns.tryCall(GetInstanceInfo)
    local record = type(instanceId) == "number" and Store.record("instances", instanceId)
    if not record then
        return 0
    end
    Store.set(record, "name", name)
    Store.set(record, "type", instanceType)
    Store.set(record, "maxPlayers", maxPlayers)
    Store.addToSet(record, "difficulties", difficultyId)
    Store.lowest(record, "minLevel", character.level)
    if lastOutdoorMap then
        Store.addToSet(record, "entrances", lastOutdoorMap)
    end
    if type(lfgDungeonId) == "number" and lfgDungeonId > 0 then
        Store.set(record, "lfgDungeon", lfgDungeonId)
    end
    Store.set(record, "journal", ns.call(C_EncounterJournal, "GetInstanceForGameMap", instanceId))
    return 1
end

--- The map part: the zone the player stands on and its PvP status. Returns the number of records written and the
--- map's type.
local function storeMapAndPvp(uiMapId)
    local record, uiMapType = storeMap(uiMapId)
    if not record then
        return 0, uiMapType
    end
    storePvp(record)
    return 1, uiMapType
end

local function onWorldChanged()
    if not Store.dataset() then
        return nil
    end
    -- Forever has no dungeon maps, so inside an instance there may be no current map: the instance is recorded anyway.
    local uiMapId = ns.currentMap()
    local stored, uiMapType = 0, nil
    if uiMapId then
        stored, uiMapType = storeMapAndPvp(uiMapId)
    end
    local instanceType = select(2, ns.tryCall(GetInstanceInfo))
    if type(instanceType) == "string" and instanceType ~= "none" then
        return stored + storeInstance(ns.character())
    end
    if uiMapId and uiMapType == ZONE_MAP_TYPE then
        lastOutdoorMap = uiMapId
    end
    return uiMapId and stored or nil
end

--- A brand-new character's first login names the start zone of its race.
local function onEnteringWorld(isInitialLogin)
    local character, uiMapId = ns.character(), ns.currentMap()
    if isInitialLogin ~= true or character.level ~= 1 or not (Store.dataset() and uiMapId) then
        return nil
    end
    local completed = ns.call(C_QuestLog, "GetAllCompletedQuestIDs")
    local record = type(completed) == "table" and #completed == 0 and character.race and Store.record("maps", uiMapId)
    if not record then
        return nil
    end
    Store.addToSet(record, "starts", character.race)
    return 1
end

local function onAreasChanged()
    local dataset = Store.dataset()
    local areaIds, uiMapId = ns.exploredAreaIds()
    if not (dataset and uiMapId) then
        return nil
    end
    local stored = 0
    for _, areaId in ipairs(areaIds) do
        local record = Store.record("areas", areaId)
        if record then
            Store.set(record, "name", ns.call(C_Map, "GetAreaInfo", areaId))
            Store.addToSet(record, "maps", uiMapId)
            stored = stored + 1
        end
    end
    return stored
end

ns.observe("world", "ZONE_CHANGED_NEW_AREA", onWorldChanged)
ns.observe("world", "PLAYER_ENTERING_WORLD", onWorldChanged)
ns.observe("world", "PLAYER_ENTERING_WORLD", onEnteringWorld)
for _, event in ipairs({
    "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "MAP_EXPLORATION_UPDATED",
}) do
    ns.observe("areas", event, onAreasChanged)
end
