-- Trap items (honor system): a trap that arrives shows a prompt, runs for a number of minutes of play (a level
-- trap also ends at the next level-up) and, while it runs, warns when the player breaks it. The addon never
-- blocks, cancels or automates anything: only read-only events, `IsMounted` and `GetTime` are used.
-- Events (checked against the 12.1.5 UI source, unconfirmed for the Forever client): PLAYER_MOUNT_DISPLAY_CHANGED,
-- UNIT_SPELLCAST_START(unitTarget, castGUID, spellID; spell 8690 is the hearthstone, as in Blizzard's own tutorial
-- code), TAXIMAP_OPENED, and C_Timer.NewTicker. A missing event only loses its warning; the prompt still works.
-- The pure functions take db, slotKey and slot, so the specs run without the game.
local _, ns = ...

local Traps = {}
ns.Traps = Traps

local SECONDS_PER_MINUTE = 60

--- Most copies of one trap that count: more copies add time up to this many copies' worth. Items arrive in a
--- batch at login, so without a cap a long absence could stack hours.
Traps.MAX_STACK = 3
Traps.TICK_SECONDS = 10
--- Spell ids of casting the hearthstone. Toys that teleport home use other spells and are covered by the prompt only.
Traps.HEARTHSTONE_SPELLS = { [8690] = true }

local function definitionByKey(key)
    for _, definition in pairs(ns.Data.traps) do
        if definition.key == key then
            return definition
        end
    end
end

-- The slot's stored trap state, repaired; nil when the slot never had a trap. Reading must not create the state:
-- a slot without traps keeps its SavedVariables as they were.
local function storedState(db, slotKey)
    local slot = db.slots[slotKey]
    if slot and slot.traps ~= nil then
        return ns.DB.trapState(db, slotKey)
    end
end

local function sortedActiveKeys(state)
    local keys = {}
    for key in pairs(state.active) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    return keys
end

--- The generated definition of a trap item id (`{ key, name, ends, minutes, release }`) and its native id; nil for
--- an id that is not a trap or whose trap this addon version does not know.
function Traps.definition(itemId)
    local category, native = ns.Ids.tryDecode(itemId)
    if category ~= ns.Ids.ItemCat.TRAP then
        return nil
    end
    return ns.Data.traps[native], native
end

--- Starts the trap or adds a copy to a running one. Returns "new", "extended" or "capped" (a copy that adds
--- nothing: time and levels are already at their maximum).
function Traps.activate(state, definition)
    local seconds = definition.minutes * SECONDS_PER_MINUTE
    local entry = state.active[definition.key]
    if not entry then
        state.active[definition.key] = { remaining = seconds, levels = definition.ends == "level" and 1 or nil }
        return "new"
    end
    local remaining = math.min(entry.remaining + seconds, Traps.MAX_STACK * seconds)
    local levels = entry.levels
    if definition.ends == "level" then
        levels = math.min((levels or 0) + 1, Traps.MAX_STACK)
    end
    local grew = remaining > entry.remaining or (levels or 0) > (entry.levels or 0)
    entry.remaining, entry.levels = remaining, levels
    return grew and "extended" or "capped"
end

-- The item id of an inbox entry that is a trap item (known to this addon version or not); nil for anything else.
local function trapItemId(item)
    local itemId = type(item) == "table" and item.id
    if ns.Ids.tryDecode(itemId) == ns.Ids.ItemCat.TRAP then
        return itemId
    end
end

--- Activates the traps among the inbox items that arrived since the last scan. Returns one result per trap item:
--- `{ def, itemId, result }` (result of `activate`) or `{ unknown = native }` for a trap this addon does not know.
--- An inbox shorter than the cursor was replaced: the cursor follows it and nothing is activated.
function Traps.scan(db, slotKey, slot)
    local state = storedState(db, slotKey)
    local items = ns.Inbox.items(slot)
    local results = {}
    local cursor = state and state.cursor or 0
    if #items < cursor then
        state.cursor = #items
        return results
    end
    local arrived = {}
    for index = cursor + 1, #items do
        local itemId = trapItemId(items[index])
        if itemId then
            arrived[#arrived + 1] = itemId
        end
    end
    if not state and #arrived == 0 then
        return results
    end
    state = state or ns.DB.trapState(db, slotKey)
    for _, itemId in ipairs(arrived) do
        local definition, native = Traps.definition(itemId)
        if definition then
            results[#results + 1] = { def = definition, itemId = itemId, result = Traps.activate(state, definition) }
        else
            results[#results + 1] = { unknown = native }
        end
    end
    state.cursor = #items
    return results
end

--- Called when a character links to the slot: it skips the traps the slot received before the link, so the first
--- scan only finds the ones that arrive afterwards. Trap state that already exists is kept as it is (running traps
--- keep running); a slot without any trap item in its inbox gets no state, so its SavedVariables stay untouched.
function Traps.startAtLink(db, slotKey, slot)
    if storedState(db, slotKey) then
        return
    end
    local items = ns.Inbox.items(slot)
    for _, item in ipairs(items) do
        if trapItemId(item) then
            ns.DB.trapState(db, slotKey).cursor = #items
            return
        end
    end
end

--- Counts `elapsedSeconds` of play off every active trap of the slot. Returns the definitions of the traps that
--- ended, sorted by key.
function Traps.tick(db, slotKey, elapsedSeconds)
    local state = storedState(db, slotKey)
    local ended = {}
    if not state or type(elapsedSeconds) ~= "number" or elapsedSeconds <= 0 then
        return ended
    end
    for _, key in ipairs(sortedActiveKeys(state)) do
        local entry = state.active[key]
        entry.remaining = entry.remaining - elapsedSeconds
        if entry.remaining <= 0 then
            state.active[key] = nil
            ended[#ended + 1] = definitionByKey(key)
        end
    end
    return ended
end

--- A level-up of the linked character: one level less for every active level trap. Returns the definitions of
--- the traps that ended, sorted by key.
function Traps.levelUp(db, slotKey)
    local state = storedState(db, slotKey)
    local ended = {}
    if not state then
        return ended
    end
    for _, key in ipairs(sortedActiveKeys(state)) do
        local entry = state.active[key]
        if entry.levels then
            entry.levels = entry.levels - 1
            if entry.levels <= 0 then
                state.active[key] = nil
                ended[#ended + 1] = definitionByKey(key)
            end
        end
    end
    return ended
end

function Traps.isActive(db, slotKey, key)
    local state = storedState(db, slotKey)
    return state ~= nil and state.active[key] ~= nil
end

--- One display line per active trap, sorted by key: the time left in minutes (rounded up).
function Traps.lines(db, slotKey)
    local state = storedState(db, slotKey)
    local lines = {}
    if not state then
        return lines
    end
    for _, key in ipairs(sortedActiveKeys(state)) do
        local definition = definitionByKey(key)
        local minutes = math.ceil(state.active[key].remaining / SECONDS_PER_MINUTE)
        local template = definition.ends == "level" and ns.L.TRAP_LINE_LEVEL or ns.L.TRAP_LINE_TIMER
        lines[#lines + 1] = template:format(ns.Names.trap(definition), minutes)
    end
    return lines
end

-- Event layer ------------------------------------------------------------------------------------------------

local function sayActive(db, slotKey)
    local lines = Traps.lines(db, slotKey)
    if #lines == 0 then
        return false
    end
    ns.Notify.say("TRAP_ACTIVE_HEADER")
    for _, line in ipairs(lines) do
        ns.Notify.print(line)
    end
    return true
end

local function announce(entry)
    if entry.unknown then
        ns.Notify.say("TRAP_UNKNOWN", entry.unknown)
        return
    end
    local name = ns.Names.trap(entry.def)
    if entry.result == "capped" then
        ns.Notify.say("TRAP_CAPPED", name)
    else
        ns.Notify.alert(ns.L.TRAP_ACTIVATED:format(name, ns.L["TRAP_RULE_" .. entry.def.key:upper()]))
    end
end

--- Login and /reload of a linked character: activates the traps that arrived and lists the ones running.
function Traps.refresh(_, slotKey, slot)
    for _, entry in ipairs(Traps.scan(ns.db, slotKey, slot)) do
        announce(entry)
    end
    sayActive(ns.db, slotKey)
end

--- `/wfap traps` and the like: prints the running traps, or says there are none.
function Traps.printActive(db, slotKey)
    if not sayActive(db, slotKey) then
        ns.Notify.say("TRAPS_NONE")
    end
end

local function announceEnded(ended)
    for _, definition in ipairs(ended) do
        ns.Notify.say("TRAP_ENDED", ns.Names.trap(definition))
    end
    if #ended > 0 then
        ns.Panel.refresh()
        if ns.TrackerBlock then
            ns.TrackerBlock.refresh()
        end
    end
end

--- PLAYER_LEVEL_UP of a linked character.
function Traps.onLevelUp(slotKey)
    announceEnded(Traps.levelUp(ns.db, slotKey))
end

local lastTick

--- Ticker callback. Counts the play time since the previous tick (the first tick only stores the time) against the
--- traps of the logged-in, linked character's slot.
function Traps.onTick()
    local now = type(GetTime) == "function" and GetTime()
    if type(now) ~= "number" then
        return
    end
    local elapsed = lastTick and now - lastTick or 0
    lastTick = now
    local _, slotKey = ns.Tracker.playerContext()
    if slotKey then
        announceEnded(Traps.tick(ns.db, slotKey, elapsed))
    end
end

--- Forgets the previous tick, so the next one only stores the time (used by the specs).
function Traps.resetClock()
    lastTick = nil
end

--- Warns (screen and chat) when `key` is active for the logged-in, linked character. Never stops anything.
local function warnIfActive(key)
    local _, slotKey = ns.Tracker.playerContext()
    if not slotKey or not Traps.isActive(ns.db, slotKey, key) then
        return false
    end
    ns.Notify.alert(ns.L.TRAP_WARNING:format(ns.Names.trap(definitionByKey(key))))
    return true
end

--- True when the unit and spell id of an UNIT_SPELLCAST_START payload are the player casting the hearthstone.
--- The payload can be a restricted ("secret") value in the 12.x client, which raises an error on comparison.
function Traps.isHearthstoneCast(unit, spellId)
    local ok, result = pcall(function()
        return unit == "player" and Traps.HEARTHSTONE_SPELLS[spellId] == true
    end)
    return ok and result
end

function Traps.onMountChanged()
    if ns.tryCall(IsMounted) == true then
        warnIfActive("grounded")
    end
end

function Traps.onCastStart(unit, _, spellId)
    if Traps.isHearthstoneCast(unit, spellId) then
        warnIfActive("hearth_lock")
    end
end

function Traps.onTaxiMapOpened()
    warnIfActive("flight_ban")
end

local WARNING_EVENTS = {
    PLAYER_MOUNT_DISPLAY_CHANGED = Traps.onMountChanged,
    UNIT_SPELLCAST_START = Traps.onCastStart,
    TAXIMAP_OPENED = Traps.onTaxiMapOpened,
}

--- Registers the violation-warning events the client knows; returns the sorted names it registered.
function Traps.register()
    local registered = {}
    for event, handler in pairs(WARNING_EVENTS) do
        if ns.Events.tryRegister(event, handler) then
            registered[#registered + 1] = event
        end
    end
    table.sort(registered)
    return registered
end

Traps.register()

if type(C_Timer) == "table" and type(C_Timer.NewTicker) == "function" then
    pcall(C_Timer.NewTicker, Traps.TICK_SECONDS, Traps.onTick)
end
