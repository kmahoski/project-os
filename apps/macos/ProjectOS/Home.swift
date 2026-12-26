import SwiftUI

struct HomeView: View {
    @Environment(Workspace.self) private var model

    private var projects: HomeProjects {
        HomeProjects(recent: model.recent, favorites: model.favorites)
    }

    private var upcoming: [QueueItem] {
        model.queue.filter(\.release.isUpcoming).sorted { Release.earlier($0.release, $1.release) }
    }

    var body: some View {
        if let first = projects.featured {
            GeometryReader { proxy in
                let wide = proxy.size.width >= 870
                let compact = proxy.size.width < 420
                ScrollView {
                    let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 28)) :
                        AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                    layout {
                        VStack(alignment: .leading, spacing: 24) {
                            ResumeSpotlight(item: first, compact: compact)
                            if !projects.starred.isEmpty || !first.project.favorite {
                                group("Favorites", symbol: "star.fill", show: { model.navigate(.favorites) }) {
                                    if projects.starred.isEmpty {
                                        hint(model.unavailable
                                            .contains(.favorites) ? "Refresh to load favorites." :
                                            "Star a project to keep it here.")
                                    }
                                    ForEach(projects.starred) { item in ProjectRow(item: item, compact: compact) }
                                }
                            }
                            if !projects.others.isEmpty {
                                group("Recently Active", symbol: "clock", show: { model.navigate(.projects) }) {
                                    ForEach(projects.others) { item in ProjectRow(item: item, compact: compact) }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 24) {
                            if !model.targets.isEmpty {
                                group(
                                    "Project Targets",
                                    symbol: "target",
                                    action: "View Targets",
                                    show: model.openTargets
                                ) {
                                    ForEach(model.targets) { item in
                                        TargetRow(item: item)
                                    }
                                }
                            }
                            group(
                                "Upcoming Releases",
                                symbol: "calendar",
                                action: "Open Queue",
                                show: { model.navigate(.queue) }
                            ) {
                                if upcoming.isEmpty {
                                    hint(model.unavailable.contains(.releases) ? "Refresh to load releases." :
                                        "Add a planned or ready release from a project’s Releases section.")
                                }
                                TimelineView(.everyMinute) { context in
                                    ForEach(upcoming.prefix(5)) { item in
                                        ReleaseRow(item: item, scheduled: true, today: Day.string(context.date))
                                    }
                                }
                            }
                        }
                        .frame(width: wide ? min(365, proxy.size.width * 0.35) : nil, alignment: .topLeading)
                    }
                    .frame(maxWidth: 1150, alignment: .topLeading)
                    .padding(wide ? 28 : 16)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        } else if model.refreshing {
            ProgressView("Opening Projects…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.unavailable.contains(.recent) {
            ContentUnavailableView("Workspace Unavailable", systemImage: "wifi.exclamationmark",
                                   description: Text("Check your connection and refresh to load your projects."))
        } else {
            ContentUnavailableView {
                Label("Start Your Workspace", systemImage: "folder.badge.plus")
            } description: {
                Text("Capture a project name and add details when you’re ready.")
            } actions: {
                Button("New Project…") { model.edit(Draft(.projects)) }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func hint(_ value: String) -> some View {
        Text(value).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8).padding(.vertical, 10)
    }

    private func group(
        _ title: String,
        symbol: String,
        action: String = "View All",
        show: @escaping () -> Void,
        @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(symbol == "star.fill" ? Color.orange : .secondary)
                    .accessibilityHidden(true)
                Text(title).font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader).lineLimit(1).minimumScaleFactor(0.88)
                Spacer(minLength: 6)
                Button(action: show) {
                    ViewThatFits(in: .horizontal) {
                        Text(action).fixedSize()
                        Image(systemName: "chevron.right").font(.callout)
                    }
                }.buttonStyle(.link).help(action == "View All" ? "Show " + title : action)
                    .accessibilityLabel(action == "View All" ? "Show " + title : action)
            }.padding(.horizontal, 8).padding(.bottom, 8)
            Divider()
            rows()
        }
    }
}

private struct TargetRow: View {
    @Environment(Workspace.self) private var model
    @State private var hovered = false
    let item: Summary

    var body: some View {
        Button {
            model.select(item.id)
            model.tab = .resume
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: item.project.name).fontWeight(.medium).lineLimit(2)
                    .multilineTextAlignment(.leading).help(item.project.name)
                Spacer(minLength: 0)
                ProjectTarget(project: item.project, format: .home).font(.callout).fixedSize()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.padding(8).frame(minHeight: 38)
                .background(
                    model.selected == item.id && model.selectedRelease == nil ? Color.accentColor.opacity(0.13) :
                        hovered ? Color.secondary.opacity(0.07) : .clear,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .contextMenu { ProjectMenu(p: item.project) }
    }
}

private struct ResumeSpotlight: View {
    @Environment(Workspace.self) private var model
    @State private var hovered = false
    let item: Summary
    let compact: Bool
    private var project: Project {
        item.project
    }

    private var selected: Bool {
        model.selected == item.id && model.selectedRelease == nil
    }

    var body: some View {
        Button {
            model.select(project.id)
            model.tab = .resume
        } label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 10) {
                    KindMark(kind: project.kind)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: project.name).font(.title2.weight(.semibold))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(project.name)
                        HStack(spacing: 8) {
                            StatusLabel(value: project.status.rawValue)
                            if let kind = project.kind {
                                Text(kind).lineLimit(1).foregroundStyle(.secondary).font(.callout)
                            }
                            if project.favorite {
                                Image(systemName: "star.fill").foregroundStyle(.orange)
                                    .font(.caption).accessibilityLabel("Favorite")
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if !compact, let date = Day.event(project.last_activity_at) {
                        ActivityTime(date: date).font(.caption).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Label("Next Action", systemImage: "arrow.turn.down.right").font(.callout.weight(.semibold))
                        .foregroundStyle(.indigo)
                    Text(project.next_action ?? "Choose your next step when you open this project.")
                        .font(.system(size: 14, weight: .medium)).lineSpacing(2)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    HStack(spacing: 6) {
                        Text("Resume Project").fontWeight(.semibold)
                        Image(systemName: "arrow.right").font(.callout)
                    }.foregroundStyle(.tint)
                    Spacer(minLength: 4)
                    if !compact, project.target_date != nil {
                        ProjectTarget(project: project).font(.callout)
                    }
                }
                if compact, project.target_date != nil {
                    ProjectTarget(project: project).font(.callout)
                }
            }.padding(compact ? 14 : 18)
                .background(
                    .indigo.opacity(hovered || selected ? 0.115 : 0.065),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.indigo.opacity(selected ? 0.46 : 0.16)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ResumeSpotlight")
        .onHover { hovered = $0 }
        .contextMenu { ProjectMenu(p: project) }
    }
}
