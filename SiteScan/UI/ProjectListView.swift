import SwiftUI
import RoomPlan

struct ProjectListView: View {
    @EnvironmentObject var store: ProjectStore
    @State private var newName = ""
    @State private var showNew = false

    var body: some View {
        NavigationStack {
            List {
                if !RoomCaptureSession.isSupported {
                    Section {
                        Label("This device has no LiDAR scanner, so scanning is disabled. You can still open projects, edit them and export.",
                              systemImage: "exclamationmark.triangle")
                            .font(.footnote)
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
                    ContentUnavailableView("No sites yet", systemImage: "square.dashed",
                                           description: Text("Create a site, then scan each floor with LiDAR."))
                }
            }
            .navigationTitle("SiteScan")
            .navigationDestination(for: String.self) { id in ProjectView(projectId: id) }
            .toolbar {
                Button { showNew = true } label: { Image(systemName: "plus") }
            }
            .alert("New site", isPresented: $showNew) {
                TextField("Site name", text: $newName)
                Button("Create") { store.create(name: newName); newName = "" }
                Button("Cancel", role: .cancel) { newName = "" }
            }
        }
    }
}
