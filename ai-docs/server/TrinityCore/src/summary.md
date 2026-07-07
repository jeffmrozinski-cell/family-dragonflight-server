# server/TrinityCore/src

## Routing Summary

The `src` tree contains the server source, scripts, tools, and supporting programs.

For gameplay debugging, the highest-value first route is usually:

```text
src/server/game
src/server/scripts
src/tools
```

For the reset/leash/evade trail:

- `src/server/game` contains generic creature, unit, AI, movement, combat, map, and grid behavior.
- `src/server/scripts` may contain zone-specific or NPC-specific overrides.
- `src/tools` contains map/vmap/mmap extraction and generation tools that can affect pathing behavior indirectly.
