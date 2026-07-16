---
title: Start and Stop Servers
type: workflow
status: current
---

# Start and Stop Servers

Stop script:

```text
ops\00-stop-all.ps1
```

Start script:

```text
ops\01-start-servers.ps1
```

Expected processes:

- `bnetserver`
- `worldserver`

Both should run from:

```text
C:\Users\jmroz\Projects\WoW Server Dragonflight\runtime\bin
```

The start script can launch duplicates if old processes remain, so stop both first.
