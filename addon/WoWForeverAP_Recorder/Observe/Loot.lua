-- Where recipe items drop: the recipe items in a loot window are noted at LOOT_READY and recorded at LOOT_OPENED
-- with the map, or the instance when the player is inside one. The creature that dropped them is not known to the
-- API the recorder uses, so only the place is stored. Loot from an item (a bag opened) says nothing about a place.
local _, ns = ...

local Store = ns.Store

local FALLBACK_RECIPE_CLASS = 9
local collected = {} -- { itemId, name } of the recipe items in the loot window that is open

local function recipeClass()
    return type(Enum) == "table" and type(Enum.ItemClass) == "table" and Enum.ItemClass.Recipe or FALLBACK_RECIPE_CLASS
end

local function onReady()
    collected = {}
    if not Store.dataset() then
        return nil
    end
    for slot = 1, ns.tryCall(GetNumLootItems) or 0 do
        local link = ns.tryCall(GetLootSlotLink, slot)
        local itemId = type(link) == "string" and not ns.isSecret(link) and tonumber(link:match("item:(%d+)"))
        if itemId and select(6, ns.call(C_Item, "GetItemInfoInstant", itemId)) == recipeClass() then
            collected[#collected + 1] = { itemId = itemId, name = link:match("%[(.-)%]") }
        end
    end
    return nil
end

local function onOpened(_, isFromItem)
    local items = collected
    collected = {}
    if isFromItem == true or not Store.dataset() then
        return nil
    end
    local inInstance = ns.tryCall(IsInInstance) == true
    local instanceId = inInstance and select(8, ns.tryCall(GetInstanceInfo)) or nil
    local uiMapId = ns.currentMap()
    local stored = 0
    for _, item in ipairs(items) do
        local record = Store.record("recipeItems", item.itemId)
        if record then
            Store.set(record, "name", item.name)
            if inInstance then
                Store.addToSet(record, "dropInstances", instanceId)
            else
                Store.addToSet(record, "dropMaps", uiMapId)
            end
            stored = stored + 1
        end
    end
    return stored
end

ns.observe("loot", "LOOT_READY", onReady)
ns.observe("loot", "LOOT_OPENED", onOpened)
