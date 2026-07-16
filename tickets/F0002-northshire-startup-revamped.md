# F0002 - Replace the Northshire Opening with an Interior Training and Wolf-Defense Sequence

## Summary

Replace the current human starting experience in Northshire with an initial vertical slice of the redesigned opening.

New human characters should begin inside Northshire Abbey rather than outside near Marshal McBride. The player can interact with a relocated NPC, experiment with combat-control trinkets in a training area, and then persuade the guards to open the abbey doors.

Opening the doors triggers an aggressive wolf attack outside the abbey. After the immediate assault is defeated, the player can eliminate the remaining aggressive wolves around the area. The existing population of wolves should be reduced or replaced so the world visibly changes after the invasion is resolved.

The implementation should proceed directly toward the intended experience rather than creating unrelated proof-of-concept locations, NPCs, quests, or objects.

## Goals

* Prove that the human starting experience can be substantially altered.
* Establish the intended Northshire starting location and initial NPC arrangement.
* Prove that custom quests can be granted and advanced through player actions.
* Prove that interactive world objects and custom items can participate in the quest flow.
* Prove that dialogue can trigger a scripted world event.
* Prove that existing creature populations can be removed or replaced.
* Produce a playable vertical slice that can be expanded and polished in a later ticket.

## Out of Scope

* Final dialogue and narrative polish.
* Final trinket names, icons, balance, or visual effects.
* Final training encounter balance.
* Full multiplayer phasing or individualized event handling unless required to prevent the implementation from breaking.
* Daily respawn behavior for the final neutral wolf population.
* Final population and ecosystem tuning.
* Full failure recovery and event reset polish beyond what is necessary to make the vertical slice repeatable.

## Acceptance Criteria

### AC-01: Human characters start inside Northshire Abbey

A newly created human character begins inside Northshire Abbey at the intended opening location rather than at the current outdoor starting position.

The starting orientation should direct the player toward the initial training area, NPC, or other obvious point of interest.

Existing non-human starting locations must remain unchanged.

### AC-02: The initial quest NPC is positioned inside the abbey

An appropriate existing NPC, initially expected to be Marshal McBride unless implementation constraints justify another choice, is moved or recreated inside Northshire Abbey near the playerâ€™s starting location.

The NPC must be reachable immediately after character creation.

The NPC must no longer depend on the player first traveling outside to begin the new opening sequence.

### AC-03: The NPC offers a new custom starting quest

The relocated NPC offers a new custom quest associated with the interior training sequence.

The quest may use placeholder text during this ticket, but it must clearly identify the training area or training target as the next point of interaction.

The quest must be stored and loaded correctly across logout and server restart.

### AC-04: A training target is available inside the abbey

A hostile or attackable training target is placed in the intended training area.

The target must be safe to fight inside the abbey without pulling unrelated NPCs or causing unintended guard behavior.

The target must reset after combat ends, the player leaves the training area, or the player is defeated.

The target may use placeholder combat behavior during the first implementation, but it must support testing the custom trinkets and quest-credit behavior.

### AC-05: An interactive chest is placed in the training area

A new chest or equivalent interactive world object is placed near the training target.

The chest must be visibly and physically accessible to the player.

Interacting with the chest grants the intended test items without requiring a server administrator to manually add them.

The object must not permanently deny later characters access because another player has already used it.

### AC-06: The chest grants the first combat-control trinket

The chest grants a trinket that slows a target for approximately five seconds.

The trinket should have an initial cooldown of approximately thirty seconds.

The exact duration, cooldown, item name, icon, and spell effect may be adjusted later, but the item must be usable in combat and must apply a detectable slowing effect to the training target.

### AC-07: The chest grants the knockback trinket

The chest grants a second trinket that launches the target backward by a short distance.

The knockback must visibly reposition the training target when sufficient space is available.

The item should not permanently break the targetâ€™s pathing or leave it unable to reset.

The exact distance, cooldown, item name, icon, and spell effect may remain provisional during this ticket.

### AC-08: Training progress can be detected without requiring a rigid walkthrough

The game records when the player successfully uses the slow trinket against the training target.

The game records when the player successfully uses the knockback trinket against the training target.

The player is not required to perform the actions in a fixed order.

The player is not required to wait for step-by-step instructional dialogue before experimenting with the chest, trinkets, or target.

### AC-09: A knowledgeable player can bypass unnecessary instruction

A player who obtains the trinkets and demonstrates the required actions before following the expected quest dialogue can still receive the appropriate quest credit.

When the player next speaks to the trainer, the trainer recognizes that the required actions have already been completed.

The player must not be forced to repeat the training solely because the quest was not formally started before the actions occurred.

### AC-10: Quest credit can be granted for actions performed before quest acceptance

The implementation proves that a player action can satisfy or record progress for a quest that has not yet been accepted.

At minimum, successful use of the training trinkets against the training target must be recordable before the associated quest is formally active.

After the player accepts or discusses the quest with the NPC, previously completed qualifying actions are recognized.

The implementation must avoid granting unrelated characters or future characters automatic completion without performing the required actions.

### AC-11: The training quest can be completed through demonstrated competence

Once the player has successfully demonstrated the required trinket interactions, the training quest can be completed through the NPC.

The NPC should provide a brief acknowledgment that the player understands the tools.

Placeholder dialogue is acceptable, but the flow must not present the training as an unavoidable scripted sequence.

### AC-12: The abbey door guard blocks an unconfirmed exit

A guard positioned at or near the abbey exit initially warns the player that it is dangerous outside.

The guard must not open the doors automatically when the player approaches.

The player must be given a dialogue option asserting that they are ready to leave.

### AC-13: The player must confirm the decision to open the doors

After the player first insists that they are ready, the guard gives a second warning.

The player must confirm a second time before the doors are opened.

The confirmation dialogue must make it clear that opening the doors will expose the defenders to the wolves outside.

Completing the training may alter the guardâ€™s dialogue, but training completion must not be the only possible way to request the doors be opened unless later implementation constraints require it.

### AC-14: Opening the abbey doors triggers the wolf-defense event

The wolf event begins from the playerâ€™s confirmed interaction with the guard rather than from merely accepting a quest.

The event should not begin while the doors remain closed.

The triggering player must receive clear visual or behavioral feedback that opening the doors caused the attack to begin.

The event must not repeatedly create additional wolf groups from repeated dialogue while the same event is already active.

### AC-15: A small aggressive wolf assault spawns outside the abbey

For the initial vertical slice, opening the doors spawns a reduced test wave of aggressive wolves outside the abbey.

The test wave may contain fewer than the final intended five charging wolves, but it must be sufficient to prove that the event can dynamically create hostile creatures.

The wolves must immediately behave as an active threat rather than standing passively near the defenders.

### AC-16: Abbey guards participate in the defense

At least one abbey guard must engage the attacking wolves during the vertical slice.

The player must be able to fight alongside the guards.

The guards must not instantly eliminate the entire test wave before the player can meaningfully participate.

The event must not permanently kill or disable required starting-zone NPCs.

### AC-17: Training tools remain useful during the wolf event

The slow trinket can be used against at least one attacking wolf.

The knockback trinket can be used against at least one attacking wolf.

The event must not make the newly taught tools categorically unusable through universal immunity or incompatible creature behavior.

Exact combat balance may remain provisional.

### AC-18: Defeating the initial wolf wave advances the opening sequence

When all wolves in the initial assault are defeated, the event records successful defense of the abbey entrance.

The player receives appropriate quest or event credit.

The doors and guards transition into a stable post-assault state rather than continuing to behave as though the wave is still active.

### AC-19: Existing nearby hostile wolves are removed or suppressed

The current hostile wolf population immediately surrounding Northshire Abbey is removed, disabled, or replaced where it conflicts with the redesigned opening.

Wolves should no longer appear to stand harmlessly beside guards while simultaneously being described as an imminent invasion.

The change must avoid unintentionally removing unrelated wolves from distant regions.

### AC-20: Remaining aggressive wolves are added around Northshire

A small population of aggressive wolves is placed or spawned in intentional locations around the nearby forest and roads.

These wolves represent the remaining threat after the immediate gate assault.

Their placement should make them appear to be stalking, circling, feeding, or otherwise threatening the area rather than evenly distributed as idle quest targets.

Placeholder placements are acceptable during the vertical slice, but the population must be technically separate from the initial assault wave.

### AC-21: Defeating the remaining aggressive wolves completes the prototype sequence

The player can locate and defeat the remaining aggressive wolves after the gate assault.

Defeating the required wolves grants completion credit for the wolf-defense sequence.

The player must not be required to kill unrelated neutral wildlife to complete the objective.

The exact final count may remain provisional, but the implementation should support expanding the sequence to five attacking wolves and seven remaining aggressive wolves.

### AC-22: A reduced neutral wolf population can remain in the area

After the aggressive wolves are removed, a smaller population of neutral wolves may remain or be added to the surrounding forest.

Neutral wolves must not count toward the aggressive-wolf objective.

The resulting area should visibly differ from its pre-event state: fewer wolves overall, no immediate invasion, and a surviving natural wildlife population.

Daily respawn and long-term ecosystem behavior may be completed in a later ticket.

### AC-23: The vertical slice can be reset and tested repeatedly

A developer or tester can repeat the opening sequence without recreating the database or manually repairing the character after every attempt.

At minimum, documented test steps must exist for resetting the relevant quest state, event state, spawned wolves, and training progress.

If the event automatically resets after failure or abandonment, it must not duplicate NPCs, wolves, objects, or quest credit.

### AC-24: The implementation supports a clean follow-up polish pass

Temporary IDs, scripts, database records, and configuration changes are organized so they can be expanded without replacing the entire implementation.

Placeholder dialogue, counts, positions, and balance values are clearly identified.

The implementation should support later additions including:

* Final training-target behavior and telegraphed attacks.
* Three defending guards.
* Five wolves in the initial charge.
* Seven aggressive wolves remaining outside.
* Improved environmental placement and behavior.
* Final dialogue.
* Failure and retreat handling.
* Per-player or group-aware event behavior.
* Daily neutral-wolf respawning.
* Persistent post-event world-state polish.

## Validation

The ticket is complete when a newly created human character can:

1. Spawn inside Northshire Abbey.
2. Interact with the relocated starting NPC.
3. Obtain the slow and knockback trinkets from a chest.
4. Demonstrate both trinkets against a training target in any order.
5. Receive credit even when the actions occurred before formally accepting the associated quest.
6. Convince the guard, through a two-step confirmation, to open the abbey doors.
7. Trigger and help defeat an aggressive wolf assault.
8. Hunt and defeat the remaining aggressive wolves.
9. Observe a reduced, non-hostile wolf population afterward.
