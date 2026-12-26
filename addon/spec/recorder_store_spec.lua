local Env = require("helpers.addon_env")

describe("Recorder store", function()
    local ns, game, Store

    before_each(function()
        ns, game = Env.newRecorder()
        Store = ns.Store
        Store.init(nil)
    end)

    describe("init", function()
        it("gives a new database for no saved data", function()
            assert.same({ schema = 1, locales = {} }, Store.init(nil))
        end)

        it("returns a saved database of the same schema unchanged", function()
            local saved = { schema = 1, locales = { enUS = { quests = { [1] = { title = "A" } } } } }
            assert.equals(saved, Store.init(saved))
            assert.equals("A", Store.dataset().quests[1].title)
        end)

        it("refuses another schema and a locales value that is no table, and writes nothing", function()
            assert.is_nil(Store.init({ schema = 2, locales = {} }))
            assert.equals("schema", Store.blocked)
            assert.is_nil(Store.dataset())
            assert.is_nil(Store.record("quests", 1))
            Store.blocked = nil
            assert.is_nil(Store.init({ schema = 1, locales = "x" }))
            assert.equals("schema", Store.blocked)
        end)

        it("is blocked for good once the client reported the file as too large", function()
            Store.blockTooLarge()
            assert.is_nil(Store.dataset())
            assert.is_nil(Store.init({ schema = 1, locales = {} }))
        end)

        it("leaves the saved variable unassigned when the client refused the file, only for this addon", function()
            game.fire("SAVED_VARIABLES_TOO_LARGE", "SomeOtherAddon")
            game.fire("ADDON_LOADED", "WoWForeverAP_Recorder")
            assert.is_table(_G.WoWForeverAP_RecorderDB)
            _G.WoWForeverAP_RecorderDB = nil
            Store.blocked, Store.db = nil, nil
            game.fire("SAVED_VARIABLES_TOO_LARGE", "WoWForeverAP_Recorder")
            game.fire("ADDON_LOADED", "WoWForeverAP_Recorder")
            assert.is_nil(_G.WoWForeverAP_RecorderDB)
            assert.is_nil(Store.dataset())
        end)

        it("takes a fresh database back when the refusal arrives after the file was opened", function()
            game.fire("ADDON_LOADED", "WoWForeverAP_Recorder")
            assert.is_table(_G.WoWForeverAP_RecorderDB)
            game.fire("SAVED_VARIABLES_TOO_LARGE", "WoWForeverAP_Recorder")
            assert.is_nil(_G.WoWForeverAP_RecorderDB)
        end)
    end)

    describe("dataset", function()
        it("keeps one dataset per client locale, with every table", function()
            local english = Store.dataset()
            game.locale = "deDE"
            local german = Store.dataset()
            assert.is_not.equals(english, german)
            for tableName in pairs(Store.FIELDS) do
                assert.is_table(german[tableName], tableName)
            end
            for _, name in ipairs({ "builds", "sources", "dropped", "recentTurnIns" }) do
                assert.is_table(german[name], name)
            end
            Store.set(Store.record("quests", 1), "title", "Deutsch")
            game.locale = "enUS"
            assert.is_nil(Store.dataset().quests[1])
            assert.is_not_nil(Store.db.locales.deDE.quests[1])
        end)

        it("files an unknown locale under 'unknown'", function()
            game.locale = nil
            assert.is_table(Store.dataset())
            assert.is_table(Store.db.locales.unknown)
        end)

        it("adds the tables an older file lacks", function()
            Store.init({ schema = 1, locales = { enUS = { quests = {} } } })
            local dataset = Store.dataset()
            assert.is_table(dataset.maps)
            assert.is_table(dataset.sources)
            assert.is_table(dataset.recentTurnIns)
        end)
    end)

    describe("builds", function()
        it("notes the first time once and the last time on every call", function()
            game.now = 1000
            Store.noteBuild()
            game.now = 2000
            Store.noteBuild()
            local entry = Store.dataset().builds[71619]
            assert.same({ version = "1.60.1", toc = 16001, first = 1000, last = 2000 }, entry)
        end)

        it("keeps the records of an older build and asks the finished scans to run again", function()
            local record = Store.record("quests", 5)
            Store.set(record, "title", "Old")
            Store.source("maps", "ok", 3)
            Store.noteBuild()
            assert.is_false(Store.needsRun("maps"))
            game.build.number = "72000"
            Store.noteBuild()
            assert.is_true(Store.needsRun("maps"))
            assert.equals("Old", Store.dataset().quests[5].title)
            assert.is_not_nil(Store.dataset().builds[71619])
            assert.is_not_nil(Store.dataset().builds[72000])
        end)

        it("stamps every record with the build of its last write", function()
            local record = Store.record("quests", 5)
            assert.equals(71619, record.build)
            game.build.number = "72000"
            assert.equals(72000, Store.record("quests", 5).build)
        end)
    end)

    describe("records and caps", function()
        it("refuses a new key in a full table, counts it, and still updates existing records", function()
            Store.LIMITS.quests = 2
            local first, second = Store.record("quests", 1), Store.record("quests", 2)
            assert.is_not_nil(first)
            assert.is_not_nil(second)
            assert.is_nil(Store.record("quests", 3))
            assert.is_nil(Store.record("quests", 4))
            assert.equals(2, Store.dataset().dropped.quests)
            Store.set(Store.record("quests", 2), "title", "Still updates")
            assert.equals("Still updates", Store.dataset().quests[2].title)
            assert.is_nil(Store.dataset().quests[3])
            Store.LIMITS.quests = 5000
        end)

        it("holds the limits the plan names", function()
            assert.same({
                maps = 500, quests = 5000, questLines = 1000, encounters = 2000, instances = 500,
                journalInstances = 500, journalEncounters = 2000, areas = 4000, factions = 1000, professions = 100,
                trainerServices = 3000, recipeItems = 2000, recipes = 3000, battlegrounds = 100, lfgActivities = 1000,
            }, Store.LIMITS)
            assert.equals(20, Store.SET_LIMIT)
            assert.equals(70, Store.MOB_LEVEL_LIMIT)
            assert.equals(50, Store.LIST_LIMIT)
            assert.equals(20, Store.RING_LIMIT)
            assert.equals(160, Store.TEXT_LIMIT)
        end)

        it("counts existing keys when it opens a file that is already full", function()
            Store.LIMITS.maps = 2
            Store.init({ schema = 1, locales = { enUS = { maps = { [1] = {}, [2] = {} } } } })
            assert.is_nil(Store.record("maps", 3))
            assert.is_not_nil(Store.record("maps", 1))
            Store.LIMITS.maps = 500
        end)

        it("accepts a string key only for trainer services", function()
            assert.is_not_nil(Store.record("trainerServices", "Apprentice Cooking|Apprentice"))
            assert.is_nil(Store.record("quests", "783"))
            assert.is_nil(Store.record("quests", 1.5))
            assert.is_nil(Store.record("quests", nil))
            assert.is_nil(Store.record("unknownTable", 1))
        end)

        it("refuses a secret key", function()
            assert.is_nil(Store.record("quests", game.SECRET))
        end)
    end)

    describe("set", function()
        it("raises for a field its table does not have", function()
            local map = Store.record("maps", 1)
            assert.has_error(function() Store.set(map, "title", "x") end)
            assert.has_error(function() Store.addToSet(map, "factions", "Alliance") end)
            assert.has_error(function() Store.lowest(map, "minOffered", 1) end)
            assert.has_error(function() Store.highest(map, "maxNotEnterable", 1) end)
            assert.has_error(function() Store.setList(map, "quests", { 1 }) end)
        end)

        it("stores nothing for nil, a secret or a table", function()
            local quest = Store.record("quests", 1)
            Store.set(quest, "title", nil)
            Store.set(quest, "title", game.SECRET)
            Store.set(quest, "title", { "x" })
            Store.set(quest, "level", game.SECRET)
            assert.is_nil(quest.title)
            assert.is_nil(quest.level)
        end)

        it("keeps numbers and booleans, including false", function()
            local item = Store.record("recipeItems", 5)
            Store.set(item, "price", 100)
            Store.set(item, "limited", false)
            assert.equals(100, item.price)
            assert.is_false(item.limited)
        end)

        it("cuts text to 160 characters and never inside a UTF-8 sequence", function()
            local quest = Store.record("quests", 1)
            Store.set(quest, "title", string.rep("a", 300))
            assert.equals(160, #quest.title)
            Store.set(quest, "title", string.rep("a", 159) .. "\195\164bc")
            assert.equals(string.rep("a", 159), quest.title)
            Store.set(quest, "title", string.rep("a", 160))
            assert.equals(160, #quest.title)
        end)
    end)

    describe("sets and numbers", function()
        it("keeps at most SET_LIMIT members, lets known members update, and ignores secrets", function()
            local map = Store.record("maps", 1)
            for member = 1, 25 do
                Store.addToSet(map, "entrances", member)
            end
            local count = 0
            for _ in pairs(map.entrances) do
                count = count + 1
            end
            assert.equals(20, count)
            Store.addToSet(map, "pvp", "Alliance", "friendly")
            for member = 1, 25 do
                Store.addToSet(map, "pvp", "member" .. member, "x")
            end
            Store.addToSet(map, "pvp", "Alliance", "hostile")
            assert.equals("hostile", map.pvp.Alliance)
            Store.addToSet(map, "starts", game.SECRET)
            Store.addToSet(map, "starts", "Human", game.SECRET)
            assert.is_nil(map.starts)
        end)

        it("allows 70 mob levels, not more", function()
            local map = Store.record("maps", 1)
            for level = 1, 80 do
                Store.addCount(map, "mobLevels", level)
            end
            local count = 0
            for _ in pairs(map.mobLevels) do
                count = count + 1
            end
            assert.equals(70, count)
            Store.addCount(map, "mobLevels", 5)
            assert.equals(2, map.mobLevels[5])
            assert.is_nil(map.mobLevels[71])
        end)

        it("keeps the lowest and the highest number and ignores anything else", function()
            local quest = Store.record("quests", 1)
            Store.lowest(quest, "minOffered", 12)
            Store.lowest(quest, "minOffered", 10)
            Store.lowest(quest, "minOffered", 11)
            Store.lowest(quest, "minOffered", "7")
            Store.lowest(quest, "minOffered", game.SECRET)
            assert.equals(10, quest.minOffered)
            local battleground = Store.record("battlegrounds", 1)
            Store.highest(battleground, "maxNotEnterable", 8)
            Store.highest(battleground, "maxNotEnterable", 5)
            assert.equals(8, battleground.maxNotEnterable)
        end)

        it("keeps the lowest number per member of a map", function()
            local faction = Store.record("factions", 1)
            Store.lowestAt(faction, "reached", 5, 30)
            Store.lowestAt(faction, "reached", 5, 25)
            Store.lowestAt(faction, "reached", 5, 40)
            Store.lowestAt(faction, "reached", 6, nil)
            assert.same({ [5] = 25 }, faction.reached)
        end)

        it("adds numbers, one by default", function()
            local quest = Store.record("quests", 1)
            Store.add(quest, "offers")
            Store.add(quest, "offers", 2)
            Store.add(quest, "offers", game.SECRET)
            assert.equals(3, quest.offers)
        end)

        it("keeps the entry of a difficulty and stops at the set limit", function()
            local encounter = Store.record("encounters", 1)
            for difficulty = 1, 25 do
                Store.entry(encounter, "difficulties", difficulty)
            end
            assert.is_nil(Store.entry(encounter, "difficulties", 99))
            assert.is_table(Store.entry(encounter, "difficulties", 3))
        end)

        it("cuts a list to LIST_LIMIT numbers and skips what is no number", function()
            local line = Store.record("questLines", 1)
            local list = {}
            for index = 1, 60 do
                list[index] = index
            end
            list[5] = "x"
            Store.setList(line, "quests", list)
            assert.equals(50, #line.quests)
            assert.equals(6, line.quests[5])
            Store.setList(line, "quests", nil)
            assert.equals(50, #line.quests)
        end)
    end)

    describe("sources", function()
        it("Store.source replaces the entry with status, count, build and time", function()
            game.now = 5000
            Store.source("maps", "ok", 60)
            assert.same({ status = "ok", count = 60, build = 71619, at = 5000 }, Store.dataset().sources.maps)
            Store.source("maps", "error", nil, string.rep("e", 300))
            assert.equals("error", Store.dataset().sources.maps.status)
            assert.equals(160, #Store.dataset().sources.maps.error)
            Store.source("maps", "bogus", 1)
            assert.equals("error", Store.dataset().sources.maps.status)
        end)

        it("adds up observations: ok, then 0, then an error keeps ok and the error text", function()
            Store.noteObservation("quests.turnin", 2)
            assert.equals("ok", Store.dataset().sources["quests.turnin"].status)
            Store.noteObservation("quests.turnin", 0)
            assert.equals("ok", Store.dataset().sources["quests.turnin"].status)
            Store.noteObservation("quests.turnin", nil, "boom")
            local entry = Store.dataset().sources["quests.turnin"]
            assert.equals("ok", entry.status)
            assert.equals("boom", entry.error)
            Store.noteObservation("quests.turnin", 3)
            assert.equals(5, Store.dataset().sources["quests.turnin"].count)
        end)

        it("gives 'empty' for 0 alone and 'error' for an error before anything worked", function()
            Store.noteObservation("loot", 0)
            assert.equals("empty", Store.dataset().sources.loot.status)
            Store.noteObservation("vendor", nil, "bad")
            assert.equals("error", Store.dataset().sources.vendor.status)
            Store.noteObservation("vendor", 1)
            assert.equals("ok", Store.dataset().sources.vendor.status)
        end)

        it("keeps 'error' through later empty observations until there is an ok, and keeps the error text", function()
            Store.noteObservation("vendor", nil, "bad")
            Store.noteObservation("vendor", 0)
            Store.noteObservation("vendor", 0)
            local entry = Store.dataset().sources.vendor
            assert.equals("error", entry.status)
            assert.equals("bad", entry.error)
            Store.noteObservation("vendor", 2)
            assert.equals("ok", Store.dataset().sources.vendor.status)
            assert.equals("bad", Store.dataset().sources.vendor.error)
        end)

        it("marks a source missing but never replaces ok", function()
            Store.noteMissing("loot")
            assert.equals("missing", Store.dataset().sources.loot.status)
            Store.noteObservation("loot", 1)
            Store.noteMissing("loot")
            assert.equals("ok", Store.dataset().sources.loot.status)
        end)

        it("needs a run unless the status is ok on this build, and can forget a source", function()
            assert.is_true(Store.needsRun("maps"))
            Store.source("maps", "empty", 0)
            assert.is_true(Store.needsRun("maps"))
            Store.source("maps", "ok", 1)
            assert.is_false(Store.needsRun("maps"))
            Store.clearSource("maps")
            assert.is_true(Store.needsRun("maps"))
        end)

        it("writes no source entry for a handler that reports nothing, and the job's report writes it", function()
            game.fire("ADDON_LOADED", "WoWForeverAP_Recorder")
            game.map = 1
            game.trainerType = 2
            game.fire("TRAINER_SHOW")
            assert.is_nil(Store.dataset().sources.trainer)
            game.flush()
            assert.equals("empty", Store.dataset().sources.trainer.status)
            game.trainerServices = { { name = "Apprentice Cooking", subText = "Apprentice" } }
            game.fire("TRAINER_SHOW")
            game.flush()
            assert.equals("ok", Store.dataset().sources.trainer.status)
        end)
    end)

    describe("ring of recent turn-ins", function()
        it("keeps the newest RING_LIMIT ids, newest last, and moves a repeated id to the end", function()
            for id = 1, 25 do
                Store.pushRecent(id)
            end
            assert.equals(20, #Store.recent())
            assert.equals(6, Store.recent()[1])
            assert.equals(25, Store.recent()[20])
            Store.pushRecent(10)
            assert.equals(10, Store.recent()[20])
            assert.equals(20, #Store.recent())
            Store.pushRecent("x")
            Store.pushRecent(game.SECRET)
            assert.equals(20, #Store.recent())
        end)
    end)

    it("lists the same fields as the schema fixture", function()
        assert.same(Env.recorderSchema(), Store.FIELDS)
    end)

    it("has a field list for exactly the tables it limits", function()
        for tableName in pairs(Store.LIMITS) do
            assert.is_table(Store.FIELDS[tableName], tableName)
        end
        for tableName in pairs(Store.FIELDS) do
            assert.is_number(Store.LIMITS[tableName], tableName)
        end
    end)
end)
