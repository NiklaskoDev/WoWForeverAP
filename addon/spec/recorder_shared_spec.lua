local Env = require("helpers.addon_env")

-- The recorder carries its own copies of three helpers of the main addon (so it loads alone). These cases run
-- against both namespaces, so a change to one copy that the other lacks fails here.
local variants = {
    {
        name = "main addon",
        load = function()
            local ns, game = Env.new()
            return { tryCall = ns.tryCall, Events = ns.Events, exploredAreaIds = ns.Discovery.exploredAreaIds }, game
        end,
    },
    {
        name = "recorder",
        load = function()
            local ns, game = Env.newRecorder()
            return { tryCall = ns.tryCall, Events = ns.Events, exploredAreaIds = ns.exploredAreaIds }, game
        end,
    },
}

for _, variant in ipairs(variants) do
    describe("Shared helpers of the " .. variant.name, function()
        local shared, game

        before_each(function()
            shared, game = variant.load()
        end)

        describe("tryCall", function()
            it("returns every result of the call", function()
                assert.same({ 1, nil, 3 }, { shared.tryCall(function(a, b) return a, nil, b end, 1, 3) })
                assert.equals(3, select("#", shared.tryCall(function() return 1, nil, 3 end)))
            end)

            it("returns every value behind a nil, up to the last one", function()
                local function belt() return "Linen Belt", "available", nil, 10, nil end
                assert.equals(5, select("#", shared.tryCall(belt)))
                local a, b, c, d, e = shared.tryCall(belt)
                assert.same({ "Linen Belt", "available", nil, 10, nil }, { a, b, c, d, e })
                assert.equals(10, select(4, shared.tryCall(function() return nil, nil, nil, 10 end)))
                assert.equals(3, select("#", shared.tryCall(function() return nil, nil, nil end)))
            end)

            it("passes the arguments on, nils included", function()
                local got = select("#", shared.tryCall(function(...) return ... end, nil, 2, nil))
                assert.equals(3, got)
            end)

            it("returns nothing for a missing function, a non-function or an error", function()
                assert.equals(0, select("#", shared.tryCall(nil)))
                assert.equals(0, select("#", shared.tryCall("not a function")))
                assert.equals(0, select("#", shared.tryCall(function() error("restricted") end)))
            end)
        end)

        describe("event dispatch", function()
            it("runs the other handlers when one fails and reports the error", function()
                local ran = false
                shared.Events.register("TEST_EVENT", function() error("boom") end)
                shared.Events.register("TEST_EVENT", function() ran = true end)
                shared.Events.dispatch("TEST_EVENT")
                assert.is_true(ran)
                assert.equals(1, #game.errors)
                assert.matches("boom", game.errors[1])
            end)

            it("passes the arguments and does nothing for an event without handlers", function()
                local got
                shared.Events.register("TEST_EVENT", function(...) got = { ... } end)
                shared.Events.dispatch("TEST_EVENT", 1, "two")
                assert.same({ 1, "two" }, got)
                assert.has_no.errors(function() shared.Events.dispatch("UNKNOWN_EVENT") end)
            end)

            it("hands game events from the frame to the handlers", function()
                local got
                shared.Events.register("TEST_EVENT", function(value) got = value end)
                local frame = game.frames[1]
                assert.is_true(frame.events.TEST_EVENT)
                frame.scripts.OnEvent(frame, "TEST_EVENT", 42)
                assert.equals(42, got)
            end)
        end)

        describe("tryRegister", function()
            it("registers an event and answers true, also when the client cannot tell whether it is valid", function()
                _G.C_EventUtils = nil
                assert.is_true(shared.Events.tryRegister("SOME_EVENT", function() end))
                assert.is_true(game.frames[1].events.SOME_EVENT)
                _G.C_EventUtils = { IsEventValid = function() return true end }
                assert.is_true(shared.Events.tryRegister("OTHER_EVENT", function() end))
                assert.is_true(game.frames[1].events.OTHER_EVENT)
            end)

            it("skips an event the client calls invalid, and an event whose registration fails", function()
                _G.C_EventUtils = { IsEventValid = function() return false end }
                assert.is_false(shared.Events.tryRegister("SOME_EVENT", function() end))
                assert.is_nil(game.frames[1].events.SOME_EVENT)
                _G.C_EventUtils = nil
                game.frames[1].RegisterEvent = function() error("unknown event") end
                assert.is_false(shared.Events.tryRegister("BAD_EVENT", function() end))
            end)

            it("still calls the handler of a registered event", function()
                local got
                shared.Events.tryRegister("SOME_EVENT", function(value) got = value end)
                shared.Events.dispatch("SOME_EVENT", 42)
                assert.equals(42, got)
            end)
        end)

        describe("exploredAreaIds", function()
            local position

            local function standing(explored)
                position = { GetXY = function() return 0.4, 0.6 end }
                _G.C_Map = {
                    GetBestMapForUnit = function(unit) return unit == "player" and 1429 or nil end,
                    GetPlayerMapPosition = function(uiMapId, unit)
                        return uiMapId == 1429 and unit == "player" and position or nil
                    end,
                }
                _G.C_MapExplorationInfo = {
                    GetExploredAreaIDsAtPosition = function(uiMapId, given)
                        assert.equals(1429, uiMapId)
                        assert.equals(position, given) -- the position goes through unchanged
                        return explored
                    end,
                }
            end

            it("returns the explored areas ascending and the map they were read on", function()
                standing({ 57, 18 })
                local areas, uiMapId = shared.exploredAreaIds()
                assert.same({ 18, 57 }, areas)
                assert.equals(1429, uiMapId)
            end)

            it("keeps numbers only and accepts an empty or odd answer", function()
                standing({ 5, "x", false, 3 })
                assert.same({ 3, 5 }, (shared.exploredAreaIds()))
                standing(nil)
                assert.same({}, (shared.exploredAreaIds()))
                standing("not a table")
                assert.same({}, (shared.exploredAreaIds()))
            end)

            it("gives an empty list when an API is missing, fails or has no answer", function()
                _G.C_Map, _G.C_MapExplorationInfo = nil, nil
                assert.same({}, (shared.exploredAreaIds()))
                standing({ 18 })
                _G.C_MapExplorationInfo = nil
                assert.same({}, (shared.exploredAreaIds()))
                standing({ 18 })
                _G.C_MapExplorationInfo.GetExploredAreaIDsAtPosition = function() error("restricted") end
                assert.same({}, (shared.exploredAreaIds()))
                standing({ 18 })
                _G.C_Map.GetPlayerMapPosition = function() return nil end
                assert.same({}, (shared.exploredAreaIds()))
            end)
        end)
    end)
end
