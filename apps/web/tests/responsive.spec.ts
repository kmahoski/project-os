import { test, expect } from "@playwright/test";
import {
  button,
  capture,
  detail,
  edit,
  expectSelectHeight,
  field,
  fit,
  modal,
  navigate,
  save,
  signIn,
  snap,
  tab,
  top,
} from "./flows";

test("keyboard capture, dialogs, narrow navigation, long names and themes", async ({ page }) => {
  const problems: string[] = [];
  page.on("pageerror", (e) => problems.push(e.name));
  page.on("console", (m) => {
    if (m.type() === "error") problems.push("browser error");
  });
  const external = await signIn(page, "responsive");
  await snap(page, "desktop-empty");
  await page.keyboard.press("Meta+k");
  await expect(field(page, "Search Commands")).toBeFocused();
  await page.keyboard.press("Escape");
  await expect(modal(page)).toHaveCount(0);
  await page.keyboard.press("Control+k");
  await expect(field(page, "Search Commands")).toBeFocused();
  await page.keyboard.type("New Project");
  await page.keyboard.press("Enter");
  await expect(field(modal(page), "Project Name")).toBeFocused();
  await field(modal(page), "Project Name").fill("   ");
  await button(modal(page), "Create Project").click();
  await expect(modal(page)).toContainText("can’t be blank");
  await field(modal(page), "Project Name").fill("Project 01");
  await page.keyboard.press("Enter");
  await expect(detail(page).getByRole("heading", { name: "Project 01" })).toBeVisible();
  await edit(page);
  await field(modal(page), "Next Action").fill("Check the reading list");
  await page.keyboard.press("Escape");
  await expect(modal(page)).toContainText("Keep Your Draft?");
  await expect(button(modal(page), "Continue Editing")).toBeFocused();
  await page.keyboard.press("Enter");
  await expect(modal(page).getByRole("textbox", { name: "Next Action" })).toBeFocused();
  await page.keyboard.press("Escape");
  await button(modal(page), "Keep Draft").click();
  await button(detail(page), "Close Project").click();
  await page.keyboard.press("Control+k");
  await button(modal(page), "Drafts").click();
  const draftSearch = field(page, "Search Commands");
  await draftSearch.fill("reading list");
  await expect(modal(page).getByRole("option")).toHaveCount(0);
  await draftSearch.fill("Project 01");
  await draftSearch.press("Enter");
  await expect(modal(page).getByRole("textbox", { name: "Next Action" })).toHaveValue(
    "Check the reading list",
  );
  await button(modal(page), "Keep Draft").click();
  await button(page.locator('nav[aria-label="Unsaved Drafts"]'), "Project 01").click();
  await expect(modal(page).getByRole("textbox", { name: "Next Action" })).toHaveValue(
    "Check the reading list",
  );
  await save(page);
  await button(page, "Collapse Sidebar").click();
  await button(page, "Expand Sidebar").click();
  for (let i = 2; i <= 14; i++) await capture(page, "Project " + String(i).padStart(2, "0"));
  const long = "Project 15 · " + "OneUnbrokenTitle".repeat(13);
  await capture(page, long);
  await fit(page);
  await button(detail(page), "Close Project").click();
  await field(page, "Search Projects").fill("Project");
  await expect(page.locator(".project-row")).toHaveCount(15);
  await expect(page.locator(".project-list")).toHaveAttribute("aria-busy", "false");
  await expectSelectHeight(field(page, "Sort by"), 32);
  await snap(page, "desktop-list");
  await page.setViewportSize({ width: 390, height: 780 });
  await fit(page);
  await expectSelectHeight(field(page, "Sort by"), 40);
  await snap(page, "phone-list");
  const pane = page.locator(".library");
  const item = page.locator(".project-row").filter({ hasText: "Project 01" });
  await item.scrollIntoViewIfNeeded();
  const start = await pane.evaluate((el) => el.scrollTop);
  expect(start).toBeGreaterThan(150);
  await item.click();
  await expect(detail(page)).toContainText("Check the reading list");
  await snap(page, "phone-resume");
  await button(detail(page), "Back").click();
  await expect(field(page, "Search Projects")).toHaveValue("Project");
  await expect(item).toHaveAttribute("aria-pressed", "true");
  await expect(item).toBeFocused();
  expect(Math.abs(start - (await pane.evaluate((el) => el.scrollTop)))).toBeLessThan(5);
  await item.click();
  await expect(detail(page)).toBeVisible();
  await button(detail(page), "Copy Handoff").click();
  const preview = modal(page).getByRole("textbox", { name: "Markdown Preview" });
  await preview.fill("Locally edited handoff");
  await page.goBack();
  await expect(preview).toHaveValue("Locally edited handoff");
  await page.keyboard.press("Escape");
  await button(page.locator(".confirmation"), "Cancel").click();
  await expect(preview).toHaveValue("Locally edited handoff");
  await page.keyboard.press("Escape");
  await button(page.locator(".confirmation"), "Discard Edits").click();
  await expect(modal(page)).toHaveCount(0);
  await expect(field(page, "Search Projects")).toHaveValue("Project");
  await expect(item).toHaveAttribute("aria-pressed", "true");
  expect(Math.abs(start - (await pane.evaluate((el) => el.scrollTop)))).toBeLessThan(5);
  await page.locator(".project-row").filter({ hasText: long }).click();
  await expect(detail(page)).toContainText(long);
  await button(detail(page), "Show Full Name").click();
  await expect(button(detail(page), "Show Less")).toHaveAttribute("aria-expanded", "true");
  await button(detail(page), "Show Less").click();
  for (const width of [320, 390, 768, 899, 900, 1024, 1440, 1920]) {
    await page.setViewportSize({ width, height: width < 400 ? 740 : 900 });
    await fit(page);
    for (const section of [
      "Tools & Stack",
      "Links & Repos",
      "Releases",
      "Prompts",
      "Notes",
      "Overview",
      "Resume",
    ]) {
      await tab(page, section);
      await fit(page);
    }
    if ([320, 768, 1024].includes(width)) {
      await snap(page, "long-name-" + width);
      await edit(page);
      await fit(page);
      const choices = modal(page).getByRole("combobox", { name: /^(Status|Priority)$/ });
      await expectSelectHeight(choices, width <= 480 ? 40 : 38, 2);
      await snap(page, "editor-" + width);
      await button(modal(page), "Cancel").click();
    }
  }
  await page.setViewportSize({ width: 768, height: 980 });
  await button(detail(page), "Back").click();
  await navigate(page, "Settings");
  await button(page, "Dark").click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await page.reload();
  await expect(button(page, "Dark")).toHaveAttribute("aria-pressed", "true");
  await navigate(page, "Home");
  await expect(page.locator(".home-row")).toHaveCount(8);
  await snap(page, "tablet-home-dark");
  await page.setViewportSize({ width: 390, height: 780 });
  await page.locator(".home-row").filter({ hasText: "Project 13" }).first().click();
  await expect(detail(page)).toBeVisible();
  await snap(page, "phone-dark");
  await button(detail(page), "Back").click();
  await navigate(page, "Projects");
  await field(page, "Search Projects").fill("Unmatched query");
  await expect(page.getByText("No Matches")).toBeVisible();
  await fit(page);
  await button(page, "Clear Filters").click();
  await button(top(page), "New Project").click();
  await fit(page);
  await page.keyboard.press("Escape");
  await expect(modal(page)).toHaveCount(0);
  expect(external.length).toBe(0);
  expect(problems).toEqual([]);
});
