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
