import assert from "node:assert/strict";
import test from "node:test";
import { localStackID, configuredPorts, checkListeners } from "./stack.mjs";

test("Preflight reads only the local API, database and shadow ports", () => {
  const config =
    "[api] # local\nport = 4321\n[db]\nport=4322\nshadow_port = 4320 # spare\n[studio]\nport = 4999";
  assert.deepEqual(configuredPorts(config), [4321, 4322, 4320]);
  for (const replacement of ["4320", "65536", "0", "invalid"]) {
    assert.throws(() => configuredPorts(config.replace("4322", replacement)), /distinct numeric/);
  }
});

test("A tunnel or other listener cannot stand in for a native test service", () => {
  const ports = [4321, 4322, 4320];
  const local = "p1\ncsupabase\nf5\nn127.0.0.1:4321\nf6\nn127.0.0.1:4322\n";
  checkListeners(ports, "", false);
  checkListeners(ports, local, true);
  assert.throws(() => checkListeners(ports, "", true), /must be running/);
  for (const name of ["ssh", "node", "postgres"]) {
    const conflict = "p2\nc" + name + "\nf7\nn[::1]:4321\n";
    assert.throws(() => checkListeners(ports, conflict, false), /4321.*another service/);
    assert.throws(() => checkListeners(ports, local + conflict, true), /4321.*another service/);
  }
  assert.throws(() => checkListeners(ports, "p3\ncother\nf8\nn*:4320", false), /4320.*another service/);
});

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
