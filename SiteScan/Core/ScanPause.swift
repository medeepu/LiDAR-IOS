import Foundation

/// A floor scan paused on purpose, to be continued later (another hour or another day).
/// Saved next to the rooms already checkpointed (ScanCheckpoint) in <site>/inprogress/<floorId>/:
///   pause.json          this record
///   worldmap.arworldmap ARKit's map of the space, used to line the new session up with the old one
///   mesh_samples.bin    LiDAR mesh points so far (object outlines, wall thickness, ceiling devices)
///   mesh_partN.obj      the LiDAR mesh of each part, kept as evidence
///   ev_NNN.jpg          photo evidence taken so far
struct ScanPauseRecord: Codable, Hashable {
    var pausedAt: Date
    var setup: ScanSetup
    var rooms: Int
    /// An ARWorldMap was saved, so the next session can relocalise into the same coordinates.
    var hasWorldMap: Bool
    /// ARKit's mapping status when it was saved: "mapped", "extending", "limited" or "not_available".
    var mapStatus: String
    var photos: [EvidenceItem]
    var meshSamples: Int
    var meshFiles: [String]
    /// How many times this scan has been paused.
    var parts: Int
    /// Time spent scanning before the pause, seconds.
    var scanSeconds: Double?
    /// The paused session had lined up with the floor's saved map (FloorMapStore), so its rooms
    /// are in the floor's coordinates.
    var inFloorFrame: Bool?

    /// What the surveyor should expect when continuing.
    var resumeAdvice: String {
        guard hasWorldMap else {
            return "No map of the space was saved, so new rooms start in their own coordinates. Check that they line up with the saved rooms."
        }
        switch mapStatus {
        case "mapped", "extending":
            return "Start where you stopped and point the camera at walls you already scanned. The app lines the new rooms up with the saved ones."
        default:
            return "The saved map of the space is thin. Start exactly where you stopped and move slowly over walls you already scanned so it can line up."
        }
    }
}

/// Packs LiDAR mesh samples as 13 bytes each (x, y, z as Float32 little-endian, then the class),
/// so a paused scan keeps its mesh without the full OBJ text. 600,000 samples are about 7.8 MB.
enum MeshSampleCodec {
    static let bytesPerSample = 13

    static func encode(_ samples: [MeshSample]) -> Data {
        var d = Data(capacity: samples.count * bytesPerSample)
        func put(_ v: Double) {
            var bits = Float(v).bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { d.append(contentsOf: $0) }
        }
        for s in samples {
            put(s.p.x); put(s.p.y); put(s.p.z)
            d.append(s.cls.rawValue)
        }
        return d
    }

    static func decode(_ d: Data) -> [MeshSample] {
        let n = d.count / bytesPerSample
        var out: [MeshSample] = []
        out.reserveCapacity(n)
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            func float(_ at: Int) -> Double {
                Double(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))))
            }
            for i in 0..<n {
                let o = i * bytesPerSample
                let cls = MeshClass(rawValue: raw[o + 12]) ?? .unclassified
                out.append(MeshSample(p: Vec3(float(o), float(o + 4), float(o + 8)), cls: cls))
            }
        }
        return out
    }

    /// Joins two sample sets and thins the result to at most `max`, keeping both evenly.
    static func merge(_ a: [MeshSample], _ b: [MeshSample], max: Int = 600_000) -> [MeshSample] {
        let all = a + b
        guard all.count > max, max > 0 else { return all }
        let step = Double(all.count) / Double(max)
        return (0..<max).map { all[Int(Double($0) * step)] }
    }
}
