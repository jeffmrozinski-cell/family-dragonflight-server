---
title: Wow-Test V1 Contract
type: workflow
status: current
related:
  - WowTest Control Plane
  - WowTest Move Round Trip
  - WowTest Follow-Up Tickets
---

# Wow-Test V1 Contract

## Public command syntax

Supported command surface:

- `powershell -NoProfile -ExecutionPolicy Bypass -File tools/testing/wow-test.ps1 run --json-file <path>`
- `tools/testing/wow-test.cmd run --json-file <path>`
- `Get-Content <path> -Raw | powershell -NoProfile -ExecutionPolicy Bypass -File tools/testing/wow-test.ps1 run -Stdin`

Optional runtime policy overrides:

- `--server ensure-ready|reuse-if-running|not-required`
- `--client ensure-running|reuse-if-running|not-required`
- `--cleanup none|started-by-run|all-requested-processes`

The command accepts only the scenario identifier `character.move-round-trip` in v1.
Generic scenario composition is deferred to [wow-test-follow-up-tickets.md](wow-test-follow-up-tickets.md) (draft 1).

## Versioned request schema (v1)

```json
{
  "schemaVersion": 1,
  "requestId": "round-trip-1",
  "scenario": "character.move-round-trip",
  "runtime": {
    "server": "ensure-ready",
    "client": "ensure-running",
    "cleanup": "started-by-run"
  },
  "target": {
    "characterGuid": 8
  },
  "movement": {
    "offset": {
      "x": 3.0,
      "y": 0.0,
      "z": 0.0,
      "orientation": 0.25
    },
    "positionTolerance": 0.05,
    "orientationTolerance": 0.01
  },
  "timeouts": {
    "requestSeconds": 5,
    "readinessSeconds": 120,
    "sessionSeconds": 300
  }
}
```

Validation rules:

- unknown fields fail closed at every level;
- `schemaVersion` must equal `1`;
- `requestId` must be nonempty;
- `scenario` must equal `character.move-round-trip`;
- runtime policy values are allowlisted;
- `target.characterGuid` must be positive;
- numeric fields must be finite;
- tolerances and timeouts must be positive;
- request payload must not carry token-bearing fields.

Token and endpoint live in local ignored `tools/testing/wowtest.config.local.json`.

## Versioned response schema (v1)

```json
{
  "schemaVersion": 1,
  "requestId": "round-trip-1",
  "scenario": "character.move-round-trip",
  "status": "PASS|FAIL",
  "runtime": {
    "initial": {},
    "resolvedPolicy": {},
    "reused": [],
    "startedByRun": [],
    "stoppedByRun": []
  },
  "phases": {
    "runtimeDetection": {},
    "runtimePreparation": {},
    "preflight": {},
    "snapshot": {},
    "execute": {},
    "destinationVerification": {},
    "restoration": {},
    "restorationVerification": {},
    "runtimeTeardown": {}
  },
  "primaryOutcome": {},
  "cleanupOutcome": {},
  "diagnostics": [],
  "timingMs": 0
}
```

Credentials and token values are never serialized into this response.

## Runtime policy semantics

Server runtime states:

- `absent`
- `starting`
- `ready`
- `unhealthy/stale`
- `duplicated`

Client runtime states:

- `absent`
- `running`

Character session states:

- `offline`
- `online`

Policy behavior:

- `server = ensure-ready`: reuse healthy processes, start missing ones, wait for bounded readiness.
- `server = reuse-if-running`: do not start; fail on duplicate.
- `server = not-required`: no server lifecycle mutation.
- `client = ensure-running`: launch canonical Firestorm client if absent, then wait for bounded session convergence through the resolved login policy (manual or keyboard-local unattended).
- `client = reuse-if-running`: do not launch a second client.
- `client = not-required`: scenario does not require client lifecycle.
- `cleanup = none`: no teardown.
- `cleanup = started-by-run`: stop only processes launched by current invocation.
- `cleanup = all-requested-processes`: stop requested process set, including pre-existing ones.

## CLI-vs-JSON precedence

Resolution precedence is strict:

1. explicit CLI override
2. request JSON value
3. documented default

Resolved policy is emitted in `runtime.resolvedPolicy`.

## Process ownership model

The result tracks:

- `initial`: observed process/runtime state before mutation.
- `reused`: healthy pre-existing processes reused without ownership transfer.
- `startedByRun`: processes launched by this invocation.
- `stoppedByRun`: verified teardown performed by this invocation.

Runtime execution serialization:

- a repository-specific machine-local named mutex serializes mutable runtime execution;
- the mutex is authoritative for exclusion across separate invocations;
- active metadata files are diagnostic only and do not replace mutex ownership;
- a concurrent run that cannot acquire the mutex within the bounded timeout fails with `RUNTIME: runtime-lock-unavailable` before runtime mutation.

Wait/status behavior:

- login wait state writes durable status markers for operator visibility;
- status responses verify owner PID liveness before reporting `running` or `waiting-for-login`;
- stale/dead-owner metadata is removed when detected.

Deferred model note:

- launcher-to-child ownership handoff inference remains deferred and is not part of v1 lock semantics.

Direct invocation output contract:

- machine-readable scenario result JSON is emitted on standard output;
- operator status lines are host-only and kept separate from the JSON payload;
- runtime transition/status text is concise and does not alter the JSON schema.

## Failure precedence

Overall `FAIL` is produced when any requested phase fails.

Independent failure visibility is preserved for:

- primary scenario failure;
- cleanup/restoration failure;
- runtime teardown failure.

Scenario-state restoration and runtime teardown remain separate phases and outputs.

## Scenario-state cleanup vs process teardown

Scenario restoration (movement rollback verification) is scenario-owned and executed before process teardown policy is applied.

Runtime teardown is policy-owned and runs after scenario execution path returns, including failed scenario outcomes.

## Action/assertion allowlisting direction

V1 remains scenario-specific and allowlisted by identifier.
No free-form operations, shell commands, SQL, Lua, or GM command execution are exposed.
Restart orchestration beyond runtime convergence is deferred to [wow-test-follow-up-tickets.md](wow-test-follow-up-tickets.md) (draft 5).

## Future generic composition design questions (deferred)

- ordered steps representation;
- named outputs;
- references between steps;
- assertion sources;
- partial execution and resume;
- cleanup ownership model across composed steps;
- schema evolution/version negotiation;
- action/assertion registration surface.

## Implemented now

- strict v1 request and response contract for `character.move-round-trip`;
- runtime detection and bounded convergence;
- duplicate server fail-closed behavior;
- ownership-aware cleanup policies;
- CLI override precedence and resolved policy emission;
- structured per-phase output suitable for machine parsing.

## Follow-up tickets after this increment

Backlog-ready draft details are maintained in [wow-test-follow-up-tickets.md](wow-test-follow-up-tickets.md).

- explicit runtime restart policy and ownership reporting (`restartedByRun`) design;
- generic scenario composition model;
- noninteractive login/session convergence design;
- client addon observation channel;
- pet-battle primitive operations;
- broader build/deploy/restart orchestration policy;
- transport-level integration-test seam for runtime lifecycle and readiness checks.

## Pet-battle reuse direction (deferred)

Future pet-battle scenarios should reuse the same loopback control plane and runtime contract while exposing only narrow, production-safe battle primitives. The scenario layer should orchestrate those primitives rather than reimplementing battle logic.

## Evidence boundaries

- authoritative server assertions: control-plane responses (`health`, `character.get-state`, movement acceptance);
- client addon observations: deferred channel for UI and combat-log derived observations;
- human visual acceptance: on-screen confirmation steps that remain out of automation scope in v1.
