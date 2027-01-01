----------------------------------------------------------------------
-- Config_Data.lua - Configuration Tables and Defaults
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.ConfigData = JustJunk.ConfigData or {}

-- WoW Forever runs a vanilla-scale economy (gold is roughly 100x scarcer than
-- retail), so its keep-above thresholds default far lower. WOW_PROJECT_CAMELOT
-- is only defined by that client.
local IS_FOREVER = WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
JustJunk.IS_FOREVER = IS_FOREVER

----------------------------------------------------------------------
-- Selling Categories (UI metadata only; default values live in
-- defaults.profile below, which is the single source of truth)
----------------------------------------------------------------------

JustJunk.ConfigData.CATEGORY_CONFIGS = {
	{
		key = "Gear",
		name = "Gear",
		enableKey = "enableGear",
		qualityKey = "maxGearQuality",
		thresholdKey = "gearKeepAbove",
		desc = IS_FOREVER
			and "Sell confirmed non-upgrades using the shared class/role scorer. Missing or uncertain scores keep gear."
			or "Sell low-value gear (upgrades are protected by JustGear's score, or by item level without it), and armor of a type your class can't use.",
		thresholdDesc = "Keep gear whose AH profit per sale, after the AH cut, vendor price and Auction Logistics costs, is above this.",
	},
	{
		key = "Consumables",
		name = "Consumables",
		enableKey = "enableConsumables",
		qualityKey = "maxConsumableQuality",
		thresholdKey = "consumableItemKeepAbove",
		perItem = true,
		desc = "Sell low-value consumables and related items.",
		thresholdDesc = "Keep consumables whose AH profit per item, after the AH cut, vendor price and Auction Logistics costs (shared over the stack), is above this, and whose slot makes what a full stack (up to 20) would. Ones you have outgrown (required level 10 or more below yours, with a better one of the same type in your bags) need four times as much. Your best food, drink, bandage and potion of each type is always kept, every stack of it" .. (IS_FOREVER and " (Lean Bags lets go of the last few of outgrown food and drink)" or "") .. ". Consumables your price addon has no price for are sold; with no price addon for them, they are kept.",
	},
	{
		key = "TradeGoods",
		name = "Trade Goods",
		enableKey = "enableTradeGoods",
		qualityKey = "maxTradeGoodQuality",
		thresholdKey = "tradeGoodItemKeepAbove",
		perItem = true,
		desc = "Sell low-value trade goods and reagents.",
		thresholdDesc = "Keep trade goods whose AH profit per item, after the AH cut, vendor price and Auction Logistics costs, is above this, and whose slot makes what a full stack (up to 20) would. The costs of a listing, and the slot's worth, are shared over a full stack for materials you can gather or craft (they build back up), and over only the units you carry for others" .. (IS_FOREVER and " and with Lean Bags" or "") .. ". Trade goods your price addon has no price for are sold; with no price addon for them, they are kept.",
	},
	{
		key = "Recipes",
		name = "Recipes",
		enableKey = "enableRecipes",
		qualityKey = "maxRecipeQuality",
		thresholdKey = "recipeKeepAbove",
		desc = "Sell recipes you already know.",
		thresholdDesc = "Keep recipes whose AH profit per sale, after the AH cut, vendor price and Auction Logistics costs, is above this.",
	},
}

----------------------------------------------------------------------
-- Default Configuration Values (single source of truth)
----------------------------------------------------------------------

JustJunk.ConfigData.defaults = {
	profile = {
		enabled = true,
		debugMode = false,
		showBankButton = true,
		bankPullWarband = true,
		minimap = { hide = false },

		merchant = {
			enabled = true,
			preferredPricingSource = "auto",
			sellGreyJunk = true,
			replaceJunkWhenFull = false,
			cleanupValuePercent = 5,
			cleanupGreyStacks = false,
			showDecisionTooltips = true,
			showAuctionValue = IS_FOREVER,
			hideOtherPriceLines = true, -- while showAuctionValue is on
			-- Bag markers: "off", "coin", "coinGlow" or "coinDim".
			sellMarkerStyle = "coin",
			-- Alert on looting something whose auction price, for all of it, is at least this (copper).
			lootAlert = true,
			lootAlertMinimum = IS_FOREVER and 10000 or 10000000, -- 1g / 1,000g
			forceKeepItems = {},
			forceSellItems = {},

			-- Gear item-level protection (single knob): keep gear within this
			-- percent of the equipped slot item, or your average item level when
			-- the slot is empty.
			gearSafetyPercent = 10,

			-- When Pawn is installed and has an active scale, sell gear inside the
			-- safety margin that Pawn says is not an upgrade for anything equipped.
			-- Only takes effect with Pawn present; no effect otherwise. Off unless the
			-- player turns it on: it sells gear at or above the equipped item level.
			usePawnUpgradeCheck = false,

			-- Enchanters keep disenchantable green, blue and epic armor and weapons
			-- (soulbound included) to disenchant rather than sell.
			keepGreensForDisenchanting = true,

			-- Keep crafting materials for your own professions: the reagents of the
			-- recipes in each profession window, learned or not (read when you
			-- open it; on WoW Forever also shipped, see ForeverReagents.lua), plus the
			-- material types that profession crafts with.
			keepCraftingMaterials = true,
			-- Leveling mode: keep only materials that can still lead to a skill point, through
			-- any recipe, learned or not (on Retail, of professions whose window has been read).
			levelingMaterialsOnly = false,
			-- Lean Bags (WoW Forever only): keep only materials worth holding for a recipe near
			-- your skill, and let go of food and drink you have outgrown or hardly have any of.
			leanBags = IS_FOREVER,

			-- Per category: enable, highest quality eligible to sell, and the AH profit
			-- (copper) above which the item is kept. Gear and recipes are judged per
			-- sale; consumables and trade goods per item, so one value suits any stack
			-- size, and the slot must also clear what a full stack of up to 20 would
			-- (SLOT_WORTH_UNITS). Forever values fit what a leveling character actually
			-- posts (Nov and Dec 2026 posting history: gear made either under 1s or over 7s).
			enableGear = true,
			maxGearQuality = 4,
			gearKeepAbove = IS_FOREVER and 300 or 7500000, -- 3s / 750g

			enableConsumables = true,
			maxConsumableQuality = 1,
			consumableItemKeepAbove = IS_FOREVER and 50 or 1000, -- 50c / 10s per item

			enableTradeGoods = true,
			maxTradeGoodQuality = 2,
			tradeGoodItemKeepAbove = IS_FOREVER and 50 or 2500, -- 50c / 25s per item

			enableRecipes = true,
			maxRecipeQuality = 2,
			recipeKeepAbove = IS_FOREVER and 25 or 5000000, -- 25c / 500g

			-- Auction logistics. The keep-above values are compared with the AH
			-- profit per sale after the AH cut, the vendor price given up, and the
			-- play time it takes to get the item sold: the trip to the AH (shared by
			-- everything posted that trip) plus posting, repeated for listings that
			-- don't sell. "travel" walks to the AH, "mail" sends it to an AH alt
			-- (adds postage), "atAH" means you are there anyway (no trip cost).
			ahLogistics = "travel",
			ahTripMinutes = 3,
			ahPostSeconds = 10,
			ahSellThroughPercent = 50,
			-- Used until AH visits have been seen to learn the real number of
			-- postings per trip (stored as ahLearnedItemsPerTrip, no default).
			ahItemsPerTrip = 10,
			-- What an hour of play time is worth. Forever: leveling characters hold
			-- a few to a few dozen silver, so 25s/hour; a listing then costs about
			-- 39c. Retail: 10,000g/hour.
			goldPerHour = IS_FOREVER and 2500 or 100000000, -- 25s / 10,000g
		}
	},
	-- Account-wide, so a profile copy or reset never changes how the panel looks.
	global = {
		showAdvanced = false,
	},
}
