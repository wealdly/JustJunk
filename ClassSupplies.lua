----------------------------------------------------------------------
-- ClassSupplies.lua - WoW Forever: food for a hunter's pet, and what a rogue's poisons take
----------------------------------------------------------------------

local _, JustJunk = ...
JustJunk.ClassSupplies = {}

local PET_FOOD = JustJunk.FOREVER_PET_FOOD or {}
local POISONS = JustJunk.FOREVER_POISONS or {}

-- Tame Beast is learned at 10.
local TAMING_LEVEL = 10
-- With this many units the pet eats among what stays anyway, no more is kept for it.
local ENOUGH_PET_FOOD = 10
local DIET_READ_DELAY = 0.2

-- What the hunter's last pet ate, from the saved petDiet[guid] = { level = pet level, [kind] = true }.
-- The pet is away while its owner rides, so it can't be asked at the vendor. nil: none seen yet.
local function GetPetDiet()
	local diets = JustJunk.ConfigModule.Get("merchant", "petDiet")
	return diets and diets[UnitGUID("player") or ""] or nil
end

-- FindPetFood's answers in the current frame, by what was asked: a bag repaint asks for every slot.
local found, foundAt = {}, nil

local function IsHunter()
	return select(2, UnitClass("player")) == "HUNTER"
end

local function ReadPetDiet()
	if not IsHunter() or not UnitExists("pet") or not (C_PetInfo and C_PetInfo.CanPetEatItem) then return end
	local guid = UnitGUID("player")
	if not guid then return end
	local diet, eatsAny = { level = UnitLevel("pet") }, false
	for itemID, kind in pairs(PET_FOOD) do
		if not diet[kind] then
			local ok, eats = pcall(C_PetInfo.CanPetEatItem, itemID)
			if ok and eats == true then diet[kind], eatsAny = true, true end
		end
	end
	-- Every pet eats something: the game does not know this one yet.
	if not eatsAny then return end

	local old = GetPetDiet()
	local isSame = old ~= nil and JustJunk.Utils.CountKeys(old) == JustJunk.Utils.CountKeys(diet)
	for key, value in pairs(diet) do isSame = isSame and old[key] == value end
	if isSame then return end
	-- A new outer table, so the setting listeners see the change and repaint markers.
	local updated = { [guid] = diet }
	for otherGUID, other in pairs(JustJunk.ConfigModule.Get("merchant", "petDiet") or {}) do
		if otherGUID ~= guid then updated[otherGUID] = other end
	end
	foundAt = nil
	JustJunk.ConfigModule.Set("merchant", "petDiet", updated)
end

-- How well food of this item level feeds a pet: 3 best, 0 not at all. The steps are those of
-- the original game's servers, not checked on WoW Forever.
local function GetFoodBenefit(itemLink, petLevel)
	local _, _, _, itemLevel = C_Item.GetItemInfo(itemLink)
	local gap = petLevel - (itemLevel or 0)
	return gap <= 5 and 3 or gap <= 10 and 2 or gap <= 14 and 1 or 0
end

local function IsBetterFood(food, other)
	if food.benefit ~= other.benefit then return food.benefit > other.benefit end
	if food.count ~= other.count then return food.count > other.count end
	return food.itemID < other.itemID
end

-- Each slot's own decision is asked for below, which must not ask back here.
local isScanning = false

-- The best stack of food for the pet that nothing but its auction price keeps, then whether
-- enough other food for it stays anyway. A bag excluded from selling counts, but not for a sort
-- (`anywhere`): its own moves would change the answer, and it would never end.
local function FindPetFood(diet, petLevel, anywhere)
	local best, spare = nil, 0
	for bag, slot in JustJunk.Utils.IterateBagSlots() do
		local info = C_Container.GetContainerItemInfo(bag, slot)
		if info and info.hyperlink and info.quality ~= 0 and diet[PET_FOOD[info.itemID] or ""] then
			local food = { itemID = info.itemID, count = info.stackCount or 1, bag = bag, slot = slot,
				benefit = GetFoodBenefit(info.hyperlink, petLevel) }
			isScanning = true
			local sell, reason, source = JustJunk.ItemEngine.GetBagSlotDecision(bag, slot, true) -- never errors
			isScanning = false
			if food.benefit == 0 or source == "manual" or (reason and reason:find("^needed for quest")) then
				-- no food for the pet
			elseif (not sell and not source) or (not anywhere and JustJunk.Utils.IsBagProtected(bag)) then
				spare = spare + food.count
			elseif not best or IsBetterFood(food, best) then
				best = food
			end
		end
	end
	return best, spare >= ENOUGH_PET_FOOD
end

local function IsPetFood(itemData)
	local kind = PET_FOOD[itemData.itemID]
	if not kind or isScanning or itemData.quality == 0 or not IsHunter() then return false end
	local diet = GetPetDiet()
	local petLevel = diet and diet.level or UnitLevel("player") or 0
	if not diet then
		if petLevel < TAMING_LEVEL then return false end
		diet = { [kind] = true } -- not known: one stack of each kind stays until the pet has been seen
	end
	if not diet[kind] or GetFoodBenefit(itemData.itemLink, petLevel) == 0 then return false end

	if foundAt ~= GetTime() then found, foundAt = {}, GetTime() end
	local anywhere = itemData.anywhere == true
	local key = anywhere and -kind or kind
	if not found[key] then
		local best, hasEnough = FindPetFood(diet, petLevel, anywhere)
		found[key] = { best = best, hasEnough = hasEnough }
	end
	local best = found[key].best
	if found[key].hasEnough then return false end
	-- None in the bags: this one is in the bank.
	if not best then return true end
	-- A sort that moves items by the answer needs the same one for every stack of the item.
	return best.itemID == itemData.itemID
		and (anywhere or (best.bag == itemData.bag and best.slot == itemData.slot))
end

-- Whether this is part of a poison (or Blinding Powder) a rogue of this level makes, with
-- everything it takes in the bags.
local function IsPoisonIngredient(itemData)
	if select(2, UnitClass("player")) ~= "ROGUE" then return false end
	local level = UnitLevel("player") or 0
	for _, poison in ipairs(POISONS) do
		if level >= poison[1] then
			for i = 2, #poison, 2 do
				if poison[i] == itemData.itemID and JustJunk.Utils.HoldsReagents(poison, 2, itemData) then return true end
			end
		end
	end
	return false
end

function JustJunk.ClassSupplies.GetKeepReason(itemData)
	if not JustJunk.IS_FOREVER then return nil end
	if IsPoisonIngredient(itemData) then return "poison ingredient" end
	if IsPetFood(itemData) then return "pet food" end
	return nil
end

function JustJunk.ClassSupplies.Initialize()
	if not JustJunk.IS_FOREVER then return end
	local frame = CreateFrame("Frame")
	frame:RegisterEvent("UNIT_PET")
	frame:RegisterEvent("PLAYER_ENTERING_WORLD")
	frame:RegisterEvent("MERCHANT_SHOW") -- the pet may have gained a level since
	frame:SetScript("OnEvent", function(_, event, unit)
		if event == "UNIT_PET" and unit ~= "player" then return end
		JustJunk.Utils.ScheduleOnce("jj_pet_diet", DIET_READ_DELAY, ReadPetDiet)
	end)
end
