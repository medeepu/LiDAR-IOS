import Foundation
import SceneKit
import UIKit

/// 3D model of the site as USDZ (opens in Quick Look / AR Quick Look, Reality Composer, Blender,
/// Omniverse). Built from the same Mesh3D as the OBJ export and written by SceneKit.
/// [Verify] SCNScene.write(to:) picks the USDZ writer from the ".usdz" extension (iOS 13+).
enum USDZExporter {
    static func scene(for mesh: Mesh3D) -> SCNScene {
        let scene = SCNScene()
        for g in mesh.groups where !g.triangles.isEmpty {
            // Flat shading: one vertex per triangle corner, with the face normal.
            var verts: [SCNVector3] = []
            var normals: [SCNVector3] = []
            verts.reserveCapacity(g.triangles.count * 3)
            for t in g.triangles {
                let a = g.vertices[t.0], b = g.vertices[t.1], c = g.vertices[t.2]
                let ux = b.x - a.x, uy = b.y - a.y, uz = b.z - a.z
                let vx = c.x - a.x, vy = c.y - a.y, vz = c.z - a.z
                var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx
                let len = max(1e-12, (nx * nx + ny * ny + nz * nz).squareRoot())
                nx /= len; ny /= len; nz /= len
                for p in [a, b, c] {
                    verts.append(SCNVector3(Float(p.x), Float(p.y), Float(p.z)))
                    normals.append(SCNVector3(Float(nx), Float(ny), Float(nz)))
                }
            }
            let indices = (0..<Int32(verts.count)).map { $0 }
            let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals)],
                                       elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
            let m = SCNMaterial()
            m.name = OBJExporter.safe(OBJExporter.materialName(g))
            m.diffuse.contents = UIColor(hex: g.colorHex)
            m.transparency = CGFloat(g.opacity)
            m.isDoubleSided = g.opacity < 1
            m.lightingModel = .physicallyBased
            m.roughness.contents = 0.85
            geometry.materials = [m]
            let node = SCNNode(geometry: geometry)
            node.name = OBJExporter.safe(g.name)
            scene.rootNode.addChildNode(node)
        }
        return scene
    }

    static func write(project: SiteProject, to url: URL) throws {
        let mesh = Mesh3D.build(project: project)
        let s = scene(for: mesh)
        try? FileManager.default.removeItem(at: url)
        let ok = s.write(to: url, options: nil, delegate: nil, progressHandler: nil)
        if !ok || !FileManager.default.fileExists(atPath: url.path) {
            throw NSError(domain: "SiteScan", code: 3, userInfo: [NSLocalizedDescriptionKey: "SceneKit could not write the USDZ file."])
        }
    }
}
