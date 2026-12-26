"""exclude_outleveled_zones (plan 024): zones whose top level is below the starting level leave the seed."""
import unittest
from unittest import mock

import test_categories
import test_goal_level as goal_tests
import worlds.wow_forever as wow_world
from BaseClasses import CollectionState
from Options import OptionError
from worlds.wow_forever import options, rules
from worlds.wow_forever.data_loader import load_game_data
from worlds.wow_forever.locations import LocationKind

ELWYNN_FOREST, DUN_MOROGH, WESTFALL, LOCH_MODAN, RIVERGLADES = 1429, 1426, 1436, 1432, 2548
IRONFORGE_REPUTATION = "Ironforge"


class OutleveledWorldBase(goal_tests.GoalWorldBase):
    data = load_game_data()

    def expected_outleveled(self, faction: str, start_zone: int, starting_level: int) -> list[int]:
        return sorted(zone.ui_map_id for zone in self.data.zones
                      if zone.faction in (faction, "both") and zone.max_level < starting_level
                      and zone.ui_map_id != start_zone)

    def outleveled_ids(self) -> set[int]:
        return {zone.ui_map_id for zone in self.world.outleveled_zones}

    def reputation_names(self, faction_name: str) -> set[str]:
        return {name for name in self.location_names() if name.startswith(faction_name)}


class TestOption(unittest.TestCase):
    def test_it_is_an_opt_in_toggle_with_the_documented_text(self):
        self.assertTrue(issubclass(options.ExcludeOutleveledZones, options.Toggle))
        self.assertFalse(options.ExcludeOutleveledZones.default)
        self.assertEqual(options.ExcludeOutleveledZones.display_name, "Exclude Outleveled Zones")
        self.assertIn("top level is below Starting Level", options.ExcludeOutleveledZones.__doc__)
        self.assertIn("start zone and the zone for your starting level always stay",
                      options.ExcludeOutleveledZones.__doc__)

    def test_it_follows_starting_skills_in_the_options_dataclass(self):
        names = list(options.WoWForeverOptions.__dataclass_fields__)
        self.assertEqual(names[names.index("starting_skills") + 1], "exclude_outleveled_zones")
        self.assertIn("exclude_outleveled_zones", options.world_option_names())


class TestDefaultSeedsAreUnchanged(OutleveledWorldBase):
    def test_the_option_on_at_starting_level_1_gives_the_digest_of_the_default_seed(self):
        self.generate(seed=goal_tests.DEFAULT_SEED, exclude_outleveled_zones=True)
        self.assertEqual(goal_tests.seed_digest(self), (goal_tests.DEFAULT_SEED_COUNTS, goal_tests.DEFAULT_SEED_DIGEST))
        self.assertEqual(self.world.outleveled_zones, ())

    def test_every_zone_reaches_level_10_so_a_starting_level_up_to_10_removes_nothing(self):
        self.assertTrue(all(zone.max_level >= 10 for zone in self.data.zones))
        for level in (9, 10):
            with self.subTest(starting_level=level):
                self.generate(seed=goal_tests.DEFAULT_SEED, starting_level=level, exclude_outleveled_zones=True)
                with_option = goal_tests.seed_digest(self)
                self.generate(seed=goal_tests.DEFAULT_SEED, starting_level=level)
                self.assertEqual(goal_tests.seed_digest(self), with_option)


class TestRemoval(OutleveledWorldBase):
    ON = {"faction": "alliance", "start_zone": "elwynn_forest", "starting_level": 30, "discovery_checks": True,
          "exclude_outleveled_zones": True}

    def test_exactly_the_zones_below_the_starting_level_are_removed_except_the_start_zone(self):
        self.generate(seed=11, **self.ON)
        expected = self.expected_outleveled("alliance", ELWYNN_FOREST, 30)
        self.assertIn(DUN_MOROGH, expected)  # another start zone is no exception
        self.assertNotIn(ELWYNN_FOREST, expected)
        self.assertEqual(sorted(self.outleveled_ids()), expected)
        self.assertEqual(self.world.fill_slot_data()["outleveled_zones"], expected)

    def test_their_items_regions_and_locations_are_gone(self):
        self.generate(seed=11, **self.ON)
        removed = self.world.outleveled_zones
        names = {zone.item_name for zone in removed}
        self.assertTrue(names)
        self.assertFalse(names & set(self.pool_names()))
        self.assertFalse(names & {item.name for item in self.multiworld.precollected_items[self.player]})
        self.assertFalse({zone.name for zone in removed} & {region.name for region in self.multiworld.regions})
        self.assertFalse({zone.ui_map_id for zone in removed} & {zone.ui_map_id for zone in self.world.allowed_zones})
        regions = {location.parent_region.name for location in self.multiworld.get_locations(self.player)}
        self.assertFalse({zone.name for zone in removed} & regions)

    def test_the_start_zone_and_the_level_zone_stay(self):
        self.generate(seed=11, **self.ON)
        allowed = {zone.ui_map_id for zone in self.world.allowed_zones}
        self.assertIn(ELWYNN_FOREST, allowed)
        self.assertIsNotNone(self.world.level_zone)
        self.assertIn(self.world.level_zone.ui_map_id, allowed)

    def test_discoveries_of_a_removed_zone_are_gone_and_those_of_the_kept_zones_stay(self):
        self.generate(seed=11, discovery_weight=100, **self.ON)
        removed_ids = self.outleveled_ids()
        discoveries = {d.location_name: d for d in self.data.discoveries}
        present = self.location_names() & set(discoveries)
        self.assertTrue(present)
        self.assertFalse({discoveries[name].ui_map_id for name in present} & removed_ids)
        kept = {d.location_name for d in self.data.discoveries
                if d.release <= 1 and d.ui_map_id in {z.ui_map_id for z in self.world.allowed_zones}}
        self.assertEqual(present, kept)

    def test_no_quest_needs_a_removed_zone(self):
        self.generate(seed=11, **self.ON)
        removed_ids = self.outleveled_ids()
        quests = [self.data.quests_by_id[spec.quest_id] for spec in self.world.location_specs
                  if spec.kind is LocationKind.QUEST]
        self.assertTrue(quests)
        self.assertFalse([q.quest_id for q in quests if removed_ids & set(q.effective_zones)])


class TestOff(OutleveledWorldBase):
    def test_without_the_option_nothing_is_removed_and_the_slot_data_says_so(self):
        self.generate(seed=11, faction="alliance", start_zone="elwynn_forest", starting_level=30)
        self.assertEqual(self.world.outleveled_zones, ())
        self.assertEqual(self.world.fill_slot_data()["outleveled_zones"], [])
        self.assertFalse(self.world.fill_slot_data()["options"]["exclude_outleveled_zones"])
        every_zone = tuple(zone for zone in self.data.zones if zone.faction in ("alliance", "both"))
        self.assertEqual(self.world.allowed_zones, every_zone)

    def test_the_option_on_is_recorded_in_the_options_slot_data(self):
        self.generate(seed=11, starting_level=30, exclude_outleveled_zones=True)
        self.assertTrue(self.world.fill_slot_data()["options"]["exclude_outleveled_zones"])

    def test_an_option_that_removes_nothing_still_writes_an_empty_list(self):
        self.generate(seed=11, exclude_outleveled_zones=True)
        self.assertEqual(self.world.fill_slot_data()["outleveled_zones"], [])


class TestThreshold(OutleveledWorldBase):
    def removed(self, starting_level: int) -> set[int]:
        self.generate(seed=11, start_zone="elwynn_forest", starting_level=starting_level,
                      exclude_outleveled_zones=True)
        return self.outleveled_ids()

    def test_a_zone_stays_at_exactly_its_top_level_and_goes_one_level_above(self):
        self.assertEqual(self.data.zones_by_id[WESTFALL].max_level, 20)
        self.assertEqual(self.data.zones_by_id[LOCH_MODAN].max_level, 20)
        self.assertFalse({WESTFALL, LOCH_MODAN} & self.removed(20))
        self.assertTrue({WESTFALL, LOCH_MODAN} <= self.removed(21))

    def test_riverglades_stays_at_starting_level_44_and_goes_at_45(self):
        self.assertEqual(self.data.zones_by_id[RIVERGLADES].max_level, 44)  # plan 028
        self.assertNotIn(RIVERGLADES, self.removed(44))
        self.assertIn(RIVERGLADES, self.removed(45))


class TestStartZoneKept(OutleveledWorldBase):
    def test_an_outleveled_start_zone_and_its_reputation_stay(self):
        self.generate(seed=11, start_zone="dun_morogh", starting_level=30, reputation_checks=True,
                      reputation_weight=100, exclude_outleveled_zones=True)
        self.assertIn(DUN_MOROGH, {zone.ui_map_id for zone in self.world.allowed_zones})
        self.assertNotIn(DUN_MOROGH, self.outleveled_ids())
        self.assertTrue(self.reputation_names(IRONFORGE_REPUTATION))

    def test_another_start_zone_takes_the_reputation_of_its_home_zone_with_it(self):
        self.generate(seed=11, start_zone="elwynn_forest", starting_level=30, reputation_checks=True,
                      reputation_weight=100, exclude_outleveled_zones=True)
        self.assertIn(DUN_MOROGH, self.outleveled_ids())
        self.assertFalse(self.reputation_names(IRONFORGE_REPUTATION))

    def test_without_the_option_the_reputation_stays(self):
        self.generate(seed=11, start_zone="elwynn_forest", starting_level=30, reputation_checks=True,
                      reputation_weight=100)
        self.assertTrue(self.reputation_names(IRONFORGE_REPUTATION))


class TestBosses(unittest.TestCase):
    """The fixture dungeons of test_categories stand in for the shipped bosses, so the expected names stay small."""

    def boss_names(self, **world_options) -> set[str]:
        world_test = goal_tests.GoalWorldBase()
        world_test.options = {"faction": "alliance", "start_zone": "elwynn_forest", "boss_checks": True,
                              "boss_weight": 100, **world_options}
        with mock.patch.object(wow_world, "load_game_data", return_value=test_categories.fixture_data()):
            world_test.world_setup(5)
        return {name for name in world_test.location_names() if ": " in name and "Boss" in name}

    def test_a_boss_whose_entrance_zone_is_removed_is_gone_and_the_rest_stay(self):
        kept = self.boss_names(starting_level=30)
        self.assertEqual(kept, {"Gate Dungeon: Gate Boss", "Fixture Raid: Raid Boss", "Fixture Dungeon: Boss A",
                                "Fixture Dungeon: Boss B"})  # Westfall (10-20) is still in a seed without the option
        removed = self.boss_names(starting_level=30, exclude_outleveled_zones=True)
        self.assertEqual(removed, {"Gate Dungeon: Gate Boss", "Fixture Raid: Raid Boss"})


class TestRecipes(OutleveledWorldBase):
    OPTIONS = {"faction": "alliance", "start_zone": "elwynn_forest", "starting_level": 30, "recipe_checks": True,
               "recipe_weight": 100, "recipe_sources": ["trainer", "vendor", "drop"]}

    def test_every_remaining_recipe_keeps_a_source_outside_the_removed_zones(self):
        self.generate(seed=11, exclude_outleveled_zones=True, **self.OPTIONS)
        removed_ids = self.outleveled_ids()
        self.assertTrue(removed_ids)
        sources_by_spell = self.world.recipe_sources_by_spell
        self.assertTrue(sources_by_spell)
        for spell_id, sources in sources_by_spell.items():
            with self.subTest(spell=spell_id):
                self.assertTrue(sources)
                self.assertTrue(any(source.ui_map_id not in removed_ids and (
                    not source.instance_id
                    or self.data.instances_by_id[source.instance_id].entrance_ui_map_id not in removed_ids)
                    for source in sources))

    def test_the_option_never_adds_a_recipe(self):
        self.generate(seed=11, **self.OPTIONS)
        with_everything = set(self.world.recipe_sources_by_spell)
        self.generate(seed=11, exclude_outleveled_zones=True, **self.OPTIONS)
        self.assertTrue(set(self.world.recipe_sources_by_spell) <= with_everything)


class TestLogicIntact(OutleveledWorldBase):
    def test_the_precollected_items_reach_the_next_level_and_every_item_wins(self):
        for starting_level in (20, 30, 50):
            for faction in ("alliance", "horde"):
                with self.subTest(starting_level=starting_level, faction=faction):
                    self.generate(seed=3, faction=faction, starting_level=starting_level,
                                  exclude_outleveled_zones=True)
                    state = CollectionState(self.multiworld)
                    self.assertTrue(rules.can_reach_level(state, self.world, starting_level + 1))
                    self.collect(self.multiworld.itempool)
                    self.assertBeatable(True)

    def test_a_state_without_any_item_does_not_win(self):
        self.generate(seed=3, starting_level=30, exclude_outleveled_zones=True)
        self.assertBeatable(False)


class TestSameDraws(OutleveledWorldBase):
    def draws(self, **extra) -> tuple:
        self.generate(seed=17, starting_level=30, profession_mode="solo", **extra)
        world = self.world
        return world.start_zone, world.level_zone, world.selected_professions

    def test_the_start_zone_level_zone_and_professions_do_not_depend_on_the_option(self):
        self.assertEqual(self.draws(), self.draws(exclude_outleveled_zones=True))

    def test_a_random_start_zone_is_the_same_too(self):
        self.assertEqual(self.draws(start_zone="faction_random"),
                         self.draws(start_zone="faction_random", exclude_outleveled_zones=True))


class TestSweep(OutleveledWorldBase):
    def test_no_seed_fails_to_fill_or_to_build_its_pool(self):
        for faction in ("alliance", "horde"):
            for starting_level in (20, 35, 50, 59):
                for discovery_checks in (True, False):
                    for seed in range(1, 11):
                        with self.subTest(faction=faction, starting_level=starting_level,
                                          discovery_checks=discovery_checks, seed=seed):
                            try:
                                self.generate(seed=seed, faction=faction, starting_level=starting_level,
                                              discovery_checks=discovery_checks, exclude_outleveled_zones=True)
                            except OptionError as error:  # pragma: no cover - the assertion below names the case
                                self.fail(f"OptionError: {error}")
                            self.assertTrue(self.world.location_specs)


if __name__ == "__main__":
    unittest.main()
