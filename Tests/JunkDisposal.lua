-- Run from the addon directory with a Lua 5.1 interpreter. Not loaded by WoW.
-- Pass "forever" as an argument to run every test that does not pick a client as WoW Forever;
-- run once without it and once with it so both clients are covered.
local DEFAULT_FOREVER = false
for i = 1, select("#", ...) do
	if select(i, ...) == "forever" then DEFAULT_FOREVER = true end
end

local function NewEnvironment(forever)
	if forever == nil then forever = DEFAULT_FOREVER end
	local env = setmetatable({}, { __index = _G })
	env._G = env
	env.Enum = { ItemClass = {}, LootSlotType = { None = 0, Item = 1, Money = 2, Currency = 3 },
		TooltipDataLineType = { TradeTimeRemaining = 1 } }
	env.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 1
	env.CANCEL = "Cancel"
	env.ERR_INV_FULL = "Inventory full"
	env.ERR_BAG_FULL = "Bag full"
	env.ERR_LOOT_BAG_FULL = "Loot bag full"
	env.ERR_LOOT_NO_SPACE = "No loot space"
	env.bags, env.sizes, env.families = { [0] = {}, [1] = {} }, { [0] = 0, [1] = 0 }, {}
	env.items, env.prices, env.keptBags, env.setItems = {}, {}, {}, {}
	env.frames, env.timers, env.messages, env.loot = {}, {}, {}, {}
	env.now, env.deleted, env.lootAttempts = 10, 0, 0
	env.GetTime = function() return env.now end
	env.print = function(message) env.messages[#env.messages + 1] = message end
	env.IsShiftKeyDown = function() return env.modifier end
	env.IsControlKeyDown = function() return false end
	env.IsAltKeyDown = function() return false end
	env.UnitIsDeadOrGhost = function() return false end
	env.InCombatLockdown = function() return env.combat end
	env.GetProfessions = function() end
	env.UnitClass = function() return "Mage", "MAGE" end
	env.UnitLevel = function() return env.level or 1 end
	env.GetAverageItemLevel = function() return 100 end
	-- Engines cache this at load, so tests set env.equipped (slot -> link) instead of replacing it.
	env.GetInventoryItemLink = function(_, slot) return env.equipped and env.equipped[slot] end
	env.ItemLocation = {
		CreateFromBagAndSlot = function(_, bag, slot)
			return { bag = bag, slot = slot, IsValid = function() return true end }
		end,
	}
	env.C_EquipmentSet = {
		GetEquipmentSetIDs = function() return { 1 } end,
		GetItemIDs = function() return env.setItems end,
	}
	env.TooltipUtil = {
		FindLinesFromGetter = function(_, _, bag, slot)
			return env.bags[bag][slot].tradeTimer and { {} } or {}
		end,
	}
	env.C_Container = {
		GetContainerNumSlots = function(bag) return env.sizes[bag] or 0 end,
		GetContainerItemInfo = function(bag, slot) return env.bags[bag][slot] end,
		GetBagSlotFlag = function(bag) return env.keptBags[bag] end,
		GetContainerNumFreeSlots = function(bag)
			local free = 0
			for slot = 1, env.sizes[bag] or 0 do
				if not env.bags[bag][slot] then free = free + 1 end
			end
			return free, env.families[bag] or 0
		end,
		GetContainerItemQuestInfo = function(bag, slot)
			return { isQuestItem = env.bags[bag][slot].quest }
		end,
		GetContainerItemPurchaseInfo = function(bag, slot)
			if env.bags[bag][slot].refund then return { refundSeconds = 120, money = 1 } end
		end,
		PickupContainerItem = function(bag, slot)
			env.cursor = env.bags[bag][slot]
			env.cursorBag, env.cursorSlot = bag, slot
			env.bags[bag][slot] = nil
		end,
	}
	env.C_Item = {
		GetItemInfo = function(link)
			if type(link) == "number" then link = "item:" .. link end
			local item = env.items[link]
			if item and not item.uncached then
				return "Item " .. item.id, link, item.quality, item.itemLevel or 1, item.reqLevel or 1, "", "",
					item.maxStack, item.equipSlot or "", 0, item.vendor, item.classID,
					item.subClass or 0, item.bindType or 0
			end
		end,
		IsBound = function(location) return env.bags[location.bag][location.slot].bound end,
		GetItemSpell = function(link)
			local item = env.items[type(link) == "number" and ("item:" .. link) or link]
			if item and item.useSpell then return item.useSpell, 1 end
		end,
		GetCurrentItemLevel = function(location)
			return env.items[env.bags[location.bag][location.slot].hyperlink].level or 1
		end,
	}
	env.Auctionator = { API = { v1 = {
		GetAuctionPriceByItemLink = function(caller, link)
			assert(caller == "JustJunk")
			return env.prices[link]
		end,
		-- Commodities every scan of an auction house finds.
		GetAuctionPriceByItemID = function(_, itemID)
			local isListed = itemID == 2770 or itemID == 10940 or itemID == 2447
			return isListed and not env.neverScanned and 40 or nil
		end,
	} } }
	env.C_Timer = { NewTimer = function(delay, callback)
		local timer = { delay = delay, callback = callback }
		timer.Cancel = function() timer.cancelled = true end
		env.timers[#env.timers + 1] = timer
		return timer
	end }
	env.CreateFrame = function()
		local frame = { events = {}, scripts = {} }
		frame.RegisterEvent = function(self, event) self.events[event] = true end
		frame.UnregisterEvent = function(self, event) self.events[event] = nil end
		frame.UnregisterAllEvents = function(self) self.events = {} end
		frame.SetScript = function(self, name, callback) self.scripts[name] = callback end
		env.frames[#env.frames + 1] = frame
		return frame
	end
	env.GetCursorInfo = function()
		if env.cursor then return "item", env.cursor.itemID, env.cursor.hyperlink end
	end
	env.CursorHasItem = function() return env.cursor ~= nil end
	env.ClearCursor = function()
		if env.cursor then env.bags[env.cursorBag][env.cursorSlot] = env.cursor end
		env.cursor = nil
	end
	env.DeleteCursorItem = function()
		assert(env.hardware, "deletion requires a hardware event")
		if env.deleteFailure then return end
		env.deleted = env.deleted + 1
		env.cursor = nil
	end
	env.GetLootSlotLink = function(slot) return env.loot[slot] and env.loot[slot].link end
	env.GetLootSlotInfo = function(slot)
		local loot = env.loot[slot]
		if loot then return 0, "Loot", loot.count, nil, loot.quality or 2, loot.locked, loot.quest, loot.questID end
	end
	env.LootSlotHasItem = function(slot) return env.loot[slot] ~= nil end
	env.GetLootSlotType = function(slot)
		return env.loot[slot] and (env.loot[slot].slotType or env.loot[slot].type or env.Enum.LootSlotType.Item)
			or env.Enum.LootSlotType.None
	end
	env.GetNumLootItems = function()
		local count = 0
		for _ in pairs(env.loot) do count = count + 1 end
		return count
	end
	env.LootSlot = function(slot)
		env.lootAttempts = env.lootAttempts + 1
		if env.errorDuringLoot then env.Fire("UI_ERROR_MESSAGE", 1, env.ERR_INV_FULL) end
		env.lastLootedSlot = slot
	end
	env.BuybackItem = function() end
	env.hooksecurefunc = function(target, name, hook)
		if type(target) == "string" then hook, name, target = name, target, env end
		local original = target[name]
		target[name] = function(...)
			local result = original(...)
			hook(...)
			return result
		end
	end
	env.StaticPopupDialogs = {}
	env.StaticPopup_Show = function(which, text1, text2, data)
		if env.popupFailure then return nil end
		local text = string.format(env.StaticPopupDialogs[which].text, text1, text2)
		env.popup = { which = which, data = data, text = text }
		return env.popup
	end
	env.StaticPopup_Hide = function(which)
		if env.popup and env.popup.which == which then env.popup = nil end
	end
	local jj = {}
	local function Load(name)
		local chunk = assert(loadfile(name .. ".lua"))
		setfenv(chunk, env)
		chunk("JustJunk", jj)
	end
	env.Load = Load
	-- Config_Data picks Forever defaults from these client globals at load.
	if forever then env.WOW_PROJECT_CAMELOT, env.WOW_PROJECT_ID = 99, 99 end
	Load("Config_Data")
	assert(jj.IS_FOREVER == forever, "client detection picks the right defaults")
	local profile = jj.ConfigData.defaults.profile
	jj.ConfigModule = {
		Get = function(module, key) return (module and profile[module] or profile)[key] end,
		IsDebugMode = function() return false end,
		RegisterSettingListener = function() end,
	}
	env.settings = profile.merchant
	-- On by default on WoW Forever; the tests of the other rules run without it.
	env.leanBagsDefault, env.settings.leanBags = env.settings.leanBags, false
	Load("Utils")
	Load("ForeverReagents")
	Load("MarketEngine")
	Load("ItemEngine")
	Load("ClassSupplies")
	Load("SortEngine")
	Load("Core")
	jj.SetupEvents()
	env.jj = jj
	env.Fire = function(event, ...)
		for _, frame in ipairs(env.frames) do
			if frame.events[event] then frame.scripts.OnEvent(frame, event, ...) end
		end
	end
	env.Tick = function(maxDelay)
		local timers = env.timers
		env.timers = {}
		for _, timer in ipairs(timers) do
			if not timer.cancelled then
				if timer.delay <= (maxDelay or 0) then timer.callback()
				else env.timers[#env.timers + 1] = timer end
			end
		end
	end
	env.Accept = function()
		local popup = assert(env.popup, "expected confirmation")
		env.popup = nil
		env.hardware = true
		env.StaticPopupDialogs[popup.which].OnAccept({}, popup.data)
		env.hardware = false
	end
	env.Put = function(bag, slot, id, vendor, count, quality, maxStack, price)
		local link = "item:" .. id
		env.items[link] = {
			id = id, vendor = vendor, quality = quality or 0,
			maxStack = maxStack or 1, classID = 15,
		}
		env.prices[link] = price
		env.bags[bag][slot] = {
			itemID = id, hyperlink = link, stackCount = count or 1, quality = quality or 0,
			hasNoValue = vendor == 0,
		}
		env.sizes[bag] = math.max(env.sizes[bag], slot)
		return env.bags[bag][slot], env.items[link]
	end
	env.AddLoot = function(id, vendor, count, price)
		local link = "item:" .. id
		env.items[link] = { id = id, vendor = vendor, quality = 2, maxStack = 20, classID = 15 }
		env.prices[link] = price
		env.loot[1] = { link = link, count = count or 1 }
		return link
	end
	return env
end

local registered = {}
local tests = setmetatable({}, { __newindex = function(_, name, fn)
	assert(not registered[name], "duplicate test: " .. name)
	registered[name] = fn
end })
tests["Auctionator values whole stacks and uses one consistent value scale"] = function()
	local e = NewEnvironment()
	-- Both stacks must be junk on either client; this test is about value scale.
	e.settings.consumableItemKeepAbove = 200000
	local _, first = e.Put(0, 1, 1, 10, 10, 1, 20, 100)
	local _, second = e.Put(0, 2, 2, 50, 1, 1, 1, 200)
	first.classID, second.classID = 0, 0
	local link = e.AddLoot(3, 100, 1, 500)
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	assert(junk.itemID == 2 and junk.value == 200 and junk.lootValue == 500)
end
tests["TSM vendor price is not an auction price, so unpriced items stay unknown"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 100, 1, 2)
	e.TSM_API = { GetCustomPriceValue = function(source) if source == "vendorsell" then return 100 end end }
	e.jj.MarketEngine.ClearCache()
	local price, source = e.jj.MarketEngine.GetPrice("item:1")
	assert(price == 0 and source == "no_data")
	e.prices["item:1"] = 5000
	e.jj.MarketEngine.ClearCache()
	price, source = e.jj.MarketEngine.GetPrice("item:1")
	assert(price == 5000 and source == "auctionator")
end
tests["grey AH listings cannot inflate the value of trash being discarded"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1, 10, 0, 20, 100)
	e.Put(0, 2, 2, 50)
	local link = e.AddLoot(3, 100)
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	assert(junk.itemID == 1 and junk.value == 10)
end
tests["grey incoming loot uses vendor value even with an inflated AH listing"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 50)
	local link = e.AddLoot(2, 1, 1, 100000)
	e.items[link].quality = 0
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	e.items[link].vendor = 100
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	assert(junk.lootValue == 100)
end
tests["cleanup ignores grey AH listings for candidates and the inventory average"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1, 1, 0, 1, 100000)
	e.Put(0, 2, 2, 1000, 1, 0, 20, 1000000)
	local junk, report = e.jj.ItemEngine.FindLowestValueJunkForCleanup()
	assert(junk and junk.itemID == 1 and junk.value == 1)
	assert(report.average == 500.5 and report.cutoff == 25.025)
end
tests["strictly greater loot value, bound valuation and unknown prices"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 100)
	local link = e.AddLoot(2, 100)
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	local slot, item = e.Put(0, 1, 1, 20, 1, 1)
	item.classID = e.jj.ITEM_CLASS.GEM -- Forever keeps soulbound consumables
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	slot.bound = true
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	assert(junk.value == 20)
	e.items[link].bindType = 1
	e.prices[link] = 10000
	e.jj.MarketEngine.ClearCache()
	assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1).lootValue == 100)
end
tests["quest loot takes priority and swaps the lowest eligible junk regardless of value"] = function()
	for _, questType in ipairs({ "flag", "questID", "class", "bind" }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 200)
		e.Put(0, 2, 2, 50)
		e.Put(0, 3, 3, 1).quest = true
		e.AddLoot(4, 0)
		e.items["item:5"] = { id = 5, vendor = 10000, quality = 2, maxStack = 1, classID = 15 }
		e.loot[2] = { link = "item:5", count = 1 }
		if questType == "flag" then e.loot[1].quest = true
		elseif questType == "questID" then e.loot[1].questID = 42
		elseif questType == "class" then e.items["item:4"].classID = e.jj.ITEM_CLASS.QUESTITEM
		else e.items["item:4"].bindType = e.jj.BIND_TYPE.QUEST end
		e.settings.replaceJunkWhenFull = true
		e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		e.Tick()
		assert(e.popup and e.popup.data.lootSlot == 1 and e.popup.data.junk.itemID == 2, questType)
		assert(e.popup.text:find("quest item", 1, true) and e.deleted == 0, questType)
		e.Accept()
		assert(e.deleted == 1 and e.bags[0][3], questType)
		e.Fire("BAG_UPDATE_DELAYED")
		assert(e.lastLootedSlot == 1, questType)
	end
end
tests["quest loot swap rechecks quest status and protections on confirmation"] = function()
	for _, change in ipairs({ "quest status", "keep" }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 50)
		e.AddLoot(2, 0)
		e.loot[1].quest = true
		e.settings.replaceJunkWhenFull = true
		e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		e.Tick()
		assert(e.popup, change)
		if change == "quest status" then e.loot[1].quest = nil
		else e.settings.forceKeepItems[1] = true end
		e.Accept()
		assert(e.deleted == 0 and e.bags[0][1], change)
	end
end
tests["quest loot can replace non-junk while respecting explicit protections and unknown prices"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 2, 1, 1, 1)
	e.Put(0, 2, 2, 10, 1, 1, 1, 100)
	e.Put(0, 3, 3, 1, 1, 1, 1, 20)
	for id = 1, 3 do e.items["item:" .. id].classID = e.jj.ITEM_CLASS.CONSUMABLE end
	e.settings.forceKeepItems[3] = true
	local link = e.AddLoot(4, 0)
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	local candidate = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, true))
	assert(candidate.itemID == 2 and candidate.value == 100)
	e.loot[1].quest = true
	e.settings.replaceJunkWhenFull = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	assert(e.popup and e.popup.data.junk.itemID == 2)
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1 and e.bags[0][1] and e.bags[0][3] and e.lastLootedSlot == 1)
end
tests["quest loot never replaces protected items"] = function()
	for _, protection in ipairs({ "locked", "keep", "bag", "quest", "refund", "trade", "set", "account", "specialty" }) do
		local e = NewEnvironment()
		local slot, item = e.Put(0, 1, 1, 1)
		if protection == "locked" then slot.isLocked = true
		elseif protection == "keep" then e.settings.forceKeepItems[1] = true
		elseif protection == "bag" then e.keptBags[0] = true
		elseif protection == "quest" then slot.quest = true
		elseif protection == "refund" then slot.refund = true
		elseif protection == "trade" then slot.tradeTimer = true
		elseif protection == "set" then e.setItems[1] = 1
		elseif protection == "account" then item.bindType = e.jj.BIND_TYPE.ACCOUNT
		elseif protection == "specialty" then e.families[0] = 32 end
		local link = e.AddLoot(2, 0)
		assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, true), protection)
	end
end
tests["worthless greys are eligible without changing merchant markers"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 0)
	local link = e.AddLoot(2, 100)
	assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1).value == 0)
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1))
end
tests["item protections and unusable bag slots prevent destruction"] = function()
	for _, protection in ipairs({ "locked", "keep", "bag", "quest", "refund", "trade", "set", "account", "specialty" }) do
		local e = NewEnvironment()
		local slot, item = e.Put(0, 1, 1, 0)
		local link = e.AddLoot(2, 100)
		if protection == "locked" then slot.isLocked = true
		elseif protection == "keep" then e.settings.forceKeepItems[1] = true
		elseif protection == "bag" then e.keptBags[0] = true
		elseif protection == "quest" then slot.quest = true
		elseif protection == "refund" then slot.refund = true
		elseif protection == "trade" then slot.tradeTimer = true
		elseif protection == "set" then e.setItems[1] = 1; e.settings.forceSellItems[1] = true
		elseif protection == "account" then item.bindType = e.jj.BIND_TYPE.ACCOUNT
		elseif protection == "specialty" then e.families[0] = 32 end
		assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1), protection)
	end
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.sizes[0] = 2
	local link = e.AddLoot(2, 100)
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1))
	e.sizes[0] = 1
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 21))
end
tests["5% and 10% cleanup thresholds exclude stackables and respect strict boundaries"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 40)
	e.Put(0, 2, 2, 50)
	e.Put(0, 3, 3, 80)
	e.Put(0, 4, 4, 100)
	e.Put(0, 5, 5, 4730, 1, 0, 20)
	local junk, report = e.jj.ItemEngine.FindLowestValueJunkForCleanup()
	assert(junk.itemID == 1 and report.average == 1000 and report.cutoff == 50 and report.count == 1)
	e.settings.cleanupValuePercent = 10
	junk, report = e.jj.ItemEngine.FindLowestValueJunkForCleanup()
	assert(report.cutoff == 100 and report.count == 3)
	e.bags[0][1] = nil
	junk, report = e.jj.ItemEngine.FindLowestValueJunkForCleanup(50)
	assert(not junk and report.cutoff == 50)
end
tests["optional grey stack cleanup uses whole-stack value and handles a zero average"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1, 10, 0, 20)
	e.Put(0, 2, 2, 1000, 1, 0, 1)
	assert(not e.jj.ItemEngine.FindLowestValueJunkForCleanup())
	e.settings.cleanupGreyStacks = true
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForCleanup())
	assert(junk.itemID == 1 and junk.value == 10 and junk.stackCount == 10)
	e.jj.StartJunkCleanup()
	assert(e.popup and e.popup.text:find("x10", 1, true))
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1)
	local empty = NewEnvironment()
	empty.Put(0, 1, 1, 0)
	local zero, report = empty.jj.ItemEngine.FindLowestValueJunkForCleanup()
	assert(zero and zero.value == 0 and report.cutoff == 0)
end
tests["grey stack cleanup respects protections and rechecks the full stack"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1, 2, 0, 20)
	e.Put(0, 2, 2, 1000)
	e.settings.cleanupGreyStacks = true
	e.settings.forceKeepItems[1] = true
	assert(not e.jj.ItemEngine.FindLowestValueJunkForCleanup())
	e.settings.forceKeepItems[1] = nil
	e.jj.StartJunkCleanup()
	assert(e.popup and e.popup.data.junk.stackCount == 2)
	e.bags[0][1].stackCount = 3
	e.Accept()
	assert(e.deleted == 0 and e.bags[0][1].stackCount == 3)
end
tests["nearly full bags never offer a cleanup on their own, even with an old saved opt-in"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 0)
	e.Put(0, 2, 2, 1000)
	e.sizes[0] = 4
	e.settings.proactiveCleanup = true
	e.Fire("BAG_UPDATE_DELAYED")
	e.Fire("LOOT_CLOSED")
	assert(not e.popup and e.deleted == 0)
end
tests["full bag error without loot offers a revalidated manual retry"] = function()
	for _, change in ipairs({ "none", "keep", "free", "loot" }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 1, 2, 0, 20)
		e.settings.replaceJunkWhenFull = true
		e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		e.Tick()
		for _ = 1, 5 do e.Tick(0.1) end
		assert(e.popup and e.popup.which == "JUSTJUNK_MAKE_ROOM" and e.deleted == 0, change)
		if change == "keep" then e.settings.forceKeepItems[1] = true
		elseif change == "free" then e.sizes[0] = 2
		elseif change == "loot" then e.AddLoot(2, 100) end
		e.Accept()
		if change == "none" then
			e.Fire("BAG_UPDATE_DELAYED")
			assert(e.deleted == 1 and e.lootAttempts == 0 and e.messages[#e.messages]:find("Retry looting manually"))
		else
			assert(e.deleted == 0 and e.bags[0][1], change)
		end
	end
end
tests["alternate full-bag errors trigger the no-loot fallback"] = function()
	for _, message in ipairs({ "No loot space", "Inventory is full." }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 1)
		e.settings.replaceJunkWhenFull = true
		e.Fire("UI_ERROR_MESSAGE", 1, message)
		e.Tick()
		for _ = 1, 5 do e.Tick(0.1) end
		assert(e.popup and e.popup.which == "JUSTJUNK_MAKE_ROOM" and e.deleted == 0, message)
	end
end
tests["gear scoring and stackability protect cleanup items on both clients"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local slot, item = e.Put(0, 1, 1, 1, 1, 2)
		item.classID, item.equipSlot, slot.bound = 4, "INVTYPE_HEAD", true
		item.level = 100
		e.Put(0, 2, 2, 10000, 1, 0, 20)
		if forever then
			e.JustQuest = { GearScoring = { version = 1, EvaluateItem = function()
				return { status = "upgrade", isUpgrade = true }
			end } }
		end
		assert(not e.jj.ItemEngine.FindLowestValueJunkForCleanup())
	end
end
tests["full bag errors defer until the loot hook and delete only on confirmation"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.errorDuringLoot = true
	e.LootSlot(1)
	e.Tick()
	assert(not e.popup and e.deleted == 0)
	e.settings.replaceJunkWhenFull = true
	e.LootSlot(1)
	e.Tick()
	assert(e.popup and e.popup.text:find("item:2") and e.deleted == 0)
	e.errorDuringLoot = false
	e.Accept()
	assert(e.deleted == 1 and e.lootAttempts == 2)
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.lootAttempts == 3 and e.lastLootedSlot == 1)
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.lootAttempts == 3)
end
tests["stale loot confirmations, cursor conflicts, combat and disabled settings abort"] = function()
	for _, change in ipairs({ "loot", "quantity", "junk", "price", "cursor", "combat", "disabled", "keep" }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 1)
		e.AddLoot(2, 100)
		e.settings.replaceJunkWhenFull = true
		e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		e.Tick()
		assert(e.popup)
		if change == "loot" then e.loot[1] = nil
		elseif change == "quantity" then e.loot[1].count = 2
		elseif change == "junk" then e.Put(0, 1, 3, 1)
		elseif change == "price" then e.prices["item:2"] = 200; e.jj.MarketEngine.ClearCache()
		elseif change == "cursor" then e.cursor = e.bags[0][1]
		elseif change == "combat" then e.combat = true
		elseif change == "disabled" then e.settings.replaceJunkWhenFull = false
		elseif change == "keep" then e.settings.forceKeepItems[1] = true end
		e.Accept()
		assert(e.deleted == 0 and e.lootAttempts == 0, change)
	end
end
tests["cleanup confirms one item per click, rescans and never deletes stackables"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 0)
	e.Put(0, 2, 2, 1)
	e.Put(0, 3, 3, 10000, 1, 0, 20)
	e.jj.StartJunkCleanup()
	assert(e.popup and e.deleted == 0)
	e.Accept()
	assert(e.deleted == 1)
	e.Fire("BAG_UPDATE_DELAYED")
	e.Tick()
	assert(e.popup and e.deleted == 1)
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	e.Tick()
	assert(e.deleted == 2 and not e.popup and e.bags[0][3])
end
tests["failed deletion restores junk and stops retrying"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 0)
	e.Put(0, 2, 2, 10000, 1, 0, 20)
	e.deleteFailure = true
	e.jj.StartJunkCleanup()
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	e.Tick(3)
	assert(e.deleted == 0 and e.bags[0][1] and not e.cursor and not e.popup)
	assert(e.messages[#e.messages]:find("deletion failed"))
end
tests["native auto-loot can make room when multiple loot items remain"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.items["item:3"] = { id = 3, vendor = 200, quality = 2, maxStack = 1, classID = 15 }
	e.loot[2] = { link = "item:3", count = 1 }
	e.settings.replaceJunkWhenFull = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_LOOT_BAG_FULL)
	e.Tick()
	assert(e.popup and e.popup.data.lootSlot == 2 and e.deleted == 0)
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1 and e.lastLootedSlot == 2)
end
tests["locked loot never triggers a destructive offer"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.loot[1].locked = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_BAG_FULL)
	e.Tick()
	assert(not e.popup and e.deleted == 0)
end
tests["loot window opening detects full bags without an error event or hooked LootSlot call"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.Fire("LOOT_OPENED")
	e.Tick(0.25)
	assert(e.popup and e.deleted == 0 and e.lootAttempts == 0)
end
tests["deferred loot window checks do not survive closing the loot window"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.Fire("LOOT_OPENED")
	e.Fire("LOOT_CLOSED")
	e.Tick(0.25)
	assert(not e.popup and e.deleted == 0)
end
tests["loot slot renumbering keeps the selected item confirmation valid"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.items["item:3"] = { id = 3, vendor = 200, quality = 2, maxStack = 1, classID = 15 }
	e.loot[2] = { link = "item:3", count = 1 }
	e.settings.replaceJunkWhenFull = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	assert(e.popup and e.popup.data.lootSlot == 2)
	e.loot[1], e.loot[2] = e.loot[2], nil
	e.Fire("LOOT_SLOT_CLEARED", 2)
	assert(e.popup and e.popup.data.lootSlot == 1 and e.deleted == 0)
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1 and e.lastLootedSlot == 1)
end
tests["confirmation rechecks item identity if the selected loot moves without a clear event"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	e.loot[2], e.loot[1] = e.loot[1], { link = "item:3", count = 1 }
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1 and e.lastLootedSlot == 2)
end
tests["transiently locked loot is retried without deleting while it is locked"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.loot[1].locked = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	assert(not e.popup and e.deleted == 0)
	e.loot[1].locked = false
	e.Tick(0.1)
	assert(e.popup and e.deleted == 0)
end
tests["permanently unreadable loot stops retrying and logs the actual slot state"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.jj.ConfigModule.IsDebugMode = function() return true end
	e.loot[1].locked = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	for _ = 1, 5 do e.Tick(0.1) end
	assert(not e.popup and e.deleted == 0 and #e.timers == 0)
	assert(e.messages[#e.messages]:find("locked=true"))
end
tests["externally hidden confirmations cannot leave Make Room stuck waiting forever"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	local popup = assert(e.popup)
	e.StaticPopupDialogs[popup.which].OnHide({ IsShown = function() return false end }, popup.data)
	e.popup = nil
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	assert(e.popup and e.deleted == 0)
end
tests["Make Room's Destroy still works after the interface was hidden and shown again"] = function()
	local hidden = { IsShown = function() return true end }
	for _, which in ipairs({ "JUSTJUNK_REPLACE_LOOT", "JUSTJUNK_MAKE_ROOM" }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 1)
		if which == "JUSTJUNK_REPLACE_LOOT" then e.AddLoot(2, 100) end
		e.settings.replaceJunkWhenFull = true
		e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		e.Tick()
		for _ = 1, 6 do e.Tick(0.1) end
		local popup = assert(e.popup, which)
		assert(popup.which == which, popup.which)
		e.StaticPopupDialogs[which].OnHide(hidden, popup.data)
		e.Accept()
		assert(e.deleted == 1, which)
	end
end
tests["cleanup destroys nothing when another item ends up on the cursor"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 0)
	e.Put(0, 2, 2, 10000, 1, 0, 20)
	local pickup = e.C_Container.PickupContainerItem
	e.C_Container.PickupContainerItem = function() pickup(0, 2) end
	e.jj.StartJunkCleanup()
	e.Accept()
	assert(e.deleted == 0 and e.bags[0][1] and e.bags[0][2] and not e.cursor)
end
tests["an externally hidden cleanup confirmation does not block the next one"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 0)
	e.Put(0, 2, 2, 1000)
	e.jj.StartJunkCleanup()
	local popup = assert(e.popup)
	local onHide = e.StaticPopupDialogs[popup.which].OnHide
	-- The interface is hidden with the dialog open: Destroy still works once it is back.
	onHide({ IsShown = function() return true end }, popup.data)
	e.jj.StartJunkCleanup()
	assert(e.popup == popup and e.messages[#e.messages]:find("Finish or cancel", 1, true), e.messages[#e.messages])
	onHide({ IsShown = function() return false end }, popup.data)
	e.popup = nil
	e.jj.StartJunkCleanup()
	assert(e.popup and e.deleted == 0, "cleanup can be started again")
	-- The dialog also hides after Destroy is clicked; that one still waits for its bag update.
	popup = e.popup
	e.Accept()
	e.StaticPopupDialogs[popup.which].OnHide({ IsShown = function() return false end }, popup.data)
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1 and e.messages[#e.messages]:find("^|cff00ccffJustJunk:|r Destroyed"), e.messages[#e.messages])
end
local function LoadJustLoot(e)
	e.PlaySound = function() end
	e.PlaySoundFile = function() end
	e.MuteSoundFile = function(id) e.mutedSounds[id] = true end
	e.UnmuteSoundFile = function(id) e.mutedSounds[id] = nil end
	e.IsModifiedClick = function() return false end
	e.SlashCmdList = {}
	-- autoConfirmBind as JustLoot's defaults set it: without it a loot is never hidden.
	e.JustLootSettings = { enabled = true, autoConfirmBind = true }
	e.mutedSounds = {}
	e.errorsVisible = true -- UIErrorsFrame's OnLoad registers UI_ERROR_MESSAGE
	e.UIErrorsFrame = {
		RegisterEvent = function() e.errorsVisible = true end,
		UnregisterEvent = function() e.errorsVisible = false end,
		IsEventRegistered = function(_, event) return event == "UI_ERROR_MESSAGE" and e.errorsVisible end,
		AddMessage = function() end,
	}
	-- Blizzard's LootFrame listens to LOOT_OPENED from its OnLoad; JustLoot may take it per loot.
	e.lootFrameEvents = { LOOT_OPENED = true, LOOT_CLOSED = true }
	e.C_Timer.After = function(delay, callback) e.C_Timer.NewTimer(delay, callback) end
	e.LootFrame = {
		RegisterEvent = function(_, event) e.lootFrameEvents[event] = true end,
		UnregisterEvent = function(_, event) e.lootFrameEvents[event] = nil end,
		IsEventRegistered = function(_, event) return e.lootFrameEvents[event] == true end,
		Show = function() e.lootFrameVisible = true end,
		Hide = function()
			e.lootFrameVisible = false
			if e.closeOnHide then e.CloseLoot() end
		end,
		IsShown = function() return e.lootFrameVisible end,
	}
	e.CloseLoot = function()
		e.closedLoot = (e.closedLoot or 0) + 1
		e.loot = {}
		e.Fire("LOOT_CLOSED")
	end
	local chunk = assert(loadfile("..\\JustLoot\\JustLoot.lua"))
	setfenv(chunk, e)
	-- JustLoot's event frame is the first one the file creates; later frames (a debug probe)
	-- must not be mistaken for it.
	local firstFrame = #e.frames + 1
	chunk()
	return e.frames[firstFrame]
end
tests["JustLoot requests money and currency and waits for them to clear"] = function()
	local e = NewEnvironment()
	e.loot[1] = { type = e.Enum.LootSlotType.Money, count = 0 }
	e.loot[2] = { type = e.Enum.LootSlotType.Currency, count = 1 }
	e.AddLoot(3, 100)
	e.loot[3], e.loot[1] = e.loot[1], { type = e.Enum.LootSlotType.Money, count = 0 }
	LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(e.lootAttempts == 3)
	e.loot[3] = nil
	e.Fire("LOOT_SLOT_CLEARED", 3)
	assert(not e.closedLoot)
	e.loot[2] = nil
	e.Fire("LOOT_SLOT_CLEARED", 2)
	assert(not e.closedLoot)
	e.loot[1] = nil
	e.Fire("LOOT_SLOT_CLEARED", 1)
	assert(e.closedLoot == 1)
end
tests["JustLoot skips empty slots efficiently without an unbounded scan"] = function()
	local e = NewEnvironment()
	e.AddLoot(1, 100)
	e.GetNumLootItems = function() return 20 end
	local checks = 0
	local slotType = e.GetLootSlotType
	e.GetLootSlotType = function(slot) checks = checks + 1; return slotType(slot) end
	local justLoot = LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(checks == 12 and e.lootAttempts == 0)
	checks = 0
	justLoot.scripts.OnUpdate(justLoot, 0.016)
	assert(checks == 9 and e.lootAttempts == 1 and e.lastLootedSlot == 1)
end
tests["auto loot prioritizes quests and stack value before cheaper loot"] = function()
	local e = NewEnvironment()
	e.items["item:1"] = { id = 1, vendor = 100, quality = 1, maxStack = 20, classID = 15 }
	e.items["item:2"] = { id = 2, vendor = 1, quality = 1, maxStack = 20, classID = 15 }
	e.items["item:3"] = { id = 3, vendor = 0, quality = 1, maxStack = 20, classID = 15 }
	e.items["item:4"] = { id = 4, vendor = 2, quality = 1, maxStack = 20, classID = 15 }
	e.prices["item:4"] = 1000
	e.loot[1] = { link = "item:1", count = 2 }
	e.loot[2] = { link = "item:2", count = 1 }
	e.loot[3] = { link = "item:3", count = 1, quest = true }
	e.loot[4] = { link = "item:4", count = 1 }
	local attempted = {}
	e.LootSlot = function(slot) attempted[#attempted + 1] = slot end
	local justLoot = LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(attempted[1] == 3 and attempted[2] == 4 and attempted[3] == 1)
	justLoot.scripts.OnUpdate(justLoot, 0.01)
	assert(attempted[4] == 2)
end
tests["auto loot prioritizes quest and vendor value without a pricing addon"] = function()
	local e = NewEnvironment()
	e.JustJunk = nil
	e.items["item:1"] = { id = 1, vendor = 100, quality = 1, maxStack = 20, classID = 15 }
	e.items["item:2"] = { id = 2, vendor = 0, quality = 1, maxStack = 20, classID = 12 }
	e.items["item:3"] = { id = 3, vendor = 10, quality = 1, maxStack = 20, classID = 15 }
	e.loot[1] = { link = "item:1", count = 1 }
	e.loot[2] = { link = "item:2", count = 1 }
	e.loot[3] = { link = "item:3", count = 1 }
	local attempted = {}
	e.LootSlot = function(slot) attempted[#attempted + 1] = slot end
	LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(attempted[1] == 2 and attempted[2] == 1 and attempted[3] == 3)
end
tests["auto loot preserves money and handles empty slots"] = function()
	local e = NewEnvironment()
	e.items["item:1"] = { id = 1, vendor = 0, quality = 1, maxStack = 1, classID = 12 }
	e.loot[1] = { link = "item:1", count = 1 }
	e.loot[2] = { count = 100, slotType = e.Enum.LootSlotType.Money }
	local attempted = {}
	e.LootSlot = function(slot) attempted[#attempted + 1] = slot end
	LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(attempted[1] == 2 and attempted[2] == 1)
end
tests["auto loot skips stale queue slots after loot renumbering"] = function()
	local e = NewEnvironment()
	for i = 1, 4 do
		e.items["item:" .. i] = { id = i, vendor = 10 * i, quality = 0, maxStack = 1, classID = 15 }
		e.loot[i] = { link = "item:" .. i, count = 1 }
	end
	local attempted = {}
	e.LootSlot = function(slot) attempted[#attempted + 1] = e.loot[slot].link end
	local justLoot = LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(#attempted == 3 and attempted[1] == "item:4" and attempted[3] == "item:2")
	e.loot[1] = { link = "item:2", count = 1 }
	justLoot.scripts.OnUpdate(justLoot, 0.01)
	assert(#attempted == 3)
	justLoot.scripts.OnUpdate(justLoot, 0.2)
	assert(#attempted > 3)
end
tests["JustLoot hands off full bags after stopping"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.items["item:3"] = { id = 3, vendor = 200, quality = 2, maxStack = 1, classID = 15 }
	e.loot[2] = { link = "item:3", count = 1 }
	e.settings.replaceJunkWhenFull = true
	local justLoot = LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(justLoot.scripts.OnUpdate and not e.errorsVisible and e.lootAttempts == 2)
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	assert(not justLoot.scripts.OnUpdate and e.errorsVisible)
	assert(not next(e.mutedSounds))
	e.Tick()
	assert(e.popup and e.popup.data.lootSlot == 2 and e.deleted == 0)
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1 and e.lastLootedSlot == 2 and e.lootAttempts == 3)
end
tests["a hidden loot that hits full bags closes, and Make Room is offered when it is looted again"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.sizes[0] = 2
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	LoadJustLoot(e)
	e.Fire("LOOT_READY")
	assert(not e.lootFrameEvents.LOOT_OPENED, "free space for the loot: no window")
	e.Fire("LOOT_OPENED")
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	assert(e.closedLoot == 1 and e.errorsVisible and e.lootFrameEvents.LOOT_OPENED)
	e.Tick()
	assert(not e.popup, "the loot is closed: nothing to make room for yet")
	e.Put(0, 2, 3, 1)
	e.AddLoot(2, 100)
	e.Fire("LOOT_READY")
	assert(e.lootFrameEvents.LOOT_OPENED, "looted again: Blizzard's window shows the rest")
	e.Fire("LOOT_OPENED")
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	assert(e.closedLoot == 1, "a loot with its window is left open")
	e.Tick()
	assert(e.popup and e.popup.data.lootSlot == 1 and e.deleted == 0)
end
tests["JustLoot stalled timeout hands off even without a bags-full error event"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	local justLoot = LoadJustLoot(e)
	e.Fire("LOOT_READY")
	justLoot.scripts.OnUpdate(justLoot, 0.6)
	assert(not justLoot.scripts.OnUpdate and e.errorsVisible)
	e.Tick()
	assert(e.popup and e.deleted == 0)
end
tests["Make Room waits for JustLoot to stop before offering to free a slot"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	local justLoot = LoadJustLoot(e)
	e.Fire("LOOT_OPENED")
	e.Tick(0.25)
	assert(justLoot.scripts.OnUpdate and not e.popup and e.deleted == 0)
	justLoot.scripts.OnUpdate(justLoot, 0.6)
	e.Tick()
	assert(e.popup and e.deleted == 0)
end
tests["JustLoot never hides an already visible loot frame and closes the session under Make Room"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	local justLoot = LoadJustLoot(e)
	e.closeOnHide, e.lootFrameVisible = true, true
	e.Fire("LOOT_OPENED")
	assert(not e.closedLoot and e.GetNumLootItems() == 1 and e.lootFrameVisible)
	justLoot.scripts.OnUpdate(justLoot, 0.6)
	e.Tick()
	assert(e.popup and not e.closedLoot and e.deleted == 0)
end
tests["repeated loot-open events cannot restart JustLoot while Make Room waits for confirmation"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	local justLoot = LoadJustLoot(e)
	e.closeOnHide = true
	e.Fire("LOOT_READY")
	justLoot.scripts.OnUpdate(justLoot, 0.6)
	e.Tick()
	assert(e.popup and not justLoot.scripts.OnUpdate)
	local attempts = e.lootAttempts
	e.Fire("LOOT_OPENED")
	e.Fire("LOOT_READY")
	e.Tick(0.25)
	assert(e.popup and not e.closedLoot and not justLoot.scripts.OnUpdate and e.lootAttempts == attempts)
	e.Accept()
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.deleted == 1 and e.lastLootedSlot == 1)
end
tests["an immediate full-bag failure cannot restart JustLoot after its handoff"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.settings.replaceJunkWhenFull = true
	e.JustLootSettings = { enabled = true, muteSounds = true }
	local justLoot = LoadJustLoot(e)
	e.JustLootSettings.muteSounds = true
	e.errorDuringLoot = true
	e.Fire("LOOT_READY")
	assert(not justLoot.scripts.OnUpdate and e.errorsVisible and not next(e.mutedSounds))
	e.Tick()
	assert(e.popup and e.deleted == 0)
end
tests["JustLoot handoff stays optional and does not offer deletion with free bag space"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.AddLoot(2, 100)
	e.sizes[0] = 2
	e.settings.replaceJunkWhenFull = true
	local justLoot = LoadJustLoot(e)
	e.Fire("LOOT_READY")
	justLoot.scripts.OnUpdate(justLoot, 5.1) -- a hidden loot waits longer on a stall
	e.Tick()
	assert(not e.popup and e.deleted == 0)
	e.JustJunk = nil
	e.Fire("LOOT_CLOSED")
	-- With a free slot for it JustLoot hid that loot, so the stall closed it: open it again.
	e.AddLoot(2, 100)
	e.Fire("LOOT_READY")
	justLoot.scripts.OnUpdate(justLoot, 0.6)
	assert(e.errorsVisible)
end
tests["loot data arriving after the stalled check can produce the replacement prompt"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	local link = e.AddLoot(2, 100)
	e.items[link].uncached = true
	e.settings.replaceJunkWhenFull = true
	e.Fire("LOOT_OPENED")
	e.Tick(0.25)
	assert(not e.popup)
	e.items[link].uncached = false
	e.Fire("GET_ITEM_INFO_RECEIVED", 2, true)
	e.Tick(0.1)
	assert(e.popup and e.deleted == 0)
end
tests["auto-loot batches prioritize valuable attempted loot instead of the last cheap item"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 50)
	e.AddLoot(2, 100)
	e.items["item:3"] = { id = 3, vendor = 10, quality = 2, maxStack = 1, classID = 15 }
	e.loot[2] = { link = "item:3", count = 1 }
	e.settings.replaceJunkWhenFull = true
	e.errorDuringLoot = true
	e.LootSlot(1)
	e.LootSlot(2)
	e.Tick()
	assert(e.popup and e.popup.data.lootSlot == 1 and e.deleted == 0)
end
tests["cancel, loot closure and addon disable cancel pending destruction"] = function()
	for _, action in ipairs({ "cancel", "close", "disable" }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 0)
		e.AddLoot(2, 100)
		e.settings.replaceJunkWhenFull = true
		e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		e.Tick()
		local popup = assert(e.popup)
		if action == "cancel" then
			e.StaticPopupDialogs[popup.which].OnCancel({}, popup.data)
		elseif action == "close" then
			e.Fire("LOOT_CLOSED")
		else
			e.jj.ConfigData.defaults.profile.enabled = false
			e.jj.SetupEvents()
		end
		e.hardware = true
		e.StaticPopupDialogs[popup.which].OnAccept({}, popup.data)
		e.hardware = false
		e.Tick(3)
		assert(e.deleted == 0 and not e.popup, action)
	end
end
tests["uncached inventory and unknown stack size prevent cleanup"] = function()
	for _, state in ipairs({ "uncached", "stackUnknown" }) do
		local e = NewEnvironment()
		local _, item = e.Put(0, 1, 1, 0)
		e.Put(0, 2, 2, 10000, 1, 0, 20)
		if state == "uncached" then item.uncached = true else item.maxStack = nil end
		e.jj.StartJunkCleanup()
		assert(not e.popup and e.deleted == 0 and e.messages[#e.messages]:find("still loading"))
	end
end
tests["cleanup settings persist and the slash command starts the review"] = function()
	local e = NewEnvironment()
	e.SlashCmdList = {}
	e.Load("Config_UI")
	e.Load("Config_Core")
	e.jj.ConfigModule.Initialize()
	local behavior = e.jj.ConfigUI.CreateSellingOptions().args.behavior.args
	assert(behavior.cleanupValuePercent.get() == 5)
	behavior.cleanupValuePercent.set({}, 10)
	assert(e.JustJunkDB.merchant.cleanupValuePercent == 10)
	e.Put(0, 1, 1, 0)
	e.Put(0, 2, 2, 10000, 1, 0, 20)
	e.SlashCmdList.JUSTJUNK("cleanup")
	assert(e.popup and e.deleted == 0)
	e.jj.ConfigModule.Set(nil, "enabled", false)
	assert(not e.popup and e.deleted == 0)
end

local function LoadRealConfig(e)
	e.SlashCmdList = {}
	e.Load("Config_UI")
	e.Load("Config_Core")
	e.jj.ConfigModule.Initialize()
	e.settings = e.jj.db.profile.merchant
end

tests["bag markers repaint with a changed setting"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.Load("BagMarkers")
	e.jj.BagMarkers.Initialize()
	e.Put(0, 1, 1, 10)
	assert(e.jj.ItemEngine.ShouldSellBagSlot(0, 1))
	local marked
	e.jj.BagMarkers.UpdateAll = function() marked = e.jj.ItemEngine.ShouldSellBagSlot(0, 1) end
	e.jj.ConfigModule.Set("merchant", "sellGreyJunk", false)
	assert(marked == false, "repainted with the old setting")
end

-- One bag frame with a button per bag 0 slot; created counts the overlay textures made.
local function AddBagFrame(e)
	local bagFrame = { created = 0, buttons = {} }
	local function NewTexture()
		local texture = { SetShown = function(self, shown) self.shown = shown end }
		texture.Hide = function(self) self.shown = false end
		return setmetatable(texture, { __index = function() return function() end end })
	end
	for slot = 1, e.sizes[0] do
		bagFrame.buttons[slot] = {
			IsShown = function() return true end,
			GetSlotAndBagID = function() return slot, 0 end,
			CreateTexture = function(self)
				bagFrame.created = bagFrame.created + 1
				local texture = NewTexture()
				self.coin = self.coin or texture -- the coin is made first
				return texture
			end,
		}
	end
	bagFrame.EnumerateValidItems = function(self) return ipairs(self.buttons) end
	e.ContainerFrame1 = bagFrame
	return bagFrame
end

tests["bag markers follow the main switch"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.Put(0, 1, 1, 10)
	local bagFrame = AddBagFrame(e)
	e.jj.ConfigModule.Set(nil, "enabled", false)
	e.Load("BagMarkers")
	e.jj.BagMarkers.Initialize()
	assert(bagFrame.created == 0, "no overlays are made while markers are off")
	e.jj.ConfigModule.Set(nil, "enabled", true)
	assert(bagFrame.buttons[1].coin.shown == true, "marked once JustJunk is on")
	e.jj.ConfigModule.Set(nil, "enabled", false)
	assert(bagFrame.buttons[1].coin.shown == false, "unmarked once JustJunk is off")
end

-- The addon as loaded in game on an AceDB stub. Returns the environment and a function that
-- switches to another profile the way AceDB does: the profile is replaced, then callbacks run.
local function ProfileEnvironment(extraModule)
	local e = NewEnvironment()
	local db, callbacks = nil, {}
	local function WithDefaults(profile)
		return e.jj.Utils.TableMerge(profile, e.jj.ConfigData.defaults.profile)
	end
	e.LibStub = function(name)
		if name ~= "AceDB-3.0" then return nil end
		return { New = function()
			db = { profile = WithDefaults({}), global = {} }
			db.RegisterCallback = function(_, event, callback) callbacks[event] = callback end
			return db
		end }
	end
	e.SlashCmdList = {}
	e.Load("Config_UI")
	e.Load("Config_Core")
	if extraModule then e.Load(extraModule) end
	e.Fire("ADDON_LOADED", "JustJunk")
	return e, function(profile)
		db.profile = WithDefaults(profile)
		if callbacks.OnProfileChanged then callbacks.OnProfileChanged("OnProfileChanged", db, "Other") end
	end
end

tests["a profile switch applies the new profile's keep list and debug mode at once"] = function()
	local e, Switch = ProfileEnvironment()
	e.Put(0, 1, 1, 10)
	assert(e.jj.ItemEngine.ShouldSellBagSlot(0, 1))
	Switch({ debugMode = true, merchant = { forceKeepItems = { [1] = true } } })
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1), "still judged by the old profile")
	assert(e.jj.ConfigModule.IsDebugMode() == true)
end

tests["a new price source clears cached prices before the bag markers repaint"] = function()
	local e = ProfileEnvironment("BagMarkers")
	local order = {}
	e.jj.MarketEngine.ClearCache = function() order[#order + 1] = "clear" end
	e.jj.BagMarkers.UpdateAll = function() order[#order + 1] = "repaint" end
	e.jj.ConfigModule.Set("merchant", "preferredPricingSource", "oribos")
	assert(table.concat(order, ",") == "clear,repaint", table.concat(order, ","))
end

tests["a profile switch stops a sale the new profile does not allow"] = function()
	for _, profile in ipairs({ { merchant = { enabled = false } }, { enabled = false } }) do
		local e, Switch = ProfileEnvironment()
		local sold = 0
		e.MerchantFrame = { IsShown = function() return true end }
		e.jj.ItemEngine.SellNextItem = function() sold = sold + 1; return true end
		e.Fire("MERCHANT_SHOW")
		e.Tick(1); e.Tick(1)
		assert(sold == 1, "selling had started")
		Switch(profile)
		e.Tick(1); e.Tick(1)
		assert(sold == 1, "kept selling after the switch")
	end
end
tests["repair funding handles unlimited guild allowances, balances and failures"] = function()
	for _, case in ipairs({
		{ allowance = -1, guildMoney = 500, money = 0, expected = true },
		{ allowance = 50, guildMoney = 500, money = 500, expected = false },
		{ allowance = 500, guildMoney = 50, money = 500, expected = false },
		{ allowance = 0, guildMoney = 0, money = 50, noRepair = true },
		{ allowance = -1, guildMoney = 500, money = 500, failGuild = true, expected = false, attempts = 2 },
		{ allowance = -1, guildMoney = 500, money = 0, canRepair = false, noRepair = true },
	}) do
		local e = NewEnvironment()
		local cost, calls = 100, {}
		e.MerchantFrame = { IsShown = function() return true end }
		e.CanMerchantRepair = function() return true end
		e.GetRepairAllCost = function() return cost, case.canRepair ~= false end
		e.CanGuildBankRepair = function() return true end
		e.GetGuildBankWithdrawMoney = function() return case.allowance end
		e.GetGuildBankMoney = function() return case.guildMoney end
		e.GetMoney = function() return case.money end
		e.RepairAllItems = function(guild)
			calls[#calls + 1] = guild
			if guild and case.failGuild then error("guild repair denied") end
			cost = 0
		end
		e.Fire("MERCHANT_SHOW")
		e.Fire("MERCHANT_CLOSED")
		local said = {}
		for _, message in ipairs(e.messages) do
			if message:find("Repaired", 1, true) then said[#said + 1] = message:match("|r (.*)") end
		end
		if case.noRepair then assert(#calls == 0 and #said == 0)
		else
			assert(#calls == (case.attempts or 1) and calls[#calls] == case.expected)
			assert(#said == 1 and said[1] == (case.expected and "Repaired for 1s 0c (guild bank)" or "Repaired for 1s 0c"), said[1])
		end
	end
end

tests["buyback pauses pending and active selling until merchant closure"] = function()
	for _, startFirst in ipairs({ false, true }) do
		local e = NewEnvironment()
		local calls, native = 0, 0
		e.MerchantFrame = { IsShown = function() return true end }
		e.jj.ItemEngine.SellNextItem = function() calls = calls + 1; return true end
		e.jj.ItemEngine.SellGreyJunkNatively = function() native = native + 1 end
		e.Fire("MERCHANT_SHOW")
		if startFirst then e.Tick(1) end
		local before = native
		e.BuybackItem(1)
		e.Tick(1); e.Tick(1)
		assert(calls == 0 and native == before)
		e.Fire("MERCHANT_SHOW")
		e.Tick(1)
		assert(calls == 0 and native == before, "repeated merchant events must not resume selling")
		e.Fire("MERCHANT_CLOSED")
		e.Fire("MERCHANT_SHOW")
		e.Tick(1); e.Tick(1)
		assert(calls == 1 and native == before + 1)
	end
end

tests["disabling JustJunk at the merchant ends the buyback pause"] = function()
	local e = NewEnvironment()
	local calls = 0
	e.MerchantFrame = { IsShown = function() return true end }
	e.jj.ItemEngine.SellNextItem = function() calls = calls + 1; return true end
	e.Fire("MERCHANT_SHOW")
	e.BuybackItem(1)
	local profile = e.jj.ConfigData.defaults.profile
	profile.enabled = false
	e.jj.SetupEvents()
	e.Fire("MERCHANT_CLOSED")
	profile.enabled = true
	e.jj.SetupEvents()
	e.Fire("MERCHANT_SHOW")
	e.Tick(1); e.Tick(1)
	assert(calls == 1, "the next visit sells again")
end

tests["manual overrides switch lists and reject unreadable or invalid items"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	assert(e.jj.ConfigModule.SetItemOverride("keep", "item:101"))
	assert(e.settings.forceKeepItems[101] and not e.settings.forceSellItems[101])
	assert(e.jj.ConfigModule.SetItemOverride("junk", "item:101"))
	assert(e.settings.forceSellItems[101] and not e.settings.forceKeepItems[101])
	assert(e.jj.ConfigModule.SetItemOverride("clear", "item:101"))
	assert(not e.settings.forceSellItems[101] and not e.settings.forceKeepItems[101])
	e.secret = {}
	e.issecretvalue = function(value) return value == e.secret end
	assert(not e.jj.ConfigModule.SetItemOverride("junk", e.secret))
	assert(not e.settings.forceSellItems[101])
	assert(not e.jj.ConfigModule.SetItemOverride("junk", "-1"))
	assert(not e.jj.ConfigModule.SetItemOverride("junk", "1.5"))
	assert(not e.jj.ConfigModule.SetItemOverride("junk", {}))
	assert(not e.jj.ConfigModule.SetItemOverride("junk", math.huge))
end

-- Tooltip lines: the action, then why, in gray after it (see Documentation/TOOLTIP_STYLE.md).
-- Yellow is for what the player has to do.
local YELLOW, WHITE, GRAY = "ffd159", "ffffff", "a1a1a8"
local ACTIONS = { Vendor = WHITE, Auction = YELLOW, Disenchant = YELLOW, Open = YELLOW, Keep = GRAY }
local function DimText(text) return "|cffa1a1a8" .. text .. "|r" end
local function ActionLine(text)
	local action, reason = text:match("^(%u%l+) ?(.*)$")
	local line = "|cff" .. ACTIONS[action] .. action .. "|r"
	return reason == "" and line or line .. " " .. DimText(reason)
end
local function PriceLine(text) return "|cffffffff" .. text .. "|r" end

local function NewTooltip(e)
	local tip = { lines = {}, args = {}, scripts = {} }
	function tip:IsForbidden() return e.forbidden end
	function tip:AddLine(text, ...)
		self.lines[#self.lines + 1] = text
		self.args[#self.args + 1] = { ... }
	end
	function tip:AddDoubleLine() error("JustJunk adds no double line") end
	function tip:Show() end
	function tip:HookScript(name, fn) self.scripts[name] = fn end
	function tip:SetBagItem()
		self.lines, self.args = {}, {}
		self.scripts.OnTooltipCleared(self)
	end
	return tip
end

local function TooltipEnvironment(forever)
	local e = NewEnvironment(forever)
	LoadRealConfig(e)
	e.Load("TooltipStyle")
	e.Load("ItemControls")
	local tip = NewTooltip(e)
	e.GameTooltip = tip
	e.jj.ItemControls.Initialize()
	return e, tip
end

-- The line for a stubbed decision on a gear item.
local function LineFor(e, tip, shouldSell, reason, quality)
	e.jj.ItemEngine.GetBagSlotDecision = function()
		return shouldSell, reason, nil,
			{ itemLink = "item:500", quality = quality or 2, classID = e.jj.ITEM_CLASS.ARMOR }
	end
	tip:SetBagItem(0, 1)
	assert(#tip.lines <= 1, "one line at most: " .. table.concat(tip.lines, " | "))
	return tip.lines[1]
end

tests["decision tooltips are one styled line"] = function()
	for _, forever in ipairs({ false, true }) do
		local e, tip = TooltipEnvironment(forever)
		e.Put(0, 1, 101, 10, 3, 0, 20, 100)
		tip:SetBagItem(0, 1)
		assert(#tip.lines == 0, "a grey JustJunk sells adds nothing: " .. table.concat(tip.lines, " | "))
		e.jj.ConfigModule.SetItemOverride("keep", "101")
		tip:SetBagItem(0, 1)
		assert(tip.lines[1] == ActionLine("Keep marked to keep"), tip.lines[1])
		local base = tip.args[1]
		assert(math.abs(base[1] - 0xa1 / 255) < 1e-6 and math.abs(base[3] - 0xa8 / 255) < 1e-6, "the line's own gray")
		e.jj.ItemControls.AppendDecisionTooltip(tip, 0, 1)
		assert(#tip.lines == 1, "no duplicate tooltip lines")
		-- A priced white stack: the verdict only, never the stack's AH value.
		e.Put(0, 2, 102, 10, 3, 1, 20, 100)
		e.jj.ConfigModule.SetItemOverride("junk", "102")
		tip:SetBagItem(0, 2)
		assert(#tip.lines == 1 and tip.lines[1] == ActionLine("Vendor marked to sell"), tip.lines[1])
		local args = tip.args[1]
		assert(args[1] == 1 and args[2] == 1 and args[3] == 1 and not args[4], "white, never wrapped")
		local tooltipOption = e.jj.ConfigUI.CreateGeneralOptions().args.interface.args.showDecisionTooltips
		tooltipOption.set({}, false)
		assert(tooltipOption and tooltipOption.get() == false, "the toggle is a visible sibling of bag markers")
		tip:SetBagItem(0, 1)
		assert(#tip.lines == 0)
		tooltipOption.set({}, true)
		tip:SetBagItem(0, 1)
		assert(tooltipOption.get() and tip.lines[1] == ActionLine("Keep marked to keep"))
		e.forbidden = true
		tip:SetBagItem(0, 1)
		assert(#tip.lines == 0)
	end
end

-- A tooltip filled the way the game does: its lines one by one, then the calls that follow them.
local function PriceTooltipEnvironment()
	local e, tip = TooltipEnvironment(true)
	e.Enum.TooltipDataType = { Item = 0 }
	e.Enum.TooltipDataLineType = { SellPrice = 11, NestedBlock = 19, ItemBinding = 20 }
	e.Enum.TooltipDataItemBinding = { Soulbound = 3, BindOnPickup = 6, BindOnEquip = 7, BindOnUse = 8 }
	local t = { link = "item:500", quality = 1, unit = 16, price = 3999, isOld = false, vendors = false, type = 0 }
	local startCall, preCall, postCall
	e.TooltipDataProcessor = {
		AddTooltipPreCall = function(kind, func) assert(kind == 0) startCall = func end,
		AddLinePreCall = function(kind, func) assert(kind == 11) preCall = func end,
		AddTooltipPostCall = function(kind, func) assert(kind == 0) postCall = func end,
	}
	e.TooltipUtil = { GetDisplayedItem = function() return "Name", t.link, 500 end }
	e.C_Item.GetItemInfo = function() return "Name", nil, t.quality, 1, 1, nil, nil, 20, nil, nil, t.unit end
	e.GameTooltip_OnTooltipAddMoney = function(tooltip, price) tooltip:AddLine("Sell Price: " .. price) end
	local market = e.jj.MarketEngine
	market.GetPrice = function() return t.price, t.price > 0 and "oribos" or "no_data" end
	market.IsPriceOld = function(_, source) assert(source == "oribos") return t.isOld end
	market.IsSoldByVendors = function() return t.vendors end
	e.jj.ItemEngine.GetBagSlotDecision = function() return t.sell, t.reason, nil, { itemLink = t.link, quality = t.quality } end
	e.jj.ItemEngine.GetStaleAuctionValue = function() return t.stale end
	function t.Prepare(tooltip)
		function tooltip:IsTooltipType(kind) return t.type == kind end
		function tooltip:GetPrimaryTooltipInfo() return t.info end
		function tooltip:AddDoubleLine(left, right, ...)
			self.lines[#self.lines + 1] = left .. " | " .. right
			self.args[#self.args + 1] = { ... }
		end
		return tooltip
	end
	t.Prepare(tip)
	-- The tooltip's lines after the game fills it: `lines` is its data, `bag` whether it shows bag 0, slot 1.
	function t.Show(lines, bag, tooltip)
		tooltip = tooltip or tip
		tooltip.lines, tooltip.args = {}, {}
		if tooltip.scripts.OnTooltipCleared then tooltip.scripts.OnTooltipCleared(tooltip) end
		t.info = bag and { getterName = "GetBagItem", getterArgs = { 0, 1, n = 2 } } or { getterName = "GetHyperlink" }
		if t.type == 0 then assert(not startCall(tooltip, { lines = lines }), "true would empty the tooltip") end
		if t.onFill then t.onFill() end
		for _, line in ipairs(lines) do
			if line.type == 11 and not preCall(tooltip, line) then e.GameTooltip_OnTooltipAddMoney(tooltip, line.price) end
		end
		if t.type == 0 then postCall(tooltip, { lines = lines }) end
		if bag then e.jj.ItemControls.AppendDecisionTooltip(tooltip, 0, 1) end
		assert(#tooltip.lines <= 1, table.concat(tooltip.lines, " // "))
		return tooltip.lines[1]
	end
	e.jj.ItemControls.Initialize()
	return e, tip, t
end
local function Sells(price) return { type = 11, price = price } end

tests["one tooltip line says what to do, why, and the vendor and auction price"] = function()
	local e, tip, t = PriceTooltipEnvironment()
	local coin = e.jj.TooltipStyle.COIN
	local function Check(wanted, lines, bag)
		local got = t.Show(lines, bag)
		if got ~= wanted then error(tostring(got) .. "\nwanted " .. tostring(wanted), 2) end
	end
	-- The hammer: the amount is on the right, so the reason does not repeat it.
	t.sell, t.reason = false, "worth more on AH (oribos: 39s 99c, 37s 73c profit after costs)"
	Check(ActionLine("Auction") .. " | " .. DimText("16" .. coin.c .. " / ") .. PriceLine("39" .. coin.s),
		{ Sells(16) }, true)
	assert(#tip.args[1] == 6, "never wrapped: wrapped text breaks the line beside the prices")
	-- Twenty fish: the game's price is for the stack, and so is the auction price.
	t.reason, t.unit, t.price = "pre-pull buff food", 1, 10
	Check(ActionLine("Keep buff food") .. " | " .. DimText("20" .. coin.c .. " / ") .. PriceLine("2" .. coin.s),
		{ Sells(20) }, true)
	-- The vendor pays more: that price is the bright one.
	t.sell, t.reason, t.unit, t.price = true, "not worth the AH trip", 192, 100
	Check(ActionLine("Vendor not worth AH") .. " | " .. PriceLine("1" .. coin.s .. " 92" .. coin.c) .. DimText(" / 1" .. coin.s),
		{ Sells(192) }, true)
	-- Nothing to compare with: sold by vendors, bound, grey, no price.
	t.sell, t.reason, t.unit, t.price, t.vendors = false, "always kept: essential item", 2, 49, true
	local vendorOnly = ActionLine("Keep essential item") .. " | " .. PriceLine("2" .. coin.c)
	Check(vendorOnly, { Sells(2) }, true)
	t.vendors = false
	Check(vendorOnly, { { type = 20, bonding = 3 }, Sells(2) }, true)
	t.price = 0
	Check(vendorOnly, { Sells(2) }, true)
	t.sell, t.reason, t.quality, t.price = true, "grey item, safe to sell", 0, 5000
	Check(ActionLine("Vendor junk") .. " | " .. PriceLine("2" .. coin.c), { Sells(2) }, true)
	-- A keep that is no news still gets its action, and an action of its own replaces "Keep".
	t.sell, t.quality, t.price, t.reason = false, 1, 0, "equipment set item"
	Check(ActionLine("Keep") .. " | " .. PriceLine("2" .. coin.c), { Sells(2) }, true)
	t.reason = "disenchant for enchanting materials"
	Check(ActionLine("Disenchant for materials") .. " | " .. PriceLine("2" .. coin.c), { Sells(2) }, true)
	t.reason = "unopened, may hold loot"
	Check(ActionLine("Open may hold loot"), {}, true)
	t.reason = "worth more on AH (oribos: 11s 0c, 10s 0c profit after costs)"
	-- Outside the bags there is no decision: the words name the prices.
	t.price, t.unit = 1100, 85
	Check(DimText("Vendor / auction") .. " | " .. DimText("85" .. coin.c .. " / ") .. PriceLine("11" .. coin.s), { Sells(85) })
	t.isOld = true
	Check(DimText("Vendor / auction") .. " | " .. DimText("85" .. coin.c .. " / ") .. PriceLine("11" .. coin.s) .. DimText("?"), { Sells(85) })
	t.unit = 1200
	Check(DimText("Vendor / auction") .. " | " .. PriceLine("12" .. coin.s) .. DimText(" / 11" .. coin.s .. "?"), { Sells(1200) })
	t.stale, t.unit = true, 85
	Check(ActionLine("Auction (rescan AH)") .. " | " .. DimText("85" .. coin.c .. " / ") .. PriceLine("11" .. coin.s) .. DimText("?"), { Sells(85) }, true)
	t.stale, t.isOld, t.unit = false, false, 0
	Check(DimText("Vendor / auction") .. " | " .. DimText("- / ") .. PriceLine("11" .. coin.s), {})
	t.price, t.unit = 0, 85
	Check(DimText("Vendor price") .. " | " .. PriceLine("85" .. coin.c), { Sells(85) })
	Check(nil, {})
	-- No vendor price to tell the stack by: the bag slot does.
	t.price, t.unit, t.reason = 100, 0, "currency item"
	e.Put(0, 1, 500, 0, 5, 1, 20)
	Check(ActionLine("Keep currency") .. " | " .. DimText("- / ") .. PriceLine("5" .. coin.s), {}, true)
	-- A recipe goes on with the lines of the item it makes: not its binding, and its own price comes last.
	t.price, t.unit = 5000, 300
	Check(DimText("Vendor / auction") .. " | " .. DimText("3" .. coin.s .. " / ") .. PriceLine("50" .. coin.s),
		{ { type = 19 }, { type = 20, bonding = 6 }, Sells(40), Sells(300) })
	-- The game leaves its line off some tooltips outside the bags: that is no "vendors don't buy it".
	t.price, t.unit = 1100, 85
	Check(DimText("Vendor / auction") .. " | " .. DimText("85" .. coin.c .. " / ") .. PriceLine("11" .. coin.s), {})
	-- A slot JustJunk could not judge has no action.
	t.price, t.unit = 0, 2
	for _, reason in ipairs({ "locked slot", "item info unavailable" }) do
		t.reason = reason
		Check(DimText("Vendor price") .. " | " .. PriceLine("2" .. coin.c), { Sells(2) }, true)
	end
	-- With decisions off the prices still show.
	e.jj.ConfigModule.Set("merchant", "showDecisionTooltips", false)
	Check(DimText("Vendor price") .. " | " .. PriceLine("85" .. coin.c), { { type = 20, bonding = 3 }, Sells(85) }, true)
end

tests["the game's Sell Price line stays wherever the JustJunk line does not stand in for it"] = function()
	local e, _, t = PriceTooltipEnvironment()
	t.sell, t.reason = false, "manually kept"
	assert(t.Show({ Sells(16) }) ~= "Sell Price: 16")
	local function Stays(why, tooltip) assert(t.Show({ Sells(16) }, false, tooltip) == "Sell Price: 16", why) end
	local broken = e.jj.MarketEngine.GetPrice
	e.jj.MarketEngine.GetPrice = function() error("broken") end
	Stays("an error")
	e.jj.MarketEngine.GetPrice = broken
	local link = t.link
	t.link = nil
	Stays("no item link")
	t.link, e.issecretvalue = link, function(value) return value == link end
	Stays("a secret link")
	e.issecretvalue = nil
	assert(t.Show({ { type = 11, price = 16, maxPrice = 40 } }) == "Sell Price: 16", "a price range")
	t.type = 5
	Stays("no item tooltip")
	t.type = 0
	Stays("another tooltip", t.Prepare(NewTooltip(e)))
	e.ItemRefTooltip = t.Prepare(NewTooltip(e))
	assert(t.Show({ Sells(16) }, false, e.ItemRefTooltip) ~= "Sell Price: 16")
	-- An item hovered in one of OpenMap_Plus's tooltips has a tooltip of its own.
	e.OpenMapPlusItemTooltip = t.Prepare(NewTooltip(e))
	assert(t.Show({ Sells(16) }, false, e.OpenMapPlusItemTooltip) ~= "Sell Price: 16")
	e.jj.ConfigModule.Set("merchant", "showAuctionValue", false)
	Stays("switched off")
	e.jj.ConfigModule.Set("merchant", "showAuctionValue", true)
	e.jj.ConfigModule.Set(nil, "enabled", false)
	Stays("JustJunk off")
end

tests["the tooltip line replaces Oribos Exchange's lines while it is on"] = function()
	local e, _, t = PriceTooltipEnvironment()
	local oribosOn, calls = true, 0
	-- As in the game, where it loads after JustJunk.
	e.OETooltip = function(...)
		if select("#", ...) > 0 then oribosOn = ... calls = calls + 1 end
		return oribosOn
	end
	local function Line() return t.Show({ Sells(16) }) ~= "Sell Price: 16" end
	local option = e.jj.ConfigUI.CreateGeneralOptions().args.interface.args.showAuctionValue
	assert(option.get() == true)
	assert(Line() and oribosOn == false, "from the first tooltip on")
	-- Off: they are back; at logout too, so its saved setting stays.
	option.set({}, false)
	assert(not Line() and oribosOn == true)
	option.set({}, true)
	assert(Line() and oribosOn == false)
	e.Fire("PLAYER_LOGOUT")
	assert(oribosOn == true)

	-- Lines the player switched off themselves are left alone.
	oribosOn, calls = false, 0
	assert(Line())
	option.set({}, false)
	assert(not Line() and oribosOn == false and calls == 0)
	-- So is what they choose meanwhile, which /oetooltip sets through the same function.
	for _, choice in ipairs({ false, true }) do
		oribosOn = true
		e.Load("ItemControls")
		e.jj.ItemControls.Initialize()
		option.set({}, true)
		assert(Line() and oribosOn == false)
		e.OETooltip(choice)
		assert(Line() and oribosOn == choice, "not hidden again")
		option.set({}, false)
		assert(not Line() and oribosOn == choice)
		e.Fire("PLAYER_LOGOUT")
		assert(oribosOn == choice)
	end
	local retail = TooltipEnvironment(false)
	assert(retail.jj.ConfigModule.Get("merchant", "showAuctionValue") == false)
end

tests["the tooltip line replaces the wardrobe addon's sell and auction rows while it is on"] = function()
	local e, _, t = PriceTooltipEnvironment()
	local option = e.jj.ConfigUI.CreateGeneralOptions().args.interface.args.showAuctionValue
	local rows = { ShowAuctionValue = true, ShowSellReason = true, ShowItemRule = true }
	-- Whether its rows are on while a tooltip fills: it may add them before JustJunk adds its line.
	local auction, reason
	t.onFill = function() auction, reason = rows.ShowAuctionValue, rows.ShowSellReason end
	local function Fill() t.Show({ Sells(16) }) end
	Fill()
	e.CaerdonWardrobeConfig = {}
	Fill()
	e.CaerdonWardrobeConfig = { Tooltip = rows }
	Fill()
	assert(auction == false and reason == false, "from the first tooltip on")
	assert(rows.ShowItemRule == true, "the player's own rules stay")
	-- Off with either option, and at logout so its saved settings stay.
	local hide = e.jj.ConfigUI.CreateGeneralOptions().args.interface.args.hideOtherPriceLines
	assert(hide.get() == true)
	for _, switch in ipairs({ option, hide }) do
		switch.set({}, false)
		Fill()
		assert(auction == true and reason == true)
		switch.set({}, true)
		Fill()
		assert(auction == false)
	end
	e.Fire("PLAYER_LOGOUT")
	assert(rows.ShowAuctionValue == true and rows.ShowSellReason == true)
	-- A row the player switched off stays off; one they switch on again stays on.
	rows.ShowSellReason = false
	Fill()
	rows.ShowAuctionValue = true
	Fill()
	assert(auction == true and reason == false)
	option.set({}, false)
	Fill()
	e.Fire("PLAYER_LOGOUT")
	assert(rows.ShowAuctionValue == true and rows.ShowSellReason == false)
end

tests["the age of a price is known whatever a recent scan says of the item"] = function()
	local e = NewEnvironment(true)
	e.Auctionator = nil
	local days = 60
	e.OEMarketInfo = function(link)
		return link == 0 or { input = link, market = 3999, age = 86400, days = link == "item:1" and days or 0 }
	end
	local market = e.jj.MarketEngine
	assert(market.GetValueState("item:1") == nil, "nothing the player could update")
	assert(market.IsPriceOld("item:1", "oribos") == true)
	days = 1
	assert(market.IsPriceOld("item:1", "oribos") == false)
	assert(market.IsPriceOld("item:1", "no_data") == false)
end

tests["an item Oribos Exchange marks as sold by vendors is known as one"] = function()
	local e = NewEnvironment(true)
	local days = 252
	e.OEMarketInfo = function(link) return link == 0 or { input = link, market = 49, days = days } end
	assert(e.jj.MarketEngine.IsSoldByVendors("item:1") == true)
	days = 251
	assert(e.jj.MarketEngine.IsSoldByVendors("item:1") == false)
	e.OEMarketInfo = function() error("broken") end
	assert(e.jj.MarketEngine.IsSoldByVendors("item:1") == false)
	e.OEMarketInfo = nil
	assert(e.jj.MarketEngine.IsSoldByVendors("item:1") == false)
	local retail = NewEnvironment(false)
	retail.OEMarketInfo = function(link) return link == 0 or { input = link, market = 49, days = 252 } end
	assert(retail.jj.MarketEngine.IsSoldByVendors("item:1") == false, "the rule is WoW Forever's")
end

tests["decision tooltip style pins the palette and the fit rule"] = function()
	local e = TooltipEnvironment(true)
	local style = e.jj.TooltipStyle
	assert(style.HEX.act == YELLOW and style.HEX.plain == WHITE and style.HEX.dim == GRAY)
	assert(style.MAX_TEXT == 36)
	assert(style.Decision("Vendor junk", "plain") == ActionLine("Vendor junk"))
	assert(style.Decision("Keep currency", "dim") == ActionLine("Keep currency"))
	assert(style.Fit("Keep", {}) == "Keep")
	-- The first qualifier always stays; a later one only while the text fits.
	assert(style.Fit("Keep", { "a reason", "another reason" }) == "Keep a reason, another reason")
	local long = string.rep("x", 60)
	assert(style.Fit("Keep", { long, "more" }) == "Keep " .. long, "a second qualifier that doesn't fit is dropped")
end

tests["decision tooltips shorten engine reasons and drop the ones that add nothing"] = function()
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	e.Load("TooltipStyle")
	e.Load("ItemControls")
	local short = e.jj.ItemControls.ShortReason
	local cases = {
		-- sell
		["not worth the AH trip"] = "not worth AH",
		["soulbound bag no bigger than yours"] = "no upgrade",
		["no AH value, safe to sell"] = "no AH value",
		["recipe already known"] = "already known",
		["manual sell override"] = "marked to sell",
		["gear your class can never use"] = "can't use",
		["armor you can't wear yet"] = "can't use yet",
		["confirmed Forever gear-score non-upgrade"] = "no upgrade",
		["confirmed gear-score non-upgrade"] = "no upgrade",
		["gear for your Tank role"] = "Tank gear",
		["gear for your Ranged and melee role"] = "Ranged and melee gear",
		["within safety margin, not a Pawn upgrade"] = "no upgrade",
		["wrong armor type for class"] = "wrong armor type",
		["below safety threshold (ilvl 10 <= 20)"] = "low item level",
		["off-role primary stats not evaluated; below safety threshold (ilvl 10 <= 20)"] = "low item level",
		["soulbound item - auction value irrelevant"] = "soulbound",
		["grey item, safe to sell"] = false,
		["grey junk"] = false,
		-- keep: value, settings, protection
		["non-grey item, unknown market value"] = "unknown value",
		["AH value loading"] = "prices loading",
		["no price source, auction value unknown"] = "no price addon",
		["worth more on AH (TSM: 1g 0s 0c, 50s 0c profit after costs)"] = "Auction: +50|A:coin-silver:0:0:2:0|a",
		["worth more on AH (auctionator: 300g 0s 0c/stack, 212g 40s 7c profit after costs)"] = "Auction: +212|A:coin-gold:0:0:2:0|a",
		["worth more on AH (auctionator: 20g 0s 0c, 12g 40s 7c profit after costs)"] = "Auction: +12|A:coin-gold:0:0:2:0|a 40|A:coin-silver:0:0:2:0|a",
		["worth more on AH (auctionator: 20g 0s 0c, 3g 0s 7c profit after costs)"] = "Auction: +3|A:coin-gold:0:0:2:0|a",
		["worth more on AH (auctionator: 9c, 7c profit after costs)"] = "Auction: +7|A:coin-copper:0:0:2:0|a",
		["worth more on AH (somewhere, somehow)"] = "Auction:",
		["worth more on AH (auctionator: 200g 0s 0c, 99g 99s 99c profit after costs)"] = "Auction: +99|A:coin-gold:0:0:2:0|a 99|A:coin-silver:0:0:2:0|a",
		["worth more on AH (auctionator: 200g 0s 0c, 100g 99s 0c profit after costs)"] = "Auction: +100|A:coin-gold:0:0:2:0|a",
		["worth more on AH (auctionator: 1c, 0c profit after costs)"] = "Auction:",
		["quality too high (Rare > Uncommon)"] = "above sell quality",
		["gear selling disabled"] = "gear selling off",
		["consumable selling disabled"] = "consumable selling off",
		["trade good selling disabled"] = "trade good selling off",
		["recipe selling disabled"] = "recipe selling off",
		["grey selling disabled"] = "junk selling off",
		["unknown recipe"] = "not learned",
		["manually kept"] = "marked to keep",
		["battle pet item"] = "collectible",
		["toy collectible"] = "collectible",
		["mount item should not be sold"] = "collectible",
		["pet item should not be sold"] = "collectible",
		["housing item should not be sold"] = "housing item",
		["currency item"] = "currency",
		["BoP crafting material should not be sold"] = "crafting material",
		["made for your class"] = "for your class",
		["you can decipher this"] = "decipherable",
		["soulbound consumable"] = "soulbound consumable",
		["pre-pull buff food"] = "buff food",
		["pre-pull buff"] = "buff item",
		["best healing item"] = "healing item",
		["recovery food"] = "recovery food",
		["recovery drink"] = "recovery drink",
		["recovery bandage"] = "bandage",
		["crafting material (Tailoring)"] = "Tailoring material",
		["disenchant for enchanting materials"] = "Disenchant: for materials",
		["disenchant: Enchanting skill (10/75)"] = "Disenchant: for skill",
		["always kept: fishing pole"] = "fishing gear",
		["always kept: fishing gear"] = "fishing gear",
		["always kept: class reagent"] = "class reagent",
		["always kept: essential item"] = "essential item",
		["BoA/BoW item protected - other characters may need it"] = "for your alts",
		["tool for Cooking"] = "Cooking tool",
		-- keep: gear
		["Forever gear-score upgrade"] = "upgrade",
		["Forever gear-score upgrade once you can use it"] = "upgrade later",
		["gear-score upgrade"] = "upgrade",
		["gear-score upgrade once you can use it"] = "upgrade later",
		["upgrade score unknown, keeping: trinket effects not evaluated"] = "your call",
		["within safety margin (ilvl 150 > 90)"] = "near your item level",
		["upgrade score unknown, keeping: scoring deferred during combat"] = false,
		["upgrade score unknown, keeping: item data unavailable"] = false,
		["upgrade score unknown, keeping: stat data unavailable"] = false,
		["upgrade score unknown, keeping: no verdict"] = false,
		-- keep: what the game's own tooltip already says
		["always kept: legendary"] = false,
		["always kept: key"] = false,
		["always kept: bag"] = false,
		["always kept: tabard"] = false,
		["always kept: starts a quest"] = false,
		["needed for quest: The Fallen Outpost"] = false,
		["refundable purchase"] = false,
		["still tradeable with your group"] = false,
		["equipment set item"] = false,
		-- keep: internal, nothing to say
		["item level unknown, keeping"] = false,
		["upgrade scoring unavailable, keeping"] = false,
		["upgrade scoring failed, keeping"] = false,
		["upgrade scoring response invalid, keeping"] = false,
		["unsupported item class"] = false,
		["protected item"] = false,
		["passed all gear checks"] = false,
		["some future reason"] = false,
	}
	for reason, expected in pairs(cases) do
		local got = short(reason)
		if expected == false then
			assert(got == nil, reason .. " -> " .. tostring(got))
		else
			assert(got == expected, reason .. " -> " .. tostring(got))
			local body = got:find("^%u%l+: ?") and got:gsub(": ?", " ", 1) or "Vendor " .. got
			assert(e.jj.TooltipStyle.Width(body) <= 36, got .. " fits")
		end
	end
end

tests["decision tooltips hide keeps that say nothing and show every sale"] = function()
	local e, tip = TooltipEnvironment(true)
	assert(LineFor(e, tip, false, "item level unknown, keeping") == nil, "bare keep")
	assert(LineFor(e, tip, false, "always kept: tabard") == nil, "the game already says it")
	assert(LineFor(e, tip, false, "refundable purchase") == nil, "the game already says it")
	assert(LineFor(e, tip, false, "tool for Cooking") == ActionLine("Keep Cooking tool"))
	assert(LineFor(e, tip, true, "soulbound item - auction value irrelevant") == ActionLine("Vendor soulbound"))
	assert(LineFor(e, tip, true, "quest loot replacement") == ActionLine("Vendor"), "a sale always shows")
	assert(LineFor(e, tip, true, "manual sell override", 0) == nil, "a grey sale adds nothing")
	assert(LineFor(e, tip, false, "manually kept", 0) == ActionLine("Keep marked to keep"), "a kept grey still says so")
	e.jj.ItemEngine.GetBagSlotDecision = function() error("boom") end
	tip:SetBagItem(0, 1)
	assert(#tip.lines == 0, "an internal error adds nothing")
end

tests["decision tooltips leave gear to JustGear's line when it shows one"] = function()
	local e, tip = TooltipEnvironment(true)
	-- No JustGear, or one from before TooltipVerdict: JustJunk says why on its own.
	for _, justGear in ipairs({ false, {}, { API = { version = 1 } }, { API = { TooltipVerdict = "nope" } } }) do
		e.JustGear = justGear or nil
		assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == ActionLine("Vendor no upgrade"))
		assert(LineFor(e, tip, false, "upgrade score unknown, keeping: trinket effects not evaluated")
			== ActionLine("Keep your call"))
		assert(LineFor(e, tip, false, "within safety margin (ilvl 150 > 90)") == ActionLine("Keep near your item level"))
		assert(LineFor(e, tip, false, "Forever gear-score upgrade") == ActionLine("Keep upgrade"))
	end
	local shown, kind, asked = nil, nil, nil
	e.JustGear = { API = { TooltipVerdict = function(link, tooltip)
		asked = { link, tooltip }
		if shown == "error" then error("boom") end
		return shown, kind
	end } }
	-- JustGear shows a reasoned line: the sale stays, its gear reason goes; a gear keep goes.
	shown, kind = true, "no_upgrade"
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == ActionLine("Vendor"))
	assert(asked[1] == "item:500" and asked[2] == tip, "asked about this item on this tooltip")
	assert(LineFor(e, tip, true, "wrong armor type for class") == ActionLine("Vendor"))
	shown, kind = true, "upgrade"
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == nil)
	shown, kind = true, "your_call"
	assert(LineFor(e, tip, false, "upgrade score unknown, keeping: trinket effects not evaluated") == nil)
	shown, kind = true, "once_usable"
	assert(LineFor(e, tip, false, "Forever gear-score upgrade once you can use it") == nil)
	-- Pawn's own line already shows the gain JustGear confirmed.
	shown, kind = false, "upgrade"
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == nil)
	-- A sale against a gain JustGear or Pawn shows keeps its reason: nothing else explains it.
	for _, verdict in ipairs({ { true, "upgrade" }, { false, "upgrade" }, { true, "your_call" },
		{ true, "once_usable" }, { true, "not_offered" } }) do
		shown, kind = verdict[1], verdict[2]
		assert(LineFor(e, tip, true, "below safety threshold (ilvl 400 <= 405)") == ActionLine("Vendor low item level"),
			tostring(shown) .. " " .. kind)
	end
	-- Non-gear reasons are JustJunk's alone.
	shown, kind = true, "no_upgrade"
	assert(LineFor(e, tip, false, "manually kept") == ActionLine("Keep marked to keep"))
	assert(LineFor(e, tip, false, "worth more on AH (Auctionator: 1g, 50s profit after costs)")
		== ActionLine("Auction +50|A:coin-silver:0:0:2:0|a"))
	-- JustGear silent: JustJunk's reason stands.
	shown, kind = false, "no_upgrade"
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == ActionLine("Vendor no upgrade"))
	shown, kind = false, "none"
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == ActionLine("Keep upgrade"))
	-- JustGear can't say yet (data loading): no gear keep that may repeat its line, sales keep their reason.
	shown, kind = nil, nil
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == nil)
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == ActionLine("Vendor no upgrade"))
	-- A JustGear error counts as no line from JustGear.
	shown = "error"
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == ActionLine("Vendor no upgrade"))
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == ActionLine("Keep upgrade"))
end

tests["decision tooltips in combat drop only gear lines"] = function()
	for _, forever in ipairs({ false, true }) do
		local e, tip = TooltipEnvironment(forever)
		local asked = false
		e.JustGear = { API = { TooltipVerdict = function() asked = true return false, "none" end } }
		e.combat = true
		assert(LineFor(e, tip, true, "below safety threshold (ilvl 10 <= 20)") == nil)
		assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == nil)
		assert(LineFor(e, tip, false, "Forever gear-score upgrade") == nil)
		assert(LineFor(e, tip, false, "within safety margin (ilvl 150 > 90)") == nil)
		assert(LineFor(e, tip, false, "worth more on AH (Auctionator: 1g, 50s profit after costs)")
			== ActionLine("Auction +50|A:coin-silver:0:0:2:0|a"))
		assert(LineFor(e, tip, false, "manually kept") == ActionLine("Keep marked to keep"))
		assert(LineFor(e, tip, true, "manual sell override") == ActionLine("Vendor marked to sell"))
		assert(not asked, "JustGear is not asked in combat")
		e.combat = false
		assert(LineFor(e, tip, true, "below safety threshold (ilvl 10 <= 20)") == ActionLine("Vendor low item level"))
	end
end

tests["bank pull button and launcher tooltips are short and client-aware"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		e.Load("BankEngine")
		local tip = { lines = {} }
		function tip:SetText(text) self.header = text end
		function tip:AddLine(text, r, g, b, wrap) self.lines[#self.lines + 1] = { text, r, g, b, wrap } end
		e.jj.BankEngine.PullButtonTooltip(tip)
		assert(tip.header == "Pull Junk", tostring(tip.header))
		local where = forever and "your bank" or "your bank and warband bank"
		local first, second = tip.lines[1], tip.lines[2]
		assert(#tip.lines == 2)
		assert(first[1] == "Move sell-worthy junk from " .. where .. " into your bags.", first[1])
		assert(first[2] == 1 and first[3] == 1 and first[4] == 1 and first[5] == true, "white, wrapped")
		assert(second[1] == "Drag to move." and math.abs(second[2] - 0x80 / 255) < 1e-6, second[1])
		local launcher = { lines = {} }
		function launcher:AddLine(text, r, g, b, wrap) self.lines[#self.lines + 1] = { text, r, g, b, wrap } end
		e.jj.BankEngine.LauncherTooltip(launcher)
		assert(#launcher.lines == 2 and launcher.lines[1][1] == "JustJunk")
		local body = launcher.lines[2]
		assert(body[1] == "At the bank: click to pull junk into your bags." and body[2] == 1 and body[5] == true, body[1])
	end
end

tests["the pull button names the warband bank only when the pull includes it"] = function()
	for _, included in ipairs({ true, false }) do
		local e = NewEnvironment(false)
		e.jj.ConfigData.defaults.profile.bankPullWarband = included
		e.Load("BankEngine")
		local text = ""
		e.jj.BankEngine.PullButtonTooltip({ SetText = function() end, AddLine = function(_, line) text = text .. line end })
		assert((text:find("warband bank", 1, true) ~= nil) == included, text)
	end
end

tests["closing the bank during a pull reports what was pulled"] = function()
	local e = NewEnvironment()
	e.Enum.BagIndex = { CharacterBankTab_1 = 6 }
	e.bags[6], e.sizes[6] = {}, 0
	e.Put(6, 1, 1, 10)
	e.Put(6, 2, 2, 10)
	e.sizes[0] = 5
	e.jj.ConfigData.defaults.profile.showBankButton = false
	e.C_Container.UseContainerItem = function(bag, slot) e.bags[bag][slot] = nil end
	e.Load("BankEngine")
	e.jj.BankEngine.Initialize()
	e.Fire("BANKFRAME_OPENED")
	e.jj.BankEngine.ScanAndPull()
	e.Tick(1) -- counts the first item, moves the second
	e.Fire("BANKFRAME_CLOSED")
	local last = e.messages[#e.messages]
	assert(last:find("Pulled 1 item(s) from the bank", 1, true), last)
end

tests["bank pull leaves gear and bags in the warband bank"] = function()
	local e = NewEnvironment(false)
	e.Enum.BagIndex = { AccountBankTab_1 = 12 }
	e.bags[12], e.sizes[12] = {}, 0
	e.sizes[0] = 5
	e.jj.ConfigData.defaults.profile.showBankButton = false
	-- White armor, weapon and container, then grey armor; all marked to always sell.
	local classes = { 4, 2, 1, 4 }
	for slot, classID in ipairs(classes) do
		local _, item = e.Put(12, slot, slot, 10, 1, slot == 4 and 0 or 1)
		item.classID = classID
		e.settings.forceSellItems[slot] = true
	end
	e.C_Item.GetItemInfoInstant = function(id)
		id = type(id) == "number" and id or tonumber(id:match("item:(%d+)"))
		return id, "", "", "", 0, classes[id], 0
	end
	local moved = {}
	e.C_Container.UseContainerItem = function(bag, slot) moved[#moved + 1] = slot; e.bags[bag][slot] = nil end
	e.Load("BankEngine")
	e.jj.BankEngine.Initialize()
	e.Fire("BANKFRAME_OPENED")
	e.jj.BankEngine.ScanAndPull()
	for _ = 1, 6 do e.Tick(1) end
	assert(table.concat(moved, ",") == "4", "moved " .. table.concat(moved, ","))
end

tests["individual override management removes only the selected item"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.Put(0, 1, 101, 10)
	e.jj.ConfigModule.SetItemOverride("keep", "101")
	e.jj.ConfigModule.SetItemOverride("keep", "102")
	e.jj.ConfigModule.SetItemOverride("junk", "103")
	local options = e.jj.ConfigUI.CreateSellingOptions().args.overrides.args
	assert(options.keepItems.values()[101] == "Item 101 (101)")
	assert(options.keepItems.values()[102] == "Item (102)", "uncached overrides remain visible")
	options.keepItems.set({}, 101)
	assert(not options.removeKeep.disabled())
	options.removeKeep.func()
	assert(not e.settings.forceKeepItems[101] and e.settings.forceKeepItems[102])
	assert(options.removeKeep.disabled())
	assert(options.vendorItems.values()[103])
	options.vendorItems.set({}, 103)
	options.removeVendor.func()
	assert(not e.settings.forceSellItems[103] and e.settings.forceKeepItems[102])
	options.keepItems.set({}, 102)
	e.jj.ConfigModule.Set("merchant", "forceKeepItems", {})
	assert(options.keepItems.get() == nil and options.removeKeep.disabled(), "external removals reset stale selections")
end

tests["AH sale cost shares the trip, adds postage and covers relists"] = function()
	local e = NewEnvironment()
	local cost = e.jj.MarketEngine.GetSaleCost
	local base = { ahLogistics = "travel", ahTripMinutes = 3, ahPostSeconds = 10,
		ahSellThroughPercent = 100, ahItemsPerTrip = 10, goldPerHour = 36000 }
	-- 10 copper per second: 10s posting + 180s/10 trip share = 280c.
	assert(cost(base) == 280)
	base.ahLogistics = "mail"
	assert(cost(base) == 310, "postage per mailed item")
	base.ahLogistics = "atAH"
	assert(cost(base) == 100, "no trip cost when already at the AH")
	base.ahSellThroughPercent = 50
	assert(cost(base) == 200, "unsold listings are posted again")
	base.ahSellThroughPercent = 1
	assert(cost(base) == 500, "sell-through is floored at 20%")
	base.ahLogistics, base.ahSellThroughPercent, base.ahLearnedItemsPerTrip = "travel", 100, 180
	assert(cost(base) == 110, "a learned trip size replaces the default")
	assert(e.jj.MarketEngine.GetAuctionProfit(10000, 1000, 110) == 10000 * (1 - e.jj.MarketEngine.AH_CUT) - 1000 - 110)
	-- No table: live settings. (10s + 180s / 10) at 25s or 10,000g per hour, 50% sell-through.
	assert(math.floor(e.jj.MarketEngine.GetSaleCost()) == (e.jj.IS_FOREVER and 38 or 1555555))
end

local function TradeGoodDecision(forever, unitPrice, unitVendor, logistics)
	local e = NewEnvironment(forever)
	local _, item = e.Put(0, 1, 1, unitVendor, 20, 1, 20, unitPrice)
	item.classID = e.jj.ITEM_CLASS.TRADEGOOD
	for key, value in pairs(logistics or {}) do e.settings[key] = value end
	local shouldSell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	return shouldSell, reason
end

tests["retail keep-above is judged on AH profit after trip and posting time"] = function()
	-- 20 x 8g: 7g 60s each after the cut, less a share of about 156g of trip and
	-- posting time, which leaves nothing over the 25s-per-item keep-above.
	local sell, reason = TradeGoodDecision(false, 80000, 10)
	assert(sell, reason)
	sell, reason = TradeGoodDecision(false, 80000, 10, { ahLogistics = "atAH" })
	assert(not sell and reason:find("worth more on AH (auctionator: 8g 0s 0c each", 1, true), reason)
	sell = TradeGoodDecision(false, 80000, 10, { goldPerHour = 0 })
	assert(not sell, "free time leaves only the AH cut and vendor price")
	sell = TradeGoodDecision(false, 80000, 96000, { goldPerHour = 0 })
	assert(sell, "a vendor price above the AH proceeds sells")
end

tests["stackable goods are kept on their auction profit per item"] = function()
	-- 50c per item by default. 20 Copper Ore at 1s (5c vendor): 19s after the cut, 1s
	-- vendor and about 39c of sale cost share out to 88c each.
	local sell, reason = TradeGoodDecision(true, 100, 5)
	assert(not sell and reason:find("88c profit each", 1, true), tostring(reason))
	-- 40c each clears only 31c each.
	sell, reason = TradeGoodDecision(true, 40, 5)
	assert(sell and reason == "not worth the AH trip", tostring(reason))
	-- The threshold is per item, so it does not grow with the stack.
	sell = TradeGoodDecision(true, 100, 5, { tradeGoodItemKeepAbove = 90 })
	assert(sell, "88c each is below a 90c keep-above")
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	local slider = e.jj.ConfigUI.CreateSellingOptions().args.tradegoods.args.tradeGoodItemKeepAbove
	assert(slider.name == "Keep Above (Silver Each)", slider.name)
	assert(slider.step == 0.05 and slider.get() == 0.5, "50c, shown in silver")
	slider.set({}, 1.2)
	assert(e.settings.tradeGoodItemKeepAbove == 120 and slider.get() == 1.2)
	e = NewEnvironment(false)
	LoadRealConfig(e)
	slider = e.jj.ConfigUI.CreateSellingOptions().args.consumables.args.consumableItemKeepAbove
	assert(slider.name == "Keep Above (Gold Each)", slider.name)
	assert(slider.get() == 0.1, "Retail consumables: 10s per item")
	slider.set({}, 0.37)
	assert(e.settings.consumableItemKeepAbove == 3700, "Retail per-item sliders step in silver")
end

tests["a few items must still be worth a bag slot"] = function()
	-- WoW Forever, 50c per item: a slot must clear what a full stack, up to 20, would
	-- (10s for 20), and an item that does not stack what 20 would.
	local function Decide(count, maxStack, price, setup)
		local e = NewEnvironment(true)
		local _, item = e.Put(0, 1, 1, 1, count, 1, maxStack, price)
		item.classID = e.jj.ITEM_CLASS.TRADEGOOD
		if setup then setup(e, item) end
		return e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	end
	-- One item that does not stack: 3s clears 50c, not 10s.
	local sell, reason = Decide(1, 1, 300)
	assert(sell and reason == "too few to be worth a bag slot", tostring(reason))
	-- 12s does.
	sell, reason = Decide(1, 1, 1200)
	assert(not sell, tostring(reason))
	-- One of a stackable item held alone is judged the same way.
	sell = Decide(1, 20, 300)
	assert(sell, "a lone stackable item wastes its slot too")
	-- A full stack of 20 at 1s each clears it.
	sell = Decide(20, 20, 100)
	assert(not sell, "a full stack")
	-- Forever's ore, leather and meat stack to 10: a full stack is all a slot can hold,
	-- so 10 Copper Ore at 1s (86c each) is kept; 3 of them are not.
	sell, reason = Decide(10, 10, 100)
	assert(not sell, "a full stack of 10: " .. tostring(reason))
	sell, reason = Decide(3, 10, 100)
	assert(sell and reason == "too few to be worth a bag slot", tostring(reason))
	-- A big stack is held to 20 items, not to its full size: 20 at 92c each is kept,
	-- 11 (9s 95c) are not.
	sell, reason = Decide(20, 200, 100)
	assert(not sell, "20 of a 200 stack: " .. tostring(reason))
	sell, reason = Decide(11, 200, 100)
	assert(sell and reason == "too few to be worth a bag slot", tostring(reason))
	-- A material your profession gathers counts as a full stack: it refills.
	sell, reason = Decide(1, 20, 100, function(e, item)
		item.subClass = 7
		e.GetProfessions = function() return 1 end
		e.GetProfessionInfo = function() return "Mining", 0, 30, 75, 0, 0, 186 end
		e.settings.keepCraftingMaterials = false
	end)
	assert(not sell, "one ore for a miner: " .. tostring(reason))
end

tests["per-stack keep-above values saved before are not read per item"] = function()
	for _, shape in ipairs({ "flat", "profiles" }) do
		local e = NewEnvironment(true)
		local merchant = { tradeGoodKeepAbove = 10000, consumableKeepAbove = 10000, recipeKeepAbove = 10000 }
		if shape == "flat" then
			e.JustJunkDB = { merchant = merchant }
		else
			e.JustJunkDB = { profiles = { Default = { merchant = merchant } } }
			e.LibStub = function(name)
				if name ~= "AceDB-3.0" then return nil end
				return { New = function(_, svName, defaults)
					local db = { profile = e[svName].profiles.Default, global = {} }
					e.jj.Utils.TableMerge(db.profile, defaults.profile)
					return db
				end }
			end
		end
		LoadRealConfig(e)
		assert(e.jj.ConfigModule.Get("merchant", "tradeGoodItemKeepAbove") == 50, shape)
		assert(e.jj.ConfigModule.Get("merchant", "consumableItemKeepAbove") == 50, shape)
		assert(merchant.recipeKeepAbove == 10000, shape .. ": recipes are single items, kept as set")
	end
end

tests["forever keeps what a leveling character would post"] = function()
	-- 50c per item; 20 units, 5c vendor each, about 39c of sale cost shared out.
	local sell, reason = TradeGoodDecision(true, 70, 5)
	assert(not sell, "59c each after costs is kept: " .. tostring(reason))
	sell = TradeGoodDecision(true, 55, 5)
	assert(sell, "45c each after costs is sold")
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	local slider = e.jj.ConfigUI.CreateSellingOptions().args.gear.args.gearKeepAbove
	assert(slider.name == "Keep Above (Silver)", slider.name)
	assert(slider.step == 0.05 and slider.get() == 3, "Forever sliders show silver in 5c steps")
	local time = e.jj.ConfigUI.CreateSellingOptions().args.logistics.args.goldPerHour
	assert(time.name == "Your Time (Silver per Hour)" and time.get() == 25)
end

tests["AH trips are learned from postings and reopened windows join the trip"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.C_AuctionHouse = { PostItem = function() end, PostCommodity = function() end }
	e.jj.MarketEngine.Initialize()
	local function Visit(posts, commodities)
		e.Fire("AUCTION_HOUSE_SHOW")
		for _ = 1, posts do e.C_AuctionHouse.PostItem() end
		for _ = 1, commodities or 0 do e.C_AuctionHouse.PostCommodity() end
		e.Fire("AUCTION_HOUSE_CLOSED")
	end
	e.C_AuctionHouse.PostItem()
	assert(e.settings.ahLearnedItemsPerTrip == nil, "posts outside an AH visit are ignored")
	Visit(0)
	assert(e.settings.ahLearnedItemsPerTrip == nil, "a visit without posts teaches nothing")
	Visit(4, 2)
	assert(e.settings.ahLearnedItemsPerTrip == 6, "one hook per post call: " .. tostring(e.settings.ahLearnedItemsPerTrip))
	e.now = e.now + 60
	Visit(4)
	assert(e.settings.ahLearnedItemsPerTrip == 10, "reopening within the gap continues the first trip")
	e.now = e.now + 3600
	Visit(20)
	assert(e.settings.ahLearnedItemsPerTrip == 13, "new trips blend into the learned size")
	local logistics = e.jj.ConfigUI.CreateSellingOptions().args.logistics.args
	assert(logistics.costSummary.name():find("13.0 (learned)", 1, true))
	logistics.resetLearned.func()
	assert(e.settings.ahLearnedItemsPerTrip == nil and logistics.resetLearned.disabled())
end

-- A bag item with a real bracketed link, so its name can be matched to quest text.
local function PutNamed(e, slot, id, quality, price)
	local bagSlot, item = e.Put(0, slot, id, 10, 5, quality, 20, price)
	local link = "|Hitem:" .. id .. "|h[Item " .. id .. "]|h"
	e.items[link] = item
	bagSlot.hyperlink = link
	item.classID = e.jj.ITEM_CLASS.TRADEGOOD
	return bagSlot, item
end

local function QuestLog(e, objectives)
	e.C_QuestLog = {
		GetNumQuestLogEntries = function() return 2 end,
		GetInfo = function(index)
			if index == 1 then return { isHeader = true, title = "Zone" } end
			return { questID = 7, title = "Cloth for the Tailor" }
		end,
		GetQuestObjectives = function() return objectives end,
	}
end

tests["items a quest asks you to collect are kept until the quest leaves the log"] = function()
	for _, text in ipairs({ "Item 1: 3/10", "3/10 Item 1", "Item 1: 10/10" }) do
		local e = NewEnvironment()
		PutNamed(e, 1, 1, 1)
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "unpriced trade goods sell without a quest")
		e.jj.ItemEngine.Initialize()
		QuestLog(e, { { type = "item", text = text, finished = text:find("10/10") ~= nil } })
		e.Fire("QUEST_LOG_UPDATE")
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == "needed for quest: Cloth for the Tailor", text .. ": " .. tostring(reason))
	end
	local e = NewEnvironment()
	PutNamed(e, 1, 1, 1)
	QuestLog(e, { { type = "item", text = "Bolt of Item 1: 0/5" }, { type = "monster", text = "Item 1 slain: 0/5" } })
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "longer item names and kill objectives do not match")
end

tests["quest objectives refresh on log changes and stop the native grey sale"] = function()
	local e = NewEnvironment()
	local repaints = 0
	e.jj.BagMarkers = { UpdateAll = function() repaints = repaints + 1 end }
	e.jj.ItemEngine.Initialize()
	PutNamed(e, 1, 1, 0)
	local nativeSales = 0
	e.C_MerchantFrame = {
		IsSellAllJunkEnabled = function() return true end,
		SellAllJunkItems = function() nativeSales = nativeSales + 1 end,
	}
	QuestLog(e, {})
	e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	QuestLog(e, { { type = "item", text = "Item 1: 0/4" } })
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "cached until the log changes")
	e.Fire("QUEST_ACCEPTED", 7)
	assert(repaints == 0, "repaint waits for the log update")
	e.Fire("QUEST_LOG_UPDATE")
	e.Fire("QUEST_LOG_UPDATE")
	assert(repaints == 1 and not e.jj.ItemEngine.GetBagSlotDecision(0, 1))
	e.jj.ItemEngine.ResetSellSession()
	assert(not e.jj.ItemEngine.SellGreyJunkNatively() and nativeSales == 0, "a quest grey blocks the bulk sale")
	QuestLog(e, {})
	e.Fire("QUEST_REMOVED", 7)
	e.Fire("QUEST_LOG_UPDATE")
	assert(repaints == 2 and e.jj.ItemEngine.SellGreyJunkNatively() and nativeSales == 1)
end

tests["bag markers repaint when JustPawn changes Pawn's scores"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local repaints, callbacks = 0, {}
		e.jj.BagMarkers = { UpdateAll = function() repaints = repaints + 1 end }
		e.EventRegistry = { RegisterCallback = function(_, event, fn) callbacks[event] = fn end }
		e.jj.ItemEngine.Initialize()
		assert(callbacks["JustPawn.ScoresChanged"], (forever and "forever" or "retail") .. ": listens for JustPawn")
		callbacks["JustPawn.ScoresChanged"]()
		assert(repaints == 1, "markers repainted")
	end
end

tests["QuestieDB item IDs protect required items and their containers"] = function()
	for _, contract in ipairs({ 4, 99 }) do
		local e = NewEnvironment()
		PutNamed(e, 1, 1, 1) -- the collect objective, under a different name in the log
		PutNamed(e, 2, 2, 1) -- a non-objective item handed in with the quest
		PutNamed(e, 3, 3, 1) -- a crate that holds the objective item
		PutNamed(e, 4, 4, 1) -- unrelated
		QuestLog(e, { { type = "item", text = "Renamed Cloth: 0/5" } })
		e.LibQuestieDB = {
			RequireContract = function(required) return required <= contract and contract == 4 end,
			Quest = { Get = function(questID, field)
				assert(questID == 7)
				if field == "objectives" then return { nil, nil, { { 1, "Renamed Cloth", 5 } } } end
				if field == "requiredSourceItems" then return { 2 } end
			end },
			Item = { Get = function(itemID, field)
				assert(field == "itemDrops")
				if itemID == 1 then return { 3 } end
			end },
		}
		for slot = 1, 4 do
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, slot)
			if contract == 4 and slot < 4 then
				assert(not sell and reason == "needed for quest: Cloth for the Tailor", slot .. ": " .. tostring(reason))
			else
				assert(sell, "slot " .. slot .. " with contract " .. contract)
			end
		end
	end
end

tests["QuestieDB is asked for its library by addon name where it offers that"] = function()
	local e = NewEnvironment()
	PutNamed(e, 1, 1, 1)
	PutNamed(e, 2, 2, 1)
	QuestLog(e, { { type = "item", text = "Renamed Cloth: 0/5" } })
	e.LibQuestieDB = { RequireContract = function() error("the old way in was used") end }
	e.GetLibQuestieDB = function(contract, name)
		assert(contract == 4 and type(name) == "string" and name ~= "", tostring(name))
		return { Quest = { Get = function(_, field) return field == "sourceItemId" and 1 or nil end },
			Item = { Get = function() end } }
	end
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "needed for quest: Cloth for the Tailor", tostring(reason))
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 2))
end

tests["a QuestieDB that changed leaves the quest log's own names protecting items"] = function()
	for index, db in ipairs({
		{ GetLibQuestieDB = function() error("changed") end },
		{ GetLibQuestieDB = function() return nil, "contract no longer supported" end },
		{ RequireContract = function() error("changed") end, Quest = { Get = 1 }, Item = { Get = 1 } },
		{ RequireContract = function() return true end, Quest = true, Item = true },
		{ RequireContract = function() return true end, Quest = { Get = 1 }, Item = { Get = 1 } },
	}) do
		local e = NewEnvironment()
		PutNamed(e, 1, 1, 1)
		local link = e.C_Container.GetContainerItemInfo(0, 1).hyperlink
		local name = link:match("%[(.-)%]")
		QuestLog(e, { { type = "item", text = name .. ": 0/5" } })
		e.LibQuestieDB, e.GetLibQuestieDB = db, db.GetLibQuestieDB
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == "needed for quest: Cloth for the Tailor", index .. ": " .. tostring(reason))
	end
end

tests["enchanters still leveling keep disenchantable greens, soulbound included"] = function()
	local function Decide(rank, maxRank, equipSlot, keepToggle, enchanter)
		local e = NewEnvironment(false)
		local slot, item = e.Put(0, 1, 1, 50, 1, 2, 1)
		item.classID, item.equipSlot, item.level = e.jj.ITEM_CLASS.ARMOR, equipSlot or "INVTYPE_CHEST", 5
		slot.bound = true
		if enchanter ~= false then
			e.GetProfessions = function() return 1 end
			e.GetProfessionInfo = function() return "Enchanting", 0, rank, maxRank, 0, 0, 333 end
		end
		e.settings.keepGreensForDisenchanting = keepToggle ~= false
		return e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	end
	local sell, reason = Decide(12, 75)
	assert(not sell and reason == "disenchant for enchanting materials", tostring(reason))
	assert(not Decide(75, 75), "an enchanter waiting on a trainer still keeps them")
	assert(Decide(12, 75, nil, false), "toggle off")
	assert(Decide(12, 75, "INVTYPE_BODY"), "shirts do not disenchant")
	assert(Decide(12, 75, nil, nil, false), "not an enchanter")
end

local function Crafter(e, skillLines)
	local list = {}
	for skillLine, name in pairs(skillLines) do list[#list + 1] = { skillLine, name } end
	e.GetProfessions = function()
		local indexes = {}
		for index in ipairs(list) do indexes[index] = index end
		return unpack(indexes)
	end
	e.GetProfessionInfo = function(index)
		return list[index][2], 0, e.crafterRank or 50, 75, 0, 0, list[index][1]
	end
	e.UnitGUID = function() return "Player-1" end
end

-- An unpriced trade good of the given subclass, which otherwise sells.
local function PutMaterial(e, slot, id, subClass)
	local _, item = e.Put(0, slot, id, 10, 5, 1, 20)
	item.classID, item.subClass = e.jj.ITEM_CLASS.TRADEGOOD, subClass
end

tests["crafting materials for your professions are kept by type until recipes are learned"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	PutMaterial(e, 1, 1, 5) -- cloth
	PutMaterial(e, 2, 2, 9) -- herb
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	if e.jj.IS_FOREVER then
		assert(not sell and reason == "crafting material (First Aid)", "cloth waits for First Aid: " .. tostring(reason))
	else
		assert(sell, "Retail has no First Aid: cloth sold without Tailoring: " .. tostring(reason))
	end
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 2), "no professions: herbs sold")
	Crafter(e, { [197] = "Tailoring" })
	e.jj.ItemEngine.Initialize()
	e.Fire("SKILL_LINES_CHANGED")
	sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "crafting material (Tailoring)", tostring(reason))
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 2), "herbs are not a tailoring material")
	e.jj.ConfigModule.Set("merchant", "keepCraftingMaterials", false)
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "toggle off")
end

tests["every crafting profession keeps its main material before its window is opened"] = function()
	-- Smelting levels Mining; Jewelcrafting cuts gems and prospects ore; Inscription
	-- mills herbs into pigments.
	for _, case in ipairs({
		{ 186, "Mining", 7, "ore and bars" },
		{ 755, "Jewelcrafting", 4, "gems" },
		{ 755, "Jewelcrafting", 7, "ore to prospect" },
		{ 773, "Inscription", 16, "pigments and inks" },
		{ 773, "Inscription", 9, "herbs to mill" },
	}) do
		local e = NewEnvironment()
		LoadRealConfig(e)
		PutMaterial(e, 1, 1, case[3])
		Crafter(e, { [case[1]] = case[2] })
		e.jj.ItemEngine.Initialize()
		e.Fire("SKILL_LINES_CHANGED")
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == "crafting material (" .. case[2] .. ")", case[4] .. ": " .. tostring(reason))
	end
end

tests["learned recipe reagents add to the material types a profession keeps"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	Crafter(e, { [197] = "Tailoring" })
	e.jj.ItemEngine.Initialize()
	PutMaterial(e, 1, 1, 5)  -- cloth no learned recipe uses
	PutMaterial(e, 2, 2, 11) -- thread-like "other" reagent a known recipe uses
	PutMaterial(e, 3, 4, 11) -- "other" reagent only an unlearned recipe uses
	PutMaterial(e, 4, 5, 11) -- "other" item no recipe uses
	local window = { profession = 197, linked = false, recipeProfession = 197 }
	e.C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = window.profession } end,
		IsTradeSkillLinked = function() return window.linked end,
		GetAllRecipeIDs = function() return { 10, 11 } end,
		GetProfessionInfoByRecipeID = function() return { professionID = window.recipeProfession } end,
		GetRecipeInfo = function(id) return { learned = id == 10 } end,
		GetRecipeSchematic = function(id)
			return { reagentSlotSchematics = { { reagents = { { itemID = id == 10 and 2 or 4 } } } } }
		end,
	}
	local function Open()
		e.Fire("TRADE_SKILL_SHOW")
		e.Fire("TRADE_SKILL_LIST_UPDATE")
		e.Tick(1)
	end
	for _, case in ipairs({ { linked = true }, { recipeProfession = 171 }, { profession = 171 } }) do
		for key, value in pairs(case) do window[key] = value end
		Open()
		assert(e.settings.craftReagents == nil, "ignored window")
		window.profession, window.linked, window.recipeProfession = 197, false, 197
	end
	Open()
	assert(e.settings.craftReagents["Player-1"][197][2])
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 2)
	assert(not sell and reason == "crafting material (Tailoring)", tostring(reason))
	sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "crafting material (Tailoring)", "cloth is kept by type")
	sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 3)
	assert(not sell and reason == "crafting material (Tailoring)", "a recipe you can still learn counts")
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 4), "an item no recipe uses is still sold")
	local stored = e.settings.craftReagents
	Open()
	assert(e.settings.craftReagents == stored, "an unchanged scan does not rewrite settings")
end

tests["a one-hand weapon is compared with the weaker hand it could replace"] = function()
	local e = NewEnvironment()
	local levels = { [16] = 600, [17] = 520 }
	e.equipped = { [16] = "item:16", [17] = "item:17" }
	e.ItemLocation.CreateFromEquipmentSlot = function(_, slot)
		return { equipSlot = slot, IsValid = function() return true end }
	end
	e.C_Item.GetCurrentItemLevel = function(location) return levels[location.equipSlot] end
	local level = e.jj.ItemEngine.GetEquippedItemLevelForSlot({ itemLink = "item:1", equipSlot = "INVTYPE_WEAPON" })
	assert(level == 520, "compared with " .. tostring(level))
	e.equipped[17] = nil -- a two-hander or an empty off hand: the main hand decides
	level = e.jj.ItemEngine.GetEquippedItemLevelForSlot({ itemLink = "item:1", equipSlot = "INVTYPE_WEAPON" })
	assert(level == 600, "compared with " .. tostring(level))
end

-- A bag item of any class and subclass.
local function PutItemOf(e, slot, id, classID, subClass, vendor, quality, price, count)
	local bagSlot, item = e.Put(0, slot, id, vendor, count or 1, quality or 1, count and 20 or 1, price)
	item.classID, item.subClass = classID, subClass
	return bagSlot, item
end

tests["forever does not keep an item vendors sell for its auction price"] = function()
	for _, case in ipairs({ { true, 252, true }, { true, 251, false }, { false, 252, false } }) do
		local forever, days, sells = unpack(case)
		local e = NewEnvironment(forever)
		e.OEMarketInfo = function(link) return link == 0 or { input = link, market = 200000, days = days, age = 86400 } end
		e.jj.MarketEngine.GetPrice = function() return 200000, "auctionator" end
		PutItemOf(e, 2, 300, 7, 11, 9, 1, 200000, 20)
		local sell, reason, source = e.jj.ItemEngine.GetBagSlotDecision(0, 2)
		assert(sell == sells, tostring(forever) .. " " .. days .. ": " .. tostring(reason))
		if sells then
			assert(reason == "sold by vendors" and source == "vendors", tostring(reason))
			local _, _, _, data = e.jj.ItemEngine.GetBagSlotDecision(0, 2)
			assert(e.jj.ItemEngine.GetStaleAuctionValue(source, data) == nil, "no scan would change it")
		else
			assert(reason:find("^worth more on AH"), reason)
		end
	end
end

tests["make room for quest loot never offers the hearthstone"] = function()
	local e = NewEnvironment()
	local stone = PutItemOf(e, 1, 6948, e.jj.ITEM_CLASS.MISCELLANEOUS, 0, 0)
	stone.bound = true
	e.items["item:6948"].bindType = 1
	PutItemOf(e, 2, 2, e.jj.ITEM_CLASS.ARMOR, 0, 30, 1, 40)
	local link = e.AddLoot(3, 0)
	e.items[link].classID = e.jj.ITEM_CLASS.QUESTITEM
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, true))
	assert(junk.itemID == 2, "the next cheapest item, not the hearthstone: " .. tostring(junk.itemID))
	assert(not e.jj.ItemEngine.GetBagSlotDecision(0, 1), "never a sell candidate either")
	assert(not e.jj.ItemEngine.FindLowestValueJunkForCleanup(), "nor a cleanup candidate")
end

tests["tools, class reagents, keys, bags and quest starters are always kept"] = function()
	local c = { MISC = 15, WEAPON = 2, ARMOR = 4, REAGENT = 5, KEY = 13, CONTAINER = 1, TRADEGOOD = 7 }
	for _, case in ipairs({
		{ 2901, c.WEAPON, 14, 2, "essential item" },      -- Mining Pick, cheap low-level weapon
		{ 9149, c.ARMOR, 0, 250, "essential item" },      -- Philosopher's Stone
		{ 6218, c.TRADEGOOD, 12, 24, "essential item" },  -- Runed Copper Rod
		{ 6256, c.WEAPON, 20, 4, "fishing pole" },
		{ 17030, c.REAGENT, 0, 500, "class reagent" },    -- Ankh
		{ 17020, c.MISC, 1, 250, "class reagent" },       -- Arcane Powder
		{ 99, c.KEY, 0, 10, "key" },
		{ 98, c.CONTAINER, 0, 100, "bag" },
		{ 97, c.MISC, 0, 50, "starts a quest", { questID = 5, isActive = false } },
	}) do
		for _, profile in ipairs({ "sell", "room", "questRoom" }) do
			local e = NewEnvironment()
			local slot = PutItemOf(e, 1, case[1], case[2], case[3], case[4], 1, 1, 5)
			e.C_Container.GetContainerItemQuestInfo = function() return case[6] or {} end
			local sell, reason
			if profile == "sell" then
				sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			else
				local link = e.AddLoot(50, 100000, 1, 100000)
				if profile == "questRoom" then e.items[link].classID = e.jj.ITEM_CLASS.QUESTITEM end
				sell = e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, profile == "questRoom")
				_, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			end
			assert(not sell and reason == "always kept: " .. case[5],
				case[1] .. " " .. profile .. ": " .. tostring(reason))
		end
	end
end

tests["a soulbound bag no bigger than any worn one is junk"] = function()
	local PLAIN, SOUL, REAGENT = 0, 1, 11
	-- forever, subclass, slots, worn bags (the fifth is the reagent slot), bound, sells
	for i, case in ipairs({
		{ true, PLAIN, 10, { 10, 12, 14, 12, 0 }, true, true },
		{ false, PLAIN, 10, { 10, 12, 14, 12, 0 }, true, true },
		{ true, PLAIN, 12, { 10, 12, 14, 12, 20 }, true, false },  -- bigger than one of them
		{ true, PLAIN, 6, { 10, 12, 14, 0, 20 }, true, false },    -- a free bag slot
		{ true, PLAIN, 10, { 10, 12, 14, 12, 0 }, false, false },  -- an alt can use it
		{ true, PLAIN, nil, { 10, 12, 14, 12, 0 }, true, false },  -- its size can't be read
		{ true, SOUL, 10, { 10, 12, 14, 12, 0 }, true, false },    -- Forever's reagent slot takes it
		{ true, SOUL, 10, { 10, 12, 14, 12, 10 }, true, true },
		{ false, SOUL, 10, { 10, 12, 14, 12, 0 }, true, true },
		{ false, REAGENT, 10, { 30, 30, 30, 30, 0 }, true, false },
		{ false, REAGENT, 10, { 8, 8, 8, 8, 12 }, true, true },    -- goes in no other slot
		{ false, REAGENT, 10, { 30, 30, 30, 30 }, true, false },   -- no reagent slot at all
	}) do
		local forever, subClass, slots, worn, bound, sells = unpack(case, 1, 6)
		local e = NewEnvironment(forever)
		e.jj.BAG_CONSTANTS.MAX_BAGS = #worn
		e.Enum.BagIndex = { ReagentBag = 5 }
		e.sizes = { [0] = 16, unpack(worn) }
		for bag = 1, 5 do e.bags[bag] = {} end
		-- Another language: the words come from the game.
		e.CONTAINER_SLOTS = "%2$s mit %1$d Platzen"
		e.C_TooltipInfo = { GetHyperlink = function()
			return { lines = { { leftText = "Tasche" }, { leftText = slots and "Tasche mit " .. slots .. " Platzen" } } }
		end }
		PutItemOf(e, 1, 98, e.jj.ITEM_CLASS.CONTAINER, subClass, 100).bound = bound
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == sells, i .. ": " .. tostring(reason))
		assert(reason == (sells and "soulbound bag no bigger than yours" or "always kept: bag"), i .. ": " .. tostring(reason))
	end
end

tests["a spare bag other characters can use is kept, and its size is read in every language"] = function()
	local template, line = "%2$s %1$d |4emplacement:emplacements;", "Sac 6 emplacements"
	for _, bindType in ipairs({ "PICKUP", "ACCOUNT", "WARBAND" }) do
		local e = NewEnvironment(true)
		e.sizes[1] = 8
		e.CONTAINER_SLOTS = template
		e.C_TooltipInfo = { GetHyperlink = function() return { lines = { { leftText = line } } } end }
		local slot, item = PutItemOf(e, 1, 98, e.jj.ITEM_CLASS.CONTAINER, 0, 62)
		slot.bound, item.bindType = true, e.jj.BIND_TYPE[bindType]
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == (bindType == "PICKUP"), bindType .. ": " .. tostring(reason))
	end
end

tests["make room for quest loot keeps what the character needs to level"] = function()
	local e = NewEnvironment(false)
	Crafter(e, { [197] = "Tailoring", [333] = "Enchanting" })
	PutItemOf(e, 1, 1, e.jj.ITEM_CLASS.TRADEGOOD, 5, 1, 1, 1, 5)      -- cloth, cheapest
	local green = PutItemOf(e, 2, 2, e.jj.ITEM_CLASS.ARMOR, 0, 2, 2, 2) -- green to disenchant
	green.bound = true
	e.items["item:2"].equipSlot = "INVTYPE_CHEST"
	PutItemOf(e, 3, 3, e.jj.ITEM_CLASS.ARMOR, 0, 30, 1, 40)          -- ordinary white
	local link = e.AddLoot(50, 0)
	e.items[link].classID = e.jj.ITEM_CLASS.QUESTITEM
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, true))
	assert(junk.itemID == 3, "skipped the cloth and the green: " .. tostring(junk.itemID))
end

tests["blues are kept to disenchant like greens"] = function()
	local e = NewEnvironment(false)
	Crafter(e, { [333] = "Enchanting" })
	local blue = PutItemOf(e, 1, 1, e.jj.ITEM_CLASS.ARMOR, 0, 50, 3)
	blue.bound = true
	e.items["item:1"].equipSlot, e.items["item:1"].level = "INVTYPE_CHEST", 5
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "disenchant for enchanting materials", tostring(reason))
end

tests["raw fish stay kept for cooking after the cooking window is learned"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	Crafter(e, { [185] = "Cooking" })
	PutMaterial(e, 1, 6291, 8) -- Raw Brilliant Smallfish, no known recipe uses it
	e.jj.ConfigModule.Set("merchant", "craftReagents", { ["Player-1"] = { [185] = { [2672] = true } } })
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "crafting material (Cooking)", tostring(reason))
end

tests["fish are kept for cooking before cooking is learned"] = function()
	local e = NewEnvironment()
	PutMaterial(e, 1, 6291, 8) -- Raw Brilliant Smallfish, no professions at all
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "crafting material (Cooking)", tostring(reason))
end

tests["soulbound wands sell on classes that can never use them"] = function()
	for _, forever in ipairs({ false, true }) do
		for _, case in ipairs({ { "WARRIOR", true }, { "PRIEST", false } }) do
			local e = NewEnvironment(forever)
			e.UnitClass = function() return case[1], case[1] end
			local wand = PutItemOf(e, 1, 1, e.jj.ITEM_CLASS.WEAPON, 19, 50, 2)
			wand.bound = true
			e.items["item:1"].equipSlot, e.items["item:1"].level = "INVTYPE_RANGEDRIGHT", 300
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(sell == case[2], case[1] .. (forever and " forever: " or " retail: ") .. tostring(reason))
		end
	end
end

tests["forever sells soulbound gear a class can never learn to use"] = function()
	local W, A = 2, 4
	for _, case in ipairs({
		-- class, classID, item class, subclass, slot, expected sell
		{ "PALADIN", 2, W, 15, "INVTYPE_WEAPON", true },     -- dagger: never for paladins
		{ "ROGUE", 4, W, 15, "INVTYPE_WEAPON", false },      -- dagger: rogue
		{ "PRIEST", 5, A, 3, "INVTYPE_CHEST", true },        -- mail: never for priests
		{ "HUNTER", 3, A, 3, "INVTYPE_CHEST", false },       -- mail: hunters at 40, so kept
		{ "WARRIOR", 1, A, 4, "INVTYPE_CHEST", false },      -- plate before 40 is still for later
		{ "MAGE", 8, A, 6, "INVTYPE_SHIELD", true },         -- shield
		{ "DRUID", 11, A, 7, "INVTYPE_RELIC", true },        -- libram
		{ "DRUID", 11, A, 8, "INVTYPE_RELIC", false },       -- idol
		{ "HUNTER", 3, W, 4, "INVTYPE_WEAPON", true },       -- one-hand mace: never for hunters
		{ "WARRIOR", 1, W, 14, "INVTYPE_WEAPON", false },    -- generic weapons have no rule
	}) do
		local e = NewEnvironment(true)
		e.UnitClass = function() return case[1], case[1], case[2] end
		local item = PutItemOf(e, 1, 1, case[3], case[4], 50, 2)
		item.bound = true
		e.items["item:1"].equipSlot = case[5]
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[6], case[1] .. " " .. case[3] .. "/" .. case[4] .. ": " .. tostring(reason))
		if sell then assert(reason ~= nil) end
	end
end

tests["unpriced tradeable gear a class can never use sells unless rare"] = function()
	for _, case in ipairs({ { 1, true }, { 2, true }, { 3, false } }) do
		local e = NewEnvironment(true)
		e.UnitClass = function() return "DRUID", "DRUID", 11 end
		PutItemOf(e, 1, 8177, 2, 8, 71, case[1]) -- Practice Sword: two-hand sword, not bound, no price
		e.items["item:8177"].equipSlot = "INVTYPE_2HWEAPON"
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[2], "quality " .. case[1] .. ": " .. tostring(reason))
	end
end

tests["profession materials can be turned off per character"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	Crafter(e, { [197] = "Tailoring", [393] = "Skinning" })
	PutMaterial(e, 1, 6291, 8) -- raw fish
	PutMaterial(e, 2, 2589, 5) -- linen
	local option = e.jj.ConfigUI.CreateSellingOptions().args.tradegoods.args.materialProfessions
	local values = option.values()
	assert(values[185] == "Cooking" and values[197] == "Tailoring")
	assert(values[129] == (e.jj.IS_FOREVER and "First Aid" or nil), "Retail has no First Aid: " .. tostring(values[129]))
	-- Forever's camping recipes give gathering professions and Fishing materials too.
	assert(values[393] == (e.jj.IS_FOREVER and "Skinning" or nil), tostring(values[393]))
	assert(option.get({}, 185) and not e.jj.ItemEngine.GetBagSlotDecision(0, 1))
	option.set({}, 185, false)
	assert(not option.get({}, 185) and e.jj.ItemEngine.GetBagSlotDecision(0, 1), "fish sold once Cooking is off")
	assert(not e.jj.ItemEngine.GetBagSlotDecision(0, 2), "linen still kept for Tailoring")
	e.UnitGUID = function() return "Player-2" end
	assert(option.get({}, 185) and not e.jj.ItemEngine.GetBagSlotDecision(0, 1), "another character still keeps fish")
	e.UnitGUID = function() return "Player-1" end
	option.set({}, 185, true)
	assert(not e.jj.ItemEngine.GetBagSlotDecision(0, 1) and e.settings.skipMaterials["Player-1"] == nil)
end

tests["leveling mode keeps only materials that can still give skill"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	Crafter(e, { [197] = "Tailoring" })
	e.jj.ItemEngine.Initialize()
	PutMaterial(e, 1, 1, 11) -- learned, not grey until 70
	PutMaterial(e, 2, 2, 11) -- learned, already grey
	PutMaterial(e, 3, 3, 11) -- unlearned, no difficulty yet, grey at 110
	PutMaterial(e, 4, 4, 11) -- unlearned, grey at 40
	PutMaterial(e, 5, 5, 5) -- a cloth no recipe uses
	PutMaterial(e, 6, 6291, 8) -- raw fish, Cooking not learned
	local recipes = {
		[10] = { info = { learned = true, canSkillUp = true, relativeDifficulty = 1, maxTrivialLevel = 70 }, item = 1 },
		[11] = { info = { learned = true, canSkillUp = false, relativeDifficulty = 3, maxTrivialLevel = 45 }, item = 2 },
		[12] = { info = { learned = false, canSkillUp = false, maxTrivialLevel = 110 }, item = 3 },
		[13] = { info = { learned = false, canSkillUp = false, maxTrivialLevel = 40 }, item = 4 },
	}
	e.C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = 197 } end,
		GetProfessionInfoByRecipeID = function() return { professionID = 197, skillLevel = 50 } end,
		GetAllRecipeIDs = function() return { 10, 11, 12, 13 } end,
		GetRecipeInfo = function(id) return recipes[id].info end,
		GetRecipeSchematic = function(id)
			return { reagentSlotSchematics = { { reagents = { { itemID = recipes[id].item } } } } }
		end,
	}
	e.Fire("TRADE_SKILL_SHOW")
	e.Tick(1)
	local function Kept(slot) return not e.jj.ItemEngine.GetBagSlotDecision(0, slot) end
	assert(Kept(1) and Kept(2) and Kept(3) and Kept(4) and Kept(5) and Kept(6), "normal mode keeps every reagent and type")
	e.jj.ConfigModule.Set("merchant", "levelingMaterialsOnly", true)
	assert((e.settings.craftProducts == nil) == e.jj.IS_FOREVER, "WoW Forever ships the products")
	assert(Kept(1), "still gives skill")
	assert(not Kept(2), "grey recipe")
	assert(Kept(3), "a recipe you can still learn counts")
	assert(not Kept(4), "unlearned but grey at your skill")
	local _, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 5)
	if e.jj.IS_FOREVER then
		assert(reason == "crafting material (First Aid)", "not for Tailoring any more, only unlearned First Aid: " .. tostring(reason))
	else
		assert(not Kept(5), "Retail has no First Aid: " .. tostring(reason))
	end
	assert(Kept(6), "Cooking not learned yet: fish still kept")
	e.crafterRank = 75
	e.Fire("SKILL_LINES_CHANGED")
	if not e.jj.IS_FOREVER then -- the window tells, which is open while you craft
		assert(Kept(1), "not known to be grey yet")
		recipes[10].info.relativeDifficulty = 3
		e.Fire("TRADE_SKILL_LIST_UPDATE")
		e.Tick(1)
	end
	assert(not Kept(1) and Kept(3), "recipes turn grey as you level")
end

-- WoW Forever character with the given skills ({ [skillLine] = rank }) and bag stacks
-- ({ itemID, class, subclass, count, required level }), unpriced and so sold unless kept.
local FIRST_AID, BLACKSMITHING, LEATHERWORKING, COOKING, MINING, TAILORING, ENGINEERING, ENCHANTING = 129, 164, 165, 185, 186, 197, 202, 333
local function LeanCharacter(skills, stacks, forever)
	local e = NewEnvironment(forever ~= false)
	LoadRealConfig(e)
	local lines = {}
	for line in pairs(skills) do lines[#lines + 1] = line end
	e.GetProfessions = function() return unpack(lines) end
	e.GetProfessionInfo = function(line) return "skill " .. line, 0, skills[line], 300, 0, 0, line end
	e.UnitGUID = function() return "Player-1" end
	e.level = 20
	e.banked = {}
	e.C_Item.GetItemCount = function(itemID, includeBank)
		local count = includeBank and e.banked[itemID] or 0
		for slot = 1, e.sizes[0] do
			local info = e.bags[0][slot]
			if info and info.itemID == itemID then count = count + info.stackCount end
		end
		return count
	end
	for slot, stack in ipairs(stacks) do
		local _, item = PutItemOf(e, slot, stack[1], stack[2], stack[3], 5, 1, stack.price, stack[4])
		item.reqLevel, item.useSpell = stack[5] or 0, stack.useSpell
	end
	return e, function(slot) return e.jj.ItemEngine.GetBagSlotDecision(0, slot) end
end

tests["lean bags keeps the fish for the next cooking recipes, learned or not"] = function()
	for index, case in ipairs({
		-- Cooking skill, raw fish, how many, sold
		{ 1, 6289, 2, false },    -- Longjaw Mud Snapper: learned at 50, yellow at 90
		{ 7, 6289, 1, false },
		{ 1, 6308, 20, true },    -- Bristle Whisker Catfish: learned at 100
		{ 50, 6308, 2, false },
		{ 130, 6289, 20, true },  -- grey
	}) do
		local e, Decide = LeanCharacter({ [185] = case[1] }, { { case[2], 7, 8, case[3] } })
		e.settings.leanBags = true
		local sell, reason = Decide(1)
		assert(sell == case[4], index .. ": " .. tostring(reason))
	end
end

tests["lean bags lets plain food go for enough cooked food of a higher level"] = function()
	local BLEU, SNAPPER = 2070, 4592
	local function Food(itemID, count, level, spell) return { itemID, 0, 5, count, level, useSpell = spell or "Food" } end
	local function Decide(level, lean, ...)
		local e, decide = LeanCharacter({}, { ... })
		e.level, e.settings.leanBags = level, lean
		-- The combat helper picks plain food over buff food.
		e.LibStub = function(name)
			return name == "JustAC-SpellDB" and { GetBestRecoveryItem = function(kind) return kind == "food" and BLEU or nil end } or nil
		end
		return decide
	end
	local buff = "Nutritious Food"
	local decide = Decide(6, true, Food(BLEU, 5, 1), Food(SNAPPER, 19, 5, buff))
	assert(decide(1) and not decide(2), "the cheese goes, the fish stays")
	assert(not Decide(6, true, Food(BLEU, 5, 1), Food(SNAPPER, 9, 5, buff))(1), "too few")
	assert(not Decide(4, true, Food(BLEU, 5, 1), Food(SNAPPER, 19, 5, buff))(1), "not edible yet")
	assert(not Decide(6, true, Food(BLEU, 5, 5), Food(SNAPPER, 19, 5, buff))(1), "plain food of the same level")
	assert(not Decide(6, true, Food(BLEU, 5, 1), Food(1179, 19, 5, "Drink"))(1), "a drink")
	assert(not Decide(14, true, Food(4542, 20, 15), Food(4457, 10, 25, buff))(1), "for the next level, and nothing else is")
	assert(not Decide(50, true, Food(16971, 20, 35), Food(8957, 10, 45, buff))(1), "gives a buff, though its spell is called Food")
	assert(not Decide(6, false, Food(BLEU, 5, 1), Food(SNAPPER, 19, 5, buff))(1), "without Lean Bags")
	assert(not Decide(6, true, Food(BLEU, 5, 1))(1), "the only food")
end

tests["leveling mode keeps what is made into something that still gives skill"] = function()
	for _, case in ipairs({
		-- skills, item, subclass, sold
		{ { [LEATHERWORKING] = 73 }, 783, 6, false },                       -- Light Hide: curing is grey, cured hides are not
		{ { [LEATHERWORKING] = 300 }, 783, 6, true },
		{ { [MINING] = 100, [BLACKSMITHING] = 100 }, 2770, 7, false },      -- Copper Ore: for bars
		{ { [MINING] = 100 }, 2770, 7, false },                             -- bronze still gives skill
		{ { [MINING] = 300 }, 2770, 7, true },
		{ { [MINING] = 300, [ENGINEERING] = 100 }, 2770, 7, false },        -- another profession needs the bars
	}) do
		local e, Decide = LeanCharacter(case[1], { { case[2], 7, case[3], 5 } })
		e.settings.levelingMaterialsOnly = true
		local sell, reason = Decide(1)
		assert(sell == case[4], case[2] .. ": " .. tostring(reason))
	end
	-- A profession turned off passes nothing on.
	local e, Decide = LeanCharacter({ [MINING] = 300, [ENGINEERING] = 100 }, { { 2770, 7, 7, 5 } })
	e.settings.levelingMaterialsOnly = true
	e.jj.ItemEngine.SetMaterialProfessionKept(ENGINEERING, false)
	assert(Decide(1), "Engineering is off")
end

tests["retail leveling mode learns from the window what a material is made into"] = function()
	local e, Decide = LeanCharacter({ [TAILORING] = 60 }, { { 1, 7, 11, 5 }, { 2, 7, 11, 5 }, { 3, 7, 11, 5 } }, false)
	e.jj.ItemEngine.Initialize()
	local recipes = {
		[10] = { grey = 40, uses = 1, makes = 2 },  -- grey, but 2 is still needed
		[11] = { grey = 90, uses = 2, makes = 50 },
		[12] = { grey = 40, uses = 3, makes = 51 }, -- grey, and nothing needs 51
		[13] = { grey = 40, uses = 51, makes = 3 }, -- which can be turned back
	}
	e.C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = TAILORING } end,
		GetAllRecipeIDs = function() return { 10, 11, 12, 13 } end,
		GetRecipeInfo = function(id) return { learned = true, canSkillUp = recipes[id].grey > 60,
			relativeDifficulty = recipes[id].grey > 60 and 1 or 3, maxTrivialLevel = recipes[id].grey } end,
		GetRecipeSchematic = function(id)
			return { outputItemID = recipes[id].makes, reagentSlotSchematics = { { reagents = { { itemID = recipes[id].uses } } } } }
		end,
	}
	e.jj.ConfigModule.Set("merchant", "levelingMaterialsOnly", true)
	e.Fire("TRADE_SKILL_SHOW")
	e.Tick(1)
	assert(not Decide(1) and not Decide(2) and Decide(3))
	local stored = e.settings.craftProducts
	e.Fire("TRADE_SKILL_SHOW")
	e.Tick(1)
	assert(e.settings.craftProducts == stored, "an unchanged reading does not rewrite settings")
	-- A reading from before products were recorded can't rule anything out.
	e.settings.craftProducts = nil
	assert(not Decide(3), "kept until the window is read again")
end

tests["leveling mode believes the window about a recipe the shipped list lacks"] = function()
	for _, option in ipairs({ "levelingMaterialsOnly", "leanBags" }) do
		local e, Decide = LeanCharacter({ [BLACKSMITHING] = 300 }, { { 2318, 7, 6, 20 } })
		e.settings[option] = true
		assert(Decide(1))
		e.settings.craftReagents = { ["Player-1"] = { [BLACKSMITHING] = { [2318] = 310 } } }
		assert(not Decide(1), option)
	end
	-- One the list has too is no news: Lean Bags still finds it too far off.
	local e, Decide = LeanCharacter({ [COOKING] = 92 }, { { 769, 7, 8, 20 } })
	e.settings.leanBags = true
	e.settings.craftReagents = { ["Player-1"] = { [COOKING] = { [769] = 230 } } }
	assert(Decide(1))
end

tests["retail leveling mode keeps what is milled or prospected"] = function()
	local e, Decide = LeanCharacter({ [773] = 60 }, { { 765, 7, 9, 5 }, { 766, 7, 9, 5 } }, false)
	e.jj.ItemEngine.Initialize()
	e.jj.ConfigModule.Set("merchant", "levelingMaterialsOnly", true)
	local salvage = function() return { 765 } end
	e.C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = 773 } end,
		GetAllRecipeIDs = function() return { 10, 11 } end,
		GetRecipeInfo = function() return { learned = true, canSkillUp = true, relativeDifficulty = 1, maxTrivialLevel = 90 } end,
		GetRecipeSchematic = function(id)
			if id == 10 then return { recipeType = 2, reagentSlotSchematics = {} } end
			return { recipeType = 1, outputItemID = 5, reagentSlotSchematics = { { reagents = { { itemID = 4 } } } } }
		end,
		GetSalvagableItemIDs = function(id) return salvage(id) end,
	}
	local function Read() e.Fire("TRADE_SKILL_SHOW") e.Tick(1) end
	salvage = function() error("changed") end
	Read()
	assert(not Decide(1) and not Decide(2), "herbs stay by type when milling can't be read")
	salvage = function() return { 765 } end
	Read()
	assert(not Decide(1) and Decide(2), "only the herb that is milled")
	for _, answer in ipairs({ function() error("changed") end, function() return {} end }) do
		salvage = answer
		Read()
		assert(not Decide(1) and not Decide(2), "a partial reading replaces the full one")
		salvage = function() return { 765 } end
		Read()
		assert(Decide(2))
	end
end

tests["what a retail profession salvages is not one of its materials outside leveling mode"] = function()
	local e, Decide = LeanCharacter({ [171] = 60 }, { { 2770, 7, 7, 5 } }, false)
	e.jj.ItemEngine.Initialize()
	e.C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = 171 } end,
		GetAllRecipeIDs = function() return { 10, 11 } end,
		GetRecipeSchematic = function(id)
			if id == 10 then return { recipeType = 2, reagentSlotSchematics = {} } end
			return { recipeType = 1, outputItemID = 5, reagentSlotSchematics = { { reagents = { { itemID = 4 } } } } }
		end,
		GetSalvagableItemIDs = function() return { 2770 } end,
	}
	e.Fire("TRADE_SKILL_SHOW")
	e.Tick(1)
	assert(Decide(1))
	e.jj.ConfigModule.Set("merchant", "levelingMaterialsOnly", true)
	assert(not Decide(1))
end

tests["lean bags keeps materials for recipes near your skill, in useful amounts"] = function()
	for _, case in ipairs({
		-- skills, item, class, subclass, count, sold with Lean Bags (always kept without)
		{ { [COOKING] = 92 }, 2677, 7, 8, 4, true },      -- Boar Ribs: two recipes, too few
		{ { [COOKING] = 92 }, 2677, 7, 8, 5, false },     -- enough for 5 crafts
		{ { [COOKING] = 92 }, 769, 7, 8, 20, true },      -- Boar Meat: next recipe is 100 points off
		{ { [COOKING] = 160 }, 769, 7, 8, 10, false },
		{ { [COOKING] = 160 }, 769, 7, 8, 9, true },      -- it takes 2 a craft
		{ { [COOKING] = 110 }, 769, 7, 8, 10, false },    -- yellow at 200: 90 points off
		{ { [COOKING] = 109 }, 769, 7, 8, 10, true },
		{ { [COOKING] = 229 }, 769, 7, 8, 10, false },
		{ { [COOKING] = 230 }, 769, 7, 8, 10, true },     -- grey
		{ { [ENCHANTING] = 10 }, 10938, 7, 12, 10, false }, -- Lesser Magic Essence: first recipe turns yellow at 75
		{ { [TAILORING] = 161 }, 2592, 7, 5, 20, true },  -- Wool Cloth: bolts are grey, their next recipes far off
		{ { [MINING] = 5 }, 3858, 7, 7, 20, true },       -- Mithril Ore: bars it could make are far off too
		{ { [COOKING] = 60 }, 2678, 7, 11, 20, true },    -- Mild Spices
		{ { [COOKING] = 160 }, 2692, 7, 11, 20, true },   -- Hot Spices
		{ { [LEATHERWORKING] = 73 }, 2324, 7, 11, 20, true }, -- Bleach
		{ { [FIRST_AID] = 80 }, 2592, 7, 5, 1, false },   -- Wool Cloth: three recipes
		{ { [LEATHERWORKING] = 73 }, 2319, 7, 6, 1, false }, -- Medium Leather: a main material
		{ { [LEATHERWORKING] = 73 }, 783, 7, 6, 1, false },  -- Light Hide: needed for what it is made into
		{ { [LEATHERWORKING] = 73 }, 4289, 7, 6, 20, true }, -- Salt: vendors sell it
		{ { [TAILORING] = 50 }, 2320, 7, 5, 20, true },      -- Coarse Thread
		{ { [MINING] = 5 }, 2770, 7, 7, 1, false },          -- Copper Ore
		{ { [COOKING] = 1 }, 4470, 7, 11, 1, false },        -- Simple Wood: campfires
		{ {}, 2672, 7, 8, 1, true },                         -- wolf meat, Cooking not learned: judged as a beginner's
		{ {}, 2672, 7, 8, 5, false },
	}) do
		local e, Decide = LeanCharacter(case[1], { { case[2], case[3], case[4], case[5] } })
		local label = case[2] .. " x" .. case[5] .. ": "
		assert(not Decide(1), label .. "kept without Lean Bags")
		e.settings.leanBags = true
		local sell, reason = Decide(1)
		assert(sell == case[6], label .. tostring(reason))
	end
end

tests["lean bags counts every stack, the bank included, and keeps when it can't count"] = function()
	local e, Decide = LeanCharacter({ [COOKING] = 92 }, { { 2677, 7, 8, 3 }, { 2677, 7, 8, 2 } })
	e.settings.leanBags = true
	assert(not Decide(1) and not Decide(2), "3 + 2 is enough")
	e.bags[0][2] = nil
	assert(Decide(1))
	e.banked[2677] = 20
	assert(not Decide(1), "the rest is banked")
	e.banked[2677] = nil
	e.C_Item.GetItemCount = function() return 0 end
	e.bags[0][1].stackCount = 5
	assert(not Decide(1), "loot not picked up yet is enough by itself")
	e.bags[0][1].stackCount = 3
	assert(Decide(1))
	e.C_Item.GetItemCount = function() error("changed") end
	assert(not Decide(1), "unknown count")
	e.C_Item.GetItemCount = function() return nil end
	assert(not Decide(1), "no count")
end

tests["lean bags keeps the ingredients of a recipe near your skill when they are all there"] = function()
	local MILD_SPICES, BOAR_RIBS = 2678, 2677
	local spices, ribs = { MILD_SPICES, 7, 11, 20 }, { BOAR_RIBS, 7, 8, 1 }
	for index, case in ipairs({
		-- skills, stacks, whether each sells
		{ { [COOKING] = 92 }, { spices, ribs }, { false, false } },         -- dry pork ribs: both, though it is one craft
		{ { [COOKING] = 92 }, { spices }, { true } },
		{ { [COOKING] = 92 }, { ribs }, { true } },
		{ { [COOKING] = 92 }, { { 6289, 7, 8, 1 } }, { false } },           -- a fish cooked by itself: one is a craft
		{ { [COOKING] = 160 }, { spices, ribs }, { true, true } },          -- grey
		{ { [COOKING] = 20 }, { spices, ribs }, { true, true } },           -- too far off
		{ {}, { spices, { 6889, 7, 8, 1 } }, { true, false } },            -- Cooking not learned; the egg has recipes enough
		{ { [COOKING] = 60 }, { { MILD_SPICES, 7, 11, 3 }, { 3685, 7, 11, 1 } }, { true, true } }, -- takes 4 spices
		{ { [COOKING] = 60 }, { { MILD_SPICES, 7, 11, 3 }, { 3685, 7, 11, 1 }, { MILD_SPICES, 7, 11, 1 } }, { false, false, false } },
	}) do
		local e, Decide = LeanCharacter(case[1], case[2])
		e.settings.leanBags = true
		for slot, sold in ipairs(case[3]) do
			local sell, reason = Decide(slot)
			assert(sell == sold, index .. " slot " .. slot .. ": " .. tostring(reason))
		end
	end

	local e, Decide = LeanCharacter({ [COOKING] = 92 }, { spices, ribs })
	e.settings.leanBags = true
	local _, reason = Decide(1)
	assert(reason == "crafting material (skill 185)", tostring(reason))
	e.bags[0][2] = nil
	e.banked[BOAR_RIBS] = 10
	assert(Decide(1), "the ribs are in the bank: not now")
	e.C_Item.GetItemCount = function() error("changed") end
	assert(not Decide(1), "unknown count")
	e.C_Item.GetItemCount = function(itemID) return itemID == BOAR_RIBS and 1 or 0 end
	assert(not Decide(1), "loot not picked up yet, or a banked stack, counts itself")
	e.settings.skipMaterials = { ["Player-1"] = { [COOKING] = true } }
	assert(Decide(1), "Cooking turned off")
end

-- A WoW Forever hunter whose pet eats the given kinds of food (nil: never seen). Stacks as for
-- LeanCharacter; `level` is the item level, 15 unless given.
local MEAT, FISH, BREAD = 1, 2, 4
local LIVER, WOLF_MEAT, BEAR_MEAT, RAW_FISH = 723, 2672, 3173, 6291
local function Hunter(level, diet, stacks, class)
	local e, Decide = LeanCharacter({}, stacks)
	LoadRealConfig(e)
	e.level = level
	e.settings.keepCraftingMaterials = false
	e.UnitClass = function() return class or "Hunter", class or "HUNTER", 3 end
	for slot, stack in ipairs(stacks) do e.items[e.bags[0][slot].hyperlink].itemLevel = stack.level or 15 end
	e.diet = diet
	e.UnitExists = function(unit) return unit == "pet" and e.diet ~= nil end
	e.C_PetInfo = { CanPetEatItem = function(itemID)
		for _, kind in ipairs(e.diet or {}) do
			if e.jj.FOREVER_PET_FOOD[itemID] == kind then return true end
		end
		return false
	end }
	e.jj.ClassSupplies.Initialize()
	e.Fire("UNIT_PET", "player")
	e.Tick(1)
	return e, function(slot)
		e.now = e.now + 1
		return Decide(slot)
	end
end

local function Stack(itemID, count, level) return { itemID, 7, 8, count, level = level } end

tests["one stack of food the hunter's pet eats is kept"] = function()
	if not DEFAULT_FOREVER then return end
	for index, case in ipairs({
		-- hunter's level, what the pet eats, stacks, whether each sells
		{ 17, { MEAT }, { Stack(LIVER, 2) }, { false } },
		{ 17, { FISH }, { Stack(LIVER, 2) }, { true } },
		{ 17, { MEAT }, { Stack(LIVER, 2), Stack(WOLF_MEAT, 5) }, { true, false } },       -- the bigger stack
		{ 17, { MEAT }, { Stack(LIVER, 2), Stack(WOLF_MEAT, 5, 5) }, { false, true } },    -- the pet likes the better food more
		{ 17, { MEAT }, { Stack(WOLF_MEAT, 5), Stack(WOLF_MEAT, 5) }, { false, true } },
		{ 40, { MEAT }, { Stack(LIVER, 2) }, { true } },                                   -- too low to feed
		{ 17, { MEAT }, { Stack(LIVER, 2), { 117, 0, 5, 10, 5, useSpell = "Food" } }, { true, false } }, -- enough of your own food
		{ 17, { MEAT }, { Stack(LIVER, 2), { 117, 0, 5, 9, 5, useSpell = "Food" } }, { false, false } },
		{ 17, { FISH }, { Stack(RAW_FISH, 2), { 117, 0, 5, 20, 5, useSpell = "Food" } }, { false, false } }, -- not what it eats
		{ 17, nil, { Stack(LIVER, 2), Stack(RAW_FISH, 2), Stack(BEAR_MEAT, 1) }, { false, false, true } }, -- pet not seen yet: one of each kind
		{ 9, nil, { Stack(LIVER, 2) }, { true } },                                         -- no pet before level 10
	}) do
		local _, Decide = Hunter(case[1], case[2], case[3])
		for slot, sold in ipairs(case[4]) do
			local sell, reason = Decide(slot)
			assert(sell == sold, index .. " slot " .. slot .. ": " .. tostring(reason))
			if not sold and case[3][slot][2] == 7 then assert(reason == "pet food", index .. ": " .. tostring(reason)) end
		end
	end
	local _, Decide = Hunter(17, { MEAT }, { Stack(LIVER, 2) }, "WARLOCK")
	assert(Decide(1), "another class's pet")
end

tests["the pet's diet is remembered while it is away, and follows the next pet"] = function()
	if not DEFAULT_FOREVER then return end
	local e, Decide = Hunter(17, { FISH }, { Stack(LIVER, 2), Stack(RAW_FISH, 2) })
	assert(Decide(1) and not Decide(2))
	e.diet = nil
	e.Fire("MERCHANT_SHOW")
	e.Tick(1)
	assert(Decide(1) and not Decide(2), "dismissed on mounting")
	e.diet = {}
	e.Fire("UNIT_PET", "player")
	e.Tick(1)
	assert(Decide(1) and not Decide(2), "a pet that seems to eat nothing: not known yet")
	e.diet = { MEAT }
	e.Fire("UNIT_PET", "party1")
	e.Tick(1)
	assert(Decide(1), "someone else's pet")
	e.Fire("UNIT_PET", "player")
	e.Tick(1)
	assert(not Decide(1) and Decide(2), "the new pet eats meat")
	e.C_PetInfo.CanPetEatItem = function() error("changed") end
	e.Fire("UNIT_PET", "player")
	e.Tick(1)
	assert(not Decide(1), "an error keeps what is known")
end

tests["pet food worth auctioning is not counted on to feed the pet"] = function()
	if not DEFAULT_FOREVER then return end
	local listed = Stack(BEAR_MEAT, 20)
	listed.price = 100000
	local _, Decide = Hunter(17, { MEAT }, { listed, Stack(LIVER, 2) })
	assert(not Decide(1) and Decide(2), "one stack stays, and the pet can have that")
	listed.level = 1
	_, Decide = Hunter(17, { MEAT }, { listed, Stack(LIVER, 2) })
	assert(not Decide(1) and not Decide(2), "too low for the pet: kept for the auction house alone")
end

tests["food in a bag excluded from selling feeds the pet too"] = function()
	if not DEFAULT_FOREVER then return end
	local e, Decide = Hunter(17, { MEAT }, { Stack(WOLF_MEAT, 20) })
	e.bags[1] = { (e.Put(0, 2, LIVER, 10, 15, 1, 20)) }
	e.bags[0][2], e.sizes[1], e.keptBags[1] = nil, 1, true
	e.items["item:" .. LIVER].classID, e.items["item:" .. LIVER].subClass, e.items["item:" .. LIVER].itemLevel = 7, 8, 15
	assert(Decide(1), "the excluded bag's 15 stay anyway")
	-- The bag must not matter to a sort, or its own moves would change the answer.
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1, true))
	assert(e.jj.ItemEngine.ShouldSellBagSlot(1, 1, true))
	e.bags[1][1].stackCount = 4
	assert(not Decide(1), "too few to count on")
end

tests["a diet read in the same frame changes the answer at once"] = function()
	if not DEFAULT_FOREVER then return end
	local e = Hunter(17, nil, { Stack(LIVER, 2), Stack(RAW_FISH, 5) })
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1), "not seen yet: one of each kind")
	e.diet = { MEAT, FISH }
	e.Fire("UNIT_PET", "player")
	e.Tick(1)
	assert(e.jj.ItemEngine.ShouldSellBagSlot(0, 1) and not e.jj.ItemEngine.ShouldSellBagSlot(0, 2))
end

tests["pet food keeps its answer for a sort that moves it"] = function()
	if not DEFAULT_FOREVER then return end
	local e = Hunter(17, { MEAT }, { Stack(WOLF_MEAT, 5), Stack(WOLF_MEAT, 5) })
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1, true) and not e.jj.ItemEngine.ShouldSellBagSlot(0, 2, true))
	assert(e.jj.ItemEngine.ShouldSellBagSlot(0, 2), "the second stack is sold all the same")
end

tests["a rogue keeps what a poison takes while all of it is there"] = function()
	if not DEFAULT_FOREVER then return end
	local EMPTY, LEADED, DUST, FADELEAF = 3371, 3372, 2928, 3818
	local function Vials(itemID, count) return { itemID, 7, 11, count } end
	for index, case in ipairs({
		-- level, class, stacks, whether each sells
		{ 20, "ROGUE", { Vials(EMPTY, 20), { DUST, 15, 1, 1 } }, { false, false } },
		{ 19, "ROGUE", { Vials(EMPTY, 20), { DUST, 15, 1, 1 } }, { true, false } },   -- poisons come at 20
		{ 20, "ROGUE", { Vials(EMPTY, 20) }, { true } },
		{ 28, "ROGUE", { Vials(LEADED, 20), { DUST, 15, 1, 2 } }, { true, false } },  -- takes 3
		{ 28, "ROGUE", { Vials(LEADED, 20), { DUST, 15, 1, 3 } }, { false, false } },
		{ 34, "ROGUE", { { FADELEAF, 7, 9, 1 } }, { false } },                        -- Blinding Powder
		{ 33, "ROGUE", { { FADELEAF, 7, 9, 1 } }, { true } },
		{ 60, "MAGE", { Vials(EMPTY, 20), { DUST, 15, 1, 1 }, { FADELEAF, 7, 9, 1 } }, { true, false, true } },
	}) do
		for _, lean in ipairs({ false, true }) do
			local e, Decide = LeanCharacter({}, case[3])
			e.settings.leanBags, e.settings.keepCraftingMaterials = lean, false
			e.level = case[1]
			e.UnitClass = function() return case[2], case[2], 4 end
			for slot, sold in ipairs(case[4]) do
				local sell, reason = Decide(slot)
				assert(sell == sold, index .. " slot " .. slot .. ": " .. tostring(reason))
			end
		end
	end
end

-- The loot alert with the client's own loot strings. `alerts` lists what is on screen after each
-- showing, `sounds` how many were played; Loot(message) is one "You receive loot" line.
local function LootAlertEnvironment(forever)
	local e = NewEnvironment(forever)
	LoadRealConfig(e)
	e.LOOT_ITEM_SELF, e.LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %s", "You receive loot: %sx%d"
	e.LOOT_ITEM_BONUS_ROLL_SELF = "You receive bonus loot: %s"
	e.LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE = "You receive bonus loot: %sx%d"
	e.SOUNDKIT = { UI_EPICLOOT_TOAST = 1 }
	e.sounds, e.UIParent = 0, {}
	e.PlaySound = function() e.sounds = e.sounds + 1 end
	local strings = {}
	local function Widget()
		local widget = { shown = true, scripts = {} }
		return setmetatable(widget, { __index = function(_, name)
			if name == "SetText" then return function(self, text) self.text = text end end
			if name == "SetShown" then return function(self, shown) self.shown = shown end end
			if name == "Show" then return function(self) self.shown = true end end
			if name == "Hide" then return function(self) self.shown = false end end
			if name == "IsShown" then return function(self) return self.shown end end
			if name == "SetScript" then return function(self, event, callback) self.scripts[event] = callback end end
			if name == "CreateFontString" then
				return function(self)
					local fontString = Widget()
					fontString.parent = self
					strings[#strings + 1] = fontString
					return fontString
				end
			end
			if name:find("^Create") then return function(self) local child = Widget() child.parent = self return child end end
			if name:find("^%u") then return function() end end
		end })
	end
	local plain = e.CreateFrame
	e.CreateFrame = function(kind, name, parent) return parent and Widget() or plain(kind) end
	-- The texts on screen, top to bottom.
	e.Shown = function()
		local shown = {}
		for _, fontString in ipairs(strings) do
			local visible, widget = true, fontString
			while widget do visible, widget = visible and widget.shown, widget.parent end
			if visible and fontString.text then shown[#shown + 1] = (fontString.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|H.-|h", ""):gsub("|[hr]", "")) end
		end
		return table.concat(shown, " / ")
	end
	e.Load("LootAlert")
	e.jj.LootAlert.Initialize()
	-- An item with its price for one; returns its link as the chat prints it.
	e.MakeItem = function(id, price, fields)
		local link = "|cffffffff|Hitem:" .. id .. "::::|h[Item " .. id .. "]|h|r"
		local item = { id = id, vendor = 1, quality = 1, maxStack = 20, classID = 7 }
		for key, value in pairs(fields or {}) do item[key] = value end
		e.items[link], e.prices[link] = item, price
		return link
	end
	e.Loot = function(...) for _, message in ipairs({ ... }) do e.Fire("CHAT_MSG_LOOT", message) end end
	e.Settle = function() e.Tick(1) e.Tick(1) end
	return e
end

tests["a valuable drop is shown once with its count, price and a chat link"] = function()
	local e = LootAlertEnvironment(true)
	local lotus = e.MakeItem(1, 450000)
	e.Loot("You receive loot: " .. lotus)
	assert(e.sounds == 0 and e.Shown() == "", "nothing is done while looting")
	e.Settle()
	assert(e.Shown() == "Item 1 / x1 - 45g", e.Shown())
	assert(e.sounds == 1)
	assert(e.messages[#e.messages]:find(lotus .. " x1 - 45g", 1, true), e.messages[#e.messages])
end

tests["only what you loot yourself is alerted"] = function()
	local e = LootAlertEnvironment(true)
	local lotus = e.MakeItem(1, 450000)
	for _, message in ipairs({
		"Someone receives loot: " .. lotus .. ".", "You receive item: " .. lotus, "You create: " .. lotus .. ".",
		"You won: " .. lotus, "You are refunded: " .. lotus .. ".", "You receive loot: ", "x You receive loot: " .. lotus,
	}) do
		e.Loot(message)
		e.Settle()
		assert(e.sounds == 0, message)
	end
	e.Loot("You receive bonus loot: " .. lotus)
	e.Settle()
	assert(e.sounds == 1, "a bonus roll")
	e.issecretvalue = function() return true end
	e.Loot("You receive loot: " .. lotus)
	e.Settle()
	assert(e.sounds == 1, "a message addons may not read")
end

tests["the alert's minimum is for the whole stack, by client"] = function()
	for _, client in ipairs({ { true, 10000 }, { false, 10000000 } }) do
		local forever, minimum = client[1], client[2]
		for index, case in ipairs({
			{ minimum, 1, true }, { minimum - 1, 1, false }, { minimum / 20, 20, true }, { minimum / 20, 19, false },
		}) do
			local e = LootAlertEnvironment(forever)
			e.Loot("You receive loot: " .. e.MakeItem(1, case[1]) .. (case[2] > 1 and "x" .. case[2] or ""))
			e.Settle()
			assert((e.sounds == 1) == case[3], tostring(forever) .. " " .. index)
		end
	end
	local e = LootAlertEnvironment(true)
	e.settings.lootAlertMinimum = 450001
	e.Loot("You receive loot: " .. e.MakeItem(1, 450000))
	e.Settle()
	assert(e.sounds == 0)
end

tests["no alert for what can't be auctioned or has no recent price"] = function()
	for index, case in ipairs({
		{ { quality = 0 } }, { { bindType = 1 } }, { { bindType = 4 } }, { { bindType = 7 } }, { { bindType = 8 } },
		{ { bindType = 9 } }, { { bindType = 2 }, true }, { { bindType = 3 }, true },
		{ { vendor = 900000 }, false, 0 },              -- a vendor price is no auction price
		{ {}, false, nil, 30 }, { {}, true, nil, 7 },   -- days since the price was seen
	}) do
		local e = LootAlertEnvironment(true)
		local price = case[3] ~= 0 and 450000 or nil
		if case[4] then
			e.Auctionator.API.v1.GetAuctionAgeByItemLink = function() return case[4] end
		end
		e.Loot("You receive loot: " .. e.MakeItem(1, price, case[1]))
		e.Settle()
		assert((e.sounds == 1) == (case[2] == true), "case " .. index)
	end
	local e = LootAlertEnvironment(false)
	e.C_Item.IsItemBindToAccountUntilEquip = function() return true end
	e.Loot("You receive loot: " .. e.MakeItem(1, 45000000, { bindType = 2 }))
	e.Settle()
	assert(e.sounds == 0, "warbound by its bonuses, not its bind type")
end

tests["valuable drops at once share one alert and one sound, dearest first"] = function()
	local e = LootAlertEnvironment(true)
	local link = {}
	for id = 1, 5 do link[id] = e.MakeItem(id, id * 10000 + (id == 2 and 550 or 0)) end
	e.Loot("You receive loot: " .. link[1], "You receive loot: " .. link[2], "You receive loot: " .. link[1])
	e.Settle()
	assert(e.Shown() == "Item 2 / x1 - 2g 5s 50c / Item 1 / x2 - 2g", e.Shown())
	assert(e.sounds == 1)
	-- More while it is on screen: added to it, and what does not fit is counted.
	e.Loot("You receive loot: " .. link[3], "You receive loot: " .. link[4], "You receive loot: " .. link[5])
	e.Settle()
	assert(e.Shown() == "Item 5 / x1 - 5g / Item 4 / x1 - 4g / Item 3 / x1 - 3g / and 2 more", e.Shown())
	assert(e.sounds == 2 and #e.messages == 5, "every one is in the chat")
end

tests["an item the client has yet to load is alerted once it has"] = function()
	local e = LootAlertEnvironment(true)
	local link, Loaded = e.MakeItem(1, 450000, { uncached = true }), nil
	e.Item = { CreateFromItemLink = function(_, asked)
		assert(asked == link)
		return { ContinueOnItemLoad = function(_, callback) Loaded = callback end }
	end }
	e.Loot("You receive loot: " .. link)
	e.Settle()
	assert(e.sounds == 0 and Loaded)
	e.items[link].uncached = nil
	Loaded()
	e.Settle()
	assert(e.sounds == 1)
end

tests["the loot alert follows its setting and JustJunk's own"] = function()
	local e = LootAlertEnvironment(true)
	local message = "You receive loot: " .. e.MakeItem(1, 450000)
	e.settings.lootAlert = false
	e.Loot(message)
	e.Settle()
	e.settings.lootAlert = true
	e.jj.ConfigModule.Set(nil, "enabled", false)
	e.Loot(message)
	e.Settle()
	assert(e.sounds == 0)
	e.jj.ConfigModule.Set(nil, "enabled", true)
	e.settings.enabled = false
	e.Loot(message)
	e.Settle()
	assert(e.sounds == 1, "Merchant Automation has no say")
end

tests["lean bags values a stack by what is in it"] = function()
	local e, Decide = LeanCharacter({ [COOKING] = 92 }, { { 2677, 7, 8, 1, price = 400 } })
	e.settings.leanBags, e.settings.goldPerHour = true, 0
	local sell, reason = Decide(1)
	assert(sell and reason == "too few to be worth a bag slot", tostring(reason))
	e.bags[0][1].stackCount = 4
	sell, reason = Decide(1)
	assert(not sell and reason:find("worth more on AH", 1, true), tostring(reason))
end

tests["lean bags lets go of food and drink you have outgrown or don't need"] = function()
	local wellFed = { [4592] = "attackpower", [5525] = "stamina", [4457] = "stamina", [6657] = "stamina", [13810] = "stamina" }
	local helper = {
		GetPrecombatBuffCategory = function(id) return wellFed[id] and "food" or nil end,
		GetPrecombatBuffItems = function()
			local list = {}
			for id, stat in pairs(wellFed) do list[#list + 1] = { id = id, stat = stat } end
			return list
		end,
		GetBestRecoveryItem = function(kind) return kind == "drink" and 1179 or nil end,
	}
	local function Food(count, level, id, spell) return { id or 4541, 0, 5, count, level, useSpell = spell or "Food" } end
	for index, case in ipairs({
		-- level, stacks, whether the first is sold, and was without Lean Bags
		{ 22, { Food(9, 5) }, false, false },                                 -- few and outgrown, but the best carried
		{ 22, { Food(10, 5) }, false, false },                                -- a useful amount
		{ 22, { Food(2, 5), Food(20, 5, 4542) }, true, true },                -- plenty of the same tier beside it
		{ 22, { Food(3, 1), Food(5, 5, 4542) }, true, false },                -- the lower of two leftovers
		{ 22, { Food(6, 1), Food(5, 5, 4542) }, false, false },               -- fewer of the higher than of the lower
		{ 22, { Food(5, 5, 4542), Food(3, 1) }, false, false },               -- the higher of them
		{ 26, { Food(20, 5), Food(5, 15, 4542) }, false, false },             -- 5 of a higher one don't outgrow it
		{ 26, { Food(5, 15, 4542), Food(20, 5) }, false, false },             -- nor is it sold for the lower stack
		{ 22, { Food(2, 5), Food(20, 25, 4542) }, false, false },             -- the higher one can't be used yet
		{ 22, { Food(9, 5, 1205, "Drink"), Food(18, 1, 159, "Drink") }, false, false }, -- the best water left
		{ 14, { Food(2, 5) }, false, false },                                 -- still your tier
		{ 22, { Food(2, 1, 1179, "Drink"), Food(20, 5, 1205, "Drink") }, false, false }, -- the helper's pick
		{ 22, { Food(1, 5, 4592, "Nutritious Food") }, false, false },        -- the only buff food
		{ 22, { Food(1, 5, 4592, "Nutritious Food"), Food(20, 5, 5525, "Nutritious Food") }, true, false }, -- buff food leftover
		{ 22, { Food(20, 5, 4592, "Nutritious Food") }, false, false },       -- best for its stat
		{ 22, { Food(20, 15, 5525, "Nutritious Food"), Food(10, 20, 4457, "Nutritious Food") }, true, false }, -- not the best for it
		{ 22, { Food(20, 15, 5525, "Nutritious Food"), Food(5, 20, 4457, "Nutritious Food") }, false, false }, -- too few of the best
		{ 22, { Food(1, 1, 6657, "Savory Deviate Delight") }, false, false }, -- does something else
		{ 8, { Food(5, 1, 6657, "Own Effect"), Food(5, 5, 13810, "Own Effect") }, false, false }, -- not one of a tier
		{ 22, { Food(2, 0) }, false, false },                                 -- no level to go by
	}) do
		local e, Decide = LeanCharacter({}, case[2])
		e.level = case[1]
		e.LibStub = function(name) return name == "JustAC-SpellDB" and helper or nil end
		local sell, reason = Decide(1)
		assert(sell == case[4], index .. " before: " .. tostring(reason))
		e.settings.leanBags = true
		e.now = e.now + 5
		sell, reason = Decide(1)
		assert(sell == case[3], index .. " lean: " .. tostring(reason))
	end
end

tests["the only drink you carry is never sold"] = function()
	for _, helper in ipairs({ false, { GetBestRecoveryItem = function(kind) return kind == "drink" and 1179 or nil end } }) do
		for _, lean in ipairs({ false, true }) do
			for _, level in ipairs({ 5, 15, 30, 60 }) do
				for _, count in ipairs({ 1, 9, 10, 20 }) do
					local e, Decide = LeanCharacter({}, { { 1179, 0, 5, count, 5, useSpell = "Drink" } })
					e.level = level
					e.LibStub = function(name) return name == "JustAC-SpellDB" and helper or nil end
					e.settings.leanBags = lean
					local sell, reason = Decide(1)
					assert(not sell, count .. " at level " .. level .. ": " .. tostring(reason))
				end
			end
		end
	end
end

tests["food or drink that can't be compared with what you carry is kept"] = function()
	for name, setup in pairs({
		["no use spell name"] = function(e) e.C_Item.GetItemSpell = function() return nil end end,
		["the use spell lookup fails"] = function(e) e.C_Item.GetItemSpell = function() error("changed") end end,
		["the bag scan fails"] = function(e)
			local decide = e.jj.ItemEngine.GetBagSlotDecision
			e.jj.Utils.IterateBagSlots = function() error("changed") end
			e.jj.ItemEngine.GetBagSlotDecision = decide
		end,
	}) do
		for _, lean in ipairs({ false, true }) do
			for _, count in ipairs({ 5, 20 }) do
				local e, Decide = LeanCharacter({}, { { 1179, 0, 5, count, 5, useSpell = "Drink" } })
				e.level = 30
				e.settings.leanBags = lean
				setup(e)
				local sell, reason = Decide(1)
				assert(not sell, name .. ", " .. count .. ": " .. tostring(reason))
			end
		end
	end
end

tests["food filed outside the food subclass is food all the same"] = function()
	local e, Decide = LeanCharacter({}, { { 238637, 0, 8, 20, 55, useSpell = "Food" }, { 4541, 0, 5, 20, 5, useSpell = "Food" } })
	e.level = 60
	local sell, reason = Decide(1)
	assert(not sell and reason == "best of its type", tostring(reason))
	assert(Decide(2), "the lower food is outgrown")
end

tests["food and drink are told by their use spell whatever subclass they are filed under"] = function()
	for _, forever in ipairs({ false, true }) do
		for _, spell in ipairs({ "Food", "Drink" }) do
			local e = NewEnvironment(forever)
			e.level = 40
			e.C_Spell = { GetSpellName = function(id) return ({ [430] = "Drink", [433] = "Food" })[id] end }
			local function Carry(slot, id, subClass, level)
				local _, item = PutItemOf(e, slot, id, 0, subClass, 1, 1, nil, 20)
				item.reqLevel, item.useSpell = level, spell
			end
			Carry(1, 33236, 8, 25)
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(not sell, "alone: " .. tostring(reason))
			Carry(2, 1179, 5, 5)
			e.now = e.now + 5
			sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(not sell, "beside a lower one: " .. tostring(reason))
			assert(e.jj.ItemEngine.GetBagSlotDecision(0, 2), "the lower one is outgrown")
		end
	end
end

tests["the one food that restores mana as well is not outgrown by plain food"] = function()
	local e, Decide = LeanCharacter({}, { { 3448, 0, 5, 3, 0, useSpell = "Food" }, { 4541, 0, 5, 20, 5, useSpell = "Food" } })
	e.level = 12
	for _, lean in ipairs({ false, true }) do
		e.settings.leanBags = lean
		local sell, reason = Decide(1)
		assert(not sell, tostring(reason))
	end
end

tests["the best drink in the bank is not junk"] = function()
	local BANK = 7
	local e = LeanCharacter({}, { { 159, 0, 5, 3, 1, useSpell = "Drink" } })
	e.level = 30
	e.bags[BANK], e.sizes[BANK] = e.bags[BANK] or {}, 1
	local _, item = e.Put(BANK, 1, 1179, 5, 20, 1, 20)
	item.classID, item.subClass, item.reqLevel, item.useSpell = 0, 5, 5, "Drink"
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(BANK, 1)
	assert(not sell, tostring(reason))
end

tests["lean bags does not keep raw fish as food"] = function()
	local e, Decide = LeanCharacter({}, { { 4592, 7, 8, 4, 5, useSpell = "Food" } })
	e.level = 22
	e.settings.leanBags = true
	local sell, reason = Decide(1)
	assert(sell, tostring(reason))
end

tests["lean bags judges banked buff food against what you carry"] = function()
	local wellFed = { [5525] = "stamina", [4457] = "stamina" }
	local helper = {
		GetPrecombatBuffCategory = function(id) return wellFed[id] and "food" or nil end,
		GetPrecombatBuffItems = function() return { { id = 5525, stat = "stamina" }, { id = 4457, stat = "stamina" } } end,
	}
	local BANK = 7
	for index, case in ipairs({
		-- banked id and level, carried id and level, whether the banked one is junk
		{ 5525, 15, nil, nil, false },
		{ 5525, 15, 4457, 5, false },
		{ 4457, 5, 5525, 15, true },
		{ 5525, 15, 4457, 30, false }, -- not usable yet
	}) do
		local e = LeanCharacter({}, case[3] and { { case[3], 0, 5, 20, case[4], useSpell = "Nutritious Food" } } or {})
		e.level = 22
		e.LibStub = function(name) return name == "JustAC-SpellDB" and helper or nil end
		e.bags[BANK], e.sizes[BANK] = e.bags[BANK] or {}, 1
		local _, item = e.Put(BANK, 1, case[1], 5, 20, 1, 20)
		item.classID, item.subClass, item.reqLevel, item.useSpell = 0, 5, case[2], "Nutritious Food"
		e.settings.leanBags = true
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(BANK, 1)
		assert(sell == case[5], index .. ": " .. tostring(reason))
	end
end

tests["lean bags is a WoW Forever setting"] = function()
	for _, forever in ipairs({ true, false }) do
		local e, Decide = LeanCharacter({ [COOKING] = 92 }, { { 2677, 7, 8, 1 } }, forever)
		assert(e.leanBagsDefault == forever, "on by default, on WoW Forever only")
		local selling = e.jj.ConfigUI.CreateSellingOptions().args
		assert((selling.behavior.args.leanBags ~= nil) == forever)
		e.settings.leanBags = true
		assert(Decide(1) == forever)
		assert(selling.tradegoods.args.levelingMaterialsOnly.disabled() == forever, "it includes leveling mode")
	end
end

tests["unpriced gear with an untrained skill sells once it scores as no upgrade"] = function()
	for _, case in ipairs({ { "not_upgrade", true }, { "upgrade", false } }) do
		local e = NewEnvironment(true)
		e.UnitClass = function() return "Hunter", "HUNTER", 3 end
		e.IsPlayerSpell = function(id) return id ~= 266 end -- knows everything but Guns
		PutItemOf(e, 1, 2511, 2, 3, 300, 1) -- white rifle, not bound, no AH price
		e.items["item:2511"].equipSlot = "INVTYPE_RANGEDRIGHT"
		e.JustQuest = { GearScoring = { version = 1, EvaluateItem = function()
			return { status = case[1], isUpgrade = case[1] == "upgrade", requirementsNotMet = true }
		end } }
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[2], case[1] .. ": " .. tostring(reason))
	end
end

tests["legendary items are always kept"] = function()
	local e = NewEnvironment(true)
	e.UnitClass = function() return "Mage", "MAGE", 8 end
	local slot = PutItemOf(e, 1, 1, 2, 3, 300, 5) -- a legendary gun a mage can never use
	slot.bound = true
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "always kept: legendary", tostring(reason))
end

tests["forever scores gear you can't use yet and keeps only real upgrades"] = function()
	for _, case in ipairs({
		-- scorer verdict, item level, expected sell
		{ { status = "upgrade", isUpgrade = true, requirementsNotMet = true }, 10, false },
		{ { status = "not_upgrade", isUpgrade = false, requirementsNotMet = true }, 10, true },
		{ { status = "unknown", reason = "off-role primary stats not evaluated" }, 10, true },
		{ { status = "unknown", reason = "off-role primary stats not evaluated" }, 95, false },
		{ { status = "unknown", reason = "effect not valued: Hunter's Mark" }, 10, false },
		{ { status = "unknown", reason = "on your best-in-slot list" }, 10, false },
		{ { status = "unknown", reason = "item data unavailable", retryable = true }, 10, false },
	}) do
		local e = NewEnvironment(true)
		e.UnitClass = function() return "Hunter", "HUNTER", 3 end
		local slot = PutItemOf(e, 1, 2511, 2, 3, 300, 1, 300) -- white rifle, AH price equals vendor
		slot.bound = true
		e.items["item:2511"].equipSlot, e.items["item:2511"].level = "INVTYPE_RANGEDRIGHT", case[2]
		e.JustQuest = { GearScoring = { version = 1, EvaluateItem = function() return case[1] end } }
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[3], tostring(case[1].status) .. "/" .. tostring(case[1].reason) .. ": " .. tostring(reason))
		if case[1].requirementsNotMet and not sell then
			assert(reason == "Forever gear-score upgrade once you can use it", reason)
		end
	end
end

tests["forever gear scoring prefers JustGear and falls back to JustQuest"] = function()
	local function Scorer(status)
		return { GearScoring = { version = 1, EvaluateItem = function()
			return { status = status, isUpgrade = status == "upgrade" }
		end } }
	end
	for _, case in ipairs({
		-- JustGear, JustQuest, expected sell
		{ Scorer("not_upgrade"), Scorer("upgrade"), true },
		{ nil, Scorer("not_upgrade"), true },
		{ { GearScoring = { version = 2 } }, Scorer("upgrade"), false },
		{ nil, nil, false },
	}) do
		local e = NewEnvironment(true)
		e.UnitClass = function() return "Hunter", "HUNTER", 3 end
		local slot = PutItemOf(e, 1, 2511, 2, 3, 300, 1, 300)
		slot.bound = true
		e.items["item:2511"].equipSlot = "INVTYPE_RANGEDRIGHT"
		e.JustGear, e.JustQuest = case[1], case[2]
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[3], tostring(reason))
	end
end

tests["food and drink recommended before combat are kept"] = function()
	local function Env(withLibrary)
		local e = NewEnvironment(true)
		e.level = 12
		PutItemOf(e, 1, 13935, 0, 5, 10, 1, nil, 5)   -- Baked Salmon: Well Fed buff food
		PutItemOf(e, 2, 4599, 0, 5, 10, 1, nil, 10)   -- recovery food pick
		PutItemOf(e, 3, 1179, 0, 5, 10, 1, nil, 5)    -- recovery drink pick
		PutItemOf(e, 4, 117, 0, 5, 10, 1, nil, 5)     -- other plain food
		for slot, spell in ipairs({ "Nutritious Food", "Food", "Drink", "Food" }) do
			e.items[e.bags[0][slot].hyperlink].useSpell = spell
			e.items[e.bags[0][slot].hyperlink].reqLevel = slot == 4 and 1 or 5
		end
		if withLibrary then
			local spellDB = {
				GetPrecombatBuffCategory = function(id) return id == 13935 and "food" or nil end,
				GetBestRecoveryItem = function(kind) return kind == "food" and 4599 or 1179 end,
			}
			e.LibStub = function(name, silent)
				assert(silent == true)
				return name == "JustAC-SpellDB" and spellDB or nil
			end
		end
		return e
	end
	local e = Env(true)
	local expected = { "pre-pull buff food", "recovery food", "recovery drink" }
	for slot = 1, 3 do
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, slot)
		assert(not sell and reason == expected[slot], slot .. ": " .. tostring(reason))
	end
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 4), "other food is judged on price")
	local link = e.AddLoot(50, 0)
	e.items[link].classID = e.jj.ITEM_CLASS.QUESTITEM
	local junk = e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, true)
	assert(not junk or junk.itemID == 117, "make room never offers recommended food")
	e = Env(false)
	for slot = 1, 3 do
		assert(not e.jj.ItemEngine.GetBagSlotDecision(0, slot), "without the checklist the best of each is kept")
	end
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 4), "lower food still sells")
end

-- A level 16 character carrying one consumable per entry, in slot order:
-- { required level, use spell, options }. Item 100 + slot; the pre-pull checklist
-- knows items marked wellFed. No auction prices unless given.
local function Consumables(forever, entries, helper)
	local e = NewEnvironment(forever)
	e.level = 16
	local wellFed, buffFood = {}, {}
	for slot, entry in ipairs(entries) do
		local options = entry[3] or {}
		local id = 100 + (options.sameAs or slot)
		local bagSlot, item = PutItemOf(e, slot, id, options.class or 0, options.subClass or 5,
			options.vendor or 1, options.quality or 1, options.price, options.count or 10)
		bagSlot.bound = options.bound
		item.reqLevel, item.useSpell = entry[1], entry[2]
		wellFed[id] = options.wellFed
		if options.wellFed and not options.sameAs then
			local stat = options.stat or "stamina"
			if options.stat == false then stat = nil end
			buffFood[#buffFood + 1] = { id = id, stat = stat }
		end
	end
	helper = helper or {}
	helper.GetPrecombatBuffCategory = function(id) return wellFed[id] and "food" or nil end
	helper.GetPrecombatBuffItems = function(category) return category == "food" and buffFood or nil end
	e.LibStub = function(name) return name == "JustAC-SpellDB" and helper or nil end
	return e
end

local function AssertDecisions(name, e, expected)
	for slot, want in ipairs(expected) do
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, slot)
		local label = name .. ", slot " .. slot .. ": " .. tostring(reason)
		assert(sell == (want == "outgrown consumable" or want == "sell"), label)
		assert(want == "sell" or reason == want, label)
	end
end

tests["the best consumable of each type you carry is kept, whatever its level"] = function()
	local P, F, B = { subClass = 1 }, { subClass = 5 }, { subClass = 7 }
	-- Every one is far below level 16, but each is the best of its type.
	AssertDecisions("one of each", Consumables(nil, {
		{ 3, "Healing Potion", P }, { 5, "Restore Mana", P }, { 5, "Food", F }, { 1, "Drink", F }, { 0, "First Aid", B },
	}), { "best of its type", "best of its type", "best of its type", "best of its type", "best of its type" })
	-- A lower tier goes only because a better usable one is there. Food for a later level
	-- is kept as well, but does not make today's food outgrown: you can't eat it yet.
	AssertDecisions("tiers", Consumables(nil, {
		{ 1, "Food", F }, { 5, "Food", F }, { 25, "Food", F }, { 1, "Drink", F },
	}), { "outgrown consumable", "best of its type", "best of its type", "best of its type" })
	-- Close to your level is not outgrown, even next to something better.
	AssertDecisions("near your level", Consumables(nil, {
		{ 7, "Food", { subClass = 5, wellFed = true } }, { 15, "Food", F },
	}), { "pre-pull buff food", "best of its type" })
	-- Grey food is junk, never the best of its type.
	AssertDecisions("grey", Consumables(nil, {
		{ 5, "Food", F }, { 15, "Food", { subClass = 5, quality = 0 } },
	}), { "best of its type", "sell" })
end

tests["outgrown consumables lose their automatic keeps once something better is carried"] = function()
	local better = { 15, "Food", { subClass = 5 } }
	-- Buff food is outgrown by better buff food; regular food is a type of its own.
	AssertDecisions("well fed", Consumables(nil, { { 6, "Food", { wellFed = true } },
		{ 15, "Food", { subClass = 5, wellFed = true } } }), { "outgrown consumable" })
	AssertDecisions("well fed beside regular food", Consumables(nil, { { 6, "Food", { wellFed = true } }, better }),
		{ "pre-pull buff food" })
	AssertDecisions("no required level", Consumables(nil, { { 0, "Food", { wellFed = true } }, better }),
		{ "pre-pull buff food" })
	-- What the helper would have you use now is kept at any level.
	AssertDecisions("helper picks", Consumables(nil, {
		{ 6, "Food", {} }, better, { 1, "Strength", { subClass = 2 } }, { 11, "Strength", { subClass = 2 } },
	}, {
		GetBestRecoveryItem = function(kind) return kind == "food" and 101 or nil end,
		GetPrecombatBuffCategories = function() return { "flask" } end,
		GetBestOwnedBuff = function() return { id = 103 } end,
	}), { "recovery food", "best of its type", "pre-pull buff", "sell" })
	-- Soulbound consumables are kept on WoW Forever only.
	AssertDecisions("soulbound", Consumables(true, { { 6, "Food", { bound = true } }, better }),
		{ "outgrown consumable" })
	AssertDecisions("soulbound, nothing better", Consumables(true, { { 6, "Light", { bound = true, subClass = 8 } }, better }),
		{ "soulbound consumable" })
end

tests["outgrown consumables need four times the auction profit, crafting materials do not"] = function()
	-- WoW Forever: 50c per item, about 39c of sale cost over 20 units, 1c vendor each.
	local better = { 15, "Food", { subClass = 5 } }
	local function Keeps(entry, setup)
		local e = Consumables(true, { entry, better })
		if setup then setup(e) end
		return not e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	end
	assert(Keeps({ 7, "Food", { price = 60, count = 20 } }), "near your level: 54c each is over 50c")
	assert(not Keeps({ 6, "Food", { price = 60, count = 20 } }), "outgrown: 54c each is under 2s")
	assert(Keeps({ 6, "Food", { price = 220, count = 20 } }), "outgrown: 2s 6c each is over 2s")
	assert(Keeps({ 6, "Food", { price = 60, count = 20 } }, function(e)
		e.settings.consumableItemKeepAbove = 10
	end), "the bar follows the player's own threshold")
	assert(Keeps({ 6, "Food", { price = 60, count = 20 } }, function(e)
		e.settings.craftReagents = { ["Player-alt"] = { [171] = { [101] = 0 } } }
	end), "a reagent for any of your characters is never outgrown")
	assert(Keeps({ 6, "Food", { class = 7, subClass = 9, price = 60, count = 20 } }), "trade goods have no level rule")
end

tests["a better consumable in another subclass keeps the protection of its type"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = Consumables(forever, {
			{ 5, "First Aid", { subClass = 7, count = 20 } }, { 15, "First Aid", { subClass = 8, count = 20 } } })
		AssertDecisions("bandages", e, { "outgrown consumable", "best of its type" })
	end
end

tests["every stack of your best consumable is kept"] = function()
	local food = function(count, extra)
		local options = { subClass = 5, count = count }
		for k, v in pairs(extra or {}) do options[k] = v end
		return { 15, "Food", options }
	end
	for _, forever in ipairs({ false, true }) do
		AssertDecisions("three stacks", Consumables(forever, {
			food(4), food(20, { sameAs = 1 }), food(20, { sameAs = 1 }) }),
			{ "best of its type", "best of its type", "best of its type" })
		-- However little it sells for.
		AssertDecisions("cheap stacks", Consumables(forever, { food(20, { price = 2 }), food(7, { price = 2, sameAs = 1 }) }),
			{ "best of its type", "best of its type" })
		-- Every stack of an outgrown one goes.
		AssertDecisions("outgrown stacks", Consumables(forever, { food(20), food(20, { sameAs = 1 }),
			{ 5, "Food", { subClass = 5, count = 20 } }, { 5, "Food", { subClass = 5, count = 20, sameAs = 3 } } }),
			{ "best of its type", "best of its type", "outgrown consumable", "outgrown consumable" })
	end
	AssertDecisions("helper pick", Consumables(true, {
		food(20, { wellFed = true, bound = true }), food(7, { sameAs = 1, wellFed = true, bound = true }),
	}, { GetBestRecoveryItem = function(kind) return kind == "food" and 101 or nil end }),
		{ "pre-pull buff food", "pre-pull buff food" })
	-- Lesser food near your level is judged on price, each stack alike (54c each is over 50c).
	local e = Consumables(true, { food(20), { 7, "Food", { subClass = 5, count = 20, price = 60 } },
		{ 7, "Food", { subClass = 5, count = 20, price = 60, sameAs = 2 } } })
	for slot = 2, 3 do
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, slot)
		assert(not sell, "lesser stack in slot " .. slot .. ": " .. tostring(reason))
	end
end

tests["buff food and regular food sharing a spell name are each kept"] = function()
	-- Both eat with "Food". The cheap regular food is higher level; the buff food is
	-- what the helper lists as Well Fed.
	local entries = {
		{ 5, "Food", { subClass = 5, count = 20, wellFed = true } },
		{ 5, "Food", { subClass = 5, count = 7, sameAs = 1, wellFed = true } },
		{ 15, "Food", { subClass = 5, count = 20 } },
		{ 15, "Food", { subClass = 5, count = 6, sameAs = 3 } },
	}
	AssertDecisions("with the helper", Consumables(nil, entries),
		{ "pre-pull buff food", "pre-pull buff food", "best of its type", "best of its type" })
end

tests["buff food of each stat is its own type"] = function()
	-- A low speed food stays beside higher stamina food; a low stamina food goes.
	AssertDecisions("speed beside stamina", Consumables(nil, {
		{ 5, "Food", { subClass = 5, wellFed = true, stat = "speed" } },
		{ 5, "Food", { subClass = 5, wellFed = true, stat = "stamina" } },
		{ 15, "Food", { subClass = 5, wellFed = true, stat = "stamina" } },
	}), { "pre-pull buff food", "outgrown consumable", "pre-pull buff food" })
	-- A buff food listed with no stat could buff anything: never outgrown by another.
	AssertDecisions("unknown stats", Consumables(nil, {
		{ 5, "Food", { subClass = 5, wellFed = true, stat = false } },
		{ 15, "Food", { subClass = 5, wellFed = true, stat = false } },
	}), { "pre-pull buff food", "pre-pull buff food" })
end

tests["which consumable is best is looked at again once the bags settle"] = function()
	local e = Consumables(nil, { { 5, "Food", { subClass = 5, count = 20 } }, { 15, "Food", { subClass = 5, count = 20 } } })
	e.jj.ItemEngine.Initialize()
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "outgrown beside the better food")
	-- The better food is eaten up: what is left is the best.
	e.bags[0][2] = nil
	e.Fire("BAG_UPDATE_DELAYED")
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "best of its type", tostring(reason))
end

tests["only types whose best is protected can be outgrown"] = function()
	-- Scrolls have no best-of-type keep, so a better scroll can still sell: the lower
	-- one keeps its usual rules (54c each is over 50c) rather than going too.
	local scroll = { subClass = 4, price = 60, count = 20 }
	local e = Consumables(true, { { 6, "Stamina", scroll }, { 15, "Stamina", { subClass = 4, count = 20 } } })
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell, "lower scroll: " .. tostring(reason))
end

tests["a better consumable marked to sell does not make the others outgrown"] = function()
	local e = Consumables(nil, { { 5, "Food", { subClass = 5 } }, { 15, "Food", { subClass = 5 } } })
	e.settings.forceSellItems[102] = true
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "best of its type", "the food left after the sale: " .. tostring(reason))
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 2), "the marked food still sells")
end

local FUTURE_UPGRADE = { status = "upgrade", isUpgrade = true, requirementsNotMet = true }
local NOT_UPGRADE = { status = "not_upgrade", isUpgrade = false }

tests["unusable soulbound gear: never, armor not yet known, weapon not yet known"] = function()
	local RED = { r = 1, g = 0.125, b = 0.125 }
	for _, case in ipairs({
		-- name, class, item class/subclass, slot, tooltip line, unknown skill, expected sell, reason,
		-- JustGear verdict (nil: no gear scoring loaded)
		{ "another class's item", "WARRIOR", 1, 4, 4, "INVTYPE_CHEST",
			{ leftText = "Classes: Paladin", leftColor = RED }, nil, true, "gear your class can never use", FUTURE_UPGRADE },
		-- Gear scoring rates not-yet armor within its skill horizon; the armor-skill
		-- shortcut is only the fallback when no scorer is loaded.
		{ "chain boots before mail, rated a future upgrade", "HUNTER", 3, 4, 3, "INVTYPE_FEET", nil, 8737, false,
			"Forever gear-score upgrade once you can use it", FUTURE_UPGRADE },
		{ "chain boots before mail, not an upgrade", "HUNTER", 3, 4, 3, "INVTYPE_FEET", nil, 8737, true,
			"confirmed Forever gear-score non-upgrade", NOT_UPGRADE },
		{ "chain boots before mail, no gear scoring", "HUNTER", 3, 4, 3, "INVTYPE_FEET", nil, 8737, true,
			"armor you can't wear yet", nil },
		{ "gear for another role the player collects for", "HUNTER", 3, 4, 3, "INVTYPE_FEET", nil, 8737, false,
			"gear for your Tank role", { status = "not_upgrade", isUpgrade = false, otherRole = "Tank" } },
		{ "a shield for a tank role while a two-hander is worn", "WARRIOR", 1, 4, 6, "INVTYPE_SHIELD", nil, 9116, false,
			"gear for your Tank role", { status = "unknown", reason = "no hand free for this off-hand item", otherRole = "Tank" } },
		{ "untrained gun that scores as an upgrade", "HUNTER", 3, 2, 3, "INVTYPE_RANGEDRIGHT", nil, 266, false,
			"Forever gear-score upgrade once you can use it", FUTURE_UPGRADE },
	}) do
		local e = NewEnvironment(true)
		e.UnitClass = function() return case[2], case[2], case[3] end
		e.IsPlayerSpell = function(id) return id ~= case[8] end
		local slot = PutItemOf(e, 1, 1, case[4], case[5], 300, 2) -- green, soulbound
		slot.bound = true
		e.items["item:1"].equipSlot = case[6]
		e.C_TooltipInfo = { GetBagItem = function() return { lines = { case[7] } } end }
		if case[11] then
			e.JustGear = { GearScoring = { version = 1, EvaluateItem = function() return case[11] end } }
		end
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[9], case[1] .. ": " .. tostring(reason))
		-- A sale names the rule that decided it, not a generic pass.
		assert(reason == case[10], case[1] .. ": " .. tostring(reason))
	end
end

tests["unpriced tradeable green you can't use yet follows the gear score"] = function()
	for _, case in ipairs({
		-- name, item subclass, slot, unknown skill, JustGear verdict, expected sell, reason
		-- Mail comes at level 40, past the scorer's horizon: its "won't wear it in time" verdict.
		{ "chain boots, not an upgrade", 3, "INVTYPE_FEET", 8737, { status = "not_upgrade",
			reason = "you can't wear Mail until level 40", isUpgrade = false, pawnPercentUpgrade = 0,
			requirementsNotMet = true, unwearable = true }, false, "non-grey item, unknown market value" },
		-- Gun can be trained now, so the scorer rates it and flags the missing skill.
		{ "untrained gun, not an upgrade", 3, "INVTYPE_RANGEDRIGHT", 266, { status = "not_upgrade",
			isUpgrade = false, requirementsNotMet = true }, false, "non-grey item, unknown market value" },
		{ "chain boots, no gear scoring", 3, "INVTYPE_FEET", 8737, nil, true, "armor you can't wear yet" },
	}) do
		local e = NewEnvironment(true)
		e.UnitClass = function() return "Hunter", "HUNTER", 3 end
		e.IsPlayerSpell = function(id) return id ~= case[4] end
		local classID = case[3] == "INVTYPE_FEET" and e.jj.ITEM_CLASS.ARMOR or e.jj.ITEM_CLASS.WEAPON
		PutItemOf(e, 1, 1, classID, case[2], 300, 2) -- green, tradeable, no market price
		e.items["item:1"].equipSlot = case[3]
		if case[5] then
			e.JustGear = { GearScoring = { version = 1, EvaluateItem = function() return case[5] end } }
		end
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[6] and reason == case[7], case[1] .. ": " .. tostring(reason))
	end
end

tests["forever enchanters see when disenchanting still gives skill"] = function()
	for _, case in ipairs({
		{ 2, 12, 75, "disenchant: Enchanting skill (12/75)" },
		{ 3, 59, 150, "disenchant: Enchanting skill (59/150)" },
		{ 2, 75, 75, "disenchant for enchanting materials" },  -- waiting on a trainer
		{ 4, 65, 150, "disenchant for enchanting materials" },  -- past 60, an epic
	}) do
		local e = NewEnvironment(true)
		e.GetProfessions = function() return 1 end
		e.GetProfessionInfo = function() return "Enchanting", 0, case[2], case[3], 0, 0, 333 end
		local slot = PutItemOf(e, 1, 1, e.jj.ITEM_CLASS.ARMOR, 1, 50, case[1])
		slot.bound = true
		e.items["item:1"].equipSlot = "INVTYPE_CHEST"
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == case[4], case[2] .. ": " .. tostring(reason))
	end
end

tests["fishing gear, extra tools, gadgets and tabards are always kept"] = function()
	for _, case in ipairs({
		{ 6529, 0, 8, nil, "fishing gear" },                    -- Shiny Bauble
		{ 19972, 4, 1, "INVTYPE_HEAD", "fishing gear" },        -- Lucky Fishing Hat
		{ 15846, 0, 14, nil, "essential item" },                -- Salt Shaker
		{ 4471, 7, 11, nil, "essential item" },                 -- Flint and Tinder
		{ 7148, 4, 0, "INVTYPE_TRINKET", "essential item" },    -- Goblin Jumper Cables
		{ 5976, 4, 0, "INVTYPE_TABARD", "tabard" },             -- Guild Tabard
	}) do
		local e = NewEnvironment()
		PutItemOf(e, 1, case[1], case[2], case[3], 12, 1, 1, 5)
		e.items["item:" .. case[1]].equipSlot = case[4]
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == "always kept: " .. case[5], case[1] .. ": " .. tostring(reason))
		local link = e.AddLoot(50, 0)
		assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, true), case[1] .. " is never destroyed")
	end
end

tests["make room for quest loot only offers item types it can judge"] = function()
	local e = NewEnvironment()
	e.C_Item.GetItemSpell = function() end
	PutItemOf(e, 1, 2512, 6, 2, 1, 1, 1, 5)        -- arrows
	PutItemOf(e, 2, 2101, 11, 2, 1, 1, 1)          -- quiver
	PutItemOf(e, 3, 5655, 15, 5, 1, 1, 1)          -- mount
	PutItemOf(e, 4, 4, 9, 0, 1, 1, 1)              -- unknown recipe
	PutItemOf(e, 5, 5, 7, 11, 1, 1, 1)             -- soulbound crafting material
	e.items["item:5"].bindType = 1
	PutItemOf(e, 6, 6, 0, 8, 1, 1, 500)            -- ordinary consumable, worth the most
	local link = e.AddLoot(50, 0)
	local junk = assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1, true))
	assert(junk.itemID == 6, "only the consumable may be offered: " .. tostring(junk.itemID))
end

tests["consumables you would use are kept: best picks and your class's own"] = function()
	local RED, WHITE = { r = 1, g = 0.125, b = 0.125 }, { r = 1, g = 1, b = 1 }
	local e = NewEnvironment()
	local spellDB = {
		GetBestRecoveryItem = function(kind) return kind == "bandage" and 1 or nil end,
		GetBestHealingItem = function() return 2 end,
		GetPrecombatBuffCategories = function() return { "flask", "weaponEnchant" } end,
		GetBestOwnedBuff = function(category)
			if category == "flask" then return { id = 3 } end
			return { id = 4, source = "toy" }
		end,
	}
	e.LibStub = function(name) return name == "JustAC-SpellDB" and spellDB or nil end
	e.C_TooltipInfo = { GetBagItem = function(_, slot)
		if slot == 5 then return { lines = { { leftText = "Classes: Rogue, Druid", leftColor = WHITE } } } end
		if slot == 6 then return { lines = { { leftText = "Classes: Rogue", leftColor = RED } } } end
	end }
	for slot = 1, 6 do PutItemOf(e, slot, slot, 0, 8, 10, 1, nil, 5) end
	local expected = { "recovery bandage", "best healing item", "pre-pull buff", false, "made for your class", false }
	for slot = 1, 6 do
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, slot)
		if expected[slot] then
			assert(not sell and reason == expected[slot], slot .. ": " .. tostring(reason))
		else
			assert(sell, slot .. " is judged on price: " .. tostring(reason))
		end
	end
end

tests["forever camp, seed, disenchant and scroll items are kept for whoever uses them"] = function()
	for _, case in ipairs({
		-- item, class/subclass, professions, player class, turned-off skill, expected reason (nil: sold)
		{ 4470, 7, 11, {}, "WARRIOR", nil, "crafting material (Cooking)" },           -- Simple Wood, Cooking unlearned
		{ 4470, 7, 11, {}, "WARRIOR", 185, nil },                                     -- Cooking turned off
		{ 268415, 7, 9, { [182] = "Herbalism" }, "WARRIOR", nil, "crafting material (Herbalism)" }, -- seeds
		{ 268415, 7, 9, {}, "WARRIOR", nil, nil },
		{ 275724, 7, 12, { [333] = "Enchanting" }, "WARRIOR", nil, "crafting material (Enchanting)" }, -- Hexed Pendant
		{ 211786, 0, 4, {}, "MAGE", nil, "you can decipher this" },                    -- Scroll: CHAP BALK WELLES
		{ 211786, 0, 4, {}, "WARRIOR", nil, nil },
		{ 273636, 7, 11, {}, "WARRIOR", nil, "always kept: essential item" },          -- Chef's Knife
	}) do
		for _, leveling in ipairs({ false, true }) do
			local e = NewEnvironment(true)
			LoadRealConfig(e)
			Crafter(e, case[4])
			e.UnitClass = function() return case[5], case[5], 1 end
			PutItemOf(e, 1, case[1], case[2], case[3], 9, 1, nil, 5)
			e.jj.ConfigModule.Set("merchant", "levelingMaterialsOnly", leveling)
			-- Every profession window already read, with no recipe using this item.
			e.jj.ConfigModule.Set("merchant", "craftReagents",
				{ ["Player-1"] = { [185] = {}, [182] = {}, [333] = {} } })
			if case[6] then e.jj.ItemEngine.SetMaterialProfessionKept(case[6], false) end
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(sell == (case[7] == nil), case[1] .. " " .. case[5] .. ": " .. tostring(reason))
			if case[7] then assert(reason == case[7], case[1] .. ": " .. tostring(reason)) end
		end
	end
end

tests["forever keeps soulbound consumables, which only this character can use"] = function()
	local RED = { r = 1, g = 0.125, b = 0.125 }
	for _, case in ipairs({
		{ true, true, nil, false },                                             -- Forever, soulbound: kept
		{ true, false, nil, true },                                             -- Forever, tradeable: price decides
		{ true, true, { leftText = "Classes: Rogue", leftColor = RED }, true }, -- another class's
		{ false, true, nil, true },                                             -- Retail is unchanged
	}) do
		local e = NewEnvironment(case[1])
		local slot = PutItemOf(e, 1, 5816, 0, 8, 405, 1) -- Light of Elune
		slot.bound = case[2]
		e.C_TooltipInfo = { GetBagItem = function() return { lines = { case[3] } } end }
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[4], tostring(case[1]) .. "/" .. tostring(case[2]) .. ": " .. tostring(reason))
		if not sell then assert(reason == "soulbound consumable", reason) end
	end
end

tests["unpriced white gear that is no upgrade sells; greens stay kept"] = function()
	for _, case in ipairs({ { 1, true }, { 2, false } }) do
		local e = NewEnvironment(true)
		PutItemOf(e, 1, 1, 4, 1, 1, case[1]) -- cloth boots, tradeable, no AH price
		e.items["item:1"].equipSlot = "INVTYPE_FEET"
		e.JustQuest = { GearScoring = { version = 1, EvaluateItem = function()
			return { status = "not_upgrade", isUpgrade = false }
		end } }
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[2], "quality " .. case[1] .. ": " .. tostring(reason))
	end
end

-- Retail JustGear: JustGear's GearScoring plus the Gear Scoring choice ("justgear" or "pawn")
-- read from its Config module, as JustJunk reads them.
local function RetailJustGear(evaluate, scorer)
	return {
		GearScoring = { version = 1, EvaluateItem = evaluate },
		Core = { GetModule = function(name)
			if name == "Config" then return { RetailScorer = function() return scorer end } end
		end },
	}
end

tests["retail follows JustGear's verdict when it is the active scorer"] = function()
	local function Verdict(result) return function() return result end end
	local noOpinion = { status = "unknown", reason = "item slot not evaluated", noOpinion = true }
	for _, case in ipairs({
		-- name, JustGear (nil: none), item level, expected sell, expected reason
		{ "upgrade below item level", RetailJustGear(Verdict({ status = "upgrade", isUpgrade = true }), "justgear"),
			10, false, "gear-score upgrade" },
		{ "upgrade once usable", RetailJustGear(Verdict({ status = "upgrade", isUpgrade = true,
			requirementsNotMet = true }), "justgear"), 10, false, "gear-score upgrade once you can use it" },
		{ "your call", RetailJustGear(Verdict({ status = "unknown", reason = "trinket effects not evaluated" }), "justgear"),
			10, false, "upgrade score unknown, keeping: trinket effects not evaluated" },
		{ "still loading", RetailJustGear(Verdict({ status = "unknown", reason = "item data unavailable",
			retryable = true }), "justgear"), 10, false, "upgrade score unknown, keeping: item data unavailable" },
		{ "no upgrade near item level", RetailJustGear(Verdict({ status = "not_upgrade", isUpgrade = false }), "justgear"),
			150, true, "confirmed gear-score non-upgrade" },
		{ "no opinion falls back, low", RetailJustGear(Verdict(noOpinion), "justgear"),
			10, true, "below safety threshold (ilvl 10 <= 90)" },
		{ "no opinion falls back, near", RetailJustGear(Verdict(noOpinion), "justgear"),
			150, false, "within safety margin (ilvl 150 > 90)" },
		{ "nil falls back", RetailJustGear(Verdict(nil), "justgear"),
			10, true, "below safety threshold (ilvl 10 <= 90)" },
		{ "error falls back", RetailJustGear(function() error("boom") end, "justgear"),
			10, true, "below safety threshold (ilvl 10 <= 90)" },
		{ "Pawn chosen: item level", RetailJustGear(Verdict({ status = "upgrade", isUpgrade = true }), "pawn"),
			10, true, "below safety threshold (ilvl 10 <= 90)" },
		{ "choice unreadable: item level", { GearScoring = { version = 1,
			EvaluateItem = Verdict({ status = "upgrade", isUpgrade = true }) } },
			10, true, "below safety threshold (ilvl 10 <= 90)" },
		{ "no JustGear, low", nil, 10, true, "below safety threshold (ilvl 10 <= 90)" },
		{ "no JustGear, near", nil, 150, false, "within safety margin (ilvl 150 > 90)" },
	}) do
		local e = NewEnvironment(false)
		local slot = PutItemOf(e, 1, 1, 4, 1, 300, 2) -- cloth boots for a mage
		slot.bound = true
		e.items["item:1"].equipSlot, e.items["item:1"].level = "INVTYPE_FEET", case[3]
		e.JustGear = case[2]
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[4] and reason == case[5], case[1] .. ": " .. tostring(reason))
	end
end

tests["retail keeps an unpriced tradeable green JustGear rates no upgrade"] = function()
	local e = NewEnvironment(false)
	PutItemOf(e, 1, 1, 4, 1, 300, 2) -- cloth boots, tradeable, no AH price
	e.items["item:1"].equipSlot, e.items["item:1"].level = "INVTYPE_FEET", 150
	e.JustGear = RetailJustGear(function() return { status = "not_upgrade", isUpgrade = false } end, "justgear")
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "non-grey item, unknown market value", tostring(reason))
end

tests["bag markers repaint when JustGear's scores change on both clients"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local repaints, callbacks = 0, {}
		e.jj.BagMarkers = { UpdateAll = function() repaints = repaints + 1 end }
		e.EventRegistry = { RegisterCallback = function(_, event, fn) callbacks[event] = fn end }
		e.jj.ItemEngine.Initialize()
		assert(callbacks["JustGear.GearScoringChanged"], (forever and "forever" or "retail") .. ": listens for JustGear")
		callbacks["JustGear.GearScoringChanged"]()
		assert(repaints == 1, "markers repainted")
	end
end

tests["tools your recipes require are learned from the profession window and kept"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	Crafter(e, { [185] = "Cooking" })
	e.jj.ItemEngine.Initialize()
	local slot = PutItemOf(e, 1, 90001, 0, 8, 33, 1, 1)            -- a tool, not on the hand-made list
	slot.hyperlink = "|Hitem:90001|h[Camp Tinderbox]|h"
	e.items[slot.hyperlink] = e.items["item:90001"]
	local other = PutItemOf(e, 2, 90002, 0, 8, 33, 1, 1)           -- same type, not a tool
	other.hyperlink = "|Hitem:90002|h[Old Bucket]|h"
	e.items[other.hyperlink] = e.items["item:90002"]
	e.C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = 185 } end,
		GetAllRecipeIDs = function() return { 10 } end,
		GetRecipeSchematic = function() return { reagentSlotSchematics = {} } end,
		GetRecipeRequirements = function()
			return { { name = "Camp Tinderbox", met = true, type = 1 }, { name = "Anvil", met = false, type = 0 } }
		end,
	}
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "not known before the window is read")
	e.Fire("TRADE_SKILL_SHOW")
	e.Tick(1)
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "tool for Cooking", tostring(reason))
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 2), "an item that is no tool is still judged on price")
	assert(e.settings.craftTools["Player-1"][185]["Anvil"] == nil, "a required station is not an item")
end

-- JustLoot's frame handles the event before JustJunk's: the other dispatch order.
local function FireJustLootFirst(e, justLoot, event, ...)
	justLoot.scripts.OnEvent(justLoot, event, ...)
	for _, frame in ipairs(e.frames) do
		if frame ~= justLoot and frame.events[event] then frame.scripts.OnEvent(frame, event, ...) end
	end
end

local function MakeRoomMessages(e)
	local found = {}
	for _, message in ipairs(e.messages) do
		if tostring(message):find("Make Room", 1, true) then found[#found + 1] = message end
	end
	return found
end

tests["a hidden loot closed by full bags offers nothing, whichever addon sees the error first"] = function()
	for _, order in ipairs({ "JustJunk first", "JustLoot first" }) do
		local e = NewEnvironment()
		e.Put(0, 1, 1, 1)
		e.sizes[0] = 2
		e.AddLoot(2, 100)
		e.settings.replaceJunkWhenFull = true
		local justLoot = LoadJustLoot(e)
		e.Fire("LOOT_READY")
		assert(not e.lootFrameEvents.LOOT_OPENED, order .. ": the loot is hidden")
		e.Fire("LOOT_OPENED")
		e.Put(0, 2, 3, 1) -- the last slot fills while the loot is being taken
		if order == "JustLoot first" then
			FireJustLootFirst(e, justLoot, "UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		else
			e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
		end
		assert(e.closedLoot == 1, order .. ": the hidden loot closed")
		e.Tick()
		for _ = 1, 6 do e.Tick(0.1) end
		assert(not e.popup, order .. ": no destroy prompt for a loot that is already closed")
		assert(#MakeRoomMessages(e) == 0, order .. ": " .. tostring(MakeRoomMessages(e)[1]))
		assert(e.deleted == 0, order)
	end
end

tests["a bags-full error with no loot open still offers to make room after an earlier loot closed"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.settings.replaceJunkWhenFull = true
	e.Fire("LOOT_OPENED")
	e.Fire("LOOT_CLOSED")
	e.now = e.now + 1
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	for _ = 1, 6 do e.Tick(0.1) end
	assert(e.popup and e.popup.data.noLoot and e.deleted == 0)
end

tests["a stalled loot with free bag space says nothing; a bags-full error still explains itself"] = function()
	local function Env()
		local e = NewEnvironment()
		e.Put(0, 1, 1, 1)
		e.sizes[0] = 2 -- one general slot is free
		e.AddLoot(2, 100)
		e.settings.replaceJunkWhenFull = true
		return e
	end
	local function Settle(e)
		e.Tick()
		for _ = 1, 6 do e.Tick(0.1) end
		assert(not e.popup and e.deleted == 0)
		return #MakeRoomMessages(e)
	end

	-- JustLoot's no-progress timeout with its window showing: the loot stays open.
	local e = Env()
	local justLoot = LoadJustLoot(e)
	e.lootFrameVisible = true
	e.Fire("LOOT_OPENED")
	justLoot.scripts.OnUpdate(justLoot, 0.6)
	assert(not justLoot.scripts.OnUpdate and not e.closedLoot, "stalled with the loot left open")
	assert(Settle(e) == 0, "timeout stall: " .. tostring(MakeRoomMessages(e)[1]))

	e = Env()
	e.jj.OnLootStalled()
	assert(Settle(e) == 0, "stall handoff alone: " .. tostring(MakeRoomMessages(e)[1]))

	e = Env()
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	assert(Settle(e) == 1 and MakeRoomMessages(e)[1]:find("already have room", 1, true), "a real error explains itself")

	-- The error and the handoff it causes arrive in one frame, in either order.
	e = Env()
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.jj.OnLootStalled()
	assert(Settle(e) == 1, "error, then the stall handoff")

	e = Env()
	e.jj.OnLootStalled()
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	assert(Settle(e) == 1, "the stall handoff, then the error")
end

tests["bag markers repaint when combat ends while a gear scorer is loaded"] = function()
	for _, forever in ipairs({ false, true }) do
		local name = forever and "forever" or "retail"
		local e = NewEnvironment(forever)
		local repaints = 0
		e.jj.BagMarkers = { UpdateAll = function() repaints = repaints + 1 end }
		e.jj.ItemEngine.Initialize()
		e.Fire("PLAYER_REGEN_ENABLED")
		assert(repaints == 0, name .. ": nothing scored gear, so nothing changed")
		e.JustGear = { GearScoring = { version = 1, EvaluateItem = function() end } }
		e.Fire("PLAYER_REGEN_ENABLED")
		assert(repaints == 1, name .. ": markers repainted after combat")
	end
end

tests["retail keeps gear while JustGear defers scoring for combat, then follows its verdict"] = function()
	local e = NewEnvironment(false)
	local slot = PutItemOf(e, 1, 1, 4, 1, 300, 2) -- cloth boots for a mage
	slot.bound = true
	e.items["item:1"].equipSlot, e.items["item:1"].level = "INVTYPE_FEET", 10
	e.JustGear = RetailJustGear(function()
		if e.combat then
			return { status = "unknown", reason = "scoring deferred during combat", noOpinion = true }
		end
		return { status = "upgrade", isUpgrade = true }
	end, "justgear")
	e.combat = true
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "upgrade score unknown, keeping: scoring deferred during combat", tostring(reason))
	e.jj.ItemEngine.ResetSellSession()
	assert(not e.jj.ItemEngine.SellNextItem(), "nothing is sold on a verdict combat deferred")
	e.combat = false
	sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "gear-score upgrade", tostring(reason))
end

tests["retail does not sell on Pawn's silence where Pawn declined to judge"] = function()
	local ONE_HAND, TWO_HAND = "INVTYPE_WEAPON", "INVTYPE_2HWEAPON"
	local KEEP, SELL = "within safety margin (ilvl 95 > 90)", "within safety margin, not a Pawn upgrade"
	for _, case in ipairs({
		-- name, item slot type, worn main hand (nil: none), setup, expected reason
		{ "armor Pawn judged", "INVTYPE_FEET", nil, nil, SELL },
		{ "one-hander while a one-hander is worn", ONE_HAND, ONE_HAND, nil, SELL },
		{ "two-hander while a two-hander is worn", TWO_HAND, TWO_HAND, nil, SELL },
		{ "weapon with nothing worn", ONE_HAND, nil, nil, SELL },
		{ "one-hander while a two-hander is worn", ONE_HAND, TWO_HAND, nil, KEEP },
		{ "off-hand while a two-hander is worn", "INVTYPE_HOLDABLE", TWO_HAND, nil, KEEP },
		{ "two-hander while a one-hander is worn", TWO_HAND, ONE_HAND, nil, KEEP },
		{ "handedness switch that JustPawn has Pawn judge", ONE_HAND, TWO_HAND,
			function(e) e.JustPawn = { HandednessCase = function() return true end } end, SELL },
		{ "upgrade tracking on", "INVTYPE_FEET", nil,
			function(e) e.PawnOptions = { UpgradeTracking = true } end, KEEP },
		{ "a scale hiding one-hand upgrades", ONE_HAND, nil,
			function(e) e.PawnCommon.Scales.Main.DoNotShow1HUpgrades = true end, KEEP },
		{ "a scale hiding two-hand upgrades", TWO_HAND, nil,
			function(e) e.PawnCommon.Scales.Main.DoNotShow2HUpgrades = true end, KEEP },
		{ "a scale hiding the other hand's upgrades", ONE_HAND, nil,
			function(e) e.PawnCommon.Scales.Main.DoNotShow2HUpgrades = true end, SELL },
		{ "armor while Pawn has no data yet for the worn piece", "INVTYPE_FEET", nil,
			function(e)
				e.equipped = { [8] = "item:901" }
				local getData = e.PawnGetItemData
				e.PawnGetItemData = function(link) if link ~= "item:901" then return getData(link) end end
			end, KEEP },
		{ "a trinket", "INVTYPE_FEET", nil,
			function(e) e.PawnGetItemData = function(link) return { Link = link, InvType = "INVTYPE_TRINKET", Rarity = 2 } end end, KEEP },
		{ "an artifact", "INVTYPE_FEET", nil,
			function(e) e.PawnGetItemData = function(link) return { Link = link, InvType = "INVTYPE_FEET", Rarity = 6 } end end, KEEP },
		{ "an item Pawn has not loaded", "INVTYPE_FEET", nil,
			function(e) e.PawnGetItemData = function() return { InvType = "INVTYPE_FEET", Rarity = 2 } end end, KEEP },
		{ "no visible scale", "INVTYPE_FEET", nil,
			function(e) e.PawnGetVisibleScaleCount = function() return 0 end end, KEEP },
		{ "a scale that is not shown hiding one-hand upgrades", ONE_HAND, nil,
			function(e) e.PawnCommon.Scales.Other = { DoNotShow1HUpgrades = true } end, SELL },
	}) do
		local e = NewEnvironment(false)
		e.settings.usePawnUpgradeCheck = true
		local isWeapon = case[2] ~= "INVTYPE_FEET"
		local slot
		if case[2] == "INVTYPE_FEET" then
			slot = PutItemOf(e, 1, 1, 4, 1, 300, 2)  -- cloth boots for a mage
		elseif case[2] == "INVTYPE_HOLDABLE" then
			slot = PutItemOf(e, 1, 1, 4, 0, 300, 2)  -- held in off-hand
		elseif case[2] == TWO_HAND then
			slot = PutItemOf(e, 1, 1, 2, 10, 300, 2) -- staff
		else
			slot = PutItemOf(e, 1, 1, 2, 15, 300, 2) -- dagger
		end
		slot.bound = true
		e.items["item:1"].equipSlot, e.items["item:1"].level = case[2], 95
		-- No readable item level on the worn weapon: the average (100) is the reference.
		e.ItemLocation.CreateFromEquipmentSlot = function() return { IsValid = function() return false end } end
		local invTypes = { ["item:1"] = case[2], ["item:900"] = case[3] }
		if case[3] then e.equipped = { [16] = "item:900" } end
		e.PawnIsInitialized = true
		e.PawnGetVisibleScaleCount = function() return 1 end
		e.PawnGetItemData = function(link) return { Link = link, InvType = invTypes[link], Rarity = 2 } end
		e.PawnIsItemAnUpgrade = function() return nil end
		e.PawnCommon = { Scales = { Main = {} } }
		e.PawnIsScaleVisible = function(scaleName) return scaleName == "Main" end
		if case[4] then case[4](e) end
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(reason == case[5], case[1] .. ": " .. tostring(reason) .. (isWeapon and " (weapon)" or ""))
		assert(sell == (case[5] == SELL), case[1] .. ": sell=" .. tostring(sell))
	end
end

tests["retail sells on Pawn's verdict only when the player turned that on"] = function()
	local KEEP, SELL = "within safety margin (ilvl 95 > 90)", "within safety margin, not a Pawn upgrade"
	-- The shipped default, a profile with no saved value, off and on.
	for _, case in ipairs({ { "default", nil, KEEP }, { "unset", "unset", KEEP }, { "off", false, KEEP }, { "on", true, SELL } }) do
		local e = NewEnvironment(false)
		if case[2] == "unset" then
			e.settings.usePawnUpgradeCheck = nil
		elseif case[2] ~= nil then
			e.settings.usePawnUpgradeCheck = case[2]
		end
		local slot = PutItemOf(e, 1, 1, 4, 1, 300, 2) -- cloth boots for a mage
		slot.bound = true
		e.items["item:1"].equipSlot, e.items["item:1"].level = "INVTYPE_FEET", 95
		e.ItemLocation.CreateFromEquipmentSlot = function() return { IsValid = function() return false end } end
		e.PawnIsInitialized = true
		e.PawnGetVisibleScaleCount = function() return 1 end
		e.PawnGetItemData = function(link) return { Link = link, InvType = "INVTYPE_FEET", Rarity = 2 } end
		e.PawnIsItemAnUpgrade = function() return nil end
		e.PawnCommon = { Scales = { Main = {} } }
		e.PawnIsScaleVisible = function(scaleName) return scaleName == "Main" end
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(reason == case[3], case[1] .. ": " .. tostring(reason))
		assert(sell == (case[3] == SELL), case[1] .. ": sell=" .. tostring(sell))
	end
end

tests["reasons from scorers that predate the JustGear split are not the player's call"] = function()
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	e.Load("TooltipStyle")
	e.Load("ItemControls")
	local short = e.jj.ItemControls.ShortReason
	for _, reason in ipairs({ "item requirements not met", "off-hand requires a different main hand" }) do
		local got = short("upgrade score unknown, keeping: " .. reason)
		assert(got == nil, reason .. " -> " .. tostring(got))
	end
	assert(short("upgrade score unknown, keeping: item effects not evaluated") == "your call")
end

tests["forever judges the old off-hand reason by item level like its current wording"] = function()
	for _, reason in ipairs({ "no hand free for this off-hand item", "off-hand requires a different main hand" }) do
		local e = NewEnvironment(true)
		local slot = PutItemOf(e, 1, 1, 4, 0, 300, 2) -- held in off-hand
		slot.bound = true
		e.items["item:1"].equipSlot, e.items["item:1"].level = "INVTYPE_HOLDABLE", 10
		e.JustQuest = { GearScoring = { version = 1, EvaluateItem = function()
			return { status = "unknown", reason = reason }
		end } }
		local sell, got = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell and got == reason .. "; below safety threshold (ilvl 10 <= 90)", reason .. ": " .. tostring(got))
	end
end

-- A full stack of a tradeable white trade good: an item kind JustJunk prices.
local function PutPriced(e, slot, id, price)
	local bagSlot, item = e.Put(0, slot, id, 10, 20, 1, 20, price)
	item.classID = e.jj.ITEM_CLASS.TRADEGOOD
	return bagSlot, item
end

-- Auctionator's age functions: days since each link's price was seen (e.ages).
local function AddPriceAges(e)
	e.ages = {}
	local api = e.Auctionator.API.v1
	api.GetAuctionAgeByItemLink = function(caller, link)
		assert(caller == "JustJunk")
		return e.ages[link]
	end
	api.GetAuctionAgeByItemID = function(caller, id)
		assert(caller == "JustJunk" and type(id) == "number")
		return e.ages["id:" .. id]
	end
end

tests["auction values are fresh, old or missing, and never missing without a price source"] = function()
	local e = NewEnvironment()
	local market = e.jj.MarketEngine
	local auctionator = e.Auctionator
	assert(market.OLD_PRICE_DAYS == 7)
	-- A source is installed and has no price.
	local state, why = market.GetValueState("item:1")
	assert(state == "missing" and type(why) == "string", tostring(state))
	-- No source installed: nothing to update.
	e.Auctionator = nil
	market.ClearCache()
	assert(market.GetValueState("item:1") == nil)
	-- A price from a source that reports no age is trusted.
	e.Auctionator = auctionator
	e.prices["item:1"] = 500
	market.ClearCache()
	assert(market.GetValueState("item:1") == "fresh")
	AddPriceAges(e)
	assert(market.GetValueState("item:1") == "fresh", "no age for this item")
	e.ages["item:1"] = 7
	assert(market.GetValueState("item:1") == "fresh", "seven days is not old yet")
	e.ages["item:1"] = 8
	state, why = market.GetValueState("item:1")
	assert(state == "old" and why:find("8 days", 1, true), tostring(why))
	e.ages["item:1"] = "8"
	assert(market.GetValueState("item:1") == "fresh", "an age that is not a number is no age")
	auctionator.API.v1.GetAuctionAgeByItemLink = function() error("age lookup failed") end
	assert(market.GetValueState("item:1") == "fresh", "a failing age lookup is no age")
	-- A price found by item ID is aged by item ID.
	AddPriceAges(e)
	auctionator.API.v1.GetAuctionPriceByItemID = function(_, id) if id == 2 then return 300 end end
	e.ages["item:2"], e.ages["id:2"] = 1, 30
	assert(market.GetValueState("item:2") == "old")
	-- For gear never scanned in this version, the link price is the base item's, and only the
	-- lookup by item ID knows its age.
	market.ClearCache()
	e.prices["item:3"], e.ages["id:3"] = 500, 15
	assert(market.GetValueState("item:3") == "old", "aged by its base item")
	e.prices["item:3"] = nil
	-- TSM has no age to ask for.
	e.TSM_API = { GetCustomPriceValue = function(source) if source == "dbmarket" then return 900 end end }
	market.ClearCache()
	local price, source = market.GetPrice("item:1")
	assert(price == 900 and source == "tsm")
	assert(market.GetValueState("item:1") == "fresh")
	-- Oribos Exchange reports how old its data set is, in seconds.
	e.TSM_API, e.Auctionator = nil, nil
	local dataAge = 8 * 86400
	e.OEMarketInfo = function(link)
		if link == 0 then return true end
		return { input = link, market = 700, age = dataAge }
	end
	market.ClearCache()
	price, source = market.GetPrice("item:1")
	assert(price == 700 and source == "oribos")
	assert(market.GetValueState("item:1") == "old")
	dataAge = 2 * 86400
	assert(market.GetValueState("item:1") == "fresh")
	dataAge = nil
	assert(market.GetValueState("item:1") == "fresh")
end

tests["a price source that stops answering is no source that looked, and the others still price"] = function()
	local function Broken(answer) return function() if answer == "error" then error("changed") end return answer end end
	for _, forever in ipairs({ false, true }) do
		for _, answer in ipairs({ "error", "text", {}, 0 / 0, math.huge, true }) do
			local label = tostring(answer)
			local e = NewEnvironment(forever)
			local market = e.jj.MarketEngine
			local _, item = e.Put(0, 1, 1, 10, 20, 1, 20)
			item.classID = e.jj.ITEM_CLASS.TRADEGOOD
			local function Decide()
				market.ClearCache()
				return e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			end
			local sell, reason = Decide()
			assert(sell and reason == "no AH value, safe to sell", "a healthy source looked: " .. tostring(reason))
			local v1 = e.Auctionator.API.v1
			v1.GetAuctionPriceByItemLink, v1.GetAuctionPriceByItemID = Broken(answer), Broken(answer)
			sell, reason = Decide()
			assert(not sell and reason == "price source failed", label .. ": " .. tostring(reason))
			assert(market.GetSourceStatus().sources.auctionator.state == "installed, but its prices can't be read", label)
			-- The same from every other source that answers through a function.
			e.Auctionator = nil
			e.TSM_API = { GetCustomPriceValue = Broken(answer) }
			assert(not Decide(), "TSM " .. label)
			e.TSM_API = nil
			e.OEMarketInfo = function(link)
				if link == 0 then return true end
				if answer == "error" then error("changed") end
				return { input = link, market = answer }
			end
			assert(not Decide(), "Oribos " .. label)
			e.OEMarketInfo = nil
			e.BootyBayBrokerAPI = { VERSION = 1, GetItemPrice = Broken(answer) }
			assert(not Decide(), "broker " .. label)
			-- One that works still prices the item.
			e.OEMarketInfo = function(link) return link == 0 or { input = link, market = 90000, age = 0 } end
			sell, reason = Decide()
			assert(not sell and reason:find("oribos", 1, true), label .. ": " .. tostring(reason))
		end
		-- Tables of another shape are not a source, and stop nothing.
		local e = NewEnvironment(forever)
		e.prices["item:1"] = 500
		for _, shape in ipairs({ 5, "text", true, setmetatable({}, { __index = function() error("strict") end }) }) do
			e.TSM_API, e.OEMarketInfo, e.OneForAllDB, e.MastercraftDB, e.BootyBayBrokerAPI = shape, shape, shape, shape, shape
			e.jj.MarketEngine.ClearCache()
			local price, source = e.jj.MarketEngine.GetPrice("item:1")
			assert(price == 500 and source == "auctionator", tostring(shape))
		end
		for _, shape in ipairs({ 5, { API = true }, { API = { v1 = 5 } } }) do
			e.Auctionator = shape
			e.jj.MarketEngine.ClearCache()
			assert(e.jj.MarketEngine.GetPrice("item:1") == 0)
		end
	end
end

tests["a decision that fails keeps its item, judges the rest and is reported once"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		e.Put(0, 1, 1, 10, 1, 0)
		e.Put(0, 2, 2, 10, 1, 0)
		local reported = {}
		e.geterrorhandler = function() return function(err) reported[#reported + 1] = err end end
		local info = e.C_Container.GetContainerItemInfo
		e.C_Container.GetContainerItemInfo = function(bag, slot)
			if slot == 1 then error("changed") end
			return info(bag, slot)
		end
		for _ = 1, 2 do
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(not sell and reason == "decision failed", tostring(reason))
			assert(e.jj.ItemEngine.ShouldSellBagSlot(0, 2), "the next slot is still judged")
		end
		assert(#reported == 1 and tostring(reported[1]):find("changed", 1, true), "reported " .. #reported)
	end
end

tests["a combat helper that changed keeps consumables and stops no other decision"] = function()
	local broken = {
		GetPrecombatBuffCategory = { function() error("changed") end, function() return {} end },
		GetBestHealingItem = { function() error("changed") end, function() return { itemID = 3 } end, function() return "3" end },
		GetBestRecoveryItem = { function() error("changed") end, function() return true end },
		GetPrecombatBuffCategories = { function() error("changed") end, function() return 5 end },
		GetPrecombatBuffItems = { function() error("changed") end, function() return 5 end },
		GetBestOwnedBuff = { function() error("changed") end, function() return true end },
	}
	for method, versions in pairs(broken) do
		for index, func in ipairs(versions) do
			local e = NewEnvironment(true)
			local lib = { GetPrecombatBuffCategories = function() return { "food" } end,
				GetPrecombatBuffCategory = function(itemID) return itemID == 1 and "food" or nil end }
			lib[method] = func
			e.LibStub = function(name) return name == "JustAC-SpellDB" and lib or nil end
			local _, consumable = e.Put(0, 1, 1, 10, 1, 1, 20)
			consumable.classID = e.jj.ITEM_CLASS.CONSUMABLE
			local _, material = e.Put(0, 2, 2, 10, 1, 1, 20)
			material.classID = e.jj.ITEM_CLASS.TRADEGOOD
			local label = method .. " " .. index
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(not sell and reason ~= "decision failed", label .. ": " .. tostring(reason))
			-- One it has no word on, and which is not buff food.
			local _, other = e.Put(0, 3, 3, 10, 1, 1, 20)
			other.classID = e.jj.ITEM_CLASS.CONSUMABLE
			sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 3)
			local critical = method ~= "GetPrecombatBuffItems"
			assert(sell == not critical and (sell or reason == "combat helper failed"), label .. ": " .. tostring(reason))
			sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 2)
			assert(sell, label .. ": " .. tostring(reason))
		end
	end
end

tests["a gear scorer of a version JustJunk cannot read keeps armor the skills rule would sell"] = function()
	local e = NewEnvironment(true)
	e.JustGear, e.JustQuest = nil, nil
	PutItemOf(e, 1, 1, 4, 4, 10, 2)
	e.items["item:1"].equipSlot = "INVTYPE_CHEST"
	e.IsPlayerSpell = function(spell) return spell == 9078 end
	e.UnitClass = function() return "Warrior", "WARRIOR", 1 end
	e.prices["item:1"] = 1
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(sell and reason == "armor you can't wear yet", tostring(reason))
	for _, scoring in ipairs({ { version = 2, EvaluateItem = function() end }, { version = 1 }, true }) do
		e.JustGear = { GearScoring = scoring }
		sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == "upgrade scoring unavailable, keeping", tostring(reason))
	end
end

tests["no price is asked for again after 5 seconds, a price after 30"] = function()
	local e = NewEnvironment()
	local now = 1000
	e.GetTime = function() return now end
	e.Load("Utils")
	e.Load("MarketEngine")
	local market = e.jj.MarketEngine
	assert(market.GetPrice("item:1") == 0)
	e.prices["item:1"] = 500
	now = now + 4
	assert(market.GetPrice("item:1") == 0)
	now = now + 1
	assert(market.GetPrice("item:1") == 500)
	e.prices["item:1"] = 700
	now = now + 29
	assert(market.GetPrice("item:1") == 500)
	now = now + 1
	assert(market.GetPrice("item:1") == 700)
end

tests["one source that broke keeps what the others have no price for, gear included"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local market = e.jj.MarketEngine
		local _, item = e.Put(0, 1, 1, 10, 20, 1, 20)
		item.classID = e.jj.ITEM_CLASS.TRADEGOOD
		PutItemOf(e, 2, 2, 4, 1, 10, 1)
		e.items["item:2"].equipSlot, e.items["item:2"].level = "INVTYPE_FEET", 1
		if forever then
			e.JustGear = { GearScoring = { version = 1, EvaluateItem = function()
				return { status = "not_upgrade", isUpgrade = false }
			end } }
		end
		local function Kept(label)
			for slot = 1, 2 do
				market.ClearCache()
				local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, slot)
				assert(not sell and reason == "price source failed", label .. " " .. slot .. ": " .. tostring(reason))
			end
		end
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1) and e.jj.ItemEngine.GetBagSlotDecision(0, 2), "sold while all work")
		local broken = function() error("changed") end
		local v1 = e.Auctionator.API.v1
		local byLink, byID = v1.GetAuctionPriceByItemLink, v1.GetAuctionPriceByItemID
		e.MastercraftDB = { pricesUnitFixed = true, prices = {} }
		v1.GetAuctionPriceByItemLink, v1.GetAuctionPriceByItemID = broken, broken
		Kept("Auctionator")
		-- An old price from another source is not acted on either: the broken one may hold a newer.
		e.OEMarketInfo = function(link) return link == 0 or { input = link, market = 11, age = 30 * 86400, days = 0 } end
		Kept("Auctionator, old Oribos price")
		e.OEMarketInfo = nil
		v1.GetAuctionPriceByItemLink, v1.GetAuctionPriceByItemID = byLink, byID
		e.TSM_API = { GetCustomPriceValue = function(source) if source == "dbminbuyout" then error("changed") end end }
		Kept("one of TSM's prices")
		e.TSM_API = nil
		for index, answer in ipairs({ "text", { market = 900 }, 5 }) do
			e.OEMarketInfo = function(link) return link == 0 or answer end
			Kept("Oribos " .. index)
		end
		-- It gives the table back empty for an item it does not know.
		e.OEMarketInfo = function(link, out) return link == 0 or out end
		market.ClearCache()
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1))
		e.OEMarketInfo = nil
		-- The wait for a source still loading ends; a ready check that fails is no wait.
		local now = 1000
		e.GetTime = function() return now end
		e.Load("MarketEngine")
		market = e.jj.MarketEngine
		e.BootyBayBrokerAPI = { VERSION = 1, GetItemPrice = function() return 900 end, PricesReady = broken }
		assert(not e.jj.ItemEngine.GetBagSlotDecision(0, 1))
		now = now + 121
		Kept("broker")
	end
end

tests["a merchant visit counts always-sell items, retries a sale and waits for a locked slot"] = function()
	local e = NewEnvironment()
	for slot = 1, 3 do e.Put(0, slot, slot, 100, 1, 1) end
	e.settings.forceSellItems = { [1] = true, [2] = true, [3] = true }
	local info, tries, looks = e.C_Container.GetContainerItemInfo, {}, 0
	e.C_Container.GetContainerItemInfo = function(bag, slot)
		local result = info(bag, slot)
		if result and slot == 3 then
			looks = looks + 1
			result.isLocked = looks < 3
		end
		return result
	end
	e.C_Container.UseContainerItem = function(bag, slot)
		tries[#tries + 1] = slot
		-- The first try of slot 1 does nothing; slot 2 is refused every time.
		if slot == 3 or (slot == 1 and #tries > 1) then e.bags[bag][slot] = nil end
	end
	local engine = e.jj.ItemEngine
	engine.ResetSellSession()
	for _ = 1, 20 do if not engine.SellNextItem() then break end end
	assert(table.concat(tries, ",") == "1,1,2,2,3", table.concat(tries, ","))
	local report = engine.GetSellSessionReport()
	assert(report.soldCount == 2 and report.totalValue == 200, report.soldCount .. " for " .. report.totalValue)
end

tests["a vendor that refuses three items in a row ends the pass"] = function()
	local e = NewEnvironment()
	for slot = 1, 5 do e.Put(0, slot, slot, 100, 1, 1) end
	e.settings.forceSellItems = { true, true, true, true, true }
	local tries = {}
	e.C_Container.UseContainerItem = function(_, slot) tries[#tries + 1] = slot end
	e.jj.ItemEngine.ResetSellSession()
	for _ = 1, 20 do if not e.jj.ItemEngine.SellNextItem() then break end end
	assert(table.concat(tries, ",") == "1,1,2,2,3,3", table.concat(tries, ","))
end

tests["account-bound items are kept for other characters, warbound ones until they are equipped"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local _, item = e.Put(0, 1, 1, 10, 1, 1, 20)
		item.classID = e.jj.ITEM_CLASS.TRADEGOOD
		local function Decide() return e.jj.ItemEngine.GetBagSlotDecision(0, 1) end
		-- Enum.ItemBind: 7 ToWoWAccount, 8 ToBnetAccount, 9 ToBnetAccountUntilEquipped; 5 and 6 are unused.
		for _, bind in ipairs({ 7, 8, 9 }) do
			item.bindType = bind
			local sell, reason = Decide()
			assert(not sell and reason:find("^BoA/BoW item protected"), bind .. ": " .. tostring(reason))
		end
		-- Once equipped it is this character's own, like any soulbound item.
		e.C_Item.IsBoundToAccountUntilEquip = function() return false end
		e.bags[0][1].bound = true
		assert(Decide())
		e.C_Item.IsBoundToAccountUntilEquip = function(location)
			assert(location.bag == 0 and location.slot == 1)
			return true
		end
		assert(not Decide())
		e.C_Item.IsBoundToAccountUntilEquip = function() error("changed") end
		assert(not Decide(), "unknown is kept")
		e.bags[0][1].bound = nil
		item.bindType = 2
		assert(Decide(), "no answer says nothing about an ordinary item")
		e.C_Item.IsBoundToAccountUntilEquip = function() return true end
		assert(not Decide(), "warbound by a bonus of the item")
		e.C_Item.IsBoundToAccountUntilEquip = nil
		for _, bind in ipairs({ 5, 6 }) do
			item.bindType = bind
			assert(Decide(), "no item has bind type " .. bind)
		end
	end
end

tests["the backpack's own exclude from Sell Junk setting protects it"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 10)
	e.Put(1, 1, 2, 10)
	local engine = e.jj.ItemEngine
	local function Sells(bag)
		engine.ResetSellSession()
		return engine.ShouldSellBagSlot(bag, 1) == true
	end
	assert(Sells(0) and Sells(1), "a client without the setting")
	e.C_Container.GetBackpackSellJunkDisabled = function() return false end
	assert(Sells(0) and Sells(1))
	e.C_Container.GetBackpackSellJunkDisabled = function() return true end
	assert(not Sells(0) and Sells(1), "only the backpack")
	local tries = {}
	e.C_Container.UseContainerItem = function(bag, slot) tries[#tries + 1] = bag e.bags[bag][slot] = nil end
	engine.ResetSellSession()
	for _ = 1, 5 do if not engine.SellNextItem() then break end end
	assert(#tries == 1 and tries[1] == 1, "sold from bag " .. tostring(tries[1]))
	e.C_Container.GetBackpackSellJunkDisabled = function() error("changed") end
	assert(not Sells(0), "unknown is kept")
	e.C_Container.GetBackpackSellJunkDisabled = function() return false end
	e.Put(1, 1, 2, 10)
	assert(Sells(0) and Sells(1))
	e.C_Container.GetBagSlotFlag = function() error("changed") end
	assert(Sells(0) and not Sells(1), "a bag whose setting can't be read is kept; the backpack has its own")
end

-- A vendor as the server runs it: a sold item stays in its slot, locked, until a few steps
-- later. A refused one never leaves and is never locked.
local function SlowVendor(e, steps, refused)
	local answers = {}
	e.C_Container.UseContainerItem = function(bag, slot)
		if refused[slot] then return end
		e.bags[bag][slot].isLocked = true
		answers[#answers + 1] = { slot = slot, bag = bag, left = steps }
	end
	return function()
		for _ = 1, 200 do
			local more = e.jj.ItemEngine.SellNextItem()
			for _, answer in ipairs(answers) do
				answer.left = answer.left - 1
				if answer.left == 0 then e.bags[answer.bag][answer.slot] = nil end
			end
			if not more then return true end
		end
	end
end

tests["sales the server confirms later are counted once"] = function()
	for steps = 1, 4 do
		local e = NewEnvironment()
		for slot = 1, 3 do e.Put(0, slot, slot, 10) end
		local Run = SlowVendor(e, steps, {})
		e.jj.ItemEngine.ResetSellSession()
		assert(Run(), "the pass ends")
		local report = e.jj.ItemEngine.GetSellSessionReport()
		assert(report.soldCount == 3 and report.totalValue == 30, steps .. " steps: counted " .. report.soldCount)
	end
end

tests["only refusals in a row stop the sell pass"] = function()
	for steps = 1, 4 do
		local e = NewEnvironment()
		for slot = 1, 8 do e.Put(0, slot, slot, 10) end
		local Run = SlowVendor(e, steps, { [1] = true, [3] = true, [5] = true })
		e.jj.ItemEngine.ResetSellSession()
		assert(Run(), "the pass ends")
		for slot = 1, 8 do
			assert((e.bags[0][slot] ~= nil) == (slot == 1 or slot == 3 or slot == 5), steps .. " steps: slot " .. slot)
		end
		assert(e.jj.ItemEngine.GetSellSessionReport().soldCount == 5)
	end
	local e = NewEnvironment()
	for slot = 1, 8 do e.Put(0, slot, slot, 10) end
	local tried = {}
	e.C_Container.UseContainerItem = function(_, slot) tried[slot] = true end
	e.jj.ItemEngine.ResetSellSession()
	for _ = 1, 50 do if not e.jj.ItemEngine.SellNextItem() then break end end
	assert(tried[3] and not tried[4], "a vendor that refuses everything is left alone after three")
end

-- A soulbound drop still inside its group trade window, and a group of the given classes
-- (class IDs; false for one that can't be read), the player among them in a raid.
local function TradeableDrop(e, slot, classID, subClass, equipSlot)
	local bagSlot = PutItemOf(e, slot, 800 + slot, classID, subClass, 300, 2)
	local item = e.items[bagSlot.hyperlink]
	bagSlot.bound, bagSlot.tradeTimer = true, true
	item.bindType, item.equipSlot = 1, equipSlot
	return bagSlot, item
end

local function InGroupWith(e, classes, raid)
	e.IsInGroup = function() return classes ~= nil end
	e.IsInRaid = function() return raid == true end
	e.GetNumGroupMembers = function() return classes and #classes + 1 or 0 end
	e.UnitIsUnit = function(unit) return unit == "raid1" end
	e.UnitClass = function(unit)
		if unit == "player" or unit == "raid1" then return "Mage", "MAGE", 8 end
		local index = tonumber(unit:match(raid and "^raid(%d+)$" or "^party(%d+)$"))
		local class = classes[raid and index - 1 or index]
		if class then return "Class", "CLASS", class end
	end
end

tests["a drop nobody left in the group can use is not held for its trade window"] = function()
	local WARRIOR, PRIEST, ROGUE = 1, 5, 4
	for _, case in ipairs({
		{ "nobody to trade with", nil, true },
		{ "no plate wearer", { PRIEST, ROGUE }, true },
		{ "a warrior", { PRIEST, WARRIOR }, false },
		{ "a class that can't be read", { PRIEST, false }, false },
		{ "a raid without plate wearers", { PRIEST, ROGUE }, true, true },
		{ "a raid with a warrior last", { PRIEST, WARRIOR }, false, true },
		{ "alone in a group", {}, true },
	}) do
		local e = NewEnvironment(true)
		TradeableDrop(e, 1, 4, 4, "INVTYPE_CHEST") -- plate, on a mage
		InGroupWith(e, case[2], case[4])
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(sell == case[3], case[1] .. ": " .. tostring(reason))
		if not sell then assert(reason == "still tradeable with your group", case[1] .. ": " .. reason) end
	end
end

tests["the trade window still holds what someone may want"] = function()
	local function Held(forever, classes, setup, classID, subClass)
		local e = NewEnvironment(forever)
		local slot, item = TradeableDrop(e, 1, classID or 4, subClass or 4, "INVTYPE_CHEST")
		InGroupWith(e, classes)
		if setup then setup(e, slot, item) end
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		return not sell and reason == "still tradeable with your group"
	end
	assert(not Held(true, { 5 }), "plate beside a priest")
	assert(Held(false, { 5 }) and Held(false, nil), "Retail holds everything: anyone can collect the look")
	local raid = NewEnvironment(true)
	TradeableDrop(raid, 1, 2, 19, "INVTYPE_RANGEDRIGHT") -- a wand: only the player, a mage, can use it
	InGroupWith(raid, { 1, 4 }, true)
	assert(select(2, raid.jj.ItemEngine.GetBagSlotDecision(0, 1)) ~= "still tradeable with your group",
		"the player's own class does not count")
	assert(Held(true, { 5 }, nil, 4, 0), "a ring or cloak suits every class")
	assert(Held(true, { 1 }, nil, 4, 1), "a warrior can wear cloth")
	assert(Held(true, { 5 }, nil, 9, 0), "a recipe has no class rule")
	assert(Held(true, { 5 }, function(e) e.GetNumGroupMembers = function() return 0 end end), "a roster that is not there yet")
	assert(Held(true, { 5 }, function(e) e.UnitClass = function() error("restricted") end end), "a class the game hides")
	assert(Held(true, { 5 }, function(e) e.IsInGroup = nil end), "a group function that is gone")
	assert(Held(true, { 5 }, function(_, _, item) item.uncached = true end), "an item the game has not loaded")

	-- Never destroyed to make room, whoever is in the group.
	local e = NewEnvironment(true)
	TradeableDrop(e, 1, 4, 4, "INVTYPE_CHEST")
	InGroupWith(e, nil)
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(e.AddLoot(2, 100000, 1, 100000), 1))
	assert(not e.jj.ItemEngine.FindLowestValueJunkForCleanup())
	-- Every other protection still applies.
	e.settings.forceKeepItems[801] = true
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "manually kept", tostring(reason))
end

-- A vendor that asks before it ends a trade timer: the item waits on the cursor.
local function AskingVendor(e, refuses)
	e.asked = 0
	e.C_Container.UseContainerItem = function(bag, slot)
		if e.cursor then e.cursorWasBusy = true end
		if e.bags[bag][slot].tradeTimer then
			e.asked = e.asked + 1
			e.C_Container.PickupContainerItem(bag, slot)
		else
			e.bags[bag][slot] = nil
		end
	end
	e.SellCursorItem = function() if not refuses then e.soldFromCursor, e.cursor = e.cursor.itemID, nil end end
end

tests["the vendor's trade timer question is answered for the item being sold"] = function()
	local e = NewEnvironment(true)
	TradeableDrop(e, 1, 4, 4, "INVTYPE_CHEST")
	e.Put(0, 2, 2, 10)
	InGroupWith(e, nil)
	AskingVendor(e)
	e.jj.ItemEngine.ResetSellSession()
	for _ = 1, 20 do if not e.jj.ItemEngine.SellNextItem() then break end end
	assert(e.soldFromCursor == 801 and e.asked == 1 and not e.bags[0][1] and not e.bags[0][2])
	assert(e.jj.ItemEngine.GetSellSessionReport().soldCount == 2)
end

tests["an item the player holds is never sold in place of a drop"] = function()
	local e = NewEnvironment(true)
	TradeableDrop(e, 1, 4, 4, "INVTYPE_CHEST")
	e.Put(0, 2, 2, 0, 1, 3)
	InGroupWith(e, nil)
	AskingVendor(e)
	e.C_Container.PickupContainerItem(0, 2)
	e.jj.ItemEngine.ResetSellSession()
	for _ = 1, 20 do if not e.jj.ItemEngine.SellNextItem() then break end end
	assert(e.soldFromCursor == 801 and e.bags[0][2] and not e.cursor and not e.cursorWasBusy)

	-- The vendor put nothing, or something else, on the cursor.
	e = NewEnvironment(true)
	TradeableDrop(e, 1, 4, 4, "INVTYPE_CHEST")
	InGroupWith(e, nil)
	AskingVendor(e)
	e.C_Container.UseContainerItem = function() e.cursor, e.cursorBag, e.cursorSlot = { itemID = 5, hyperlink = "item:5" }, 0, 9 end
	e.jj.ItemEngine.ResetSellSession()
	for _ = 1, 20 do if not e.jj.ItemEngine.SellNextItem() then break end end
	assert(not e.soldFromCursor and e.bags[0][1])
end

tests["drops a vendor won't take do not end the sale"] = function()
	for _, missing in ipairs({ false, true }) do
		local e = NewEnvironment(true)
		for slot = 1, 4 do TradeableDrop(e, slot, 4, 4, "INVTYPE_CHEST") end
		e.Put(0, 5, 5, 10)
		InGroupWith(e, nil)
		AskingVendor(e, true)
		if missing then e.SellCursorItem = nil end
		e.jj.ItemEngine.ResetSellSession()
		for _ = 1, 50 do if not e.jj.ItemEngine.SellNextItem() then break end end
		for slot = 1, 4 do assert(e.bags[0][slot], "slot " .. slot .. " is back in the bag") end
		assert(not e.bags[0][5] and not e.cursor, "the rest is sold")
		assert(e.jj.ItemEngine.GetSellSessionReport().soldCount == 1)
	end
end

tests["bag markers follow the group on WoW Forever"] = function()
	for _, forever in ipairs({ true, false }) do
		local e = NewEnvironment(forever)
		local repaints = 0
		e.jj.BagMarkers = { UpdateAll = function() repaints = repaints + 1 end }
		e.jj.ItemEngine.Initialize()
		repaints = 0
		e.Fire("GROUP_ROSTER_UPDATE")
		assert((repaints > 0) == forever)
	end
end

tests["items stay when equipment sets or the quest log can't be read"] = function()
	for _, broken in ipairs({ "GetEquipmentSetIDs", "GetItemIDs", "GetNumQuestLogEntries" }) do
		local e = NewEnvironment()
		e.geterrorhandler = function() return function() end end
		PutNamed(e, 1, 1, 0)
		QuestLog(e, {})
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "junk while everything can be read")
		local api = broken == "GetNumQuestLogEntries" and e.C_QuestLog or e.C_EquipmentSet
		local working = api[broken]
		api[broken] = function() error("changed") end
		e.jj.ItemEngine.Initialize()
		e.Fire("EQUIPMENT_SETS_CHANGED")
		e.Fire("QUEST_LOG_UPDATE")
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == "decision failed", broken .. ": " .. tostring(reason))
		api[broken] = working
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), broken .. ": the failure is not remembered")
	end
end

tests["quest text protects an item whose link shows a crafting quality"] = function()
	local e = NewEnvironment()
	local link = "|cffffffff|Hitem:1::::::::80:::::|h[Item 1 |A:Professions-ChatIcon-Quality-Tier2:17:15::1|a]|h|r"
	local slot, item = e.Put(0, 1, 1, 10)
	slot.hyperlink, e.items[link] = link, item
	QuestLog(e, { { type = "item", text = "0/3 Item 1" } })
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason:find("quest", 1, true), tostring(reason))
end

tests["bank pull reads every bank tab the client has"] = function()
	local e = NewEnvironment(false)
	e.Enum.BagIndex = {}
	for tab = 1, 9 do
		e.Enum.BagIndex["CharacterBankTab_" .. tab], e.Enum.BagIndex["AccountBankTab_" .. tab] = 5 + tab, 14 + tab
		for _, bag in ipairs({ 5 + tab, 14 + tab }) do
			e.bags[bag], e.sizes[bag] = {}, 0
			e.Put(bag, 1, bag, 10)
		end
	end
	e.sizes[0] = 30
	e.jj.ConfigData.defaults.profile.showBankButton = false
	local moved = 0
	e.C_Container.UseContainerItem = function(bag, slot) moved = moved + 1; e.bags[bag][slot] = nil end
	e.Load("BankEngine")
	e.jj.BankEngine.Initialize()
	e.Fire("BANKFRAME_OPENED")
	e.jj.BankEngine.ScanAndPull()
	for _ = 1, 40 do e.Tick(1) end
	assert(moved == 18, "moved " .. moved)
end

-- Banks one item per entry of itemIDs in the first bank tab, all marked to sell, then pulls.
-- Returns the IDs that were tried, in order. A move works only into a bag that fits() allows.
local function PullFromBank(e, itemIDs, fits)
	local BANK = 6
	e.Enum.BagIndex = { ReagentBag = 5, CharacterBankTab_1 = BANK }
	e.bags[BANK], e.sizes[BANK] = {}, 0
	for slot, id in ipairs(itemIDs) do
		e.Put(BANK, slot, id, 10)
		e.settings.forceSellItems[id] = true
	end
	e.jj.ConfigData.defaults.profile.showBankButton = false
	local tried = {}
	e.C_Container.UseContainerItem = function(bag, slot)
		local item = e.bags[bag][slot]
		tried[#tried + 1] = item.itemID
		for _, to in ipairs({ 5, 1, 0 }) do
			if fits(item.itemID, to) then
				for free = 1, e.sizes[to] or 0 do
					if not e.bags[to][free] then
						e.bags[to][free], e.bags[bag][slot] = item, nil
						return
					end
				end
			end
		end
	end
	e.Load("BankEngine")
	e.jj.BankEngine.Initialize()
	e.Fire("BANKFRAME_OPENED")
	e.jj.BankEngine.ScanAndPull()
	for _ = 1, 10 do e.Tick(1) end
	return table.concat(tried, ",")
end

tests["make room does not take the reagent bag for an ordinary one"] = function()
	local REAGENT_BAG = 5
	for _, case in ipairs({
		-- the reagent bag has room; the loot is a reagent; make room for that loot; with no loot known
		{ true, false, true, true },
		{ true, true, false, true },
		{ false, true, true, true },
	}) do
		local e = NewEnvironment()
		e.Enum.BagIndex = { ReagentBag = REAGENT_BAG }
		e.jj.BAG_CONSTANTS.MAX_BAGS, e.bags[REAGENT_BAG], e.sizes[REAGENT_BAG] = REAGENT_BAG, {}, 0
		e.Put(0, 1, 1, 10)
		e.Put(REAGENT_BAG, 1, 3, 1) -- the cheapest, but its slot would not hold ordinary loot
		if case[1] then e.sizes[REAGENT_BAG] = 2 end
		local link = e.AddLoot(2, 100)
		local info = e.C_Item.GetItemInfo
		e.C_Item.GetItemInfo = function(item)
			local r = { info(item) }
			r[17] = case[2] and item == link
			return unpack(r, 1, 17)
		end
		local label = tostring(case[1]) .. "/" .. tostring(case[2]) .. ": "
		local junk, reason = e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1)
		assert((junk ~= nil) == case[3], label .. tostring(reason))
		if junk then assert(junk.bag == 0, label .. "an ordinary slot")
		else assert(reason == e.jj.ItemEngine.FREE_SLOT_REASON, label .. reason) end
		junk = e.jj.ItemEngine.FindLowestValueJunkForRoom()
		assert(junk and junk.bag == 0, label .. "no loot known")
	end
end

-- Ordinary bags full, a free slot in the herb bag (bag 1). isHerb(link) says what is in its family.
local function FullButForHerbs(isHerb)
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.sizes[1], e.families[1] = 1, 32
	e.C_Item.GetItemFamily = function(link) return isHerb(link) and 32 or 0 end
	e.bit = { band = function(a, b) return a == b and a or 0 end }
	return e
end

tests["make room knows a bag does not go into a bag of its own kind"] = function()
	local e = FullButForHerbs(function() return true end)
	local link = e.AddLoot(2, 100)
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1), "a herb goes in the herb bag")
	e.items[link].equipSlot = "INVTYPE_BAG"
	assert(e.jj.ItemEngine.FindLowestValueJunkForLoot(link, 1), "a herb bag does not")
end

tests["make room explains the loot that is stuck, not the loot that fits"] = function()
	for _, herbFirst in ipairs({ true, false }) do
		for _, bagsFull in ipairs({ true, false }) do
			local herb
			local e = FullButForHerbs(function(link) return link == herb end)
			e.settings.forceKeepItems[1] = true
			e.settings.replaceJunkWhenFull = true
			local first = e.AddLoot(2, 100)
			local firstLoot = e.loot[1]
			local second = e.AddLoot(3, 100)
			e.loot[1], e.loot[2] = firstLoot, e.loot[1]
			herb = herbFirst and first or second
			if bagsFull then e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL) else e.jj.OnLootStalled() end
			e.Tick()
			for _ = 1, 6 do e.Tick(0.1) end
			local said = MakeRoomMessages(e)
			assert(#said == 1 and said[1]:find("no safely priced lower-value junk", 1, true),
				tostring(herbFirst) .. "/" .. tostring(bagsFull) .. ": " .. tostring(said[1]))
		end
	end
end

tests["bank pull tries only what a free slot can hold"] = function()
	local HERB, SWORD, HERB_FAMILY = 1, 2, 32
	for _, case in ipairs({
		-- room in: ordinary bag, herb bag (bag 1), reagent bag; what is tried; the last message
		{ 0, 2, 0, "1", "Pulled 1 item(s) from the bank into your bags (bags now full)." },
		{ 0, 0, 2, "1", "Pulled 1 item(s) from the bank into your bags (bags now full)." },
		{ 0, 0, 0, "", "Your bags are full - make room and try again." },
		{ 1, 0, 0, "2", "Pulled 1 item(s) from the bank into your bags (bags now full)." },
		{ 1, 1, 0, "2,1", "Pulled 2 item(s) from the bank into your bags." },
	}) do
		local e = NewEnvironment()
		e.jj.BAG_CONSTANTS.MAX_BAGS, e.bags[5] = 5, {}
		e.sizes[0], e.sizes[1], e.sizes[5] = case[1], case[2], case[3]
		e.families[1] = HERB_FAMILY -- the reagent bag reports family 0, as an ordinary bag does
		e.C_Item.GetItemFamily = function(id) return id == HERB and HERB_FAMILY or 0 end
		e.bit = { band = function(a, b) return a == b and a or 0 end } -- enough for one-bit families
		local info = e.C_Item.GetItemInfo
		e.C_Item.GetItemInfo = function(link)
			local r = { info(link) }
			r[17] = link == HERB or link == "item:" .. HERB
			return unpack(r, 1, 17)
		end
		local tried = PullFromBank(e, { SWORD, HERB }, function(id, bag) return bag == 0 or id == HERB end)
		local label = table.concat(case, "/", 1, 3) .. ": "
		assert(tried == case[4], label .. "tried " .. tried)
		assert(e.messages[#e.messages]:find(case[5], 1, true), label .. e.messages[#e.messages])
	end
end

tests["bank pull leaves the warband bank alone on WoW Forever"] = function()
	for _, forever in ipairs({ true, false }) do
		local e = NewEnvironment(forever)
		e.Enum.BagIndex = { AccountBankTab_1 = 15 }
		e.bags[15], e.sizes[15] = {}, 0
		e.Put(15, 1, 1, 10)
		e.sizes[0] = 5
		e.jj.ConfigData.defaults.profile.showBankButton = false
		local moved = 0
		e.C_Container.UseContainerItem = function(bag, slot) moved = moved + 1; e.bags[bag][slot] = nil end
		e.Load("BankEngine")
		e.jj.BankEngine.Initialize()
		e.Fire("BANKFRAME_OPENED")
		e.jj.BankEngine.ScanAndPull()
		for _ = 1, 3 do e.Tick(1) end
		-- The setting that turns it off is Retail's only.
		assert(moved == (forever and 0 or 1), tostring(forever) .. " moved " .. moved)
	end
end

tests["two versions of one item never share a remembered price"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	-- Links as the client writes them, with a named color.
	local wolf = "|cnIQ2:|Hitem:2140::::::::7:1488:::1:12726::::::|h[Carving Knife of the Wolf]|h|r"
	local owl = "|cnIQ2:|Hitem:2140::::::::9:1490:::1:12720::::::|h[Carving Knife of the Owl]|h|r"
	e.prices[wolf], e.prices[owl] = 90000, 40
	assert(market.GetPrice(wolf) == 90000)
	assert(market.GetPrice(owl) == 40)
end

tests["the reagents of a profession are kept before its window was read, and beside a partial reading"] = function()
	local e = NewEnvironment(true)
	local line, rank = 164, 60
	e.UnitGUID = function() return "me" end
	e.GetProfessions = function() return 1 end
	e.GetProfessionInfo = function() return "Prof", 0, rank, 75, 0, 0, line end
	-- Light Leather: Blacksmithing and Engineering borrow it, First Aid does not.
	local _, leather = e.Put(0, 1, 2318, 15, 20, 1, 20)
	leather.classID = e.jj.ITEM_CLASS.TRADEGOOD
	e.C_Item.GetItemInfoInstant = function() return 2318, "", "", "", 0, leather.classID, 6 end
	local function Decide(skill)
		line = skill
		e.Fire("SKILL_LINES_CHANGED")
		return e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	end
	e.jj.ItemEngine.Initialize()
	for _, skill in ipairs({ 164, 202 }) do
		local sell, reason = Decide(skill)
		assert(not sell and reason == "crafting material (Prof)", skill .. ": " .. tostring(reason))
	end
	assert(Decide(129), "First Aid has no use for it")
	e.settings.craftReagents = { me = { [164] = { [2840] = true } } }
	assert(not Decide(164), "a reading with a few recipes only")
	-- Leveling mode goes by the shipped recipes, read or not.
	e.settings.levelingMaterialsOnly = true
	assert(not Decide(164))
	rank = 300
	assert(Decide(164), "no recipe gives skill for it any more")
	e.settings.levelingMaterialsOnly = false
	e.settings.skipMaterials = { me = { [164] = true } }
	assert(Decide(164), "turned off for this character")
end

tests["/jj status tells an addon that is not installed from one JustJunk can no longer read"] = function()
	local e = NewEnvironment()
	local function StateOf(id) e.jj.MarketEngine.ClearCache() return e.jj.MarketEngine.GetSourceStatus().sources[id].state end
	assert(StateOf("auctionator") == "Available" and StateOf("tsm") == "Unavailable")
	e.C_AddOns = { IsAddOnLoaded = function(name) return name == "TradeSkillMaster" end }
	assert(StateOf("tsm") == "installed, but has no prices JustJunk can read" and StateOf("oribos") == "Unavailable")
	e.C_AddOns.IsAddOnLoaded = function() error("changed") end
	assert(StateOf("tsm") == "Unavailable")
end

tests["only a decision that rested on an auction value can have a missing or old one"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local engine = e.jj.ItemEngine
		AddPriceAges(e)
		e.settings.goldPerHour = 0
		PutPriced(e, 1, 601)
		PutPriced(e, 2, 602, 1)
		PutPriced(e, 3, 603, 1)
		PutPriced(e, 4, 604, 1000000)
		PutPriced(e, 5, 605).bound = true
		e.Put(0, 6, 606, 10)
		e.ages["item:602"], e.ages["item:604"] = 30, 30
		local function Stale(slot)
			local sell, reason, source, data = engine.GetBagSlotDecision(0, slot)
			return engine.GetStaleAuctionValue(source, data), sell, reason
		end
		local stale, sell, reason = Stale(1)
		assert(stale == "missing" and sell and reason == "no AH value, safe to sell", reason)
		stale, sell, reason = Stale(2)
		assert(stale == "old" and sell and reason == "not worth the AH trip", reason)
		stale, sell, reason = Stale(3)
		assert(stale == nil and sell and reason == "not worth the AH trip", reason)
		stale, sell, reason = Stale(4)
		assert(stale == "old" and not sell and reason:find("^worth more on AH"), reason)
		stale, sell, reason = Stale(5)
		assert(stale == nil and sell and reason == "soulbound item - auction value irrelevant", reason)
		stale, sell = Stale(6)
		assert(stale == nil and sell, "a grey never waits on an auction value")
		e.settings.forceSellItems = { [601] = true }
		stale, sell, reason = Stale(1)
		assert(stale == nil and sell and reason == "manual sell override", reason)
		-- No price source installed: nobody looked, so the stack is kept, with nothing to
		-- update. Soulbound items and greys never needed a price.
		e.Auctionator = nil
		e.jj.MarketEngine.ClearCache()
		stale, sell, reason = Stale(2)
		assert(stale == nil and not sell and reason == "no price source, auction value unknown", reason)
		stale, sell, reason = Stale(5)
		assert(stale == nil and sell and reason == "soulbound item - auction value irrelevant", reason)
		stale, sell, reason = Stale(6)
		assert(stale == nil and sell and reason == "grey item, safe to sell", reason)
	end
end

tests["decision tooltips say update AH values when the value behind the verdict is missing or old"] = function()
	for _, forever in ipairs({ false, true }) do
		local e, tip = TooltipEnvironment(forever)
		AddPriceAges(e)
		e.settings.goldPerHour = 0
		PutPriced(e, 1, 601)
		PutPriced(e, 2, 602, 1)
		PutPriced(e, 3, 603, 1)
		PutPriced(e, 4, 604, 3000000)
		PutPriced(e, 5, 605).bound = true
		PutPriced(e, 6, 606, 3000000)
		e.ages["item:602"], e.ages["item:604"] = 30, 30
		local function Line(slot)
			tip:SetBagItem(0, slot)
			assert(#tip.lines <= 1, "one line at most: " .. table.concat(tip.lines, " | "))
			local body = tip.lines[1] and tip.lines[1]:gsub("|cff%x%x%x%x%x%x", ""):gsub("|r", "")
			assert(not body or e.jj.TooltipStyle.Width(body) <= e.jj.TooltipStyle.MAX_TEXT, tostring(body))
			return tip.lines[1]
		end
		assert(Line(1) == ActionLine("Vendor no AH value, rescan AH"), Line(1))
		local args = tip.args[1]
		assert(args[2] == 1 and not args[4], "the verdict's colour, never wrapped")
		assert(Line(2) == ActionLine("Vendor not worth AH, rescan AH"), Line(2))
		assert(Line(3) == ActionLine("Vendor not worth AH"), Line(3))
		-- The gain and the note fit together.
		assert(Line(4) == ActionLine("Auction +284|A:coin-gold:0:0:2:0|a each, rescan AH"), Line(4))
		assert(Line(5) == ActionLine("Vendor soulbound"), Line(5))
		assert(Line(6) == ActionLine("Auction +284|A:coin-gold:0:0:2:0|a each"), Line(6))
		-- Unpriced gear kept for want of a price.
		e.jj.ItemEngine.GetBagSlotDecision = function()
			return false, "non-grey item, unknown market value", "no_data",
				{ itemLink = "item:700", quality = 2, classID = e.jj.ITEM_CLASS.ARMOR }
		end
		assert(Line(1) == ActionLine("Keep unknown value, rescan AH"), Line(1))
		-- No price source installed: the line as it was.
		e.Auctionator = nil
		e.jj.MarketEngine.ClearCache()
		assert(Line(1) == ActionLine("Keep unknown value"), Line(1))
	end
end

-- Sells through a merchant visit and returns the item IDs sold, in order.
local function VisitMerchant(e)
	local sold = {}
	e.MerchantFrame = { IsShown = function() return true end }
	e.C_Container.UseContainerItem = function(bag, slot)
		sold[#sold + 1] = e.bags[bag][slot].itemID
		e.bags[bag][slot] = nil
	end
	e.Fire("MERCHANT_SHOW")
	for _ = 1, 30 do e.Tick(1) end
	e.Fire("MERCHANT_CLOSED")
	return table.concat(sold, ",")
end

tests["sales answered just before the merchant closes or a buyback are in the summary"] = function()
	for _, ending in ipairs({ "close", "buyback" }) do
		local e = NewEnvironment()
		for slot = 1, 3 do e.Put(0, slot, slot, 10) end
		e.MerchantFrame = { IsShown = function() return true end }
		local answered = 0
		e.C_Container.UseContainerItem = function(bag, slot) e.bags[bag][slot].isLocked = true; answered = answered + 1 end
		e.Fire("MERCHANT_SHOW")
		while answered < 3 do e.Tick(1) end
		e.bags[0] = {}
		if ending == "close" then e.Fire("MERCHANT_CLOSED") else e.BuybackItem(1) end
		local text = table.concat(e.messages, "\n")
		assert(text:find("Sold 3 item(s)", 1, true), ending .. ": " .. text)
	end
end

tests["an automatic repair is said once, on the sale line when something sold"] = function()
	local function Said(e)
		local lines = {}
		for _, message in ipairs(e.messages) do
			local text = message:match("|r (.*)")
			if text and (text:find("^Sold") or text:find("epaired")) then lines[#lines + 1] = text end
		end
		return table.concat(lines, "\n")
	end
	local function Repairing(cost)
		local e = NewEnvironment()
		local owed = cost
		e.CanMerchantRepair = function() return true end
		e.GetRepairAllCost = function() return owed, owed > 0 end
		e.GetMoney = function() return 10000 end
		e.RepairAllItems = function() owed = 0 end
		e.MerchantFrame = { IsShown = function() return true end }
		return e
	end

	local e = Repairing(2051)
	for slot = 1, 3 do e.Put(0, slot, slot, 10) end
	VisitMerchant(e)
	assert(Said(e):find("^Sold 3 item%(s%) for [^\n]+, repaired for 20s 51c$"), Said(e))
	local first = Said(e)
	VisitMerchant(e)
	assert(Said(e) == first, "nothing sold or repaired the next time: " .. Said(e))

	e = Repairing(0)
	for slot = 1, 3 do e.Put(0, slot, slot, 10) end
	VisitMerchant(e)
	assert(Said(e):find("^Sold 3") and not Said(e):find("epaired"), Said(e))

	e = Repairing(2051)
	VisitMerchant(e)
	assert(Said(e) == "Repaired for 20s 51c", "nothing to sell: " .. Said(e))

	e = Repairing(2051)
	e.C_MerchantFrame = { IsSellAllJunkEnabled = function() return false end }
	e.Fire("MERCHANT_SHOW")
	e.Tick(1)
	assert(Said(e) == "Repaired for 20s 51c", "a vendor that buys nothing: " .. Said(e))
	e.Fire("MERCHANT_CLOSED")
	assert(Said(e) == "Repaired for 20s 51c", "once: " .. Said(e))

	-- A buyback pauses selling; gear damaged since is repaired by the next event all the same.
	e = Repairing(2051)
	e.Fire("MERCHANT_SHOW")
	e.BuybackItem(1)
	assert(Said(e) == "Repaired for 20s 51c", "before the pause: " .. Said(e))
	e.GetRepairAllCost = function() return 100, true end
	e.Fire("MERCHANT_SHOW")
	e.Fire("MERCHANT_CLOSED")
	assert(Said(e) == "Repaired for 20s 51c\nRepaired for 1s 0c", "while paused: " .. Said(e))

	-- One made after the sale line is said on closing.
	e = Repairing(2051)
	for slot = 1, 3 do e.Put(0, slot, slot, 10) end
	e.C_Container.UseContainerItem = function(bag, slot) e.bags[bag][slot] = nil end
	e.Fire("MERCHANT_SHOW")
	for _ = 1, 30 do e.Tick(1) end
	e.BuybackItem(1)
	e.GetRepairAllCost = function() return 100, true end
	e.Fire("MERCHANT_SHOW")
	e.Fire("MERCHANT_CLOSED")
	assert(Said(e):find("repaired for 20s 51c\nRepaired for 1s 0c$"), "after the sale line: " .. Said(e))

	-- Turned off before it was said: not blamed on a later visit.
	e = Repairing(2051)
	e.Fire("MERCHANT_SHOW")
	local get, isEnabled = e.jj.ConfigModule.Get, false
	e.jj.ConfigModule.Get = function(module, key)
		if module == nil and key == "enabled" then return isEnabled end
		return get(module, key)
	end
	e.jj.SetupEvents()
	isEnabled = true
	e.jj.SetupEvents()
	e.Fire("MERCHANT_CLOSED")
	assert(Said(e) == "", "stale: " .. Said(e))
end

tests["items marked to sell still sell when equipment sets can't be read"] = function()
	local e = NewEnvironment()
	e.geterrorhandler = function() return function() end end
	e.Put(0, 1, 1, 10)
	e.Put(0, 2, 2, 10)
	e.settings.forceSellItems[2] = true
	e.C_EquipmentSet.GetEquipmentSetIDs = function() error("changed") end
	local bulk = 0
	e.C_MerchantFrame = { IsSellAllJunkEnabled = function() return true end, SellAllJunkItems = function() bulk = bulk + 1 end }
	assert(VisitMerchant(e) == "2" and bulk == 0)
end

-- A merchant that buys greys in bulk; the server empties their slots when e.Answer() is called.
local function BulkMerchant()
	local e = NewEnvironment()
	e.sorts = 0
	e.C_Container.SortBags = function() e.sorts = e.sorts + 1 end
	e.Put(0, 1, 1, 10)
	e.Put(0, 2, 2, 10)
	e.MerchantFrame = { IsShown = function() return true end }
	e.C_MerchantFrame = { IsSellAllJunkEnabled = function() return true end, SellAllJunkItems = function() end }
	e.Answer = function(slot)
		e.bags[0][slot] = nil
		e.Fire("BAG_UPDATE_DELAYED")
	end
	e.Fire("MERCHANT_SHOW")
	for _ = 1, 3 do e.Tick(0.3) end
	return e
end

tests["bags are tidied once the server has taken the sold items"] = function()
	local e = BulkMerchant()
	assert(e.sorts == 0, "greys still in the bags")
	e.Answer(1)
	assert(e.sorts == 0, "one grey still in the bags")
	e.Answer(2)
	assert(e.sorts == 1, "tidied " .. e.sorts .. " time(s)")
	e.Fire("BAG_UPDATE_DELAYED")
	for _ = 1, 3 do e.Tick(60) end
	assert(e.sorts == 1, "tidied once per sale")
end

tests["bags are tidied even when a sold item never leaves"] = function()
	local e = BulkMerchant()
	e.Answer(1)
	for _ = 1, 3 do e.Tick(60) end
	assert(e.sorts == 1, "tidied " .. e.sorts .. " time(s)")
end

tests["a tidy still waiting does not run into the next merchant visit or a buyback"] = function()
	for _, case in ipairs({ "visit", "visit with Shift held", "buyback" }) do
		local e = BulkMerchant()
		if case == "buyback" then
			e.BuybackItem(1)
		else
			e.Fire("MERCHANT_CLOSED")
			e.modifier = case ~= "visit"
			e.Fire("MERCHANT_SHOW")
		end
		e.bags[0] = {}
		e.Put(0, 3, 3, 10)
		e.Fire("BAG_UPDATE_DELAYED")
		assert(e.sorts == 0, case)
		if case == "visit" then
			for _ = 1, 3 do e.Tick(0.3) end
			e.Answer(3)
			assert(e.sorts == 1, "the new sale has its own tidy")
		else
			for _ = 1, 3 do e.Tick(60) end
			assert(e.sorts == 0, case .. ": tidied later")
		end
	end
end

tests["a tidy waits for a single sale the pass gave up waiting for"] = function()
	local e = NewEnvironment()
	local sorts = 0
	e.C_Container.SortBags = function() sorts = sorts + 1 end
	e.Put(0, 1, 1, 10)
	e.MerchantFrame = { IsShown = function() return true end }
	e.C_Container.UseContainerItem = function(bag, slot) e.bags[bag][slot].isLocked = true end
	e.Fire("MERCHANT_SHOW")
	for _ = 1, 40 do e.Tick(0.3) end
	assert(sorts == 0, "the sold item is still there")
	e.bags[0][1] = nil
	e.Fire("BAG_UPDATE_DELAYED")
	assert(sorts == 1, "tidied " .. sorts .. " time(s)")
end

tests["closing the merchant early still tidies only once every grey is gone"] = function()
	local e = BulkMerchant()
	e.Fire("MERCHANT_CLOSED")
	e.Answer(1)
	assert(e.sorts == 0, "one grey still in the bags")
	e.Answer(2)
	assert(e.sorts == 1, "tidied " .. e.sorts .. " time(s)")
end

tests["merchant events are heard as soon as the addon has loaded"] = function()
	local e = NewEnvironment()
	e.SlashCmdList = {}
	e.Load("Config_UI")
	e.Load("Config_Core")
	local called = 0
	e.jj.SetupEvents = function() called = called + 1 end
	e.Fire("ADDON_LOADED", "JustJunk")
	assert(called == 1, "without waiting a frame")
end

local function ValueNotes(e)
	local notes = {}
	for _, message in ipairs(e.messages) do
		if message:find("AH values", 1, true) then notes[#notes + 1] = message end
	end
	return notes
end

local function StockForMerchant(e)
	e.settings.goldPerHour = 0
	PutPriced(e, 1, 601)
	PutPriced(e, 2, 602, 1)
	PutPriced(e, 3, 603, 1)
	PutPriced(e, 4, 604, 1000000)
	PutPriced(e, 5, 605).bound = true
	e.Put(0, 6, 606, 10)
end

tests["a merchant visit prints one line counting sales made on missing or old AH values"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		AddPriceAges(e)
		StockForMerchant(e)
		e.ages["item:602"], e.ages["item:604"] = 30, 30
		local sold = VisitMerchant(e)
		assert(sold == "601,602,603,605,606", sold)
		local notes = ValueNotes(e)
		assert(#notes == 1, #notes .. " notes")
		assert(notes[1] == "|cff00ccffJustJunk:|r 40 item(s) had missing or old AH values."
			.. " Update AH values for better decisions.", notes[1])
		-- With JustFix's shared scan on, the note says how.
		local withScan = NewEnvironment(forever)
		AddPriceAges(withScan)
		StockForMerchant(withScan)
		withScan.ages["item:602"], withScan.ages["item:604"] = 30, 30
		withScan.SlashCmdList = withScan.SlashCmdList or {}
		withScan.SlashCmdList.JUSTFIX = function() end
		withScan.JustFixDB = { fixes = {} }
		VisitMerchant(withScan)
		local scanNote = ValueNotes(withScan)[1]
		-- JustFix's scan runs on WoW Forever only.
		local advice = forever and " Update them with Scan for all at the auction house (/justfix scan)."
			or " Update AH values for better decisions."
		assert(scanNote == "|cff00ccffJustJunk:|r 40 item(s) had missing or old AH values." .. advice, tostring(scanNote))
		-- The next visit sells nothing new and says nothing more.
		assert(VisitMerchant(e) == "" and #ValueNotes(e) == 1)

		-- The same bags with fresh prices only: the same sales, counted for what was missing.
		local fresh = NewEnvironment(forever)
		StockForMerchant(fresh)
		assert(VisitMerchant(fresh) == sold, "price age never changes what is sold")
		notes = ValueNotes(fresh)
		assert(#notes == 1 and notes[1]:find(" 20 item(s) had ", 1, true), notes[1])

		-- No price source installed: nobody looked, so the unpriced stacks stay. The
		-- soulbound stack and the grey sell as ever, and nothing is said.
		local bare = NewEnvironment(forever)
		StockForMerchant(bare)
		bare.Auctionator = nil
		assert(VisitMerchant(bare) == "605,606")
		assert(#ValueNotes(bare) == 0)
	end
end

-- WoW Forever item links as the game writes them, and the key OneForAll's scan keeps
-- each under (taken by running its own key function on these links).
local EAGLE_LINK = "|cff1eff00|Hitem:15223::::::::19:258:::1:12729:::::|h[Jagged Star of the Eagle]|h|r"
local EAGLE_KEY = "item:15223::::::::::::1:12729"
local OWL_LINK = "|cff1eff00|Hitem:7474:120:::::::22:62::1:1:12753:::::|h[Regal Leggings of the Owl]|h|r"
local OWL_KEY = "item:7474:::::::::::1:1:12753"
local BEAR_LINK = "|cff1eff00|Hitem:9845::::::845:1057849472:30:::::::::|h[Banded Helm of the Bear]|h|r"
local BEAR_KEY = "item:9845::::::845::::::0"
local PLAIN_LINK = "|cff1eff00|Hitem:4567::::::::20:::::::::|h[Merc Sword]|h|r"
local DAY = 86400
local FOREVER_REALM = "CAMWOW US1 Realm 7 PvE"

-- A WoW Forever character: the realm functions the price sources build their keys
-- from, and a wall clock (e.clock) for scan times.
local function OnForeverRealm(e)
	e.clock = 2000000000
	e.time = function() return e.clock end
	e.realm, e.normalizedRealm, e.faction = FOREVER_REALM, "", "Alliance"
	e.GetRealmName = function() return e.realm end
	e.GetNormalizedRealmName = function() return e.normalizedRealm end
	e.UnitFactionGroup = function(unit)
		assert(unit == "player")
		return e.faction
	end
end

local function Price(e, link, preferred)
	e.jj.MarketEngine.ClearCache()
	return e.jj.MarketEngine.GetPrice(link, preferred)
end

local function State(e, link, preferred)
	e.jj.MarketEngine.ClearCache()
	return e.jj.MarketEngine.GetValueState(link, preferred)
end

local function AssertPrice(e, link, wantPrice, wantSource, preferred)
	local price, source = Price(e, link, preferred)
	assert(price == wantPrice and source == wantSource,
		string.format("%s: %s from %s, wanted %s from %s", link:match("%[(.-)%]") or link, tostring(price), tostring(source),
			tostring(wantPrice), wantSource))
end

local function OneForAllScan(e, age)
	return {
		t = e.clock - (age or 1) * DAY,
		fixed = { [4567] = 900 },
		var = { [EAGLE_KEY] = 2368, [OWL_KEY] = 3295, [BEAR_KEY] = 555 },
		fav = { [2589] = { 1200, 2 } },
	}
end

tests["neither saved-scan price source exists until its addon has scan data, on either client"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local market = e.jj.MarketEngine
		assert(not market.IsSourceAvailable("oneforall") and not market.IsSourceAvailable("mastercraft"))
		local status = market.GetSourceStatus()
		assert(status.activeCount == 1 and status.sources.auctionator.available)
		assert(status.sources.oneforall.name == "OneForAll" and not status.sources.oneforall.available)
		assert(status.sources.mastercraft.name == "Mastercraft" and not status.sources.mastercraft.available)
		assert(market.SOURCES.oneforall.price(EAGLE_LINK) == 0 and market.SOURCES.mastercraft.price(PLAIN_LINK) == 0)
		assert(status.sources.bootybaybroker.name == "BootyBayBroker" and not status.sources.bootybaybroker.available)
		assert(not market.IsSourceAvailable("bootybaybroker") and market.SOURCES.bootybaybroker.price(PLAIN_LINK) == 0)
		e.prices[PLAIN_LINK] = 500
		AssertPrice(e, PLAIN_LINK, 500, "auctionator")
		AssertPrice(e, EAGLE_LINK, 0, "no_data")
		-- The addons loaded without the data JustJunk reads: still no source.
		OnForeverRealm(e)
		e.OneForAllDB, e.MastercraftDB = {}, { prices = {} }
		market.ClearCache()
		assert(not market.IsSourceAvailable("oneforall") and not market.IsSourceAvailable("mastercraft"))
		e.Auctionator = nil
		assert(State(e, PLAIN_LINK) == nil, "nothing installed that could be updated")
	end
end

tests["OneForAll's scan prices gear by random-bonus variant and by item ID under its realm key"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	OnForeverRealm(e)
	e.Auctionator = nil
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = OneForAllScan(e) } }
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall")
	AssertPrice(e, OWL_LINK, 3295, "oneforall")
	AssertPrice(e, BEAR_LINK, 555, "oneforall")
	AssertPrice(e, PLAIN_LINK, 900, "oneforall")
	-- Another bonus of the same item is another price, and there is none for it.
	AssertPrice(e, EAGLE_LINK:gsub("12729", "12730"), 0, "no_data")
	AssertPrice(e, BEAR_LINK:gsub(":845:", ":846:"), 0, "no_data")
	-- A random-bonus item is never priced by its bare item ID.
	e.OneForAllDB.ahScan["?-Alliance"].fixed[15223] = nil
	AssertPrice(e, "item:15223", 0, "no_data")
	-- Its other saved lists (crate listings) are not prices.
	AssertPrice(e, "|cffffffff|Hitem:2589::::::::20:::::::::|h[Linen Cloth]|h|r", 0, "no_data")
	-- The whole scan has one age.
	local state, why = State(e, EAGLE_LINK)
	assert(state == "fresh" and why:find("1 days", 1, true), tostring(why))
	e.OneForAllDB.ahScan["?-Alliance"].t = e.clock - 8 * DAY
	assert(State(e, EAGLE_LINK) == "old" and State(e, PLAIN_LINK) == "old")

	-- The key is the normalized realm name when the game gives one, the realm name when
	-- it gives none, and "?" when it gives an empty one.
	e.normalizedRealm = "Stormrage"
	AssertPrice(e, EAGLE_LINK, 0, "no_data")
	e.OneForAllDB.ahScan["Stormrage-Alliance"] = OneForAllScan(e)
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall")
	e.normalizedRealm = nil
	AssertPrice(e, EAGLE_LINK, 0, "no_data")
	e.OneForAllDB.ahScan[FOREVER_REALM .. "-Alliance"] = { t = e.clock, var = { [EAGLE_KEY] = 77 } }
	AssertPrice(e, EAGLE_LINK, 77, "oneforall")
	e.faction = "Horde"
	AssertPrice(e, EAGLE_LINK, 0, "no_data")
	e.faction = nil
	e.OneForAllDB.ahScan[FOREVER_REALM .. "-?"] = { t = e.clock, var = { [EAGLE_KEY] = 78 } }
	AssertPrice(e, EAGLE_LINK, 78, "oneforall")
end

tests["malformed OneForAll data is no price and never an error"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	OnForeverRealm(e)
	e.Auctionator = nil
	local shapes = {
		"text", { ahScan = 5 }, { ahScan = { ["?-Alliance"] = true } },
		{ ahScan = { ["?-Alliance"] = { t = "soon", fixed = "none", var = 7 } } },
		{ ahScan = { ["?-Alliance"] = { fixed = { [4567] = "900" }, var = { [EAGLE_KEY] = -5 } } } },
		{ ahScan = { ["?-Alliance"] = { fixed = { [4567] = 0 }, var = { [EAGLE_KEY] = {} } } } },
	}
	for index, shape in ipairs(shapes) do
		e.OneForAllDB = shape
		-- The last two hold something for one of the items that is no price.
		AssertPrice(e, EAGLE_LINK, 0, index == 6 and "failed" or "no_data")
		AssertPrice(e, PLAIN_LINK, 0, index == 5 and "failed" or "no_data")
		assert(market.SOURCES.oneforall.age(EAGLE_LINK) == nil, "shape " .. index)
	end
	-- A price without a scan time is a price of unknown age.
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = { var = { [EAGLE_KEY] = 2368 } } } }
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall")
	assert(State(e, EAGLE_LINK) == "fresh")
	-- Links that are not item links, and a bonus count no link carries.
	for _, link in ipairs({ "", "item:", "|Hspell:1|h[x]|h", "item:15223::::::::::::99999999999:1" }) do
		assert(market.SOURCES.oneforall.price(link) == 0, link)
	end
	assert(market.SOURCES.oneforall.price(nil) == 0 and market.SOURCES.oneforall.price(15223) == 0)
	-- Realm functions that fail or answer with something else.
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = OneForAllScan(e), ["?-?"] = { t = e.clock, var = { [EAGLE_KEY] = 9 } } } }
	e.GetNormalizedRealmName = function() error("no realm yet") end
	e.GetRealmName = function() return 7 end
	e.UnitFactionGroup = function() return nil end
	AssertPrice(e, EAGLE_LINK, 9, "oneforall")
end

local function MastercraftBooks(e)
	return {
		pricesUnitFixed = true,
		prices = {
			["us-normal-Alliance"] = {
				items = {
					[601] = { p = 450, t = e.clock - 2 * DAY, n = 3 },
					[602] = { p = 300, t = e.clock - 9 * DAY, gone = true },
					[603] = { p = "450", t = e.clock },
					[604] = { p = 100 },
					[605] = "listed",
					[606] = { p = 0, t = e.clock },
				},
				lastScan = e.clock - 2 * DAY,
				auctionatorAt = e.clock,
			},
			["us-normal-Horde"] = { items = { [607] = { p = 1, t = e.clock } }, lastScan = e.clock },
			["eu-roleplay-pvp-Alliance"] = { items = { [608] = { p = 8, t = e.clock } } },
			["Stormrage-Alliance"] = { items = { [609] = { p = 9, t = e.clock } } },
		},
	}
end

tests["Mastercraft's own scanned prices are read from this server's book with their age"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	OnForeverRealm(e)
	e.Auctionator = nil
	e.MastercraftDB = MastercraftBooks(e)
	assert(market.GetMastercraftScanTime == nil, "its scan follows its own list and is not read")
	AssertPrice(e, "item:601", 450, "mastercraft")
	local state, why = State(e, "item:601")
	assert(state == "fresh" and why:find("2 days", 1, true), tostring(why))
	-- No longer listed at its last scan: the last price it saw, and always old.
	AssertPrice(e, "item:602", 300, "mastercraft")
	assert(State(e, "item:602") == "old")
	for id = 603, 607 do AssertPrice(e, "item:" .. id, 0, (id == 603 or id == 605) and "failed" or "no_data") end
	-- One book per server: numbered realms of a region and ruleset share it.
	e.realm = "CAMWOW US1 Realm 2 PvE"
	AssertPrice(e, "item:601", 450, "mastercraft")
	e.realm = "CAMWOW EU5 Realm 4 RP PvP"
	AssertPrice(e, "item:601", 0, "no_data")
	AssertPrice(e, "item:608", 8, "mastercraft")
	e.realm = "Stormrage"
	AssertPrice(e, "item:609", 9, "mastercraft")
	e.realm = FOREVER_REALM
	e.faction = "Horde"
	AssertPrice(e, "item:601", 0, "no_data")
	AssertPrice(e, "item:607", 1, "mastercraft")
	-- No realm name from the game: no key, no price.
	e.faction, e.realm = "Alliance", ""
	AssertPrice(e, "item:601", 0, "no_data")
	e.realm = nil
	AssertPrice(e, "item:601", 0, "no_data")
	-- A book from before its unit-price fix holds wrong prices.
	e.realm = FOREVER_REALM
	e.MastercraftDB.pricesUnitFixed = nil
	market.ClearCache()
	assert(not market.IsSourceAvailable("mastercraft"))
	AssertPrice(e, "item:601", 0, "no_data")
end

tests["malformed Mastercraft data is no price and never an error"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	OnForeverRealm(e)
	e.Auctionator = nil
	local shapes = {
		"text", { pricesUnitFixed = true }, { pricesUnitFixed = true, prices = 3 },
		{ pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = "book" } },
		{ pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = 7, lastScan = "today" } } },
		{ pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = { [601] = { p = {}, t = {} } } } } },
		{ pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = { [601] = { p = 450, t = "then" } } } } },
	}
	for index, shape in ipairs(shapes) do
		e.MastercraftDB = shape
		-- The last two hold an entry for the item that cannot be read, which is not "no price".
		AssertPrice(e, "item:601", 0, index > 5 and "failed" or "no_data")
		assert(market.SOURCES.mastercraft.age("item:601") == nil, "shape " .. index)
	end
	assert(market.SOURCES.mastercraft.price(nil) == 0 and market.SOURCES.mastercraft.price("not a link") == 0)
end

tests["price sources are asked in order, a variant price first, and a fresh price beats an old one"] = function()
	local e = NewEnvironment(true)
	OnForeverRealm(e)
	AddPriceAges(e)
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = OneForAllScan(e) } }
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
		[4567] = { p = 800, t = e.clock - DAY },
		[15223] = { p = 2000, t = e.clock - DAY },
	} } } }
	local scan = e.OneForAllDB.ahScan["?-Alliance"]
	local book = e.MastercraftDB.prices["us-normal-Alliance"].items

	-- Gear without a random bonus: the existing sources, then the gear scan, then Mastercraft.
	e.prices[PLAIN_LINK] = 1000
	AssertPrice(e, PLAIN_LINK, 1000, "auctionator")
	e.prices[PLAIN_LINK] = nil
	AssertPrice(e, PLAIN_LINK, 900, "oneforall")
	scan.fixed[4567] = nil
	AssertPrice(e, PLAIN_LINK, 800, "mastercraft")
	scan.fixed[4567] = 900

	-- This very variant has a price of its own: that one first, unless a source is preferred.
	e.prices[EAGLE_LINK] = 1000
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall")
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall", "auto")
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall", "oneforall")
	AssertPrice(e, EAGLE_LINK, 1000, "auctionator", "auctionator")
	AssertPrice(e, EAGLE_LINK, 1000, "auctionator", "tsm")
	AssertPrice(e, EAGLE_LINK, 2000, "mastercraft", "mastercraft")
	AssertPrice(e, EAGLE_LINK, 1000, "auctionator", "no such source")
	-- A variant the scan has no price for: the usual order.
	local otherEagle = EAGLE_LINK:gsub("12729", "12730")
	e.prices[otherEagle] = 1000
	AssertPrice(e, otherEagle, 1000, "auctionator")
	-- A preferred source goes first for any item.
	e.prices[PLAIN_LINK] = 1000
	AssertPrice(e, PLAIN_LINK, 900, "oneforall", "oneforall")
	AssertPrice(e, PLAIN_LINK, 800, "mastercraft", "mastercraft")
	AssertPrice(e, PLAIN_LINK, 1000, "auctionator", "oribos")

	-- An old price gives way to the first fresh one further down.
	e.ages[PLAIN_LINK] = 30
	AssertPrice(e, PLAIN_LINK, 900, "oneforall")
	assert(State(e, PLAIN_LINK) == "fresh")
	scan.t = e.clock - 30 * DAY
	AssertPrice(e, PLAIN_LINK, 800, "mastercraft")
	assert(State(e, PLAIN_LINK) == "fresh")
	-- None is fresh: the first in order, and it is old.
	book[4567].t = e.clock - 30 * DAY
	AssertPrice(e, PLAIN_LINK, 1000, "auctionator")
	assert(State(e, PLAIN_LINK) == "old")
	-- An old variant price gives way too, and comes back first when nothing is fresh.
	AssertPrice(e, EAGLE_LINK, 1000, "auctionator")
	assert(State(e, EAGLE_LINK) == "fresh")
	e.ages[EAGLE_LINK] = 30
	AssertPrice(e, EAGLE_LINK, 2000, "mastercraft")
	book[15223].t = e.clock - 30 * DAY
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall")
	assert(State(e, EAGLE_LINK) == "old")
	-- A source that cannot tell its price's age is not old.
	e.ages[PLAIN_LINK] = nil
	AssertPrice(e, PLAIN_LINK, 1000, "auctionator")
end

-- Oribos Exchange with one price for every item, its data set this many days old.
local function AddOribos(e, price, days)
	e.OEMarketInfo = function(link)
		if link == 0 then return true end
		return { input = link, market = price, age = days * DAY }
	end
end

tests["the first fresh price in order wins, whichever source has it"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		AddPriceAges(e)
		AddOribos(e, 700, 1)
		e.prices["item:1"], e.ages["item:1"] = 500, 30
		-- An old price gives way to the first fresh one further down the order.
		AssertPrice(e, "item:1", 700, "oribos")
		assert(State(e, "item:1") == "fresh")
		AssertPrice(e, "item:1", 700, "oribos", "auctionator")
		AssertPrice(e, "item:1", 700, "oribos", "oribos")
		-- Both fresh: the order decides.
		e.ages["item:1"] = 7
		AssertPrice(e, "item:1", 500, "auctionator")
		AssertPrice(e, "item:1", 700, "oribos", "oribos")
		-- The preferred source is old, another is fresh.
		AddOribos(e, 700, 30)
		AssertPrice(e, "item:1", 500, "auctionator", "oribos")
		assert(State(e, "item:1", "oribos") == "fresh")
		-- None is fresh: the first in order, and it is old.
		e.ages["item:1"] = 30
		AssertPrice(e, "item:1", 500, "auctionator")
		assert(State(e, "item:1") == "old")
		AssertPrice(e, "item:1", 700, "oribos", "oribos")
		assert(State(e, "item:1", "oribos") == "old")
		-- A source that cannot tell its price's age is fresh.
		e.TSM_API = { GetCustomPriceValue = function(source) if source == "dbmarket" then return 900 end end }
		AssertPrice(e, "item:1", 900, "tsm")
		AssertPrice(e, "item:1", 900, "tsm", "oribos")
	end
end

tests["a scan far off both Oribos Exchange medians is dropped on WoW Forever"] = function()
	local function Price(forever, scanned, market, region, days, link, seen)
		local e = NewEnvironment(forever)
		OnForeverRealm(e)
		AddPriceAges(e)
		e.OEMarketInfo = function(item)
			return item == 0 or { input = item, market = market, region = region, age = (days or 1) * DAY, days = seen }
		end
		link = link or "item:1"
		e.Auctionator.API.v1.IsAuctionDataExactByItemLink = function() return true end
		e.prices[link], e.ages[link] = scanned, 2
		local price, source = e.jj.MarketEngine.GetPrice(link)
		return price, source, e, link
	end
	local function Check(wanted, source, ...)
		local price, actual = Price(...)
		if price ~= wanted or actual ~= source then error(price .. " " .. tostring(actual), 2) end
	end
	Check(3999, "oribos", true, 29900, 3999, 3250)      -- one overpriced listing
	Check(1222, "oribos", true, 250, 1222, 1311)        -- one sold off cheap
	Check(11997, "auctionator", true, 11997, 3999, 3250) -- three times as much is still possible
	Check(3999, "oribos", true, 11998, 3999, 3250)
	Check(29900, "auctionator", true, 29900, 3999, 20000) -- the medians do not agree
	Check(29900, "auctionator", true, 29900, 3999, nil)
	Check(29900, "auctionator", true, 29900, 0, 3250)
	Check(29900, "auctionator", true, 29900, 3999, 3250, 8) -- old medians say nothing
	Check(29900, "auctionator", true, 29900, 3999, 3250, 1, nil, 20)
	Check(29900, "auctionator", true, 29900, 3999, 3250, 1, nil, 252) -- sold by vendors: a price of any age
	Check(29900, "auctionator", false, 29900, 3999, 3250)
	-- The medians may be of the plain item, not of this version.
	Check(29900, "auctionator", true, 29900, 3999, 3250, 1, EAGLE_LINK)

	-- Every scan of the auction house saw the same listing, so they are no second opinion.
	local _, _, e = Price(true, 29900, 3999, 3250)
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
		[1] = { p = 29900, t = e.clock - 2 * DAY } } } } }
	e.jj.MarketEngine.ClearCache()
	assert(e.jj.MarketEngine.SOURCES.mastercraft.price("item:1") == 29900)
	AssertPrice(e, "item:1", 3999, "oribos")
	assert(State(e, "item:1") == "fresh")
	AssertPrice(e, "item:1", 3999, "oribos", "auctionator")
	-- /jj inspect pricing prints this note.
	local price, note, failed, isOutlier = e.jj.MarketEngine.GetPriceBySource(e.jj.MarketEngine.SOURCES.auctionator, "item:1")
	assert(price == 29900 and note == "ignored: far off the Oribos Exchange medians" and not failed and isOutlier)
	assert(select(2, e.jj.MarketEngine.GetPriceBySource(e.jj.MarketEngine.SOURCES.oribos, "item:1")) == nil)
end

tests["an old price gives way to the first fresh one of several"] = function()
	local e = NewEnvironment(true)
	OnForeverRealm(e)
	AddPriceAges(e)
	AddOribos(e, 700, 1)
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = OneForAllScan(e) } }
	e.prices[PLAIN_LINK], e.ages[PLAIN_LINK] = 1000, 30
	AssertPrice(e, PLAIN_LINK, 900, "oneforall")
	assert(State(e, PLAIN_LINK) == "fresh")
	AssertPrice(e, PLAIN_LINK, 700, "oribos", "oribos")
	e.OneForAllDB.ahScan["?-Alliance"].t = e.clock - 30 * DAY
	AssertPrice(e, PLAIN_LINK, 700, "oribos")
	AddOribos(e, 700, 30)
	AssertPrice(e, PLAIN_LINK, 1000, "auctionator")
end

tests["an Oribos Exchange price is as old as the item's last sighting on WoW Forever"] = function()
	local function Age(forever, days, market, region)
		local e = NewEnvironment(forever)
		e.Auctionator = nil
		e.OEMarketInfo = function(link)
			if link == 0 then return true end
			return { input = link, market = market or 700, region = region, age = DAY, days = days }
		end
		return e.jj.MarketEngine.SOURCES.oribos.age("item:1"), State(e, "item:1")
	end
	local age, state = Age(true, 0)
	assert(age == 1 and state == "fresh")
	age, state = Age(true, 6)
	assert(age == 7 and state == "fresh")
	age, state = Age(true, 7)
	assert(age == 8 and state == "old", "compiled yesterday, last seen a week before that")
	age, state = Age(true, 251)
	assert(state == "old", "over 250 days")
	-- 252 marks an item vendors sell, not a number of days.
	age, state = Age(true, 252)
	assert(age == 1 and state == "fresh", tostring(age))
	-- The regional price stands in for an item this auction house has not listed.
	age, state = Age(true, 200, 0, 500)
	assert(age == 1 and state == "fresh", tostring(age))
	age, state = Age(true, nil)
	assert(age == 1 and state == "fresh")
	-- Retail reads the age of the data set alone.
	age, state = Age(false, 200)
	assert(age == 1 and state == "fresh", tostring(age))
end

tests["recent Oribos Exchange data settles an item nobody lists on WoW Forever"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		e.Auctionator = nil
		local dataAge, listed = DAY, { [2589] = true }
		e.OEMarketInfo = function(item, result)
			if item == 0 then return true end
			if not listed[item] then return result end
			return { input = item, market = 20, age = dataAge, days = 0 }
		end
		local state, why = State(e, "item:1")
		if forever then
			assert(state == nil and why == "no price after a recent scan", tostring(why))
		else
			assert(state == "missing", tostring(state))
		end
		-- Any one of the reference commodities dates the data.
		listed = { [2447] = true }
		assert(State(e, "item:1") == (not forever and "missing" or nil))
		-- An addon not updated for over a week, or no age to read: the note stays.
		dataAge = 8 * DAY
		assert(State(e, "item:1") == "missing")
		dataAge = nil
		assert(State(e, "item:1") == "missing")
		e.OEMarketInfo = function(item)
			if item == 0 then return true end
			error("broken")
		end
		assert(select(2, State(e, "item:1")) == "a price source failed to answer")
	end
end

tests["one price source alone gives its price whatever its age"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		AddPriceAges(e)
		e.prices["item:1"], e.ages["item:1"] = 500, 30
		AssertPrice(e, "item:1", 500, "auctionator")
		assert(State(e, "item:1") == "old")
		AssertPrice(e, "item:1", 500, "auctionator", "oribos")
	end
end

tests["a Mastercraft price no longer listed is old whatever its time, and any fresh price beats it"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	OnForeverRealm(e)
	AddPriceAges(e)
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
		[601] = { p = 300, t = e.clock - DAY, gone = true },
		[602] = { p = 300, t = e.clock - DAY, gone = false },
		[603] = { p = 300, t = e.clock - DAY, gone = "yes" },
	} } } }
	-- Seen yesterday, gone at the last reading: the last-known price, and old.
	AssertPrice(e, "item:601", 300, "mastercraft")
	local state, why = State(e, "item:601")
	assert(state == "old" and why:find("1 days", 1, true) and why:find("no longer listed", 1, true), tostring(why))
	assert(market.SOURCES.mastercraft.age("item:601") == 1, "its time is still its time")
	-- Read as Mastercraft reads it: any value but nil and false.
	assert(State(e, "item:602") == "fresh" and State(e, "item:603") == "old")
	-- Any fresh price beats it, also when Mastercraft is asked first.
	e.prices["item:601"], e.prices["item:602"] = 500, 500
	AssertPrice(e, "item:601", 500, "auctionator", "mastercraft")
	AssertPrice(e, "item:602", 300, "mastercraft", "mastercraft")
	-- With no fresh price it is the first in order again.
	e.ages["item:601"] = 30
	AssertPrice(e, "item:601", 300, "mastercraft", "mastercraft")
	AssertPrice(e, "item:601", 500, "auctionator")
	assert(State(e, "item:601") == "old")
end

tests["a price from the new sources decides like any other auction price"] = function()
	local e = NewEnvironment(true)
	OnForeverRealm(e)
	e.settings.goldPerHour = 0
	PutPriced(e, 1, 601)
	PutPriced(e, 2, 602)
	local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(sell and reason == "no AH value, safe to sell", reason)
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
		[601] = { p = 1000000, t = e.clock - 30 * DAY },
	} } } }
	e.jj.MarketEngine.ClearCache()
	local source, data
	sell, reason, source, data = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason:find("^worth more on AH %(mastercraft: "), reason)
	assert(e.jj.ItemEngine.GetStaleAuctionValue(source, data) == "old")
	sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 2)
	assert(sell and reason == "no AH value, safe to sell", reason)
end

-- Auctionator's price-update registration: e.priceUpdate() is the callback it was given.
local function AddPriceUpdates(e)
	e.Auctionator.API.v1.RegisterForDBUpdate = function(caller, callback)
		assert(caller == "JustJunk" and type(callback) == "function")
		assert(not e.priceUpdate, "registered once")
		e.priceUpdate = callback
	end
end

-- The game's instant item data, from e.items.
local function AddItemKinds(e)
	e.C_Item.GetItemInfoInstant = function(link)
		local item = e.items[link]
		if item then return item.id, "", "", item.equipSlot or "", 0, item.classID, 0 end
	end
end

-- The commodities a reading of the whole market is recognised by.
local REFERENCE_ITEM_IDS = { 2589, 10940, 2770, 2318, 2447 }

-- An Auctionator that prices by item ID (e.idPrices) and tells each price's age
-- (e.ages["id:N"]): the first `count` reference commodities were seen `days` ago, the
-- others never. e.idAsked lists the item IDs it was asked for.
local function SeeReferenceItems(e, count, days)
	if not e.ages then AddPriceAges(e) end
	e.idPrices, e.idAsked = e.idPrices or {}, {}
	e.Auctionator.API.v1.GetAuctionPriceByItemID = function(caller, id)
		assert(caller == "JustJunk" and type(id) == "number")
		e.idAsked[#e.idAsked + 1] = id
		return e.idPrices[id]
	end
	for index, id in ipairs(REFERENCE_ITEM_IDS) do
		if index <= count then
			e.idPrices[id], e.ages["id:" .. id] = 40, days
		else
			e.idPrices[id], e.ages["id:" .. id] = nil, nil
		end
	end
	e.jj.MarketEngine.ClearCache()
end

tests["three reference commodities Auctionator saw lately count as its reading of the whole market"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local market = e.jj.MarketEngine
		local api = e.Auctionator.API.v1
		AddPriceUpdates(e)
		e.C_AuctionHouse = { ReplicateItems = function() end }
		market.Initialize()
		market.Initialize()
		-- No scan time is kept and the client's whole-market event is not listened for.
		for _, frame in ipairs(e.frames) do assert(not frame.events.REPLICATE_ITEM_LIST_UPDATE) end
		assert(e.jj.ConfigData.defaults.profile.merchant.auctionatorFullScanTimes == nil)
		assert(market.GetAuctionatorScanTime == nil)
		-- No reading known: unknown asks.
		assert(State(e, "item:1") == "missing")
		-- A search prices one item: one or two fresh prices are no scan.
		SeeReferenceItems(e, 1, 1)
		assert(State(e, "item:1") == "missing", "one search")
		SeeReferenceItems(e, 2, 1)
		assert(State(e, "item:1") == "missing", "two searches")
		SeeReferenceItems(e, 3, 1)
		local state, why = State(e, "item:1")
		assert(state == nil and why == "no price after a recent scan", tostring(why))
		assert(State(e, PLAIN_LINK) == nil, "every kind of item")
		SeeReferenceItems(e, 3, 7)
		assert(State(e, "item:1") == nil, "seven days is still recent")
		SeeReferenceItems(e, 5, 8)
		assert(State(e, "item:1") == "missing", "the reading is old now")
		-- Any three of them, wherever they stand in the list.
		SeeReferenceItems(e, 5, 1)
		e.idPrices[2589], e.idPrices[2770] = nil, nil
		assert(State(e, "item:1") == nil, "the three that have a price")
		-- A price whose age is unknown, or an age without a price, tells nothing.
		for _, age in ipairs({ "1", {}, false, 8 }) do
			e.ages["id:10940"] = age
			assert(State(e, "item:1") == "missing", "age " .. tostring(age))
		end
		e.ages["id:10940"] = 0
		assert(State(e, "item:1") == nil, "seen today")
		for _, price in ipairs({ 0, -1, "40", {}, false }) do
			e.idPrices[10940] = price
			assert(State(e, "item:1") == "missing", "price " .. tostring(price))
		end
		-- A failing or missing call tells nothing and raises nothing.
		SeeReferenceItems(e, 5, 1)
		local ageByID, priceByID = api.GetAuctionAgeByItemID, api.GetAuctionPriceByItemID
		api.GetAuctionAgeByItemID = function() error("age lookup failed") end
		assert(State(e, "item:1") == "missing")
		api.GetAuctionAgeByItemID = nil
		assert(State(e, "item:1") == "missing", "a version without the age call")
		api.GetAuctionAgeByItemID = ageByID
		api.GetAuctionPriceByItemID = function() error("price lookup failed") end
		assert(select(2, State(e, "item:1")) == "a price source failed to answer")
		api.GetAuctionPriceByItemID = priceByID
		assert(State(e, "item:1") == nil)
		-- The answer is kept for a few seconds: a tooltip does not ask again each time.
		market.ClearCache()
		assert(market.GetValueState("item:1") == nil)
		e.idAsked = {}
		assert(market.GetValueState("item:1") == nil and market.GetValueState("item:2") == nil)
		for _, id in ipairs(e.idAsked) do assert(id == 2, "asked again: " .. id) end
		-- Auctionator's word that its prices changed drops the kept answer and the kept prices.
		e.ages["id:2589"], e.ages["id:10940"], e.ages["id:2770"] = 8, 8, 8
		assert(market.GetValueState("item:1") == nil, "kept")
		assert(market.GetPrice("item:2") == 0)
		e.prices["item:2"] = 300
		assert(market.GetPrice("item:2") == 0, "kept")
		e.priceUpdate()
		assert(market.GetPrice("item:2") == 300, "the price cache is cleared")
		assert(market.GetValueState("item:1") == "missing")
		-- Without that word the kept answer runs out by itself.
		e.ages["id:2589"] = 1
		assert(market.GetValueState("item:1") == "missing", "kept")
		e.now = e.now + 6
		assert(market.GetValueState("item:1") == nil)
		-- Not asked when Auctionator is not installed.
		e.Auctionator = nil
		assert(State(e, "item:1") == nil, "nothing installed")
	end
end

tests["an Auctionator that refuses the price-update registration still tells its reading"] = function()
	local e = NewEnvironment()
	local attempts = 0
	e.Auctionator.API.v1.RegisterForDBUpdate = function()
		attempts = attempts + 1
		error("not ready")
	end
	e.jj.MarketEngine.Initialize()
	assert(State(e, "item:1") == "missing")
	SeeReferenceItems(e, 3, 1)
	assert(State(e, "item:1") == nil)
	assert(attempts == 1, "tried once")
end

tests["a recent scan settles a missing price only when it could have priced the item"] = function()
	local e = NewEnvironment(true)
	OnForeverRealm(e)
	AddItemKinds(e)
	e.items[PLAIN_LINK] = { id = 4567, classID = e.jj.ITEM_CLASS.WEAPON, equipSlot = "INVTYPE_WEAPON" }
	e.items["item:1"] = { id = 1, classID = e.jj.ITEM_CLASS.TRADEGOOD }
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = { fixed = {}, var = {} } } }
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {} } } }
	local scan, book = e.OneForAllDB.ahScan["?-Alliance"], e.MastercraftDB.prices["us-normal-Alliance"]
	local function Both(want, message)
		assert(State(e, "item:1") == want and State(e, PLAIN_LINK) == want, message)
	end
	Both("missing", "three sources, no scan time known")
	scan.t = e.clock - 8 * DAY
	SeeReferenceItems(e, 5, 9)
	Both("missing", "every known scan is old")
	-- The gear scan holds gear only: it says nothing about a trade good.
	scan.t = e.clock - DAY
	local state, why = State(e, PLAIN_LINK)
	assert(state == nil and why == "no price after a recent scan", tostring(why))
	assert(State(e, "item:1") == "missing")
	scan.t = e.clock - 7 * DAY
	assert(State(e, PLAIN_LINK) == nil, "seven days is still recent")
	-- An item whose kind the game cannot tell is not taken for gear.
	local instant = e.C_Item.GetItemInfoInstant
	e.C_Item.GetItemInfoInstant = function() error("no item data") end
	Both("missing", "failing item data")
	e.C_Item.GetItemInfoInstant = function() end
	Both("missing", "no item data")
	e.C_Item.GetItemInfoInstant = nil
	Both("missing", "no item data function")
	e.C_Item.GetItemInfoInstant = instant
	scan.t = nil
	-- Mastercraft scans the items on its own list: its scan time settles nothing.
	book.lastScan, book.auctionatorAt = e.clock, e.clock
	Both("missing", "a scan of its own list")
	-- A whole-market scan settles every kind of item.
	SeeReferenceItems(e, 5, 1)
	Both(nil, "whole-market scan")
	-- The reading of a source that is not installed is not asked.
	e.Auctionator = nil
	Both("missing", "not installed")
	e.OneForAllDB, e.MastercraftDB = nil, nil
	Both(nil, "nothing installed")
end

tests["a price source that keeps gear only leaves no other kind of item missing"] = function()
	local e = NewEnvironment(true)
	OnForeverRealm(e)
	AddItemKinds(e)
	e.items[PLAIN_LINK] = { id = 4567, classID = e.jj.ITEM_CLASS.WEAPON, equipSlot = "INVTYPE_WEAPON" }
	e.items["item:1"] = { id = 1, classID = e.jj.ITEM_CLASS.TRADEGOOD }
	e.Auctionator = nil
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = { fixed = {}, var = {} } } }
	-- The gear scan alone: gear it has no price for is missing, a trade good is not.
	assert(State(e, PLAIN_LINK) == "missing")
	local state, why = State(e, "item:1")
	assert(state == nil and why == "no installed price source prices this kind of item", tostring(why))
	-- An item whose kind the game cannot tell is not taken for gear.
	local instant = e.C_Item.GetItemInfoInstant
	e.C_Item.GetItemInfoInstant = nil
	assert(State(e, PLAIN_LINK) == nil)
	e.C_Item.GetItemInfoInstant = instant
	-- Its price for a piece of gear is read as before.
	e.OneForAllDB.ahScan["?-Alliance"].fixed[4567] = 900
	e.OneForAllDB.ahScan["?-Alliance"].t = e.clock - DAY
	AssertPrice(e, PLAIN_LINK, 900, "oneforall")
	assert(State(e, PLAIN_LINK) == "fresh")
	-- Mastercraft prices every kind of item, so with it either can be missing.
	e.OneForAllDB.ahScan["?-Alliance"] = { fixed = {}, var = {} }
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {} } } }
	assert(State(e, "item:1") == "missing" and State(e, PLAIN_LINK) == "missing")
end

tests["with the gear scan as the only price source an unpriced trade good is kept, without the update note"] = function()
	local e, tip = TooltipEnvironment(true)
	OnForeverRealm(e)
	AddItemKinds(e)
	e.settings.goldPerHour = 0
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = { fixed = {}, var = {} } } }
	PutPriced(e, 1, 601)
	local function Line(slot)
		tip:SetBagItem(0, slot)
		return tip.lines[1]
	end
	-- Next to a source that prices trade goods, the unpriced stack carries the note.
	assert(Line(1) == ActionLine("Vendor no AH value, rescan AH"), Line(1))
	-- OneForAll prices weapons and armor only: alone, nobody looked at the stack.
	e.Auctionator = nil
	e.jj.MarketEngine.ClearCache()
	assert(Line(1) == ActionLine("Keep no price addon"), Line(1))
	assert(VisitMerchant(e) == "")
	assert(#ValueNotes(e) == 0)
end

tests["decision tooltips drop the update note for a missing value after a recent scan"] = function()
	for _, forever in ipairs({ false, true }) do
		local e, tip = TooltipEnvironment(forever)
		AddPriceAges(e)
		e.settings.goldPerHour = 0
		PutPriced(e, 1, 601)
		PutPriced(e, 2, 602, 1)
		e.ages["item:602"] = 30
		local function Line(slot)
			tip:SetBagItem(0, slot)
			return tip.lines[1]
		end
		assert(Line(1) == ActionLine("Vendor no AH value, rescan AH"), Line(1))
		-- Prices of two searches are no reading of the market; prices of all five are.
		SeeReferenceItems(e, 2, 1)
		assert(Line(1) == ActionLine("Keep no AH scan yet"), Line(1))
		SeeReferenceItems(e, 5, 1)
		assert(Line(1) == ActionLine("Vendor no AH value"), Line(1))
		assert(Line(2) == ActionLine("Vendor not worth AH, rescan AH"), "an old price still asks")
		e.jj.ItemEngine.GetBagSlotDecision = function()
			return false, "non-grey item, unknown market value", "no_data",
				{ itemLink = "item:700", quality = 2, classID = e.jj.ITEM_CLASS.ARMOR }
		end
		assert(Line(1) == ActionLine("Keep unknown value"), Line(1))
		SeeReferenceItems(e, 5, 8)
		assert(Line(1) == ActionLine("Keep unknown value, rescan AH"), Line(1))
	end
end

tests["the merchant line counts a missing value only without a recent scan, and sells the same"] = function()
	for _, forever in ipairs({ false, true }) do
		local function Visit(scanAge)
			local e = NewEnvironment(forever)
			AddPriceAges(e)
			StockForMerchant(e)
			e.ages["item:602"], e.ages["item:604"] = 30, 30
			if scanAge then SeeReferenceItems(e, 5, scanAge) end
			return VisitMerchant(e), ValueNotes(e)
		end
		local sold, notes = Visit(nil)
		assert(sold == "601,602,603,605,606", sold)
		assert(#notes == 1 and notes[1]:find(" 40 item(s) had ", 1, true), notes[1])
		-- A recent scan: the unlisted stack still sells and is no longer counted.
		local soldAfterScan
		soldAfterScan, notes = Visit(1)
		assert(soldAfterScan == sold, "the scan never changes what is sold")
		assert(#notes == 1 and notes[1]:find(" 20 item(s) had ", 1, true), notes[1])
		soldAfterScan, notes = Visit(8)
		assert(soldAfterScan == sold)
		assert(#notes == 1 and notes[1]:find(" 40 item(s) had ", 1, true), notes[1])
	end
end

-- BootyBayBroker's table for other addons, as it publishes it: read-only, its calls
-- reached through a metatable. e.broker.figures holds { copper, source, ageSeconds } by
-- the argument asked with; old = true is a version with GetItemPrice and VERSION alone.
local function AddBroker(e, old)
	local broker = { ready = true, figures = {}, asked = {}, read = {}, registrations = 0 }
	local api = { VERSION = 1 }
	api.GetItemPrice = function(item)
		broker.asked[#broker.asked + 1] = item
		if not broker.ready then return nil end
		local figure = broker.figures[item]
		if not figure then return nil end
		return figure[1], figure[2], figure[3]
	end
	if not old then
		api.PricesReady = function() return broker.ready end
		api.RegisterForPriceUpdate = function(owner, callback)
			assert(owner == "JustJunk" and type(callback) == "function")
			broker.registrations = broker.registrations + 1
			broker.update = callback
			return true
		end
	end
	broker.api = api
	e.BootyBayBrokerAPI = setmetatable({}, {
		__index = function(_, key)
			broker.read[key] = true
			return api[key]
		end,
		__metatable = false,
		__newindex = function() error("BootyBayBrokerAPI is read-only", 2) end,
	})
	e.broker = broker
	e.jj.MarketEngine.ClearCache()
	return broker
end

tests["BootyBayBroker is a price source through its published calls only, on either client"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local market = e.jj.MarketEngine
		e.Auctionator = nil
		assert(not market.IsSourceAvailable("bootybaybroker"), "absent")
		assert(State(e, PLAIN_LINK) == nil, "nothing installed")
		local broker = AddBroker(e)
		-- Saved data and its addon object are there to be left alone.
		e.BootyBayBrokerDB = setmetatable({}, { __index = function() error("saved data read") end })
		e.LibStub = function() error("addon object asked for") end
		market.Initialize()
		market.Initialize()
		assert(market.IsSourceAvailable("bootybaybroker"))
		local status = market.GetSourceStatus()
		assert(status.activeCount == 1 and status.sources.bootybaybroker.available)
		broker.asked = {}
		-- A link is asked as the game hands it; the answer is copper, where from and how old.
		broker.figures[PLAIN_LINK] = { 4200, "scan", 3 * DAY }
		AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker")
		assert(broker.asked[1] == PLAIN_LINK)
		local state, why = State(e, PLAIN_LINK)
		assert(state == "fresh" and why == "price is 3 days old", tostring(why))
		broker.figures[PLAIN_LINK] = { 4200, "delivered", 7 * DAY + 1 }
		state, why = State(e, PLAIN_LINK)
		assert(state == "old" and why:find("7 days", 1, true), tostring(why))
		-- An age it does not know is no age.
		broker.figures[PLAIN_LINK] = { 4200, "delivered" }
		state, why = State(e, PLAIN_LINK)
		assert(state == "fresh" and why == "price age unknown", tostring(why))
		assert(market.SOURCES.bootybaybroker.age(PLAIN_LINK) == nil)
		-- A single nil: no figure for the item.
		AssertPrice(e, "item:1", 0, "no_data")
		assert(market.SOURCES.bootybaybroker.price("item:1") == 0 and market.SOURCES.bootybaybroker.age("item:1") == nil)
		assert(State(e, "item:1") == "missing")
		-- Registered once for its updates, under JustJunk's name.
		assert(broker.registrations == 1)
		-- Nothing but the documented calls is read, and nothing is written.
		for key in pairs(broker.read) do
			assert(key == "VERSION" or key == "GetItemPrice" or key == "PricesReady" or key == "RegisterForPriceUpdate", key)
		end
	end
end

tests["a BootyBayBroker with GetItemPrice alone still prices"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	e.Auctionator = nil
	local broker = AddBroker(e, true)
	market.Initialize()
	assert(market.IsSourceAvailable("bootybaybroker"))
	broker.figures[PLAIN_LINK] = { 4200, "scan", DAY }
	AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker")
	assert(State(e, PLAIN_LINK) == "fresh")
	AssertPrice(e, "item:1", 0, "no_data")
	assert(State(e, "item:1") == "missing")
	assert(broker.registrations == 0)
end

tests["a BootyBayBroker answer of another shape is no price and never an error"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	e.Auctionator = nil
	local broker = AddBroker(e)
	broker.api.RegisterForPriceUpdate = function()
		broker.registrations = broker.registrations + 1
		error("not ready")
	end
	for _, figure in ipairs({ { "4200", "scan", DAY }, { 0, "scan", DAY }, { -5, "scan", DAY }, { {}, "scan" } }) do
		broker.figures[PLAIN_LINK] = figure
		AssertPrice(e, PLAIN_LINK, 0, type(figure[1]) == "number" and "no_data" or "failed")
	end
	-- An age that is no number, or below zero, is no age.
	for _, age in ipairs({ "old", -1, {} }) do
		broker.figures[PLAIN_LINK] = { 4200, "scan", age }
		AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker")
		assert(State(e, PLAIN_LINK) == "fresh" and market.SOURCES.bootybaybroker.age(PLAIN_LINK) == nil)
	end
	assert(market.SOURCES.bootybaybroker.price(nil) == 0 and market.SOURCES.bootybaybroker.price(4567) == 0)
	broker.api.GetItemPrice = function() error("not ready") end
	AssertPrice(e, PLAIN_LINK, 0, "failed")
	-- A failing ready check is "not yet"; the failing registration was tried once.
	broker.api.GetItemPrice = function() return 4200, "scan", DAY end
	broker.api.PricesReady = function() error("not ready") end
	market.Initialize()
	AssertPrice(e, PLAIN_LINK, 0, "pending")
	assert(State(e, PLAIN_LINK) == nil)
	assert(broker.registrations == 1)
	-- Its calls are written for version 1 of the table.
	broker.api.PricesReady = function() return true end
	AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker")
	broker.api.VERSION = 2
	market.ClearCache()
	assert(not market.IsSourceAvailable("bootybaybroker"))
	AssertPrice(e, PLAIN_LINK, 0, "no_data")
	-- Globals of another kind are no source.
	for _, other in ipairs({ "text", 7, true, {}, { VERSION = 1 }, { VERSION = 1, GetItemPrice = "soon" } }) do
		e.BootyBayBrokerAPI = other
		market.ClearCache()
		assert(not market.IsSourceAvailable("bootybaybroker"))
		assert(market.SOURCES.bootybaybroker.price(PLAIN_LINK) == 0)
	end
end

tests["BootyBayBroker has no answer until its prices are ready, and that is kept only briefly"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local market = e.jj.MarketEngine
		e.Auctionator = nil
		local broker = AddBroker(e)
		local readyAsked = 0
		broker.api.PricesReady = function()
			readyAsked = readyAsked + 1
			return broker.ready
		end
		market.Initialize()
		broker.ready = false
		broker.figures[PLAIN_LINK] = { 4200, "scan", DAY }
		local price, source = market.GetPrice(PLAIN_LINK)
		assert(price == 0 and source == "pending", tostring(source))
		local state, why = market.GetValueState(PLAIN_LINK)
		assert(state == nil and why == "a price source has not read its prices yet", tostring(why))
		assert(#broker.asked == 0, "not asked before it is ready")
		-- "Not yet" is kept for a few seconds: a tooltip and the bag markers do not ask each time.
		local askedOnce = readyAsked
		for _ = 1, 5 do
			price, source = market.GetPrice(PLAIN_LINK)
			assert(price == 0 and source == "pending")
			assert(market.GetValueState(PLAIN_LINK) == nil)
		end
		assert(readyAsked == askedOnce, "asked again " .. (readyAsked - askedOnce) .. " time(s)")
		-- Its word that prices changed ends the wait at once.
		broker.ready = true
		price, source = market.GetPrice(PLAIN_LINK)
		assert(price == 0 and source == "pending", "kept until its word or a few seconds")
		broker.update()
		price, source = market.GetPrice(PLAIN_LINK)
		assert(price == 4200 and source == "bootybaybroker")
		assert(market.GetValueState(PLAIN_LINK) == "fresh")
		-- Without that word the wait is asked about again after a few seconds.
		broker.ready = false
		market.ClearCache()
		assert(select(2, market.GetPrice(PLAIN_LINK)) == "pending")
		broker.ready = true
		e.now = e.now + 6
		price, source = market.GetPrice(PLAIN_LINK)
		assert(price == 4200 and source == "bootybaybroker")
		-- Another source's price is used meanwhile, and its lack is not "missing".
		local other = NewEnvironment(forever)
		local otherBroker = AddBroker(other)
		otherBroker.ready = false
		other.prices["item:1"] = 500
		AssertPrice(other, "item:1", 500, "auctionator")
		assert(State(other, "item:1") == "fresh")
		AssertPrice(other, "item:2", 0, "pending")
		assert(State(other, "item:2") == nil, "not missing while a source has yet to answer")
		otherBroker.ready = true
		AssertPrice(other, "item:2", 0, "no_data")
		assert(State(other, "item:2") == "missing")
	end
end

tests["a coin icon in a tooltip line counts as one character"] = function()
	local e = NewEnvironment(false)
	e.Load("TooltipStyle")
	local style = e.jj.TooltipStyle
	local gold, silver = style.COIN.g, style.COIN.s
	assert(gold == "|A:coin-gold:0:0:2:0|a" and style.COIN.c == "|A:coin-copper:0:0:2:0|a")
	assert(style.Width("AH +12" .. gold .. " 40" .. silver) == #"AH +12g 40s")
	assert(style.Width("|TInterface\\Icons\\x:0|t ok") == #"x ok")
	-- Colour-blind mode: the coins differ by colour alone, so the letters stand in, as in the game's own text.
	assert(style.Coins() == style.COIN)
	e.C_CVar = { GetCVarBool = function(name) return name == "colorblindMode" end }
	assert(style.Coins().g == "g" and style.Coins().s == "s" and style.Coins().c == "c")
	e.Load("ItemControls")
	assert(e.jj.ItemControls.ShortReason("worth more on AH (auctionator: 20g 0s 0c, 12g 40s 7c profit after costs)") == "Auction: +12g 40s")
	e.C_CVar = { GetCVarBool = function() error("no such cvar") end }
	assert(style.Coins() == style.COIN)
	e.C_CVar = nil
	-- An icon counts as one character: both stay, though the raw text is far longer.
	local gain = "+1899" .. gold .. " each"
	assert(style.Fit("Auction", { gain, "rescan AH" }) == "Auction " .. gain .. ", rescan AH")
	-- Past 36 visible characters the later qualifier still goes.
	assert(style.Fit("Keep", { "a reason that is rather long", "rescan AH" }) == "Keep a reason that is rather long")
end

tests["an old price waits for a loading source, and the wait ends by itself"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = TooltipEnvironment(forever)
		local engine = e.jj.ItemEngine
		AddPriceAges(e)
		local broker = AddBroker(e)
		e.settings.goldPerHour = 0
		PutPriced(e, 1, 601) -- no price anywhere
		PutPriced(e, 2, 602, 1) -- a low price, a month old
		e.ages["item:602"] = 30
		local function Decide(slot)
			e.jj.MarketEngine.ClearCache()
			local sell, reason, source = engine.GetBagSlotDecision(0, slot)
			return sell, reason, source
		end
		local sell, reason, source = Decide(2)
		assert(sell and source == "auctionator", tostring(reason))

		-- The loading source may hold a newer price: the old one decides nothing yet.
		broker.ready = false
		sell, reason, source = Decide(2)
		assert(not sell and reason == "AH value loading" and source == "pending", tostring(reason))
		e.now = e.now + 60
		sell, reason, source = Decide(1)
		assert(not sell and source == "pending", tostring(reason))

		-- A source that never finishes is not waited for all session.
		e.now = e.now + 61
		sell, reason, source = Decide(2)
		assert(sell and source == "auctionator", tostring(reason))
		sell, reason, source = Decide(1)
		assert(sell and source == "no_data", tostring(reason))

		-- A new wait starts when it was ready in between.
		broker.ready = true
		Decide(1)
		broker.ready = false
		sell, reason, source = Decide(1)
		assert(not sell and source == "pending", tostring(reason))
	end
end

tests["nothing sells for want of an AH value while a price source is still loading"] = function()
	for _, forever in ipairs({ false, true }) do
		local e, tip = TooltipEnvironment(forever)
		local engine = e.jj.ItemEngine
		local broker = AddBroker(e)
		e.settings.goldPerHour = 0
		PutPriced(e, 1, 601) -- a stack nobody has a price for
		PutPriced(e, 2, 602, 1) -- a low price from another source
		PutPriced(e, 3, 603).bound = true
		e.Put(0, 4, 604, 10) -- grey
		PutPriced(e, 5, 605, 1000000)
		-- White cloth boots that are no upgrade, tradeable, no price: sold as common gear.
		PutItemOf(e, 6, 606, 4, 1, 1, 1)
		-- The same in green: kept for want of a price, loading or not.
		PutItemOf(e, 7, 607, 4, 1, 1, 2)
		for _, link in ipairs({ "item:606", "item:607" }) do
			e.items[link].equipSlot, e.items[link].level = "INVTYPE_FEET", 1
		end
		e.JustQuest = { GearScoring = { version = 1, EvaluateItem = function()
			return { status = "not_upgrade", isUpgrade = false }
		end } }
		local function Decide(slot)
			local sell, reason, source, data = engine.GetBagSlotDecision(0, slot)
			return { sell = sell, reason = reason, source = source, stale = engine.GetStaleAuctionValue(source, data) }
		end
		local function Line(slot)
			tip:SetBagItem(0, slot)
			return tip.lines[1]
		end
		local ready = {}
		for slot = 1, 7 do ready[slot] = Decide(slot) end
		assert(ready[1].sell and ready[1].reason == "no AH value, safe to sell" and ready[1].stale == "missing")
		assert(ready[6].sell and ready[6].source == "no_data" and ready[6].stale == "missing", tostring(ready[6].reason))
		assert(not ready[7].sell and ready[7].reason == "non-grey item, unknown market value", ready[7].reason)
		assert(Line(1) == ActionLine("Vendor no AH value, rescan AH"), Line(1))

		-- Still loading: what would have sold as unpriced waits, with no note to update anything.
		broker.ready = false
		e.jj.MarketEngine.ClearCache()
		for _, slot in ipairs({ 1, 6 }) do
			local got = Decide(slot)
			assert(not got.sell and got.reason == "AH value loading" and got.source == "pending" and got.stale == nil,
				slot .. ": " .. tostring(got.reason))
			assert(Line(slot) == ActionLine("Keep prices loading"), tostring(Line(slot)))
		end
		-- Every other decision stands as it was.
		for _, slot in ipairs({ 2, 3, 4, 5, 7 }) do
			local got = Decide(slot)
			assert(got.sell == ready[slot].sell and got.reason == ready[slot].reason,
				slot .. ": " .. tostring(got.reason))
		end
		assert(Decide(7).stale == nil, "nothing to update while a source is loading")
		assert(Line(7) == ActionLine("Keep unknown value"), tostring(Line(7)))
		assert(VisitMerchant(e) == "602,603,604")
		assert(#ValueNotes(e) == 0)

		-- Its prices are read and it has none for these: they sell as they did before.
		broker.ready = true
		broker.update()
		for _, slot in ipairs({ 1, 6 }) do
			local got = Decide(slot)
			assert(got.sell and got.reason == ready[slot].reason and got.source == "no_data", slot .. ": " .. tostring(got.reason))
		end
		assert(VisitMerchant(e) == "601,606")
		local notes = ValueNotes(e)
		assert(#notes == 1 and notes[1]:find(" 21 item(s) had ", 1, true), tostring(notes[1]))
	end
end

tests["closing the auction house rereads prices and repaints the bags"] = function()
	-- A scan there (one addon's, or JustFix's Scan for all) may have changed saved
	-- prices that no addon announces.
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	local repaints = 0
	e.jj.BagMarkers = { UpdateAll = function() repaints = repaints + 1 end }
	market.Initialize()
	e.prices["item:1"] = 500
	assert(market.GetPrice("item:1") == 500)
	e.prices["item:1"] = 900
	assert(market.GetPrice("item:1") == 500, "cached")
	e.Fire("AUCTION_HOUSE_SHOW")
	e.Fire("AUCTION_HOUSE_CLOSED")
	assert(market.GetPrice("item:1") == 900 and repaints == 1, "reread after closing")
	e.Fire("AUCTION_HOUSE_CLOSED")
	assert(repaints == 1, "only a close that follows an opening")
end

tests["Oribos Exchange is asked after every other source on WoW Forever, third on Retail"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		AddOribos(e, 700, 1)
		local broker = AddBroker(e)
		broker.figures["item:1"] = { 400, "scan", DAY }
		local first = forever and "bootybaybroker" or "oribos"
		local price = forever and 400 or 700
		for _, preferred in ipairs({ "auto", "tsm", "auctionator", "oneforall", "mastercraft" }) do
			AssertPrice(e, "item:1", price, first, preferred)
		end
		AssertPrice(e, "item:1", 400, "bootybaybroker", "bootybaybroker")
		AssertPrice(e, "item:1", 700, "oribos", "oribos")
		-- Nothing else has a price: it fills in.
		broker.figures["item:1"] = nil
		AssertPrice(e, "item:1", 700, "oribos")
	end
end

tests["Oribos Exchange does not answer for a source that is still loading on WoW Forever"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		AddOribos(e, 700, 1)
		local broker = AddBroker(e)
		broker.figures["item:1"] = { 5000, "scan", DAY }
		broker.ready = false
		if forever then
			AssertPrice(e, "item:1", 0, "pending")
		else
			AssertPrice(e, "item:1", 700, "oribos")
		end
		AssertPrice(e, "item:1", 700, "oribos", "oribos")
		-- One that never finishes is not waited for all session.
		e.now = e.now + 121
		AssertPrice(e, "item:1", 700, "oribos")
	end
end

tests["of two old prices Oribos Exchange's wins on WoW Forever when it is the newer one"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		AddPriceAges(e)
		AddOribos(e, 700, 9)
		e.prices["item:1"], e.ages["item:1"] = 30, 150
		AssertPrice(e, "item:1", forever and 700 or 30, forever and "oribos" or "auctionator")
		e.ages["item:1"] = 8
		AssertPrice(e, "item:1", 30, "auctionator")
	end
end

tests["Oribos Exchange prices a random-bonus version before sources with one price for all versions"] = function()
	local e = NewEnvironment(true)
	OnForeverRealm(e)
	AddPriceAges(e)
	AddOribos(e, 700, 1)
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
		[4567] = { p = 30, t = e.clock - DAY },
		[15223] = { p = 30, t = e.clock - DAY },
	} } } }
	AssertPrice(e, EAGLE_LINK, 700, "oribos")
	AssertPrice(e, EAGLE_LINK, 700, "oribos", "auctionator")
	AssertPrice(e, EAGLE_LINK, 30, "mastercraft", "mastercraft")
	AssertPrice(e, PLAIN_LINK, 30, "mastercraft")
	-- The scan's own price for this very version still comes first, until it is old.
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = OneForAllScan(e) } }
	AssertPrice(e, EAGLE_LINK, 2368, "oneforall")
	e.OneForAllDB.ahScan["?-Alliance"] = OneForAllScan(e, 30)
	AssertPrice(e, EAGLE_LINK, 700, "oribos")
end

tests["an old Oribos Exchange price asks for no update when a recent reading did not list the item"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		AddPriceAges(e)
		AddOribos(e, 30, 9)
		assert(State(e, "item:1") == "old")
		SeeReferenceItems(e, 5, 1)
		local state, why = State(e, "item:1")
		assert(state == (not forever and "old" or nil), tostring(state))
		assert(why:find("price is 9 days old", 1, true), why)
		-- An old price of the player's own still asks.
		e.prices["item:1"], e.ages["item:1"] = 500, 8
		assert(State(e, "item:1") == "old")
	end
end

tests["BootyBayBroker's word that its prices changed clears the price cache and repaints the bags"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	e.Auctionator = nil
	local repaints = 0
	e.jj.BagMarkers = { UpdateAll = function() repaints = repaints + 1 end }
	-- It can load after JustJunk has started: it is found when a price is next asked.
	market.Initialize()
	assert(market.GetPrice(PLAIN_LINK) == 0)
	local broker = AddBroker(e)
	broker.ready = false
	assert(market.GetPrice(PLAIN_LINK) == 0)
	assert(broker.registrations == 1 and repaints == 0)
	broker.ready = true
	broker.figures[PLAIN_LINK] = { 4200, "scan", DAY }
	broker.update()
	assert(repaints == 1)
	assert(market.GetPrice(PLAIN_LINK) == 4200)
	-- A kept answer stands until it says prices changed.
	broker.figures[PLAIN_LINK] = { 9000, "scan", DAY }
	assert(market.GetPrice(PLAIN_LINK) == 4200)
	broker.update()
	assert(market.GetPrice(PLAIN_LINK) == 9000 and repaints == 2)
	assert(broker.registrations == 1, "registered once")
	-- A repaint that fails does not reach BootyBayBroker.
	e.jj.BagMarkers.UpdateAll = function() error("no bags") end
	broker.update()
	e.jj.BagMarkers = nil
	broker.update()
end

tests["gear BootyBayBroker has no figure for by version is priced by the item's own figure, and says so"] = function()
	local e = NewEnvironment(true)
	local market = e.jj.MarketEngine
	e.Auctionator = nil
	local broker = AddBroker(e)
	-- This version has a figure of its own: that one, and the item ID is not asked.
	broker.figures[EAGLE_LINK] = { 2400, "scan", DAY }
	broker.figures[15223] = { 700, "delivered", 2 * DAY }
	AssertPrice(e, EAGLE_LINK, 2400, "bootybaybroker")
	local state, why = State(e, EAGLE_LINK)
	assert(state == "fresh" and why == "price is 1 days old", tostring(why))
	for _, asked in ipairs(broker.asked) do assert(asked == EAGLE_LINK, tostring(asked)) end
	-- No figure for this version: the item's own, across its versions, with its own age.
	broker.figures[EAGLE_LINK] = nil
	AssertPrice(e, EAGLE_LINK, 700, "bootybaybroker")
	local price, note = market.SOURCES.bootybaybroker.price(EAGLE_LINK)
	assert(price == 700 and note == "the item's own figure, not this version's", tostring(note))
	state, why = State(e, EAGLE_LINK)
	assert(state == "fresh" and why == "price is 2 days old, the item's own figure, not this version's", tostring(why))
	broker.figures[15223] = { 700, "delivered", 9 * DAY }
	assert(State(e, EAGLE_LINK) == "old")
	-- A random suffix names a version as bonus IDs do.
	broker.figures[9845] = { 310, "scan" }
	AssertPrice(e, BEAR_LINK, 310, "bootybaybroker")
	state, why = State(e, BEAR_LINK)
	assert(state == "fresh" and why == "price age unknown, the item's own figure, not this version's", tostring(why))
	-- A link that names no version is answered as its item ID is: not asked twice.
	broker.asked = {}
	broker.figures[4567] = { 55, "scan", DAY }
	AssertPrice(e, PLAIN_LINK, 0, "no_data")
	assert(#broker.asked == 1 and broker.asked[1] == PLAIN_LINK)
	price, note = market.SOURCES.bootybaybroker.price(PLAIN_LINK)
	assert(price == 0 and note == nil)
end

tests["BootyBayBroker is asked last, first when preferred, and its fresh price beats an old one"] = function()
	local e = NewEnvironment(true)
	OnForeverRealm(e)
	AddPriceAges(e)
	local broker = AddBroker(e)
	e.OneForAllDB = { ahScan = { ["?-Alliance"] = OneForAllScan(e) } }
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
		[4567] = { p = 800, t = e.clock - DAY },
	} } } }
	broker.figures[PLAIN_LINK] = { 4200, "scan", DAY }
	e.prices[PLAIN_LINK] = 1000
	AssertPrice(e, PLAIN_LINK, 1000, "auctionator")
	e.prices[PLAIN_LINK] = nil
	AssertPrice(e, PLAIN_LINK, 900, "oneforall")
	e.OneForAllDB = nil
	AssertPrice(e, PLAIN_LINK, 800, "mastercraft")
	e.MastercraftDB.prices["us-normal-Alliance"].items[4567].gone = true
	AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker")
	e.MastercraftDB = nil
	AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker")
	e.prices[PLAIN_LINK] = 1000
	AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker", "bootybaybroker")
	for _, preferred in ipairs({ "tsm", "auctionator", "oribos", "oneforall", "mastercraft" }) do
		AssertPrice(e, PLAIN_LINK, 1000, "auctionator", preferred)
	end
	e.ages[PLAIN_LINK] = 30
	AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker")
	broker.figures[PLAIN_LINK] = { 4200, "scan", 30 * DAY }
	AssertPrice(e, PLAIN_LINK, 1000, "auctionator")
	AssertPrice(e, PLAIN_LINK, 4200, "bootybaybroker", "bootybaybroker")
end

tests["a recent delivered BootyBayBroker reading settles a missing price for any item"] = function()
	for _, forever in ipairs({ false, true }) do
		local e = NewEnvironment(forever)
		local market = e.jj.MarketEngine
		local broker = AddBroker(e)
		assert(State(e, "item:1") == "missing", "no reading known")
		-- A commodity that is always traded has a delivered figure a few days old.
		broker.figures[2589] = { 40, "delivered", 2 * DAY }
		local state, why = State(e, "item:1")
		assert(state == nil and why == "no price after a recent scan", tostring(why))
		assert(State(e, PLAIN_LINK) == nil, "every kind of item")
		broker.figures[2589] = { 40, "delivered", 7 * DAY }
		assert(State(e, "item:1") == nil, "seven days is still recent")
		-- The next of the few is asked where the first tells nothing.
		for _, figure in ipairs({ { 40, "delivered", 8 * DAY }, { 40, "delivered" }, { 40, "scan", DAY },
			{ 40, "delivered", "new" }, { 40, "delivered", -1 }, { "40", "delivered", DAY } }) do
			broker.figures[2589] = figure
			broker.figures[10940] = nil
			assert(State(e, "item:1") == "missing", tostring(figure[3]))
			broker.figures[10940] = { 90, "delivered", DAY }
			assert(State(e, "item:1") == nil, tostring(figure[3]))
		end
		-- The answer is kept for a few seconds: a tooltip does not ask for it each time.
		broker.figures[2589], broker.figures[10940] = { 40, "delivered", DAY }, nil
		market.ClearCache()
		assert(market.GetValueState("item:1") == nil)
		broker.asked = {}
		assert(market.GetValueState("item:1") == nil and market.GetValueState("item:2") == nil)
		for _, asked in ipairs(broker.asked) do assert(asked ~= 2589, "asked again") end
		-- A failing call tells nothing, and updating would not help it.
		broker.api.GetItemPrice = function() error("not ready") end
		assert(State(e, "item:1") == nil and select(2, State(e, "item:1")) == "a price source failed to answer")
		-- It is not asked when it is not installed.
		e.BootyBayBrokerAPI = nil
		assert(State(e, "item:1") == "missing")
		e.Auctionator = nil
		assert(State(e, "item:1") == nil, "nothing installed")
	end
end

tests["the tooltip note and the merchant line follow BootyBayBroker like any other source"] = function()
	for _, forever in ipairs({ false, true }) do
		local e, tip = TooltipEnvironment(forever)
		e.Auctionator = nil
		local broker = AddBroker(e)
		e.settings.goldPerHour = 0
		PutPriced(e, 1, 601)
		PutPriced(e, 2, 602)
		broker.figures["item:602"] = { 1, "scan", 30 * DAY }
		local function Line(slot)
			tip:SetBagItem(0, slot)
			return tip.lines[1]
		end
		assert(Line(1) == ActionLine("Keep no AH scan yet"), Line(1))
		assert(Line(2) == ActionLine("Vendor not worth AH, rescan AH"), Line(2))
		-- Not ready: nothing sells for want of a value it may still have, and no note.
		broker.ready = false
		e.jj.MarketEngine.ClearCache()
		assert(Line(1) == ActionLine("Keep prices loading"), Line(1))
		assert(Line(2) == ActionLine("Keep prices loading"), Line(2))
		-- Ready, with a recent delivered reading: the unlisted item is no longer flagged.
		broker.ready = true
		broker.figures[2589] = { 40, "delivered", DAY }
		e.jj.MarketEngine.ClearCache()
		assert(Line(1) == ActionLine("Vendor no AH value"), Line(1))
		assert(Line(2) == ActionLine("Vendor not worth AH, rescan AH"), Line(2))
		local sold = VisitMerchant(e)
		assert(sold == "601,602", sold)
		local notes = ValueNotes(e)
		assert(#notes == 1 and notes[1]:find(" 20 item(s) had ", 1, true), notes[1])
		for _, message in ipairs(e.messages) do
			assert(not tostring(message):find("BootyBayBroker", 1, true), "names no addon: " .. tostring(message))
		end
	end
end

tests["the price source setting offers every price source"] = function()
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	local option = e.jj.ConfigUI.CreateSellingOptions().args.behavior.args.preferredPricingSource
	for _, id in ipairs({ "auto", "tsm", "auctionator", "oribos", "oneforall", "mastercraft", "bootybaybroker" }) do
		assert(type(option.values[id]) == "string", id)
	end
	option.set({}, "bootybaybroker")
	assert(e.settings.preferredPricingSource == "bootybaybroker" and option.get() == "bootybaybroker")
	-- /jj status and /jj inspect pricing list each of them.
	e.messages = {}
	e.SlashCmdList.JUSTJUNK("status")
	e.SlashCmdList.JUSTJUNK("inspect pricing " .. PLAIN_LINK)
	local shown = {}
	for index, message in ipairs(e.messages) do shown[index] = tostring(message) end
	local text = table.concat(shown, "\n")
	for _, name in ipairs({ "TSM", "Auctionator", "Oribos Exchange", "OneForAll", "Mastercraft", "BootyBayBroker" }) do
		local _, count = text:gsub(name .. ": ", "")
		assert(count >= 2, name .. " listed " .. count .. " time(s)")
	end
end

tests["inspect pricing reports an item it can't identify"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.messages = {}
	e.SlashCmdList.JUSTJUNK("inspect pricing Linen Cloth")
	local count, last = #e.messages, tostring(e.messages[#e.messages])
	assert(count == 1 and last:find("Unable to resolve item input: Linen Cloth", 1, true), count .. " " .. last)
end

local function IsHidden(node)
	local hidden = node.hidden
	if type(hidden) == "function" then hidden = hidden({}) end
	return hidden == true
end

tests["Show Advanced Settings is registered above the tabs and survives the tiers"] = function()
	local e = NewEnvironment()
	local registered
	e.LibStub = function(name)
		if name == "AceConfigRegistry-3.0" then
			return { RegisterOptionsTable = function(_, app, options) if app == "JustJunk" then registered = options end end }
		elseif name == "AceConfigDialog-3.0" then
			return { AddToBlizOptions = function() end }
		end
	end
	LoadRealConfig(e)
	assert(registered and registered.childGroups == "tab", "options registered as tabs")
	local toggle = registered.args.showAdvanced
	assert(toggle and toggle.type == "toggle" and toggle.width == "full", "toggle at the root, drawn above the tabs")
	assert(not IsHidden(toggle), "toggle shown in simple mode")
	assert(registered.args.general.args.main.args.showAdvanced == nil, "not among the Main Controls")
end

tests["settings panel shows the basics and hides the rest until Show Advanced Settings is on"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	local tabs = { general = e.jj.ConfigUI.CreateGeneralOptions(), selling = e.jj.ConfigUI.CreateSellingOptions() }
	e.jj.ConfigUI.ApplyTiers(tabs)
	local general, selling = tabs.general.args, tabs.selling.args
	local basic = {
		general.main, general.main.args.enabled, general.main.args.merchantEnabled,
		general.interface, general.interface.args.minimapButton, general.interface.args.sellMarkerStyle,
		general.interface.args.showDecisionTooltips, general.interface.args.showAuctionValue,
		general.lootAlert, general.lootAlert.args.lootAlert, general.lootAlert.args.lootAlertMinimum,
		selling.behavior, selling.behavior.args.sellGreyJunk, selling.behavior.args.replaceJunkWhenFull,
		selling.behavior.args.cleanupJunk, selling.behavior.args.enableGear,
		selling.behavior.args.keepCraftingMaterials,
	}
	local advanced = {
		general.interface.args.showBankButton, selling.behavior.args.preferredPricingSource,
		selling.behavior.args.cleanupValuePercent, selling.behavior.args.cleanupGreyStacks,
		selling.gear.args.maxGearQuality, selling.gear.args.gearKeepAbove, selling.gear.args.keepGreensForDisenchanting,
		selling.tradegoods.args.enableTradeGoods, selling.tradegoods.args.levelingMaterialsOnly,
		selling.gear, selling.tradegoods, selling.consumables, selling.recipes, selling.overrides, selling.logistics,
	}
	for index, node in ipairs(basic) do assert(not IsHidden(node), "basic " .. index .. " hidden") end
	for index, node in ipairs(advanced) do assert(IsHidden(node), "advanced " .. index .. " shown") end
	-- Removed settings are gone from the panel.
	assert(general.main.args.merchantDelay == nil and general.debug == nil)
	assert(general.interface.args.autoSortBags == nil and selling.behavior.args.proactiveCleanup == nil)
	assert(selling.gear.args.protectEquipmentSets == nil)
	-- Simple mode is one Selling box: the gear and materials switches moved into it, once.
	assert(selling.gear.args.enableGear == nil and selling.tradegoods.args.keepCraftingMaterials == nil)
	assert(selling.behavior.name == "Selling" and selling.behavior.args.enableGear.name == "Enable Gear")
	assert(IsHidden(selling.gear.args.foreverScoring), "gear scoring note follows the advanced Gear box")
	selling.behavior.args.enableGear.set({}, false)
	selling.behavior.args.keepCraftingMaterials.set({}, false)
	assert(e.settings.enableGear == false and e.settings.keepCraftingMaterials == false)
	assert(selling.tradegoods.args.levelingMaterialsOnly.disabled() == true)
	selling.behavior.args.enableGear.set({}, true)
	selling.behavior.args.keepCraftingMaterials.set({}, true)
	assert(selling.behavior.args.enableGear.get() == true and selling.behavior.args.keepCraftingMaterials.get() == true)

	-- The switch changes the panel, not JustJunk: it sits above the tabs, apart from the settings.
	assert(general.main.args.showAdvanced == nil, "not among the Main Controls")
	local toggle = e.jj.ConfigUI.CreateAdvancedToggle()
	assert(toggle.type == "toggle" and toggle.width == "full" and not IsHidden(toggle))
	toggle.set({}, true)
	assert(e.jj.db.global.showAdvanced == true and toggle.get() == true)
	for index, node in ipairs(advanced) do assert(not IsHidden(node), "advanced " .. index .. " still hidden") end
	-- A control's own hidden rule still applies: WoW Forever has no warband bank.
	local warband = general.interface.args.bankPullWarband
	assert(IsHidden(warband) == e.jj.IS_FOREVER)
	e.jj.ConfigModule.Set(nil, "showBankButton", false)
	assert(not (warband.disabled and warband.disabled()), "the minimap button and /jj bank use it too")
	e.jj.ConfigModule.Set(nil, "showBankButton", true)
	assert(IsHidden(selling.gear.args.foreverScoring) == not e.jj.IS_FOREVER)
	assert(e.jj.ConfigModule.Get("merchant", "cleanupValuePercent") == 5, "tiers never change a saved value")
end

tests["bag marker setting migrates the old show-markers switch once"] = function()
	for _, case in ipairs({
		{ show = false, style = "coinGlow", expected = "off" },
		{ show = true, style = "coinDim", expected = "coinDim" },
		{ show = nil, style = nil, expected = "coin" },
	}) do
		for _, shape in ipairs({ "flat", "profiles" }) do
			local e = NewEnvironment()
			local merchant = { showSellMarkers = case.show, sellMarkerStyle = case.style }
			if shape == "flat" then
				e.JustJunkDB = { merchant = merchant }
			else
				e.JustJunkDB = { profiles = { Default = { merchant = merchant } } }
				e.LibStub = function(name)
					if name ~= "AceDB-3.0" then return nil end
					return { New = function(_, svName, defaults)
						local db = { profile = e[svName].profiles.Default, global = {} }
						e.jj.Utils.TableMerge(db.profile, defaults.profile)
						return db
					end }
				end
			end
			LoadRealConfig(e)
			assert(merchant.showSellMarkers == nil, shape)
			assert(e.jj.ConfigModule.Get("merchant", "sellMarkerStyle") == case.expected, shape .. " " .. case.expected)
			local option = e.jj.ConfigUI.CreateGeneralOptions().args.interface.args.sellMarkerStyle
			assert(option.get() == case.expected, shape)
		end
	end
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.Load("BagMarkers")
	local option = e.jj.ConfigUI.CreateGeneralOptions().args.interface.args.sellMarkerStyle
	option.set({}, "off")
	assert(e.settings.sellMarkerStyle == "off" and e.settings.showSellMarkers == nil)
	assert(e.jj.BagMarkers.GetDebugSnapshot().markersEnabled == false)
	option.set({}, "coinGlow")
	local snapshot = e.jj.BagMarkers.GetDebugSnapshot()
	assert(snapshot.markersEnabled == true and snapshot.markerStyle == "coinGlow")
	e.jj.ConfigModule.Set("merchant", "enabled", false)
	assert(e.jj.BagMarkers.GetDebugSnapshot().markersEnabled == false, "markers follow merchant automation")
end

tests["equipment set items are always protected, even with an old saved opt-out"] = function()
	local e = NewEnvironment()
	e.settings.protectEquipmentSets = false
	e.Put(0, 1, 1, 10)
	assert(e.jj.ItemEngine.ShouldSellBagSlot(0, 1), "grey sells when not in a set")
	e = NewEnvironment()
	e.settings.protectEquipmentSets = false
	e.Put(0, 1, 1, 10)
	e.setItems[1] = 1
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1))
	assert(not e.jj.ItemEngine.FindLowestValueJunkForLoot(e.AddLoot(2, 100), 1))
end

-- Bags of food, drink, potions and bandages, in slot order:
-- { item, count, required level, item level, use spell, { subClass, vendor, maxStack } }.
local function Provisions(level, entries, forever, skills)
	local e, Decide = LeanCharacter(skills or {}, {}, forever)
	e.level = level
	e.settings.keepCraftingMaterials = false -- cloth bandages are First Aid materials too
	for slot, entry in ipairs(entries) do
		local options = entry[6] or {}
		local _, item = PutItemOf(e, slot, entry[1], 0, options.subClass or 5, options.vendor or 5, 1, nil, entry[2])
		item.reqLevel, item.itemLevel, item.useSpell = entry[3], entry[4], entry[5]
		item.maxStack = options.maxStack or 20
	end
	return e, Decide
end

-- Which slots sell, with Lean Bags off and then on.
local function AssertProvisions(name, entries, level, wantSold, forever, skills)
	for _, lean in ipairs({ false, true }) do
		local e, Decide = Provisions(level, entries, forever, skills)
		e.settings.leanBags = lean
		local sold = {}
		for slot = 1, #entries do if Decide(slot) then sold[#sold + 1] = slot end end
		assert(table.concat(sold, ",") == wantSold, name .. (lean and " (lean)" or "") .. ": sold " .. table.concat(sold, ","))
	end
end

tests["a few of a better food, drink or potion do not make a stack of the last tier sell"] = function()
	local POTION = { subClass = 1, maxStack = 5 }
	for _, forever in ipairs({ true, false }) do
		AssertProvisions("one drink", { { 1205, 20, 15, 25, "Drink" }, { 1645, 1, 25, 35, "Drink" } }, 26, "", forever)
		AssertProvisions("nine drinks", { { 1205, 20, 15, 25, "Drink" }, { 1645, 9, 25, 35, "Drink" } }, 26, "", forever)
		AssertProvisions("ten drinks", { { 1205, 20, 15, 25, "Drink" }, { 1645, 10, 25, 35, "Drink" } }, 26, "1", forever)
		AssertProvisions("ten of two better drinks", { { 1205, 20, 5, 15, "Drink" }, { 1645, 5, 15, 25, "Drink" },
			{ 1708, 5, 25, 35, "Drink" } }, 20, "", forever) -- one is for a later level
		AssertProvisions("two better drinks near your level", { { 1205, 20, 5, 15, "Drink" }, { 1645, 5, 15, 25, "Drink" },
			{ 1708, 5, 25, 35, "Drink" } }, 25 - 1, "", forever)
		AssertProvisions("one potion", { { 858, 5, 3, 13, "Healing Potion", POTION },
			{ 929, 1, 12, 22, "Healing Potion", POTION } }, 22, "", forever)
		AssertProvisions("three potions", { { 858, 5, 3, 13, "Healing Potion", POTION },
			{ 929, 3, 12, 22, "Healing Potion", POTION } }, 22, "1", forever)
	end
end

tests["a stack is not sold for leftovers that are sold as well"] = function()
	local e, Decide = Provisions(26, { { 1205, 20, 5, 15, "Drink" }, { 1645, 5, 15, 25, "Drink" }, { 1708, 5, 25, 35, "Drink" } }, true)
	assert(Decide(1) and not Decide(2) and not Decide(3), "ten better ones, all kept")
	e.settings.leanBags = true
	e.now = e.now + 5
	assert(not Decide(1) and Decide(2) and not Decide(3), "only the leftover goes")
end

tests["what goes itself lets nothing else go, whatever the slot order"] = function()
	local POTION = { subClass = 1, maxStack = 5 }
	local cases = {
		{ "leftovers", 50, { { 1179, 8, 5, 15, "Drink" }, { 1205, 4, 15, 25, "Drink" }, { 1708, 2, 25, 35, "Drink" },
			{ 1645, 2, 35, 45, "Drink" } }, true, { [1708] = true } },
		{ "potions of two stack sizes", 56, { { 287968, 20, 5, 15, "Restore Mana", { subClass = 1 } },
			{ 3827, 5, 22, 32, "Restore Mana", POTION }, { 13443, 5, 41, 51, "Restore Mana", POTION } }, false, { [3827] = true } },
	}
	for _, case in ipairs(cases) do
		for _, reversed in ipairs({ false, true }) do
			local entries = {}
			for i, entry in ipairs(case[3]) do entries[reversed and #case[3] + 1 - i or i] = entry end
			local e, Decide = Provisions(case[2], entries, true)
			e.settings.leanBags = case[4]
			for slot, entry in ipairs(entries) do
				assert(Decide(slot) == (case[5][entry[1]] or false), case[1] .. ": " .. entry[1])
			end
		end
	end
end

tests["split stacks count together, and levels that disagree rank nothing"] = function()
	AssertProvisions("two stacks beside two", { { 1205, 20, 15, 25, "Drink" }, { 1205, 20, 15, 25, "Drink" },
		{ 290001, 15, 15, 25, "Drink" }, { 290001, 15, 15, 25, "Drink" } }, 30, "3,4", true)
	AssertProvisions("higher required level, lower item level", { { 1205, 20, 15, 35, "Drink" },
		{ 1645, 20, 25, 30, "Drink" } }, 30, "", true)
end

tests["a stronger food of the same required level does not make one outgrown"] = function()
	local e, Decide = Provisions(26, { { 1205, 20, 15, 20, "Drink" }, { 1645, 20, 15, 25, "Drink" } }, true)
	e.prices["item:1205"] = 60 -- 54c each: over the usual 50c, far below what an outgrown one needs
	assert(not Decide(1), "worth auctioning")
	e.now = e.now + 5
	e.items["item:1645"].reqLevel = 25
	assert(Decide(1), "outgrown")
end

tests["the last of an outgrown drink stays beside fewer of a better one"] = function()
	AssertProvisions("nine beside one", { { 1205, 9, 15, 25, "Drink" }, { 1645, 1, 25, 35, "Drink" } }, 26, "")
end

tests["conjured food and water, which vanish, do not make bought supplies sell"] = function()
	local CONJURED = { vendor = 0 }
	for _, forever in ipairs({ true, false }) do
		for _, count in ipairs({ 2, 20 }) do
			AssertProvisions("water", { { 1205, 20, 15, 25, "Drink" }, { 3772, count, 35, 45, "Drink", CONJURED } }, 37, "", forever)
		end
		AssertProvisions("a few bought", { { 1205, 4, 15, 25, "Drink" }, { 3772, 20, 35, 45, "Drink", CONJURED } }, 46, "", forever)
	end
end

local FIRST_AID = 129
tests["bandages are ranked by the First Aid skill they need, not by the size of the stack"] = function()
	local B = { subClass = 7 }
	local function Bandage(id, count, itemLevel) return { id, count, 0, itemLevel or 1, "First Aid", B } end
	local function Check(name, skill, wantSold, ...) AssertProvisions(name, { ... }, 35, wantSold, true, { [FIRST_AID] = skill }) end
	Check("a few better ones", 160, "", Bandage(1251, 20), Bandage(6451, 5))
	Check("enough better ones", 160, "1", Bandage(1251, 20), Bandage(6451, 10))
	Check("more of the worse", 160, "2", Bandage(6451, 10), Bandage(1251, 20))
	Check("not usable yet", 100, "", Bandage(6450, 5), Bandage(14530, 20, 58))
	Check("battleground bandage", 225, "", Bandage(14529, 20, 52), { 19066, 20, 45, 55, "First Aid", B })
	-- Retail has no such list: levels that say nothing leave both.
	AssertProvisions("no ranks", { Bandage(1251, 20), Bandage(6451, 10) }, 35, "", false)
end

tests["the only bandages are kept whatever subclass they are filed under"] = function()
	local _, Decide = Provisions(60, { { 232433, 20, 50, 70, "Erste Hilfe", { subClass = 8 } } }, true, { [FIRST_AID] = 300 })
	local sell, reason = Decide(1)
	assert(not sell and reason == "best of its type", tostring(reason))
end

tests["a strong potion or food with a low level requirement is not outgrown by a weaker one"] = function()
	local P = { subClass = 1, maxStack = 5 }
	AssertProvisions("potion", { { 288896, 5, 1, 30, "Healing Potion", P }, { 929, 5, 12, 22, "Healing Potion", P } }, 30, "", true)
	-- 1710 has the higher item level and heals less.
	AssertProvisions("close item levels", { { 288896, 5, 1, 30, "Healing Potion", P }, { 1710, 5, 21, 31, "Healing Potion", P } }, 30, "", true)
	AssertProvisions("food", { { 6807, 20, 0, 35, "Food" }, { 117, 20, 1, 5, "Food" } }, 20, "", true)
	AssertProvisions("levels that agree", { { 117, 20, 1, 5, "Food" }, { 2287, 20, 5, 15, "Food" } }, 20, "1", true)
end

tests["food outgrown by a level gained is judged at the new level at once"] = function()
	local e, Decide = Provisions(24, { { 1205, 20, 5, 15, "Drink" }, { 1645, 20, 25, 35, "Drink" } }, true)
	assert(not Decide(1))
	e.level = 25
	assert(Decide(1), "still judged at the old level")
end

tests["unopened items that hold loot are kept"] = function()
	for _, forever in ipairs({ true, false }) do
		local e = NewEnvironment(forever)
		local slot = PutItemOf(e, 1, 5523, 7, 11, 15, 1, nil, 1)
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "a plain one sells")
		slot.hasLoot = true
		local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
		assert(not sell and reason == "unopened, may hold loot", tostring(reason))
		e.settings.forceSellItems[5523] = true
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "your own mark still sells it")
		e = NewEnvironment(forever)
		e.Put(0, 1, 1, 10).hasLoot = true
		assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "a grey still sells")
	end
end

tests["lean bags keeps the rod for the next runed rod"] = function()
	for _, case in ipairs({ { 6217, 1, true }, { 6338, 110, true }, { 6338, 300, false } }) do
		local e, Decide = LeanCharacter({ [333] = case[2] }, { { case[1], 7, 7, 1 } })
		e.items["item:" .. case[1]].maxStack = 1
		e.settings.leanBags = true
		local sell, reason = Decide(1)
		assert(sell ~= case[3], case[1] .. " at " .. case[2] .. ": " .. tostring(reason))
	end
end

tests["companion pets filed as consumables are kept"] = function()
	for _, id in ipairs({ 11825, 11826 }) do
		local e = NewEnvironment(true)
		PutItemOf(e, 1, id, 0, 14, 2500, 1, nil, 1)
		assert(not e.jj.ItemEngine.GetBagSlotDecision(0, 1), id)
	end
end

tests["Auctionator's price for another version of a piece of gear gives way to one for this version"] = function()
	for _, preferred in ipairs({ "auto", "auctionator" }) do
		local e = NewEnvironment(true)
		local link = "item:9770::::::771:"
		local exact = false
		local api = e.Auctionator.API.v1
		api.GetAuctionPriceByItemLink = function() return 1900 end
		api.GetAuctionPriceByItemID = function() return 1900 end
		api.GetAuctionAgeByItemLink = function() end
		api.GetAuctionAgeByItemID = function() return 0 end
		api.IsAuctionDataExactByItemLink = function(caller) assert(caller == "JustJunk") return exact end
		e.C_Item.GetItemInfoInstant = function() return 9770, "Weapon", "Staff", "INVTYPE_2HWEAPON", 1, 2, 10 end
		local price, source
		for _, days in ipairs({ 10, 0 }) do -- both prices old, then only one
			AddOribos(e, 84800, days)
			e.jj.MarketEngine.ClearCache()
			price, source = e.jj.MarketEngine.GetPrice(link, preferred)
			assert(price == 84800 and source == "oribos", preferred .. " " .. days .. ": " .. tostring(source))
		end
		exact = true
		e.jj.MarketEngine.ClearCache()
		price, source = e.jj.MarketEngine.GetPrice(link, preferred)
		assert(price == 1900 and source == "auctionator", preferred .. " exact: " .. tostring(source))
		-- With nothing else to ask it is still the price, as fresh as its reading.
		exact, e.OEMarketInfo = false, nil
		e.jj.MarketEngine.ClearCache()
		assert(e.jj.MarketEngine.GetPrice(link, preferred) == 1900)
		assert(e.jj.MarketEngine.GetValueState(link, preferred) == "fresh", "a new scan would tell no more")
	end
end

tests["of prices for any version of a piece of gear, the highest known one counts"] = function()
	-- { price, days } each; Auctionator and Mastercraft (and the broker, asked by item ID) cover
	-- any version, OneForAll and Oribos Exchange this one.
	local cases = {
		{ "a higher one seen today", { auctionator = { 50000, 0 }, mastercraft = { 200, 6 } }, 50000, "auctionator" },
		{ "the broker's item figure", { auctionator = { 50000, 0 }, broker = { 200, 3 } }, 50000, "auctionator" },
		{ "an old lower one of this version", { auctionator = { 50000, 0 }, oneforall = { 200, 10 } }, 50000, "auctionator" },
		{ "an old higher one of this version", { auctionator = { 200, 0 }, mastercraft = { 200, 1 }, oribos = { 84800, 10 } }, 84800, "oribos" },
		{ "a fresh one of this version", { auctionator = { 50000, 0 }, oneforall = { 200, 1 } }, 200, "oneforall" },
		{ "a fresh one asked last", { mastercraft = { 50000, 0 }, oribos = { 200, 1 } }, 200, "oribos" },
		{ "all old, a lower one last", { auctionator = { 50000, 20 }, oribos = { 200, 10 } }, 50000, "auctionator" },
	}
	for _, case in ipairs(cases) do
		local e = NewEnvironment(true)
		OnForeverRealm(e)
		e.C_Item.GetItemInfoInstant = function() return 15223, "Weapon", "Staff", "INVTYPE_2HWEAPON", 1, 2, 10 end
		local has = case[2]
		local api = e.Auctionator.API.v1
		if has.auctionator then
			api.GetAuctionPriceByItemLink = function() return has.auctionator[1] end
			api.GetAuctionAgeByItemLink = function() end
			api.GetAuctionAgeByItemID = function() return has.auctionator[2] end
			api.IsAuctionDataExactByItemLink = function() return false end
		else
			e.Auctionator = nil
		end
		if has.mastercraft then
			e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
				[15223] = { p = has.mastercraft[1], t = e.clock - has.mastercraft[2] * DAY } } } } }
		end
		if has.oneforall then
			e.OneForAllDB = { ahScan = { ["?-Alliance"] = { t = e.clock - has.oneforall[2] * DAY, var = { [EAGLE_KEY] = has.oneforall[1] } } } }
		end
		if has.oribos then AddOribos(e, has.oribos[1], has.oribos[2]) end
		if has.broker then AddBroker(e).figures[15223] = { has.broker[1], "scan", has.broker[2] * DAY } end
		local price, source = e.jj.MarketEngine.GetPrice(EAGLE_LINK)
		assert(price == case[3] and source == case[4], case[1] .. ": " .. tostring(price) .. " " .. tostring(source))
	end
end

tests["a price is only for any version when the item is gear and its link names one"] = function()
	local function Env()
		local e = NewEnvironment(true)
		OnForeverRealm(e)
		return e
	end
	local e = Env() -- a trade good with a bonus ID in its link
	e.C_Item.GetItemInfoInstant = function() return 15223, "Tradeskill", "Cloth", "", 1, 7, 5 end
	e.Auctionator.API.v1.GetAuctionPriceByItemLink = function() return 200 end
	e.Auctionator.API.v1.IsAuctionDataExactByItemLink = function() return false end
	AddOribos(e, 50000, 10)
	AssertPrice(e, EAGLE_LINK, 200, "auctionator")
	e.Auctionator = nil
	AddBroker(e).figures[15223] = { 200, "scan", DAY }
	AssertPrice(e, EAGLE_LINK, 200, "bootybaybroker")

	e = Env() -- a weapon with nothing in its link
	e.C_Item.GetItemInfoInstant = function() return 15223, "Weapon", "Staff", "INVTYPE_2HWEAPON", 1, 2, 10 end
	e.Auctionator = nil
	e.MastercraftDB = { pricesUnitFixed = true, prices = { ["us-normal-Alliance"] = { items = {
		[15223] = { p = 200, t = e.clock - DAY } } } } }
	AddOribos(e, 50000, 10)
	AssertPrice(e, "item:15223", 200, "mastercraft")
end

tests["nothing sells for want of a price while no price addon has read an auction house"] = function()
	for _, forever in ipairs({ true, false }) do
		for _, scanned in ipairs({ false, true }) do
			local e = NewEnvironment(forever)
			e.neverScanned = not scanned
			PutItemOf(e, 1, 12363, 7, 16, 500, 2, nil, 20)
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(sell == scanned, tostring(reason))
			assert(scanned or reason == "no auction house scan yet", tostring(reason))
		end
		local e = NewEnvironment(forever)
		e.Auctionator.API.v1.GetAuctionPriceByItemID = function(_, id) return id == 2589 and 40 or nil end
		PutItemOf(e, 1, 12363, 7, 16, 500, 2, nil, 20)
		assert(not e.jj.ItemEngine.GetBagSlotDecision(0, 1), "one posting is not a scan")
	end
end

tests["an unpriced tradeable green nobody could price is kept, white gear is not"] = function()
	for _, case in ipairs({ { 2, false }, { 1, true } }) do
		for _, forever in ipairs({ true, false }) do
			local e = NewEnvironment(forever)
			e.Auctionator = nil
			e.UnitClass = function() return "Priest", "PRIEST", 5 end
			local _, item = PutItemOf(e, 1, 4835, 4, 3, 2100, case[1], nil, 1) -- mail
			item.equipSlot, item.maxStack = "INVTYPE_SHOULDER", 1
			local sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
			assert(sell == case[2], "quality " .. case[1] .. ": " .. tostring(reason))
			OnForeverRealm(e)
			e.C_Item.GetItemInfoInstant = function() return 4835, "Armor", "Mail", "INVTYPE_SHOULDER", 1, 4, 3 end
			e.OneForAllDB = { ahScan = { ["Other-Alliance"] = {} } }
			e.jj.MarketEngine.ClearCache()
			assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1) == case[2], "only another realm was scanned")
			e.OneForAllDB.ahScan["?-Alliance"] = { t = e.clock - 20 * DAY }
			e.jj.MarketEngine.ClearCache()
			assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "this one was, long ago")
		end
	end
end

tests["Make Room does not offer to destroy junk for loot that fits a partial stack"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 10)
	local stack = e.Put(0, 2, 2, 10, 5, 2, 20)
	local link = e.AddLoot(2, 100, 1)
	local Find = e.jj.ItemEngine.FindLowestValueJunkForLoot
	local junk, reason = Find(link, 15)
	assert(not junk and reason == e.jj.ItemEngine.FREE_SLOT_REASON, tostring(reason))
	assert(Find(link, 16), "one too many")
	stack.isLocked = true
	assert(Find(link, 1), "a locked stack takes nothing")
	stack.isLocked, stack.stackCount = nil, 20
	assert(Find(link, 1), "a full stack")
end

-- A Retail character with no gear scorer; worn is { [slot] = { level, equip slot } }.
local function RetailWearing(worn, average)
	local e = NewEnvironment(false)
	e.equipped = {}
	e.GetAverageItemLevel = function() return average end
	local levels = {}
	for slot, piece in pairs(worn) do
		local link = "item:" .. (900 + slot)
		e.equipped[slot], levels[slot] = link, piece[1]
		e.items[link] = { id = 900 + slot, vendor = 1, quality = 3, maxStack = 1, classID = 2, equipSlot = piece[2] }
	end
	e.ItemLocation.CreateFromEquipmentSlot = function(_, slot) return { worn = slot, IsValid = function() return true end } end
	e.C_Item.GetCurrentItemLevel = function(location)
		return location.worn and levels[location.worn] or e.items[e.bags[location.bag][location.slot].hyperlink].level
	end
	e.C_Item.GetItemInfoInstant = function(link)
		local item = e.items[link]
		return item.id, "", "", item.equipSlot, 0, item.classID, item.subClass
	end
	return function(level, equipSlot, classID, subClass)
		local slot, item = PutItemOf(e, 1, 1, classID, subClass, 100, 3, nil, 1)
		slot.bound, item.level, item.equipSlot, item.maxStack = true, level, equipSlot, 1
		return e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	end
end

tests["retail compares a ranged weapon with the weapon worn"] = function()
	local Decide = RetailWearing({ [16] = { 50, "INVTYPE_RANGED" } }, 100)
	for _, equipSlot in ipairs({ "INVTYPE_RANGED", "INVTYPE_RANGEDRIGHT" }) do
		local sell, reason = Decide(80, equipSlot, 2, 19)
		assert(not sell, equipSlot .. ": " .. tostring(reason))
		assert(Decide(40, equipSlot, 2, 19), equipSlot .. " far below")
	end
end

tests["retail compares a two-hander with the weaker of two worn"] = function()
	local Decide = RetailWearing({ [16] = { 100, "INVTYPE_2HWEAPON" }, [17] = { 50, "INVTYPE_2HWEAPON" } }, 100)
	local sell, reason = Decide(80, "INVTYPE_2HWEAPON", 2, 10)
	assert(not sell, tostring(reason))
	Decide = RetailWearing({ [16] = { 100, "INVTYPE_WEAPON" }, [17] = { 50, "INVTYPE_SHIELD" } }, 100)
	assert(Decide(80, "INVTYPE_2HWEAPON", 2, 10), "an off-hand item is no two-hander")
end

tests["retail goes by the average item level while a ring or trinket slot is empty"] = function()
	for equipSlot, slots in pairs({ INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 } }) do
		local Decide = RetailWearing({ [slots[1]] = { 120, equipSlot } }, 100)
		local sell, reason = Decide(95, equipSlot, 4, 0)
		assert(not sell, equipSlot .. ": " .. tostring(reason))
		Decide = RetailWearing({ [slots[1]] = { 120, equipSlot }, [slots[2]] = { 120, equipSlot } }, 100)
		assert(Decide(95, equipSlot, 4, 0), equipSlot .. " with both worn")
	end
end

tests["what profession windows taught is kept through a profile switch"] = function()
	local e, Switch = ProfileEnvironment()
	local config = e.jj.ConfigModule
	for _, key in ipairs({ "craftReagents", "craftProducts", "craftTools" }) do
		config.Set("merchant", key, { ["Player-1"] = { [164] = { [2318] = true } } })
	end
	config.Set("merchant", "sellGreyJunk", false)
	Switch({})
	for _, key in ipairs({ "craftReagents", "craftProducts", "craftTools" }) do
		local all = config.Get("merchant", key)
		assert(all and all["Player-1"][164][2318], key)
	end
	assert(config.Get("merchant", "sellGreyJunk") == true, "a preference follows the profile")
end

tests["learned materials saved by profile move to the account once"] = function()
	local e = NewEnvironment()
	local function Saved(guid, line, set) return { [guid] = { [line] = set } } end
	e.JustJunkDB = { profiles = {
		A = { merchant = { craftReagents = Saved("P1", 164, { [1] = 50, [2] = 0 }), craftTools = Saved("P1", 164, { Hammer = true }),
			craftProducts = Saved("P1", 164, { [1] = "7", [2] = "salvaged", [3] = "9" }) } },
		B = { merchant = { craftReagents = Saved("P1", 164, { [1] = 70, [2] = true, [3] = 0 }), sellGreyJunk = false,
			craftProducts = Saved("P1", 164, { [1] = "8", [2] = "9", [3] = "salvaged" }) } },
		C = { merchant = { craftReagents = Saved("P2", 197, { [4] = 10 }) } },
		D = {},
	} }
	e.LibStub = function(name)
		if name ~= "AceDB-3.0" then return nil end
		return { New = function(_, svName, defaults)
			local saved = e[svName]
			saved.global = saved.global or {}
			e.jj.Utils.TableMerge(saved.profiles.D, defaults.profile)
			return { profile = saved.profiles.D, global = saved.global }
		end }
	end
	LoadRealConfig(e)
	local reagents = e.jj.ConfigModule.Get("merchant", "craftReagents")
	assert(reagents.P1[164][1] == 70 and reagents.P1[164][2] == true and reagents.P1[164][3] == 0)
	local all = e.jj.ConfigModule.Get("merchant", "craftProducts").P1[164]
	local products = all[1]
	assert(all[2] == "salvaged" and all[3] == "salvaged", "always needed")
	assert(products == "7,8" or products == "8,7", "needed for either product: " .. products)
	assert(reagents.P2[197][4] == 10 and e.jj.ConfigModule.Get("merchant", "craftTools").P1[164].Hammer)
	assert(e.JustJunkDB.profiles.A.merchant.craftReagents == nil and e.JustJunkDB.profiles.B.merchant.sellGreyJunk == false)
end

tests["retail leveling mode judges each recipe by its own expansion's skill"] = function()
	-- 100 in the skill the game reports for Tailoring, 35 in the one recipe 10 belongs to.
	for _, case in ipairs({ { 35, true }, { 60, false }, { nil, true } }) do
		for _, difficulty in ipairs({ 1, false }) do
			local e, Decide = LeanCharacter({ [TAILORING] = 100 }, { { 2589, 7, 11, 5 } }, false)
			e.jj.ItemEngine.Initialize()
			e.C_TradeSkillUI = {
				GetBaseProfessionInfo = function() return { professionID = TAILORING } end,
				GetProfessionInfoByRecipeID = function() return { professionID = 2540, parentProfessionID = TAILORING, skillLevel = case[1] } end,
				GetAllRecipeIDs = function() return { 10 } end,
				GetRecipeInfo = function()
					return { learned = false, relativeDifficulty = difficulty or nil, maxTrivialLevel = 60 }
				end,
				GetRecipeSchematic = function()
					return { outputItemID = 50, reagentSlotSchematics = { { reagents = { { itemID = 2589 } } } } }
				end,
			}
			e.jj.ConfigModule.Set("merchant", "levelingMaterialsOnly", true)
			e.Fire("TRADE_SKILL_SHOW")
			e.Tick(1)
			local sell, reason = Decide(1)
			assert(sell == not (case[2] or difficulty == 1), tostring(case[1]) .. ": " .. tostring(reason))
		end
	end
end

tests["cleanup passes over a caged pet, which has no item data"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 1)
	e.Put(0, 2, 2, 1000, 1, 1, 1, 1000).quest = true
	e.bags[0][3] = { itemID = 82800, hyperlink = "|cff0070dd|Hbattlepet:39:1:3:158:10:10|h[Pet]|h|r", stackCount = 1, quality = 3 }
	e.sizes[0] = 3
	local junk, _, reason = e.jj.ItemEngine.FindLowestValueJunkForCleanup()
	assert(junk and junk.itemID == 1, tostring(reason))
end

tests["bags are not sorted at a merchant that bought nothing"] = function()
	local e = NewEnvironment()
	local sorts = 0
	e.C_Container.SortBags = function() sorts = sorts + 1 end
	e.Put(0, 1, 1, 10, 1, 3)
	assert(VisitMerchant(e) == "" and sorts == 0, "sorted " .. sorts)
	e.Put(0, 2, 2, 10)
	assert(VisitMerchant(e) == "2" and sorts == 1, "sorted " .. sorts .. " after a sale")
end

tests["bag markers follow what changes in another bag, at a level up or in worn gear"] = function()
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED" }) do
		local e = NewEnvironment()
		LoadRealConfig(e)
		e.Put(0, 1, 1, 10)
		local bagFrame = AddBagFrame(e)
		local sell, asked = false, 0
		e.jj.ItemEngine.ShouldSellBagSlot = function() asked = asked + 1 return sell end
		e.Load("BagMarkers")
		e.jj.BagMarkers.Initialize()
		assert(bagFrame.buttons[1].coin.shown == false)
		sell, asked = true, 0
		for _ = 1, 5 do e.Fire(event) end
		e.Tick(1)
		assert(bagFrame.buttons[1].coin.shown == true and asked == 1, event .. ", asked " .. asked)
		bagFrame.IsShown = function() return false end
		e.Fire(event)
		e.Tick(1)
		assert(asked == 1, "a closed bag is not judged")
	end
end

-- Baganator's junk plugin calls as its API/Main.lua makes them: a new plugin is selected by itself
-- while the saved choice is not registered, and an active plugin's answers stay until a refresh.
local function AddBaganator(e, saved)
	local bag = { plugins = {}, active = saved, refreshes = 0 }
	e.Baganator = { API = {
		RegisterJunkPlugin = function(label, id, callback)
			assert(type(label) == "string" and type(callback) == "function")
			bag.plugins[id] = callback
			if bag.plugins[bag.active] == nil then bag.active = id end
		end,
		IsJunkPluginActive = function(id) return bag.active == id end,
		RequestItemButtonsRefresh = function() bag.refreshes = bag.refreshes + 1 end,
	} }
	bag.Ask = function(bagID, slot)
		local info = e.bags[bagID] and e.bags[bagID][slot] or {}
		return bag.plugins.justjunk(bagID, slot, info.itemID, info.hyperlink)
	end
	return bag
end

local function BaganatorEnvironment(saved)
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.Put(0, 1, 1, 10)
	e.Put(0, 2, 2, 10, 1, 3)
	local bag = AddBaganator(e, saved or "justjunk")
	e.Load("BagMarkers")
	e.jj.BagMarkers.Initialize()
	e.Fire("PLAYER_LOGIN")
	e.Tick(0)
	return e, bag
end

tests["Baganator is told what JustJunk sells"] = function()
	local e, bag = BaganatorEnvironment()
	assert(bag.Ask(0, 1) == true and bag.Ask(0, 2) == false, "not JustJunk's own answers")
	assert(bag.Ask(0, 3) == false, "an empty slot is not junk")
	assert(bag.plugins.justjunk(0, 1, 2, "item:2") == false, "the slot holds another item than was asked about")
	e.bags[5] = { e.bags[0][1] }
	assert(bag.Ask(5, 1) == false, "a bank slot is not judged")
	e.bags[-1] = { e.bags[0][1] }
	assert(bag.Ask(-1, 1) == false, "nor is the bank itself")
	assert(bag.plugins.justjunk(nil, nil) == false)
end

tests["Baganator marks nothing while Bag Markers or Merchant Automation is off"] = function()
	for _, case in ipairs({ { "merchant", "sellMarkerStyle", "off", "coinDim" }, { "merchant", "enabled", false, true },
		{ nil, "enabled", false, true } }) do
		local e, bag = BaganatorEnvironment()
		assert(bag.Ask(0, 1) == true)
		e.jj.ConfigModule.Set(case[1], case[2], case[3])
		assert(bag.Ask(0, 1) == false, case[2])
		e.Tick(1)
		assert(bag.refreshes == 1, case[2] .. " off, refreshes " .. bag.refreshes)
		bag.Ask(0, 1)
		e.jj.ConfigModule.Set(case[1], case[2], case[4])
		assert(bag.Ask(0, 1) == true, case[2])
		e.Tick(1)
		assert(bag.refreshes == 2, case[2] .. " on, refreshes " .. bag.refreshes)
	end
end

tests["Baganator's junk choice is not taken over from an addon that registers at login"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	local bag = AddBaganator(e, "other")
	e.Load("BagMarkers")
	e.jj.BagMarkers.Initialize()
	local late = e.CreateFrame("Frame") -- made later, so its login handler runs after JustJunk's
	late:RegisterEvent("PLAYER_LOGIN")
	late:SetScript("OnEvent", function() e.Baganator.API.RegisterJunkPlugin("Other", "other", function() return false end) end)
	e.Fire("PLAYER_LOGIN")
	e.Tick(0)
	assert(bag.plugins.justjunk and bag.active == "other", "selected " .. bag.active)
end

tests["bag markers work without Baganator, or with one that has no junk plugins"] = function()
	for _, baganator in ipairs({ false, "text", {}, { API = {} }, { API = { RegisterJunkPlugin = true } },
		{ API = { RegisterJunkPlugin = function() error("changed") end } } }) do
		local e = NewEnvironment()
		LoadRealConfig(e)
		e.Baganator = baganator or nil
		e.Put(0, 1, 1, 10)
		local bagFrame = AddBagFrame(e)
		e.Load("BagMarkers")
		e.jj.BagMarkers.Initialize()
		e.Fire("PLAYER_LOGIN")
		e.Tick(0)
		e.Fire("BAG_UPDATE_DELAYED")
		e.Tick(1)
		assert(bagFrame.buttons[1].coin.shown == true)
	end
end

tests["Baganator redraws once after a burst that can change what is sold"] = function()
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED",
		"EQUIPMENT_SETS_CHANGED", "SKILL_LINES_CHANGED", "BAG_SLOT_FLAGS_UPDATED" }) do
		local e, bag = BaganatorEnvironment()
		e.Fire(event)
		e.Tick(1)
		assert(bag.refreshes == 0, event .. ": nothing was asked yet, so nothing is out of date")
		bag.Ask(0, 1)
		for _ = 1, 5 do e.Fire(event) end
		assert(bag.refreshes == 0)
		e.Tick(1)
		assert(bag.refreshes == 1, event .. ", refreshes " .. bag.refreshes)
		-- Closed bags: the refresh asked for is still waiting there.
		e.Fire(event)
		e.Tick(1)
		assert(bag.refreshes == 1, event .. ", again while closed")
		bag.Ask(0, 1)
		e.Fire(event)
		e.Tick(1)
		assert(bag.refreshes == 2, event .. ", after a new answer")
	end
	-- What gear scores, prices and quests change arrives through UpdateAll.
	local e, bag = BaganatorEnvironment()
	bag.Ask(0, 1)
	for _ = 1, 3 do e.jj.BagMarkers.UpdateAll() end
	e.Tick(1)
	assert(bag.refreshes == 1, "refreshes " .. bag.refreshes)
	-- A merchant changes no answer.
	bag.Ask(0, 1)
	e.Fire("MERCHANT_SHOW")
	e.Fire("MERCHANT_CLOSED")
	e.Tick(1)
	assert(bag.refreshes == 1, "refreshed for a merchant")
end

tests["Baganator answers follow the bags before the bag update ends"] = function()
	local e, bag = BaganatorEnvironment()
	assert(bag.Ask(0, 1) == true)
	e.Put(0, 1, 3, 10, 1, 3)
	assert(bag.Ask(0, 1) == false, "answered for the item that was there before")
	e.Put(0, 1, 1, 10)
	e.jj.ConfigModule.Set("merchant", "forceKeepItems", { [1] = true })
	assert(bag.Ask(0, 1) == false, "answered from the old setting")
end

tests["Baganator is not redrawn while another junk source is picked"] = function()
	local e, bag = BaganatorEnvironment()
	bag.Ask(0, 1)
	bag.active = "other"
	e.Fire("BAG_UPDATE_DELAYED")
	e.Tick(1)
	assert(bag.refreshes == 0)
end

tests["Baganator asks again once after a keep-above slider moved"] = function()
	for _, key in ipairs({ "tradeGoodItemKeepAbove", "gearKeepAbove", "goldPerHour" }) do
		local e, bag = BaganatorEnvironment()
		bag.Ask(0, 1)
		for value = 1, 5 do e.jj.ConfigModule.Set("merchant", key, 7000 + value) end
		e.Tick(1)
		assert(bag.refreshes == 1, key .. ", refreshes " .. bag.refreshes)
	end
end

tests["JustJunk is no junk source for Baganator until its marks are on"] = function()
	for _, case in ipairs({ { "merchant", "sellMarkerStyle", "off", "coin" }, { "merchant", "enabled", false, true },
		{ nil, "enabled", false, true } }) do
		local e = NewEnvironment()
		LoadRealConfig(e)
		e.jj.ConfigModule.Set(case[1], case[2], case[3])
		local bag = AddBaganator(e, "poor_quality")
		e.Load("BagMarkers")
		e.jj.BagMarkers.Initialize()
		e.Fire("PLAYER_LOGIN")
		e.Tick(0)
		assert(not bag.plugins.justjunk and bag.active == "poor_quality", case[2] .. ": grey items would lose their coin")
		e.jj.ConfigModule.Set(case[1], case[2], case[4])
		assert(bag.plugins.justjunk, case[2] .. ": not offered once the marks are on")
	end
end

tests["an item being moved keeps its answer for Baganator, whose sort asks meanwhile"] = function()
	local e, bag = BaganatorEnvironment()
	e.bags[0][1].isLocked, e.bags[0][2].isLocked = true, true
	assert(bag.Ask(0, 1) == true and bag.Ask(0, 2) == false)
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1), "the game's bags and the bank still skip locked items")
end

tests["an item keeps its answer for Baganator in a bag excluded from selling, where its sort may put it"] = function()
	local e, bag = BaganatorEnvironment()
	e.keptBags[0] = true
	assert(bag.Ask(0, 1) == true and bag.Ask(0, 2) == false)
	assert(not e.jj.ItemEngine.ShouldSellBagSlot(0, 1), "the game's bags show that it stays")
	assert(VisitMerchant(e) == "", "and it is not sold")
end

tests["the tooltip promises no sale while Merchant Automation is off"] = function()
	local e, tip = TooltipEnvironment()
	assert(LineFor(e, tip, true, "manual sell override"))
	e.jj.ConfigModule.Set("merchant", "enabled", false)
	tip.justJunkDecisionShown, tip.lines = nil, {}
	assert(not LineFor(e, tip, true, "manual sell override"))
	assert(LineFor(e, tip, false, "best of its type"), "a keep is still explained")
end

tests["/jj status does not promise that all gear is kept without a scorer"] = function()
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	e.SlashCmdList.JUSTJUNK("status")
	local text = table.concat(e.messages, "\n")
	assert(text:find("most non-grey gear kept", 1, true), text)
end

tests["turning JustJunk off stops a bank pull"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.jj.ConfigModule.Set(nil, "showBankButton", false)
	e.sizes[0] = 5
	local moved = 0
	local tried = PullFromBank(e, { 11, 12, 13 }, function(_, bag)
		moved = moved + 1
		e.jj.ConfigModule.Set(nil, "enabled", false)
		return bag == 0
	end)
	assert(tried == "11", "moved " .. tried)
end

local passed, failed = 0, {}
for name, test in pairs(registered) do
	local ok, err = pcall(test)
	if ok then
		passed = passed + 1
	else
		failed[#failed + 1] = name .. ": " .. tostring(err)
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
print(passed .. " junk disposal tests passed, " .. #failed .. " failed")
assert(#failed == 0, table.concat(failed, "\n"))
