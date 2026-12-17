# Place maps

One `<place-slug>.md` per Roblox place, created by `scripts/place.mjs --map`.

- **Notes** (top): written by agents and users. What was learned about the
  place: key paths, what scripts do, conventions, gotchas. Never regenerated.
- **Map** (between `map:start` / `map:end`): generated layout and script
  inventory. Rerun `place.mjs --map` to refresh it after structural changes.

The slug comes from the place name Studio reports (`rbxtext status`). Set
`RBXTEXT_PLACES_DIR` to keep maps somewhere else (for example inside a game's
own repository so the team shares them).
