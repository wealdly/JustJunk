----------------------------------------------------------------------
-- Utils.lua - Shared Utilities and Constants
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.Utils = {}

local activeTimers = {}
local C_Container = C_Container
local ItemLocation = ItemLocation
local NewTimer = C_Timer and C_Timer.NewTimer

-- Essential constants
local COPPER_PER_GOLD = 10000
local COPPER_PER_SILVER = 100

----------------------------------------------------------------------
-- Constants
----------------------------------------------------------------------

-- Item classes
JustJunk.ITEM_CLASS = {
	CONSUMABLE = Enum.ItemClass.Consumable or 0,
	CONTAINER = Enum.ItemClass.Container or 1,
	WEAPON = Enum.ItemClass.Weapon or 2,
	GEM = Enum.ItemClass.Gem or 3,
	ARMOR = Enum.ItemClass.Armor or 4,
	REAGENT = Enum.ItemClass.Reagent or 5,
	TRADEGOOD = Enum.ItemClass.Tradegoods or 7,
	ITEM_ENHANCEMENT = Enum.ItemClass.ItemEnhancement or 8,
	RECIPE = Enum.ItemClass.Recipe or 9,
	QUESTITEM = Enum.ItemClass.Questitem or 12,
	KEY = Enum.ItemClass.Key or 13,
	MISCELLANEOUS = Enum.ItemClass.Miscellaneous or 15,
	BATTLEPET = Enum.ItemClass.Battlepet or 17,
	HOUSING = Enum.ItemClass.Housing or 20
}

-- Bind types (Enum.ItemBind)
JustJunk.BIND_TYPE = {
	NONE = 0,
	PICKUP = 1,
	EQUIP = 2,
	USE = 3,
	QUEST = 4,
	ACCOUNT = 7,
	WARBAND = 8,
	WARBAND_UNTIL_EQUIPPED = 9
}

-- Inventory slots
JustJunk.INVENTORY_SLOTS = {
	HEAD = 1, NECK = 2, SHOULDER = 3, BODY = 4, CHEST = 5, WAIST = 6,
	LEGS = 7, FEET = 8, WRIST = 9, HAND = 10, FINGER1 = 11, FINGER2 = 12,
	TRINKET1 = 13, TRINKET2 = 14, BACK = 15, MAINHAND = 16, OFFHAND = 17, RANGED = 18
}

-- Quality names
JustJunk.QUALITY_NAMES = {"Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary", "Artifact"}

-- Bag constants
JustJunk.BAG_CONSTANTS = {
	BACKPACK = 0,
	MAX_BAGS = (rawget(_G, "NUM_TOTAL_EQUIPPED_BAG_SLOTS") or 5),
	EXCLUDE_JUNK_SELL_FLAG = (Enum and Enum.BagSlotFlags and Enum.BagSlotFlags.ExcludeJunkSell) or 64
}

----------------------------------------------------------------------
-- Debug and Messaging System
----------------------------------------------------------------------

function JustJunk.Utils.Debug(module, msg)
	if JustJunk.ConfigModule and JustJunk.ConfigModule.IsDebugMode() then
		print("|cff00ccffJJ " .. (module or "Core") .. ":|r " .. tostring(msg))
	end
end

-- Single source of truth for the addon's chat prefix/colour.
function JustJunk.Utils.Print(msg)
	print("|cff00ccffJustJunk:|r " .. tostring(msg))
end

function JustJunk.Utils.SafeCall(func, ...)
	if not func then return nil end
	local success, result = pcall(func, ...)
	if not success then
		JustJunk.Utils.Debug("Error", "SafeCall failed: " .. tostring(result))
		return nil
	end
	return result
end

----------------------------------------------------------------------
-- Gold and Currency
----------------------------------------------------------------------

function JustJunk.Utils.FormatMoney(copper)
	if not copper or copper == 0 then return "0c" end
	local gold = math.floor(copper / COPPER_PER_GOLD)
	local silver = math.floor((copper % COPPER_PER_GOLD) / COPPER_PER_SILVER)
	local copperRem = copper % COPPER_PER_SILVER
	
	if gold > 0 then
		return string.format("%dg %ds %dc", gold, silver, copperRem)
	elseif silver > 0 then
		return string.format("%ds %dc", silver, copperRem)
	else
		return string.format("%dc", copperRem)
	end
end

----------------------------------------------------------------------
-- Item Utilities
----------------------------------------------------------------------

function JustJunk.Utils.GetItemIDFromLink(itemLink)
	return itemLink and tonumber(itemLink:match("item:(%d+)"))
end

function JustJunk.Utils.GetQualityName(qualityIndex)
	return JustJunk.QUALITY_NAMES[(qualityIndex or 0) + 1] or "Unknown"
end

-- How many slots a bag item has, or nil when that can't be read. Only its tooltip says it
-- ("16 Slot Bag"), in the words of the game's own template, whose order differs by language and
-- which may hold a plural choice ("|4one:many;").
local bagSizes = {}
local function ReadBagSize(itemLink)
	local pattern = CONTAINER_SLOTS:gsub("|4.-;", "%%s"):gsub("[%^%(%)%.%[%]%*%+%-%?]", "%%%0")
		:gsub("%%%d*%$?d", "(%%d+)"):gsub("%%%d*%$?s", ".+")
	for _, line in ipairs(C_TooltipInfo.GetHyperlink(itemLink).lines) do
		local size = type(line.leftText) == "string" and line.leftText:match("^" .. pattern .. "$")
		if size then return tonumber(size) end
	end
end

function JustJunk.Utils.GetBagSize(itemLink)
	if not bagSizes[itemLink] then
		bagSizes[itemLink] = JustJunk.Utils.SafeCall(ReadBagSize, itemLink)
	end
	return bagSizes[itemLink]
end

function JustJunk.Utils.CreateItemLocation(bag, slot)
	local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
	return location and location:IsValid() and location or nil
end

function JustJunk.Utils.TableMerge(target, defaults)
	if type(target) ~= "table" or type(defaults) ~= "table" then
		return target
	end

	for key, value in pairs(defaults) do
		if type(value) == "table" then
			if type(target[key]) ~= "table" then
				target[key] = {}
			end
			JustJunk.Utils.TableMerge(target[key], value)
		elseif target[key] == nil then
			target[key] = value
		end
	end

	return target
end

function JustJunk.Utils.CountKeys(t)
	if type(t) ~= "table" then return 0 end
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

----------------------------------------------------------------------
-- Bag Utilities
----------------------------------------------------------------------

function JustJunk.Utils.GetAllBagIDs()
	local ids = {}
	for bagID = JustJunk.BAG_CONSTANTS.BACKPACK, JustJunk.BAG_CONSTANTS.MAX_BAGS do
		local slots = C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bagID)
		if slots and slots > 0 then
			table.insert(ids, bagID)
		end
	end
	return #ids > 0 and ids or {JustJunk.BAG_CONSTANTS.BACKPACK}
end

function JustJunk.Utils.IsBagProtected(bagID)
	-- The backpack's "exclude from Sell Junk" is a setting of its own, not a bag flag.
	if bagID == JustJunk.BAG_CONSTANTS.BACKPACK and C_Container and C_Container.GetBackpackSellJunkDisabled then
		local success, isDisabled = pcall(C_Container.GetBackpackSellJunkDisabled)
		return not success or isDisabled == true
	end
	if C_Container and C_Container.GetBagSlotFlag then
		local success, isProtected = pcall(C_Container.GetBagSlotFlag, bagID, JustJunk.BAG_CONSTANTS.EXCLUDE_JUNK_SELL_FLAG)
		return not success or isProtected == true
	end
	return false
end

function JustJunk.Utils.IterateBagSlots()
	local bagIDs = JustJunk.Utils.GetAllBagIDs()
	local bagIndex, slot = 1, 0
	return function()
		while bagIDs[bagIndex] do
			slot = slot + 1
			if slot <= (C_Container.GetContainerNumSlots(bagIDs[bagIndex]) or 0) then
				return bagIDs[bagIndex], slot
			end
			bagIndex, slot = bagIndex + 1, 0
		end
	end
end

-- Whether an item of this bind type can be sold on the auction house until it binds.
function JustJunk.Utils.IsTradeableBind(bindType)
	return bindType == JustJunk.BIND_TYPE.NONE or bindType == JustJunk.BIND_TYPE.EQUIP
		or bindType == JustJunk.BIND_TYPE.USE
end

-- Whether the bags hold everything a recipe takes: its reagent and count pairs start at `first`
-- in `row`. Not the bank, which is no help at a vendor. An unknown count is enough, so nothing
-- is let go on it, and so is the judged stack itself, which may be loot or in the bank.
function JustJunk.Utils.HoldsReagents(row, first, itemData)
	for i = first, #row, 2 do
		local itemID, amount = row[i], row[i + 1]
		if itemID ~= itemData.itemID or (itemData.stackCount or 1) < amount then
			local ok, owned = pcall(C_Item.GetItemCount, itemID)
			if ok and type(owned) == "number" and owned < amount then return false end
		end
	end
	return true
end

----------------------------------------------------------------------
-- Game State Functions
----------------------------------------------------------------------

function JustJunk.Utils.ShouldAutomate()
	return not (IsShiftKeyDown() or IsControlKeyDown() or IsAltKeyDown())
end

function JustJunk.Utils.IsSafeForAutomation()
	return not UnitIsDeadOrGhost("player") and not InCombatLockdown()
end

----------------------------------------------------------------------
-- Simple Scheduler
----------------------------------------------------------------------

function JustJunk.Utils.ScheduleOnce(key, delay, fn, ...)
	if not fn then return end
	if not NewTimer then return end

	if key and activeTimers[key] then
		activeTimers[key]:Cancel()
		activeTimers[key] = nil
	end

	local args = {...}
	local timer
	timer = NewTimer(delay or 0, function()
		if key and activeTimers[key] == timer then
			activeTimers[key] = nil
		end

		local ok, err = pcall(fn, unpack(args))
		if not ok then
			JustJunk.Utils.Debug("Timer", "Error: " .. tostring(err))
		end
	end)

	if key then
		activeTimers[key] = timer
	end
end