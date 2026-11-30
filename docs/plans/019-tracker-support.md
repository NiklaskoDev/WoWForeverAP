# 019 — Universal Tracker support

Status: implemented (manual check against a real Universal Tracker pending)
Type: feature
Version impact: minor — additive slot-data key and new world hooks; normal generation, the client and the addon are unchanged (default-seed digest stays the same).

## Goal
Players can run Universal Tracker (UT, the Archipelago community tracker client) against a WoW Forever slot and see
which checks are in logic outside the game, without a YAML. Every option that affects generation is rebuilt from
slot data, and a test fails when a future option is not.

Out of scope: a PopTracker pack (not trivial: it needs its own layouts, images and a Lua mapping of hundreds of
locations, maintained alongside the data), UT map pages (`map-integration`), deferred entrances, glitched logic,
custom `/explain` texts, changes to our client or addon.

## Research (read, not guessed)
- Pinned Archipelago 0.6.8 (`.ap/Archipelago`) has no UT code; worlds integrate by convention. Examples: `worlds/osrs/__init__.py` and `worlds/timespinner/__init__.py` (`ut_can_gen_without_yaml = True`, static `interpret_slot_data` returning slot data, `multiworld.re_gen_passthrough[game]` read in `generate_early`); `worlds/stardew_valley/test/stability/TestUniversalTracker.py` (a round-trip test, skipped when UT is absent).
- UT repo (`FarisTheAncient/Archipelago`, branch `tracker`, `worlds/tracker/docs/apworld-integration.md`, `re-gen-passthrough.md`, `TrackerCore.py`):
  - UT does **not** know the original generation seed; anything random must come from slot data.
  - When `interpret_slot_data(slot_data)` returns a truthy value, UT regenerates and passes that value as `multiworld.re_gen_passthrough = {game: value}`. A `staticmethod`/`classmethod` is called on the class.
  - With `ut_can_gen_without_yaml = True` UT skips the YAML generation and generates from an empty per-game YAML (all option defaults) plus `re_gen_passthrough`; the world must restore its options itself. A static `interpret_slot_data` is required for that.
  - Steps UT runs: `generate_early`, `create_regions`, `create_items`, `set_rules`, `connect_entrances`, `generate_basic` — no fill. It sets `multiworld.generation_is_fake = True`.
  - UT only lists locations whose address is in the server's missing locations, so a world may create every possible location and let UT filter them.

## Reuse
- `fill_slot_data` (existing keys stay as they are; one key added).
- Archipelago `Options.as_dict` (OptionSet → sorted list) and each option class's `from_any` for the round trip; `dataclasses.fields` on `WoWForeverOptions` / `PerGameCommonOptions` to enumerate options generically.
- `locations.select_locations` with weight 100 (`sample_by_weight` keeps everything and uses no rng).
- `test.general.setup_multiworld(..., steps=())` + `call_all` for the regenerated world in tests; `test_goal_level.seed_digest` pattern.
- New `apworld/wow_forever/tracker.py`: UT glue in one place, pure apart from reading the multiworld attribute; nothing existing fits.

## Code layout
- `apworld/wow_forever/options.py` — `world_option_names() -> tuple[str, ...]`.
- `apworld/wow_forever/tracker.py` — new: `passthrough`, `restore_options`, `LEGACY_OPTION_KEYS`.
- `apworld/wow_forever/__init__.py` — class attr `ut_can_gen_without_yaml = True`; `interpret_slot_data` staticmethod; `tracker_slot_data` attribute; restore + deterministic draws in `generate_early` / `_resolve_start_zone` / `_select_professions` / `create_items`; slot-data key `options`.
- `tests/test_tracker.py` — new.
- `apworld/wow_forever/docs/setup_en.md` — "Universal Tracker" section.
- `apworld/wow_forever/docs/en_World of Warcraft Forever.md` — one paragraph pointing to it.
- `README.md` — one line under features, if it lists them.
- `CHANGELOG.md` — `[Unreleased]` → Added.

## Data
Slot data gets one additive key (decision D1); `SLOT_DATA_SCHEMA` stays 1 (the client ignores unknown keys and checks only the keys it needs):
```
"options": { "<option field name>": <resolved value>, ... }   # every WoWForever option, snake_case,
                                                                # Toggle/Choice/Range as int, OptionSet as sorted list
```
No other store.

## Interfaces
- `options.world_option_names()` — names of all fields of `WoWForeverOptions` that are not fields of `PerGameCommonOptions`, in field order. New options are included automatically (plans 016–018 add options in parallel; nothing to wire there).
- `fill_slot_data` adds `"options": self.options.as_dict(*world_option_names())`. Values are the options as rolled (for `start_zone` that can be `0` = faction_random; the resolved zone stays in `start_zone`).
- `WoWForeverWorld.ut_can_gen_without_yaml = True`.
- `@staticmethod interpret_slot_data(slot_data: dict[str, Any]) -> dict[str, Any]` — returns `slot_data` unchanged (triggers UT's regeneration).
- `tracker.passthrough(multiworld) -> Mapping[str, Any] | None` — `getattr(multiworld, "re_gen_passthrough", {}).get(GAME_NAME)`; `None` when absent; `OptionError("Universal Tracker passed slot data that is not a table")` when present but not a Mapping.
- `tracker.restore_options(options: WoWForeverOptions, slot_data: Mapping) -> None` — values from `slot_data["options"]` when present, else from `LEGACY_OPTION_KEYS` (decision D3). For each `(name, value)` with `name in world_option_names()`: `setattr(options, name, type(getattr(options, name)).from_any(value))`; unknown names are ignored (seed from a newer apworld); a value the option rejects propagates as the option's own error.
- `tracker.LEGACY_OPTION_KEYS` — slot data written before this plan → option: `faction`, `content_release`, `goal_level`, `level_step` → `level_milestone_step`, `profession_step` → `profession_milestone_step`, `economy.auctionHouse/trading/mail/sharedBanks/mainBoosts` → `allow_*`, `economy.carePackages/carePackageGold/carePackageStacks` → `care_packages`/`care_package_gold`/`care_package_stacks`, `categories.<key>` → `<key>_checks` via `CATEGORY_OPTIONS`. Weights, `profession_mode`, `team_size`, `quest_weight` are not needed: the resolved professions and the all-eligible locations (below) replace them. Implemented as a function `legacy_options(slot_data) -> dict[str, Any]`, not as a literal nested table, so missing keys are skipped.
- `WoWForeverWorld.tracker_slot_data: Mapping | None` — set first thing in `generate_early` from `tracker.passthrough(self.multiworld)`; when set, `restore_options` runs before anything reads an option.
- Deterministic draws when `tracker_slot_data` is set (UT has another seed):
  - `_resolve_start_zone` → `self.data.zones_by_id[slot["start_zone"]]` (no `self.random`).
  - `_select_professions` → professions of `self.data.professions` whose `skill_line_id` is in `slot["professions"]`, data order (no draw).
  - `generate_early` passes `quest_weight=100` and `{key: 100 for key in category_weights(self.options)}` to `select_locations`, so every eligible location of an enabled category exists; UT shows only the server's (decision D2).
  - `create_items` sets `self.care_package_count = slot["economy"]["carePackages"]` after `build_pool`, so the regenerated `fill_slot_data` equals the original.
  - `_pick_early_zone` and trap draws (plan 018) may differ: they only affect fill, which UT does not run.
- Normal generation (no passthrough) takes none of these branches.

## Security and user data
None. Slot data holds option values only; no names, paths or credentials.

## UI
None in the addon. Docs: setup guide section "Universal Tracker": install the UT apworld (link to its releases page), start "Universal Tracker" from the launcher, connect with the same server and slot name, no YAML needed; it shows checks in logic from received zone and profession items; honor-system items (Care Packages, traps) and in-game progress the client has not synced yet do not show.

## Steps
1. `options.world_option_names()`.
2. `fill_slot_data`: add `"options"`.
3. `tracker.py`: `passthrough`, `legacy_options`, `restore_options`.
4. World: `ut_can_gen_without_yaml`, `interpret_slot_data`, `tracker_slot_data` + restore at the top of `generate_early`, the four deterministic branches.
5. `tests/test_tracker.py` (below); confirm the default-seed digest test is untouched and passes.
6. Docs (setup guide, game guide paragraph, README line); `CHANGELOG.md` `[Unreleased]` → Added: Universal Tracker support.
7. `pytest`, `bash scripts/ci.sh`, `ruff check .`.
8. Optional manual check by the programmer (not CI, UT is not a dependency): load the built apworld with UT, connect to a test room, compare in-logic checks.

## Tests
`tests/test_tracker.py`, generic over options so options added by plans 016–018 or later are covered without edits:
- `EXPECTED = {f.name for f in fields(WoWForeverOptions)} - {f.name for f in fields(PerGameCommonOptions)}` computed in the test (not via `world_option_names`); `set(fill_slot_data()["options"]) == EXPECTED` and `set(world_option_names()) == EXPECTED`.
- `non_default_options()` in the test: for each name in `EXPECTED`, a value different from the option's default — Toggle: the other value; Range: `range_start` unless that is the default, else `range_end`; Choice: the lowest option value that is not the default; OptionSet: a non-empty proper subset — overridden by a small `OVERRIDES` dict for options with cross-constraints (faction `horde` with a horde start zone, a profession set whose gatherers are included, goal level / steps that still fit the pool). A check asserts every name in `EXPECTED` ends up non-default, so a new option is exercised automatically; if the generic value makes generation fail, the coder adds an override with a comment. Weights stay below 100 so sampling would differ without the all-eligible branch.
- Round trip: source world with `non_default_options()` and seed A; regenerated world via `setup_multiworld(WoWForeverWorld, steps=(), seed=B)` (B ≠ A, default options), `multiworld.re_gen_passthrough = {GAME: WoWForeverWorld.interpret_slot_data(slot_data)}`, `generation_is_fake = True`, then `call_all` for `generate_early`, `create_regions`, `create_items`, `set_rules`. Asserts:
  - every option in `EXPECTED` has the same `.value`;
  - `start_zone`, `faction`, `goal_level`, `selected_professions`, `allowed_zones` equal;
  - regenerated `fill_slot_data()` == source `fill_slot_data()` (whole dict);
  - every source location (with an address) exists in the regenerated world with the same parent region name;
  - for three states — precollected only; precollected + every zone item; every source pool item — the reachable source locations are the same set in both worlds (items made with each world's `create_item`, collected into a `CollectionState` of that world's multiworld).
- Same round trip with default options and seed `DEFAULT_SEED`.
- Legacy slot data (the source dict minus `"options"`) → same logic equivalence for the default-option seed and for a seed with economy rules off and two categories on.
- `inspect.getattr_static(WoWForeverWorld, "interpret_slot_data")` is a `staticmethod`; `interpret_slot_data(d) is d`; `ut_can_gen_without_yaml is True`.
- Passthrough under another game's key → normal generation (same digest as without it); passthrough that is not a Mapping → `OptionError`; unknown option name in `"options"` → ignored.
- Existing `test_the_default_seed_is_unchanged_since_v0_1_0` passes unchanged.

## Decisions for the programmer
Resolved 2026-11-29: the programmer accepted every recommendation below.
- D1 Slot-data format for options (public data format, additive) — (a) one generic `"options"` dict of every world option, built from the options dataclass; (b) one explicit key per option plus a hand-kept mapping table. Recommendation: (a) — new options are covered without code and the test cannot be bypassed by forgetting the table.
- D2 Which locations exist when UT regenerates (UT has another seed, so weighted sampling would pick others) — (a) create every eligible location of the enabled categories (weights treated as 100); UT shows only the server's locations; (b) write the chosen location ids into slot data (about 600 ids for the default seed, several thousand with all weights at 100). Recommendation: (a) — no slot-data growth, and UT's documented filtering does the rest.
- D3 Seeds generated before this version (no `"options"` key) — (a) best effort from the existing keys, which hold everything the logic needs; (b) not supported: UT then generates with defaults and may show wrong logic. Recommendation: (a), about 20 lines.
- D4 YAML-less tracking — (a) `ut_can_gen_without_yaml = True` with a static `interpret_slot_data`; (b) require players to keep their YAML in UT's Players folder. Recommendation: (a).

## Risks / follow-ups
- Implemented deviations (review, accepted): the legacy mapping is `LEGACY_SIMPLE_KEYS` + `LEGACY_ECONOMY_KEYS` + `legacy_options()` instead of one `LEGACY_OPTION_KEYS`, and also restores `start_zone`, `goal`, `goal_skill`, `starting_level`, `starting_skills` and `professions` (plans 016–018); a fifth deterministic tracker branch reads the level zone from slot key `level_zone` (0 = none); a rejected option value raises Archipelago's own error (`KeyError` from `Choice.from_text`).
- Known limit: legacy seeds cannot restore `recipe_sources`, category weights or `trap_percentage`; only a non-default `recipe_sources` changes the shown recipe checks.
- Note (review): tracker branches index `slot_data["professions"]` / `["start_zone"]` directly; corrupt slot data raises KeyError — acceptable, the server always sends both.
- UT is an external tool on its own release cycle; its hooks are a convention, not an Archipelago API. CI cannot run UT; the tests simulate its regeneration as its own code does. If UT changes the contract, only `tracker.py` and the two class attributes need to follow.
- Options with side effects in `generate_early` that read `self.random` (future plans) must take their value from slot data in the tracker branch; the round-trip test catches it when it changes logic or slot data.
- With D2 (a), a regenerated world is larger than the original; generation time in UT rises slightly (all eligible quests, about four times the default 25 %).
