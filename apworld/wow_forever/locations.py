"""Location table and per-seed selection. Names and ids come from the CSV data (``data_loader``)."""
import random
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from enum import Enum
from typing import TypeVar

from BaseClasses import Location

from . import ids
from .data_loader import (
    MAX_GOAL_LEVEL,
    RECIPE_SOURCE_OPTION_KEYS,
    GameData,
    ProfessionTier,
    RecipeSource,
    level_location_name,
    load_game_data,
    profession_location_name,
    tier_logic_level,
)
from .items import GAME_NAME

CHARACTER_REGION = "Character"
GOAL_LOCATION_NAME = "Goal"
VICTORY_ITEM_NAME = "Victory"

_T = TypeVar("_T")


class LocationKind(Enum):
    QUEST = "quest"
    LEVEL = "level"
    PROFESSION_SKILL = "profession_skill"
    BOSS = "boss"
    DISCOVERY = "discovery"
    REPUTATION = "reputation"
    PVP = "pvp"
    RECIPE = "recipe"


@dataclass(frozen=True)
class LocationSpec:
    """One location of a seed: where it lives and what the rules need to know about it."""
    name: str
    address: int
    region: str
    kind: LocationKind
    quest_id: int = 0
    level: int = 0
    skill_line_id: int = 0
    skill: int = 0
    native: int = 0  # native id of the extra categories: encounter id, area id, faction*10+standing, pvp id, spell id


class WoWForeverLocation(Location):
    game = GAME_NAME


def max_tier_skill(data: GameData, content_release: int | None = None) -> int:
    """Highest skill reachable through tiers of releases up to ``content_release`` (all when None)."""
    return max((t.max_skill for t in data.profession_tiers if content_release is None or t.release <= content_release),
               default=0)


def build_location_name_to_id(data: GameData) -> dict[str, int]:
    """Every location name any seed can contain, over all releases, for the static world table."""
    table = {quest.location_name: ids.location_id(ids.LocCat.QUEST, quest.quest_id) for quest in data.quests}
    for level in range(2, MAX_GOAL_LEVEL + 1):
        table[level_location_name(level)] = ids.location_id(ids.LocCat.LEVEL, level)
    for profession in data.professions:
        for skill in range(1, max_tier_skill(data) + 1):
            native = ids.profession_skill_native(profession.skill_line_id, skill)
            table[profession_location_name(profession.name, skill)] = ids.location_id(
                ids.LocCat.PROFESSION_SKILL, native)
    for encounter in data.encounters:
        table[encounter.location_name] = ids.location_id(ids.LocCat.BOSS, encounter.encounter_id)
    for discovery in data.discoveries:
        table[discovery.location_name] = ids.location_id(ids.LocCat.AREA_DISCOVERY, discovery.area_id)
    for reputation in data.reputations:
        table[reputation.location_name] = ids.location_id(ids.LocCat.REPUTATION, reputation.native_id)
    for milestone in data.pvp_milestones:
        table[milestone.location_name] = ids.location_id(ids.LocCat.PVP, milestone.pvp_id)
    for recipe in data.recipes:
        table[recipe.location_name] = ids.location_id(ids.LocCat.RECIPE, recipe.spell_id)
    return table


def allowed_tiers(data: GameData, content_release: int, goal_level: int) -> tuple[ProfessionTier, ...]:
    """The profession tiers a seed can use: the longest prefix of the released tiers whose trainer level and
    material bracket both fit under ``goal_level``. It stops at the first tier that fails, because the addon maps
    "n tier items received" to "the first n tiers"."""
    allowed: list[ProfessionTier] = []
    for tier in sorted((t for t in data.profession_tiers if t.release <= content_release), key=lambda t: t.tier):
        level = tier_logic_level(data, tier)
        if level is None or level > goal_level:
            break
        allowed.append(tier)
    return tuple(allowed)


def milestone_levels(step: int, goal_level: int, starting_level: int = 1) -> list[int]:
    """Levels with a 'Reach Level' check: every ``step`` levels after 1, and the goal level always. Levels the
    character already has (``starting_level`` and below) are left out; the goal level must be above it."""
    levels = set(range(1 + step, goal_level + 1, step))
    levels.add(goal_level)
    return sorted(level for level in levels if level > starting_level)


def sample_by_weight(candidates: Sequence[_T], weight: int, rng: random.Random | None) -> list[_T]:
    """``weight`` percent of the candidates (rounded half up, at least one when there are any), in their original
    order. Weight 100 keeps everything and needs no ``rng``."""
    if weight >= 100 or not candidates:
        return list(candidates)
    if rng is None:
        raise ValueError(f"a random generator is needed to sample at weight {weight}")
    count = max(1, (len(candidates) * weight + 50) // 100)
    return [candidates[index] for index in sorted(rng.sample(range(len(candidates)), count))]


def eligible_recipe_sources(data: GameData, spell_id: int, content_release: int, faction: str,
                            allowed_zone_ids: frozenset[int], goal_level: int,
                            source_keys: frozenset[str]) -> tuple[RecipeSource, ...]:
    """The ways to learn a recipe that a seed with these settings allows: the source kind is in ``source_keys``, and
    the faction, release, zone (or instance, with its entrance zone and level) fit. The selection and the rule both
    use this, so a recipe is in a seed exactly when it can be learned there."""
    eligible = []
    for source in data.recipe_sources_by_spell.get(spell_id, ()):
        if (RECIPE_SOURCE_OPTION_KEYS[source.source] not in source_keys or source.release > content_release
                or source.faction not in (faction, "both")
                or (source.ui_map_id and source.ui_map_id not in allowed_zone_ids)):
            continue
        if source.instance_id:
            instance = data.instances_by_id[source.instance_id]
            if not (instance.release <= content_release and instance.faction in (faction, "both")
                    and instance.min_level <= goal_level and instance.entrance_ui_map_id in allowed_zone_ids):
                continue
        eligible.append(source)
    return tuple(eligible)


def _extra_category_specs(content_release: int, faction: str, allowed_zone_ids: frozenset[int],
                          data: GameData, goal_level: int, *, profession_ids: frozenset[int] = frozenset(),
                          recipe_sources: frozenset[str] = frozenset(), top_skill: int = 0,
                          starting_skills: Mapping[int, int] | None = None) -> dict[str, list[LocationSpec]]:
    """Every location of the extra categories this release, faction and zone set allows, in data order. Recipes
    are those of the seed's professions, learnable above the starting skill and up to ``top_skill``."""
    starting_skills = starting_skills or {}
    def usable(release: int) -> bool:
        return release <= content_release

    bosses = []
    for encounter in data.encounters:
        instance = data.instances_by_id[encounter.instance_id]
        if (usable(encounter.release) and usable(instance.release) and instance.faction in (faction, "both")
                and instance.min_level <= goal_level and instance.entrance_ui_map_id in allowed_zone_ids):
            bosses.append(LocationSpec(
                encounter.location_name, ids.location_id(ids.LocCat.BOSS, encounter.encounter_id),
                data.zones_by_id[instance.entrance_ui_map_id].name, LocationKind.BOSS, native=encounter.encounter_id))
    discoveries = [
        LocationSpec(discovery.location_name, ids.location_id(ids.LocCat.AREA_DISCOVERY, discovery.area_id),
                     data.zones_by_id[discovery.ui_map_id].name, LocationKind.DISCOVERY, native=discovery.area_id)
        for discovery in data.discoveries
        if usable(discovery.release) and discovery.ui_map_id in allowed_zone_ids]
    reputations = [
        LocationSpec(reputation.location_name, ids.location_id(ids.LocCat.REPUTATION, reputation.native_id),
                     CHARACTER_REGION, LocationKind.REPUTATION, native=reputation.native_id)
        for reputation in data.reputations
        if (usable(reputation.release) and reputation.faction_side in (faction, "both")
            and reputation.required_level <= goal_level
            and allowed_zone_ids.issuperset(reputation.required_ui_map_ids))]
    pvp = [
        LocationSpec(milestone.location_name, ids.location_id(ids.LocCat.PVP, milestone.pvp_id),
                     CHARACTER_REGION, LocationKind.PVP, native=milestone.pvp_id)
        for milestone in data.pvp_milestones if usable(milestone.release) and milestone.required_level <= goal_level]
    recipes = [
        LocationSpec(recipe.location_name, ids.location_id(ids.LocCat.RECIPE, recipe.spell_id), CHARACTER_REGION,
                     LocationKind.RECIPE, native=recipe.spell_id)
        for recipe in data.recipes
        if (recipe.skill_line_id in profession_ids and usable(recipe.release)
            and starting_skills.get(recipe.skill_line_id, 0) < recipe.learned_at <= top_skill
            and eligible_recipe_sources(data, recipe.spell_id, content_release, faction, allowed_zone_ids,
                                        goal_level, recipe_sources))]
    return {"boss": bosses, "discovery": discoveries, "reputation": reputations, "pvp": pvp, "recipe": recipes}


def select_locations(
    content_release: int,
    faction: str,
    allowed_zone_ids: frozenset[int],
    profession_ids: frozenset[int],
    level_step: int,
    profession_step: int,
    data: GameData | None = None,
    category_weights: Mapping[str, int] | None = None,
    rng: random.Random | None = None,
    quest_weight: int = 100,
    *,
    goal_level: int = MAX_GOAL_LEVEL,
    starting_level: int = 1,
    starting_skills: Mapping[int, int] | None = None,
    goal_skill_line_ids: frozenset[int] = frozenset(),
    goal_skill: int = 0,
    recipe_sources: frozenset[str] = frozenset(),
) -> list[LocationSpec]:
    """Locations of one seed (all filtered by release and faction), without the event location.

    ``quest_weight`` is the percentage of the eligible quests to include. ``category_weights`` holds the extra
    categories (boss, discovery, reputation, pvp, recipe) that are on, each with the percentage of its eligible
    locations to include. Sampling uses ``rng`` (quests first); absent categories add nothing. Nothing that needs a
    level above ``goal_level`` is included.

    A character that already has ``starting_level`` and ``starting_skills`` (skill line id -> skill) gets no
    level or skill checks it can never fire, and no quests below its level (it cannot turn those in again).
    The goal professions (``goal_skill_line_ids``) always get a check at ``goal_skill``, on or off the step.
    Recipe checks come from the source kinds in ``recipe_sources``."""
    data = data or load_game_data()
    starting_skills = starting_skills or {}
    quest_specs = [
        LocationSpec(quest.location_name, ids.location_id(ids.LocCat.QUEST, quest.quest_id),
                     data.zones_by_id[quest.zone_ui_map_id].name, LocationKind.QUEST, quest_id=quest.quest_id)
        for quest in data.quests
        if (quest.release <= content_release and quest.faction in (faction, "both")
            and starting_level <= quest.effective_level <= goal_level
            and allowed_zone_ids.issuperset(quest.effective_zones))]
    specs: list[LocationSpec] = sample_by_weight(quest_specs, quest_weight, rng)
    for level in milestone_levels(level_step, goal_level, starting_level):
        specs.append(LocationSpec(level_location_name(level), ids.location_id(ids.LocCat.LEVEL, level),
                                  CHARACTER_REGION, LocationKind.LEVEL, level=level))
    top_skill = max((t.max_skill for t in allowed_tiers(data, content_release, goal_level)), default=0)
    for profession in data.professions:
        if profession.skill_line_id not in profession_ids or profession.release > content_release:
            continue
        skills = set(range(profession_step, top_skill + 1, profession_step))
        if profession.skill_line_id in goal_skill_line_ids:
            skills.add(goal_skill)
        already_have = starting_skills.get(profession.skill_line_id, 0)
        for skill in sorted(skill for skill in skills if skill > already_have):
            native = ids.profession_skill_native(profession.skill_line_id, skill)
            specs.append(LocationSpec(
                profession_location_name(profession.name, skill),
                ids.location_id(ids.LocCat.PROFESSION_SKILL, native), CHARACTER_REGION,
                LocationKind.PROFESSION_SKILL, skill_line_id=profession.skill_line_id, skill=skill))
    if category_weights:
        eligible = _extra_category_specs(
            content_release, faction, allowed_zone_ids, data, goal_level, profession_ids=profession_ids,
            recipe_sources=recipe_sources, top_skill=top_skill, starting_skills=starting_skills)
        for category, candidates in eligible.items():
            if category in category_weights:
                specs.extend(sample_by_weight(candidates, category_weights[category], rng))
    return specs
