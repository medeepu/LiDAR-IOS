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
        return writeOBJ(anchors: frame.anchors.compactMap { $0 as? ARMeshAnchor }, to: url)
    }

    /// Same, from mesh anchors already taken from a frame, so it can run off the main thread.
    /// The file is streamed in chunks of about 1 MB instead of being built as one string, which
    /// used to cost tens of MB of memory on a large floor. `transform` moves the mesh into the
    /// floor's coordinates when the scan was lined up after it finished (WallFit).
    /// Returns the vertex count, or 0 when there was no mesh or the file couldn't be written.
    static func writeOBJ(anchors: [ARMeshAnchor], to url: URL, transform: PlanTransform? = nil) -> Int {
        guard !anchors.isEmpty else { return 0 }
        let fm = FileManager.default
        let tmp = url.appendingPathExtension("part")
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: nil), let handle = try? FileHandle(forWritingTo: tmp) else { return 0 }
        var buffer = "# SiteScan LiDAR mesh, " + (transform == nil ? "ARKit world frame" : "floor plan frame (scan lined up with the earlier plan)")
            + ", metres, y up\n"
        buffer.reserveCapacity(1 << 20)
        var ok = true
        func flush(force: Bool = false) {
            guard ok, force || buffer.utf8.count >= 1 << 20 else { return }
            do { try handle.write(contentsOf: Data(buffer.utf8)) } catch { ok = false }
            buffer.removeAll(keepingCapacity: true)
        }
        var base = 0
        for (n, anchor) in anchors.enumerated() {
            let g = anchor.geometry
            let t = anchor.transform
            let vs = g.vertices
            let vBase = vs.buffer.contents().advanced(by: vs.offset)
            buffer += "g anchor\(n)\n"
            for i in 0..<vs.count {
                let p = vBase.advanced(by: vs.stride * i).assumingMemoryBound(to: Float.self)
                let w = t * SIMD4<Float>(p[0], p[1], p[2], 1)
                if let transform {
                    let m = transform.apply(Vec3(Double(w.x), Double(w.y), Double(w.z)))
                    buffer += String(format: "v %.4f %.4f %.4f\n", m.x, m.y, m.z)
                } else {
                    buffer += String(format: "v %.4f %.4f %.4f\n", w.x, w.y, w.z)
                }
                flush()
            }
            let faces = g.faces
            let fBase = faces.buffer.contents()
            let bpi = faces.bytesPerIndex
            let per = faces.indexCountPerPrimitive
            for f in 0..<faces.count {
                buffer += "f"
                for k in 0..<per {
                    let ptr = fBase.advanced(by: (f * per + k) * bpi)
                    let idx = bpi == 4 ? Int(ptr.assumingMemoryBound(to: UInt32.self).pointee)
                                       : Int(ptr.assumingMemoryBound(to: UInt16.self).pointee)
                    buffer += " \(base + idx + 1)"
                }
                buffer += "\n"
                flush()
            }
            base += vs.count
        }
        flush(force: true)
        try? handle.close()
        guard ok else { try? fm.removeItem(at: tmp); return 0 }
        try? fm.removeItem(at: url)
        do { try fm.moveItem(at: tmp, to: url) } catch { try? fm.removeItem(at: tmp); return 0 }
        return base
    }
}
