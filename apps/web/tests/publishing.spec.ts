import { check } from "./axe";
import { test, expect, type Page } from "@playwright/test";
import {
  button,
  capture,
  detail,
  edit,
  exportAll,
  field,
  modal,
  navigate,
  save,
  signIn,
  snap,
  tab,
} from "./flows";

async function classify(page: Page, kind: string) {
  await edit(page);
  const form = modal(page);
  await form.getByRole("combobox", { name: "Status", exact: true }).selectOption("In Progress");
  await button(form, "Organization").click();
  await field(form, "Kind").fill(kind);
  await save(page);
  await expect(detail(page).locator(".project-heading")).toContainText(kind);
}
async function release(
  page: Page,
  label: string,
  channel: string,
  format: string,
  state: string,
  day: string,
  repo?: string,
) {
  const view = detail(page);
  await tab(page, "Releases");
  await button(view, "Add Release").click();
  const form = modal(page);
  await field(form, "Label").fill(label);
  await field(form, "Channel").fill(channel);
  await field(form, "Format or Environment").fill(format);
  await form.getByRole("combobox", { name: "Release State" }).selectOption(state);
  await form.getByRole("combobox", { name: "Visibility" }).selectOption("Public");
  if (day) await field(form, state === "Live" ? "Actual Date" : "Planned Date").fill(day);
  if (repo) {
    await form
      .getByRole("combobox", { name: "Linked Repository" })
      .selectOption({ label: repo + " · Public" });
  }
  await save(page);
  await expect(view.locator("article").filter({ hasText: label })).toContainText(state);
}
async function choose(page: Page, label: string, option: string) {
  const group = page.getByRole("group", { name: label, exact: true });
  await group.getByRole("checkbox", { name: option, exact: true }).check();
}

test("private research, public companion, independent releases and a three-format book", async ({
  page,
}) => {
  const external = await signIn(page, "publications");
  const study = await capture(page, "Atlas Research", "2024-02-29");
  await classify(page, "Research");
  const view = detail(page);
  await tab(page, "Links & Repos");
  for (const [label, visibility] of [
    ["Private Source", "Private"],
    ["Companion", "Public"],
  ]) {
    await button(view, "Add Repository").click();
    const form = modal(page);
    await field(form, "Label").fill(label);
    await field(form, "Repository URL").fill("https://github.com/example/" + visibility.toLowerCase());
    await form.getByRole("combobox", { name: "Visibility" }).selectOption(visibility);
    await field(form, "Default Branch").fill("main");
    await expect(field(form, "Primary Repository")).toBeChecked({ checked: visibility === "Private" });
    await save(page);
    await expect(view.getByRole("link", { name: label })).toBeVisible();
  }
  const row = page.locator(".project-row", { hasText: "Atlas Research" });
  await expect(row).toContainText("No releases");
  await release(page, "Sample Notebook", "GitHub", "Public notebook", "Live", "2024-04-16", "Companion");
  await expect(view.getByRole("link", { name: "Sample Notebook" })).toHaveAttribute(
    "href",
    "https://github.com/example/public",
  );
  await expect(row).toContainText("1 live · 1 public");
  await expect(row).toContainText("In Progress");
  await tab(page, "Links & Repos");
  const companion = view.locator("article").filter({ hasText: "Companion" });
  await expect(button(companion, "Remove")).toBeDisabled();
  await expect(button(companion, "Edit")).toHaveAccessibleDescription("Repository · Companion");
  await button(companion, "Edit Sample Notebook · Public notebook").click();
  await expect(field(modal(page), "Label")).toHaveValue("Sample Notebook");
  await button(modal(page), "Cancel").click();
  await tab(page, "Resume");
  await expect(view.getByRole("link", { name: "Private Source" })).toHaveAttribute(
    "href",
    "https://github.com/example/private",
  );
  await button(view, "Close Project").click();
  await button(page, "Filters").click();
  await choose(page, "Status", "In Progress");
  await choose(page, "Repository Visibility", "Private");
  await choose(page, "Channel", "GitHub");
  await choose(page, "Publication", "Public");
  await choose(page, "Release Visibility", "Public");
  await choose(page, "Release State", "Live");
  await button(page, "Done").click();
  await expect(page.locator(".project-row")).toHaveCount(1);
  await expect(row).toBeVisible();
  await expect(page.locator(".pagination")).toContainText("of 1");
  await snap(page, "filtered-research");
  await button(page, "Clear All").click();
  const book = await capture(page, "Small Systems Field Guide");
  await classify(page, "Book");
  await release(page, "Digital Edition", "amazon kdp", "Kindle", "Live", "2026-03-01");
  await release(page, "Print Edition", "Amazon KDP", "Paperback", "Ready", "2026-03-20");
  await release(page, "Library Edition", "Amazon KDP", "Hardcover", "Planned", "2026-04-01");
  await button(view, "Archive Project").click();
  await button(modal(page), "Archive Project").click();
  await expect(view.locator(".project-heading")).toContainText("Archived");
  const data = await exportAll(page);
  const novel = data.projects.find((p) => p.id === book.id)!;
  expect(novel.archived_at).toBeTruthy();
  expect(novel.stack.length + novel.ides.length).toBe(0);
  expect(data.repositories.every((r) => r.project_id === study.id)).toBe(true);
  expect(data.releases.filter((r) => r.project_id === book.id && r.url === null)).toHaveLength(3);
  expect(data.releases.find((r) => r.channel === "GitHub")?.repository_id).toBe(
    data.repositories.find((r) => r.visibility === "Public")?.id,
  );
  await navigate(page, "Projects");
  await button(page, "Filters").click();
  await choose(page, "Workspace", "Archived");
  await button(page, "Done").click();
  await expect(page.getByRole("heading", { name: "Archive", exact: true })).toBeVisible();
  await page.locator(".project-row", { hasText: "Small Systems" }).click();
  await button(view, "Restore Project").click();
  await expect(view.locator(".project-heading")).not.toContainText("Archived");
  await expect(view.locator(".project-heading")).toContainText("In Progress");
  await tab(page, "Releases");
  await expect(view.locator("article")).toHaveCount(3);
  for (const date of ["Mar 1, 2026", "Mar 20, 2026", "Apr 1, 2026"]) await expect(view).toContainText(date);
  await navigate(page, "Publishing Queue");
  await expect(field(page, "Filter Channel").locator("option")).toHaveCount(3);
  await field(page, "Filter Channel").selectOption("Amazon KDP");
  await field(page, "Filter Visibility").selectOption("Public");
  await expect(page.locator(".queue-row")).toHaveCount(3);
  await expect(page.locator(".queue-row")).toHaveText([/Hardcover/, /Paperback/, /Kindle/]);
  await snap(page, "queue");
  await field(page, "Filter Visibility").selectOption("Unlisted");
  await expect(page.getByText("No Matching Releases")).toBeVisible();
  await button(page, "Clear").click();
  await expect(page.locator(".queue-row")).toHaveCount(4);
  // Choose a repository that is removed in a second tab before this draft is saved.
  await navigate(page, "Projects");
  await row.click();
  const peer = await page.context().newPage();
  await peer.goto(page.url());
  await tab(peer, "Links & Repos");
  await tab(page, "Releases");
  await button(view, "Add Release").click();
  const form = modal(page);
  await field(form, "Label").fill("Project site");
  await field(form, "Channel").fill("Web");
  await form.getByRole("combobox", { name: "Visibility" }).selectOption("Public");
  const linked = form.getByRole("combobox", { name: "Linked Repository" });
  await linked.selectOption({ label: "Private Source · Private" });
  await expect(form).toContainText("Repository access won’t change");
  await field(form, "Release URL").fill("https://example.org/site");
  await expect(form).not.toContainText("Repository access won’t change");
  await field(form, "Release URL").fill("");
  const source = detail(peer).locator("article").filter({ hasText: "Private Source" });
  await button(source, "Remove").click();
  await button(modal(peer), "Remove Repository").click();
  await expect(source).toHaveCount(0);
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expect(linked.locator("option:checked")).toHaveText("Repository unavailable");
  await page.setViewportSize({ width: 320, height: 510 });
  await field(form, "Label").focus();
  await form.locator(".modal-body").evaluate((el) => el.scrollTo(0, 0));
  await expect(linked).not.toBeInViewport();
  await expect(button(form, "Review Link")).toBeInViewport();
  await button(form, "Review Link").click();
  await expect(linked).toBeFocused();
  await expect(linked).toBeInViewport();
  await expect(button(form, "Save")).toBeDisabled();
  await expect(button(form, "Unlink Repository")).toBeInViewport();
  await snap(page, "unavailable-repository");
  await check(page, "Unavailable repository");
  await button(form, "Unlink Repository").click();
  await expect(linked).toHaveValue("");
  await expect(field(form, "Label")).toHaveValue("Project site");
  await page.setViewportSize({ width: 1440, height: 920 });
  await save(page);
  await expect(view.locator("article").filter({ hasText: "Project site" })).toContainText("Web");
  await peer.close();
  expect(external.length).toBe(0);
});
