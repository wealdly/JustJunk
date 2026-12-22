----------------------------------------------------------------------
-- Config_UI.lua - Option Builders and UI Sections
-- Author: wealdly | Version: 1.0.0
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.ConfigUI = JustJunk.ConfigUI or {}

----------------------------------------------------------------------
-- Local References
----------------------------------------------------------------------

local CF = JustJunk.ConfigData or {}
local CATEGORY_CONFIGS = CF.CATEGORY_CONFIGS or {}

-- Direct config access helpers
local function Get(module, key)
	return JustJunk.ConfigModule.Get(module, key)
end

local function Set(module, key)
	return function(info, value)
		JustJunk.ConfigModule.Set(module, key, value)
	end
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
-- Shared by the generated category groups and the bespoke Gear group.
local function CategoryArgs(config)
	return {
		[config.enableKey] = {
			type = "toggle",
			name = "Enable",
			desc = config.desc,
			order = 1,
			get = function() return Get("merchant", config.enableKey) end,
			set = Set("merchant", config.enableKey),
		},
		[config.qualityKey] = {
			type = "select",
			name = "Max Quality",
			desc = "Highest quality allowed for selling.",
			order = 2,
			values = CreateQualityValues(),
			get = function() return Get("merchant", config.qualityKey) end,
			set = Set("merchant", config.qualityKey),
		},
		[config.thresholdKey] = config.perItem
			-- A price per item is a small sum: Forever up to 5s by default, Retail in silver steps.
			and GoldRange(config.thresholdKey, "Keep if AH Profit per Item Above (Gold)", config.thresholdDesc,
				3, 1000, JustJunk.IS_FOREVER and 0.05 or 10, (not JustJunk.IS_FOREVER) and 0.01 or nil)
			or GoldRange(config.thresholdKey, "Keep if AH Profit Above (Gold)",
				config.thresholdDesc, 3, 10000, JustJunk.IS_FOREVER and 0.5 or nil),
	}
end

-- One inline group per category, skipping Gear (built bespoke with its
-- protection controls). Ordered after the Gear group.
local function GenerateCategoryOptions(configs)
	local args = {}
	local order = 30

	for _, config in ipairs(configs) do
		if config.key ~= "Gear" then
			args[config.key:lower()] = {
				type = "group",
				name = config.name or config.key,
				inline = true,
				order = order,
				args = CategoryArgs(config),
			}
			order = order + 1
		end
	end

	return args
end

-- Gear merges its sell knobs with the item-level / Pawn / disenchanting
-- protections so the whole "how do I handle gear" story lives in one box.
local function CreateGearOptions(config)
	local args = CategoryArgs(config)

	args.gearSafetyPercent = {
		type = "range",
		name = "Gear Safety Margin (%)",
		desc = "Keep gear within this percent of the item level you have equipped in that slot (or your average item level when the slot is empty).",
		min = 0, max = 30, step = 1,
		order = 4,
		hidden = JustJunk.IS_FOREVER,
		get = function() return Get("merchant", "gearSafetyPercent") end,
		set = Set("merchant", "gearSafetyPercent"),
	}
	args.usePawnUpgradeCheck = {
		type = "toggle",
		name = "Sell Non-upgrades (Pawn)",
		desc = "When Pawn is installed with an active scale, also sell gear inside the item-level safety margin that Pawn says is not an upgrade for anything you have equipped, even at a higher item level. Gear worth more than your keep-above threshold on the auction house is still protected. Off by default. Has no effect without Pawn. (Armor of a type your class can't use is sold regardless of this setting.)",
		width = "full",
		order = 5,
		hidden = JustJunk.IS_FOREVER,
		disabled = function() return not rawget(_G, "PawnIsInitialized") end,
		get = function() return Get("merchant", "usePawnUpgradeCheck") == true end,
		set = Set("merchant", "usePawnUpgradeCheck"),
	}
	args.foreverScoring = {
		type = "description",
		name = "Gear uses the shared class/role stat score, not item level. Set your role in the gear advisor. "
			.. "Any positive gain is kept, even below the advisor's prompt threshold. "
			.. "Without a scoring provider, or for unknown stats/effects, non-grey gear is kept. "
			.. "Confirmed non-upgrades still pass auction, alt, trade-window and manual-keep protections.",
		order = 4,
		hidden = not JustJunk.IS_FOREVER,
	}
	args.keepGreensForDisenchanting = {
		type = "toggle",
		name = "Keep Greens for Disenchanting",
		desc = "If you are an enchanter, keep disenchantable green, blue and epic armor and weapons (soulbound included) instead of selling them. The tooltip shows when disenchanting one can still raise your Enchanting skill; otherwise it is kept for its materials. Shirts, tabards and enchanter-made wands don't disenchant and are judged normally. On by default.",
		width = "full",
		order = 8,
		get = function() return Get("merchant", "keepGreensForDisenchanting") ~= false end,
		set = Set("merchant", "keepGreensForDisenchanting"),
	}

	return {
		type = "group",
		name = config.name or "Gear",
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
					enabled = {
						type = "toggle",
						name = "Enable JustJunk",
						desc = "Enable or disable the entire addon.",
						order = 1,
						get = function() return Get(nil, "enabled") end,
						set = Set(nil, "enabled"),
					},
					merchantEnabled = {
						type = "toggle",
						name = "Merchant Automation",
						desc = "Sell and repair automatically when opening a merchant.",
						order = 2,
						get = function() return Get("merchant", "enabled") end,
						set = Set("merchant", "enabled"),
					},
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
					showBankButton = {
						type = "toggle",
						name = "Bank Cleanup Button",
						desc = "Show a 'Pull Junk' button while your bank is open. It moves sell-worthy items out of your bank and warband bank into your bags, ready to vendor. Drag the button to reposition it.",
						order = 2,
						get = function() return Get(nil, "showBankButton") ~= false end,
						set = Set(nil, "showBankButton"),
					},
					bankPullWarband = {
						type = "toggle",
						name = "Include Warband Bank",
						desc = "When you use Pull Junk, also clean the warband (account) bank, not just this character's bank. Gear and containers there are always left alone; only trade goods, consumables, and grey junk are pulled. Turn this off if you keep another character's crafting materials or storage in the warband bank. On by default.",
						order = 3,
						hidden = JustJunk.IS_FOREVER, -- WoW Forever has no warband bank
						disabled = function() return Get(nil, "showBankButton") == false end,
						get = function() return Get(nil, "bankPullWarband") ~= false end,
						set = Set(nil, "bankPullWarband"),
					},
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
					showDecisionTooltips = {
						type = "toggle", name = "Item Decision Tooltips", order = 6,
						desc = "Show whether JustJunk sells a bag item, and why. No line means it keeps the item.",
						get = function() return Get("merchant", "showDecisionTooltips") ~= false end,
						set = Set("merchant", "showDecisionTooltips"),
					},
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
		return {
			type = "range", name = name, desc = desc, order = order,
			min = min, max = max, step = step,
			get = function() return Get("merchant", key) end,
			set = Set("merchant", key),
		}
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
			ahLogistics = {
				type = "select",
				name = "Getting Items to the AH",
				desc = "Travel: you go to the auction house yourself. Mail: you mail items to an alt who posts them (adds postage). Already There: you are at the auction house anyway, so only posting time counts.",
				order = 1,
				values = {
					travel = "Travel to the AH",
					mail = "Mail to an AH Alt",
					atAH = "Already There",
				},
				get = function() return Get("merchant", "ahLogistics") end,
				set = Set("merchant", "ahLogistics"),
			},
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
	sellingArgs.keepCraftingMaterials = {
		type = "toggle",
		name = "Keep Materials for My Professions",
		desc = "Keep crafting materials your professions use. Open each profession window once so JustJunk learns the reagents of every recipe it lists, learned or not, since a recipe you can still learn will level the profession too. It also keeps the material types each profession crafts with (cloth for Tailoring and, on WoW Forever, First Aid, raw meat and fish for Cooking, herbs for Alchemy, and so on), which covers professions whose window you have not opened yet. Cooking materials (raw meat and fish) are kept even before you learn it, since every character can, and so is cloth for First Aid on WoW Forever. On by default.",
		width = "full",
		order = 2.2,
		get = function() return Get("merchant", "keepCraftingMaterials") ~= false end,
		set = Set("merchant", "keepCraftingMaterials"),
	}
	args.levelingMaterialsOnly = {
		type = "toggle",
		name = "Leveling Mode: Only Materials That Give Skill",
		desc = "Keep only materials a recipe can still give you skill points for, learned or not, judged against your current skill. Recipes that have turned grey stop counting as you level. Needs each profession window opened once; until then, and for Cooking (and First Aid on WoW Forever) before you learn them, the material types are kept as usual. Off by default.",
		width = "full",
		order = 4.5,
		disabled = function() return Get("merchant", "keepCraftingMaterials") == false end,
		get = function() return Get("merchant", "levelingMaterialsOnly") == true end,
		set = Set("merchant", "levelingMaterialsOnly"),
	}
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
	local gearConfig
	for _, config in ipairs(CATEGORY_CONFIGS.selling or {}) do
		if config.key == "Gear" then
			gearConfig = config
			break
		end
	end

	local args = {
		behavior = {
			type = "group",
			name = "Selling",
			inline = true,
			order = 1,
			args = {
				preferredPricingSource = {
					type = "select",
					name = "Preferred Pricing Source",
					desc = "Price lookup order used for sell decisions. The chosen source is asked first, then the others. A price more than 7 days old gives way to the first newer one in that order.",
					order = 1,
					values = {
						["auto"] = "Auto (Recommended)",
						["tsm"] = "TSM (TradeSkillMaster)",
						["auctionator"] = "Auctionator",
						["oribos"] = "Oribos Exchange",
						["oneforall"] = "OneForAll (gear scan)",
						["mastercraft"] = "Mastercraft",
						["bootybaybroker"] = "BootyBayBroker",
					},
					get = function() return Get("merchant", "preferredPricingSource") end,
					set = Set("merchant", "preferredPricingSource"),
				},
				sellGreyJunk = {
					type = "toggle",
					name = "Auto-sell Grey Junk",
					desc = "Automatically sell all Poor (grey) quality items when visiting a merchant. On by default.",
					order = 2,
					get = function() return Get("merchant", "sellGreyJunk") ~= false end,
					set = Set("merchant", "sellGreyJunk"),
				},
				replaceJunkWhenFull = {
					type = "toggle",
					name = "Make Room for Valuable Loot",
					desc = "When looting stalls with full bags, offer to destroy the cheapest eligible junk stack in a general-purpose bag for more valuable remaining loot, then retry that loot once the slot is free. Quest loot takes priority and can replace the cheapest non-quest item even if it is not junk or is worth more. If no loot is available to inspect, offer to make room and retry manually. Uses the higher of vendor value and configured market price, multiplied by quantity. Grey and bound items use vendor value only; unpriced tradeable non-grey items are kept. Requires confirmation. Keep lists, protected bags, equipment sets, quests, refund and group-trade windows remain protected. Off by default.",
					width = "full",
					order = 3,
					get = function() return Get("merchant", "replaceJunkWhenFull") == true end,
					set = Set("merchant", "replaceJunkWhenFull"),
				},
				cleanupJunk = {
					type = "execute",
					name = "Clean Up Low-value Junk",
					desc = "Review non-stackable junk below the cleanup percentage of the average occupied bag-slot value, plus zero-value grey trash. Optionally include grey stacks. Shows the entire stack and remaining total before deletion; one confirmation per stack. The initial cutoff cannot increase during a pass. Never deletes automatically. Also available with /jj cleanup.",
					width = "full",
					order = 4,
					disabled = function() return Get(nil, "enabled") ~= true end,
					func = function() JustJunk.StartJunkCleanup() end,
				},
				cleanupValuePercent = {
					type = "range",
					name = "Cleanup Value Cutoff (%)",
					desc = "Eligible junk must be worth less than this percentage of the average occupied bag-slot value; zero-value grey trash is also eligible. 5% is conservative; 10% is more aggressive.",
					min = 1, max = 10, step = 1,
					order = 5,
					get = function() return Get("merchant", "cleanupValuePercent") end,
					set = Set("merchant", "cleanupValuePercent"),
				},
				cleanupGreyStacks = {
					type = "toggle",
					name = "Include Grey Stacks in Cleanup",
					desc = "Include stackable grey junk, valued by the entire stack. Off by default.",
					order = 6,
					get = function() return Get("merchant", "cleanupGreyStacks") == true end,
					set = Set("merchant", "cleanupGreyStacks"),
				},
			},
		},
		overrides = CreateOverrideOptions(),
		logistics = CreateLogisticsOptions(),
	}

	if gearConfig then
		args.gear = CreateGearOptions(gearConfig)
		-- Gear's on/off switch joins the Selling box, so simple mode shows one box.
		local enable = args.gear.args[gearConfig.enableKey]
		args.gear.args[gearConfig.enableKey] = nil
		enable.name = "Enable Gear"
		enable.order = 2.1
		args.behavior.args[gearConfig.enableKey] = enable
	end

	-- Consumables / Trade Goods / Recipes
	local categoryOptions = GenerateCategoryOptions(CATEGORY_CONFIGS.selling)
	for key, value in pairs(categoryOptions) do
		args[key] = value
	end
	if args.tradegoods then
		AddMaterialOptions(args.tradegoods.args, args.behavior.args)
	end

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
-- value changes. Headers and notes follow the controls beside them. Profiles is
-- untiered. Paths are option keys from the tab down.
local BASIC = {}
for _, path in ipairs({
	"general.main.enabled", "general.main.merchantEnabled",
	"general.interface.minimapButton", "general.interface.sellMarkerStyle",
	"general.interface.showDecisionTooltips",
	"selling.behavior.sellGreyJunk", "selling.behavior.replaceJunkWhenFull", "selling.behavior.cleanupJunk",
	"selling.behavior.enableGear", "selling.behavior.keepCraftingMaterials",
}) do
	BASIC[path] = true
end

local UNTIERED_TABS = { profiles = true }

function JustJunk.ConfigUI.ShowingAdvanced()
	local global = JustJunk.db and JustJunk.db.global
	return global ~= nil and global.showAdvanced == true
end

-- Headers and notes follow the controls beside them, unless named in BASIC.
local function IsFollower(node, path)
	if node.type == "header" then return true end
	return node.type == "description" and not BASIC[path]
end

local function SortedKeys(args)
	local keys = {}
	for k, v in pairs(args) do
		if type(v) == "table" then keys[#keys + 1] = k end
	end
	table.sort(keys, function(a, b)
		local oa, ob = args[a].order, args[b].order
		oa = type(oa) == "number" and oa or 100
		ob = type(ob) == "number" and ob or 100
		if oa ~= ob then return oa < ob end
		return tostring(a) < tostring(b)
	end)
	return keys
end

local function HideUnlessAdvanced(node)
	local own = node.hidden
	node.hidden = function(info, ...)
		if not JustJunk.ConfigUI.ShowingAdvanced() then return true end
		if type(own) == "function" then return own(info, ...) end
		return own
	end
end

local function AllHidden(controls, info, ...)
	for _, c in ipairs(controls) do
		local h = c.hidden
		if type(h) == "function" then h = h(info, ...) end
		if not h then return false end
	end
	return true
end

-- A basic box or note can still be left with nothing to show when the client
-- hides every basic control it holds by the controls' own rules. With the switch
-- off it then hides too, instead of showing an empty box or a stray line. A note
-- with its own hidden rule already decides for itself.
local function HideWhenEmpty(node, controls)
	if #controls == 0 then return end
	local own = node.hidden
	if node.type ~= "group" and own ~= nil then return end
	node.hidden = function(info, ...)
		if not JustJunk.ConfigUI.ShowingAdvanced() and AllHidden(controls, info, ...) then return true end
		if type(own) == "function" then return own(info, ...) end
		return own
	end
end

-- Marks every node under args basic or not and wraps the hidden of each that is
-- not. Returns whether any control under args is basic, and those basic controls.
local function Tier(args, prefix)
	local keys = SortedKeys(args)
	local basic, owned = {}, {}
	local anyBasic = false
	local pageControls = {}
	-- Controls and groups first: their tier is their own.
	for _, k in ipairs(keys) do
		local node = args[k]
		if node.type == "group" then
			basic[k], owned[k] = Tier(node.args or {}, prefix .. k .. ".")
		elseif not IsFollower(node, prefix .. k) then
			basic[k] = BASIC[prefix .. k] == true
			owned[k] = basic[k] and { node } or {}
		end
		if basic[k] then anyBasic = true end
	end
	for _, k in ipairs(keys) do
		for _, c in ipairs(owned[k] or {}) do pageControls[#pageControls + 1] = c end
	end
	-- Headers and notes follow their segment (header to header); a segment with
	-- no controls follows the whole page.
	local i = 1
	while i <= #keys do
		local j, segmentBasic, hasControl = i, false, false
		local segmentControls = {}
		repeat
			local k = keys[j]
			if basic[k] ~= nil then
				hasControl = true
				if basic[k] then segmentBasic = true end
				for _, c in ipairs(owned[k]) do segmentControls[#segmentControls + 1] = c end
			end
			j = j + 1
		until j > #keys or args[keys[j]].type == "header"
		if not hasControl then segmentBasic, segmentControls = anyBasic, pageControls end
		for n = i, j - 1 do
			local k = keys[n]
			if basic[k] == nil then
				basic[k] = segmentBasic
				HideWhenEmpty(args[k], segmentControls)
			end
		end
		i = j
	end
	for _, k in ipairs(keys) do
		local node = args[k]
		if not basic[k] then
			HideUnlessAdvanced(node)
		elseif node.type == "group" then
			HideWhenEmpty(node, owned[k])
		end
	end
	return anyBasic, pageControls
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
		if not UNTIERED_TABS[tab] and type(node) == "table" and node.args then
			if not Tier(node.args, tab .. ".") then HideUnlessAdvanced(node) end
		end
	end
end
