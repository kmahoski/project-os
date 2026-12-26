"use client";
import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import * as Popover from "@radix-ui/react-popover";
import dynamic from "next/dynamic";
import {
  Archive,
  ArchiveRestore,
  ArrowLeft,
  ArrowRight,
  CalendarDays,
  Check,
  CornerDownRight,
  Maximize2,
  Minimize2,
  NotebookPen,
  ChevronDown,
  Clipboard,
  Copy,
  FileText,
  Folder,
  GitBranch,
  Link2,
  MessageSquare,
  Pencil,
  Plus,
  RotateCcw,
  Search,
  Star,
  Trash2,
  X,
} from "lucide-react";
import type { Note, Project, ProjectLink, Repository, Release } from "@/lib/database";
import {
  type Detail,
  type Kind,
  type Scope,
  type Write,
  dateLabel,
  eventDay,
  eventLabel,
  handoff,
  historyRows,
  selectedPrompt,
  matchesPrompt,
  mutation,
  privateDefaults,
  releaseURL,
  upcoming,
} from "@/lib/domain";
import { type Draft, startDraft } from "@/lib/edit";
import { usePrompt } from "@/lib/client";
import {
  type Confirmation,
  ConfirmDialog,
  Empty,
  External,
  IconButton,
  KindIcon,
  Modal,
  Notice,
  Pending,
  Status,
  TargetDate,
  opensDialog,
} from "./ui";

const Markdown = dynamic(() => import("./markdown"), { loading: () => <p>Opening note…</p> });
const sections = [
  "Resume",
  "Overview",
  "Prompts",
  "Notes",
  "Tools & Stack",
  "Links & Repos",
  "Releases",
] as const;
type Tab = (typeof sections)[number];
type Child = Note | ProjectLink | Repository | Release;
export type DetailActions = {
  edit: (draft: Draft) => void;
  change: (write: Write, confirm?: Confirmation) => void;
  cancelCopy: () => void;
  copy: (value: string | Detail["prompts"][number], message: string) => Promise<boolean>;
  openHandoff: () => void;
  busy: boolean;
};
type Props = DetailActions & { detail: Detail; back: () => void; release?: string };

function ProjectSections({ tab, choose }: { tab: Tab; choose: (section: Tab) => void }) {
  const additional = sections.slice(3);
  const more = additional.includes(tab);
  return (
    <nav className="tabs" aria-label="Project sections">
      {sections.map((s) => (
        <button
          key={s}
          className={additional.includes(s) ? "wide-tab" : undefined}
          aria-current={tab === s ? "page" : undefined}
          onClick={() => choose(s)}
        >
          {s}
        </button>
      ))}
      <Popover.Root>
        <Popover.Trigger asChild>
          <button
            className="more-tabs"
            aria-label={more ? tab + " · More Project Sections" : "More Project Sections"}
            aria-current={more ? "page" : undefined}
          >
            <span>{more ? tab : "More"}</span>
            <ChevronDown />
          </button>
        </Popover.Trigger>
        <Popover.Portal>
          <Popover.Content
            align="end"
            sideOffset={5}
            collisionPadding={8}
            className="section-menu"
            aria-label="Project Sections"
          >
            {additional.map((s) => (
              <Popover.Close key={s} asChild>
                <button aria-current={tab === s ? "page" : undefined} onClick={() => choose(s)}>
                  {s}
                  {tab === s && <Check />}
                </button>
              </Popover.Close>
            ))}
          </Popover.Content>
        </Popover.Portal>
      </Popover.Root>
    </nav>
  );
}

function ProjectTitle({ project }: { project: Project }) {
  const heading = useRef<HTMLHeadingElement>(null);
  const [expanded, setExpanded] = useState(false);
  const [clipped, setClipped] = useState(false);
  useEffect(() => {
    const element = heading.current;
    if (!element || expanded) return;
    const observer = new ResizeObserver(() => setClipped(element.scrollHeight > element.clientHeight + 1));
    observer.observe(element);
    return () => observer.disconnect();
  }, [expanded, project.name]);
  return (
    <div className="line title-line">
      <KindIcon kind={project.kind} />
      <div className="min-w-0">
        <h2 ref={heading} className={expanded ? "" : "line-clamp-3"}>
          {project.name}
        </h2>
        {(clipped || expanded) && (
          <button className="quiet" aria-expanded={expanded} onClick={() => setExpanded(!expanded)}>
            {expanded ? "Show Less" : "Show Full Name"}
          </button>
        )}
      </div>
    </div>
  );
}

function metadata(label: string, value: string | undefined | null) {
  if (!value) return null;
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value}</dd>
    </div>
  );
}
function labels(label: string, values: string[]) {
  if (!values.length) return null;
  return (
    <div>
      <dt>{label}</dt>
      <dd className="tags">
        {values.map((v) => (
          <span key={v}>{v}</span>
        ))}
      </dd>
    </div>
  );
}

function Block({ title, children, action }: { title: string; children: ReactNode; action?: ReactNode }) {
  return (
    <section className="block">
      <div className="block-title">
        <h3>{title}</h3>
        {action}
      </div>
      {children}
    </section>
  );
}

function NoteView({ note, actions }: { note: Note; actions?: ReactNode }) {
  return (
    <article className="entry" aria-label={[note.title ?? "Note", dateLabel(note.note_date)].join(" · ")}>
      <header>
        <div>
          {note.title && <h4>{note.title}</h4>}
          <small>
            {dateLabel(note.note_date)}
            {note.revision > 1 ? " · Edited" : ""}
          </small>
        </div>
        {actions}
      </header>
      <Markdown text={note.body} />
    </article>
  );
}

function ReleaseView({
  item,
  detail,
  actions,
  highlighted,
}: {
  item: Release;
  detail: Detail;
  actions?: ReactNode;
  highlighted?: boolean;
}) {
  const repository = detail.repositories.find((repo) => repo.id === item.repository_id);
  return (
    <article
      className={"entry release-entry" + (highlighted ? " highlighted" : "")}
      data-release={item.id}
      tabIndex={highlighted ? -1 : undefined}
    >
      <header>
        <div>
          <h4>
            <External url={releaseURL(item, detail.repositories)}>{item.label}</External>
          </h4>
          <small>
            {[item.channel, item.format, item.version, item.visibility].filter(Boolean).join(" · ")}
          </small>
        </div>
        {actions}
      </header>
      {repository && (
        <small className="muted">
          {item.url ? "Linked to " : "Uses link to "}
          {repository.label} · {repository.visibility}
        </small>
      )}
      <div className="line wrap">
        <Status value={item.state} />
        <small>
          {item.planned_date
            ? (item.state === "Planned" && !item.actual_date ? "" : "Planned ") +
              dateLabel(item.planned_date)
            : !item.actual_date
              ? "Undated"
              : ""}
          {item.actual_date
            ? (item.planned_date ? " · " : "") + "Released " + dateLabel(item.actual_date)
            : ""}
        </small>
      </div>
    </article>
  );
}

function HistoryList<T extends Note | Detail["prompts"][number]>({
  items,
  render,
  cancelCopy,
}: {
  items: T[];
  render: (item: T) => ReactNode;
  cancelCopy: () => void;
}) {
  const input = useRef<HTMLInputElement>(null);
  const [query, setQuery] = useState("");
  const prompts = "version" in items[0];
  const filtered = historyRows(items, query);
  const label = prompts ? "Search Prompt History" : "Search Notes";
  const hint = prompts ? "Version, tool, date or summary" : "Title, text or date";
  function update(value: string) {
    cancelCopy();
    setQuery(value);
  }
  function clear() {
    update("");
    input.current?.focus();
  }
  return (
    <>
      <div className="history-filter">
        <div className="search">
          <Search aria-hidden="true" />
          <input
            ref={input}
            type="search"
            autoComplete="off"
            spellCheck={false}
            aria-label={label}
            placeholder={prompts ? "Find a version" : "Find a note"}
            aria-describedby="history-help"
            value={query}
            onChange={(e) => update(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Escape" && query && !e.nativeEvent.isComposing) {
                e.preventDefault();
                clear();
              }
            }}
          />
          {!!query && <IconButton title="Clear History Search" icon={X} onClick={clear} />}
        </div>
        <div className="history-meta">
          <small id="history-help">{hint}</small>
          <small role="status">
            {filtered.length} of {items.length}{" "}
            {prompts
              ? items.length === 1
                ? "version"
                : "versions"
              : items.length === 1
                ? "note"
                : "notes"}
          </small>
        </div>
      </div>
      {filtered.length ? (
        filtered.map(render)
      ) : (
        <p className="history-empty">
          {prompts ? "No matching versions. Prompt text isn’t searched." : "No matching notes."}
        </p>
      )}
    </>
  );
}

function PromptView({
  meta,
  detail,
  actions,
  compact = false,
}: {
  meta: Detail["prompts"][number];
  compact?: boolean;
  detail: Detail;
  actions: DetailActions;
}) {
  const [open, setOpen] = useState(false);
  const prompt = usePrompt(open ? meta : undefined);
  const latest = detail.prompts[0]?.id === meta.id;
  return (
    <article className="entry" aria-labelledby={"version-" + meta.id}>
      <header>
        <div>
          <h4 id={"version-" + meta.id}>
            Version {meta.version}
            {latest && (
              <span className="flag">
                <Check /> Current
              </span>
            )}
          </h4>
          <small>{[eventDay(meta.created_at), meta.tool].filter(Boolean).join(" · ")}</small>
        </div>
        <button
          className="quiet"
          aria-expanded={open}
          aria-describedby={"version-" + meta.id}
          onClick={() => {
            if (open) actions.cancelCopy();
            setOpen(!open);
          }}
        >
          {open ? "Hide" : "View Text"}
        </button>
      </header>
      {meta.summary && <p>{meta.summary}</p>}
      {open &&
        (prompt.data ? (
          <pre>{prompt.data.body}</pre>
        ) : prompt.isError ? (
          <Notice retry={() => void prompt.refetch()}>Couldn’t load the prompt.</Notice>
        ) : (
          <Pending title="Loading Prompt" />
        ))}
      {(!compact || open) && (
        <div className="line wrap">
          <button
            aria-describedby={"version-" + meta.id}
            onClick={() => actions.copy(prompt.data?.body ?? meta, "Prompt copied")}
          >
            <Copy /> Copy Prompt
          </button>
          {open && prompt.data && (
            <button
              {...opensDialog}
              onClick={() =>
                actions.edit(
                  startDraft("prompt_versions", {
                    detail,
                    values: {
                      body: prompt.data.body,
                      tool: meta.tool,
                      summary: latest ? null : "Restored from version " + meta.version,
                    },
                  }),
                )
              }
            >
              {latest ? (
                <>
                  <Pencil /> Revise
                </>
              ) : (
                <>
                  <RotateCcw /> Restore as New Version
                </>
              )}
            </button>
          )}
        </div>
      )}
    </article>
  );
}

function Overview({ p }: { p: Project }) {
  return (
    <dl className="facts">
      {metadata("Project Date", dateLabel(p.project_date))}
      {metadata("Status", p.status)}
      {metadata("Priority", p.priority)}
      {metadata("Kind", p.kind)}
      {metadata("Client or Collection", p.client)}
      {metadata("Target Date", p.target_date && dateLabel(p.target_date))}
      {labels("Categories", p.categories)}
      {labels("Tags", p.tags)}
      {metadata("Created", eventDay(p.created_at))}
      {metadata("Last Edited", eventLabel(p.updated_at))}
      {metadata("Last Activity", eventLabel(p.last_activity_at))}
      {metadata("Archived", p.archived_at && eventDay(p.archived_at))}
    </dl>
  );
}

export function ProjectView(props: Props) {
  const { detail, back, edit, change, copy, openHandoff, busy } = props;
  const [tab, selectTab] = useState<Tab>(props.release ? "Releases" : "Resume");
  function setTab(next: Tab) {
    if (tab !== next) props.cancelCopy();
    selectTab(next);
  }
  const container = useRef<HTMLDivElement>(null);
  const [expanded, setExpanded] = useState(false);
  useEffect(() => {
    function escape(event: KeyboardEvent) {
      if (
        event.key !== "Escape" ||
        event.defaultPrevented ||
        event.isComposing ||
        document.querySelector('[role="dialog"]') ||
        (event.target as HTMLElement)?.closest("input,textarea,select,[contenteditable=true]")
      )
        return;
      event.preventDefault();
      if (expanded && !matchMedia("(max-width: 899px)").matches) setExpanded(false);
      else back();
    }
    window.addEventListener("keydown", escape);
    return () => window.removeEventListener("keydown", escape);
  }, [expanded, back]);
  useLayoutEffect(() => {
    const pane = container.current?.closest(".detail");
    const target =
      tab === "Releases" &&
      props.release &&
      container.current?.querySelector<HTMLElement>(".release-entry.highlighted");
    if (target) {
      target.focus({ preventScroll: true });
      target.scrollIntoView({ block: "nearest" });
    } else {
      pane?.scrollTo({ top: 0 });
    }
  }, [tab, props.release]);
  const { project: p, prompts, notes, links, repositories, releases } = detail;
  const latest = prompts[0];
  const chat = links.find((l) => l.original);
  const repo = repositories.find((r) => r.is_primary);
  const next = upcoming(releases)[0];
  const showEdit = (tab = "Overview") => edit(startDraft("projects", { item: p, tab }));
  const editButton = (tab = "Overview") => (
    <button {...opensDialog} className="quiet" onClick={() => showEdit(tab)}>
      <Pencil /> Edit
    </button>
  );
  const add = (kind: Kind, label: string) => (
    <button
      {...opensDialog}
      className="quiet"
      onClick={() =>
        edit(
          startDraft(kind, {
            detail,
            initialValues:
              kind === "links" && !chat
                ? { original: true }
                : kind === "repositories" && !repo
                  ? { is_primary: true }
                  : undefined,
          }),
        )
      }
    >
      <Plus />
      {label}
    </button>
  );
  const childActions = (kind: "notes" | "links" | "repositories" | "releases", item: Child) => {
    const name = { notes: "Note", links: "Link", repositories: "Repository", releases: "Release" }[kind];
    const label =
      "label" in item
        ? "format" in item
          ? [item.label, item.format, item.version].filter(Boolean).join(" · ")
          : item.label
        : item.title || dateLabel(item.note_date);
    const description = "entry-" + kind + "-" + item.id;
    const linked = kind === "repositories" && releases.some((r) => r.repository_id === item.id);
    return (
      <div className="line tight">
        <span id={description} hidden>
          {name} · {label}
        </span>
        <IconButton
          {...opensDialog}
          title="Edit"
          aria-describedby={description}
          icon={Pencil}
          onClick={() => edit(startDraft(kind, { detail, item }))}
        />
        <IconButton
          {...opensDialog}
          title="Remove"
          aria-describedby={description}
          icon={Trash2}
          disabled={busy || linked}
          onClick={() =>
            change(mutation(kind, item.id, p.id, item.revision, {}, true), {
              title: "Remove " + name + "?",
              message: "“" + label + "” will be removed from “" + p.name + "”. This can’t be undone.",
              action: "Remove " + name,
              destructive: true,
            })
          }
        />
      </div>
    );
  };
  const go = (section: Tab) => (
    <button className="quiet" onClick={() => setTab(section)}>
      View All <ArrowRight />
    </button>
  );
  const action = (
    <section className="next-action">
      <div className="line justify-between">
        <h3>
          <CornerDownRight />
          Next Action
        </h3>
        {editButton()}
      </div>
      <p>{p.next_action ?? "Add the next step so it’s here when you return."}</p>
    </section>
  );
  return (
    <div className={"project-view" + (expanded ? " expanded" : "")} ref={container}>
      <div className="pane-bar">
        <button className="quiet back" onClick={back}>
          <ArrowLeft /> Back
        </button>
        <span className="pane-heading">
          <IconButton
            className="icon ghost expand-project"
            title={expanded ? "Show Project List" : "Expand Project"}
            icon={expanded ? Minimize2 : Maximize2}
            onClick={() => setExpanded(!expanded)}
          />{" "}
          {tab === "Resume" ? "Resume Project" : tab}
        </span>
        <div className="line tight ml-auto">
          {tab !== "Resume" && (
            <IconButton {...opensDialog} title="Copy Handoff" icon={Clipboard} onClick={openHandoff} />
          )}
          <IconButton
            icon={Star}
            title={p.favorite ? "Remove from Favorites" : "Add to Favorites"}
            disabled={busy}
            aria-pressed={p.favorite}
            onClick={() => change(mutation("projects", p.id, null, p.revision, { favorite: !p.favorite }))}
          />
          <IconButton
            {...(!p.archived_at ? opensDialog : {})}
            icon={p.archived_at ? ArchiveRestore : Archive}
            title={p.archived_at ? "Restore Project" : "Archive Project"}
            disabled={busy}
            onClick={() =>
              change(
                mutation("projects", p.id, null, p.revision, { archived: !p.archived_at }),
                p.archived_at
                  ? undefined
                  : {
                      title: "Archive Project?",
                      message:
                        "“" +
                        p.name +
                        "” will move to Archive. Restore it at any time with its history and releases intact.",
                      action: "Archive Project",
                    },
              )
            }
          />
          <IconButton
            icon={Link2}
            title="Copy Project URL"
            onClick={() => copy(location.origin + "/projects/" + p.id, "Project URL copied")}
          />
          <IconButton icon={X} title="Close Project" className="icon ghost close-detail" onClick={back} />
        </div>
      </div>
      <div className="project-heading">
        <ProjectTitle project={p} key={p.name} />
        <div className="line wrap">
          <Status value={p.status} />
          {p.archived_at && <Status value="Archived" />}
          <small>{[p.kind, p.client].filter(Boolean).join(" · ")}</small>
          {p.target_date && (
            <small className="line tight">
              <CalendarDays /> <TargetDate project={p} format="detail" />
            </small>
          )}
        </div>
        {tab === "Resume" && (
          <div className="line copy-bar">
            <button {...opensDialog} className="primary" onClick={openHandoff}>
              <Clipboard /> Copy Handoff
            </button>
            {latest ? (
              <button onClick={() => copy(latest, "Prompt copied")}>
                <Copy /> Copy Prompt
              </button>
            ) : (
              add("prompt_versions", "Add Prompt")
            )}
          </div>
        )}
      </div>
      <ProjectSections tab={tab} choose={setTab} />
      <div className="detail-content" key={tab}>
        {tab === "Resume" && (
          <>
            {action}
            <Block
              title="Workspace"
              action={
                <button className="quiet" onClick={() => setTab("Links & Repos")}>
                  Manage <ArrowRight />
                </button>
              }
            >
              <div className="resource">
                <MessageSquare />
                <span>Original Chat</span>
                {chat ? <External url={chat.url}>{chat.label}</External> : add("links", "Add Chat")}
              </div>
              <div className="resource">
                <GitBranch />
                <span>Primary Repo</span>
                {repo ? <External url={repo.url}>{repo.label}</External> : add("repositories", "Add Repo")}
              </div>
              <div className="resource">
                <Folder />
                <span>Local Folder</span>
                <small>Available in the Mac app</small>
              </div>
            </Block>
            <Block
              title="Master Prompt"
              action={latest ? go("Prompts") : add("prompt_versions", "New Version")}
            >
              {latest ? (
                <PromptView key={latest.id} meta={latest} detail={detail} actions={props} compact />
              ) : (
                <p>No prompt saved yet.</p>
              )}
            </Block>
            <Block
              title="Latest Note"
              action={
                notes.length ? (
                  <div className="line tight">
                    <IconButton
                      {...opensDialog}
                      icon={NotebookPen}
                      title="Add Note"
                      onClick={() => edit(startDraft("notes", { detail }))}
                    />
                    {go("Notes")}
                  </div>
                ) : (
                  add("notes", "Add Note")
                )
              }
            >
              {notes.length ? (
                <NoteView note={notes[0]} />
              ) : (
                <p>Capture decisions or leave yourself a reminder.</p>
              )}
            </Block>
            <Block title="Upcoming Release" action={next ? go("Releases") : add("releases", "Add Release")}>
              {next ? <ReleaseView item={next} detail={detail} /> : <p>No upcoming release.</p>}
            </Block>
            {p.stack.length > 0 && <dl className="facts">{labels("Stack", p.stack)}</dl>}
          </>
        )}
        {tab === "Overview" && (
          <>
            {action}
            <Block title="Overview" action={editButton()}>
              {p.description && <p className="whitespace-pre-wrap">{p.description}</p>}
              <Overview p={p} />
            </Block>
            <Block title="Organization" action={editButton("Organization")}>
              <p>
                {p.kind ?? "No kind selected"}
                {p.client && " · " + p.client}
              </p>
            </Block>
          </>
        )}
        {tab === "Tools & Stack" && (
          <Block title="Tools & Stack" action={editButton("Tools & Stack")}>
            <dl className="facts">
              {labels("AI Tools", p.ai_tools)}
              {labels("Models", p.models)}
              {labels("IDEs", p.ides)}
              {labels("Stack", p.stack)}
              {labels("Platforms", p.platforms)}
              {p.structure !== "None" && metadata("Repository Structure", p.structure)}
            </dl>
            {p.structure === "None" &&
              ![p.ai_tools, p.models, p.ides, p.stack, p.platforms].some((items) => items.length) && (
                <p>Tools, platforms and technologies are optional.</p>
              )}
          </Block>
        )}
        {tab === "Notes" && (
          <Block title="Note History" action={add("notes", "Add Note")}>
            {notes.length ? (
              <HistoryList
                items={notes}
                cancelCopy={props.cancelCopy}
                render={(n) => <NoteView key={n.id} note={n} actions={childActions("notes", n)} />}
              />
            ) : (
              <Empty
                icon={FileText}
                title="No Notes Yet"
                body="Record a decision, an idea or a code snippet."
              />
            )}
          </Block>
        )}
        {tab === "Prompts" && (
          <Block title="Prompt History" action={add("prompt_versions", "New Version")}>
            {prompts.length ? (
              <HistoryList
                items={prompts}
                cancelCopy={props.cancelCopy}
                render={(v) => <PromptView key={v.id} meta={v} detail={detail} actions={props} />}
              />
            ) : (
              <p>Save your first master prompt to begin a version history.</p>
            )}
          </Block>
        )}
        {tab === "Links & Repos" && (
          <>
            <Block title="Conversations & Links" action={add("links", "Add Link")}>
              {!links.length && <p>Add your original discussion, designs and references.</p>}
              {links.map((l) => (
                <article key={l.id} className="entry">
                  <header>
                    <div>
                      <External url={l.url}>{l.label}</External>
                      <small>{l.original ? "Original Ideation Thread" : l.kind}</small>
                    </div>
                    {childActions("links", l)}
                  </header>
                </article>
              ))}
            </Block>
            <Block title="Repositories" action={add("repositories", "Add Repository")}>
              {!repositories.length && <p>Keep source links separate from releases.</p>}
              {repositories.map((r) => {
                const linked = releases.filter((release) => release.repository_id === r.id);
                return (
                  <article key={r.id} className="entry">
                    <header>
                      <div>
                        <External url={r.url}>{r.label}</External>
                        <small>
                          {[r.is_primary ? "Primary" : "", r.visibility, r.default_branch]
                            .filter(Boolean)
                            .join(" · ")}
                        </small>
                      </div>
                      {childActions("repositories", r)}
                    </header>
                    {linked.length > 0 && (
                      <div className="linked-releases">
                        <small>Unlink these releases before removing this repository.</small>
                        {linked.map((release) => (
                          <button
                            key={release.id}
                            {...opensDialog}
                            className="quiet"
                            onClick={() => edit(startDraft("releases", { detail, item: release }))}
                          >
                            <Pencil />
                            Edit{" "}
                            {[release.label, release.format, release.version].filter(Boolean).join(" · ")}
                          </button>
                        ))}
                      </div>
                    )}
                  </article>
                );
              })}
            </Block>
          </>
        )}
        {tab === "Releases" && (
          <Block title="Releases" action={add("releases", "Add Release")}>
            {props.release && !releases.some((r) => r.id === props.release) && (
              <p className="hint">The selected release is no longer available.</p>
            )}
            {releases.length ? (
              releases.map((r) => (
                <ReleaseView
                  key={r.id}
                  item={r}
                  detail={detail}
                  highlighted={props.release === r.id}
                  actions={childActions("releases", r)}
                />
              ))
            ) : (
              <p>Track a planned or existing release on any channel.</p>
            )}
          </Block>
        )}
        <small className="muted">Activity · {eventLabel(p.last_activity_at)}</small>
      </div>
    </div>
  );
}

type HandoffAction = "close" | "notes" | "prompt" | "links" | { noteId: string } | { promptId: string };

export function HandoffModal({
  detail,
  close,
  copy,
  hasEnded,
}: {
  hasEnded: () => boolean;
  detail: Detail;
  close: () => void;
  copy: DetailActions["copy"];
}) {
  const [scope, setScope] = useState<Scope>(privateDefaults);
  const [custom, setCustom] = useState<string | null>(null);
  const [discard, setDiscard] = useState<HandoffAction>();
  const edited = custom !== null;
  useEffect(() => {
    if (!edited) return;
    const warn = (event: BeforeUnloadEvent) => {
      if (hasEnded()) return;
      event.preventDefault();
      event.returnValue = true;
    };
    window.addEventListener("beforeunload", warn);
    return () => window.removeEventListener("beforeunload", warn);
  }, [edited, hasEnded]);
  const [copyState, setCopyState] = useState<"copying" | "earlier" | "failed">();
  // A late clipboard response belongs to the exact preview the user copied.
  // Don't close a later preview or discard edits made while permission was pending.
  const copyAttempt = useRef(0);
  useLayoutEffect(
    () => () => {
      copyAttempt.current++;
    },
    [],
  );
  const latest = detail.prompts[0];
  const selected = selectedPrompt(detail, scope);
  const { data, isFetching, isError, refetch } = usePrompt(selected);
  const preview = custom ?? handoff(detail, scope, data);
  const failed = scope.prompt && (isError || !selected || (!!data && !matchesPrompt(detail, scope, data)));
  const lock = scope.prompt && (isFetching || failed || !data);
  function change(action: HandoffAction, approved = false) {
    copyAttempt.current++;
    if (edited && !approved) {
      setDiscard(action);
      return;
    }
    if (action === "close") close();
    else {
      setDiscard(undefined);
      setCustom(null);
      setCopyState((state) => (state === "copying" ? state : undefined));
      if (typeof action === "object") setScope({ ...scope, ...action });
      else if (action === "prompt")
        setScope({ ...scope, prompt: !scope.prompt, promptId: scope.prompt ? undefined : scope.promptId });
      else if (action === "notes") setScope({ ...scope, notes: !scope.notes, noteId: undefined });
      else setScope({ ...scope, [action]: !scope[action] });
    }
  }
  return (
    <Modal
      title="Copy Handoff"
      subtitle="Select private context explicitly. Review and edit the Markdown before copying."
      className="writing-sheet"
      close={() => change("close")}
    >
      <div className="modal-body fields">
        <div className="line wrap">
          {(["notes", "prompt", "links"] as const).map((key) => (
            <label className="checkbox" key={key}>
              <input
                type="checkbox"
                checked={scope[key]}
                disabled={(key === "prompt" && !latest) || (key === "notes" && !detail.notes.length)}
                onChange={() => change(key)}
              />
              {{ notes: "Notes", prompt: "Prompt Text", links: "Private Links" }[key]}
            </label>
          ))}
        </div>
        {scope.notes && detail.notes.length > 1 && (
          <label>
            Notes to Include
            <select
              value={scope.noteId ?? detail.notes[0].id}
              onChange={(event) => change({ noteId: event.target.value })}
            >
              {detail.notes.map((note, index) => (
                <option key={note.id} value={note.id}>
                  {index === 0 ? "Latest · " : ""}
                  {dateLabel(note.note_date)} · {note.title || "Note " + (detail.notes.length - index)}
                </option>
              ))}
              <option value="all">All {detail.notes.length} notes</option>
            </select>
          </label>
        )}
        {detail.prompts.length > 1 && (
          <div className="handoff-version">
            <label>
              Prompt Version
              <select
                value={scope.promptId ?? latest.id}
                onChange={(event) => {
                  const promptId = event.target.value;
                  if (scope.prompt) change({ promptId });
                  else setScope({ ...scope, promptId });
                }}
              >
                {detail.prompts.map((p, index) => (
                  <option key={p.id} value={p.id}>
                    {[
                      "Version " + p.version + (index === 0 ? " (current)" : ""),
                      eventDay(p.created_at),
                      p.tool,
                      p.summary,
                    ]
                      .filter(Boolean)
                      .join(" · ")}
                  </option>
                ))}
              </select>
            </label>
            {!scope.prompt && <small>Check Prompt Text to include this version.</small>}
          </div>
        )}
        {lock && !failed && (
          <p role="status" className="hint">
            Loading prompt text…
          </p>
        )}
        {failed && (
          <Notice retry={selected ? () => void refetch() : undefined}>
            Couldn’t load this prompt version.
          </Notice>
        )}
        <label>
          Markdown Preview
          <textarea
            className="code"
            key={JSON.stringify([scope.notes, scope.noteId, scope.links, scope.prompt, selected?.id])}
            rows={15}
            value={preview}
            readOnly={lock}
            onChange={(e) => {
              copyAttempt.current++;
              setCopyState((state) => (state === "copying" ? state : undefined));
              setCustom(e.target.value);
            }}
          />
        </label>
        <small>Check for private details. Automatic redaction may miss sensitive text.</small>
        {copyState === "failed" && (
          <Notice>Couldn’t access the clipboard. Select and copy the text in the preview.</Notice>
        )}
      </div>
      <footer>
        {copyState === "earlier" && (
          <small role="status" className="mr-auto">
            Copied the earlier preview. Copy again to include your changes.
          </small>
        )}
        <button onClick={() => change("close")}>Cancel</button>
        <button
          className="primary"
          disabled={lock || !preview || copyState === "copying"}
          onClick={async () => {
            const attempt = ++copyAttempt.current;
            setCopyState("copying");
            const copied = await copy(preview, "Handoff copied");
            if (hasEnded()) return;
            if (!copied) setCopyState("failed");
            else if (copyAttempt.current !== attempt) setCopyState("earlier");
            else close();
          }}
        >
          <Copy /> Copy Markdown
        </button>
      </footer>
      {discard && (
        <ConfirmDialog
          title="Discard Preview Edits?"
          message={
            discard === "close"
              ? "Closing this preview discards your edits. Your saved project will stay unchanged."
              : "Changing the included sections will replace your edited preview."
          }
          destructive
          action="Discard Edits"
          cancel={() => setDiscard(undefined)}
          confirm={() => change(discard, true)}
        />
      )}
    </Modal>
  );
}
