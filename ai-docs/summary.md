# AI Docs Root Summary

## Purpose

This folder contains AI navigation summaries for `family-dragonflight-server`.

The structure should mirror the project/source tree where useful. Each `summary.md` should help route future questions to the right files, systems, and search terms.

## Current Coverage

| Area | Status | Notes |
|---|---:|---|
| project root | started | Master project summary exists at `project-summary.md`. |
| server/TrinityCore | unexplored | Source tree absorbed from TrinityCore Dragonflight branch. |
| CascLib/extractors | known trail | Current local patches exist; see `docs/upstream/`. |
| auth/login/realm | known trail | Login works via hosts override and realm Region=2. |
| Exile's Reach/mmaps | known issue | Missing mmap logs observed for map 2175. |
| threat/aggro/leash | unexplored | First gameplay investigation target. |
| playtest observability | planned | See Ticket 0003. |

## Summary Format

Each directory summary should include:

- Purpose
- Important files/subdirectories
- Known decisions/fixes
- Search terms
- Open questions
- Explored/unexplored status


# AI Documentation Routing

## Purpose

This folder is the AI routing layer for the family Dragonflight server project.

The goal is not to summarize the entire codebase. The goal is to create durable trails that help future AI sessions answer project questions without rediscovering the source tree from scratch.

## Current Trail

- `server/TrinityCore/summary.md` â€” TrinityCore routing entrypoint.
- `server/TrinityCore/src/summary.md` â€” source tree routing.
- `server/TrinityCore/src/server/game/summary.md` â€” gameplay server routing.

## First Routing Test

Question:

```text
Why do units reset, evade, or return home too aggressively during local Dragonflight gameplay?
```

Current answer:

Start with the creature evade/reset stack, then the movement/pathing stack, then the Exile's Reach zone script because the observed issue happened there.
