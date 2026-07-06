# family-dragonflight-server Project Summary

## Purpose

This project is Jeff's custom Dragonflight family server effort. The goal is not to maintain a clean upstream TrinityCore contribution branch; the goal is to create a private, family-friendly Dragonflight server with strong observability, patchability, and AI-assisted navigation.

## Current Working State

- Firestorm 10.2.7 client can log into local bnetserver via hosts override.
- Local realm `Trinity` appears and can be entered.
- Character can enter Exile's Reach and fight training enemies.
- Current known gameplay issue: Exile's Reach mmaps are missing, causing likely pathing/leash/evade issues.
- Current known logging issue: modern client sends many unimplemented retail feature opcodes that are noisy but not necessarily blockers.

## Major Project Areas

### server/TrinityCore

Absorbed TrinityCore Dragonflight source tree. This is the engine and will increasingly diverge from upstream.

Known current local patches include CascLib and extractor compatibility work for the Firestorm/Dragonflight client data.

### ops

Local PowerShell scripts for launching, stopping, diagnosing, and capturing project state.

### ai-docs

AI navigation summaries. These mirror the project/source structure and are intended to help future AI sessions route questions to the right code/docs.

### tools

Future home of playtest watcher, addon tooling, dashboard/UI, and other project utilities.

### sql

Local SQL patches/migrations and DB-state documentation.

### tickets

Numbered Markdown tickets that define project work and capture acceptance criteria.

### playtest

Playtest notes and generated captures. Raw captures are ignored by Git unless curated.

## Philosophy

Every solved issue should leave rails behind:

- Source-controlled patch or script
- Ticket update
- Summary/routing update
- Search terms / breadcrumbs
- Repro or capture data when useful

The project starts in the jungle. Each fix should carve a trail.
