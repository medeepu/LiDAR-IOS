import SwiftUI

struct FloorRoute: Hashable { var projectId: String; var floorId: String }
struct MaterialsRoute: Hashable { var projectId: String }
struct PairsRoute: Hashable { var projectId: String }

struct ProjectView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String

    @State private var showAddFloor = false
    @State private var showExport = false

    private var project: SiteProject? { store.project(projectId) }

    var body: some View {
        if let project {
            List {
                Section("Site") {
                    TextField("Site name", text: binding(\.name))
                    TextField("Building", text: binding(\.building))
                    TextField("Notes", text: binding(\.notes), axis: .vertical)
                }

                Section {
                    ForEach(project.floors.sorted { $0.level > $1.level }) { f in
                        NavigationLink(value: FloorRoute(projectId: projectId, floorId: f.id)) {
                            VStack(alignment: .leading) {
                                Text("\(f.name)  ·  level \(f.level)").font(.headline)
                                Text(floorSummary(f)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { idx in
                        let sorted = project.floors.sorted { $0.level > $1.level }
                        let ids = idx.map { sorted[$0].id }
                        store.update(projectId) { p in p.floors.removeAll { ids.contains($0.id) } }
                    }
                    Button { showAddFloor = true } label: { Label("Add floor", systemImage: "plus") }
                } header: {
                    Text("Floors")
                } footer: {
                    Text("Scan each floor separately. Enter each floor's elevation so cross-floor AP distances are right.")
                }

                Section("Model") {
                    NavigationLink(value: MaterialsRoute(projectId: projectId)) {
                        Label("Material library (dB per band)", systemImage: "square.stack.3d.up")
                    }
                    NavigationLink(value: PairsRoute(projectId: projectId)) {
                        Label("AP distances and walls between", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                }

                Section {
                    Button { showExport = true } label: { Label("Export for NMS", systemImage: "square.and.arrow.up") }
                }
            }
            .navigationTitle(project.name)
            .navigationDestination(for: FloorRoute.self) { r in FloorView(projectId: r.projectId, floorId: r.floorId) }
            .navigationDestination(for: MaterialsRoute.self) { r in MaterialLibraryView(projectId: r.projectId) }
            .navigationDestination(for: PairsRoute.self) { r in APPairsView(projectId: r.projectId) }
            .sheet(isPresented: $showAddFloor) { AddFloorView(projectId: projectId) }
            .sheet(isPresented: $showExport) { ExportView(projectId: projectId) }
        } else {
            Text("Project not found")
        }
    }

    private func floorSummary(_ f: Floor) -> String {
        guard f.hasGeometry else { return "Not scanned yet" }
        let confirmed = f.walls.filter { $0.materialSource == .confirmed }.count
        let measured = f.walls.filter { $0.thicknessSource != .materialDefault }.count
        return "\(f.walls.count) walls (\(confirmed) material confirmed, \(measured) thickness measured) · \(f.accessPoints.count) APs"
    }

    private func binding(_ key: WritableKeyPath<SiteProject, String>) -> Binding<String> {
        Binding(get: { store.project(projectId)?[keyPath: key] ?? "" },
                set: { v in store.update(projectId) { $0[keyPath: key] = v } })
    }
}

struct AddFloorView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    @State private var name = ""
    @State private var level = 1
    @State private var floorHeight = "3.5"

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. 3rd floor)", text: $name)
                Stepper("Level \(level)", value: $level, in: -5...150)
                HStack {
                    Text("Floor-to-floor height")
                    Spacer()
                    TextField("m", text: $floorHeight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                    Text("m")
                }
                Text("Elevation is estimated as level × floor-to-floor height (\(String(format: "%.1f", Double(level) * (Double(floorHeight) ?? 3.5))) m). You can't measure it in one scan, so check it against the building drawings if you have them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Add floor")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let h = Double(floorHeight.replacingOccurrences(of: ",", with: ".")) ?? 3.5
                        store.update(projectId) { p in
                            p.floors.append(Floor(id: UUID().uuidString, name: name.isEmpty ? "Level \(level)" : name,
                                                  level: level, elevationM: Double(level) * h, ceilingHeightM: nil))
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                let levels = store.project(projectId)?.floors.map { $0.level } ?? []
                level = (levels.max() ?? -1) + 1
            }
        }
    }
}
