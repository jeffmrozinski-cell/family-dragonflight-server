---
title: Deploy Runtime Binaries
type: workflow
status: current
related:
  - Build Worldserver
  - Start and Stop Servers
tickets:
  - B0002
---

# Deploy Runtime Binaries

Target:

```text
runtime\bin\worldserver.exe
```

Safe sequence:

1. build successfully
2. locate the newest binary
3. stop `worldserver` and `bnetserver`
4. back up the current runtime binary
5. copy the new binary into `runtime\bin`
6. start the servers
7. verify exactly one process of each type
8. verify the runtime timestamp changed

Use descriptive backups such as:

```text
worldserver-before-B0002.exe
```
