"""Recipe checks (plan 017): options, selection, rules, slot data and that seeds without them stay unchanged."""
import random
import unittest
from unittest import mock

import worlds.wow_forever as wow_world
from BaseClasses import CollectionState
from test.bases import WorldTestBase
from test_goal_level import ALL_CATEGORIES, DEFAULT_SEED, GoalWorldBase, seed_digest
from worlds.wow_forever import ids, locations, options
from worlds.wow_forever.data_loader import load_game_data, parse_game_data, read_shipped_files
from worlds.wow_forever.locations import LocationKind

GAME = "World of Warcraft Forever"
ALCHEMY, HERBALISM, BLACKSMITHING = 171, 182, 164
# Digests with all four plan-004 categories on, first taken with the code before plan 017; re-pinned in plan 021
# because the quest and recipe data changed, and in plan 026 because the shipped boss rows now exist (boss_checks on),
# and in plan 028 because Riverglades adds a zone item, quests and discoveries.
ALL_CATEGORIES_COUNTS = (735, 735)
ALL_CATEGORIES_DIGEST = "203bc83d1ac031cecfa726e33961907842fc9ebc5cbd78e05d5099bcf966e756"
SOLO_HORDE_SEED = 7
SOLO_HORDE_COUNTS = (633, 633)
SOLO_HORDE_DIGEST = "664c2c7134aaa5c562af522c77ade1d7241954650900661f71a38d60da4f178c"

RECIPE_HEADER = "spell_id,skill_line_id,name,learned_at,release,name_suffix\n"
SOURCE_HEADER = "spell_id,source,ui_map_id,instance_id,faction,release\n"
# spell id, profession, name, learned_at
FIXTURE_RECIPES = (
    (90001, ALCHEMY, "Trainer Potion", 20),
    (90002, ALCHEMY, "Journeyman Potion", 140),
    (90003, ALCHEMY, "Westfall Vendor Potion", 60),
    (90004, ALCHEMY, "Durotar Vendor Potion", 60),
    (90005, ALCHEMY, "City Vendor Potion", 30),
    (90006, ALCHEMY, "Gnomeregan Potion", 60),
    (90007, ALCHEMY, "Westfall Drop Potion", 70),
    (90008, ALCHEMY, "Either Zone Potion", 40),
    (90009, HERBALISM, "Herb Trick", 20),
    (90010, BLACKSMITHING, "Smith Trick", 50),
    (90011, ALCHEMY, "Late Potion", 290),
)
# spell id, source, ui_map_id, instance_id, faction
FIXTURE_SOURCES = (
    (90001, "trainer", 0, 0, "both"),
    (90002, "trainer", 0, 0, "both"),
    (90003, "vendor", 1436, 0, "alliance"),
    (90004, "vendor", 1411, 0, "horde"),
    (90005, "vendor", 0, 0, "alliance"),
    (90006, "instance_drop", 0, 90, "both"),  # Gnomeregan: entrance Dun Morogh, level 19
    (90007, "drop", 1436, 0, "both"),
    (90008, "vendor", 1436, 0, "alliance"),
    (90008, "vendor", 1431, 0, "alliance"),  # a second way, in Duskwood
    (90009, "trainer", 0, 0, "both"),
    (90010, "trainer", 0, 0, "both"),
    (90011, "trainer", 0, 0, "both"),
)


def fixture_files() -> dict[str, str]:
    files = read_shipped_files()
    files["recipes.csv"] = RECIPE_HEADER + "".join(
        f"{s},{line},{name},{at},1,\n" for s, line, name, at in FIXTURE_RECIPES)
    files["recipe_sources.csv"] = SOURCE_HEADER + "".join(
        f"{s},{kind},{zone},{instance},{faction},1\n" for s, kind, zone, instance, faction in FIXTURE_SOURCES)
    return files


def fixture_data():
    return parse_game_data(fixture_files())


def name_of(spell_id: int) -> str:
    return fixture_data().recipes_by_id[spell_id].location_name


def zone_ids(data, faction="alliance") -> frozenset[int]:
    return frozenset(zone.ui_map_id for zone in data.zones if zone.faction in (faction, "both"))


def select(data=None, *, professions=(ALCHEMY, HERBALISM), sources=("trainer", "vendor"), weight=100,
           faction="alliance", goal_level=60, zones=None, starting_skills=None, rng=None, weights=None):
    data = data or fixture_data()
    weights = {"recipe": weight} if weights is None else weights
    return locations.select_locations(
        1, faction, zone_ids(data, faction) if zones is None else zones, frozenset(professions), 1, 25, data,
        weights, rng, goal_level=goal_level, starting_skills=starting_skills, recipe_sources=frozenset(sources))


def recipe_names(specs) -> set[str]:
    return {spec.name for spec in specs if spec.kind is LocationKind.RECIPE}


# --- the default seeds stay what they were --------------------------------------------------------------------------

class TestSeedsWithoutRecipesAreUnchanged(GoalWorldBase):
    def test_all_four_plan_004_categories_on_and_recipes_off_gives_the_seed_of_before(self):
        self.generate(seed=DEFAULT_SEED, **ALL_CATEGORIES)
        self.assertEqual(seed_digest(self), (ALL_CATEGORIES_COUNTS, ALL_CATEGORIES_DIGEST))

    def test_a_solo_horde_seed_with_every_category_on_is_unchanged_too(self):
        self.generate(seed=SOLO_HORDE_SEED, faction="horde", profession_mode="solo", **ALL_CATEGORIES)
        self.assertEqual(seed_digest(self), (SOLO_HORDE_COUNTS, SOLO_HORDE_DIGEST))

    def test_the_recipe_options_alone_change_nothing_while_recipe_checks_are_off(self):
        self.generate(seed=DEFAULT_SEED, **ALL_CATEGORIES)
        before = seed_digest(self)
        self.generate(seed=DEFAULT_SEED, recipe_weight=100, recipe_sources=["trainer", "vendor", "drop"],
                      **ALL_CATEGORIES)
        self.assertEqual(seed_digest(self), before)

    def test_recipe_sampling_does_not_draw_unless_recipe_checks_are_on(self):
        rng = random.Random(5)
        before = rng.getstate()
        specs = select(weights={"discovery": 100}, rng=rng, weight=25)  # weight 100 never draws
        self.assertEqual(recipe_names(specs), set())
        self.assertEqual(rng.getstate(), before)
        select(weights={"recipe": 100}, rng=rng)
        self.assertEqual(rng.getstate(), before)  # 100 percent needs no draw either
        select(weights={"recipe": 50}, rng=rng)
        self.assertNotEqual(rng.getstate(), before)


# --- options and slot data ------------------------------------------------------------------------------------------

class TestRecipeOptions(GoalWorldBase):
    def test_the_options_default_to_off_25_percent_and_trainer_plus_vendor(self):
        self.assertFalse(options.RecipeChecks.default)
        self.assertEqual((options.RecipeWeight.range_start, options.RecipeWeight.range_end,
                          options.RecipeWeight.default), (1, 100, 25))
        self.assertEqual(options.RecipeSources.default, frozenset({"trainer", "vendor"}))
        self.assertEqual(options.RecipeSources.valid_keys, frozenset({"trainer", "vendor", "drop"}))
        self.assertEqual(options.CATEGORY_OPTIONS["recipe"], ("recipe_checks", "recipe_weight"))
        self.assertEqual(list(options.CATEGORY_OPTIONS)[-1], "recipe")  # last: older seeds keep their draws

    def test_the_slot_data_carries_the_recipe_switch(self):
        self.generate(seed=DEFAULT_SEED)
        self.assertFalse(self.world.fill_slot_data()["categories"]["recipe"])
        self.generate(seed=DEFAULT_SEED, recipe_checks=True)
        self.assertTrue(self.world.fill_slot_data()["categories"]["recipe"])

    def test_an_unknown_recipe_source_is_refused_and_a_known_one_is_not(self):
        self.generate(seed=DEFAULT_SEED)
        for sources, valid in ((["drop"], True), (["trainer", "vendor", "drop"], True), (["quest"], False)):
            with self.subTest(sources=sources):
                value = options.RecipeSources.from_any(sources)
                if valid:
                    value.verify(wow_world.WoWForeverWorld, "Player", None)
                else:
                    with self.assertRaisesRegex(Exception, "quest"):
                        value.verify(wow_world.WoWForeverWorld, "Player", None)

    def test_a_weight_outside_1_to_100_is_refused(self):
        for value in (0, 101):
            with self.subTest(value=value), self.assertRaisesRegex(Exception, "RecipeWeight"):
                self.generate(recipe_weight=value)

    def test_the_shipped_seed_holds_recipes_of_the_chosen_sources_only(self):
        self.generate(seed=DEFAULT_SEED, recipe_checks=True)
        data = load_game_data()
        specs = [spec for spec in self.world.location_specs if spec.kind is LocationKind.RECIPE]
        self.assertGreater(len(specs), 50)
        for spec in specs:
            recipe = data.recipes_by_id[spec.native]
            self.assertEqual(spec.address, ids.location_id(ids.LocCat.RECIPE, recipe.spell_id))
            self.assertEqual(spec.name, recipe.location_name)
            kinds = {source.source for source in self.world.recipe_sources_by_spell[recipe.spell_id]}
            self.assertTrue(kinds <= {"trainer", "vendor"}, recipe.name)
        self.assertEqual(self.world.fill_slot_data()["categories"]["recipe"], True)

    def test_a_world_with_every_recipe_source_is_beatable_with_all_items_and_not_without(self):
        self.generate(seed=DEFAULT_SEED, recipe_checks=True, recipe_sources=["trainer", "vendor", "drop"],
                      recipe_weight=100)
        self.assertBeatable(False)
        self.collect(self.multiworld.itempool)
        self.assertBeatable(True)

    def test_every_profession_mode_generates_a_beatable_world_with_recipe_checks(self):
        for mode, extra in (("solo", {}), ("team", {"team_size": 3}), ("all", {})):
            with self.subTest(mode=mode):
                self.generate(seed=11, profession_mode=mode, recipe_checks=True, recipe_weight=100,
                              recipe_sources=["trainer", "vendor", "drop"], **extra)
                self.collect(self.multiworld.itempool)
                self.assertBeatable(True)


class TestGenericTestsWithRecipeChecksOn(WorldTestBase):
    """Archipelago's generic fill and reachability tests, on a seed with every recipe source."""
    game = GAME
    options = {"faction": "alliance", "recipe_checks": True, "recipe_weight": 100,
               "recipe_sources": ["trainer", "vendor", "drop"]}


class TestGenericTestsWithRecipeChecksInASoloHordeSeed(WorldTestBase):
    game = GAME
    options = {"faction": "horde", "start_zone": "durotar", "profession_mode": "solo", "recipe_checks": True,
               "recipe_weight": 50, "recipe_sources": ["trainer", "vendor"], "goal": "level_and_professions",
               "goal_level": 40, "goal_profession_skill": 225}


# --- selection ------------------------------------------------------------------------------------------------------

class TestRecipeSelection(unittest.TestCase):
    def test_trainer_only_keeps_the_trainer_recipes_of_the_seeds_professions_up_to_the_top_skill(self):
        names = recipe_names(select(sources=("trainer",)))
        self.assertEqual(names, {name_of(s) for s in (90001, 90002, 90009, 90011)})
        self.assertNotIn(name_of(90010), names)  # Blacksmithing is not a profession of the seed

    def test_all_three_sources_add_vendor_and_drop_recipes_of_the_seeds_faction_and_zones(self):
        names = recipe_names(select(sources=("trainer", "vendor", "drop")))
        self.assertEqual(names, {name_of(s) for s in (90001, 90002, 90003, 90005, 90006, 90007, 90008, 90009, 90011)})

    def test_a_vendor_recipe_of_the_other_faction_is_absent(self):
        self.assertNotIn(name_of(90004), recipe_names(select()))
        horde = recipe_names(select(faction="horde"))
        self.assertIn(name_of(90004), horde)
        self.assertNotIn(name_of(90003), horde)
        self.assertNotIn(name_of(90005), horde)  # the alliance city vendor

    def test_the_default_sources_leave_the_drop_recipes_out_and_the_drop_option_adds_both_kinds(self):
        default = recipe_names(select(sources=("trainer", "vendor")))
        self.assertTrue({name_of(90006), name_of(90007)}.isdisjoint(default))
        drop_only = recipe_names(select(sources=("drop",)))
        self.assertEqual(drop_only, {name_of(90006), name_of(90007)})  # a zone drop and an instance drop

    def test_a_recipe_needs_a_source_whose_zone_is_in_the_seed(self):
        no_westfall = zone_ids(fixture_data()) - {1436}
        names = recipe_names(select(sources=("vendor",), zones=no_westfall))
        self.assertNotIn(name_of(90003), names)
        self.assertIn(name_of(90008), names)  # still has Duskwood
        self.assertIn(name_of(90005), names)  # a city vendor needs no zone
        neither = zone_ids(fixture_data()) - {1436, 1431}
        self.assertNotIn(name_of(90008), recipe_names(select(sources=("vendor",), zones=neither)))

    def test_an_instance_drop_needs_its_entrance_zone_and_a_goal_level_that_reaches_the_instance(self):
        drops = ("drop",)
        self.assertIn(name_of(90006), recipe_names(select(sources=drops)))
        no_dun_morogh = zone_ids(fixture_data()) - {1426}
        self.assertNotIn(name_of(90006), recipe_names(select(sources=drops, zones=no_dun_morogh)))
        self.assertNotIn(name_of(90006), recipe_names(select(sources=drops, goal_level=18)))  # level 19 instance
        self.assertIn(name_of(90006), recipe_names(select(sources=drops, goal_level=19)))

    def test_a_lower_goal_level_drops_the_recipes_above_the_top_skill(self):
        # goal level 20: tiers 1 and 2 only (trainer level 10 and material level 15), so the top skill is 150
        self.assertEqual(max(t.max_skill for t in locations.allowed_tiers(fixture_data(), 1, 20)), 150)
        names = recipe_names(select(sources=("trainer",), goal_level=20))
        self.assertEqual(names, {name_of(s) for s in (90001, 90002, 90009)})  # not the skill 290 recipe
        self.assertNotIn(name_of(90011), names)

    def test_a_character_that_already_has_the_skill_gets_no_recipe_at_or_below_it(self):
        names = recipe_names(select(sources=("trainer",), starting_skills={ALCHEMY: 140}))
        self.assertEqual(names, {name_of(90009), name_of(90011)})  # alchemy 20 and 140 are known by then

    def test_weight_100_keeps_everything_and_a_lower_weight_keeps_that_share_in_data_order(self):
        everything = [s.name for s in select(sources=("trainer", "vendor")) if s.kind is LocationKind.RECIPE]
        self.assertEqual(len(everything), 7)
        quarter = [s.name for s in select(sources=("trainer", "vendor"), weight=25, rng=random.Random(1))
                   if s.kind is LocationKind.RECIPE]
        self.assertEqual(len(quarter), 2)  # 7 * 25 / 100 rounded half up
        self.assertEqual(quarter, [name for name in everything if name in quarter])
        one = recipe_names(select(weight=1, rng=random.Random(1)))
        self.assertEqual(len(one), 1)

    def test_a_weight_below_100_needs_a_generator(self):
        with self.assertRaises(ValueError):
            select(weight=50)

    def test_recipes_are_not_selected_when_the_category_is_off(self):
        self.assertEqual(recipe_names(select(weights={"pvp": 100})), set())
        self.assertEqual(recipe_names(select(weights={})), set())

    def test_every_recipe_location_is_in_the_character_region_with_the_spell_id_as_its_native_id(self):
        for spec in select(sources=("trainer", "vendor", "drop")):
            if spec.kind is LocationKind.RECIPE:
                self.assertEqual(spec.region, locations.CHARACTER_REGION)
                self.assertEqual(spec.address, ids.location_id(ids.LocCat.RECIPE, spec.native))

    def test_the_static_location_table_holds_every_recipe_of_the_data(self):
        data = fixture_data()
        table = locations.build_location_name_to_id(data)
        self.assertEqual(table["Learn Alchemy: Journeyman Potion"], ids.BASE + 9 * ids.CATEGORY_SIZE + 90002)
        self.assertEqual(len(set(table.values())), len(table))
        shipped = locations.build_location_name_to_id(load_game_data())
        self.assertTrue(all(recipe.location_name in shipped for recipe in load_game_data().recipes))

    def test_eligible_sources_apply_the_same_filter_to_one_recipe(self):
        data = fixture_data()
        zones = zone_ids(data)
        both = locations.eligible_recipe_sources(data, 90008, 1, "alliance", zones, 60, frozenset({"vendor"}))
        self.assertEqual({source.ui_map_id for source in both}, {1436, 1431})
        self.assertEqual(locations.eligible_recipe_sources(data, 90008, 1, "alliance", zones, 60, frozenset()), ())
        self.assertEqual(locations.eligible_recipe_sources(data, 90008, 1, "horde", zones, 60,
                                                           frozenset({"vendor"})), ())
        self.assertEqual(locations.eligible_recipe_sources(data, 90008, 0, "alliance", zones, 60,
                                                           frozenset({"vendor"})), ())  # release 1 is not out yet


# --- rules ----------------------------------------------------------------------------------------------------------

class RecipeWorld(WorldTestBase):
    """A world on the recipe fixture: alliance, start zone Elwynn Forest, recipe checks on, every source kind."""
    game = GAME
    auto_construct = False
    options = {"faction": "alliance", "start_zone": "elwynn_forest", "professions": ["alchemy", "herbalism"],
               "recipe_checks": True, "recipe_weight": 100, "recipe_sources": ["trainer", "vendor", "drop"],
               "discovery_checks": False}

    def setUp(self) -> None:
        with mock.patch.object(wow_world, "load_game_data", return_value=fixture_data()):
            self.world_setup()

    def reachable(self, spell_id: int, *items: str) -> bool:
        state = CollectionState(self.multiworld)
        for item in items:
            state.collect(self.world.create_item(item))
        return state.can_reach(name_of(spell_id), "Location", self.player)


class TestRecipeRules(RecipeWorld):
    def test_every_fixture_recipe_of_the_seed_is_a_location(self):
        names = {location.name for location in self.multiworld.get_locations(self.player)}
        for spell_id in (90001, 90002, 90003, 90005, 90006, 90007, 90008, 90009, 90011):
            self.assertIn(name_of(spell_id), names)
        self.assertNotIn(name_of(90010), names)

    def test_a_trainer_recipe_needs_the_profession_tier_and_the_level_for_it(self):
        self.assertFalse(self.reachable(90001))
        self.assertTrue(self.reachable(90001, "Progressive Alchemy"))
        self.assertFalse(self.reachable(90001, "Progressive Herbalism"))  # another profession

    def test_a_skill_140_recipe_needs_the_second_tier_and_the_level_of_its_material_bracket(self):
        self.assertFalse(self.reachable(90002, "Progressive Alchemy"))
        self.assertFalse(self.reachable(90002, "Progressive Alchemy", "Progressive Alchemy"))  # level 15 needs a zone
        self.assertTrue(self.reachable(90002, "Progressive Alchemy", "Progressive Alchemy", "Zone: Westfall"))
        self.assertFalse(self.reachable(90002, "Progressive Alchemy", "Zone: Westfall"))  # tier 1 only

    def test_a_vendor_recipe_needs_its_zone_item(self):
        self.assertFalse(self.reachable(90003, "Progressive Alchemy"))
        self.assertFalse(self.reachable(90003, "Progressive Alchemy", "Zone: Dun Morogh"))
        self.assertTrue(self.reachable(90003, "Progressive Alchemy", "Zone: Westfall"))
        self.assertFalse(self.reachable(90003, "Zone: Westfall"))  # the profession tier is still needed

    def test_a_city_vendor_recipe_needs_no_zone(self):
        self.assertTrue(self.reachable(90005, "Progressive Alchemy"))

    def test_a_recipe_with_two_ways_needs_only_one_of_them(self):
        self.assertFalse(self.reachable(90008, "Progressive Alchemy"))
        self.assertTrue(self.reachable(90008, "Progressive Alchemy", "Zone: Westfall"))
        self.assertTrue(self.reachable(90008, "Progressive Alchemy", "Zone: Duskwood"))

    def test_a_drop_recipe_needs_the_zone_of_the_drop(self):
        self.assertFalse(self.reachable(90007, "Progressive Alchemy", "Progressive Alchemy"))
        self.assertTrue(self.reachable(90007, "Progressive Alchemy", "Zone: Westfall"))

    def test_an_instance_drop_needs_the_entrance_zone_and_the_level_of_the_instance(self):
        base = ("Progressive Alchemy",)
        self.assertFalse(self.reachable(90006, *base))
        self.assertFalse(self.reachable(90006, *base, "Zone: Dun Morogh"))  # level 19 needs Westfall's brackets
        self.assertFalse(self.reachable(90006, *base, "Zone: Westfall"))  # the entrance zone is missing
        self.assertTrue(self.reachable(90006, *base, "Zone: Dun Morogh", "Zone: Westfall"))

    def test_a_recipe_has_an_id_in_category_9_and_its_spell_id_as_native(self):
        location = self.multiworld.get_location(name_of(90002), self.player)
        self.assertEqual(ids.decode(location.address), (ids.LocCat.RECIPE, 90002))

    def test_the_world_is_beatable_with_every_item_and_not_without(self):
        self.assertBeatable(False)
        self.collect(self.multiworld.itempool)
        self.assertBeatable(True)

    def test_the_rules_know_the_sources_of_exactly_the_recipes_in_the_seed(self):
        recipes = {spec.native for spec in self.world.location_specs if spec.kind is LocationKind.RECIPE}
        self.assertIn(90001, recipes)
        self.assertEqual(set(self.world.recipe_sources_by_spell), recipes)


class TestRecipeRulesWithAStartingSkill(WorldTestBase):
    game = GAME
    auto_construct = False
    options = {"faction": "alliance", "start_zone": "elwynn_forest", "professions": ["alchemy"],
               "starting_skills": {"alchemy": 75}, "recipe_checks": True, "recipe_weight": 100,
               "discovery_checks": False}

    def setUp(self) -> None:
        with mock.patch.object(wow_world, "load_game_data", return_value=fixture_data()):
            self.world_setup()

    def test_recipes_the_character_can_already_have_are_no_checks(self):
        names = {location.name for location in self.multiworld.get_locations(self.player)}
        self.assertNotIn(name_of(90001), names)  # learned at 20
        self.assertNotIn(name_of(90005), names)  # a city vendor for skill 30
        self.assertIn(name_of(90002), names)  # 140


class TestRecipeNames(unittest.TestCase):
    def test_the_shipped_recipes_have_unique_names_ids_and_sources_in_a_seed_with_every_source(self):
        data = load_game_data()
        spells = [recipe.spell_id for recipe in data.recipes]
        self.assertEqual(len(spells), len(set(spells)))
        specs = locations.select_locations(
            1, "alliance", zone_ids(data), frozenset(p.skill_line_id for p in data.professions), 25, 25, data,
            {"recipe": 100}, goal_level=60, recipe_sources=frozenset({"trainer", "vendor", "drop"}))
        found = [spec for spec in specs if spec.kind is LocationKind.RECIPE]
        self.assertEqual(len({spec.name for spec in found}), len(found))
        self.assertEqual(len({spec.address for spec in found}), len(found))
        horde = locations.select_locations(
            1, "horde", zone_ids(data, "horde"), frozenset(p.skill_line_id for p in data.professions), 25, 25, data,
            {"recipe": 100}, goal_level=60, recipe_sources=frozenset({"trainer", "vendor", "drop"}))
        self.assertGreater(len([s for s in horde if s.kind is LocationKind.RECIPE]), 100)
