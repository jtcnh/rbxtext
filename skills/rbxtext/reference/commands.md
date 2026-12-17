# rbxtext command reference

Same content as `rbxtext --help`, plus output formats. Don't run `--help`; read this.

## Read

| Command | Prints |
|---|---|
| `get property <path>.<Prop>` | the value |
| `get allprops <path> [--all]` | `Prop=value` lines that differ from a fresh instance, then `@Attr=value`, then `#Tags=a,b`. `--all`: every property, read-only ones end in ` (ro)` |
| `get children <path> [--expand]` | `game.X.Child<Class> +N` per child (`+N` = its child count), or `(none)`. Same-named siblings collapse into one line `game.X.Fruit[*]<Part> x10` (`xN` = how many; `<A\|B>` if their classes differ). `--expand`: one line each with `[n]`. Models and folders still named `Model`/`Folder` get a hint: `Model[*]<Model> x2 (1: Humanoid rig, 286 desc; 2: 8 Part, 245x71x228)` |
| `get descendants <path> [--depth N] [--limit N] [--class C] [--name S] [--expand]` | one `path<Class>` line per instance or collapsed group; children of a collapsed group are merged (`X.Door[*].Hinge<Part> x4`). Every printed path is valid, wildcard paths included. Stops at 2000 lines (`--limit`) and ends with `... N more`. `--class` uses `IsA` (so `BasePart`, `LuaSourceContainer` work). `--name` is a case-insensitive substring. Lines at the depth limit carry `+N` |
| `get parent <path>` | parent path or `nil` |
| `get class <path>` | ClassName |
| `get attribute <path>.<Attr>` | the value (exit 3 if unset) |
| `get attributes <path>` | `Name=value` lines or `(none)` |
| `get tags <path>` | `a,b,c` or `(none)` |
| `get source <path> [--lines A-B]` | `lineNo<TAB>text`. `--lines 10-40`, `10-` (to end) or `10` (one line) |
| `get bounds <path>` | `pos=x,y,z size=x,y,z [rot=rx,ry,rz]` (rotations in (-180,180]). Models: bounding box. Folders etc.: world box of all parts plus `parts=N`. Attachment: world pos. Camera: pos + look |
| `get pivot <path>` | pivot CFrame of a model or part (what `move --to` sets) |
| `get near <path\|x,y,z> [--size x,y,z] [--rot rx,ry,rz] [--radius R] [--limit N] [--exact] [--parts]` | first line `box pos=... size=... [rot=...] radius=R (exact\|world-aligned): clear, N nearby` or `: K overlaps, N nearby`; then one line per item, overlaps first: `path<Class> overlaps by D` / `touches` / `contains point` / `gap D`, plus its size (parts: `pos= size= rot=`) and `parts=`. The box is the instance's own box (the instance is excluded), or the point with `--size` and `--rot`. `--exact` tests real rotated boxes (separating-axis test) instead of world-aligned ones: use it before trusting an overlap with rotated parts. `--parts` lists each part instead of grouping by outermost Model. `--radius` (default 5) widens the search. Parts with CanQuery off and Terrain are not seen; non-box shapes count as their box. `--limit` default 30 |
| `get view` | Studio camera: `camera pos= look= pitch= fov= viewport=WxH`, `screen-right=+X screen-up=-Z` (world axis each screen direction points along), for downward views `on the ground: image-top=... image-right=...`, and `ground-center=x,y,z distance= scale=Npx/stud` |
| `get project <path\|x,y,z>` | where it appears in the current Studio view: `u,v=0.42,0.61 px=808,662 center=x,y,z spans u=a..b v=c..d` (u,v from the top-left, 0..1; `offscreen` / `behind-camera` when not visible). Takes wildcards: `get project game.Workspace.ShopStand[*]` |
| `get summary <path>` | `N descendants, M children, depth D` then `Class count` lines, most common first |
| `get selection` | selected instance paths, or `(none)` |

## Write (each is one undo step)

| Command | Notes |
|---|---|
| `set property <path>.<Prop> <value>` | prints the new value. Everything after the path is the value; no quoting needed for spaces. (Script `Source` is changed through Rojo / Script Sync, not here: see workflows/scripts.md) |
| `set parent <path> <newParentPath>` | reparent (`nil` detaches); position is unchanged |
| `set attribute <path>.<Attr> <value> [--type T]` | type rules in values.md. `nil` removes |
| `set tags <path> a,b,c` | replaces all tags; `""` clears |
| `create <ClassName> <parentPath>.<NewName> [Prop=Value ...] [--like <path>]` | prints new path (parts: and `pos= size=`). `Prop=Value` pairs are set in order, same value text as `set` (`Size=32,36,190 Material=Slate Anchored=true`; quote values with spaces). `--like` first copies another instance's writable properties except name/placement/size, plus its attributes and tags; `Prop=Value` then override. All one undo step |
| `resize <path> --face +X\|-X\|+Y\|-Y\|+Z\|-Z --by N` | grow that face of a part by N studs (negative shrinks); the opposite face stays put. Axes are the part's own (see its `rot`). Prints the new `pos= size= rot=`. Takes wildcards |
| `split <path> --at x,y,z --width W [--axis x\|y\|z]` | cut a W-stud gap through a part, centred where the world point falls along the axis (default: the part's longest). Leaves up to two parts with all the original properties; prints both |
| `split <path> --axis x\|y\|z --gap A,B` | same, gap given as studs from the part's centre along that axis (the part runs -L/2..L/2). Parts only (not meshes or unions) |
| `clone <path> [<newParentPath>] [--name N] [--by dx,dy,dz \| --to x,y,z[,rx,ry,rz]]` | defaults to same parent; prints new path, and the new pivot when moved |
| `move <path> --by dx,dy,dz` | shift a model/part by its pivot (all parts together); on a folder, shifts every model/part inside. Prints `pivot=...` or `moved N items` |
| `move <path> --to x,y,z[,rx,ry,rz]` | put a model/part's pivot there; `x,y,z` keeps its rotation |
| `destroy <path>` | sets Parent=nil (undoable). Refuses `game` and services |

## Wildcards

One command for many instances. Paths may use:

| Segment | Matches |
|---|---|
| `Name[*]` | every child called Name |
| `*` | every child |
| `**` | any depth: zero or more levels in the middle (`Map.**.Door`); every descendant at the end (`Map.**`) |

- Accepted by `get property/attribute/allprops/class/tags/bounds/pivot/project/children/
  descendants/summary`, every `set`, `move`, `resize` and `destroy`. Not by `create`,
  `clone`, `split`, `source`, `near`. Multi-line results are printed under a `path:` header.
- In a wildcard path a plain `Name` matches every child with that name (no exit 4).
- `--class C` (IsA) and `--name S` (substring) filter the matches.
- Reads print one `path: value` line per match. Writes print `N instances: value`
  when all results are equal, else one line per match.
- A wildcard write is one undo step and all-or-nothing: if any match fails, nothing
  changes and the error names the path. `move`/`destroy` skip matches inside other matches.
- No match: exit 3.

## Batch

```powershell
@'
get summary game.Workspace
get children game.Workspace.Map
set property game.Workspace.Map.Door.Transparency 0.5
'@ | rbxtext batch
```

Bash: `printf '%s\n' 'get class X' 'get children X' | rbxtext batch`

- One command per line, `#` comments and blank lines ignored, no `rbxtext` prefix.
- Output: `> <line>` then its result, or `! <error>`. Commands keep running after
  an error, and the batch exits 0 once it ran (check for `!` lines). `batch --strict`
  exits with the first error's code instead.
- Inside batch, `set` values run to end of line; quotes around the whole value are stripped.
- `set property ... -` (stdin) does not work inside batch.

## Bridge

`rbxtext status` · `rbxtext serve` · `rbxtext stop` · `rbxtext install-plugin`
Options: `--port N` (default 7878 or `RBXTEXT_PORT`), `--timeout S` (default 60).
Bridge log: `~/.rbxtext/server.log`. API dump cache: `~/.rbxtext/api-dump-*.json`.

## Exit codes

0 ok · 1 usage/error · 2 Studio not connected · 3 not found · 4 ambiguous path ·
5 bad value · 6 read-only · 7 timeout
