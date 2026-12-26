import {
  work_status,
  work_priority,
  visibility,
  repository_structure,
  release_state,
  type Database,
  type Project,
  type ProjectLink,
  type PromptVersion,
  type Note,
  type Repository,
  type Release,
  type SavedFilter,
  type Json,
} from "./database";

export const pages = {
  home: "Home",
  projects: "Projects",
  favorites: "Favorites",
  queue: "Publishing Queue",
  archive: "Archive",
  settings: "Settings",
};
export type Section = keyof typeof pages;
export type Route = { section: Section; project?: string; release?: string };
export function parseRoute(path: string): Route | null {
  if (path === "/") return { section: "home" };
  const parts = path.replace(/\/$/, "").slice(1).split("/");
  if (
    parts.length === 2 &&
    parts[0] === "projects" &&
    /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(parts[1])
  )
    return { section: "projects", project: parts[1].toLowerCase() };
  if (parts.length === 1 && Object.hasOwn(pages, parts[0])) return { section: parts[0] as Section };
  return null;
}
export const pathFor = ({ section, project }: Route) =>
  project ? "/projects/" + project : section === "home" ? "/" : "/" + section;
export const dimensions = {
  status: "Status",
  kind: "Kind",
  priority: "Priority",
  target: "Target Date",
  client: "Client or Collection",
  categories: "Categories",
  tags: "Tags",
  ai_tools: "AI Tools",
  models: "Models",
  ides: "IDEs",
  stack: "Stack",
  platforms: "Platforms",
  structure: "Repository Structure",
  repository_visibility: "Repository Visibility",
  publication: "Publication",
  channel: "Channel",
  state: "Release State",
  visibility: "Release Visibility",
};
export type Dimension = keyof typeof dimensions;
export type Filters = Partial<Record<Dimension, string[]>> & {
  query?: string;
  words?: boolean;
  deep?: boolean;
  favorite?: boolean;
  archived?: boolean;
};
export function multipleWords(query = "") {
  return /\S\s+\S/.test(query);
}
// Older saved views omit "words" and must keep exact phrase matching. Only
// entering a second term in a fresh query opts into cross-field search.
export function searchFilters(query: string, filters: Filters = {}): Filters {
  const next = { ...filters, query };
  if (!multipleWords(query)) delete next.words;
  else if (!multipleWords(filters.query)) next.words = true;
  return next;
}

// A web view can contain explicit false flags and an empty search while a
// native view omits them. The order of choices within a dimension is immaterial.
export function sameFilters(left: Filters, right: Filters) {
  const signature = (filters: Filters) =>
    JSON.stringify(
      Object.keys(filters)
        .sort()
        .flatMap((key) => {
          const value = filters[key as keyof Filters];
          if (!value || (Array.isArray(value) && !value.length)) return [];
          return [[key, Array.isArray(value) ? [...value].sort() : value]];
        }),
    );
  return signature(left) === signature(right);
}

export function filterSummary(filters: Filters) {
  const area = filters.archived
    ? filters.favorite
      ? "Archived Favorites"
      : "Archive"
    : filters.favorite
      ? "Favorites"
      : "Projects";
  const lines = [area];
  if (filters.query) {
    const label = multipleWords(filters.query) && !filters.words ? "Exact Phrase" : "Search";
    lines.push(label + " · “" + filters.query + "”");
  }
  if (filters.deep) lines.push("Search Notes & Prompts");
  for (const key of Object.keys(dimensions) as Dimension[]) {
    const values = filters[key];
    if (values?.length) lines.push(dimensions[key] + " · " + values.join(", "));
  }
  return lines;
}

export type WorkspaceOptions = {
  choices: Partial<Record<Dimension | "format", string[]>>;
  saved_filters: SavedFilter[];
  active: number;
  favorites: number;
  archived: number;
};
const defaults: Partial<Record<Dimension, readonly string[]>> = {
  status: work_status,
  priority: work_priority,
  target: ["Open targets", "Overdue", "Today", "Next 7 days", "No target"],
  structure: repository_structure,
  visibility,
  repository_visibility: visibility,
  state: release_state,
  publication: ["Live", "Public", "No Live Releases", "No Releases"],
  kind: [
    "Software",
    "Research",
    "Knowledge Base",
    "Book",
    "Video",
    "Social Media",
    "Publishing System",
    "Other",
  ],
  channel: [
    "GitHub",
    "Vercel",
    "App Store",
    "Amazon KDP",
    "YouTube",
    "LinkedIn",
    "Instagram",
    "TikTok",
    "X",
    "Bluesky",
  ],
  ai_tools: ["Codex CLI", "Claude Code", "ChatGPT", "Claude"],
  ides: ["VS Code", "Xcode", "Cursor", "Zed"],
  platforms: ["Web", "macOS", "iOS", "iPadOS", "Windows", "Linux", "Android"],
};
export function unique(values: readonly string[]) {
  const seen = new Set<string>();
  return values
    .map((value) => value.trim())
    .filter((value) => {
      const key = value.toLowerCase();
      if (!key || seen.has(key)) return false;
      seen.add(key);
      return true;
    });
}
export function suggestions(options: WorkspaceOptions | undefined, key: Dimension | "format") {
  return unique([
    ...(options?.choices[key] ?? []),
    ...(key === "format"
      ? ["Kindle", "Paperback", "Hardcover", "Production", "Preview"]
      : (defaults[key] ?? [])),
  ]);
}
export function toggleValue(filters: Filters, key: Dimension, value: string): Filters {
  const values = filters[key] ?? [];
  const remaining = values.filter((v) => v.toLowerCase() !== value.toLowerCase());
  const adding = remaining.length === values.length;
  // Narrowing "Open targets" to "Today" should immediately change the results.
  // Leave disjoint windows available for combinations like Overdue + Today.
  const next = adding
    ? [
        ...remaining.filter((other) => {
          if (key !== "target" || value === "No target" || other === "No target") return true;
          return (
            value !== "Open targets" &&
            other !== "Open targets" &&
            (value === "Overdue" || other === "Overdue")
          );
        }),
        value,
      ]
    : remaining;
  const result = { ...filters };
  if (next.length) result[key] = next;
  else delete result[key];
  return result;
}

// Relative dates belong only to the request and its cache key, never a saved view.
export function hasRelativeTarget(filters: Filters) {
  return filters.target?.some((value) => ["Today", "Overdue", "Next 7 days"].includes(value)) ?? false;
}
export function searchParameters(filters: Filters, day = today()) {
  return hasRelativeTarget(filters) ? { ...filters, _today: day } : filters;
}

export function targetTiming(project: Pick<Project, "target_date" | "status">, day = today()) {
  if (!project.target_date || ["Completed", "Cancelled"].includes(project.status)) return;
  if (project.target_date < day) return "Overdue";
  if (project.target_date === day) return "Today";
}

export type Summary = Project & {
  release_count: number;
  live_count: number;
  public_count: number;
  ready_count: number;
  planned_count: number;
};
export type Page = { total: number; items: Summary[] };
// Home gives a project one position, even when it is both recent and starred.
export function homeProjects(recent: Summary[], favorites: Summary[]) {
  const featured = recent.find((p) => ["In Progress", "Draft", "Planned"].includes(p.status)) ?? recent[0];
  const starred = favorites.filter((p) => p.id !== featured?.id);
  const shown = new Set([featured?.id, ...starred.map((p) => p.id)]);
  return { featured, starred, others: recent.filter((p) => !shown.has(p.id)) };
}
export type Detail = {
  project: Project;
  notes: Note[];
  prompts: Omit<PromptVersion, "body">[];
  links: ProjectLink[];
  repositories: Repository[];
  releases: Release[];
};
type HistoryEntry = Note | Detail["prompts"][number];

// Only the note text and prompt metadata already in the selected project may
// participate. A previously viewed prompt must be just as private as a new one.
export function historyRows<T extends HistoryEntry>(items: T[], query: string): T[] {
  let input = query.normalize().trim().toLowerCase();
  if (!input || !items.length) return items;
  if ("version" in items[0]) input = input.replace(/\bversion\s+([0-9]+)\b/g, "v$1");
  const terms = input.split(/\s+/);
  return items.filter((item, index) => {
    if ("note_date" in item) {
      const text = [item.title, item.body, item.note_date, dateLabel(item.note_date)]
        .join(" ")
        .normalize()
        .toLowerCase();
      return terms.every((term) => text.includes(term));
    }
    const day = today(new Date(item.created_at));
    const text = [item.summary, item.tool, "version", index === 0 ? "current" : "", day, dateLabel(day)]
      .join(" ")
      .normalize()
      .toLowerCase();
    return terms.every((term) =>
      /^v[0-9]+$/.test(term) ? term === "v" + item.version : text.includes(term),
    );
  });
}

export type QueueItem = Release & {
  project_name: string;
  resolved_url: string | null;
  repository_visibility?: Repository["visibility"] | null;
};
export function repositoryLink(item: QueueItem) {
  if (item.url || !item.repository_id || !item.resolved_url) return;
  return item.repository_visibility ? item.repository_visibility + " repository" : "Repository link";
}

export const scheduleFilters = [
  "All dates",
  "Upcoming",
  "Overdue",
  "Today",
  "Next 7 days",
  "Undated",
] as const;
export type ReleaseWindow = (typeof scheduleFilters)[number];
export type QueueFilters = {
  query: string;
  channel: string;
  visibility: string;
  state: string;
  window: ReleaseWindow;
};
export const emptyQueueFilters: QueueFilters = {
  query: "",
  channel: "",
  visibility: "",
  state: "",
  window: "All dates",
};

export function matchesRelease(r: QueueItem, terms: string[], includeProject = true) {
  if (!terms.length) return true;
  const text = [
    includeProject ? r.project_name : "",
    r.label,
    r.channel,
    r.format,
    r.version,
    r.state,
    r.visibility,
  ]
    .join(" ")
    .normalize()
    .toLowerCase();
  return terms.every((term) => text.includes(term));
}

export function queueResults(items: QueueItem[], filters: QueueFilters, day = today()) {
  const channel = filters.channel.toLowerCase();
  const terms = filters.query.normalize().toLowerCase().split(/\s+/).filter(Boolean);
  // Calendar arithmetic is independent of offset changes at DST boundaries.
  const nextWeek = new Date(day + "T00:00:00Z");
  nextWeek.setUTCDate(nextWeek.getUTCDate() + 7);
  const end = nextWeek.toISOString().slice(0, 10);
  const counts: Record<ReleaseWindow, number> = {
    "All dates": 0,
    Upcoming: 0,
    Overdue: 0,
    Today: 0,
    "Next 7 days": 0,
    Undated: 0,
  };
  const rows = items.filter((r) => {
    if (channel && r.channel.toLowerCase() !== channel) return false;
    if (filters.visibility && r.visibility !== filters.visibility) return false;
    if (filters.state && filters.state !== r.state) return false;
    if (!matchesRelease(r, terms)) return false;
    const matches: ReleaseWindow[] = ["All dates"];
    if (isUpcoming(r)) {
      matches.push("Upcoming");
      const date = r.planned_date;
      if (!date) matches.push("Undated");
      else if (date < day) matches.push("Overdue");
      else {
        if (date === day) matches.push("Today");
        if (date < end) matches.push("Next 7 days");
      }
    }
    // Count every alternative against the same search and state filters.
    for (const window of matches) counts[window]++;
    return matches.includes(filters.window);
  });
  return { rows: filters.window === "All dates" ? rows : upcoming(rows), counts };
}
export type Kind = keyof Database["public"]["Views"];
export type Write = Database["public"]["Functions"]["write_record"]["Args"];
export function mutation(
  kind: Kind,
  id: string,
  parent: string | null,
  expected: number,
  values: Json,
  remove = false,
): Write {
  return {
    p_kind: kind,
    p_id: id,
    p_project_id: parent,
    p_expected: expected,
    p_values: values,
    p_delete: remove,
    p_request_id: crypto.randomUUID(),
  };
}

export function today(date = new Date()) {
  return [
    String(date.getFullYear()).padStart(4, "0"),
    String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0"),
  ].join("-");
}
const fullDay = new Intl.DateTimeFormat("en", {
  month: "short",
  day: "numeric",
  year: "numeric",
  timeZone: "UTC",
});
const shortDay = new Intl.DateTimeFormat("en", { month: "short", day: "numeric", timeZone: "UTC" });
export function dateLabel(date: string | null, year = true) {
  if (!date) return "Undated";
  const calendarDay = new Date(date.slice(0, 10) + "T00:00:00Z");
  if (!Number.isFinite(calendarDay.getTime())) return "Undated";
  return (year ? fullDay : shortDay).format(calendarDay);
}
// Events are instants. Only SQL dates should bypass local time zone conversion.
export function eventDay(timestamp: string) {
  return dateLabel(today(new Date(timestamp)));
}
export function plannedLabel(date: string | null, day = today()) {
  if (!date) return "Undated";
  if (date === day) return "Today";
  return dateLabel(date, date.slice(0, 4) !== day.slice(0, 4));
}
export function eventLabel(timestamp: string, now = Date.now()) {
  const date = new Date(timestamp);
  const minutes = Math.max(0, Math.floor((now - date.getTime()) / 60000));
  if (minutes < 1) return "Just now";
  if (minutes < 60) return minutes + "m ago";
  if (minutes < 1440) return Math.floor(minutes / 60) + "h ago";
  if (minutes < 10080) return Math.floor(minutes / 1440) + "d ago";
  return dateLabel(today(date), date.getFullYear() !== new Date(now).getFullYear());
}
// Catch accidental pastes before they travel over the network. The database
// independently enforces the same rule for direct Data API calls.
const credential =
  /(?:\b(?:sb_secret_|sk-|sk_live_|rk_live_|gh[pousr]_|github_pat_|npm_|xox[baprs]-|AIza)[a-z0-9_-]{16,}|\bAKIA[A-Z0-9]{16}\b|\bbearer\s+[a-z0-9._~+\/=-]{16,}|\beyJ[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}\.[a-z0-9_-]{8,}|-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----|(?:api[_-]?key|(?:auth|id|access|refresh)[_-]?token|client[_-]?secret|secret[_-]?access[_-]?key|password|passwd)["']?\s*[:=]\s*["']?[a-z0-9_+.\/=-]{20,}|\b[a-z][a-z0-9+.-]{0,31}:\/\/[^\s\/?#@]*:[^\s\/?#@]+@)/i;
export function containsCredential(value: Json): boolean {
  if (typeof value === "string") return credential.test(value);
  return (
    !!value &&
    typeof value === "object" &&
    Object.values(value).some((v) => v !== undefined && containsCredential(v))
  );
}

export function safeURL(value?: string | null): string | undefined {
  if (
    !value ||
    !/^https?:\/\/(?:[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?|\[[a-f0-9:]+\])(?::[0-9]{1,5})?(?:[\/?#]|$)/i.test(
      value,
    ) ||
    /[\s\\\p{Cc}]/u.test(value)
  )
    return;
  try {
    const url = new URL(value);
    if (!url.hostname || url.username || url.password || url.port === "0") return;
    return url.href;
  } catch {
    return;
  }
}
export function releaseURL(item: Release, repos: Repository[]) {
  return safeURL(item.url ?? repos.find((r) => r.id === item.repository_id)?.url);
}
export const isUpcoming = (r: Release) => r.state === "Ready" || r.state === "Planned";
export const upcoming = <T extends Release>(items: T[]) =>
  items
    .filter(isUpcoming)
    .sort(
      (a, b) =>
        Number(!a.planned_date) - Number(!b.planned_date) ||
        (a.planned_date ?? "").localeCompare(b.planned_date ?? "") ||
        a.id.localeCompare(b.id),
    );

export function publication(p: Summary) {
  if (p.live_count)
    return p.live_count + " live" + (p.public_count ? " · " + p.public_count + " public" : "");
  if (p.ready_count) return p.ready_count + " ready";
  if (p.planned_count) return p.planned_count + " planned";
  return p.release_count ? "Retired" : "No releases";
}

export type Scope = { notes: boolean; prompt: boolean; links: boolean; noteId?: string; promptId?: string };
export const privateDefaults: Scope = { notes: false, prompt: false, links: false };
// Default fields can themselves contain pasted links or local paths. Suppress
// them and common credential forms even when the surrounding section is selected.
// Work on the entire URL first, including parentheses in Markdown targets.
// Leave outer punctuation in place. Only explicit web links may be shared.
function previewLink(raw: string, links: boolean) {
  const punctuation = raw.match(/[.,;!]+$/)?.[0] ?? "";
  let value = raw.slice(0, raw.length - punctuation.length);
  let suffix = punctuation;
  let excess = (value.match(/\)/g)?.length ?? 0) - (value.match(/\(/g)?.length ?? 0);
  while (excess-- > 0 && value.endsWith(")")) {
    value = value.slice(0, -1);
    suffix = ")" + suffix;
  }
  if (!links || !safeURL(value) || containsCredential(value)) return "[link omitted]" + suffix;
  const address = value.split(/[?#]/, 1)[0];
  const nested = /(?:[a-z][a-z0-9+.-]{0,31}:\/\/|mailto:|@|%40)/i.test(
    address.slice(address.indexOf("://") + 3),
  );
  return (nested || credentialLine.test(address) ? "[link omitted]" : address) + suffix;
}

// Classify a complete link, a local path or a credential at the first match.
// Reprocessing a sanitized link as plain text would truncate /home/ and
// /users/ routes. A secret assignment takes priority over a URL in its value.
const privateLink =
  /(?:https?:\/\/|\b(?!file:)[a-z][a-z0-9+.-]{0,31}:\/\/|(?<![\w:\/])\/\/|\b(?:mailto:|www\.|(?:git|hg)@)|(?<![\p{L}\p{N}\p{M}._%+'-])[\p{L}\p{N}\p{M}._%+'-]{1,128}@[\p{L}\p{N}\p{M}-]{1,63}(?:\.[\p{L}\p{N}\p{M}-]{1,63})+|(?<![\w.-])(?:[a-z0-9-]{1,63}\.){1,16}(?:[a-z]{2,63}(?=[\/?#]|:[0-9])|(?:com|org|net|edu|gov|io|dev|test|invalid|internal|local)\b))[^\s<>]*/iu;
const devicePath =
  /(?:\bfile:\/|(?:~[\w.-]*|\.\.?|\/Users|\/Volumes|\/home|\/private|\/tmp|\/var|\/opt|\/etc|\/usr|\/Library|\/Applications|\/mnt|\/srv)\/|\b[A-Za-z]:[\\/]|\\\\[^\s\\]+\\|(?<![\w:\/])\/(?!\/)[^\s\/]+\/)[^\r\n]*/i;
const credentialLine =
  /(?:(?:\b|_)(?:password|passwd|secret|token|api[_-]?key|authorization|access[_-]?key|(?:auth|id|access|refresh)[_-]?token|client[_-]?secret|secret[_-]?access[_-]?key)["']?\s*[:=]\s*|\bbearer\s+|\b(?:sb_secret_|sk-|sk_live_|rk_live_|gh[pousr]_|github_pat_|npm_|xox[baprs]-|AKIA[A-Z0-9]{16}|AIza[a-z0-9_-]{16,}|eyJ[A-Za-z0-9_-]+\.))[^\r\n]*/i;
const sensitiveText = new RegExp(
  "(" + privateLink.source + ")|(" + devicePath.source + ")|" + credentialLine.source,
  "giu",
);

export function redact(text: string, links = false) {
  return text
    .replace(
      /-----BEGIN (?:[A-Z0-9]+ )?PRIVATE KEY-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )?PRIVATE KEY-----|$)/gi,
      "[credential removed]",
    )
    .replace(sensitiveText, (value, link, path) => {
      if (link) return previewLink(value, links);
      return path ? "[local path removed]" : "[credential removed]";
    });
}
export function selectedPrompt(detail: Detail, scope: Scope) {
  if (!scope.prompt) return;
  return scope.promptId === undefined
    ? detail.prompts[0]
    : detail.prompts.find((p) => p.id === scope.promptId);
}

// A prompt body is usable only for the immutable version we requested.
export function samePrompt(
  expected: Detail["prompts"][number],
  value?: PromptVersion,
): value is PromptVersion {
  return (
    !!value &&
    value.id === expected.id &&
    value.version === expected.version &&
    value.project_id === expected.project_id &&
    value.owner_id === expected.owner_id &&
    typeof value.body === "string"
  );
}

export function matchesPrompt(detail: Detail, scope: Scope, value?: PromptVersion): value is PromptVersion {
  const selected = selectedPrompt(detail, scope);
  return (
    !!selected &&
    samePrompt(selected, value) &&
    value.project_id === detail.project.id &&
    value.owner_id === detail.project.owner_id
  );
}

export function handoff(detail: Detail, scope: Scope = privateDefaults, prompt?: PromptVersion) {
  const p = detail.project;
  const sections = [
    "# " + p.name,
    p.description,
    "Status · " + p.status,
    p.stack.length ? "Stack · " + p.stack.join(", ") : "",
    p.next_action ? "## Next Action\n" + p.next_action : "",
  ];
  if (scope.notes) {
    const notes =
      scope.noteId === "all"
        ? detail.notes
        : detail.notes.filter((n) => n.id === (scope.noteId ?? detail.notes[0]?.id));
    if (notes.length)
      sections.push(
        "## Notes\n" +
          notes.map((n) => [n.note_date, n.title, n.body].filter(Boolean).join("\n")).join("\n\n"),
      );
  }
  if (matchesPrompt(detail, scope, prompt)) {
    const version = detail.prompts.length > 1 ? " · Version " + prompt.version : "";
    sections.push("## Master Prompt" + version + "\n" + prompt.body);
  }
  if (scope.links) {
    const links = [...detail.links, ...detail.repositories, ...detail.releases].filter((l) =>
      safeURL(l.url),
    );
    if (links.length)
      sections.push("## Links\n" + links.map((l) => "- " + l.label + " · " + l.url).join("\n"));
  }
  return redact(sections.filter(Boolean).join("\n\n"), scope.links);
}
