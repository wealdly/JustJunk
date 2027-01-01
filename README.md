# JustJunk

A World of Warcraft addon that automatically sells everything in your bags that isn't worth keeping - and keeps what is. It auto-repairs, clears junk, and vendors low-value items, using market-price awareness to protect anything worth your time to auction.

## How it decides

JustJunk sells an item only when it can confidently classify it as not worth keeping. It **keeps** anything that is:

- a potential gear **upgrade** - within your gear safety margin of what you have equipped in that slot
- **worth your time to auction** - its AH profit clears the per-category keep-above threshold, after the AH cut, the vendor price you give up, and the time it takes to get it sold. Consumables and trade goods are judged per item, and a slot of them must also be worth what a full stack (up to 20) would be, so one or a few lone items don't hold a bag slot
- worth **saving for an alt** - account-bound (BoA / BoW) items
- **essential** - Hearthstone, Soul Shards, profession tools, fishing poles, class reagents, keys, bags (a soulbound one only while it is bigger than a bag you wear that it could replace), items that start a quest, and non-grey items a vendor won't buy. These are never sold or destroyed by any feature, including Make Room and cleanup
- a collectible or special item - toys, mounts, pets, currency, housing decor, quest items, items an active quest asks you to collect, unknown recipes, equipment-set pieces, manual keeps, soulbound crafting materials, materials your own professions craft with (with Lean Bags, those you are likely to use soon), and (for enchanters still leveling) greens to disenchant

When in doubt, it keeps: if no price addon is there to value an item, or its type can't be classified, it stays in your bags. A consumable or trade good that your price addon has no price for is a different case: the addon looked and found nothing, so it is sold as having no auction value. An addon that has not scanned an auction house yet has not looked, so until it has, consumables, trade goods and green gear your class can't use are not sold for want of a price. Grey/Poor items are the one exception - they're treated as junk and sold by default (toggle it off any time).

## Features

### Merchant Automation

- Automatic handling when you open any merchant
- Auto-repair from personal funds, or the guild bank when available and permitted
- Clears grey junk through WoW's native bulk sell - instant, respects bags flagged "exclude from junk sell," and on by default (toggleable)
- Skips repair-only vendors that can't buy junk, and never touches locked or quest items
- Checks both the guild repair allowance (including unlimited allowances) and actual funds, with personal-fund fallback when needed
- A buyback attempt pauses automatic selling for the rest of that merchant visit, so your correction is not immediately sold again

### Smart Selling Pipeline

- Per-category evaluation for gear, consumables, trade goods, and recipes
- Each category has its own enable toggle, max quality, and "keep if AH profit is above X gold" value
- Recipes are only sold once you already know them
- Your best food, drink, bandage and potion of each type (health, mana and so on) is always kept, however low its level and however many stacks of it you carry (Lean Bags lets go of the last few of outgrown food and drink)
- Consumables you have outgrown (required level 10 or more below yours, with 10 better ones of the same type in your bags, or 3 potions where they stack to 5) lose their automatic keeps and need four times the usual auction profit to stay. Crafting materials have no level rule
- Lean Bags (WoW Forever, on by default) sells more of what you are unlikely to use soon: materials no recipe near your skill needs, or too few of them for 5 crafts; cheap supplies vendors sell (both stay while your bags hold everything for a recipe that still gives skill); buff food that is not your best for its stat; the last few of food and drink 10 or more levels below you; and plain food once you carry 10 of a higher level, cooked food included
- Account-bound (BoA, BoW) items are kept unless they're grey; a warbound-until-equipped piece counts as your own once you equip it
- Reagents and enchanting materials are evaluated alongside trade goods; soulbound crafting materials are protected
- Hunters on WoW Forever keep one stack of food their pet eats, unless the food and materials they keep anyway would feed it. Rogues there keep vials, and Fadeleaf, while their bags hold everything for a poison or Blinding Powder of their level
- Drops you can still trade to your group are kept until the trade time runs out. On WoW Forever they are judged like your other gear as soon as you leave the group, or when no one else's class in it can ever use them
- Collectibles are protected: toys, mounts, companion pets, currency, and housing decor are never sold
- Session sale summary on completion (items sold and total vendor value)

### Market-Aware Protection

- Looks up auction value before selling and keeps anything worth meaningfully more on the AH
- Auction Logistics: counts the trip to the auction house (or mailing to an AH alt, with postage), posting time, and relisting unsold items, valued at what your play time is worth. Learns how many items you post per trip so the trip cost is shared fairly
- Configurable price-source order, with a no-data cache to avoid repeated lookups
- With no price addon for an item, consumables and trade goods are kept ("JustJunk keep (no price source)") and greys still sell

### Item-Level-Aware Gear Evaluation

- A single "gear safety margin" keeps gear within a percentage of the item level equipped in that slot (Retail; on WoW Forever gear is judged by JustGear's score, and without JustGear most non-grey gear is kept)
- Falls back to your average item level when the slot is empty
- Equipment-set protection: items in a saved equipment set are always kept

### Bag Markers

- Marks sell candidates directly on bag buttons before you ever open a merchant
- Coin, Coin + Glow, and Coin + Dim display styles, or off
- Shown while Merchant Automation is on
- Also shown in Baganator's bags as its junk coin, once JustJunk is picked under Junk detection in Baganator's settings (Baganator picks it by itself the first time if it was on Poor quality)
- Refreshes in step with Blizzard's own bag updates, so markers stay in sync with low overhead
- Preserves and restores each button's original icon border to coexist with item-overlay addons

### Manual Overrides

- Per-item "always keep" and "always vendor" lists via slash commands
- Overrides take effect immediately and are reflected in bag markers
- No keybindings are needed
- Browse either list under **Selling Rules > Manual Overrides** and remove an individual item without clearing the rest

### Loot Alert
- Loot something with a high auction price and it shows on screen for a few seconds with its icon, count and total price, with a sound and a clickable link in your chat
- Alerts from 1g on WoW Forever and 1,000g on Retail; change it under **General > Loot Alert**, or turn it off there
- Only for what you loot yourself, rolls you win included, and only by an auction price, not one known to be more than 7 days old. Never for grey or bound items, or items you buy, craft or get from a quest

### Item Decision Tooltips

- Bag-item tooltips get one line that starts with what to do and then says why, using the same rules as bag markers: **Vendor** (JustJunk sells it), **Auction** (worth more there after costs), **Disenchant**, **Open** or **Keep**. The three you have to do yourself are yellow. For example "Vendor not worth AH" or "Keep Tailoring material"
- With Auction Value in Tooltips on, every bag item gets its action, except gear in combat and, while Merchant Automation is off, what would otherwise sell. With it off, a keep only gets a line when its reason is news, and greys get none: no line then means JustJunk won't sell the item
- When the verdict rested on an auction price that is old (more than 7 days) or missing, the line adds "rescan AH", and a merchant visit that sold such items says so once in chat. A missing price is flagged only while none of your price addons has read the whole auction house in the last 7 days; after that the item just was not listed, and the note stays away. What counts: a full Auctionator scan (recognized by prices from the last 7 days for at least three of Linen Cloth, Strange Dust, Copper Ore, Light Leather and Peacebloom), BootyBayBroker's delivered prices from the last 7 days, on WoW Forever Oribos Exchange data from the last 7 days, or, for weapons and armor, a OneForAll gear scan. With TradeSkillMaster or Mastercraft alone (on Retail also Oribos Exchange), a missing price always carries the note; with OneForAll alone, only weapons and armor can get it, since it prices nothing else
- While a price addon is still loading its prices after login, an item that would sell for having no auction price, or only an old one (on WoW Forever, or only one from Oribos Exchange), is kept instead for up to two minutes ("Keep prices loading") and decided as usual once the prices are in
- Toggle under **General > Interface > Item Decision Tooltips**

### Auction Value in Tooltips

- Ends the same line with the vendor price and the auction price of the whole stack, as "vendor / auction", and hides the game's own Sell Price line. The higher one is white, the other gray. Items outside your bags get the prices alone
- A single price is the vendor price: the item is bound, grey, sold by vendors (WoW Forever) or has no auction price. "-" means vendors don't buy it, and "?" that the auction price is more than 7 days old
- **Hide Other Price Lines** (on by default) leaves out what other addons say of the same thing while this is on: Oribos Exchange's price lines and, on bag items, Caerdon Wardrobe's Sell and Auction rows. Their own settings are put back when you log out or turn it off. A line you turn on again yourself (`/oetooltip on`, or Caerdon Wardrobe's settings) stays until the next login or reload. To switch one of Caerdon Wardrobe's rows off for good, turn Hide Other Price Lines off first: while it is hidden its box shows unticked, and its own setting comes back at logout. On Retail, Oribos Exchange's battle pet prices are hidden with its other lines
- WoW Forever: an item Oribos Exchange marks as sold by vendors is never kept for its auction price, since a buyer can get it from a vendor
- On by default on WoW Forever, off on Retail. Toggle under **General > Interface > Auction Value in Tooltips**

### Bag-Space Recovery

- Optional full-bag loot replacement offers a lower-value junk stack for removal, with confirmation and item protections; quest loot takes priority and may replace the cheapest eligible non-quest item even if it is not junk
- If a full-bag error has no readable loot, Make Room offers a junk stack to remove before retrying manually
- `/jj cleanup` reviews very low-value non-stackable junk; its default cutoff is 5% of average occupied-slot value, configurable from 1% to 10%. Zero-value grey junk is eligible even when the average is zero
- An optional setting includes grey stacks in cleanup; off by default
- Cleanup confirms one stack per click, rechecks its identity and price, and never raises the initial cutoff as items are removed

## Installation

1. Extract to `Interface\AddOns\JustJunk`
2. `/jj` to open options, or just open a merchant - automation runs on its own

## Configuration

Options are organized into tabs. Each shows the essentials; tick **Show Advanced Settings** above
the tabs (saved for the whole account) to see every option. Hidden settings keep their
values.

| Tab | Purpose |
|-----|---------|
| **General** | Master enable, merchant automation and interface options |
| **Selling Rules** | Price source, per-category rules, junk cleanup and individual manual overrides |
| **Profiles** | AceDB profiles |

## Commands

```text
/jj                                - Open options panel
/jj toggle                         - Enable/disable addon
/jj debug                          - Toggle debug mode
/jj keep <itemLink|itemID>         - Always keep an item
/jj junk <itemLink|itemID>         - Always vendor an item
/jj clear <itemLink|itemID>        - Remove a manual override
/jj overrides                      - Show override list counts
/jj bank                           - Pull sellable junk from the bank into your bags
/jj cleanup                        - Review very low-value non-stackable junk
/jj status                         - Show settings and price source status
/jj inspect pricing <itemLink|id>  - Show per-source pricing diagnostics
/jj inspect markers                - Show marker settings/mapping diagnostics
/jj help                           - Show command help
```

## Technical Notes

- **Fail-safe** - item-protection checks are written so that missing APIs or enum changes keep an item rather than risk selling it; protective enum fields are verified against current game data
- **Session-cached scanning** - sell scans persist scan state, with locked slots retried on later ticks
- **Reactive settings** - option changes apply immediately to active evaluation state without waiting for the next merchant open
- **Event-driven** - merchant and bag-update events drive work; price and availability lookups are cached with TTLs

## Acknowledgments & Credits

### Libraries

**[Ace3 Framework](https://www.wowace.com/projects/ace3)** - *WoWAce Community*
AceDB, AceConfig, AceGUI, and AceDBOptions for configuration, profiles, and the options panel.

**[LibStub](https://www.wowace.com/projects/libstub)** - *Kaelten, Cladhaire, ckknight, Mikk, Ammo, Nevcairiel, joshborke*
Library versioning. Public domain.

**[CallbackHandler-1.0](https://www.wowace.com/projects/callbackhandler)** - *Maintained by Nevcairiel and the Ace3 Team*
Event callback system used by the Ace3 libraries.

### Optional Integrations

JustJunk reads auction-price data from whichever of these you have installed, to protect items worth more on the auction house. They are tried in this order, falling through to the next when one has no price for an item:

- **[TradeSkillMaster](https://www.curseforge.com/wow/addons/tradeskill-master)** - uses your own scanned auction data (most current for your realm)
- **[Auctionator](https://www.curseforge.com/wow/addons/auctionator)** - uses your own scanned auction data
- **[Oribos Exchange](https://www.curseforge.com/wow/addons/oribos-exchange)** - ships bundled market data and needs **no auction-house scanning**, so it works the moment it's installed. On WoW Forever it is asked last, to fill in for items your own scans have no recent price for (for gear with a random bonus it keeps this place, since it prices each version)
- **OneForAll** (WoW Forever) - its "Cheap Upgrade Scan" of Bind on Equip gear, with a separate price for each random bonus ("of the Eagle"); for such gear this price is used first
- **Mastercraft** (WoW Forever) - its own auction house price scan. A price for an item it no longer found listed counts as old
- **BootyBayBroker** (Retail and WoW Forever) - the prices it holds for your realm. JustJunk only asks it for prices, through the functions it publishes for other addons: it changes none of BootyBayBroker's settings, and hiding BootyBayBroker's own tooltips and panels in its settings does not affect JustJunk

The first fresh price in that order is used: a price more than 7 days old gives way to a newer one further down. If every price is old, the first one is used; on WoW Forever, Oribos Exchange's if it is newer. One odd listing does not count there: a price more than 3 times above, or less than a third of, both the auction house and the region price of Oribos Exchange is ignored. **Selling Rules > Preferred Pricing Source** moves one addon to the front.

None are required, but installing at least one is recommended: without a price addon, JustJunk keeps consumables, trade goods and most other non-grey items (it won't sell what it can't value). It still sells grey junk, soulbound items its rules clear, and common or unusable gear. Oribos Exchange is the lowest-effort way to get full price-aware selling, and serves as a reliable fallback behind TSM/Auctionator.

Armor of a type your class can never wear (for example cloth or mail on a rogue) is sold whatever its item level, since it can never be an upgrade. This needs no add-on. Soulbound off-type pieces you can't use, sell, or pass to an alt are cleared out; valuable bind-on-equip pieces above your keep-above threshold are still kept for the auction house.

Items an active quest needs are kept until the quest leaves your log, read from the game's own quest log. **[Questie](https://www.curseforge.com/wow/addons/questie)**'s quest database (QuestieDB) makes this exact when installed: it matches collect objectives by item ID, and also keeps items a quest still needs that aren't listed objectives (such as trade goods you hand in), the item a quest started from, and containers that hold any of these.

**[Pawn](https://www.curseforge.com/wow/addons/pawn)** can add a further gear check on Retail. It is off by default: turn it on under **Selling Rules > Gear > Sell Non-upgrades (Pawn)**. With it on and Pawn installed with an active stat scale, gear that sits inside the item-level safety margin is also sold if Pawn says it is not a stat upgrade for anything you have equipped, even when it carries a higher item level. Trinkets and artifacts are always kept, since their effects can't be judged by stats alone. Without Pawn, or with the setting off, that near-item-level gear is kept, and gear worth more than your keep-above threshold on the auction house stays protected either way.

With **JustGear** scoring your gear on Retail (its default), JustJunk follows JustGear's verdict instead of the item-level margin and Pawn: gear JustGear calls an upgrade or your call is kept, and gear it rates no upgrade is sold (a tradeable piece with no auction price, or worth more than your keep-above threshold, is still kept). When JustGear has no opinion, or Pawn is chosen in JustGear, the rules above decide.

## License

GNU General Public License v3.0 or later (GPL-3.0-or-later). See [LICENSE](LICENSE).

The embedded Ace3 libraries retain their original licenses and are marked in `Libs/`.

---

*JustJunk is not affiliated with or endorsed by Blizzard Entertainment.*
