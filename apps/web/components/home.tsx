"use client";

import { useQuery } from "@tanstack/react-query";
import {
  ArrowRight,
  CalendarDays,
  ChevronRight,
  Clock3,
  CornerDownRight,
  FolderPlus,
  Target,
  Plus,
  Star,
} from "lucide-react";
import { api, explain } from "@/lib/client";
import { dateLabel, homeProjects, upcoming, type QueueItem, type Summary } from "@/lib/domain";
import {
  Activity,
  Empty,
  KindIcon,
  Notice,
  Pending,
  Status,
  TargetDate,
  opensDialog,
  useLocalDay,
} from "./ui";
import { useQueue, type Selection } from "./library";

type Props = Selection & {
  navigate: (page: "projects" | "favorites" | "queue") => void;
  capture: () => void;
  openTargets: () => void;
  selectTarget: (id: string) => void;
};

function ContinueProject({ item, selected, select }: Selection & { item: Summary }) {
  return (
    <button
      className="home-row continue-project"
      data-project={item.id}
      aria-pressed={selected === item.id}
      onClick={() => select(item.id)}
    >
      <span className="continue-top">
        <KindIcon kind={item.kind} />
        <span className="row-main">
          <strong>{item.name}</strong>
          <span className="continue-meta">
            <Status value={item.status} />
            {item.kind && <span className="truncate">{item.kind}</span>}
            {item.favorite && <Star className="favorite" aria-label="Favorite" />}
          </span>
        </span>
        <Activity timestamp={item.last_activity_at} />
      </span>
      <span className="continue-body">
        <span className="next-label">
          <CornerDownRight /> Next Action
        </span>
        <span className="line-clamp-3">
          {item.next_action ?? "Choose your next step when you open this project."}
        </span>
      </span>
      <span className="continue-bottom">
        <span className="resume-link">
          Resume Project <ArrowRight />
        </span>
        {item.target_date && (
          <small>
            <TargetDate project={item} />
          </small>
        )}
      </span>
    </button>
  );
}

function HomeRow({ item, selected, select }: Selection & { item: Summary }) {
  return (
    <button
      className="home-row"
      data-project={item.id}
      aria-pressed={selected === item.id}
      onClick={() => select(item.id)}
    >
      <KindIcon kind={item.kind} />
      <span className="row-main">
        <strong title={item.name}>{item.name}</strong>
        <span>{item.next_action ?? item.description ?? "No next action"}</span>
      </span>
      <span className="home-meta">
        <Status value={item.status} />
        <Activity timestamp={item.last_activity_at} />
      </span>
      <ChevronRight className="trail" />
    </button>
  );
}

function ScheduledRelease({ item, selectedRelease, selectRelease }: Selection & { item: QueueItem }) {
  const date = item.planned_date;
  const day = useLocalDay();
  const overdue = !!date && date < day;
  const [month, number] = dateLabel(date, false).split(" ");
  return (
    <button
      className="scheduled-release"
      aria-pressed={selectedRelease === item.id}
      data-project={item.project_id}
      data-release={item.id}
      onClick={() => selectRelease(item)}
    >
      <span
        className={"calendar-tile" + (date === day ? " due" : overdue ? " late" : "")}
        title={dateLabel(date)}
      >
        {date ? (
          <>
            <span>{month}</span>
            <strong>{number}</strong>
            {date.slice(0, 4) !== day.slice(0, 4) && <span>{date.slice(0, 4)}</span>}
          </>
        ) : (
          <>
            <CalendarDays />
            <span className="sr-only">Undated</span>
          </>
        )}
      </span>
      <span className="row-main">
        <strong>
          {item.label}
          {item.format && " · " + item.format}
        </strong>
        <span>{item.project_name}</span>
        <span className="schedule-meta">
          <Status value={item.state} />
          <span className="truncate">{item.channel}</span>
          {overdue && <span className="amber">Overdue</span>}
        </span>
      </span>
      <ChevronRight className="trail" />
    </button>
  );
}

export function Home({ navigate, capture, openTargets, selectTarget, ...selection }: Props) {
  const favorites = useQuery({
    queryKey: ["home", "favorites"],
    queryFn: ({ signal }) => api.projects({ favorite: true }, "activity", true, 0, 5, signal),
  });
  const recent = useQuery({
    queryKey: ["home", "recent"],
    queryFn: ({ signal }) => api.projects({}, "activity", true, 0, 8, signal),
  });
  const targets = useQuery({
    queryKey: ["home", "targets"],
    queryFn: ({ signal }) => api.projects({ target: ["Open targets"] }, "target", false, 0, 3, signal),
  });
  const queue = useQueue();
  const soon = upcoming(queue.data ?? []).slice(0, 5);
  if (recent.isPending) return <Pending />;
  if (!recent.data) return <Notice retry={() => void recent.refetch()}>{explain(recent.error)}</Notice>;
  const { featured, starred, others } = homeProjects(recent.data.items, favorites.data?.items ?? []);
  const failed = [recent, favorites, targets, queue].filter((query) => query.isRefetchError);
  const refreshNotice = failed.length > 0 && (
    <Notice retry={() => failed.forEach((query) => void query.refetch())}>
      Couldn’t refresh{" "}
      {failed
        .map((query) =>
          query === recent
            ? "recent projects"
            : query === favorites
              ? "favorites"
              : query === targets
                ? "targets"
                : "releases",
        )
        .join(", ")}
      . Showing the last results.
    </Notice>
  );
  if (!featured && recent.isRefetchError) return refreshNotice;
  if (!featured)
    return (
      <Empty
        icon={FolderPlus}
        title="Start Your Workspace"
        body="Capture a project with just a name. Add the next step, your original conversation or a prompt when you’re ready."
        action={
          <button {...opensDialog} className="primary" onClick={capture}>
            <Plus /> New Project
          </button>
        }
      />
    );

  return (
    <div className="home">
      <div className="home-projects">
        {refreshNotice}
        <ContinueProject item={featured} {...selection} />
        {(!favorites.data || starred.length > 0 || !featured.favorite) && (
          <section className="home-stars">
            <header className="group">
              <h2>
                <Star /> Favorites
              </h2>
              <button className="quiet" onClick={() => navigate("favorites")}>
                View All <ArrowRight />
              </button>
            </header>
            {favorites.isPending ? (
              <Pending />
            ) : !favorites.data ? (
              <Notice retry={() => void favorites.refetch()}>Couldn’t load favorites.</Notice>
            ) : starred.length ? (
              starred.map((p) => <HomeRow key={p.id} item={p} {...selection} />)
            ) : (
              <p className="home-hint">Star a project to keep it here.</p>
            )}
          </section>
        )}
        {others.length > 0 && (
          <section>
            <header className="group">
              <h2>
                <Clock3 /> Recently Active
              </h2>
              <button className="quiet" onClick={() => navigate("projects")}>
                All Projects <ArrowRight />
              </button>
            </header>
            {others.map((p) => (
              <HomeRow key={p.id} item={p} {...selection} />
            ))}
          </section>
        )}
      </div>
      <div className="schedule">
        {targets.isLoadingError && (
          <Notice retry={() => void targets.refetch()}>Couldn’t load project targets.</Notice>
        )}
        {!!targets.data?.items.length && (
          <section className="home-targets">
            <header className="group">
              <h2>
                <Target /> Project Targets
              </h2>
              <button className="quiet" onClick={openTargets}>
                View Targets <ArrowRight />
              </button>
            </header>
            {targets.data.items.map((item) => (
              <button
                className="target-row"
                key={item.id}
                data-target={item.id}
                aria-pressed={selection.selected === item.id}
                onClick={() => selectTarget(item.id)}
              >
                <strong title={item.name}>{item.name}</strong>
                <TargetDate project={item} format="home" />
                <ChevronRight className="trail" />
              </button>
            ))}
          </section>
        )}
        <section>
          <header className="group">
            <h2>
              <CalendarDays /> Upcoming Releases
            </h2>
            <button className="quiet" onClick={() => navigate("queue")}>
              Open Queue <ArrowRight />
            </button>
          </header>
          {queue.isPending ? (
            <Pending title="Loading Releases" />
          ) : !queue.data ? (
            <Notice retry={() => void queue.refetch()}>Couldn’t load releases.</Notice>
          ) : soon.length ? (
            soon.map((item) => <ScheduledRelease item={item} key={item.id} {...selection} />)
          ) : (
            <p className="home-hint">
              Planned and ready releases will appear here. Add one from a project’s Releases section.
            </p>
          )}
        </section>
      </div>
    </div>
  );
}
