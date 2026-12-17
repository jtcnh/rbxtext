# Create, place, move and modify instances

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

## Copy an existing setup

Copy instead of building: `clone <path> <newParent> --name N`, then only `set`
what differs. Get "what differs" from `get allprops` on the original.

## Place and move

- Models and parts move by their pivot, all parts together:
  `move <path> --by dx,dy,dz` (relative) or `--to x,y,z` (keeps rotation) or
  `--to x,y,z,rx,ry,rz`. On a folder, `--by` shifts every model/part inside it.
- Clone and place in one step: `clone <path> <newParent> --by 0,0,-40`.
- `get pivot <path>` / `get bounds <path>` give the current position and size.
- **Check the spot first**: `get near x,y,z --size <w,h,d>` lists what is in that
  box (`overlaps by N`, `touches`) and within `--radius` (`gap N`). Floors and
  platforms show as `touches` under the model; anything that `overlaps` is in the
  way. For an existing model: `get near <path>` (the model itself is excluded).
- Reparent without moving: `set parent <path> <newParent>`. Remove: `destroy <path>` (undoable).

## Change many instances at once

Wildcards in the path; the whole command is one undo step and is all-or-nothing
(if one instance fails, nothing changes):

```
set property game.Workspace.Tree.Fruit[*].Color #fff200     # every child called Fruit
set property game.Workspace.Shop.*.Anchored true            # every child
set property game.Workspace.Map.**.CastShadow false --class BasePart   # any depth, parts only
set attribute game.Workspace.Map.**.Locked true --class Model --name door
move game.Workspace.Props.Crate[*] --by 0,0,10
destroy game.Workspace.Debris.**  --class ParticleEmitter
```

- `--class` (IsA) and `--name` (substring) narrow the matches.
- Preview the matches first with a read: `get class <same wildcard path> --class X`.
- A write prints `N instances: <value>` when every result is the same.
- Listings already show collapsed paths you can paste: `Fruit[*]<Part> x10`.

## Tips

- `create` names the new instance by the last path segment. If a sibling already
  has that name, later paths become ambiguous (exit 4): pick unique names, or
  use `[n]` / `[*]`.
- Check results cheaply: the batch output already shows each new value; don't
  re-read them.
