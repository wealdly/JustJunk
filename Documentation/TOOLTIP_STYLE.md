# Tooltip style

How JustJunk's line looks and reads on item tooltips. The look lives in
[TooltipStyle.lua](../TooltipStyle.lua) (palette, fit rule, coins); which line shows, its words and
its prices in [ItemControls.lua](../ItemControls.lua). `Tests/JunkDisposal.lua` pins all of it.

## Anatomy

One line: the action, a short reason, then the numbers on the right.

    Auction                16c / 39s
    Vendor not worth AH     1s / 80c
    Keep buff food         20c / 2s

- **Action** first, capitalized, no colon. It says what to do with the item:

| Action | When |
|---|---|
| `Vendor` | JustJunk sells it at the next merchant |
| `Auction` | kept because auctioning beats vendoring after costs |
| `Disenchant` | kept for an enchanter to break down |
| `Open` | unopened, may hold loot |
| `Keep` | every other keep |

- **Reason**: two or three words in gray, then at most the note `rescan AH` after a comma
  (in brackets after a bare action: `Auction (rescan AH)`). Left out
  when the prices beside it already show why (`Auction`). No addon name: the action word is enough to
  tell the line from the game's own. Action and reason fit in 36 characters
  (`TooltipStyle.Fit`): the reason always stays, the note only while it fits.
- **Never wrapped.** Sentences were tried and wrapped: beside the prices a narrow tooltip broke them
  into three lines. A long reason widens the tooltip instead, so keep reasons short.
- **Numbers**: `vendor / auction`, see [Prices](#prices).

## Palette

| Hex | Meaning |
|---|---|
| `#ffd159` | `Auction`, `Disenchant`, `Open`: the player has to do it |
| `#ffffff` | `Vendor`, which JustJunk does by itself, and the higher price |
| `#a1a1a8` | `Keep`, the reason, the lower price, the slash and the `?` |

One accent, only where there is something to do: a color per action would have to be learned, and
green, orange and purple already mean something nearby. `Vendor` was red, which in this game reads as
"can't use". Yellow prices were tried in a mockup: hard to read beside a gold coin. The yellow and the
soft gray are also OpenMap Plus's. The word carries the meaning too. Chat keeps its own colours.

## Prices

Setting `merchant.showAuctionValue` ("Auction Value in Tooltips"): on by default on WoW Forever, off
on Retail. On `GameTooltip` and `ItemRefTooltip` through `TooltipDataProcessor`, so for any item.

- Both prices cover what the game's Sell Price covers: the whole stack in a bag. The auction price
  is the one `MarketEngine.GetPrice` answers, before costs, times the same count (the game's price
  divided by the item's unit price; the bag slot's count when vendors don't buy it). The game leaves
  its line off some tooltips outside the bags, where the unit price fills in.
- A price alone is the vendor's: greys, items sold by vendors (Oribos Exchange's `days` 252, WoW Forever; Retail still keeps those for auction, so it shows the
  price), no
  auction price, or a binding line other than Binds when equipped or used. Lines after a
  `NestedBlock` are those of the item a recipe makes and are not read for binding.
- `- / 5s`: vendors don't buy it. `11s?`: `MarketEngine.IsPriceOld`, the price's own age.
- Coin icons, or the letters g, s, c in colour-blind mode, since the coins differ by colour alone.
  At most two units: copper shows below 10 silver, silver below 100 gold.
- Outside the bags, or with Item Decision Tooltips off, there is no action and the left text names
  the numbers: `Vendor / auction`, or `Vendor price`.
- It stands in for the game's Sell Price line: a `SellPrice` line pre-call keeps that one off and the
  item post-call adds ours. If ours can't be built, the post-call draws the game's line with the
  game's own `GameTooltip_OnTooltipAddMoney`. A price range (`maxPrice`) is left to the game and gets no numbers from us.
- With `merchant.hideOtherPriceLines` ("Hide Other Price Lines", on by default) it replaces Oribos
  Exchange's lines: a tooltip pre-call switches them off, from the first item tooltip on, with that
  addon's public `OETooltip(false)`, and back on with either setting and at `PLAYER_LOGOUT`. Lines the
  player switched off are left alone, and a call JustJunk did not make (`/oetooltip`) ends the
  replacing for the session. That switch also covers battle pets (Retail), which get no line here.
- The same goes for Caerdon Wardrobe's `Sell` and `Auction at` rows on bag items. It has no function for
  them, so its own switches (`CaerdonWardrobeConfig.Tooltip.ShowSellReason`, `ShowAuctionValue`) are
  set off and back; `PLAYER_LOGOUT` comes before saved settings are written. A switch the player turns
  on again stays on; one they switch off while it is hidden can't be told from ours and comes back.
  Its rows for the player's own item rules (`ShowItemRule`) stay, as does
  `ShowPrices`, which is off unless the player asked for it. Not checked in game.
- Oribos Exchange saves the switch at logout, per character. It loads after JustJunk, so JustJunk's
  handler should run first. If another addon made it load earlier, it would save "off" and stay off
  until `/oetooltip on`. Not checked in game.

## When there is a line

With prices on, every item with a price or a decision gets the line, and every bag item its action.
Where the reason is not worth saying the action stands alone (`Keep`).

With prices off only bag items get a line, without numbers, and only when it is news. **No line then
means JustJunk won't sell it.**

- `Vendor` always shows, except for greys (the game already marks them).
- A keep shows only when its reason has words. None for an internal check (scoring failed, item level
  unknown, unsupported item class), or a keep the game's own tooltip already explains: legendary,
  key, bag, tabard, starts a quest, quest item, refundable, tradeable to group, equipment set.

Both ways:

- While Merchant Automation is off nothing sells by itself, so no `Vendor`.
- Gear: when JustGear's own line shows for the item (`JustGear.API.TooltipVerdict`, see
  [API.md](API.md#consumed-justgears-tooltip-line)), or Pawn's line shows a gain JustGear confirmed,
  a gear keep says no reason. A sale drops its reason only when JustGear's line reads `no upgrade`;
  against a gain or `your call` line it keeps it, since nothing else explains it. While JustGear
  can't say yet (item data loading) a gear keep says no reason.
- Combat: gear-rule decisions are dropped (gear scoring waits for combat to end).

## Words

The phrases are the tables at the top of [ItemControls.lua](../ItemControls.lua). To add one: two
or three words, in lower case, that read on from the action. Use
the same words for the same fact as JustGear. US spelling (armor, gray in prose). No em dashes.

- A bare `Auction` while the auction price is on the line. Without it the gain after costs follows:
  `Auction +12g 40s`, followed by `each` for consumables and trade
  goods, which are judged per item.
- The note `rescan AH` joins when the verdict rested on an auction value that is missing (a
  price source that prices this kind of item is installed, none has a price, and no reading of the
  last 7 days would have priced the item) or old (the source says the price is more than 7 days old,
  `MarketEngine.OLD_PRICE_DAYS`, or that the item was no longer listed); see
  [API.md](API.md#consumed-auction-prices-and-their-age). Never on soulbound items, greys, manual
  overrides or any verdict made without a price, never when no price source is installed or while one
  is still reading its prices, and never for a missing value after a recent scan: the item was not
  listed, and scanning again would not change it.
- `Keep prices loading`: a price source is installed and has not read its prices yet,
  and the item would otherwise sell for having no auction value.
- `Keep no price addon`: no installed source prices that kind of item, so nobody looked.

## Bank button and launcher

Pull Junk button: header `Pull Junk`, then `Move sell-worthy junk from your bank and warband bank
into your bags.` (`from your bank` on WoW Forever, which has no warband bank, and with Include Warband Bank off) in white, wrapped, then
`Drag to move.` in `#808080`. Minimap/broker launcher: `JustJunk`, then `At the bank: click to pull
junk into your bags.` in white, wrapped.

## Not yet checked in game

The whole line in its current form: its place among the game's, JustGear's and Pawn's lines, that
it stays on one line on a narrow tooltip, and that no Sell Price line is left. The `rescan AH` note and the merchant chat line that counts such sales. Coin icon size in both
clients and the letters in colour-blind mode. `#ffd159` next to JustGear's orange `your call` (`#ffaa00`): if they look alike, the fallback is a white action with `Vendor` and `Keep` gray.
On Retail, JustJunk's gear rule reads JustGear's verdict while JustGear is the scorer (see
[API.md](API.md#retail)), so its sale should no longer contradict JustGear's upgrade line; with Pawn
chosen in JustGear the item-level rule still decides.
