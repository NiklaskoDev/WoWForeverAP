local Env = require("helpers.addon_env")
local Scenario = require("helpers.recorder_scenario")

local function readFile(path)
    local handle = assert(io.open(path, "rb"))
    local text = handle:read("*a")
    handle:close()
    return text
end

--- Every key and value of a table tree as one string, to search a whole dataset for a forbidden text.
local function flatten(value, parts, seen)
    parts = parts or {}
    seen = seen or {}
    if type(value) == "table" then
        if not seen[value] then
            seen[value] = true
            for key, item in pairs(value) do
                flatten(key, parts, seen)
                flatten(item, parts, seen)
            end
        end
    else
        parts[#parts + 1] = tostring(value)
    end
    return parts
end

local function serialized(db)
    return table.concat(flatten(db), "\n")
end

local function recorderFiles()
    local files = {}
    for _, file in ipairs(Env.tocFiles(Env.RECORDER_DIR .. "WoWForeverAP_Recorder.toc")) do
        files[#files + 1] = file
    end
    return files
end

describe("Recorder privacy", function()
    local ns, game

    before_each(function()
        ns, game = Env.startRecorder()
        Scenario.setup(game)
        game.name, game.guid = "Arthas", "Player-1-AAAA"
        -- a quest another player shares, a creature that offers one, and a player the character targets
        game.units.questnpc = { guid = "Player-1-BBBB", name = "Jaina" }
        game.questId, game.questTitle = 800, "Shared Quest"
    end)

    it("leaves every name, the realm, the guild and every player GUID out of the saved data", function()
        game.fire("QUEST_DETAIL", 0)
        game.units.target = { guid = "Player-1-CCCC", name = "Jaina", level = 60, isPlayer = true, controlled = true,
            canAttack = true, classification = "normal", typeId = 7 }
        Scenario.play(game)
        game.fire("PLAYER_TARGET_CHANGED")
        local text = serialized(ns.Store.db)
        for _, forbidden in ipairs({ "Arthas", "Silvermoon", "Knights", "Jaina", "Player-", "AAAA", "BBBB", "CCCC" }) do
            assert.is_nil(text:find(forbidden, 1, true), forbidden)
        end
    end)

    it("takes the giver from a creature, never from a player", function()
        game.units.npc = { guid = "Creature-0-1-0-11-197-0" }
        game.fire("GOSSIP_SHOW")
        assert.equals(197, ns.Store.dataset().quests[783].giverNpc)
        game.fire("QUEST_DETAIL", 0) -- quest 800 comes from the player Jaina
        local shared = ns.Store.dataset().quests[800]
        assert.is_nil(shared.giverNpc)
        assert.is_nil(shared.giverObject)
        assert.is_nil(shared.giverMap)
    end)

    it("does not count a player target, and stores no creature id under mob levels", function()
        game.units.target = { guid = "Player-1-CCCC", level = 60, isPlayer = true, controlled = true,
            canAttack = true, classification = "normal", typeId = 7 }
        game.fire("PLAYER_TARGET_CHANGED")
        assert.is_nil(ns.Store.dataset().maps[1429])
        game.units.target = { guid = "Creature-0-1-0-11-299-0", level = 7, isPlayer = false, controlled = false,
            canAttack = true, classification = "normal", typeId = 1 }
        game.fire("PLAYER_TARGET_CHANGED")
        assert.same({ [7] = 1 }, ns.Store.dataset().maps[1429].mobLevels)
    end)

    it("never asks for a name, the realm, the guild or the player's GUID", function()
        Scenario.play(game)
        for _, name in ipairs({ "UnitName", "GetUnitName", "GetRealmName", "GetGuildInfo" }) do
            assert.equals(0, #game.calledNames(name), name)
        end
        for _, call in ipairs(game.calledNames("UnitGUID")) do
            assert.is_not.equals("player", call[1])
        end
    end)

    it("stores the character only as level minimums and faction, race and class sets", function()
        game.fire("GOSSIP_SHOW")
        local quest = ns.Store.dataset().quests[783]
        assert.equals(5, quest.minOffered)
        assert.same({ Alliance = true }, quest.factions)
        assert.same({ PALADIN = true }, quest.classes)
        assert.same({ Human = true }, quest.races)
    end)
end)

describe("Recorder secret values", function()
    local ns, game

    before_each(function()
        ns, game = Env.startRecorder()
        Scenario.setup(game)
    end)

    it("never stores a secret GUID, but keeps the rest of the quest", function()
        game.units.npc = { guid = game.SECRET }
        game.fire("GOSSIP_SHOW")
        local quest = ns.Store.dataset().quests[783]
        assert.is_nil(quest.giverNpc)
        assert.equals("A Threat Within", quest.title)
        assert.equals(4, quest.level)
    end)

    it("never stores a secret race or class, but keeps the faction", function()
        _G.UnitRace = function() return "Human", game.SECRET end
        _G.UnitClass = function() return "Paladin", game.SECRET, 2 end
        game.fire("GOSSIP_SHOW")
        local quest = ns.Store.dataset().quests[783]
        assert.is_nil(quest.races)
        assert.is_nil(quest.classes)
        assert.same({ Alliance = true }, quest.factions)
    end)

    it("does not count a creature of a secret type, and counts the same creature with a plain one", function()
        game.units.target.typeId = game.SECRET
        game.fire("PLAYER_TARGET_CHANGED")
        assert.is_nil(ns.Store.dataset().maps[1429])
        game.units.target.typeId = 1
        game.fire("PLAYER_TARGET_CHANGED")
        assert.same({ [7] = 1 }, ns.Store.dataset().maps[1429].mobLevels)
    end)

    it("does not store a secret creature id of an encounter, but keeps the plain one", function()
        game.fire("ENCOUNTER_END", 2910, "Aku'mai", 1, 5, 1, { { creatureID = game.SECRET }, { creatureID = 4829 } })
        assert.same({ [4829] = true }, ns.Store.dataset().encounters[2910].creatures)
    end)

    it("does not store a secret name, level or map", function()
        game.fire("ENCOUNTER_START", 2910, game.SECRET, 1, 5)
        assert.is_nil(ns.Store.dataset().encounters[2910].name)
        game.map = game.SECRET
        assert.is_nil(ns.currentMap())
        game.units.target.level = game.SECRET
        game.fire("PLAYER_TARGET_CHANGED")
        assert.same({}, ns.Store.dataset().maps)
    end)

    it("ignores a secret in every store write", function()
        local store = ns.Store
        local quest = store.record("quests", 1)
        store.set(quest, "title", game.SECRET)
        store.addToSet(quest, "factions", game.SECRET)
        store.addToSet(quest, "factions", "Alliance", game.SECRET)
        store.lowest(quest, "minOffered", game.SECRET)
        store.add(quest, "offers", game.SECRET)
        store.pushRecent(game.SECRET)
        assert.same({ build = 71619 }, quest)
        assert.same({}, store.recent())
    end)
end)

describe("Recorder rules", function()
    local ns, game, printed, realPrint

    before_each(function()
        printed = {}
        realPrint = print
        _G.print = function(...) printed[#printed + 1] = { ... } end
        ns, game = Env.startRecorder()
        Scenario.setup(game)
    end)

    after_each(function()
        _G.print = realPrint
    end)

    it("an error in the delayed snapshot start never reaches the game", function()
        ns.Store.needsRun = function() error("boom") end
        game.fire("PLAYER_LOGIN")
        assert.equals(1, #game.timers)
        assert.has_no.errors(function() game.runTimers() end)
        assert.same({}, game.errors)
    end)

    it("an error in the quest list retry timer never reaches the game", function()
        game.map = 1429
        game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
        game.fire("ZONE_CHANGED_NEW_AREA")
        game.time = game.time + 10
        game.fire("ZONE_CHANGED_NEW_AREA")
        assert.equals(1, #game.timers)
        ns.currentMap = function() error("boom") end
        game.time = game.time + 30
        assert.has_no.errors(function() game.runTimers() end)
        assert.same({}, game.errors)
    end)

    it("an error in the store's bookkeeping never reaches the game's error display", function()
        ns.Store.noteObservation = function() error("boom") end
        game.factionsById[72] = { factionID = 72, name = "Stormwind", reaction = 5 }
        game.fire("FACTION_STANDING_CHANGED", 72) -- the handler worked: its report fails
        game.fire("FACTION_STANDING_CHANGED", "bad") -- the handler found nothing to report
        ns.currentMap = function() error("handler failed") end
        game.fire("FACTION_STANDING_CHANGED", 72) -- the handler failed: its error report fails too
        assert.same({}, game.errors)
    end)

    it("R1 and R2: never selects, filters, expands, requests or sends", function()
        Scenario.play(game)
        for _, name in ipairs({
            "EJ_SelectTier", "EJ_SelectInstance", "EJ_GetInstanceByIndex", "SetTrainerServiceTypeFilter",
            "C_Reputation.ExpandFactionHeader", "C_Reputation.CollapseFactionHeader",
            "C_LFGList.RequestAvailableActivities", "SetMerchantFilter", "SendChatMessage", "SetCVar",
            "C_TradeSkillUI.SetRecipeCategoryFilter", "C_TradeSkillUI.SetSearchText",
        }) do
            assert.equals(0, #game.calledNames(name), name)
        end
    end)

    it("R1: calls the journal's encounter list only with an instance id", function()
        Scenario.play(game)
        local calls = game.calledNames("EJ_GetEncounterInfoByIndex")
        assert.is_true(#calls > 0)
        for _, call in ipairs(calls) do
            assert.is_number(call[2])
        end
    end)

    it("R1: makes the quest list request only for a zone map and only through Quests.request", function()
        Scenario.play(game)
        local requests = game.calledNames("C_QuestLine.RequestQuestLinesForMap")
        assert.is_true(#requests >= 1)
        for _, call in ipairs(requests) do
            assert.equals(1429, call[1])
        end
    end)

    it("R5: runs no snapshot read before the scheduler runs, and none in combat", function()
        game.fire("PLAYER_LOGIN")
        game.runTimers()
        assert.equals(0, #game.calledNames("C_Map.GetMapInfo"))
        assert.equals(0, #game.calledNames("C_Reputation.GetFactionDataByID"))
        game.inCombat = true
        ns.Scheduler.run()
        assert.equals(0, #game.calledNames("C_Map.GetMapInfo"))
        game.inCombat = false
        game.flush()
        assert.is_true(#game.calledNames("C_Map.GetMapInfo") > 0)
    end)

    it("R5: reads trainer, merchant and recipe lists in scheduler jobs, not in the event handler", function()
        game.fire("TRAINER_SHOW")
        game.fire("MERCHANT_SHOW")
        game.fire("TRADE_SKILL_LIST_UPDATE")
        assert.equals(0, #game.calledNames("GetTrainerServiceInfo"))
        assert.equals(0, #game.calledNames("GetMerchantItemID"))
        assert.equals(0, #game.calledNames("C_TradeSkillUI.GetFilteredRecipeIDs"))
        assert.same({ "recipes.window", "vendor", "trainer" }, ns.Scheduler.pending())
    end)

    it("R6: one failing handler or job does not stop the others, and no error reaches the game", function()
        local store = ns.Store
        local original = store.record
        store.record = function(tableName, key)
            if tableName == "quests" or tableName == "recipeItems" or tableName == "factions" then
                error("broken " .. tableName)
            end
            return original(tableName, key)
        end
        Scenario.play(game)
        store.record = original
        local sources = store.dataset().sources
        assert.equals("error", sources["quests.turnin"].status)
        assert.matches("broken quests", sources["quests.turnin"].error)
        assert.equals("ok", sources.encounters.status)
        assert.equals("ok", sources.world.status)
        assert.equals("ok", sources.trainer.status)
        assert.equals("ok", sources["recipes.window"].status)
        assert.same({}, game.errors)
    end)

    it("R6: a job that raises ends in its own source and the next job still runs", function()
        local store = ns.Store
        local original = store.record
        store.record = function(tableName, key)
            if tableName == "maps" then
                error("maps are broken")
            end
            return original(tableName, key)
        end
        game.fire("PLAYER_LOGIN")
        game.runTimers()
        game.flush()
        store.record = original
        local sources = store.dataset().sources
        assert.equals("error", sources.maps.status)
        assert.equals("ok", sources.factions.status)
        assert.same({}, game.errors)
    end)

    it("R7: prints nothing, shows no frame, shows no message and adds no chat line", function()
        Scenario.play(game)
        assert.same({}, printed)
        assert.same({}, game.chat)
        assert.same({}, game.uiErrors)
        assert.same({}, game.popups)
        for _, frame in ipairs(game.frames) do
            assert.is_not_true(frame.shown)
        end
    end)

    it("R7: its source has no print, chat, message, show or CVar call", function()
        for _, file in ipairs(recorderFiles()) do
            local text = readFile(Env.RECORDER_DIR .. file)
            for _, forbidden in ipairs({ "print(", "AddMessage", "DEFAULT_CHAT_FRAME", ":Show()", "SetCVar",
                "SendChatMessage", "StaticPopup", "RaidNotice" }) do
                assert.is_nil(text:find(forbidden, 1, true), file .. ": " .. forbidden)
            end
        end
    end)

    it("R1: its source never calls a protected, selecting or filtering API", function()
        for _, file in ipairs(recorderFiles()) do
            local text = readFile(Env.RECORDER_DIR .. file)
            for _, forbidden in ipairs({ "EJ_SelectTier", "EJ_SelectInstance", "EJ_GetInstanceByIndex",
                "SetTrainerServiceTypeFilter", "ExpandFactionHeader", "CollapseFactionHeader",
                "RequestAvailableActivities", "SetMerchantFilter", "GetAllRecipeIDs", "UnitCreatureID",
                "GetLootSourceInfo", "debugprofilestart" }) do
                assert.is_nil(text:find(forbidden, 1, true), file .. ": " .. forbidden)
            end
        end
    end)

    it("R4: its source never reads a name, the realm, the guild or the player GUID", function()
        for _, file in ipairs(recorderFiles()) do
            local text = readFile(Env.RECORDER_DIR .. file)
            for _, forbidden in ipairs({ "UnitName", "GetUnitName", "GetRealmName", "GetGuildInfo", "UnitFullName",
                'UnitGUID, "player"' }) do
                assert.is_nil(text:find(forbidden, 1, true), file .. ": " .. forbidden)
            end
        end
    end)
end)
