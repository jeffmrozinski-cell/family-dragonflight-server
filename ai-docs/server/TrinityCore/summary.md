# TrinityCore AI Routing Summary

## Current First Trail

Question:

`	ext
Why do units reset, evade, or return home too aggressively during local Dragonflight gameplay?
`

## Captured Source Inventory

- docs/source-inventory/0002-trinitycore-tree.txt
- docs/source-inventory/0002-focused-file-list.txt

## First-Pass Routing Hypothesis

Likely relevant areas:

- src/server/game/AI â€” creature AI, evade behavior, scripts, combat AI decisions.
- src/server/game/Movement â€” motion generators, pathing, home movement, follow/chase behavior.
- src/server/game/Maps â€” map state, visibility, instance/grid context, creature relocation.
- src/server/game/Grids â€” object loading/unloading and grid visibility.
- src/server/game/Entities/Creature â€” creature state, home position, respawn, evade/reset routines.
- src/server/game/Entities/Unit â€” combat state, threat, unit state flags, movement/combat interactions.
- src/server/game/Combat â€” threat/combat manager behavior if present.
- src/server/scripts â€” scripted overrides for specific NPCs or zones.
- src/tools/*extractor* and src/tools/*mmaps* â€” generated map/vmap/mmap data pipeline, especially if missing mmaps affect pathing.

## Next Step

Review the focused file list and create directory-level summaries only for directories that appear likely to contain reset/leash/evade behavior.
