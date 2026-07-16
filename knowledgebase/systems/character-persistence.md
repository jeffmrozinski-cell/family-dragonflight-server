---
title: Character Persistence
type: system
status: current
related:
  - Inventory and Bag Handling
  - Inspect Character Bag Flags
tickets:
  - B0002
---

# Character Persistence

Character state is held in memory while the character is logged in.

Queries against `characters.characters` may show stale values until the character is saved.

Reliable diagnostic sequence:

1. change the setting in game
2. log out to character selection
3. query the database
4. log back in if needed

A full server restart is not required.

Bag settings persist in fields such as:

```text
bagSlotFlags1
bagSlotFlags2
bagSlotFlags3
bagSlotFlags4
bagSlotFlags5
```
