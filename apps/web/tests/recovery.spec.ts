import { test, expect } from "@playwright/test";
import { check } from "./axe";
import { button, field, modal, navigate, signIn, exportAll, root, snap } from "./flows";
import recovery from "../../../contracts/recovery.json";

test("recovery previews a private file and safely retries a lost confirmation", async ({ page }) => {
  test.setTimeout(180000);
  const network = await signIn(page, "recovery");
  await navigate(page, "Settings");
  const dialog = modal(page);
  const open = button(page, "Import JSON");
  const choose = field(dialog, "Workspace export");
  let previews = 0;
  let writes = 0;
  page.on("request", (request) => {
    if (request.method() !== "POST") return;
    const path = new URL(request.url()).pathname;
    if (path.endsWith("/preview_workspace_import")) previews++;
    if (path.endsWith("/import_workspace")) writes++;
  });
  await open.click();
  await expect(choose).toBeFocused();
  await choose.setInputFiles({
    name: "damaged.json",
    mimeType: "application/json",
    buffer: Buffer.from("not a workspace"),
  });
  await button(dialog, "Preview Import").click();
  await expect(dialog).toContainText("complete version 1");
  expect(previews).toBe(0);
  await choose.setInputFiles({
    name: "private.json",
    mimeType: "application/json",
    buffer: Buffer.from(
      JSON.stringify({
        ...recovery,
        notes: [{ ...recovery.notes[0], body: "password=" + "z".repeat(24) }],
      }),
    ),
  });
  await button(dialog, "Preview Import").click();
  await expect(dialog).toContainText("possible credentials");
  expect(previews).toBe(0);
  const file = root + "/contracts/recovery.json";
  await choose.setInputFiles(file);
  await check(page, "Recovery file selection");
  await snap(page, "recovery-file");
  expect(previews).toBe(0);
  await button(dialog, "Preview Import").click();
  await expect(dialog.getByRole("heading", { name: "Review the import" })).toBeFocused();
  await expect(dialog).toContainText("1 archived project");
  await expect(dialog).not.toContainText(recovery.projects[0].name);
  await expect(dialog).not.toContainText(recovery.prompt_versions[0].body.trim());
  expect(previews).toBe(1);
  expect(writes).toBe(0);
  await page.keyboard.press("Escape");
  await expect(open).toBeFocused();
  expect((await exportAll(page)).projects).toHaveLength(0);

  await page.setViewportSize({ width: 320, height: 620 });
  await open.click();
  await choose.setInputFiles(file);
  await button(dialog, "Preview Import").click();
  await expect(button(dialog, "Restore Workspace")).toBeVisible();
  await check(page, "Recovery at phone width");
  expect(await dialog.evaluate((el) => el.scrollWidth <= el.clientWidth + 1)).toBe(true);
  await snap(page, "recovery");
  expect(writes).toBe(0);
  let rejectOnce = true;
  let intercepted = false;
  let resume!: () => void;
  const hold = new Promise<void>((resolve) => {
    resume = resolve;
  });
  await page.route("**/rest/v1/rpc/import_workspace", async (route) => {
    if (route.request().method() !== "POST" || intercepted) return route.fallback();
    if (rejectOnce) {
      rejectOnce = false;
      return route.fulfill({
        status: 422,
        json: { code: "PT422", message: "Invalid records" },
      });
    }
    const response = await route.fetch();
    expect(response.ok()).toBe(true);
    intercepted = true;
    await hold;
    await route.fulfill({ response, status: 503, contentType: "application/json", body: "{}" });
  });
  await button(dialog, "Restore Workspace").click();
  await expect(dialog).toContainText("invalid records");
  await expect(choose).toHaveValue("");
  await expect(button(dialog, "Preview Import")).toBeDisabled();
  await button(dialog, "Cancel").click();
  await expect(open).toBeFocused();
  expect((await exportAll(page)).projects).toHaveLength(0);
  await open.click();
  await choose.setInputFiles(file);
  await button(dialog, "Preview Import").click();
  await button(dialog, "Restore Workspace").click();
  try {
    await expect.poll(() => intercepted).toBe(true);
    await expect(button(dialog, "Close")).toBeDisabled();
    await expect(button(dialog, "Cancel")).toBeDisabled();
    await page.keyboard.press("Escape");
    await expect(dialog).toBeVisible();
  } finally {
    resume();
  }
  await expect(button(dialog, "Retry Recovery")).toBeVisible();
  await expect(dialog.getByRole("alert")).toBeInViewport();
  await expect(button(dialog, "Close Review")).toBeEnabled();
  expect(intercepted).toBe(true);
  await button(dialog, "Retry Recovery").click();
  await expect(dialog).toHaveCount(0);
  await expect(page.getByText(/Workspace restored/)).toBeVisible();
  const backup = await exportAll(page);
  expect(backup.projects).toHaveLength(2);
  expect(backup.prompt_versions.map((p) => p.body)).toEqual(recovery.prompt_versions.map((p) => p.body));
  expect(backup.releases[0].repository_id).toBe(backup.repositories[0].id);
  expect(backup.repositories[0].id).not.toBe(recovery.repositories[0].id);
  await open.click();
  await expect(dialog).toContainText("requires an empty workspace");
  await expect(choose).toHaveCount(0);
  expect(writes).toBe(3);
  expect(network.length).toBe(0);
});
