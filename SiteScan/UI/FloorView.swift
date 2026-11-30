import SwiftUI
import RoomPlan

struct FloorView: View {
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var live: LiveScanSessions
    let projectId: String
    let floorId: String

    @State private var scanSession: FloorScanSession?
    @State private var annotateSession: FloorScanSession?
    @State private var confirmRescan = false
    @State private var placeAPOnPlan = false
    @State private var inspectWall: IdentifiedString?
    @State private var editAP: AccessPoint?
    @State private var newPlanAP: AccessPoint?
    @State private var selectedId: String?
    @State private var showDemoScan = false

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        if let project, let floor {
            List {
                Section {
                    if floor.hasGeometry || !floor.accessPoints.isEmpty {
                        PlanCanvasView(floor: floor, library: project.materials, selectedId: selectedId,
                                       onTapWall: { id in selectedId = id; inspectWall = IdentifiedString(id: id) },
                                       onTapAP: { id in selectedId = id; editAP = floor.accessPoints.first { $0.id == id } },
                                       onTapEmpty: placeAPOnPlan ? { p in addPlanAP(at: p, floor: floor, project: project) } : nil)
                            .frame(height: 360)
                            .listRowInsets(EdgeInsets())
                        if placeAPOnPlan {
                            Text("Tap the plan where the AP is. Plan taps are approximate; AR taps are better.")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    } else {
                        Text("Not scanned yet. Tap \"Scan this floor\" and walk room by room.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Capture") {
                    Button {
                        if floor.hasGeometry { confirmRescan = true } else { startScan() }
                    } label: {
                        Label(floor.hasGeometry ? "Re-scan this floor" : "Scan this floor", systemImage: "camera.metering.matrix")
                    }
                    .disabled(!ScanSupport.isSupported)

                    if !ScanSupport.isSupported {
                        Button { showDemoScan = true } label: {
                            Label("Simulate a scan (demo)", systemImage: "play.circle")
                        }
                        Text("Demo: plays back a made-up office scan, then pairs wall faces to measure thickness, like the real scan. Replaces this floor's walls.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    Button {
                        annotateSession = live.session(for: floorId)
                    } label: {
                        Label("Mark APs, materials, thickness in AR", systemImage: "arkit")
                    }
                    .disabled(live.session(for: floorId) == nil)

                    if floor.hasGeometry && live.session(for: floorId) == nil && ScanSupport.isSupported {
                        Text("AR marking needs the scan session from this app run (it shares the scan's coordinates). After an app restart, use plan taps or re-scan.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    Toggle(isOn: $placeAPOnPlan) { Label("Place APs by tapping the plan", systemImage: "hand.tap") }
                        .disabled(!floor.hasGeometry)
                }

                Section("Floor") {
                    TextField("Name", text: floorBinding(\.name))
                    Stepper("Level \(floor.level)", value: floorBinding(\.level), in: -5...150)
                    HStack {
                        Text("Elevation")
                        Spacer()
                        TextField("m", value: floorBinding(\.elevationM), format: .number.precision(.fractionLength(2)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                        Text("m")
                    }
                    if let c = floor.ceilingHeightM { LabeledContent("Tallest wall scanned", value: c.metres) }
                }

                if !floor.accessPoints.isEmpty {
                    Section("Access points (\(floor.accessPoints.count))") {
                        ForEach(floor.accessPoints) { ap in
                            Button { editAP = ap } label: {
                                HStack {
                                    Image(systemName: "wifi.router").foregroundStyle(.green)
                                    VStack(alignment: .leading) {
                                        Text(ap.name).foregroundStyle(.primary)
                                        Text("\(ap.mac.isEmpty ? "no MAC" : ap.mac) · \(ap.mountHeightM.metres) · \(ap.mounting.label)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }

                if floor.hasGeometry {
                    Section {
                        ForEach(floor.walls) { w in
                            Button { selectedId = w.id; inspectWall = IdentifiedString(id: w.id) } label: { wallRow(w, library: project.materials) }
                        }
                    } header: {
                        Text("Walls (\(floor.walls.count))")
                    } footer: {
                        Text("Dashed grey walls on the plan still have an unknown material.")
                    }
                }
            }
            .navigationTitle(floor.name)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Re-scan replaces this floor's walls, doors and objects. APs are kept, but AR-placed APs from the old scan may not line up with the new one.",
                                isPresented: $confirmRescan, titleVisibility: .visible) {
                Button("Re-scan", role: .destructive) { startScan() }
            }
            .fullScreenCover(item: $scanSession) { s in
                ScanFloorView(session: s) {
                    // Go straight to AR marking with the same session.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { annotateSession = s }
                }
            }
            .fullScreenCover(item: $annotateSession) { s in
                ARAnnotateView(projectId: projectId, floorId: floorId, session: s)
            }
            .sheet(isPresented: $showDemoScan) {
                DemoScanView(projectId: projectId, floorId: floorId)
            }
            .sheet(item: $inspectWall) { w in
                WallInspectorView(projectId: projectId, floorId: floorId, wallId: w.id)
            }
            .sheet(item: $editAP) { ap in
                APEditorView(ap: ap, photo: photo(for: ap), onSave: { saved in
                    store.updateFloor(projectId: projectId, floorId: floorId) { f in
                        if let i = f.accessPoints.firstIndex(where: { $0.id == saved.id }) { f.accessPoints[i] = saved }
                    }
                }, onDelete: {
                    store.updateFloor(projectId: projectId, floorId: floorId) { f in f.accessPoints.removeAll { $0.id == ap.id } }
                })
            }
            .sheet(item: $newPlanAP) { ap in
                APEditorView(ap: ap, photo: nil, onSave: { saved in
                    store.updateFloor(projectId: projectId, floorId: floorId) { f in f.accessPoints.append(saved) }
                })
            }
        } else {
            Text("Floor not found")
        }
    }

    private func wallRow(_ w: Wall, library: MaterialLibrary) -> some View {
        HStack {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: library.material(w.materialId).colorHex)).frame(width: 6, height: 30)
            VStack(alignment: .leading) {
                Text("\(w.id) · \(library.material(w.materialId).name)").foregroundStyle(.primary)
                Text("\(w.length.metres) long · \(w.thicknessM.cm) (\(w.thicknessSource == .materialDefault ? "default" : "measured")) · \(w.materialSource == .confirmed ? "confirmed" : "unconfirmed")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func startScan() {
        scanSession = live.start(projectId: projectId, floorId: floorId)
    }

    private func addPlanAP(at p: Vec2, floor: Floor, project: SiteProject) {
        let ap = AccessPoint(
            id: IDMaker.next(prefix: "ap", existing: project.floors.flatMap { $0.accessPoints.map { $0.id } }),
            name: String(format: "AP-L%d-%02d", floor.level, floor.accessPoints.count + 1),
            position: p, mountHeightM: floor.ceilingHeightM ?? 2.7, mounting: .ceiling, placement: .planTap)
        newPlanAP = ap
    }

    private func photo(for ap: AccessPoint) -> UIImage? {
        guard let f = ap.photoFile else { return nil }
        return UIImage(contentsOfFile: store.assetURL(projectId: projectId, file: f).path)
    }

    private func floorBinding<T>(_ key: WritableKeyPath<Floor, T>) -> Binding<T> {
        Binding(get: { floor![keyPath: key] },
                set: { v in store.updateFloor(projectId: projectId, floorId: floorId) { $0[keyPath: key] = v } })
    }
}

extension FloorScanSession: Identifiable {
    nonisolated var id: String { floorId }
}
