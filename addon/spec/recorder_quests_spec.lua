local Env = require("helpers.addon_env")

local NPC_GUID = "Creature-0-1465-0-11-197-000012AB34"
local OBJECT_GUID = "GameObject-0-1465-0-11-2288-000012AB35"

describe("Recorder quests", function()
    local ns, game, Store

    local function quests()
        return Store.dataset().quests
    end

    local function source(name)
        return Store.dataset().sources[name]
    end

    before_each(function()
        ns, game = Env.startRecorder()
        Store = ns.Store
        game.map = 1429
        game.level = 12
        game.units.npc = { guid = NPC_GUID }
        game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
    end)

    describe("offers", function()
        before_each(function()
            game.gossipQuests = { { title = "A Threat Within", questLevel = 4, frequency = 0, repeatable = false,
                questID = 783 } }
        end)

        it("keeps the lowest level a quest was offered at, and the sets of who saw it", function()
            game.fire("GOSSIP_SHOW")
            game.level = 10
            game.faction, game.classFile, game.raceFile = "Horde", "WARRIOR", "Orc"
            game.fire("GOSSIP_SHOW")
            local quest = quests()[783]
            assert.equals(10, quest.minOffered)
            assert.equals(2, quest.offers)
            assert.same({ Alliance = true, Horde = true }, quest.factions)
            assert.same({ PALADIN = true, WARRIOR = true }, quest.classes)
            assert.same({ Human = true, Orc = true }, quest.races)
            assert.equals("A Threat Within", quest.title)
            assert.equals(4, quest.level)
            assert.is_nil(quest.repeatable)
        end)

        it("records an npc giver and the map the giver stands on", function()
            game.fire("GOSSIP_SHOW")
            assert.equals(197, quests()[783].giverNpc)
            assert.equals(1429, quests()[783].giverMap)
            assert.is_nil(quests()[783].giverObject)
        end)

        it("records an object giver", function()
            game.units.npc = { guid = OBJECT_GUID }
            game.fire("GOSSIP_SHOW")
            assert.equals(2288, quests()[783].giverObject)
            assert.is_nil(quests()[783].giverNpc)
        end)

        it("reads the greeting list with the frequency, repeatable flag and title", function()
            game.greetingQuests = { { title = "Daily Chore", frequency = 1, repeatable = true, questID = 900 } }
            game.fire("QUEST_GREETING")
            assert.same({ title = "Daily Chore", frequency = 1, repeatable = true, giverNpc = 197, giverMap = 1429 },
                { title = quests()[900].title, frequency = quests()[900].frequency,
                    repeatable = quests()[900].repeatable, giverNpc = quests()[900].giverNpc,
                    giverMap = quests()[900].giverMap })
            assert.equals(12, quests()[900].minOffered)
        end)

        it("takes the giver of a detail window from the quest npc first, then the npc", function()
            game.questId, game.questTitle = 783, "A Threat Within"
            game.units.questnpc = { guid = "Creature-0-1465-0-11-5000-000012AB36" }
            game.fire("QUEST_DETAIL", 0)
            assert.equals(5000, quests()[783].giverNpc)
            game.units.questnpc = nil
            game.questId = 784
            game.fire("QUEST_DETAIL", 0)
            assert.equals(197, quests()[784].giverNpc)
        end)

        it("records the starting item instead of an npc when an item starts the quest", function()
            game.questId, game.questTitle = 785, "Item Quest"
            game.fire("QUEST_DETAIL", 6948)
            assert.equals(6948, quests()[785].giverItem)
            assert.is_nil(quests()[785].giverNpc)
            assert.is_nil(quests()[785].giverMap)
        end)

        it("records no giver for a quest another player shares", function()
            game.questId, game.questTitle = 786, "Shared"
            game.units.questnpc = { guid = "Player-1-BBBB" }
            game.units.npc = { guid = "Player-1-BBBB" }
            game.fire("QUEST_DETAIL", 0)
            assert.is_not_nil(quests()[786])
            assert.is_nil(quests()[786].giverNpc)
            assert.is_nil(quests()[786].giverObject)
            assert.is_nil(quests()[786].giverItem)
            assert.is_nil(quests()[786].giverMap)
        end)

        it("takes level, group, frequency, tag and repeatable from the quest log on accept, without a giver", function()
            game.logInfo[783] = { title = "A Threat Within", level = 5, suggestedGroup = 3, frequency = 2 }
            game.tagInfo[783] = { tagID = 81 }
            game.repeatable[783] = true
            game.fire("QUEST_ACCEPTED", 783)
            local quest = quests()[783]
            assert.equals(5, quest.level)
            assert.equals(3, quest.group)
            assert.equals(2, quest.frequency)
            assert.equals(81, quest.tag)
            assert.is_true(quest.repeatable)
            assert.is_nil(quest.giverNpc)
            assert.equals(12, quest.minOffered)
        end)

        it("leaves the group out when the quest has none", function()
            game.logInfo[783] = { level = 5, suggestedGroup = 0 }
            game.fire("QUEST_ACCEPTED", 783)
            assert.is_nil(quests()[783].group)
        end)

        it("counts what it stored in its source", function()
            game.fire("GOSSIP_SHOW")
            assert.equals("ok", source("quests.offer").status)
            assert.equals(1, source("quests.offer").count)
        end)
    end)

    describe("turn-ins", function()
        it("records the turn-in map, the npc of the window, the level and the counts", function()
            game.questId = 783
            game.units.questnpc = { guid = "Creature-0-1465-0-11-5100-000012AB36" }
            game.questTitles[783] = "A Threat Within"
            game.fire("QUEST_COMPLETE")
            game.fire("QUEST_TURNED_IN", 783)
            local quest = quests()[783]
            assert.equals(1429, quest.turnInMap)
            assert.equals(5100, quest.turnInNpc)
            assert.equals(12, quest.minTurnedIn)
            assert.equals(1, quest.turnIns)
            assert.equals("A Threat Within", quest.title)
            assert.same({ Alliance = true }, quest.factions)
            assert.same({ 783 }, Store.recent())
        end)

        it("does not take the npc of another quest's window", function()
            game.questId = 783
            game.fire("QUEST_COMPLETE")
            game.fire("QUEST_TURNED_IN", 999)
            assert.is_nil(quests()[999].turnInNpc)
            assert.equals(1429, quests()[999].turnInMap)
        end)

        it("keeps a title the quest already has", function()
            Store.set(Store.record("quests", 783), "title", "Known")
            game.questTitles[783] = "Other"
            game.fire("QUEST_TURNED_IN", 783)
            assert.equals("Known", quests()[783].title)
        end)

        it("keeps the lowest turn-in level and counts every turn-in", function()
            game.fire("QUEST_TURNED_IN", 783)
            game.level = 8
            game.fire("QUEST_TURNED_IN", 783)
            assert.equals(8, quests()[783].minTurnedIn)
            assert.equals(2, quests()[783].turnIns)
        end)

        it("keeps only RING_LIMIT recent turn-ins, newest last", function()
            for id = 1, 25 do
                game.fire("QUEST_TURNED_IN", id)
            end
            assert.equals(20, #Store.recent())
            assert.equals(25, Store.recent()[20])
        end)

        it("records progress on the map the player stands on", function()
            game.fire("QUEST_WATCH_UPDATE", 783)
            game.map = 1519
            game.fire("QUEST_WATCH_UPDATE", 783)
            assert.same({ [1429] = true, [1519] = true }, quests()[783].progressMaps)
            assert.equals("ok", source("quests.progress").status)
        end)
    end)

    describe("prerequisite candidates", function()
        before_each(function()
            game.gossipQuests = { { title = "Next", questLevel = 6, questID = 50 } }
            for _, id in ipairs({ 1, 2, 3 }) do
                Store.pushRecent(id)
            end
        end)

        it("starts from the recent turn-ins the game still reports as done", function()
            game.completed = { [1] = true, [2] = false, [3] = true }
            game.fire("GOSSIP_SHOW")
            assert.same({ [1] = true, [3] = true }, quests()[50].prereq)
        end)

        it("drops a candidate on a later offer when the game says it is not done", function()
            game.completed = { [1] = true, [3] = true }
            game.fire("GOSSIP_SHOW")
            game.completed = { [1] = false, [3] = true }
            game.fire("GOSSIP_SHOW")
            assert.same({ [3] = true }, quests()[50].prereq)
        end)

        it("keeps a candidate when the answer is not a boolean", function()
            game.completed = { [1] = true, [3] = true }
            game.fire("GOSSIP_SHOW")
            game.completed = { [1] = nil, [3] = true }
            game.fire("GOSSIP_SHOW")
            assert.same({ [1] = true, [3] = true }, quests()[50].prereq)
        end)

        it("creates an empty set on the first offer when the ring is empty", function()
            game.fire("PLAYER_LOGIN")
            Store.dataset().recentTurnIns = {}
            game.fire("GOSSIP_SHOW")
            assert.same({}, quests()[50].prereq)
            assert.is_table(quests()[50].prereq)
        end)

        it("never lists the quest itself", function()
            game.completed = { [1] = true, [50] = true }
            Store.pushRecent(50)
            game.fire("GOSSIP_SHOW")
            assert.is_nil(quests()[50].prereq[50])
            assert.is_true(quests()[50].prereq[1])
        end)

        it("stays empty when none of the recent turn-ins is reported as done", function()
            game.completed = {}
            game.fire("GOSSIP_SHOW")
            assert.same({}, quests()[50].prereq)
        end)
    end)

    describe("quest lists of the map", function()
        before_each(function()
            game.questLines[1429] = {
                { questID = 100, questName = "Wolves", questLineID = 7, questLineName = "Elwynn Basics",
                    startMapID = 1429, isDaily = false, inProgress = false },
                { questID = 101, questName = "Daily Pest", questLineID = 0, startMapID = 1429, isDaily = true,
                    inProgress = false },
                { questID = 102, questName = "Already Going", questLineID = 7, inProgress = true },
            }
            game.lineQuests[7] = { 100, 105, 106 }
        end)

        it("offers each quest that is not in progress, with title, daily frequency, start map and line", function()
            game.fire("QUESTLINE_UPDATE", false)
            assert.equals("Wolves", quests()[100].title)
            assert.equals(1429, quests()[100].startMap)
            assert.equals(7, quests()[100].line)
            assert.is_nil(quests()[100].frequency)
            assert.is_nil(quests()[100].giverNpc)
            assert.equals(1, quests()[101].frequency)
            assert.is_nil(quests()[101].line)
            assert.is_nil(quests()[102])
            assert.equals(12, quests()[100].minOffered)
        end)

        it("records each quest once per session and character level", function()
            game.fire("QUESTLINE_UPDATE", false)
            game.fire("QUESTLINE_UPDATE", false)
            assert.equals(1, quests()[100].offers)
            game.level = 13
            game.fire("QUESTLINE_UPDATE", false)
            assert.equals(2, quests()[100].offers)
            assert.equals(12, quests()[100].minOffered)
        end)

        it("stores the quest line with its quests, only for a line id above zero", function()
            game.fire("QUESTLINE_UPDATE", false)
            assert.same({ name = "Elwynn Basics", quests = { 100, 105, 106 }, build = 71619 },
                Store.dataset().questLines[7])
            assert.is_nil(Store.dataset().questLines[0])
            assert.equals(1, #game.calledNames("C_QuestLine.GetQuestLineQuests"))
        end)

        it("cuts a quest line to 50 quests", function()
            local long = {}
            for index = 1, 80 do
                long[index] = 1000 + index
            end
            game.lineQuests[7] = long
            game.fire("QUESTLINE_UPDATE", false)
            assert.equals(50, #Store.dataset().questLines[7].quests)
        end)

        it("also reads the map of an open world map window, and only reads", function()
            game.questLines[1415] = { { questID = 200, questName = "Far Away", startMapID = 1415,
                inProgress = false } }
            game.worldMapShown, game.worldMapId = true, 1415
            game.fire("QUESTLINE_UPDATE", false)
            assert.equals("Far Away", quests()[200].title)
            game.worldMapShown = false
            game.questLines[1415][1].questID = 201
            game.fire("QUESTLINE_UPDATE", false)
            assert.is_nil(quests()[201])
        end)

        it("handles a missing list", function()
            game.questLines[1429] = nil
            assert.has_no.errors(function() game.fire("QUESTLINE_UPDATE", false) end)
        end)
    end)

    describe("quest id 0", function()
        -- GetQuestID() answers 0 when no quest is open: 0 is no quest in any path
        before_each(function()
            game.gossipQuests = { { title = "Zero", questLevel = 1, questID = 0 } }
            game.greetingQuests = { { title = "Zero", questID = 0 } }
            game.questLines[1429] = { { questID = 0, questName = "Zero", questLineID = 7, inProgress = false } }
            game.questId = 0
            game.logInfo[0] = { level = 1 }
        end)

        it("is not stored by an offer, a window, an accept, a turn-in, a progress or a map list", function()
            game.fire("GOSSIP_SHOW")
            game.fire("QUEST_GREETING")
            game.fire("QUEST_DETAIL", 0)
            game.fire("QUEST_ACCEPTED", 0)
            game.fire("QUEST_COMPLETE")
            game.fire("QUEST_TURNED_IN", 0)
            game.fire("QUEST_WATCH_UPDATE", 0)
            game.fire("QUESTLINE_UPDATE", false)
            assert.same({}, quests())
            assert.same({}, Store.dataset().recentTurnIns or {})
        end)

        it("stays a valid key of the store for maps and difficulties (Eastern Kingdoms is map 0)", function()
            assert.is_table(Store.record("instances", 0))
            assert.is_table(Store.entry(Store.record("encounters", 7), "difficulties", 0))
            Store.addToSet(Store.record("instances", 36), "entrances", 0)
            assert.same({ [0] = true }, Store.dataset().instances[36].entrances)
        end)
    end)

    describe("requests for the quest list", function()
        local function requests()
            return game.calledNames("C_QuestLine.RequestQuestLinesForMap")
        end

        it("asks for the list of the zone on entering the world", function()
            game.fire("PLAYER_ENTERING_WORLD", true)
            assert.equals(1, #requests())
            assert.equals(1429, requests()[1][1])
        end)

        it("asks again after a level up or QUESTLINE_UPDATE(true), but at most once per interval", function()
            game.fire("PLAYER_ENTERING_WORLD", true)
            game.time = 105
            game.fire("PLAYER_LEVEL_UP")
            assert.equals(1, #requests())
            assert.equals(1, #game.timers)
            assert.equals(25, game.timers[1][1])
            game.time = 130
            game.fire("QUESTLINE_UPDATE", true)
            assert.equals(2, #requests())
        end)

        it("schedules one retry for two zone changes within 30 seconds, not one per trigger", function()
            game.fire("ZONE_CHANGED_NEW_AREA")
            game.time = 110
            game.fire("ZONE_CHANGED_NEW_AREA")
            game.time = 112
            game.fire("ZONE_CHANGED_NEW_AREA")
            assert.equals(1, #requests())
            assert.equals(1, #game.timers)
            assert.equals(20, game.timers[1][1])
            game.time = 130
            game.runTimers()
            assert.equals(2, #requests())
            assert.equals(0, #game.timers)
        end)

        it("makes no request on a continent, world or cosmic map or without a map", function()
            for mapType = 0, 2 do
                game.maps[1429].mapType = mapType
                game.time = game.time + 100
                game.fire("PLAYER_ENTERING_WORLD", false)
            end
            game.map = nil
            game.time = game.time + 100
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals(0, #requests())
            assert.equals(0, #game.timers)
        end)

        it("sends no request when the map type is missing, secret or not a number", function()
            local types = { { name = "missing" }, { name = "secret", mapType = "SECRET" },
                            { name = "string", mapType = "3" } }
            for _, case in ipairs(types) do
                game.maps[1429] = { mapID = 1429, name = "x", mapType = case.mapType == "SECRET" and game.SECRET
                    or case.mapType }
                game.time = game.time + 100
                game.fire("PLAYER_ENTERING_WORLD", false)
                assert.equals(0, #requests(), case.name)
            end
            assert.equals(0, #game.timers)
            game.maps[1429] = { mapID = 1429, name = "x", mapType = 3 }
            game.time = game.time + 100
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals(1, #requests())
        end)

        it("sends no request for a map whose type it cannot read", function()
            game.maps[1429] = nil
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals(0, #requests())
            assert.equals(0, #game.timers)
            game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3 }
            game.map = 1429
            game.time = game.time + 100
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals(1, #requests()) -- the same map with a known type is asked for
        end)

        it("is the only caller of the request", function()
            local files = { "Core.lua", "Store.lua", "Scheduler.lua", "Snapshot.lua", "Main.lua" }
            for _, name in ipairs({ "World", "Mobs", "Encounters", "Professions", "Loot", "Reputation" }) do
                files[#files + 1] = "Observe/" .. name .. ".lua"
            end
            for _, file in ipairs(files) do
                local handle = assert(io.open(Env.RECORDER_DIR .. file, "rb"))
                local text = handle:read("*a")
                handle:close()
                assert.is_nil(text:find("RequestQuestLinesForMap", 1, true), file)
            end
        end)
    end)
end)
