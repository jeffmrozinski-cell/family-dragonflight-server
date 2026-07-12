# 0004 Character Start Routing Result

## Result

The character-start routing investigation identified the existing Dragonflight startup pipeline:

1. The authentication response controls whether the client offers Exile's Reach.
2. The client sends `CharacterCreateInfo.UseNPE`.
3. `Player::Create` chooses between the NPE and normal creation positions.
4. Both positions are loaded by `ObjectMgr` from the world database table `playercreateinfo`.

## Human happy-path test

Map `2175` was disabled using TrinityCore's existing map-disable system.

After restarting the server and reconnecting the client:

- no starting-experience choice was offered;
- a newly created human used the normal racial startup path;
- the character started successfully in the human starting area.

No C++ modification was required.

## Horde restriction test

`CharacterCreating.Disabled = 2` was tested successfully and prevented Horde character creation while preserving Alliance creation.

This remains a local runtime configuration decision and is not embedded in the tracked database migration.

## Current scope decision

Ticket 0004 will initially focus on the human startup happy path.

Routing non-human races through Northshire is deferred until the human campaign and training-ground flow are established.
