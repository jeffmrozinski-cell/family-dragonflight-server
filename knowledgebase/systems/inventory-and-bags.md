---
title: Inventory and Bag Handling
type: system
status: current
related:
  - Character Persistence
  - Inspect Character Bag Flags
tickets:
  - B0002
source_paths:
  - server/TrinityCore/src/server/game/Handlers/ItemHandler.cpp
  - server/TrinityCore/src/server/game/Entities/Player/Player.h
  - server/TrinityCore/src/server/game/Entities/Player/Player.cpp
---

# Inventory and Bag Handling

Server-side bag cleanup now:

- sorts backpack and ordinary equipped bags
- consolidates compatible stacks
- keeps specialty bags isolated
- honors bag priority categories
- supports bank and reagent-bank paths
- moves items through `Player::SwapItem`

## Priority flags

```text
2  = Equipment
4  = Consumables
8  = Trade Goods
16 = Junk
32 = Quest Items
```

Other flags include:

```text
1  = DisableAutoSort
64 = ExcludeJunkSell
```

These are bit flags, so multiple categories can accumulate.

Examples:

```text
30 = 2 + 4 + 8 + 16
58 = 2 + 8 + 16 + 32
```

## Sticky-category behavior

Sequence:

```text
Quest Items -> Junk -> Junk
```

can reveal Quest Items again because:

1. Quest turns `32` on.
2. Junk turns `16` on without clearing `32`.
3. Junk again removes only `16`.
4. Quest remains enabled.

## Bag mapping

Physical equipped bag slots are `30..33`.

Database columns are `bagSlotFlags1..4`.

Verified default visible order:

```text
Top visible bag      -> bagSlotFlags4
Second visible bag   -> bagSlotFlags3
Third visible bag    -> bagSlotFlags2
Bottom visible bag   -> bagSlotFlags1
```

## Backpack slots

```text
INVENTORY_SLOT_ITEM_START = 35
```

Backpack range:

```cpp
INVENTORY_SLOT_ITEM_START + GetInventorySlotCount()
```

`GetInventorySlotCount()` returns `NumBackpackSlots`.

## Classification

- weapon or armor -> Equipment
- consumable -> Consumables
- quest item -> Quest Items
- reagent, trade good, profession item, or crafting reagent -> Trade Goods
- poor-quality item -> Junk

## Verification

Use a clean baseline with one category per bag, then verify:

1. category routing
2. stack consolidation
3. no loss or duplication
4. logout/relog persistence
