# Find an instance

In order, stop at the first that works:

1. **The place map** (`place.mjs` output) - known paths and notes.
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
5. **Who references a script/module** - grep sources:
   ```powershell
   rbxtext get descendants game.ServerScriptService --class LuaSourceContainer |
     ForEach-Object { 'get source ' + ($_ -replace '<.*$','') } | rbxtext batch |
     Select-String -Pattern '^> |require\(.*RoundService' 
   ```
   (`> ` lines say which script the matches below belong to.)

Record anything you had to search for in the place's Notes.
