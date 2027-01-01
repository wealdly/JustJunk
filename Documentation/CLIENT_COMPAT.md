# Client compatibility: Retail and WoW Forever in one addon

One branch, one release, both clients. Most of JustJunk is shared; what differs is
default thresholds and a short list of client behaviours.

## Rules

1. **One client predicate.** `JustJunk.IS_FOREVER`, set once in `Config_Data.lua` from
   `WOW_PROJECT_CAMELOT` (only defined by the Forever client). Nothing else tests the client.
2. **Gate where everything routes through.** Prefer one guard at the function every caller reaches.
3. **Retail behaviour stays as it is unless a change is meant for both.** Universal changes are
   deliberate and listed below; client-specific changes are gated.
4. **Every test runs as both clients.** `python tools/run_lua_tests.py` runs `Tests/*.lua` under Lua
   5.1 once as Retail and once as Forever (`NewEnvironment()` takes its default client from the
   `forever` argument; tests that loop over both clients pin it explicitly).

## Current client differences

| Where | Forever behaviour |
|---|---|
| `Config_Data.lua` defaults | Lower keep-above thresholds; per sale for gear and recipes, per item for consumables and trade goods, on both clients. |
| `ForeverReagents.lua` | Every Forever recipe by profession (skill range, product, reagents), the ordinary food and drink, and the First Aid skill of bandages, so materials are kept before a profession window was opened, and beside a reading of part of it. Generated: [DEV_TOOLING.md](DEV_TOOLING.md#forever-recipe-reagents). Retail relies on the window and the material types, and Leveling Mode there also on `craftProducts`, what the window says each reagent is made into. |
| `ItemEngine.lua` `LeanBags` | The Lean Bags setting exists on Forever only: it needs the shipped skill ranges and food list. A side material is counted with `C_Item.GetItemCount` including the bank; whether a recipe's ingredients are all there, without it. Unverified in game. |
| `ItemEngine.IsSpareBag` | A soulbound bag no bigger than any worn bag it could replace is sold. Forever's reagent slot also takes soul and profession bags, so those are compared with it too; Retail's takes only reagent bags. Neither bank has slots for bags. |
| `ClassSupplies.lua` | Forever only. Pet food: one stack for a hunter's pet, by the kinds `C_PetInfo.CanPetEatItem` says it eats. They are read while the pet is out and saved in `petDiet[guid]`, since a pet is away while its owner rides. Item levels within 5, 10 and 14 of the pet's feed it well, less and little: the original game's rule. Tame Beast comes at 10, so nothing is kept before that. Poisons: a rogue's vials and Fadeleaf stay while the bags hold everything for a poison of the rogue's level; Poisons is a skill line, not a profession, so the profession rules never see it. All unverified in game. |
| `ItemControls.lua` auction value line | On by default on Forever, off on Retail (`merchant.showAuctionValue`). |
| `Config_UI.lua` | Shows the Forever threshold controls and hides the Retail-only ones, including Include Warband Bank (Forever has no warband bank). `BankEngine.lua` skips the warband tabs there too, since its bank window has code for them. |
| `Config_Core.lua`, `ItemEngine.lua` | Forever-specific item checks and gear-scoring events. |
| `ItemEngine.lua` `CORE_PROFESSIONS` | First Aid (129) keeps cloth before it is learned. Retail removed First Aid (its profession book reads only Cooking, Fishing and Archaeology as secondary), so Retail has Cooking alone. |
| `ItemEngine.lua` `IsHeldForTrade` | A drop with a group trade timer is held only while someone else in the group may use it, by the proficiency masks. Retail holds it for the whole window, since any character can collect its appearance. The vendor's confirmation is answered with `SellCursorItem()` once the item is on the cursor, as the game's own dialog does; unverified in game. |
| `MarketEngine.lua` | Oribos Exchange is filler: asked last except for random-bonus gear, its price aged by the item's last listing, its data counted as a recent reading; a scanned price far off both its medians is ignored; an item it marks as sold by vendors is not kept for its auction price. See [API.md](API.md#consumed-auction-prices-and-their-age). |

## Loot messages (both clients)

`LootAlert.lua` learns what you received from `CHAT_MSG_LOOT`. Checked against both clients' string
tables and UI source on 2026-12-30; nothing here was seen in game.

- `LOOT_ITEM_SELF` ("You receive loot"), `LOOT_ITEM_BONUS_ROLL_SELF` and their `_MULTIPLE` forms count.
  `LOOT_ITEM_PUSHED_SELF` ("You receive item") does not: it is taken to be purchases and quest rewards.
  In Italian and Korean both strings are the same text, so those clients alert for both.
- The event fires while the loot is being handed out (`SynchronousEvent`), so the handler only matches the
  text; prices are looked up 0.3 s after the last message.
- The text can be a secret value (Retail, some fights). It can't be read then, so there is no alert.
- Bind type alone misses gear that is warbound by its bonuses: `C_Item.IsItemBindToAccountUntilEquip(link)`
  and `IsItemBindToAccount(link)` are asked too.
- The alert grows upward from 190 below the top of the screen, because JustGear's gear pop-up hangs from 200.
