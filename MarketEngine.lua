----------------------------------------------------------------------
-- MarketEngine.lua - Unified Pricing System
-- Author: wealdly | Version: 1.0.0
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.MarketEngine = {}

local GetTime = GetTime
local pcall = pcall
local type = type
local rawget = rawget
local tonumber = tonumber
local tostring = tostring
local pairs = pairs
local ipairs = ipairs
local string = string

local AUCTIONATOR_CALLER_ID = "JustJunk"
-- AH sources only: a vendor price here would make unpriced items look priced and defeat
-- every keep-when-unknown rule (and stop the fallback to other pricing addons).
local TSM_SOURCE_PRIORITY = {"dbminbuyout", "dbmarket", "dbhistorical"}

-- Simple cache with TTL
local priceCache = {}
local CACHE_TTL = 30
local NO_DATA_TTL = 5
-- How long "a source has not answered yet" is kept before the sources are asked again.
local PENDING_TTL = 5
local PENDING_MAX = 120

-- Availability checks are throttled to avoid repeatedly probing external addon APIs.
local availabilityCache = {}
local AVAILABILITY_TTL = 5

-- A price the source last saw more than this many days ago is reported as old.
local OLD_PRICE_DAYS = 7
local SECONDS_PER_DAY = 86400
-- Commodities that are always traded (Linen Cloth, Strange Dust, Copper Ore, Light
-- Leather, Peacebloom). A source that read the whole market has a recent price for
-- them, so they date its reading where it keeps no scan time to ask for.
local REFERENCE_ITEM_IDS = { 2589, 10940, 2770, 2318, 2447 }
-- How many of them must be fresh where a single search could have priced one.
local REFERENCE_ITEMS_FOR_SCAN = 3
local tsmSourcesCache = {
	sources = nil,
	timestamp = 0,
}

----------------------------------------------------------------------
-- Pricing Source Registry
----------------------------------------------------------------------

-- ageFunc answers the price's age in days (nil when the source cannot say), then a
-- note for the "why" text, then true when the price is old whatever its age.
-- readyFunc answers false while the source has no answer yet (not the same as no price).
-- recentScanFunc answers true when a reading from the last OLD_PRICE_DAYS days would
-- have priced the item had it been listed.
-- gearOnly marks a source that prices weapons and armor only: it has no price to be
-- missing for any other kind of item.
local PRICING_SOURCES = {
	tsm = {
		name = "TSM",
		checkFunc = "CheckTSM",
		priceFunc = "GetTSMPrice"
	},
	auctionator = {
		name = "Auctionator",
		checkFunc = "CheckAuctionator",
		priceFunc = "GetAuctionatorPrice",
		ageFunc = "GetAuctionatorAge",
		recentScanFunc = "IsAuctionatorScanRecent"
	},
	oribos = {
		name = "Oribos Exchange",
		checkFunc = "CheckOribos",
		priceFunc = "GetOribosPrice",
		ageFunc = "GetOribosAge",
		recentScanFunc = "IsOribosDataRecent"
	},
	-- The two below read another addon's saved scan (WoW Forever).
	oneforall = {
		name = "OneForAll",
		checkFunc = "CheckOneForAll",
		priceFunc = "GetOneForAllPrice",
		ageFunc = "GetOneForAllAge",
		recentScanFunc = "IsOneForAllScanRecent",
		gearOnly = true
	},
	-- No recentScanFunc: its scan follows its own list of items, not the whole market.
	mastercraft = {
		name = "Mastercraft",
		checkFunc = "CheckMastercraft",
		priceFunc = "GetMastercraftPrice",
		ageFunc = "GetMastercraftAge"
	},
	bootybaybroker = {
		name = "BootyBayBroker",
		checkFunc = "CheckBootyBayBroker",
		priceFunc = "GetBootyBayBrokerPrice",
		ageFunc = "GetBootyBayBrokerAge",
		readyFunc = "IsBootyBayBrokerReady",
		recentScanFunc = "IsBootyBayBrokerDeliveryRecent"
	}
}

-- On WoW Forever Oribos Exchange comes last: its bundled prices (a median over days) fill
-- in for what the player's own scans, which are of the moment, have no fresh price for.
local SORTED_SOURCE_IDS = JustJunk.IS_FOREVER
	and {"tsm", "auctionator", "oneforall", "mastercraft", "bootybaybroker", "oribos"}
	or {"tsm", "auctionator", "oribos", "oneforall", "mastercraft", "bootybaybroker"}
-- For a random-bonus version of gear it keeps its place on both clients: it prices each
-- version, where the sources after it can fall back on one price for all versions.
local VARIANT_SOURCE_IDS = {"tsm", "auctionator", "oribos", "oneforall", "mastercraft", "bootybaybroker"}

-- Per preferred source: that one first, the others in the usual order.
local function BuildSourceOrders(sourceIDs)
	local orders = { auto = sourceIDs }
	for _, preferred in ipairs(sourceIDs) do
		local order = { preferred }
		for _, sourceID in ipairs(sourceIDs) do
			if sourceID ~= preferred then table.insert(order, sourceID) end
		end
		orders[preferred] = order
	end
	return orders
end
local SOURCE_ORDERS = BuildSourceOrders(SORTED_SOURCE_IDS)
local VARIANT_SOURCE_ORDERS = BuildSourceOrders(VARIANT_SOURCE_IDS)

local function ResolveTSMApi()
	local tsmApiGlobal = rawget(_G, "TSM_API")
	if tsmApiGlobal and type(tsmApiGlobal.GetCustomPriceValue) == "function" then
		return tsmApiGlobal
	end

	local tsm = rawget(_G, "TSM")
	if tsm and tsm.API and type(tsm.API.GetCustomPriceValue) == "function" then
		return tsm.API
	end

	return nil
end

local function GetTSMItemString(tsmAPI, itemLink, itemID)
	if tsmAPI and type(tsmAPI.ToItemString) == "function" then
		local ok, itemString = pcall(tsmAPI.ToItemString, itemLink)
		if ok and type(itemString) == "string" and itemString ~= "" then
			return itemString
		end
	end

	return "i:" .. itemID
end

local function GetTSMSources(tsmAPI)
	if not tsmAPI then return TSM_SOURCE_PRIORITY end

	local now = GetTime()
	if tsmSourcesCache.sources and (now - tsmSourcesCache.timestamp) < AVAILABILITY_TTL then
		return tsmSourcesCache.sources
	end

	local orderedSources = {}
	local keySet = {}
	local hasSourceKeys = false

	if type(tsmAPI.GetPriceSourceKeys) == "function" then
		local result = {}
		local ok, keys = pcall(tsmAPI.GetPriceSourceKeys, result)
		if ok and type(keys) == "table" then
			for _, key in ipairs(keys) do
				if type(key) == "string" then
					keySet[string.lower(key)] = true
					hasSourceKeys = true
				end
			end
		end
	end

	for _, source in ipairs(TSM_SOURCE_PRIORITY) do
		if not hasSourceKeys or keySet[source] then
			table.insert(orderedSources, source)
		end
	end

	if #orderedSources == 0 then
		orderedSources = TSM_SOURCE_PRIORITY
	end

	tsmSourcesCache.sources = orderedSources
	tsmSourcesCache.timestamp = now
	return orderedSources
end

local function GetOrderedSourceIDs(preferred, isVariant)
	local orders = isVariant and VARIANT_SOURCE_ORDERS or SOURCE_ORDERS
	return orders[preferred or "auto"] or orders.auto
end

----------------------------------------------------------------------
-- Source Detection
----------------------------------------------------------------------

local function CheckTSM()
	return ResolveTSMApi() ~= nil
end

local function CheckAuctionator()
	local auctionator = rawget(_G, "Auctionator")
	return auctionator and
		   auctionator.API and
		   auctionator.API.v1 and
		   type(auctionator.API.v1.GetAuctionPriceByItemLink) == "function" and
		   type(auctionator.API.v1.GetAuctionPriceByItemID) == "function"
end

local function CheckOribos()
	local oeMarketInfo = rawget(_G, "OEMarketInfo")
	if not (oeMarketInfo and type(oeMarketInfo) == "function") then
		return false
	end

	local ok, hasData = pcall(oeMarketInfo, 0)
	return ok and hasData == true
end

local function GetCacheKey(itemLink)
	if type(itemLink) ~= "string" then return nil end

	-- Full item links preserve bonus/suffix/item-level variants and avoid cross-item pollution.
	if itemLink:find("^|c%x+|Hitem:") then
		return itemLink
	end

	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if itemID then
		return tostring(itemID)
	end

	return itemLink
end

----------------------------------------------------------------------
-- Price Retrieval Functions
----------------------------------------------------------------------

local function GetTSMPrice(itemLink)
	if not itemLink then return 0 end
	
	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if not itemID then return 0 end
	
	local tsmAPI = ResolveTSMApi()
	if not tsmAPI then return 0 end
	
	local itemString = GetTSMItemString(tsmAPI, itemLink, itemID)
	local sources = GetTSMSources(tsmAPI) or TSM_SOURCE_PRIORITY
	
	for _, source in ipairs(sources) do
		local success, price = pcall(tsmAPI.GetCustomPriceValue, source, itemString)
		if success and type(price) == "number" and price > 0 then
			return price
		end
	end
	
	return 0
end

local function GetAuctionatorPrice(itemLink)
	if not itemLink or not CheckAuctionator() then return 0 end
	
	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if not itemID then return 0 end

	-- CheckAuctionator() above already validated the API.v1 chain (no yield since).
	local api = rawget(_G, "Auctionator").API.v1

	-- Try by item link first
	local success, price = pcall(api.GetAuctionPriceByItemLink, AUCTIONATOR_CALLER_ID, itemLink)
	if success and type(price) == "number" and price > 0 then
		return price
	end
	
	-- Try by item ID
	success, price = pcall(api.GetAuctionPriceByItemID, AUCTIONATOR_CALLER_ID, itemID)
	if success and type(price) == "number" and price > 0 then
		return price
	end
	
	return 0
end

local function GetOribosPrice(itemLink)
	if not itemLink or not CheckOribos() then return 0 end
	local oeMarketInfo = rawget(_G, "OEMarketInfo")
	if not oeMarketInfo then return 0 end
	
	local success, result = pcall(oeMarketInfo, itemLink, {})
	if not success or not result or result.input ~= itemLink then
		return 0
	end
	
	return result.market and result.market > 0 and result.market or
		   result.region and result.region > 0 and result.region or 0
end

----------------------------------------------------------------------
-- Price Age (days, or nil when the source cannot say)
-- TSM's API has no age to ask for, so it has no function here.
----------------------------------------------------------------------

local function AuctionatorNumber(func, arg)
	if type(func) ~= "function" then return nil end
	local success, value = pcall(func, AUCTIONATOR_CALLER_ID, arg)
	if success and type(value) == "number" then return value end
	return nil
end

-- Days since Auctionator last saw the item listed. Asked the way GetAuctionatorPrice
-- found the price (by link, else by item ID), so the age belongs to that price.
local function GetAuctionatorAge(itemLink)
	if not itemLink or not CheckAuctionator() then return nil end

	local api = rawget(_G, "Auctionator").API.v1
	local linkPrice = AuctionatorNumber(api.GetAuctionPriceByItemLink, itemLink)
	if linkPrice and linkPrice > 0 then
		return AuctionatorNumber(api.GetAuctionAgeByItemLink, itemLink)
	end

	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if not itemID then return nil end
	return AuctionatorNumber(api.GetAuctionAgeByItemID, itemID)
end

-- What its "days" field says for an item vendors sell without limit; below it, the days
-- since the item was last listed when the data was compiled (251: more than 250).
local ORIBOS_SOLD_BY_VENDORS = 252

-- Days since the Oribos Exchange data set was compiled (its "age" field, in seconds). It
-- keeps the last price of an item no longer listed, so on WoW Forever the days since this
-- auction house last had the item are added; they say nothing of the regional price that
-- stands in where it has none.
local function GetOribosAge(item)
	local oeMarketInfo = rawget(_G, "OEMarketInfo")
	if not item or type(oeMarketInfo) ~= "function" then return nil end

	local success, result = pcall(oeMarketInfo, item, {})
	if not success or type(result) ~= "table" or type(result.age) ~= "number" then return nil end
	local age = result.age / SECONDS_PER_DAY
	if JustJunk.IS_FOREVER and type(result.days) == "number" and result.days < ORIBOS_SOLD_BY_VENDORS
		and type(result.market) == "number" and result.market > 0 then
		age = age + result.days
	end
	return age
end

-- True on WoW Forever when its data set, which covers every item listed in the region, was
-- compiled lately. It tells its age only along with a price, so a reference item is asked.
local function IsOribosDataRecent()
	if not JustJunk.IS_FOREVER then return false end
	for _, itemID in ipairs(REFERENCE_ITEM_IDS) do
		local age = GetOribosAge(itemID)
		if age and age <= OLD_PRICE_DAYS then return true end
	end
	return false
end

----------------------------------------------------------------------
-- OneForAll and Mastercraft (WoW Forever)
-- Neither has a public price function, so their saved scans are read: read-only,
-- with rawget and a type check at every level. Any other shape is "no price".
-- Should OneForAll_API.GetAuctionPrice / GetAuctionScanAge or
-- Mastercraft_API.GetPrice appear, those are called instead.
----------------------------------------------------------------------

-- Epoch seconds, the clock both addons stamp their scans with.
local function Now()
	local clock = rawget(_G, "time")
	if type(clock) ~= "function" then return nil end
	local ok, now = pcall(clock)
	if ok and type(now) == "number" then return now end
	return nil
end

local function DaysSince(stamp)
	local now = Now()
	if not now or type(stamp) ~= "number" then return nil end
	return (now - stamp) / SECONDS_PER_DAY
end

-- A reading at an unknown time is not a recent one.
local function IsRecent(stamp)
	local age = DaysSince(stamp)
	return age ~= nil and age <= OLD_PRICE_DAYS
end

-- Weapons and armor that can be worn, by the game's instant item data. An item whose
-- kind it cannot tell is not gear.
local function IsGear(itemLink)
	local itemApi = rawget(_G, "C_Item")
	local instant = type(itemApi) == "table" and itemApi.GetItemInfoInstant
	if type(instant) ~= "function" then return false end
	local ok, _, _, _, equipLoc, _, classID = pcall(instant, itemLink)
	if not ok or type(equipLoc) ~= "string" or equipLoc == "" or equipLoc == "INVTYPE_NON_EQUIP_IGNORE" then
		return false
	end
	return classID == JustJunk.ITEM_CLASS.WEAPON or classID == JustJunk.ITEM_CLASS.ARMOR
end

-- A string from a game function, or nil when it is missing, fails or gives anything else.
local function GameString(name, arg)
	local func = rawget(_G, name)
	if type(func) ~= "function" then return nil end
	local ok, value = pcall(func, arg)
	if ok and type(value) == "string" then return value end
	return nil
end

local function ApiFunction(globalName, name)
	local api = rawget(_G, globalName)
	if type(api) ~= "table" then return nil end
	local func = rawget(api, name)
	if type(func) == "function" then return func end
	return nil
end

-- The key OneForAll saves a scan under, built as its realmKey() builds it: an empty
-- normalized realm name does not fall through to GetRealmName, it becomes "?".
local function OneForAllRealmKey()
	local realm = GameString("GetNormalizedRealmName") or GameString("GetRealmName") or ""
	if realm == "" then realm = "?" end
	return realm .. "-" .. (GameString("UnitFactionGroup", "player") or "?")
end

-- Most bonus IDs a link is read for; a longer count is not a link the scan stored.
local MAX_BONUS_IDS = 32

-- The key OneForAll keeps a random-bonus variant under, built as its AHScan.Variant
-- builds it: the item string without enchant, gems, unique ID, level and spec, cut
-- after the bonus IDs. Also the item ID, and whether the link names a variant at all
-- (a random suffix or bonus IDs), which the BootyBayBroker lookup below reads too.
local function OneForAllVariantKey(itemLink)
	local itemString = itemLink:match("item:[%-%d:]+")
	if not itemString then return nil end

	local fields, count = {}, 0
	for value in (itemString .. ":"):gmatch("([^:]*):") do
		count = count + 1
		fields[count] = value
	end
	local itemID = tonumber(fields[2])
	if not itemID then return nil end
	local bonusCount = tonumber(fields[14]) or 0
	if bonusCount < 0 or bonusCount > MAX_BONUS_IDS then return nil end

	local suffix = fields[8] or ""
	local out = { "item", fields[2], "", "", "", "", "", suffix, "", "", "", fields[12] or "", fields[13] or "", tostring(bonusCount) }
	for i = 1, bonusCount do
		out[#out + 1] = fields[14 + i] or ""
	end
	local isVariant = bonusCount > 0 or (tonumber(suffix) or 0) ~= 0
	return table.concat(out, ":"), itemID, isVariant
end

local function OneForAllScan()
	local db = rawget(_G, "OneForAllDB")
	if type(db) ~= "table" then return nil end
	local scans = rawget(db, "ahScan")
	if type(scans) ~= "table" then return nil end
	local scan = rawget(scans, OneForAllRealmKey())
	if type(scan) == "table" then return scan end
	return nil
end

local function PositiveNumber(tbl, key)
	if type(tbl) ~= "table" then return nil end
	local value = rawget(tbl, key)
	if type(value) == "number" and value > 0 then return value end
	return nil
end

-- Installed means its auction scan has been used: the addon does much else, and a
-- player who never scans with it has no auction values there to update.
local function CheckOneForAll()
	if ApiFunction("OneForAll_API", "GetAuctionPrice") then return true end
	local db = rawget(_G, "OneForAllDB")
	return type(db) == "table" and type(rawget(db, "ahScan")) == "table"
end

-- The price, then true when it is the price of this very random-bonus variant.
-- The scan holds Bind on Equip gear only: "var" by variant key, "fixed" by item ID.
local function OneForAllLookup(itemLink)
	if type(itemLink) ~= "string" then return 0, false end
	local key, itemID, isVariant = OneForAllVariantKey(itemLink)
	if not key then return 0, false end

	local apiPrice = ApiFunction("OneForAll_API", "GetAuctionPrice")
	if apiPrice then
		local ok, price = pcall(apiPrice, itemLink)
		if ok and type(price) == "number" and price > 0 then return price, isVariant end
		return 0, false
	end

	local scan = OneForAllScan()
	if not scan then return 0, false end
	local price = PositiveNumber(rawget(scan, "var"), key)
	if price then return price, true end
	price = PositiveNumber(rawget(scan, "fixed"), itemID)
	if price then return price, false end
	return 0, false
end

local function GetOneForAllPrice(itemLink)
	return (OneForAllLookup(itemLink))
end

-- When the scan of this auction house was made (epoch seconds), or nil.
local function GetOneForAllScanTime()
	local apiAge = ApiFunction("OneForAll_API", "GetAuctionScanAge")
	if apiAge then
		local now = Now()
		local ok, age = pcall(apiAge)
		if now and ok and type(age) == "number" and age >= 0 then return now - age end
		return nil
	end

	local scan = OneForAllScan()
	local stamp = scan and rawget(scan, "t")
	if type(stamp) == "number" then return stamp end
	return nil
end

-- Days since the scan: OneForAll stamps the whole scan, not each price.
local function GetOneForAllAge()
	return DaysSince(GetOneForAllScanTime())
end

-- Its scan keeps gear only, so it says nothing about any other kind of item.
local function IsOneForAllScanRecent(itemLink)
	return IsGear(itemLink) and IsRecent(GetOneForAllScanTime())
end

-- Mastercraft keeps one price book per server and faction. On WoW Forever a server
-- is a region and a ruleset whose numbered realms share one auction house, so the
-- key is built as its ServerOf() builds it: "CAMWOW EU5 Realm 8 PvP" is "eu-pvp".
-- A name that does not look like that stays itself.
local MASTERCRAFT_SERVER_TYPES = { [""] = "normal", pve = "normal", normal = "normal", pvp = "pvp", rp = "roleplay",
	roleplay = "roleplay", ["rp pvp"] = "roleplay-pvp", rppvp = "roleplay-pvp", ["rp-pvp"] = "roleplay-pvp",
	["roleplay pvp"] = "roleplay-pvp", hc = "hardcore", hardcore = "hardcore" }
local MASTERCRAFT_SERVER_REGIONS = { EU = "eu", US = "us", NA = "us", KR = "kr", TW = "tw", CN = "cn" }

local mastercraftServers = {}

local function MastercraftServerOf(realm)
	local known = mastercraftServers[realm]
	if known then return known end
	local init = 1
	while true do
		local start, _, region, word, rest = realm:find("%f[%a](%a%a)%d*%s+(%a+)%s+%d+%s*(.-)%s*$", init)
		if not start then
			mastercraftServers[realm] = realm
			return realm
		end
		local regionKey = MASTERCRAFT_SERVER_REGIONS[region:upper()]
		if regionKey and word:lower() == "realm" then
			local ruleset = rest:lower():gsub("%s+", " ")
			ruleset = MASTERCRAFT_SERVER_TYPES[ruleset] or (ruleset:gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
			mastercraftServers[realm] = regionKey .. "-" .. ruleset
			return mastercraftServers[realm]
		end
		init = start + 1
	end
end

-- This server's book, or nil. Books saved before Mastercraft's unit-price fix
-- (no pricesUnitFixed) hold wrong prices it discards itself, so they are not read.
-- Without a realm name from the game there is no key: Mastercraft then guesses the
-- server from its own records, which is not reproduced here.
local function MastercraftBook()
	local db = rawget(_G, "MastercraftDB")
	if type(db) ~= "table" or rawget(db, "pricesUnitFixed") ~= true then return nil end
	local books = rawget(db, "prices")
	if type(books) ~= "table" then return nil end
	local realm = GameString("GetRealmName")
	if not realm or realm == "" then return nil end
	local book = rawget(books, MastercraftServerOf(realm) .. "-" .. (GameString("UnitFactionGroup", "player") or ""))
	if type(book) == "table" then return book end
	return nil
end

local function CheckMastercraft()
	if ApiFunction("Mastercraft_API", "GetPrice") then return true end
	local db = rawget(_G, "MastercraftDB")
	return type(db) == "table" and rawget(db, "pricesUnitFixed") == true and type(rawget(db, "prices")) == "table"
end

-- Mastercraft's own scanned unit price, when it saw it (epoch seconds) and whether its
-- last reading found none listed ("gone", read as Mastercraft reads it: any value but
-- nil and false), or nil. Only its own scan counts: a price it passes on from another
-- addon carries no time seen, and that addon is asked directly above.
local function MastercraftEntry(itemLink)
	if type(itemLink) ~= "string" then return nil end
	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if not itemID then return nil end

	local apiPrice = ApiFunction("Mastercraft_API", "GetPrice")
	if apiPrice then
		local ok, price, seenAt = pcall(apiPrice, itemID)
		if ok and type(price) == "number" and price > 0 and type(seenAt) == "number" then
			return price, seenAt, false
		end
		return nil
	end

	local book = MastercraftBook()
	local items = book and rawget(book, "items")
	if type(items) ~= "table" then return nil end
	local entry = rawget(items, itemID)
	local price = PositiveNumber(entry, "p")
	local seenAt = price and rawget(entry, "t")
	if type(seenAt) ~= "number" then return nil end
	local gone = rawget(entry, "gone")
	return price, seenAt, gone ~= nil and gone ~= false
end

local function GetMastercraftPrice(itemLink)
	return (MastercraftEntry(itemLink)) or 0
end

-- A price no longer listed stays as the last-known value and is old whatever its time.
local function GetMastercraftAge(itemLink)
	local _, seenAt, gone = MastercraftEntry(itemLink)
	if gone then
		return DaysSince(seenAt), "no longer listed at the source's last reading", true
	end
	return DaysSince(seenAt)
end

----------------------------------------------------------------------
-- BootyBayBroker
-- Only the calls its API.md documents, on the read-only global table
-- BootyBayBrokerAPI: VERSION, GetItemPrice, PricesReady, RegisterForPriceUpdate.
-- The table is looked up at call time (the addon may load after JustJunk, or not
-- be there). Its saved data and its addon object are never touched, and nothing
-- here switches one of its features on.
----------------------------------------------------------------------

-- Its calls are used only while the table says this version.
local BROKER_API_VERSION = 1
local BROKER_OWNER = "JustJunk"
local ITEM_FIGURE_NOTE = "the item's own figure, not this version's"

local brokerRegistered = false
local brokerDelivery = { recent = false, timestamp = nil }

local function Index(tbl, key)
	return tbl[key]
end

-- One of its calls, or nil. The table hands its calls out through a metatable, so it
-- is indexed, not read with rawget.
local function BrokerCall(name)
	local api = rawget(_G, "BootyBayBrokerAPI")
	if type(api) ~= "table" then return nil end
	local ok, version = pcall(Index, api, "VERSION")
	if not ok or version ~= BROKER_API_VERSION then return nil end
	local found, func = pcall(Index, api, name)
	if found and type(func) == "function" then return func end
	return nil
end

-- Called with nothing when an answer may have changed: ask again, and repaint the
-- bags, which were last painted from the old answers (never during combat).
local function OnPricesChanged()
	JustJunk.MarketEngine.ClearCache()
	local markers = JustJunk.BagMarkers
	if not markers or type(markers.UpdateAll) ~= "function" then return end
	local ok, err = pcall(markers.UpdateAll)
	if not ok then
		JustJunk.Utils.Debug("Market", "Marker repaint failed: " .. tostring(err))
	end
end

local function RegisterBrokerUpdates()
	if brokerRegistered then return end
	local register = BrokerCall("RegisterForPriceUpdate")
	if not register then return end

	-- One attempt: a registration that fails would fail the same way again. Without
	-- it the price cache still runs out by itself.
	brokerRegistered = true
	local ok, registered = pcall(register, BROKER_OWNER, OnPricesChanged)
	if not ok or registered ~= true then
		JustJunk.Utils.Debug("Market", "Price update registration failed")
	end
end

local function CheckBootyBayBroker()
	if not BrokerCall("GetItemPrice") then return false end
	-- Here, since it may have loaded after Initialize() ran.
	RegisterBrokerUpdates()
	return true
end

-- False until it has read its prices for the session: every answer is nil until then
-- and means "not yet". A version without the call cannot say, so its nil is "no price".
local function IsBootyBayBrokerReady()
	local ready = BrokerCall("PricesReady")
	if not ready then return true end
	local ok, answer = pcall(ready)
	return ok and answer == true
end

-- Copper, age in seconds (nil when it does not know) and its source word for one
-- argument, or nil.
local function BrokerFigure(get, item)
	local ok, copper, source, age = pcall(get, item)
	if not ok or type(copper) ~= "number" or copper <= 0 then return nil end
	if type(age) ~= "number" or age < 0 then age = nil end
	return copper, age, source
end

-- Copper, age in seconds and a note, or nil. Asked by link first. A link that names
-- one version of a piece of gear answers that version's figure or nothing; the item
-- ID then gives the item's own figure across its versions, which is noted as such.
local function BootyBayBrokerLookup(itemLink)
	if type(itemLink) ~= "string" then return nil end
	local get = BrokerCall("GetItemPrice")
	if not get or not IsBootyBayBrokerReady() then return nil end

	local copper, age = BrokerFigure(get, itemLink)
	if copper then return copper, age end

	local _, itemID, isVariant = OneForAllVariantKey(itemLink)
	if not (itemID and isVariant) then return nil end
	copper, age = BrokerFigure(get, itemID)
	if copper then return copper, age, ITEM_FIGURE_NOTE end
	return nil
end

-- The price, then a note when it is not the price of this very version.
local function GetBootyBayBrokerPrice(itemLink)
	local copper, _, note = BootyBayBrokerLookup(itemLink)
	return copper or 0, note
end

local function GetBootyBayBrokerAge(itemLink)
	local copper, age, note = BootyBayBrokerLookup(itemLink)
	if not copper then return nil end
	if not age then return nil, note end
	return age / SECONDS_PER_DAY, note
end

-- True when a delivered reading of the whole market is recent: one of the reference
-- commodities has a "delivered" figure no older than OLD_PRICE_DAYS (a delivered
-- figure never comes from a single search, so one is enough). Such a reading would
-- have priced any item that was listed. Kept for a few seconds, so a tooltip does not
-- ask again each time.
local function IsBootyBayBrokerDeliveryRecent()
	local now = GetTime()
	if brokerDelivery.timestamp and (now - brokerDelivery.timestamp) < AVAILABILITY_TTL then
		return brokerDelivery.recent
	end

	local recent = false
	local get = BrokerCall("GetItemPrice")
	if get and IsBootyBayBrokerReady() then
		for _, itemID in ipairs(REFERENCE_ITEM_IDS) do
			local copper, age, source = BrokerFigure(get, itemID)
			if copper and source == "delivered" and age and age <= OLD_PRICE_DAYS * SECONDS_PER_DAY then
				recent = true
				break
			end
		end
	end
	brokerDelivery.recent, brokerDelivery.timestamp = recent, now
	return recent
end

----------------------------------------------------------------------
-- Auctionator scan recency
----------------------------------------------------------------------

-- Called with nothing when a search or a scan has changed its prices: ask again.
local function OnAuctionatorUpdate()
	JustJunk.MarketEngine.ClearCache()
end

-- Auctionator.API.v1.RegisterForDBUpdate(callerID, callback): the callback gets no
-- arguments and fires when a search or a full scan has updated its prices.
local updatesRegistered = false
local function RegisterAuctionatorUpdates()
	if updatesRegistered then return end
	local auctionator = rawget(_G, "Auctionator")
	local api = type(auctionator) == "table" and type(auctionator.API) == "table" and auctionator.API.v1
	local register = type(api) == "table" and api.RegisterForDBUpdate
	if type(register) ~= "function" then return end

	-- One attempt: a registration that fails would fail the same way again.
	updatesRegistered = true
	local ok, err = pcall(register, AUCTIONATOR_CALLER_ID, OnAuctionatorUpdate)
	if not ok then
		JustJunk.Utils.Debug("Market", "Price update registration failed: " .. tostring(err))
	end
end

local auctionatorScan = { recent = false, timestamp = nil }

-- True when Auctionator read the whole market lately. It keeps no scan time to ask
-- for, so its prices tell: at least REFERENCE_ITEMS_FOR_SCAN of the reference
-- commodities have a price it saw no more than OLD_PRICE_DAYS days ago. Either of its
-- whole-market scans prices all of them at once; a search prices one, which is why
-- one fresh price is not enough. Kept for a few seconds, so a tooltip does not ask
-- again each time.
local function IsAuctionatorScanRecent()
	-- Also here, in case Auctionator loaded after Initialize() ran.
	RegisterAuctionatorUpdates()

	local now = GetTime()
	if auctionatorScan.timestamp and (now - auctionatorScan.timestamp) < AVAILABILITY_TTL then
		return auctionatorScan.recent
	end

	local fresh = 0
	if CheckAuctionator() then
		local api = rawget(_G, "Auctionator").API.v1
		for _, itemID in ipairs(REFERENCE_ITEM_IDS) do
			local price = AuctionatorNumber(api.GetAuctionPriceByItemID, itemID)
			local age
			if price and price > 0 then
				age = AuctionatorNumber(api.GetAuctionAgeByItemID, itemID)
			end
			if age and age <= OLD_PRICE_DAYS then
				fresh = fresh + 1
				if fresh >= REFERENCE_ITEMS_FOR_SCAN then break end
			end
		end
	end
	auctionatorScan.recent, auctionatorScan.timestamp = fresh >= REFERENCE_ITEMS_FOR_SCAN, now
	return auctionatorScan.recent
end

local function GetPriceBySource(sourceID, itemLink)
	local config = PRICING_SOURCES[sourceID]
	if not config then return 0 end

	local priceFunc = JustJunk.MarketEngine[config.priceFunc]
	if not priceFunc then return 0 end

	return priceFunc(itemLink) or 0
end

-- The age of a source's price in days (nil when it cannot say), a note for the "why"
-- text, and whether the price is old: more than OLD_PRICE_DAYS days, or marked old by
-- the source whatever its age. A price of unknown age is not old: no guessing.
local function GetPriceAge(sourceID, itemLink)
	local config = PRICING_SOURCES[sourceID]
	local ageFunc = config and config.ageFunc and JustJunk.MarketEngine[config.ageFunc]
	if not ageFunc then return nil, nil, false end
	local age, note, alwaysOld = ageFunc(itemLink)
	if type(age) ~= "number" then age = nil end
	return age, note, alwaysOld == true or (age ~= nil and age > OLD_PRICE_DAYS)
end

-- True while an installed source has no answer yet, which is not "no price".
-- A source is waited for PENDING_MAX seconds from when it was first seen not ready:
-- one that never finishes reading must not hold decisions for the whole session.
local pendingSince = {}
local function IsSourcePending(sourceID)
	local config = PRICING_SOURCES[sourceID]
	local readyFunc = config and config.readyFunc and JustJunk.MarketEngine[config.readyFunc]
	if readyFunc == nil or readyFunc() then
		pendingSince[sourceID] = nil
		return false
	end
	local now = GetTime()
	pendingSince[sourceID] = pendingSince[sourceID] or now
	return (now - pendingSince[sourceID]) < PENDING_MAX
end

----------------------------------------------------------------------
-- Cache Management
----------------------------------------------------------------------

local function GetFromCache(cacheKey)
	local entry = priceCache[cacheKey]
	if entry and entry.source == "pending" then
		if (GetTime() - entry.timestamp) < PENDING_TTL then return 0, "pending" end
		return nil
	end
	if entry and entry.source == "no_data" and (GetTime() - entry.timestamp) < NO_DATA_TTL then
		return 0, "no_data"
	end
	if entry and (GetTime() - entry.timestamp) < CACHE_TTL then
		return entry.price, entry.source
	end
	return nil
end

local function SetCache(cacheKey, price, source)
	local n = tonumber(price)
	if not cacheKey or not n or n < 0 or not source then
		return
	end

	priceCache[cacheKey] = {
		price = n,
		source = tostring(source),
		timestamp = GetTime()
	}
end

----------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------

function JustJunk.MarketEngine.IsSourceAvailable(sourceID)
	local config = PRICING_SOURCES[sourceID]
	if not config then return false end

	local now = GetTime()
	local cached = availabilityCache[sourceID]
	if cached and (now - cached.timestamp) < AVAILABILITY_TTL then
		return cached.available
	end
	
	local checkFunc = JustJunk.MarketEngine[config.checkFunc]
	local available = checkFunc and checkFunc() or false
	availabilityCache[sourceID] = {
		available = available,
		timestamp = now,
	}

	return available
end

function JustJunk.MarketEngine.GetSourceStatus()
	local status = {
		activeCount = 0,
		sources = {}
	}
	
	for sourceID, config in pairs(PRICING_SOURCES) do
		local available = JustJunk.MarketEngine.IsSourceAvailable(sourceID)
		status.sources[sourceID] = {
			name = config.name,
			available = available,
		}
		if available then
			status.activeCount = status.activeCount + 1
		end
	end
	
	return status
end

-- Whether an installed price source prices this kind of item. With none, "no price"
-- means nobody looked, which is not "no auction value".
function JustJunk.MarketEngine.HasSourceFor(itemLink)
	for _, sourceID in ipairs(SORTED_SOURCE_IDS) do
		if JustJunk.MarketEngine.IsSourceAvailable(sourceID) then
			local config = PRICING_SOURCES[sourceID]
			if not config.gearOnly or IsGear(itemLink) then return true end
		end
	end
	return false
end

function JustJunk.MarketEngine.GetPrice(itemLink, preferredSource)
	if not itemLink then return 0, "no_link" end

	local cacheKey = GetCacheKey(itemLink)
	if not cacheKey then return 0, "no_item_id" end
	
	-- Check cache first
	local cached, source = GetFromCache(cacheKey)
	if cached ~= nil then return cached, source end
	
	local isVariant = type(itemLink) == "string" and select(3, OneForAllVariantKey(itemLink))
	local tryOrder = GetOrderedSourceIDs(preferredSource, isVariant)
	-- OneForAll scans each random-bonus variant of a piece of gear, so with no preferred
	-- source its price for this very variant is asked first.
	if (preferredSource or "auto") == "auto" and JustJunk.MarketEngine.IsSourceAvailable("oneforall") then
		local _, isVariantPrice = OneForAllLookup(itemLink)
		if isVariantPrice then tryOrder = VARIANT_SOURCE_ORDERS.oneforall end
	end
	
	-- Try sources in order: the first fresh price wins, else the first old one. On WoW
	-- Forever Oribos Exchange, asked last, also waits for a source still loading, and its
	-- old price replaces an older one.
	local oldPrice, oldSource, oldAge, pending
	for _, sourceID in ipairs(tryOrder) do
		if JustJunk.MarketEngine.IsSourceAvailable(sourceID) then
			if IsSourcePending(sourceID) then
				pending = true
			else
				local price = GetPriceBySource(sourceID, itemLink)
				if price > 0 then
					local age, _, isOld = GetPriceAge(sourceID, itemLink)
					local isFiller = JustJunk.IS_FOREVER and sourceID == "oribos"
					if not isOld and not (isFiller and pending) then
						SetCache(cacheKey, price, sourceID)
						return price, sourceID
					end
					if not oldSource or (isFiller and age and oldAge and age < oldAge) then
						oldPrice, oldSource, oldAge = price, sourceID, age
					end
				end
			end
		end
	end

	-- An old price is not acted on while a source that may hold a newer one is loading.
	if oldSource and not pending then
		SetCache(cacheKey, oldPrice, oldSource)
		return oldPrice, oldSource
	end

	-- A source that has yet to answer may still have a price, which is not "no price":
	-- reported as "pending" so nothing is decided on it. Kept for a few seconds, so
	-- tooltips and bag markers do not ask every source each time; the source's word
	-- that its prices changed (ClearCache) ends the wait sooner.
	if pending then
		SetCache(cacheKey, 0, "pending")
		return 0, "pending"
	end

	SetCache(cacheKey, 0, "no_data")
	return 0, "no_data"
end

-- Whether a source that has read its prices made a reading in the last OLD_PRICE_DAYS
-- days that would have priced the item.
local function HasRecentReading(itemLink)
	for _, sourceID in ipairs(SORTED_SOURCE_IDS) do
		local config = PRICING_SOURCES[sourceID]
		local recentFunc = config.recentScanFunc and JustJunk.MarketEngine[config.recentScanFunc]
		if recentFunc and JustJunk.MarketEngine.IsSourceAvailable(sourceID)
			and not IsSourcePending(sourceID) and recentFunc(itemLink) then
			return true
		end
	end
	return false
end

-- How far the auction value of an item can be trusted, then why:
--   "fresh"   a source has a price and does not call it old
--   "old"     the source says its price is more than OLD_PRICE_DAYS days old, or that
--             the item was no longer listed at its last reading
--   "missing" a price source that prices this kind of item is installed, none has
--             a price, and no reading of the last OLD_PRICE_DAYS days would have
--             priced the item
--   nil       no price source is installed, or none that prices this kind of item;
--             one has yet to read its prices; or a recent reading would have priced
--             the item and it simply was not listed (nothing the player could update),
--             on WoW Forever also when Oribos Exchange still has an old price for it
-- A source that cannot report an age counts as fresh: no guessing. Whether an
-- item's decision depends on its auction value at all is the caller's question
-- (ItemEngine.GetStaleAuctionValue).
function JustJunk.MarketEngine.GetValueState(itemLink, preferredSource)
	local price, source = JustJunk.MarketEngine.GetPrice(itemLink, preferredSource)
	if price > 0 and PRICING_SOURCES[source] then
		local age, note, isOld = GetPriceAge(source, itemLink)
		local why = "price age unknown"
		if age then why = string.format("price is %d days old", math.floor(age)) end
		if note then why = why .. ", " .. note end
		if isOld then
			if JustJunk.IS_FOREVER and source == "oribos" and HasRecentReading(itemLink) then
				return nil, why .. ", not listed in a recent scan"
			end
			return "old", why
		end
		return "fresh", why
	end

	if source == "pending" then return nil, "a price source has not read its prices yet" end
	if source ~= "no_data" then return nil, "no item to price" end
	if HasRecentReading(itemLink) then return nil, "no price after a recent scan" end
	local installed, couldPrice, pending = false, false, false
	for _, sourceID in ipairs(SORTED_SOURCE_IDS) do
		if JustJunk.MarketEngine.IsSourceAvailable(sourceID) then
			local config = PRICING_SOURCES[sourceID]
			installed = true
			if IsSourcePending(sourceID) then
				pending = true
			elseif not config.gearOnly or IsGear(itemLink) then
				couldPrice = true
			end
		end
	end
	if pending then return nil, "a price source has not read its prices yet" end
	if couldPrice then return "missing", "no installed price source has a price" end
	if installed then return nil, "no installed price source prices this kind of item" end
	return nil, "no price source installed"
end

function JustJunk.MarketEngine.ClearCache()
	priceCache = {}
	availabilityCache = {}
	brokerDelivery.timestamp = nil
	auctionatorScan.timestamp = nil
	tsmSourcesCache.sources = nil
	tsmSourcesCache.timestamp = 0
end

----------------------------------------------------------------------
-- Expose source functions for direct access
----------------------------------------------------------------------

JustJunk.MarketEngine.CheckTSM = CheckTSM
JustJunk.MarketEngine.CheckAuctionator = CheckAuctionator  
JustJunk.MarketEngine.CheckOribos = CheckOribos
JustJunk.MarketEngine.GetTSMPrice = GetTSMPrice
JustJunk.MarketEngine.GetAuctionatorPrice = GetAuctionatorPrice
JustJunk.MarketEngine.GetOribosPrice = GetOribosPrice
JustJunk.MarketEngine.GetAuctionatorAge = GetAuctionatorAge
JustJunk.MarketEngine.GetOribosAge = GetOribosAge
JustJunk.MarketEngine.IsOribosDataRecent = IsOribosDataRecent
JustJunk.MarketEngine.CheckOneForAll = CheckOneForAll
JustJunk.MarketEngine.CheckMastercraft = CheckMastercraft
JustJunk.MarketEngine.GetOneForAllPrice = GetOneForAllPrice
JustJunk.MarketEngine.GetMastercraftPrice = GetMastercraftPrice
JustJunk.MarketEngine.GetOneForAllAge = GetOneForAllAge
JustJunk.MarketEngine.GetMastercraftAge = GetMastercraftAge
JustJunk.MarketEngine.GetOneForAllScanTime = GetOneForAllScanTime
JustJunk.MarketEngine.IsAuctionatorScanRecent = IsAuctionatorScanRecent
JustJunk.MarketEngine.IsOneForAllScanRecent = IsOneForAllScanRecent
JustJunk.MarketEngine.CheckBootyBayBroker = CheckBootyBayBroker
JustJunk.MarketEngine.GetBootyBayBrokerPrice = GetBootyBayBrokerPrice
JustJunk.MarketEngine.GetBootyBayBrokerAge = GetBootyBayBrokerAge
JustJunk.MarketEngine.IsBootyBayBrokerReady = IsBootyBayBrokerReady
JustJunk.MarketEngine.IsBootyBayBrokerDeliveryRecent = IsBootyBayBrokerDeliveryRecent
JustJunk.MarketEngine.OLD_PRICE_DAYS = OLD_PRICE_DAYS

----------------------------------------------------------------------
-- Auction Logistics (what it costs to get an item sold on the AH)
----------------------------------------------------------------------

-- Faction auction house cut taken from each sale.
local AH_CUT = 0.05
-- Postage per mailed item, in copper.
local POSTAGE_PER_ITEM = 30
-- Sell-through is floored here so the relist cost of slow sellers stays bounded.
local MIN_SELL_THROUGH = 0.2
-- AH windows reopened within this many seconds count as the same trip.
local TRIP_GAP_SECONDS = 600
-- Weight of the newest trip when learning postings per trip.
local TRIP_LEARN_WEIGHT = 0.3

JustJunk.MarketEngine.AH_CUT = AH_CUT

local function MerchantSetting(key)
	return JustJunk.ConfigModule.Get("merchant", key)
end

-- Copper cost of getting one posting sold: posting time plus this posting's
-- share of the trip, valued at goldPerHour, plus postage when mailing to an AH
-- alt, divided by sell-through for the relists unsold listings need. Reads the
-- merchant settings, or the same keys from a table given for testing.
function JustJunk.MarketEngine.GetSaleCost(settings)
	local get = settings and function(key) return settings[key] end or MerchantSetting
	local logistics = get("ahLogistics")
	local tripSeconds = logistics == "atAH" and 0 or get("ahTripMinutes") * 60
	local itemsPerTrip = get("ahLearnedItemsPerTrip") or get("ahItemsPerTrip")

	local perListing = (get("ahPostSeconds") + tripSeconds / itemsPerTrip) * get("goldPerHour") / 3600
	if logistics == "mail" then
		perListing = perListing + POSTAGE_PER_ITEM
	end
	return perListing / math.max(get("ahSellThroughPercent") / 100, MIN_SELL_THROUGH)
end

-- AH profit per sale over vendoring, in copper: proceeds after the AH cut, minus
-- the vendor value given up, minus the sale cost from GetSaleCost.
function JustJunk.MarketEngine.GetAuctionProfit(auctionValue, vendorValue, saleCost)
	return auctionValue * (1 - AH_CUT) - vendorValue - saleCost
end

-- Learn how many postings a typical AH trip carries, so the trip cost is shared
-- over a realistic number of items. Posts are counted by hooking the post calls,
-- since a commodity post does not reliably raise an auction-created event.
local tripPosts, tripBase, ahOpen, lastClose = 0, nil, false, nil

local function CommitTrip()
	if tripPosts <= 0 then return end
	local learned = tripBase and (tripBase + (tripPosts - tripBase) * TRIP_LEARN_WEIGHT) or tripPosts
	JustJunk.ConfigModule.Set("merchant", "ahLearnedItemsPerTrip", math.floor(learned * 10 + 0.5) / 10)
end

local function OnAuctionHouseEvent(_, event)
	if event == "AUCTION_HOUSE_SHOW" then
		if not lastClose or (GetTime() - lastClose) > TRIP_GAP_SECONDS then
			tripPosts = 0
			tripBase = tonumber(JustJunk.ConfigModule.Get("merchant", "ahLearnedItemsPerTrip"))
		end
		ahOpen = true
	elseif event == "AUCTION_HOUSE_CLOSED" and ahOpen then
		ahOpen = false
		lastClose = GetTime()
		CommitTrip()
		-- A scan made there (one addon's, or JustFix's Scan for all) may have changed
		-- saved prices that nothing announces (Mastercraft, OneForAll): read them again.
		OnPricesChanged()
	end
end

local function OnPost()
	if ahOpen then
		tripPosts = tripPosts + 1
	end
end

local function InstallTripTracking()
	local auctionHouse = rawget(_G, "C_AuctionHouse")
	if type(auctionHouse) == "table" and type(hooksecurefunc) == "function" then
		for _, name in ipairs({"PostItem", "PostCommodity"}) do
			if type(auctionHouse[name]) == "function" then
				hooksecurefunc(auctionHouse, name, OnPost)
			end
		end
	end

	local frame = CreateFrame("FRAME")
	frame:RegisterEvent("AUCTION_HOUSE_SHOW")
	frame:RegisterEvent("AUCTION_HOUSE_CLOSED")
	frame:SetScript("OnEvent", OnAuctionHouseEvent)
end

function JustJunk.MarketEngine.Initialize()
	InstallTripTracking()
	RegisterAuctionatorUpdates()
	RegisterBrokerUpdates()
	JustJunk.Utils.Debug("Market", "Market engine initialized")
end