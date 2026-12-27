import { test, expect } from "@playwright/test";
import { check } from "./axe";
import {
  button,
  capture,
  detail,
  edit,
  field,
  inForcedColors,
  modal,
  navigate,
  signIn,
  tab,
} from "./flows";

test("accessible workspace, editors, menus and a compact dark layout", async ({ page }) => {
  await page.goto("/");
  await expect(field(page, "Email")).toBeVisible();
  await expect(page.locator("head > title")).toHaveCount(1);
  const product = await page.title();
  expect(product).toMatch(/Project OS/);
  await check(page, "Sign in");
  const external = await signIn(page, "access");
  await expect(page).toHaveTitle("Home · " + product);
  await expect(page.getByRole("region", { name: "Home", exact: true })).toBeVisible();
  await check(page, "Home");
  await page.keyboard.press("Control+k");
  await expect(field(page, "Search Commands")).toBeFocused();
  await check(page, "Palette");
  await inForcedColors(page, async () => {
    const group = modal(page).getByRole("group", { name: "Search in" });
    const active = group.getByRole("button", { pressed: true });
    const search = field(page, "Search Commands");
    await expect(active).toHaveCSS("outline-style", "solid");
    await search.press("ArrowDown");
    await expect(search).toBeFocused();
    const picked = modal(page).getByRole("option", { selected: true });
    await expect(picked).toHaveCSS("outline-style", "solid");
    await expect(search).toHaveAttribute("aria-activedescendant", (await picked.getAttribute("id"))!);
    await active.focus();
    await expect(active).toHaveCSS("outline-style", "double");
    await search.focus();
  });
  await page.keyboard.press("Escape");
  await expect(modal(page)).toHaveCount(0);
  await capture(page, "Accessible Workspace");
  await expect(detail(page)).toContainText("Next Action");
  await expect(page).toHaveTitle("Project Details · " + product);
  await expect(page.getByRole("region", { name: "Project Details", exact: true })).toBeFocused();
  await check(page, "Resume");
  await edit(page);
  await check(page, "Overview form");
  await button(modal(page), "Tools & Stack").click();
  await check(page, "Tools form");
  await button(modal(page), "Cancel").click();
  await tab(page, "Releases");
  await button(detail(page), "Add Release").click();
  await check(page, "Release form");
  await button(modal(page), "Cancel").click();
  await navigate(page, "Projects");
  await button(page, "Filters").click();
  await expect(field(page, "Find a filter")).toBeFocused();
  await check(page, "Filters");
  const menu = page.locator(".filter-menu");
  await field(menu, "Today").check();
  await field(menu, "Overdue").check();
  await button(menu, "Done").click();
  const chips = page.getByRole("group", { name: "Active filters" });
  const today = button(chips, "Remove filter · Target Date · Today");
  await today.focus();
  await today.press("Enter");
  const other = button(chips, "Remove filter · Target Date · Overdue");
  await expect(other).toBeFocused();
  await other.press("Space");
  await expect(button(page, "Filters")).toBeFocused();
  // Move directly to a filter before the popover's delayed focus restoration.
  await button(page, "Filters").click();
  await field(menu, "Today").check();
  await field(menu, "Overdue").check();
  await button(menu, "Done").evaluate(async (done: HTMLButtonElement) => {
    done.focus();
    done.click();
    await Promise.resolve();
    const first = document.querySelector<HTMLButtonElement>('[data-filter][aria-label$="· Today"]');
    if (!first) throw new Error("Expected an active Today filter");
    first.focus();
    first.click();
    await new Promise<void>((resolve) =>
      requestAnimationFrame(() => requestAnimationFrame(() => resolve())),
    );
  });
  await expect(today).toHaveCount(0);
  await expect(other).toBeFocused();
  await other.press("Space");
  await expect(button(page, "Filters")).toBeFocused();
  await button(page, "Filters").click();
  await field(page, "Find a filter").press("Escape");
  await expect(button(page, "Filters")).toBeFocused();
  const sort = field(page, "Sort by");
  await expect(sort).toHaveAccessibleDescription("Sorted by Activity, descending.");
  await sort.selectOption("target");
  await expect(sort).toHaveAccessibleDescription("Sorted by Target Date, ascending.");
  await expect(button(page, "Sort Descending")).toHaveAccessibleDescription(
    "Sorted by Target Date, ascending.",
  );
  await navigate(page, "Settings");
  await button(page, "Dark").click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await expect(page).toHaveTitle("Settings · " + product);
  await check(page, "Dark settings");
  await inForcedColors(page, async () => {
    await expect(button(page, "Dark")).toHaveCSS("outline-style", /^(solid|double)$/);
  });
  await page.reload();
  await expect(page.locator("head > title")).toHaveCount(1);
  await expect(page).toHaveTitle("Settings · " + product);
  await expect(button(page, "Dark")).toBeVisible();
  await page.setViewportSize({ width: 390, height: 780 });
  await navigate(page, "Projects");
  await expect(page.locator(".project-row")).toHaveCount(1);
  await check(page, "Phone list");
  await page.locator(".project-row").click();
  await expect(detail(page)).toBeVisible();
  await expect(page).toHaveTitle("Project Details · " + product);
  await expect(page.locator("head > title")).toHaveCount(1);
  await check(page, "Phone resume");
  await button(detail(page), "Copy Handoff").click();
  await check(page, "Handoff");
  expect(external).toEqual([]);
});
