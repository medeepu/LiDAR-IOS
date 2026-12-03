import SwiftUI
import ARKit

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
    @State private var arTarget: ARMarkTarget?
    /// The floor has a saved map of the space that still matches its plan (FloorMapStore).
    @State private var hasFloorMap = false
    @State private var openingAR = false
    @State private var confirmRescan = false
    @State private var showPatchPicker = false
    @State private var showAddRooms = false
    /// A checkpointed Add rooms session waiting to be placed by hand (finished from the floor page).
    @State private var placingSession: FloorScanSession?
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
    @State private var fullMode: PlanViewMode?
    @State private var showDevices = false
    @State private var showRetention = false
    @State private var openDevice: IdentifiedString?
    @State private var showAllWalls = false
    @State private var showConfirmMaterials = false
    @State private var layers = BlueprintLayers(prefs: AppSettingsStore.shared.settings.views)
    @State private var checkpoint: ScanCheckpoint.Info?
    @State private var loadingPause = false
    @State private var confirmDiscardCheckpoint = false
    @State private var checkpointMessage: String?

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor {
            // Lengths on this site use its own units when it overrides the app setting.
            let _ = SiteUnits.apply(project)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let checkpoint { resumeCard(checkpoint) }
                    if let checkpointMessage {
                        Label(checkpointMessage, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    blueprintCard(floor, project)
                    statsCard(floor)
                    historyCard(floor)
                    if floor.hasGeometry && ((floor.scanSessions?.count ?? 0) > 1 || !FloorGaps.find(floor).isEmpty) {
                        FloorSessionsCard(projectId: projectId, floor: floor) { showAddRooms = true }
                    }
                    SurveyChangesCard(projectId: projectId, floor: floor)

                    materialsBanner(floor)

                    SectionTitle(title: "Capture")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                        ActionTile(symbol: ScanSupport.isSupported ? "camera.metering.matrix" : "play.circle.fill",
                                   title: floor.hasGeometry ? "Re-scan" : (ScanSupport.isSupported ? "Scan floor" : "Simulate a scan"),
                                   subtitle: floor.hasGeometry ? "Add rooms, patch a room or start over" : "From scratch or over a blueprint",
                                   highlighted: !floor.hasGeometry) {
                            if floor.hasGeometry { confirmRescan = true } else { showNewScan = true }
                        }
                        ActionTile(symbol: "arkit", title: "Mark in AR", subtitle: arSubtitle(floor),
                                   enabled: (live.session(for: floorId) != nil || hasFloorMap) && !openingAR) {
                            openAR()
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
                        if floor.hasGeometry && ScanSupport.isSupported {
                            ActionTile(symbol: "plus.square.dashed", title: "Add rooms",
                                       subtitle: "Scan more of this floor, keep the rest") {
                                showAddRooms = true
                            }
                        }
                        if floor.hasGeometry && !floor.rooms.isEmpty && ScanSupport.isSupported {
                            ActionTile(symbol: "square.dashed.inset.filled", title: "Patch a room",
                                       subtitle: "Re-scan one room, keep the rest") {
                                showPatchPicker = true
                            }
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
            .sheet(isPresented: $confirmRescan) {
                // An existing floor: add rooms, patch a room or start over, in the floor's own space
                // type. The full new-scan setup is only for a floor's first scan.
                RescanChooser(floor: floor,
                              onAddRooms: { showAddRooms = true },
                              onPatch: { showPatchPicker = true },
                              onStartOver: { startScan(ScanSetup.rescan(of: floor, settings: AppSettingsStore.shared.settings)) })
                    .presentationDetents([.medium, .large])
            }
            .fullScreenCover(item: $scanSession) { s in
                ScanFloorView(session: s) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { openAR() }
                }
            }
            .fullScreenCover(item: $arTarget) { t in
                ARAnnotateView(projectId: projectId, floorId: floorId, arSession: t.arSession, initialMap: t.map)
            }
            .fullScreenCover(isPresented: $showFullBlueprint) {
                BlueprintScreen(projectId: projectId, initialFloorId: floorId, initialMode: fullMode)
            }
            .sheet(isPresented: $showPatchPicker) {
                PatchRoomPicker(floor: floor, hasFloorMap: hasFloorMap) { roomId in
                    let setup = ScanSetup().with(environment: floor.surveyEnvironment ?? .office)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startScan(setup, patchRoomId: roomId) }
                }
                .presentationDetents([.medium, .large])
            }
            .fullScreenCover(item: $placingSession) { s in
                PlaceRoomsHost(session: s) {
                    if s.needsReview { s.completeReview(store: store, retention: AppSettingsStore.shared.settings.retention) }
                    if case .failed(let m) = s.state { checkpointMessage = m } else { checkpointMessage = s.lastSummary }
                    placingSession = nil
                    refreshCheckpoint()
                }
            }
            .sheet(isPresented: $showAddRooms) {
                AddRoomsSheet(projectId: projectId, floor: floor, hasFloorMap: hasFloorMap) { near in
                    let setup = ScanSetup().with(environment: floor.surveyEnvironment ?? .office)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { startScan(setup, addRooms: AddRoomsStart(near: near)) }
                }
            }
            .sheet(isPresented: $showNewScan) {
                NewScanSheet(projectId: projectId, floorId: floorId) { setup in startScan(setup) }
            }
            .sheet(item: $demoRun) { run in DemoScanView(projectId: projectId, floorId: floorId, setup: run.setup) }
            .sheet(isPresented: $showEvidence) { EvidenceListView(projectId: projectId, floorId: floorId) }
            .sheet(isPresented: $showConfirmMaterials) { MaterialConfirmView(projectId: projectId, floorId: floorId) }
            .sheet(isPresented: $showDevices) { DevicesScreen(projectId: projectId, floorId: floorId) }
            .sheet(isPresented: $showRetention) { FloorRetentionView(projectId: projectId, floorId: floorId) }
            .sheet(item: $openDevice) { d in DeviceDetailView(projectId: projectId, floorId: floorId, deviceId: d.id) }
            .confirmSheet(isPresented: $confirmDiscardCheckpoint) {
                ConfirmSpec(title: "Discard the interrupted scan?",
                            message: "The rooms saved from it are removed. The floor's current plan is not changed.",
                            confirmLabel: "Discard rooms") {
                    ScanCheckpoint.clear(projectId: projectId, floorId: floorId, store: store)
                    refreshCheckpoint()
                }
            }
            .onAppear { refreshCheckpoint() }
            .onChange(of: scanSession == nil) { _, _ in refreshCheckpoint() }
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

    /// Walls whose material isn't confirmed yet, with one button to the grouped Confirm materials screen.
    @ViewBuilder
    private func materialsBanner(_ floor: Floor) -> some View {
        let open = floor.walls.filter { $0.materialSource != .confirmed }
        if floor.hasGeometry && !open.isEmpty {
            let unknown = open.filter { $0.materialSource == .none }.count
            Button { showConfirmMaterials = true } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.warn.opacity(0.15)).frame(width: 36, height: 36)
                        Image(systemName: "checklist").font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.warn)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Confirm wall materials").font(Theme.bodyBold).foregroundStyle(Theme.text)
                        Text(unknown > 0 ? "\(open.count) of \(floor.walls.count) walls to check, \(unknown) not identified"
                                         : "\(open.count) of \(floor.walls.count) walls suggested, not yet confirmed")
                            .font(Theme.caption).foregroundStyle(Theme.textDim)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textFaint)
                }
                .softSurface(padding: 14)
            }
            .buttonStyle(TactileStyle(scale: 0.98))
        }
    }

    private func blueprintCard(_ floor: Floor, _ project: SiteProject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if floor.hasGeometry || !floor.accessPoints.isEmpty || floor.underlay?.isScaled == true {
                BlueprintCanvas(floor: floor, library: project.materials, selectedId: selectedId, layers: $layers,
                                showsMinimap: false,
                                onTapWall: { id in selectedId = id; inspectWall = IdentifiedString(id: id) },
                                onTapAP: { id in selectedId = id; editAP = floor.accessPoints.first { $0.id == id } },
                                onTapEmpty: placeAPOnPlan ? { p in addPlanAP(at: p, floor: floor, project: project) } : nil,
                                onExpand: { fullMode = nil; showFullBlueprint = true },
                                underlayImage: underlayImage,
                                cableStatus: CablePlanner.statuses(project: project, floorId: floor.id),
                                beamwidths: APDefaults.beamwidths(floor),
                                ghosts: FloorStacking.ghosts(for: floor, in: project),
                                onTapDevice: { id in selectedId = id; openDevice = IdentifiedString(id: id) })
                    .frame(height: 400)
                    .overlay(alignment: .bottomTrailing) {
                        Button { fullMode = .model3D; showFullBlueprint = true } label: {
                            Label("3D", systemImage: "cube").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .liquidGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(TactileStyle(scale: 0.92))
                        .padding(12)
                        .accessibilityLabel("Open the 3D model")
                    }
                    .overlay(alignment: .top) {
                        if placeAPOnPlan {
                            Text("Tap where the AP is")
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.onAccent)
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
                NavigationLink(value: ReadinessRoute(projectId: projectId, floorId: floorId)) {
                    ReadinessSummaryRow(readiness: SurveyReadiness.evaluate(floor: floor, project: project,
                                                                            requireMountPhoto: AppSettingsStore.shared.settings.requireMountPhoto))
                }
                Divider().overlay(Theme.hairline)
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
                NavigationLink(value: PlannerRoute(projectId: projectId, floorId: floorId)) {
                    InventoryRow(symbol: "checkmark.seal", title: "Coverage and planner",
                                 value: "\((floor.plans ?? []).count) plans",
                                 warning: nil)
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: ZonesRoute(projectId: projectId, floorId: floorId)) {
                    InventoryRow(symbol: "square.dashed.inset.filled", title: "Planner zones",
                                 value: "\((floor.zones ?? []).count)",
                                 warning: nil)
                }
                Divider().overlay(Theme.hairline)
                NavigationLink(value: InfraRoute(projectId: projectId, floorId: floorId)) {
                    let runs = floor.cableRuns ?? []
                    let over = CablePlanner.statuses(project: project, floorId: floor.id).values.filter { $0 == .over }.count
                    InventoryRow(symbol: "cable.connector", title: "Closets and cables",
                                 value: "\((floor.closets ?? []).count) closets · \(runs.count) runs",
                                 warning: over > 0 ? "\(over) over \(Int(CablePlanner.permanentLinkLimitM)) m" : nil)
                }
                Divider().overlay(Theme.hairline)
                Button { showEvidence = true } label: {
                    InventoryRow(symbol: "camera.on.rectangle", title: "Scan evidence",
                                 value: evidenceSummary(floor),
                                 warning: floor.evidence == nil && floor.hasGeometry ? "No evidence from this scan" : nil)
                }
                Divider().overlay(Theme.hairline)
                Button { showDevices = true } label: {
                    let toReview = (floor.devices ?? []).filter { $0.status == .suggested }.count
                    InventoryRow(symbol: "network", title: "IT & IoT devices", value: "\(floor.activeDevices.count)",
                                 warning: toReview > 0 ? "\(toReview) to review" : nil)
                }
                Divider().overlay(Theme.hairline)
                Button { showRetention = true } label: {
                    InventoryRow(symbol: "internaldrive", title: "Scan data to keep", value: "\(floor.scanFiles.count) files")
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
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.glassFill).glassRim(RoundedRectangle(cornerRadius: 12, style: .continuous)))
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

    // MARK: Interrupted scan

    private func refreshCheckpoint() {
        checkpoint = ScanSupport.isSupported ? ScanCheckpoint.info(projectId: projectId, floorId: floorId, store: store) : nil
        hasFloorMap = floor.map { FloorMapStore.usableRecord(for: $0, projectId: projectId, store: store) != nil } ?? false
    }

    // MARK: AR marking

    /// What AR marking runs on: the scan's live session, or a new one that lines up with the
    /// floor's saved map first.
    struct ARMarkTarget: Identifiable {
        let id = UUID()
        let arSession: ARSession
        let map: ARWorldMap?
    }

    /// Opens AR marking in the floor's coordinates: the live scan session when it has them,
    /// otherwise a new session lined up with the floor's saved map (read off the main thread).
    private func openAR() {
        if let s = live.session(for: floorId) {
            arTarget = ARMarkTarget(arSession: s.arSession, map: nil)
            return
        }
        guard let floor else { return }
        openingAR = true
        Task {
            let map = await FloorMapStore.load(for: floor, projectId: projectId, store: store)
            openingAR = false
            guard let map else {
                hasFloorMap = false
                checkpointMessage = "This floor has no saved map of the space that matches its plan. Scan it again to mark in AR."
                return
            }
            // Only one AR session runs at a time: the kept scan sessions stay paused.
            arTarget = ARMarkTarget(arSession: ARSession(), map: map)
        }
    }

    private func resumeCard(_ info: ScanCheckpoint.Info) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let p = info.pause {
                Label("Scan paused", systemImage: "pause.circle.fill").font(Theme.bodyBold).foregroundStyle(Theme.accent)
                Text("\(info.rooms) room(s) and \(p.photos.count) photo(s) saved \(p.pausedAt.formatted(date: .abbreviated, time: .shortened))"
                     + (p.parts > 1 ? ", in \(p.parts) parts" : "") + ". " + p.resumeAdvice)
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            } else {
                Label("Scan interrupted", systemImage: "exclamationmark.arrow.circlepath").font(Theme.bodyBold).foregroundStyle(Theme.warn)
                Text("\(info.rooms) room(s) were saved \(info.savedAt.formatted(.relative(presentation: .named))) before the scan stopped. Finish the floor with them, or keep scanning. Rooms scanned now use a new AR session, so check that they line up with the saved ones.")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            if AddRoomsCheckpoint.read(in: ScanCheckpoint.folder(projectId: projectId, floorId: floorId, store: store)) != nil {
                Label("Adding rooms: these rooms are added to the floor, the rest stays.", systemImage: "plus.square.dashed")
                    .font(Theme.caption).foregroundStyle(Theme.textDim)
            }
            HStack(spacing: 10) {
                Button("Finish with \(info.rooms)") { finishFromCheckpoint() }.buttonStyle(GhostButtonStyle())
                Button(info.pause != nil ? "Continue scan" : "Keep scanning") { resumeFromCheckpoint() }.buttonStyle(PrimaryButtonStyle())
            }
            .disabled(loadingPause)
            Button("Discard saved rooms", role: .destructive) { confirmDiscardCheckpoint = true }
                .font(.system(size: 13, weight: .semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .softSurface()
        .padding(.top, 8)
    }

    private func checkpointSession(_ paused: ScanCheckpoint.Loaded?) -> FloorScanSession {
        let setup = paused?.record.setup ?? ScanSetup.defaults(for: AppSettingsStore.shared.settings.defaultScanMode)
        let s = live.start(projectId: projectId, floorId: floorId, setup: setup, underlay: floor?.underlay)
        let folder = ScanCheckpoint.folder(projectId: projectId, floorId: floorId, store: store)
        s.checkpointFolder = folder
        s.preload(ScanCheckpoint.load(projectId: projectId, floorId: floorId, store: store))
        // An Add rooms session finished or continued later still adds its rooms.
        if let add = AddRoomsCheckpoint.read(in: folder) { s.restoreAppend(add, floor: floor) }
        if let paused { s.restore(paused) }
        return s
    }

    /// Reads a paused scan's map, mesh and photos off the main thread (they can be tens of MB).
    private func loadPaused() async -> ScanCheckpoint.Loaded? {
        guard checkpoint?.pause != nil else { return nil }
        let folder = ScanCheckpoint.folder(projectId: projectId, floorId: floorId, store: store)
        loadingPause = true
        checkpointMessage = "Loading the paused scan…"
        let loaded = await Task.detached(priority: .userInitiated) { ScanCheckpoint.loadPause(in: folder) }.value
        loadingPause = false
        checkpointMessage = nil
        return loaded
    }

    private func resumeFromCheckpoint() {
        Task {
            let s = checkpointSession(await loadPaused())
            guard !s.rooms.isEmpty else {
                checkpointMessage = "The saved rooms could not be read on this version of iOS. Start a new scan."
                return
            }
            scanSession = s
        }
    }

    private func finishFromCheckpoint() {
        Task {
            let s = checkpointSession(await loadPaused())
            guard !s.rooms.isEmpty else {
                checkpointMessage = "The saved rooms could not be read on this version of iOS. Start a new scan."
                return
            }
            checkpointMessage = "Merging the saved rooms…"
            await s.finish(store: store)
            if s.state == .placing {
                // Add rooms that couldn't be lined up: place them by hand, then finish as below.
                checkpointMessage = nil
                placingSession = s
                return
            }
            // No scan screen opens here, so there is no review: apply the defaults from Settings.
            if s.needsReview { s.completeReview(store: store, retention: AppSettingsStore.shared.settings.retention) }
            if case .failed(let m) = s.state { checkpointMessage = m } else { checkpointMessage = s.lastSummary }
            refreshCheckpoint()
        }
    }

    private func arSubtitle(_ floor: Floor) -> String {
        if !ScanSupport.isSupported { return "Needs a LiDAR iPhone" }
        if openingAR { return "Loading the floor's map…" }
        if live.session(for: floorId) == nil && !hasFloorMap { return floor.hasGeometry ? "Re-scan to resume AR" : "Scan first" }
        return "APs, materials, thickness"
    }

    /// Add rooms: where the session starts (a doorway into unscanned space), if one was picked.
    struct AddRoomsStart { var near: Vec2? }

    private func startScan(_ setup: ScanSetup, patchRoomId: String? = nil, addRooms: AddRoomsStart? = nil) {
        if ScanSupport.isSupported {
            // A new scan replaces whatever an interrupted one left behind.
            ScanCheckpoint.clear(projectId: projectId, floorId: floorId, store: store)
            if let addRooms, let floor {
                Task {
                    // The map of the area the surveyor starts in (read off the main thread).
                    let l = await FloorMapStore.loadForAddRooms(floor: floor, near: addRooms.near, projectId: projectId, store: store)
                    let s = live.start(projectId: projectId, floorId: floorId, setup: setup, underlay: floor.underlay)
                    s.checkpointFolder = ScanCheckpoint.folder(projectId: projectId, floorId: floorId, store: store)
                    s.appendMode = true
                    s.appendNear = addRooms.near
                    s.ghostSource = floor
                    s.appendVersionLabel = "Add rooms"
                    if let l { s.lineUp(forAddRooms: l) }
                    s.scanNotice = "Adding rooms: start in the doorway and scan a few metres of the room you came from, then carry on into the new rooms. Earlier rooms stay as they are."
                    s.saveAppendCheckpoint()
                    scanSession = s
                }
                return
            }
            Task {
                // A re-scan lines up with the floor's saved map first, so it lands in the floor's
                // coordinates. Without one, the scan is lined up by its walls when it finishes.
                let map: ARWorldMap?
                if let floor, floor.hasGeometry { map = await FloorMapStore.load(for: floor, projectId: projectId, store: store) } else { map = nil }
                let s = live.start(projectId: projectId, floorId: floorId, setup: setup, underlay: floor?.underlay)
                s.checkpointFolder = ScanCheckpoint.folder(projectId: projectId, floorId: floorId, store: store)
                if let map { s.lineUp(withFloorMap: map) }
                if let patchRoomId, let room = floor?.rooms.first(where: { $0.id == patchRoomId }) {
                    s.patchRoomId = patchRoomId
                    s.scanNotice = "Patching \(room.name): scan only this room, then tap Done and Finish floor. The rest of the floor stays as it is."
                }
                scanSession = s
            }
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
        let defaults = AppSettingsStore.shared.settings.effective(for: project)
        var ap = AccessPoint(
            id: IDMaker.next(prefix: "ap", existing: project.floors.flatMap { $0.accessPoints.map { $0.id } }),
            name: APNaming.next(pattern: defaults.apNamePattern, project: project, floor: floor),
            position: p, mountHeightM: defaults.apMountHeightM, mounting: defaults.apMounting, placement: .planTap)
        ap.model = defaults.apModel
        ap.vendor = defaults.apVendor.isEmpty ? nil : defaults.apVendor
        APDefaults.applyCatalogue(to: &ap, rf: store.project(projectId)?.rf)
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
    @State private var measureCeiling = false

    private var floor: Floor? { store.project(projectId)?.floors.first { $0.id == floorId } }

    /// Typed slab thickness in cm to metres; anything outside 2 to 150 cm clears it.
    private static func slabMetres(fromCentimetres cm: Double?) -> Double? {
        guard let cm, cm > 2, cm < 150 else { return nil }
        return cm / 100
    }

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
                        HStack {
                            Text("Ceiling height")
                            Spacer()
                            TextField("not set",
                                      value: Binding(get: { floor.ceilingHeightM.map { DisplayUnits.fromMetres($0) } },
                                                     set: { v in store.updateFloor(projectId: projectId, floorId: floorId) {
                                                         $0.ceilingHeightM = v.map { DisplayUnits.toMetres($0) }
                                                         $0.ceilingSource = "manual"; $0.ceilingNote = nil
                                                     } }),
                                      format: .number.precision(.fractionLength(2)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                            Text(DisplayUnits.lengthUnit).foregroundStyle(Theme.textDim)
                        }
                        if let note = floor.ceilingNote {
                            Label(note, systemImage: "ruler").font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        if ScanSupport.isSupported {
                            Button { measureCeiling = true } label: { Label("Measure the ceiling with AR", systemImage: "arrow.up.and.down.text.horizontal") }
                        }
                        if FloorStacking.isHighCeiling(floor) {
                            Label("High ceiling: LiDAR reaches about 5 m, so a scanned height above that is a lower bound. Measure it with AR (plane estimate), or type it from drawings or a laser measure. The planner keeps APs at or below it.",
                                  systemImage: "arrow.up.to.line")
                                .font(Theme.caption).foregroundStyle(Theme.warn)
                        }
                        Picker("Space type", selection: Binding(
                            get: { floor.surveyEnvironment ?? .office },
                            set: { v in store.updateFloor(projectId: projectId, floorId: floorId) { $0.surveyEnvironment = v } })) {
                            ForEach(SurveyEnvironment.allCases) { e in Label(e.title, systemImage: e.symbol).tag(e) }
                        }
                        Picker("Slab under this floor", selection: binding(\.slabMaterialId, floor.slabMaterialId)) {
                            Text("Site default").tag(String?.none)
                            ForEach((store.project(projectId)?.materials ?? .defaults).materials(for: .slab)) { m in Text(m.name).tag(Optional(m.id)) }
                        }
                        HStack {
                            Text("Slab thickness")
                            Spacer()
                            TextField("typical", value: Binding(
                                get: { floor.slabThicknessM.map { $0 * 100 } },
                                set: { v in store.updateFloor(projectId: projectId, floorId: floorId) { f in
                                    f.slabThicknessM = Self.slabMetres(fromCentimetres: v)
                                } }),
                                      format: .number.precision(.fractionLength(0)))
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                            Text("cm").foregroundStyle(Theme.textDim)
                        }
                        if let gap = FloorStacking.storeyGap(floor, in: store.project(projectId)) {
                            Text(String(format: "Storey height minus ceiling height leaves %.0f cm for the slab and the void above the ceiling.", gap * 100))
                                .font(Theme.caption).foregroundStyle(Theme.textDim)
                        }
                        TextField("Floor notes", text: Binding(get: { floor.notes ?? "" },
                                                               set: { v in store.updateFloor(projectId: projectId, floorId: floorId) { $0.notes = v.isEmpty ? nil : v } }),
                                  axis: .vertical)
                            .lineLimit(2...6)
                    } footer: {
                        Text("Space type sets what re-scans ask for and what RF readiness needs. Elevation stacks floors for cross-floor AP distances and signal through the slab. A scan can't measure it, so enter it from drawings or by level. The scan sets the ceiling height from the tallest wall; correct it here.")
                    }
                    .listRowBackground(Theme.glassFill)
                    if let buildings = store.project(projectId)?.buildings, buildings.count > 1 {
                        Section {
                            Picker("Building", selection: binding(\.buildingId, floor.buildingId)) {
                                ForEach(buildings) { b in Text(b.name).tag(Optional(b.id)) }
                            }
                        } footer: {
                            Text("Moves this floor, with its history, to another building of the site.")
                        }
                        .listRowBackground(Theme.glassFill)
                    }
                }
            }
            .themedForm()
            .navigationTitle("Floor settings")
            .fullScreenCover(isPresented: $measureCeiling) { CeilingEstimateView(projectId: projectId, floorId: floorId) }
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
    /// Nil opens the view chosen in Settings › Views.
    var initialMode: PlanViewMode? = nil

    @State private var floorId: String = ""
    @State private var mode: PlanViewMode = AppSettingsStore.shared.settings.views.defaultMode
    @State private var layers = BlueprintLayers(prefs: AppSettingsStore.shared.settings.views)
    @State private var prefs3D = AppSettingsStore.shared.settings.views
    @State private var show3DLayers = false
    @State private var camera3D = Model3DCameraRequest()
    @State private var selectedId: String?
    @State private var inspectWall: IdentifiedString?
    @State private var editAP: AccessPoint?
    @State private var openDevice: IdentifiedString?

    private var project: SiteProject? { store.project(projectId) }

    var body: some View {
        ZStack(alignment: .top) {
            if let project, let floor = project.floors.first(where: { $0.id == floorId }) {
                Group {
                    switch mode {
                    case .plan2D:
                        BlueprintCanvas(floor: floor, library: project.materials, selectedId: selectedId, layers: $layers,
                                        onTapWall: { id in selectedId = id; inspectWall = IdentifiedString(id: id) },
                                        onTapAP: { id in selectedId = id; editAP = floor.accessPoints.first { $0.id == id } },
                                        underlayImage: BlueprintImporter.image(for: floor.underlay, store: store, projectId: projectId),
                                        cableStatus: CablePlanner.statuses(project: project, floorId: floor.id),
                                        beamwidths: APDefaults.beamwidths(floor),
                                        onTapDevice: { id in selectedId = id; openDevice = IdentifiedString(id: id) })
                    case .model3D:
                        Model3DView(project: project, floorId: floor.id, prefs: prefs3D, camera: camera3D) { pick in
                            switch pick {
                            case .wall(let id): inspectWall = IdentifiedString(id: id)
                            case .ap(let id): editAP = floor.accessPoints.first { $0.id == id }
                            case .device(let id): openDevice = IdentifiedString(id: id)
                            case .object: break
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            Button { show3DLayers = true } label: {
                                Image(systemName: "square.3.layers.3d").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                                    .frame(width: 40, height: 40).liquidGlass(in: Circle(), interactive: true)
                            }
                            .buttonStyle(TactileStyle(scale: 0.92))
                            .padding(12)
                            .accessibilityLabel("3D layers")
                        }
                        .overlay(alignment: .bottom) { viewpointBar }
                    case .scanMesh:
                        ScanMeshView(url: meshURL(floor))
                    }
                }
                .id(floor.id + mode.rawValue)   // refit when switching floors or views
                .padding(.top, 116)
            }
            topBar
        }
        .background(BlueprintRenderer.paper.ignoresSafeArea())
        .onAppear {
            if floorId.isEmpty { floorId = initialFloorId }
            if let initialMode { mode = initialMode }
        }
        .sheet(item: $inspectWall) { w in WallInspectorView(projectId: projectId, floorId: floorId, wallId: w.id) }
        .sheet(item: $openDevice) { d in DeviceDetailView(projectId: projectId, floorId: floorId, deviceId: d.id) }
        .sheet(isPresented: $show3DLayers) { Model3DLayersSheet(prefs: $prefs3D) }
        .sheet(item: $editAP) { ap in
            APEditorView(projectId: projectId, ap: ap, photo: nil, onSave: { saved in
                store.updateFloor(projectId: projectId, floorId: floorId) { f in
                    if let i = f.accessPoints.firstIndex(where: { $0.id == saved.id }) { f.accessPoints[i] = saved }
                }
            })
        }
    }

    /// 3D, Top and Front: the camera glides to that view (tap again to re-centre).
    private var viewpointBar: some View {
        HStack(spacing: 4) {
            ForEach(Model3DViewpoint.allCases) { v in
                Button {
                    Haptics.select()
                    camera3D = Model3DCameraRequest(viewpoint: v, nonce: camera3D.nonce + 1)
                } label: {
                    Label(v.title, systemImage: v.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(camera3D.viewpoint == v ? Theme.onAccent : Theme.text)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background { if camera3D.viewpoint == v { Capsule().fill(Theme.accentGradient) } }
                }
                .buttonStyle(TactileStyle(scale: 0.94))
            }
        }
        .padding(5)
        .liquidGlass(in: Capsule())
        .padding(.bottom, 24)
    }

    /// The newest LiDAR mesh file of the floor's scans.
    private func meshURL(_ f: Floor) -> URL? {
        guard let name = f.scanFiles.filter({ $0.hasSuffix("_mesh.obj") }).sorted().last else { return nil }
        let url = store.assetURL(projectId: projectId, file: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.text)
                        .frame(width: 40, height: 40).liquidGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(TactileStyle(scale: 0.9))
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(project?.name ?? "", color: Theme.accent)
                    Text(project?.floors.first { $0.id == floorId }?.name ?? "")
                        .font(Theme.title(17)).foregroundStyle(Theme.text)
                }
                Spacer()
            }
            Picker("View", selection: $mode) {
                ForEach(PlanViewMode.allCases) { m in Label(m.short, systemImage: m.symbol).tag(m) }
            }
            .pickerStyle(.segmented)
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
        .padding(.trailing, mode == .plan2D ? 50 : 0)   // leave room for the canvas controls
    }
}

#Preview("Floor") {
    let store = ProjectStore.preview
    let p = store.projects[0]
    return NavigationStack { FloorView(projectId: p.id, floorId: p.floors[0].id) }
        .environmentObject(store)
        .environmentObject(LiveScanSessions.shared)
        .appColorScheme()
}

#Preview("Blueprint") {
    let store = ProjectStore.preview
    let p = store.projects[0]
    return BlueprintScreen(projectId: p.id, initialFloorId: p.floors[0].id)
        .environmentObject(store)
        .appColorScheme()
}
