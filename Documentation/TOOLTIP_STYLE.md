# Tooltip style

How JustJunk's line looks and reads on a bag item's tooltip. The look lives in
[TooltipStyle.lua](../TooltipStyle.lua) (tag, palette, fit rule); which line shows, and its words,
in [ItemControls.lua](../ItemControls.lua). `Tests/JunkDisposal.lua` pins both. JustGear keeps its
own copy of the same style (its `Documentation/TOOLTIP_STYLE.md`); the two are copied, not shared,
because JustJunk runs without JustGear. Not yet checked in game: see the end of this page.

## Anatomy

`JustJunk sell (low AH value)`, `JustJunk keep (Tailoring material)`.

- **Tag**: `JustJunk` in `#00ccff`, no colon, one space after it. Pawn's lines read `Scale:`.
- **Verdict** first, in lower case: `sell` or `keep`. One reason at most, in brackets, 2-4 words,
  then at most the one note `update AH values` (see [Words](#words)) in the same brackets.
- At most one line per item, no spacer. The only icons are the coins in an auction gain
  (`AH +12 40`, see [Words](#words)); no other auction value is shown. Added with
  `AddLine(..., true)` so a long profession name wraps instead of widening the tooltip. The text
  after the tag aims for 40 characters (`TooltipStyle.Fit`): the first qualifier always stays, a
  later one only while the text still fits, and wrapping catches the rest.

## Palette

| Hex | Meaning |
|---|---|
| `#ff6666` | `sell`: JustJunk will sell it |
| `#ffffff` | `keep`, with a reason worth saying |

The word carries the meaning too. Chat keeps its own colours. The `update AH values` note has no
colour of its own: it takes its verdict's colour, since JustJunk's palette has no attention colour
(JustGear's `your call` colour is not copied here).

## When there is a line

A line answers one question: will JustJunk sell this? **No line means JustJunk won't sell it.**

- `sell` always shows, except for greys (the game already marks them) and while Merchant Automation is off
  (nothing sells by itself).
- `keep` shows only when the reason is news. No line for a bare keep, an internal check (scoring
  failed, item level unknown, unsupported item class), or a keep the game's own tooltip already
  explains: legendary, key, bag, tabard, starts a quest, quest item, refundable, tradeable to group,
  equipment set.
- Gear: when JustGear's own line shows for the item (`JustGear.API.TooltipVerdict`, see
  [API.md](API.md#consumed-justgears-tooltip-line)), or Pawn's line shows a gain JustGear confirmed,
  a gear keep shows nothing. A sale shows a bare `sell` only when JustGear's line reads
  `no upgrade`; against a gain or `your call` line the sale keeps its reason, since nothing else
  explains it. While JustGear can't say yet (item data loading) a gear keep shows nothing.
- Combat: gear-rule lines are dropped (gear scoring waits for combat to end). Value, setting and
  protection lines stay.

## Words

Sell: `no AH value`, `low AH value`, `too few for a slot`, `already known`, `marked to sell`, `outgrown`, `can't use`,
`can't use yet`, `no upgrade`, `wrong armor type`, `low item level`; a soulbound sale is a bare
`sell`, except an outgrown consumable's.

Keep: `unknown value`, `AH value loading`, `no price source`, `couldn't check` (another addon or JustJunk itself failed), `AH +12 40` with the game's gold and silver coin icons after the numbers (what auctioning gains over vendoring after costs, followed by `each` for consumables and trade goods, which are judged per item; copper is dropped once there is silver, silver from 100 gold up; an icon counts as one character for the 40-character rule; in colour-blind mode the letters g, s, c replace the icons, since the coins differ by colour alone; `worth auctioning` only if the amount is unreadable), `above sell quality`, `<category> selling off`
(`junk selling off` for greys), `not learned`, `open it first`, `no AH scan yet`, `marked to keep`, `collectible`, `housing`,
`crafting material`, `<Profession> material`, `<Profession> tool`, `for your class`, `pet food`, `poison ingredient`,
`decipherable`, `soulbound consumable`, `buff food`, `buff item`, `healing item`, `recovery food`,
`recovery drink`, `bandage`, `best you have`, `to disenchant`, `disenchant for skill`, `fishing gear`,
`class reagent`, `essential item`, `currency`, `for your alts`. Gear keeps with no JustGear line:
`upgrade`, `upgrade, once usable`, `your call` (the scorer can't value an effect),
`near your item level` (Retail), `<Role> gear` (another role ticked in JustGear, `Tank gear`).

Note: `update AH values`, after the reason, when the verdict rested on an auction value that is
missing (a price source that prices this kind of item is installed, none has a price, and no
reading of the last 7 days would have priced the item) or old (the source says the price is more than 7 days old,
`MarketEngine.OLD_PRICE_DAYS`, or that the item was no longer listed); see
[API.md](API.md#consumed-auction-prices-and-their-age). It only joins a line that already shows:
`sell (no AH value, update AH values)`, `keep (unknown value, update AH values)`. Never on
soulbound items, greys, manual overrides or any verdict made without a price, never when no
price source is installed, never while a price source is still reading its prices, and never for
a missing value after a recent scan: the item was not
listed, the line stays `sell (no AH value)` or `keep (unknown value)`, and scanning again would
not change it. Where reason and note together pass 40 characters
(`wrong armor type`) the note stays and the reason goes, `keep (update AH values)`: the note is the
part the player can act on. The words name no price addon.

`AH value loading` is a keep of its own: a price source is installed and has not read its prices
yet, and the item would otherwise sell for having no AH value. It is kept until the answer is in,
then decided as usual. The note never joins it: `keep (AH value loading)`, 23 characters.

`no price source` is the keep for a consumable or trade good with no price when no installed
price source prices that kind of item (none installed or loaded, or only one that prices gear):
nobody looked, so it is not sold as `no AH value`. The note never joins it, since there is nothing
to update: `keep (no price source)`. Not checked in game.

One word for one fact, shared with JustGear: `no upgrade`, `your call`, `once usable`. US spelling
(armor, gray in prose). No em dashes.

## Bank button and launcher

Pull Junk button: header `Pull Junk`, then `Move sell-worthy junk from your bank and warband bank
into your bags.` (`from your bank` on WoW Forever, which has no warband bank, and with Include Warband Bank off) in white, wrapped, then
`Drag to move.` in `#808080`. Minimap/broker launcher: `JustJunk`, then `At the bank: click to pull
junk into your bags.` in white, wrapped.

## Not yet checked in game

The `update AH values` note, the merchant chat line that counts such sales and the
`AH value loading` keep. The coin icons in an auction gain: their size and height against the text
(checked against the UI source of both clients only) and the g, s, c letters that replace them in
colour-blind mode. `#ff6666` next to
the game's red requirement text, the cyan tag next to Pawn's pastel-blue scale
names, the order of JustJunk's line against JustGear's and Pawn's, and a colour-blind simulation.
On Retail, JustJunk's gear rule reads JustGear's verdict while JustGear is the scorer (see
[API.md](API.md#retail)), so its sale should no longer contradict JustGear's upgrade line; with Pawn
chosen in JustGear the item-level rule still decides.
