-- Reads that need no visit: the client's own tables of maps, dungeon journal, factions, dungeon finder activities,
-- battlegrounds and professions. Every read runs as a Scheduler job. A scan runs once per client build (its source
-- status says "ok" for that build); the "login" jobs run on every start. A missing API is a "missing" source, never an
-- error, and one failing job does not stop the others.
local _, ns = ...

local Snapshot = {}
ns.Snapshot = Snapshot
local Store = ns.Store
local Scheduler = ns.Scheduler

Snapshot.DELAY_S = 10
Snapshot.MAX_ID = 4000 -- the highest known UiMap, instance map and journal ids are below this
Snapshot.LEVEL_SCAN_MAX = 60
Snapshot.MAX_ENCOUNTERS_PER_INSTANCE = 60 -- a safety stop for the journal's index loop
local MAPS_PER_STEP, IDS_PER_STEP, PROFESSIONS_PER_STEP = 20, 50, 10
local FALLBACK_MAP_TYPES = { Cosmic = 0, World = 1, Continent = 2 }

local function mapTypes()
    return (Enum and Enum.UIMapType) or FALLBACK_MAP_TYPES
end

--- The loop of an id scan: a step function that reads the ids 1..MAX_ID, `perStep` ids per step, and returns
--- done, total. `read(id)` returns 1 when it stored something, else 0.
local function idScan(perStep, read)
    local nextId, total = 1, 0
    return function()
        local last = math.min(nextId + perStep - 1, Snapshot.MAX_ID)
        for id = nextId, last do
            total = total + read(id)
        end
        nextId = last + 1
        return nextId > Snapshot.MAX_ID, total
    end
end

--- A step function for an id scan that ends by setting the source to "ok" (something stored) or "empty", and
--- returns true when the scan is done.
function Snapshot.scanIds(name, perStep, read)
    local scan = idScan(perStep, read)
    return function()
        local done, total = scan()
        if done then
            Store.source(name, total > 0 and "ok" or "empty", total)
        end
        return done
    end
end

--- A step function that works through `list` (a function giving the items when the job starts), `perStep` items per
--- step, calling `read(item)`, which returns the number of facts stored. The source gets the total when done.
local function scanList(name, perStep, list, read, finalStatus)
    local items, cursor, total
    return function()
        if not items then
            items, cursor, total = list(), 1, 0
        end
        local last = math.min(cursor + perStep - 1, #items)
        for index = cursor, last do
            total = total + read(items[index])
        end
        cursor = last + 1
        if cursor <= #items then
            return false
        end
        local status = finalStatus and finalStatus(total) or (total > 0 and "ok" or "empty")
        Store.source(name, status, total)
        return true
    end
end

local function hasFunction(owner, name)
    return type(owner) == "table" and type(owner[name]) == "function"
end

local function plainName(value)
    return type(value) == "string" and value ~= "" and value or nil
end

-- maps ----------------------------------------------------------------------------------------------------------

local function readEntrances(id, record)
    local entrances = ns.call(C_EncounterJournal, "GetDungeonEntrancesForMap", id)
    for _, entrance in ipairs(type(entrances) == "table" and entrances or {}) do
        local journalId = type(entrance) == "table" and entrance.journalInstanceID
        if type(journalId) == "number" then
            Store.addToSet(record, "entrances", journalId)
            local journalRecord = Store.record("journalInstances", journalId)
            if journalRecord then
                Store.set(journalRecord, "name", entrance.name)
            end
        end
    end
end

local function readMap(id)
    local info = ns.call(C_Map, "GetMapInfo", id)
    if type(info) ~= "table" or not plainName(info.name) then
        return 0
    end
    local record = Store.record("maps", id)
    if not record then
        return 0
    end
    Store.set(record, "name", info.name)
    Store.set(record, "type", info.mapType)
    Store.set(record, "parent", info.parentMapID)
    local minLevel, maxLevel = ns.call(C_Map, "GetMapLevels", id)
    if type(minLevel) == "number" and minLevel > 0 then
        Store.set(record, "min", minLevel)
        Store.set(record, "max", maxLevel)
    end
    if ns.call(C_Map, "IsCityMap", id) == true then
        Store.set(record, "city", true)
    end
    local types = mapTypes()
    if info.mapType ~= types.Cosmic and info.mapType ~= types.World and info.mapType ~= types.Continent then
        readEntrances(id, record)
    end
    return 1
end

local function mapsStep()
    local scan = Snapshot.scanIds("maps", MAPS_PER_STEP, readMap)
    return function()
        local done = scan()
        local journal = done and Store.dataset().sources.journal
        if journal and journal.status == "ok" then
            Store.clearSource("journal") -- the journal is read from the stored entrances, so it reruns after the maps
        end
        return done
    end
end

-- journal -------------------------------------------------------------------------------------------------------

local function readJournalLink(id)
    local journalId = ns.call(C_EncounterJournal, "GetInstanceForGameMap", id)
    if type(journalId) ~= "number" then
        return 0
    end
    local instance, journalRecord = Store.record("instances", id), Store.record("journalInstances", journalId)
    if instance then
        Store.set(instance, "journal", journalId)
    end
    if journalRecord then
        Store.set(journalRecord, "instance", id)
    end
    return 1
end

--- The journal instance ids the stored data knows: the entrances of every map and the stored journal instances.
local function storedJournalIds()
    local dataset, found, ids = Store.dataset(), {}, {}
    for _, map in pairs(dataset.maps) do
        for journalId in pairs(type(map.entrances) == "table" and map.entrances or {}) do
            found[journalId] = true
        end
    end
    for journalId in pairs(dataset.journalInstances) do
        found[journalId] = true
    end
    for journalId in pairs(found) do
        ids[#ids + 1] = journalId
    end
    table.sort(ids)
    return ids
end

local function storeJournalEncounter(row, journalId)
    local record = Store.record("journalEncounters", row[3])
    if record then
        Store.set(record, "name", row[1])
        Store.set(record, "journalInstance", row[6])
        Store.set(record, "encounter", row[7])
        Store.set(record, "instance", row[8])
    end
    local encounter = Store.record("encounters", row[7])
    if encounter then
        Store.set(encounter, "journal", journalId)
        if encounter.instance == nil then
            Store.set(encounter, "instance", row[8])
        end
    end
end

local function readJournalInstance(journalId)
    local info = { ns.tryCall(EJ_GetInstanceInfo, journalId) }
    local stored = 0
    local record = plainName(info[1]) and Store.record("journalInstances", journalId)
    if record then
        Store.set(record, "name", info[1])
        Store.set(record, "areaMap", info[7])
        Store.set(record, "instance", info[10])
        if info[12] == true then
            Store.set(record, "raid", true)
        end
        stored = 1
    end
    for index = 1, Snapshot.MAX_ENCOUNTERS_PER_INSTANCE do
        -- Only the form with an instance argument is safe: without it the call follows (and needs) the player's own
        -- selection in the journal window. A row of another instance means the call ignored the argument.
        local row = { ns.tryCall(EJ_GetEncounterInfoByIndex, index, journalId) }
        if row[1] == nil or row[6] ~= journalId then
            break
        end
        storeJournalEncounter(row, journalId)
        stored = stored + 1
    end
    return stored
end

local function journalStep()
    local scan, items, cursor, total = idScan(IDS_PER_STEP, readJournalLink), nil, 1, 0
    return function()
        if scan then
            local done, linked = scan()
            if done then
                -- phase 2 starts from what is stored now, so a reload that skipped the maps still reads them all
                scan, items, total = nil, storedJournalIds(), linked
            end
            return false
        end
        if items[cursor] then
            total = total + readJournalInstance(items[cursor])
            cursor = cursor + 1
        end
        if items[cursor] then
            return false
        end
        Store.source("journal", total > 0 and "ok" or "empty", total)
        return true
    end
end

-- factions, dungeon finder --------------------------------------------------------------------------------------

local function readFaction(id)
    local data = ns.call(C_Reputation, "GetFactionDataByID", id)
    if type(data) ~= "table" or not plainName(data.name) then
        return 0
    end
    local record = Store.record("factions", id)
    if not record then
        return 0
    end
    Store.set(record, "name", data.name)
    Store.set(record, "header", data.isHeader == true or nil)
    Store.set(record, "child", data.isChild == true or nil)
    return 1
end

local function storeActivity(record, info)
    Store.set(record, "name", info.fullName)
    Store.set(record, "category", info.categoryID)
    Store.set(record, "map", info.mapID)
    Store.set(record, "difficulty", info.difficultyID)
    Store.set(record, "minLevel", info.minLevel)
    Store.set(record, "minSuggested", info.minLevelSuggestion)
    Store.set(record, "maxSuggested", info.maxLevelSuggestion)
    Store.set(record, "maxPlayers", info.maxNumPlayers)
end

local function readActivity(id)
    local info = ns.call(C_LFGList, "GetActivityInfoTable", id)
    if type(info) ~= "table" or not plainName(info.fullName) then
        return 0
    end
    local record = Store.record("lfgActivities", id)
    if not record then
        return 0
    end
    storeActivity(record, info)
    return 1
end

--- Marks every activity the dungeon finder offers right now and fills the ones the id scan did not find.
local function readAvailableActivities()
    local stored = 0
    local categories = ns.call(C_LFGList, "GetAvailableCategories")
    for _, category in ipairs(type(categories) == "table" and categories or {}) do
        local activities = ns.call(C_LFGList, "GetAvailableActivities", category)
        for _, activityId in ipairs(type(activities) == "table" and activities or {}) do
            local record = Store.record("lfgActivities", activityId)
            if record then
                Store.set(record, "available", true)
                local info = record.name == nil and ns.call(C_LFGList, "GetActivityInfoTable", activityId)
                if type(info) == "table" then
                    storeActivity(record, info)
                end
                stored = stored + 1
            end
        end
    end
    return stored
end

-- battlegrounds, professions, faction sides ---------------------------------------------------------------------

local function readBattleground(index, level)
    local info = ns.call(C_PvP, "GetBattlegroundInfo", index)
    local key = type(info) == "table" and (info.battlegroundID or info.mapID)
    local record = key and Store.record("battlegrounds", key)
    if not record then
        return 0
    end
    Store.set(record, "name", info.name)
    Store.set(record, "map", info.mapID)
    Store.set(record, "maxPlayers", info.maxPlayers)
    if info.canEnter == true then
        Store.lowest(record, "minEnterable", level)
    elseif info.canEnter == false then
        Store.highest(record, "maxNotEnterable", level)
    end
    return 1
end

local function readLevelUp(level)
    local list = ns.call(C_PvP, "GetLevelUpBattlegrounds", level)
    for _, entry in ipairs(type(list) == "table" and list or {}) do
        local record = type(entry) == "table" and Store.record("battlegrounds", entry.id)
        if record then
            Store.set(record, "name", entry.name)
            Store.lowest(record, "levelUp", level)
        end
    end
end

local function battlegroundsStep()
    local level, found, nextLevel = ns.character().level, nil, 1
    local hasLevelUp = hasFunction(C_PvP, "GetLevelUpBattlegrounds")
    return function()
        if not found then
            found = 0
            for index = 1, ns.tryCall(GetNumBattlegroundTypes) or 0 do
                found = found + readBattleground(index, level)
            end
        elseif hasLevelUp then
            readLevelUp(nextLevel)
            nextLevel = nextLevel + 1
        end
        if hasLevelUp and nextLevel <= Snapshot.LEVEL_SCAN_MAX then
            return false
        end
        Store.source("battlegrounds", found > 0 and "ok" or "empty", found)
        return true
    end
end

local function readProfession(id)
    local info = ns.call(C_TradeSkillUI, "GetProfessionInfoBySkillLineID", id)
    local record = type(info) == "table" and plainName(info.professionName) and Store.record("professions", id)
    if not record then
        return 0
    end
    Store.set(record, "name", info.professionName)
    Store.set(record, "primary", info.isPrimaryProfession == true or nil)
    Store.set(record, "parent", info.parentProfessionID)
    if type(info.skillLevel) == "number" and info.skillLevel > 0 then
        Store.addToSet(record, "maxSkills", info.maxSkillLevel)
    end
    return 1
end

local function professionsStep()
    return scanList("professions", PROFESSIONS_PER_STEP, function()
        local lines = ns.call(C_TradeSkillUI, "GetAllProfessionTradeSkillLines")
        return type(lines) == "table" and lines or {}
    end, readProfession)
end

local function factionSidesStep()
    local faction = ns.character().faction
    local collapsed = false
    return scanList("factionSides", IDS_PER_STEP, function()
        local list = {}
        for index = 1, ns.call(C_Reputation, "GetNumFactions") or 0 do
            list[index] = index
        end
        return list
    end, function(index)
        local data = ns.call(C_Reputation, "GetFactionDataByIndex", index)
        if type(data) ~= "table" then
            return 0
        end
        collapsed = collapsed or (data.isHeader == true and data.isCollapsed == true)
        local record = Store.record("factions", data.factionID)
        if not record then
            return 0
        end
        Store.set(record, "name", data.name)
        Store.addToSet(record, "sides", faction)
        return 1
    end, function(total)
        -- children of a collapsed header are not listed by index, and the recorder never expands a header
        return collapsed and "partial" or (total > 0 and "ok" or "empty")
    end)
end

-- jobs ----------------------------------------------------------------------------------------------------------

--- name -> { scan = true when it runs once per build, available() = the APIs it needs exist, step = factory }
local JOBS = {
    maps = { scan = true, step = mapsStep, available = function() return hasFunction(C_Map, "GetMapInfo") end },
    journal = {
        scan = true, step = journalStep,
        available = function()
            return hasFunction(C_EncounterJournal, "GetInstanceForGameMap") or type(EJ_GetInstanceInfo) == "function"
        end,
    },
    factions = {
        scan = true, step = function() return Snapshot.scanIds("factions", IDS_PER_STEP, readFaction) end,
        available = function() return hasFunction(C_Reputation, "GetFactionDataByID") end,
    },
    lfg = {
        scan = true, step = function() return Snapshot.scanIds("lfg", IDS_PER_STEP, readActivity) end,
        available = function() return hasFunction(C_LFGList, "GetActivityInfoTable") end,
    },
    battlegrounds = {
        step = battlegroundsStep,
        available = function()
            return type(GetNumBattlegroundTypes) == "function" and hasFunction(C_PvP, "GetBattlegroundInfo")
        end,
    },
    professions = {
        step = professionsStep,
        available = function() return hasFunction(C_TradeSkillUI, "GetAllProfessionTradeSkillLines") end,
    },
    factionSides = {
        step = factionSidesStep,
        available = function()
            return hasFunction(C_Reputation, "GetNumFactions") and hasFunction(C_Reputation, "GetFactionDataByIndex")
        end,
    },
}
local ORDER = { "maps", "journal", "factions", "lfg", "battlegrounds", "professions", "factionSides" }

--- Queues one snapshot job. A job whose API is missing is recorded as "missing" and not queued; a job that is
--- already queued is left alone. Returns true when the job was queued.
function Snapshot.add(name)
    local job = JOBS[name]
    if not (job and Store.dataset()) then
        return false
    end
    if not job.available() then
        Store.source(name, "missing")
        return false
    end
    return Scheduler.add(name, job.step(), function(err)
        Store.source(name, "error", nil, err)
    end)
end

--- Queues the scans that have not finished on this build and the jobs that run on every start, in a fixed order.
function Snapshot.start()
    for _, name in ipairs(ORDER) do
        if not JOBS[name].scan or Store.needsRun(name) then
            Snapshot.add(name)
        end
    end
end

--- Marks the activities the dungeon finder offers now. Runs as a job like every other read.
function Snapshot.onLfgAvailable()
    if not Store.dataset() then
        return
    end
    Scheduler.add("lfg.available", function()
        Store.noteObservation("lfg.available", readAvailableActivities())
        return true
    end, function(err)
        Store.noteObservation("lfg.available", nil, err)
    end)
end

ns.observe("lfg.available", "LFG_LIST_AVAILABILITY_UPDATE", Snapshot.onLfgAvailable)
