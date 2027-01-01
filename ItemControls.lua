----------------------------------------------------------------------
-- ItemControls.lua - Item tooltips: auction value and decision
--
-- On any item's tooltip the auction value JustJunk uses for it:
--   JustJunk AH value 39s (sold by vendors)
-- Then at most one line on a bag item's, answering one question: will
-- JustJunk sell this?
--   JustJunk sell (low AH value)
--   JustJunk keep (Tailoring material)
-- A sale always shows. A keep shows only when its reason is news, so no such line
-- means JustJunk won't sell the item. Greys (the game already marks them),
-- keeps the game's own tooltip explains (Soulbound, Quest Item, refund timers)
-- and internal reasons get no line. Gear that JustGear's line already explains
-- is left to it. A verdict that rested on a missing or old auction value adds
-- "update AH values". TooltipStyle.lua sets the look.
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
	["no AH value, safe to sell"] = "no AH value",
	["not worth the AH trip"] = "low AH value",
	["too few to be worth a bag slot"] = "too few for a slot",
	["recipe already known"] = "already known",
	["manual sell override"] = "marked to sell",
	["outgrown consumable"] = "outgrown",
	["soulbound item - auction value irrelevant"] = false,
	["quest loot replacement"] = false,
	-- keep
	["non-grey item, unknown market value"] = "unknown value",
	["AH value loading"] = "AH value loading",
	["combat helper failed"] = "couldn't check",
	["decision failed"] = "couldn't check",
	["price source failed"] = "couldn't check",
	["no price source, auction value unknown"] = "no price source",
	["grey selling disabled"] = "junk selling off",
	["unknown recipe"] = "not learned",
	["manually kept"] = "marked to keep",
	["BoA/BoW item protected - other characters may need it"] = "for your alts",
	["battle pet item"] = "collectible",
	["toy collectible"] = "collectible",
	["mount item should not be sold"] = "collectible",
	["pet item should not be sold"] = "collectible",
	["housing item should not be sold"] = "housing",
	["currency item"] = "currency",
	["BoP crafting material should not be sold"] = "crafting material",
	["made for your class"] = "for your class",
	["pet food"] = "pet food",
	["poison ingredient"] = "poison ingredient",
	["you can decipher this"] = "decipherable",
	["soulbound consumable"] = "soulbound consumable",
	["pre-pull buff food"] = "buff food",
	["pre-pull buff"] = "buff item",
	["best healing item"] = "healing item",
	["best of its type"] = "best you have",
	["unopened, may hold loot"] = "open it first",
	["no auction house scan yet"] = "no AH scan yet",
	["recovery food"] = "recovery food",
	["recovery drink"] = "recovery drink",
	["recovery bandage"] = "bandage",
	["disenchant for enchanting materials"] = "to disenchant",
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
	{ "^quality too high", "above sell quality" },
	{ "^(.+) selling disabled$", "%1 selling off" },
	{ "^crafting material %((.+)%)$", "%1 material" },
	{ "^disenchant: Enchanting skill", "disenchant for skill" },
	{ "^tool for (.+)$", "%1 tool" },
}

-- "always kept: <why>". Legendary, key, bag, tabard and quest starters are
-- left out: the game's tooltip already says so.
local ALWAYS_KEPT_TEXT = {
	["essential item"] = "essential item",
	["class reagent"] = "class reagent",
	["fishing pole"] = "fishing gear",
	["fishing gear"] = "fishing gear",
}

-- Reasons from the gear rules (ItemEngine's CheckItemLevel). They depend on what
-- is worn and on gear scoring, so they are left to JustGear's line when it shows
-- one and dropped in combat, when gear scoring waits.
local GEAR_TEXT = {
	["gear your class can never use"] = "can't use",
	["armor you can't wear yet"] = "can't use yet",
	["confirmed Forever gear-score non-upgrade"] = "no upgrade",
	["confirmed gear-score non-upgrade"] = "no upgrade",
	["within safety margin, not a Pawn upgrade"] = "no upgrade",
	["wrong armor type for class"] = "wrong armor type",
	["Forever gear-score upgrade"] = "upgrade",
	["Forever gear-score upgrade once you can use it"] = "upgrade, once usable",
	["gear-score upgrade"] = "upgrade",
	["gear-score upgrade once you can use it"] = "upgrade, once usable",
	["upgrade scoring unavailable, keeping"] = false,
	["upgrade scoring failed, keeping"] = false,
	["upgrade scoring response invalid, keeping"] = false,
	["item level unknown, keeping"] = false,
}

local GEAR_PATTERNS = {
	{ "^gear for your (.+) role$", "%1 gear" },
	-- Also the scorer-fallback form "<scorer reason>; below safety threshold (...)".
	{ "below safety threshold", "low item level" },
	{ "^within safety margin %(", "near your item level" },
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
local UPDATE_VALUES_TEXT = "update AH values"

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

-- What auctioning gains over vendoring, after costs: "AH +12 40", "each" for a stack
-- judged per item.
local function AuctionGain(reason)
	if not reason:find("^worth more on AH") then return nil end
	local profit, each = reason:match(", ([^,]-) profit( ?e?a?c?h?) after costs%)$")
	local amount = profit and Amount(tonumber(profit:match("(%d+)g")), tonumber(profit:match("(%d+)s")),
		tonumber(profit:match("(%d+)c")))
	if not amount then return "worth auctioning" end
	return "AH +" .. amount .. (each == " each" and " each" or "")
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
		return "your call", true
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

function JustJunk.ItemControls.AppendDecisionTooltip(tooltip, bag, slot)
	if tooltip:IsForbidden() or IsSecret(bag) or IsSecret(slot)
		or type(bag) ~= "number" or type(slot) ~= "number"
		or bag < 0 or bag > JustJunk.BAG_CONSTANTS.MAX_BAGS
		or JustJunk.ConfigModule.Get(nil, "enabled") ~= true
		or JustJunk.ConfigModule.Get("merchant", "showDecisionTooltips") == false
		or tooltip.justJunkDecisionShown then return end
	local ok, shouldSell, reason, source, data = pcall(JustJunk.ItemEngine.GetBagSlotDecision, bag, slot)
	if not ok then
		JustJunk.Utils.Debug("Tooltip", "Decision failed: " .. tostring(shouldSell))
		return
	end
	if IsSecret(reason) or type(reason) ~= "string" then return end
	local quality = data and data.quality
	if shouldSell and (GREY_SALE[reason] or (not IsSecret(quality) and quality == 0)) then return end
	-- With Merchant Automation off nothing sells, as the bag markers show.
	if shouldSell and JustJunk.ConfigModule.Get("merchant", "enabled") == false then return end
	local text, gear = Classify(reason)
	if gear then
		if InCombatLockdown and InCombatLockdown() then return end
		local shown, kind = JustGearVerdict(data and data.itemLink, tooltip)
		-- JustGear can't say yet: its line may still come, so a gear keep waits.
		if shown == nil and not shouldSell then return end
		-- JustGear's line (or Pawn's, for a gain JustGear confirmed) already says why a gear
		-- item is kept, and why it sells when it reads "no upgrade". A sale against any other
		-- verdict keeps its reason, since nothing else on the tooltip explains it.
		if shouldSell then
			if shown and kind == "no_upgrade" then text = false end
		elseif shown or kind == "upgrade" then
			return
		end
	end
	if not (shouldSell or text) then return end
	local hexKey = shouldSell and "sell" or "keep"
	local quals = { text or nil }
	-- Under pcall like the decision: a failed lookup must not cost the line itself.
	local staleOk, stale = pcall(JustJunk.ItemEngine.GetStaleAuctionValue, source, data)
	if staleOk and stale then
		-- The note is the part the player can act on: where reason and note
		-- together pass the fit limit, the note stays and the reason goes.
		if text and #TooltipStyle.Fit(hexKey, { text, UPDATE_VALUES_TEXT }) == #TooltipStyle.Fit(hexKey, quals) then
			quals = {}
		end
		quals[#quals + 1] = UPDATE_VALUES_TEXT
	end
	local body = TooltipStyle.Fit(hexKey, quals)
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

-- The auction value line for the tooltip's item, or nil for none.
local function AuctionValueLine(tooltip, data)
	local _, link = TooltipUtil.GetDisplayedItem(tooltip)
	if IsSecret(link) or type(link) ~= "string" or IsBound(data) then return nil end
	local _, _, quality, _, _, _, _, maxStack = C_Item.GetItemInfo(link)
	if not quality or quality == 0 then return nil end
	local market, preferred = JustJunk.MarketEngine, JustJunk.ConfigModule.Get("merchant", "preferredPricingSource")
	local price, source = market.GetPrice(link, preferred)
	local amount = Amount(math.floor(price / 10000), math.floor(price / 100) % 100, math.floor(price) % 100)
	if not amount then return nil end
	local note
	if market.IsSoldByVendors(link) then
		note = "sold by vendors"
	elseif market.IsPriceOld(link, source) then
		note = "old price"
	end
	return TooltipStyle.Fit("AH value " .. amount .. (maxStack and maxStack > 1 and " each" or ""), { note })
end

local function AppendAuctionValue(tooltip, data)
	if (tooltip ~= GameTooltip and tooltip ~= rawget(_G, "ItemRefTooltip")) or tooltip:IsForbidden() then return end
	local wanted = ShowsAuctionValue()
	SyncOribosLines(wanted)
	if not wanted then return end
	local ok, body = pcall(AuctionValueLine, tooltip, data)
	if not ok then
		JustJunk.Utils.Debug("Tooltip", "Auction value failed: " .. tostring(body))
	elseif body then
		local r, g, b = TooltipStyle.RGB("keep")
		tooltip:AddLine(TooltipStyle.Line(body, "keep"), r, g, b, true)
	end
end

function JustJunk.ItemControls.Initialize()
	local processor = rawget(_G, "TooltipDataProcessor")
	if processor and processor.AddTooltipPostCall then
		processor.AddTooltipPostCall(Enum.TooltipDataType.Item, AppendAuctionValue)
		local frame = CreateFrame("Frame")
		frame:RegisterEvent("PLAYER_LOGOUT")
		frame:SetScript("OnEvent", function() SyncOribosLines(false) end)
	end
	if GameTooltip and GameTooltip.SetBagItem and type(hooksecurefunc) == "function" then
		GameTooltip:HookScript("OnTooltipCleared", function(tooltip) tooltip.justJunkDecisionShown = nil end)
		hooksecurefunc(GameTooltip, "SetBagItem", JustJunk.ItemControls.AppendDecisionTooltip)
	end
end
