-- Boss fights as the game reports them: which encounter ids fire, on which difficulty, with what group sizes, how
-- often they end in a kill, and which creature ids stood in the fight.
local _, ns = ...

local Store = ns.Store

local function plainNumber(value)
    return type(value) == "number" and not ns.isSecret(value) and value or nil
end

local function instanceId()
    return plainNumber((select(8, ns.tryCall(GetInstanceInfo))))
end

--- The record of an encounter and the entry of its difficulty; nil when an id is not a number.
local function encounterOf(encounterId, name, difficultyId)
    if not (plainNumber(encounterId) and plainNumber(difficultyId)) then
        return nil
    end
    local record = Store.record("encounters", encounterId)
    if not record then
        return nil
    end
    Store.set(record, "name", name)
    Store.set(record, "instance", instanceId())
    return record, Store.entry(record, "difficulties", difficultyId)
end

local function onStart(encounterId, name, difficultyId, groupSize)
    local _, difficulty = encounterOf(encounterId, name, difficultyId)
    if not difficulty then
        return nil
    end
    Store.add(difficulty, "starts")
    Store.addToSet(difficulty, "sizes", plainNumber(groupSize))
    return 1
end

local function storeCreatures(record, units)
    for _, unit in ipairs(type(units) == "table" and units or {}) do
        local creatureId = type(unit) == "table" and plainNumber(unit.creatureID)
        if creatureId then
            Store.addToSet(record, "creatures", creatureId)
        end
    end
end

local function onEnd(encounterId, name, difficultyId, groupSize, success, units)
    local record, difficulty = encounterOf(encounterId, name, difficultyId)
    if not difficulty then
        return nil
    end
    Store.add(difficulty, (success == 1 or success == true) and "kills" or "wipes")
    Store.addToSet(difficulty, "sizes", plainNumber(groupSize))
    storeCreatures(record, units)
    return 1
end

local function onBossKill(encounterId, name)
    local record = plainNumber(encounterId) and Store.record("encounters", encounterId)
    if not record then
        return nil
    end
    Store.set(record, "name", name)
    Store.add(record, "bossKills")
    return 1
end

ns.observe("encounters", "ENCOUNTER_START", onStart)
ns.observe("encounters", "ENCOUNTER_END", onEnd)
ns.observe("encounters", "BOSS_KILL", onBossKill)
