---
title: WowTest Control Plane
type: workflow
status: current
related:
  - Build Worldserver
  - Deploy Runtime Binaries
---

# WowTest Control Plane

Use the WowTest control plane as a loopback-only authenticated endpoint for bounded health checks, authoritative character state reads, and same-map movement primitives.

Verified behavior:

- Disabled by default.
- Requires `WowTest.Enable = 1` before it starts.
- Rejects an empty token when enabled.
- Accepts only loopback bind addresses.
- Validates the port in the range `1..65535`.
- Requires a nonzero allowlisted character guid for live `character.get-state` validation.
- Accepts only `POST /wowtest/v1`.
- Requires `Content-Type: application/json`.
- Requires exact `Bearer <token>` authorization syntax.
- Caps request size.
- Rejects missing, wrong-type, and unknown JSON fields.
- Accepts `schemaVersion = 1`.
- Supports `operation = health`, `operation = character.get-state`, and `operation = character.move`.
- Preserves `requestId` in responses.
- Returns structured error payloads.
- Does not log or echo the configured token in errors.
- Valid authenticated `health` requests return a complete HTTP 200 response within the 5 second validation bound.
- Invalid authentication requests return HTTP 401 with `invalid-authentication` within the same bound.
- Malformed JSON requests return HTTP 400 with `malformed-json` within the same bound.
- Offline `character.get-state` requests return HTTP 404 with `character-session-unavailable`.
- Online `character.get-state` responses return only `result.character` and `result.state` for the allowlisted character.
- Successful `character.move` requests return only `result.character`, `result.destination`, and `result.accepted`.
- Verified live `character.get-state` payload shape:
  - `result.character.guid`
  - `result.character.name`
  - `result.state.map`
  - `result.state.instanceId`
  - `result.state.x`
  - `result.state.y`
  - `result.state.z`
  - `result.state.orientation`
- Verified live `character.move` payload shape:
  - `result.character.guid`
  - `result.character.name`
  - `result.destination.map`
  - `result.destination.x`
  - `result.destination.y`
  - `result.destination.z`
  - `result.destination.orientation`
  - `result.accepted`
- Repeated bounded `character.get-state` requests remain stable after manual movement and preserve request-id correlation.
- After manual logout, `character.get-state` returns `character-session-unavailable` again and `health` remains ready.
- Verified live same-map `character.move` requests completed within the 5 second validation bound and were verified by follow-up `character.get-state` polling.
- Verified live cross-map `character.move` requests return HTTP 422 with `unsupported-cross-map-move`.

Implementation note:

- The live transport defect was caused by WowTest accepted sockets not being routed into the `SocketMgr` network-thread pipeline.
- The fix is to start the accept loop with `AsyncAcceptWithCallback(...)` and route accepted sockets through `OnSocketOpen(...)`, so HTTP session reads and queued writes are serviced by the network thread.
- `character.get-state` accesses player state only through world-thread dispatch.
- `character.move` also executes only through world-thread dispatch and uses `Player::TeleportTo` for same-map movement.
- The control plane primitive reports only request acceptance; destination verification is runner-owned.
- Credential entry, realm selection, and character selection automation remain out of scope.
- Position movement and restoration are now implemented for same-map `character.move` round trips.
- Cross-map movement remains unsupported in v1.
- Generic external scenario composition remains deferred.

Move-round-trip verification:

- A local scenario runner now owns movement orchestration, destination verification, and restoration cleanup.
- Verified local config used a same-map relative offset, position tolerance `0.05`, orientation tolerance `0.01`, and a 5 second request timeout.
- Verified result artifacts record per-run phases for preflight, snapshot, execute, destination verification, restoration, and restoration verification.
- Verified ambiguous move transport failures are treated as potentially applied and still trigger restoration attempts in the runner failure model.
- Verified two consecutive round-trip runs succeeded without manual repair between runs.

Regression procedure:

- Start `bnetserver` and `worldserver` with WowTest enabled and a known allowlisted character guid.
- Confirm `worldserver` reached `Registered new handler for POST /wowtest/v1` and `ready...`.
- Run bounded probes against `http://127.0.0.1:8787/wowtest/v1` with explicit JSON content type, bearer auth, connect timeout, and total timeout.
- Validate:
  - `health` returns HTTP 200 within 5 seconds.
  - Invalid auth returns HTTP 401 with `invalid-authentication` within 5 seconds.
  - Malformed JSON returns HTTP 400 with `malformed-json` within 5 seconds.
  - Offline `character.get-state` returns HTTP 404 with `character-session-unavailable` within 5 seconds.
  - Online `character.get-state` returns authoritative map/instance/position/orientation for the allowlisted character within 5 seconds.
  - Same-map `character.move` returns HTTP 200 with `accepted = true`, then converges to the requested destination under bounded `character.get-state` polling.
  - Restoration through `character.move` returns the character to the captured original state under bounded `character.get-state` polling.
  - Cross-map `character.move` returns HTTP 422 with `unsupported-cross-map-move`.
- This transport regression is not currently covered by a narrow unit test because the failure boundary depends on live `AsyncAcceptor` to `SocketMgr` network-thread wiring and queued write servicing, not just protocol parsing.
