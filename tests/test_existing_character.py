"""starting_level and starting_skills (plan 016): a partly levelled character joins a seed."""
import unittest

import test_goal_level as goal_tests
from BaseClasses import CollectionState
from Options import OptionError
from worlds.wow_forever import locations, options, rules
from worlds.wow_forever.data_loader import load_game_data
from worlds.wow_forever.locations import LocationKind

ALCHEMY, MINING = 171, 186
ALCHEMY_ITEM = "Progressive Alchemy"


def level_names(names: set[str]) -> set[int]:
    return {int(name.rsplit(" ", 1)[1]) for name in names if name.startswith("Reach Level")}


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
    # A level-20 character leaves nothing to do in a level 1-10 start zone but its area discoveries, so every one
    # of them is included: the generic fill tests need at least one location open from the start.
    options = {"faction": "alliance", "start_zone": "elwynn_forest", "starting_level": 20, "quest_weight": 100,
               "discovery_weight": 100}

    def state_with_zones(self, bracket_starts: list[int]) -> CollectionState:
        state = CollectionState(self.multiworld)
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
        empty = CollectionState(self.multiworld)
        for level in (1, 10, 20):
            self.assertTrue(rules.can_reach_level(empty, self.world, level), level)
        self.assertFalse(rules.can_reach_level(empty, self.world, 21))

    def test_the_next_level_needs_only_the_bracket_the_character_is_in(self):
        self.assertTrue(rules.can_reach_level(self.state_with_zones([16]), self.world, 21))
        self.assertFalse(rules.can_reach_level(self.state_with_zones([16]), self.world, 22))
        self.assertTrue(rules.can_reach_level(self.state_with_zones([16, 21]), self.world, 26))
        only_21 = CollectionState(self.multiworld)  # a zone of bracket 21 that does not also cover bracket 16
        zone = next(self.world.data.zones_by_id[zone_id] for zone_id in self.world.bracket_zone_ids[21]
                    if self.world.data.zones_by_id[zone_id].min_level > 16)
        only_21.collect(self.world.create_item(zone.item_name))
        self.assertFalse(rules.can_reach_level(only_21, self.world, 26))

    def test_the_goal_needs_the_brackets_above_the_starting_level_only(self):
        brackets = [bracket for bracket in sorted(self.world.bracket_zone_ids) if bracket >= 16]
        goal = self.multiworld.get_location("Goal", self.player)
        self.assertTrue(goal.access_rule(self.state_with_zones(brackets)))
        self.assertFalse(goal.access_rule(self.state_with_zones(brackets[:-1])))
        self.assertFalse(goal.access_rule(CollectionState(self.multiworld)))

    def test_slot_data_carries_the_starting_level(self):
        self.assertEqual(self.world.fill_slot_data()["starting_level"], 20)


class TestStartingLevelBrackets(goal_tests.GoalWorldBase):
    def first_open(self, starting_level: int) -> int:
        return rules._first_open_bracket(starting_level)

    def test_the_bracket_a_character_is_in(self):
        self.assertEqual([self.first_open(level) for level in (1, 5, 6, 10, 11, 20, 21, 59)],
                         [1, 1, 6, 6, 11, 16, 21, 56])

    def test_a_character_at_the_top_of_a_bracket_still_needs_that_bracket_for_the_next_level(self):
        self.generate(start_zone="elwynn_forest", starting_level=10)  # Elwynn covers 1-10, bracket 6 is open
        empty = CollectionState(self.multiworld)
        self.assertTrue(rules.can_reach_level(empty, self.world, 10))
        self.assertTrue(rules.can_reach_level(empty, self.world, 11))
        self.assertFalse(rules.can_reach_level(empty, self.world, 12))
        self.generate(start_zone="elwynn_forest", starting_level=11)  # bracket 11 is not covered by Elwynn
        empty = CollectionState(self.multiworld)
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
