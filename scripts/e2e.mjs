import { readFileSync, rmSync } from "node:fs";
import { parseEnv } from "node:util";
import { spawn, execFileSync } from "node:child_process";
import { createTestAccount, request, rpc, stack, write } from "./stack.mjs";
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
    "recovery",
    "publications",
    "conflict",
    "revisions",
    "library",
    "interrupt",
    "clipboard",
    "responsive",
    "writing",
    "sessions",
    "startup",
    "access",
    "daily",
    "targets",
    "views",
  ]) {
    if (process.exitCode) break;
    const { email, password, dispose } = await createTestAccount(config);
    created.push(dispose);
    accounts[name] = { email, password };
    if (["daily", "targets", "views", "library"].includes(name)) {
      const auth = await request(config, "/auth/v1/token?grant_type=password", { email, password });
      try {
        const call = rpc(config, auth.access_token);
        if (name !== "library") await seed(call);
        else {
          for (let i = 1; i <= 41; i++)
            await call(
              "write_record",
              write("projects", {
                name: "Reading " + String(i).padStart(2, "0"),
                next_action: "Check the reading list and mark the chapters to review.",
                project_date: "2026-01-01",
                priority: i === 41 ? "Urgent" : "Normal",
              }),
            );
        }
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
