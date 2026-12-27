# World of Warcraft: Forever

## Where is the options page?

The [player options page for this game](../player-options) contains all the options you need to configure
and export a config file.

## What does randomization do to this game?

Zones and profession tiers are shuffled into the multiworld. You play World of Warcraft: Forever as usual, on
as many characters as you like, but every zone and every profession tier is **locked** until the item that
unlocks it arrives. What you do in the game sends out checks.

- **Items:** a zone unlock for every zone of your faction, and one *Progressive* item per profession (each
  copy unlocks the next tier). Then the *Care Package* items and, when `trap_percentage` is above 0, trap items
  (see below). Everything else is filler.
  The item reference below describes every item.
- **Locations (checks):**
  - turning in a quest (a share of the quests your faction can do, set by `quest_weight`: 1-100 percent, default 25;
    the quest list of your seed shows which ones are checks. Class quests, race quests, repeatable quests,
    profession quests and quests in cities and dungeons are never checks),
  - reaching a character level (every `level_milestone_step` levels, and always the goal level),
  - reaching a profession skill (every `profession_milestone_step` points, up to the top tier of your content release),
  - the optional categories below (bosses, area discoveries, reputation, PvP, recipes).
- **Goal:** set by `goal`: any linked character reaches the goal level (`level`, `goal_level` 10-60, default 60),
  your goal professions get to `goal_profession_skill` (`professions`), or both (`level_and_professions`).

The `goal_level` slider shortens the game: everything that needs a level above it is left out of the seed. That
is every zone that starts above the goal level, quests, reputation and PvP checks and dungeons whose level is above
it, and the profession tiers whose trainer level or material level is above it (a lower tier can stay when a higher
one is cut, never the other way round, so a low goal level may leave only the first tiers). A zone that
spans the goal level stays, with its lower quests. In the game, zones above the goal level show as "not in your
seed".

### Profession goal

With `goal` set to `professions` or `level_and_professions`, the game is won when **every goal profession**
has reached `goal_profession_skill` (75-300, default 300). The goal professions are the primary professions of
your seed (with `profession_mode` solo that is two; secondary professions are never goal professions). Each one
gets a check "<Profession> <skill>" at exactly that skill, even when the skill is not a multiple of
`profession_milestone_step`; the goal is complete when all of those checks are done. The skill has to fit under
the tiers that `goal_level` and `content_release` allow, otherwise generation stops with a message. `goal_level`
still caps the content of the seed in every goal kind. With a professions goal, reaching the goal level wins
nothing by itself.

The client decides a profession goal from the checks the server knows, so the characters of one slot may be on
different accounts. The addon only tells you in chat when all goal skills are recorded; `/reload` or log out so
the client can send them. Seeds from before this option are level goals.

### Starting from an existing character

A partly levelled alt can join a seed. `starting_level` (1-59, default 1) and `starting_skills` (for example
`{alchemy: 150}`) say what the character already has:

- No "Reach Level" check at or below `starting_level` and no profession skill check at or below the starting skill
  is in the seed, and the logic counts those levels as reached. `starting_level` has to be below `goal_level`.
- Quests below `starting_level` are left out of the seed: the character has finished them and cannot turn them in
  again. When linking, the addon also tells you how many quests of the seed the character has already completed;
  those checks stay open.
- The profession tiers the starting skill needs (the tier it sits in and the ones below) are given at the start,
  so the pool has that many *Progressive* items fewer. A starting skill of 150 gives two, 160 gives three.
  Generation stops with a message when a starting skill is above the top allowed tier or at or above the goal
  skill of a goal profession. A starting skill for a profession that is not in the seed is ignored with a warning.
- It is one value for the whole slot, so every linked character is assumed to be at least that far.
- Progress made **before** linking never counts. Linking a character above the starting level or skills shows a
  warning in chat. Linking one below them works, but then the logic is ahead of you: you have to play through zones
  that are still locked (honor system).
- Start zones end at level 10 (Zephra's Isle: 12). When `starting_level` is at or above that, the seed also
  unlocks **one more zone of your faction for the next level** at the start (the *zone for your starting level*,
  for example Redridge Mountains or The Barrens for a level-20 character), drawn at random among the zones that fit.
  It is not in the item pool, and `/wfap start`, `/start` and the spoiler log name it. A start zone that still
  covers the next level gets no extra zone.
- The early zone that covers level 11 is chosen above the starting level instead when that is higher.
- With `exclude_outleveled_zones` (off by default), zones whose top level is below `starting_level` are left out of
  the seed: no unlock item and no quest, area, boss, reputation or recipe check that needs them, so a dungeon whose
  entrance lies there and a city reputation whose home zone is left out go too. A zone at exactly its top level stays
  (Westfall, 10-20, stays at level 20 and goes at 21). The start zone and the zone for your starting level always
  stay. You may still travel, gather and farm in a left-out zone, it just holds no checks; the addon shows it as
  "not in your seed". With a high `starting_level`, boss and reputation checks can end up almost empty. Needs the
  addon of the same version: an older addon shows these zones as locked.

### Profession modes

`profession_mode` limits how many **primary** professions (Alchemy, Blacksmithing, Enchanting, Engineering,
Herbalism, Leatherworking, Mining, Skinning, Tailoring) the seed has. Secondary professions (Cooking, First Aid,
Fishing) are never limited: every one listed in `professions` is in.

| Mode | Primary professions |
|---|---|
| `all` (default) | every one listed in `professions` |
| `solo` | at most 2, what one character can learn |
| `team` | at most 2 per team member, `team_size` 2-4 (so 4, 6 or 8) |

`professions` stays the pool. When it lists no more primaries than the mode allows, those are used as listed, so
you can pick them yourself. When it lists more, the seed picks them at random. With the Auction House, trading,
mail and shared banks all off, only picks whose crafting professions can reach their gathering profession are
possible, and generation stops with a message when there is none. In team mode the seed does not say who takes
which profession: sort that out among yourselves.

`/start` in the client and `/wfap start` in the game show your faction, start zone, goal level and professions
(and the profession goal, starting level and the number of outleveled zones left out when the seed has them); the spoiler log lists the same lines for every
slot.

Your start zone is unlocked from the beginning (`start_zone`), and one more zone of your faction that covers
level 11 is sent early so you are never stuck. The logic assumes a character needs a zone that covers every five levels
on the way up (levels 1-5, 6-10, 11-15, and so on), so a gap in the zones you own blocks the levels above it.

## Extra check categories

Five optional categories add more checks. Each has an on/off option and a weight (1-100, default 100, except `discovery_weight`: 20): the
weight is the percentage of the category's eligible checks that are put into your seed, drawn with the seed's
random generator (at least one when any are eligible); `recipe_weight` defaults to 25. Rows of a later content release and rows of the other
faction are never eligible.

| Category | Options (default) | A check is... |
|---|---|---|
| Boss | `boss_checks` (off), `boss_weight` | killing a dungeon boss (`ENCOUNTER_END` with a kill) |
| Discovery | `discovery_checks` (on), `discovery_weight` (20) | exploring a map area of a zone, for example "Discover Elwynn Forest: Crystal Lake" |
| Reputation | `reputation_checks` (off), `reputation_weight` | reaching Friendly, Honored, Revered or Exalted with a city or Steamwheedle Cartel faction |
| PvP | `pvp_checks` (off), `pvp_weight` | 100, 250, 500 and 1000 honorable kills, and a first win in Warsong Gulch, Arathi Basin and Alterac Valley |
| Recipe | `recipe_checks` (off), `recipe_weight` (25), `recipe_sources` (trainer, vendor) | learning a recipe of one of your professions, for example "Learn Alchemy: Elixir of Lesser Agility" |

- **Discoveries are many** (about 500 for a seed with every zone of your faction), so by default only 20% of them
  are included. Raise or lower `discovery_weight` to taste. Unlike reputation and PvP, an area you explored **before** linking still counts: the next time you
  stand in it the check is recorded, because the game does not say when an area was discovered.
- **Bosses:** a dungeon belongs to the zone with its entrance, so its bosses need that zone's unlock item and the
  dungeon's level; there are no separate dungeon unlock items. Raids (not part of the first release) would also
  need the goal level in the logic. Boss checks only exist for bosses whose encounter id is in the game data; the first
  data has none yet (see the README, "Unconfirmed"), so the category adds nothing until they are confirmed.
- **Reputation and PvP** only count progress made after the character was linked: the addon stores the standings
  and the honorable-kill total when you link, and a check needs a standing above that or kills beyond that total.
  A battleground win is counted when you win a match as the winning faction after linking.
- **Recipes:** a check is a recipe you learn from a trainer, a vendor or a fixed drop, as `recipe_sources` says
  (`trainer`, `vendor`, `drop`; default trainer and vendor, because a drop can take hours). `drop` covers a fixed drop
  of a zone creature or treasure and a dungeon boss. World (random) drops, quests, reputation or currency rewards,
  holidays, events and recipes the game teaches by itself are never checks. Only your professions count, and a
  recipe at or below your starting skill is left out. The logic needs the profession tier and level for the recipe's
  skill and one way to learn it: a trainer or a capital city needs nothing, a vendor or drop its zone's unlock item,
  a dungeon drop the dungeon's entrance zone and level. A recipe you already knew when you linked never counts: the
  addon stores which recipes of the seed the character knows. The recipe lists come from AllTheThings, so they can
  be incomplete or wrong for Forever (see the README, "Unconfirmed"); whether the client reports learned recipes
  in a way the addon can read is not confirmed either.
- Group finder teleports into a dungeon are allowed only if the zone with the dungeon's entrance is unlocked.
- The Legacy System is not a check category.

## Economy and self-found rules

Five options decide how much help a character may get from other players and from your other characters:

| Option | Default | Meaning |
|---|---|---|
| `allow_auction_house` | on | Buying and selling at the Auction House |
| `allow_trading` | on | The trade window with other players |
| `allow_mail` | on | Sending and receiving items and gold by mail |
| `allow_shared_banks` | off | The guild bank and the account (warband) bank |
| `allow_main_boosts` | off | Dungeon carries and power levelling by a main character |

The first four change the logic of the profession checks. With **any** of them on, materials are assumed to be
obtainable from other players, so a profession skill check only needs the character level of its skill range.
With **all four off** you are self-found: every crafting profession must get its materials itself.

- Blacksmithing, Engineering: ore from Mining. Alchemy: herbs from Herbalism. Leatherworking: hides from
  Skinning. The gathering profession must be in your `professions` and its *Progressive* item must have
  unlocked the tier that reaches the material (for example Mining tier 3 for Mithril).
- Enchanting, Tailoring, Cooking, First Aid: the materials come from loot, so the character level of the skill
  range is enough.
- Mining, Herbalism, Skinning and Fishing need nothing.
- If a crafting profession needs a gathering profession that is not in `professions`, generation stops with a
  message that names both. Select the gathering profession or turn one of the four options on.

`allow_main_boosts` changes nothing in the logic. It only tells you whether a main may carry you through
dungeons or power-level you.

### Care Packages

`care_packages` (default 5) adds that many *Care Package* items to the item pool. Each one allows **one** pull
from a main character: up to `care_package_gold` gold (default 50) **or** `care_package_stacks` stacks of
materials (default 5). The logic never requires a Care Package, and they are the first items dropped if the
seed has fewer locations than items. In the game:

- `/wfap rules` shows the economy rules of your slot.
- `/wfap care` shows how many Care Packages are available (received minus used).
- `/wfap care use` asks for confirmation and counts one as used. It cannot go below zero.

The tool never moves gold or items. The count is only a reminder of what you agreed to.

### Traps

`trap_percentage` (default 0) turns that share of the filler items (*Traveler's Tale*) into trap items, rounded
half up. 0 keeps the item pool exactly as before. A trap is an honor-system prompt: when it arrives the addon
shows a red on-screen message, and while it is active it warns you if you break it. It never blocks, cancels or
automates anything. The traps in the pool are drawn at random from the traps of your `content_release` (see the
item reference).

- **Grounded Trap:** no mount until your next character level, at most 60 minutes of play.
- **Hearthstone Lock Trap:** no hearthstone for 30 minutes of play.
- **Flight Ban Trap:** no flight paths for 30 minutes of play.

How a trap behaves in the game:

- **Time is play time.** Items only reach the game on a `/reload` or login, so a trap counts down only while a
  character linked to the slot is logged in, starting when the addon first sees it. Logging out pauses it.
- **Stacking.** Another copy of an active trap adds its duration (or one more level for a level trap), up to
  three copies' worth. Different traps run side by side.
- **Warnings.** While a trap is active the addon warns when you mount (Grounded), start a hearthstone cast
  (Hearthstone Lock; toys that teleport you home are covered by the prompt only) or open the flight map
  (Flight Ban).
- **Several characters, one slot.** Each player's addon applies a trap on its own, so every player on the slot
  gets it.
- `/wfap traps` lists the active traps and the time left.

## Several characters, one slot

Any number of characters can be linked to the same slot, on one account or on several accounts and PCs.
Checks from all of them are merged by the Archipelago server, and every unlock applies to every linked
character. A character only earns checks for what it does **after** it was linked: quests turned in, levels
gained, profession skill raised, reputation standings reached and honorable kills made from the moment of
linking.

## The honor system

The game cannot be locked by the tool, so the rules are yours to keep. They are shown in the game and in this
guide, nothing enforces them.

- **Locked zone:** do not quest, kill for experience, gather or loot there. Passing through (roads, flight
  paths, boats, the way to your next zone) is allowed.
- **Start zone:** one start zone per seed is open. Characters of other races travel to it first.
- **Locked profession tier:** do not train the tier before its *Progressive* item has arrived.
- **Traps:** an active trap (see Traps) asks you not to mount, use the hearthstone or take flight paths for a
  while. The addon warns, it cannot stop you.
- **Economy windows:** when you open the Auction House, a mailbox, the trade window or a guild or account bank
  that your seed does not allow, the addon shows a warning. It cannot stop you: keeping to it is up to you.
- No gold, items or services are created for you by this tool. Items you receive are unlocks, not goods.

## How the game and Archipelago talk to each other

The tool stays inside Blizzard's rules: the addon only reads game state through the official in-game API, and
the Archipelago client never touches the running game. Information moves through two files, and only when
**you** reload or log out:

1. The addon records your checks in its saved data. The game writes that file on `/reload`, on logout and on
   exit.
2. The Archipelago client reads that file and sends the checks to the server.
3. The client writes the unlocks (and the list of what is already checked) into the small data addon
   `WoWForeverAP_Inbox`. The game loads it on your next `/reload` or login.

Nothing here sends keystrokes, reads game memory, watches network traffic or starts and stops the game.

## Can I track my checks outside the game?

Yes: the slot works with Universal Tracker, which shows the checks that are in logic without a YAML. The slot
data carries every option of the seed, so the tracker regenerates the same logic. See "Tracking with Universal
Tracker" in the setup guide.

## What do I see in the game?

Chat messages with the `[AP]` prefix: when a check is recorded ("N checks waiting - /reload or log out to
send them"), when items arrive after a reload, and when the goal is reached. The addon speaks English and
German (`/wfap help` lists its commands).

## Item reference

<!-- BEGIN GENERATED: item reference (python tools/gen_addon_data.py). Do not edit by hand. -->

Generated from the game data, like the item descriptions of this world. The data is provisional (see "Unconfirmed content").

### Zones

Each zone is one item, `Zone: <zone>`. Once it has arrived you may quest, kill for experience, gather and loot in the zone; before that, only travel through it.

| Item | Faction | Levels | Start zone | Dungeons | Release |
|---|---|---|---|---|---|
| Zone: Elwynn Forest | Alliance | 1-10 | yes |  | Launch |
| Zone: Dun Morogh | Alliance | 1-10 | yes | Gnomeregan | Launch |
| Zone: Teldrassil | Alliance | 1-10 | yes |  | Launch |
| Zone: Durotar | Horde | 1-10 | yes |  | Launch |
| Zone: Mulgore | Horde | 1-10 | yes |  | Launch |
| Zone: Tirisfal Glades | Horde | 1-10 | yes | Scarlet Monastery | Launch |
| Zone: Zephra's Isle | both factions | 1-12 | yes |  | Launch |
| Zone: Westfall | Alliance | 10-20 |  | The Deadmines | Launch |
| Zone: Darkshore | Alliance | 7-20 |  |  | Launch |
| Zone: Loch Modan | Alliance | 10-20 |  |  | Launch |
| Zone: Redridge Mountains | Alliance | 12-25 |  |  | Launch |
| Zone: Duskwood | Alliance | 18-30 |  |  | Launch |
| Zone: Wetlands | Alliance | 20-30 |  |  | Launch |
| Zone: Silverpine Forest | Horde | 10-20 |  | Shadowfang Keep | Launch |
| Zone: The Barrens | Horde | 10-25 |  | Wailing Caverns, Razorfen Kraul and Razorfen Downs | Launch |
| Zone: Ashenvale | both factions | 18-30 |  | Blackfathom Deeps | Launch |
| Zone: Stonetalon Mountains | both factions | 12-27 |  |  | Launch |
| Zone: Hillsbrad Foothills | both factions | 20-30 |  |  | Launch |
| Zone: Thousand Needles | both factions | 25-35 |  |  | Launch |
| Zone: Arathi Highlands | both factions | 30-40 |  |  | Launch |
| Zone: Alterac Mountains | both factions | 26-44 |  |  | Launch |
| Zone: Desolace | both factions | 25-40 |  | Maraudon | Launch |
| Zone: Stranglethorn Vale | both factions | 30-45 |  |  | Launch |
| Zone: Badlands | both factions | 28-45 |  | Uldaman | Launch |
| Zone: Swamp of Sorrows | both factions | 30-45 |  | The Temple of Atal'Hakkar | Launch |
| Zone: Dustwallow Marsh | both factions | 30-45 |  |  | Launch |
| Zone: The Hinterlands | both factions | 40-50 |  |  | Launch |
| Zone: Tanaris | both factions | 40-55 |  | Zul'Farrak | Launch |
| Zone: Feralas | both factions | 40-50 |  | Dire Maul | Launch |
| Zone: Searing Gorge | both factions | 40-50 |  |  | Launch |
| Zone: Azshara | both factions | 45-55 |  |  | Launch |
| Zone: Blasted Lands | both factions | 45-55 |  |  | Launch |
| Zone: Un'Goro Crater | both factions | 48-55 |  |  | Launch |
| Zone: Felwood | both factions | 48-55 |  |  | Launch |
| Zone: Burning Steppes | both factions | 50-58 |  |  | Launch |
| Zone: Western Plaguelands | both factions | 48-58 |  | Scholomance | Launch |
| Zone: Winterspring | both factions | 50-60 |  |  | Launch |
| Zone: Eastern Plaguelands | both factions | 50-60 |  |  | Launch |
| Zone: Silithus | both factions | 55-60 |  |  | Launch |
| Zone: Moonglade | both factions | 55-60 |  |  | Launch |
| Zone: Deadwind Pass | both factions | 55-60 |  |  | Launch |
| Zone: Riverglades | both factions | 36-44 |  |  | Launch |

### Professions

Each profession is one item, `Progressive <profession>`, with one copy per rank. Do not train a rank before its copy has arrived. Every profession has the same ranks:

| Copies | Rank | Skill cap | Trainer level | Logic level | Release |
|---|---|---|---|---|---|
| 1 | Apprentice | 75 | 5 | 5 | Launch |
| 2 | Journeyman | 150 | 10 | 15 | Launch |
| 3 | Expert | 225 | 20 | 30 | Launch |
| 4 | Artisan | 300 | 35 | 45 | Launch |

The logic level is the character level the logic needs for skill checks up to the rank's cap. A seed whose goal_level is below it leaves that rank and every later one out.

| Item | Kind | Self-found materials |
|---|---|---|
| Progressive Alchemy | primary | Herbalism |
| Progressive Blacksmithing | primary | Mining |
| Progressive Enchanting | primary | loot |
| Progressive Engineering | primary | Mining |
| Progressive Herbalism | primary | supplies Alchemy |
| Progressive Leatherworking | primary | Skinning |
| Progressive Mining | primary | supplies Blacksmithing and Engineering |
| Progressive Skinning | primary | supplies Leatherworking |
| Progressive Tailoring | primary | loot |
| Progressive Cooking | secondary | loot |
| Progressive First Aid | secondary | loot |
| Progressive Fishing | secondary | - |

"Self-found" means the Auction House, trading, mail and shared banks are all off.

### Other items

| Item | Description |
|---|---|
| Traveler's Tale | Filler: it unlocks nothing. It fills the locations left over after the unlocks and the Care Package items. |
| Care Package | Allows one pull from a main character: up to care_package_gold gold or care_package_stacks stacks of materials, as set in your options (care_packages sets how many are in the pool). The logic never needs it. In the game, /wfap care counts the ones received and used; the tool moves no gold or items. |

### Traps

Traps replace some of the filler items when trap_percentage is above 0. They are honor-system prompts: the addon announces a trap, counts its time while a linked character is logged in, and warns when you break it. It never blocks or cancels anything. A trap that ends at the next level also ends after its minutes of play, so a character that cannot level is not stuck.

| Item | Ends | Minutes of play | Description | Release |
|---|---|---|---|---|
| Grounded Trap | until the next level | 60 | Trap (honor system): no mount until your next character level, at most 60 minutes of play. The addon announces it and warns when you mount; it blocks nothing. More copies of the same trap add time, up to three copies' worth. | Launch |
| Hearthstone Lock Trap | timer | 30 | Trap (honor system): no hearthstone for 30 minutes of play. The addon announces it and warns when you start a hearthstone cast; it blocks nothing. More copies of the same trap add time, up to three copies' worth. | Launch |
| Flight Ban Trap | timer | 30 | Trap (honor system): no flight paths for 30 minutes of play. The addon announces it and warns when you open the flight map; it blocks nothing. More copies of the same trap add time, up to three copies' worth. | Launch |

<!-- END GENERATED: item reference -->

## Unconfirmed content

Zone level ranges, profession skill-line ids and tier limits come from public Classic Era sources, and the
quests from the community-maintained AllTheThings database; all of it is still being confirmed against the live
Forever client. If
something in your seed does not match the game, please report it.
