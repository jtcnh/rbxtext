#!/usr/bin/env node
// Prints what is known about the place open in Studio, or (re)builds its map.
//
//   node place.mjs              status + notes.md, recipes.md and map.md of the open place
//   node place.mjs --map        (re)generate map.md (notes and recipes are never touched)
//   node place.mjs --path       print only the place's folder
//   --place NAME [--place-id N] use these instead of asking Studio (works offline)
//
// Knowledge lives in one folder per place under places/:
//   published-<PlaceId>/        a published place (PlaceId > 0)
//   <file-name>--<ext>/         a local file: "This Is A Place.rbxlx" -> this-is-a-place--rbxlx
//     notes.md    facts about the place, written by agents (paths, what scripts do, gotchas)
//     recipes.md  how to do recurring tasks in this place, written by agents
//     map.md      generated layout and script inventory (this script)

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { homedir } from "node:os";
import { fileURLToPath, pathToFileURL } from "node:url";

const SKILL_DIR = join(dirname(fileURLToPath(import.meta.url)), "..");
// Outside the skill folder: an installed plugin's folder is replaced on every update.
const PLACES_DIR = process.env.RBXTEXT_PLACES_DIR || join(homedir(), ".rbxtext", "places");
const BIN = process.env.RBXTEXT_BIN || "rbxtext";

// Containers listed child-by-child in the map. Missing ones are skipped.
const CONTAINERS = [
  "game.Workspace",
  "game.ReplicatedStorage",
  "game.ReplicatedFirst",
  "game.ServerScriptService",
  "game.ServerStorage",
  "game.StarterGui",
  "game.StarterPack",
  "game.StarterPlayer.StarterPlayerScripts",
  "game.StarterPlayer.StarterCharacterScripts",
  "game.Teams",
];
// Where scripts are inventoried (Workspace too: scripts in models are common).
const SCRIPT_ROOTS = CONTAINERS.filter((c) => c !== "game.Teams");
const SCRIPT_LIMIT = 1000;
const CHILD_LIMIT = 25;
const NAMES_PER_GROUP = 30;

// ---------------------------------------------------------------- place identity

function slug(text) {
  return text.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "place";
}

// Folder name for a place: published-<id>, or <file-slug>--<ext> for a local file.
export function placeKey(name, placeId = 0) {
  if (Number(placeId) > 0) return `published-${Number(placeId)}`;
  const m = /^(.*)\.(rbxlx?)$/i.exec(name);
  return m ? `${slug(m[1])}--${m[2].toLowerCase()}` : slug(name);
}

// Single-file layout used before per-place folders: places/<slug>.md
function legacyFile(name) {
  return join(PLACES_DIR, `${slug(name.replace(/\.rbxlx?$/i, ""))}.md`);
}

// ---------------------------------------------------------------- rbxtext

function rbxtext(args, input) {
  const r = spawnSync(BIN, args, {
    input,
    encoding: "utf8",
    shell: process.platform === "win32", // npm installs rbxtext as a .cmd shim
    windowsHide: true,
    maxBuffer: 64 * 1024 * 1024,
  });
  if (r.error) throw r.error;
  return { code: r.status ?? 1, out: r.stdout ?? "", err: r.stderr ?? "" };
}

// Split `rbxtext batch` output into { command: lines[] }.
function parseBatch(out) {
  const results = new Map();
  let cur = null;
  for (const line of out.split(/\r?\n/)) {
    if (line.startsWith("> ")) {
      cur = line.slice(2);
      results.set(cur, []);
    } else if (cur !== null && line !== "") {
      results.get(cur).push(line);
    }
  }
  return results;
}

// ---------------------------------------------------------------- compact script inventory

// Split a path into segments, keeping quoted names ("a.b") and [n]/[*] intact.
export function splitPath(path) {
  const segs = [];
  let cur = "";
  let quoted = false;
  for (let i = 0; i < path.length; i++) {
    const ch = path[i];
    if (quoted) {
      cur += ch;
      if (ch === "\\" && i + 1 < path.length) cur += path[++i];
      else if (ch === '"') quoted = false;
    } else if (ch === '"') {
      cur += ch;
      quoted = true;
    } else if (ch === ".") {
      segs.push(cur);
      cur = "";
    } else {
      cur += ch;
    }
  }
  segs.push(cur);
  return segs;
}

// Listing lines (`path<Class> xN +M`) -> one line per folder: `.Rel.Path: A, B (Script), C x3`.
// Folders that differ in a single segment and hold the same scripts merge into one `*` line.
export function compactScripts(lines, root) {
  const groups = new Map(); // parent path -> [{ name, cls, count }]
  for (const raw of lines) {
    const m = /^(.*)<([^>]*)>(?: x(\d+))?(?: \+\d+)?$/.exec(raw.trim());
    if (!m) continue;
    const segs = splitPath(m[1]);
    const name = segs.pop();
    const parent = segs.join(".");
    if (!groups.has(parent)) groups.set(parent, []);
    groups.get(parent).push({ name, cls: m[2], count: Number(m[3] || 1) });
  }

  const label = (e) =>
    e.name + (e.cls === "ModuleScript" ? "" : ` (${e.cls})`) + (e.count > 1 ? ` x${e.count}` : "");
  let entries = [...groups].map(([parent, items]) => ({
    segs: splitPath(parent),
    sig: items.map(label).join(", "),
    items,
    times: 1,
  }));

  // Merge sibling folders with identical contents, varying in exactly one segment.
  for (let changed = true; changed; ) {
    changed = false;
    const buckets = new Map();
    for (const e of entries) {
      for (let i = 0; i < e.segs.length; i++) {
        if (e.segs[i] === "*") continue;
        const key = `${e.segs.length}|${i}|${e.segs.map((s, j) => (j === i ? "*" : s)).join(".")}|${e.sig}`;
        if (!buckets.has(key)) buckets.set(key, { i, list: [] });
        buckets.get(key).list.push(e);
      }
    }
    const best = [...buckets.values()].filter((b) => b.list.length > 1).sort((a, b) => b.list.length - a.list.length)[0];
    if (best) {
      const first = best.list[0];
      const merged = {
        segs: first.segs.map((s, j) => (j === best.i ? "*" : s)),
        sig: first.sig,
        items: first.items,
        times: best.list.reduce((n, e) => n + e.times, 0),
      };
      entries = entries.filter((e) => !best.list.includes(e));
      entries.push(merged);
      changed = true;
    }
  }

  const out = [];
  for (const e of entries.sort((a, b) => a.segs.join(".").localeCompare(b.segs.join(".")))) {
    let path = e.segs.join(".");
    path = path === root ? "." : path.startsWith(root + ".") ? path.slice(root.length) : path;
    const names = e.items.map(label);
    const shown = names.slice(0, NAMES_PER_GROUP).join(", ") + (names.length > NAMES_PER_GROUP ? `, ... +${names.length - NAMES_PER_GROUP} more` : "");
    out.push(`  ${path}: ${shown}${e.times > 1 ? `  (in ${e.times} places)` : ""}`);
  }
  return out;
}

// ---------------------------------------------------------------- map

function buildMap(place) {
  const cmds = [
    ...CONTAINERS.map((c) => `get children ${c}`),
    ...SCRIPT_ROOTS.map((c) => `get descendants ${c} --class LuaSourceContainer --limit ${SCRIPT_LIMIT}`),
    "get summary game.Workspace",
  ];
  const r = rbxtext(["batch"], cmds.join("\n") + "\n");
  if (r.code === 2 || r.code === 7) {
    process.stderr.write(r.err || r.out);
    process.exit(r.code);
  }
  const res = parseBatch(r.out);
  const ok = (cmd) => {
    const lines = res.get(cmd) ?? [];
    return lines.length && lines[0].startsWith("! ") ? null : lines;
  };

  const out = [`# Map: ${place} (generated ${new Date().toISOString().slice(0, 10)} by place.mjs --map)`, ""];
  out.push("Listings collapse same-named siblings: `Name[*]<Class> xN` (a valid wildcard path).", "");
  out.push("## Top-level contents", "");
  for (const c of CONTAINERS) {
    const lines = ok(`get children ${c}`);
    if (!lines || lines[0] === "(none)") continue;
    const shown = lines.slice(0, CHILD_LIMIT).map((l) => l.replace(c + ".", "  ."));
    if (lines.length > CHILD_LIMIT) shown.push(`  ... ${lines.length - CHILD_LIMIT} more (rbxtext get children ${c})`);
    out.push(c, ...shown, "");
  }

  out.push("## Scripts", "", "One line per folder; ModuleScripts unless marked; `*` = same scripts in several folders.", "");
  let any = false;
  for (const c of SCRIPT_ROOTS) {
    const lines = ok(`get descendants ${c} --class LuaSourceContainer --limit ${SCRIPT_LIMIT}`);
    if (!lines || lines[0] === "(none)") continue;
    any = true;
    out.push(c, ...compactScripts(lines, c), "");
  }
  if (!any) out.push("(none)", "");

  const summary = ok("get summary game.Workspace");
  if (summary) {
    out.push("## Workspace", "", summary[0], summary.slice(1, 9).join(", "), "");
  }
  return out.join("\n").trimEnd() + "\n";
}

// ---------------------------------------------------------------- files

const NOTES_TEMPLATE = (place) => `# Notes: ${place}

<!-- Facts about this place, one line each, path first. Fix or delete lines that turn out wrong. -->
`;

const RECIPES_TEMPLATE = (place) => `# Recipes: ${place}

<!-- How to do recurring tasks in this place, worked out by doing them. One "## <task>" each:
     numbered steps with exact paths and commands, then gotchas. Update a recipe when it is wrong. -->
`;

// Move places/<slug>.md (old single-file layout) into the folder: Notes -> notes.md, Map -> map.md.
function migrateLegacy(name, dir) {
  const file = legacyFile(name);
  if (!existsSync(file) || existsSync(join(dir, "notes.md"))) return false;
  const text = readFileSync(file, "utf8").replace(/^\uFEFF/, "").replace(/\r\n/g, "\n");
  const a = text.indexOf("<!-- map:start -->");
  const b = text.indexOf("<!-- map:end -->");
  let notes = a >= 0 ? text.slice(0, a) : text;
  notes = notes.replace(/^# Place: .*\n+/, "").replace(/^## Notes\s*\n+/m, "").replace(/<!--[\s\S]*?-->\n?/, "").trim();
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "notes.md"), NOTES_TEMPLATE(name) + (notes ? "\n" + notes + "\n" : ""));
  if (a >= 0 && b > a) writeFileSync(join(dir, "map.md"), text.slice(a + 18, b).trim() + "\n");
  renameSync(file, file + ".migrated");
  return true;
}

// Rewrite a "# <kind>: <old name>" first line to the live place name.
export function syncHeading(file, kind, place) {
  const text = readFileSync(file, "utf8");
  const re = new RegExp(`^(\uFEFF?)# ${kind}: (.*)$`, "m");
  const m = re.exec(text);
  if (!m || m.index !== 0 || m[2] === place) return false;
  writeFileSync(file, text.replace(re, `$1# ${kind}: ${place}`));
  return true;
}

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : undefined;
}
const has = (name) => process.argv.includes(`--${name}`);

function main() {
  let place = arg("place");
  let placeId = Number(arg("place-id")) || 0;
  let statusText = "";
  if (!place) {
    let r;
    try {
      r = rbxtext(["status"]);
    } catch (e) {
      console.log(`rbxtext not runnable (${e.code || e.message}). Run /rbxtext:setup in Claude Code.`);
      process.exit(1);
    }
    statusText = (r.out + r.err).trim();
    if (/not recognized|not found|ENOENT/i.test(statusText) && !/^bridge:/m.test(statusText)) {
      console.log("rbxtext is not on PATH. Run /rbxtext:setup in Claude Code.");
      process.exit(1);
    }
    const m = /studio: connected to "(.*)" \((?:place id (\d+), )?/.exec(statusText);
    if (!m) {
      console.log(statusText || "studio: not connected");
      console.log("See reference/troubleshooting.md. Pass --place NAME [--place-id N] to read saved knowledge offline.");
      process.exit(2);
    }
    place = m[1];
    placeId = Number(m[2]) || 0;
  }

  const dir = join(PLACES_DIR, placeKey(place, placeId));
  if (has("path")) {
    console.log(dir);
    return;
  }
  const migrated = migrateLegacy(place, dir);
  mkdirSync(dir, { recursive: true });
  const notes = join(dir, "notes.md");
  const recipes = join(dir, "recipes.md");
  const map = join(dir, "map.md");
  if (!existsSync(notes)) writeFileSync(notes, NOTES_TEMPLATE(place));
  if (!existsSync(recipes)) writeFileSync(recipes, RECIPES_TEMPLATE(place));
  // A published place keeps its folder when it is renamed: keep the headings current.
  syncHeading(notes, "Notes", place);
  syncHeading(recipes, "Recipes", place);

  if (has("map")) {
    writeFileSync(map, buildMap(place));
    console.log(`wrote ${map}\n`);
  }

  if (statusText) console.log(statusText);
  if (migrated) console.log(`moved ${legacyFile(place)} into ${dir}`);
  if (placeId === 0 && !/\.rbxlx?$/i.test(place)) {
    console.log(`note: "${place}" is not a saved file or a published place; unsaved places with this name share one folder.`);
  }
  console.log(`place folder: ${dir}\n`);
  for (const f of [notes, recipes]) process.stdout.write(readFileSync(f, "utf8").trimEnd() + "\n\n");
  if (existsSync(map)) process.stdout.write(readFileSync(map, "utf8"));
  else console.log(`no map yet. Run: node "${join(SKILL_DIR, "scripts", "place.mjs")}" --map`);
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) main();
