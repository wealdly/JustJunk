----------------------------------------------------------------------
-- ItemControls.lua - Item decision tooltips
--
-- At most one line on a bag item's tooltip, answering one question: will
-- JustJunk sell this?
--   JustJunk sell (low AH value)
--   JustJunk keep (Tailoring material)
-- A sale always shows. A keep shows only when its reason is news, so no line
-- means JustJunk won't sell the item. Greys (the game already marks them),
-- keeps the game's own tooltip explains (Soulbound, Quest Item, refund timers)
-- and internal reasons get no line. Gear that JustGear's line already explains
-- is left to it. A verdict that rested on a missing or old auction value adds
-- "update AH values". TooltipStyle.lua sets the look.
-- Engine reasons are written for /jj inspect; only the ones that tell the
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
	["extra stack"] = "extra stack",
	["soulbound item - auction value irrelevant"] = false,
	["quest loot replacement"] = false,
	-- keep
	["non-grey item, unknown market value"] = "unknown value",
	["AH value loading"] = "AH value loading",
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
	["you can decipher this"] = "decipherable",
	["soulbound consumable"] = "soulbound consumable",
	["pre-pull buff food"] = "buff food",
	["pre-pull buff"] = "buff item",
	["best healing item"] = "healing item",
	["best of its type"] = "best you have",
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
	["unpriced gear you can't use"] = "can't use",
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
	["grey fallback (uncached item info)"] = true,
}

-- Nothing for JustJunk to decide: no line at all.
local NO_LINE = {
	["empty slot"] = true,
	["invalid slot"] = true,
	["protected bag"] = true,
	["locked slot"] = true,
	["item info unavailable"] = true,
	["invalid item data"] = true,
	["item has no vendor value"] = true,
	["quest item cannot be sold"] = true,
	["always kept: no vendor value"] = true,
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

-- The short reason (or false for none) and whether it comes from the gear rules.
-- What auctioning gains over vendoring, after costs: "AH +12 40" with the game's
-- coin icons, "each" for a stack judged per item. Copper is dropped once there is
-- silver, and silver from 100g up, to keep the line short.
local function AuctionGain(reason)
	if not reason:find("^worth more on AH") then return nil end
	local profit, each = reason:match(", ([^,]-) profit( ?e?a?c?h?) after costs%)$")
	local gold = profit and tonumber(profit:match("(%d+)g"))
	local silver = profit and tonumber(profit:match("(%d+)s"))
	local copper = profit and tonumber(profit:match("(%d+)c"))
	local coin = JustJunk.TooltipStyle.Coins()
	local amount
	if gold and gold >= 100 then
		amount = gold .. coin.g
	elseif gold and gold > 0 then
		amount = gold .. coin.g
		if silver and silver > 0 then amount = amount .. " " .. silver .. coin.s end
	elseif silver and silver > 0 then
		amount = silver .. coin.s
	elseif copper and copper > 0 then
		amount = copper .. coin.c
	end
	if not amount then return "worth auctioning" end
	return "AH +" .. amount .. (each == " each" and " each" or "")
end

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
	if IsSecret(reason) or type(reason) ~= "string" or NO_LINE[reason] then return end
	local quality = data and data.quality
	if shouldSell and (GREY_SALE[reason] or (not IsSecret(quality) and quality == 0)) then return end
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

function JustJunk.ItemControls.Initialize()
	if GameTooltip and GameTooltip.SetBagItem and type(hooksecurefunc) == "function" then
		GameTooltip:HookScript("OnTooltipCleared", function(tooltip) tooltip.justJunkDecisionShown = nil end)
		hooksecurefunc(GameTooltip, "SetBagItem", JustJunk.ItemControls.AppendDecisionTooltip)
	end
end
