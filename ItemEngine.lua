----------------------------------------------------------------------
-- ItemEngine.lua - Item Evaluation Pipeline
----------------------------------------------------------------------

local addonName, JustJunk = ...
-- KEEPS_OTHER_ROLES: read by JustGear, which warns that an older JustJunk ignores otherRole.
JustJunk.ItemEngine = { KEEPS_OTHER_ROLES = true }

local C_Container = C_Container
local C_Item = C_Item
local C_CurrencyInfo = C_CurrencyInfo
local C_SpellBook = C_SpellBook
local C_ToyBox = C_ToyBox
local Enum = Enum
local GetAverageItemLevel = GetAverageItemLevel
local GetInventoryItemLink = GetInventoryItemLink
local ItemLocation = ItemLocation
local CursorHasItem = CursorHasItem
local ClearCursor = ClearCursor
local pcall = pcall
local ipairs = ipairs

-- Gear scoring (contract v1), then true when a scorer is there but not one this version can
-- read. JustGear owns it now; an older JustQuest still publishes the same table, so it stays
-- as the fallback.
function JustJunk.ItemEngine.GetGearScoring()
	local unreadable = false
	for _, name in ipairs({"JustGear", "JustQuest"}) do
		local provider = rawget(_G, name)
		local scoring = type(provider) == "table" and provider.GearScoring
		if type(scoring) == "table" and scoring.version == 1 and type(scoring.EvaluateItem) == "function" then
			return scoring
		end
		unreadable = unreadable or not not scoring
	end
	return nil, unreadable
end

----------------------------------------------------------------------
-- Equipment Slot Mapping
----------------------------------------------------------------------

local EQUIPMENT_SLOT_MAP = {
	["INVTYPE_HEAD"] = JustJunk.INVENTORY_SLOTS.HEAD,
	["INVTYPE_NECK"] = JustJunk.INVENTORY_SLOTS.NECK,
	["INVTYPE_SHOULDER"] = JustJunk.INVENTORY_SLOTS.SHOULDER,
	["INVTYPE_BODY"] = JustJunk.INVENTORY_SLOTS.BODY,
	["INVTYPE_CHEST"] = JustJunk.INVENTORY_SLOTS.CHEST,
	["INVTYPE_ROBE"] = JustJunk.INVENTORY_SLOTS.CHEST,
	["INVTYPE_WAIST"] = JustJunk.INVENTORY_SLOTS.WAIST,
	["INVTYPE_LEGS"] = JustJunk.INVENTORY_SLOTS.LEGS,
	["INVTYPE_FEET"] = JustJunk.INVENTORY_SLOTS.FEET,
	["INVTYPE_WRIST"] = JustJunk.INVENTORY_SLOTS.WRIST,
	["INVTYPE_HAND"] = JustJunk.INVENTORY_SLOTS.HAND,
	["INVTYPE_FINGER"] = {JustJunk.INVENTORY_SLOTS.FINGER1, JustJunk.INVENTORY_SLOTS.FINGER2},
	["INVTYPE_TRINKET"] = {JustJunk.INVENTORY_SLOTS.TRINKET1, JustJunk.INVENTORY_SLOTS.TRINKET2},
	["INVTYPE_CLOAK"] = JustJunk.INVENTORY_SLOTS.BACK,
	-- A one-hander can replace either hand; the weaker one decides (an empty off hand is skipped).
	["INVTYPE_WEAPON"] = {JustJunk.INVENTORY_SLOTS.MAINHAND, JustJunk.INVENTORY_SLOTS.OFFHAND},
	["INVTYPE_2HWEAPON"] = JustJunk.INVENTORY_SLOTS.MAINHAND,
	["INVTYPE_WEAPONMAINHAND"] = JustJunk.INVENTORY_SLOTS.MAINHAND,
	["INVTYPE_WEAPONOFFHAND"] = JustJunk.INVENTORY_SLOTS.OFFHAND,
	["INVTYPE_SHIELD"] = JustJunk.INVENTORY_SLOTS.OFFHAND,
	["INVTYPE_HOLDABLE"] = JustJunk.INVENTORY_SLOTS.OFFHAND,
	-- Retail has no ranged slot: bows, guns, crossbows and wands go in the main hand.
	["INVTYPE_RANGED"] = JustJunk.IS_FOREVER and JustJunk.INVENTORY_SLOTS.RANGED or JustJunk.INVENTORY_SLOTS.MAINHAND,
	["INVTYPE_RANGEDRIGHT"] = JustJunk.IS_FOREVER and JustJunk.INVENTORY_SLOTS.RANGED or JustJunk.INVENTORY_SLOTS.MAINHAND,
}

----------------------------------------------------------------------
-- State Management
----------------------------------------------------------------------

local soldThisSession = {}
local sellRetryCounts = {}
-- Session slot key -> the item sold from it. The server takes up to half a second to answer,
-- and until then the item stays in its slot, locked.
local triedSales = {}
-- The greys handed to the game's bulk sale, which the server answers just as late.
local bulkSales = {}
local sessionSlots = nil
local sessionScanIndex = 1
local sessionReport = nil
local MAX_UNCONFIRMED_SELL_RETRIES = 2
local lockedRescans = 0
local MAX_LOCKED_RESCANS = 20

-- A vendor that refuses a whole item class answers every attempt with a red
-- error. Give up on the rest of the pass once this many items in a row will not
-- sell, rather than working through every bag slot and raising an error for each one.
local MAX_CONSECUTIVE_SELL_FAILURES = 3
local consecutiveSellFailures = 0
local sellSessionAborted = false

local function GetSessionSlotKey(bag, slot)
	-- bag * 1000 leaves headroom for large bags without colliding across bags.
	return (bag * 1000) + slot
end

local function BuildSessionSlotList()
	local slots = {}
	for bag, slot in JustJunk.Utils.IterateBagSlots() do
		slots[#slots + 1] = { bag = bag, slot = slot }
	end
	return slots
end

local function GetOverrideMode(itemID)
	if not itemID then return nil end

	local keepItems = JustJunk.ConfigModule.Get("merchant", "forceKeepItems")
	if keepItems and keepItems[itemID] then return "keep" end

	local sellItems = JustJunk.ConfigModule.Get("merchant", "forceSellItems")
	if sellItems and sellItems[itemID] then return "sell" end

	return nil
end

-- A merchant setting that is on unless it was turned off.
local function MerchantBool(key)
	return JustJunk.ConfigModule.Get("merchant", key) ~= false
end

-- Lean Bags (WoW Forever only, on by default there: its rules need the shipped recipes and food
-- list). Narrows the keeps for crafting materials and for food and drink.
local function LeanBags()
	return JustJunk.IS_FOREVER and JustJunk.ConfigModule.Get("merchant", "leanBags") == true
end

-- True when the character carries or banks fewer than `amount` of the item. The bank
-- counts, so a stack there is not judged by the few in the bags. False when the count is
-- not known, so nothing is let go on it.
local function HasFewerThan(itemData, amount)
	if (itemData.stackCount or 1) >= amount then return false end
	local ok, owned = pcall(C_Item.GetItemCount, itemData.itemID, true)
	return ok and type(owned) == "number" and owned < amount
end

-- Items assigned to an equipment set are never sold: the player put them there
-- deliberately. Keyed by itemID so it holds in the bank and warband bank too (the
-- container-based set API only reports the player's bags), which also means a
-- spare copy of a set item is protected - the safe direction. Cached, cleared on
-- EQUIPMENT_SETS_CHANGED (see Initialize). Always on: a saved protectEquipmentSets
-- = false from an older version is ignored.
local equipmentSetItemIDs = nil

local function IsEquipmentSetItem(itemID)
	if not itemID then return false end

	if not equipmentSetItemIDs then
		local ids = {}
		if C_EquipmentSet and C_EquipmentSet.GetEquipmentSetIDs then
			-- An error here reaches EvaluateBagSlotDecision, which keeps the item.
			for _, setID in ipairs(C_EquipmentSet.GetEquipmentSetIDs() or {}) do
				for _, id in pairs(C_EquipmentSet.GetItemIDs(setID) or {}) do
					if type(id) == "number" and id > 0 then ids[id] = true end
				end
			end
		end
		equipmentSetItemIDs = ids
	end

	return equipmentSetItemIDs[itemID] == true
end

-- Items an active quest needs are kept while the quest is in the log, finished
-- objectives included: selling one would undo the objective. Two sources:
--   * The quest log, on every client. It reports objective text, not item IDs,
--     so the item name is taken from "Name: 3/10" (or "3/10 Name") by removing
--     the count.
--   * The QuestieDB item database (LibQuestieDB), when installed: exact item IDs
--     for collect objectives, non-objective items the quest still needs (such as
--     trade goods handed in), the item the quest starts from, and containers
--     that hold any of these.
-- Cached as {names, ids} -> quest title, cleared on QUEST_LOG_UPDATE (see
-- Initialize).
local QUESTIEDB_CONTRACT = 4
local questNeeds = nil
local questRepaintPending = false

local function ObjectiveItemName(text)
	local name = text:gsub("%d+%s*/%s*%d+", ""):gsub("^[%s:%-]+", ""):gsub("[%s:%-]+$", "")
	return name ~= "" and name or nil
end

local function GetQuestieDB()
	local db
	local getLibrary = rawget(_G, "GetLibQuestieDB")
	if type(getLibrary) == "function" then
		db = getLibrary(QUESTIEDB_CONTRACT, addonName)
	else
		-- Older QuestieDB.
		db = rawget(_G, "LibQuestieDB")
		if type(db) ~= "table" or not db.RequireContract(QUESTIEDB_CONTRACT) then return nil end
	end
	return type(db) == "table" and db.Quest.Get and db.Item.Get and db or nil
end

local function AddQuestieItems(db, questID, title, ids)
	local function Add(itemID)
		if type(itemID) ~= "number" or ids[itemID] then return end
		ids[itemID] = title
		for _, containerID in ipairs(db.Item.Get(itemID, "itemDrops") or {}) do
			Add(containerID)
		end
	end
	local objectives = db.Quest.Get(questID, "objectives")
	for _, objective in ipairs(objectives and objectives[3] or {}) do
		Add(objective[1])
	end
	for _, itemID in ipairs(db.Quest.Get(questID, "requiredSourceItems") or {}) do
		Add(itemID)
	end
	Add(db.Quest.Get(questID, "sourceItemId"))
end

local function BuildQuestNeeds()
	local needs = { names = {}, ids = {} }
	local questLog = C_QuestLog
	if not (questLog and questLog.GetNumQuestLogEntries and questLog.GetInfo and questLog.GetQuestObjectives) then
		return needs
	end
	local dbOk, db = pcall(GetQuestieDB)
	if not dbOk then
		JustJunk.Utils.Debug("Item", "QuestieDB check failed: " .. tostring(db))
		db = nil
	end
	for index = 1, questLog.GetNumQuestLogEntries() or 0 do
		local info = questLog.GetInfo(index)
		if info and not info.isHeader and info.questID then
			local title = info.title or "quest"
			for _, objective in ipairs(questLog.GetQuestObjectives(info.questID) or {}) do
				local name = objective.type == "item" and type(objective.text) == "string"
					and ObjectiveItemName(objective.text)
				if name then needs.names[name] = title end
			end
			if db then
				local ok, err = pcall(AddQuestieItems, db, info.questID, title, needs.ids)
				if not ok then JustJunk.Utils.Debug("Item", "QuestieDB read failed: " .. tostring(err)) end
			end
		end
	end
	return needs
end

-- The quest title when an active quest needs this item.
local function GetQuestNeedingItem(itemID, itemLink)
	-- A quest log that can't be read keeps the item, like an equipment set.
	if not questNeeds then questNeeds = BuildQuestNeeds() end
	local title = itemID and questNeeds.ids[itemID]
	if title then return title end
	local name = type(itemLink) == "string" and itemLink:match("%[(.-)%]")
	if not name then return nil end
	-- A crafting quality shows as an icon behind the name.
	return questNeeds.names[(name:gsub("%s*|A.-|a", ""))]
end

-- Whether Poor (grey) items are auto-sold (gates the native bulk pass, the
-- per-item loop, and bag markers).
local function ShouldSellGreys() return MerchantBool("sellGreyJunk") end

-- "missing" or "old" (then why) when a decision rested on an auction value the
-- player could refresh, else nil. priceSource is what the decision returned: only
-- CheckAuctionValue reports "no_data" or a pricing source, and never for a bound
-- item, so soulbound items and decisions made without a price give nil. So does
-- "pending": a price source still reading its prices leaves nothing to refresh.
function JustJunk.ItemEngine.GetStaleAuctionValue(priceSource, itemData)
	if not itemData or not itemData.itemLink or itemData.quality == 0 then return nil end
	if priceSource ~= "no_data" and not JustJunk.MarketEngine.IsSourceAvailable(priceSource) then
		return nil
	end

	local preferred = JustJunk.ConfigModule.Get("merchant", "preferredPricingSource")
	local state, why = JustJunk.MarketEngine.GetValueState(itemData.itemLink, preferred)
	if state == "missing" or state == "old" then return state, why end
	return nil
end

local function AddSaleToReport(itemData, priceSource)
	local stackCount = itemData.stackCount
	if JustJunk.ItemEngine.GetStaleAuctionValue(priceSource, itemData) then
		sessionReport.staleValueCount = sessionReport.staleValueCount + stackCount
	end
	sessionReport.soldCount = sessionReport.soldCount + stackCount
	sessionReport.totalValue = sessionReport.totalValue + itemData.vendorPrice * stackCount
end

local function IsKnownSpell(spellID)
	if not spellID then return false end

	if C_SpellBook and C_SpellBook.IsSpellKnown then
		return C_SpellBook.IsSpellKnown(spellID)
	end

	return false
end

----------------------------------------------------------------------
-- Item Data Creation
----------------------------------------------------------------------

-- Whether the item is bound to the account, so another character can still have it. Warbound
-- until equipped stops being so once equipped, and may come from the item's bonuses rather than
-- its bind type, so the client is asked about every item. When it can't say, the bind type counts.
local function IsAccountBound(itemData)
	local bindType = itemData.bindType
	if bindType == JustJunk.BIND_TYPE.ACCOUNT or bindType == JustJunk.BIND_TYPE.WARBAND then return true end
	local ok, isBound = pcall(function()
		return C_Item.IsBoundToAccountUntilEquip(JustJunk.Utils.CreateItemLocation(itemData.bag, itemData.slot))
	end)
	if ok and type(isBound) == "boolean" then return isBound end
	return bindType == JustJunk.BIND_TYPE.WARBAND_UNTIL_EQUIPPED
end

local function CreateItemData(bag, slot, containerInfo, allowWorthless)
	containerInfo = containerInfo or C_Container.GetContainerItemInfo(bag, slot)
	if not containerInfo or not containerInfo.hyperlink then return nil end
	
	-- Note: GetItemInfo's 8th return is the item's MAX stack size, not the count
	-- in this slot. Use containerInfo.stackCount for the actual per-slot quantity.
	local name, _, quality, _, requiredLevel, _, _, maxStack, equipSlot, _, vendorPrice, classID, subClassID, bindType = C_Item.GetItemInfo(containerInfo.hyperlink)
	
	if not name or not classID or not vendorPrice or (vendorPrice <= 0 and not allowWorthless) then return nil end
	if allowWorthless and (not maxStack or maxStack < 1 or quality == nil or bindType == nil
		or not containerInfo.stackCount or containerInfo.stackCount < 1) then
		return nil
	end
	
	local location = JustJunk.Utils.CreateItemLocation(bag, slot)
	if not location then return nil end
	
	-- Check if item is actually soulbound (regardless of original bind type)
	local isSoulbound = C_Item.IsBound(location)
	
	return {
		itemID = containerInfo.itemID,
		itemLink = containerInfo.hyperlink,
		quality = quality or 0,
		itemLevel = C_Item.GetCurrentItemLevel(location) or 0,
		requiredLevel = requiredLevel or 0,
		vendorPrice = vendorPrice or 0,
		classID = classID,
		subClassID = subClassID or 0,
		equipSlot = equipSlot,  -- GetItemInfo's equipLoc; reused by the gear checks
		bindType = bindType or 0,
		isSoulbound = isSoulbound,  -- Actual soulbound status
		stackCount = containerInfo.stackCount or 1,
		maxStackSize = (maxStack and maxStack > 0) and maxStack or 1,
		bag = bag,
		slot = slot,
	}
end

----------------------------------------------------------------------
-- Item Evaluation Functions
----------------------------------------------------------------------

-- Armor subclasses that carry a class restriction. Verified against
-- Enum.ItemArmorSubclass (Cloth 1 / Leather 2 / Mail 3 / Plate 4). Fall back to
-- the documented numbers if a field is renamed so we never build a nil table key.
local ARMOR_SUBCLASS = {
	CLOTH   = (Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Cloth)   or 1,
	LEATHER = (Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Leather) or 2,
	MAIL    = (Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Mail)    or 3,
	PLATE   = (Enum.ItemArmorSubclass and Enum.ItemArmorSubclass.Plate)   or 4,
}

-- The single armor type each class wears. Spec never changes armor type in
-- retail, so this is purely class-based: anything else can never be an upgrade.
local CLASS_ARMOR_SUBCLASS = {
	MAGE = ARMOR_SUBCLASS.CLOTH, PRIEST = ARMOR_SUBCLASS.CLOTH, WARLOCK = ARMOR_SUBCLASS.CLOTH,
	ROGUE = ARMOR_SUBCLASS.LEATHER, DRUID = ARMOR_SUBCLASS.LEATHER, MONK = ARMOR_SUBCLASS.LEATHER, DEMONHUNTER = ARMOR_SUBCLASS.LEATHER,
	HUNTER = ARMOR_SUBCLASS.MAIL, SHAMAN = ARMOR_SUBCLASS.MAIL, EVOKER = ARMOR_SUBCLASS.MAIL,
	WARRIOR = ARMOR_SUBCLASS.PLATE, PALADIN = ARMOR_SUBCLASS.PLATE, DEATHKNIGHT = ARMOR_SUBCLASS.PLATE,
}

local ARMOR_TYPE_SUBCLASS_SET = {
	[ARMOR_SUBCLASS.CLOTH] = true, [ARMOR_SUBCLASS.LEATHER] = true,
	[ARMOR_SUBCLASS.MAIL] = true, [ARMOR_SUBCLASS.PLATE] = true,
}

-- Only body slots carry an armor-type requirement. Cloaks, rings, necks,
-- trinkets, shields, off-hands and weapons never do (cloaks and jewelry are the
-- Generic subclass anyway), so gating on slot keeps them from ever being flagged.
local ARMOR_TYPE_SLOTS = {
	INVTYPE_HEAD = true, INVTYPE_SHOULDER = true, INVTYPE_CHEST = true,
	INVTYPE_ROBE = true, INVTYPE_WAIST = true, INVTYPE_LEGS = true,
	INVTYPE_FEET = true, INVTYPE_WRIST = true, INVTYPE_HAND = true,
}

-- Gear a class can never use, at any level. Wands are certain on every client
-- (Mage, Priest and Warlock only). On WoW Forever the full rule comes from the
-- game's own SkillLineAbility table (build 1.60.1.71139): each weapon and armor
-- proficiency's ClassMask lists every class that can ever learn it (bit =
-- classID - 1: Warrior 1, Paladin 2, Hunter 4, Rogue 8, Priest 16, Shaman 64,
-- Mage 128, Warlock 256, Druid 1024). Level-gated proficiencies (mail, plate at
-- 40) are in the mask, so gear for later is never treated as unusable. Relics
-- follow their items' AllowableClass. Keyed by item subclass; a subclass not
-- listed (tools, fishing poles, cloaks of generic armor) has no rule.
local WAND_SUBCLASS = (Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Wand) or 19
local WAND_CLASSES = { MAGE = true, PRIEST = true, WARLOCK = true }
local FOREVER_WEAPON_CLASS_MASK = {
	[0] = 79,     -- One-Handed Axes
	[1] = 71,     -- Two-Handed Axes
	[2] = 13,     -- Bows
	[3] = 13,     -- Guns
	[4] = 1115,   -- One-Handed Maces
	[5] = 1091,   -- Two-Handed Maces
	[6] = 1031,   -- Polearms
	[7] = 399,    -- One-Handed Swords
	[8] = 7,      -- Two-Handed Swords
	[10] = 1493,  -- Staves
	[13] = 1101,  -- Fist Weapons
	[15] = 1501,  -- Daggers
	[16] = 13,    -- Thrown
	[18] = 13,    -- Crossbows
	[19] = 400,   -- Wands
}
local FOREVER_ARMOR_CLASS_MASK = {
	[1] = 1503,   -- Cloth
	[2] = 1103,   -- Leather
	[3] = 71,     -- Mail
	[4] = 3,      -- Plate
	[6] = 67,     -- Shields
	[7] = 2,      -- Librams (Paladin)
	[8] = 1024,   -- Idols (Druid)
	[9] = 64,     -- Totems (Shaman)
}

-- Whether Forever's proficiency table rules this item out for a class, whatever its level.
local function IsBarredOnForever(itemClassID, subClassID, classID)
	if type(classID) ~= "number" or classID < 1 then return false end
	local mask
	if itemClassID == JustJunk.ITEM_CLASS.WEAPON then
		mask = FOREVER_WEAPON_CLASS_MASK[subClassID]
	elseif itemClassID == JustJunk.ITEM_CLASS.ARMOR then
		mask = FOREVER_ARMOR_CLASS_MASK[subClassID]
	end
	return mask ~= nil and math.floor(mask / 2 ^ (classID - 1)) % 2 == 0
end

local function IsNeverUsableByClass(itemData)
	local isWeapon = itemData.classID == JustJunk.ITEM_CLASS.WEAPON
	if not isWeapon and itemData.classID ~= JustJunk.ITEM_CLASS.ARMOR then return false end
	local _, class, classID = UnitClass("player")
	if isWeapon and itemData.subClassID == WAND_SUBCLASS and class and not WAND_CLASSES[class] then
		return true
	end
	return JustJunk.IS_FOREVER and IsBarredOnForever(itemData.classID, itemData.subClassID, classID)
end

-- The game's red (RED_FONT_COLOR is 1, 0.125, 0.125).
local function IsRed(color)
	return type(color) == "table" and type(color.r) == "number"
		and color.r > 0.9 and (color.g or 1) < 0.3 and (color.b or 1) < 0.3
end

local CLASSES_LINE_PATTERN = "^" .. (ITEM_CLASSES_ALLOWED or "Classes: %s"):gsub("%%s", ".+") .. "$"

-- What the tooltip's class restriction ("Classes: ...") says about this
-- character: "other" when it is red (another class's item, never usable), "own"
-- when it is not, nil without one. There is no API for an item's allowed classes,
-- so the game's own verdict is read. Fails closed (nil) when it can't be.
local function GetClassRestriction(itemData)
	if not (itemData.bag and itemData.slot and C_TooltipInfo and C_TooltipInfo.GetBagItem) then return nil end
	local ok, restriction = pcall(function()
		local data = C_TooltipInfo.GetBagItem(itemData.bag, itemData.slot)
		for _, line in ipairs(data and data.lines or {}) do
			if type(line.leftText) == "string" and line.leftText:match(CLASSES_LINE_PATTERN) then
				return IsRed(line.leftColor) and "other" or "own"
			end
		end
		return nil
	end)
	return ok and restriction or nil
end

local function IsRestrictedToOtherClass(itemData)
	return GetClassRestriction(itemData) == "other"
end

-- Armor skills this character actually knows (WoW Forever trains them; retail has none to
-- train). Item subclass -> proficiency spell, checked against Forever's SkillLineAbility
-- (build 1.60.1.71139).
local FOREVER_ARMOR_PROFICIENCY = { [1] = 9078, [2] = 9077, [3] = 8737, [4] = 750, [6] = 9116 }
local CLOTH_PROFICIENCY = 9078  -- every Forever class knows it

-- Armor this Forever character can't wear yet, judged by its armor skills alone. Every class
-- knows Cloth: if it reads as unknown the client isn't reporting proficiencies, so the check
-- stands down. Only a fallback for when no gear scoring is loaded: the scorer rates not-yet
-- gear within its skill horizon, and its verdict decides instead.
local function IsUnwearableArmorWithoutScoring(itemData)
	if not (JustJunk.IS_FOREVER and IsPlayerSpell) or itemData.classID ~= JustJunk.ITEM_CLASS.ARMOR then return false end
	local scoring, unreadable = JustJunk.ItemEngine.GetGearScoring()
	local spell = FOREVER_ARMOR_PROFICIENCY[itemData.subClassID]
	if scoring or unreadable or not spell then return false end
	local ok, missing = pcall(function() return IsPlayerSpell(CLOTH_PROFICIENCY) and not IsPlayerSpell(spell) end)
	return ok and missing == true
end

-- Gear this character can't use: never (class rules, another class's item) or
-- not yet (an armor skill it doesn't know, when no gear scoring can rate it).
local function IsUnusableGear(itemData)
	if itemData.classID ~= JustJunk.ITEM_CLASS.WEAPON and itemData.classID ~= JustJunk.ITEM_CLASS.ARMOR then
		return false
	end
	return IsNeverUsableByClass(itemData) or IsRestrictedToOtherClass(itemData)
		or IsUnwearableArmorWithoutScoring(itemData)
end

-- True when the item is body armor of a type this character's class does not
-- wear (e.g. cloth on a rogue). Strict and level-independent: a rogue uses
-- leather, period. Such a piece can never be an upgrade, so it is safe to sell.
-- Non-armor and no-type slots (cloaks, rings, necks, trinkets, shields, weapons)
-- are never flagged. Needs no Pawn data.
local function IsWrongArmorTypeForClass(itemData)
	if itemData.classID ~= JustJunk.ITEM_CLASS.ARMOR then return false end
	if not ARMOR_TYPE_SUBCLASS_SET[itemData.subClassID] then return false end
	if not ARMOR_TYPE_SLOTS[itemData.equipSlot] then return false end

	local _, class = UnitClass("player")
	local classType = class and CLASS_ARMOR_SUBCLASS[class]
	return classType ~= nil and itemData.subClassID ~= classType
end

-- Trade good item subclass -> the base skill line of the profession that gathers or crafts it
-- (GetProfessionInfo's 7th return reports the base line, not the expansion variant). Neither
-- client has an enum for these subclasses.
local TRADEGOOD_PROFESSION = {
	[4]  = 755, -- Jewelcrafting
	[5]  = 197, -- Cloth: Tailoring
	[6]  = 393, -- Leather: Skinning
	[7]  = 186, -- Metal and stone: Mining
	[8]  = 185, -- Cooking
	[9]  = 182, -- Herbs: Herbalism
	[12] = 333, -- Enchanting
	[16] = 773, -- Inscription
}

-- Miscellaneous subclasses that protect a collectible from being sold. Fallbacks
-- keep the guard working (fail closed) if a field is renamed. (CompanionPet 2,
-- Mount 5.)
local MISC_SUBCLASS = {
	MOUNT         = (Enum.ItemMiscellaneousSubclass and Enum.ItemMiscellaneousSubclass.Mount)        or 5,
	COMPANION_PET = (Enum.ItemMiscellaneousSubclass and Enum.ItemMiscellaneousSubclass.CompanionPet) or 2,
}

-- Items that must never be sold or destroyed, whatever their price, quality or
-- the path asking (selling, Make Room, cleanup). Every bag decision checks this
-- first (see EvaluateBagSlotDecision). IDs and types checked against the Forever
-- item data and the enum docs of both clients.
local ALWAYS_KEEP_ITEMS = {
	[6948] = true,                                  -- Hearthstone
	[6265] = true,                                  -- Soul Shard
	[5060] = true,                                  -- Thieves' Tools
	[5175] = true, [5176] = true, [5177] = true, [5178] = true, -- Earth/Fire/Water/Air Totem
	[2901] = true,                                  -- Mining Pick
	[5956] = true,                                  -- Blacksmith Hammer
	[6219] = true,                                  -- Arclight Spanner
	[7005] = true,                                  -- Skinning Knife
	[10498] = true,                                 -- Gyromatic Micro-Adjustor
	[9149] = true,                                  -- Philosopher's Stone
	[6218] = true, [6339] = true, [11130] = true, [11145] = true, [16207] = true, -- Runed Copper to Arcanite Rod
	[6206] = true,                                  -- Rock Chipper (works as a mining pick)
	[13503] = true,                                 -- Alchemist's Stone
	[15846] = true,                                 -- Salt Shaker
	[260811] = true,                                -- Gnomish Army Knife
	[273636] = true,                                -- Chef's Knife (prepares unique fish)
	[4471] = true,                                  -- Flint and Tinder (tool for the Basic Campfire Kit)
	[269716] = true,                                -- Keen Skinning Knife
	[285280] = true, [285281] = true,               -- Mithril, Arcanite Blacksmith Hammer
	[11825] = true, [11826] = true,                 -- Pet Bombling, Lil' Smoky (pets filed as consumables)
	[7148] = true, [18587] = true,                  -- Goblin Jumper Cables, XL
	[18984] = true, [18986] = true, [260823] = true, -- Engineer teleporters
	[260819] = true, [260820] = true, [260821] = true, -- Engineer teleporters (trinkets)
}

-- Lures (every item whose use applies a fishing lure enchant) and gear worn for
-- its fishing bonus, from both clients' item data. Price and gear score both miss
-- what these are for.
local FISHING_ITEMS = {}
for _, itemID in ipairs({
	-- Lures
	6529, 6530, 6532, 6533, 6811, 7307, 34861, 46006, 62673, 67404, 68049, 69907, 118391,
	124674, 177036, 223979, 262650, 262651, 268880, 291005,
	-- Hats and boots
	7996, 19969, 19972, 33820, 50287, 88710, 93732, 117405, 118380, 118393, 155459, 155468,
	155476, 155484, 259846, 276272,
}) do
	FISHING_ITEMS[itemID] = true
end
local MISC_REAGENT_SUBCLASS = (Enum.ItemMiscellaneousSubclass and Enum.ItemMiscellaneousSubclass.Reagent) or 1
local FISHING_POLE_SUBCLASS = (Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Fishingpole) or 20

-- Why an item must always be kept, or nil. questInfo is the slot's
-- GetContainerItemQuestInfo, when known.
local function GetAlwaysKeepReason(itemData, questInfo)
	local classID, subClassID = itemData.classID, itemData.subClassID
	if ALWAYS_KEEP_ITEMS[itemData.itemID] then
		return "essential item"
	elseif (itemData.quality or 0) >= 5 then
		-- Legendary and rarer: a collectible whatever the class can use.
		return "legendary"
	elseif classID == JustJunk.ITEM_CLASS.KEY then
		return "key"
	elseif classID == JustJunk.ITEM_CLASS.REAGENT
		or (classID == JustJunk.ITEM_CLASS.MISCELLANEOUS and subClassID == MISC_REAGENT_SUBCLASS) then
		return "class reagent"
	elseif classID == JustJunk.ITEM_CLASS.WEAPON and subClassID == FISHING_POLE_SUBCLASS then
		return "fishing pole"
	elseif FISHING_ITEMS[itemData.itemID] then
		return "fishing gear"
	elseif itemData.equipSlot == "INVTYPE_TABARD" then
		return "tabard"
	elseif questInfo and questInfo.questID and not questInfo.isActive then
		return "starts a quest"
	elseif itemData.quality ~= 0 and classID == JustJunk.ITEM_CLASS.CONTAINER
		and not JustJunk.ItemEngine.IsSpareBag(itemData) then
		return "bag"
	elseif itemData.quality ~= 0 and (itemData.vendorPrice or 0) <= 0 then
		-- A non-grey item the vendor won't buy is special: hearthstone-like
		-- items, conjured items, class tools. Never destroyed to make room.
		return "no vendor value"
	end
	return nil
end

-- Player professions keyed by base skill-line ID -> {rank, maxRank}. Cached
-- lazily and cleared on SKILL_LINES_CHANGED (see Initialize) so learning, dropping
-- or leveling one re-decides trade-good valuation and disenchant keeps.
local playerProfessions = nil

local function GetPlayerProfessions()
	if playerProfessions then return playerProfessions end

	local professions = {}
	if not (GetProfessions and GetProfessionInfo) then return professions end
	-- GetProfessions() returns sparse slots (interior nils), so iterate with pairs.
	for _, index in pairs({ GetProfessions() }) do
		local name, _, rank, maxRank, _, _, skillLine = GetProfessionInfo(index)
		if skillLine then
			professions[skillLine] = { name = name or "profession", rank = rank or 0, maxRank = maxRank or 0 }
		end
	end

	playerProfessions = professions
	return professions
end

-- Units to value a stackable slot at. A trade good you can gather or craft refills
-- to a full stack through normal play, so a partial stack still earns its slot -
-- value it as a full stack. Everything else (a material tied to no profession you
-- have, or a consumable, which is used up rather than hoarded) is valued by what is
-- actually in the slot, so small one-off stacks get sold. Lean Bags values every stack
-- by what is in it: the materials that build back up are kept for their recipes.
local function GetValuationStackCount(itemData)
	if itemData.classID == JustJunk.ITEM_CLASS.TRADEGOOD and not LeanBags() then
		local skillID = TRADEGOOD_PROFESSION[itemData.subClassID]
		if skillID and GetPlayerProfessions()[skillID] then
			return itemData.maxStackSize or 1
		end
	end
	return itemData.stackCount or 1
end

-- Crafting materials for your own professions are kept, from sources that all
-- always apply:
--   * the reagents of every recipe in your own profession window, learned or
--     not (a recipe you can still learn will level the profession too), read
--     each time the window opens and stored per character
--     (craftReagents[guid][skillLine]); this catches reagents of any type;
--   * on WoW Forever, every recipe as shipped with the addon (ForeverReagents.lua),
--     for a window never opened or only partly read;
--   * the trade-good types the profession crafts with, which on Retail covers
--     professions whose window you have not opened yet. Subclass -> base skill
--     lines; IDs checked against the Forever item data: Linen 5, Light Leather 6,
--     Copper Bar 7, Wolf Meat and raw fish 8, Silverleaf 9, Strange Dust 12,
--     Copper Tube 1. Each profession's main leveling material is here (the most
--     used type in its recipes on both clients, plus the herbs Inscription mills
--     and the ore Jewelcrafting prospects); the many types a profession borrows
--     in a few recipes are not, or nearly every trade good would be kept.
local CRAFT_SUBCLASS_PROFESSIONS = {
	[5]  = { 197, 129 },      -- Cloth: Tailoring, First Aid
	[6]  = { 165 },           -- Leather: Leatherworking
	[7]  = { 164, 202, 186, 755 }, -- Metal & Stone: Blacksmithing, Engineering, Mining (smelting), Jewelcrafting (prospecting)
	[8]  = { 185 },           -- Meat: Cooking
	[9]  = { 171, 773 },      -- Herb: Alchemy, Inscription (milling)
	[12] = { 333 },           -- Enchanting: Enchanting
	[1]  = { 202 },           -- Parts: Engineering
	[4]  = { 755 },           -- Jewelcrafting: Jewelcrafting (Retail)
	[16] = { 773 },           -- Inscription: Inscription (Retail)
}

-- Secondary professions every character can learn at any time. Their material
-- types are kept even before you learn them: a fish caught today levels Cooking
-- once you train it. Retail removed First Aid (its profession book lists only
-- Cooking, Fishing and Archaeology as secondary), so there it is Cooking alone.
local CORE_PROFESSIONS = { [185] = "Cooking" }
if JustJunk.IS_FOREVER then CORE_PROFESSIONS[129] = "First Aid" end

-- Retail professions with no materials to keep: gathering (Herbalism, Skinning)
-- and Fishing. Mining stays, for its smelting recipes. On WoW Forever all three
-- have camping recipes (Incense Candle, Camp Chair, Fish Bowl), so none is left out.
local NO_MATERIAL_PROFESSIONS = JustJunk.IS_FOREVER and {} or { [182] = true, [393] = true, [356] = true }

-- WoW Forever items a profession uses other than as a recipe reagent or by material
-- type, so neither rule finds them: item -> base skill line. From the items' own
-- descriptions; Simple Wood is the Basic Campfire's material.
local FOREVER_PROFESSION_ITEMS = {
	[4470] = 185,                                                       -- Simple Wood
	[268415] = 182, [268416] = 182, [268417] = 182, [268418] = 182,     -- Herb Seeds (grown at a camp)
	[247883] = 333, [275724] = 333,                                     -- Crude Wax Effigy, Hexed Pendant (disenchantable)
}

-- WoW Forever scrolls "a Mage can decipher with their Comprehension skill".
local FOREVER_MAGE_SCROLLS = {}
for _, itemID in ipairs({
	211780, 211784, 211785, 211786, 211787, 211853, 211854, 211855,
	213543, 213544, 213545, 213546, 213547, 281015, 281016, 281017, 281018,
}) do
	FOREVER_MAGE_SCROLLS[itemID] = true
end

-- The shipped WoW Forever recipes by what they use: skillLine -> reagent -> list of
-- { yellow, grey, makes, count, row }, where row is the whole shipped recipe. Empty on Retail.
local RECIPES_USING = {}
for skillLine, recipes in pairs(JustJunk.FOREVER_RECIPES or {}) do
	local using = {}
	for _, recipe in ipairs(recipes) do
		for i = 4, #recipe, 2 do
			local itemID = recipe[i]
			using[itemID] = using[itemID] or {}
			table.insert(using[itemID], { yellow = recipe[1], grey = recipe[2], makes = recipe[3], count = recipe[i + 1], row = recipe })
		end
	end
	RECIPES_USING[skillLine] = using
end

-- This character's entry in a per-character merchant table keyed by GUID.
local function GetCharacterEntry(key)
	local all = JustJunk.ConfigModule.Get("merchant", key)
	local guid = UnitGUID and UnitGUID("player")
	return all and guid and all[guid] or nil
end

-- Store one profession's scan result for this character under a per-character
-- merchant table (key[guid][skillLine]), or forget it (nil), only when it changed. A new outer table,
-- so the setting listeners see the change and repaint markers.
local function StoreCharacterSet(key, guid, skillLine, set)
	local all = JustJunk.ConfigModule.Get("merchant", key) or {}
	local character = all[guid] or {}
	local old = character[skillLine]
	if not old and not set then return end
	if old and set and JustJunk.Utils.CountKeys(old) == JustJunk.Utils.CountKeys(set) then
		local same = true
		for entry, value in pairs(set) do
			if old[entry] ~= value then same = false break end
		end
		if same then return end
	end
	character[skillLine] = set
	local updated = { [guid] = character }
	for otherGUID, otherCharacter in pairs(all) do
		if otherGUID ~= guid then updated[otherGUID] = otherCharacter end
	end
	JustJunk.ConfigModule.Set("merchant", key, updated)
end

-- The profession name when this item is a tool one of this character's recipes
-- needs (matched by name: the game reports tools by name), else nil.
local function GetProfessionToolUser(itemData)
	local tools = GetCharacterEntry("craftTools")
	local name = tools and type(itemData.itemLink) == "string" and itemData.itemLink:match("%[(.-)%]")
	if not name then return nil end
	local skipped = GetCharacterEntry("skipMaterials") or {}
	for skillLine, profession in pairs(GetPlayerProfessions()) do
		if not skipped[skillLine] and tools[skillLine] and tools[skillLine][name] then return profession.name end
	end
	return nil
end

-- Leveling mode (off by default): keep only materials that can still lead to a skill
-- point, directly or through what is made from them (ore smelted into bars, hides cured
-- for armor). WoW Forever knows every recipe from the shipped list; a reagent it lacks, and
-- all of Retail, goes by the profession window: each stored reagent maps to the highest
-- skill at which a recipe using it still gives points (0: none does; true: stored before
-- this was recorded, so unknown and kept). On Retail that skill is on the scale of the
-- recipe's own expansion, which the profession's rank is not: there it only tells that the
-- last reading found a recipe that still gave points.
local function LevelingMaterialsOnly()
	return JustJunk.ConfigModule.Get("merchant", "levelingMaterialsOnly") == true
end

local function StillGivesSkill(read, rank)
	if read == true then return true end
	return read > (JustJunk.IS_FOREVER and rank or 0)
end

-- Lean Bags keeps a material only for recipes that give skill now or soon. The skill a recipe
-- needs is not in the shipped data, only where it turns yellow, up to about 65 points later:
-- hence one that turns yellow within this many points of your skill. Most Cooking recipes turn
-- yellow 40 points after the skill that learns them, twice as late as others: 90 there takes in
-- the recipes up to 50 points ahead. A side material, used by no more than this many such recipes and by none
-- whose product is itself needed, must also be enough for this many crafts.
local LEAN_SKILL_REACH = { [185] = 90, default = 75 }
local LEAN_SIDE_RECIPES = 2
local LEAN_MIN_CRAFTS = 5

-- Reagents profession and general vendors sell in any number for 1 silver or less, so a
-- stack is bought when it is needed (item data and vendor lists checked Dec 2026), and kept
-- only beside the rest of a recipe (GetCraftableProfession). Simple Wood is kept for campfires.
local LEAN_VENDOR_SUPPLIES = {
	[159] = true, [1179] = true, [1205] = true, [4536] = true,  -- Spring Water, Ice Cold Milk, Melon Juice, Red Apple
	[2320] = true, [2321] = true, [4289] = true,                -- Coarse Thread, Fine Thread, Salt
	[3371] = true, [3372] = true, [2880] = true,                -- Empty Vial, Leaded Vial, Weak Flux
	[2678] = true, [2692] = true, [2324] = true,                -- Mild Spices, Hot Spices, Bleach
	[2604] = true, [2605] = true, [6260] = true,                -- Red, Green and Blue Dye
}

-- The professions whose materials count, and what was read from their windows.
local function GetMaterialSources(lean)
	local sources = {
		professions = GetPlayerProfessions(),
		learned = GetCharacterEntry("craftReagents") or {},
		products = GetCharacterEntry("craftProducts") or {},
		skipped = GetCharacterEntry("skipMaterials") or {},
	}
	if lean then
		-- Judge the ones anyone can still learn as a beginner's, instead of keeping their types whole.
		local professions = {}
		for skillLine, name in pairs(CORE_PROFESSIONS) do professions[skillLine] = { name = name, rank = 0 } end
		for skillLine, profession in pairs(sources.professions) do professions[skillLine] = profession end
		sources.professions = professions
	end
	return sources
end

-- Whether the recipes of a profession are known well enough to say that none needs an
-- item. A window read before products were recorded is not: read it again.
local function KnowsRecipes(sources, skillLine)
	return RECIPES_USING[skillLine] ~= nil
		or (sources.learned[skillLine] ~= nil and sources.products[skillLine] ~= nil)
end

-- In craftProducts, for what a profession mills or prospects: what comes out is not known.
local SALVAGED = "salvaged"

-- How the item can still lead to a skill point, or nil when it can't: the profession's
-- name, the number of such recipes, the fewest units one takes, and whether it is needed
-- through what is made from it (or in a way that can't be counted). With `lean`, only
-- recipes that turn yellow within LEAN_SKILL_REACH of your skill count.
local function GetSkillUse(itemID, sources, lean, visited)
	visited[itemID] = true
	local name, recipeCount, fewestUnits, isNeededFurther = nil, 0, nil, false
	local function AddProduct(product, profession)
		if product ~= 0 and not visited[product] and GetSkillUse(product, sources, lean, visited) then
			name, isNeededFurther = name or profession.name, true
		end
	end
	for skillLine, profession in pairs(sources.professions) do
		local recipes = RECIPES_USING[skillLine] and RECIPES_USING[skillLine][itemID]
		local read = sources.learned[skillLine] and sources.learned[skillLine][itemID]
		local products = sources.products[skillLine] and sources.products[skillLine][itemID]
		if sources.skipped[skillLine] then
			-- turned off for this character
		elseif recipes then
			local lastGrey, reach = 0, LEAN_SKILL_REACH[skillLine] or LEAN_SKILL_REACH.default
			for _, recipe in ipairs(recipes) do
				lastGrey = math.max(lastGrey, recipe.grey)
				if not lean or recipe.yellow <= profession.rank + reach then
					if recipe.grey > profession.rank then
						name = name or profession.name
						recipeCount = recipeCount + 1
						fewestUnits = math.min(fewestUnits or recipe.count, recipe.count)
					end
					AddProduct(recipe.makes, profession)
				end
			end
			-- The window knows a recipe a later patch added.
			if type(read) == "number" and read > profession.rank and read > lastGrey then
				name, isNeededFurther = name or profession.name, true
			end
		elseif products == SALVAGED then
			name, isNeededFurther = name or profession.name, true
		elseif read then
			if StillGivesSkill(read, profession.rank) or not KnowsRecipes(sources, skillLine) then
				name, isNeededFurther = name or profession.name, true
			end
			for product in (products or ""):gmatch("%d+") do AddProduct(tonumber(product), profession) end
		end
	end
	if name then return name, recipeCount, fewestUnits, isNeededFurther end
end

local function IsLeanMaterial(itemData, recipeCount, fewestUnits, isNeededFurther)
	if LEAN_VENDOR_SUPPLIES[itemData.itemID] then return false end
	-- One that does not stack (the rod for the next runed rod) is needed once, not in numbers.
	if itemData.classID == JustJunk.ITEM_CLASS.TRADEGOOD and itemData.maxStackSize == 1 then return true end
	return isNeededFurther or recipeCount > LEAN_SIDE_RECIPES
		or not HasFewerThan(itemData, LEAN_MIN_CRAFTS * fewestUnits)
end

-- The profession name when the bags hold everything for a recipe near your skill that uses
-- this item and still gives skill: selling any of it would stop the craft.
local function GetCraftableProfession(itemData, sources)
	for skillLine, profession in pairs(sources.professions) do
		-- Rank 0 is a profession not learned yet (GetMaterialSources).
		if profession.rank > 0 and not sources.skipped[skillLine] then
			local reach = LEAN_SKILL_REACH[skillLine] or LEAN_SKILL_REACH.default
			for _, recipe in ipairs(RECIPES_USING[skillLine] and RECIPES_USING[skillLine][itemData.itemID] or {}) do
				if recipe.yellow <= profession.rank + reach and recipe.grey > profession.rank
					and JustJunk.Utils.HoldsReagents(recipe.row, 4, itemData) then
					return profession.name
				end
			end
		end
	end
	return nil
end

-- The profession name when this item is a crafting material for one you have
-- and have not turned off for this character (skipMaterials[guid][skillLine]).
local function GetCraftingProfession(itemData)
	if not MerchantBool("keepCraftingMaterials") then return nil end
	local lean = LeanBags()
	local leveling = lean or LevelingMaterialsOnly()
	local sources = GetMaterialSources(lean)
	local professions, skipped = sources.professions, sources.skipped
	-- Useful whatever the skill level, so leveling mode does not drop these.
	local usedBy = JustJunk.IS_FOREVER and FOREVER_PROFESSION_ITEMS[itemData.itemID]
	if usedBy and not skipped[usedBy] then
		local name = professions[usedBy] and professions[usedBy].name or CORE_PROFESSIONS[usedBy]
		if name then return name end
	end
	if leveling then
		local name, recipeCount, fewestUnits, isNeededFurther = GetSkillUse(itemData.itemID, sources, lean, {})
		if name and (not lean or IsLeanMaterial(itemData, recipeCount, fewestUnits, isNeededFurther)) then
			return name
		end
		local craftable = lean and GetCraftableProfession(itemData, sources)
		if craftable then return craftable end
	else
		for skillLine, profession in pairs(professions) do
			if not skipped[skillLine] and ((sources.learned[skillLine] and sources.learned[skillLine][itemData.itemID])
				or (RECIPES_USING[skillLine] and RECIPES_USING[skillLine][itemData.itemID])) then
				return profession.name
			end
		end
	end
	if itemData.classID ~= JustJunk.ITEM_CLASS.TRADEGOOD then return nil end
	for _, skillLine in ipairs(CRAFT_SUBCLASS_PROFESSIONS[itemData.subClassID] or {}) do
		if skipped[skillLine] then
			-- turned off for this character
		elseif leveling and professions[skillLine] and KnowsRecipes(sources, skillLine) then
			-- leveling mode trusts the recipes above, not the type
		elseif professions[skillLine] then
			return professions[skillLine].name
		elseif CORE_PROFESSIONS[skillLine] then
			return CORE_PROFESSIONS[skillLine]
		end
	end
	return nil
end

-- Read the reagents of every recipe in the open profession window, learned or
-- not, with the highest skill each one can still be leveled to: a recipe's
-- maxTrivialLevel unless it is already grey (Trivial) or, when learned, can no
-- longer skill up; a recipe with no difficulty yet counts while your skill is
-- below its grey level. Skips someone else's linked or guild list, NPC crafting,
-- a profession you don't have, and a list still showing the previous profession
-- (the next update rescans).
local PROFESSION_SCAN_DELAY = 0.5
local TRIVIAL_DIFFICULTY = (Enum.TradeskillRelativeDifficulty and Enum.TradeskillRelativeDifficulty.Trivial) or 3
local SALVAGE_RECIPE = (Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Salvage) or 2
local TOOL_REQUIREMENT = (Enum.RecipeRequirementType and Enum.RecipeRequirementType.Totem) or 1

local function ScanProfessionWindow()
	local tradeSkill = C_TradeSkillUI
	if not (tradeSkill and tradeSkill.GetAllRecipeIDs and tradeSkill.GetRecipeSchematic
		and tradeSkill.GetBaseProfessionInfo) then return end
	if (tradeSkill.IsTradeSkillLinked and tradeSkill.IsTradeSkillLinked())
		or (tradeSkill.IsTradeSkillGuild and tradeSkill.IsTradeSkillGuild())
		or (tradeSkill.IsNPCCrafting and tradeSkill.IsNPCCrafting()) then return end

	local base = tradeSkill.GetBaseProfessionInfo()
	local skillLine = base and base.professionID
	local guid = UnitGUID and UnitGUID("player")
	if not (skillLine and guid and GetPlayerProfessions()[skillLine]) then return end

	local recipeIDs = tradeSkill.GetAllRecipeIDs() or {}
	if recipeIDs[1] and tradeSkill.GetProfessionInfoByRecipeID then
		local info = tradeSkill.GetProfessionInfoByRecipeID(recipeIDs[1])
		if info and info.professionID ~= skillLine and info.parentProfessionID ~= skillLine then return end
	end

	local rank = GetPlayerProfessions()[skillLine].rank
	local reagents, found = {}, false
	local products, salvaged, knowsAll = {}, {}, true
	local tools, foundTool = {}, false
	for _, recipeID in ipairs(recipeIDs) do
		-- Tools a recipe needs in the bags (Flint and Tinder, a Mining Pick) are
		-- requirements, not reagents, and are reported by name.
		if tradeSkill.GetRecipeRequirements then
			local ok, requirements = pcall(tradeSkill.GetRecipeRequirements, recipeID)
			for _, requirement in ipairs(ok and requirements or {}) do
				if requirement.type == TOOL_REQUIREMENT and type(requirement.name) == "string"
					and requirement.name ~= "" then
					tools[requirement.name], foundTool = true, true
				end
			end
		end
		local info = tradeSkill.GetRecipeInfo and tradeSkill.GetRecipeInfo(recipeID)
		local skill = rank
		if not JustJunk.IS_FOREVER then
			local own = tradeSkill.GetProfessionInfoByRecipeID and tradeSkill.GetProfessionInfoByRecipeID(recipeID)
			skill = own and own.skillLevel or 0 -- unknown: every recipe counts
		end
		local skillUpTo = 0
		if info and type(info.maxTrivialLevel) == "number"
			and info.relativeDifficulty ~= TRIVIAL_DIFFICULTY
			and not (info.learned and info.canSkillUp == false)
			and (info.relativeDifficulty ~= nil or info.maxTrivialLevel > skill) then
			skillUpTo = info.maxTrivialLevel
		end
		local schematic = tradeSkill.GetRecipeSchematic(recipeID, false)
		local product = schematic and schematic.outputItemID
		if schematic and schematic.recipeType == SALVAGE_RECIPE then
			-- Milling and prospecting list what they use apart. No answer leaves that unknown.
			local ok, itemIDs = pcall(tradeSkill.GetSalvagableItemIDs, recipeID)
			if not (ok and type(itemIDs) == "table" and itemIDs[1]) then itemIDs, knowsAll = {}, false end
			for _, itemID in ipairs(itemIDs) do salvaged[itemID] = true end
		end
		for _, slot in ipairs(schematic and schematic.reagentSlotSchematics or {}) do
			for _, reagent in ipairs(slot.reagents or {}) do
				local itemID = reagent.itemID
				if itemID then
					reagents[itemID], found = math.max(reagents[itemID] or 0, skillUpTo), true
					if product then
						products[itemID] = products[itemID] or {}
						products[itemID][product] = true
					end
				end
			end
		end
	end
	if foundTool then StoreCharacterSet("craftTools", guid, skillLine, tools) end
	if found then
		StoreCharacterSet("craftReagents", guid, skillLine, reagents)
		-- What each reagent is made into, on Retail only: WoW Forever ships it. Stored as one
		-- text per reagent, so an unchanged reading compares equal. Only leveling mode reads it,
		-- and trusts it to be complete: a partial reading also drops the one before.
		if not JustJunk.IS_FOREVER then
			for itemID, made in pairs(products) do
				local list = {}
				for productID in pairs(made) do list[#list + 1] = productID end
				table.sort(list)
				products[itemID] = table.concat(list, ",")
			end
			for itemID in pairs(salvaged) do products[itemID] = SALVAGED end
			StoreCharacterSet("craftProducts", guid, skillLine, knowsAll and products or nil)
		end
	end
end

local ENCHANTING_SKILL_LINE = 333
-- Gear that cannot be disenchanted: shirts and tabards, and the wands enchanters
-- make (no disenchant results in the Forever item database).
local NO_DISENCHANT_SLOT = { INVTYPE_BODY = true, INVTYPE_TABARD = true, [""] = true }
local NO_DISENCHANT_ITEM = {
	[11287] = true, [11288] = true, [11289] = true, -- Lesser/Greater Magic, Lesser Mystic Wand
	[217287] = true, [247789] = true, [249144] = true, [249232] = true,
	[249234] = true, [249237] = true, [249385] = true,
}

-- Forever: each disenchant is a skill point to 20, then a falling chance of one
-- until 60, then none (Wowhead's Forever enchanting guide, confirmed in game).
-- Retail's range is unconfirmed, so no skill-up is claimed there.
local FOREVER_DISENCHANT_SKILL_CAP = 60

-- The Enchanting {rank, maxRank} when this item should be kept to disenchant: the
-- player is an enchanter (at any rank: one waiting on a trainer levels again, and
-- the dust and essences feed every enchant) and the item is disenchantable green,
-- blue or epic armor or weapon. nil otherwise.
local function GetDisenchantSkill(itemData)
	if (itemData.quality or 0) < 2 or itemData.quality > 4 or NO_DISENCHANT_ITEM[itemData.itemID]
		or (itemData.classID ~= JustJunk.ITEM_CLASS.ARMOR and itemData.classID ~= JustJunk.ITEM_CLASS.WEAPON)
		or NO_DISENCHANT_SLOT[itemData.equipSlot or ""]
		or not MerchantBool("keepGreensForDisenchanting") then
		return nil
	end
	return GetPlayerProfessions()[ENCHANTING_SKILL_LINE]
end

-- The keep reason for a disenchantable item: whether disenchanting it can still
-- raise Enchanting, or is kept for its materials.
local function DisenchantReason(enchanting)
	if JustJunk.IS_FOREVER and enchanting.rank < FOREVER_DISENCHANT_SKILL_CAP
		and enchanting.rank < enchanting.maxRank then
		return string.format("disenchant: Enchanting skill (%d/%d)", enchanting.rank, enchanting.maxRank)
	end
	return "disenchant for enchanting materials"
end

-- Consumables of one type share the name of their use spell: nearly every food is
-- "Food" and every water "Drink", potions are "Healing Potion" and "Restore Mana",
-- bandages "First Aid" (checked in both clients' item data). Names are only compared
-- with each other, so the client's language does not matter. One with a name of its
-- own is a type of its own, and so always the best of it.
--
-- Buff food the pre-pull helper lists as Well Fed is a type of its own for each stat it
-- gives, apart from regular food with the same spell name (both clients share "Food"
-- between the two). The cheap stack you eat, and a low food kept only for its buff (Retail's
-- speed foods), are each kept beside higher food that buffs something else.
--
-- One of a type goes only when the bags hold enough better ones that can be used now (or,
-- for food for a later level, better ones at all). Better is a higher required and item
-- level, then the bigger stack. Cached briefly, since every consumable slot asks.
local CONSUMABLE_SUBCLASS = Enum.ItemConsumableSubclass or {}
local RECOVERY_SUBCLASSES = {
	[CONSUMABLE_SUBCLASS.Potion or 1] = true,
	[CONSUMABLE_SUBCLASS.Fooddrink or 5] = true,
	[CONSUMABLE_SUBCLASS.Bandage or 7] = true,
}
local BEST_CONSUMABLES_TTL = 2
local bestConsumables, bestConsumablesAt, bestConsumablesLevel = nil, nil, nil
local carriedBySpell, carriedCounts = {}, {}

local buffFoodStats = nil

-- One answer from the combat helper's item lists, or nil without one; then true when the
-- function is there but failed.
local function AskSpellDB(method, ...)
	local libStub = rawget(_G, "LibStub")
	local spellDB = libStub and libStub("JustAC-SpellDB", true)
	local func = type(spellDB) == "table" and spellDB[method]
	if type(func) ~= "function" then return nil end
	local ok, answer = pcall(func, ...)
	if ok then return answer end
	JustJunk.Utils.Debug("Item", method .. " failed: " .. tostring(answer))
	return nil, true
end

local function AskSpellDBList(method, ...)
	local list, failed = AskSpellDB(method, ...)
	if type(list) == "table" then return list, false end
	return {}, failed or list ~= nil
end

-- The stat a buff food gives, from the helper's food list (fixed for the session). A food
-- listed with no stat is its own type: its buff is unknown, so nothing outgrows it.
local function GetBuffFoodStat(itemID)
	if not buffFoodStats then
		buffFoodStats = {}
		for _, entry in ipairs(AskSpellDBList("GetPrecombatBuffItems", "food")) do
			if type(entry) == "table" and entry.id then
				buffFoodStats[entry.id] = type(entry.stat) == "string" and entry.stat or ("item " .. entry.id)
			end
		end
	end
	return buffFoodStats[itemID] or ("item " .. tostring(itemID))
end

-- Forever's only food that restores mana too, and no plain food replaces that.
local SENGGIN_ROOT = 3448

-- The item's type, then the name of its use spell.
local function GetConsumableType(itemLink, itemID)
	local ok, spellName = pcall(C_Item.GetItemSpell, itemLink)
	if not (ok and type(spellName) == "string") then return nil end
	if AskSpellDB("GetPrecombatBuffCategory", itemID) == "food" then
		return spellName .. " (buff " .. GetBuffFoodStat(itemID) .. ")", spellName
	end
	if JustJunk.IS_FOREVER and itemID == SENGGIN_ROOT then return spellName .. " (mana)", spellName end
	return spellName, spellName
end

-- The First Aid skill of the bandages that work everywhere; their levels do not rank them.
local FOREVER_BANDAGES = JustJunk.FOREVER_BANDAGES or {}
local FIRST_AID_SKILL_LINE = 129

-- WoW Forever has a few potions and foods far stronger than their required level says.
local LEVEL_FREE_ITEM_LEVEL = 20

-- Whether one can stand in for the other. Where the levels disagree or say nothing, neither can.
local function IsBetterConsumable(candidate, current)
	local skill, currentSkill = FOREVER_BANDAGES[candidate.itemID], FOREVER_BANDAGES[current.itemID]
	if skill or currentSkill then
		if not (skill and currentSkill) then return false end
		if skill ~= currentSkill then return skill > currentSkill end
		return candidate.count > current.count
	end
	if current.itemLevel <= 1 and current.requiredLevel == 0 then return candidate.requiredLevel > 0 end
	if JustJunk.IS_FOREVER and current.requiredLevel <= 1 and current.itemLevel >= LEVEL_FREE_ITEM_LEVEL then return false end
	if candidate.requiredLevel < current.requiredLevel or candidate.itemLevel < current.itemLevel then return false end
	return candidate.requiredLevel > current.requiredLevel or candidate.itemLevel > current.itemLevel
		or candidate.count > current.count
end

-- Food and drink come in tiers this many levels apart.
local OUTGROWN_LEVELS = 10

-- Food and drink a full tier (10 levels) below yours that is down to less than half a
-- stack: with Lean Bags its buff alone does not keep it, only being the highest you carry
-- or a combat helper's pick. Only the ordinary food and drink vendors and cooks replace at
-- every tier; one with an effect of its own is not in the list.
local LEAN_FOOD_AMOUNT = 10
local FOREVER_FOOD = JustJunk.FOREVER_FOOD or {}

local function IsLeftoverFood(itemData)
	if not (LeanBags() and FOREVER_FOOD[itemData.itemID]) then return false end
	local requiredLevel = itemData.requiredLevel or 0
	return requiredLevel > 0 and requiredLevel <= (UnitLevel("player") or 0) - OUTGROWN_LEVELS
		and HasFewerThan(itemData, LEAN_FOOD_AMOUNT)
end

-- Some food, drink and one bandage are filed under other subclasses.
local function IsRecoveryItem(itemID, subClassID)
	return RECOVERY_SUBCLASSES[subClassID] or FOREVER_FOOD[itemID] or FOREVER_BANDAGES[itemID] ~= nil
end

-- The use spells most food and drink share, in the client's language.
local FOOD_SPELL, DRINK_SPELL = 433, 430

local function IsEatingSpell(spellName)
	if not (C_Spell and C_Spell.GetSpellName) then return false end
	return spellName == C_Spell.GetSpellName(FOOD_SPELL) or spellName == C_Spell.GetSpellName(DRINK_SPELL)
end

local function IsUsableNow(itemID, requiredLevel)
	if (requiredLevel or 0) > (UnitLevel("player") or 0) then return false end
	local skill = FOREVER_BANDAGES[itemID]
	if not skill then return true end
	local firstAid = GetPlayerProfessions()[FIRST_AID_SKILL_LINE]
	return firstAid ~= nil and firstAid.rank >= skill
end

-- What the bags hold of each type and of each use spell, then how many of each item.
local function BuildBestConsumables()
	local owned, counts = {}, {}
	for bag, slot in JustJunk.Utils.IterateBagSlots() do
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.hyperlink and info.itemID then
			local _, _, quality, itemLevel, requiredLevel, _, _, maxStack, _, _, vendorPrice, classID, subClassID = C_Item.GetItemInfo(info.hyperlink)
			-- An item marked to sell is going: it is no one's best.
			if classID == JustJunk.ITEM_CLASS.CONSUMABLE and quality and quality > 0
				and GetOverrideMode(info.itemID) ~= "sell" then
				local entry = owned[info.itemID]
				if not entry then
					entry = { itemID = info.itemID, link = info.hyperlink, itemLevel = itemLevel or 0,
						requiredLevel = requiredLevel or 0, recovery = IsRecoveryItem(info.itemID, subClassID),
						-- Conjured food and water have no vendor price, and vanish: nothing goes for them.
						lasts = (vendorPrice or 0) > 0, maxStackSize = maxStack, count = 0, stays = {} }
					owned[info.itemID] = entry
				end
				entry.count = entry.count + (info.stackCount or 1)
				counts[info.itemID] = entry.count
			end
		end
	end

	-- Under the number: ordinary food, plain and buff, for HasBetterMeal.
	local types, bySpell = {}, { [FOOD_SPELL] = {} }
	for _, entry in pairs(owned) do
		local name, spellName = GetConsumableType(entry.link, entry.itemID)
		entry.usable = IsUsableNow(entry.itemID, entry.requiredLevel)
		if name then
			types[name] = types[name] or { carried = {} }
			types[name].recovery = types[name].recovery or entry.recovery or IsEatingSpell(spellName)
			bySpell[spellName] = bySpell[spellName] or {}
			if entry.lasts then
				table.insert(bySpell[spellName], entry)
				-- A leftover may go itself, so it lets nothing else go.
				if not IsLeftoverFood({ itemID = entry.itemID, requiredLevel = entry.requiredLevel, stackCount = entry.count }) then
					table.insert(types[name].carried, entry)
					if FOREVER_FOOD[entry.itemID] == "plain" or FOREVER_FOOD[entry.itemID] == "buff" then
						table.insert(bySpell[FOOD_SPELL], entry)
					end
				end
			end
		end
	end
	return types, bySpell, counts
end

local function RefreshBestConsumables()
	local now, level = GetTime(), UnitLevel("player")
	if not bestConsumables or (now - bestConsumablesAt) > BEST_CONSUMABLES_TTL or level ~= bestConsumablesLevel then
		local ok, types, bySpell, counts = pcall(BuildBestConsumables)
		if not ok then JustJunk.Utils.Debug("Item", "Consumable scan failed: " .. tostring(types)) end
		bestConsumables, bestConsumablesAt, bestConsumablesLevel = ok and types or {}, now, level
		carriedBySpell, carriedCounts = ok and bySpell or {}, ok and counts or {}
	end
end

local function GetBestOfType(itemData)
	RefreshBestConsumables()
	local name = GetConsumableType(itemData.itemLink, itemData.itemID)
	return name and bestConsumables[name] or nil
end

-- How many better ones must be carried before one may go: half a stack, up to this many.
local ENOUGH_BETTER = 10

local function EnoughBetter(itemData)
	return math.min(ENOUGH_BETTER, math.ceil((itemData.maxStackSize or 1) / 2))
end

local function HoldsBetter(current, carried, enough, aboveLevel)
	local usable = IsUsableNow(current.itemID, current.requiredLevel)
	local better = 0
	for _, rival in ipairs(carried) do
		if rival.itemID ~= current.itemID and (rival.usable or not usable)
			and not (aboveLevel and rival.requiredLevel <= current.requiredLevel)
			and IsBetterConsumable(rival, current) then
			-- One that may go itself, for better ones yet, lets nothing else go.
			if rival.stays[carried] == nil then
				local enoughForRival = EnoughBetter(rival)
				if IsLeftoverFood({ itemID = rival.itemID, requiredLevel = rival.requiredLevel, stackCount = rival.count }) then
					enoughForRival = math.min(enoughForRival, rival.count)
				end
				rival.stays[carried] = not HoldsBetter(rival, carried, enoughForRival)
			end
			if rival.stays[carried] then better = better + rival.count end
		end
	end
	return better > 0 and better >= enough
end

-- Whether `carried` holds at least `enough` units better than this item: usable now, unless
-- this one is itself for a later level. Compared, not looked up, because this one may be in
-- the bank or missing from the scan. None known: false, so kept.
local function CarriesBetter(itemData, carried, enough, aboveLevel)
	-- The item level the scan read, not the slot's own (itemData.itemLevel).
	local _, _, _, itemLevel = C_Item.GetItemInfo(itemData.itemLink)
	return HoldsBetter({ itemID = itemData.itemID, requiredLevel = itemData.requiredLevel or 0, itemLevel = itemLevel or 0,
		count = math.max(carriedCounts[itemData.itemID] or 0, itemData.stackCount or 1) }, carried or {}, enough, aboveLevel)
end

local function CarriesBetterOfType(itemData)
	local best = GetBestOfType(itemData)
	return best ~= nil and CarriesBetter(itemData, best.carried, EnoughBetter(itemData))
end

-- True for the health, mana, food, drink or bandage you would reach for (now, or at a
-- later level): never sold, however low its level or many its stacks, so a sale can't leave
-- you without.
local function IsBestRecoveryConsumable(itemData)
	if itemData.classID ~= JustJunk.ITEM_CLASS.CONSUMABLE or itemData.quality == 0 then return false end
	local best = GetBestOfType(itemData)
	return (IsRecoveryItem(itemData.itemID, itemData.subClassID) or (best ~= nil and best.recovery))
		and not CarriesBetterOfType(itemData)
end

-- With Lean Bags, whether the bags hold enough food of a higher level, cooked food included, to
-- let this plain food go. Of the same level both stay: the cooked food may be kept for its buff.
-- So does food for a later level, which food for a level later still can't stand in for.
local function HasBetterMeal(itemData)
	if not LeanBags() or FOREVER_FOOD[itemData.itemID] ~= "plain"
		or not IsUsableNow(itemData.itemID, itemData.requiredLevel) then return false end
	RefreshBestConsumables()
	return CarriesBetter(itemData, carriedBySpell[FOOD_SPELL], EnoughBetter(itemData), true)
end

-- For a leftover: true unless the bags hold as many better usable ones with the same use
-- spell, every buff included. The last of your best water is never sold.
local function IsHighestCarried(itemData)
	if itemData.classID ~= JustJunk.ITEM_CLASS.CONSUMABLE then return false end -- raw fish can be eaten too
	RefreshBestConsumables()
	local _, spellName = GetConsumableType(itemData.itemLink, itemData.itemID)
	local enough = math.min(EnoughBetter(itemData), math.max(carriedCounts[itemData.itemID] or 0, itemData.stackCount or 1))
	return not (spellName and CarriesBetter(itemData, carriedBySpell[spellName], enough))
end

-- A reagent for a recipe of any of the player's characters (as learned from their
-- profession windows), or one the game flags (Retail; no Forever consumable is).
local function IsKnownReagent(itemData)
	if select(17, C_Item.GetItemInfo(itemData.itemLink)) == true then return true end
	for _, professions in pairs(JustJunk.ConfigModule.Get("merchant", "craftReagents") or {}) do
		for _, reagents in pairs(professions) do
			if reagents[itemData.itemID] then return true end
		end
	end
	return false
end

-- A consumable is outgrown when its required level is a full tier below yours (food
-- and drink come in tiers 10 levels apart) and you carry enough better usable ones of its
-- type. Only potions, food, drink and bandages: their best is always kept, so
-- outgrowing one can never leave you with none of the type. Its automatic keeps then
-- lapse, and only a clearly better auction profit (this many times the keep-above value)
-- saves it. Without a required level (Light of Elune, fishing lures) the level says
-- nothing about its use, so it is never outgrown. Neither is a crafting reagent, which
-- can be worth using at any level.
local OUTGROWN_KEEP_ABOVE_FACTOR = 4

local function IsOutgrownConsumable(itemData)
	if itemData.classID ~= JustJunk.ITEM_CLASS.CONSUMABLE then return false end
	local requiredLevel = itemData.requiredLevel or 0
	if requiredLevel <= 0 or requiredLevel > (UnitLevel("player") or 0) - OUTGROWN_LEVELS then return false end
	local best = GetBestOfType(itemData)
	if not (best and best.recovery and CarriesBetter(itemData, best.carried, EnoughBetter(itemData), true)) then
		return false
	end
	return not IsKnownReagent(itemData)
end

-- Consumables the character's combat helper (JustAC-SpellDB) would offer: every
-- Well Fed buff food, and its current best owned pick for recovery (food, drink,
-- bandage), healing potion, and each pre-pull buff (flask or elixir, scroll, weapon
-- coating). The picks walk long lists, so they are cached briefly rather than
-- recomputed for every bag slot. Being Well Fed food is not enough once outgrown;
-- a pick is what you would use right now, so it is kept at any level. With Lean Bags,
-- ordinary buff food is kept only as a pick or as the best for its stat.
local RECOMMENDED_TTL = 2
local recommendedItems, recommendedAt, recommendationsFailed = nil, nil, false

-- The picks by item ID, then true when the helper failed to give one of them.
local function BuildRecommendedItems()
	local picks, anyFailed = {}, false
	local function Pick(method, label, ...)
		local pick, failed = AskSpellDB(method, ...)
		anyFailed = anyFailed or failed == true
		if type(pick) == "table" then
			-- Buff entries can also be toys or spells; only bag items matter here.
			if (pick.source or "item") ~= "item" then return end
			pick = pick.id or true
		end
		if type(pick) == "number" then
			picks[pick] = picks[pick] or label
		elseif pick then
			anyFailed = true -- an answer, but no item this can read
		end
	end
	for _, kind in ipairs({ "food", "drink", "bandage" }) do
		Pick("GetBestRecoveryItem", "recovery " .. kind, kind)
	end
	Pick("GetBestHealingItem", "best healing item")
	local categories, listFailed = AskSpellDBList("GetPrecombatBuffCategories")
	for _, category in ipairs(categories) do
		Pick("GetBestOwnedBuff", "pre-pull buff", category)
	end
	return picks, anyFailed or listFailed
end

-- Why the helper would have you use this now, or nil. `failed`: it already failed to answer.
local function GetHelperPickReason(itemData, failed)
	local now = GetTime()
	if not recommendedItems or (now - recommendedAt) > RECOMMENDED_TTL then
		recommendedAt = now
		recommendedItems, recommendationsFailed = BuildRecommendedItems()
	end
	local pick = recommendedItems[itemData.itemID]
	if pick then return pick end
	-- A helper that fails may have named it: a consumable is kept.
	if (failed or recommendationsFailed) and itemData.classID == JustJunk.ITEM_CLASS.CONSUMABLE then
		return "combat helper failed"
	end
	return nil
end

local function GetRecommendedReason(itemData)
	local itemID = itemData.itemID
	if not itemID then return nil end
	local category, failed = AskSpellDB("GetPrecombatBuffCategory", itemID)
	failed = failed or (category ~= nil and type(category) ~= "string")
	if category == "food" and not IsOutgrownConsumable(itemData)
		and not (LeanBags() and FOREVER_FOOD[itemID] and CarriesBetterOfType(itemData)) then
		return "pre-pull buff food"
	end
	return GetHelperPickReason(itemData, failed)
end

-- Why the character needs this item, or nil: a crafting material for its recipes,
-- gear an enchanter keeps to disenchant, a consumable its combat helper would
-- offer, or one made for its class or feeding its pet. Shared by selling and Make Room so neither can
-- drop such items.
local function GetSkillKeepReason(itemData)
	local recommended, isBest
	if HasBetterMeal(itemData) then
		-- Neither the best plain food nor the helper's pick, which prefers plain food, is needed.
	elseif IsLeftoverFood(itemData) then
		recommended, isBest = GetHelperPickReason(itemData), IsHighestCarried(itemData)
	else
		recommended, isBest = GetRecommendedReason(itemData), IsBestRecoveryConsumable(itemData)
	end
	if recommended then
		return recommended
	end
	if isBest then
		return "best of its type"
	end
	local toolUser = GetProfessionToolUser(itemData)
	if toolUser then
		return "tool for " .. toolUser
	end
	if itemData.classID == JustJunk.ITEM_CLASS.CONSUMABLE then
		local restriction = GetClassRestriction(itemData)
		if restriction == "own" then
			return "made for your class"
		end
		if JustJunk.IS_FOREVER then
			if FOREVER_MAGE_SCROLLS[itemData.itemID] and select(2, UnitClass("player")) == "MAGE" then
				return "you can decipher this"
			end
			-- "Can't be auctioned" is not "worthless": Forever's soulbound consumables
			-- are quest and battleground rewards (potions, rations, Light of Elune)
			-- that only this character can use and a vendor buys for copper.
			if restriction ~= "other" and itemData.quality > 0 and not IsOutgrownConsumable(itemData)
				and (itemData.isSoulbound or itemData.bindType == JustJunk.BIND_TYPE.PICKUP) then
				return "soulbound consumable"
			end
		end
	end
	local profession = GetCraftingProfession(itemData)
	if profession then
		return "crafting material (" .. profession .. ")"
	end
	local enchanting = GetDisenchantSkill(itemData)
	if enchanting then
		return DisenchantReason(enchanting)
	end
	-- Last: pet food is kept only where nothing but its auction price does.
	return JustJunk.ClassSupplies.GetKeepReason(itemData)
end

-- True only when Pawn is present with an active scale and reports the item is not
-- a stat upgrade for anything equipped. Every uncertain case (Pawn missing/off/not
-- ready, no scale, item not loaded, trinket/artifact, or an error) returns false so
-- the caller keeps the item. Fail closed: never relax the item-level margin on a
-- guess. This is the Pawn-dependent half only; wrong armor type is handled
-- separately by IsWrongArmorTypeForClass, which needs no Pawn data.
--
-- Verified against Pawn's source:
--   * PawnGetVisibleScaleCount gates the check - with no visible scale Pawn reports
--     "not an upgrade" for all items, which would sell all near-ilvl gear.
--   * We use PawnIsItemAnUpgrade's FIRST return (the stat-based upgrade table), not
--     PawnShouldItemLinkHaveUpgradeArrow. The arrow also flags raw item-level jumps
--     (ShowItemLevelUpgrades, on by default), so a higher-ilvl off-spec piece reads
--     as an "upgrade" and is wrongly kept. The stat table is nil for off-spec /
--     lower-score gear - exactly what we sell.
--   * Trinkets and artifacts (Rarity 6) carry procs/on-use effects Pawn can't
--     value, so a low stat score does not mean junk. They are never judged here.
local PAWN_ONE_HANDED = {
	INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true,
	INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true,
}
local PAWN_TWO_HANDED = "INVTYPE_2HWEAPON"

-- Pawn also returns no upgrade table when it never compared the item, which is no verdict:
--   * upgrade tracking on: it compares against the best item it remembers for the slot,
--     not the one worn;
--   * a shown scale set to hide one-hand or two-hand upgrades skips those weapons;
--   * a one-hander while a two-hander is worn, or the reverse, is skipped outright (as is any
--     weapon next to a worn artifact). With JustPawn loaded Pawn's answer covers the switch,
--     so its HandednessCase marks that silence as a verdict again.
--   * a piece worn in the item's slot whose data Pawn has not loaded yet stops it early.
-- Mirrors PawnIsItemAnUpgrade's own bail-outs; anything unreadable counts as declined.
local function PawnDeclinedToJudge(item, getItemData)
	local options = rawget(_G, "PawnOptions")
	if type(options) == "table" and options.UpgradeTracking then return true end

	local invType = item.InvType
	-- No data yet for a piece worn in the item's slot: Pawn returns before comparing.
	local slots = EQUIPMENT_SLOT_MAP[invType]
	if type(slots) ~= "table" then slots = { slots } end
	for _, slot in ipairs(slots) do
		local link = GetInventoryItemLink("player", slot)
		if link then
			local okWorn, worn = pcall(getItemData, link)
			if not okWorn or type(worn) ~= "table" then return true end
		end
	end
	local oneHanded, twoHanded = PAWN_ONE_HANDED[invType] == true, invType == PAWN_TWO_HANDED
	if not oneHanded and not twoHanded then return false end

	local common = rawget(_G, "PawnCommon")
	local isVisible = rawget(_G, "PawnIsScaleVisible")
	if type(common) ~= "table" or type(common.Scales) ~= "table" or type(isVisible) ~= "function" then
		return true
	end
	for scaleName, scale in pairs(common.Scales) do
		if type(scale) == "table" and ((oneHanded and scale.DoNotShow1HUpgrades)
			or (twoHanded and scale.DoNotShow2HUpgrades)) then
			local okVisible, visible = pcall(isVisible, scaleName)
			if not okVisible or visible then return true end
		end
	end

	local justPawn = rawget(_G, "JustPawn")
	if type(justPawn) == "table" and type(justPawn.HandednessCase) == "function" then return false end
	local wornLink = GetInventoryItemLink("player", 16) or GetInventoryItemLink("player", 17) -- main hand, off hand
	if not wornLink then return false end
	local okWorn, worn = pcall(getItemData, wornLink)
	if not okWorn then return true end
	-- Pawn compares anyway when it has no data for the worn weapon.
	if type(worn) ~= "table" then return false end
	if worn.Rarity == 6 then return true end
	if worn.InvType == PAWN_TWO_HANDED then return oneHanded end
	return twoHanded
end

local function PawnSaysNotAnUpgrade(itemData)
	if not itemData.itemLink then return false end

	if JustJunk.ConfigModule.Get("merchant", "usePawnUpgradeCheck") ~= true then return false end

	if not rawget(_G, "PawnIsInitialized") then return false end
	local getItemData = rawget(_G, "PawnGetItemData")
	local isUpgrade = rawget(_G, "PawnIsItemAnUpgrade")
	local scaleCount = rawget(_G, "PawnGetVisibleScaleCount")
	if type(getItemData) ~= "function" or type(isUpgrade) ~= "function" or type(scaleCount) ~= "function" then
		return false
	end

	local okCount, count = pcall(scaleCount)
	if not okCount or type(count) ~= "number" or count < 1 then
		return false
	end

	-- A nil table or one without a resolved link means Pawn hasn't finished
	-- loading the item; treat as unknown and keep.
	local okData, item = pcall(getItemData, itemData.itemLink)
	if not okData or type(item) ~= "table" or item.Link == nil then
		return false
	end

	if item.InvType == "INVTYPE_TRINKET" or item.Rarity == 6 then
		return false
	end

	local okUp, upgradeTable = pcall(isUpgrade, item)
	if not okUp or upgradeTable ~= nil then return false end
	return not PawnDeclinedToJudge(item, getItemData)
end

-- Item level against what is equipped in the item's slot (or the average item
-- level when that slot is empty), less the safety margin. Returns true with a
-- reason when the item is below it, nil with a reason when there is nothing to
-- compare (keep), or false with the within-margin reason and the threshold.
local function CompareItemLevel(itemData)
	-- No item level (the API returned nothing, read as 0) is unknown, not "low":
	-- comparing 0 against a real reference would sell every such piece.
	if not itemData.itemLevel or itemData.itemLevel <= 0 then
		return nil, "item level unknown, keeping"
	end

	local marginPercent = JustJunk.ConfigModule.Get("merchant", "gearSafetyPercent") or 10

	-- Prefer the item level equipped in this item's own slot; fall back to the
	-- player's average item level when that slot is empty.
	local reference = JustJunk.ItemEngine.GetEquippedItemLevelForSlot(itemData)
		or JustJunk.Utils.SafeCall(GetAverageItemLevel)

	if not reference or reference <= 0 then
		-- Nothing to compare against - keep the item to be safe.
		return nil, "item level unknown, keeping"
	end

	local threshold = math.floor(reference * (1 - marginPercent / 100))
	if itemData.itemLevel <= threshold then
		return true, string.format("below safety threshold (ilvl %d <= %d)", itemData.itemLevel, threshold)
	end
	return false, string.format("within safety margin (ilvl %d > %d)", itemData.itemLevel, threshold)
end

-- Upgrade-scorer reasons that are about whether the item can be judged, not
-- about its value. For these, item level decides instead of keeping blindly:
-- a piece well below what you wear is not an upgrade. Effects, best-in-slot,
-- profession tools and data still loading stay kept.
local SCORER_FALLBACK_REASONS = {
	["no hand free for this off-hand item"] = true,
	-- Only from older scorers: JustGear before 1.1.0, and JustQuest's wording of the off-hand case.
	["off-role primary stats not evaluated"] = true,
	["off-hand requires a different main hand"] = true,
}

-- Retail: JustGear's scorer, only while it is the one the player chose under JustGear's
-- Gear Scoring setting. EvaluateItem always scores with JustGear's own weights, but with
-- Pawn chosen JustGear's tooltip shows Pawn's verdict, so its scores would contradict it.
-- The choice is read from JustGear's Config module, which is not part of its published
-- contract: anything unreadable means no scorer, and the item-level rule decides.
local function GetRetailGearScoring()
	local scoring = JustJunk.ItemEngine.GetGearScoring()
	local justGear = rawget(_G, "JustGear")
	if not scoring or type(justGear) ~= "table" or justGear.GearScoring ~= scoring then return nil end
	local core = justGear.Core
	local getModule = type(core) == "table" and core.GetModule
	if type(getModule) ~= "function" then return nil end
	local ok, scorer = pcall(function() return getModule("Config").RetailScorer() end)
	if not ok or scorer ~= "justgear" then return nil end
	return scoring
end

-- Retail: JustGear's verdict, or nil when it has none (an error, no result, or a
-- noOpinion unknown such as no weights for the specialization) and item level decides.
-- Every other unknown (an effect, a trinket, data still loading) is the player's call: kept.
-- In combat JustGear answers noOpinion for every item, only because it scores nothing then:
-- item level must not decide what JustGear will rate once combat ends, so that is kept too.
local function RetailGearScoreVerdict(scoring, itemData)
	local ok, result = pcall(scoring.EvaluateItem, itemData.itemLink)
	if not ok then
		JustJunk.Utils.Debug("Item", "Upgrade scoring failed: " .. tostring(result))
		return nil
	end
	if type(result) ~= "table" then return nil end
	if result.noOpinion then
		if InCombatLockdown() then
			return false, "upgrade score unknown, keeping: scoring deferred during combat"
		end
		return nil
	end
	if result.status == "upgrade" then
		if result.requirementsNotMet then
			return false, "gear-score upgrade once you can use it"
		end
		return false, "gear-score upgrade"
	end
	if result.status == "not_upgrade" and result.isUpgrade == false then
		return true, "confirmed gear-score non-upgrade"
	end
	return false, "upgrade score unknown, keeping: " .. tostring(result.reason or "no verdict")
end

local function CheckItemLevel(itemData)
	-- Gear this class can never learn to use is never an upgrade, so the
	-- auction-value check decides it: soulbound is vendored, a piece worth more on
	-- the AH is kept. Gear you could still learn to use (an untrained gun) is
	-- scored like anything else: a real upgrade may be worth training for.
	if IsNeverUsableByClass(itemData) or IsRestrictedToOtherClass(itemData) then
		return true, "gear your class can never use"
	end
	if JustJunk.IS_FOREVER then
		local scoring = JustJunk.ItemEngine.GetGearScoring()
		if not scoring then
			-- Armor skills can't be trained on demand: they come later with level
			-- (mail and plate), usually after this piece is outgrown. Gear scoring
			-- knows the skill horizon and rates such armor itself, so this shortcut
			-- only stands in when no scorer is loaded. A weapon skill can be trained
			-- any time, so a missing one is kept like any unscored gear.
			if IsUnwearableArmorWithoutScoring(itemData) then
				return true, "armor you can't wear yet"
			end
			return false, "upgrade scoring unavailable, keeping"
		end
		local ok, result = pcall(scoring.EvaluateItem, itemData.itemLink)
		if not ok then
			JustJunk.Utils.Debug("Item", "Upgrade scoring failed: " .. tostring(result))
			return false, "upgrade scoring failed, keeping"
		end
		if type(result) ~= "table" then
			JustJunk.Utils.Debug("Item", "Invalid upgrade scoring response")
			return false, "upgrade scoring response invalid, keeping"
		end
		if result.status == "upgrade" then
			if result.requirementsNotMet then
				return false, "Forever gear-score upgrade once you can use it"
			end
			return false, "Forever gear-score upgrade"
		end
		-- Another role the player told JustGear to keep gear for.
		if result.otherRole then
			return false, "gear for your " .. tostring(result.otherRole) .. " role"
		end
		if result.status == "not_upgrade" and result.isUpgrade == false then
			return true, "confirmed Forever gear-score non-upgrade"
		end
		if SCORER_FALLBACK_REASONS[result.reason] then
			local belowMargin, reason = CompareItemLevel(itemData)
			if belowMargin == true then
				return true, result.reason .. "; " .. reason
			end
		end
		return false, "upgrade score unknown, keeping: " .. tostring(result.reason or "no verdict")
	end

	-- Armor of a type this class never wears can never be an upgrade, so item level
	-- is irrelevant - sell it regardless. This is a strict class rule that needs no
	-- Pawn (works even with Pawn absent or without an active scale). The flag lets
	-- the later auction-value check sell it even with no market price. (Soulbound
	-- pieces sell there anyway; valuable BoE ones above your threshold are kept.)
	if IsWrongArmorTypeForClass(itemData) then
		return true, "wrong armor type for class"
	end

	-- JustGear's verdict, when it is the scorer, so a sale never contradicts its tooltip line.
	local scoring = GetRetailGearScoring()
	if scoring then
		local sell, scoredReason = RetailGearScoreVerdict(scoring, itemData)
		if sell ~= nil then return sell, scoredReason end
	end

	local belowMargin, reason = CompareItemLevel(itemData)
	if belowMargin ~= false then return belowMargin == true, reason end

	-- Within the item-level safety margin. Normally kept, but if Pawn is set up
	-- and says this piece isn't a stat upgrade for anything equipped, it's near-ilvl
	-- junk and safe to sell. The auction-value check still runs after this.
	if PawnSaysNotAnUpgrade(itemData) then
		return true, "within safety margin, not a Pawn upgrade"
	end

	return false, reason
end

-- A slot of consumables or trade goods must be worth what a full stack at the
-- per-item keep-above would be, counted up to this many items (Forever's ore and
-- leather stack to 10, so their full stack is enough): a lone item, or a few, waste
-- the slot however high their stack size. An item that does not stack holds a whole
-- slot alone, so it must be worth this many. Materials that refill count as a full
-- stack (GetValuationStackCount).
local SLOT_WORTH_UNITS = 20

local function SlotWorthUnits(itemData)
	local maxStack = itemData.maxStackSize or 1
	if maxStack <= 1 then return SLOT_WORTH_UNITS end
	return math.min(SLOT_WORTH_UNITS, maxStack)
end

local function CheckAuctionValue(itemData, keepAbove, valuePerSlot)
	-- Bound items can't be sold on the auction house (account-bound ones never get here).
	if itemData.bindType == JustJunk.BIND_TYPE.PICKUP or itemData.isSoulbound then
		return true, "soulbound item - auction value irrelevant", "bound"
	end
	-- Whatever it is listed for: a buyer can get it from a vendor.
	if JustJunk.MarketEngine.IsSoldByVendors(itemData.itemLink) then
		return true, "sold by vendors", "vendors"
	end

	local preferred = JustJunk.ConfigModule.Get("merchant", "preferredPricingSource")
	local auctionPrice, source = JustJunk.MarketEngine.GetPrice(itemData.itemLink, preferred)
	if auctionPrice == 0 then
		local unpricedSale
		if valuePerSlot then
			-- Stackable commodities with no findable price aren't worth a bag slot.
			unpricedSale = "no AH value, safe to sell"
		-- (A tradeable green can be worth auctioning, so for one an addon must have looked.)
		elseif (itemData.quality < 2 or (itemData.quality == 2 and JustJunk.MarketEngine.HasLookedFor(itemData.itemLink)))
			and (IsUnusableGear(itemData)
			or (not JustJunk.IS_FOREVER and IsWrongArmorTypeForClass(itemData))) then
			-- Common or uncommon gear this class can never use has no reason to stay
			-- for want of a price: sold. Rarer pieces may carry auction value we can't
			-- see, so they fall through to "keep when uncertain" below.
			-- (The armor-type rule is Retail's: on WoW Forever a warrior may wear cloth.)
			unpricedSale = "unpriced gear you can't use"
		elseif itemData.quality == 1 then
			-- White gear that reached here is already confirmed not an upgrade, and
			-- nobody lists it: common gear has no hidden auction value worth guarding.
			unpricedSale = "common gear with no AH listing"
		end
		if not unpricedSale then
			-- Uncommon and better gear with no market data is kept: it may carry auction
			-- value we can't see. Off-type gear is still cleared when soulbound (returned
			-- above as bound) or when a known price is below the threshold; a tradeable
			-- piece of unknown worth is not vendored on a guess.
			return false, "non-grey item, unknown market value", source or "no_data"
		end
		-- A price source that is still reading its prices may yet have one: "no AH
		-- value" is not known until it answers, so nothing is sold on it meanwhile.
		if source == "pending" then
			return false, "AH value loading", source
		end
		-- The source that broke may be the one that had the price.
		if source == "failed" then
			return false, "price source failed", source
		end
		-- A stack is sold for having no auction value only when a price source looked
		-- and found none. With no source that prices it, nobody looked: kept.
		if valuePerSlot and not JustJunk.MarketEngine.HasSourceFor(itemData.itemLink) then
			return false, "no price source, auction value unknown", source or "no_data"
		end
		if valuePerSlot and not JustJunk.MarketEngine.HasLookedFor(itemData.itemLink) then
			return false, "no auction house scan yet", source or "no_data"
		end
		return true, unpricedSale, source or "no_data"
	end

	-- Stackable commodities are judged per item, one listing's costs shared over
	-- the units it would carry (see GetValuationStackCount), so one keep-above
	-- value suits any stack size; gear (stack of 1) is unaffected.
	local count = valuePerSlot and GetValuationStackCount(itemData) or 1

	-- The keep-above value is compared with the profit over vendoring once the AH
	-- cut, the vendor price given up, and the play time (and postage) to get the
	-- listing sold are paid. See MarketEngine.GetSaleCost.
	local saleCost = JustJunk.MarketEngine.GetSaleCost()
	local profit = JustJunk.MarketEngine.GetAuctionProfit(auctionPrice * count,
		(itemData.vendorPrice or 0) * count, saleCost) / count

	if valuePerSlot and profit > (keepAbove or 0) and profit * count <= (keepAbove or 0) * SlotWorthUnits(itemData) then
		return true, "too few to be worth a bag slot", source
	end
	if profit > (keepAbove or 0) then
		if valuePerSlot then
			return false, string.format("worth more on AH (%s: %s each, %s profit each after costs)",
				source, JustJunk.Utils.FormatMoney(auctionPrice),
				JustJunk.Utils.FormatMoney(math.floor(profit))), source
		end
		return false, string.format("worth more on AH (%s: %s, %s profit after costs)",
			source, JustJunk.Utils.FormatMoney(auctionPrice),
			JustJunk.Utils.FormatMoney(math.floor(profit))), source
	end

	return true, "not worth the AH trip", source
end

local function CheckRecipeKnown(itemData)
	local _, _, spellID = C_Item.GetItemSpell(itemData.itemLink)
	if spellID and IsKnownSpell(spellID) then
		return true, "recipe already known"
	end
	return false, "unknown recipe"
end

----------------------------------------------------------------------
-- Item Type Evaluation
----------------------------------------------------------------------

local function GetMerchantSetting(key, defaultValue)
	local value = JustJunk.ConfigModule.Get("merchant", key)
	if value == nil then return defaultValue end
	return value
end

local function CheckMaxQuality(itemData, maxQuality)
	if itemData.quality > maxQuality then
		return false, string.format("quality too high (%s > %s)",
			JustJunk.Utils.GetQualityName(itemData.quality), JustJunk.Utils.GetQualityName(maxQuality))
	end
	return true
end

local CATEGORY_RULES = {
	gear = {
		enableKey = "enableGear",
		disabledReason = "gear selling disabled",
		qualityKey = "maxGearQuality",
		thresholdKey = "gearKeepAbove",
		check = CheckItemLevel,
	},
	consumable = {
		enableKey = "enableConsumables",
		disabledReason = "consumable selling disabled",
		qualityKey = "maxConsumableQuality",
		thresholdKey = "consumableItemKeepAbove",
		valuePerSlot = true,
	},
	tradeGood = {
		enableKey = "enableTradeGoods",
		disabledReason = "trade good selling disabled",
		qualityKey = "maxTradeGoodQuality",
		thresholdKey = "tradeGoodItemKeepAbove",
		valuePerSlot = true,
	},
	recipe = {
		enableKey = "enableRecipes",
		disabledReason = "recipe selling disabled",
		qualityKey = "maxRecipeQuality",
		thresholdKey = "recipeKeepAbove",
		check = CheckRecipeKnown,
	},
}

local function EvaluateCategory(itemData, rule)
	if not GetMerchantSetting(rule.enableKey, true) then
		return false, rule.disabledReason
	end

	local qualityOk, qualityReason = CheckMaxQuality(itemData, GetMerchantSetting(rule.qualityKey, 4))
	if not qualityOk then return false, qualityReason end

	-- A sale is explained by the check that decided it ("not an upgrade", "recipe
	-- already known"), else by the auction-value check, not by a generic pass.
	local decidingReason
	if rule.check then
		local passed
		passed, decidingReason = rule.check(itemData)
		if not passed then return false, decidingReason end
	end

	local keepAbove = GetMerchantSetting(rule.thresholdKey, 0)
	if IsOutgrownConsumable(itemData) then
		keepAbove = keepAbove * OUTGROWN_KEEP_ABOVE_FACTOR
		decidingReason = decidingReason or "outgrown consumable"
	end

	local shouldSell, reason, source = CheckAuctionValue(itemData, keepAbove, rule.valuePerSlot)
	-- The source goes back with a keep too: GetStaleAuctionValue reads it.
	if not shouldSell then return false, reason, source end

	return true, decidingReason or reason, source
end

local CLASS_TO_CATEGORY = {
	[JustJunk.ITEM_CLASS.ARMOR] = "gear",
	[JustJunk.ITEM_CLASS.WEAPON] = "gear",
	[JustJunk.ITEM_CLASS.CONSUMABLE] = "consumable",
	[JustJunk.ITEM_CLASS.GEM] = "consumable",
	[JustJunk.ITEM_CLASS.TRADEGOOD] = "tradeGood",
	[JustJunk.ITEM_CLASS.ITEM_ENHANCEMENT] = "tradeGood",
	[JustJunk.ITEM_CLASS.RECIPE] = "recipe",
}

----------------------------------------------------------------------
-- Core Evaluation Function
----------------------------------------------------------------------

local function IsBoundCraftingMaterial(itemData)
	return itemData.bindType == JustJunk.BIND_TYPE.PICKUP and (
		itemData.classID == JustJunk.ITEM_CLASS.TRADEGOOD or
		itemData.classID == JustJunk.ITEM_CLASS.REAGENT or
		itemData.classID == JustJunk.ITEM_CLASS.ITEM_ENHANCEMENT)
end

-- Why quest loot may not replace this item, or nil. Quest loot can replace things
-- that are not junk, so only item types JustJunk can judge are offered (never ammo,
-- quivers, mounts, pets or other miscellaneous items), and never something the
-- character needs.
local function GetQuestLootProtection(itemData)
	if itemData.quality ~= 0 and not CLASS_TO_CATEGORY[itemData.classID] then
		return "item type is never destroyed"
	elseif IsBoundCraftingMaterial(itemData) then
		return "BoP crafting material"
	elseif itemData.classID == JustJunk.ITEM_CLASS.RECIPE and not CheckRecipeKnown(itemData) then
		return "unknown recipe"
	end
	return GetSkillKeepReason(itemData)
end

function JustJunk.ItemEngine.EvaluateItemForSelling(itemData)
	if not itemData or not itemData.classID then
		return false, "invalid item data"
	end
	
	-- Check if item can be sold to vendor
	if not itemData.vendorPrice or itemData.vendorPrice <= 0 then
		return false, "item has no vendor value"
	end
	
	-- Check for quest items
	if itemData.classID == JustJunk.ITEM_CLASS.QUESTITEM then
		return false, "quest item cannot be sold"
	end

	local overrideMode = GetOverrideMode(itemData.itemID)
	if overrideMode == "keep" then
		return false, "manually kept"
	elseif overrideMode == "sell" then
		return true, "manual sell override", "manual"
	end

	local alwaysKeep = GetAlwaysKeepReason(itemData)
	if alwaysKeep then
		return false, "always kept: " .. alwaysKeep
	end

	-- Checked before the grey rule: an item in an equipment set is deliberate, so
	-- it is kept whatever its quality (only an explicit manual vendor overrides it).
	if IsEquipmentSetItem(itemData.itemID) then
		return false, "equipment set item"
	end

	-- Grey (Poor) items are vendor trash by WoW's own definition: the native bulk
	-- junk sale and the bag markers both treat every grey as sellable, so decide
	-- them here, before the higher-quality protections below, to keep all three
	-- sell paths in agreement. Only a manual keep (checked above) or the disable
	-- toggle spares a grey. (No-vendor-value and quest greys already returned above.)
	if itemData.quality == 0 then
		if not ShouldSellGreys() then
			return false, "grey selling disabled"
		end
		return true, "grey junk", "grey"
	end

	-- Strongly protect BoA/BoW items - other characters may need them.
	if IsAccountBound(itemData) then
		return false, "BoA/BoW item protected - other characters may need it"
	end

	if JustJunk.ItemEngine.IsSpareBag(itemData) then
		return true, "soulbound bag no bigger than yours", "bound"
	end

	-- Check for battle pets
	if itemData.classID == JustJunk.ITEM_CLASS.BATTLEPET then
		return false, "battle pet item"
	end

	-- Never sell housing decor
	if itemData.classID == JustJunk.ITEM_CLASS.HOUSING then
		return false, "housing item should not be sold"
	end

	-- Check for special miscellaneous items
	if itemData.classID == JustJunk.ITEM_CLASS.MISCELLANEOUS then
		if C_ToyBox and C_ToyBox.GetToyInfo and C_ToyBox.GetToyInfo(itemData.itemID) then
			return false, "toy collectible"
		end

		if C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfoFromLink then
			local success, currencyInfo = pcall(C_CurrencyInfo.GetCurrencyInfoFromLink, itemData.itemLink)
			if success and currencyInfo and currencyInfo.currencyID then
				return false, "currency item"
			end
		end

		if itemData.subClassID == MISC_SUBCLASS.MOUNT then
			return false, "mount item should not be sold"
		end
		if itemData.subClassID == MISC_SUBCLASS.COMPANION_PET then
			return false, "pet item should not be sold"
		end
	end

	-- Protect soulbound crafting materials (trade goods, reagents, enhancements):
	-- these are typically character-bound mats you crafted/earned, not vendor junk.
	if IsBoundCraftingMaterial(itemData) then
		return false, "BoP crafting material should not be sold"
	end

	-- Checked before the gear rules, which sell off-type and soulbound pieces an
	-- enchanter can still disenchant.
	local skillKeep = GetSkillKeepReason(itemData)
	if skillKeep then
		return false, skillKeep
	end

	-- Direct item type evaluation
	local categoryName = CLASS_TO_CATEGORY[itemData.classID]
	local categoryRule = categoryName and CATEGORY_RULES[categoryName]
	if categoryRule then
		return EvaluateCategory(itemData, categoryRule)
	end
	
	return false, "unsupported item class"
end

----------------------------------------------------------------------
-- Item Level Management
----------------------------------------------------------------------

function JustJunk.ItemEngine.GetEquippedItemLevelForSlot(itemData)
	if not itemData or not itemData.itemLink then return nil end

	local slots = EQUIPMENT_SLOT_MAP[itemData.equipSlot]
	if not slots then return nil end
	if type(slots) == "number" then slots = { slots } end
	-- Titan's Grip: a two-hander can replace either of two worn.
	if itemData.equipSlot == "INVTYPE_2HWEAPON" then
		local offHand = GetInventoryItemLink("player", JustJunk.INVENTORY_SLOTS.OFFHAND)
		if offHand and select(9, C_Item.GetItemInfo(offHand)) == "INVTYPE_2HWEAPON" then
			slots = { JustJunk.INVENTORY_SLOTS.MAINHAND, JustJunk.INVENTORY_SLOTS.OFFHAND }
		end
	end
	local fillsEmptySlot = itemData.equipSlot == "INVTYPE_FINGER" or itemData.equipSlot == "INVTYPE_TRINKET"

	-- Rings, trinkets and one-hand weapons have two slots: the lower one counts.
	local lowestLevel = nil
	for _, slotID in ipairs(slots) do
		local itemLink = GetInventoryItemLink("player", slotID)
		if itemLink then
			local location = ItemLocation:CreateFromEquipmentSlot(slotID)
			if location and location:IsValid() then
				local level = C_Item.GetCurrentItemLevel(location)
				if level and (not lowestLevel or level < lowestLevel) then
					lowestLevel = level
				end
			end
		elseif fillsEmptySlot then
			return nil
		end
	end
	
	return lowestLevel
end

----------------------------------------------------------------------
-- Selling Operations
----------------------------------------------------------------------

-- Decision profiles keep marker overlays and sell-session scans explicit.
local SLOT_DECISION_PROFILES = {
	marker = {
		checkProtectedBag = true,
		greyFastPath = true,
	},
	-- For a sort that moves items by the answer: it must not change with the bag or the lock,
	-- or the sort never ends. A protected bag's items are judged as if they were elsewhere.
	anywhere = {
		greyFastPath = true,
		ignoreLock = true,
	},
	session = {},  -- protected bags are skipped before a slot is evaluated
	loot = {
		checkProtectedBag = true,
		forLoot = true,
	},
	questLoot = {
		checkProtectedBag = true,
		forLoot = true,
		forQuestLoot = true,
	},
}

-- Items still inside their vendor refund window can only be sold through the
-- confirmation dialog Blizzard's own bag click raises; UseContainerItem on one is
-- rejected outright ("Internal Bag Error"). Mirrors the gate in ContainerFrame.
local function HasRefundWindow(bag, slot)
	if not (C_Container and C_Container.GetContainerItemPurchaseInfo) then return false end

	local ok, info = pcall(C_Container.GetContainerItemPurchaseInfo, bag, slot, false)
	if not ok or not info or not info.refundSeconds then return false end

	return (info.itemCount or 0) > 0 or (info.money or 0) > 0 or (info.currencyCount or 0) > 0
end

-- Loot still inside its group trade window. Selling it would end that window, so it is
-- held back while someone may want it (see IsHeldForTrade). Resolved once: if the enum field
-- is ever renamed the check just stops applying rather than keeping every item.
local TRADE_TIME_LINE = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.TradeTimeRemaining

local function HasTradeTimer(bag, slot)
	if not (TRADE_TIME_LINE and TooltipUtil and TooltipUtil.FindLinesFromGetter) then return false end

	local ok, lines = pcall(TooltipUtil.FindLinesFromGetter, { TRADE_TIME_LINE }, "GetBagItem", bag, slot)
	return ok and lines ~= nil and #lines > 0
end

-- Whether someone else in the group may want the item: true unless every other member's class
-- can never use it, or nobody else is there. Anything that can't be read counts as wanted.
local function MayGroupWantItem(itemLink)
	local ok, wanted = pcall(function()
		if not IsInGroup() then return false end
		local memberCount = GetNumGroupMembers()
		if memberCount < 1 then return true end
		local itemClassID, subClassID = select(12, C_Item.GetItemInfo(itemLink))
		local inRaid = IsInRaid()
		-- Party units leave the player out; raid units include them.
		for i = 1, inRaid and memberCount or memberCount - 1 do
			local unit = (inRaid and "raid" or "party") .. i
			if not (inRaid and UnitIsUnit(unit, "player")) then
				local _, _, classID = UnitClass(unit)
				if not IsBarredOnForever(itemClassID, subClassID, classID) then return true end
			end
		end
		return false
	end)
	return not ok or wanted
end

-- Retail holds every such item for the whole window: any character there can collect its
-- appearance, so no class rule says that nobody wants it.
local function IsHeldForTrade(bag, slot, slotInfo, options)
	if not HasTradeTimer(bag, slot) then return false end
	return not JustJunk.IS_FOREVER or options.forLoot or MayGroupWantItem(slotInfo.hyperlink)
end

local function DecideBagSlot(bag, slot, slotInfo, options)
	if not bag or not slot then return false, "invalid slot", nil, nil end

	options = options or {}
	if options.checkProtectedBag and JustJunk.Utils.IsBagProtected(bag) then
		return false, "protected bag", nil, nil
	end

	slotInfo = slotInfo or C_Container.GetContainerItemInfo(bag, slot)
	if not slotInfo then
		return false, "empty slot", nil, nil
	end

	if slotInfo.isLocked and not options.ignoreLock then
		return false, "locked slot", nil, nil
	end

	if HasRefundWindow(bag, slot) then
		return false, "refundable purchase", nil, nil
	end

	if IsHeldForTrade(bag, slot, slotInfo, options) then
		return false, "still tradeable with your group", nil, nil
	end

	local overrideMode = GetOverrideMode(slotInfo.itemID)
	if overrideMode == "keep" then
		return false, "manually kept", nil, nil
	elseif overrideMode == "sell" and not options.forLoot then
		return true, "manual sell override", "manual", nil
	end

	-- Before the grey fast path, so a set item is never flagged as junk.
	if IsEquipmentSetItem(slotInfo.itemID) then
		return false, "equipment set item", nil, nil
	end

	local questTitle = GetQuestNeedingItem(slotInfo.itemID, slotInfo.hyperlink)
	if questTitle then
		return false, "needed for quest: " .. questTitle, nil, nil
	end

	if options.greyFastPath and ShouldSellGreys() and slotInfo.quality == 0 and not slotInfo.hasNoValue then
		return true, "grey item, safe to sell", "grey_fastpath", nil
	end

	local itemData = CreateItemData(bag, slot, slotInfo, options.forLoot)
	if not itemData then
		return false, "item info unavailable", nil, nil
	end
	itemData.anywhere = options.ignoreLock

	local questInfo = C_Container.GetContainerItemQuestInfo
		and C_Container.GetContainerItemQuestInfo(bag, slot)
	-- Checked for every profile, so Make Room and cleanup (which can offer items
	-- that are not junk) never reach a hearthstone, tool or class reagent.
	local alwaysKeep = GetAlwaysKeepReason(itemData, questInfo)
	if alwaysKeep then
		return false, "always kept: " .. alwaysKeep, nil, itemData
	end

	-- A clam or a box sells for its shell; what is in it goes along.
	if slotInfo.hasLoot and itemData.quality ~= 0 and overrideMode ~= "sell" then
		return false, "unopened, may hold loot", nil, itemData
	end

	if options.forLoot then
		if itemData.classID == JustJunk.ITEM_CLASS.QUESTITEM
			or itemData.bindType == JustJunk.BIND_TYPE.QUEST
			or IsAccountBound(itemData)
			or slotInfo.isQuestItem or (questInfo and questInfo.isQuestItem) then
			return false, "protected item", nil, itemData
		end
		if options.forQuestLoot then
			local protection = GetQuestLootProtection(itemData)
			if protection then
				return false, protection, nil, itemData
			end
			return true, "quest loot replacement", nil, itemData
		end
		if itemData.quality == 0 and (ShouldSellGreys() or overrideMode == "sell") then
			return true, "grey junk", "grey", itemData
		end
	end

	local shouldSell, reason, priceSource = JustJunk.ItemEngine.EvaluateItemForSelling(itemData)
	return shouldSell == true, reason, priceSource, itemData
end

-- Everything that decides about a bag slot goes through here. An error, ours or another
-- addon's, keeps the item and lets the rest of the bags be judged. The first one is handed to
-- the game's error handler, so a break after an update is noticed.
local decisionErrorReported = false
local function EvaluateBagSlotDecision(...)
	local ok, shouldSell, reason, priceSource, itemData = pcall(DecideBagSlot, ...)
	if ok then return shouldSell, reason, priceSource, itemData end
	if not decisionErrorReported then
		decisionErrorReported = true
		geterrorhandler()(shouldSell)
	end
	return false, "decision failed", nil, nil
end

-- Counts a tried sale once its item has left the slot. Returns whether it has.
local function ConfirmSale(sessionKey)
	local sale = triedSales[sessionKey]
	local slotInfo = C_Container.GetContainerItemInfo(sale.bag, sale.slot)
	if slotInfo and slotInfo.itemID == sale.itemID then return false end

	triedSales[sessionKey] = nil
	soldThisSession[sessionKey] = true
	consecutiveSellFailures = 0
	if sale.itemData then
		AddSaleToReport(sale.itemData, sale.priceSource)
		JustJunk.Utils.Debug("Item", string.format("SOLD %s: %s", sale.itemData.itemLink, sale.reason))
	end
	return true
end

local function ConfirmSales()
	for sessionKey in pairs(triedSales) do ConfirmSale(sessionKey) end
end

-- Moves the scan on from this slot unless its sale is to be tried again. Returns whether
-- something was sold or tried, then whether the slot was locked.
local function ProcessSellSessionSlot(bag, slot)
	sessionScanIndex = sessionScanIndex + 1

	local sessionKey = GetSessionSlotKey(bag, slot)
	if soldThisSession[sessionKey] or JustJunk.Utils.IsBagProtected(bag) then return false, false end

	local slotInfo = C_Container.GetContainerItemInfo(bag, slot)
	if slotInfo and slotInfo.isLocked then return false, true end

	local shouldSell, reason, priceSource, itemData = EvaluateBagSlotDecision(
		bag,
		slot,
		slotInfo,
		SLOT_DECISION_PROFILES.session
	)

	if not shouldSell then
		-- Uncached item info may have arrived by the next scan.
		if reason == "item info unavailable" then return false, false end

		soldThisSession[sessionKey] = true
		if slotInfo and slotInfo.hyperlink then
			JustJunk.Utils.Debug("Item", string.format("KEEP %s: %s", slotInfo.hyperlink, reason))
		end
		return false, false
	end

	-- A manual sell override is decided without item data; the sale report needs it.
	itemData = itemData or JustJunk.Utils.SafeCall(CreateItemData, bag, slot, slotInfo)

	-- The vendor asks before it ends a trade timer, with the item on the cursor. The decision
	-- above already settled that, so answer yes, for this item only: whatever the player holds
	-- goes back to its slot first.
	local hasTradeTimer = HasTradeTimer(bag, slot)
	if hasTradeTimer and CursorHasItem and CursorHasItem() then ClearCursor() end
	local used = pcall(C_Container.UseContainerItem, bag, slot)
	if hasTradeTimer and used and SellCursorItem then
		local cursorType, cursorID, cursorLink = GetCursorInfo()
		if cursorType == "item" and cursorID == slotInfo.itemID and cursorLink == slotInfo.hyperlink then
			pcall(SellCursorItem)
		end
	end
	if CursorHasItem and CursorHasItem() then ClearCursor() end

	if used then
		triedSales[sessionKey] = { bag = bag, slot = slot, itemID = slotInfo.itemID,
			itemData = itemData, priceSource = priceSource, reason = reason }
		if ConfirmSale(sessionKey) then return true, false end
	end

	sellRetryCounts[sessionKey] = (sellRetryCounts[sessionKey] or 0) + 1
	if sellRetryCounts[sessionKey] >= MAX_UNCONFIRMED_SELL_RETRIES then
		soldThisSession[sessionKey] = true
		triedSales[sessionKey] = nil
		-- A trade timer sale can fail on its confirmation, which says nothing about the vendor.
		if not hasTradeTimer then consecutiveSellFailures = consecutiveSellFailures + 1 end
		if consecutiveSellFailures >= MAX_CONSECUTIVE_SELL_FAILURES then
			sellSessionAborted = true
			JustJunk.Utils.Debug("Item", "Stopping sell pass: this vendor refused several items in a row")
		end
		JustJunk.Utils.Debug("Item", string.format("SKIP %s: sell unconfirmed after retries", tostring(slotInfo.hyperlink)))
		return false, false
	end

	JustJunk.Utils.Debug("Item", string.format("RETRY %s: sell not confirmed", tostring(slotInfo.hyperlink)))
	sessionScanIndex = sessionScanIndex - 1
	return true, false
end

function JustJunk.ItemEngine.SellNextItem()
	if sellSessionAborted then return false end

	ConfirmSales()

	local hasLockedItems = false

	while not sellSessionAborted and sessionScanIndex <= #sessionSlots do
		local slotData = sessionSlots[sessionScanIndex]
		local soldOrRetried, encounteredLocked = ProcessSellSessionSlot(slotData.bag, slotData.slot)
		if encounteredLocked then
			hasLockedItems = true
		end
		if soldOrRetried then
			return true
		end
	end

	-- Locked slots (e.g. a sale still resolving) get a bounded number of full
	-- rescans so they can retry once unlocked, without busy-looping forever on a
	-- slot that never frees up.
	if hasLockedItems and lockedRescans < MAX_LOCKED_RESCANS then
		lockedRescans = lockedRescans + 1
		sessionScanIndex = 1
		return true
	end

	return false
end

function JustJunk.ItemEngine.ResetSellSession()
	soldThisSession = {}
	sellRetryCounts = {}
	triedSales = {}
	bulkSales = {}
	lockedRescans = 0
	consecutiveSellFailures = 0
	sellSessionAborted = false
	sessionSlots = BuildSessionSlotList()
	sessionScanIndex = 1
	sessionReport = { soldCount = 0, totalValue = 0, staleValueCount = 0 }
end

function JustJunk.ItemEngine.GetSellSessionReport()
	ConfirmSales()
	return sessionReport
end

-- Everything this session sold or tried to sell whose slot may still be waiting for the
-- server, as { bag, slot, itemID } records.
function JustJunk.ItemEngine.GetSentSales()
	local sent = {}
	for _, sale in pairs(triedSales) do sent[#sent + 1] = sale end
	for _, sale in ipairs(bulkSales) do sent[#sent + 1] = sale end
	return sent
end

-- Delegate grey (Poor) junk to WoW's native bulk sell, which is instant and
-- honors the bag exclude-from-junk flag. Returns false (so the per-item loop
-- handles greys instead) when a manually kept grey is present, so keep overrides
-- are never violated. Slots it sells are marked handled to avoid the per-item
-- loop double-selling/double-counting them (the native sale resolves async).
function JustJunk.ItemEngine.SellGreyJunkNatively()
	if not ShouldSellGreys() then
		return false
	end

	if not (C_MerchantFrame and C_MerchantFrame.SellAllJunkItems
			and C_MerchantFrame.IsSellAllJunkEnabled and C_MerchantFrame.IsSellAllJunkEnabled()) then
		return false
	end

	local greys = {}
	local count, value = 0, 0

	for bag, slot in JustJunk.Utils.IterateBagSlots() do
		if not JustJunk.Utils.IsBagProtected(bag) then
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.quality == 0 and not info.hasNoValue and info.itemID then
				-- A force-keep, equipment-set or quest-objective grey must bail the
				-- whole native sale, even when locked, or SellAllJunkItems would
				-- vendor it regardless.
				if GetOverrideMode(info.itemID) == "keep" or IsEquipmentSetItem(info.itemID)
					or GetQuestNeedingItem(info.itemID, info.hyperlink) then
					return false
				end

				-- Defer locked greys (a sale still resolving) to the per-item loop,
				-- which retries locks; the native bulk sale can't confirm them here.
				if not info.isLocked then
					local stack = info.stackCount or 1
					local sellPrice = 0
					if info.hyperlink then
						local _, _, _, _, _, _, _, _, _, _, sp = C_Item.GetItemInfo(info.hyperlink)
						sellPrice = sp or 0
					end

					greys[#greys + 1] = { bag = bag, slot = slot, itemID = info.itemID }
					count = count + stack
					value = value + sellPrice * stack
				end
			end
		end
	end

	if count == 0 then
		return false
	end

	if not pcall(C_MerchantFrame.SellAllJunkItems) then
		return false
	end

	bulkSales = greys
	for _, sale in ipairs(greys) do
		soldThisSession[GetSessionSlotKey(sale.bag, sale.slot)] = true
	end

	sessionReport.soldCount = sessionReport.soldCount + count
	sessionReport.totalValue = sessionReport.totalValue + value

	JustJunk.Utils.Debug("Item", string.format("Native sell-all junk: %d item(s) for %s",
		count, JustJunk.Utils.FormatMoney(value)))
	return true
end

-- This character's professions that have materials to keep, plus Cooking (and
-- First Aid on WoW Forever), which anyone can learn: skillLine -> name.
function JustJunk.ItemEngine.GetMaterialProfessions()
	local list = {}
	for skillLine, name in pairs(CORE_PROFESSIONS) do list[skillLine] = name end
	for skillLine, profession in pairs(GetPlayerProfessions()) do
		if not NO_MATERIAL_PROFESSIONS[skillLine] then list[skillLine] = profession.name end
	end
	return list
end

function JustJunk.ItemEngine.IsMaterialProfessionKept(skillLine)
	local skipped = GetCharacterEntry("skipMaterials")
	return not (skipped and skipped[skillLine])
end

-- Turn keeping one profession's materials on or off for this character.
function JustJunk.ItemEngine.SetMaterialProfessionKept(skillLine, keep)
	local guid = UnitGUID and UnitGUID("player")
	if not guid then return end
	local all = JustJunk.ConfigModule.Get("merchant", "skipMaterials") or {}
	-- New tables, so the setting listeners see a change and repaint markers.
	local updated, mine = {}, {}
	for otherGUID, entry in pairs(all) do
		if otherGUID ~= guid then updated[otherGUID] = entry end
	end
	for line, skip in pairs(all[guid] or {}) do mine[line] = skip end
	mine[skillLine] = (not keep) or nil
	updated[guid] = next(mine) and mine or nil
	JustJunk.ConfigModule.Set("merchant", "skipMaterials", updated)
end

-- anywhere: judge the item itself, whether it is locked by a move or in a bag that is never sold from.
function JustJunk.ItemEngine.ShouldSellBagSlot(bag, slot, anywhere)
	local profile = anywhere and SLOT_DECISION_PROFILES.anywhere or SLOT_DECISION_PROFILES.marker
	local shouldSell = EvaluateBagSlotDecision(bag, slot, nil, profile)
	return shouldSell == true
end

function JustJunk.ItemEngine.GetBagSlotDecision(bag, slot, anywhere)
	local profile = anywhere and SLOT_DECISION_PROFILES.anywhere or SLOT_DECISION_PROFILES.marker
	local shouldSell, reason, source, itemData = EvaluateBagSlotDecision(bag, slot, nil, profile)
	if not itemData and bag and slot then itemData = JustJunk.Utils.SafeCall(CreateItemData, bag, slot, nil, true) end
	return shouldSell == true, reason, source, itemData
end

local function GetDiscardValue(itemData, preferred)
	local marketPrice = 0
	local tradeable = not itemData.isSoulbound and JustJunk.Utils.IsTradeableBind(itemData.bindType)
	-- Grey AH listings are asking prices, not reliable resale value.
	if tradeable and itemData.quality ~= 0 then
		marketPrice = JustJunk.MarketEngine.GetPrice(itemData.itemLink, preferred)
	end
	local value = math.max(itemData.vendorPrice, marketPrice) * itemData.stackCount
	-- An unpriced non-grey may be worth more than we can see.
	local knownValue = not tradeable or itemData.quality == 0 or marketPrice > 0
	return value, knownValue
end

local function CreateDiscardCandidate(itemData, value)
	return {
		bag = itemData.bag,
		slot = itemData.slot,
		itemID = itemData.itemID,
		stackCount = itemData.stackCount,
		itemLink = itemData.itemLink,
		value = value,
	}
end

function JustJunk.ItemEngine.GetLootPriority(itemLink, lootCount, isQuestItem, questID)
	local _, _, quality, _, _, _, _, _, _, _, vendorPrice, classID, _, bindType = C_Item.GetItemInfo(itemLink)
	local quest = isQuestItem or (type(questID) == "number" and questID > 0)
		or classID == JustJunk.ITEM_CLASS.QUESTITEM or bindType == JustJunk.BIND_TYPE.QUEST
	local marketPrice = 0
	if quality and quality ~= 0 and JustJunk.Utils.IsTradeableBind(bindType) then
		marketPrice = JustJunk.MarketEngine.GetPrice(itemLink, JustJunk.ConfigModule.Get("merchant", "preferredPricingSource"))
	end
	return quest and true or false, math.max(vendorPrice or 0, marketPrice) * (lootCount or 1)
end

-- The reagent bag holds only crafting reagents, but reports an ordinary bag's family (0).
local function IsReagentBag(bag)
	return Enum.BagIndex ~= nil and bag == Enum.BagIndex.ReagentBag
end

-- Whether a bag is soulbound and no bigger than any worn bag it could replace. An empty slot, or
-- one still loading, has size 0, so the bag counts as an upgrade there.
function JustJunk.ItemEngine.IsSpareBag(itemData)
	if itemData.classID ~= JustJunk.ITEM_CLASS.CONTAINER or not itemData.isSoulbound then return false end
	local size = JustJunk.Utils.GetBagSize(itemData.itemLink)
	if not size then return false end
	local isPlain, isReagent = itemData.subClassID == 0, itemData.subClassID == 11
	local compared = false
	for bag = 1, JustJunk.BAG_CONSTANTS.MAX_BAGS do
		local fits = not isReagent
		if IsReagentBag(bag) then
			-- WoW Forever's reagent slot takes soul and profession bags too.
			fits = isReagent or (JustJunk.IS_FOREVER and not isPlain)
		end
		if fits then
			if size > (C_Container.GetContainerNumSlots(bag) or 0) then return false end
			compared = true
		end
	end
	return compared
end

function JustJunk.ItemEngine.GetFreeGeneralSlots()
	local total = 0
	for _, bag in ipairs(JustJunk.Utils.GetAllBagIDs()) do
		local free, family = C_Container.GetContainerNumFreeSlots(bag)
		if family == 0 and free and not IsReagentBag(bag) then total = total + free end
	end
	return total
end

-- Whether a free bag slot can hold the item (ID or link). A quiver, soul or profession bag
-- holds only its own family, and no bags: a bag's family says what goes in it.
function JustJunk.ItemEngine.HasRoomFor(item)
	local isBag = select(9, C_Item.GetItemInfo(item)) == "INVTYPE_BAG"
	for _, bag in ipairs(JustJunk.Utils.GetAllBagIDs()) do
		local free, family = C_Container.GetContainerNumFreeSlots(bag)
		if (free or 0) > 0 then
			if IsReagentBag(bag) then
				if select(17, C_Item.GetItemInfo(item)) then return true end
			elseif (family or 0) == 0 or (not isBag and bit.band(C_Item.GetItemFamily(item) or 0, family) ~= 0) then
				return true
			end
		end
	end
	return false
end

-- The cheapest item the profile allows to go, worth less than belowValue when one is given.
-- Only general-purpose bags: a slot there is the only kind sure to accept any loot.
local function FindLowestCandidate(profile, belowValue)
	local preferred = JustJunk.ConfigModule.Get("merchant", "preferredPricingSource")
	local lowest
	for bag, slot in JustJunk.Utils.IterateBagSlots() do
		local _, family = C_Container.GetContainerNumFreeSlots(bag)
		if family == 0 and not IsReagentBag(bag) then
			local eligible, _, _, itemData = EvaluateBagSlotDecision(bag, slot, nil, profile)
			if eligible and itemData then
				local value, knownValue = GetDiscardValue(itemData, preferred)
				if knownValue and (not belowValue or value < belowValue) and (not lowest or value < lowest.value) then
					lowest = CreateDiscardCandidate(itemData, value)
				end
			end
		end
	end
	return lowest
end

function JustJunk.ItemEngine.FindLowestValueJunkForRoom()
	if JustJunk.ItemEngine.GetFreeGeneralSlots() > 0 then return nil end
	return FindLowestCandidate(SLOT_DECISION_PROFILES.loot)
end

-- Why FindLowestValueJunkForLoot found nothing to destroy when there was room all along.
JustJunk.ItemEngine.FREE_SLOT_REASON = "your bags already have room for it"

-- Whether stacks already in the bags can take `count` more of the item.
local function FitsInStacks(itemLink, count, maxStack)
	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	local room = 0
	for bag, slot in JustJunk.Utils.IterateBagSlots() do
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.itemID == itemID and not info.isLocked then
			room = room + math.max(maxStack - (info.stackCount or maxStack), 0)
		end
	end
	return room >= count
end

function JustJunk.ItemEngine.FindLowestValueJunkForLoot(itemLink, lootCount, isQuestLoot)
	if type(itemLink) ~= "string" or type(lootCount) ~= "number" or lootCount < 1 then
		return nil, "invalid loot"
	end

	local lootName, _, lootQuality, _, _, _, _, maxStack, _, _, lootVendorPrice, _, _, bindType = C_Item.GetItemInfo(itemLink)
	if not lootName or not lootVendorPrice or not maxStack then
		return nil, "loot item data unavailable"
	end
	if lootCount > maxStack then
		return nil, "loot requires more than one free slot"
	end

	local lootMarketPrice = 0
	if lootQuality ~= 0 and JustJunk.Utils.IsTradeableBind(bindType) then
		lootMarketPrice = JustJunk.MarketEngine.GetPrice(itemLink, JustJunk.ConfigModule.Get("merchant", "preferredPricingSource"))
	end
	local lootValue = math.max(lootVendorPrice, lootMarketPrice) * lootCount

	if JustJunk.ItemEngine.HasRoomFor(itemLink) or FitsInStacks(itemLink, lootCount, maxStack) then return nil, JustJunk.ItemEngine.FREE_SLOT_REASON end

	local lowest
	if isQuestLoot then
		lowest = FindLowestCandidate(SLOT_DECISION_PROFILES.questLoot)
	else
		lowest = FindLowestCandidate(SLOT_DECISION_PROFILES.loot, lootValue)
	end
	if lowest then
		lowest.lootValue = lootValue
		return lowest, isQuestLoot and "quest loot replacement found" or "lower-value junk found"
	end
	return nil, isQuestLoot and "no safely priced unprotected non-quest item" or "no safely priced lower-value junk"
end

function JustJunk.ItemEngine.FindLowestValueJunkForCleanup(maxCutoff)
	local preferred = JustJunk.ConfigModule.Get("merchant", "preferredPricingSource")
	local totalValue, occupiedSlots = 0, 0
	local candidates = {}

	for bag, slot in JustJunk.Utils.IterateBagSlots() do
		local info = C_Container.GetContainerItemInfo(bag, slot)
		-- A caged pet or a keystone has a link of its own kind and never any item data.
		if info and (info.hyperlink or "item:"):find("item:", 1, true) then
			local itemData = CreateItemData(bag, slot, info, true)
			if not itemData then return nil, nil, "item data is still loading; try again shortly" end
			local value, knownValue = GetDiscardValue(itemData, preferred)
			totalValue = totalValue + value
			occupiedSlots = occupiedSlots + 1
			if knownValue and (itemData.maxStackSize == 1
				or (itemData.quality == 0 and JustJunk.ConfigModule.Get("merchant", "cleanupGreyStacks") == true)) then
				local eligible = EvaluateBagSlotDecision(bag, slot, info, SLOT_DECISION_PROFILES.loot)
				if eligible then candidates[#candidates + 1] = CreateDiscardCandidate(itemData, value) end
			end
		end
	end

	local average = occupiedSlots > 0 and totalValue / occupiedSlots or 0
	local percent = JustJunk.ConfigModule.Get("merchant", "cleanupValuePercent")
	if type(percent) ~= "number" or percent < 1 or percent > 10 then
		return nil, nil, "cleanup threshold must be between 1% and 10%"
	end
	-- Freeze the initial ceiling so deletions cannot raise it during a pass.
	local cutoff = math.min(average * percent / 100, maxCutoff or math.huge)
	local report = { average = average, cutoff = cutoff, percent = percent, count = 0, totalValue = 0 }
	local lowest = nil
	for _, candidate in ipairs(candidates) do
		if candidate.value < cutoff or (candidate.value == 0 and cutoff == 0) then
			report.count = report.count + 1
			report.totalValue = report.totalValue + candidate.value
			if not lowest or candidate.value < lowest.value then lowest = candidate end
		end
	end
	return lowest, report
end

----------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------

function JustJunk.ItemEngine.Initialize()
	-- Invalidate cached lookups on the events that change their answers.
	local invalidationFrame = CreateFrame("Frame")
	invalidationFrame:RegisterEvent("SKILL_LINES_CHANGED")
	invalidationFrame:RegisterEvent("EQUIPMENT_SETS_CHANGED")
	invalidationFrame:RegisterEvent("QUEST_LOG_UPDATE")
	invalidationFrame:RegisterEvent("QUEST_ACCEPTED")
	invalidationFrame:RegisterEvent("QUEST_REMOVED")
	invalidationFrame:RegisterEvent("TRADE_SKILL_SHOW")
	invalidationFrame:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
	invalidationFrame:RegisterEvent("TRADE_SKILL_DATA_SOURCE_CHANGED")
	invalidationFrame:RegisterEvent("NEW_RECIPE_LEARNED")
	invalidationFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
	invalidationFrame:RegisterEvent("BAG_UPDATE_DELAYED")
	-- Who is in the group decides which tradeable drops are held; no bag update follows.
	if JustJunk.IS_FOREVER then invalidationFrame:RegisterEvent("GROUP_ROSTER_UPDATE") end
	local function OnGearScoringChanged()
		if JustJunk.BagMarkers then JustJunk.BagMarkers.UpdateAll() end
	end
	invalidationFrame:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_ENABLED" then
			-- A gear scorer answers nothing during combat and fires no event when it can
			-- again, so markers painted in combat are redone from its real verdicts.
			if JustJunk.ItemEngine.GetGearScoring() then OnGearScoringChanged() end
		elseif event == "BAG_UPDATE_DELAYED" then
			-- Which consumable is best follows the bags.
			bestConsumables = nil
		elseif event == "GROUP_ROSTER_UPDATE" then
			if JustJunk.BagMarkers then JustJunk.BagMarkers.UpdateAll() end
		elseif event == "SKILL_LINES_CHANGED" then
			playerProfessions = nil
		elseif event == "EQUIPMENT_SETS_CHANGED" then
			equipmentSetItemIDs = nil
		elseif event:find("^TRADE_SKILL") or event == "NEW_RECIPE_LEARNED" then
			-- The list updates in bursts while the window fills; scan once it settles.
			JustJunk.Utils.ScheduleOnce("jj_profession_scan", PROFESSION_SCAN_DELAY, ScanProfessionWindow)
		else
			questNeeds = nil
			-- Accepting or abandoning a quest changes what is protected without a
			-- bag update. Repaint markers on the log update that follows it, once
			-- the log holds the change (not on every log update).
			if event ~= "QUEST_LOG_UPDATE" then
				questRepaintPending = true
			elseif questRepaintPending and JustJunk.BagMarkers then
				questRepaintPending = false
				JustJunk.BagMarkers.UpdateAll()
			end
		end
	end)

	if EventRegistry then
		EventRegistry:RegisterCallback("JustGear.GearScoringChanged", OnGearScoringChanged, JustJunk.ItemEngine)
		if JustJunk.IS_FOREVER then
			-- JustQuest scored gear before JustGear took it over; keep its event for older installs.
			EventRegistry:RegisterCallback("JustQuest.GearScoringChanged", OnGearScoringChanged, JustJunk.ItemEngine)
		end
		-- JustPawn changed Pawn's own scores: Retail's Pawn upgrade check and Forever's Pawn-scale
		-- verdicts move with them, while the bags do not.
		EventRegistry:RegisterCallback("JustPawn.ScoresChanged", OnGearScoringChanged, JustJunk.ItemEngine)
	end

	JustJunk.Utils.Debug("Item", "Item engine initialized")
end