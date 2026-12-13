# Tooltip style

How JustJunk's line looks and reads on a bag item's tooltip. The look lives in
[TooltipStyle.lua](../TooltipStyle.lua) (tag, palette, fit rule); which line shows, and its words,
in [ItemControls.lua](../ItemControls.lua). `Tests/JunkDisposal.lua` pins both. JustGear keeps its
own copy of the same style (its `Documentation/TOOLTIP_STYLE.md`); the two are copied, not shared,
because JustJunk runs without JustGear. Not yet checked in game: see the end of this page.

## Anatomy

`JustJunk sell (low AH value)`, `JustJunk keep (Tailoring material)`.

- **Tag**: `JustJunk` in `#00ccff`, no colon, one space after it. Pawn's lines read `Scale:`.
- **Verdict** first, in lower case: `sell` or `keep`. One reason at most, in brackets, 2-4 words.
- At most one line per item, no icon, no spacer, no auction value. Added with
  `AddLine(..., true)` so a long profession name wraps instead of widening the tooltip. The text
  after the tag aims for 40 characters (`TooltipStyle.Fit`): the first qualifier always stays, a
  later one only while the text still fits, and wrapping catches the rest.

## Palette

| Hex | Meaning |
|---|---|
| `#ff6666` | `sell`: JustJunk will sell it |
| `#ffffff` | `keep`, with a reason worth saying |

The word carries the meaning too. Chat keeps its own colours.

## When there is a line

A line answers one question: will JustJunk sell this? **No line means JustJunk won't sell it.**

- `sell` always shows, except for greys (the game already marks them).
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

Sell: `no AH value`, `low AH value`, `already known`, `marked to sell`, `can't use`,
`can't use yet`, `no upgrade`, `wrong armor type`, `low item level`; a soulbound sale is a bare
`sell`.

Keep: `unknown value`, `worth auctioning`, `above sell quality`, `<category> selling off`
(`junk selling off` for greys), `not learned`, `marked to keep`, `collectible`, `housing`,
`crafting material`, `<Profession> material`, `<Profession> tool`, `for your class`,
`decipherable`, `soulbound consumable`, `buff food`, `buff item`, `healing item`, `recovery food`,
`recovery drink`, `bandage`, `to disenchant`, `disenchant for skill`, `fishing gear`,
`class reagent`, `essential item`, `currency`, `for your alts`. Gear keeps with no JustGear line:
`upgrade`, `upgrade, once usable`, `your call` (the scorer can't value an effect),
`near your item level` (Retail).

One word for one fact, shared with JustGear: `no upgrade`, `your call`, `once usable`. US spelling
(armor, gray in prose). No em dashes.

## Bank button and launcher

Pull Junk button: header `Pull Junk`, then `Move sell-worthy junk from your bank and warband bank
into your bags.` (WoW Forever: `from your bank`, it has no warband bank) in white, wrapped, then
`Drag to move.` in `#808080`. Minimap/broker launcher: `JustJunk`, then `At the bank: click to pull
junk into your bags.` in white, wrapped.

## Not yet checked in game

`#ff6666` next to the game's red requirement text, the cyan tag next to Pawn's pastel-blue scale
names, the order of JustJunk's line against JustGear's and Pawn's, and a colour-blind simulation.
On Retail, JustJunk's gear rule reads JustGear's verdict while JustGear is the scorer (see
[API.md](API.md#retail)), so its sale should no longer contradict JustGear's upgrade line; with Pawn
chosen in JustGear the item-level rule still decides.
