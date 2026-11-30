import ARKit
import Metal

/// Reads the LiDAR scene-reconstruction mesh (ARMeshAnchor) into world-space samples for
/// Core/MeshAnalysis: every vertex (unclassified) plus each face centre with ARKit's
/// classification (wall, floor, ceiling, door, window, ...).
enum MeshSampler {
    static func samples(from session: ARSession, maxSamples: Int = 600_000) -> [MeshSample] {
        guard let frame = session.currentFrame else { return [] }
        let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        var out: [MeshSample] = []
        let totalFaces = anchors.reduce(0) { $0 + $1.geometry.faces.count }
        let totalVerts = anchors.reduce(0) { $0 + $1.geometry.vertices.count }
        let step = max(1, (totalFaces + totalVerts) / maxSamples)
        out.reserveCapacity(min(maxSamples, totalFaces + totalVerts))

        for anchor in anchors {
            let g = anchor.geometry
            let t = anchor.transform
            let vs = g.vertices
            let vBase = vs.buffer.contents().advanced(by: vs.offset)

            func vertex(_ i: Int) -> SIMD3<Float> {
                let p = vBase.advanced(by: vs.stride * i).assumingMemoryBound(to: Float.self)
                let w = t * SIMD4<Float>(p[0], p[1], p[2], 1)
                return SIMD3<Float>(w.x, w.y, w.z)
            }

            var i = 0
            while i < vs.count {
                let w = vertex(i)
                out.append(MeshSample(p: Vec3(Double(w.x), Double(w.y), Double(w.z)), cls: .unclassified))
                i += step
            }

            let faces = g.faces
            let fBase = faces.buffer.contents()
            let perFace = faces.indexCountPerPrimitive
            let bpi = faces.bytesPerIndex
            func index(_ face: Int, _ k: Int) -> Int {
                let ptr = fBase.advanced(by: (face * perFace + k) * bpi)
                return bpi == 4 ? Int(ptr.assumingMemoryBound(to: UInt32.self).pointee)
                                : Int(ptr.assumingMemoryBound(to: UInt16.self).pointee)
            }
            let cls = g.classification
            var f = 0
            while f < faces.count {
                var c = SIMD3<Float>(0, 0, 0)
                for k in 0..<perFace { c += vertex(index(f, k)) }
                c /= Float(perFace)
                var kind = MeshClass.unclassified
                if let cls {
                    let raw = cls.buffer.contents().advanced(by: cls.offset + cls.stride * f).assumingMemoryBound(to: UInt8.self).pointee
                    kind = MeshClass(rawValue: raw) ?? MeshClass.unclassified
                }
                out.append(MeshSample(p: Vec3(Double(c.x), Double(c.y), Double(c.z)), cls: kind))
                f += step
            }
        }
        return out
    }
}
