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
import { pages, type Section, type WorkspaceOptions } from "@/lib/domain";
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
            {options.saved_filters.map((s) => (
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
                      <Popover.Close asChild>
                        <button {...opensDialog} className="danger" onClick={() => remove(s)}>
                          Remove View <Trash2 />
                        </button>
                      </Popover.Close>
                    </Popover.Content>
                  </Popover.Portal>
                </Popover.Root>
              </div>
            ))}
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

export type CommandItem = { label: string; icon: LucideIcon; run: () => void };
export function Palette({
  capture,
  navigate,
  close,
  extras,
  jump,
}: {
  jump: (id: string, archived: boolean) => void;
  capture: () => void;
  navigate: (s: Section) => void;
  close: () => void;
  extras: CommandItem[];
}) {
  const [query, setQuery] = useState("");
  const [index, setIndex] = useState(0);
  const results = useRef<HTMLDivElement>(null);
  const submitted = useRef<HTMLInputElement | null>(null);
  const term = query.trim().toLowerCase();
  const [debounced, setDebounced] = useState("");
  useEffect(() => {
    const timer = setTimeout(() => setDebounced(term), 160);
    return () => clearTimeout(timer);
  }, [term]);

  const projects = useQuery({
    queryKey: ["jump", debounced],
    enabled: term === debounced,
    queryFn: async ({ signal }) => {
      const [active, archive] = await Promise.all([
        api.projects({ query: debounced }, "activity", true, 0, 6, signal),
        debounced
          ? api.projects({ query: debounced, archived: true }, "activity", true, 0, 3, signal)
          : undefined,
      ]);
      return [...active.items, ...(archive?.items ?? [])];
    },
    gcTime: 0,
  });
  const commands: CommandItem[] = [
    { label: "New Project", icon: Plus, run: capture },
    ...extras,
    ...(Object.keys(destinations) as Section[]).map((s) => ({
      label: pages[s],
      icon: destinations[s],
      run: () => navigate(s),
    })),
  ].filter((item) => item.label.toLowerCase().includes(term));
  const matches = debounced === term ? (projects.data ?? []) : [];
  const loading = debounced !== term || projects.isPending;
  const items = [
    ...commands,
    ...matches.map((p) => ({ label: p.name, run: () => jump(p.id, !!p.archived_at) })),
  ];
  const first = matches[0];
  useEffect(() => {
    if (loading || !submitted.current) return;
    const field = submitted.current;
    submitted.current = null;
    if (first && field === document.activeElement) {
      close();
      jump(first.id, !!first.archived_at);
    }
  }, [loading, first, close, jump]);
  const selectedIndex = Math.max(0, Math.min(items.length - 1, index));
  const choose = (item: Pick<CommandItem, "run">) => {
    close();
    item.run();
  };
  useEffect(() => {
    results.current?.children[selectedIndex]?.scrollIntoView({ block: "nearest" });
  }, [selectedIndex]);
  return (
    <Modal title="Commands" compact close={close} className="palette">
      <div className="modal-body">
        <label className="search">
          <Search />
          <input
            data-first
            autoComplete="off"
            aria-label="Search Commands"
            placeholder="Find a project or command…"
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
                choose(items[selectedIndex]);
              }
            }}
          />
        </label>
        <div role="listbox" id="commands" aria-label="Commands" ref={results}>
          {items.map(({ label }, i) => {
            const project = matches[i - commands.length];
            const Icon = commands[i]?.icon;
            return (
              <button
                type="button"
                role="option"
                tabIndex={-1}
                id={"command-" + i}
                aria-selected={i === selectedIndex}
                key={project?.id ?? label + i}
                onPointerMove={(event) => {
                  if (event.pointerType === "mouse") setIndex(i);
                }}
                onClick={() => choose(items[i])}
              >
                {project ? <KindIcon kind={project.kind} /> : <Icon />}
                <span className="row-main">
                  <strong>{label}</strong>
                  {project && (
                    <span>
                      {[
                        project.archived_at ? "Archived" : project.status,
                        project.kind,
                        project.next_action,
                      ]
                        .filter(Boolean)
                        .join(" · ")}
                    </span>
                  )}
                </span>
                {i === selectedIndex && <CornerDownLeft />}
              </button>
            );
          })}
        </div>
        {loading ? (
          <p role="status" className="line hint">
            <LoaderCircle className="spin" /> Searching projects…
          </p>
        ) : projects.isError ? (
          <p role="status">Couldn’t search projects. Check your connection.</p>
        ) : (
          !items.length && <p role="status">No matching projects or commands.</p>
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
        <span>
          <kbd>Esc</kbd> Close
        </span>
      </footer>
    </Modal>
  );
}
