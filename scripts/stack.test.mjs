import assert from "node:assert/strict";
import test from "node:test";
import { localStackID } from "./stack.mjs";

const main = {
  project_root: process.cwd(),
  branch_context: "refs/heads/main",
  id: "a".repeat(64),
  name: "default",
};
const preview = { ...main, branch_context: "refs/heads/review/navigation", id: "b".repeat(64) };
const other = { ...main, project_root: process.cwd() + "-sibling", id: "c".repeat(64) };

test("A local branch must match the current checkout and its full ref", () => {
  assert.equal(localStackID([other, preview, main], "main"), main.id);
  assert.equal(localStackID([other, preview, main], "review/navigation"), preview.id);
  for (const invalid of ["navigation", "refs/heads/main", "default", other.id, "missing"]) {
    assert.throws(() => localStackID([main, preview, other], invalid), /exactly one/);
  }
  assert.throws(() => localStackID([other, preview], "main"), /exactly one/);
});

test("A missing, ambiguous or shadowed stack ID never falls back to a name", () => {
  for (const entries of [
    [],
    [main, { ...main, id: preview.id }],
    [main, { ...other, name: main.id }],
    [{ ...main, id: "default" }],
    [{ ...main, id: "" }],
  ]) {
    assert.throws(() => localStackID(entries, "main"), /exactly one/);
  }
});
