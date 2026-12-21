import { test, expect, type Page } from "@playwright/test";
import { check } from "./axe";
import {
  button,
  capture,
  detail,
  edit,
  exportAll,
  field,
  modal,
  save,
  signIn,
  snap,
  tab,
  top,
} from "./flows";

const action = (page: Page) => modal(page).getByRole("textbox", { name: "Next Action", exact: true });

test("two editors keep their own drafts, merge deliberately and retry safely", async ({
  page,
  context,
}) => {
  await signIn(page, "conflict");
  await capture(page, "Converging Edits");
  const peer = await context.newPage();
  await peer.goto(page.url());
  await edit(peer);
  await action(peer).fill("Edited in another window");
  await edit(page);
  await action(page).fill("Write the figure legend");
  await field(modal(page), "Description").fill("Shared description from the first window");
  await save(page);
  await expect(detail(page)).toContainText("Write the figure legend");
  if (await button(modal(peer), "Save").isEnabled()) await button(modal(peer), "Save").click();
  await expect(modal(peer)).toContainText("A Newer Version Is Available");
  await expect(modal(peer).locator(".conflict")).toContainText("Write the figure legend");
  await expect(action(peer)).toHaveValue("Edited in another window");
  await snap(peer, "conflict-review");
  await button(modal(peer), "Merge Changes").click();
  await expect(action(peer)).toHaveValue("Edited in another window");
  await expect(modal(peer).getByRole("textbox", { name: "Description" })).toHaveValue(
    "Shared description from the first window",
  );
  await save(peer);
  await expect(detail(peer)).toContainText("Edited in another window");

  await page.reload();
  await edit(page);
  await action(page).fill("Keep this private draft");
  await edit(peer);
  await action(peer).fill("A refreshed server action");
  await save(peer);
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expect(modal(page).locator(".conflict")).toContainText("A refreshed server action");
  await expect(action(page)).toHaveValue("Keep this private draft");
  await button(modal(page), "Reload").click();
  await button(page.locator(".confirmation"), "Replace Draft").click();
  await expect(action(page)).toHaveValue("A refreshed server action");
  await button(modal(page), "Cancel").click();
  await peer.close();

  await edit(page);
  await action(page).fill("Keep working after reconnect");
  await context.setOffline(true);
  await expect(page.locator(".offline")).toBeVisible();
  await button(modal(page), "Save").click();
  await expect(button(modal(page), "Retry").last()).toBeVisible();
  await expect(action(page)).toHaveValue("Keep working after reconnect");
  await context.setOffline(false);
  await expect(page.locator(".offline")).toHaveCount(0);
  await expect(modal(page).locator(".notice")).toHaveCount(1);
  await save(page, "Retry");
  await expect(detail(page)).toContainText("Keep working after reconnect");

  await tab(page, "Notes");
  await button(detail(page), "Add Note").click();
  await field(modal(page), "Markdown").fill("This note must be created exactly once.");
  let committed = false;
  const requestIDs: string[] = [];
  await page.route("**/rest/v1/rpc/write_record", async (route) => {
    requestIDs.push(route.request().postDataJSON().p_request_id);
    if (committed) return route.continue();
    const response = await route.fetch();
    if (response.ok()) committed = true;
    await route.abort("failed");
  });
  await button(modal(page), "Save").click();
  await expect(button(modal(page), "Retry")).toBeVisible();
  expect(committed).toBe(true);
  await save(page, "Retry");
  expect(requestIDs.length).toBeGreaterThanOrEqual(2);
  expect(new Set(requestIDs).size).toBe(1);
  committed = false;
  requestIDs.length = 0;
  await tab(page, "Prompts");
  await button(detail(page), "New Version").click();
  await field(modal(page), "Prompt Text").fill("Keep one version after an interrupted response.");
  await button(modal(page), "Save Version 1").click();
  await expect(button(modal(page), "Retry")).toBeVisible();
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expect(modal(page)).toContainText("last save may have succeeded");
  await save(page, "Retry");
  expect(new Set(requestIDs).size).toBe(1);
  await page.unroute("**/rest/v1/rpc/write_record");
  const projectPath = page.url();
  const result = await exportAll(page);
  expect(result.notes.length).toBe(1);
  expect(result.prompt_versions.map((p) => p.version)).toEqual([1]);
  expect(result.projects[0].next_action).toBe("Keep working after reconnect");

  // A deletion in another window must not discard an unsaved text edit or
  // silently resurrect the original row and reuse its revision sequence.
  await page.goto(projectPath);
  const deleting = await context.newPage();
  await deleting.goto(projectPath);
  await tab(page, "Notes");
  await tab(deleting, "Notes");
  await button(detail(page), "Edit").click();
  const draft = modal(page).getByRole("textbox", { name: "Markdown", exact: true });
  const revised = "Keep these local edits after the source note is removed.";
  await draft.fill(revised);
  await button(detail(deleting), "Remove").click();
  await button(modal(deleting), "Remove Note").click();
  await expect(detail(deleting)).toContainText("No Notes Yet");
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  const recover = button(modal(page), "Use as New Note");
  await expect(recover).toBeVisible();
  await expect(draft).toHaveValue(revised);
  await snap(page, "recover-note");
  await check(page, "Removed note recovery");
  await recover.click();
  await expect(recover).toHaveCount(0);
  await expect(draft).toHaveValue(revised);
  await save(page);
  await expect(detail(page)).toContainText(revised);
  await deleting.close();
  const recovered = await exportAll(page);
  expect(recovered.notes).toHaveLength(1);
  expect(recovered.notes[0]).toMatchObject({
    body: revised,
    revision: 1,
    project_id: result.projects[0].id,
    note_date: result.notes[0].note_date,
  });
  expect(recovered.notes[0].id).not.toBe(result.notes[0].id);
});

test("editing after an interrupted create updates the same project and appends a fresh prompt", async ({
  page,
}) => {
  await signIn(page, "interrupt");
  const writes: { id: string; request: string; expected: number }[] = [];
  await page.route("**/rest/v1/rpc/write_record", async (route) => {
    const { p_id, p_request_id, p_expected } = route.request().postDataJSON();
    writes.push({ id: p_id, request: p_request_id, expected: p_expected });
    if (writes.length % 2 === 0) return route.continue();
    const response = await route.fetch();
    expect(response.ok()).toBe(true);
    await route.abort("failed");
  });
  const form = modal(page);
  await button(top(page), "New Project").click();
  const name = field(form, "Project Name");
  await name.fill("Temporary name");
  await button(form, "Create Project").click();
  await expect(form).toContainText("last save may have succeeded");
  await name.fill("Revised name");
  await expect(form.locator(".conflict")).toContainText("Temporary name");
  await button(form, "Merge Changes").click();
  await expect(name).toHaveValue("Revised name");
  await save(page);
  expect(writes[0].id).toBe(writes[1].id);
  expect(writes[0].request).not.toBe(writes[1].request);
  await page.goto("/projects/" + writes[0].id);
  await tab(page, "Prompts");
  await button(detail(page), "New Version").click();
  const body = form.getByRole("textbox", { name: "Prompt Text", exact: true });
  await body.fill("First version");
  await button(form, "Save Version 1").click();
  await expect(form).toContainText("last save may have succeeded");
  await body.fill("An intentional follow-up");
  await expect(form.locator(".conflict")).toContainText("First version");
  await button(form, "Merge Changes").click();
  await expect(body).toHaveValue("An intentional follow-up");
  await save(page, "Save Version 2");
  expect(writes[2].id).not.toBe(writes[3].id);
  expect(writes.map((w) => w.expected)).toEqual([0, 1, 0, 1]);
  const result = await exportAll(page);
  expect(result.projects).toHaveLength(1);
  expect(result.projects[0]).toMatchObject({ id: writes[0].id, name: "Revised name", revision: 2 });
  expect(result.prompt_versions.sort((a, b) => a.version - b.version).map((v) => v.body)).toEqual([
    "First version",
    "An intentional follow-up",
  ]);
});
