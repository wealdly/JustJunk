## [Unreleased]

- Fixed: with JustGear scoring gear on Retail, an item looted during combat could be marked as junk by item level and stay marked after the fight, even when JustGear rates it an upgrade. Gear is now kept while scoring waits for combat to end, and bag markers refresh when combat ends (Retail and WoW Forever).
- Fixed: when auto-loot ran into full bags on a loot with no window, a Make Room prompt to destroy junk could appear after the loot had already closed. It is now offered when you loot again, as intended.
- Make Room no longer prints "a general-purpose bag slot is already free" when looting merely stalled with bag space to spare. The line still appears after a real bags-full error.
- With Pawn's upgrade check on (Retail), gear near your item level is no longer sold in the cases where Pawn does not compare the item at all: a one-hand or off-hand item while you wield a two-hander (or the reverse), Pawn's upgrade tracking turned on, or a scale set to hide one-hand or two-hand upgrades. Those items are kept.
- The tooltip no longer says "your call" for gear an older gear scorer could not rate because you can't use it yet or have no hand free for it.
