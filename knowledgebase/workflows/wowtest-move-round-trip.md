---
title: WowTest Move Round Trip
type: workflow
status: current
related:
  - WowTest Control Plane
---

# WowTest Move Round Trip

Use the local runner at tools/testing/Invoke-WowTestMoveRoundTrip.ps1 to validate same-map live movement for the allowlisted character.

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
