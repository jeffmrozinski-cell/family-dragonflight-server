# 0002 Routing Test Result â€” Unit reset / leash / evade

## Question

```text
Why do units reset, evade, or return home too aggressively during local Dragonflight gameplay?
```

## First Answer

The first investigation should not start with a blind search across all TrinityCore.

Start with this shortlist:

1. `src/server/game/Entities/Creature/Creature.cpp`
2. `src/server/game/AI/CreatureAI.cpp`
3. `src/server/game/AI/CreatureAI.h`
4. `src/server/game/AI/ScriptedAI/ScriptedCreature.cpp`
5. `src/server/game/AI/SmartScripts/SmartAI.cpp`
6. `src/server/game/Movement/MotionMaster.cpp`
7. `src/server/game/Movement/MovementGenerators/HomeMovementGenerator.cpp`
8. `src/server/game/Movement/MovementGenerators/TargetedMovementGenerator.cpp`
9. `src/server/game/Movement/PathGenerator.cpp`
10. `src/server/game/Combat/ThreatManager.cpp`
11. `src/server/game/Combat/CombatManager.cpp`
12. `src/server/game/Entities/Unit/Unit.cpp`
13. `src/server/game/Maps/Map.cpp`
14. `src/server/game/Maps/TerrainMgr.cpp`
15. `src/server/game/Grids/GridNotifiers.cpp`
16. `src/server/scripts/ExilesReach/zone_exiles_reach.cpp`

## Why this shortlist

The keyword scan found the heaviest generic hits in:

- `World.cpp`
- `Unit.cpp`
- `PathGenerator.cpp`
- `MotionMaster.cpp`
- `Creature.cpp`
- `TerrainMgr.cpp`
- `Map.cpp`
- `SmartAI.cpp`
- `ThreatManager.cpp`

`World.cpp` has the most hits, but it is probably noisy because it contains broad configuration and startup behavior. It should be checked for config knobs, not treated as the core reset implementation.

The high-value flow is probably:

```text
Creature enters combat
â†’ threat/combat state changes
â†’ AI decides whether to keep fighting or evade
â†’ movement/pathing tries chase/home movement
â†’ map/grid/pathing state may make the target unreachable or invalid
â†’ creature returns home or enters evade mode
```

Because the observed issue happened in Exile's Reach, `src/server/scripts/ExilesReach/zone_exiles_reach.cpp` is a special local suspect. It may contain zone-specific logic that interacts with generic evade, movement, or quest scripting.

## Current Hypothesis

The issue is likely one of these:

1. Missing or incomplete mmap/vmap/pathing data causes chase/path generation to fail, so the creature gives up and returns home.
2. Generic evade logic decides the target is unreachable, invalid, too far, or out of allowed combat bounds.
3. Threat/combat state is getting cleared unexpectedly.
4. Exile's Reach scripting forces or contributes to reset behavior for that elite or encounter.
5. Grid/map visibility or object relocation makes the player/creature relationship invalid during combat.

## Next Investigation Step

Inspect the concrete call chain around:

```text
EnterEvadeMode
MoveTargetedHome
HomeMovementGenerator
MotionMaster
PathGenerator
ThreatManager
Creature::Update / Creature::AIUpdate / combat reset routines
```

Then check whether Exile's Reach has creature-specific behavior for the elite involved in the observed reset issue.

## Result

The routing docs successfully narrowed the investigation from the full TrinityCore tree to a small set of core files plus one zone-specific script.
