# 018 — Trap items (honor-system prompts)

Status: implemented (live-client check pending)
Type: feature
Version impact: minor — new option, new item category and new items; default options (trap_percentage 0) generate exactly today's seeds, older inboxes and seeds keep working.

## Goal
A `trap_percentage` option turns that share of the filler items into traps. A received trap shows an honor-system
prompt in the game ("no mount until your next level", "hearthstone locked for 30 minutes", ...). The addon tracks
how long each trap lasts and warns when the player breaks it. It never blocks, cancels or automates anything.

Out of scope: per-trap weights or an enabled-traps list, a duration option, DeathLink or any other server-side trap
effect, a client-side change (the inbox already carries every received item id), traps that touch protected actions.

## Reuse
- `ids.py` / `Core/Ids.lua`: new item category `TRAP = 6`, the next free number (1-4 in use, 5 reserved for dungeon access). Decision D1.
- `data_loader.py`: CSV parsing helpers (`_read_rows`, `_Unique`, `_int`, `_choice`, `_text`, `_require_release`, `_native_in_range`, `_check_item_names_unique`). A new `traps.csv` because traps need two columns (`ends`, `minutes`) that `misc_items.csv` does not have, and its parser has fixed columns.
- `items.build_item_table` / `build_pool`: traps go in at the filler step.
- `descriptions.py`: `misc_item_description` pattern for a new `trap_description`. `tools/gen_addon_data.py`: `Generated.lua` tables and the guide's item reference.
- Addon: `Inbox.items` (ordered received list), `Tracker.linkedSlot`, `DB` slot table pattern (`carePackagesUsed`), `Notify.alert` (raid-warning prompt) and `Notify.say`, `Economy.register` pattern for registering events with a `pcall` fallback, `Level.onLevelUp` hook point, Panel `ruleRows`, `Commands` handlers, `Names.item`.
- New `Rules/Traps.lua`: no existing module holds timed state. It follows `Rules/Economy.lua` (pure functions that take db/slot, plus a thin event layer).

## Code layout
- `apworld/wow_forever/ids.py` — `ItemCat.TRAP = 6  # native: curated id (traps.csv)`.
- `apworld/wow_forever/data/traps.csv` — new: trap definitions.
- `apworld/wow_forever/data_loader.py` — `Trap` dataclass, `TRAP_ENDS`, `_parse_traps`, `GameData.traps`, add the file to `DATA_FILES`, item-name uniqueness covers traps.
- `apworld/wow_forever/options.py` — `TrapPercentage` option, field `trap_percentage` in `WoWForeverOptions` (last field).
- `apworld/wow_forever/items.py` — trap items in `build_item_table`, `trap_count` + trap draw in `build_pool`.
- `apworld/wow_forever/descriptions.py` — `trap_description`; `build_item_descriptions` includes traps.
- `apworld/wow_forever/__init__.py` — docstring sentence on traps; nothing else (the pool change is in `items.py`).
- `tools/gen_addon_data.py` — `traps` table in `Generated.lua`; a "Traps" table in the guide section.
- `apworld/wow_forever/docs/en_World of Warcraft Forever.md` — option text + regenerated item reference.
- `addon/WoWForeverAP/Core/Ids.lua` — `TRAP = 6`.
- `addon/WoWForeverAP/Data/Generated.lua` — regenerated.
- `addon/WoWForeverAP/Core/DB.lua` — `DB.trapState(db, slotKey)`.
- `addon/WoWForeverAP/Rules/Traps.lua` — new: activation, stacking, countdown, level end, violation warnings, lines for chat/panel.
- `addon/WoWForeverAP/WoWForeverAP.toc` — `Rules\Traps.lua` after `Rules\Warnings.lua` (update `package_spec` if it pins the list).
- `addon/WoWForeverAP/Core/Names.lua` — `Names.item` names `TRAP` items.
- `addon/WoWForeverAP/Detect/Level.lua` — call `ns.Traps.onLevelUp(slotKey)` in `Level.onLevelUp` once the slot is found.
- `addon/WoWForeverAP/Main.lua` — `refreshLinkedCharacter` calls `ns.Traps.refresh(character, slotKey, slot)` after `Notify.newItems`.
- `addon/WoWForeverAP/UI/Panel.lua` — "Traps" section in `ruleRows`.
- `addon/WoWForeverAP/Commands.lua` — `/wfap traps`, help line.
- `addon/WoWForeverAP/Locales/enUS.lua`, `deDE.lua` — new strings.
- `CHANGELOG.md` — `[Unreleased]` → Added.

## Data
`apworld/wow_forever/data/traps.csv` (comment header like `misc_items.csv`: native ids permanent once released):
```
native_id,key,name,ends,minutes,release
1,grounded,Grounded Trap,level,60,1
2,hearth_lock,Hearthstone Lock Trap,timer,30,1
3,flight_ban,Flight Ban Trap,timer,30,1
```
- `ends`: `level` (ends at the next character level, or after `minutes` of play, whichever comes first — decision D4) or `timer` (ends after `minutes` of play).
- Validation (each a `DataError` with file and line): `native_id` unique and in range for `ItemCat.TRAP`; `key` unique and matching `^[a-z_]+$`; `ends` in `TRAP_ENDS = ("level", "timer")`; `minutes` 1..1440; `release` known; names unique against every other item (extend `_check_item_names_unique`). An empty file is allowed (`traps: tuple[Trap, ...] = ()` default).
- `Trap` dataclass (frozen): `native_id: int, key: str, name: str, ends: str, minutes: int, release: int`.
- The trap set (three traps, their texts and durations) is decision D5.

SavedVariables `WoWForeverAP_DB` (additive, no schema bump; `DB.migrate` unchanged):
```
db.slots[slotKey].traps = {
  cursor = <number of inbox items already scanned for traps>,
  active = { [trapKey] = { remaining = <seconds of play left>, levels = <level-ups left, level traps only> } },
}
```
`DB.trapState(db, slotKey)` creates/repairs the table: non-table → `{ cursor = 0, active = {} }`; `cursor` not a non-negative integer → 0; `active` entries whose key is not a known trap key in `ns.Data.traps` or whose `remaining` is not a positive number are dropped; `levels` non-number → nil.

`Generated.lua`: `ns.Data.traps = { [native] = { key=, name=, ends=, minutes=, release= } }`.

## Interfaces
Python
- `options.TrapPercentage(Range)`: `display_name = "Trap Percentage"`, `range_start = 0`, `range_end = 100`, `default = 0`. Doc: "Percentage of the filler items (Traveler's Tale) that become traps. A trap is an honor-system prompt in the game, such as no mount until your next level or no hearthstone for 30 minutes of play. The addon only reminds and warns; it never blocks anything. 0 keeps the item pool as before."
- `items.trap_count(filler_slots: int, percentage: int) -> int`: `(filler_slots * percentage + 50) // 100` (rounded half up like `locations.sample_by_weight`); 0 when either is 0.
- `items.build_pool`: after care packages, `filler_slots = location_count - len(names)`; `count = trap_count(filler_slots, world.options.trap_percentage.value)`; `available = [t.name for t in sorted(world.data.traps, key=native_id) if t.release <= world.content_release]`; when `available` is empty, `count = 0`; each of the `count` traps is `world.random.choice(available)`. Then the remaining slots get filler. No `world.random` call when `count == 0` — required so the default-seed digest stays the same.
- `build_item_table`: each trap → `(ids.item_id(ids.ItemCat.TRAP, trap.native_id), ItemClassification.trap)`.
- `descriptions.trap_description(trap) -> str`: e.g. Grounded: "Trap (honor system): no mount until your next character level, at most 60 minutes of play. The addon announces it and warns when you mount; it blocks nothing." Built from `ends`/`minutes` plus a per-key rule dict `TRAP_RULES = {"grounded": ("no mount", "when you mount"), "hearth_lock": ("no hearthstone", "when you start a hearthstone cast"), "flight_ban": ("no flight paths", "when you open the flight map")}`; a key without an entry raises `KeyError` (like `misc_item_description`).

Lua (`ns.Traps`; the pure functions take `db`, `slotKey`, `slot` so specs run without the game)
- Constants: `Traps.MAX_STACK = 3` (decision D3), `Traps.TICK_SECONDS = 10`, `Traps.HEARTHSTONE_SPELLS = { [8690] = true }`.
- `Traps.definition(itemId) -> def|nil` — `ns.Data.traps[native]` for an id of category `TRAP` (`Ids.tryDecode`).
- `Traps.activate(state, def) -> "new"|"extended"|"capped"` — not active: `remaining = minutes*60`, plus `levels = 1` for `level` traps. Active: `remaining = min(remaining + minutes*60, MAX_STACK*minutes*60)`, `levels = min(levels + 1, MAX_STACK)`; `"capped"` when neither grew.
- `Traps.scan(db, slotKey, slot) -> results` — walks `Inbox.items(slot)` from `cursor + 1`; for each trap id calls `activate` and appends `{ def = def, result = result }`; a trap-category id without a definition (newer apworld) appends `{ unknown = native }`; sets `cursor = #items`. When `#items < cursor` (inbox replaced), sets `cursor = #items` and activates nothing.
- `Traps.tick(db, slotKey, elapsedSeconds) -> endedDefs` — subtracts from every active `remaining`; removes and returns those at or below 0.
- `Traps.levelUp(db, slotKey) -> endedDefs` — `levels - 1` on every active level trap; removes those at 0.
- `Traps.isActive(db, slotKey, key) -> bool`.
- `Traps.lines(db, slotKey) -> { string }` — one line per active trap, sorted by key: `TRAP_LINE_TIMER` ("%s: %d min of play left") or `TRAP_LINE_LEVEL` ("%s: until your next level, at most %d min of play"); minutes rounded up.
- Event layer:
  - `Traps.refresh(character, slotKey, slot)` (login and `/reload`, from `Main`): `scan`; `"new"`/`"extended"` → `Notify.alert(L.TRAP_ACTIVATED:format(name, rule))`; `"capped"` → `Notify.say("TRAP_CAPPED", name)`; unknown → `Notify.say("TRAP_UNKNOWN", native)`; then, with traps active, `Notify.say("TRAP_ACTIVE_HEADER")` plus each of `Traps.lines` via `Notify.print`. `name` = `Names.item(id)`, `rule` = `L["TRAP_RULE_" .. key:upper()]`.
  - `Traps.onLevelUp(slotKey)` (from `Level.onLevelUp`): `levelUp`, ended → `Notify.say("TRAP_ENDED", name)`, then `ns.Panel.refresh()`.
  - Countdown (decision D2, played time): `C_Timer.NewTicker(TICK_SECONDS, Traps.onTick)` started at the end of the file when `type(C_Timer) == "table"`. `onTick` measures `GetTime()` since the previous tick (the first tick only stores the time) and calls `tick` for the slot of the logged-in linked character only (`Tracker.linkedSlot`); ended → `Notify.say("TRAP_ENDED", name)` and `ns.Panel.refresh()` (a no-op while the window is closed).
  - Violation warnings (decision D6), only while the trap is active for the linked character's slot, via `Notify.alert(L.TRAP_WARNING:format(name))`: `grounded` on `PLAYER_MOUNT_DISPLAY_CHANGED` when `IsMounted()` is true; `hearth_lock` on `UNIT_SPELLCAST_START(unit, castGUID, spellID)` with `unit == "player"` and `HEARTHSTONE_SPELLS[spellID]` (at cast start, so the player can still cancel; the addon never cancels); `flight_ban` on `TAXIMAP_OPENED`. Register each with `pcall(ns.Events.register, ...)` like `Economy.register`; the coder checks the three event names against the 12.x UI source as plan 002 did and lists any missing in the report. Only read-only API (`IsMounted`, `GetTime`, event payloads) — never `Dismount`, `SpellStopCasting`, `CloseTaxiMap` or any protected call.
- `Names.item`: `TRAP` category → `ns.L["ITEM_TRAP_" .. key:upper()]` when the locale has it, else `Data.traps[native].name`, else `ITEM_UNKNOWN` (same fallback shape as `fillerName`).
- `/wfap traps`: linked → `TRAP_ACTIVE_HEADER` + lines, or `TRAPS_NONE`; not linked / slot missing → the existing `NOT_LINKED` / `SLOT_MISSING`. `HELP_TRAPS` in the help list after `HELP_CARE`.

Locale keys (enUS + deDE): `ITEM_TRAP_GROUNDED`, `ITEM_TRAP_HEARTH_LOCK`, `ITEM_TRAP_FLIGHT_BAN`, `TRAP_RULE_GROUNDED` ("no mount"), `TRAP_RULE_HEARTH_LOCK` ("no hearthstone"), `TRAP_RULE_FLIGHT_BAN` ("no flight paths"), `TRAP_ACTIVATED` ("Trap! %s: %s (honor system)."), `TRAP_CAPPED`, `TRAP_UNKNOWN`, `TRAP_ENDED`, `TRAP_WARNING` ("%s is active: please stop (honor system)."), `TRAP_ACTIVE_HEADER`, `TRAP_LINE_TIMER`, `TRAP_LINE_LEVEL`, `TRAPS_NONE`, `TRAPS_HEADER` (panel), `HELP_TRAPS`.

## Security and user data
None. Item names come from our own data; nothing is written outside SavedVariables. ToS boundary (plan 001) held: prompts and warnings only.

## UI
- On-screen prompt: `Notify.alert` (raid-warning frame, red) on activation and on violation — the channel the zone warnings already use.
- Panel, Rules tab: after the economy block, `header(TRAPS_HEADER)`, then one indented `row` per `Traps.lines` entry, or `empty(TRAPS_NONE)`. Existing row builders and Style; no new frames. Read `docs/ai/ui.md` before the panel change.

## Steps
1. `ids.py` + `Core/Ids.lua`: `TRAP = 6`; run `python tools/gen_addon_data.py` for the ids fixture.
2. `traps.csv`, `Trap`, `_parse_traps`, `DATA_FILES`, `GameData.traps`, name-uniqueness check; data-loader tests.
3. `TrapPercentage` option + field; `items.trap_count`, `build_item_table`, `build_pool`; world tests incl. the default-digest pin.
4. `descriptions.trap_description`, `build_item_descriptions`; `gen_addon_data.py` (`traps` table, guide "Traps" table); regenerate `Generated.lua` and the guide; option section in the game guide (incl. D2/D3/D7 behaviour).
5. `DB.trapState`; `Rules/Traps.lua` pure part (`definition`, `activate`, `scan`, `tick`, `levelUp`, `isActive`, `lines`); toc entry; specs.
6. Event layer: `refresh` from `Main.refreshLinkedCharacter`, ticker, `Level.onLevelUp` hook, the three warnings.
7. `Names.item`, `/wfap traps`, help, Panel rules rows, locales enUS/deDE.
8. `CHANGELOG.md` `[Unreleased]` → Added: trap items. Run `pytest`, `bash scripts/ci.sh`, `ruff check .`, `luacheck addon`.

## Tests
Python
- Default options → the existing `DEFAULT_SEED_DIGEST` (unchanged test); explicit `trap_percentage=0` → same digest.
- `trap_count`: (0, x) → 0; (x, 0) → 0; (10, 25) → 3 (half up); (7, 100) → 7.
- `trap_percentage=100` → no "Traveler's Tale" in the pool, trap count = former filler count; progression and care packages unchanged; generic fill/beatability tests pass.
- `trap_percentage=50` → every trap item is `ItemClassification.trap`, only traps with `release <= content_release`, ids decode to `(ItemCat.TRAP, native)`.
- Item table has every trap as `ItemClassification.trap`; `item_descriptions` keys equal item table keys.
- Data loader: duplicate native id / key, bad `ends`, `minutes` 0 or 1441, unknown release, name clash with a zone item → `DataError` naming `traps.csv` and the line.
- `Generated.lua` and guide stay in sync with `gen_addon_data.py` (existing sync tests cover the new tables).

Lua (`addon/spec/traps_spec.lua`, plus additions to names/commands/panel/db/locale specs)
- `scan` activates each trap once; a second `scan` with the same inbox activates nothing; cursor follows `#items`; a shrunk inbox resets the cursor without activating.
- Stacking: a second copy extends `remaining` / `levels`; at `MAX_STACK` → `"capped"`, values unchanged; two different traps run side by side.
- `tick` subtracts seconds, ends traps at 0, leaves others; ticks for another slot change nothing.
- Level trap: one level-up ends a single copy; two copies need two level-ups; the minutes cap ends it without a level-up.
- Unknown trap native → `{ unknown = native }`, no error, cursor advances.
- `DB.trapState` repairs bad values (non-table, negative cursor, unknown key, non-number remaining).
- Warnings fire only while the trap is active, only for the matching event/spell, and not when unlinked.
- `Names.item` for each trap id → localized name; unknown trap native → `ITEM_UNKNOWN`.
- `/wfap traps` with and without active traps; Rules tab rows with and without traps.
- Locale spec: every new key in enUS and deDE.

## Decisions for the programmer
Resolved 2026-11-29: the programmer accepted every recommendation below. Item category 6 (`ItemCat.TRAP`) is confirmed free; recipe checks (plan 017) use location category 9, a separate table, so there is no clash.
- D1 Item category for traps (permanent id format) — (a) `ItemCat.TRAP = 6`, next free number; (b) another free number. Recommendation: (a). Plans 016–017/020–022 are written in parallel; if one also claims 6, the one approved second takes 7.
- D2 How a timed trap counts down, since items only arrive on `/reload` or login — (a) played time: starts when the addon first sees the trap, counts only while a character linked to the slot is logged in; (b) real time from first sight (`GetServerTime()` end stamp), also runs while offline. Recommendation: (a) — with (b) logging out for 30 minutes skips any trap, and the prompt means "30 minutes of play".
- D3 Stacking of the same trap — (a) each copy adds its duration (or one more level), capped at 3 copies' worth; (b) add without cap; (c) refresh to full length, no extension. Different traps always run side by side. Recommendation: (a) — traps queued while offline all arrive at the next login and must not add up to hours.
- D4 "Until your next level" for a character that cannot level (level cap, goal reached, profession-only play) — (a) also ends after 60 minutes of play, whichever comes first; (b) no cap. Recommendation: (a), otherwise the trap can last forever.
- D5 The trap set — (a) the three in `traps.csv` (Grounded: no mount until next level; Hearthstone Lock: 30 min; Flight Ban: no flight paths, 30 min); (b) only the two from the request; (c) your own list. Recommendation: (a); more traps later are a CSV row plus locale strings.
- D6 Violation warnings — (a) on-screen warning when the player mounts, starts a hearthstone cast or opens the flight map while the matching trap is active (read-only events, like the economy warnings); (b) announce only. Recommendation: (a).
- D7 Team mode (several players on one slot, each with their own SavedVariables) — each player's addon applies the trap on its own, so every team member gets it. There is no alternative without a server-side channel. Recommendation: accept and document it in the guide.

## Risks / follow-ups
- Implemented deviations (accepted): trap state is only created once a trap arrives (keeps the "no slot record" behaviour of the existing detect spec); `DB.trapState` also clears a non-positive `levels`; shared `Names.trap`; scan results carry `itemId`; events via `Events.tryRegister`; one extra stacking sentence in the description; German names Erdungsfalle / Ruhesteinfalle / Flugverbotsfalle (programmer to review); `Panel.ruleRows` split into economy and trap rows.
- Open question for the programmer (review): a character that links to a seed already in progress activates every trap already in the inbox (capped at three copies' worth). Option: start the cursor at the current inbox length the first time a slot is seen without trap state. Plan change — ask before doing it.
- Follow-up (review, minor): `PLAYER_MOUNT_DISPLAY_CHANGED` also fires on login, /reload and mount-model changes, so the Grounded warning can repeat; optionally warn only on an unmounted → mounted transition.
- Event names (`PLAYER_MOUNT_DISPLAY_CHANGED`, `UNIT_SPELLCAST_START`, `TAXIMAP_OPENED`) and spell 8690 are unverified for the Forever client; a missing event only loses its warning (pcall registration), never the prompt. Hearthstone toys use other spell ids and are covered by the prompt text only.
- Play time since the last save is lost on a crash; traps resume from the last saved value.
- Plan 019's generic options-in-slot-data test picks up `trap_percentage` automatically, whichever plan lands first.
- Follow-ups (not planned): per-trap weights, enabled-trap list, duration option.
