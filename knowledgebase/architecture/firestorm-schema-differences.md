---
title: Firestorm Schema Differences
type: architecture
status: current
related:
  - Grant GM Access
tickets:
  - B0002
---

# Firestorm Schema Differences

Do not assume stock TrinityCore schema examples match this project.

Verified `auth.account_access` columns:

```text
AccountID
SecurityLevel
RealmID
Comment
```

Examples using `id` and `gmlevel` will fail here.

Before writing SQL against an unfamiliar table:

```sql
SHOW CREATE TABLE schema_name.table_name;
```
