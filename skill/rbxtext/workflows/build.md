# Create, move and modify instances

Do multi-step builds as **one batch**: one round trip, and each line is its own
undo step so the user can step back through it.

```powershell
@'
create Folder game.Workspace.Arena
create Part game.Workspace.Arena.Floor
set property game.Workspace.Arena.Floor.Size 100,1,100
set property game.Workspace.Arena.Floor.Anchored true
set property game.Workspace.Arena.Floor.Material Concrete
set property game.Workspace.Arena.Floor.Color #6b6b6b
set property game.Workspace.Arena.Floor.CFrame 0,0.5,0
set attribute game.Workspace.Arena.Floor.Team Red
set tags game.Workspace.Arena.Floor Floor,Arena
'@ | rbxtext batch
```

## Tips

- `create` names the new instance by the last path segment. If a sibling already
  has that name, later paths become ambiguous (exit 4): pick unique names, or
  use the `[n]` the error suggests.
- Copy an existing setup instead of building it: `clone <path> <newParent> --name N`,
  then only `set` what differs. Get "what differs" from `get allprops` on the original.
- Place things relative to existing geometry with `get bounds <path>` (pos/size).
- Move: `set parent <path> <newParent>`. Remove: `destroy <path>` (undoable).
- Bulk edit many instances: list them with `get descendants ... --class X`,
  then generate one `set` line per path into a batch. With PowerShell:
  ```powershell
  rbxtext get descendants game.Workspace.Map --class BasePart --name lamp |
    ForEach-Object { ($_ -replace '<.*$','') + '.Material Neon' } |
    ForEach-Object { "set property $_" } | rbxtext batch
  ```
  (Strip the `<Class> +N` suffix from listing lines to get the path.)
- Check results cheaply: the batch output already shows each new value; don't
  re-read them.
