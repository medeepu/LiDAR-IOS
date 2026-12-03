import SwiftUI

/// One building of a site: its floors stacked top to bottom, with add, duplicate and delete.
struct BuildingView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let buildingId: String

    @State private var showEdit = false
    @State private var showAddFloor = false
    @State private var duplicate: Floor?
    @State private var confirmDelete = false
    @State private var confirmDeleteFloor: Floor?
    @State private var renaming: RenameTarget?
    @State private var renameText = ""

    private var project: SiteProject? { store.project(projectId) }
    private var building: Building? { project?.buildings?.first { $0.id == buildingId } }

    var body: some View {
        if let project, let building {
            let _ = SiteUnits.apply(project)
            let floors = SiteHierarchy.floors(project, building: buildingId)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        Eyebrow(building.isOutdoor == true ? "Outdoor area" : "Building", color: Theme.accent)
                        Text(building.name).font(Theme.serif(28)).foregroundStyle(Theme.text)
                        if let a = building.address, !a.isEmpty {
                            Text(a).font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        HStack {
                            StatTile(value: "\(floors.count)", label: "Floors")
                            StatTile(value: "\(floors.reduce(0) { $0 + $1.walls.count })", label: "Walls")
                            StatTile(value: "\(floors.reduce(0) { $0 + $1.accessPoints.count })", label: "APs", tint: Theme.ap)
                        }
                        let area = floors.reduce(0.0) { acc, f in
                            acc + (f.hasGeometry ? (FloorMeasurements(floor: f, library: project.materials).summary?.grossArea.value ?? 0) : 0)
                        }
                        if area > 0 {
                            ValueRow(label: "Scanned floor area", value: DisplayUnits.area(area))
                        }
                        NavigationLink(value: ScannedMaterialsRoute(projectId: projectId, buildingId: buildingId)) {
                            HStack {
                                Label("Materials scanned in this building", systemImage: "square.split.bottomrightquarter")
                                    .font(Theme.bodyBold).foregroundStyle(Theme.text)
                                Spacer()
                                Text("\(ScannedMaterials.summary(floors: floors, library: project.materials).filter { !$0.isUnknown }.count)")
                                    .font(Theme.caption).foregroundStyle(Theme.textDim)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TactileStyle(scale: 0.98))
                    }
                    .softSurface()
                    .padding(.top, 8)

                    SectionTitle(title: "Floors, top to bottom", trailing: "\(floors.count)")
                    ForEach(floors) { f in
                        NavigationLink(value: FloorRoute(projectId: projectId, floorId: f.id)) {
                            FloorCard(floor: f, library: project.materials, isDraft: store.hasDraft(f))
                        }
                        .buttonStyle(TactileStyle())
                        .swipeToReveal([
                            SwipeAction(title: "Rename", symbol: "pencil", tint: Theme.accentDeep) {
                                renameText = f.name; renaming = RenameTarget(id: f.id, kind: "floor", current: f.name)
                            },
                            SwipeAction(title: "Duplicate", symbol: "plus.square.on.square", tint: Color(white: 0.38)) { duplicate = f },
                            SwipeAction(title: "Delete", symbol: "trash", tint: Theme.bad) { confirmDeleteFloor = f },
                        ])
                        .contextMenu {
                            Button {
                                renameText = f.name; renaming = RenameTarget(id: f.id, kind: "floor", current: f.name)
                            } label: { Label("Rename floor", systemImage: "pencil") }
                            Button { duplicate = f } label: { Label("Duplicate floor", systemImage: "plus.square.on.square") }
                            Button(role: .destructive) { confirmDeleteFloor = f } label: { Label("Delete floor", systemImage: "trash") }
                        }
                    }
                    Button { showAddFloor = true } label: { Label("Add floor", systemImage: "plus") }
                        .buttonStyle(GhostButtonStyle())

                    if let notes = building.notes, !notes.isEmpty {
                        SectionTitle(title: "Notes")
                        Text(notes).font(Theme.body).foregroundStyle(Theme.textDim)
                            .frame(maxWidth: .infinity, alignment: .leading).softSurface()
                    }

                    if (project.buildings?.count ?? 0) > 1 {
                        Button(role: .destructive) { confirmDelete = true } label: {
                            Label("Delete building", systemImage: "trash").foregroundStyle(Theme.bad)
                        }
                        .buttonStyle(GhostButtonStyle())
                        .padding(.top, 12)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle(building.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("Edit") { showEdit = true } }
            }
            .sheet(isPresented: $showEdit) { BuildingEditorSheet(projectId: projectId, buildingId: buildingId).presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showAddFloor) { AddFloorView(projectId: projectId, buildingId: buildingId).presentationDetents([.medium]) }
            .renameAlert($renaming, text: $renameText) { t, name in
                store.update(projectId) { p in if let i = p.floors.firstIndex(where: { $0.id == t.id }) { p.floors[i].name = name } }
            }
            .sheet(item: $duplicate) { f in DuplicateFloorSheet(projectId: projectId, floor: f).presentationDetents([.medium]) }
            .confirmationDialog("Delete \(building.name) and its \(FloorVersioning.plural(floors.count, "floor"))? Plans, APs and history are removed.",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete building", role: .destructive) {
                    for f in floors { store.deleteFloor(projectId: projectId, floorId: f.id) }
                    store.update(projectId) { p in _ = SiteHierarchy.removeBuilding(buildingId, from: &p) }
                    Haptics.warning()
                    dismiss()
                }
            }
            .confirmationDialog("Delete \(confirmDeleteFloor?.name ?? "floor")? Its plan, APs and version history are removed.",
                                isPresented: Binding(get: { confirmDeleteFloor != nil }, set: { if !$0 { confirmDeleteFloor = nil } }),
                                titleVisibility: .visible) {
                Button("Delete floor", role: .destructive) {
                    if let f = confirmDeleteFloor { store.deleteFloor(projectId: projectId, floorId: f.id); Haptics.warning() }
                    confirmDeleteFloor = nil
                }
            }
        } else {
            Text("Building not found").foregroundStyle(Theme.textDim)
        }
    }
}

/// Add a building (buildingId nil) or edit one.
struct BuildingEditorSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let buildingId: String?

    @State private var name = ""
    @State private var address = ""
    @State private var notes = ""
    @State private var isOutdoor = false
    @State private var addGroundFloor = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. Block B)", text: $name)
                    TextField("Address, if different from the site", text: $address, axis: .vertical)
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
                }
                .listRowBackground(Theme.surface)
                if buildingId == nil {
                    Section {
                        Toggle("Add a ground floor", isOn: $addGroundFloor)
                        Toggle("Outdoor area (courtyard, car park)", isOn: $isOutdoor)
                    } footer: {
                        Text("Outdoor scanning tools arrive in a later update. For now an outdoor area holds its floors and APs like a building.")
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .themedForm()
            .navigationTitle(buildingId == nil ? "Add building" : "Edit building")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(buildingId == nil ? "Add" : "Save") { save(); dismiss() }
                        .bold()
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard let id = buildingId, let b = store.project(projectId)?.buildings?.first(where: { $0.id == id }) else {
                    let n = (store.project(projectId)?.buildings?.count ?? 0) + 1
                    name = "Building \(n)"
                    return
                }
                name = b.name; address = b.address ?? ""; notes = b.notes ?? ""; isOutdoor = b.isOutdoor ?? false
            }
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        store.update(projectId) { p in
            if let id = buildingId, let i = p.buildings?.firstIndex(where: { $0.id == id }) {
                p.buildings?[i].name = n
                p.buildings?[i].address = address.isEmpty ? nil : address
                p.buildings?[i].notes = notes.isEmpty ? nil : notes
            } else {
                var b = Building.new(name: n)
                b.address = address.isEmpty ? nil : address
                b.notes = notes.isEmpty ? nil : notes
                b.isOutdoor = isOutdoor ? true : nil
                p.buildings = (p.buildings ?? []) + [b]
                if addGroundFloor {
                    var f = Floor(id: UUID().uuidString, name: isOutdoor ? "Ground level" : "Ground floor", level: 0, elevationM: 0, ceilingHeightM: nil)
                    f.buildingId = b.id
                    p.floors.append(f)
                }
            }
        }
        Haptics.success()
    }
}

/// Copies a floor's walls, rooms, doors and objects as a starting point for a repeated floor.
struct DuplicateFloorSheet: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floor: Floor

    @State private var name = ""
    @State private var level = 1
    @State private var heightText = "3.5"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Stepper("Level \(level)", value: $level, in: -5...150)
                    HStack {
                        Text("Floor-to-floor height")
                        Spacer()
                        TextField(DisplayUnits.lengthUnit, text: $heightText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                        Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                    }
                } footer: {
                    Text("The copy has the same walls, rooms, doors, windows and objects, with no APs, photos or history. Scan it to replace the copied plan with the real one.")
                }
                .listRowBackground(Theme.surface)
            }
            .themedForm()
            .navigationTitle("Duplicate \(floor.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Duplicate") {
                        let h = DisplayUnits.toMetres(Double(heightText.replacingOccurrences(of: ",", with: ".")) ?? DisplayUnits.fromMetres(3.5))
                        let copy = SiteHierarchy.duplicateFloor(floor, level: level, elevationM: Double(level) * h,
                                                                name: name.isEmpty ? "Level \(level)" : name)
                        store.update(projectId) { p in p.floors.append(copy) }
                        Haptics.success()
                        dismiss()
                    }.bold()
                }
            }
            .onAppear {
                let levels = store.project(projectId)?.floors.filter { $0.buildingId == floor.buildingId }.map { $0.level } ?? []
                level = (levels.max() ?? floor.level) + 1
                name = "Level \(level)"
                let perFloor = floor.level != 0 ? floor.elevationM / Double(floor.level) : 3.5
                heightText = String(format: "%.1f", DisplayUnits.fromMetres(perFloor))
            }
        }
    }
}
