std = "lua51"
max_line_length = false
codes = true
-- WoW globals are read-only API unless listed under globals.
read_globals = {
    -- namespaces and enums
    "C_AddOns", "C_Bank", "C_ChatInfo", "C_Container", "C_CVar", "C_EquipmentSet", "C_Item", "C_Secrets",
    "C_PlayerInfo", "C_QuestLog", "C_Spell", "C_SpellBook", "C_SuperTrack", "C_Timer", "C_TooltipInfo", "C_TradeSkillUI", "C_UnitAuras", "Constants", "Enum", "EventUtil", "Settings",
    "bit",
    -- functions
    "ClearCursor", "CopyTable", "CreateFrame", "CreateMacro", "DeleteMacro", "EditMacro",
    "GetAddOnInfo", "GetBuildInfo", "GetCVarBool", "GetContainerNumSlots", "GetCursorInfo", "GetCursorPosition", "GetItemFamily", "GetMacroBody",
    "GetMacroIndexByName", "GetMacroInfo", "GetNumMacros", "GetServerTime", "GetTime",
    "HideUIPanel", "InCombatLockdown", "InterfaceOptionsFrame_OpenToCategory",
    "InterfaceOptions_AddCategory", "IsAddOnLoaded", "IsModifierKeyDown", "IsPlayerInWorld",
    "IsResting", "IsShiftKeyDown", "IsSwimming", "OpenAllBags", "PlaySound", "UnitClass",
    "UnitClassBase", "UnitIsDeadOrGhost", "UnitName", "IsPlayerSpell", "IsSpellKnown",
    "DoEmote", "IsStealthed", "UnitCastingInfo", "UnitChannelInfo", "IsInRaid", "IsInGroup", "IsInGuild", "SendChatMessage", "GetNumGroupMembers", "UnitExists", "UnitGUID", "UnitIsConnected",
    "UnitIsVisible", "UnitInRange", "UnitIsUnit", "UnitPowerMax", "UnitPowerType", "date", "debugprofilestop", "geterrorhandler",
    "UnitLevel", "UnitIsAFK", "UnitOnTaxi","IsMounted", "IsInInstance", "GetAddOnMetadata",
    "ChatEdit_InsertLink", "ChatFrame_OpenChat", "hooksecurefunc", "issecretvalue", "strtrim", "wipe",
    "ContainerFrame_GetContainerNumSlots",
    -- frames, mixins and constants
    "BagItemAutoSortButton", "BankPanel", "ChatFrameUtil", "MacroFrame", "ContainerFrameCombinedBags",
    "ContainerFrameSettingsManager", "GameTooltip", "ItemLocation", "Minimap", "SettingsPanel", "TooltipDataProcessor",
    "ProfessionsFrame", "UIParent", "UISpecialFrames", "ITEM_CONJURED",
    "LE_PARTY_CATEGORY_HOME", "LE_PARTY_CATEGORY_INSTANCE",
    "RETRIEVING_ITEM_INFO", "SPELL_FAILED_AURA_BOUNCED", "NUM_BAG_FRAMES", "NUM_TOTAL_BAG_FRAMES", "SOUNDKIT",
}
globals = {
    "EspiUtilsDB", "EspiUtilsAccountDB", "EspiBagRulesDB", "MouseoverMacrosDB",
    "SlashCmdList", "EspiUtils_OnCompartmentClick",
    "EspiUtils_OnCompartmentEnter", "EspiUtils_OnCompartmentLeave",
}
-- SLASH_* globals are assigned freely.
ignore = { "11./SLASH_.*", "212", "213" }
