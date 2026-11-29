local Env = require("helpers.addon_env")
local Linked = require("helpers.linked")

describe("Recipes", function()
    local ns, game, db, character

    local AGILITY, STRENGTH, MANA = 2333, 2329, 2331 -- spells of the seed
    local NOT_IN_SEED = 7183

    local function recipeId(spellId) return ns.Ids.locationId(ns.Ids.LocCat.RECIPE, spellId) end

    local function seed()
        local Ids = Env.new().Ids
        local ids = {}
        for _, spellId in ipairs({ AGILITY, STRENGTH, MANA }) do
            ids[#ids + 1] = Ids.locationId(Ids.LocCat.RECIPE, spellId)
        end
        return ids
    end

    local function slotOf() return ns.Inbox.slot(ns.Inbox.current(), "S1:Wow") end

    --- The spell book knows exactly these spells.
    local function spellBookKnows(known)
        _G.C_SpellBook = { IsSpellKnown = function(spellId) return known[spellId] == true end }
    end

    local function outbox() return Linked.outbox(db) end

    before_each(function()
        ns, game, db, character = Linked.new(seed(), { recipes = { [STRENGTH] = true } })
    end)

    describe("location ids", function()
        it("builds the location id of category 9 from the spell id", function()
            assert.equals(ns.Ids.BASE + 9 * ns.Ids.CATEGORY_SIZE + 2333, ns.Recipes.locationId(2333))
        end)

        it("answers nil for a spell id the scheme cannot hold", function()
            assert.is_nil(ns.Recipes.locationId(-1))
            assert.is_nil(ns.Recipes.locationId(ns.Ids.CATEGORY_SIZE))
        end)

        it("lists the recipe spells of the seed, ascending, and ignores other categories", function()
            local slot = { locations = { [recipeId(MANA)] = true, [recipeId(AGILITY)] = true,
                                         [ns.Ids.locationId(ns.Ids.LocCat.LEVEL, 5)] = true, [12] = true } }
            assert.same({ MANA, AGILITY }, ns.Recipes.seedSpellIds(slot))
            assert.same({}, ns.Recipes.seedSpellIds({}))
        end)
    end)

    describe("known", function()
        it("is true when the spell book knows the spell", function()
            spellBookKnows({ [AGILITY] = true })
            assert.is_true(ns.Recipes.known(AGILITY))
        end)

        it("is false when an API answers and nobody says the recipe is known", function()
            spellBookKnows({})
            assert.is_false(ns.Recipes.known(AGILITY))
        end)

        it("asks the trade skill API too: its learned flag counts, with or without the spell book", function()
            _G.C_TradeSkillUI = { GetRecipeInfo = function(spellId) return { learned = spellId == AGILITY } end }
            assert.is_true(ns.Recipes.known(AGILITY))
            assert.is_false(ns.Recipes.known(MANA))
            spellBookKnows({})
            assert.is_true(ns.Recipes.known(AGILITY)) -- the spell book says no, the trade skill API yes
        end)

        it("is nil when no API exists, when one fails or when it answers something else", function()
            assert.is_nil(ns.Recipes.known(AGILITY))
            _G.C_SpellBook = { IsSpellKnown = function() error("restricted") end }
            _G.C_TradeSkillUI = { GetRecipeInfo = function() return { learned = "yes" } end }
            assert.is_nil(ns.Recipes.known(AGILITY))
            _G.C_TradeSkillUI = { GetRecipeInfo = function() return nil end }
            assert.is_nil(ns.Recipes.known(AGILITY))
        end)
    end)

    describe("baseline", function()
        it("holds the seed recipes the character knows at the link", function()
            spellBookKnows({ [AGILITY] = true, [NOT_IN_SEED] = true })
            assert.same({ [AGILITY] = true }, ns.Recipes.baseline(slotOf()))
        end)

        it("is an empty table when the API answers and the character knows none", function()
            spellBookKnows({})
            assert.same({}, ns.Recipes.baseline(slotOf()))
        end)

        it("is nil when no API answers, and for a seed without recipe checks", function()
            assert.is_nil(ns.Recipes.baseline(slotOf()))
            spellBookKnows({ [AGILITY] = true })
            assert.is_nil(ns.Recipes.baseline({ locations = {} }))
        end)
    end)

    describe("learning events", function()
        it("records a seed recipe once", function()
            ns.Events.dispatch("NEW_RECIPE_LEARNED", AGILITY, 1, nil)
            ns.Events.dispatch("NEW_RECIPE_LEARNED", AGILITY, 1, nil)
            ns.Events.dispatch("LEARNED_SPELL_IN_SKILL_LINE", AGILITY, 3, false)
            assert.same({ recipeId(AGILITY) }, outbox())
            local recorded = 0
            for _, line in ipairs(Env.chatText(game)) do
                if line:find(ns.L.CHECK_RECORDED:format(""), 1, true) then
                    recorded = recorded + 1
                end
            end
            assert.equals(1, recorded)
        end)

        it("ignores a spell that is not in the seed and a recipe the character knew at the link", function()
            ns.Events.dispatch("NEW_RECIPE_LEARNED", NOT_IN_SEED, 1, nil)
            ns.Events.dispatch("LEARNED_SPELL_IN_SKILL_LINE", NOT_IN_SEED, 3, false)
            ns.Events.dispatch("NEW_RECIPE_LEARNED", STRENGTH, 1, nil) -- in the baseline
            ns.Events.dispatch("LEARNED_SPELL_IN_SKILL_LINE", STRENGTH, 3, false)
            assert.same({}, outbox())
        end)

        it("counts a recipe by its base recipe id when the event gives one", function()
            ns.Events.dispatch("NEW_RECIPE_LEARNED", 999999, 2, MANA)
            assert.same({ recipeId(MANA) }, outbox())
        end)

        it("counts events without any baseline: only the events can tell what is new", function()
            character.baselines = {}
            ns.Events.dispatch("NEW_RECIPE_LEARNED", STRENGTH, 1, nil)
            assert.same({ recipeId(STRENGTH) }, outbox())
        end)

        it("does nothing for a character that is not linked or an event without a spell", function()
            character.slotKey = nil
            ns.Events.dispatch("NEW_RECIPE_LEARNED", AGILITY, 1, nil)
            character.slotKey = "S1:Wow"
            ns.Events.dispatch("LEARNED_SPELL_IN_SKILL_LINE", nil, 3, false)
            assert.same({}, outbox())
        end)

        it("tells the player the check by its generated name when the client has no spell name", function()
            ns.Data.recipes[AGILITY] = { line = 171, name = "Elixir of Lesser Agility", at = 140 }
            ns.Events.dispatch("NEW_RECIPE_LEARNED", AGILITY, 1, nil)
            assert.equals(ns.L.CHECK_RECORDED:format("Learn Alchemy: Elixir of Lesser Agility"),
                Env.chatText(game)[1])
        end)
    end)

    describe("scan", function()
        it("does nothing without a baseline table", function()
            character.baselines = {}
            spellBookKnows({ [AGILITY] = true })
            ns.Recipes.scan()
            character.baselines = nil
            ns.Recipes.scan()
            assert.same({}, outbox())
        end)

        it("records the known seed recipes that are not in the baseline", function()
            spellBookKnows({ [AGILITY] = true, [STRENGTH] = true, [NOT_IN_SEED] = true })
            ns.Recipes.scan()
            assert.same({ recipeId(AGILITY) }, outbox())
            ns.Recipes.scan()
            assert.same({ recipeId(AGILITY) }, outbox()) -- once
        end)

        it("does nothing when no API says anything is known", function()
            ns.Recipes.scan()
            assert.same({}, outbox())
        end)

        it("does not ask about recipes the server has already checked", function()
            local asked = {}
            _G.C_SpellBook = { IsSpellKnown = function(spellId) asked[spellId] = true return true end }
            local slot = slotOf()
            slot.checked[recipeId(AGILITY)] = true
            ns.Recipes.scan()
            assert.is_nil(asked[AGILITY])
            assert.is_nil(asked[STRENGTH]) -- in the baseline
            assert.is_true(asked[MANA])
        end)

        it("runs on SKILL_LINES_CHANGED and TRADE_SKILL_LIST_UPDATE", function()
            spellBookKnows({ [AGILITY] = true })
            ns.Events.dispatch("SKILL_LINES_CHANGED")
            assert.same({ recipeId(AGILITY) }, outbox())
            spellBookKnows({ [AGILITY] = true, [MANA] = true })
            ns.Events.dispatch("TRADE_SKILL_LIST_UPDATE")
            assert.same({ recipeId(AGILITY), recipeId(MANA) }, outbox())
        end)
    end)

    describe("event registration", function()
        it("registers the two learning events and the two scans", function()
            local events = game.frames[1].events
            assert.is_true(events.NEW_RECIPE_LEARNED)
            assert.is_true(events.LEARNED_SPELL_IN_SKILL_LINE)
            assert.is_true(events.SKILL_LINES_CHANGED)
            assert.is_true(events.TRADE_SKILL_LIST_UPDATE)
        end)

        it("skips an event the client does not know and keeps the others", function()
            local events = game.frames[1].events
            events.NEW_RECIPE_LEARNED, events.TRADE_SKILL_LIST_UPDATE = nil, nil
            _G.C_EventUtils = { IsEventValid = function(event) return event ~= "NEW_RECIPE_LEARNED" end }
            assert.has_no.errors(function()
                assert(loadfile(Env.ADDON_DIR .. "Detect/Recipes.lua"))("WoWForeverAP", ns)
            end)
            assert.is_nil(events.NEW_RECIPE_LEARNED)
            assert.is_true(events.LEARNED_SPELL_IN_SKILL_LINE)
            assert.is_true(events.TRADE_SKILL_LIST_UPDATE)
        end)
    end)
end)
