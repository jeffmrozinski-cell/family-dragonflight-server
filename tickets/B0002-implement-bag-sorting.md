# B0002 - Implement bag sorting

## Type

Bug

## Summary

Implement server-side bag sorting for the backpack, bank, and reagent bank.

The Dragonflight client sends the expected sorting requests, but the current server handlers are intentional no-ops. Clicking the sort button therefore completes without moving any items.

## Observed Behavior

Clicking the bag-sort button does not rearrange items.

The client request reaches the server and is routed to the correct handler.

## Technical Findings

The following client opcodes are registered:

```text
CMSG_SORT_BAGS
CMSG_SORT_BANK_BAGS
CMSG_SORT_REAGENT_BANK_BAGS
```

They are routed to:

```text
WorldSession::HandleSortBags
WorldSession::HandleSortBankBags
WorldSession::HandleSortReagentBankBags
```

Each handler currently contains:

```cpp
// TODO: Implement sorting
// Placeholder to prevent completely locking out bags clientside
SendPacket(WorldPackets::Item::BagCleanupFinished().Write());
```

The defect is therefore confirmed as missing server implementation rather than a client configuration problem.

## Acceptance Criteria

### AC-01: Backpack sorting rearranges eligible items

Clicking the backpack sort button rearranges eligible items across the backpack and equipped bags.

The operation completes without item loss, duplication, or invalid slot placement.

### AC-02: Bank sorting rearranges eligible bank items

Clicking the bank sort button rearranges eligible items across the bank container and purchased bank-bag slots.

Items remain within valid bank storage.

### AC-03: Reagent-bank sorting rearranges eligible reagent items

Clicking the reagent-bank sort button rearranges eligible items in the reagent bank.

Non-reagent items are not moved into reagent-only storage.

### AC-04: Existing stackable items are consolidated safely

Compatible partial stacks are consolidated where allowed.

Stack limits, item identity, binding, modifiers, random properties, bonuses, and other stack-compatibility rules are respected.

No distinct items are incorrectly merged.

### AC-05: Bag-family and slot restrictions are respected

Specialty bags, reagent-only slots, profession-material restrictions, equipment restrictions, and other container rules remain enforced.

An item is never moved into a slot where normal inventory validation would reject it.

### AC-06: Locked or protected items are handled safely

Items that are locked, in trade, being mailed, being auctioned, or otherwise unavailable are not moved in a way that violates existing item-state rules.

The sort operation fails safely or skips ineligible items without corrupting inventory state.

### AC-07: Client sort preferences are honored

The implementation respects available player settings such as:

```text
SortBagsRightToLeft
InsertItemsLeftToRight
BackpackAutoSortDisabled
BankAutoSortDisabled
```

Where a setting does not apply to manual sorting, that behavior is documented and tested rather than guessed.

### AC-08: The completion packet is sent only after sorting finishes

`SMSG_BAG_CLEANUP_FINISHED` is sent after the server has completed or safely aborted the requested sort.

The client does not remain locked in a sorting state.

### AC-09: Inventory changes persist

The sorted arrangement remains correct after logout, server restart, and character reload.

### AC-10: Sorting works with partially filled and mixed inventories

Automated tests or documented validation cover:

- empty bags;
- a single item;
- partial stacks;
- full bags;
- specialty bags;
- mixed soulbound and unbound items;
- items with different qualities and item classes;
- insufficient free space;
- bank sorting;
- reagent-bank sorting.

### AC-11: Existing manual inventory movement is not regressed

Normal item pickup, split, swap, equip, deposit, withdrawal, vendoring, mailing, and trade behavior continue to work after the sorting implementation.

## Validation

1. Place an intentionally disordered set of items and partial stacks in the backpack and equipped bags.
2. Click the sort button.
3. Confirm stacks consolidate and items move into valid locations.
4. Logout and log back in; confirm the arrangement persists.
5. Repeat with full bags and confirm no loss or duplication.
6. Repeat at the bank.
7. Repeat with the reagent bank.
8. Verify specialty-bag restrictions.
9. Verify manual item moves still work.
10. Confirm the client receives the cleanup-finished response after processing.

## Investigation Breadcrumbs

Relevant source locations include:

- `src/server/game/Handlers/ItemHandler.cpp`
  - `WorldSession::HandleSortBags()`
  - `WorldSession::HandleSortBankBags()`
  - `WorldSession::HandleSortReagentBankBags()`
- `src/server/game/Server/Packets/ItemPackets.h`
  - `SortBags`
  - `SortBankBags`
  - `SortReagentBankBags`
  - `BagCleanupFinished`
- `src/server/game/Server/Protocol/Opcodes.cpp`
- `src/server/game/Entities/Object/Updates/UpdateFields.h`
  - bag-sort preference fields
