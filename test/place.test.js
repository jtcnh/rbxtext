// The skill's place.mjs: per-place folder names and the compact script inventory.
import { test } from "node:test";
import assert from "node:assert/strict";
import { placeKey, splitPath, compactScripts } from "../skills/rbxtext/scripts/place.mjs";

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
