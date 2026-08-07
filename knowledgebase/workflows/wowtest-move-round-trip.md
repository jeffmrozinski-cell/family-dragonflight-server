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
- Keyboard-local login preflight uses authoritative server-side `account_last_played_character` for the exact current subregion `(region, battlegroup, realmId)` tied to the configured target character realm.
- Keyboard-local preflight is fail-closed for missing, mismatched, or inconsistent current-subregion last-played state (`last-played-character-unavailable`, `last-played-character-mismatch`, `last-played-character-inconsistent`).
- Keyboard-local preflight supports multi-character game accounts by validating configured GUID and name against current-subregion authoritative last-played state instead of requiring exactly one character on the account.
- Client `lastCharacterIndex` is treated as diagnostic evidence only and is not an authoritative selector.
- Launcher-to-child ownership handoff inference remains deferred and is intentionally out of scope for this increment.
- Verified one-shot keyboard-local proof request `issue5-live-proof-1785547169094` completed with wrapper child exit code `0` and scenario status `PASS`.
- Verified keyboard-local one-shot submission counts for that proof were exactly `password=1`, `loginEnter=1`, `characterEnter=1`.
- Verified authoritative last-played gate passed for `GUID 8 / Test` under current-subregion enforcement in the keyboard-local preflight path.
- Verified authoritative online transition occurred during the proof run (`character-session` diagnostic state `online`).
- Verified move snapshot, execute, destination verification, restoration, restoration verification, and runtime teardown all completed successfully for the proof run.
- Verified ownership-aware cleanup for that proof run: client classified as started-by-run then stopped-by-run; `bnetserver` and `worldserver` classified as reused.
- Verified runtime and wait markers were cleared and runtime mutex was reacquirable after the proof run.
- Verified post-cleanup authoritative polling (90-second bound, 5-second interval) reached offline immediately for `GUID 8 / Test` with measured first-offline duration `0` seconds and final detail `character-session-unavailable`.
- The measured `0` second disappearance does not match the earlier approximately 60-second delayed-disappearance observation.
- Wrapper launch contract now requires explicit argument escaping and an explicit working directory; stderr status lines are captured as diagnostics while child exit code remains the success/failure authority.
- Pester suite test-mode hygiene now scopes `WOW_TEST_TEST_MODE=1` to bounded test execution blocks and restores the prior process-environment state (restore previous value when present, remove when previously absent).
- Foreground ownership verification failures now retain bounded diagnostics in runtime result artifacts, including owned/foreground PID and window-handle identity, focus call return values, elapsed timing, and optional window title/class when available.
- Foreground ownership enforcement remains fail-closed: foreground PID must equal owned client PID; mismatch still throws `RUNTIME: foreground verification failed for owned client window.`
- Foreground activation now verifies that the supplied owned window handle resolves to the exact owned client PID before attempting focus transfer.
- Foreground activation still tries the simple path first (`ShowWindowAsync`, `AppActivate`, `SetForegroundWindow`).
- If simple activation does not yield owned foreground PID, one bounded thread-input attachment fallback is attempted.
- Thread-input attachments are detached in `finally` in reverse order for every successful attach.
- Final foreground PID equality remains mandatory before keyboard input; no guard bypass or automatic login retry was introduced.
- Tracked orchestration now includes `Invoke-WowTestPetBattleStateProof`, which reuses the standard runtime lifecycle and issues exactly one `Get-PetBattleState` request after authoritative online confirmation.
- Pet-battle proof validation is fail-closed for `not-in-battle`: `battle.status` and `battle.round` must be absent properties (a present property, including explicit `null`, fails validation).
- `Get-PetBattleState` and `ConvertFrom-PetBattleStateResponse` now treat null, empty, or unparseable HTTP response bodies as bounded non-success diagnostics and never throw from body parsing paths.
- During proof-failure paths, same-run runtime marker transitions preserve `runInstanceId`, `ownedClientPid`, and `ownedClientPath` through runtime teardown so owned-client cleanup uses stable ownership evidence.
- When `client=ensure-running` launches an owned client process, the runtime active marker now persists `ownedClientPid`, canonical `ownedClientPath`, and run identity immediately after ownership verification and before keyboard-local submission.
- Runtime marker state updates preserve persisted owned-client identity fields across phase transitions so teardown and bounded recovery operate on identical ownership evidence.
- The bounded recovery command `recover-owned-client` now validates request identity, run identity, PID liveness, and exact path match before stopping a client PID; it returns `uncertain` and leaves markers untouched when ownership proof is incomplete.
- Verified local validation used position tolerance `0.05`, orientation tolerance `0.01`, and request timeout `5` seconds.
- Two consecutive live round-trip runs succeeded without manual repair between runs.
- In both runs, the second run began from the original restored state.
- Post-run `health` remained ready within the 5 second validation bound.

Current scope limits:

- Movement is position-only.
- The primitive and runner preserve the current map and instance context.
- Cross-map movement is unsupported in v1.
- Credential entry and character selection are manual unless explicit keyboard-local policy is selected and all keyboard-local preconditions pass.
- Generic scenario composition remains deferred.
- Script-level cleanup cannot run after forced termination of the entire PowerShell host process because the host no longer exists.
