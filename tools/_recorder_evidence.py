"""Evidence files: every recorded field as a column, for the reviewer who decides what goes into the CSVs.

Sets are space separated and ascending, maps are ``key:value`` pairs, and a name from a non-English dataset is in
``name_local`` (``<locale>:<text>``). Written to the output folder only.
"""
from pathlib import Path
from typing import Any

from _recorder import FIELDS, KNOWN_SOURCES, Merged, id_map, is_number, sort_key, zone_of
from _recorder_csv import write_safe_csv
from _recorder_review import Rows, level_range, mob_levels_of
from import_att import HIGH_QUANTILE, LOW_QUANTILE, nearest_rank

EVIDENCE_NOTE = "EVIDENCE FILE written by tools/import_capture.py: every recorded field, nothing guessed."
SET_RULES = {"set", "intersect"}
MAP_RULES = {"map_first", "map_sum", "map_min"}
# file -> (table, key column). Tables with their own writer are listed in WRITERS.
SIMPLE = {
    "evidence_instances.csv": ("instances", "instance_id"),
    "evidence_areas.csv": ("areas", "area_id"),
    "evidence_factions.csv": ("factions", "faction_id"),
    "evidence_professions.csv": ("professions", "skill_line_id"),
    "evidence_recipes.csv": ("recipes", "spell_id"),
    "evidence_battlegrounds.csv": ("battlegrounds", "battleground_id"),
    "evidence_lfg.csv": ("lfgActivities", "activity_id"),
}


def _key_text(key: Any) -> str:
    return str(key)


def format_value(rule: str, value: Any) -> str:
    """One cell: sets as ascending members, maps as ``k:v``, lists in order, anything else as it is."""
    if value is None:
        return ""
    if rule in SET_RULES:
        return " ".join(map(_key_text, sorted(id_map(value), key=sort_key)))
    if rule in MAP_RULES:
        pairs = sorted(id_map(value).items(), key=lambda pair: sort_key(pair[0]))
        return " ".join(f"{key}:{item}" for key, item in pairs)
    if rule == "list":
        return " ".join(map(str, value))
    return str(value)


def _columns(table: str) -> list[str]:
    return [name for name in FIELDS[table] if name != "build"] + ["build", "locales"]


def _name_columns(table: str, columns: list[str]) -> list[str]:
    """The name field first, then ``name_local`` right after it."""
    named = [name for name, rule in FIELDS[table].items() if rule == "name"]
    if not named:
        return columns
    index = columns.index(named[0]) + 1
    return columns[:index] + ["name_local"] + columns[index:]


def _row(table: str, record: dict, columns: list[str]) -> list[str]:
    rules = FIELDS[table]
    cells = []
    for column in columns:
        if column == "locales":
            cells.append(" ".join(sorted(record.get("locales", ()))))
        elif column == "name_local":
            cells.append(" | ".join(record.get("name_local", ())))
        else:
            cells.append(format_value(rules[column], record.get(column)))
    return cells


def _write_simple(out_dir: Path, file: str, merged: Merged, table: str, key_column: str,
                  extra: dict[str, Any] | None = None) -> None:
    columns = _name_columns(table, _columns(table))
    extra = extra or {}
    rows = [[str(key), *_row(table, record, columns), *(str(fn(key, record)) for fn in extra.values())]
            for key, record in sorted(merged.table(table).items(), key=lambda pair: sort_key(pair[0]))]
    write_safe_csv(out_dir / file, [EVIDENCE_NOTE], (key_column, *columns, *extra), [tuple(row) for row in rows])


# files with computed columns --------------------------------------------------------------------------------------

def _zone_columns(merged: Merged) -> dict[str, Any]:
    def percentile(quantile: float):
        def read(_key: Any, record: dict) -> Any:
            levels = mob_levels_of(record)
            return nearest_rank(levels, quantile) if levels else ""
        return read

    return {
        "zone": lambda key, _record: zone_of(merged, key) if merged.table("maps")[key].get("type") == 3 else "",
        "mob_samples": lambda _key, record: len(mob_levels_of(record)),
        "mob_p10": percentile(LOW_QUANTILE), "mob_p90": percentile(HIGH_QUANTILE),
        "levels_used": lambda _key, record: "-".join(map(str, level_range(record)[:2])) if level_range(record)[2]
        else "",
    }


def _quest_columns(merged: Merged) -> dict[str, Any]:
    lines = merged.table("questLines")
    position: dict[int, tuple[int, int, int | None]] = {}
    for line_id, line in lines.items():
        order = line.get("quests", [])
        for index, quest_id in enumerate(order):
            position.setdefault(quest_id, (line_id, index + 1, order[index - 1] if index else None))

    def where(index: int):
        return lambda key, _record: "" if key not in position or position[key][index] is None else position[key][index]

    def zone(key: Any, record: dict) -> Any:
        for field_name in ("giverMap", "startMap", "turnInMap"):
            found = zone_of(merged, record.get(field_name)) if is_number(record.get(field_name)) else None
            if found is not None:
                return found
        return ""

    return {"zone": zone, "line_id": where(0), "line_position": where(1), "previous_in_line": where(2)}


def _write_quest_lines(out_dir: Path, merged: Merged) -> None:
    columns = _name_columns("questLines", _columns("questLines"))
    rows = [(str(key), *_row("questLines", record, columns), len(record.get("quests", [])))
            for key, record in sorted(merged.table("questLines").items())]
    write_safe_csv(out_dir / "evidence_quest_lines.csv", [EVIDENCE_NOTE],
                   ("questline_id", *columns, "quest_count"), rows)


def _write_encounters(out_dir: Path, merged: Merged) -> None:
    """One row per encounter and difficulty (an encounter without a recorded difficulty has one row)."""
    columns = ("encounter_id", "name", "name_local", "instance", "journal", "difficulty", "starts", "kills", "wipes",
               "sizes", "creatures", "bossKills", "build", "locales")
    rows = []
    for key, record in sorted(merged.table("encounters").items()):
        base = {"encounter_id": key, "name": record.get("name", ""),
                "name_local": " | ".join(record.get("name_local", ())),
                "instance": record.get("instance"), "journal": record.get("journal"),
                "creatures": format_value("set", record.get("creatures")), "bossKills": record.get("bossKills"),
                "build": record.get("build"), "locales": " ".join(sorted(record.get("locales", ())))}
        difficulties = sorted(record.get("difficulties", {}).items()) or [(None, None)]
        for difficulty, entry in difficulties:
            entry = entry or {}
            cells = {**base, "difficulty": difficulty, "starts": entry.get("starts"), "kills": entry.get("kills"),
                     "wipes": entry.get("wipes"), "sizes": format_value("set", entry.get("sizes"))}
            rows.append(tuple("" if cells.get(column) is None else cells[column] for column in columns))
    write_safe_csv(out_dir / "evidence_encounters.csv", [EVIDENCE_NOTE], columns, rows)


def _write_journal(out_dir: Path, merged: Merged) -> None:
    columns = ("table", "id", "name", "name_local", "instance", "areaMap", "raid", "encounter", "journalInstance",
               "build", "locales")
    rows = []
    for table in ("journalInstances", "journalEncounters"):
        for key, record in sorted(merged.table(table).items()):
            cells = {**record, "table": table, "id": key, "name_local": " | ".join(record.get("name_local", ())),
                     "locales": " ".join(sorted(record.get("locales", ())))}
            rows.append(tuple("" if cells.get(column) is None else cells[column] for column in columns))
    write_safe_csv(out_dir / "evidence_journal.csv", [EVIDENCE_NOTE], columns, rows)


def _write_trainers(out_dir: Path, merged: Merged, rows: Rows) -> None:
    columns = _columns("trainerServices")
    lines = []
    for key, record in sorted(merged.table("trainerServices").items(), key=lambda pair: sort_key(pair[0])):
        name, _, sub_text = str(key).partition("|")
        spell = rows.service_spells.get(key)
        lines.append((name, sub_text, *_row("trainerServices", record, columns),
                      spell if spell is not None else "unresolved"))
    write_safe_csv(out_dir / "evidence_trainers.csv", [EVIDENCE_NOTE],
                   ("service", "sub_text", *columns, "resolved_spell"), lines)


def _write_recipe_items(out_dir: Path, merged: Merged, rows: Rows) -> None:
    columns = _name_columns("recipeItems", _columns("recipeItems"))
    lines = []
    for key, record in sorted(merged.table("recipeItems").items()):
        spell = rows.item_spells.get(key)
        lines.append((key, *_row("recipeItems", record, columns), spell if spell is not None else "unresolved"))
    write_safe_csv(out_dir / "evidence_recipe_items.csv", [EVIDENCE_NOTE],
                   ("item_id", *columns, "resolved_spell"), lines)


def _write_sources(out_dir: Path, merged: Merged) -> None:
    """What every dataset says about each source, including the sources it never ran."""
    lines = []
    for dataset in merged.datasets:
        builds = " ".join(f"{build}" + (f"({entry['version']})" if entry.get("version") else "")
                          for build, entry in sorted(dataset.builds.items()))
        if dataset.legacy:
            lines.append((dataset.origin, dataset.locale, builds, "capture", "legacy", "", ""))
            continue
        for source in [*KNOWN_SOURCES, *sorted(set(dataset.sources) - set(KNOWN_SOURCES))]:
            entry = dataset.sources.get(source)
            if entry is None:
                lines.append((dataset.origin, dataset.locale, builds, source, "not run", "", ""))
            else:
                lines.append((dataset.origin, dataset.locale, builds, source, entry.get("status", ""),
                              entry.get("count", ""), " ".join(str(entry.get("error", "")).split())))
    write_safe_csv(out_dir / "sources.csv", [EVIDENCE_NOTE], ("origin", "locale", "builds", "source", "status", "count",
                                                         "error"), lines)


def write_evidence_files(merged: Merged, rows: Rows, out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    _write_simple(out_dir, "evidence_zones.csv", merged, "maps", "ui_map_id", _zone_columns(merged))
    _write_simple(out_dir, "evidence_quests.csv", merged, "quests", "quest_id", _quest_columns(merged))
    _write_quest_lines(out_dir, merged)
    _write_encounters(out_dir, merged)
    _write_journal(out_dir, merged)
    for file, (table, key_column) in SIMPLE.items():
        _write_simple(out_dir, file, merged, table, key_column)
    _write_trainers(out_dir, merged, rows)
    _write_recipe_items(out_dir, merged, rows)
    _write_sources(out_dir, merged)
