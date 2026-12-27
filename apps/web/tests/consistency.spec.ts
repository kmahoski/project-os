import { test, expect, type Page } from "@playwright/test";
import { check } from "./axe";
import {
  button,
  capture,
  detail,
  edit,
  exportAll,
  field,
  fit,
  modal,
  save,
  signIn,
  snap,
  tab,
  top,
} from "./flows";

const action = (page: Page) => modal(page).getByRole("textbox", { name: "Next Action", exact: true });

test("a saved view can adopt current filters without silently replacing another window’s criteria", async ({
  page,
  context,
}) => {
  const external = await signIn(page, "views", "/projects");
  const peer = await context.newPage();
  await peer.goto("/projects");
  for (const tab of [page, peer]) {
    await button(tab, "Active Research").click();
    await expect(tab.locator(".view-name")).toHaveText("Active Research");
    await expect(tab.locator(".project-row")).toHaveCount(1);
  }
  await button(page, "Options for Active Research").click();
  await expect(button(page, "Rename View")).toBeVisible();
  await expect(button(page, "Update Filters")).toHaveCount(0);
  await page.keyboard.press("Escape");
  await field(page, "Search Projects").fill("Retrieval");
  await expect(page.locator(".view-name")).toHaveCount(0);
  await button(page, "Options for Active Research").click();
  await button(page, "Update Filters").click();
  const form = modal(page);
  await expect(form.locator(".view-criteria")).toHaveCount(2);
  await expect(form.locator(".view-criteria").first()).not.toContainText("Retrieval");
  await expect(form.locator(".view-criteria").last()).toContainText("Search · “Retrieval”");
  await snap(page, "view-update");
  await check(page, "Review replacement filters");
  await button(form, "Keep Draft").click();
  const kept = button(page.locator('nav[aria-label="Unsaved Drafts"]'), "Active Research");
  await expect(kept).toBeVisible();
  await button(page, "Options for Active Research").click();
  await expect(button(page, "Rename View")).toBeVisible();
  await expect(button(page, "Update Filters")).toHaveCount(0);
  await page.keyboard.press("Escape");
  await kept.click();
  await field(peer, "Search Projects").fill("CLI");
  await button(peer, "Options for Active Research").click();
  await button(peer, "Update Filters").click();
  await save(peer);
  await expect(peer.locator(".view-name")).toHaveText("Active Research");
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expect(form.locator(".conflict")).toContainText("Search · “CLI”");
  await expect(field(form, "Use saved Filters")).not.toBeChecked();
  await page.setViewportSize({ width: 390, height: 800 });
  await fit(page);
  await snap(page, "view-conflict-phone");
  await button(form, "Merge Changes").click();
  await expect(form.locator(".view-criteria").first()).toContainText("CLI");
  await expect(form.locator(".view-criteria").last()).toContainText("Retrieval");
  await save(page);
  await peer.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expect(peer.locator(".view-name")).toHaveCount(0);
  await expect(field(peer, "Search Projects")).toHaveValue("CLI");
  await button(peer, "Active Research").click();
  await expect(field(peer, "Search Projects")).toHaveValue("Retrieval");
  const data = await exportAll(peer);
  expect(data.saved_filters).toHaveLength(2);
  expect(data.saved_filters.find((v) => v.name === "Active Research")).toMatchObject({
    revision: 3,
    filters: { kind: ["Research"], query: "Retrieval", status: ["In Progress"] },
  });
  await peer.close();
  expect(external).toEqual([]);
});

test("a lost update, subsequent peer edits and private prompt revisions stay separate", async ({
  page,
  context,
}) => {
  await signIn(page, "revisions");
  await capture(page, "Monday review");
  const form = modal(page);
  await edit(page);
  await action(page).fill("Submitted action");
  await field(form, "Description").fill("Submitted description");
  await page.route(
    "**/rpc/write_record",
    async (route) => {
      const response = await route.fetch();
      expect(response.ok()).toBe(true);
      await route.abort("failed");
    },
    { times: 1 },
  );
  await button(form, "Save").click();
  await expect(form).toContainText("last save may have succeeded");

  const peer = await context.newPage();
  await peer.goto(page.url());
  await edit(peer);
  await modal(peer).getByRole("textbox", { name: "Description" }).fill("Newer description");
  await save(peer);
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expect(page.locator(".rotating")).toHaveCount(0);
  await page.route("**/rpc/write_confirmed", (route) => route.abort("failed"), { times: 1 });
  await action(page).fill("");
  await expect(form).toContainText("Couldn’t confirm your previous save");
  await expect(button(form, "Merge Changes")).toHaveCount(0);
  await button(form.locator(".notice"), "Retry").click();
  await expect(form).toContainText("Your last save succeeded");
  await expect(form.locator(".conflict")).toContainText("Newer description");
  await button(form, "Merge Changes").click();
  await expect(action(page)).toHaveValue("");
  await expect(form.getByRole("textbox", { name: "Description" })).toHaveValue("Newer description");
  await save(page);
  await tab(page, "Prompts");
  await button(detail(page), "New Version").click();
  await field(form, "Prompt Text").fill("Reviewed first version");
  await save(page, "Save Version 1");
  await tab(page, "Resume");
  const reads: string[] = [];
  page.on("request", (request) => {
    const url = new URL(request.url());
    if (url.pathname.endsWith("/prompt_versions")) reads.push(url.searchParams.get("id") ?? "");
  });
  await button(detail(page), "View Text").click();
  await expect(detail(page).locator("pre")).toHaveText("Reviewed first version");
  expect(reads).toHaveLength(1);
  await peer.reload();
  await tab(peer, "Prompts");
  const append = async (n: number) => {
    await button(detail(peer), "New Version").click();
    await field(modal(peer), "Prompt Text").fill("Private revision " + n);
    await save(peer, "Save Version " + n);
    await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  };
  await append(2);
  await expect(detail(page)).toContainText("Version 2");
  await expect(button(detail(page), "View Text")).toBeVisible();
  await expect(detail(page).locator("pre")).toHaveCount(0);
  expect(reads).toHaveLength(1);
  await tab(page, "Prompts");
  await button(detail(page), "New Version").click();
  await field(form, "Prompt Text").fill("My revision");
  await append(3);
  await expect(button(form, "Review Version 3")).toBeVisible();
  expect(reads).toHaveLength(1);
  await button(form, "Review Version 3").click();
  await expect(form.locator(".conflict")).toContainText("Private revision 3");
  expect(reads).toHaveLength(2);
  await button(form, "Merge Changes").click();
  await expect(form.getByRole("textbox", { name: "Prompt Text" })).toHaveValue("My revision");
  await save(page, "Save Version 4");
  await peer.close();
  await tab(page, "Prompts");
  const versions = field(detail(page), "Search Prompt History");
  await expect(detail(page).locator("article")).toHaveCount(4);
  await versions.fill("Version 2");
  await expect(detail(page).locator("article")).toHaveCount(1);
  await expect(detail(page).locator("article")).toContainText("Version 2");
  await expect(detail(page).locator("article")).not.toContainText("Current");
  await snap(page, "prompt-history");
  await versions.fill("current");
  await expect(detail(page).locator("article")).toContainText("Version 4");
  expect(reads).toHaveLength(2);
  await button(detail(page), "Copy Handoff").click();
  const promptChoice = form.getByRole("combobox", { name: "Prompt Version" });
  const preview = form.getByRole("textbox", { name: "Markdown Preview" });
  const includePrompt = field(form, "Prompt Text");
  await expect(includePrompt).not.toBeChecked();
  await promptChoice.selectOption({ index: 2 });
  await expect(preview).not.toHaveValue(/Master Prompt/);
  expect(reads).toHaveLength(2);
  await snap(page, "handoff-versions");
  await includePrompt.check();
  await expect(preview).toHaveValue(/Master Prompt · Version 2\nPrivate revision 2/);
  expect(reads).toHaveLength(3);
  await preview.fill("My edited handoff");
  await promptChoice.selectOption({ index: 0 });
  await button(page.locator(".confirmation"), "Cancel").click();
  await expect(preview).toHaveValue("My edited handoff");
  expect(reads).toHaveLength(3);
  await promptChoice.selectOption({ index: 0 });
  await button(page.locator(".confirmation"), "Discard Edits").click();
  await expect(preview).toHaveValue(/Master Prompt · Version 4\nMy revision/);
  await expect(preview).not.toHaveValue(/Private revision 2/);

  let resume!: () => void;
  const held = new Promise<void>((resolve) => {
    resume = resolve;
  });
  const path = "**/rest/v1/prompt_versions?*";
  await page.route(
    path,
    async (route) => {
      await held;
      await route.continue();
    },
    { times: 1 },
  );
  const requested = page.waitForRequest(path);
  await promptChoice.selectOption({ index: 1 });
  const inflight = await requested;
  const cancelled = page.waitForEvent("requestfailed", (request) => request === inflight);
  try {
    await expect(button(form, "Copy Markdown")).toBeDisabled();
    await expect(preview).not.toHaveValue(/Master Prompt/);
    await promptChoice.selectOption({ index: 3 });
    await expect(preview).toHaveValue(/Version 1\nReviewed first version/);
  } finally {
    resume();
  }
  await cancelled;
  await expect(preview).not.toHaveValue(/Private revision 3|My revision/);
  await page.setViewportSize({ width: 320, height: 780 });
  await fit(page);
  await snap(page, "handoff-version-phone");
  await check(page, "Handoff with a prior prompt version");
  await includePrompt.uncheck();
  await expect(preview).not.toHaveValue(/Master Prompt/);
  await expect(promptChoice.locator("option:checked")).toContainText("Version 4");
  await button(form, "Cancel").click();
  await page.setViewportSize({ width: 1440, height: 920 });
  const snapshot = await exportAll(page);
  expect(snapshot.projects[0]).toMatchObject({ next_action: null, description: "Newer description" });
  expect(snapshot.prompt_versions.map((p) => p.body)).toEqual([
    "Reviewed first version",
    "Private revision 2",
    "Private revision 3",
    "My revision",
  ]);
});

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
  await field(modal(peer), "Description").fill("My local description");
  await edit(page);
  await action(page).fill("Write the figure legend");
  await field(modal(page), "Description").fill("Shared description from the first window");
  await save(page);
  await expect(detail(page)).toContainText("Write the figure legend");
  // Exercise a conditional save even if the peer hasn't refreshed yet.
  await action(peer).press("Control+Enter");
  await expect(modal(peer)).toContainText("A Newer Version Is Available");
  await expect(modal(peer).locator(".conflict")).toContainText("Write the figure legend");
  await expect(action(peer)).toHaveValue("Edited in another window");
  const savedDescription = modal(peer).getByRole("checkbox", { name: "Use saved Description" });
  await expect(modal(peer).getByRole("checkbox", { name: "Use saved Next Action" })).not.toBeChecked();
  await savedDescription.check();
  await expect(modal(peer).getByRole("textbox", { name: "Description" })).toHaveValue(
    "My local description",
  );
  await snap(peer, "conflict-review");
  await peer.setViewportSize({ width: 320, height: 510 });
  const newer = modal(peer).getByRole("heading", { name: "A Newer Version Is Available" });
  await action(peer).focus();
  await modal(peer)
    .locator(".modal-body")
    .evaluate((el) => el.scrollTo(0, el.scrollHeight));
  await expect(newer).not.toBeInViewport();
  await expect(button(modal(peer), "Review Changes")).toBeInViewport();
  await button(modal(peer), "Review Changes").click();
  await expect(newer).toBeFocused();
  await expect(newer).toBeInViewport();
  await expect(button(modal(peer), "Save")).toBeDisabled();
  await expect(button(modal(peer), "Merge Changes")).toBeInViewport();
  await expect(action(peer)).toHaveValue("Edited in another window");
  await fit(peer);
  await check(peer, "Review concurrent edits on phone");
  await snap(peer, "conflict-phone");
  await peer.setViewportSize({ width: 1440, height: 920 });
  await expect(savedDescription).toBeChecked();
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
  // Going back online does not guarantee the refresh reached the server.
  const refreshRoute = "**/rpc/project_detail";
  await page.route(refreshRoute, (route) => route.abort("failed"));
  try {
    await context.setOffline(true);
    await expect(page.locator(".offline")).toBeVisible();
    await button(modal(page), "Save").click();
    await expect(button(modal(page).locator("footer"), "Retry")).toBeVisible();
    await expect(action(page)).toHaveValue("Keep working after reconnect");
    await context.setOffline(false);
    await expect(page.locator(".offline")).toHaveCount(0);
    const failedCheck = page.waitForEvent("requestfailed", (r) => r.url().endsWith("/rpc/project_detail"));
    await page.evaluate(() => window.dispatchEvent(new Event("focus")));
    await failedCheck;
    await expect(page.locator(".rotating")).toHaveCount(0);
    await expect(modal(page).locator(".notice")).toHaveCount(1);
    await expect(modal(page).locator(".notice")).toContainText("Couldn’t check for newer edits.");
    await expect(button(modal(page), "Retry")).toHaveCount(1);
    await expect(button(modal(page).locator("footer"), "Retry")).toBeEnabled();
  } finally {
    await page.unroute(refreshRoute);
  }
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
  await field(modal(page), "Title").press("Control+Enter");
  await expect(modal(page).getByRole("heading", { name: "Removed on Another Device" })).toBeFocused();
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
  const refreshRoute = "**/rpc/project_detail";
  await page.route(refreshRoute, (route) => route.abort("failed"));
  try {
    await button(form, "Create Project").click();
    await expect(form).toContainText("Couldn’t check for newer edits.");
    await expect(form).toContainText("last save may have succeeded");
    await name.fill("Revised name");
    // A changed request cannot be replayed against the first write receipt.
    await expect(form.locator("footer .primary:visible")).toBeDisabled();
    await expect(button(form.locator(".notice"), "Retry")).toBeVisible();
    expect(writes).toHaveLength(1);
  } finally {
    await page.unroute(refreshRoute);
  }
  await button(form.locator(".notice"), "Retry").click();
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

test("switching sections cancels late prompts and a delayed copy preserves a newer preview", async ({
  page,
}) => {
  await signIn(page, "clipboard");
  await capture(page, "Delayed clipboard");
  await button(detail(page), "Add Prompt").click();
  await field(modal(page), "Prompt Text").fill("An example for clipboard testing");
  await save(page, "Save Version 1");
  await tab(page, "Resume");
  // Exercise the writeText fallback without reading or replacing the system clipboard.
  await page.evaluate(() => {
    const root = document.documentElement;
    const original = window.fetch;
    window.fetch = async (input, init) => {
      if (String(input).includes("/rest/v1/prompt_versions?")) {
        if (root.dataset.prompt === "mismatch") {
          const response = await original(input, init);
          return Response.json({ ...(await response.json()), version: 99 });
        }
        root.dataset.prompt = "loading";
        root.dataset.inflight = String(Number(root.dataset.inflight ?? 0) + 1);
        await new Promise<void>((resolve) => {
          init?.signal?.addEventListener(
            "abort",
            () => {
              root.dataset.prompt = "cancelled";
              root.dataset.inflight = String(Number(root.dataset.inflight) - 1);
              resolve();
            },
            { once: true },
          );
        });
      }
      return original(input, init);
    };
    Object.defineProperty(window, "ClipboardItem", { value: undefined });
    Object.defineProperty(navigator, "clipboard", {
      value: {
        writeText: () =>
          new Promise<void>((resolve) => {
            root.dataset.copy = "waiting";
            window.addEventListener(
              "allow-copy",
              () => {
                root.dataset.copy = "finished";
                resolve();
              },
              { once: true },
            );
          }),
      },
    });
  });
  const root = page.locator("html");
  await button(detail(page), "Copy Prompt").first().click();
  await expect(root).toHaveAttribute("data-prompt", "loading");
  await tab(page, "Notes");
  await expect(root).toHaveAttribute("data-prompt", "cancelled");
  await expect(root).not.toHaveAttribute("data-copy", "waiting");
  await expect(page.getByText("Copy failed.", { exact: false })).toHaveCount(0);
  await tab(page, "Prompts");
  await button(detail(page), "Copy Prompt").click();
  await expect(root).toHaveAttribute("data-inflight", "1");
  await field(detail(page), "Search Prompt History").fill("v3");
  await expect(root).toHaveAttribute("data-inflight", "0");
  await field(detail(page), "Search Prompt History").clear();
  await button(detail(page), "View Text").click();
  await expect(root).toHaveAttribute("data-inflight", "1");
  await button(detail(page), "Copy Prompt").click();
  await expect(root).toHaveAttribute("data-inflight", "2");
  await button(detail(page), "Hide").click();
  await expect(root).toHaveAttribute("data-inflight", "0");
  await expect(root).not.toHaveAttribute("data-copy", "waiting");
  await expect(page.getByText("Copy failed.", { exact: false })).toHaveCount(0);

  await root.evaluate((element) => element.setAttribute("data-prompt", "mismatch"));
  await button(detail(page), "Copy Prompt").click();
  await expect(page.getByText("Copy failed.", { exact: false })).toBeVisible();
  await expect(root).not.toHaveAttribute("data-copy", "waiting");
  await button(page, "Dismiss Error").click();

  await tab(page, "Resume");
  await button(detail(page), "Copy Handoff").click();
  const preview = modal(page).getByRole("textbox", { name: "Markdown Preview", exact: true });
  await button(modal(page), "Copy Markdown").click();
  await expect(root).toHaveAttribute("data-copy", "waiting");
  await preview.fill("Edited while waiting for the clipboard");
  await page.evaluate(() => window.dispatchEvent(new Event("allow-copy")));
  await expect(modal(page).getByText("Copied the earlier preview.", { exact: false })).toBeVisible();
  await expect(button(modal(page), "Copy Markdown")).toBeEnabled();
  await expect(preview).toHaveValue("Edited while waiting for the clipboard");
});
