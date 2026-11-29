"""Generates recipes.csv and recipe_sources.csv from the Forever database of AllTheThings (dev-time only).

    bash scripts/fetch_att.sh
    python tools/import_recipes.py [--att-root DIR] [--recipes FILE] [--sources FILE] [--report FILE] [--check]

Same input as tools/import_att.py (ATT at the commit in tools/att_version.txt, Lua parsed as data by tools/att_lua.py,
never executed) and the same helpers. A profession recipe becomes a check when the player can learn it from a
trainer, a vendor or a fixed drop; world drops, quests, reputation or currency vendors, holidays, events and anything
ATT gives no place for are left out. Everything left out is listed in data_capture/recipe_report.txt.
See docs/plans/017-recipe-checks.md for the rules.
"""
import argparse
import csv
import io
import re
import sys
from collections import Counter, defaultdict
from collections.abc import Iterable, Iterator, Mapping
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Any

import att_lua
import import_att as att
from _apworld import ROOT
from _csvout import RECIPE_COLUMNS, RECIPE_SOURCE_COLUMNS, render_csv

data_loader = att.data_loader

DEFAULT_RECIPES_OUT = ROOT / "apworld" / "wow_forever" / "data" / "recipes.csv"
DEFAULT_SOURCES_OUT = ROOT / "apworld" / "wow_forever" / "data" / "recipe_sources.csv"
DEFAULT_REPORT = ROOT / "data_capture" / "recipe_report.txt"

FIRST_RELEASE = 1
SKILL_LEVEL_FILE = Path(".config") / "exports" / "Skill Level Requirements.lua"
STRUCTURES_DIR = Path(".config") / "structures"
PROFESSION_DB_DIR = "profession db"
ITEM_SPELL_TRIGGER = "6"  # ItemEffect.TriggerType 6: the item teaches its spell ("Learn")
TRAINER_GROUPS = frozenset({"APPRENTICE", "JOURNEYMAN", "EXPERT", "ARTISAN", "APPRENTICE_JOURNEYMAN"})
VENDOR_HEADERS = frozenset({"VENDORS"})
DROP_HEADERS = frozenset({"ZONE_DROPS", "RARES", "TREASURES"})
# The six capitals: always open (no zone item), with the side that can reach them. Resolved through ATT's MAP constants.
CITY_FACTIONS = {"STORMWIND_CITY": "alliance", "IRONFORGE": "alliance", "DARNASSUS": "alliance",
                 "ORGRIMMAR": "horde", "UNDERCITY": "horde", "THUNDER_BLUFF": "horde"}

_SECTION = re.compile(r"^-- ([A-Za-z][A-Za-z ]*)$")
_RECIPE_LINE = re.compile(r"^\s*\[(\d+)\]\s*=\s*(\d+),?\s*--\s*(.+?)\s*$")
_DB_SECTION = re.compile(r"^--- ([A-Z0-9 ]+?)(?: ---)?\s*$")
_DB_SPELL = re.compile(r"^i\(0,\s*(\d+)\)")
_NAME_NOISE = re.compile(r"[^a-z0-9]+")


@dataclass(frozen=True)
class MasterRecipe:
    spell_id: int
    skill_line_id: int
    name: str
    learned_at: int


@dataclass(frozen=True)
class SourceRow:
    spell_id: int
    source: str
    ui_map_id: int
    instance_id: int
    faction: str

    @property
    def sort_key(self) -> tuple:
        return self.spell_id, self.source, self.ui_map_id, self.instance_id, self.faction


@dataclass(frozen=True)
class Skip:
    """A recipe, or one place that teaches it, that is left out; ``reason`` is ``category`` or ``category:detail``."""
    spell_id: int | None
    name: str
    reason: str
    where: str = ""

    @property
    def category(self) -> str:
        return self.reason.split(":", 1)[0]


@dataclass
class Trainers:
    """Spells a trainer teaches, with the groups of ATT's structures files (which hold items as well)."""
    spells: set[int] = field(default_factory=set)
    groups: dict[str, Any] = field(default_factory=dict)  # "ALCHEMY_RECIPES.EXPERT" -> the group's content
    skips: list[Skip] = field(default_factory=list)


@dataclass
class ImportResult:
    recipes: list[MasterRecipe]
    sources: list[SourceRow]
    skips: list[Skip]
    suffixed: set[int]
    sha: str
    build: str


# --- the master list ------------------------------------------------------------------------------------------

def read_master_list(text: str, professions: Mapping[str, int]) -> tuple[list[MasterRecipe], list[Skip]]:
    """Every recipe line of ATT's Skill Level Requirements export, per profession section.

    ``professions`` maps lower-case profession names to skill lines. Rank spells and anything learned at skill 0
    (the profession itself, Find Herbs, Smelting) are not recipes; a section that is no profession is reported."""
    recipes: list[MasterRecipe] = []
    skips: list[Skip] = []
    skill_line: int | None = None
    section = ""
    seen: set[int] = set()
    for line in text.splitlines():
        header = _SECTION.match(line)
        if header:
            section = header[1]
            skill_line = professions.get(section.lower())
            if skill_line is None:
                skips.append(Skip(None, section, "unknown-section"))
            continue
        match = _RECIPE_LINE.match(line)
        if not match or skill_line is None or att._SKILL_RANK_LINE.match(line):
            continue
        spell_id, learned_at, name = int(match[1]), int(match[2]), " ".join(match[3].split())[:att.MAX_NAME_LENGTH]
        if learned_at == 0:
            skips.append(Skip(spell_id, name, "learned-at-0"))
        elif spell_id >= data_loader.ids.CATEGORY_SIZE:
            skips.append(Skip(spell_id, name, "id-out-of-range"))
        elif spell_id in seen:
            skips.append(Skip(spell_id, name, "duplicate"))
        else:
            seen.add(spell_id)
            recipes.append(MasterRecipe(spell_id, skill_line, name, learned_at))
    return recipes, skips


def read_skill_line_abilities(text: str) -> dict[tuple[int, int], set[int]]:
    """(skill line, spell) -> the AcquireMethod values of its SkillLineAbility rows."""
    abilities: dict[tuple[int, int], set[int]] = defaultdict(set)
    for row in csv.DictReader(io.StringIO(text)):
        abilities[int(row["SkillLine"]), int(row["Spell"])].add(int(row["AcquireMethod"]))
    return abilities


def filter_by_abilities(recipes: list[MasterRecipe],
                        abilities: Mapping[tuple[int, int], set[int]]) -> tuple[list[MasterRecipe], list[Skip]]:
    """Keep recipes the game lists on their skill line, and drop the ones it grants by itself (AcquireMethod != 0)."""
    kept: list[MasterRecipe] = []
    skips: list[Skip] = []
    for recipe in recipes:
        methods = abilities.get((recipe.skill_line_id, recipe.spell_id))
        if methods is None:
            skips.append(Skip(recipe.spell_id, recipe.name, "not-on-skill-line"))
        elif 0 not in methods:
            skips.append(Skip(recipe.spell_id, recipe.name, "auto-learned"))
        else:
            kept.append(recipe)
    return kept, skips


def read_item_spells(item_effects: str, effects: str, wanted: Iterable[int]) -> dict[int, list[int]]:
    """Recipe item -> the wanted spells it teaches (ItemXItemEffect, then ItemEffect with TriggerType 6)."""
    wanted_set = set(wanted)
    effect_spell = {int(row["ID"]): int(row["SpellID"]) for row in csv.DictReader(io.StringIO(effects))
                    if row["TriggerType"] == ITEM_SPELL_TRIGGER and int(row["SpellID"]) in wanted_set}
    items: dict[int, list[int]] = defaultdict(list)
    for row in csv.DictReader(io.StringIO(item_effects)):
        spell = effect_spell.get(int(row["ItemEffectID"]))
        if spell is not None and spell not in items[int(row["ItemID"])]:
            items[int(row["ItemID"])].append(spell)
    return dict(items)


# --- trainers -------------------------------------------------------------------------------------------------

def _fields(call: att_lua.AttCall) -> Mapping[str, Any]:
    return call.args[1] if len(call.args) > 1 and isinstance(call.args[1], dict) else {}


def read_structure_trainers(files: Iterable[Path], version: tuple[int, int, int]) -> Trainers:
    """Spells of the rank groups (APPRENTICE ... ARTISAN) in ATT's profession structures: ``r(spell)`` without a
    ``rank`` field. Specialisation groups are left out (they need a specialisation the character may not take)."""
    trainers = Trainers()
    for path in files:
        try:
            nodes = att_lua.parse_file(path)
        except att_lua.AttParseError as error:
            raise att.AttImportError(str(error)) from None
        except UnicodeDecodeError:
            raise att.AttImportError(f"{path} is not valid UTF-8") from None
        for node in nodes:
            if not (isinstance(node, att_lua.AttAssign) and len(node.targets) == 1 and node.values
                    and isinstance(node.values[0], dict)):
                continue
            for key, group in node.values[0].items():
                trainers.groups[f"{node.targets[0]}.{key}"] = group
                for call in att_lua.iter_calls(group, "r"):
                    if not call.args or not isinstance(call.args[0], int) or "rank" in _fields(call):
                        continue
                    name = " ".join((call.comment or "").split())
                    if key not in TRAINER_GROUPS:
                        trainers.skips.append(Skip(call.args[0], name, f"trainer-group:{key}", path.name))
                    elif att.timeline_exclusion(_fields(call).get("timeline"), version):
                        trainers.skips.append(Skip(call.args[0], name, "trainer-timeline", path.name))
                    else:
                        trainers.spells.add(call.args[0])
    return trainers


def read_profession_db_trainers(directory: Path) -> set[int]:
    """Spells under ``--- TRAINER ---`` in ATT's per-profession recipe lists (``i(0, spell)``). They cover
    Cooking and the Mining smelts, which the structures files do not have. Read as text, never run."""
    spells: set[int] = set()
    for path in sorted(directory.glob("*.lua")):
        section = ""
        for line in att._read(path).splitlines():
            header = _DB_SECTION.match(line)
            if header:
                section = header[1]
                continue
            match = _DB_SPELL.match(line)
            if match and section == "TRAINER":
                spells.add(int(match[1]))
    return spells


# --- items ----------------------------------------------------------------------------------------------------

@dataclass(frozen=True)
class _Context:
    header: str | None = None  # nearest named header, e.g. VENDORS
    in_quest: bool = False
    in_item: bool = False
    npc_races: Any = None
    instance: str | None = None  # comment name of the enclosing instance
    chain: tuple[Mapping[str, Any], ...] = ()  # field tables of every enclosing call


@dataclass(frozen=True)
class Occurrence:
    """One ``i(item)`` of a recipe item in an ATT file, with what it sits in."""
    item_id: int
    fields: Mapping[str, Any]
    line: int
    context: _Context


def _child_context(call: att_lua.AttCall, context: _Context) -> _Context:
    fields = _fields(call)
    changes: dict[str, Any] = {"chain": (*context.chain, fields)} if fields else {}
    first = call.args[0] if call.args else None
    if call.name == "n" and isinstance(first, att_lua.AttName):
        changes["header"] = first.dotted
    elif call.name == "n" and isinstance(first, int):
        changes["npc_races"] = fields.get("races")
    elif call.name == "q":
        changes["in_quest"] = True
    elif call.name == "i":
        changes["in_item"] = True
    elif call.name in ("instanceroot", "inst"):
        changes["instance"] = call.comment
    return replace(context, **changes) if changes else context


def find_occurrences(nodes: Iterable[Any], recipe_items: Iterable[int],
                     groups: Mapping[str, Any]) -> Iterator[Occurrence]:
    """Every ``i(item)`` of one of ``recipe_items`` below ``nodes``. A reference to a group of the structures files
    (``groups = ALCHEMY_RECIPES.EXPERT``) is read as that group's content, where it is written."""
    wanted = frozenset(recipe_items)

    def walk(node: Any, context: _Context, active: frozenset[str]) -> Iterator[Occurrence]:
        if isinstance(node, att_lua.AttName):
            if node.dotted in groups and node.dotted not in active:
                yield from walk(groups[node.dotted], context, active | {node.dotted})
            return
        if isinstance(node, att_lua.AttCall):
            if node.name == "i" and node.args and node.args[0] in wanted:
                yield Occurrence(node.args[0], _fields(node), node.line, context)
            children: Any = node.args
            context = _child_context(node, context)
        elif isinstance(node, dict):
            children = node.values()
        elif isinstance(node, att_lua.AttAssign):
            children = node.values
        elif isinstance(node, list):
            children = node
        else:
            return
        for child in children:
            yield from walk(child, context, active)

    for node in nodes:
        yield from walk(node, _Context(), frozenset())


def _name_key(name: str) -> str:
    """An instance name as a comparison key: ``The Temple of Atal'Hakkar`` and ``Temple of Atal'hakkar`` agree."""
    key = _NAME_NOISE.sub("", name.lower())
    return key.removeprefix("the")


@dataclass
class Places:
    """What the occurrences are resolved against."""
    zones: Mapping[int, Any]  # zones.csv zones
    cities: Mapping[int, str]  # city map id -> the side that can reach it
    instances: Mapping[str, Any]  # name key -> instances.csv instance
    version: tuple[int, int, int]


def _costs_currency(fields: Mapping[str, Any]) -> bool:
    """The item is bought with a currency (``cost = {{ "c", id, amount }}``), not gold or items."""
    cost = fields.get("cost")
    return isinstance(cost, list) and any(isinstance(price, list) and price and price[0] == "c" for price in cost)


def _row_reason(occurrence: Occurrence, version: tuple[int, int, int]) -> str | None:
    """Why the place is no source, in any file: a quest, the timeline, or a gate the logic does not model."""
    context = occurrence.context
    if context.in_quest:
        return "quest"
    if context.in_item:
        return "contained-in-item"
    for fields in (*context.chain, occurrence.fields):
        if "u" in fields:
            return "unobtainable"
        timeline = att.timeline_exclusion(fields.get("timeline"), version)
        if timeline:
            return f"timeline:{timeline}"
        if "minReputation" in fields or "maxReputation" in fields:
            return "reputation"
        if "classes" in fields:
            return "class-restricted"
        if _costs_currency(fields):
            return "currency"
    return None


def _races_faction(occurrence: Occurrence) -> str | None:
    """The side the NPC or the item is limited to, ``both`` without limit, None for a narrower race set."""
    sides = set()
    for races in (occurrence.context.npc_races, occurrence.fields.get("races")):
        if races is None:
            continue
        side = att._race_faction(races)
        if side == "restricted":
            return None
        sides.add(side)
    if len(sides) > 1:
        return None
    return sides.pop() if sides else "both"


def _merge_factions(*sides: str) -> str | None:
    """The one side left when ``both`` is ignored; None when the places need different sides."""
    wanted = set(sides) - {"both"}
    if len(wanted) > 1:
        return None
    return wanted.pop() if wanted else "both"


def zone_row(spell_id: int, occurrence: Occurrence, map_id: att.MapRef | None, places: Places) -> SourceRow | str:
    """The vendor or drop row of an occurrence in a zone file, or why it is left out."""
    header = occurrence.context.header
    if map_id is None:
        return "outside-maproot"
    reason = _row_reason(occurrence, places.version)
    if reason:
        return reason
    if header in VENDOR_HEADERS:
        source = "vendor"
    elif header in DROP_HEADERS:
        source = "drop"
    else:
        return f"header:{header}"
    if map_id in places.zones:
        ui_map_id, place_side = map_id, places.zones[map_id].faction
    elif map_id in places.cities:
        ui_map_id, place_side = 0, places.cities[map_id]
    else:
        return "zone-not-in-data"
    races_side = _races_faction(occurrence)
    if races_side is None:
        return "race-restricted"
    faction = _merge_factions(place_side, races_side)
    if faction is None:
        return "faction-mismatch"
    return SourceRow(spell_id, source, ui_map_id, 0, faction)


def instance_row(spell_id: int, occurrence: Occurrence, file_name: str, places: Places) -> SourceRow | str:
    """The instance_drop row of an occurrence in a dungeon or raid file, or why it is left out."""
    instance = next((places.instances[key] for key in (_name_key(occurrence.context.instance or ""),
                                                       _name_key(file_name)) if key in places.instances), None)
    if instance is None:
        return "instance-not-in-data"
    reason = _row_reason(occurrence, places.version)
    if reason:
        return reason
    faction = _races_faction(occurrence)
    if faction is None:
        return "race-restricted"
    return SourceRow(spell_id, "instance_drop", 0, instance.instance_id, faction)


def _ats_files(att_root: Path) -> list[Path]:
    """Every ATT database file that can place a recipe item; dot folders and the recipe lists are not."""
    return sorted((path for path in att_root.glob("**/*.lua")
                   if not any(part.startswith(".") or part == PROFESSION_DB_DIR
                              for part in path.relative_to(att_root).parts)),
                  key=lambda path: path.relative_to(att_root).as_posix())


def _maproot_ref(node: Any, maps: Mapping[str, int]) -> att.MapRef | None:
    if isinstance(node, att_lua.AttCall) and node.name == "maproot":
        leading = att._leading_maps(node.args, maps)
        return leading[-1] if leading else None
    return None


def collect_item_sources(att_root: Path, item_spells: Mapping[int, list[int]], groups: Mapping[str, Any],
                         maps: Mapping[str, int], places: Places) -> tuple[list[SourceRow], list[Skip]]:
    """The vendor, drop and instance_drop rows of every recipe item, and every occurrence that gave none."""
    rows: list[SourceRow] = []
    skips: list[Skip] = []
    for path in _ats_files(att_root):
        relative = path.relative_to(att_root)
        area, shown = relative.parts[0], relative.as_posix()
        try:
            nodes = att_lua.parse_file(path)
        except att_lua.AttParseError as error:
            raise att.AttImportError(str(error)) from None
        except UnicodeDecodeError:
            raise att.AttImportError(f"{shown} is not valid UTF-8") from None
        for node in nodes:
            map_ref = _maproot_ref(node, maps) if area == "zones" else None
            for occurrence in find_occurrences([node], item_spells, groups):
                for spell_id in item_spells[occurrence.item_id]:
                    if area == "zones":
                        result = zone_row(spell_id, occurrence, map_ref, places)
                    elif area == "dungeons & raids":
                        result = instance_row(spell_id, occurrence, path.stem, places)
                    elif area == "world drops":
                        result = "world-drop"
                    else:
                        result = f"other:{area}"
                    where = f"{shown}:{occurrence.line}"
                    if isinstance(result, SourceRow):
                        rows.append(result)
                    else:
                        skips.append(Skip(spell_id, "", result, where))
    return rows, skips


# --- putting it together --------------------------------------------------------------------------------------

def assign_suffixes(recipes: list[MasterRecipe], professions: Mapping[int, Any]) -> set[int]:
    """Spells whose location name (``Learn <profession>: <name>``) another recipe has too: they get ``(#spell)``."""
    names = Counter((recipe.skill_line_id, recipe.name) for recipe in recipes)
    return {recipe.spell_id for recipe in recipes if names[recipe.skill_line_id, recipe.name] > 1}


def build_rows(master: list[MasterRecipe], sources: list[SourceRow],
               skips: list[Skip]) -> tuple[list[MasterRecipe], list[SourceRow], list[Skip]]:
    """Recipes with at least one source, ordered by skill line, skill and spell, with their distinct sources; the
    other recipes are reported."""
    have_source = {row.spell_id for row in sources}
    left_out: dict[int, set[str]] = defaultdict(set)
    for skip in skips:
        if skip.spell_id is not None:
            left_out[skip.spell_id].add(skip.category)
    kept = sorted((recipe for recipe in master if recipe.spell_id in have_source),
                  key=lambda recipe: (recipe.skill_line_id, recipe.learned_at, recipe.spell_id))
    dropped = [Skip(recipe.spell_id, recipe.name,
                    "no-source:" + (", ".join(sorted(left_out[recipe.spell_id])) or "no place in ATT"))
               for recipe in master if recipe.spell_id not in have_source]
    return kept, sorted(set(sources), key=lambda row: row.sort_key), dropped


def render_recipes_csv(recipes: Iterable[MasterRecipe], suffixed: set[int], sha: str, build: str) -> str:
    comments = [
        "GENERATED by tools/import_recipes.py - do not edit; re-run the import instead.",
        "Source: AllTheThings (github.com/ATTWoWAddon/AllTheThings, MIT, AllTheThings contributors), "
        f".contrib/.db/forever, commit {sha}, build {build}.",
        "learned_at is the skill ATT's Skill Level Requirements export gives; release is 1 for every row. "
        "Where each recipe is learned: recipe_sources.csv. Exclusions: data_capture/recipe_report.txt.",
    ]
    return render_csv(comments, RECIPE_COLUMNS, [
        (recipe.spell_id, recipe.skill_line_id, recipe.name, recipe.learned_at, FIRST_RELEASE,
         f"(#{recipe.spell_id})" if recipe.spell_id in suffixed else "") for recipe in recipes])


def render_sources_csv(sources: Iterable[SourceRow], sha: str, build: str) -> str:
    comments = [
        "GENERATED by tools/import_recipes.py - do not edit; re-run the import instead.",
        "Source: AllTheThings (github.com/ATTWoWAddon/AllTheThings, MIT, AllTheThings contributors), "
        f".contrib/.db/forever, commit {sha}, build {build}.",
        "ui_map_id 0: a trainer, or a capital city (always open); instance_id is set for instance_drop only.",
    ]
    return render_csv(comments, RECIPE_SOURCE_COLUMNS, [
        (row.spell_id, row.source, row.ui_map_id, row.instance_id, row.faction, FIRST_RELEASE) for row in sources])


# --- report ---------------------------------------------------------------------------------------------------

def build_report(result: ImportResult, game_data: Any, master_count: int) -> str:
    professions = game_data.professions_by_id
    sources_of: dict[int, set[str]] = defaultdict(set)
    for row in result.sources:
        sources_of[row.spell_id].add(row.source)
    kinds = ("trainer", "vendor", "drop", "instance_drop")
    lines = [f"Recipe import report: commit {result.sha}, build {result.build}",
             f"{master_count} recipe spells in ATT's Skill Level Requirements, {len(result.recipes)} kept, "
             f"{len(result.sources)} source rows.", "",
             "1. Recipes per profession and source (a recipe counts once per source kind it has)",
             f"  {'profession':<16}{'recipes':>8}" + "".join(f"{kind:>15}" for kind in kinds)]
    totals: Counter = Counter()
    for line_id, profession in professions.items():
        mine = [recipe for recipe in result.recipes if recipe.skill_line_id == line_id]
        counts = {kind: sum(1 for recipe in mine if kind in sources_of[recipe.spell_id]) for kind in kinds}
        totals.update(counts)
        totals["recipes"] += len(mine)
        lines.append(f"  {profession.name:<16}{len(mine):>8}" + "".join(f"{counts[kind]:>15}" for kind in kinds))
    lines.append(f"  {'total':<16}{totals['recipes']:>8}" + "".join(f"{totals[kind]:>15}" for kind in kinds))
    lines += ["", "  By the sources option: trainer = trainer; vendor = vendor; drop = drop + instance_drop."]
    by_reason: dict[str, list[Skip]] = defaultdict(list)
    for skip in result.skips:
        by_reason[skip.category].append(skip)
    lines += ["", "2. Left out, by reason (a recipe can have several places left out and still be kept)"]
    for reason, items in sorted(by_reason.items(), key=lambda pair: (-len(pair[1]), pair[0])):
        lines.append(f"  {reason}: {len(items)}")
    for reason, items in sorted(by_reason.items()):
        lines += ["", f"  [{reason}]"]
        for skip in sorted(items, key=lambda skip: (skip.spell_id or 0, skip.reason, skip.where)):
            detail = f"  ({skip.reason})" if ":" in skip.reason else ""
            place = f"  {skip.where}" if skip.where else ""
            lines.append(f"    {skip.spell_id or '-'}  {skip.name}{detail}{place}")
    lines += ["", f"3. Duplicate location names: {len(result.suffixed)} recipes share a name with another of their "
              "profession and get a (#spell) suffix"]
    return "\n".join(lines) + "\n"


# --- driver ---------------------------------------------------------------------------------------------------

def shipped_data_files() -> dict[str, str]:
    """The shipped CSV texts with empty recipe files: the recipes are what is being generated."""
    files = data_loader.read_shipped_files()
    files["recipes.csv"] = render_csv([], RECIPE_COLUMNS, [])
    files["recipe_sources.csv"] = render_csv([], RECIPE_SOURCE_COLUMNS, [])
    return files


def _names_by_key(data: Any) -> dict[str, Any]:
    instances: dict[str, Any] = {}
    for instance in data.instances:
        if instances.setdefault(_name_key(instance.name), instance) is not instance:
            raise att.AttImportError(f"instances.csv: '{instance.name}' reads like another instance name")
    return instances


def _city_ids(maps: Mapping[str, int]) -> dict[int, str]:
    missing = sorted(name for name in CITY_FACTIONS if name not in maps)
    if missing:
        raise att.AttImportError(f"maps.lua has no MAP.{', MAP.'.join(missing)}")
    return {maps[name]: side for name, side in CITY_FACTIONS.items()}


def run_import(att_root: Path, data_files: dict[str, str], sha: str) -> tuple[ImportResult, Any, int]:
    """Read ATT and build the recipe rows. Returns the result, the game data and the number of recipe spells read."""
    if not att_root.is_dir():
        raise att.AttImportError(f"{att_root} not found: run scripts/fetch_att.sh")
    config = att_root / ".config"
    game_data = data_loader.parse_game_data(data_files)
    build = att.wago_build(att_root)
    wago = config / ".wago"
    maps = att.load_maps(att._read(config / "constants" / "maps.lua"))
    version = att.build_version(build)
    professions = {profession.name.lower(): line for line, profession in game_data.professions_by_id.items()}
    master, skips = read_master_list(att._read(att_root / SKILL_LEVEL_FILE), professions)
    master_count = len(master)
    abilities = read_skill_line_abilities(att._read(wago / f"SkillLineAbility.{build}.csv"))
    master, ability_skips = filter_by_abilities(master, abilities)
    skips += ability_skips
    spells = {recipe.spell_id for recipe in master}
    trainers = read_structure_trainers(sorted((att_root / STRUCTURES_DIR).glob("*.lua")), version)
    skips += [skip for skip in trainers.skips if skip.spell_id in spells]
    trainer_spells = (trainers.spells | read_profession_db_trainers(att_root / PROFESSION_DB_DIR)) & spells
    sources = [SourceRow(spell, "trainer", 0, 0, "both") for spell in sorted(trainer_spells)]
    item_spells = read_item_spells(att._read(wago / f"ItemXItemEffect.{build}.csv"),
                                   att._read(wago / f"ItemEffect.{build}.csv"), spells)
    places = Places(game_data.zones_by_id, _city_ids(maps), _names_by_key(game_data), version)
    rows, item_skips = collect_item_sources(att_root, item_spells, trainers.groups, maps, places)
    sources += rows
    names = {recipe.spell_id: recipe.name for recipe in master}
    skips += [replace(skip, name=names[skip.spell_id]) for skip in item_skips]
    kept, kept_sources, dropped = build_rows(master, sources, skips)
    result = ImportResult(kept, kept_sources, skips + dropped, assign_suffixes(kept, game_data.professions_by_id),
                          sha, build)
    try:
        data_loader.parse_game_data({**data_files,
                                     "recipes.csv": render_recipes_csv(kept, result.suffixed, sha, build),
                                     "recipe_sources.csv": render_sources_csv(kept_sources, sha, build)})
    except data_loader.DataError as error:
        raise att.AttImportError(f"the generated recipes fail validation: {error}") from None
    return result, game_data, master_count


def _check(path: Path, text: str) -> bool:
    current = path.read_text(encoding="utf-8") if path.is_file() else None
    if current != text:
        print(f"error: {path} differs from the ATT import; run tools/import_recipes.py", file=sys.stderr)
        return False
    print(f"{path} matches the ATT import")
    return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--att-root", type=Path,
                        help=f"ATT's forever database (default {att.DEFAULT_ATT_ROOT.relative_to(ROOT)})")
    parser.add_argument("--recipes", type=Path, default=DEFAULT_RECIPES_OUT,
                        help="recipes.csv to write or, with --check, to compare")
    parser.add_argument("--sources", type=Path, default=DEFAULT_SOURCES_OUT,
                        help="recipe_sources.csv to write or, with --check, to compare")
    parser.add_argument("--report", type=Path, default=DEFAULT_REPORT, help="review report to write")
    parser.add_argument("--check", action="store_true", help="write nothing; exit 1 if a CSV differs from the import")
    args = parser.parse_args(argv)
    try:
        sha = att.pinned_sha()
        if not att._SHA.fullmatch(sha):
            raise att.AttImportError(f"{att.ATT_VERSION_FILE} must hold a 40-character commit hash")
        if args.att_root is None:
            att.check_checkout(sha)
        att_root = args.att_root or att.DEFAULT_ATT_ROOT
        result, game_data, master_count = run_import(att_root, shipped_data_files(), sha)
        recipes_text = render_recipes_csv(result.recipes, result.suffixed, sha, result.build)
        sources_text = render_sources_csv(result.sources, sha, result.build)
        if args.check:
            matches = [_check(args.recipes, recipes_text), _check(args.sources, sources_text)]
            return 0 if all(matches) else 1
        report = build_report(result, game_data, master_count)
    except (att.AttImportError, data_loader.DataError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    args.recipes.write_text(recipes_text, encoding="utf-8", newline="")
    args.sources.write_text(sources_text, encoding="utf-8", newline="")
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(report, encoding="utf-8")
    print(f"{len(result.recipes)} recipes and {len(result.sources)} sources written to {args.recipes.name} and "
          f"{args.sources.name}; report in {args.report}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
