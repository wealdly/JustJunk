----------------------------------------------------------------------
-- Config_Core.lua - Config Glue, Ace Init, and Slash Commands
-- Author: wealdly | Version: 1.0.0
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.ConfigModule = JustJunk.ConfigModule or {}

----------------------------------------------------------------------
-- Local References
----------------------------------------------------------------------

local function GetDefaults()
	local CF = JustJunk.ConfigData or {}
	return CF.defaults or { profile = {} }
end

----------------------------------------------------------------------
-- State Management
----------------------------------------------------------------------

local database = {}
local debugMode = false
local settingListeners = {}
local HandleSlashCommand -- defined below; Initialize() registers it after the file loads

----------------------------------------------------------------------
-- Utilities
----------------------------------------------------------------------

local function Debug(msg)
	if debugMode then
		print("|cff00ccffJJ Config:|r " .. tostring(msg))
	end
end

local function GetLib(libName)
	if not _G.LibStub then return nil end

	local ok, lib = pcall(function()
		return _G.LibStub(libName, true)
	end)

	if ok then
		return lib
	end

	return nil
end

local function ReadProfileValue(profile, module, key)
	if not profile then return nil end

	if module then
		local moduleConfig = profile[module]
		-- Note: don't use `moduleConfig and moduleConfig[key] or nil` here - a
		-- stored `false` would collapse to nil and read back as the default.
		if not moduleConfig then return nil end
		return moduleConfig[key]
	end

	return profile[key]
end

----------------------------------------------------------------------
-- Configuration Management Functions
----------------------------------------------------------------------

function JustJunk.ConfigModule.Get(module, key)
	local profile = database and database.profile
	local value = ReadProfileValue(profile, module, key)
	if value ~= nil then
		return value
	end

	local defaults = GetDefaults()
	local defaultProfile = defaults and defaults.profile or nil
	return ReadProfileValue(defaultProfile, module, key)
end

function JustJunk.ConfigModule.GetAll(module)
	if not database or not database.profile then return {} end
	return database.profile[module] or {}
end

function JustJunk.ConfigModule.Set(module, key, value)
	if not database or not database.profile then return end

	local oldValue = JustJunk.ConfigModule.Get(module, key)
	
	if module then
		database.profile[module] = database.profile[module] or {}
		database.profile[module][key] = value
	else
		database.profile[key] = value
		if key == "debugMode" then
			debugMode = value and true or false
			Debug("Debug mode " .. (value and "enabled" or "disabled"))
		end
	end

	-- Handle special cases
	if not module and key == "enabled" and JustJunk.SetupEvents then
		JustJunk.SetupEvents()
	end

	JustJunk.ConfigModule.Save()

	if oldValue ~= value then
		for _, callback in pairs(settingListeners) do
			pcall(callback, module, key, value, oldValue)
		end
	end
end

function JustJunk.ConfigModule.RegisterSettingListener(listenerKey, callback)
	if not listenerKey or type(callback) ~= "function" then
		return false
	end

	settingListeners[listenerKey] = callback
	return true
end

function JustJunk.ConfigModule.UnregisterSettingListener(listenerKey)
	if not listenerKey then return end
	settingListeners[listenerKey] = nil
end

function JustJunk.ConfigModule.Save()
	if not database or not database.profile then return end
	if not database.RegisterCallback then
		JustJunkDB = database.profile
	end
end

function JustJunk.ConfigModule.Debug(msg)
	Debug(msg)
end

function JustJunk.ConfigModule.IsDebugMode()
	return debugMode
end

----------------------------------------------------------------------
-- UI Options Table Builder
----------------------------------------------------------------------

local function BuildOptionsTable()
	local optionsTable = {
		type = "group",
		name = "JustJunk",
		handler = JustJunk.ConfigModule,
		childGroups = "tab",
		args = {
			showAdvanced = JustJunk.ConfigUI.CreateAdvancedToggle(),
			-- Each builder returns a complete tab group (type/name/order/args).
			-- Selling Rules stays editable when merchant automation is off, so it
			-- can be set up beforehand; bag markers show only while it is on.
			general = JustJunk.ConfigUI.CreateGeneralOptions(),
			selling = JustJunk.ConfigUI.CreateSellingOptions(),
		}
	}
	JustJunk.ConfigUI.ApplyTiers(optionsTable.args)
	
	-- Add profiles tab if database is available
	if JustJunk.db and _G.LibStub then
		local AceDBOptions = GetLib("AceDBOptions-3.0")
		if AceDBOptions then
			optionsTable.args.profiles = AceDBOptions:GetOptionsTable(JustJunk.db)
			optionsTable.args.profiles.order = 99
		end
	end
	
	return optionsTable
end

function JustJunk.ConfigModule.ShowConfig()
	local AceConfigDialog = GetLib("AceConfigDialog-3.0")
	if AceConfigDialog then
		if AceConfigDialog.OpenFrames and AceConfigDialog.OpenFrames["JustJunk"] then
			AceConfigDialog:Close("JustJunk")
		else
			AceConfigDialog:Open("JustJunk")
		end
		return
	end
	
	JustJunk.Utils.Debug("Config", "Options panel not available - use slash commands: /jj help")
end

-- Bag markers were a show/hide switch plus a style; they are now one style
-- setting with "off". Runs on the raw saved tables before defaults fill them in,
-- so every saved profile converts once.
local function MigrateMarkerSetting(profile)
	local merchant = type(profile) == "table" and profile.merchant
	if type(merchant) ~= "table" or merchant.showSellMarkers == nil then return end
	if merchant.showSellMarkers == false then
		merchant.sellMarkerStyle = "off"
	end
	merchant.showSellMarkers = nil
end

-- Consumable and trade good keep-above values were profit per stack; they are now
-- per item under new keys. A per-stack value can't be converted (stack sizes
-- differ), so it is dropped and the per-item default applies.
local function DropPerStackThresholds(profile)
	local merchant = type(profile) == "table" and profile.merchant
	if type(merchant) ~= "table" then return end
	merchant.consumableKeepAbove = nil
	merchant.tradeGoodKeepAbove = nil
end

local function MigrateProfile(profile)
	MigrateMarkerSetting(profile)
	DropPerStackThresholds(profile)
end

local function MigrateSavedVariables(saved)
	if type(saved) ~= "table" then return end
	if type(saved.profiles) == "table" then
		for _, profile in pairs(saved.profiles) do MigrateProfile(profile) end
	else
		MigrateProfile(saved)
	end
end

function JustJunk.ConfigModule.Initialize()
	-- Try to setup AceDB
	local AceDB = GetLib("AceDB-3.0")
	
	local defaults = GetDefaults()
	MigrateSavedVariables(JustJunkDB)
	if AceDB then
		database = AceDB:New("JustJunkDB", defaults, true)
		JustJunk.db = database
	else
		if not JustJunkDB then JustJunkDB = {} end
		database = { profile = JustJunkDB, global = {} }
		JustJunk.Utils.TableMerge(database.profile, defaults.profile)
		JustJunk.db = database
	end
	
	debugMode = database.profile.debugMode or false
	Debug("Configuration initialized with debug mode: " .. tostring(debugMode))
	
	-- Setup AceConfig if available
	if _G.LibStub then
		local AceConfigRegistry = GetLib("AceConfigRegistry-3.0")
		local AceConfigDialog = GetLib("AceConfigDialog-3.0")
		if AceConfigRegistry and AceConfigDialog then
			local options = BuildOptionsTable()
			AceConfigRegistry:RegisterOptionsTable("JustJunk", options)
			AceConfigDialog:AddToBlizOptions("JustJunk", "JustJunk")
		end
	end
	
	-- Register slash command
	SLASH_JUSTJUNK1 = "/jj"
	SLASH_JUSTJUNK2 = "/justjunk"
	SlashCmdList["JUSTJUNK"] = HandleSlashCommand
	
	Debug("Config module initialized")
end

----------------------------------------------------------------------
-- Slash Command Handler
----------------------------------------------------------------------

local PrintSlash = JustJunk.Utils.Print

local function OnOff(v)
	return v and "|cff00ff00ON|r" or "|cffff6666OFF|r"
end

local function ShowStatus()
	local enabledStatus = OnOff(JustJunk.ConfigModule.Get(nil, "enabled"))
	local merchantStatus = OnOff(JustJunk.ConfigModule.Get("merchant", "enabled"))
	local debugStatus = OnOff(JustJunk.ConfigModule.Get(nil, "debugMode"))

	PrintSlash("Status")
	print("  Enabled: " .. enabledStatus)
	print("  Merchant: " .. merchantStatus)
	print("  Debug: " .. debugStatus)

	local status = JustJunk.MarketEngine and JustJunk.MarketEngine.GetSourceStatus()
	if status then
		print("  Market Sources: " .. status.activeCount .. " available")
		for _, sourceID in ipairs({"tsm", "auctionator", "oribos", "oneforall", "mastercraft", "bootybaybroker"}) do
			local sourceInfo = status.sources and status.sources[sourceID]
			if sourceInfo then
				print("    " .. sourceInfo.name .. ": " .. (sourceInfo.available and "Available" or "Unavailable"))
			end
		end
	end

	if JustJunk.IS_FOREVER then
		local available = JustJunk.ItemEngine and JustJunk.ItemEngine.GetGearScoring()
		print("  Gear scoring: " .. (available and "class/role stats" or "unavailable: needs JustGear (non-grey gear kept)"))
	elseif rawget(_G, "PawnIsInitialized") then
		local on = JustJunk.ConfigModule.Get("merchant", "usePawnUpgradeCheck") == true
		print("  Pawn: detected (sell non-upgrades " .. OnOff(on) .. ")")
	else
		print("  Pawn: not detected")
	end
end

local function ParseQueryAsItemLink(query)
	if not query or query == "" then return nil end

	if query:find("|Hitem:") then
		return query
	end

	local itemID = tonumber(query)
	if itemID then
		local itemLink = C_Item.GetItemLinkByID(itemID)
		if itemLink then return itemLink end
		return "item:" .. itemID
	end

	return query
end

local function ParseQueryAsItemID(query)
	if not query or query == "" then return nil end

	local itemID = tonumber(query)
	if itemID then return itemID end

	local linkID = tonumber(query:match("item:(%d+)"))
	if linkID then return linkID end

	local itemLink = ParseQueryAsItemLink(query)
	if not itemLink then return nil end

	return JustJunk.Utils.GetItemIDFromLink(itemLink)
end

local function CloneBoolMap(source)
	local out = {}
	for id, enabled in pairs(source or {}) do
		out[id] = enabled
	end
	return out
end

local function SetManualOverride(mode, query)
	if mode ~= "keep" and mode ~= "junk" and mode ~= "clear" then
		PrintSlash("Unknown override action: " .. tostring(mode))
		return false
	end
	if issecretvalue and issecretvalue(query) then
		PrintSlash("The item is not readable; no override changed.")
		return false
	end
	if type(query) ~= "string" and type(query) ~= "number" then
		PrintSlash("Usage: /jj " .. mode .. " <itemLink|itemID>")
		return false
	end
	local itemID = ParseQueryAsItemID(query)
	if not itemID or itemID <= 0 or itemID == math.huge or itemID ~= math.floor(itemID) then
		PrintSlash("Usage: /jj " .. mode .. " <itemLink|itemID>")
		return false
	end

	local merchantConfig = JustJunk.ConfigModule.GetAll("merchant")
	local keepItems = CloneBoolMap(merchantConfig.forceKeepItems)
	local sellItems = CloneBoolMap(merchantConfig.forceSellItems)

	if mode == "keep" then
		keepItems[itemID] = true
		sellItems[itemID] = nil
		PrintSlash("Manual keep set for itemID " .. itemID)
	elseif mode == "junk" then
		sellItems[itemID] = true
		keepItems[itemID] = nil
		PrintSlash("Manual vendor set for itemID " .. itemID)
	elseif mode == "clear" then
		keepItems[itemID] = nil
		sellItems[itemID] = nil
		PrintSlash("Manual override cleared for itemID " .. itemID)
	end

	JustJunk.ConfigModule.Set("merchant", "forceKeepItems", keepItems)
	JustJunk.ConfigModule.Set("merchant", "forceSellItems", sellItems)
	local registry = GetLib("AceConfigRegistry-3.0")
	if registry and registry.NotifyChange then registry:NotifyChange("JustJunk") end
	return true
end
JustJunk.ConfigModule.SetItemOverride = SetManualOverride

local function ShowOverrides()
	local merchantConfig = JustJunk.ConfigModule.GetAll("merchant")
	local keepCount = JustJunk.Utils.CountKeys(merchantConfig.forceKeepItems)
	local sellCount = JustJunk.Utils.CountKeys(merchantConfig.forceSellItems)

	PrintSlash("Manual Overrides")
	print("  Keep list: " .. keepCount .. " item(s)")
	print("  Vendor list: " .. sellCount .. " item(s)")
	if keepCount == 0 and sellCount == 0 then
		print("  No overrides set")
	end
end

local function InspectPricing(arg)
	if not arg or arg == "" then
		PrintSlash("Usage: /jj inspect pricing <itemLink|itemID>")
		return
	end

	local itemLink = ParseQueryAsItemLink(arg)
	if not itemLink then
		PrintSlash("Unable to resolve item input: " .. tostring(arg))
		return
	end

	local sourceOrder = {
		{ id = "tsm", name = "TSM", check = "CheckTSM", price = "GetTSMPrice" },
		{ id = "auctionator", name = "Auctionator", check = "CheckAuctionator", price = "GetAuctionatorPrice" },
		{ id = "oribos", name = "Oribos Exchange", check = "CheckOribos", price = "GetOribosPrice" },
		{ id = "oneforall", name = "OneForAll", check = "CheckOneForAll", price = "GetOneForAllPrice" },
		{ id = "mastercraft", name = "Mastercraft", check = "CheckMastercraft", price = "GetMastercraftPrice" },
		{ id = "bootybaybroker", name = "BootyBayBroker", check = "CheckBootyBayBroker", price = "GetBootyBayBrokerPrice" },
	}

	PrintSlash("Pricing inspect for " .. tostring(itemLink))
	for _, source in ipairs(sourceOrder) do
		local checkFunc = JustJunk.MarketEngine and JustJunk.MarketEngine[source.check]
		local priceFunc = JustJunk.MarketEngine and JustJunk.MarketEngine[source.price]
		local available = checkFunc and checkFunc() or false
		local price, note = 0, nil
		if available and priceFunc then
			price, note = priceFunc(itemLink)
			price = price or 0
		end
		local state = available and "available" or "unavailable"
		if note then state = state .. ", " .. note end
		print(string.format("  %s: %s (%s)", source.name, price > 0 and JustJunk.Utils.FormatMoney(price) or "No data", state))
	end

	local finalPrice, finalSource = JustJunk.MarketEngine.GetPrice(itemLink)
	print(string.format("  Final: %s (%s)", finalPrice > 0 and JustJunk.Utils.FormatMoney(finalPrice) or "No data", finalSource or "none"))
	local state, why = JustJunk.MarketEngine.GetValueState(itemLink)
	print(string.format("  AH value: %s (%s)", state or "nothing to update", tostring(why)))
end

local function InspectMarkers()
	if not JustJunk.BagMarkers or not JustJunk.BagMarkers.GetDebugSnapshot then
		PrintSlash("Marker inspector unavailable")
		return
	end

	local snapshot = JustJunk.BagMarkers.GetDebugSnapshot()
	if not snapshot then
		PrintSlash("Marker inspector returned no data")
		return
	end

	PrintSlash("Marker inspect")
	print("  Markers enabled: " .. tostring(snapshot.markersEnabled))
	print("  Marker style: " .. tostring(snapshot.markerStyle))
	print("  Merchant open: " .. tostring(snapshot.merchantOpen))
	print("  Visible bag buttons: " .. tostring(snapshot.visibleButtons))
	print("  Resolved bag/slot buttons: " .. tostring(snapshot.resolvedButtons))
	print("  Visible sell-candidate buttons: " .. tostring(snapshot.shouldSellButtons))
	print("  Total sellable bag slots: " .. tostring(snapshot.totalSellableSlots))
end

local function ShowSlashHelp()
	PrintSlash("Commands")
	print("  /jj - Open options panel")
	print("  /jj toggle - Enable/disable addon")
	print("  /jj debug - Toggle debug mode")
	print("  /jj keep <itemLink|itemID> - Always keep item")
	print("  /jj junk <itemLink|itemID> - Always vendor item")
	print("  /jj clear <itemLink|itemID> - Remove manual override")
	print("  /jj overrides - Show override list counts")
	print("  /jj bank - Pull sellable junk from the bank into your bags")
	print("  /jj cleanup - Review and destroy very low-value junk, one click per stack")
	print("  /jj status - Show settings and price source status")
	print("  /jj inspect pricing <itemLink|itemID> - Show per-source pricing diagnostics")
	print("  /jj inspect markers - Show marker settings/mapping diagnostics")
	print("  /jj help - Show this help")
end

function HandleSlashCommand(msg)
	local input = msg and msg:match("^%s*(.-)%s*$") or ""
	if input == "" then
		JustJunk.ConfigModule.ShowConfig()
		return
	end

	local command, arg = input:match("^(%S+)%s*(.-)%s*$")
	if not command then return end
	command = command:lower()
	if arg == "" then arg = nil end

	if command == "toggle" then
		local enabled = not JustJunk.ConfigModule.Get(nil, "enabled")
		JustJunk.ConfigModule.Set(nil, "enabled", enabled)
		PrintSlash(enabled and "|cff00ff00Enabled|r" or "|cffff6666Disabled|r")

	elseif command == "debug" then
		local debugEnabled = not JustJunk.ConfigModule.Get(nil, "debugMode")
		JustJunk.ConfigModule.Set(nil, "debugMode", debugEnabled)
		PrintSlash("Debug mode: " .. (debugEnabled and "ON" or "OFF"))

	elseif command == "config" or command == "options" then
		JustJunk.ConfigModule.ShowConfig()

	elseif command == "status" then
		ShowStatus()

	elseif command == "keep" then
		SetManualOverride("keep", arg)

	elseif command == "junk" or command == "sell" then
		SetManualOverride("junk", arg)

	elseif command == "clear" then
		SetManualOverride("clear", arg)

	elseif command == "overrides" then
		ShowOverrides()

	elseif command == "bank" then
		if JustJunk.BankEngine and JustJunk.BankEngine.ScanAndPull then
			JustJunk.BankEngine.ScanAndPull()
		end

	elseif command == "cleanup" then
		JustJunk.StartJunkCleanup()

	elseif command == "inspect" then
		if not arg then
			PrintSlash("Usage: /jj inspect <topic>")
			PrintSlash("Topics: pricing <itemLink|itemID>, markers")
			return
		end

		local topic, topicArg = arg:match("^(%S+)%s*(.-)%s*$")
		topic = topic and topic:lower() or nil
		if topicArg == "" then topicArg = nil end

		if topic == "pricing" then
			InspectPricing(topicArg)
		elseif topic == "markers" then
			InspectMarkers()
		else
			PrintSlash("Unknown inspect topic: '" .. tostring(topic) .. "'")
			PrintSlash("Topics: pricing <itemLink|itemID>, markers")
		end

	elseif command == "help" then
		ShowSlashHelp()

	else
		PrintSlash("Unknown command. Type '/jj help' for available commands.")
	end
end