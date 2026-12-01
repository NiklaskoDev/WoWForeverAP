-- Archipelago block in the objective tracker (plan 025): while the character is linked and the inbox holds its slot, a
-- block in the style of the Mythic+ block sits under the quest objectives: a header bar with a collapse button, a
-- banner (goal, profession rings, progress number, waiting checks, running traps, goal bar), one line per check
-- category and a bar for all checks. It is display only and a frame of its own: it never writes to Blizzard's
-- tracker (no module, no SetPoint on a Blizzard frame, no field on a Blizzard table), it only reads it and hooks it
-- with the official hook functions, so it cannot taint the quest item buttons.
-- APIs (checked against the 12.1.5 UI source, Blizzard_ObjectiveTracker): the global ObjectiveTrackerFrame with
-- IsShown / IsCollapsed / .Header / .NineSlice / SetCollapsed / HookScript, hooksecurefunc, the templates
-- ObjectiveTrackerModuleHeaderTemplate (Text, MinimizeButton, AddAnim, SetCollapsed; its button calls the parent's
-- ToggleCollapsed) and ScenarioProgressBarTemplate (Bar, Bar.Label, Bar.Icon, Bar.IconBG), the fonts
-- ObjectiveTrackerLineFont, GameFontNormalMed2, GameFontNormal, GameFontHighlightHuge and GameFontHighlightSmall2, and
-- the atlases of ChallengeModeBlock. A missing tracker, template or font means no block, never an error.
local _, ns = ...

local TrackerBlock = {}
ns.TrackerBlock = TrackerBlock

local Style = ns.Style

-- Blizzard's own offsets (Blizzard_ScenarioObjectiveTracker.xml / .lua, Blizzard_ObjectiveTrackerContainer.xml).
local BLOCK_WIDTH = 260 -- width of the tracker's module template
local MODULE_SPACING = 10 -- the tracker's moduleSpacing: gap between its modules
local HEADER_HEIGHT = 26
local BANNER_WIDTH, BANNER_HEIGHT = 251, 87 -- ChallengeModeBlock
local BANNER_TOP = HEADER_HEIGHT + 2
local BANNER_TEXT_LEFT, BANNER_TEXT_TOP = 28, -18
local VALUE_GAP = -8
local WAITING_GAP = 6
local TRAPS_X, TRAPS_Y = -47, 43 -- DeathCount: from the banner's BOTTOMRIGHT to the frame's TOPLEFT
local BAR_WIDTH, BAR_HEIGHT, BAR_BOTTOM = 207, 13, 10
local TIMER_BG_BOTTOM = 13
local RING_SIZE, RING_PORTRAIT, RING_GAP, RING_TOP, RING_RIGHT = 22, 20, 4, -18, 28
local LINE_ICON_LEFT, LINE_TEXT_LEFT, LINE_RIGHT = 22, 40, 4
local LINE_FIRST_GAP = 2 -- banner to first line
local LINE_SPACING = 12 -- scenario module's lineSpacing
local LINE_FALLBACK_HEIGHT = 12
local CHECKS_BAR_LEFT, CHECKS_BAR_GAP, CHECKS_BAR_HEIGHT = 22, 2, 38 -- ScenarioProgressBarTemplate is 192 x 38
local BOTTOM_PADDING = 4

local FONT_LINE = "ObjectiveTrackerLineFont"
local FONT_GOAL = "GameFontNormalMed2"
local FONT_VALUE = "GameFontHighlightHuge"
local FONT_WAITING = "GameFontNormal"
local FONT_COUNT = "GameFontHighlightSmall2"

--- Check categories shown as lines, in display order, with the locale key of each label.
TrackerBlock.CATEGORY_ORDER = {
    { cat = ns.Ids.LocCat.QUEST, label = "TRACKER_CAT_QUEST" },
    { cat = ns.Ids.LocCat.LEVEL, label = "TRACKER_CAT_LEVEL" },
    { cat = ns.Ids.LocCat.PROFESSION_SKILL, label = "TRACKER_CAT_PROFESSION" },
    { cat = ns.Ids.LocCat.RECIPE, label = "TRACKER_CAT_RECIPE" },
    { cat = ns.Ids.LocCat.AREA_DISCOVERY, label = "TRACKER_CAT_AREA" },
    { cat = ns.Ids.LocCat.BOSS, label = "TRACKER_CAT_BOSS" },
    { cat = ns.Ids.LocCat.REPUTATION, label = "TRACKER_CAT_REPUTATION" },
    { cat = ns.Ids.LocCat.PVP, label = "TRACKER_CAT_PVP" },
}

-- Pure part: what the block shows ----------------------------------------------------------------------------

--- True when the block should be on screen: the addon is ready, the option is on and the character is linked to a
--- slot the inbox holds (D4: an unlinked character, a missing slot or no inbox show nothing).
function TrackerBlock.isWanted(snapshot)
    if not ns.ready or type(snapshot.db) ~= "table" or type(snapshot.db.ui) ~= "table" then
        return false
    end
    return snapshot.db.ui.trackerBlock == true and ns.Panel.state(snapshot) == "linked"
end

local function goalLocations(options)
    return type(options.goalLocations) == "table" and options.goalLocations or {}
end

--- How many of the goal's profession locations are checked or waiting in the outbox.
local function goalSkillsDone(slot, pending, locations)
    local done = 0
    for _, locationId in ipairs(locations) do
        if ns.Inbox.isChecked(slot, locationId) or pending[locationId] then
            done = done + 1
        end
    end
    return done
end

local function levelGoal(options, goalLevel, level)
    local start = tonumber(options.startingLevel) or 1
    return {
        value = ("%d / %d"):format(level, goalLevel), min = math.min(start, goalLevel - 1), max = goalLevel,
        current = math.min(level, goalLevel), tooltip = ns.L.TRACKER_GOAL_TIP_LEVEL:format(level, goalLevel),
    }
end

--- The banner's goal: { text, value, min, max, current, tooltip } for the goal kind of the seed (a seed from before
--- plan 016 has none and counts as a level goal). `level` is the character's level, `pending` the outbox set.
function TrackerBlock.goal(slot, pending, level)
    local options = ns.Inbox.options(slot)
    local kind = options.goalKind or "level"
    local goalSkill = tonumber(options.goalSkill) or 0
    if kind == "professions" then
        local locations = goalLocations(options)
        local done = goalSkillsDone(slot, pending, locations)
        return {
            text = ns.L.TRACKER_GOAL_PROFESSIONS:format(goalSkill), value = ("%d / %d"):format(done, #locations),
            min = 0, max = math.max(#locations, 1), current = done,
            tooltip = ns.L.TRACKER_GOAL_TIP_SKILLS:format(done, #locations),
        }
    end
    local goalLevel = ns.Level.goalLevel(slot)
    local goal = levelGoal(options, goalLevel, level)
    if kind == "level_and_professions" then
        goal.text = ns.L.TRACKER_GOAL_BOTH:format(goalLevel, goalSkill)
    else
        goal.text = ns.L.TRACKER_GOAL_LEVEL:format(goalLevel)
    end
    return goal
end

--- One ring per profession of the seed whose icon is known: { icon, tooltip = { name, cap line } }.
local function professionRings(slot)
    local rings = {}
    for _, skillLineId in ipairs(ns.Inbox.options(slot).professions or {}) do
        local icon = ns.Style.professionIcon(skillLineId)
        if icon then
            local cap = ns.Checks.allowedSkill(slot, skillLineId)
            local capLine = cap == 0 and ns.L.TRACKER_PROFESSION_LOCKED or ns.L.TRACKER_PROFESSION_CAP:format(cap)
            rings[#rings + 1] = { icon = icon, tooltip = { ns.Names.profession(skillLineId), capLine } }
        end
    end
    return rings
end

local function categoryLine(done, total, label)
    return { text = ns.L.TRACKER_LINE:format(done, total, label), done = done == total }
end

local function viewLines(slot, pending, counts)
    local lines = {}
    local options = ns.Inbox.options(slot)
    local locations = goalLocations(options)
    if options.goalKind == "level_and_professions" and #locations > 0 then
        lines[#lines + 1] = categoryLine(goalSkillsDone(slot, pending, locations), #locations,
            ns.L.TRACKER_CAT_GOAL_SKILLS)
    end
    for _, entry in ipairs(TrackerBlock.CATEGORY_ORDER) do
        local count = counts[entry.cat]
        if count then
            lines[#lines + 1] = categoryLine(count.done, count.total, ns.L[entry.label])
        end
    end
    return lines
end

local function checksOf(counts)
    local done, total = 0, 0
    for _, count in pairs(counts) do
        done, total = done + count.done, total + count.total
    end
    local percent = total > 0 and math.floor(done * 100 / total) or 0
    return {
        done = done, total = total, percent = percent, label = ns.L.TRACKER_PERCENT:format(percent),
        tooltip = ns.L.TRACKER_CHECKS_TIP:format(done, total),
    }
end

--- Everything the block shows for `snapshot` (Panel.snapshot) at `level`; nil unless TrackerBlock.isWanted.
function TrackerBlock.view(snapshot, level)
    if not TrackerBlock.isWanted(snapshot) then
        return nil
    end
    local db, slotKey, slot = snapshot.db, snapshot.slotKey, snapshot.slot
    local pending = ns.DB.outboxIds(db, slotKey)
    local counts = ns.Checks.categoryCounts(slot, pending)
    return {
        header = ns.L.TRACKER_HEADER,
        tooltip = { ns.Panel.headerLines(snapshot) },
        goal = TrackerBlock.goal(slot, pending, level),
        professions = professionRings(slot),
        waiting = ns.DB.unsyncedCount(db, slotKey, ns.Inbox.checkedSet(slot)),
        traps = #ns.Traps.lines(db, slotKey),
        lines = viewLines(slot, pending, counts),
        checks = checksOf(counts),
    }
end

--- The frame the block hangs under and the point of it: below the tracker's background while it shows contents,
--- below its header when it is collapsed or empty, and at the tracker's top place when the tracker is hidden (it
--- hides itself when no module has content). Reads the tracker only.
function TrackerBlock.anchorFor(tracker)
    if not tracker:IsShown() then
        return tracker, "TOP"
    end
    if not tracker:IsCollapsed() and tracker.NineSlice:IsShown() then
        return tracker.NineSlice, "BOTTOM"
    end
    return tracker.Header, "BOTTOM"
end

--- Vertical positions (distance below the block's top) for lines of the given heights: { lineTops = { y, ... },
--- barTop = y, height = block height }.
function TrackerBlock.layout(lineHeights)
    local bottom = BANNER_TOP + BANNER_HEIGHT
    local cursor = bottom + LINE_FIRST_GAP
    local tops = {}
    for index, height in ipairs(lineHeights) do
        tops[index] = cursor
        bottom = cursor + height
        cursor = bottom + LINE_SPACING
    end
    local barTop = bottom + CHECKS_BAR_GAP
    return { lineTops = tops, barTop = barTop, height = barTop + CHECKS_BAR_HEIGHT + BOTTOM_PADDING }
end

-- Frame part -----------------------------------------------------------------------------------------------------

local block -- the frame, once built
local currentView -- what the frame shows now; the tooltips read it
local attachedTracker -- the tracker the hooks were set on

local function showTooltip(owner, lines)
    if not (GameTooltip and lines) then
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    for _, line in ipairs(lines) do
        GameTooltip:AddLine(line, 1, 1, 1, true)
    end
    GameTooltip:Show()
end

--- Shows `linesOf()` (a function, so the text is read at hover time) as a tooltip while the mouse is on `target`.
local function setTooltip(target, linesOf)
    target:EnableMouse(true)
    target:SetScript("OnEnter", function(self)
        showTooltip(self, linesOf())
    end)
    target:SetScript("OnLeave", function()
        if GameTooltip then
            GameTooltip:Hide()
        end
    end)
end

local function viewField(name)
    return function()
        return currentView and currentView[name]
    end
end

local function trapTooltip()
    local _, slotKey = ns.Tracker.playerContext()
    if not slotKey then
        return nil
    end
    local lines = { ns.L.TRAPS_HEADER }
    for _, line in ipairs(ns.Traps.lines(ns.db, slotKey)) do
        lines[#lines + 1] = line
    end
    return lines
end

local function buildBanner(parent)
    local banner = CreateFrame("Frame", nil, parent)
    banner:SetSize(BANNER_WIDTH, BANNER_HEIGHT)
    banner:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -BANNER_TOP)
    setTooltip(banner, viewField("tooltip"))

    local back = banner:CreateTexture(nil, "BACKGROUND")
    back:SetAtlas("ChallengeMode-TimerBG-Back", true)
    back:SetPoint("BOTTOM", banner, "BOTTOM", 0, TIMER_BG_BOTTOM)
    local fill = banner:CreateTexture(nil, "BACKGROUND", nil, 1)
    fill:SetAtlas("ChallengeMode-TimerBG", true)
    fill:SetPoint("BOTTOM", banner, "BOTTOM", 0, TIMER_BG_BOTTOM)
    local frame = banner:CreateTexture(nil, "OVERLAY")
    frame:SetAtlas("challengemode-timer")
    frame:SetAllPoints(banner)

    banner.GoalLine = banner:CreateFontString(nil, "OVERLAY", FONT_GOAL)
    banner.GoalLine:SetPoint("TOPLEFT", banner, "TOPLEFT", BANNER_TEXT_LEFT, BANNER_TEXT_TOP)
    banner.GoalLine:SetJustifyH("LEFT")
    banner.Value = banner:CreateFontString(nil, "OVERLAY", FONT_VALUE)
    banner.Value:SetPoint("TOPLEFT", banner.GoalLine, "BOTTOMLEFT", 0, VALUE_GAP)
    banner.Value:SetJustifyH("LEFT")

    banner.Waiting = CreateFrame("Frame", nil, banner)
    banner.Waiting:SetSize(36, 16)
    banner.Waiting:SetPoint("LEFT", banner.Value, "RIGHT", WAITING_GAP, 0)
    banner.Waiting.Text = banner.Waiting:CreateFontString(nil, "OVERLAY", FONT_WAITING)
    banner.Waiting.Text:SetPoint("LEFT", banner.Waiting, "LEFT", 0, 0)
    banner.Waiting.Text:SetTextColor(Style.COLORS.accent.r, Style.COLORS.accent.g, Style.COLORS.accent.b)
    setTooltip(banner.Waiting, function()
        return currentView and { ns.L.PANEL_WAITING:format(currentView.waiting) }
    end)

    banner.Traps = CreateFrame("Frame", nil, banner)
    banner.Traps:SetSize(20, 16)
    banner.Traps:SetPoint("TOPLEFT", banner, "BOTTOMRIGHT", TRAPS_X, TRAPS_Y)
    banner.Traps.Icon = banner.Traps:CreateTexture(nil, "ARTWORK")
    banner.Traps.Icon:SetSize(Style.ICON_SIZE, Style.ICON_SIZE)
    banner.Traps.Icon:SetAtlas(Style.ICONS.trap)
    banner.Traps.Icon:SetPoint("LEFT", banner.Traps, "LEFT", 0, 0)
    banner.Traps.Count = banner.Traps:CreateFontString(nil, "ARTWORK", FONT_COUNT)
    banner.Traps.Count:SetPoint("LEFT", banner.Traps.Icon, "RIGHT", 1, 0)
    setTooltip(banner.Traps, trapTooltip)

    banner.Bar = CreateFrame("StatusBar", nil, banner)
    banner.Bar:SetSize(BAR_WIDTH, BAR_HEIGHT)
    banner.Bar:SetPoint("BOTTOM", banner, "BOTTOM", 0, BAR_BOTTOM)
    banner.Bar:SetStatusBarTexture("ChallengeMode-TimerFill")
    setTooltip(banner.Bar, function()
        return currentView and { currentView.goal.tooltip }
    end)

    banner.Rings = {}
    return banner
end

local function buildRing(banner)
    local ring = CreateFrame("Frame", nil, banner)
    ring:SetSize(RING_SIZE, RING_SIZE)
    ring.Portrait = ring:CreateTexture(nil, "ARTWORK")
    ring.Portrait:SetSize(RING_PORTRAIT, RING_PORTRAIT)
    ring.Portrait:SetPoint("CENTER", ring, "CENTER", 0, 0)
    ring.Border = ring:CreateTexture(nil, "OVERLAY")
    ring.Border:SetAtlas("ChallengeMode-AffixRing-Sm")
    ring.Border:SetAllPoints(ring)
    setTooltip(ring, function()
        return ring.tooltip
    end)
    return ring
end

local function buildLine(parent)
    local line = {}
    line.Icon = parent:CreateTexture(nil, "ARTWORK")
    line.Icon:SetSize(Style.ICON_SIZE, Style.ICON_SIZE)
    line.Text = parent:CreateFontString(nil, "ARTWORK", FONT_LINE)
    line.Text:SetJustifyH("LEFT")
    line.Icon:Hide() -- placeLines shows a line when the body is expanded
    line.Text:Hide()
    return line
end

local function buildChecksBar(parent)
    local checks = CreateFrame("Frame", nil, parent, "ScenarioProgressBarTemplate")
    checks:ClearAllPoints() -- the template anchors itself at its parent's centre
    -- The template shows a reward ring beside the bar; Blizzard's own OnGet hides it unless there is a reward.
    checks.Bar.Icon:Hide()
    checks.Bar.IconBG:Hide()
    setTooltip(checks.Bar, function()
        return currentView and { currentView.checks.tooltip }
    end)
    return checks
end

local function buildFrame()
    local created = CreateFrame("Frame", nil, UIParent)
    created:SetSize(BLOCK_WIDTH, HEADER_HEIGHT)
    created:SetFrameStrata("LOW") -- the tracker's strata; Alt+Z hides the block with the rest of the UI
    created:Hide()
    created.Header = CreateFrame("Frame", nil, created, "ObjectiveTrackerModuleHeaderTemplate")
    created.Header:SetPoint("TOPLEFT", created, "TOPLEFT", 0, 0)
    -- The template's button calls its parent's ToggleCollapsed, so the block answers it.
    created.ToggleCollapsed = function()
        TrackerBlock.toggleCollapsed()
    end
    created.Checks = buildChecksBar(created) -- the two templated frames first: a missing one leaves nothing else built
    created.Banner = buildBanner(created)
    created.Lines = {}
    return created
end

local function placeRings(banner, rings)
    local count = #rings
    for index, data in ipairs(rings) do
        local ring = banner.Rings[index] or buildRing(banner)
        banner.Rings[index] = ring
        ring.tooltip = data.tooltip
        ring.Portrait:SetAtlas(data.icon)
        ring:ClearAllPoints()
        if index == 1 then
            local left = RING_RIGHT + RING_GAP * (count - 1) + RING_SIZE * count
            ring:SetPoint("TOPLEFT", banner, "TOPRIGHT", -left, RING_TOP)
        else
            ring:SetPoint("LEFT", banner.Rings[index - 1], "RIGHT", RING_GAP, 0)
        end
        ring:Show()
    end
    for index = count + 1, #banner.Rings do
        banner.Rings[index]:Hide()
    end
end

local function applyBanner(banner, view)
    banner.GoalLine:SetText(view.goal.text)
    banner.Value:SetText(view.goal.value)
    banner.Bar:SetMinMaxValues(view.goal.min, view.goal.max)
    banner.Bar:SetValue(view.goal.current)
    banner.Waiting.Text:SetText("+" .. view.waiting)
    banner.Waiting:SetShown(view.waiting > 0)
    banner.Traps.Count:SetText(view.traps)
    banner.Traps:SetShown(view.traps > 0)
    placeRings(banner, view.professions)
end

--- Fills the lines (reusing the widgets of earlier refreshes) and returns their heights.
local function applyLines(parent, lines)
    local heights = {}
    for index, data in ipairs(lines) do
        local line = parent.Lines[index] or buildLine(parent)
        parent.Lines[index] = line
        local tone = data.done and Style.COLORS.trackerDone or Style.COLORS.trackerOpen
        line.Icon:SetAtlas(data.done and Style.ICONS.checkDone or Style.ICONS.checkOpen)
        line.Text:SetText(data.text)
        line.Text:SetTextColor(tone.r, tone.g, tone.b)
        line.Text:ClearAllPoints()
        line.Text:SetPoint("TOPLEFT", parent, "TOPLEFT", LINE_TEXT_LEFT, 0)
        line.Text:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -LINE_RIGHT, 0)
        heights[index] = line.Text:GetStringHeight() or LINE_FALLBACK_HEIGHT
    end
    for index = #lines + 1, #parent.Lines do
        parent.Lines[index].Icon:Hide()
        parent.Lines[index].Text:Hide()
    end
    return heights
end

local function placeLines(parent, lines, layout)
    for index in ipairs(lines) do
        local line = parent.Lines[index]
        line.Icon:ClearAllPoints()
        line.Icon:SetPoint("TOPLEFT", parent, "TOPLEFT", LINE_ICON_LEFT, -layout.lineTops[index])
        line.Text:ClearAllPoints()
        line.Text:SetPoint("TOPLEFT", parent, "TOPLEFT", LINE_TEXT_LEFT, -layout.lineTops[index])
        line.Text:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -LINE_RIGHT, -layout.lineTops[index])
        line.Icon:Show()
        line.Text:Show()
    end
end

local appliedCollapsed -- the collapsed state the frame was last switched to; nil until the first apply

--- Switches the header and the body between collapsed and expanded, only when the state really changes.
local function setCollapsed(collapsed)
    if appliedCollapsed == collapsed then
        return
    end
    appliedCollapsed = collapsed
    block.Header:SetCollapsed(collapsed)
    block.Banner:SetShown(not collapsed)
    block.Checks:SetShown(not collapsed)
    if collapsed then
        for _, line in ipairs(block.Lines) do
            line.Icon:Hide()
            line.Text:Hide()
        end
    end
end

local function apply(view)
    local collapsed = ns.db.ui.trackerBlockCollapsed == true
    block.Header.Text:SetText(view.header)
    applyBanner(block.Banner, view)
    local heights = applyLines(block, view.lines)
    local layout = TrackerBlock.layout(heights)
    block.Checks.Bar:SetValue(view.checks.percent)
    block.Checks.Bar.Label:SetText(view.checks.label)
    block.Checks:ClearAllPoints()
    block.Checks:SetPoint("TOPLEFT", block, "TOPLEFT", CHECKS_BAR_LEFT, -layout.barTop)
    setCollapsed(collapsed)
    if collapsed then
        block:SetSize(BLOCK_WIDTH, HEADER_HEIGHT)
        return
    end
    placeLines(block, view.lines, layout)
    block:SetSize(BLOCK_WIDTH, layout.height)
end

--- Puts the block under the tracker (read-only on the tracker: only our own frame is anchored).
function TrackerBlock.reanchor()
    if not (block and attachedTracker) then
        return
    end
    local relativeFrame, relativePoint = TrackerBlock.anchorFor(attachedTracker)
    block:ClearAllPoints()
    block:SetPoint("TOP", relativeFrame, relativePoint, 0, -MODULE_SPACING)
    block:SetPoint("LEFT", attachedTracker, "LEFT", 0, 0)
end

--- Redraws the block, or hides it when the character is not linked, the option is off or the player collapsed the
--- whole tracker (D7). `levelOverride` is the new level inside PLAYER_LEVEL_UP, where UnitLevel can still be old.
--- Does nothing until the block is built.
function TrackerBlock.refresh(levelOverride)
    if not block then
        return
    end
    local level = type(levelOverride) == "number" and levelOverride or UnitLevel("player")
    local view = TrackerBlock.view(ns.Panel.snapshot(), level)
    currentView = view
    if not view or attachedTracker:IsCollapsed() then
        block:Hide()
        return
    end
    TrackerBlock.reanchor()
    apply(view)
    local wasShown = block:IsShown()
    block:Show()
    if not wasShown then
        block.Header.AddAnim:Restart() -- as Blizzard's modules do when they appear
    end
end

--- Collapses the block to its header (or expands it again); kept account-wide.
function TrackerBlock.toggleCollapsed()
    ns.db.ui.trackerBlockCollapsed = not ns.db.ui.trackerBlockCollapsed
    TrackerBlock.refresh()
end

local function onTrackerMoved()
    TrackerBlock.reanchor()
end

local function onTrackerCollapsed()
    TrackerBlock.refresh()
end

--- Official hooks only: HookScript and hooksecurefunc run after Blizzard's code and cannot taint it. The tracker's
--- background shows and hides while the tracker itself stays shown (the first quest is tracked, the last one is
--- untracked), and the anchor depends on it, so it is hooked too.
local function hookTracker(tracker)
    local background = tracker.NineSlice
    for _, target in ipairs({ tracker, type(background) == "table" and background or nil }) do
        pcall(target.HookScript, target, "OnShow", onTrackerMoved)
        pcall(target.HookScript, target, "OnHide", onTrackerMoved)
    end
    if type(hooksecurefunc) == "function" then
        pcall(hooksecurefunc, tracker, "SetCollapsed", onTrackerCollapsed)
    end
end

--- Builds the block once and hooks the tracker. Returns true when the block exists; false when the tracker or one
--- of the templates is missing in this client (the block then simply stays away).
function TrackerBlock.attach()
    if block then
        return true
    end
    local tracker = ObjectiveTrackerFrame
    if type(tracker) ~= "table" then
        return false
    end
    local ok, built = pcall(buildFrame)
    if not ok then
        return false
    end
    block, attachedTracker = built, tracker
    hookTracker(tracker)
    return true
end

local function attachAndRefresh()
    if TrackerBlock.attach() then
        TrackerBlock.refresh()
    end
end

ns.Events.register("PLAYER_ENTERING_WORLD", attachAndRefresh)
ns.Events.register("ADDON_LOADED", function(name)
    if name == "Blizzard_ObjectiveTracker" then
        attachAndRefresh()
    end
end)
ns.Events.register("PLAYER_LEVEL_UP", function(level)
    TrackerBlock.refresh(level)
end)
