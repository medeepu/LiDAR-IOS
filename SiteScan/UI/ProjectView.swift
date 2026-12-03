import SwiftUI

struct FloorRoute: Hashable { var projectId: String; var floorId: String }
struct MaterialsRoute: Hashable { var projectId: String }
struct PairsRoute: Hashable { var projectId: String }

struct ProjectView: View {
    @EnvironmentObject var store: ProjectStore
    let projectId: String

    @State private var addFloorTo: IdentifiedString?
    @State private var showExport = false
    @State private var showDetails = false
    @State private var showAddBuilding = false
    @State private var showBackup = false
    @State private var duplicate: Floor?
    @State private var confirmDeleteFloor: Floor?
    @State private var renaming: RenameTarget?
    @State private var renameText = ""

    private var project: SiteProject? { store.project(projectId) }

    /// "None yet", "1 MDF", "1 MDF and 3 IDFs".
    static func closetSummary(_ p: SiteProject) -> String {
        let all = p.floors.flatMap { $0.closets ?? [] }
        let mdf = all.filter { $0.kind == .mdf }.count, idf = all.count - mdf
        var parts: [String] = []
        if mdf > 0 { parts.append(mdf == 1 ? "1 MDF" : "\(mdf) MDFs") }
        if idf > 0 { parts.append(idf == 1 ? "1 IDF" : "\(idf) IDFs") }
        return parts.isEmpty ? "None yet" : parts.joined(separator: " and ")
    }

    var body: some View {
        if let project {
            // Lengths on this site use its own units when it overrides the app setting.
            let _ = SiteUnits.apply(project)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    hero(project)

                    let buildings = project.buildings ?? []
                    SectionTitle(title: buildings.count > 1 ? "Buildings" : "Floors",
                                 trailing: buildings.count > 1 ? "\(buildings.count)" : "\(project.floors.count)")
                    ForEach(buildings) { b in buildingSection(b, project, showsHeader: buildings.count > 1) }
                    Button { showAddBuilding = true } label: { Label("Add building", systemImage: "building.2") }
                        .buttonStyle(GhostButtonStyle())

                    SectionTitle(title: "Model & export")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                        NavigationLink(value: ScannedMaterialsRoute(projectId: projectId, buildingId: nil)) {
                            tileLabel("square.split.bottomrightquarter", "Materials scanned",
                                      "\(ScannedMaterials.summary(floors: project.floors, library: project.materials).filter { !$0.isUnknown }.count) found on this site")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: MaterialsRoute(projectId: projectId)) {
                            tileLabel("square.stack.3d.up.fill", "Material library", "\(project.materials.materials.count) with dB per band")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: PairsRoute(projectId: projectId)) {
                            tileLabel("point.3.connected.trianglepath.dotted", "AP pairs", "Distances & walls between")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: RFRoute(projectId: projectId)) {
                            tileLabel("antenna.radiowaves.left.and.right", "RF settings", "\(project.rfSettings.domain.name) · targets per area")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: ClosetListRoute(projectId: projectId)) {
                            tileLabel("server.rack", "Closets", Self.closetSummary(project))
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: CableScheduleRoute(projectId: projectId)) {
                            tileLabel("cable.connector", "Cable schedule", "\(project.floors.reduce(0) { $0 + ($1.cableRuns?.count ?? 0) }) runs · CSV and XLSX")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: SiteDefaultsRoute(projectId: projectId)) {
                            tileLabel("slider.horizontal.below.square.filled.and.square", "Site defaults",
                                      project.siteDefaults == nil ? "Uses the app settings" : "Overrides app settings")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: ChannelPlanRoute(projectId: projectId)) {
                            tileLabel("dial.medium", "Channel plan", "Auto channels across floors")
                        }.buttonStyle(TactileStyle())
                        NavigationLink(value: FloorStackRoute(projectId: projectId)) {
                            tileLabel("square.3.layers.3d", "Floors and slabs", "Stacking, slabs, high ceilings")
                        }.buttonStyle(TactileStyle())
                        ActionTile(symbol: "shippingbox.fill", title: "Export for NMS", subtitle: "OpManager, JSON, PNG, DXF",
                                   highlighted: true) { showExport = true }
                        ActionTile(symbol: "slider.horizontal.3", title: "Site details", subtitle: "Client, address, contact") {
                            showDetails = true
                        }
                        ActionTile(symbol: "externaldrive.badge.timemachine", title: "Back up site",
                                   subtitle: BackupService.lastBackup(siteId: projectId).map { "Last \($0.formatted(.relative(presentation: .named)))" } ?? "One .sitescan file") {
                            showBackup = true
                        }
                        NavigationLink(value: AuditRoute(projectId: projectId)) {
                            tileLabel("clock.arrow.circlepath", "Audit log", "\(project.audit?.count ?? 0) recorded changes")
                        }.buttonStyle(TactileStyle())
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle(project.name)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $addFloorTo) { b in AddFloorView(projectId: projectId, buildingId: b.id).presentationDetents([.medium]) }
            .sheet(isPresented: $showAddBuilding) { BuildingEditorSheet(projectId: projectId, buildingId: nil).presentationDetents([.medium]) }
            .sheet(isPresented: $showBackup) { BackupSiteSheet(projectId: projectId).presentationDetents([.medium, .large]) }
            .renameAlert($renaming, text: $renameText) { t, name in
                store.update(projectId) { p in if let i = p.floors.firstIndex(where: { $0.id == t.id }) { p.floors[i].name = name } }
            }
            .sheet(item: $duplicate) { f in DuplicateFloorSheet(projectId: projectId, floor: f).presentationDetents([.medium]) }
            .confirmationDialog("Delete \(confirmDeleteFloor?.name ?? "floor")? Its plan, APs and version history are removed.",
                                isPresented: Binding(get: { confirmDeleteFloor != nil }, set: { if !$0 { confirmDeleteFloor = nil } }),
                                titleVisibility: .visible) {
                Button("Delete floor", role: .destructive) {
                    if let f = confirmDeleteFloor { store.deleteFloor(projectId: projectId, floorId: f.id); Haptics.warning() }
                    confirmDeleteFloor = nil
                }
            }
            .sheet(isPresented: $showExport) { ExportView(projectId: projectId) }
            .sheet(isPresented: $showDetails) { SiteDetailsView(projectId: projectId).presentationDetents([.medium, .large]) }
        } else {
            Text("Project not found").foregroundStyle(Theme.textDim)
        }
    }

    @ViewBuilder
    private func buildingSection(_ b: Building, _ project: SiteProject, showsHeader: Bool) -> some View {
        let floors = SiteHierarchy.floors(project, building: b.id)
        VStack(alignment: .leading, spacing: 12) {
            if showsHeader {
                NavigationLink(value: BuildingRoute(projectId: projectId, buildingId: b.id)) {
                    HStack(spacing: 12) {
                        Image(systemName: b.isOutdoor == true ? "tree" : "building.2").font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.name).font(Theme.title(17)).foregroundStyle(Theme.text)
                            Text("\(FloorVersioning.plural(floors.count, "floor")) · \(floors.reduce(0) { $0 + $1.accessPoints.count }) APs")
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textFaint)
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(TactileStyle())
            }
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
            Button { addFloorTo = IdentifiedString(id: b.id) } label: {
                Label(showsHeader ? "Add floor to \(b.name)" : "Add floor", systemImage: "plus")
            }
            .buttonStyle(GhostButtonStyle())
        }
    }

    private func hero(_ p: SiteProject) -> some View {
        let walls = p.floors.flatMap { $0.walls }
        let confirmed = walls.filter { $0.materialSource == .confirmed }.count
        let measured = walls.filter { $0.thicknessSource != .materialDefault }.count
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow([p.client, p.address].compactMap { $0 }.first ?? "Site", color: Theme.accent)
                Text(p.name).font(Theme.serif(30)).foregroundStyle(Theme.text)
            }
            HStack {
                StatTile(value: "\(p.floors.count)", label: "Floors")
                StatTile(value: "\(walls.count)", label: "Walls")
                StatTile(value: "\(p.floors.reduce(0) { $0 + $1.accessPoints.count })", label: "APs", tint: Theme.ap)
            }
            if !walls.isEmpty {
                VStack(spacing: 10) {
                    progressRow("Materials confirmed", confirmed, walls.count)
                    progressRow("Thickness measured", measured, walls.count)
                }
            }
        }
        .softSurface()
        .padding(.top, 8)
    }

    private func progressRow(_ label: String, _ n: Int, _ total: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(Theme.caption).foregroundStyle(Theme.textDim)
                Spacer()
                Text("\(n) / \(total)").font(Theme.mono).foregroundStyle(Theme.text)
            }
            Meter(fraction: total == 0 ? 0 : Double(n) / Double(total))
        }
    }

    private func tileLabel(_ symbol: String, _ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Circle().fill(Theme.surfaceHigh).frame(width: 40, height: 40)
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
            }
            Spacer(minLength: 0)
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
            Text(subtitle).font(Theme.caption).foregroundStyle(Theme.textDim).lineLimit(2).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .softSurface(radius: 20, padding: 16)
    }
}

struct FloorCard: View {
    let floor: Floor
    let library: MaterialLibrary
    /// Unsaved changes since the last version (from ProjectStore.hasDraft).
    var isDraft = false

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                if floor.hasGeometry {
                    BlueprintThumbnail(floor: floor, library: library)
                } else {
                    BlueprintRenderer.paper
                    Image(systemName: "viewfinder").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.textFaint)
                }
            }
            .frame(width: 104, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))

            VStack(alignment: .leading, spacing: 8) {
                // Name and chips on one line when they fit; otherwise the chips move under the name.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(floor.name).font(Theme.title(17)).foregroundStyle(Theme.text).lineLimit(1).fixedSize()
                        floorChips(floor, isDraft: isDraft)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(floor.name).font(Theme.title(17)).foregroundStyle(Theme.text).lineLimit(2)
                        HStack(spacing: 8) { floorChips(floor, isDraft: isDraft) }
                    }
                }
                if floor.hasGeometry {
                    let confirmed = floor.walls.filter { $0.materialSource == .confirmed }.count
                    Text("\(floor.walls.count) walls · \(floor.accessPoints.count) APs")
                        .font(Theme.caption).foregroundStyle(Theme.textDim)
                    Meter(fraction: floor.walls.isEmpty ? 0 : Double(confirmed) / Double(floor.walls.count), height: 4)
                } else {
                    Text("Not scanned yet").font(Theme.caption).foregroundStyle(Theme.warn)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .softSurface(padding: 14)
    }

    @ViewBuilder
    private func floorChips(_ floor: Floor, isDraft: Bool) -> some View {
        Chip(text: "L\(floor.level)", color: Theme.accent)
        if let v = FloorVersioning.latest(floor) { Chip(text: v.title, color: Theme.textDim) }
        if floor.hasGeometry && isDraft { Chip(text: "Draft", color: Theme.warn) }
    }
}

struct SiteDetailsView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String

    var body: some View {
        NavigationStack {
            Form {
                Section("Site") {
                    TextField("Site name", text: binding(\.name))
                    TextField("Client", text: optionalBinding(\.client))
                    TextField("Address", text: optionalBinding(\.address), axis: .vertical)
                    TextField("Site contact (name, phone)", text: optionalBinding(\.contact))
                }
                .listRowBackground(Theme.surface)
                Section {
                    TextField("Surveyor", text: Binding(
                        get: { store.project(projectId)?.surveyor ?? "" },
                        set: { v in
                            AppSettingsStore.shared.settings.surveyorName = v
                            store.update(projectId) { $0.surveyor = v.isEmpty ? nil : v }
                        }))
                } header: {
                    Text("Surveyor")
                } footer: {
                    Text("Shown on the report and recorded with every change in the audit log.")
                }
                .listRowBackground(Theme.surface)
                Section("Notes") {
                    TextField("Notes", text: binding(\.notes), axis: .vertical).lineLimit(3...8)
                }
                .listRowBackground(Theme.surface)
            }
            .themedForm()
            .navigationTitle("Site details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func optionalBinding(_ key: WritableKeyPath<SiteProject, String?>) -> Binding<String> {
        Binding(get: { store.project(projectId)?[keyPath: key] ?? "" },
                set: { v in store.update(projectId) { $0[keyPath: key] = v.isEmpty ? nil : v } })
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
    /// Building the floor goes into; nil = the site's first building.
    var buildingId: String? = nil

    @State private var name = ""
    @State private var level = 1
    @State private var floorHeight = DisplayUnits.system == .metric ? "3.5" : "11.5"

    /// Floor-to-floor height typed in the display unit, in metres.
    private var floorHeightM: Double {
        DisplayUnits.toMetres(Double(floorHeight.replacingOccurrences(of: ",", with: ".")) ?? DisplayUnits.fromMetres(3.5))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. 3rd floor)", text: $name)
                    Stepper("Level \(level)", value: $level, in: -5...150)
                    HStack {
                        Text("Floor-to-floor height")
                        Spacer()
                        TextField(DisplayUnits.lengthUnit, text: $floorHeight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                        Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                    }
                } footer: {
                    Text("Elevation is estimated as level × floor-to-floor height (\(DisplayUnits.length(Double(level) * floorHeightM, digits: 1))). One scan can't measure it, so check it against drawings if you have them.")
                }
                .listRowBackground(Theme.surface)
            }
            .themedForm()
            .navigationTitle("Add floor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let h = floorHeightM
                        store.update(projectId) { p in
                            var f = Floor(id: UUID().uuidString, name: name.isEmpty ? "Level \(level)" : name,
                                          level: level, elevationM: Double(level) * h, ceilingHeightM: nil)
                            f.buildingId = buildingId ?? p.buildings?.first?.id
                            p.floors.append(f)
                        }
                        Haptics.success()
                        dismiss()
                    }.bold()
                }
            }
            .onAppear {
                let floors = store.project(projectId)?.floors ?? []
                let levels = floors.filter { buildingId == nil || $0.buildingId == buildingId }.map { $0.level }
                level = (levels.max() ?? -1) + 1
            }
        }
    }
}

#Preview("Site") {
    let store = ProjectStore.preview
    return NavigationStack { ProjectView(projectId: store.projects[0].id) }
        .environmentObject(store)
        .environmentObject(AppRouter())
        .environmentObject(LiveScanSessions.shared)
        .appColorScheme()
}
