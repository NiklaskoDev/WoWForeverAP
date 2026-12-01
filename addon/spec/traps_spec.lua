local Env = require("helpers.addon_env")
local Linked = require("helpers.linked")

describe("Traps", function()
    local ns, game, db

    local SLOT = "S1:Wow"
    local GROUNDED, HEARTH_LOCK, FLIGHT_BAN = 1, 2, 3
    local HEARTHSTONE_SPELL = 8690

    local function trapId(native) return ns.Ids.itemId(ns.Ids.ItemCat.TRAP, native) end
    local function chat() return Env.chatText(game) end
    local function slot() return WoWForeverAP_Inbox.slots[SLOT] end
    local function active() return ns.DB.trapState(db, SLOT).active end

    --- Appends received items to the inbox slot; each argument is an item id.
    local function receive(...)
        for _, id in ipairs({ ... }) do
            local items = slot().items
            items[#items + 1] = { id = id, sender = "Ben", loc = 1 }
        end
    end

    local function scan() return ns.Traps.scan(db, SLOT, slot()) end

    before_each(function()
        ns, game, db = Linked.new({})
    end)

    describe("data", function()
        it("knows the three traps with their durations", function()
            assert.same({ key = "grounded", name = "Grounded Trap", ends = "level", minutes = 60, release = 1 },
                ns.Data.traps[GROUNDED])
            assert.same({ key = "hearth_lock", name = "Hearthstone Lock Trap", ends = "timer", minutes = 30,
                          release = 1 }, ns.Data.traps[HEARTH_LOCK])
            assert.equals("flight_ban", ns.Data.traps[FLIGHT_BAN].key)
            assert.equals(5160000001, trapId(GROUNDED))
        end)

        it("finds the definition of a trap item id and nothing for other ids", function()
            local definition, native = ns.Traps.definition(trapId(HEARTH_LOCK))
            assert.equals("hearth_lock", definition.key)
            assert.equals(HEARTH_LOCK, native)
            assert.is_nil(ns.Traps.definition(ns.Data.carePackageItemId))
            assert.is_nil(ns.Traps.definition("x"))
            assert.is_nil(ns.Traps.definition(nil))
            local unknown, unknownNative = ns.Traps.definition(trapId(99))
            assert.is_nil(unknown)
            assert.equals(99, unknownNative)
        end)
    end)

    describe("activate", function()
        local function state() return { cursor = 0, active = {} } end

        it("starts a level trap with its minutes and one level, a timer trap with its minutes only", function()
            local fresh = state()
            assert.equals("new", ns.Traps.activate(fresh, ns.Data.traps[GROUNDED]))
            assert.same({ remaining = 3600, levels = 1 }, fresh.active.grounded)
            assert.equals("new", ns.Traps.activate(fresh, ns.Data.traps[HEARTH_LOCK]))
            assert.same({ remaining = 1800 }, fresh.active.hearth_lock)
        end)

        it("adds the duration and one level for every further copy", function()
            local current = state()
            ns.Traps.activate(current, ns.Data.traps[GROUNDED])
            assert.equals("extended", ns.Traps.activate(current, ns.Data.traps[GROUNDED]))
            assert.same({ remaining = 7200, levels = 2 }, current.active.grounded)
            ns.Traps.activate(current, ns.Data.traps[HEARTH_LOCK])
            assert.equals("extended", ns.Traps.activate(current, ns.Data.traps[HEARTH_LOCK]))
            assert.same({ remaining = 3600 }, current.active.hearth_lock)
        end)

        it("stops growing at MAX_STACK copies and then reports capped without changing anything", function()
            assert.equals(3, ns.Traps.MAX_STACK)
            local current = state()
            for _ = 1, 3 do
                ns.Traps.activate(current, ns.Data.traps[GROUNDED])
                ns.Traps.activate(current, ns.Data.traps[FLIGHT_BAN])
            end
            assert.same({ remaining = 10800, levels = 3 }, current.active.grounded)
            assert.same({ remaining = 5400 }, current.active.flight_ban)
            assert.equals("capped", ns.Traps.activate(current, ns.Data.traps[GROUNDED]))
            assert.equals("capped", ns.Traps.activate(current, ns.Data.traps[FLIGHT_BAN]))
            assert.same({ remaining = 10800, levels = 3 }, current.active.grounded)
            assert.same({ remaining = 5400 }, current.active.flight_ban)
        end)

        it("still extends a level trap whose time is full but whose levels are not", function()
            local current = state()
            current.active.grounded = { remaining = 10800, levels = 1 }
            assert.equals("extended", ns.Traps.activate(current, ns.Data.traps[GROUNDED]))
            assert.same({ remaining = 10800, levels = 2 }, current.active.grounded)
        end)

        it("runs different traps side by side", function()
            local current = state()
            ns.Traps.activate(current, ns.Data.traps[GROUNDED])
            ns.Traps.activate(current, ns.Data.traps[FLIGHT_BAN])
            assert.is_not_nil(current.active.grounded)
            assert.is_not_nil(current.active.flight_ban)
            assert.is_nil(current.active.hearth_lock)
        end)
    end)

    describe("scan", function()
        it("activates each trap once and follows the inbox with its cursor", function()
            receive(ns.Data.carePackageItemId, trapId(GROUNDED), trapId(HEARTH_LOCK))
            local results = scan()
            assert.equals(2, #results)
            assert.equals("grounded", results[1].def.key)
            assert.equals("new", results[1].result)
            assert.equals(trapId(GROUNDED), results[1].itemId)
            assert.equals("hearth_lock", results[2].def.key)
            assert.equals(3, ns.DB.trapState(db, SLOT).cursor)
            assert.same({}, scan()) -- the same inbox again activates nothing
            assert.equals(3600, active().grounded.remaining)
            receive(trapId(GROUNDED))
            local again = scan()
            assert.equals(1, #again)
            assert.equals("extended", again[1].result)
            assert.equals(4, ns.DB.trapState(db, SLOT).cursor)
        end)

        it("leaves the SavedVariables alone for a slot that never had a trap", function()
            receive(ns.Data.carePackageItemId)
            assert.same({}, scan())
            assert.is_nil(db.slots[SLOT])
        end)

        it("resets the cursor without activating when the inbox became shorter", function()
            receive(trapId(GROUNDED), trapId(FLIGHT_BAN), trapId(FLIGHT_BAN))
            scan()
            slot().items = { { id = trapId(GROUNDED), sender = "Ben", loc = 1 } }
            assert.same({}, scan())
            assert.equals(1, ns.DB.trapState(db, SLOT).cursor)
            receive(trapId(HEARTH_LOCK))
            local results = scan()
            assert.equals("hearth_lock", results[1].def.key)
        end)

        it("reports a trap this addon version does not know and moves on", function()
            receive(trapId(99), trapId(GROUNDED))
            local results = scan()
            assert.same({ unknown = 99 }, results[1])
            assert.equals("grounded", results[2].def.key)
            assert.equals(2, ns.DB.trapState(db, SLOT).cursor)
            assert.same({}, scan())
        end)

        it("ignores entries that are not items", function()
            slot().items = { "x", 5, {}, { id = trapId(GROUNDED) } }
            local results = scan()
            assert.equals(1, #results)
            assert.equals(4, ns.DB.trapState(db, SLOT).cursor)
        end)
    end)

    describe("startAtLink", function()
        local function startAtLink() ns.Traps.startAtLink(db, SLOT, slot()) end

        it("leaves a slot without trap items alone, so a later trap is still activated", function()
            receive(ns.Data.carePackageItemId)
            startAtLink()
            assert.is_nil(db.slots[SLOT])
            receive(trapId(GROUNDED))
            local results = scan()
            assert.equals(1, #results)
            assert.equals("new", results[1].result)
        end)

        it("moves the cursor past the traps the slot already holds", function()
            receive(trapId(GROUNDED), ns.Data.carePackageItemId, trapId(FLIGHT_BAN))
            startAtLink()
            assert.equals(3, ns.DB.trapState(db, SLOT).cursor)
            assert.same({}, scan())
            assert.is_nil(next(active()))
        end)

        it("keeps trap state that already exists", function()
            receive(trapId(GROUNDED))
            local state = ns.DB.trapState(db, SLOT)
            state.cursor = 1
            state.active.grounded = { remaining = 1200, levels = 1 }
            local running = state.active
            receive(trapId(GROUNDED), trapId(HEARTH_LOCK))
            startAtLink()
            assert.equals(1, state.cursor)
            assert.equals(running, state.active)
            assert.same({ grounded = { remaining = 1200, levels = 1 } }, state.active)
            assert.equals(2, #scan())
            assert.equals(3, state.cursor)
        end)

        it("counts a trap this addon version does not know", function()
            receive(trapId(99))
            startAtLink()
            assert.equals(1, ns.DB.trapState(db, SLOT).cursor)
            assert.same({}, scan())
        end)
    end)

    describe("tick", function()
        it("takes the played seconds off every trap, ends traps at zero and keeps the others", function()
            receive(trapId(HEARTH_LOCK), trapId(GROUNDED))
            scan()
            assert.same({}, ns.Traps.tick(db, SLOT, 600))
            assert.equals(1200, active().hearth_lock.remaining)
            local ended = ns.Traps.tick(db, SLOT, 1200)
            assert.equals(1, #ended)
            assert.equals("hearth_lock", ended[1].key)
            assert.is_nil(active().hearth_lock)
            assert.equals(1800, active().grounded.remaining)
        end)

        it("changes nothing for another slot, for zero or bad seconds and for a slot without traps", function()
            receive(trapId(HEARTH_LOCK))
            scan()
            assert.same({}, ns.Traps.tick(db, "other:Slot", 5000))
            assert.is_nil(db.slots["other:Slot"])
            assert.same({}, ns.Traps.tick(db, SLOT, 0))
            assert.same({}, ns.Traps.tick(db, SLOT, -50))
            assert.same({}, ns.Traps.tick(db, SLOT, "x"))
            assert.equals(1800, active().hearth_lock.remaining)
        end)

        it("ends a level trap after its minutes of play even without a level-up", function()
            receive(trapId(GROUNDED))
            scan()
            assert.same({}, ns.Traps.tick(db, SLOT, 3599))
            assert.equals("grounded", ns.Traps.tick(db, SLOT, 1)[1].key)
            assert.is_false(ns.Traps.isActive(db, SLOT, "grounded"))
        end)
    end)

    describe("levelUp", function()
        it("ends a single level trap at the next level", function()
            receive(trapId(GROUNDED), trapId(HEARTH_LOCK))
            scan()
            local ended = ns.Traps.levelUp(db, SLOT)
            assert.equals(1, #ended)
            assert.equals("grounded", ended[1].key)
            assert.is_false(ns.Traps.isActive(db, SLOT, "grounded"))
            assert.is_true(ns.Traps.isActive(db, SLOT, "hearth_lock")) -- a timer trap ignores levels
        end)

        it("needs one level-up per copy", function()
            receive(trapId(GROUNDED), trapId(GROUNDED))
            scan()
            assert.same({}, ns.Traps.levelUp(db, SLOT))
            assert.equals(1, active().grounded.levels)
            assert.equals(1, #ns.Traps.levelUp(db, SLOT))
        end)

        it("does nothing for a slot without traps", function()
            assert.same({}, ns.Traps.levelUp(db, SLOT))
            assert.is_nil(db.slots[SLOT])
        end)
    end)

    describe("lines", function()
        it("gives one line per active trap sorted by key, with the minutes rounded up", function()
            receive(trapId(HEARTH_LOCK), trapId(GROUNDED))
            scan()
            ns.Traps.tick(db, SLOT, 61)
            assert.same({
                "Grounded Trap: until your next level, at most 59 min of play",
                "Hearthstone Lock Trap: 29 min of play left",
            }, ns.Traps.lines(db, SLOT))
        end)

        it("is empty without traps and follows the client's language", function()
            assert.same({}, ns.Traps.lines(db, SLOT))
            receive(trapId(FLIGHT_BAN))
            scan()
            ns.Locale.setActive("deDE")
            assert.same({ ns.L.TRAP_LINE_TIMER:format("Flugverbotsfalle", 30) }, ns.Traps.lines(db, SLOT))
        end)
    end)

    describe("refresh", function()
        it("shows the prompt for a new trap and then lists the running ones", function()
            receive(trapId(GROUNDED))
            ns.Traps.refresh(db.characters[game.guid], SLOT, slot())
            assert.same({
                "Trap! Grounded Trap: no mount (honor system).",
                ns.L.TRAP_ACTIVE_HEADER,
                "Grounded Trap: until your next level, at most 60 min of play",
            }, chat())
        end)

        it("shows the prompt on screen like the other warnings", function()
            receive(trapId(FLIGHT_BAN))
            ns.Traps.refresh(db.characters[game.guid], SLOT, slot())
            assert.equals("Trap! Flight Ban Trap: no flight paths (honor system).", game.uiErrors[1].text)
        end)

        it("only lists the running traps when nothing new arrived, and stays silent without any", function()
            ns.Traps.refresh(db.characters[game.guid], SLOT, slot())
            assert.same({}, chat())
            receive(trapId(HEARTH_LOCK))
            ns.Traps.refresh(db.characters[game.guid], SLOT, slot())
            game.chat = {}
            ns.Traps.refresh(db.characters[game.guid], SLOT, slot())
            assert.same({ ns.L.TRAP_ACTIVE_HEADER, "Hearthstone Lock Trap: 30 min of play left" }, chat())
        end)

        it("says so when a copy adds nothing and when a trap is unknown", function()
            receive(trapId(FLIGHT_BAN), trapId(FLIGHT_BAN), trapId(FLIGHT_BAN))
            ns.Traps.refresh(db.characters[game.guid], SLOT, slot())
            game.chat = {}
            receive(trapId(FLIGHT_BAN), trapId(99))
            ns.Traps.refresh(db.characters[game.guid], SLOT, slot())
            assert.equals(ns.L.TRAP_CAPPED:format("Flight Ban Trap"), chat()[1])
            assert.equals(ns.L.TRAP_UNKNOWN:format("99"), chat()[2])
        end)

        it("runs when a linked character logs in", function()
            receive(trapId(GROUNDED))
            ns.Events.dispatch("ADDON_LOADED", "WoWForeverAP")
            ns.db = db -- the login reads the SavedVariables the spec prepared
            ns.Events.dispatch("PLAYER_LOGIN")
            assert.is_true(ns.Traps.isActive(db, SLOT, "grounded"))
            local lines = chat()
            assert.is_true(lines[2]:find("Grounded Trap") ~= nil, lines[2]) -- after the new-items line
            assert.equals("Trap! Grounded Trap: no mount (honor system).", lines[3])
            assert.equals(ns.L.TRAP_ACTIVE_HEADER, lines[4])
        end)
    end)

    describe("level-up", function()
        it("ends a level trap, says so and redraws the window", function()
            receive(trapId(GROUNDED))
            scan()
            local redraws = 0
            ns.Panel.refresh = function() redraws = redraws + 1 end
            ns.Events.dispatch("PLAYER_LEVEL_UP", 2)
            assert.same({ ns.L.TRAP_ENDED:format("Grounded Trap") }, chat())
            assert.equals(1, redraws)
            assert.is_false(ns.Traps.isActive(db, SLOT, "grounded"))
        end)

        it("redraws the objective tracker block when a trap ends, and not while one keeps running", function()
            local refreshed = 0
            ns.TrackerBlock = { refresh = function() refreshed = refreshed + 1 end }
            receive(trapId(GROUNDED))
            receive(trapId(FLIGHT_BAN))
            scan()
            ns.Events.dispatch("PLAYER_LEVEL_UP", 2) -- the level trap ends
            assert.equals(1, refreshed)
            ns.Events.dispatch("PLAYER_LEVEL_UP", 3) -- nothing ends
            assert.equals(1, refreshed)
        end)

        it("stays silent and leaves the window alone while a trap keeps running", function()
            receive(trapId(FLIGHT_BAN))
            scan()
            local redraws = 0
            ns.Panel.refresh = function() redraws = redraws + 1 end
            ns.Events.dispatch("PLAYER_LEVEL_UP", 2)
            assert.same({}, chat())
            assert.equals(0, redraws)
        end)

        it("does nothing for a character that is not linked", function()
            receive(trapId(GROUNDED))
            scan()
            db.characters[game.guid].slotKey = nil
            ns.Events.dispatch("PLAYER_LEVEL_UP", 2)
            assert.is_true(ns.Traps.isActive(db, SLOT, "grounded"))
        end)
    end)

    describe("countdown", function()
        local now

        before_each(function()
            now = 5000
            _G.GetTime = function() return now end
            ns.Traps.resetClock()
            receive(trapId(HEARTH_LOCK))
            scan()
        end)

        it("starts a ticker every TICK_SECONDS when the client has C_Timer", function()
            local calls = {}
            _G.C_Timer = { NewTicker = function(seconds, callback) calls[#calls + 1] = { seconds, callback } end }
            assert(loadfile(Env.ADDON_DIR .. "Rules/Traps.lua"))("WoWForeverAP", ns)
            assert.equals(1, #calls)
            assert.equals(10, calls[1][1])
            assert.equals(ns.Traps.onTick, calls[1][2])
        end)

        it("loads without C_Timer and without a working ticker", function()
            _G.C_Timer = { NewTicker = function() error("no timers") end }
            assert(loadfile(Env.ADDON_DIR .. "Rules/Traps.lua"))("WoWForeverAP", ns)
            assert.is_function(ns.Traps.onTick)
        end)

        it("only stores the time on the first tick, then counts the time between ticks", function()
            ns.Traps.onTick()
            assert.equals(1800, active().hearth_lock.remaining)
            now = now + 600
            ns.Traps.onTick()
            assert.equals(1200, active().hearth_lock.remaining)
        end)

        it("announces a trap that ran out and redraws the window", function()
            local redraws, blockRedraws = 0, 0
            ns.Panel.refresh = function() redraws = redraws + 1 end
            ns.TrackerBlock = { refresh = function() blockRedraws = blockRedraws + 1 end }
            ns.Traps.onTick()
            now = now + 1800
            ns.Traps.onTick()
            assert.same({ ns.L.TRAP_ENDED:format("Hearthstone Lock Trap") }, chat())
            assert.equals(1, redraws)
            assert.equals(1, blockRedraws)
            assert.is_false(ns.Traps.isActive(db, SLOT, "hearth_lock"))
        end)

        it("does not count time for a character that is not linked, nor the time before it was", function()
            ns.Traps.onTick()
            db.characters[game.guid].slotKey = nil
            now = now + 900
            ns.Traps.onTick()
            db.characters[game.guid].slotKey = SLOT
            now = now + 10
            ns.Traps.onTick()
            assert.equals(1790, active().hearth_lock.remaining)
        end)

        it("does nothing without GetTime or when it gives no number", function()
            _G.GetTime = nil
            ns.Traps.onTick()
            _G.GetTime = function() return nil end
            ns.Traps.onTick()
            assert.equals(1800, active().hearth_lock.remaining)
        end)
    end)

    describe("violation warnings", function()
        local function activate(...)
            receive(...)
            scan()
        end

        local function warnings()
            local found = {}
            for _, line in ipairs(chat()) do
                if line:find("please stop", 1, true) then
                    found[#found + 1] = line
                end
            end
            return found
        end

        it("registers the three events and skips one the client does not know", function()
            assert.same({ "PLAYER_MOUNT_DISPLAY_CHANGED", "TAXIMAP_OPENED", "UNIT_SPELLCAST_START" },
                ns.Traps.register())
            _G.C_EventUtils = { IsEventValid = function(event) return event ~= "TAXIMAP_OPENED" end }
            assert.same({ "PLAYER_MOUNT_DISPLAY_CHANGED", "UNIT_SPELLCAST_START" }, ns.Traps.register())
        end)

        it("warns when the player mounts while Grounded is active", function()
            activate(trapId(GROUNDED))
            _G.IsMounted = function() return true end
            ns.Events.dispatch("PLAYER_MOUNT_DISPLAY_CHANGED")
            assert.same({ "Grounded Trap is active: please stop (honor system)." }, warnings())
            assert.equals("Grounded Trap is active: please stop (honor system).", game.uiErrors[#game.uiErrors].text)
        end)

        it("does not warn on dismounting, without IsMounted, without the trap or for another trap", function()
            activate(trapId(GROUNDED))
            _G.IsMounted = function() return false end
            ns.Events.dispatch("PLAYER_MOUNT_DISPLAY_CHANGED")
            _G.IsMounted = nil
            ns.Events.dispatch("PLAYER_MOUNT_DISPLAY_CHANGED")
            _G.IsMounted = function() error("restricted") end
            ns.Events.dispatch("PLAYER_MOUNT_DISPLAY_CHANGED")
            ns.Traps.levelUp(db, SLOT)
            _G.IsMounted = function() return true end
            ns.Events.dispatch("PLAYER_MOUNT_DISPLAY_CHANGED")
            assert.same({}, warnings())
            assert.same({}, game.errors)
        end)

        it("warns when the player starts casting the hearthstone while Hearthstone Lock is active", function()
            activate(trapId(HEARTH_LOCK))
            ns.Events.dispatch("UNIT_SPELLCAST_START", "player", "cast-1", HEARTHSTONE_SPELL)
            assert.same({ "Hearthstone Lock Trap is active: please stop (honor system)." }, warnings())
        end)

        it("ignores other spells, other units and casts without the trap", function()
            activate(trapId(HEARTH_LOCK))
            ns.Events.dispatch("UNIT_SPELLCAST_START", "player", "cast-1", 1234)
            ns.Events.dispatch("UNIT_SPELLCAST_START", "target", "cast-2", HEARTHSTONE_SPELL)
            ns.Events.dispatch("UNIT_SPELLCAST_START", "player")
            ns.Traps.tick(db, SLOT, 1800)
            ns.Events.dispatch("UNIT_SPELLCAST_START", "player", "cast-3", HEARTHSTONE_SPELL)
            assert.same({}, warnings())
        end)

        it("survives a restricted payload that raises an error on comparison", function()
            setmetatable(ns.Traps.HEARTHSTONE_SPELLS, { __index = function() error("secret value") end })
            assert.is_false(ns.Traps.isHearthstoneCast("player", 1234))
            activate(trapId(HEARTH_LOCK))
            ns.Events.dispatch("UNIT_SPELLCAST_START", "player", "cast-1", 1234)
            assert.same({}, warnings())
            assert.same({}, game.errors)
        end)

        it("warns when the flight map opens while Flight Ban is active", function()
            activate(trapId(FLIGHT_BAN))
            ns.Events.dispatch("TAXIMAP_OPENED", 0)
            assert.same({ "Flight Ban Trap is active: please stop (honor system)." }, warnings())
        end)

        it("does not warn when the flight map opens without the trap", function()
            activate(trapId(GROUNDED))
            ns.Events.dispatch("TAXIMAP_OPENED", 0)
            assert.same({}, warnings())
        end)

        it("does not warn for a character that is not linked", function()
            activate(trapId(FLIGHT_BAN), trapId(GROUNDED), trapId(HEARTH_LOCK))
            db.characters[game.guid].slotKey = nil
            _G.IsMounted = function() return true end
            ns.Events.dispatch("TAXIMAP_OPENED", 0)
            ns.Events.dispatch("PLAYER_MOUNT_DISPLAY_CHANGED")
            ns.Events.dispatch("UNIT_SPELLCAST_START", "player", "cast-1", HEARTHSTONE_SPELL)
            assert.same({}, warnings())
        end)
    end)

    describe("honor system", function()
        it("never calls an API that blocks, cancels or automates", function()
            local handle = assert(io.open(Env.ADDON_DIR .. "Rules/Traps.lua", "rb"))
            local source = handle:read("*a")
            handle:close()
            for _, forbidden in ipairs({ "Dismount", "SpellStopCasting", "CloseTaxiMap", "TakeTaxiNode", "UseItem",
                                         "CastSpell", "RunMacro", "SecureCmd", "ClearTarget", "securecall" }) do
                assert.is_nil(source:find(forbidden, 1, true), forbidden)
            end
        end)
    end)
end)
