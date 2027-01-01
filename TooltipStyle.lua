----------------------------------------------------------------------
-- TooltipStyle.lua - How the JustJunk line looks on an item tooltip
--
--   Vendor not worth AH
--   Keep Tailoring material
-- The action, yellow when it is up to the player, then a short reason in gray.
-- Documentation/TOOLTIP_STYLE.md has the rules.
----------------------------------------------------------------------

local addonName, JustJunk = ...
local TooltipStyle = {}
JustJunk.TooltipStyle = TooltipStyle

-- One meaning per colour, on tooltip verdict lines only (chat keeps its own colours).
TooltipStyle.HEX = {
	act = "ffd159",   -- the player has to do something: auction, disenchant, open
	plain = "ffffff", -- JustJunk sells it by itself, and the higher of two prices
	dim = "a1a1a8",   -- a plain keep, the reason, and the lower of two prices
}

-- The left text never goes past this: a tooltip is as wide as its
-- longest line, and the line is never wrapped.
TooltipStyle.MAX_TEXT = 36

-- The game's own coin art, sized to the text, in place of g, s and c.
TooltipStyle.COIN = {
	g = "|A:coin-gold:0:0:2:0|a",
	s = "|A:coin-silver:0:0:2:0|a",
	c = "|A:coin-copper:0:0:2:0|a",
}

-- The coins differ by colour alone, so colour-blind mode gets the letters, as the
-- game's own money text does.
local COIN_LETTERS = { g = "g", s = "s", c = "c" }
function TooltipStyle.Coins()
	local cvar = rawget(_G, "C_CVar")
	local get = type(cvar) == "table" and cvar.GetCVarBool
	if type(get) == "function" then
		local ok, on = pcall(get, "colorblindMode")
		if ok and on then return COIN_LETTERS end
	end
	return TooltipStyle.COIN
end

-- How many characters the text takes on screen: an icon counts as one.
function TooltipStyle.Width(text)
	return #(text:gsub("|A.-|a", "x"):gsub("|T.-|t", "x"))
end

-- "Action q1, q2". The first qualifier always stays (it is the reason the
-- line exists); each later one only while the text still fits.
function TooltipStyle.Fit(action, quals)
	local text = action
	for i, qual in ipairs(quals or {}) do
		local try = text .. (i == 1 and " " or ", ") .. qual
		if i > 1 and TooltipStyle.Width(try) > TooltipStyle.MAX_TEXT then break end
		text = try
	end
	return text
end

-- The colour as the 0-1 numbers AddLine takes.
function TooltipStyle.RGB(hexKey)
	local hex = TooltipStyle.HEX[hexKey] or TooltipStyle.HEX.plain
	return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

-- The text in its colour.
function TooltipStyle.Line(body, hexKey)
	return "|cff" .. (TooltipStyle.HEX[hexKey] or TooltipStyle.HEX.plain) .. body .. "|r"
end

-- What Fit returned: the action (its first word) in its colour, the rest in gray.
function TooltipStyle.Decision(text, hexKey)
	local action, reason = text:match("^(%S+) (.+)$")
	if not action then return TooltipStyle.Line(text, hexKey) end
	return TooltipStyle.Line(action, hexKey) .. " " .. TooltipStyle.Line(reason, "dim")
end
