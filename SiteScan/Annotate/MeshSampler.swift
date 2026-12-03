import ARKit
import Metal

/// Reads the LiDAR scene-reconstruction mesh (ARMeshAnchor) into world-space samples for
/// Core/MeshAnalysis: every vertex (unclassified) plus each face centre with ARKit's
/// classification (wall, floor, ceiling, door, window, ...).
enum MeshSampler {
    static func samples(from session: ARSession, maxSamples: Int = 600_000) -> [MeshSample] {
        samplesWithStep(from: session, maxSamples: maxSamples).samples
    }

    /// Samples plus the stride used (each sample stands for `step` mesh elements), for coverage weighting.
    static func samplesWithStep(from session: ARSession, maxSamples: Int) -> (samples: [MeshSample], step: Int) {
        guard let frame = session.currentFrame else { return ([], 1) }
        return samplesWithStep(anchors: frame.anchors.compactMap { $0 as? ARMeshAnchor }, maxSamples: maxSamples)
    }

    /// Same, from mesh anchors already taken from a frame. Safe off the main thread: an anchor's
    /// geometry never changes after ARKit hands it out (updates arrive as new anchor objects).
    static func samplesWithStep(anchors: [ARMeshAnchor], maxSamples: Int) -> (samples: [MeshSample], step: Int) {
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
        return (out, step)
    }

    /// Writes the whole scene-reconstruction mesh as a Wavefront OBJ in ARKit world metres (y up),
    /// with one group per mesh anchor. Returns the vertex count (0 if there was no mesh).
    static func writeOBJ(from session: ARSession, to url: URL) -> Int {
        guard let frame = session.currentFrame else { return 0 }
        let anchors = frame.anchors.compactMap { $0 as? ARMeshAnchor }
        guard !anchors.isEmpty else { return 0 }
        var text = "# SiteScan LiDAR mesh, ARKit world frame, metres, y up\n"
        text.reserveCapacity(anchors.reduce(0) { $0 + $1.geometry.vertices.count } * 40)
        var base = 0
        for (n, anchor) in anchors.enumerated() {
            let g = anchor.geometry
            let t = anchor.transform
            let vs = g.vertices
            let vBase = vs.buffer.contents().advanced(by: vs.offset)
            text += "g anchor\(n)\n"
            for i in 0..<vs.count {
                let p = vBase.advanced(by: vs.stride * i).assumingMemoryBound(to: Float.self)
                let w = t * SIMD4<Float>(p[0], p[1], p[2], 1)
                text += String(format: "v %.4f %.4f %.4f\n", w.x, w.y, w.z)
            }
            let faces = g.faces
            let fBase = faces.buffer.contents()
            let bpi = faces.bytesPerIndex
            let per = faces.indexCountPerPrimitive
            for f in 0..<faces.count {
                var idx: [Int] = []
                for k in 0..<per {
                    let ptr = fBase.advanced(by: (f * per + k) * bpi)
                    idx.append(bpi == 4 ? Int(ptr.assumingMemoryBound(to: UInt32.self).pointee)
                                        : Int(ptr.assumingMemoryBound(to: UInt16.self).pointee))
                }
                text += "f " + idx.map { String(base + $0 + 1) }.joined(separator: " ") + "\n"
            }
            base += vs.count
        }
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { return 0 }
        return base
    }
}
