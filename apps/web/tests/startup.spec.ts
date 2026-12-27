import { test, expect, type Page, type Route } from "@playwright/test";
import { button, field, fit, modal, signIn, snap } from "./flows";
import { server } from "./server";

async function slowStart(page: Page, path: string) {
  let resume!: () => void;
  const hold = new Promise<void>((resolve) => {
    resume = resolve;
  });
  let pending = 0;
  const intercept = async (route: Route) => {
    if (route.request().resourceType() === "script") {
      pending++;
      await hold;
    }
    await route.fallback();
  };
  await page.route("**/*", intercept);
  try {
    await page.goto(path, { waitUntil: "commit" });
    await expect.poll(() => pending).toBeGreaterThan(0);
    await expect(page.getByRole("heading", { name: /Project OS/ })).toBeVisible();
    await expect(page.getByRole("status")).toHaveText("Loading…");
    await expect(page.locator("form, input, button")).toHaveCount(0);
    await fit(page);
    if (path === "/") await snap(page, "startup-phone");
  } finally {
    resume();
    await page.unroute("**/*", intercept);
  }
}

test("sign-in and settings work on the first click after delayed scripts", async ({ page }) => {
  let errors = 0;
  page.on("pageerror", () => errors++);
  await page.route("**/*", (route) => {
    const origin = new URL(route.request().url()).origin;
    if (origin !== server.baseURL && origin !== process.env.PROJECT_OS_TEST_API) return route.abort();
    return route.fallback();
  });
  await page.setViewportSize({ width: 320, height: 660 });
  await slowStart(page, "/");
  await button(page, "Show Password").click();
  await expect(field(page, "Password")).toHaveAttribute("type", "text");
  await page.setViewportSize({ width: 1440, height: 920 });
  const external = await signIn(page, "startup");
  await slowStart(page, "/settings");
  await button(page, "Export JSON").click();
  await expect(button(modal(page), "Download JSON")).toBeVisible();
  await button(modal(page), "Cancel").click();
  await expect(modal(page)).toHaveCount(0);
  expect(external).toEqual([]);
  expect(errors).toBe(0);
});

test.describe("JavaScript disabled", () => {
  test.use({ javaScriptEnabled: false, viewport: { width: 320, height: 660 } });

  test("explain how to start without offering a native sign-in submission", async ({ page }) => {
    await page.goto("/");
    // Playwright excludes noscript from ordinary text searches.
    const instructions = page.locator(".startup noscript");
    await expect(instructions).toBeVisible();
    expect(await instructions.textContent()).toBe("Enable JavaScript and reload this page to continue.");
    await expect(page.getByRole("status")).toHaveCount(0);
    await expect(page.locator("form, input, button")).toHaveCount(0);
    await fit(page);
    await snap(page, "startup-no-scripts");
  });
});
