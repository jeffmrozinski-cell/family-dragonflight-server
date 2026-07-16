# T0002 - Establish AI documentation routing

## Summary

Create the initial AI documentation routing system for the `family-dragonflight-server` project.

The goal is not to fully document the entire TrinityCore source tree upfront. The goal is to blaze the first useful trail: use the current gameplay issue where units reset/leash/evade unexpectedly as the first routing test case, then create enough directory and file summaries for AI assistance to navigate toward likely relevant code.

This ticket also includes creating a project-specific launcher for the actively developed AI/dev VS Code plugin so it opens against this WoW server workspace.

## Context

The project now has a clean GitHub-backed baseline under:

```text
C:\Users\jmroz\OneDrive\Desktop\Projects\WoW Server Dragonflight
```

The TrinityCore source tree lives under:

```text
server\TrinityCore
```

The user is actively developing an AI/dev VS Code plugin rather than consuming it as a packaged extension. For this project, â€œinstall the pluginâ€ means creating a launcher/workflow that opens the plugin in a way that targets this WoW server workspace.

The first AI documentation routing use case is the current gameplay behavior where units reset, evade, or return home too aggressively. This may relate to pathing, movement, threat, leash distance, evade logic, grid visibility, missing mmaps, creature AI, or combat state transitions.

## Acceptance Criteria

* [ ] A project-specific launcher exists for opening the AI/dev VS Code plugin against this WoW server workspace.
* [ ] The launcher is documented in `project-summary.md` or an appropriate `docs/` file.
* [ ] A top-level source tree view is captured for `server/TrinityCore`.
* [ ] The captured tree view is used to identify directories most likely relevant to the unit reset/leash/evade issue.
* [ ] A focused file listing is captured for the selected relevant directories.
* [ ] Initial AI routing summaries are created under `ai-docs/`.
* [ ] `ai-docs/summary.md` acts as the executive summary / routing entrypoint.
* [ ] Directory-level summaries exist for the first relevant code areas investigated.
* [ ] The summaries explain why each area is likely or unlikely to matter for unit reset/leash/evade behavior.
* [ ] The AI is tested against the routing docs by asking where to investigate the unit reset/leash/evade issue.
* [ ] The result identifies a concrete shortlist of files or code areas to inspect next.
* [ ] The ticket closes with a short note describing whether the AI routing docs helped narrow the investigation.

## Proposed First Trail

Use the question:

```text
Why do units reset, evade, or return home too aggressively during local Dragonflight gameplay?
```

Start by capturing the `server/TrinityCore` directory tree. Based on that tree, identify likely source areas such as movement, maps, navigation, creature AI, threat, combat, grid/object visibility, pathfinding, and server configuration.

Then capture full file lists for the most relevant directories and create initial summaries for those areas.

## Expected Output Shape

```text
ai-docs/
  summary.md
  server/
    TrinityCore/
      summary.md
      src/
        summary.md
        server/
          game/
            summary.md
            Movement/
              summary.md
            Entities/
              summary.md
            Maps/
              summary.md
            AI/
              summary.md
```

The exact directory names should follow the real TrinityCore tree once captured.

## Notes

This is intentionally a trail-building exercise, not a complete documentation pass.

The desired workflow is:

1. Capture tree.
2. Pick likely directories.
3. Capture file lists.
4. Generate focused summaries.
5. Ask AI the real gameplay question.
6. See whether the docs help route the investigation.

The value of this ticket is proven if future AI sessions can answer â€œwhere should I look first?â€ without needing to rediscover the project from scratch.

## Completion Notes

Initial AI documentation routing has been established.

Created routing inventory:

- `docs/source-inventory/T0002-trinitycore-tree.txt`
- `docs/source-inventory/T0002-focused-file-list.txt`
- `docs/source-inventory/T0002-reset-evade-keyword-hits.txt`
- `docs/source-inventory/T0002-reset-evade-shortlist.txt`
- `docs/source-inventory/T0002-routing-test-result.md`

Created initial routing summaries under:

- `ai-docs/summary.md`
- `ai-docs/server/TrinityCore/summary.md`
- `ai-docs/server/TrinityCore/src/summary.md`
- `ai-docs/server/TrinityCore/src/server/game/summary.md`
- `ai-docs/server/TrinityCore/src/server/game/*/summary.md`
- `ai-docs/server/TrinityCore/src/server/scripts/summary.md`
- `ai-docs/server/TrinityCore/src/tools/summary.md`

Routing test result:

The AI routing docs narrowed the unit reset/leash/evade investigation from the full TrinityCore tree to a concrete shortlist of core files plus the Exile's Reach zone script.
