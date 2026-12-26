import {
  reviewFields,
  canRecover,
  changed,
  hasUnsavedWork,
  startDraft,
  rebase,
  recoverDraft,
} from "../lib/edit";
import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import {
  containsCredential,
  emptyQueueFilters,
  queueResults,
  repositoryLink,
  type ReleaseWindow,
  searchFilters,
  searchParameters,
  filterSummary,
  sameFilters,
  targetTiming,
  publication,
  dateLabel,
  eventDay,
  plannedLabel,
  homeProjects,
  historyRows,
  eventLabel,
  handoff,
  selectedPrompt,
  mutation,
  parseRoute,
  privateDefaults,
  redact,
  releaseURL,
  safeURL,
  today,
  toggleValue,
  unique,
  upcoming,
  type Detail,
} from "../lib/domain";
import type { PromptVersion } from "../lib/database";
import { work_status, work_priority, release_state } from "../lib/database";

const fixture = (name: string) =>
  JSON.parse(readFileSync(new URL("../../../contracts/" + name + ".json", import.meta.url), "utf8"));
const record: Detail = fixture("detail");
const prompt: PromptVersion = fixture("prompt");

test("history matches local fields and exact versions, never the full prompt", () => {
  for (const { query, note, prompt: found } of fixture("history")) {
    assert.equal(historyRows(record.notes, query).length, Number(note));
    assert.equal(historyRows(record.prompts, query).length, Number(found));
  }
  const v11 = { ...record.prompts[0], version: 11, summary: "Café" };
  assert.equal(historyRows([v11], "CAFE\u0301 V11").length, 1);
  assert.equal(historyRows([v11], "v1").length, 0);
  assert.equal(historyRows([prompt], "Прва").length, 0);
  assert.equal(historyRows([v11, ...record.prompts], "current v1").length, 0);
  assert.equal(historyRows([{ ...record.notes[0], title: "Outline" }], "π OUTLINE").length, 1);
});

test("view summaries explain scope, matching and filters without changing the saved search", () => {
  const a = {
    query: "Atlas C++",
    archived: true,
    favorite: true,
    deep: true,
    target: ["Today", "Overdue"],
  };
  const b = { ...a, words: false, kind: [], target: ["Overdue", "Today"] };
  assert.equal(sameFilters(a, b), true);
  assert.equal(sameFilters(a, { ...b, words: true }), false);
  assert.equal(sameFilters({ query: "", deep: false, kind: [] }, {}), true);
  assert.deepEqual(filterSummary(a), [
    "Archived Favorites",
    "Exact Phrase · “Atlas C++”",
    "Search Notes & Prompts",
    "Target Date · Today, Overdue",
  ]);
  assert.deepEqual(filterSummary({ query: "Atlas C++", words: true }), [
    "Projects",
    "Search · “Atlas C++”",
  ]);
});

test("target choices can narrow, combine, and roll forward without pinning the saved day", () => {
  const open = { target: ["Open targets"] };
  assert.deepEqual(searchParameters(open), open);
  const today = toggleValue(open, "target", "Today");
  assert.deepEqual(today, { target: ["Today"] });
  assert.deepEqual(searchParameters(today, "2024-02-29"), { target: ["Today"], _today: "2024-02-29" });
  assert.deepEqual(searchParameters(today, "2024-03-01"), { target: ["Today"], _today: "2024-03-01" });
  assert.deepEqual(today, { target: ["Today"] });
  const urgent = toggleValue(today, "target", "Overdue");
  const week = toggleValue(urgent, "target", "Next 7 days");
  assert.deepEqual(week, { target: ["Overdue", "Next 7 days"] });
  assert.deepEqual(toggleValue(week, "target", "Open targets"), open);
  assert.deepEqual(toggleValue(today, "target", "Today"), {});
  const item = { ...record.project, target_date: "2024-02-29" };
  assert.equal(targetTiming(item, "2024-02-28"), undefined);
  assert.equal(targetTiming(item, "2024-02-29"), "Today");
  assert.equal(targetTiming(item, "2024-03-01"), "Overdue");
  assert.equal(targetTiming({ ...item, status: "Completed" }, "2024-03-01"), undefined);
  assert.equal(targetTiming({ ...item, status: "Cancelled" }, "2024-03-01"), undefined);
});

test("field choices expire on a new revision or edit and compare against the confirmed write", () => {
  const original = startDraft("projects", { item: record.project });
  const prior = { ...original.values, next_action: "Committed action", client: "Committed client" };
  const draft = {
    ...original,
    pending: { request: "earlier", values: prior },
    values: { ...prior, next_action: null, name: "My name" },
  };
  const saved = { ...prior, next_action: "Revised action", name: "New shared name", client: "New client" };
  const version = draft.expected + 2;
  const choices = {
    next_action: { revision: version, local: null },
    client: { revision: version, local: prior.client },
  };
  const fields = reviewFields(draft, saved, true);
  assert.deepEqual(
    fields
      .filter((f) => f.overlap)
      .map((f) => f.key)
      .sort(),
    ["name", "next_action"],
  );
  assert.deepEqual(changed(rebase(draft, saved, version, true, true, choices)), [["name", "My name"]]);
  assert.equal(rebase(draft, saved, version + 1, true, true, choices).values.next_action, null);
  const revised = { ...draft, values: { ...draft.values, next_action: "Updated after review" } };
  assert.equal(
    rebase(revised, saved, version, true, true, choices).values.next_action,
    "Updated after review",
  );
  assert.equal(rebase(draft, saved, version, false, true, choices).values.name, saved.name);
});
test("reads the shared schema without date or prompt conversion", () => {
  assert.equal(prompt.project_id, record.project.id);
  assert.equal(record.prompts[0].id, prompt.id);
  assert.equal(record.project.target_date, null);
  assert.ok(work_status.includes(record.project.status));
  assert.ok(work_priority.includes(record.project.priority));
  assert.ok(release_state.includes(record.releases[0].state));
  assert.equal(dateLabel(record.project.project_date), "Feb 29, 2024");
  assert.equal(dateLabel(record.releases[0].planned_date), "Mar 10, 2024");
  assert.equal(today(new Date(2024, 1, 29, 23, 45)), "2024-02-29");
  assert.equal(eventLabel(record.project.created_at, Date.parse(record.project.updated_at)), "34m ago");
  assert.equal(prompt.body, "  Прва верзија — Café\n\n```ts\nconst π = 3.14159;\n```\n");
});
test("release search combines metadata, filters and local days without indexing links", () => {
  const item = {
    ...record.releases[0],
    project_name: record.project.name,
    resolved_url: "https://example.org/hidden",
  };
  const filters = {
    query: "ATLAS  1.2 review preview",
    channel: "github",
    visibility: "Private",
    state: "Ready",
  };
  const day = "2024-03-10";
  const count = (window: ReleaseWindow, date = day, release = item) =>
    queueResults([release], { ...filters, state: "", window }, date).rows.length;
  assert.equal(queueResults([item], { ...filters, window: "All dates" }, day).rows.length, 1);
  assert.equal(count("Today"), 1);
  assert.equal(count("Overdue"), 0);
  assert.equal(count("Overdue", "2024-03-11"), 1);
  assert.equal(count("Next 7 days", "2024-03-04"), 1);
  assert.equal(count("Next 7 days", "2024-03-03"), 0);
  assert.equal(count("Next 7 days", "2024-12-29", { ...item, planned_date: "2025-01-04" }), 1);
  assert.equal(count("Next 7 days", "2024-02-24", { ...item, planned_date: "2024-03-02" }), 0);
  for (const state of ["Live", "Retired"] as const) {
    assert.equal(count("Overdue", "2024-03-11", { ...item, state }), 0);
    assert.equal(count("Next 7 days", day, { ...item, state }), 0);
  }
  const undated = { ...item, state: "Planned" as const, planned_date: null };
  assert.equal(count("Undated", day, undated), 1);
  assert.equal(count("Overdue", day, undated), 0);
  const later = { ...undated, planned_date: "2024-03-11" };
  const result = queueResults([undated, later, item], { ...emptyQueueFilters, window: "Upcoming" }, day);
  assert.deepEqual(result.rows, [item, later, undated]);
  assert.equal(result.counts["Next 7 days"], 2);
  assert.equal(result.counts.Undated, 1);
  assert.equal(queueResults([undated], { ...filters, window: "Undated" }, day).rows.length, 0);
  assert.equal(repositoryLink(item), "Repository link");
  assert.equal(repositoryLink({ ...item, repository_visibility: "Private" }), "Private repository");
  assert.equal(
    repositoryLink({ ...item, url: "https://example.org/release", repository_visibility: "Private" }),
    undefined,
  );
  assert.deepEqual(queueResults([item], { ...emptyQueueFilters, query: "hidden" }).rows, []);
  assert.deepEqual(queueResults([item], { ...emptyQueueFilters, visibility: "Public" }).rows, []);
});
test("handoff is explicit, editable text, independent of exact prompt copy", () => {
  const result = handoff(record, privateDefaults, prompt);
  assert.match(result, /Paper Atlas/);
  assert.match(result, /Write the baseline/);
  assert.doesNotMatch(result, /Прва|example.org|Private finding/);
  const expanded = handoff(record, { notes: true, prompt: true, links: true }, prompt);
  assert.match(expanded, /Private finding/);
  assert.match(expanded, /Прва/);
  assert.match(expanded, /https:\/\/example.org\/code/);
  const privateText =
    "password=unsafe\n/Users/example/source\nhttps://private.invalid?q=hidden\nC:\\Users\\example";
  assert.doesNotMatch(redact(privateText), /unsafe|example|private.invalid|hidden/);
  assert.doesNotMatch(redact(privateText, true), /unsafe|example|hidden/);
});
test("a handoff can only include the selected version from this project", () => {
  const latest = { ...prompt, id: "other", version: 2, body: "Newest text" };
  const detail = { ...record, prompts: [latest, record.prompts[0]] };
  const scope = { ...privateDefaults, prompt: true, promptId: prompt.id };
  assert.equal(selectedPrompt(detail, privateDefaults), undefined);
  assert.equal(selectedPrompt(detail, { ...privateDefaults, prompt: true })?.id, latest.id);
  assert.equal(selectedPrompt(detail, scope)?.id, prompt.id);
  assert.match(handoff(detail, scope, prompt), /Master Prompt · Version 1\n  Прва/);
  for (const wrong of [
    latest,
    { ...prompt, owner_id: "wrong" },
    { ...prompt, project_id: "wrong" },
    { ...prompt, version: 3 },
  ]) {
    assert.doesNotMatch(handoff(detail, scope, wrong), /Master Prompt/);
  }
  assert.doesNotMatch(handoff(detail, { ...scope, promptId: "gone" }, latest), /Master Prompt/);
  assert.doesNotMatch(handoff(detail, { ...scope, prompt: false }, prompt), /Master Prompt/);
});

test("the handoff includes one chosen note unless the full history is explicitly selected", () => {
  const old = { ...record.notes[0], id: "older", body: "Older text" };
  const detail = { ...record, notes: [record.notes[0], old] };
  const scope = { ...privateDefaults, notes: true };
  const latest = handoff(detail, scope);
  assert.match(latest, /Private finding/);
  assert.doesNotMatch(latest, /Older text/);
  const selected = handoff(detail, { ...scope, noteId: old.id });
  assert.match(selected, /Older text/);
  assert.doesNotMatch(selected, /Private finding/);
  assert.match(handoff(detail, { ...scope, noteId: "all" }), /Private finding[\s\S]*Older text/);
  assert.doesNotMatch(handoff(detail, { ...scope, noteId: "missing" }), /## Notes/);
  assert.doesNotMatch(handoff(detail, { ...privateDefaults, noteId: "all" }), /## Notes/);
});
test("shared previews keep Markdown syntax without exposing omitted paths or queries", () => {
  for (const { input, hidden, shared } of fixture("privacy")) {
    assert.equal(redact(input), hidden);
    assert.equal(redact(input, true), shared);
  }
});
test("safe web addresses without implicit credentials", () => {
  for (const url of [
    "file:///Users/private",
    "javascript:alert(1)",
    "data:text/plain,ok",
    "https://u:p@example.org",
    "https://@example.org",
    "https://example.org:",
    "https://example.org/\u0000hidden",
    "//example.com",
    "https:///example.com",
    "http://?a=1",
    "https://a\\b",
  ])
    assert.equal(safeURL(url), undefined);
  assert.equal(releaseURL(record.releases[0], record.repositories), record.repositories[0].url);
});
test("token spelling, calendar order and filter unions", () => {
  assert.deepEqual(unique([" C++ ", "C#", "Next.js", "next.JS", ".NET"]), ["C++", "C#", "Next.js", ".NET"]);
  const filters = toggleValue({ stack: ["Swift"], status: ["Draft"] }, "stack", "C++");
  assert.deepEqual(filters, { stack: ["Swift", "C++"], status: ["Draft"] });
  assert.deepEqual(toggleValue(filters, "status", "Draft"), { stack: ["Swift", "C++"] });
  assert.deepEqual(toggleValue(filters, "stack", "SWIFT"), { stack: ["C++"], status: ["Draft"] });
  const r = record.releases[0];
  assert.deepEqual(
    upcoming([{ ...r, planned_date: null }, r, { ...r, state: "Live" }]).map((i) => i.planned_date),
    ["2024-03-10", null],
  );
});
test("home shows each record once and prioritizes resumable work", () => {
  const project = {
    ...record.project,
    release_count: 0,
    live_count: 0,
    ready_count: 0,
    public_count: 0,
    planned_count: 0,
  };
  const closed = { ...project, status: "Completed" as const, id: "complete" };
  const starred = { ...project, id: "favorite" };
  const other = { ...project, id: "other" };
  const home = homeProjects([closed, project, starred, other], [project, starred]);
  assert.equal(home.featured.id, project.id);
  assert.deepEqual(home.starred, [starred]);
  assert.deepEqual(home.others, [closed, other]);
  assert.deepEqual(homeProjects([project], [project]).others, []);
});
test("calendar labels, local instants and undated releases respect date boundaries", () => {
  assert.equal(plannedLabel("2027-01-01", "2026-12-31"), "Jan 1, 2027");
  assert.equal(plannedLabel("2027-01-01", "2027-01-01"), "Today");
  const local = new Date(2026, 11, 31, 23, 55);
  assert.equal(eventDay(local.toISOString()), "Dec 31, 2026");
  const release = record.releases[0];
  const dates = upcoming([
    { ...release, id: "a", planned_date: null },
    { ...release, id: "b", planned_date: "9999-12-31" },
  ]);
  assert.deepEqual(
    dates.map((r) => r.id),
    ["b", "a"],
  );
});

test("direct route and idempotency envelope", () => {
  assert.equal(parseRoute("/projects/" + record.project.id)?.project, record.project.id);
  assert.equal(parseRoute("/projects/wrong"), null);
  const w = mutation("projects", record.project.id, null, 4, { next_action: "Go" });
  assert.equal(w.p_project_id, null);
  assert.equal(w.p_expected, 4);
  assert.deepEqual(JSON.parse(JSON.stringify(w)), w);
});

test("new searches match all words without changing legacy saved views", () => {
  const fresh = searchFilters("  One   C++ ");
  assert.equal(fresh.words, true);
  const phrase = searchFilters("One Two Three", { query: "One Two", deep: true });
  assert.deepEqual(phrase, { query: "One Two Three", deep: true });
  assert.deepEqual(searchFilters("One", fresh), { query: "One" });
  assert.equal(searchFilters("One Two", { query: "One " }).words, true);
});

test("credential detection checks nested fields without blocking placeholders", () => {
  const testValue = "x".repeat(24);
  for (const prefix of [
    "sk-",
    "sb_secret_",
    "github_pat_",
    "ghp_",
    "sk_live_",
    "apiKey = ",
    "refresh_token=",
    "SECRET_ACCESS_KEY=",
    "Bearer ",
  ]) {
    assert.ok(containsCredential({ tags: ["value", prefix + testValue] }));
    assert.ok(!redact(prefix + testValue, true).includes(testValue));
  }
  assert.ok(containsCredential("postgresql://sample:sample@localhost/test"));
  for (const text of ["Enter the API key", "Bearer token", "api_key=replace_me", "Allowed: ./src"]) {
    assert.equal(containsCredential(text), false);
  }
  for (const path of [
    "../hidden",
    "/dev/hidden/source",
    "/Users/hidden",
    "\\\\server\\hidden",
    "~user/hidden",
  ]) {
    assert.ok(!redact(path, true).includes("hidden"));
  }
});

test("a removed child becomes a separate draft only under the original parent", () => {
  const note = record.notes[0];
  const local = startDraft("notes", { item: note, detail: record, values: { body: "My unsaved edit" } });
  assert.equal(canRecover(local, record), false);
  assert.equal(recoverDraft(local, null), undefined);
  assert.equal(
    recoverDraft(local, { ...record, notes: [], project: { ...record.project, id: crypto.randomUUID() } }),
    undefined,
  );
  const copy = recoverDraft(local, { ...record, notes: [] });
  assert.ok(copy);
  assert.equal(copy.parent, local.parent);
  assert.equal(copy.values.body, "My unsaved edit");
  assert.equal(copy.values.note_date, note.note_date);
  assert.notEqual(copy.id, local.id);
  assert.notEqual(copy.request, local.request);
  assert.equal(copy.expected, 0);
  assert.ok(changed(copy).length);
});

test("an interrupted insert preserves only subsequent edits, including cleared fields", () => {
  const first = startDraft("notes", { detail: record, values: { title: "Remove me", body: "One" } });
  const draft = {
    ...first,
    pending: { request: first.request, values: first.values },
    request: crypto.randomUUID(),
    values: { ...first.values, title: null },
  };
  const server = { ...first.values, body: "A later revision" };
  const next = rebase(draft, server, 2, true);
  assert.equal(next.id, first.id);
  assert.equal(next.expected, 2);
  assert.equal(next.pending, undefined);
  assert.equal(next.values.body, server.body);
  assert.deepEqual(changed(next), [["title", null]]);
});

test("a receipt distinguishes an interrupted update from an unrelated revision", () => {
  const draft = startDraft("projects", { item: record.project });
  draft.pending = {
    request: crypto.randomUUID(),
    values: { ...draft.initial, name: "First save", next_action: "Submitted" },
  };
  assert.equal(hasUnsavedWork(draft), true);
  draft.values.name = "First save";
  const current = { ...draft.initial, name: "Later editor", next_action: "Submitted", tags: ["Other"] };
  const merged = rebase(draft, current, draft.expected + 2, true, true);
  assert.equal(merged.values.name, "Later editor");
  assert.deepEqual(merged.values.tags, ["Other"]);
  assert.deepEqual(changed(merged), [["next_action", draft.initial.next_action]]);
  const unrelated = rebase(draft, current, draft.expected + 1, true, false);
  assert.deepEqual(changed(unrelated), [["name", "First save"]]);
  assert.equal(unrelated.pending, undefined);
});

test("merging a changed link type cannot leave a hidden original flag", () => {
  const link = { ...record.links[0], original: false };
  const draft = startDraft("links", { item: link, detail: record, values: { kind: "Design" } });
  const current = { ...draft.initial, original: true };
  const merged = rebase(draft, current, draft.expected + 1, true);
  assert.equal(merged.values.kind, "Design");
  assert.equal(merged.values.original, false);
});

test("server revisions keep independent fields on merge, reload discards deliberately", () => {
  const draft = startDraft("projects", { item: record.project });
  draft.values.name = "My edit";
  const current = { ...draft.initial, name: "New server value", description: "New server detail" };
  const merged = rebase(draft, current, draft.expected + 1, true);
  assert.equal(merged.expected, draft.expected + 1);
  assert.equal(merged.values.description, "New server detail");
  assert.notEqual(merged.request, draft.request);
  assert.deepEqual(changed(merged), [["name", "My edit"]]);
  const reset = rebase(draft, current, draft.expected + 1, false);
  assert.deepEqual(changed(reset), []);
  assert.equal(reset.values.name, "New server value");
  const capture = startDraft("projects");
  capture.values.name = null;
  assert.deepEqual(changed(capture), []);
});

test("release state stays distinct from visibility and repository settings", () => {
  const summary = {
    ...record.project,
    release_count: 2,
    live_count: 0,
    public_count: 0,
    planned_count: 1,
    ready_count: 1,
  };
  assert.equal(publication(summary), "1 ready");
  assert.equal(publication({ ...summary, live_count: 1 }), "1 live");
  assert.equal(publication({ ...summary, live_count: 2, public_count: 1 }), "2 live · 1 public");
  assert.equal(dateLabel("0098-03-01"), "Mar 1, 98");
});
