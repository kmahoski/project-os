"use client";
import { useCallback, useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from "react";
import {
  QueryClient,
  QueryClientProvider,
  useIsFetching,
  useQuery,
  useQueryClient,
} from "@tanstack/react-query";
import {
  Bookmark,
  CheckCircle2,
  Clipboard,
  Copy,
  FileText,
  Menu,
  PanelLeftOpen,
  Pencil,
  Plus,
  RefreshCw,
  WifiOff,
  X,
} from "lucide-react";
import { api, browser, DataError, explain } from "@/lib/client";
import {
  type Detail,
  type Filters,
  type QueueItem,
  type QueueFilters,
  type Route,
  type Section,
  type Write,
  mutation,
  sameFilters,
  emptyQueueFilters,
  pages,
  parseRoute,
  pathFor,
} from "@/lib/domain";
import type { SavedFilter } from "@/lib/database";
import { type Draft, startDraft, hasUnsavedWork } from "@/lib/edit";
import { Editor } from "./editor";
import { Library, Publishing, type Sort } from "./library";
import { Home } from "./home";
import { HandoffModal, ProjectView, type DetailActions } from "./detail";
import { Palette, Sidebar, type CommandItem, type SidebarProps } from "./navigation";
import { Settings } from "./settings";
import { PageTitle } from "./page-title";
import {
  type Confirmation,
  ConfirmDialog,
  Empty,
  IconButton,
  Modal,
  Notice,
  Pending,
  opensDialog,
} from "./ui";

type Props = { owner: string; email: string; initial: Route };
function subscribe(listener: () => void) {
  window.addEventListener("online", listener);
  window.addEventListener("offline", listener);
  return () => {
    window.removeEventListener("online", listener);
    window.removeEventListener("offline", listener);
  };
}
const online = () => navigator.onLine;
const serverOnline = () => true;
function watchWidth(listener: () => void) {
  const media = matchMedia("(max-width: 899px)");
  media.addEventListener("change", listener);
  return () => media.removeEventListener("change", listener);
}
const narrow = () => matchMedia("(max-width: 899px)").matches;

export function Workspace(props: Props) {
  const [closed, setClosed] = useState<"closing" | "revocation-failed">();
  const cleared = useRef(false);
  const signingOut = useRef(false);
  const [client] = useState(
    () =>
      new QueryClient({
        defaultOptions: {
          queries: {
            retry: false,
            networkMode: "always",
            refetchOnWindowFocus: "always",
            refetchOnReconnect: "always",
            staleTime: 0,
          },
        },
      }),
  );
  const clearSession = useCallback(() => {
    cleared.current = true;
    client.clear();
    setClosed("closing");
  }, [client]);
  useEffect(() => {
    const { data } = browser().auth.onAuthStateChange((event, session) => {
      if (
        event === "SIGNED_OUT" ||
        (event === "INITIAL_SESSION" && !session) ||
        (session && session.user.id !== props.owner)
      ) {
        clearSession();
        // Local sign-out clears cookies before the server revokes the refresh token.
        // The tab that started it must let that request finish before navigating.
        if (!signingOut.current) window.location.replace("/");
      }
    });
    return () => data.subscription.unsubscribe();
  }, [clearSession, props.owner]);
  async function disconnect() {
    signingOut.current = true;
    try {
      const { error } = await browser().auth.signOut({ scope: "local" });
      if (error) throw error;
      if (!cleared.current) clearSession();
      window.location.replace("/");
    } catch (error) {
      if (!cleared.current) throw error;
      setClosed("revocation-failed");
    } finally {
      signingOut.current = false;
    }
  }
  if (closed)
    return (
      <main className="center">
        <PageTitle />
        {closed === "closing" ? (
          <p role="status">Closing workspace…</p>
        ) : (
          <section className="auth">
            <h1>Signed Out Locally</h1>
            <p role="alert">
              This browser’s session was cleared. The server couldn’t confirm revocation. Reconnect before
              signing in again.
            </p>
            <button onClick={() => window.location.replace("/")}>Return to Sign In</button>
          </section>
        )}
      </main>
    );
  return (
    <QueryClientProvider client={client}>
      <Shell {...props} disconnect={disconnect} hasEnded={() => cleared.current} />
    </QueryClientProvider>
  );
}

function Shell({
  email,
  owner,
  initial,
  disconnect,
  hasEnded,
}: Props & {
  disconnect: () => Promise<void>;
  hasEnded: () => boolean;
}) {
  const cache = useQueryClient();
  const fetching = useIsFetching() > 0;
  const isOnline = useSyncExternalStore(subscribe, online, serverOnline);
  const isNarrow = useSyncExternalStore(watchWidth, narrow, () => false);
  const [route, setRoute] = useState(initial);
  const [reopened, setReopened] = useState(0);
  const copyRequest = useRef<AbortController | null>(null);
  const cancelCopy = useCallback(() => {
    copyRequest.current?.abort();
  }, []);
  // History entries receive opaque IDs. Search terms and saved filter values
  // stay in this workspace's memory and disappear with the authenticated shell.
  const visits = useRef(
    new Map<
      string,
      {
        filters: Filters;
        queueFilters: QueueFilters;
        offset: number;
        savedId?: string;
        sort: Sort;
        desc: boolean;
      }
    >(),
  );
  const [lastSelection, setLastSelection] = useState<{
    section: Section;
    id: string;
    release?: string;
    target?: boolean;
  }>();
  const [savedId, setSavedId] = useState<string>();
  const [collapsed, setCollapsed] = useState(false);
  const [drawer, setDrawer] = useState(false);
  const [palette, setPalette] = useState(false);
  const [preview, setPreview] = useState<Detail>();
  const [drafts, setDrafts] = useState<Draft[]>([]);
  const [active, setActive] = useState<string>();
  const [busy, setBusy] = useState(false);
  const [alert, setAlert] = useState<{ message: string; retry?: () => void; refreshFailed?: boolean }>();
  const [confirmation, setConfirmation] = useState<Confirmation & { run: () => void }>();
  const [toast, setToast] = useState("");
  const [filters, setFilters] = useState<Filters>({});
  const [queueFilters, setQueueFilters] = useState(emptyQueueFilters);
  const [sort, setSort] = useState<Sort>("activity");
  const [desc, setDesc] = useState(true);
  const [offset, setOffset] = useState(0);
  const activeDraft = drafts.find((d) => d.id === active);
  const unsaved = drafts.some(hasUnsavedWork);
  const library = useRef<HTMLDivElement>(null);
  const detailPane = useRef<HTMLDivElement>(null);
  const nextFocus = useRef<{ reset: boolean; restore?: boolean } | undefined>(undefined);
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const { section, project } = route;
  useLayoutEffect(() => {
    if (active || preview || palette || drawer || confirmation) cancelCopy();
  }, [active, preview, palette, drawer, confirmation, cancelCopy]);
  useLayoutEffect(() => cancelCopy, [cancelCopy]);
  useLayoutEffect(() => {
    let key = history.state?.projectOSVisit;
    if (!key) {
      key = crypto.randomUUID();
      history.replaceState({ ...history.state, projectOSVisit: key }, "");
    }
    const cache = visits.current;
    cache.set(key, { filters, queueFilters, offset, savedId, sort, desc });
    if (cache.size > 64) cache.delete(cache.keys().next().value!);
  }, [route, filters, queueFilters, offset, savedId, sort, desc]);

  // Wait for React to remove inert from the list before restoring keyboard focus.
  useLayoutEffect(() => {
    const pending = nextFocus.current;
    if (!pending || active || preview || drawer || palette || confirmation) return;
    nextFocus.current = undefined;
    const pane = project ? detailPane.current : library.current;
    const row =
      pending.restore && !project && lastSelection?.section === section
        ? pane?.querySelector<HTMLElement>(
            lastSelection.release
              ? '[data-release="' + lastSelection.release + '"]'
              : lastSelection.target
                ? '[data-target="' + lastSelection.id + '"]'
                : '[data-project="' + lastSelection.id + '"]',
          )
        : null;
    const target = route.release ? pane?.querySelector<HTMLElement>(".release-entry.highlighted") : null;
    (row ?? target ?? pane)?.focus({ preventScroll: true });
    if (pending.reset && !route.release) pane?.scrollTo({ top: 0 });
  }, [route, project, section, lastSelection, active, preview, drawer, palette, confirmation]);
  const visibleFilters: Filters = {
    ...filters,
    archived: section === "archive",
    favorite: section === "favorites" || (section === "archive" && filters.favorite === true),
  };
  const options = useQuery({ queryKey: ["options"], queryFn: api.options });
  const detail = useQuery({
    queryKey: ["detail", project],
    queryFn: () => api.detail(project!),
    enabled: !!project,
  });
  const notify = useCallback((message: string) => {
    clearTimeout(timer.current);
    setToast(message);
    timer.current = setTimeout(() => setToast(""), 2600);
  }, []);
  const refresh = useCallback(
    async (manual = false) => {
      try {
        await cache.invalidateQueries({}, { throwOnError: true });
        if (manual) {
          setAlert((alert) => (alert?.refreshFailed ? undefined : alert));
          notify("Workspace refreshed");
        }
      } catch {
        if (manual)
          setAlert({ refreshFailed: true, message: "Refresh failed. Your local drafts are unchanged." });
      }
    },
    [cache, notify],
  );
  useEffect(() => {
    const refocus = () => {
      if (navigator.onLine) void refresh();
    };
    const restore = (event: PageTransitionEvent) => {
      if (event.persisted) window.location.reload();
    };
    const back = () => {
      const parsed = parseRoute(location.pathname);
      const saved = history.state?.projectOSSection;
      if (parsed) {
        const visit = visits.current.get(history.state?.projectOSVisit);
        setFilters(visit?.filters ?? {});
        setQueueFilters(visit?.queueFilters ?? emptyQueueFilters);
        setOffset(visit?.offset ?? 0);
        setSavedId(visit?.savedId);
        setSort(visit?.sort ?? "activity");
        setDesc(visit?.desc ?? true);
        cancelCopy();
        nextFocus.current = { reset: !!parsed.project, restore: !parsed.project };
        setRoute({
          ...parsed,
          release: parsed.project ? history.state?.projectOSRelease : undefined,
          section:
            parsed.project && typeof saved === "string" && Object.hasOwn(pages, saved)
              ? (saved as Section)
              : parsed.section,
        });
      }
      // Editors and handoff previews own their context until explicitly closed.
      setPalette(false);
      setDrawer(false);
    };
    window.addEventListener("popstate", back);
    window.addEventListener("pageshow", restore);
    window.addEventListener("focus", refocus);
    return () => {
      window.removeEventListener("popstate", back);
      window.removeEventListener("pageshow", restore);
      window.removeEventListener("focus", refocus);
      clearTimeout(timer.current);
    };
  }, [cancelCopy, refresh]);
  useEffect(() => {
    function keydown(event: KeyboardEvent) {
      if (
        event.key.toLowerCase() !== "k" ||
        !(event.metaKey || event.ctrlKey) ||
        event.altKey ||
        event.shiftKey ||
        event.isComposing
      )
        return;
      if (active || preview || confirmation || drawer || event.defaultPrevented) return;
      if (!palette && document.querySelector('[role="dialog"]')) return;
      if ((event.target as HTMLElement)?.closest("textarea,[contenteditable=true],input") && !palette)
        return;
      event.preventDefault();
      setPalette((open) => !open);
    }
    function warn(event: BeforeUnloadEvent) {
      if (unsaved && !hasEnded()) {
        event.preventDefault();
        event.returnValue = true;
      }
    }
    window.addEventListener("keydown", keydown);
    window.addEventListener("beforeunload", warn);
    return () => {
      window.removeEventListener("keydown", keydown);
      window.removeEventListener("beforeunload", warn);
    };
  }, [active, preview, confirmation, drawer, unsaved, hasEnded, palette]);

  function go(next: Route, { replace = false, focus = true } = {}) {
    const path = pathFor(next);
    cancelCopy();
    if (next.project && next.project === project && next.release === route.release) {
      setReopened((previous) => previous + 1);
    }
    if (location.pathname !== path || next.release !== route.release) {
      const state = {
        projectOSVisit: crypto.randomUUID(),
        projectOSSection: next.section,
        projectOSRelease: next.release,
      };
      if (replace || location.pathname === path) history.replaceState(state, "", path);
      else history.pushState(state, "", path);
    }
    nextFocus.current = focus
      ? {
          reset: !!next.project || next.section !== section,
          restore: !!project && !next.project && next.section === section,
        }
      : undefined;
    setRoute(next);
    setDrawer(false);
  }
  function navigate(section: Section) {
    if (section === "queue") setQueueFilters(emptyQueueFilters);
    setSavedId(undefined);
    setOffset(0);
    setFilters({});
    setLastSelection(undefined);
    go({ section });
  }
  function pick(id: string, release?: string, target?: boolean) {
    setLastSelection({ section, id, release, target });
    go(
      { section: section === "settings" ? "projects" : section, project: id, release },
      { replace: !!project },
    );
  }
  function jump(id: string, archived: boolean) {
    setFilters({});
    setOffset(0);
    setSavedId(undefined);
    const destination = archived ? "archive" : "projects";
    setLastSelection({ section: destination, id });
    go({ section: destination, project: id }, { replace: !!project });
  }
  function openRelease(item: QueueItem) {
    const id = item.project_id;
    setSavedId(undefined);
    setQueueFilters(emptyQueueFilters);
    setLastSelection({ section: "queue", id, release: item.id });
    go({ section: "queue", project: id, release: item.id }, { replace: !!project });
  }
  function orderTargets() {
    setSort("target");
    setDesc(false);
  }
  function openTargets() {
    navigate("projects");
    setFilters({ target: ["Open targets"] });
    orderTargets();
  }
  function openSaved(item: SavedFilter) {
    setSavedId(item.id);
    const values = item.filters as Filters;
    setLastSelection(undefined);
    setOffset(0);
    const section = values.archived ? "archive" : values.favorite ? "favorites" : "projects";
    setFilters(values);
    if (values.target?.length) orderTargets();
    go({ section });
  }
  function edit(draft: Draft) {
    const previous = drafts.find((d) => d.id === draft.id);
    if (!previous) setDrafts((all) => [...all, draft]);
    setActive(draft.id);
    setDrawer(false);
  }
  const capture = () => edit(startDraft("projects"));
  const closeEditor = (keep: boolean) => {
    if (!keep) setDrafts((all) => all.filter((d) => d.id !== active));
    setActive(undefined);
  };
  async function save(write: Write) {
    await api.write(write);
    closeEditor(false);
    if (write.p_kind === "saved_filters" && ["projects", "favorites", "archive"].includes(section)) {
      const saved = (write.p_values as { filters?: Filters }).filters;
      if (saved && sameFilters(saved, visibleFilters)) setSavedId(write.p_id);
    }
    if (write.p_kind === "projects" && write.p_expected === 0) {
      setSavedId(undefined);
      setOffset(0);
      setFilters({});
      go({ section: "projects", project: write.p_id });
    }
    notify("Saved");
    await refresh();
  }
  function change(write: Write, confirm?: Confirmation) {
    async function run() {
      setAlert(undefined);
      setBusy(true);
      try {
        await api.write(write);
        notify(write.p_delete ? "Removed" : "Saved");
        await refresh();
      } catch (e) {
        const review = e instanceof DataError && (e.code === "PT409" || e.code === "23503");
        if (review) await refresh();
        setAlert({
          message: explain(e),
          retry: review ? undefined : run,
        });
      } finally {
        setBusy(false);
      }
    }
    if (confirm) setConfirmation({ ...confirm, run });
    else void run();
  }
  const copy: DetailActions["copy"] = async (source, message) => {
    cancelCopy();
    const request = new AbortController();
    copyRequest.current = request;
    const { signal } = request;
    const superseded = () => hasEnded() || signal.aborted;
    function current(text: string) {
      if (superseded()) throw new Error("The copy was cancelled.");
      return text;
    }
    try {
      const value = typeof source === "string" ? source : api.prompt(source, signal).then((p) => p.body);
      if (typeof value !== "string" && typeof ClipboardItem !== "undefined" && navigator.clipboard?.write) {
        // Safari needs the write to start inside the original user gesture.
        const payload = value.then((text) => new Blob([current(text)], { type: "text/plain" }));
        // Permission can be denied before the browser even reads the payload.
        void payload.catch(() => {});
        await navigator.clipboard.write([new ClipboardItem({ "text/plain": payload })]);
      } else {
        await navigator.clipboard.writeText(current(await value));
      }
      if (superseded()) return false;
      notify(message);
      return true;
    } catch {
      if (!superseded())
        setAlert({ message: "Copy failed. Check the connection and clipboard permissions." });
      return false;
    } finally {
      request.abort();
      if (copyRequest.current === request) copyRequest.current = null;
    }
  };
  function signOut() {
    setConfirmation({
      title: "Sign Out?",
      message: unsaved
        ? "Signing out discards the drafts kept in this browser. Save your edits first if you want to keep them."
        : "You’ll need your email and password to open this workspace again.",
      action: unsaved ? "Discard Drafts and Sign Out" : "Sign Out",
      destructive: unsaved,
      run: async () => {
        setBusy(true);
        try {
          await disconnect();
        } catch {
          setAlert({ message: "Couldn’t sign out. Reconnect and try again.", retry: signOut });
          setBusy(false);
        }
      },
    });
  }
  const savedView = options.data?.saved_filters.find(
    (v) => v.id === savedId && sameFilters(v.filters as Filters, visibleFilters),
  );
  const side: SidebarProps = {
    savedId: savedView?.id,
    email,
    section,
    navigate,
    options: options.data,
    palette: () => {
      setPalette(true);
      setDrawer(false);
    },
    toggle: () => (drawer ? setDrawer(false) : setCollapsed(true)),
    saved: openSaved,
    rename: (item) => edit(startDraft("saved_filters", { item })),
    updateFilters: (item) => {
      if (
        !["projects", "favorites", "archive"].includes(section) ||
        drafts.some((draft) => draft.id === item.id) ||
        sameFilters(item.filters as Filters, visibleFilters)
      )
        return;
      return () => edit(startDraft("saved_filters", { item, values: { filters: visibleFilters } }));
    },
    drafts: drafts.map((d) => ({
      id: d.id,
      title: String(
        d.values.name ||
          d.values.label ||
          d.values.title ||
          (d.contextName ? d.title + " · " + d.contextName : d.title),
      ),
    })),
    restore: (id) => {
      setActive(id);
      setDrawer(false);
    },
    remove: (s) => {
      setDrawer(false);
      change(mutation("saved_filters", s.id, null, s.revision, {}, true), {
        title: "Remove Saved View?",
        message: "Removing “" + s.name + "” leaves your projects intact.",
        action: "Remove View",
        destructive: true,
      });
    },
  };
  const actions: CommandItem[] = [];
  const current = detail.data;
  if (current) {
    actions.push({ label: "Copy Handoff", icon: Clipboard, run: () => setPreview(current) });
    if (current.prompts.length)
      actions.push({
        label: "Copy Prompt",
        icon: Copy,
        run: () => void copy(current.prompts[0], "Prompt copied"),
      });
    actions.push(
      {
        label: "Edit Project",
        icon: Pencil,
        run: () => edit(startDraft("projects", { item: current.project })),
      },
      { label: "Add Note", icon: FileText, run: () => edit(startDraft("notes", { detail: current })) },
    );
  }
  for (const item of options.data?.saved_filters ?? [])
    actions.push({
      key: item.id,
      label: item.name,
      detail: "Saved view",
      scope: "Views",
      icon: Bookmark,
      run: () => openSaved(item),
      rename: () => side.rename(item),
    });
  for (const draft of side.drafts)
    actions.push({
      key: "draft-" + draft.id,
      label: draft.title,
      detail: "Kept draft",
      scope: "Drafts",
      icon: Pencil,
      run: () => side.restore(draft.id),
    });
  const selection = {
    select: pick,
    selectRelease: (item: QueueItem) => pick(item.project_id, item.id),
    editRelease: (item: QueueItem) =>
      edit({
        ...startDraft("releases", { item }),
        parent: item.project_id,
        contextName: item.project_name,
      }),
    selectedRelease:
      route.release ??
      (!project && isNarrow && lastSelection?.section === section ? lastSelection.release : undefined),
    selected: route.release
      ? undefined
      : (project ??
        (isNarrow && lastSelection?.section === section && !lastSelection.release
          ? lastSelection.id
          : undefined)),
  };
  const closeDetail = () => go({ section }, { replace: true });
  return (
    <div className={"shell" + (collapsed ? " collapsed" : "") + (project ? " with-detail" : "")}>
      <PageTitle route={route} />
      <button className="skip-link" onClick={() => (project ? detailPane : library).current?.focus()}>
        Skip to {project ? "Project" : "Workspace"}
      </button>
      {!collapsed && <Sidebar {...side} />}
      <main className="main">
        {!isOnline && (
          <div className="offline" role="status">
            <WifiOff /> Offline · Drafts are kept here. Reconnect to save.
          </div>
        )}
        {alert && (
          <div className="alert-row">
            <Notice retry={alert.retry}>{alert.message}</Notice>
            <IconButton title="Dismiss Error" icon={X} onClick={() => setAlert(undefined)} />
          </div>
        )}
        {options.isError && !alert && isOnline && (
          <Notice retry={() => void refresh(true)}>Some workspace data couldn’t be refreshed.</Notice>
        )}
        <div className="panes">
          <div
            className="library"
            role="region"
            aria-label={pages[section]}
            ref={library}
            tabIndex={-1}
            inert={!!project && isNarrow}
          >
            <div className="toolbar">
              <IconButton
                {...opensDialog}
                title="Open Sidebar"
                icon={Menu}
                className="icon ghost menu"
                onClick={() => setDrawer(true)}
              />
              {collapsed && (
                <IconButton
                  title="Expand Sidebar"
                  icon={PanelLeftOpen}
                  className="icon ghost expand"
                  onClick={() => setCollapsed(false)}
                />
              )}
              <h1>{pages[section]}</h1>
              {savedView && (
                <span className="view-name truncate" title={savedView.name}>
                  <Bookmark />
                  {savedView.name}
                </span>
              )}
              <div className="line ml-auto">
                <IconButton
                  title="Refresh"
                  className={"icon ghost " + (fetching ? "rotating" : "")}
                  icon={RefreshCw}
                  onClick={() => void refresh(true)}
                />
                {section !== "settings" && (
                  <button {...opensDialog} className="primary" onClick={capture}>
                    <Plus />
                    New Project
                  </button>
                )}
              </div>
            </div>
            {section === "home" ? (
              <Home
                {...selection}
                navigate={navigate}
                capture={capture}
                openTargets={openTargets}
                selectTarget={(id) => pick(id, undefined, true)}
              />
            ) : section === "settings" ? (
              <Settings
                email={email}
                owner={owner}
                occupied={Boolean(
                  options.data?.active || options.data?.archived || options.data?.saved_filters.length,
                )}
                refresh={() => void refresh(true)}
                logout={signOut}
                busy={busy}
                hasEnded={hasEnded}
              />
            ) : section === "queue" ? (
              <Publishing
                {...selection}
                filters={queueFilters}
                change={setQueueFilters}
                openProjects={() => navigate("projects")}
              />
            ) : (
              <Library
                {...selection}
                filters={visibleFilters}
                options={options.data}
                change={(value) => {
                  setSavedId(undefined);
                  setFilters(value);
                  setOffset(0);
                  if (value.archived !== undefined && value.favorite !== undefined) {
                    const next = value.archived ? "archive" : value.favorite ? "favorites" : "projects";
                    if (next !== section) go({ section: next }, { focus: false });
                  }
                }}
                offset={offset}
                paginate={(n) => {
                  setOffset(n);
                  library.current?.scrollTo({ top: 0 });
                }}
                sort={sort}
                desc={desc}
                order={(s, d) => {
                  setSort(s);
                  setDesc(d);
                  setOffset(0);
                }}
                save={() => edit(startDraft("saved_filters", { filters: visibleFilters }))}
                capture={capture}
              />
            )}
          </div>
          {project && (
            <div
              className="detail"
              role="region"
              aria-label="Project Details"
              ref={detailPane}
              tabIndex={-1}
            >
              {detail.isError && (
                <Notice retry={() => void detail.refetch()}>{explain(detail.error)}</Notice>
              )}
              {current ? (
                <ProjectView
                  key={project + (route.release ?? "") + reopened}
                  release={route.release}
                  detail={current}
                  back={closeDetail}
                  edit={edit}
                  change={change}
                  copy={copy}
                  cancelCopy={cancelCopy}
                  openHandoff={() => setPreview(current)}
                  busy={busy}
                />
              ) : detail.isPending ? (
                <Pending title="Loading Project" />
              ) : (
                <Empty
                  title="Project Unavailable"
                  body="Check your account or refresh your workspace."
                  action={<button onClick={closeDetail}>Back to List</button>}
                />
              )}
            </div>
          )}
        </div>
      </main>
      {drawer && (
        <Modal className="drawer" title="Workspace Navigation" close={() => setDrawer(false)}>
          <Sidebar {...side} />
        </Modal>
      )}
      {palette && (
        <Palette
          close={() => setPalette(false)}
          navigate={navigate}
          capture={capture}
          extras={actions}
          jump={jump}
          openRelease={openRelease}
        />
      )}
      {activeDraft && (
        <Editor
          draft={activeDraft}
          key={activeDraft.id}
          update={(next) => {
            setDrafts((all) => all.map((d) => (d.id === active ? next : d)));
            if (next.id !== active) setActive(next.id);
          }}
          options={options.data}
          close={closeEditor}
          commit={save}
        />
      )}
      {preview && (
        <HandoffModal
          hasEnded={hasEnded}
          detail={preview}
          close={() => setPreview(undefined)}
          copy={copy}
        />
      )}
      {confirmation && (
        <ConfirmDialog
          {...confirmation}
          cancel={() => setConfirmation(undefined)}
          confirm={() => {
            setConfirmation(undefined);
            confirmation.run();
          }}
        />
      )}
      {toast && (
        <div className="toast" role="status">
          <CheckCircle2 />
          {toast}
        </div>
      )}
    </div>
  );
}
