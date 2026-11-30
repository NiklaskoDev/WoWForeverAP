# 020 — English fallback quest names from our own data

Status: implemented (live-client check pending)
Type: feature
Version impact: minor — visible improvement in the addon (quest names instead of "Quest <id>"); adds a table to the addon's generated data (internal to the addon zip, no SavedVariables, slot data or apworld format change).

## Goal
When the game cannot (yet) give a quest title, the Checks tab, the "check recorded" chat line and every other `Names.quest` caller show the English quest name from `quests.csv` instead of "Quest <id>". The localised game title still wins as soon as the client has it (hotfix 014's request-and-redraw stays). "Quest <id>" remains only for ids our data does not know.
Out of scope: localised names from our own data, changes to the request throttling (014 follow-up 2), names for other categories (they already fall back to generated English names).

## Reuse
- `tools/gen_addon_data.py` `build_generated` — add one table; the shared `lua_table.render` already escapes strings (used for Inbox names with quotes).
- `addon/WoWForeverAP/Core/Names.lua` — same fallback pattern as `Names.zone`, `Names.area`, `Names.faction` (game API → `ns.Data` → numbered label).
- `data_loader.Quest.name` (the `name` column of `quests.csv`) — the text the AP location name is built from, so the fallback matches hints and the spoiler.
- Hotfix 014's `requestQuestData` / `Panel.onQuestDataLoaded` stay unchanged.
- Nothing new: no new module, helper or file.

## Code layout
- `tools/gen_addon_data.py` — add `questNames` to the generated tables (D1); docstring line "Outputs" mentions it.
- `addon/WoWForeverAP/Data/Generated.lua` — regenerated, never hand-edited.
- `addon/WoWForeverAP/Core/Names.lua` — `Names.quest` falls back to `ns.Data.questNames`; header comment line 2 already describes the order.
- `addon/spec/names_spec.lua`, `addon/spec/panel_spec.lua`, `addon/spec/detect_spec.lua`, `addon/spec/package_spec.lua` — expectations that used real quest ids with "Quest <id>".
- `tests/test_gen_addon_data.py` — pin the new table.
- `CHANGELOG.md` — `[Unreleased]` → `Changed`.

## Data
No store. Generated addon data only (D1 = a):
- `ns.Data.questNames`: `{ [questId] = "English name" }`, one entry per row of `quests.csv` (about 1,725 today), value = `quest.name` verbatim (without `name_suffix`; the Checks tab already groups by zone, so the `(#id)` disambiguator is not needed).
- `ns.Data.quests` (id → zone id) stays exactly as it is.

## Interfaces
- `Names.quest(questId) -> string` — order: `C_QuestLog.GetTitleForQuestID` (non-empty) → else request the load once (014, unchanged) and return `ns.Data.questNames[questId]` → else `ns.L.QUEST_FMT:format(questId)`. Never errors when `ns.Data.questNames` lacks the id.
- `Names.isRequested(questId)` — unchanged: still true after a miss of the game title, also when the English fallback was shown (so the localised title replaces the English one on `QUEST_DATA_LOAD_RESULT`).

## Security and user data
None.

## UI
Checks tab quest rows and the `CHECK_RECORDED` chat line show English names until the game title loads; on non-English clients the row text then switches to the localised title (D2). No layout change. Names pass through the existing `Style.escape`.

## Steps
1. `tools/gen_addon_data.py` `build_generated`: after `"quests"`, add `"questNames": {quest.quest_id: quest.name for quest in data.quests},`. Update the module docstring's Outputs list ("zones, quests, quest names, ...").
2. Record the size of `addon/WoWForeverAP/Data/Generated.lua` (bytes), run `python tools/gen_addon_data.py`, record the new size; put both numbers in the PR description.
3. `Names.quest` in `addon/WoWForeverAP/Core/Names.lua`:
   ```lua
   function Names.quest(questId)
       local title = C_QuestLog and present(tryCall(C_QuestLog.GetTitleForQuestID, questId))
       if title then
           return title
       end
       requestQuestData(questId)
       return present(ns.Data.questNames[questId]) or ns.L.QUEST_FMT:format(questId)
   end
   ```
   Add a `---` doc line: game title, else the generated English name while the game loads it, else the numbered label.
4. Update specs (see Tests). For cases that must still show the numbered label, use an id absent from `quests.csv` (e.g. `999999`; `panel_spec.lua:255` already uses it).
5. `tests/test_gen_addon_data.py` `test_generated_tables_match_the_csv_data`: add the `questNames` assertions (see Tests).
6. `CHANGELOG.md` `[Unreleased]` → `### Changed`: "Quests the game has not loaded yet show their English name instead of 'Quest <id>'; the game's own (localised) title replaces it once loaded."
7. Verify: `ruff check .`, `pytest`, `bash scripts/ci.sh` (luacheck, busted, `gen_addon_data.py --check`, build).

## Tests
- `tests/test_gen_addon_data.py`: `tables["questNames"] == {q.quest_id: q.name for q in data.quests}`; `tables["questNames"][783] == "A Threat Within"`; `set(tables["questNames"]) == set(tables["quests"])`.
- `addon/spec/names_spec.lua` "quests":
  - no `C_QuestLog` → `Names.quest(783)` = "A Threat Within"; `Names.quest(999999)` = "Quest 999999".
  - game title known → the game title wins over the generated name (`GetTitleForQuestID(783)` = "Eine Bedrohung von innen" → that string).
  - title missing, `RequestLoadQuestByID` counts calls → `Names.quest(784)` twice = "Vanquish the Betrayers" both times, exactly one request; `isRequested(784)` true.
  - empty-string title (`""`) → generated name, not "".
  - request raising an error / no request API / `C_QuestLog = nil` → generated name for a known id, numbered label for 999999, no error.
  - `Names.location(locationId(QUEST, 783))` = "A Threat Within" (line 102).
- `addon/spec/panel_spec.lua`: rows at 143–145, 171, 209, 403, 434 expect the English names of ids 7, 783, 170, 747, 18; 014's redraw cases at 515/548: before the load the row shows "Vanquish the Betrayers", after `QUEST_DATA_LOAD_RESULT` with the stubbed title "Lazy Peons" the row shows "Lazy Peons" (pins that the game title replaces the fallback). Line 255 (unknown zone, 999999) unchanged.
- `addon/spec/detect_spec.lua:69`: expected chat line uses "A Threat Within".
- `addon/spec/package_spec.lua` "generated data": `questNames` is non-empty and every key of `questNames` is a key of `quests` and vice versa; every value is a non-empty string.

## Decisions for the programmer
Resolved 2026-11-29: the programmer accepted every recommendation below.
- **D1 Generated data layout** (internal addon data format) — (a) separate `questNames = { [id] = "name" }` table; `quests` stays id → zone, no reader changes. (b) `quests[id] = { zone = …, name = … }`; one table, but `Checks.lua:141`, `package_spec.lua:86`, `test_gen_addon_data.py:50` and the generator change. Recommend (a): additive, smaller diff, same size.
- **D2 Client language** — (a) English fallback on every client language; a German client shows the English name until the game title loads (usually under a second, 014), then German. (b) Only on English clients (`GetLocale()` `enUS`/`enGB`); others keep "Quest <id>" while loading. Recommend (a): a readable name beats a number, and the localised title replaces it automatically.

## Risks / follow-ups
- Result: `Data/Generated.lua` grew from 164,731 to 224,552 bytes (+59,821) with 1,725 `questNames` entries (quests.csv has 1,729 lines: comment lines + header). ATT annotations such as "[CATA+]" appear verbatim in fallback names.
- Generated.lua grows by roughly one string per quest (step 2 records the exact size). Lua 5.1's per-function constant limit (2^18) is far away; load time stays negligible. If 021 lands first or in parallel, both regenerate `Generated.lua`: resolve a merge conflict by re-running `python tools/gen_addon_data.py`, never by hand.
- ATT names carry annotations ("[CATA+]", "[A]", "(1/2)", "Crown of the Earth (3/6) / Teldrassil: …"). They are shown verbatim, the same text as the AP location names; only until the game title loads.
- Quests that a later data refresh removes from `quests.csv` but that are still in an older running seed show "Quest <id>" until the game title loads (same as today).
