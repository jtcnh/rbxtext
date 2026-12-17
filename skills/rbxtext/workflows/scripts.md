# Scripts: read in Studio, change in files

rbxtext is for the place's instances. Script code is changed through the
place's file sync, so edits land in files the user versions and reviews:

- **Rojo** - a `*.project.json` (usually `default.project.json`) maps folders on
  disk to places in the tree, e.g. `"ServerScriptService": { "$path": "src/server" }`.
  `src/server/Main.server.luau` is the Script `ServerScriptService.Main`
  (`.server.luau` = Script, `.client.luau` = LocalScript, plain `.luau` = ModuleScript,
  `init.luau` = the folder itself as a script).
- **Script Sync** (Studio) - scripts are mirrored to a folder on disk that the
  user picked; Studio picks up file changes.

## Find the synced files (once per place, then note it)

1. `place.mjs --find scripts sync` - look for a line like
   `- scripts: Rojo, C:\Games\X\default.project.json` and use it.
2. Otherwise look in the working directory and its parents for `*.project.json`;
   read its tree to map instance paths to files.
3. Still nothing: ask the user whether the place uses Rojo or Script Sync and
   where the files are. Don't guess, and don't write `Source` with rbxtext.
4. Save the answer in `notes/scripts.md` (keywords: `scripts, rojo, sync`), e.g.
   `- scripts: Script Sync folder C:\Users\me\Documents\MyGame\src`.

## Read a script

Use the synced file when you have one (normal file tools, grep across all of
them). From Studio, when the file isn't known yet or to see what Studio has:

```
rbxtext get source <path> --lines 1-40       # header/requires first
rbxtext get source <path> --lines 120-180
rbxtext get source <path> | Select-String -Pattern 'RemoteEvent'
```

Output is `lineNo<TAB>text`; read only the lines you need.

## Change a script

Edit the synced file with your normal file tools. Instances the code relies on
(RemoteEvents, folders, models, attributes) are still made with rbxtext,
unless the Rojo project defines them in its tree.

Add what each important script does to the `notes/<topic>.md` for its area.
