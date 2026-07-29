---
title: Start and Stop Servers
type: workflow
status: current
---

# Start and Stop Servers

Stop script:

```text
ops\02-stop-servers.ps1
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

Default startup behavior:

- Launches `bnetserver.exe` and `worldserver.exe` directly with `Start-Process`.
- Does not launch `powershell.exe` or `pwsh.exe` wrappers by default.
- Uses idempotent process reuse:
	- if exactly one process exists, it is reused;
	- if more than one exists, startup fails closed.
- Returns/records actual server PIDs and whether each server was reused or started by the invocation.

Optional visible mode:

- Use `-Visible` on `ops\01-start-servers.ps1` for explicit interactive debugging consoles.

Stop behavior:

- `ops\02-stop-servers.ps1` targets only `bnetserver` and `worldserver`.
- Handles absent processes cleanly.
- Detects duplicates and reports the action taken.
- Verifies requested server processes exited.
