# rbxtext agent skills

Two Claude skills that let an agent use rbxtext without rediscovering the CLI
or the place every session.

| Skill | Loaded when | Does |
|---|---|---|
| `rbxtext` | any task touching the open Roblox Studio place | short command sheet + rules; links to references and workflows read only when needed; per-place maps |
| `rbxtext-setup` | setting up / repairing rbxtext | Node check, `install.ps1`, skill install, Studio connection, first map |

## Install

```powershell
powershell -ExecutionPolicy Bypass -File .\skill\install-skills.ps1                       # ~/.claude/skills
powershell -ExecutionPolicy Bypass -File .\skill\install-skills.ps1 -Project C:\Games\X   # X\.claude\skills
```

Or ask Claude to "set up rbxtext" once the `rbxtext-setup` skill is installed.
Re-running updates the skills and keeps saved place maps. `-Uninstall` removes them.

## How it saves context

```
rbxtext/
  SKILL.md                 always-loaded core (~80 lines): start step, top commands, batching rules
  reference/               read on demand: full commands, value syntax, troubleshooting
  workflows/               read on demand: explore, edit-script, build, find
  scripts/place.mjs        status + the saved map for the open place, in one call
  places/<place>.md        per-place memory: agent Notes + generated Map
```

- The agent runs `place.mjs` first instead of listing services and scripts by hand.
  `--map` generates the layout and script inventory in one batched round trip.
- Agents append what they discover (key paths, what scripts do, conventions) to
  the place's **Notes**, so the next session starts with it.
- `RBXTEXT_PLACES_DIR` moves the maps elsewhere, e.g. into the game's repo.
