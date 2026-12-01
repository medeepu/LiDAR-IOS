import SwiftUI

struct FloorView: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var live: LiveScanSessions
    let projectId: String
    let floorId: String
    /// Opened from the Scan tab: show the New Scan sheet right away.
    var opensNewScan = false

    @State private var scanSession: FloorScanSession?
    @State private var didAutoOpen = false
    @State private var showSaveVersion = false
    @State private var annotateSession: FloorScanSession?
    @State private var confirmRescan = false
    @State private var placeAPOnPlan = false
    @State private var inspectWall: IdentifiedString?
    @State private var editAP: AccessPoint?
    @State private var newPlanAP: AccessPoint?
    @State private var selectedId: String?
    @State private var showNewScan = false
    @State private var demoRun: DemoRun?
    @State private var showEvidence = false
    @State private var showFloorSettings = false
    @State private var showFullBlueprint = false
    @State private var showAllWalls = false
    @State private var layers = BlueprintLayers()

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    blueprintCard(floor, project)
                    statsCard(floor)
                    historyCard(floor)

                    SectionTitle(title: "Capture")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                        ActionTile(symbol: ScanSupport.isSupported ? "camera.metering.matrix" : "play.circle.fill",
                                   title: floor.hasGeometry ? "New scan" : (ScanSupport.isSupported ? "Scan floor" : "Simulate a scan"),
                                   subtitle: "From scratch or over a blueprint", highlighted: !floor.hasGeometry) {
                            if floor.hasGeometry { confirmRescan = true } else { showNewScan = true }
                        }
                        ActionTile(symbol: "arkit", title: "Mark in AR", subtitle: arSubtitle(floor),
                                   enabled: live.session(for: floorId) != nil) {
                            annotateSession = live.session(for: floorId)
                        }
                        ActionTile(symbol: placeAPOnPlan ? "checkmark.circle.fill" : "wifi.router",
                                   title: placeAPOnPlan ? "Tap the plan…" : "Place AP on plan",
                                   subtitle: placeAPOnPlan ? "Tap here again to stop" : "Approximate position",
                                   highlighted: placeAPOnPlan, enabled: floor.hasGeometry) {
                            withAnimation(.spring(response: 0.3)) { placeAPOnPlan.toggle() }
                        }
                        ActionTile(symbol: "slider.horizontal.3", title: "Floor settings",
                                   subtitle: "Level \(floor.level) · \(DisplayUnits.length(floor.elevationM, digits: 1))") {
                            showFloorSettings = true
                        }
                    }

                    if floor.hasGeometry || !floor.accessPoints.isEmpty {
                        inventory(floor, project)
                    }

                    if !floor.accessPoints.isEmpty {
                        SectionTitle(title: "Access points", trailing: "\(floor.accessPoints.count)")
                        VStack(spacing: 0) {
                            ForEach(Array(floor.accessPoints.enumerated()), id: \.element.id) { i, ap in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                Button { editAP = ap } label: { apRow(ap) }.buttonStyle(TactileStyle(scale: 0.98))
                            }
                        }
                        .softSurface(padding: 6)
                    }

                    if floor.hasGeometry {
                        SectionTitle(title: "Walls", trailing: "\(floor.walls.count)")
                        VStack(spacing: 0) {
                            let shown = showAllWalls ? floor.walls : Array(floor.walls.prefix(6))
                            ForEach(Array(shown.enumerated()), id: \.element.id) { i, w in
                                if i > 0 { Divider().overlay(Theme.hairline) }
                                Button { selectedId = w.id; inspectWall = IdentifiedString(id: w.id) } label: {
                                    wallRow(w, library: project.materials)
                                }.buttonStyle(TactileStyle(scale: 0.98))
                            }
                            if floor.walls.count > 6 {
                                Divider().overlay(Theme.hairline)
                                Button { withAnimation { showAllWalls.toggle() } } label: {
                                    Text(showAllWalls ? "Show fewer" : "Show all \(floor.walls.count) walls")
                                        .font(Theme.bodyBold).foregroundStyle(Theme.accent)
                                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                                }
                            }
                        }
                        .softSurface(padding: 6)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .themedBackground()
            .navigationTitle(floor.name)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Re-scan replaces this floor's walls, doors and objects. APs are kept, but AR-placed APs from the old scan may not line up.",
                                isPresented: $confirmRescan, titleVisibility: .visible) {
                Button("Re-scan", role: .destructive) { showNewScan = true }
            }
            .fullScreenCover(item: $scanSession) { s in
                ScanFloorView(session: s) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { annotateSession = s }
                }
            }
            .fullScreenCover(item: $annotateSession) { s in
                ARAnnotateView(projectId: projectId, floorId: floorId, session: s)
            }
            .fullScreenCover(isPresented: $showFullBlueprint) {
                BlueprintScreen(projectId: projectId, initialFloorId: floorId)
            }
            .sheet(isPresented: $showNewScan) {
                NewScanSheet(projectId: projectId, floorId: floorId) { setup in startScan(setup) }
            }
            .sheet(item: $demoRun) { run in DemoScanView(projectId: projectId, floorId: floorId, setup: run.setup) }
            .sheet(isPresented: $showEvidence) { EvidenceListView(projectId: projectId, floorId: floorId) }
            .sheet(isPresented: $showSaveVersion) {
                SaveVersionSheet(projectId: projectId, floorId: floorId).presentationDetents([.medium, .large])
            }
            .onAppear {
                RecentFloors.shared.touch(projectId: projectId, floorId: floorId)
                if opensNewScan && !didAutoOpen {
                    didAutoOpen = true
                    if floor.hasGeometry { confirmRescan = true } else { showNewScan = true }
                }
            }
            // Object types hidden in the objects list are hidden on this floor's plan too.
            .onReceive(ObjectFilters.shared.$byFloor) { all in layers.hiddenGroups = all[floorId]?.hidden ?? [] }
            .sheet(isPresented: $showFloorSettings) {
                FloorSettingsView(projectId: projectId, floorId: floorId).presentationDetents([.medium])
            }
            .sheet(item: $inspectWall) { w in
                WallInspectorView(projectId: projectId, floorId: floorId, wallId: w.id)
            }
            .sheet(item: $editAP) { ap in
                APEditorView(projectId: projectId, ap: ap, photo: photo(for: ap), onSave: { saved in
                    store.updateFloor(projectId: projectId, floorId: floorId) { f in
                        if let i = f.accessPoints.firstIndex(where: { $0.id == saved.id }) { f.accessPoints[i] = saved }
                    }
                }, onDelete: {
                    store.updateFloor(projectId: projectId, floorId: floorId) { f in f.accessPoints.removeAll { $0.id == ap.id } }
                })
            }
            .sheet(item: $newPlanAP) { ap in
                APEditorView(projectId: projectId, ap: ap, photo: nil, onSave: { saved in
                    store.updateFloor(projectId: projectId, floorId: floorId) { f in f.accessPoints.append(saved) }
                    Haptics.success()
                })
            }
        } else {
            Text("Floor not found").foregroundStyle(Theme.textDim)
        }
    }

    // MARK: Sections

    private func blueprintCard(_ floor: Floor, _ project: SiteProject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if floor.hasGeometry || !floor.accessPoints.isEmpty || floor.underlay?.isScaled == true {
                BlueprintCanvas(floor: floor, library: project.materials, selectedId: selectedId, layers: $layers,
                                showsMinimap: false,
                                onTapWall: { id in selectedId = id; inspectWall = IdentifiedString(id: id) },
                                onTapAP: { id in selectedId = id; editAP = floor.accessPoints.first { $0.id == id } },
                                onTapEmpty: placeAPOnPlan ? { p in addPlanAP(at: p, floor: floor, project: project) } : nil,
                                onExpand: { showFullBlueprint = true },
                                underlayImage: underlayImage)
                    .frame(height: 400)
                    .overlay(alignment: .top) {
                        if placeAPOnPlan {
                            Text("Tap where the AP is")
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: "#141414"))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Capsule().fill(Theme.accent))
                                .padding(.top, 12)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }
                    }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "viewfinder").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(Theme.accent)
                    Text("Not scanned yet").font(Theme.title()).foregroundStyle(Theme.text)
                    Text(ScanSupport.isSupported ? "Scan the floor room by room. Walls, doors and windows appear here."
                                                 : "Simulate a scan to see how the blueprint builds up.")
                        .font(Theme.body).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 300)
                .padding(24)
                .background(BlueprintRenderer.paper)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.6), radius: 20, y: 12)
        .padding(.top, 8)
    }

    private func inventory(_ floor: Floor, _ project: SiteProject) -> some View {
        let m = FloorMeasurements(floor: floor, library: project.materials)
        let s = m.summary!
        let unconfirmed = floor.walls.filter { $0.materialSource != .confirmed }.count
        let noID = floor.accessPoints.filter { $0.mac.isEmpty && $0.serial.isEmpty }.count
        func link(_ kind: InventoryKind) -> InventoryRoute { InventoryRoute(projectId: projectId, floorId: floorId, kind: kind) }
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Inventory and analysis")
            VStack(spacing: 0) {
                NavigationLink(value: link(.measurements)) {
                    InventoryRow(symbol: "ruler", title: "Measurements",
                                 value: DisplayUnits.area(s.grossArea.value))
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: link(.quality)) {
                    InventoryRow(symbol: "checklist", title: "Scan quality", value: m.outline.isClosed ? "closed" : "\(m.outline.openEnds.count) gaps",
                                 warning: m.outline.isClosed ? nil : "Outline has gaps")
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: link(.walls)) {
                    InventoryRow(symbol: "rectangle.split.3x1", title: "Walls", value: "\(floor.walls.count)",
                                 warning: unconfirmed > 0 ? "\(unconfirmed) unconfirmed" : nil)
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: link(.rooms)) {
                    InventoryRow(symbol: "square.dashed", title: "Rooms", value: "\(floor.rooms.count)")
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: link(.openings)) {
                    InventoryRow(symbol: "door.left.hand.open", title: "Doors and windows", value: "\(floor.openings.count)")
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: link(.accessPoints)) {
                    InventoryRow(symbol: "wifi.router", title: "Access points", value: "\(floor.accessPoints.count)",
                                 warning: noID > 0 ? "\(noID) without MAC/serial" : nil)
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: link(.objects)) {
                    InventoryRow(symbol: "cabinet", title: "Objects", value: "\(floor.obstacles.count)",
                                 warning: nil)
                }
                Divider().overlay(Theme.hairline)
                Button { showEvidence = true } label: {
                    InventoryRow(symbol: "camera.on.rectangle", title: "Scan evidence",
                                 value: evidenceSummary(floor),
                                 warning: floor.evidence == nil && floor.hasGeometry ? "No evidence from this scan" : nil)
                }
            }
            .buttonStyle(TactileStyle(scale: 0.98))
            .softSurface(padding: 6)
        }
    }

    /// Current version, draft state, and the way into the floor's history.
    private func historyCard(_ floor: Floor) -> some View {
        let latest = FloorVersioning.latest(floor)
        let draft = store.hasDraft(floor)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow("Version history")
                Spacer()
                if draft && (floor.hasGeometry || !floor.accessPoints.isEmpty) {
                    Chip(text: latest == nil ? "Not saved yet" : "Unsaved changes", color: Theme.warn)
                } else if latest != nil {
                    Chip(text: "Saved", color: Theme.good)
                }
            }
            if let v = latest {
                HStack(spacing: 12) {
                    Text(v.title).font(Theme.number(24)).foregroundStyle(Theme.text)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v.label).font(Theme.bodyBold).foregroundStyle(Theme.text)
                        Text("\(v.author) · \(v.createdAt.formatted(.relative(presentation: .named)))")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    Spacer()
                }
            } else {
                Text("No versions yet. Finishing a scan saves v1, or save one by hand.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            HStack(spacing: 10) {
                Button { showSaveVersion = true } label: { Label("Save version", systemImage: "square.and.arrow.down") }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(!draft)
                    .opacity(draft ? 1 : 0.45)
                NavigationLink(value: TimelineRoute(projectId: projectId, floorId: floorId)) {
                    Label("Timeline", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity).padding(.vertical, 15)
                        .background(Capsule().fill(Theme.surfaceHigh).overlay(Capsule().strokeBorder(Theme.hairline)))
                }
                .buttonStyle(TactileStyle())
            }
        }
        .softSurface()
    }

    private func evidenceSummary(_ floor: Floor) -> String {
        let ev = floor.evidence ?? []
        let photos = ev.filter { $0.kind == .photo }.count
        let cov = floor.scanStats?.coverage.map { " · \(Int(($0 * 100).rounded()))% covered" } ?? ""
        return "\(photos) photos\(cov)"
    }

    private func statsCard(_ floor: Floor) -> some View {
        let confirmed = floor.walls.filter { $0.materialSource == .confirmed }.count
        let measured = floor.walls.filter { $0.thicknessSource != .materialDefault }.count
        return HStack {
            StatTile(value: "\(floor.walls.count)", label: "Walls")
            StatTile(value: "\(measured)", label: "Measured", tint: Theme.accent)
            StatTile(value: "\(confirmed)", label: "Confirmed", tint: Theme.good)
            StatTile(value: "\(floor.accessPoints.count)", label: "APs", tint: Theme.ap)
        }
        .softSurface()
    }

    private func apRow(_ ap: AccessPoint) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.ap.opacity(0.14)).frame(width: 40, height: 40)
                Image(systemName: "wifi.router.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ap)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(ap.name).font(Theme.bodyBold).foregroundStyle(Theme.text)
                Text("\(ap.mac.isEmpty ? "No MAC yet" : ap.mac) · \(ap.mountHeightM.metres) · \(ap.mounting.label)")
                    .font(Theme.caption).foregroundStyle(ap.mac.isEmpty ? Theme.warn : Theme.textDim)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(12)
        .contentShape(Rectangle())
    }

    private func wallRow(_ w: Wall, library: MaterialLibrary) -> some View {
        let m = library.material(w.materialId)
        return HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: m.colorHex)).frame(width: 6, height: 38)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(m.name).font(Theme.bodyBold).foregroundStyle(Theme.text).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("\(w.id) · \(w.length.metres) · \(w.thicknessM.cm)").font(Theme.caption).foregroundStyle(Theme.textDim)
                    if w.thicknessSource != .materialDefault { Chip(text: "MEASURED", color: Theme.accent) }
                    if w.materialSource != .confirmed { Chip(text: "UNCONFIRMED", color: Theme.warn) }
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
        }
        .padding(12)
        .contentShape(Rectangle())
    }

    private func arSubtitle(_ floor: Floor) -> String {
        if !ScanSupport.isSupported { return "Needs a LiDAR iPhone" }
        if live.session(for: floorId) == nil { return floor.hasGeometry ? "Re-scan to resume AR" : "Scan first" }
        return "APs, materials, thickness"
    }

    private func startScan(_ setup: ScanSetup) {
        if ScanSupport.isSupported {
            scanSession = live.start(projectId: projectId, floorId: floorId, setup: setup, underlay: floor?.underlay)
        } else {
            demoRun = DemoRun(setup: setup)
        }
    }

    /// One simulated scan run (sheet item).
    struct DemoRun: Identifiable {
        let id = UUID()
        var setup: ScanSetup
    }

    private var underlayImage: UIImage? {
        BlueprintImporter.image(for: floor?.underlay, store: store, projectId: projectId)
    }

    private func addPlanAP(at p: Vec2, floor: Floor, project: SiteProject) {
        let defaults = AppSettingsStore.shared.settings
        var ap = AccessPoint(
            id: IDMaker.next(prefix: "ap", existing: project.floors.flatMap { $0.accessPoints.map { $0.id } }),
            name: APNaming.next(pattern: defaults.apNamePattern, project: project, floor: floor),
            position: p, mountHeightM: defaults.apMountHeightM, mounting: defaults.apMounting, placement: .planTap)
        ap.model = defaults.apModel
        ap.vendor = defaults.apVendor.isEmpty ? nil : defaults.apVendor
        newPlanAP = ap
    }

    private func photo(for ap: AccessPoint) -> UIImage? {
        guard let f = ap.photoFile else { return nil }
        return UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: f).path)
    }
}

extension FloorScanSession: Identifiable {
    nonisolated var id: String { floorId }
}

// MARK: Floor settings

struct FloorSettingsView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }

    var body: some View {
        NavigationStack {
            Form {
                if let floor {
                    Section {
                        TextField("Name", text: binding(\.name, floor.name))
                        Stepper("Level \(floor.level)", value: binding(\.level, floor.level), in: -5...150)
                        HStack {
                            Text("Elevation")
                            Spacer()
                            TextField(DisplayUnits.lengthUnit,
                                      value: Binding(get: { DisplayUnits.fromMetres(floor.elevationM) },
                                                     set: { v in store.updateFloor(projectId: projectId, floorId: floorId) { $0.elevationM = DisplayUnits.toMetres(v) } }),
                                      format: .number.precision(.fractionLength(2)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                            Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                        }
                        if let c = floor.ceilingHeightM { LabeledContent("Tallest wall scanned", value: c.metres) }
                        TextField("Floor notes", text: Binding(get: { floor.notes ?? "" },
                                                               set: { v in store.updateFloor(projectId: projectId, floorId: floorId) { $0.notes = v.isEmpty ? nil : v } }),
                                  axis: .vertical)
                            .lineLimit(2...6)
                    } footer: {
                        Text("Elevation stacks floors for cross-floor AP distances. A scan can't measure it, so enter it from drawings or by level.")
                    }
                    .listRowBackground(Theme.surface)
                    if let buildings = store.project(projectId)?.buildings, buildings.count > 1 {
                        Section {
                            Picker("Building", selection: binding(\.buildingId, floor.buildingId)) {
                                ForEach(buildings) { b in Text(b.name).tag(Optional(b.id)) }
                            }
                        } footer: {
                            Text("Moves this floor, with its history, to another building of the site.")
                        }
                        .listRowBackground(Theme.surface)
                    }
                }
            }
            .themedForm()
            .navigationTitle("Floor settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func binding<T>(_ key: WritableKeyPath<Floor, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { floor?[keyPath: key] ?? fallback },
                set: { v in store.updateFloor(projectId: projectId, floorId: floorId) { $0[keyPath: key] = v } })
    }
}

// MARK: Full-screen blueprint

struct BlueprintScreen: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let initialFloorId: String

    @State private var floorId: String = ""
    @State private var layers = BlueprintLayers()
    @State private var selectedId: String?
    @State private var inspectWall: IdentifiedString?
    @State private var editAP: AccessPoint?

    private var project: SiteProject? { store.project(projectId) }

    var body: some View {
        ZStack(alignment: .top) {
            if let project, let floor = project.floors.first(where: { $0.id == floorId }) {
                BlueprintCanvas(floor: floor, library: project.materials, selectedId: selectedId, layers: $layers,
                                onTapWall: { id in selectedId = id; inspectWall = IdentifiedString(id: id) },
                                onTapAP: { id in selectedId = id; editAP = floor.accessPoints.first { $0.id == id } },
                                underlayImage: BlueprintImporter.image(for: floor.underlay, store: store, projectId: projectId))
                    .id(floor.id)   // refit when switching floors
                    .padding(.top, 70)
            }
            topBar
        }
        .background(BlueprintRenderer.paper.ignoresSafeArea())
        .onAppear { if floorId.isEmpty { floorId = initialFloorId } }
        .sheet(item: $inspectWall) { w in WallInspectorView(projectId: projectId, floorId: floorId, wallId: w.id) }
        .sheet(item: $editAP) { ap in
            APEditorView(projectId: projectId, ap: ap, photo: nil, onSave: { saved in
                store.updateFloor(projectId: projectId, floorId: floorId) { f in
                    if let i = f.accessPoints.firstIndex(where: { $0.id == saved.id }) { f.accessPoints[i] = saved }
                }
            })
        }
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                        .frame(width: 38, height: 38).background(Circle().fill(Theme.surfaceHigh.opacity(0.92)))
                }
                .buttonStyle(TactileStyle(scale: 0.9))
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(project?.name ?? "", color: Theme.accent)
                    Text(project?.floors.first { $0.id == floorId }?.name ?? "")
                        .font(Theme.title(17)).foregroundStyle(Theme.text)
                }
                Spacer()
            }
            if let floors = project?.floors.sorted(by: { $0.level < $1.level }), floors.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(floors) { f in
                            FilterChip(text: "L\(f.level) · \(f.name)", selected: f.id == floorId) {
                                selectedId = nil
                                floorId = f.id
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.trailing, 50)   // leave room for the canvas controls
    }
}

#Preview("Floor") {
    let store = ProjectStore.preview
    let p = store.projects[0]
    return NavigationStack { FloorView(projectId: p.id, floorId: p.floors[0].id) }
        .environmentObject(store)
        .environmentObject(LiveScanSessions.shared)
        .preferredColorScheme(.dark)
}

#Preview("Blueprint") {
    let store = ProjectStore.preview
    let p = store.projects[0]
    return BlueprintScreen(projectId: p.id, initialFloorId: p.floors[0].id)
        .environmentObject(store)
        .preferredColorScheme(.dark)
}
