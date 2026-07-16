---
title: Bag Sorting Does Not Honor Categories
type: diagnostic
status: current
related:
  - Inventory and Bag Handling
  - Inspect Character Bag Flags
tickets:
  - B0002
---

# Bag Sorting Does Not Honor Categories

Possible symptoms:

- armor remains in the backpack
- quest items enter an Equipment bag
- everything enters one bag
- changing the visible category appears ineffective
- selecting one category, another, then toggling the second reveals the first

Diagnostic order:

1. log out and inspect persisted flags
2. check for accumulated bits
3. verify visible-order mapping
4. verify item classification
5. verify destination-slot alignment
6. verify movement and persistence

Keep these layers separate:

- stale DB state
- accumulated category bits
- reversed UI order
- classification
- destination alignment
