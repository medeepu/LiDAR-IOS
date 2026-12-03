import SwiftUI

/// Home: what's in progress and what needs attention, across every site on this phone.
struct HomeView: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var router: AppRouter
    @ObservedObject private var recents = RecentFloors.shared
    @ObservedObject private var settings = AppSettingsStore.shared

    @State private var showNew = false
    @State private var newName = ""
    @State private var storageBytes: Int?
    /// Paused or interrupted scans. Found by listing folders on disk, so it is refreshed when
    /// Home appears or the sites change, not on every redraw.
    @State private var toContinue: [(project: SiteProject, floor: Floor, info: ScanCheckpoint.Info)] = []

    private var issues: [SiteIssue] {
        store.activeProjects.flatMap { store.issues($0, requireMountPhoto: settings.settings.requireMountPhoto) }
            .filter { $0.kind != .notScanned && $0.kind != .unsavedDraft }
            .sorted { $0.kind.severity > $1.kind.severity }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header.reveal(0)

                NavigationLink(value: AppRoute.search) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.textDim)
                        Text("Search sites, floors, rooms, APs, MACs").font(Theme.body).foregroundStyle(Theme.textFaint)
                        Spacer()
                    }
                    .padding(.horizontal, 18).padding(.vertical, 14)
                    .liquidGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(TactileStyle(scale: 0.98))

                quickActions.reveal(2)

                if store.projects.isEmpty {
                    emptyState
                } else {
                    let drafts = DraftsView.drafts(store)
                    if !drafts.isEmpty {
                        SectionTitle(title: "Drafts", trailing: "\(drafts.count)")
                        VStack(spacing: 0) {
                            ForEach(Array(drafts.prefix(3).enumerated()), id: \.element.id) { i, d in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                NavigationLink(value: FloorRoute(projectId: d.projectId, floorId: d.floor.id)) { DraftRow(draft: d) }
                                    .buttonStyle(TactileStyle(scale: 0.98))
                            }
                            if drafts.count > 3 { seeAll(.drafts, "See all \(drafts.count) drafts") }
                        }
                        .softSurface(padding: 6)
                    }

                    if !toContinue.isEmpty {
                        SectionTitle(title: "Scans to continue", trailing: "\(toContinue.count)")
                        VStack(spacing: 0) {
                            ForEach(Array(toContinue.prefix(4).enumerated()), id: \.offset) { i, o in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                NavigationLink(value: FloorRoute(projectId: o.project.id, floorId: o.floor.id)) {
                                    HStack(spacing: 12) {
                                        Image(systemName: o.info.pause != nil ? "pause.circle.fill" : "exclamationmark.arrow.circlepath")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(o.info.pause != nil ? Theme.accent : Theme.warn).frame(width: 28)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(SiteHierarchy.floorLabel(o.floor, in: o.project)).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                                            Text("\(o.project.name) · \(o.info.rooms) room(s) · \(o.info.pause != nil ? "paused" : "interrupted") \(o.info.savedAt.formatted(.relative(presentation: .named)))")
                                                .font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 11)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(TactileStyle(scale: 0.98))
                            }
                        }
                        .softSurface(padding: 6)
                    }

                    let recent = recentFloors
                    if !recent.isEmpty {
                        HStack(alignment: .firstTextBaseline) {
                            Eyebrow("Recent floors")
                            Spacer()
                            if recents.entries.count > 4 {
                                NavigationLink(value: AppRoute.recents) {
                                    Text("See all").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                        .padding(.horizontal, 4).padding(.top, 8)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(recent.prefix(6), id: \.floor.id) { r in
                                    NavigationLink(value: FloorRoute(projectId: r.project.id, floorId: r.floor.id)) {
                                        RecentFloorCard(project: r.project, floor: r.floor, openedAt: r.openedAt)
                                    }
                                    .buttonStyle(TactileStyle())
                                }
                            }
                        }
                    }

                    let open = issues
                    SectionTitle(title: "Needs attention", trailing: open.isEmpty ? nil : "\(open.count)")
                    if open.isEmpty {
                        Label("Nothing open. Every wall is confirmed and every AP has an ID and a mount photo.", systemImage: "checkmark.seal.fill")
                            .font(Theme.caption).foregroundStyle(Theme.good)
                            .frame(maxWidth: .infinity, alignment: .leading).softSurface()
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(open.prefix(4).enumerated()), id: \.element.id) { i, issue in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                NavigationLink { IssueTarget.destination(issue) } label: { IssueRow(issue: issue) }
                                    .buttonStyle(TactileStyle(scale: 0.98))
                            }
                            if open.count > 4 { seeAll(.attention, "See all \(open.count)") }
                        }
                        .softSurface(padding: 6)
                    }

                    if !store.activeProjects.isEmpty {
                        // One card with dividers, like every other list on Home.
                        SectionTitle(title: "Sites", trailing: "\(store.activeProjects.count)")
                        VStack(spacing: 0) {
                            ForEach(Array(store.activeProjects.prefix(3).enumerated()), id: \.element.id) { i, p in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                Button { router.openSite(p.id) } label: { SiteRow(project: p) }
                                    .buttonStyle(TactileStyle(scale: 0.98))
                            }
                            if store.activeProjects.count > 3 {
                                VStack(spacing: 0) {
                                    Divider().overlay(Theme.hairline)
                                    Button { router.tab = .sites } label: {
                                        HStack(spacing: 6) {
                                            Text("See all \(store.activeProjects.count) sites").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent)
                                            Spacer(minLength: 0)
                                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
                                        }
                                        .padding(.horizontal, 12).padding(.vertical, 12)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(TactileStyle(scale: 0.99))
                                }
                            }
                        }
                        .softSurface(padding: 6)
                    }
                }

                storageCard
            }
            .padding(.horizontal, Theme.gutter)
            // Clears the floating tab bar.
            .padding(.bottom, 110)
        }
        // Home is one of the few screens whose gradient moves (briefly, within PowerPolicy).
        .themedBackground(animated: true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { refreshOpenScans() }
        .onChange(of: store.projects.map(\.updatedAt)) { _, _ in refreshOpenScans() }
        .alert("New site", isPresented: $showNew) {
            TextField("Site name", text: $newName)
            Button("Create") {
                let p = store.create(name: newName)
                newName = ""
                Haptics.success()
                router.openSite(p.id)
            }
            Button("Cancel", role: .cancel) { newName = "" }
        }
        .task(id: store.projects.count) {
            // Walking every photo and mesh takes a while on a full phone: do it off the main thread.
            let folders = store.projects.map { store.folder(for: $0.id) } + [BackupService.backupsFolder]
            storageBytes = await Task.detached(priority: .utility) { StorageUsage.bytes(in: folders) }.value
        }
    }

    private struct RecentFloor { var project: SiteProject; var floor: Floor; var openedAt: Date }

    private var recentFloors: [RecentFloor] {
        recents.entries.compactMap { e in
            guard let p = store.project(e.projectId), let f = p.floors.first(where: { $0.id == e.floorId }) else { return nil }
            return RecentFloor(project: p, floor: f, openedAt: e.openedAt)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                LiquidMark(size: 30)
                    .padding(9)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("SiteScan").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("RF environment survey").font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                if !settings.settings.surveyorName.isEmpty {
                    Text(settings.settings.surveyorName).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .liquidGlass(in: Capsule())
                }
            }
            Text("Every wall,\nmeasured.")
                .font(Theme.serif(38)).lineSpacing(1)
                .foregroundStyle(LinearGradient(colors: [Theme.text, Theme.text, Theme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .padding(.top, 20)
    }

    /// Two equal tiles in one row. Restore lives in the Sites tab's menu and Settings › Backups;
    /// the demo site lives in Settings › App › Demo site (0.18.3).
    private var quickActions: some View {
        HStack(spacing: 12) {
            ActionTile(symbol: "plus", title: "New site", subtitle: "Site, building, floors", highlighted: true) { showNew = true }
            ActionTile(symbol: ScanSupport.isSupported ? "camera.metering.matrix" : "play.circle.fill", title: "Scan",
                       subtitle: "Pick a floor and start") { router.tab = .scan }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.dashed").font(.system(size: 36, weight: .thin)).foregroundStyle(Theme.textFaint)
            Text("No sites yet").font(Theme.title()).foregroundStyle(Theme.text)
            Text("Create a site, then scan each floor. The sample office is in Settings › App › Demo site.")
                .font(Theme.body).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .softSurface(padding: 28)
    }

    private var storageCard: some View {
        NavigationLink(value: AppRoute.storage) {
            HStack(spacing: 14) {
                Image(systemName: "internaldrive").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Storage").font(Theme.bodyBold).foregroundStyle(Theme.text)
                    Text(storageLine).font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textFaint)
            }
            .softSurface()
        }
        .buttonStyle(TactileStyle())
    }

    private var storageLine: String {
        let used = storageBytes.map { "SiteScan uses \(StorageUsage.format($0))" } ?? "Measuring…"
        let free = StorageUsage.freeBytes.map { " · \(StorageUsage.format($0)) free" } ?? ""
        return used + free
    }

    private func refreshOpenScans() {
        toContinue = ScanSupport.isSupported ? ScanCheckpoint.openScans(store: store) : []
    }

    /// Last row of a list card: a plain link row with a chevron, like the rows above it.
    private func seeAll(_ route: AppRoute, _ text: String) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.hairline)
            NavigationLink(value: route) {
                HStack(spacing: 6) {
                    Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textFaint)
                }
                .padding(.horizontal, 12).padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileStyle(scale: 0.99))
        }
    }
}

// MARK: Rows

struct SiteRow: View {
    let project: SiteProject
    var body: some View {
        let c = SiteInsights.completeness(project)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(FloorVersioning.plural(project.buildings?.count ?? 1, "building")) · \(FloorVersioning.plural(project.floors.count, "floor")) · \(project.floors.reduce(0) { $0 + $1.accessPoints.count }) APs")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                Meter(fraction: c, height: 4)
            }
            Text("\(Int((c * 100).rounded()))%").font(Theme.mono).foregroundStyle(Theme.accent)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

struct RecentFloorCard: View {
    let project: SiteProject
    let floor: Floor
    let openedAt: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if floor.hasGeometry { BlueprintThumbnail(floor: floor, library: project.materials) }
                else {
                    BlueprintRenderer.paper
                    Image(systemName: "viewfinder").font(.system(size: 20, weight: .light)).foregroundStyle(Theme.textFaint)
                }
            }
            .frame(width: 168, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 6) {
                Text(floor.name).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                if let v = FloorVersioning.latest(floor) { Chip(text: v.title) }
            }
            Text(project.name).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            Text(openedAt.formatted(.relative(presentation: .named))).font(Theme.caption).foregroundStyle(Theme.textFaint)
        }
        .frame(width: 168, alignment: .leading)
        .softSurface(radius: 18, padding: 12)
    }
}

struct IssueRow: View {
    let issue: SiteIssue
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: issue.kind.symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(issue.kind.severity >= 2 ? Theme.bad : Theme.warn)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
                Text(issue.detail).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// Where tapping an issue goes.
enum IssueTarget {
    @MainActor @ViewBuilder
    static func destination(_ i: SiteIssue) -> some View {
        if let floorId = i.floorId {
            switch i.kind {
            case .apMissingID, .apMissingMountPhoto, .duplicateMAC, .duplicateSerial:
                if let ap = i.objectId { APDetailView(projectId: i.projectId, floorId: floorId, apId: ap) }
                else { FloorView(projectId: i.projectId, floorId: floorId) }
            case .unconfirmedWalls:
                WallListView(projectId: i.projectId, floorId: floorId)
            case .outlineGaps:
                ScanQualityView(projectId: i.projectId, floorId: floorId)
            case .unsavedDraft:
                FloorTimelineView(projectId: i.projectId, floorId: floorId)
            case .notScanned:
                FloorView(projectId: i.projectId, floorId: floorId)
            case .cableOverLimit:
                InfrastructureView(projectId: i.projectId, floorId: floorId)
            }
        } else {
            ProjectView(projectId: i.projectId)
        }
    }
}

// MARK: Needs attention

struct NeedsAttentionView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var settings = AppSettingsStore.shared
    @State private var kind: SiteIssue.Kind?

    var body: some View {
        let all = store.activeProjects.flatMap { store.issues($0, requireMountPhoto: settings.settings.requireMountPhoto) }
            .filter { $0.kind != .notScanned }
        let shown = all.filter { kind == nil || $0.kind == kind }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(text: "All \(all.count)", selected: kind == nil) { kind = nil }
                        ForEach(SiteIssue.Kind.allCases.filter { k in all.contains { $0.kind == k } }, id: \.self) { k in
                            FilterChip(text: "\(Self.label(k)) \(all.filter { $0.kind == k }.count)", symbol: k.symbol, selected: kind == k) { kind = k }
                        }
                    }
                }
                if shown.isEmpty {
                    Label("Nothing open.", systemImage: "checkmark.seal.fill").font(Theme.body).foregroundStyle(Theme.good)
                }
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, issue in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        NavigationLink { IssueTarget.destination(issue) } label: { IssueRow(issue: issue) }.buttonStyle(TactileStyle(scale: 0.98))
                    }
                }
                .softSurface(padding: 6)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
        }
        .themedBackground()
        .navigationTitle("Needs attention")
        .navigationBarTitleDisplayMode(.inline)
    }

    static func label(_ k: SiteIssue.Kind) -> String {
        switch k {
        case .notScanned: return "Not scanned"
        case .unsavedDraft: return "Unsaved"
        case .outlineGaps: return "Gaps"
        case .unconfirmedWalls: return "Unconfirmed"
        case .apMissingID: return "No MAC"
        case .apMissingMountPhoto: return "No mount photo"
        case .duplicateMAC: return "Duplicate MAC"
        case .duplicateSerial: return "Duplicate serial"
        case .cableOverLimit: return "Cable too long"
        }
    }
}

// MARK: Drafts

struct FloorDraft: Identifiable {
    var projectId: String
    var projectName: String
    var floor: Floor
    var label: String
    var latest: ScanVersion?
    var id: String { "\(projectId)/\(floor.id)" }
}

struct DraftRow: View {
    let draft: FloorDraft
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.warn).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.label).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                Text(draft.latest.map { "\(draft.projectName) · changed since \($0.title)" } ?? "\(draft.projectName) · never saved as a version")
                    .font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}

/// Floors with changes that no version holds yet.
struct DraftsView: View {
    @EnvironmentObject var store: ProjectStore

    static func drafts(_ store: ProjectStore) -> [FloorDraft] {
        store.projects.flatMap { p in
            p.floors.filter { ($0.hasGeometry || !$0.accessPoints.isEmpty) && store.hasDraft($0) }.map { f in
                FloorDraft(projectId: p.id, projectName: p.name, floor: f, label: SiteHierarchy.floorLabel(f, in: p), latest: FloorVersioning.latest(f))
            }
        }
    }

    var body: some View {
        let list = Self.drafts(store)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Edits after a floor's last saved version stay on the floor as a draft. Save a version to add them to the history, or discard them from the floor's timeline.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                if list.isEmpty {
                    Label("No drafts.", systemImage: "checkmark.seal.fill").font(Theme.body).foregroundStyle(Theme.good)
                }
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, d in
                        if i > 0 { Divider().overlay(Theme.hairline) }
                        NavigationLink(value: TimelineRoute(projectId: d.projectId, floorId: d.floor.id)) { DraftRow(draft: d) }
                            .buttonStyle(TactileStyle(scale: 0.98))
                    }
                }
                .softSurface(padding: 6)
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, 8)
        }
        .themedBackground()
        .navigationTitle("Drafts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Recents

struct RecentsView: View {
    @EnvironmentObject var store: ProjectStore
    @ObservedObject private var recents = RecentFloors.shared

    var body: some View {
        List {
            ForEach(recents.entries) { e in
                if let p = store.project(e.projectId), let f = p.floors.first(where: { $0.id == e.floorId }) {
                    NavigationLink(value: FloorRoute(projectId: p.id, floorId: f.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(SiteHierarchy.floorLabel(f, in: p)).font(Theme.bodyBold)
                            Text("\(p.name) · \(e.openedAt.formatted(.relative(presentation: .named)))").font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                    .listRowBackground(Theme.glassFill)
                }
            }
        }
        .themedForm()
        .navigationTitle("Recent floors")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Search

struct SearchView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let hits = SiteSearch.search(store.projects, query: query)
        let groups: [SearchGroup] = SearchHit.Kind.allCases.compactMap { k in
            let h = hits.filter { $0.kind == k }
            return h.isEmpty ? nil : SearchGroup(kind: k, hits: h)
        }
        List {
            if query.trimmingCharacters(in: .whitespaces).count < 2 {
                Text("Type at least two letters. MAC addresses match with or without colons.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                    .listRowBackground(Color.clear)
            } else if hits.isEmpty {
                Text("Nothing found for “\(query)”.").font(Theme.body).foregroundStyle(Theme.textDim)
                    .listRowBackground(Color.clear)
            }
            ForEach(groups) { g in
                let kind = g.kind
                Section(kind.label) {
                    ForEach(g.hits) { h in
                        NavigationLink { destination(h) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: kind.symbol).foregroundStyle(Theme.accent).frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.title).font(Theme.bodyBold).foregroundStyle(Theme.text)
                                    if !h.subtitle.isEmpty { Text(h.subtitle).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2) }
                                }
                            }
                        }
                        .listRowBackground(Theme.glassFill)
                    }
                }
            }
        }
        .themedForm()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, MAC, serial, room, material")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }

    struct SearchGroup: Identifiable {
        var kind: SearchHit.Kind
        var hits: [SearchHit]
        var id: String { kind.rawValue }
    }

    @ViewBuilder
    private func destination(_ h: SearchHit) -> some View {
        switch h.kind {
        case .site: ProjectView(projectId: h.projectId)
        case .building: BuildingView(projectId: h.projectId, buildingId: h.buildingId ?? "")
        case .floor: FloorView(projectId: h.projectId, floorId: h.floorId ?? "")
        case .room: RoomDetailView(projectId: h.projectId, floorId: h.floorId ?? "", roomId: h.objectId ?? "")
        case .accessPoint: APDetailView(projectId: h.projectId, floorId: h.floorId ?? "", apId: h.objectId ?? "")
        case .wall: WallDetailView(projectId: h.projectId, floorId: h.floorId ?? "", wallId: h.objectId ?? "")
        case .material: MaterialLibraryView(projectId: h.projectId)
        }
    }
}
