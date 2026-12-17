<p align="center"><img src="logo500.png" alt="rbxtext logo" width="200"></p>

# rbxtext

Read and edit the place open in Roblox Studio from the command line, with terse
plain-text output meant for coding agents (low token use, few round trips).

```
rbxtext (any number of terminals) ──HTTP──▶ bridge (127.0.0.1:7878) ◀──long-poll── RbxText plugin (one Studio)
```

Studio plugins can't accept connections, so the plugin long-polls the bridge.
The bridge queues requests from every terminal, runs them in Studio one at a
time, and returns each answer to the terminal that asked. Any `get`/`set`
command starts the bridge in the background if it isn't running.

## Setup

Requires Node 20+.

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

This checks Node, runs `npm link` to put `rbxtext` on PATH, and copies
`plugin/RbxText.lua` to `%LOCALAPPDATA%\Roblox\Plugins`. Options: `-SkipCli`,
`-SkipPlugin`, `-Uninstall`. Re-run it (or `rbxtext install-plugin`) after
changing the plugin.

Restart Studio and open a place. The first time, Studio asks whether RbxText
may make HTTP requests to `127.0.0.1`: allow it. The **RbxText** toolbar button
connects and disconnects. Only one Studio window can use a bridge at a time.

### Claude skills

`skill/` holds two Claude skills: `rbxtext` (command sheet, workflows and
per-place maps of known paths) and `rbxtext-setup`. Install them with
`powershell -ExecutionPolicy Bypass -File .\skill\install-skills.ps1`; see
[skill/README.md](skill/README.md).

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
- `get descendants` stops at 2000 lines by default and says how many it left out.
  Narrow it with `--depth`, `--class` (uses `IsA`) and `--name`.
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
