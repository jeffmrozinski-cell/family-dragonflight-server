# Testing Infrastructure

## Purpose

This is the entry point for test tooling in the WoW Server Dragonflight project.

The project currently has two complementary test mechanisms:

1. An offline character-state harness for direct database lifecycle tests.
2. A live WowTest harness for bounded gameplay experiments against running servers and a Firestorm client.

Both mechanisms follow the same core discipline:

1. Validate the environment.
2. Capture every state value the test will change.
3. Apply one controlled action.
4. Verify the expected result using authoritative evidence.
5. Restore the original state.
6. Verify restoration.
7. Produce a structured result and process exit code.
8. Retain enough evidence to diagnose failures without exposing secrets.

Tests must not claim more than their evidence proves.

## Choosing the right harness

| Question | Use |
|---|---|
| Does the test concern only persisted character-database state? | Offline character-position harness |
| Must the worldserver process the behavior? | WowTest live harness |
| Must a client enter the world? | WowTest live harness |
| Is the result only visible on screen? | Human or future client-aware visual verification |
| Can changed state be authoritatively queried and restored? | Candidate for unattended WowTest |
| Does the test require speculative broad state capture? | Narrow the test before implementing it |

## Offline character-position harness

Documentation:

```text
knowledgebase/tooling/test-infrastructure/character-position-offline-harness.md
```

Primary implementation:

```text
tools/testing/Invoke-CharacterPositionTest.ps1
```

Use it for offline tests of saved character position and orientation.

Key properties:

- `worldserver` must be stopped;
- the harness operates directly on the character database;
- it snapshots, mutates, verifies, restores, and re-verifies five position fields;
- it does not prove live gameplay behavior;
- it retains a recovery artifact if restoration cannot be verified.

This harness remains useful for isolated persistence and lifecycle tests even though live WowTest now exists.

## WowTest live harness

Documentation:

```text
knowledgebase/tooling/test-infrastructure/wowtest-live-harness.md
```

Primary implementation:

```text
tools/testing/wow-test.ps1
```

Tracked live-process wrapper:

```text
tools/testing/wow-test-live-wrapper.ps1
```

Use it when the behavior must be exercised through live servers and a real client session.

Current proven capability:

- start or reuse `bnetserver` and `worldserver`;
- launch exactly one Firestorm client;
- perform unattended local keyboard login;
- select the configured character using authoritative server-side last-played state;
- verify the character through the WowTest control plane;
- execute `character.move-round-trip`;
- verify the destination;
- restore and verify the original state;
- stop only the client owned by the run;
- preserve reused server processes;
- write a structured result artifact.

## Shared safety principles

### Own every modified value

A test must identify every state value it intentionally changes.

For each value, define:

- how it is captured;
- how it is changed;
- how success is verified;
- how it is restored;
- how restoration is verified.

Do not build a universal character snapshot spec in advance.

### Prefer authoritative evidence

Examples include:

- database reads for offline persistence tests;
- WowTest control-plane responses for live character state;
- server-side last-played account state for deterministic character selection;
- explicit process IDs for runtime ownership.

Client timing, window appearance, or remembered indexes may be useful diagnostics, but they are not authoritative unless the test contract explicitly proves otherwise.

### Fail closed

A failed precondition must stop the run before mutation or keyboard input whenever possible.

Do not:

- continue after a missing or inconsistent fixture;
- guess which character is selected;
- retry credential submission automatically;
- launch duplicate clients;
- reuse stale runtime markers;
- leave phases marked `running` after exit;
- suppress teardown failures.

### Preserve process ownership

Live tests classify runtime processes as:

- `reused`;
- `started-by-run`;
- `stopped-by-run`.

Cleanup must stop only processes owned by the current invocation.

### Keep secrets local

Never place passwords or database credentials in:

- tracked configuration;
- scenario JSON;
- command-line arguments;
- console output;
- structured result artifacts;
- runtime metadata;
- `out.txt`;
- documentation;
- Git history.

## Adding a new test

Before implementation, answer:

1. What behavior is being tested?
2. Does it require the worldserver?
3. Does it require the game client?
4. What exact state will be modified?
5. How will that state be captured?
6. How will the action be triggered?
7. What evidence will prove success?
8. How will every changed value be restored?
9. How will restoration be verified?
10. What process ownership applies?
11. What failure artifacts must be retained?
12. What automated non-live tests can prove the failure paths safely?

Workflow and evidence record for the current live round-trip scenario:

```text
knowledgebase/workflows/wowtest-move-round-trip.md
```

This workflow page is evidence history, not the primary operator guide.

Choose the smallest mechanism that can prove the behavior.

## Guidance for AI agents

When a task involves testing or repeated stateful verification:

1. Read this document.
2. Read the harness-specific document.
3. Inspect the current implementation and focused tests.
4. State whether the offline harness, WowTest, or a new narrow mechanism applies.
5. Identify all modified state before changing code.
6. Preserve existing safety, mutex, ownership, restoration, and redaction contracts.
7. Add focused non-live tests before live validation.
8. Use one bounded live attempt at a time.
9. Record only confirmed findings in workflow documentation.
10. Commit the documentation with the exact source and tool changes that established the finding.

Do not broaden the test platform merely because another capability might be useful later.
