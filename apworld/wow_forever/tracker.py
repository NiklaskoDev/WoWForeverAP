"""Universal Tracker (UT) support: rebuilding a slot's options from its slot data.

UT regenerates the world from an empty YAML (every option at its default) with another random seed, and hands the
slot data over as ``multiworld.re_gen_passthrough[game]``. Everything the logic reads must therefore come from the
slot data, and this module is the one place that knows the convention. See ``docs/plans/019-tracker-support.md``.
"""
from collections.abc import Mapping
from typing import Any

from Options import OptionError

from .data_loader import load_game_data
from .items import GAME_NAME
from .options import CATEGORY_OPTIONS, WoWForeverOptions, world_option_names

# Slot data key -> option, for seeds written before the "options" key existed and whose value needs no conversion.
LEGACY_SIMPLE_KEYS = {
    "faction": "faction",
    "start_zone": "start_zone",
    "content_release": "content_release",
    "goal_level": "goal_level",
    "goal": "goal",
    "goal_skill": "goal_profession_skill",
    "starting_level": "starting_level",
    "level_step": "level_milestone_step",
    "profession_step": "profession_milestone_step",
}
# Keys of the slot data's "economy" table -> option.
LEGACY_ECONOMY_KEYS = {
    "auctionHouse": "allow_auction_house",
    "trading": "allow_trading",
    "mail": "allow_mail",
    "sharedBanks": "allow_shared_banks",
    "mainBoosts": "allow_main_boosts",
    "carePackages": "care_packages",
    "carePackageGold": "care_package_gold",
    "carePackageStacks": "care_package_stacks",
}


def passthrough(multiworld: Any) -> Mapping[str, Any] | None:
    """The slot data UT passed for this game, or None in a normal generation."""
    slot_data = getattr(multiworld, "re_gen_passthrough", {}).get(GAME_NAME)
    if slot_data is not None and not isinstance(slot_data, Mapping):
        raise OptionError("Universal Tracker passed slot data that is not a table")
    return slot_data


def legacy_options(slot_data: Mapping[str, Any]) -> dict[str, Any]:
    """Options recovered from slot data written before it carried "options"; keys that are missing are skipped.

    Best effort: weights, the profession mode and the trap percentage are not in old slot data, and the logic does not
    need them (the resolved professions and every eligible location replace them), but ``recipe_sources`` falls back
    to its default."""
    options: dict[str, Any] = {name: slot_data[key] for key, name in LEGACY_SIMPLE_KEYS.items() if key in slot_data}
    economy = slot_data.get("economy")
    if isinstance(economy, Mapping):
        options.update({name: economy[key] for key, name in LEGACY_ECONOMY_KEYS.items() if key in economy})
    categories = slot_data.get("categories")
    if isinstance(categories, Mapping):
        options.update({CATEGORY_OPTIONS[key][0]: value for key, value in categories.items()
                        if key in CATEGORY_OPTIONS})
    by_line = load_game_data().professions_by_id
    # JSON turns the skill line ids of a table into strings on the way through the server.
    if "professions" in slot_data:
        options["professions"] = [by_line[int(line)].key for line in slot_data["professions"] if int(line) in by_line]
    if "starting_skills" in slot_data:
        options["starting_skills"] = {by_line[int(line)].key: skill
                                      for line, skill in slot_data["starting_skills"].items() if int(line) in by_line}
    return options


def restore_options(options: WoWForeverOptions, slot_data: Mapping[str, Any]) -> None:
    """Set every option the slot data knows to its value in the seed. Unknown names (a seed from a newer apworld) are
    ignored; a value an option rejects raises that option's own error."""
    stored = slot_data.get("options")
    values = stored if isinstance(stored, Mapping) else legacy_options(slot_data)
    known = set(world_option_names())
    for name, value in values.items():
        if name in known:
            setattr(options, name, type(getattr(options, name)).from_any(value))
