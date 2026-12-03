import SwiftUI

struct ProjectListView: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var router: AppRouter
    @State private var newName = ""
    @State private var showNew = false
    @State private var confirmDelete: SiteProject?
    @State private var sort: SiteSort = .recent
    @State private var showArchived = false
    @State private var renaming: RenameTarget?
    @State private var renameText = ""

    enum SiteSort: String, CaseIterable { case recent = "Recent", name = "Name", completeness = "Completeness" }

    private var sortedProjects: [SiteProject] {
        let list = store.projects.filter { $0.isArchived == showArchived }
        switch sort {
        case .recent: return list
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .completeness: return list.sorted { SiteInsights.completeness($0) < SiteInsights.completeness($1) }
        }
    }
    private var archivedCount: Int { store.projects.filter { $0.isArchived }.count }

    var body: some View {
        // A typed [String] path silently refused FloorRoute pushes, so this is a NavigationPath.
        NavigationStack(path: $router.sitesPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    if !ScanSupport.isSupported { demoBanner }

                    if store.projects.isEmpty {
                        emptyState
                    } else {
                        HStack {
                            SectionTitle(title: showArchived ? "Archived sites" : "Your sites", trailing: "\(sortedProjects.count)")
                            Menu {
                                Picker("Sort", selection: $sort) {
                                    ForEach(SiteSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                }
                            } label: {
                                Label(sort.rawValue, systemImage: "arrow.up.arrow.down").font(Theme.caption).foregroundStyle(Theme.textDim)
                            }
                        }
                        ForEach(Array(sortedProjects.enumerated()), id: \.element.id) { i, p in
                            Button { Haptics.tap(); router.sitesPath.append(p.id) } label: { ProjectCard(project: p) }
                                .buttonStyle(TactileStyle())
                                .reveal(i)
                                .swipeToReveal([
                                    SwipeAction(title: "Rename", symbol: "pencil", tint: Theme.accentDeep) {
                                        renameText = p.name; renaming = RenameTarget(id: p.id, kind: "site", current: p.name)
                                    },
                                    SwipeAction(title: p.isArchived ? "Unarchive" : "Archive", symbol: p.isArchived ? "tray.and.arrow.up" : "archivebox",
                                                tint: Color(white: 0.38)) {
                                        store.update(p.id) { $0.archivedAt = $0.isArchived ? nil : Date() }
                                        Haptics.success()
                                    },
                                    SwipeAction(title: "Delete", symbol: "trash", tint: Theme.bad) { confirmDelete = p },
                                ])
                                .contextMenu {
                                    Button {
                                        renameText = p.name; renaming = RenameTarget(id: p.id, kind: "site", current: p.name)
                                    } label: { Label("Rename site", systemImage: "pencil") }
                                    Button {
                                        store.update(p.id) { $0.archivedAt = $0.isArchived ? nil : Date() }
                                        Haptics.success()
                                    } label: {
                                        Label(p.isArchived ? "Unarchive site" : "Archive site", systemImage: p.isArchived ? "tray.and.arrow.up" : "archivebox")
                                    }
                                    Button(role: .destructive) { confirmDelete = p } label: { Label("Delete site", systemImage: "trash") }
                                }
                        }
                        if archivedCount > 0 || showArchived {
                            Button(showArchived ? "Back to active sites" : "Archived sites (\(archivedCount))") { showArchived.toggle() }
                                .buttonStyle(GhostButtonStyle())
                        }
                        if !showArchived && sortedProjects.isEmpty {
                            Text("Every site is archived.").font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 110)
            }
            .themedBackground(animated: true)
            .onAppear { SiteUnits.apply(nil) }
            .toolbar(.hidden, for: .navigationBar)
            // Every destination lives on the stack root. Registered inside pushed screens, they weren't
            // visible on the first tap right after the demo loaded, so a floor card needed a second tap.
            .siteScanDestinations()
            .alert("New site", isPresented: $showNew) {
                TextField("Site name", text: $newName)
                Button("Create") {
                    let p = store.create(name: newName)
                    newName = ""
                    Haptics.success()
                    router.sitesPath.append(p.id)
                }
                Button("Cancel", role: .cancel) { newName = "" }
            }
            .renameAlert($renaming, text: $renameText) { t, name in store.update(t.id) { $0.name = name } }
            .confirmSheet(item: $confirmDelete) { p in
                ConfirmSpec(title: "Delete \(p.name)?",
                            message: "The whole site is removed from this phone. This can't be undone, except from a backup.",
                            details: [("building.2", FloorVersioning.plural(max(1, p.buildings?.count ?? 0), "building")),
                                      ("square.stack.3d.up", FloorVersioning.plural(p.floors.count, "floor") + " with plans and version history"),
                                      ("wifi.router", FloorVersioning.plural(p.floors.reduce(0) { $0 + $1.accessPoints.count }, "access point")),
                                      ("photo.on.rectangle", "Scans, photos and evidence")],
                            confirmLabel: "Delete site") {
                    store.delete(p.id)
                }
            }
        }
    }

    /// Title with the page's actions beside it (0.18.3): one lime "New site" button and a glass
    /// menu for the rest, instead of two mismatched buttons floating over the list.
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.accent)
                Eyebrow("SiteScan", color: Theme.accent)
            }
            HStack(alignment: .center, spacing: 10) {
                Text("Sites")
                    .font(Theme.serif(38))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Menu {
                    Button { router.showRestorePicker = true } label: { Label("Restore a backup", systemImage: "tray.and.arrow.down") }
                    if archivedCount > 0 {
                        Button { showArchived.toggle() } label: {
                            Label(showArchived ? "Show active sites" : "Show archived (\(archivedCount))", systemImage: "archivebox")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 40, height: 40)
                        .liquidGlass(in: Circle(), interactive: true)
                        .contentShape(Circle())
                }
                .accessibilityLabel("More")
                Button { showNew = true } label: { Label("New site", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
            }
            Text("LiDAR blueprints with materials, thickness and access points, ready for your NMS.")
                .font(Theme.body)
                .foregroundStyle(Theme.textDim)
        }
        .padding(.top, 24)
    }

    private var demoBanner: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "sparkles").font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 8) {
                Text(ScanSupport.isSimulator ? "Demo mode" : "No LiDAR on this device")
                    .font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text(ScanSupport.isSimulator
                     ? "The Simulator has no LiDAR or camera. Explore the sample office, or simulate a scan on any floor."
                     : "Real scanning is off. The sample office and simulated scans still work.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                Button { loadDemo() } label: {
                    Label("Load demo site", systemImage: "building.2")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(TactileStyle())
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .softSurface()
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.dashed").font(.system(size: 40, weight: .thin)).foregroundStyle(Theme.textFaint)
            Text("No sites yet").font(Theme.title()).foregroundStyle(Theme.text)
            Text("Create a site, then scan each floor, or restore a backup.")
                .font(Theme.body).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
            Button { showNew = true } label: { Label("New site", systemImage: "plus") }.buttonStyle(PrimaryButtonStyle())
            Button { router.showRestorePicker = true } label: { Label("Restore a backup", systemImage: "tray.and.arrow.down") }
                .buttonStyle(GhostButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .softSurface(padding: 28)
    }

    private func loadDemo() {
        router.sitesPath.append(store.openDemoSite())
    }
}

struct ProjectCard: View {
    let project: SiteProject

    private var subtitle: String {
        let b = project.buildings ?? []
        let where_ = b.count > 1 ? "\(b.count) buildings" : (b.first?.name ?? project.building)
        return [where_, "Updated \(project.updatedAt.formatted(.relative(presentation: .named)))"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var walls: [Wall] { project.floors.flatMap { $0.walls } }
    private var confirmedFraction: Double {
        walls.isEmpty ? 0 : Double(walls.filter { $0.materialSource == .confirmed }.count) / Double(walls.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(Theme.title(19)).foregroundStyle(Theme.text).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(subtitle)
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textFaint)
            }

            if let f = project.floors.first(where: { $0.hasGeometry }) {
                BlueprintThumbnail(floor: f, library: project.materials)
                    .frame(height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
            }

            HStack {
                StatTile(value: "\(project.floors.count)", label: "Floors")
                StatTile(value: "\(walls.count)", label: "Walls")
                StatTile(value: "\(project.floors.reduce(0) { $0 + $1.accessPoints.count })", label: "APs", tint: Theme.ap)
            }

            if !walls.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Eyebrow("Materials confirmed")
                        Spacer()
                        Text("\(Int(confirmedFraction * 100))%").font(Theme.mono).foregroundStyle(Theme.accent)
                    }
                    Meter(fraction: confirmedFraction)
                }
            }
        }
        .softSurface()
    }
}

#Preview("Sites") {
    ProjectListView()
        .environmentObject(ProjectStore.preview)
        .environmentObject(AppRouter())
        .environmentObject(LiveScanSessions.shared)
        .appColorScheme()
}
