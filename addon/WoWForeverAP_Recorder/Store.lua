-- The recorder's database: one dataset per client locale inside the account-wide WoWForeverAP_RecorderDB, with hard
-- caps on every table so the SavedVariables file stays small. All writes go through here; a value the client marks
-- secret is never stored. Records carry no timestamps and no player data.
local _, ns = ...

local Store = {}
ns.Store = Store

Store.SCHEMA = 1
Store.LIMITS = {
    maps = 500, quests = 5000, questLines = 1000, encounters = 2000, instances = 500, journalInstances = 500,
    journalEncounters = 2000, areas = 4000, factions = 1000, professions = 100, trainerServices = 3000,
    recipeItems = 2000, recipes = 3000, battlegrounds = 100, lfgActivities = 1000,
}
Store.SET_LIMIT = 20 -- members of one nested set or map
Store.MOB_LEVEL_LIMIT = 70 -- mobLevels holds one entry per character level
Store.LIST_LIMIT = 50
Store.RING_LIMIT = 20
Store.TEXT_LIMIT = 160
Store.STRING_KEYS = { trainerServices = true } -- a service has no id: its key is "<name>|<rank text>"
-- These lists are word for word the ones in addon/spec/fixtures/recorder_schema.lua (a spec compares them).
Store.FIELDS = {
    maps = { "name", "type", "parent", "city", "min", "max", "pvp", "starts", "entrances", "mobLevels", "build" },
    quests = {
        "title", "level", "minOffered", "minTurnedIn", "giverMap", "giverNpc", "giverObject", "giverItem", "startMap",
        "line", "turnInMap", "turnInNpc", "progressMaps", "factions", "classes", "races", "repeatable", "frequency",
        "group", "tag", "prereq", "offers", "turnIns", "build",
    },
    questLines = { "name", "quests", "build" },
    encounters = { "name", "instance", "journal", "difficulties", "creatures", "bossKills", "build" },
    instances = {
        "name", "type", "maxPlayers", "difficulties", "minLevel", "entrances", "journal", "lfgDungeon", "build",
    },
    journalInstances = { "name", "instance", "areaMap", "raid", "build" },
    journalEncounters = { "name", "encounter", "journalInstance", "instance", "build" },
    areas = { "name", "maps", "build" },
    factions = { "name", "header", "child", "sides", "gainMaps", "reached", "build" },
    professions = { "name", "primary", "parent", "maxSkills", "build" },
    trainerServices = { "spell", "item", "skill", "reqSkill", "reqLevel", "rank", "trainers", "factions", "build" },
    recipeItems = {
        "name", "spell", "taught", "price", "limited", "vendors", "dropMaps", "dropInstances", "factions", "build",
    },
    recipes = { "name", "skillLine", "sourceType", "sourceText", "learned", "learnedAtSkill", "build" },
    battlegrounds = { "name", "map", "maxPlayers", "levelUp", "minEnterable", "maxNotEnterable", "build" },
    lfgActivities = {
        "name", "category", "map", "difficulty", "minLevel", "minSuggested", "maxSuggested", "maxPlayers", "available",
        "build",
    },
}

local STATUSES = { ok = true, empty = true, missing = true, error = true, partial = true }
local UNKNOWN_LOCALE = "unknown"

Store.blocked = nil -- nil, "schema" (a file of another layout) or "too-large" (the client refused the file)
Store.db = nil

local fieldSets = {}
for tableName, fields in pairs(Store.FIELDS) do
    local set = {}
    for _, field in ipairs(fields) do
        set[field] = true
    end
    fieldSets[tableName] = set
end

local owner = setmetatable({}, { __mode = "k" }) -- record -> name of its table
local sizes = setmetatable({}, { __mode = "k" }) -- dataset -> { [table name] = number of keys }

local function isPlain(value)
    return value ~= nil and not ns.isSecret(value)
end

--- Cuts a string to TEXT_LIMIT bytes without ending inside a UTF-8 sequence.
local function cutText(text)
    local cut = Store.TEXT_LIMIT
    if #text <= cut then
        return text
    end
    while cut > 0 do
        local next = text:byte(cut + 1)
        if next and next >= 0x80 and next < 0xC0 then
            cut = cut - 1
        else
            break
        end
    end
    return text:sub(1, cut)
end

local function checkField(record, field)
    local tableName = owner[record]
    if tableName and not fieldSets[tableName][field] then
        error(("recorder: '%s' is not a field of %s"):format(tostring(field), tableName), 3)
    end
end

--- The saved variable table to keep: a new one, the one the file held, or nil when this addon must not write
--- (another layout, or the client refused the file as too large).
function Store.init(saved)
    if Store.blocked == "too-large" then
        return nil
    end
    local db
    if type(saved) ~= "table" then
        db = { schema = Store.SCHEMA, locales = {} }
    elseif saved.schema == Store.SCHEMA and type(saved.locales) == "table" then
        db = saved
    else
        Store.blocked = "schema"
        return nil
    end
    Store.db = db
    return db
end

function Store.blockTooLarge()
    Store.blocked = "too-large"
    Store.db = nil
end

local prepared = setmetatable({}, { __mode = "k" }) -- datasets already checked for missing tables this session

--- Adds the tables a dataset must have; a file written by an older build of this addon may lack some.
local function prepare(dataset)
    for _, name in ipairs({ "builds", "sources", "dropped", "recentTurnIns" }) do
        if type(dataset[name]) ~= "table" then
            dataset[name] = {}
        end
    end
    for tableName in pairs(Store.FIELDS) do
        if type(dataset[tableName]) ~= "table" then
            dataset[tableName] = {}
        end
    end
    prepared[dataset] = true
end

--- The dataset of the client's locale, created on first use. Nil while writing is blocked or before init.
function Store.dataset()
    if Store.blocked or not Store.db then
        return nil
    end
    local locale = ns.tryCall(GetLocale)
    locale = type(locale) == "string" and locale ~= "" and locale or UNKNOWN_LOCALE
    local dataset = Store.db.locales[locale]
    if type(dataset) ~= "table" then
        dataset = {}
        Store.db.locales[locale] = dataset
    end
    if not prepared[dataset] then
        prepare(dataset)
    end
    return dataset
end

--- The client's build number, or nil.
function Store.build()
    local _, build = ns.tryCall(GetBuildInfo)
    return tonumber(build)
end

--- Notes the running build (version, interface number, first and last time seen).
function Store.noteBuild()
    local dataset, build = Store.dataset(), Store.build()
    if not (dataset and build) then
        return
    end
    local version, _, _, toc = ns.tryCall(GetBuildInfo)
    local entry = dataset.builds[build] or { first = time() }
    entry.version, entry.toc, entry.last = version, toc, time()
    dataset.builds[build] = entry
end

local function tableSize(dataset, tableName)
    local known = sizes[dataset] or {}
    sizes[dataset] = known
    if not known[tableName] then
        local count = 0
        for _ in pairs(dataset[tableName]) do
            count = count + 1
        end
        known[tableName] = count
    end
    return known[tableName]
end

--- The record of `key` in `tableName`, created when new. Nil for a bad key, when the table is full (the refusal is
--- counted in `dropped`), or without a dataset. An existing record is always returned, so it keeps updating.
function Store.record(tableName, key)
    local dataset = Store.dataset()
    local keyType = type(key)
    if not dataset or not Store.LIMITS[tableName] or ns.isSecret(key) then
        return nil
    end
    local isIdKey = keyType == "number" and key == math.floor(key)
    if not (isIdKey or (keyType == "string" and Store.STRING_KEYS[tableName])) then
        return nil
    end
    local records = dataset[tableName]
    local record = records[key]
    if not record then
        if tableSize(dataset, tableName) >= Store.LIMITS[tableName] then
            dataset.dropped[tableName] = (dataset.dropped[tableName] or 0) + 1
            return nil
        end
        record = {}
        records[key] = record
        sizes[dataset][tableName] = sizes[dataset][tableName] + 1
    end
    owner[record] = tableName
    record.build = Store.build()
    return record
end

--- Sets a scalar field. Nil, secret and non-scalar values are ignored; text is cut. A field the record's table does
--- not have is a programming error and raises.
function Store.set(record, field, value)
    checkField(record, field)
    local kind = type(value)
    if not isPlain(value) or (kind ~= "number" and kind ~= "string" and kind ~= "boolean") then
        return
    end
    record[field] = kind == "string" and cutText(value) or value
end

--- The nested set or map `record[field]`, created empty on first use.
function Store.ensure(record, field)
    checkField(record, field)
    if type(record[field]) ~= "table" then
        record[field] = {}
    end
    return record[field]
end

local function memberLimit(field)
    return field == "mobLevels" and Store.MOB_LEVEL_LIMIT or Store.SET_LIMIT
end

local function hasRoom(nested, member, limit)
    if nested[member] ~= nil then
        return true
    end
    local count = 0
    for _ in pairs(nested) do
        count = count + 1
        if count >= limit then
            return false
        end
    end
    return true
end

--- Sets `record[field][member] = value or true`. Secrets and a new member beyond the set limit are ignored.
function Store.addToSet(record, field, member, value)
    if not isPlain(member) or (value ~= nil and not isPlain(value)) then
        return
    end
    local nested = Store.ensure(record, field)
    if hasRoom(nested, member, memberLimit(field)) then
        nested[member] = value == nil and true or value
    end
end

--- The table kept for `member` in the map `record[field]` (created empty), or nil beyond the set limit. Used for
--- difficulties, whose members are small tables.
function Store.entry(record, field, member)
    if not isPlain(member) then
        return nil
    end
    local nested = Store.ensure(record, field)
    if not hasRoom(nested, member, memberLimit(field)) then
        return nil
    end
    if type(nested[member]) ~= "table" then
        nested[member] = {}
    end
    return nested[member]
end

local function isNumber(value)
    return type(value) == "number" and isPlain(value)
end

--- Keeps the smallest number seen in `record[field]`.
function Store.lowest(record, field, n)
    checkField(record, field)
    if isNumber(n) and (record[field] == nil or n < record[field]) then
        record[field] = n
    end
end

--- Keeps the smallest number seen for `member` in the map `record[field]`, within the set limits.
function Store.lowestAt(record, field, member, n)
    if not (isNumber(n) and isPlain(member)) then
        return
    end
    local nested = Store.ensure(record, field)
    if hasRoom(nested, member, memberLimit(field)) and (nested[member] == nil or n < nested[member]) then
        nested[member] = n
    end
end

--- Keeps the largest number seen in `record[field]`.
function Store.highest(record, field, n)
    checkField(record, field)
    if isNumber(n) and (record[field] == nil or n > record[field]) then
        record[field] = n
    end
end

--- Adds `n` (default 1) to the number in `record[field]`. Also works on a nested entry from Store.entry.
function Store.add(record, field, n)
    if owner[record] then
        checkField(record, field)
    end
    n = n == nil and 1 or n
    if isNumber(n) then
        record[field] = (record[field] or 0) + n
    end
end

--- Counts one more sighting of `member` in the map `record[field]`, within the set limits.
function Store.addCount(record, field, member)
    if not isPlain(member) then
        return
    end
    local nested = Store.ensure(record, field)
    if hasRoom(nested, member, memberLimit(field)) then
        nested[member] = (nested[member] or 0) + 1
    end
end

--- Stores a list of numbers, cut to LIST_LIMIT; anything else in the list is skipped.
function Store.setList(record, field, list)
    checkField(record, field)
    if type(list) ~= "table" then
        return
    end
    local numbers = {}
    for _, value in ipairs(list) do
        if isNumber(value) and #numbers < Store.LIST_LIMIT then
            numbers[#numbers + 1] = value
        end
    end
    record[field] = numbers
end

--- Replaces the status of a snapshot source: "ok", "empty", "missing", "error" or "partial".
function Store.source(name, status, count, err)
    local dataset = Store.dataset()
    if not dataset or not STATUSES[status] then
        return
    end
    dataset.sources[name] = {
        status = status, count = count, build = Store.build(), at = time(),
        error = err ~= nil and cutText(tostring(err)) or nil,
    }
end

--- Records what an observation handler or window job stored: `n` facts, or an error. "ok" wins over every later
--- "empty" or "error", so one quiet moment or one failure never hides that the source works.
function Store.noteObservation(name, n, err)
    local dataset = Store.dataset()
    if not dataset then
        return
    end
    local entry = dataset.sources[name]
    if not entry then
        entry = {}
        dataset.sources[name] = entry
    end
    if err ~= nil then
        entry.error = cutText(tostring(err))
    end
    if isNumber(n) and n > 0 then
        entry.status, entry.count = "ok", (entry.count or 0) + n
        entry.build, entry.at = Store.build(), time()
    elseif entry.status ~= "ok" then
        entry.status = (err ~= nil or entry.status == "error") and "error" or "empty"
        entry.count = entry.count or 0
        entry.build, entry.at = Store.build(), time()
    end
end

--- Marks a source whose events or APIs the client does not have, unless it already worked.
function Store.noteMissing(name)
    local dataset = Store.dataset()
    local entry = dataset and dataset.sources[name]
    if dataset and not (entry and entry.status == "ok") then
        Store.source(name, "missing")
    end
end

--- True unless the source finished "ok" on the running build.
function Store.needsRun(name)
    local dataset = Store.dataset()
    if not dataset then
        return false
    end
    local entry = dataset.sources[name]
    return not (entry and entry.status == "ok" and entry.build == Store.build())
end

function Store.clearSource(name)
    local dataset = Store.dataset()
    if dataset then
        dataset.sources[name] = nil
    end
end

--- Remembers a turned-in quest id (newest last, at most RING_LIMIT); a repeated id moves to the end.
function Store.pushRecent(id)
    local dataset = Store.dataset()
    if not (dataset and isNumber(id)) then
        return
    end
    local ring = dataset.recentTurnIns
    for index = #ring, 1, -1 do
        if ring[index] == id then
            table.remove(ring, index)
        end
    end
    ring[#ring + 1] = id
    while #ring > Store.RING_LIMIT do
        table.remove(ring, 1)
    end
end

--- The remembered turn-ins, newest last.
function Store.recent()
    local dataset = Store.dataset()
    return dataset and dataset.recentTurnIns or {}
end
