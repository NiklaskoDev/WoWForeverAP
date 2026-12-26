local Env = require("helpers.addon_env")

local TRAINER_GUID = "Creature-0-1465-0-11-5100-000012AB34"
local VENDOR_GUID = "Creature-0-1465-0-11-3600-000012AB34"

describe("Recorder professions, loot and reputation", function()
    local ns, game, Store

    local function dataset()
        return Store.dataset()
    end

    local function service(name, subText, extra)
        local fake = { name = name, type = "available", reqLevel = 5, subText = subText, skill = "Cooking",
            reqSkill = 1, hasReq = true, tooltip = { type = 1, id = 2550 } }
        for key, value in pairs(extra or {}) do
            fake[key] = value
        end
        return fake
    end

    before_each(function()
        ns, game = Env.startRecorder()
        Store = ns.Store
        game.map = 1519
        game.level = 8
        game.units.npc = { guid = TRAINER_GUID }
        game.maps[1519] = { mapID = 1519, name = "Stormwind City", mapType = 3, parentMapID = 1415 }
    end)

    describe("trainer", function()
        before_each(function()
            game.trainerType = 2
            game.trainerServices = {
                service("Apprentice Cooking", "Apprentice", { reqLevel = 5, reqSkill = 0, hasReq = false }),
                service("Journeyman Cooking", "Journeyman",
                    { reqLevel = 10, reqSkill = 50, tooltip = { type = 1, id = 2551 } }),
                service("Recipe Item", "", { tooltip = { type = 0, id = 4000 } }),
            }
        end)

        it("stores one record per service, keyed by name and rank text", function()
            game.fire("TRAINER_SHOW")
            game.flush()
            local services = dataset().trainerServices
            assert.is_not_nil(services["Apprentice Cooking|Apprentice"])
            assert.is_not_nil(services["Journeyman Cooking|Journeyman"])
            assert.is_not_nil(services["Recipe Item|"])
            local journeyman = services["Journeyman Cooking|Journeyman"]
            assert.equals(2551, journeyman.spell)
            assert.equals("Cooking", journeyman.skill)
            assert.equals(50, journeyman.reqSkill)
            assert.equals(10, journeyman.reqLevel)
            assert.equals("Journeyman", journeyman.rank)
            assert.same({ [5100] = 1519 }, journeyman.trainers)
            assert.same({ Alliance = true }, journeyman.factions)
        end)

        it("stores a spell for a spell tooltip and an item for an item tooltip", function()
            game.fire("TRAINER_SHOW")
            game.flush()
            local services = dataset().trainerServices
            assert.equals(2550, services["Apprentice Cooking|Apprentice"].spell)
            assert.is_nil(services["Apprentice Cooking|Apprentice"].item)
            assert.equals(4000, services["Recipe Item|"].item)
            assert.is_nil(services["Recipe Item|"].spell)
        end)

        it("leaves the required skill out without a requirement and the level out at zero", function()
            game.trainerServices[1].reqLevel = 0
            game.fire("TRAINER_SHOW")
            game.flush()
            local apprentice = dataset().trainerServices["Apprentice Cooking|Apprentice"]
            assert.is_nil(apprentice.reqSkill)
            assert.is_nil(apprentice.reqLevel)
        end)

        it("keeps two rank services of one profession apart and skips no service", function()
            game.trainerServices[1].type = "unavailable"
            game.trainerServices[2].type = "used"
            game.fire("TRAINER_SHOW")
            game.flush()
            local count = 0
            for _ in pairs(dataset().trainerServices) do
                count = count + 1
            end
            assert.equals(3, count)
        end)

        it("only reads trade skill trainers", function()
            game.trainerType = 1
            game.fire("TRAINER_SHOW")
            assert.same({}, ns.Scheduler.pending())
            game.trainerType = nil
            game.fire("TRAINER_UPDATE")
            assert.same({}, ns.Scheduler.pending())
        end)

        it("reads one service per step, in front of the other jobs", function()
            ns.Scheduler.add("other", function() return true end)
            game.clockStepMs = 100
            game.fire("TRAINER_SHOW")
            assert.same({ "trainer", "other" }, ns.Scheduler.pending())
            ns.Scheduler.run()
            local count = 0
            for _ in pairs(dataset().trainerServices) do
                count = count + 1
            end
            assert.equals(1, count)
            assert.is_nil(dataset().sources.trainer)
        end)

        it("ends when the window closes mid-read, keeps the rows read, and reports them as ok", function()
            game.clockStepMs = 100
            game.fire("TRAINER_SHOW")
            ns.Scheduler.run()
            ns.Scheduler.run()
            game.trainerServices = {}
            game.flush()
            local count = 0
            for _ in pairs(dataset().trainerServices) do
                count = count + 1
            end
            assert.equals(2, count)
            assert.same({}, ns.Scheduler.pending())
            assert.equals("ok", dataset().sources.trainer.status)
            assert.equals(2, dataset().sources.trainer.count)
        end)

        it("re-adds the read on TRAINER_UPDATE and ignores it while a read is pending", function()
            game.fire("TRAINER_SHOW")
            game.fire("TRAINER_UPDATE")
            assert.same({ "trainer" }, ns.Scheduler.pending())
            game.flush()
            game.trainerServices[#game.trainerServices + 1] = service("Expert Cooking", "Expert")
            game.fire("TRAINER_UPDATE")
            game.flush()
            assert.is_not_nil(dataset().trainerServices["Expert Cooking|Expert"])
            assert.equals(7, dataset().sources.trainer.count)
        end)

        it("reports an empty list as 'empty' and a failing read as an error that keeps ok", function()
            game.trainerServices = {}
            game.fire("TRAINER_SHOW")
            game.flush()
            assert.equals("empty", dataset().sources.trainer.status)
            game.trainerServices = { service("Apprentice Cooking", "Apprentice") }
            game.fire("TRAINER_SHOW")
            game.flush()
            assert.equals("ok", dataset().sources.trainer.status)
            local original = Store.record
            Store.record = function() error("read failed") end
            game.fire("TRAINER_SHOW")
            game.flush()
            Store.record = original
            assert.equals("ok", dataset().sources.trainer.status)
            assert.matches("read failed", dataset().sources.trainer.error)
        end)

        it("never sets a trainer filter", function()
            game.fire("TRAINER_SHOW")
            game.flush()
            assert.equals(0, #game.calledNames("SetTrainerServiceTypeFilter"))
        end)
    end)

    describe("vendor", function()
        before_each(function()
            game.units.npc = { guid = VENDOR_GUID }
            game.itemClass = { [2553] = 9, [2589] = 7, [2555] = 9 }
            game.itemSpell = { [2553] = 5555 }
            game.merchantItems = {
                { itemId = 2553, name = "Recipe: Elixir of Minor Agility", price = 400, numAvailable = -1,
                    spellID = 3230 },
                { itemId = 2589, name = "Linen Cloth", price = 10, numAvailable = -1 },
                { itemId = 2555, name = "Recipe: Swiftness Potion", price = 800, numAvailable = 2 },
            }
        end)

        it("stores only the recipe items, with price, limited, taught spell, use spell and vendor", function()
            game.fire("MERCHANT_SHOW")
            game.flush()
            local items = dataset().recipeItems
            assert.is_nil(items[2589])
            assert.same({ name = "Recipe: Elixir of Minor Agility", price = 400, limited = false, taught = 3230,
                spell = 5555, vendors = { [3600] = 1519 }, factions = { Alliance = true }, build = 71619 },
                items[2553])
            assert.is_true(items[2555].limited)
            assert.is_nil(items[2555].taught)
            assert.equals("ok", dataset().sources.vendor.status)
            assert.equals(2, dataset().sources.vendor.count)
        end)

        it("re-reads on MERCHANT_UPDATE", function()
            game.fire("MERCHANT_SHOW")
            game.flush()
            game.merchantItems[1].price = 500
            game.fire("MERCHANT_UPDATE")
            game.flush()
            assert.equals(500, dataset().recipeItems[2553].price)
        end)

        it("stops when the merchant window closes", function()
            game.clockStepMs = 100
            game.fire("MERCHANT_SHOW")
            ns.Scheduler.run()
            game.merchantItems = {}
            game.flush()
            assert.equals("ok", dataset().sources.vendor.status)
            assert.equals(1, dataset().sources.vendor.count)
            assert.equals(0, #game.calledNames("SetMerchantFilter"))
        end)
    end)

    describe("recipe window", function()
        before_each(function()
            game.baseProfession = { professionID = 185 }
            game.filteredRecipes = { 2550, 3230 }
            game.recipeInfo[2550] = { name = "Bread", learned = true, sourceType = 5 }
            game.recipeInfo[3230] = { name = "Elixir", learned = false, sourceType = 3 }
            game.recipeProfession[2550] = { professionID = 185, skillLevel = 10 }
            game.recipeSource[2550] = "Should not be read"
            game.recipeSource[3230] = "Vendor: Somebody"
        end)

        it("reads the filtered recipes once and stores name, skill line, source and learned", function()
            game.fire("TRADE_SKILL_LIST_UPDATE")
            game.flush()
            assert.equals(1, #game.calledNames("C_TradeSkillUI.GetFilteredRecipeIDs"))
            local recipes = dataset().recipes
            assert.same({ name = "Bread", skillLine = 185, sourceType = 5, learned = true, build = 71619 },
                recipes[2550])
            assert.same({ name = "Elixir", skillLine = 185, sourceType = 3, sourceText = "Vendor: Somebody",
                build = 71619 }, recipes[3230])
            assert.equals("ok", dataset().sources["recipes.window"].status)
            assert.equals(2, dataset().sources["recipes.window"].count)
        end)

        it("reads the source text only for recipes the character has not learned", function()
            game.fire("TRADE_SKILL_LIST_UPDATE")
            game.flush()
            local asked = game.calledNames("C_TradeSkillUI.GetRecipeSourceText")
            assert.equals(1, #asked)
            assert.equals(3230, asked[1][1])
        end)

        it("debounces repeated list updates and never changes a filter or the search", function()
            game.fire("TRADE_SKILL_LIST_UPDATE")
            game.fire("TRADE_SKILL_LIST_UPDATE")
            assert.same({ "recipes.window" }, ns.Scheduler.pending())
            game.flush()
            assert.equals(0, #game.calledNames("C_TradeSkillUI.SetRecipeCategoryFilter"))
            assert.equals(0, #game.calledNames("C_TradeSkillUI.SetSearchText"))
        end)

        it("reads one recipe per step", function()
            game.clockStepMs = 100
            game.fire("TRADE_SKILL_LIST_UPDATE")
            ns.Scheduler.run()
            assert.is_not_nil(dataset().recipes[2550])
            assert.is_nil(dataset().recipes[3230])
        end)

        it("is 'empty' when no recipe is listed", function()
            game.filteredRecipes = {}
            game.fire("TRADE_SKILL_LIST_UPDATE")
            game.flush()
            assert.equals("empty", dataset().sources["recipes.window"].status)
        end)
    end)

    describe("learned recipes", function()
        it("keeps the lowest skill at which a recipe was learned", function()
            game.recipeProfession[2550] = { professionID = 185, skillLevel = 40 }
            game.fire("NEW_RECIPE_LEARNED", 2550)
            game.recipeProfession[2550] = { professionID = 185, skillLevel = 25 }
            game.fire("NEW_RECIPE_LEARNED", 2550)
            game.recipeProfession[2550] = { professionID = 185, skillLevel = 60 }
            game.fire("NEW_RECIPE_LEARNED", 2550)
            assert.same({ learned = true, skillLine = 185, learnedAtSkill = 25, build = 71619 },
                dataset().recipes[2550])
            assert.equals("ok", dataset().sources["recipes.learned"].status)
        end)
    end)

    describe("loot", function()
        before_each(function()
            game.itemClass = { [2553] = 9, [2589] = 7 }
            game.lootLinks = {
                "|cff1eff00|Hitem:2553::::::::8:::::::|h[Recipe: Elixir of Minor Agility]|h|r",
                "|cffffffff|Hitem:2589::::::::8:::::::|h[Linen Cloth]|h|r",
            }
        end)

        it("records a recipe drop on the map when outside an instance", function()
            game.fire("LOOT_READY")
            game.fire("LOOT_OPENED", false, false)
            assert.same({ name = "Recipe: Elixir of Minor Agility", dropMaps = { [1519] = true }, build = 71619 },
                dataset().recipeItems[2553])
            assert.is_nil(dataset().recipeItems[2589])
            assert.equals("ok", dataset().sources.loot.status)
        end)

        it("records a recipe drop in an instance by instance id", function()
            game.inInstance = true
            game.instance = { "Shadowfang Keep", "party", 1, "Normal", 5, 0, false, 33, 5, 0 }
            game.fire("LOOT_READY")
            game.fire("LOOT_OPENED", false, false)
            assert.same({ [33] = true }, dataset().recipeItems[2553].dropInstances)
            assert.is_nil(dataset().recipeItems[2553].dropMaps)
        end)

        it("records an instance drop without a map, and an outdoor drop without a map as no map at all", function()
            game.map = nil
            game.inInstance = true
            game.instance = { "Shadowfang Keep", "party", 1, "Normal", 5, 0, false, 33, 5, 0 }
            game.fire("LOOT_READY")
            game.fire("LOOT_OPENED", false, false)
            assert.same({ [33] = true }, dataset().recipeItems[2553].dropInstances)
            game.inInstance = false
            game.fire("LOOT_READY")
            assert.has_no.errors(function() game.fire("LOOT_OPENED", false, false) end)
            assert.is_nil(dataset().recipeItems[2553].dropMaps)
        end)

        it("stores nothing for loot that comes from an item", function()
            game.fire("LOOT_READY")
            game.fire("LOOT_OPENED", false, true)
            assert.same({}, dataset().recipeItems)
        end)

        it("forgets the collected items once the window opened, so the next window starts clean", function()
            game.fire("LOOT_READY")
            game.fire("LOOT_OPENED", false, false)
            game.map = 1429
            game.fire("LOOT_OPENED", false, false)
            assert.same({ [1519] = true }, dataset().recipeItems[2553].dropMaps)
        end)

        it("ignores a window without recipes and loot that is no link", function()
            game.itemClass = { [2589] = 7 }
            game.lootLinks = { game.SECRET, "no link", 12 }
            assert.has_no.errors(function()
                game.fire("LOOT_READY")
                game.fire("LOOT_OPENED", false, false)
            end)
            assert.same({}, dataset().recipeItems)
        end)
    end)

    describe("reputation", function()
        before_each(function()
            game.factionsById[72] = { factionID = 72, name = "Stormwind", reaction = 5 }
        end)

        it("keys the reached standing by the faction's own reaction, not by the event's arguments", function()
            game.fire("FACTION_STANDING_CHANGED", 72, 7, 99)
            assert.same({ [5] = 8 }, dataset().factions[72].reached)
            game.level = 6
            game.factionsById[72].reaction = 5
            game.fire("FACTION_STANDING_CHANGED", 72)
            assert.same({ [5] = 6 }, dataset().factions[72].reached)
            game.level = 20
            game.factionsById[72].reaction = 6
            game.fire("FACTION_STANDING_CHANGED", 72)
            assert.same({ [5] = 6, [6] = 20 }, dataset().factions[72].reached)
        end)

        it("counts the gains per map", function()
            game.fire("FACTION_STANDING_CHANGED", 72)
            game.fire("FACTION_STANDING_CHANGED", 72)
            game.map = 1429
            game.fire("FACTION_STANDING_CHANGED", 72)
            assert.same({ [1519] = 2, [1429] = 1 }, dataset().factions[72].gainMaps)
        end)

        it("records the reached standing without a map and counts the gain on no map", function()
            game.map = nil
            assert.has_no.errors(function() game.fire("FACTION_STANDING_CHANGED", 72) end)
            assert.same({ [5] = 8 }, dataset().factions[72].reached)
            assert.is_nil(dataset().factions[72].gainMaps)
            assert.equals("ok", dataset().sources.reputation.status)
        end)

        it("ignores an id that is not a number", function()
            game.fire("FACTION_STANDING_CHANGED", "72")
            game.fire("FACTION_STANDING_CHANGED", nil)
            assert.same({}, dataset().factions)
        end)

        it("queues the faction sides once per burst of UPDATE_FACTION", function()
            game.fire("UPDATE_FACTION")
            game.fire("UPDATE_FACTION")
            assert.same({ "factionSides" }, ns.Scheduler.pending())
        end)
    end)
end)
