import type { Json, Project, Note, ProjectLink, Repository, Release, SavedFilter } from "./database";
import { today, type Kind, type Detail, type Filters, type WorkspaceOptions } from "./domain";

export type Fields = Record<string, Json>;
export type Draft = {
  id: string;
  parent: string | null;
  kind: Kind;
  title: string;
  tab: string;
  expected: number;
  initial: Fields;
  values: Fields;
  request: string;
  pending?: { request: string; values: Fields };
  contextName?: string;
  capture: boolean;
};
export type Editable = Project | Note | ProjectLink | Repository | Release | SavedFilter;
const titles: Record<Kind, string> = {
  projects: "Project",
  notes: "Note",
  links: "Link",
  repositories: "Repository",
  releases: "Release",
  prompt_versions: "Prompt Version",
  saved_filters: "View",
};

export function defaults(kind: Kind): Fields {
  switch (kind) {
    case "projects":
      return {
        name: "",
        project_date: today(),
        status: "Draft",
        priority: "Normal",
        description: null,
        kind: null,
        client: null,
        next_action: null,
        target_date: null,
        favorite: false,
        structure: "None",
        stack: [],
        categories: [],
        tags: [],
        ai_tools: [],
        models: [],
        ides: [],
        platforms: [],
      };
    case "notes":
      return { title: null, body: "", note_date: today() };
    case "links":
      return { label: "", kind: "Conversation", url: "", original: false };
    case "repositories":
      return { label: "", url: "", visibility: "Private", default_branch: null, is_primary: false };
    case "releases":
      return {
        label: "",
        channel: "",
        format: null,
        visibility: "Private",
        state: "Planned",
        planned_date: null,
        actual_date: null,
        url: null,
        version: null,
        repository_id: null,
      };
    case "prompt_versions":
      return { body: "", summary: null, tool: null };
    case "saved_filters":
      return { name: "", filters: {} };
  }
}

export function editable(kind: Kind, item: Editable): Fields {
  const fields = defaults(kind);
  return Object.fromEntries(Object.entries(item).filter(([key]) => Object.hasOwn(fields, key)));
}
export function startDraft(
  kind: Kind,
  {
    item,
    detail,
    tab,
    values,
    filters,
    initialValues,
  }: {
    item?: Editable;
    detail?: Detail;
    tab?: string;
    values?: Fields;
    filters?: Filters;
    initialValues?: Fields;
  } = {},
): Draft {
  const initial = item ? editable(kind, item) : { ...defaults(kind), ...initialValues };
  if (filters) initial.filters = filters;
  const prompt = kind === "prompt_versions";
  const capture = kind === "projects" && !item;
  return {
    id: item?.id ?? crypto.randomUUID(),
    parent: detail?.project.id ?? null,
    contextName: detail?.project.name,
    kind,
    title: capture ? "New Project" : (item ? "Edit " : "New ") + titles[kind],
    tab: tab ?? "Overview",
    expected: prompt ? (detail?.prompts[0]?.version ?? 0) : (item?.revision ?? 0),
    initial,
    values: { ...initial, ...values },
    request: crypto.randomUUID(),
    capture,
  };
}

export function changed(draft: Draft, baseline = draft.initial) {
  return Object.entries(draft.values).filter(([key, value]) => {
    const original = baseline[key];
    if ((original ?? "") === (value ?? "")) return false;
    if (typeof original !== "object" || typeof value !== "object") return true;
    return JSON.stringify(original) !== JSON.stringify(value);
  });
}

export function hasUnsavedWork(draft: Draft) {
  // Returning to the original value may itself be an edit after a lost reply.
  return !!draft.pending || changed(draft).length > 0;
}

// Only a verified deletion permits recovery. A fresh identity avoids both
// replaying a write receipt and reviving an old record's revision sequence.
export function canRecover(draft: Draft, detail?: Detail | null, options?: WorkspaceOptions) {
  const { kind, id, expected, parent } = draft;
  if (!expected || kind === "projects" || kind === "prompt_versions") return false;
  if (kind === "saved_filters") return !!options && !options.saved_filters.some((item) => item.id === id);
  return !!detail && detail.project.id === parent && !detail[kind].some((item) => item.id === id);
}

export function recoverDraft(draft: Draft, detail?: Detail | null, options?: WorkspaceOptions) {
  if (!canRecover(draft, detail, options)) return;
  const values = { ...draft.values };
  if (draft.kind === "links" && detail?.links.some((item) => item.original)) values.original = false;
  if (draft.kind === "repositories" && detail?.repositories.some((item) => item.is_primary))
    values.is_primary = false;
  if (draft.kind === "releases" && !detail?.repositories.some((item) => item.id === values.repository_id))
    values.repository_id = null;
  return startDraft(draft.kind, { detail: draft.parent ? (detail ?? undefined) : undefined, values });
}

export function rebase(
  draft: Draft,
  current: Fields,
  revision: number,
  keep: boolean,
  confirmed = false,
): Draft {
  const isPrompt = draft.kind === "prompt_versions";
  // A matching new ID proves an insert. Updates need a receipt because
  // the new revision could belong entirely to another editor.
  const saved = confirmed || (!isPrompt && draft.expected === 0);
  const baseline = saved ? draft.pending?.values : draft.initial;
  const changes = keep ? Object.fromEntries(changed(draft, baseline)) : {};
  const values = { ...current, ...changes };
  if (draft.kind === "links" && values.kind !== "Conversation") values.original = false;
  return {
    ...draft,
    id: isPrompt && saved ? crypto.randomUUID() : draft.id,
    title: isPrompt ? draft.title : "Edit " + titles[draft.kind],
    capture: false,
    expected: revision,
    initial: isPrompt ? defaults(draft.kind) : current,
    values,
    pending: undefined,
    request: crypto.randomUUID(),
  };
}
