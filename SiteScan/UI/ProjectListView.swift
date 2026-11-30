import SwiftUI

struct ProjectListView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var newName = ""
    @State private var showNew = false
    @State private var path = NavigationPath()   // typed [String] path silently refused FloorRoute pushes
    @State private var confirmDelete: SiteProject?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    if !ScanSupport.isSupported { demoBanner }

                    if store.projects.isEmpty {
                        emptyState
                    } else {
                        SectionTitle(title: "Your sites", trailing: "\(store.projects.count)")
                        ForEach(store.projects) { p in
                            Button { Haptics.tap(); path.append(p.id) } label: { ProjectCard(project: p) }
                                .buttonStyle(TactileStyle())
                                .contextMenu {
                                    Button(role: .destructive) { confirmDelete = p } label: { Label("Delete site", systemImage: "trash") }
                                }
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 120)
            }
            .themedBackground()
            .safeAreaInset(edge: .bottom) {
                Button { showNew = true } label: { Label("New site", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 8)
                    .background(LinearGradient(colors: [Theme.bg.opacity(0), Theme.bg], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea())
            }
            .toolbar(.hidden, for: .navigationBar)
            // Every destination lives on the stack root. Registered inside pushed screens, they weren't
            // visible on the first tap right after the demo loaded, so a floor card needed a second tap.
            .navigationDestination(for: String.self) { id in ProjectView(projectId: id) }
            .navigationDestination(for: FloorRoute.self) { r in FloorView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: MaterialsRoute.self) { r in MaterialLibraryView(projectId: r.projectId) }
            .navigationDestination(for: PairsRoute.self) { r in APPairsView(projectId: r.projectId) }
            .navigationDestination(for: AuditRoute.self) { r in AuditLogView(projectId: r.projectId) }
            .enterpriseDestinations()
            .alert("New site", isPresented: $showNew) {
                TextField("Site name", text: $newName)
                Button("Create") {
                    let p = store.create(name: newName)
                    newName = ""
                    Haptics.success()
                    path.append(p.id)
                }
                Button("Cancel", role: .cancel) { newName = "" }
            }
            .confirmationDialog("Delete \(confirmDelete?.name ?? "site")? This removes its scans and photos.",
                                isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let p = confirmDelete { store.delete(p.id); Haptics.warning() }
                    confirmDelete = nil
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "viewfinder")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.accent)
                Eyebrow("SiteScan", color: Theme.accent)
            }
            Text("Every wall,\nmeasured.")
                .font(Theme.serif(38))
                .foregroundStyle(Theme.text)
                .lineSpacing(2)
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
        .softSurface(fill: Theme.surface)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.dashed").font(.system(size: 40, weight: .thin)).foregroundStyle(Theme.textFaint)
            Text("No sites yet").font(Theme.title()).foregroundStyle(Theme.text)
            Text("Create a site, then scan each floor. Or open the sample office to look around.")
                .font(Theme.body).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
            Button("Open sample office") { loadDemo() }.buttonStyle(GhostButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .softSurface(padding: 28)
    }

    private func loadDemo() {
        let p = DemoSite.project()
        store.save(p)
        Haptics.success()
        path.append(p.id)
    }
}

struct ProjectCard: View {
    let project: SiteProject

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
                    Text(project.building.isEmpty ? "Updated \(project.updatedAt.formatted(.relative(presentation: .named)))"
                                                  : project.building)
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
        .environmentObject(LiveScanSessions.shared)
        .preferredColorScheme(.dark)
}
