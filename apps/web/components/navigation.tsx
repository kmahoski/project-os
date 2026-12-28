"use client";
import { useEffect, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { api } from "@/lib/client";
import * as Popover from "@radix-ui/react-popover";
import {
  Archive,
  Bookmark,
  Command,
  Ellipsis,
  ListFilter,
  FolderKanban,
  Home,
  CornerDownLeft,
  ArrowDown,
  ArrowUp,
  LoaderCircle,
  PanelLeftClose,
  Pencil,
  Plus,
  Send,
  Search,
  Settings,
  Star,
  Trash2,
  type LucideIcon,
} from "lucide-react";
import {
  pages,
  searchFilters,
  matchesRelease,
  type QueueItem,
  type Section,
  type WorkspaceOptions,
} from "@/lib/domain";
import type { SavedFilter } from "@/lib/database";
import { IconButton, KindIcon, Modal, opensDialog } from "./ui";

export const destinations: Record<Section, LucideIcon> = {
  home: Home,
  projects: FolderKanban,
  favorites: Star,
  queue: Send,
  archive: Archive,
  settings: Settings,
};
export type SidebarProps = {
  email: string;
  section: Section;
  savedId?: string;
  navigate: (section: Section) => void;
  options?: WorkspaceOptions;
  toggle: () => void;
  palette: () => void;
  saved: (item: SavedFilter) => void;
  rename: (item: SavedFilter) => void;
  updateFilters: (item: SavedFilter) => (() => void) | undefined;
  remove: (item: SavedFilter) => void;
  drafts: { title: string; id: string }[];
  restore: (id: string) => void;
};
export function Sidebar({
  email,
  section,
  savedId,
  navigate,
  options,
  toggle,
  palette,
  saved,
  rename,
  updateFilters,
  remove,
  drafts,
  restore,
}: SidebarProps) {
  const counts = { projects: options?.active, favorites: options?.favorites, archive: options?.archived };
  return (
    <aside className="sidebar">
      <div className="brand">
        <span className="mark" aria-hidden />
        Project OS
        <IconButton
          icon={PanelLeftClose}
          title="Collapse Sidebar"
          className="icon ghost ml-auto"
          onClick={toggle}
        />
      </div>
      <button {...opensDialog} className="jump" onClick={palette}>
        <Search /> Search or Jump{" "}
        <kbd>
          <Command /> K
        </kbd>
      </button>
      <div className="sidebar-body">
        <nav aria-label="Main">
          <h3>Workspace</h3>
          {(Object.keys(destinations) as Section[])
            .filter((s) => s !== "settings")
            .map((key) => {
              const Icon = destinations[key];
              const count =
                key === "projects" || key === "favorites" || key === "archive" ? counts[key] : undefined;
              return (
                <button
                  key={key}
                  aria-current={!savedId && section === key ? "page" : undefined}
                  onClick={() => navigate(key)}
                >
                  <Icon />
                  {pages[key]}
                  {count !== undefined && <span className="ml-auto count">{count}</span>}
                </button>
              );
            })}
        </nav>
        {!!options?.saved_filters.length && (
          <nav aria-label="Saved Views">
            <h3>Saved Views</h3>
            {options.saved_filters.map((s) => {
              const update = updateFilters(s);
              return (
                <div className="saved-view" key={s.id}>
                  <button
                    onClick={() => saved(s)}
                    aria-current={savedId === s.id ? "page" : undefined}
                    title={s.name}
                  >
                    <Bookmark />
                    <span className="truncate">{s.name}</span>
                  </button>
                  <Popover.Root>
                    <Popover.Trigger asChild>
                      <IconButton title={"Options for " + s.name} icon={Ellipsis} />
                    </Popover.Trigger>
                    <Popover.Portal>
                      <Popover.Content
                        className="section-menu view-menu"
                        sideOffset={6}
                        align="start"
                        collisionPadding={10}
                        aria-label="Saved View Actions"
                      >
                        <Popover.Close asChild>
                          <button {...opensDialog} onClick={() => rename(s)}>
                            Rename View <Pencil />
                          </button>
                        </Popover.Close>
                        {update && (
                          <Popover.Close asChild>
                            <button {...opensDialog} onClick={update}>
                              Update Filters <ListFilter />
                            </button>
                          </Popover.Close>
                        )}
                        <Popover.Close asChild>
                          <button {...opensDialog} className="danger" onClick={() => remove(s)}>
                            Remove View <Trash2 />
                          </button>
                        </Popover.Close>
                      </Popover.Content>
                    </Popover.Portal>
                  </Popover.Root>
                </div>
              );
            })}
          </nav>
        )}
        {drafts.length > 0 && (
          <nav aria-label="Unsaved Drafts">
            <h3>Unsaved Drafts</h3>
            {drafts.map((d) => (
              <button key={d.id} {...opensDialog} onClick={() => restore(d.id)}>
                <Pencil />
                <span className="truncate">{d.title}</span>
              </button>
            ))}
          </nav>
        )}
      </div>
      <nav>
        <button
          aria-current={section === "settings" ? "page" : undefined}
          onClick={() => navigate("settings")}
        >
          <Settings /> Settings
        </button>
      </nav>
      <button className="account" onClick={() => navigate("settings")}>
        <span className="avatar">{email.slice(0, 1).toUpperCase()}</span>
        <span className="row-main">
          <strong>Personal Workspace</strong>
          <span>{email}</span>
        </span>
      </button>
    </aside>
  );
}

const scopes = ["All", "Releases", "Views", "Drafts"] as const;
type Scope = (typeof scopes)[number];
export type CommandItem = {
  label: string;
  icon: LucideIcon;
  run: () => void;
  detail?: string;
  key?: string;
  scope?: Scope;
  rename?: () => void;
};
type Result = CommandItem & { projectKind?: string | null };
export function Palette({
  capture,
  navigate,
  close,
  extras,
  jump,
  openRelease,
}: {
  jump: (id: string, archived: boolean) => void;
  openRelease: (item: QueueItem) => void;
  capture: () => void;
  navigate: (s: Section) => void;
  close: () => void;
  extras: CommandItem[];
}) {
  const [scope, setScope] = useState<Scope>("All");
  const all = scope === "All";
  const input = useRef<HTMLInputElement>(null);
  const [query, setQuery] = useState("");
  const [index, setIndex] = useState(0);
  const results = useRef<HTMLDivElement>(null);
  const submitted = useRef<HTMLInputElement | null>(null);
  const term = query.trim().normalize().toLowerCase();
  const [debounced, setDebounced] = useState("");
  useEffect(() => {
    const timer = setTimeout(() => setDebounced(term), 160);
    return () => clearTimeout(timer);
  }, [term]);

  const projects = useQuery({
    queryKey: ["jump", debounced],
    enabled: all && term === debounced,
    queryFn: async ({ signal }) => {
      const [active, archive] = await Promise.all([
        api.projects(searchFilters(debounced), "activity", true, 0, 6, signal),
        debounced
          ? api.projects(searchFilters(debounced, { archived: true }), "activity", true, 0, 3, signal)
          : undefined,
      ]);
      return [...active.items, ...(archive?.items ?? [])];
    },
    gcTime: 0,
  });
  const findReleases = scope === "Releases" || (all && !!term);
  const queue = useQuery({ queryKey: ["queue"], queryFn: api.queue, enabled: findReleases });
  const commands: CommandItem[] = [
    { label: "New Project", icon: Plus, run: capture },
    ...extras,
    ...(Object.keys(destinations) as Section[]).map((s) => ({
      label: pages[s],
      icon: destinations[s],
      run: () => navigate(s),
    })),
  ].filter(
    (item: CommandItem) =>
      (all || item.scope === scope) && item.label.normalize().toLowerCase().includes(term),
  );
  const matches = all && debounced === term ? (projects.data ?? []) : [];
  const findingProjects = all && (debounced !== term || projects.isPending);
  const loading = findingProjects || (findReleases && queue.isPending);
  const searchFailed = (all && projects.isError) || (findReleases && queue.isError);
  const terms = term.split(/\s+/).filter(Boolean);
  // In All, project-name hits should lead to the project only. In Releases
  // include the parent name so every deliverable can be found by its owner.
  const releases =
    findReleases && !findingProjects
      ? (queue.data ?? []).filter((item) => matchesRelease(item, terms, !all))
      : [];
  const items: Result[] = [
    ...commands,
    ...matches.map((p) => ({
      key: p.id,
      label: p.name,
      projectKind: p.kind,
      icon: FolderKanban,
      detail: [p.archived_at ? "Archived" : p.status, p.kind, p.next_action].filter(Boolean).join(" · "),
      run: () => jump(p.id, !!p.archived_at),
    })),
    ...(all ? releases.slice(0, 6) : releases).map((r) => ({
      key: "release-" + r.id,
      icon: Send,
      label: [r.label, r.format, r.version].filter(Boolean).join(" · "),
      detail: [r.project_name, r.channel, r.state].join(" · "),
      run: () => openRelease(r),
    })),
  ];
  const first = items[0];
  useEffect(() => {
    if (loading || !submitted.current) return;
    const field = submitted.current;
    submitted.current = null;
    // If one lookup failed, the first match could be a different kind of item.
    if (!searchFailed && first && field === document.activeElement) {
      close();
      first.run();
    }
  }, [loading, searchFailed, first, close]);
  const selectedIndex = Math.max(0, Math.min(items.length - 1, index));
  const choose = (item: Pick<CommandItem, "run">) => {
    close();
    item.run();
  };
  useEffect(() => {
    results.current?.children[selectedIndex]?.scrollIntoView({ block: "nearest" });
  }, [selectedIndex, scope, term]);
  return (
    <Modal title="Commands" compact close={close} className="palette">
      <div className="modal-body">
        <label className="search">
          <Search />
          <input
            data-first
            ref={input}
            onBlur={() => {
              submitted.current = null;
            }}
            autoComplete="off"
            aria-label="Search Commands"
            placeholder={
              all
                ? "Find a project or command"
                : "Search " + (scope === "Views" ? "saved views" : scope.toLowerCase()) + "…"
            }
            value={query}
            onChange={(e) => {
              submitted.current = null;
              setQuery(e.target.value);
              setIndex(0);
            }}
            role="combobox"
            aria-expanded
            aria-controls="commands"
            aria-activedescendant={items.length ? "command-" + selectedIndex : undefined}
            onKeyDown={(e) => {
              if (e.nativeEvent.isComposing) return;
              if (!items.length) {
                if (loading && e.key === "Enter") {
                  e.preventDefault();
                  submitted.current = e.currentTarget;
                }
                return;
              }
              if (e.key === "ArrowDown" || e.key === "ArrowUp") {
                e.preventDefault();
                setIndex((selectedIndex + (e.key === "ArrowDown" ? 1 : items.length - 1)) % items.length);
              }
              if (e.key === "Enter" && items[selectedIndex]) {
                e.preventDefault();
                const item = items[selectedIndex];
                choose(e.shiftKey && item.rename ? { run: item.rename } : item);
              }
            }}
          />
        </label>
        <div className="jump-scopes" role="group" aria-label="Search in">
          {scopes.map((value) => (
            <button
              key={value}
              aria-pressed={value === scope}
              onClick={() => {
                submitted.current = null;
                setIndex(0);
                setScope(value);
                input.current?.focus();
              }}
            >
              {value}
            </button>
          ))}
        </div>
        <div role="listbox" id="commands" aria-label="Commands" ref={results}>
          {items.map(({ label, key, icon: Icon, detail, projectKind }, i) => {
            return (
              <button
                type="button"
                role="option"
                tabIndex={-1}
                id={"command-" + i}
                aria-selected={i === selectedIndex}
                key={key ?? label + i}
                onPointerMove={(event) => {
                  if (event.pointerType === "mouse") setIndex(i);
                }}
                onClick={() => choose(items[i])}
              >
                {projectKind ? <KindIcon kind={projectKind} /> : <Icon />}
                <span className="row-main">
                  <strong>{label}</strong>
                  {detail && <span>{detail}</span>}
                </span>
                {i === selectedIndex && <CornerDownLeft />}
              </button>
            );
          })}
        </div>
        {loading ? (
          <p role="status" className="line hint">
            <LoaderCircle className="spin" /> Searching…
          </p>
        ) : searchFailed ? (
          <p role="status">Some results are unavailable. Check your connection.</p>
        ) : (
          !items.length && (
            <p role="status">
              {scope === "Drafts" && !term ? "No kept drafts in this session." : "No matching results."}
            </p>
          )
        )}
      </div>
      <footer className="command-hints">
        <span>
          <kbd>
            <ArrowUp />
          </kbd>
          <kbd>
            <ArrowDown />
          </kbd>{" "}
          Navigate
        </span>
        <span>
          <kbd>Enter</kbd> Open
        </span>
        {items[selectedIndex]?.rename ? (
          <button className="quiet" onClick={() => choose({ run: items[selectedIndex].rename! })}>
            <kbd>⇧ Enter</kbd> Rename
          </button>
        ) : (
          <span>
            <kbd>Esc</kbd> Close
          </span>
        )}
      </footer>
    </Modal>
  );
}
