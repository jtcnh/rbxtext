# Find an instance

In order, stop at the first that works:

1. **The place's saved knowledge** - `place.mjs --find <name or mechanic>` searches
   notes, recipes and map files; open the file it names.
2. **What the user has selected**: `rbxtext get selection` - when they say "this
   part", "the selected model".
3. **Name / class search** - `--name` is a case-insensitive substring, `--class` uses `IsA`:
   ```
   rbxtext get descendants game.Workspace --name door --class Model
   rbxtext get descendants game --class RemoteEvent
   ```
   Search a specific service rather than `game` when you can guess it.
4. **By tag or attribute** - there's no direct query. Narrow by class/name
   first, then check candidates in one batch:
   ```powershell
   rbxtext get descendants game.Workspace --class Model --depth 3 |
     ForEach-Object { 'get tags ' + ($_ -replace '<.*$','') } | rbxtext batch
   ```
   Or find the script that uses the tag (`CollectionService:GetTagged("X")`) and
   read how it's set up.
5. **Who references a script/module, or uses a tag/attribute** - search the
   synced script files (Rojo / Script Sync, see [scripts.md](scripts.md)) with
   your normal search tools, not through rbxtext.
6. **By position** - what is at or around a spot or an instance:
   ```
   rbxtext get near -120,5,40 --radius 10
   rbxtext get near game.Workspace.Map.Door --radius 3
   ```

Record anything you had to search for in the place's `notes/<topic>.md`, with
its name in the file's `keywords`.
