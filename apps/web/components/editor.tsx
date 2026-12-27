"use client";
import { useLayoutEffect, useRef, useState, type FormEvent } from "react";
import dynamic from "next/dynamic";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Minimize2, Save } from "lucide-react";
import {
  link_kind,
  release_state,
  repository_structure,
  visibility,
  work_priority,
  work_status,
  type Json,
} from "@/lib/database";
import {
  type WorkspaceOptions,
  type Dimension,
  type Filters,
  filterSummary,
  type Write,
  containsCredential,
  safeURL,
  suggestions,
} from "@/lib/domain";
import {
  canRecover,
  reviewFields,
  prefersSaved,
  type MergeChoices,
  changed,
  editable,
  hasUnsavedWork,
  rebase,
  recoverDraft,
  type Draft,
  type Fields,
  type Editable,
} from "@/lib/edit";
import { api, explain, DataError, usePrompt } from "@/lib/client";
import { Busy, Choice, ConfirmDialog, Modal, Notice, TokenInput } from "./ui";

const Markdown = dynamic(() => import("./markdown"), { loading: () => <p>Opening preview…</p> });

type EditorProps = {
  draft: Draft;
  options?: WorkspaceOptions;
  update: (next: Draft) => void;
  close: (keep: boolean) => void;
  commit: (write: Write) => Promise<void>;
};

function fieldLabel(key: string) {
  return (
    (
      { ides: "IDEs", url: "URL", ai_tools: "AI Tools", repository_id: "Linked Repository" } as Record<
        string,
        string
      >
    )[key] ??
    key
      .split("_")
      .map((word) => word[0].toUpperCase() + word.slice(1))
      .join(" ")
  );
}

function fieldText(value: Json, key: string) {
  if (key === "filters" && value && typeof value === "object")
    return filterSummary(value as Filters).join("\n");
  if (Array.isArray(value)) return value.join(", ") || "None";
  if (typeof value === "object" && value) return JSON.stringify(value);
  if (typeof value === "boolean") return value ? "Yes" : "No";
  return value || "Empty";
}

export function Editor({ draft, options, update, close, commit }: EditorProps) {
  const cache = useQueryClient();
  const { kind, id, values, expected, parent, capture } = draft;
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [leaving, setLeaving] = useState(false);
  const [reload, setReload] = useState(false);
  const [preview, setPreview] = useState(false);
  const body = useRef<HTMLDivElement>(null);
  const resume = useRef<HTMLButtonElement>(null);
  const previousControl = useRef<HTMLElement>(null);
  const conflictTitle = useRef<HTMLHeadingElement>(null);
  const repositoryChoice = useRef<HTMLSelectElement>(null);
  useLayoutEffect(() => {
    if (leaving) resume.current?.focus();
    else if (previousControl.current?.isConnected) previousControl.current.focus();
    if (!leaving) previousControl.current = null;
  }, [leaving]);
  const [choices, setChoices] = useState<MergeChoices>({});
  const [race, setRace] = useState(false);
  const [reviewVersion, setReviewVersion] = useState<string>();
  const modified = changed(draft);
  const unsaved = hasUnsavedWork(draft);
  const isPrompt = kind === "prompt_versions";
  const detailId = parent ?? (kind === "projects" && (!capture || draft.pending) ? id : undefined);
  const detail = useQuery({
    queryKey: ["detail", detailId],
    queryFn: () => api.detail(detailId!),
    enabled: !!detailId,
  });
  const record = detail.data;
  const latest = record?.prompts[0];
  const item: Editable | undefined =
    kind === "projects"
      ? record?.project
      : kind === "saved_filters"
        ? options?.saved_filters.find((i) => i.id === id)
        : !isPrompt
          ? record?.[kind].find((i) => i.id === id)
          : undefined;
  const actual = isPrompt ? (latest?.version ?? 0) : item?.revision;
  // A refresh can see a committed write whose HTTP response never arrived.
  // Only the identical request is safe to replay against its database receipt.
  const replay = !race && draft.pending?.request === draft.request;
  const repositoryId = kind === "releases" ? String(values.repository_id ?? "") : "";
  const repository = repositoryId
    ? record?.repositories.find((repo) => repo.id === repositoryId)
    : undefined;
  const unresolvedRepository = !!repositoryId && !repository;
  const missingRepository = unresolvedRepository && !replay && detail.isSuccess;
  const promptAlreadySaved = isPrompt && !!record?.prompts.some((p) => p.id === id);
  const stale =
    race ||
    (isPrompt
      ? !!record && actual !== expected
      : (expected > 0 || actual !== undefined) &&
        (kind === "saved_filters" ? !!options : detail.isSuccess) &&
        actual !== expected);
  const cannotSubmit =
    busy ||
    (!replay && (stale || unresolvedRepository || (!!draft.pending && !!detailId && !detail.isSuccess))) ||
    (!isPrompt && expected > 0 && !modified.length);
  const removed =
    stale && !replay && !detail.isFetching && !detail.isError && canRecover(draft, record, options);
  // When the response and the background read both fail, retrying the
  // identical request is safe. Editing changes the request ID and requires
  // a successful refresh before the next write.
  const uncertainSave = replay && (stale || detail.isError);
  const showError = !!error && !stale && !missingRepository && !uncertainSave;
  const reviewLabel = replay
    ? undefined
    : stale
      ? removed
        ? "Review Removal"
        : "Review Changes"
      : unresolvedRepository && !detail.isPending
        ? "Review Link"
        : undefined;
  const [visibleIssue, setVisibleIssue] = useState<string>();
  const reviewAction = visibleIssue === reviewLabel ? undefined : reviewLabel;
  useLayoutEffect(() => {
    const target = stale ? conflictTitle.current : repositoryChoice.current;
    if (!reviewLabel || !target || leaving) return;
    const observer = new IntersectionObserver(
      ([entry]) => {
        setVisibleIssue(entry.intersectionRatio >= 0.95 ? reviewLabel : undefined);
      },
      { root: body.current, threshold: 0.95 },
    );
    observer.observe(target);
    return () => observer.disconnect();
  }, [reviewLabel, stale, leaving]);
  const checkReceipt =
    !isPrompt && !!draft.pending && !replay && expected > 0 && actual !== undefined && actual !== expected;
  const receipt = useQuery({
    queryKey: ["write-confirmed", draft.pending?.request, id],
    enabled: checkReceipt,
    queryFn: () => api.writeConfirmed(draft.pending!.request, id),
    gcTime: 0,
    staleTime: "static",
  });
  const checking = checkReceipt && receipt.data === undefined;
  const knownPrompt = isPrompt && latest?.id === id ? draft.pending?.values : undefined;
  const review = !!latest && reviewVersion === latest.id;
  const prompt = usePrompt(
    isPrompt && stale && review && actual !== expected && !replay ? latest : undefined,
  );
  const current: Fields | undefined = isPrompt
    ? (knownPrompt ??
      (review && prompt.data
        ? { body: prompt.data.body, summary: prompt.data.summary, tool: prompt.data.tool }
        : undefined))
    : item
      ? editable(kind, item)
      : undefined;
  const confirmed =
    promptAlreadySaved ||
    receipt.data === true ||
    (!isPrompt && expected === 0 && !!draft.pending && !!item);
  const differences = current && stale && !replay ? reviewFields(draft, current, confirmed) : [];
  const overlaps = differences.filter((field) => field.overlap).length;
  function set(key: string, value: Json) {
    const patch: Fields = { [key]: value };
    if (kind === "links" && key === "kind" && value !== "Conversation") patch.original = false;
    update({ ...draft, values: { ...values, ...patch }, request: crypto.randomUUID() });
    setError("");
  }
  function merge(keep: boolean, approved = false) {
    if (!actual || !current || actual === expected || checking) return;
    if (!keep && unsaved && !approved) {
      setReload(true);
      return;
    }
    setPreview(false);
    setReload(false);
    update(rebase(draft, current, actual, keep, confirmed, choices));
    setChoices({});
    setReviewVersion(undefined);
    setError("");
    setRace(false);
  }
  function reviewIssue() {
    // Background refreshes can discover a conflict outside the visible part
    // of the editor. Keep typing uninterrupted until the user asks to review.
    if (busy) return;
    const target = stale ? conflictTitle.current : repositoryChoice.current;
    target?.focus({ preventScroll: true });
    target?.scrollIntoView({ block: "start" });
  }
  async function submit(event: FormEvent) {
    event.preventDefault();
    if (reviewLabel) return reviewIssue();
    if (cannotSubmit) return;
    if (kind === "projects" && (!values.project_date || !String(values.name ?? "").trim())) {
      update({ ...draft, tab: "Overview" });
      setError(
        !values.project_date
          ? "Choose a project date."
          : "Required text can’t be blank. Enter a project name.",
      );
      return;
    }
    for (const key of ["name", "label", "body", "channel"]) {
      if (key in values && !String(values[key] ?? "").trim()) {
        setError("Required text can’t be blank.");
        return;
      }
    }
    if (values.url && !safeURL(String(values.url))) {
      setError("Use a complete http or https address without credentials.");
      return;
    }
    const payload = capture
      ? { name: values.name, project_date: values.project_date }
      : expected > 0 && !isPrompt
        ? Object.fromEntries(modified)
        : values;
    // Match the write trigger. An unrelated legacy value must never be resent
    // or prevent a conditional edit to a different field.
    if (containsCredential(payload)) {
      setError("This looks like an API key or credential. Remove it before saving.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      await commit({
        p_kind: kind,
        p_id: id,
        p_project_id: parent,
        p_expected: expected,
        p_values: payload,
        p_request_id: draft.request,
        p_delete: false,
      });
    } catch (e) {
      if (e instanceof DataError && (e.code === "PT409" || (e.code === "23505" && draft.pending))) {
        setRace(e.code === "PT409");
        if (detailId) void detail.refetch();
        if (kind === "saved_filters") void cache.invalidateQueries({ queryKey: ["options"] });
      } else if (e instanceof DataError && e.code === "23503" && repositoryId) {
        void detail.refetch();
        if (replay) update({ ...draft, pending: undefined });
        setError("The linked repository is unavailable. Check your selection.");
        setBusy(false);
        return;
      } else if (!(e instanceof DataError) || !e.code) {
        update({ ...draft, pending: { request: draft.request, values: draft.values } });
        // Recheck creates too. If the user keeps editing after an interrupted
        // response we can switch from insert to an explicit, conditional edit.
        if (detailId) void detail.refetch();
        if (kind === "saved_filters") void cache.invalidateQueries({ queryKey: ["options"] });
      }
      setError(explain(e));
      setBusy(false);
    }
  }
  const str = (key: string) => String(values[key] ?? "");
  function text(
    key: string,
    label: string,
    config: { required?: boolean; first?: boolean; type?: string; placeholder?: string } = {},
  ) {
    return (
      <label>
        {label}
        <input
          type={config.type ?? "text"}
          min={config.type === "date" ? "0001-01-01" : undefined}
          max={config.type === "date" ? "9999-12-31" : undefined}
          value={str(key)}
          data-first={config.first || undefined}
          onChange={(e) => set(key, e.target.value || null)}
          required={config.required}
          placeholder={config.placeholder}
          autoComplete="off"
        />
      </label>
    );
  }
  function area(key: string, label: string, rows: number, required = false) {
    return (
      <label>
        {label}
        <textarea
          value={str(key)}
          rows={rows}
          required={required}
          spellCheck={key !== "body" || !isPrompt}
          className={key === "body" ? "code" : ""}
          data-first={required || undefined}
          onChange={(e) => set(key, e.target.value || null)}
        />
      </label>
    );
  }
  function select(key: string, label: string, choices: readonly string[]) {
    return (
      <label>
        {label}
        <select value={str(key)} onChange={(e) => set(key, e.target.value)}>
          {choices.map((v) => (
            <option key={v}>{v}</option>
          ))}
        </select>
      </label>
    );
  }
  function choice(key: Dimension | "format", label: string, required = false) {
    return (
      <Choice
        label={label}
        required={required}
        choices={suggestions(options, key)}
        value={str(key)}
        change={(value) => set(key, value || null)}
      />
    );
  }
  function check(key: string, label: string) {
    return (
      <label className="checkbox">
        <input type="checkbox" checked={!!values[key]} onChange={(e) => set(key, e.target.checked)} />
        {label}
      </label>
    );
  }
  function tokens(key: Dimension, label: string) {
    return (
      <TokenInput
        label={label}
        choices={suggestions(options, key)}
        values={values[key] as string[]}
        change={(v) => set(key, v)}
      />
    );
  }
  function requestClose() {
    if (!busy) {
      if (leaving) setLeaving(false);
      else if (unsaved) setLeaving(true);
      else close(false);
    }
  }
  const name = text("name", kind === "saved_filters" ? "View Name" : "Project Name", {
    required: true,
    first: true,
    placeholder: kind === "projects" ? "What are you working on?" : "Active Research",
  });
  const label = text("label", "Label", { first: true, required: true });
  const date = text("project_date", "Project Date", { type: "date", required: true });
  return (
    <Modal
      title={leaving ? "Keep Your Draft?" : draft.title}
      close={requestClose}
      compact={capture || leaving || kind === "saved_filters"}
      className={!leaving && (kind === "notes" || isPrompt) ? "writing-sheet" : ""}
      subtitle={
        leaving
          ? "This draft hasn’t been saved to your workspace."
          : capture
            ? "Only a name is required. You can add the rest later."
            : (record?.project.name ?? draft.contextName)
      }
    >
      {leaving && (
        <footer>
          <button ref={resume} onClick={() => setLeaving(false)}>
            Continue Editing
          </button>
          <button className="danger" onClick={() => close(false)}>
            Discard
          </button>
          <button className="primary" onClick={() => close(true)}>
            Keep Draft
          </button>
        </footer>
      )}
      <form
        hidden={leaving}
        onSubmit={submit}
        onKeyDown={(event) => {
          if (
            (event.ctrlKey || event.metaKey) &&
            event.key === "Enter" &&
            !event.nativeEvent.isComposing &&
            !event.repeat &&
            !event.altKey &&
            !event.shiftKey &&
            !reload
          ) {
            event.preventDefault();
            if (reviewLabel) reviewIssue();
            else event.currentTarget.requestSubmit();
          }
        }}
      >
        <div
          className="modal-body"
          ref={body}
          onFocusCapture={(event) => {
            previousControl.current = event.target;
          }}
        >
          {uncertainSave && (
            <Notice>
              {stale ? "There’s a newer version." : "Couldn’t check for newer edits."} Your last save may
              have succeeded. Retry to confirm it without duplicating your work.
            </Notice>
          )}
          {removed && (
            <div className="conflict" role="alert">
              <h3 tabIndex={-1} ref={conflictTitle}>
                Removed on Another Device
              </h3>
              <p>
                Your draft is still here. You can use it to create a new record and review it before saving.
              </p>
              <button
                type="button"
                disabled={busy}
                onClick={() => {
                  const copy = recoverDraft(draft, record, options);
                  if (copy) update(copy);
                }}
              >
                Use as New {draft.title.replace(/^Edit /, "")}
              </button>
            </div>
          )}
          {stale && !replay && !removed && (
            <div className="conflict" role="alert">
              <h3 tabIndex={-1} ref={conflictTitle}>
                A Newer Version Is Available
              </h3>
              <p>
                {confirmed
                  ? "Your last save succeeded. Merge keeps the edits you made since then."
                  : "Merge keeps your edits. Choose saved values below to replace individual fields."}
              </p>
              {checking ? (
                receipt.isError ? (
                  <Notice retry={() => void receipt.refetch()}>
                    Couldn’t confirm your previous save. Retry before merging.
                  </Notice>
                ) : (
                  <p role="status">Checking the previous save…</p>
                )
              ) : isPrompt && latest && !knownPrompt && !review ? (
                <button type="button" onClick={() => setReviewVersion(latest.id)}>
                  Review Version {latest.version}
                </button>
              ) : current && actual !== expected ? (
                <>
                  {differences.length > 0 && (
                    <details open>
                      <summary>
                        Saved values
                        {overlaps > 0 && ` · ${overlaps} overlapping ${overlaps === 1 ? "edit" : "edits"}`}
                      </summary>
                      <dl aria-label="Saved changes" tabIndex={0}>
                        {differences.map(({ key, saved, local, overlap }) => {
                          const label = fieldLabel(key);
                          const prefer = prefersSaved(choices, actual!, key, local);
                          const display = (value: Json) =>
                            key === "repository_id" && value
                              ? (record?.repositories.find((r) => r.id === value)?.label ??
                                "Repository unavailable")
                              : fieldText(value, key);
                          return (
                            <div key={key} className={overlap ? "overlap" : ""}>
                              <dt>
                                {label}
                                {overlap && (
                                  <label className="checkbox">
                                    <input
                                      type="checkbox"
                                      aria-label={"Use saved " + label}
                                      checked={prefer}
                                      onChange={(event) => {
                                        const next = { ...choices };
                                        if (event.target.checked) next[key] = { revision: actual!, local };
                                        else delete next[key];
                                        setChoices(next);
                                      }}
                                    />
                                    Use saved
                                  </label>
                                )}
                              </dt>
                              <dd>
                                {overlap ? (
                                  <div className="compare-values">
                                    <div data-keep={!prefer}>
                                      <span>Your draft</span>
                                      {display(local)}
                                    </div>
                                    <div data-keep={prefer}>
                                      <span>Saved</span>
                                      {display(saved)}
                                    </div>
                                  </div>
                                ) : (
                                  display(saved)
                                )}
                              </dd>
                            </div>
                          );
                        })}
                      </dl>
                    </details>
                  )}
                  <div className="line">
                    <button type="button" onClick={() => merge(false)}>
                      Reload
                    </button>
                    <button type="button" onClick={() => merge(true)}>
                      Merge Changes
                    </button>
                  </div>
                </>
              ) : (
                !prompt.isError && (
                  <p>
                    {prompt.isFetching || detail.isFetching
                      ? "Loading current values…"
                      : "This record may have been removed. Keep the draft or copy your work."}
                  </p>
                )
              )}
            </div>
          )}
          {detail.isError && !replay && (
            <Notice retry={() => void detail.refetch()}>Couldn’t check for newer edits.</Notice>
          )}
          {review && prompt.isError && stale && (
            <Notice retry={() => void prompt.refetch()}>Couldn’t load the current prompt.</Notice>
          )}
          <fieldset disabled={busy} className="fields">
            {capture && (
              <>
                {name}
                {date}
              </>
            )}
            {kind === "projects" && !capture && (
              <>
                <div className="segments">
                  {["Overview", "Organization", "Tools & Stack"].map((tab) => (
                    <button
                      type="button"
                      key={tab}
                      aria-pressed={tab === draft.tab}
                      onClick={() => {
                        update({ ...draft, tab });
                        body.current?.scrollTo({ top: 0 });
                      }}
                    >
                      {tab}
                    </button>
                  ))}
                </div>
                {draft.tab === "Overview" && (
                  <>
                    {name}
                    {area("next_action", "Next Action", 2)}
                    <div className="pair">
                      {select("status", "Status", work_status)}
                      {select("priority", "Priority", work_priority)}
                    </div>
                    <div className="pair">
                      {date}
                      {text("target_date", "Target Date", { type: "date" })}
                    </div>
                    {area("description", "Description", 4)}
                    {check("favorite", "Favorite")}
                  </>
                )}
                {draft.tab === "Organization" && (
                  <>
                    {choice("kind", "Kind")}
                    {choice("client", "Client or Collection")}
                    {tokens("categories", "Categories")}
                    {tokens("tags", "Tags")}
                  </>
                )}
                {draft.tab === "Tools & Stack" && (
                  <>
                    {tokens("ai_tools", "AI Tools")}
                    {tokens("models", "Models")}
                    {tokens("ides", "IDEs or Editors")}
                    {tokens("stack", "Technology Stack")}
                    {tokens("platforms", "Target Platforms")}
                    {select("structure", "Repository Structure", repository_structure)}
                  </>
                )}
              </>
            )}
            {kind === "notes" && (
              <>
                <div className="pair">
                  {text("title", "Title")}
                  {text("note_date", "Note Date", { type: "date", required: true })}
                </div>
                <div className="note-editor">
                  <div className="segments" role="group" aria-label="Note Editor">
                    <button type="button" aria-pressed={!preview} onClick={() => setPreview(false)}>
                      Write
                    </button>
                    <button type="button" aria-pressed={preview} onClick={() => setPreview(true)}>
                      Preview
                    </button>
                  </div>
                  <div hidden={preview}>{area("body", "Markdown", 12, !preview)}</div>
                  {preview && (
                    <section className="note-preview" aria-label="Markdown Preview">
                      {str("body").trim() ? (
                        <Markdown text={str("body")} />
                      ) : (
                        <p>Write a note to see its formatted preview.</p>
                      )}
                    </section>
                  )}
                </div>
              </>
            )}
            {isPrompt && (
              <>
                {area("body", "Prompt Text", 13, true)}
                <div className="pair">
                  {text("summary", "Change Summary")}
                  <Choice
                    label="Tool"
                    choices={suggestions(options, "ai_tools")}
                    value={str("tool")}
                    change={(v) => set("tool", v || null)}
                  />
                </div>
                <p className="hint">
                  Saving creates version {expected + 1}. Earlier versions stay unchanged.
                </p>
              </>
            )}
            {kind === "links" && (
              <>
                <div className="pair">
                  {label}
                  {select("kind", "Type", link_kind)}
                </div>
                {text("url", "URL", { required: true, type: "url", placeholder: "https://" })}
                {values.kind === "Conversation" && check("original", "Original Ideation Thread")}
                {values.original === true && (
                  <p className="hint">This replaces the current original thread designation.</p>
                )}
              </>
            )}
            {kind === "repositories" && (
              <>
                {label}
                {text("url", "Repository URL", { type: "url", required: true, placeholder: "https://" })}
                <div className="pair">
                  {text("default_branch", "Default Branch")}
                  {select("visibility", "Visibility", visibility)}
                </div>
                {check("is_primary", "Primary Repository")}
                {values.is_primary === true && <p className="hint">Only one repository can be primary.</p>}
              </>
            )}
            {kind === "releases" && (
              <>
                {label}
                <div className="pair">
                  {choice("channel", "Channel", true)}
                  {choice("format", "Format or Environment")}
                </div>
                <div className="pair">
                  {select("state", "Release State", release_state)}
                  {select("visibility", "Visibility", visibility)}
                </div>
                <div className="pair">
                  {text("planned_date", "Planned Date", { type: "date" })}
                  {text("actual_date", "Actual Date", { type: "date" })}
                </div>
                <div className="pair">
                  {text("version", "Version")}
                  <label>
                    Linked Repository
                    <select
                      ref={repositoryChoice}
                      value={repositoryId}
                      aria-invalid={missingRepository}
                      aria-describedby="release-link-hint"
                      onChange={(e) => set("repository_id", e.target.value || null)}
                    >
                      {unresolvedRepository && (
                        <option value={repositoryId} disabled>
                          {replay
                            ? "Previous selection"
                            : detail.isPending
                              ? "Checking repository…"
                              : detail.isError
                                ? "Couldn’t check repository"
                                : "Repository unavailable"}
                        </option>
                      )}
                      <option value="">None</option>
                      {record?.repositories.map((r) => (
                        <option key={r.id} value={r.id}>
                          {r.label} · {r.visibility}
                        </option>
                      ))}
                    </select>
                  </label>
                </div>
                {missingRepository && (
                  <div id="release-link-hint">
                    <Notice>
                      This repository is unavailable. Choose another or unlink it.
                      <button
                        className="quiet"
                        type="button"
                        onClick={() => {
                          set("repository_id", null);
                          repositoryChoice.current?.focus();
                        }}
                      >
                        Unlink Repository
                      </button>
                    </Notice>
                  </div>
                )}
                {text("url", "Release URL", {
                  type: "url",
                  placeholder: repository ? "Uses the linked repository URL" : "Optional",
                })}
                {!missingRepository && (
                  <div id="release-link-hint">
                    {repository &&
                    repository.visibility !== "Public" &&
                    values.visibility === "Public" &&
                    !String(values.url ?? "").trim() ? (
                      <p className="hint" role="status">
                        This public release uses a repository marked {repository.visibility}. Add a public
                        release URL for readers. Repository access won’t change.
                      </p>
                    ) : (
                      <p className="hint">This records a release. Nothing will be published or deployed.</p>
                    )}
                  </div>
                )}
              </>
            )}
            {kind === "saved_filters" && (
              <>
                {name}
                {expected > 0 && modified.some(([key]) => key === "filters") && (
                  <section className="view-criteria">
                    <h3>Previously Saved</h3>
                    <p>{filterSummary(draft.initial.filters as Filters).join("\n")}</p>
                  </section>
                )}
                <section className="view-criteria">
                  <h3>Filters to Save</h3>
                  <p>{filterSummary(values.filters as Filters).join("\n")}</p>
                </section>
                <p className="hint">These filters sync across devices. Sort order stays local.</p>
              </>
            )}
          </fieldset>
        </div>
        {showError && <Notice>{error} Your draft is still here.</Notice>}
        <footer>
          {unsaved && (
            <button type="button" className="ghost mr-auto" disabled={busy} onClick={() => close(true)}>
              <Minimize2 /> Keep Draft
            </button>
          )}
          <button type="button" disabled={busy} onClick={requestClose}>
            Cancel
          </button>
          <button
            className="primary"
            title={reviewAction ?? "Save with ⌘ Enter or Ctrl Enter"}
            aria-keyshortcuts="Meta+Enter Control+Enter"
            formNoValidate={!!reviewAction}
            disabled={reviewAction ? busy : cannotSubmit}
          >
            <Busy busy={busy}>
              {!reviewAction && <Save />}
              {reviewAction ??
                (showError || replay
                  ? "Retry"
                  : capture
                    ? "Create Project"
                    : isPrompt
                      ? "Save Version " + (expected + 1)
                      : "Save")}
            </Busy>
          </button>
        </footer>
      </form>
      {reload && (
        <ConfirmDialog
          title="Reload Saved Version?"
          message="Your unsaved changes will be replaced with the latest saved version."
          action="Replace Draft"
          destructive
          cancel={() => setReload(false)}
          confirm={() => merge(false, true)}
        />
      )}
    </Modal>
  );
}
