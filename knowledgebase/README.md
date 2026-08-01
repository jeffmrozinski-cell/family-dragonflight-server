# WoW Server Knowledgebase

This knowledgebase captures durable technical knowledge for the local Dragonflight server project.

> Tickets explain how we learned something. Knowledgebase pages explain what is now true.

## Organization

```text
knowledge/
  README.md
  INDEX.md
  tooling/
  systems/
  workflows/
  diagnostics/
  architecture/
  decisions/
  glossary/
```

Use the hierarchy for broad navigation and wiki-style links for relationships. Keep the physical hierarchy shallow; prefer `systems/inventory-and-bags.md` over deep trees such as `systems/player/inventory/bags/sorting/`.

## Page metadata

Each page should begin with metadata:

```yaml
---
title: Inventory and Bag Handling
type: system
status: current
related:
  - Character Persistence
tickets:
  - B0002
source_paths:
  - server/TrinityCore/src/server/game/Handlers/ItemHandler.cpp
---
```

Recommended fields:

- `title`
- `type`: `system`, `workflow`, `diagnostic`, `architecture`, `decision`, or `glossary`
- `status`: `current`, `draft`, `needs-review`, or `deprecated`
- `related`
- `tickets`
- `source_paths`

## Linking

Use wiki-style links in prose:

```markdown
See [[Inventory and Bag Handling]] and [[Build Worldserver]].
```

## What belongs in tickets

Tickets retain:

- acceptance criteria
- investigation history
- failed hypotheses
- commands used
- implementation notes
- test evidence
- final verification
- reusable lessons

Recommended closing section:

```markdown
## Reusable Lessons

### System facts learned
- ...

### Commands worth preserving
- ...

### Source locations
- ...

### Verification procedure
- ...

### Knowledgebase pages updated
- ...
```

## What belongs here

Knowledgebase pages retain:

- current behavior
- stable source and schema locations
- repeatable procedures
- important invariants
- project-specific differences
- concise verification steps
- links back to tickets

Do not copy an entire ticket into a knowledge page.

## Updating the knowledgebase

When a ticket closes:

1. Review its reusable lessons.
2. Identify the durable pages affected.
3. Update those pages.
4. Add the ticket ID to page metadata.
5. Adjust related links.
6. Mark uncertainty explicitly rather than hiding it.

## AI bootstrap instructions

When starting work:

1. Read this README.
2. Search titles, metadata, and source paths.
3. Prefer current knowledgebase facts over old ticket comments.
4. Open linked tickets when investigation history matters.
5. Update the knowledgebase when new durable facts are established.
6. Keep one primary topic per page.
7. Avoid inventing deep hierarchy when a link is enough.
8. Preserve uncertainty with `needs-review` or an explicit open question.

## Current project root

```text
C:\Users\jmroz\Projects\WoW Server Dragonflight
```

Important locations:

```text
server\TrinityCore
server\build-vs2022-local
runtime\bin
ops
tickets
sql\local-patches
ai-docs
```

Testing infrastructure documentation entry point:

```text
knowledgebase/tooling/test-infrastructure/testing-infrastructure.md
```

## Naming

- lowercase kebab-case filenames
- stable descriptive page titles
- no ticket IDs in filenames unless the page is specifically a ticket index
- avoid vague filenames such as `notes.md`
