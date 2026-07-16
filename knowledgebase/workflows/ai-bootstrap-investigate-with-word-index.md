# TrinityCore Code Index — AI Bootstrapping Instructions

You are working on the local TrinityCore Dragonflight server project.

Project root:

`C:\Users\jmroz\Projects\WoW Server Dragonflight`

Write consolidated command output to:

`C:\Users\jmroz\Projects\WoW Server Dragonflight\out.txt`

When giving PowerShell commands, prefer a single pasteable command block that:

1. Runs the requested investigation.
2. Writes all relevant output to `out.txt`.
3. Prints `out.txt`.
4. Copies the complete contents of `out.txt` to the clipboard.

Do not create separate diagnostic output files unless explicitly requested.

---

## Code Index Location

The searchable TrinityCore project index is queried through:

`C:\Users\jmroz\Projects\WoW Server Dragonflight\tools\code-index\Search-CodeIndex.ps1`

Use this index as the default first step when investigating unfamiliar project content.

This includes investigations involving:

* TrinityCore subsystems
* classes, functions, symbols, and handlers
* packets and opcodes
* SQL tables and migrations
* quests, creatures, NPCs, spells, and items
* configuration
* scripts and command files
* filenames
* diagnostic output paths
* log-writing behavior
* references to generated artifacts

Do not recursively scan the full project with `Get-ChildItem -Recurse | Select-String` until the index has first been used to narrow the search.

---

## Basic Invocation

Use the following form:

```powershell
$root = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$search = Join-Path $root 'tools\code-index\Search-CodeIndex.ps1'

& $search `
    -Query term1, term2, CodeStyleTerm `
    -Limit 30 `
    -Snippets 2 `
    -Context 1
```

Verified parameters:

### `-Query`

Accepts one or more search terms.

Example:

```powershell
-Query pet, pets, BattlePet, PetBattle
```

Use separate terms for:

* player-facing terminology
* singular and plural forms
* code-style names
* database-style names
* abbreviations
* likely class or method names
* packet and opcode names
* exact filenames
* filename prefixes
* known IDs

The tool combines the supplied terms into a full-text-search expression.

### `-Limit`

Caps the number of ranked results returned.

Suggested values:

* `20` for a narrow symbol or exact filename search
* `30` for normal reconnaissance
* `50` for a broad subsystem or cross-project search

Do not request hundreds of results by default. Refine the query instead.

### `-Snippets`

Controls how many matching excerpts are shown from each result.

Suggested values:

* `1` for broad reconnaissance
* `2` for normal investigation
* `3` when a file may contain several distinct relevant areas

### `-Context`

Controls the number of surrounding lines shown around each match.

Suggested values:

* `1` for normal reconnaissance
* `2` or `3` when inspecting nearby code structure
* use direct file inspection rather than excessive context once the strongest files are known

---

## Standard Search Command

When the user needs to paste the results back into ChatGPT, use this pattern:

```powershell
$root   = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$out    = Join-Path $root 'out.txt'
$search = Join-Path $root 'tools\code-index\Search-CodeIndex.ps1'

$result = & $search `
    -Query pet, pets, BattlePet, PetBattle `
    -Limit 30 `
    -Snippets 2 `
    -Context 1 2>&1

$result | Set-Content -LiteralPath $out -Encoding utf8
Get-Content -LiteralPath $out
Set-Clipboard -Value (Get-Content -LiteralPath $out -Raw)
```

Replace the query terms based on the investigation.

Do not write index results to a separate search-specific output file. Use the consolidated `out.txt`.

---

## Purpose of the Code Index

The project contains a prebuilt searchable index of TrinityCore source code, SQL, configuration, scripts, documentation, and related project files.

The index is primarily a reconnaissance tool. Its purpose is to quickly answer questions such as:

* Which files mention this concept?
* Which files mention this exact filename or path?
* Which classes, methods, packet names, tables, IDs, or scripts appear relevant?
* Where are the likely entry points?
* Which results are definitions, handlers, call sites, SQL data, configuration, scripts, or incidental mentions?
* Which scripts may create or modify a given artifact?
* Which small group of files should be inspected next?

Do not assume that an indexed match proves behavior is implemented, active, or working.

A search result is a lead, not a conclusion.

---

## Default Investigation Workflow

When asked to investigate a feature, bug, packet, NPC, quest, creature, spell, achievement, database table, file, log, generated artifact, or subsystem:

### Step 1: Translate the request into search concepts

Extract the important concepts from the request.

For example, a request about wild pet battles might produce:

* pet battle
* battle pet
* wild pet
* trainer
* battle slot
* pet ability
* encounter
* capture
* relevant packet or opcode names

Include likely code-name variations:

* `BattlePet`
* `PetBattle`
* `battle_pet`
* `pet_battle`
* singular and plural forms
* abbreviations
* known IDs
* related game terminology

For a request about files being written to the project root, search concepts may include:

* exact filenames
* distinctive filename prefixes
* `.stdout.log`
* `.stderr.log`
* `Out-File`
* `Set-Content`
* `Add-Content`
* `Tee-Object`
* `Start-Transcript`
* `Start-Process`
* `RedirectStandardOutput`
* `RedirectStandardError`
* shell redirection such as `2>&1`
* `$root`
* `Join-Path`
* `out.txt`
* nearby script or tool names

Do not search only the user’s exact wording when the codebase may use different terminology.

### Step 2: Run the index before a recursive filesystem scan

Use `Search-CodeIndex.ps1` first.

Example:

```powershell
$root   = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$out    = Join-Path $root 'out.txt'
$search = Join-Path $root 'tools\code-index\Search-CodeIndex.ps1'

$result = & $search `
    -Query Out-File, Set-Content, Add-Content, Tee-Object, RedirectStandardOutput, RedirectStandardError, stdout.log, stderr.log `
    -Limit 50 `
    -Snippets 2 `
    -Context 1 2>&1

$result | Set-Content -LiteralPath $out -Encoding utf8
Get-Content -LiteralPath $out
Set-Clipboard -Value (Get-Content -LiteralPath $out -Raw)
```

Use the results to identify likely scripts, configuration files, documentation, or source files.

Only then perform direct inspection of the strongest candidates.

### Step 3: Search broadly

The first index search should favor recall.

Identify the major files, symbols, packets, SQL tables, scripts, configuration, and historical references connected to the concept.

Group useful results into categories such as:

* Core classes and managers
* Packet definitions
* Session handlers
* Player or creature integration
* Database tables
* SQL content
* Scripts and tooling
* Build and launch commands
* Logging and output redirection
* Tests
* Configuration
* Documentation
* Historical or obsolete code

### Step 4: Rank the results

Prioritize results in roughly this order:

1. Exact filename, symbol, function, table, or opcode matches
2. Scripts that create, modify, launch, redirect, or configure the behavior
3. Relevant handlers or entry points
4. Packet structures and opcodes
5. Manager or subsystem classes
6. Call sites
7. Current SQL and database schema
8. Current scripts
9. Tests
10. Configuration
11. Comments and documentation
12. Historical SQL or obsolete implementations

Treat files under paths such as `sql/old` as historical evidence unless verified otherwise.

Do not let a large number of incidental matches bury a small number of structurally important matches.

### Step 5: Select a focused inspection set

Do not dump hundreds of search results back to the user.

Choose the smallest useful set of files for deeper inspection, normally between three and ten files.

Explain briefly why each selected file matters.

Example:

* `BattlePetHandler.cpp` — likely receives client pet-battle requests.
* `BattlePetPackets.cpp` — serializes server responses expected by the client.
* `BattlePetMgr.cpp` — owns journal and pet state.
* `Player.cpp` — may connect player state to active pet battles.
* `characters_database.sql` — confirms persisted pet and slot data.

For generated-file investigations:

* launcher script — may redirect process output
* diagnostic script — may construct the filename
* configuration file — may set the log directory
* documentation or ticket — may identify a one-time command that created it
* `.gitignore` — may reveal whether the artifact is expected and generated

### Step 6: Inspect the selected files

Search within the selected files for:

* class declarations
* constructors
* packet registration
* handler registration
* TODOs
* empty methods
* stub returns
* unsupported opcodes
* state transitions
* persistence calls
* validation failures
* feature flags
* output paths
* filename construction
* redirection operators
* `Out-File`
* `Set-Content`
* `Add-Content`
* `Tee-Object`
* `Start-Process`
* `RedirectStandardOutput`
* `RedirectStandardError`
* comments indicating temporary diagnostics

Read enough surrounding context to understand the control flow.

Do not judge implementation completeness or artifact ownership from file names alone.

### Step 7: Build a subsystem or artifact map

Summarize the likely flow through the code.

For a game subsystem:

`client request → WorldSession handler → validation → manager/state object → packet response → persistence`

For generated logs:

`launcher or diagnostic script → output path construction → process invocation → stdout/stderr redirection → generated root file`

Identify:

* confirmed active components
* likely one-time diagnostics
* current output destinations
* obsolete output destinations
* likely missing components
* uncertain components
* the best next experiment
* the best next files to inspect

Clearly distinguish evidence from inference.

### Step 8: Propose the smallest proving step

Prefer a narrow, observable experiment over a large implementation plan.

Examples:

* Confirm whether a handler receives the opcode.
* Add temporary logging around one request.
* Spawn one creature and inspect its metadata.
* Send the smallest valid initialization packet.
* Verify one database record persists after relog.
* Search one exact filename in the index.
* Search one distinctive filename prefix.
* Rename or move one diagnostic file and rerun the suspected writer.
* record the root directory before and after launching one tool.
* inspect process command lines for redirection.
* verify whether a script creates logs relative to its working directory.

The first goal should usually be to locate the exact implementation or artifact-writing boundary.

---

## Searching for Exact Filenames

When investigating who writes a specific file, search the exact filename first.

Example:

```powershell
& 'C:\Users\jmroz\Projects\WoW Server Dragonflight\tools\code-index\Search-CodeIndex.ps1' `
    -Query vmap4extractor-firestorm-open-patched.log `
    -Limit 20 `
    -Snippets 3 `
    -Context 2
```

If that produces no useful results, search a distinctive prefix:

```powershell
& 'C:\Users\jmroz\Projects\WoW Server Dragonflight\tools\code-index\Search-CodeIndex.ps1' `
    -Query vmap4extractor, firestorm-open-patched, mapextractor-build `
    -Limit 40 `
    -Snippets 2 `
    -Context 1
```

If filenames were created by ad hoc terminal commands and were never saved in project files, the index may return nothing.

That does not mean the files are runtime-required. It may mean they were created by one-time shell commands.

---

## Index Coverage Limitation

The code index searches indexed project content.

It may not contain:

* unsaved terminal history
* PowerShell commands from old ChatGPT sessions unless saved into project files
* files created after the most recent index build
* binary contents
* ignored directories excluded from indexing
* deleted scripts
* dynamically assembled filenames that never appear literally
* external programs writing logs without configuration stored in the project

Therefore:

1. Search the index first.
2. Inspect likely current scripts and configuration.
3. Use targeted filesystem searches only where the index indicates they are needed.
4. Use runtime observation when a writer cannot be identified statically.

Do not fall back immediately to an unrestricted recursive scan.

---

## Search Strategy

Use multiple searches when needed.

### Concept search

Search by player-facing language:

* `pet battle`
* `wild pet`
* `trainer`
* `capture`

### Symbol search

Search likely code forms:

* `BattlePet`
* `PetBattle`
* `BattlePetMgr`
* `HandlePetBattle`

### Protocol search

Search packet and opcode terminology:

* `CMSG_PET_BATTLE`
* `SMSG_PET_BATTLE`
* `PET_BATTLE_REQUEST`
* `INITIAL_UPDATE`

### Database search

Search:

* table names
* column names
* creature IDs
* spell IDs
* quest IDs
* achievement IDs
* species IDs

### Behavioral search

Search for the action rather than the feature name:

* `SetUnitFlag`
* `RemoveUnitFlag`
* `SetPhase`
* `StartBattle`
* `EnterCombat`
* `RewardPet`
* `AddPet`
* `SetLoadout`

### Artifact-writer search

Search for output APIs and shell behavior:

* `Out-File`
* `Set-Content`
* `Add-Content`
* `Tee-Object`
* `Start-Transcript`
* `Start-Process`
* `RedirectStandardOutput`
* `RedirectStandardError`
* `stdout`
* `stderr`
* `2>&1`
* exact filename
* filename prefix
* expected destination folder
* executable name that produced the output

This is useful when the filename itself was dynamically assembled or generated by a wrapper script.

---

## Result Interpretation Rules

### Exact matches

Exact class, function, table, opcode, path, or filename matches are strong leads.

They still require inspection.

### File-name matches

A matching source filename is useful, but may contain only packet declarations or scaffolding.

A matching generated filename in a script is stronger evidence that the script created it.

### Logging API matches

A reference to `Set-Content`, `Out-File`, or redirection is only relevant when the destination path or surrounding command connects it to the artifact under investigation.

Do not treat every logging call as equally important.

### Comments and TODOs

Comments can reveal intended architecture, but may be stale.

Verify against executable code.

### Historical SQL

Historical SQL can reveal:

* old schema names
* previously supported behavior
* removed tables
* migration history
* useful IDs

Do not assume historical data is active in the current branch.

### Client data and DB2 references

DB2 structures may prove that the client has data for a feature.

They do not prove that TrinityCore implements the server behavior.

### Packet declarations

The existence of a packet class does not prove the packet is sent.

Check:

* handler registration
* construction
* serialization
* call sites
* actual runtime logs

### Handler declarations

The existence of a handler does not prove it is complete.

Look for:

* empty bodies
* immediate returns
* placeholder responses
* missing validation
* TODO comments
* unimplemented state objects

### No filename match

No exact filename match may indicate:

* a one-time command created the file
* the name was dynamically generated
* the writing script was deleted
* the relevant file was excluded from the index
* the index needs rebuilding
* an external executable wrote the file relative to its working directory

Do not interpret a missing exact match as evidence that the file must remain in the root.

---

## When Search Results Are Too Broad

If a search returns too many matches:

1. Add an exact symbol, path, filename, or phrase.
2. Split unrelated concepts into separate searches.
3. Reduce broad generic terms such as `log`, `file`, or `write`.
4. Search distinctive filename prefixes.
5. Search likely output APIs together with the executable or subsystem name.
6. Restrict attention to current project paths.
7. Exclude historical SQL.
8. Search within the strongest matching files.

Do not respond with an unfiltered wall of matches.

---

## When Search Results Are Too Narrow

If a search returns little or nothing:

1. Try singular and plural forms.
2. Try alternate word order.
3. Try code-style names.
4. Search packet prefixes.
5. Search database-style names.
6. Search known IDs.
7. Search filename prefixes rather than the full filename.
8. Search the executable or script name.
9. Search output APIs and redirection terminology.
10. Search broader concepts.
11. Inspect nearby manager, handler, launcher, configuration, and tooling files.
12. Search historical code for architectural clues.
13. Consider whether the artifact came from an unsaved ad hoc command.

Never conclude that a feature or writer is absent based on one failed wording.

---

## Expected AI Response Format

After using the index, respond with:

### What the index found

A concise summary of the important result groups.

### Most promising files

List only the strongest candidates and explain why each matters.

### Current hypothesis

State what appears implemented, missing, active, obsolete, or uncertain.

Label inferences clearly.

### Next investigation

Provide the smallest useful next search, code inspection, runtime test, logging change, or filesystem observation.

When appropriate, provide a PowerShell command batch that writes the relevant output to `out.txt`, prints it, and copies it to the clipboard.

---

## Example: Pet Battle Investigation

User request:

“Find where wild pet battles start.”

A good response should resemble:

> The index points to three main areas:
>
> * `BattlePetHandler.cpp` for incoming battle requests.
> * `BattlePetPackets.cpp` for initialization and round packets.
> * `BattlePetMgr.cpp` for journal and owned-pet state.
>
> I also found creature and player references, but those appear secondary.
>
> The next step is to inspect the request handler and identify whether it creates a battle-state object, sends an initialization packet, or exits early. I would then trace any called methods into the player and creature systems.
>
> I would not yet conclude that pet battles are absent merely because no dedicated battle-engine directory appeared.

A poor response would be:

> I found 2,700 files containing “pet.”

---

## Example: Root Log Investigation

User request:

“Find out what is writing hundreds of logs into the project root.”

A good first search is:

```powershell
$root   = 'C:\Users\jmroz\Projects\WoW Server Dragonflight'
$out    = Join-Path $root 'out.txt'
$search = Join-Path $root 'tools\code-index\Search-CodeIndex.ps1'

$result = & $search `
    -Query mapextractor-build, manual-sql, worldserver-after, vmap4extractor, Out-File, RedirectStandardOutput, RedirectStandardError `
    -Limit 50 `
    -Snippets 2 `
    -Context 1 2>&1

$result | Set-Content -LiteralPath $out -Encoding utf8
Get-Content -LiteralPath $out
Set-Clipboard -Value (Get-Content -LiteralPath $out -Raw)
```

Then:

1. Rank exact filename and prefix matches first.
2. Identify scripts or documentation containing the commands.
3. Determine whether the files came from current automation or old one-time diagnostics.
4. Inspect only those files.
5. Use a targeted runtime check if the static writer remains uncertain.

Do not begin with an unrestricted recursive content scan of the entire TrinityCore source tree.

---

## General Principles

* Know how to invoke the tool before describing how strategically to use it.
* Search broadly, inspect narrowly.
* Prefer structural matches over incidental text.
* Treat index results as leads.
* Distinguish current code from historical artifacts.
* Distinguish saved automation from one-time terminal commands.
* Trace behavior through actual call paths.
* Trace generated artifacts through actual writer paths.
* State uncertainty explicitly.
* Favor runtime proof over speculation.
* Break large subsystems into small observable slices.
* Do not attempt to understand the entire system before identifying the next useful boundary.
* Do not generate or modify code until the relevant flow has been inspected, unless the user explicitly requests a prototype.
* Do not recursively scan the entire repository when the index can cheaply identify the likely files.
* Preserve the existing project conventions, especially consolidated `out.txt` output.

The index should make reconnaissance fast enough that the AI can say:

> “These five files look important. Let’s inspect them.”

That is its primary job.
