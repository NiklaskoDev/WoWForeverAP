# 023 — hotfix: a late-linked character activates the slot's old traps

Status: implemented (in-game check pending)
Version: none. This fixes plan 018 before it ships, so it goes out with 018 in the next minor release. `VERSION` stays 0.3.2.
Gate (fix only · no API/format change · no migration or new dependency · ≤ 3 source files · no critical decision): holds. Two source files change. The fix reuses the existing `traps.cursor` field, so the format does not change. The behaviour was decided by the programmer on 2026-11-29.

Branch: `claude/jolly-davinci-ebuji6`, the session branch. Do not create a `hotfix/` branch from `main`: the trap code exists only on this branch, so `main` has nothing to fix.

Symptom: a character that links to a seed already in progress activates every trap that is already in the slot's inbox at its first login. Each trap stacks up to three copies' worth (`Traps.MAX_STACK`). Plan 018 raised this as an open question (`docs/plans/018-trap-items.md:148`). The code is unreleased.
Repro: (1) The inbox slot `S1:Wow` already holds trap items, for example two Grounded and one Flight Ban, and `db.slots["S1:Wow"].traps` does not exist. (2) A character links with `Link.link(db, guid, "S1:Wow", inbox, ...)`. (3) At login, `Main.lua:22` calls `Traps.refresh`, which calls `Traps.scan`. Grounded starts with 2 levels and 7200 s, and Flight Ban starts too.
Cause: `addon/WoWForeverAP/Rules/Traps.lua:84`. `scan` reads `local cursor = state and state.cursor or 0`. Trap state is created lazily: `Traps.lua:97-100` creates it only once a trap is found. `Link.link` (`addon/WoWForeverAP/Core/Link.lua:40-61`) never touches trap state. So the first scan after a link starts at item 0 and activates every trap the slot ever received. (confirmed by: code reading)

Why plan 018's suggested option is wrong: it proposed "start the cursor at the inbox length the first time a slot is seen without trap state". State is still missing when the first trap arrives after the link. That rule would set the cursor past this trap and silently skip it. So the cursor must be set when the character links, not at scan time.

Trap state is per slot (`db.slots[slotKey].traps`, `DB.trapState(db, slotKey)`, `Core/DB.lua:160`), not per character. So:
- **First link to a slot without trap state:** if the inbox already holds at least one trap item, create the state with `cursor = #items`. If it holds no trap item, write nothing. A scan from 0 then finds only traps that arrive after the link, and slots without traps keep their "no slot record" behaviour (`traps_spec.lua:125-129`).
- **Link to a slot that already has trap state** (a second character, or a character linking again): leave `cursor` and `active` exactly as they are. Traps that are running keep running.

Fix:
- `addon/WoWForeverAP/Rules/Traps.lua`:
  - Add a local helper `trapItemId(item)` above `Traps.scan`. It returns `item.id` when `item` is a table whose id decodes to `ns.Ids.ItemCat.TRAP`, and nil otherwise. Use it in the loop at lines 90-96 in place of the inline check. Behaviour stays the same, and `startAtLink` shares the check without duplicating it.
  - Add a public function `Traps.startAtLink(db, slotKey, slot)` after `Traps.scan`:
    - If `storedState(db, slotKey)` is not nil, return without changes.
    - Otherwise, if any item in `ns.Inbox.items(slot)` has a non-nil `trapItemId`, set `ns.DB.trapState(db, slotKey).cursor = #items`.
    - Add a doc comment saying that a newly linked character skips the traps the slot received before the link, and that existing slot state is kept.
- `addon/WoWForeverAP/Core/Link.lua:59`: after `character.neverAsk = nil` and before the `return`, add `ns.Traps.startAtLink(db, slotKey, slot)`. It must run after all the failure returns, so a failed link writes nothing. `Traps.lua` loads after `Link.lua` in the TOC (lines 24 and 36). That is fine because the call happens at runtime through `ns.Traps`.
- `CHANGELOG.md:13`: plan 018 is unreleased, so do not add a `Fixed` line. Add one sentence to the existing `[Unreleased]` → Added "Trap items (plan 018)" line: "A character that links to a seed in progress only gets the traps that arrive after it links."
- `docs/plans/018-trap-items.md:148`: replace the open question with "Resolved by plan 023: the cursor is set at link time; a newly linked character skips the slot's earlier traps."

Regression test: in `addon/spec/link_spec.lua`, add a case under `describe("link")`. The inbox slot `S1:Wow` holds a care package plus two Grounded traps and one Flight Ban trap, and `db.slots` has no record. After `Link.link` succeeds, check that:
- `ns.Traps.scan(db, "S1:Wow", slot)` returns `{}`,
- `ns.DB.trapState(db, "S1:Wow").cursor == 4`,
- `Traps.isActive` is false for both traps.

Then append one Grounded trap. The next `scan` returns exactly one result: `grounded` with result `"new"`. Before the fix, the first scan returns 3 results.

More cases in `addon/spec/traps_spec.lua`, a new `describe("startAtLink")`:
- An inbox without trap items leaves `db.slots[SLOT]` nil. A trap that arrives later is activated by `scan`. This guards against the pitfall described above.
- A slot that already has state stays unchanged. Set up state with `cursor = 1` and `active.grounded = { remaining = 1200, levels = 1 }`, then add more trap items to the inbox. After `startAtLink`, `cursor` is still 1 and `active` is the same table with the same values. The next `scan` activates the unscanned traps as before.
- An inbox that holds only an unknown trap (native 99) still counts as a trap: `cursor = #items`.

Affected (changed symbols, their direct callers and readers, and the shared data they write):
| Part | Covered by |
|---|---|
| `Traps.startAtLink` (new) | `addon/spec/traps_spec.lua` describe "startAtLink" (add tests) |
| `Traps.scan`, refactored to `trapItemId` | `addon/spec/traps_spec.lua` describe "scan" (existing, lines 106-157) |
| `Link.link` | `addon/spec/link_spec.lua` describe "link" (existing, lines 29-121) plus the regression test |
| `Link.linkPlayer`, which calls `Link.link` (`Link.lua:137`) | `addon/spec/link_spec.lua` linkPlayer cases (existing, around lines 230-260) |
| `inbox_spec` caller of `Link.link` | `addon/spec/inbox_spec.lua:139-143` (existing) |
| `db.slots[slotKey].traps.cursor`, written at link time | `addon/spec/db_spec.lua` describe "trapState" (existing, lines 146-191) |
| Readers of trap state: `Traps.refresh` at login (`Main.lua:22`), `tick`, `levelUp`, `isActive`, `lines` | `addon/spec/traps_spec.lua` describes "tick", "levelUp", "refresh" (existing); `addon/spec/main_spec.lua` (existing) |
| `Panel.lua:326` (Rules tab trap rows) | `addon/spec/panel_spec.lua` trap rows, around line 408 (existing) |
| `Commands.lua:203` `/wfap traps` | `addon/spec/commands_spec.lua` traps case, around line 235 (existing) |
| In-game: link a fresh character to a seed whose inbox holds traps, then `/reload` | manual: no trap alert, `/wfap traps` says none; a trap sent afterwards is announced at the next `/reload` |

Decisions for the programmer: none. On 2026-11-29 the programmer decided that a newly linked character skips the traps the slot received before it linked.

Follow-ups:
- A slot whose trap state already exists keeps its cursor when a character links. So when the only linked character unlinks and later links again, it gets the traps the slot received while nobody was linked. This follows the decision to keep state that already exists unchanged. Changing it is a separate behaviour question.
- `Notify.newItems` still lists the earlier trap items among the received items at the first login (`seenItemCount = 0` at link). This was the behaviour before traps existed and only affects the display.
- Review notes (accepted, minor): the failed-link guard test covers only the faction-mismatch return, not `LINK_BAD_SLOT` / `LINK_ALREADY` (the call sits after all of them). A slot record whose `traps` value is damaged is repaired with cursor 0 by `storedState`, so a relink replays the earlier traps; this follows the keep-existing-state rule. `main_spec.lua` has no trap case for the login refresh (`Main.lua:22`), which this fix does not change; `traps_spec.lua` "refresh" covers it.
