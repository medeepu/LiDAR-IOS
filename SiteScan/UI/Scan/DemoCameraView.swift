import SwiftUI
import UIKit
import SceneKit

/// Stand-in for the camera in the simulated scan: the demo floor rendered in 3D as plain
/// "real world" surfaces, with everything scanned so far glowing (the same mesh look as on a
/// device). The view walks from wall to wall as faces come in. Nothing here is a camera image.
struct DemoCameraView: UIViewRepresentable {
    let level: Int
    /// Wall faces scanned so far (the newest last); the view looks at the newest.
    var faces: [Wall]
    var coverage: CoverageGrid
    /// Objects scanned so far, already filtered by type.
    var scannedObjects: [Obstacle]
    var look: MeshLook = .glow

    func makeCoordinator() -> DemoCameraScene { DemoCameraScene(level: level) }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(frame: .zero)
        v.scene = context.coordinator.scene
        v.pointOfView = context.coordinator.cameraNode
        v.backgroundColor = UIColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1)
        let budget = PowerMonitor.shared.budget
        v.antialiasingMode = budget.meshAntialias ? .multisampling2X : .none
        v.rendersContinuously = true      // the glow shimmers
        v.preferredFramesPerSecond = budget.meshFPS
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        context.coordinator.update(faces: faces, coverage: coverage, objects: scannedObjects, look: look)
    }
}

final class DemoCameraScene {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    private let glowRoot = SCNNode()
    private let glow = MeshGlow.material()
    private let rooms: [[Vec2]]
    private var signature = ""

    init(level: Int) {
        let layout = DemoSite.layout(level: level >= 1 ? 1 : 0)
        rooms = layout.rooms.map { $0.1 }
        let cam = SCNCamera()
        cam.fieldOfView = 68
        cam.zNear = 0.05
        cam.zFar = 60
        cameraNode.camera = cam
        cameraNode.position = SCNVector3(10, 1.5, -6)
        cameraNode.look(at: SCNVector3(10, 1.2, -11))
        scene.rootNode.addChildNode(cameraNode)
        scene.rootNode.addChildNode(glowRoot)
        buildWorld(layout, level: level >= 1 ? 1 : 0)
    }

    // MARK: The "real" room

    private static func mat(_ hex: String, alpha: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = UIColor(Color(hex: hex)).withAlphaComponent(alpha)
        if alpha < 1 { m.transparency = alpha; m.isDoubleSided = true }
        return m
    }

    private func buildWorld(_ l: DemoSite.Layout, level: Int) {
        let floor = SCNNode(geometry: SCNPlane(width: 26, height: 18))
        floor.geometry?.materials = [Self.mat("#8A7A68")]
        floor.eulerAngles.x = -.pi / 2
        floor.position = SCNVector3(10, 0, -6)
        scene.rootNode.addChildNode(floor)

        for w in l.walls {
            let d = w.b - w.a
            let len = (d.x * d.x + d.y * d.y).squareRoot()
            let glass = w.material.hasPrefix("glass")
            // A little thinner than the real wall, so scanned faces (at the surface) sit just in front.
            let box = SCNBox(width: CGFloat(len), height: 2.7, length: CGFloat(max(0.006, w.thickness - 0.03)), chamferRadius: 0)
            box.materials = [glass ? Self.mat("#9FD3EA", alpha: 0.25) : Self.mat(w.exterior ? "#CFC8BC" : "#E4DED4")]
            let n = SCNNode(geometry: box)
            n.position = SCNVector3(Float((w.a.x + w.b.x) / 2), 1.35, Float(-(w.a.y + w.b.y) / 2))
            n.eulerAngles.y = Float(atan2(d.y, d.x))
            scene.rootNode.addChildNode(n)
        }

        var f = Floor(id: "demo", name: "", level: 0, elevationM: 0, ceilingHeightM: nil)
        f.obstacles = l.obstacles.enumerated().map { i, o in
            Obstacle(id: "o\(i + 1)", category: o.0, materialId: o.1, materialSource: .suggested,
                     polygon: o.2, heightM: o.3, baseM: 0, detectionConfidence: "medium")
        }
        f.level = level
        DemoSite.addShapedObjects(&f)
        for o in f.obstacles {
            let dark = ["server_rack", "metal_furniture", "refrigerator"].contains(o.materialId)
            if let n = Self.extrude(o.outline, height: o.heightM, grow: 0, material: Self.mat(dark ? "#3C4248" : "#8C6B52")) {
                scene.rootNode.addChildNode(n)
            }
        }

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 520
        scene.rootNode.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 650
        sun.eulerAngles = SCNVector3(-0.9, 0.5, 0)
        scene.rootNode.addChildNode(sun)
    }

    /// An object footprint extruded to its height (plan y -> scene -z), optionally grown slightly.
    static func extrude(_ outline: [Vec2], height: Double, grow: Double, material: SCNMaterial) -> SCNNode? {
        guard outline.count >= 3 else { return nil }
        let c = polygonCentroid(outline)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: outline[0].x - c.x, y: outline[0].y - c.y))
        for p in outline.dropFirst() { path.addLine(to: CGPoint(x: p.x - c.x, y: p.y - c.y)) }
        path.close()
        let h = height + grow
        let shape = SCNShape(path: path, extrusionDepth: CGFloat(h))
        shape.materials = [material]
        let n = SCNNode(geometry: shape)
        // Extrusion runs along z; turn it upright so the footprint lies on the floor.
        n.eulerAngles.x = -.pi / 2
        n.position = SCNVector3(Float(c.x), Float(h / 2), Float(-c.y))
        if grow > 0 {
            let s = Float(1 + grow * 2)
            n.scale = SCNVector3(s, s, 1)
        }
        return n
    }

    // MARK: Scanned surfaces

    func update(faces: [Wall], coverage: CoverageGrid, objects: [Obstacle], look: MeshLook) {
        let sig = "\(faces.count)|\(coverage.hits.count)|\(coverage.hits.reduce(0) { $0 &+ Int($1) })|\(objects.map(\.id).joined(separator: ","))|\(look.rawValue)"
        guard sig != signature else { return }
        signature = sig
        glowRoot.childNodes.forEach { $0.removeFromParentNode() }

        switch look {
        case .glow:
            for w in faces {
                let d = w.end - w.start
                let plane = SCNPlane(width: CGFloat(w.length), height: CGFloat(w.heightM))
                plane.materials = [glow]
                let n = SCNNode(geometry: plane)
                let m = w.segment.midpoint
                n.position = SCNVector3(Float(m.x), Float(w.heightM / 2), Float(-m.y))
                n.eulerAngles.y = Float(atan2(d.y, d.x))
                glowRoot.addChildNode(n)
            }
            if let g = Self.cellsGeometry(coverage, minQuality: .low) {
                g.materials = [glow]
                glowRoot.addChildNode(SCNNode(geometry: g))
            }
            for o in objects {
                if let n = Self.extrude(o.outline, height: o.measuredHeightM ?? o.heightM, grow: 0.015, material: glow) {
                    glowRoot.addChildNode(n)
                }
            }
        case .coverage:
            func tint(_ q: CoverageGrid.Quality) -> SCNMaterial {
                let m = SCNMaterial()
                m.lightingModel = .constant
                m.diffuse.contents = UIColor(Color(hex: CoverageGrid.hex(q)))
                m.transparency = 0.6
                m.isDoubleSided = true          // the cell quads face down with this winding
                m.writesToDepthBuffer = false
                return m
            }
            // Floor: each covered cell in its quality colour.
            for q in [CoverageGrid.Quality.low, .fair, .good] {
                if let g = Self.cellsGeometry(coverage, only: q) {
                    g.materials = [tint(q)]
                    let node = SCNNode(geometry: g)
                    node.renderingOrder = 10
                    glowRoot.addChildNode(node)
                }
            }
            // Walls: each scanned face in the quality of the floor just in front of it.
            for w in faces {
                let mid = w.segment.midpoint, n = w.segment.direction.perpendicular
                let q = max(coverage.quality(at: mid + n * 0.4), coverage.quality(at: mid - n * 0.4))
                guard q > .none else { continue }
                let plane = SCNPlane(width: CGFloat(w.length), height: CGFloat(w.heightM))
                plane.materials = [tint(q)]
                let node = SCNNode(geometry: plane)
                node.position = SCNVector3(Float(mid.x), Float(w.heightM / 2), Float(-mid.y))
                let d = w.end - w.start
                node.eulerAngles.y = Float(atan2(d.y, d.x))
                glowRoot.addChildNode(node)
            }
            for o in objects {
                let q = coverage.quality(at: polygonCentroid(o.outline))
                if q > .none, let n = Self.extrude(o.outline, height: o.measuredHeightM ?? o.heightM, grow: 0.015, material: tint(q)) {
                    glowRoot.addChildNode(n)
                }
            }
        case .off:
            break
        }

        // Walk towards the newest face: stand inside its room, back from the wall, and look at it.
        if let w = faces.last {
            let mid = w.segment.midpoint
            let n = w.segment.direction.perpendicular
            let side = [mid + n * 0.6, mid - n * 0.6].first { p in rooms.contains { pointInPolygon(p, $0) } } ?? mid
            let room = rooms.first { pointInPolygon(side, $0) }
            let centre = room.map { polygonCentroid($0) } ?? Vec2(10, 6)
            var eye = centre + (centre - mid) * 0.35
            if eye.distance(to: mid) < 1.6 { eye = mid + (side - mid) * (2.4 / 0.6) }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.6
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            cameraNode.position = SCNVector3(Float(eye.x), 1.55, Float(-eye.y))
            cameraNode.look(at: SCNVector3(Float(mid.x), 1.15, Float(-mid.y)))
            SCNTransaction.commit()
        }
    }

    /// Covered cells as flat squares just above the floor.
    static func cellsGeometry(_ g: CoverageGrid, minQuality: CoverageGrid.Quality? = nil, only: CoverageGrid.Quality? = nil) -> SCNGeometry? {
        var verts: [SCNVector3] = []
        var idx: [UInt32] = []
        let h = Float(g.cellM / 2) * 0.96
        for cell in g.cells() {
            if let only, cell.quality != only { continue }
            if let minQuality, cell.quality < minQuality { continue }
            let x = Float(cell.center.x), z = Float(-cell.center.y)
            let b = UInt32(verts.count)
            verts += [SCNVector3(x - h, 0.02, z - h), SCNVector3(x + h, 0.02, z - h),
                      SCNVector3(x + h, 0.02, z + h), SCNVector3(x - h, 0.02, z + h)]
            idx += [b, b + 2, b + 1, b, b + 3, b + 2]   // faces down; materials here are double-sided
        }
        guard !verts.isEmpty else { return nil }
        let normals = [SCNVector3](repeating: SCNVector3(0, 1, 0), count: verts.count)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }
}
