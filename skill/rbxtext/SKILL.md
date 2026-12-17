---
name: rbxtext
description: Read and edit the place open in Roblox Studio with the rbxtext CLI. Use for any Roblox / Roblox Studio / Luau task that touches the live place - finding instances, reading or changing properties, attributes, tags or script source, creating, cloning, moving or deleting instances. Keeps a per-place map of known paths so discovery isn't repeated.
---

# rbxtext

`rbxtext` talks to the RbxText plugin in the open Studio place. Output is terse
plain text; every `get` prints values in the form `set` accepts.

## Start every session here (one call)

```
node <this skill dir>/scripts/place.mjs
```

It checks the connection and prints the **place map** from `places/<place>.md`:
service layout, script inventory and notes saved by earlier sessions. Use those
paths directly instead of re-listing the tree.

- `no map yet` → run `node <skill>/scripts/place.mjs --map` once, then read the output.
- `studio: not connected` / exit 2 → read [reference/troubleshooting.md](reference/troubleshooting.md).
- `rbxtext: command not found` → use the `rbxtext-setup` skill.

## Keep the map useful

The map is the memory. Before ending a task, append to the **Notes** section of
`places/<place>.md` anything you had to discover and would need again:
important paths, what a script does, naming conventions, which module owns what,
gotchas. One line each, path first:

```
- game.ServerScriptService.Main.RoundService - round loop; Config in ReplicatedStorage.Shared.RoundConfig
```

Fix or delete lines that turned out wrong. After big structural changes, refresh
the generated part with `place.mjs --map` (Notes are kept).

## Commands you'll use most

```
rbxtext get children    <path>
rbxtext get descendants <path> --class Script --name foo --depth 2
rbxtext get summary     <path>                 # counts by class; use before listing big trees
rbxtext get allprops    <path>                 # non-default props, @attrs, #Tags
rbxtext get property    <path>.<Prop>
rbxtext get source      <path> --lines 40-90
rbxtext get selection
rbxtext set property    <path>.<Prop> <value>  # "-" reads stdin (script Source)
rbxtext create <Class> <parent>.<NewName>
rbxtext clone <path> [<newParent>] --name N
rbxtext destroy <path>                         # undoable (Parent=nil)
```

Full list, flags and output formats: [reference/commands.md](reference/commands.md).
Value syntax per type: [reference/values.md](reference/values.md).

## Rules that save round trips

- **Batch** anything over two commands - one call, one Studio round trip:
  `"get class X`nget allprops X`nget children X" | rbxtext batch`
  Each result is prefixed `> command`; failures print `! error` and the rest still run.
- Paths are absolute from `game`. `Name[n]` picks the n-th same-named sibling;
  quote names with spaces/dots: `'game.Workspace."Body Colors"'`.
- Exit 4 (ambiguous) → use the `[n]` index the error suggests.
- Read only the script lines you need (`--lines`); don't dump whole sources.
- Every write is one undo step; the user can Ctrl+Z it in Studio.

## Workflows

Read the one that matches the task; skip the rest.

- [workflows/explore.md](workflows/explore.md) - first look at an unfamiliar place or subtree
- [workflows/edit-script.md](workflows/edit-script.md) - read, patch and write script source
- [workflows/build.md](workflows/build.md) - create/clone/move instances, set properties in bulk
- [workflows/find.md](workflows/find.md) - locate an instance or script by name, class, tag or attribute
