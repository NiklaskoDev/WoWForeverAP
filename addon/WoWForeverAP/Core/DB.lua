-- SavedVariables WoWForeverAP_DB: initialisation, migration, character records and the outbox.
-- Pure: every function takes the db table, so the specs run without the game.
local _, ns = ...

local DB = {}
ns.DB = DB

local KIND_CHECK = "check"

--- Account-wide UI options: every key has a default that fills in when it is missing.
DB.UI_DEFAULTS = { mapOverlay = true, zoneWarnings = true, trackerBlock = true, trackerBlockCollapsed = false }

local function ensureTables(db)
    db.characters = db.characters or {}
    db.slots = db.slots or {}
    db.ui = type(db.ui) == "table" and db.ui or {}
    for key, default in pairs(DB.UI_DEFAULTS) do
        if type(db.ui[key]) ~= "boolean" then
            db.ui[key] = default
        end
    end
end

--- Upgrades `db` to the current schema in place. Safe to run repeatedly.
--- Returns true, or false plus a locale key when the data comes from a newer addon version.
function DB.migrate(db)
    local schema = db.schema or ns.SCHEMA
    if schema > ns.SCHEMA then
        return false, "DB_NEWER"
    end
    -- Schema 1 is the first version: later versions add their upgrade steps here, in order.
    db.schema = ns.SCHEMA
    ensureTables(db)
    return true
end

--- Returns (db, errorKey). `existing` is the loaded SavedVariable, nil on the first run.
function DB.init(existing)
    local db = existing or {}
    local ok, errorKey = DB.migrate(db)
    if not ok then
        return nil, errorKey
    end
    return db
end

--- Creates or refreshes the record of the character with `guid`; the name can change.
function DB.touchCharacter(db, guid, name, faction, classFile)
    local character = db.characters[guid] or {}
    db.characters[guid] = character
    character.name = name
    character.faction = faction
    character.classFile = classFile
    return character
end

local function slotTable(db, slotKey)
    local slot = db.slots[slotKey] or {}
    db.slots[slotKey] = slot
    slot.outbox = slot.outbox or {}
    return slot
end

function DB.hasCheck(db, slotKey, locationId)
    local slot = db.slots[slotKey]
    for _, entry in ipairs(slot and slot.outbox or {}) do
        if entry.kind == KIND_CHECK and entry.id == locationId then
            return true
        end
    end
    return false
end

--- Appends a check to the slot's outbox. Returns false (and changes nothing) when it is already there.
function DB.addCheck(db, slotKey, locationId, guid, now)
    if DB.hasCheck(db, slotKey, locationId) then
        return false
    end
    local outbox = slotTable(db, slotKey).outbox
    outbox[#outbox + 1] = { kind = KIND_CHECK, id = locationId, char = guid, t = now }
    return true
end

--- Drops outbox checks the server already knows (`checked` maps location id to true). Returns how many.
function DB.prune(db, slotKey, checked)
    local slot = db.slots[slotKey]
    if not slot or not slot.outbox then
        return 0
    end
    local kept, removed = {}, 0
    for _, entry in ipairs(slot.outbox) do
        if entry.kind == KIND_CHECK and checked[entry.id] then
            removed = removed + 1
        else
            kept[#kept + 1] = entry
        end
    end
    slot.outbox = kept
    return removed
end

--- The location ids waiting in the slot's outbox, as a set (id to true).
function DB.outboxIds(db, slotKey)
    local ids = {}
    local slot = db.slots[slotKey]
    for _, entry in ipairs(slot and slot.outbox or {}) do
        if entry.kind == KIND_CHECK then
            ids[entry.id] = true
        end
    end
    return ids
end

--- Number of outbox checks the server has not confirmed yet.
function DB.unsyncedCount(db, slotKey, checked)
    local slot = db.slots[slotKey]
    local count = 0
    for _, entry in ipairs(slot and slot.outbox or {}) do
        if entry.kind == KIND_CHECK and not (checked and checked[entry.id]) then
            count = count + 1
        end
    end
    return count
end

--- Records that a linked character reached the goal. Returns false when the slot already has it.
function DB.setGoal(db, slotKey, guid, now)
    local slot = slotTable(db, slotKey)
    if slot.goal then
        return false
    end
    slot.goal = { char = guid, t = now }
    return true
end

--- Remembers that the slot's profession-goal notice was shown. Returns false when it already was (the notice
--- comes once per slot; the client, not this flag, decides whether the goal is reached).
function DB.markProfessionGoalNotified(db, slotKey)
    local slot = slotTable(db, slotKey)
    if slot.profGoalNotified then
        return false
    end
    slot.profGoalNotified = true
    return true
end

-- True when `key` is the key of a trap in the generated data.
local function isKnownTrapKey(key)
    for _, trap in pairs(ns.Data.traps) do
        if trap.key == key then
            return true
        end
    end
    return false
end

--- The slot's trap state `{ cursor, active }`, created or repaired when missing or damaged: `cursor` is how many
--- inbox items were already scanned for traps, `active[trapKey]` holds `remaining` seconds of play and, for traps
--- that end at a level, `levels` left. Entries of unknown traps or without time left are dropped.
function DB.trapState(db, slotKey)
    local slot = slotTable(db, slotKey)
    if type(slot.traps) ~= "table" then
        slot.traps = { cursor = 0, active = {} }
    end
    local state = slot.traps
    if type(state.cursor) ~= "number" or state.cursor < 0 or state.cursor % 1 ~= 0 then
        state.cursor = 0
    end
    if type(state.active) ~= "table" then
        state.active = {}
    end
    for key, entry in pairs(state.active) do
        if not isKnownTrapKey(key) or type(entry) ~= "table" or type(entry.remaining) ~= "number"
            or entry.remaining <= 0 then
            state.active[key] = nil -- clearing a field while traversing is allowed
        elseif type(entry.levels) ~= "number" or entry.levels <= 0 then
            entry.levels = nil
        end
    end
    return state
end

--- Care Packages the slot has used (honor-system counter); 0 when none was recorded.
function DB.carePackagesUsed(db, slotKey)
    local slot = db.slots[slotKey]
    local count = slot and slot.carePackagesUsed
    return type(count) == "number" and count > 0 and count or 0
end

--- Counts one more used Care Package for the slot and returns the new total.
function DB.addCarePackageUse(db, slotKey)
    local slot = slotTable(db, slotKey)
    slot.carePackagesUsed = DB.carePackagesUsed(db, slotKey) + 1
    return slot.carePackagesUsed
end
