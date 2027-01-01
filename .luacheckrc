-- .luacheckrc - static analysis config for JustJunk (World of Warcraft addon, Lua 5.1)
--
-- Run:  tools/check.ps1
--
-- read_globals below is harvested from the addon's actual API usage. A NEW undefined
-- global (a typo'd WoW API, or a `local` you forgot to declare) is not in this list, so
-- luacheck flags it. Do not add a name here just to silence a warning without
-- confirming the API really exists.

std = "lua51"
max_line_length = false

exclude_files = { "Libs/", "dist/", "tools/", "Tests/" }

-- Intentional writable globals: SavedVariables, slash command registration and
-- WoW's global dialog registry that addons add keys to.
globals = {
  "JustJunkDB",
  "SLASH_JUSTJUNK1",
  "SLASH_JUSTJUNK2",
  "SlashCmdList",
  "StaticPopupDialogs",
}

-- Only codes the current code actually trips are suppressed (cosmetic, or idiomatic for
-- WoW callbacks); shadowing and unused loop variables stay ON so new ones are reported.
-- Kept ON: 113/143 (undefined global/field), 211 (unused local), 111/112 (accidental globals).
ignore = {
  "211/addonName", -- `local addonName, ns = ...` file header
  "212",  -- unused argument (WoW callback signatures pass args we ignore)
  "542",  -- empty if branch
  "611",  -- line contains only whitespace
  "612",  -- line contains trailing whitespace
  "614",  -- trailing whitespace in a comment
}

read_globals = {
  "BankFrame",
  "BuybackItem",
  "C_Container",
  "C_CurrencyInfo",
  "C_EquipmentSet",
  "C_Item",
  "C_MerchantFrame",
  "C_PlayerInteractionManager",
  "C_PetInfo",
  "C_QuestLog",
  "C_Spell", "C_SpellBook",
  "C_Timer",
  "C_ToyBox",
  "CONTAINER_SLOTS",
  "C_TooltipInfo",
  "C_TradeSkillUI",
  "CANCEL",
  "CanGuildBankRepair",
  "CanMerchantRepair",
  "ClearCursor",
  "ContainerFrameCombinedBags",
  "CreateFrame",
  "CursorHasItem",
  "DeleteCursorItem",
  "Enum",
  "ERR_BAG_FULL",
  "ERR_INV_FULL",
  "ERR_LOOT_BAG_FULL",
  "ERR_LOOT_NO_SPACE",
  "EventRegistry",
  "GameTooltip",
  "GameTooltip_OnTooltipAddMoney",
  "GetAverageItemLevel",
  "GetCursorInfo",
  "GetGuildBankMoney",
  "GetGuildBankWithdrawMoney",
  "GetInventoryItemLink",
  "GetLootSlotInfo",
  "GetLootSlotLink",
  "GetMoney",
  "GetNumGroupMembers",
  "GetNumLootItems",
  "GetProfessionInfo",
  "GetProfessions",
  "GetRepairAllCost",
  "GetTime",
  "bit",
  "geterrorhandler",
  "GuildBankFrame",
  "hooksecurefunc",
  "InCombatLockdown",
  "IsAltKeyDown",
  "IsControlKeyDown",
  "IsInGroup",
  "IsInRaid",
  "IsPlayerSpell", -- deprecated-spellbook shim, defined on both clients
  "IsShiftKeyDown",
  "issecretvalue",
  "Item",
  "ITEM_CLASSES_ALLOWED",
  "ItemLocation",
  "LOOT_BORDER_BY_QUALITY",
  "LootSlot",
  "MerchantFrame",
  "PlaySound",
  "RepairAllItems",
  "SellCursorItem",
  "SOUNDKIT",
  "StaticPopup_Hide",
  "StaticPopup_Show",
  "TooltipUtil",
  "UIParent",
  "UnitClass",
  "UnitExists",
  "UnitGUID",
  "UnitIsDeadOrGhost",
  "UnitIsUnit",
  "UnitLevel",
  "WOW_PROJECT_CAMELOT",
  "WOW_PROJECT_ID",
}
