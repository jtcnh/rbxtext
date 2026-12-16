// Loads Roblox's API dump so the plugin knows each class's properties,
// their value types and whether they are writable. Cached in ~/.rbxtext.

import { mkdirSync, readFileSync, writeFileSync, existsSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { homedir } from "node:os";

export const CACHE_DIR = join(homedir(), ".rbxtext");

const SOURCES = [
  async () => {
    const version = (await fetchText("https://setup.rbxcdn.com/versionQTStudio")).trim();
    if (!/^version-[0-9a-f]+$/.test(version)) throw new Error(`unexpected version string '${version}'`);
    return { key: version, url: `https://setup.rbxcdn.com/${version}-API-Dump.json` };
  },
];

async function fetchText(url) {
  const res = await fetch(url, { signal: AbortSignal.timeout(20_000) });
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  return res.text();
}

function newestCached() {
  if (!existsSync(CACHE_DIR)) return null;
  const files = readdirSync(CACHE_DIR)
    .filter((f) => f.startsWith("api-dump-") && f.endsWith(".json"))
    .map((f) => join(CACHE_DIR, f))
    .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs);
  return files[0] ?? null;
}

export async function loadApiDump(log = () => {}) {
  mkdirSync(CACHE_DIR, { recursive: true });
  let raw = null;
  for (const source of SOURCES) {
    try {
      const { key, url } = await source();
      const file = join(CACHE_DIR, `api-dump-${key}.json`);
      if (existsSync(file)) {
        raw = readFileSync(file, "utf8");
      } else {
        log(`downloading API dump ${key}...`);
        raw = await fetchText(url);
        JSON.parse(raw); // validate before caching
        writeFileSync(file, raw);
      }
      break;
    } catch (e) {
      log(`API dump fetch failed: ${e.message}`);
    }
  }
  if (!raw) {
    const cached = newestCached();
    if (cached) {
      log(`using cached API dump ${cached}`);
      raw = readFileSync(cached, "utf8");
    }
  }
  if (!raw) return null;
  return buildIndex(JSON.parse(raw));
}

const OPEN = new Set(["None", "PluginSecurity"]);

function secOf(sec, which) {
  if (typeof sec === "string") return sec;
  return sec?.[which] ?? "None";
}

export function buildIndex(dump) {
  const classes = new Map();
  for (const c of dump.Classes) {
    const props = [];
    for (const m of c.Members) {
      if (m.MemberType !== "Property") continue;
      const tags = (m.Tags || []).filter((t) => typeof t === "string");
      if (tags.includes("Deprecated") || tags.includes("NotScriptable") || tags.includes("Hidden")) continue;
      if (!OPEN.has(secOf(m.Security, "Read"))) continue;
      const ro = tags.includes("ReadOnly") || !OPEN.has(secOf(m.Security, "Write"));
      props.push({ n: m.Name, t: m.ValueType?.Name ?? "", c: m.ValueType?.Category ?? "", ro });
    }
    classes.set(c.Name, { superclass: c.Superclass, props });
  }

  const memo = new Map();
  function propsFor(name) {
    if (memo.has(name)) return memo.get(name);
    const seen = new Set();
    const out = [];
    for (let cur = name; cur && classes.has(cur); cur = classes.get(cur).superclass) {
      for (const p of classes.get(cur).props) {
        if (!seen.has(p.n)) {
          seen.add(p.n);
          out.push(p);
        }
      }
    }
    const result = classes.has(name) ? out : null;
    memo.set(name, result);
    return result;
  }
  return { propsFor, classCount: classes.size };
}
