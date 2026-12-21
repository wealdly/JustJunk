----------------------------------------------------------------------
-- Config_Data.lua - Configuration Tables and Defaults
-- Author: wealdly | Version: 1.0.0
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
	selling = {
		{
			key = "Gear",
			name = "Gear",
			enableKey = "enableGear",
			qualityKey = "maxGearQuality",
			thresholdKey = "gearKeepAbove",
			desc = IS_FOREVER
				and "Sell confirmed non-upgrades using the shared class/role scorer. Missing or uncertain scores keep gear."
				or "Sell low-value gear (protected by item level), and armor of a type your class can't use.",
			thresholdDesc = "Keep gear whose AH profit per sale, after the AH cut, vendor price and Auction Logistics costs, is above this.",
		},
		{
			key = "Consumables",
			name = "Consumables",
			enableKey = "enableConsumables",
			qualityKey = "maxConsumableQuality",
			thresholdKey = "consumableKeepAbove",
			perStack = true,
			desc = "Sell low-value consumables and related items.",
			thresholdDesc = "Keep consumables whose stack AH profit, after the AH cut, vendor price and Auction Logistics costs, is above this. Ones you have outgrown (required level 10 or more below yours, with a better one of the same type in your bags) need four times as much. Your best food, drink, bandage and potion of each type is always kept, one stack of it; extra stacks need four times as much too. Consumables your price addon has no price for are sold; with no price addon for them, they are kept.",
		},
		{
			key = "TradeGoods",
			name = "Trade Goods",
			enableKey = "enableTradeGoods",
			qualityKey = "maxTradeGoodQuality",
			thresholdKey = "tradeGoodKeepAbove",
			perStack = true,
			desc = "Sell low-value trade goods and reagents.",
			thresholdDesc = "Keep trade goods whose AH profit, after the AH cut, vendor price and Auction Logistics costs, is above this. Materials you can gather or craft count as a full stack (they build back up); others count only the units you carry. Trade goods your price addon has no price for are sold; with no price addon for them, they are kept.",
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
			-- Bag markers: "off", "coin", "coinGlow" or "coinDim".
			sellMarkerStyle = "coin",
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
			-- open it), plus the material types that profession crafts with.
			keepCraftingMaterials = true,
			-- Leveling mode: of professions whose window has been read, keep only
			-- materials a recipe (learned or not) can still give skill for.
			levelingMaterialsOnly = false,

			-- Per category: enable, highest quality eligible to sell, and the
			-- AH profit above which the item is kept (in copper; see Auction
			-- logistics below). Forever values are tuned to what a leveling
			-- character actually posts (Nov 2026 posting history): belts, shirts
			-- and bracers clearing 25-75c after the AH cut and vendor price, fish,
			-- meat and cloth stacks clearing 75c-1s. With a listing costing about
			-- 39c of time (25s/hour below), these keep those and vendor the pieces
			-- that clear only a few copper.
			enableGear = true,
			maxGearQuality = 4,
			gearKeepAbove = IS_FOREVER and 20 or 7500000, -- 20c / 750g

			enableConsumables = true,
			maxConsumableQuality = 1,
			consumableKeepAbove = IS_FOREVER and 25 or 200000, -- 25c / 20g

			enableTradeGoods = true,
			maxTradeGoodQuality = 2,
			tradeGoodKeepAbove = IS_FOREVER and 25 or 500000, -- 25c / 50g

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
