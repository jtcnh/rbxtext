# rbxtext command reference

Same content as `rbxtext --help`, plus output formats. Don't run `--help`; read this.

## Read

| Command | Prints |
|---|---|
| `get property <path>.<Prop>` | the value |
| `get allprops <path> [--all]` | `Prop=value` lines that differ from a fresh instance, then `@Attr=value`, then `#Tags=a,b`. `--all`: every property, read-only ones end in ` (ro)` |
| `get children <path> [--expand]` | `game.X.Child<Class> +N` per child (`+N` = its child count), or `(none)`. Same-named siblings collapse into one line `game.X.Fruit[*]<Part> x10` (`xN` = how many; `<A\|B>` if their classes differ). `--expand`: one line each with `[n]` |
| `get descendants <path> [--depth N] [--limit N] [--class C] [--name S] [--expand]` | one `path<Class>` line per instance or collapsed group; children of a collapsed group are merged (`X.Door[*].Hinge<Part> x4`). Every printed path is valid, wildcard paths included. Stops at 2000 lines (`--limit`) and ends with `... N more`. `--class` uses `IsA` (so `BasePart`, `LuaSourceContainer` work). `--name` is a case-insensitive substring. Lines at the depth limit carry `+N` |
| `get parent <path>` | parent path or `nil` |
| `get class <path>` | ClassName |
| `get attribute <path>.<Attr>` | the value (exit 3 if unset) |
| `get attributes <path>` | `Name=value` lines or `(none)` |
| `get tags <path>` | `a,b,c` or `(none)` |
| `get source <path> [--lines A-B]` | `lineNo<TAB>text`. `--lines 10-40`, `10-` (to end) or `10` (one line) |
| `get bounds <path>` | `pos=x,y,z size=x,y,z [rot=rx,ry,rz]`. Models: bounding box. Folders etc.: world box of all parts plus `parts=N`. Attachment: world pos. Camera: pos + look |
| `get pivot <path>` | pivot CFrame of a model or part (what `move --to` sets) |
| `get near <path\|x,y,z> [--radius R] [--size x,y,z] [--limit N]` | first line `box pos=... size=... radius=R: N items`, then one line per item in or near the box, closest first: `path<Class> overlaps by D` / `touches` / `contains point` / `gap D`, plus `size=` and `parts=`. The box is the instance's bounds (the instance itself is excluded), or the point with `--size`. `--radius` (default 5) widens the search. An item is a part's outermost Model ancestor (one not containing the instance), else the part. Uses world-aligned boxes; parts with CanQuery off and Terrain are not seen. `--limit` default 30 |
| `get summary <path>` | `N descendants, M children, depth D` then `Class count` lines, most common first |
| `get selection` | selected instance paths, or `(none)` |

## Write (each is one undo step)

| Command | Notes |
|---|---|
| `set property <path>.<Prop> <value>` | prints the new value. Everything after the path is the value; no quoting needed for spaces. (Script `Source` is changed through Rojo / Script Sync, not here: see workflows/scripts.md) |
| `set parent <path> <newParentPath>` | reparent (`nil` detaches); position is unchanged |
| `set attribute <path>.<Attr> <value> [--type T]` | type rules in values.md. `nil` removes |
| `set tags <path> a,b,c` | replaces all tags; `""` clears |
| `create <ClassName> <parentPath>.<NewName>` | prints new path |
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

- Accepted by `get property/attribute/allprops/class/tags/bounds/pivot`, every `set`,
  `move` and `destroy`. Not by `create`, `clone`, `children`, `descendants`, `source`, `near`.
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
  an error; exit code is the first error's code.
- Inside batch, `set` values run to end of line; quotes around the whole value are stripped.
- `set property ... -` (stdin) does not work inside batch.

## Bridge

`rbxtext status` · `rbxtext serve` · `rbxtext stop` · `rbxtext install-plugin`
Options: `--port N` (default 7878 or `RBXTEXT_PORT`), `--timeout S` (default 60).
Bridge log: `~/.rbxtext/server.log`. API dump cache: `~/.rbxtext/api-dump-*.json`.

## Exit codes

0 ok · 1 usage/error · 2 Studio not connected · 3 not found · 4 ambiguous path ·
5 bad value · 6 read-only · 7 timeout
