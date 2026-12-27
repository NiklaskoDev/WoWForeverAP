"""compare_report.txt: how the recording lines up with the shipped CSVs. Per table it lists what the recording
confirms, what differs (``<id> <column>: shipped -> recorded``), what is new, and how many shipped rows it did not
see. Nothing is changed in the apworld data."""
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from _recorder import Merged, id_map, is_number
from _recorder_review import Rows, side_of

ARROW = "->"
MAX_LISTED = 200


@dataclass
class Section:
    """The result of comparing one table."""
    title: str
    total: int
    confirmed: int = 0
    different: list[str] = field(default_factory=list)
    new: list[str] = field(default_factory=list)
    extra: dict[str, list[str]] = field(default_factory=dict)
    seen: int = 0
    different_rows: int = 0

    def check(self, row: Any, columns: list[tuple[str, Any, Any]]) -> None:
        """Compare the (column, shipped, recorded) triples of one shipped row. A recorded value of None says
        nothing and is skipped; a row with no comparable column counts as not seen."""
        compared = [(column, shipped, recorded) for column, shipped, recorded in columns if recorded is not None]
        if not compared:
            return
        wrong = [f"{row} {column}: {shipped} {ARROW} {recorded}"
                 for column, shipped, recorded in compared if shipped != recorded]
        self.different.extend(wrong)
        self.seen += 1
        self.different_rows += 1 if wrong else 0
        self.confirmed += 0 if wrong else 1

    def render(self) -> list[str]:
        lines = [f"== {self.title} ==", f"confirmed: {self.confirmed}", f"different: {self.different_rows}"]
        lines += self._listed(self.different)
        for name, items in self.extra.items():
            lines += [f"{name}: {len(items)}", *self._listed(items)]
        lines += [f"new: {len(self.new)}", *self._listed(self.new)]
        lines.append(f"shipped rows not seen: {self.total - self.seen - sum(len(i) for i in self.extra.values())}"
                     f" of {self.total}")
        return [*lines, ""]

    @staticmethod
    def _listed(items: list[str]) -> list[str]:
        shown = [f"  {item}" for item in items[:MAX_LISTED]]
        return shown + ([f"  ... and {len(items) - MAX_LISTED} more"] if len(items) > MAX_LISTED else [])


def _not_above(shipped: Any, recorded: Any) -> Any:
    """A lowest-seen value (an upper bound of the true one): a value above the shipped one says nothing, so only a
    value at or below it is compared."""
    return recorded if is_number(recorded) and recorded <= shipped else None


def _member(shipped: Any, recorded: Any) -> Any:
    """The shipped value when the recording has it, else the lowest recorded value; None without a recording."""
    return shipped if shipped in recorded else (min(recorded) if recorded else None)


def _new(section: Section, recorded_keys: Any, shipped_keys: set, label) -> None:
    section.new = [label(key) for key in sorted(recorded_keys) if key not in shipped_keys]


def _zones(rows: Rows, data: Any) -> Section:
    section = Section("zones", len(data.zones))
    for zone in data.zones:
        row = rows.zones.get(zone.ui_map_id)
        if row:
            section.check(zone.ui_map_id, [
                ("min_level", zone.min_level, row["min_level"]), ("max_level", zone.max_level, row["max_level"]),
                ("faction", zone.faction, row["faction"] if row["faction_seen"] else None),
                ("name", zone.name, row["name"] or None)])
    _new(section, rows.zones, set(data.zones_by_id), lambda key: f"{key} {rows.zones[key]['name']}")
    return section


def _quests(rows: Rows, data: Any) -> Section:
    section = Section("quests", len(data.quests))
    for quest in data.quests:
        row = rows.quests.get(quest.quest_id)
        if not row:
            continue
        offered = row["min_offered"]
        # a shipped neutral quest seen by one side says nothing about the other side
        faction = row["faction"] if row["faction_seen"] and not (quest.faction == "both" and
                                                                 row["faction"] != "both") else None
        section.check(quest.quest_id, [
            ("zone_ui_map_id", quest.zone_ui_map_id, row["offer_zone"]),
            ("faction", quest.faction, faction),
            # only a quest offered below the shipped level is a difference: the shipped value is a floor
            ("req_level", quest.req_level, None if offered is None else min(offered, quest.req_level))])
    _new(section, rows.quests, set(data.quests_by_id), lambda key: f"{key} {rows.quests[key]['name']}")
    return section


def _encounters(rows: Rows, data: Any, merged: Merged) -> Section:
    section = Section("encounters", len(data.encounters))
    journal = {(record.get("encounter"), record.get("instance")) for record in
               merged.table("journalEncounters").values()}
    section.extra["in the journal for the same instance (not killed)"] = []
    for encounter in data.encounters:
        row = rows.encounters.get(encounter.encounter_id)
        if row:
            section.check(encounter.encounter_id, [("kill", True, True),
                                                   ("instance_id", encounter.instance_id, row["instance_id"])])
        elif (encounter.encounter_id, encounter.instance_id) in journal:
            section.extra["in the journal for the same instance (not killed)"].append(
                f"{encounter.encounter_id} {encounter.name}")
    _new(section, rows.encounters, set(data.encounters_by_id), lambda key: f"{key} {rows.encounters[key]['name']}")
    return section


def _instances(rows: Rows, data: Any) -> Section:
    section = Section("instances", len(data.instances))
    for instance in data.instances:
        row = rows.instances.get(instance.instance_id)
        if row:
            section.check(instance.instance_id, [
                ("entrance_ui_map_id", instance.entrance_ui_map_id, row["entrance_ui_map_id"]),
                ("min_level", instance.min_level, row["min_level"])])
    _new(section, rows.instances, set(data.instances_by_id), lambda key: f"{key} {rows.instances[key]['name']}")
    return section


def _discoveries(rows: Rows, data: Any) -> Section:
    section = Section("discoveries", len(data.discoveries))
    for discovery in data.discoveries:
        row = rows.discoveries.get(discovery.area_id)
        if row and row["zones"]:
            section.check(discovery.area_id, [("ui_map_id", discovery.ui_map_id,
                                               _member(discovery.ui_map_id, row["zones"]))])
    _new(section, rows.discoveries, set(data.discoveries_by_id),
         lambda key: f"{key} {rows.discoveries[key]['name']}")
    return section


def _professions(rows: Rows, data: Any) -> Section:
    section = Section("professions", len(data.professions))
    for profession in data.professions:
        row = rows.professions.get(profession.skill_line_id)
        if row:
            section.check(profession.skill_line_id, [("name", profession.name, row["name"] or None)])
    _new(section, rows.professions, set(data.professions_by_id),
         lambda key: f"{key} {rows.professions[key]['name']}")
    return section


def _tiers(merged: Merged, data: Any) -> Section:
    section = Section("profession_tiers", len(data.profession_tiers))
    services = [record for record in merged.table("trainerServices").values()
                if "enUS" in record.get("locales", ())]
    max_skills = {skill for record in merged.table("professions").values() for skill in id_map(record.get("maxSkills"))}
    for tier in data.profession_tiers:
        levels = {record["reqLevel"] for record in services
                  if record.get("rank") == tier.name and is_number(record.get("reqLevel"))}
        section.check(f"tier {tier.tier}", [
            ("required_level", tier.required_level, _member(tier.required_level, levels)),
            ("max_skill", tier.max_skill, tier.max_skill if tier.max_skill in max_skills else None)])
    shipped_caps = {tier.max_skill for tier in data.profession_tiers}
    section.new = [f"max_skill {cap}" for cap in sorted(max_skills - shipped_caps)]
    return section


def _recipes(rows: Rows, data: Any) -> Section:
    section = Section("recipes", len(data.recipes))
    for recipe in data.recipes:
        row = rows.recipes.get(recipe.spell_id)
        if row:
            # the trainer's requirement is exact; a skill the recipe was learned at is only a lowest-seen value
            recorded = row["req_skill"] if is_number(row["req_skill"]) else _not_above(recipe.learned_at,
                                                                                         row["learned_skill"])
            section.check(recipe.spell_id, [("learned_at", recipe.learned_at, recorded)])
    _new(section, rows.recipes, set(data.recipes_by_id), lambda key: f"{key} {rows.recipes[key]['name']}")
    return section


def _recipe_sources(rows: Rows, data: Any) -> Section:
    section = Section("recipe_sources", sum(len(group) for group in data.recipe_sources_by_spell.values()))
    shipped = set()
    for group in data.recipe_sources_by_spell.values():
        for source in group:
            key = (source.spell_id, source.source, source.ui_map_id, source.instance_id)
            shipped.add(key)
            if key in rows.recipe_sources:
                section.confirmed += 1
                section.seen += 1
    _new(section, rows.recipe_sources, shipped,
         lambda key: f"{key[0]} {key[1]} map {key[2]} instance {key[3]}")
    return section


def _reputations(merged: Merged, data: Any) -> Section:
    section = Section("reputations", len(data.reputations))
    factions = merged.table("factions")
    for reputation in data.reputations:
        record = factions.get(reputation.faction_id)
        if not record:
            continue
        # a side seen on one character only does not show that the other side lacks the faction
        seen = side_of(record.get("sides")) if record.get("sides") else None
        side = None if seen != "both" and reputation.faction_side == "both" else seen
        section.check(f"{reputation.faction_id}/{reputation.standing}",
                      [("faction_side", reputation.faction_side, side)])
    shipped_ids = {reputation.faction_id for reputation in data.reputations}
    section.new = [f"{key} {record.get('name', '')}" for key, record in sorted(factions.items())
                   if key not in shipped_ids and record.get("header") is not True]
    return section


def _pvp(merged: Merged, data: Any) -> Section:
    section = Section("pvp", len(data.pvp_milestones))
    grounds = merged.table("battlegrounds")
    by_map = {record.get("map", key): record for key, record in grounds.items()}
    pvp_instances = {key for key, record in merged.table("instances").items() if record.get("type") == "pvp"}
    for milestone in data.pvp_milestones:
        if milestone.kind != "bg_win":
            continue
        record = by_map.get(milestone.param)
        if record is None and milestone.param in pvp_instances:
            section.check(milestone.pvp_id, [("map", milestone.param, milestone.param)])
        elif record is not None:
            level = record.get("levelUp") if is_number(record.get("levelUp")) else _not_above(
                milestone.required_level, record.get("minEnterable"))
            section.check(milestone.pvp_id, [("map", milestone.param, milestone.param),
                                             ("required_level", milestone.required_level, level)])
    shipped_maps = {milestone.param for milestone in data.pvp_milestones if milestone.kind == "bg_win"}
    section.new = [f"{key} {record.get('name', '')}" for key, record in sorted(by_map.items())
                   if key not in shipped_maps]
    return section


def compare_report(merged: Merged, rows: Rows, data: Any) -> str:
    """The text of compare_report.txt."""
    sections = [_zones(rows, data), _quests(rows, data), _encounters(rows, data, merged), _instances(rows, data),
                _discoveries(rows, data), _professions(rows, data), _tiers(merged, data), _recipes(rows, data),
                _recipe_sources(rows, data), _reputations(merged, data), _pvp(merged, data)]
    header = ["Recording compared with the shipped data (apworld/wow_forever/data). Nothing was changed.",
              "different lines read: <id> <column>: shipped -> recorded", ""]
    return "\n".join(header + [line for section in sections for line in section.render()])


def write_compare_report(merged: Merged, rows: Rows, data: Any, out_dir: Path) -> None:
    (out_dir / "compare_report.txt").write_text(compare_report(merged, rows, data), encoding="utf-8")
