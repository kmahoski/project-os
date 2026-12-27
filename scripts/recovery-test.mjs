import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { write } from "./stack.mjs";

export async function checkRecovery(provision, anon, largeExport) {
  const source = JSON.parse(readFileSync("contracts/recovery.json", "utf8"));
  const doc = JSON.stringify(source);
  const a = await provision();
  const b = await provision();
  const review = (user, text = doc, expect) =>
    user.call("preview_workspace_import", { p_document: text, p_owner: user.id }, expect);
  const preview = await review(a);
  const empty = Object.fromEntries(
    Object.entries(source).map(([key, value]) => [key, Array.isArray(value) ? [] : value]),
  );
  await review(a, JSON.stringify(empty), [422]);
  const archived = await review(a, JSON.stringify({ ...empty, projects: [source.projects[1]] }));
  assert.equal(archived.archived, 1);
  const viewsOnly = await review(a, JSON.stringify({ ...empty, saved_filters: source.saved_filters }));
  assert.equal(viewsOnly.projects, 0);
  assert.equal(viewsOnly.saved_filters, 1);
  assert.equal(preview.projects, 2);
  assert.equal(preview.archived, 1);
  assert.equal(preview.prompt_versions, 2);
  assert.match(preview.confirmation, /^[0-9a-f]{64}$/);
  assert.ok(!JSON.stringify(preview).includes(source.projects[0].name));
  assert.equal((await a.call("export_workspace")).projects.length, 0);
  const request = {
    p_document: doc,
    p_confirmation: preview.confirmation,
    p_request_id: randomUUID(),
  };
  await anon("preview_workspace_import", { p_document: doc, p_owner: a.id }, [401, 403]);
  await anon("import_workspace", request, [401, 403]);
  await b.call("preview_workspace_import", { p_owner: a.id, p_document: doc }, [403]);
  await b.call("import_workspace", request, [409]);
  await a.call("import_workspace", { ...request, p_document: doc + " " }, [409]);
  for (const mutate of [
    (value) => (value.schema_version = 2),
    (value) => (value.projects[0].favorite = null),
    (value) => (value.projects[0].revision = 0),
    (value) => (value.projects[0].updated_at = "yesterday"),
    (value) => value.repositories.push({ ...value.repositories[0], id: randomUUID() }),
    (value) => value.links.push({ ...value.links[0], id: randomUUID() }),
    (value) => (value.sessions = []),
    (value) => (value.projects[0].bookmark = "local folder"),
    (value) => (value.projects[0].target_date = "2027-02-29"),
    (value) => (value.projects[1].id = value.projects[0].id),
    (value) => (value.notes[0].owner_id = randomUUID()),
    (value) => (value.links[0].url = "file:///tmp/example"),
    (value) => (value.repositories[0].is_primary = "true"),
    (value) => (value.releases[0].project_id = value.projects[1].id),
    (value) => (value.prompt_versions[0].version = 2),
    (value) => (value.saved_filters[0].name = "  An untrimmed name "),
    (value) => (value.saved_filters[0].filters = { _today: "2025-04-11" }),
    (value) =>
      value.saved_filters.push({
        ...value.saved_filters[0],
        id: randomUUID(),
        name: value.saved_filters[0].name.toUpperCase(),
      }),
  ]) {
    const bad = structuredClone(source);
    mutate(bad);
    await review(a, JSON.stringify(bad), [422]);
  }
  // A conflicting creation between preview and confirmation blocks the whole import.
  const bPreview = await review(b);
  await b.call("write_record", write("saved_filters", { name: "Created while reviewing", filters: {} }));
  await b.call("import_workspace", { ...request, p_confirmation: bPreview.confirmation }, [409]);
  const untouched = await b.call("export_workspace");
  assert.equal(untouched.projects.length, 0);
  assert.equal(untouched.saved_filters.length, 1);
  // The same request can be retried even after a lost reply, but a different
  // request cannot re-import into the newly populated account.
  const replay = await Promise.all([
    a.call("import_workspace", request),
    a.call("import_workspace", request),
  ]);
  assert.deepEqual(replay, [true, true]);
  await a.call("import_workspace", { ...request, p_request_id: randomUUID() }, [409]);
  await review(a, doc, [409]);
  const restored = await a.call("export_workspace");
  const atlas = restored.projects.find((p) => !p.archived_at);
  assert.ok(atlas);
  assert.equal(atlas.target_date, "2028-02-29");
  assert.equal(Date.parse(atlas.last_activity_at), Date.parse(source.projects[0].last_activity_at));
  assert.equal(restored.projects.filter((p) => p.archived_at).length, 1);
  assert.equal(restored.releases[0].repository_id, restored.repositories[0].id);
  assert.deepEqual(
    restored.prompt_versions.map((p) => p.body),
    source.prompt_versions.map((p) => p.body),
  );
  assert.deepEqual(restored.saved_filters[0].filters, source.saved_filters[0].filters);
  // The exported row order can change when recovery assigns new IDs.
  // Compare all portable fields, including spaces and microseconds.
  const portable = (row) =>
    Object.fromEntries(
      Object.entries(row)
        .filter(([key]) => !["id", "owner_id", "project_id", "repository_id"].includes(key))
        .map(([key, value]) => {
          if (!key.endsWith("_at") || value === null) return [key, value];
          const fraction = value.match(/\.(\d{1,6})/)?.[1] ?? "";
          return [key, [Date.parse(value.replace(/\.\d{1,6}/, "")), fraction.padEnd(6, "0")]];
        }),
    );
  for (const [kind, rows] of Object.entries(source)) {
    if (!Array.isArray(rows)) continue;
    assert.equal(restored[kind].length, rows.length);
    for (const row of restored[kind]) {
      assert.equal(row.owner_id, a.id);
      assert.ok(rows.every((r) => r.id !== row.id));
      if (row.project_id) assert.equal(row.project_id, atlas.id);
      const original =
        kind === "projects"
          ? rows.find((p) => p.name === row.name)
          : kind === "prompt_versions"
            ? rows.find((p) => p.version === row.version)
            : rows[0];
      assert.ok(original);
      assert.deepEqual(portable(row), portable(original));
    }
  }
  // Use an actual export larger than PostgREST's single-table page size.
  const c = await provision();
  const file = JSON.stringify(largeExport);
  const largePreview = await review(c, file);
  assert.equal(largePreview.projects, largeExport.projects.length);
  const race = await Promise.all(
    [0, 1].map(() =>
      c.call(
        "import_workspace",
        {
          p_document: file,
          p_confirmation: largePreview.confirmation,
          p_request_id: randomUUID(),
        },
        [200, 409],
      ),
    ),
  );
  assert.deepEqual(race.sort(), [200, 409]);
  assert.equal((await c.call("export_workspace")).projects.length, largeExport.projects.length);
  console.log("Workspace recovery, validation, ownership, concurrent requests and retries passed.");
}
