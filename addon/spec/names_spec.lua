local Env = require("helpers.addon_env")

describe("Names and Notify", function()
    local ns, game

    local function itemId(category, native) return ns.Ids.itemId(category, native) end
    local function locationId(category, native) return ns.Ids.locationId(category, native) end

    before_each(function()
        ns, game = Env.new()
    end)

    describe("zones and professions", function()
        it("uses the game's localised name when the API answers", function()
            _G.C_Map = { GetMapInfo = function(id) return { name = "Wald von Elwynn", mapID = id } end }
            _G.C_TradeSkillUI = {
                GetProfessionInfoBySkillLineID = function() return { professionName = "Alchemie" } end,
            }
            assert.equals("Wald von Elwynn", ns.Names.zone(1429))
            assert.equals("Alchemie", ns.Names.profession(171))
        end)

        it("falls back to the generated English name without the API, on empty answers and on errors", function()
            assert.equals("Elwynn Forest", ns.Names.zone(1429))
            assert.equals("Alchemy", ns.Names.profession(171))
            _G.C_Map = { GetMapInfo = function() return { name = "" } end }
            _G.C_TradeSkillUI = { GetProfessionInfoBySkillLineID = function() error("restricted") end }
            assert.equals("Elwynn Forest", ns.Names.zone(1429))
            assert.equals("Alchemy", ns.Names.profession(171))
        end)

        it("falls back to a numbered label for ids the data does not know", function()
            assert.equals(ns.L.ZONE_FMT:format(999999), ns.Names.zone(999999))
            assert.equals(ns.L.PROFESSION_FMT:format(999999), ns.Names.profession(999999))
        end)
    end)

    describe("side", function()
        it("names the slot's faction in any case and shows other values as they are", function()
            assert.equals(ns.L.SIDE_HORDE, ns.Names.side("HORDE"))
            assert.equals(ns.L.SIDE_ALLIANCE, ns.Names.side("alliance"))
            assert.equals("neutral", ns.Names.side("neutral"))
            assert.equals("nil", ns.Names.side(nil))
        end)
    end)

    describe("quests", function()
        it("uses the generated English name without the game, and the numbered label for unknown ids", function()
            assert.equals("A Threat Within", ns.Names.quest(783))
            assert.equals("Quest 999999", ns.Names.quest(999999))
        end)

        it("lets the game's localised title win over the generated name", function()
            _G.C_QuestLog = {
                GetTitleForQuestID = function(id) return id == 783 and "Eine Bedrohung von innen" or nil end,
            }
            assert.equals("Eine Bedrohung von innen", ns.Names.quest(783))
            assert.equals("Cutting Teeth", ns.Names.quest(788))
            assert.equals("Quest 999999", ns.Names.quest(999999))
        end)

        it("asks the game once per quest to load an unknown title and shows the English name meanwhile", function()
            local requests = {}
            _G.C_QuestLog = {
                GetTitleForQuestID = function() return nil end,
                RequestLoadQuestByID = function(id) requests[#requests + 1] = id end,
            }
            assert.equals("Vanquish the Betrayers", ns.Names.quest(784))
            assert.equals("Vanquish the Betrayers", ns.Names.quest(784))
            assert.same({ 784 }, requests)
            assert.is_true(ns.Names.isRequested(784))
            assert.equals("Cutting Teeth", ns.Names.quest(788))
            assert.same({ 784, 788 }, requests)
            assert.equals("Quest 999999", ns.Names.quest(999999))
            assert.same({ 784, 788, 999999 }, requests)
        end)

        it("does not request a quest whose title is known", function()
            local requested = false
            _G.C_QuestLog = {
                GetTitleForQuestID = function() return "A Threat Within" end,
                RequestLoadQuestByID = function() requested = true end,
            }
            assert.equals("A Threat Within", ns.Names.quest(783))
            assert.is_false(requested)
            assert.is_false(ns.Names.isRequested(783))
        end)

        it("uses the generated name, not an empty string, when the game answers with an empty title", function()
            _G.C_QuestLog = { GetTitleForQuestID = function() return "" end }
            assert.equals("A Threat Within", ns.Names.quest(783))
        end)

        it("keeps the generated name without the request API and when the request raises an error", function()
            _G.C_QuestLog = { GetTitleForQuestID = function() return nil end }
            assert.has_no.errors(function() assert.equals("Cutting Teeth", ns.Names.quest(788)) end)
            assert.has_no.errors(function() assert.equals("Quest 999999", ns.Names.quest(999999)) end)
            _G.C_QuestLog.RequestLoadQuestByID = function() error("restricted") end
            assert.has_no.errors(function() assert.equals("A Threat Within", ns.Names.quest(783)) end)
            assert.has_no.errors(function() assert.equals("Quest 999998", ns.Names.quest(999998)) end)
            _G.C_QuestLog = nil
            assert.has_no.errors(function() assert.equals("Kobold Camp Cleanup", ns.Names.quest(7)) end)
            assert.has_no.errors(function() assert.equals("Quest 999997", ns.Names.quest(999997)) end)
        end)

        it("reports which quests were requested this session", function()
            _G.C_QuestLog = {
                GetTitleForQuestID = function() return nil end,
                RequestLoadQuestByID = function() end,
            }
            assert.is_false(ns.Names.isRequested(784))
            ns.Names.quest(784)
            assert.is_true(ns.Names.isRequested(784))
            assert.is_false(ns.Names.isRequested(785))
        end)
    end)

    describe("locations", function()
        it("names quest, level and profession locations", function()
            assert.equals("A Threat Within", ns.Names.location(locationId(ns.Ids.LocCat.QUEST, 783)))
            assert.equals("Reach Level 12", ns.Names.location(locationId(ns.Ids.LocCat.LEVEL, 12)))
            local native = ns.Ids.professionSkillNative(171, 75)
            assert.equals("Alchemy 75", ns.Names.location(locationId(ns.Ids.LocCat.PROFESSION_SKILL, native)))
        end)

        it("names boss, area, reputation and PvP locations from the generated data", function()
            ns.Data.bosses[9001] = { name = "Boss A", instance = "Test Mines", zone = 1436 }
            assert.equals("Test Mines: Boss A", ns.Names.location(locationId(ns.Ids.LocCat.BOSS, 9001)))
            assert.equals("Discover Crystal Lake", ns.Names.location(locationId(ns.Ids.LocCat.AREA_DISCOVERY, 18)))
            assert.equals("Stormwind: Honored", ns.Names.location(locationId(ns.Ids.LocCat.REPUTATION, 726)))
            assert.equals("100 honorable kills", ns.Names.location(locationId(ns.Ids.LocCat.PVP, 1)))
            assert.equals("Win Warsong Gulch", ns.Names.location(locationId(ns.Ids.LocCat.PVP, 10)))
        end)

        it("falls back to numbered labels for rows the data does not know", function()
            assert.equals("Boss 5", ns.Names.location(locationId(ns.Ids.LocCat.BOSS, 5)))
            assert.equals("Discover Area 5", ns.Names.location(locationId(ns.Ids.LocCat.AREA_DISCOVERY, 5)))
            assert.equals("Faction 99: Friendly", ns.Names.location(locationId(ns.Ids.LocCat.REPUTATION, 995)))
            assert.equals("PvP check 99", ns.Names.location(locationId(ns.Ids.LocCat.PVP, 99)))
            assert.equals("Faction 99: 9", ns.Names.location(locationId(ns.Ids.LocCat.REPUTATION, 999)))
        end)

        it("uses the game's area and faction names and falls back when the API fails", function()
            _G.C_Map = { GetAreaInfo = function() return "Kristallsee" end }
            _G.C_Reputation = { GetFactionDataByID = function() return { name = "Sturmwind" } end }
            assert.equals("Discover Kristallsee", ns.Names.location(locationId(ns.Ids.LocCat.AREA_DISCOVERY, 18)))
            assert.equals("Sturmwind: Honored", ns.Names.location(locationId(ns.Ids.LocCat.REPUTATION, 726)))
            _G.C_Map = { GetAreaInfo = function() error("restricted") end }
            _G.C_Reputation = { GetFactionDataByID = function() return nil end }
            assert.equals("Discover Crystal Lake", ns.Names.location(locationId(ns.Ids.LocCat.AREA_DISCOVERY, 18)))
            assert.equals("Stormwind: Honored", ns.Names.location(locationId(ns.Ids.LocCat.REPUTATION, 726)))
        end)

        it("names a recipe location by profession and recipe from the generated data", function()
            ns.Data.recipes[2333] = { line = 171, name = "Elixir of Lesser Agility", at = 140 }
            assert.equals("Learn Alchemy: Elixir of Lesser Agility",
                ns.Names.location(locationId(ns.Ids.LocCat.RECIPE, 2333)))
        end)

        it("names a recipe by the game's spell name first, then the generated name, then the id", function()
            ns.Data.recipes[2333] = { line = 171, name = "Elixir of Lesser Agility", at = 140 }
            local recipe = locationId(ns.Ids.LocCat.RECIPE, 2333)
            _G.C_Spell = { GetSpellName = function() return "Elixier der geringen Beweglichkeit" end }
            assert.equals("Learn Alchemy: Elixier der geringen Beweglichkeit", ns.Names.location(recipe))
            _G.C_Spell = { GetSpellName = function() error("restricted") end }
            assert.equals("Learn Alchemy: Elixir of Lesser Agility", ns.Names.location(recipe))
            _G.C_Spell = { GetSpellName = function() return "" end }
            assert.equals("Learn Alchemy: Elixir of Lesser Agility", ns.Names.location(recipe))
            assert.equals("Recipe 4711", ns.Names.recipe(4711))
            assert.equals("Recipe 4711", ns.Names.location(locationId(ns.Ids.LocCat.RECIPE, 4711)))
        end)

        it("localises the recipe check format", function()
            ns.Data.recipes[2333] = { line = 171, name = "Elixir of Lesser Agility", at = 140 }
            game.locale = "deDE"
            assert.equals("Alchemy: Elixir of Lesser Agility lernen",
                ns.Names.location(locationId(ns.Ids.LocCat.RECIPE, 2333)))
        end)

        it("localises the standings", function()
            game.locale = "deDE"
            assert.equals("Stormwind: Wohlwollend", ns.Names.location(locationId(ns.Ids.LocCat.REPUTATION, 726)))
        end)

        it("shows other ids as plain numbers", function()
            assert.equals("12", ns.Names.location(12))
            assert.equals("nope", ns.Names.location("nope"))
        end)
    end)

    describe("items", function()
        it("names zone, progressive profession, filler and unknown items", function()
            assert.equals("Zone: Westfall", ns.Names.item(itemId(ns.Ids.ItemCat.ZONE, 1436)))
            assert.equals("Progressive Alchemy (tier 2)", ns.Names.item(itemId(ns.Ids.ItemCat.PROFESSION_TIER, 171), 2))
            assert.equals("Traveler's Tale", ns.Names.item(itemId(ns.Ids.ItemCat.FILLER, 1)))
            assert.equals(ns.L.ITEM_UNKNOWN:format("77"), ns.Names.item(itemId(ns.Ids.ItemCat.FILLER, 77)))
            assert.equals(ns.L.ITEM_UNKNOWN:format("7"), ns.Names.item(7))
        end)

        it("names every trap item, in the client's language, and calls an unknown trap unknown", function()
            local trap = ns.Ids.ItemCat.TRAP
            assert.equals("Grounded Trap", ns.Names.item(itemId(trap, 1)))
            assert.equals("Hearthstone Lock Trap", ns.Names.item(itemId(trap, 2)))
            assert.equals("Flight Ban Trap", ns.Names.item(itemId(trap, 3)))
            assert.equals(ns.L.ITEM_UNKNOWN:format("99"), ns.Names.item(itemId(trap, 99)))
            game.locale = "deDE"
            assert.equals("Erdungsfalle", ns.Names.item(itemId(trap, 1)))
            assert.equals("Ruhesteinfalle", ns.Names.item(itemId(trap, 2)))
            assert.equals("Flugverbotsfalle", ns.Names.item(itemId(trap, 3)))
        end)

        it("falls back to the generated English trap name when the locale has no string", function()
            ns.locales.enUS.ITEM_TRAP_GROUNDED = nil
            assert.equals("Grounded Trap", ns.Names.item(itemId(ns.Ids.ItemCat.TRAP, 1)))
        end)

        it("localises the filler item", function()
            game.locale = "deDE"
            assert.equals("Geschichte eines Reisenden", ns.Names.item(itemId(ns.Ids.ItemCat.FILLER, 1)))
        end)

        it("counts the tier of progressive items over the whole list and shows only the asked range", function()
            local alchemy = itemId(ns.Ids.ItemCat.PROFESSION_TIER, 171)
            local received = {
                { id = alchemy, sender = "Anna", loc = 1 },
                { id = itemId(ns.Ids.ItemCat.ZONE, 1436), sender = "Ben", loc = 2 },
                { id = alchemy, sender = "Cleo", loc = 3 },
                { id = alchemy, loc = 4 },
            }
            assert.same({
                "Zone: Westfall (from Ben)",
                "Progressive Alchemy (tier 2) (from Cleo)",
            }, ns.Names.itemLines(received, 2, 3))
            assert.equals("Progressive Alchemy (tier 3) (from ?)", ns.Names.itemLines(received, 4, 99)[1])
        end)

        it("gives the item id, name and sender of each entry for the item list", function()
            local alchemy = itemId(ns.Ids.ItemCat.PROFESSION_TIER, 171)
            local received = { { id = alchemy, sender = "Anna", loc = 1 }, { id = alchemy, sender = 7, loc = 2 } }
            assert.same({
                { id = alchemy, name = "Progressive Alchemy (tier 2)", sender = "?" },
            }, ns.Names.itemEntries(received, 2, 2))
        end)
    end)

    describe("Notify", function()
        it("prefixes every line with the gold [AP] tag", function()
            ns.Notify.print("hello")
            assert.equals("|cffd4a017[AP]|r hello", game.chat[1])
        end)

        it("formats localised texts with their arguments", function()
            ns.Notify.say("UNSYNCED", 3)
            game.locale = "deDE"
            ns.Notify.say("UNSYNCED", 3)
            assert.equals(ns.locales.enUS.UNSYNCED:format(3), Env.chatText(game)[1])
            assert.equals(ns.locales.deDE.UNSYNCED:format(3), Env.chatText(game)[2])
        end)

        it("shows the unsynced reminder only when checks are waiting", function()
            ns.Notify.unsynced(0)
            assert.same({}, game.chat)
            ns.Notify.unsynced(2)
            assert.equals("2 checks waiting - /reload or log out to send them", Env.chatText(game)[1])
        end)

        it("lists new items, at most five lines, and points to /wfap items for the rest", function()
            local items = {}
            for index = 1, 8 do
                items[index] = { id = itemId(ns.Ids.ItemCat.ZONE, 1429), sender = "P" .. index, loc = index }
            end
            ns.Notify.newItems({ items = items }, 1)
            local chat = Env.chatText(game)
            assert.equals(ns.L.NEW_ITEMS:format(7), chat[1])
            assert.equals(5 + 2, #chat)
            assert.equals("Zone: Elwynn Forest (from P2)", chat[2])
            assert.equals(ns.L.MORE_ITEMS:format(2), chat[7])
        end)

        it("says nothing when no item is new", function()
            ns.Notify.newItems({ items = { { id = 1 } } }, 1)
            assert.same({}, game.chat)
        end)
    end)
end)
