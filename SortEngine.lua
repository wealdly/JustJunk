----------------------------------------------------------------------
-- SortEngine.lua - Lightweight inventory sort after auto-sale
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.SortEngine = {}

local C_Container = C_Container
local InCombatLockdown = InCombatLockdown
-- Seconds to wait for sold items to leave the bags before tidying anyway.
local MAX_SALE_WAIT = 2

local frame = CreateFrame("Frame")
local sentSales = nil -- the sales a tidy is waiting for, or nil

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

local function AllSalesAnswered()
	for _, sale in ipairs(sentSales) do
		local info = C_Container.GetContainerItemInfo(sale.bag, sale.slot)
		if info and info.itemID == sale.itemID then return false end
	end
	return true
end

function JustJunk.SortEngine.CancelSort()
	sentSales = nil
	frame:UnregisterEvent("BAG_UPDATE_DELAYED")
end

local function SortNow()
	if not sentSales then return end
	JustJunk.SortEngine.CancelSort()
	if SafeToSort() then pcall(C_Container.SortBags) end
end

frame:SetScript("OnEvent", function()
	if sentSales and AllSalesAnswered() then SortNow() end
end)

-- Quick tidy after the addon's own auto-sale, to compact the emptied slots. The server
-- empties them up to half a second after the sale, so it waits for the bag update that
-- shows them empty. Part of the auto-sell flow, so it always runs (safety guards aside).
function JustJunk.SortEngine.SortAfterSale()
	sentSales = JustJunk.ItemEngine.GetSentSales()
	if AllSalesAnswered() then return SortNow() end
	frame:RegisterEvent("BAG_UPDATE_DELAYED")
	JustJunk.Utils.ScheduleOnce("jj_sort_after_sale", MAX_SALE_WAIT, SortNow)
end
