# Place knowledge

Stored in `~/.rbxtext/places/`, one folder per Roblox place, created by
`scripts/place.mjs`:

- `published-<PlaceId>/` for a published place (Studio reports a PlaceId > 0)
- `<file-name>--<ext>/` for a local file: `This Is A Place.rbxlx` -> `this-is-a-place--rbxlx/`

Each folder holds:

- **notes.md** - facts written by agents and users: key paths, what scripts do,
  conventions, gotchas, where the synced script files are. Never regenerated.
- **recipes.md** - how to do recurring tasks in this place, worked out by doing
  them (steps with exact paths and commands). Never regenerated.
- **map.md** - generated layout and compact script inventory. Rerun
  `place.mjs --map` to refresh it after structural changes.

Old single-file maps (`<name>.md` in that folder) are moved into the folder the first
time `place.mjs` runs for that place. Set `RBXTEXT_PLACES_DIR` to keep place
knowledge somewhere else (for example inside a game's own repository so the
team shares it).
