import { test, expect } from "@playwright/test";
import { check } from "./axe";
import {
  button,
  detail,
  expectSelectHeight,
  exportAll,
  field,
  fit,
  inForcedColors,
  modal,
  navigate,
  save,
  signIn,
  snap,
  tab,
} from "./flows";

test("the library recovers its last page and keeps failed refreshes distinguishable from empty searches", async ({
  page,
}) => {
  const external = await signIn(page, "library");
  await navigate(page, "Projects");
  const rows = page.locator(".project-row");
  await expect(rows).toHaveCount(40);
  await expect(page.locator(".pagination")).toContainText("1–40 of 41");
  for (const width of [320, 390, 486, 615, 740, 900, 1280]) {
    await page.setViewportSize({ width, height: 790 });
    await fit(page);
    if (width === 320 || width === 390) await snap(page, "reading-list-" + width);
  }
  // Changing pages should continue at the new first row. A slower response
  // must not move focus back if the reader has moved to a different control.
  const nextPage = button(page, "Next Page");
  const sort = field(page, "Sort by");
  await expect(sort).toHaveAccessibleDescription(/Page 1 of 2/);
  let continuePage!: () => void;
  const hold = new Promise<void>((resolve) => {
    continuePage = resolve;
  });
  await page.route(
    "**/rpc/search_projects",
    async (route) => {
      await hold;
      await route.continue();
    },
    { times: 1 },
  );
  const loadingPage = page.waitForRequest("**/rpc/search_projects");
  try {
    await nextPage.press("Enter");
    await loadingPage;
    await expect(page.locator(".sort-controls .match-count")).toBeFocused();
    await sort.focus();
  } finally {
    continuePage();
  }
  await expect(rows).toHaveCount(1);
  await expect(sort).toBeFocused();
  await expect(sort).toHaveAccessibleDescription(/Page 2 of 2/);
  await button(page, "Previous Page").press("Enter");
  await expect(rows).toHaveCount(40);
  await expect(rows.first()).toBeFocused();
  await nextPage.press("Enter");
  await expect(rows).toHaveCount(1);
  await expect(rows).toBeFocused();
  await rows.click();
  await button(detail(page), "Archive Project").click();
  await button(modal(page), "Archive Project").click();
  await expect(page.locator(".pagination")).toContainText("1–40 of 40");
  await button(detail(page), "Close Project").click();
  await expect(rows).toHaveCount(40);

  await page.route("**/rpc/search_projects", (route) => route.abort("failed"));
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  const notice = page.getByRole("alert").filter({ hasText: "Showing the last results" });
  await expect(notice).toBeVisible();
  await expect(rows).toHaveCount(40);
  await page.unroute("**/rpc/search_projects");
  await button(notice, "Retry").click();
  await expect(notice).toHaveCount(0);

  const search = field(page, "Search Projects");
  let resume!: () => void;
  const wait = new Promise<void>((resolve) => {
    resume = resolve;
  });
  await page.route(
    "**/rpc/search_projects",
    async (route) => {
      await wait;
      await route.continue();
    },
    { times: 1 },
  );
  const requested = page.waitForRequest("**/rpc/search_projects");
  await search.fill("Reading 32");
  await requested;
  try {
    await expect(rows.first()).toHaveAttribute("aria-disabled", "true");
    await rows.first().evaluate((row) => (row as HTMLButtonElement).click());
    await expect(detail(page)).toHaveCount(0);
  } finally {
    resume();
  }
  await expect(rows).toHaveCount(1);
  await expect(rows).toContainText("Reading 32");
  await expect(rows).toBeEnabled();
  expect(external).toEqual([]);
});

test("project targets remain distinct from releases and saved windows follow the local day", async ({
  page,
}) => {
  await page.clock.install();
  const external = await signIn(page, "targets");
  const home = page.locator(".home");
  const targets = home.locator(".target-row");
  await expect(targets).toHaveCount(3);
  await expect(targets.first()).toContainText("The Field Guide");
  await expect(targets.first()).toContainText("Overdue");
  await expect(targets.nth(1)).toContainText("Today");
  const previousDay = await targets.first().locator("time").getAttribute("datetime");
  await page.setViewportSize({ width: 390, height: 830 });
  await targets.first().scrollIntoViewIfNeeded();
  await fit(page);
  await snap(page, "targets-home-phone");
  await targets.first().click();
  await expect(detail(page).locator(".project-heading")).toContainText("Overdue");
  await button(detail(page), "Back").click();
  await expect(targets.first()).toBeFocused();
  await button(home, "View Targets").click();
  const rows = page.locator(".project-row");
  await expect(rows).toHaveCount(4);
  await expect(rows.first()).toContainText("The Field Guide");
  await expect(field(page, "Sort by")).toHaveValue("target");
  await button(page, "Sort Descending").click();
  await expect(rows.first()).toContainText("Margin Notes");
  await button(page, "Sort Ascending").click();
  await expect(rows.last()).toContainText("Margin Notes");
  for (const width of [320, 390, 768, 1024, 1440]) {
    await page.setViewportSize({ width, height: 850 });
    await fit(page);
    if (width === 390 || width === 1440) await snap(page, "targets-" + width);
  }
  await check(page, "Open project targets");
  await button(page, "Filters 1").click();
  const menu = page.locator(".filter-menu");
  await field(menu, "Find a filter").fill("target");
  const originalChoices = await menu.locator("label").allTextContents();
  // Keyboard focus should survive the change. WebKit does not focus a
  // checkbox on pointer activation, so activate it with the keyboard.
  const today = field(menu, "Today");
  await today.focus();
  await today.press("Space");
  await expect(today).toBeChecked();
  expect(await menu.locator("label").allTextContents()).toEqual(originalChoices);
  await expect(today).toBeFocused();
  await expect(field(menu, "Open targets")).not.toBeChecked();
  await field(menu, "Overdue").check();
  await expect(rows).toHaveCount(2);
  await snap(page, "targets-menu");
  await check(page, "Target filter choices");
  await field(menu, "Overdue").uncheck();
  await button(menu, "Done").click();
  await expect(rows).toHaveCount(1);
  await expect(rows.first()).toContainText("Retrieval Study");
  await button(page, "Save View").click();
  await field(modal(page), "View Name").fill("Due today");
  await save(page);
  const data = await exportAll(page);
  const view = data.saved_filters.find((v) => v.name === "Due today");
  expect(view?.filters).toMatchObject({ target: ["Today"] });
  expect(view?.filters).not.toHaveProperty("_today");
  await button(page, "Due today").click();
  await expect(rows).toHaveCount(1);
  await expect(rows.first()).toContainText("Retrieval Study");
  await page.clock.setFixedTime(new Date(previousDay + "T12:00:00"));
  await page.clock.fastForward(61_000);
  await expect(rows).toHaveCount(1);
  await expect(rows.first()).toContainText("The Field Guide");
  await expect(rows.first().locator("time.target-date")).toContainText("Today");
  await page.clock.setFixedTime(new Date());
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await expect(rows.first()).toContainText("Retrieval Study");
  expect(external).toEqual([]);
});

test("daily workspace · resume, jump across the library and edit the right release", async ({ page }) => {
  const errors: string[] = [];
  page.on("pageerror", (e) => errors.push(e.name));
  await page.goto("/");
  await expect(field(page, "Email")).toBeVisible();
  await snap(page, "sign-in");
  const external = await signIn(page, "daily");
  const home = page.locator(".home");
  const rows = home.locator(".home-row");
  await expect(home.locator(".scheduled-release")).toHaveCount(4);
  await expect(rows).toHaveCount(5);
  expect(
    await rows.evaluateAll((all) => new Set(all.map((row) => row.getAttribute("data-project"))).size),
  ).toBe(5);
  await expect(home.locator(".continue-project")).toContainText("Margin Notes");
  await expect(home).toContainText("Proofread the chapter");
  await snap(page, "home");
  await check(page, "Populated home");
  for (const width of [320, 390, 768, 899, 900, 1024, 1101, 1220, 1280, 1440]) {
    await page.setViewportSize({ width, height: width < 400 ? 780 : 920 });
    await fit(page);
    if (width <= 390) {
      const clipping = await home
        .locator(".home-row:not(.continue-project) .row-main > span")
        .evaluateAll((items) =>
          items.some(
            (item) => item.scrollWidth > item.clientWidth + 1 || item.scrollHeight > item.clientHeight + 1,
          ),
        );
      expect(clipping, "Keep short next actions readable at " + width).toBe(false);
    }
    if ([320, 390, 1024, 1280].includes(width)) await snap(page, "home-" + width);
  }
  await home.locator(".continue-project").click();
  await expect(detail(page).locator(".markdown")).toContainText("72 characters");
  await fit(page);
  await snap(page, "home-resume");
  await check(page, "Populated home-resume");
  await button(detail(page), "Close Project").click();
  await navigate(page, "Projects");
  await expect(page.locator(".project-row")).toHaveCount(5);
  await snap(page, "library");
  await check(page, "Populated library");
  await page.locator(".project-row").first().focus();
  await page.keyboard.press("ArrowDown");
  await expect(page.locator(".project-row").nth(1)).toBeFocused();
  await page.keyboard.press("ArrowUp");
  await page.keyboard.press("Enter");
  await expect(detail(page)).toContainText("Margin Notes");
  await page.keyboard.press("Control+k");
  const search = field(modal(page), "Search Commands");
  await search.fill("Retrieval");
  await expect(modal(page).getByRole("option")).toHaveCount(1);
  await expect(modal(page)).toContainText("Lightweight Retrieval Study");
  await snap(page, "jump");
  await check(page, "Populated jump");
  await search.press("Enter");
  await expect(detail(page)).toContainText("Compare recall");
  await button(detail(page), "Archive Project").click();
  await button(modal(page), "Archive Project").click();
  await expect(detail(page)).toContainText("Archived");
  await navigate(page, "Home");
  await page.keyboard.press("Meta+k");
  await search.fill("Retrieval");
  await expect(modal(page).getByRole("option")).toContainText("Archived");
  await search.press("Enter");
  await expect(page.getByRole("heading", { name: "Archive", exact: true })).toBeVisible();
  await button(detail(page), "Restore Project").click();
  await expect(detail(page)).not.toContainText("Archived");
  await page.keyboard.press("Control+k");
  await button(modal(page), "Releases").click();
  await expect(search).toBeFocused();
  await search.fill("small kindle");
  await expect(modal(page).getByRole("option")).toHaveCount(1);
  await expect(modal(page).getByRole("option")).toContainText("Kindle");
  await snap(page, "jump-releases");
  await check(page, "Release lookup");
  await search.press("Enter");
  await expect(detail(page).locator(".highlighted")).toContainText("Kindle");
  await inForcedColors(page, async () => {
    await expect(detail(page).locator(".highlighted")).toHaveCSS("outline-style", "solid");
    await expect(detail(page).locator(".tabs [aria-current]:visible")).toHaveCSS("outline-style", "solid");
    await expect(page.locator('.queue-dates [aria-pressed="true"]')).toHaveCSS("outline-style", "solid");
    await expect(page.locator('.release-open[aria-pressed="true"]')).toHaveCSS("outline-style", "solid");
    await snap(page, "release-contrast");
  });
  await expect(page.getByRole("heading", { name: "Publishing Queue", exact: true })).toBeVisible();
  await button(detail(page), "Close Project").click();
  await expect(
    page.locator(".queue-row").filter({ hasText: "Kindle" }).locator(".release-open"),
  ).toBeFocused();
  await page.keyboard.press("Control+k");
  // A partial lookup must not turn a queued Enter into a different destination.
  const lookup = "**/rpc/search_projects";
  let releaseLookup!: () => void;
  const blocked = new Promise<void>((resolve) => {
    releaseLookup = resolve;
  });
  await page.route(lookup, async (route) => {
    if (route.request().postDataJSON()?.p_filters?.query !== "hardcover") return route.fallback();
    await blocked;
    await route.fulfill({ status: 503, json: { message: "Unavailable" } });
  });
  try {
    const waiting = page.waitForRequest(
      (r) => r.url().endsWith("/rpc/search_projects") && r.postDataJSON()?.p_filters?.query === "hardcover",
    );
    await search.fill("Hardcover");
    await waiting;
    await expect(modal(page).getByRole("status")).toContainText("Searching");
    await search.press("Enter");
    releaseLookup();
    await expect(modal(page).getByRole("status")).toContainText("Some results are unavailable");
    await expect(modal(page).getByRole("option", { name: /Hardcover/ })).toBeVisible();
    await expect(search).toBeFocused();
    await search.press("Escape");
    await expect(modal(page)).toHaveCount(0);
  } finally {
    releaseLookup();
    await page.unroute(lookup);
  }
  await page.keyboard.press("Control+k");
  await search.fill("Hardcover");
  await search.press("Enter");
  await expect(detail(page).locator(".highlighted")).toContainText("Hardcover");
  await navigate(page, "Publishing Queue");
  await expect(page.locator(".queue-row")).toHaveCount(6);
  await snap(page, "publishing");
  await check(page, "Populated publishing");
  for (const width of [320, 390, 615, 650, 900, 1101, 1440]) {
    await page.setViewportSize({ width, height: 820 });
    await fit(page);
    await expectSelectHeight(page.locator(".queue-controls select"), width <= 480 ? 40 : 38, 3);
    if (width === 390) await snap(page, "publishing-phone");
  }
  await page.setViewportSize({ width: 320, height: 510 });
  await page.keyboard.press("Control+k");
  await expect(search).toBeFocused();
  await fit(page);
  await button(modal(page), "Views").click();
  await search.fill("Active Research");
  await expect(modal(page).getByRole("option")).toHaveCount(1);
  await fit(page);
  await snap(page, "jump-small");
  await search.press("Shift+Enter");
  await expect(field(modal(page), "View Name")).toHaveValue("Active Research");
  await button(modal(page), "Cancel").click();
  await page.setViewportSize({ width: 320, height: 780 });
  const releaseSearch = field(page, "Search Releases");
  const state = field(page, "Filter Release State");
  const schedule = page.getByRole("group", { name: "Release schedule" });
  const upcoming = schedule.getByRole("button", { name: /Upcoming/ });
  const week = schedule.getByRole("button", { name: /Next 7 days/ });
  await expect(week).toContainText("2");
  await week.click();
  await expect(page.locator(".queue-row")).toHaveText([/Kindle/, /Mac Preview/]);
  await state.selectOption("Ready");
  await expect(week).toContainText("1");
  await expect(page.locator(".queue-row")).toHaveCount(1);
  await fit(page);
  await button(page, "Clear").click();
  await releaseSearch.fill("Small paperback");
  await upcoming.click();
  await field(page, "Filter Channel").selectOption("Amazon KDP");
  await expect(page.locator(".queue-row")).toHaveCount(1);
  await fit(page);
  await snap(page, "publishing-filtered-small");
  await check(page, "Filtered mobile releases");
  await releaseSearch.press("Enter");
  await expect(detail(page).locator(".highlighted")).toContainText("Paperback");
  expect(page.url()).not.toMatch(/Small|paperback|Amazon|Upcoming/i);
  await page.goBack();
  await expect(releaseSearch).toHaveValue("Small paperback");
  await expect(upcoming).toHaveAttribute("aria-pressed", "true");
  await state.selectOption("Live");
  await expect(page.getByText("No Matching Releases")).toBeVisible();
  await button(page, "Clear").click();
  await expect(page.locator(".queue-row")).toHaveCount(6);
  await page.setViewportSize({ width: 1440, height: 820 });
  const hardcover = page.locator(".queue-row").filter({ hasText: "Hardcover" });
  await hardcover.locator(".release-open").click();
  await expect(detail(page).locator(".highlighted")).toContainText("Hardcover");
  await expect(page.locator(".queue-row.selected")).toHaveCount(1);
  await expect(hardcover).toHaveClass(/selected/);
  await tab(page, "Overview");
  await hardcover.locator(".release-open").click();
  await expect(detail(page).locator(".highlighted")).toContainText("Hardcover");
  await fit(page);
  await snap(page, "publishing-detail");
  await check(page, "Populated publishing-detail");
  await button(detail(page), "Close Project").click();
  await expect(hardcover.locator(".release-open")).toBeFocused();
  const pencil = hardcover.getByRole("button", { name: /Edit Release .*Hardcover/ });
  await pencil.click();
  await expect(field(modal(page), "Format or Environment")).toHaveValue("Hardcover");
  await field(modal(page), "Label").fill("Library Edition");
  await save(page);
  await expect(hardcover).toContainText("Library Edition");
  await expect(pencil).toBeFocused();
  await expect(page.locator(".queue-row").filter({ hasText: "First Edition" })).toHaveCount(2);
  await navigate(page, "Settings");
  await button(page, "Dark").click();
  await navigate(page, "Home");
  await expect(home.locator(".scheduled-release")).toHaveCount(4);
  await snap(page, "home-dark");
  await check(page, "Populated home-dark");
  await page.setViewportSize({ width: 390, height: 820 });
  const paperback = home.locator(".scheduled-release").filter({ hasText: "Paperback" });
  await paperback.click();
  await expect(detail(page).locator(".highlighted")).toContainText("Paperback");
  await tab(page, "Resume");
  await expect(detail(page)).toContainText("Proofread");
  await button(detail(page), "Back").click();
  await expect(paperback).toBeFocused();
  await expect(home.locator('[aria-pressed="true"]')).toHaveCount(1);
  await navigate(page, "Projects");
  const query = field(page, "Search Projects");
  await query.fill("Retrieval");
  await query.press("Enter");
  await expect(detail(page)).toContainText("Compare recall");
  await button(detail(page), "Back").click();
  await expect(query).toHaveValue("Retrieval");
  await navigate(page, "Settings");
  await page.goBack();
  await expect(query).toHaveValue("Retrieval");
  await expect(page.locator(".project-row")).toHaveCount(1);
  expect(await page.evaluate(() => JSON.stringify(history.state))).not.toContain("Retrieval");
  await page.keyboard.press("Meta+k");
  await search.fill("Margin Notes");
  await search.press("Enter");
  await expect(detail(page)).toContainText("Margin Notes");
  expect(external).toEqual([]);
  expect(errors).toEqual([]);
});
