# Cross-addon contracts

What JustJunk reads from other addons and what it exposes to them. Checked against the code, not
in game. Verify the named function before relying on a detail here, and update this page when a
contract changes. `python tools/check_contracts.py` looks for the names below in the installed
addons; see [DEV_TOOLING.md](DEV_TOOLING.md).

Anything another addon answers is read under `pcall` with a type check. A failed answer keeps the
item, with two exceptions: without a verdict from JustGear, Retail falls back to item level, and
without QuestieDB only the item names in the quest log protect quest items. An error that gets past those checks keeps the item too (`"decision
failed"`), and the first one of a session goes to the game's error handler.

## Consumed: gear scoring

`JustJunk.ItemEngine.GetGearScoring()` ([ItemEngine.lua](../ItemEngine.lua)) returns the first
of `_G.JustGear.GearScoring`, then `_G.JustQuest.GearScoring`, whose `version == 1` and whose
`EvaluateItem` is a function. JustQuest published the same table before JustGear took it over;
it stays as a fallback for older installs. `## OptionalDeps: JustGear, JustQuest` in the TOC
makes either load first.

On WoW Forever `CheckItemLevel` calls `pcall(scoring.EvaluateItem, itemLink)` and reads the
result as follows. Anything unrecognised keeps the item: a false sell is worse
than a false keep.

| Result | JustJunk does |
|---|---|
| A scorer that is not version 1 or has no `EvaluateItem` | Keeps non-grey gear; "Gear scoring: unavailable" as below |
| No scorer (neither addon loaded) | Keeps non-grey gear, except armor whose proficiency is not known yet (sellable as "armor you can't wear yet"); `/jj status` shows "Gear scoring: unavailable" |
| `EvaluateItem` errors, or returns a non-table | Keeps; debug line under the `Item` category |
| `status == "upgrade"` | Keeps (reason mentions `requirementsNotMet` when set) |
| `otherRole` set | Keeps (`"gear for your Tank role"`): the player asked JustGear to keep gear for that role too |
| `status == "not_upgrade"` and `isUpgrade == false` | Sellable as a confirmed non-upgrade |
| `reason` is `"no hand free for this off-hand item"`, `"off-role primary stats not evaluated"` or `"off-hand requires a different main hand"` (`SCORER_FALLBACK_REASONS`) | Falls back to the item-level margin; sellable only when that says below margin |
| Any other result (for example `status == "unknown"`, which includes combat) | Keeps |

The first fallback reason is the exact string JustGear returns from `Services/GearScoring.lua`. The
other two come only from older scorers: JustGear before 1.1.0, and the off-hand case as JustQuest
worded it. If JustGear rewords the first, JustJunk silently stops using the item-level fallback for
those items (they are kept, never sold).

Gear the class can never use (class masks, a red "Classes:" tooltip line) is sellable before the
scorer is asked and does not depend on it. Gear whose weapon or armor proficiency is not known yet
goes to the scorer, which rates it within its skill horizon (an upgrade once usable comes back as
`upgrade` with `requirementsNotMet`). The armor-proficiency shortcut
(`IsUnwearableArmorWithoutScoring`) applies only when no scorer is loaded, both in
`CheckItemLevel` and in the unpriced-gear rule of `CheckAuctionValue`; with a scorer, an unpriced
tradeable not-yet piece rated `not_upgrade` is kept like other unpriced uncommon gear.

### Retail

On Retail `CheckItemLevel` asks JustGear only while JustGear is the active scorer
(`GetRetailGearScoring`): `GetGearScoring()` returned `_G.JustGear.GearScoring` (an older
JustQuest's table is not used on Retail), and
`_G.JustGear.Core.GetModule("Config").RetailScorer()` returns `"justgear"`, under `pcall`. That
call is JustGear's internal Config module, not part of its published contract: JustGear's
`EvaluateItem` scores with its own weights whatever the player chose under its Gear Scoring
setting, while its tooltip shows Pawn's verdict when Pawn is chosen. If the module or function is
missing, errors or says `"pawn"`, JustGear is not asked and the item-level rule below decides.

Class rules (gear the class can never use, wrong armor type) decide first. Then
`RetailGearScoreVerdict`:

| Result | JustJunk does |
|---|---|
| `EvaluateItem` errors, returns a non-table, or `noOpinion == true` out of combat (no weights for the specialization, a slot JustGear doesn't score) | No verdict: the item-level rule decides (safety margin, then the Pawn check) |
| `noOpinion == true` while `InCombatLockdown()` (JustGear scores nothing in combat) | Keeps (`"upgrade score unknown, keeping: scoring deferred during combat"`); markers are redone when combat ends |
| `status == "upgrade"` | Keeps (`"gear-score upgrade"`, or `"... once you can use it"` with `requirementsNotMet`), whatever the item level |
| `status == "not_upgrade"` and `isUpgrade == false` | Sellable as `"confirmed gear-score non-upgrade"`, within the item-level margin too |
| Any other result (for example a trinket, an effect, data still loading) | Keeps (`"upgrade score unknown, keeping: <reason>"`) |

A sellable verdict still goes through `CheckAuctionValue`, so an unpriced tradeable green rated
`not_upgrade` is kept as unknown market value. `/jj status` does not report JustGear on Retail.

## Consumed: auction prices and their age

`JustJunk.MarketEngine.GetPrice(itemLink, preferredSource)` ([MarketEngine.lua](../MarketEngine.lua))
asks its sources in order and returns a price above zero with its source ID, or `0, "no_data"`
(or `0, "pending"` or `0, "failed"`, see below).
The order is TSM, Auctionator, Oribos Exchange, OneForAll, Mastercraft, BootyBayBroker (source IDs
`tsm`, `auctionator`, `oribos`, `oneforall`, `mastercraft`, `bootybaybroker`); on WoW Forever Oribos
Exchange comes last, as filler for items the player's own scans have no fresh price for (its prices
are a median over days, theirs are of the moment). A preferred source
(`merchant.preferredPricingSource`) moves to the front. These rules sit on top of the order:

- With no preferred source (`auto` or nil), gear whose very random-bonus variant has a price in
  the OneForAll scan asks OneForAll first: it is the player's own scan of that very variant.
- On WoW Forever a link that names a random-bonus variant asks Oribos Exchange third, as on Retail:
  its data has a price per item, item level and bonus name, while Mastercraft's price is the lowest
  of all variants and BootyBayBroker's and OneForAll's can be the item's own.
- On WoW Forever an item Oribos Exchange marks as sold by vendors (`days` 252, `IsSoldByVendors`) is
  not asked about at all by the decision: `CheckAuctionValue` sells it as `sold by vendors`, source
  `"vendors"`, before any price lookup, and the tooltip shows no auction price. `GetPrice` itself still
  answers, so the loot alert and the value of loot do not use this rule.
- On WoW Forever an outlier is skipped (`IsOutlier`): a price more than `OUTLIER_FACTOR` (3) times above,
  or less than a third of, both the `market` and the `region` median of Oribos Exchange, when its data
  is fresh and has both, and vendors do not sell the item (that price has no known age). The other sources do not vote: Auctionator, OneForAll and Mastercraft read
  the same cheapest listing, so they repeat an overpriced one. Measured on 2027-01-01 (US Normal
  Alliance, 3,872 items with a fresh Auctionator price and both medians): 59 above, 26 below. Of the
  56 above with 3 or more earlier scan days, all were at least twice the median of those days; of the
  25 below, 24 were at most half of it. Not applied to random-bonus gear, whose medians can be those of
  the plain item, nor on Retail, where nothing was measured.
- Fresh first: walking the order, the first fresh price wins, whichever source has it. A price is
  old when its source reports an age above `OLD_PRICE_DAYS`, or marks it old itself (see
  Mastercraft below); a source that cannot report an age is fresh. When no source has a fresh
  price, the first price in order is returned and its state is `"old"`; on WoW Forever Oribos
  Exchange's replaces it when both ages are known and its is the lower. With one price source
  installed nothing changes: its price is returned whatever its age.

A source that is installed but has not read its prices yet (BootyBayBroker before its
`PricesReady()`) is skipped: it has no answer, which is not "no price". Another source's fresh
price is used meanwhile, except that of Oribos Exchange on WoW Forever when it is asked after the
loading source: it is only filler. If none has one (no price, or only an old one, which the loading source
might replace), `GetPrice` returns `0, "pending"` instead of `0, "no_data"`. A source is waited
for at most 120 seconds from when it was first seen not ready (`PENDING_MAX`); after that it
counts as having no price until it is ready (`"failed"` when its ready check itself fails), so a source that never finishes does not hold
decisions for the session. That
answer is kept for 5 seconds (`NO_PRICE_TTL`), so tooltips and bag markers do not ask every source
each time; `MarketEngine.ClearCache()`, which BootyBayBroker's price-update callback calls, ends
the wait at once.

`CheckAuctionValue` in [ItemEngine.lua](../ItemEngine.lua) sells nothing on `"pending"`. The three
sales it makes for want of a price (`no AH value, safe to sell` for a stack,
`unpriced gear you can't use`, `common gear with no AH listing`) become the keep
`AH value loading` with price source `"pending"`; they are made as before once the source has
answered and still has no price. Greys, bound items, items another source prices and the keep
`non-grey item, unknown market value` are decided as they are without the waiting source. Callers
that read only the price (Make Room, loot priority) get 0, as for any unpriced item. Not checked
in game.

The stack sale `no AH value, safe to sell` also needs a source that looked:
`MarketEngine.HasSourceFor(itemLink)` is true when an installed source prices this kind of item
(any source, or a `gearOnly` one for weapons and armor). When it is false the stack is kept with
the reason `no price source, auction value unknown` and price source `"no_data"`;
`GetValueState` gives `nil` there, so the `rescan AH` note stays away.
`MarketEngine.HasLookedFor(itemLink)` is stricter: one of those sources must have read an auction
house, told by a recent reading (see [Scan recency](#scan-recency)) or by prices of any age for
three of the five reference commodities, since a single search or posting saves one price
(OneForAll, which has none, by having a scan of this realm and faction). An Auctionator without a scan of this realm and faction has no price for
anything, which is not "no auction value": the stack is kept as `no auction house scan yet`. The
sale `unpriced gear you can't use` asks the same for green gear, which is then kept as
`non-grey item, unknown market value`; white gear, greys and bound items do not ask. Not checked
in game.

The sources, their order and their functions are one table, `SOURCES` in
[MarketEngine.lua](../MarketEngine.lua); a new source is added there and nowhere else. A price
function answers the price, a note, and `true` when it failed: an error, text, a table, NaN. When
no source has a price and one failed, `GetPrice` answers `0, "failed"` and `CheckAuctionValue` keeps
the item (`price source failed`) instead of making one of the three sales above. A name that is
gone altogether is not a failure: the addon then reads as not installed. `/jj status` names it ("installed, but its prices can't be
read"), as it does a loaded addon in which JustJunk finds nothing it can read.

`JustJunk.MarketEngine.GetValueState(itemLink, preferredSource)` returns how far that price can be
trusted, then why:

| State | Meaning |
|---|---|
| `"fresh"` | A source has a price and does not call it old, or cannot report an age |
| `"old"` | The source reports an age above `MarketEngine.OLD_PRICE_DAYS` (7) days, or marks the price old itself |
| `"missing"` | A price source that prices this kind of item is installed, none has a price, and no reading of the last `OLD_PRICE_DAYS` days would have priced the item (see [Scan recency](#scan-recency)). OneForAll prices weapons and armor only (`gearOnly`; `C_Item.GetItemInfoInstant` gives an equip location and item class Weapon or Armor), so by itself it leaves no other kind of item missing. Every other source counts for every item |
| `nil` | No price source is installed (`"no price source installed"`), or none that prices this kind of item (`"no installed price source prices this kind of item"`); or one has not read its prices yet (`"a price source has not read its prices yet"`, where `GetPrice` answered `"pending"`); or a recent reading would have priced the item and it was not listed (`"no price after a recent scan"`); or a source failed to answer (`"a price source failed to answer"`): nothing the player could update. On WoW Forever also an old Oribos Exchange price after such a reading (`"..., not listed in a recent scan"`): `GetPrice` still returns that price |

Some prices for a piece of gear cover any of its versions, not this one ("of the Wolf", or this
item level): Auctionator's when `IsAuctionDataExactByItemLink` says it never saw this version,
Mastercraft's (one price per item ID) and BootyBayBroker's item figure. Such a price never wins
for being first, however fresh: a fresh price for this version does, and without one the highest
of all the prices is used. The state is that of the price used, so an old highest price
still asks for an update.

Age comes only from functions read in the installed addons' source on 2026-12-13, each behind
`rawget`, a type check and `pcall`. A missing function, an error or a non-number is "no age", and
no age means fresh:

| Source | Age read | Notes |
|---|---|---|
| Auctionator | `Auctionator.API.v1.GetAuctionAgeByItemLink(callerID, itemLink)`, or `GetAuctionAgeByItemID(callerID, itemID)` when that gives no age | Days since the item was last seen in a scan. For gear never scanned in this version, the price by link is the base item's and the age by link is nil, so the age by item ID is read. Both nil (no day in its price history) reads as fresh. Same file on Retail and WoW Forever |
| Oribos Exchange | `age` field of `OEMarketInfo(itemLink, {})`, in seconds | Age of the whole bundled data set. On WoW Forever the item's `days` field (days since this auction house last had it, when the data was compiled; 251 means over 250) is added when the price is the `market` one, since the data keeps the last price of an item no longer listed. Not added: 252 (sold by vendors), and for the `region` price, whose own age the addon does not tell: it can come from other auction houses' old prices and still reads as fresh (a few dozen items per US or EU house, thousands in KR and TW). Retail does not read `days`. Same file on both clients; read in version 1.5.20261222, the first with Forever data. That data sets `copperPrecision`, so prices are exact copper (Retail's are whole silver), and is chosen by region, ruleset and faction |
| TSM | none | `TSM_API` is read for `GetCustomPriceValue` and `ToItemString` only, with `rawget`, since the table raises an error for a name it does not have; TSM is not installed on either client here, so no age function could be checked. Always fresh |
| OneForAll | `t` of the saved scan | One time for the whole scan of that auction house |
| Mastercraft | `t` of the item's saved entry | When its own scan last saw the item listed. An entry marked `gone` is old whatever its `t` |
| BootyBayBroker | third answer of `BootyBayBrokerAPI.GetItemPrice(item)`, in seconds | nil where it does not know the age, which reads as fresh |

### Saved scans read on WoW Forever

OneForAll and Mastercraft have no public price function (their source was read on 2026-12-13), so
their saved variables are read: read-only, `rawget` and a type check at every level, by key only
(no walk over their tables). An entry for the item in another shape is `"failed"`; any other shape is no price. Neither is asked on Retail, where
neither global exists.

| Source | Counts as installed | Price |
|---|---|---|
| OneForAll | `OneForAllDB.ahScan` is a table | `OneForAllDB.ahScan[key].var[variantKey]`, else `.fixed[itemID]`. Bind on Equip gear only; its `fav` lists are not prices. The scan's time is `.t` |
| Mastercraft | `MastercraftDB.pricesUnitFixed == true` and `MastercraftDB.prices` is a table | `MastercraftDB.prices[key].items[itemID].p` (copper per unit) when the entry has a numeric `t`. An entry marked `gone` (none listed at its last reading; any value but nil and false, as Mastercraft reads it) still gives its last price as a last-known value, and that price is always old: any fresh price from another source beats it, and alone it gets the update note. Its per-variant `versions` and its `priceBasis` average are not read, nor are `lastScan` and `auctionatorAt` |

Keys are rebuilt as each addon builds them, and tested against keys and links from real saved data:

- OneForAll (`realmKey()` in its `AHScan.lua`): `GetNormalizedRealmName()`, or `GetRealmName()`
  when that gives nil, then `"?"` when the result is empty, `-`, `UnitFactionGroup("player")` or
  `"?"`. On WoW Forever the saved keys seen are `"?-Alliance"` and `"?-Horde"`.
- OneForAll variant key (`AS.Variant`): the item string with enchant, gems, unique ID, level and
  spec blanked, cut after the bonus IDs, for example `item:15223::::::::::::1:12729`.
- Mastercraft (`ns.ServerFaction()`): its `ServerOf(GetRealmName())`, `-`, the faction.
  `ServerOf` turns `CAMWOW US1 Realm 7 PvE` into `us-normal` (numbered realms of one region and
  ruleset share an auction house); the pattern and its two tables are copied in
  [MarketEngine.lua](../MarketEngine.lua). When `GetRealmName()` gives an empty name Mastercraft
  guesses the server from its own records; JustJunk does not, and reads no price then.

Neither offers a public price function (`OneForAll_API` exists, without one). Should one appear,
reading it is better than reading saved data.

### BootyBayBroker

Read through its public table only, as its own `API.md` (in the addon's folder, read on
2026-12-13, `VERSION` 1) documents it. The global `BootyBayBrokerAPI` is looked up with `rawget`
each time it is needed, since BootyBayBroker may load after JustJunk or not be installed; the table
hands out its calls through a metatable, so the calls themselves are read by plain indexing under
`pcall`, and called with a dot. Four names are read and nothing else:

| Read | Use |
|---|---|
| `VERSION` | The source exists only while this is `1` and `GetItemPrice` is a function |
| `GetItemPrice(item)` | `copper, source, ageSeconds`, or a single nil. Asked with the item link. Where that answers nil and the link names one version of a piece of gear (a random suffix or bonus IDs), asked again with the item ID: that is the item's own figure across its versions, not this version's price, and the "why" text and `/jj inspect pricing` say so (`the item's own figure, not this version's`). `source` is `"delivered"` or `"scan"` |
| `PricesReady()` | While false the source has no answer: it is not asked and gives no price. An item no other source prices is then `"pending"` (kept 5 seconds): nothing is sold for want of its price, and no item is `"missing"`. While the call raises an error or answers no boolean the source is loading for the same 120 seconds, then `"failed"`. A version without this call (one with `GetItemPrice` and `VERSION` alone) is taken as ready |
| `RegisterForPriceUpdate("JustJunk", callback)` | Registered once, in `MarketEngine.Initialize` or when the source is first found. The callback clears JustJunk's price cache and repaints the bag markers (`BagMarkers.UpdateAll`). BootyBayBroker calls it at most once a frame and never in combat. Without it (an older version, or a refused registration) a cached price still runs out after 30 seconds, and a "pending" or "no price" answer after 5 |

JustJunk never reads BootyBayBroker's saved variables or its addon object, and calls nothing that
writes to it or switches one of its features on (its item lock, `IsPlayerLocked`, is not read
either). Its `API.md` states that the player's own display switches do not reach these calls, so
hiding BootyBayBroker's tooltips and panels in its settings does not affect what JustJunk reads.
Not checked in game.

### Scan recency

A missing price is reported only while no installed source has a reading from the last
`OLD_PRICE_DAYS` days that would have priced the item had it been listed. After such a reading the
item simply was not listed. A reading at an unknown time never counts as recent (unknown still
asks). The same rule serves the tooltip note and the merchant chat count.

| Source | Counts as a recent reading |
|---|---|
| Auctionator | At least 3 (`REFERENCE_ITEMS_FOR_SCAN`) of the five reference commodities (`REFERENCE_ITEM_IDS`, named in the BootyBayBroker row) have a price above zero from `Auctionator.API.v1.GetAuctionPriceByItemID(callerID, itemID)` whose age from `GetAuctionAgeByItemID(callerID, itemID)` is a number no greater than 7. Counts for every item. Auctionator keeps no scan time to ask for, so its prices tell: either of its whole-market scans (the default summary scan or the replicate scan) prices each of the five that is listed, while a single search prices one, which is why one fresh price is not enough. A price of unknown age, an age without a price, a missing function or a failing call counts for nothing. The answer is kept for 5 seconds. `RegisterForDBUpdate(callerID, callback)` (registered once under `pcall`, in `MarketEngine.Initialize` or when recency is first asked; same file on both clients) calls back with no arguments after a search as well as after a scan, and the callback only clears JustJunk's price caches |
| OneForAll | `t` of the saved scan in the last 7 days, for weapons and armor only (`C_Item.GetItemInfoInstant`: an equip location and item class Weapon or Armor). Its scan keeps Bind on Equip gear, so it says nothing about other items. An item whose kind the game cannot tell is not gear |
| Mastercraft | Never. Its `lastScan` is the time of a scan of the items on its own list |
| BootyBayBroker | `PricesReady()` and a `"delivered"` figure no older than 7 days for one of Linen Cloth, Strange Dust, Copper Ore, Light Leather, Peacebloom (item IDs 2589, 10940, 2770, 2318, 2447, asked in that order by item ID; the first two are the ones Mastercraft tests for in its `ns.HasPrices`). A delivered reading covers the whole market, so it counts for every item. The answer is kept for 5 seconds |
| Oribos Exchange | WoW Forever: `OEMarketInfo(itemID, {}).age` no greater than 7 days for one of the five reference commodities, asked in order. Its data covers every item listed in the region, so it counts for every item. Retail: never |
| TSM | Never: no scan time to read |

Nothing is saved for this rule: every answer is read from the price addons when asked. The five
reference items are classic trade goods. JustJunk has no item table to check them against on
either client, so the Auctionator rule counts those it has a price for and needs three fresh ones
however many are priced.

Limits where the note shows though updating would not help (it asks once too often):

- TSM and Mastercraft (and Oribos Exchange on Retail) never count as a recent reading. With only those installed,
  an item nobody lists keeps its note.
- Auctionator: a whole-market scan at which fewer than three of the five reference commodities were
  listed does not count. Nor does a price it holds without a day in its price history (the age is
  then nil).
- BootyBayBroker: where its own scan figure leads for all five reference items, no delivered figure
  is seen and its reading does not count.
- OneForAll next to another source: gear whose kind the game cannot tell yet
  (`GetItemInfoInstant` gives nothing) is not taken for gear, so its recent scan does not settle it.

Limits where the note stays away though updating could help (it asks too rarely):

- Auctionator: three of the reference commodities searched for one by one within 7 days read as a
  whole-market scan, though none ran.
- Auctionator and BootyBayBroker: the reading is dated by commodities and then counted for every
  item. JustJunk cannot tell whether that reading reached the item itself.
- OneForAll: a recent scan settles every weapon and armor piece. Whether its scan would have kept
  that piece is not checked.
- OneForAll as the only source: an item whose kind the game cannot tell yet is not taken for gear
  and gets no note.
- While a source has not read its prices yet, no item gets the note.
- A reading up to 7 days old settles an item that was listed after it.

`JustJunk.ItemEngine.GetStaleAuctionValue(priceSource, itemData)` narrows this to decisions that
rested on a price: it returns `"missing"` or `"old"` only when the decision's price source is
`"no_data"` or a pricing source, which only `CheckAuctionValue` reports and never for a bound item.
Soulbound items, greys, manual overrides and keeps decided before the price check return nil, as
do a missing price after a recent reading and a decision made while a source was still reading
its prices (price source `"pending"`). The
tooltip note ([TOOLTIP_STYLE.md](TOOLTIP_STYLE.md#words)) and the merchant chat line
(`report.staleValueCount`, counted per item sold like `soldCount`, printed once per visit after the
sale summary in [Core.lua](../Core.lua)) read it. Neither changes a decision. `/jj inspect pricing
<item>` prints the state as `AH value:`. Not checked in game.

### JustFix's Scan for all (WoW Forever)

JustFix's `sharedScan` fix runs the scans of Auctionator, Mastercraft and OneForAll in turn at the
auction house (its "Scan for all" button, `/justfix scan`). JustJunk starts nothing there and reads
only two things, in [Core.lua](../Core.lua): `SlashCmdList.JUSTFIX` is a function, and
`JustFixDB.fixes.sharedScan` is not `false` (JustFix's documented switch table; unset means on).
Then the merchant chat line about missing or old AH values says to update them with Scan for all
instead of the generic advice. The new prices themselves arrive the usual way: Auctionator's
`RegisterForDBUpdate` callback, and for the saved scans of Mastercraft and OneForAll, which announce
nothing, `AUCTION_HOUSE_CLOSED` (after an `AUCTION_HOUSE_SHOW`) clears the price caches and repaints
the bag markers ([MarketEngine.lua](../MarketEngine.lua)). Not checked in game.

## Consumed: scoring-change events

`ItemEngine` registers these through `EventRegistry:RegisterCallback` and repaints bag markers
(`JustJunk.BagMarkers.UpdateAll()`) on any of them:

- `"JustGear.GearScoringChanged"` (both clients; reason `"scorer"` when the player picks another scorer)
- `"JustQuest.GearScoringChanged"` (WoW Forever; older JustQuest installs)
- `"JustPawn.ScoresChanged"` (both clients; JustPawn fires it when its item-level setting
  changes Pawn's scores)

The scorer answers nothing during combat and fires no event when combat ends, so `ItemEngine`
also repaints on `PLAYER_REGEN_ENABLED` while `GetGearScoring()` returns a scorer.

## Consumed: JustGear's tooltip line

`JustGearVerdict` in [ItemControls.lua](../ItemControls.lua) calls
`_G.JustGear.API.TooltipVerdict(itemLink, GameTooltip)` under `pcall` (both clients) for bag-item
tooltips whose decision came from a gear rule, never in combat. It returns `shown, kind`:

| Result | JustJunk's line |
|---|---|
| `shown == true` with `kind == "no_upgrade"` | Sale: bare `Vendor`. Gear keep: no reason |
| `shown == true` with another kind, or `kind == "upgrade"` (Pawn's own line shows the gain) | Sale keeps its reason (the gain line contradicts it). Gear keep: no reason |
| `nil` (JustGear can't say yet: item data loading) | Sale keeps its reason. Gear keep: no reason |
| `false` with any other kind; JustGear absent, older than `TooltipVerdict`, or erroring | JustJunk's own reason |

A gear keep without a reason is a bare `Keep` beside the prices, and no line when they are off.

Only the tooltip line uses it; sell and keep decisions never do. See
[TOOLTIP_STYLE.md](TOOLTIP_STYLE.md#when-there-is-a-line).

## Consumed: Pawn (Retail)

`PawnSaysNotAnUpgrade` in [ItemEngine.lua](../ItemEngine.lua) reads Pawn's own globals
(`PawnIsInitialized`, `PawnGetItemData`, `PawnIsItemAnUpgrade`, `PawnGetVisibleScaleCount`)
through `rawget` and `pcall`, behind the `merchant.usePawnUpgradeCheck` setting (off by default; an unset value reads as off). Any missing
function or failed call means "no opinion" and the item is kept.

`PawnIsItemAnUpgrade` returning no upgrade table sells only where Pawn compared the item.
`PawnDeclinedToJudge` mirrors the cases where it did not, and those are kept:

- `PawnOptions.UpgradeTracking` is on (Pawn compares against its remembered best, not what is worn).
- A scale that `PawnIsScaleVisible` shows has `DoNotShow1HUpgrades` (one-hand and off-hand items)
  or `DoNotShow2HUpgrades` (two-handers) set. `PawnCommon.Scales` or `PawnIsScaleVisible` being
  unreadable counts as declined for weapons.
- A one-hander while the worn main weapon is two-handed, or the reverse, or any weapon next to a
  worn artifact. Not when `_G.JustPawn.HandednessCase` is a function: JustPawn then makes Pawn
  answer the handedness switch, so its silence is a verdict.
- `PawnGetItemData` has no data yet for a piece worn in the item's slot (Pawn stops before
  comparing).

## Consumed: item lists from the combat helper

`AskSpellDB` in [ItemEngine.lua](../ItemEngine.lua) reads the `JustAC-SpellDB` LibStub library, for
consumables the helper would offer: `GetPrecombatBuffCategory(itemID)`,
`GetPrecombatBuffItems("food")`, `GetPrecombatBuffCategories()`, `GetBestOwnedBuff(category)`,
`GetBestRecoveryItem(kind)` and `GetBestHealingItem()`. Without the library or a function there is no
recommendation. When one of them raises an error or answers something else, consumables are kept (`"combat helper
failed"`) and other items are judged as usual.

## Consumed: QuestieDB

`GetQuestieDB` in [ItemEngine.lua](../ItemEngine.lua) asks `GetLibQuestieDB(4, addonName)`, the
documented way in; an older QuestieDB without it is read through `LibQuestieDB.RequireContract(4)`.
Read: `Quest.Get(questID, field)` for `objectives`, `requiredSourceItems` and `sourceItemId`, and
`Item.Get(itemID, "itemDrops")`. When any of it fails or the contract is refused, the item names in
the game's own quest log still protect quest items.

## Consumed: Baganator's junk plugins

[BagMarkers.lua](../BagMarkers.lua) marks the game's own bags itself. For Baganator it registers the
junk plugin `justjunk`, and Baganator draws its own junk coin (the glow and dim styles do not apply
there; its option to grey out junk is the nearest thing). Read in Baganator's code, not seen in game:

- `RegisterJunkPlugin(label, id, callback)`: `callback(bagID, slotID, itemID, itemLink)` answers from
  `ItemEngine.ShouldSellBagSlot(bag, slot, true)`. `false` outside carried bags and while Bag Markers,
  Merchant Automation or JustJunk is off. `true` for the `anywhere` argument: Baganator's sort
  asks again after each move, with no limit, until nothing is left to move. An answer that changed while
  the item is locked, or in a bag excluded from Sell Junk, would move it back and forth for as long as
  the bags are open. So a junk item in an excluded bag has a coin there, though it is not sold, and every stack of the
  food kept for a hunter's pet goes without one, though only one is kept.
- Baganator selects a newly registered plugin by itself (`AutoSet` in its `API/Main.lua`) whenever the
  saved choice is not a registered plugin. That is so for a choice that registers later (some do at
  `PLAYER_LOGIN`), hence the registration one frame after `PLAYER_LOGIN`. It is also so for its default,
  "poor quality", and for the choice of an addon since removed: then Baganator does switch to JustJunk,
  and its API has no way to register without that. A player who chose "poor quality" on purpose is
  switched once too, and a later choice sticks. JustJunk registers only once its marks are on, so that
  a switch never leaves grey items without a coin at that moment.
- An addon can wrap `RegisterJunkPlugin` and mark items of its own list before JustJunk is asked, so
  a coin there is not always JustJunk's verdict.
- An answer is kept until `RequestItemButtonsRefresh`, and `nil` counts as `false`. One refresh is
  requested 0.2 seconds after the last bag, level, gear, equipment set, skill or bag flag event, setting
  change or `BagMarkers.UpdateAll`, only while `IsJunkPluginActive("justjunk")` and only if
  Baganator asked since the last request: otherwise that refresh is still waiting for its bags to open. A refund or
  group trade window that runs out fires no such event; the mark follows at the next one.
- Baganator's sort puts junk at the opposite end of the bags.
- Answers are not cached. 100 full slots take about 1.2 ms of Lua in the offline test environment, where
  game calls are stubs and cost next to nothing; a pass makes one trade-timer tooltip lookup per item.

## Consumed: bank frames of a replacement bag addon

[BankEngine.lua](../BankEngine.lua) anchors the Pull Junk button to Baganator's bank window, found by
its global frame names. Without them the button sits on the game's own bank frame.

## Exposed: prices (read by JustGear)

JustGear's `Services/ResaleValue.lua` reads these on `_G.JustJunk`; its own tests load JustJunk's
engine files from this checkout.

| Function | Contract |
|---|---|
| `MarketEngine.GetPrice(itemLink, preferredSource)` | Copper and the source ID, or 0 and why |
| `MarketEngine.GetValueState(itemLink, preferredSource)` | State and a "why" text; JustGear shows the text to the player when the state is `"old"` |
| `MarketEngine.GetAuctionProfit(auctionValue, vendorValue, saleCost)` | Copper gained over vendoring |
| `MarketEngine.GetSaleCost()` | Copper cost of one sale, from the player's Auction Logistics settings |
| `ConfigModule.Get("merchant", "preferredPricingSource")` | The source ID to pass as `preferredSource` |

## Exposed: loot handoff (read by JustLoot)

All live on `_G.JustJunk` ([Core.lua](../Core.lua), [ItemEngine.lua](../ItemEngine.lua)).
JustLoot checks `type(...) == "function"` before each call, so either addon works alone.

| Function | Contract |
|---|---|
| `JustJunk.OnLootStalled()` | JustLoot stopped auto-looting with items left (bags full or stuck). If loot is still open, JustJunk runs its Make Room check at once and may offer to replace junk. Without a bags-full error in the same frame, nothing is said when every item left fits on stacks already carried or in a free bag slot (`ItemEngine.HasRoomFor`: an ordinary bag, or a special bag or the reagent bag for what it holds). |
| `JustJunk.SetAutoLootActive(active)` | `true` while JustLoot is looting; Make Room waits until it is `false`. `LOOT_CLOSED` also clears it. |
| `JustJunk.ItemEngine.GetLootPriority(itemLink, lootCount, isQuestItem, questID)` | Returns `isQuest` (boolean: the flag, a positive `questID`, a quest-class item or quest binding) and `value` in copper: the higher of vendor price and market price, times `lootCount`. Market price is only looked up for non-grey items with no binding, bind on equip or bind on use. |

JustJunk also listens for the bags-full `UI_ERROR_MESSAGE` itself, and JustLoot closes a loot it
hid when that error stops it. Either frame may get the error first: a loot closed in the same
frame as the error (same `GetTime()`) schedules no check, so the no-loot Make Room prompt never
follows a loot that was just closed.

The offline handoff tests in `Tests/JunkDisposal.lua` load `..\JustLoot\JustLoot.lua`, so they
follow JustLoot's working tree; see [DEV_TOOLING.md](DEV_TOOLING.md#tests).
