import SwiftUI
import RoomPlan

struct ProjectListView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var newName = ""
    @State private var showNew = false
    @State private var openId: String?

    private func loadDemo() {
        let p = DemoSite.project()
        store.save(p)
        openId = p.id
    }

    var body: some View {
        NavigationStack {
            List {
                if !ScanSupport.isSupported {
                    Section {
                        Label(ScanSupport.isSimulator
                              ? "Demo mode: the Simulator has no LiDAR or camera. Load the demo site, or use \"Simulate a scan\" on any floor."
                              : "This device has no LiDAR scanner, so real scanning is off. Demo mode (sample site, simulated scan) still works.",
                              systemImage: "play.rectangle")
                            .font(.footnote)
                        Button { loadDemo() } label: { Label("Load demo site", systemImage: "building.2") }
                    }
                }
                ForEach(store.projects) { p in
                    NavigationLink(value: p.id) {
                        VStack(alignment: .leading) {
                            Text(p.name).font(.headline)
                            Text("\(p.floors.count) floor(s) · \(p.floors.reduce(0) { $0 + $1.accessPoints.count }) AP(s) · \(p.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { idx in idx.map { store.projects[$0].id }.forEach(store.delete) }
            }
            .overlay {
                if store.projects.isEmpty {
                    ContentUnavailableView {
                        Label("No sites yet", systemImage: "square.dashed")
                    } description: {
                        Text("Create a site, then scan each floor with LiDAR. Or load the demo site to look around.")
                    } actions: {
                        Button("Load demo site") { loadDemo() }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("SiteScan")
            .navigationDestination(for: String.self) { id in ProjectView(projectId: id) }
            .toolbar {
                Menu {
                    Button { showNew = true } label: { Label("New site", systemImage: "plus") }
                    Button { loadDemo() } label: { Label("Load demo site", systemImage: "building.2") }
                } label: { Image(systemName: "plus") }
            }
            .navigationDestination(isPresented: Binding(get: { openId != nil }, set: { if !$0 { openId = nil } })) {
                if let openId { ProjectView(projectId: openId) }
            }
            .alert("New site", isPresented: $showNew) {
                TextField("Site name", text: $newName)
                Button("Create") { store.create(name: newName); newName = "" }
                Button("Cancel", role: .cancel) { newName = "" }
            }
        }
    }
}
