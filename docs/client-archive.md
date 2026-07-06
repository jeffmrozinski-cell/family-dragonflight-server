# Client Archive

Required client: **WoW 10.2.7 Firestorm**

The playable extracted client should live outside the repo, currently:

`C:\Games\WoW 10.2.7 - Firestorm`

A private archive copy may live under:

`local-artifacts/`

That folder is intentionally ignored by Git. It may contain the private `.7z` client archive for local backup/reinstall purposes.

Do not commit the client archive or extracted client contents.

Known local auth override currently required:

```text
127.0.0.1 US.sl.logon.firestorm-servers.com
127.0.0.1 logon.firestorm-servers.com
127.0.0.1 firestorm-servers.com
```

The long-term goal is to replace or encapsulate this hosts override with cleaner client/server routing.
