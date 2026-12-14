----------------------------------------------------------------------
-- SortEngine.lua - Lightweight inventory sort after auto-sale
-- Author: wealdly | Version: 1.0.0
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.SortEngine = {}

local C_Container = C_Container
local InCombatLockdown = InCombatLockdown
local POST_SALE_DELAY = 0.2

-- Never sort while a bank or guild bank is open. Query the interaction manager,
-- not just the frames: a custom bag addon can hide BankFrame while the bank is
-- still open, and sorting then would race a bank move.
local function InBankingContext()
	local pim = C_PlayerInteractionManager
	local IT = Enum and Enum.PlayerInteractionType
	if pim and pim.IsInteractingWithNpcOfType and IT then
		if IT.Banker and pim.IsInteractingWithNpcOfType(IT.Banker) then return true end
		if IT.AccountBanker and pim.IsInteractingWithNpcOfType(IT.AccountBanker) then return true end
		if IT.GuildBanker and pim.IsInteractingWithNpcOfType(IT.GuildBanker) then return true end
	end
	if BankFrame and BankFrame:IsShown() then return true end
	if GuildBankFrame and GuildBankFrame:IsShown() then return true end
	return false
end

-- Safety guards. C_Container.SortBags() only ever sorts the inventory (backpack
-- + equipped bags), never the bank/warband, so scope is correct by construction.
local function SafeToSort()
	if not JustJunk.ConfigModule then return false end
	if JustJunk.ConfigModule.Get(nil, "enabled") == false then return false end
	if not (C_Container and C_Container.SortBags) then return false end
	if InCombatLockdown() then return false end
	if InBankingContext() then return false end
	return true
end

-- Quick tidy right after the addon's own auto-sale, to compact the emptied slots.
-- Part of the auto-sell flow, so it always runs (safety guards aside).
function JustJunk.SortEngine.SortAfterSale()
	JustJunk.Utils.ScheduleOnce("jj_sort_after_sale", POST_SALE_DELAY, function()
		if SafeToSort() then pcall(C_Container.SortBags) end
	end)
end
