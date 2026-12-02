import UIKit
import ARKit
import SceneKit

/// A tap in AR that hit real geometry (LiDAR raycast).
struct ARTapHit {
    var world: simd_float3
    var frame: ARFrame?
    var snapshot: UIImage?
}

/// AR view on the floor's live scan session. Shows the scanned walls as tinted
/// panels (coloured by material) and APs as green spheres, and reports taps.
final class ARAnnotateViewController: UIViewController {
    var arSession: ARSession!
    var onTap: ((ARTapHit) -> Void)?
    /// The floor's saved map (FloorMapStore), when AR marking starts without the scan's live
    /// session (after the app restarted, or after a scan that was lined up by its walls). The
    /// session relocalises with it first, so taps land in the floor's coordinates.
    var initialWorldMap: ARWorldMap?
    /// Called once lining up with `initialWorldMap` has worked.
    var onRelocalized: (() -> Void)?
    private var relocTimer: Timer?

    let sceneView = ARSCNView()
    private let overlayRoot = SCNNode()
    private let markerRoot = SCNNode()
    private var lastOverlayHash: Int?

    override func viewDidLoad() {
        super.viewDidLoad()
        sceneView.frame = view.bounds
        sceneView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        sceneView.session = arSession
        sceneView.automaticallyUpdatesLighting = true
        sceneView.scene.rootNode.addChildNode(overlayRoot)
        sceneView.scene.rootNode.addChildNode(markerRoot)
        view.addSubview(sceneView)
        sceneView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Re-run with mesh + depth WITHOUT reset options, so the world origin from the
        // RoomPlan scan is kept and taps line up with the scanned walls.
        let config = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) { config.sceneReconstruction = .mesh }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { config.frameSemantics.insert(.sceneDepth) }
        config.planeDetection = [.horizontal, .vertical]
        if let map = initialWorldMap {
            // A fresh session: line up with the floor's map. Tracking stays limited
            // (relocalizing) until ARKit recognises the place, then becomes normal.
            config.initialWorldMap = map
            arSession.run(config, options: [.resetTracking, .removeExistingAnchors])
            relocTimer?.invalidate()
            // Twice a second is plenty to notice the change; nothing else runs meanwhile.
            relocTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkRelocalization() }
            }
        } else {
            arSession.run(config)
        }
        PowerMonitor.shared.scanStarted()
    }

    private func checkRelocalization() {
        guard let frame = arSession.currentFrame, case .normal = frame.camera.trackingState else { return }
        relocTimer?.invalidate()
        relocTimer = nil
        // Lined up: later appearances resume this session without resetting it.
        initialWorldMap = nil
        onRelocalized?()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Stop the camera, LiDAR and scene reconstruction as soon as AR marking closes. The session
        // object is kept, so opening AR marking again resumes in the same world frame.
        arSession.pause()
        relocTimer?.invalidate()
        relocTimer = nil
        PowerMonitor.shared.scanEnded()
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        let point = g.location(in: sceneView)
        guard let query = sceneView.raycastQuery(from: point, allowing: .estimatedPlane, alignment: .any),
              let hit = arSession.raycast(query).first else {
            onTap?(ARTapHit(world: simd_float3(.nan, .nan, .nan), frame: nil, snapshot: nil))
            return
        }
        let c = hit.worldTransform.columns.3
        onTap?(ARTapHit(world: simd_float3(c.x, c.y, c.z), frame: arSession.currentFrame, snapshot: sceneView.snapshot()))
    }

    // MARK: Overlay

    func refreshOverlay(floor: Floor, library: MaterialLibrary, selectedId: String?) {
        var hasher = Hasher()
        hasher.combine(floor)
        hasher.combine(library)
        hasher.combine(selectedId)
        let h = hasher.finalize()
        guard h != lastOverlayHash else { return }
        lastOverlayHash = h

        overlayRoot.childNodes.forEach { $0.removeFromParentNode() }
        let floorY = Float(floor.floorWorldY ?? 0)

        for w in floor.walls {
            let plane = SCNPlane(width: CGFloat(w.length), height: CGFloat(w.heightM))
            let m = SCNMaterial()
            let selected = w.id == selectedId
            m.diffuse.contents = selected ? UIColor.systemRed.withAlphaComponent(0.45)
                                          : UIColor(hex: library.material(w.materialId).colorHex, alpha: 0.30)
            m.isDoubleSided = true
            m.lightingModel = .constant
            plane.materials = [m]
            let node = SCNNode(geometry: plane)
            let mid = w.segment.midpoint
            node.position = SCNVector3(Float(mid.x), floorY + Float(w.baseM + w.heightM / 2), Float(-mid.y))
            let d = w.segment.direction
            node.eulerAngles.y = Float(atan2(d.y, d.x))
            overlayRoot.addChildNode(node)
        }

        for ap in floor.accessPoints {
            let sphere = SCNSphere(radius: ap.id == selectedId ? 0.09 : 0.06)
            sphere.firstMaterial?.diffuse.contents = UIColor.systemGreen
            sphere.firstMaterial?.lightingModel = .constant
            let node = SCNNode(geometry: sphere)
            if let wp = ap.worldPosition {
                node.position = SCNVector3(Float(wp.x), Float(wp.y), Float(wp.z))
            } else {
                node.position = SCNVector3(Float(ap.position.x), floorY + Float(ap.mountHeightM), Float(-ap.position.y))
            }
            let text = SCNText(string: ap.name, extrusionDepth: 0)
            text.font = UIFont.boldSystemFont(ofSize: 10)
            text.firstMaterial?.diffuse.contents = UIColor.white
            text.firstMaterial?.lightingModel = .constant
            let label = SCNNode(geometry: text)
            label.scale = SCNVector3(0.006, 0.006, 0.006)
            label.position = SCNVector3(0, 0.1, 0)
            label.constraints = [SCNBillboardConstraint()]
            node.addChildNode(label)
            overlayRoot.addChildNode(node)
        }
    }

    /// Small yellow markers for reveal-measurement taps.
    func setMarkers(_ points: [simd_float3]) {
        markerRoot.childNodes.forEach { $0.removeFromParentNode() }
        for p in points {
            let s = SCNSphere(radius: 0.015)
            s.firstMaterial?.diffuse.contents = UIColor.systemYellow
            s.firstMaterial?.lightingModel = .constant
            let n = SCNNode(geometry: s)
            n.position = SCNVector3(p.x, p.y, p.z)
            markerRoot.addChildNode(n)
        }
    }
}
