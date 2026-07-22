---
title: Pet Battles
type: workflow
status: current
related:
  - Build Worldserver
  - Deploy Runtime Binaries
tickets: []
---

# Pet Battles

This workflow preserves verified Dragonflight 10.2.7 pet-battle protocol findings, disproven assumptions, and current experiments.

## Current Test Harness

Audrey Burnhep is the interactive pet-battle experiment harness:

```text
Creature entry: 63596
Gossip sender: GOSSIP_SENDER_MAIN
```

Current options:

```text
PB-EXP-001 / action +100: Spawn native wild-pet test snake
PB-EXP-002 / action +104: Start direct battle through Audrey
Control / action +101: Reset pet-battle test state
Control / action +102: Log current pet-battle test state
Control / action +103: Enable 60-second raw pet-battle packet trace
```

The player must have an unlocked battle-pet slot 0 containing a valid pet.

The current native-request fixture uses:

```text
Opponent species: 75
World creature:   7565
Display:          1206
```

The harness should preserve successful experiment paths instead of replacing them. New entry methods should be added as separate options so they can be compared in the same build and client session.
## Build and Deployment

Build from:

```text
server\build-vs2022-local
```

Build with:

```powershell
cmake --build `
  "$env:USERPROFILE\Projects\WoW Server Dragonflight\server\build-vs2022-local" `
  --config RelWithDebInfo `
  --target worldserver `
  --parallel 4
```

Expected build output:

```text
server\build-vs2022-local\bin\RelWithDebInfo\worldserver.exe
```

Runtime executable:

```text
runtime\bin\worldserver.exe
```

A successful build does not deploy automatically.

Before interpreting a runtime test, verify that the build and runtime executable SHA-256 hashes match.

## Diagnostic Command

Use:

```powershell
get-logs
```

The command runs:

```text
ops\get-pet-battle-logs.ps1
```

The collector writes consolidated output to project-root `out.txt` and reports:

- Build and runtime executable hashes
- Recent pet-battle server log lines
- Running worldserver path and PID
- Repository status
- Server processes and listening ports

## Verified Packet Path

The Audrey test path successfully sends:

```text
SMSG_PET_BATTLE_INITIAL_UPDATE
SMSG_PET_BATTLE_FIRST_ROUND
SMSG_PET_BATTLE_REPLACEMENTS_MADE
```

The replacements-made packet is scheduled through the player event processor after:

```text
1800 ms
```

The delayed callback executes reliably while the player remains in the world with an active session.

The event is owned by the same player whose pointer is captured. Do not replace this with `ObjectAccessor::FindPlayer()` merely to re-resolve that player.

## Verified State IDs

The client protocol uses:

```text
Power:      18
Stamina:    19
Speed:      20
CritChance: 40
Accuracy:   41
```

Looking up the expected names through `BattlePetStateEntry::LuaName` returned zero for all five states in this build.

Use the verified protocol IDs directly.

## Verified Stat Representation

The pet state map requires raw scaled combat states rather than journal display values.

For species 75, breed 5, quality 2, level 1:

```text
Raw power:   1020
Raw stamina: 900
Raw speed:   1200
```

The corresponding journal display values are:

```text
Power:     10
MaxHealth: 145
Speed:     12
```

The current TrinityCore display calculations are:

```text
Power     = round(raw power / 100)
MaxHealth = round(raw stamina / 20) + 100
Speed     = round(raw speed / 100)
```

Raw combat states are assembled from:

```text
sBattlePetBreedStateStore
sBattlePetSpeciesStateStore
sBattlePetBreedQualityStore
```

Calculation:

```text
(breed state + species state) * quality multiplier * level
```

## DB2 and Hotfix Data

The hotfix SQL tables may be empty while the corresponding in-memory DB2 stores are populated.

Empty rows in these tables do not prove that pet data is unavailable:

```text
battle_pet_breed_state
battle_pet_species_state
battle_pet_breed_quality
```

Use the loaded DB2 stores when validating runtime values.

## Verified Ability Resolution

At level 1, species 75 currently resolves:

```text
Ability slot 0: 110
Ability slot 1: 0
Ability slot 2: 0
```

The temporary battle selects the first unlocked ability found for each slot.

This does not yet implement journal-selected alternate abilities.

## Disproven Assumptions

### Delayed replacements-made alone unlocks input

Sending `SMSG_PET_BATTLE_REPLACEMENTS_MADE` after 1800 ms does not by itself enable the attack button.

Timing alone is not the complete input-unlock contract.

### Journal display stats belong in the state map

Sending `10`, `145`, and `12` in states 18 through 20 was incorrect.

Those are journal display values rather than raw combat states.

### Lua names resolve the core state IDs

The expected Lua names did not resolve in this build.

### Empty hotfix tables mean DB2 data is absent

The SQL tables were empty while the loaded DB2 stores still produced valid pet stats.

## Verified Initial-Update Behavior

Sending only `SMSG_PET_BATTLE_INITIAL_UPDATE` produces two correctly rendered, full-health pets.

Observed values remained stable for the test duration:

```text
Player health:   full
Opponent health: full
Attack button:   disabled
```

This verifies:

- The initial-update pet records contain usable health and stat data.
- The initial update alone does not transition the client into an actionable round.
- A later packet is responsible for any subsequent zero-health transition.
- Attack availability requires additional round-state information beyond the initial update.

## Verified Empty First-Round Behavior

Sending these packets:

```text
SMSG_PET_BATTLE_INITIAL_UPDATE
SMSG_PET_BATTLE_FIRST_ROUND
```

with zero first-round effects and no replacements-made packet produces the same visible result as the initial update alone:

```text
Player health:   full
Opponent health: full
Attack button:   disabled
```

This verifies:

- An empty first-round packet does not corrupt the valid health established by the initial update.
- An empty first-round packet does not unlock player input.
- The previously synthesized first-round effects were not required to display full-health pets.
- The zero-health transition seen with the earlier packet sequence must come from either the synthesized effects or the replacements-made packet, rather than from the empty first-round packet itself.

## Verified Replacements-Made-Only Behavior

Sending `SMSG_PET_BATTLE_INITIAL_UPDATE` followed 1800 ms later by `SMSG_PET_BATTLE_REPLACEMENTS_MADE`, while omitting the first-round packet, produces:

```text
Player health:   full
Opponent health: full
Attack button:   disabled
```

This verifies:

- The replacements-made packet by itself does not corrupt the valid health established by the initial update.
- The replacements-made packet by itself does not unlock player input.
- The delayed callback and packet delivery complete successfully.
- The temporary attack enablement observed earlier is associated with the first-round opening sequence rather than replacements-made alone.

## Previously Observed Temporary Enablement

An earlier opening sequence briefly enabled the attack ability before it became disabled again.

That sequence included:

```text
SMSG_PET_BATTLE_INITIAL_UPDATE
SMSG_PET_BATTLE_FIRST_ROUND
two synthesized front-pet swap effects
```

The relevant PBOIDs were:

```text
Player front pet:   0
Opponent front pet: 3
```

This temporary enablement is useful evidence even though the synthesized effect contract is not yet verified.

## Verified Synthesized Swap-Effect Behavior

Sending `SMSG_PET_BATTLE_INITIAL_UPDATE` followed by `SMSG_PET_BATTLE_FIRST_ROUND` with the two reconstructed swap effects produces:

```text
Player health:   zero
Opponent health: zero
Attack button:   disabled
```

No replacements-made packet was sent in this test.

This verifies:

- The two reconstructed swap effects cause the client to replace valid initial health with zero.
- Those reconstructed effects do not reproduce the previously observed temporary attack enablement.
- The current effect payload is invalid or incomplete and must not be retained as a valid front-pet swap contract.
- The earlier temporary enablement depended on some packet detail not present in the reconstruction.

The disproven effect payload used:

```text
AbilityEffectID: 0
EffectType:      0
Target type:     0
Player PBOID:    0
Opponent PBOID:  3
```

## Verified First-Round Input-Flag Behavior

Sending an initial update followed by an empty first-round packet with player first-round input flags `0x00` produces:

```text
Player health:   full
Opponent health: full
```

This verifies:

- First-round player input flags `0x00` do not corrupt pet health.
- The invalid synthesized swap effects, rather than the empty first-round packet or its unlocked flags, caused the zero-health transition.
- The initial update still advertises player input flags `0x03` in this test.

The attack-button result was not recorded explicitly in the log output and remains part of the next test.

## Verified Initial and First-Round Input Flags

Sending both the initial update and an empty first-round packet with player input flags `0x00` produces:

```text
Player health:   full
Opponent health: full
Attack button:   disabled
```

This verifies:

- Player input flags `0x00` in both packets preserve valid pet health.
- Clearing the lock bits in both packets is not sufficient to enable the attack button.
- The remaining input lock is controlled by another round-state field or missing protocol detail.

## Verified Normal Round-State Behavior

Sending an empty first-round packet with:

```text
NextPetBattleState = 2
```

produces:

```text
Player health:   full
Opponent health: full
Attack button:   enabled for approximately one second
```

This verifies:

- `NextPetBattleState = 2` is required to transition the client into an actionable normal round.
- `NextPetBattleState = 0` leaves the attack button disabled.
- The normal state alone is not sufficient to keep the input window open.
- The first-round packet can unlock attack without synthesized effects.

The donor initial-update implementation also uses `CurPetBattleState = 1`, so that field is not changed in the next test.

## Verified Round-Timer Behavior

Sending the normal first round with:

```text
NextPetBattleState = 2
RoundTimeSecs[0] = 30
```

produces the same result as a zero-second timer:

```text
Player health:   full
Opponent health: full
Attack button:   enabled for approximately one second
Client input:    no CMSG_PET_BATTLE_INPUT observed
```

This verifies:

- The one-second input loss is not caused by `RoundTimeSecs[0] = 0`.
- A 30-second player timer does not keep the attack button enabled.
- The client never sent a pet-battle input packet during the brief enabled window.

## Verified Normal Replacements-Made Behavior

The working opening sequence is:

```text
SMSG_PET_BATTLE_INITIAL_UPDATE
SMSG_PET_BATTLE_FIRST_ROUND
SMSG_PET_BATTLE_REPLACEMENTS_MADE after 1800 ms
```

Both round packets advertise:

```text
NextPetBattleState = 2
Player input flags = 0x00
Opponent input flags = 0x07
Player round time = 30 seconds
Effects = 0
```

Observed behavior:

```text
Player health:   full
Opponent health: full
Attack:          initially enabled
Attack:          briefly disabled
Attack:          re-enabled after replacements-made
```

This verifies:

- `NextPetBattleState = 2` must be preserved in replacements-made to restore the actionable round.
- A normal replacements-made packet reliably re-enables attack after the client briefly disables it.
- No synthesized swap effects are required for attack availability.
- The player can click the re-enabled attack button.

No `CMSG_PET_BATTLE_INPUT` was observed in the current server logs after the click.

## Verified Client Input Dispatch Path

The current client-input path is fully registered:

```text
CMSG_PET_BATTLE_INPUT
WorldSession::HandlePetBattleInput
WorldPackets::BattlePet::PetBattleInput::Read
```

The handler logs immediately on entry, and the collector includes `Pet battle input` lines.

Therefore, the missing handler log after clicking attack is not caused by a missing handler declaration or opcode-table registration.

Raw client packets are decoded in `WorldSocket`, queued through `WorldSession::QueuePacket`, and dispatched in `WorldSession::Update`.

## Verified Client Cast Input

The Dragonflight 10.2.7 client sends correctly mapped and fully parseable pet-battle input after the Audrey opening sequence.

Observed first cast packet:

```text
Opcode: CMSG_PET_BATTLE_INPUT (0x363E)
Payload bytes: 15
MoveType: 1
NewFrontPet: -1
DebugFlags: 0
BattleInterrupted: 0
AbilityID: 110
Round: 0
IgnoreAbandonPenalty: false
```

The parser consumes the complete packet without error.

The client then sends a second default/follow-up input:

```text
MoveType: 0
AbilityID: 0
Round: -1
```

This second packet should be ignored for the current cast experiment.

The donor implementation confirms:

- `MoveType = 1` means cast.
- The client round is validated against the server turn.
- A completed turn is followed by `SMSG_PET_BATTLE_ROUND_RESULT`.

## Verified First Damage Round

The first structurally valid Dragonflight pet-battle damage round is confirmed.

Runtime metadata for ability 110:

```text
BattlePetAbilityTurn ID: 254
Turn order: 1
Turn visual ID: 109
BattlePetAbilityEffect ID: 277
Effect property ID: 24
Parameters: [20, 100, 0, 0, 0, 0]
```

Effect property 24 is ordinary damage targeting the active opponent.

The round-result target must use target type 3 and include the target pet's new health as an `int32`. Omitting this four-byte payload desynchronizes the client and previously caused displayed health to collapse to zero.

Verified first-round result:

```text
Caster PBOID: 0
Target PBOID: 3
AbilityEffectID: 277
Target type: 3
New opponent health: 125
```

The client:

1. Played the attack.
2. Updated opponent health correctly.
3. Advanced from client round 0 to client round 1.
4. Sent another valid `CMSG_PET_BATTLE_INPUT` with ability 110 and round 1.

The apparent inability to continue was server-side: the temporary handler explicitly rejected every round except round 0.
## Verified Reciprocal Rounds and Death Transition

The Dragonflight client accepts sustained round progression when each round result contains correctly serialized set-health effects.

Verified reciprocal sequence:

```text
Client rounds accepted: 0 through 5
Player effect: ability effect 277, caster PBOID 0
Opponent effect: ability effect 277, caster PBOID 3
Turn instances: player 1, opponent 2
```

Each accepted round reopened input and produced the next `CMSG_PET_BATTLE_INPUT`.

The lethal transition is also structurally accepted:

```text
Set-health event type: 0
Set-state event type: 6
Death state ID: 1
Catch-or-kill next state: 3
PetXDied: [3]
```

A lethal round with opponent health 0, death state 1, and `PetXDied=[3]` stopped normal attack input and moved the client into its post-combat path.

Ability 110 damage metadata and donor formula:

```text
Base damage: 20
Accuracy: 100
Raw power: 1020
Power contribution: 51 percent
Normal same-family damage: 30
Critical flag: 0x0004
Critical damage: 50
```

The donor implementation appears to roll the target's critical chance. The Dragonflight implementation should use the caster's critical chance.
## Verified Calculated Damage and Final Packet Teardown

Ability 110 produces deterministic normal damage for the current level-one species-75 fixture:

```text
Base damage: 20
Raw power: 1020
Power modifier: 51 percent
Normal damage: 30
Accuracy: 100 percent
```

The first two reciprocal rounds displayed exactly 30 damage to each pet.

A forced critical on the third player attack used event flag `0x0004`, produced calculated damage 50, and successfully sent the lethal transition:

```text
Opponent health: 0
Next state: 3
Death state ID: 1
PetXDied: [3]
```

The newly ported final-round and finished packets were accepted and closed the pet-battle UI.

Sending `SMSG_PET_BATTLE_FINAL_ROUND` and `SMSG_PET_BATTLE_FINISHED` immediately after the lethal round closes the UI before the lethal attack animation can play. Finalization therefore needs to be delayed or driven by the client final-notify handshake.

The lethal round has no opponent counterattack. Player health remains 85 after the second reciprocal round; any lethal-round diagnostic reporting 55 is incorrect.
## Verified Delayed Finalization Handshake

Immediate finalization suppresses the lethal attack animation. Delaying the final-round packet allows the lethal animation and cleanly completes the battle.

Verified sequence:

```text
1. Send lethal round result.
2. Wait 1800 ms.
3. Send SMSG_PET_BATTLE_FINAL_ROUND.
4. Client sends CMSG_PET_BATTLE_INPUT with MoveType 4.
5. Client sends CMSG_PET_BATTLE_FINAL_NOTIFY.
6. Server sends SMSG_PET_BATTLE_FINISHED.
```

The native `Unit::m_Events.AddEventAtOffset` API is valid for scheduling the delayed final-round packet. Packet objects themselves are noncopyable, so delayed callbacks must capture plain values and construct the packet inside the callback.

The lethal round sent no opponent damage effect and left player health at 85. Any apparent opponent attack after death was visual only.
## Verified Death-State Visual Isolation

The lethal death-state event must not reuse the damaging ability effect ID.

Using ability effect `277` on both the health-zero event and the separate death-state event caused the already-dead opponent to play an extra attack animation. The opponent dealt no damage, but the client associated the second event with the attack visual.

Verified fix:

```text
Health-zero effect AbilityEffectID: 277
Death-state effect AbilityEffectID: 0
Death-state TurnInstanceID: 0
Death state: ID 1, value 1
```

This preserves the lethal hit, correct death animation, `PetXDied`, delayed finalization, final-notify handshake, and clean battle exit without the dead opponent lunging.
## Verified Session-Owned Stateful Battle Loop

The Audrey test battle now uses explicit state owned by `WorldSession` rather than hardcoded round-to-health tables.

State initialized from the actual battle participants includes:

```text
Active
ReadyForInput
Finalizing
Round
PlayerHealth
PlayerMaxHealth
PlayerRawPower
OpponentHealth
OpponentMaxHealth
OpponentRawPower
```

Verified behavior:

- Initial health and raw power are copied from the actual player and opponent pet data.
- Ability 110 computes 30 normal damage from base damage 20 and raw power 1020.
- Each accepted round updates the stored health values.
- Client round must exactly equal the server-owned current round.
- Opponent death is detected naturally when current health reaches zero.
- The verified death-state and delayed-finalization packet sequence is reused.
- The current 145-health fixture reaches lethal damage on the fifth 30-damage attack.
- The winner retains 25 health because the dead opponent does not counterattack.

### Opening Input Rail

Combat input is not accepted until the delayed replacements-made packet opens the battle:

```text
ReadyForInput = false at initialization
Early attacks are ignored without changing round or health
Replacements-made sets ReadyForInput = true
Round 0 then proceeds normally
```

This was verified while continuously spamming the ability hotkey. An early round-0 input was ignored, replacements-made opened the battle, and the following round-0 input began the normal five-round battle.

### Finalization Rail

Client finalization messages do not override live server state:

- `MoveType 4` is accepted as a final acknowledgement only when `Finalizing` is true.
- A premature `MoveType 4` resynchronizes the current live round instead of ending it.
- A quit/forfeit enters the same guarded finalization rail as victory, but sends an abandoned final round after the current animation window.
- `CMSG_PET_BATTLE_FINAL_NOTIFY` sends `SMSG_PET_BATTLE_FINISHED` only when the server is already finalizing.

Verified outcomes:

- Five-round lethal battle: clean victory animation, victory music, final notify, and state cleanup.
- Delayed forfeit: the current round is allowed to finish, then the server sends an abandoned final round, accepts `MoveType 4`, accepts final notify, and clears state.
- Four consecutive direct-entry battles each completed one attack and forfeited cleanly without relogging, premature finalization, or stuck UI.
- Early input spam: no round desynchronization and no stuck battle.
## Verified DB2 Direct-Damage Ability Execution

The stateful round engine no longer hardcodes ability 110's effect metadata or base damage. The submitted player ability and the opponent ability are resolved from local Dragonflight DB2 data.

The first supported generic execution shape is deliberately fail-closed:

```text
Exactly one BattlePetAbilityTurn row
TurnTypeEnum = 0
EventTypeEnum = -1
Exactly one BattlePetAbilityEffect row
BattlePetEffectPropertiesID = 24
Param[2] = 0 (not periodic)
Param[0] > 0 (base damage)
Param[1] > 0 (accuracy)
```

For a supported direct-damage ability:

- `BattlePetAbilityTurn.ID` supplies the resolved turn ID.
- `BattlePetAbilityEffect.ID` supplies the packet `AbilityEffectID`.
- `Param[0]` supplies base damage.
- `Param[1]` supplies accuracy metadata.
- Current caster raw power supplies the power contribution.
- Unsupported, malformed, multi-turn, multi-effect, or periodic abilities are rejected without consuming the round.

Verified Dragonflight ability 110 resolution:

```text
AbilityID: 110
TurnID: 254
Turn order: 1
EffectID: 277
Effect order: 1
Effect property: 24
Base damage: 20
Accuracy: 100
Periodic: false
Raw power: 1020
Calculated damage: 30
```

Both player and opponent ability 110 passed through the same resolver for all five rounds. The client-visible behavior remained unchanged, and the battle completed through the previously verified lethal, delayed-finalization, victory-music, final-notify, and cleanup sequence.
## Verified Battlefield Location Handshake

The pet-battle battlefield is established before `SMSG_PET_BATTLE_INITIAL_UPDATE`.

The normal protocol includes a location handshake:

1. A battle location contains:
   - `LocationResult`
   - `BattleOrigin` as `XYZO`
   - two participant positions as `XYZ`
2. The server sends `SMSG_PET_BATTLE_FINALIZE_LOCATION`.
3. The client uses that geometry for battlefield placement.
4. The normal initial-update and round packets follow afterward.

The gossip fixture previously skipped this handshake. The client therefore chose a fallback arrangement near Audrey, repeatedly placing the battle camera and pets into nearby tree geometry.

The local Dragonflight implementation now includes:

- `PetBattleLocation`
- `PetBattleFinalizeLocation`
- Dragonflight position serialization through `TaggedPosition`
- enabled server sending for `SMSG_PET_BATTLE_FINALIZE_LOCATION`
- an explicit test arena generated from the player's current position and facing

Verified fixture geometry:

```text
Battle center: 6 yards in front of the player
Player position: 4 yards behind the center
Opponent position: 4 yards beyond the center
Axis: player's current facing
```

Runtime verification confirmed:

- build and runtime executable hashes matched
- no `Prevented sending disabled opcode` warning occurred
- the server logged the explicit origin and both participant positions
- the battle UI opened in the direction the player was facing
- existing battle input and teardown behavior remained intact

This establishes the protocol contract. The current fixed geometry is a proof layer, not the final placement system. A production battlefield resolver still needs terrain height, collision, slope, line-of-sight, and alternate-angle validation.
## Confirmed Facts From Entry-Flow Experiments

### F-001 â€” Audrey can start a server-synthesized battle directly

The earlier Audrey fixture opened the battle without first receiving `CMSG_PET_BATTLE_REQUEST_WILD`.

**Implication:** a native world proxy is not proven to be mandatory for all battle entry. The direct path remains a valid comparison baseline and should be restored as a separate harness option rather than replaced by the native-request path.

### F-002 â€” Right-clicking a wild battle-pet creature sends native location data

Right-clicking the private creature sends `CMSG_PET_BATTLE_REQUEST_WILD` containing:

- the target creature GUID
- `LocationResult`
- battle origin
- player battlefield position
- opponent battlefield position

The server can echo this geometry through `SMSG_PET_BATTLE_FINALIZE_LOCATION` and apply it before opening packets.

### F-003 â€” The native proxy and battle opponent are separate client-visible objects

Manual observation repeated across multiple battles established:

1. Audrey spawns the world snake.
2. Right-clicking that snake starts the battle.
3. A second snake appears as the active battle opponent.
4. The originally spawned world snake remains separately visible.

The extra snake is not the player's separately summoned battle-pet companion.

### F-004 â€” Removing the native proxy after battle start is unsafe

Two experiments were rejected:

- server-side `DespawnOrUnsummon()` after battle initialization
- client-only `DestroyForPlayer()` while retaining the server object

Both produced premature `MoveType=4` and/or `CMSG_PET_BATTLE_FINAL_NOTIFY` messages during a live nonlethal round. The client can enter a broken state requiring logout.

**Implication:** the native-request experiment must keep its referenced proxy alive and visible until normal cleanup.

### F-005 â€” Repeated battles are a separate acceptance criterion

A first battle can behave normally while a second battle in the same login enters an early finalization state. Every entry experiment therefore requires:

1. one fresh-login battle
2. one clean quit or victory
3. a second battle without relogging

## Open Questions

### Q-001 â€” What exact behavior did native-request entry add beyond Audrey-direct entry?

Known additions include client-generated geometry and a normal wild-request handshake. It is not yet known which of those additions are required for stability versus placement only.

### Q-002 â€” Can Audrey-direct entry reuse explicit battlefield geometry?

The workflow already verified a server-generated test arena and `SMSG_PET_BATTLE_FINALIZE_LOCATION`. The next direct-entry experiment should combine that geometry with Audrey's one-click synthetic opening.

### Q-003 - Why can repeated forfeits enter the final-acknowledgement path?

Repeated direct-entry testing established that the visible Forfeit action can produce the normal quit request followed by the final acknowledgement handshake.

The instant server teardown previously sent `SMSG_PET_BATTLE_FINISHED` and cleared state immediately on quit. Retail behavior instead allows the current round animation to finish before abandonment completes.

Verified sequence:

```text
1. Receive CMSG_PET_BATTLE_QUIT_NOTIFY.
2. Set ReadyForInput = false and Finalizing = true.
3. Wait 1800 ms for the current round animation.
4. Send SMSG_PET_BATTLE_FINAL_ROUND with Abandoned = true.
5. Accept MoveType = 4.
6. Accept CMSG_PET_BATTLE_FINAL_NOTIFY.
7. Send SMSG_PET_BATTLE_FINISHED and clear state.
```

This sequence is repeatably verified. Four consecutive direct-entry battles each completed one attack and forfeited without relogging or entering a stuck state.
### Q-004 â€” Which alternate wild-pet fixtures are valid in this client build?

A second visually distinct valid wild creature/species pair should be identified from loaded DB2 data. This will make world-proxy versus battle-renderer comparisons unambiguous.

## Disproven Entry-Flow Conclusions

### D-001 â€” The extra world snake is the player's summoned companion

Companion dismissal/restoration code did not run and did not affect the visible objects. Repeated observation identified the original Audrey-spawned proxy as the extra snake.

### D-002 â€” The proxy can be hidden cosmetically after initialization

Client-only object destruction did not remove the observed extra snake reliably and caused premature finalization on a subsequent battle.

### D-003 â€” The proxy can be consumed immediately after initialization

Server-side despawn caused unstable subsequent battle behavior. Keep the proxy until normal state cleanup.

### D-004 â€” Native-request entry proves Audrey cannot start a battle directly

Audrey-direct entry was already demonstrated. Native-request entry proves that the client can provide useful native geometry; it does not disprove server-directed entry.

### D-005 - Repeated battle entry was the cause of premature finalization

The failed state was reproduced after both native and direct entry, but disappeared once quit handling stopped sending `SMSG_PET_BATTLE_FINISHED` immediately. The root cause was incomplete forfeit teardown, not repeat battle entry or proxy visibility.
## Verified Direct Entry and Forfeit Repeatability

`PB-EXP-002` was manually validated as a proxy-free direct entry path.

Confirmed behavior:

- Audrey opens the shared stateful battle directly.
- The client accepts server-generated battlefield geometry.
- One attack applies the expected 30 reciprocal damage.
- Direct entry works repeatedly in the same login.
- Forfeit waits 1800 ms, sends `SMSG_PET_BATTLE_FINAL_ROUND` with `Abandoned = true`, receives `MoveType = 4`, receives final notify, sends finished, and clears state.
- Four consecutive attack-and-forfeit battles completed without relogging or a stuck UI.

One cosmetic message about a trapped pet being lost was observed once and remains unconfirmed. No journal or capture state was mutated by the server.
## Experiment Protocol

Before changing behavior, record:

- **Known:** facts already supported by logs or repeatable observation.
- **Unknown:** one precise question.
- **Prediction:** the exact visible or logged difference expected if the hypothesis is correct.

Run each experiment with this fixed sequence:

1. Fresh login.
2. Use Audrey's reset option.
3. Enable the 60-second trace when packet ordering matters.
4. Select exactly one experiment option.
5. Record world objects before interaction.
6. Enter the battle.
7. Wait for input readiness.
8. Perform the minimum action required by the experiment.
9. Quit or complete normally.
10. Repeat once without relogging when repeatability is relevant.
11. Run `get-logs`.
12. Update this workflow with the result before beginning another behavior experiment.

## Next Experiments

### EXP-ENTRY-002 â€” Restore Audrey-direct entry as a separate option

**Status:** Verified. Direct Audrey entry opens the shared stateful battle without a world proxy and remains repeatable across consecutive battles.

**Question:** Can the earlier one-click Audrey path use the already verified explicit battlefield geometry and current stateful battle engine?

**Prediction:** Audrey opens the battle directly with correct placement, no world proxy, normal round input, clean teardown, and a successful second battle.

Implementation notes:

- `PB-EXP-001` and `PB-EXP-002` call the same `WorldSession::StartPetBattleTest` opener.
- Native entry preserves client-provided geometry, proxy validation, and target placement.
- Direct entry generates geometry from the player's position and facing.
- Direct entry uses Audrey as the initial world GUID/creature source, matching the earlier proven direct fixture.
- Direct entry does not spawn or move a proxy creature.
- Both paths root and position the player and use identical opening packets and state initialization.

Do not remove `PB-EXP-001`. The direct and native paths must coexist in the harness for same-build comparison.

### EXP-FIXTURE-001 â€” Identify a visually distinct valid wild pet

Use loaded `BattlePetSpecies` data to select a species whose creature template exists and can carry `UNIT_NPC_FLAG_WILD_BATTLE_PET`.

### EXP-REPEAT-001 - Isolate second-battle premature finalization

**Status:** Resolved.

Repeated direct-entry battles proved that battle entry itself was stable. The stuck state occurred when forfeit teardown bypassed the abandoned final-round handshake. Delayed abandoned finalization resolved the failure.
## Current Limitations

- Native-request entry requires a visible world proxy and an additional right-click.
- The native proxy remains visible beside the client-rendered battle opponent.
- Forfeit currently uses a fixed 1800 ms animation window; production timing may eventually need to derive from round/effect timing.
- Only the first supported direct-damage DB2 ability shape is implemented.
- Alternate ability selections and broader effect execution remain unimplemented.
- Production battlefield placement still needs terrain, collision, slope, line-of-sight, and alternate-angle validation.

## Checkpoint Rule

When a significant pet-battle experiment completes:

1. Update this workflow.
2. Record the prediction, evidence, and exact observed behavior.
3. Promote only repeatable conclusions to Confirmed Facts.
4. Move failed assumptions into Disproven Entry-Flow Conclusions.
5. Keep unresolved interpretations in Open Questions.
6. Preserve working experiment options in Audrey's harness.
7. Build successfully.
8. Stage only the exact related files.
9. Create a focused Git commit when the implementation is worth retaining.

Do not commit a speculative interpretation as a verified protocol fact.
## PB-EXP-004 through PB-EXP-007: Periodic Damage and Stable Direct Arena

### Confirmed behavior

- The synthetic battle resolver supports one immediate direct-damage effect and an optional property-54 aura whose referenced ability contains one periodic direct-damage effect.
- Poison Fang (ability 152) deals immediate damage, applies server-authoritative Poisoned state, and deals periodic damage at the end of each round.
- A lethal immediate attack suppresses the opponent action and the end-of-round poison tick.
- The visible Poisoned aura remains deferred until its Dragonflight 10.2.7 round-effect wire contract is grounded by a real packet capture.
- The direct battle moves the player into a compact arena and restores the exact original position and orientation during shared battle cleanup after victory, forfeit, reset, or logout.

### Client scene initialization

Sending the pet-battle opening packets immediately after teleporting the player caused the client to build the battlefield at the player's old location. The reliable direct sequence is:

1. Compute the arena origin and participant positions.
2. Save the player's original position and orientation.
3. Teleport and root the player at the battle position.
4. Wait 500 ms so the client processes the relocation.
5. Send `SMSG_PET_BATTLE_FINALIZE_LOCATION`, `SMSG_PET_BATTLE_INITIAL_UPDATE`, and `SMSG_PET_BATTLE_FIRST_ROUND` in that order.
6. Send replacements-made after the normal settling interval.

The world target does not need to move, and the direct path does not require a temporary proxy creature.

### Duplicate opponent model

`PetBattleFullUpdate` has both scene-level NPC metadata and per-pet metadata. Populating all of these for a synthetic direct battle caused two client-rendered snakes:

- The opponent pet record produced the active snake that approaches and participates in combat.
- `NpcCreatureID` and `NpcDisplayID` produced a second stationary, unclickable scene NPC that disappeared during scene teardown.

For direct synthetic battles:

- `InitialWildPetGUID` is empty.
- `NpcCreatureID` is zero.
- `NpcDisplayID` is zero.
- The opponent pet record remains authoritative for creature and display information.

Native wild-pet battles retain their real proxy GUID and scene NPC metadata.

### Deferred follow-up slices

- Visible aura/debuff round-effect serialization
- Equal-speed turn-order tie breaking
- Accuracy and miss resolution
- Damage variance
- Critical hits
## PB-EXP-008: Speed-Ordered Combat Resolution

### Confirmed behavior

- Action order uses the active pets' raw speed state.
- The faster pet acts first.
- Equal speed uses an independent `urand(0, 1)` tie roll:
  - `0` means the player pet acts first.
  - `1` means the opponent pet acts first.
- Verified sequences were not alternating; observed sequences included `0,1,0,0,1` and `1,0,1,1,0`.
- `TurnInstanceID` follows resolved action order.
- A lethal first action suppresses the slower action.
- Poison remains an end-of-round effect unless a direct action already ended the battle.

### One-pet defeat lifecycle

- Either active pet reaching zero ends this one-pet test battle.
- Player death marks pet X `0`; opponent death marks pet X `3`.
- Final-round winner fields and health values match the actual result.
- Natural player defeat completes without surrender.
- Final acknowledgement finishes the battle, clears test state, unroots the player, and restores the exact original position and orientation.

### Accuracy-state semantics

`BattlePetState` ID `41` is an accuracy modifier, not the complete hit chance.

The ability DB2 effect already supplies base accuracy, such as `100` for Bite and Poison Fang. Sending state `41 = 100` caused the client to display `200%`.

The baseline fixture now sends accuracy modifier `0` for both sides while leaving DB2 accuracy authoritative.

### Deferred follow-up

- Actual hit and miss rolls
- Correct miss effect flags and client presentation
- Damage variance
- Critical-hit rolls
- Correct critical-hit effect flags and client presentation
## PB-EXP-009 through PB-EXP-011: Accuracy and Miss Resolution

### Grounded Dragonflight miss contract

The Dragonflight 10.2.7 client correctly interprets pet-battle effect flag `0x0002` as a miss.

Confirmed behavior:

- The client visibly reports `Miss`.
- The effect target still carries the current health value.
- Health remains unchanged.
- The round stays synchronized.
- Later actions continue normally.
- Finalization and exact player-position restoration remain healthy.

### PB-EXP-009: forced direct miss regression

Audrey action `+106` starts a direct battle with a one-shot forced player miss.

The first executed player action:

- Uses effect flag `0x0002`.
- Deals zero direct damage.
- Preserves opponent health.
- Consumes the one-shot regression flag.
- Suppresses dependent secondary effects.

A forced Poison Fang miss therefore does not create its poison aura.

This harness remains useful even when the natural ability accuracy is 100%.

### PB-EXP-010: direct attack accuracy

Direct attacks resolve independently for the player and opponent.

The current formula is:

`clamp(DB2 direct accuracy + caster accuracy modifier, 0, 100)`

Resolution:

- Roll `urand(1, 100)`.
- The action misses when the roll exceeds the clamped hit chance.
- Misses use effect flag `0x0002`.
- Misses deal zero damage.
- Missed attacks do not apply dependent effects such as Poison Fang's poison.
- Lethal-hit behavior and speed-ordered action suppression remain unchanged.

Confirmed baseline fixture:

- Bite base accuracy: `100`.
- Poison Fang direct base accuracy: `100`.
- Player accuracy modifier: `0`.
- Opponent accuracy modifier: `0`.
- Normal attacks therefore always hit.
- The forced-miss harness overrides the natural result for exactly one player action.

### PB-EXP-011: periodic poison accuracy

Audrey action `+107` starts a battle with a one-shot forced miss on the first poison tick.

Poison Fang's direct strike resolves normally and applies the server-side aura. Each periodic tick then resolves independently using:

`clamp(stored periodic DB2 accuracy + player accuracy modifier, 0, 100)`

Confirmed periodic behavior:

- A missed tick uses effect flag `0x0002`.
- A missed tick deals zero damage and preserves health.
- A missed tick still consumes one aura round.
- `CurrentRound` increments on every attempted tick.
- `RoundsRemaining` decrements on every attempted tick.
- Later ticks return to normal after the forced regression miss is consumed.
- Normal poison ticks deal the grounded damage value of `7`.

### Verified regression sequence

A confirmed forced periodic-miss run produced:

1. Poison Fang direct hit for `15`.
2. First poison tick: forced miss, `0` damage.
3. Aura advanced to current round `1` with `4` rounds remaining.
4. Second poison tick: normal hit for `7`.
5. Later ticks continued normally.
6. Battle input and finalization remained synchronized.

### Deferred follow-up

The following remain separate protocol and combat-formula work:

- Critical-hit flag validation
- Critical-hit chance resolution
- Critical damage multiplier
- Direct damage variance
- Periodic damage variance
- Dodge modifiers and level-difference accuracy penalties
- Family strong/weak damage flags and modifiers
## PB-EXP-012 and PB-EXP-013: Critical Hit Resolution

### Grounded Dragonflight critical contract

The Dragonflight 10.2.7 client correctly interprets pet-battle effect flag `0x0004` as a critical hit.

Confirmed behavior:

- The client visibly presents the attack as critical.
- Critical direct damage is multiplied by `1.5`.
- Bite deals `45` instead of its normal `30`.
- The effect target health matches the doubled damage.
- The round remains synchronized.
- Later non-critical attacks return to normal damage.
- Finalization and exact player-position restoration remain healthy.

### PB-EXP-012: forced critical regression

Audrey action `+108` starts a direct battle with a one-shot forced player critical.

The first successful player direct attack:

- Uses effect flag `0x0004`.
- Multiplies final direct damage by `1.5`.
- Consumes the one-shot forced-critical state.
- Returns to normal critical resolution on later attacks.

Misses take precedence over criticals. A missed attack cannot also be critical.

When a critical attack is lethal, the packet combines:

- Critical flag `0x0004`
- Lethal hit flag `0x1000`

### PB-EXP-013: natural direct criticals

Natural critical rolls now resolve independently for player and opponent direct attacks.

Resolution:

- Crit chance comes from each active pet's stored critical-chance state.
- The chance is clamped to `0-100`.
- Roll `urand(1, 100)`.
- A successful hit is critical when the roll is less than or equal to the clamped crit chance.
- Critical direct damage is multiplied by `1.5`.
- Critical effects use flag `0x0004`.
- Misses remain authoritative and suppress critical resolution.

The current test fixture exposes:

- Player crit chance: `5`
- Opponent crit chance: `5`

This is a protocol fixture, not a final balance decision. A 5% chance means roughly one critical per twenty successful attacks on average, so many short battles will have none.

### Verified natural critical sequence

A confirmed normal direct battle produced:

1. Player crit chance `5`, roll `46`: no critical, `30` damage.
2. Player crit chance `5`, roll `4`: critical, `45` damage.
3. Player crit chance `5`, roll `6`: no critical, `30` damage.
4. Opponent crit rolls were also evaluated independently and remained non-critical in that run.
5. Battle input and finalization remained synchronized.

### Deferred follow-up

The following remain separate combat-formula work:

- Periodic critical eligibility
- Periodic critical chance and flags
- Direct damage variance
- Periodic damage variance
- Family strong and weak modifiers
- Dodge modifiers
- Level-difference accuracy penalties
- Final balancing of baseline critical chances
## PB-EXP-014: Direct Damage Variance

### Corrected critical multiplier

The critical-hit wire contract remains confirmed:

- Critical flag: `0x0004`
- Client presentation: critical hit
- Misses take precedence over criticals

The direct critical multiplier was corrected from the earlier experimental `2.0` value to the grounded pet-battle value of `1.5`.

For the level-1 Bite fixture:

- Normal unvaried damage: `30`
- Unvaried critical damage: `45`

The forced-critical Audrey regression remains action `+108`.

### Direct damage variance

Successful player and opponent direct attacks now roll independent damage variance from `90` through `110` percent.

The calculation order is:

1. Resolve hit or miss.
2. Calculate power-scaled base direct damage.
3. Roll direct variance with `urand(90, 110)`.
4. Apply integer percentage scaling.
5. Apply the `1.5` critical multiplier if the attack is critical.
6. Clamp resulting health at zero.
7. Emit miss, critical, and lethal flags as applicable.

For Bite with base direct damage `30`, normal non-critical results range from:

- `27` at `90%`
- through
- `33` at `110%`

Integer arithmetic truncates fractional results.

### Audrey maximum-variance regression

Audrey action `+109` starts a one-shot maximum-variance test.

The first successful player direct attack:

- Forces variance to `110%`.
- Suppresses a natural critical for that one attack.
- Leaves forced miss and forced critical modes independent.
- Consumes the one-shot maximum-variance state.

A Bite in this mode deterministically deals `33`, moving the opponent from `145` to `112`.

Later attacks return to normal random variance.

### Critical and variance interaction

Variance is applied before the critical multiplier.

A verified opponent critical produced:

- Base direct damage: `30`
- Variance: `94%`
- Varied damage after integer truncation: `28`
- Critical multiplier: `1.5`
- Final damage: `42`

This confirms the current integer order:

`floor(baseDamage * variancePercent / 100) * 3 / 2`

### Lethal action suppression

If the faster first action defeats the slower pet, the slower action is not executed.

The round log therefore leaves the suppressed action's diagnostic fields at their initialized values. This is expected and preserves the previously grounded speed-ordering lifecycle.

### Deferred follow-up

The following remain separate work:

- Periodic poison damage variance
- Periodic critical eligibility
- Family strong and weak damage modifiers
- Dodge modifiers
- Level-difference accuracy penalties
- Broader combat-state modifiers
## PB-EXP-015 and Shared Damage Resolution

### PB-EXP-015: periodic poison variance

Periodic poison ticks now use the same `90-110%` damage variance range as direct damage.

The current Poison Fang fixture resolves:

- Effect base damage: `5`
- Power-scaled base damage: `7`
- Final tick damage after variance: `6` or `7`

Audrey action `+110` starts a deterministic minimum-poison-variance regression.

The first successful poison tick:

- Forces variance to `90%`.
- Produces exactly `6` damage from a power-scaled base of `7`.
- Consumes the one-shot minimum-variance state.
- Leaves later poison ticks on normal random variance.

A confirmed run produced:

- Forced `90%` tick: `6`
- Natural `97%` tick: `6`
- Natural `110%` tick: `7`
- Natural `92%` tick: `6`

Aura duration continued to advance once per attempted tick.

### Shared damage resolver

Direct player attacks, direct opponent attacks, and periodic poison ticks now use one shared damage calculation pipeline.

`ResolvePetBattleDamage` owns:

1. Power scaling
2. Damage variance
3. Optional critical eligibility
4. Natural critical rolls
5. Forced critical handling
6. Forced variance handling
7. Critical multiplication
8. Integer rounding order

The resolver returns structured diagnostics:

- Power-scaled base damage
- Variance percentage
- Critical chance
- Critical roll
- Critical result
- Final damage

Effect-specific code still owns:

- Accuracy and miss resolution
- Health application
- Packet construction
- Miss, critical, and lethal flags
- Aura ownership
- Aura duration
- Turn ordering
- Battle finalization

This separation prevents the core damage formula from being reimplemented for every damaging ability while preserving different effect behaviors.

### Current resolver behavior

Direct damage calls enable criticals.

Periodic poison currently calls the resolver with criticals disabled.

Variance is applied before the critical multiplier:

`floor(powerScaledDamage * variancePercent / 100) * 3 / 2`

when the result is critical.

Forced regression controls remain available:

- `+106`: forced player direct miss
- `+107`: forced poison tick miss
- `+108`: forced player direct critical
- `+109`: forced player maximum direct variance
- `+110`: forced minimum poison variance

### Verified lifecycle behavior

The shared resolver refactor preserved:

- Player and opponent direct variance
- Player and opponent natural criticals
- Forced critical behavior
- Deterministic direct maximum variance
- Deterministic poison minimum variance
- Periodic aura duration
- Lethal action suppression
- Victory and defeat finalization
- Exact player-position restoration

If the first action defeats the opposing pet, later direct and periodic actions are correctly suppressed.

### Deferred follow-up

The following remain separate work:

- Determine whether periodic effects may critically strike
- Family strong and weak modifiers
- Dodge modifiers
- Level-difference accuracy penalties
- Damage buffs and debuffs
- Healing resolution
- Percent-health and fixed-damage effects
- Generic effect dispatch beyond the current direct and poison fixtures
## PB-EXP-016: Generic Effect Resolution

### PB-EXP-016A: generic periodic-aura state

The pet-battle session state no longer stores poison-specific periodic fields.

The previous fields:

- `OpponentPoisonAuraInstanceID`
- `OpponentPoisonAbilityID`
- `OpponentPoisonEffectID`
- `OpponentPoisonStateID`
- `OpponentPoisonBaseDamage`
- `OpponentPoisonAccuracy`
- `OpponentPoisonRoundsRemaining`
- `OpponentPoisonCurrentRound`

were replaced with one generic `PetBattlePeriodicAuraState`.

The generic record stores:

- Aura instance ID
- Aura ability ID
- Periodic effect ID
- State ID
- Base damage
- Accuracy
- Rounds remaining
- Current round

It also owns:

- `IsActive()`
- `Clear()`

The current Poison Fang fixture uses this generic record without behavior changes.

### PB-EXP-016B: ordered resolved-effect list

`PetBattleResolvedAbility` no longer exposes fixed direct-damage and periodic-aura member fields.

Each resolved ability now contains an ordered list of `PetBattleResolvedEffect` records.

Current supported effect types:

- `DirectDamage`
- `ApplyPeriodicDamageAura`

A resolved effect may contain:

- Effect type
- DB2 effect ID
- DB2 order index
- Base damage
- Accuracy
- Aura ability ID
- Aura duration
- Periodic effect ID
- State ID
- State value

`FindResolvedEffect` performs typed lookup for execution.

### DB2 resolution behavior

The resolver now iterates through an ability's ordered DB2 effects.

Supported DB2 interpretations are currently:

1. Property `24`, immediate mode:
   - Resolved as `DirectDamage`
2. Property `54`, supported periodic-aura application:
   - Resolves the referenced aura ability
   - Validates its periodic damage effect
   - Resolves the aura state marker
   - Produces `ApplyPeriodicDamageAura`

Unsupported effects reject the ability before consuming the round.

A currently supported cast must still contain direct damage. This remains a temporary execution constraint, not a permanent model limitation.

### Execution behavior

Player and opponent direct attacks now execute from typed `DirectDamage` records.

Poison Fang aura application executes from an `ApplyPeriodicDamageAura` record.

The active periodic tick continues to use:

- Generic periodic-aura state
- Shared damage resolution
- Independent accuracy
- Independent variance
- Existing packet and lifecycle behavior

Packet emission remains effect-specific in this pass. The change generalizes the resolved ability model and periodic state without combining packet construction into the same refactor.

### Verified regression behavior

The combined PB-EXP-016 changes preserved:

- Bite direct damage
- Bite animation
- Opponent Bite
- Poison Fang direct damage
- Poison Fang aura application
- Periodic effect `622`
- Deterministic first tick of `6`
- Natural later ticks of `6` or `7`
- Aura round tracking
- Lethal action suppression
- Surrender
- Final acknowledgement
- State cleanup
- Exact player-position restoration

A verified Poison Fang cast resolved:

- Direct effect: `314`
- Aura application effect: `315`
- Periodic effect: `622`

### Architecture boundary

PB-EXP-016 separates three concerns:

1. DB2 ability interpretation produces ordered generic effects.
2. Effect-specific execution applies damage or stores an aura.
3. Shared damage resolution handles the common formula.

This prevents ordinary damaging abilities from requiring their own fixed fields in the resolved-ability model.

### Deferred follow-up

The following remain separate work:

- Generic effect iteration during execution
- Generic packet-effect construction
- Multiple effects of the same type
- Abilities without direct damage
- Multiple simultaneous periodic auras
- Opponent ability selection
- Healing
- Buffs and debuffs
- Family modifiers
- Dodge and level-based accuracy
- Stuns, swaps, shields, and weather
## PB-EXP-017A: Shared Damage Packet Emission

Player direct damage, opponent direct damage, and periodic damage previously built equivalent pet-health packet effects independently.

PB-EXP-017A introduces `AppendPetBattleHealthEffect` as the shared packet-construction path.

The helper owns:

- Ability effect ID
- Miss flag `0x0002`
- Critical flag `0x0004`
- Lethal flag `0x1000`
- Source aura instance ID
- Turn instance ID allocation
- Caster PBOID
- Target pet index
- Target health
- Common pet-health target construction

The helper returns the emitted flags for diagnostics that need to verify the exact packet bitmask.

### Callers

The shared emitter is now used by:

- Player direct damage
- Opponent direct damage
- Periodic damage ticks

Death-state packet construction remains separate because it emits a state target rather than a pet-health target.

### Preserved behavior

The refactor preserved:

- Player direct effect IDs
- Opponent direct effect IDs
- Periodic effect `622`
- Periodic aura instance ID
- Player and opponent caster/target PBOIDs
- Miss, critical, and lethal flag composition
- Turn-instance ordering
- Embedded target health
- Lethal action suppression
- Final acknowledgement
- State cleanup
- Exact player-position restoration

### Source cleanup

PB-EXP-017A also repaired two malformed boundaries left by earlier scripted transforms:

- The anonymous namespace now closes on separate, correctly formatted braces.
- `PetBattleTestState` now closes on a separate line after `OpponentPeriodicAura`.

### Architecture boundary

PB-EXP-017A centralizes only packet emission for pet-health effects.

It does not yet:

- Iterate all resolved ability effects during execution
- Dispatch multiple effects of the same type
- Remove the direct-effect requirement
- Support multiple simultaneous periodic auras
- Generalize death-state or non-health packet targets

## PB-EXP-017B: Ordered Generic Effect Execution

### Execution model

- `PetBattleResolvedAbility::Effects` now executes in stored DB2 order.
- Player and opponent actions use one shared local generic executor.
- Dispatch uses `PetBattleResolvedEffectType`.
- `DirectDamage` and `ApplyPeriodicDamageAura` are the currently supported execution types.
- `FindResolvedEffect` was removed.
- `PetBattleAbilityExecutionResult` preserves action diagnostics.
- For abilities with multiple direct effects, the diagnostic snapshot describes the most recently executed direct effect, while execution itself remains ordered.

### Preflight guarantee

- Both resolved abilities are validated before any round mutation.
- Preflight occurs before:
  - health snapshots
  - round packet construction
  - forced regression consumption
  - health mutation
  - packet-effect append
  - `TurnInstanceID` allocation
- Player abilities may currently contain:
  - `DirectDamage`
  - `ApplyPeriodicDamageAura`
- Opponent abilities currently support only:
  - `DirectDamage`
- Unknown effect types and unsupported opponent aura effects reject before execution.
- Each supported ability must still contain at least one direct-damage effect.

### Direct-damage behavior

- Direct effects execute one by one in stored order.
- Each effect independently resolves:
  - accuracy
  - hit roll
  - damage variance
  - critical chance and roll
  - health reduction
  - packet emission
- Forced player miss, forced critical, and forced maximum variance apply only to the first player direct-damage effect and are consumed exactly once.
- A lethal direct effect stops later effects in that action.
- A lethal first actor suppresses the slower pet's action.

### Periodic-aura behavior

- Poison Fang's property-54 aura application executes after its direct effect.
- The aura applies only when:
  - a preceding direct effect executed
  - that preceding direct effect hit
  - the target survived
- The existing single `OpponentPeriodicAura` state remains authoritative.
- Visible aura/debuff icon serialization is still not implemented.
- "Aura applied" currently means server-side periodic state was created successfully.

### Verified runtime behavior

Validated Poison Fang sequence:

- Ability: `152`
- Direct effect: `314`
- Aura-application effect: `315`
- Periodic effect: `622`
- Direct damage in the observed run: `15`
- `auraApplied=true`
- Aura instance: `1`
- Forced first periodic tick: `6`
- Later observed ticks: `6`, `7`, and `6`

Also validated:

- Normal Bite remained healthy.
- Forced critical Bite remained healthy.
- Opponent direct criticals remained healthy.
- Ordered Poison Fang execution remained healthy.
- Lethal first-action suppression remained healthy.
- Final acknowledgement, state cleanup, and exact position restoration remained healthy.
- Build and runtime executable hashes matched.
- No visible poison aura icon appeared, which is expected because visible aura serialization remains deferred.

### Remaining limitations

- `ResolvePetBattleAbility` still requires at least one direct-damage effect.
- Opponent ability remains hardcoded to Bite `110`.
- Only one opponent periodic aura can be active.
- Multiple simultaneous auras are not implemented.
- Healing, buffs, debuffs, shields, swaps, weather, and other effect types remain unsupported.
- Diagnostics retain only the latest direct-effect snapshot for multi-direct abilities.
