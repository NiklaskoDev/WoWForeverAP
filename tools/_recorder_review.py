"""Turns merged recorder data into rows in the shipped CSV schemas (the review files) and writes them.

``build_rows`` is the single place where the recording is interpreted; the evidence files and the comparison
report read its result, so all three agree. Nothing here changes the apworld data. See docs/plans/027.
"""
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from _csvout import QUEST_COLUMNS, RECIPE_COLUMNS, RECIPE_SOURCE_COLUMNS
from _recorder import ENGLISH, ZONE_MAP_TYPE, Merged, id_map, is_number, zone_of
from _recorder_csv import write_safe_csv
from import_att import HIGH_QUANTILE, LEVEL_SAMPLE_MIN, LOW_QUANTILE, nearest_rank

FIRST_RELEASE = 1
SIDES = {"alliance": "alliance", "horde": "horde"}
ZONE_COLUMNS = ("ui_map_id", "name", "min_level", "max_level", "faction", "is_start", "release")
ENCOUNTER_COLUMNS = ("encounter_id", "name", "instance_id", "release")
DISCOVERY_COLUMNS = ("area_id", "name", "ui_map_id", "release")
INSTANCE_COLUMNS = ("instance_id", "name", "kind", "entrance_ui_map_id", "min_level", "group_size", "faction",
                    "release")
PROFESSION_COLUMNS = ("skill_line_id", "key", "name", "kind", "release")
REVIEW_NOTE = ("REVIEW FILE written by tools/import_capture.py: check every row against the game before copying it. "
               "A leading ' in front of =, +, - or @ was added for spreadsheets: remove it before a row is copied "
               "into the shipped data.")
NOTES = {
    "zones.csv": "faction comes from the zone's PvP status seen by the recording characters (both when unknown); "
                 "levels from the game's map levels, else from the levels of mobs seen; release is 1.",
    "quests.csv": "zone is the map of the giver, else of the start, else of the turn-in; req_level is the lowest "
                  "level the quest was offered at, else the level it was turned in at; faction is a guess when "
                  "characters of one side only saw the quest (both sides = both); prerequisites are not known "
                  "(see evidence_quests.csv); release is 1.",
    "encounters.csv": "only encounters that ended in a kill; instance_id is the map id of the instance the "
                      "character was in (empty when the game did not report it); release is 1.",
    "discoveries.csv": "ui_map_id is the lowest zone among the maps the area was explored on; release is 1.",
    "instances.csv": "entrance is the lowest zone map the dungeon finder or the player was seen entering from; "
                     "min_level comes from the dungeon finder; faction is both; release is 1.",
    "professions.csv": "key is empty; kind is primary when the game calls the line a primary profession.",
    "recipes.csv": "only recipes whose spell is known (shipped or seen in the recipe window); "
                   "learned_at is the trainer's required skill, else the lowest skill the recipe was learned at.",
    "recipe_sources.csv": "trainer rows have map 0; vendor rows the vendor's zone (0 in a city); drop rows the zone "
                          "of each drop map; instance_drop rows the instance; faction is a guess when characters "
                          "of one side only saw the source (one side only = that side); release is 1.",
}


@dataclass
class Rows:
    """Every row the review files hold, keyed by their id; also what the evidence files and the report read."""
    zones: dict[int, dict] = field(default_factory=dict)
    quests: dict[int, dict] = field(default_factory=dict)
    encounters: dict[int, dict] = field(default_factory=dict)
    discoveries: dict[int, dict] = field(default_factory=dict)
    instances: dict[int, dict] = field(default_factory=dict)
    professions: dict[int, dict] = field(default_factory=dict)
    recipes: dict[int, dict] = field(default_factory=dict)
    recipe_sources: dict[tuple, dict] = field(default_factory=dict)
    service_spells: dict[str, int | None] = field(default_factory=dict)
    item_spells: dict[int, int | None] = field(default_factory=dict)
    unresolved: int = 0


def side_of(members: Any) -> str:
    """alliance or horde when exactly one faction is in the set, else both (also for a set that is empty)."""
    sides = {SIDES[str(member).lower()] for member in id_map(members) if str(member).lower() in SIDES}
    return next(iter(sides)) if len(sides) == 1 else "both"


def _zones_of(merged: Merged, maps: Any) -> list[int]:
    return sorted({zone for map_id in id_map(maps) if (zone := zone_of(merged, map_id)) is not None})


class KnownRecipes(dict):
    """Spell id -> English recipe name. ``by_name`` maps a name back to its spell, None for a name that two recipes
    share (it would resolve to the wrong one)."""

    @property
    def by_name(self) -> dict[str, int | None]:
        if "_by_name" not in self.__dict__:
            names: dict[str, int | None] = {}
            for spell, name in self.items():
                names[name] = None if name in names else spell
            self.__dict__["_by_name"] = names
        return self.__dict__["_by_name"]


def known_recipes(merged: Merged, game_data: Any) -> KnownRecipes:
    """Spell id -> English recipe name, from the shipped recipes and the recipes the recorder saw in English."""
    known = KnownRecipes((recipe.spell_id, recipe.name) for recipe in game_data.recipes)
    for spell, record in merged.table("recipes").items():
        if record.get("name"):
            known.setdefault(spell, record["name"])
    return known


def resolve_service(key: str, service: dict, known: KnownRecipes) -> int | None:
    """The recipe spell of a trainer service: its spell when that is a known recipe, else its English name."""
    spell = service.get("spell")
    if spell in known:
        return spell
    name = str(key).split("|", 1)[0]
    return known.by_name.get(name) if ENGLISH in service.get("locales", ()) else None


def resolve_item(item: dict, known: KnownRecipes) -> int | None:
    """The recipe spell an item teaches: ``taught``, then ``spell`` (each only when a known recipe), else the
    English item name after its first ': ' ('Pattern: X'). A spell shared by many items is not a known recipe."""
    for spell in (item.get("taught"), item.get("spell")):
        if spell in known:
            return spell
    name = item.get("name") or ""
    if ": " in name:
        return known.by_name.get(name.split(": ", 1)[1])
    return None


# zones -----------------------------------------------------------------------------------------------------------

def zone_faction(pvp: dict) -> tuple[str, bool]:
    """(faction, whether the PvP status was seen). Friendly to one side and hostile to the other gives that side."""
    status = {side: str(kind) for faction, kind in pvp.items() if (side := SIDES.get(str(faction).lower()))}
    if not status or "contested" in status.values():
        return "both", bool(status)
    for side, kind in status.items():
        other = "horde" if side == "alliance" else "alliance"
        if kind == "friendly" and status.get(other, "hostile") == "hostile":
            return side, True
        if kind == "hostile" and status.get(other, "friendly") == "friendly":
            return other, True
    return "both", True


def mob_levels_of(record: dict) -> list[int]:
    """The levels of the mobs seen in a zone, ascending, one entry per sighting."""
    levels: list[int] = []
    for level, count in sorted(id_map(record.get("mobLevels")).items()):
        if is_number(level) and is_number(count) and count > 0:
            levels.extend([int(level)] * int(count))
    return levels


def level_range(record: dict) -> tuple[int | None, int | None, str]:
    """(min, max, where they come from): the game's map levels, else mob percentiles, else nothing."""
    low, high = record.get("min"), record.get("max")
    if is_number(low) and is_number(high) and low > 0 and high > 0:
        return int(low), int(high), "map"
    levels = mob_levels_of(record)
    if len(levels) >= LEVEL_SAMPLE_MIN:
        return nearest_rank(levels, LOW_QUANTILE), nearest_rank(levels, HIGH_QUANTILE), "mobs"
    return None, None, ""


def _zone_rows(merged: Merged) -> dict[int, dict]:
    rows = {}
    for map_id, record in merged.table("maps").items():
        if record.get("type") != ZONE_MAP_TYPE or record.get("city") is True:
            continue
        low, high, source = level_range(record)
        faction, seen = zone_faction(record.get("pvp", {}))
        rows[map_id] = {"ui_map_id": map_id, "name": record.get("name", ""), "min_level": low, "max_level": high,
                        "faction": faction, "faction_seen": seen, "is_start": 1 if record.get("starts") else 0,
                        "release": FIRST_RELEASE, "level_source": source}
    return rows


# quests ----------------------------------------------------------------------------------------------------------

def _quest_rows(merged: Merged) -> dict[int, dict]:
    rows = {}
    for quest_id, record in merged.table("quests").items():
        zone = next((z for key in ("giverMap", "startMap", "turnInMap")
                     if is_number(record.get(key)) and (z := zone_of(merged, record[key])) is not None), None)
        # the report compares the zone of the giver or the start only: where a quest ends proves nothing
        offer_zone = next((z for key in ("giverMap", "startMap")
                           if is_number(record.get(key)) and (z := zone_of(merged, record[key])) is not None), None)
        others = set(_zones_of(merged, record.get("progressMaps")))
        if is_number(record.get("turnInMap")) and (turn_in := zone_of(merged, record["turnInMap"])) is not None:
            others.add(turn_in)
        offered = record.get("minOffered")
        rows[quest_id] = {
            "quest_id": quest_id, "name": record.get("title", ""), "zone_ui_map_id": zone,
            "offer_zone": offer_zone, "req_level": offered if is_number(offered) else record.get("minTurnedIn"),
            "faction": side_of(record.get("factions")), "faction_seen": bool(record.get("factions")),
            "min_offered": offered if is_number(offered) else None, "local_name": bool(record.get("name_local")),
            "release": FIRST_RELEASE,
            "prereq_quest_ids": "",
            "extra_zone_ids": sorted(others - {zone}), "name_suffix": ""}
    return rows


# encounters, discoveries ----------------------------------------------------------------------------------------

def _encounter_rows(merged: Merged) -> dict[int, dict]:
    rows = {}
    for encounter_id, record in merged.table("encounters").items():
        killed = any(entry["kills"] > 0 for entry in record.get("difficulties", {}).values())
        if killed or (is_number(record.get("bossKills")) and record["bossKills"] > 0):
            rows[encounter_id] = {"encounter_id": encounter_id, "name": record.get("name", ""),
                                  "instance_id": record.get("instance"), "release": FIRST_RELEASE}
    return rows


def _discovery_rows(merged: Merged) -> dict[int, dict]:
    rows = {}
    for area_id, record in merged.table("areas").items():
        zones = _zones_of(merged, record.get("maps"))
        rows[area_id] = {"area_id": area_id, "name": record.get("name", ""),
                         "ui_map_id": zones[0] if zones else None, "zones": zones, "release": FIRST_RELEASE}
    return rows


# instances -------------------------------------------------------------------------------------------------------

def _entrance_zone(merged: Merged, journal_ids: set[int], observed: Any) -> int | None:
    zones = [zone for map_id, record in merged.table("maps").items()
             if journal_ids & set(id_map(record.get("entrances")))
             and (zone := zone_of(merged, map_id)) is not None]
    return min(zones) if zones else (min(_zones_of(merged, observed), default=None))


def _instance_rows(merged: Merged) -> dict[int, dict]:
    found: dict[int, dict] = {}
    for instance_id, record in merged.table("instances").items():
        if record.get("type") in ("pvp", "arena"):
            continue
        found[instance_id] = {"name": record.get("name", ""), "raid": record.get("type") == "raid",
                              "journal": {record["journal"]} if is_number(record.get("journal")) else set(),
                              "group": record.get("maxPlayers"), "observed": record.get("entrances", {})}
    for jid, record in merged.table("journalInstances").items():
        entry = found.setdefault(record["instance"], {"name": "", "raid": False, "journal": set(), "group": None,
                                                      "observed": {}}) \
            if is_number(record.get("instance")) else None
        if entry is not None:
            entry["name"] = entry["name"] or record.get("name", "")
            entry["raid"] = entry["raid"] or record.get("raid") is True
            entry["journal"].add(jid)
    activities = list(merged.table("lfgActivities").values())
    rows = {}
    for instance_id, entry in sorted(found.items()):
        levels = [a["minLevel"] for a in activities if a.get("map") == instance_id and is_number(a.get("minLevel"))
                  and a["minLevel"] > 0]
        sizes = [a["maxPlayers"] for a in activities if a.get("map") == instance_id
                 and is_number(a.get("maxPlayers"))]
        rows[instance_id] = {
            "instance_id": instance_id, "name": entry["name"], "kind": "raid" if entry["raid"] else "dungeon",
            "entrance_ui_map_id": _entrance_zone(merged, entry["journal"], entry["observed"]),
            "min_level": min(levels) if levels else None,  # the level of a visiting character is no evidence
            "group_size": entry["group"] if is_number(entry["group"]) else (min(sizes) if sizes else None),
            "faction": "both", "release": FIRST_RELEASE}
    return rows


def _profession_rows(merged: Merged) -> dict[int, dict]:
    return {line: {"skill_line_id": line, "key": "", "name": record.get("name", ""),
                   "kind": "primary" if record.get("primary") is True else "secondary", "release": FIRST_RELEASE}
            for line, record in merged.table("professions").items()}


# recipes and their sources --------------------------------------------------------------------------------------

def _add_source(rows: dict[tuple, dict], spell: int, source: str, ui_map_id: int | None, instance_id: int,
                factions: Any) -> None:
    key = (spell, source, ui_map_id, instance_id)
    row = rows.setdefault(key, {"spell_id": spell, "source": source, "ui_map_id": ui_map_id,
                                "instance_id": instance_id, "factions": set(), "release": FIRST_RELEASE})
    row["factions"] |= {str(member).lower() for member in id_map(factions)}


def _vendor_zone(merged: Merged, map_id: Any) -> int | None:
    if merged.table("maps").get(map_id, {}).get("city") is True:
        return 0
    return zone_of(merged, map_id)


def _skill_line_finder(merged: Merged, game_data: Any):
    """spell id, recorded skill line and service skill name -> the skill line id, else None: the shipped recipe's,
    the recorded recipe's, then the profession whose English name is the service's skill."""
    shipped_lines = {recipe.spell_id: recipe.skill_line_id for recipe in game_data.recipes}
    by_name = {record["name"]: line for line, record in merged.table("professions").items() if record.get("name")}

    def find(spell: int, recorded: Any, skill_name: Any) -> int | None:
        if spell in shipped_lines:
            return shipped_lines[spell]
        if is_number(recorded):
            return recorded
        return by_name.get(skill_name) if isinstance(skill_name, str) else None

    return find


def _recipes_and_sources(merged: Merged, known: KnownRecipes, rows: Rows, skill_line) -> None:
    services = merged.table("trainerServices")
    for key, service in services.items():
        spell = resolve_service(key, service, known)
        rows.service_spells[key] = spell
        if spell is None:
            rows.unresolved += 1
            continue
        _add_source(rows.recipe_sources, spell, "trainer", 0, 0, service.get("factions"))
        recorded = merged.table("recipes").get(spell, {}).get("skillLine")
        rows.recipes[spell] = {"spell_id": spell, "skill_line_id": skill_line(spell, recorded, service.get("skill")),
                               "name": known[spell], "learned_at": service.get("reqSkill"),
                               "req_skill": service.get("reqSkill"), "learned_skill": None,
                               "release": FIRST_RELEASE, "name_suffix": ""}
    for spell, record in merged.table("recipes").items():
        row = rows.recipes.setdefault(spell, {
            "spell_id": spell, "skill_line_id": skill_line(spell, record.get("skillLine"), None),
            "name": record.get("name") or known.get(spell, ""), "learned_at": None, "req_skill": None,
            "learned_skill": None, "release": FIRST_RELEASE, "name_suffix": ""})
        row["learned_skill"] = record.get("learnedAtSkill")
        if row["learned_at"] is None:
            row["learned_at"] = record.get("learnedAtSkill")
    for item_id, item in merged.table("recipeItems").items():
        spell = resolve_item(item, known)
        rows.item_spells[item_id] = spell
        if spell is None:
            rows.unresolved += 1
            continue
        for map_id in id_map(item.get("vendors")).values():
            zone = _vendor_zone(merged, map_id)
            if zone is not None:
                _add_source(rows.recipe_sources, spell, "vendor", zone, 0, item.get("factions"))
        for zone in _zones_of(merged, item.get("dropMaps")):
            _add_source(rows.recipe_sources, spell, "drop", zone, 0, item.get("factions"))
        for instance_id in id_map(item.get("dropInstances")):
            _add_source(rows.recipe_sources, spell, "instance_drop", 0, instance_id, item.get("factions"))
    for row in rows.recipe_sources.values():
        row["faction"] = side_of(dict.fromkeys(row["factions"], True))


def build_rows(merged: Merged, game_data: Any) -> Rows:
    """Every review row of the merged recording."""
    rows = Rows(zones=_zone_rows(merged), quests=_quest_rows(merged), encounters=_encounter_rows(merged),
                discoveries=_discovery_rows(merged), instances=_instance_rows(merged),
                professions=_profession_rows(merged))
    _recipes_and_sources(merged, known_recipes(merged, game_data), rows, _skill_line_finder(merged, game_data))
    return rows


# files -----------------------------------------------------------------------------------------------------------

def cell(value: Any) -> Any:
    """CSV cell: nothing for a missing value, ';' separated ids for a list."""
    if value is None:
        return ""
    return ";".join(map(str, value)) if isinstance(value, list) else value


def _table_rows(rows: dict, columns: tuple[str, ...]) -> list[tuple]:
    return [tuple(cell(rows[key].get(column)) for column in columns) for key in sorted(rows)]


def duplicate_names(rows: Rows) -> list[str]:
    """AP location names ('<zone>: <title>') that more than one quest would get; each needs a name_suffix."""
    seen: dict[str, int] = {}
    duplicates = []
    for quest_id in sorted(rows.quests):
        quest = rows.quests[quest_id]
        zone = rows.zones.get(quest["zone_ui_map_id"], {}).get("name", "")
        name = f"{zone}: {quest['name']}"
        if name in seen:
            duplicates.append(f"quest {quest_id} and {seen[name]} both become '{name}'")
        seen.setdefault(name, quest_id)
    return duplicates


def write_review_files(rows: Rows, out_dir: Path) -> list[str]:
    """Write the review CSVs into ``out_dir`` and return their warnings."""
    out_dir.mkdir(parents=True, exist_ok=True)
    files = {
        "zones.csv": (ZONE_COLUMNS, rows.zones), "quests.csv": (QUEST_COLUMNS, rows.quests),
        "encounters.csv": (ENCOUNTER_COLUMNS, rows.encounters),
        "discoveries.csv": (DISCOVERY_COLUMNS, rows.discoveries),
        "instances.csv": (INSTANCE_COLUMNS, rows.instances),
        "professions.csv": (PROFESSION_COLUMNS, rows.professions), "recipes.csv": (RECIPE_COLUMNS, rows.recipes),
        "recipe_sources.csv": (RECIPE_SOURCE_COLUMNS, rows.recipe_sources),
    }
    for name, (columns, table) in files.items():
        write_safe_csv(out_dir / name, [REVIEW_NOTE, NOTES[name]], columns, _table_rows(table, columns))
    warnings = [f"quest {quest_id} has no title (not in the client cache yet)"
                for quest_id, quest in sorted(rows.quests.items()) if not quest["name"] and not quest["local_name"]]
    if rows.unresolved:
        warnings.append(f"{rows.unresolved} trainer service(s) or recipe item(s) could not be matched to a known "
                        f"recipe; they are listed in evidence_trainers.csv and evidence_recipe_items.csv")
    return warnings + duplicate_names(rows)


def counts(rows: Rows) -> str:
    totals = {"zones": len(rows.zones), "quests": len(rows.quests), "boss kills": len(rows.encounters),
              "areas": len(rows.discoveries), "instances": len(rows.instances), "recipes": len(rows.recipes),
              "recipe sources": len(rows.recipe_sources)}
    return ", ".join(f"{count} {name}" for name, count in totals.items())
