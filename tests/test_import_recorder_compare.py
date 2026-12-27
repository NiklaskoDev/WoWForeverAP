"""compare_report.txt: every section lists what the recording confirms, contradicts and adds (plan 027)."""
import _recorder_compare as compare
from _recorder_review import build_rows
from recorder_fixtures import dataset, merged_of, row, shipped

MAPS = {
    1: {"name": "Eastern Kingdoms", "type": 2},
    1429: {"name": "Elwynn Forest", "type": 3, "parent": 1},
    1431: {"name": "Duskwood", "type": 3, "parent": 1},
    1436: {"name": "Westfall", "type": 3, "parent": 1},
    1519: {"name": "Stormwind", "type": 3, "parent": 1},
}


def section(tmp_path, name, tables, data, locale="enUS"):
    """The lines of one section of the report."""
    merged = merged_of(tmp_path, {locale: dataset(**tables)})
    text = compare.compare_report(merged, build_rows(merged, data), data)
    block = text.split(f"== {name} ==\n", 1)[1].split("\n\n", 1)[0]
    return block.splitlines()


def numbers(lines):
    return {line.split(": ")[0]: int(line.split(": ")[1].split(" ")[0]) for line in lines if not line.startswith(" ")}


def test_the_report_has_a_header_and_every_section(tmp_path):
    merged = merged_of(tmp_path, {"enUS": dataset()})
    text = compare.compare_report(merged, build_rows(merged, shipped()), shipped())
    assert text.startswith("Recording compared with the shipped data")
    assert [line for line in text.splitlines() if line.startswith("== ")] == [
        f"== {name} ==" for name in ("zones", "quests", "encounters", "instances", "discoveries", "professions",
                                     "profession_tiers", "recipes", "recipe_sources", "reputations", "pvp")]


def test_zones_are_confirmed_different_new_or_not_seen(tmp_path):
    data = shipped(zones=[
        row(ui_map_id=1429, name="Elwynn Forest", min_level=1, max_level=10, faction="alliance"),
        row(ui_map_id=1431, name="Duskwood", min_level=18, max_level=30, faction="both"),
        row(ui_map_id=1436, name="Westfall", min_level=10, max_level=20, faction="both")])
    tables = {"maps": {
        1429: {**MAPS[1429], "min": 1, "max": 10, "pvp": {"Alliance": "friendly", "Horde": "hostile"}},
        1431: {**MAPS[1431], "min": 20, "max": 30, "pvp": {"Alliance": "friendly", "Horde": "hostile"}},
        1519: {**MAPS[1519], "min": 1, "max": 5}}}
    lines = section(tmp_path, "zones", tables, data)
    assert lines[:2] == ["confirmed: 1", "different: 1"]  # a row with two differences counts once
    assert "  1431 min_level: 18 -> 20" in lines and "  1431 faction: both -> alliance" in lines
    assert "new: 1" in lines and "  1519 Stormwind" in lines
    assert lines[-1] == "shipped rows not seen: 1 of 3"


def test_a_zone_confirmed_by_levels_from_mobs_and_a_faction_that_was_never_seen_is_not_a_difference(tmp_path):
    data = shipped(zones=[row(ui_map_id=1431, name="Duskwood", min_level=10, max_level=12, faction="horde")])
    lines = section(tmp_path, "zones", {"maps": {1431: {**MAPS[1431], "mobLevels": {10: 4, 12: 4}}}}, data)
    assert numbers(lines)["confirmed"] == 1 and numbers(lines)["different"] == 0


def test_quests_compare_zone_and_faction_and_call_a_level_different_only_when_offered_below_the_shipped_one(tmp_path):
    data = shipped(quests=[
        row(quest_id=1, name="Same", zone_ui_map_id=1429, req_level=5, faction="alliance"),
        row(quest_id=2, name="Wrong zone", zone_ui_map_id=1431, req_level=5, faction="both"),
        row(quest_id=3, name="Lower", zone_ui_map_id=1429, req_level=8, faction="both"),
        row(quest_id=4, name="Higher", zone_ui_map_id=1429, req_level=3, faction="both"),
        row(quest_id=5, name="Not seen", zone_ui_map_id=1429, req_level=3, faction="both")])
    tables = {"maps": MAPS, "quests": {
        1: {"title": "Same", "giverMap": 1429, "minOffered": 5, "factions": {"Alliance": True}},
        2: {"title": "Wrong zone", "giverMap": 1436, "minOffered": 5},
        3: {"title": "Lower", "giverMap": 1429, "minOffered": 6},
        4: {"title": "Higher", "giverMap": 1429, "minOffered": 9},
        9: {"title": "Brand new", "giverMap": 1429}}}
    lines = section(tmp_path, "quests", tables, data)
    assert numbers(lines) == {"confirmed": 2, "different": 2, "new": 1, "shipped rows not seen": 1}
    assert "  2 zone_ui_map_id: 1431 -> 1436" in lines and "  3 req_level: 8 -> 6" in lines
    assert not any(line.startswith("  4 ") for line in lines)  # offered above the shipped level: consistent
    assert "  9 Brand new" in lines and lines[-1] == "shipped rows not seen: 1 of 5"


def test_encounters_are_confirmed_by_a_kill_and_a_journal_entry_for_the_same_instance_is_its_own_category(tmp_path):
    data = shipped(encounters=[
        row(encounter_id=1, name="Killed", instance_id=36), row(encounter_id=2, name="Elsewhere", instance_id=36),
        row(encounter_id=3, name="Journal only", instance_id=36), row(encounter_id=4, name="Journal wrong map",
                                                                       instance_id=36),
        row(encounter_id=5, name="Nothing", instance_id=36)])
    kill = {"starts": 1, "kills": 1, "wipes": 0, "sizes": {}}
    tables = {"encounters": {1: {"name": "Killed", "instance": 36, "difficulties": {1: kill}},
                             2: {"name": "Elsewhere", "instance": 43, "difficulties": {1: kill}},
                             10: {"name": "New boss", "instance": 36, "bossKills": 1}},
              "journalEncounters": {50: {"name": "Journal only", "encounter": 3, "instance": 36},
                                    51: {"name": "x", "encounter": 4, "instance": 70}}}
    lines = section(tmp_path, "encounters", tables, data)
    assert "confirmed: 1" in lines and "different: 1" in lines and "  2 instance_id: 36 -> 43" in lines
    assert "in the journal for the same instance (not killed): 1" in lines and "  3 Journal only" in lines
    assert "new: 1" in lines and "  10 New boss" in lines
    assert lines[-1] == "shipped rows not seen: 2 of 5"


def test_instances_compare_the_entrance_and_the_minimum_level(tmp_path):
    data = shipped(instances=[row(instance_id=36, name="Deadmines", entrance_ui_map_id=1436, min_level=10),
                              row(instance_id=33, name="Shadowfang", entrance_ui_map_id=1431, min_level=14)])
    tables = {"maps": {**MAPS, 1436: {**MAPS[1436], "entrances": {8: True}}},
              "journalInstances": {8: {"name": "Deadmines", "instance": 36}, 9: {"name": "New", "instance": 70}},
              "lfgActivities": {1: {"map": 36, "minLevel": 12}, 2: {"map": 33, "minLevel": 14}}}
    lines = section(tmp_path, "instances", tables, data)
    assert "different: 2" not in lines
    assert "  36 min_level: 10 -> 12" in lines and "confirmed: 0" in lines
    assert "new: 1" in lines and "  70 New" in lines


def test_discoveries_are_confirmed_when_the_shipped_map_is_among_the_zones_of_the_area(tmp_path):
    data = shipped(discoveries=[row(area_id=1, name="A", ui_map_id=1431), row(area_id=2, name="B", ui_map_id=1436),
                                row(area_id=3, name="C", ui_map_id=1429)])
    tables = {"maps": MAPS, "areas": {1: {"name": "A", "maps": {1431: True, 1429: True}},
                                      2: {"name": "B", "maps": {1429: True}}, 7: {"name": "New", "maps": {1429: True}}}}
    lines = section(tmp_path, "discoveries", tables, data)
    assert "confirmed: 1" in lines and "  2 ui_map_id: 1436 -> 1429" in lines
    assert "  7 New" in lines and lines[-1] == "shipped rows not seen: 1 of 3"


def test_professions_compare_the_english_name(tmp_path):
    data = shipped(professions=[row(skill_line_id=171, name="Alchemy"), row(skill_line_id=164, name="Smithing")])
    tables = {"professions": {171: {"name": "Alchemy"}, 164: {"name": "Blacksmithing"}, 999: {"name": "Fishing"}}}
    lines = section(tmp_path, "professions", tables, data)
    assert "confirmed: 1" in lines and "  164 name: Smithing -> Blacksmithing" in lines and "  999 Fishing" in lines


def test_profession_tiers_compare_the_trainer_level_of_the_rank_and_confirm_a_recorded_cap(tmp_path):
    data = shipped(profession_tiers=[row(tier=1, name="Apprentice", max_skill=75, required_level=5),
                                     row(tier=2, name="Journeyman", max_skill=150, required_level=10),
                                     row(tier=3, name="Expert", max_skill=225, required_level=20)])
    tables = {"professions": {171: {"name": "Alchemy", "maxSkills": {75: True, 150: True, 300: True}}},
              "trainerServices": {"Apprentice Alchemy|Apprentice": {"rank": "Apprentice", "reqLevel": 5},
                                  "Journeyman Alchemy|Journeyman": {"rank": "Journeyman", "reqLevel": 12}}}
    lines = section(tmp_path, "profession_tiers", tables, data)
    assert "confirmed: 1" in lines and "different: 1" in lines
    assert "  tier 2 required_level: 10 -> 12" in lines
    assert not any("max_skill:" in line for line in lines)  # a cap that no tier has says nothing against a tier
    assert "new: 1" in lines and "  max_skill 300" in lines


def test_a_profession_at_one_cap_does_not_contradict_the_other_tiers(tmp_path):
    data = shipped(profession_tiers=[row(tier=1, name="Apprentice", max_skill=75, required_level=5),
                                     row(tier=2, name="Journeyman", max_skill=150, required_level=10),
                                     row(tier=3, name="Expert", max_skill=225, required_level=20),
                                     row(tier=4, name="Artisan", max_skill=300, required_level=35)])
    lines = section(tmp_path, "profession_tiers", {"professions": {185: {"name": "Cooking", "maxSkills": {75: True}}}},
                    data)
    assert numbers(lines) == {"confirmed": 1, "different": 0, "new": 0, "shipped rows not seen": 3}


def test_the_rank_of_a_non_english_service_is_not_compared(tmp_path):
    data = shipped(profession_tiers=[row(tier=1, name="Apprentice", max_skill=75, required_level=5)])
    tables = {"trainerServices": {"X|Lehrling": {"rank": "Apprentice", "reqLevel": 99}}}
    lines = section(tmp_path, "profession_tiers", tables, data, locale="deDE")
    assert numbers(lines)["different"] == 0


def test_recipes_compare_the_trainer_skill_and_count_a_learned_skill_only_when_it_is_below_the_shipped_one(tmp_path):
    data = shipped(recipes=[
        row(spell_id=100, name="Bandage", learned_at=40, skill_line_id=129),
        row(spell_id=200, name="Potion", learned_at=10, skill_line_id=129),
        row(spell_id=300, name="Late", learned_at=40, skill_line_id=129),
        row(spell_id=400, name="Trainer", learned_at=40, skill_line_id=129),
        row(spell_id=500, name="Trainer differs", learned_at=40, skill_line_id=129)])
    tables = {"recipes": {100: {"name": "Bandage", "learnedAtSkill": 40}, 200: {"name": "Potion", "learnedAtSkill": 5},
                          300: {"name": "Late", "learnedAtSkill": 60}, 400: {"name": "Trainer", "learnedAtSkill": 5},
                          500: {"name": "Trainer differs"}, 600: {"name": "Brand new"}},
              "trainerServices": {"Trainer|": {"spell": 400, "reqSkill": 40},
                                  "Trainer differs|": {"spell": 500, "reqSkill": 45}}}
    lines = section(tmp_path, "recipes", tables, data)
    assert "  200 learned_at: 10 -> 5" in lines  # learned below the shipped skill: it can be learned lower
    assert "  500 learned_at: 40 -> 45" in lines  # the trainer's requirement is compared as before
    assert not any(line.startswith("  300 ") for line in lines)  # learned late: says nothing
    assert not any(line.startswith("  400 ") for line in lines)  # the trainer's requirement wins over a learned skill
    assert numbers(lines)["confirmed"] == 2 and numbers(lines)["different"] == 2
    assert "  600 Brand new" in lines and lines[-1] == "shipped rows not seen: 1 of 5"


def test_recipe_sources_are_confirmed_by_a_trainer_a_vendor_a_drop_map_and_a_drop_instance(tmp_path):
    def source(spell, kind, map_id=0, instance=0):
        return row(spell_id=spell, source=kind, ui_map_id=map_id, instance_id=instance)

    data = shipped(recipes=[row(spell_id=100, name="Bandage", learned_at=1, skill_line_id=129),
                            row(spell_id=200, name="Potion", learned_at=1, skill_line_id=129)], recipe_sources=[
        source(100, "trainer"), source(200, "vendor", 1431), source(200, "drop", 1436),
        source(200, "instance_drop", 0, 36), source(200, "vendor", 0)])
    tables = {"maps": MAPS, "trainerServices": {"Bandage|": {"spell": 100}},
              "recipeItems": {1: {"name": "Pattern: Potion", "taught": 200, "vendors": {5: 1431},
                                  "dropMaps": {1436: True}, "dropInstances": {36: True, 43: True}}}}
    lines = section(tmp_path, "recipe_sources", tables, data)
    assert "confirmed: 4" in lines and "different: 0" in lines
    assert "  200 instance_drop map 0 instance 43" in lines
    assert lines[-1] == "shipped rows not seen: 1 of 5"  # the city vendor


def test_reputations_need_the_faction_and_a_matching_side(tmp_path):
    data = shipped(reputations=[
        row(faction_id=1, standing=5, faction_side="both"), row(faction_id=2, standing=5, faction_side="alliance"),
        row(faction_id=3, standing=5, faction_side="alliance"), row(faction_id=4, standing=5, faction_side="both"),
        row(faction_id=5, standing=5, faction_side="both")])
    tables = {"factions": {
        1: {"name": "A", "sides": {"Alliance": True, "Horde": True}}, 2: {"name": "B", "sides": {"Alliance": True}},
        3: {"name": "C", "sides": {"Horde": True}}, 4: {"name": "D", "sides": {"Alliance": True}},
        5: {"name": "E"}, 6: {"name": "New", "sides": {"Horde": True}}, 7: {"name": "Header", "header": True}}}
    lines = section(tmp_path, "reputations", tables, data)
    assert "confirmed: 2" in lines and "  3/5 faction_side: alliance -> horde" in lines
    assert "new: 1" in lines and "  6 New" in lines
    # one side only says nothing about "both", and faction 5 has no side at all
    assert lines[-1] == "shipped rows not seen: 2 of 5"


def test_pvp_compares_the_battleground_map_and_the_level_it_opens_at(tmp_path):
    data = shipped(pvp_milestones=[
        row(pvp_id=1, kind="hk_total", param=100, required_level=20),
        row(pvp_id=10, kind="bg_win", param=489, required_level=10), row(pvp_id=11, kind="bg_win", param=529,
                                                                          required_level=20),
        row(pvp_id=12, kind="bg_win", param=30, required_level=51)])
    tables = {"battlegrounds": {1: {"name": "Warsong", "map": 489, "levelUp": 10},
                                2: {"name": "Arathi", "map": 529, "minEnterable": 15}, 3: {"name": "New", "map": 77}},
              "instances": {30: {"name": "Alterac", "type": "pvp"}}}
    lines = section(tmp_path, "pvp", tables, data)
    assert "confirmed: 2" in lines and "  11 required_level: 20 -> 15" in lines
    assert "new: 1" in lines and "  77 New" in lines
    assert lines[-1] == "shipped rows not seen: 1 of 4"  # the kill milestone


def test_a_long_list_is_cut_after_200_lines(tmp_path):
    tables = {"maps": {number: {"name": f"Zone {number}", "type": 3} for number in range(1, 206)}}
    lines = section(tmp_path, "zones", tables, shipped())
    assert "new: 205" in lines and "  ... and 5 more" in lines


def test_the_lowest_level_that_could_enter_a_battleground_counts_only_when_below_the_shipped_level(tmp_path):
    data = shipped(pvp_milestones=[row(pvp_id=11, kind="bg_win", param=529, required_level=20),
                                   row(pvp_id=12, kind="bg_win", param=30, required_level=51)])
    tables = {"battlegrounds": {2: {"name": "Arathi", "map": 529, "minEnterable": 23},
                                3: {"name": "Alterac", "map": 30, "minEnterable": 51, "levelUp": 51}}}
    lines = section(tmp_path, "pvp", tables, data)
    assert not any("required_level" in line for line in lines)  # a level 23 character entering says nothing
    assert numbers(lines)["different"] == 0 and numbers(lines)["confirmed"] == 2


# quests (points 4 and 5) -----------------------------------------------------------------------------------------

def quest_lines(tmp_path, shipped_quests, recorded):
    data = shipped(quests=[row(quest_id=number, name=f"Quest {number}", req_level=1, **fields)
                           for number, fields in shipped_quests.items()])
    return section(tmp_path, "quests", {"maps": MAPS, "quests": recorded}, data)


def test_a_shipped_neutral_quest_seen_by_one_faction_is_not_a_difference(tmp_path):
    lines = quest_lines(
        tmp_path,
        {1: {"zone_ui_map_id": 1429, "faction": "both"}, 2: {"zone_ui_map_id": 1429, "faction": "horde"},
         3: {"zone_ui_map_id": 1429, "faction": "alliance"}, 4: {"zone_ui_map_id": 1429, "faction": "alliance"},
         5: {"zone_ui_map_id": 1429, "faction": "both"}},
        {1: {"title": "A", "giverMap": 1429, "factions": {"Alliance": True}},
         2: {"title": "B", "giverMap": 1429, "factions": {"Alliance": True}},
         3: {"title": "C", "giverMap": 1429, "factions": {"Alliance": True, "Horde": True}},
         4: {"title": "D", "giverMap": 1429, "factions": {"Alliance": True}},
         5: {"title": "E", "giverMap": 1429, "factions": {"Alliance": True, "Horde": True}}})
    assert "  1 faction: both -> alliance" not in lines
    assert "  2 faction: horde -> alliance" in lines  # a horde quest seen by an Alliance character: a difference
    assert "  3 faction: alliance -> both" in lines
    assert not any(line.startswith("  4 ") or line.startswith("  5 ") for line in lines)
    assert numbers(lines)["confirmed"] == 3 and numbers(lines)["different"] == 2


def test_the_quest_zone_is_compared_only_from_the_giver_or_start_map(tmp_path):
    shipped_quests = {number: {"zone_ui_map_id": 1429, "faction": "both"} for number in (1, 2, 3, 4)}
    lines = quest_lines(tmp_path, shipped_quests, {
        1: {"title": "A", "turnInMap": 1431},  # a turn-in map alone proves nothing
        2: {"title": "B", "startMap": 1431}, 3: {"title": "C", "giverMap": 1431, "turnInMap": 1429},
        4: {"title": "D", "giverMap": 1429, "turnInMap": 1431}})
    assert not any(line.startswith("  1 ") for line in lines)
    assert "  2 zone_ui_map_id: 1429 -> 1431" in lines and "  3 zone_ui_map_id: 1429 -> 1431" in lines
    assert not any(line.startswith("  4 ") for line in lines)
    assert numbers(lines)["different"] == 2 and numbers(lines)["confirmed"] == 1


def test_the_review_row_of_a_quest_still_falls_back_to_the_turn_in_zone(tmp_path):
    from recorder_fixtures import rows_of
    _, rows = rows_of(tmp_path, {"maps": MAPS, "quests": {1: {"title": "A", "turnInMap": 1431}}})
    assert rows.quests[1]["zone_ui_map_id"] == 1431


# instances (point 6) ----------------------------------------------------------------------------------------------

def test_the_level_of_a_visiting_character_is_no_evidence_for_the_instance_level(tmp_path):
    data = shipped(instances=[row(instance_id=36, name="Deadmines", entrance_ui_map_id=1436, min_level=10)])
    lines = section(tmp_path, "instances", {"instances": {36: {"name": "Deadmines", "minLevel": 23}}}, data)
    assert not any("min_level" in line for line in lines)
    assert numbers(lines)["different"] == 0
    from recorder_fixtures import rows_of
    _, rows = rows_of(tmp_path, {"instances": {36: {"name": "Deadmines", "minLevel": 23}}})
    assert rows.instances[36]["min_level"] is None
    lines = section(tmp_path, "instances", {"instances": {36: {"name": "Deadmines", "minLevel": 23}},
                                            "lfgActivities": {1: {"map": 36, "minLevel": 12}}}, data)
    assert "  36 min_level: 10 -> 12" in lines
