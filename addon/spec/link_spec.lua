local Env = require("helpers.addon_env")

describe("Link", function()
    local ns, game, Link, db

    local function slotInbox(faction)
        local inbox = Env.inbox()
        inbox.slots["S1:Wow"].options.faction = faction or "alliance"
        return inbox
    end

    before_each(function()
        ns, game = Env.new()
        Link = ns.Link
        db = ns.DB.init(nil)
        ns.DB.touchCharacter(db, "Player-1", "Arthas", "Alliance", "PALADIN")
        ns.db, ns.ready = db, true
    end)

    describe("factionMatches", function()
        it("compares case-insensitively", function()
            assert.is_true(Link.factionMatches("Alliance", "alliance"))
            assert.is_false(Link.factionMatches("Horde", "alliance"))
            assert.is_false(Link.factionMatches(nil, "alliance"))
            assert.is_false(Link.factionMatches("Alliance", nil))
        end)
    end)

    describe("link", function()
        it("stores the baseline: level, skills, time; no warning at level 1 and no skills", function()
            local ok, warnings = Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, { [171] = 0, [186] = 0 }, 555)
            assert.is_true(ok)
            assert.same({}, warnings)
            local character = db.characters["Player-1"]
            assert.equals("S1:Wow", character.slotKey)
            assert.equals(555, character.linkedAt)
            assert.equals(1, character.linkedLevel)
            assert.same({ [171] = 0, [186] = 0 }, character.skillAtLink)
            assert.equals(0, character.seenItemCount)
        end)

        it("stores the baselines it is given and an empty table when there are none", function()
            local baselines = { rep = { [72] = 6 }, hk = 321, bgWins = {} }
            assert.is_true(Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, {}, 555, baselines))
            assert.same(baselines, db.characters["Player-1"].baselines)
            assert.is_true(Link.unlink(db, "Player-1"))
            assert.is_nil(db.characters["Player-1"].baselines)
            assert.is_true(Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, {}, 555))
            assert.same({}, db.characters["Player-1"].baselines)
        end)

        it("warns that earlier progress does not count above level 1", function()
            local ok, warnings = Link.link(db, "Player-1", "S1:Wow", slotInbox(), 12, {}, 1)
            assert.is_true(ok)
            assert.same({ { "LINK_LEVEL_WARNING", 12, 1 } }, warnings)
        end)

        it("warns about a profession skill above zero when the seed has no starting skills", function()
            local _, warnings = Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, { [186] = 12, [171] = 0 }, 1)
            assert.same({ { "LINK_SKILL_WARNING", "Mining", 12, 0 } }, warnings)
        end)

        it("warns only above the starting level and starting skills of the slot", function()
            local inbox = slotInbox()
            local options = inbox.slots["S1:Wow"].options
            options.startingLevel, options.startingSkills = 20, { [171] = 150 }
            local ok, warnings = Link.link(db, "Player-1", "S1:Wow", inbox, 20, { [171] = 150, [186] = 0 }, 1)
            assert.is_true(ok)
            assert.same({}, warnings)
            Link.unlink(db, "Player-1")
            local _, later = Link.link(db, "Player-1", "S1:Wow", inbox, 21, { [171] = 151, [186] = 40 }, 1)
            assert.same({ { "LINK_LEVEL_WARNING", 21, 20 }, { "LINK_SKILL_WARNING", "Alchemy", 151, 150 },
                          { "LINK_SKILL_WARNING", "Mining", 40, 0 } }, later)
        end)

        it("does not warn about a profession the slot does not use", function()
            local _, warnings = Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, { [164] = 80 }, 1)
            assert.same({}, warnings)
        end)

        it("refuses a faction mismatch and leaves the character unlinked", function()
            local ok, message = Link.link(db, "Player-1", "S1:Wow", slotInbox("horde"), 1, {}, 1)
            assert.is_false(ok)
            assert.same({ "LINK_FACTION_MISMATCH", "Alliance", "horde" }, message)
            assert.is_nil(db.characters["Player-1"].slotKey)
        end)

        it("refuses a slot that is not in the inbox and an unknown character", function()
            local ok, message = Link.link(db, "Player-1", "nope", slotInbox(), 1, {}, 1)
            assert.is_false(ok)
            assert.same({ "LINK_BAD_SLOT" }, message)
            ok = Link.link(db, "Player-404", "S1:Wow", slotInbox(), 1, {}, 1)
            assert.is_false(ok)
        end)

        it("refuses to link a character that is already linked", function()
            assert.is_true(Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, {}, 1))
            local ok, message = Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, {}, 2)
            assert.is_false(ok)
            assert.same({ "LINK_ALREADY", "S1:Wow" }, message)
            assert.equals(1, db.characters["Player-1"].linkedAt)
        end)

        it("starts trap tracking after the traps the slot received before the link", function()
            local function trapId(native) return ns.Ids.itemId(ns.Ids.ItemCat.TRAP, native) end
            local inbox = slotInbox()
            local slot = inbox.slots["S1:Wow"]
            for _, id in ipairs({ ns.Data.carePackageItemId, trapId(1), trapId(1), trapId(3) }) do
                slot.items[#slot.items + 1] = { id = id, sender = "Ben", loc = 1 }
            end
            assert.is_nil(db.slots["S1:Wow"])
            assert.is_true(Link.link(db, "Player-1", "S1:Wow", inbox, 1, {}, 1))
            assert.same({}, ns.Traps.scan(db, "S1:Wow", slot))
            assert.equals(4, ns.DB.trapState(db, "S1:Wow").cursor)
            assert.is_false(ns.Traps.isActive(db, "S1:Wow", "grounded"))
            assert.is_false(ns.Traps.isActive(db, "S1:Wow", "flight_ban"))
            slot.items[#slot.items + 1] = { id = trapId(1), sender = "Ben", loc = 1 }
            local results = ns.Traps.scan(db, "S1:Wow", slot)
            assert.equals(1, #results)
            assert.equals("grounded", results[1].def.key)
            assert.equals("new", results[1].result)
        end)

        it("writes no trap state when the link fails or the inbox holds no trap", function()
            local inbox = slotInbox("horde")
            inbox.slots["S1:Wow"].items[1] = { id = ns.Ids.itemId(ns.Ids.ItemCat.TRAP, 1), sender = "Ben", loc = 1 }
            assert.is_false(Link.link(db, "Player-1", "S1:Wow", inbox, 1, {}, 1))
            assert.is_nil(db.slots["S1:Wow"])
            local plain = slotInbox()
            plain.slots["S1:Wow"].items[1] = { id = ns.Data.carePackageItemId, sender = "Ben", loc = 1 }
            assert.is_true(Link.link(db, "Player-1", "S1:Wow", plain, 1, {}, 1))
            assert.is_nil(db.slots["S1:Wow"])
        end)

        it("clears a never-ask choice", function()
            db.characters["Player-1"].neverAsk = true
            assert.is_true(Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, {}, 1))
            assert.is_nil(db.characters["Player-1"].neverAsk)
        end)
    end)

    describe("unlink", function()
        it("removes the link data but keeps the slot's outbox", function()
            Link.link(db, "Player-1", "S1:Wow", slotInbox(), 1, {}, 1)
            ns.DB.addCheck(db, "S1:Wow", 5110000783, "Player-1", 2)
            assert.is_true(Link.unlink(db, "Player-1"))
            local character = db.characters["Player-1"]
            assert.is_nil(character.slotKey)
            assert.is_nil(character.linkedLevel)
            assert.is_nil(character.skillAtLink)
            assert.equals(1, #db.slots["S1:Wow"].outbox)
        end)

        it("returns false for a character that is not linked", function()
            assert.is_false(Link.unlink(db, "Player-1"))
            assert.is_false(Link.unlink(db, "Player-404"))
        end)
    end)

    describe("loginAction", function()
        local function twoSlots()
            local inbox = slotInbox()
            inbox.slots["S2:Other"] = {}
            return inbox
        end

        it("prompts when exactly one slot exists", function()
            local action, slotKey = Link.loginAction(db, "Player-1", slotInbox())
            assert.equals("prompt", action)
            assert.equals("S1:Wow", slotKey)
        end)

        it("hints when several slots exist", function()
            assert.equals("hint", (Link.loginAction(db, "Player-1", twoSlots())))
        end)

        it("does nothing without slots, for a linked character, and after never-ask", function()
            assert.is_nil(Link.loginAction(db, "Player-1", { schema = 1, slots = {} }))
            assert.is_nil(Link.loginAction(db, "Player-1", nil))
            db.characters["Player-1"].neverAsk = true
            assert.is_nil(Link.loginAction(db, "Player-1", slotInbox()))
            db.characters["Player-1"].neverAsk = nil
            db.characters["Player-1"].slotKey = "S1:Wow"
            assert.is_nil(Link.loginAction(db, "Player-1", slotInbox()))
            assert.is_nil(Link.loginAction(db, "Player-404", slotInbox()))
        end)
    end)

    describe("completedSeedQuests", function()
        local function quest(id) return ns.Ids.locationId(ns.Ids.LocCat.QUEST, id) end

        it("counts only the quest locations of the seed that the game reports completed", function()
            local slot = { locations = { [quest(10)] = true, [quest(11)] = true, [quest(12)] = true,
                                         [ns.Ids.locationId(ns.Ids.LocCat.LEVEL, 10)] = true } }
            local done = { [10] = true, [12] = true, [99] = true }
            local asked = {}
            local count = Link.completedSeedQuests(slot, function(id) asked[id] = true return done[id] end)
            assert.equals(2, count)
            assert.is_nil(asked[99]) -- quests outside the seed are never asked about
            assert.same({ [10] = true, [11] = true, [12] = true }, asked)
        end)

        it("treats a failing or non-boolean answer as not completed and copes with a slot without locations", function()
            local slot = { locations = { [quest(10)] = true, [quest(11)] = true } }
            local count = Link.completedSeedQuests(slot, function(id)
                if id == 10 then error("restricted") end
                return 1
            end)
            assert.equals(0, count)
            assert.equals(0, Link.completedSeedQuests({}, function() return true end))
        end)
    end)

    describe("in the game", function()
        before_each(function()
            _G.WoWForeverAP_Inbox = slotInbox()
            game.level = 5
            ns.DB.touchCharacter(db, game.guid, "Arthas", "Alliance", "PALADIN")
        end)

        it("linkPlayer links the logged-in character and tells the player, with the level warning", function()
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.equals("S1:Wow", db.characters[game.guid].slotKey)
            assert.equals(5, db.characters[game.guid].linkedLevel)
            local chat = Env.chatText(game)
            assert.equals(ns.L.LINK_OK:format("Arthas", "S1:Wow"), chat[1])
            assert.equals(ns.L.LINK_LEVEL_WARNING:format(5, 1), chat[2])
        end)

        it("linkPlayer redraws the objective tracker block once, and a refused link does not", function()
            local refreshed = 0
            ns.TrackerBlock = { refresh = function() refreshed = refreshed + 1 end }
            assert.is_false(Link.linkPlayer("NOPE:Slot"))
            assert.equals(0, refreshed)
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.equals(1, refreshed)
        end)

        it("linkPlayer says how many seed quests the character has already completed, when the API exists", function()
            local function quest(id) return ns.Ids.locationId(ns.Ids.LocCat.QUEST, id) end
            _G.WoWForeverAP_Inbox = Env.inbox({ locations = { [quest(10)] = true, [quest(11)] = true } })
            _G.C_QuestLog = { IsQuestFlaggedCompleted = function(id) return id == 10 end }
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.equals(ns.L.LINK_QUESTS_DONE:format(1), Env.chatText(game)[3])
        end)

        it("linkPlayer stays silent about quests when none is completed or the API is missing", function()
            local function quest(id) return ns.Ids.locationId(ns.Ids.LocCat.QUEST, id) end
            _G.WoWForeverAP_Inbox = Env.inbox({ locations = { [quest(10)] = true } })
            _G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end }
            assert.is_true(Link.linkPlayer("S1:Wow"))
            Link.unlink(db, game.guid)
            _G.C_QuestLog = nil
            assert.is_true(Link.linkPlayer("S1:Wow"))
            for _, line in ipairs(Env.chatText(game)) do
                assert.is_nil(line:find("already completed", 1, true))
            end
        end)

        it("linkPlayer stores the reputation, honorable kills and battleground baselines of the character", function()
            local standing = ns.Ids.locationId(ns.Ids.LocCat.REPUTATION, 726)
            _G.WoWForeverAP_Inbox = Env.inbox({ locations = { [standing] = true } })
            _G.C_Reputation = { GetFactionDataByID = function() return { reaction = 6 } end }
            _G.GetPVPLifetimeStats = function() return 321, 0 end
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.same({ rep = { [72] = 6 }, hk = 321, bgWins = {} }, db.characters[game.guid].baselines)
        end)

        it("linkPlayer stores the seed recipes the character already knows as the recipe baseline", function()
            local function recipe(id) return ns.Ids.locationId(ns.Ids.LocCat.RECIPE, id) end
            _G.WoWForeverAP_Inbox = Env.inbox({ locations = { [recipe(2333)] = true, [recipe(2329)] = true } })
            _G.C_SpellBook = { IsSpellKnown = function(spellId) return spellId == 2329 or spellId == 7183 end }
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.same({ [2329] = true }, db.characters[game.guid].baselines.recipes)
        end)

        it("linkPlayer stores no recipe baseline when no API answers or the seed has no recipes", function()
            local function recipe(id) return ns.Ids.locationId(ns.Ids.LocCat.RECIPE, id) end
            _G.WoWForeverAP_Inbox = Env.inbox({ locations = { [recipe(2333)] = true } })
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.is_nil(db.characters[game.guid].baselines.recipes)
            Link.unlink(db, game.guid)
            _G.WoWForeverAP_Inbox = slotInbox()
            _G.C_SpellBook = { IsSpellKnown = function() return true end }
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.is_nil(db.characters[game.guid].baselines.recipes)
        end)

        it("linkPlayer still links when the reputation and PvP APIs are missing", function()
            local standing = ns.Ids.locationId(ns.Ids.LocCat.REPUTATION, 726)
            _G.WoWForeverAP_Inbox = Env.inbox({ locations = { [standing] = true } })
            assert.is_true(Link.linkPlayer("S1:Wow"))
            assert.same({ rep = { [72] = false }, bgWins = {} }, db.characters[game.guid].baselines)
        end)

        it("linkPlayer reports a refusal in chat", function()
            ns.DB.touchCharacter(db, game.guid, "Arthas", "Horde", "PALADIN")
            assert.is_false(Link.linkPlayer("S1:Wow"))
            assert.equals(ns.L.LINK_FACTION_MISMATCH:format("Horde", "alliance"), Env.chatText(game)[1])
            assert.is_nil(db.characters[game.guid].slotKey)
        end)

        it("shows the link popup at login for one slot and stays quiet after never-ask", function()
            Link.promptIfNeeded()
            assert.equals(1, #game.popups)
            assert.equals("WOWFOREVERAP_LINK", game.popups[1].which)
            assert.equals("Arthas", game.popups[1].arg1)
            assert.equals("S1:Wow", game.popups[1].arg2)
            assert.same({ slotKey = "S1:Wow" }, game.popups[1].data)
            local dialog = StaticPopupDialogs["WOWFOREVERAP_LINK"]
            dialog.OnAlt()
            Link.promptIfNeeded()
            assert.equals(1, #game.popups)
        end)

        it("accepting the popup links the character", function()
            StaticPopupDialogs["WOWFOREVERAP_LINK"].OnAccept(nil, { slotKey = "S1:Wow" })
            assert.equals("S1:Wow", db.characters[game.guid].slotKey)
            assert.equals(5, db.characters[game.guid].linkedLevel)
        end)

        it("tells the player to choose when several slots exist", function()
            WoWForeverAP_Inbox.slots["S2:Other"] = {}
            Link.promptIfNeeded()
            assert.equals(0, #game.popups)
            assert.equals(ns.L.LINK_HINT, Env.chatText(game)[1])
        end)

        it("localises the popup buttons", function()
            assert.equals(ns.locales.enUS.LINK_YES, StaticPopupDialogs["WOWFOREVERAP_LINK"].button1)
            assert.equals(ns.locales.enUS.LINK_NEVER, StaticPopupDialogs["WOWFOREVERAP_LINK"].button3)
        end)
    end)
end)
