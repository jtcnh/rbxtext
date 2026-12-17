// The skill's place.mjs: per-place folder names and the compact script inventory.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  placeKey, splitPath, compactScripts, parseFrontMatter, keywordsFrom, splitRecipes, firstStep, renderIndex, findInEntries,
} from "../skills/rbxtext/scripts/place.mjs";

test("place folders: published-<id>, or file name + extension", () => {
  assert.equal(placeKey("This Is A Place.rbxlx"), "this-is-a-place--rbxlx");
  assert.equal(placeKey("experimental place.rbxl"), "experimental-place--rbxl");
  assert.equal(placeKey("My Game", 1234), "published-1234");
  assert.equal(placeKey("anything.rbxl", "99"), "published-99");
  assert.equal(placeKey("Place7"), "place7");
});

test("splitPath keeps quoted names and indexes whole", () => {
  assert.deepEqual(splitPath('game.Workspace."Body.Colors".Part[2]'), ["game", "Workspace", '"Body.Colors"', "Part[2]"]);
  assert.deepEqual(splitPath("game.A.Fruit[*].Mesh"), ["game", "A", "Fruit[*]", "Mesh"]);
});

test("compactScripts groups by folder, marks non-modules and merges repeated folders", () => {
  const lines = [
    "game.ServerStorage.Modules.A<ModuleScript>",
    "game.ServerStorage.Modules.B<ModuleScript> +2",
    "game.ServerStorage.Main<Script>",
    "game.ServerStorage.Objects.Red.Handle.Flush<Script>",
    "game.ServerStorage.Objects.Blue.Handle.Flush<Script>",
    "game.ServerStorage.Objects.Gold.Handle.Flush<Script>",
    "game.ServerStorage.Doors.Door[*].Open<Script> x4",
  ];
  assert.deepEqual(compactScripts(lines, "game.ServerStorage"), [
    "  .: Main (Script)",
    "  .Doors.Door[*]: Open (Script) x4",
    "  .Modules: A, B",
    "  .Objects.*.Handle: Flush (Script)  (in 3 places)",
  ]);
});

test("parseFrontMatter reads description and keywords, CRLF too", () => {
  const { meta, body } = parseFrontMatter("---\r\ndescription: Round loop\r\nkeywords: round, timer ,\r\n---\r\n# Rounds\r\n");
  assert.equal(meta.description, "Round loop");
  assert.deepEqual(meta.keywords, ["round", "timer"]);
  assert.equal(body, "# Rounds\n");
  assert.deepEqual(parseFrontMatter("# No front matter").meta.keywords, []);
});

test("keywordsFrom takes instance names from paths and backticked words", () => {
  const text = '- game.ServerScriptService.Main - boots `RoundService`\n- game.Workspace."Body Colors".Part[2] - x';
  assert.deepEqual(keywordsFrom(text), ["Main", "Body Colors", "Part", "RoundService"]);
});

test("splitRecipes makes one recipe per ## heading and drops the old template", () => {
  const r = splitRecipes("# Recipes: X\n\n<!-- how -->\n## Add a checkpoint\n1. clone CP[1]\n\n## Add shop item\n1. edit Items\n");
  assert.deepEqual(r.map((x) => x.title), ["Add a checkpoint", "Add shop item"]);
  assert.equal(r[0].body, "1. clone CP[1]");
  assert.equal(firstStep(r[1].body, "x"), "edit Items");
});

test("index lists files by section; find matches keywords, then file text", () => {
  const entries = [
    { section: "notes", rel: "notes/rounds.md", title: "Rounds", meta: { description: "Round loop", keywords: ["RoundService"] }, body: "- game.X.Timer - 30s intermission" },
    { section: "recipes", rel: "recipes/add-item.md", title: "Add item", meta: { description: "TODO one line", keywords: [] }, body: "1. edit" },
  ];
  const index = renderIndex("My Place", "/p", entries);
  assert.match(index, /- \[Rounds\]\(notes\/rounds\.md\) - Round loop\. Keywords: RoundService/);
  assert.match(index, /\[Add item\]\(recipes\/add-item\.md\) - \(no description/);
  assert.match(index, /## Map[^\n]*\n\n\(none yet: run place\.mjs --map\)/);
  assert.deepEqual(findInEntries(entries, ["roundservice"]), ["notes/rounds.md - Rounds: Round loop"]);
  assert.deepEqual(findInEntries(entries, ["intermission"]), ["notes/rounds.md:1: - game.X.Timer - 30s intermission"]);
});
