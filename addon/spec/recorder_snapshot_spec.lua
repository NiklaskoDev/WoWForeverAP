local Env = require("helpers.addon_env")

describe("Recorder snapshot", function()
    local ns, game, Snapshot, Store

    local function dataset()
        return Store.dataset()
    end

    local function source(name)
        return dataset().sources[name]
    end

    local function run()
        Snapshot.start()
        game.flush()
    end

    local function countCalls(name)
        return #game.calledNames(name)
    end

    -- A journal instance row as EJ_GetInstanceInfo returns it: name 1, areaMap 7, instance map 10, raid 12.
    local function journalInstance(name, areaMap, instanceMap, isRaid)
        return { name, "", "", "", "", "", areaMap, "", true, instanceMap, 0, isRaid }
    end

    -- A journal encounter row: name 1, journal encounter id 3, journal instance 6, encounter id 7, instance map 8.
    local function journalRow(name, journalEncounterId, journalInstanceId, encounterId, instanceMap)
        return { name, "", journalEncounterId, 0, "", journalInstanceId, encounterId, instanceMap }
    end

    before_each(function()
        ns, game = Env.startRecorder()
        Store, Snapshot = ns.Store, ns.Snapshot
        game.fire("PLAYER_LOGIN")
        game.timers = {}
    end)

    describe("maps", function()
        before_each(function()
            game.maps[12] = { mapID = 12, name = "Kalimdor", mapType = 2, parentMapID = 946 }
            game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
            game.maps[1519] = { mapID = 1519, name = "Stormwind City", mapType = 3, parentMapID = 1415 }
            game.maps[2665] = { mapID = 2665, name = "Orphan Place", mapType = 6, parentMapID = 0 }
            game.mapLevels[1429] = { 1, 10 }
            game.mapLevels[2665] = { 0, 0 }
            game.cityMaps[1519] = true
            game.entrances[1429] = { { name = "The Deadmines", journalInstanceID = 63 } }
            game.entrances[12] = { { name = "Should never be read", journalInstanceID = 99 } }
        end)

        it("reads name, type, parent, levels, city and entrances of every map in the id space", function()
            run()
            local maps = dataset().maps
            assert.same({ name = "Elwynn Forest", type = 3, parent = 1415, min = 1, max = 10, build = 71619,
                entrances = { [63] = true } }, maps[1429])
            assert.is_true(maps[1519].city)
            assert.is_nil(maps[1429].city)
            assert.equals(6, maps[2665].type)
            assert.is_nil(maps[2665].min)
            assert.equals("The Deadmines", dataset().journalInstances[63].name)
            assert.equals("ok", source("maps").status)
            assert.equals(4, source("maps").count)
        end)

        it("asks for dungeon entrances of zones and orphans, never of a continent, world or cosmic map", function()
            run()
            local asked = {}
            for _, call in ipairs(game.calledNames("C_EncounterJournal.GetDungeonEntrancesForMap")) do
                asked[call[1]] = true
            end
            assert.is_true(asked[1429])
            assert.is_true(asked[2665])
            assert.is_nil(asked[12])
            assert.is_nil(dataset().maps[12].entrances)
            assert.is_nil(dataset().journalInstances[99])
        end)

        it("reads 20 ids per step", function()
            game.clockStepMs = 100 -- one step per frame
            Snapshot.add("maps")
            ns.Scheduler.run()
            assert.equals(20, countCalls("C_Map.GetMapInfo"))
            assert.is_nil(source("maps"))
            ns.Scheduler.run()
            assert.equals(40, countCalls("C_Map.GetMapInfo"))
        end)

        it("clears the journal status when it finishes, so the journal reads the new entrances", function()
            Store.source("journal", "ok", 5)
            Snapshot.add("maps")
            game.flush()
            assert.is_nil(source("journal"))
        end)

        it("keeps a map that is stored already and only fills what the client reports now", function()
            Store.set(Store.record("maps", 1429), "starts", nil)
            Store.addToSet(Store.record("maps", 1429), "starts", "Human")
            run()
            assert.same({ Human = true }, dataset().maps[1429].starts)
        end)
    end)

    describe("journal", function()
        before_each(function()
            game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
            game.entrances[1429] = { { name = "The Deadmines", journalInstanceID = 63 } }
            game.journalInstances[63] = journalInstance("The Deadmines", 1581, 36, false)
            game.journalEncounters[63] = {
                journalRow("Rhahk'Zor", 1001, 63, 2748, 36),
                journalRow("Sneed's Shredder", 1002, 63, 2749, 36),
                journalRow("Row of another instance", 1003, 64, 2750, 33),
            }
        end)

        it("reads the encounters of a journal instance by index with the instance as second argument", function()
            run()
            local calls = game.calledNames("EJ_GetEncounterInfoByIndex")
            assert.is_true(#calls >= 3)
            for _, call in ipairs(calls) do
                assert.equals(63, call[2])
            end
            assert.same({ name = "The Deadmines", areaMap = 1581, instance = 36, build = 71619 },
                dataset().journalInstances[63])
            assert.same({ name = "Rhahk'Zor", journalInstance = 63, encounter = 2748, instance = 36, build = 71619 },
                dataset().journalEncounters[1001])
            assert.equals(63, dataset().encounters[2748].journal)
            assert.equals(36, dataset().encounters[2748].instance)
        end)

        it("stops at the first row that belongs to another journal instance", function()
            run()
            assert.is_nil(dataset().journalEncounters[1003])
            assert.is_nil(dataset().encounters[2750])
            assert.equals("ok", source("journal").status)
        end)

        it("keeps the instance an encounter was seen in and adds the journal link", function()
            Store.set(Store.record("encounters", 2748), "instance", 33)
            run()
            assert.equals(33, dataset().encounters[2748].instance)
            assert.equals(63, dataset().encounters[2748].journal)
        end)

        it("finds a raid through the id scan although no map has an entrance for it", function()
            game.journalForMap[409] = 741
            game.journalInstances[741] = journalInstance("Molten Core", 1583, 409, true)
            run()
            assert.equals(741, dataset().instances[409].journal)
            assert.equals(409, dataset().journalInstances[741].instance)
            assert.is_true(dataset().journalInstances[741].raid)
            assert.equals("Molten Core", dataset().journalInstances[741].name)
        end)

        it("reads the stored entrances after a reload in which the maps were already done", function()
            run()
            local saved = Store.db
            local ns2, game2 = Env.startRecorder()
            game2.journalInstances[63] = journalInstance("The Deadmines", 1581, 36, false)
            game2.journalEncounters[63] = { journalRow("Rhahk'Zor", 1001, 63, 2748, 36) }
            ns2.Store.init(saved)
            game2.fire("PLAYER_LOGIN")
            ns2.Store.clearSource("journal")
            ns2.Store.dataset().journalEncounters[1001] = nil
            ns2.Snapshot.start()
            game2.flush()
            assert.equals(0, #game2.calledNames("C_Map.GetMapInfo"))
            assert.equals("Rhahk'Zor", ns2.Store.dataset().journalEncounters[1001].name)
        end)

        it("shows an empty journal as 'empty', not as an error", function()
            game.journalInstances, game.journalEncounters, game.entrances = {}, {}, {}
            run()
            assert.equals("empty", source("journal").status)
        end)

        it("is missing when the client has neither journal API", function()
            _G.EJ_GetInstanceInfo = nil
            _G.C_EncounterJournal.GetInstanceForGameMap = nil
            run()
            assert.equals("missing", source("journal").status)
            assert.equals("ok", source("maps").status)
        end)
    end)

    describe("factions", function()
        it("finds a faction that sits under a collapsed header by its id", function()
            game.factionsById[72] = { factionID = 72, name = "Stormwind", isHeader = false, isChild = true }
            game.factionsById[469] = { factionID = 469, name = "Alliance", isHeader = true }
            run()
            assert.same({ name = "Stormwind", child = true, build = 71619 }, dataset().factions[72])
            assert.is_true(dataset().factions[469].header)
            assert.equals("ok", source("factions").status)
        end)

        it("marks the faction sides 'partial' while a listed header is collapsed", function()
            game.factionList = {
                { factionID = 469, name = "Alliance", isHeader = true, isCollapsed = true },
            }
            run()
            assert.same({ Alliance = true }, dataset().factions[469].sides)
            assert.equals("partial", source("factionSides").status)
            assert.equals(0, #game.calledNames("C_Reputation.ExpandFactionHeader"))
        end)

        it("marks the faction sides 'ok' when nothing is collapsed and 'empty' without factions", function()
            game.factionList = { { factionID = 72, name = "Stormwind", isHeader = false, isCollapsed = false } }
            run()
            assert.equals("ok", source("factionSides").status)
            game.factionList = {}
            run()
            assert.equals("empty", source("factionSides").status)
        end)

        it("re-reads the sides on UPDATE_FACTION, once per burst", function()
            run()
            game.factionList = { { factionID = 72, name = "Stormwind", isHeader = false } }
            game.fire("UPDATE_FACTION")
            game.fire("UPDATE_FACTION")
            assert.same({ "factionSides" }, ns.Scheduler.pending())
            game.flush()
            assert.same({ Alliance = true }, dataset().factions[72].sides)
        end)
    end)

    describe("dungeon finder", function()
        before_each(function()
            game.lfgInfo[17] = { fullName = "Ragefire Chasm", categoryID = 2, mapID = 389, difficultyID = 1,
                minLevel = 13, minLevelSuggestion = 15, maxLevelSuggestion = 20, maxNumPlayers = 5 }
            game.lfgInfo[3999] = { fullName = "Late Activity", categoryID = 2 }
        end)

        it("scans the activities by id", function()
            run()
            assert.same({ name = "Ragefire Chasm", category = 2, map = 389, difficulty = 1, minLevel = 13,
                minSuggested = 15, maxSuggested = 20, maxPlayers = 5, build = 71619 }, dataset().lfgActivities[17])
            assert.equals("Late Activity", dataset().lfgActivities[3999].name)
            assert.equals("ok", source("lfg").status)
        end)

        it("marks offered activities as available, and adds one the scan did not find", function()
            run()
            game.lfgInfo[5000] = { fullName = "Beyond The Scan", categoryID = 3, mapID = 1 }
            game.lfgCategories = { 2, 3 }
            game.lfgActivities = { [2] = { 17 }, [3] = { 5000 } }
            game.fire("LFG_LIST_AVAILABILITY_UPDATE")
            game.flush()
            assert.is_true(dataset().lfgActivities[17].available)
            assert.equals("Beyond The Scan", dataset().lfgActivities[5000].name)
            assert.is_true(dataset().lfgActivities[5000].available)
            assert.is_nil(dataset().lfgActivities[3999].available)
            assert.equals("ok", source("lfg.available").status)
            assert.equals(0, #game.calledNames("C_LFGList.RequestAvailableActivities"))
        end)
    end)

    describe("battlegrounds", function()
        before_each(function()
            game.level = 22
            game.battlegrounds = {
                { name = "Warsong Gulch", battlegroundID = 489, mapID = 489, maxPlayers = 10, canEnter = true },
                { name = "Arathi Basin", mapID = 529, maxPlayers = 15, canEnter = false },
            }
            game.levelUp[10] = { { id = 489, name = "Warsong Gulch" } }
            game.levelUp[20] = { { id = 529, name = "Arathi Basin" } }
        end)

        it("reads the list, the lowest level that can enter and the highest that cannot", function()
            run()
            assert.same({ name = "Warsong Gulch", map = 489, maxPlayers = 10, minEnterable = 22, levelUp = 10,
                build = 71619 }, dataset().battlegrounds[489])
            assert.equals(22, dataset().battlegrounds[529].maxNotEnterable)
            assert.equals(20, dataset().battlegrounds[529].levelUp)
            assert.equals("ok", source("battlegrounds").status)
        end)

        it("scans levels 1 to 60, one level per step", function()
            game.clockStepMs = 100 -- one step per frame
            Snapshot.add("battlegrounds")
            ns.Scheduler.run()
            ns.Scheduler.run()
            assert.equals(1, #game.calledNames("C_PvP.GetLevelUpBattlegrounds"))
            game.flush()
            local levels = game.calledNames("C_PvP.GetLevelUpBattlegrounds")
            assert.equals(60, #levels)
            assert.equals(60, levels[60][1])
        end)

        it("keeps the lowest level-up level over several runs", function()
            run()
            game.level = 30
            game.levelUp[10] = nil
            game.levelUp[12] = { { id = 489, name = "Warsong Gulch" } }
            run()
            assert.equals(10, dataset().battlegrounds[489].levelUp)
            assert.equals(22, dataset().battlegrounds[489].minEnterable)
        end)

        it("still finishes 'ok' when the client has no level-up call", function()
            _G.C_PvP.GetLevelUpBattlegrounds = nil
            run()
            assert.equals("ok", source("battlegrounds").status)
            assert.is_nil(dataset().battlegrounds[489].levelUp)
            assert.equals(22, dataset().battlegrounds[489].minEnterable)
        end)

        it("is 'empty' with no battleground and 'missing' without the list API", function()
            game.battlegrounds = {}
            run()
            assert.equals("empty", source("battlegrounds").status)
            _G.GetNumBattlegroundTypes = nil
            run()
            assert.equals("missing", source("battlegrounds").status)
        end)
    end)

    describe("professions", function()
        it("reads name, primary, parent and the skill caps of the lines the character has", function()
            game.skillLines = { 171, 185 }
            game.professionInfo[171] = { professionID = 171, professionName = "Alchemy", skillLevel = 12,
                maxSkillLevel = 75, isPrimaryProfession = true, parentProfessionID = 0 }
            game.professionInfo[185] = { professionID = 185, professionName = "Cooking", skillLevel = 0,
                maxSkillLevel = 150, isPrimaryProfession = false }
            run()
            assert.same({ name = "Alchemy", primary = true, parent = 0, maxSkills = { [75] = true },
                build = 71619 }, dataset().professions[171])
            assert.is_nil(dataset().professions[185].primary)
            assert.is_nil(dataset().professions[185].maxSkills)
            assert.equals("ok", source("professions").status)
        end)

        it("reads again on SKILL_LINES_CHANGED", function()
            game.skillLines = { 171 }
            game.professionInfo[171] = { professionName = "Alchemy", skillLevel = 80, maxSkillLevel = 150 }
            run()
            assert.same({ [150] = true }, dataset().professions[171].maxSkills)
            game.professionInfo[171] = { professionName = "Alchemy", skillLevel = 80, maxSkillLevel = 225 }
            game.fire("SKILL_LINES_CHANGED")
            game.flush()
            assert.same({ [150] = true, [225] = true }, dataset().professions[171].maxSkills)
        end)
    end)

    describe("start", function()
        before_each(function()
            game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
        end)

        it("queues the jobs in the planned order", function()
            Snapshot.start()
            assert.same({ "maps", "journal", "factions", "lfg", "battlegrounds", "professions", "factionSides" },
                ns.Scheduler.pending())
        end)

        it("runs only the login jobs when the scans are done on this build", function()
            run()
            assert.equals("ok", source("maps").status)
            Store.source("journal", "ok", 1)
            Store.source("factions", "ok", 1)
            Store.source("lfg", "ok", 1)
            Snapshot.start()
            assert.same({ "battlegrounds", "professions", "factionSides" }, ns.Scheduler.pending())
        end)

        it("queues the scans again for a new client build", function()
            run()
            game.build.number = "72000"
            Store.noteBuild()
            Snapshot.start()
            assert.same({ "maps", "journal", "factions", "lfg", "battlegrounds", "professions", "factionSides" },
                ns.Scheduler.pending())
        end)

        it("waits DELAY_S seconds after login before it starts", function()
            game.fire("PLAYER_LOGIN")
            assert.equals(10, game.timers[1][1])
            assert.same({}, ns.Scheduler.pending())
            game.runTimers()
            assert.is_true(#ns.Scheduler.pending() > 0)
        end)

        it("starts at once when the client has no timer", function()
            _G.C_Timer = nil
            game.fire("PLAYER_LOGIN")
            assert.is_true(#ns.Scheduler.pending() > 0)
        end)
    end)

    describe("statuses", function()
        it("records 'missing' for a job whose API is gone and finishes the others", function()
            _G.C_Map.GetMapInfo = nil
            game.factionsById[72] = { factionID = 72, name = "Stormwind" }
            run()
            assert.equals("missing", source("maps").status)
            assert.equals("ok", source("factions").status)
        end)

        it("records 'empty' when a scan finds nothing", function()
            run()
            assert.equals("empty", source("maps").status)
            assert.equals(0, source("maps").count)
            assert.equals("empty", source("factions").status)
        end)

        it("records 'error' with the error text for a job that raises, and the others still finish", function()
            local original = Store.record
            Store.record = function(tableName, key)
                if tableName == "factions" then
                    error("boom in factions")
                end
                return original(tableName, key)
            end
            game.factionsById[72] = { factionID = 72, name = "Stormwind" }
            game.lfgInfo[17] = { fullName = "Ragefire Chasm" }
            run()
            Store.record = original
            assert.equals("error", source("factions").status)
            assert.matches("boom in factions", source("factions").error)
            assert.equals("ok", source("lfg").status)
        end)

        it("makes an API error count as 'no answer', not as a failed job", function()
            _G.C_Map.GetMapInfo = function() error("restricted") end
            run()
            assert.equals("empty", source("maps").status)
        end)

        it("runs nothing while the saved variable is blocked", function()
            Store.blockTooLarge()
            assert.is_false(Snapshot.add("maps"))
            Snapshot.start()
            assert.same({}, ns.Scheduler.pending())
        end)
    end)

    describe("scanIds", function()
        it("calls read for every id up to MAX_ID, perStep ids at a time, and sets ok or empty at the end", function()
            local seen = {}
            local step = Snapshot.scanIds("demo", 1500, function(id)
                seen[#seen + 1] = id
                return id == 4000 and 1 or 0
            end)
            assert.is_false(step())
            assert.equals(1500, #seen)
            assert.is_false(step())
            assert.is_true(step())
            assert.equals(4000, #seen)
            assert.equals(4000, seen[4000])
            assert.same({ status = "ok", count = 1, build = 71619, at = 1000 }, source("demo"))
            local empty = Snapshot.scanIds("none", 4000, function() return 0 end)
            assert.is_true(empty())
            assert.equals("empty", source("none").status)
        end)
    end)
end)
