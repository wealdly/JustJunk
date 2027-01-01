----------------------------------------------------------------------
-- MarketEngine.lua - Unified Pricing System
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.MarketEngine = {}

local GetTime = GetTime
local pcall = pcall
local type = type
local rawget = rawget
local tonumber = tonumber
local tostring = tostring
local ipairs = ipairs
local string = string

local AUCTIONATOR_CALLER_ID = "JustJunk"
-- AH sources only: a vendor price here would make unpriced items look priced and defeat
-- every keep-when-unknown rule (and stop the fallback to other pricing addons).
local TSM_SOURCE_PRIORITY = {"dbminbuyout", "dbmarket", "dbhistorical"}

-- Simple cache with TTL
local priceCache = {}
local CACHE_TTL = 30
-- How long "no price" and "a source has not answered yet" are kept before the sources are asked again.
local NO_PRICE_TTL = 5
local PENDING_MAX = 120

-- What was learned about a source (is it there, did it read the market lately) is kept a few
-- seconds, so a tooltip does not ask again each time.
local PROBE_TTL = 5
local probes = {}

local function Remember(key, compute)
	local now = GetTime()
	local probe = probes[key]
	if not probe or (now - probe.timestamp) >= PROBE_TTL then
		probe = { value = compute(), timestamp = now }
		probes[key] = probe
	end
	return probe.value
end

-- A price the source last saw more than this many days ago is reported as old.
local OLD_PRICE_DAYS = 7
local SECONDS_PER_DAY = 86400
-- Commodities that are always traded (Linen Cloth, Strange Dust, Copper Ore, Light
-- Leather, Peacebloom). A source that read the whole market has a recent price for
-- them, so they date its reading where it keeps no scan time to ask for.
local REFERENCE_ITEM_IDS = { 2589, 10940, 2770, 2318, 2447 }
-- How many of them must be fresh where a single search could have priced one.
local REFERENCE_ITEMS_FOR_SCAN = 3

-- Whether another addon's value can stand as its answer about a price: a real number, or
-- nil for "none". Text, a table, NaN or infinity means the addon changed or broke.
local function IsAnswer(value)
	return value == nil or (type(value) == "number" and value == value and value ~= math.huge)
end

-- One price from another addon's function, then true when it failed to answer. Failing is not
-- "no price": nothing may be sold on it. nil, 0 and less are "no price".
local function AskPrice(func, ...)
	local ok, price = pcall(func, ...)
	if not ok or not IsAnswer(price) then return 0, true end
	return price and price > 0 and price or 0
end

local function ResolveTSMApi()
	-- rawget: the table raises an error for a name it does not have.
	local api = rawget(_G, "TSM_API")
	if type(api) == "table" and type(rawget(api, "GetCustomPriceValue")) == "function" then return api end
	return nil
end

local function GetTSMItemString(tsmAPI, itemLink, itemID)
	if type(rawget(tsmAPI, "ToItemString")) == "function" then
		local ok, itemString = pcall(tsmAPI.ToItemString, itemLink)
		if ok and type(itemString) == "string" and itemString ~= "" then
			return itemString
		end
	end

	return "i:" .. itemID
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

----------------------------------------------------------------------
-- Price Retrieval Functions
----------------------------------------------------------------------

-- Each answers the price (0 without one), a note on it, and true when the source failed to answer.

local function GetTSMPrice(itemLink)
	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	local tsmAPI = ResolveTSMApi()
	if not itemID or not tsmAPI then return 0 end

	local itemString = GetTSMItemString(tsmAPI, itemLink, itemID)
	local anyFailed = false
	for _, source in ipairs(TSM_SOURCE_PRIORITY) do
		local price, failed = AskPrice(tsmAPI.GetCustomPriceValue, source, itemString)
		if price > 0 then return price end
		anyFailed = anyFailed or failed == true
	end
	return 0, nil, anyFailed
end

local IsGear

local function GetAuctionatorPrice(itemLink)
	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if not itemID or not CheckAuctionator() then return 0 end

	local api = rawget(_G, "Auctionator").API.v1
	local price, linkFailed = AskPrice(api.GetAuctionPriceByItemLink, AUCTIONATOR_CALLER_ID, itemLink)
	if price > 0 then return price end
	local idFailed
	price, idFailed = AskPrice(api.GetAuctionPriceByItemID, AUCTIONATOR_CALLER_ID, itemID)
	return price, nil, price == 0 and (linkFailed or idFailed)
end

local function GetOribosPrice(itemLink)
	local oeMarketInfo = rawget(_G, "OEMarketInfo")
	if not itemLink or type(oeMarketInfo) ~= "function" then return 0 end

	local info = oeMarketInfo(itemLink, {})
	-- An item it has no data on gives the table back empty. Any other answer without the item is
	-- not one this reads.
	if type(info) ~= "table" or info.input ~= itemLink then
		return 0, nil, info ~= nil and (type(info) ~= "table" or next(info) ~= nil)
	end
	local market, marketFailed = AskPrice(rawget, info, "market")
	if market > 0 then return market end
	local region, regionFailed = AskPrice(rawget, info, "region")
	return region, nil, region == 0 and (marketFailed or regionFailed)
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

-- Whether Auctionator's price for a piece of gear is the cheapest of any version, because it
-- has never seen this one ("of the Wolf", or this item level).
local function IsAuctionatorAnyVersion(itemLink)
	local api = rawget(_G, "Auctionator").API.v1
	if type(api.IsAuctionDataExactByItemLink) ~= "function" or not IsGear(itemLink) then return false end
	local ok, exact = pcall(api.IsAuctionDataExactByItemLink, AUCTIONATOR_CALLER_ID, itemLink)
	return ok and exact == false
end

-- Days since Auctionator last saw the item listed, by link, else by item ID. For gear never
-- scanned in this version the link's price is the base item's, and only the lookup by item ID
-- knows how old that one is.
local function GetAuctionatorAge(itemLink)
	if not itemLink or not CheckAuctionator() then return nil end

	local api = rawget(_G, "Auctionator").API.v1
	local linkPrice = AuctionatorNumber(api.GetAuctionPriceByItemLink, itemLink)
	local linkAge = linkPrice and linkPrice > 0 and AuctionatorNumber(api.GetAuctionAgeByItemLink, itemLink)
	if linkAge then return linkAge end

	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if not itemID then return nil end
	return AuctionatorNumber(api.GetAuctionAgeByItemID, itemID)
end

-- What its "days" field says for an item vendors sell without limit; below it, the days
-- since the item was last listed when the data was compiled (251: more than 250).
local ORIBOS_SOLD_BY_VENDORS = 252

-- Whether Oribos Exchange marks the item as one vendors sell without limit. WoW Forever only:
-- what an auction lists such an item for says nothing there, since a buyer can go to the vendor.
function JustJunk.MarketEngine.IsSoldByVendors(itemLink)
	if not JustJunk.IS_FOREVER then return false end
	local oeMarketInfo = rawget(_G, "OEMarketInfo")
	if type(oeMarketInfo) ~= "function" then return false end
	local ok, info = pcall(oeMarketInfo, itemLink, {})
	return ok and type(info) == "table" and info.days == ORIBOS_SOLD_BY_VENDORS
end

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

-- Weapons and armor that can be worn, by the game's instant item data. An item whose
-- kind it cannot tell is not gear.
function IsGear(itemLink)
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
	local db = rawget(_G, "OneForAllDB")
	return type(db) == "table" and type(rawget(db, "ahScan")) == "table"
end

-- The price, then true when it is the price of this very random-bonus variant, then true
-- when the scan holds something for the item that is not a price.
-- The scan holds Bind on Equip gear only: "var" by variant key, "fixed" by item ID.
local function OneForAllLookup(itemLink)
	if type(itemLink) ~= "string" then return 0, false end
	local key, itemID = OneForAllVariantKey(itemLink)
	if not key then return 0, false end

	local scan = OneForAllScan()
	if not scan then return 0, false end
	local variants, fixed = rawget(scan, "var"), rawget(scan, "fixed")
	local price = PositiveNumber(variants, key)
	if price then return price, true end
	price = PositiveNumber(fixed, itemID)
	if price then return price, false end
	return 0, false, not (type(variants) ~= "table" or IsAnswer(rawget(variants, key)))
		or not (type(fixed) ~= "table" or IsAnswer(rawget(fixed, itemID)))
end

local function GetOneForAllPrice(itemLink)
	local price, _, failed = OneForAllLookup(itemLink)
	return price, nil, failed
end

-- Days since the scan: OneForAll stamps the whole scan, not each price.
local function GetOneForAllAge()
	local scan = OneForAllScan()
	return DaysSince(scan and rawget(scan, "t"))
end

-- Its scan keeps gear only, so it says nothing about any other kind of item. A scan at
-- an unknown time is not a recent one.
local function IsOneForAllScanRecent(itemLink)
	return IsGear(itemLink) and (GetOneForAllAge() or math.huge) <= OLD_PRICE_DAYS
end

-- Mastercraft keeps one price book per server and faction. On WoW Forever a server
-- is a region and a ruleset whose numbered realms share one auction house, so the
-- key is built as its ServerOf() builds it: "CAMWOW EU5 Realm 8 PvP" is "eu-pvp".
-- A name that does not look like that stays itself.
local MASTERCRAFT_SERVER_TYPES = { [""] = "normal", pve = "normal", normal = "normal", pvp = "pvp", rp = "roleplay",
	roleplay = "roleplay", ["rp pvp"] = "roleplay-pvp", rppvp = "roleplay-pvp", ["rp-pvp"] = "roleplay-pvp",
	["roleplay pvp"] = "roleplay-pvp", hc = "hardcore", hardcore = "hardcore" }
local MASTERCRAFT_SERVER_REGIONS = { EU = "eu", US = "us", NA = "us", KR = "kr", TW = "tw", CN = "cn" }

local function MastercraftServerOf(realm)
	local init = 1
	while true do
		local start, _, region, word, rest = realm:find("%f[%a](%a%a)%d*%s+(%a+)%s+%d+%s*(.-)%s*$", init)
		if not start then return realm end
		local regionKey = MASTERCRAFT_SERVER_REGIONS[region:upper()]
		if regionKey and word:lower() == "realm" then
			local ruleset = rest:lower():gsub("%s+", " ")
			ruleset = MASTERCRAFT_SERVER_TYPES[ruleset] or (ruleset:gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", ""))
			return regionKey .. "-" .. ruleset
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
	local db = rawget(_G, "MastercraftDB")
	return type(db) == "table" and rawget(db, "pricesUnitFixed") == true and type(rawget(db, "prices")) == "table"
end

-- Mastercraft's own scanned unit price, when it saw it (epoch seconds) and whether its
-- last reading found none listed ("gone", read as Mastercraft reads it: any value but
-- nil and false), or nil; fourth, true when the entry is not one this can read. Only its own
-- scan counts: a price it passes on from another addon carries no time seen, and that addon
-- is asked directly above.
local function MastercraftEntry(itemLink)
	if type(itemLink) ~= "string" then return nil end
	local itemID = JustJunk.Utils.GetItemIDFromLink(itemLink)
	if not itemID then return nil end

	local book = MastercraftBook()
	local items = book and rawget(book, "items")
	if type(items) ~= "table" then return nil end
	local entry = rawget(items, itemID)
	if entry == nil then return nil end
	if type(entry) ~= "table" then return nil, nil, nil, true end
	local price, seenAt = rawget(entry, "p"), rawget(entry, "t")
	if not IsAnswer(price) or not IsAnswer(seenAt) then return nil, nil, nil, true end
	price = PositiveNumber(entry, "p")
	if not (price and seenAt) then return nil end
	local gone = rawget(entry, "gone")
	return price, seenAt, gone ~= nil and gone ~= false
end

local function GetMastercraftPrice(itemLink)
	local price, _, _, failed = MastercraftEntry(itemLink)
	return price or 0, nil, failed
end

-- A price no longer listed stays as the last-known value and is old whatever its time.
local function GetMastercraftAge(itemLink)
	local _, seenAt, gone = MastercraftEntry(itemLink)
	if gone then
		return DaysSince(seenAt), "no longer listed at the source's last reading", true
	end
	return DaysSince(seenAt)
end

-- It has one price per item ID, the cheapest of any version.
local function IsMastercraftAnyVersion(itemLink)
	return select(3, OneForAllVariantKey(itemLink)) == true and IsGear(itemLink)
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
-- Then true when the call itself failed.
local function IsBootyBayBrokerReady()
	local ready = BrokerCall("PricesReady")
	if not ready then return true end
	local ok, answer = pcall(ready)
	return ok and answer == true, not ok or type(answer) ~= "boolean"
end

-- Copper, age in seconds (nil when it does not know) and its source word for one
-- argument, or nil.
local function BrokerFigure(get, item)
	local ok, copper, source, age = pcall(get, item)
	if not ok or not IsAnswer(copper) then return nil, nil, nil, true end
	if not copper or copper <= 0 then return nil end
	if type(age) ~= "number" or age < 0 then age = nil end
	return copper, age, source
end

-- Copper, age in seconds and a note, or nil. Asked by link first. A link that names
-- one version of a piece of gear answers that version's figure or nothing; the item
-- ID then gives the item's own figure across its versions, which is noted as such.
local function BootyBayBrokerLookup(itemLink)
	if type(itemLink) ~= "string" then return nil end
	local get = BrokerCall("GetItemPrice")
	if not get then return nil end
	local ready, readyFailed = IsBootyBayBrokerReady()
	if not ready then return nil, nil, nil, readyFailed end

	local copper, age, _, failed = BrokerFigure(get, itemLink)
	if copper then return copper, age end

	local _, itemID, isVariant = OneForAllVariantKey(itemLink)
	if not (itemID and isVariant) then return nil, nil, nil, failed end
	local idFailed
	copper, age, _, idFailed = BrokerFigure(get, itemID)
	return copper, age, copper and ITEM_FIGURE_NOTE, failed or idFailed
end

-- The price, then a note when it is not the price of this very version.
local function GetBootyBayBrokerPrice(itemLink)
	local copper, _, note, failed = BootyBayBrokerLookup(itemLink)
	return copper or 0, note, failed
end

local function IsBootyBayBrokerAnyVersion(itemLink)
	return select(3, BootyBayBrokerLookup(itemLink)) == ITEM_FIGURE_NOTE and IsGear(itemLink)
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
-- have priced any item that was listed.
local function IsBootyBayBrokerDeliveryRecent()
	local get = BrokerCall("GetItemPrice")
	if not get or not IsBootyBayBrokerReady() then return false end
	for _, itemID in ipairs(REFERENCE_ITEM_IDS) do
		local copper, age, source = BrokerFigure(get, itemID)
		if copper and source == "delivered" and age and age <= OLD_PRICE_DAYS * SECONDS_PER_DAY then return true end
	end
	return false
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

-- True when Auctionator read the whole market lately. It keeps no scan time to ask
-- for, so its prices tell: at least REFERENCE_ITEMS_FOR_SCAN of the reference
-- commodities have a price it saw no more than OLD_PRICE_DAYS days ago. Either of its
-- whole-market scans prices all of them at once; a search prices one, which is why
-- one fresh price is not enough.
local function IsAuctionatorScanRecent()
	-- Also here, in case Auctionator loaded after Initialize() ran.
	RegisterAuctionatorUpdates()

	if not CheckAuctionator() then return false end
	local api = rawget(_G, "Auctionator").API.v1
	local fresh = 0
	for _, itemID in ipairs(REFERENCE_ITEM_IDS) do
		local price = AuctionatorNumber(api.GetAuctionPriceByItemID, itemID)
		local age = price and price > 0 and AuctionatorNumber(api.GetAuctionAgeByItemID, itemID)
		if age and age <= OLD_PRICE_DAYS then fresh = fresh + 1 end
	end
	return fresh >= REFERENCE_ITEMS_FOR_SCAN
end

----------------------------------------------------------------------
-- Pricing Source Registry
----------------------------------------------------------------------

-- Every price source, in the order they are asked. A new one is added here and nowhere else:
-- the order, /jj status, /jj inspect pricing and the settings list all read this.
--   addon     the folder name of its addon
--   check     true while it can be asked
--   price     the price (0 without one), a note on it, and true when it failed to answer
--   age       the price's age in days (nil when it cannot say), a note, then true when the
--             price is old whatever its age
--   anyVersion true when its price for the link covers any version of that piece of gear
--   ready     false while it has no answer yet (not the same as no price)
--   recent    true when a reading from the last OLD_PRICE_DAYS days would have priced the
--             item had it been listed
--   gearOnly  it prices weapons and armor only: it has no price to be missing for any other item
--   filler    asked last, for what the player's own scans, which are of the moment, have no
--             fresh price for: its prices are a median over days
local SOURCES = {
	{ id = "tsm", name = "TSM", label = "TSM (TradeSkillMaster)", addon = "TradeSkillMaster",
		check = CheckTSM, price = GetTSMPrice },
	{ id = "auctionator", name = "Auctionator", addon = "Auctionator",
		check = CheckAuctionator, price = GetAuctionatorPrice, age = GetAuctionatorAge, recent = IsAuctionatorScanRecent,
		anyVersion = IsAuctionatorAnyVersion },
	{ id = "oribos", name = "Oribos Exchange", addon = "OribosExchange", filler = JustJunk.IS_FOREVER,
		check = CheckOribos, price = GetOribosPrice, age = GetOribosAge, recent = IsOribosDataRecent },
	{ id = "oneforall", name = "OneForAll", label = "OneForAll (gear scan)", addon = "OneForAll", gearOnly = true,
		check = CheckOneForAll, price = GetOneForAllPrice, age = GetOneForAllAge, recent = IsOneForAllScanRecent },
	-- No recent: its scan follows its own list of items, not the whole market.
	{ id = "mastercraft", name = "Mastercraft", addon = "Mastercraft",
		check = CheckMastercraft, price = GetMastercraftPrice, age = GetMastercraftAge,
		anyVersion = IsMastercraftAnyVersion },
	{ id = "bootybaybroker", name = "BootyBayBroker", addon = "BootyBayBroker", ready = IsBootyBayBrokerReady,
		check = CheckBootyBayBroker, price = GetBootyBayBrokerPrice, age = GetBootyBayBrokerAge,
		recent = IsBootyBayBrokerDeliveryRecent, anyVersion = IsBootyBayBrokerAnyVersion },
}
JustJunk.MarketEngine.SOURCES = SOURCES
for _, config in ipairs(SOURCES) do SOURCES[config.id] = config end

-- The sources in order: the preferred one first, a filler last. A random-bonus version of gear
-- keeps the filler in its place: it prices each version, where the sources after it can fall
-- back on one price for all versions.
local function GetSourceOrder(preferred, isVariant)
	local order, fillers = {}, {}
	if SOURCES[preferred] then order[1] = SOURCES[preferred] end
	for _, config in ipairs(SOURCES) do
		if config.id ~= preferred then
			local list = config.filler and not isVariant and fillers or order
			list[#list + 1] = config
		end
	end
	for _, config in ipairs(fillers) do order[#order + 1] = config end
	return order
end

-- The one guard around what other addons answer: an error in one source is a source that
-- failed to answer, and the others are still asked. Answers pcall's own way: ok, then the rest.
local function Ask(config, field, itemLink)
	local func = config[field]
	if not func then return true end
	local ok, first, second, third = pcall(func, itemLink)
	if ok then return true, first, second, third end
	JustJunk.Utils.Debug("Market", config.name .. " " .. field .. " failed: " .. tostring(first))
	return false
end

-- The age of a source's price in days (nil when it cannot say), a note for the "why"
-- text, and whether the price is old: more than OLD_PRICE_DAYS days, or marked old by
-- the source whatever its age. A price of unknown age is not old: no guessing.
local function GetPriceAge(config, itemLink)
	local _, age, note, alwaysOld = Ask(config, "age", itemLink)
	if type(age) ~= "number" then age = nil end
	return age, note, alwaysOld == true or (age ~= nil and age > OLD_PRICE_DAYS)
end

-- Whether the price GetPrice answered from this source is an old one.
function JustJunk.MarketEngine.IsPriceOld(itemLink, sourceID)
	local config = SOURCES[sourceID]
	return config ~= nil and select(3, GetPriceAge(config, itemLink))
end

-- A scan price this many times above or below both Oribos Exchange medians is an outlier. In real
-- data that is rare (85 of 3,872 items), and the scanner's own earlier scans bore out nearly all of it.
local OUTLIER_FACTOR = 3

-- On WoW Forever, whether a price comes from one odd listing. The scans all see the same cheapest
-- listing, so they cannot vouch for each other; the medians of this auction house and of the region
-- can. A random-bonus version is left alone: its medians may be those of the plain item.
local function IsOutlier(config, itemLink, price)
	local oribos = SOURCES.oribos
	if not JustJunk.IS_FOREVER or config == oribos or select(3, OneForAllVariantKey(itemLink))
		or not JustJunk.MarketEngine.IsSourceAvailable("oribos") then return false end
	local ok, info = pcall(rawget(_G, "OEMarketInfo"), itemLink, {})
	if not ok or type(info) ~= "table" or info.input ~= itemLink then return false end
	-- Nobody can tell how old its price of an item vendors sell is.
	if info.days == ORIBOS_SOLD_BY_VENDORS then return false end
	local market, region = PositiveNumber(info, "market"), PositiveNumber(info, "region")
	if not market or not region or select(3, GetPriceAge(oribos, itemLink)) then return false end
	return price > OUTLIER_FACTOR * math.max(market, region) or price * OUTLIER_FACTOR < math.min(market, region)
end

-- The price (0 without one), a note on it, true when the source failed to answer, and true when
-- the price is an outlier.
local function GetPriceBySource(config, itemLink)
	local ok, price, note, failed = Ask(config, "price", itemLink)
	price = price or 0
	local isOutlier = price > 0 and IsOutlier(config, itemLink, price)
	if isOutlier then note = (note and note .. ", " or "") .. "ignored: far off the Oribos Exchange medians" end
	return price, note, not ok or failed == true, isOutlier
end
JustJunk.MarketEngine.GetPriceBySource = GetPriceBySource

-- True while an installed source has no answer yet, which is not "no price".
-- A source is waited for PENDING_MAX seconds from when it was first seen not ready:
-- one that never finishes reading must not hold decisions for the whole session.
local pendingSince = {}
local function IsSourcePending(config)
	local sourceID = config.id
	if not config.ready or select(2, Ask(config, "ready")) then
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

-- Keyed by the whole link: two versions of one item differ in price.
local function GetFromCache(itemLink)
	local entry = priceCache[itemLink]
	local ttl = entry and entry.price == 0 and NO_PRICE_TTL or CACHE_TTL
	if entry and (GetTime() - entry.timestamp) < ttl then return entry.price, entry.source end
	return nil
end

local function Keep(itemLink, price, source)
	priceCache[itemLink] = { price = price, source = source, timestamp = GetTime() }
	return price, source
end

----------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------

local function IsAvailable(config)
	return Remember(config.id, function() return select(2, Ask(config, "check")) == true end)
end

function JustJunk.MarketEngine.IsSourceAvailable(sourceID)
	local config = SOURCES[sourceID]
	return config ~= nil and IsAvailable(config)
end

-- An item every price source is asked for to see whether it still answers.
local PROBE_LINK = "item:" .. REFERENCE_ITEM_IDS[1]

function JustJunk.MarketEngine.GetSourceStatus()
	local addOns = rawget(_G, "C_AddOns")
	local isLoaded = type(addOns) == "table" and addOns.IsAddOnLoaded or function() return false end
	local status = { activeCount = 0, sources = {} }
	for _, config in ipairs(SOURCES) do
		local available = IsAvailable(config)
		local state = available and "Available" or "Unavailable"
		if available then
			status.activeCount = status.activeCount + 1
			if select(3, GetPriceBySource(config, PROBE_LINK)) then state = "installed, but its prices can't be read" end
		elseif select(2, pcall(isLoaded, config.addon)) == true then
			state = "installed, but has no prices JustJunk can read"
		end
		status.sources[config.id] = { name = config.name, available = available, state = state }
	end
	return status
end

-- Whether an installed price source prices this kind of item. With none, "no price" means nobody
-- looked, which is not "no auction value".
function JustJunk.MarketEngine.HasSourceFor(itemLink)
	for _, config in ipairs(SOURCES) do
		if IsAvailable(config) and (not config.gearOnly or IsGear(itemLink)) then return true end
	end
	return false
end

function JustJunk.MarketEngine.GetPrice(itemLink, preferredSource)
	if type(itemLink) ~= "string" then return 0, "no_link" end

	local cached, source = GetFromCache(itemLink)
	if cached then return cached, source end

	-- OneForAll scans each random-bonus variant of a piece of gear, so with no preferred
	-- source its price for this very variant is asked first.
	local preferred = preferredSource or "auto"
	if preferred == "auto" and JustJunk.MarketEngine.IsSourceAvailable("oneforall")
		and select(2, OneForAllLookup(itemLink)) then
		preferred = "oneforall"
	end
	local tryOrder = GetSourceOrder(preferred, select(3, OneForAllVariantKey(itemLink)))

	-- Try sources in order: the first fresh price wins, else the first old one. On WoW
	-- Forever Oribos Exchange, asked last, also waits for a source still loading, and its
	-- old price replaces an older one. A price for any version of a piece of gear settles nothing,
	-- however fresh: unless a source has a fresh one for this version, the highest is used.
	local oldPrice, oldSource, oldAge, highestPrice, highestSource, hasAnyVersion, pending, anyFailed
	for _, config in ipairs(tryOrder) do
		if IsAvailable(config) then
			if IsSourcePending(config) then
				pending = true
			else
				local price, _, failed, isOutlier = GetPriceBySource(config, itemLink)
				anyFailed = anyFailed or failed
				if price > 0 and not isOutlier then
					local age, _, isOld = GetPriceAge(config, itemLink)
					local isAnyVersion = select(2, Ask(config, "anyVersion", itemLink)) == true
					if not isOld and not isAnyVersion and not (config.filler and pending) then
						return Keep(itemLink, price, config.id)
					end
					hasAnyVersion = hasAnyVersion or isAnyVersion
					if not highestPrice or price > highestPrice then highestPrice, highestSource = price, config.id end
					if not oldSource or (config.filler and age and oldAge and age < oldAge) then
						oldPrice, oldSource, oldAge = price, config.id, age
					end
				end
			end
		end
	end

	-- An old price is not acted on while a source that may hold a newer one is loading or broken.
	if oldSource and not pending and not anyFailed then
		if hasAnyVersion then return Keep(itemLink, highestPrice, highestSource) end
		return Keep(itemLink, oldPrice, oldSource)
	end

	-- A source that has yet to answer may still have a price, which is not "no price":
	-- reported as "pending" so nothing is decided on it. Kept for a few seconds, so
	-- tooltips and bag markers do not ask every source each time; the source's word
	-- that its prices changed (ClearCache) ends the wait sooner.
	-- "failed" is the same for a source that broke: it may be the one that had the price.
	return Keep(itemLink, 0, pending and "pending" or anyFailed and "failed" or "no_data")
end

-- Whether a source that has read its prices made a reading in the last OLD_PRICE_DAYS
-- days that would have priced the item.
local function HasRecentReading(itemLink)
	for _, config in ipairs(SOURCES) do
		if config.recent and IsAvailable(config) and not IsSourcePending(config) then
			-- A gear-only reading depends on the item; any other holds for every item.
			local recent
			if config.gearOnly then
				recent = select(2, Ask(config, "recent", itemLink))
			else
				recent = Remember(config.id .. " recent", function() return select(2, Ask(config, "recent")) == true end)
			end
			if recent then return true end
		end
	end
	return false
end

-- Whether a source that prices this kind of item has read an auction house at all, which an addon
-- without a scan of this realm and faction has not. A search or a posting saves the price of one
-- item, so without a recent reading it takes prices, of any age, for several reference commodities.
function JustJunk.MarketEngine.HasLookedFor(itemLink)
	if HasRecentReading(itemLink) then return true end
	for _, config in ipairs(SOURCES) do
		if config.gearOnly then
			if IsAvailable(config) and IsGear(itemLink) and OneForAllScan() then return true end
		elseif IsAvailable(config) and Remember(config.id .. " looked", function()
			local priced = 0
			for _, itemID in ipairs(REFERENCE_ITEM_IDS) do
				if GetPriceBySource(config, "item:" .. itemID) > 0 then priced = priced + 1 end
			end
			return priced >= REFERENCE_ITEMS_FOR_SCAN
		end) then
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
--             one has yet to read its prices or failed to answer; or a recent reading would have priced
--             the item and it simply was not listed (nothing the player could update),
--             on WoW Forever also when Oribos Exchange still has an old price for it
-- A source that cannot report an age counts as fresh: no guessing. Whether an
-- item's decision depends on its auction value at all is the caller's question
-- (ItemEngine.GetStaleAuctionValue).
function JustJunk.MarketEngine.GetValueState(itemLink, preferredSource)
	local price, source = JustJunk.MarketEngine.GetPrice(itemLink, preferredSource)
	if price > 0 then
		local age, note, isOld = GetPriceAge(SOURCES[source], itemLink)
		local why = "price age unknown"
		if age then why = string.format("price is %d days old", math.floor(age)) end
		if note then why = why .. ", " .. note end
		if isOld then
			if SOURCES[source].filler and HasRecentReading(itemLink) then
				return nil, why .. ", not listed in a recent scan"
			end
			return "old", why
		end
		return "fresh", why
	end

	if source == "pending" then return nil, "a price source has not read its prices yet" end
	if source == "failed" then return nil, "a price source failed to answer" end
	if source ~= "no_data" then return nil, "no item to price" end
	if HasRecentReading(itemLink) then return nil, "no price after a recent scan" end
	if JustJunk.MarketEngine.HasSourceFor(itemLink) then return "missing", "no installed price source has a price" end
	for _, config in ipairs(SOURCES) do
		if IsAvailable(config) then return nil, "no installed price source prices this kind of item" end
	end
	return nil, "no price source installed"
end

function JustJunk.MarketEngine.ClearCache()
	priceCache = {}
	probes = {}
end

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