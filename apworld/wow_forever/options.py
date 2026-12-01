import re
from dataclasses import dataclass, fields

from Options import Choice, DefaultOnToggle, OptionCounter, OptionSet, PerGameCommonOptions, Range, Toggle

from .data_loader import MAX_GOAL_LEVEL, RECIPE_SOURCE_OPTION_KEYS, load_game_data

_DATA = load_game_data()
RANDOM_START_ZONE = 0  # no ui_map_id is 0, so zone options can use their own id as value


def _option_key(name: str) -> str:
    """snake_case option key from a display name, e.g. "Zephra's Isle" -> "zephras_isle"."""
    return re.sub(r"[^a-z0-9]+", "_", name.lower().replace("'", "")).strip("_")


class Faction(Choice):
    """Faction of every character linked to this slot. Zones, quests and start zone must match it."""
    display_name = "Faction"
    option_alliance = 0
    option_horde = 1
    default = 0


# Choice options are read from class attributes at class creation, so the data-driven ones are built with type().
StartZone = type("StartZone", (Choice,), {
    "__doc__": "Zone every character starts in. It is unlocked from the beginning. 'faction_random' picks a start "
               "zone of your faction. A start zone of the other faction is an error. (Archipelago reserves the "
               "plain key 'random': it would pick among all start zones, whatever the faction.)",
    "display_name": "Start Zone",
    "option_faction_random": RANDOM_START_ZONE,
    **{f"option_{_option_key(zone.name)}": zone.ui_map_id for zone in _DATA.zones if zone.is_start},
    "default": RANDOM_START_ZONE,
})

ContentRelease = type("ContentRelease", (Choice,), {
    "__doc__": "Newest content release whose zones, quests and profession tiers can appear in the seed.",
    "display_name": "Content Release",
    **{f"option_{release.key}": release.id for release in _DATA.releases},
    "default": max(release.id for release in _DATA.releases),
})


class GoalLevel(Range):
    """Character level that wins the game. Zones that start above it, and quests, profession ranks, bosses,
    reputations and PvP checks that need a higher level, are left out of the seed."""
    display_name = "Goal Level"
    range_start = 10
    range_end = MAX_GOAL_LEVEL
    default = MAX_GOAL_LEVEL


class Goal(Choice):
    """What wins the game. level: reach Goal Level. professions: get every goal profession (the selected primary
    professions) to Goal Profession Skill. level_and_professions: both."""
    display_name = "Goal"
    option_level = 0
    option_professions = 1
    option_level_and_professions = 2
    default = 0


# Goal kinds as written to the slot data (the Choice keys).
GOAL_LEVEL = "level"
GOAL_PROFESSIONS = "professions"
GOAL_LEVEL_AND_PROFESSIONS = "level_and_professions"


def goal_includes_level(goal_kind: str) -> bool:
    """Whether reaching the goal level is part of the goal; an unknown kind (an older seed) counts as level."""
    return goal_kind != GOAL_PROFESSIONS


def goal_includes_professions(goal_kind: str) -> bool:
    """Whether the goal professions at the goal skill are part of the goal."""
    return goal_kind in (GOAL_PROFESSIONS, GOAL_LEVEL_AND_PROFESSIONS)


MAX_PROFESSION_SKILL = max(tier.max_skill for tier in _DATA.profession_tiers)


class GoalProfessionSkill(Range):
    """Profession skill every goal profession must reach for a professions goal. It has to fit under the tiers
    that Goal Level and Content Release allow. Ignored when the goal is level."""
    display_name = "Goal Profession Skill"
    range_start = 75
    range_end = MAX_PROFESSION_SKILL
    default = range_end


class StartingLevel(Range):
    """Level of the character(s) you link. Level checks up to it are left out and the logic counts it as reached.
    If it is at or above the start zone's top level, a zone for the next level is unlocked as well. Progress made
    before linking never counts."""
    display_name = "Starting Level"
    range_start = 1
    range_end = MAX_GOAL_LEVEL - 1
    default = 1


class StartingSkills(OptionCounter):
    """Profession skill your character already has, e.g. {alchemy: 150}. Skill checks up to it are left out and
    the profession tiers it needs are given at the start."""
    display_name = "Starting Skills"
    valid_keys = frozenset(profession.key for profession in _DATA.professions)
    min = 0
    max = MAX_PROFESSION_SKILL
    default: dict[str, int] = {}


class ExcludeOutleveledZones(Toggle):
    """Zones whose top level is below Starting Level are left out of the seed: no unlock item, and no quest, area,
    boss, reputation or recipe check that needs them. You may still travel, gather and farm there; they just hold
    no checks. The start zone and the zone for your starting level always stay."""
    display_name = "Exclude Outleveled Zones"


class Professions(OptionSet):
    """Professions whose tiers are items and whose skill milestones are locations."""
    display_name = "Professions"
    valid_keys = frozenset(profession.key for profession in _DATA.professions)
    default = frozenset(profession.key for profession in _DATA.professions)


PRIMARIES_PER_CHARACTER = 2  # what the game lets one character learn


class ProfessionMode(Choice):
    """all: every profession in Professions. solo: at most 2 primary professions (what one character can learn)
    plus every secondary profession in Professions. team: at most 2 primary professions per team member (Team
    Size) plus every secondary. When Professions lists more primaries than allowed, the seed picks them at
    random; list exactly the ones you want to choose them yourself."""
    display_name = "Profession Mode"
    option_all = 0
    option_solo = 1
    option_team = 2
    default = 0


class TeamSize(Range):
    """Number of players sharing this slot in team mode; each brings 2 primary professions. Ignored in the
    other modes."""
    display_name = "Team Size"
    range_start = 2
    range_end = 4
    default = 2


class LevelMilestoneStep(Range):
    """Every how many character levels there is a 'Reach Level' check. The goal level is always a check."""
    display_name = "Level Milestone Step"
    range_start = 1
    range_end = 10
    default = 1


class ProfessionMilestoneStep(Range):
    """Every how many profession skill points there is a check."""
    display_name = "Profession Milestone Step"
    range_start = 5
    range_end = 75
    default = 25


class QuestWeight(Range):
    """Percentage of the eligible quests that are checks (at least one when any are eligible). There are
    over a thousand quests per faction, so only a quarter is included by default."""
    display_name = "Quest Weight"
    range_start = 1
    range_end = 100
    default = 25


class AllowAuctionHouse(DefaultOnToggle):
    """Characters may use the Auction House. Off: no buying or selling there (honor system)."""
    display_name = "Allow Auction House"


class AllowTrading(DefaultOnToggle):
    """Characters may trade with other players. Off: no trade window (honor system)."""
    display_name = "Allow Trading"


class AllowMail(DefaultOnToggle):
    """Characters may send and receive mail with items or gold. Off: no mailbox (honor system)."""
    display_name = "Allow Mail"


class AllowSharedBanks(Toggle):
    """Characters may use the guild bank and the account (warband) bank. Off: neither (honor system)."""
    display_name = "Allow Shared Banks"


class AllowMainBoosts(Toggle):
    """Dungeon carries and power levelling by a main character are allowed. Honor system only: it does not
    change which checks are in logic."""
    display_name = "Allow Main Boosts"


class CarePackages(Range):
    """How many Care Package items are added to the item pool. Each one allows a single pull from a main
    character: up to Care Package Gold gold or Care Package Stacks stacks of materials. Honor system, never
    required by the logic. They are the first items dropped when there are fewer locations than items."""
    display_name = "Care Packages"
    range_start = 0
    range_end = 20
    default = 5


class CarePackageGold(Range):
    """Gold one Care Package allows you to pull from a main character (or the stacks of materials below)."""
    display_name = "Care Package Gold"
    range_start = 0
    range_end = 10000
    default = 50


class CarePackageStacks(Range):
    """Stacks of crafting materials one Care Package allows you to pull from a main character (or the gold above)."""
    display_name = "Care Package Stacks"
    range_start = 0
    range_end = 20
    default = 5


class BossChecks(Toggle):
    """Killing a dungeon boss is a check, for dungeons whose entrance zone is in the seed. Off by default: the
    encounter ids come from the Forever client's DungeonEncounter table, but only one of them has been seen in
    the live client, and the difficulty of the Blackfathom Deeps, Gnomeregan and Sunken Temple rows is
    unconfirmed. Turn it on to try them, and report bosses that do not count."""
    display_name = "Boss Checks"


class BossWeight(Range):
    """Percentage of the eligible boss checks that are included in the seed (at least one when any are eligible)."""
    display_name = "Boss Weight"
    range_start = 1
    range_end = 100
    default = 100


class DiscoveryChecks(DefaultOnToggle):
    """Discovering a map area (the parts of a zone map that are revealed as you explore) is a check. Unlike
    reputation and PvP, an area you explored before linking counts when you stand in it again: the game does not
    say when an area was discovered."""
    display_name = "Discovery Checks"


class DiscoveryWeight(Range):
    """Percentage of the eligible area discoveries that are included in the seed (at least one when any are
    eligible). There are many of them (about 500 per faction), so only a fifth is included by default."""
    display_name = "Discovery Weight"
    range_start = 1
    range_end = 100
    default = 20


class ReputationChecks(Toggle):
    """Reaching Friendly, Honored, Revered or Exalted with a city or Steamwheedle Cartel faction is a check.
    Only standing gained after the character was linked counts."""
    display_name = "Reputation Checks"


class ReputationWeight(Range):
    """Percentage of the eligible reputation checks that are included in the seed (at least one when any are
    eligible)."""
    display_name = "Reputation Weight"
    range_start = 1
    range_end = 100
    default = 100


class PvpChecks(Toggle):
    """Honorable-kill totals and a first win in each battleground are checks. Only kills and wins after the
    character was linked count. Whether battlegrounds are open depends on the Forever release."""
    display_name = "PvP Checks"


class PvpWeight(Range):
    """Percentage of the eligible PvP checks that are included in the seed (at least one when any are eligible)."""
    display_name = "PvP Weight"
    range_start = 1
    range_end = 100
    default = 100


class RecipeChecks(Toggle):
    """Learning a recipe of one of your professions is a check (from a trainer, a vendor or a fixed drop, see
    Recipe Sources). Only recipes learned after the character was linked count."""
    display_name = "Recipe Checks"


class RecipeWeight(Range):
    """Percentage of the eligible recipes that are checks (at least one when any are eligible). There can be
    hundreds of eligible recipes, so only a quarter is included by default."""
    display_name = "Recipe Weight"
    range_start = 1
    range_end = 100
    default = 25


class RecipeSources(OptionSet):
    """Where a recipe can be learned to count: trainer, vendor, and drop (a fixed drop of a zone creature,
    treasure or dungeon boss; drops can take hours). World drops, quests and reputation rewards never count."""
    display_name = "Recipe Sources"
    valid_keys = frozenset(RECIPE_SOURCE_OPTION_KEYS.values())
    default = frozenset({"trainer", "vendor"})


class TrapPercentage(Range):
    """Percentage of the filler items (Traveler's Tale) that become traps. A trap is an honor-system prompt in the
    game, such as no mount until your next level or no hearthstone for 30 minutes of play. The addon only reminds
    and warns; it never blocks anything. 0 keeps the item pool as before."""
    display_name = "Trap Percentage"
    range_start = 0
    range_end = 100
    default = 0


# Category key (slot data, location selection) -> names of its toggle and weight in WoWForeverOptions.
CATEGORY_OPTIONS = {
    "boss": ("boss_checks", "boss_weight"),
    "discovery": ("discovery_checks", "discovery_weight"),
    "reputation": ("reputation_checks", "reputation_weight"),
    "pvp": ("pvp_checks", "pvp_weight"),
    "recipe": ("recipe_checks", "recipe_weight"),  # last: sampling follows this order, so older seeds stay the same
}


@dataclass
class WoWForeverOptions(PerGameCommonOptions):
    faction: Faction
    start_zone: StartZone
    content_release: ContentRelease
    goal_level: GoalLevel
    goal: Goal
    goal_profession_skill: GoalProfessionSkill
    starting_level: StartingLevel
    starting_skills: StartingSkills
    exclude_outleveled_zones: ExcludeOutleveledZones
    professions: Professions
    profession_mode: ProfessionMode
    team_size: TeamSize
    level_milestone_step: LevelMilestoneStep
    profession_milestone_step: ProfessionMilestoneStep
    quest_weight: QuestWeight
    allow_auction_house: AllowAuctionHouse
    allow_trading: AllowTrading
    allow_mail: AllowMail
    allow_shared_banks: AllowSharedBanks
    allow_main_boosts: AllowMainBoosts
    care_packages: CarePackages
    care_package_gold: CarePackageGold
    care_package_stacks: CarePackageStacks
    boss_checks: BossChecks
    boss_weight: BossWeight
    discovery_checks: DiscoveryChecks
    discovery_weight: DiscoveryWeight
    reputation_checks: ReputationChecks
    reputation_weight: ReputationWeight
    pvp_checks: PvpChecks
    pvp_weight: PvpWeight
    recipe_checks: RecipeChecks
    recipe_weight: RecipeWeight
    recipe_sources: RecipeSources
    trap_percentage: TrapPercentage


def primary_limit(options: WoWForeverOptions) -> int | None:
    """How many primary professions the seed may have; None when the mode does not limit them."""
    if options.profession_mode == ProfessionMode.option_solo:
        return PRIMARIES_PER_CHARACTER
    if options.profession_mode == ProfessionMode.option_team:
        return PRIMARIES_PER_CHARACTER * options.team_size.value
    return None


def category_switches(options: WoWForeverOptions) -> dict[str, bool]:
    """Which extra check categories are on, by category key."""
    return {key: bool(getattr(options, toggle)) for key, (toggle, _) in CATEGORY_OPTIONS.items()}


def category_weights(options: WoWForeverOptions) -> dict[str, int]:
    """Weight (percent) of every extra check category that is on; categories that are off are absent."""
    return {key: getattr(options, weight).value for key, (toggle, weight) in CATEGORY_OPTIONS.items()
            if getattr(options, toggle)}


def world_option_names() -> tuple[str, ...]:
    """Names of every option of this world (the common Archipelago options excluded), in field order. Read from the
    dataclass, so an option added later is included without being listed anywhere."""
    common = {field.name for field in fields(PerGameCommonOptions)}
    return tuple(field.name for field in fields(WoWForeverOptions) if field.name not in common)
