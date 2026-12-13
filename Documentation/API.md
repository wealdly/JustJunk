# Cross-addon contracts

What JustJunk reads from other addons and what it exposes to them. Every entry was checked
against the code on 2026-12-11; none of it has been exercised in game by an agent. Verify the
named function before relying on a detail here, and update this page when a contract changes.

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
| No scorer (neither addon loaded, or not version 1) | Keeps non-grey gear, except armor whose proficiency is not known yet (sellable as "armor you can't wear yet"); `/jj status` shows "Gear scoring: unavailable" |
| `EvaluateItem` errors, or returns a non-table | Keeps; debug line under the `Item` category |
| `status == "upgrade"` | Keeps (reason mentions `requirementsNotMet` when set) |
| `status == "not_upgrade"` and `isUpgrade == false` | Sellable as a confirmed non-upgrade |
| `reason` is `"off-role primary stats not evaluated"`, `"no hand free for this off-hand item"` or `"off-hand requires a different main hand"` (`SCORER_FALLBACK_REASONS`) | Falls back to the item-level margin; sellable only when that says below margin |
| Any other result (for example `status == "unknown"`, which includes combat) | Keeps |

The first two fallback reasons are exact strings JustGear returns from `Services/GearScoring.lua`;
the third is the off-hand case as an older JustQuest scorer worded it. If JustGear rewords them,
JustJunk silently stops using the item-level fallback for those items (they are kept, never sold).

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

## Consumed: scoring-change events

`ItemEngine` registers these through `EventRegistry:RegisterCallback` and repaints bag markers
(`JustJunk.BagMarkers.UpdateAll()`) on any of them:

- `"JustGear.GearScoringChanged"` (both clients; JustGear fires it from `Services/ClassWeights.lua`)
- `"JustQuest.GearScoringChanged"` (WoW Forever; older JustQuest installs)
- `"JustPawn.ScoresChanged"` (both clients; JustPawn fires it when its item-level setting
  changes Pawn's scores)

The scorer answers nothing during combat and fires no event when combat ends, so `ItemEngine`
also repaints on `PLAYER_REGEN_ENABLED` while `GetGearScoring()` returns a scorer.

JustGear does not fire `"JustGear.GearScoringChanged"` when a WoW Forever Pawn scale is picked,
so markers refresh on the next bag update after that. Nor does it fire one when the Retail Gear
Scoring choice changes between JustGear and Pawn; the same applies.

## Consumed: JustGear's tooltip line

`JustGearVerdict` in [ItemControls.lua](../ItemControls.lua) calls
`_G.JustGear.API.TooltipVerdict(itemLink, GameTooltip)` under `pcall` (both clients) for bag-item
tooltips whose decision came from a gear rule, never in combat. It returns `shown, kind`:

| Result | JustJunk's line |
|---|---|
| `shown == true` with `kind == "no_upgrade"` | Sale: bare `sell`. Gear keep: no line |
| `shown == true` with another kind, or `kind == "upgrade"` (Pawn's own line shows the gain) | Sale keeps its reason (the gain line contradicts it). Gear keep: no line |
| `nil` (JustGear can't say yet: item data loading) | Sale keeps its reason. Gear keep: no line |
| `false` with any other kind; JustGear absent, older than `TooltipVerdict`, or erroring | JustJunk's own reason |

Only the tooltip line uses it; sell and keep decisions never do. See
[TOOLTIP_STYLE.md](TOOLTIP_STYLE.md#when-there-is-a-line).

## Consumed: Pawn (Retail)

`PawnSaysNotAnUpgrade` in [ItemEngine.lua](../ItemEngine.lua) reads Pawn's own globals
(`PawnIsInitialized`, `PawnGetItemData`, `PawnIsItemAnUpgrade`, `PawnGetVisibleScaleCount`)
through `rawget` and `pcall`, behind the `merchant.usePawnUpgradeCheck` setting. Any missing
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

## Exposed: loot handoff (read by JustLoot)

All live on `_G.JustJunk` ([Core.lua](../Core.lua), [ItemEngine.lua](../ItemEngine.lua)).
JustLoot checks `type(...) == "function"` before each call, so either addon works alone.

| Function | Contract |
|---|---|
| `JustJunk.OnLootStalled()` | JustLoot stopped auto-looting with items left (bags full or stuck). If loot is still open, JustJunk runs its Make Room check at once and may offer to replace junk. Without a bags-full error in the same frame, a free general bag slot ends the check with no chat line. |
| `JustJunk.SetAutoLootActive(active)` | `true` while JustLoot is looting; Make Room and the proactive cleanup prompt wait until it is `false`. `LOOT_CLOSED` also clears it. |
| `JustJunk.ItemEngine.GetLootPriority(itemLink, lootCount, isQuestItem, questID)` | Returns `isQuest` (boolean: the flag, a positive `questID`, a quest-class item or quest binding) and `value` in copper: the higher of vendor price and market price, times `lootCount`. Market price is only looked up for non-grey items with no binding, bind on equip or bind on use. |

JustJunk also listens for the bags-full `UI_ERROR_MESSAGE` itself, and JustLoot closes a loot it
hid when that error stops it. Either frame may get the error first: a loot closed in the same
frame as the error (same `GetTime()`) schedules no check, so the no-loot Make Room prompt never
follows a loot that was just closed.

The offline handoff tests in `Tests/JunkDisposal.lua` load `..\JustLoot\JustLoot.lua`, so they
follow JustLoot's working tree; see [DEV_TOOLING.md](DEV_TOOLING.md#tests).
