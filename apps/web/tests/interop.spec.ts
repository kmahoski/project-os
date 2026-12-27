import { test, expect } from "@playwright/test";
import { execFileSync } from "node:child_process";
import {
  button,
  capture,
  credentials,
  detail,
  exportAll,
  field,
  modal,
  root,
  save,
  signIn,
  snap,
  tab,
  top,
} from "./flows";
import first from "../../../contracts/prompt.json";
import second from "../../../contracts/prompt-v2.json";

// Run the browser at UTC+14, independently of the Mac's time zone.
test.use({ timezoneId: "Pacific/Kiritimati" });

function nativeLaunch(id: string, day: string, reopenFolder: boolean) {
  const { email, password } = credentials("smoke");
  execFileSync(
    "bash",
    ["scripts/mac.sh", "test", "-quiet", "-only-testing:ProjectOSTests/SharedDraftTests/testSharedDraft"],
    {
      cwd: root,
      stdio: "inherit",
      timeout: 300_000,
      env: {
        ...process.env,
        TEST_RUNNER_PROJECT_OS_DRAFT: id,
        TEST_RUNNER_PROJECT_OS_REOPEN_FOLDER: reopenFolder ? "1" : "0",
        TEST_RUNNER_PROJECT_OS_DAY: day,
        TEST_RUNNER_PROJECT_OS_FIXTURE_EMAIL: email,
        TEST_RUNNER_PROJECT_OS_FIXTURE_PASSWORD: password,
      },
    },
  );
  const result = JSON.parse(
    execFileSync(
      "xcrun",
      ["xcresulttool", "get", "test-results", "summary", "--path", "build/latest-ProjectOS-macOS.xcresult"],
      { cwd: root, encoding: "utf8" },
    ),
  );
  expect([result.passedTests, result.failedTests, result.skippedTests]).toEqual([1, 0, 0]);
}

test("@smoke · a web draft and two Unicode prompts travel through the native app", async ({ page }) => {
  // Two separate Xcode invocations can each take five minutes on a cold runner.
  test.setTimeout(720_000);
  const external = await signIn(page, "smoke");
  await expect(page.getByText("Start Your Workspace")).toBeVisible();
  const { id, day } = await capture(page, "  Crosswind Notebook  ");
  const view = detail(page);
  await expect(view.locator(".project-heading")).toContainText("Draft");
  expect(day).toBe(
    await page.evaluate(() => {
      const d = new Date();
      return [
        d.getFullYear(),
        String(d.getMonth() + 1).padStart(2, "0"),
        String(d.getDate()).padStart(2, "0"),
      ].join("-");
    }),
  );

  await field(page, "Search Projects").fill("Crosswind");
  await button(page, "Save View").click();
  await field(modal(page), "View Name").fill("Across Devices");
  await save(page);
  await expect(button(page, "Across Devices")).toBeVisible();
  await button(view, "Add Prompt").click();
  await field(modal(page), "Prompt Text").fill(first.body);
  await field(modal(page), "Tool").fill(first.tool);
  await save(page, "Save Version 1");
  await expect(view.getByText(/Version 1/)).toBeVisible();

  nativeLaunch(id, day, false);
  try {
    const portable = await exportAll(page);
    expect(portable.projects.map((p) => p.id)).toEqual([id]);
    expect(/LocalFolderFixture-|bookmark|file:\/\/|\/Users\//i.test(JSON.stringify(portable))).toBe(false);
  } finally {
    nativeLaunch(id, day, true);
  }
  await page.goBack();
  await expect(view).toBeVisible();
  await button(top(page), "Refresh").click();
  await expect(view).toContainText("Compare the first two readings.");
  await expect(view).toContainText("Ready for review.");
  await expect(view.getByRole("link", { name: "Original Discussion" })).toHaveAttribute(
    "href",
    "https://example.org/origin",
  );
  await expect(view).toContainText("Version 2");
  expect(page.url().endsWith("/projects/" + id)).toBe(true);
  await snap(page, "desktop-resume");
  await tab(page, "Tools & Stack");
  for (const label of ["Claude Code", "Codex CLI", "Xcode", "Next.js", "SwiftUI", "C++"]) {
    await expect(view.getByText(label, { exact: true })).toBeVisible();
  }
  await button(view, "Edit").click();
  await button(modal(page), "Overview").click();
  await expect(field(modal(page), "Project Date")).toHaveValue(day);
  await button(modal(page), "Cancel").click();
  await tab(page, "Prompts");
  const versions = view.locator("article");
  await expect(versions).toHaveCount(2);
  await button(versions.first(), "View Text").click();
  await expect(versions.first().locator("pre")).toBeVisible();
  expect((await versions.first().locator("pre").textContent()) === second.body).toBe(true);
  await button(versions.last(), "View Text").click();
  await button(versions.last(), "Restore as New Version").click();
  expect(
    (await modal(page).getByRole("textbox", { name: "Prompt Text" }).inputValue()) === first.body,
  ).toBe(true);
  await save(page, "Save Version 3");
  await expect(versions).toHaveCount(3);
  await button(versions.first(), "Copy Prompt").click();
  await expect
    .poll(async () =>
      page.evaluate(() => navigator.clipboard.readText()).then((text) => text === first.body),
    )
    .toBe(true);

  await button(view, "Copy Handoff").click();
  const preview = modal(page).getByRole("textbox", { name: "Markdown Preview" });
  const initial = await preview.inputValue();
  expect(initial.includes("Compare the first two readings.")).toBe(true);
  expect(/Recorded on Mac|example\.org|Прва|Втора/.test(initial)).toBe(false);
  for (const scope of ["Notes", "Private Links", "Prompt Text"]) await field(modal(page), scope).check();
  await expect(preview).toHaveValue(/Прва/);
  const full = await preview.inputValue();
  expect(full.includes("Recorded on Mac.") && full.includes("example.org/origin")).toBe(true);
  await preview.fill(full + "\n\nRecheck the figures.");
  await button(modal(page), "Copy Markdown").click();
  await expect(modal(page)).toHaveCount(0);
  expect(
    await page
      .evaluate(() => navigator.clipboard.readText())
      .then((t) => t.endsWith("Recheck the figures.")),
  ).toBe(true);

  const response = await page.reload();
  expect(response?.headers()["cache-control"]).toContain("no-store");
  await expect(view).toContainText("Version 3");
  const result = await exportAll(page);
  expect(result.projects.length).toBe(1);
  expect(result.projects[0].id).toBe(id);
  expect(result.projects[0].project_date).toBe(day);
  expect(result.prompt_versions.map((p) => p.version)).toEqual([1, 2, 3]);
  expect(result.prompt_versions.every((p, i) => p.body === [first.body, second.body, first.body][i])).toBe(
    true,
  );
  expect(result.saved_filters.length).toBe(1);
  await button(page, "Sign Out").click();
  const revoked = page.waitForResponse(
    (response) =>
      new URL(response.url()).pathname.endsWith("/auth/v1/logout") &&
      response.request().method() === "POST",
  );
  await button(modal(page), "Sign Out").click();
  expect((await revoked).ok()).toBe(true);
  await expect(field(page, "Email")).toBeVisible();
  await page.goto("/projects/" + id);
  await expect(page.getByRole("heading", { name: "Sign In" })).toBeVisible();
  await expect(page.locator("body")).not.toContainText("Crosswind");
  expect(external.length).toBe(0);
});
