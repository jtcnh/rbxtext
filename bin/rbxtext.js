#!/usr/bin/env node
// rbxtext: read and edit a running Roblox Studio place from the command line.

import { spawn } from "node:child_process";
import { copyFileSync, mkdirSync, openSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { homedir, platform } from "node:os";
import { startServer } from "../src/server.js";
import { loadApiDump, CACHE_DIR } from "../src/apidump.js";

const SELF = fileURLToPath(import.meta.url);
const DEFAULT_PORT = Number(process.env.RBXTEXT_PORT) || 7878;

const HELP = `rbxtext - read and edit the open Roblox Studio place

READ
  get property    <path>.<Prop>      value of one property
  get allprops    <path> [--all]     non-default properties, @attributes, #Tags
                                     (--all: every property, read-only marked (ro))
  get children    <path> [--expand]  one line per child; same-named siblings
                                     collapse to Name[*]<Class> xN (--expand: one each);
                                     default-named models/folders get a (what it is) hint
  get descendants <path> [--depth N] [--limit N] [--class C] [--name S] [--expand]
  get parent      <path>
  get class       <path>
  get attribute   <path>.<Attr>
  get attributes  <path>
  get tags        <path>
  get source      <path> [--lines A-B]   script source with line numbers
  get bounds      <path>             position/size/rotation (models, parts, folders)
  get pivot       <path>             pivot CFrame of a model or part
  get near <path|x,y,z> [--size x,y,z] [--rot rx,ry,rz] [--radius R] [--limit N]
           [--exact] [--parts]       is a box clear? first line says "clear" or "N overlaps";
                                     --exact tests real rotated boxes, --parts lists each part
  get view                           Studio camera: world axes of screen right/up, ground
                                     point under the view centre, px per stud
  get project     <path|x,y,z>       where it is on screen: u,v (0..1 from top-left), px
  get summary     <path>             descendant count by class
  get selection                      what is selected in Studio

WRITE (each is one undo step in Studio)
  set property  <path>.<Prop> <value>    value "-" reads stdin (e.g. for Source)
  set parent    <path> <newParentPath>
  set attribute <path>.<Attr> <value> [--type T]   value nil removes it
  set tags      <path> <a,b,c>               replaces all tags ("" clears)
  create  <ClassName> <path> [Prop=Value ...] [--like <path>]
                                             path ends with the new name; --like copies look,
                                             behaviour, attributes and tags; Prop=Value win
  clone   <path> [<newParentPath>] [--name N] [--by dx,dy,dz | --to x,y,z[,rx,ry,rz]]
  move    <path> --by dx,dy,dz | --to x,y,z[,rx,ry,rz]   pivot-move; --to x,y,z keeps rotation
  resize  <path> --face +X|-X|+Y|-Y|+Z|-Z --by N   grow one face (negative shrinks);
                                             the opposite face stays put (part's own axes)
  split   <path> --at x,y,z --width W [--axis x|y|z]  cut a gap centred on a world point
  split   <path> --axis x|y|z --gap A,B      cut from A to B studs from the part's centre
  destroy <path>

  batch [--strict]                           run one command per stdin line; failures print
                                             "! error" inline and exit 0 (--strict: exit non-zero)

PATHS  game.Workspace.Map.Spawn   (absolute from game)
  Name[n]   n-th child with that name (1-based); shown when siblings share a name
  "a b"     quote names with spaces, dots or brackets: 'game.Workspace."Body Colors"'
WILDCARDS  Name[*] every child called Name   * every child   ** any depth
  for get property/attribute/allprops/class/tags/bounds/pivot/project/children/
  descendants/summary, set, move, resize, destroy;
  narrow with --class C / --name S. A wildcard write is one undo step: all or nothing.
LISTINGS  game.Workspace.Map<Model> +12      <ClassName>, +N = child count, xN = instances
VALUES  same text in get and set: 1,2,3 (Vector3)  #ff8000 (Color3)  Plastic (enum)
  x,y,z[,rx,ry,rz] (CFrame, degrees in (-180,180])  game.Workspace.Part (instance)  nil

BRIDGE  serve | stop | status | install-plugin    (get/set start the bridge if needed)
  --port N (default ${DEFAULT_PORT}, or RBXTEXT_PORT)   --timeout S (default 60)
EXIT  0 ok, 1 usage/error, 2 Studio not connected, 3 not found, 4 ambiguous path,
      5 bad value, 6 read-only, 7 timeout
`;

const EXIT = { usage: 1, error: 1, not_connected: 2, not_found: 3, ambiguous: 4, bad_value: 5, read_only: 6, timeout: 7 };

const GET_MODES = new Set([
  "property", "allprops", "children", "descendants", "parent", "class",
  "attribute", "attributes", "tags", "source", "bounds", "pivot", "near", "summary", "selection",
  "view", "project",
]);
const SET_MODES = new Set(["property", "parent", "attribute", "tags"]);
const REQ_OPTS = ["depth", "limit", "class", "name", "lines", "type", "by", "to", "radius", "size", "rot", "axis", "gap", "at", "width", "face", "like"];
const REQ_BOOLS = ["all", "expand", "exact", "parts"];
const VALUE_FLAGS = new Set([...REQ_OPTS, "port", "timeout"]);
const BOOL_FLAGS = new Set([...REQ_BOOLS, "strict", "help"]);

class UsageError extends Error {}

function die(msg, code = 1) {
  process.stderr.write(`rbxtext: ${msg}\n`);
  process.exit(code);
}

// Split argv-style tokens into positionals and --options. Anything that is not a
// known --flag stays positional, so values like -1,2,3 pass through untouched.
function parseTokens(tokens) {
  const opts = {};
  const pos = [];
  const posIndex = [];
  for (let i = 0; i < tokens.length; i++) {
    const t = tokens[i];
    const m = /^--([a-z]+)(?:=(.*))?$/.exec(t);
    if (m && VALUE_FLAGS.has(m[1])) {
      if (m[2] !== undefined) opts[m[1]] = m[2];
      else if (i + 1 < tokens.length) opts[m[1]] = tokens[++i];
      else throw new UsageError(`--${m[1]} needs a value`);
    } else if (m && BOOL_FLAGS.has(m[1]) && m[2] === undefined) {
      opts[m[1]] = true;
    } else if (t === "-h") {
      opts.help = true;
    } else {
      pos.push(t);
      posIndex.push(i);
    }
  }
  return { opts, pos, posIndex };
}

function need(v, what) {
  if (v === undefined || v === "") throw new UsageError(`missing ${what}`);
  return v;
}

// Turn positionals into a request for the plugin. `rest(i)` returns the value
// text starting at positional i (joined argv, or the raw remainder of a batch line).
function buildRequest(pos, opts, rest, line) {
  const [verb, a, b] = pos;
  const req = { verb, line, opts: {} };
  for (const k of REQ_OPTS) if (opts[k] !== undefined) req.opts[k] = opts[k];
  for (const k of REQ_BOOLS) if (opts[k]) req.opts[k] = true;

  switch (verb) {
    case "get":
      if (!GET_MODES.has(a)) throw new UsageError(`unknown get mode '${a ?? ""}'`);
      req.mode = a;
      if (a !== "selection" && a !== "view") req.path = need(b, "path");
      break;
    case "set":
      if (!SET_MODES.has(a)) throw new UsageError(`'${a ?? ""}' cannot be set (settable: ${[...SET_MODES].join(", ")})`);
      req.mode = a;
      req.path = need(b, "path");
      req.value = rest(3);
      if (req.value === undefined) throw new UsageError("missing value");
      break;
    case "create":
      req.className = need(a, "ClassName");
      req.path = need(b, "path for the new instance");
      req.props = pos.slice(3).map((t) => {
        const eq = t.indexOf("=");
        if (eq <= 0) throw new UsageError(`expected Prop=Value after the path, got '${t}'`);
        return { name: t.slice(0, eq), value: stripOuterQuotes(t.slice(eq + 1)) };
      });
      break;
    case "resize":
      req.path = need(a, "path");
      if (!/^[+-][xyz]$/i.test(opts.face ?? "")) throw new UsageError("resize needs --face +X|-X|+Y|-Y|+Z|-Z");
      if (!Number.isFinite(Number(opts.by))) throw new UsageError("resize needs --by N (studs)");
      break;
    case "split":
      req.path = need(a, "path");
      if (opts.at === undefined && opts.gap === undefined) throw new UsageError("split needs --at x,y,z --width W, or --axis x|y|z --gap A,B");
      break;
    case "clone":
      req.path = need(a, "path");
      if (b !== undefined) req.parent = b;
      break;
    case "move":
      req.path = need(a, "path");
      if (opts.by === undefined && opts.to === undefined) throw new UsageError("move needs --by dx,dy,dz or --to x,y,z[,rx,ry,rz]");
      if (opts.by !== undefined && opts.to !== undefined) throw new UsageError("give --by or --to, not both");
      break;
    case "destroy":
      req.path = need(a, "path");
      break;
    default:
      throw new UsageError(`unknown command '${verb}'. Run rbxtext --help.`);
  }
  return req;
}

// Batch lines: split on whitespace outside quotes, keeping the quotes (paths use them).
function tokenizeLine(line) {
  const tokens = [];
  const starts = [];
  let i = 0;
  while (i < line.length) {
    while (i < line.length && /\s/.test(line[i])) i++;
    if (i >= line.length) break;
    starts.push(i);
    let tok = "";
    let quote = null;
    while (i < line.length && (quote || !/\s/.test(line[i]))) {
      const ch = line[i];
      if (quote) {
        if (ch === "\\" && i + 1 < line.length) {
          tok += ch + line[i + 1];
          i += 2;
          continue;
        }
        if (ch === quote) quote = null;
      } else if (ch === '"' || ch === "'") {
        quote = ch;
      }
      tok += ch;
      i++;
    }
    tokens.push(tok);
  }
  return { tokens, starts };
}

function stripOuterQuotes(s) {
  if (s.length >= 2 && (s[0] === '"' || s[0] === "'") && s[s.length - 1] === s[0]) return s.slice(1, -1);
  return s;
}

async function readStdin() {
  const chunks = [];
  for await (const c of process.stdin) chunks.push(c);
  return Buffer.concat(chunks).toString("utf8");
}

// ---------------------------------------------------------------- bridge I/O

async function bridgeUp(port) {
  try {
    const r = await fetch(`http://127.0.0.1:${port}/status`, { signal: AbortSignal.timeout(2000) });
    return r.ok ? await r.json() : null;
  } catch {
    return null;
  }
}

async function ensureBridge(port) {
  if (await bridgeUp(port)) return;
  mkdirSync(CACHE_DIR, { recursive: true });
  const log = openSync(join(CACHE_DIR, "server.log"), "a");
  spawn(process.execPath, [SELF, "serve", "--port", String(port)], {
    detached: true,
    stdio: ["ignore", log, log],
    windowsHide: true,
  }).unref();
  for (let i = 0; i < 50; i++) {
    await new Promise((r) => setTimeout(r, 100));
    if (await bridgeUp(port)) return;
  }
  die(`could not start the bridge on port ${port}; see ${join(CACHE_DIR, "server.log")}`);
}

async function run(port, timeout, requests) {
  await ensureBridge(port);
  const res = await fetch(`http://127.0.0.1:${port}/command`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ requests, timeoutMs: timeout * 1000 }),
  });
  const body = await res.json();
  if (!body.ok) die(body.error, EXIT[body.code] ?? 1);
  return body.results;
}

// ---------------------------------------------------------------- main

async function main() {
  const argv = process.argv.slice(2);
  let parsed;
  try {
    parsed = parseTokens(argv);
  } catch (e) {
    die(e.message);
  }
  const { opts, pos } = parsed;
  const port = Number(opts.port) || DEFAULT_PORT;
  const timeout = Number(opts.timeout) || 60;

  if (pos.length === 0 || opts.help || pos[0] === "help") {
    process.stdout.write(HELP);
    return;
  }

  switch (pos[0]) {
    case "serve": {
      if (await bridgeUp(port)) die(`a bridge is already running on port ${port}`);
      const log = (m) => console.log(`[${new Date().toISOString().slice(11, 19)}] ${m}`);
      const server = await startServer({ port, log, reflection: loadApiDump(log) });
      server.onShutdown = () => process.exit(0);
      log(`rbxtext bridge listening on http://127.0.0.1:${port}`);
      return;
    }
    case "stop": {
      if (!(await bridgeUp(port))) die(`no bridge running on port ${port}`);
      await fetch(`http://127.0.0.1:${port}/shutdown`, { method: "POST" });
      console.log("bridge stopped");
      return;
    }
    case "status": {
      const s = await bridgeUp(port);
      if (!s) {
        console.log(`bridge: not running (port ${port})`);
        process.exit(EXIT.not_connected);
      }
      console.log(`bridge: running (port ${port}), API dump ${s.apiDump ? "loaded" : "not loaded"}`);
      console.log(
        s.pluginConnected
          ? `studio: connected to "${s.plugin?.place}" (place id ${s.plugin?.placeId ?? 0}, plugin v${s.plugin?.version}, heard from ${(s.lastHeartbeatMs / 1000).toFixed(1)}s ago)`
          : "studio: not connected",
      );
      if (!s.pluginConnected) process.exit(EXIT.not_connected);
      return;
    }
    case "install-plugin": {
      const src = join(dirname(SELF), "..", "plugin", "RbxText.lua");
      const dir =
        platform() === "win32"
          ? join(process.env.LOCALAPPDATA || join(homedir(), "AppData", "Local"), "Roblox", "Plugins")
          : join(homedir(), "Documents", "Roblox", "Plugins");
      mkdirSync(dir, { recursive: true });
      const dest = join(dir, "RbxText.lua");
      copyFileSync(src, dest);
      console.log(`installed ${dest}; restart Studio to load it`);
      return;
    }
    case "batch": {
      const text = await readStdin();
      const requests = [];
      for (const raw of text.split(/\r?\n/)) {
        const line = raw.trim();
        if (!line || line.startsWith("#")) continue;
        const { tokens, starts } = tokenizeLine(line);
        try {
          const p = parseTokens(tokens);
          const rest = (i) => {
            if (p.pos.length <= i) return undefined;
            const tokIdx = p.posIndex[i];
            return stripOuterQuotes(line.slice(starts[tokIdx]).trim());
          };
          requests.push(buildRequest(p.pos, p.opts, rest, line));
        } catch (e) {
          if (e instanceof UsageError) die(`${e.message}\n  in: ${line}`);
          throw e;
        }
      }
      if (requests.length === 0) die("batch: no commands on stdin");
      const results = await run(port, timeout, requests);
      let exit = 0;
      results.forEach((r, i) => {
        process.stdout.write(`> ${requests[i].line}\n`);
        if (r.ok) {
          if (r.text) process.stdout.write(r.text + "\n");
        } else {
          process.stdout.write(`! ${r.error}\n`);
          if (opts.strict && exit === 0) exit = EXIT[r.code] ?? 1;
        }
      });
      process.exit(exit);
    }
    default: {
      let req;
      try {
        req = buildRequest(pos, opts, (i) => (pos.length > i ? pos.slice(i).join(" ") : undefined), argv.join(" "));
      } catch (e) {
        if (e instanceof UsageError) die(e.message);
        throw e;
      }
      if (req.value === "-") req.value = (await readStdin()).replace(/\r\n/g, "\n");
      const [r] = await run(port, timeout, [req]);
      if (!r.ok) die(r.error, EXIT[r.code] ?? 1);
      if (r.text) process.stdout.write(r.text + "\n");
    }
  }
}

main().catch((e) => die(e.stack || String(e)));
