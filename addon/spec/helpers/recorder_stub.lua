-- Fake of the game API the WoWForeverAP Recorder reads (plan 027), on top of helpers/wow_stub.lua. Every function
-- answers "nothing" until a spec fills the matching `game` table, and every call is logged in game.calls so a spec
-- can prove what the recorder did and did not call. The setters the recorder must never use are faked too: calling
-- one only logs it.
local RecorderStub = {}

local GLOBALS = {
    "C_EncounterJournal", "C_GossipInfo", "C_Item", "C_LFGList", "C_MerchantFrame", "C_QuestLine", "C_Trainer",
    "C_TooltipInfo", "C_Timer", "C_EventUtils", "C_Map", "C_MapExplorationInfo", "C_PvP", "C_Reputation",
    "C_QuestLog", "C_TradeSkillUI", "EJ_GetEncounterInfoByIndex", "EJ_GetInstanceInfo", "EJ_SelectTier",
    "EJ_SelectInstance", "EJ_GetInstanceByIndex", "GetAvailableQuestInfo", "GetAvailableTitle", "GetLootSlotLink",
    "GetMerchantItemID", "GetMerchantNumItems", "GetNumAvailableQuests", "GetNumBattlegroundTypes",
    "GetNumLootItems", "GetNumTrainerServices", "GetQuestID", "GetTitleText", "GetTrainerServiceInfo",
    "GetTrainerServiceSkillReq", "InCombatLockdown", "IsInInstance", "issecretvalue", "UnitCanAttack",
    "UnitClassification", "UnitCreatureType", "UnitIsPlayer", "UnitPlayerControlled", "UnitRace", "UnitName",
    "UnitGUID", "UnitLevel", "GetInstanceInfo", "GetTime", "debugprofilestop", "SetTrainerServiceTypeFilter",
    "SetMerchantFilter", "SendChatMessage", "SetCVar", "GetRealmName", "GetGuildInfo", "GetUnitName",
    "WoWForeverAP_RecorderDB", "WorldMapFrame", "GetBuildInfo",
}

--- Installs the fakes into the globals of `game` (made by Stub.install) and adds the data tables to steer them.
function RecorderStub.install(game)
    for _, name in ipairs(GLOBALS) do
        _G[name] = nil
    end
    game.calls = {}
    game.SECRET = setmetatable({}, { __tostring = function() return "<secret>" end })
    game.build = { version = "1.60.1", number = "71619", date = "Dec 1 2026", toc = 16001 }
    game.raceFile = "Human"
    game.inCombat = false
    game.clockMs = 0 -- debugprofilestop() value
    game.clockStepMs = 0 -- added to it on every call
    game.time = 100 -- GetTime()
    game.timers = {} -- C_Timer.After calls: { delay, callback }
    game.invalidEvents = {}
    game.map, game.position, game.explored = nil, { x = 0.5, y = 0.5 }, {}
    game.maps, game.mapLevels, game.cityMaps, game.areaNames = {}, {}, {}, {}
    game.entrances, game.journalForMap, game.journalInstances, game.journalEncounters = {}, {}, {}, {}
    game.lfgInfo, game.lfgCategories, game.lfgActivities = {}, {}, {}
    game.battlegrounds, game.levelUp, game.pvp = {}, {}, { type = "friendly", sub = false }
    game.factionsById, game.factionList = {}, {}
    game.skillLines, game.professionInfo, game.recipeProfession, game.baseProfession = {}, {}, {}, nil
    game.recipeInfo, game.filteredRecipes, game.recipeSource = {}, {}, {}
    game.questLines, game.lineQuests, game.completedQuests = {}, {}, {}
    game.gossipQuests, game.greetingQuests, game.questId, game.questTitle = {}, {}, nil, nil
    game.logInfo, game.tagInfo, game.repeatable, game.questTitles, game.completed = {}, {}, {}, {}, {}
    game.units, game.worldMapId, game.worldMapShown = {}, nil, false
    game.instance = { "none", "none", 0, "", 0, 0, false, 0, 0, 0 } -- GetInstanceInfo() returns
    game.inInstance = false
    game.trainerType, game.trainerServices = nil, {}
    game.merchantItems, game.itemClass, game.itemSpell, game.lootLinks = {}, {}, {}, {}

    local function define(path, implementation)
        local owner, name = _G, path
        local dot = path:find(".", 1, true)
        if dot then
            local tableName = path:sub(1, dot - 1)
            name = path:sub(dot + 1)
            _G[tableName] = _G[tableName] or {}
            owner = _G[tableName]
        end
        owner[name] = function(...)
            game.calls[#game.calls + 1] = { name = path, n = select("#", ...), ... }
            return implementation(...)
        end
    end
    local function answer(value)
        return function() return value end
    end
    local function lookup(tableName)
        return function(key) return game[tableName][key] end
    end
    local function spread(tableName, last)
        return function(key)
            local row = game[tableName][key]
            if row then
                return unpack(row, 1, last)
            end
        end
    end

    game.calledNames = function(name)
        local found = {}
        for _, call in ipairs(game.calls) do
            if call.name == name then
                found[#found + 1] = call
            end
        end
        return found
    end

    _G.issecretvalue = function(value) return value == game.SECRET end
    _G.InCombatLockdown = function() return game.inCombat end
    _G.GetTime = function() return game.time end
    _G.debugprofilestop = function()
        game.clockMs = game.clockMs + game.clockStepMs
        return game.clockMs
    end
    _G.GetBuildInfo = function()
        return game.build.version, game.build.number, game.build.date, game.build.toc
    end
    _G.C_Timer = { After = function(delay, callback) game.timers[#game.timers + 1] = { delay, callback } end }
    _G.C_EventUtils = { IsEventValid = function(event) return not game.invalidEvents[event] end }
    _G.Enum.UIMapType = _G.Enum.UIMapType or { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4 }
    _G.Enum.TrainerType = { Tradeskills = 2 }
    _G.Enum.ItemClass = { Recipe = 9 }
    _G.Enum.TooltipDataType = { Item = 0, Spell = 1 }
    _G.WorldMapFrame = {
        GetMapID = function() return game.worldMapId end,
        IsShown = function() return game.worldMapShown end,
    }

    -- the player and the units around: only what the recorder may read
    define("UnitGUID", function(unit)
        if unit == "player" then
            return game.guid
        end
        return game.units[unit] and game.units[unit].guid
    end)
    define("UnitName", function() return game.name end)
    define("GetUnitName", function() return game.name end)
    define("GetRealmName", answer("Silvermoon"))
    define("GetGuildInfo", answer("Knights"))
    define("UnitLevel", function(unit)
        if unit == "player" then
            return game.level
        end
        return game.units[unit] and game.units[unit].level
    end)
    define("UnitRace", function() return "Human", game.raceFile end)
    local function unitField(field)
        return function(unit) return game.units[unit] and game.units[unit][field] end
    end
    define("UnitIsPlayer", unitField("isPlayer"))
    define("UnitPlayerControlled", unitField("controlled"))
    define("UnitCanAttack", function(_, unit) return game.units[unit] and game.units[unit].canAttack end)
    define("UnitClassification", unitField("classification"))
    define("UnitCreatureType", function(unit)
        local fake = game.units[unit]
        return fake and fake.typeName, fake and fake.typeId
    end)
    define("IsInInstance", function() return game.inInstance, game.instance[2] end)
    define("GetInstanceInfo", function() return unpack(game.instance, 1, 10) end)

    -- maps, journal, dungeon finder, battlegrounds
    define("C_Map.GetBestMapForUnit", function() return game.map end)
    define("C_Map.GetPlayerMapPosition", function() return game.position end)
    define("C_Map.GetAreaInfo", lookup("areaNames"))
    define("C_Map.GetMapInfo", lookup("maps"))
    define("C_Map.GetMapLevels", spread("mapLevels", 2))
    define("C_Map.IsCityMap", function(id) return game.cityMaps[id] == true end)
    define("C_MapExplorationInfo.GetExploredAreaIDsAtPosition", function() return game.explored end)
    define("C_EncounterJournal.GetDungeonEntrancesForMap", lookup("entrances"))
    define("C_EncounterJournal.GetInstanceForGameMap", lookup("journalForMap"))
    define("EJ_GetInstanceInfo", spread("journalInstances", 12))
    define("EJ_GetEncounterInfoByIndex", function(index, journalInstanceId)
        local rows = game.journalEncounters[journalInstanceId or "selected"]
        local row = rows and rows[index]
        if row then
            return unpack(row, 1, 8)
        end
    end)
    define("C_LFGList.GetActivityInfoTable", lookup("lfgInfo"))
    define("C_LFGList.GetAvailableCategories", function() return game.lfgCategories end)
    define("C_LFGList.GetAvailableActivities", lookup("lfgActivities"))
    define("GetNumBattlegroundTypes", function() return #game.battlegrounds end)
    define("C_PvP.GetBattlegroundInfo", lookup("battlegrounds"))
    define("C_PvP.GetLevelUpBattlegrounds", lookup("levelUp"))
    define("C_PvP.GetZonePVPInfo", function() return game.pvp.type, game.pvp.sub, game.pvp.faction end)

    -- reputation and professions
    define("C_Reputation.GetFactionDataByID", lookup("factionsById"))
    define("C_Reputation.GetFactionDataByIndex", lookup("factionList"))
    define("C_Reputation.GetNumFactions", function() return #game.factionList end)
    define("C_TradeSkillUI.GetAllProfessionTradeSkillLines", function() return game.skillLines end)
    define("C_TradeSkillUI.GetProfessionInfoBySkillLineID", lookup("professionInfo"))
    define("C_TradeSkillUI.GetProfessionInfoByRecipeID", lookup("recipeProfession"))
    define("C_TradeSkillUI.GetBaseProfessionInfo", function() return game.baseProfession end)
    define("C_TradeSkillUI.GetRecipeInfo", lookup("recipeInfo"))
    define("C_TradeSkillUI.GetFilteredRecipeIDs", function() return game.filteredRecipes end)
    define("C_TradeSkillUI.GetRecipeSourceText", lookup("recipeSource"))

    -- quests
    define("C_QuestLine.RequestQuestLinesForMap", function() end)
    define("C_QuestLine.GetAvailableQuestLines", lookup("questLines"))
    define("C_QuestLine.GetQuestLineQuests", lookup("lineQuests"))
    define("C_GossipInfo.GetAvailableQuests", function() return game.gossipQuests end)
    define("GetNumAvailableQuests", function() return #game.greetingQuests end)
    define("GetAvailableQuestInfo", function(index)
        local quest = game.greetingQuests[index]
        if quest then
            return false, quest.frequency, quest.repeatable, false, quest.questID
        end
    end)
    define("GetAvailableTitle", function(index)
        return game.greetingQuests[index] and game.greetingQuests[index].title
    end)
    define("GetQuestID", function() return game.questId end)
    define("GetTitleText", function() return game.questTitle end)
    define("C_QuestLog.GetLogIndexForQuestID", function(id) return game.logInfo[id] and id end)
    define("C_QuestLog.GetInfo", function(index) return game.logInfo[index] end)
    define("C_QuestLog.GetQuestTagInfo", lookup("tagInfo"))
    define("C_QuestLog.IsRepeatableQuest", function(id) return game.repeatable[id] == true end)
    define("C_QuestLog.GetTitleForQuestID", lookup("questTitles"))
    define("C_QuestLog.IsQuestFlaggedCompleted", function(id) return game.completed[id] end)
    define("C_QuestLog.GetAllCompletedQuestIDs", function() return game.completedQuests end)

    -- trainers, merchants, loot
    define("C_Trainer.GetTrainerType", function() return game.trainerType end)
    define("GetNumTrainerServices", function() return #game.trainerServices end)
    define("GetTrainerServiceInfo", function(index)
        local service = game.trainerServices[index]
        if service then
            return service.name, service.type, service.texture, service.reqLevel, service.subText
        end
    end)
    define("GetTrainerServiceSkillReq", function(index)
        local service = game.trainerServices[index]
        if service then
            return service.skill, service.reqSkill, service.hasReq
        end
    end)
    define("C_TooltipInfo.GetTrainerService", function(index)
        local service = game.trainerServices[index]
        return service and service.tooltip
    end)
    define("GetMerchantNumItems", function() return #game.merchantItems end)
    define("GetMerchantItemID", function(index)
        return game.merchantItems[index] and game.merchantItems[index].itemId
    end)
    define("C_MerchantFrame.GetItemInfo", function(index) return game.merchantItems[index] end)
    define("C_Item.GetItemInfoInstant", function(itemId)
        if game.itemClass[itemId] then
            return itemId, "", "", "", 0, game.itemClass[itemId], 0
        end
    end)
    define("C_Item.GetItemSpell", function(itemId)
        if game.itemSpell[itemId] then
            return "Learn", game.itemSpell[itemId]
        end
    end)
    define("GetNumLootItems", function() return #game.lootLinks end)
    define("GetLootSlotLink", function(index) return game.lootLinks[index] end)

    -- setters and senders the recorder must never call: they only log
    for _, path in ipairs({
        "EJ_SelectTier", "EJ_SelectInstance", "EJ_GetInstanceByIndex", "SetTrainerServiceTypeFilter",
        "C_Reputation.ExpandFactionHeader", "C_Reputation.CollapseFactionHeader",
        "C_LFGList.RequestAvailableActivities", "SetMerchantFilter", "SendChatMessage", "SetCVar",
        "C_TradeSkillUI.SetRecipeCategoryFilter", "C_TradeSkillUI.SetSearchText",
    }) do
        define(path, function() end)
    end

    --- Fires `event` at every frame that registered it, the way the game does.
    game.fire = function(event, ...)
        for _, frame in ipairs(game.frames) do
            if frame.events[event] and frame.scripts.OnEvent then
                frame.scripts.OnEvent(frame, event, ...)
            end
        end
    end
    --- Runs the pending timers (the ones added while running too) in the order they were added.
    game.runTimers = function()
        while #game.timers > 0 do
            local timer = table.remove(game.timers, 1)
            timer[2]()
        end
    end
    --- Runs the recorder's scheduler until it has nothing left to do.
    game.flush = function()
        local scheduler = game.ns.Scheduler
        for _ = 1, 100000 do
            if #scheduler.pending() == 0 then
                return
            end
            scheduler.run()
        end
        error("the scheduler did not finish")
    end
    return game
end

return RecorderStub
