import SwiftUI
import UniformTypeIdentifiers

// The app shell: five tabs (Home, Sites, Scan, Library, Settings). Each tab has its own
// navigation stack; every destination is registered once by siteScanDestinations().

struct BuildingRoute: Hashable { var projectId: String; var buildingId: String }
struct TimelineRoute: Hashable { var projectId: String; var floorId: String }
struct VersionRoute: Hashable { var projectId: String; var floorId: String; var number: Int }
/// Opens a floor and goes straight to the New Scan sheet.
struct ScanFloorRoute: Hashable { var projectId: String; var floorId: String }
enum AppRoute: Hashable { case search, attention, drafts, storage, backups, recents }

enum AppTab: String, Hashable { case home, sites, scan, library, settings }

extension View {
    /// Registers every destination in the app. Applied on each tab's stack root.
    func siteScanDestinations() -> some View {
        self
            .navigationDestination(for: String.self) { id in ProjectView(projectId: id) }
            .navigationDestination(for: FloorRoute.self) { r in FloorView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: ScanFloorRoute.self) { r in FloorView(projectId: r.projectId, floorId: r.floorId, opensNewScan: true) }
            .navigationDestination(for: BuildingRoute.self) { r in BuildingView(projectId: r.projectId, buildingId: r.buildingId) }
            .navigationDestination(for: TimelineRoute.self) { r in FloorTimelineView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: VersionRoute.self) { r in VersionDetailView(projectId: r.projectId, floorId: r.floorId, number: r.number) }
            .navigationDestination(for: MaterialsRoute.self) { r in MaterialLibraryView(projectId: r.projectId) }
            .navigationDestination(for: ScannedMaterialsRoute.self) { r in ScannedMaterialsView(projectId: r.projectId, buildingId: r.buildingId) }
            .navigationDestination(for: PairsRoute.self) { r in APPairsView(projectId: r.projectId) }
            .navigationDestination(for: AuditRoute.self) { r in AuditLogView(projectId: r.projectId) }
            .navigationDestination(for: APModelRoute.self) { r in APModelDetailView(modelId: r.id) }
            .navigationDestination(for: LibraryRoute.self) { r in
                switch r {
                case .catalog: APCatalogView()
                case .materials: MaterialLibraryView(projectId: nil)
                case .devices: DeviceCatalogView()
                case .profiles: RequirementProfilesView(projectId: nil)
                case .areaTypes: AreaTypesView(projectId: nil)
                }
            }
            .navigationDestination(for: RFRoute.self) { r in SiteRFSettingsView(projectId: r.projectId) }
            .navigationDestination(for: ProfilesRoute.self) { r in RequirementProfilesView(projectId: r.projectId) }
            .navigationDestination(for: AreaTypesRoute.self) { r in AreaTypesView(projectId: r.projectId) }
            .navigationDestination(for: CompareRoute.self) { r in VersionCompareView(projectId: r.projectId, floorId: r.floorId, older: r.older, newer: r.newer) }
            .navigationDestination(for: InfraRoute.self) { r in InfrastructureView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: CableScheduleRoute.self) { r in CableScheduleView(projectId: r.projectId) }
            .navigationDestination(for: AppRoute.self) { r in
                switch r {
                case .search: SearchView()
                case .attention: NeedsAttentionView()
                case .drafts: DraftsView()
                case .storage: StorageManagerView()
                case .backups: BackupsView()
                case .recents: RecentsView()
                }
            }
            .enterpriseDestinations()
            .plannerDestinations()
            .navigationDestination(for: ClosetListRoute.self) { r in ClosetListView(projectId: r.projectId) }
            .navigationDestination(for: RackRowsRoute.self) { r in RackRowsView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: SiteDefaultsRoute.self) { r in SiteDefaultsView(projectId: r.projectId) }
    }
}

/// Shared state for switching tabs and opening backups from anywhere.
final class AppRouter: ObservableObject {
    @Published var tab: AppTab = .home
    @Published var homePath = NavigationPath()
    @Published var sitesPath = NavigationPath()
    @Published var scanPath = NavigationPath()
    /// A .sitescan file to restore (opened from Files, AirDrop or mail, or picked in the app).
    @Published var restoreURL: URL?
    @Published var showRestorePicker = false

    /// Opens a site on the Sites tab.
    func openSite(_ id: String) {
        tab = .sites
        sitesPath = NavigationPath()
        sitesPath.append(id)
    }

    func openFloor(projectId: String, floorId: String) {
        tab = .sites
        sitesPath = NavigationPath()
        sitesPath.append(projectId)
        sitesPath.append(FloorRoute(projectId: projectId, floorId: floorId))
    }
}

struct RootView: View {
    @EnvironmentObject var store: ProjectStore
    @StateObject private var router = AppRouter()
    @ObservedObject private var app = AppSettingsStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showWhatsNew = false
    private static let seenBuildKey = "whatsNew.seenBuild"

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.homePath) {
                HomeView().siteScanDestinations()
            }
            .tabItem { Label("Home", systemImage: "house") }
            .tag(AppTab.home)

            ProjectListView()
                .tabItem { Label("Sites", systemImage: "building.2") }
                .tag(AppTab.sites)

            NavigationStack(path: $router.scanPath) {
                ScanLauncherView().siteScanDestinations()
            }
            .tabItem { Label("Scan", systemImage: "viewfinder") }
            .tag(AppTab.scan)

            NavigationStack {
                LibraryView().siteScanDestinations()
            }
            .tabItem { Label("Library", systemImage: "books.vertical") }
            .tag(AppTab.library)

            NavigationStack {
                SettingsView().siteScanDestinations()
            }
            .tabItem { Label("Settings", systemImage: "gearshape") }
            .tag(AppTab.settings)
        }
        .tint(Theme.accent)
        .environmentObject(router)
        .onOpenURL { url in
            if url.pathExtension.lowercased() == BackupManifest.fileExtension { router.restoreURL = url }
        }
        .fileImporter(isPresented: $router.showRestorePicker, allowedContentTypes: [.siteScanBackup, .zip, .data]) { result in
            if case .success(let url) = result { router.restoreURL = url }
        }
        .sheet(item: Binding(get: { router.restoreURL.map { IdentifiedURL(url: $0) } },
                             set: { if $0 == nil { router.restoreURL = nil } })) { item in
            RestoreSheet(url: item.url)
                .environmentObject(router)
        }
        .fullScreenCover(isPresented: Binding(get: { !app.settings.onboardingDone }, set: { if !$0 { app.settings.onboardingDone = true } })) {
            OnboardingView()
                .environmentObject(store)
                .environmentObject(router)
        }
        .sheet(isPresented: $showWhatsNew, onDismiss: { UserDefaults.standard.set(AppInfo.build, forKey: Self.seenBuildKey) }) {
            NavigationStack { WhatsNewView(onlyLatest: true) }
                .appColorScheme()
        }
        .onAppear {
            _ = PowerMonitor.shared   // starts heat watching and the keep-awake setting
            // Once per new build: what changed (not on a first launch, which shows onboarding).
            let seen = UserDefaults.standard.string(forKey: Self.seenBuildKey)
            if !app.settings.onboardingDone {
                UserDefaults.standard.set(AppInfo.build, forKey: Self.seenBuildKey)
            } else if seen != AppInfo.build, ReleaseNotes.note(for: AppInfo.version) != nil {
                showWhatsNew = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { BackupService.runDailyBackups(store: store) }
        }
    }
}

struct IdentifiedURL: Identifiable { var url: URL; var id: String { url.absoluteString } }

extension UTType {
    /// SiteScan backup (.sitescan). Declared in SiteScan-Info.plist; falls back to a dynamic type
    /// for the extension if the declaration is missing.
    static var siteScanBackup: UTType {
        UTType("com.example.sitescan.backup") ?? UTType(filenameExtension: BackupManifest.fileExtension, conformingTo: .data) ?? .data
    }
}
