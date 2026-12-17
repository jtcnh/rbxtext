# Place knowledge

Stored in `~/.rbxtext/places/`, one folder per Roblox place, managed by
`scripts/place.mjs`:

- `published-<PlaceId>/` for a published place (Studio reports a PlaceId > 0)
- `<file-name>--<ext>/` for a local file: `This Is A Place.rbxlx` -> `this-is-a-place--rbxlx/`

```
index.md            generated on every place.mjs run; never edit it
notes/<topic>.md    facts about one area (rounds, shop, ui, scripts...). Agent-written
recipes/<task>.md   how to do one recurring task here. Agent-written
map/overview.md     generated: Workspace size and class counts
map/<service>.md    generated: children and compact script inventory of one service
```

Every file starts with front matter, which is all the index shows:

```
---
description: Round loop, intermission timer and where its config lives
keywords: round, intermission, timer, RoundService, RoundConfig
---
# Round system
```

Commands (`node <skill>/scripts/place.mjs ...`):

| Command | Does |
|---|---|
| (none) | status + index |
| `--find <words..>` | files whose title, description, keywords or name contain every word; else matching lines (`file:line: text`) |
| `--new note\|recipe "<title>"` | creates the file with front matter to fill in; prints its path |
| `--map` | regenerates `map/` (generated files only) and the index |
| `--index` | rebuilds and prints the index only |
| `--path` | prints the folder |
| `--place NAME [--place-id N]` | works offline, without asking Studio |

Migration: an old single file (`places/<name>.md`) or flat folder (`notes.md`,
`recipes.md`, `map.md`) is converted on the first run: notes go to
`notes/general.md`, each `## ` recipe to its own file, the old map is deleted
(run `--map`). Originals are kept as `*.migrated`.

Set `RBXTEXT_PLACES_DIR` to keep place knowledge somewhere else (for example
inside a game's own repository so the team shares it).
