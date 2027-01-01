"""Report names JustJunk reads from the client and from other addons that no longer exist.

A renamed function, saved-data key or enum value raises no error: the feature that reads it goes
quiet. Run by hand after a client patch (refresh the UI source mirrors first) or addon updates.

Run: python tools/check_contracts.py [WoW folder] [folder holding the UI source mirrors]
"""
import re
import sys
from pathlib import Path

WOW = Path(sys.argv[1] if len(sys.argv) > 1 else r"C:\Blizzard\World of Warcraft")
MIRRORS = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).resolve().parents[3] / "reference"
CLIENTS = {"Retail": ("_retail_", "wow-ui-source"), "Forever": ("_forever_", "wow-ui-source-forever")}

UI = "client UI"  # the client's own interface source, not an addon folder
CONTAINER = "Blizzard_UIPanels_Game/Mainline/ContainerFrame.lua"
OE = "OribosExchange.lua"
SCORING = "Services/GearScoring.lua"
VERDICT = "Interface/GearTooltip.lua"
SAVED_SCAN = r"ahScan\[realmKey\(\)\] = \{[^}]*\b"

# (names, addon folder, files, regex). NAME in a regex stands for each name in turn. A regex matches
# the definition or the write of a saved key, never a mere mention, so a rename is noticed.
ROWS = [
    ("Auctionator.API.v1.GetAuctionPriceByItemLink Auctionator.API.v1.GetAuctionPriceByItemID "
     "Auctionator.API.v1.GetAuctionAgeByItemLink Auctionator.API.v1.GetAuctionAgeByItemID "
     "Auctionator.API.v1.RegisterForDBUpdate", "Auctionator", "Source*/API/v1/*.lua", r"function NAME\("),
    ("TSM_API.GetCustomPriceValue TSM_API.ToItemString", "TradeSkillMaster", "**/*.lua", r"function NAME\("),
    ("VERSION GetItemPrice PricesReady RegisterForPriceUpdate", "BootyBayBroker", "**/*.lua",
     r"function [\w.:]*\bNAME\(|\bNAME\s*=[^=]"),
    ("OEMarketInfo", "OribosExchange", OE, r"function NAME\(item"),
    ("OEMarketInfo(0)", "OribosExchange", OE, r"if item == 0 then"),
    ("OETooltip", "OribosExchange", OE, r"function NAME\(\.\.\.\)"),
    ("age days input market region", "OribosExchange", OE, r"tr\['NAME'\] = "),
    ("fixed var", "OneForAll", "AHScan.lua", SAVED_SCAN + "NAME = "),
    ("t", "OneForAll", "AHScan.lua", SAVED_SCAN + r"t = time\(\)"),
    ("realmKey", "OneForAll", "AHScan.lua", r'return \(r ~= "" and r or "\?"\) \.\. "-" \.\.'),
    ("AS.Variant", "OneForAll", "AHScan.lua", r'\{ "item", f\[2\], "", "", "", "", "", f\[8\] or "", '
     r'"", "", "", f\[12\] or "", f\[13\] or "", tostring\(nb\) \}'),
    ("MastercraftDB", "Mastercraft", "Core.lua", r"\bNAME = NAME or"),
    ("pricesUnitFixed", "Mastercraft", "Prices.lua", r"db\.NAME = true"),
    ("prices[server].items", "Mastercraft", "Prices.lua", r"db\.prices\[key\] = .*\{ items = "),
    ("entry.p/t", "Mastercraft", "Prices.lua", r"\{ p = math\.floor\(unitPrice\), t = now\b"),
    ("entry.gone", "Mastercraft", "Prices.lua", r"\be\.gone = true"),
    ("ServerOf", "Mastercraft", "Core.lua", r'function ns\.NAME\((?s:.{0,700}?)return r \.\. "-" \.\. t\b'),
    ("ServerFaction", "Mastercraft", "Core.lua",
     r'ServerOf\(ns\.ServerName\(\)\) or ""\) \.\. "-" \.\. \(\(UnitFactionGroup'),
    ("PawnGetItemData PawnIsItemAnUpgrade PawnGetVisibleScaleCount PawnIsScaleVisible", "Pawn", "Pawn.lua",
     r"function NAME\("),
    ("PawnIsInitialized PawnOptions.UpgradeTracking PawnCommon.Scales Scale.DoNotShow1HUpgrades "
     "Scale.DoNotShow2HUpgrades Item.Rarity Item.InvType", "Pawn", "Pawn.lua", r"\bNAME = "),
    ("Item.Link", "Pawn", "Pawn.lua", r"\bLink = NewItemLink\b"),
    ("JustPawn.HandednessCase", "JustPawn", "*.lua", r"function NAME\("),
    ("JustPawn.ScoresChanged", "JustPawn", "*.lua", r'TriggerEvent\("NAME"'),
    ("GetLibQuestieDB LibQuestieDB", "QuestieDB", "src/api.lua", r"_G\.NAME = "),
    ("LibQuestieDB.RequireContract", "QuestieDB", "src/api.lua", r"function NAME\("),
    ("contractVersion>=4", "QuestieDB", "src/config.lua", r"config\.contractVersion = ([4-9]|\d\d+)\b"),
    ("minSupportedContract<=4", "QuestieDB", "src/config.lua", r"config\.minSupportedContract = [1-4]\b"),
    ("Quest Item", "QuestieDB", "src/config.lua", r'name = "NAME"'),
    ("entity.Get", "QuestieDB", "src/read/*.lua", r"function NAME\(id, key"),
    ("objectives requiredSourceItems sourceItemId", "QuestieDB", "src/meta/questMeta.lua", r"\['NAME'\] = \d"),
    ("itemDrops", "QuestieDB", "src/meta/itemMeta.lua", r"\['NAME'\] = \d"),
    ("JustAC-SpellDB", "JustAC", "SpellDB.lua", r'NewLibrary\("NAME"'),
    ("SpellDB.GetPrecombatBuffCategory SpellDB.GetPrecombatBuffItems SpellDB.GetPrecombatBuffCategories "
     "SpellDB.GetBestOwnedBuff SpellDB.GetBestRecoveryItem SpellDB.GetBestHealingItem", "JustAC", "SpellDB.lua",
     r"function NAME\("),
    ("food.id/stat", "JustAC", "Data/PrecombatBuffs.lua", r'\bfood = \{\s*\{ id = \d+.* stat = "'),
    ("SlashCmdList.JUSTFIX", "JustFix", "Core.lua", r"NAME = "),
    ("JustFixDB.fixes", "JustFix", "Core.lua", r"db = JustFixDB\s+db\.fixes = "),
    ("sharedScan", "JustFix", "Fixes/*.lua", r'KEY = "NAME"'),
    ("Baganator.API.RegisterJunkPlugin Baganator.API.IsJunkPluginActive Baganator.API.RequestItemButtonsRefresh",
     "Baganator", "API/Main.lua", r"function NAME\("),
    ("Baganator_SingleViewBankViewFrame Baganator_CategoryViewBankViewFrame", "Baganator",
     "ViewManagement/*.lua", r'"NAME" \.\.'),
    ("JustGear.GearScoring", "JustGear", SCORING, r"NAME = GearScoring\b"),
    ("GearScoring.version", "JustGear", SCORING, r"local GearScoring = \{ version = 1 \}"),
    ("GearScoring.EvaluateItem", "JustGear", SCORING, r"function NAME\("),
    ("result.status", "JustGear", SCORING, r'NAME = .*"upgrade" or "not_upgrade"'),
    ("isUpgrade result.noOpinion result.requirementsNotMet", "JustGear", SCORING, r"\bNAME = "),
    ("no-hand-free-reason", "JustGear", SCORING, r'\("no hand free for this off-hand item"\)'),
    ("JustGear.GearScoringChanged", "JustGear", "Services/*.lua", r'TriggerEvent\("NAME"'),
    ("JustGear.Core.GetModule", "JustGear", "Core/Core.lua", r"function NAME\("),
    ("Config.RetailScorer", "JustGear", "Core/Config.lua", r'function NAME\(\)\s+return .* or "justgear"'),
    ("Config", "JustGear", "Core/Config.lua", r'RegisterModule\("NAME"'),
    ("API.TooltipVerdict", "JustGear", "Core/API.lua", r"function NAME\(link, tooltip\)"),
    ("upgrade no_upgrade", "JustGear", VERDICT, r'(Shown|Silent)\("NAME"'),
    ("WOW_PROJECT_CAMELOT", UI, "Blizzard_ProjectConstants/Camelot/*.lua", r"WOW_PROJECT_ID = NAME\b"),
    ("ContainerFrameMixin:UpdateItems", UI, CONTAINER, r"function NAME\("),
    ("ContainerFrame.OpenBag", UI, CONTAINER, r'TriggerEvent\("NAME"'),
    ("GetBackpackSellJunkDisabled IsBoundToAccountUntilEquip", UI,
     "Blizzard_APIDocumentationGenerated/*Documentation.lua", r'Name = "NAME",\s+Type = "Function"'),
    ("LOOT_BORDER_BY_QUALITY", UI, "Blizzard_Colors/Mainline/ColorConstants.lua", r"NAME = "),
    ("UI_EPICLOOT_TOAST", UI, "Blizzard_SharedXML/Mainline/SoundKitConstants.lua", r"NAME = "),
    ("DialogBorderDarkTemplate", UI, "**/*.xml", r'name="NAME"'),
    ("CanPetEatItem", UI, "Blizzard_APIDocumentationGenerated/*Documentation.lua", r'Name = "NAME"'),
    ("BankPanel", UI, "Blizzard_UIPanels_Game/Mainline/BankFrame.xml", r'<Frame name="NAME"'),
]
# Enum.<type>: <field>=<value>, the value being the fallback JustJunk uses when the field is gone.
ENUMS = {
    "BagIndex": "CharacterBankTab_1=6 AccountBankTab_1=15",
    "BagSlotFlags": "ExcludeJunkSell=64",
    "ItemBind": "None=0 OnAcquire=1 OnEquip=2 OnUse=3 Quest=4 ToWoWAccount=7 ToBnetAccount=8 "
                "ToBnetAccountUntilEquipped=9",
    "ItemArmorSubclass": "Cloth=1 Leather=2 Mail=3 Plate=4",
    "ItemClass": "Consumable=0 Container=1 Weapon=2 Gem=3 Armor=4 Reagent=5 Tradegoods=7 ItemEnhancement=8 "
                 "Recipe=9 Questitem=12 Key=13 Miscellaneous=15 Battlepet=17 Housing=20",
    "ItemConsumableSubclass": "Potion=1 Fooddrink=5 Bandage=7",
    "ItemMiscellaneousSubclass": "Reagent=1 CompanionPet=2 Mount=5",
    "ItemWeaponSubclass": "Wand=19 Fishingpole=20",
    "PlayerInteractionType": "Banker=8 GuildBanker=10 AccountBanker=68",
    "RecipeRequirementType": "Totem=1",
    "TooltipDataLineType": "TradeTimeRemaining=36",
    "TradeskillRelativeDifficulty": "Trivial=3",
}
ROWS += [(f"Enum.{enum}.{pair}", UI, "Blizzard_APIDocumentationGenerated/*Documentation.lua",
          'Name = "%s", Type = "%s", EnumValue = %s ' % (pair.split("=")[0], enum, pair.split("=")[1]))
         for enum, pairs in ENUMS.items() for pair in pairs.split()]


def read(folder, files):
    text = "\n".join(path.read_text("utf-8", "replace") for path in sorted(folder.glob(files)))
    return re.sub(r"(?s)--\[\[.*?\]\]|--[^\n]*", "", text)  # a name left in a comment is not a definition


def main():
    checked = missing = 0
    for client, (wow_folder, mirror) in CLIENTS.items():
        addons, ui = WOW / wow_folder / "Interface/AddOns", MIRRORS / mirror / "Interface/AddOns"
        for folder in (addons, ui):
            if not folder.is_dir():
                sys.exit(f"not found: {folder}")
        texts, skipped = {}, {}
        for names, addon, files, regex in ROWS:
            folder = ui if addon == UI else addons / addon
            if not folder.is_dir():
                skipped[addon] = True
                continue
            if (addon, files) not in texts:
                texts[addon, files] = read(folder, files)
            for name in names.split():
                checked += 1
                if not re.search(regex.replace("NAME", re.escape(name)), texts[addon, files]):
                    missing += 1
                    print(f"MISSING [{client}] {addon}: {name} (looked in {files})")
        if skipped:
            print(f"SKIPPED [{client}] not installed: {', '.join(skipped)}")
    print(f"{checked} names checked, {missing} missing")
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
