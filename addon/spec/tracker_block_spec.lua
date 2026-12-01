local Env = require("helpers.addon_env")

describe("TrackerBlock", function()
    local ns, game, db, TrackerBlock

    local SLOT = "S1:Wow"
    local ALCHEMY, MINING = 171, 186
    local GROUNDED = 1

    local function questId(quest) return ns.Ids.locationId(ns.Ids.LocCat.QUEST, quest) end
    local function levelId(level) return ns.Ids.locationId(ns.Ids.LocCat.LEVEL, level) end
    local function bossId(encounter) return ns.Ids.locationId(ns.Ids.LocCat.BOSS, encounter) end
    local function areaId(area) return ns.Ids.locationId(ns.Ids.LocCat.AREA_DISCOVERY, area) end
    local function pvpId(pvp) return ns.Ids.locationId(ns.Ids.LocCat.PVP, pvp) end
    local function skillId(skillLine, skill)
        return ns.Ids.locationId(ns.Ids.LocCat.PROFESSION_SKILL, ns.Ids.professionSkillNative(skillLine, skill))
    end
    local function tierItem(skillLine) return ns.Ids.itemId(ns.Ids.ItemCat.PROFESSION_TIER, skillLine) end

    local function set(ids)
        local result = {}
        for _, id in ipairs(ids) do
            result[id] = true
        end
        return result
    end

    --- Links the character to a slot of the given locations (a list of ids) and extra slot fields; `options` are
    --- merged into the slot options (goal level 60 and a start at level 20 by default).
    local function link(locations, extra, options)
        local fields = { locations = set(locations or {}) }
        for key, value in pairs(extra or {}) do
            fields[key] = value
        end
        local written = fields.written
        fields.written = nil
        local inbox = Env.inbox(fields)
        inbox.written = written -- the inbox file's own field, not the slot's
        inbox.slots[SLOT].options.startingLevel = 20
        for key, value in pairs(options or {}) do
            inbox.slots[SLOT].options[key] = value
        end
        _G.WoWForeverAP_Inbox = inbox
        db.characters[game.guid].slotKey = SLOT
        return inbox.slots[SLOT]
    end

    local function snapshot() return ns.Panel.snapshot() end
    local function pending(...) return set({ ... }) end
    local function wait(locationId) ns.DB.addCheck(db, SLOT, locationId, game.guid, game.now) end

    before_each(function()
        ns, game = Env.new()
        db = ns.DB.init(nil)
        ns.db, ns.ready = db, true
        ns.DB.touchCharacter(db, game.guid, "Arthas", "Alliance", "PALADIN")
        db.characters[game.guid].linkedLevel = 1
        TrackerBlock = ns.TrackerBlock
        game.level = 23
    end)

    describe("isWanted and view", function()
        it("is true for a linked character whose slot is in the inbox", function()
            link({ questId(1) })
            assert.is_true(TrackerBlock.isWanted(snapshot()))
            assert.is_table(TrackerBlock.view(snapshot(), 23))
        end)

        it("is false, and gives no view, when the character is not linked", function()
            link({ questId(1) })
            db.characters[game.guid].slotKey = nil
            assert.is_false(TrackerBlock.isWanted(snapshot()))
            assert.is_nil(TrackerBlock.view(snapshot(), 23))
        end)

        it("is false, and gives no view, when the inbox lacks the slot or there is no inbox", function()
            link({ questId(1) })
            db.characters[game.guid].slotKey = "OTHER:Slot"
            assert.is_false(TrackerBlock.isWanted(snapshot()))
            assert.is_nil(TrackerBlock.view(snapshot(), 23))
            _G.WoWForeverAP_Inbox = nil
            db.characters[game.guid].slotKey = SLOT
            assert.is_false(TrackerBlock.isWanted(snapshot()))
            assert.is_nil(TrackerBlock.view(snapshot(), 23))
        end)

        it("is false, and gives no view, when the option is off", function()
            link({ questId(1) })
            db.ui.trackerBlock = false
            assert.is_false(TrackerBlock.isWanted(snapshot()))
            assert.is_nil(TrackerBlock.view(snapshot(), 23))
        end)

        it("is false, and gives no view, before the addon is ready", function()
            link({ questId(1) })
            local current = snapshot()
            ns.ready = false
            assert.is_false(TrackerBlock.isWanted(current))
            assert.is_nil(TrackerBlock.view(current, 23))
        end)

        it("shows the header, and the slot with the inbox age in the banner tooltip", function()
            link({ questId(1) }, { written = game.now - 120 })
            local view = TrackerBlock.view(snapshot(), 23)
            assert.equals(ns.L.TRACKER_HEADER, view.header)
            assert.same({ ns.L.PANEL_SLOT:format(SLOT), ns.L.PANEL_AGE:format(ns.L.AGE_MINUTES:format(2)) },
                view.tooltip)
        end)
    end)

    describe("goal", function()
        it("is the level goal: text, value, range and tooltip", function()
            local slot = link({})
            local goal = TrackerBlock.goal(slot, {}, 23)
            assert.same({
                text = ns.L.TRACKER_GOAL_LEVEL:format(60), value = "23 / 60", min = 20, max = 60, current = 23,
                tooltip = ns.L.TRACKER_GOAL_TIP_LEVEL:format(23, 60),
            }, goal)
        end)

        it("clamps the current value to the goal level", function()
            local goal = TrackerBlock.goal(link({}), {}, 70)
            assert.equals(60, goal.current)
            assert.equals(60, goal.max)
        end)

        it("counts a seed without goalKind as a level goal", function()
            local slot = link({}, nil, { goalKind = false })
            slot.options.goalKind = nil
            assert.equals(ns.L.TRACKER_GOAL_LEVEL:format(60), TrackerBlock.goal(slot, {}, 5).text)
        end)

        it("starts the range one below the goal when the start is not below it", function()
            local goal = TrackerBlock.goal(link({}, nil, { startingLevel = 60 }), {}, 60)
            assert.equals(59, goal.min)
            assert.equals(60, goal.max)
            goal = TrackerBlock.goal(link({}, nil, { startingLevel = 80 }), {}, 60)
            assert.equals(59, goal.min)
        end)

        it("starts the range at level 1 when the seed has no starting level", function()
            local slot = link({})
            slot.options.startingLevel = nil
            assert.equals(1, TrackerBlock.goal(slot, {}, 5).min)
        end)

        it("counts the goal skills of a profession goal, checked or waiting", function()
            local locations = { skillId(ALCHEMY, 75), skillId(ALCHEMY, 150), skillId(MINING, 75), skillId(MINING, 150) }
            local slot = link(locations, { checked = set({ locations[1] }) },
                { goalKind = "professions", goalSkill = 150, goalLocations = locations })
            local goal = TrackerBlock.goal(slot, pending(locations[2]), 23)
            assert.same({
                text = ns.L.TRACKER_GOAL_PROFESSIONS:format(150), value = "2 / 4", min = 0, max = 4, current = 2,
                tooltip = ns.L.TRACKER_GOAL_TIP_SKILLS:format(2, 4),
            }, goal)
        end)

        it("treats missing or broken goal locations as an empty goal", function()
            local slot = link({}, nil, { goalKind = "professions", goalSkill = 150 })
            local goal = TrackerBlock.goal(slot, {}, 23)
            assert.equals("0 / 0", goal.value)
            assert.equals(1, goal.max)
            assert.equals(0, goal.current)
            slot.options.goalLocations = "broken"
            goal = TrackerBlock.goal(slot, {}, 23)
            assert.equals("0 / 0", goal.value)
            assert.equals(1, goal.max)
        end)

        it("shows the level progress with both goal numbers for level and professions", function()
            local locations = { skillId(ALCHEMY, 75), skillId(MINING, 75) }
            local slot = link(locations, nil,
                { goalKind = "level_and_professions", goalSkill = 75, goalLocations = locations })
            local goal = TrackerBlock.goal(slot, {}, 23)
            assert.equals(ns.L.TRACKER_GOAL_BOTH:format(60, 75), goal.text)
            assert.equals("23 / 60", goal.value)
            assert.equals(20, goal.min)
            assert.equals(60, goal.max)
            assert.equals(ns.L.TRACKER_GOAL_TIP_LEVEL:format(23, 60), goal.tooltip)
        end)

        it("takes the goal level from the generated data when the seed names none", function()
            local slot = link({})
            slot.options.goalLevel = nil
            assert.equals(ns.Data.levelGoal, TrackerBlock.goal(slot, {}, 5).max)
        end)
    end)

    describe("lines and checks", function()
        it("lists only the categories of the seed, in the fixed order, with done flags", function()
            link({
                pvpId(1), bossId(1), areaId(1), levelId(5), levelId(6), questId(1), questId(2), questId(3),
            }, { checked = set({ questId(1), bossId(1) }) })
            wait(questId(2))
            local lines = TrackerBlock.view(snapshot(), 23).lines
            assert.same({
                { text = "2/3 " .. ns.L.TRACKER_CAT_QUEST, done = false },
                { text = "0/2 " .. ns.L.TRACKER_CAT_LEVEL, done = false },
                { text = "0/1 " .. ns.L.TRACKER_CAT_AREA, done = false },
                { text = "1/1 " .. ns.L.TRACKER_CAT_BOSS, done = true },
                { text = "0/1 " .. ns.L.TRACKER_CAT_PVP, done = false },
            }, lines)
        end)

        it("orders every category as listed in CATEGORY_ORDER and names each by a locale key", function()
            local LocCat = ns.Ids.LocCat
            assert.same({
                LocCat.QUEST, LocCat.LEVEL, LocCat.PROFESSION_SKILL, LocCat.RECIPE, LocCat.AREA_DISCOVERY,
                LocCat.BOSS, LocCat.REPUTATION, LocCat.PVP,
            }, (function()
                local cats = {}
                for _, entry in ipairs(TrackerBlock.CATEGORY_ORDER) do
                    cats[#cats + 1] = entry.cat
                    assert.is_string(ns.locales.enUS[entry.label], entry.label)
                    assert.is_string(ns.locales.deDE[entry.label], entry.label)
                end
                return cats
            end)())
        end)

        it("puts a goal-skills line first for a level-and-professions goal", function()
            local locations = { skillId(ALCHEMY, 75), skillId(MINING, 75) }
            link(locations, { checked = set({ locations[1] }) },
                { goalKind = "level_and_professions", goalSkill = 75, goalLocations = locations })
            wait(locations[2])
            local lines = TrackerBlock.view(snapshot(), 23).lines
            assert.same({ text = "2/2 " .. ns.L.TRACKER_CAT_GOAL_SKILLS, done = true }, lines[1])
            assert.equals("2/2 " .. ns.L.TRACKER_CAT_PROFESSION, lines[2].text)
        end)

        it("leaves the goal-skills line out when there are no goal locations or the goal is another kind", function()
            link({ skillId(ALCHEMY, 75) }, nil, { goalKind = "level_and_professions", goalSkill = 75 })
            assert.equals(1, #TrackerBlock.view(snapshot(), 23).lines)
            local locations = { skillId(ALCHEMY, 75) }
            link(locations, nil, { goalKind = "professions", goalSkill = 75, goalLocations = locations })
            assert.equals(1, #TrackerBlock.view(snapshot(), 23).lines)
        end)

        it("gives the percentage of all checks, rounded down, waiting ones included", function()
            link({ questId(1), questId(2), questId(3) }, { checked = set({ questId(1) }) })
            wait(questId(2))
            local checks = TrackerBlock.view(snapshot(), 23).checks
            assert.same({
                done = 2, total = 3, percent = 66, label = ns.L.TRACKER_PERCENT:format(66),
                tooltip = ns.L.TRACKER_CHECKS_TIP:format(2, 3),
            }, checks)
        end)

        it("gives 0 percent without dividing by zero when the seed holds no location", function()
            link({})
            local view = TrackerBlock.view(snapshot(), 23)
            assert.equals(0, view.checks.percent)
            assert.equals(0, view.checks.total)
            assert.same({}, view.lines)
        end)
    end)

    describe("professions, waiting and traps", function()
        it("gives one ring per profession of the seed with its icon, name and allowed skill", function()
            local items = { { id = tierItem(ALCHEMY), sender = "Ben", loc = 1 } }
            link({}, { items = items }, { professions = { ALCHEMY, MINING } })
            local rings = TrackerBlock.view(snapshot(), 23).professions
            assert.equals(2, #rings)
            assert.same({ icon = "worldquest-icon-alchemy",
                tooltip = { "Alchemy", ns.L.TRACKER_PROFESSION_CAP:format(75) } }, rings[1])
            assert.same({ icon = "worldquest-icon-mining",
                tooltip = { "Mining", ns.L.TRACKER_PROFESSION_LOCKED } }, rings[2])
        end)

        it("skips a skill line the addon knows no icon for", function()
            link({}, nil, { professions = { 999999, MINING } })
            local rings = TrackerBlock.view(snapshot(), 23).professions
            assert.equals(1, #rings)
            assert.equals("worldquest-icon-mining", rings[1].icon)
        end)

        it("counts the checks waiting for /reload like the window does", function()
            link({ questId(1), questId(2) }, { checked = set({ questId(2) }) })
            wait(questId(1))
            wait(questId(2)) -- the server already has this one
            local view = TrackerBlock.view(snapshot(), 23)
            assert.equals(1, view.waiting)
            assert.equals(ns.DB.unsyncedCount(db, SLOT, ns.Inbox.checkedSet(snapshot().slot)), view.waiting)
        end)

        it("counts the running traps", function()
            link({})
            assert.equals(0, TrackerBlock.view(snapshot(), 23).traps)
            ns.Traps.activate(ns.DB.trapState(db, SLOT), ns.Data.traps[GROUNDED])
            local view = TrackerBlock.view(snapshot(), 23)
            assert.equals(1, view.traps)
            assert.equals(#ns.Traps.lines(db, SLOT), view.traps)
        end)
    end)

    describe("anchorFor", function()
        local function fakeTracker(shown, collapsed, backgroundShown)
            return {
                IsShown = function() return shown end,
                IsCollapsed = function() return collapsed end,
                Header = {},
                NineSlice = { IsShown = function() return backgroundShown end },
            }
        end

        it("hangs under the tracker's background while it shows contents", function()
            local tracker = fakeTracker(true, false, true)
            local frame, point = TrackerBlock.anchorFor(tracker)
            assert.equals(tracker.NineSlice, frame)
            assert.equals("BOTTOM", point)
        end)

        it("hangs under the header when the tracker is collapsed", function()
            local tracker = fakeTracker(true, true, true)
            local frame, point = TrackerBlock.anchorFor(tracker)
            assert.equals(tracker.Header, frame)
            assert.equals("BOTTOM", point)
        end)

        it("hangs under the header when the background is hidden", function()
            local tracker = fakeTracker(true, false, false)
            local frame, point = TrackerBlock.anchorFor(tracker)
            assert.equals(tracker.Header, frame)
            assert.equals("BOTTOM", point)
        end)

        it("takes the tracker's top place when the tracker is hidden", function()
            local tracker = fakeTracker(false, false, true)
            local frame, point = TrackerBlock.anchorFor(tracker)
            assert.equals(tracker, frame)
            assert.equals("TOP", point)
        end)
    end)

    describe("layout", function()
        it("stacks the lines 2 px under the banner, 12 px apart, then the bar 2 px under the last line", function()
            local layout = TrackerBlock.layout({ 12, 12 })
            assert.same({ 117, 141 }, layout.lineTops)
            assert.equals(155, layout.barTop)
            assert.equals(197, layout.height)
        end)

        it("puts the bar under the banner when there is no line", function()
            local layout = TrackerBlock.layout({})
            assert.same({}, layout.lineTops)
            assert.equals(117, layout.barTop)
            assert.equals(159, layout.height)
        end)

        it("follows the height of a wrapped line", function()
            local layout = TrackerBlock.layout({ 24, 12 })
            assert.same({ 117, 153 }, layout.lineTops)
            assert.equals(167, layout.barTop)
        end)
    end)

    describe("in the game", function()
        local tracker, manager, managerCalls

        local function keysOf(target)
            local copy = {}
            for key, value in pairs(target) do
                copy[key] = value
            end
            return copy
        end

        --- The block frame the addon built (the only frame with a banner).
        local function blockFrame()
            for _, frame in ipairs(game.frames) do
                if rawget(frame, "Banner") then
                    return frame
                end
            end
        end

        --- Runs the hooks the addon set on `frame` (default: the tracker) for a script.
        local function fireScript(name, frame)
            frame = frame or tracker
            for _, hook in ipairs(game.scriptHooks) do
                if hook.frame == frame and hook.name == name then
                    hook.handler(frame)
                end
            end
        end

        local function fireCollapsedHook(collapsed)
            tracker.collapsed = collapsed
            for _, hook in ipairs(game.funcHooks) do
                if hook.target == tracker and hook.name == "SetCollapsed" then
                    hook.handler(tracker, collapsed)
                end
            end
        end

        local function show()
            ns.Events.dispatch("PLAYER_ENTERING_WORLD")
            return blockFrame()
        end

        before_each(function()
            tracker = game.installObjectiveTracker()
            managerCalls = 0
            manager = { SetModuleContainer = function() managerCalls = managerCalls + 1 end,
                        SetTextSize = function() managerCalls = managerCalls + 1 end }
            _G.ObjectiveTrackerManager = manager
        end)

        describe("attaching", function()
            it("builds nothing and raises no error while the tracker does not exist", function()
                _G.ObjectiveTrackerFrame = nil
                link({ questId(1) })
                assert.is_false(TrackerBlock.attach())
                ns.Events.dispatch("PLAYER_ENTERING_WORLD")
                TrackerBlock.refresh()
                assert.is_nil(blockFrame())
                assert.same({}, game.errors)
            end)

            it("attaches when Blizzard_ObjectiveTracker loads after the addon", function()
                link({ questId(1) })
                _G.ObjectiveTrackerFrame = nil
                ns.Events.dispatch("PLAYER_ENTERING_WORLD")
                assert.is_nil(blockFrame())
                _G.ObjectiveTrackerFrame = tracker
                ns.Events.dispatch("ADDON_LOADED", "SomeOtherAddon")
                assert.is_nil(blockFrame())
                ns.Events.dispatch("ADDON_LOADED", "Blizzard_ObjectiveTracker")
                assert.is_true(blockFrame():IsShown())
                assert.same({}, game.errors)
            end)

            it("stays away, without an error, when the header template is missing", function()
                link({ questId(1) })
                game.missingTemplates.ObjectiveTrackerModuleHeaderTemplate = true
                assert.is_false(TrackerBlock.attach())
                ns.Events.dispatch("PLAYER_ENTERING_WORLD")
                assert.is_nil(blockFrame())
                assert.same({}, game.errors)
                assert.equals(0, #game.funcHooks)
                assert.equals(0, #game.scriptHooks)
            end)

            it("stays away, without an error, when the progress bar template is missing", function()
                link({ questId(1) })
                game.missingTemplates.ScenarioProgressBarTemplate = true
                assert.is_false(TrackerBlock.attach())
                assert.equals(0, #game.funcHooks)
                assert.same({}, game.errors)
            end)

            it("builds the block once it works again", function()
                link({ questId(1) })
                game.missingTemplates.ScenarioProgressBarTemplate = true
                assert.is_false(TrackerBlock.attach())
                game.missingTemplates.ScenarioProgressBarTemplate = nil
                assert.is_true(TrackerBlock.attach())
            end)

            it("hooks the tracker and its background once: OnShow, OnHide and SetCollapsed", function()
                link({ questId(1) })
                assert.is_true(TrackerBlock.attach())
                assert.equals(4, #game.scriptHooks)
                assert.equals("OnShow", game.scriptHooks[1].name)
                assert.equals("OnHide", game.scriptHooks[2].name)
                assert.equals(tracker, game.scriptHooks[1].frame)
                assert.equals(tracker, game.scriptHooks[2].frame)
                assert.equals("OnShow", game.scriptHooks[3].name)
                assert.equals("OnHide", game.scriptHooks[4].name)
                assert.equals(tracker.NineSlice, game.scriptHooks[3].frame)
                assert.equals(tracker.NineSlice, game.scriptHooks[4].frame)
                assert.equals(1, #game.funcHooks)
                assert.equals(tracker, game.funcHooks[1].target)
                assert.equals("SetCollapsed", game.funcHooks[1].name)
                assert.is_true(TrackerBlock.attach())
                ns.Events.dispatch("PLAYER_ENTERING_WORLD")
                assert.equals(4, #game.scriptHooks)
                assert.equals(1, #game.funcHooks)
            end)

            it("still hooks the tracker itself when it has no background to hook", function()
                link({ questId(1) })
                tracker.NineSlice = nil
                assert.is_true(TrackerBlock.attach())
                assert.equals(2, #game.scriptHooks)
            end)

            it("survives a client whose tracker cannot be hooked", function()
                link({ questId(1) })
                _G.hooksecurefunc = nil
                assert.is_true(TrackerBlock.attach())
                assert.same({}, game.errors)
            end)

            it("does nothing on refresh before it is attached", function()
                link({ questId(1) })
                TrackerBlock.refresh()
                assert.is_nil(blockFrame())
            end)
        end)

        describe("taint rules", function()
            it("never writes to Blizzard's tracker or its manager, and never calls the manager", function()
                link({ questId(1), levelId(5) })
                local watched = { tracker, tracker.Header, tracker.NineSlice, manager }
                local before = {}
                for index, target in ipairs(watched) do
                    before[index] = keysOf(target)
                end
                show()
                fireCollapsedHook(true)
                fireCollapsedHook(false)
                fireScript("OnHide")
                fireScript("OnShow")
                tracker.NineSlice.shown = false
                fireScript("OnHide", tracker.NineSlice)
                tracker.NineSlice.shown = true
                fireScript("OnShow", tracker.NineSlice)
                ns.Tracker.recordForPlayer(questId(1))
                ns.Events.dispatch("PLAYER_LEVEL_UP", 24)
                TrackerBlock.toggleCollapsed()
                ns.UISettings.set("trackerBlock", false)
                for index, target in ipairs(watched) do
                    local after = keysOf(target)
                    for key, value in pairs(before[index]) do
                        -- the one allowed difference: the spec's own collapse switch on the fake tracker
                        if not (target == tracker and key == "collapsed") then
                            assert.equals(value, after[key], tostring(key))
                        end
                    end
                    for key in pairs(after) do
                        assert.is_not_nil(before[index][key], "new key " .. tostring(key))
                    end
                end
                assert.equals(0, managerCalls)
            end)

            it("hangs on UIParent in the tracker's strata, never inside the tracker", function()
                link({ questId(1) })
                local block = show()
                assert.equals(UIParent, block.parent)
                assert.equals("LOW", block.strata)
                assert.not_equals(tracker, block.Header.parent)
                assert.equals(block, block.Header.parent)
            end)
        end)

        describe("showing", function()
            it("shows the block under the tracker's background, anchored to our own frame only", function()
                link({ questId(1) })
                local block = show()
                assert.is_true(block:IsShown())
                assert.same({ "TOP", tracker.NineSlice, "BOTTOM", 0, -10 }, block.points[1])
                assert.same({ "LEFT", tracker, "LEFT", 0, 0 }, block.points[2])
                assert.equals(2, #block.points)
            end)

            it("shows the header title and the goal, value and bar of the view", function()
                link({ questId(1) })
                local block = show()
                local banner = block.Banner
                assert.equals(ns.L.TRACKER_HEADER, block.Header.Text.text)
                assert.is_false(block.Header.collapsed)
                assert.equals(ns.L.TRACKER_GOAL_LEVEL:format(60), banner.GoalLine.text)
                assert.equals("23 / 60", banner.Value.text)
                assert.equals(20, banner.Bar.minValue)
                assert.equals(60, banner.Bar.maxValue)
                assert.equals(23, banner.Bar.value)
                assert.equals("ChallengeMode-TimerFill", banner.Bar.statusBarTexture)
            end)

            it("fills one line per category and the checks bar", function()
                link({ questId(1), questId(2), levelId(5) }, { checked = set({ levelId(5) }) })
                local block = show()
                assert.equals("0/2 " .. ns.L.TRACKER_CAT_QUEST, block.Lines[1].Text.text)
                assert.equals(ns.Style.ICONS.checkOpen, block.Lines[1].Icon.atlas)
                assert.same({ 0.8, 0.8, 0.8 }, block.Lines[1].Text.textColor)
                assert.equals("1/1 " .. ns.L.TRACKER_CAT_LEVEL, block.Lines[2].Text.text)
                assert.equals(ns.Style.ICONS.checkDone, block.Lines[2].Icon.atlas)
                assert.same({ 0.6, 0.6, 0.6 }, block.Lines[2].Text.textColor)
                assert.equals(33, block.Checks.Bar.value)
                assert.equals(ns.L.TRACKER_PERCENT:format(33), block.Checks.Bar.Label.text)
            end)

            it("places the lines and the bar by the layout and sizes the block to them", function()
                link({ questId(1), levelId(5) })
                local block = show()
                assert.same({ "TOPLEFT", block, "TOPLEFT", 22, -117 }, block.Lines[1].Icon.points[1])
                assert.same({ "TOPLEFT", block, "TOPLEFT", 40, -117 }, block.Lines[1].Text.points[1])
                assert.same({ "TOPRIGHT", block, "TOPRIGHT", -4, -117 }, block.Lines[1].Text.points[2])
                assert.same({ "TOPLEFT", block, "TOPLEFT", 40, -141 }, block.Lines[2].Text.points[1])
                assert.same({ "TOPLEFT", block, "TOPLEFT", 22, -155 }, block.Checks.points[1])
                assert.equals(1, #block.Checks.points)
                assert.equals(260, block.width)
                assert.equals(197, block.height)
            end)

            it("hides the template's reward ring beside the checks bar", function()
                link({ questId(1) })
                local block = show()
                assert.is_false(block.Checks.Bar.Icon:IsShown())
                assert.is_false(block.Checks.Bar.IconBG:IsShown())
            end)

            it("hides waiting and traps at zero and shows their counts otherwise", function()
                link({ questId(1), questId(2) })
                local block = show()
                local banner = block.Banner
                assert.is_false(banner.Waiting:IsShown())
                assert.is_false(banner.Traps:IsShown())
                wait(questId(1))
                wait(questId(2))
                ns.Traps.activate(ns.DB.trapState(db, SLOT), ns.Data.traps[GROUNDED])
                TrackerBlock.refresh()
                assert.is_true(banner.Waiting:IsShown())
                assert.equals("+2", banner.Waiting.Text.text)
                assert.is_true(banner.Traps:IsShown())
                assert.equals(1, banner.Traps.Count.text)
            end)

            it("places a ring per profession by Blizzard's affix formula and reuses them", function()
                link({}, nil, { professions = { ALCHEMY, MINING } })
                local block = show()
                local banner = block.Banner
                assert.equals(2, #banner.Rings)
                assert.same({ "TOPLEFT", banner, "TOPRIGHT", -76, -18 }, banner.Rings[1].points[1])
                assert.same({ "LEFT", banner.Rings[1], "RIGHT", 4, 0 }, banner.Rings[2].points[1])
                assert.equals("worldquest-icon-alchemy", banner.Rings[1].Portrait.atlas)
                assert.equals("ChallengeMode-AffixRing-Sm", banner.Rings[1].Border.atlas)
                assert.is_true(banner.Rings[2]:IsShown())
                _G.WoWForeverAP_Inbox.slots[SLOT].options.professions = { MINING }
                TrackerBlock.refresh()
                assert.equals(2, #banner.Rings)
                assert.is_false(banner.Rings[2]:IsShown())
                assert.same({ "TOPLEFT", banner, "TOPRIGHT", -50, -18 }, banner.Rings[1].points[1])
                assert.equals("worldquest-icon-mining", banner.Rings[1].Portrait.atlas)
            end)

            it("reuses its line widgets and hides the ones a smaller view no longer needs", function()
                link({ questId(1), levelId(5) })
                local block = show()
                assert.equals(2, #block.Lines)
                TrackerBlock.refresh()
                assert.equals(2, #block.Lines)
                _G.WoWForeverAP_Inbox.slots[SLOT].locations = set({ questId(1) })
                TrackerBlock.refresh()
                assert.equals(2, #block.Lines)
                assert.is_true(block.Lines[1].Text:IsShown())
                assert.is_false(block.Lines[2].Text:IsShown())
                assert.is_false(block.Lines[2].Icon:IsShown())
            end)

            it("plays the header animation only when the block appears", function()
                link({ questId(1) })
                local block = show()
                assert.equals(1, block.Header.AddAnim.restarts)
                TrackerBlock.refresh()
                assert.equals(1, block.Header.AddAnim.restarts)
                ns.UISettings.set("trackerBlock", false)
                ns.UISettings.set("trackerBlock", true)
                assert.equals(2, block.Header.AddAnim.restarts)
            end)
        end)

        describe("tooltips", function()
            local function hover(target)
                target.scripts.OnEnter(target)
                return game.tooltip.lines
            end

            it("shows the slot and inbox age on the banner, and hides the tooltip on leave", function()
                link({ questId(1) }, { written = game.now - 30 })
                local banner = show().Banner
                local lines = hover(banner)
                assert.equals(banner, game.tooltip.owner)
                assert.equals(ns.L.PANEL_SLOT:format(SLOT), lines[1])
                assert.is_true(game.tooltip.shown)
                banner.scripts.OnLeave(banner)
                assert.is_false(game.tooltip.shown)
            end)

            it("explains the waiting count, the traps and both bars", function()
                link({ questId(1), questId(2) })
                wait(questId(1))
                ns.Traps.activate(ns.DB.trapState(db, SLOT), ns.Data.traps[GROUNDED])
                local block = show()
                local banner = block.Banner
                assert.same({ ns.L.PANEL_WAITING:format(1) }, hover(banner.Waiting))
                local trapLines = hover(banner.Traps)
                assert.equals(ns.L.TRAPS_HEADER, trapLines[1])
                assert.equals(ns.Traps.lines(db, SLOT)[1], trapLines[2])
                assert.same({ ns.L.TRACKER_GOAL_TIP_LEVEL:format(23, 60) }, hover(banner.Bar))
                assert.same({ ns.L.TRACKER_CHECKS_TIP:format(1, 2) }, hover(block.Checks.Bar))
            end)

            it("names each profession ring with its allowed skill", function()
                link({}, nil, { professions = { MINING } })
                local ring = show().Banner.Rings[1]
                assert.same({ "Mining", ns.L.TRACKER_PROFESSION_LOCKED }, hover(ring))
            end)

            it("reads the traps at hover time", function()
                link({})
                local banner = show().Banner
                ns.Traps.activate(ns.DB.trapState(db, SLOT), ns.Data.traps[GROUNDED])
                assert.equals(2, #hover(banner.Traps))
            end)
        end)

        describe("following the game", function()
            it("hides when the character is unlinked and shows again when it links", function()
                link({ questId(1) })
                local block = show()
                assert.is_true(block:IsShown())
                ns.Commands.run("unlink")
                assert.is_false(block:IsShown())
                _G.WoWForeverAP_Inbox = Env.inbox({ locations = set({ questId(1) }) })
                ns.Commands.run("link 1")
                assert.is_true(block:IsShown())
            end)

            it("follows the option", function()
                link({ questId(1) })
                local block = show()
                ns.UISettings.set("trackerBlock", false)
                assert.is_false(block:IsShown())
                ns.UISettings.set("trackerBlock", true)
                assert.is_true(block:IsShown())
            end)

            it("hides while the whole tracker is collapsed and returns when it expands", function()
                link({ questId(1) })
                local block = show()
                fireCollapsedHook(true)
                assert.is_false(block:IsShown())
                fireCollapsedHook(false)
                assert.is_true(block:IsShown())
            end)

            it("hangs under the header when the tracker has no contents and under its top when it is hidden", function()
                link({ questId(1) })
                local block = show()
                tracker.NineSlice.shown = false
                TrackerBlock.refresh()
                assert.equals(tracker.Header, block.points[1][2])
                tracker.shown = false
                fireScript("OnHide")
                assert.same({ "TOP", tracker, "TOP", 0, -10 }, block.points[1])
                assert.same({ "LEFT", tracker, "LEFT", 0, 0 }, block.points[2])
                tracker.shown, tracker.NineSlice.shown = true, true
                fireScript("OnShow")
                assert.equals(tracker.NineSlice, block.points[1][2])
            end)

            it("re-anchors when the background shows or hides while the tracker stays shown", function()
                link({ questId(1) })
                local block = show()
                assert.equals(tracker.NineSlice, block.points[1][2]) -- contents: under the background
                tracker.NineSlice.shown = false -- the last quest is untracked
                fireScript("OnHide", tracker.NineSlice)
                assert.same({ "TOP", tracker.Header, "BOTTOM", 0, -10 }, block.points[1])
                assert.is_true(tracker:IsShown())
                tracker.NineSlice.shown = true -- the first quest is tracked
                fireScript("OnShow", tracker.NineSlice)
                assert.same({ "TOP", tracker.NineSlice, "BOTTOM", 0, -10 }, block.points[1])
                assert.same({ "LEFT", tracker, "LEFT", 0, 0 }, block.points[2])
                assert.equals(2, #block.points)
                assert.same({}, game.errors)
            end)

            it("takes the level of PLAYER_LEVEL_UP although UnitLevel still reports the old one", function()
                link({ questId(1) })
                local block = show()
                assert.equals("23 / 60", block.Banner.Value.text)
                ns.Events.dispatch("PLAYER_LEVEL_UP", 24)
                assert.equals("24 / 60", block.Banner.Value.text)
                assert.same({}, game.errors)
            end)

            it("ignores a refresh argument that is not a level", function()
                link({ questId(1) })
                local block = show()
                TrackerBlock.refresh(tracker)
                assert.equals("23 / 60", block.Banner.Value.text)
            end)

            it("ticks a quest line and the waiting count the moment a check is recorded", function()
                link({ questId(1), questId(2) })
                local block = show()
                assert.equals("0/2 " .. ns.L.TRACKER_CAT_QUEST, block.Lines[1].Text.text)
                assert.is_false(block.Banner.Waiting:IsShown())
                assert.is_true(ns.Tracker.recordForPlayer(questId(1)))
                assert.equals("1/2 " .. ns.L.TRACKER_CAT_QUEST, block.Lines[1].Text.text)
                assert.is_true(block.Banner.Waiting:IsShown())
                assert.equals("+1", block.Banner.Waiting.Text.text)
                assert.equals(50, block.Checks.Bar.value)
            end)
        end)

        describe("collapsing the block", function()
            it("flips the saved state, shows only the header while collapsed and restores the body", function()
                link({ questId(1), levelId(5) })
                local block = show()
                assert.is_false(db.ui.trackerBlockCollapsed)
                TrackerBlock.toggleCollapsed()
                assert.is_true(db.ui.trackerBlockCollapsed)
                assert.is_true(block:IsShown())
                assert.is_true(block.Header.collapsed)
                assert.is_false(block.Banner:IsShown())
                assert.is_false(block.Checks:IsShown())
                assert.is_false(block.Lines[1].Text:IsShown())
                assert.is_false(block.Lines[1].Icon:IsShown())
                assert.equals(26, block.height)
                TrackerBlock.toggleCollapsed()
                assert.is_false(db.ui.trackerBlockCollapsed)
                assert.is_false(block.Header.collapsed)
                assert.is_true(block.Banner:IsShown())
                assert.is_true(block.Checks:IsShown())
                assert.is_true(block.Lines[1].Text:IsShown())
                assert.equals(197, block.height)
            end)

            it("switches the header and the body only when the collapsed state changes", function()
                link({ questId(1), levelId(5) })
                local block = show()
                local headerCalls, bannerCalls, checksCalls = 0, 0, 0
                local function count(frame, counter)
                    local original = frame.SetShown
                    frame.SetShown = function(self, shown)
                        counter(shown)
                        return original(self, shown)
                    end
                end
                local header = block.Header
                local original = header.SetCollapsed
                header.SetCollapsed = function(self, collapsed)
                    headerCalls = headerCalls + 1
                    return original(self, collapsed)
                end
                count(block.Banner, function() bannerCalls = bannerCalls + 1 end)
                count(block.Checks, function() checksCalls = checksCalls + 1 end)
                TrackerBlock.refresh()
                TrackerBlock.refresh()
                TrackerBlock.refresh()
                assert.same({ 0, 0, 0 }, { headerCalls, bannerCalls, checksCalls })
                TrackerBlock.toggleCollapsed()
                assert.same({ 1, 1, 1 }, { headerCalls, bannerCalls, checksCalls })
                TrackerBlock.refresh()
                TrackerBlock.refresh()
                assert.same({ 1, 1, 1 }, { headerCalls, bannerCalls, checksCalls })
                TrackerBlock.toggleCollapsed()
                assert.same({ 2, 2, 2 }, { headerCalls, bannerCalls, checksCalls })
                assert.is_false(header.collapsed)
                assert.is_true(block.Banner:IsShown())
            end)

            it("keeps a line that appears while the block is collapsed hidden", function()
                link({ questId(1) })
                local block = show()
                TrackerBlock.toggleCollapsed()
                _G.WoWForeverAP_Inbox.slots[SLOT].locations = set({ questId(1), levelId(5) })
                TrackerBlock.refresh()
                assert.equals(2, #block.Lines)
                assert.is_false(block.Lines[2].Text:IsShown())
                assert.is_false(block.Lines[2].Icon:IsShown())
                TrackerBlock.toggleCollapsed()
                assert.is_true(block.Lines[2].Text:IsShown())
            end)

            it("answers the template's minimize button through the block's ToggleCollapsed", function()
                link({ questId(1) })
                local block = show()
                block:ToggleCollapsed()
                assert.is_true(db.ui.trackerBlockCollapsed)
                assert.is_false(block.Banner:IsShown())
            end)

            it("starts collapsed when the player left it collapsed", function()
                link({ questId(1) })
                db.ui.trackerBlockCollapsed = true
                local block = show()
                assert.is_true(block:IsShown())
                assert.is_false(block.Banner:IsShown())
                assert.equals(26, block.height)
            end)
        end)
    end)
end)
