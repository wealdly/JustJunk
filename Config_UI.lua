----------------------------------------------------------------------
-- Config_UI.lua - Option Builders and UI Sections
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.ConfigUI = JustJunk.ConfigUI or {}

----------------------------------------------------------------------
-- Local References
----------------------------------------------------------------------

local CATEGORY_CONFIGS = JustJunk.ConfigData.CATEGORY_CONFIGS

-- Direct config access helpers
local function Get(module, key)
	return JustJunk.ConfigModule.Get(module, key)
end

local function Set(module, key)
	return function(info, value)
		JustJunk.ConfigModule.Set(module, key, value)
	end
end

-- Makes widget read and write one setting.
local function Bind(module, key, widget)
	widget.get = function() return Get(module, key) end
	widget.set = Set(module, key)
	return widget
end

----------------------------------------------------------------------
-- Shared Widget Builders
----------------------------------------------------------------------

local function CreateQualityValues()
	local values = {}
	for i = 0, 6 do
		values[i] = JustJunk.QUALITY_NAMES and JustJunk.QUALITY_NAMES[i + 1] or ("Quality " .. i)
	end
	return values
end

-- Money sliders: Forever shows silver in 5c steps, since a few copper of profit
-- matters on its gold scale; Retail shows whole gold. Values are stored in copper.
local MONEY_UNIT = JustJunk.IS_FOREVER and 100 or 10000
local MONEY_UNIT_NAME = JustJunk.IS_FOREVER and "Silver" or "Gold"
local MONEY_STEP = JustJunk.IS_FOREVER and 0.05 or 1

-- A money slider over a merchant setting stored in copper. max and softMax are
-- given in gold; "Gold" in the name becomes the unit shown.
local function GoldRange(key, name, desc, order, max, softMax, step)
	local scale = 10000 / MONEY_UNIT
	step = step or MONEY_STEP
	return {
		type = "range", name = (name:gsub("Gold", MONEY_UNIT_NAME)), desc = desc, order = order,
		min = 0, max = max * scale, softMax = softMax and softMax * scale, step = step,
		get = function()
			local stepCopper = MONEY_UNIT * step
			return math.floor((Get("merchant", key) or 0) / stepCopper + 0.5) * stepCopper / MONEY_UNIT
		end,
		set = function(info, value)
			JustJunk.ConfigModule.Set("merchant", key, math.floor(value * MONEY_UNIT + 0.5))
		end,
	}
end

-- The three per-category sell knobs (enable / quality cap / keep-above).
-- Shared by every category box.
local function CategoryArgs(config)
	return {
		[config.enableKey] = Bind("merchant", config.enableKey, {
			type = "toggle",
			name = "Enable",
			desc = config.desc,
			order = 1,
		}),
		[config.qualityKey] = Bind("merchant", config.qualityKey, {
			type = "select",
			name = "Max Quality",
			desc = "Highest quality allowed for selling.",
			order = 2,
			values = CreateQualityValues(),
		}),
		[config.thresholdKey] = config.perItem
			-- A price per item is a small sum: Forever up to 5s by default, Retail in silver steps.
			and GoldRange(config.thresholdKey, "Keep Above (Gold Each)", config.thresholdDesc,
				3, 1000, JustJunk.IS_FOREVER and 0.05 or 10, (not JustJunk.IS_FOREVER) and 0.01 or nil)
			or GoldRange(config.thresholdKey, "Keep Above (Gold)",
				config.thresholdDesc, 3, 10000, JustJunk.IS_FOREVER and 0.5 or nil),
	}
end

-- Gear merges its sell knobs with the item-level / Pawn / disenchanting
-- protections so the whole "how do I handle gear" story lives in one box.
local function CreateGearOptions(config)
	local args = CategoryArgs(config)

	args.gearSafetyPercent = Bind("merchant", "gearSafetyPercent", {
		type = "range",
		name = "Gear Safety Margin (%)",
		desc = "Keep gear within this percent of the item level you have equipped in that slot (or your average item level when the slot is empty). When JustGear scores your gear, its verdict decides instead; this applies only when it has none.",
		min = 0, max = 30, step = 1,
		order = 4,
		hidden = JustJunk.IS_FOREVER,
	})
	args.usePawnUpgradeCheck = Bind("merchant", "usePawnUpgradeCheck", {
		type = "toggle",
		name = "Sell Non-upgrades (Pawn)",
		desc = "When Pawn is installed with an active scale, also sell gear inside the item-level safety margin that Pawn says is not an upgrade for anything you have equipped, even at a higher item level. Gear worth more than your keep-above threshold on the auction house is still protected. Off by default. Has no effect without Pawn. When JustGear scores your gear, its verdict decides instead; this applies only when it has none. (Armor of a type your class can't use is sold regardless of this setting.)",
		width = "full",
		order = 5,
		hidden = JustJunk.IS_FOREVER,
		disabled = function() return not rawget(_G, "PawnIsInitialized") end,
	})
	args.foreverScoring = {
		type = "description",
		name = "Gear uses the shared class/role stat score, not item level. Set your role in the gear advisor. "
			.. "Any positive gain is kept, even below the advisor's prompt threshold. "
			.. "Without a scoring provider, or for unknown stats/effects, non-grey gear your class can use is kept, "
			.. "except armor you can't wear yet when no provider is loaded. "
			.. "Confirmed non-upgrades still pass auction, alt, trade-window and manual-keep protections.",
		order = 4,
		hidden = not JustJunk.IS_FOREVER,
	}
	args.keepGreensForDisenchanting = Bind("merchant", "keepGreensForDisenchanting", {
		type = "toggle",
		name = "Keep Greens for Disenchanting",
		desc = "If you are an enchanter, keep disenchantable green, blue and epic armor and weapons (soulbound included) instead of selling them. "
			.. (JustJunk.IS_FOREVER and "The tooltip shows when disenchanting one can still raise your Enchanting skill; otherwise it is kept for its materials. " or "")
			.. "Shirts, tabards and enchanter-made wands don't disenchant and are judged normally. On by default.",
		width = "full",
		order = 8,
	})

	return {
		type = "group",
		name = config.name,
		inline = true,
		order = 20,
		args = args,
	}
end

local function CountOverrides(key)
	return JustJunk.Utils.CountKeys(JustJunk.ConfigModule.Get("merchant", key))
end

local function CreateOverrideOptions()
	local selectedKeep, selectedVendor
	local function OverrideValues(key)
		local values = {}
		for id, enabled in pairs(JustJunk.ConfigModule.Get("merchant", key) or {}) do
			if enabled then
				local ok, name = pcall(C_Item.GetItemInfo, id)
				if not ok then JustJunk.Utils.Debug("Config", "Could not load override item: " .. tostring(name)) end
				if not ok or (issecretvalue and issecretvalue(name)) or type(name) ~= "string" then
					name = "Item"
				end
				values[id] = name .. " (" .. tostring(id) .. ")"
			end
		end
		return values
	end
	return {
		type = "group",
		name = "Manual Overrides",
		inline = true,
		order = 90,
		args = {
			summary = {
				type = "description",
				order = 1,
				fontSize = "medium",
				name = function()
					return string.format(
						"Always keep: |cffffcc00%d|r item(s)\nAlways vendor: |cffffcc00%d|r item(s)\n\n" ..
						"|cff888888Add or remove individual items with /jj keep, /jj junk, /jj clear <item link or ID>.|r",
						CountOverrides("forceKeepItems"), CountOverrides("forceSellItems"))
				end,
			},
			clearKeep = {
				type = "execute",
				name = "Clear Keep List",
				desc = "Remove every item from the always-keep list.",
				order = 2,
				confirm = true,
				disabled = function() return CountOverrides("forceKeepItems") == 0 end,
				func = function() JustJunk.ConfigModule.Set("merchant", "forceKeepItems", {}) end,
			},
			clearSell = {
				type = "execute",
				name = "Clear Vendor List",
				desc = "Remove every item from the always-vendor list.",
				order = 3,
				confirm = true,
				disabled = function() return CountOverrides("forceSellItems") == 0 end,
				func = function() JustJunk.ConfigModule.Set("merchant", "forceSellItems", {}) end,
			},
			keepItems = {
				type = "select", name = "Always Keep Items", order = 4, width = "double",
				values = function() return OverrideValues("forceKeepItems") end,
				get = function()
					if not (Get("merchant", "forceKeepItems") or {})[selectedKeep] then selectedKeep = nil end
					return selectedKeep
				end,
				set = function(_, id) selectedKeep = id end,
			},
			removeKeep = {
				type = "execute", name = "Remove Selected Keep", order = 5,
				disabled = function()
					return not selectedKeep or not (Get("merchant", "forceKeepItems") or {})[selectedKeep]
				end,
				func = function()
					if JustJunk.ConfigModule.SetItemOverride("clear", tostring(selectedKeep)) then selectedKeep = nil end
				end,
			},
			vendorItems = {
				type = "select", name = "Always Vendor Items", order = 6, width = "double",
				values = function() return OverrideValues("forceSellItems") end,
				get = function()
					if not (Get("merchant", "forceSellItems") or {})[selectedVendor] then selectedVendor = nil end
					return selectedVendor
				end,
				set = function(_, id) selectedVendor = id end,
			},
			removeVendor = {
				type = "execute", name = "Remove Selected Vendor", order = 7,
				disabled = function()
					return not selectedVendor or not (Get("merchant", "forceSellItems") or {})[selectedVendor]
				end,
				func = function()
					if JustJunk.ConfigModule.SetItemOverride("clear", tostring(selectedVendor)) then selectedVendor = nil end
				end,
			},
		},
	}
end

----------------------------------------------------------------------
-- Tab: General (switches + where the UI shows up)
----------------------------------------------------------------------

function JustJunk.ConfigUI.CreateGeneralOptions()
	return {
		type = "group",
		name = "General",
		order = 1,
		args = {
			main = {
				type = "group",
				name = "Main Controls",
				inline = true,
				order = 1,
				args = {
					enabled = Bind(nil, "enabled", {
						type = "toggle",
						name = "Enable JustJunk",
						desc = "Enable or disable the entire addon.",
						order = 1,
					}),
					merchantEnabled = Bind("merchant", "enabled", {
						type = "toggle",
						name = "Merchant Automation",
						desc = "Sell and repair automatically when opening a merchant.",
						order = 2,
					}),
				},
			},
			interface = {
				type = "group",
				name = "Interface",
				inline = true,
				order = 2,
				args = {
					minimapButton = {
						type = "toggle",
						name = "Minimap Button",
						desc = "Show the JustJunk minimap button. Click it at the bank to pull junk into your bags. Works with any bag addon.",
						order = 1,
						get = function()
							local m = JustJunk.db and JustJunk.db.profile and JustJunk.db.profile.minimap
							return not (m and m.hide)
						end,
						set = function(_, value)
							local m = JustJunk.db and JustJunk.db.profile and JustJunk.db.profile.minimap
							if m then m.hide = not value end
							local dbicon = _G.LibStub and _G.LibStub("LibDBIcon-1.0", true)
							if dbicon then
								if value then dbicon:Show("JustJunk") else dbicon:Hide("JustJunk") end
							end
						end,
					},
					showBankButton = Bind(nil, "showBankButton", {
						type = "toggle",
						name = "Bank Cleanup Button",
						desc = "Show a 'Pull Junk' button while your bank is open. It moves sell-worthy items out of "
							.. (JustJunk.IS_FOREVER and "your bank" or "your bank and warband bank")
							.. " into your bags, ready to vendor. Drag the button to reposition it.",
						order = 2,
					}),
					bankPullWarband = Bind(nil, "bankPullWarband", {
						type = "toggle",
						name = "Include Warband Bank",
						desc = "When you use Pull Junk, also clean the warband (account) bank, not just this character's bank. Gear and containers there are always left alone; only trade goods, consumables, and grey junk are pulled. Turn this off if you keep another character's crafting materials or storage in the warband bank. On by default.",
						order = 3,
						hidden = JustJunk.IS_FOREVER, -- WoW Forever has no warband bank
					}),
					sellMarkerStyle = {
						type = "select",
						name = "Bag Markers",
						desc = "Overlay on bag items that JustJunk would sell. Shown while Merchant Automation is on.",
						order = 5,
						values = {
							off = "Don't Show",
							coin = "Coin",
							coinGlow = "Coin + Glow",
							coinDim = "Coin + Dim",
						},
						get = function()
							local style = Get("merchant", "sellMarkerStyle")
							if style == "off" or style == "coinGlow" or style == "coinDim" then
								return style
							end
							return "coin"
						end,
						set = Set("merchant", "sellMarkerStyle"),
					},
					showDecisionTooltips = Bind("merchant", "showDecisionTooltips", {
						type = "toggle", name = "Item Decision Tooltips", order = 6,
						desc = "Show what to do with a bag item, and why: Vendor (JustJunk sells it), Auction, Disenchant, Open or Keep.",
					}),
					showAuctionValue = Bind("merchant", "showAuctionValue", {
						type = "toggle", name = "Auction Value in Tooltips", order = 7,
						desc = "End that line with the vendor price / auction price of the whole stack, on any item, in place of the game's Sell Price. The higher price is white. A price alone is the vendor's; a dash means vendors don't buy it; a question mark means the auction price is over a week old.",
					}),
					hideOtherPriceLines = Bind("merchant", "hideOtherPriceLines", {
						type = "toggle", name = "Hide Other Price Lines", order = 8,
						desc = "With Auction Value in Tooltips on, leave out the lines of other addons that say the same: Oribos Exchange's prices and Caerdon Wardrobe's Sell and Auction rows. Their own settings come back when you log out or turn this off, and a line you turn on again yourself stays.",
					}),
				},
			},
			lootAlert = {
				type = "group",
				name = "Loot Alert",
				inline = true,
				order = 3,
				args = {
					lootAlert = Bind("merchant", "lootAlert", {
						type = "toggle", name = "Alert on Valuable Loot", order = 1,
						desc = "When you loot something with a high auction value, show it on screen with its price, play a sound and post it in your chat. Never for grey or bound items, or when the auction price is missing or known to be more than " .. JustJunk.MarketEngine.OLD_PRICE_DAYS .. " days old.",
					}),
					lootAlertMinimum = GoldRange("lootAlertMinimum", "Alert From (Gold)",
						"Alert when the auction price of everything you got of the item is at least this much.",
						2, 100000, JustJunk.IS_FOREVER and 20 or 50000, 1),
				},
			},
		},
	}
end

----------------------------------------------------------------------
-- Tab: Selling Rules (what gets sold, and what is protected)
----------------------------------------------------------------------

-- What it costs to get an item sold on the AH; the keep-above values are
-- compared with the AH profit left after these costs.
local function CreateLogisticsOptions()
	local function NumberRange(key, name, desc, order, min, max, step)
		return Bind("merchant", key, {
			type = "range", name = name, desc = desc, order = order,
			min = min, max = max, step = step,
		})
	end

	return {
		type = "group",
		name = "Auction Logistics",
		inline = true,
		order = 10,
		args = {
			intro = {
				type = "description",
				order = 0,
				name = string.format("Keep-above values are compared with the AH profit per sale: the price after the %d%% AH cut, minus the vendor price you give up, minus the play time (and postage) it takes to get the item sold. Listings that don't sell cost another posting.", JustJunk.MarketEngine.AH_CUT * 100),
			},
			ahLogistics = Bind("merchant", "ahLogistics", {
				type = "select",
				name = "Getting Items to the AH",
				desc = "Travel: you go to the auction house yourself. Mail: you mail items to an alt who posts them (adds postage). Already There: you are at the auction house anyway, so only posting time counts.",
				order = 1,
				values = {
					travel = "Travel to the AH",
					mail = "Mail to an AH Alt",
					atAH = "Already There",
				},
			}),
			goldPerHour = GoldRange("goldPerHour", "Your Time (Gold per Hour)",
				"What an hour of your play time is worth. Higher values vendor more of the cheaper AH items.",
				2, 1000000, JustJunk.IS_FOREVER and 5 or 50000),
			ahTripMinutes = NumberRange("ahTripMinutes", "Trip Time (Minutes)",
				"Time for one trip to the auction house, or to switch to your AH alt and back. Shared by every item posted on that trip.",
				3, 0, 30, 0.5),
			ahPostSeconds = NumberRange("ahPostSeconds", "Posting Time (Seconds)",
				"Time to post one listing.", 4, 0, 120, 1),
			ahSellThroughPercent = NumberRange("ahSellThroughPercent", "Sell-through (%)",
				"Share of listings that sell. Unsold listings come back and need posting again.", 5, 20, 100, 5),
			ahItemsPerTrip = NumberRange("ahItemsPerTrip", "Items per Trip",
				"How many listings a typical AH trip carries. Replaced by a learned value once you post on the auction house.",
				6, 1, 100, 1),
			costSummary = {
				type = "description",
				order = 7,
				width = "full",
				name = function()
					local learned = Get("merchant", "ahLearnedItemsPerTrip")
					return string.format("Cost to sell one item on the AH: %s. Items per trip: %s.",
						JustJunk.Utils.FormatMoney(math.floor(JustJunk.MarketEngine.GetSaleCost())),
						learned and string.format("%.1f (learned)", learned) or "not learned yet")
				end,
			},
			resetLearned = {
				type = "execute",
				name = "Forget Learned Trip Size",
				order = 8,
				disabled = function() return Get("merchant", "ahLearnedItemsPerTrip") == nil end,
				func = function() JustJunk.ConfigModule.Set("merchant", "ahLearnedItemsPerTrip", nil) end,
			},
		},
	}
end

-- Trade Goods extras: keep your professions' materials, chosen per character.
-- The main switch sits in the Selling box with the other basics.
local function AddMaterialOptions(args, sellingArgs)
	sellingArgs.keepCraftingMaterials = Bind("merchant", "keepCraftingMaterials", {
		type = "toggle",
		name = "Keep Materials for My Professions",
		desc = "Keep crafting materials your professions use: the reagents of every recipe, learned or not, since a recipe you can still learn will level the profession too. On WoW Forever JustJunk knows them from the start; on Retail, open each profession window once so it learns them. It also keeps the material types each profession crafts with (cloth for Tailoring and, on WoW Forever, First Aid, raw meat and fish for Cooking, herbs for Alchemy, and so on), which covers professions whose window you have not opened yet. Cooking materials (raw meat and fish) are kept even before you learn it, since every character can, and so is cloth for First Aid on WoW Forever. Lean Bags (WoW Forever) keeps only part of all these; its description says which. On by default.",
		width = "full",
		order = 2.2,
	})
	args.levelingMaterialsOnly = Bind("merchant", "levelingMaterialsOnly", {
		type = "toggle",
		name = "Leveling Mode: Only Materials That Give Skill",
		desc = "Keep only materials that can still give you skill points, through any recipe, learned or not, or through what is made from them (ore for bars, hides for cured hides). Recipes that have turned grey stop counting as you level. Cooking materials (and First Aid's on WoW Forever) are kept as usual until you learn it. On Retail each profession window must be opened once; until then its materials are kept as usual. Off by default.",
		width = "full",
		order = 4.5,
		disabled = function()
			return Get("merchant", "keepCraftingMaterials") == false or (JustJunk.IS_FOREVER and Get("merchant", "leanBags") == true)
		end,
	})
	if JustJunk.IS_FOREVER then
		sellingArgs.leanBags = Bind("merchant", "leanBags", {
			type = "toggle",
			name = "Lean Bags",
			desc = "Sell more of what you are unlikely to use soon. Crafting materials are kept only for recipes that still give skill, now or within about 75 points (90 for Cooking), directly or through what is made from them. Cheap supplies that vendors sell (vials, thread, dyes, spices) are not kept, and neither is a material only one or two such recipes use, until you have enough for 5 crafts, counting your bank. Both stay while your bags hold everything for one of those recipes. Buff food is kept only when it is your best for its stat, and food and drink 10 or more levels below you is not kept once fewer than 10 are left, unless it is the best you carry. Plain food goes once you carry 10 of a higher level, cooked food included. What is no longer kept still stays when it is worth auctioning, by the number you carry. Materials for quests you have not accepted, and for your other characters, can be sold. On by default.",
			width = "full",
			order = 2.3,
		})
	end
	args.materialProfessions = {
		type = "multiselect",
		name = "Keep Materials For (This Character)",
		desc = "Untick a profession this character won't level, so its materials are judged on price like anything else. Set per character.",
		width = "full",
		order = 5,
		disabled = function() return Get("merchant", "keepCraftingMaterials") == false end,
		values = function() return JustJunk.ItemEngine.GetMaterialProfessions() end,
		get = function(info, skillLine) return JustJunk.ItemEngine.IsMaterialProfessionKept(skillLine) end,
		set = function(info, skillLine, keep) JustJunk.ItemEngine.SetMaterialProfessionKept(skillLine, keep) end,
	}
end

function JustJunk.ConfigUI.CreateSellingOptions()
	local priceSources = { auto = "Auto (Recommended)" }
	for _, config in ipairs(JustJunk.MarketEngine.SOURCES) do
		priceSources[config.id] = config.label or config.name
	end

	local args = {
		behavior = {
			type = "group",
			name = "Selling",
			inline = true,
			order = 1,
			args = {
				preferredPricingSource = Bind("merchant", "preferredPricingSource", {
					type = "select",
					name = "Preferred Pricing Source",
					desc = "Price lookup order used for sell decisions. The chosen source is asked first, then the others. A price more than 7 days old gives way to the first newer one in that order.",
					order = 1,
					values = priceSources,
				}),
				sellGreyJunk = Bind("merchant", "sellGreyJunk", {
					type = "toggle",
					name = "Auto-sell Grey Junk",
					desc = "Automatically sell all Poor (grey) quality items when visiting a merchant. On by default.",
					order = 2,
				}),
				replaceJunkWhenFull = Bind("merchant", "replaceJunkWhenFull", {
					type = "toggle",
					name = "Make Room for Valuable Loot",
					desc = "When looting stalls with full bags, offer to destroy the cheapest eligible junk stack in a general-purpose bag for more valuable remaining loot, then retry that loot once the slot is free. Quest loot takes priority and can replace the cheapest non-quest item even if it is not junk or is worth more. If no loot is available to inspect, offer to make room and retry manually. Uses the higher of vendor value and configured market price, multiplied by quantity. Grey and bound items use vendor value only; unpriced tradeable non-grey items are kept. Requires confirmation. Keep lists, protected bags, equipment sets, quests, refund and group-trade windows remain protected. Off by default.",
					width = "full",
					order = 3,
				}),
				cleanupJunk = {
					type = "execute",
					name = "Clean Up Low-value Junk",
					desc = "Review non-stackable junk below the cleanup percentage of the average occupied bag-slot value, plus zero-value grey trash. Optionally include grey stacks. Shows the entire stack and remaining total before deletion; one confirmation per stack. The initial cutoff cannot increase during a pass. Never deletes automatically. Also available with /jj cleanup.",
					width = "full",
					order = 4,
					disabled = function() return Get(nil, "enabled") ~= true end,
					func = function() JustJunk.StartJunkCleanup() end,
				},
				cleanupValuePercent = Bind("merchant", "cleanupValuePercent", {
					type = "range",
					name = "Cleanup Value Cutoff (%)",
					desc = "Eligible junk must be worth less than this percentage of the average occupied bag-slot value; zero-value grey trash is also eligible. 5% is conservative; 10% is more aggressive.",
					min = 1, max = 10, step = 1,
					order = 5,
				}),
				cleanupGreyStacks = Bind("merchant", "cleanupGreyStacks", {
					type = "toggle",
					name = "Include Grey Stacks in Cleanup",
					desc = "Include stackable grey junk, valued by the entire stack. Off by default.",
					order = 6,
				}),
			},
		},
		overrides = CreateOverrideOptions(),
		logistics = CreateLogisticsOptions(),
	}

	local order = 30
	for _, config in ipairs(CATEGORY_CONFIGS) do
		if config.key == "Gear" then
			args.gear = CreateGearOptions(config)
			-- Gear's on/off switch joins the Selling box, so simple mode shows one box.
			local enable = args.gear.args[config.enableKey]
			args.gear.args[config.enableKey] = nil
			enable.name = "Enable Gear"
			enable.order = 2.1
			args.behavior.args[config.enableKey] = enable
		else
			args[config.key:lower()] = {
				type = "group",
				name = config.name,
				inline = true,
				order = order,
				args = CategoryArgs(config),
			}
			order = order + 1
		end
	end
	AddMaterialOptions(args.tradegoods.args, args.behavior.args)

	return {
		type = "group",
		name = "Selling Rules",
		order = 2,
		args = args,
	}
end

----------------------------------------------------------------------
-- Basic and advanced settings
----------------------------------------------------------------------

-- With Show Advanced Settings off (account-wide, off by default) only the
-- controls named in BASIC show; every other control, a new one included, is
-- advanced until it is listed here. Tiers only hide: nothing moves and no saved
-- value changes. Profiles is added after the tiers are applied, so it always shows.
-- Paths are option keys from the tab down.
local BASIC = {}
for _, path in ipairs({
	"general.main.enabled", "general.main.merchantEnabled",
	"general.interface.minimapButton", "general.interface.sellMarkerStyle",
	"general.interface.showDecisionTooltips", "general.interface.showAuctionValue", "general.interface.hideOtherPriceLines",
	"selling.behavior.sellGreyJunk", "selling.behavior.replaceJunkWhenFull", "selling.behavior.cleanupJunk",
	"selling.behavior.enableGear", "selling.behavior.keepCraftingMaterials",
	"selling.behavior.leanBags",
	"general.lootAlert.lootAlert", "general.lootAlert.lootAlertMinimum",
}) do
	BASIC[path] = true
end

function JustJunk.ConfigUI.ShowingAdvanced()
	local global = JustJunk.db and JustJunk.db.global
	return global ~= nil and global.showAdvanced == true
end

local function HideUnlessAdvanced(node)
	local own = node.hidden
	node.hidden = function() return own or not JustJunk.ConfigUI.ShowingAdvanced() end
end

-- Hides what BASIC does not name; a box stays while it holds a basic control.
-- Returns whether anything under args is basic.
local function Tier(args, prefix)
	local anyBasic = false
	for key, node in pairs(args) do
		local path = prefix .. key
		local basic = BASIC[path] == true
		if node.type == "group" then basic = Tier(node.args, path .. ".") end
		if basic then anyBasic = true else HideUnlessAdvanced(node) end
	end
	return anyBasic
end

-- Show Advanced Settings changes the panel, not JustJunk, so Config_Core puts it at the
-- root, which Ace draws above the tabs. Saved for the whole account, not the profile, so a
-- profile copy or reset never changes how the panel looks.
function JustJunk.ConfigUI.CreateAdvancedToggle()
	return {
		type = "toggle",
		name = "Show Advanced Settings",
		desc = "Show every setting, including fine tuning. Settings you have changed keep working either way. Applies to your whole account.",
		width = "full",
		order = 0,
		get = function() return JustJunk.ConfigUI.ShowingAdvanced() end,
		set = function(_, value)
			if not (JustJunk.db and JustJunk.db.global) then return end
			JustJunk.db.global.showAdvanced = value == true
			local registry = _G.LibStub and _G.LibStub("AceConfigRegistry-3.0", true)
			if registry then registry:NotifyChange("JustJunk") end
		end,
	}
end

function JustJunk.ConfigUI.ApplyTiers(tabs)
	for tab, node in pairs(tabs) do
		if node.type == "group" then Tier(node.args, tab .. ".") end
	end
end
