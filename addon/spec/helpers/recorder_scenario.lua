-- One play session for the recorder specs: fills the fake game with a little of everything and fires an event for
-- every observation source, so a spec can check what the whole recorder wrote or did.
local Scenario = {}

Scenario.SOURCES = {
    "world", "areas", "mobs", "quests.offer", "quests.map", "quests.turnin", "quests.progress", "encounters",
    "trainer", "vendor", "recipes.window", "recipes.learned", "loot", "reputation",
}

--- Fills the fake `game` (made by Env.newRecorder / startRecorder) with the data of the session.
function Scenario.setup(game)
    game.map, game.level = 1429, 5
    game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
    game.explored = { 9 }
    game.areaNames[9] = "Northshire Valley"
    game.units.target = { guid = "Creature-0-1-0-11-299-0", level = 7, isPlayer = false, controlled = false,
        canAttack = true, classification = "normal", typeId = 1, typeName = "Beast" }
    game.units.npc = { guid = "Creature-0-1-0-11-197-0" }
    game.gossipQuests = { { title = "A Threat Within", questLevel = 4, questID = 783 } }
    game.questLines[1429] = { { questID = 100, questName = "Line quest", questLineID = 7, questLineName = "Basics" } }
    game.lineQuests[7] = { 100, 101 }
    game.trainerType = 2
    game.trainerServices = { { name = "Apprentice Cooking", subText = "Apprentice", skill = "Cooking",
        tooltip = { type = 1, id = 2550 } } }
    game.itemClass = { [2553] = 9 }
    game.merchantItems = { { itemId = 2553, name = "Recipe: A", price = 1, numAvailable = -1 } }
    game.filteredRecipes = { 2550 }
    game.recipeInfo[2550] = { name = "Bread", learned = true }
    game.recipeProfession[2550] = { professionID = 185, skillLevel = 3 }
    game.lootLinks = { "|cff1eff00|Hitem:2553::::|h[Recipe: A]|h|r" }
    game.factionsById[72] = { factionID = 72, name = "Stormwind", reaction = 5 }
    game.factionList = { { factionID = 72, name = "Stormwind" } }
    game.skillLines = { 185 }
    game.professionInfo[185] = { professionName = "Cooking", skillLevel = 3, maxSkillLevel = 75 }
    game.lfgInfo[17] = { fullName = "Ragefire Chasm", categoryID = 2 }
    game.entrances[1429] = { { name = "The Deadmines", journalInstanceID = 63 } }
    game.journalInstances[63] = { "The Deadmines", "", "", "", "", "", 1, "", true, 36, 0, false }
    game.journalEncounters[63] = { { "Rhahk'Zor", "", 1001, 0, "", 63, 2748, 36 } }
    game.battlegrounds = { { name = "Warsong Gulch", battlegroundID = 489, mapID = 489, canEnter = true } }
end

--- Logs in and fires one event per source; returns when the scheduler has nothing left to do.
function Scenario.play(game)
    game.fire("PLAYER_LOGIN")
    game.fire("PLAYER_ENTERING_WORLD", true)
    game.runTimers()
    game.fire("ZONE_CHANGED_NEW_AREA")
    game.fire("ZONE_CHANGED")
    game.fire("PLAYER_TARGET_CHANGED")
    game.fire("GOSSIP_SHOW")
    game.fire("QUESTLINE_UPDATE", false)
    game.fire("QUEST_COMPLETE")
    game.fire("QUEST_TURNED_IN", 783)
    game.fire("QUEST_WATCH_UPDATE", 783)
    game.fire("ENCOUNTER_START", 2910, "Aku'mai", 1, 5)
    game.fire("ENCOUNTER_END", 2910, "Aku'mai", 1, 5, 1, { { creatureID = 4829 } })
    game.fire("TRAINER_SHOW")
    game.fire("MERCHANT_SHOW")
    game.fire("TRADE_SKILL_LIST_UPDATE")
    game.fire("NEW_RECIPE_LEARNED", 2550)
    game.fire("LOOT_READY")
    game.fire("LOOT_OPENED", false, false)
    game.fire("FACTION_STANDING_CHANGED", 72)
    game.fire("LFG_LIST_AVAILABILITY_UPDATE")
    game.fire("UPDATE_FACTION")
    game.fire("SKILL_LINES_CHANGED")
    game.flush()
end

return Scenario
