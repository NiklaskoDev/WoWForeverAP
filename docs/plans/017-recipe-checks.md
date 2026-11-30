# 017 — Recipe checks

Status: implemented (live-client check pending; keep recipe_checks off by default until it passes)
Type: feature
Version impact: minor — new optional location category, new data file, new options; default off, so today's seeds stay identical (default-seed digest test unchanged). Next release would be 0.4.0. No version bump or release without the programmer's word.

## Goal
Learning a specific profession recipe (from a trainer, a vendor or a fixed drop) becomes a check, so a profession run gives more than skill milestones. Off by default, with a weight like the other extra categories.
Out of scope: world-drop (random) recipes (D3); recipes from quests, reputation currencies (Merchant's Favor), holidays and world events; recipe *items* in the item pool; gathering-profession "recipes" (Find Herbs, rank spells).

## What the pinned ATT data really contains (commit `8352616d…`, `.contrib/.db/forever/`)
Checked in `.att/` (already cloned):
- `.config/exports/Skill Level Requirements.lua` — per profession section (`-- Alchemy` … `-- Fishing`, all 12 of `professions.csv`), lines `[spellID] = learnedAt,\t-- Name`. Rank spells are in it too (`[2259] = 0, -- Alchemy (Apprentice)`). About 2,300 recipe spells. This is the master list: spell id, name, skill needed.
- `.config/.wago/SkillLineAbility.1.60.1.70959.csv` — `SkillLine`, `Spell`, `AcquireMethod`, `MinSkillLineRank`, trivial ranks. `MinSkillLineRank` is not the learn skill (e.g. spell 2333 Elixir of Lesser Agility: 1, export says 140) — use the export for `learned_at`. `AcquireMethod` ≠ 0 (34 rows on crafting/secondary lines) marks recipes the game grants by itself (D4).
- `.config/structures/<profession>.lua` (alchemy, blacksmithing, enchanting, engineering, leatherworking, tailoring, first aid) — trainer lists per rank as `X_RECIPES.APPRENTICE/JOURNEYMAN/EXPERT/ARTISAN = { r(rankSpell, {rank = n}), filter(..., { r(spellID), ... }) }`; zone files reference them from trainer NPCs (`groups = ALCHEMY_RECIPES.JOURNEYMAN`). Cooking and other trainers list `r(...)` inline in zone files.
- Recipe items: `i(itemID), -- Recipe: … (RECIPE!)` in zone files under `n(VENDORS)` (vendor), `n(ZONE_DROPS)` / `n(RARES)` / `n(TREASURES)` (drop), `n(QUESTS)` (quest reward), in `dungeons & raids/*.lua` (instance drops), `world drops/world drops.lua` (random world drops), `expansion features/`, `holidays/`.
- Item → taught spell: `.wago/ItemXItemEffect` (`ItemEffectID`, `ItemID`) → `.wago/ItemEffect` row with `TriggerType = 6` → `SpellID` (verified: item 3396 → effect 222271 → spell 2333).
So every field below can be derived from data in the pinned commit; nothing needs a hand-curated list.

## Reuse
- `tools/import_att.py` helpers: `pinned_sha`, `check_checkout`, `wago_build`, `_read`, `_read_csv_column`, `load_maps`, `_leading_maps` (maproot → map id), `timeline_exclusion`, `_SKILL_RANK_LINE`, `AttImportError`; `tools/att_lua.py` (`parse_file`, `iter_calls`, `AttCall`) — Lua parsed as data, never executed; `tools/_csvout.py` `render_csv`.
- `data_loader.py` parser helpers (`_read_rows`, `_int`, `_choice`, `_Unique`, `_native_in_range`, `_check_location_names_unique`); the two-file pattern of `profession_materials.csv` (rows plus per-row sources).
- `options.CATEGORY_OPTIONS` / `category_weights` / `category_switches` and `locations.sample_by_weight`, `_extra_category_specs` (plan 004 pattern).
- `rules.has_profession_tier`, `has_material_access`, `has_zone`, `can_reach_level` (the boss rule's instance access).
- Addon: `Detect/*` pattern (`ns.Events.register`, `Tracker.recordForPlayer`, `Inbox.isLocationInSeed`), link `baselines` (plan 004), `Names.location`, `Checks.openCharacter`, `tools/gen_addon_data.py` tables.
- New: `tools/import_recipes.py` — `import_att.py` is the quest importer with its own report and `--check`; a separate script keeps both readable and imports the shared helpers (no copy).

## Code layout
- `apworld/wow_forever/ids.py` — `LocCat.RECIPE = 9  # native: recipe spellID` (D1). Mirror in `addon/WoWForeverAP/Core/Ids.lua`; regenerate `addon/spec/fixtures/ids.lua`.
- `apworld/wow_forever/data/recipes.csv`, `recipe_sources.csv` — new, generated.
- `apworld/wow_forever/data_loader.py` — `Recipe`, `RecipeSource` dataclasses, parsers, `DATA_FILES`, `GameData.recipes`, `recipes_by_id`, `recipe_sources`, name-uniqueness.
- `apworld/wow_forever/options.py` — `RecipeChecks(Toggle)`, `RecipeWeight(Range)`, `RecipeSources(OptionSet)`; `CATEGORY_OPTIONS["recipe"]` (appended last).
- `apworld/wow_forever/locations.py` — `LocationKind.RECIPE`; static table; recipe candidates in `_extra_category_specs`.
- `apworld/wow_forever/rules.py` — `_recipe_rule`.
- `apworld/wow_forever/__init__.py` — pass the new arguments; class docstring mentions recipes.
- `tools/import_recipes.py` — new generator + report (`data_capture/recipe_report.txt`) + `--check`.
- `tools/gen_addon_data.py` — `recipes = { [spellID] = { line = skillLineID, name = "…" } }` in `Data/Generated.lua`; categories fixture gets `recipe`.
- `addon/WoWForeverAP/Detect/Recipes.lua` — new detector; add to the `.toc` after `Detect/Professions.lua`.
- `addon/WoWForeverAP/Core/Link.lua` — recipe baseline.
- `addon/WoWForeverAP/Core/Names.lua`, `Core/Checks.lua`, `UI/Panel.lua` — names and the open-check list.
- `addon/WoWForeverAP/Locales/enUS.lua`, `deDE.lua` — `RECIPE_CHECK`, panel heading.
- `apworld/wow_forever/docs/en_World of Warcraft Forever.md`, `README.md` (Unconfirmed + data credits), `CHANGELOG.md`.
- Tests: `tests/test_import_recipes.py` (+ fixtures under `tests/fixtures/att/`), `tests/test_data_loader.py`, `tests/test_categories.py`, `tests/test_ids.py`, `tests/test_gen_addon_data.py`, `addon/spec/detect_recipes_spec.lua`, `addon/spec/link_spec.lua`, `addon/spec/ids_spec.lua`.

## Data
`recipes.csv` (generated; header comment cites ATT commit, build and "MIT, AllTheThings contributors"):
`spell_id,skill_line_id,name,learned_at,release,name_suffix`
- `spell_id` int, unique, `0 < id < CATEGORY_SIZE` (largest seen 1,293,562); `skill_line_id` in `professions.csv`; `name` non-empty; `learned_at` 0..`MAX_SKILL_VALUE`; `release` known; `name_suffix` optional, set by the tool when two recipes would get the same location name.
- Location name: `f"Learn {profession.name}: {name}{' ' + name_suffix if name_suffix else ''}"`, part of the global uniqueness check.

`recipe_sources.csv` (generated, one row per way to learn it):
`spell_id,source,ui_map_id,instance_id,faction,release`
- `source` ∈ `trainer`, `vendor`, `drop`, `instance_drop` (`data_loader.RECIPE_SOURCES`).
- `ui_map_id`: zones.csv zone of a vendor/drop, `0` for trainer rows and for places outside zones.csv (capital cities — always open, like quests in cities today).
- `instance_id`: instances.csv id for `instance_drop`, else `0`.
- `faction` ∈ alliance/horde/both. Unique key `(spell_id, source, ui_map_id, instance_id, faction)`. Every `spell_id` must be in `recipes.csv` and every recipe must have at least one source row.

Generator rules (`tools/import_recipes.py`, in this order):
1. Master list from Skill Level Requirements: section name → `professions.csv` by case-insensitive name (unknown section → report). Skip lines matching `_SKILL_RANK_LINE` and `learnedAt == 0` rank spells.
2. Keep spells whose `SkillLineAbility` row has the section's `SkillLine`; drop `AcquireMethod != 0` (D4) — both reported with ids.
3. Trainer: spell appears as `r(spellID)` without a `rank` field anywhere under `.config/structures/`, `zones/` or `professions/` → one `trainer` row, `ui_map_id 0`, faction `both`.
4. Items: map recipe item → spell (ItemXItemEffect + ItemEffect `TriggerType == 6`). For every `i(itemID)` of such an item: file under `world drops/` → reported as `world_drop`, no row (D3); under `dungeons & raids/` → `instance_drop`, instance matched by `inst(...)`'s comment name or file name against `instances.csv` names (no match → report, no row); zone file with `maproot` → nearest enclosing `n(CONST)` header: `VENDORS` → `vendor`, `ZONE_DROPS`/`RARES`/`TREASURES` → `drop`, anything else (QUESTS, …) → reported, no row; files in `expansion features/`, `holidays/`, `world events/` → reported, no row.
5. Zone: maproot map (`_leading_maps`, last) if in zones.csv, else `0`. Faction: zone's faction; for `0` the ATT `races` of the enclosing NPC (`ALLIANCE_ONLY`/`HORDE_ONLY` → that side), else `both`.
6. Timeline: drop rows whose markers `timeline_exclusion` rejects (e.g. `CREATED_1_60_1` = not live) — reported.
7. Recipes left without any source row are dropped (reported). Sort by `skill_line_id, learned_at, spell_id`; sources by `spell_id, source, ui_map_id, instance_id, faction`. `release` = 1 (the only release).
8. Validate by parsing with `data_loader.parse_game_data` before writing; `--check` compares both files.

## Interfaces
Options:
- `RecipeChecks(Toggle)`: "Learning a recipe of one of your professions is a check (from a trainer, a vendor or a fixed drop, see Recipe Sources). Only recipes learned after linking count." default off.
- `RecipeWeight(Range)`: 1..100, default 25 (D5). "Percentage of the eligible recipes that are checks (at least one when any are eligible)."
- `RecipeSources(OptionSet)`: `valid_keys = {"trainer", "vendor", "drop"}` (`drop` covers `drop` and `instance_drop` rows), default `{"trainer", "vendor"}` (D3).
- `CATEGORY_OPTIONS["recipe"] = ("recipe_checks", "recipe_weight")` appended after `pvp` (dict order = sampling order; existing categories draw first, so seeds with recipe checks off are unchanged). Fields in `WoWForeverOptions` after `pvp_weight`: `recipe_checks`, `recipe_weight`, `recipe_sources`.

`locations.py`:
- `LocationKind.RECIPE = "recipe"`; `LocationSpec.native` = spell id.
- `build_location_name_to_id`: every `data.recipes` → `location_id(LocCat.RECIPE, spell_id)`.
- `_extra_category_specs(..., profession_ids, recipe_sources, top_skill, starting_skills=None)`: `"recipe"` list (key last) of recipes with `skill_line_id in profession_ids`, `usable(release)`, `learned_at <= top_skill`, `learned_at > starting_skills.get(line, 0)` if plan 016 has landed, and at least one *eligible source*: source key in `recipe_sources`, `usable(release)`, `faction in (faction, "both")`, `ui_map_id == 0 or ui_map_id in allowed_zone_ids`, instance rows: instance in the seed's faction/release, `entrance_ui_map_id in allowed_zone_ids`, `min_level <= goal_level`. Region: `CHARACTER_REGION` (one rule handles any-of sources). `select_locations` gets keyword `recipe_sources: frozenset[str] = frozenset()` and passes `profession_ids`, `top_skill`.

`rules.py`:
- `_recipe_rule(world, spec)`: `skill = max(1, recipe.learned_at)`; `has_profession_tier(state, world, line, skill) and has_material_access(state, world, line, skill) and any(source_ok(state) for source in eligible sources)`; `source_ok`: trainer or `ui_map_id == 0` → True; zone → `has_zone`; instance → `has_zone(entrance) and can_reach_level(instance.min_level)`. Store the eligible sources per spell in `world.recipe_sources_by_spell` (computed once in `generate_early` with the same filter as `_extra_category_specs`; put the filter in one helper `locations.eligible_recipe_sources(...)` used by both).
- `_rule_for`: `LocationKind.RECIPE` → `_recipe_rule`.

Slot data: `categories` gains `"recipe": bool` (via `category_switches`); new key `"recipe_sources": sorted list` (not needed by the addon; for start info/debug only — omit if the coder finds no reader). No inbox change: the addon finds recipe checks from the seed's location ids.

Addon `Detect/Recipes.lua`:
- `Recipes.locationId(spellId)` → `pcall(ns.Ids.locationId, LocCat.RECIPE, spellId)`.
- `Recipes.onLearned(spellId)`: linked slot; id in seed; not in `character.baselines.recipes` → `Tracker.recordForPlayer`. Registered for `NEW_RECIPE_LEARNED` (payload `recipeID, recipeLevel, baseRecipeID` — 12.1.5 `TradeSkillUIDocumentation.lua`) and `LEARNED_SPELL_IN_SKILL_LINE` (payload `spellID, skillLineIndex, isGuildPerkSpell` — `SpellBookDocumentation.lua`); one of them may not fire for recipes in Forever.
- `Recipes.seedSpellIds(slot)` (pure): spell ids of every RECIPE location of the slot's seed (`ns.Ids.tryDecode` over the inbox `locations`).
- `Recipes.known(spellId)`: `C_SpellBook.IsSpellKnown(spellId)` when present; else `C_TradeSkillUI.GetRecipeInfo(spellId)` → `info.learned`; else nil (unknown).
- `Recipes.baseline(slot)`: `{ [spellId] = true }` for seed recipes `known` at link; `nil` when no API answers — then only events count (still post-link only).
- `Recipes.scan()` on `SKILL_LINES_CHANGED` and `TRADE_SKILL_LIST_UPDATE`: only when `baselines.recipes` is a table; records seed recipes now known and not in the baseline (catches learning while the addon missed the event).
- `Link.linkPlayer`: `baselines.recipes = ns.Recipes.baseline(slot)`.
- `Names.location`: RECIPE → `ns.L.RECIPE_CHECK:format(Names.profession(line), name)` with `name` from `C_Spell.GetSpellName(spellId)` when present, else `ns.Data.recipes[spellId].name`, else the id.
- `Checks.openCharacter`: `recipes = { [skillLineId] = { spellId, ... } }` sorted by `learned_at` then id (`ns.Data.recipes` carries `line`; add `at = learned_at` to the generated table). `UI/Panel.lua` lists them under each profession in the existing character section.

## Security and user data
None. ATT is parsed as data (never executed), files are read only from the pinned checkout; no secrets, no personal data. ToS boundary of plan 001 unchanged: only official events/APIs, nothing automated.

## UI
Existing check panel (plan 003) gets a recipe list per profession in the character section; chat check messages use `Names.location`. Read `docs/ai/ui.md` first; reuse the existing row templates.

## Steps
1. `ids.py` / `Ids.lua` `RECIPE = 9`; regenerate ids fixture.
2. `tools/import_recipes.py` with fixtures and tests; run it on the pinned checkout; commit `recipes.csv`, `recipe_sources.csv`; put the report's counts (per profession × source) into the PR description.
3. `data_loader.py` parsing and validation.
4. Options; `locations.py` (`eligible_recipe_sources`, static table, specs); `rules.py`; `__init__.py`.
5. `gen_addon_data.py` (`recipes` table, guide section if it lists categories); regenerate.
6. Addon: `Detect/Recipes.lua`, `.toc`, Link baseline, Names, Checks, Panel, locales.
7. Docs (game doc, README Unconfirmed: `NEW_RECIPE_LEARNED`, `LEARNED_SPELL_IN_SKILL_LINE`, `TRADE_SKILL_LIST_UPDATE`, `C_SpellBook.IsSpellKnown` for recipe spells, `C_TradeSkillUI.GetRecipeInfo().learned` without an open trade skill window, `C_Spell.GetSpellName`), CHANGELOG.
8. `pytest`, `ruff check .`, `bash scripts/ci.sh`, `python tools/import_recipes.py --check`.

## Tests
- Default-seed digest (`test_goal_level.py`) unchanged; seed with all four plan-004 categories on and recipes off → same as before this plan (compare against a digest taken on `main` first).
- `ids`: `location_id(LocCat.RECIPE, 2333)` = `BASE + 9 * CATEGORY_SIZE + 2333`; Lua fixture equal.
- Importer on fixtures: rank lines skipped; `AcquireMethod 1` dropped and reported; `r()` in a structure → trainer row; recipe item under `n(VENDORS)` in a zone → vendor row with the zone's id and faction; same under `n(QUESTS)` → reported, no row; item only in `world drops/` → reported, recipe dropped; city vendor with `races = HORDE_ONLY` → `ui_map_id 0`, `horde`; duplicate names get `name_suffix`; `CREATED_1_60_1` timeline → excluded; `--check` exits 1 on a changed file.
- `data_loader`: unknown skill line, spell without source, source for unknown spell, bad source kind, duplicate location name → `DataError` naming file and line.
- Selection: recipe checks on, solo alchemy+herbalism, sources `{trainer}` → only trainer recipes of Alchemy/Herbalism with `learned_at <= top_skill`; `goal_level=20` drops higher recipes; weight 100 keeps all; vendor recipe in a zone not in the seed's faction → absent.
- Rules: vendor recipe needs its zone item; trainer recipe at 140 needs tier 2 + level; instance drop needs entrance zone and level; generic fill/beatability tests pass with recipe checks on.
- Lua specs: `onLearned` records a seed recipe once, ignores a non-seed spell and a baseline-known spell; `scan` does nothing without a baseline table and records known non-baseline seed recipes with one; `baseline` returns nil when no API exists; `Names.location` falls back to generated name and then the id.

## Decisions for the programmer
Resolved 2026-11-29: the programmer accepted every recommendation below. Location category 9 (`LocCat.RECIPE`) is confirmed free; trap items (plan 018) use item category 6, a separate table, so there is no clash.
- **D1 Location category number.** `LocCat` 1–8 are taken (7 LEGACY is reserved and must not be reused). Options: (a) `RECIPE = 9`, native = recipe spell id (fits: max 1,293,562 < 10,000,000; no curated id table needed); (b) `9` with a curated native id from a CSV column. Recommendation: (a). Plans 018–022 are planned in parallel and may also claim 9 — whichever lands second takes the next free number; please assign numbers when approving.
- **D2 Data source and licence.** Generate `recipes.csv` / `recipe_sources.csv` from the pinned ATT commit (MIT, credited in the CSV header and README like quests). Alternative: hand-curate a small list. Recommendation: generate.
- **D3 Which recipes count.** `recipe_sources` with keys trainer / vendor / drop (fixed zone drops and instance drops); world (random) drops never, quest/reputation/holiday recipes never. Default `{trainer, vendor}` — drops can take hours. Alternatives: (b) trainer only, no option; (c) include world drops behind the `drop` key. Recommendation: the option as described, world drops excluded.
- **D4 Auto-learned recipes** (`AcquireMethod != 0`, 34 rows; e.g. 7183 Elixir of Minor Defense is in ATT's trainer list but flagged): (a) exclude until the live client shows they are trainable; (b) include as trainer recipes. Recommendation: (a), listed in the report so they can be added later.
- **D5 Seed size.** Roughly 2,300 recipe spells exist over all 12 professions (about 550 from trainers). Weight default 25 (solo, two crafting primaries, trainer+vendor: estimate ~50–100 checks). Alternatives: 50, or 100 with trainer only. Recommendation: 25; the coder reports the real candidate counts per profession and source.
- **D6 Pre-link recipes.** A recipe known at link time never counts (baseline snapshot; without a working "is known" API only `NEW_RECIPE_LEARNED` events count). Confirm; alternative is to accept any known recipe at scan time (counts pre-link progress). Recommendation: baseline as described.

## Risks / follow-ups
- Implemented deviations (review, accepted), parsing details of the real ATT data at 8352616: Cooking and Mining-smelt trainer lists are read from the `--- TRAINER ---` lines of `profession db/*.lua` (only 7 professions have `.config/structures` files); only rank groups are taken from structures (specialisation, Merchant's Favor and Discolored Healing Potion groups are left out); structure references (`groups = X_RECIPES.KEY`, `appendGroups`) are resolved; dungeons match on `instanceroot(...) -- Name` comments and file names; non-city maps outside zones.csv are `zone-not-in-data` instead of always open; NPC `races` narrow a zone's side (`faction-mismatch`); items with reputation, currency, classes, `u` or a failing timeline are excluded; 39 auto-learned recipes (not 34); `Recipes.known` is true if either known-API says so; all recipe events go through `Events.tryRegister`; no `recipe_sources` slot-data key (no reader).
- Counts at 8352616: 906 recipes, 1,168 source rows; default sources (trainer + vendor) give 717 eligible for an all-profession alliance seed (179 checks at weight 25); a solo seed with two crafting primaries gets about 33–71 checks. Full report: `data_capture/recipe_report.txt` (git-ignored).
- API behaviour in Forever is unconfirmed: if neither `NEW_RECIPE_LEARNED` nor `LEARNED_SPELL_IN_SKILL_LINE` fires and `C_SpellBook.IsSpellKnown` is false for trade-skill recipes, recipe checks cannot be detected — test in the live client before enabling the option in a release; list in README "Unconfirmed".
- ATT's Forever profession data is new and partly marked TODO upstream; the report lists everything left out, and a later ATT pin may change counts (ids stay stable: native = spell id).
- Parallel plans 016, 018–022 touch the same files (`options.py`, `locations.py`, `ids.py`, `_extra_category_specs`): merge conflicts expected. With plan 016, recipes at or below a starting skill must be left out (they are likely known and could never count).
- Recipe trainers are treated as always reachable (cities and Artisan trainers alike), as the tier logic does today; Artisan trainers in Swamp of Sorrows/Feralas are not tied to zone items.
