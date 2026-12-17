#!/usr/bin/env node
// Prints the saved map for the place open in Studio, or builds one with --map.
//
//   node place.mjs            status + places/<place>.md (if it exists)
//   node place.mjs --map      (re)generate the Map section; Notes are kept
//   node place.mjs --path     print only the map file's path
//   --place NAME              use NAME instead of asking Studio (works offline)
//
// The map file has two parts: "Notes" (written by agents/users, never touched
// by this script) and the generated "Map" between the map:start/map:end markers.

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const SKILL_DIR = join(dirname(fileURLToPath(import.meta.url)), "..");
const PLACES_DIR = process.env.RBXTEXT_PLACES_DIR || join(SKILL_DIR, "places");
const BIN = process.env.RBXTEXT_BIN || "rbxtext";

const START = "<!-- map:start -->";
const END = "<!-- map:end -->";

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
const SCRIPT_LIMIT = 400;
const CHILD_LIMIT = 40;

function rbxtext(args, input) {
  const r = spawnSync(BIN, args, {
    input,
    encoding: "utf8",
    shell: process.platform === "win32", // npm installs rbxtext as a .cmd shim
    windowsHide: true,
  });
  if (r.error) throw r.error;
  return { code: r.status ?? 1, out: r.stdout ?? "", err: r.stderr ?? "" };
}

function slug(name) {
  return name.toLowerCase().replace(/\.rbxlx?$/, "").replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "place";
}

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : undefined;
}
const has = (name) => process.argv.includes(`--${name}`);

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

function buildMap() {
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

  const out = [`## Map (generated ${new Date().toISOString().slice(0, 10)} by place.mjs --map)`, ""];
  out.push("### Top-level contents", "");
  for (const c of CONTAINERS) {
    const lines = ok(`get children ${c}`);
    if (!lines || lines[0] === "(none)") continue;
    const shown = lines.slice(0, CHILD_LIMIT).map((l) => l.replace(c + ".", "  ."));
    if (lines.length > CHILD_LIMIT) shown.push(`  ... ${lines.length - CHILD_LIMIT} more (rbxtext get children ${c})`);
    out.push(`${c}`, "```", ...shown, "```", "");
  }

  out.push("### Scripts", "");
  let any = false;
  for (const c of SCRIPT_ROOTS) {
    const lines = ok(`get descendants ${c} --class LuaSourceContainer --limit ${SCRIPT_LIMIT}`);
    if (!lines || lines[0] === "(none)") continue;
    any = true;
    out.push("```", ...lines.map((l) => l.replace(/ \+\d+$/, "")), "```", "");
  }
  if (!any) out.push("(none)", "");

  const summary = ok("get summary game.Workspace");
  if (summary) {
    out.push("### Workspace summary (top classes)", "```", ...summary.slice(0, 16), "```", "");
  }
  return out.join("\n").trimEnd();
}

function newFile(place, map) {
  return [
    `# Place: ${place}`,
    "",
    "## Notes",
    "",
    "<!-- Agents: add one line per thing worth remembering, path first. Keep it current. -->",
    "",
    START,
    map,
    END,
    "",
  ].join("\n");
}

function main() {
  let place = arg("place");
  let statusText = "";
  if (!place) {
    let r;
    try {
      r = rbxtext(["status"]);
    } catch (e) {
      console.log(`rbxtext not runnable (${e.code || e.message}). Use the rbxtext-setup skill.`);
      process.exit(1);
    }
    statusText = (r.out + r.err).trim();
    if (/not recognized|not found|ENOENT/i.test(statusText) && !/^bridge:/m.test(statusText)) {
      console.log("rbxtext is not on PATH. Use the rbxtext-setup skill.");
      process.exit(1);
    }
    const m = /studio: connected to "(.*)"/.exec(statusText);
    if (!m) {
      console.log(statusText || "studio: not connected");
      console.log("See reference/troubleshooting.md. Pass --place NAME to read a saved map offline.");
      process.exit(2);
    }
    place = m[1];
  }

  mkdirSync(PLACES_DIR, { recursive: true });
  const file = join(PLACES_DIR, `${slug(place)}.md`);
  if (has("path")) {
    console.log(file);
    return;
  }

  if (has("map")) {
    const map = buildMap();
    let text;
    if (existsSync(file)) {
      const old = readFileSync(file, "utf8");
      const a = old.indexOf(START);
      const b = old.indexOf(END);
      text = a >= 0 && b > a ? old.slice(0, a + START.length) + "\n" + map + "\n" + old.slice(b) : old.trimEnd() + "\n\n" + START + "\n" + map + "\n" + END + "\n";
    } else {
      text = newFile(place, map);
    }
    writeFileSync(file, text);
    console.log(`wrote ${file}\n`);
  }

  if (statusText) console.log(statusText);
  if (/^place\d*$/i.test(slug(place))) {
    console.log(`note: "${place}" looks like an unsaved/default place name; maps for different unsaved places share one file.`);
  }
  if (!existsSync(file)) {
    console.log(`no map yet for "${place}" (${file}). Run: node "${join(SKILL_DIR, "scripts", "place.mjs")}" --map`);
    return;
  }
  console.log(`map: ${file}\n`);
  process.stdout.write(readFileSync(file, "utf8"));
}

main();
