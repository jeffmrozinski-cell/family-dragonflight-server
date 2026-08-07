---
title: Pet-Battle State Inspection
type: workflow
status: current
related:
  - WowTest Control Plane
  - Wow-Test V1 Contract
  - WowTest Move Round Trip
  - pet-battles
---

# Pet-Battle State Inspection

This page records the first design pass for a read-only WowTest control-plane operation that inspects authoritative pet-battle state without starting or mutating a battle.

## Implemented contract

Implemented read-only control-plane operation:

```text
pet-battle.get-state
```

Request shape:

```json
{
  "schemaVersion": 1,
  "requestId": "pb-state-1",
  "operation": "pet-battle.get-state",
  "target": {
    "characterGuid": 8
  }
}
```

Implemented response shapes:

- character session unavailable: HTTP 404 with `character-session-unavailable`
- online and not in battle:

```json
{
  "schemaVersion": 1,
  "requestId": "pb-state-1",
  "status": "success",
  "operation": "pet-battle.get-state",
  "result": {
    "character": {
      "guid": 8,
      "name": "Test"
    },
    "battle": {
      "state": "not-in-battle"
    }
  }
}
```

- online and in an active battle:

```json
{
  "schemaVersion": 1,
  "requestId": "pb-state-1",
  "status": "success",
  "operation": "pet-battle.get-state",
  "result": {
    "character": {
      "guid": 8,
      "name": "Test"
    },
    "battle": {
      "state": "active",
      "status": "opening|awaiting-input|finalizing",
      "round": 0
    }
  }
}
```

- contradictory non-battle state: HTTP 409 with `pet-battle-state-inconsistent`

Implemented normalization:

- `Active = false` -> `battle.state = not-in-battle`
- `Active = true`, `Finalizing = true` -> `battle.state = active`, `battle.status = finalizing`
- `Active = true`, `Finalizing = false`, `ReadyForInput = true` -> `battle.state = active`, `battle.status = awaiting-input`
- `Active = true`, `Finalizing = false`, `ReadyForInput = false` -> `battle.state = active`, `battle.status = opening`

The implemented collector copies only character guid/name plus normalized battle state, status, and round.

## Confirmed from source

- The current WowTest control plane is route- and operation-allowlisted in shared protocol code. The active operation constants are `health`, `character.get-state`, and `character.move` in `server/TrinityCore/src/server/shared/WowTest/WowTestProtocol.h`.
- Request validation is fail-closed and exact-field-count based in `ParseRequestBody(...)` in `server/TrinityCore/src/server/shared/WowTest/WowTestProtocol.cpp`.
- `character.get-state` and `character.move` both dispatch onto the world thread through `sWorld->GetWowTestDispatchQueue().Enqueue(...)` in `server/TrinityCore/src/server/worldserver/WowTest/WowTestService.cpp`.
- The WowTest world-thread dispatcher is process-local, returns `DispatchResult`, and times out after 2 seconds if a queued task does not complete in time. See `server/TrinityCore/src/server/shared/WowTest/WowTestDispatch.h` and `server/TrinityCore/src/server/game/World/World.cpp`.
- The active control-plane execution point is therefore the correct place for a new read-only pet-battle state read, but only if the actual state collection runs on the world thread.
- The current authoritative live character probe is `CollectCharacterState(...)` in `server/TrinityCore/src/server/worldserver/WowTest/WowTestService.cpp`. It resolves the player with `ObjectAccessor::FindConnectedPlayer(...)`, requires `player->IsInWorld()`, and requires `player->GetSession() != nullptr`.
- Persistent player pet collection ownership is session-owned through `WorldSession::_battlePetMgr` and exposed as `GetBattlePetMgr()`. See `server/TrinityCore/src/server/game/Server/WorldSession.h` and `server/TrinityCore/src/server/game/Server/WorldSession.cpp`.
- `BattlePetMgr` stores battle-pet journal and slot data, not an active battle instance handle. Its authoritative stored pet identity includes `Guid`, `Species`, `CreatureID`, `DisplayID`, `Level`, `Health`, `MaxHealth`, `Power`, `Speed`, `Quality`, and optional owner info through `WorldPackets::BattlePet::BattlePet PacketInfo`. See `server/TrinityCore/src/server/game/BattlePets/BattlePetMgr.h` and `server/TrinityCore/src/server/game/Server/Packets/BattlePetPackets.h`.
- In the current repo, active pet-battle test lifecycle state is session-owned in `WorldSession::PetBattleTestState`. Confirmed authoritative fields there are `Active`, `ReadyForInput`, `Finalizing`, `ProxyGuid`, `Round`, player/opponent health, player/opponent raw power, speed, crit chance, accuracy, and one tracked periodic aura (`OpponentPeriodicAura`). See `server/TrinityCore/src/server/game/Server/WorldSession.h`.
- `BeginPetBattleTestState(...)` initializes the session-owned battle state and `ClearPetBattleTestState(...)` tears it down. See `server/TrinityCore/src/server/game/Server/WorldSession.cpp`.
- The current pet-battle experiment path is owned by `WorldSession` handlers such as `HandlePetBattleRequestWild(...)`, `StartPetBattleTest(...)`, `HandlePetBattleInput(...)`, `HandlePetBattleReplaceFrontPet(...)`, `HandlePetBattleFinalNotify(...)`, and `HandlePetBattleQuitNotify(...)` in `server/TrinityCore/src/server/game/Handlers/BattlePetHandler.cpp`.
- The pet-battle client opcodes are registered as `PROCESS_THREADUNSAFE` handlers in `server/TrinityCore/src/server/game/Server/Protocol/Opcodes.cpp`, which is consistent with world-thread-only access for session/player state.
- The implemented read-only collector reuses the existing WowTest world-thread dispatch path and inspects only `WorldSession::PetBattleTestState` on the world thread.
- Current participant representation in the battle test path is built into packet payloads rather than stored as a separate long-lived battle object. `PetBattlePlayerUpdate` carries `CharacterID`, `TrapAbilityID`, `TrapStatus`, `Pets`, `FrontPet`, and `InputFlags`. `PetBattlePetUpdate` carries `Pet`, `NpcTeamMemberID`, `StatusFlags`, `Slot`, `Abilities`, `Auras`, and `States`. See `server/TrinityCore/src/server/game/Server/Packets/BattlePetPackets.h`.
- In the current battle test setup, the player-side active pet is derived from `GetBattlePetMgr()->GetSlots()[0].Pet`, and the opponent is synthesized in `StartPetBattleTest(...)` from species `75`. The opponent packet pet GUID is explicitly cleared to `ObjectGuid::Empty`. See `server/TrinityCore/src/server/game/Handlers/BattlePetHandler.cpp`.
- `Round` is authoritative server-owned session state in `WorldSession::PetBattleTestState`, incremented in `HandlePetBattleInput(...)` after a valid round resolves.
- Finalization is authoritative session state through `PetBattleTestState.Finalizing`, set on lethal resolution or quit handling, then cleared through `ClearPetBattleTestState(...)` after `HandlePetBattleFinalNotify(...)`.
- There is no confirmed general `PetBattle`, `PetBattleMgr`, or player-level active-battle handle surfaced in the active server source tree outside the custom test-state path inspected here.
- The existing protocol/unit seam is `server/TrinityCore/tests/common/WowTestProtocol.cpp`, which already covers request parsing, unknown-field rejection, stable error serialization, and response-shape basics for the current operations.

## Deferred fields

The first implemented slice intentionally does not expose:

- health
- pet GUID
- species
- participant arrays
- abilities
- auras
- weather
- trap state
- `ProxyGuid`
- packet dumps
- pointer-like internals

These remain deferred until a concrete experiment requires them and a stable authoritative source boundary is confirmed.

## Automated test evidence

Automated coverage for the first implemented slice includes:

- strict request parsing for `pet-battle.get-state`
- unknown top-level field rejection
- unknown target field rejection
- missing target rejection
- wrong target type rejection
- allowlist helper coverage through the existing target validation seam
- normalization for `not-in-battle`
- normalization for active `opening`
- normalization for active `awaiting-input`
- normalization for active `finalizing`
- round serialization
- 409 inconsistent-state failure for contradictory non-battle state
- response redaction checks confirming the payload does not include health, pet identity, `ProxyGuid`, or pointer-like strings
- focused PowerShell transport/parser tests for success, session unavailable, inconsistent state, malformed success payload, and transport failure

## Confirmed deployment findings

- The first post-implementation worldserver rebuild exposed a missing compile dependency in `WowTestService.cpp`.
- The minimal compile fix was adding `#include "WorldSession.h"` so `WorldSession::PetBattleTestState` is a complete type at use sites.
- After rebuild and runtime deployment refresh, the running worldserver recognizes `pet-battle.get-state`.
- A read-only offline probe for GUID `8` / `Test` returned structured HTTP `404` with `character-session-unavailable`.
- This confirms operation deployment/recognition only; it does not yet prove the online `not-in-battle` success contract.

## Confirmed live bounded proof

- Date and request ID: 2026-08-07, `issue6-live-not-in-battle-1786099363508`.
- The bounded run brought GUID `8` / `Test` authoritatively online, and tracked `Invoke-WowTestPetBattleStateProof` returned `PASS`.
- The tracked proof success gates require: exactly one `Get-PetBattleState` call, character GUID `8`, character name `Test`, battle state `not-in-battle`, battle `status` property absent, and battle `round` property absent.
- The bounded run used no pet-battle start or mutation primitive.
- Exact owned-client lifecycle completed: one Firestorm client started by the run and the same owned client stopped by the run; reused `bnetserver` and `worldserver` were preserved.
- After cleanup, `Test` returned offline.
- The PASS artifact does not currently serialize the `pet-battle-proof` diagnostic payload fields, so helper-call and parsed-value checks above are enforced by tracked proof implementation gates rather than independently printed in the artifact.

## Questions requiring experiment

- Whether native non-test pet-battle state exists elsewhere at runtime but is not represented by a stable tracked source symbol in this repo snapshot.
- Whether the current `WorldSession::PetBattleTestState` is the only authoritative live-battle state for the local Audrey test path, or whether additional authoritative state is held only transiently in packet construction and event lambdas.
- Whether `ReadyForInput` should be surfaced as part of a public control-plane contract, or kept internal because it reflects a narrow experiment rail rather than a durable gameplay state.
- Whether `ProxyGuid` is a useful correlation field. It is authoritative in the native-proxy path but empty by design in the direct-start path.
- Whether player active-pet identity should be read directly from slot 0 for v1. The current test path rejects alternate front-pet values and uses one active front pet, but this may be too test-path-specific for a durable contract.
- Whether the opponent pet should be represented by species-only in v1 because the current synthesized opponent clears the packet pet GUID.
- Whether `CurPetBattleState`, `TrapStatus`, and `InputFlags` are durable server-owned concepts for this repo, or only packet-shape outputs built for the experiment path.
- Whether weather, environmental auras, selected ability, or trap state can be read from authoritative server-owned storage at inspection time without depending on transient packet assembly.
- Whether any additional null/inconsistent states can be observed between `Player`/`Session` availability and `PetBattleTestState.Active` during delayed finalization callbacks.
- Whether a future non-test pet-battle implementation would require a different abstraction than `WorldSession::PetBattleTestState`, in which case the control-plane response should stay minimal enough to preserve compatibility.