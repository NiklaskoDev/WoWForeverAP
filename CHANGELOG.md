# Changelog

Versions follow `{major}.{minor}.{hotfix}[-prN]` — see `docs/ai/versioning.md`.
Sections per version: Added, Changed, Fixed, Removed, Security.

## [Unreleased]
### Added
- Release workflow can be started from the Actions tab with a version: it checks VERSION and the changelog, then creates the tag and the GitHub release itself.
- Profession goal (plan 016): the new `goal` option chooses what wins: reaching `goal_level` (default), getting every goal profession (the selected primaries) to `goal_profession_skill`, or both. The goal skill always gets a check, the client decides a profession goal from the server's checked locations, and the addon shows a notice. Default options keep today's seeds identical.
- Starting from an existing character (plan 016): `starting_level` and `starting_skills` leave out the level, skill and low-level quest checks the character can never fire, count the level as reached in the logic and give the profession tiers it already has at the start. Linking warns about levels and skills above the seed's start and counts quests of the seed the character already completed. A starting level above the start zone also unlocks a zone for the next level. New slot data keys `goal`, `goal_skill`, `goal_locations`, `starting_level`, `starting_skills`, `level_zone` (additive, schema stays 1; older seeds keep working).

- Recipe checks (plan 017): the new optional category `recipe_checks` (off by default; `recipe_weight` 25 percent, `recipe_sources` trainer and vendor, drops optional) makes learning a recipe of one of your professions a check, for recipes taught by a trainer, a vendor or a fixed drop. The recipe data is generated from AllTheThings (`tools/import_recipes.py`, `recipes.csv`, `recipe_sources.csv`, MIT, credited like the quests); the logic needs the profession tier, the recipe's zone or dungeon and level. The addon records a recipe learned after linking (`NEW_RECIPE_LEARNED`, `LEARNED_SPELL_IN_SKILL_LINE`, with a scan of known recipes as backup) and lists open recipes per profession in the Checks tab. New location category 9 (`RECIPE`, native = spell id). Default options keep today's seeds identical; whether the live client reports learned recipes is unconfirmed (README, "Unconfirmed").
- Trap items (plan 018): the new option `trap_percentage` (0-100, default 0) turns that share of the filler items into traps, drawn from the traps of the content release: Grounded (no mount until your next level, at most 60 minutes of play), Hearthstone Lock and Flight Ban (30 minutes of play each). A trap is an honor-system prompt: the addon announces it on login, counts its play time (more copies add time up to three copies' worth), ends a level trap at the next level-up and warns when you mount, start a hearthstone cast or open the flight map while the matching trap runs. It never blocks, cancels or automates anything. `/wfap traps` and the Rules tab list the running traps. New item category 6 (`TRAP`, `traps.csv`). Default options keep today's seeds identical; the three warning events are unconfirmed for the live client (README, "Unconfirmed").
- Universal Tracker support (plan 019): the world sets `ut_can_gen_without_yaml` and a static `interpret_slot_data`, and the slot data gets one additive key `options` with every world option as rolled (built from the options dataclass, so new options are included automatically; schema stays 1). Regenerated from it with another seed, a tracker rebuilds the same logic: the start zone, level zone, selected professions and care package count come from the slot data, and every eligible location of the enabled categories exists (the tracker shows the server's). Seeds from before this key are restored best effort from their older keys. A generic test derives the option set from the options dataclass and simulates the tracker's regeneration. Default options keep today's seeds identical. Setup guide section "Tracking with Universal Tracker".

### Changed
- Quests the game has not loaded yet show their English name instead of "Quest <id>" (plan 020); the game's own (localised) title replaces it once loaded. "Quest <id>" stays only for quests the data does not know.
- Quest and recipe data updated from AllTheThings (commit b6c3d54; plan 021): 16 new and 12 removed quests and 68 more recipes (88 new, 20 gone, 27 with a changed learn level) for new seeds. The same seed number and options now generate a different world than before; hosts must generate and play with one apworld version.
- `tools/import_att.py` report section 4 proposes zone level ranges from the 10th and 90th percentile of ATT's quest levels (`propose_zone_range`); it only proposes, `zones.csv` is unchanged.

## [0.3.2] - 2026-11-22
### Fixed
- Discovering a new map area records its "Discover <zone>: <area>" check right away; before, it only counted after leaving and re-entering the area.

## [0.3.1] - 2026-11-18
### Fixed
- Checks tab shows quest names instead of "Quest <id>" for quests the character has never seen; names appear once the game has loaded them.

## [0.3.0] - 2026-11-18
### Added
- Item descriptions (plan 011): every item has a short description generated from the game data, as the world's item descriptions and as an "Item reference" section of the game guide, kept in sync by `tools/gen_addon_data.py --check`.

### Changed
- World map overlay (plan 013): zone fills follow borders three times as finely (480 x 321 grid) and are sampled over several frames, so opening a continent map does not stutter; fills appear once sampling finishes (first open per session).

### Fixed
- The world map overlay draws zone-shaped fills (strips) by default instead of dark rectangles from the zone highlight art.

### Removed
- The unused zone highlight art option of the map overlay (`Style.MAP_SHAPE_SOURCE`, plan 013); strips are the only shape source.

## [0.2.0] - 2026-11-18
### Added
- Option `goal_level` (slider, 10-60, default 60; plan 008): the character level that wins the game. Zones that start above it, and quests, profession tiers (a tier is left out when its trainer level or material level is above it, and every tier after it), bosses, reputations and PvP milestones that need a higher level, are no longer in the seed; the level milestones end at the goal level and raids need it. The default keeps today's seeds. In the addon, zones above the goal level show as "not in your seed" with no lock warning.
- Options `profession_mode` (`all` default, `solo`, `team`) and `team_size` (2-4, default 2; plan 009): limit the primary professions of a seed to 2 (solo) or 2 per team member, with every selected secondary profession kept. `professions` stays the pool: as many or fewer primaries than the limit are used as listed, more are drawn by the seed, respecting the self-found rule (generation stops with a message when no pick can get its materials). The default mode keeps today's seeds.
- Start info (plan 009): client command `/start` and addon command `/wfap start` show the slot's faction, start zone, goal level and primary and secondary professions (the addon works on any character, linked or not, and lists every slot when unlinked); the spoiler log carries the same lines.

### Changed
- World map overlay (plan 010): locked and not-in-seed zones are filled in their real zone shapes (the game's zone highlight art, or strips sampled from its zone lookup) instead of overlapping rectangles, so fills never overlap; locked zones are red at 45 %, zones outside the seed neutral dark at 65 % (previously black), unlocked and start zones stay clear. The tooltip uses the game's own zone lookup, and the map of a zone outside the seed gets a "Not in your seed" banner next to the red "Locked: travel only" one. `Style.MAP_SHAPE_SOURCE` switches to strips if the art does not look right in the live client.

## [0.1.0] - 2026-11-17
### Added
- Archipelago apworld "World of Warcraft Forever": zone unlocks and progressive profession tiers as items; quest turn-ins, level milestones and profession-skill milestones as locations; goal is reaching level 60. IDs are derived from Blizzard ids, rows carry a content release, options cover faction, start zone, content release, professions and milestone steps. Quest data is unconfirmed until checked in the live client.
- Archipelago client (launcher component) that reads the addon's SavedVariables and writes only the inbox addon file; commands `/wowpath`, `/sync`, `/status`.
- WoWForeverAP addon (enUS and deDE): link a character to a slot (`/wfap link`), records quest turn-ins, level milestones, profession skill milestones and the level-60 goal as checks in its SavedVariables, reads unlocks from the `WoWForeverAP_Inbox` data addon, and reminds you to `/reload` to send checks. `/wfap capture on` logs zones and quests for the data review. Interface numbers and the Mainline 12.x API are assumptions that still need a check in the live client (see README, "Unconfirmed").
- Tools: `tools/gen_addon_data.py` generates the addon's data tables from the CSVs, `tools/import_capture.py` turns captured zones and quests into review CSVs, `tools/build.py` builds `dist/wow_forever.apworld` and `dist/WoWForeverAP-<version>.zip`.
- Economy and self-found rules: options for the Auction House, trading, mail, shared banks (guild and account bank) and boosts from a main; with all four market options off, crafting professions need their gathering profession (Blacksmithing and Engineering: Mining, Alchemy: Herbalism, Leatherworking: Skinning) and generation stops with a clear message when it is not selected. "Care Package" items (`care_packages`, `care_package_gold`, `care_package_stacks`) each allow one honor-system pull from a main. The addon warns when a disallowed economy window opens and has `/wfap rules`, `/wfap care` and `/wfap care use`. New data file `profession_materials.csv` (provisional).
- In-game lock and check UI (plan 003): `/wfap` (or the addon menu) opens a window with tabs Checks (open quests per zone, level and profession milestones), Items, Hints and Rules, a header with the slot, checks waiting for `/reload` and the age of the client data, and a "Link this character" button while unlinked; world map tint for locked zones and zones outside the seed with a tooltip per zone and a "Locked" banner on a locked zone's map; on-screen warnings when entering a locked zone, learning a locked profession or training above the unlocked tier; options in the game's Settings (`/wfap options`). The client now also writes the slot's Archipelago hints (at most 200, open ones first) into the inbox. The window and map overlay use Blizzard templates and map APIs that still need a check in the live client (README, "Unconfirmed").
- Extra check categories (plan 004): optional dungeon boss kills, map-area discoveries, reputation standings (Friendly to Exalted) and PvP milestones (honorable kills, first win per battleground), each with an on/off option and a weight (1-100) that sets the share of its eligible checks included in the seed (`discovery_checks` on by default with weight 20; `boss_checks`, `reputation_checks` and `pvp_checks` off). A dungeon belongs to the zone with its entrance, so its bosses need that zone and the dungeon's level. The addon detects them with `ENCOUNTER_END`, `C_MapExplorationInfo`, `UPDATE_FACTION`, `GetPVPLifetimeStats` and the battleground winner events (all guarded and still unconfirmed for the Forever client, see README), stores reputation, honorable-kill and battleground baselines when a character links, and lists the new checks in the Checks tab (bosses and areas under their zone, reputation and PvP under "Character"). New data files `instances.csv` (14 dungeons), `discoveries.csv` (615 areas), `reputations.csv`, `pvp.csv`, all provisional; `encounters.csv` has no rows until the boss encounter ids are captured in the live client, and raids and the Legacy System are not included. `/wfap capture` now also logs `ENCOUNTER_END` ids and explored area ids, and `tools/import_capture.py` writes review files for them.
- Defaults of the extra check categories: `boss_checks` is off (no boss encounter ids until they are captured in the live client) and `discovery_weight` is 20, so a default seed includes a fifth of the area discoveries.
- Game guide and setup guide for players, README sections on data sources and unconfirmed values.
- Quest import tool (plan 005): `scripts/fetch_att.sh` clones AllTheThings at the commit pinned in `tools/att_version.txt` (dev only, git-ignored `.att/`), and `tools/import_att.py` generates `quests.csv` from its Forever database, writes a review report (`data_capture/att_report.txt`: exclusions by reason, unresolved maps, quests per zone, a zone level and a profession tier cross-check against ATT) and has a `--check` mode. ATT's Lua is parsed as data by `tools/att_lua.py`, never executed.
- Quest weight option `quest_weight` (1-100, default 25): the percentage of the eligible quests that are checks in the seed.
- Tooling: Lua lint and tests (luacheck, busted) and the packaging build run in `scripts/ci.sh`; pinned Archipelago checkout (`scripts/setup_ap.sh`), CI setup, ruff and pytest configuration, MIT licence.
- Release workflow: a version tag builds `wow_forever.apworld` and the addon zip, checks that the tag matches `VERSION` and the stamped versions, and attaches both (with `SHA256SUMS`) to the GitHub release; `scripts/release_dry_run.sh` runs the same steps locally without publishing.

### Changed
- `quests.csv` is now generated from the AllTheThings Forever database (about 1,700 quests, 1,000 to 1,100 per faction, replacing the 34 provisional start-zone rows); `req_level` is ATT's minimum level. Class and race quests, repeatable quests, breadcrumbs, profession and reputation quests, quests that lock out others, and quests in cities and dungeons are left out. The WoW-Pro Guides credit is gone from the data and the docs.
- The addon targets the Forever interface 16001 only (confirmed in the live client with `GetBuildInfo()`); the TOCs no longer list 120105.

### Fixed
- Security workflow: the secret scan (gitleaks) has `pull-requests: read`, so it no longer fails with 403 on pull requests.
