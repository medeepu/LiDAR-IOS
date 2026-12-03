import SwiftUI
import ARKit
import SceneKit

/// Ceiling height by AR plane estimate, for ceilings beyond LiDAR range (about 5 m).
/// Mark the floor, then aim at the ceiling a few times: each sample raycasts the screen centre onto
/// an estimated horizontal plane (LiDAR depth when in range, visual features beyond), plus any plane
/// ARKit classifies as ceiling. The spread of the samples sets the confidence note.
struct CeilingEstimateView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.dismiss) private var dismiss
    let projectId: String
    let floorId: String

    @StateObject private var model = CeilingEstimateModel()

    var body: some View {
        ZStack {
            CeilingARContainer(model: model).ignoresSafeArea()
            Image(systemName: "plus.viewfinder").font(.system(size: 44, weight: .light)).foregroundStyle(.white.opacity(0.9))
            VStack {
                HStack {
                    Button("Cancel") { dismiss() }.foregroundStyle(.white)
                    Spacer()
                    Text("Ceiling height").font(Theme.bodyBold).foregroundStyle(.white)
                    Spacer()
                    Button("Save") { save() }.bold().foregroundStyle(model.result == nil ? Color.white.opacity(0.4) : Theme.accent)
                        .disabled(model.result == nil)
                }
                .padding()
                .background(.black.opacity(0.45))
                Spacer()
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.instruction).font(Theme.bodyBold).foregroundStyle(.white)
                    if let r = model.result {
                        Text(String(format: "%.2f m  ±%.2f m · %@", r.heightM, r.spreadM, r.basis))
                            .font(Theme.title(20)).foregroundStyle(Theme.accent)
                        Text(r.note).font(Theme.caption).foregroundStyle(.white.opacity(0.85))
                    }
                    if let m = model.message { Text(m).font(Theme.caption).foregroundStyle(Theme.warn) }
                    HStack(spacing: 10) {
                        Button(model.floorY == nil ? "Mark floor" : "Re-mark floor") { model.markFloor() }
                            .buttonStyle(GhostButtonStyle())
                        Button("Add ceiling sample") { model.sampleCeiling() }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(model.floorY == nil)
                    }
                    Text("\(model.samples.count) ceiling sample\(model.samples.count == 1 ? "" : "s"). Take 3 to 5 from different spots; plain white ceilings are hard to read beyond 5 m, so aim at beams, lights or joints.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                }
                .padding()
                .background(RoundedRectangle(cornerRadius: 18).fill(.black.opacity(0.6)))
                .padding()
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func save() {
        guard let r = model.result else { return }
        store.updateFloor(projectId: projectId, floorId: floorId) { f in
            f.ceilingHeightM = (r.heightM * 100).rounded() / 100
            f.ceilingSource = "ar_plane_estimate"
            f.ceilingNote = String(format: "AR plane estimate, ±%.2f m from %d samples (%@)", r.spreadM, r.samples, r.basis)
        }
        Haptics.success()
        dismiss()
    }
}

final class CeilingEstimateModel: ObservableObject {
    struct Result { var heightM: Double; var spreadM: Double; var samples: Int; var basis: String; var note: String }

    @Published var floorY: Float?
    @Published var samples: [Float] = []
    @Published var message: String?
    @Published var result: Result?
    weak var controller: CeilingARController?
    private var lidarSamples = 0

    var instruction: String {
        if floorY == nil { return "Point at the floor near your feet and tap Mark floor." }
        if samples.isEmpty { return "Now point straight up at the ceiling and add a sample." }
        return "Add a few more samples from other spots, then Save."
    }

    func markFloor() {
        guard let y = controller?.centreHit(alignment: .horizontal, upward: false)?.y else {
            message = "No floor found yet. Move the phone slowly so it can see the floor."
            return
        }
        floorY = y
        samples = []
        lidarSamples = 0
        message = nil
        update()
        Haptics.select()
    }

    func sampleCeiling() {
        guard let floorY else { return }
        var ys: [Float] = []
        var lidar = false
        if let hit = controller?.centreHit(alignment: .horizontal, upward: true) {
            ys.append(hit.y)
            lidar = hit.y - floorY <= 5
        }
        // Planes ARKit itself classifies as ceiling count too.
        if let planes = controller?.ceilingPlaneHeights(), let best = planes.max() { ys.append(best) }
        guard let y = ys.max(), y - floorY > 1.5 else {
            message = "Couldn't read the ceiling there. Aim at a feature (a light, a beam) and hold still."
            return
        }
        samples.append(y - floorY)
        if lidar { lidarSamples += 1 }
        message = nil
        update()
        Haptics.select()
    }

    private func update() {
        guard !samples.isEmpty else { result = nil; return }
        let xs = samples.map(Double.init).sorted()
        let median = xs[xs.count / 2]
        let spread = xs.count > 1 ? (xs.last! - xs.first!) / 2 : max(0.1, median * 0.08)
        let byLidar = lidarSamples * 2 > samples.count
        let basis = byLidar ? "LiDAR" : "visual plane estimate"
        let note: String
        if byLidar { note = "Within LiDAR range, so this should be within a few centimetres." }
        else if xs.count < 3 { note = "Beyond LiDAR range. Take at least 3 samples; check against drawings or a laser measure if the planner depends on it." }
        else { note = "Beyond LiDAR range: estimated from visual features, typically within 5 to 10%." }
        result = Result(heightM: median, spreadM: spread, samples: xs.count, basis: basis, note: note)
    }
}

struct CeilingARContainer: UIViewControllerRepresentable {
    let model: CeilingEstimateModel
    func makeUIViewController(context: Context) -> CeilingARController {
        let c = CeilingARController()
        model.controller = c
        return c
    }
    func updateUIViewController(_ c: CeilingARController, context: Context) {}
}

final class CeilingARController: UIViewController {
    let sceneView = ARSCNView()

    override func viewDidLoad() {
        super.viewDidLoad()
        sceneView.frame = view.bounds
        sceneView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        sceneView.debugOptions = [.showFeaturePoints]
        view.addSubview(sceneView)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { config.frameSemantics.insert(.sceneDepth) }
        sceneView.session.run(config)
        PowerMonitor.shared.scanStarted()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sceneView.session.pause()
        PowerMonitor.shared.scanEnded()
    }

    /// World position where the screen centre meets a horizontal surface, if any.
    func centreHit(alignment: ARRaycastQuery.TargetAlignment, upward: Bool) -> simd_float3? {
        let centre = CGPoint(x: sceneView.bounds.midX, y: sceneView.bounds.midY)
        for target in [ARRaycastQuery.Target.existingPlaneGeometry, .estimatedPlane, .existingPlaneInfinite] {
            guard let q = sceneView.raycastQuery(from: centre, allowing: target, alignment: alignment) else { continue }
            let hits = sceneView.session.raycast(q)
            let cam = sceneView.session.currentFrame?.camera.transform.columns.3.y ?? 0
            if let h = hits.first(where: { upward ? $0.worldTransform.columns.3.y > cam : $0.worldTransform.columns.3.y < cam }) {
                let c = h.worldTransform.columns.3
                return simd_float3(c.x, c.y, c.z)
            }
        }
        return nil
    }

    /// Heights (world y) of planes ARKit classifies as ceiling.
    func ceilingPlaneHeights() -> [Float] {
        guard ARPlaneAnchor.isClassificationSupported else { return [] }
        return (sceneView.session.currentFrame?.anchors ?? []).compactMap { a in
            guard let p = a as? ARPlaneAnchor, case .ceiling = p.classification else { return nil }
            return p.transform.columns.3.y
        }
    }
}
