---
name: rbxtext-setup
description: Install or repair rbxtext (the Roblox Studio CLI), its Studio plugin, and the rbxtext agent skills. Use when the user asks to set up rbxtext, when `rbxtext` is not found, when the RbxText plugin is missing, or to install/update the rbxtext skills for Claude.
---

# rbxtext setup

Work through the steps in order; skip any that already pass. Report each
result in one line. Windows commands shown; on macOS/Linux use `npm link` and
`rbxtext install-plugin` from the repo instead of `install.ps1`.

## 1. Find the rbxtext repo

Need the folder containing `install.ps1`, `bin/rbxtext.js` and `skill/`.

- If the current project is that repo, use it.
- Else if `rbxtext` is on PATH, `npm ls -g rbxtext --parseable` shows the linked folder.
- Else ask the user where it is (or for the git URL to clone). Don't guess.

Call it `$repo` below.

## 2. Node.js

`node --version` must be v20 or newer. If missing or older, tell the user to
install Node LTS (`winget install OpenJS.NodeJS.LTS`) and stop until they have.

## 3. CLI and Studio plugin

```powershell
powershell -ExecutionPolicy Bypass -File "$repo\install.ps1"
```

It runs `npm link` (puts `rbxtext` on PATH) and copies the plugin to
`%LOCALAPPDATA%\Roblox\Plugins`. Flags: `-SkipCli`, `-SkipPlugin`, `-Uninstall`.
If it says the npm prefix isn't on PATH, tell the user to add that folder (a new
terminal may be needed). Then `rbxtext --help` must print the help text.

## 4. Agent skills

```powershell
powershell -ExecutionPolicy Bypass -File "$repo\skill\install-skills.ps1"            # user: ~/.claude/skills
powershell -ExecutionPolicy Bypass -File "$repo\skill\install-skills.ps1" -Project C:\path\to\game   # one project
```

Ask which the user wants if it isn't clear: **user** (default) makes the skill
available everywhere; **project** keeps place maps with that project (and its
git repo, if they commit `.claude/skills`). Re-running updates the skill files
and never overwrites saved place maps.

## 5. Connect Studio

Tell the user to: restart Studio if it was open, open their place, click the
**RbxText** toolbar button, and allow HTTP requests to `127.0.0.1` when asked.
Then:

```
rbxtext status
```

Expect `studio: connected to "<place>"`. Exit 2 means not yet - see
`../rbxtext/reference/troubleshooting.md` (relative to this skill).

## 6. First map

```
node <installed rbxtext skill dir>/scripts/place.mjs --map
```

Confirms everything end to end and saves the first place map.

## 7. Optional: fewer permission prompts

Offer (don't do without a yes) to allow `rbxtext` commands and the map script
without prompting, using the `update-config` skill. Rules to add:
`Bash(rbxtext *)`, `PowerShell(rbxtext *)`, `Bash(node *place.mjs*)`.
