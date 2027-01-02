## [Unreleased]

### Selling
- WoW Forever: JustJunk keeps gear for other roles you play. Tick the roles under Keep Gear For in the newest JustGear's settings; the tooltip shows `Keep Tank gear`.
- WoW Forever: Oribos Exchange now has Forever prices, and JustJunk uses them as filler. Your own scans (Auctionator, OneForAll, Mastercraft, BootyBayBroker) are asked first; Oribos Exchange answers for items they have no price for, or none from the last 7 days. Gear with a random bonus ("of the Eagle") is the exception: Oribos Exchange prices each version, so there it goes ahead of addons that may only know one price for all versions. While its data is up to date, items it has no price for no longer say "rescan AH": nobody lists them.
- WoW Forever: one overpriced listing no longer makes an item look valuable. A scanned price more than 3 times above, or less than a third of, both Oribos Exchange prices (your auction house and the region) is ignored, and another price is used. `/jj inspect pricing` shows which price was ignored. Gear with a random bonus is left as it was.
- Item tooltips now say it all in one line: what to do, why, and the vendor and auction price of the whole stack, for example "Auction  16c / 39s" or "Keep buff food  20c / 2s". What you have to do yourself (auction, disenchant, open) is yellow. The higher price is white; "-" means vendors don't buy it and "?" that the auction price is more than 7 days old. It replaces the game's Sell Price line, which comes back when you turn it off. **Hide Other Price Lines** also leaves out Oribos Exchange's prices and Caerdon Wardrobe's Sell and Auction rows while you play; their own settings are not changed. On by default on WoW Forever, off on Retail: **General > Interface > Auction Value in Tooltips**.
- With OpenMap_Plus, items you hover inside its map tooltips show the vendor and auction price line too.
- WoW Forever: items vendors sell, like Cracked Leather Boots, are no longer kept because someone lists them at a high price. Food, tools, crafting materials and anything else kept for another reason stay.
- A soulbound bag no bigger than any bag you are wearing is now sold. One that is bigger than even one of them is kept, as is any while you have a bag slot free. Reagent bags are compared with your reagent bag.
- Closing the auction house rereads auction values, so bag coins and tooltips show what a scan there just found. On WoW Forever, when JustFix's "Scan for all" is on, the after-sale note about missing or old auction values tells you to use it (`/justfix scan`).
- Consumables and trade goods are now kept on their auction profit per item, after the auction house cut, the vendor price and your time, so one setting suits any stack size. The default on WoW Forever is 50c per item: a stack of Copper Ore at 1s each is kept, cheap cloth is sold. A slot must also be worth what a full stack of up to 20 would be (10s by default, 5s for ore that stacks to 10), and an item that does not stack is held to 10s, so a single item, or a few, no longer hold a bag slot unless they are valuable; the tooltip shows `Vendor too few`. Materials your own professions gather count as a full stack, since they build back up (not with Lean Bags, see below). On Retail the defaults are 10s per consumable and 25s per trade good.
- Your saved Consumables and Trade Goods keep-above values were per stack and can't carry over, so both start again from the new defaults. Gear and Recipes keep yours.
- Miners keep ore and bars for smelting before they open the Smelting window, and on Retail jewelcrafters keep gems and ore, and scribes keep pigments, inks and herbs, before they open their profession window. Before, only the Smelting window scan kept a miner's copper.

- WoW Forever: JustJunk knows every material your professions use from the start. Lean Bags (below) decides how many of them are kept; with it off, all are. Before, a material a profession borrows from another (leather for Blacksmithing and Engineering, dyes for Tailoring, vials for Alchemy, spices for Cooking) could be sold until you had opened that profession's window.
- Items bound to your account or warband are now recognized and kept for your other characters, including warbound-until-equipped gear you have not equipped. Before, they were sold like any other item.
- The backpack's own "exclude from Sell Junk" setting now works; before, only the other bags' did.
- Two versions of the same item ("of the Wolf" and "of the Owl") no longer share one auction price.

- Low-level consumables no longer pile up. Once you carry enough of a better food, drink, potion or bandage of the same type (10, or 3 potions where they stack to 5), one that needs a level 10 or more below yours is sold unless it makes four times your Consumables auction threshold. The item tooltip shows `Vendor outgrown`.
- Your best food, drink, bandage and potion of each type (health, mana and so on) is always kept, however low its level and however many stacks of it you carry, along with the best one for a later level. The tooltip shows `Keep best you have`.
- Buff food counts apart from regular food, and buff food for each stat apart from the others, so you keep your best of each: a low speed or stamina food you keep for its buff is not sold for being lower level than buff food for another stat.
- The level rule never touches crafting materials, or consumables that any of your characters' recipes use.

- When a price addon or the combat helper breaks after an update, the items JustJunk can no longer judge are kept instead of sold (the tooltip shows `Keep couldn't check`), and the rest of your bags is still handled. If QuestieDB breaks, items named in your quest log are still kept. `/jj status` now tells a price addon that isn't installed from one whose prices JustJunk can't read.
- The best food and the best drink you can use are always kept, even with only a few left and however cheap or low level they are, so a sale never leaves you without. Only your own "always sell" mark, or a grey item, goes past that.
- Conjured food and water no longer make JustJunk sell the food and drink you bought: they vanish, and yours would be gone.
- WoW Forever: bandages are ranked by the First Aid skill they need, so a big stack of weak ones no longer makes JustJunk sell your good ones. Potions and food much stronger than their level requirement says are not sold as outgrown.
- Clams, boxes and other unopened items that hold loot are kept until you open them. The tooltip shows `Open may hold loot`.
- WoW Forever: Lean Bags keeps the rod an enchanter needs for the next runed rod, and Pet Bombling and Lil' Smoky are kept like other pets.
- Gear "of the Wolf" and the like that Auctionator has never seen in that version is no longer judged by the price of the item's cheapest version while another price addon knows the right one.
- Consumables and trade goods are no longer sold for having no auction price before your price addon has scanned an auction house on that realm and faction; the tooltip shows `Keep no AH scan yet`. Green gear your class can't use also stays while no price addon could price it.
- Retail, when JustGear gives no verdict: bows, guns, crossbows and wands are compared with the weapon you hold, a two-hander with the weaker of two you wield, and a ring or trinket for an empty slot with your average item level. Before, upgrades could be sold.
- Retail: Leveling Mode no longer sells materials an older expansion's profession skill still needs.
- Items you marked to always sell now count in the sale summary, and so do sales the server takes a moment to confirm.
- The sale summary now also says what an automatic repair cost, and when the guild bank paid: `Sold 25 item(s) for 85s 82c, repaired for 20s 51c`. The game's own "You gained" line has your repair taken off, so it can be lower than JustJunk's sale total.
- WoW Forever: new **Lean Bags** setting, on by default, for bags full of small stacks you never use. Turn it off under Selling Rules to keep every material your professions use, as before.
  - Crafting materials are kept only for recipes that still give skill, now or within about 75 points (90 for Cooking, so the fish for your next recipes stay), including through what they are made into (ore for bars, hides for cured hides).
  - Cheap supplies vendors sell (vials, thread, salt, dyes, spices) are not kept. Neither is a material only one or two such recipes use, until you have enough for 5 crafts, counting your bank. Both stay while your bags hold everything for a recipe that still gives skill, so the spices for the meat you carry are not sold.
  - Buff food is kept only when it is your best for its stat. Food and drink 10 or more levels below you is not kept once fewer than 10 are left, unless it is the best you carry or you have fewer of a better one.
  - Plain food is sold once you carry 10 of a higher level that you can eat, cooked food included: 10 Longjaw Mud Snapper let Darnassian Bleu go. Plain food of the same level as your cooked food stays.
  - Anything it stops keeping still stays when it is worth auctioning, by the number you really carry. It can sell materials for quests you have not accepted yet, or that your other characters need.
- WoW Forever: hunters keep one stack of food their pet eats, the best for its level (`Keep pet food`); other stacks follow the normal rules. Nothing extra is kept once 10 of the food and materials you keep anyway would feed it. JustJunk remembers what your pet eats, so the food also stays while the pet is away. Until it has seen your pet, from level 10 on, it keeps one stack of each kind of pet food you carry.
- WoW Forever: rogues keep vials, and the Fadeleaf for Blinding Powder, while the bags hold everything for a poison or powder of their level (`Keep for poisons`).
- WoW Forever: gear is now kept for the auction house only when it makes 3s over vendoring it, up from 20c. If you changed that setting yourself, yours stays.
- Leveling Mode no longer sells materials you still need for what is made from them, such as ore for bars or hides for cured hides, or herbs and ore to mill and prospect on Retail. On WoW Forever it works without opening your profession windows first; on Retail, open each one once more.
- WoW Forever: a soulbound drop you can still trade to your group is no longer held for the whole two hours when nobody could use it. Once you are not in a group, or no one else's class in it can ever use the item, JustJunk judges it like your other gear, so one that is no upgrade is sold. Cloth, cloaks and jewelry suit every class and stay while you are grouped. Buying an item back may not bring its trade time back.
- After a sale, your bags are tidied once the sold items have really left them, so no gaps stay behind. A merchant visit that sells nothing no longer sorts your bags.
- A few refused items scattered through your bags no longer end the sale early. JustJunk still stops when a vendor refuses three in a row.
- Retail: an item with a crafting quality that a quest asks for is now kept.
- When the game can't tell JustJunk what is in your equipment sets, your quest log or a bag's "exclude from Sell Junk" setting, the items are kept instead of sold.
- Gear priced from an old Auctionator price of its basic version is no longer treated as freshly priced: a newer price from another addon is used, or the tooltip says "rescan AH".
- Pull Junk now looks in every bank tab the game has, not just the first 6 (5 in the warband bank).
- `/jj inspect pricing` uses your Preferred Pricing Source, as the selling rules do.
- Turning JustJunk off and on again after a buyback no longer leaves the next merchant visit without automatic selling.
- If another addon hides the cleanup confirmation, `/jj cleanup` and Make Room keep working.
- Make Room no longer takes the reagent bag for an ordinary bag. It now offers to clear a slot when only the reagent bag has room, never picks an item in the reagent bag, and offers nothing for loot that still fits in a reagent, profession or other special bag.
- Make Room's Destroy button still works after you hide the interface and show it again with the question open. Before, clicking it did nothing.
- `/jj inspect pricing` says so when it can't tell which item you mean, instead of reporting an item without a price.
- Pull Junk only tries items a free slot can hold. Free slots in a quiver, a profession bag or the reagent bag no longer count for items that can't go in them, and the message now says when your bags are full.
- Make Room no longer offers to destroy junk for loot that fits on a stack you already carry.
- `/jj cleanup` works with a caged battle pet or a keystone in your bags.
- Turning JustJunk off stops a Pull Junk that is running.
- Closing the bank while junk is being pulled now tells you how many items were pulled.

### Loot alert
- New: when you loot something with a high auction price, JustJunk shows it on screen for a few seconds with its icon, count and total price, plays a sound, and posts it in your chat with a link. Several at once share one alert. It counts only what you loot yourself, rolls you win included, and only auction prices, not ones known to be more than 7 days old. It is on by default, from 1g on WoW Forever and 1,000g on Retail; change that or turn it off under **General > Loot Alert**.

### Settings

- Switching, copying or resetting a profile takes effect at once: keep and sell lists, bag coins, the minimap button and debug mode follow the new profile, and a sale in progress stops if the new profile has selling off.
- What JustJunk learned from your profession windows is no longer lost when you switch or reset a profile.
- Bag coins disappear when JustJunk is turned off, and open bags now show at once what a level gained, new gear or a change in another bag means for them. With Merchant Automation off, tooltips no longer say an item will be sold.
- JustJunk's sell marks now show in Baganator's bags, as Baganator's junk coin. Pick JustJunk under Junk detection in Baganator's settings; if it is on Poor quality there (its default), Baganator switches to JustJunk by itself the first time, and you can switch back. With it picked, sorting in Baganator puts what JustJunk would sell at the opposite end of your bags. Bag Markers and Merchant Automation must be on. Baganator also shows the coin in a bag you excluded from Sell Junk, though nothing in it is sold, and shows none on a second stack of your pet's food, though that can be sold. The glow and dim styles only apply to the game's own bags.
- **Include Warband Bank** can be changed while the Pull Junk button is hidden; it also applies to the minimap button and `/jj bank`.
- Several option descriptions now say what JustJunk really does, such as when JustGear's verdict on your gear replaces the item-level margin.
- The auction profit sliders have shorter names, **Keep Above (Silver Each)** and **Keep Above (Silver)**, so the unit is no longer cut off (gold on Retail).
- **Show Advanced Settings** now sits above the tabs, apart from the settings it reveals.
