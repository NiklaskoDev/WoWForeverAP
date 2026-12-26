"""Builders shared by the recorder importer tests: recorder files, merged recordings and a small shipped data set."""
from pathlib import Path
from types import SimpleNamespace

import _recorder
import _recorder_review
from worlds.wow_forever.client.lua_table import render

BUILD = 71619
SCHEMA_FIXTURE = Path(__file__).resolve().parent.parent / "addon" / "spec" / "fixtures" / "recorder_schema.lua"


def dataset(**tables):
    """One locale's data as the addon writes it."""
    return {"builds": {BUILD: {"version": "1.60.1", "toc": 16001}}, "sources": {}, **tables}


def write_recorder(path: Path, locales: dict, schema: int = 1) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(render("WoWForeverAP_RecorderDB", {"schema": schema, "locales": locales}), encoding="utf-8")
    return path


def merged_of(tmp_path: Path, locales: dict) -> _recorder.Merged:
    """Writes the locales into a recorder file and reads and merges it back, as the tool does."""
    return _recorder.merge(_recorder.read_inputs([write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", locales)]))


def shipped(**tables):
    """A stand-in for the shipped GameData: only the tables a test gives, every other one empty."""
    names = ("zones", "quests", "encounters", "instances", "discoveries", "professions", "profession_tiers",
             "recipes", "reputations", "pvp_milestones")
    data = {name: tuple(tables.get(name, ())) for name in names}
    sources = {}
    for source in tables.get("recipe_sources", ()):
        sources.setdefault(source.spell_id, []).append(source)
    return SimpleNamespace(
        **data, recipe_sources_by_spell=sources,
        zones_by_id={zone.ui_map_id: zone for zone in data["zones"]},
        quests_by_id={quest.quest_id: quest for quest in data["quests"]},
        encounters_by_id={row.encounter_id: row for row in data["encounters"]},
        instances_by_id={row.instance_id: row for row in data["instances"]},
        discoveries_by_id={row.area_id: row for row in data["discoveries"]},
        professions_by_id={row.skill_line_id: row for row in data["professions"]},
        recipes_by_id={row.spell_id: row for row in data["recipes"]})


def rows_of(tmp_path: Path, tables: dict, data=None, locale: str = "enUS"):
    """(merged, rows) of one dataset in ``locale``."""
    merged = merged_of(tmp_path, {locale: dataset(**tables)})
    return merged, _recorder_review.build_rows(merged, data or shipped())


def row(**fields):
    return SimpleNamespace(**fields)
