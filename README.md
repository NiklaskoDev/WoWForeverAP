# WoWForeverAP

An [Archipelago](https://archipelago.gg) multiworld game for World of Warcraft: Forever. Zones and
profession tiers are shuffled into the item pool; quest turn-ins, character levels and profession
skill milestones are the checks, plus optional dungeon bosses, map-area discoveries, reputation standings,
PvP milestones and learned recipes. It doubles as a guided way to level alts and professions.

Several characters (one account or many players) can link to one slot; their checks are merged by the
Archipelago server and unlocks apply to every linked character.

Universal Tracker support: the slot data carries every option, so the community tracker shows the checks in
logic without a YAML (see the setup guide).

This project is not affiliated with, endorsed by or sponsored by Blizzard Entertainment. World of
Warcraft is a trademark of Blizzard Entertainment, Inc.

## Terms of Service boundary

Binding for the whole project:

- The addon uses only the official in-game Lua API. It never automates actions, never casts, moves,
  buys or sends anything for the player.
- The client never reads game memory, never touches network traffic, never sends keystrokes or input
  to the game, never triggers `/reload` and never starts or stops the game.
- Game to client: the client reads `WTF/Account/*/SavedVariables/WoWForeverAP.lua`, which the game
  writes on `/reload`, logout or exit.
- Client to game: the client writes only `Interface/AddOns/WoWForeverAP_Inbox/Inbox.lua`, which the
  game loads on the next player-initiated `/reload` or login. This is the same pattern as the TSM
  desktop app and WeakAuras Companion.
- The optional Recorder addon only listens to game events and reads the same official in-game API. It writes
  nothing but its own SavedVariables file `WoWForeverAP_RecorderDB`, which the game saves on `/reload` or
  logout, and it never calls anything that acts, changes a setting or sends something (see "Data recorder").
- Unlocks and restrictions are honor-system rules shown to the player. No in-game goods, gold or
  services are produced by the tool.

## Setup and play

Install guide: [`apworld/wow_forever/docs/setup_en.md`](apworld/wow_forever/docs/setup_en.md). Rules and what is
randomised: [`apworld/wow_forever/docs/en_World of Warcraft Forever.md`](apworld/wow_forever/docs/en_World%20of%20Warcraft%20Forever.md).
In short: play, `/reload`, the client sends your checks, `/reload` again to receive unlocks.

## Data and sources

Game data lives in `apworld/wow_forever/data/*.csv`; each file names its sources in leading `#` comment lines.

- **WoW_ClassicUIResources** ([Hoizame/WoW_ClassicUIResources](https://github.com/Hoizame/WoW_ClassicUIResources)):
  Classic client UiMap, SkillLine, Map, Faction and BattlemasterList tables, the source of zone, profession,
  instance, faction and battleground ids and names. The repository has no licence file; only Blizzard's ids and
  names are taken from it, no code or text. Credit to its author.
- **AllTheThings** ([ATTWoWAddon/AllTheThings](https://github.com/ATTWoWAddon/AllTheThings), MIT): Forever map ids
  (used to cross-check zone ids, and for Zephra's Isle) and, since plan 005, `quests.csv`: the file is generated
  from the Forever database (`.contrib/.db/forever/zones`) at the commit pinned in `tools/att_version.txt`
  (quest ids, titles, levels, prerequisites, faction and zones). The generator keeps the quests of the zones in
  `zones.csv` that characters of any race and class can do and leaves out class and race quests, repeatable
  quests, breadcrumbs, profession and reputation quests, quests that lock out others, and quests whose giver or
  objectives are in a city or dungeon (`tools/import_att.py`, plan 005). Its report lists every exclusion.
- **Extra check categories (plan 004).** `instances.csv`: instance ids and names from the Classic Map table
  (Hoizame), entrance zone and entry level from the Forever dungeon files of AllTheThings (`.contrib/.db/forever/dungeons & raids`).
  `discoveries.csv`: the exploration areas of the AllTheThings Forever database (`.config/exploration/*` and the
  `.config/.wago` AreaTable and UiMapAssignment exports). `reputations.csv`: Classic Faction table (Hoizame).
  `pvp.csv`: battleground map ids and minimum levels from the Classic Map and BattlemasterList tables (Hoizame).
  `encounters.csv`: Blizzard client table DungeonEncounter (WoW Forever build 1.60.1.71139), exported from
  [wago.tools](https://wago.tools); only Blizzard's ids and names are used. The raw export is kept in
  `tools/data/wago/` (dev only, not in the apworld or addon zip) and `tools/import_encounters.py` generates the file
  from it (plan 026).
- **Recipe checks (plan 017).** `recipes.csv` and `recipe_sources.csv` are generated from the AllTheThings Forever
  database (MIT, AllTheThings contributors) at the pinned commit by `tools/import_recipes.py`: the recipe list and
  skills from `.config/exports/Skill Level Requirements.lua`, the trainer lists from `.config/structures` and
  `profession db`, the recipe items from the zone and dungeon files, and `.config/.wago` SkillLineAbility,
  ItemXItemEffect and ItemEffect for the skill lines and the item-to-spell link. The report (`data_capture/recipe_report.txt`)
  lists everything left out.
- Zone level ranges (adjusted to ATT's quest levels, plan 021) and profession tier limits start from commonly published Classic Era values.

`addon/WoWForeverAP/Data/Generated.lua` is generated from these CSVs by `tools/gen_addon_data.py`; never edit
it by hand. The same tool writes the "Item reference" section of the game guide between its generated markers
(`apworld/wow_forever/docs/`); never edit that part by hand.

## Unconfirmed

Everything below was set without access to the live Forever client and **must be confirmed there before the
first release** (plan 001, decisions D1 and D2). Nothing here is hidden behaviour: each item is a value or a
data file that may turn out wrong.

Client facts (D2):

- Confirmed 2026-11-17 by the programmer: the Forever game folder is `_forever_` inside the World of Warcraft
  install (for example `D:\World of Warcraft\_forever_`). No code depends on it; the client uses the folder set with `/wowpath`.
- Confirmed 2026-11-17 by the programmer in the live Forever client: `GetBuildInfo()` returns "1.60.1", "70938",
  "Nov 12 2026", 16001, so both TOCs declare `## Interface: 16001` (the addon targets Forever only). `GetProfessions()`
  exists and returned 5 slot indices (the addon reads up to 6 positions).
- Confirmed 2026-11-17 by the programmer in the live Forever client: `GetProfessionInfo(index)` returns the rank as
  3rd and the skill line id as 7th value (e.g. Tailoring: rank 135, skill line 197), as the addon reads them.
- **Rest of the API.** Forever (build 1.60.1, interface 16001) shares the Mainline API shape; every call was checked
  against Blizzard's 12.1.5 UI source. `GetProfessions` and `GetProfessionInfo` are confirmed in the live client (above);
  still unconfirmed there: `C_TradeSkillUI.GetProfessionInfoBySkillLineID` (profession fallback and localised
  profession names), `C_Map.GetMapInfo` (localised zone names), `C_QuestLog.GetTitleForQuestID`, `C_Map.GetMapLevels` and
  `C_Map.GetBestMapForUnit` (Recorder addon), and the events `QUEST_TURNED_IN`, `PLAYER_LEVEL_UP`,
  `SKILL_LINES_CHANGED`. A missing profession API shows one chat warning; if the client is Classic-style, the
  `Detect/*` files change (`GetSkillLineInfo` is not implemented: it does not exist in 12.x).
- **Recorder addon (plan 027).** Checked against the Forever UI source of build 1.60.1.71619, unconfirmed in the
  live game. Documented in the generated API documentation but not called by Blizzard's UI (the recorder guards
  each and uses a fallback): `C_PvP.GetLevelUpBattlegrounds` (fallback: the level scan with `canEnter`),
  `C_MerchantFrame.GetItemInfo(i).spellID` (fallback: the item's name and `C_Item.GetItemSpell`) and
  `UnitCreatureID` (not used: the id is read from `UnitGUID`). Called by Blizzard's UI in a form the recorder
  copies, and still unconfirmed on this client: `EJ_GetEncounterInfoByIndex(index, journalInstanceID)` (the
  recorder accepts a row only when the 6th return equals the instance it asked for), `C_LFGList.GetActivityInfoTable`
  and `GetAvailableActivities`, `C_QuestLine.RequestQuestLinesForMap` and `GetAvailableQuestLines`,
  `C_Trainer.GetTrainerType` with `C_TooltipInfo.GetTrainerService`, `C_TradeSkillUI.GetFilteredRecipeIDs` and
  `GetRecipeSourceText`, and the events `ENCOUNTER_START`, `ENCOUNTER_END`, `BOSS_KILL`, `QUESTLINE_UPDATE`,
  `LFG_LIST_AVAILABILITY_UPDATE` and `FACTION_STANDING_CHANGED`. The TOC line `## Interface: 16001, 16002` (a
  comma list, plan 027 D8) is unconfirmed: if the client ignores the second value the addon loads exactly like
  `16001` and is only marked out of date after a client patch. Whether the saved-variable size limit is ever
  reached (`SAVED_VARIABLES_TOO_LARGE`) is also unknown; the caps keep a file at about 2.5 MB, 6 MB at most.
- **Economy warnings (plan 002).** Checked against the Gethe/wow-ui-source mirror (live branch, 12.x),
  unconfirmed for the Forever client: the event `PLAYER_INTERACTION_MANAGER_FRAME_SHOW` and
  `Enum.PlayerInteractionType` members `Auctioneer`, `MailInfo`, `TradePartner`, `GuildBanker` and
  `AccountBanker`; `C_EventUtils.IsEventValid`; `UIErrorsFrame:AddMessage`. When the enum or the event is
  missing the addon falls back to `AUCTION_HOUSE_SHOW`, `MAIL_SHOW`, `TRADE_SHOW` and `GUILDBANKFRAME_OPENED`
  (no fallback exists for the account bank) and skips an event the client refuses to register.
- **In-game UI (plan 003).** Checked against the same 12.x mirror, unconfirmed for the Forever client:
  `ButtonFrameTemplate`, `PanelTabButtonTemplate`, `WowScrollBoxList`, `MinimalScrollBar`, `UIPanelButtonTemplate`,
  `CreateScrollBoxListLinearView`, `ScrollUtil.InitScrollBoxListWithScrollBar`, `CreateDataProvider`,
  `PanelTemplates_SetNumTabs` / `PanelTemplates_SetTab`, `ButtonFrameTemplate_HidePortrait` (a missing template
  makes `/wfap` print one chat line instead of opening the window); `WorldMapFrame:AddDataProvider` with
  `MapCanvasDataProviderMixin` and `RegisterDataProviderOnUpdate`, `C_Map.GetMapInfo`, `Enum.UIMapType` (the
  overlay is skipped when one is missing; zone shapes: see "Map overlay zone shapes" below);
  `RaidWarningUtil.AddMessage` (falls back to the deprecated `RaidNotice_AddMessage`, then `UIErrorsFrame`, then
  chat); `Settings.RegisterVerticalLayoutCategory` / `RegisterProxySetting` /
  `CreateCheckbox` / `RegisterAddOnCategory` / `OpenToCategory` (without them the options stay at their
  defaults); the events `ZONE_CHANGED_NEW_AREA` and `PLAYER_ENTERING_WORLD`. Also unconfirmed: the frame level of
  the map overlay (above the map art, below pins) and that the window may open in combat (it has no protected
  frames).
- **Window look.** Each texture is used by Blizzard's own 12.1.5 UI, unconfirmed for the Forever client's art:
  the icon atlases `QuestNormal`, `VignetteKill`, `Waypoint-MapPin-Untracked`, `bags-greenarrow`,
  `questlog-questtypeicon-pvp`, `questlog-questtypeicon-questfailed` and the profession icons
  `worldquest-icon-<profession>`; `Options_List_Hover` (row highlight), `Options_HorizontalDivider` (line under a
  section header) and `Interface\TargetingFrame\UI-StatusBar` (progress bar). A missing atlas leaves an empty
  space, never an error. Also `ScrollBoxListLinearView:SetElementExtentCalculator` (taller section headers; without
  it every row is 22 px) and `Region:GetPointByName` (the list's left edge).
- **Map overlay zone shapes (plans 010, 013).** Checked against the 12.1.5 UI source, unconfirmed for the Forever
  client: `C_Map.GetMapInfoAtPosition(mapID, x, y)` (the zone under a point; the addon samples a 480 x 321 grid
  once per continent and session, about 154,000 calls, and calls it again for the tooltip on every frame the
  cursor is over the map) and `debugprofilestop()` (only differences between two calls are used, never
  `debugprofilestart`). The sampling is spread over frames: each frame of the map's data-provider `OnUpdate`
  (`RegisterDataProviderOnUpdate`) samples rows until `MapShapes.FRAME_BUDGET_MS` (4 ms) has passed, at least one
  row, or `FALLBACK_ROWS_PER_STEP` (4) rows when the clock is missing; without the per-frame hook it is sampled
  at once. Nothing is drawn until a continent is finished. Without the APIs the overlay draws nothing. The zone
  highlight art (`C_Map.GetMapHighlightInfoAtPosition`) was removed after the 1.60.1 check, where it rendered
  as dark rectangles (plan 013). Open points for the live check: the time until the fills appear on the first
  open (estimate 1-4 s) and whether the map stays smooth while sampling (lower `FRAME_BUDGET_MS` if not, raise it
  if the wait is too long); that closing the map or switching continents mid-sampling resumes without errors; that
  the finer edges (about 0.2 % of the map) are visible and never overlap; holes over cities and sub-zones the zone
  lookup reports instead of the zone, and fills over coastal water (known); whether the tooltip matches the zone
  under the cursor; and the banners on a locked and a not-in-seed zone map.
- **Extra check categories (plan 004).** Checked against the Gethe/wow-ui-source mirror (live branch, 12.1.5),
  unconfirmed for the Forever client: the event `ENCOUNTER_END` (payload encounterID, encounterName,
  difficultyID, groupSize, success; the addon reads encounterID and success and ignores anything that is not a
  kill); `C_MapExplorationInfo.GetExploredAreaIDsAtPosition(uiMapID, position)` (read with the position from
  `C_Map.GetPlayerMapPosition`, as Blizzard's `MapUtil` does) and `C_Map.GetAreaInfo` for the events
  `ZONE_CHANGED`, `ZONE_CHANGED_INDOORS` and `ZONE_CHANGED_NEW_AREA`; the event `UPDATE_FACTION` and
  `C_Reputation.GetFactionDataByID(id).reaction` (4 neutral, 5 friendly ... 8 exalted); `GetPVPLifetimeStats()`
  (first return: lifetime honorable kills) and the event `PLAYER_PVP_KILLS_CHANGED`; the battleground winner from
  `PVP_MATCH_COMPLETE(winner)` (0 Horde, 1 Alliance; documented in 12.x) and from `UPDATE_BATTLEFIELD_STATUS` plus
  `GetBattlefieldWinner()` (used by Blizzard's UI but not in the generated API documentation); the battleground
  is the instance id `GetInstanceInfo()` returns. Every one of them is guarded: a missing or failing API means no
  check, never an error. An event the client does not know is skipped (`C_EventUtils.IsEventValid`). Also
  unconfirmed: that `ENCOUNTER_END` fires for the Classic dungeon bosses of Forever at all, and that the 12.x
  "secret value" restrictions leave its payload readable.
- **Recipe checks (plan 017).** Checked against the 12.1.5 UI source, unconfirmed for the Forever client: the events
  `NEW_RECIPE_LEARNED` (recipeID, recipeLevel, baseRecipeID), `LEARNED_SPELL_IN_SKILL_LINE` (spellID,
  skillLineIndex, isGuildPerkSpell) and `TRADE_SKILL_LIST_UPDATE`; `C_SpellBook.IsSpellKnown(spellID)` for recipe spells;
  `C_TradeSkillUI.GetRecipeInfo(spellID).learned` without an open trade skill window; `C_Spell.GetSpellName(spellID)` for
  the display name. A recipe counts when one of the two events fires for it or when a scan (on `SKILL_LINES_CHANGED`
  and `TRADE_SKILL_LIST_UPDATE`) finds it known although it was not known at link time. If neither event fires and
  both "known" APIs answer false for trade skill recipes, recipe checks cannot be detected: test this in the live
  client before enabling `recipe_checks` in a release. Without any answering API only the events count, and a
  recipe known at link time is then not recognised as old. All calls are guarded and an unknown event is skipped.
- **Trap items (plan 018).** Checked against the 12.1.5 UI source, unconfirmed for the Forever client: the events
  `PLAYER_MOUNT_DISPLAY_CHANGED` (read with `IsMounted()`), `UNIT_SPELLCAST_START` (unitTarget, castGUID, spellID; the
  hearthstone spell id 8690 is the one Blizzard's own tutorial code compares against) and `TAXIMAP_OPENED`, plus
  `C_Timer.NewTicker` (the 10-second play-time counter) and `GetTime()`. Every one is guarded: an event the client does
  not know is skipped (`C_EventUtils.IsEventValid`, then `pcall` on registration) and only loses its warning, never the
  prompt; the `UNIT_SPELLCAST_START` payload can be a restricted ("secret") value in 12.x, so the comparison is
  wrapped in `pcall`. Not covered by design: hearthstone toys and other teleports home use other spell ids. Traps
  only read and warn; the addon never dismounts, cancels a cast or closes the flight map. Open points for the live
  check: that each of the three events fires in Forever, that the 10-second ticker keeps running while the window
  is closed, and the trap durations (30 and 60 minutes of play) as game design values.
- **Objective tracker block (plan 025).** Checked against the 12.1.5 UI source, unconfirmed for the Forever client:
  - the global `ObjectiveTrackerFrame` with `.Header`, `.NineSlice`, `:IsCollapsed()` and `:SetCollapsed` (hooked with
    `hooksecurefunc`), `HookScript("OnShow"/"OnHide")`, and that `Blizzard_ObjectiveTracker` is loaded by
    `PLAYER_ENTERING_WORLD` (otherwise its `ADDON_LOADED` builds the block);
  - the templates `ObjectiveTrackerModuleHeaderTemplate` and `ScenarioProgressBarTemplate`;
  - the font objects `ObjectiveTrackerHeaderFont`, `ObjectiveTrackerLineFont`, `GameFontNormalMed2`,
    `GameFontHighlightHuge`, `GameFontHighlightSmall2`;
  - the atlases `ChallengeMode-TimerBG`, `ChallengeMode-TimerBG-Back`, `challengemode-timer`,
    `ChallengeMode-TimerFill`, `ChallengeMode-AffixRing-Sm`, `ui-questtracker-tracker-check`,
    `ui-questtracker-objective-nub`.

  A missing template or tracker means no block, never an error. The block never writes to Blizzard's tracker; it only
  reads it and hooks it with the official hook functions, so it cannot taint quest item buttons. Open points for the
  live check:
  - with `/console taintLog 1`, use a quest item from the tracker in combat with the block shown and confirm no
    "blocked" message;
  - placement under a long tracker, near the bottom of the screen;
  - the block moving up and down when the first quest is tracked and the last one is untracked (the tracker stays
    shown, only its background shows and hides);
  - collapse and expand, Edit Mode move and text size.
- **Profession goal and existing character (plan 016).** Checked against the 12.1.5 UI source, unconfirmed for the
  Forever client: `C_QuestLog.IsQuestFlaggedCompleted(questID)` (the link counts how many quests of the seed the
  character has already completed; without the API the count is skipped silently). Open point for the live check:
  that the 12.x "secret value" rules (`SecretArguments = "AllowedWhenUntainted"` in the API documentation) leave
  the call usable from the addon at link time.
- **`## AddonCompartmentFunc`** and the `StaticPopup` link prompt (button3 / `OnAlt`) are Mainline features.

Provisional data files:

- `zones.csv`: ids and names from the Classic UiMap table; level ranges and factions from published Classic
  Era values; Zephra's Isle (2521) from AllTheThings (its 1-12 range is provisional: ATT's quest levels there are
  2-8). Riverglades (2548, plan 028): its 36-44 range is the lowest and highest client area level
  (`AreaTable.ExplorationLevel`) of its 14 exploration areas, not an ATT quest level, and both factions can enter it.
  Cities, battlegrounds, dungeons and the other new Forever zones (Mount Hyjal 2482, Shen'dralas 2652) are not in
  the data yet. Plan 021 adjusted 13 ranges with the rule in `tools/import_att.py`
  (report section 4): quest levels more than 10 outside a zone's range are ignored, the minimum moves to the 10th
  percentile of ATT's quest levels when more than 2 off (never in a start zone), the maximum is only raised to the
  90th percentile (a quest level is a minimum level, so zone maxima are only a lower bound); the result stays
  provisional until checked in the live client. Report sections 6 and 7 of `tools/import_att.py` (plan 028)
  compare the zone ranges with the client's area levels and the zone of every discovery area with the client's area
  tree; they only report, and need the pinned ATT checkout.
- `quests.csv`: generated from the AllTheThings Forever database (about 1,700 quests, 1,000 to 1,100 per faction), which is
  community-maintained and partly unverified for Forever; the ids, levels, prerequisites and the leaving-out rules
  need a check in the live client. `req_level` is ATT's minimum level (the zone's minimum when ATT has none).
  Prerequisites with several alternatives are read as all-required. Quests in cities and dungeons, class and race
  quests are not in the data until a later plan adds those zones or options.
- `professions.csv`: Classic SkillLine ids and the profession set.
- `profession_tiers.csv`: Classic ranks (75/150/225/300) and trainer level requirements, not machine-verified. The
  ATT report confirms the rank names and the skill at which each rank is learnable; ATT has no character-level
  requirement for a tier, so `required_level` stays a design value.
- `material_brackets.csv`: a game-design approximation, not game data; tune freely.
- `releases.csv`: only the launch release (2026-11-04) is confirmed. Later releases are added once their date
  is confirmed.
- `instances.csv`: Classic Era dungeons with an entrance in a zone of `zones.csv` (14 rows); entry levels are
  ATT's recommended levels. Left out: Ragefire Chasm and The Stockade (city entrances), Blackrock Depths and
  Spire, Stratholme, the new Forever instances and **all raids** (their release date, 9 Dec 2026, has a single
  source and is unconfirmed; `releases.csv` has no later release yet).
- `encounters.csv`: 114 dungeon bosses of the 14 instances, generated from the client's DungeonEncounter table
  (`tools/import_encounters.py`). Only one id has been seen live (3493, Hall of Thanes, which is not in the file).
  The difficulty choice is unconfirmed: rows with DifficultyID 0 or 1 are kept and the 198, 201 and 215 rows
  (Season of Discovery raid versions of Blackfathom Deeps, Gnomeregan and the Temple of Atal'Hakkar) are left
  out. Rare and summoned bosses are left out too (`EXCLUDED` in the tool). Record those
  dungeons and a classic one with the Recorder addon (`evidence_encounters.csv` has one row per difficulty) to
  confirm; the boss category stays off by default until then.
- `discoveries.csv`: 620 exploration areas taken from the ATT Forever exploration data (a mix of points harvested
  in the game and positions estimated from the WorldMapOverlay table); each area is on the zone map of its
  top-level parent area (plan 028: the 14 areas of Riverglades, three of them moved there from Burning Steppes and
  Badlands, and six areas more than 5 levels above their zone's maximum removed). Whether every one of them can be
  discovered by walking is unconfirmed.
- `reputations.csv`: twelve Classic factions (the capital cities, Gnomeregan Exiles, Darkspear Trolls and the four
  Steamwheedle Cartel towns); the home zone and the level per standing are a game-design approximation, not game
  data. Whether Forever has the same faction set is unconfirmed.
- `pvp.csv`: game-design milestones (honorable kills) and the three Classic battlegrounds; whether battlegrounds
  are open at launch is unconfirmed (the category is off by default).
- `profession_materials.csv`: a game-design approximation (which source supplies the main material of each
  crafting profession per skill bracket, and the gathering skill it needs), not game data; tune freely.
- `misc_items.csv`: our own filler and care package ids; permanent once released.
- `traps.csv` (plan 018): our own trap ids, names and durations (`ends`, `minutes`); ids are permanent once released, the
  durations are game-design values to tune.
- `recipes.csv` / `recipe_sources.csv` (plan 017): generated from ATT's Forever database, which is community-maintained
  and, for the new Forever professions, partly marked TODO upstream; every recipe, its skill and its trainer, vendor
  or drop is only as good as ATT's. Kept: 976 recipes with 1,195 source rows (trainer recipes 422, vendor 296,
  zone drop 220, dungeon drop 55, counted once per kind). Left out and listed in the report: world (random) drops, quests, reputation
  and currency vendors, holiday and event items, Merchant's Favor recipes, specialisation trainers and the 39 recipes
  the game teaches by itself (`AcquireMethod`; some are in ATT's trainer lists and may be trainable in Forever: check
  and add later). Capital-city vendors count as always open and trainers as always reachable (like the profession
  tier logic); Artisan trainers in Swamp of Sorrows and Feralas are not tied to zone items. Vendor recipes in the new
  zones outside `zones.csv` (Mount Hyjal, Shen'dralas) are left out.

The Recorder addon (below) and `python tools/import_capture.py <WoW folder>` are the intended way to confirm and
replace the provisional rows: the importer writes review files in the shipped schemas, evidence files and a
`compare_report.txt` into `data_capture/`. Plan 001 step 16 (a manual live-client run: link, turn in a quest,
`/reload`, check sent, inbox written, `/reload`, item shown) is also still open.

## Data recorder (optional addon)

`WoWForeverAP_Recorder` is a separate addon for people who want to help confirm the game data. It works
without WoWForeverAP and WoWForeverAP works without it; both can run side by side. It replaces the old
`/wfap capture` command, which is gone (capture data already saved by it is still read by the importer).

What it records, per client language and only the game's own data:
- maps (names, parents, levels, entrances, the level of the mobs you meet, whether a zone is friendly or hostile
  to your faction), quests (title, level, who offers and takes them, zones, quest lines, which quests you had
  finished when one appeared), dungeon and raid journal, dungeon finder activities, battlegrounds, bosses you
  fight with difficulty and group size, explored areas, professions with their trainers, vendors and recipe
  sources, learned recipes, and reputations with the zones where you gain them;
- the client build, and for each source whether it ran, was empty or the game did not offer the call.

About your character it stores the level, faction, race and class, only as the lowest level seen and as sets per
record (for example which races saw a quest), never together with a name.

What it never records: character names, realm, guild, GUIDs of players, chat, gold, inventory, other players'
names (a quest shared by a player has no giver) or anything the game hides from addons (secret values are
skipped). It adds no command, window, sound or chat output, and it only reads: it does not select anything
in the journal, expand a reputation header or change a filter. There is one request: after a zone change it asks
for that zone's quest list with the same call the world map makes (at most once per 30 seconds, never for a
continent or world map).

Install: unzip `WoWForeverAP_Recorder-<version>.zip` into `_forever_/Interface/AddOns`, play, then log out or
`/reload`. The recording is `WTF/Account/<account>/SavedVariables/WoWForeverAP_Recorder.lua` (2.5 MB typically,
6 MB at most). Hand it over by sending that file, or run the importer yourself:

```
python tools/import_capture.py "D:\World of Warcraft\_forever_" --out data_capture
```

It writes review files in the shipped CSV schemas (`zones.csv`, `quests.csv`, `encounters.csv`, `discoveries.csv`,
`instances.csv`, `professions.csv`, `recipes.csv`, `recipe_sources.csv`), `evidence_*.csv` with every recorded
field, `sources.csv` and `compare_report.txt` (what the recording confirms, contradicts or adds against the
shipped CSVs). Nothing is copied into the apworld automatically: check the rows, then copy them over (a leading `'`
in front of `=`, `+`, `-` or `@` was added for spreadsheets: remove it first). Only English (enUS) recordings fill
name columns; other languages are kept in `name_local`. Details: `docs/plans/027-data-recorder-addon.md`.

## Development

```
bash scripts/setup_ap.sh     # clone the pinned Archipelago release into .ap/ and link the apworld
pytest                       # Python tests
ruff check .                 # Python lint
bash scripts/ci.sh           # Lua lint/tests (luacheck, busted), generated-data check, packaging
python tools/gen_addon_data.py   # regenerate Generated.lua and the guide's item reference after changing a CSV
bash scripts/fetch_att.sh    # clone AllTheThings at the commit in tools/att_version.txt into .att/ (dev only)
python tools/import_att.py   # regenerate quests.csv from it; the review report goes to data_capture/att_report.txt
python tools/import_att.py --check   # exit 1 when quests.csv differs from what the import would write
python tools/build.py        # dist/wow_forever.apworld, dist/WoWForeverAP-<version>.zip and dist/WoWForeverAP_Recorder-<version>.zip
```

Python 3.12 is what CI uses; Archipelago supports 3.11 to 3.13.

Releasing: prepare the release commit on `main` as `docs/ai/versioning.md` §Release steps 3 to 5 describe (`VERSION`, the
changelog section, a merged pull request with green CI). Then open Actions, Release, Run workflow on `main`, enter the
version without `v` and choose mode `release`: the workflow checks the version, the changelog and that the tag is new,
tests and builds, then creates the tag and the GitHub release itself. Mode `dry-run` (the default) checks the same
without publishing, and `bash scripts/release_dry_run.sh` does it locally. Pushing a `vX.Y.Z` tag still works.

`quests.csv`, `recipes.csv` and `recipe_sources.csv` are generated, never edited by hand (the recipe files by
`python tools/import_recipes.py`, which also takes `--check`). To update quests from AllTheThings: put the new commit hash into
`tools/att_version.txt`, run `bash scripts/fetch_att.sh` and `python tools/import_att.py`, review the `quests.csv`
diff and the report, and note the exclusion counts per reason in the pull request. CI does not fetch ATT; a test
only checks that the CSV header names the pinned commit. ATT is read as data by `tools/att_lua.py`; its Lua is
never executed, and nothing from ATT is needed to play.

## License

MIT, see `LICENSE`. Data derived from AllTheThings (MIT) and other sources is covered by
[`apworld/wow_forever/THIRD_PARTY_NOTICES.md`](apworld/wow_forever/THIRD_PARTY_NOTICES.md), which is packed into the apworld.
