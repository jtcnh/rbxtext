# Troubleshooting

Check with `rbxtext status` (exit 2 = something is not connected).

| Symptom | Fix |
|---|---|
| `bridge: not running` | Normal; any `get`/`set` starts it. Or `rbxtext serve` in the background |
| `studio: not connected` | Ask the user to: open a place in Studio, click the **RbxText** toolbar button to open the RbxText panel, check the IP address is 127.0.0.1 and the port is 7878 (or the `--port` used), press **Connect**, and allow HTTP requests if Studio asks. Then retry. You can't fix this from the terminal |
| No RbxText toolbar button | Plugin not installed or Studio not restarted: `rbxtext install-plugin`, then the user restarts Studio |
| Plugin output says "another Studio window is using the bridge" | Only one Studio per bridge. User disconnects the other window, or use `--port` / `RBXTEXT_PORT` for a second bridge (the plugin's port must match) |
| Exit 7 timeout | Studio is busy (play mode, modal dialog, long script) or the plugin was disabled mid-call. Ask the user to check Studio; raise `--timeout` for big `descendants` calls |
| `could not start the bridge` | Read `~/.rbxtext/server.log`. Port in use → `rbxtext stop` or pick another port |
| Property type errors / "API dump not loaded" | Bridge couldn't download the API dump (offline). It retries on next `serve`; cache is `~/.rbxtext/api-dump-*.json` |
| `rbxtext: command not found` | User runs `/rbxtext:setup` |
| After changing `plugin/RbxText.lua` | `rbxtext install-plugin`; Studio reloads local plugins within seconds (check the version in `rbxtext status`), else restart Studio |
| `status` shows no `place id` | Old plugin: `rbxtext install-plugin`. Without the id, `place.mjs` files a published place under its name instead of `published-<id>` |

Don't loop on retries when Studio isn't connected: tell the user what to click and stop.
