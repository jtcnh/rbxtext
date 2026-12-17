# rbxtext command reference

Same content as `rbxtext --help`, plus output formats. Don't run `--help`; read this.

## Read

| Command | Prints |
|---|---|
| `get property <path>.<Prop>` | the value |
| `get allprops <path> [--all]` | `Prop=value` lines that differ from a fresh instance, then `@Attr=value`, then `#Tags=a,b`. `--all`: every property, read-only ones end in ` (ro)` |
| `get children <path>` | `game.X.Child<Class> +N` per child (`+N` = its child count), or `(none)` |
| `get descendants <path> [--depth N] [--limit N] [--class C] [--name S]` | one `path<Class>` line each. Stops at 2000 (`--limit`) and ends with `... N more`. `--class` uses `IsA` (so `BasePart`, `LuaSourceContainer` work). `--name` is a case-insensitive substring. Lines at the depth limit carry `+N` |
| `get parent <path>` | parent path or `nil` |
| `get class <path>` | ClassName |
| `get attribute <path>.<Attr>` | the value (exit 3 if unset) |
| `get attributes <path>` | `Name=value` lines or `(none)` |
| `get tags <path>` | `a,b,c` or `(none)` |
| `get source <path> [--lines A-B]` | `lineNo<TAB>text`. `--lines 10-40`, `10-` (to end) or `10` (one line) |
| `get bounds <path>` | `pos=x,y,z size=x,y,z [rot=rx,ry,rz]`. Models: bounding box. Folders etc.: world box of all parts plus `parts=N`. Attachment: world pos. Camera: pos + look |
| `get summary <path>` | `N descendants, M children, depth D` then `Class count` lines, most common first |
| `get selection` | selected instance paths, or `(none)` |

## Write (each is one undo step)

| Command | Notes |
|---|---|
| `set property <path>.<Prop> <value>` | prints the new value. Value `-` reads stdin (use for `Source`). Everything after the path is the value; no quoting needed for spaces |
| `set parent <path> <newParentPath>` | move (`nil` detaches) |
| `set attribute <path>.<Attr> <value> [--type T]` | type rules in values.md. `nil` removes |
| `set tags <path> a,b,c` | replaces all tags; `""` clears |
| `create <ClassName> <parentPath>.<NewName>` | prints new path |
| `clone <path> [<newParentPath>] [--name N]` | defaults to same parent; prints new path |
| `destroy <path>` | sets Parent=nil (undoable). Refuses `game` and services |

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
