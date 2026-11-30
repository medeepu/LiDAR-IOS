import SwiftUI

/// Demo mode: plays back a simulated room-by-room scan of the sample office, then runs the
/// same face pairing as a real scan to measure wall thickness. For the Simulator and
/// devices without LiDAR. Nothing here comes from a camera.
///
/// Shows both new-scan flows: from scratch, and over a blueprint (simulated two-point
/// alignment, then the scan drawn over the drawing). Coverage fills in red, amber and green,
/// objects appear with their traced shapes and can be filtered by type, and evidence records
/// are saved with the floor.
struct DemoScanView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    var setup = ScanSetup()

    enum Phase: Equatable { case aligning, scanning, merging, done(String) }

    @State private var groups: [[Wall]] = []
    @State private var shown = 0
    @State private var phase: Phase = .scanning
    @State private var alignStep = 0
    @State private var coverage = CoverageGrid()
    @State private var filter = ObjectFilter()
    @State private var layers = BlueprintLayers()

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }
    private var isBlueprint: Bool { setup.mode == .blueprintAssisted && floor?.underlay != nil }
    private var underlayImage: UIImage? { BlueprintImporter.image(for: floor?.underlay, store: store, projectId: projectId) }

    /// What coverage is measured against: the aligned blueprint outline, else the demo building.
    private var target: [Vec2] {
        if isBlueprint, let u = floor?.underlay, u.isAligned { return u.targetPolygon }
        return DemoSite.rect(0, 0, 20, 12)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if phase == .aligning, let img = underlayImage, let u = floor?.underlay {
                        alignView(img, u)
                    } else if let floor, let project {
                        BlueprintCanvas(floor: isRunning ? preview(of: floor) : floor,
                                        library: project.materials, layers: $layers,
                                        showsControls: !isRunning, showsMinimap: false, underlayImage: underlayImage)
                            .id(isRunning ? "running" : "done")   // refit to the saved floor when the scan ends
                            .frame(height: 380)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.hairline))
                    }

                    if phase != .aligning {
                        ObjectFilterBar(filter: $filter, counts: objectCounts)
                            .onChange(of: filter) { _, f in layers.hiddenGroups = f.hidden }
                    }

                    switch phase {
                    case .aligning:
                        Text(alignStep == 0 ? "Aligning the blueprint…" : (alignStep == 1 ? "Point 1: building corner marked in AR" : "Point 2: opposite corner marked in AR"))
                            .font(.headline)
                        Text("On a device you tap a spot on the drawing, aim the crosshair at the same spot in the room and tap Mark, twice. The drawing then lines up with the LiDAR scan.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    case .scanning:
                        if let floor { scanningPanel(floor) }
                    case .merging:
                        ProgressView()
                        Text("Merging rooms, pairing wall faces, tracing object outlines…").font(.headline)
                    case .done(let summary):
                        Label("Floor saved", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
                        Text(summary).font(.footnote).multilineTextAlignment(.center)
                        Text("Next: open Scan evidence on the floor, tap walls to confirm materials, place APs, then Export.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding()
            }
            .themedBackground()
            .navigationTitle(setup.mode == .blueprintAssisted ? "Simulated scan over blueprint" : "Simulated scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(phaseIsDone ? "Done" : "Cancel") { dismiss() }
                }
            }
            .onAppear {
                layers.coverage = true
                layers.underlayOverScan = setup.mode == .blueprintAssisted
            }
            .task { await run() }
        }
    }

    private var isRunning: Bool { phase == .scanning || phase == .merging || phase == .aligning }
    private var phaseIsDone: Bool { if case .done = phase { return true } else { return false } }

    private var objectCounts: [ObjectGroup: Int] {
        guard let floor else { return [:] }
        return Dictionary(grouping: revealedObjects(floor), by: { $0.group }).mapValues { $0.count }
    }

    private func alignView(_ img: UIImage, _ u: BlueprintUnderlay) -> some View {
        let o = u.outlinePx ?? [Vec2(0, u.heightPx), Vec2(u.widthPx, u.heightPx), Vec2(u.widthPx, 0)]
        let pts = [o[0], o[min(2, o.count - 1)]]
        let markers = pts.prefix(alignStep).enumerated().map { i, p in
            FittedBlueprintImage.Marker(px: p, label: "\(i + 1)", color: Theme.good)
        }
        return FittedBlueprintImage(image: img, markers: Array(markers))
            .frame(height: 380)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
    }

    private func scanningPanel(_ floor: Floor) -> some View {
        let faces = Array(groups.prefix(shown).joined())
        let pct = coverage.fraction(inside: target)
        let photos = shown * 4 + revealedObjects(floor).count
        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                LiveScanMap(finished: Array(groups.prefix(max(0, shown - 1)).joined()),
                            live: shown > 0 ? groups[shown - 1] : [],
                            outline: shown > 1 ? FloorOutlineBuilder.build(floor: previewPaired(floor, faces)).polygon : [],
                            coverage: coverage,
                            objects: revealedObjects(floor).filter { filter.shows($0) },
                            underlay: isBlueprint ? floor.underlay : nil, underlayImage: isBlueprint ? underlayImage : nil)
                    .frame(width: 130, height: 110)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bg))
                ScanChecklistView(items: ScanCompleteness.floor(previewPaired(floor, faces), roomsScanned: shown), compact: true)
                    .transaction { $0.animation = nil }   // rows swap ids as rooms finish; crossfading overlaps them
            }
            .softSurface(padding: 12)
            HStack(spacing: 8) {
                Chip(text: "\(Int((pct * 100).rounded()))% covered", color: Color(hex: CoverageGrid.hex(pct >= 0.85 ? .good : (pct >= 0.5 ? .fair : .low))))
                Chip(text: "\(photos) photos")
                Chip(text: "\(revealedObjects(floor).filter { $0.shapeSource == "lidar_mesh" }.count) shapes traced")
            }
            CoverageLegend()
            ProgressView(value: Double(shown), total: Double(max(groups.count, 1)))
            Text("Scanning \(min(shown + 1, max(groups.count, 1))) of \(max(groups.count, 1))…").font(.headline)
            Text(setup.mode == .blueprintAssisted
                 ? "The drawing gives the layout; the scan adds measured thickness, real materials and true object shapes. Red cells need another pass."
                 : "Each room reports its own wall faces with no thickness. Interior walls show up twice, a few centimetres apart. Red cells need another pass.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    /// Objects of the finished layout whose spot has been covered so far (with traced shapes).
    private func revealedObjects(_ floor: Floor) -> [Obstacle] {
        var f = Floor(id: "objs", name: "", level: floor.level, elevationM: 0, ceilingHeightM: nil)
        f.obstacles = DemoSite.layout(level: floor.level >= 1 ? 1 : 0).obstacles.enumerated().map { i, o in
            Obstacle(id: "o\(i + 1)", category: o.0, materialId: o.1, materialSource: .suggested,
                     polygon: o.2, heightM: o.3, baseM: 0, detectionConfidence: "medium")
        }
        DemoSite.addShapedObjects(&f)
        guard phase != .scanning else {
            return f.obstacles.filter { coverage.quality(at: polygonCentroid($0.outline)) >= .fair }
        }
        return f.obstacles
    }

    /// Floor showing only what has been "scanned" so far.
    private func preview(of floor: Floor) -> Floor {
        var f = floor
        f.walls = groups.prefix(shown).flatMap { $0 }
        f.openings = []
        f.obstacles = revealedObjects(floor)
        f.rooms = []
        f.accessPoints = []
        f.coverage = coverage
        if f.walls.isEmpty && !(isBlueprint && floor.underlay?.isAligned == true) {
            // Keep the canvas framed on the building while nothing is visible yet.
            f.rooms = [Room(id: "frame", name: "", polygon: DemoSite.rect(0, 0, 20, 12))]
        }
        if !isBlueprint { f.underlay = nil }
        return f
    }

    /// The faces shown so far, paired the way the real scan pairs them, for the live checklist.
    private func previewPaired(_ floor: Floor, _ faces: [Wall]) -> Floor {
        var f = floor
        f.walls = WallThicknessEstimator.pairFaces(faces).walls
        f.rooms = []
        return f
    }

    private func pause(_ s: Double) async -> Bool {
        do { try await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)); return true } catch { return false }
    }

    private func run() async {
        guard let floor, groups.isEmpty else { return }
        if isBlueprint, var u = floor.underlay {
            phase = .aligning
            let o = u.outlinePx ?? [Vec2(0, u.heightPx), Vec2(u.widthPx, u.heightPx), Vec2(u.widthPx, 0)]
            guard await pause(0.8) else { return }
            withAnimation { alignStep = 1 }
            guard await pause(0.9) else { return }
            withAnimation { alignStep = 2 }
            guard await pause(0.7) else { return }
            u.align(imageA: o[0], imageB: o[min(2, o.count - 1)], planA: Vec2(0, 0), planB: Vec2(20, 12))
            let aligned = u
            store.updateFloor(projectId: projectId, floorId: floorId) { $0.underlay = aligned }
        }
        phase = .scanning
        groups = DemoSite.simulatedScanFaces(level: floor.level >= 1 ? 1 : 0)
        for i in 1...groups.count {
            guard await pause(0.65) else { return }
            withAnimation {
                shown = i
                coverage = DemoSite.simulatedCoverage(level: floor.level >= 1 ? 1 : 0, progress: Double(i) / Double(groups.count))
            }
        }
        phase = .merging
        guard await pause(1.0) else { return }

        let faces = groups.flatMap { $0 }
        let finalCoverage = coverage
        let pct = finalCoverage.fraction(inside: target)
        let mode = setup.mode
        let roomsCount = groups.count
        var pairs = 0
        var kept = ScanMerge.Result()
        let library = project?.materials ?? .defaults
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            let oldWalls = f.walls
            pairs = DemoSite.applySimulatedScan(to: &f, faces: faces)
            // Keep materials and measured thickness the floor already had.
            kept = ScanMerge.carryOver(from: oldWalls, into: &f.walls, library: library)
            f.coverage = finalCoverage
            let ev = DemoSite.simulatedEvidence(for: f)
            f.evidence = ev
            f.scanStats = ScanStats(rooms: roomsCount, durationS: Double(roomsCount) * 40, instructions: ["slowDown": 2],
                                    highConfidenceShare: 0.82, mode: mode.rawValue, coverage: pct.rounded(toPlaces: 3),
                                    photos: ev.filter { $0.kind == .photo }.count)
        }
        let saved = self.floor
        let wallCount = saved?.walls.count ?? 0
        let traced = saved?.obstacles.filter { $0.shapeSource == "lidar_mesh" }.count ?? 0
        let evCount = saved?.evidence?.count ?? 0
        let keptText = kept.matched > 0
            ? "Kept \(kept.materials) material(s) and \(kept.thickness) measured thickness(es) from the earlier scan. " : ""
        phase = .done("\(faces.count) faces became \(wallCount) walls. Thickness measured on \(pairs) wall(s) from both faces. " + keptText
                      + "
                      + "\(traced) object outline(s) traced from the mesh. \(Int((pct * 100).rounded()))% covered. "
                      + "\(evCount) evidence records (simulated photos, mesh and measurements).")
    }
}

#Preview("Simulated scan") {
    let store = ProjectStore.preview
    let p = store.projects[0]
    return DemoScanView(projectId: p.id, floorId: p.floors[0].id)
        .environmentObject(store)
        .preferredColorScheme(.dark)
}
