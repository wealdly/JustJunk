----------------------------------------------------------------------
-- ItemControls.lua - The JustJunk line on item tooltips
--
-- One line: what to do, why, then the vendor and the auction price of the stack.
--   Auction: worth more than vendoring        16c / 39s
--   Vendor: not worth auctioning               7c / 35c
--   Keep: food that gives a buff              20c / 2s
-- "Vendor" means JustJunk sells it. It stands in for the game's Sell Price line and for
-- Oribos Exchange's lines. With Auction Value in Tooltips off only the left part shows, on
-- bag items, and only when it is news: always for a sale, for a keep when its reason is not
-- plain from the game's tooltip. TooltipStyle.lua sets the look.
-- Engine reasons are written for /jj debug; only the ones that tell the
-- player something become a qualifier here.
----------------------------------------------------------------------

local addonName, JustJunk = ...
JustJunk.ItemControls = {}

local TooltipStyle = JustJunk.TooltipStyle

-- Exact engine reasons: a short phrase, or false for none. A sale with no
-- phrase shows the bare verdict; a keep with none shows no line.
local REASON_TEXT = {
	-- sell
	["no AH value, safe to sell"] = "no auction value",
	["not worth the AH trip"] = "not worth auctioning",
	["too few to be worth a bag slot"] = "too few to be worth a bag slot",
	["recipe already known"] = "you already know this recipe",
	["manual sell override"] = "you marked it to sell",
	["outgrown consumable"] = "you have outgrown it",
	["soulbound item - auction value irrelevant"] = "can't be auctioned",
	["quest loot replacement"] = false,
	-- keep
	["non-grey item, unknown market value"] = "auction value unknown",
	["AH value loading"] = "auction prices still loading",
	["combat helper failed"] = "couldn't check it",
	["decision failed"] = "couldn't check it",
	["price source failed"] = "couldn't check it",
	["no price source, auction value unknown"] = "no price addon to check it",
	["grey selling disabled"] = "selling gray junk is off",
	["unknown recipe"] = "you haven't learned this recipe",
	["manually kept"] = "you marked it to keep",
	["BoA/BoW item protected - other characters may need it"] = "your alts may need it",
	["battle pet item"] = "collectible",
	["toy collectible"] = "collectible",
	["mount item should not be sold"] = "collectible",
	["pet item should not be sold"] = "collectible",
	["housing item should not be sold"] = "housing item",
	["currency item"] = "currency",
	["BoP crafting material should not be sold"] = "crafting material",
	["made for your class"] = "made for your class",
	["pet food"] = "food for your pet",
	["poison ingredient"] = "used in your poisons",
	["you can decipher this"] = "you can decipher it",
	["soulbound consumable"] = "soulbound consumable",
	["pre-pull buff food"] = "food that gives a buff",
	["pre-pull buff"] = "gives a buff before a fight",
	["best healing item"] = "your best healing item",
	["best of its type"] = "best of its type you carry",
	["unopened, may hold loot"] = "Open: may hold loot",
	["no auction house scan yet"] = "scan the auction house first",
	["recovery food"] = "food to restore health",
	["recovery drink"] = "drink to restore mana",
	["recovery bandage"] = "bandage for healing",
	["disenchant for enchanting materials"] = "Disenchant: for its materials",
	-- keep: the game's own tooltip already says it
	["refundable purchase"] = false,
	["still tradeable with your group"] = false,
	["equipment set item"] = false,
	-- keep: internal
	["unsupported item class"] = false,
	["protected item"] = false,
}

-- Reasons carrying details (numbers, names): first match wins. A replacement may
-- use the pattern's capture as %1.
local REASON_PATTERNS = {
	{ "^quality too high", "rarer than you allow to sell" },
	{ "^(.+) selling disabled$", "%1 selling is off" },
	{ "^crafting material %((.+)%)$", "material for %1" },
	{ "^disenchant: Enchanting skill", "Disenchant: can raise your skill" },
	{ "^tool for (.+)$", "tool for %1" },
}

-- "always kept: <why>". Legendary, key, bag, tabard and quest starters are
-- left out: the game's tooltip already says so.
local ALWAYS_KEPT_TEXT = {
	["essential item"] = "essential item, never sold",
	["class reagent"] = "reagent for class spells",
	["fishing pole"] = "fishing gear",
	["fishing gear"] = "fishing gear",
}

-- Reasons from the gear rules (ItemEngine's CheckItemLevel). They depend on what
-- is worn and on gear scoring, so they are left to JustGear's line when it shows
-- one and dropped in combat, when gear scoring waits.
local GEAR_TEXT = {
	["gear your class can never use"] = "your class can't use it",
	["armor you can't wear yet"] = "you can't wear it yet",
	["confirmed Forever gear-score non-upgrade"] = "not an upgrade for you",
	["confirmed gear-score non-upgrade"] = "not an upgrade for you",
	["within safety margin, not a Pawn upgrade"] = "not an upgrade for you",
	["wrong armor type for class"] = "wrong armor type for you",
	["Forever gear-score upgrade"] = "an upgrade for you",
	["Forever gear-score upgrade once you can use it"] = "an upgrade once you can use it",
	["gear-score upgrade"] = "an upgrade for you",
	["gear-score upgrade once you can use it"] = "an upgrade once you can use it",
	["upgrade scoring unavailable, keeping"] = false,
	["upgrade scoring failed, keeping"] = false,
	["upgrade scoring response invalid, keeping"] = false,
	["item level unknown, keeping"] = false,
}

local GEAR_PATTERNS = {
	{ "^gear for your (.+) role$", "gear for your %1 role" },
	-- Also the scorer-fallback form "<scorer reason>; below safety threshold (...)".
	{ "below safety threshold", "item level too low" },
	{ "^within safety margin %(", "close to your item level" },
}

-- Gear-scorer reasons behind "upgrade score unknown" that are no call for the
-- player to make: the scorer can't say yet, or doesn't score the item.
-- Anything else (an effect, a set bonus) is the player's call.
local NOT_YOUR_CALL = {
	["scoring deferred during combat"] = true,
	["item data unavailable"] = true,
	["stat data unavailable"] = true,
	["scoring modules unavailable"] = true,
	["selected Pawn scale score unavailable"] = true,
	["invalid item link"] = true,
	["no JustGear stat weights for this specialization"] = true,
	["item slot not evaluated"] = true,
	["profession tool protected"] = true,
	["off-role primary stats not evaluated"] = true,
	["no hand free for this off-hand item"] = true,
	-- Worded this way by scorers from before gear scoring moved to JustGear.
	["off-hand requires a different main hand"] = true,
	["item requirements not met"] = true,
	["no verdict"] = true,
}

-- Added to a line whose verdict rested on an auction value that is missing or old.
local UPDATE_VALUES_TEXT = "scan for new prices"

-- Answers given before the item was looked at.
local NOT_JUDGED = { ["empty slot"] = true, ["locked slot"] = true, ["item info unavailable"] = true }

-- Grey sales: the game's grey item name already says junk.
local GREY_SALE = {
	["grey item, safe to sell"] = true,
	["grey junk"] = true,
}

local function IsSecret(value)
	return issecretvalue and issecretvalue(value)
end

local function MatchPatterns(patterns, reason)
	for _, entry in ipairs(patterns) do
		local capture = reason:match(entry[1])
		if capture then
			return (entry[2]:gsub("%%1", function() return capture end))
		end
	end
	return nil
end

-- An amount with the game's coin icons, or nil for none. Copper is dropped once there is
-- silver, and silver from 100g up, to keep the line short.
local function Amount(gold, silver, copper)
	local coin = TooltipStyle.Coins()
	if gold and gold >= 100 then
		return gold .. coin.g
	elseif gold and gold > 0 then
		return gold .. coin.g .. (silver and silver > 0 and " " .. silver .. coin.s or "")
	elseif silver and silver > 0 then
		return silver .. coin.s
	elseif copper and copper > 0 then
		return copper .. coin.c
	end
	return nil
end

-- What auctioning gains over vendoring, after costs, "each" for a stack judged per item.
local WORTH_AUCTIONING = "Auction: worth more than vendoring"
local function AuctionGain(reason)
	if not reason:find("^worth more on AH") then return nil end
	local profit, each = reason:match(", ([^,]-) profit( ?e?a?c?h?) after costs%)$")
	local amount = profit and Amount(tonumber(profit:match("(%d+)g")), tonumber(profit:match("(%d+)s")),
		tonumber(profit:match("(%d+)c")))
	if not amount then return WORTH_AUCTIONING end
	return "Auction: gains " .. amount .. (each == " each" and " each" or "")
end

-- The short reason (or false for none) and whether it comes from the gear rules.
local function Classify(reason)
	local text = REASON_TEXT[reason]
	if text ~= nil then return text, false end
	text = GEAR_TEXT[reason]
	if text ~= nil then return text, true end
	local kept = reason:match("^always kept: (.+)$")
	if kept then return ALWAYS_KEPT_TEXT[kept] or false, false end
	local unknown = reason:match("^upgrade score unknown, keeping: (.+)$")
	if unknown then
		if NOT_YOUR_CALL[unknown] then return false, true end
		return "can't be scored, your call", true
	end
	text = MatchPatterns(GEAR_PATTERNS, reason)
	if text then return text, true end
	return AuctionGain(reason) or MatchPatterns(REASON_PATTERNS, reason) or false, false
end

-- The short reason for a tooltip, or nil for none.
local function ShortReason(reason)
	return Classify(reason) or nil
end
JustJunk.ItemControls.ShortReason = ShortReason

-- JustGear's own line for this item: shown, kind (see Documentation/API.md).
-- JustGear missing, older than TooltipVerdict or failing counts as no line;
-- nil means JustGear can't say yet.
local function JustGearVerdict(link, tooltip)
	local justGear = rawget(_G, "JustGear")
	local api = type(justGear) == "table" and justGear.API
	local verdict = type(api) == "table" and api.TooltipVerdict
	if type(verdict) ~= "function" then return false, "none" end
	local ok, shown, kind = pcall(verdict, link, tooltip)
	if not ok then
		JustJunk.Utils.Debug("Tooltip", "JustGear tooltip verdict failed: " .. tostring(shown))
		return false, "none"
	end
	return shown, kind
end

-- What to do with the bag item and why, as the line's text and its colour key, or nil for no line.
-- On its own (combined false) a line shows only when it is news. Beside the prices every bag item
-- gets its action, and a gain the auction price shows is not spelled out.
local function Decision(tooltip, bag, slot, combined, auctionShown)
	if IsSecret(bag) or IsSecret(slot) or type(bag) ~= "number" or type(slot) ~= "number"
		or bag < 0 or bag > JustJunk.BAG_CONSTANTS.MAX_BAGS
		or JustJunk.ConfigModule.Get(nil, "enabled") ~= true
		or JustJunk.ConfigModule.Get("merchant", "showDecisionTooltips") == false then return nil end
	local ok, shouldSell, reason, source, data = pcall(JustJunk.ItemEngine.GetBagSlotDecision, bag, slot)
	if not ok then
		JustJunk.Utils.Debug("Tooltip", "Decision failed: " .. tostring(shouldSell))
		return nil
	end
	if IsSecret(reason) or type(reason) ~= "string" or NOT_JUDGED[reason] then return nil end
	-- With Merchant Automation off nothing sells, as the bag markers show.
	if shouldSell and JustJunk.ConfigModule.Get("merchant", "enabled") == false then return nil end
	local quality = data and data.quality
	if shouldSell and (GREY_SALE[reason] or (not IsSecret(quality) and quality == 0)) then
		if combined then return "Vendor: junk", "sell" end
		return nil
	end
	local text, gear = Classify(reason)
	if gear then
		if InCombatLockdown and InCombatLockdown() then return nil end
		local shown, kind = JustGearVerdict(data and data.itemLink, tooltip)
		-- JustGear's line (or Pawn's, for a gain JustGear confirmed) already says why a gear
		-- item is kept, and why it sells when it reads "no upgrade". A sale against any other
		-- verdict keeps its reason, since nothing else on the tooltip explains it. While JustGear
		-- can't say yet its line may still come, so a gear keep waits.
		if shouldSell then
			if shown and kind == "no_upgrade" then text = false end
		elseif shown == nil or shown or kind == "upgrade" then
			text = false
		end
	end
	if not (shouldSell or text or combined) then return nil end
	if text and auctionShown and AuctionGain(reason) then text = WORTH_AUCTIONING end
	local action = shouldSell and "Vendor" or "Keep"
	if text then
		-- A phrase that starts with an action of its own ("Disenchant: for its materials").
		local own, rest = text:match("^(%u%l+): (.+)$")
		if own then action, text = own, rest end
	end
	local quals = { text or nil }
	-- Under pcall like the decision: a failed lookup must not cost the line itself.
	local staleOk, stale = pcall(JustJunk.ItemEngine.GetStaleAuctionValue, source, data)
	if staleOk and stale then
		-- The note is the part the player can act on: where reason and note
		-- together pass the fit limit, the note stays and the reason goes.
		if text and #TooltipStyle.Fit(action, { text, UPDATE_VALUES_TEXT }) == #TooltipStyle.Fit(action, quals) then
			quals = {}
		end
		quals[#quals + 1] = UPDATE_VALUES_TEXT
	end
	return TooltipStyle.Fit(action, quals), shouldSell and "sell" or "keep"
end

-- The decision on a line of its own, where no line with the prices holds it.
function JustJunk.ItemControls.AppendDecisionTooltip(tooltip, bag, slot)
	if tooltip:IsForbidden() or tooltip.justJunkDecisionShown then return end
	local body, hexKey = Decision(tooltip, bag, slot, false, false)
	if not body then return end
	local r, g, b = TooltipStyle.RGB(hexKey)
	-- Wrapped as a safety net: a long profession name would otherwise widen the tooltip.
	tooltip:AddLine(TooltipStyle.Line(body, hexKey), r, g, b, true)
	tooltip.justJunkDecisionShown = true
	tooltip:Show()
end

-- With JustJunk's own price on the tooltip, Oribos Exchange's price lines are switched off through
-- its public function, for the session: its saved setting stays as the player left it. Lines the
-- player switched off stay off, and once they use /oetooltip, which calls the same function, their
-- choice stands.
local oribosHidden, hooked, ownCall, playerChose = false, false, false, false
local function SyncOribosLines(replace)
	local oribosTooltip = rawget(_G, "OETooltip")
	if type(oribosTooltip) ~= "function" or replace == oribosHidden or playerChose then return end
	if replace and select(2, pcall(oribosTooltip)) ~= true then return end
	if not hooked then
		hooked = true
		hooksecurefunc("OETooltip", function(...)
			if not ownCall and select("#", ...) > 0 then playerChose = true end
		end)
	end
	ownCall = true
	if pcall(oribosTooltip, not replace) then oribosHidden = replace end
	ownCall = false
end

local function ShowsAuctionValue()
	return JustJunk.ConfigModule.Get(nil, "enabled") == true
		and JustJunk.ConfigModule.Get("merchant", "showAuctionValue") == true
end

-- Whether the tooltip's binding line says the item can't be auctioned.
local function IsBound(data)
	local binding = Enum.TooltipDataItemBinding
	for _, line in ipairs(data.lines) do
		-- From here on the lines are those of the item a recipe makes.
		if line.type == Enum.TooltipDataLineType.NestedBlock then return false end
		if line.type == Enum.TooltipDataLineType.ItemBinding then
			return line.bonding ~= binding.BindOnEquip and line.bonding ~= binding.BindOnUse
		end
	end
	return false
end

-- The tooltips that get the line with the prices.
local function IsItemTooltip(tooltip)
	return (tooltip == GameTooltip or tooltip == rawget(_G, "ItemRefTooltip")) and not tooltip:IsForbidden()
		and tooltip:IsTooltipType(Enum.TooltipDataType.Item)
end

-- The game's Sell Price line of a tooltip being filled, kept off it until the line with the prices
-- stands in for it.
local sellPriceLines = setmetatable({}, { __mode = "k" })

-- True keeps the line off. A price range or an unreadable price is left to the game, noted as false.
local function TakeSellPriceLine(tooltip, line)
	if not ShowsAuctionValue() or not IsItemTooltip(tooltip) then return false end
	if IsSecret(line.price) or not line.price or (line.maxPrice and line.maxPrice > 0) then
		sellPriceLines[tooltip] = false
		return false
	end
	-- A recipe's own comes after that of the item it makes.
	sellPriceLines[tooltip] = line
	return true
end

-- An amount for the price column: silver under 10 keeps its copper, since there it still matters.
local function PriceText(copper)
	local gold, silver, rest = math.floor(copper / 10000), math.floor(copper / 100) % 100, math.floor(copper) % 100
	if gold == 0 and silver > 0 and silver < 10 and rest > 0 then
		local coin = TooltipStyle.Coins()
		return silver .. coin.s .. " " .. rest .. coin.c
	end
	return Amount(gold, silver, rest)
end

-- The auction price of one of the item and whether it is old, or nil when it has none worth
-- showing: bound, grey, sold by vendors or not priced.
local function AuctionPrice(link, quality, data)
	if not quality or quality == 0 or IsBound(data) then return nil end
	local market = JustJunk.MarketEngine
	if market.IsSoldByVendors(link) then return nil end
	local price, source = market.GetPrice(link, JustJunk.ConfigModule.Get("merchant", "preferredPricingSource"))
	if price < 1 then return nil end
	return price, market.IsPriceOld(link, source)
end

-- "vendor / auction" with the higher one bright, and the words that name them without a decision.
local function PriceColumn(vendor, auction, isOld)
	local auctionText = auction and PriceText(auction) .. (isOld and "?" or "")
	if not auction then
		if not vendor then return nil end
		return TooltipStyle.Line(PriceText(vendor), "keep"), "Vendor price"
	elseif not vendor then
		return TooltipStyle.Line("- / ", "dim") .. TooltipStyle.Line(auctionText, "keep"), "Vendor / auction"
	elseif vendor > auction then
		return TooltipStyle.Line(PriceText(vendor), "keep") .. TooltipStyle.Line(" / " .. auctionText, "dim"), "Vendor / auction"
	end
	return TooltipStyle.Line(PriceText(vendor) .. " / ", "dim") .. TooltipStyle.Line(auctionText, "keep"), "Vendor / auction"
end

-- The line's left text, colour key and right text; nothing when there is neither price nor decision.
local function PriceLine(tooltip, data, sellPrice)
	local _, link = TooltipUtil.GetDisplayedItem(tooltip)
	if IsSecret(link) or type(link) ~= "string" then error("no readable item link") end
	local info = tooltip:GetPrimaryTooltipInfo()
	local bag, slot
	if info and info.getterName == "GetBagItem" then bag, slot = info.getterArgs[1], info.getterArgs[2] end

	local vendor = sellPrice and sellPrice.price > 0 and sellPrice.price or nil
	local _, _, quality, _, _, _, _, _, _, _, unitPrice = C_Item.GetItemInfo(link)
	local auction, isOld = AuctionPrice(link, quality, data)
	-- The game leaves its line off some tooltips of items vendors do buy. In the bags it is missing
	-- only when they don't.
	if auction and not vendor and not bag and unitPrice and unitPrice > 0 then vendor = unitPrice end
	if auction then
		-- The game's price is for the whole stack, so the auction price is too.
		local count = 1
		if vendor and unitPrice and unitPrice > 0 and vendor % unitPrice == 0 then
			count = vendor / unitPrice
		elseif not vendor and bag then
			local item = C_Container.GetContainerItemInfo(bag, slot)
			count = item and item.stackCount or 1
		end
		auction = auction * count
	end

	local right, label = PriceColumn(vendor, auction, isOld)
	local body, hexKey = Decision(tooltip, bag, slot, true, auction ~= nil)
	return body or label, hexKey or "keep", right
end

local function AppendPriceLine(tooltip, data)
	local sellPrice = sellPriceLines[tooltip]
	sellPriceLines[tooltip] = nil
	if not IsItemTooltip(tooltip) then return end
	local wanted = ShowsAuctionValue()
	SyncOribosLines(wanted)
	if not wanted or sellPrice == false then return end
	local ok, left, hexKey, right = pcall(PriceLine, tooltip, data, sellPrice)
	if not ok then
		JustJunk.Utils.Debug("Tooltip", "Price line failed: " .. tostring(left))
		-- The game's own line, as it would have drawn it.
		if sellPrice then GameTooltip_OnTooltipAddMoney(tooltip, sellPrice.price, sellPrice.maxPrice) end
		return
	end
	if left then
		local r, g, b = TooltipStyle.RGB(hexKey)
		if right then
			tooltip:AddDoubleLine(TooltipStyle.Line(left, hexKey), right, r, g, b, 1, 1, 1, true)
		else
			tooltip:AddLine(TooltipStyle.Line(left, hexKey), r, g, b, true)
		end
	end
	tooltip.justJunkDecisionShown = true
end

function JustJunk.ItemControls.Initialize()
	local processor = rawget(_G, "TooltipDataProcessor")
	if processor and processor.AddTooltipPostCall and processor.AddLinePreCall then
		processor.AddLinePreCall(Enum.TooltipDataLineType.SellPrice, TakeSellPriceLine)
		processor.AddTooltipPostCall(Enum.TooltipDataType.Item, AppendPriceLine)
		local frame = CreateFrame("Frame")
		frame:RegisterEvent("PLAYER_LOGOUT")
		frame:SetScript("OnEvent", function() SyncOribosLines(false) end)
	end
	if GameTooltip and GameTooltip.SetBagItem and type(hooksecurefunc) == "function" then
		GameTooltip:HookScript("OnTooltipCleared", function(tooltip) tooltip.justJunkDecisionShown = nil end)
		hooksecurefunc(GameTooltip, "SetBagItem", JustJunk.ItemControls.AppendDecisionTooltip)
	end
end
