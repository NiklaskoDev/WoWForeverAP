-- Recipes: learning a recipe of the seed is a check, when it happens after the character was linked.
-- Events (12.1.5 API documentation): NEW_RECIPE_LEARNED(recipeID, recipeLevel, baseRecipeID) and
-- LEARNED_SPELL_IN_SKILL_LINE(spellID, skillLineIndex, isGuildPerkSpell). Whether Forever fires either for
-- recipes is not confirmed, so the two events are optional and a scan of what the character knows backs them up
-- (SKILL_LINES_CHANGED, TRADE_SKILL_LIST_UPDATE). "Known" is read through C_SpellBook.IsSpellKnown and
-- C_TradeSkillUI.GetRecipeInfo(spellID).learned; when neither answers, only events count.
-- `character.baselines.recipes` is the set of seed recipes the character knew at link time: those never count.
local _, ns = ...

local Recipes = {}
ns.Recipes = Recipes

--- Location id of a recipe spell, nil when the id does not fit the scheme.
function Recipes.locationId(spellId)
    local ok, locationId = pcall(ns.Ids.locationId, ns.Ids.LocCat.RECIPE, spellId)
    return ok and locationId or nil
end

--- Spell ids of the recipe locations in the slot's seed, ascending.
function Recipes.seedSpellIds(slot)
    local spellIds = {}
    for locationId in pairs(type(slot.locations) == "table" and slot.locations or {}) do
        local category, native = ns.Ids.tryDecode(locationId)
        if category == ns.Ids.LocCat.RECIPE then
            spellIds[#spellIds + 1] = native
        end
    end
    table.sort(spellIds)
    return spellIds
end

--- true or false as the spell book says, nil without an answer (`x and y or nil` would turn false into nil).
local function inSpellBook(spellId)
    local known = C_SpellBook and ns.tryCall(C_SpellBook.IsSpellKnown, spellId)
    if type(known) == "boolean" then
        return known
    end
end

local function learnedAccordingToTradeSkills(spellId)
    local info = C_TradeSkillUI and ns.tryCall(C_TradeSkillUI.GetRecipeInfo, spellId)
    if type(info) == "table" and type(info.learned) == "boolean" then
        return info.learned
    end
end

--- Whether the character knows the recipe: true when either API says so, false when one answers and none says so,
--- nil when no API answers (then nothing can be told about the recipe).
function Recipes.known(spellId)
    local book, tradeSkills = inSpellBook(spellId), learnedAccordingToTradeSkills(spellId)
    if book == true or tradeSkills == true then
        return true
    end
    if book == false or tradeSkills == false then
        return false
    end
    return nil
end

--- The link baseline: `{ [spellId] = true }` for the seed recipes the character knows now. nil when the seed has
--- no recipe checks or no API answered: only learning events count then.
function Recipes.baseline(slot)
    local baseline, answered = {}, false
    for _, spellId in ipairs(Recipes.seedSpellIds(slot)) do
        local known = Recipes.known(spellId)
        answered = answered or known ~= nil
        if known then
            baseline[spellId] = true
        end
    end
    return answered and baseline or nil
end

--- A recipe was learned: records its check when the seed has it and the character did not know it at the link.
function Recipes.onLearned(spellId)
    local character, _, slot = ns.Tracker.playerContext()
    local locationId = slot and type(spellId) == "number" and Recipes.locationId(spellId)
    if not locationId or not ns.Inbox.isLocationInSeed(slot, locationId) then
        return
    end
    local baseline = character.baselines and character.baselines.recipes
    if type(baseline) == "table" and baseline[spellId] then
        return
    end
    ns.Tracker.recordForPlayer(locationId)
end

--- Records the seed recipes the character knows now and did not know at the link. Does nothing without a
--- baseline table: a character linked while no API answered could not tell old recipes from new ones.
function Recipes.scan()
    local character, _, slot = ns.Tracker.playerContext()
    local baseline = slot and character.baselines and character.baselines.recipes
    if type(baseline) ~= "table" then
        return
    end
    for _, spellId in ipairs(Recipes.seedSpellIds(slot)) do
        local locationId = Recipes.locationId(spellId)
        if locationId and not baseline[spellId] and not ns.Inbox.isChecked(slot, locationId)
            and Recipes.known(spellId) == true then
            ns.Tracker.recordForPlayer(locationId)
        end
    end
end

local function onNewRecipeLearned(recipeId, _, baseRecipeId)
    Recipes.onLearned(recipeId)
    if baseRecipeId and baseRecipeId ~= recipeId then
        Recipes.onLearned(baseRecipeId)
    end
end

ns.Events.tryRegister("NEW_RECIPE_LEARNED", onNewRecipeLearned)
ns.Events.tryRegister("LEARNED_SPELL_IN_SKILL_LINE", function(spellId)
    Recipes.onLearned(spellId)
end)
ns.Events.tryRegister("SKILL_LINES_CHANGED", Recipes.scan)
ns.Events.tryRegister("TRADE_SKILL_LIST_UPDATE", Recipes.scan)
