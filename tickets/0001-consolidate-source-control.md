# 0001 — Consolidate source control and project baseline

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

- [ ] `WoW Server Dragonflight` is initialized as the Git repo root.
- [ ] GitHub remote is set to `https://github.com/jmrozi1/family-dragonflight-server`.
- [ ] Existing nested `server/TrinityCore/.git` is preserved or renamed before removal.
- [ ] Current TrinityCore local state is captured under `docs/upstream/`:
  - [ ] current status
  - [ ] diff stat
  - [ ] binary-safe patch file
  - [ ] base branch
  - [ ] base commit
  - [ ] original remotes
- [ ] `.gitignore` prevents accidental commit of:
  - [ ] client files and archives
  - [ ] runtime/build artifacts
  - [ ] maps/vmaps/mmaps/generated game data
  - [ ] logs
  - [ ] playtest raw captures
  - [ ] local secrets/configs
  - [ ] renamed nested `.git.old-trinitycore`
- [ ] Core project folders exist:
  - [ ] `tickets/`
  - [ ] `docs/`
  - [ ] `ai-docs/`
  - [ ] `ops/`
  - [ ] `tools/`
  - [ ] `sql/`
  - [ ] `playtest/`
  - [ ] `local-artifacts/` ignored by Git
- [ ] `project-summary.md` exists and describes the current known working state.
- [ ] `docs/client-archive.md` documents the private client archive strategy.
- [ ] Initial commit is created only after reviewing `git status` to confirm no large/generated/client artifacts are staged.
- [ ] Initial push to GitHub succeeds.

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

## Follow-up Tickets

- 0002 — Establish AI documentation routing.
- 0003 — Build playtest observability pipeline.
