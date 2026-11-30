"""The goal option (plan 016): reaching goal_level, getting the goal professions to goal_profession_skill, or both."""
import io
import unittest

import test_goal_level as goal_tests
from BaseClasses import CollectionState
from Options import OptionError
from worlds.wow_forever import ids, locations, options, rules
from worlds.wow_forever.data_loader import load_game_data
from worlds.wow_forever.locations import LocationKind

ALCHEMY, MINING = 171, 186
ALCHEMY_ITEM, MINING_ITEM = "Progressive Alchemy", "Progressive Mining"
SOLO = {"profession_mode": "solo", "professions": ["alchemy", "mining", "cooking"]}


class TestOptions(unittest.TestCase):
    def test_goal_defaults_to_the_level_and_has_three_kinds(self):
        self.assertTrue(issubclass(options.Goal, options.Choice))
        self.assertEqual((options.Goal.option_level, options.Goal.option_professions,
                          options.Goal.option_level_and_professions, options.Goal.default), (0, 1, 2, 0))
        self.assertEqual(options.Goal.display_name, "Goal")

    def test_goal_profession_skill_is_a_slider_from_75_to_the_top_tier_that_defaults_to_the_top(self):
        self.assertTrue(issubclass(options.GoalProfessionSkill, options.Range))
        top = max(tier.max_skill for tier in load_game_data().profession_tiers)
        self.assertEqual((options.GoalProfessionSkill.range_start, options.GoalProfessionSkill.range_end,
                          options.GoalProfessionSkill.default), (75, top, top))
        self.assertEqual(options.GoalProfessionSkill.display_name, "Goal Profession Skill")

    def test_the_goal_options_sit_right_after_goal_level_in_that_order(self):
        names = list(options.WoWForeverOptions.__dataclass_fields__)
        start = names.index("goal_level")
        self.assertEqual(names[start:start + 5],
                         ["goal_level", "goal", "goal_profession_skill", "starting_level", "starting_skills"])

    def test_goal_kind_helpers(self):
        self.assertTrue(options.goal_includes_level(options.GOAL_LEVEL))
        self.assertTrue(options.goal_includes_level(options.GOAL_LEVEL_AND_PROFESSIONS))
        self.assertFalse(options.goal_includes_level(options.GOAL_PROFESSIONS))
        self.assertFalse(options.goal_includes_professions(options.GOAL_LEVEL))
        self.assertTrue(options.goal_includes_professions(options.GOAL_PROFESSIONS))
        self.assertTrue(options.goal_includes_professions(options.GOAL_LEVEL_AND_PROFESSIONS))


class TestDefaultsKeepTheSeed(goal_tests.GoalWorldBase):
    def test_explicit_default_goal_and_start_options_give_the_default_seed(self):
        self.generate(seed=goal_tests.DEFAULT_SEED, goal="level", goal_profession_skill=300, starting_level=1,
                      starting_skills={})
        self.assertEqual(goal_tests.seed_digest(self), (goal_tests.DEFAULT_SEED_COUNTS, goal_tests.DEFAULT_SEED_DIGEST))

    def test_the_goal_skill_alone_changes_nothing_for_a_level_goal(self):
        self.generate(seed=goal_tests.DEFAULT_SEED, goal_profession_skill=100)
        self.assertEqual(goal_tests.seed_digest(self), (goal_tests.DEFAULT_SEED_COUNTS, goal_tests.DEFAULT_SEED_DIGEST))

    def test_default_slot_data_says_level_goal(self):
        self.generate()
        slot_data = self.world.fill_slot_data()
        self.assertEqual((slot_data["goal"], slot_data["goal_skill"], slot_data["goal_locations"]), ("level", 300, []))
        self.assertEqual((slot_data["starting_level"], slot_data["starting_skills"]), (1, {}))
        self.assertEqual(slot_data["schema"], 1)


class TestProfessionGoalSeed(goal_tests.GoalWorldBase):
    # The generic fill and beatability tests of WorldTestBase run on this seed too.
    options = {"faction": "alliance", "goal": "professions", "goal_profession_skill": 230, **SOLO}

    def test_the_goal_skill_is_a_check_off_the_step_for_the_primaries_only(self):
        names = self.location_names()
        self.assertIn("Alchemy 230", names)
        self.assertIn("Mining 230", names)
        self.assertNotIn("Cooking 230", names)
        self.assertEqual(self.world.goal_skill_line_ids, frozenset({ALCHEMY, MINING}))

    def test_slot_data_lists_exactly_the_goal_locations(self):
        slot_data = self.world.fill_slot_data()
        expected = sorted(self.multiworld.get_location(name, self.player).address
                          for name in ("Alchemy 230", "Mining 230"))
        self.assertEqual(slot_data["goal"], "professions")
        self.assertEqual(slot_data["goal_skill"], 230)
        self.assertEqual(slot_data["goal_locations"], expected)

    def test_the_goal_does_not_need_the_goal_level_itself(self):
        every_tier = [ALCHEMY_ITEM] * 4 + [MINING_ITEM] * 4
        without_top = self.zone_items(below_level=56)  # no zone covers levels 56-60
        state = self.state_with(without_top, every_tier)
        self.assertFalse(rules.can_reach_level(state, self.world, self.world.goal_level))
        self.assertTrue(rules.can_reach_goal(state, self.world))
        self.assertTrue(self.multiworld.get_location("Goal", self.player).access_rule(state))

    def state_with(self, zone_items: list[str], item_names: list[str]) -> CollectionState:
        state = CollectionState(self.multiworld)
        for name in (*zone_items, *item_names):
            state.collect(self.world.create_item(name))
        return state

    def zone_items(self, below_level: int | None = None) -> list[str]:
        return [zone.item_name for zone in self.world.allowed_zones
                if below_level is None or zone.max_level < below_level]

    def test_the_goal_rule_needs_the_fourth_tier_of_every_goal_profession(self):
        zones = self.zone_items()
        self.assertFalse(rules.can_reach_goal(self.state_with(zones, [ALCHEMY_ITEM] * 3 + [MINING_ITEM] * 3),
                                              self.world))
        self.assertFalse(rules.can_reach_goal(self.state_with(zones, [ALCHEMY_ITEM] * 4 + [MINING_ITEM] * 3),
                                              self.world))
        self.assertTrue(rules.can_reach_goal(self.state_with(zones, [ALCHEMY_ITEM] * 4 + [MINING_ITEM] * 4),
                                             self.world))

    def test_the_goal_rule_needs_the_levels_of_the_tier_too(self):
        every_tier = [ALCHEMY_ITEM] * 4 + [MINING_ITEM] * 4
        self.assertFalse(rules.can_reach_goal(self.state_with([], every_tier), self.world))

    def test_the_seed_still_has_a_tier_item_for_every_profession_in_the_pool(self):
        pool = self.pool_names()
        self.assertEqual((pool.count(ALCHEMY_ITEM), pool.count(MINING_ITEM)), (4, 4))


class TestLevelAndProfessionsGoal(goal_tests.GoalWorldBase):
    options = {"faction": "alliance", "start_zone": "elwynn_forest", "goal": "level_and_professions",
               "goal_profession_skill": 150, **SOLO}

    def state_with(self, zone_items: list[str], item_names: list[str]) -> CollectionState:
        state = CollectionState(self.multiworld)
        for name in (*zone_items, *item_names):
            state.collect(self.world.create_item(name))
        return state

    def test_the_goal_needs_both_halves(self):
        tiers = [ALCHEMY_ITEM] * 2 + [MINING_ITEM] * 2
        every_zone = [zone.item_name for zone in self.world.allowed_zones]
        # the level bracket 56-60 is open only with a zone that covers 56
        without_top = [zone.item_name for zone in self.world.allowed_zones if zone.max_level < 56]
        self.assertTrue(rules.can_reach_goal(self.state_with(every_zone, tiers), self.world))
        self.assertFalse(rules.can_reach_goal(self.state_with(without_top, tiers), self.world))  # tiers, no level
        self.assertFalse(rules.can_reach_goal(self.state_with(every_zone, []), self.world))  # level, no tiers
        self.assertFalse(rules.can_reach_goal(self.state_with(every_zone, tiers[:3]), self.world))  # one tier short

    def test_slot_data_names_the_kind(self):
        self.assertEqual(self.world.fill_slot_data()["goal"], "level_and_professions")
        self.assertEqual(len(self.world.fill_slot_data()["goal_locations"]), 2)


class TestGoalOnTheStep(goal_tests.GoalWorldBase):
    def test_a_goal_skill_on_the_step_adds_no_second_check(self):
        self.generate(goal="professions", goal_profession_skill=225, **SOLO)
        names = [location.name for location in self.multiworld.get_locations(self.player) if location.address]
        self.assertEqual(names.count("Alchemy 225"), 1)
        self.assertEqual(len(self.world.fill_slot_data()["goal_locations"]), 2)

    def test_the_default_goal_skill_is_the_top_skill(self):
        self.generate(goal="professions", **SOLO)
        self.assertIn("Alchemy 300", self.location_names())
        self.assertEqual(self.world.goal_skill, 300)

    def test_a_team_seed_makes_every_selected_primary_a_goal_profession(self):
        self.generate(goal="professions", profession_mode="team", team_size=2)
        primaries = {p.skill_line_id for p in self.world.selected_professions if p.kind == "primary"}
        self.assertEqual(len(primaries), 4)
        self.assertEqual(self.world.goal_skill_line_ids, primaries)
        self.assertEqual(len(self.world.goal_location_ids), 4)


class TestSpoilerHeaderOfAGoal(goal_tests.GoalWorldBase):
    def test_the_spoiler_log_names_the_profession_goal_the_starting_level_and_its_zone(self):
        self.generate(goal="professions", goal_profession_skill=230, starting_level=12, **SOLO)
        handle = io.StringIO()
        self.world.write_spoiler_header(handle)
        player = self.multiworld.player_name[self.player]
        lines = handle.getvalue().splitlines()
        self.assertEqual(lines[5:], [f"{player}: Goal: professions at skill 230", f"{player}: Starting level: 12",
                                     f"{player}: Zone for your starting level: {self.world.level_zone.name}"])


class TestGoalErrors(goal_tests.GoalWorldBase):
    def test_a_goal_skill_above_what_the_goal_level_allows_is_an_option_error(self):
        with self.assertRaises(OptionError) as error:
            self.generate(goal="professions", goal_level=20, goal_profession_skill=300, **SOLO)
        message = str(error.exception)
        self.assertIn("goal_profession_skill 300 is above 150", message)
        self.assertIn("goal_level 20", message)

    def test_the_same_goal_skill_is_ignored_for_a_level_goal(self):
        self.generate(goal="level", goal_level=20, goal_profession_skill=300, **SOLO)
        self.assertEqual(self.world.goal_skill_line_ids, frozenset())

    def test_a_goal_skill_that_fits_the_cap_is_fine(self):
        self.generate(goal="level_and_professions", goal_level=20, goal_profession_skill=150, **SOLO)
        self.assertEqual(self.world.goal_skill, 150)

    def test_a_professions_goal_without_a_primary_profession_is_an_option_error(self):
        with self.assertRaises(OptionError) as error:
            self.generate(goal="professions", professions=["cooking", "fishing"])
        self.assertIn("no primary profession", str(error.exception))

    def test_a_level_goal_without_a_primary_profession_is_fine(self):
        self.generate(goal="level", professions=["cooking"])
        self.assertEqual(self.world.goal_location_ids, ())

    def test_a_starting_skill_that_already_reaches_the_goal_skill_is_an_option_error(self):
        with self.assertRaises(OptionError) as error:
            self.generate(goal="professions", goal_profession_skill=150, starting_skills={"alchemy": 150}, **SOLO)
        self.assertIn("Alchemy", str(error.exception))
        self.assertIn("goal_profession_skill 150", str(error.exception))


class TestSelectionOfTheGoalSkill(unittest.TestCase):
    data = load_game_data()
    zones = frozenset(zone.ui_map_id for zone in data.zones)

    def skills(self, line: int = ALCHEMY, **kwargs) -> list[int]:
        specs = locations.select_locations(1, "alliance", self.zones, frozenset({ALCHEMY, MINING}), 1, 25, self.data,
                                           None, None, 100, **kwargs)
        return [spec.skill for spec in specs if spec.kind is LocationKind.PROFESSION_SKILL
                and spec.skill_line_id == line]

    def test_without_a_goal_the_skills_are_the_step_multiples(self):
        self.assertEqual(self.skills(), list(range(25, 301, 25)))

    def test_an_off_step_goal_skill_is_added_in_order_for_the_goal_professions_only(self):
        goal = {"goal_skill_line_ids": frozenset({ALCHEMY}), "goal_skill": 230}
        self.assertEqual(self.skills(ALCHEMY, **goal), [*range(25, 226, 25), 230, 250, 275, 300])
        self.assertEqual(self.skills(MINING, **goal), list(range(25, 301, 25)))

    def test_the_location_carries_the_id_of_the_static_table(self):
        specs = locations.select_locations(
            1, "alliance", self.zones, frozenset({ALCHEMY}), 1, 25, self.data, None, None, 100,
            goal_skill_line_ids=frozenset({ALCHEMY}), goal_skill=230)
        spec = next(spec for spec in specs if spec.name == "Alchemy 230")
        expected = ids.location_id(ids.LocCat.PROFESSION_SKILL, ids.profession_skill_native(ALCHEMY, 230))
        self.assertEqual(spec.address, expected)
        self.assertEqual(locations.build_location_name_to_id(self.data)["Alchemy 230"], expected)
