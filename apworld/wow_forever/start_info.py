"""Plain-text summary of a slot's faction, start zone, goal level and professions.

Pure and free of client imports, so the spoiler log (generation) and the client's /start share it. The five base
lines read only slot data keys that exist since v0.1.0; the goal, starting level and outleveled zone lines appear
only when the slot data has those (later) keys and they differ from the defaults.
"""
from collections.abc import Mapping
from typing import Any

from .data_loader import GameData
from .options import GOAL_LEVEL_AND_PROFESSIONS, GOAL_PROFESSIONS

UNKNOWN = "unknown"
NONE = "none"


def _zone_name(zone_id: Any, data: GameData) -> str:
    zone = data.zones_by_id.get(zone_id)
    return zone.name if zone else f"zone {zone_id}"


def _profession_names(skill_line_ids: Any, data: GameData, kind: str) -> str:
    names = []
    for skill_line_id in skill_line_ids:
        profession = data.professions_by_id.get(skill_line_id)
        if profession is None:  # an id this data does not know is shown rather than dropped
            if kind == "primary":
                names.append(f"profession {skill_line_id}")
        elif profession.kind == kind:
            names.append(profession.name)
    return ", ".join(names) or NONE


def start_info_lines(slot_data: Mapping[str, Any], data: GameData) -> list[str]:
    """The start info lines: five always (a missing slot data key shows as "unknown"), then the profession goal
    and the starting level when the seed has them."""
    faction = slot_data.get("faction")
    zone_id = slot_data.get("start_zone")
    goal = slot_data.get("goal_level")
    professions = slot_data.get("professions")
    primary = secondary = UNKNOWN
    if professions is not None:
        primary = _profession_names(professions, data, "primary")
        secondary = _profession_names(professions, data, "secondary")
    lines = [
        f"Faction: {str(faction).capitalize() if faction else UNKNOWN}",
        f"Start zone: {_zone_name(zone_id, data) if zone_id is not None else UNKNOWN}",
        f"Goal level: {goal if goal is not None else UNKNOWN}",
        f"Primary professions: {primary}",
        f"Secondary professions: {secondary}",
    ]
    goal_kind, goal_skill = slot_data.get("goal"), slot_data.get("goal_skill")
    if goal_kind == GOAL_PROFESSIONS:
        lines.append(f"Goal: professions at skill {goal_skill}")
    elif goal_kind == GOAL_LEVEL_AND_PROFESSIONS:
        lines.append(f"Goal: level {goal} and professions at skill {goal_skill}")
    starting_level = slot_data.get("starting_level")
    if isinstance(starting_level, int) and starting_level > 1:
        lines.append(f"Starting level: {starting_level}")
    level_zone = slot_data.get("level_zone")
    if isinstance(level_zone, int) and level_zone > 0:
        lines.append(f"Zone for your starting level: {_zone_name(level_zone, data)}")
    outleveled_zones = slot_data.get("outleveled_zones")
    if isinstance(outleveled_zones, list) and outleveled_zones:
        lines.append(f"Outleveled zones left out: {len(outleveled_zones)}")
    return lines
