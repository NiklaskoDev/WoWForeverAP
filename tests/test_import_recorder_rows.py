"""How the recorder importer turns a recording into review rows, evidence and a comparison (plan 027)."""
import csv

import _recorder_csv as csv_safe
import _recorder_review as review
import import_capture as tool
import pytest
from recorder_fixtures import dataset, merged_of, row, rows_of, shipped, write_recorder

MAPS = {
    1: {"name": "Eastern Kingdoms", "type": 2},
    1429: {"name": "Elwynn Forest", "type": 3, "parent": 1},
    1431: {"name": "Duskwood", "type": 3, "parent": 1},
    1436: {"name": "Westfall", "type": 3, "parent": 1},
    1453: {"name": "Stormwind City", "type": 3, "parent": 1, "city": True},
    1500: {"name": "A cave", "type": 4, "parent": 1429},
    2665: {"name": "Orphan", "type": 6, "parent": 0},
}


def read_csv(path):
    with path.open(encoding="utf-8", newline="") as handle:
        lines = [line for line in handle.read().splitlines() if not line.startswith("#")]
    return list(csv.DictReader(lines))


# zones -----------------------------------------------------------------------------------------------------------

@pytest.mark.parametrize(("pvp", "faction", "seen"), [
    ({"Alliance": "friendly", "Horde": "hostile"}, "alliance", True),
    ({"Alliance": "hostile", "Horde": "friendly"}, "horde", True),
    ({"Alliance": "friendly", "Horde": "contested"}, "both", True),
    ({"Alliance": "friendly"}, "alliance", True),
    ({"Horde": "friendly"}, "horde", True),
    ({"Alliance": "hostile"}, "horde", True),
    ({"Horde": "hostile"}, "alliance", True),
    ({"Alliance": "sanctuary", "Horde": "sanctuary"}, "both", True),
    ({"Alliance": "friendly", "Horde": "friendly"}, "both", True),
    ({}, "both", False),
])
def test_the_zone_faction_follows_the_pvp_status_the_characters_saw(pvp, faction, seen):
    assert review.zone_faction(pvp) == (faction, seen)


def test_zone_rows_hold_type_3_maps_that_are_not_cities_with_levels_from_the_game_and_the_start_flag(tmp_path):
    maps = {**MAPS, 1429: {**MAPS[1429], "min": 1, "max": 10, "starts": {"Human": True},
                           "pvp": {"Alliance": "friendly", "Horde": "hostile"}}}
    _, rows = rows_of(tmp_path, {"maps": maps})
    assert sorted(rows.zones) == [1429, 1431, 1436]  # no continent, city, cave or orphan
    assert rows.zones[1429] == {"ui_map_id": 1429, "name": "Elwynn Forest", "min_level": 1, "max_level": 10,
                                "faction": "alliance", "faction_seen": True, "is_start": 1, "release": 1,
                                "level_source": "map"}
    assert rows.zones[1431]["is_start"] == 0 and rows.zones[1431]["faction"] == "both"
    assert rows.zones[1431]["min_level"] is None


def test_mob_levels_give_the_range_from_eight_samples_and_nothing_from_seven(tmp_path):
    def levels(counts):
        return {"maps": {1431: {**MAPS[1431], "mobLevels": counts}}}

    _, eight = rows_of(tmp_path, levels({10: 4, 12: 4}))
    zone = eight.zones[1431]
    assert (zone["min_level"], zone["max_level"], zone["level_source"]) == (10, 12, "mobs")
    _, seven = rows_of(tmp_path, levels({10: 4, 12: 3}))
    assert (seven.zones[1431]["min_level"], seven.zones[1431]["max_level"]) == (None, None)


def test_the_levels_of_the_game_win_over_the_mob_levels(tmp_path):
    _, rows = rows_of(tmp_path, {"maps": {1431: {**MAPS[1431], "min": 18, "max": 30, "mobLevels": {50: 20}}}})
    assert (rows.zones[1431]["min_level"], rows.zones[1431]["max_level"]) == (18, 30)


# quests, encounters, discoveries ---------------------------------------------------------------------------------

def test_a_quest_row_takes_the_zone_of_the_giver_then_the_start_then_the_turn_in_and_lists_the_other_zones(tmp_path):
    quests = {
        1: {"title": "Giver", "giverMap": 1500, "turnInMap": 1431, "progressMaps": {1429: True, 1436: True},
            "minOffered": 5, "minTurnedIn": 9, "factions": {"Alliance": True}},
        2: {"title": "Start", "startMap": 1436, "minTurnedIn": 7, "factions": {"Alliance": True, "Horde": True}},
        3: {"title": "Turn in", "turnInMap": 1431},
        4: {"title": "Nowhere"},
    }
    _, rows = rows_of(tmp_path, {"maps": MAPS, "quests": quests})
    first = rows.quests[1]
    assert (first["zone_ui_map_id"], first["req_level"], first["faction"]) == (1429, 5, "alliance")
    assert first["extra_zone_ids"] == [1431, 1436]  # the turn-in zone and the progress zones, not the own zone
    assert (rows.quests[2]["zone_ui_map_id"], rows.quests[2]["req_level"], rows.quests[2]["faction"]) == (
        1436, 7, "both")
    assert rows.quests[3]["zone_ui_map_id"] == 1431 and rows.quests[3]["extra_zone_ids"] == []
    assert rows.quests[4]["zone_ui_map_id"] is None and rows.quests[4]["req_level"] is None


def test_the_quest_review_file_has_no_prerequisites_and_warns_about_titles_and_duplicates(tmp_path, capsys):
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(maps=MAPS, quests={
        10: {"title": "Same", "giverMap": 1429, "prereq": {1: True}}, 11: {"title": "Same", "giverMap": 1429},
        12: {"giverMap": 1429}})})
    assert tool.main([str(path), "--out", str(tmp_path / "out")]) == 0
    err = capsys.readouterr().err
    assert "quest 12 has no title" in err
    assert "quest 11 and 10 both become 'Elwynn Forest: Same'" in err
    assert {quest["prereq_quest_ids"] for quest in read_csv(tmp_path / "out" / "quests.csv")} == {""}
    assert "prereq" in (tmp_path / "out" / "evidence_quests.csv").read_text(encoding="utf-8").splitlines()[1]


def test_encounter_rows_need_a_kill_and_discovery_rows_take_the_lowest_zone(tmp_path):
    kill = {"starts": 1, "kills": 1, "wipes": 0, "sizes": {}}
    wipe = {"starts": 1, "kills": 0, "wipes": 1, "sizes": {}}
    encounters = {1: {"name": "Killed", "instance": 36, "difficulties": {1: kill, 2: wipe}},
                  2: {"name": "Wiped", "instance": 36, "difficulties": {1: wipe}},
                  3: {"name": "Old capture", "bossKills": 1}, 4: {"name": "Nothing"}}
    areas = {9: {"name": "Both", "maps": {1500: True, 1431: True}}, 10: {"name": "None", "maps": {}}}
    _, rows = rows_of(tmp_path, {"maps": MAPS, "encounters": encounters, "areas": areas})
    assert sorted(rows.encounters) == [1, 3]
    assert rows.encounters[1]["instance_id"] == 36 and rows.encounters[3]["instance_id"] is None
    assert rows.discoveries[9]["ui_map_id"] == 1429 and rows.discoveries[10]["ui_map_id"] is None


# instances and professions --------------------------------------------------------------------------------------

def test_instance_rows_combine_the_visit_the_journal_and_the_dungeon_finder(tmp_path):
    maps = {**MAPS, 1436: {**MAPS[1436], "entrances": {8: True}}, 1431: {**MAPS[1431], "entrances": {8: True}}}
    tables = {
        "maps": maps,
        "instances": {36: {"name": "The Deadmines", "type": "party", "maxPlayers": 5, "entrances": {1500: True}},
                      489: {"name": "Warsong Gulch", "type": "pvp"}, 33: {"name": "Old Raid", "type": "raid",
                                                                          "entrances": {1500: True}}},
        "journalInstances": {8: {"name": "The Deadmines", "instance": 36}, 100: {"name": "Molten Core",
                                                                                  "instance": 409, "raid": True}},
        "lfgActivities": {1: {"map": 36, "minLevel": 10, "maxPlayers": 5}, 2: {"map": 36, "minLevel": 0},
                          3: {"map": 409, "minLevel": 60, "maxPlayers": 40}},
    }
    _, rows = rows_of(tmp_path, tables)
    assert sorted(rows.instances) == [33, 36, 409]  # the battleground is skipped
    deadmines = rows.instances[36]
    assert (deadmines["kind"], deadmines["entrance_ui_map_id"], deadmines["min_level"], deadmines["group_size"],
            deadmines["faction"]) == ("dungeon", 1431, 10, 5, "both")  # the lowest zone that has the journal id
    assert rows.instances[409]["kind"] == "raid" and rows.instances[409]["group_size"] == 40
    assert rows.instances[409]["entrance_ui_map_id"] is None
    assert rows.instances[33]["kind"] == "raid" and rows.instances[33]["entrance_ui_map_id"] == 1429


def test_profession_rows_are_primary_or_secondary_with_an_empty_key(tmp_path):
    _, rows = rows_of(tmp_path, {"professions": {171: {"name": "Alchemy", "primary": True},
                                                 185: {"name": "Cooking"}}})
    assert (rows.professions[171]["kind"], rows.professions[171]["key"]) == ("primary", "")
    assert rows.professions[185]["kind"] == "secondary"


# recipes and their sources --------------------------------------------------------------------------------------

BANDAGE, POTION, SHARED = 100, 200, 483
DATA = shipped(recipes=[row(spell_id=BANDAGE, name="Heavy Linen Bandage", skill_line_id=129),
                        row(spell_id=POTION, name="Healing Potion", skill_line_id=171),
                        row(spell_id=300, name="Twin", skill_line_id=171), row(spell_id=301, name="Twin",
                                                                              skill_line_id=171)])


def known(tmp_path, **tables):
    merged = merged_of(tmp_path, {"enUS": dataset(**tables)})
    return review.known_recipes(merged, DATA)


def test_known_recipes_come_from_the_shipped_data_and_the_recipes_seen_in_english(tmp_path):
    names = known(tmp_path, recipes={555: {"name": "New Recipe"}, BANDAGE: {"name": "Other"}})
    assert names[BANDAGE] == "Heavy Linen Bandage" and names[555] == "New Recipe"


def test_a_service_resolves_by_its_known_spell_then_its_english_name_else_not(tmp_path):
    merged = merged_of(tmp_path, {"enUS": dataset(trainerServices={
        "Whatever|Rank 1": {"spell": BANDAGE}, "Healing Potion|Rank 1": {"spell": 999},
        "Healing Potion|": {}, "Twin|": {}, "Unknown|": {"spell": 998}}),
        "deDE": dataset(trainerServices={"Heilzaubertrank|": {}})})
    names = review.known_recipes(merged, DATA)
    resolved = {key: review.resolve_service(key, service, names)
                for key, service in merged.table("trainerServices").items()}
    assert resolved == {"Whatever|Rank 1": BANDAGE, "Healing Potion|Rank 1": POTION, "Healing Potion|": POTION,
                        "Twin|": None, "Unknown|": None, "Heilzaubertrank|": None}


def test_an_item_resolves_by_taught_spell_then_spell_then_the_name_after_the_colon_else_not(tmp_path):
    names = known(tmp_path)
    cases = [
        ({"taught": BANDAGE, "spell": SHARED, "name": "Pattern: Other"}, BANDAGE),
        ({"spell": POTION, "name": "x"}, POTION),
        ({"spell": SHARED, "name": "Recipe: Healing Potion"}, POTION),  # the learning spell is shared, not a recipe
        ({"spell": SHARED, "name": "Plans: Heavy Linen Bandage: Special"}, None),
        ({"spell": SHARED, "name": "Pattern: Unknown"}, None),
        ({"spell": SHARED, "name": "Pattern: Twin"}, None),  # two recipes share the name
        ({"spell": SHARED}, None), ({}, None),
    ]
    for item, expected in cases:
        assert review.resolve_item(item, names) == expected, item


def test_one_learning_spell_shared_by_all_items_resolves_none_of_them(tmp_path):
    items = {1: {"name": "Recipe: A", "spell": SHARED}, 2: {"name": "Recipe: B", "spell": SHARED}}
    _, rows = rows_of(tmp_path, {"recipeItems": items}, DATA)
    assert rows.item_spells == {1: None, 2: None} and rows.recipe_sources == {}
    assert rows.unresolved == 2


def test_recipe_rows_and_sources_follow_the_documented_rules(tmp_path):
    tables = {
        "maps": {**MAPS, 1453: {**MAPS[1453], "city": True}},
        "trainerServices": {"Heavy Linen Bandage|Apprentice": {"spell": BANDAGE, "skill": "First Aid", "reqSkill": 40,
                                                               "factions": {"Horde": True}},
                            "Mystery|": {"spell": 1}},
        "recipes": {BANDAGE: {"skillLine": 129, "learnedAtSkill": 35}, 555: {"name": "New", "skillLine": 164,
                                                                              "learnedAtSkill": 20}},
        "recipeItems": {7: {"name": "Pattern: Healing Potion", "vendors": {10: 1453, 11: 1429, 12: 1500},
                            "dropMaps": {1500: True, 1431: True}, "dropInstances": {36: True},
                            "factions": {"Alliance": True, "Horde": True}},
                        8: {"name": "Pattern: Healing Potion", "vendors": {10: 1453}, "factions": {"Alliance": True}}},
    }
    _, rows = rows_of(tmp_path, tables, DATA)
    assert rows.recipes[BANDAGE]["learned_at"] == 40  # the trainer's required skill first
    assert rows.recipes[555] == {"spell_id": 555, "skill_line_id": 164, "name": "New", "learned_at": 20,
                                 "req_skill": None, "learned_skill": 20, "release": 1, "name_suffix": ""}
    assert POTION not in rows.recipes  # an item resolves a source, not a recipe row
    by_key = {key: source["faction"] for key, source in rows.recipe_sources.items()}
    assert by_key == {
        (BANDAGE, "trainer", 0, 0): "horde",
        (POTION, "vendor", 0, 0): "both",  # a city: map 0; one item says Alliance, the other both sides
        (POTION, "vendor", 1429, 0): "both",
        (POTION, "drop", 1429, 0): "both", (POTION, "drop", 1431, 0): "both",
        (POTION, "instance_drop", 0, 36): "both",
    }
    assert rows.unresolved == 1  # "Mystery"


def test_the_review_files_warn_with_the_count_of_unresolved_services_and_items(tmp_path, capsys):
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(
        trainerServices={"Nothing|": {"spell": 1}}, recipeItems={1: {"name": "Nothing"}, 2: {"name": "Other"}})})
    assert tool.main([str(path), "--out", str(tmp_path / "out")]) == 0
    assert "3 trainer service(s) or recipe item(s) could not be matched" in capsys.readouterr().err
    unresolved = read_csv(tmp_path / "out" / "evidence_trainers.csv")
    assert [line["resolved_spell"] for line in unresolved] == ["unresolved"]


# files -----------------------------------------------------------------------------------------------------------

SHIPPED_HEADERS = {"zones.csv": "ui_map_id,name,min_level,max_level,faction,is_start,release",
                   "quests.csv": "quest_id,name,zone_ui_map_id,req_level,faction,release,prereq_quest_ids,"
                                 "extra_zone_ids,name_suffix",
                   "encounters.csv": "encounter_id,name,instance_id,release",
                   "discoveries.csv": "area_id,name,ui_map_id,release",
                   "instances.csv": "instance_id,name,kind,entrance_ui_map_id,min_level,group_size,faction,release",
                   "professions.csv": "skill_line_id,key,name,kind,release",
                   "recipes.csv": "spell_id,skill_line_id,name,learned_at,release,name_suffix",
                   "recipe_sources.csv": "spell_id,source,ui_map_id,instance_id,faction,release"}


def test_the_review_files_have_the_shipped_headers_and_list_ids_with_semicolons(tmp_path):
    from worlds.wow_forever.data_loader import read_shipped_files
    for name, header in SHIPPED_HEADERS.items():
        shipped_header = next(line for line in read_shipped_files()[name].splitlines()
                              if line and not line.startswith("#"))
        assert shipped_header == header, name
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(maps=MAPS, quests={
        1: {"title": "Q", "giverMap": 1429, "turnInMap": 1431, "progressMaps": {1436: True}}})})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    for name, header in SHIPPED_HEADERS.items():
        first = next(line for line in (out / name).read_text(encoding="utf-8").splitlines()
                     if not line.startswith("#"))
        assert first == header, name
    assert read_csv(out / "quests.csv")[0]["extra_zone_ids"] == "1431;1436"


def test_the_evidence_of_a_locale_without_english_has_empty_names_and_the_local_names(tmp_path):
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"deDE": dataset(
        maps={1429: {"name": "Wald von Elwynn", "type": 3}}, quests={1: {"title": "Eine Gefahr"}})})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    zone = read_csv(out / "zones.csv")[0]
    assert zone["name"] == ""
    evidence = read_csv(out / "evidence_zones.csv")[0]
    assert (evidence["name"], evidence["name_local"]) == ("", "deDE:Wald von Elwynn")
    assert read_csv(out / "evidence_quests.csv")[0]["name_local"] == "deDE:Eine Gefahr"


def test_the_encounter_evidence_has_one_row_per_difficulty(tmp_path):
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(encounters={
        7: {"name": "Boss", "instance": 36, "creatures": {5: True, 4: True}, "difficulties": {
            1: {"starts": 3, "kills": 2, "wipes": 1, "sizes": {5: True}},
            201: {"starts": 1, "kills": 0, "wipes": 1, "sizes": {}}}}, 8: {"name": "Unseen"}})})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    lines = read_csv(out / "evidence_encounters.csv")
    assert [(line["encounter_id"], line["difficulty"], line["kills"], line["wipes"], line["sizes"])
            for line in lines] == [("7", "1", "2", "1", "5"), ("7", "201", "0", "1", ""), ("8", "", "", "", "")]
    assert lines[0]["creatures"] == "4 5"


def test_sources_csv_shows_every_status_and_marks_a_source_that_never_ran(tmp_path):
    sources = {"maps": {"status": "ok", "count": 60}, "journal": {"status": "empty", "count": 0},
               "factions": {"status": "missing"}, "lfg": {"status": "error", "error": "boom\nline two"},
               "invented": {"status": "ok", "count": 1}}
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(sources=sources)})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    status = {line["source"]: (line["status"], line["count"], line["error"]) for line in read_csv(out / "sources.csv")}
    assert status["maps"] == ("ok", "60", "") and status["journal"] == ("empty", "0", "")
    assert status["factions"] == ("missing", "", "") and status["lfg"] == ("error", "", "boom line two")
    assert status["trainer"] == ("not run", "", "") and status["invented"] == ("ok", "1", "")


def test_the_old_capture_still_gives_zones_quests_kills_and_areas_and_no_english_names_from_german_text(
        tmp_path, capsys):
    from worlds.wow_forever.client.lua_table import render
    capture = {"locale": "deDE", "zones": {1429: {"name": "Wald von Elwynn", "minLevel": 1, "maxLevel": 10}},
               "quests": {783: {"title": "Eine Gefahr", "uiMapId": 1429, "level": 4, "faction": "Alliance"}},
               "encounters": {1000: {"name": "Edwin", "instanceId": 36, "success": True},
                              1001: {"name": "Wipe", "success": False}},
               "areas": {18: {"name": "Crystal Lake", "uiMapId": 1429}}}
    path = tmp_path / "WoWForeverAP.lua"
    path.write_text(render("WoWForeverAP_DB", {"schema": 1, "capture": capture}), encoding="utf-8")
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    assert read_csv(out / "zones.csv")[0]["name"] == ""  # a German name is no English name
    zone, quest = read_csv(out / "zones.csv")[0], read_csv(out / "quests.csv")[0]
    assert (zone["min_level"], zone["max_level"]) == ("1", "10")
    assert (quest["name"], quest["req_level"], quest["faction"]) == ("", "4", "alliance")
    assert quest["zone_ui_map_id"] == "1429"
    assert [line["encounter_id"] for line in read_csv(out / "encounters.csv")] == ["1000"]
    assert read_csv(out / "discoveries.csv")[0]["area_id"] == "18"
    assert read_csv(out / "sources.csv")[0]["status"] == "legacy"
    assert "has no title" not in capsys.readouterr().err  # the German title is kept in name_local


def test_the_skill_line_of_a_recipe_is_a_number_never_the_skill_name_of_a_trainer_service(tmp_path, capsys):
    tables = {
        "professions": {185: {"name": "Cooking"}, 164: {"name": "Blacksmithing"}},
        "trainerServices": {
            "Heavy Linen Bandage|": {"spell": BANDAGE, "skill": "Cooking", "reqSkill": 1},  # the shipped line wins
            "Healing Potion|": {"spell": POTION, "skill": "Cooking", "reqSkill": 1},
            "Recorded|": {"spell": 700, "skill": "Mystery", "reqSkill": 1},
            "By name|": {"spell": 701, "skill": "Blacksmithing", "reqSkill": 1},
            "Nowhere|": {"spell": 702, "skill": "Unknown profession", "reqSkill": 1}},
        "recipes": {700: {"name": "Recorded", "skillLine": 333}, 701: {"name": "By name"},
                    702: {"name": "Nowhere"}}}
    _, rows = rows_of(tmp_path, tables, DATA)
    assert {spell: recipe["skill_line_id"] for spell, recipe in rows.recipes.items()} == {
        BANDAGE: 129, POTION: 171, 700: 333, 701: 164, 702: None}
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(**tables)})
    assert tool.main([str(path), "--out", str(tmp_path / "out")]) == 0
    column = {line["spell_id"]: line["skill_line_id"] for line in read_csv(tmp_path / "out" / "recipes.csv")}
    assert all(value == "" or value.isdigit() for value in column.values())
    assert column["702"] == "" and column["701"] == "164"


def test_the_quest_and_source_notes_say_that_a_faction_seen_on_one_side_is_a_guess(tmp_path):
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(quests={1: {"title": "A"}})})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    for name in ("quests.csv", "recipe_sources.csv"):
        header = "\n".join(line for line in (out / name).read_text(encoding="utf-8").splitlines()
                           if line.startswith("#"))
        assert "one side only" in header and "guess" in header, name
    for name in ("zones.csv", "quests.csv", "recipe_sources.csv", "recipes.csv"):
        header = (out / name).read_text(encoding="utf-8")
        assert "remove it before a row is copied into the shipped data" in header, name


def test_text_of_a_non_english_recording_never_resolves_a_service_an_item_or_a_recipe_by_name(tmp_path):
    """A German text that happens to equal a shipped English recipe name must stay unresolved."""
    tables = {"trainerServices": {"Heavy Linen Bandage|Apprentice": {"reqSkill": 1}},
              "recipeItems": {1: {"name": "Pattern: Heavy Linen Bandage"}},
              "recipes": {BANDAGE: {"name": "Heavy Linen Bandage"}, 555: {"name": "Healing Potion"}}}
    german, rows = rows_of(tmp_path, tables, DATA, locale="deDE")
    names = review.known_recipes(german, DATA)
    assert names[BANDAGE] == "Heavy Linen Bandage"  # the shipped name, not the German text
    assert 555 not in names  # a recipe known only by a German name is not known
    service = german.table("trainerServices")["Heavy Linen Bandage|Apprentice"]
    assert review.resolve_service("Heavy Linen Bandage|Apprentice", service, names) is None
    item = german.table("recipeItems")[1]
    assert item["name"] == "" and item["name_local"] == ["deDE:Pattern: Heavy Linen Bandage"]
    assert review.resolve_item(item, names) is None
    assert rows.service_spells == {"Heavy Linen Bandage|Apprentice": None} and rows.item_spells == {1: None}
    assert rows.recipe_sources == {} and rows.unresolved == 2
    english, rows = rows_of(tmp_path, tables, DATA)  # the same texts in English do resolve
    assert rows.service_spells == {"Heavy Linen Bandage|Apprentice": BANDAGE} and rows.item_spells == {1: BANDAGE}


FORMULAS = ["=HYPERLINK(\"http://x\",\"y\")", "+1+cmd", "-2+3", "@SUM(A1)"]


def test_text_that_a_spreadsheet_would_run_as_a_formula_gets_a_quote_in_review_and_evidence_files(tmp_path):
    quests = {number: {"title": text, "giverMap": 1429, "minOffered": 5} for number, text in enumerate(FORMULAS, 1)}
    maps = {1429: {"name": "=1+1", "type": 3, "parent": 1, "min": 1, "max": 10}}
    sources = {"maps": {"status": "error", "error": "@bad", "count": -3}}
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua",
                          {"enUS": dataset(maps=maps, quests=quests, sources=sources)})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    assert [line["name"] for line in read_csv(out / "quests.csv")] == ["'" + text for text in FORMULAS]
    assert read_csv(out / "zones.csv")[0]["name"] == "'=1+1"
    assert [line["title"] for line in read_csv(out / "evidence_quests.csv")] == ["'" + text for text in FORMULAS]
    sources_csv = {line["source"]: line for line in read_csv(out / "sources.csv")}
    assert sources_csv["maps"]["error"] == "'@bad"
    assert sources_csv["maps"]["count"] == "-3"  # a number is not text
    assert read_csv(out / "zones.csv")[0]["min_level"] == "1"


def formula_dataset(starts):
    """Every text the recorder can store begins with a formula character (`starts` cycles through them)."""
    def text(label):
        return f"{next(starts)}{label}"

    kill = {"starts": 1, "kills": 1, "wipes": 0, "sizes": {5: True}}
    return dataset(
        sources={"maps": {"status": "error", "error": text("error")}, "journal": {"status": "ok", "count": 1}},
        maps={1: {"name": text("continent"), "type": 2},
              1429: {"name": text("zone"), "type": 3, "parent": 1, "min": 1, "max": 10,
                     "pvp": {text("faction"): text("pvp")}, "starts": {text("race"): True}, "entrances": {8: True}},
              1431: {"name": text("other"), "type": 3, "parent": 1}},
        quests={1: {"title": text("quest"), "giverMap": 1429, "tag": text("tag"), "factions": {text("side"): True},
                    "classes": {text("class"): True}, "races": {text("race"): True}, "minOffered": 5}},
        questLines={5: {"name": text("line"), "quests": [1]}},
        encounters={7: {"name": text("boss"), "instance": 36, "difficulties": {1: kill},
                        "creatures": {5: True}}},
        instances={36: {"name": text("instance"), "type": text("type"), "maxPlayers": 5}},
        journalInstances={8: {"name": text("journal"), "instance": 36}},
        journalEncounters={9: {"name": text("journal boss"), "encounter": 7, "instance": 36}},
        areas={9: {"name": text("area"), "maps": {1429: True}}},
        factions={72: {"name": text("faction"), "sides": {text("side"): True}}},
        professions={185: {"name": text("profession"), "primary": True}},
        trainerServices={f"{text('service')}|{text('rank')}": {"spell": BANDAGE, "skill": text("skill"),
                                                                 "rank": text("rank"), "reqSkill": 1}},
        recipeItems={2553: {"name": text("item"), "taught": BANDAGE, "vendors": {5: 1429}}},
        recipes={555: {"name": text("recipe"), "sourceText": text("source"), "skillLine": 185}},
        battlegrounds={1: {"name": text("battleground"), "map": 489}},
        lfgActivities={1: {"name": text("activity"), "map": 36}})


# recipe_sources.csv takes no text from a recording: its columns are ids and fixed words
FILES_WITHOUT_RECORDED_TEXT = {"recipe_sources.csv"}


def test_every_text_the_recorder_can_store_is_quoted_in_every_output_file(tmp_path):
    import itertools
    starts = itertools.cycle(["=", "+", "-", "@"])
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": formula_dataset(starts)})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    files = sorted(out.glob("*.csv"))
    assert len(files) == 23  # eight review files, fourteen evidence files, sources.csv
    for file in files:
        cells = [cell for line in csv.reader(line for line in file.read_text(encoding="utf-8").splitlines()
                                             if not line.startswith("#")) for cell in line]
        loose = [cell for cell in cells if cell.startswith(("=", "+", "-", "@"))
                 and not csv_safe._is_number(cell)]
        assert loose == [], file.name
        quoted = [cell for cell in cells if cell.startswith(("'=", "'+", "'-", "'@"))]
        if file.name not in FILES_WITHOUT_RECORDED_TEXT:
            assert quoted, f"{file.name} holds no quoted text: an empty file would pass"


def test_a_header_text_that_is_not_a_formula_and_a_negative_number_are_left_alone():
    assert csv_safe.safe_cell("Elwynn - Forest") == "Elwynn - Forest"
    assert csv_safe.safe_cell(-5) == -5 and csv_safe.safe_cell("-5") == "-5" and csv_safe.safe_cell("") == ""
    assert csv_safe.safe_cell(None) is None and csv_safe.safe_cell("=x") == "'=x"
    assert csv_safe.safe_cell("\tx") == "'\tx" and csv_safe.safe_cell("\rx") == "'\rx"


def test_the_shipped_csv_writer_stays_as_it_is():
    from _csvout import render_csv
    assert render_csv([], ("a",), [("=x",)]) == "a\n=x\n"
