import SwiftUI
import ARKit

/// AR annotation on the live scan session of a floor:
///  - Place AP: tap the access point; LiDAR gives its 3D position and mount height.
///  - Material: tap a wall; the camera suggests a material, the surveyor confirms.
///  - Thickness: tap both faces of a door or window reveal to measure the wall.
struct ARAnnotateView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case ap = "Place AP", material = "Material", thickness = "Thickness"
        var id: String { rawValue }
    }

    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String
    @ObservedObject var session: FloorScanSession

    @State private var mode: Mode = .ap
    @State private var message: String?
    @State private var busy = false
    @State private var apDraft: APDraft?
    @State private var inspectWallId: String?
    @State private var revealPoints: [simd_float3] = []
    @State private var revealResult: RevealMeasurement.Result?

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
                ARAnnotateContainer(session: session.arSession, floor: floor, library: project.materials,
                                    selectedId: inspectWallId, markers: revealPoints, onTap: handleTap)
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
                    .frame(maxWidth: 300)
                }
                .padding()
                Spacer()
                VStack(spacing: 6) {
                    if busy { ProgressView() }
                    Text(message ?? hint).font(.footnote).multilineTextAlignment(.center)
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
        }
        .sheet(item: $apDraft) { draft in
            APEditorView(ap: draft.ap, photo: draft.photo) { saved in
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
        }
    }

    // MARK: Tap handling

    private func handleTap(_ hit: ARTapHit) {
        guard let floor, let project else { return }
        guard !hit.world.x.isNaN else {
            message = "Nothing hit there. Move closer or point at a surface."
            return
        }
        let world = Vec3(Double(hit.world.x), Double(hit.world.y), Double(hit.world.z))
        let floorY = floor.floorWorldY ?? 0

        switch mode {
        case .ap:
            let height = max(0, world.y - floorY)
            let ap = AccessPoint(
                id: IDMaker.next(prefix: "ap", existing: project.floors.flatMap { $0.accessPoints.map { $0.id } }),
                name: String(format: "AP-L%d-%02d", floor.level, floor.accessPoints.count + 1),
                position: world.plan, mountHeightM: height,
                mounting: height > 2.2 ? .ceiling : .wall,
                placement: .arTap, worldPosition: world)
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
        if let photo, let data = photo.jpegData(compressionQuality: 0.7) {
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
    let floor: Floor
    let library: MaterialLibrary
    let selectedId: String?
    let markers: [simd_float3]
    let onTap: (ARTapHit) -> Void

    func makeUIViewController(context: Context) -> ARAnnotateViewController {
        let vc = ARAnnotateViewController()
        vc.arSession = session
        return vc
    }

    func updateUIViewController(_ vc: ARAnnotateViewController, context: Context) {
        vc.onTap = { hit in DispatchQueue.main.async { onTap(hit) } }
        vc.loadViewIfNeeded()
        vc.refreshOverlay(floor: floor, library: library, selectedId: selectedId)
        vc.setMarkers(markers)
    }
}
