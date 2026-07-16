# T0001 - Consolidate source control and project baseline

## Summary

Create the `family-dragonflight-server` GitHub-backed project from the current working local state. The project root is the existing `WoW Server Dragonflight` folder, with the TrinityCore source tree absorbed under `server/TrinityCore`.

This project is expected to diverge heavily from upstream TrinityCore. The goal is a custom Dragonflight family server, not a clean upstream contribution branch.

## Context

The working project state is currently spread across several paths:

- Project workspace: `C:\Users\jmroz\OneDrive\Desktop\Projects\WoW Server Dragonflight`
- TrinityCore source: `server\TrinityCore`
- Convenience path/junction: `C:\TCDF\TrinityCore`
- Runtime: `C:\TCDF\runtime`
- Client: `C:\Games\WoW 10.2.7 - Firestorm`
- Private client archive: `local-artifacts/` within the project folder, ignored by Git

The nested TrinityCore repo currently contains local source modifications, including CascLib/extractor work. These patches must be preserved before absorbing the source tree into the project-root Git repo.

## Acceptance Criteria

## Acceptance Criteria

- [x] `WoW Server Dragonflight` is initialized as the Git repo root.
- [x] GitHub remote is set to `https://github.com/jmrozi1/family-dragonflight-server`.
- [x] Existing nested `server/TrinityCore/.git` is preserved or renamed before removal.
- [x] Current TrinityCore local state is captured under `docs/upstream/`:
  - [x] current status
  - [x] diff stat
  - [x] binary-safe patch file
  - [x] base branch
  - [x] base commit
  - [x] original remotes
- [x] `.gitignore` prevents accidental commit of:
  - [x] client files and archives
  - [x] runtime/build artifacts
  - [x] maps/vmaps/mmaps/generated game data
  - [x] logs
  - [x] playtest raw captures
  - [x] local secrets/configs
  - [x] renamed nested `.git.old-trinitycore`
- [x] Core project folders exist:
  - [x] `tickets/`
  - [x] `docs/`
  - [x] `ai-docs/`
  - [x] `ops/`
  - [x] `tools/`
  - [x] `sql/`
  - [x] `playtest/`
  - [x] `local-artifacts/` ignored by Git
- [x] `project-summary.md` exists and describes the current known working state.
- [x] `docs/client-archive.md` documents the private client archive strategy.
- [x] Initial commit is created only after reviewing `git status` to confirm no large/generated/client artifacts are staged.
- [x] Initial push to GitHub succeeds.

## Notes

The current working gameplay milestone is significant:

- Local Firestorm 10.2.7 client logs in.
- Realm appears.
- Character enters Exile's Reach.
- Combat works.

Known temporary routing hack:

```text
127.0.0.1 US.sl.logon.firestorm-servers.com
127.0.0.1 logon.firestorm-servers.com
127.0.0.1 firestorm-servers.com
```

Known local DB mutation:

```text
realmlist.Region = 2
```

## Completion Notes

Completed and pushed to GitHub.

- Initial baseline commit created: `fa4c95ee`
- Follow-up ignore cleanup commit pushed: `6261997e`
- Branch: `main`
- Remote tracking: `origin/main`
- Final working tree: clean

Important local-only artifacts remain excluded from Git, including runtime binaries, client archives, root SQL scratch files, DB backups, build outputs, playtest captures, and the preserved nested `.git.old-trinitycore`.
