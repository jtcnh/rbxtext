# Create, place, move and modify instances

Do multi-step builds as **one batch**: one round trip, and each line is its own
undo step so the user can step back through it.

```powershell
@'
create Folder game.Workspace.Arena
create Part game.Workspace.Arena.Floor Size=100,1,100 CFrame=0,0.5,0 Anchored=true Material=Concrete Color=#6b6b6b
create Part game.Workspace.Arena.WallN Size=100,12,2 CFrame=0,6,-49 --like game.Workspace.Arena.Floor
set attribute game.Workspace.Arena.Floor.Team Red
set tags game.Workspace.Arena.Floor Floor,Arena
'@ | rbxtext batch
```

- Set properties in the `create` line (`Prop=Value`, same text as `set`); quote
  values with spaces: `BrickColor="Bright red"`.
- `--like <path>` copies an existing part's look and behaviour (material, colour,
  transparency, Anchored/Can* flags, attributes, tags) but not its name, place or
  size. Matching an existing zone: `create Part <new> Size=.. CFrame=.. --like <existing zone part>`.

## Copy an existing setup

Copy instead of building: `clone <path> <newParent> --name N`, then only `set`
what differs. Get "what differs" from `get allprops` on the original.

## Place and move

- Models and parts move by their pivot, all parts together:
  `move <path> --by dx,dy,dz` (relative) or `--to x,y,z` (keeps rotation) or
  `--to x,y,z,rx,ry,rz`. On a folder, `--by` shifts every model/part inside it.
- Clone and place in one step: `clone <path> <newParent> --by 0,0,-40`.
- `get pivot <path>` / `get bounds <path>` give the current position and size.
- **Check the spot first**: `get near x,y,z --size <w,h,d> --exact --parts`. The first
  line says `clear` or `K overlaps`; below it each part with `overlaps by N`,
  `touches` or `gap N`. `--exact` tests rotated parts by their real boxes (without
  it, a rotated rock's world-aligned box can report overlaps that aren't there).
  `--rot 0,ry,0` rotates the test box. Floors show as `touches`; anything that
  `overlaps` is in the way. For an existing model: `get near <path> --exact`.
- Reparent without moving: `set parent <path> <newParent>`. Remove: `destroy <path>` (undoable).

## Resize and cut parts

Don't compute sizes and centres by hand:

- `resize <path> --face +Z --by 10` grows one face; the opposite face stays put
  (`--by -10` shrinks). Faces are the part's own axes, so rotation doesn't matter.
- `split <path> --at x,y,z --width 20` cuts a 20-stud gap through a wall where that
  world point falls (along its longest axis; `--axis` to choose), leaving two parts
  with the original properties. Check the gate spot with `get near ... --exact` first.
- `split <path> --axis z --gap -10,10` cuts by studs from the part's centre.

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
