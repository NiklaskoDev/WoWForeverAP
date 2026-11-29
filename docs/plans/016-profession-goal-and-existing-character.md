# 016 — Profession goal and starting from an existing character

Status: implemented (amended 2026-11-29; live-client check pending)
Type: feature
Version impact: minor — new options, additive slot-data and inbox keys, backward compatible; defaults keep today's seeds identical (default-seed digest test unchanged). Next release would be 0.4.0. No version bump or release without the programmer's word.

## Goal
1. **Profession goal.** A `goal` option chooses what wins: reaching `goal_level` (today, default), getting the goal professions to `goal_profession_skill`, or both. This makes a profession-levelling run possible.
2. **Start from an existing character.** A partly levelled alt joins a seed sensibly: `starting_level` and `starting_skills` tell the generator what the character already has, so the seed contains no checks the character can never fire (level and skill milestones at or below its start, see D4 for quests) and the logic treats levels and profession tiers it already has as reached. Progress made before linking still never counts (link baselines of plans 001/004 stay as they are).
3. **Level-fitting zone at the start** (amendment 2026-11-29). When `starting_level` is at or above the start zone's top level, the seed also unlocks one zone of the player's faction whose range covers the next level, so a level-20 alt starts with e.g. Redridge Mountains or The Barrens.

Completes scout idea #8 (the level cap shipped in plan 008).
Out of scope: recipe checks (plan 017); a per-character start in team slots (one value per slot); changing how the start zone itself is chosen (start zone rules stay as in 001/008 — the level zone is given in addition); counting pre-link progress (only if the programmer picks D4 (c)).

## Reuse
- `options.py` patterns: `GoalLevel(Range)`, `Professions(OptionSet)`; Archipelago `Choice`, `Range`, `OptionCounter` (exists in the pinned AP 0.6.8, `Options.py` line 950, with `min`/`max`).
- `locations.select_locations` / `milestone_levels` (goal level is always a check — the goal skill gets the same treatment), `profession_location_name` (names "Alchemy 300" already exist for skills 1..300 in the static table, so no id/name change).
- `rules.has_profession_tier`, `rules.has_material_access`, `rules.tier_for`, `rules.can_reach_level` — the goal rule is built from them.
- `items.build_pool` + `multiworld.push_precollected` (already used for the start zone) for tiers the character already has and for the level zone.
- `_pick_early_zone` candidate filter (`min_level <= level <= max_level`, sorted by `ui_map_id`) is the pattern for `_pick_level_zone`; `rules._first_open_bracket` (made public) gives the bracket the logic needs first.
- Addon: `Link.link` baselines (`linkedLevel`, `skillAtLink`) and `LINK_LEVEL_WARNING`; `Detect/Level.lua` goal call; `Tracker.goalForPlayer`.
- Client: `wow_client.goal_to_send` and `inbox._OPTION_KEYS` / `_OPTIONAL_OPTION_KEYS`.
- No new module: every change extends an existing function. One new helper module would add nothing.

## Code layout
- `apworld/wow_forever/options.py` — new `Goal(Choice)`, `GoalProfessionSkill(Range)`, `StartingLevel(Range)`, `StartingSkills(OptionCounter)`; fields in `WoWForeverOptions` right after `goal_level` in that order: `goal`, `goal_profession_skill`, `starting_level`, `starting_skills`. `StartingLevel` docstring mentions the level zone (amendment).
- `apworld/wow_forever/__init__.py` — new world attributes and validation in `generate_early`; precollected tiers in `create_items`; early-zone level; slot data keys; amendment: `level_zone`, `_pick_level_zone`, precollect it, keep it out of the early-zone draw.
- `apworld/wow_forever/locations.py` — `milestone_levels` gets `starting_level`; `select_locations` gets keyword args `starting_level`, `starting_skills`, `goal_skill_line_ids`, `goal_skill`.
- `apworld/wow_forever/rules.py` — `can_reach_level` honours `world.starting_level`; new `can_reach_goal`; `set_rules` uses it; amendment: rename `_first_open_bracket` → `first_open_bracket` (public, used by `__init__.py`).
- `apworld/wow_forever/items.py` — `build_pool` leaves precollected tiers and (amendment) the level zone out.
- `apworld/wow_forever/start_info.py` — extra lines when the goal is not the level, for the starting level and (amendment) the level zone.
- `apworld/wow_forever/client/inbox.py` — optional option keys (amendment: `level_zone` → `levelZone`).
- `apworld/wow_forever/client/wow_client.py` — goal decision for profession goals (D5).
- `addon/WoWForeverAP/Detect/Level.lua` — level goal only when the goal kind includes the level.
- `addon/WoWForeverAP/Core/Tracker.lua` — `goalForPlayer` message per goal kind.
- `addon/WoWForeverAP/Detect/Professions.lua` — "profession goal done" notice.
- `addon/WoWForeverAP/Core/Link.lua` — warnings compare with the slot's starting values; completed-quest count (D4).
- `addon/WoWForeverAP/Commands.lua` — `/wfap start` shows the goal kind and skill, (amendment) the level zone.
- `addon/WoWForeverAP/Locales/enUS.lua`, `deDE.lua` — new strings.
- `apworld/wow_forever/docs/en_World of Warcraft Forever.md` — goal and existing-character sections (amendment: level zone paragraph), option list.
- `README.md` — "Unconfirmed": `C_QuestLog.IsQuestFlaggedCompleted` (only with D4 (a)/(b)).
- `CHANGELOG.md` — `[Unreleased]` → Added (amendment: one line for the level zone).
- Tests: `tests/test_goal_level.py` (digest untouched), new `tests/test_profession_goal.py`, new `tests/test_existing_character.py`, `tests/test_inbox.py`, `tests/test_client_sync.py`, `tests/test_start_info*.py` (where start info is tested), `addon/spec/link_spec.lua`, `addon/spec/detect_spec.lua`, `addon/spec/main_spec.lua` as needed.

## Data
No CSV change, no id change, no new location or item category.
Slot data (schema stays 1) gets additive keys, always written:
- `goal`: `"level"` | `"professions"` | `"level_and_professions"`
- `goal_skill`: int (the goal profession skill; written even for `"level"`)
- `goal_locations`: list[int] — location ids of the "<Profession> <goal_skill>" checks that must all be checked; `[]` for `"level"`
- `starting_level`: int
- `starting_skills`: dict[int, int] — skillLineID → starting skill, only selected professions with a value > 0
- `level_zone`: int (amendment) — `ui_map_id` of the level zone, `0` when none (same "no zone" convention as `RANDOM_START_ZONE = 0`)
Inbox `options` gets the same as `goalKind`, `goalSkill`, `goalLocations`, `startingLevel`, `startingSkills`, `levelZone`, copied only when present in the slot data (older seeds lack them; the addon falls back to "level" / 1 / {} / no level zone).

## Interfaces
Options (docstrings are the player-facing text; keep them short):
- `Goal(Choice)`: display "Goal"; `option_level = 0` (default), `option_professions = 1`, `option_level_and_professions = 2`. Doc: "What wins the game. level: reach Goal Level. professions: get every goal profession (see D2) to Goal Profession Skill. level_and_professions: both."
- `GoalProfessionSkill(Range)`: display "Goal Profession Skill"; `range_start = 75`, `range_end = max_tier_skill(_DATA)` (300; import from `locations` is not possible in options.py because of import order — compute `max(t.max_skill for t in _DATA.profession_tiers)` there), `default = range_end`. Ignored when `goal` is `level`.
- `StartingLevel(Range)`: display "Starting Level"; `range_start = 1`, `range_end = MAX_GOAL_LEVEL - 1`, `default = 1`. Doc: "Level of the character(s) you link. Level checks up to it are left out and the logic counts it as reached. If it is at or above the start zone's top level, a zone for the next level is unlocked as well. Progress made before linking never counts."
- `StartingSkills(OptionCounter)`: display "Starting Skills"; `valid_keys` = profession keys; `min = 0`, `max = range_end` of GoalProfessionSkill; `default = {}`. Doc: "Profession skill your character already has, e.g. {alchemy: 150}. Skill checks up to it are left out and the profession tiers it needs are given at the start."

World (`__init__.py`), in `generate_early`, after `self._check_self_found_materials()` and before `bracket_zone_ids` (`_set_goal_and_start` draws no random number; `_pick_level_zone` draws only when triggered, so default seeds stay identical):
- `self.goal_kind = self.options.goal.current_key`
- `self.starting_level = self.options.starting_level.value`
- `self.starting_skills: dict[int, int]` — `{profession.skill_line_id: value}` for selected professions whose key has a value > 0; keys of professions that are not selected are ignored with `logging.warning(f"{player_name}: starting_skills {key} ignored, not a selected profession")`.
- `self.goal_skill = self.options.goal_profession_skill.value`
- `self.goal_skill_line_ids: frozenset[int]` — empty for `level`; otherwise per D2 (recommended: selected primaries).
- Validation, each an `OptionError` naming the player and the options:
  - `starting_level >= goal_level`.
  - a starting skill above `top_skill` (highest `max_skill` of `self.allowed_tiers`).
  - goal includes professions and `goal_skill > top_skill` (D3; message says which `goal_level`/`content_release` limit it).
  - goal includes professions and `goal_skill_line_ids` is empty (no primary selected, D2).
  - goal includes professions and a goal profession's starting skill `>= goal_skill`.
- `self.level_zone = self._pick_level_zone()` (amendment) — called right after `self._set_goal_and_start()`, before `bracket_zone_ids`; see "Amendment 2026-11-29".
- `select_locations(..., starting_level=self.starting_level, starting_skills=self.starting_skills, goal_skill_line_ids=self.goal_skill_line_ids, goal_skill=self.goal_skill)`.
- `self.goal_location_ids: tuple[int, ...]` — sorted ids of the goal-skill locations (empty for `level`).
- `self.precollected_tiers: dict[int, int]` — skillLineID → `rules.tier_for(self, skill).tier` for every starting skill (the tier containing the skill is already trained). Set after `allowed_tiers`.
- `create_items`: after `push_precollected(start zone)`, (amendment) `push_precollected(self.level_zone.item_name)` when `self.level_zone` is not None, then for each `(line, count)` push `count` × `professions_by_id[line].item_name`.
- `_pick_early_zone`: level `max(EARLY_ZONE_LEVEL, self.starting_level + 1)` instead of `EARLY_ZONE_LEVEL` (default 1 → 11, unchanged); (amendment) candidates also exclude `self.level_zone`.
- `fill_slot_data`: the six keys from "Data".

`locations.py`:
- `milestone_levels(step, goal_level, starting_level=1)`: as today, then drop levels `<= starting_level`. The goal level stays (validation guarantees it is above).
- `select_locations(..., *, goal_level=MAX_GOAL_LEVEL, starting_level=1, starting_skills=None, goal_skill_line_ids=frozenset(), goal_skill=0)`:
  - quests per D4 (recommended (a): additionally `quest.effective_level >= starting_level`; with 1 nothing changes);
  - levels: `milestone_levels(level_step, goal_level, starting_level)`;
  - profession skills: `skills = set(range(profession_step, top_skill + 1, profession_step))`; add `goal_skill` when the line is in `goal_skill_line_ids`; drop skills `<= starting_skills.get(line, 0)`; append in ascending order (keeps today's order when nothing is added or dropped).
  - extra categories unchanged.

`rules.py`:
- `can_reach_level(state, world, level)`: `if level <= world.starting_level: return True`; loop brackets `range(first_open_bracket(world.starting_level), level, LEVEL_BRACKET_SIZE)` where `first_open_bracket(s) = 1 + ((s - 1) // LEVEL_BRACKET_SIZE) * LEVEL_BRACKET_SIZE` (1 for s = 1, so default logic is identical). Amendment: the helper is public (`first_open_bracket`, no leading underscore); behaviour unchanged.
- `can_reach_goal(state, world) -> bool`: level part `can_reach_level(state, world, world.goal_level)` when `goal_kind` is `level` or `level_and_professions`; profession part `all(has_profession_tier(state, world, line, world.goal_skill) and has_material_access(state, world, line, world.goal_skill) for line in world.goal_skill_line_ids)` when it includes professions.
- `set_rules`: Goal location rule `lambda state: can_reach_goal(state, world)`.
- `has_profession_tier` needs no change: precollected tier items are in `state`. `has_zone` needs no change: the precollected level-zone item is in `state`.

`items.build_pool`: profession items `tier_count - world.precollected_tiers.get(profession.skill_line_id, 0)` per profession; (amendment) zone names also skip `world.level_zone` when it is not None (exclude the set `{start_zone.ui_map_id, level_zone.ui_map_id}`); update the docstring ("all but the precollected start and level zones").

`start_info.start_info_lines`: unchanged five lines; when `slot_data.get("goal")` is `professions` or `level_and_professions`, append `"Goal: professions at skill {goal_skill}"` / `"Goal: level {goal_level} and professions at skill {goal_skill}"`; when `starting_level > 1`, append `"Starting level: {n}"`; (amendment) when `slot_data.get("level_zone")` is a non-zero int, append `"Zone for your starting level: {_zone_name(level_zone, data)}"` after the starting-level line. Missing keys add nothing. The spoiler header (`write_spoiler_header`) and the client's `/start` use this function, so both show it without further change.

Client:
- `inbox._OPTIONAL_OPTION_KEYS = {"goal": "goalKind", "goal_skill": "goalSkill", "goal_locations": "goalLocations", "starting_level": "startingLevel", "starting_skills": "startingSkills", "level_zone": "levelZone"}`; `build` copies those present. `_OPTION_KEYS` and the missing-key error stay as they are.
- `wow_client.goal_reached(slot_data: Mapping, addon_goal: bool, checked: Iterable[int]) -> bool` (pure): kind = `slot_data.get("goal", "level")`; level part = `addon_goal` if kind in (`level`, `level_and_professions`) else True; profession part = `set(slot_data.get("goal_locations", ())) <= set(checked)`; return both. `sync_from_savedvars` calls `goal_to_send(goal_reached(self.slot_data, self.saved_state.goal_reached(slot_key), self.checked_locations), self.finished_game)`. Use whatever attribute already holds the slot data in the client (search `slot_data` in `wow_client.py`).

Addon:
- `Level.goalCountsLevel(slot)`: `options.goalKind` nil or `"level"` or `"level_and_professions"`. `Level.onLevelUp` calls `goalForPlayer` only then.
- `Tracker.goalForPlayer`: message `GOAL_REACHED` when kind is level (or nil); `GOAL_LEVEL_PART_DONE` for `level_and_professions` (still sets `slot.goal`, the client combines).
- `Professions.goalDone(slot, pending)` (pure): true when kind includes professions and every id of `options.goalLocations` is in the inbox `checked` set or in `pending` (outbox). `Professions.scan` says `GOAL_PROFESSIONS_DONE` once per slot (remember in `ns.db.slots[slotKey].profGoalNotified = true`) — a notice only; the client decides the goal.
- `Link.link`: replace `if level > 1` with `if level > (options.startingLevel or 1)`; add `{ "LINK_SKILL_WARNING", professionName, rank, start }` for every slot profession whose `skills[line]` is above `(options.startingSkills or {})[line] or 0`. With D4 (a)/(b): `Link.completedSeedQuests(slot, isCompleted)` (pure, `isCompleted` = `C_QuestLog.IsQuestFlaggedCompleted` passed in) counts seed quest locations already completed; > 0 → `{ "LINK_QUESTS_DONE", count }`. Missing API → skip silently.
- `Commands.lua` start lines: `START_GOAL_PROFESSIONS` (`"Goal: professions at skill %d"`) / `START_GOAL_BOTH` per kind; `START_LEVEL` when startingLevel > 1; (amendment) `START_LEVEL_ZONE` with `ns.Names.zone(options.levelZone)` when `(tonumber(options.levelZone) or 0) > 0`, appended after the `START_LEVEL` line.
- Zone state (`Checks.zoneState`) needs no change: the precollected level-zone item arrives as a received item, so the zone shows as unlocked.
- Locale strings (enUS and deDE): `GOAL_LEVEL_PART_DONE`, `GOAL_PROFESSIONS_DONE`, `LINK_SKILL_WARNING`, `LINK_QUESTS_DONE`, `START_GOAL_PROFESSIONS`, `START_GOAL_BOTH`, `START_LEVEL`, (amendment) `START_LEVEL_ZONE` (enUS `"Zone for your starting level: %s"`, deDE `"Gebiet für deine Startstufe: %s"`); reword `LINK_LEVEL_WARNING` to "This character is level %d, above the seed's starting level %d. Progress made before linking does not count." (two args; update the call and specs).

## Amendment 2026-11-29 — level-fitting zone at the start
Why: start zones cover at most level 12. With `starting_level` at or above that, D4 (a) and `milestone_levels` drop nearly every check in the start zone and every level check up to the start, and `can_reach_level(starting_level + 1)` needs a locked bracket zone, so sphere 1 is almost empty (coder: 1/40 seeds FillError at `starting_level` 20 with defaults, 40/40 with `discovery_checks` off, also at 50). Programmer's choice: give one level-fitting zone at the start.

New world attribute `level_zone: Zone | None` (declare next to `start_zone`). New method `WoWForeverWorld._pick_level_zone(self) -> Zone | None`, called in `generate_early` right after `self._set_goal_and_start()`:
1. **Trigger**: `self.starting_level >= self.start_zone.max_level` (the start zone does not cover the next level). Not triggered → `return None` with no `self.random` call. Default `starting_level = 1` never triggers, so the default-seed digest stays unchanged. Zephra's Isle (1–12) triggers from 12, the other start zones (1–10) from 10.
2. **Candidates**, from `self.allowed_zones` (already: release <= `content_release`, faction `self.faction` or `"both"`, `min_level <= goal_level`):
   - `not zone.is_start` (start zones are 1–12 zones whose low quests D4 (a) drops; recommendation, minor);
   - `zone.min_level <= next_level <= zone.max_level` with `next_level = self.starting_level + 1` (always `<= goal_level` by validation). A zone whose `max_level == starting_level` does **not** count (e.g. Westfall 10–20 at starting level 20) — it no longer covers the next level;
   - the logic bracket `bracket = rules.first_open_bracket(self.starting_level)` is covered by the zone or by the start zone (`min_level <= bracket <= max_level`). Why: `can_reach_level(next_level)` needs exactly that bracket; without this filter a zone like Duskwood (18–30) at starting level 20 (bracket 16) would open almost nothing in logic and the FillError would remain. With today's `zones.csv` this gives, at 20: Alliance Redridge Mountains / Stonetalon Mountains, Horde The Barrens / Stonetalon Mountains; at 50: Azshara / Blasted Lands; every starting level 10..59 has at least one candidate for both factions.
3. **Choice**: `self.random.choice(sorted(candidates, key=lambda zone: zone.ui_map_id))` — one draw, only when triggered.
4. **No candidate** → `OptionError(f"{self.player_name}: starting_level {self.starting_level} is above the start zone {self.start_zone.name}, and no zone for level {next_level} is open to faction {self.faction} in this content_release. Lower starting_level")`. Unreachable with today's data; guards data/release changes.
5. **Explicit `start_zone`**: same rule on the resolved start zone (the option only offers start zones). The start zone stays as chosen; the level zone is given in addition. E.g. Zephra's Isle + starting level 11 → no level zone; Elwynn Forest + starting level 11 → Westfall, Darkshore or Loch Modan.
6. **Precollect** in `create_items` (see Interfaces) and leave it out of `build_pool` (one more filler/care-package slot, no pool-size error possible).
7. **Early zone**: `_pick_early_zone` keeps its level `max(EARLY_ZONE_LEVEL, starting_level + 1)` and its one draw, and additionally excludes `self.level_zone`, so a triggered seed gets a second zone for the next level placed early. Recommendation (minor, keeps 001's early-zone behaviour and more sphere-1/2 room): keep it rather than drop it.
8. **Show it**: slot data `level_zone`, inbox `levelZone`, `start_info` line (spoiler header and client `/start`), `/wfap start` line `START_LEVEL_ZONE`; docs paragraph in `en_World of Warcraft Forever.md` under the existing-character section; CHANGELOG line "A starting level above the start zone also unlocks a zone for the next level."

## Security and user data
None. No secrets, no personal data; ToS boundary of plan 001 unchanged (official API only, data only via SavedVariables/inbox file).

## UI
Chat messages and `/wfap start` lines only (existing Notify and Commands); no new frame. Read `docs/ai/ui.md` before changing wording.

## Steps
1. Options (`options.py`) and their docstrings.
2. `generate_early` attributes and validation; `_pick_early_zone` level.
   2a. (amendment) `rules._first_open_bracket` → `first_open_bracket` (update its caller); `level_zone` attribute, `_pick_level_zone`, call in `generate_early`; precollect in `create_items`; exclude from `build_pool` and `_pick_early_zone`.
3. `locations.milestone_levels` / `select_locations` keyword args.
4. `rules.can_reach_level`, `can_reach_goal`, `set_rules`.
5. `items.build_pool` and precollected tiers in `create_items`.
6. Slot data keys (incl. `level_zone`); `start_info.py` (incl. level-zone line).
7. Client: `inbox._OPTIONAL_OPTION_KEYS` (incl. `level_zone`), `wow_client.goal_reached`.
8. Addon: Level, Tracker, Professions, Link, Commands (incl. `START_LEVEL_ZONE`), locales.
9. Docs (`en_World of Warcraft Forever.md`, README Unconfirmed), CHANGELOG.
10. Tests (below); run `pytest`, `ruff check .`, `bash scripts/ci.sh`.
Already implemented (commits 4595e62, a20efc0): steps 1–10 without the amendment items; the coder now does 2a and the amendment parts of 6–10.

## Tests
- `test_goal_level.py` unchanged and passing (digest `834faeae…`, counts 591/591).
- Explicit defaults (`goal=level`, `goal_profession_skill=300`, `starting_level=1`, `starting_skills={}`) → same digest as the default seed.
- `goal=professions`, solo mode, alchemy+mining selected, `goal_profession_skill=230` → "Alchemy 230" and "Mining 230" in the seed (not a step multiple), slot data `goal_locations` holds exactly their ids; secondaries get no goal location; seed passes the generic fill/beatability tests.
- Goal rule: with only tier items for Expert, `can_reach_goal` false at goal skill 230, true after the 4th tier and the levels/materials.
- `goal=level_and_professions` → goal rule needs both (state with tiers but without level zones is false).
- `goal_profession_skill` above the allowed tiers (e.g. `goal_level=20`, skill 300) → OptionError; no primary selected with a profession goal → OptionError.
- `starting_level=20` → no "Reach Level 2..20", "Reach Level 21+" present; with D4 (a) no quest with `effective_level < 20`. (Amendment: `can_reach_level` with an empty state at 20 is still true; at 21 it is now true with only the precollected items, because the level zone covers bracket 16 — adjust the existing assertion that 21 needs a bracket-16 zone to check it against a state without the level-zone item.)
- `starting_level >= goal_level` → OptionError.
- `starting_skills={alchemy: 150}` → no "Alchemy 1..150" checks; 2 "Progressive Alchemy" precollected, 2 fewer in the pool; `{alchemy: 160}` → 3 precollected; above top skill → OptionError; a key for an unselected profession → ignored, warning logged.
- `goal_reached`: level kind follows addon flag; professions kind ignores addon flag and needs all goal locations checked; both needs both; missing keys (old seed) behave like level.
- `inbox.build`: optional keys copied when present (incl. `levelZone`), absent otherwise; old slot data without them still builds.
- `start_info_lines`: default slot data → the five lines exactly; professions goal / starting level → extra lines; `level_zone` 1433 → "Zone for your starting level: Redridge Mountains"; `level_zone` 0 or missing → no such line.
- Lua specs: `Level.onLevelUp` with `goalKind="professions"` does not call `goalForPlayer`; `Professions.goalDone` true only when all goal ids are checked or pending; `Link.link` warns only above `startingLevel` / starting skill; `completedSeedQuests` counts only seed quests the fake reports completed; (amendment) `/wfap start` lines include `START_LEVEL_ZONE` only when `levelZone > 0`.
- Amendment tests in `tests/test_existing_character.py`, class `TestLevelZone` (use `test_goal_level.GoalWorldBase.generate`):
  - **Coder's failing cases generate**: for `faction` in (alliance, horde) × `starting_level` in (20, 50) × `discovery_checks` in (true, false), seeds `range(1, 41)` generate without FillError (this sweep is the regression test; if the whole suite then exceeds the CI time noticeably, reduce to `range(1, 21)` for the `discovery_checks` true cases only and say so in the report).
  - `starting_level=20`, alliance → `world.level_zone.ui_map_id in {1433, 1442}`; horde → `in {1413, 1442}`; `starting_level=50` → `in {1447, 1419}`. The zone's item is in `multiworld.precollected_items[player]`, not in the item pool; slot data `level_zone` equals its id; `can_reach_level(state with only precollected items, 21)` true.
  - Zones whose `max_level == starting_level` are never picked (Westfall 1436 / Silverpine 1421 never at `starting_level=20` across the seed sweep).
  - Early zone ≠ level zone in every triggered seed of the sweep.
  - **No draw when not triggered**: on a generated world with `starting_level=9` (and one with explicit `start_zone=zephras_isle`, `starting_level=11`), patch `world.random.choice` with `unittest.mock.patch.object(..., side_effect=AssertionError)` and call `world._pick_level_zone()` → returns `None`, `choice` not called; slot data `level_zone == 0`.
  - Explicit start zone: `start_zone=elwynn_forest`, `starting_level=10` → level zone in {1436, 1439, 1432}; `start_zone=zephras_isle`, `starting_level=10` → `None`.
  - **No candidate**: on a generated world with `starting_level=20`, set `world.allowed_zones` to only its start zones and call `world._pick_level_zone()` → `OptionError` whose message contains `"level 21"`.
  - Default digest: `test_goal_level.py` digest test unchanged and passing (no edit to `DEFAULT_SEED_DIGEST`).

## Decisions for the programmer
Resolved 2026-11-29: the programmer accepted every recommendation below.
- **D1 Goal kinds.** (a) `goal` Choice level / professions / level_and_professions, `goal_level` still caps content in every kind; (b) a toggle "profession goal" that replaces the level goal (no "both"); (c) "either wins" (first of level or professions). Recommendation: (a).
- **D2 Which professions must reach the goal skill.** (a) every selected primary profession (solo: 2, team: up to 2 per member, all: all primaries); (b) every selected profession incl. Cooking/First Aid/Fishing; (c) a new OptionSet `goal_professions` (empty = all primaries). Recommendation: (a) — secondaries would make every "all" seed a 12-profession grind; (c) is a later add-on.
- **D3 Goal skill above what the seed allows** (tiers cut by `goal_level`/`content_release`). (a) OptionError (like a start zone above the goal level today); (b) clamp to the top allowed skill with a warning. Recommendation: (a).
- **D4 Quests an existing character already completed** (they can never be turned in again, so items there would be stuck). (a) generation leaves out quests with `effective_level < starting_level`, and linking reports how many seed quests the character already completed (`C_QuestLog.IsQuestFlaggedCompleted`, in 12.1.5 source, unconfirmed in Forever); (b) keep all quests, only the link report; (c) at link, record already-completed seed quests as checks (counts pre-link progress, breaks the 001/004 rule). Recommendation: (a). Note: (a) also removes lower-level quests the alt never did; the honor-system alternative is (b).
- **D5 Where the profession goal is decided.** (a) the client, from the server's checked locations (`goal_locations`), so team slots across several accounts work; the addon only shows a notice; (b) the addon, per account SavedVariables (a multi-account team could never complete it). Recommendation: (a).
- **D6 Starting skills format.** (a) `OptionCounter` per profession key; (b) one `starting_skill` Range for all selected professions. Recommendation: (a).
- **D7 Tiers the character already has.** (a) precollect the Progressive items up to the tier containing the starting skill (fewer items in the pool); (b) leave them in the pool (the player must not use a tier it already trained until the item arrives — awkward honor rule). Recommendation: (a).
- **D8 Data format.** Additive slot-data/inbox keys, schema stays 1, older seeds keep working (keys optional). Confirm this public data-format change is fine.
- **D9 Level-fitting zone** (amendment 2026-11-29). Decided by the programmer: option 1, unlock one faction zone covering the next level when `starting_level` is above the start zone's range. The new `level_zone` slot-data / `levelZone` inbox key falls under D8 (additive, optional). Refinements in the amendment are recommendations within that choice (bracket filter, start zones excluded, early zone kept); none changes the design.

## Risks / follow-ups
- Follow-up (review, minor): `_starting_skills` warns "ignored, not a selected profession" also for a value of 0; skip the warning when the skill is 0.
- Note (review): `LINK_QUESTS_DONE` also fires on default seeds (starting level 1); the text says the checks stay open, which matches D4 (a).
- Plans 017–022 are written in parallel and also touch `options.py`, `__init__.py`, `select_locations`, slot data and `inbox.py`: expect merge conflicts; the second plan to land rebases. Plan 017 should leave out recipes with `learned_at <= starting_skills[line]` once this lands (noted in 017).
- `starting_level` makes level brackets below it free in logic; a player who links a character that is actually lower still has to level through locked zones (honor system; the link warning only covers "higher").
- An old addon with a new professions-goal seed would print "Goal reached!" at the goal level; the client ignores that flag for profession goals (D5), so only the message is wrong. Ship addon and apworld together. An old addon ignores `levelZone` (only the `/wfap start` line is missing; the zone still shows unlocked via the received item).
- Level zone: `zones.csv` level ranges are provisional (plan 001 D2); if they change or a release adds gaps, `_pick_level_zone` can hit its OptionError for some starting levels — the sweep test catches that for 20 and 50 only. Starting levels between 10 and 12 with a 1–10 start zone also trigger, which is intended (the start zone stops at 10).
- The level zone's discovery checks become sphere 0 and its unlock leaves the pool (one more filler); intended.
