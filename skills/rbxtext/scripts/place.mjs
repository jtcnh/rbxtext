#!/usr/bin/env node
// What is known about the place open in Studio: a central index plus one small
// file per topic, so an agent loads only the index and opens what it needs.
//
//   node place.mjs                    status + index.md of the open place
//   node place.mjs --find <words..>   index entries matching every word; falls back to file text
//   node place.mjs --new note|recipe "<title>"   create a file with front matter, print its path
//   node place.mjs --index            rebuild index.md from the files' front matter and print it
//   node place.mjs --map              (re)generate map/*.md, then the index
//   node place.mjs --path             print only the place's folder
//   --place NAME [--place-id N]       use these instead of asking Studio (works offline)
//
// One folder per place under places/:
//   published-<PlaceId>/  a published place (PlaceId > 0)
//   <file-name>--<ext>/   a local file: "This Is A Place.rbxlx" -> this-is-a-place--rbxlx
//     index.md            generated: every file below with its description and keywords
//     notes/<topic>.md    facts about one area of the place (written by agents)
//     recipes/<task>.md   how to do one recurring task here (written by agents)
//     map/*.md            generated layout and script inventory, one file per service
// Every file starts with front matter:
//   ---
//   description: one line saying what is in it
//   keywords: comma, separated, words, to find it by
//   ---

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { homedir } from "node:os";
import { fileURLToPath, pathToFileURL } from "node:url";

const SKILL_DIR = join(dirname(fileURLToPath(import.meta.url)), "..");
// Outside the skill folder: an installed plugin's folder is replaced on every update.
const PLACES_DIR = process.env.RBXTEXT_PLACES_DIR || join(homedir(), ".rbxtext", "places");
const BIN = process.env.RBXTEXT_BIN || "rbxtext";
const SELF = join(SKILL_DIR, "scripts", "place.mjs");

// Containers listed child-by-child in the map, one file each. Missing ones are skipped.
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
const CHILD_LIMIT = 60;
const NAMES_PER_GROUP = 30;
const MAX_KEYWORDS = 20;

const SECTIONS = [
  { dir: "notes", kind: "note", heading: "Notes - facts about this place" },
  { dir: "recipes", kind: "recipe", heading: "Recipes - how to do recurring tasks here" },
  { dir: "map", kind: "map", heading: "Map - generated layout and scripts" },
];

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

// ---------------------------------------------------------------- front matter

// "---\nkey: value\n---\n<body>" -> { meta: { description, keywords[], ... }, body }
export function parseFrontMatter(text) {
  text = text.replace(/^﻿/, "").replace(/\r\n/g, "\n");
  const m = /^---\n([\s\S]*?)\n---\n?/.exec(text);
  if (!m) return { meta: { keywords: [] }, body: text };
  const meta = {};
  for (const line of m[1].split("\n")) {
    const kv = /^([A-Za-z_-]+):\s*(.*)$/.exec(line);
    if (kv) meta[kv[1].toLowerCase()] = kv[2].trim();
  }
  meta.keywords = (meta.keywords ?? "").split(",").map((k) => k.trim()).filter(Boolean);
  return { meta, body: text.slice(m[0].length) };
}

function frontMatter(meta) {
  const lines = ["---", `description: ${meta.description ?? ""}`, `keywords: ${(meta.keywords ?? []).join(", ")}`];
  if (meta.generated) lines.push(`generated: ${meta.generated}`);
  return lines.join("\n") + "\n---\n";
}

function titleOf(body, fallback) {
  const m = /^# (.+)$/m.exec(body);
  return m ? m[1].trim() : fallback;
}

// "StarterPlayerScripts" -> "starter-player-scripts"
function kebab(name) {
  return slug(name.replace(/([a-z0-9])([A-Z])/g, "$1-$2"));
}

// Last segment of a listing line or path, without [n]/[*], quotes and <Class>.
function leafName(line) {
  const path = line.trim().replace(/<.*$/, "");
  const segs = splitPath(path);
  return (segs[segs.length - 1] ?? "").replace(/\[[^\]]*\]$/, "").replace(/^"(.*)"$/, "$1");
}

function uniqueKeywords(words, max = MAX_KEYWORDS) {
  const seen = new Set();
  const out = [];
  for (const w of words) {
    const k = w.trim();
    if (!k || k === "*" || seen.has(k.toLowerCase())) continue;
    seen.add(k.toLowerCase());
    out.push(k);
    if (out.length >= max) break;
  }
  return out;
}

// Keywords from free text: instance names in game.* paths, then backticked words.
export function keywordsFrom(text, max = MAX_KEYWORDS) {
  const words = [];
  for (const m of text.matchAll(/\bgame((?:\.(?:"[^"]*"|[A-Za-z0-9_*]+)(?:\[[^\]]*\])?)+)/g)) {
    for (const seg of splitPath(m[1].slice(1)).slice(1)) words.push(seg.replace(/\[[^\]]*\]$/, "").replace(/^"(.*)"$/, "$1"));
  }
  for (const m of text.matchAll(/`([A-Za-z_][A-Za-z0-9_]{2,})`/g)) words.push(m[1]);
  return uniqueKeywords(words, max);
}

const STOPWORDS = new Set(["add", "and", "the", "for", "with", "new", "how", "from", "into", "make", "set", "get", "all", "one"]);
function titleWords(title) {
  return title.toLowerCase().split(/\W+/).filter((w) => w.length > 2 && !STOPWORDS.has(w));
}

// First real line of a recipe (its first step), as a short description.
export function firstStep(body, fallback) {
  const line = body.split("\n").map((l) => l.replace(/^\s*(?:\d+[.)]|[-*])\s*/, "").trim()).find((l) => l && !l.startsWith("<!--"));
  if (!line) return fallback;
  return line.length > 90 ? line.slice(0, 87) + "..." : line;
}

function uniquePath(dir, base) {
  let file = join(dir, `${base}.md`);
  for (let n = 2; existsSync(file); n++) file = join(dir, `${base}-${n}.md`);
  return file;
}

// ---------------------------------------------------------------- map

function buildMap(place, dir) {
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
    return lines.length === 0 || lines[0].startsWith("! ") || lines[0] === "(none)" ? null : lines;
  };

  const date = new Date().toISOString().slice(0, 10);
  const mapDir = join(dir, "map");
  mkdirSync(mapDir, { recursive: true });
  const written = new Set();
  const write = (name, meta, body) => {
    writeFileSync(join(mapDir, name), frontMatter({ ...meta, generated: date }) + body.trimEnd() + "\n");
    written.add(name);
  };

  for (const c of CONTAINERS) {
    const children = ok(`get children ${c}`);
    const scripts = SCRIPT_ROOTS.includes(c) ? ok(`get descendants ${c} --class LuaSourceContainer --limit ${SCRIPT_LIMIT}`) : null;
    if (!children && !scripts) continue;
    const nScripts = (scripts ?? []).reduce((n, l) => n + Number(/ x(\d+)/.exec(l)?.[1] ?? 1), 0);
    const body = [`# Map: ${c}`, ""];
    if (children) {
      body.push(`## Children (${children.length})`, "", "Same-named siblings collapse to `Name[*]<Class> xN`; `+N` = child count.", "", "```");
      body.push(...children.slice(0, CHILD_LIMIT).map((l) => l.replace(c + ".", ".")));
      if (children.length > CHILD_LIMIT) body.push(`... ${children.length - CHILD_LIMIT} more (rbxtext get children ${c})`);
      body.push("```", "");
    }
    if (scripts) {
      body.push(`## Scripts (${nScripts})`, "", "One line per folder; ModuleScripts unless marked; `*` = same scripts in several folders.", "", "```");
      body.push(...compactScripts(scripts, c).map((l) => l.replace(/^ {2}/, "")), "```", "");
    }
    write(`${kebab(c.split(".").pop())}.md`, {
      description: `${children?.length ?? 0} children${scripts ? `, ${nScripts} scripts` : ""}`,
      keywords: uniqueKeywords([...(children ?? []).slice(0, 12).map(leafName), ...(scripts ?? []).map(leafName)]),
    }, body.join("\n"));
  }

  const summary = ok("get summary game.Workspace");
  if (summary) {
    const classes = summary.slice(1, 13);
    write("overview.md", {
      description: `Workspace size and instance counts by class (${summary[0]})`,
      keywords: uniqueKeywords(["overview", "summary", ...classes.map((l) => l.split(" ")[0])]),
    }, [`# Map overview: ${place}`, "", `Generated ${date}. Workspace: ${summary[0]}.`, "", "```", ...classes, "```"].join("\n"));
  }

  // Drop generated files for containers that are gone; leave anything hand-written.
  for (const f of readdirSync(mapDir)) {
    if (!f.endsWith(".md") || written.has(f)) continue;
    if (parseFrontMatter(readFileSync(join(mapDir, f), "utf8")).meta.generated) rmSync(join(mapDir, f));
  }
  return written.size;
}

// ---------------------------------------------------------------- index

// Every .md under notes/, recipes/, map/ with its title and front matter.
function listEntries(dir) {
  const entries = [];
  for (const s of SECTIONS) {
    const d = join(dir, s.dir);
    if (!existsSync(d)) continue;
    for (const f of readdirSync(d).filter((f) => f.endsWith(".md")).sort()) {
      const text = readFileSync(join(d, f), "utf8");
      const { meta, body } = parseFrontMatter(text);
      entries.push({ section: s.dir, rel: `${s.dir}/${f}`, title: titleOf(body, f.slice(0, -3)), meta, body });
    }
  }
  return entries;
}

export function renderIndex(place, dir, entries) {
  const out = [
    `# Index: ${place}`,
    "",
    "<!-- Generated by place.mjs from each file's front matter (description, keywords). Edit those files, not this one. -->",
    "",
    `Folder: ${dir}`,
    "Open only the files you need. Search: `place.mjs --find <words>`. Add: `place.mjs --new note|recipe \"<title>\"`.",
    "",
  ];
  for (const s of SECTIONS) {
    const list = entries.filter((e) => e.section === s.dir);
    let heading = s.heading;
    if (s.dir === "map") {
      const dates = list.map((e) => e.meta.generated).filter(Boolean).sort();
      if (dates.length) heading += ` (${dates[dates.length - 1]}; refresh with --map)`;
    }
    out.push(`## ${heading}`, "");
    if (list.length === 0) {
      out.push(s.dir === "map" ? "(none yet: run place.mjs --map)" : `(none yet: place.mjs --new ${s.kind} "<title>")`, "");
      continue;
    }
    for (const e of list) {
      const desc = e.meta.description && !/^TODO\b/.test(e.meta.description) ? e.meta.description : "(no description: fill in its front matter)";
      const kw = e.meta.keywords.length ? ` Keywords: ${e.meta.keywords.join(", ")}` : "";
      out.push(`- [${e.title}](${e.rel}) - ${desc}.${kw}`.replace(/\.\. Keywords/, ". Keywords").replace(/\.\.$/, "."));
    }
    out.push("");
  }
  return out.join("\n").trimEnd() + "\n";
}

function writeIndex(place, dir) {
  const text = renderIndex(place, dir, listEntries(dir));
  writeFileSync(join(dir, "index.md"), text);
  return text;
}

// Entries whose title, description, keywords or file name contain every word;
// if none, lines in the files' text that do.
export function findInEntries(entries, words) {
  const ws = words.map((w) => w.toLowerCase());
  const hits = entries.filter((e) => {
    const hay = [e.title, e.rel, e.meta.description ?? "", e.meta.keywords.join(" ")].join(" ").toLowerCase();
    return ws.every((w) => hay.includes(w));
  });
  if (hits.length) return hits.map((e) => `${e.rel} - ${e.title}: ${e.meta.description ?? ""}`);
  const lines = [];
  for (const e of entries) {
    e.body.split("\n").forEach((line, i) => {
      if (ws.every((w) => line.toLowerCase().includes(w))) lines.push(`${e.rel}:${i + 1}: ${line.trim()}`);
    });
  }
  return lines.slice(0, 30);
}

// ---------------------------------------------------------------- new files

function newEntry(dir, kind, title) {
  const s = SECTIONS.find((x) => x.kind === kind && x.dir !== "map");
  if (!s) {
    console.log("usage: place.mjs --new note|recipe \"<title>\"");
    process.exit(1);
  }
  const d = join(dir, s.dir);
  mkdirSync(d, { recursive: true });
  const file = uniquePath(d, slug(title));
  const body =
    kind === "note"
      ? `# ${title}\n\n<!-- One fact per line, path first: - game.X.Y - what it is / does -->\n`
      : `# ${title}\n\n1. <step with exact path and command>\n\nGotchas:\n- \n`;
  writeFileSync(file, frontMatter({ description: "TODO one line: what this file covers", keywords: uniqueKeywords(titleWords(title)) }) + body);
  return file;
}

// ---------------------------------------------------------------- migrations

// Single-file layout used before per-place folders: places/<slug>.md
function legacyFile(name) {
  return join(PLACES_DIR, `${slug(name.replace(/\.rbxlx?$/i, ""))}.md`);
}

// places/<slug>.md -> notes.md (+ map.md); migrateFlat then splits those up.
function migrateLegacy(name, dir) {
  const file = legacyFile(name);
  if (!existsSync(file) || existsSync(join(dir, "index.md")) || existsSync(join(dir, "notes.md"))) return false;
  const text = readFileSync(file, "utf8").replace(/^﻿/, "").replace(/\r\n/g, "\n");
  const a = text.indexOf("<!-- map:start -->");
  let notes = a >= 0 ? text.slice(0, a) : text;
  notes = notes.replace(/^# Place: .*\n+/, "").replace(/^## Notes\s*\n+/m, "");
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "notes.md"), `# Notes: ${name}\n\n${notes}`);
  renameSync(file, file + ".migrated");
  return true;
}

// Strip the "# Kind: place" heading and HTML comments left by the old templates.
function stripTemplate(text) {
  return text.replace(/^﻿/, "").replace(/\r\n/g, "\n").replace(/^# (Notes|Recipes): .*\n/, "").replace(/<!--[\s\S]*?-->\n?/g, "").trim();
}

// recipes.md text -> [{ title, body }], one per "## " heading.
export function splitRecipes(text) {
  const clean = stripTemplate(text);
  const parts = clean.split(/^## /m);
  const out = [];
  const lead = parts.shift().trim();
  if (lead) out.push({ title: "General", body: lead });
  for (const p of parts) {
    const nl = p.indexOf("\n");
    const title = (nl < 0 ? p : p.slice(0, nl)).trim();
    out.push({ title, body: nl < 0 ? "" : p.slice(nl + 1).trim() });
  }
  return out;
}

// notes.md / recipes.md / map.md (one file each) -> notes/, recipes/, map/ with front matter.
function migrateFlat(dir) {
  const msgs = [];
  const notesFile = join(dir, "notes.md");
  if (existsSync(notesFile)) {
    const notes = stripTemplate(readFileSync(notesFile, "utf8"));
    if (notes) {
      mkdirSync(join(dir, "notes"), { recursive: true });
      const file = uniquePath(join(dir, "notes"), "general");
      writeFileSync(file, frontMatter({
        description: "General facts moved from notes.md; move related lines into their own topic files",
        keywords: keywordsFrom(notes),
      }) + `# General notes\n\n${notes}\n`);
      msgs.push(`moved notes.md -> notes/${file.split(/[\\/]/).pop()} (split it into topic files as you touch it)`);
    }
    renameSync(notesFile, notesFile + ".migrated");
  }
  const recipesFile = join(dir, "recipes.md");
  if (existsSync(recipesFile)) {
    const recipes = splitRecipes(readFileSync(recipesFile, "utf8"));
    if (recipes.length) mkdirSync(join(dir, "recipes"), { recursive: true });
    for (const r of recipes) {
      const file = uniquePath(join(dir, "recipes"), slug(r.title));
      writeFileSync(file, frontMatter({ description: `Starts: ${firstStep(r.body, r.title)}`, keywords: uniqueKeywords([...titleWords(r.title), ...keywordsFrom(r.body)]) }) + `# ${r.title}\n\n${r.body}\n`);
    }
    if (recipes.length) msgs.push(`split recipes.md into ${recipes.length} file(s) under recipes/`);
    renameSync(recipesFile, recipesFile + ".migrated");
  }
  const mapFile = join(dir, "map.md");
  if (existsSync(mapFile)) {
    rmSync(mapFile);
    msgs.push("removed the old map.md: run place.mjs --map to regenerate it as map/*.md");
  }
  return msgs;
}

// ---------------------------------------------------------------- main

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : undefined;
}
const has = (name) => process.argv.includes(`--${name}`);
// Every argument after --name up to the next --option.
function argList(name) {
  const i = process.argv.indexOf(`--${name}`);
  if (i < 0) return [];
  const out = [];
  for (const a of process.argv.slice(i + 1)) {
    if (a.startsWith("--")) break;
    out.push(a);
  }
  return out;
}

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
  const msgs = [];
  if (migrateLegacy(place, dir)) msgs.push(`moved ${legacyFile(place)} into ${dir}`);
  mkdirSync(dir, { recursive: true });
  msgs.push(...migrateFlat(dir));

  if (has("new")) {
    const [kind, ...words] = argList("new");
    const file = newEntry(dir, kind, words.join(" ") || "untitled");
    writeIndex(place, dir);
    console.log(`created ${file}\nFill in description and keywords, then the content. The index updates on the next place.mjs run.`);
    return;
  }

  if (has("map")) {
    const n = buildMap(place, dir);
    console.log(`wrote ${n} file(s) in ${join(dir, "map")}`);
  }
  const index = writeIndex(place, dir);

  if (has("find")) {
    const words = argList("find");
    if (!words.length) {
      console.log("usage: place.mjs --find <word> [word...]");
      process.exit(1);
    }
    const hits = findInEntries(listEntries(dir), words);
    console.log(hits.length ? hits.join("\n") : `nothing matches "${words.join(" ")}" in ${dir}`);
    return;
  }
  if (has("index")) {
    process.stdout.write(index);
    return;
  }

  if (statusText) console.log(statusText);
  for (const m of msgs) console.log(m);
  if (placeId === 0 && !/\.rbxlx?$/i.test(place)) {
    console.log(`note: "${place}" is not a saved file or a published place; unsaved places with this name share one folder.`);
  }
  console.log("");
  process.stdout.write(index);
  if (!existsSync(join(dir, "map")) || readdirSync(join(dir, "map")).length === 0) {
    console.log(`\nno map yet. Run: node "${SELF}" --map`);
  }
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) main();
