import { expect, type Page, type Locator } from "@playwright/test";
import type {
  Project,
  PromptVersion,
  Release,
  Repository,
  Note,
  SavedFilter,
  ProjectLink,
} from "../lib/database";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { server } from "./server";

export const root = path.resolve(process.cwd(), "../..");
type Case =
  | "smoke"
  | "recovery"
  | "publications"
  | "conflict"
  | "library"
  | "revisions"
  | "responsive"
  | "writing"
  | "sessions"
  | "startup"
  | "access"
  | "views"
  | "targets"
  | "daily"
  | "clipboard"
  | "interrupt";
export type Login = { email: string; password: string };
export type Snapshot = {
  schema_version: number;
  projects: Project[];
  notes: Note[];
  saved_filters: SavedFilter[];
  repositories: Repository[];
  links: ProjectLink[];
  releases: Release[];
  prompt_versions: PromptVersion[];
};
export function credentials(name: Case): Login {
  const value = JSON.parse(process.env.PROJECT_OS_TEST_LOGINS ?? "{}")[name];
  if (!value || !value.email.endsWith("@example.test"))
    throw new Error("Run from the repository root with pnpm test:e2e");
  return value;
}
export const button = (root: Page | Locator, name: string) =>
  root.getByRole("button", { name, exact: true });
export const field = (root: Page | Locator, name: string) => root.getByLabel(name, { exact: true });
export const modal = (page: Page) => page.locator("[role=dialog].modal");
export const detail = (page: Page) => page.locator(".project-view");
export const top = (page: Page) => page.locator(".toolbar");

export async function signIn(page: Page, name: Case, path = "/") {
  const user = credentials(name);
  const api = new URL(process.env.PROJECT_OS_TEST_API ?? "");
  expect(["127.0.0.1", "localhost"]).toContain(api.hostname);
  const prohibited: string[] = [];
  await page.context().route("**/*", (r) => {
    const url = new URL(r.request().url());
    if (
      url.protocol === "http:" &&
      ["127.0.0.1", "localhost"].includes(url.hostname) &&
      (url.origin === api.origin || url.origin === server.baseURL)
    )
      return r.continue();
    prohibited.push(url.protocol);
    return r.abort();
  });
  const response = await page.goto(path);
  expect(response?.headers()["cache-control"]).toContain("no-store");
  await field(page, "Email").fill(user.email);
  try {
    await field(page, "Password").fill(user.password);
  } catch {
    throw new Error("Sign-in form did not accept local test credentials");
  }
  await button(page, "Sign In").click();
  await expect(top(page)).toBeVisible();
  if (path === "/" && name !== "daily" && name !== "views" && name !== "targets" && name !== "library")
    await expect(page.getByRole("heading", { name: "Start Your Workspace" })).toBeVisible();
  expect(prohibited.length, "No external requests on sign-in").toBe(0);
  return prohibited;
}

export async function navigate(page: Page, label: string) {
  if (await button(top(page), "Open Sidebar").isVisible()) await button(top(page), "Open Sidebar").click();
  await page
    .locator(".sidebar:visible nav")
    .getByRole("button", { name: new RegExp("^" + label + "(\\s*\\d+)?$") })
    .click();
  await expect(top(page).getByRole("heading", { name: label, exact: true })).toBeVisible();
}

export async function tab(page: Page, name: string) {
  await expect(detail(page).locator("nav")).toBeVisible();
  const target = button(detail(page).locator("nav"), name);
  if (await target.isVisible()) await target.click();
  else {
    await detail(page)
      .getByRole("button", { name: /More Project Sections$/ })
      .click();
    await button(page.locator(".section-menu"), name).click();
  }
  await expect(detail(page).locator('.tabs [aria-current="page"]:visible')).toHaveText(name);
}

export async function capture(page: Page, name: string, day?: string) {
  await button(top(page), "New Project").click();
  const form = modal(page);
  await expect(field(form, "Project Name")).toBeFocused();
  await field(form, "Project Name").fill(name);
  const date = field(form, "Project Date");
  if (day) await date.fill(day);
  const selected = await date.inputValue();
  await button(form, "Create Project").click();
  await expect(detail(page).getByRole("heading", { name: name.trim(), exact: true })).toBeVisible();
  const id = page.url().split("/").pop()!;
  expect(id).toMatch(/^[0-9a-f-]{36}$/);
  return { day: selected, id };
}

export async function edit(page: Page) {
  await tab(page, "Resume");
  await button(detail(page), "Edit").first().click();
  await expect(field(modal(page), "Project Name")).toBeVisible();
}

export async function save(page: Page, name = "Save") {
  await button(modal(page), name).click();
  await expect(modal(page)).toHaveCount(0);
  await expect(page.locator(".rotating")).toHaveCount(0);
}

export async function exportAll(page: Page): Promise<Snapshot> {
  await navigate(page, "Settings");
  await button(page, "Export JSON").click();
  await expect(modal(page)).toContainText("private project text");
  const pending = page.waitForEvent("download");
  await button(modal(page), "Download JSON").click();
  const download = await pending;
  const data = JSON.parse(await readFile(await download.path(), "utf8")) as Snapshot;
  await download.delete();
  expect(data.schema_version).toBe(1);
  expect(Object.keys(data).sort()).toEqual([
    "exported_at",
    "links",
    "notes",
    "projects",
    "prompt_versions",
    "releases",
    "repositories",
    "saved_filters",
    "schema_version",
  ]);
  expect(
    /file:\/\/|\/Users\/|bookmark|refresh_token|access_token|sb_secret_/i.test(JSON.stringify(data)),
  ).toBe(false);
  return data;
}

export async function expectSelectHeight(menus: Locator, minimum: number, count = 1) {
  await expect(menus).toHaveCount(count);
  const heights = await menus.evaluateAll((nodes) =>
    nodes.map((node) => (node instanceof HTMLSelectElement ? node.offsetHeight : 0)),
  );
  expect(Math.min(...heights)).toBeGreaterThanOrEqual(minimum);
}

export async function fit(page: Page) {
  const errors = await page
    .locator(
      "html, .shell, .panes, .library, .detail, .tabs, .toolbar, .project-heading, .modal, .modal-body, .search-row, .project-grid, .sidebar, .segments, .home, .schedule, .target-row, .history-filter, .continue-project, .scheduled-release, .queue-row, .queue-controls, .option-row, .publishing, .auth, .settings, .filter-menu, .release-open",
    )
    .evaluateAll((nodes) =>
      nodes
        .filter((node) => node.clientWidth > 0 && node.scrollWidth > node.clientWidth + 2)
        .map((node) => [node.className || node.nodeName, node.clientWidth, node.scrollWidth]),
    );
  expect(errors).toEqual([]);
  // An input can clip the placeholder even when its surrounding row fits.
  const clipped = await page.locator(".search input:placeholder-shown").evaluateAll((inputs) => {
    const probe = document.createElement("span");
    probe.style.cssText = "position:fixed;visibility:hidden;white-space:pre;width:max-content";
    document.body.append(probe);
    const hints = [];
    for (const input of inputs) {
      if (!(input instanceof HTMLInputElement) || !input.clientWidth) continue;
      const style = getComputedStyle(input);
      const available = input.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
      probe.style.fontFamily = style.fontFamily;
      probe.style.fontSize = style.fontSize;
      probe.style.fontWeight = style.fontWeight;
      probe.style.letterSpacing = style.letterSpacing;
      probe.textContent = input.placeholder;
      if (probe.offsetWidth > available + 1) hints.push([input.placeholder, available, probe.offsetWidth]);
    }
    probe.remove();
    return hints;
  });
  expect(clipped).toEqual([]);
}

// Chromium can emulate the OS palette. Check non-color selection cues
// separately from the normal light and dark accessibility scans.
export async function inForcedColors(page: Page, verify: () => Promise<void>) {
  if (page.context().browser()?.browserType().name() !== "chromium") return;
  await page.emulateMedia({ forcedColors: "active", reducedMotion: "reduce" });
  try {
    expect(await page.evaluate(() => matchMedia("(forced-colors: active)").matches)).toBe(true);
    await verify();
  } finally {
    await page.emulateMedia({ forcedColors: null, reducedMotion: null });
  }
}

export async function snap(page: Page, name: string) {
  if (process.env.PROJECT_OS_REVIEW === "1") {
    await page.evaluate(() => document.fonts.ready.then(() => undefined));
    await page.screenshot({
      style: ".toast {visibility:hidden!important}",
      path: path.join(root, "build/review/web", name + ".png"),
      animations: "disabled",
    });
  }
}
