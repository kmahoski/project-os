import { spawnSync } from "node:child_process";
import { readFileSync, existsSync, writeFileSync, lstatSync, renameSync, rmSync } from "node:fs";
import { parseEnv } from "node:util";
import { randomBytes, randomUUID } from "node:crypto";

// The local CLI keeps one stack per checkout and Git branch. The explicit
// branch option can reuse an existing stack, never select a sibling project.
export function localStackID(stacks, branch) {
  const candidates = stacks.filter(
    (entry) => entry.project_root === process.cwd() && entry.branch_context === "refs/heads/" + branch,
  );
  const id = candidates[0]?.id;
  if (
    candidates.length !== 1 ||
    typeof id !== "string" ||
    !/^[a-f0-9]{64}$/.test(id) ||
    stacks.some((entry) => entry.name === id)
  ) {
    throw new Error(
      "Expected exactly one existing local stack for PROJECT_OS_LOCAL_BRANCH in this checkout.",
    );
  }
  return id;
}

export function cli(...args) {
  const env = { ...process.env, SUPABASE_TELEMETRY_DISABLED: "true" };
  for (const key of [
    "SUPABASE_STACK",
    "SUPABASE_PROJECT_ID",
    "SUPABASE_PROJECT_REF",
    "SUPABASE_ACCESS_TOKEN",
    "SUPABASE_DB_PASSWORD",
    "SUPABASE_WORKDIR",
  ])
    delete env[key];
  const branch = process.env.PROJECT_OS_LOCAL_BRANCH;
  if (branch && args[0] !== "stack") {
    const { stacks } = JSON.parse(cli("stack", "list", "--output-format", "json"));
    env.SUPABASE_STACK = localStackID(stacks, branch);
  }
  const res = spawnSync("supabase", args, { encoding: "utf8", env, maxBuffer: 10 * 1024 * 1024 });
  if (res.status !== 0) {
    // CLI output may contain keys or connection strings.
    throw new Error(
      "Local CLI failed (" +
        args.join(" ") +
        "). Check installation, config, local branch, runtime and ports. See docs/SETUP.md.",
    );
  }
  return res.stdout;
}

// Check this checkout's three local ports before asking the CLI to start
// services or hand credentials to tests. A loopback listener can be a tunnel.
export function configuredPorts(text) {
  let section = "";
  const values = new Map();
  for (const source of text.split("\n")) {
    const line = source.split("#", 1)[0].trim();
    if (line.startsWith("[")) section = line;
    const match = line.match(/^(port|shadow_port)\s*=\s*([0-9]+)$/);
    if (match) values.set(section + "." + match[1], Number(match[2]));
  }
  const ports = ["[api].port", "[db].port", "[db].shadow_port"].map((key) => values.get(key));
  if (new Set(ports).size !== 3 || ports.some((port) => !port || port > 65535))
    throw new Error(
      "Expected distinct numeric local API, database and shadow ports in supabase/config.toml.",
    );
  return ports;
}

export function checkListeners(ports, output, running) {
  let command;
  const active = new Set();
  for (const line of output.split("\n")) {
    if (line.startsWith("p")) command = undefined;
    if (line.startsWith("c")) command = line.slice(1);
    if (!line.startsWith("n")) continue;
    const port = Number(line.match(/:([0-9]+)$/)?.[1]);
    if (!ports.includes(port)) continue;
    if (command !== "supabase")
      throw new Error(
        "Local port " +
          port +
          " is in use by another service. Check supabase/config.toml and docs/SETUP.md.",
      );
    active.add(port);
  }
  if (running && !ports.slice(0, 2).every((port) => active.has(port)))
    throw new Error(
      "The native Supabase API and database must be running for this checkout. See docs/SETUP.md.",
    );
}

export function checkLocalPorts(running = false) {
  if (process.platform !== "darwin") return;
  const ports = configuredPorts(readFileSync("supabase/config.toml", "utf8"));
  const result = spawnSync(
    "/usr/sbin/lsof",
    ["-nP", "-a", "-sTCP:LISTEN", "-iTCP:" + ports.join(","), "-Fpcn"],
    { encoding: "utf8" },
  );
  // lsof returns 1 when the requested ports have no listeners.
  if (result.status !== 0 && !(result.status === 1 && !result.stdout && !result.stderr))
    throw new Error("Could not verify local Supabase port ownership with lsof.");
  checkListeners(ports, result.stdout, running);
  return ports;
}

export function stack() {
  const ports = checkLocalPorts(true);
  const info = JSON.parse(cli("status", "--env", "--output-format", "json"));
  const url = new URL(info.API_URL);
  const db = new URL(info.DB_URL);
  if (ports && (Number(url.port) !== ports[0] || Number(db.port) !== ports[1]))
    throw new Error("The native Supabase ports differ from this checkout’s config. See docs/SETUP.md.");
  for (const target of [url, db]) {
    if (!["127.0.0.1", "localhost", "[::1]"].includes(target.hostname) || !target.port)
      throw new Error("Refusing non-loopback service");
  }
  if (
    url.protocol !== "http:" ||
    !["postgres:", "postgresql:"].includes(db.protocol) ||
    !info.PUBLISHABLE_KEY?.startsWith("sb_publishable_") ||
    !info.SECRET_KEY?.startsWith("sb_secret_")
  ) {
    throw new Error("Expected a local Supabase stack and publishable keys");
  }
  return {
    api: url.origin,
    key: info.PUBLISHABLE_KEY,
    admin: info.SECRET_KEY,
    pg: {
      ...process.env,
      PGHOST: db.hostname,
      PGPORT: db.port,
      PGUSER: decodeURIComponent(db.username),
      PGPASSWORD: decodeURIComponent(db.password),
      PGDATABASE: db.pathname.slice(1),
      PGSERVICE: undefined,
      PGHOSTADDR: undefined,
    },
  };
}

export function privateFile(path, contents, marker) {
  const target = lstatSync(path, { throwIfNoEntry: false });
  const output = marker + "\n" + contents + "\n";
  if (target) {
    if (!target.isFile()) throw new Error("Preserving unexpected file at " + path);
    const current = readFileSync(path, "utf8");
    if (!current.startsWith(marker + "\n")) throw new Error("Preserving existing " + path);
    if (current === output) return;
  }
  const temporary = path + "." + randomUUID() + ".local.xcconfig";
  writeFileSync(temporary, output, { flag: "wx", mode: 0o600 });
  try {
    renameSync(temporary, path);
  } finally {
    rmSync(temporary, { force: true });
  }
}

export const authFile = ".env.test.local";
export async function request(config, path, body, token, { admin = false, method, expect } = {}) {
  const endpoint = new URL(path, config.api);
  if (endpoint.origin !== config.api || !["127.0.0.1", "localhost", "[::1]"].includes(endpoint.hostname))
    throw new Error("Only local Supabase requests are supported here");
  const res = await fetch(endpoint, {
    method: method ?? (body === undefined ? "GET" : "POST"),
    redirect: "error",
    cache: "no-store",
    headers: {
      // Xcode builds and interactive reviews can outlive an idle HTTP socket.
      // Keep each local fixture-management request independent.
      Connection: "close",
      "Content-Type": "application/json",
      apikey: admin ? config.admin : config.key,
      ...(token ? { Authorization: "Bearer " + token } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (expect && expect.includes(res.status)) return res.status;
  if (expect || !res.ok)
    throw new Error("Unexpected local response, HTTP " + res.status + " for " + path.split("?")[0]);
  const text = await res.text();
  return text ? JSON.parse(text) : null;
}

export async function createTestAccount(config) {
  const email = "os-" + randomUUID() + "@example.test";
  const password = randomBytes(24).toString("base64url") + "aA1!";
  const user = await request(
    config,
    "/auth/v1/admin/users",
    { email, password, email_confirm: true },
    null,
    { admin: true },
  );
  if (!user.id || user.email !== email) throw new Error("Unable to provision a disposable test user");
  return {
    email,
    password,
    id: user.id,
    dispose: () =>
      request(config, "/auth/v1/admin/users/" + user.id, undefined, null, {
        admin: true,
        method: "DELETE",
      }),
  };
}

export async function identity(config, other = false, create = false) {
  if (!existsSync(authFile) && create) {
    const password = () => randomBytes(24).toString("base64url") + "a1!";
    privateFile(
      authFile,
      "PROJECT_OS_EMAIL=studio@example.test\nPROJECT_OS_PASSWORD=" +
        password() +
        "\nOTHER_EMAIL=peer@example.test\nOTHER_PASSWORD=" +
        password(),
      "# Project OS local fictional identities",
    );
  }
  const local = parseEnv(readFileSync(authFile, "utf8"));
  const email = other ? local.OTHER_EMAIL : local.PROJECT_OS_EMAIL;
  const password = other ? local.OTHER_PASSWORD : local.PROJECT_OS_PASSWORD;
  if (email !== (other ? "peer@example.test" : "studio@example.test") || !password)
    throw new Error("Missing local fixture identity");
  if (create) {
    const { users } = await request(config, "/auth/v1/admin/users?per_page=1000", undefined, null, {
      admin: true,
    });
    if (!users.some((u) => u.email === email)) {
      await request(config, "/auth/v1/admin/users", { email, password, email_confirm: true }, null, {
        admin: true,
      });
    }
  }
  return request(config, "/auth/v1/token?grant_type=password", { email, password });
}

export function rpc(config, token) {
  return (fn, args = {}, expect) => request(config, "/rest/v1/rpc/" + fn, args, token, { expect });
}

export function write(
  kind,
  values,
  { id = randomUUID(), parent = null, revision = 0, remove = false } = {},
) {
  return {
    p_kind: kind,
    p_values: values,
    p_id: id,
    p_project_id: parent,
    p_request_id: randomUUID(),
    p_expected: revision,
    p_delete: remove,
  };
}
