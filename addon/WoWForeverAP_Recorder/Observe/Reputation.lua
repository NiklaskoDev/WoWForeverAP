-- Reputation evidence: where standing gains happen and the lowest character level at which each standing was
-- reached. The standing comes from the faction's data, not from the event's second argument, which is undocumented.
local _, ns = ...

local Store = ns.Store

local function onStandingChanged(factionId)
    local record = type(factionId) == "number" and Store.record("factions", factionId)
    if not record then
        return nil
    end
    Store.addCount(record, "gainMaps", ns.currentMap())
    local data = ns.call(C_Reputation, "GetFactionDataByID", factionId)
    if type(data) == "table" then
        Store.lowestAt(record, "reached", data.reaction, ns.character().level)
    end
    return 1
end

ns.observe("reputation", "FACTION_STANDING_CHANGED", onStandingChanged)
ns.observe("factionSides", "UPDATE_FACTION", function() ns.Snapshot.add("factionSides") end)
