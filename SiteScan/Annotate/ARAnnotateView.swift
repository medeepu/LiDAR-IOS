import SwiftUI
import ARKit

/// AR annotation on a floor, in the floor's coordinates: on the scan's live session, or on a new
/// session that first lines up with the floor's saved map (FloorMapStore).
///  - Place AP: tap the access point; LiDAR gives its 3D position and mount height.
///  - Material: tap a wall; the camera suggests a material, the surveyor confirms.
///  - Thickness: tap both faces of a door or window reveal to measure the wall.
///  - Measure: tap two points; the 3D distance is saved as a dimension on the floor.
///  - LiDAR auto-measure: reads the scene mesh for wall thickness at every door and window
///    frame and the ceiling height of every room.
struct ARAnnotateView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case ap = "AP", material = "Material", thickness = "Thickness", measure = "Measure"
        var id: String { rawValue }
    }

    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    let arSession: ARSession
    /// Set when the session must first line up with the floor's saved map.
    let initialMap: ARWorldMap?

    @State private var mode: Mode = .ap
    @State private var message: String?
    @State private var busy = false
    @State private var apDraft: APDraft?
    @State private var inspectWallId: String?
    @State private var revealPoints: [simd_float3] = []
    @State private var revealResult: RevealMeasurement.Result?
    @State private var measureStart: simd_float3?
    @State private var linedUp = false
    private var liningUp: Bool { initialMap != nil && !linedUp }

    struct APDraft: Identifiable {
        var id: String { ap.id }
        var ap: AccessPoint
        var photo: UIImage?
    }

    private var project: SiteProject? { store.project(projectId) }
    private var floor: Floor? { project?.floors.first { $0.id == floorId } }

    var body: some View {
        ZStack {
            if let floor, let project {
                ARAnnotateContainer(session: arSession, initialMap: initialMap, floor: floor, library: project.materials,
                                    selectedId: inspectWallId, markers: revealPoints, onTap: handleTap,
                                    onRelocalized: { linedUp = true; Haptics.success() })
                    .ignoresSafeArea()
            }
            VStack {
                HStack {
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                    Spacer()
                    Picker("Mode", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 320)
                }
                .padding([.horizontal, .top])
                HStack {
                    Spacer()
                    Button { autoMeasure() } label: {
                        Label("LiDAR auto-measure", systemImage: "wand.and.rays")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy || liningUp)
                }
                .padding(.horizontal)
                Spacer()
                VStack(spacing: 6) {
                    if busy || liningUp { ProgressView() }
                    Text(liningUp ? "Lining up with this floor's scan. Point the camera at walls that were scanned and move slowly."
                                  : (message ?? hint))
                        .font(.footnote).multilineTextAlignment(.center)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .padding()
            }
        }
        .onChange(of: mode) { _, _ in
            message = nil
            revealPoints = []
            measureStart = nil
        }
        .sheet(item: $apDraft) { draft in
            APEditorView(projectId: projectId, ap: draft.ap, photo: draft.photo) { saved in
                saveAP(saved, photo: draft.photo)
            }
        }
        .sheet(item: Binding(get: { inspectWallId.map { IdentifiedString(id: $0) } },
                             set: { inspectWallId = $0?.id })) { w in
            WallInspectorView(projectId: projectId, floorId: floorId, wallId: w.id)
        }
        .alert("Wall thickness", isPresented: Binding(get: { revealResult != nil }, set: { if !$0 { revealResult = nil } }),
               presenting: revealResult) { r in
            Button("Apply to \(r.wallId)") { applyReveal(r) }
            Button("Discard", role: .cancel) {}
        } message: { r in
            Text("Measured \(r.thicknessM.cm) on wall \(r.wallId). Tap angle off by \(Int(r.angleErrorDegrees))°." +
                 (r.angleErrorDegrees > 30 ? " That is far from straight across; consider measuring again." : ""))
        }
    }

    private var hint: String {
        switch mode {
        case .ap: return "Point at an access point and tap it."
        case .material: return "Tap a wall to get a material suggestion and confirm it."
        case .thickness:
            return revealPoints.isEmpty
                ? "At a door or window, tap one face of the wall at the frame edge…"
                : "…now tap the opposite face, straight across."
        case .measure:
            return measureStart == nil ? "Tap the first point to measure from…" : "…now tap the second point."
        }
    }

    // MARK: Tap handling

    private func handleTap(_ hit: ARTapHit) {
        guard let floor, let project else { return }
        // Until the session has lined up with the floor's map, taps would land in the wrong place.
        guard !liningUp else { return }
        guard !hit.world.x.isNaN else {
            message = "Nothing hit there. Move closer or point at a surface."
            return
        }
        let world = Vec3(Double(hit.world.x), Double(hit.world.y), Double(hit.world.z))
        let floorY = floor.floorWorldY ?? 0

        switch mode {
        case .ap:
            let height = max(0, world.y - floorY)
            let defaults = AppSettingsStore.shared.settings.effective(for: project)
            var ap = AccessPoint(
                id: IDMaker.next(prefix: "ap", existing: project.floors.flatMap { $0.accessPoints.map { $0.id } }),
                name: APNaming.next(pattern: defaults.apNamePattern, project: project, floor: floor),
                position: world.plan, mountHeightM: height,
                mounting: height > 2.2 ? .ceiling : .wall,
                placement: .arTap, worldPosition: world)
            ap.model = defaults.apModel
            ap.vendor = defaults.apVendor.isEmpty ? nil : defaults.apVendor
            APDefaults.applyCatalogue(to: &ap, rf: store.project(projectId)?.rf)
            apDraft = APDraft(ap: ap, photo: hit.snapshot)

        case .material:
            guard let wall = nearestWall(to: world, floor: floor) else {
                message = "No scanned wall near that point."
                return
            }
            guard let frame = hit.frame else { inspectWallId = wall.id; return }
            busy = true
            message = "Looking at the surface…"
            let onWindow = floor.openings.contains { o in
                guard o.kind == .window, o.wallId == wall.id else { return false }
                let along = (world.plan - wall.start).dot(wall.segment.direction)
                return abs(along - o.offsetM) <= o.widthM / 2
            }
            Task { @MainActor in
                let result = await MaterialClassifier.shared.classify(frame: frame, worldPoint: hit.world)
                let measured = wall.thicknessSource == .materialDefault ? nil : wall.thicknessM
                let guesses = MaterialSuggester.suggest(
                    labels: result.labels,
                    hints: MaterialHints(measuredThicknessM: measured, looksLikeGlass: onWindow || result.lowDepthConfidence),
                    library: project.materials)
                store.updateFloor(projectId: projectId, floorId: floorId) { f in
                    guard let i = f.walls.firstIndex(where: { $0.id == wall.id }) else { return }
                    f.walls[i].materialGuesses = guesses
                    if f.walls[i].materialSource != .confirmed, let top = guesses.first {
                        f.walls[i].materialId = top.materialId
                        f.walls[i].materialSource = .suggested
                        f.walls[i].materialConfidence = top.score
                    }
                }
                busy = false
                message = guesses.isEmpty ? "No confident suggestion. Pick the material from the list." : nil
                inspectWallId = wall.id
            }

        case .thickness:
            revealPoints.append(hit.world)
            if revealPoints.count == 2 {
                let p1 = Vec3(Double(revealPoints[0].x), Double(revealPoints[0].y), Double(revealPoints[0].z)).plan
                let p2 = world.plan
                if let r = RevealMeasurement.measure(p1: p1, p2: p2, walls: floor.walls) {
                    revealResult = r
                } else {
                    message = "Couldn't match those taps to a wall (or the gap was outside 3–80 cm). Try again."
                }
                revealPoints = []
            }

        case .measure:
            guard let a = measureStart else {
                measureStart = hit.world
                revealPoints = [hit.world]
                return
            }
            let pa = Vec3(Double(a.x), Double(a.y), Double(a.z))
            let n = (floor.dimensions?.count ?? 0) + 1
            let dim = DimensionLine(id: "dim\(n)", label: "M\(n)", a: pa.plan, b: world.plan,
                                    heightA: pa.y - floorY, heightB: world.y - floorY, source: "ar_tap", createdAt: Date())
            store.updateFloor(projectId: projectId, floorId: floorId) { f in f.dimensions = (f.dimensions ?? []) + [dim] }
            message = "M\(n): \(DisplayUnits.length(dim.distance3dM)) (plan \(DisplayUnits.length(dim.distance2dM)), height difference \(DisplayUnits.length(abs(dim.heightB - dim.heightA)))). Saved to the floor."
            measureStart = nil
            revealPoints = []
            Haptics.success()
        }
    }

    /// Reads the LiDAR mesh: thickness at door/window frames, ceiling height per room.
    private func autoMeasure() {
        guard let floor else { return }
        busy = true
        message = "Reading the LiDAR mesh…"
        DispatchQueue.main.async {
            let samples = MeshSampler.samples(from: arSession)
            guard !samples.isEmpty else {
                busy = false
                message = "No mesh yet. Walk around slowly with the camera on the walls, doors and ceiling, then try again."
                return
            }
            let thickness = MeshAnalysis.thicknessAtOpenings(samples: samples, floor: floor)
            let ceilings = MeshAnalysis.ceilingHeights(samples: samples, floor: floor)
            var applied = (walls: 0, rooms: 0)
            var traced = 0
            store.updateFloor(projectId: projectId, floorId: floorId) { f in
                applied = MeshAnalysis.apply(thickness: thickness, ceilings: ceilings, to: &f)
                // Objects not yet traced get their real outline from the mesh too.
                var untraced = f.obstacles.filter { $0.shapeSource != "lidar_mesh" }
                traced = ObjectShape.refine(&untraced, samples: samples, floorY: f.floorWorldY ?? 0, walls: f.walls)
                for o in untraced where o.shapeSource == "lidar_mesh" {
                    if let i = f.obstacles.firstIndex(where: { $0.id == o.id }) { f.obstacles[i] = o }
                }
                FurnitureShapes.apply(to: &f.obstacles, walls: f.walls, rooms: f.rooms)
            }
            busy = false
            let openings = floor.openings.filter { $0.wallId != nil }.count
            message = "From \(samples.count) mesh points: thickness at \(thickness.count) of \(openings) door/window frames "
                + "(\(applied.walls) wall(s) updated), ceiling height in \(applied.rooms) of \(floor.rooms.count) room(s), "
                + "\(traced) object outline(s) traced. "
                + (thickness.count < openings ? "Look straight at the remaining frames from both sides and run it again." : "")
            Haptics.success()
        }
    }

    private func nearestWall(to p: Vec3, floor: Floor) -> Wall? {
        let floorY = floor.floorWorldY ?? 0
        let h = p.y - floorY
        return floor.walls
            .filter { $0.segment.distance(to: p.plan) < 0.4 && h > $0.baseM - 0.2 && h < $0.baseM + $0.heightM + 0.2 }
            .min { $0.segment.distance(to: p.plan) < $1.segment.distance(to: p.plan) }
    }

    private func saveAP(_ ap: AccessPoint, photo: UIImage?) {
        var ap = ap
        if let photo, let data = PhotoSizing.jpeg(photo) {
            let name = "\(ap.id)_\(String(floorId.prefix(8))).jpg"
            try? data.write(to: store.assetURL(projectId: projectId, file: name))
            ap.photoFile = name
        }
        store.updateFloor(projectId: projectId, floorId: floorId) { f in f.accessPoints.append(ap) }
        message = "\(ap.name) saved."
    }

    private func applyReveal(_ r: RevealMeasurement.Result) {
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            guard let i = f.walls.firstIndex(where: { $0.id == r.wallId }) else { return }
            f.walls[i].thicknessM = r.thicknessM
            f.walls[i].thicknessSource = .reveal
            f.walls[i].thicknessConfidence = RevealMeasurement.confidence(angleErrorDegrees: r.angleErrorDegrees)
        }
        message = "Wall \(r.wallId) set to \(r.thicknessM.cm)."
    }
}

struct IdentifiedString: Identifiable { var id: String }

struct ARAnnotateContainer: UIViewControllerRepresentable {
    let session: ARSession
    let initialMap: ARWorldMap?
    let floor: Floor
    let library: MaterialLibrary
    let selectedId: String?
    let markers: [simd_float3]
    let onTap: (ARTapHit) -> Void
    let onRelocalized: () -> Void

    func makeUIViewController(context: Context) -> ARAnnotateViewController {
        let vc = ARAnnotateViewController()
        vc.arSession = session
        vc.initialWorldMap = initialMap
        vc.onRelocalized = { DispatchQueue.main.async { onRelocalized() } }
        return vc
    }

    func updateUIViewController(_ vc: ARAnnotateViewController, context: Context) {
        vc.onTap = { hit in DispatchQueue.main.async { onTap(hit) } }
        vc.loadViewIfNeeded()
        vc.refreshOverlay(floor: floor, library: library, selectedId: selectedId)
        vc.setMarkers(markers)
    }
}
