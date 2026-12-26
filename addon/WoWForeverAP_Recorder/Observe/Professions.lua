-- Profession evidence read while the player has a window open: trainer services (with the skill and level they
-- need), recipe items on sale, and the recipe window. Every read is a front job of the Scheduler, one entry per
-- step, and only reads: no filter, search or tab of the player's window is touched. The trainer's list follows the
-- player's own filters, so a missing row proves nothing.
local _, ns = ...

local Store = ns.Store
local Scheduler = ns.Scheduler

local FALLBACK_TRADESKILLS_TRAINER, FALLBACK_RECIPE_CLASS = 2, 9
local FALLBACK_TOOLTIP_TYPES = { Item = 0, Spell = 1 }

local function plainNumber(value)
    return type(value) == "number" and not ns.isSecret(value) and value or nil
end

local function enumValue(group, name, fallback)
    return type(Enum) == "table" and type(Enum[group]) == "table" and Enum[group][name] or fallback
end

--- Where the player stands at a window: the npc behind unit "npc" and the current map.
local function windowContext()
    local kind, id = ns.unitNpc("npc")
    return kind == "npc" and id or nil, ns.currentMap()
end

--- A step function that reads item `cursor` of `count()` per step. `read(index)` returns the facts it stored; the
--- job ends when the list is shorter than the cursor (the window was closed) and reports the total to `source`.
local function windowJob(source, count, read, onStart)
    local cursor, total, context = 1, 0, nil
    return function()
        if not context then
            context = onStart and onStart() or {}
        end
        if cursor > count(context) then
            Store.noteObservation(source, total)
            return true
        end
        total = total + read(cursor, context)
        cursor = cursor + 1
        return false
    end
end

local function queue(source, step)
    Scheduler.add(source, step, function(err)
        Store.noteObservation(source, nil, err)
    end, true)
end

-- trainer -------------------------------------------------------------------------------------------------------

local function storeTooltip(record, index)
    local data = ns.call(C_TooltipInfo, "GetTrainerService", index)
    if type(data) ~= "table" then
        return
    end
    if data.type == enumValue("TooltipDataType", "Spell", FALLBACK_TOOLTIP_TYPES.Spell) then
        Store.set(record, "spell", data.id)
    elseif data.type == enumValue("TooltipDataType", "Item", FALLBACK_TOOLTIP_TYPES.Item) then
        Store.set(record, "item", data.id)
    end
end

local function readTrainerService(index, context)
    local name, _, _, reqLevel, subText = ns.tryCall(GetTrainerServiceInfo, index)
    if type(name) ~= "string" or ns.isSecret(name) then
        return 0
    end
    local record = Store.record("trainerServices", name .. "|" .. (type(subText) == "string" and subText or ""))
    if not record then
        return 0
    end
    local skill, rank, hasReq = ns.tryCall(GetTrainerServiceSkillReq, index)
    Store.set(record, "skill", skill)
    if hasReq then
        Store.set(record, "reqSkill", rank)
    end
    if plainNumber(reqLevel) and reqLevel > 0 then
        Store.set(record, "reqLevel", reqLevel)
    end
    Store.set(record, "rank", subText)
    storeTooltip(record, index)
    if context.npc and context.map then
        Store.addToSet(record, "trainers", context.npc, context.map)
    end
    Store.addToSet(record, "factions", ns.character().faction)
    return 1
end

local function onTrainer()
    if not Store.dataset() then
        return nil
    end
    local trainerType = ns.call(C_Trainer, "GetTrainerType")
    if trainerType ~= enumValue("TrainerType", "Tradeskills", FALLBACK_TRADESKILLS_TRAINER) then
        return nil
    end
    queue("trainer", windowJob("trainer", function() return ns.tryCall(GetNumTrainerServices) or 0 end,
        readTrainerService, function()
            local npc, map = windowContext()
            return { npc = npc, map = map }
        end))
end

-- vendor --------------------------------------------------------------------------------------------------------

local function readMerchantItem(index, context)
    local itemId = plainNumber(ns.tryCall(GetMerchantItemID, index))
    local itemClass = itemId and select(6, ns.call(C_Item, "GetItemInfoInstant", itemId))
    if itemClass ~= enumValue("ItemClass", "Recipe", FALLBACK_RECIPE_CLASS) then
        return 0
    end
    local record = Store.record("recipeItems", itemId)
    if not record then
        return 0
    end
    local info = ns.call(C_MerchantFrame, "GetItemInfo", index)
    info = type(info) == "table" and info or {}
    Store.set(record, "name", info.name)
    Store.set(record, "price", info.price)
    if plainNumber(info.numAvailable) then
        Store.set(record, "limited", info.numAvailable >= 0)
    end
    Store.set(record, "taught", plainNumber(info.spellID))
    Store.set(record, "spell", select(2, ns.call(C_Item, "GetItemSpell", itemId)))
    if context.npc and context.map then
        Store.addToSet(record, "vendors", context.npc, context.map)
    end
    Store.addToSet(record, "factions", ns.character().faction)
    return 1
end

local function onMerchant()
    if not Store.dataset() then
        return nil
    end
    queue("vendor", windowJob("vendor", function() return ns.tryCall(GetMerchantNumItems) or 0 end,
        readMerchantItem, function()
            local npc, map = windowContext()
            return { npc = npc, map = map }
        end))
end

-- recipe window -------------------------------------------------------------------------------------------------

local function recipeSkillLine(recipeId, fallback)
    local info = ns.call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipeId)
    return type(info) == "table" and info.professionID or fallback
end

local function readRecipe(index, context)
    local recipeId = context.ids[index]
    local info = plainNumber(recipeId) and ns.call(C_TradeSkillUI, "GetRecipeInfo", recipeId)
    local record = type(info) == "table" and Store.record("recipes", recipeId)
    if not record then
        return 0
    end
    Store.set(record, "name", info.name)
    Store.set(record, "sourceType", info.sourceType)
    Store.set(record, "skillLine", recipeSkillLine(recipeId, context.skillLine))
    if info.learned == true then
        Store.set(record, "learned", true)
    else
        Store.set(record, "sourceText", ns.call(C_TradeSkillUI, "GetRecipeSourceText", recipeId))
    end
    return 1
end

local function startRecipeRead()
    local ids = ns.call(C_TradeSkillUI, "GetFilteredRecipeIDs")
    local base = ns.call(C_TradeSkillUI, "GetBaseProfessionInfo")
    return { ids = type(ids) == "table" and ids or {}, skillLine = type(base) == "table" and base.professionID or nil }
end

local function onRecipeList()
    if not Store.dataset() then
        return nil
    end
    queue("recipes.window", windowJob("recipes.window", function(context) return #(context.ids or {}) end,
        readRecipe, startRecipeRead))
end

local function onRecipeLearned(recipeId)
    local record = plainNumber(recipeId) and Store.record("recipes", recipeId)
    if not record then
        return nil
    end
    local info = ns.call(C_TradeSkillUI, "GetProfessionInfoByRecipeID", recipeId)
    info = type(info) == "table" and info or {}
    Store.set(record, "learned", true)
    Store.set(record, "skillLine", info.professionID)
    Store.lowest(record, "learnedAtSkill", info.skillLevel)
    return 1
end

ns.observe("trainer", "TRAINER_SHOW", onTrainer)
ns.observe("trainer", "TRAINER_UPDATE", onTrainer)
ns.observe("vendor", "MERCHANT_SHOW", onMerchant)
ns.observe("vendor", "MERCHANT_UPDATE", onMerchant)
ns.observe("recipes.window", "TRADE_SKILL_LIST_UPDATE", onRecipeList)
ns.observe("recipes.learned", "NEW_RECIPE_LEARNED", onRecipeLearned)
ns.observe("professions", "SKILL_LINES_CHANGED", function() ns.Snapshot.add("professions") end)
