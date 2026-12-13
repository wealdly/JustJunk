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
				return "Item " .. item.id, link, item.quality, 1, 1, "", "",
					item.maxStack, item.equipSlot or "", 0, item.vendor, item.classID,
					0, item.bindType or 0
			end
		end,
		IsBound = function(location) return env.bags[location.bag][location.slot].bound end,
		GetCurrentItemLevel = function(location)
			return env.items[env.bags[location.bag][location.slot].hyperlink].level or 1
		end,
	}
	env.Auctionator = { API = { v1 = {
		GetAuctionPriceByItemLink = function(caller, link)
			assert(caller == "JustJunk")
			return env.prices[link]
		end,
		GetAuctionPriceByItemID = function() end,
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
			original(...)
			hook(...)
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
	}
	env.settings = profile.merchant
	Load("Utils")
	Load("MarketEngine")
	Load("ItemEngine")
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

local tests = {}
tests["Auctionator values whole stacks and uses one consistent value scale"] = function()
	local e = NewEnvironment()
	-- Both stacks must be junk on either client; this test is about value scale.
	e.settings.consumableKeepAbove = 200000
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
		elseif protection == "account" then item.bindType = 5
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
		elseif protection == "account" then item.bindType = 5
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
tests["proactive cleanup offers once per low-space crossing"] = function()
	local e = NewEnvironment()
	e.Put(0, 1, 1, 0)
	e.Put(0, 2, 2, 1000)
	e.sizes[0] = 4
	e.settings.proactiveCleanup = true
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.popup and e.popup.which == "JUSTJUNK_PROACTIVE_CLEANUP" and e.deleted == 0)
	e.Accept()
	assert(e.popup and e.popup.which == "JUSTJUNK_CLEANUP_JUNK" and e.deleted == 0)
	local popup = e.popup
	e.popup = nil
	e.StaticPopupDialogs[popup.which].OnCancel({}, popup.data)
	e.Fire("BAG_UPDATE_DELAYED")
	assert(not e.popup)
	e.sizes[0] = 5
	e.Fire("BAG_UPDATE_DELAYED")
	e.sizes[0] = 4
	e.Fire("BAG_UPDATE_DELAYED")
	assert(e.popup and e.popup.which == "JUSTJUNK_PROACTIVE_CLEANUP")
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
	e.StaticPopupDialogs[popup.which].OnHide()
	e.popup = nil
	e.Fire("UI_ERROR_MESSAGE", 1, e.ERR_INV_FULL)
	e.Tick()
	assert(e.popup and e.deleted == 0)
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
	e.settings = e.jj.ConfigModule.GetAll("merchant")
end

tests["bag markers repaint with a changed setting even when they hear about it first"] = function()
	local e = NewEnvironment()
	LoadRealConfig(e)
	e.Load("BagMarkers")
	e.jj.BagMarkers.Initialize()
	e.Put(0, 1, 1, 10)
	e.jj.ItemEngine.ResetSellSession() -- a merchant visit leaves its settings snapshot behind
	assert(e.jj.ItemEngine.ShouldSellBagSlot(0, 1))
	-- Listeners run in no fixed order; drop Core's so the marker listener runs alone.
	e.jj.ConfigModule.UnregisterSettingListener("Core")
	local marked
	e.jj.BagMarkers.UpdateAll = function() marked = e.jj.ItemEngine.ShouldSellBagSlot(0, 1) end
	e.jj.ConfigModule.Set("merchant", "sellGreyJunk", false)
	assert(marked == false, "repainted with the old snapshot")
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
		if case.noRepair then assert(#calls == 0)
		else assert(#calls == (case.attempts or 1) and calls[#calls] == case.expected) end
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

-- Tooltip lines: "JustJunk" in cyan, then the verdict in its colour (see Documentation/TOOLTIP_STYLE.md).
local JJ_TAG = "|cff00ccffJustJunk|r "
local function SellLine(text) return JJ_TAG .. "|cffff6666" .. text .. "|r" end
local function KeepLine(text) return JJ_TAG .. "|cffffffff" .. text .. "|r" end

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

tests["decision tooltips are one styled line with no auction value"] = function()
	for _, forever in ipairs({ false, true }) do
		local e, tip = TooltipEnvironment(forever)
		e.Put(0, 1, 101, 10, 3, 0, 20, 100)
		tip:SetBagItem(0, 1)
		assert(#tip.lines == 0, "a grey JustJunk sells adds nothing: " .. table.concat(tip.lines, " | "))
		e.jj.ConfigModule.SetItemOverride("keep", "101")
		tip:SetBagItem(0, 1)
		assert(tip.lines[1] == KeepLine("keep (marked to keep)"), tip.lines[1])
		e.jj.ItemControls.AppendDecisionTooltip(tip, 0, 1)
		assert(#tip.lines == 1, "no duplicate tooltip lines")
		-- A priced white stack: the verdict only, never the stack's AH value.
		e.Put(0, 2, 102, 10, 3, 1, 20, 100)
		e.jj.ConfigModule.SetItemOverride("junk", "102")
		tip:SetBagItem(0, 2)
		assert(#tip.lines == 1 and tip.lines[1] == SellLine("sell (marked to sell)"), tip.lines[1])
		local args = tip.args[1]
		assert(math.abs(args[1] - 1) < 1e-6 and math.abs(args[2] - 0x66 / 255) < 1e-6
			and math.abs(args[3] - 0x66 / 255) < 1e-6 and args[4] == true, "light red, wrapped")
		local tooltipOption = e.jj.ConfigUI.CreateGeneralOptions().args.interface.args.showDecisionTooltips
		tooltipOption.set({}, false)
		assert(tooltipOption and tooltipOption.get() == false, "the toggle is a visible sibling of bag markers")
		tip:SetBagItem(0, 1)
		assert(#tip.lines == 0)
		tooltipOption.set({}, true)
		tip:SetBagItem(0, 1)
		assert(tooltipOption.get() and tip.lines[1] == KeepLine("keep (marked to keep)"))
		e.forbidden = true
		tip:SetBagItem(0, 1)
		assert(#tip.lines == 0)
	end
end

tests["decision tooltip style pins the palette, the tag and the fit rule"] = function()
	local e = TooltipEnvironment(true)
	local style = e.jj.TooltipStyle
	assert(style.TAG == "JustJunk" and style.TAG_HEX == "00ccff")
	assert(style.HEX.sell == "ff6666" and style.HEX.keep == "ffffff")
	assert(style.MAX_TEXT == 40)
	assert(style.Line("sell (no AH value)", "sell") == SellLine("sell (no AH value)"))
	assert(style.Line("keep (currency)", "keep") == KeepLine("keep (currency)"))
	assert(not style.Line("sell", "sell"):find(":", 1, true), "no colon after the tag")
	assert(style.Fit("keep", {}) == "keep")
	-- The first qualifier always stays; a later one only while the text fits in 40.
	assert(style.Fit("keep", { "Leatherworking material" }) == "keep (Leatherworking material)")
	assert(style.Fit("keep", { "a reason", "another reason" }) == "keep (a reason, another reason)")
	local long = "keep (" .. string.rep("x", 30) .. ")"
	assert(style.Fit("keep", { string.rep("x", 30), "more" }) == long, "a second qualifier that doesn't fit is dropped")
end

tests["decision tooltips shorten engine reasons and drop the ones that add nothing"] = function()
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	e.Load("TooltipStyle")
	e.Load("ItemControls")
	local short = e.jj.ItemControls.ShortReason
	local cases = {
		-- sell
		["not worth the AH trip"] = "low AH value",
		["no AH value, safe to sell"] = "no AH value",
		["recipe already known"] = "already known",
		["manual sell override"] = "marked to sell",
		["gear your class can never use"] = "can't use",
		["unpriced gear you can't use"] = "can't use",
		["armor you can't wear yet"] = "can't use yet",
		["confirmed Forever gear-score non-upgrade"] = "no upgrade",
		["confirmed gear-score non-upgrade"] = "no upgrade",
		["within safety margin, not a Pawn upgrade"] = "no upgrade",
		["wrong armor type for class"] = "wrong armor type",
		["below safety threshold (ilvl 10 <= 20)"] = "low item level",
		["off-role primary stats not evaluated; below safety threshold (ilvl 10 <= 20)"] = "low item level",
		["soulbound item - auction value irrelevant"] = false,
		["grey item, safe to sell"] = false,
		["grey junk"] = false,
		-- keep: value, settings, protection
		["non-grey item, unknown market value"] = "unknown value",
		["worth more on AH (TSM: 1g 0s 0c, 50s 0c profit after costs)"] = "worth auctioning",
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
		["housing item should not be sold"] = "housing",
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
		["disenchant for enchanting materials"] = "to disenchant",
		["disenchant: Enchanting skill (10/75)"] = "disenchant for skill",
		["always kept: fishing pole"] = "fishing gear",
		["always kept: fishing gear"] = "fishing gear",
		["always kept: class reagent"] = "class reagent",
		["always kept: essential item"] = "essential item",
		["BoA/BoW item protected - other characters may need it"] = "for your alts",
		["tool for Cooking"] = "Cooking tool",
		-- keep: gear
		["Forever gear-score upgrade"] = "upgrade",
		["Forever gear-score upgrade once you can use it"] = "upgrade, once usable",
		["gear-score upgrade"] = "upgrade",
		["gear-score upgrade once you can use it"] = "upgrade, once usable",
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
			assert(#("keep (" .. got .. ")") <= 40, got .. " fits in 40 characters")
		end
	end
end

tests["decision tooltips hide keeps that say nothing and show every sale"] = function()
	local e, tip = TooltipEnvironment(true)
	assert(LineFor(e, tip, false, "item level unknown, keeping") == nil, "bare keep")
	assert(LineFor(e, tip, false, "always kept: tabard") == nil, "the game already says it")
	assert(LineFor(e, tip, false, "refundable purchase") == nil, "the game already says it")
	assert(LineFor(e, tip, false, "tool for Cooking") == KeepLine("keep (Cooking tool)"))
	assert(LineFor(e, tip, true, "soulbound item - auction value irrelevant") == SellLine("sell"), "a sale always shows")
	assert(LineFor(e, tip, true, "manual sell override", 0) == nil, "a grey sale adds nothing")
	assert(LineFor(e, tip, false, "manually kept", 0) == KeepLine("keep (marked to keep)"), "a kept grey still says so")
	e.jj.ItemEngine.GetBagSlotDecision = function() error("boom") end
	tip:SetBagItem(0, 1)
	assert(#tip.lines == 0, "an internal error adds nothing")
end

tests["decision tooltips leave gear to JustGear's line when it shows one"] = function()
	local e, tip = TooltipEnvironment(true)
	-- No JustGear, or one from before TooltipVerdict: JustJunk says why on its own.
	for _, justGear in ipairs({ false, {}, { API = { version = 1 } }, { API = { TooltipVerdict = "nope" } } }) do
		e.JustGear = justGear or nil
		assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == SellLine("sell (no upgrade)"))
		assert(LineFor(e, tip, false, "upgrade score unknown, keeping: trinket effects not evaluated")
			== KeepLine("keep (your call)"))
		assert(LineFor(e, tip, false, "within safety margin (ilvl 150 > 90)") == KeepLine("keep (near your item level)"))
		assert(LineFor(e, tip, false, "Forever gear-score upgrade") == KeepLine("keep (upgrade)"))
	end
	local shown, kind, asked = nil, nil, nil
	e.JustGear = { API = { TooltipVerdict = function(link, tooltip)
		asked = { link, tooltip }
		if shown == "error" then error("boom") end
		return shown, kind
	end } }
	-- JustGear shows a reasoned line: the sale stays, its gear reason goes; a gear keep goes.
	shown, kind = true, "no_upgrade"
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == SellLine("sell"))
	assert(asked[1] == "item:500" and asked[2] == tip, "asked about this item on this tooltip")
	assert(LineFor(e, tip, true, "wrong armor type for class") == SellLine("sell"))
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
		assert(LineFor(e, tip, true, "below safety threshold (ilvl 400 <= 405)") == SellLine("sell (low item level)"),
			tostring(shown) .. " " .. kind)
	end
	-- Non-gear reasons are JustJunk's alone.
	shown, kind = true, "no_upgrade"
	assert(LineFor(e, tip, false, "manually kept") == KeepLine("keep (marked to keep)"))
	assert(LineFor(e, tip, false, "worth more on AH (Auctionator: 1g, 50s profit after costs)")
		== KeepLine("keep (worth auctioning)"))
	-- JustGear silent: JustJunk's reason stands.
	shown, kind = false, "no_upgrade"
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == SellLine("sell (no upgrade)"))
	shown, kind = false, "none"
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == KeepLine("keep (upgrade)"))
	-- JustGear can't say yet (data loading): no gear keep that may repeat its line, sales keep their reason.
	shown, kind = nil, nil
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == nil)
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == SellLine("sell (no upgrade)"))
	-- A JustGear error counts as no line from JustGear.
	shown = "error"
	assert(LineFor(e, tip, true, "confirmed Forever gear-score non-upgrade") == SellLine("sell (no upgrade)"))
	assert(LineFor(e, tip, false, "Forever gear-score upgrade") == KeepLine("keep (upgrade)"))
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
			== KeepLine("keep (worth auctioning)"))
		assert(LineFor(e, tip, false, "manually kept") == KeepLine("keep (marked to keep)"))
		assert(LineFor(e, tip, true, "manual sell override") == SellLine("sell (marked to sell)"))
		assert(not asked, "JustGear is not asked in combat")
		e.combat = false
		assert(LineFor(e, tip, true, "below safety threshold (ilvl 10 <= 20)") == SellLine("sell (low item level)"))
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
	e.jj.ItemEngine.RefreshSessionSettings()
	local shouldSell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	return shouldSell, reason
end

tests["retail keep-above is judged on AH profit after trip and posting time"] = function()
	-- 20 x 10g = 200g against a 50g keep-above: the old value check kept it.
	local sell, reason = TradeGoodDecision(false, 100000, 10)
	assert(sell, reason)
	sell, reason = TradeGoodDecision(false, 100000, 10, { ahLogistics = "atAH" })
	assert(not sell and reason:find("worth more on AH (auctionator: 200g", 1, true), reason)
	sell = TradeGoodDecision(false, 100000, 10, { goldPerHour = 0 })
	assert(not sell, "free time leaves only the AH cut and vendor price")
	sell = TradeGoodDecision(false, 100000, 96000, { goldPerHour = 0 })
	assert(sell, "a vendor price above the AH proceeds sells")
end

tests["forever keeps what a leveling character would post"] = function()
	-- 25c keep-above; 20 units, 5c vendor each, about 39c of sale cost.
	local sell, reason = TradeGoodDecision(true, 10, 5)
	assert(not sell, "51c of profit after costs is kept: " .. tostring(reason))
	sell = TradeGoodDecision(true, 8, 5)
	assert(sell, "13c after costs is sold")
	local e = NewEnvironment(true)
	LoadRealConfig(e)
	local slider = e.jj.ConfigUI.CreateSellingOptions().args.tradegoods.args.tradeGoodKeepAbove
	assert(slider.name == "Keep if Stack AH Profit Above (Silver)" or slider.name == "Keep if AH Profit Above (Silver)", slider.name)
	assert(slider.step == 0.05 and slider.get() == 0.25, "Forever sliders show silver in 5c steps")
	slider.set({}, 1.2)
	assert(e.settings.tradeGoodKeepAbove == 120 and slider.get() == 1.2)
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
		e.jj.ItemEngine.RefreshSessionSettings()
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
	local getInfo = e.C_Item.GetItemInfo
	e.C_Item.GetItemInfo = function(link)
		local results = { getInfo(link) }
		local it = e.items[type(link) == "number" and ("item:" .. link) or link]
		if results[1] and it and it.subClass then results[13] = it.subClass end
		return unpack(results, 1, 14)
	end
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
	e.Fire("SKILL_LINES_CHANGED")
	e.jj.ItemEngine.Initialize()
	e.Fire("SKILL_LINES_CHANGED")
	sell, reason = e.jj.ItemEngine.GetBagSlotDecision(0, 1)
	assert(not sell and reason == "crafting material (Tailoring)", tostring(reason))
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 2), "herbs are not a tailoring material")
	e.jj.ConfigModule.Set("merchant", "keepCraftingMaterials", false)
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "toggle off")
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

-- A bag item of any class and subclass (the base Put reports subclass 0).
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

local function PutItemOf(e, slot, id, classID, subClass, vendor, quality, price, count)
	local bagSlot, item = e.Put(0, slot, id, vendor, count or 1, quality or 1, count and 20 or 1, price)
	item.classID, item.subClass = classID, subClass
	if not e.subclassPatched then
		e.subclassPatched = true
		local getInfo = e.C_Item.GetItemInfo
		e.C_Item.GetItemInfo = function(link)
			local results = { getInfo(link) }
			local it = e.items[type(link) == "number" and ("item:" .. link) or link]
			if results[1] and it and it.subClass then results[13] = it.subClass end
			return unpack(results, 1, 14)
		end
	end
	return bagSlot, item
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
	PutMaterial(e, 5, 2589, 5) -- linen no recipe uses
	PutMaterial(e, 6, 6291, 8) -- raw fish, Cooking not learned
	local recipes = {
		[10] = { info = { learned = true, canSkillUp = true, relativeDifficulty = 1, maxTrivialLevel = 70 }, item = 1 },
		[11] = { info = { learned = true, canSkillUp = false, relativeDifficulty = 3, maxTrivialLevel = 45 }, item = 2 },
		[12] = { info = { learned = false, canSkillUp = false, maxTrivialLevel = 110 }, item = 3 },
		[13] = { info = { learned = false, canSkillUp = false, maxTrivialLevel = 40 }, item = 4 },
	}
	e.C_TradeSkillUI = {
		GetBaseProfessionInfo = function() return { professionID = 197 } end,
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
	assert(not Kept(1) and Kept(3), "recipes turn grey as you level")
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
		PutItemOf(e, 1, 13935, 0, 5, 10, 1, nil, 5)   -- Baked Salmon: Well Fed buff food
		PutItemOf(e, 2, 4599, 0, 5, 10, 1, nil, 5)    -- recovery food pick
		PutItemOf(e, 3, 1179, 0, 5, 10, 1, nil, 5)    -- recovery drink pick
		PutItemOf(e, 4, 117, 0, 5, 10, 1, nil, 5)     -- other plain food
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
	assert(e.jj.ItemEngine.GetBagSlotDecision(0, 1), "without the checklist nothing changes")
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
	for slot = 1, 6 do PutItemOf(e, slot, slot, 0, 5, 10, 1, nil, 5) end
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
	assert(Settle(e) == 1 and MakeRoomMessages(e)[1]:find("already free", 1, true), "a real error explains itself")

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
		{ "a scale that is not shown hiding one-hand upgrades", ONE_HAND, nil,
			function(e) e.PawnCommon.Scales.Other = { DoNotShow1HUpgrades = true } end, SELL },
	}) do
		local e = NewEnvironment(false)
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

tests["bindings manifest remains readable without registering shortcuts"] = function()
	local file = assert(io.open("Bindings.xml", "r"))
	local xml = file:read("*a")
	file:close()
	assert(not xml:match("<Binding[%s>]"), "JustJunk must not register keybinding actions")
end

local passed, failed = 0, {}
for name, test in pairs(tests) do
	local ok, err = pcall(test)
	if ok then
		passed = passed + 1
		print("PASS " .. name)
	else
		failed[#failed + 1] = name .. ": " .. tostring(err)
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
print(passed .. " junk disposal tests passed, " .. #failed .. " failed")
assert(#failed == 0, table.concat(failed, "\n"))
