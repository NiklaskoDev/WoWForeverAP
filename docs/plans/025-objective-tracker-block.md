# 025 — Archipelago block in the objective tracker

Status: implemented (live-client check pending)
Type: feature
Version impact: minor — a new addon display and one new addon option. Two additive keys in `WoWForeverAP_DB.ui` get defaults on load (no schema bump). No slot data, inbox, apworld or client change. Together with plan 024, the next release would be 0.5.0. No version bump or release without the programmer's word.

## Goal
Programmer's request, verbatim: "Add something like this that gets displayed in the quest objectives when an AP is active and the character is linked". A screenshot of Blizzard's Mythic+ (challenge mode) block in the objective tracker came with it.

The player gets a block in the style of the Mythic+ block, directly under the objective tracker. It shows only while the character is linked and the inbox holds its slot. It contains:
- a header bar with a collapse button;
- a framed banner: goal line, profession rings, a big progress number, a "waiting" count, a trap counter and a goal bar;
- check/bullet lines per check category;
- a framed percentage bar for all checks.

It is display only: no button acts on the game, and nothing is automated.

Out of scope:
- a real Blizzard tracker module (see D1);
- an own Edit Mode system or a movable block (D9 (c) is the alternative);
- clickable lines that open the window or the map;
- live data from the server (the inbox still refreshes only on `/reload`; live changes come from the addon's own outbox);
- new slash commands;
- any apworld or client change.

## Reuse
- `Panel.snapshot()`, `Panel.state(snapshot) == "linked"` and `Panel.headerLines(snapshot)` (`addon/WoWForeverAP/UI/Panel.lua`) give the "linked and AP active" rule, plus the slot and inbox-age lines for the banner tooltip.
- `Inbox.options`, `Inbox.isChecked`, `Inbox.checkedSet`, `DB.outboxIds`, `DB.unsyncedCount` provide the done and waiting counts.
- `Level.goalLevel`, `Level.goalCountsLevel` (`Detect/Level.lua`) and `options.goalKind`, `goalSkill`, `goalLocations` and `startingLevel` (plan 016) provide the goal.
- `Checks.allowedSkill` and `Style.professionIcon` provide the profession rings. `Traps.lines` provides the trap counter and its tooltip.
- `Style` tokens and icons: `Style.ICONS.trap`, `Style.COLORS`, `Style.escape`, `Style.colorize`.
- `UISettings.OPTIONS` / `UISettings.set` and `DB.UI_DEFAULTS` provide the toggle; the settings window builds itself from the list.
- `ns.Events.register` / `tryRegister` handle events. The `Panel.create` pattern (pcall around the build; a missing template means no frame, never an error) is reused as is.
- Blizzard parts (all checked in the 12.1.5 source, `Interface/AddOns/Blizzard_ObjectiveTracker`):
  - template `ObjectiveTrackerModuleHeaderTemplate` (`Blizzard_ObjectiveTrackerModule.xml`): the module header bar, `MinimizeButton`, `Header:SetCollapsed(bool)`, `Header.AddAnim`. Its OnLoad wires the button to `self:GetParent():ToggleCollapsed()` (`ObjectiveTrackerModuleHeaderMixin:OnToggle`), so our block only has to provide `ToggleCollapsed`;
  - template `ScenarioProgressBarTemplate` (`Blizzard_ScenarioObjectiveTracker.xml:57`): the framed blue bar with `.Bar` (StatusBar 0–100) and `.Bar.Label`. It has no OnLoad; its `OnGet` is only called by a module, so we never call it;
  - the atlases of `ChallengeModeBlock` (`Blizzard_ScenarioObjectiveTracker.xml:377-497`): `ChallengeMode-TimerBG-Back`, `ChallengeMode-TimerBG`, `challengemode-timer`, `ChallengeMode-TimerFill`, `ChallengeMode-AffixRing-Sm`, and the line icons `ui-questtracker-tracker-check` / `ui-questtracker-objective-nub` (`Blizzard_ScenarioObjectiveTracker.lua:402,409`);
  - the font objects `ObjectiveTrackerHeaderFont` and `ObjectiveTrackerLineFont` (`Blizzard_ObjectiveTrackerFonts.xml`). `ObjectiveTrackerManager:SetTextSize` re-points them, so our text follows the player's tracker text size. Also `GameFontNormalMed2`, `GameFontHighlightHuge` and `GameFontHighlightSmall2`, as used by the ChallengeModeBlock XML. Their definitions (`Blizzard_Fonts_Shared`) are not in the checkout: the coder runs `git -C /home/user/gethe/wow-ui-source sparse-checkout add Interface/AddOns/Blizzard_Fonts_Shared` and confirms the three names before using them, otherwise falls back to `Style.FONTS.header` / `title` / `meta`;
  - `ObjectiveTrackerFrame` (global, `Blizzard_ObjectiveTracker.xml`), read only: `:IsShown()`, `:IsCollapsed()`, `.Header`, `.NineSlice`.
- New: `UI/TrackerBlock.lua`. Nothing existing draws outside the addon window and the map. A new pure `Checks.categoryCounts` is needed because `Checks.openByZone` and `Checks.openCharacter` return only open checks, not done/total per category.

## Code layout
- `addon/WoWForeverAP/UI/TrackerBlock.lua` (new) — `ns.TrackerBlock`: pure view functions, anchoring, frame build, refresh, event wiring.
- `addon/WoWForeverAP/WoWForeverAP.toc` — add `UI\TrackerBlock.lua` after `UI\MapOverlay.lua`, before `UI\Settings.lua`.
- `addon/WoWForeverAP/Core/Checks.lua` — new `Checks.categoryCounts(slot, pending)`.
- `addon/WoWForeverAP/Core/DB.lua` — `UI_DEFAULTS` gains `trackerBlock = true` (D5) and `trackerBlockCollapsed = false`.
- `addon/WoWForeverAP/UI/Settings.lua` — `OPTIONS` gains the `trackerBlock` entry; `set` refreshes the block.
- `addon/WoWForeverAP/UI/Style.lua` — two colour tokens and `ICONS.checkDone` / `ICONS.checkOpen`.
- `addon/WoWForeverAP/Core/Tracker.lua` — `recordForPlayer` refreshes the block after a new outbox entry.
- `addon/WoWForeverAP/Core/Link.lua` — `linkPlayer` refreshes the block on success.
- `addon/WoWForeverAP/Commands.lua` — `handlers.unlink` refreshes the block on success.
- `addon/WoWForeverAP/Rules/Traps.lua` — `announceEnded` refreshes the block next to `ns.Panel.refresh()`.
- `addon/WoWForeverAP/Locales/enUS.lua`, `deDE.lua` — new keys (list under UI).
- `addon/spec/helpers/wow_stub.lua` — fakes for `hooksecurefunc`, `ObjectiveTrackerFrame`, `HookScript`, `GetStringHeight`.
- `addon/spec/tracker_block_spec.lua` (new); additions in `checks_spec.lua`, `settings_spec.lua`, `db_spec.lua`, `link_spec.lua` / `commands_spec.lua`, `traps_spec.lua`.
- `README.md` — "Unconfirmed": new item "Objective tracker block (plan 025)".
- `apworld/wow_forever/docs/setup_en.md` — one sentence in the paragraph at line 76.
- `CHANGELOG.md` — `[Unreleased]` → Added.

## Data
- No inbox, slot data or schema change.
- `WoWForeverAP_DB.ui` gets two boolean keys, filled in by the existing `ensureTables` loop:
  - `trackerBlock` (default per D5, recommended `true`): the option;
  - `trackerBlockCollapsed` (default `false`): the block's own minimize state, account-wide like the other `ui` keys.

## Interfaces
`Core/Checks.lua`:
- `Checks.categoryCounts(slot, pending) -> { [LocCat] = { done = n, total = n } }`.
  - Covers every location in `slot.locations` whose id decodes (`ns.Ids.tryDecode`).
  - `done` counts locations that are server-checked or in `pending` (a set; may be nil).
  - Only categories with `total > 0` appear. Pure.

`UI/TrackerBlock.lua` (`ns.TrackerBlock`):
- `TrackerBlock.CATEGORY_ORDER`, as locale keys of the line labels in display order:
  - `{ cat = LocCat.QUEST, label = "TRACKER_CAT_QUEST" }`
  - `LEVEL` → `TRACKER_CAT_LEVEL`
  - `PROFESSION_SKILL` → `TRACKER_CAT_PROFESSION`
  - `RECIPE` → `TRACKER_CAT_RECIPE`
  - `AREA_DISCOVERY` → `TRACKER_CAT_AREA`
  - `BOSS` → `TRACKER_CAT_BOSS`
  - `REPUTATION` → `TRACKER_CAT_REPUTATION`
  - `PVP` → `TRACKER_CAT_PVP`
- `TrackerBlock.isWanted(snapshot) -> bool`: true only when all of these hold (D4):
  - `ns.ready`;
  - `snapshot.db.ui.trackerBlock == true`;
  - `ns.Panel.state(snapshot) == "linked"`.
- `TrackerBlock.goal(slot, pending, level) -> { text, value, min, max, current, tooltip }`. `kind = options.goalKind or "level"`.
  - `"level"` (or nil):
    - `goalLevel = ns.Level.goalLevel(slot)`, `start = tonumber(options.startingLevel) or 1`;
    - `text = L.TRACKER_GOAL_LEVEL:format(goalLevel)`, `value = ("%d / %d"):format(level, goalLevel)`;
    - `min = math.min(start, goalLevel - 1)`, `max = goalLevel`, `current = math.min(level, goalLevel)`;
    - `tooltip = L.TRACKER_GOAL_TIP_LEVEL:format(level, goalLevel)`.
  - `"professions"`:
    - `locations = options.goalLocations` (a list; anything else counts as empty);
    - `done` = how many of them are checked or in `pending`;
    - `text = L.TRACKER_GOAL_PROFESSIONS:format(tonumber(options.goalSkill) or 0)`, `value = ("%d / %d"):format(done, #locations)`;
    - `min = 0`, `max = math.max(#locations, 1)`, `current = done`;
    - `tooltip = L.TRACKER_GOAL_TIP_SKILLS:format(done, #locations)`.
  - `"level_and_professions"`: the level fields as for `"level"`, but `text = L.TRACKER_GOAL_BOTH:format(goalLevel, goalSkill)`.
- `TrackerBlock.view(snapshot, level) -> view | nil`. Returns nil unless `isWanted(snapshot)`. Otherwise:
  - `pending = ns.DB.outboxIds(db, slotKey)`;
  - `header = L.TRACKER_HEADER` (D3);
  - `tooltip = { Panel.headerLines(snapshot) }`;
  - `goal = TrackerBlock.goal(slot, pending, level)`;
  - `professions`: one entry `{ icon, tooltip = { name, capLine } }` for each id in `options.professions` with a non-nil `Style.professionIcon`, in order. `capLine` is `L.TRACKER_PROFESSION_LOCKED` when `Checks.allowedSkill` is 0, otherwise `L.TRACKER_PROFESSION_CAP:format(cap)`;
  - `waiting = DB.unsyncedCount(db, slotKey, Inbox.checkedSet(slot))`;
  - `traps = #ns.Traps.lines(db, slotKey)`;
  - `lines`:
    - for `"level_and_professions"` with a non-empty `goalLocations`, first `{ text = L.TRACKER_LINE:format(done, total, L.TRACKER_CAT_GOAL_SKILLS), done = done == total }`;
    - then, for each `CATEGORY_ORDER` entry present in `categoryCounts`, `{ text = L.TRACKER_LINE:format(c.done, c.total, L[label]), done = c.done == c.total }`;
  - `checks = { done, total, percent = total > 0 and math.floor(done * 100 / total) or 0 }`, with `label = L.TRACKER_PERCENT:format(percent)` and `tooltip = L.TRACKER_CHECKS_TIP:format(done, total)`.
- `TrackerBlock.anchorFor(tracker) -> relativeFrame, relativePoint` (pure over frame methods):
  - `tracker:IsShown()`, not `tracker:IsCollapsed()` and `tracker.NineSlice:IsShown()` → `tracker.NineSlice, "BOTTOM"`;
  - `tracker:IsShown()` (collapsed, or nothing under the header) → `tracker.Header, "BOTTOM"`;
  - otherwise → `tracker, "TOP"`. The tracker hides itself when no module has content (`ObjectiveTrackerContainerMixin:Update`, lines 99-109), so the block then takes the tracker's top place.
- `TrackerBlock.attach() -> bool`:
  - Builds the frame once (`pcall`, as `Panel.create`). Returns false when `ObjectiveTrackerFrame` is missing or a template is missing.
  - On first success it hooks, once:
    - `ObjectiveTrackerFrame:HookScript("OnShow", TrackerBlock.reanchor)` and `HookScript("OnHide", TrackerBlock.reanchor)`;
    - `hooksecurefunc(ObjectiveTrackerFrame, "SetCollapsed", TrackerBlock.refresh)`. `SetCollapsed` is reached from the header button (`ToggleCollapsed`) and from `ForceExpand`.
- `TrackerBlock.reanchor()` — `ClearAllPoints`, then:
  - `SetPoint("TOP", relativeFrame, relativePoint, 0, -MODULE_SPACING)`;
  - `SetPoint("LEFT", ObjectiveTrackerFrame, "LEFT", 0, 0)`.
- `TrackerBlock.refresh(levelOverride)` — no-op until attached. Does:
  - `view = TrackerBlock.view(Panel.snapshot(), levelOverride or UnitLevel("player"))`;
  - hides the block when `view` is nil or (D7 (a)) `ObjectiveTrackerFrame:IsCollapsed()`; otherwise reanchors, applies the view and shows it.
  - It plays `Header.AddAnim:Restart()` only when the block goes from hidden to shown, as `ObjectiveTrackerModuleMixin:EndLayout` does.
- `TrackerBlock.toggleCollapsed()` — flips `ns.db.ui.trackerBlockCollapsed`, then `refresh()`. The frame's `ToggleCollapsed` method calls it.
- Events (registered in the file):
  - `PLAYER_ENTERING_WORLD` → `attach()` then `refresh()`;
  - `ADDON_LOADED(name)` with `name == "Blizzard_ObjectiveTracker"` → the same. This covers a client that loads the tracker after us;
  - `PLAYER_LEVEL_UP(level)` → `refresh(level)`. `UnitLevel` can still report the old level in this event.
- Refresh calls added elsewhere, each guarded with `if ns.TrackerBlock then`:
  - `Tracker.recordForPlayer` after `Notify.unsynced`;
  - `Link.linkPlayer` before `return true`;
  - `Commands.handlers.unlink` after `UNLINK_OK`;
  - `Traps.announceEnded` inside `if #ended > 0`;
  - `UISettings.set` when `key == "trackerBlock"`.

**Taint rules for the coder (non-negotiable):**
- Never call `ObjectiveTrackerManager:*`. Never call a container or module method that writes. Never `SetPoint`/`SetParent`/`SetHeight` a Blizzard frame. Never assign a field on a Blizzard table.
- The only allowed touches are reads (`IsShown`, `IsCollapsed`, `.Header`, `.NineSlice`), `HookScript` and `hooksecurefunc`.
- The block is parented to `UIParent` with frame strata `"LOW"` (the tracker's strata), so Alt+Z hides it with the UI. It is never parented to the tracker: see D1.

## Security and user data
None. No secrets. The slot key and other players' names (in the banner tooltip via `Panel.headerLines`) are escaped with `Style.escape`, as in the window. The ToS boundary is unchanged: read-only display, official API, no protected frames.

## UI
Read `docs/ai/ui.md` first. Layout, matching the screenshot and Blizzard's offsets (local constants in `TrackerBlock.lua`):
- **Block**: Frame 260 wide (the tracker template's width), parent `UIParent`, strata LOW, no mouse except the parts below. Height = header + banner + lines + bar + padding, computed in `apply`.
- **Header**: `CreateFrame("Frame", nil, block, "ObjectiveTrackerModuleHeaderTemplate")` at TOPLEFT. `Header.Text:SetText(view.header)`. `Header:SetCollapsed(db.ui.trackerBlockCollapsed)`. When collapsed, only the header shows (like a collapsed module).
- **Banner**, 251×87 at TOPLEFT (0, −(26 + 2)), mouse on, tooltip = `view.tooltip`. Layers as in `ChallengeModeBlock`:
  - BACKGROUND: `ChallengeMode-TimerBG-Back`, then sublevel 1 `ChallengeMode-TimerBG`, both anchored BOTTOM y 13 at atlas size;
  - OVERLAY: `challengemode-timer` with all points set;
  - `GoalLine` (GameFontNormalMed2) TOPLEFT x 28 y −18 = `view.goal.text`;
  - `Value` (GameFontHighlightHuge) below it, y −8, = `view.goal.value`;
  - `Waiting` (GameFontNormal, `Style.COLORS.accent`) LEFT of `Value`'s RIGHT x 6 = `"+" .. waiting`, hidden at 0. Mouse frame with tooltip `L.PANEL_WAITING:format(waiting)`;
  - `Traps` frame, 20×16, at TOPLEFT relative BOTTOMRIGHT x −47 y 43 (Blizzard's DeathCount spot). It holds icon `Style.ICONS.trap` (16×16) and `Count` (GameFontHighlightSmall2), is hidden at 0, and its tooltip on enter is `L.TRAPS_HEADER` plus the live `Traps.lines`;
  - `Bar`: StatusBar 207×13 at BOTTOM y 10, texture atlas `ChallengeMode-TimerFill`, min/max/value from `view.goal`, tooltip `view.goal.tooltip`;
  - profession rings: one 22×22 frame per `view.professions` entry, using `ChallengeMode-AffixRing-Sm` as the border and the profession atlas 20×20 inside. They are placed with Blizzard's `SetUpAffixes` formula (first ring at TOPLEFT of the banner's TOPRIGHT, x = −(28 + 4·(n−1) + 22·n), y −18; each next one at RIGHT + 4). Each has a tooltip. Use a small reuse list, not a pool, because a seed has at most 6 professions.
- **Lines**, starting 2 px under the banner. Each line has:
  - an icon 16×16 at x 22: `Style.ICONS.checkDone` (`ui-questtracker-tracker-check`) when done, `Style.ICONS.checkOpen` (`ui-questtracker-objective-nub`) otherwise;
  - text in `ObjectiveTrackerLineFont` at x 40, right edge −4, colour `Style.COLORS.trackerDone` (999999) when done, `Style.COLORS.trackerOpen` (CCCCCC) otherwise. These are Blizzard's `OBJECTIVE_TRACKER_COLOR` Complete and Normal.
  - Line pitch = `GetStringHeight()` (fallback 12) + 12, as `lineSpacing = 12` in the scenario module.
  - Lines are reused across refreshes (a list of created lines; extra ones hidden).
- **Checks bar**: `CreateFrame("Frame", nil, block, "ScenarioProgressBarTemplate")` at TOPLEFT x 22, 2 px under the last line. `Bar:SetValue(percent)`, `Bar.Label:SetText(view.checks.label)`, tooltip `view.checks.tooltip` (set `Bar` mouse on).
- No animation besides the header's `AddAnim` on first show.
- No new font sizes beyond Blizzard's tracker fonts.
- The template build is wrapped in `pcall`. A missing template or font means no block, never a Lua error.

Locale keys (enUS / deDE; deDE wording per `ui.md`, sentence case):

| Key | enUS | deDE |
|---|---|---|
| TRACKER_HEADER | Archipelago | Archipelago |
| TRACKER_GOAL_LEVEL | Goal: level %d | Ziel: Stufe %d |
| TRACKER_GOAL_PROFESSIONS | Goal: professions at skill %d | Ziel: Berufe auf Fertigkeit %d |
| TRACKER_GOAL_BOTH | Goal: level %d, skill %d | Ziel: Stufe %d, Fertigkeit %d |
| TRACKER_GOAL_TIP_LEVEL | Level %d of %d | Stufe %d von %d |
| TRACKER_GOAL_TIP_SKILLS | %d of %d goal skills reached | %d von %d Zielfertigkeiten erreicht |
| TRACKER_LINE | %d/%d %s | %d/%d %s |
| TRACKER_CAT_QUEST | Quests | Quests |
| TRACKER_CAT_LEVEL | Levels | Stufen |
| TRACKER_CAT_PROFESSION | Profession skills | Berufsfertigkeiten |
| TRACKER_CAT_RECIPE | Recipes | Rezepte |
| TRACKER_CAT_AREA | Areas discovered | Entdeckte Gebiete |
| TRACKER_CAT_BOSS | Bosses | Bosse |
| TRACKER_CAT_REPUTATION | Reputation | Ruf |
| TRACKER_CAT_PVP | PvP | PvP |
| TRACKER_CAT_GOAL_SKILLS | Goal skills | Zielfertigkeiten |
| TRACKER_PERCENT | %d%% | %d %% |
| TRACKER_CHECKS_TIP | %d of %d checks done (waiting ones included) | %d von %d Checks erledigt (wartende mitgezählt) |
| TRACKER_PROFESSION_CAP | Skill allowed up to %d | Fertigkeit erlaubt bis %d |
| TRACKER_PROFESSION_LOCKED | Locked: no tier received yet | Gesperrt: noch keine Stufe erhalten |
| OPT_TRACKER_BLOCK | Show Archipelago progress in the objective tracker | Archipelago-Fortschritt in der Zielverfolgung zeigen |
| OPT_TRACKER_BLOCK_TIP | Shows your goal, traps and checks under the quest objectives while this character is linked. | Zeigt Ziel, Fallen und Checks unter den Questzielen, solange dieser Charakter verknüpft ist. |

## Steps
1. `Checks.categoryCounts` and its specs.
2. `DB.UI_DEFAULTS` keys; `Style` tokens (`COLORS.trackerOpen`, `COLORS.trackerDone`, `ICONS.checkDone`, `ICONS.checkOpen`).
3. Locales (both files, every key).
4. `UI/TrackerBlock.lua`, written in this order:
   - the pure parts: `CATEGORY_ORDER`, `isWanted`, `goal`, `view`, `anchorFor`;
   - the frame: build, `apply`, `reanchor`, `refresh`, `toggleCollapsed`, `attach`;
   - the events.
   Then add it to the TOC.
5. Refresh calls in `Tracker.lua`, `Link.lua`, `Commands.lua`, `Traps.lua`; the `Settings.lua` option and `set` branch.
6. `wow_stub.lua` fakes; `tracker_block_spec.lua` and the other spec additions.
7. README "Unconfirmed" item, the `setup_en.md` sentence, the CHANGELOG line.
8. Run `luacheck addon`, `busted` through `bash scripts/ci.sh`, `ruff check .`, `pytest`.

README item text (under "Unconfirmed", after plan 018's item):
> **Objective tracker block (plan 025).** Checked against the 12.1.5 UI source, unconfirmed for the Forever client:
> - the global `ObjectiveTrackerFrame` with `.Header`, `.NineSlice`, `:IsCollapsed()` and `:SetCollapsed` (hooked with `hooksecurefunc`), `HookScript("OnShow"/"OnHide")`, and that `Blizzard_ObjectiveTracker` is loaded by `PLAYER_ENTERING_WORLD` (otherwise its `ADDON_LOADED` builds the block);
> - the templates `ObjectiveTrackerModuleHeaderTemplate` and `ScenarioProgressBarTemplate`;
> - the font objects `ObjectiveTrackerHeaderFont`, `ObjectiveTrackerLineFont`, `GameFontNormalMed2`, `GameFontHighlightHuge`, `GameFontHighlightSmall2`;
> - the atlases `ChallengeMode-TimerBG`, `ChallengeMode-TimerBG-Back`, `challengemode-timer`, `ChallengeMode-TimerFill`, `ChallengeMode-AffixRing-Sm`, `ui-questtracker-tracker-check`, `ui-questtracker-objective-nub`.
>
> A missing template or tracker means no block, never an error. The block never writes to Blizzard's tracker; it only reads it and hooks it with the official hook functions, so it cannot taint quest item buttons.
>
> Open points for the live check:
> - with `/console taintLog 1`, use a quest item from the tracker in combat with the block shown and confirm no "blocked" message;
> - placement under a long tracker, near the bottom of the screen;
> - collapse and expand, Edit Mode move and text size.

CHANGELOG (`[Unreleased]` → Added): "Objective tracker block (plan 025): while a character is linked and the inbox holds its slot, a block in the style of the Mythic+ block sits under the quest objectives. It shows the goal and its progress, the seed's professions with their allowed skill, checks waiting for /reload, running traps, done/total per check category and a percentage bar of all checks. Checks you did but that still wait for /reload count as done. New option "Show Archipelago progress in the objective tracker" (on by default). Display only; it never changes Blizzard's tracker."

`setup_en.md` line 79, after "...warnings off.": "While a character is linked, a block under the quest objectives shows your goal, running traps and how many checks of each kind are done; the options can hide it."

## Tests
`addon/spec/checks_spec.lua` — `categoryCounts`:
- quests 3 (1 checked, 1 pending, 1 open) and levels 2 (none done) → `{ [QUEST] = { done = 2, total = 3 }, [LEVEL] = { done = 0, total = 2 } }`, no other key;
- `pending` nil → only checked count;
- `slot.locations` missing → `{}`;
- an id that does not decode is ignored.

`addon/spec/tracker_block_spec.lua` (pure part):
- `isWanted`: false when unlinked, when the slot is missing, when `db.ui.trackerBlock` is false, and when `ns.ready` is false; true when linked.
- `view` returns nil in each of those cases.
- `goal`:
  - level goal 60, `startingLevel` 20, level 23 → text `TRACKER_GOAL_LEVEL` 60, value "23 / 60", min 20, max 60, current 23;
  - level above the goal → current clamped to the goal;
  - missing `goalKind` → level;
  - `startingLevel` ≥ goal → min = goal − 1.
- `goal` professions: `goalLocations` of 4, 1 checked and 1 pending → "2 / 4", max 4; empty or non-table → "0 / 0", max 1.
- `level_and_professions` → value is the level, and the first line is the goal-skills line with the right done flag.
- Lines: only present categories, in `CATEGORY_ORDER`; `done` true exactly when complete; text via `TRACKER_LINE`.
- Checks: 2 of 3 → percent 66 (floor), label `TRACKER_PERCENT`; 0 locations → percent 0, no division error.
- Professions: an unknown skill line is skipped; `allowedSkill` 0 → the locked line; a tier received → the cap line.
- `waiting` equals `DB.unsyncedCount`; `traps` equals `#Traps.lines` (one running trap → 1).
- `anchorFor` with fake tracker frames: shown + expanded + NineSlice shown → NineSlice/BOTTOM; collapsed → Header/BOTTOM; shown with NineSlice hidden → Header/BOTTOM; hidden → tracker/TOP.

`addon/spec/tracker_block_spec.lua` (frame part, with the stub):
- No `ObjectiveTrackerFrame` → `attach()` false, no error, no frame. `ADDON_LOADED("Blizzard_ObjectiveTracker")` after the global appears → attached.
- A missing template (`game.missingTemplates["ObjectiveTrackerModuleHeaderTemplate"]`) → `attach()` false, no error.
- Attach hooks once: two `HookScript`s and one `hooksecurefunc` on `SetCollapsed`; a second `attach()` adds none.
- **No writes to Blizzard tables:** record the fake tracker's keys and the fake `ObjectiveTrackerManager`'s keys before attach and refresh, and compare after. Only the stub's hook bookkeeping may differ, and the stub's `hooksecurefunc` records without replacing.
- Linked → block shown, anchored TOP to NineSlice BOTTOM with y −10 and LEFT to the tracker; `GoalLine`, `Value`, lines and bar values match the view; `Waiting` and `Traps` are hidden at 0 and shown with counts.
- Unlinking (`handlers.unlink`) → hidden. Option off via `UISettings.set("trackerBlock", false)` → hidden; on → shown.
- Tracker collapsed, then the `SetCollapsed` hook fires → hidden; expanded → shown (D7 (a)).
- Tracker `OnHide` hook → re-anchored to the tracker TOP.
- `toggleCollapsed` flips `db.ui.trackerBlockCollapsed`; when collapsed, the banner, lines and bar are hidden and the header stays.
- `PLAYER_LEVEL_UP(24)` → value "24 / 60" even when `UnitLevel` still returns 23.
- `Tracker.recordForPlayer` of a seed quest → the quest line count rises and `Waiting` shows 1, without `/reload`.

Other specs:
- `db_spec.lua`: new defaults are present; a non-boolean value is repaired.
- `settings_spec.lua`: the third option `trackerBlock` with its label and default.
- `traps_spec.lua`: a trap ending refreshes the block (spy on `ns.TrackerBlock.refresh`).
- `link_spec.lua` / `commands_spec.lua`: link and unlink refresh the block.
- `locale_spec.lua` must pass unchanged (every enUS key in deDE).
- `package_spec.lua` must pass (new file in the TOC).

## Decisions for the programmer
Resolved 2026-12-01: the programmer accepted every recommendation below (D1-D8 = a). Plans 024 and 025 ship in one PR.
- **D1 Integration approach.** What the 12.1.5 source shows:
  - The tracker takes modules through `ObjectiveTrackerManager:SetModuleContainer(module, ObjectiveTrackerFrame)` and `AssignModulesOrder`. Both are global and callable, but there is no documented addon hook. `ObjectiveTrackerManager:Init` only lists Blizzard's 11 modules, and `SetCanAddModules` is Blizzard-internal.
  - Adding a module from addon code writes into Blizzard tables (`container.modules`, `needsSorting`, `moduleToContainerMap`, the shared `poolCollection` if we acquire frames). It also makes the container's `Update` loop call our functions, so every module after ours lays out tainted:
    - the quest module sets `questLogIndex` attributes on `QuestObjectiveItemButton`s, whose OnClick calls `UseQuestLogSpecialItem`;
    - the container calls `ManageFramePositions()` (`Blizzard_ObjectiveTrackerContainer.lua:111-113`).
    The risk is "action blocked" on quest items in combat and tainted UIParent layout. The same holds for a second container registered with the manager, because `UpdateAll` / `SetTextSize` iterate all containers.
  - The options:
    - (a) **Own frame styled like the block, anchored under the tracker's contents** (this plan). Taint-free: reads and official hooks only. It follows the tracker's moves, Edit Mode position and text size. Cost: it is not inside the tracker's height budget, so under a very long tracker it can reach the screen bottom; it does not truncate like modules do.
    - (b) **Real module** via `SetModuleContainer` with `uiOrder` 0 (at the top, like the scenario block). It looks native: stacking, truncation, collapse-all. But it has the taint risk above, which we cannot rule out without the live client; if it shows, it breaks quest items in combat for players.
    - (c) A free-standing movable frame not tied to the tracker.
  - **Recommend (a).**
- **D2 What each part of the block shows.** The recommendation is the design above; the alternatives are listed per part.
  - Banner "level" line: (a) the goal ("Goal: level 60" / professions / both). Alternatives: (b) the slot name; (c) the current zone and its state.
  - Big number (the timer's place): (a) progress to the goal: "23 / 60" for a level goal, goal skills reached for a profession goal. Alternatives: (b) checks done "128 / 412" (this would duplicate the bottom bar); (c) the time left of the longest running trap in mm:ss, the only real timer, empty most of the time.
  - Small orange number next to it: (a) checks waiting for `/reload`. Alternatives: (b) care packages available; (c) nothing.
  - Death counter: (a) running traps, with the trap icon and their time left in the tooltip. Alternatives: (b) care packages; (c) nothing.
  - Affix rings: (a) the seed's professions, with the allowed skill in the tooltip. Alternative: (b) none.
  - Banner bar: (a) the goal progress, matching the big number.
  - Check/bullet lines: (a) done/total per check category across the seed (Quests, Levels, Profession skills, Recipes, Areas, Bosses, Reputation, PvP; only those in the seed), plus "Goal skills" for a level-and-professions goal. Alternatives:
    - (b) the categories of the current zone (quests, areas, bosses there) plus its lock state. This is more useful while questing, but needs zone events, `Warnings.zoneOf` and a per-zone count, and shows nothing in cities and dungeons;
    - (c) the next open quests by name.
  - Bottom bar: (a) all checks done in percent.
  - What counts as done: (a) server-checked plus waiting in the outbox, so lines tick the moment you finish something, although the inbox only refreshes on `/reload`. Alternative: (b) server-checked only, like the window's progress bar; nothing moves until `/reload`.
  - **Recommend (a) for every part.**
- **D3 Header title.** (a) "Archipelago"; (b) the slot name; (c) "Archipelago: <slot>" (long slot names get cut at 200 px by the template). The slot and inbox age are in the banner tooltip either way. **Recommend (a).**
- **D4 When it hides.**
  - (a) It shows only when the option is on and `Panel.state == "linked"`. It hides when unlinked, when the inbox lacks the slot ("missing") and when there is no inbox. The window and the chat already explain those states.
  - (b) As (a), but for "missing" it shows a one-line block "Slot not in the inbox; start the client and /reload".
  - **Recommend (a)**, the literal "AP is active and the character is linked".
- **D5 Settings toggle and default.** One checkbox, "Show Archipelago progress in the objective tracker", in Options > AddOns > WoWForeverAP. Default (a) on, like the map overlay and the warnings, or (b) off. **Recommend (a)**: the request is for it to be displayed.
- **D6 Own minimize.** (a) The template's minimize button collapses the block to its header, saved account-wide (`ui.trackerBlockCollapsed`); (b) no own minimize, only the option. **Recommend (a)**: it matches every Blizzard module header.
- **D7 Tracker collapse-all.** (a) It hides when the player collapses the whole tracker and returns on expand, as Blizzard modules do (`ObjectiveTrackerModuleMixin:EndLayout` hides modules of a collapsed container). Alternative: (b) it stays visible under the tracker header. **Recommend (a).**
- **D8 Placement relative to the tracker** (only with D1 (a)).
  - (a) Under the tracker's contents (anchor to `NineSlice` BOTTOM). When the tracker is empty and hidden, it takes the tracker's top position.
  - (b) Left of the tracker's top.
  - (c) Free, movable, saved position.
  - A place *above* the quests, like the real scenario block, needs moving Blizzard's frames, which taints. **Recommend (a).**

## Risks / follow-ups
- Not verifiable here: whether Forever loads `Blizzard_ObjectiveTracker` at all, and whether `GameRule ObjectiveTrackerDisabled` is active. Both cases are guarded and lead to no block. The live check list is in the README item.
- With D8 (a), a tracker that fills the screen pushes the block off the bottom; it does not shrink like a module. The follow-up would be D8 (c), not D1 (b).
- `hooksecurefunc(ObjectiveTrackerFrame, "SetCollapsed", ...)` hooks the instance method. If Blizzard renames it, the block stops following collapse-all; `IsCollapsed` is still read on every refresh.
- Trap minutes are only in the tooltip and are read live on hover, so the 10-second ticker does not have to redraw the block.
- Plans written in parallel that edit `Tracker.recordForPlayer`, `Link.linkPlayer`, `Traps.announceEnded` or `UISettings.OPTIONS` will conflict; the second to land rebases.
- Result (commits 44af679, 0eb5ae3): the block is the addon's own frame; it only reads the tracker and uses `HookScript` / `hooksecurefunc`. A spec pins that no Blizzard frame or table is written.
- Deviations recorded by the coder: `.luacheckrc` gains `hooksecurefunc` and `ObjectiveTrackerFrame`; the checks bar is driven through its inner StatusBar (`Bar.Bar`), whose icon parts are hidden; a pure `TrackerBlock.layout` computes line tops and the block height (4 px bottom padding); the templated frames are built first.
- Review fix (0eb5ae3): the block also hooks OnShow/OnHide of `ObjectiveTrackerFrame.NineSlice`, so it re-anchors when the tracker's contents appear or vanish while the tracker stays shown (four HookScripts plus the `SetCollapsed` hook); the header and body switch only when the collapsed state changes.
- Accepted minor review notes: when a template is missing, `attach` retries on every loading screen and can leave a few hidden half-built frames each time (only on clients without the templates); `GetStringHeight() or fallback` never takes the fallback in the live client (lines are never empty).
