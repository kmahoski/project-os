import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { isRecoveryPreview, recoveryDocument, recoveryLabels, recoveryLimit } from "../lib/recovery";

test("The recovery picker checks the envelope without changing bytes or exposing invalid text", () => {
  const text = readFileSync("../../contracts/recovery.json", "utf8");
  const source = JSON.parse(text);
  const encode = (s: string) => new TextEncoder().encode(s).buffer;
  assert.equal(recoveryDocument(encode(text)), text);
  for (const s of [
    "",
    "not JSON",
    "{}",
    "null",
    JSON.stringify({ ...source, schema_version: 2 }),
    JSON.stringify({ ...source, prompt_versions: [{ body: "password=" + "z".repeat(24) }] }),
    JSON.stringify({ ...source, extra: "not in export" }),
    JSON.stringify({ ...source, projects: null }),
  ]) {
    assert.equal(recoveryDocument(encode(s)), undefined);
  }
  assert.equal(recoveryDocument(new ArrayBuffer(recoveryLimit + 1)), undefined);
  assert.equal(recoveryDocument(new Uint8Array([255, 254, 255]).buffer), undefined);
});

test("The confirmation step needs a complete preview with a valid archived count", () => {
  const preview = {
    ...Object.fromEntries(Object.keys(recoveryLabels).map((k) => [k, 1])),
    projects: 2,
    archived: 1,
    confirmation: "a".repeat(64),
    exported_at: "2026-12-10T00:00:00Z",
  };
  assert.ok(isRecoveryPreview(preview));
  for (const patch of [
    { projects: "2" },
    { archived: 3 },
    { notes: -1 },
    { links: 1.5 },
    { projects: 0, archived: 0, saved_filters: 0 },
    { confirmation: "a" },
    { exported_at: "" },
  ]) {
    assert.ok(!isRecoveryPreview({ ...preview, ...patch }));
  }
});
