# Character Position SQL Harness (Issue #3 Vertical Slice)

This harness runs a lifecycle test for offline character relocation using `mysql.exe`.

It is intentionally isolated from Flow, login diagnostics, startup scripts, RA, SOAP, and TrinityCore C++ changes.

## Safety constraints

- Requires `worldserver` process to be stopped before any DB write.
- Reads Character DB connection settings from a configured `worldserver.conf` path.
- Never prints DB credentials.
- Resolves exactly one target character.
- Requires `online = 0`.
- Rejects fixtures if unsupported state is detected:
  - on transport (`transguid != 0`)
  - active taxi (`taxi_path` not empty)
  - in instance (`instance_id != 0`)
- Modifies only:
  - `map`
  - `position_x`
  - `position_y`
  - `position_z`
  - `orientation`
- Does not mutate zone, instance_id, cinematic, taxi, transport, health, xp, pet-battle state, or other fields.

## Files

- Script: `tools/testing/Invoke-CharacterPositionTest.ps1`
- Example config template: `tools/testing/harness.config.example.json`
- Local ignored config path: `tools/testing/harness.config.local.json`
- Result artifacts: `tools/testing/results/`
- Recovery artifacts (retained only if restoration fails): `tools/testing/recovery/`

## Configuration

The script expects a local JSON config file (ignored by git) with these fields:

```json
{
  "testName": "issue-3-character-position-lifecycle",
  "worldserverConfPath": "runtime/bin/worldserver.conf",
  "mysqlPath": "mysql.exe",
  "testCharacter": {
    "name": "CHANGE_ME_CHARACTER_NAME"
  },
  "destination": {
    "map": 0,
    "position_x": -8949.95,
    "position_y": -132.493,
    "position_z": 83.5312,
    "orientation": 0.0
  },
  "epsilon": 0.001,
  "resultDirectory": "tools/testing/results",
  "recoveryDirectory": "tools/testing/recovery"
}
```

`testName` is optional and is written to the run artifact.
If omitted, the harness defaults it to `character-position-lifecycle`.

`testCharacter` must set exactly one identifier:

- `name` (string), or
- `guid` (integer)

## Execution

Preflight only (safe, no mutation):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/testing/Invoke-CharacterPositionTest.ps1 -ConfigPath tools/testing/harness.config.local.json -PreflightOnly
```

Full lifecycle test (mutation + destination verify + restore verify):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/testing/Invoke-CharacterPositionTest.ps1 -ConfigPath tools/testing/harness.config.local.json
```

## Verification behavior

Destination verification requires:

- exact map match
- position (`x/y/z`) within configured `epsilon`
- orientation within `epsilon` using wraparound-aware comparison across `0` and `2pi`

The same verification rules are used for restoration verification.

## Failure categories and exit codes

- `configuration-precondition-failure` => exit `10`
- `database-infrastructure-failure` => exit `20`
- `destination-assertion-failure` => exit `30`
- `restoration-failure` => exit `40`
- `unexpected-failure` => exit `50`
- `success` => exit `0`

Any failed run returns nonzero.

## Artifact and recovery behavior

- Every run attempts to write a result JSON artifact to `resultDirectory`.
- If artifact writing fails, the harness reports artifact-write failure in the run outcome.
- Recovery snapshot artifact stores only modified fields (`map`, `position_*`, `orientation`) and character identity.
- If restoration succeeds, snapshot recovery artifact is removed.
- If restoration fails, snapshot recovery artifact is retained for manual recovery.
- Result artifacts include structured phase outcomes:
  - `preflight`
  - `snapshot`
  - `mutation`
  - `destinationVerification`
  - `restoration`

## Running twice consecutively

To prove idempotent lifecycle behavior:

1. Run preflight-only once and ensure success.
2. Run full lifecycle test once and ensure `success`.
3. Run full lifecycle test a second time with the same config and ensure `success` again.

Because the harness restores exact captured field values after mutation, the second full run should execute against the original state.

## Validated behavior

- Preflight-only succeeded against the real local fixture.
- One full lifecycle run succeeded with all five phases successful.
- A second consecutive full lifecycle run also succeeded.
- Restoration was verified.
- No recovery artifact remained after successful runs.
