# 024 — Leave out zones below the starting level

Status: implemented (live-client check pending)
Type: feature
Version impact: minor — a new option and one additive, optional slot-data/inbox key (schema stays 1). Default seeds stay byte-identical (the default-seed digest test is unchanged). The next release would be 0.5.0. No version bump or release without the programmer's word.

## Goal
Programmer's request, verbatim: "Make it so zones below a characters level can also be made not relevant for the seed".
A new option (D1) leaves zones the linked character has outleveled (D2) out of the seed. They lose their unlock item, regions, quests, discoveries and any boss, reputation or recipe source that needs them (D4, D5). The addon shows them as "not in your seed". This extends the existing filter for zones above the goal level (plan 008). It does not add a new mechanism.
Out of scope: a hand-picked list of excluded zones; a separate margin option (unless D2 (c) is chosen); excluding high-level zones (`goal_level` already does that); changing how the start zone or the level zone (plan 016) is picked.

## Reuse
- `WoWForeverWorld.generate_early` `allowed_zones` filter (`apworld/wow_forever/__init__.py:128-131`). Every consumer already reads `self.allowed_zones` or the ids derived from it, so narrowing that tuple once covers all of the following with no change of their own:
  - `regions.create_regions` (one region per allowed zone);
  - `items.build_pool` (zone items);
  - `rules.compute_bracket_zone_ids` (logic brackets);
  - `locations.select_locations`: quests use `allowed_zone_ids.issuperset(quest.effective_zones)`;
  - `_extra_category_specs`: boss entrance, discovery zone, reputation `required_ui_map_ids`, recipes via `eligible_recipe_sources`;
  - `_recipe_sources_by_spell` (recipe rules);
  - `_pick_early_zone`.
- Plan 016's invariants: `can_reach_level` only consults brackets from `rules.first_open_bracket(starting_level)` upwards, and `_pick_level_zone` guarantees a precollected zone (or the start zone) covering that bracket with `max_level >= starting_level + 1`. So removing zones whose `max_level < starting_level` keeps the logic complete without touching `rules.py` (proof under Interfaces).
- Universal Tracker (plan 019): `fill_slot_data()["options"]` is built from the options dataclass, `tracker.restore_options` sets every world option, and the generic round-trip test in `tests/test_tracker.py` picks a non-default value for every Toggle by itself. The new option and the deterministic filter (no random draw) are covered with no change to `tracker.py`. Older seeds have no such option, so they get the default (off), which is what they were generated with.
- Addon "unavailable" zone state: `Checks.zoneState` (`addon/WoWForeverAP/Core/Checks.lua:24-46`) already returns `"unavailable"` for zones above `goalLevel`. The map overlay (`UI/MapOverlay.lua`), Checks tab grouping (`Checks.openByZone`), `Style.stateTint`, `STATE_UNAVAILABLE` / `MAP_UNAVAILABLE_BANNER` and `Warnings.zoneWarning` (warns only for `"locked"`) all key off it, so one new branch there covers every surface.
- Client `inbox._OPTIONAL_OPTION_KEYS`, `start_info.start_info_lines`, `Commands.lua` start lines and `descriptions.zone_description` take one addition each, following the `level_zone` / `levelZone` pattern of plan 016.
- New: one Toggle option class, one world attribute and one world method. Nothing existing expresses "zones below the starting level".

## Code layout
- `apworld/wow_forever/options.py` — new `ExcludeOutleveledZones(Toggle)`; field `exclude_outleveled_zones` in `WoWForeverOptions` right after `starting_skills`.
- `apworld/wow_forever/__init__.py`:
  - new attribute `outleveled_zones: tuple[Zone, ...]`;
  - new method `_outleveled_zones()`;
  - narrow `allowed_zones` in `generate_early`;
  - new slot-data key `outleveled_zones`.
- `apworld/wow_forever/start_info.py` — one extra line when zones were left out.
- `apworld/wow_forever/descriptions.py` — one extra sentence in `zone_description` for non-start zones.
- `apworld/wow_forever/client/inbox.py` — `_OPTIONAL_OPTION_KEYS["outleveled_zones"] = "outleveledZones"`.
- `addon/WoWForeverAP/Core/Checks.lua` — `zoneState` returns `"unavailable"` for listed zones; update its doc comment.
- `addon/WoWForeverAP/Commands.lua` — `/wfap start` line `START_OUTLEVELED_ZONES`.
- `addon/WoWForeverAP/Locales/enUS.lua`, `deDE.lua` — `START_OUTLEVELED_ZONES`.
- `apworld/wow_forever/docs/en_World of Warcraft Forever.md` — paragraph in "Starting from an existing character"; mention it in the `/start` paragraph (line ~93). `setup_en.md` lists no options: no change.
- `CHANGELOG.md` — `[Unreleased]` → Added.
- Tests: new `tests/test_outleveled_zones.py`; `tests/test_inbox.py`, `tests/test_tracker.py`, start-info tests (search `start_info_lines` in `tests/`), `tests/test_descriptions.py`, `addon/spec/checks_spec.lua`, `addon/spec/map_overlay_spec.lua`, `addon/spec/commands_spec.lua`.

## Data
No CSV, id, item or location category change.
Slot data (schema stays 1) gets one additive key, always written:
- `outleveled_zones`: list[int], the sorted `ui_map_id`s that the option removed. It is `[]` when the option is off or removes nothing (D7).

Inbox `options.outleveledZones` holds the same list. It is copied only when the slot data has the key: older seeds lack it, and the addon treats a missing key as an empty list.
The `options` slot-data key gains `exclude_outleveled_zones` automatically (plan 019).

## Interfaces
Option (the docstring is the player-facing text; wording per D1/D2/D6):
- `ExcludeOutleveledZones(Toggle)`, display "Exclude Outleveled Zones", default off.
  Doc: "Zones whose top level is below Starting Level are left out of the seed: no unlock item, and no quest, area, boss, reputation or recipe check that needs them. You may still travel, gather and farm there; they just hold no checks. The start zone and the zone for your starting level always stay."

World (`__init__.py`):
- `generate_early`: right after `self.level_zone = self._pick_level_zone()` and before `self.bracket_zone_ids = ...`:
  ```
  self.outleveled_zones = self._outleveled_zones()
  self.allowed_zones = tuple(zone for zone in self.allowed_zones if zone not in self.outleveled_zones)
  ```
  Why there:
  - `_resolve_start_zone` needs the unfiltered start zones.
  - `starting_level` is only known after `_set_goal_and_start`.
  - Every later consumer must see the narrowed tuple.
  - `_pick_level_zone` sees the same candidates either way, because candidates have `max_level >= starting_level + 1` and are never outleveled. So its draw, and every draw before it, is unchanged.
- `_outleveled_zones(self) -> tuple[Zone, ...]`:
  - Returns `()` when `not self.options.exclude_outleveled_zones`.
  - Otherwise returns the zones of `self.allowed_zones` (in data order) with `zone.max_level < self.starting_level` (D2 (a)), skipping `self.start_zone` (D3 (a)).
  - It draws no random number. Under Universal Tracker the options are restored first, so it gives the same result.
  - Defensive assertion: `self.level_zone` is never in the result. Use `if ...: raise RuntimeError(...)` with a message, not `assert`.
- `fill_slot_data`: `"outleveled_zones": sorted(zone.ui_map_id for zone in self.outleveled_zones)`.

Why the logic stays complete (no `rules.py` change):
- `can_reach_level` checks brackets `b0 = first_open_bracket(starting_level)` (where `b0 <= starting_level < b0 + 5`) and above.
- For bracket `b0`: a removed zone has `max < starting_level`, so the start zone or the level zone still covers it, as plan 016 guarantees. With no level zone, `starting_level < start_zone.max_level`, so the start zone (1–10/12) covers `b0`. The start zone is never removed (D3).
- For every bracket `b > b0`: `b > starting_level`, so any zone covering it has `max >= b > starting_level` and is kept.
- `has_zone` is never called with a removed id, because no location or region references it.

`start_info.start_info_lines`: after the level-zone line, when `slot_data.get("outleveled_zones")` is a non-empty list, append `f"Outleveled zones left out: {len(...)}"`. A missing key or `[]` adds nothing.

`descriptions.zone_description`: for `not zone.is_start`, append `f"Left out of seeds with exclude_outleveled_zones whose starting_level is above {zone.max_level}."` after the goal_level sentence.

Client: `inbox._OPTIONAL_OPTION_KEYS` gains `"outleveled_zones": "outleveledZones"`. `build` already copies only present keys.

Addon:
- `Checks.zoneState`:
  - Add a branch after the `goalLevel` branch and before the `hasItem` check. If `uiMapId` is in `options.outleveledZones` (a list; use a small local helper `listContains(list, value)` that tolerates nil / non-table), return `"unavailable"`.
  - The start zone keeps returning `"start"` because that branch comes first.
  - Doc comment: "... or a zone the seed left out as outleveled".
- `Commands.lua` start lines: after the `START_LEVEL_ZONE` line, when `type(options.outleveledZones) == "table" and #options.outleveledZones > 0`, append `ns.L.START_OUTLEVELED_ZONES:format(#options.outleveledZones)`.
- Locales: `START_OUTLEVELED_ZONES` = enUS `"Outleveled zones left out: %d"`, deDE `"Ausgelassene Gebiete unter deiner Startstufe: %d"`.
- There is no warning on entering such a zone (D6 (a)). This is already true for `"unavailable"`.

## Effects to know (all automatic through `allowed_zones`)
- **Item pool and locations**:
  - Each removed zone takes its unlock item (−1 progression) and its regions' locations:
    - discoveries in it (sampled at `discovery_weight` over a smaller candidate list);
    - quests whose `effective_zones` include it (most were already dropped by plan 016 D4 (a), since `effective_level < starting_level`);
    - bosses with the entrance there;
    - reputations whose `required_ui_map_ids` include it;
    - recipes whose only allowed sources lie there.
  - `build_pool`'s "too many items" OptionError gets *less* likely: without the option a level-50 seed still carries ~30 low-zone items whose locations are mostly gone. Filler and care packages shrink with the location count, and care packages are cut first.
  - The sphere-1 situation is plan 016's (start zone + level zone + early zone, all kept). The sweep test below pins the absence of FillError. If any sweep case fails, stop and report; do not redesign.
- **Level zone / early zone**: both are always kept (their `max_level >= starting_level + 1`), so neither draw changes.
- **Dungeons**: an entrance in a removed zone drops the dungeon's boss checks and its instance-drop recipe sources (D5 (a)). Examples: Razorfen Downs (35, The Barrens 10–25) from starting level 26; Scarlet Monastery (25, Tirisfal) and Gnomeregan (19, Dun Morogh) from 11 when those are not the start zone.
- **Reputation**: city reputations whose home zone is a start zone (Ironforge/Gnomeregan Exiles → Dun Morogh, Darnassus → Teldrassil, Undercity → Tirisfal, …) drop from starting level 11 unless that zone is the seed's start zone (D5).
- **Recipes**: trainer and city sources (`ui_map_id == 0`) are unaffected. A recipe stays when any allowed source remains.
- **Default seeds**: the option is off, so nothing changes. Even when it is on, `starting_level <= 10` removes nothing (every zone has `max_level >= 10`).

## Security and user data
None. No secrets, no personal data. The ToS boundary is unchanged (SavedVariables/inbox only).

## UI
No new frame or state. Removed zones use the existing "not in your seed" look: grey header in the Checks tab, dark map fill and the "Not in your seed" banner. There is one new `/wfap start` line. Read `docs/ai/ui.md` before wording the locale strings.

## Steps
1. `options.py`: `ExcludeOutleveledZones` and the dataclass field.
2. `__init__.py`: attribute, `_outleveled_zones`, the `generate_early` narrowing at the stated place, the slot-data key.
3. `start_info.py` line; `descriptions.py` sentence.
4. `client/inbox.py` optional key.
5. Addon: `Checks.zoneState` branch, `Commands.lua` line, both locales.
6. Docs (`en_World of Warcraft Forever.md`) and the CHANGELOG line under `[Unreleased]` → Added: "Exclude outleveled zones (plan 024): the new `exclude_outleveled_zones` option (off by default) leaves zones whose top level is below `starting_level` out of the seed, with their unlock item and every check that needs them; the start zone and the zone for the starting level stay. The addon shows them as not in your seed. New slot data key `outleveled_zones` (additive, schema stays 1). Default options keep today's seeds identical."
7. Tests (below); run `pytest`, `ruff check .`, `luacheck addon`, `bash scripts/ci.sh`.

## Tests
New `tests/test_outleveled_zones.py`, built on `test_goal_level.GoalWorldBase.generate`:
- **Digest**: `tests/test_goal_level.py` is unchanged and passing (no edit to `DEFAULT_SEED_DIGEST`). The default seed with `exclude_outleveled_zones: true` (`starting_level` 1) gives the same `seed_digest` as the default; so does `starting_level=9` with the option on vs. off.
- **Removal**: alliance, `start_zone=elwynn_forest`, `starting_level=30`, option on, `discovery_checks` on:
  - `outleveled_zones` is exactly the alliance/both zones with `max_level < 30` except Elwynn Forest (compute the expectation from `load_game_data()`, do not hardcode);
  - none of their items is in the pool or precollected;
  - no location's parent region is one of them;
  - Elwynn Forest and `world.level_zone` are in `allowed_zones`;
  - slot data `outleveled_zones` is the sorted id list.
- **Threshold edge**: `starting_level=20`, option on → Westfall (10–20) is kept and Loch Modan (10–20) is kept; `starting_level=21` → both removed.
- **Off**: the same options with the option off → `outleveled_zones == ()`, slot data `[]`, `allowed_zones` as before.
- **Start zone kept**: `start_zone=dun_morogh`, `starting_level=30`, option on, `reputation_checks` on → Dun Morogh stays and the Ironforge reputation checks stay; with `start_zone=elwynn_forest` they are absent (D5).
- **Bosses / recipes**: `boss_checks` and `recipe_checks` on (`recipe_sources` incl. drop), `starting_level=30`, option on → no boss location whose instance entrance is removed. Every remaining recipe has at least one source outside the removed zones (assert through `world.recipe_sources_by_spell`).
- **Logic intact**: for `starting_level` in (20, 30, 50), option on, a state with only the precollected items reaches `can_reach_level(starting_level + 1)`, and a state with every pool item reaches the goal.
- **Same draws**: for one seed with `starting_level=30`, `world.start_zone`, `world.level_zone` and `world.selected_professions` (solo mode) are equal with the option on and off.
- **Sweep (FillError regression)**: faction (alliance, horde) × `starting_level` (20, 35, 50, 59) × `discovery_checks` (true, false), option on, seeds `range(1, 11)`. Every one generates without FillError or OptionError. If CI time grows noticeably, keep the 59 and 50 rows only and say so in the report.

Other tests:
- `tests/test_tracker.py`:
  - In `test_the_non_default_seed_exercises_the_random_draws` add `self.assertTrue(world.outleveled_zones)`. The generic non-default value sets the Toggle on with `starting_level` 20.
  - `assert_same_seed_facts` already compares `allowed_zones`; also compare `outleveled_zones`.
  - The round trip must still pass unchanged.
- `tests/test_inbox.py`: `outleveledZones` is copied when present and absent when the slot data lacks it.
- Start-info tests: `outleveled_zones` `[1429, 1426]` → line "Outleveled zones left out: 2"; `[]` or missing → no line; the default slot data still gives exactly its lines.
- `tests/test_descriptions.py`: update the two pinned strings (Westfall, Darkshore) to end with the new sentence; Elwynn Forest (a start zone) has no such sentence.
- `addon/spec/checks_spec.lua`:
  - a zone in `outleveledZones` → `"unavailable"`, also when its item was received;
  - the start zone listed by mistake → still `"start"`;
  - a missing or non-table `outleveledZones` → behaviour unchanged.
- `addon/spec/map_overlay_spec.lua`: an outleveled zone gets the `unavailable` tint and the banner.
- `addon/spec/commands_spec.lua`: `/wfap start` has `START_OUTLEVELED_ZONES` only when the list is non-empty.

## Decisions for the programmer
Resolved 2026-12-01: the programmer accepted every recommendation below (D1-D7 = a), including the D7 data-format addition.
- **D1 Option shape and default.**
  - (a) `exclude_outleveled_zones` Toggle, default off.
  - (b) The same Toggle, default on: the default digest still holds because `starting_level` 1 removes nothing, but existing YAMLs with `starting_level > 10` would change seeds silently.
  - (c) A Choice `outleveled_zones: keep | exclude | exclude_with_margin`.
  - **Recommend (a)**: the request says "can also be made"; it is opt-in and changes nothing for anyone who does not set it.
- **D2 Threshold for "below the character's level".**
  - (a) `zone.max_level < starting_level`: the zone's whole range is below the character. Westfall 10–20 stays at 20 and leaves at 21. This keeps quests at exactly the starting level.
  - (b) `zone.max_level <= starting_level`: matches plan 016's "no longer covers the next level" rule. Westfall leaves at 20.
  - (c) `zone.max_level + margin < starting_level` with a margin (fixed 5, or a new Range option): keeps nearly-outleveled zones.
  - **Recommend (a)**: the literal reading of "below", and zones.csv `max_level` is already the p90 of quest levels (plan 021).
- **D3 The start zone.**
  - (a) It always stays, even when outleveled. It is precollected (it costs no pool slot), `has_zone`, the addon's "start" state and the bracket guarantee depend on it, and its discovery checks are sphere-0 room for the fill.
  - (b) It is removed like the others but stays "start" for the addon. Its discoveries go, but the bracket proof then relies on the level zone alone, and `has_zone`/regions need special-casing.
  - (c) It stays as a zone, but its checks are dropped.
  - **Recommend (a)**.
- **D4 Quests in a removed zone that the character can still do** (`effective_level >= starting_level` although above the zone's `max_level`, about the top 10 % per zone).
  - (a) Leave them out with the zone. "Not in your seed" then means nothing there counts, which is consistent with the map and Checks tab.
  - (b) Keep them and waive the zone item in their rule. They would show under a "not in your seed" header, which is confusing, and need a rules change.
  - **Recommend (a)**.
- **D5 Content that only passes through a removed zone** (dungeon entrances, reputation home zones, vendor/drop recipe sources).
  - (a) Leave it out with the zone. This is automatic through `allowed_zone_ids`, as for zones above the goal level and other-faction zones. The cost: e.g. Scarlet Monastery, Gnomeregan, Razorfen Downs boss checks and city reputations whose home zone is an outleveled start zone.
  - (b) Keep it and treat removed zones as open for those rules. This needs a new "open without item" zone notion in `rules.has_zone`, the regions and the addon (a fifth zone state).
  - **Recommend (a)**: boss and reputation checks are off by default, and boss data is still empty.
- **D6 Honor rule inside a removed zone.**
  - (a) Free: travel, kill, gather and loot are allowed. It holds no checks, and low-skill gathering for a high-level character needs low zones (the material logic counts level only, not zones). The addon gives no warning, as today for "not in your seed".
  - (b) Travel only, like a locked zone. This makes low-bracket gathering impossible outside the start and level zones, and would need a warning and a logic change.
  - **Recommend (a)**: it goes into the option doc, the game doc and the item description.
- **D7 Data format.**
  - (a) Slot data `outleveled_zones` as a list of removed zone ids (inbox `outleveledZones`). The addon only looks ids up, so a later threshold change (D2 (c)) needs no addon change.
  - (b) A bool plus the addon recomputing `max < startingLevel` from its zone data, like `goalLevel`.
  - Both are additive and optional; schema stays 1; older seeds and addons keep working.
  - **Recommend (a)**. Confirm this public data-format addition.

## Risks / follow-ups
- An old addon with a new seed ignores `outleveledZones`. Removed zones then show as "locked" (red, with an entry warning) although no item will come. Ship the addon and apworld together; the CHANGELOG says so.
- zones.csv ranges are provisional (plan 001 D2, plan 021). A range change moves which zones are removed, and seeds made before and after differ. The sweep covers today's data only.
- With D5 (a), a high starting level plus `boss_checks`/`reputation_checks` can leave those categories almost empty. `sample_by_weight` with no candidates returns nothing (no error). Mention this in the game doc.
- Plans written in parallel that touch `generate_early`, slot data or `inbox._OPTIONAL_OPTION_KEYS` will conflict; the second to land rebases.
- Result (commit 0098cc2): default-seed digest unchanged; FillError sweep (both factions x starting level 20/35/50/59 x discovery on/off x seeds 1-10, 160 cases) passes.
- Deviation: the early zone can differ between option on and off. `select_locations` draws before `_pick_early_zone`, and a smaller location set changes how many draws it makes. The start zone, level zone and professions stay identical; the early zone is still a kept zone covering `max(11, starting_level + 1)`, so logic is unaffected. The "Same draws" test checks start zone, level zone and professions only.
- Accepted minor review notes: the edited `/start` paragraph in the game doc is not rewrapped; the start-info tests sit in `tests/test_profession_modes.py`, next to the existing ones.
