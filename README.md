<p align="center"><img src="logo500.png" alt="rbxtext logo" width="200"></p>

# rbxtext

Read and edit places open in Roblox Studio from the command line. 
Using terse plain-text output meant for coding agents.

```
rbxtext ──HTTP──▶ bridge ◀──long-poll── RbxText plugin
```

Studio plugins can't accept connections, so the plugin long-polls the bridge.
The bridge queues requests from every terminal, runs them in Studio one at a
time, and returns each answer to the terminal that asked. Any `get`/`set`
command starts the bridge in the background if it isn't running.

## Install

Requires [Claude Code](https://claude.com/claude-code), Node 20+ and git.

1. Install the plugin (one line, in a terminal):

   ```
   claude plugin install rbxtext --marketplace jtcnh/rbxtext
   ```

   Or inside Claude Code: `/plugin install rbxtext --marketplace jtcnh/rbxtext`

2. In Claude Code, run:

   ```
   /rbxtext:setup
   ```

   It installs the `rbxtext` CLI (`npm install -g github:jtcnh/rbxtext`), copies
   the RbxText plugin into Studio, walks you through connecting Studio (allow
   HTTP requests to `127.0.0.1` when Studio asks), and builds a map of your place.

Run `/rbxtext:setup` again to update. Only one Studio window can use a bridge
at a time. The **RbxText** toolbar button opens the RbxText panel, where you
set the bridge's IP address and port and connect or disconnect.
Its **Show traffic** button opens a log of the commands the plugin runs, with the
first 100 characters of each result.

### Without Claude Code / developing rbxtext

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

This checks Node, runs `npm link` in this checkout to put `rbxtext` on PATH, and
copies `plugin/RbxText.lua` to `%LOCALAPPDATA%\Roblox\Plugins`. Options:
`-SkipCli`, `-SkipPlugin`, `-Uninstall`. Re-run it (or `rbxtext install-plugin`)
after changing the plugin.

### The Claude plugin

This repo is also a Claude Code plugin (`.claude-plugin/`) with two skills:

| Skill | Does |
|---|---|
| `rbxtext` | Loads for Roblox Studio tasks: command sheet, batching rules, workflows, per-place notes |
| `/rbxtext:setup` | Installs or repairs the CLI, the Studio plugin and the connection |

```
skills/rbxtext/
  SKILL.md                 always-loaded core: start step, top commands, batching rules
  reference/               read on demand: commands, value syntax, troubleshooting, places
  workflows/               read on demand: explore, build, find, scripts
  scripts/place.mjs        status + the open place's index; --find, --new, --map
```

Place knowledge lives outside the plugin, so plugin updates never touch it:

```
~/.rbxtext/places/<place>/
  index.md                 generated: each file below with description + keywords
  notes/<topic>.md         facts about one area (agent-written)
  recipes/<task>.md        how to do one recurring task (agent-written)
  map/<service>.md         generated children + script inventory per service
```

Agents read the index first, open only the files they need (or `--find` by
keyword), and write what they learn back as small topic files with front matter.
Older `notes.md` / `recipes.md` / `map.md` folders are split up automatically. Set `RBXTEXT_PLACES_DIR` to keep it
elsewhere, e.g. in the game's repo. Scripts are read with rbxtext but changed
through Rojo or Studio Script Sync.

## Usage

`rbxtext --help` is the full reference, written to be read by an agent.

```text
$ rbxtext get children game.Workspace
game.Workspace.Camera<Camera>
game.Workspace.Baseplate<Part>
game.Workspace.Map<Model> +12
game.Workspace.Part[1]<Part>
game.Workspace.Part[2]<Part>

$ rbxtext get allprops game.Workspace.Baseplate
Anchored=true
CFrame=0,-10,0
Color=#5b5d69
Locked=true
Size=2048,20,2048
@Team="Red"
#Tags=Floor

$ rbxtext get property game.Workspace.Baseplate.Size
2048,20,2048

$ rbxtext set property game.Workspace.Part[2].Name "Some part name"
Some part name
```

- `get allprops` lists only values that differ from a new instance of the
  class. `--all` lists every property and marks read-only ones `(ro)`.
- `get children`/`get descendants` collapse same-named siblings into one line,
  `game.Workspace.Tree.Fruit[*]<Part> x10`, and merge their children; `--expand`
  lists each instance. `get descendants` stops at 2000 lines by default and says
  how many it left out. Narrow it with `--depth`, `--class` (uses `IsA`) and `--name`.
- `move <path> --by dx,dy,dz` / `--to x,y,z[,rx,ry,rz]` moves a model or part by
  its pivot (a folder's contents with `--by`); `clone` takes the same flags.
  `get pivot` prints the pivot.
- `get near <path|x,y,z> [--radius R] [--size x,y,z]` lists what overlaps, touches
  or is near a box: check a spot before placing something there.
- `get summary` counts descendants by class. Use it first on a big tree.
- Every write is a single undo step in Studio. `destroy` sets `Parent = nil`
  rather than calling `Destroy()`, so undo can bring the instance back.
- `batch` reads one command per line from stdin and prints `> command` before
  each result:

  ```powershell
  "get summary game.Workspace`nget children game.Workspace.Map" | rbxtext batch
  ```

### Paths and values

- Paths are absolute from `game`. For `property`/`attribute` the last segment is the name.
- `Name[n]` picks the n-th sibling with that name (1-based, in child order).
  Listings add `[n]` whenever siblings share a name. An unindexed path that
  matches several instances fails with exit code 4.
- Names with spaces, dots or brackets are quoted: `'game.Workspace."Body Colors"'`.
- Wildcards select many instances: `Name[*]` (every child called Name), `*`
  (every child), `**` (any depth), filtered by `--class`/`--name`. They work with
  `get property/attribute/allprops/class/tags/bounds/pivot`, `set`, `move` and
  `destroy`. A wildcard write is one undo step and changes nothing if any match fails:

  ```text
  $ rbxtext set property game.Workspace.Tree.Fruit[*].Color #fff200
  10 instances: #fff200
  ```
- `get` prints values in the same form `set` accepts:

  | Type | Text |
  |---|---|
  | Vector3 / Vector2 | `1,2,3` / `1,2` |
  | CFrame | `x,y,z` or `x,y,z,rx,ry,rz` (degrees), or the 12 components |
  | Color3 | `#ff8000` (or `255,128,0`) |
  | Enum | `Plastic` |
  | Instance | `game.Workspace.Part`, `nil` |
  | UDim2 / UDim | `0.5,0,1,-10` / `0.5,0` |
  | NumberSequence | `0:1 1:0` (`time:value[:envelope]`) |
  | ColorSequence | `0:#ff0000 1:#0000ff` |
  | Font | `SourceSansPro,Bold,Normal` |

### Exit codes

0 ok · 1 usage/error · 2 Studio not connected · 3 not found · 4 ambiguous path ·
5 bad value · 6 read-only · 7 timeout

## Files

- `bin/rbxtext.js`: CLI: argument parsing, batch, starting the bridge
- `src/server.js`: the bridge
- `src/apidump.js`: downloads and caches Roblox's API dump in `~/.rbxtext`.
  The plugin uses it to know each property's type and whether it is writable.
  Bridge logs go to `~/.rbxtext/server.log`.
- `plugin/RbxText.lua`: the Studio plugin; all path resolution and formatting happen here

```powershell
npm test   # bridge tests with a fake plugin
```
