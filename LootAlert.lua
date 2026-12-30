----------------------------------------------------------------------
-- LootAlert.lua - On-screen alert when you loot something with a high auction value
----------------------------------------------------------------------

local _, JustJunk = ...
JustJunk.LootAlert = {}

-- Loot messages of one corpse, or of several looted at once, arrive within this many seconds of
-- each other. The work waits until they have, so none of it is done while looting.
local SETTLE_SECONDS = 0.3

local WIDTH = 380
local PAD = 16 -- frame edge to content; clears the corners of the border
local ICON = 40
local ICON_ART = 52 -- the size the loot toast's border and shadow are drawn for
local GAP = 8
local MAX_ROWS = 3
local MORE_HEIGHT = 16
-- Grows upward from here: JustGear's gear pop-up hangs from 200 below the top.
local BOTTOM_OFFSET = -190
local SHOW_SECONDS = 5
local FADE_SECONDS = 0.7

local COPPER_PER_GOLD, COPPER_PER_SILVER = 10000, 100

-- "45g", "2g 5s 50c": parts that are zero are left out, and small change from 100 gold up.
local function FormatPrice(copper)
	local gold = math.floor(copper / COPPER_PER_GOLD)
	local silver = math.floor(copper % COPPER_PER_GOLD / COPPER_PER_SILVER)
	local rest = math.floor(copper % COPPER_PER_SILVER)
	local parts = {}
	if gold > 0 then parts[#parts + 1] = gold .. "g" end
	if gold < 100 then
		if silver > 0 then parts[#parts + 1] = silver .. "s" end
		if rest > 0 then parts[#parts + 1] = rest .. "c" end
	end
	return table.concat(parts, " ")
end

----------------------------------------------------------------------
-- The frame
----------------------------------------------------------------------

local frame
-- What is on screen, dearest first: { link, count, value, quality, icon }.
local shown = {}

local function CreateRow(index)
	local row = CreateFrame("Frame", nil, frame)
	row:SetSize(WIDTH - 2 * PAD, ICON)
	row:SetPoint("TOPLEFT", PAD, -PAD - (index - 1) * (ICON + GAP))

	-- The loot toast's own art, scaled down as a whole.
	local item = CreateFrame("Frame", nil, row)
	item:SetSize(ICON_ART, ICON_ART)
	item:SetScale(ICON / ICON_ART)
	item:SetPoint("LEFT")
	local shadow = item:CreateTexture(nil, "BACKGROUND")
	shadow:SetAtlas("loottoast-itemborder-shadow", true)
	shadow:SetPoint("CENTER")
	row.icon = item:CreateTexture(nil, "ARTWORK")
	row.icon:SetAllPoints()
	row.border = item:CreateTexture(nil, "OVERLAY")
	row.border:SetPoint("CENTER")

	row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
	row.name:SetPoint("TOPLEFT", ICON + GAP, -2)
	row.name:SetPoint("RIGHT")
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.price = row:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	row.price:SetPoint("BOTTOMLEFT", ICON + GAP, 2)
	return row
end

-- Built once, before any looting. It takes no mouse, so no click is lost to it.
local function BuildFrame()
	frame = CreateFrame("Frame", "JustJunkLootAlert", UIParent)
	frame:Hide()
	frame:SetWidth(WIDTH)
	frame:SetPoint("BOTTOM", UIParent, "TOP", 0, BOTTOM_OFFSET)
	frame:SetFrameStrata("DIALOG")
	CreateFrame("Frame", nil, frame, "DialogBorderDarkTemplate")
	frame.rows = {}
	for index = 1, MAX_ROWS do frame.rows[index] = CreateRow(index) end
	frame.more = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	frame.more:SetPoint("BOTTOM", 0, PAD - 4)

	frame.fade = frame:CreateAnimationGroup()
	local fadeOut = frame.fade:CreateAnimation("Alpha")
	fadeOut:SetFromAlpha(1)
	fadeOut:SetToAlpha(0)
	fadeOut:SetStartDelay(SHOW_SECONDS)
	fadeOut:SetDuration(FADE_SECONDS)
	frame.fade:SetScript("OnFinished", function() frame:Hide() end)
	-- Also when the whole interface comes back (Alt+Z, a cinematic): an animation that hiding
	-- stopped would leave the alert up for good.
	frame:SetScript("OnShow", function()
		frame.fade:Stop()
		frame.fade:Play()
	end)
end

local function FillRow(row, entry)
	row:SetShown(entry ~= nil)
	if not entry then return end
	row.icon:SetTexture(entry.icon)
	local border = LOOT_BORDER_BY_QUALITY and LOOT_BORDER_BY_QUALITY[entry.quality]
	if border then row.border:SetAtlas(border, true) end
	row.border:SetShown(border ~= nil)
	-- The link carries the quality colour; its brackets are for the chat.
	row.name:SetText((entry.link:gsub("|h%[(.*)%]|h", "|h%1|h")))
	-- Not after the name, where a long one would cut the count off.
	row.price:SetText("x" .. entry.count .. " - " .. FormatPrice(entry.value))
end

-- Judged and waiting to be shown together.
local ready = {}

local function ShowReady()
	-- What is still on screen stays there with the new.
	if not frame:IsShown() then shown = {} end
	for _, entry in ipairs(ready) do
		shown[#shown + 1] = entry
		JustJunk.Utils.Print(entry.link .. " x" .. entry.count .. " - " .. FormatPrice(entry.value))
	end
	ready = {}
	table.sort(shown, function(a, b)
		if a.value ~= b.value then return a.value > b.value end
		return a.link < b.link
	end)

	for index, row in ipairs(frame.rows) do FillRow(row, shown[index]) end
	local rows, hidden = math.min(#shown, MAX_ROWS), #shown - MAX_ROWS
	frame.more:SetShown(hidden > 0)
	if hidden > 0 then frame.more:SetText("and " .. hidden .. " more") end
	frame:SetHeight(2 * PAD + rows * ICON + (rows - 1) * GAP + (hidden > 0 and MORE_HEIGHT or 0))

	frame.fade:Stop()
	frame:SetAlpha(1)
	frame:Show()
	frame.fade:Play()
	PlaySound(SOUNDKIT.UI_EPICLOOT_TOAST, "Master")
end

----------------------------------------------------------------------
-- What is worth an alert
----------------------------------------------------------------------

-- Warbound gear can carry that in its bonuses, while its bind type says "binds when equipped".
local function IsAccountBound(itemLink)
	for _, name in ipairs({ "IsItemBindToAccount", "IsItemBindToAccountUntilEquip" }) do
		local ok, isBound = pcall(C_Item[name], itemLink)
		if ok and isBound == true then return true end
	end
	return false
end

local function Judge(itemLink, count)
	local _, _, quality, _, _, _, _, _, _, icon, _, _, _, bindType = C_Item.GetItemInfo(itemLink)
	if not quality or quality == 0 or not JustJunk.Utils.IsTradeableBind(bindType) or IsAccountBound(itemLink) then
		return
	end
	local preferred = JustJunk.ConfigModule.Get("merchant", "preferredPricingSource")
	local value = JustJunk.MarketEngine.GetPrice(itemLink, preferred) * count
	if value <= 0 or value < JustJunk.ConfigModule.Get("merchant", "lootAlertMinimum") then return end
	-- Answered from the price just looked up; only a price that may be too old is asked about.
	if JustJunk.MarketEngine.GetValueState(itemLink, preferred) ~= "fresh" then return end

	ready[#ready + 1] = { link = itemLink, count = count, value = value, quality = quality, icon = icon }
	JustJunk.Utils.ScheduleOnce("jj_loot_alert_show", 0, ShowReady)
end

-- Received since the last look: how many of each link, and the links in order.
local counts, links = {}, {}

local function JudgeReceived()
	local judgedCounts, judgedLinks = counts, links
	counts, links = {}, {}
	for _, itemLink in ipairs(judgedLinks) do
		local count = judgedCounts[itemLink]
		if C_Item.GetItemInfo(itemLink) then
			JustJunk.Utils.SafeCall(Judge, itemLink, count)
		else
			JustJunk.Utils.SafeCall(function()
				Item:CreateFromItemLink(itemLink):ContinueOnItemLoad(function() Judge(itemLink, count) end)
			end)
		end
	end
end

-- Patterns for the game's own "You receive loot" lines, bonus rolls included. A roll you win is
-- received with one too. "You receive item" is left out: that is what you buy or a quest gives.
local lootPatterns = {}

local function BuildLootPatterns()
	for _, name in ipairs({ "LOOT_ITEM_SELF", "LOOT_ITEM_SELF_MULTIPLE",
		"LOOT_ITEM_BONUS_ROLL_SELF", "LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE" }) do
		local text = rawget(_G, name)
		if type(text) == "string" then
			local pattern = text:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", "(|c.*|Hitem:.*|h|r)"):gsub("%%d", "(%%d+)")
			lootPatterns[#lootPatterns + 1] = "^" .. pattern .. "$"
		end
	end
end

local function OnLootMessage(text)
	-- Retail hides chat from addons during some fights.
	if issecretvalue and issecretvalue(text) then return end
	if not (JustJunk.ConfigModule.Get(nil, "enabled") and JustJunk.ConfigModule.Get("merchant", "lootAlert")) then return end
	for _, pattern in ipairs(lootPatterns) do
		local itemLink, count = text:match(pattern)
		if itemLink then
			if not counts[itemLink] then links[#links + 1] = itemLink end
			counts[itemLink] = (counts[itemLink] or 0) + (tonumber(count) or 1)
			JustJunk.Utils.ScheduleOnce("jj_loot_alert", SETTLE_SECONDS, JudgeReceived)
			return
		end
	end
end

function JustJunk.LootAlert.Initialize()
	BuildLootPatterns()
	BuildFrame()
	local events = CreateFrame("Frame")
	events:RegisterEvent("CHAT_MSG_LOOT")
	events:SetScript("OnEvent", function(_, _, text) OnLootMessage(text) end)
end
