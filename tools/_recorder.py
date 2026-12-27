"""Reads the WoWForeverAP Recorder's SavedVariables (and the capture data of the removed /wfap capture mode) and
merges them into one view per table. Pure apart from file reads; nothing is evaluated, only parsed.

The recorder keeps one dataset per client locale. Several files (accounts) and locales merge field by field with the
rules in FIELDS. Names are only taken from English datasets; other names stay in ``name_local``.
"""
from collections.abc import Iterable, Mapping
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Any

from _apworld import apworld_module

lua_table = apworld_module("client.lua_table")
savedvars = apworld_module("client.savedvars")

RECORDER_GLOB = "WTF/Account/*/SavedVariables/WoWForeverAP_Recorder.lua"
RECORDER_VARIABLE = "WoWForeverAP_RecorderDB"
SCHEMA = 1
ENGLISH = "enUS"
UNKNOWN_LOCALE = "unknown"
ZONE_MAP_TYPE = 3
STRING_KEY_TABLES = frozenset({"trainerServices"})
LOCAL_NAME_COLUMN = "name_local"
# Every source the recorder reports; a source with no entry in a dataset is shown as "not run".
KNOWN_SOURCES = (
    "maps", "journal", "factions", "lfg", "battlegrounds", "professions", "factionSides", "lfg.available",
    "world", "areas", "mobs", "quests.offer", "quests.map", "quests.turnin", "quests.progress", "encounters",
    "trainer", "vendor", "recipes.window", "recipes.learned", "loot", "reputation",
)

# table -> field -> merge rule. addon/spec/fixtures/recorder_schema.lua lists the same fields; a test compares them.
#   first: the first non-empty value (inputs in input order, then locale)   min / max / sum: of the numbers
#   any: true when any input says true     set: union of the members    list: the longest list
#   map_first / map_sum / map_min: per member of a map    difficulties: starts, kills, wipes summed, sizes united
#   intersect: members every input that has the field agrees on (an empty set empties the result)
#   name: the English text goes to the field, every other locale's text to name_local
FIELDS: dict[str, dict[str, str]] = {
    "maps": {"name": "name", "type": "first", "parent": "first", "city": "any", "min": "first", "max": "first",
             "pvp": "map_first", "starts": "set", "entrances": "set", "mobLevels": "map_sum", "build": "max"},
    "quests": {
        "title": "name", "level": "first", "minOffered": "min", "minTurnedIn": "min", "giverMap": "first",
        "giverNpc": "first", "giverObject": "first", "giverItem": "first", "startMap": "first", "line": "first",
        "turnInMap": "first", "turnInNpc": "first", "progressMaps": "set", "factions": "set", "classes": "set",
        "races": "set", "repeatable": "any", "frequency": "first", "group": "first", "tag": "first",
        "prereq": "intersect", "offers": "sum", "turnIns": "sum", "build": "max"},
    "questLines": {"name": "name", "quests": "list", "build": "max"},
    "encounters": {"name": "name", "instance": "first", "journal": "first", "difficulties": "difficulties",
                   "creatures": "set", "bossKills": "sum", "build": "max"},
    "instances": {"name": "name", "type": "first", "maxPlayers": "first", "difficulties": "set", "minLevel": "min",
                  "entrances": "set", "journal": "first", "lfgDungeon": "first", "build": "max"},
    "journalInstances": {"name": "name", "instance": "first", "areaMap": "first", "raid": "any", "build": "max"},
    "journalEncounters": {"name": "name", "encounter": "first", "journalInstance": "first", "instance": "first",
                          "build": "max"},
    "areas": {"name": "name", "maps": "set", "build": "max"},
    "factions": {"name": "name", "header": "any", "child": "any", "sides": "set", "gainMaps": "map_sum",
                 "reached": "map_min", "build": "max"},
    "professions": {"name": "name", "primary": "any", "parent": "first", "maxSkills": "set", "build": "max"},
    "trainerServices": {"spell": "first", "item": "first", "skill": "first", "reqSkill": "first",
                        "reqLevel": "first", "rank": "first", "trainers": "map_first", "factions": "set",
                        "build": "max"},
    "recipeItems": {"name": "name", "spell": "first", "taught": "first", "price": "first", "limited": "any",
                    "vendors": "map_first", "dropMaps": "set", "dropInstances": "set", "factions": "set",
                    "build": "max"},
    "recipes": {"name": "name", "skillLine": "first", "sourceType": "first", "sourceText": "first",
                "learned": "any", "learnedAtSkill": "min", "build": "max"},
    "battlegrounds": {"name": "name", "map": "first", "maxPlayers": "first", "levelUp": "min",
                      "minEnterable": "min", "maxNotEnterable": "max", "build": "max"},
    "lfgActivities": {"name": "name", "category": "first", "map": "first", "difficulty": "first",
                      "minLevel": "first", "minSuggested": "first", "maxSuggested": "first", "maxPlayers": "first",
                      "available": "any", "build": "max"},
}
_COLLECTION_RULES = {"set", "map_first", "map_sum", "map_min", "intersect"}


class RecorderError(RuntimeError):
    """The input cannot be imported; the message says why."""


@dataclass(frozen=True)
class Dataset:
    """One locale's data of one file. ``legacy`` marks data converted from the old /wfap capture mode."""
    origin: str
    locale: str
    builds: dict[int, dict]
    tables: dict[str, dict]
    sources: dict[str, dict]
    legacy: bool = False


@dataclass
class Merged:
    """The merged tables. ``tables[name][key]`` is a record; every record also has ``locales`` (the locales that
    contributed) and, when a name rule applied, ``name_local`` (a list of ``<locale>:<text>``)."""
    tables: dict[str, dict] = field(default_factory=dict)
    datasets: list[Dataset] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

    def table(self, name: str) -> dict:
        return self.tables.get(name, {})


def is_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def sort_key(key: Any) -> tuple:
    """Orders numbers first, then text, so a table with both kinds of key can be sorted."""
    return (0, key, "") if is_number(key) else (1, 0, str(key))


def id_map(value: Any) -> dict:
    """A table as a dict. The parser turns a table whose keys are exactly 1..n into a list, which would lose the
    ids of {1 = true} and {1, 2, 3 -> values}; those lists become {1: ..., 2: ...} again."""
    if isinstance(value, dict):
        return value
    if isinstance(value, list):
        return {index: item for index, item in enumerate(value, 1)}
    return {}


def _text(value: Any) -> str:
    """Single-line text for CSV cells and names."""
    return " ".join(value.split()) if isinstance(value, str) else ""


def _clean_difficulties(value: Any) -> dict[int, dict]:
    result = {}
    for difficulty, entry in id_map(value).items():
        if not is_number(difficulty):
            continue
        entry = entry if isinstance(entry, dict) else {}
        result[int(difficulty)] = {
            "starts": entry.get("starts") if is_number(entry.get("starts")) else 0,
            "kills": entry.get("kills") if is_number(entry.get("kills")) else 0,
            "wipes": entry.get("wipes") if is_number(entry.get("wipes")) else 0,
            "sizes": {key: True for key in id_map(entry.get("sizes")) if is_number(key)},
        }
    return result


def _clean_value(rule: str, value: Any) -> Any:
    if rule == "difficulties":
        return _clean_difficulties(value)
    if rule == "list":
        return [item for item in value if is_number(item)] if isinstance(value, list) else []
    if rule in _COLLECTION_RULES:
        return id_map(value)
    return value


def _clean_record(table: str, record: Any) -> dict:
    rules = FIELDS[table]
    if not isinstance(record, dict):
        return {}
    return {name: _clean_value(rules[name], value) for name, value in record.items() if name in rules}


def _clean_table(table: str, value: Any) -> dict:
    cleaned = {}
    for key, record in id_map(value).items():
        valid_key = is_number(key) or (isinstance(key, str) and table in STRING_KEY_TABLES)
        if valid_key:
            cleaned[key] = _clean_record(table, record)
    return cleaned


def _builds(value: Any) -> dict[int, dict]:
    return {int(build): entry if isinstance(entry, dict) else {}
            for build, entry in id_map(value).items() if is_number(build)}


def _dataset_from(origin: str, locale: str, data: Mapping) -> Dataset:
    sources = {name: entry for name, entry in id_map(data.get("sources")).items() if isinstance(entry, dict)}
    return Dataset(origin=origin, locale=locale, builds=_builds(data.get("builds")),
                   tables={table: _clean_table(table, data.get(table)) for table in FIELDS}, sources=sources)


def read_file(path: Path) -> list[Dataset]:
    """The datasets (one per locale) of a Recorder SavedVariables file; raises RecorderError."""
    try:
        database = lua_table.parse_assignments(Path(path).read_text(encoding="utf-8", errors="replace"))
    except (lua_table.LuaParseError, OSError) as error:
        raise RecorderError(f"{path}: {error}") from None
    db = database.get(RECORDER_VARIABLE)
    if not isinstance(db, dict):
        raise RecorderError(f"{path}: no {RECORDER_VARIABLE} table")
    if db.get("schema") != SCHEMA:
        raise RecorderError(f"{path}: schema {db.get('schema')!r} is not supported (this tool reads schema {SCHEMA})")
    return [_dataset_from(str(path), str(locale), data) for locale, data in sorted(id_map(db.get("locales")).items(),
                                                                                  key=lambda item: str(item[0]))
            if isinstance(data, dict)]


# the old capture mode --------------------------------------------------------------------------------------------

def _legacy_zones(capture: Mapping) -> dict:
    return {zone_id: {"name": entry.get("name"), "type": ZONE_MAP_TYPE, "min": entry.get("minLevel"),
                      "max": entry.get("maxLevel")}
            for zone_id, entry in id_map(capture.get("zones")).items() if isinstance(entry, dict)}


def _legacy_quests(capture: Mapping) -> dict:
    quests = {}
    for quest_id, entry in id_map(capture.get("quests")).items():
        if not isinstance(entry, dict):
            continue
        faction = entry.get("faction")
        quests[quest_id] = {"title": entry.get("title"), "turnInMap": entry.get("uiMapId"),
                            "minTurnedIn": entry.get("level"),
                            "factions": {faction: True} if isinstance(faction, str) else {}}
    return quests


def _legacy_encounters(capture: Mapping) -> dict:
    encounters = {}
    for encounter_id, entry in id_map(capture.get("encounters")).items():
        if not isinstance(entry, dict):
            continue
        success, difficulty = entry.get("success") is True, entry.get("difficultyId")
        record = {"name": entry.get("name"), "instance": entry.get("instanceId")}
        if is_number(difficulty):
            size = entry.get("groupSize")
            record["difficulties"] = {difficulty: {"kills": 1 if success else 0, "wipes": 0 if success else 1,
                                                   "sizes": {size: True} if is_number(size) else {}}}
        elif success:
            record["bossKills"] = 1  # the old capture did not always know the difficulty
        encounters[encounter_id] = record
    return encounters


def _legacy_areas(capture: Mapping) -> dict:
    return {area_id: {"name": entry.get("name"),
                      "maps": {entry["uiMapId"]: True} if is_number(entry.get("uiMapId")) else {}}
            for area_id, entry in id_map(capture.get("areas")).items() if isinstance(entry, dict)}


def legacy_dataset(path: Path, capture: Mapping) -> Dataset:
    """The old ``WoWForeverAP_DB.capture`` table as a dataset (zones, turned-in quests, boss kills, areas)."""
    build = capture.get("build") if isinstance(capture.get("build"), dict) else {}
    number = str(build.get("build", ""))
    builds = {int(number): {"version": build.get("version"), "toc": build.get("toc")}} if number.isdigit() else {}
    locale = capture.get("locale") if isinstance(capture.get("locale"), str) else UNKNOWN_LOCALE
    data = {"maps": _legacy_zones(capture), "quests": _legacy_quests(capture),
            "encounters": _legacy_encounters(capture), "areas": _legacy_areas(capture)}
    tables = {table: _clean_table(table, data.get(table)) for table in FIELDS}
    return Dataset(origin=str(path), locale=locale, builds=builds, tables=tables, sources={}, legacy=True)


def _read_any(path: Path, explicit: bool) -> list[Dataset]:
    """The datasets of one file, by the variable it assigns. A file inside a folder that has no data is skipped."""
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
        assigned = lua_table.parse_assignments(text)
    except (lua_table.LuaParseError, OSError) as error:
        raise RecorderError(f"{path}: {error}") from None
    if RECORDER_VARIABLE in assigned:
        return read_file(path)
    capture = assigned.get(savedvars.DB_VARIABLE)
    capture = capture.get("capture") if isinstance(capture, dict) else None
    if isinstance(capture, dict) and capture:
        return [legacy_dataset(path, capture)]
    if explicit:
        raise RecorderError(f"{path}: no recorder data and no capture data")
    return []


def find_inputs(paths: Iterable[Path]) -> list[tuple[Path, bool]]:
    """(file, was named explicitly) for every input: a folder gives the Recorder files and the old WoWForeverAP.lua
    files of every account, a path that is not a folder is read as a file."""
    found: list[tuple[Path, bool]] = []
    for path in paths:
        if path.is_dir():
            files = sorted(path.glob(RECORDER_GLOB)) + savedvars.find_files(path)
            if not files:
                raise RecorderError(f"{path}: no WoWForeverAP_Recorder.lua or WoWForeverAP.lua file found")
            found.extend((file, False) for file in files)
        else:
            found.append((path, True))
    return found


def read_inputs(paths: Iterable[Path]) -> list[Dataset]:
    """Every dataset of the inputs in input order (a folder's files sorted by path, a file's locales sorted);
    RecorderError when there is none. A dataset's origin is ``<number> <file name>``: the path holds the WoW
    account folder name, which must not end up in a file that gets shared."""
    datasets: list[Dataset] = []
    for number, (file, explicit) in enumerate(find_inputs(paths), 1):
        datasets.extend(replace(dataset, origin=f"{number} {Path(file).name}") for dataset in _read_any(file, explicit))
    if not datasets:
        raise RecorderError("no recorder or capture data found in the input")
    return datasets


# merging ---------------------------------------------------------------------------------------------------------

def _first(values: list) -> Any:
    return next((value for value in values if value not in (None, "", {}, [])), None)


def _numbers(values: list) -> list:
    return [value for value in values if is_number(value)]


def _merge_map(values: list, combine) -> dict:
    merged: dict = {}
    for mapping in values:
        for key, item in mapping.items():
            merged[key] = combine(merged[key], item) if key in merged else item
    return merged


def _merge_difficulties(values: list) -> dict:
    merged: dict = {}
    for difficulties in values:
        for difficulty, entry in difficulties.items():
            into = merged.setdefault(difficulty, {"starts": 0, "kills": 0, "wipes": 0, "sizes": {}})
            for counter in ("starts", "kills", "wipes"):
                into[counter] += entry[counter]
            into["sizes"].update(entry["sizes"])
    return merged


def _merge_value(rule: str, values: list) -> Any:
    numbers = _numbers(values)
    simple = {
        "first": lambda: _first(values),
        "min": lambda: min(numbers) if numbers else None,
        "max": lambda: max(numbers) if numbers else None,
        "sum": lambda: sum(numbers) if numbers else None,
        "any": lambda: True if any(value is True for value in values) else None,
        "set": lambda: {member: True for value in values for member in value},
        "list": lambda: max(values, key=len) if values else [],
        "map_first": lambda: _merge_map(values, lambda known, _new: known),
        "map_sum": lambda: _merge_map(values, lambda known, new: known + new if is_number(new) else known),
        "map_min": lambda: _merge_map(values, lambda known, new: min(known, new) if is_number(new) else known),
        "difficulties": lambda: _merge_difficulties(values),
        "intersect": lambda: {member: True for member in set.intersection(*(set(value) for value in values))}
        if values else None,
    }
    return simple[rule]()


def _merge_records(table: str, records: list[tuple[str, dict]]) -> dict:
    """One record from the same record of several datasets: (locale, record) pairs in input order."""
    merged: dict = {"locales": {locale for locale, _ in records}}
    local_names: list[str] = []
    for name, rule in FIELDS[table].items():
        present = [(locale, record[name]) for locale, record in records if name in record]
        if rule == "name":
            english = [text for locale, text in present if locale == ENGLISH and _text(text)]
            merged[name] = _text(english[0]) if english else ""
            local_names.extend(f"{locale}:{_text(text)}" for locale, text in present
                               if locale != ENGLISH and _text(text))
        elif present:
            value = _merge_value(rule, [value for _, value in present])
            if value is not None:
                merged[name] = value
    if local_names:
        merged[LOCAL_NAME_COLUMN] = sorted(set(local_names))
    return merged


def merge(datasets: Iterable[Dataset]) -> Merged:
    """Merge every dataset: the same key in several datasets becomes one record by the rules of FIELDS."""
    datasets = list(datasets)
    merged = Merged(datasets=datasets)
    for table in FIELDS:
        grouped: dict[Any, list[tuple[str, dict]]] = {}
        for dataset in datasets:
            for key, record in dataset.tables.get(table, {}).items():
                grouped.setdefault(key, []).append((dataset.locale, record))
        merged.tables[table] = {key: _merge_records(table, grouped[key]) for key in sorted(grouped, key=sort_key)}
    foreign = sorted({dataset.locale for dataset in datasets if dataset.locale != ENGLISH})
    if foreign:
        merged.warnings.append(f"names of the {', '.join(foreign)} dataset(s) are not used as names: they are in "
                               f"name_local; an {ENGLISH} recording fills the name columns")
    return merged


def zone_of(merged: Merged, map_id: Any) -> int | None:
    """The zone map (type 3) of a map: itself, or the first ancestor of that type within 10 hops. A map the
    recorder did not store is taken as a zone itself; a known map with no zone above it gives None."""
    maps = merged.table("maps")
    current = map_id
    for _ in range(10):
        if not is_number(current):
            return None
        if current not in maps:
            return int(current) if current == map_id else None
        if maps[current].get("type") == ZONE_MAP_TYPE:
            return int(current)
        current = maps[current].get("parent")
    return None


def build_summary(merged: Merged) -> str:
    builds: dict[int, str] = {}
    for dataset in merged.datasets:
        for number, entry in dataset.builds.items():
            builds[number] = _text(entry.get("version"))
    parts = [f"{version} ({number})" if version else str(number) for number, version in sorted(builds.items())]
    return f"client build: {', '.join(parts) or 'not recorded'}"

