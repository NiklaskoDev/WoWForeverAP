import itertools
import json
import logging
import pkgutil
from collections.abc import Mapping
from typing import Any, ClassVar, TextIO

from BaseClasses import Tutorial
from Options import OptionError
from worlds.AutoWorld import WebWorld, World
from worlds.LauncherComponents import Component, Type, components, launch

from . import items, locations, regions, rules, tracker
from .data_loader import (
    GameData,
    Profession,
    ProfessionMaterial,
    ProfessionTier,
    RecipeSource,
    Zone,
    load_game_data,
)
from .descriptions import build_item_descriptions
from .items import CARE_PACKAGE_ITEM_NAME, FILLER_ITEM_NAME, GAME_NAME, ITEM_NAME_TO_ID, ITEM_TABLE, WoWForeverItem
from .locations import LocationSpec, build_location_name_to_id
from .options import (
    RANDOM_START_ZONE,
    WoWForeverOptions,
    category_switches,
    category_weights,
    goal_includes_professions,
    primary_limit,
    world_option_names,
)
from .settings import WoWForeverSettings
from .start_info import start_info_lines

SLOT_DATA_SCHEMA = 1
EARLY_ZONE_LEVEL = 11  # the early zone must be able to carry a character past the start zone's range
WORLD_VERSION_FALLBACK = "0.0.0"
LOGGER = logging.getLogger(__name__)


def run_client(*args: str) -> None:
    # Imported lazily: the client module pulls in the GUI stack, which generation must not need.
    from .client.wow_client import launch_client

    launch(launch_client, name="World of Warcraft Forever Client", args=args)


components.append(Component("World of Warcraft Forever Client", func=run_client, game_name=GAME_NAME,
                            component_type=Type.CLIENT))


class WoWForeverWeb(WebWorld):
    theme = "grassFlowers"
    setup_en = Tutorial(
        "Multiworld Setup Guide",
        "Set up World of Warcraft: Forever with the Archipelago client and the WoWForeverAP addon.",
        "English",
        "setup_en.md",
        "setup/en",
        ["WoWForeverAP contributors"],
    )
    tutorials = [setup_en]
    item_descriptions = build_item_descriptions(load_game_data())


class WoWForeverWorld(World):
    """
    World of Warcraft: Forever as an honor-system multiworld. Zones and profession tiers are the items;
    quest turn-ins, character levels and profession skill milestones are the checks, plus optional dungeon bosses,
    map-area discoveries, reputation standings, PvP milestones and learned recipes. Optional trap items turn some
    filler into honor-system prompts. Reach the goal level to win.
    """

    game = GAME_NAME
    web = WoWForeverWeb()
    options_dataclass = WoWForeverOptions
    options: WoWForeverOptions
    settings_key = "wow_forever_options"
    settings: ClassVar[WoWForeverSettings]
    ut_can_gen_without_yaml = True  # Universal Tracker regenerates from slot data alone, see interpret_slot_data

    item_name_to_id = ITEM_NAME_TO_ID
    location_name_to_id = build_location_name_to_id(load_game_data())

    data: GameData
    tracker_slot_data: Mapping[str, Any] | None
    content_release: int
    goal_level: int
    goal_kind: str
    goal_skill: int
    goal_skill_line_ids: frozenset[int]
    goal_location_ids: tuple[int, ...]
    starting_level: int
    starting_skills: dict[int, int]
    precollected_tiers: dict[int, int]
    faction: str
    allowed_zones: tuple[Zone, ...]
    start_zone: Zone
    level_zone: Zone | None
    outleveled_zones: tuple[Zone, ...]
    selected_professions: tuple[Profession, ...]
    selected_skill_line_ids: frozenset[int]
    material_sources: dict[tuple[int, int], tuple[ProfessionMaterial, ...]]
    care_package_count: int
    allowed_tiers: tuple[ProfessionTier, ...]
    bracket_zone_ids: dict[int, tuple[int, ...]]
    location_specs: list[LocationSpec]
    recipe_sources_by_spell: dict[int, tuple[RecipeSource, ...]]

    @staticmethod
    def interpret_slot_data(slot_data: dict[str, Any]) -> dict[str, Any]:
        """Universal Tracker hook: a truthy result makes it regenerate this world, passing the result back as
        ``multiworld.re_gen_passthrough``. The slot data holds everything the regeneration needs."""
        return slot_data

    def generate_early(self) -> None:
        # Set first: Universal Tracker regenerates from an empty YAML and another seed, so the options come from the
        # slot data and every random draw below that the logic depends on is replaced by a value of the slot data.
        self.tracker_slot_data = tracker.passthrough(self.multiworld)
        if self.tracker_slot_data is not None:
            tracker.restore_options(self.options, self.tracker_slot_data)
        self.data = load_game_data()
        self.content_release = self.options.content_release.value
        self.goal_level = self.options.goal_level.value
        self.faction = self.options.faction.current_key
        self.allowed_zones = tuple(
            zone for zone in self.data.zones
            if zone.release <= self.content_release and zone.faction in (self.faction, "both")
            and zone.min_level <= self.goal_level)
        self.start_zone = self._resolve_start_zone()
        self.allowed_tiers = locations.allowed_tiers(self.data, self.content_release, self.goal_level)
        self.material_sources = rules.compute_material_sources(self.data, self.content_release)
        self.selected_professions = self._select_professions()
        self.selected_skill_line_ids = frozenset(profession.skill_line_id for profession in self.selected_professions)
        self._check_self_found_materials()
        self._set_goal_and_start()
        self.level_zone = self._pick_level_zone()
        self.outleveled_zones = self._outleveled_zones()
        self.allowed_zones = tuple(zone for zone in self.allowed_zones if zone not in self.outleveled_zones)
        self.bracket_zone_ids = rules.compute_bracket_zone_ids(self.allowed_zones, self.goal_level)
        self.location_specs = locations.select_locations(
            self.content_release, self.faction, frozenset(zone.ui_map_id for zone in self.allowed_zones),
            frozenset(profession.skill_line_id for profession in self.selected_professions),
            self.options.level_milestone_step.value, self.options.profession_milestone_step.value, self.data,
            self._category_weights(), self.random, self._quest_weight(),
            goal_level=self.goal_level, starting_level=self.starting_level, starting_skills=self.starting_skills,
            goal_skill_line_ids=self.goal_skill_line_ids, goal_skill=self.goal_skill,
            recipe_sources=frozenset(self.options.recipe_sources.value))
        self.recipe_sources_by_spell = self._recipe_sources_by_spell()
        self.goal_location_ids = self._goal_location_ids()

    def _quest_weight(self) -> int:
        # Under Universal Tracker every eligible location exists (weight 100): its seed would sample others, and it
        # shows only the locations the server has.
        return 100 if self.tracker_slot_data is not None else self.options.quest_weight.value

    def _category_weights(self) -> dict[str, int]:
        weights = category_weights(self.options)
        return {key: 100 for key in weights} if self.tracker_slot_data is not None else weights

    def _recipe_sources_by_spell(self) -> dict[int, tuple[RecipeSource, ...]]:
        """The ways to learn every recipe of the seed (what selected it), for the access rules."""
        allowed_zone_ids = frozenset(zone.ui_map_id for zone in self.allowed_zones)
        source_keys = frozenset(self.options.recipe_sources.value)
        return {
            spec.native: locations.eligible_recipe_sources(
                self.data, spec.native, self.content_release, self.faction, allowed_zone_ids, self.goal_level,
                source_keys)
            for spec in self.location_specs if spec.kind is locations.LocationKind.RECIPE}

    def _set_goal_and_start(self) -> None:
        """Goal kind, goal professions and what the linked character already has; invalid combinations are
        OptionErrors. Draws no random numbers, so default seeds stay what they were."""
        self.goal_kind = self.options.goal.current_key
        self.goal_skill = self.options.goal_profession_skill.value
        self.starting_level = self.options.starting_level.value
        if self.starting_level >= self.goal_level:
            raise OptionError(f"{self.player_name}: starting_level {self.starting_level} is not below goal_level "
                              f"{self.goal_level}, so there would be nothing left to do")
        top_skill = max((tier.max_skill for tier in self.allowed_tiers), default=0)
        self.starting_skills = self._starting_skills(top_skill)
        # The tier a skill sits in is already trained, so its Progressive items (and those below) start collected.
        self.precollected_tiers = {line: rules.tier_for(self, skill).tier
                                   for line, skill in self.starting_skills.items()}
        self.goal_skill_line_ids = frozenset()
        if goal_includes_professions(self.goal_kind):
            self.goal_skill_line_ids = self._goal_professions(top_skill)

    def _pick_level_zone(self) -> Zone | None:
        """A zone for the character's next level, unlocked at the start, when the start zone stops below it.

        Start zones end at level 10-12, so a character above that has nothing left to do there (its quests and
        level checks are left out) and the first level check would need a locked zone. The zone must cover the
        level after ``starting_level`` and the bracket the logic needs first, or it would open nothing in logic.
        Draws one random number, and only when the start zone does not reach the next level."""
        if self.starting_level < self.start_zone.max_level:
            return None
        if self.tracker_slot_data is not None:
            level_zone_id = self.tracker_slot_data.get("level_zone", 0)
            return self.data.zones_by_id[level_zone_id] if level_zone_id else None
        next_level = self.starting_level + 1
        bracket = rules.first_open_bracket(self.starting_level)
        candidates = [
            zone for zone in self.allowed_zones
            if not zone.is_start and zone.min_level <= next_level <= zone.max_level
            and any(z.min_level <= bracket <= z.max_level for z in (zone, self.start_zone))]
        if not candidates:
            raise OptionError(
                f"{self.player_name}: starting_level {self.starting_level} is above the start zone "
                f"{self.start_zone.name}, and no zone for level {next_level} is open to faction {self.faction} in "
                "this content_release. Lower starting_level")
        return self.random.choice(sorted(candidates, key=lambda zone: zone.ui_map_id))

    def _outleveled_zones(self) -> tuple[Zone, ...]:
        """Zones the character has outgrown, which exclude_outleveled_zones leaves out of the seed.

        The start zone stays (it is precollected and the logic's brackets lean on it). The level zone cannot be
        outleveled, since it covers the level after ``starting_level``. Draws no random numbers."""
        if not self.options.exclude_outleveled_zones:
            return ()
        outleveled = tuple(zone for zone in self.allowed_zones
                           if zone.max_level < self.starting_level and zone != self.start_zone)
        if self.level_zone in outleveled:
            raise RuntimeError(f"{self.player_name}: the level zone {self.level_zone.name} is outleveled, "
                               "which would leave the starting level without a zone")
        return outleveled

    def _starting_skills(self, top_skill: int) -> dict[int, int]:
        skills: dict[int, int] = {}
        for key, skill in self.options.starting_skills.value.items():
            profession = next((p for p in self.selected_professions if p.key == key), None)
            if profession is None:
                LOGGER.warning(f"{self.player_name}: starting_skills {key} ignored, not a selected profession")
                continue
            if skill > top_skill:
                raise OptionError(
                    f"{self.player_name}: starting_skills {key} {skill} is above {top_skill}, the highest skill "
                    "goal_level and content_release allow")
            if skill > 0:
                skills[profession.skill_line_id] = skill
        return skills

    def _goal_professions(self, top_skill: int) -> frozenset[int]:
        """The professions that must reach goal_profession_skill: the selected primaries."""
        if self.goal_skill > top_skill:
            raise OptionError(
                f"{self.player_name}: goal_profession_skill {self.goal_skill} is above {top_skill}, the highest "
                f"skill goal_level {self.goal_level} and content_release allow. Lower it or raise goal_level")
        primaries = frozenset(p.skill_line_id for p in self.selected_professions if p.kind == "primary")
        if not primaries:
            raise OptionError(f"{self.player_name}: the goal is professions, but no primary profession is selected "
                              "in professions")
        started = sorted(self.data.professions_by_id[line].name for line in primaries
                         if self.starting_skills.get(line, 0) >= self.goal_skill)
        if started:
            raise OptionError(f"{self.player_name}: starting_skills of {', '.join(started)} already reach "
                              f"goal_profession_skill {self.goal_skill}")
        return primaries

    def _goal_location_ids(self) -> tuple[int, ...]:
        return tuple(sorted(
            spec.address for spec in self.location_specs
            if spec.kind is locations.LocationKind.PROFESSION_SKILL and spec.skill == self.goal_skill
            and spec.skill_line_id in self.goal_skill_line_ids))

    def _select_professions(self) -> tuple[Profession, ...]:
        """The professions of the seed: those listed in Professions, cut down to the mode's primary limit."""
        if self.tracker_slot_data is not None:
            chosen = {int(line) for line in self.tracker_slot_data["professions"]}
            return tuple(profession for profession in self.data.professions if profession.skill_line_id in chosen)
        candidates = tuple(
            profession for profession in self.data.professions
            if profession.key in self.options.professions.value and profession.release <= self.content_release)
        limit = primary_limit(self.options)
        primaries = [profession for profession in candidates if profession.kind == "primary"]
        if limit is None or len(primaries) <= limit:
            return candidates  # no random draw here: seeds of the default mode must stay what they were
        secondaries = [profession for profession in candidates if profession.kind != "primary"]
        combos = list(itertools.combinations(primaries, limit))
        self.random.shuffle(combos)
        market = rules.has_market_access(self)
        for combo in combos:
            chosen = (*combo, *secondaries)
            if market or not rules.missing_gatherers(chosen, self.material_sources, self.data):
                return tuple(profession for profession in candidates if profession in chosen)
        raise OptionError(
            f"{self.player_name}: no {limit} primary professions out of professions can get their own materials "
            "with the Auction House, trading, mail and shared banks all off. Add gathering professions or turn "
            "one of those options on")

    def _check_self_found_materials(self) -> None:
        missing = rules.unreachable_material_sources(self)
        if not missing:
            return
        needs = "; ".join(f"{profession.name} needs {', '.join(gatherer.name for gatherer in gatherers)}"
                          for profession, gatherers in missing.items())
        raise OptionError(
            f"{self.player_name}: {needs}. Those gathering professions are not in professions, and the Auction "
            "House, trading, mail and shared banks are all off, so the materials could not be obtained. "
            "Select them or turn one of those options on")

    def _resolve_start_zone(self) -> Zone:
        start_zones = [zone for zone in self.allowed_zones if zone.is_start]
        if self.tracker_slot_data is not None:
            return self.data.zones_by_id[self.tracker_slot_data["start_zone"]]
        chosen = self.options.start_zone.value
        if chosen == RANDOM_START_ZONE:
            if not start_zones:
                raise OptionError(f"{self.player_name}: no start zone exists for faction {self.faction} "
                                  "in this content_release and below the goal level")
            return self.random.choice(sorted(start_zones, key=lambda zone: zone.ui_map_id))
        zone = self.data.zones_by_id[chosen]
        if zone.faction not in (self.faction, "both"):
            raise OptionError(f"{self.player_name}: start zone {zone.name} is a {zone.faction} zone, "
                              f"but the faction is {self.faction}")
        if zone.release > self.content_release:
            raise OptionError(f"{self.player_name}: start zone {zone.name} is not part of the chosen content_release")
        if zone.min_level > self.goal_level:
            raise OptionError(f"{self.player_name}: start zone {zone.name} starts above the goal level "
                              f"{self.goal_level}")
        return zone

    def create_regions(self) -> None:
        regions.create_regions(self)

    def create_item(self, name: str) -> WoWForeverItem:
        item_id, classification = ITEM_TABLE[name]
        return WoWForeverItem(name, classification, item_id, self.player)

    def create_items(self) -> None:
        location_count = len(self.multiworld.get_unfilled_locations(self.player))
        pool = items.build_pool(self, location_count)
        self.care_package_count = sum(1 for item in pool if item.name == CARE_PACKAGE_ITEM_NAME)
        if self.tracker_slot_data is not None:
            # More locations exist here than in the seed, so the pool would hold more care packages than it did.
            self.care_package_count = self.tracker_slot_data.get("economy", {}).get(
                "carePackages", self.care_package_count)
        self.multiworld.itempool += pool
        self.multiworld.push_precollected(self.create_item(self.start_zone.item_name))
        if self.level_zone is not None:
            self.multiworld.push_precollected(self.create_item(self.level_zone.item_name))
        for skill_line_id, tier_count in self.precollected_tiers.items():
            for _ in range(tier_count):
                self.multiworld.push_precollected(self.create_item(self.data.professions_by_id[skill_line_id].item_name))
        early_zone = self._pick_early_zone()
        if early_zone is not None:
            self.multiworld.early_items[self.player][early_zone.item_name] = 1

    def _pick_early_zone(self) -> Zone | None:
        level = max(EARLY_ZONE_LEVEL, self.starting_level + 1)
        candidates = sorted(
            (zone for zone in self.allowed_zones
             if zone not in (self.start_zone, self.level_zone) and zone.min_level <= level <= zone.max_level),
            key=lambda zone: zone.ui_map_id)
        return self.random.choice(candidates) if candidates else None

    def set_rules(self) -> None:
        rules.set_rules(self)

    def get_filler_item_name(self) -> str:
        return FILLER_ITEM_NAME

    def fill_slot_data(self) -> dict[str, Any]:
        return {
            "schema": SLOT_DATA_SCHEMA,
            "world_version": self._world_version(),
            "faction": self.faction,
            "start_zone": self.start_zone.ui_map_id,
            "content_release": self.content_release,
            "goal_level": self.goal_level,
            "goal": self.goal_kind,
            "goal_skill": self.goal_skill,
            "goal_locations": list(self.goal_location_ids),
            "starting_level": self.starting_level,
            "starting_skills": dict(self.starting_skills),
            "level_zone": self.level_zone.ui_map_id if self.level_zone else 0,
            "outleveled_zones": sorted(zone.ui_map_id for zone in self.outleveled_zones),
            "professions": [profession.skill_line_id for profession in self.selected_professions],
            "level_step": self.options.level_milestone_step.value,
            "profession_step": self.options.profession_milestone_step.value,
            "economy": {
                "auctionHouse": bool(self.options.allow_auction_house),
                "trading": bool(self.options.allow_trading),
                "mail": bool(self.options.allow_mail),
                "sharedBanks": bool(self.options.allow_shared_banks),
                "mainBoosts": bool(self.options.allow_main_boosts),
                "carePackages": self.care_package_count,
                "carePackageGold": self.options.care_package_gold.value,
                "carePackageStacks": self.options.care_package_stacks.value,
            },
            "categories": category_switches(self.options),
            "options": self.options.as_dict(*world_option_names()),
        }

    def write_spoiler_header(self, spoiler_handle: TextIO) -> None:
        for line in start_info_lines(self.fill_slot_data(), self.data):
            spoiler_handle.write(f"{self.player_name}: {line}\n")

    @classmethod
    def _world_version(cls) -> str:
        raw = pkgutil.get_data(__name__, "archipelago.json")
        return json.loads(raw)["world_version"] if raw else WORLD_VERSION_FALLBACK
