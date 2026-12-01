local Env = require("helpers.addon_env")

describe("Style", function()
    local ns, Style

    before_each(function()
        ns = Env.new()
        Style = ns.Style
    end)

    it("has one accent colour, shared by the chat prefix", function()
        assert.equals("d4a017", Style.ACCENT_HEX)
        assert.equals("d4a017", Style.COLORS.accent.hex)
        assert.matches("|cff" .. Style.ACCENT_HEX, ns.Notify.PREFIX, 1, true)
    end)

    it("defines the state colours of the plan", function()
        local locked, unavailable = Style.COLORS.locked, Style.COLORS.unavailable
        assert.equals("8c2a2a", locked.hex)
        assert.equals(0.45, locked.a)
        assert.is_true(math.abs(locked.r - 0x8C / 255) < 1e-9)
        assert.equals("141414", unavailable.hex)
        assert.equals(0.65, unavailable.a)
        assert.equals("141414", Style.COLORS.unavailableBanner.hex)
        assert.equals("9d9d9d", Style.COLORS.checked.hex)
    end)

    it("tints locked and unavailable zones and leaves the others alone", function()
        assert.equals(Style.COLORS.locked, Style.stateTint("locked"))
        assert.equals(Style.COLORS.unavailable, Style.stateTint("unavailable"))
        assert.is_nil(Style.stateTint("unlocked"))
        assert.is_nil(Style.stateTint("start"))
        assert.is_nil(Style.stateTint(nil))
    end)

    it("gives every zone state a text label, so colour is never the only signal", function()
        for state in pairs(ns.Checks.STATE_RANK) do
            local key = Style.STATE_LABEL_KEYS[state]
            assert.is_string(key, state)
            assert.not_equals(key, ns.L[key], state) -- the key exists in the locale
        end
    end)

    it("uses four font objects, the 4/8/12/16/24 spacing scale, 22 px rows and a 460 x 560 window", function()
        assert.same({ title = "GameFontNormalLarge", header = "GameFontNormal", row = "GameFontHighlight",
                      meta = "GameFontHighlightSmall" }, Style.FONTS)
        assert.same({ xs = 4, sm = 8, md = 12, lg = 16, xl = 24 }, Style.SPACING)
        assert.equals(22, Style.ROW_HEIGHT)
        assert.equals(30, Style.HEADER_HEIGHT)
        assert.equals(16, Style.ICON_SIZE)
        assert.same({ width = 460, height = 560 }, Style.WINDOW)
    end)

    it("colours each zone state's word: gold start, green unlocked, red locked, grey not in the seed", function()
        assert.equals(Style.COLORS.accent, Style.STATE_TONES.start)
        assert.equals("7ac25a", Style.STATE_TONES.unlocked.hex)
        assert.equals("e0685a", Style.STATE_TONES.locked.hex)
        assert.equals(Style.COLORS.checked, Style.STATE_TONES.unavailable)
        for state in pairs(ns.Checks.STATE_RANK) do
            assert.is_table(Style.STATE_TONES[state], state)
        end
    end)

    it("takes every icon from the game's own atlases and each profession's icon from its data key", function()
        assert.same({
            quest = "QuestNormal", boss = "VignetteKill", area = "Waypoint-MapPin-Untracked",
            level = "bags-greenarrow", pvp = "questlog-questtypeicon-pvp", zone = "Waypoint-MapPin-Untracked",
            trap = "questlog-questtypeicon-questfailed",
            checkDone = "ui-questtracker-tracker-check", checkOpen = "ui-questtracker-objective-nub",
        }, Style.ICONS)
        assert.equals("worldquest-icon-alchemy", Style.professionIcon(171))
        assert.equals("worldquest-icon-firstaid", Style.professionIcon(129))
        for skillLineId, profession in pairs(ns.Data.professions) do
            assert.matches("^worldquest%-icon%-%l+$", Style.professionIcon(skillLineId), profession.key)
        end
        assert.is_nil(Style.professionIcon(999999))
    end)

    it("colours objective tracker lines like Blizzard's own: open light grey, done dark grey", function()
        assert.equals("cccccc", Style.COLORS.trackerOpen.hex)
        assert.equals("999999", Style.COLORS.trackerDone.hex)
    end)

    it("keeps secondary text and the progress fill dark or light enough to read", function()
        assert.equals("b0a99f", Style.COLORS.meta.hex)
        assert.equals("8a6810", Style.COLORS.progress.hex)
        assert.is_true(Style.COLORS.stripe.a < 0.1) -- a hint of a line, never a box
    end)

    it("wraps text in a colour escape", function()
        assert.equals("|cffd4a017Hi|r", Style.colorize("Hi", Style.COLORS.accent))
    end)

    it("doubles every pipe so text from other players cannot start an escape", function()
        assert.equals("a||cffff0000b||r", Style.escape("a|cffff0000b|r"))
        assert.equals("||||", Style.escape("||"))
        assert.equals("plain", Style.escape("plain"))
        assert.equals("5", Style.escape(5))
    end)
end)
