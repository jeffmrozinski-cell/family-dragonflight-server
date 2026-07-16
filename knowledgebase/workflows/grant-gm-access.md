---
title: Grant GM Access
type: workflow
status: current
related:
  - Firestorm Schema Differences
tickets:
  - B0002
---

# Grant GM Access

Use the Firestorm schema:

```sql
INSERT INTO auth.account_access
    (AccountID, SecurityLevel, RealmID, Comment)
VALUES
    (1, 3, -1, 'Dad local admin'),
    (1, 3,  1, 'Dad local admin - Trinity realm')
ON DUPLICATE KEY UPDATE
    SecurityLevel = 3,
    Comment = VALUES(Comment);
```

After changing access:

1. fully exit the WoW client
2. relaunch
3. log in again

Test:

```text
.additem 21841 4
```

This adds four Netherweave Bags.

`.gm on` controls GM state/visibility; it does not grant permission.
