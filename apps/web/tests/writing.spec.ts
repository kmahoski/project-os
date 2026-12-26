import { test, expect } from "@playwright/test";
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
  navigate,
  save,
  signIn,
  snap,
  tab,
} from "./flows";

test("edits, technical tokens, demand-loaded long prompts and safe Markdown", async ({ page }) => {
  const external = await signIn(page, "writing");
  let fetches = 0;
  let leaked = false;
  page.on("request", (request) => {
    const url = new URL(request.url());
    if (url.pathname.endsWith("/prompt_versions")) fetches++;
    if (url.href.includes("OrchidMarker")) leaked = true;
  });
  await capture(page, "  Logbook  ", "2024-02-29");
  const form = modal(page);
  const view = detail(page);
  await edit(page);
  await field(form, "Description").fill("A portable field notebook.");
  await field(form, "Next Action").fill("Prepare the first sample.");
  await field(form, "Favorite").check();
  await button(form, "Organization").click();
  await field(form, "Kind").fill("Custom Study");
  await field(form, "Client or Collection").fill("Independent");
  await field(form, "Categories").fill("Research, MSc, msc");
  await field(form, "Tags").fill("Data, Notebooks,DATA");
  await button(form, "Tools & Stack").click();
  await field(form, "AI Tools").fill("ChatGPT,Claude");
  await field(form, "Models").fill("Example");
  await field(form, "Models").press("Enter");
  await field(form, "IDEs or Editors").fill("VS Code, Xcode");
  await field(form, "Target Platforms").fill("Web, macOS");
  await field(form, "Technology Stack").fill("C++,C#,Next.js,.NET,next.JS");
  await form.getByRole("combobox", { name: "Repository Structure" }).selectOption("Single Project");
  await button(form, "Overview").click();
  await expect(form.getByRole("textbox", { name: "Next Action" })).toHaveValue("Prepare the first sample.");
  await save(page);
  await expect(view).toContainText("Custom Study");
  // An unfinished token is still a draft if the editor closes before blur.
  await edit(page);
  await button(form, "Organization").click();
  await field(form, "Tags").pressSequentially("Unsorted");
  await expect(button(form, "Save")).toBeEnabled();
  await page.keyboard.press("Escape");
  await expect(form).toContainText("Keep Your Draft?");
  await button(form, "Continue Editing").click();
  await expect(button(form, "Remove Unsorted")).toBeVisible();
  await button(form, "Remove Unsorted").click();
  await expect(button(form, "Save")).toBeDisabled();
  await field(form, "Tags").fill("Notebook");
  await field(form, "Tags").press("Backspace");
  await button(form, "Tools & Stack").click();
  await button(form, "Organization").click();
  await expect(button(form, "Remove Noteboo")).toBeVisible();
  await button(form, "Cancel").click();
  await button(form, "Discard").click();
  await tab(page, "Notes");
  await button(view, "Add Note").click();
  const note =
    "OrchidMarker in Markdown\n**Next line**\n\n```swift\nlet π = 3.14\n```\n\n" +
    "[Unsafe](javascript:alert(1)) ![No preview](https://example.org/tracker.png) <script>never()</script>";
  await field(form, "Title").fill("Safety check");
  await field(form, "Markdown").fill(note);
  await button(form, "Preview").click();
  await expect(form.locator(".markdown strong")).toHaveText("Next line");
  await expect(form.locator(".markdown img,.markdown script,.markdown a")).toHaveCount(0);
  await snap(page, "markdown-preview");
  await button(form, "Write").click();
  const markdown = form.getByRole("textbox", { name: "Markdown", exact: true });
  await expect(markdown).toHaveValue(note);
  await markdown.press("Meta+Enter");
  await expect(form).toHaveCount(0);
  await expect(view.locator(".markdown strong")).toHaveText("Next line");
  await button(view, "Expand Project").click();
  await expect(view.locator(".tabs .wide-tab").first()).toBeVisible();
  await expect(page.locator(".library")).not.toBeVisible();
  await snap(page, "reading");
  await page.keyboard.press("Escape");
  await expect(view.locator(".markdown strong")).toHaveText("Next line");
  await expect(page.locator(".library")).toBeVisible();
  await expect(view.locator(".markdown pre code")).toContainText("let π");
  await expect(view.locator(".markdown img, .markdown script,.markdown a")).toHaveCount(0);
  await button(view, "Edit").click();
  await field(form, "Title").fill("Updated title");
  await save(page);
  await expect(view).toContainText("Updated title");
  await button(view, "Add Note").click();
  await field(form, "Title").fill("First outline");
  await field(form, "Note Date").fill("2020-02-29");
  await field(form, "Markdown").fill("Older ideas · draft@example.test");
  await save(page);
  await expect(view).toContainText("Older ideas");
  const noteSearch = field(view, "Search Notes");
  await noteSearch.fill("2020-02-29 outline ideas");
  await expect(view.locator("article")).toHaveCount(1);
  await expect(view.locator("article")).toContainText("Older ideas");
  await expect(view.getByRole("status")).toContainText("1 of 2 notes");
  await fit(page);
  await snap(page, "note-history");
  await check(page, "Search note history");
  await noteSearch.fill("π Updated");
  await expect(view.locator("article")).toHaveCount(1);
  await expect(view.locator("article")).toContainText("Updated title");
  await noteSearch.fill("nothing matches");
  await expect(view).toContainText("No matching notes");
  await button(view, "Clear History Search").click();
  await expect(noteSearch).toBeFocused();
  await expect(view.locator("article")).toHaveCount(2);
  await button(view, "Copy Handoff").click();
  const preview = form.getByRole("textbox", { name: "Markdown Preview" });
  const notes = field(form, "Notes");
  const noteChoice = form.getByRole("combobox", { name: "Notes to Include" });
  await expect(preview).not.toHaveValue(/Older ideas|OrchidMarker/);
  await notes.check();
  await expect(preview).toHaveValue(/OrchidMarker/);
  await expect(preview).not.toHaveValue(/Older ideas/);
  await noteChoice.selectOption({ index: 1 });
  await expect(preview).toHaveValue(/Older ideas/);
  await expect(preview).not.toHaveValue(/draft@example|OrchidMarker/);
  await preview.fill("Manual preview edits");
  await noteChoice.selectOption("all");
  await button(page.locator(".confirmation"), "Cancel").click();
  await expect(preview).toHaveValue("Manual preview edits");
  await noteChoice.selectOption("all");
  await button(page.locator(".confirmation"), "Discard Edits").click();
  await expect(preview).toHaveValue(/OrchidMarker[\s\S]*Older ideas/);
  await page.setViewportSize({ width: 320, height: 780 });
  await fit(page);
  await snap(page, "handoff-notes-small");
  await check(page, "Phone handoff note choice");
  await notes.uncheck();
  await notes.check();
  await expect(preview).not.toHaveValue(/Older ideas/);
  await button(form, "Cancel").click();
  await page.setViewportSize({ width: 1440, height: 920 });

  await tab(page, "Links & Repos");
  await button(view, "Add Link").click();
  await field(form, "Label").fill("Example design");
  await form.getByRole("combobox", { name: "Type" }).selectOption("Design");
  await field(form, "URL").fill("javascript:alert(1)");
  await button(form, "Save").click();
  await expect(form).toContainText("without credentials");
  await field(form, "URL").fill("https://example.org/design?q=example");
  await save(page);
  await expect(view.getByRole("link", { name: "Example design" })).toHaveAttribute(
    "referrerpolicy",
    "no-referrer",
  );
  await button(view, "Remove").click();
  await button(form, "Cancel").click();
  await expect(view.getByRole("link", { name: "Example design" })).toBeVisible();
  await button(view, "Remove").click();
  await button(form, "Remove Link").click();
  await expect(view.getByRole("link", { name: "Example design" })).toHaveCount(0);

  await tab(page, "Prompts");
  await button(view, "New Version").click();
  const large =
    "  A synthetic long prompt\n" +
    "Use C# and C++ together · Пример\n".repeat(4200) +
    "```\nOrchidMarker2\n```\n";
  const editor = form.getByRole("textbox", { name: "Prompt Text" });
  await editor.focus();
  await page.keyboard.insertText(large);
  expect(await editor.evaluate((el) => (el as HTMLTextAreaElement).value.length)).toBe(large.length);
  await save(page, "Save Version 1");
  await expect(view).toContainText("Version 1");
  await page.reload();
  await tab(page, "Prompts");
  await expect(view).toContainText("Version 1");
  const versions = field(view, "Search Prompt History");
  await versions.fill("OrchidMarker2");
  await expect(view).toContainText("No matching versions");
  expect(fetches).toBe(0);
  await versions.fill("current V1");
  await expect(view).toContainText("Version 1");
  await page.setViewportSize({ width: 320, height: 740 });
  await fit(page);
  await snap(page, "prompt-history-phone");
  await check(page, "Search prompt versions");
  await versions.press("Escape");
  await expect(versions).toBeFocused();
  await expect(versions).toHaveValue("");
  await page.setViewportSize({ width: 1440, height: 920 });
  expect(fetches).toBe(0);
  await button(view, "View Text").click();
  await expect(view.locator("pre")).toBeVisible();
  expect(await view.locator("pre").evaluate((el) => el.textContent?.length)).toBe(large.length);
  expect(fetches).toBe(1);
  await versions.fill("OrchidMarker2");
  await expect(view.locator("pre")).toHaveCount(0);
  await expect(view).toContainText("No matching versions");
  await snap(page, "prompt-history-empty");
  await tab(page, "Notes");
  await expect(noteSearch).toHaveValue("");
  await tab(page, "Prompts");
  await expect(versions).toHaveValue("");
  await expect(button(view, "View Text")).toBeVisible();
  expect(fetches).toBe(1);
  await tab(page, "Overview");
  await expect(view).toContainText("Feb 29, 2024");
  await snap(page, "overview");
  await navigate(page, "Favorites");
  await expect(page.locator(".project-row")).toHaveCount(1);
  const search = field(page, "Search Projects");
  for (const query of ["C++", "C#", ".NET", "Next.js", "Xcode", "notebooks", "msc", "Claude", "portable"]) {
    const response = page.waitForResponse(
      (r) =>
        r.url().endsWith("/rpc/search_projects") && r.request().postDataJSON()?.p_filters.query === query,
    );
    await search.fill(query);
    await response;
    await expect(page.locator(".project-row")).toHaveCount(1);
  }
  await search.fill("Xcode .NET C++");
  const exact = field(page, "Exact Phrase");
  await expect(exact).not.toBeChecked();
  await expect(page.locator(".project-row")).toHaveCount(1);
  await exact.check();
  await expect(page.getByText("No Matches")).toBeVisible();
  await exact.uncheck();
  await expect(page.locator(".project-row")).toHaveCount(1);
  await search.fill("OrchidMarker");
  await expect(page.getByText("No Matches")).toBeVisible();
  await field(page, "Search Notes & Prompts").check();
  await expect(page.locator(".project-row")).toHaveCount(1);
  await search.fill("Xcode OrchidMarker2");
  await expect(page.locator(".project-row")).toHaveCount(1);
  await button(page, "Save View").click();
  await field(form, "View Name").fill("My Notes");
  await save(page);
  await navigate(page, "Projects");
  await button(page, "Options for My Notes").click();
  await button(page, "Rename View").click();
  await field(form, "View Name").fill("Field Notes");
  await save(page);
  await button(page, "Field Notes").click();
  await expect(search).toHaveValue("Xcode OrchidMarker2");
  await expect(exact).not.toBeChecked();
  await expect(field(page, "Search Notes & Prompts")).toBeChecked();
  await expect(page.locator(".project-row")).toHaveCount(1);
  const data = await exportAll(page);
  expect(data.saved_filters[0].name).toBe("Field Notes");
  await button(page, "Options for Field Notes").click();
  await button(page, "Remove View").click();
  await button(form, "Remove View").click();
  await expect(button(page, "Field Notes")).toHaveCount(0);
  const project = data.projects[0];
  expect(project.tags).toEqual(["Data", "Notebooks"]);
  expect(project.categories).toEqual(["Research", "MSc"]);
  expect(project.platforms).toEqual(["Web", "macOS"]);
  expect(project.stack).toEqual(["C++", "C#", "Next.js", ".NET"]);
  expect(project.structure).toBe("Single Project");
  expect(data.notes.some((item) => item.body === note)).toBe(true);
  expect(data.links.length).toBe(0);
  expect(data.prompt_versions[0].body === large).toBe(true);
  expect(leaked).toBe(false);
  expect(external.length).toBe(0);
});
