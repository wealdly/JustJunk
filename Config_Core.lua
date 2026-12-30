----------------------------------------------------------------------
-- Config_Core.lua - Config Glue, Ace Init, and Slash Commands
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

-- What profession windows and its pet taught about each character: facts, so not part of a profile.
local LEARNED_KEYS = { craftReagents = true, craftProducts = true, craftTools = true, petDiet = true }

function JustJunk.ConfigModule.Get(module, key)
	if module == "merchant" and LEARNED_KEYS[key] then return database and database.global[key] end

	local profile = database and database.profile
	local value = ReadProfileValue(profile, module, key)
	if value ~= nil then
		return value
	end

	local defaults = GetDefaults()
	local defaultProfile = defaults and defaults.profile or nil
	return ReadProfileValue(defaultProfile, module, key)
end

local function NotifyListeners(module, key, value, oldValue)
	for _, callback in ipairs(settingListeners) do
		JustJunk.Utils.SafeCall(callback, module, key, value, oldValue)
	end
end

function JustJunk.ConfigModule.Set(module, key, value)
	if not database or not database.profile then return end

	local oldValue = JustJunk.ConfigModule.Get(module, key)
	
	if module == "merchant" and LEARNED_KEYS[key] then
		database.global[key] = value
	elseif module then
		database.profile[module] = database.profile[module] or {}
		database.profile[module][key] = value
	else
		database.profile[key] = value
		if key == "debugMode" then
			debugMode = value and true or false
			JustJunk.Utils.Debug("Config", "Debug mode " .. (value and "enabled" or "disabled"))
		end
	end

	-- Handle special cases
	if not module and key == "enabled" and JustJunk.SetupEvents then
		JustJunk.SetupEvents()
	end

	if oldValue ~= value then NotifyListeners(module, key, value, oldValue) end
end

-- Listeners run in the order they registered.
function JustJunk.ConfigModule.RegisterSettingListener(callback)
	settingListeners[#settingListeners + 1] = callback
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

-- Learned materials and tools were saved per profile (key[guid][skillLine][entry]). Where two
-- profiles differ, the one that keeps the item longer stays: unknown (true), else the higher skill.
local function MigrateLearned(saved, profile)
	local merchant = type(profile) == "table" and profile.merchant
	if type(merchant) ~= "table" then return end
	local function Merge(target, source, depth)
		for key, value in pairs(source) do
			local old = target[key]
			if old == nil then
				target[key] = value
			elseif depth > 1 and type(old) == "table" and type(value) == "table" then
				Merge(old, value, depth - 1)
			elseif value == true or (type(old) == "number" and type(value) == "number" and value > old) then
				target[key] = value
			elseif type(old) == "string" and type(value) == "string" and old ~= value and old ~= "salvaged" then
				-- Lists of product IDs: needed for any of them. "salvaged" says needed whatever comes out.
				target[key] = value == "salvaged" and value or old .. "," .. value
			end
		end
	end
	for key in pairs(LEARNED_KEYS) do
		if type(merchant[key]) == "table" then
			saved.global = type(saved.global) == "table" and saved.global or {}
			saved.global[key] = type(saved.global[key]) == "table" and saved.global[key] or {}
			Merge(saved.global[key], merchant[key], 3)
		end
		merchant[key] = nil
	end
end

local function MigrateSavedVariables(saved)
	if type(saved) ~= "table" then return end
	if type(saved.profiles) == "table" then
		for _, profile in pairs(saved.profiles) do
			MigrateMarkerSetting(profile)
			MigrateLearned(saved, profile)
		end
	else
		MigrateMarkerSetting(saved)
	end
end

-- Another profile can differ in every setting, so what follows a setting is told again.
local function OnProfileSwitched()
	local get = JustJunk.ConfigModule.Get
	debugMode = database.profile.debugMode == true
	JustJunk.SetupEvents()
	JustJunk.MarketEngine.ClearCache()
	NotifyListeners("merchant", "enabled", get("merchant", "enabled"))
	NotifyListeners("merchant", "replaceJunkWhenFull", get("merchant", "replaceJunkWhenFull"))
	NotifyListeners(nil, "enabled", get(nil, "enabled"))
	local dbicon = GetLib("LibDBIcon-1.0")
	if dbicon then dbicon:Refresh("JustJunk", database.profile.minimap) end
end

function JustJunk.ConfigModule.Initialize()
	-- Try to setup AceDB
	local AceDB = GetLib("AceDB-3.0")
	
	local defaults = GetDefaults()
	MigrateSavedVariables(JustJunkDB)
	if AceDB then
		database = AceDB:New("JustJunkDB", defaults, true)
		JustJunk.db = database
		if database.RegisterCallback then
			for _, event in ipairs({ "OnProfileChanged", "OnProfileCopied", "OnProfileReset" }) do
				database.RegisterCallback(JustJunk.ConfigModule, event, OnProfileSwitched)
			end
		end
	else
		if not JustJunkDB then JustJunkDB = {} end
		JustJunkDB.merchant = JustJunkDB.merchant or {}
		database = { profile = JustJunkDB, global = JustJunkDB.merchant }
		JustJunk.Utils.TableMerge(database.profile, defaults.profile)
		JustJunk.db = database
	end
	
	debugMode = database.profile.debugMode or false
	JustJunk.Utils.Debug("Config", "Configuration initialized with debug mode: " .. tostring(debugMode))
	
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
	
	JustJunk.Utils.Debug("Config", "Config module initialized")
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
		for _, config in ipairs(JustJunk.MarketEngine.SOURCES) do
			print("    " .. config.name .. ": " .. status.sources[config.id].state)
		end
	end

	if JustJunk.IS_FOREVER then
		local available = JustJunk.ItemEngine and JustJunk.ItemEngine.GetGearScoring()
		print("  Gear scoring: " .. (available and "class/role stats" or "unavailable: needs JustGear (most non-grey gear kept)"))
	elseif rawget(_G, "PawnIsInitialized") then
		local on = JustJunk.ConfigModule.Get("merchant", "usePawnUpgradeCheck") == true
		print("  Pawn: detected (sell non-upgrades " .. OnOff(on) .. ")")
	else
		print("  Pawn: not detected")
	end
end

local function ParseQueryAsItemLink(query)
	if not query or query == "" then return nil end

	local itemID = tonumber(query)
	if itemID then
		local itemLink = C_Item.GetItemLinkByID(itemID)
		if itemLink then return itemLink end
		return "item:" .. itemID
	end

	if query:find("item:%d") then return query end
	return nil
end

local function ParseQueryAsItemID(query)
	if not query or query == "" then return nil end

	return tonumber(query) or JustJunk.Utils.GetItemIDFromLink(query)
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

	local keepItems = CloneBoolMap(JustJunk.ConfigModule.Get("merchant", "forceKeepItems"))
	local sellItems = CloneBoolMap(JustJunk.ConfigModule.Get("merchant", "forceSellItems"))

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
	local keepCount = JustJunk.Utils.CountKeys(JustJunk.ConfigModule.Get("merchant", "forceKeepItems"))
	local sellCount = JustJunk.Utils.CountKeys(JustJunk.ConfigModule.Get("merchant", "forceSellItems"))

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

	PrintSlash("Pricing inspect for " .. tostring(itemLink))
	local market = JustJunk.MarketEngine
	for _, config in ipairs(market.SOURCES) do
		local price, state = 0, "unavailable"
		if market.IsSourceAvailable(config.id) then
			local note, failed
			price, note, failed = market.GetPriceBySource(config, itemLink)
			state = failed and "failed to answer" or "available"
			if note then state = state .. ", " .. note end
		end
		print(string.format("  %s: %s (%s)", config.name, price > 0 and JustJunk.Utils.FormatMoney(price) or "No data", state))
	end

	local preferred = JustJunk.ConfigModule.Get("merchant", "preferredPricingSource")
	local finalPrice, finalSource = market.GetPrice(itemLink, preferred)
	print(string.format("  Final: %s (%s)", finalPrice > 0 and JustJunk.Utils.FormatMoney(finalPrice) or "No data", finalSource or "none"))
	local state, why = market.GetValueState(itemLink, preferred)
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