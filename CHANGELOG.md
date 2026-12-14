# Changelog

## [Unreleased]

## [1.6.1] - 2026-12-14

- **Simpler Selling Rules.** With Show Advanced Settings off, the Selling Rules essentials now sit together in one Selling box. Enable Gear and Keep Materials for My Professions moved there from the Gear and Trade Goods boxes, and your settings are unchanged.

## [1.6.0] - 2026-12-14

### Panel and commands

- **Advanced Settings.** Settings pages now show the essentials. Tick **Show Advanced Settings** on the General page to see every option. It applies to all your characters, and nothing you set before changes.
- WoW Forever: Include Warband Bank no longer shows, since there is no warband bank.
- `/jj inspect modules` is gone; `/jj status` shows the same thing.

### Fewer settings

- Merchant Interaction Delay is gone. Selling starts 0.3 seconds after a merchant opens, the old default.
- The Debug Mode checkbox is gone. `/jj debug` still turns debug messages on and off.
- Auto-sort Bags is gone. Bags no longer sort when you open them; the quick sort right after JustJunk sells at a merchant still runs.
- Offer Cleanup When Bags Are Nearly Full is gone. Clean Up Low-value Junk, `/jj cleanup` and Make Room for Valuable Loot work as before.
- Keep Equipment Set Items is gone. Items in a saved equipment set are always kept, even if you had turned that setting off.

## [1.5.0] - 2026-12-13

- Consumables and trade goods with no auction price are no longer sold when you have no price addon that covers them (none installed, none loaded, or only one that prices gear). No price then means nobody looked, so they are kept and the tooltip reads "JustJunk keep (no price source)". With a price addon that looked and found nothing they are sold as before ("JustJunk sell (no AH value)"). Greys and soulbound items are not affected.
- "Sell Non-upgrades (Pawn)" (Retail) is now off by default, so gear near your item level is kept unless you ask for Pawn's verdict. It is now off for everyone who has it on, whether or not you chose that. To turn it on: /jj, then Selling Rules > Gear > Sell Non-upgrades (Pawn).

## [1.4.0] - 2026-12-13

- The tooltip now says what you stand to gain from auctioning an item instead of "worth auctioning": "JustJunk keep (AH +12 40)", with the game's gold and silver coin icons, is the profit over vendoring it, after the auction house cut and your Auction Logistics costs.
- JustJunk now tells you when it decided on a missing or old auction price. With a price addon installed, the tooltip line adds "update AH values" (for example "JustJunk sell (no AH value, update AH values)") when the price it used is more than 7 days old, or when no price was found and none of your price addons has read the whole auction house in the last 7 days. For a missing price the note stops after a full Auctionator scan, with BootyBayBroker's delivered prices from the last 7 days, or, for weapons and armor, after a OneForAll gear scan: the item just was not listed. JustJunk recognizes a full Auctionator scan by prices from the last 7 days for at least three of Linen Cloth, Strange Dust, Copper Ore, Light Leather and Peacebloom. With TradeSkillMaster, Oribos Exchange or Mastercraft alone, a missing price always carries the note; with OneForAll alone, only weapons and armor can get it, since it prices nothing else. After selling at a merchant, one chat line says how many sold items had missing or old AH values. The note does not change what gets sold or kept, and nothing new is shown without a price addon (Retail and WoW Forever).
- While a price addon is still loading its prices after login, JustJunk does not sell an item for having no auction price or only an old one: it is kept, the tooltip reads "JustJunk keep (AH value loading)", and it is decided as usual once the prices are in. It waits two minutes at most. Greys, soulbound items and items with a recent price are not affected.
- JustJunk now also reads auction prices from three more addons, when you use them: BootyBayBroker (Retail and WoW Forever), the OneForAll gear scan ("Cheap Upgrade Scan", WoW Forever) and Mastercraft's own price scan (WoW Forever). They are asked after TSM, Auctionator and Oribos Exchange, in that order, with one exception: for gear with a random bonus ("of the Eagle") the OneForAll scan has a price for each bonus, so that price is used first. Items that had no price before can now be kept as worth auctioning, or sold as low value, on these prices. All three can be picked under **Selling Rules > Preferred Pricing Source**.
- When you use more than one price addon, a price more than 7 days old now gives way to a newer one from the next addon in line. If every price is old, the first one is used as before. With a single price addon nothing changes.
- BootyBayBroker is only read for its prices: JustJunk changes none of its settings, and hiding BootyBayBroker's own tooltips and panels does not affect JustJunk.

## [1.3.1] - 2026-12-13

- Fixed: with JustGear scoring gear on Retail, an item looted during combat could be marked as junk by item level and stay marked after the fight, even when JustGear rates it an upgrade. Gear is now kept while scoring waits for combat to end, and bag markers refresh when combat ends (Retail and WoW Forever).
- Fixed: when auto-loot ran into full bags on a loot with no window, a Make Room prompt to destroy junk could appear after the loot had already closed. It is now offered when you loot again, as intended.
- Make Room no longer prints "a general-purpose bag slot is already free" when looting merely stalled with bag space to spare. The line still appears after a real bags-full error.
- With Pawn's upgrade check on (Retail), gear near your item level is no longer sold in the cases where Pawn does not compare the item at all: a one-hand or off-hand item while you wield a two-hander (or the reverse), Pawn's upgrade tracking turned on, or a scale set to hide one-hand or two-hand upgrades. Those items are kept.
- The tooltip no longer says "your call" for gear an older gear scorer could not rate because you can't use it yet or have no hand free for it.

## [1.3.0] - 2026-12-13

- Make Room prioritizes quest loot and offers the cheapest eligible non-quest item even when it is not junk or is worth more. Protected items and confirmation still apply.
- Make Room can offer a junk stack for full-bag errors without a loot window; retry looting manually afterward.
- Cleanup can optionally include low-value grey stacks and offer a review when bags are nearly full. Zero-value grey junk is eligible even when the average slot value is zero.
- Keep-above thresholds now compare AH profit, not AH price: the 5% AH cut, the vendor price you give up, and the time to get an item sold (trip to the AH or mailing to an AH alt, posting, relisting) are taken off first. Set how you reach the AH, your time's worth in gold per hour, and trip and posting times under Selling Rules > Auction Logistics. Trip size is learned from your AH visits.
- WoW Forever uses its own time value (25s per hour), so a listing costs about 39c of play time and cheap items are judged on the Forever gold scale.
- WoW Forever keep-above defaults match what a leveling character actually posts: 20c of AH profit for gear and 25c for consumables, trade goods and recipes, after the AH cut, vendor price and sale cost. Forever money sliders show silver in 5c steps.
- Items an active quest asks you to collect (cloth, herbs, crafted goods) are kept until the quest leaves your log, including finished objectives, and they also stop the bulk grey-junk sale.
- With Questie's quest database installed, quest protection matches exact item IDs and also keeps non-objective items a quest still needs (such as trade goods you hand in), the item a quest started from, and containers that hold them.
- Enchanters keep green, blue and epic armor and weapons to disenchant, soulbound ones included, at any Enchanting rank. The tooltip shows when disenchanting an item can still raise your skill (on WoW Forever, below 60); otherwise it is kept for its materials. Shirts, tabards and enchanter-made wands are judged normally. Toggle: Selling Rules > Gear > Keep Greens for Disenchanting.
- Crafting materials your professions use are kept: the material types each profession crafts with (raw meat and fish for Cooking, cloth for Tailoring and, on WoW Forever, First Aid, and so on), plus the reagents of every recipe in each profession window, learned or not, read when you open it (a recipe you can still learn levels the profession too). Raw meat and fish (Cooking) are kept even before you learn it, since every character can; on WoW Forever, so is cloth for First Aid. Retail has no First Aid, so cloth there is kept only for Tailoring. Toggle: Selling Rules > Trade Goods > Keep Materials for My Professions.
- Fixed: Make Room for quest loot could offer to destroy your Hearthstone. Essential items are now never sold or destroyed by any JustJunk feature: Hearthstone, Soul Shards, Thieves' Tools, shaman totems, profession tools (Mining Pick, Blacksmith Hammer, Arclight Spanner, Skinning Knife, Gyromatic Micro-Adjustor, Philosopher's Stone, enchanting rods), fishing poles, class reagents, keys, bags, items that start a quest, and any non-grey item a vendor won't buy.
- Make Room for quest loot no longer offers crafting materials your professions use or gear an enchanter is keeping to disenchant. Blue armor and weapons are now kept for disenchanting too, not only greens.
- Wands are sold on classes that can never use them (everyone but Mage, Priest and Warlock), on Retail and WoW Forever. On WoW Forever, any weapon, armor type, shield or relic your class can never learn is sold too (for example daggers on a paladin, mail on a priest, maces on a hunter). Gear your class only gains later, such as mail or plate at level 40, is not treated as never usable (see gear you can't use yet below). A valuable bind-on-equip wand is still kept for the auction house, and an enchanter still keeps green or blue wands to disenchant.
- White and green gear your class can never use is sold even when it has no auction price. Unpriced blue and better pieces are still kept in case they're valuable.
- Choose per character which professions' materials are kept: Selling Rules > Trade Goods > Keep Materials For (This Character) lists your crafting professions plus Cooking (and First Aid on WoW Forever). Untick one you won't level on that character and its materials are judged on price instead.
- Leveling mode (off by default): Selling Rules > Trade Goods > Leveling Mode keeps only materials that a recipe, learned or not, can still give you skill points for at your current skill. Materials drop out as their recipes turn grey. Professions whose window you haven't opened yet, and Cooking (and First Aid on WoW Forever) before you learn them, still keep their material types.
- On WoW Forever, gear you can't use yet (an untrained weapon skill, a higher level) is now scored like anything else instead of kept on principle: a real upgrade is kept, even soulbound, since it may be worth training for; anything else is judged on its auction value. Gear your class can never use is still sold when soulbound, and legendary items are always kept.
- Food is kept when your pre-combat helper recommends it: every Well Fed buff food it can offer before a pull, plus its current pick for recovery food and drink. Other plain food is still judged on price.
- Gear restricted to another class (its "Classes:" line shown in red) is treated as gear your class can never use: sold when soulbound, judged on auction value otherwise.
- On WoW Forever, whether you can use gear is judged by the skills your character actually knows. Gear you can't use yet (mail or plate before you learn it, a weapon skill you haven't trained) is scored by JustGear: a piece that will be an upgrade once you can use it is kept. The rest is sold when soulbound and judged on auction value when tradeable, so a green or better piece with no auction price is kept. Without JustGear, armor you can't wear yet is sold when soulbound or when it's a white or green piece with no auction price, since you'll usually have outgrown it by then, and is otherwise judged on auction value. Weapons you can't use yet are kept.
- Fishing lures and fishing hats and boots are always kept, along with tabards, engineer teleporters, jumper cables and more profession tools (Salt Shaker, Alchemist's Stone, better skinning knives and blacksmith hammers).
- Your best healing potion, bandage, flask or elixir, scroll and weapon coating are kept when your combat helper would offer them, and so are consumables made for your class.
- Make Room for quest loot can no longer offer ammo, quivers, mounts, pets, unknown recipes, soulbound crafting materials or other item types JustJunk never sells.
- WoW Forever camping: Simple Wood is kept for campfires, and Fishing, Herbalism and Skinning now appear in Keep Materials For (This Character), since their camping recipes use materials. Open those profession windows once so the exact materials are learned.
- WoW Forever: herb seeds are kept for herbalists, Crude Wax Effigies and Hexed Pendants for enchanters, and undeciphered scrolls for mages. The Chef's Knife is always kept.
- WoW Forever: soulbound consumables such as battleground potions, rations and quest rewards are kept instead of always being sold.
- Item decision tooltips are one short line, "JustJunk sell (low AH value)" or "JustJunk keep (Tailoring material)", and only when it tells you something: no line means JustJunk won't sell the item. Greys, plain keeps, and keeps the game or JustGear already explains get no line, and the auction value is gone. A sale names the rule that decided it, such as "no upgrade". In combat only gear lines are hidden.
- The Pull Junk button and minimap button tooltips are shorter.
- White gear that is confirmed not an upgrade is sold even when it has no auction listing. Uncommon and better gear with no price is still kept in case it's valuable.
- Flint and Tinder is always kept.
- Tools your recipes require (such as Flint and Tinder for the Basic Campfire Kit) are learned when you open a profession window and kept.
- On WoW Forever, gear upgrade scoring now comes from the JustGear addon. An older JustQuest that still scores gear keeps working.
- On Retail with JustGear scoring your gear (its default), JustJunk follows JustGear's verdict, so it no longer sells a piece JustGear's tooltip calls an upgrade or your call, even below your item level. Gear JustGear rates no upgrade is sold even when its item level is close to yours, though a tradeable green with no auction price is still kept. With Pawn chosen in JustGear, without JustGear, or when JustGear has no weights for your specialization, the item-level rule decides as before.
- With TSM, items it has no auction data for are no longer valued at their vendor price. They are now priced by Auctionator or Oribos Exchange when available, or kept as unknown value instead of sold as not worth the AH trip.
- A one-hand weapon is compared with the weaker of your two equipped hands, so a dual-wielder's off-hand upgrade is no longer sold for being below the main hand's item level.
- Bag markers update right away when you change a selling setting after visiting a vendor.
- Sell and keep markers in your bags update right away when you turn JustPawn's item-level weighting on or off, instead of after your next bag change.

## [1.2.0] - 2026-11-17

### Added

- Optional bag-item tooltips show the keep/sell decision, its reason, and vendor/auction value for the current stack. Tooltips can be disabled independently of bag markers.
- Browse and remove individual keep/vendor overrides without clearing the entire list.
- Buying an item back pauses automatic selling until you close the merchant.
- Full-bag loot replacement and low-value non-stackable cleanup preserve protected items and require one confirmation click per deletion.
- Make Room works with native auto-loot and with several items in the loot window: it offers the swap for the most valuable remaining item, and checks again once the loot window opens and item data arrives. It still only acts when no general-purpose bag slot is free.
- Optional handoff from JustLoot: Make Room waits while JustLoot is auto-looting and takes over once its retry loop stops.
- When Make Room cannot help, a single chat line says why and confirms nothing was destroyed.
- WoW Forever support, with default keep-above values suited to its economy: gear 10g, consumables 2g, trade goods 3g and recipes 5g. Existing custom values are preserved.
- Added "Keep Equipment Set Items" under Gear, enabled by default. Disable it to evaluate saved-set gear by the normal item-level, auction-value and manual-keep rules.

### Removed

- Removed "Keep Uncollected Transmog": vendoring collects appearances, so this gear now follows the normal item-level, auction-value and manual-keep rules.

### Fixed

- Repair requests check actual guild funds, handle unlimited guild allowances, and fall back to sufficient personal funds when needed. Failed requests are reported rather than logged as completed repairs.
- Auto-repair runs when a merchant opens rather than waiting for the sell pass, so brief merchant interactions still request repairs.
- Gear with an unavailable item level is kept rather than treated as low-level gear.
- Refundable purchases and loot still tradeable with the group are kept, avoiding unsupported sale confirmations and preserving those windows.
- Selling is skipped at vendors that cannot buy items, including repair-only NPCs and token quartermasters.
- Selling stops after repeated vendor rejections instead of continuing through every bag slot and producing repeated errors.
- Grey items are valued at vendor price only. Auction House listings for greys are asking prices, not resale value, so they no longer protect carried greys or inflate incoming grey loot.
- A Make Room confirmation stays valid when loot slots are renumbered, and is cleaned up if the dialog is hidden before you confirm.

## [1.1.1] - 2026-07-20

### Fixed
- Pulling junk from the bank no longer spams "Item is locked" errors or leaves some items behind. When several stacks of the same item were pulled, each move could land on a bag stack that was still settling from the previous one, so the game rejected it. The pull now waits for each move to finish resolving before starting the next.

- Items that belong to an equipment set are never sold, never marked as junk, and never pulled out of the bank, whatever their quality. The previous check only looked at your bags and only applied to items that reached the gear rules, so a set piece stored in the bank or warband bank could be pulled out to be vendored. Spare copies of a set item are protected too, erring on the side of keeping.

### Changed
- Automatic merchant selling paces itself a little more conservatively, staying well within the game's action limits so selling a large number of items can't trip a rare disconnect. Grey junk is unaffected (it still sells in one instant batch).

## [1.1.0] - 2026-07-14

### Added
- Uncollected transmog is now protected everywhere JustJunk sells (bags, bank, and warband bank): any gear, weapon, or appearance-teaching item whose look you haven't collected yet is kept, so you can wear or use it to learn the appearance before selling. Already-collected looks and items you can never learn are still sold as normal. On by default; toggle under the Gear section ("Keep Uncollected Transmog").
- Bank cleanup: while your bank is open, a small "Pull Junk" button (a coin icon that attaches to the top of the bank window) moves sell-worthy items out of your bank and warband bank into your bags, ready to vendor on your next merchant visit. It uses the same rules as merchant selling, so anything protected there stays put. The warband bank is treated more cautiously still: equippable gear (Common quality or better) and containers are always left alone, since they may be an upgrade for an alt at another level or hold collectibles - only trade goods, consumables, and grey junk are pulled from it. Drag the button to reposition it, or hide it under General options. There is also a minimap button and a /jj bank command that trigger the same cleanup, so it works no matter which bag addon you use (the minimap button can be hidden under General options). An "Include Warband Bank" option (on by default) lets you limit the cleanup to this character's bank if you keep another character's materials or storage in the warband bank.
- Armor of a type your class can never wear (e.g. cloth or mail on a rogue) is now sold whatever its item level, since it can never be an upgrade. This works on its own and does not require Pawn. Soulbound (bind-on-pickup) off-type pieces you can't use, sell, or pass to an alt are cleared out; valuable bind-on-equip pieces worth more than your keep-above threshold are still kept for the auction house.
- Pawn integration: when Pawn is installed with an active scale, gear inside the item-level safety margin is also sold if Pawn says it is not a stat upgrade for anything you have equipped, even when it is a higher item level. Trinkets and artifacts are always kept (their effects can't be judged by stats), and gear worth more than your keep-above threshold on the auction house stays protected. On by default; toggle under the Gear section ("Sell Non-upgrades (Pawn)"). No effect without Pawn.

### Fixed
- Turning off a per-category enable toggle (Gear, Consumables, Trade Goods, Recipes), Merchant Automation, or Auto-sell Grey Junk had no effect: the "off" state was not saved and the setting reverted to its default. All on/off options now save and apply correctly.
- Off-armor-type gear (cloth/mail on a leather class, etc.) was only sold when Pawn was installed with an active scale; it is now sold on its own, so bind-on-pickup off-type pieces no longer pile up when Pawn is absent or has no scale for the character.
- Bag sell-markers now refresh right away when you change a selling setting in the options, instead of waiting for the next bag update.
- Auto-sort Bags now works when a custom bag addon has replaced the default bag UI. The sort previously relied on an event those addons suppress, so opening your bags never triggered it.
- Tradeable gear of an armor type your class can't use is no longer vendored when it has no auction-house price. Without price data its value is unknown, so it is now kept (it may still have transmog or auction value); soulbound off-type pieces are still cleared, and off-type gear with a known price below your threshold is still sold. This mainly affects players without an auction price addon, who previously saw all such pieces sold.
- Collectible protection (mounts, pets, toys) is hardened against a future game data change, and a couple of edge cases in the sell loop (a briefly locked item, a stuck retry) are handled more gracefully.

### Changed
- Options panel reorganized. General now holds the main switches (enable, merchant automation, merchant delay) plus an Interface section for where things show up (minimap button, bank cleanup button, warband bank, auto-sort, and the bag-marker style). A renamed Selling Rules tab holds the sell decisions, with every gear setting (item level, quality, keep-value, Pawn non-upgrades, uncollected transmog) merged into one Gear section instead of two separate boxes. Same settings and saved profiles, clearer layout.
- Options panel: added a Manual Overrides summary that shows how many items are on your always-keep and always-vendor lists, with a button to clear each. Merchant settings (and bag markers) stay usable even when merchant automation is turned off. The keep-value sliders now reach 10000g, and for trade goods and consumables the slider is labelled "Keep if Stack Value Above" to reflect that it measures a stack's value rather than a single item.
- Trade goods and consumables are now judged by the value of the bag slot they occupy, not the price of a single item. A consumable is judged by the stack you actually carry. A trade good you can gather or craft with a profession you have is judged as a full stack, since a partial stack will build back up through normal play and is worth the slot; a trade good tied to no profession you have is judged only by the units you carry, so a leftover handful that would sit unused for months gets sold. Trade goods and consumables with no auction-house price at all are sold (soulbound crafting materials are still protected).
- Poor (grey) items are now always treated as junk and sold, so the bag markers, WoW's bulk junk sale, and the item-by-item pass all agree on them (a manual keep or turning off Auto-sell Grey Junk still spares them).
- The default "keep gear worth more than" threshold is now 750 gold (was 500), selling a little more low-value gear by default. As always, you can change it under the Gear options.

## [1.0.0] - 2026-06-30

### Added
- A quick inventory sort (WoW's own sort, never the bank or warband) runs automatically right after the addon auto-sells at a merchant, compacting the emptied slots. An optional "Auto-sort Bags" toggle (off by default) additionally sorts whenever you open your bags. Both skip combat and banking; the on-open sort defers while a merchant is open so it never races the sell pass.
- Automatic merchant selling with a configurable start delay, plus auto-repair from personal or guild funds.
- Auto-sell of grey/Poor junk via WoW's native bulk sell - instant, honors the bag "exclude from junk sell" flag, and gated by an "Auto-sell Grey Junk" toggle (on by default) that also governs the per-item pass and bag markers. Skipped automatically when a grey item is manually kept.
- Market-aware protection using TSM, Auctionator, or Oribos Exchange, tried in a configurable order with fallthrough; keeps anything worth your time to auction. (Oribos needs no AH scanning, so it works as an out-of-the-box price source.)
- Item-level gear protection, equipment-set protection, soulbound/BoA/BoW protection, and collectible protection (toys, mounts, companion pets, currency, housing decor, quest items).
- Reagents and enchanting materials are evaluated alongside trade goods; soulbound crafting materials are protected.
- Bag markers that flag sell candidates on bag buttons before you open a merchant, with display styles: Coin, Coin + Glow, Coin + Dim, or off.
- Manual per-item overrides via slash commands: `/jj keep`, `/jj junk`, `/jj clear`, `/jj overrides`.
- Session sale summary (items sold and total vendor value) printed on completion or merchant close.
- AceConfig options panel and a structured slash-command surface (`/jj` opens options, subcommands, and an `inspect` diagnostics namespace with usage/help output).

### Changed
- Simplified sell settings: each category now has just enable, max quality, and a single "keep if AH value above X gold" threshold (the per-category safety multiplier was removed). Gear item-level protection collapses to one "Gear Safety Margin (%)" knob. All category and item-level defaults now live in a single source of truth.
- Bag markers refresh directly off Blizzard's item-button update cycle and the bag-open event instead of a polled bag-update timer, keeping markers in sync with less overhead and removing a load-order gap. Per-button state is held in a single weak-keyed table, and each button's original `IconBorder` alpha is preserved to coexist with item-overlay addons.
- Merchant setting changes apply immediately to active evaluation through a settings-change listener.
- Performance: session-persistent scan state and cached merchant/category settings cut per-item overhead; price lookups use full-item-link cache keys with no-data TTL caching.

### Fixed
- Ghost sell markers under combined bags: each button is now evaluated against its own bag/slot rather than the parent frame's bag ID with the button's slot.
- Sale summary counted an item's maximum stack size instead of the actual stack in the slot, inflating the reported item count and value.
- Locked slots are retried on later sell ticks instead of being skipped after the first full pass.
- Recipe known-spell checks use `C_SpellBook.IsSpellKnown` for current retail compatibility.
- Options/profile init reliability: safe LibStub resolution and embedded Ace dependencies (`CallbackHandler-1.0`, `AceGUI-3.0`) with corrected TOC load order.
- Merchant queue replay no longer references undefined handlers.
- Hardened the internal bag/slot key so it cannot collide on very large bags; removed an accidental duplicate engine source file and a dead durability scan in auto-repair.
