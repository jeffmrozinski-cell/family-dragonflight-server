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

## Current Test Path

The current test begins through Audrey Burnhep:

```text
Creature entry: 63596
Gossip action: GOSSIP_ACTION_INFO_DEF + 100
```

The player must have an unlocked battle-pet slot 0 containing a valid pet.

The current test opponent is:

```text
Species: 75
Creature: 7565
Display: 1206
```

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
- `CMSG_PET_BATTLE_FINAL_NOTIFY` sends `SMSG_PET_BATTLE_FINISHED` only when the server is already finalizing.
- A normal quit/forfeit sends the finished packet and clears battle state without entering the victory path.

Verified outcomes:

- Five-round lethal battle: clean victory animation, victory music, final notify, and state cleanup.
- Manual forfeit after round 3: expected forfeit behavior and state cleanup at player/opponent health 55.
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
## Current Experiment

When the handler receives the verified first cast (`MoveType=1`, `AbilityID=110`, `Round=0`), send an empty `SMSG_PET_BATTLE_ROUND_RESULT` for round 1 with `NextPetBattleState=2`.

Do not synthesize damage, health changes, cooldowns, or effects yet.

The experiment only tests whether the client:

1. Accepts the round-result packet.
2. Completes the selected action visually.
3. Re-enables input for the next round.
4. Sends a subsequent cast with `Round=1`.
## Current Limitations

- Attack remains disabled in the latest documented test
- No confirmed input from an enabled attack
- Only one level-1 ability currently resolves
- Alternate ability selections are not implemented
- First-round effect semantics remain unverified
- Persistent encounter ownership and state are not modeled
- Opponent actions and round resolution are not implemented

## Checkpoint Rule

When a significant pet-battle fact is verified:

1. Update this workflow.
2. Record the evidence and exact observed behavior.
3. Move failed assumptions into the disproven section.
4. Keep unresolved interpretations in the current experiment section.
5. Build successfully.
6. Stage only the exact related files.
7. Create a focused Git commit.

Do not commit a speculative interpretation as a verified protocol fact.
