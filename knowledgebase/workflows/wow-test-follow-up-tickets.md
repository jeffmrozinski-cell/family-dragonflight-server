---
title: WowTest Follow-Up Tickets
type: workflow
status: current
related:
  - Wow-Test V1 Contract
  - WowTest Control Plane
  - WowTest Move Round Trip
---

# WowTest Follow-Up Tickets

This document captures backlog-ready follow-up ticket drafts required to close issue #4 documentation scope. These drafts inherit the v1 architecture and evidence boundaries already established for the implemented runtime and control-plane slice.

## 1) Add Generic WowTest Scenario Composition

Title:
- Add generic WowTest scenario composition

Problem statement:
- v1 supports only one allowlisted scenario identifier. Future automation needs reusable, declarative scenario composition across multiple actions and assertions without exposing arbitrary execution surfaces.

Architectural boundary inherited from issue #4:
- Scenario definitions remain data, not executable code.
- Unknown actions, assertions, and fields must fail closed.
- Authoritative execution remains in world-thread-safe server primitives and bounded local runner orchestration.

Numbered acceptance criteria:
1. Define a versioned declarative schema for ordered steps, named outputs, and references between steps.
2. Define assertion sources and contracts (control-plane response fields, runner-derived state, and allowed external observation channels).
3. Define partial execution and resume semantics with deterministic step identity and replay safety.
4. Define cleanup ownership semantics across composed steps, including restoration-vs-runtime-teardown precedence.
5. Define schema evolution and negotiation rules (backward compatibility and explicit failure modes).
6. Define an allowlisted action/assertion registry with strict validation and unknown-entry fail-closed behavior.
7. Prove through focused tests that malformed graphs, unknown fields, unknown actions, and bad references fail closed with structured errors.

Dependencies:
- Existing v1 contract and runtime policy implementation.
- Stable control-plane operation schemas.
- Follow-up draft 6 (transport integration seam) for robust integration coverage.

Explicit out-of-scope items:
- Arbitrary shell, SQL, Lua, GM command execution.
- Runtime code generation or script execution from scenario payloads.
- Full production scenario catalog implementation.

Verified decisions/evidence inherited from issue #4:
- v1 is scenario-specific and allowlisted.
- Unknown request fields already fail closed in v1 validation.
- Restoration and runtime teardown are separate phases with defined precedence.

Whether it blocks any other draft:
- Blocks: draft 4 for full multi-step pet-battle scenario composition.
- Does not block: drafts 2, 3, 5, 6, 7, 8 initial design work.

## 2) Design Noninteractive Local Test Login

Title:
- Design noninteractive local test login

Problem statement:
- Manual login/session convergence is currently required. This limits repeatability and unattended test execution for local runtime flows.

Architectural boundary inherited from issue #4:
- Do not default to coordinate-based UI clicking.
- Credentials must never appear in source, logs, artifacts, or process arguments.
- The design must preserve existing v1 fail-closed behavior when login automation is unavailable.

Numbered acceptance criteria:
1. Evaluate three candidate approaches: saved-session reuse, test-only authentication path, and headless bootstrap strategy.
2. Define security handling for credentials/secrets at rest and in memory, including redaction and artifact exclusion.
3. Define timeout and convergence states compatible with existing wait-state/status contracts.
4. Define explicit fallback behavior to manual login when prerequisites are missing.
5. Produce a threat model and abuse-case review for local-only automation boundaries.
6. Provide proof-of-feasibility notes for at least one non-UI-clicking approach.

Dependencies:
- Existing wait-state/status contracts and runtime ownership model.
- Local secrets handling conventions.

Explicit out-of-scope items:
- Pixel/coordinate-based click automation as default path.
- Cloud credential brokers or remote credential storage.
- Bypassing game/client authentication policies.

Verified decisions/evidence inherited from issue #4:
- v1 session convergence is bounded and currently manual.
- wait-state diagnostics and status liveness behavior are already implemented.

Whether it blocks any other draft:
- Blocks: none for design.
- Enables stronger unattended validation for drafts 5 and 6.

## 3) Add Client-Addon and SavedVariables Observation Channel

Title:
- Add client-addon and SavedVariables observation channel

Problem statement:
- Current evidence is server-authoritative plus manual visual verification. A structured client observation channel is needed for deterministic client-side assertions.

Architectural boundary inherited from issue #4:
- Control plane remains authoritative for server state.
- Addon channel is observation-only and must not mutate runtime control decisions by itself.

Numbered acceptance criteria:
1. Define a minimal observation schema with timestamps, correlation ids, and source tags.
2. Define SavedVariables extraction and lifecycle (write timing, collection timing, retention).
3. Define requestId/scenario correlation rules with server-side events.
4. Define redaction and privacy rules for addon payloads and artifacts.
5. Define failure modes and stale-data detection for observation snapshots.
6. Add parser/validator tests for malformed or partial observation payloads.

Dependencies:
- Existing requestId correlation semantics.
- Draft 2 if noninteractive login becomes required for repeatable observation capture.

Explicit out-of-scope items:
- Addon-driven command execution against server runtime.
- Full UI automation framework.
- Real-time streaming transport beyond local artifact collection.

Verified decisions/evidence inherited from issue #4:
- Evidence boundaries explicitly separate authoritative server assertions from deferred addon observations.
- Token/secret redaction constraints apply to all artifacts.

Whether it blocks any other draft:
- Blocks: none for server-side primitives.
- May be required for higher-fidelity assertions in future composed scenarios.

## 4) Add Pet-Battle Control-Plane Primitives

Title:
- Add pet-battle control-plane primitives

Problem statement:
- Pet-battle workflows need deterministic, test-safe operations. Current v1 move-round-trip does not expose pet-battle operation primitives.

Architectural boundary inherited from issue #4:
- Production battle logic remains authoritative.
- Exposed operations are narrow, deterministic, and allowlisted.
- This draft defines primitives, not a full pet-battle scenario suite.

Numbered acceptance criteria:
1. Define allowlisted primitive operations for: start, select ability, force deterministic outcomes (test-only), advance rounds, assert state, and cleanup.
2. Define strict request/response schemas for each primitive with fail-closed validation.
3. Define world-thread execution boundaries and timeout/error semantics.
4. Define deterministic test hooks that do not fork or duplicate production battle logic.
5. Define cleanup/reset semantics for interrupted or failed runs.
6. Provide focused tests for parser constraints, operation safety, and state assertion payload shape.

Dependencies:
- Existing control-plane safety model.
- Draft 1 for future composed multi-step scenarios.

Explicit out-of-scope items:
- Full pet-battle end-to-end scenario library.
- Reimplementation of production battle resolution logic.
- Broad non-pet-battle gameplay automation.

Verified decisions/evidence inherited from issue #4:
- Control-plane pattern already established for narrow, allowlisted operations.
- Pet-battle direction already documented as deferred and primitive-first.

Whether it blocks any other draft:
- Blocks: none.
- Is blocked by: draft 1 only for generic composed scenario packaging.

## 5) Add Build/Deploy/Restart Orchestration

Title:
- Add build/deploy/restart orchestration

Problem statement:
- Runtime lifecycle currently focuses on process convergence and scenario execution. A guarded orchestration layer is needed for reproducible build/deploy/restart flows.

Architectural boundary inherited from issue #4:
- Orchestration is explicit and opt-in.
- Process ownership semantics are preserved.
- restartedByRun is recorded only when actual restart behavior exists.

Numbered acceptance criteria:
1. Define explicit restart policy states and transitions.
2. Ensure build runs serially and deploy begins only after successful build completion.
3. Verify deployment artifacts by hash before restart mutation.
4. Preserve ownership accounting across reuse/start/restart/stop paths.
5. Populate restartedByRun only for true stop+start transitions performed by the run.
6. Define rollback/fail-closed behavior for partial build/deploy/restart failures.
7. Provide focused tests for policy transitions, hash verification, and ownership invariants.

Dependencies:
- Existing runtime policy and ownership tracking.
- Build output conventions.

Explicit out-of-scope items:
- Implicit rebuild/redeploy on default scenario runs.
- Distributed deployment orchestration across remote hosts.
- Artifact provenance system redesign.

Verified decisions/evidence inherited from issue #4:
- Runtime ownership model and cleanup semantics are already established.
- restartedByRun was intentionally reserved and deferred.

Whether it blocks any other draft:
- Blocks: none.
- Helps operational reliability for drafts 6 and 7.

## 6) Add Live HTTP Transport Integration-Test Seam

Title:
- Add live HTTP transport integration-test seam

Problem statement:
- Prior production defect showed accepted sockets were not routed into SocketMgr servicing. Unit-only protocol tests cannot prove this live accept/session/write boundary.

Architectural boundary inherited from issue #4:
- Keep production network threading authoritative.
- Add seam at live socket boundary; do not weaken runtime security constraints.

Numbered acceptance criteria:
1. Build an automated test seam that exercises accept/session/read/write routing with live sockets.
2. Reproduce and detect the prior accepted-socket/SocketMgr routing defect class.
3. Verify request handling and queued response writes under the same threading model used in runtime.
4. Include negative-path checks for malformed requests and auth failures through the same transport seam.
5. Define deterministic pass/fail signals and timeout bounds suitable for CI/local replay.
6. Document coverage boundaries versus unit tests and full manual live probes.

Dependencies:
- Existing control-plane endpoint behavior.
- Test harness support for starting/stopping runtime services in a controlled environment.

Explicit out-of-scope items:
- Full external network fuzzing framework.
- Internet-exposed endpoint testing.
- Replacement of current protocol/unit tests.

Verified decisions/evidence inherited from issue #4:
- Transport defect and fix path were documented around AsyncAcceptWithCallback plus OnSocketOpen routing.
- Current docs explicitly note why this is not fully covered by narrow unit tests.

Whether it blocks any other draft:
- Blocks: none.
- Improves confidence for drafts 4 and 7.

## 7) Add Cross-Map Move Completion Support

Title:
- Add cross-map move completion support

Problem statement:
- v1 supports same-map moves only. Cross-map completion is deferred and needed for broader routing/movement scenarios.

Architectural boundary inherited from issue #4:
- Preserve strict allowlisting and safety checks.
- Preserve authoritative post-action verification through bounded state polling.

Numbered acceptance criteria:
1. Define cross-map move request contract and validation constraints.
2. Add controlled cross-map execution path with explicit error taxonomy.
3. Add bounded convergence and verification logic for map/instance/position/orientation after transfer.
4. Preserve restoration semantics (including failure and ambiguous transport cases).
5. Add focused tests for unsupported targets, invalid destination constraints, and successful cross-map convergence.
6. Update workflows and evidence procedures to include cross-map validation paths.

Dependencies:
- Existing same-map move primitive and runner verification model.
- Draft 6 for stronger transport-level confidence.

Explicit out-of-scope items:
- Full multi-zone quest automation.
- Pathfinding and combat behavior scripting.
- Unbounded teleport permissions beyond allowlisted test targets.

Verified decisions/evidence inherited from issue #4:
- Cross-map move is explicitly unsupported in v1 and returns structured 422 unsupported-cross-map-move.
- Destination verification is runner-owned and bounded.

Whether it blocks any other draft:
- Blocks: none.
- May be required by future scenario composition use-cases.

## 8) Add Launcher-to-Child Client Process Handoff (Conditional)

Title:
- Add launcher-to-child client process handoff (conditional)

Problem statement:
- Client ownership currently uses canonical executable path detection and duplicate checks. Additional launcher-to-child handoff tracking may or may not still be useful.

Architectural boundary inherited from issue #4:
- Current canonical-path detection remains the baseline.
- Add handoff only if it improves correctness without weakening fail-closed process safety.

Numbered acceptance criteria:
1. Perform a decision spike comparing current canonical-path process detection against handoff-aware tracking on representative launcher/client flows.
2. Define objective criteria for usefulness (reduced false ownership, reduced ambiguous cleanup, improved status clarity).
3. If criteria are met, define and implement handoff-aware ownership transitions and cleanup rules.
4. If criteria are not met, publish a decision record to keep current design and close this draft as not needed.
5. Ensure any implemented handoff path preserves duplicate detection, ownership accounting, and fail-closed behavior.
6. Add focused tests for ownership correctness across launcher exit/child continuity cases.

Dependencies:
- Existing canonical path process detection.
- Existing ownership model and cleanup policies.

Explicit out-of-scope items:
- Broad process introspection agent.
- Non-Windows process ownership portability guarantees.
- Replacement of canonical-path detection when not justified.

Verified decisions/evidence inherited from issue #4:
- Launcher-to-child handoff inference was intentionally deferred in v1.
- Current client ownership logic is already guarded by canonical executable path matching and duplicate fail-closed checks.

Whether it blocks any other draft:
- Blocks: none.
- Optional enhancement depending on decision-spike outcome.
