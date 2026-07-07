# server/TrinityCore/src/server/scripts

## Routing Summary

The `scripts` tree contains zone, dungeon, boss, quest, and NPC-specific behavior.

For the reset/leash/evade trail, scripts are not the first generic place to inspect, but they become important when the issue happens in a known zone or with a known NPC.

The keyword scan found `src/server/scripts/ExilesReach/zone_exiles_reach.cpp` in the top hit list. Because the observed reset issue happened in Exile's Reach, that file is part of the first investigation shortlist.

## First Trail Relevance

Inspect this area after the generic evade/movement stack, especially if the problematic creature is defined or controlled by the Exile's Reach script.
