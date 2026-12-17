# Read and edit script source

Scripts are `Script`, `LocalScript`, `ModuleScript` (all `IsA LuaSourceContainer`).

## Find it

Check the place map's script inventory first. Otherwise:
`rbxtext get descendants game.ServerScriptService --class LuaSourceContainer --name round`

## Read only what you need

```
rbxtext get source <path> --lines 1-40      # header/requires first
rbxtext get source <path> --lines 120-180
```
Output is `lineNo<TAB>text`. Search a script without printing it all:
```powershell
rbxtext get source <path> | Select-String -Pattern 'RemoteEvent'
```
```bash
rbxtext get source <path> | grep -n 'RemoteEvent'
```
(The line numbers in the output are the script's own; grep's `-n` adds its own - ignore those.)

## Write

Source is replaced whole. Round-trip through a scratch file - never retype a
long script from memory:

```bash
rbxtext get property <path>.Source > "$SCRATCH/s.luau"   # raw source, no line numbers
# edit the file with the Edit tool
rbxtext set property <path>.Source - < "$SCRATCH/s.luau"
```

From PowerShell, run both through `cmd /c` - Windows PowerShell's `>` writes
UTF-16 and its pipe to native programs drops non-ASCII characters:

```powershell
cmd /c "rbxtext get property <path>.Source > C:\path\to\scratch\s.luau"
cmd /c "rbxtext set property <path>.Source - < C:\path\to\scratch\s.luau"
```

- Use `get property ...Source` (raw) for the round-trip, not `get source` (numbered).
- Use the session's scratchpad directory for the file, not the user's project.
- `get` adds one trailing newline; that's harmless, but don't add another each round trip.
- The write goes through ScriptEditorService, so it works with the script open
  in Studio and is one undo step. It prints `(N lines)`; check N.

## New script

```
rbxtext create ModuleScript game.ReplicatedStorage.Shared.Util
```
then write Source as above. `Script` vs `LocalScript` matters: LocalScripts only
run under StarterPlayerScripts / StarterGui / the character / tools.

Add the new script and its purpose to the place's Notes.
