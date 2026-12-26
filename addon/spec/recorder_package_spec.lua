local Env = require("helpers.addon_env")
local Linked = require("helpers.linked")
local Scenario = require("helpers.recorder_scenario")
local Stub = require("helpers.wow_stub")
local RecorderStub = require("helpers.recorder_stub")

local function readFile(path)
    local handle = assert(io.open(path, "rb"))
    local text = handle:read("*a")
    handle:close()
    return text
end

local function globalNames()
    local names = {}
    for name in pairs(_G) do
        names[name] = true
    end
    return names
end

describe("Recorder package", function()
    local toc = Env.RECORDER_DIR .. "WoWForeverAP_Recorder.toc"

    it("lists exactly the Lua files of its folder, in a loadable order", function()
        local listed = {}
        for index, file in ipairs(Env.tocFiles(toc)) do
            listed[file] = index
        end
        local find = io.popen('cd "' .. Env.RECORDER_DIR .. '" && find . -name "*.lua" | sed "s|^\\./||" | sort')
        local found = 0
        for file in find:lines() do
            assert.is_not_nil(listed[file], "not in the TOC: " .. file)
            found = found + 1
        end
        find:close()
        local count = 0
        for _ in pairs(listed) do
            count = count + 1
        end
        assert.equals(count, found)
        assert.equals("Core.lua", Env.tocFiles(toc)[1])
        assert.is_true(listed["Core.lua"] < listed["Store.lua"])
        assert.is_true(listed["Store.lua"] < listed["Scheduler.lua"])
        assert.is_true(listed["Scheduler.lua"] < listed["Snapshot.lua"])
        assert.equals(count, listed["Main.lua"])
    end)

    it("declares both interface versions, the version placeholder and its own saved variable", function()
        local text = readFile(toc)
        assert.matches("## Interface: 16001, 16002\n", text, 1, true)
        assert.matches("## Version: @version@\n", text, 1, true)
        assert.matches("## SavedVariables: WoWForeverAP_RecorderDB\n", text, 1, true)
    end)

    it("has no dependency, no load-on-demand and no entry point of its own", function()
        local text = readFile(toc)
        for _, forbidden in ipairs({ "Dependencies", "OptionalDeps", "RequiredDeps", "LoadOnDemand",
            "AddonCompartmentFunc", "LoadWith" }) do
            assert.is_nil(text:find(forbidden, 1, true), forbidden)
        end
    end)

    it("loads every file in TOC order without errors", function()
        assert.has_no.errors(function() Env.newRecorder() end)
    end)
end)

describe("Recorder standing alone", function()
    local toc = Env.RECORDER_DIR .. "WoWForeverAP_Recorder.toc"

    local function source(game, name)
        return game.ns.Store.dataset().sources[name]
    end

    it("creates no global but its saved variable, and no slash command", function()
        local game = Stub.install()
        RecorderStub.install(game)
        local before = globalNames()
        local ns = Env.loadRecorder(game)
        game.fire("ADDON_LOADED", "WoWForeverAP_Recorder")
        game.fire("PLAYER_LOGIN")
        game.runTimers()
        game.flush()
        local added = {}
        for name in pairs(globalNames()) do
            if not before[name] then
                added[#added + 1] = name
            end
        end
        assert.same({ "WoWForeverAP_RecorderDB" }, added)
        assert.is_table(ns.Store.dataset())
        assert.is_nil(_G.SLASH_WFAPREC1)
        assert.same({}, _G.SlashCmdList)
    end)

    it("does not mention the main addon's variables, the inbox or any slash command", function()
        local files = Env.tocFiles(toc)
        for _, file in ipairs(files) do
            local text = readFile(Env.RECORDER_DIR .. file)
            for _, forbidden in ipairs({ "WoWForeverAP_DB", "WoWForeverAP_Inbox", "SlashCmdList", "SLASH_" }) do
                assert.is_nil(text:find(forbidden, 1, true), file .. ": " .. forbidden)
            end
        end
    end)

    it("records data for every observation source with the main addon absent", function()
        local _, game = Env.startRecorder()
        Scenario.setup(game)
        Scenario.play(game)
        for _, name in ipairs(Scenario.SOURCES) do
            assert.equals("ok", source(game, name) and source(game, name).status, name)
        end
    end)
end)

describe("Recorder next to the main addon", function()
    it("lets QUEST_TURNED_IN reach both without disturbing either", function()
        local game = Stub.install()
        local mainNs, _, db = Linked.new({}, nil, nil, game)
        local questLocation = mainNs.Ids.locationId(mainNs.Ids.LocCat.QUEST, 783)
        _G.WoWForeverAP_Inbox = Env.inbox({ locations = { [questLocation] = true } })
        local recorderNs = Env.newRecorder(game)
        game.fire("ADDON_LOADED", "WoWForeverAP_Recorder")
        game.fire("QUEST_TURNED_IN", 783)
        assert.same({ questLocation }, Linked.outbox(db))
        assert.equals(1, recorderNs.Store.dataset().quests[783].turnIns)
        assert.same({}, game.errors)
        assert.equals("WoWForeverAP_Recorder", recorderNs.name)
        assert.equals("WoWForeverAP", mainNs.name)
    end)
end)
