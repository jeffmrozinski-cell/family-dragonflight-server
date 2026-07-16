# F0001 - Build in-game ticket and message watcher

## Summary

Create an in-game ticket submission workflow backed by a lightweight external watcher.

The addon should let the player submit either a bug or enhancement ticket from inside the game. The addon does not write files directly. Instead, it emits structured messages through a chat/log channel that is written to disk. An external watcher monitors that file, parses ticket submissions, creates Markdown tickets, and optionally surfaces important server/client errors back to the player.

The goal is a lightweight local playtest messaging system, not a full telemetry platform.

## Context

The server is now playable locally, but bugs and design notes are easiest to capture at the moment they happen.

The desired workflow is:

```text id="1kxbj3"
Player notices issue
â†’ opens addon ticket UI
â†’ selects Bug or Enhancement
â†’ optionally includes current state
â†’ chooses capture window, defaulting to 2 minutes
â†’ clicks Submit
â†’ timestamp is captured immediately
â†’ player writes/finishes explanation
â†’ addon emits structured message
â†’ watcher creates Markdown ticket under tickets/
```

Important detail: the capture timestamp should be recorded when the player clicks the button, not after the player finishes typing the explanation. This allows the watcher to collect the previous 2 minutes of relevant data even if the player spends several minutes writing the ticket.

## Components

### 1. Addon ticket UI

The addon should expose one primary ticket submission flow.

Fields:

```text id="8dclkm"
Ticket type: Bug | Enhancement
Include current state: true | false
Capture window: default 2 minutes
Description: freeform text
Submit button
```

The ticket type controls the output folder/template, but the capture settings are shared between bugs and enhancements.

### 2. Structured addon message

When submitted, the addon should emit a structured message to a known chat/log channel.

The message should include:

```text id="5hldc2"
message kind
ticket type
submit timestamp
capture timestamp
capture window
include state flag
description
available player state
```

The exact format can be decided during implementation, but it should be easy for the watcher to parse reliably.

Example conceptual payload:

```text id="migzfg"
TCDF_TICKET|type=bug|captureAt=2026-07-06T20:14:30|windowSeconds=120|includeState=true|description=Elite enemy keeps resetting to home position. I can't maintain a battle.
```

### 3. External watcher

A lightweight local watcher should monitor the relevant log/chat file.

Responsibilities:

```text id="y4qlx5"
- tail or poll the message/log file
- detect structured addon ticket messages
- parse ticket payloads
- collect nearby log context based on capture timestamp and capture window
- create Markdown tickets under tickets/
- detect important server/client errors
- optionally emit or queue messages that can be shown to the player
```

Polling every second is acceptable. Ticket creation within a minute is also acceptable. The implementation should stay simple and local.

### 4. Ticket creation

Bug tickets should be written under:

```text id="mzupkr"
tickets/bugs/
```

Enhancement tickets should be written under:

```text id="gt4aix"
tickets/enhancements/
```

Suggested filenames:

```text id="2ks9ss"
tickets/bugs/YYYYMMDD-HHMMSS-short-title.md
tickets/enhancements/YYYYMMDD-HHMMSS-short-title.md
```

### 5. Error monitoring

The watcher should also detect important errors or warnings from monitored files.

Initial error categories may include:

```text id="e01te6"
server error
client error
script error
pathing/navmesh warning
quest/script warning
crash
```

The first version can simply write detected errors to a local latest-errors file or a watcher output file. A later version can route those messages back into the addon.

## Proposed Bug Ticket Template

```text id="3osub2"
# F0001 - Build in-game ticket and message watcher

## Summary

<player-written description>

## Capture Settings

- Capture timestamp:
- Submission timestamp:
- Capture window:
- Include state:

## Player State

- Character:
- Map:
- Zone:
- Area:
- Position:
- Target:
- Current quest:

## Captured Context

<server/client/addon log lines from selected window>

## Notes

<additional notes>
```

## Proposed Enhancement Ticket Template

```text id="onumkw"
# F0001 - Build in-game ticket and message watcher

## Summary

<player-written description>

## Capture Settings

- Capture timestamp:
- Submission timestamp:
- Capture window:
- Include state:

## Gameplay Context

- Character:
- Map:
- Zone:
- Area:
- Position:
- Target:
- Current quest:

## Captured Context

<optional server/client/addon log lines from selected window>

## Design Notes

<additional design notes>
```

## Acceptance Criteria

* [ ] A design note documents the addon-to-log-to-watcher architecture.
* [ ] The addon has a single ticket submission flow.
* [ ] The ticket flow supports `Bug` and `Enhancement` ticket types.
* [ ] The ticket flow includes an `include current state` checkbox.
* [ ] The ticket flow includes a capture window field, defaulting to 2 minutes.
* [ ] The capture timestamp is recorded when the player starts/submits the capture action, not after writing is complete.
* [ ] The ticket flow includes a freeform description field.
* [ ] The addon emits structured ticket messages to a known chat/log channel.
* [ ] A watcher monitors the relevant file for structured ticket messages.
* [ ] The watcher parses bug ticket messages.
* [ ] The watcher parses enhancement ticket messages.
* [ ] The watcher creates Markdown bug tickets under `tickets/bugs/` or equivalent.
* [ ] The watcher creates Markdown enhancement tickets under `tickets/enhancements/` or equivalent.
* [ ] The watcher can collect nearby context based on the capture timestamp and capture window.
* [ ] The watcher can monitor one or more log files for important errors.
* [ ] The watcher writes a local output/latest-status file for review.
* [ ] Raw logs/captures remain ignored by Git.
* [ ] A sample bug ticket is created for the elite reset/leash issue.
* [ ] A sample enhancement ticket is created for a tutorial/design note.
* [ ] The workflow is documented well enough for a future AI session to understand how in-game ticket submissions become project tickets.

## Implementation Notes

The addon should remain lightweight. It gathers player intent and available game state, then emits structured messages. The external watcher performs file monitoring, parsing, ticket creation, and error detection.

The watcher does not need to be heavy. A simple tail-style process or a once-per-second polling loop is acceptable for local development.

Ticket creation within one minute is acceptable, though near-real-time behavior is likely easy enough.

## Out of Scope

* Full telemetry dashboard
* GitHub issue creation
* Automatic commits
* Full production monitoring
* Always-on cloud service
* Full codebase instrumentation

```
```
