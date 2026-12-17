---
name: rbxtext
description: Read and edit the place open in Roblox Studio with the rbxtext CLI. Use for any Roblox / Roblox Studio task that touches the live place - finding instances, reading properties, attributes, tags or script source, creating, cloning, moving, placing or deleting instances. Keeps per-place notes, recipes and a map so discovery isn't repeated.
---

# rbxtext

`rbxtext` talks to the RbxText plugin in the open Studio place. Output is terse
plain text; every `get` prints values in the form `set` accepts.

## Start every session here (one call)

```
node "${CLAUDE_SKILL_DIR}/scripts/place.mjs"
```

It checks the connection and prints the place's **index**: one line per saved
file in `~/.rbxtext/places/<place>/` with a description and keywords. Open only
the files the task needs:

- `notes/<topic>.md` - facts about one area: key paths, what scripts do, conventions, gotchas
- `recipes/<task>.md` - how to do one recurring task in this place, step by step
- `map/<service>.md` - generated children and script inventory of one service; `map/overview.md`

Search instead of reading when the index line isn't obvious:
`node "${CLAUDE_SKILL_DIR}/scripts/place.mjs" --find round timer` matches titles,
descriptions and keywords, then falls back to the files' text (`file:line: text`).
Use the paths and recipes you find directly instead of re-listing the tree.

- `no map yet` -> run `node "${CLAUDE_SKILL_DIR}/scripts/place.mjs" --map` once.
- `studio: not connected` / exit 2 -> read [reference/troubleshooting.md](reference/troubleshooting.md).
- `rbxtext: command not found` -> tell the user to run `/rbxtext:setup`.

The folder is `published-<PlaceId>` for a published place, or the file name with
its extension for a local file (`My Place.rbxlx` -> `my-place--rbxlx`).

## Learn the place, then write it down

Assume nothing about a place you have no notes for: find out from the place
itself (map, `get children`, reading scripts). Then save what you learned in its
folder so the next session starts from it. Keep files small and on one topic.

- **Note** - add lines to the matching `notes/<topic>.md`, or start one with
  `place.mjs --new note "Round system"`. One fact per line, path first:
  `- game.ServerScriptService.Main.RoundService - round loop; config in ReplicatedStorage.Shared.RoundConfig`
- **Recipe** - when you work out how to do a kind of task here (add an item, a
  level, a shop entry...): `place.mjs --new recipe "Add a shop item"`, then
  numbered steps with exact paths and commands, then gotchas. Before a task,
  `--find` a recipe; if following it showed it was wrong or incomplete, fix it.
- **Front matter** - every file starts with `description:` (one line) and
  `keywords:` (the names someone would search for: instances, scripts, mechanics).
  The index is built from these on every `place.mjs` run, so keep them accurate;
  never edit `index.md` itself.

Fix or delete lines that turned out wrong; split a note file once it covers
more than one area. After big structural changes, refresh the map with
`place.mjs --map` (notes and recipes are never touched).

## Scripts: read here, edit in files

rbxtext reads scripts (`get source`) but does not change them. Code changes go
through the place's file sync, **Rojo** or Studio **Script Sync**, so they land
in files and version control. See [workflows/scripts.md](workflows/scripts.md)
for finding the synced files. If the place has neither, tell the user and ask
how they want the code changed; don't write `Source` with rbxtext.

## Commands you'll use most

```
rbxtext get children    <path>                 # same-named siblings collapse: Name[*]<Class> xN
rbxtext get descendants <path> --class Script --name foo --depth 2
rbxtext get summary     <path>                 # counts by class; use before listing big trees
rbxtext get allprops    <path>                 # non-default props, @attrs, #Tags
rbxtext get property    <path>.<Prop>
rbxtext get source      <path> --lines 40-90
rbxtext get bounds      <path>                 # pos/size of a part, model or folder
rbxtext get near        <path | x,y,z> --size x,y,z --exact --parts   # "clear" or what's in the way
rbxtext get view                               # camera: which world axis is screen up/right
rbxtext get project     <path[*] | x,y,z>      # where things are on screen (u,v 0..1)
rbxtext get selection
rbxtext set property    <path>.<Prop> <value>
rbxtext create <Class> <parent>.<NewName> Size=4,1,2 CFrame=0,5,0 Anchored=true [--like <path>]
rbxtext clone <path> [<newParent>] [--name N] [--by dx,dy,dz | --to x,y,z]
rbxtext move  <path> --by dx,dy,dz | --to x,y,z[,rx,ry,rz]
rbxtext resize <part> --face +Z --by 10        # grow one face, opposite face fixed
rbxtext split  <part> --at x,y,z --width 20     # cut a gap (e.g. a gate in a wall)
rbxtext destroy <path>                         # undoable (Parent=nil)
```

Wildcards change many instances in one command and one undo step:
`set property game.Workspace.Tree.Fruit[*].Color #fff200`,
`set property game.Workspace.Map.**.Material Slate --class BasePart`.

Full list, flags and output formats: [reference/commands.md](reference/commands.md).
Value syntax per type: [reference/values.md](reference/values.md).

## Matching a screenshot or "what I'm looking at"

Don't guess a screenshot's orientation from landmarks. Ask the user to keep the
Studio view where the screenshot was taken, then:

- `get view` says which world axes the image's top and right point along, the
  ground point under the centre and the px-per-stud scale.
- `get project game.Workspace.Thing[*]` gives each instance's screen position
  (`u,v` 0..1 from the top-left) and extent: match blobs by position, not by maths.
- If it reports `offscreen`, the view has moved since the screenshot: say so.

## Rules that save round trips

- **Batch** anything over two commands - one call, one Studio round trip:
  `"get class X`nget allprops X`nget children X" | rbxtext batch`
  Each result is prefixed `> command`; failures print `! error` and the rest still
  run; the batch exits 0 (scan for `!`), or non-zero with `--strict`.
- Prefer one wildcard command over a line per instance (`Fruit[*]`, `*`, `**` + `--class`).
- Move models with `move` / `clone --by`, never part by part.
- Check a spot with `get near ... --exact` before placing something there.
- Paths are absolute from `game`. `Name[n]` picks the n-th same-named sibling;
  quote names with spaces/dots: `'game.Workspace."Body Colors"'`.
- Exit 4 (ambiguous) -> use the `[n]` index the error suggests, or `[*]` for all.
- Read only the script lines you need (`--lines`); don't dump whole sources.
- Every write is one undo step; the user can Ctrl+Z it in Studio.

## Workflows

Read the one that matches the task; skip the rest.

- [workflows/explore.md](workflows/explore.md) - first look at an unfamiliar place or subtree
- [workflows/build.md](workflows/build.md) - create/clone/move/place instances, set properties in bulk
- [workflows/find.md](workflows/find.md) - locate an instance or script by name, class, tag or attribute
- [workflows/scripts.md](workflows/scripts.md) - read scripts in Studio; change them through Rojo / Script Sync
