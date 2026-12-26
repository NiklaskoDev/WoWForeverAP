-- The fields of every WoWForeverAP_RecorderDB table (plan 027). Store.FIELDS in the recorder addon and FIELDS in
-- tools/_recorder.py must list exactly these; the specs and tests compare against this file. Keep it pure data: the
-- Python test parses it with the SavedVariables parser.
WoWForeverAP_RecorderSchema = {
    maps = { "name", "type", "parent", "city", "min", "max", "pvp", "starts", "entrances", "mobLevels", "build" },
    quests = {
        "title", "level", "minOffered", "minTurnedIn", "giverMap", "giverNpc", "giverObject", "giverItem", "startMap",
        "line", "turnInMap", "turnInNpc", "progressMaps", "factions", "classes", "races", "repeatable", "frequency",
        "group", "tag", "prereq", "offers", "turnIns", "build",
    },
    questLines = { "name", "quests", "build" },
    encounters = { "name", "instance", "journal", "difficulties", "creatures", "bossKills", "build" },
    instances = {
        "name", "type", "maxPlayers", "difficulties", "minLevel", "entrances", "journal", "lfgDungeon", "build",
    },
    journalInstances = { "name", "instance", "areaMap", "raid", "build" },
    journalEncounters = { "name", "encounter", "journalInstance", "instance", "build" },
    areas = { "name", "maps", "build" },
    factions = { "name", "header", "child", "sides", "gainMaps", "reached", "build" },
    professions = { "name", "primary", "parent", "maxSkills", "build" },
    trainerServices = { "spell", "item", "skill", "reqSkill", "reqLevel", "rank", "trainers", "factions", "build" },
    recipeItems = {
        "name", "spell", "taught", "price", "limited", "vendors", "dropMaps", "dropInstances", "factions", "build",
    },
    recipes = { "name", "skillLine", "sourceType", "sourceText", "learned", "learnedAtSkill", "build" },
    battlegrounds = { "name", "map", "maxPlayers", "levelUp", "minEnterable", "maxNotEnterable", "build" },
    lfgActivities = {
        "name", "category", "map", "difficulty", "minLevel", "minSuggested", "maxSuggested", "maxPlayers", "available",
        "build",
    },
}
