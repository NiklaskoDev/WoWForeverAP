-- Design tokens of the addon's windows (plan 003): one accent colour, state colours, a four-size type scale and a
-- spacing scale. Blizzard's own templates and font objects carry everything else, so the addon looks like the game.
-- Pure: no game API.
local _, ns = ...

local Style = {}
ns.Style = Style

local function color(hex, alpha)
    local red, green, blue = hex:match("^(%x%x)(%x%x)(%x%x)$")
    return {
        r = tonumber(red, 16) / 255, g = tonumber(green, 16) / 255, b = tonumber(blue, 16) / 255,
        a = alpha or 1, hex = hex:lower(),
    }
end

Style.ACCENT_HEX = "d4a017" -- chat prefix, window headers

Style.COLORS = {
    accent = color("D4A017"),
    locked = color("8C2A2A", 0.45), -- map fill of a locked zone: red = "you will get it"; one layer, so it reads alone
    unavailable = color("141414", 0.65), -- map fill of a zone outside the seed: colourless dark = "not in this game"
    unavailableBanner = color("141414"), -- background of the "Not in your seed" banner (alpha: BANNER_ALPHA)
    checked = color("9D9D9D"), -- text of something already done
    text = color("FFFFFF"), -- text of an open row (GameFontHighlight's own colour)
    meta = color("B0A99F"), -- secondary text beside a row: open counts, senders (warm grey, 8:1 on the window)
    unlocked = color("7AC25A"), -- state word of an unlocked zone
    lockedText = color("E0685A"), -- state word of a locked zone (lighter than the map fill, so it reads as text)
    trap = color("E0685A"), -- a trap among the received items
    progress = color("8A6810"), -- filled part of the progress bar: a dark gold, so white text on it reads (5:1)
    progressBackground = color("000000", 0.5), -- empty part of the progress bar
    stripe = color("FFFFFF", 0.035), -- every second row of a section, so long lists keep their line
    -- Lines of the objective tracker block, as Blizzard colours its own (OBJECTIVE_TRACKER_COLOR Normal / Complete).
    trackerOpen = color("CCCCCC"),
    trackerDone = color("999999"),
}

-- The four sizes in use; every text in the windows picks one of these font objects.
Style.FONTS = {
    title = "GameFontNormalLarge",
    header = "GameFontNormal",
    row = "GameFontHighlight",
    meta = "GameFontHighlightSmall",
}

Style.BANNER_ALPHA = 0.85 -- the banner on a zone map is more opaque than the map tint, so its text reads

Style.SPACING = { xs = 4, sm = 8, md = 12, lg = 16, xl = 24 }
Style.ROW_HEIGHT = 22
Style.HEADER_HEIGHT = 30 -- a section header gets air above it, so sections read as groups
Style.ICON_SIZE = 16
Style.PROGRESS_HEIGHT = 14
Style.WINDOW = { width = 460, height = 560 }

-- Textures the client ships (each is used by Blizzard's own 12.x UI): the progress bar fill, the line under a
-- section header and the row highlight on hover.
Style.TEXTURES = {
    bar = "Interface\\TargetingFrame\\UI-StatusBar",
    divider = "Options_HorizontalDivider",
    hover = "Options_List_Hover",
}

-- One icon set: the game's own map and quest log atlases, so a row reads like the world map legend.
Style.ICONS = {
    quest = "QuestNormal",
    boss = "VignetteKill",
    area = "Waypoint-MapPin-Untracked",
    level = "bags-greenarrow",
    pvp = "questlog-questtypeicon-pvp",
    zone = "Waypoint-MapPin-Untracked",
    trap = "questlog-questtypeicon-questfailed",
    checkDone = "ui-questtracker-tracker-check", -- line icons of Blizzard's objective tracker
    checkOpen = "ui-questtracker-objective-nub",
}

--- The profession's own icon (Blizzard's WORLD_QUEST_ICONS_BY_PROFESSION atlases), from its data key
--- ("first_aid" -> "worldquest-icon-firstaid"); nil for a skill line the data does not know.
function Style.professionIcon(skillLineId)
    local profession = ns.Data.professions[skillLineId]
    return profession and ("worldquest-icon-" .. profession.key:gsub("_", "")) or nil
end

--- Colour of the state word in a zone header: gold start zone, green unlocked, red locked, grey not in the seed.
Style.STATE_TONES = {
    start = Style.COLORS.accent,
    unlocked = Style.COLORS.unlocked,
    locked = Style.COLORS.lockedText,
    unavailable = Style.COLORS.checked,
}

--- Locale keys of the text label every zone state carries, so no state is shown by colour alone.
Style.STATE_LABEL_KEYS = {
    start = "STATE_START",
    unlocked = "STATE_UNLOCKED",
    locked = "STATE_LOCKED",
    unavailable = "STATE_UNAVAILABLE",
}

--- Map tint of a zone state: a colour for locked and unavailable zones, nothing for the others.
function Style.stateTint(state)
    if state == "locked" then
        return Style.COLORS.locked
    elseif state == "unavailable" then
        return Style.COLORS.unavailable
    end
    return nil
end

--- Wraps `text` in a colour escape.
function Style.colorize(text, tone)
    return ("|cff%s%s|r"):format(tone.hex, text)
end

--- Makes text from another player safe to show: "|" starts a colour, link or texture escape in the game's text
--- widgets, so each one is doubled and renders as itself.
function Style.escape(text)
    return (tostring(text):gsub("|", "||"))
end
