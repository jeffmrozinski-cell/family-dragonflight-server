---
title: Inspect Character Bag Flags
type: diagnostic
status: current
related:
  - Inventory and Bag Handling
  - Character Persistence
tickets:
  - B0002
---

# Inspect Character Bag Flags

Log the character out to character selection first.

Query:

```sql
SELECT
    guid,
    name,
    bagSlotFlags1,
    bagSlotFlags2,
    bagSlotFlags3,
    bagSlotFlags4,
    bagSlotFlags5
FROM characters
WHERE name = 'Dad';
```

Flag reference:

```text
2  = Equipment
4  = Consumables
8  = Trade Goods
16 = Junk
32 = Quest Items
```

Combined values mean multiple categories are active.

Verified visible mapping:

```text
Top visible bag      -> bagSlotFlags4
Second visible bag   -> bagSlotFlags3
Third visible bag    -> bagSlotFlags2
Bottom visible bag   -> bagSlotFlags1
```
