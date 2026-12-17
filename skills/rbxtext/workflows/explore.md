# Explore a place or subtree

Goal: learn the structure with the fewest lines of output, and write down what
you learn so the next session skips this.

1. `node <skill>/scripts/place.mjs` prints the place index; `--find <words>` searches it.
   Open the `map/<service>.md` or `notes/` file that covers the area; if that answers it, stop here.
2. Unknown subtree: one batch, widest view first.
   ```
   get summary   <path>
   get children  <path>
   ```
   `+N` after a child = it has N children; only descend into the ones that matter.
   Same-named siblings show once as `Name[*]<Class> xN`, their children merged
   (`--expand` lists each one).
3. Big trees (summary shows thousands of descendants): never list everything.
   Narrow with `get descendants <path> --depth 2`, `--class Model`, `--name door`.
   Hitting `... N more` means narrow further, not raise `--limit`.
4. Inspecting an instance: `get allprops` (defaults are hidden, so it's short)
   plus `get bounds` for anything physical.
5. Before finishing, add what mattered to the place's `notes/<topic>.md` (see SKILL.md):
   which folder holds what, key models, naming patterns (`Map.Zones.Zone[1..8]`).

Common Roblox layout to check first (scripts usually live here):

- `game.ServerScriptService` - server Scripts
- `game.ReplicatedStorage` - ModuleScripts, RemoteEvents, shared assets
- `game.ServerStorage` - server-only assets/modules
- `game.StarterPlayer.StarterPlayerScripts` / `.StarterCharacterScripts` - LocalScripts
- `game.StarterGui` - ScreenGuis + their LocalScripts
- `game.ReplicatedFirst` - loading scripts
- `game.Workspace` - the world; often `Map`, spawn locations, NPCs
