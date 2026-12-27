import { readFileSync, rmSync, mkdirSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { createTestAccount, stack, request, rpc } from "./stack.mjs";
import { seed } from "./examples.mjs";

const interactive = process.argv.includes("--interactive");
const review = process.argv.includes("--review") && !interactive;
const exportLayouts = review || (!interactive && process.env.PROJECT_OS_REVIEW === "1");
const env = { ...process.env };
const selectors = [];
execFileSync("bash", ["scripts/check-disk.sh"], { stdio: "inherit" });
let account;
let recovery;
try {
  if (exportLayouts) rmSync("build/review/mac", { recursive: true, force: true });
  if (review) {
    selectors.push("-only-testing:ProjectOSTests/LayoutTests/testAdaptiveWorkspace");
  } else {
    const config = stack();
    const settings = readFileSync("apps/macos/Config/Debug.local.xcconfig", "utf8");
    if (
      !settings.includes("SUPABASE_URL = " + config.api.replace("://", ":/$()/") + "\n") ||
      !settings.includes("SUPABASE_PUBLISHABLE_KEY = " + config.key + "\n")
    )
      throw new Error("Point the Debug configuration at local Supabase with pnpm db:env first.");
    account = await createTestAccount(config);
    env.TEST_RUNNER_PROJECT_OS_FIXTURE_PASSWORD = account.password;
    env.TEST_RUNNER_PROJECT_OS_FIXTURE_EMAIL = account.email;
    if (interactive) {
      const { email, password } = account;
      const auth = await request(config, "/auth/v1/token?grant_type=password", { email, password });
      try {
        await seed(rpc(config, auth.access_token));
      } finally {
        await request(config, "/auth/v1/logout?scope=local", {}, auth.access_token);
      }
      env.TEST_RUNNER_PROJECT_OS_WINDOW = "1";
      if (process.argv.includes("--wide")) env.TEST_RUNNER_PROJECT_OS_WIDE = "1";
      selectors.push("-only-testing:ProjectOSTests/LayoutTests/testInteractiveWindow");
    } else {
      recovery = await createTestAccount(config);
      env.TEST_RUNNER_PROJECT_OS_RECOVERY_PASSWORD = recovery.password;
      env.TEST_RUNNER_PROJECT_OS_RECOVERY_EMAIL = recovery.email;
      selectors.push(
        "-skip-testing:ProjectOSTests/SharedDraftTests",
        "-skip-testing:ProjectOSTests/LayoutTests/testInteractiveWindow",
      );
    }
  }
  execFileSync("bash", ["scripts/mac.sh", "test", "-quiet", ...selectors], {
    stdio: "inherit",
    env,
  });
  const bundle = "build/latest-ProjectOS-macOS.xcresult";
  const summary = JSON.parse(
    execFileSync("xcrun", ["xcresulttool", "get", "test-results", "summary", "--path", bundle], {
      encoding: "utf8",
    }),
  );
  console.log(
    "Native tests passed " +
      summary.passedTests +
      ", failed " +
      summary.failedTests +
      ", skipped " +
      summary.skippedTests,
  );
  if (!summary.passedTests || summary.skippedTests || summary.failedTests)
    throw new Error("Incomplete native test run.");
  if (exportLayouts) {
    mkdirSync("build/review", { recursive: true });
    execFileSync(
      "xcrun",
      ["xcresulttool", "export", "attachments", "--path", bundle, "--output-path", "build/review/mac"],
      { stdio: "inherit" },
    );
  }
} finally {
  if (account) {
    await Promise.all([account.dispose(), recovery?.dispose()]);
    console.log(
      recovery
        ? "Removed both temporary local Swift test accounts."
        : "Removed temporary local Swift test account.",
    );
  }
}
