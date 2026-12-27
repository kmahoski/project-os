import { randomBytes, randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { checkRecovery } from "./recovery-test.mjs";
import { stack, request, rpc, write } from "./stack.mjs";
const config = stack();
const settings = await request(config, "/auth/v1/settings");
assert.equal(settings.disable_signup, true);
assert.equal(settings.external.anonymous_users, false);
assert.equal(settings.external.email, true);
function sql(...args) {
  execFileSync("psql", ["-Xqv", "ON_ERROR_STOP=1", ...args], {
    env: config.pg,
    stdio: ["ignore", "inherit", "inherit"],
  });
}
sql("-f", "supabase/tests/records.sql");
sql("-f", "supabase/tests/recovery.sql");

const created = [];
async function provision() {
  const email = "rls-" + randomUUID() + "@example.test";
  const password = randomBytes(28).toString("hex") + "Kq!";
  const account = await request(
    config,
    "/auth/v1/admin/users",
    { email, password, email_confirm: true },
    null,
    { admin: true },
  );
  created.push(account.id);
  const auth = await request(config, "/auth/v1/token?grant_type=password", { email, password });
  assert.ok(auth.user.id === account.id);
  return { id: account.id, token: auth.access_token, call: rpc(config, auth.access_token) };
}

try {
  const a = await provision();
  const b = await provision();
  const anon = rpc(config, null);
  await request(
    config,
    "/auth/v1/signup",
    {
      email: "blocked-" + randomUUID() + "@example.test",
      password: randomBytes(24).toString("hex") + "aA1!",
    },
    null,
    { expect: [400, 403, 422] },
  );
  await request(config, "/auth/v1/signup", { data: {} }, null, { expect: [400, 403, 422] });
  const make = write("projects", {
    name: "  Fixture  ",
    project_date: "2028-02-29",
    target_date: "2028-03-01",
  });
  const project = await a.call("write_record", make);
  const target = { p_filters: { target: ["Next 7 days"], _today: "2028-02-29" }, p_sort: "target" };
  assert.equal((await a.call("search_projects", target)).total, 1);
  assert.equal((await b.call("search_projects", target)).total, 0);
  await a.call("search_projects", { p_filters: { target: ["Today"] } }, [400]);
  const receipt = { p_request_id: make.p_request_id, p_id: project };
  assert.equal(await a.call("write_confirmed", receipt), true);
  assert.equal(await a.call("write_confirmed", { ...receipt, p_id: randomUUID() }), false);
  assert.equal(await b.call("write_confirmed", receipt), false);
  await a.call(
    "write_record",
    write("notes", { body: "sk-" + "x".repeat(24) }, { parent: project }),
    [422],
  );
  assert.equal(await a.call("write_record", make), project);
  for (const invalid of [
    { name: { nested: 1 } },
    { tags: [false] },
    { favorite: "false" },
    { archived: null },
    { target_date: "tomorrow" },
    {},
  ]) {
    await a.call("write_record", write("projects", invalid, { id: project, revision: 1 }), [400]);
  }
  await a.call(
    "write_record",
    write("projects", { tags: ["refresh_token = " + "x".repeat(24)] }, { id: project, revision: 1 }),
    [422],
  );
  await a.call("write_record", write("projects", { name: "   Fixture   " }, { id: project, revision: 1 }));
  assert.equal((await a.call("project_detail", { p_id: project })).project.revision, 1);
  const other = await b.call("write_record", write("projects", { name: "Second" }));
  const rows = {
    projects: make,
    notes: write("notes", { body: "Private test note" }, { parent: project }),
    prompt_versions: write("prompt_versions", { body: "A\n\n```\nΩ\n```\n" }, { parent: project }),
    links: write(
      "links",
      { label: "Conversation", url: "https://example.org/chat", original: true },
      { parent: project },
    ),
    repositories: write(
      "repositories",
      { label: "Example", url: "https://example.org/code", is_primary: true },
      { parent: project },
    ),
    saved_filters: write("saved_filters", { name: "Test", filters: { kind: ["Research"] } }),
  };
  rows.releases = write(
    "releases",
    { channel: "GitHub", label: "Sample", repository_id: rows.repositories.p_id },
    { parent: project },
  );
  for (const [table, change] of Object.entries(rows)) {
    if (table !== "projects") await a.call("write_record", change);
    const url = "/rest/v1/" + table + "?id=eq." + change.p_id;
    await request(config, url, undefined, null, { expect: [401, 403] });
    const own = await request(config, url, undefined, a.token);
    assert.equal(own.length, 1);
    assert.equal(own[0].owner_id, a.id);
    assert.equal((await request(config, url, undefined, b.token)).length, 0);
    for (const method of ["POST", "PATCH", "DELETE"]) {
      const path = method === "POST" ? "/rest/v1/" + table : url;
      await request(config, path, method === "DELETE" ? undefined : { owner_id: b.id }, b.token, {
        method,
        expect: [400, 401, 403, 405],
      });
    }
    await b.call(
      "write_record",
      { ...change, p_request_id: randomUUID(), p_values: { ...change.p_values, owner_id: a.id } },
      [400],
    );
    await b.call("write_record", { ...change, p_request_id: randomUUID(), p_expected: 1 }, [404, 409]);
    if (!["projects", "prompt_versions"].includes(table))
      await b.call(
        "write_record",
        { ...change, p_values: {}, p_delete: true, p_expected: 1, p_request_id: randomUUID() },
        [404, 409],
      );
    if (change.p_project_id)
      await b.call("write_record", { ...change, p_id: randomUUID(), p_request_id: randomUUID() }, [404]);
    if (table !== "projects") assert.equal((await b.call("export_workspace"))[table].length, 0);
  }
  for (const [fn, args] of Object.entries({
    project_detail: { p_id: project },
    search_projects: { p_filters: { deep: true } },
    workspace_options: {},
    release_queue: {},
    export_workspace: {},
    write_record: make,
    write_confirmed: receipt,
  }))
    await anon(fn, args, [401, 403]);
  assert.equal(await b.call("project_detail", { p_id: project }), null);
  assert.equal(
    (await b.call("search_projects", { p_filters: { query: "Private test note", deep: true } })).total,
    0,
  );
  assert.equal((await b.call("workspace_options")).saved_filters.length, 0);
  assert.equal((await b.call("release_queue")).length, 0);
  await b.call("write_record", write("releases", rows.releases.p_values, { parent: other }), [409]);
  const race = async (changes) => {
    const results = await Promise.all(
      changes.map((change) =>
        request(config, "/rest/v1/rpc/write_record", change, a.token, { expect: [200, 409] }),
      ),
    );
    assert.deepEqual(results.sort(), [200, 409]);
  };
  await race(
    ["One", "Two"].map((next_action) => write("projects", { next_action }, { id: project, revision: 1 })),
  );
  await race(
    ["One", "Two"].map((body) => write("prompt_versions", { body }, { parent: project, revision: 1 })),
  );
  const detail = await a.call("project_detail", { p_id: project });
  assert.equal(detail.project.revision, 2);
  assert.equal(detail.prompts.length, 2);
  assert.ok(!("body" in detail.prompts[0]));
  assert.match(a.id, /^[0-9a-f-]{36}$/i);
  sql(
    "-c",
    "insert into project_data.projects(owner_id,name) select '" +
      a.id +
      "'::uuid,'Cap '||i from generate_series(1,1006) i",
  );
  const ids = new Set();
  for (let offset = 0; offset < 1006; offset += 200) {
    const result = await a.call("search_projects", {
      p_filters: { query: "Cap " },
      p_offset: offset,
      p_limit: 200,
    });
    assert.equal(result.total, 1006);
    for (const row of result.items) ids.add(row.id);
  }
  assert.equal(ids.size, 1006);
  const data = await a.call("export_workspace");
  assert.equal(data.projects.length, 1007);
  assert.equal(data.prompt_versions.length, 2);
  assert.equal(data.schema_version, 1);
  assert.ok(!/session|access_token|bookmark|write_receipts/.test(JSON.stringify(data)));
  await checkRecovery(provision, anon, data);
  console.log("Supabase API access, concurrency, search and export checks passed.");
} finally {
  for (const id of created)
    await request(config, "/auth/v1/admin/users/" + id, undefined, null, { method: "DELETE", admin: true });
}
