-- Starts the recorder: opens the saved variable, notes the client build, and queues the snapshot jobs a few seconds
-- after login. Nothing here prints, shows a frame or answers a command; every handler is guarded so a failure can
-- never reach the game's error display.
local _, ns = ...

local Store = ns.Store
local Snapshot = ns.Snapshot

local function guarded(handler)
    return function(...)
        pcall(handler, ...)
    end
end

--- Marks every source whose events the client refused to register, unless it worked before.
local function noteRefusedSources()
    for source in pairs(ns.refused) do
        if not ns.registered[source] then
            Store.noteMissing(source)
        end
    end
end

local function onAddonLoaded(addonName)
    if addonName ~= ns.name then
        return
    end
    local db = Store.init(WoWForeverAP_RecorderDB)
    if db then
        WoWForeverAP_RecorderDB = db
    end
end

local function onTooLarge(addonName)
    if addonName ~= ns.name then
        return
    end
    -- The client did not load the file; a fresh table assigned earlier would overwrite it, so nothing is assigned.
    if WoWForeverAP_RecorderDB == Store.db then
        WoWForeverAP_RecorderDB = nil
    end
    Store.blockTooLarge()
end

local function onLogin()
    if not Store.dataset() then
        return
    end
    Store.noteBuild()
    noteRefusedSources()
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(Snapshot.DELAY_S, guarded(Snapshot.start))
    else
        Snapshot.start()
    end
end

ns.Events.register("ADDON_LOADED", guarded(onAddonLoaded))
ns.Events.register("PLAYER_LOGIN", guarded(onLogin))
ns.Events.tryRegister("SAVED_VARIABLES_TOO_LARGE", guarded(onTooLarge))
