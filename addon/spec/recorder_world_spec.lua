local Env = require("helpers.addon_env")

local function creature(id, level, overrides)
    local unit = {
        guid = "Creature-0-1465-0-11-" .. id .. "-000012AB34", level = level, isPlayer = false, controlled = false,
        canAttack = true, classification = "normal", typeName = "Beast", typeId = 1,
    }
    for key, value in pairs(overrides or {}) do
        unit[key] = value
    end
    return unit
end

describe("Recorder world observations", function()
    local ns, game, Store

    local function dataset()
        return Store.dataset()
    end

    before_each(function()
        ns, game = Env.startRecorder()
        Store = ns.Store
        game.map = 1429
        game.level = 5
        game.maps[1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 }
    end)

    describe("zones", function()
        it("stores an unknown map with its name, type and parent", function()
            game.fire("ZONE_CHANGED_NEW_AREA")
            assert.same({ name = "Elwynn Forest", type = 3, parent = 1415, build = 71619,
                pvp = { Alliance = "friendly" } }, dataset().maps[1429])
        end)

        it("does not overwrite what the snapshot stored", function()
            local map = Store.record("maps", 1429)
            Store.set(map, "name", "Stored Name")
            game.fire("ZONE_CHANGED_NEW_AREA")
            assert.equals("Stored Name", dataset().maps[1429].name)
        end)

        it("records the zone faction per player faction, and no sub-zone", function()
            game.pvp = { type = "friendly", sub = false }
            game.fire("PLAYER_ENTERING_WORLD", false)
            game.faction = "Horde"
            game.pvp = { type = "hostile", sub = false }
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.same({ Alliance = "friendly", Horde = "hostile" }, dataset().maps[1429].pvp)
            game.faction = "Alliance"
            game.pvp = { type = "contested", sub = true }
            game.fire("ZONE_CHANGED_NEW_AREA")
            assert.equals("friendly", dataset().maps[1429].pvp.Alliance)
        end)

        it("records the start zone of the race at the first login of a new character", function()
            game.level = 1
            game.completedQuests = {}
            game.fire("PLAYER_ENTERING_WORLD", true)
            assert.same({ Human = true }, dataset().maps[1429].starts)
        end)

        it("records no start zone for a later login, a higher level or a character with quests", function()
            game.level = 1
            game.fire("PLAYER_ENTERING_WORLD", false)
            game.level = 2
            game.fire("PLAYER_ENTERING_WORLD", true)
            game.level = 1
            game.completedQuests = { 1 }
            game.fire("PLAYER_ENTERING_WORLD", true)
            assert.is_nil(dataset().maps[1429].starts)
        end)

        it("does nothing without a map", function()
            game.map = nil
            assert.has_no.errors(function() game.fire("ZONE_CHANGED_NEW_AREA") end)
            assert.same({}, dataset().maps)
        end)
    end)

    describe("instances", function()
        it("records the instance with the zone map the player came from", function()
            game.fire("ZONE_CHANGED_NEW_AREA") -- stands outside on a zone map
            game.map = 1581
            game.instance = { "The Deadmines", "party", 1, "Normal", 5, 0, false, 36, 5, 1000 }
            game.journalForMap[36] = 63
            game.fire("PLAYER_ENTERING_WORLD", false)
            local instance = dataset().instances[36]
            assert.equals("The Deadmines", instance.name)
            assert.equals("party", instance.type)
            assert.equals(5, instance.maxPlayers)
            assert.same({ [1] = true }, instance.difficulties)
            assert.equals(5, instance.minLevel)
            assert.same({ [1429] = true }, instance.entrances)
            assert.equals(1000, instance.lfgDungeon)
            assert.equals(63, instance.journal)
        end)

        it("does not take an instance map as the zone it was entered from", function()
            game.map = 1581
            game.maps[1581] = { mapID = 1581, name = "Deadmines", mapType = 4, parentMapID = 1429 }
            game.instance = { "The Deadmines", "party", 1, "Normal", 5, 0, false, 36, 5, 0 }
            game.fire("PLAYER_ENTERING_WORLD", false)
            game.map = 1582
            game.maps[1582] = { mapID = 1582, name = "Deadmines 2", mapType = 4, parentMapID = 1429 }
            game.fire("ZONE_CHANGED_NEW_AREA")
            assert.is_nil(dataset().instances[36].entrances)
            assert.is_nil(dataset().instances[36].lfgDungeon)
        end)

        it("keeps the lowest level and every difficulty seen", function()
            game.instance = { "The Deadmines", "party", 1, "Normal", 5, 0, false, 36, 5, 0 }
            game.level = 20
            game.fire("PLAYER_ENTERING_WORLD", false)
            game.level = 18
            game.instance[3] = 2
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals(18, dataset().instances[36].minLevel)
            assert.same({ [1] = true, [2] = true }, dataset().instances[36].difficulties)
        end)

        it("records a battleground as an instance of type pvp", function()
            game.instance = { "Warsong Gulch", "pvp", 0, "", 10, 0, false, 489, 10, 0 }
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals("pvp", dataset().instances[489].type)
        end)

        it("records nothing for an instance id that is not a number", function()
            game.instance = { "Odd", "party", 1, "", 5, 0, false, nil, 5, 0 }
            assert.has_no.errors(function() game.fire("PLAYER_ENTERING_WORLD", false) end)
            assert.same({}, dataset().instances)
        end)
    end)

    -- Forever has no dungeon maps: inside an instance the game may answer no map at all.
    describe("instances without a current map", function()
        before_each(function()
            game.fire("ZONE_CHANGED_NEW_AREA") -- stands outside on a zone map first
            game.map = nil
        end)

        it("records the instance with the last outdoor zone map as its entrance", function()
            game.instance = { "The Deadmines", "party", 1, "Normal", 5, 0, false, 36, 5, 1000 }
            game.journalForMap[36] = 63
            game.fire("PLAYER_ENTERING_WORLD", false)
            local instance = dataset().instances[36]
            assert.equals("The Deadmines", instance.name)
            assert.equals("party", instance.type)
            assert.equals(5, instance.maxPlayers)
            assert.same({ [1] = true }, instance.difficulties)
            assert.equals(5, instance.minLevel)
            assert.same({ [1429] = true }, instance.entrances)
            assert.equals(1000, instance.lfgDungeon)
            assert.equals(63, instance.journal)
            assert.equals("ok", dataset().sources.world.status)
        end)

        it("reads the instance id behind a nil in the instance info", function()
            game.instance = { nil, "party", 1, nil, 5, 0, false, 36, 5, nil }
            game.fire("ZONE_CHANGED_NEW_AREA")
            assert.equals("party", dataset().instances[36].type)
        end)

        it("keeps the lowest level and every difficulty seen", function()
            game.instance = { "The Deadmines", "party", 1, "Normal", 5, 0, false, 36, 5, 0 }
            game.level = 20
            game.fire("PLAYER_ENTERING_WORLD", false)
            game.level = 18
            game.instance[3] = 2
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals(18, dataset().instances[36].minLevel)
            assert.same({ [1] = true, [2] = true }, dataset().instances[36].difficulties)
        end)

        it("records a battleground as an instance of type pvp", function()
            game.instance = { "Warsong Gulch", "pvp", 0, "", 10, 0, false, 489, 10, 0 }
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.equals("pvp", dataset().instances[489].type)
        end)

        it("records nothing for an instance id that is not a number", function()
            game.instance = { "Odd", "party", 1, "", 5, 0, false, nil, 5, 0 }
            assert.has_no.errors(function() game.fire("PLAYER_ENTERING_WORLD", false) end)
            assert.same({}, dataset().instances)
        end)

        it("records nothing when outside an instance and without a map", function()
            game.fire("PLAYER_ENTERING_WORLD", false)
            assert.same({}, dataset().instances)
        end)

        it("counts boss fights inside the instance", function()
            game.instance = { "Blackfathom Deeps", "party", 1, "Normal", 5, 0, false, 48, 5, 0 }
            game.fire("ENCOUNTER_START", 2910, "Aku'mai", 1, 5)
            game.fire("ENCOUNTER_END", 2910, "Aku'mai", 1, 5, 1, { { creatureID = 4829 } })
            assert.equals(48, dataset().encounters[2910].instance)
            assert.equals(1, dataset().encounters[2910].difficulties[1].kills)
        end)
    end)

    describe("areas", function()
        before_each(function()
            game.areaNames[9] = "Northshire Valley"
            game.areaNames[18] = "Crystal Lake"
        end)

        it("records every explored area at the position, with the map it was read on", function()
            game.explored = { 18, 9 }
            game.fire("ZONE_CHANGED")
            assert.same({ name = "Northshire Valley", maps = { [1429] = true }, build = 71619 }, dataset().areas[9])
            assert.equals("Crystal Lake", dataset().areas[18].name)
            assert.equals("ok", dataset().sources.areas.status)
        end)

        it("reads on every zone and exploration event and adds the map to a known area", function()
            game.explored = { 9 }
            for _, event in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA",
                "MAP_EXPLORATION_UPDATED" }) do
                game.fire(event)
            end
            assert.equals(4, dataset().sources.areas.count)
            game.map = 1519
            game.fire("ZONE_CHANGED")
            assert.same({ [1429] = true, [1519] = true }, dataset().areas[9].maps)
        end)

        it("records nothing without an explored area or a map", function()
            game.explored = {}
            game.fire("ZONE_CHANGED")
            game.explored = { 9 }
            game.map = nil
            game.fire("ZONE_CHANGED")
            assert.same({}, dataset().areas)
        end)
    end)

    describe("encounters", function()
        before_each(function()
            game.instance = { "Blackfathom Deeps", "party", 1, "Normal", 5, 0, false, 48, 5, 0 }
        end)

        it("counts starts, kills and wipes per difficulty, with the group sizes", function()
            game.fire("ENCOUNTER_START", 2910, "Aku'mai", 1, 5)
            game.fire("ENCOUNTER_END", 2910, "Aku'mai", 1, 5, 1, { { creatureID = 4829 } })
            game.fire("ENCOUNTER_START", 2910, "Aku'mai", 201, 5)
            game.fire("ENCOUNTER_END", 2910, "Aku'mai", 201, 5, 0, {})
            local encounter = dataset().encounters[2910]
            assert.equals("Aku'mai", encounter.name)
            assert.equals(48, encounter.instance)
            assert.same({ starts = 1, kills = 1, sizes = { [5] = true } }, encounter.difficulties[1])
            assert.same({ starts = 1, wipes = 1, sizes = { [5] = true } }, encounter.difficulties[201])
            assert.same({ [4829] = true }, encounter.creatures)
            assert.equals("ok", dataset().sources.encounters.status)
        end)

        it("counts an end without a start and ignores secret creature ids", function()
            local units = { { creatureID = game.SECRET }, { creatureID = 4829 } }
            game.fire("ENCOUNTER_END", 2910, "Aku'mai", 1, 5, 1, units)
            assert.same({ [4829] = true }, dataset().encounters[2910].creatures)
            assert.equals(1, dataset().encounters[2910].difficulties[1].kills)
        end)

        it("counts boss kills", function()
            game.fire("BOSS_KILL", 2910, "Aku'mai")
            game.fire("BOSS_KILL", 2910, "Aku'mai")
            assert.equals(2, dataset().encounters[2910].bossKills)
        end)

        it("ignores an encounter or difficulty id that is not a number", function()
            game.fire("ENCOUNTER_START", "x", "Bad", 1, 5)
            game.fire("ENCOUNTER_START", 5, "Bad", nil, 5)
            game.fire("ENCOUNTER_END", game.SECRET, "Bad", 1, 5, 1, {})
            game.fire("BOSS_KILL", nil, "Bad")
            assert.same({}, dataset().encounters)
        end)
    end)

    describe("mobs", function()
        before_each(function()
            game.units.target = creature(299, 7)
        end)

        it("counts the level of an ordinary hostile creature on the current map", function()
            game.fire("PLAYER_TARGET_CHANGED")
            assert.same({ [7] = 1 }, dataset().maps[1429].mobLevels)
            assert.equals("ok", dataset().sources.mobs.status)
        end)

        it("counts one creature once, whichever way the player sees it", function()
            game.units.nameplate1 = creature(299, 7)
            game.units.mouseover = creature(299, 7)
            game.fire("NAME_PLATE_UNIT_ADDED", "nameplate1")
            game.fire("PLAYER_TARGET_CHANGED")
            game.fire("UPDATE_MOUSEOVER_UNIT")
            game.fire("PLAYER_TARGET_CHANGED")
            assert.same({ [7] = 1 }, dataset().maps[1429].mobLevels)
        end)

        it("counts a creature again at another level or on another map", function()
            game.fire("PLAYER_TARGET_CHANGED")
            game.units.target = creature(299, 8)
            game.fire("PLAYER_TARGET_CHANGED")
            game.map = 1519
            game.units.target = creature(299, 7)
            game.fire("PLAYER_TARGET_CHANGED")
            assert.same({ [7] = 1, [8] = 1 }, dataset().maps[1429].mobLevels)
            assert.same({ [7] = 1 }, dataset().maps[1519].mobLevels)
        end)

        it("counts different creatures of the same level separately", function()
            game.fire("PLAYER_TARGET_CHANGED")
            game.units.target = creature(300, 7)
            game.fire("PLAYER_TARGET_CHANGED")
            assert.same({ [7] = 2 }, dataset().maps[1429].mobLevels)
        end)

        local rejected = {
            ["a player"] = { isPlayer = true },
            ["a player-controlled unit"] = { controlled = true },
            ["a unit the player cannot attack"] = { canAttack = false },
            ["an elite"] = { classification = "elite" },
            ["a rare"] = { classification = "rare" },
            ["an unknown level"] = { level = -1 },
            ["level 0"] = { level = 0 },
            ["a critter"] = { typeId = 8 },
            ["a totem"] = { typeId = 11 },
            ["a non-combat pet"] = { typeId = 12 },
            ["a gas cloud"] = { typeId = 13 },
            ["a secret creature type"] = { typeId = "secret" },
            ["a unit without a creature id"] = { guid = "Player-1-CCCC" },
            ["a vehicle-less pet guid"] = { guid = "Pet-0-1465-0-11-299-000012AB34" },
        }
        for name, overrides in pairs(rejected) do
            it("does not count " .. name, function()
                if overrides.typeId == "secret" then
                    overrides.typeId = game.SECRET
                end
                game.units.target = creature(299, 7, overrides)
                game.fire("PLAYER_TARGET_CHANGED")
                assert.is_nil(dataset().maps[1429])
            end)
        end

        it("does not count inside an instance", function()
            game.inInstance = true
            game.fire("PLAYER_TARGET_CHANGED")
            assert.is_nil(dataset().maps[1429])
        end)

        it("does not count a secret level or a secret answer of a filter", function()
            game.units.target = creature(299, game.SECRET)
            game.fire("PLAYER_TARGET_CHANGED")
            game.units.target = creature(299, 7, { canAttack = game.SECRET })
            game.fire("PLAYER_TARGET_CHANGED")
            assert.is_nil(dataset().maps[1429])
        end)

        it("does not count without a map", function()
            game.map = nil
            game.fire("PLAYER_TARGET_CHANGED")
            assert.same({}, dataset().maps)
        end)

        it("counts a vehicle creature as a creature", function()
            game.units.target = creature(299, 7, { guid = "Vehicle-0-1465-0-11-299-000012AB34" })
            game.fire("PLAYER_TARGET_CHANGED")
            assert.same({ [7] = 1 }, dataset().maps[1429].mobLevels)
        end)

        it("reads no unit name and stores no creature id", function()
            game.fire("PLAYER_TARGET_CHANGED")
            assert.equals(0, #game.calledNames("UnitName"))
            assert.equals(0, #game.calledNames("GetUnitName"))
            for key in pairs(dataset().maps[1429].mobLevels) do
                assert.is_true(key < 100)
            end
        end)
    end)
end)
