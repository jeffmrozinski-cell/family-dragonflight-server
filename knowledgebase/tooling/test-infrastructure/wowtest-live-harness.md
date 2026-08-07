# WowTest Live Harness

## Purpose

Use WowTest for bounded, repeatable gameplay experiments against a live local Dragonflight server and Firestorm client.

The harness can establish the configured character’s session without manual login, execute a scenario through the live control plane, verify the result authoritatively, restore the original state, and clean up only processes owned by the run.

The current implementation proves the platform with:

```text
character.move-round-trip
```

This is a general live experiment platform with one proven scenario. It is not yet a universal gameplay automation framework.

## Current proven lifecycle

A successful unattended run performs:

1. Acquire the WowTest runtime mutex.
2. Detect existing runtime processes and markers.
3. Start or reuse `bnetserver`.
4. Start or reuse `worldserver`.
5. Launch or reuse exactly one Firestorm client.
6. Validate unattended-login prerequisites.
7. Verify the remembered Battle.net account.
8. Resolve the deterministic game account.
9. Verify the authoritative current-subregion last-played character.
10. Submit the password exactly once.
11. Submit login Enter exactly once.
12. Submit character-selection Enter exactly once.
13. Verify the configured character is online through the control plane.
14. Snapshot scenario-owned state.
15. Execute the scenario.
16. Verify the destination or expected result.
17. Restore the original state.
18. Verify restoration.
19. Stop only processes owned by the run.
20. Clear runtime and wait markers.
21. Release the mutex.
22. Write a structured result artifact and process exit code.

## Current entry points

Primary harness:

```text
tools/testing/wow-test.ps1
```

Focused tests:

```text
tools/testing/wow-test.Tests.ps1
```

Tracked live-process wrapper:

```text
tools/testing/wow-test-live-wrapper.ps1
```

Tracked local configuration example:

```text
tools/testing/wowtest.keyboard.local.example.json
```

Ignored local configuration:

```text
tools/testing/wowtest.keyboard.local.json
```

Generated result artifacts:

```text
tools/testing/results/
```

Operational workflow notes:

```text
knowledgebase/workflows/wowtest-move-round-trip.md
```

Current read-only control-plane catalog:

- `health`
- `character.get-state`
- `pet-battle.get-state`
- `character.move`

`pet-battle.get-state` currently observes only the session-owned `WorldSession::PetBattleTestState` lifecycle confirmed in this repository. It is not yet a general production pet-battle manager or registry inspection surface.

## Proven live result

The unattended movement lifecycle was verified by:

```text
requestId: issue5-live-proof-1785547169094
```

Confirmed evidence:

- wrapper child exit code `0`;
- overall scenario status `PASS`;
- all phases reached terminal success states;
- authoritative current-subregion last-played gate matched GUID `8`, name `Test`;
- keyboard counts were exactly password `1`, login Enter `1`, character Enter `1`;
- the configured character became authoritatively online;
- snapshot, movement, destination verification, restoration, restoration verification, and runtime teardown succeeded;
- the client was started and stopped by the run;
- `bnetserver` and `worldserver` were reused and remained running;
- runtime and wait markers were cleared;
- the mutex was released;
- no configured password or database credential appeared in the artifact or captured streams.

## Runtime ownership

WowTest classifies process evidence as:

```text
reused
started-by-run
stopped-by-run
```

Result artifacts expose non-secret process evidence including:

- process role;
- process name;
- PID;
- PID availability status;
- ownership classification.

Cleanup must stop only processes owned by the current invocation.

A reused healthy server must not be stopped merely because the test finishes.

## Runtime mutex and duplicate-run protection

The runtime mutex serializes WowTest runtime execution.

It prevents:

- concurrent scenario runs;
- duplicate Firestorm clients;
- conflicting ownership claims;
- overlapping runtime-marker state;
- simultaneous mutation and restoration against the same fixture.

Do not bypass the mutex for convenience.

## Unattended keyboard login

The keyboard-local path is intended only for the local development and test environment.

It is disabled unless explicitly enabled in the ignored local configuration.

The local configuration identifies:

- expected remembered account;
- target character GUID;
- target character name;
- bounded timing values;
- whether automation is enabled;
- the local password.

The password must never appear in:

- tracked files;
- scenario JSON;
- process arguments;
- console output;
- wrapper output;
- active-run metadata;
- result artifacts;
- `out.txt`;
- Git history.

## Deterministic character selection

The client account may contain multiple characters.

WowTest does not rely on a single-character account and does not treat `lastCharacterIndex` as authoritative.

Before submitting credentials, WowTest verifies:

1. the remembered Battle.net account matches the configured expected account;
2. the game account can be mapped deterministically;
3. the target character belongs to the expected account and realm;
4. the server-side current-subregion last-played row exists uniquely;
5. its character GUID exactly matches the configured GUID;
6. its character name exactly matches the configured name.

The check is scoped to the exact current subregion used by the server’s existing `GetLastCharPlayed` contract.

WowTest does not:

- search other subregions as fallback;
- select the globally newest last-played row;
- infer character identity from client index alone;
- send keyboard input after a mismatch, missing row, or ambiguous row.

Stable precondition categories include:

```text
last-played-character-unavailable
last-played-character-mismatch
last-played-character-inconsistent
```

## Keyboard and window safety

The keyboard-local flow must establish ownership of exactly one client process and its window before sending input.

It fails closed when:

- more than one Firestorm client exists;
- the owned client PID cannot be established;
- the expected window cannot be identified;
- the foreground window does not belong to the owned client;
- password submission would occur more than once;
- login Enter would occur more than once;
- character Enter would occur more than once;
- an unexpected popup or screen condition is detected.

There are no automatic credential retries.

## Current scenario contract

### `character.move-round-trip`

The scenario:

1. verifies the target character session;
2. captures the original live position state;
3. issues a controlled movement operation through the WowTest control plane;
4. verifies the destination authoritatively;
5. restores the original position;
6. verifies restoration;
7. tears down according to runtime ownership.

The scenario must not report success if restoration cannot be verified.

## Phase model

Current result phases include:

```text
runtimeDetection
runtimePreparation
loginPreparation
credentialSubmission
characterEntrySubmission
sessionVerification
preflight
snapshot
execute
destinationVerification
restoration
restorationVerification
runtimeTeardown
```

Every phase must have a terminal state when the process exits.

A precondition failure must:

- mark the first failing phase as failed;
- leave untouched later phases consistently `not-started` or `skipped`;
- never leave phases marked `running`;
- still attempt independently required runtime teardown.

## Result artifacts

A result artifact records:

- request ID;
- scenario;
- overall status;
- primary outcome;
- cleanup outcome;
- phase states and timing;
- bounded diagnostics;
- keyboard submission counts;
- process ownership evidence;
- runtime teardown evidence.

Artifacts must not contain passwords, database credentials, secret-bearing command lines, unrestricted streams, or local configuration contents.

## Live wrapper contract

Use:

```text
tools/testing/wow-test-live-wrapper.ps1
```

for a durable native-process boundary.

The wrapper:

- launches the child through `Start-Process`;
- preserves arguments containing spaces through explicit quoting;
- uses an explicit repository working directory;
- redirects stdout and stderr independently;
- waits for the child process to exit;
- uses the actual child exit code;
- captures bounded stream diagnostics;
- searches for the exact result artifact by request ID even on failure;
- reports a clear error if the child exits without producing an artifact.

Do not invoke the live script through a fragile inline pipeline that treats ordinary stderr status lines as terminating PowerShell errors.

## Testing the test infrastructure

The Pester suite must not launch a real Firestorm client.

Current protections include:

- an injected runtime adapter seam;
- fake adapters in automated tests;
- `WOW_TEST_TEST_MODE=1`, which blocks real process launch before `Start-Process`;
- restoration of the environment variable after tests;
- Firestorm process-count checks before and after test execution.

The wrapper also has harmless real-child integration tests covering paths with spaces, stderr with success or failure, exact argument boundaries, artifact discovery, and missing-artifact behavior.

Mocks alone are not sufficient evidence for Windows native-process argument handling.

## Running automated tests

Run:

```powershell
Invoke-Pester `
  -Path .\tools\testing\wow-test.Tests.ps1 `
  -EnableExit
```

Before and after the suite, verify that the Firestorm process count is unchanged.

Automated tests do not replace a bounded live proof when a change affects real login, client ownership, session establishment, or gameplay behavior.

## Running a live scenario

Before launch, require:

- `WOW_TEST_TEST_MODE` absent;
- ignored keyboard-local configuration present and valid;
- exactly one healthy `bnetserver`;
- exactly one healthy `worldserver`;
- WowTest health ready;
- target character offline unless testing reuse;
- no unexpected client process;
- no stale runtime or wait marker;
- runtime mutex available;
- authoritative last-played target matches the configured character.

Run one bounded attempt. Do not automatically retry a failed login or movement experiment.

## Failure behavior

WowTest should fail before keyboard submission whenever possible.

Failure handling must preserve:

- the first concrete failure;
- independent cleanup outcome;
- terminal phase reporting;
- exact process ownership;
- bounded diagnostics;
- marker cleanup;
- mutex release;
- secret redaction.

A teardown or restoration failure must not be hidden by the original scenario failure.

## Known limitations

The current platform does not prove:

- visual rendering correctness;
- terrain appearance;
- animation correctness;
- UI text or layout;
- arbitrary mouse-driven interactions;
- every possible login-screen variation;
- generic gameplay scenario composition;
- pet-battle control-plane behavior.

Keyboard automation currently depends on a stable Firestorm login flow. Changes to that flow require a new bounded live validation.

## Extending WowTest

Before adding a scenario, define:

1. The live behavior being tested.
2. The exact control-plane operation or trigger.
3. The state the scenario will change.
4. The authoritative evidence for success.
5. The snapshot contract.
6. The restoration contract.
7. The restoration verification.
8. The process ownership policy.
9. The timeout and failure taxonomy.
10. The non-live automated tests.
11. The bounded live proof required.
12. The workflow document that will record confirmed findings.

Do not add generic state or commands speculatively.

Pet-battle testing should begin as narrow experiments such as spawning one known pet, verifying its state, starting one battle, inspecting one confirmed transition, and restoring every changed state value.

## Confirmed facts

- Firestorm uses one stable client process in the verified local flow.
- A cold launch remembers the login account.
- The password field receives focus without mouse input.
- Realm selection is automatic in the verified configuration.
- The server-provided current-subregion last-played character corresponds to the selected character in the verified local flow.
- Password, login Enter, and character Enter can each be submitted exactly once.
- `character.move-round-trip` can complete unattended and restore its state.
- A run-owned client can be stopped without stopping reused servers.
- PowerShell native-process paths containing spaces require explicit argument-boundary handling in the live wrapper.

## Questions not yet proven

- Which additional game behaviors can be driven without addon support?
- Which scenario states can be observed authoritatively through WowTest?
- Which pet-battle actions require new control-plane commands?
- Whether client-side visual state can be observed safely and deterministically.
- Which repeated scenario mechanics justify shared abstraction beyond the movement proof.

## Guidance for AI agents

When modifying WowTest:

1. Read `knowledgebase/tooling/test-infrastructure/testing-infrastructure.md`.
2. Read this document.
3. Read `knowledgebase/workflows/wowtest-move-round-trip.md`.
4. Inspect `wow-test.ps1`, its focused tests, and the live wrapper.
5. Preserve the mutex, ownership, phase, restoration, and redaction contracts.
6. Add focused non-live tests before live execution.
7. Verify automated tests cannot launch a real client.
8. Use one bounded live attempt with explicit stop conditions.
9. Record only verified findings in the workflow document.
10. Commit documentation with the exact source and tool changes that established the finding.

Do not expand WowTest into a universal framework before concrete experiments demonstrate the shared requirement.
