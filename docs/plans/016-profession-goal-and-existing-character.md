# 016 — Profession goal and starting from an existing character

Status: approved
Type: feature
Version impact: minor — new options, additive slot-data and inbox keys, backward compatible; defaults keep today's seeds identical (default-seed digest test unchanged). Next release would be 0.4.0. No version bump or release without the programmer's word.

## Goal
1. **Profession goal.** A `goal` option chooses what wins: reaching `goal_level` (today, default), getting the goal professions to `goal_profession_skill`, or both. This makes a profession-levelling run possible.
2. **Start from an existing character.** A partly levelled alt joins a seed sensibly: `starting_level` and `starting_skills` tell the generator what the character already has, so the seed contains no checks the character can never fire (level and skill milestones at or below its start, see D4 for quests) and the logic treats levels and profession tiers it already has as reached. Progress made before linking still never counts (link baselines of plans 001/004 stay as they are).

Completes scout idea #8 (the level cap shipped in plan 008).
Out of scope: recipe checks (plan 017); a per-character start in team slots (one value per slot); choosing a start zone that fits a higher starting level (start zone rules stay as in 001/008); counting pre-link progress (only if the programmer picks D4 (c)).

## Reuse
- `options.py` patterns: `GoalLevel(Range)`, `Professions(OptionSet)`; Archipelago `Choice`, `Range`, `OptionCounter` (exists in the pinned AP 0.6.8, `Options.py` line 950, with `min`/`max`).
- `locations.select_locations` / `milestone_levels` (goal level is always a check — the goal skill gets the same treatment), `profession_location_name` (names "Alchemy 300" already exist for skills 1..300 in the static table, so no id/name change).
- `rules.has_profession_tier`, `rules.has_material_access`, `rules.tier_for`, `rules.can_reach_level` — the goal rule is built from them.
- `items.build_pool` + `multiworld.push_precollected` (already used for the start zone) for tiers the character already has.
- Addon: `Link.link` baselines (`linkedLevel`, `skillAtLink`) and `LINK_LEVEL_WARNING`; `Detect/Level.lua` goal call; `Tracker.goalForPlayer`.
- Client: `wow_client.goal_to_send` and `inbox._OPTION_KEYS`.
- No new module: every change extends an existing function. One new helper module would add nothing.

## Code layout
- `apworld/wow_forever/options.py` — new `Goal(Choice)`, `GoalProfessionSkill(Range)`, `StartingLevel(Range)`, `StartingSkills(OptionCounter)`; fields in `WoWForeverOptions` right after `goal_level` in that order: `goal`, `goal_profession_skill`, `starting_level`, `starting_skills`.
- `apworld/wow_forever/__init__.py` — new world attributes and validation in `generate_early`; precollected tiers in `create_items`; early-zone level; slot data keys.
- `apworld/wow_forever/locations.py` — `milestone_levels` gets `starting_level`; `select_locations` gets keyword args `starting_level`, `starting_skills`, `goal_skill_line_ids`, `goal_skill`.
- `apworld/wow_forever/rules.py` — `can_reach_level` honours `world.starting_level`; new `can_reach_goal`; `set_rules` uses it.
- `apworld/wow_forever/items.py` — `build_pool` leaves precollected tiers out.
- `apworld/wow_forever/start_info.py` — one extra line when the goal is not the level.
- `apworld/wow_forever/client/inbox.py` — optional option keys.
- `apworld/wow_forever/client/wow_client.py` — goal decision for profession goals (D5).
- `addon/WoWForeverAP/Detect/Level.lua` — level goal only when the goal kind includes the level.
- `addon/WoWForeverAP/Core/Tracker.lua` — `goalForPlayer` message per goal kind.
- `addon/WoWForeverAP/Detect/Professions.lua` — "profession goal done" notice.
- `addon/WoWForeverAP/Core/Link.lua` — warnings compare with the slot's starting values; completed-quest count (D4).
- `addon/WoWForeverAP/Commands.lua` — `/wfap start` shows the goal kind and skill.
- `addon/WoWForeverAP/Locales/enUS.lua`, `deDE.lua` — new strings.
- `apworld/wow_forever/docs/en_World of Warcraft Forever.md` — goal and existing-character sections, option list.
- `README.md` — "Unconfirmed": `C_QuestLog.IsQuestFlaggedCompleted` (only with D4 (a)/(b)).
- `CHANGELOG.md` — `[Unreleased]` → Added.
- Tests: `tests/test_goal_level.py` (digest untouched), new `tests/test_profession_goal.py`, new `tests/test_existing_character.py`, `tests/test_inbox.py`, `tests/test_client_sync.py`, `tests/test_start_info*.py` (where start info is tested), `addon/spec/link_spec.lua`, `addon/spec/detect_spec.lua`, `addon/spec/main_spec.lua` as needed.

## Data
No CSV change, no id change, no new location or item category.
Slot data (schema stays 1) gets additive keys, always written:
- `goal`: `"level"` | `"professions"` | `"level_and_professions"`
- `goal_skill`: int (the goal profession skill; written even for `"level"`)
- `goal_locations`: list[int] — location ids of the "<Profession> <goal_skill>" checks that must all be checked; `[]` for `"level"`
- `starting_level`: int
- `starting_skills`: dict[int, int] — skillLineID → starting skill, only selected professions with a value > 0
Inbox `options` gets the same as `goalKind`, `goalSkill`, `goalLocations`, `startingLevel`, `startingSkills`, copied only when present in the slot data (older seeds lack them; the addon falls back to "level" / 1 / {}).

## Interfaces
Options (docstrings are the player-facing text; keep them short):
- `Goal(Choice)`: display "Goal"; `option_level = 0` (default), `option_professions = 1`, `option_level_and_professions = 2`. Doc: "What wins the game. level: reach Goal Level. professions: get every goal profession (see D2) to Goal Profession Skill. level_and_professions: both."
- `GoalProfessionSkill(Range)`: display "Goal Profession Skill"; `range_start = 75`, `range_end = max_tier_skill(_DATA)` (300; import from `locations` is not possible in options.py because of import order — compute `max(t.max_skill for t in _DATA.profession_tiers)` there), `default = range_end`. Ignored when `goal` is `level`.
- `StartingLevel(Range)`: display "Starting Level"; `range_start = 1`, `range_end = MAX_GOAL_LEVEL - 1`, `default = 1`. Doc: "Level of the character(s) you link. Level checks up to it are left out and the logic counts it as reached. Progress made before linking never counts."
- `StartingSkills(OptionCounter)`: display "Starting Skills"; `valid_keys` = profession keys; `min = 0`, `max = range_end` of GoalProfessionSkill; `default = {}`. Doc: "Profession skill your character already has, e.g. {alchemy: 150}. Skill checks up to it are left out and the profession tiers it needs are given at the start."

World (`__init__.py`), in `generate_early`, after `self._check_self_found_materials()` and before `bracket_zone_ids` (no new `self.random` call anywhere, so default seeds stay identical):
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
- `select_locations(..., starting_level=self.starting_level, starting_skills=self.starting_skills, goal_skill_line_ids=self.goal_skill_line_ids, goal_skill=self.goal_skill)`.
- `self.goal_location_ids: tuple[int, ...]` — sorted ids of the goal-skill locations (empty for `level`).
- `self.precollected_tiers: dict[int, int]` — skillLineID → `rules.tier_for(self, skill).tier` for every starting skill (the tier containing the skill is already trained). Set after `allowed_tiers`.
- `create_items`: after `push_precollected(start zone)`, for each `(line, count)` push `count` × `professions_by_id[line].item_name`.
- `_pick_early_zone`: level `max(EARLY_ZONE_LEVEL, self.starting_level + 1)` instead of `EARLY_ZONE_LEVEL` (default 1 → 11, unchanged).
- `fill_slot_data`: the five keys from "Data".

`locations.py`:
- `milestone_levels(step, goal_level, starting_level=1)`: as today, then drop levels `<= starting_level`. The goal level stays (validation guarantees it is above).
- `select_locations(..., *, goal_level=MAX_GOAL_LEVEL, starting_level=1, starting_skills=None, goal_skill_line_ids=frozenset(), goal_skill=0)`:
  - quests per D4 (recommended (a): additionally `quest.effective_level >= starting_level`; with 1 nothing changes);
  - levels: `milestone_levels(level_step, goal_level, starting_level)`;
  - profession skills: `skills = set(range(profession_step, top_skill + 1, profession_step))`; add `goal_skill` when the line is in `goal_skill_line_ids`; drop skills `<= starting_skills.get(line, 0)`; append in ascending order (keeps today's order when nothing is added or dropped).
  - extra categories unchanged.

`rules.py`:
- `can_reach_level(state, world, level)`: `if level <= world.starting_level: return True`; loop brackets `range(_first_open_bracket(world.starting_level), level, LEVEL_BRACKET_SIZE)` where `_first_open_bracket(s) = 1 + ((s - 1) // LEVEL_BRACKET_SIZE) * LEVEL_BRACKET_SIZE` (1 for s = 1, so default logic is identical).
- `can_reach_goal(state, world) -> bool`: level part `can_reach_level(state, world, world.goal_level)` when `goal_kind` is `level` or `level_and_professions`; profession part `all(has_profession_tier(state, world, line, world.goal_skill) and has_material_access(state, world, line, world.goal_skill) for line in world.goal_skill_line_ids)` when it includes professions.
- `set_rules`: Goal location rule `lambda state: can_reach_goal(state, world)`.
- `has_profession_tier` needs no change: precollected tier items are in `state`.

`items.build_pool`: profession items `tier_count - world.precollected_tiers.get(profession.skill_line_id, 0)` per profession.

`start_info.start_info_lines`: unchanged five lines; when `slot_data.get("goal")` is `professions` or `level_and_professions`, append `"Goal: professions at skill {goal_skill}"` / `"Goal: level {goal_level} and professions at skill {goal_skill}"`; when `starting_level > 1`, append `"Starting level: {n}"`. Missing keys add nothing.

Client:
- `inbox._OPTIONAL_OPTION_KEYS = {"goal": "goalKind", "goal_skill": "goalSkill", "goal_locations": "goalLocations", "starting_level": "startingLevel", "starting_skills": "startingSkills"}`; `build` copies those present. `_OPTION_KEYS` and the missing-key error stay as they are.
- `wow_client.goal_reached(slot_data: Mapping, addon_goal: bool, checked: Iterable[int]) -> bool` (pure): kind = `slot_data.get("goal", "level")`; level part = `addon_goal` if kind in (`level`, `level_and_professions`) else True; profession part = `set(slot_data.get("goal_locations", ())) <= set(checked)`; return both. `sync_from_savedvars` calls `goal_to_send(goal_reached(self.slot_data, self.saved_state.goal_reached(slot_key), self.checked_locations), self.finished_game)`. Use whatever attribute already holds the slot data in the client (search `slot_data` in `wow_client.py`).

Addon:
- `Level.goalCountsLevel(slot)`: `options.goalKind` nil or `"level"` or `"level_and_professions"`. `Level.onLevelUp` calls `goalForPlayer` only then.
- `Tracker.goalForPlayer`: message `GOAL_REACHED` when kind is level (or nil); `GOAL_LEVEL_PART_DONE` for `level_and_professions` (still sets `slot.goal`, the client combines).
- `Professions.goalDone(slot, pending)` (pure): true when kind includes professions and every id of `options.goalLocations` is in the inbox `checked` set or in `pending` (outbox). `Professions.scan` says `GOAL_PROFESSIONS_DONE` once per slot (remember in `ns.db.slots[slotKey].profGoalNotified = true`) — a notice only; the client decides the goal.
- `Link.link`: replace `if level > 1` with `if level > (options.startingLevel or 1)`; add `{ "LINK_SKILL_WARNING", professionName, rank, start }` for every slot profession whose `skills[line]` is above `(options.startingSkills or {})[line] or 0`. With D4 (a)/(b): `Link.completedSeedQuests(slot, isCompleted)` (pure, `isCompleted` = `C_QuestLog.IsQuestFlaggedCompleted` passed in) counts seed quest locations already completed; > 0 → `{ "LINK_QUESTS_DONE", count }`. Missing API → skip silently.
- `Commands.lua` start lines: `START_GOAL_PROFESSIONS` (`"Goal: professions at skill %d"`) / `START_GOAL_BOTH` per kind; `START_LEVEL` when startingLevel > 1.
- Locale strings (enUS and deDE): `GOAL_LEVEL_PART_DONE`, `GOAL_PROFESSIONS_DONE`, `LINK_SKILL_WARNING`, `LINK_QUESTS_DONE`, `START_GOAL_PROFESSIONS`, `START_GOAL_BOTH`, `START_LEVEL`; reword `LINK_LEVEL_WARNING` to "This character is level %d, above the seed's starting level %d. Progress made before linking does not count." (two args; update the call and specs).

## Security and user data
None. No secrets, no personal data; ToS boundary of plan 001 unchanged (official API only, data only via SavedVariables/inbox file).

## UI
Chat messages and `/wfap start` lines only (existing Notify and Commands); no new frame. Read `docs/ai/ui.md` before changing wording.

## Steps
1. Options (`options.py`) and their docstrings.
2. `generate_early` attributes and validation; `_pick_early_zone` level.
3. `locations.milestone_levels` / `select_locations` keyword args.
4. `rules.can_reach_level`, `can_reach_goal`, `set_rules`.
5. `items.build_pool` and precollected tiers in `create_items`.
6. Slot data keys; `start_info.py`.
7. Client: `inbox._OPTIONAL_OPTION_KEYS`, `wow_client.goal_reached`.
8. Addon: Level, Tracker, Professions, Link, Commands, locales.
9. Docs (`en_World of Warcraft Forever.md`, README Unconfirmed), CHANGELOG.
10. Tests (below); run `pytest`, `ruff check .`, `bash scripts/ci.sh`.

## Tests
- `test_goal_level.py` unchanged and passing (digest `834faeae…`, counts 591/591).
- Explicit defaults (`goal=level`, `goal_profession_skill=300`, `starting_level=1`, `starting_skills={}`) → same digest as the default seed.
- `goal=professions`, solo mode, alchemy+mining selected, `goal_profession_skill=230` → "Alchemy 230" and "Mining 230" in the seed (not a step multiple), slot data `goal_locations` holds exactly their ids; secondaries get no goal location; seed passes the generic fill/beatability tests.
- Goal rule: with only tier items for Expert, `can_reach_goal` false at goal skill 230, true after the 4th tier and the levels/materials.
- `goal=level_and_professions` → goal rule needs both (state with tiers but without level zones is false).
- `goal_profession_skill` above the allowed tiers (e.g. `goal_level=20`, skill 300) → OptionError; no primary selected with a profession goal → OptionError.
- `starting_level=20` → no "Reach Level 2..20", "Reach Level 21+" present; `can_reach_level(empty state, 20)` true, 21 needs the bracket-16 zone and brackets above; with D4 (a) no quest with `effective_level < 20`.
- `starting_level >= goal_level` → OptionError.
- `starting_skills={alchemy: 150}` → no "Alchemy 1..150" checks; 2 "Progressive Alchemy" precollected, 2 fewer in the pool; `{alchemy: 160}` → 3 precollected; above top skill → OptionError; a key for an unselected profession → ignored, warning logged.
- `goal_reached`: level kind follows addon flag; professions kind ignores addon flag and needs all goal locations checked; both needs both; missing keys (old seed) behave like level.
- `inbox.build`: optional keys copied when present, absent otherwise; old slot data without them still builds.
- `start_info_lines`: default slot data → the five lines exactly; professions goal / starting level → extra lines.
- Lua specs: `Level.onLevelUp` with `goalKind="professions"` does not call `goalForPlayer`; `Professions.goalDone` true only when all goal ids are checked or pending; `Link.link` warns only above `startingLevel` / starting skill; `completedSeedQuests` counts only seed quests the fake reports completed.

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

## Risks / follow-ups
- Plans 017–022 are written in parallel and also touch `options.py`, `__init__.py`, `select_locations`, slot data and `inbox.py`: expect merge conflicts; the second plan to land rebases. Plan 017 should leave out recipes with `learned_at <= starting_skills[line]` once this lands (noted in 017).
- `starting_level` makes level brackets below it free in logic; a player who links a character that is actually lower still has to level through locked zones (honor system; the link warning only covers "higher").
- An old addon with a new professions-goal seed would print "Goal reached!" at the goal level; the client ignores that flag for profession goals (D5), so only the message is wrong. Ship addon and apworld together.
