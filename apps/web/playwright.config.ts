import { defineConfig } from "@playwright/test";
import { server } from "./tests/server";

// A failure while signing in can otherwise write the password field to
// error-context.md. Suppress the automatic page snapshot in the pinned
// runner and discard failure artifacts even if a matcher adds context.
process.env.PLAYWRIGHT_NO_COPY_PROMPT = "1";

const engine = process.env.PROJECT_OS_BROWSER ?? "chromium";
if (engine !== "chromium" && engine !== "webkit" && engine !== "firefox") {
  throw new Error("Set PROJECT_OS_BROWSER to chromium, webkit or firefox.");
}
const production = process.env.PROJECT_OS_E2E_PRODUCTION === "1";
const { port, baseURL, reuseExistingServer } = server;

export default defineConfig({
  testDir: "./tests",
  testMatch: "**/*.spec.ts",
  outputDir: "../../build/playwright",
  preserveOutput: "never",
  workers: 1,
  retries: 0,
  reporter: "list",
  timeout: 90_000,
  expect: { timeout: 10_000 },
  use: {
    baseURL,
    browserName: engine,
    channel: engine === "chromium" && process.env.PROJECT_OS_CHROMIUM !== "bundled" ? "chrome" : undefined,
    headless: true,
    viewport: { width: 1440, height: 920 },
    permissions: engine === "chromium" ? ["clipboard-read", "clipboard-write"] : [],
    trace: "off",
    video: "off",
    screenshot: "off",
    actionTimeout: 12_000,
  },
  webServer: {
    command: "pnpm " + (production ? "start" : "dev") + " --port " + port,
    url: baseURL,
    timeout: 120_000,
    reuseExistingServer,
    env: { NEXT_TELEMETRY_DISABLED: "1", PROJECT_OS_TEST_LOGINS: "" },
  },
});
