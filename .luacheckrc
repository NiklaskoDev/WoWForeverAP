std = "lua51"
max_line_length = 120

-- SavedVariables and the client-written inbox are the only globals the addons own.
globals = {
    "WoWForeverAP_DB",
    "WoWForeverAP_Inbox",
    "WoWForeverAP_OnCompartmentClick",
    "WoWForeverAP_RecorderDB",
    "SLASH_WFAP1",
    "SlashCmdList",
    "StaticPopupDialogs",
}

-- Blizzard API functions and tables the addon is allowed to read. Keep this list explicit:
-- every entry is an API the addon really calls.
read_globals = {
    "ButtonFrameTemplate_HidePortrait",
    "C_EncounterJournal",
    "C_EventUtils",
    "C_GossipInfo",
    "C_Item",
    "C_LFGList",
    "C_Map",
    "C_MapExplorationInfo",
    "C_MerchantFrame",
    "C_PvP",
    "C_QuestLine",
    "C_Reputation",
    "C_QuestLog",
    "C_Spell",
    "C_SpellBook",
    "C_Timer",
    "C_TooltipInfo",
    "C_TradeSkillUI",
    "C_Trainer",
    "CreateDataProvider",
    "CreateFrame",
    "CreateFromMixins",
    "CreateScrollBoxListLinearView",
    "debugprofilestop",
    "EJ_GetEncounterInfoByIndex",
    "EJ_GetInstanceInfo",
    "Enum",
    "GameTooltip",
    "GetAvailableQuestInfo",
    "GetAvailableTitle",
    "GetBattlefieldWinner",
    "GetBuildInfo",
    "GetInstanceInfo",
    "GetLocale",
    "GetLootSlotLink",
    "GetMerchantItemID",
    "GetMerchantNumItems",
    "GetNumAvailableQuests",
    "GetNumBattlegroundTypes",
    "GetNumLootItems",
    "GetNumTrainerServices",
    "GetProfessionInfo",
    "GetPVPLifetimeStats",
    "GetProfessions",
    "GetQuestID",
    "GetTime",
    "GetTitleText",
    "GetTrainerServiceInfo",
    "GetTrainerServiceSkillReq",
    "hooksecurefunc",
    "InCombatLockdown",
    "IsInInstance",
    "IsMounted",
    "issecretvalue",
    "MapCanvasDataProviderMixin",
    "ObjectiveTrackerFrame",
    "PanelTemplates_SetNumTabs",
    "PanelTemplates_SetTab",
    "RaidNotice_AddMessage",
    "RaidWarningFrame",
    "RaidWarningUtil",
    "ScrollUtil",
    "Settings",
    "StaticPopup_Show",
    "UIErrorsFrame",
    "UIParent",
    "UISpecialFrames",
    "UnitCanAttack",
    "UnitClass",
    "UnitClassification",
    "UnitCreatureType",
    "UnitFactionGroup",
    "UnitGUID",
    "UnitIsPlayer",
    "UnitLevel",
    "UnitName",
    "UnitPlayerControlled",
    "UnitRace",
    "WorldMapFrame",
    "geterrorhandler",
    "time",
}

-- Locale files hold long sentences; the generated data file is not hand-formatted.
files["addon/WoWForeverAP/Locales"] = { max_line_length = false }

-- busted provides its own globals in specs, and specs install fake game APIs into _G.
files["addon/spec"] = {
    std = "+busted",
}

-- The schema fixture is data the specs load into a sandbox; it assigns one global of its own.
files["addon/spec/fixtures/recorder_schema.lua"] = {
    globals = { "WoWForeverAP_RecorderSchema" },
}
