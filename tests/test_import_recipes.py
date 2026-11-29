"""tools/import_recipes.py: recipes and their sources from ATT's data, on a hand-written fixture (plan 017)."""
import csv
import shutil
from pathlib import Path

import import_recipes as tool
import pytest
from import_att import AttImportError
from worlds.wow_forever import data_loader

FIXTURE = Path(__file__).parent / "fixtures" / "att_recipes"
SHA = "8352616d2359e8595d4c1ac26769a067020826a7"
BUILD = "1.60.1.70959"


@pytest.fixture(scope="module")
def imported():
    return tool.run_import(FIXTURE, tool.shipped_data_files(), SHA)


@pytest.fixture
def recipes(imported):
    return {recipe.spell_id: recipe for recipe in imported[0].recipes}


@pytest.fixture
def sources(imported):
    by_spell: dict[int, set[tuple]] = {}
    for row in imported[0].sources:
        by_spell.setdefault(row.spell_id, set()).add((row.source, row.ui_map_id, row.instance_id, row.faction))
    return by_spell


@pytest.fixture
def reasons(imported):
    """spell -> every reason a place or the recipe itself was left out."""
    found: dict[int, set[str]] = {}
    for skip in imported[0].skips:
        found.setdefault(skip.spell_id, set()).add(skip.reason)
    return found


@pytest.fixture
def att_copy(tmp_path):
    root = tmp_path / "att"
    shutil.copytree(FIXTURE, root)
    return root


# --- the master list -------------------------------------------------------------------------------------------

def test_the_kept_recipes_are_the_ones_with_a_source(recipes):
    assert set(recipes) == {100, 103, 106, 107, 111, 112, 117, 118, 119, 200, 300}


def test_rank_spells_and_spells_learned_at_skill_0_are_not_recipes(recipes, reasons):
    assert 1 not in recipes and 1 not in reasons  # "Alchemy (Apprentice)" is skipped without a trace
    assert 400 not in recipes
    assert reasons[400] == {"learned-at-0"}


def test_a_section_that_is_no_profession_is_reported_and_its_recipes_are_ignored(recipes, imported):
    assert 500 not in recipes
    assert [skip.name for skip in imported[0].skips if skip.reason == "unknown-section"] == ["Jewelcrafting"]


def test_a_recipe_the_game_grants_by_itself_is_dropped_and_reported(recipes, reasons):
    assert 101 not in recipes
    assert reasons[101] == {"auto-learned"}  # AcquireMethod 1, though ATT's structure lists it for the trainer


def test_a_recipe_that_is_not_on_its_skill_line_is_dropped_and_reported(recipes, reasons):
    assert 110 not in recipes
    assert reasons[110] == {"not-on-skill-line"}


def test_name_learned_at_and_profession_come_from_the_export_and_the_section(recipes):
    assert (recipes[100].name, recipes[100].learned_at, recipes[100].skill_line_id) == ("Trainer Elixir", 25, 171)
    assert (recipes[200].skill_line_id, recipes[200].learned_at) == (164, 80)  # Blacksmithing
    assert recipes[300].skill_line_id == 185  # Cooking


# --- trainers --------------------------------------------------------------------------------------------------

def test_a_spell_of_a_rank_group_without_a_rank_field_is_a_trainer_recipe(sources):
    assert sources[100] == {("trainer", 0, 0, "both")}
    assert sources[200] == {("trainer", 0, 0, "both")}


def test_a_cooking_trainer_recipe_comes_from_the_profession_recipe_list(sources):
    assert sources[300] == {("trainer", 0, 0, "both")}


def test_a_spell_listed_only_under_quest_in_the_profession_list_has_no_source(recipes, reasons):
    assert 301 not in recipes
    assert reasons[301] == {"no-source:no place in ATT"}


def test_a_specialisation_group_is_no_trainer_source(recipes, reasons):
    assert 102 not in recipes
    assert "trainer-group:SPECIALIST" in reasons[102]


def test_a_trainer_spell_with_a_future_timeline_is_dropped(recipes, reasons):
    assert 201 not in recipes
    assert "trainer-timeline" in reasons[201]


# --- items -----------------------------------------------------------------------------------------------------

def test_an_item_under_vendors_in_a_zone_is_a_vendor_row_with_the_zones_id_and_faction(sources):
    assert sources[103] == {("vendor", 1429, 0, "alliance")}  # Elwynn Forest is an alliance zone; isLimited is fine


def test_the_same_item_under_quests_is_reported_and_gives_no_row(recipes, reasons):
    assert 104 not in recipes
    assert "quest" in reasons[104]  # a quest in a zone and one in a dungeon, and the profession list's ITEM line


def test_an_item_only_in_the_world_drops_is_reported_and_its_recipe_dropped(recipes, reasons):
    assert 105 not in recipes
    assert "world-drop" in reasons[105]
    assert "no-source:world-drop" in reasons[105]


def test_a_world_drop_does_not_remove_another_source_of_the_same_recipe(sources, reasons):
    assert sources[107] == {("instance_drop", 0, 36, "both")}
    assert "world-drop" in reasons[107]


def test_a_city_vendor_is_always_open_and_takes_the_side_of_its_npc_or_its_city(sources):
    assert sources[106] == {("vendor", 0, 0, "horde"),  # Orgrimmar, HORDE_ONLY npc
                            ("vendor", 0, 0, "alliance")}  # Stormwind, neutral npc: the city's side


def test_a_fixed_drop_of_a_zone_is_a_drop_row_once_however_many_creatures_drop_it(sources):
    assert sources[117] == {("drop", 1436, 0, "alliance")}  # n(ZONE_DROPS) and n(RARES) give one row


def test_the_npc_side_narrows_a_zone_open_to_both_and_a_neutral_npc_keeps_both(sources):
    assert sources[118] == {("vendor", 1440, 0, "alliance"), ("vendor", 1440, 0, "both")}


def test_an_npc_of_the_other_side_than_its_zone_is_dropped(recipes, reasons):
    assert 116 not in recipes
    assert "faction-mismatch" in reasons[116]


def test_a_group_of_the_structures_files_is_read_where_a_vendor_refers_to_it(sources):
    assert sources[119] == {("vendor", 1429, 0, "alliance")}


def test_a_dungeon_is_matched_by_the_name_of_its_root_and_a_raid_outside_the_data_is_reported(recipes, reasons):
    assert 120 not in recipes
    assert "instance-not-in-data" in reasons[120]  # "A Raid Not In The Data" is no instances.csv name


def test_an_item_with_a_future_timeline_on_its_npc_is_dropped(recipes, reasons):
    assert 109 not in recipes
    assert "timeline:created" in reasons[109]


def test_holiday_and_other_files_do_not_give_a_source(recipes, reasons):
    assert 108 not in recipes
    assert "other:holidays" in reasons[108]


def test_an_item_that_needs_reputation_or_a_currency_is_dropped(recipes, reasons):
    assert 114 not in recipes and 115 not in recipes
    assert "reputation" in reasons[114]
    assert "currency" in reasons[115]


def test_a_place_outside_the_zones_and_the_cities_is_reported(recipes, reasons):
    assert 113 not in recipes
    assert "zone-not-in-data" in reasons[113]


def test_an_item_whose_effect_is_not_a_learn_effect_is_not_a_recipe_item(sources):
    assert ("vendor", 1429, 0, "alliance") not in sources[100]  # item 5999 is a use effect of spell 100


# --- names -----------------------------------------------------------------------------------------------------

def test_duplicate_names_of_one_profession_get_the_spell_suffix(imported):
    result = imported[0]
    assert result.suffixed == {111, 112}
    text = tool.render_recipes_csv(result.recipes, result.suffixed, SHA, BUILD)
    data = data_loader.parse_game_data({**tool.shipped_data_files(), "recipes.csv": text,
                                        "recipe_sources.csv": tool.render_sources_csv(result.sources, SHA, BUILD)})
    assert data.recipes_by_id[111].location_name == "Learn Alchemy: Twin Elixir (#111)"
    assert data.recipes_by_id[112].location_name == "Learn Alchemy: Twin Elixir (#112)"
    assert data.recipes_by_id[100].location_name == "Learn Alchemy: Trainer Elixir"


# --- output ----------------------------------------------------------------------------------------------------

def test_the_generated_files_load_with_the_data_loader(imported):
    result = imported[0]
    files = {**tool.shipped_data_files(),
             "recipes.csv": tool.render_recipes_csv(result.recipes, result.suffixed, SHA, BUILD),
             "recipe_sources.csv": tool.render_sources_csv(result.sources, SHA, BUILD)}
    data = data_loader.parse_game_data(files)
    assert len(data.recipes) == 11
    assert {source.source for source in data.recipe_sources} == {"trainer", "vendor", "drop", "instance_drop"}


def test_the_headers_cite_the_commit_the_build_and_the_licence(imported):
    result = imported[0]
    for text in (tool.render_recipes_csv(result.recipes, result.suffixed, SHA, BUILD),
                 tool.render_sources_csv(result.sources, SHA, BUILD)):
        lines = text.splitlines()
        assert lines[0].startswith("# GENERATED by tools/import_recipes.py")
        assert f"commit {SHA}, build {BUILD}" in lines[1]
        assert "MIT, AllTheThings contributors" in lines[1]


def test_rows_are_ordered_by_profession_skill_and_spell_and_sources_by_spell_then_kind(imported):
    result = imported[0]
    lines = tool.render_recipes_csv(result.recipes, result.suffixed, SHA, BUILD).splitlines()
    cells = [next(csv.reader([line])) for line in lines if line[0].isdigit()]
    order = [(int(c[1]), int(c[3]), int(c[0])) for c in cells]
    assert order == sorted(order)
    assert [int(c[0]) for c in cells] == [200, 100, 103, 106, 107, 111, 112, 117, 118, 119, 300]
    keys = [row.sort_key for row in result.sources]
    assert keys == sorted(keys)


def test_the_report_gives_counts_per_profession_and_source_and_every_reason(imported):
    result, game_data, master_count = imported
    report = tool.build_report(result, game_data, master_count)
    assert f"commit {SHA}, build {BUILD}" in report
    assert f"{master_count} recipe spells in ATT's Skill Level Requirements, 11 kept" in report
    assert "Alchemy" in report and "Cooking" in report
    for reason in ("auto-learned", "world-drop", "quest", "reputation", "currency", "zone-not-in-data",
                   "faction-mismatch", "instance-not-in-data", "trainer-group", "trainer-timeline", "learned-at-0",
                   "unknown-section", "not-on-skill-line", "no-source"):
        assert f"  {reason}: " in report, reason
    assert "    101  Auto Potion" in report
    assert "(trainer-group:SPECIALIST)" in report


def test_the_report_counts_a_recipe_once_per_source_kind(imported):
    result, game_data, master_count = imported
    alchemy = next(line for line in tool.build_report(result, game_data, master_count).splitlines()
                   if line.strip().startswith("Alchemy"))
    recipes, trainer, vendor, drop, instance_drop = (int(cell) for cell in alchemy.split()[1:])
    assert (recipes, trainer, vendor, drop, instance_drop) == (9, 1, 6, 1, 1)


# --- inputs and the command line -------------------------------------------------------------------------------

def test_main_writes_the_files_and_check_passes_then_fails_on_a_changed_file(att_copy, tmp_path, capsys):
    recipes, sources, report = tmp_path / "recipes.csv", tmp_path / "sources.csv", tmp_path / "report.txt"
    args = ["--att-root", str(att_copy), "--recipes", str(recipes), "--sources", str(sources),
            "--report", str(report)]
    # the SHA check is skipped with --att-root; run_import records the pinned commit
    assert tool.main(args) == 0
    assert "11 recipes" in capsys.readouterr().out
    assert report.read_text(encoding="utf-8").startswith("Recipe import report")
    assert tool.main([*args, "--check"]) == 0
    sources.write_text(sources.read_text(encoding="utf-8") + "# changed\n", encoding="utf-8")
    assert tool.main([*args, "--check"]) == 1
    assert "differs from the ATT import" in capsys.readouterr().err
    recipes.write_text(recipes.read_text(encoding="utf-8").replace("Trainer Elixir", "Other"), encoding="utf-8")
    assert tool.main([*args, "--check"]) == 1


def test_check_fails_when_a_file_is_missing(att_copy, tmp_path, capsys):
    assert tool.main(["--att-root", str(att_copy), "--recipes", str(tmp_path / "no.csv"),
                      "--sources", str(tmp_path / "no2.csv"), "--check"]) == 1
    assert "differs from the ATT import" in capsys.readouterr().err


def test_a_missing_att_root_points_at_the_fetch_script(tmp_path, capsys):
    assert tool.main(["--att-root", str(tmp_path / "nothing")]) == 1
    assert "scripts/fetch_att.sh" in capsys.readouterr().err


def test_a_syntax_error_in_a_structure_file_is_an_error_with_its_path(att_copy, capsys):
    (att_copy / ".config" / "structures" / "alchemy.lua").write_text("ALCHEMY_RECIPES = {\n", encoding="utf-8")
    assert tool.main(["--att-root", str(att_copy), "--recipes", str(att_copy / "r.csv"),
                      "--sources", str(att_copy / "s.csv"), "--report", str(att_copy / "r.txt")]) == 1
    error = capsys.readouterr().err
    assert error.startswith("error: ") and "alchemy.lua" in error


def test_a_syntax_error_in_a_zone_file_is_an_error_with_its_path(att_copy):
    (att_copy / "zones" / "kalimdor" / "ashenvale.lua").write_text("maproot(MAP.ASHENVALE, {\n", encoding="utf-8")
    with pytest.raises(AttImportError, match="ashenvale.lua"):
        tool.run_import(att_copy, tool.shipped_data_files(), SHA)


def test_a_city_missing_from_maps_lua_is_an_error(att_copy):
    maps = att_copy / ".config" / "constants" / "maps.lua"
    maps.write_text(maps.read_text(encoding="utf-8").replace("\tUNDERCITY = 1458;\n", ""), encoding="utf-8")
    with pytest.raises(AttImportError, match="MAP.UNDERCITY"):
        tool.run_import(att_copy, tool.shipped_data_files(), SHA)


def test_two_builds_are_an_error(att_copy):
    wago = att_copy / ".config" / ".wago"
    shutil.copy(wago / f"ItemEffect.{BUILD}.csv", wago / "ItemEffect.1.61.0.71000.csv")
    with pytest.raises(AttImportError, match="2 builds"):
        tool.run_import(att_copy, tool.shipped_data_files(), SHA)


def test_a_spell_id_too_large_for_the_id_scheme_is_left_out(att_copy):
    skills = att_copy / ".config" / "exports" / "Skill Level Requirements.lua"
    skills.write_text(skills.read_text(encoding="utf-8").replace(
        "\t[100] = 25,", "\t[20000000] = 30,\t-- Huge Elixir\n\t[100] = 25,"), encoding="utf-8")
    result = tool.run_import(att_copy, tool.shipped_data_files(), SHA)[0]
    assert 20000000 not in {recipe.spell_id for recipe in result.recipes}
    assert [skip.reason for skip in result.skips if skip.spell_id == 20000000] == ["id-out-of-range"]


def test_rows_that_fail_validation_are_an_error(att_copy, monkeypatch):
    monkeypatch.setattr(tool, "render_recipes_csv", lambda *args: tool.render_csv(
        [], tool.RECIPE_COLUMNS, [(1, 999, "Broken", 10, 1, "")]))
    with pytest.raises(AttImportError, match="the generated recipes fail validation.*skill_line_id 999"):
        tool.run_import(att_copy, tool.shipped_data_files(), SHA)


def test_the_real_checkout_matches_the_shipped_files_when_it_is_present():
    root = tool.att.DEFAULT_ATT_ROOT
    if not root.is_dir():
        pytest.skip("run scripts/fetch_att.sh to compare with the pinned ATT checkout")
    assert tool.main(["--check"]) == 0
