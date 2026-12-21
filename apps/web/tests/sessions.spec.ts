import { test, expect } from "@playwright/test";
import { button, capture, detail, field, modal, navigate, signIn } from "./flows";

test("signing out clears private views across tabs even if revocation is interrupted", async ({
  page,
  context,
  baseURL,
}) => {
  const neighbor = { name: "sb-127-auth-token", value: "unrelated-local-project", url: baseURL! };
  await context.addCookies([neighbor]);
  const external = await signIn(page, "sessions");
  const ownsSession = (name: string) => name.startsWith("project-os-") && name.includes("-auth-token");
  const jar = await context.cookies();
  expect(jar.some((c) => ownsSession(c.name) && c.sameSite === "Lax")).toBe(true);
  expect(jar.some((c) => c.name === neighbor.name && c.value === neighbor.value)).toBe(true);
  const { id } = await capture(page, "Private Working Title");
  await button(detail(page), "Add to Favorites").click();
  await expect(button(detail(page), "Remove from Favorites")).toBeVisible();
  await navigate(page, "Projects");
  await button(page, "Filters").click();
  await page.getByRole("checkbox", { name: "Favorites", exact: true }).check();
  await button(page, "Done").click();
  await expect(page.getByRole("heading", { name: "Favorites", exact: true })).toBeVisible();
  await expect(page.locator(".project-row")).toHaveCount(1);
  const peer = await context.newPage();
  await peer.goto("/projects/" + id);
  await expect(detail(peer)).toContainText("Private Working Title");
  await navigate(page, "Settings");
  // Hold a real response until after cancellation. Private data must not be
  // downloaded after the dialog is closed, even if the database finished.
  let resume!: () => void;
  const waiting = new Promise<void>((resolve) => {
    resume = resolve;
  });
  let downloads = 0;
  page.on("download", (download) => {
    downloads++;
    void download.delete();
  });
  const exportPath = "**/rest/v1/rpc/export_workspace";
  await page.route(
    exportPath,
    async (route) => {
      const response = await route.fetch();
      await waiting;
      await route.fulfill({ response });
    },
    { times: 1 },
  );
  await button(page, "Export JSON").click();
  const sent = page.waitForRequest(exportPath);
  await button(modal(page), "Download JSON").click();
  const request = await sent;
  const cancelled = page.waitForEvent("requestfailed", (failed) => failed === request);
  try {
    await button(modal(page), "Cancel").click();
    await expect(modal(page)).toHaveCount(0);
  } finally {
    resume();
  }
  await cancelled;
  await page.route("**/auth/v1/logout*", (route) => route.abort("failed"));
  await button(page, "Sign Out").click();
  await button(modal(page), "Sign Out").click();
  await expect(page.getByRole("heading", { name: "Signed Out Locally" })).toBeVisible();
  await expect(field(peer, "Email")).toBeVisible();
  await expect(peer.locator("body")).not.toContainText("Private Working Title");
  await button(page, "Return to Sign In").click();
  await expect(field(page, "Email")).toBeVisible();
  await page.goto("/projects/" + id);
  await expect(field(page, "Email")).toBeVisible();
  const after = await context.cookies();
  expect(after.some((c) => ownsSession(c.name))).toBe(false);
  expect(after.some((c) => c.name === neighbor.name && c.value === neighbor.value)).toBe(true);
  expect(downloads).toBe(0);
  expect(external).toEqual([]);
});
