"use client";
import * as Popover from "@radix-ui/react-popover";
import { useQuery } from "@tanstack/react-query";
import { useEffect, useId, useRef, useState, type Ref } from "react";
import {
  Flag,
  Pencil,
  ArrowDown,
  ArrowUp,
  BookmarkPlus,
  CalendarDays,
  ChevronLeft,
  ChevronRight,
  ListFilter,
  Plus,
  Send,
  Search,
  SearchX,
  Star,
  X,
} from "lucide-react";
import { api, explain } from "@/lib/client";
import {
  dimensions,
  searchFilters,
  hasRelativeTarget,
  multipleWords,
  plannedLabel,
  emptyQueueFilters,
  queueResults,
  repositoryLink,
  isUpcoming,
  scheduleFilters,
  publication,
  dateLabel,
  suggestions,
  toggleValue,
  unique,
  type Dimension,
  type Filters,
  type QueueItem,
  type QueueFilters,
  type WorkspaceOptions,
} from "@/lib/domain";
import { release_state, visibility } from "@/lib/database";
import {
  Activity,
  Empty,
  External,
  IconButton,
  KindIcon,
  Notice,
  Pending,
  Status,
  opensDialog,
  useLocalDay,
  TargetDate,
} from "./ui";

export type Selection = {
  selected?: string;
  selectedRelease?: string;
  select: (id: string) => void;
  selectRelease: (item: QueueItem) => void;
  editRelease: (item: QueueItem) => void;
};

export function useQueue() {
  return useQuery({ queryKey: ["queue"], queryFn: api.queue });
}

function QueueRow({
  item,
  selectedRelease,
  selectRelease,
  editRelease,
  day,
  showState = false,
}: Selection & { item: QueueItem; day: string; showState?: boolean }) {
  const destination = repositoryLink(item);
  const finished = !isUpcoming(item);
  const date = finished ? (item.actual_date ?? item.planned_date) : item.planned_date;
  const overdue = !finished && !!date && date < day;
  const title = [item.label, item.format, item.version].filter(Boolean).join(" · ");
  return (
    <div className={"queue-row " + (selectedRelease === item.id ? "selected" : "")}>
      <button
        className="release-open"
        data-project={item.project_id}
        data-release={item.id}
        aria-pressed={selectedRelease === item.id}
        onClick={() => selectRelease(item)}
      >
        <span
          className={"release-date" + (overdue ? " amber" : "")}
          title={
            date ? (finished && item.actual_date ? "Released " : "Planned ") + dateLabel(date) : "Undated"
          }
        >
          <CalendarDays />
          <span>
            {plannedLabel(date, day)}
            {overdue && <small>Overdue</small>}
          </span>
        </span>
        <span className="row-main">
          <strong title={title}>{title}</strong>
          <span title={item.project_name}>{item.project_name}</span>
          {showState && <Status value={item.state} />}
          {destination && <small className="destination">{destination}</small>}
        </span>
        <span className="queue-channel">
          <span className="truncate" title={item.channel}>
            {item.channel}
          </span>
          <small>{item.visibility}</small>
        </span>
        <ChevronRight className="trail" />
      </button>
      <div className="queue-actions">
        {item.resolved_url && (
          <External url={item.resolved_url}>
            <span className="sr-only">
              Open {destination ? destination + " for " : ""}
              {title} · {item.project_name}
            </span>
          </External>
        )}
        <IconButton
          {...opensDialog}
          title={["Edit Release", title, item.project_name].join(" · ")}
          icon={Pencil}
          onClick={() => editRelease(item)}
        />
      </div>
    </div>
  );
}

const keys = Object.keys(dimensions) as Dimension[];
type FilterProps = { filters: Filters; change: (filters: Filters) => void; options?: WorkspaceOptions };
function FilterMenu({
  filters,
  change,
  options,
  trigger,
}: FilterProps & { trigger: Ref<HTMLButtonElement> }) {
  const [search, setSearch] = useState("");
  const count = keys.reduce((n, k) => n + (filters[k]?.length ?? 0), 0);
  const term = search.trim().toLowerCase();
  const workspace = "workspace archived favorites".includes(term);
  const groups = keys
    .map((k) => ({
      k,
      items: unique([...suggestions(options, k), ...(filters[k] ?? [])]).filter((v) =>
        (dimensions[k] + " " + v).toLowerCase().includes(term),
      ),
    }))
    .filter((group) => group.items.length);
  const hasValues = count > 0 || filters.archived || filters.favorite;
  return (
    <Popover.Root
      onOpenChange={(open) => {
        if (!open) setSearch("");
      }}
    >
      <Popover.Trigger asChild>
        <button ref={trigger} className={hasValues ? "active-filter" : ""}>
          <ListFilter /> Filters {count > 0 && <span className="filter-count">{count}</span>}
        </button>
      </Popover.Trigger>
      <Popover.Portal>
        <Popover.Content
          className="filter-menu"
          sideOffset={8}
          collisionPadding={12}
          align="end"
          aria-label="Filter Projects"
          onCloseAutoFocus={(event) => {
            // The popover restores focus after unmount. Let a newer focus
            // decision stand, including a quick move to the remaining filter.
            const active = document.activeElement;
            if (active && active !== document.body && !(event.target as HTMLElement).contains(active)) {
              event.preventDefault();
            }
          }}
          onOpenAutoFocus={(event) => {
            const field = (event.target as HTMLElement).querySelector<HTMLInputElement>(
              'input[type="search"]',
            );
            if (field) {
              event.preventDefault();
              field.focus();
            }
          }}
        >
          <header>
            <h3>Filter Projects</h3>
            <Popover.Close asChild>
              <button className="icon ghost" aria-label="Close Filters">
                <X />
              </button>
            </Popover.Close>
          </header>
          <input
            type="search"
            placeholder="Find a filter…"
            aria-label="Find a filter"
            value={search}
            onChange={(e) => setSearch(e.target.value)}
          />
          <div className="filter-options">
            {!workspace && !groups.length && (
              <p className="filter-empty" role="status">
                No matching filters. Try a status, tool or tag.
              </p>
            )}
            {workspace && (
              <fieldset>
                <legend>Workspace</legend>
                <label className="checkbox">
                  <input
                    type="checkbox"
                    checked={!!filters.archived}
                    onChange={(e) => change({ ...filters, archived: e.target.checked })}
                  />{" "}
                  Archived
                </label>
                <label className="checkbox">
                  <input
                    type="checkbox"
                    checked={!!filters.favorite}
                    onChange={(e) => change({ ...filters, favorite: e.target.checked })}
                  />{" "}
                  Favorites
                </label>
              </fieldset>
            )}
            {groups.map(({ k, items }) => {
              return (
                <fieldset key={k}>
                  <legend>{dimensions[k]}</legend>
                  {k === "target" && (
                    <small>Excludes completed and cancelled projects. The next 7 days include today.</small>
                  )}
                  {items.map((value) => (
                    <label key={value} className="checkbox">
                      <input
                        type="checkbox"
                        checked={filters[k]?.some((v) => v.toLowerCase() === value.toLowerCase()) ?? false}
                        onChange={() => change(toggleValue(filters, k, value))}
                      />
                      {value}
                    </label>
                  ))}
                </fieldset>
              );
            })}
          </div>
          <footer>
            <button className="quiet" onClick={() => change({ archived: false, favorite: false })}>
              Clear All
            </button>
            <Popover.Close asChild>
              <button className="primary">Done</button>
            </Popover.Close>
          </footer>
        </Popover.Content>
      </Popover.Portal>
    </Popover.Root>
  );
}

const sortChoices = {
  name: "Name",
  status: "Status",
  kind: "Kind",
  stack: "Stack",
  publication: "Publication",
  activity: "Activity",
  date: "Project Date",
  priority: "Priority",
  target: "Target Date",
};
export type Sort = keyof typeof sortChoices;
const columns = (Object.keys(sortChoices) as Sort[]).slice(0, 6);

type ProjectProps = Selection &
  FilterProps & {
    sort: Sort;
    desc: boolean;
    offset: number;
    order: (field: Sort, desc: boolean) => void;
    paginate: (offset: number) => void;
    save: () => void;
    capture: () => void;
  };

export function Library({
  filters,
  options,
  change,
  sort,
  desc,
  order,
  offset,
  paginate,
  save,
  capture,
  selected,
  select,
}: ProjectProps) {
  const [query, setQuery] = useState(filters.query ?? "");
  const filterTrigger = useRef<HTMLButtonElement>(null);
  const resultCount = useRef<HTMLSpanElement>(null);
  const firstRow = useRef<HTMLButtonElement>(null);
  const requestedPage = useRef<number | null>(null);
  const sortSummary = useId();
  useEffect(() => {
    const timeout = setTimeout(() => setQuery(filters.query ?? ""), 180);
    return () => clearTimeout(timeout);
  }, [filters.query]);
  const effective = { ...filters, query };
  const day = useLocalDay();
  const targetDay = hasRelativeTarget(filters) ? day : undefined;
  const results = useQuery({
    queryKey: ["projects", effective, sort, desc, offset, targetDay],
    queryFn: ({ signal }) => api.projects(effective, sort, desc, offset, 40, signal, targetDay),
    gcTime: query ? 0 : undefined,
    enabled: targetDay !== "" && query === (filters.query ?? ""),
    // Preserve matching row elements and scroll position across a debounced search.
    // Don't show another section or page while changing scopes.
    placeholderData: (previous, source) => {
      const prior = source?.queryKey[1] as Filters | undefined;
      return prior?.archived === filters.archived &&
        prior?.favorite === filters.favorite &&
        source?.queryKey[4] === offset &&
        source.queryKey[5] === targetDay
        ? previous
        : undefined;
    },
  });
  const total = results.data?.total ?? 0;
  const pending = query !== (filters.query ?? "") || results.isPending || results.isPlaceholderData;
  // Archiving the last item on a page can make its offset invalid. Only
  // move after the server confirms the count for this exact search.
  const lastPage = Math.max(0, Math.floor((total - 1) / 40) * 40);
  const stranded =
    !pending &&
    results.isSuccess &&
    !results.isFetching &&
    offset > lastPage &&
    results.data.items.length === 0;
  useEffect(() => {
    if (stranded) paginate(lastPage);
  }, [stranded, lastPage, paginate]);
  const submitted = useRef<HTMLInputElement | null>(null);
  const first = results.data?.items[0];
  useEffect(() => {
    if (pending || !submitted.current) return;
    const field = submitted.current;
    submitted.current = null;
    if (first && field === document.activeElement) select(first.id);
  }, [pending, first, select]);
  // The footer disappears while the next page loads. Hold focus on the
  // running count and continue to the first row only if the user stayed there.
  function showPage(next: number) {
    requestedPage.current = next;
    resultCount.current?.focus({ preventScroll: true });
    paginate(next);
  }
  useEffect(() => {
    if (pending || requestedPage.current === null) return;
    if (requestedPage.current === offset && document.activeElement === resultCount.current && !stranded) {
      firstRow.current?.focus();
    }
    requestedPage.current = null;
  }, [pending, offset, stranded]);

  function removeFilter(button: HTMLButtonElement, next: Filters) {
    const adjacent = [button.nextElementSibling, button.previousElementSibling].find(
      (item): item is HTMLButtonElement =>
        item instanceof HTMLButtonElement && item.hasAttribute("data-filter"),
    );
    (adjacent ?? filterTrigger.current)?.focus();
    change(next);
  }
  function clearFilters() {
    filterTrigger.current?.focus();
    change({});
  }
  const active = keys.filter((k) => filters[k]?.length);
  const hasChips = active.length > 0 || !!(filters.archived && filters.favorite);
  const narrowed = !!(
    active.length ||
    filters.query ||
    filters.deep ||
    (filters.archived && filters.favorite)
  );
  return (
    <>
      <div className="library-controls">
        <div className="search-row">
          <label className="search">
            <Search />
            <input
              type="search"
              aria-label="Search Projects"
              placeholder="Find a project"
              title="Search projects, tools and tags"
              value={filters.query ?? ""}
              onChange={(e) => {
                submitted.current = null;
                change(searchFilters(e.target.value, filters));
              }}
              onBlur={() => {
                submitted.current = null;
              }}
              onKeyDown={(e) => {
                if (e.key !== "Enter" || e.nativeEvent.isComposing) return;
                e.preventDefault();
                if (pending) submitted.current = e.currentTarget;
                else if (first) select(first.id);
              }}
            />
          </label>
          <FilterMenu filters={filters} options={options} change={change} trigger={filterTrigger} />
          <button {...opensDialog} onClick={save} aria-label="Save View" title="Save View">
            <BookmarkPlus />
            <span className="expanded-label">Save View</span>
          </button>
        </div>
        <div className="line wrap option-row">
          <label className="checkbox">
            <input
              type="checkbox"
              checked={filters.deep ?? false}
              onChange={(e) => change({ ...filters, deep: e.target.checked })}
            />{" "}
            Search Notes & Prompts
          </label>
          {multipleWords(filters.query) && (
            <label className="checkbox" title="Match these words together, in the order entered">
              <input
                type="checkbox"
                checked={!filters.words}
                onChange={(e) => change({ ...filters, words: !e.target.checked })}
              />
              Exact Phrase
            </label>
          )}
          <div className="line tight ml-auto sort-controls">
            <span
              className="match-count"
              role="status"
              aria-atomic="true"
              ref={resultCount}
              tabIndex={-1}
              onBlur={() => {
                requestedPage.current = null;
              }}
            >
              {pending
                ? "Searching…"
                : results.data && (
                    <>
                      {total === 1 ? "1 project" : total + " projects"}
                      <span className="sr-only" id={sortSummary}>
                        {total > 40 && !stranded
                          ? " Page " + (1 + Math.floor(offset / 40)) + " of " + Math.ceil(total / 40) + "."
                          : ""}
                        {" Sorted by " + sortChoices[sort] + ", " + (desc ? "descending." : "ascending.")}
                      </span>
                    </>
                  )}
            </span>
            <select
              className="borderless"
              aria-label="Sort by"
              aria-describedby={!pending && results.data ? sortSummary : undefined}
              value={sort}
              onChange={(e) => order(e.target.value as Sort, e.target.value === "target" ? false : desc)}
            >
              {Object.entries(sortChoices).map(([k, label]) => (
                <option key={k} value={k}>
                  {label}
                </option>
              ))}
            </select>
            <IconButton
              title={desc ? "Sort Ascending" : "Sort Descending"}
              aria-describedby={!pending && results.data ? sortSummary : undefined}
              icon={desc ? ArrowDown : ArrowUp}
              onClick={() => order(sort, !desc)}
            />
          </div>
        </div>
        {hasChips && (
          <div className="line wrap chips" role="group" aria-label="Active filters">
            {filters.archived && filters.favorite && (
              <button
                data-filter
                aria-label="Remove filter · Favorites"
                onClick={(e) => removeFilter(e.currentTarget, { ...filters, favorite: false })}
              >
                Favorites <X />
              </button>
            )}
            {active.flatMap((key) =>
              filters[key]!.map((v) => (
                <button
                  key={key + v}
                  data-filter
                  aria-label={"Remove filter · " + dimensions[key] + " · " + v}
                  onClick={(e) => removeFilter(e.currentTarget, toggleValue(filters, key, v))}
                >
                  {dimensions[key]} · {v}
                  <X />
                </button>
              )),
            )}
            <button className="quiet" onClick={clearFilters}>
              Clear All
            </button>
          </div>
        )}
      </div>
      {results.isRefetchError && (
        <Notice retry={() => void results.refetch()}>
          Couldn’t refresh projects. Showing the last results.
        </Notice>
      )}
      {results.isError && !results.data ? (
        <Notice retry={() => void results.refetch()}>{explain(results.error)}</Notice>
      ) : results.isPending || stranded ? (
        <Pending />
      ) : !results.data.items.length ? (
        <Empty
          icon={SearchX}
          title={
            narrowed
              ? "No Matches"
              : filters.archived
                ? "Archive Is Empty"
                : filters.favorite
                  ? "No Favorites"
                  : "No Projects"
          }
          body={
            narrowed
              ? "Try fewer filters or include notes and prompts."
              : filters.archived
                ? "Archived projects will appear here."
                : filters.favorite
                  ? "Star a project to add it here."
                  : "Capture a name to get started."
          }
          action={
            offset > 0 ? (
              <button onClick={() => showPage(0)}>First Page</button>
            ) : narrowed ? (
              <button onClick={clearFilters}>Clear Filters</button>
            ) : (
              !filters.archived &&
              !filters.favorite && (
                <button {...opensDialog} onClick={capture}>
                  <Plus />
                  New Project
                </button>
              )
            )
          }
        />
      ) : (
        <div
          className="project-list"
          aria-busy={pending}
          onKeyDown={(e) => {
            if (
              pending ||
              e.metaKey ||
              e.altKey ||
              e.ctrlKey ||
              e.shiftKey ||
              !(e.target instanceof HTMLButtonElement) ||
              !e.target.hasAttribute("data-project")
            )
              return;
            const rows = Array.from(e.currentTarget.querySelectorAll<HTMLButtonElement>("[data-project]"));
            const index = rows.indexOf(e.target);
            const direction = e.key === "ArrowDown" ? 1 : e.key === "ArrowUp" ? -1 : 0;
            if (!direction) return;
            e.preventDefault();
            const row = rows[index + direction];
            if (row) {
              row.focus({ preventScroll: true });
              row.scrollIntoView({ block: "nearest" });
            }
          }}
        >
          <div className="project-grid headings">
            {columns.map((key) => (
              <button
                key={key}
                aria-describedby={key === sort && !pending ? sortSummary : undefined}
                className={"col-" + key}
                title={
                  key === sort
                    ? desc
                      ? "Sorted descending"
                      : "Sorted ascending"
                    : "Sort by " + sortChoices[key]
                }
                onClick={() => order(key, key === sort ? !desc : key === "activity")}
              >
                {sortChoices[key]}
                {key === sort && (desc ? <ArrowDown /> : <ArrowUp />)}
              </button>
            ))}
          </div>
          {results.data.items.map((p) => (
            <button
              key={p.id}
              ref={p === first ? firstRow : undefined}
              data-project={p.id}
              className="project-grid project-row"
              aria-pressed={p.id === selected}
              aria-disabled={pending || undefined}
              onClick={() => {
                if (!pending) select(p.id);
              }}
            >
              <span className="col-name line">
                <KindIcon kind={p.kind} />
                <span className="row-main">
                  <strong title={p.name}>
                    {p.name}
                    {p.favorite && <Star aria-label="Favorite" className="favorite" />}
                    {["High", "Urgent"].includes(p.priority) && (
                      <Flag
                        className="priority"
                        data-priority={p.priority}
                        aria-label={p.priority + " priority"}
                      />
                    )}
                  </strong>
                  <span title={p.next_action ?? p.description ?? undefined}>
                    {p.target_date && (
                      <>
                        <TargetDate project={p} />
                        {(p.next_action ?? p.description) && " · "}
                      </>
                    )}
                    {p.next_action ?? p.description ?? (!p.target_date && "No next action")}
                  </span>
                </span>
              </span>
              <span className="col-status">
                <Status value={p.status} />
              </span>
              <span className="col-kind" title={p.kind ?? undefined}>
                {p.kind ?? "—"}
              </span>
              <span className="col-stack" title={p.stack.join(", ")}>
                {p.stack.join(", ") || "—"}
              </span>
              <span
                className="col-publication"
                data-empty={!p.release_count || undefined}
                data-live={p.live_count > 0 || undefined}
                title={publication(p)}
              >
                {publication(p)}
              </span>
              <span className="col-activity">
                <Activity timestamp={p.last_activity_at} />
              </span>
            </button>
          ))}
          <footer className="line pagination">
            <span>
              {offset + 1}–{offset + results.data.items.length} of {total}
            </span>
            <IconButton
              title="Previous Page"
              icon={ChevronLeft}
              disabled={pending || !offset}
              onClick={() => showPage(offset - 40)}
            />
            <IconButton
              title="Next Page"
              icon={ChevronRight}
              disabled={pending || offset + 40 >= total}
              onClick={() => showPage(offset + 40)}
            />
          </footer>
        </div>
      )}
    </>
  );
}

export function Publishing({
  filters,
  change,
  openProjects,
  ...selection
}: Selection & { filters: QueueFilters; change: (next: QueueFilters) => void; openProjects: () => void }) {
  const queue = useQueue();
  const day = useLocalDay();
  const { query, channel, visibility: scope, state } = filters;
  if (queue.isPending) return <Pending title="Loading Releases" />;
  if (!queue.data) return <Notice retry={() => void queue.refetch()}>{explain(queue.error)}</Notice>;
  const { rows, counts } = queueResults(queue.data, filters, day);
  const byDate = filters.window !== "All dates";
  const filtering = !!(query || channel || scope || state || byDate);
  const channels = unique([channel, ...queue.data.map((r) => r.channel)]).sort((a, b) =>
    a.localeCompare(b),
  );
  return (
    <div className="publishing">
      <div className="queue-controls" role="search" aria-label="Publishing Queue">
        <label className="search">
          <Search />
          <input
            type="search"
            autoComplete="off"
            aria-label="Search Releases"
            placeholder="Find a release or project"
            title="Search by release, project, format, version, channel, state or visibility"
            value={query}
            onChange={(e) => change({ ...filters, query: e.target.value })}
            onKeyDown={(event) => {
              if (event.key === "Enter" && !event.nativeEvent.isComposing && rows.length) {
                event.preventDefault();
                selection.selectRelease(rows[0]);
              }
            }}
          />
        </label>
        <select
          aria-label="Filter Release State"
          value={state}
          onChange={(e) => change({ ...filters, state: e.target.value })}
        >
          <option value="">All States</option>
          {release_state.map((v) => (
            <option key={v}>{v}</option>
          ))}
        </select>
        <select
          aria-label="Filter Channel"
          value={channel}
          title={channel || "All Channels"}
          onChange={(e) => change({ ...filters, channel: e.target.value })}
        >
          <option value="">All Channels</option>
          {channels.map((v) => (
            <option key={v}>{v}</option>
          ))}
        </select>
        <select
          aria-label="Filter Visibility"
          value={scope}
          onChange={(e) => change({ ...filters, visibility: e.target.value })}
        >
          <option value="">Any Visibility</option>
          {visibility.map((v) => (
            <option key={v}>{v}</option>
          ))}
        </select>
        <div className="queue-result">
          {filtering && (
            <button className="quiet" onClick={() => change(emptyQueueFilters)}>
              Clear
            </button>
          )}
          <span className="match-count" role="status">
            {rows.length === 1 ? "1 release" : rows.length + " releases"}
          </span>
        </div>
      </div>
      {queue.data.length > 0 && (
        <div className="queue-dates" role="group" aria-label="Release schedule">
          {scheduleFilters.map((window) => (
            <button
              key={window}
              aria-pressed={filters.window === window}
              aria-label={`${window}, ${counts[window]} ${counts[window] === 1 ? "release" : "releases"}`}
              title={
                window === "Next 7 days"
                  ? "Unfinished releases due today or in the next six days"
                  : window === "Upcoming"
                    ? "All planned and ready releases, earliest date first"
                    : window === "All dates"
                      ? "All releases, grouped by state"
                      : "Planned and ready releases · " + window
              }
              onClick={() => change({ ...filters, window })}
            >
              {window} <span>{counts[window]}</span>
            </button>
          ))}
        </div>
      )}
      {queue.isRefetchError && (
        <Notice retry={() => void queue.refetch()}>
          Couldn’t refresh the queue. Showing the last releases.
        </Notice>
      )}
      {!rows.length && (
        <Empty
          icon={Send}
          title={queue.data.length ? "No Matching Releases" : "No Releases Yet"}
          action={!queue.data.length && <button onClick={openProjects}>Open Projects</button>}
          body={
            queue.data.length
              ? byDate && (state === "Live" || state === "Retired")
                ? "Choose All dates to see live and retired releases."
                : "Try a different search or clear the filters."
              : "Add a release inside a project. This queue only tracks publication state."
          }
        />
      )}
      {byDate
        ? rows.map((item) => <QueueRow key={item.id} item={item} day={day} showState {...selection} />)
        : release_state.map((state) => {
            const items = rows.filter((r) => r.state === state);
            return items.length ? (
              <section key={state}>
                <header className="group">
                  <h2>
                    <Status value={state} /> <span className="count">{items.length}</span>
                  </h2>
                </header>
                {items.map((r) => (
                  <QueueRow key={r.id} item={r} day={day} {...selection} />
                ))}
              </section>
            ) : null;
          })}
    </div>
  );
}
