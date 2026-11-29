"""Trap items (plan 018): the trap_percentage option, the item table, the pool draw and the descriptions."""
import unittest
from unittest import mock

import pytest
import test_goal_level as goal_tests
import worlds.wow_forever as wow_world
from BaseClasses import ItemClassification
from worlds.wow_forever import descriptions, ids, items, options
from worlds.wow_forever.data_loader import load_game_data, parse_game_data, read_shipped_files
from worlds.wow_forever.items import ITEM_TABLE, trap_count

TRAP_NAMES = {trap.name for trap in load_game_data().traps}
FILLER = "Traveler's Tale"


class TestOption(unittest.TestCase):
    def test_trap_percentage_is_a_percentage_that_defaults_to_zero(self):
        self.assertTrue(issubclass(options.TrapPercentage, options.Range))
        self.assertEqual((options.TrapPercentage.range_start, options.TrapPercentage.range_end,
                          options.TrapPercentage.default), (0, 100, 0))
        self.assertIn("trap_percentage", options.WoWForeverOptions.__dataclass_fields__)


@pytest.mark.parametrize(("filler_slots", "percentage", "expected"), [
    (0, 50, 0), (500, 0, 0), (10, 25, 3), (10, 24, 2), (7, 100, 7), (1, 49, 0), (1, 50, 1), (591, 100, 591),
])
def test_trap_count_rounds_half_up_and_is_zero_without_slots_or_percentage(filler_slots, percentage, expected):
    assert trap_count(filler_slots, percentage) == expected


def test_every_trap_is_a_trap_classified_item_in_category_6():
    data = load_game_data()
    assert TRAP_NAMES == {"Grounded Trap", "Hearthstone Lock Trap", "Flight Ban Trap"}
    for trap in data.traps:
        item_id, classification = ITEM_TABLE[trap.name]
        assert classification == ItemClassification.trap
        assert ids.decode(item_id) == (ids.ItemCat.TRAP, trap.native_id)


def test_trap_descriptions_name_the_rule_the_duration_and_the_warning():
    texts = {trap.key: descriptions.trap_description(trap) for trap in load_game_data().traps}
    assert texts["grounded"].startswith(
        "Trap (honor system): no mount until your next character level, at most 60 minutes of play. "
        "The addon announces it and warns when you mount; it blocks nothing.")
    assert "no hearthstone for 30 minutes of play" in texts["hearth_lock"]
    assert "warns when you start a hearthstone cast" in texts["hearth_lock"]
    assert "no flight paths for 30 minutes of play" in texts["flight_ban"]
    assert "warns when you open the flight map" in texts["flight_ban"]


def test_a_trap_key_without_a_rule_text_raises():
    trap = load_game_data().traps[0]
    with pytest.raises(KeyError):
        descriptions.trap_description(type(trap)(9, "unlisted", "Unlisted Trap", "timer", 5, 1))


def test_item_descriptions_cover_every_item_of_the_table():
    data = load_game_data()
    assert set(descriptions.build_item_descriptions(data)) == set(ITEM_TABLE)


class TestDefaultSeedWithoutTraps(goal_tests.GoalWorldBase):
    def test_the_default_options_keep_the_default_seed_and_hold_no_trap(self):
        self.generate(seed=goal_tests.DEFAULT_SEED)
        self.assertEqual(goal_tests.seed_digest(self), (goal_tests.DEFAULT_SEED_COUNTS, goal_tests.DEFAULT_SEED_DIGEST))
        self.assertFalse(TRAP_NAMES & set(self.pool_names()))

    def test_an_explicit_zero_gives_the_same_seed(self):
        self.generate(seed=goal_tests.DEFAULT_SEED, trap_percentage=0)
        self.assertEqual(goal_tests.seed_digest(self), (goal_tests.DEFAULT_SEED_COUNTS, goal_tests.DEFAULT_SEED_DIGEST))

    def test_zero_percent_never_draws_from_the_world_random(self):
        self.generate(seed=goal_tests.DEFAULT_SEED, trap_percentage=0)
        with mock.patch.object(self.world.random, "choice", side_effect=AssertionError("drew a trap")):
            items.build_pool(self.world, len(self.location_names()))


class TestWithTraps(goal_tests.GoalWorldBase):
    def pool_counts(self) -> tuple[int, int, int]:
        pool = self.pool_names()
        return (sum(name == FILLER for name in pool), sum(name in TRAP_NAMES for name in pool),
                sum(name == "Care Package" for name in pool))

    def test_one_hundred_percent_turns_every_filler_into_a_trap(self):
        self.generate(seed=goal_tests.DEFAULT_SEED)
        before_filler, _, before_packages = self.pool_counts()
        progression = [n for n in self.pool_names() if n != FILLER and n != "Care Package"]
        self.generate(seed=goal_tests.DEFAULT_SEED, trap_percentage=100)
        filler, traps, packages = self.pool_counts()
        self.assertEqual((filler, traps, packages), (0, before_filler, before_packages))
        self.assertEqual(sorted(n for n in self.pool_names() if n not in TRAP_NAMES and n != "Care Package"),
                         sorted(progression))
        self.assertEqual(len(self.pool_names()), goal_tests.DEFAULT_SEED_COUNTS[1])

    def test_fifty_percent_gives_trap_classified_items_that_decode_to_traps(self):
        self.generate(seed=goal_tests.DEFAULT_SEED, trap_percentage=50)
        filler, traps, _ = self.pool_counts()
        self.assertEqual(traps, trap_count(filler + traps, 50))
        self.assertGreater(filler, 0)
        for item in self.multiworld.itempool:
            if item.name in TRAP_NAMES:
                self.assertTrue(item.trap)
                self.assertEqual(ids.decode(item.code)[0], ids.ItemCat.TRAP)

    def test_the_same_seed_draws_the_same_traps(self):
        self.generate(seed=7, trap_percentage=100)
        first = sorted(self.pool_names())
        self.generate(seed=7, trap_percentage=100)
        self.assertEqual(sorted(self.pool_names()), first)

    def test_a_trap_of_a_later_release_is_never_drawn(self):
        files = read_shipped_files()
        old = "3,flight_ban,Flight Ban Trap,timer,30,1"
        assert old in files["traps.csv"]
        files["releases.csv"] += "2,later,Later,2027-01-01\n"
        files["traps.csv"] = files["traps.csv"].replace(old, "3,flight_ban,Flight Ban Trap,timer,30,2")
        with mock.patch.object(wow_world, "load_game_data", return_value=parse_game_data(files)):
            self.generate(seed=goal_tests.DEFAULT_SEED, trap_percentage=100)
        drawn = {name for name in self.pool_names() if name in TRAP_NAMES}
        self.assertEqual(drawn, {"Grounded Trap", "Hearthstone Lock Trap"})

    def test_a_world_without_available_traps_keeps_its_filler(self):
        files = read_shipped_files()
        files["traps.csv"] = "native_id,key,name,ends,minutes,release\n"
        with mock.patch.object(wow_world, "load_game_data", return_value=parse_game_data(files)):
            self.generate(seed=goal_tests.DEFAULT_SEED, trap_percentage=100)
        self.assertFalse(TRAP_NAMES & set(self.pool_names()))
        self.assertGreater(self.pool_names().count(FILLER), 0)

    def test_the_world_is_still_beatable_with_all_traps(self):
        self.generate(seed=3, trap_percentage=100)
        self.collect(self.multiworld.itempool)
        self.assertBeatable(True)
