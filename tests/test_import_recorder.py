"""The recorder importer's reading and merging (tools/_recorder.py) and the files it writes (plan 027)."""
import csv
import hashlib

import _recorder as recorder
import import_capture as tool
import pytest
from _apworld import APWORLD_DIR
from recorder_fixtures import BUILD, SCHEMA_FIXTURE, dataset, merged_of, write_recorder
from worlds.wow_forever.client import lua_table

# reading ---------------------------------------------------------------------------------------------------------

def test_a_table_that_the_parser_turns_into_a_list_is_an_id_map_again(tmp_path):
    """The parser makes {1, 2} and {1 = true} lists; the ids must survive, so every table goes through id_map."""
    merged = merged_of(tmp_path, {"enUS": dataset(
        encounters={7: {"name": "Boss",
                        "difficulties": {1: {"starts": 1, "kills": 1, "wipes": 0, "sizes": {5: True}}}}},
        battlegrounds={1: {"name": "A"}, 2: {"name": "B"}, 3: {"name": "C"}},
        factions={9: {"name": "F", "reached": {1: 30, 2: 31, 3: 32, 4: 33}, "sides": {1: True}}},
        instances={36: {"difficulties": {1: True, 2: True}}},
        maps={1429: {"mobLevels": {1: 4, 2: 6}}})})
    assert set(merged.table("battlegrounds")) == {1, 2, 3}
    assert merged.table("factions")[9]["reached"] == {1: 30, 2: 31, 3: 32, 4: 33}
    assert merged.table("factions")[9]["sides"] == {1: True}
    assert merged.table("instances")[36]["difficulties"] == {1: True, 2: True}
    assert merged.table("maps")[1429]["mobLevels"] == {1: 4, 2: 6}
    difficulties = merged.table("encounters")[7]["difficulties"]
    assert difficulties == {1: {"starts": 1, "kills": 1, "wipes": 0, "sizes": {5: True}}}


def test_id_map_keeps_a_dict_turns_a_list_into_numbered_entries_and_drops_everything_else():
    assert recorder.id_map({3: "a"}) == {3: "a"}
    assert recorder.id_map(["a", "b"]) == {1: "a", 2: "b"}
    assert recorder.id_map(None) == {}
    assert recorder.id_map("text") == {}
    assert recorder.id_map(5) == {}


def test_only_trainer_services_may_have_text_keys_and_every_other_key_must_be_a_number(tmp_path):
    merged = merged_of(tmp_path, {"enUS": dataset(
        trainerServices={"Name|Rank": {"spell": 1}, 5: {"spell": 2}},
        quests={5: {"title": "ok"}, "text": {"title": "no"}}, maps={"x": {"name": "no"}})})
    assert set(merged.table("trainerServices")) == {"Name|Rank", 5}
    assert set(merged.table("quests")) == {5}
    assert merged.table("maps") == {}


def test_unknown_fields_and_non_table_values_are_ignored(tmp_path):
    merged = merged_of(tmp_path, {"enUS": dataset(quests={1: {"title": "A", "bogus": 1}, 2: "not a table"},
                                                  questLines="x")})
    assert merged.table("quests")[1] == {"locales": {"enUS"}, "title": "A"}
    assert merged.table("quests")[2]["locales"] == {"enUS"}
    assert merged.table("questLines") == {}


def test_a_schema_other_than_1_is_an_error(tmp_path, capsys):
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset()}, schema=2)
    assert tool.main([str(path), "--out", str(tmp_path / "out")]) == 1
    assert "schema 2 is not supported" in capsys.readouterr().err
    assert not (tmp_path / "out").exists()


def test_a_file_without_a_known_variable_or_with_a_parse_error_is_an_error(tmp_path, capsys):
    empty = tmp_path / "a.lua"
    empty.write_text("SomethingElse = {}\n", encoding="utf-8")
    broken = tmp_path / "b.lua"
    broken.write_text("WoWForeverAP_RecorderDB = { schema = ", encoding="utf-8")
    for path, message in ((empty, "no recorder data and no capture data"), (broken, str(broken))):
        assert tool.main([str(path), "--out", str(tmp_path / "out")]) == 1
        assert message in capsys.readouterr().err


def test_a_folder_is_searched_for_the_recorder_and_the_old_addon_file_of_every_account(tmp_path):
    for account in ("ONE", "TWO"):
        write_recorder(tmp_path / "WTF" / "Account" / account / "SavedVariables" / "WoWForeverAP_Recorder.lua",
                       {"enUS": dataset(quests={1: {"title": account}})})
    old = tmp_path / "WTF" / "Account" / "ONE" / "SavedVariables" / "WoWForeverAP.lua"
    old.write_text(lua_table.render("WoWForeverAP_DB", {"schema": 1, "capture": {"zones": {1429: {"name": "Z"}}}}),
                   encoding="utf-8")
    datasets = recorder.read_inputs([tmp_path])
    assert sorted((d.locale, d.legacy) for d in datasets) == [("enUS", False), ("enUS", False), ("unknown", True)]


def test_a_folder_without_any_file_is_an_error(tmp_path):
    with pytest.raises(recorder.RecorderError, match="no WoWForeverAP_Recorder.lua or WoWForeverAP.lua"):
        recorder.read_inputs([tmp_path])


def test_an_old_addon_file_without_capture_data_is_skipped_in_a_folder_but_not_when_named(tmp_path):
    write_recorder(tmp_path / "WTF" / "Account" / "A" / "SavedVariables" / "WoWForeverAP_Recorder.lua",
                   {"enUS": dataset(quests={1: {"title": "x"}})})
    plain = tmp_path / "WTF" / "Account" / "A" / "SavedVariables" / "WoWForeverAP.lua"
    plain.write_text("WoWForeverAP_DB = { schema = 1 }\n", encoding="utf-8")
    assert len(recorder.read_inputs([tmp_path])) == 1
    with pytest.raises(recorder.RecorderError, match="no recorder data and no capture data"):
        recorder.read_inputs([plain])


def test_the_old_capture_becomes_a_dataset_with_the_locale_unknown_when_it_has_none(tmp_path):
    path = tmp_path / "WoWForeverAP.lua"
    capture = {"build": {"version": "1.60.1", "build": "70938", "toc": 16001},
               "zones": {1429: {"name": "Elwynn Forest", "minLevel": 1, "maxLevel": 10}},
               "quests": {783: {"title": "A Threat Within", "uiMapId": 1429, "level": 4, "faction": "Alliance"}},
               "encounters": {1000: {"name": "Boss", "instanceId": 36, "difficultyId": 1, "groupSize": 5,
                                     "success": True}},
               "areas": {9: {"name": "Northshire", "uiMapId": 1429}}}
    path.write_text(lua_table.render("WoWForeverAP_DB", {"schema": 1, "capture": capture}), encoding="utf-8")
    (dataset_,) = recorder.read_inputs([path])
    assert dataset_.legacy and dataset_.locale == "unknown" and dataset_.builds == {
        70938: {"version": "1.60.1", "toc": 16001}}
    assert dataset_.tables["maps"][1429] == {"name": "Elwynn Forest", "type": 3, "min": 1, "max": 10}
    assert dataset_.tables["quests"][783]["minTurnedIn"] == 4
    assert dataset_.tables["quests"][783]["factions"] == {"Alliance": True}
    assert dataset_.tables["encounters"][1000]["difficulties"] == {
        1: {"starts": 0, "kills": 1, "wipes": 0, "sizes": {5: True}}}
    assert dataset_.tables["areas"][9]["maps"] == {1429: True}


# merging ---------------------------------------------------------------------------------------------------------

def merged_pair(tmp_path, first, second, second_locale="enUS"):
    first_file = write_recorder(tmp_path / "a" / "WoWForeverAP_Recorder.lua", {"enUS": dataset(**first)})
    second_file = write_recorder(tmp_path / "b" / "WoWForeverAP_Recorder.lua", {second_locale: dataset(**second)})
    return recorder.merge(recorder.read_inputs([first_file, second_file]))


def test_every_merge_rule_combines_two_inputs_as_documented(tmp_path):
    first = {
        "quests": {1: {"title": "T", "level": 5, "minOffered": 12, "minTurnedIn": 9, "offers": 2, "repeatable": True,
                       "progressMaps": {10: True}, "prereq": {1: True, 3: True}, "build": 5}},
        "maps": {1: {"name": "M", "min": 1, "mobLevels": {10: 2, 11: 1}, "pvp": {"Alliance": "friendly"},
                     "city": True}},
        "factions": {5: {"name": "F", "gainMaps": {7: 2}, "reached": {5: 30, 6: 35}}},
        "questLines": {3: {"name": "L", "quests": [1, 2]}},
        "encounters": {9: {"name": "B", "difficulties": {1: {"starts": 2, "kills": 1, "wipes": 1, "sizes": {5: True}}},
                           "bossKills": 1}},
    }
    second = {
        "quests": {1: {"title": "T", "level": 7, "minOffered": 10, "minTurnedIn": 11, "offers": 3,
                       "progressMaps": {11: True}, "prereq": {}, "build": 9}},
        "maps": {1: {"name": "M", "min": 4, "mobLevels": {10: 3, 12: 1}, "pvp": {"Alliance": "x", "Horde": "hostile"}}},
        "factions": {5: {"name": "F", "gainMaps": {7: 1, 8: 1}, "reached": {5: 28, 6: 40}}},
        "questLines": {3: {"name": "L", "quests": [1, 2, 3]}},
        "encounters": {9: {"name": "B", "difficulties": {1: {"starts": 1, "kills": 0, "wipes": 1, "sizes": {10: True}},
                                                         2: {"starts": 1, "kills": 1, "wipes": 0, "sizes": {}}},
                           "bossKills": 2}},
    }
    merged = merged_pair(tmp_path, first, second)
    quest = merged.table("quests")[1]
    assert (quest["level"], quest["minOffered"], quest["minTurnedIn"], quest["offers"]) == (5, 10, 9, 5)
    assert quest["repeatable"] is True and quest["build"] == 9
    assert quest["progressMaps"] == {10: True, 11: True}
    assert quest["prereq"] == {}  # {1, 3} intersected with the empty set the second input saw
    zone = merged.table("maps")[1]
    assert zone["min"] == 1 and zone["city"] is True
    assert zone["mobLevels"] == {10: 5, 11: 1, 12: 1}
    assert zone["pvp"] == {"Alliance": "friendly", "Horde": "hostile"}  # the first value of a key wins
    faction = merged.table("factions")[5]
    assert faction["gainMaps"] == {7: 3, 8: 1} and faction["reached"] == {5: 28, 6: 35}
    assert merged.table("questLines")[3]["quests"] == [1, 2, 3]
    boss = merged.table("encounters")[9]
    assert boss["bossKills"] == 3
    assert boss["difficulties"] == {1: {"starts": 3, "kills": 1, "wipes": 2, "sizes": {5: True, 10: True}},
                                    2: {"starts": 1, "kills": 1, "wipes": 0, "sizes": {}}}


def test_an_input_without_prereq_is_skipped_by_the_intersection(tmp_path):
    first = {"quests": {1: {"title": "T", "prereq": {1: True, 3: True}}}}
    second = {"quests": {1: {"title": "T", "level": 4}}}
    assert merged_pair(tmp_path, first, second).table("quests")[1]["prereq"] == {1: True, 3: True}


def test_a_field_missing_everywhere_stays_missing_and_a_false_bool_stays_off(tmp_path):
    merged = merged_pair(tmp_path, {"quests": {1: {"title": "T", "repeatable": False}}}, {"quests": {1: {}}})
    assert "level" not in merged.table("quests")[1] and "repeatable" not in merged.table("quests")[1]


def test_english_names_fill_name_and_other_locales_only_name_local_with_a_warning(tmp_path):
    merged = merged_of(tmp_path, {"enUS": dataset(quests={1: {"title": "A Threat Within"}}),
                                  "deDE": dataset(quests={1: {"title": "Eine Gefahr"}, 2: {"title": "Nur deutsch"}})})
    assert merged.table("quests")[1]["title"] == "A Threat Within"
    assert merged.table("quests")[1]["name_local"] == ["deDE:Eine Gefahr"]
    assert merged.table("quests")[2]["title"] == ""
    assert merged.table("quests")[2]["name_local"] == ["deDE:Nur deutsch"]
    assert merged.table("quests")[1]["locales"] == {"enUS", "deDE"}
    assert any("deDE" in warning and "name_local" in warning for warning in merged.warnings)


def test_a_recording_in_english_only_has_no_name_warning(tmp_path):
    assert merged_of(tmp_path, {"enUS": dataset(quests={1: {"title": "A"}})}).warnings == []


def test_zone_of_climbs_to_the_first_zone_map_and_gives_none_for_a_known_map_without_a_zone(tmp_path):
    merged = merged_of(tmp_path, {"enUS": dataset(maps={
        1: {"name": "Continent", "type": 2}, 1429: {"name": "Elwynn", "type": 3, "parent": 1},
        1500: {"name": "Cave", "type": 4, "parent": 1429}, 1501: {"name": "Deeper", "type": 5, "parent": 1500},
        2000: {"name": "Orphan", "type": 6, "parent": 0}, 3000: {"name": "Loop", "type": 5, "parent": 3001},
        3001: {"name": "Loop 2", "type": 5, "parent": 3000}})})
    assert recorder.zone_of(merged, 1429) == 1429
    assert recorder.zone_of(merged, 1501) == 1429
    assert recorder.zone_of(merged, 2000) is None
    assert recorder.zone_of(merged, 1) is None
    assert recorder.zone_of(merged, 3000) is None  # a loop stops after 10 hops
    assert recorder.zone_of(merged, 9999) == 9999  # not stored: taken as a zone itself
    assert recorder.zone_of(merged, None) is None


# the schema ------------------------------------------------------------------------------------------------------

def test_fields_equal_the_schema_fixture_the_addon_specs_check_too():
    schema = lua_table.parse_assignments(SCHEMA_FIXTURE.read_text(encoding="utf-8"))["WoWForeverAP_RecorderSchema"]
    assert {table: sorted(fields) for table, fields in schema.items()} == {
        table: sorted(fields) for table, fields in recorder.FIELDS.items()}


def test_every_merge_rule_named_in_fields_exists():
    rules = {rule for fields in recorder.FIELDS.values() for rule in fields.values()}
    assert rules == {"first", "min", "max", "sum", "any", "set", "map_first", "map_sum", "map_min",
                     "difficulties", "intersect", "list", "name"}


def test_the_shipped_apworld_data_is_never_written(tmp_path):
    def digest():
        files = (APWORLD_DIR / "data").glob("*.csv")
        return {file.name: hashlib.sha256(file.read_bytes()).hexdigest() for file in files}

    before = digest()
    path = write_recorder(tmp_path / "WoWForeverAP_Recorder.lua", {"enUS": dataset(
        maps={1429: {"name": "Elwynn Forest", "type": 3, "min": 1, "max": 99}}, quests={6: {"title": "Changed"}})})
    assert tool.main([str(path), "--out", str(tmp_path / "out")]) == 0
    assert before and digest() == before


def test_every_output_file_is_written_into_out_only(tmp_path, capsys):
    path = write_recorder(tmp_path / "in" / "WoWForeverAP_Recorder.lua", {"enUS": dataset(quests={1: {"title": "A"}})})
    out = tmp_path / "out"
    assert tool.main([str(path), "--out", str(out)]) == 0
    assert sorted(file.name for file in out.iterdir()) == sorted([
        "zones.csv", "quests.csv", "encounters.csv", "discoveries.csv", "instances.csv", "professions.csv",
        "recipes.csv", "recipe_sources.csv", "evidence_zones.csv", "evidence_quests.csv", "evidence_quest_lines.csv",
        "evidence_encounters.csv", "evidence_instances.csv", "evidence_journal.csv", "evidence_areas.csv",
        "evidence_factions.csv", "evidence_professions.csv", "evidence_trainers.csv", "evidence_recipe_items.csv",
        "evidence_recipes.csv", "evidence_battlegrounds.csv", "evidence_lfg.csv", "sources.csv",
        "compare_report.txt"])
    assert sorted(file.name for file in (tmp_path / "in").iterdir()) == ["WoWForeverAP_Recorder.lua"]
    assert f"client build: 1.60.1 ({BUILD})" in capsys.readouterr().out


def test_no_output_file_holds_the_account_folder_name_and_sources_are_numbered_in_input_order(tmp_path, capsys):
    account = "SOMEACCOUNT#1"
    first = write_recorder(tmp_path / "WTF" / "Account" / account / "SavedVariables" / "WoWForeverAP_Recorder.lua",
                           {"enUS": dataset(quests={1: {"title": "A"}}, sources={"maps": {"status": "ok"}}),
                            "deDE": dataset(sources={"maps": {"status": "empty"}})})
    second = write_recorder(tmp_path / "other" / "Recorder copy.lua", {"enUS": dataset(quests={2: {"title": "B"}})})
    out = tmp_path / "out"
    assert tool.main([str(first), str(second), "--out", str(out)]) == 0
    assert tool.main([str(tmp_path), str(second), "--out", str(out / "folder")]) == 0
    for folder in (out, out / "folder"):
        for file in folder.glob("*.*"):
            assert account not in file.read_text(encoding="utf-8"), file.name
    origins = {line["origin"] for line in csv.DictReader(
        line for line in (out / "sources.csv").read_text(encoding="utf-8").splitlines()
        if not line.startswith("#"))}
    assert origins == {"1 WoWForeverAP_Recorder.lua", "2 Recorder copy.lua"}
    captured = capsys.readouterr()
    assert account not in captured.out + captured.err


def test_the_numbers_of_the_sources_follow_the_input_files_not_the_locales(tmp_path):
    first = write_recorder(tmp_path / "b" / "WoWForeverAP_Recorder.lua", {"enUS": dataset(), "deDE": dataset()})
    second = write_recorder(tmp_path / "a" / "WoWForeverAP_Recorder.lua", {"enUS": dataset()})
    datasets = recorder.read_inputs([first, second])  # the order of the arguments, not of the paths
    assert [(d.origin, d.locale) for d in datasets] == [
        ("1 WoWForeverAP_Recorder.lua", "deDE"), ("1 WoWForeverAP_Recorder.lua", "enUS"),
        ("2 WoWForeverAP_Recorder.lua", "enUS")]
