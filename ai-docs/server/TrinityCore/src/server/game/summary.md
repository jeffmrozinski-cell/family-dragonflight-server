# server/TrinityCore/src/server/game

## Routing Summary

The `game` tree contains the core gameplay server systems.

For the current reset/leash/evade investigation, route in this order:

1. `Entities/Creature` â€” creature state, home position, death/respawn, evade/reset behavior.
2. `AI` â€” `EnterEvadeMode`, scripted AI hooks, SmartAI, and creature behavior decisions.
3. `Movement` â€” `MotionMaster`, home movement, chase/follow movement, and path generation.
4. `Combat` â€” threat and combat manager behavior.
5. `Entities/Unit` â€” shared combat/movement state.
6. `Maps` and `Grids` â€” terrain, visibility, object lifetime, map/grid loading, and relocation.

The source inventory for this trail lives under:

```text
docs/source-inventory/
```
