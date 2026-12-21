import { readFileSync, rmSync } from "node:fs";
import { parseEnv } from "node:util";
import { spawn, execFileSync } from "node:child_process";
import { createTestAccount, request, rpc, stack } from "./stack.mjs";
import { seed } from "./examples.mjs";

execFileSync("bash", ["scripts/check-disk.sh"], { stdio: "inherit" });
const config = stack();
const web = parseEnv(readFileSync("apps/web/.env.local", "utf8"));
const mac = readFileSync("apps/macos/Config/Debug.local.xcconfig", "utf8");
if (
  web.NEXT_PUBLIC_SUPABASE_URL !== config.api ||
  web.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY !== config.key ||
  !mac.includes("SUPABASE_URL = " + config.api.replace("://", ":/$()/") + "\n") ||
  !mac.includes("SUPABASE_PUBLISHABLE_KEY = " + config.key + "\n")
) {
  throw new Error("Both clients must point to the local stack. Run pnpm db:env.");
}

const created = [];
if (process.env.PROJECT_OS_REVIEW === "1") rmSync("build/review/web", { recursive: true, force: true });
const accounts = {};
const interrupted = () => {
  process.exitCode = 130;
};
process.on("SIGINT", interrupted);
try {
  for (const name of [
    "smoke",
    "publications",
    "conflict",
    "revisions",
    "interrupt",
    "responsive",
    "writing",
    "sessions",
    "access",
    "daily",
  ]) {
    if (process.exitCode) break;
    const { email, password, dispose } = await createTestAccount(config);
    created.push(dispose);
    accounts[name] = { email, password };
    if (name === "daily") {
      const auth = await request(config, "/auth/v1/token?grant_type=password", { email, password });
      try {
        await seed(rpc(config, auth.access_token));
      } finally {
        await request(config, "/auth/v1/logout?scope=local", {}, auth.access_token);
      }
    }
  }
  if (!process.exitCode) {
    const child = spawn("pnpm", ["--filter", "@project-os/web", "test:e2e", ...process.argv.slice(2)], {
      stdio: "inherit",
      env: {
        ...process.env,
        NO_COLOR: undefined,
        ...web,
        NEXT_TELEMETRY_DISABLED: "1",
        PROJECT_OS_TEST_API: config.api,
        PROJECT_OS_TEST_LOGINS: JSON.stringify(accounts),
      },
    });
    const status = await new Promise((resolve, reject) => {
      child.once("error", reject);
      child.once("exit", resolve);
    });
    process.exitCode = status ?? 1;
  }
} finally {
  const cleanup = await Promise.allSettled(created.map((dispose) => dispose()));
  if (cleanup.some((r) => r.status === "rejected"))
    throw new Error("Some disposable test users could not be removed. Check local Supabase.");
  console.log("Removed temporary local Playwright accounts.");
}
