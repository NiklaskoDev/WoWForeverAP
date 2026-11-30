"""starting_level and starting_skills (plan 016): a partly levelled character joins a seed."""
import unittest
from unittest import mock

import test_goal_level as goal_tests
from BaseClasses import CollectionState
from Fill import distribute_items_restrictive
from Options import OptionError
from worlds.wow_forever import locations, options, rules
from worlds.wow_forever.data_loader import load_game_data
from worlds.wow_forever.locations import LocationKind

ALCHEMY, MINING = 171, 186
ALCHEMY_ITEM = "Progressive Alchemy"


def level_names(names: set[str]) -> set[int]:
    return {int(name.rsplit(" ", 1)[1]) for name in names if name.startswith("Reach Level")}


def bare_state(world_test: goal_tests.GoalWorldBase) -> CollectionState:
    """A state with the precollected items but without the level zone, to test the logic on its own."""
    state = CollectionState(world_test.multiworld)
    state.remove(world_test.world.create_item(world_test.world.level_zone.item_name))
    return state


class TestOptions(unittest.TestCase):
    def test_starting_level_is_a_slider_below_the_level_cap_that_defaults_to_one(self):
        self.assertTrue(issubclass(options.StartingLevel, options.Range))
        self.assertEqual((options.StartingLevel.range_start, options.StartingLevel.range_end,
                          options.StartingLevel.default), (1, 59, 1))
        self.assertEqual(options.StartingLevel.display_name, "Starting Level")

    def test_starting_skills_is_a_counter_over_the_profession_keys(self):
        self.assertTrue(issubclass(options.StartingSkills, options.OptionCounter))
        self.assertEqual((options.StartingSkills.min, options.StartingSkills.max), (0, 300))
        self.assertEqual(options.StartingSkills.valid_keys, frozenset(p.key for p in load_game_data().professions))
        self.assertEqual(options.StartingSkills.default, {})
        self.assertEqual(options.StartingSkills.display_name, "Starting Skills")


class TestMilestoneLevels(unittest.TestCase):
    def test_levels_up_to_the_starting_level_are_dropped(self):
        self.assertEqual(locations.milestone_levels(1, 25, 20), [21, 22, 23, 24, 25])
        self.assertEqual(locations.milestone_levels(10, 51, 20), [21, 31, 41, 51])

    def test_the_starting_level_itself_is_no_check(self):
        self.assertNotIn(21, locations.milestone_levels(10, 51, 21))
        self.assertEqual(locations.milestone_levels(10, 51, 21), [31, 41, 51])

    def test_a_starting_level_of_one_changes_nothing(self):
        self.assertEqual(locations.milestone_levels(5, 30, 1), locations.milestone_levels(5, 30))


class TestSelectionForAnExistingCharacter(unittest.TestCase):
    data = load_game_data()
    zones = frozenset(zone.ui_map_id for zone in data.zones)

    def select(self, **kwargs):
        return locations.select_locations(1, "alliance", self.zones, frozenset({ALCHEMY, MINING}), 1, 25, self.data,
                                          None, None, 100, **kwargs)

    def test_quests_below_the_starting_level_are_left_out_and_the_rest_stay(self):
        everything = {s.quest_id for s in self.select() if s.kind is LocationKind.QUEST}
        kept = {s.quest_id for s in self.select(starting_level=20) if s.kind is LocationKind.QUEST}
        self.assertTrue(kept)
        self.assertLess(len(kept), len(everything))
        self.assertTrue(all(self.data.quests_by_id[q].effective_level >= 20 for q in kept))
        self.assertEqual(kept, {q for q in everything if self.data.quests_by_id[q].effective_level >= 20})

    def test_skills_up_to_the_starting_skill_are_left_out_per_profession(self):
        specs = self.select(starting_skills={ALCHEMY: 150})
        skills = {line: [s.skill for s in specs if s.kind is LocationKind.PROFESSION_SKILL and s.skill_line_id == line]
                  for line in (ALCHEMY, MINING)}
        self.assertEqual(skills[ALCHEMY], [175, 200, 225, 250, 275, 300])
        self.assertEqual(skills[MINING], list(range(25, 301, 25)))

    def test_a_starting_skill_between_two_steps_keeps_the_next_step(self):
        specs = self.select(starting_skills={ALCHEMY: 160})
        self.assertEqual([s.skill for s in specs if s.skill_line_id == ALCHEMY][:2], [175, 200])

    def test_a_starting_skill_on_a_step_leaves_that_step_out(self):
        specs = self.select(starting_skills={ALCHEMY: 25})
        self.assertEqual([s.skill for s in specs if s.skill_line_id == ALCHEMY][0], 50)


class TestStartingLevel(goal_tests.GoalWorldBase):
    options = {"faction": "alliance", "start_zone": "elwynn_forest", "starting_level": 20, "quest_weight": 100}

    def state_with_zones(self, bracket_starts: list[int]) -> CollectionState:
        state = bare_state(self)
        for bracket in bracket_starts:
            state.collect(self.world.create_item(self.world.data.zones_by_id[self.world.bracket_zone_ids[bracket][0]]
                                                 .item_name))
        return state

    def test_no_level_check_at_or_below_the_starting_level(self):
        levels = level_names(self.location_names())
        self.assertEqual(levels, set(range(21, 61)))
        self.assertNotIn("Reach Level 20", self.location_names())

    def test_no_quest_below_the_starting_level_is_in_the_seed(self):
        quests = [spec for spec in self.world.location_specs if spec.kind is LocationKind.QUEST]
        self.assertTrue(quests)
        self.assertTrue(all(self.world.data.quests_by_id[s.quest_id].effective_level >= 20 for s in quests))

    def test_the_starting_level_counts_as_reached_without_any_zone(self):
        empty = bare_state(self)
        for level in (1, 10, 20):
            self.assertTrue(rules.can_reach_level(empty, self.world, level), level)
        self.assertFalse(rules.can_reach_level(empty, self.world, 21))

    def test_the_level_zone_opens_the_next_level_from_the_start(self):
        self.assertTrue(rules.can_reach_level(CollectionState(self.multiworld), self.world, 21))

    def test_the_next_level_needs_only_the_bracket_the_character_is_in(self):
        self.assertTrue(rules.can_reach_level(self.state_with_zones([16]), self.world, 21))
        self.assertFalse(rules.can_reach_level(self.state_with_zones([16]), self.world, 22))
        self.assertTrue(rules.can_reach_level(self.state_with_zones([16, 21]), self.world, 26))
        only_21 = bare_state(self)  # a zone of bracket 21 that does not also cover bracket 16
        zone = next(self.world.data.zones_by_id[zone_id] for zone_id in self.world.bracket_zone_ids[21]
                    if self.world.data.zones_by_id[zone_id].min_level > 16)
        only_21.collect(self.world.create_item(zone.item_name))
        self.assertFalse(rules.can_reach_level(only_21, self.world, 26))

    def test_the_goal_needs_the_brackets_above_the_starting_level_only(self):
        brackets = [bracket for bracket in sorted(self.world.bracket_zone_ids) if bracket >= 16]
        goal = self.multiworld.get_location("Goal", self.player)
        self.assertTrue(goal.access_rule(self.state_with_zones(brackets)))
        self.assertFalse(goal.access_rule(self.state_with_zones(brackets[:-1])))
        self.assertFalse(goal.access_rule(bare_state(self)))

    def test_slot_data_carries_the_starting_level(self):
        self.assertEqual(self.world.fill_slot_data()["starting_level"], 20)


class TestStartingLevelBrackets(goal_tests.GoalWorldBase):
    def first_open(self, starting_level: int) -> int:
        return rules.first_open_bracket(starting_level)

    def test_the_bracket_a_character_is_in(self):
        self.assertEqual([self.first_open(level) for level in (1, 5, 6, 10, 11, 20, 21, 59)],
                         [1, 1, 6, 6, 11, 16, 21, 56])

    def test_a_character_at_the_top_of_a_bracket_still_needs_that_bracket_for_the_next_level(self):
        self.generate(start_zone="elwynn_forest", starting_level=10)  # Elwynn covers 1-10, bracket 6 is open
        empty = bare_state(self)
        self.assertTrue(rules.can_reach_level(empty, self.world, 10))
        self.assertTrue(rules.can_reach_level(empty, self.world, 11))
        self.assertFalse(rules.can_reach_level(empty, self.world, 12))
        self.generate(start_zone="elwynn_forest", starting_level=11)  # bracket 11 is not covered by Elwynn
        empty = bare_state(self)
        self.assertTrue(rules.can_reach_level(empty, self.world, 11))
        self.assertFalse(rules.can_reach_level(empty, self.world, 12))

    def test_the_default_logic_is_unchanged(self):
        self.generate(start_zone="elwynn_forest")
        empty = CollectionState(self.multiworld)
        self.assertEqual(self.world.starting_level, 1)
        self.assertTrue(rules.can_reach_level(empty, self.world, 11))
        self.assertFalse(rules.can_reach_level(empty, self.world, 12))

    def test_the_early_zone_covers_the_level_after_the_starting_level(self):
        for starting_level in (1, 30, 45):
            with self.subTest(starting_level=starting_level):
                self.generate(starting_level=starting_level)
                (early_name,) = self.multiworld.early_items[self.player]
                early = next(zone for zone in self.world.data.zones if zone.item_name == early_name)
                self.assertLessEqual(early.min_level, max(11, starting_level + 1))
                self.assertGreaterEqual(early.max_level, max(11, starting_level + 1))


class TestStartingLevelErrors(goal_tests.GoalWorldBase):
    def test_a_starting_level_at_the_goal_level_is_an_option_error(self):
        with self.assertRaises(OptionError) as error:
            self.generate(starting_level=30, goal_level=30)
        self.assertIn("starting_level 30", str(error.exception))
        self.assertIn("goal_level 30", str(error.exception))

    def test_a_starting_level_above_the_goal_level_is_an_option_error(self):
        with self.assertRaises(OptionError):
            self.generate(starting_level=40, goal_level=30)

    def test_a_starting_level_just_below_the_goal_level_generates_with_one_level_check(self):
        self.generate(starting_level=29, goal_level=30)
        self.assertEqual(level_names(self.location_names()), {30})
        self.assertTrue(self.multiworld.can_beat_game(self.multiworld.get_all_state()))


class TestStartingSkills(goal_tests.GoalWorldBase):
    options = {"faction": "alliance", "professions": ["alchemy", "mining"], "starting_skills": {"alchemy": 150}}

    def precollected(self, name: str) -> int:
        return sum(1 for item in self.multiworld.precollected_items[self.player] if item.name == name)

    def test_no_check_up_to_the_starting_skill(self):
        names = self.location_names()
        self.assertFalse({f"Alchemy {skill}" for skill in range(1, 151)} & names)
        self.assertIn("Alchemy 175", names)
        self.assertIn("Mining 25", names)

    def test_the_tiers_it_needs_are_precollected_and_missing_from_the_pool(self):
        self.assertEqual(self.precollected(ALCHEMY_ITEM), 2)
        self.assertEqual(self.pool_names().count(ALCHEMY_ITEM), 2)
        self.assertEqual(self.precollected("Progressive Mining"), 0)
        self.assertEqual(self.pool_names().count("Progressive Mining"), 4)
        self.assertEqual(self.world.precollected_tiers, {ALCHEMY: 2})

    def test_the_pool_still_matches_the_locations(self):
        self.assertEqual(len(self.pool_names()), len(self.location_names()))

    def test_slot_data_carries_the_skills_by_skill_line(self):
        self.assertEqual(self.world.fill_slot_data()["starting_skills"], {ALCHEMY: 150})

    def test_a_skill_one_above_a_tier_cap_gives_the_next_tier(self):
        self.generate(professions=["alchemy"], starting_skills={"alchemy": 160})
        self.assertEqual(self.precollected(ALCHEMY_ITEM), 3)
        self.assertEqual(self.pool_names().count(ALCHEMY_ITEM), 1)
        self.assertNotIn("Alchemy 150", self.location_names())
        self.assertIn("Alchemy 175", self.location_names())

    def test_a_skill_of_one_gives_the_first_tier_and_zero_gives_nothing(self):
        self.generate(professions=["alchemy"], starting_skills={"alchemy": 1})
        self.assertEqual(self.precollected(ALCHEMY_ITEM), 1)
        self.generate(professions=["alchemy"], starting_skills={"alchemy": 0})
        self.assertEqual(self.precollected(ALCHEMY_ITEM), 0)
        self.assertEqual(self.world.starting_skills, {})

    def test_the_logic_treats_the_precollected_tier_as_owned(self):
        state = CollectionState(self.multiworld)  # starts with the precollected items
        self.assertEqual(state.count(ALCHEMY_ITEM, self.player), 2)
        # tier 3 (skills 151-225) is the next one: Alchemy 175 is not reachable with the start items only
        self.assertFalse(self.multiworld.get_location("Alchemy 175", self.player).access_rule(state))

    def test_a_starting_skill_above_the_top_allowed_tier_is_an_option_error(self):
        with self.assertRaises(OptionError) as error:
            self.generate(professions=["alchemy"], goal_level=20, starting_skills={"alchemy": 200})
        self.assertIn("starting_skills alchemy 200 is above 150", str(error.exception))

    def test_a_key_for_a_profession_outside_the_seed_is_ignored_with_a_warning(self):
        with self.assertLogs("worlds.wow_forever", level="WARNING") as logs:
            self.generate(professions=["alchemy"], starting_skills={"mining": 100, "alchemy": 50})
        self.assertTrue(any("starting_skills mining ignored, not a selected profession" in line
                            for line in logs.output))
        self.assertEqual(self.world.starting_skills, {ALCHEMY: 50})
        self.assertEqual(self.precollected("Progressive Mining"), 0)

    def test_profession_modes_drop_the_skills_of_primaries_the_seed_did_not_pick(self):
        self.generate(profession_mode="solo", starting_skills={"alchemy": 50, "blacksmithing": 50, "mining": 50,
                                                               "tailoring": 50})
        self.assertEqual(set(self.world.starting_skills), {p.skill_line_id for p in self.world.selected_professions}
                         & {ALCHEMY, 164, MINING, 197})


REDRIDGE, STONETALON, BARRENS, AZSHARA, BLASTED_LANDS, TANARIS = 1433, 1442, 1413, 1447, 1419, 1446
WESTFALL, DARKSHORE, LOCH_MODAN, SILVERPINE = 1436, 1439, 1432, 1421
LEVEL_ZONES = {  # (faction, starting level) -> the zones that cover the next level and the logic's first bracket
    ("alliance", 20): {REDRIDGE, STONETALON}, ("horde", 20): {BARRENS, STONETALON},
    ("alliance", 50): {AZSHARA, BLASTED_LANDS, TANARIS}, ("horde", 50): {AZSHARA, BLASTED_LANDS, TANARIS},
}


class TestLevelZone(goal_tests.GoalWorldBase):
    def early_zone_id(self) -> int | None:
        early = self.multiworld.early_items[self.player]
        return next((zone.ui_map_id for zone in self.world.data.zones if zone.item_name in early), None)

    def test_a_level_20_and_a_level_50_character_always_generate_and_fill_for_every_seed(self):
        for faction in ("alliance", "horde"):
            for starting_level in (20, 50):
                for discovery in (True, False):
                    for seed in range(1, 41):
                        with self.subTest(faction=faction, starting_level=starting_level, discovery=discovery,
                                          seed=seed):
                            self.generate(seed=seed, faction=faction, starting_level=starting_level,
                                          discovery_checks=discovery)
                            distribute_items_restrictive(self.multiworld)
                            zone = self.world.level_zone
                            self.assertIn(zone.ui_map_id, LEVEL_ZONES[(faction, starting_level)])
                            self.assertNotEqual(zone.max_level, starting_level)
                            self.assertNotEqual(self.early_zone_id(), zone.ui_map_id)

    def test_the_level_zone_is_unlocked_at_the_start_and_not_in_the_pool(self):
        self.generate(seed=3, starting_level=20)
        zone = self.world.level_zone
        precollected = [item.name for item in self.multiworld.precollected_items[self.player]]
        self.assertIn(zone.item_name, precollected)
        self.assertNotIn(zone.item_name, self.pool_names())
        self.assertIn(self.world.start_zone.item_name, precollected)
        self.assertEqual(self.world.fill_slot_data()["level_zone"], zone.ui_map_id)
        self.assertEqual(len(self.pool_names()), len(self.location_names()))

    def test_the_next_level_is_open_from_the_start_with_the_precollected_items(self):
        self.generate(seed=3, starting_level=20)
        self.assertTrue(rules.can_reach_level(CollectionState(self.multiworld), self.world, 21))

    def test_a_zone_that_ends_at_the_starting_level_is_never_picked(self):
        for faction, banned in (("alliance", WESTFALL), ("horde", SILVERPINE)):
            for seed in range(1, 41):
                with self.subTest(faction=faction, seed=seed):
                    self.generate(seed=seed, faction=faction, starting_level=20)
                    self.assertNotEqual(self.world.level_zone.ui_map_id, banned)

    def test_the_level_zone_is_never_a_start_zone(self):
        for seed in range(1, 21):
            self.generate(seed=seed, starting_level=12, start_zone="zephras_isle")
            self.assertFalse(self.world.level_zone.is_start)

    def test_an_explicit_start_zone_the_character_has_outgrown_gets_a_level_zone_too(self):
        for seed in range(1, 21):
            with self.subTest(seed=seed):
                self.generate(seed=seed, start_zone="elwynn_forest", starting_level=10)
                self.assertEqual(self.world.start_zone.ui_map_id, 1429)
                self.assertIn(self.world.level_zone.ui_map_id, {WESTFALL, DARKSHORE, LOCH_MODAN})

    def test_a_start_zone_that_reaches_the_next_level_gets_no_level_zone(self):
        self.generate(start_zone="zephras_isle", starting_level=10)  # Zephra's Isle covers 1-12
        self.assertIsNone(self.world.level_zone)
        self.assertEqual(self.world.fill_slot_data()["level_zone"], 0)

    def test_no_draw_when_the_start_zone_covers_the_next_level(self):
        for world_options in ({"starting_level": 9, "start_zone": "elwynn_forest"},
                              {"starting_level": 11, "start_zone": "zephras_isle"}, {}):
            with self.subTest(**world_options):
                self.generate(**world_options)
                with mock.patch.object(self.world.random, "choice", side_effect=AssertionError("drew")):
                    self.assertIsNone(self.world._pick_level_zone())
                self.assertEqual(self.world.fill_slot_data()["level_zone"], 0)
                self.assertNotIn("Zone: None", self.pool_names())

    def test_the_default_seed_precollects_only_the_start_zone(self):
        self.generate(seed=goal_tests.DEFAULT_SEED)
        self.assertIsNone(self.world.level_zone)
        self.assertEqual([item.name for item in self.multiworld.precollected_items[self.player]],
                         [self.world.start_zone.item_name])

    def test_no_zone_for_the_next_level_is_an_option_error_naming_the_level(self):
        self.generate(starting_level=20)
        self.world.allowed_zones = tuple(zone for zone in self.world.allowed_zones if zone.is_start)
        with self.assertRaises(OptionError) as error:
            self.world._pick_level_zone()
        self.assertIn("level 21", str(error.exception))
        self.assertIn("starting_level 20", str(error.exception))

    def test_a_zone_that_misses_the_logic_bracket_is_not_a_candidate(self):
        # Duskwood (18-30) covers level 21 but not bracket 16 of a level-20 character: it would open nothing.
        for seed in range(1, 41):
            self.generate(seed=seed, starting_level=20)
            self.assertNotEqual(self.world.level_zone.ui_map_id, 1431)

    def test_every_starting_level_from_10_to_59_has_a_level_zone_for_both_factions(self):
        for faction in ("alliance", "horde"):
            for starting_level in range(10, 60):
                with self.subTest(faction=faction, starting_level=starting_level):
                    self.generate(faction=faction, starting_level=starting_level)
                    zone = self.world.level_zone
                    if zone is None:  # only a start zone that still covers the next level needs none
                        self.assertGreater(self.world.start_zone.max_level, starting_level)
                        continue
                    self.assertLessEqual(zone.min_level, starting_level + 1)
                    self.assertGreaterEqual(zone.max_level, starting_level + 1)

    def test_the_early_zone_still_covers_the_next_level_and_differs_from_the_level_zone(self):
        for starting_level in (20, 30, 45):
            with self.subTest(starting_level=starting_level):
                self.generate(starting_level=starting_level)
                early = self.world.data.zones_by_id[self.early_zone_id()]
                self.assertNotEqual(early.ui_map_id, self.world.level_zone.ui_map_id)
                self.assertLessEqual(early.min_level, starting_level + 1)
                self.assertGreaterEqual(early.max_level, starting_level + 1)
