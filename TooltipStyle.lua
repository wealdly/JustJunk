----------------------------------------------------------------------
-- TooltipStyle.lua - How a JustJunk line looks on an item tooltip
--
--   JustJunk sell (low AH value)
--   JustJunk keep (Tailoring material)
-- The addon name in cyan with no colon, then the verdict in its colour with
-- its reason in brackets. The same style as JustGear's line, copied rather
-- than shared because JustJunk runs without JustGear.
-- Documentation/TOOLTIP_STYLE.md has the rules.
----------------------------------------------------------------------

local addonName, JustJunk = ...
local TooltipStyle = {}
JustJunk.TooltipStyle = TooltipStyle

TooltipStyle.TAG = "JustJunk"
TooltipStyle.TAG_HEX = "00ccff"

-- One meaning per colour, on tooltip verdict lines only (chat keeps its own colours).
TooltipStyle.HEX = {
	sell = "ff6666", -- JustJunk will sell it
	keep = "ffffff", -- kept, for a reason the game doesn't already show
}

-- The text after the tag never goes past this: a tooltip is as wide as its
-- longest line. Lines are still added wrapped in case a long name gets past it.
TooltipStyle.MAX_TEXT = 40

-- "verdict (q1, q2)". The first qualifier always stays (it is the reason the
-- line exists); each later one only while the text still fits.
function TooltipStyle.Fit(verdict, quals)
	local kept = {}
	for i, qual in ipairs(quals or {}) do
		local try = { unpack(kept) }
		try[#try + 1] = qual
		if i > 1 and #(verdict .. " (" .. table.concat(try, ", ") .. ")") > TooltipStyle.MAX_TEXT then break end
		kept = try
	end
	if #kept == 0 then return verdict end
	return verdict .. " (" .. table.concat(kept, ", ") .. ")"
end

-- The colour as the 0-1 numbers AddLine takes.
function TooltipStyle.RGB(hexKey)
	local hex = TooltipStyle.HEX[hexKey] or TooltipStyle.HEX.keep
	return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

-- The whole tooltip line: tag, then the verdict in its colour.
function TooltipStyle.Line(body, hexKey)
	return "|cff" .. TooltipStyle.TAG_HEX .. TooltipStyle.TAG .. "|r |cff"
		.. (TooltipStyle.HEX[hexKey] or TooltipStyle.HEX.keep) .. body .. "|r"
end
