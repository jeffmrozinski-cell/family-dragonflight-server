---
title: Build Worldserver
type: workflow
status: current
related:
  - Dependency Paths
  - Deploy Runtime Binaries
tickets:
  - B0002
---

# Build Worldserver

Use:

```text
server\build-vs2022-local
```

Do not reuse `server\build-vs2022`; it is bound to the old OneDrive path.

Generator:

```text
Visual Studio 17 2022
```

Architecture:

```text
x64
```

Important options:

```text
TOOLS=ON
SERVERS=ON
SCRIPTS=static
USE_COREPCH=ON
USE_SCRIPTPCH=ON
WITH_WARNINGS=OFF
WITH_COREDEBUG=OFF
```

Incremental build:

```powershell
cmake --build `
  "$env:USERPROFILE\Projects\WoW Server Dragonflight\server\build-vs2022-local" `
  --config RelWithDebInfo `
  --target worldserver `
  --parallel 4
```

Expected output:

```text
server\build-vs2022-local\bin\RelWithDebInfo\worldserver.exe
```
