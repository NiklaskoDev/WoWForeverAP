-- Quest evidence: who offers a quest, at what level, which quests the world map lists for a zone, where a quest is
-- turned in and which quests were done just before it was first offered (prerequisite candidates). All of it comes
-- from what the player sees; the one request the recorder makes is the quest list of the current zone map, the call
-- the game's own map makes when it opens.
local _, ns = ...

local Quests = {}
ns.Quests = Quests
local Store = ns.Store

Quests.REQUEST_INTERVAL_S = 30
local NOT_QUEST_MAP_TYPES = { [0] = true, [1] = true, [2] = true } -- Cosmic, World, Continent (MapUtil rule)

local offeredThisSession = {} -- ["questID:level"] = true, for the world map list
local linesSeen = {} -- [questLineID] = true
local pendingTurnIn -- { questID, npc } remembered at QUEST_COMPLETE
local lastRequestAt, retryPending

--- A quest id is a plain number above 0: the game answers 0 when no quest is open.
local function plainQuestId(value)
    return type(value) == "number" and not ns.isSecret(value) and value > 0 and value or nil
end

local function plainNumber(value)
    return type(value) == "number" and not ns.isSecret(value) and value or nil
end

local function isPlayerUnit(unit)
    local guid = ns.tryCall(UnitGUID, unit)
    return type(guid) == "string" and not ns.isSecret(guid) and guid:find("^Player%-") ~= nil
end

local function giverNpcAt(...)
    for _, unit in ipairs({ ... }) do
        local kind, id = ns.unitNpc(unit)
        if kind then
            return kind, id
        end
    end
    return nil
end

--- Prerequisite candidates: the first offer starts from the recent turn-ins that still count as done; later offers
--- drop every candidate the game reports as not done (the quest was offered to someone who had not done it).
local function updatePrereq(record, questId, isFirstOffer)
    local prereq = Store.ensure(record, "prereq")
    if isFirstOffer then
        for _, candidate in ipairs(Store.recent()) do
            if candidate ~= questId and ns.call(C_QuestLog, "IsQuestFlaggedCompleted", candidate) == true then
                Store.addToSet(record, "prereq", candidate)
            end
        end
        return
    end
    for candidate in pairs(prereq) do
        if ns.call(C_QuestLog, "IsQuestFlaggedCompleted", candidate) == false then
            prereq[candidate] = nil
        end
    end
end

local function storeGiver(record, giverKind, giverId)
    if giverKind == "npc" then
        Store.set(record, "giverNpc", giverId)
    elseif giverKind == "object" then
        Store.set(record, "giverObject", giverId)
    elseif giverKind == "item" then
        Store.set(record, "giverItem", giverId)
        return
    else
        return
    end
    Store.set(record, "giverMap", ns.currentMap())
end

--- Records one sighting of a quest offer. `info` = { title, level, frequency, repeatable, startMap, line, group, tag };
--- `giverKind` is "npc", "object" or "item" (nil when the offer has no giver). Returns 1 when it stored the quest.
function Quests.offer(questId, info, giverKind, giverId)
    local record = plainQuestId(questId) and Store.record("quests", questId)
    if not record then
        return 0
    end
    local isFirstOffer = record.offers == nil
    local character = ns.character()
    Store.set(record, "title", info.title)
    Store.set(record, "level", info.level)
    Store.set(record, "frequency", info.frequency)
    Store.set(record, "repeatable", info.repeatable == true or nil)
    Store.set(record, "startMap", info.startMap)
    Store.set(record, "line", info.line)
    Store.set(record, "group", info.group)
    Store.set(record, "tag", info.tag)
    Store.lowest(record, "minOffered", character.level)
    Store.addToSet(record, "factions", character.faction)
    Store.addToSet(record, "classes", character.class)
    Store.addToSet(record, "races", character.race)
    Store.add(record, "offers")
    storeGiver(record, giverKind, giverId)
    updatePrereq(record, questId, isFirstOffer)
    return 1
end

-- gossip, greeting, detail, accept -------------------------------------------------------------------------------

local function onGossip()
    local entries = ns.call(C_GossipInfo, "GetAvailableQuests")
    local kind, id = giverNpcAt("npc")
    local stored = 0
    for _, entry in ipairs(type(entries) == "table" and entries or {}) do
        if type(entry) == "table" and plainQuestId(entry.questID) then
            stored = stored + Quests.offer(entry.questID, {
                title = entry.title, level = entry.questLevel, frequency = entry.frequency,
                repeatable = entry.repeatable,
            }, kind, id)
        end
    end
    return stored
end

local function onGreeting()
    local kind, id = giverNpcAt("npc")
    local stored = 0
    for index = 1, ns.tryCall(GetNumAvailableQuests) or 0 do
        local _, frequency, isRepeatable, _, questId = ns.tryCall(GetAvailableQuestInfo, index)
        if plainQuestId(questId) then
            stored = stored + Quests.offer(questId, {
                title = ns.tryCall(GetAvailableTitle, index), frequency = frequency, repeatable = isRepeatable,
            }, kind, id)
        end
    end
    return stored
end

local function onDetail(questStartItemId)
    local questId = plainQuestId(ns.tryCall(GetQuestID))
    if not questId then
        return nil
    end
    local kind, id
    if plainNumber(questStartItemId) and questStartItemId > 0 then
        kind, id = "item", questStartItemId
    elseif not isPlayerUnit("questnpc") then -- a quest another player shares has no giver at all
        kind, id = giverNpcAt("questnpc", "npc")
    end
    return Quests.offer(questId, { title = ns.tryCall(GetTitleText) }, kind, id)
end

local function onAccepted(questId)
    if not plainQuestId(questId) then
        return nil
    end
    local logIndex = ns.call(C_QuestLog, "GetLogIndexForQuestID", questId)
    local log = logIndex and ns.call(C_QuestLog, "GetInfo", logIndex)
    log = type(log) == "table" and log or {}
    local tag = ns.call(C_QuestLog, "GetQuestTagInfo", questId)
    return Quests.offer(questId, {
        title = log.title, level = log.level, frequency = log.frequency,
        group = plainNumber(log.suggestedGroup) and log.suggestedGroup > 0 and log.suggestedGroup or nil,
        tag = type(tag) == "table" and tag.tagID or nil,
        repeatable = ns.call(C_QuestLog, "IsRepeatableQuest", questId),
    })
end

-- turn-ins and progress -----------------------------------------------------------------------------------------

local function onComplete()
    local questId = plainQuestId(ns.tryCall(GetQuestID))
    local kind, id = giverNpcAt("questnpc", "npc")
    pendingTurnIn = questId and { questId = questId, npc = kind == "npc" and id or nil } or nil
end

local function onTurnedIn(questId)
    local record = plainQuestId(questId) and Store.record("quests", questId)
    if not record then
        return nil
    end
    local character = ns.character()
    Store.set(record, "turnInMap", ns.currentMap())
    if pendingTurnIn and pendingTurnIn.questId == questId then
        Store.set(record, "turnInNpc", pendingTurnIn.npc)
    end
    pendingTurnIn = nil
    Store.lowest(record, "minTurnedIn", character.level)
    Store.addToSet(record, "factions", character.faction)
    Store.addToSet(record, "classes", character.class)
    Store.addToSet(record, "races", character.race)
    Store.add(record, "turnIns")
    if record.title == nil then
        Store.set(record, "title", ns.call(C_QuestLog, "GetTitleForQuestID", questId))
    end
    Store.pushRecent(questId)
    return 1
end

local function onProgress(questId)
    local record = plainQuestId(questId) and ns.currentMap() and Store.record("quests", questId)
    if not record then
        return nil
    end
    Store.addToSet(record, "progressMaps", ns.currentMap())
    return 1
end

-- the quest lists of the world map ------------------------------------------------------------------------------

local function storeQuestLine(line)
    local lineId = line.questLineID
    if not (plainNumber(lineId) and lineId > 0) or linesSeen[lineId] then
        return
    end
    linesSeen[lineId] = true
    local record = Store.record("questLines", lineId)
    if record then
        Store.set(record, "name", line.questLineName)
        Store.setList(record, "quests", ns.call(C_QuestLine, "GetQuestLineQuests", lineId))
    end
end

local function readMapLines(uiMapId, level)
    local lines = ns.call(C_QuestLine, "GetAvailableQuestLines", uiMapId)
    local stored = 0
    for _, line in ipairs(type(lines) == "table" and lines or {}) do
        local questId = type(line) == "table" and plainQuestId(line.questID)
        local key = questId and (questId .. ":" .. tostring(level))
        if questId and line.inProgress ~= true and not offeredThisSession[key] then
            offeredThisSession[key] = true
            local lineId = plainNumber(line.questLineID)
            stored = stored + Quests.offer(questId, {
                title = line.questName, frequency = line.isDaily == true and 1 or nil, startMap = line.startMapID,
                line = lineId and lineId > 0 and lineId or nil,
            })
            storeQuestLine(line)
        end
    end
    return stored
end

--- Asks the game for the quest list of the current zone, like its own world map does when it opens: never for
--- a cosmic, world or continent map, and at most once per REQUEST_INTERVAL_S (one retry is scheduled meanwhile).
function Quests.request()
    local uiMapId = ns.currentMap()
    local info = uiMapId and ns.call(C_Map, "GetMapInfo", uiMapId)
    local now = plainNumber(ns.tryCall(GetTime))
    -- an unknown map type gets no request either: only a map with a plain type that may list quests is asked for
    local mapType = type(info) == "table" and plainNumber(info.mapType)
    if not (uiMapId and now and mapType) or NOT_QUEST_MAP_TYPES[mapType] then
        return
    end
    local wait = lastRequestAt and (lastRequestAt + Quests.REQUEST_INTERVAL_S - now) or 0
    if wait > 0 then
        if not retryPending and type(C_Timer) == "table" and type(C_Timer.After) == "function" then
            retryPending = true
            C_Timer.After(wait, function()
                retryPending = false
                pcall(Quests.request) -- a timer runs outside the observer's guard
            end)
        end
        return
    end
    lastRequestAt = now
    ns.call(C_QuestLine, "RequestQuestLinesForMap", uiMapId)
end

local function onQuestLineUpdate(requestRequired)
    if requestRequired == true then
        Quests.request()
        return nil
    end
    local level = ns.character().level
    local stored = 0
    local uiMapId = ns.currentMap()
    if uiMapId then
        stored = readMapLines(uiMapId, level)
    end
    -- reads only: the map window the player opened is never changed
    local mapFrame = WorldMapFrame
    if type(mapFrame) == "table" and ns.tryCall(mapFrame.IsShown, mapFrame) == true then
        local shownMap = ns.tryCall(mapFrame.GetMapID, mapFrame)
        if plainNumber(shownMap) and shownMap ~= uiMapId then
            stored = stored + readMapLines(shownMap, level)
        end
    end
    return stored
end

ns.observe("quests.offer", "GOSSIP_SHOW", onGossip)
ns.observe("quests.offer", "QUEST_GREETING", onGreeting)
ns.observe("quests.offer", "QUEST_DETAIL", onDetail)
ns.observe("quests.offer", "QUEST_ACCEPTED", onAccepted)
ns.observe("quests.turnin", "QUEST_COMPLETE", onComplete)
ns.observe("quests.turnin", "QUEST_TURNED_IN", onTurnedIn)
ns.observe("quests.progress", "QUEST_WATCH_UPDATE", onProgress)
ns.observe("quests.map", "QUESTLINE_UPDATE", onQuestLineUpdate)
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_LEVEL_UP" }) do
    ns.observe("quests.map", event, function() Quests.request() end)
end
