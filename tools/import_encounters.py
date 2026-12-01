"""Generates apworld/wow_forever/data/encounters.csv from the Forever DungeonEncounter table (dev-time only).

    python tools/import_encounters.py [--table FILE] [--out FILE] [--report FILE] [--check]

The input is Blizzard's client table DungeonEncounter, exported from wago.tools for the WoW Forever build in the file
name and kept in tools/data/wago/. It is read as data with the csv module and never executed. A row becomes a boss
check when its map is in instances.csv, its DifficultyID is in KEPT_DIFFICULTIES and its id is not in EXCLUDED.
Everything left out is listed in data_capture/encounter_report.txt. See docs/plans/026-encounter-import.md.
"""
import argparse
import csv
import hashlib
import io
import re
import sys
from collections import Counter
from collections.abc import Iterable, Mapping, Set
from dataclasses import dataclass
from pathlib import Path

from _apworld import ROOT, apworld_module
from _csvout import ENCOUNTER_COLUMNS, render_csv

data_loader = apworld_module("data_loader")

DEFAULT_TABLE = ROOT / "tools" / "data" / "wago" / "DungeonEncounter.1.60.1.71139.csv"
DEFAULT_OUT = ROOT / "apworld" / "wow_forever" / "data" / "encounters.csv"
DEFAULT_REPORT = ROOT / "data_capture" / "encounter_report.txt"

FIRST_RELEASE = 1
REQUIRED_COLUMNS = ("Name_lang", "ID", "MapID", "DifficultyID", "OrderIndex")
# DifficultyID 0 means "any difficulty". Hall of Thanes (the one live capture) reported difficulty 1 for such a row.
# The 198/201/215 rows are the Season of Discovery raid versions of BFD, Gnomeregan and Sunken Temple; the 201 rows
# share their world states with the 0/1 rows, which are taken to be Forever's dungeon versions (plan 026, D1 b).
# Unconfirmed in game: if a capture shows another id, change this set and re-import.
KEPT_DIFFICULTIES = frozenset({0, 1})
# Bosses the logic cannot guarantee a player can reach (plan 026, D3 b). Classic Era knowledge, unconfirmed for Forever.
EXCLUDED: dict[int, str] = {
    2794: "rare spawn (Tsu'zee)",
    3676: "rare spawn (Miner Johnson)",
    2783: "rare spawn (Ragglesnout)",
    2793: "summoned by a warlock class quest from outside the dungeon (Lord Hel'nurath)",
    3055: "summoned with an item, Brazier of Beckoning (Kormok)",
    594: "summoned with the Mallet of Zul'Farrak, which needs The Hinterlands (Gahz'rilla)",
}

_TABLE_BUILD = re.compile(r"\.(\d+\.\d+\.\d+\.\d+)\.csv$")
_WAGO_URL = "https://wago.tools/db2/DungeonEncounter/csv?build="


class EncounterImportError(Exception):
    """The DungeonEncounter table cannot be imported; the message says why."""


@dataclass(frozen=True)
class TableRow:
    encounter_id: int
    name: str
    map_id: int
    difficulty_id: int
    order_index: int


@dataclass(frozen=True)
class Skip:
    """A table row that is left out. ``reason``: ``map-not-in-instances``, ``difficulty:<id>`` or ``excluded:<why>``."""
    encounter_id: int
    name: str
    map_id: int
    reason: str

    @property
    def category(self) -> str:
        return self.reason.split(":", 1)[0]


def table_build(path: Path) -> str:
    """The build of ``DungeonEncounter.<a.b.c.d>.csv``."""
    match = _TABLE_BUILD.search(path.name)
    if not match:
        raise EncounterImportError(f"{path.name}: the file name has no build (expected DungeonEncounter.<a.b.c.d>.csv)")
    return match[1]


def _int_cell(line: int, row: Mapping[str, str], column: str) -> int:
    cell = (row[column] or "").strip()
    try:
        return int(cell)
    except ValueError:
        raise EncounterImportError(f"line {line}: {column} must be an integer, got '{cell}'") from None


def read_table(text: str) -> list[TableRow]:
    """The rows of a DungeonEncounter export; other columns are ignored."""
    reader = csv.DictReader(io.StringIO(text, newline=""))
    missing = [column for column in REQUIRED_COLUMNS if column not in (reader.fieldnames or [])]
    if missing:
        raise EncounterImportError(f"line 1: the table has no column {', '.join(missing)}")
    rows: list[TableRow] = []
    seen: set[int] = set()
    for record in reader:
        line = reader.line_num
        if any(value is None for value in record.values()):
            raise EncounterImportError(f"line {line}: the row has fewer cells than the header")
        name = " ".join((record["Name_lang"] or "").split())
        if not name:
            raise EncounterImportError(f"line {line}: Name_lang is empty")
        row = TableRow(_int_cell(line, record, "ID"), name, _int_cell(line, record, "MapID"),
                       _int_cell(line, record, "DifficultyID"), _int_cell(line, record, "OrderIndex"))
        if row.encounter_id in seen:
            raise EncounterImportError(f"line {line}: duplicate ID {row.encounter_id}")
        seen.add(row.encounter_id)
        rows.append(row)
    return rows


def select_rows(rows: Iterable[TableRow], instance_ids: Set[int]) -> tuple[list[TableRow], list[Skip]]:
    """The rows that become boss checks, sorted ``(map, OrderIndex, ID)``, and every row that is left out."""
    kept: list[TableRow] = []
    skips: list[Skip] = []
    for row in rows:
        if row.map_id not in instance_ids:
            reason = "map-not-in-instances"
        elif row.difficulty_id not in KEPT_DIFFICULTIES:
            reason = f"difficulty:{row.difficulty_id}"
        elif row.encounter_id in EXCLUDED:
            reason = f"excluded:{EXCLUDED[row.encounter_id]}"
        else:
            kept.append(row)
            continue
        skips.append(Skip(row.encounter_id, row.name, row.map_id, reason))
    kept.sort(key=lambda row: (row.map_id, row.order_index, row.encounter_id))
    return kept, skips


def _header_comments(build: str, table_sha256: str) -> list[str]:
    kept = ", ".join(str(difficulty) for difficulty in sorted(KEPT_DIFFICULTIES))
    excluded = "; ".join(f"{encounter_id} {reason}" for encounter_id, reason in sorted(EXCLUDED.items()))
    return [
        "GENERATED by tools/import_encounters.py - do not edit; re-run the import instead.",
        f"Source: Blizzard client table DungeonEncounter, WoW Forever build {build}, exported from wago.tools "
        f"({_WAGO_URL}{build}); tools/data/wago/DungeonEncounter.{build}.csv sha256 {table_sha256}.",
        "encounter_id is DungeonEncounter.ID (the ENCOUNTER_END id; live-confirmed for 3493 Faldrim Anvilmar, "
        "github.com/robpaolella/bureaucracy-forever/issues/335); instance_id is DungeonEncounter.MapID and must be "
        "in instances.csv.",
        f"Kept: rows whose DifficultyID is {kept} (plan 026, D1; unconfirmed in game). Left out by hand: {excluded} "
        "(plan 026, D3). The import report lists every row that was left out.",
    ]


def render_encounters_csv(rows: list[TableRow], build: str, table_sha256: str) -> str:
    return render_csv(_header_comments(build, table_sha256), ENCOUNTER_COLUMNS,
                      [(row.encounter_id, row.name, row.map_id, FIRST_RELEASE) for row in rows])


def build_report(kept: list[TableRow], skips: list[Skip], build: str) -> str:
    lines = [f"DungeonEncounter import, build {build}: {len(kept)} encounters kept, {len(skips)} rows left out", "",
             "1. Encounters per instance"]
    per_map = Counter(row.map_id for row in kept)
    lines += [f"  {map_id}  {count}" for map_id, count in sorted(per_map.items())]
    lines += ["", "2. Rows left out"]
    by_reason: dict[str, list[Skip]] = {}
    for skip in skips:
        by_reason.setdefault(skip.reason, []).append(skip)
    for reason in sorted(by_reason, key=lambda value: (value.split(":", 1)[0], value)):
        group = sorted(by_reason[reason], key=lambda skip: (skip.map_id, skip.encounter_id))
        lines.append(f"  {reason}: {len(group)}")
        lines += [f"    {skip.encounter_id}  {skip.name}  map {skip.map_id}" for skip in group]
    return "\n".join(lines) + "\n"


def shipped_data_files() -> dict[str, str]:
    """The shipped CSV texts with an empty encounters file: the encounters are what is being generated."""
    files = data_loader.read_shipped_files()
    files["encounters.csv"] = render_csv([], ENCOUNTER_COLUMNS, [])
    return files


def run_import(table_path: Path, data_files: Mapping[str, str]) -> tuple[str, str]:
    """Read the table and build the encounters.csv text and the report text."""
    build = table_build(table_path)
    raw = table_path.read_bytes()
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as error:
        raise EncounterImportError(f"{table_path.name}: not UTF-8 text ({error})") from None
    game_data = data_loader.parse_game_data(dict(data_files))
    kept, skips = select_rows(read_table(text), {instance.instance_id for instance in game_data.instances})
    csv_text = render_encounters_csv(kept, build, hashlib.sha256(raw).hexdigest())
    try:
        data_loader.parse_game_data({**data_files, "encounters.csv": csv_text})
    except data_loader.DataError as error:
        raise EncounterImportError(f"the generated encounters fail validation: {error}") from None
    return csv_text, build_report(kept, skips, build)


def _check(path: Path, text: str) -> bool:
    current = path.read_text(encoding="utf-8") if path.is_file() else None
    if current != text:
        print(f"error: {path} differs from the DungeonEncounter import; run tools/import_encounters.py",
              file=sys.stderr)
        return False
    print(f"{path} matches the DungeonEncounter import")
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--table", type=Path, default=DEFAULT_TABLE,
                        help=f"wago.tools DungeonEncounter export (default {DEFAULT_TABLE.relative_to(ROOT)})")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT,
                        help="encounters.csv to write or, with --check, compare")
    parser.add_argument("--report", type=Path, default=DEFAULT_REPORT, help="review report to write")
    parser.add_argument("--check", action="store_true", help="write nothing; exit 1 if the CSV differs from the import")
    args = parser.parse_args(argv)
    try:
        csv_text, report = run_import(args.table, shipped_data_files())
    except (EncounterImportError, data_loader.DataError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    if args.check:
        return 0 if _check(args.out, csv_text) else 1
    args.out.write_text(csv_text, encoding="utf-8", newline="")
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(report, encoding="utf-8")
    count = sum(1 for line in csv_text.splitlines() if not line.startswith("#")) - 1  # minus the column header
    print(f"{count} encounters written to {args.out.name}; report in {args.report}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
