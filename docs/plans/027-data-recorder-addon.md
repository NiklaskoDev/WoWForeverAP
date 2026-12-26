# 027 — Data recorder side addon

Status: implemented (live-client check pending)
Type: feature
Version impact: minor. This adds a new optional addon and a third release file, and extends the importer. The apworld, the slot data and default seeds do not change. If D1 a is chosen, the dev-only command `/wfap capture` is removed and listed under "Removed" in the CHANGELOG. It was never part of play, so no seed and no player save are affected.

## Goal
A separate addon, `WoWForeverAP_Recorder`, records the game data behind the apworld CSVs on every character from login on. `tools/import_capture.py` turns that recording into review files, so provisional and missing values can be confirmed or replaced.

How the request is read (correct this if it is wrong):
- "Data needed for the ap world" means the **game data** behind `apworld/wow_forever/data/*.csv`: zones, quests, bosses, dungeons, areas, professions, recipes, reputations and battlegrounds. It does **not** mean the player's check progress, which the main addon keeps handling.
- "Side addon" means its own folder and its own account-wide SavedVariables `WoWForeverAP_RecorderDB`. It has no `Dependencies`/`OptionalDeps` and works when WoWForeverAP and WoWForeverAP_Inbox are disabled or not installed. It also runs next to them without conflict.
- "In the background at all time" means: it starts by itself at login, needs no command, prints nothing in chat, opens no window and spreads every bulk read over frames.

Out of scope:
- check progress, linking, anything in the apworld, slot data or logic;
- writing into `apworld/wow_forever/data/` (the importer writes review files only);
- the loot *source* unit (`GetLootSourceInfo` is neither documented nor used in the Forever source). Drops are recorded by map and instance only;
- stored unit names, per-character data and any UI;
- the values no recorder can give (see the table, last rows);
- the client tables (`AreaTable.ExplorationLevel` and others), see Risks / follow-ups.

## Reuse
- `addon/WoWForeverAP/Core/Namespace.lua`: `tryCall` and the `Events` dispatcher (`dispatch`, `register`, `tryRegister`). The recorder must load alone, so it gets its own copy in `Core.lua` (D7).
- `addon/WoWForeverAP/Detect/Discovery.lua` `exploredAreaIds()`: copied into the recorder's `Core.lua` as `ns.exploredAreaIds` (D7).
- `addon/WoWForeverAP/Detect/Capture.lua`: the recorder covers its four groups (zones, turned-in quests, `ENCOUNTER_END`, areas). It is removed under D1 a.
- `addon/WoWForeverAP/UI/MapShapes.lua`: the frame-budget pattern (`FRAME_BUDGET_MS`, `debugprofilestop` differences, a fallback step count without a clock), reused in `Scheduler.lua`.
- Python side:
  - `tools/import_capture.py`: CLI, `--out data_capture`, `CaptureError`, `_text`, `_number`, `duplicate_names`;
  - `tools/_csvout.py`: `render_csv`, `write_csv`, `QUEST_COLUMNS`, `RECIPE_COLUMNS`, `RECIPE_SOURCE_COLUMNS`, `ENCOUNTER_COLUMNS`;
  - `tools/import_att.py`: `nearest_rank`, `LEVEL_SAMPLE_MIN`, `LOW_QUANTILE`, `HIGH_QUANTILE`. Import them; `att_lua` is a pure local module, unlike in plan 026, which avoided that import;
  - `tools/_apworld.py` `apworld_module`;
  - `client/lua_table.py` `parse_assignments` / `render`;
  - `client/savedvars.py` `find_files` / `read_file` / `DB_VARIABLE`, for old capture files.
- `apworld/wow_forever/data_loader.py` `load_game_data()`: the compare report (D4), and the shipped recipe ids and names.
- Packaging:
  - `tools/build.py` `addon_entries` / `_stamp_toc` / `write_zip`;
  - `tools/release_check.py` `_check_addon_zip`;
  - `.github/workflows/release.yml`: it uploads all of `dist/`, so only the `gh release create` list changes;
  - `scripts/release_dry_run.sh`.
- Specs: `addon/spec/helpers/addon_env.lua` (`tocFiles`, loader) and `helpers/wow_stub.lua` (`Stub.install`, fake frames, `game`).
- New structures, with the reason nothing existing fits:
  - `addon/WoWForeverAP_Recorder/`: the request asks for a separate addon;
  - `tools/_recorder.py` and `tools/_recorder_review.py`: keep read/merge and row building out of `import_capture.py`, since the schema is much larger than `capture`;
  - `addon/spec/fixtures/recorder_schema.lua`: one contract that both the Lua store and the Python merge are tested against.

## Verified API facts (Forever UI source build 1.60.1.71619, copied here for the coder)
Status codes:
- **D**: in `Blizzard_APIDocumentationGenerated`.
- **U**: called by Blizzard's Forever UI code (file:line under `Interface/AddOns` of the `forever` branch of Gethe/wow-ui-source).
- **D only**: documented but not used there. Always guard it and use the fallback.

Every call goes through `ns.tryCall`; every event through `ns.observe` or `Events.tryRegister`.

Client fact: the Forever client has **60 UiMaps**: 51 zones, 4 continents, 1 world and 4 orphans. None is of type Dungeon, and all have ContentTuningID 0. The highest ids in use are UiMap 2665 and instance map 3065 (AllTheThings `.config/.wago/UiMap.1.60.1.71139.csv`).

| API / event | Status | Returns, as used here |
|---|---|---|
| `C_Map.GetMapInfo(id)` | D | `{mapID, name, mapType, parentMapID}`; `Enum.UIMapType` Cosmic 0, World 1, Continent 2, Zone 3, Dungeon 4, Micro 5, Orphan 6 |
| `C_Map.GetMapLevels(id)` | D, U `AreaLabelDataProvider.lua:89` | playerMin, playerMax (0 = none; probably always 0 here) |
| `C_Map.IsCityMap(id)`, `GetBestMapForUnit("player")`, `GetPlayerMapPosition(id, "player")`, `GetAreaInfo(areaID)` | D | |
| `C_MapExplorationInfo.GetExploredAreaIDsAtPosition(id, pos)` | D | list of areaIDs or nil |
| `MapUtil.ShouldMapTypeShowQuests` rule | U `Blizzard_FrameXMLUtil/Mainline/MapUtil.lua:29` | quests are shown for every map type except Cosmic, World and Continent (the recorder applies the same rule itself) |
| `C_EncounterJournal.GetDungeonEntrancesForMap(id)` | D | `{name, journalInstanceID, ...}`; the Forever map legend shows these |
| `C_EncounterJournal.GetInstanceForGameMap(instanceID)` | D | journalInstanceID or nil |
| `EJ_GetInstanceInfo(jid)` | U `Blizzard_FrameXMLUtil/AdventureGuideUtil.lua:37` | 1 name, 7 dungeonAreaMapID, 10 instance mapID, 12 isRaid |
| `EJ_GetEncounterInfoByIndex(i, jid)` | U `Blizzard_EncounterJournal.lua:1203`, **only without the 2nd argument** | 1 name, 3 journalEncounterID, 6 journalInstanceID, 7 dungeonEncounterID, 8 instance mapID; accept a row only when the 6th return equals `jid` |
| `EJ_SelectTier`, `EJ_SelectInstance`, `EJ_GetInstanceByIndex`, `EJ_GetEncounterInfoByIndex(i)` without `jid` | | use or change the player's journal selection: **never** |
| `C_LFGList.GetActivityInfoTable(activityID)` | D, U `Blizzard_LFGVanilla_Browse.lua:268` | `{fullName, categoryID, minLevel, minLevelSuggestion, maxLevelSuggestion, maxNumPlayers, mapID, difficultyID}`; nothing for an unknown id |
| `C_LFGList.GetAvailableCategories()` / `GetAvailableActivities(cat)` | U `Blizzard_LFGVanilla_Browse.lua:1069`, `Blizzard_GroupFinder/Mainline/LFGList.lua:653` | the ids currently offered |
| `GetNumBattlegroundTypes()`, `C_PvP.GetBattlegroundInfo(i)` | U `Blizzard_PVPUI/Mainline/Blizzard_PVPUI.lua:889-890`; D | `{name, maxPlayers, battlegroundID?, mapID?, canEnter}` |
| `C_PvP.GetLevelUpBattlegrounds(level)` | **D only** | `{id, name}`; fallback `canEnter` |
| `C_PvP.GetZonePVPInfo()` | D, U `Blizzard_Minimap/Mainline/Minimap.lua:104` | pvpType, isSubZonePvP, factionName |
| `C_Reputation.GetFactionDataByID(id)` / `GetFactionDataByIndex(i)` / `GetNumFactions()` | D | `{factionID, name, reaction (1..8 standing), currentStanding (points), isHeader, isChild, isCollapsed}`. Never expand or collapse headers |
| `C_TradeSkillUI.GetAllProfessionTradeSkillLines()`, `GetProfessionInfoBySkillLineID(id)`, `GetProfessionInfoByRecipeID(id)`, `GetBaseProfessionInfo()`, `GetRecipeInfo(id)` | D | ProfessionInfo `{professionID, professionName, skillLevel, maxSkillLevel, isPrimaryProfession, parentProfessionID}`; recipe info `{recipeID, name, learned, sourceType}` |
| `C_TradeSkillUI.GetFilteredRecipeIDs()`, `GetRecipeSourceText(id)` | U `Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:847`, `Blizzard_ProfessionsRecipeSchematicForm.lua:642` | follows the window's filters: read only. `GetAllRecipeIDs` is neither D nor U: **do not use** |
| `C_QuestLine.RequestQuestLinesForMap(uiMapID)` | D, U `Blizzard_SharedMapDataProviders/QuestOfferDataProvider.lua:357` (called when the map opens or changes, and on `QUESTLINE_UPDATE(true)`, lines 319-357) | a request (D9) |
| `C_QuestLine.GetAvailableQuestLines(uiMapID)` | D | `{questID, questName, questLineID, questLineName, startMapID, isDaily, isHidden, inProgress, ...}` |
| `C_QuestLine.GetQuestLineQuests(lineID)` | D, U `Blizzard_FrameXMLUtil/Mainline/QuestUtils.lua:995` | ordered quest ids |
| `C_GossipInfo.GetAvailableQuests()` | D, U `Shared/GossipFrameShared.lua:255` | `{title, questLevel, frequency?, repeatable?, questID}` |
| `GetNumAvailableQuests()`, `GetAvailableQuestInfo(i)`, `GetAvailableTitle(i)`, `GetQuestID()`, `GetTitleText()` | U `Blizzard_UIPanels_Game/Mainline/QuestFrame.lua:337,393,396,48,212` | `GetAvailableQuestInfo`: 2 frequency, 3 isRepeatable, 5 questID |
| `C_QuestLog.GetLogIndexForQuestID`, `GetInfo(idx)`, `GetQuestTagInfo`, `IsRepeatableQuest`, `GetTitleForQuestID`, `IsQuestFlaggedCompleted`, `GetAllCompletedQuestIDs` | D | `{level, suggestedGroup, frequency}`; `{tagID}` |
| `GetInstanceInfo()`, `IsInInstance()` | D | 2 instanceType, 3 difficultyID, 5 maxPlayers, 8 instanceID, 10 lfgDungeonID; inInstance |
| `C_Trainer.GetTrainerType()` | D, U `Blizzard_TrainerUI.lua:444` | `Enum.TrainerType.Tradeskills` = 2 |
| `GetNumTrainerServices()`, `GetTrainerServiceInfo(i)`, `GetTrainerServiceSkillReq(i)` | U `Blizzard_TrainerUI/Mainline/Blizzard_TrainerUI.lua:460,618,637` | name, serviceType, texture, reqLevel, subText; skillName, rank, hasReq. The list follows the player's filters |
| `C_TooltipInfo.GetTrainerService(i)` | D | TooltipData `{type, id}`; `Enum.TooltipDataType` Item = 0, Spell = 1. A recipe service may describe the crafted **item** |
| `GetMerchantNumItems()`, `GetMerchantItemID(i)`, `C_MerchantFrame.GetItemInfo(i)` | U `Mainline/MerchantFrame.lua:253,359,290` | `{name, price, numAvailable (-1 unlimited), spellID?}` (`spellID` is D only) |
| `C_Item.GetItemInfoInstant(id)`, `C_Item.GetItemSpell(id)` | D | 6th classID (`Enum.ItemClass.Recipe` = 9); 2nd spellID, the "use" spell, usually the generic learning spell for recipes |
| `GetNumLootItems()`, `GetLootSlotLink(i)` | U `Mainline/LootFrame.lua:227,69` | item link (`item:<id>`, name in `[...]`) |
| `UnitGUID`, `UnitRace`, `UnitClass`, `UnitCreatureType` (2nd = type id) | D, SecretWhenUnitIdentityRestricted | always check with `issecretvalue` |
| `UnitLevel`, `UnitIsPlayer`, `UnitPlayerControlled`, `UnitCanAttack`, `UnitClassification` | D | |
| `UnitCreatureID` | **D only**, RequiresUnitIdentityAccess | **not used**; the id is parsed from `UnitGUID` |
| `issecretvalue`, `InCombatLockdown`, `debugprofilestop`, `C_Timer.After`, `GetTime`, `GetBuildInfo` (2nd build string, 4th toc), `GetLocale`, `C_EventUtils.IsEventValid` | D | |

Events (all D):
- addon and login: `ADDON_LOADED`, `SAVED_VARIABLES_TOO_LARGE(addOnName)`, `PLAYER_LOGIN`, `PLAYER_ENTERING_WORLD(isInitialLogin)`, `PLAYER_LEVEL_UP`;
- zones and areas: `ZONE_CHANGED`, `ZONE_CHANGED_INDOORS`, `ZONE_CHANGED_NEW_AREA`, `MAP_EXPLORATION_UPDATED`;
- quests: `GOSSIP_SHOW`, `QUEST_GREETING`, `QUEST_DETAIL(questStartItemID?)`, `QUEST_ACCEPTED(questId)`, `QUEST_COMPLETE`, `QUEST_TURNED_IN(questID)`, `QUEST_WATCH_UPDATE(questID)`, `QUESTLINE_UPDATE(requestRequired)`;
- bosses: `ENCOUNTER_START(id, name, difficultyID, groupSize)`, `ENCOUNTER_END(id, name, difficultyID, groupSize, success, encounterUnitStatus{creatureID})`, `BOSS_KILL(id, name)`;
- professions: `TRAINER_SHOW`, `TRAINER_UPDATE`, `MERCHANT_SHOW`, `MERCHANT_UPDATE`, `TRADE_SKILL_LIST_UPDATE`, `NEW_RECIPE_LEARNED(recipeID)`, `SKILL_LINES_CHANGED`;
- reputation: `UPDATE_FACTION`, `FACTION_STANDING_CHANGED(factionID, …)`. Only the faction id is read: the 2nd argument is undocumented, and Blizzard's UI never reads it;
- other: `LFG_LIST_AVAILABILITY_UPDATE`, `LOOT_READY`, `LOOT_OPENED(autoLoot, isFromItem)`, `NAME_PLATE_UNIT_ADDED(unitToken)`, `PLAYER_TARGET_CHANGED`, `UPDATE_MOUSEOVER_UNIT`.

## What the recorder stores for each CSV
"Once" means once per build (a snapshot job). "Login" means on every login. "Obs" means an observation while playing.

| CSV | Provisional or missing today | What is recorded | API / event | Kind |
|---|---|---|---|---|
| zones.csv | levels, faction, is_start; cities, orphans and new zones missing | `maps`: name, type, parent, city, min, max, entrances | id scan `GetMapInfo` 1..MAX_ID, `GetMapLevels`, `IsCityMap`, `GetDungeonEntrancesForMap` | Once |
| | levels (the real evidence) | `maps.mobLevels[level]` (count) | nameplate / target / mouseover (Observe/Mobs.lua) | Obs |
| | faction; is_start | `maps.pvp[faction]`; `maps.starts[race]` | `GetZonePVPInfo`; first login at level 1 with 0 completed quests | Obs |
| quests.csv | ids, req_level, zones, prerequisites, faction; city, dungeon, class and race quests missing | `quests`: title, level, minOffered, minTurnedIn, giver fields, startMap, line, turn-in fields, progressMaps, factions, classes, races, repeatable, frequency, group, tag, prereq, offers, turnIns; `questLines`: name, quests | quest map list (D9), gossip, greeting, detail, accept, complete, turn-in, `QUEST_WATCH_UPDATE`, `GetQuestLineQuests` | Obs |
| encounters.csv | which ids fire; difficulty (plan 026) | `encounters`: name, instance, journal, difficulties[diff]{starts, kills, wipes, sizes}, creatures, bossKills | `ENCOUNTER_START`, `ENCOUNTER_END`, `BOSS_KILL` | Obs |
| | journal list per instance | `journalEncounters`: name, encounter, journalInstance, instance | `EJ_GetEncounterInfoByIndex(i, jid)` | Once |
| instances.csv | entrance, min_level, group size; raids and new dungeons missing | `journalInstances`: name, instance, areaMap, raid; `instances.journal`; `maps.entrances` | id scan `GetInstanceForGameMap`, `EJ_GetInstanceInfo`, entrances | Once |
| | min_level, group size | `lfgActivities`: name, category, map, difficulty, minLevel, minSuggested, maxSuggested, maxPlayers, available | id scan `GetActivityInfoTable`; `available` from the event | Once / Obs |
| | entered for real | `instances`: name, type, maxPlayers, difficulties, minLevel, entrances, journal, lfgDungeon | `GetInstanceInfo` on zone change | Obs |
| discoveries.csv | discoverability, map | `areas`: name, maps | explored areas at the player's position | Obs |
| reputations.csv | set and side (level and zones are design values) | `factions`: name, header, child (id scan), sides (login list), gainMaps, reached[reaction] | `GetFactionDataByID` 1..MAX_ID; `GetFactionDataByIndex`; `FACTION_STANDING_CHANGED` | Once / Login / Obs |
| professions.csv | set, ids | `professions`: name, primary, parent, maxSkills | profession lines | Login |
| profession_tiers.csv | required_level, max_skill | rank services in `trainerServices` (reqLevel, rank); `professions.maxSkills` | trainer reads; profession lines | Obs / Login |
| recipes.csv | learned_at; recipes left out | `trainerServices`: spell, item, skill, reqSkill, reqLevel, rank, trainers, factions; `recipes`: name, skillLine, sourceType, sourceText, learned, learnedAtSkill | trainer, recipe window, `NEW_RECIPE_LEARNED` | Obs |
| recipe_sources.csv | trainer, vendor and drop sources, faction | `trainerServices.trainers`; `recipeItems`: name, spell, taught, price, limited, vendors, dropMaps, dropInstances, factions | trainer, merchant, loot | Obs |
| pvp.csv | battleground ids, levels, whether they are open | `battlegrounds`: name, map, maxPlayers, levelUp, minEnterable, maxNotEnterable; `instances` of type "pvp" | battleground list, level scan 1..60, `GetInstanceInfo` | Login / Obs |

No recorder can help with these, so "all data" ends here:
- `material_brackets.csv`, `profession_materials.csv`, and the required_level / required_ui_map_ids of `reputations.csv`: game-design values.
- `pvp.csv` hk_total rows and every `pvp_id`, `misc_items.csv`, `traps.csv`, and the `name_suffix` and `key` columns: our own ids and names.
- `releases.csv` and every `release` column: release dates.
- `prereq_quest_ids`: the recorder only gives candidates (quest line order, and the turn-ins before the first offer).

## Data
SavedVariables `WoWForeverAP_RecorderDB` (account-wide; no per-character variable).

```lua
WoWForeverAP_RecorderDB = {
  schema = 1,
  locales = {
    enUS = {                                -- one dataset per GetLocale() ("unknown" when missing)
      builds  = { [71619] = { version = "1.60.1", toc = 16001, first = <time()>, last = <time()> } },
      sources = { maps = { status = "ok", count = 60, build = 71619, at = <time()>, error = nil }, ... },
      dropped = { quests = 0, ... },        -- new keys refused because a table was full
      recentTurnIns = { 783, 7, ... },      -- quest ids, newest last, at most RING_LIMIT
      maps = {...}, quests = {...}, questLines = {...}, encounters = {...}, instances = {...},
      journalInstances = {...}, journalEncounters = {...}, areas = {...}, factions = {...}, professions = {...},
      trainerServices = {...}, recipeItems = {...}, recipes = {...}, battlegrounds = {...}, lfgActivities = {...},
    },
  },
}
```

Record fields:
- Every record also has `build`, the build number of its last write.
- A "set" is `{ [member] = true }`; a "map" is `{ [key] = value }`.
- The lists go word for word into `Store.FIELDS` and `addon/spec/fixtures/recorder_schema.lua`.

| Table (key) | Fields |
|---|---|
| maps (uiMapID) | name, type, parent, city, min, max, pvp (map faction→pvpType), starts (set raceFile), entrances (set jid), mobLevels (map level→count) |
| quests (questID) | title, level, minOffered, minTurnedIn, giverMap, giverNpc, giverObject, giverItem, startMap, line, turnInMap, turnInNpc, progressMaps (set), factions, classes, races (sets), repeatable, frequency, group, tag, prereq (set), offers, turnIns |
| questLines (questLineID) | name, quests (ordered list) |
| encounters (encounterID) | name, instance, journal, difficulties (map diff→{starts, kills, wipes, sizes (set)}), creatures (set), bossKills |
| instances (instanceID) | name, type, maxPlayers, difficulties (set), minLevel, entrances (set uiMapID), journal, lfgDungeon |
| journalInstances (jid) | name, instance, areaMap, raid |
| journalEncounters (journal encounter id) | name, encounter, journalInstance, instance |
| areas (areaID) | name, maps (set) |
| factions (factionID) | name, header, child, sides (set), gainMaps (map uiMapID→count), reached (map reaction→lowest level) |
| professions (skillLineID) | name, primary, parent, maxSkills (set) |
| trainerServices (**string** `"<service name>\|<subText>"`) | spell (TooltipData type Spell only), item (type Item only), skill, reqSkill, reqLevel, rank, trainers (map npcID→uiMapID), factions (set) |
| recipeItems (itemID) | name, spell, taught, price, limited, vendors (map npcID→uiMapID), dropMaps (set), dropInstances (set), factions (set) |
| recipes (recipeID) | name, skillLine, sourceType, sourceText, learned, learnedAtSkill |
| battlegrounds (battlegroundID, else mapID) | name, map, maxPlayers, levelUp, minEnterable, maxNotEnterable |
| lfgActivities (activityID) | name, category, map, difficulty, minLevel, minSuggested, maxSuggested, maxPlayers, available |

Bounds (constants in `Store.lua`, each pinned by a spec):
- `Store.LIMITS`: maps 500, quests 5000, questLines 1000, encounters 2000, instances 500, journalInstances 500, journalEncounters 2000, areas 4000, factions 1000, professions 100, trainerServices 3000, recipeItems 2000, recipes 3000, battlegrounds 100, lfgActivities 1000.
  - A **new** key in a full table is refused, and `dropped[table]` goes up by one.
  - Existing records still update.
- Nested sets and maps:
  - `Store.SET_LIMIT = 20` members per nested set or map;
  - `mobLevels` is the exception, with `Store.MOB_LEVEL_LIMIT = 70`.
- Other limits:
  - `Store.LIST_LIMIT = 50` (questLines.quests);
  - `Store.RING_LIMIT = 20`;
  - `Store.TEXT_LIMIT = 160` characters.
- `Store.STRING_KEYS = { trainerServices = true }`: the only table with string keys. A service name is unique only within one locale, which the per-locale dataset guarantees.
- No timestamps on records (only on `builds` and `sources`).

Size estimate (about 25 to 35 bytes per field):
- Typical after months on several characters: about 2.5 MB:
  - quests about 1.15 MB;
  - quest lines about 0.2 MB;
  - trainer services, recipe items and recipes about 0.85 MB;
  - areas, journal, factions and dungeon finder about 0.3 MB;
  - the 60 maps about 0.1 MB.
- Worst case with every table at its cap: about 6 MB.
- A 2.4 MB file of this shape parses in about 0.5 s with the project's parser.

Client build:
- `builds[build]` keeps every build seen, and records are kept across builds.
- A snapshot job runs again when its stored build differs from the current build (`Store.needsRun`).
- Nothing is wiped.

Locale: each locale gets its own dataset, so a German session never writes into the English one. The importer fills English `name` columns only from `enUS` datasets. Other names go to `name_local` as `<locale>:<text>`, with a warning.

## Interfaces

### Addon `addon/WoWForeverAP_Recorder/`
TOC `WoWForeverAP_Recorder.toc`:
```
## Interface: 16001, 16002            (per D8; "16001" alone under D8 a)
## Title: WoWForeverAP Recorder
## Notes: Records game data (zones, quests, bosses, dungeons, areas, professions, reputations) for the WoWForeverAP data review. Works without WoWForeverAP.
## Notes-deDE: Zeichnet Spieldaten (Zonen, Quests, Bosse, Dungeons, Gebiete, Berufe, Ruf) für die Datenprüfung von WoWForeverAP auf. Funktioniert ohne WoWForeverAP.
## Author: WoWForeverAP contributors
## Version: @version@
## SavedVariables: WoWForeverAP_RecorderDB

Core.lua
Store.lua
Scheduler.lua
Snapshot.lua
Observe\World.lua
Observe\Mobs.lua
Observe\Quests.lua
Observe\Encounters.lua
Observe\Professions.lua
Observe\Loot.lua
Observe\Reputation.lua
Main.lua
```
No dependencies, `LoadOnDemand`, slash command or compartment entry (D6 a). The only global it creates is `WoWForeverAP_RecorderDB`.

**`Core.lua`** (`ns.name` = `"WoWForeverAP_Recorder"`):
- `ns.tryCall` and `ns.Events.dispatch / register / tryRegister`: copies of the main addon's. `tryCall` returns every value of the call, also the ones behind a nil (both addons, pinned by the shared spec).
- `ns.isSecret(v)`: `type(issecretvalue) == "function" and issecretvalue(v) == true`.
- `ns.idFromGuid(guid) -> kind, id`:
  - `"npc"` for `Creature-` and `Vehicle-` GUIDs, `"object"` for `GameObject-`; id = the 6th `-` field as a number;
  - anything else, a non-string or a secret gives nil;
  - the GUID itself is never returned or stored.
- `ns.unitNpc(unit)`: `ns.idFromGuid(ns.tryCall(UnitGUID, unit))`.
- `ns.character() -> { level, faction, race, class }`:
  - level from `UnitLevel("player")`; faction kept only as `"Alliance"` or `"Horde"`;
  - race and class are the 2nd returns of `UnitRace("player")` / `UnitClass("player")`;
  - secrets become nil. Under D5 b, race and class are left out.
- `ns.currentMap()`: `C_Map.GetBestMapForUnit("player")`.
- `ns.exploredAreaIds() -> areaIds (ascending numbers), uiMapID`: a copy of `Discovery.exploredAreaIds`. It returns an empty list when an API is missing or fails.
- `ns.observe(source, event, handler)`, used by every Observe file:
  - It registers through `Events.tryRegister`; a refused event goes into `ns.refused[source]`.
  - The handler runs in pcall and returns either a number (facts it stored, 0 allowed) or nil ("nothing to report now", for example when it only queued a Scheduler job, filtered the unit out, or there is no dataset).
  - A number or an error goes to `Store.noteObservation(source, n, err)`; nil reports nothing.
- Observation source names: `world`, `areas`, `mobs`, `quests.offer` (gossip, greeting, detail, accept), `quests.map`, `quests.turnin`, `quests.progress`, `encounters`, `trainer`, `vendor`, `recipes.window`, `recipes.learned`, `loot`, `reputation`.

**`Store.lua`**:
- Constants per Data, plus:
  - `Store.SCHEMA = 1` and `Store.FIELDS` (table → field list);
  - `Store.blocked` (nil | "schema" | "too-large");
  - a weak-keyed `owner = setmetatable({}, { __mode = "k" })` that maps a record to its table name.
- `Store.init(saved) -> db | nil`:
  - `saved` not a table: returns `{ schema = 1, locales = {} }`.
  - A table with `schema == 1` and a table `locales`: returns it unchanged.
  - Anything else (another schema, or `locales` not a table): sets `blocked = "schema"` and returns nil.
  - While `blocked == "too-large"` it returns nil.
  - The result is also kept as `Store.db`.
- `Store.dataset() -> dataset | nil`:
  - Nil while blocked or before init.
  - Otherwise `Store.db.locales[GetLocale() or "unknown"]`, created on first use with empty `builds`, `sources`, `dropped` and `recentTurnIns` and one empty table per `Store.FIELDS` entry.
- `Store.build() -> number | nil`: `tonumber` of the 2nd return of `GetBuildInfo()`.
- `Store.noteBuild()`: with a dataset and a build, `builds[build]` gets version (1st return) and toc (4th return), `first` (the first time only) and `last` = `time()`.
- `Store.record(tableName, key) -> record | nil`:
  - The key must be a number, or a string when `STRING_KEYS[tableName]`.
  - A new key in a full table: `dropped + 1`, returns nil.
  - Sets `owner[record] = tableName` and `record.build`.
- `Store.set(record, field, value)`:
  - ignores nil and secret values, and cuts strings to `TEXT_LIMIT`;
  - raises an error when `field` is not in `Store.FIELDS[owner[record]]`.
- `Store.addToSet(record, field, member, value)`: sets `record[field][member] = value or true`. It ignores secrets and a new member beyond `SET_LIMIT`, or beyond `MOB_LEVEL_LIMIT` for `mobLevels`.
- Number helpers:
  - `Store.lowest(record, field, n)` / `Store.highest(...)` keep the min or max;
  - `Store.add(record, field, n)` adds n, default 1;
  - `Store.addCount(record, field, member)` adds 1 to a map entry, within the set limits.
- `Store.setList(record, field, list)`: numbers only, cut to `LIST_LIMIT`.
- `Store.source(name, status, count, err)`, for snapshot jobs:
  - replaces `sources[name]` with `{ status, count, build, at = time(), error }`;
  - status is one of "ok", "empty", "missing", "error", or "partial" (`factionSides` only).
- `Store.noteObservation(name, n, err)`:
  - `n > 0`: status "ok", `count + n`;
  - `n == 0`: status "empty", only while there is no "ok" and no "error" (an "error" stays until an "ok");
  - `err`: keeps the error text; the status becomes "error" only while there is no "ok".
  - A source with no entry means "not run yet".
- `Store.noteMissing(name)`: status "missing" unless the source already has "ok".
- `Store.needsRun(name)`: true unless the status is "ok" and its build is the current build.
- `Store.clearSource(name)`: removes `sources[name]`.
- `Store.pushRecent(id)` and `Store.recent()`.
- `Store.blockTooLarge()`: `blocked = "too-large"`, `Store.db = nil`.

**`Scheduler.lua`** (one hidden frame; `OnUpdate` is set only while jobs are pending):
- `FRAME_BUDGET_MS = 2`, `FALLBACK_STEPS = 4`.
- `Scheduler.add(name, step, onError, front)`:
  - `step()` returns true when the job is done.
  - A pending `name` is ignored, which debounces repeated events.
  - `front = true` puts the job at the head of the queue; every window job (trainer, vendor, recipe window) uses it.
  - When `step` raises, the job is dropped, `onError(err)` is called and the next job runs.
- `Scheduler.run()`:
  - does nothing while `InCombatLockdown()` is true;
  - otherwise runs steps, at least one, until `debugprofilestop()` shows the budget spent, or `FALLBACK_STEPS` steps when the clock is missing;
  - clears `OnUpdate` when the queue is empty.
- `Scheduler.pending()`: the list of pending names (for specs).

**`Snapshot.lua`**:
- Constants: `Snapshot.DELAY_S = 10`, `Snapshot.MAX_ID = 4000`, `Snapshot.LEVEL_SCAN_MAX = 60`.
- `Snapshot.scanIds(name, perStep, read)` returns a step function:
  - Each step calls `read(id)` for the next `perStep` ids, up to `MAX_ID`.
  - `read` returns 1 when it stored something, else 0.
  - At the end it calls `Store.source(name, total > 0 and "ok" or "empty", total)`.
  - Before adding a job, `Snapshot.start` checks its API. A missing API gives `Store.source(name, "missing")` and the job is not added.
  - A raised error goes to `onError`, which calls `Store.source(name, "error", nil, err)`.
- `Snapshot.start()` adds these jobs in this order. Scan jobs run only when `needsRun(name)`; "login" jobs run on every start.
  1. `maps` (perStep 20):
     - `GetMapInfo(id)` gives name, type, parent. Then `GetMapLevels` (stored only when > 0) and `IsCityMap`.
     - For every type except Cosmic, World and Continent: `GetDungeonEntrancesForMap(id)`, which sets `maps.entrances[jid]` and `journalInstances[jid].name`.
     - When it finishes: `Store.clearSource("journal")`.
  2. `journal` (perStep 50):
     - Phase 1 scans `GetInstanceForGameMap(id)`. A hit sets `instances[id].journal` and `journalInstances[jid].instance`.
     - Phase 2 works through the union of the stored `maps[*].entrances` and the stored `journalInstances` keys, always from stored data, never from a session queue.
     - For each jid: `EJ_GetInstanceInfo(jid)` gives name 1, areaMap 7, instance 10 and raid 12.
     - Then `EJ_GetEncounterInfoByIndex(i, jid)` for i = 1, 2, …, stopping at a nil name or at a 6th return ≠ jid. Each accepted row:
       - fills `journalEncounters[3rd]`: name 1, journalInstance 6, encounter 7, instance 8;
       - sets `encounters[7th].journal`, and `encounters[7th].instance` only when it is empty.
  3. `factions` (perStep 50): `GetFactionDataByID(id)` gives name, header, child.
  4. `lfg` (perStep 50): `GetActivityInfoTable(id)` gives name = fullName, category, map, difficulty, minLevel, minSuggested, maxSuggested, maxPlayers.
  5. `battlegrounds` (login):
     - For i = 1..`GetNumBattlegroundTypes()`, `C_PvP.GetBattlegroundInfo(i)` gives name, map, maxPlayers, and `lowest(minEnterable, level)` when `canEnter`, else `highest(maxNotEnterable, level)`.
     - Then `GetLevelUpBattlegrounds(level)` for level 1..60, one level per step: `lowest(levelUp, level)`. When that function is missing, this part is skipped and the status is still "ok".
  6. `professions` (login, and on `SKILL_LINES_CHANGED`): for every id of `GetAllProfessionTradeSkillLines()`, the name, primary and parent; `maxSkills[maxSkillLevel]` when `skillLevel > 0`.
  7. `factionSides` (login, and on `UPDATE_FACTION`): for i = 1..`GetNumFactions()`, sets `factions[id].sides[faction]`. The status is "partial" when a listed header has `isCollapsed`, else "ok" or "empty".
- `Snapshot.onLfgAvailable()` runs on `LFG_LIST_AVAILABILITY_UPDATE`. For every id of `GetAvailableActivities(cat)` over `GetAvailableCategories()`, it sets `available = true`; a record the id scan missed gets the activity fields too.

**`Observe/World.lua`**:
- `ZONE_CHANGED_NEW_AREA` and `PLAYER_ENTERING_WORLD` (source `world`):
  - When the current map is not in `maps`, it is stored with `GetMapInfo` (name, type, parent).
  - pvp: `maps[map].pvp[faction] = pvpType` unless isSubZonePvP.
  - When the `GetInstanceInfo()` type is not "none", `instances[instanceID]` gets the fields below. This must not depend on a current map: Forever has no dungeon maps, so `GetBestMapForUnit` may give nil inside.
    - name, type, maxPlayers, `difficulties[difficultyID]`;
    - `lowest(minLevel, level)`, `entrances[lastOutdoorMap]`, lfgDungeon;
    - journal from `GetInstanceForGameMap(instanceID)`.
  - Otherwise, `lastOutdoorMap` becomes the current map when its type is Zone (session only).
- `PLAYER_ENTERING_WORLD(isInitialLogin)` (source `world`): on the first login at level 1 with `#GetAllCompletedQuestIDs() == 0`, sets `maps[map].starts[race]`.
- `ZONE_CHANGED`, `ZONE_CHANGED_INDOORS`, `ZONE_CHANGED_NEW_AREA` and `MAP_EXPLORATION_UPDATED` (source `areas`): for each id of `ns.exploredAreaIds()`, `areas[id]` gets name (`GetAreaInfo`) and `maps[uiMapID]`.

**`Observe/Mobs.lua`** (source `mobs`):
- Events: `NAME_PLATE_UNIT_ADDED(unit)`, `PLAYER_TARGET_CHANGED` ("target"), `UPDATE_MOUSEOVER_UNIT` ("mouseover").
- A unit is counted only when all of these hold:
  - `IsInInstance()` is false;
  - `UnitIsPlayer` is false and `UnitPlayerControlled` is false;
  - `UnitCanAttack("player", unit)` is true;
  - `UnitClassification(unit) == "normal"` and `UnitLevel > 0`;
  - the 2nd return of `UnitCreatureType` is a non-secret number not in {8 critter, 11 totem, 12 non-combat pet, 13 gas cloud};
  - `ns.unitNpc(unit)` gives an npc id.
- Each creature kind counts **once per session, map and level**: in-memory key `npcId:map:level`. The id is used only for this key and is not stored.
- A counted unit adds `addCount(maps[currentMap], "mobLevels", level)` and returns 1; everything else returns nil.
- Every value is secret-checked. No unit name is read, and only the creature id is taken from the GUID.

**`Observe/Quests.lua`**:
- `Quests.offer(questID, info, giverKind, giverId)`, where `info = { title, level, frequency, repeatable, startMap, line }`:
  - sets title, level, frequency, repeatable (true only), startMap and line;
  - `lowest(minOffered, character level)`, the factions, classes and races sets, `offers + 1`;
  - with a giver: `giverNpc` or `giverObject` (by kind), and `giverMap = currentMap`.
  - prereq on the first offer (`offers` was nil): the set is **always** created, possibly empty, with the members of `Store.recent()` (other than questID) for which `IsQuestFlaggedCompleted` returns true.
  - prereq on later offers: members for which it returns false are removed; a non-boolean answer leaves them.
- Source `quests.offer`:
  - `GOSSIP_SHOW`: every entry of `C_GossipInfo.GetAvailableQuests()` (title, level = questLevel, frequency, repeatable), giver `unitNpc("npc")`.
  - `QUEST_GREETING`: for i = 1..`GetNumAvailableQuests()`, `GetAvailableQuestInfo(i)` (2nd frequency, 3rd isRepeatable, 5th questID) and title `GetAvailableTitle(i)`, giver `unitNpc("npc")`.
  - `QUEST_DETAIL(itemID)`: questID `GetQuestID()`, title `GetTitleText()`. The giver is `giverItem = itemID` when itemID > 0, else `unitNpc("questnpc")`, else `unitNpc("npc")`. A `Player-` sharer gives no giver.
  - `QUEST_ACCEPTED(questID)`:
    - an offer without a giver;
    - `GetInfo(GetLogIndexForQuestID(id))` gives level, `group` = suggestedGroup (when > 0) and frequency;
    - `GetQuestTagInfo(id).tagID` gives tag, and `IsRepeatableQuest(id)` gives repeatable.
- Source `quests.turnin`:
  - `QUEST_COMPLETE`: remembers `{ questID = GetQuestID(), npc = unitNpc("questnpc") or unitNpc("npc") }` for the session.
  - `QUEST_TURNED_IN(questID)`:
    - turnInMap; turnInNpc when the remembered questID matches;
    - `lowest(minTurnedIn, level)`, the three sets, `turnIns + 1`;
    - title from `GetTitleForQuestID` when missing;
    - then `Store.pushRecent(questID)`.
- Source `quests.progress`: `QUEST_WATCH_UPDATE(questID)` sets `progressMaps[currentMap]`.
- Source `quests.map`, on `QUESTLINE_UPDATE(false)`:
  - Reads `GetAvailableQuestLines` for the current map, and also for `WorldMapFrame:GetMapID()` while `WorldMapFrame:IsShown()` (reads only).
  - Each entry that is not `inProgress` becomes `Quests.offer(questID, { title = questName, frequency = isDaily and 1 or nil, startMap = startMapID, line = questLineID > 0 and questLineID or nil })` without a giver.
  - Each quest is offered at most once per session and character level (in-memory key `questID:level`).
  - The first time a line id is seen, `questLines[id]` gets name = questLineName and `setList(quests, GetQuestLineQuests(id))`.
- Requests (D9 a), `Quests.request()`:
  - triggers: `PLAYER_ENTERING_WORLD`, `ZONE_CHANGED_NEW_AREA`, `PLAYER_LEVEL_UP` and `QUESTLINE_UPDATE(true)`;
  - it calls `C_QuestLine.RequestQuestLinesForMap(currentMap)`;
  - never when there is no current map, when its type cannot be read, or when its type is Cosmic, World or Continent (the `ShouldMapTypeShowQuests` rule);
  - at most one request per `Quests.REQUEST_INTERVAL_S = 30`, measured with `GetTime()`;
  - a throttled trigger schedules one `C_Timer.After` for the remaining time, with at most one pending;
  - under D9 b, `Quests.request` does not exist.

**`Observe/Encounters.lua`** (source `encounters`):
- A non-number encounter or difficulty id is ignored.
- `ENCOUNTER_START`: name, instance (8th return of `GetInstanceInfo`), `difficulties[diff].starts + 1`, `sizes[groupSize]`.
- `ENCOUNTER_END`: kills + 1 when `success == 1`, else wipes + 1; `creatures[creatureID]` for each non-secret number in `encounterUnitStatus`.
- `BOSS_KILL`: name, `bossKills + 1`.

**`Observe/Professions.lua`**:
- Trainer (source `trainer`):
  - `TRAINER_SHOW` and `TRAINER_UPDATE`, only when `C_Trainer.GetTrainerType() == Enum.TrainerType.Tradeskills` (2).
  - The handler adds the front job `trainer` and returns nil. The job takes the trainer npc and map at its first step, then reads one service per step:
    - key `name .. "|" .. (subText or "")`;
    - skill and reqSkill (rank when hasReq) from `GetTrainerServiceSkillReq`;
    - reqLevel (when > 0) and rank (subText) from the service info;
    - `C_TooltipInfo.GetTrainerService(i)` sets spell when `type == 1` and item when `type == 0`;
    - `trainers[npc] = map`, and factions.
  - No service is skipped.
  - When `GetNumTrainerServices()` drops below the cursor (window closed), the job ends and what was read stays.
  - At its end the job calls `Store.noteObservation("trainer", servicesRead)`; on an error, with the error.
- Vendor (source `vendor`):
  - `MERCHANT_SHOW` and `MERCHANT_UPDATE` add the front job `vendor` (one item per step; returns nil).
  - For each item whose 6th `GetItemInfoInstant` return is `Enum.ItemClass.Recipe` (fallback 9), `recipeItems[itemID]` gets:
    - name, price and `limited = numAvailable >= 0`, from `C_MerchantFrame.GetItemInfo(i)`;
    - `taught` = its `spellID` when that is a number;
    - `spell` = the 2nd return of `GetItemSpell(itemID)`;
    - `vendors[npc] = map`, and factions.
  - It ends with `noteObservation("vendor", itemsStored)`.
- Recipe window (source `recipes.window`):
  - `TRADE_SKILL_LIST_UPDATE` adds the front job `recipes` (returns nil).
  - Step 1 takes `GetFilteredRecipeIDs()` once, and `GetBaseProfessionInfo().professionID` as the fallback skill line.
  - Each further step reads one recipe:
    - `GetRecipeInfo(id)` gives name, sourceType, and learned (true only);
    - skillLine = `GetProfessionInfoByRecipeID(id).professionID`, else the fallback;
    - sourceText = `GetRecipeSourceText(id)`, read only when the recipe is not learned.
  - It ends with `noteObservation("recipes.window", recipesRead)`. It never changes a filter.
- `NEW_RECIPE_LEARNED(recipeID)` (source `recipes.learned`): `recipes[recipeID]` gets learned = true, skillLine = `GetProfessionInfoByRecipeID(id).professionID`, and `lowest(learnedAtSkill, …skillLevel)`. Returns 1.
- `SKILL_LINES_CHANGED`: re-adds the `professions` snapshot job.

**`Observe/Loot.lua`** (source `loot`):
- `LOOT_READY`: collects into a session list the items of `1..GetNumLootItems()` whose class is Recipe. Item id and name come from `GetLootSlotLink`. Returns nil.
- `LOOT_OPENED(autoLoot, isFromItem)`: unless isFromItem, each collected item fills `recipeItems[itemID]`:
  - name;
  - `dropInstances[instanceID]` when in an instance, else `dropMaps[currentMap]`.
  - Then it clears the list and returns the count.

**`Observe/Reputation.lua`** (source `reputation`):
- `FACTION_STANDING_CHANGED(factionID)`: `addCount(gainMaps, currentMap)`; `reached[GetFactionDataByID(factionID).reaction]` = the lowest character level.
- `UPDATE_FACTION`: re-adds `factionSides`.

**`Main.lua`**:
- `ADDON_LOADED(ns.name)`: `local db = Store.init(WoWForeverAP_RecorderDB)`; when it is not nil, `WoWForeverAP_RecorderDB = db`.
- `PLAYER_LOGIN`:
  - `Store.noteBuild()`;
  - `Store.noteMissing(source)` for every source whose events were all refused;
  - then `C_Timer.After(Snapshot.DELAY_S, Snapshot.start)`, or `Snapshot.start()` directly without `C_Timer`.
- `SAVED_VARIABLES_TOO_LARGE(ns.name)`: `Store.blockTooLarge()`.
- Every handler returns nil at once while `Store.dataset()` is nil.

Rules, each pinned by a spec:
- R1: only the reads listed above, and no protected call. The only request is `RequestQuestLinesForMap`, under D9 a.
- R2: no UI state change (filter, header, journal selection, window, CVar).
- R3: every unit-derived value passes `ns.isSecret`, and the store rejects secrets as well.
- R4: no character, realm, guild or player name, no player GUID, no chat.
- R5: snapshot reads and window reads run only in the Scheduler, within the budget, and pause in combat.
- R6: one failing handler or job never stops another.
- R7: silent: no output and no frame shown.

### Importer `tools/import_capture.py` (same CLI, extended)
`python tools/import_capture.py <SavedVariables file or WoW folder> [more ...] [--out data_capture]`
- A folder is searched for `WTF/Account/*/SavedVariables/WoWForeverAP_Recorder.lua` and the old `WoWForeverAP.lua`. A file is read by the variable it assigns.
- Exit 1 with `error: …` when no input gives a dataset, on a schema ≠ 1, or on a parse error.
- It writes only into `--out`.

`tools/_recorder.py`:
- Constants and error: `RECORDER_GLOB`, `RECORDER_VARIABLE = "WoWForeverAP_RecorderDB"`, `SCHEMA = 1`, `ENGLISH = "enUS"`, `class RecorderError(RuntimeError)`.
- `id_map(value) -> dict`. `parse_assignments` turns a table whose keys are exactly 1..n into a **list**, so:
  - a dict keeps its int keys (string keys only for `trainerServices`);
  - a list becomes `{i: v for i, v in enumerate(value, 1)}`;
  - anything else becomes `{}`.
  - Every id-keyed table, map and set goes through it when a file is read; `questLines.quests` stays a list.
- `FIELDS: dict[str, dict[str, str]]` maps table → field → merge rule:
  - `first`: the first non-empty value, inputs sorted by path, then locale;
  - `min`: minOffered, minTurnedIn, minLevel, learnedAtSkill, levelUp, minEnterable;
  - `max`: maxNotEnterable, build;
  - `sum`: offers, turnIns, bossKills;
  - `any`: the bools;
  - `set`: union;
  - `map_first`: pvp, trainers, vendors;
  - `map_sum`: gainMaps, mobLevels;
  - `map_min`: reached;
  - `difficulties`: sums starts, kills and wipes, and unions sizes;
  - `intersect`: prereq. It intersects over the inputs that have the field, even an empty set, which makes the result empty; inputs without the field are skipped;
  - `list`: questLines.quests, the longest one;
  - `name`: name, title.
- `@dataclass(frozen=True) class Dataset`: origin, locale, builds, tables, sources, legacy.
- `find_inputs`, `read_file`, `read_inputs`, `legacy_dataset`. The old capture maps like this:
  - zones → maps {name, min, max};
  - quests → {title, turnInMap, minTurnedIn, factions};
  - encounters → {name, instance, difficulties {diff: kills 1 or wipes 1, sizes}};
  - areas → {name, maps};
  - locale from the capture, else "unknown".
- `merge(datasets) -> Merged`: the `name` fields go to `name` (enUS only) and to `name_local`.
- `zone_of(merged, map_id) -> int | None`: climbs `maps[id].parent` to the first map of type 3, at most 10 hops. It is used for:
  - quest zones;
  - vendor and drop maps;
  - entrances;
  - area and gain maps.
  - The evidence files keep the raw id beside it.

`tools/_recorder_review.py`:
- `known_recipes(merged, game_data)`: spell id → enUS name, from the shipped `recipes.csv` and the recorded enUS `recipes`.
- `resolve_service(service)`: by `spell` when known, else by the enUS service name matched against known names (the shipped names do not repeat), else unresolved.
- `resolve_item(item)`: by `taught` when known, then `spell` when known, else by the enUS item name after the first `": "`, else unresolved.
- Unresolved services and items go into the evidence files and into one warning with their count.
- Shipped-schema review files and their rules:
  - zones.csv:
    - rows: type-3 maps that are not cities;
    - faction:
      - Alliance=friendly with Horde=hostile gives alliance; the reverse gives horde;
      - any "contested" gives both;
      - with one side known, friendly gives that side and hostile gives the other;
      - anything else gives both;
    - is_start from `starts`;
    - min/max: `GetMapLevels` when > 0; else, with at least `LEVEL_SAMPLE_MIN` (8) mob samples (counts summed), the `nearest_rank` at `LOW_QUANTILE` / `HIGH_QUANTILE` of `mobLevels` expanded by count; else empty;
    - release 1.
  - quests.csv:
    - zone = `zone_of(giverMap or startMap or turnInMap)`;
    - req_level = minOffered, else minTurnedIn;
    - faction from a single member of `factions`, else both;
    - prereq empty;
    - extra_zone_ids = the zones of turnInMap and progressMaps other than the quest's zone, ascending.
  - encounters.csv: rows with kills > 0 in any difficulty, or bossKills > 0.
  - discoveries.csv: ui_map_id = the lowest zone among the area's `maps`.
  - instances.csv:
    - rows from instances and journal instances; pvp rows are skipped;
    - kind raid from `raid` or type "raid";
    - entrance = the lowest zone map whose `entrances` has the jid, else the zone of an observed entrance;
    - min_level from an LFG activity with the same map, else empty;
    - group_size = maxPlayers; faction both.
  - professions.csv: key empty; kind primary or secondary, from `primary`.
  - recipes.csv: the resolved services and the window recipes. learned_at = reqSkill, else learnedAtSkill. skill_line_id is a number: the shipped recipe's, else the recorded recipe's skillLine, else the profession whose enUS name equals the service's skill, else empty.
  - recipe_sources.csv:
    - trainer rows have ui_map_id 0;
    - vendor rows have the vendor zone, or 0 for a city map;
    - drop rows have the zone of each drop map;
    - instance_drop rows have ui_map_id 0 and the instance id;
    - faction from a single member of `factions`, else both.
- Evidence files, with every field as a column (sets space-separated and ascending, maps as `k:v`):
  - `evidence_zones.csv`, including mob p10/p90 and the sample count;
  - `evidence_quests.csv`, including prereq candidates, quest line and position;
  - `evidence_quest_lines.csv`;
  - `evidence_encounters.csv`, one row per encounter and difficulty;
  - `evidence_instances.csv`, `evidence_journal.csv`, `evidence_areas.csv`, `evidence_factions.csv`, `evidence_professions.csv`;
  - `evidence_trainers.csv` and `evidence_recipe_items.csv`, each with its resolution;
  - `evidence_recipes.csv`, `evidence_battlegrounds.csv`, `evidence_lfg.csv`;
  - `sources.csv`: origin (`<number> <file name>` in input order, never the path: it holds the WoW account folder), locale, builds, source, status, count, error. A known source with no entry gets `not run`.
- `compare_report(merged, game_data)` writes `compare_report.txt`. A value is "different" only when the recording contradicts the shipped one: an upper bound or a one-sided sighting that fits it says nothing. Each section lists **confirmed**, **different** (`id column: shipped → recorded`), **new**, and the count of shipped rows not seen:
  - zones: min/max (from levels or mob percentiles), faction, enUS name;
  - quests: zone only from giverMap or startMap (a turn-in map alone proves nothing); faction, except that a shipped "both" seen by one side only says nothing; req_level is "different" only when minOffered < the shipped value;
  - encounters: confirmed by a kill, or separately "in the journal for the same instance"; instance_id;
  - instances: entrance; min_level against the dungeon finder's only (the level of a visiting character is no evidence);
  - discoveries: ui_map_id among the area's zones;
  - professions: enUS name;
  - profession_tiers: required_level against the reqLevel of trainer services whose rank text equals the tier name; max_skill is confirmed when it is in `maxSkills`, else not seen; a recorded cap that no tier has is "new";
  - recipes: learned_at against reqSkill; `learnedAtSkill` counts only when it is below the shipped value;
  - recipe_sources:
    - a trainer row is confirmed by a resolved service;
    - a vendor row by a resolved item sold in that zone (0 = city);
    - a drop row by `dropMaps`;
    - an instance_drop row by `dropInstances`;
  - reputations: the faction id is seen, and the side matches `sides`;
  - pvp: the bg_win map is in `battlegrounds` or a pvp instance; required_level against levelUp; `minEnterable` counts only when it is below the shipped value.

## Security and user data
- No secrets.
- Personal data is excluded by R3 and R4:
  - The stored attributes are level, faction, raceFile and classFile (D5). They appear only as per-record sets and minimums.
  - GUIDs are parsed in memory; only the creature and object ids of non-player units are used. Mob creature ids are used only as session keys.
- `sources.error` holds addon Lua error text, cut to 160 characters.
- The importer parses with `lua_table` (no evaluation) and validates every id and name.

## UI
None (D6 a).

## Steps
1. Get D1 to D9 answered. The steps below assume the recommendations.
2. `Core.lua`, then `addon/spec/fixtures/recorder_schema.lua` (`WoWForeverAP_RecorderSchema = { <table> = { <fields>…, "build" } }`), then `Store.lua` with `Store.FIELDS` equal to it.
3. `Scheduler.lua`, then `Snapshot.lua`.
4. The `Observe/*.lua` files in TOC order, then `Main.lua` and the TOC.
5. Spec helpers:
   - `addon_env.lua`: add `Env.RECORDER_DIR` and `Env.newRecorder()`, which loads the recorder TOC files with addon name `"WoWForeverAP_Recorder"` on top of `Stub.install()` plus `RecorderStub.install(game)`;
   - new `helpers/recorder_stub.lua`:
     - fakes for every API above, answering "nothing" by default and recording calls in `game.calls`;
     - fakes of the forbidden setters (they record calls);
     - `issecretvalue` (true for `game.SECRET`) and `WorldMapFrame:GetMapID / IsShown`;
     - it resets its own global list on install.
6. `.luacheckrc`:
   - add `WoWForeverAP_RecorderDB` to `globals`;
   - add to `read_globals`: `C_EncounterJournal`, `C_GossipInfo`, `C_Item`, `C_LFGList`, `C_MerchantFrame`, `C_QuestLine`, `C_TooltipInfo`, `C_Trainer`, `EJ_GetEncounterInfoByIndex`, `EJ_GetInstanceInfo`, `GetAvailableQuestInfo`, `GetAvailableTitle`, `GetLootSlotLink`, `GetMerchantItemID`, `GetMerchantNumItems`, `GetNumAvailableQuests`, `GetNumBattlegroundTypes`, `GetNumLootItems`, `GetNumTrainerServices`, `GetQuestID`, `GetTitleText`, `GetTrainerServiceInfo`, `GetTrainerServiceSkillReq`, `InCombatLockdown`, `IsInInstance`, `issecretvalue`, `UnitCanAttack`, `UnitClassification`, `UnitCreatureType`, `UnitIsPlayer`, `UnitPlayerControlled`, `UnitRace`.
7. D1 a: remove the following, and leave `WoWForeverAP_DB.capture` in existing saves untouched:
   - `Detect/Capture.lua` and its TOC line;
   - `handlers.capture` and `"HELP_CAPTURE"` in `Commands.lua`;
   - the keys `CAPTURE_ON`, `CAPTURE_OFF`, `CAPTURE_USAGE`, `HELP_CAPTURE` in both locales;
   - `capture_spec.lua`, and the capture cases in `commands_spec.lua` (lines 22-23 and 331-347);
   - the "shared with dev capture mode" comment in `Discovery.lua`;
   - check `locale_spec.lua`.
8. Python: `tools/_recorder.py`, then `tools/_recorder_review.py`, then rewrite `tools/import_capture.py` on top of them. Keep `main`, `CaptureError`, `--out` and the exit codes, and update the docstring.
9. Packaging (D2 a):
   - `build.py`: add `RECORDER_FOLDER`; `addon_entries(version, folders)`; `build()` also writes `WoWForeverAP_Recorder-<version>.zip` and returns three paths;
   - `release_check.py`: `expected_artifacts` lists three files; `_check_addon_zip(zip, version, folders)` runs for both zips;
   - add the file to `gh release create` in `release.yml` and to `scripts/release_dry_run.sh:24`.
10. README:
    - new section "Data recorder (optional addon)" after "Unconfirmed":
      - what it records;
      - what it never records;
      - the one request it makes (D9);
      - install: unzip into `_forever_/Interface/AddOns`;
      - hand-over: log out, then send `WTF/Account/<account>/SavedVariables/WoWForeverAP_Recorder.lua` or run the importer;
    - replace the `/wfap capture` mentions (lines 94, 228 and 253-256);
    - add the D-only and U-only APIs, and D8, to "Unconfirmed".
11. CHANGELOG `[Unreleased]`: an Added entry; under D1 a, also a Removed entry.
12. Run `pytest`, `ruff check .` and `bash scripts/ci.sh`.

## Tests
Lua (`addon/spec/recorder_*_spec.lua`):
- **package**:
  - the TOC lists exactly the folder's Lua files;
  - it has `## Interface: 16001, 16002`, `## Version: @version@` and `## SavedVariables: WoWForeverAP_RecorderDB`;
  - it has no Dependencies, OptionalDeps, RequiredDeps or LoadOnDemand line.
- **standalone**: only the recorder files are loaded:
  - login plus one event per source records data;
  - `_G` gains only `WoWForeverAP_RecorderDB`;
  - the source has no `WoWForeverAP_DB`, `WoWForeverAP_Inbox`, `SlashCmdList` or `SLASH_`.
- **coexist**: the main addon and the recorder load in one stub, and `QUEST_TURNED_IN` reaches both.
- **privacy**:
  - setup: name "Arthas", realm "Silvermoon", guild "Knights", `Player-1-AAAA`, a quest shared by `Player-1-BBBB` "Jaina", and a creature-197 gossip;
  - after all handlers, jobs and mob events (including a player target), the serialized dataset contains none of these strings and no "Player-";
  - giverNpc is 197; the player target adds no mob level; no creature id appears under `mobLevels`.
- **secret**:
  - a secret `UnitGUID`, `UnitRace`, `UnitCreatureType` id or `creatureID` is never stored, and the rest still is;
  - `Store.set` with `game.SECRET` stores nothing.
- **rules**:
  - after everything runs, `game.calls` has none of: `EJ_SelectTier`, `EJ_SelectInstance`, `EJ_GetInstanceByIndex`, `SetTrainerServiceTypeFilter`, `C_Reputation.ExpandFactionHeader` / `CollapseFactionHeader`, `C_LFGList.RequestAvailableActivities`, `SetMerchantFilter`, `SendChatMessage`, `print`;
  - every `EJ_GetEncounterInfoByIndex` call has a 2nd argument;
  - `RequestQuestLinesForMap` is called only from `Quests.request`;
  - no frame is shown;
  - the source has no `print(`, `AddMessage`, `DEFAULT_CHAT_FRAME`, `:Show()` or `SetCVar`.
- **store**:
  - init: nil gives a new db; schema 2 and a non-table `locales` are blocked; TOO_LARGE blocks only for this addon and leaves the global unassigned;
  - `dataset()` per locale; `noteBuild` sets first once and updates last; a new build keeps the records and sets `needsRun`;
  - caps: the 3rd new key is dropped while an existing one updates; SET_LIMIT, MOB_LEVEL_LIMIT (70), LIST_LIMIT and RING_LIMIT hold; text is cut;
  - a string key is accepted only for trainerServices;
  - `Store.set` raises for a field unknown to that record's table (a quests field on a maps record);
  - `noteObservation`: ok, then 0, then an error keeps "ok" and the error text; 0 alone gives "empty"; an error, then 0 keeps "error" and its text; `noteMissing` gives "missing" but never replaces "ok";
  - a handler that returns nil (it queued a job) writes no source entry, and the job's later `noteObservation` writes "ok";
  - `Store.FIELDS` equals the schema fixture.
- **scheduler**:
  - 2 steps at 1 ms per call, always at least 1;
  - the fallback of 4 steps;
  - the combat pause;
  - an error drops only its job;
  - duplicate names are ignored;
  - `front` jumps the queue;
  - `OnUpdate` is cleared.
- **snapshot**:
  - the map scan over a fake id space (a zone with an entrance, orphan 2665, a city, a continent that gets no entrance call), 20 ids per step;
  - the journal phase 2 after a reload in which `maps` was already "ok" reads the stored entrances; encounters by index with a 2nd argument; it stops at a mismatched 6th return;
  - `GetInstanceForGameMap` finds a raid without an entrance;
  - the faction scan finds a faction under a collapsed header; `factionSides` "partial";
  - the lfg scan; the event marks `available` and adds an id the scan missed;
  - battlegrounds with and without `GetLevelUpBattlegrounds`;
  - missing, empty and error statuses, with the other jobs finishing;
  - a second start in the same build runs only the login jobs; the end of `maps` clears `journal`.
- **quests**:
  - offers at 12 then 10 give minOffered 10, plus the sets;
  - npc, object and item givers; a sharer gives no giver; the accept data;
  - turn-in with the npc and the ring;
  - prereq:
    - ring {1, 2, 3} with 1 and 3 completed gives {1, 3};
    - a later offer with only 3 completed gives {3};
    - an empty ring on the first offer still creates an empty set;
    - the quest itself is never a candidate;
  - quest map:
    - a non-inProgress entry is offered once per quest and level; an inProgress one is skipped;
    - title = questName, frequency 1 for isDaily, line only when questLineID > 0;
    - `questLines` with the 50 cap; the map read while `WorldMapFrame` is shown;
  - requests:
    - two zone changes within 30 s give one request plus one scheduled retry;
    - `PLAYER_ENTERING_WORLD` requests;
    - no request on a continent map or without a map;
  - `QUEST_WATCH_UPDATE` fills progressMaps.
- **encounters**: BFD 2910 with a difficulty-1 kill and a difficulty-201 wipe gives both difficulties; creatures; `BOSS_KILL`.
- **world**: pvp and a subzone; the start zone; an instance entry with its entrance; areas; an unknown map is stored.
- **mobs**:
  - each filter rejects its case: instance, player, controlled, not attackable, elite, level ≤ 0, critter / totem / pet / gas cloud type, a secret type, no npc id;
  - one creature seen on nameplate, target and mouseover counts once;
  - the same creature at another level or on another map counts again.
- **professions**:
  - trainer:
    - Tradeskills only; key `name|subText`; type Spell gives spell, type Item gives item;
    - two rank services of one profession stay separate;
    - closing the window mid-read ends the job, keeps the rows already read, and reports their count as "ok";
    - `TRAINER_UPDATE` re-adds the job at the front;
  - vendor job: name, taught, spell, price, limited; class 9 only; `MERCHANT_UPDATE` re-adds it;
  - recipe window: one filtered-ID list per job; sourceText only for unlearned recipes; the fallback skill line; no filter call;
  - `NEW_RECIPE_LEARNED` keeps the lowest skill.
- **loot**:
  - drops are recorded as dropMaps outdoors and as dropInstances in an instance;
  - `isFromItem` stores nothing;
  - non-recipe items are ignored.
- **reputation**:
  - reached is keyed by `GetFactionDataByID().reaction`, not by the event's 2nd argument;
  - gainMaps;
  - `UPDATE_FACTION` debounces.
- **shared** (D7 a): the same cases against both namespaces: tryCall, dispatch isolation, tryRegister, exploredAreaIds.
- Update `package_spec`, `commands_spec` and `locale_spec` for D1 a.

Python:
- `tests/test_import_recorder.py`:
  - `id_map` round trip through `lua_table.render` / `parse_assignments`: difficulties {1} and {1, 2}, battlegrounds {1..3}, reached {1..4} and a set {1 = true} all arrive as int-keyed dicts;
  - the merge rules, including:
    - prereq {1, 3} ∩ {} gives {}, and an input without prereq is skipped;
    - map_sum for mobLevels and gainMaps; map_min; list;
  - names: enUS goes to `name`, deDE to `name_local`; an old capture without a locale is "unknown";
  - schema 2 gives exit 1;
  - every file is written; the shipped-schema headers are exact;
  - `zone_of` climbs to the zone and the raw id stays in the evidence;
  - the row rules:
    - zone faction (6 cases);
    - mob min/max with 8 samples, and empty with 7;
    - quest zone and extra zones;
    - encounters kills-only;
    - instance entrance, kind, pvp skipped;
    - recipe_sources trainer 0, vendor city 0, drop zone, instance_drop;
  - resolution:
    - `resolve_service`: spell, enUS name, unresolved;
    - `resolve_item`: taught, spell, "Pattern: X" name, unresolved, and the warning count;
    - one learning spell shared by all items does not resolve;
  - `evidence_encounters.csv` has one row per difficulty; `sources.csv` shows every status and `not run`;
  - each compare section has a confirmed, a different and a new case, plus the journal-only boss category;
  - `apworld/wow_forever/data/` stays byte-identical;
  - `FIELDS` equals the schema fixture.
- `tests/test_import_capture.py`: keep the old-capture cases on the new functions. The deDE fixture now expects empty `name` and `name_local` in the evidence files; rewrite those asserts, do not delete them.
- `tests/test_build.py`:
  - three paths;
  - the recorder zip holds only its folder, stamped, with no spec;
  - the player zip has no recorder;
  - prerelease names; reproducible.
- `tests/test_release_check.py`: three artifacts; a recorder TOC without the version line fails.
- `tests/test_workflows.py:154`: the new file is in the release list.

## Decisions for the programmer
Resolved 2026-12-26: the programmer accepted every recommendation below (D1 a, including the removal of `/wfap capture`; D2 a, D3 a, D4 b, D5 a, D6 a, D7 a, D8 b, D9 a).
- **D1 `/wfap capture`.**
  - (a) Remove it. The importer still reads old capture data.
  - (b) Keep both recorders.
  - **Recommend (a).** It deletes a feature, so it needs your yes.
- **D2 Packaging.**
  - (a) A separate `WoWForeverAP_Recorder-<version>.zip` as a third release file.
  - (b) Inside the player zip, so every player gets a recorder.
  - **Recommend (a).**
- **D3 Scope.**
  - (a) Everything in this plan:
    - maps (id scan, mob levels, pvp, start);
    - quests (map list, NPCs, objective zones, quest lines);
    - bosses, journal and instances; areas;
    - professions, trainers, vendors, recipe window and loot drops;
    - reputations (id scan, gains); battlegrounds; dungeon finder.
  - (b) A smaller first version without mob levels, the quest map list, objective zones and loot. Zone levels, most quest offers and drop sources then stay unconfirmed.
  - **Recommend (a).**
- **D4 Importer output.**
  - (a) Review and evidence files only.
  - (b) Also `compare_report.txt`.
  - **Recommend (b).**
- **D5 Character attributes.**
  - (a) Level, faction, race and class, aggregated.
  - (b) Level and faction only.
  - **Recommend (a).**
- **D6 Status command.**
  - (a) None.
  - (b) `/wfaprec` with counts and statuses.
  - **Recommend (a).**
- **D7 Shared helpers.**
  - (a) Its own copy in `Core.lua`, pinned by `recorder_shared_spec`.
  - (b) A build-time copy.
  - (c) Its own unpinned version.
  - **Recommend (a).**
- **D8 TOC interface.**
  - (a) `16001` only.
  - (b) `16001, 16002`, for the recorder only. The comma list is unconfirmed in Forever; if the client does not read it, the result is the same as (a) after the patch.
  - **Recommend (b).**
- **D9 Quest list requests.** May the recorder ask the game for the quest list of the player's zone, with the same `C_QuestLine.RequestQuestLinesForMap` call the client makes when the map opens?
  - (a) Yes: on entering the world, a zone change, a level up and `QUESTLINE_UPDATE(true)`, at most one request per 30 s, and never for a continent, world or cosmic map. Quests are then recorded without opening the map, and a quest that unlocks by level is seen at exactly that level.
  - (b) No: only what the open world map has requested.
  - **Recommend (a).** The function has no restriction flag in the documentation, and it is one small request per zone change.

## Risks / follow-ups
- **SavedVariables size.** The client limit is undocumented. Typical files are about 2.5 MB, the worst case under the caps about 6 MB, and 2.4 MB parses in about 0.5 s. If `SAVED_VARIABLES_TOO_LARGE` is ever seen, lower `Store.LIMITS`.
- **The journal may be empty.**
  - wago.tools has no JournalEncounter table for this build.
  - The Forever map legend does list Dungeon and Raid entrances from `GetDungeonEntrancesForMap`, so reading the journal is worth it.
  - The two-argument `EJ_GetEncounterInfoByIndex` is unconfirmed; the 6th-return check keeps wrong rows out.
- **Id scans.** `MAX_ID = 4000` covers the known UiMap and instance ids. Faction and dungeon-finder activity ids could not be checked (no Faction or GroupFinderActivity table in the fetched client tables). The availability event adds offered activities above the limit.
- **Unresolved names.** Trainer services and recipe items without a usable spell resolve only by enUS name. A non-English recording leaves them unresolved, and the warning shows how many.
- **Filtered lists.** The trainer, recipe window and faction index lists follow the player's filters. A missing row proves nothing.
- **Weak evidence.**
  - req_level is an upper bound.
  - Prerequisites are candidates only.
  - Mob levels include rares and wanderers; the once-per-kind rule and the percentiles soften this.
  - Class and race limits need several characters.
- **Unconfirmed.** Every "D only" or U-only row above, D8, and whether `ENCOUNTER_START` and `BOSS_KILL` fire for Forever bosses.
- **Follow-ups outside this plan.**
  - Plan 026: adjust `KEPT_DIFFICULTIES` from `evidence_encounters.csv`, then decide the `BossChecks` default.
  - `AreaTable.ExplorationLevel` in the fetched client tables gives official levels for the areas of almost every zone. It can check zones.csv and add Riverglades (36-44) without the game.
