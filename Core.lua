----------------------------------------------------------------------
-- Core.lua - Startup, Events, and Merchant and Loot Automation
----------------------------------------------------------------------

local addonName, JustJunk = ...
_G.JustJunk = JustJunk

----------------------------------------------------------------------
-- State Management
----------------------------------------------------------------------

local moduleList = {"MarketEngine", "ItemEngine", "ClassSupplies", "BagMarkers", "ItemControls", "LootAlert", "BankEngine"}
local eventFrame = CreateFrame("FRAME")
local eventsRegistered = false
local sellingActive = false
local merchantSalePaused = false
local buybackHooked = false
local saleSummaryPrinted = false
local pendingLootReplacement = nil
local lootGeneration = 0
local lootWindowOpen = false
local lootSkipMessagePrinted = false
-- GetTime() of the last LOOT_CLOSED and the last bags-full error. Both are compared with the
-- current frame's time only, so the result does not depend on which addon's frame saw the error
-- first.
local lootClosedAt = nil
local bagsFullErrorAt = nil
local autoLootActive = false
local REPLACE_LOOT_POPUP = "JUSTJUNK_REPLACE_LOOT"
local MAKE_ROOM_POPUP = "JUSTJUNK_MAKE_ROOM"
local CLEANUP_POPUP = "JUSTJUNK_CLEANUP_JUNK"
local pendingCleanup = nil
-- Seconds between a merchant opening and the sell pass starting.
local MERCHANT_DELAY = 0.3
local CancelPendingLootReplacement
local CancelCleanup
local ShowNextCleanupItem

local function CanDestroyJunk()
	return JustJunk.ConfigModule.Get(nil, "enabled") == true
		and JustJunk.Utils.ShouldAutomate()
		and JustJunk.Utils.IsSafeForAutomation()
		and not GetCursorInfo()
		and not (MerchantFrame and MerchantFrame:IsShown())
end

local function CanReplaceLoot()
	return not autoLootActive and CanDestroyJunk()
		and JustJunk.ConfigModule.Get("merchant", "replaceJunkWhenFull") == true
end

local function IsQuestLoot(slot, link)
	local _, _, _, _, _, _, isQuestItem, questID = GetLootSlotInfo(slot)
	if isQuestItem or (type(questID) == "number" and questID > 0) then return true end
	local _, _, _, _, _, _, _, _, _, _, _, classID, _, bindType = C_Item.GetItemInfo(link)
	return classID == JustJunk.ITEM_CLASS.QUESTITEM or bindType == JustJunk.BIND_TYPE.QUEST
end

local function LootStillAvailable(pending)
	local function Matches(slot)
		if GetLootSlotLink(slot) ~= pending.lootLink then return false end
		local _, _, count, _, _, locked = GetLootSlotInfo(slot)
		return not locked and count == pending.lootCount
			and IsQuestLoot(slot, pending.lootLink) == pending.isQuestLoot
	end
	if Matches(pending.lootSlot) then return true end
	for slot = 1, GetNumLootItems() do
		if Matches(slot) then
			pending.lootSlot = slot
			return true
		end
	end
	return false
end

local function SameJunkItem(current, previous)
	return current and current.bag == previous.bag and current.slot == previous.slot
		and current.itemID == previous.itemID and current.itemLink == previous.itemLink
		and current.stackCount == previous.stackCount and current.value == previous.value
end

local function DestroyJunkStack(junk)
	local okPickup, pickupError = pcall(C_Container.PickupContainerItem, junk.bag, junk.slot)
	local cursorType, cursorID, cursorLink = GetCursorInfo()
	if not okPickup or cursorType ~= "item" or cursorID ~= junk.itemID or cursorLink ~= junk.itemLink then
		if cursorType == "item" then ClearCursor() end
		JustJunk.Utils.Print("Could not safely pick up the selected junk; nothing was destroyed."
			.. (not okPickup and (" " .. tostring(pickupError)) or ""))
		return false
	end

	-- DeleteCursorItem is hardware-gated: never move it to a timer or event.
	local ok, err = pcall(DeleteCursorItem)
	if not ok or GetCursorInfo() then
		ClearCursor()
		JustJunk.Utils.Print("Junk deletion failed; try again manually."
			.. (not ok and (" " .. tostring(err)) or ""))
		return false
	end
	return true
end

local function DescribeJunk(junk)
	return junk.itemLink .. " x" .. junk.stackCount .. " (" .. JustJunk.Utils.FormatMoney(junk.value) .. ")"
end

-- Destroys the stack, then waits for the bag update that confirms it.
local function DestroyAndConfirm(pending, junk, isPending, cancel, timerKey, timeoutMessage)
	pending.phase = "deleting"
	if not DestroyJunkStack(junk) then
		cancel()
		return
	end
	JustJunk.Utils.ScheduleOnce(timerKey, 3, function()
		if isPending() and pending.phase == "deleting" then
			JustJunk.Utils.Print(timeoutMessage)
			cancel()
		end
	end)
end

-- Seconds between per-item sells. One server action per tick, so this is the
-- sustained sell rate (~7/sec) - kept below the server's action rate limit to
-- avoid a flood disconnect. Grey junk bypasses this via the native bulk sale.
local SELL_THROTTLE = 0.15

-- Hiding the interface fires a dialog's OnHide too. A dialog that is still shown comes back
-- with the interface, so its confirmation must stay valid.
local function ForgetHiddenLootConfirmation(self, pending)
	if not self:IsShown() and pending and pending == pendingLootReplacement and pending.phase == "confirm_destroy" then
		JustJunk.Utils.Debug("Core", "Make Room confirmation hidden before a deletion was confirmed")
		pendingLootReplacement = nil
	end
end

if StaticPopupDialogs then
	StaticPopupDialogs[REPLACE_LOOT_POPUP] = {
		text = "Bags are full. Permanently destroy %s to make room for %s?",
		button1 = "Destroy and Loot",
		button2 = CANCEL,
		OnAccept = function(self, pending)
			if not pending or pending ~= pendingLootReplacement or pending.phase ~= "confirm_destroy" then return end
			if not CanReplaceLoot() or not LootStillAvailable(pending) then
				JustJunk.Utils.Print("Loot replacement is no longer safe; nothing was destroyed. Try looting again.")
				CancelPendingLootReplacement()
				return
			end

			local current = JustJunk.ItemEngine.FindLowestValueJunkForLoot(
				pending.lootLink, pending.lootCount, pending.isQuestLoot
			)
			if not SameJunkItem(current, pending.junk) or current.lootValue ~= pending.junk.lootValue then
				JustJunk.Utils.Print("Your bags or prices changed; nothing was destroyed. Try looting again.")
				CancelPendingLootReplacement()
				return
			end

			DestroyAndConfirm(pending, current, function() return pendingLootReplacement == pending end, CancelPendingLootReplacement,
				"loot_delete_timeout", "Could not confirm a free bag slot; retry looting manually.")
		end,
		OnCancel = function(self, pending, reason)
			if pendingLootReplacement == pending then
				JustJunk.Utils.Debug("Core", "Make Room confirmation dismissed: " .. tostring(reason))
				CancelPendingLootReplacement()
			end
		end,
		OnHide = ForgetHiddenLootConfirmation,
		showAlert = true,
		timeout = 0,
		whileDead = false,
		hideOnEscape = true,
		preferredIndex = 3,
	}

	StaticPopupDialogs[CLEANUP_POPUP] = {
		text = "Permanently destroy %s?\n\n%s",
		button1 = "Destroy",
		button2 = CANCEL,
		OnAccept = function(self, pending)
			if pending ~= pendingCleanup or not pending or pending.phase ~= "confirm_destroy" then return end
			if not CanDestroyJunk() or GetNumLootItems() > 0 then
				JustJunk.Utils.Print("Cleanup is no longer safe; nothing was destroyed.")
				CancelCleanup()
				return
			end

			local current = JustJunk.ItemEngine.FindLowestValueJunkForCleanup(pending.cutoff)
			if not SameJunkItem(current, pending.junk) then
				JustJunk.Utils.Print("Your bags, prices or item protections changed; restart cleanup.")
				CancelCleanup()
				return
			end

			DestroyAndConfirm(pending, current, function() return pendingCleanup == pending end, CancelCleanup,
				"junk_cleanup_timeout", "Could not confirm cleanup; restart it manually.")
		end,
		OnCancel = function(self, pending)
			if pendingCleanup == pending then CancelCleanup() end
		end,
		OnHide = function(self, pending)
			if not self:IsShown() and pending and pending == pendingCleanup and pending.phase == "confirm_destroy" then
				pendingCleanup = nil
			end
		end,
		showAlert = true,
		timeout = 0,
		whileDead = false,
		hideOnEscape = true,
		preferredIndex = 3,
	}

	StaticPopupDialogs[MAKE_ROOM_POPUP] = {
		text = "Bags are full and the loot is not available to inspect. Permanently destroy %s? You must retry looting manually.",
		button1 = "Destroy",
		button2 = CANCEL,
		OnAccept = function(self, pending)
			if not pending or pending ~= pendingLootReplacement or pending.phase ~= "confirm_destroy" then return end
			local current = CanReplaceLoot() and not lootWindowOpen
				and GetNumLootItems() == 0 and JustJunk.ItemEngine.FindLowestValueJunkForRoom()
			if not SameJunkItem(current, pending.junk) then
				JustJunk.Utils.Print("Your bags or loot changed; nothing was destroyed. Try again.")
				CancelPendingLootReplacement()
				return
			end
			DestroyAndConfirm(pending, current, function() return pendingLootReplacement == pending end, CancelPendingLootReplacement,
				"loot_delete_timeout", "Could not confirm a free bag slot; check your bags.")
		end,
		OnCancel = function(self, pending)
			if pending == pendingLootReplacement then CancelPendingLootReplacement() end
		end,
		OnHide = ForgetHiddenLootConfirmation,
		showAlert = true, timeout = 0, whileDead = false, hideOnEscape = true, preferredIndex = 3,
	}
end

----------------------------------------------------------------------
-- Core Utilities
----------------------------------------------------------------------

local function GetConfig(key)
	return JustJunk.ConfigModule.Get(nil, key)
end

----------------------------------------------------------------------
-- Merchant Integration
----------------------------------------------------------------------

-- How to update auction values: JustFix's Scan for all when it is on (it runs every
-- price addon's own scan; WoW Forever only), else no particular way.
local function UpdateValuesAdvice()
	if not JustJunk.IS_FOREVER then return "Update AH values for better decisions." end
	local slash = rawget(_G, "SlashCmdList")
	local db = rawget(_G, "JustFixDB")
	local fixes = type(db) == "table" and type(db.fixes) == "table" and db.fixes or nil
	if type(slash) == "table" and type(slash.JUSTFIX) == "function" and fixes and fixes.sharedScan ~= false then
		return "Update them with Scan for all at the auction house (/justfix scan)."
	end
	return "Update AH values for better decisions."
end

-- What this visit's automatic repair cost, until the summary has said it. The game's "You
-- gained" line has it taken off, so unsaid it seems to contradict the sale total.
local repairCostText = nil

-- Once-only sale summary, shared by the sell-loop completion and merchant close. A repair is
-- added to it, or said by itself when nothing was sold.
local function PrintSaleSummary()
	local repair = repairCostText
	repairCostText = nil
	local report = not saleSummaryPrinted and JustJunk.ItemEngine.GetSellSessionReport()
	if not (report and report.soldCount and report.soldCount > 0) then
		if repair then JustJunk.Utils.Print("Repaired for " .. repair) end
	else
		JustJunk.Utils.Print("Sold " .. report.soldCount .. " item(s) for " .. JustJunk.Utils.FormatMoney(report.totalValue or 0)
			.. (repair and ", repaired for " .. repair or ""))
		if (report.staleValueCount or 0) > 0 then
			JustJunk.Utils.Print(report.staleValueCount .. " item(s) had missing or old AH values. " .. UpdateValuesAdvice())
		end
		saleSummaryPrinted = true
	end
end

local function HandleAutoRepair()
	if not (CanMerchantRepair and GetRepairAllCost and RepairAllItems) then return end
	local ok, cost, useGuild, personalFunds = pcall(function()
		if not CanMerchantRepair() then return 0, false, 0 end
		local repairCost, canRepair = GetRepairAllCost()
		if not canRepair or not repairCost or repairCost <= 0 then return 0, false, 0 end
		local guild = false
		if CanGuildBankRepair and GetGuildBankWithdrawMoney and GetGuildBankMoney and CanGuildBankRepair() then
			local allowance, balance = GetGuildBankWithdrawMoney(), GetGuildBankMoney()
			guild = type(allowance) == "number" and type(balance) == "number"
				and (allowance == -1 or allowance >= repairCost) and balance >= repairCost
		end
		return repairCost, guild, GetMoney and GetMoney()
	end)
	if not ok then
		JustJunk.Utils.Print("Could not check repair funding: " .. tostring(cost))
		return
	end
	if cost <= 0 then return end
	local canPayPersonally = type(personalFunds) == "number" and personalFunds >= cost
	if not useGuild and not canPayPersonally then
		JustJunk.Utils.Debug("Core", "Repair skipped: insufficient available funds")
		return
	end

	local repaired, err = pcall(RepairAllItems, useGuild)
	if not repaired and useGuild and canPayPersonally then
		JustJunk.Utils.Debug("Core", "Guild repair request failed; trying personal funds: " .. tostring(err))
		repaired, err = pcall(RepairAllItems, false)
		useGuild = false
	end
	if not repaired then
		JustJunk.Utils.Print("Repair request failed: " .. tostring(err))
		return
	end
	repairCostText = JustJunk.Utils.FormatMoney(cost) .. (useGuild and " (guild bank)" or "")
end

local function SellItems()
	if merchantSalePaused or not sellingActive or not MerchantFrame or not MerchantFrame:IsShown() then
		sellingActive = false
		return
	end
	
	if JustJunk.ItemEngine.SellNextItem() then
		JustJunk.Utils.ScheduleOnce('sell_items', SELL_THROTTLE, SellItems)
	else
		sellingActive = false
		PrintSaleSummary()
		-- Quick tidy once the sell pass is done, to compact the emptied slots: none without a sale.
		if JustJunk.ItemEngine.GetSellSessionReport().soldCount > 0 or #JustJunk.ItemEngine.GetSentSales() > 0 then
			JustJunk.SortEngine.SortAfterSale()
		end
		JustJunk.Utils.Debug("Core", "Item selling completed")
	end
end

local function OnConfigChanged(module, key, value)
	if module == "merchant" then
		if key == "enabled" and value == false then
			sellingActive = false
		end

		if key == "replaceJunkWhenFull" and value ~= true then
			CancelPendingLootReplacement()
		end

		if key == "preferredPricingSource" then
			JustJunk.MarketEngine.ClearCache()
		end
	end
end

local function OnMerchantShow()
	if not GetConfig("enabled") or not JustJunk.ConfigModule.Get("merchant", "enabled") then
		return
	end

	-- Repair the instant the merchant opens, before the sell delay and the
	-- frame/junk re-checks below. A transient merchant (e.g. some delve vendors)
	-- can close or fail those re-checks before the delayed sell pass runs;
	-- repair must not be lost with it.
	HandleAutoRepair()

	if merchantSalePaused then return end
	if sellingActive then
		JustJunk.Utils.Debug("Core", "Merchant show: Already selling")
		return
	end
	
	-- Reset selling session
	JustJunk.ItemEngine.ResetSellSession()
	saleSummaryPrinted = false
	JustJunk.MarketEngine.ClearCache()
	
	JustJunk.Utils.Debug("Core", "Merchant opened - starting selling process")
	
	-- Add a small delay before selling starts.
	JustJunk.Utils.ScheduleOnce('merchant_start', MERCHANT_DELAY, function()
		if merchantSalePaused then return end
		if not GetConfig("enabled") or not JustJunk.ConfigModule.Get("merchant", "enabled") then 
			return 
		end
		
		if not MerchantFrame or not MerchantFrame:IsShown() then
			JustJunk.Utils.Debug("Core", "Merchant closed during delay")
			return
		end
		
		-- Vendor capability, not bag contents: this is what gates the Sell All Junk
		-- button's visibility, while the button's enabled state tracks the junk count
		-- separately. A vendor that fails it buys nothing, so skipping the sell pass
		-- avoids an error per item.
		if C_MerchantFrame and C_MerchantFrame.IsSellAllJunkEnabled and not C_MerchantFrame.IsSellAllJunkEnabled() then
			JustJunk.Utils.Debug("Core", "Vendor does not buy items")
			PrintSaleSummary()
			return
		end

		-- Let WoW bulk-sell grey junk natively first (instant, respects the bag
		-- exclude-from-junk flag); the per-item loop then handles selective selling.
		-- An error sells nothing in bulk: the loop keeps, and reports, what it can't judge.
		JustJunk.Utils.SafeCall(JustJunk.ItemEngine.SellGreyJunkNatively)

		-- Start intelligent selling
		sellingActive = true
		JustJunk.Utils.ScheduleOnce('sell_items', SELL_THROTTLE, SellItems)
	end)
end

local function OnMerchantClosed()
	sellingActive = false
	merchantSalePaused = false
	PrintSaleSummary()
	JustJunk.ItemEngine.ResetSellSession()
	JustJunk.MarketEngine.ClearCache()
	if CursorHasItem and CursorHasItem() then ClearCursor() end
end

----------------------------------------------------------------------
-- Event System
----------------------------------------------------------------------

local function GetLootSlotCount(slot)
	local _, _, count, _, _, isLocked = GetLootSlotInfo(slot)
	if isLocked or not count or count < 1 then return nil end
	return count
end

local function FindPendingLootSlots()
	local candidates = {}
	-- Native auto-loot and addons with cached LootSlot references bypass Lua hooks.
	for slot = 1, GetNumLootItems() do
		local link = GetLootSlotLink(slot)
		if link then
			local count = GetLootSlotCount(slot)
			if count then
				candidates[#candidates + 1] = {
					slot = slot, link = link, count = count, isQuestLoot = IsQuestLoot(slot, link),
				}
			end
		end
	end
	return candidates
end

-- quietWhenFree: the check was not caused by a bags-full error (a stalled loot can be stuck for
-- other reasons), so a free bag slot is nothing to report.
local function HandleFullBags(notify, retries, quietWhenFree)
	if pendingLootReplacement or pendingCleanup or not CanReplaceLoot()
		or not (StaticPopup_Show and StaticPopupDialogs and GetLootSlotLink and GetLootSlotInfo
			and LootSlot and DeleteCursorItem and C_Container.PickupContainerItem) then
		return
	end

	local candidates = FindPendingLootSlots()
	if #candidates == 0 then
		if (retries or 0) < 5 then
			local generation = lootGeneration
			JustJunk.Utils.ScheduleOnce("loot_state_retry", 0.1, function()
				if lootGeneration == generation then HandleFullBags(notify, (retries or 0) + 1, quietWhenFree) end
			end)
			return
		end
		local slots = GetNumLootItems()
		if notify and slots == 0 and not lootWindowOpen then
			local junk = JustJunk.ItemEngine.FindLowestValueJunkForRoom()
			if junk then
				pendingLootReplacement = { phase = "confirm_destroy", noLoot = true, junk = junk }
				if not StaticPopup_Show(MAKE_ROOM_POPUP, DescribeJunk(junk), nil, pendingLootReplacement) then
					JustJunk.Utils.Print("Could not show the make-room confirmation; nothing was destroyed.")
					CancelPendingLootReplacement()
				end
			elseif not lootSkipMessagePrinted then
				JustJunk.Utils.Print("Make Room: no safely priced junk or a general-purpose slot is already free. No items were destroyed.")
				lootSkipMessagePrinted = true
			end
			return
		end
		JustJunk.Utils.Debug("Core", "Make Room: no readable unlocked loot after retries; slots=" .. slots)
		for slot = 1, slots do
			local _, name, count, currency, quality, locked = GetLootSlotInfo(slot)
			JustJunk.Utils.Debug("Core", "Loot slot " .. slot .. ": link=" .. tostring(GetLootSlotLink(slot))
				.. ", name=" .. tostring(name) .. ", count=" .. tostring(count)
				.. ", currency=" .. tostring(currency) .. ", quality=" .. tostring(quality)
				.. ", locked=" .. tostring(locked))
		end
		return
	end

	local selectedLoot, junk, skipReason
	for _, candidate in ipairs(candidates) do
		local candidateJunk, reason = JustJunk.ItemEngine.FindLowestValueJunkForLoot(
			candidate.link, candidate.count, candidate.isQuestLoot
		)
		if candidateJunk then
			if not junk or (candidate.isQuestLoot and not selectedLoot.isQuestLoot)
				or (candidate.isQuestLoot == selectedLoot.isQuestLoot and candidateJunk.lootValue > junk.lootValue) then
				selectedLoot, junk = candidate, candidateJunk
			end
		else
			-- Loot that fits says nothing about the loot that is stuck.
			if not skipReason or reason ~= JustJunk.ItemEngine.FREE_SLOT_REASON then skipReason = reason end
			JustJunk.Utils.Debug("Core", "Loot replacement skipped: " .. reason)
		end
	end
	if not junk then
		if notify and not lootSkipMessagePrinted
			and not (quietWhenFree and skipReason == JustJunk.ItemEngine.FREE_SLOT_REASON) then
			JustJunk.Utils.Print("Make Room: " .. skipReason .. ". No items were destroyed.")
			lootSkipMessagePrinted = true
		end
		return
	end

	pendingLootReplacement = {
		phase = "confirm_destroy",
		lootSlot = selectedLoot.slot,
		lootLink = selectedLoot.link,
		lootCount = selectedLoot.count,
		isQuestLoot = selectedLoot.isQuestLoot,
		junk = junk,
	}
	local dialog = StaticPopup_Show(
		REPLACE_LOOT_POPUP,
		DescribeJunk(junk),
		selectedLoot.link .. " x" .. selectedLoot.count .. (selectedLoot.isQuestLoot
			and " (quest item)" or " (" .. JustJunk.Utils.FormatMoney(junk.lootValue) .. ")"),
		pendingLootReplacement
	)
	if not dialog then
		JustJunk.Utils.Print("Could not show the loot replacement confirmation; nothing was destroyed.")
		CancelPendingLootReplacement()
	end
end

local function ScheduleLootReplacementCheck(delay, notify, quietWhenFree)
	local generation = lootGeneration
	JustJunk.Utils.ScheduleOnce(notify and "loot_bags_full" or "loot_window_check", delay, function()
		if lootGeneration == generation then HandleFullBags(notify, nil, quietWhenFree) end
	end)
end

function JustJunk.OnLootStalled()
	if GetNumLootItems() == 0 then return end
	-- A stall is also reported for a loot that made no progress with bag space to spare. Only
	-- a bags-full error in this same frame makes a free slot worth a chat line.
	ScheduleLootReplacementCheck(0, true, bagsFullErrorAt ~= GetTime())
end

function JustJunk.SetAutoLootActive(active)
	autoLootActive = active == true
end

local function HandleBagUpdate()
	if pendingCleanup and pendingCleanup.phase == "deleting" then
		local cleanup = pendingCleanup
		if not C_Container.GetContainerItemInfo(cleanup.junk.bag, cleanup.junk.slot) then
			cleanup.destroyed = cleanup.destroyed + 1
			JustJunk.Utils.Print("Destroyed " .. cleanup.junk.itemLink .. ".")
			cleanup.phase = "scanning"
			JustJunk.Utils.ScheduleOnce("junk_cleanup_next", 0, function()
				if pendingCleanup == cleanup then ShowNextCleanupItem() end
			end)
		end
	end

	local pending = pendingLootReplacement
	if not pending or pending.phase ~= "deleting" then return end

	local current = C_Container.GetContainerItemInfo(pending.junk.bag, pending.junk.slot)
	if current then return end

	if pending.noLoot then
		JustJunk.Utils.Print("Destroyed " .. pending.junk.itemLink .. ". Retry looting manually.")
		CancelPendingLootReplacement()
		return
	end

	if not CanReplaceLoot() or not LootStillAvailable(pending) then
		JustJunk.Utils.Print("Junk was destroyed, but the loot cannot be retried safely. Loot manually.")
		CancelPendingLootReplacement()
		return
	end

	pendingLootReplacement = nil
	JustJunk.Utils.Print("Destroyed " .. pending.junk.itemLink .. " x" .. pending.junk.stackCount
		.. " to make room for " .. pending.lootLink .. ".")
	LootSlot(pending.lootSlot)
end

CancelPendingLootReplacement = function()
	pendingLootReplacement = nil
	lootGeneration = lootGeneration + 1
	lootSkipMessagePrinted = false
	if StaticPopup_Hide then
		StaticPopup_Hide(REPLACE_LOOT_POPUP)
		StaticPopup_Hide(MAKE_ROOM_POPUP)
	end
end

CancelCleanup = function()
	pendingCleanup = nil
	if StaticPopup_Hide then StaticPopup_Hide(CLEANUP_POPUP) end
end

ShowNextCleanupItem = function()
	local cleanup = pendingCleanup
	if not cleanup then return end
	if not CanDestroyJunk() or GetNumLootItems() > 0 then
		JustJunk.Utils.Print("Cleanup stopped; clear your cursor and leave combat or the loot window before restarting.")
		CancelCleanup()
		return
	end

	local junk, report, reason = JustJunk.ItemEngine.FindLowestValueJunkForCleanup(cleanup.cutoff)
	if not report then
		JustJunk.Utils.Print("Cleanup stopped: " .. reason .. ".")
		CancelCleanup()
		return
	end
	if not junk then
		JustJunk.Utils.Print("Cleanup finished: " .. cleanup.destroyed
			.. " stack(s) destroyed; no more eligible junk below the cleanup threshold.")
		CancelCleanup()
		return
	end

	cleanup.cutoff = report.cutoff
	cleanup.junk = junk
	cleanup.phase = "confirm_destroy"
	local dialog = StaticPopup_Show(CLEANUP_POPUP, DescribeJunk(junk),
		report.count .. " eligible stack(s), worth " .. JustJunk.Utils.FormatMoney(report.totalValue)
			.. " in total. Average occupied bag slot: " .. JustJunk.Utils.FormatMoney(report.average)
			.. ".\nJunk must be below " .. report.percent
			.. "% of that average, capped at " .. JustJunk.Utils.FormatMoney(report.cutoff)
			.. " for this pass (zero-value junk is also eligible). One stack is deleted per click.",
		cleanup)
	if not dialog then
		JustJunk.Utils.Print("Could not show the cleanup confirmation; nothing was destroyed.")
		CancelCleanup()
	end
end

function JustJunk.StartJunkCleanup()
	if pendingLootReplacement or pendingCleanup then
		JustJunk.Utils.Print("Finish or cancel the current junk confirmation first.")
		return
	end
	if not (StaticPopupDialogs and StaticPopup_Show and DeleteCursorItem and C_Container.PickupContainerItem) then
		JustJunk.Utils.Print("Item cleanup is not supported by this client.")
		return
	end
	pendingCleanup = { phase = "scanning", destroyed = 0 }
	ShowNextCleanupItem()
end

local function RegisterEvents()
	if not eventsRegistered then
		if not buybackHooked and type(hooksecurefunc) == "function" and type(BuybackItem) == "function" then
			hooksecurefunc("BuybackItem", function()
				if merchantSalePaused or not GetConfig("enabled")
					or not JustJunk.ConfigModule.Get("merchant", "enabled")
					or not MerchantFrame or not MerchantFrame:IsShown() then return end
				merchantSalePaused = true
				sellingActive = false
				JustJunk.SortEngine.CancelSort()
				PrintSaleSummary()
				JustJunk.Utils.Print("Auto-selling paused for this merchant visit after buyback.")
			end)
			buybackHooked = true
		end
		eventFrame:RegisterEvent("MERCHANT_SHOW")
		eventFrame:RegisterEvent("MERCHANT_CLOSED")
		eventFrame:RegisterEvent("UI_ERROR_MESSAGE")
		eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
		eventFrame:RegisterEvent("LOOT_SLOT_CLEARED")
		eventFrame:RegisterEvent("LOOT_CLOSED")
		eventFrame:RegisterEvent("LOOT_OPENED")
		eventFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
		eventsRegistered = true
		JustJunk.Utils.Debug("Core", "Events registered")
	end
end

local function UnregisterEvents()
	if eventsRegistered then
		eventFrame:UnregisterAllEvents()
		eventsRegistered = false
		lootWindowOpen = false
		-- MERCHANT_CLOSED, which clears these, is not heard while disabled.
		sellingActive = false
		merchantSalePaused = false
		repairCostText = nil
		CancelPendingLootReplacement()
		CancelCleanup()
		JustJunk.Utils.Debug("Core", "Events unregistered")
	end
end

----------------------------------------------------------------------
-- Main Event Handler
----------------------------------------------------------------------

eventFrame:SetScript("OnEvent", function(self, event, ...)
	-- Shift, Ctrl or Alt held skips the visit; CLOSED must always clean up.
	if event == "MERCHANT_SHOW" then
		-- A tidy still waiting for the last visit's sales would move this visit's items.
		JustJunk.SortEngine.CancelSort()
		if JustJunk.Utils.ShouldAutomate() then OnMerchantShow() end
	elseif event == "MERCHANT_CLOSED" then
		OnMerchantClosed()
	elseif event == "UI_ERROR_MESSAGE" then
		local _, message = ...
		if message and (message == ERR_INV_FULL or message == ERR_BAG_FULL or message == ERR_LOOT_BAG_FULL
			or message == ERR_LOOT_NO_SPACE or message == "Inventory is full.") then
			local now = GetTime()
			bagsFullErrorAt = now
			-- A loot closed in this frame was closed over this error by a handler that ran
			-- first. Had this one run first, that close would have cancelled its check, so
			-- none is scheduled: the no-loot Make Room prompt is not for a loot just put away.
			if lootClosedAt ~= now then
				ScheduleLootReplacementCheck(0, true)
			end
		end
	elseif event == "BAG_UPDATE_DELAYED" then
		HandleBagUpdate()
	elseif event == "LOOT_CLOSED" then
		if pendingLootReplacement then
			JustJunk.Utils.Debug("Core", "Make Room cancelled: LOOT_CLOSED")
		end
		lootWindowOpen = false
		autoLootActive = false
		lootClosedAt = GetTime()
		CancelPendingLootReplacement()
	elseif event == "LOOT_OPENED" then
		lootWindowOpen = true
		CancelCleanup()
		-- Let normal looting settle before checking what remains in full bags.
		ScheduleLootReplacementCheck(0.2, false)
	elseif event == "GET_ITEM_INFO_RECEIVED" then
		local _, success = ...
		if lootWindowOpen and success and CanReplaceLoot() then
			ScheduleLootReplacementCheck(0.1, false)
		end
	elseif event == "LOOT_SLOT_CLEARED" then
		local slot = ...
		if pendingLootReplacement and slot == pendingLootReplacement.lootSlot then
			if not LootStillAvailable(pendingLootReplacement) then
				JustJunk.Utils.Debug("Core", "Make Room cancelled: selected loot disappeared after LOOT_SLOT_CLEARED " .. tostring(slot))
				CancelPendingLootReplacement()
			end
		end
	end
end)

----------------------------------------------------------------------
-- Module API
----------------------------------------------------------------------

function JustJunk.SetupEvents()
	if GetConfig("enabled") then
		RegisterEvents()
	else
		UnregisterEvents()
	end
end

----------------------------------------------------------------------
-- Initialization
----------------------------------------------------------------------

local initFrame = CreateFrame("FRAME")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:SetScript("OnEvent", function(self, event, loadedAddonName)
	if loadedAddonName == addonName then
		-- Initialize config module first
		JustJunk.ConfigModule.Initialize()
		-- Before the modules: listeners run in this order, and the price cache must be
		-- cleared before the bag markers repaint.
		JustJunk.ConfigModule.RegisterSettingListener(OnConfigChanged)
		JustJunk.Utils.Debug("Core", "Config modules ready")
		
		-- Initialize other modules
		local loadedModules = {}
		for _, moduleName in ipairs(moduleList) do
			local module = JustJunk[moduleName]
			if module and module.Initialize then
				module.Initialize()
				loadedModules[#loadedModules + 1] = moduleName
			end
		end
		
		self:UnregisterEvent("ADDON_LOADED")
		JustJunk.SetupEvents()

		local loadMessage = "JustJunk loaded"
		if #loadedModules > 0 then
			loadMessage = loadMessage .. " (" .. table.concat(loadedModules, ", ") .. ")"
		end
		
		if JustJunk.ConfigModule.IsDebugMode() then
			print("|cff00ccff" .. loadMessage .. "|r")
		end
	end
end)