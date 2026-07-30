---
title: WowTest Move Round Trip
type: workflow
status: current
related:
  - WowTest Control Plane
---

# WowTest Move Round Trip

Use the local scenario command at tools/testing/wow-test.cmd (or tools/testing/wow-test.ps1) to run the versioned `character.move-round-trip` request. The legacy runner at tools/testing/Invoke-WowTestMoveRoundTrip.ps1 remains the movement execution core.

Verified behavior:

- The runner reads local ignored config from tools/testing/wowtest.config.local.json.
- The runner never writes the configured token into its JSON result artifact.
- The runner performs preflight with bounded `health` and `character.get-state` requests.
- The runner captures the exact original live state before requesting movement.
- The runner computes a nearby same-map destination from the captured state plus configured relative offsets.
- The runner normalizes orientation and compares orientation with wraparound-aware tolerance.
- The runner uses bounded `character.get-state` polling to verify both destination arrival and restoration.
- The runner always attempts restoration after a move request attempt, including ambiguous transport-failure cases.
- The runner reports primary and cleanup outcomes independently.
- Runtime convergence now detects existing process state for bnetserver, worldserver, and the canonical Firestorm client before mutation.
- Runtime policy now supports `server = ensure-ready|reuse-if-running|not-required`, `client = ensure-running|reuse-if-running|not-required`, and `cleanup = none|started-by-run|all-requested-processes`.
- Duplicate bnetserver/worldserver detection fails closed with structured errors.
- `ensure-ready` starts only missing server processes through ops/01-start-servers.ps1 and waits for bounded readiness.
- Client `ensure-running` launches the canonical Firestorm executable through ops/02-launch-client.ps1 and waits for bounded manual session convergence.
- Runtime ownership fields now separate reused, startedByRun, and stoppedByRun.
- Mutable runtime execution is serialized by a repository-specific named mutex; concurrent runs that miss the bounded acquisition window fail with `RUNTIME: runtime-lock-unavailable`.
- Active-run and wait-state metadata files are diagnostic only; status validates owner PID liveness before reporting active wait/running states.
- Launcher-to-child ownership handoff inference remains deferred and is intentionally out of scope for this increment.
- Verified local validation used position tolerance `0.05`, orientation tolerance `0.01`, and request timeout `5` seconds.
- Two consecutive live round-trip runs succeeded without manual repair between runs.
- In both runs, the second run began from the original restored state.
- Post-run `health` remained ready within the 5 second validation bound.

Current scope limits:

- Movement is position-only.
- The primitive and runner preserve the current map and instance context.
- Cross-map movement is unsupported in v1.
- Credential entry and character selection remain manual.
- Generic scenario composition remains deferred.
