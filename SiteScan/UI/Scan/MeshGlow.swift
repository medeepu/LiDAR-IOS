import SwiftUI
import UIKit
import SceneKit
import ARKit
import simd

/// The "scanned surface" look for the live camera: a translucent glowing wireframe laid on every
/// surface the LiDAR has meshed (walls violet, floor blue, a cyan 20 cm grid that follows the
/// surface), while anything not yet scanned stays plain camera. Used by the live scan on a
/// device (over ARKit's mesh) and by the simulated scan (over the demo room).
enum MeshGlow {
    /// Grid lines per metre.
    static let gridPerMetre: Float = 5

    /// Fragment shader: world position and normal from the view-space surface, a grid on the two
    /// axes that run along the surface, colour by orientation and height, a slow shimmer.
    static let fragment = """
    #pragma transparent
    #pragma body
    float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
    float3 wn = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
    float3 an = abs(wn);
    float3 e = 0.5 - abs(fract(wp * \(gridPerMetre)) - 0.5);
    float3 along = step(an, float3(0.75));
    float3 d = mix(float3(1.0), e, along);
    float m = min(d.x, min(d.y, d.z));
    float line = 1.0 - smoothstep(0.015, 0.07, m);
    float floorness = smoothstep(0.6, 0.9, an.y);
    float3 wallCol = float3(0.60, 0.24, 1.00);
    float3 floorCol = float3(0.20, 0.42, 1.00);
    float3 base = mix(wallCol, floorCol, floorness);
    float h = clamp(wp.y / 2.7, 0.0, 1.0);
    base = mix(base, float3(0.92, 0.38, 1.0), h * (1.0 - floorness) * 0.55);
    float shimmer = 0.5 + 0.5 * sin(scn_frame.time * 2.0 + wp.y * 3.0 + wp.x * 1.3 - wp.z * 0.7);
    float3 col = mix(base, float3(0.45, 0.95, 1.0), line) + float3(0.16, 0.05, 0.22) * shimmer * (1.0 - line);
    float a = 0.34 + 0.58 * line;
    _output.color = float4(col * a, a);
    """

    static func material() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(red: 0.6, green: 0.3, blue: 1, alpha: 0.4)
        m.isDoubleSided = true
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = true
        m.shaderModifiers = [.fragment: fragment]
        return m
    }
}

// MARK: Live mesh over the camera (device)

/// Renders ARKit's scene-reconstruction mesh with the glow material in a transparent SceneKit
/// view laid over RoomPlan's camera view, posed from the shared ARSession every frame.
///
/// [Verify] on device: assumes RoomCaptureView shows the camera image aspect-filled and
/// centred (as ARSCNView does), so ARCamera's portrait projection for this view's size lines
/// the mesh up with the picture. The mesh needs scene reconstruction on the shared session,
/// which RoomPlan turns on; MeshSampler relies on the same.
struct LiveMeshView: UIViewRepresentable {
    let session: ARSession
    /// ARKit mesh classes to leave out (from the object filter).
    var hidden: Set<MeshClass> = []
    /// Frame rate, mesh refresh pace and antialiasing for the current power tier.
    var budget: PowerBudget = PowerTier.full.budget

    func makeCoordinator() -> LiveMeshRenderer { LiveMeshRenderer(session: session) }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        v.backgroundColor = .clear
        v.isOpaque = false
        v.isUserInteractionEnabled = false
        v.antialiasingMode = budget.meshAntialias ? .multisampling2X : .none
        v.preferredFramesPerSecond = budget.meshFPS
        // Redrawn every frame: the overlay must follow the camera pose to stay on the surfaces.
        v.rendersContinuously = true
        v.scene = context.coordinator.scene
        v.pointOfView = context.coordinator.cameraNode
        v.delegate = context.coordinator
        context.coordinator.view = v
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        context.coordinator.setHidden(hidden)
        context.coordinator.setViewport(v.bounds.size)
        context.coordinator.setPace(rebuildS: budget.meshRebuildS, perPass: budget.meshAnchorsPerRebuild)
        if v.preferredFramesPerSecond != budget.meshFPS { v.preferredFramesPerSecond = budget.meshFPS }
        let aa: SCNAntialiasingMode = budget.meshAntialias ? .multisampling2X : .none
        if v.antialiasingMode != aa { v.antialiasingMode = aa }
    }

    static func dismantleUIView(_ v: SCNView, coordinator: LiveMeshRenderer) {
        v.delegate = nil
        v.scene = nil
    }
}

final class LiveMeshRenderer: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    weak var view: SCNView?
    private weak var session: ARSession?
    private let material = MeshGlow.material()
    private let lock = NSLock()
    private var viewport = CGSize(width: 390, height: 422)
    private var hidden: Set<MeshClass> = []
    private var hiddenChanged = false
    private var nodes: [UUID: SCNNode] = [:]
    private var built: [UUID: ObjectIdentifier] = [:]
    private var lastMeshUpdate: TimeInterval = 0
    private var rebuildS: TimeInterval = 0.4
    private var perPass = 6

    init(session: ARSession) {
        self.session = session
        super.init()
        scene.background.contents = UIColor.clear
        let cam = SCNCamera()
        cam.zNear = 0.05
        cam.zFar = 30
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)
    }

    func setViewport(_ s: CGSize) {
        guard s.width > 1, s.height > 1 else { return }
        lock.lock(); viewport = s; lock.unlock()
    }

    func setPace(rebuildS r: TimeInterval, perPass p: Int) {
        lock.lock(); rebuildS = r; perPass = p; lock.unlock()
    }

    func setHidden(_ h: Set<MeshClass>) {
        lock.lock()
        if h != hidden { hidden = h; hiddenChanged = true }
        lock.unlock()
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let frame = session?.currentFrame else { return }
        lock.lock()
        let size = viewport
        let hide = hidden
        let rebuildAll = hiddenChanged
        hiddenChanged = false
        let pace = rebuildS, passBudget = perPass
        lock.unlock()

        // Pose and lens from the camera, for this view's portrait viewport.
        let viewM = frame.camera.viewMatrix(for: .portrait)
        cameraNode.simdTransform = viewM.inverse
        let proj = frame.camera.projectionMatrix(for: .portrait, viewportSize: size, zNear: 0.05, zFar: 30)
        cameraNode.camera?.projectionTransform = SCNMatrix4(proj)

        // Mesh: a few changed anchors at a time, paced by the power tier. Only the anchor list is
        // kept from the frame, so ARKit can recycle the frame.
        guard time - lastMeshUpdate > pace || rebuildAll else { return }
        lastMeshUpdate = time
        let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        let live = Set(anchors.map { $0.identifier })
        for (id, n) in nodes where !live.contains(id) { n.removeFromParentNode(); nodes[id] = nil; built[id] = nil }
        var budget = rebuildAll ? Int.max : passBudget
        // Only mesh near the camera is drawn. The floor's mesh keeps growing during a scan, and
        // drawing all of it every frame made each frame slower the longer the scan ran. Pieces
        // out of range are hidden (not rebuilt) and come back when the surveyor walks back.
        let camPos = SIMD3<Float>(frame.camera.transform.columns.3.x, frame.camera.transform.columns.3.y, frame.camera.transform.columns.3.z)
        let maxDist2: Float = Self.drawRangeM * Self.drawRangeM
        for a in anchors {
            let c = SIMD3<Float>(a.transform.columns.3.x, a.transform.columns.3.y, a.transform.columns.3.z)
            let far = simd_distance_squared(c, camPos) > maxDist2
            if far {
                nodes[a.identifier]?.isHidden = true
                if rebuildAll { built[a.identifier] = nil }   // rebuilt with the new filter when back in range
                continue
            }
            let node = nodes[a.identifier] ?? {
                let n = SCNNode()
                scene.rootNode.addChildNode(n)
                nodes[a.identifier] = n
                return n
            }()
            node.isHidden = false
            node.simdTransform = a.transform
            let gid = ObjectIdentifier(a.geometry)
            guard rebuildAll || built[a.identifier] != gid, budget > 0 else { continue }
            budget -= 1
            built[a.identifier] = gid
            node.geometry = Self.geometry(a.geometry, hiding: hide, material: material)
        }
    }

    /// Mesh pieces whose centre is further than this from the camera are not drawn.
    static let drawRangeM: Float = 7

    /// Copies one anchor's mesh into a SceneKit geometry, leaving out faces of hidden classes.
    static func geometry(_ g: ARMeshGeometry, hiding: Set<MeshClass>, material: SCNMaterial) -> SCNGeometry? {
        let vs = g.vertices, ns = g.normals, fs = g.faces
        guard vs.count > 0, fs.count > 0 else { return nil }
        let vData = Data(bytes: vs.buffer.contents().advanced(by: vs.offset), count: vs.stride * vs.count)
        let nData = Data(bytes: ns.buffer.contents().advanced(by: ns.offset), count: ns.stride * ns.count)
        let vSrc = SCNGeometrySource(data: vData, semantic: .vertex, vectorCount: vs.count, usesFloatComponents: true,
                                     componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: vs.stride)
        let nSrc = SCNGeometrySource(data: nData, semantic: .normal, vectorCount: ns.count, usesFloatComponents: true,
                                     componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: ns.stride)
        let perFace = fs.indexCountPerPrimitive
        let bpi = fs.bytesPerIndex
        let fBase = fs.buffer.contents()
        var indices: [UInt32] = []
        indices.reserveCapacity(fs.count * perFace)
        let cls = hiding.isEmpty ? nil : g.classification
        for f in 0..<fs.count {
            if let cls {
                let raw = cls.buffer.contents().advanced(by: cls.offset + cls.stride * f).assumingMemoryBound(to: UInt8.self).pointee
                if let k = MeshClass(rawValue: raw), hiding.contains(k) { continue }
            }
            for k in 0..<perFace {
                let p = fBase.advanced(by: (f * perFace + k) * bpi)
                indices.append(bpi == 4 ? p.assumingMemoryBound(to: UInt32.self).pointee
                                        : UInt32(p.assumingMemoryBound(to: UInt16.self).pointee))
            }
        }
        guard !indices.isEmpty else { return nil }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geo = SCNGeometry(sources: [vSrc, nSrc], elements: [element])
        geo.materials = [material]
        return geo
    }
}

/// Which look the camera pane uses for scanned surfaces.
enum MeshLook: String, CaseIterable, Identifiable {
    case glow, coverage, off
    var id: String { rawValue }
    var title: String {
        switch self { case .glow: return "Mesh"; case .coverage: return "Coverage"; case .off: return "Camera only" }
    }
    var symbol: String {
        switch self { case .glow: return "square.grid.3x3.topleft.filled"; case .coverage: return "circle.grid.3x3.fill"; case .off: return "camera" }
    }
}
