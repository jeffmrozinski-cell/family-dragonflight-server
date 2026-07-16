---
title: Project Layout
type: architecture
status: current
related:
  - Build Worldserver
  - Deploy Runtime Binaries
tickets:
  - T0001
---

# Project Layout

Project root:

```text
C:\Users\jmroz\Projects\WoW Server Dragonflight
```

Do not use the former OneDrive path.

Key locations:

```text
server\TrinityCore          TrinityCore source
server\build-vs2022-local   current local CMake build
runtime\bin                 runnable server binaries/config
ops                          operational PowerShell scripts
tickets                      case histories and ACs
sql\local-patches           project-owned SQL changes
```

The runtime uses `bnetserver.exe` and `worldserver.exe`, not `authserver.exe`.

A successful build does not affect the running server until the binary is copied into `runtime\bin` and the server is restarted.
