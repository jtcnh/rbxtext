---
name: setup
description: Install or repair rbxtext - the rbxtext CLI, the RbxText Roblox Studio plugin and the Studio connection - and build the first place map. Use when the user runs /rbxtext:setup, asks to set up or update rbxtext, or when `rbxtext` is not found or the RbxText plugin is missing.
---

# rbxtext setup

The user installed this plugin, which only carries the skills. This sets up the
rest. Work through the steps in order, skip any that already pass, and report
each result in one line. Commands work in PowerShell and bash unless noted.

## 1. Node.js

`node --version` must be v20 or newer. If it's missing or older, tell the user
to install Node LTS (Windows: `winget install OpenJS.NodeJS.LTS`, macOS:
`brew install node`) and open a new terminal, then stop until they have.

## 2. rbxtext CLI

- **Developing rbxtext itself:** if the current folder is the rbxtext repo
  (`package.json` has `"name": "rbxtext"`), run `npm link` there so `rbxtext`
  runs the working copy.
- **Otherwise** install or update from GitHub (needs `git` on PATH):

  ```
  npm install -g github:jtcnh/rbxtext
  ```

Then `rbxtext --help` must print the help text. If `rbxtext` isn't found, the
npm global folder (`npm prefix -g`) isn't on PATH: tell the user to add it and
open a new terminal.

If `rbxtext status` shows a bridge already running, run `rbxtext stop` so the
next command starts one with the new code.

## 3. Studio plugin

```
rbxtext install-plugin
```

This copies `RbxText.lua` into Studio's local Plugins folder. If Studio is
open, it has to be restarted to load the plugin.

## 4. Keep earlier place notes

Place notes now live in `~/.rbxtext/places/`. Older standalone installs kept
them in `places/` folders inside these skill folders:

- `~/.claude/skills/rbxtext/places/`
- `.claude/skills/rbxtext/places/` in the current project

If either has place folders or `.md` maps besides `README.md`, copy them into
`~/.rbxtext/places/`. Never overwrite a folder that already exists there; tell
the user about any clash. Then the old `rbxtext` and `rbxtext-setup` skill
folders duplicate this plugin: offer to delete them, and only do it on a yes.

## 5. Connect Studio

Tell the user to open their place in Studio, click the **RbxText** toolbar
button to open the RbxText panel, and press **Connect** (defaults: IP
`127.0.0.1`, port `7878`); the panel shows the connection status. The first time, Studio asks whether RbxText may make
HTTP requests to `127.0.0.1`; they must allow it. Then:

```
rbxtext status
```

Expect `studio: connected to "<place>"`. Exit 2 means not yet. Read
`${CLAUDE_PLUGIN_ROOT}/skills/rbxtext/reference/troubleshooting.md`, tell the
user what to click, and wait. Don't loop on retries.

## 6. First map

```
node "${CLAUDE_PLUGIN_ROOT}/skills/rbxtext/scripts/place.mjs" --map
```

This checks everything end to end and saves the place's first map.

## 7. Optional: fewer permission prompts

Offer to let `rbxtext` commands and the map script run without prompting, using
the `update-config` skill. Only do it on a yes. Rules: `Bash(rbxtext *)`,
`PowerShell(rbxtext *)`, `Bash(node *place.mjs*)`, `PowerShell(node *place.mjs*)`.

## Done

Tell the user it's ready. The `rbxtext` skill loads by itself for Roblox Studio
tasks; they can also ask directly, e.g. "what's in Workspace?".
