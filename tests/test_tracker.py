"""Universal Tracker support (plan 019): a world regenerated the way UT does it, from slot data alone and with another
seed, must have the same logic as the original. The tests derive the option set from the options dataclass, so an
option added later is covered, or fails here when the slot data does not carry it."""
import inspect
import json
import unittest
from dataclasses import fields
from typing import Any

from BaseClasses import CollectionState, MultiWorld
from Options import Choice, OptionError, OptionSet, PerGameCommonOptions, Range, Toggle
from test.general import setup_multiworld
from test_goal_level import DEFAULT_SEED
from worlds.AutoWorld import call_all
from worlds.wow_forever import WoWForeverWorld, options, tracker
from worlds.wow_forever.locations import LocationKind

GAME = WoWForeverWorld.game
SOURCE_SEED = 7001
TRACKER_SEED = 424242  # UT has its own seed: nothing random may leak from it into the logic
EXPECTED = {f.name for f in fields(options.WoWForeverOptions)} - {f.name for f in fields(PerGameCommonOptions)}
REGEN_STEPS = ("generate_early", "create_regions", "create_items", "set_rules")  # what UT runs, minus the no-op rest
HINTS = {name: option for name, option in options.WoWForeverOptions.type_hints.items() if name in EXPECTED}

# Values for options the generic rule below cannot choose on its own, because they depend on other options.
OVERRIDES: dict[str, Any] = {
    # A start zone of the other faction is an error, so the faction and the start zone go together.
    "faction": "horde",
    "start_zone": options.StartZone.option_durotar,
    # Gatherers and crafters, more than two primaries so that solo mode has to draw them.
    "professions": ["mining", "herbalism", "skinning", "alchemy", "blacksmithing", "leatherworking", "cooking",
                    "first_aid", "fishing"],
    "starting_skills": {"cooking": 40},
    # The goal level must stay above the starting level, and the goal skill under the top tier of the goal level.
    "goal_level": 45,
    "starting_level": 20,  # above the start zone's range, so a level zone is drawn
    "goal_profession_skill": 150,
    "level_milestone_step": 5,
    "profession_milestone_step": 50,
    "care_packages": 2,
}
# Weights stay below 100: sampling at 100 would hide a missing all-eligible branch.
for _name in EXPECTED:
    if _name.endswith("_weight"):
        OVERRIDES.setdefault(_name, 40)


def alternatives(option: type) -> list[Any]:
    """Values of the option other than its default that a generic rule can pick; empty when it has none (the content
    release has a single value until a second one ships, and is then covered without an edit)."""
    default = option.default
    if issubclass(option, Toggle):
        return [1 - default]
    if issubclass(option, Range):
        return [value for value in (option.range_start, option.range_end) if value != default]
    if issubclass(option, Choice):
        return sorted(value for value in set(option.options.values()) if value != default)
    if issubclass(option, OptionSet):
        keys = sorted(option.valid_keys)
        subset = keys[: max(1, len(keys) // 2)]
        return [subset if set(subset) != set(option.default) else keys[-1:]]
    raise AssertionError(f"no generic non-default value for {option.__name__}: add the option to OVERRIDES")


def non_default_options(overrides: dict[str, Any] | None = None) -> dict[str, Any]:
    """Every option of the world at a value other than its default, so the round trip has to restore each one."""
    values = {name: alternatives(option)[0] for name, option in HINTS.items()
              if name not in OVERRIDES and alternatives(option)}
    values.update(OVERRIDES)
    values.update(overrides or {})
    return values


def generate(seed: int, world_options: dict[str, Any] | None = None) -> MultiWorld:
    return setup_multiworld(WoWForeverWorld, seed=seed, options=world_options or {})


def regenerate(slot_data: dict[str, Any], seed: int = TRACKER_SEED) -> MultiWorld:
    """What Universal Tracker does: default options, its own seed, the slot data (as it came through the server's JSON)
    as re_gen_passthrough, and the generation steps up to the rules, without fill."""
    sent = json.loads(json.dumps(slot_data))
    multiworld = setup_multiworld(WoWForeverWorld, steps=(), seed=seed)
    multiworld.re_gen_passthrough = {GAME: WoWForeverWorld.interpret_slot_data(sent)}
    multiworld.generation_is_fake = True
    for step in REGEN_STEPS:
        call_all(multiworld, step)
    return multiworld


def world_of(multiworld: MultiWorld) -> WoWForeverWorld:
    return multiworld.worlds[1]


def address_locations(multiworld: MultiWorld) -> dict[str, str]:
    """Location name -> parent region name, for the locations the server knows."""
    return {location.name: location.parent_region.name for location in multiworld.get_locations(1) if location.address}


def reachable(multiworld: MultiWorld, item_names: list[str]) -> set[str]:
    """Names of the locations in logic once the character holds the precollected items plus ``item_names``."""
    world = world_of(multiworld)
    state = CollectionState(multiworld)
    for name in item_names:
        state.collect(world.create_item(name), prevent_sweep=True)
    return {location.name for location in multiworld.get_locations(1)
            if location.address and location.can_reach(state)}


def item_name_states(source: MultiWorld) -> dict[str, list[str]]:
    world = world_of(source)
    zone_names = [zone.item_name for zone in world.allowed_zones]
    return {
        "precollected only": [],
        "every zone": zone_names,
        "every item of the pool": [item.name for item in source.itempool],
    }


class RoundTripCase(unittest.TestCase):
    """Base with the equivalence assertions; subclasses make the source world."""

    def assert_same_logic(self, source: MultiWorld, regenerated: MultiWorld) -> None:
        source_locations = address_locations(source)
        regenerated_locations = address_locations(regenerated)
        for name, region in source_locations.items():
            with self.subTest(location=name):
                self.assertEqual(regenerated_locations.get(name), region)
        for label, names in item_name_states(source).items():
            with self.subTest(state=label):
                in_source = reachable(source, names)
                in_regenerated = reachable(regenerated, names) & set(source_locations)
                self.assertEqual(in_regenerated, in_source)
                self.assertTrue(in_source or label == "precollected only")

    def assert_same_seed_facts(self, source: MultiWorld, regenerated: MultiWorld) -> None:
        a, b = world_of(source), world_of(regenerated)
        self.assertEqual(b.start_zone, a.start_zone)
        self.assertEqual(b.level_zone, a.level_zone)
        self.assertEqual(b.faction, a.faction)
        self.assertEqual(b.goal_level, a.goal_level)
        self.assertEqual(b.selected_professions, a.selected_professions)
        self.assertEqual(b.allowed_zones, a.allowed_zones)
        self.assertEqual(b.outleveled_zones, a.outleveled_zones)
        self.assertEqual(b.starting_skills, a.starting_skills)
        self.assertEqual(b.goal_location_ids, a.goal_location_ids)


class TestSlotDataOptions(unittest.TestCase):
    def test_the_options_key_holds_exactly_the_world_options(self):
        slot_data = world_of(generate(SOURCE_SEED)).fill_slot_data()
        self.assertEqual(set(slot_data["options"]), EXPECTED)
        self.assertEqual(set(options.world_option_names()), EXPECTED)

    def test_the_values_are_json_friendly_and_as_rolled(self):
        slot_data = world_of(generate(SOURCE_SEED, non_default_options())).fill_slot_data()
        self.assertEqual(json.loads(json.dumps(slot_data["options"])), slot_data["options"])
        self.assertEqual(slot_data["options"]["professions"], sorted(OVERRIDES["professions"]))
        self.assertEqual(slot_data["options"]["quest_weight"], 40)


    def test_every_option_gets_a_non_default_value(self):
        chosen = non_default_options()
        for name, option in HINTS.items():
            with self.subTest(option=name):
                if name not in OVERRIDES and not alternatives(option):
                    continue  # a Choice with a single value (the content release) cannot differ from its default
                default = option.from_any(option.default).value
                self.assertNotEqual(option.from_any(chosen[name]).value, default)

    def test_the_non_default_seed_exercises_the_random_draws(self):
        world = world_of(generate(SOURCE_SEED, non_default_options()))
        self.assertIsNotNone(world.level_zone)  # starting level above the start zone: a level zone is drawn
        self.assertTrue(world.outleveled_zones)  # the generic Toggle value is on, with the starting level at 20
        primaries = [p for p in world.selected_professions if p.kind == "primary"]
        self.assertEqual(len(primaries), options.PRIMARIES_PER_CHARACTER)  # solo mode cut the five listed down
        self.assertTrue(world.location_specs)
        self.assertTrue(any(spec.kind is not LocationKind.QUEST for spec in world.location_specs))


class TestRoundTrip(RoundTripCase):
    def check(self, seed: int, world_options: dict[str, Any]) -> None:
        source = generate(seed, world_options)
        slot_data = world_of(source).fill_slot_data()
        regenerated = regenerate(slot_data)
        self.assertEqual(set(world_of(regenerated).fill_slot_data()["options"]), EXPECTED)
        for name in EXPECTED:
            with self.subTest(option=name):
                self.assertEqual(getattr(world_of(regenerated).options, name).value,
                                 getattr(world_of(source).options, name).value)
        self.assert_same_seed_facts(source, regenerated)
        self.assertEqual(world_of(regenerated).fill_slot_data(), slot_data)
        self.assert_same_logic(source, regenerated)

    def test_default_options(self):
        self.check(DEFAULT_SEED, {})

    def test_every_option_at_a_non_default_value(self):
        self.check(SOURCE_SEED, non_default_options())

    def test_a_rolled_start_zone_is_the_one_of_the_seed(self):
        self.check(SOURCE_SEED, non_default_options({"start_zone": options.StartZone.option_faction_random}))

    def test_a_different_tracker_seed_changes_nothing(self):
        slot_data = world_of(generate(SOURCE_SEED, non_default_options())).fill_slot_data()
        first = world_of(regenerate(slot_data, seed=1)).fill_slot_data()
        second = world_of(regenerate(slot_data, seed=2)).fill_slot_data()
        self.assertEqual(first, second)

    def test_weights_alone_and_traps_with_the_default_switches(self):
        weights = {name: 40 for name in EXPECTED if name.endswith("_weight")}
        self.check(SOURCE_SEED, {**weights, "trap_percentage": 50})

    def test_care_packages_cut_by_few_locations_stay_as_in_the_seed(self):
        # The regenerated world has far more locations, so its pool alone would hold all 20 care packages.
        scarce = {"goal_level": 10, "quest_weight": 5, "care_packages": 20, "discovery_checks": 0,
                  "professions": ["cooking"], "level_milestone_step": 10, "profession_milestone_step": 75}
        self.assertLess(world_of(generate(SOURCE_SEED, scarce)).care_package_count, 20)
        self.check(SOURCE_SEED, scarce)

    def test_the_regenerated_world_has_every_eligible_location(self):
        source = generate(SOURCE_SEED, {"quest_weight": 10})
        regenerated = regenerate(world_of(source).fill_slot_data())
        self.assertLess(len(address_locations(source)), len(address_locations(regenerated)))
        self.assertLessEqual(set(address_locations(source)), set(address_locations(regenerated)))


class TestLegacySlotData(RoundTripCase):
    """Seeds written before the "options" key: best effort from the older keys, which hold what the logic needs."""

    def check(self, seed: int, world_options: dict[str, Any]) -> None:
        source = generate(seed, world_options)
        slot_data = world_of(source).fill_slot_data()
        legacy = {key: value for key, value in slot_data.items() if key != "options"}
        regenerated = regenerate(legacy)
        self.assertEqual({key: value for key, value in world_of(regenerated).fill_slot_data().items()
                          if key != "options"}, legacy)
        self.assert_same_seed_facts(source, regenerated)
        self.assert_same_logic(source, regenerated)

    def test_default_options(self):
        self.check(DEFAULT_SEED, {})

    def test_economy_off_and_two_categories_on(self):
        self.check(SOURCE_SEED, {"allow_auction_house": 0, "allow_trading": 0, "allow_mail": 0,
                                 "allow_shared_banks": 1, "reputation_checks": 1, "pvp_checks": 1,
                                 "faction": "horde", "start_zone": options.StartZone.option_mulgore})

    def test_a_linked_character_with_skills_and_picked_professions(self):
        self.check(SOURCE_SEED, {
            "starting_level": 20, "starting_skills": {"cooking": 40}, "goal_level": 45, "profession_mode": "solo",
            "professions": OVERRIDES["professions"], "goal": "level_and_professions", "goal_profession_skill": 150})

    def test_the_old_keys_map_to_the_options(self):
        slot_data = world_of(generate(SOURCE_SEED, non_default_options())).fill_slot_data()
        restored = tracker.legacy_options(json.loads(json.dumps(slot_data)))
        expected = {"faction", "start_zone", "content_release", "goal_level", "goal", "goal_profession_skill",
                    "starting_level", "starting_skills", "professions", "level_milestone_step",
                    "profession_milestone_step", "allow_auction_house", "allow_trading", "allow_mail",
                    "allow_shared_banks", "allow_main_boosts", "care_packages", "care_package_gold",
                    "care_package_stacks", "boss_checks", "discovery_checks", "reputation_checks", "pvp_checks",
                    "recipe_checks"}
        self.assertEqual(set(restored), expected)
        self.assertEqual(restored["starting_skills"], {"cooking": 40})
        self.assertEqual(restored["level_milestone_step"], 5)
        self.assertEqual(restored["recipe_checks"], True)

    def test_missing_keys_are_skipped(self):
        self.assertEqual(tracker.legacy_options({"goal_level": 30}), {"goal_level": 30})
        self.assertEqual(tracker.legacy_options({}), {})


class TestHooks(unittest.TestCase):
    def test_interpret_slot_data_is_a_static_method_that_returns_the_slot_data(self):
        self.assertIsInstance(inspect.getattr_static(WoWForeverWorld, "interpret_slot_data"), staticmethod)
        slot_data = {"schema": 1}
        self.assertIs(WoWForeverWorld.interpret_slot_data(slot_data), slot_data)  # truthy: UT regenerates

    def test_the_world_generates_without_a_yaml(self):
        self.assertIs(WoWForeverWorld.ut_can_gen_without_yaml, True)

    def test_a_normal_generation_is_not_a_tracker_generation(self):
        self.assertIsNone(world_of(generate(DEFAULT_SEED)).tracker_slot_data)

    def test_passthrough_of_another_game_changes_nothing(self):
        plain = generate(DEFAULT_SEED)
        other = setup_multiworld(WoWForeverWorld, steps=(), seed=DEFAULT_SEED)
        other.re_gen_passthrough = {"Some Other Game": {"start_zone": 1426, "professions": []}}
        for step in REGEN_STEPS:
            call_all(other, step)
        self.assertIsNone(world_of(other).tracker_slot_data)
        self.assertEqual(address_locations(other), address_locations(plain))
        self.assertEqual(sorted(item.name for item in other.itempool), sorted(item.name for item in plain.itempool))
        self.assertEqual(world_of(other).fill_slot_data(), world_of(plain).fill_slot_data())

    def test_slot_data_that_is_not_a_table_is_an_option_error(self):
        multiworld = setup_multiworld(WoWForeverWorld, steps=(), seed=1)
        multiworld.re_gen_passthrough = {GAME: ["not", "a", "table"]}
        with self.assertRaises(OptionError):
            call_all(multiworld, "generate_early")

    def test_unknown_option_names_are_ignored(self):
        slot_data = world_of(generate(DEFAULT_SEED)).fill_slot_data()
        slot_data["options"]["an_option_of_a_newer_apworld"] = 7
        regenerated = regenerate(slot_data)
        self.assertEqual(world_of(regenerated).start_zone, world_of(generate(DEFAULT_SEED)).start_zone)

    def test_a_value_an_option_rejects_is_that_options_error(self):
        slot_data = world_of(generate(DEFAULT_SEED)).fill_slot_data()
        slot_data["options"]["faction"] = "orc"
        with self.assertRaises(KeyError):  # what Archipelago's Choice.from_text raises for an unknown key
            regenerate(slot_data)

    def test_restoring_options_sets_each_one_from_its_own_type(self):
        multiworld = setup_multiworld(WoWForeverWorld, steps=(), seed=1)
        target = world_of(multiworld).options
        tracker.restore_options(target, {"options": {"trap_percentage": 30, "professions": ["mining"],
                                                     "allow_mail": 0, "faction": 1}})
        self.assertEqual(target.trap_percentage.value, 30)
        self.assertEqual(target.professions.value, {"mining"})
        self.assertFalse(target.allow_mail)
        self.assertEqual(target.faction.current_key, "horde")
