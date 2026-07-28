---
title: WowTest Control Plane
type: workflow
status: current
related:
  - Build Worldserver
  - Deploy Runtime Binaries
---

# WowTest Control Plane

Use the WowTest control plane only as a loopback-only health endpoint.

Verified behavior:

- Disabled by default.
- Requires `WowTest.Enable = 1` before it starts.
- Rejects an empty token when enabled.
- Accepts only loopback bind addresses.
- Validates the port in the range `1..65535`.
- Accepts `AllowedCharacterGuid = 0` for the current health-only flow.
- Accepts only `POST /wowtest/v1`.
- Requires `Content-Type: application/json`.
- Requires exact `Bearer <token>` authorization syntax.
- Caps request size.
- Rejects missing, wrong-type, and unknown JSON fields.
- Accepts only `schemaVersion = 1` and `operation = health`.
- Preserves `requestId` in responses.
- Returns structured error payloads.
- Does not log or echo the configured token in errors.

Implementation note:

- No player state is accessed for the current health-only path.
- Future stateful operations must dispatch onto the world thread.
- Character movement is not implemented yet.
- The external runner is not implemented yet.
