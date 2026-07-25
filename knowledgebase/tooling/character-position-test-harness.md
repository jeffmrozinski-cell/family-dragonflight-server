# Character Position Test Harness

## Purpose

Use this harness when a test needs to modify a character’s saved position, verify the change, and restore the original position afterward.

The current harness proves the test lifecycle:

1. Validate the test environment.
2. Capture the relevant starting state.
3. Apply a controlled state change.
4. Verify the expected state.
5. Restore the original state.
6. Verify restoration.
7. Produce a structured result and process exit code.

The current implementation operates directly on the character database. It does not launch the worldserver, automate the game client, simulate player input, or verify live gameplay behavior.

## Use this tooling when

Use the character position harness when:

* testing offline character position or orientation state;
* proving that setup and cleanup can run repeatedly;
* developing another test that needs the same snapshot, mutation, verification, and restoration lifecycle;
* verifying that a test leaves the configured character in its original saved location;
* diagnosing failures in the position fixture or harness lifecycle.

Do not use it as evidence that:

* an in-game teleport works;
* the worldserver processes movement correctly;
* the client displays the expected location;
* map loading, phasing, terrain, transports, or instances work;
* live gameplay behavior is correct.

Those claims require a live-server or client-aware test mechanism.

## Current entry points

Harness:

```text
tools/testing/Invoke-CharacterPositionTest.ps1
```

Focused automated tests:

```text
tools/testing/Invoke-CharacterPositionTest.Tests.ps1
```

Tracked configuration example:

```text
tools/testing/harness.config.example.json
```

Local configuration:

```text
tools/testing/harness.config.local.json
```

Operational documentation:

```text
tools/testing/README.md
```

Generated result artifacts:

```text
tools/testing/results/
```

Temporary recovery artifacts:

```text
tools/testing/recovery/
```

The local configuration, result artifacts, and recovery artifacts are ignored by Git.

## Safety model

The current harness requires:

* the `worldserver` process to be stopped;
* exactly one configured character to exist;
* the character to be offline;
* the character not to be on a transport;
* the character not to have an active taxi path;
* the character not to be in an instance;
* `mysql.exe` to be available;
* a readable local `worldserver.conf`.

The harness reads character-database connection information from the configured `worldserver.conf`. It places the credentials in a temporary MySQL defaults file whose Windows permissions are restricted to the current user before credentials are written. The temporary file is deleted during cleanup.

Do not print, commit, or copy database credentials into documentation, test configuration, logs, or result artifacts.

## State currently controlled

The harness snapshots, modifies, verifies, and restores only:

```text
map
position_x
position_y
position_z
orientation
```

It does not modify:

* zone;
* instance state;
* transport state;
* taxi state;
* cinematic state;
* health or power;
* death state;
* character experience;
* quests or missions;
* inventory;
* auras;
* pet data;
* pet-battle state.

Do not expand the state fixture speculatively.

Each test must own the setup and restoration of every state value it intentionally changes. Add another field only when a concrete test requires that field and can safely verify its restoration.

## Configuration

Create the local configuration by copying the tracked example:

```powershell
Copy-Item `
  .\tools\testing\harness.config.example.json `
  .\tools\testing\harness.config.local.json
```

Configure exactly one character identifier:

```json
"testCharacter": {
  "guid": 123
}
```

or:

```json
"testCharacter": {
  "name": "CharacterName"
}
```

Prefer the numeric GUID for a durable test fixture. A character name can change and the client may display a realm suffix that is not stored as part of the database name.

Configure a known-safe destination:

```json
"destination": {
  "map": 0,
  "position_x": -8949.95,
  "position_y": -132.493,
  "position_z": 83.5312,
  "orientation": 0.0
}
```

Prefer a destination:

* on the same ordinary world map as the character;
* outside an instance;
* away from transports;
* known to contain valid terrain;
* sufficiently different from the starting position to prove mutation.

`testName` is optional. When omitted, it defaults to:

```text
character-position-lifecycle
```

## Running preflight

Run preflight before a full test:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File .\tools\testing\Invoke-CharacterPositionTest.ps1 `
  -ConfigPath .\tools\testing\harness.config.local.json `
  -PreflightOnly

$LASTEXITCODE
```

Preflight performs environment, configuration, database, and character-fixture validation without modifying character position.

Expected successful result:

```text
Category: success
Success: True
```

Expected exit code:

```text
0
```

Do not proceed to a full run when preflight fails.

## Running the full lifecycle test

Run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass `
  -File .\tools\testing\Invoke-CharacterPositionTest.ps1 `
  -ConfigPath .\tools\testing\harness.config.local.json

$LASTEXITCODE
```

A full run performs these phases:

### Preflight

Validates configuration, server state, database access, and the character fixture.

### Snapshot

Writes a recovery snapshot containing the character identity and the five controlled position fields.

The snapshot is written before mutation is attempted.

### Mutation

Updates the five controlled database fields to the configured destination.

An attempted mutation is treated as potentially successful even if `mysql.exe` returns an error. This protects against ambiguous failures where the database accepted the update but the client process reported failure afterward.

### Destination verification

Reads the character row back and verifies:

* exact map equality;
* X, Y, and Z within the configured epsilon;
* orientation within epsilon using circular angle comparison across zero and two pi.

### Restoration

Writes the captured values back and reads them again.

Restoration is attempted whenever mutation was attempted, including when mutation or destination verification reports failure.

### Result reporting

Writes a JSON result artifact and returns a process exit code.

## Interpreting results

The result artifact reports these phases separately:

```text
preflight
snapshot
mutation
destinationVerification
restoration
```

A successful full run should report `success` for all five phases.

Failure categories and exit codes:

```text
0  success
10 configuration-precondition-failure
20 database-infrastructure-failure
30 destination-assertion-failure
40 restoration-failure
50 unexpected-failure
```

A restoration failure takes precedence over the original test failure because the configured character may require manual recovery.

## Recovery behavior

The recovery snapshot exists to protect the state altered by the current run.

It is deleted only after:

* restoration has been verified; or
* the harness conclusively knows that mutation was never attempted.

If restoration fails, the recovery artifact is retained under:

```text
tools/testing/recovery/
```

Do not delete a retained recovery artifact until the character state has been inspected and repaired.

The recovery file contains the exact original values needed for manual restoration.

## Repeatability validation

A new or modified lifecycle test should be run twice consecutively.

Required sequence:

1. Run preflight and obtain exit code `0`.
2. Run the full lifecycle test and obtain exit code `0`.
3. Confirm all phases succeeded.
4. Confirm no recovery artifact remains.
5. Run the full lifecycle test again with the same configuration.
6. Confirm the second run also succeeds.

Two consecutive successful runs demonstrate that the test restores the state needed by its next execution.

## Automated harness tests

Run the focused Pester suite:

```powershell
Invoke-Pester `
  -Path .\tools\testing\Invoke-CharacterPositionTest.Tests.ps1 `
  -EnableExit
```

The automated tests use mocked database operations for lifecycle and failure-path coverage. They must not perform a live character mutation.

Current coverage includes:

* coordinate epsilon comparison;
* orientation wraparound;
* safe preflight-only behavior;
* finite numeric configuration validation;
* default test naming;
* result-artifact reporting;
* restoration-failure precedence;
* ambiguous mutation outcomes;
* recovery snapshot deletion timing;
* temporary defaults-file cleanup;
* Windows ACL protection;
* artifact-write failures.

## Extending the harness

Before adding a test, identify:

1. The behavior being tested.
2. Whether it requires the worldserver.
3. Whether it requires the game client.
4. The state the test will intentionally modify.
5. How that state will be captured.
6. How the action will be triggered.
7. What evidence will prove success.
8. How every modified value will be restored.
9. How restoration will be verified.
10. What failure artifacts must be retained.

Do not assume the SQL-only offline mechanism is suitable for every test.

Examples:

* Offline position persistence may use this harness directly.
* Character experience tests may add a narrowly scoped experience fixture.
* Pet-battle tests will likely require the worldserver, server-side commands or hooks, logs or events, total experience preservation, and pet-battle state cleanup.
* Visual behavior still requires a human or client-aware verification path.

Prefer extending shared lifecycle mechanics only after multiple tests demonstrate the same requirement. Avoid building a universal character snapshot or generalized gameplay framework in advance.

## Guidance for AI agents

When a task involves testing or repeated stateful verification:

1. Read this document.
2. Read `tools/testing/README.md`.
3. Inspect the current harness and focused tests.
4. Determine whether the existing offline position fixture applies.
5. State what new behavior and state require support before modifying code.
6. Preserve every field the test changes.
7. Keep local identifiers, credentials, results, and recovery artifacts out of Git.
8. Add focused non-mutating tests for lifecycle and failure handling.
9. Run preflight before live mutation.
10. Run the completed test twice to prove repeatability.

Do not broaden the harness merely because another state might be useful later. Add state support when an actual test needs it.
