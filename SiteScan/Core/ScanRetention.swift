import Foundation

// What a scan keeps. After a scan the surveyor chooses what stays on the phone (raw RoomPlan
// files, the LiDAR mesh, photos, measurement records, coverage, object groups such as furniture,
// device categories); Settings holds the defaults. Dropping things frees storage and makes
// backups and exports smaller. Walls, doors, windows, rooms and APs are always kept: they are
// the plan.

/// Files and records a scan produces.
enum RetentionItem: String, Codable, CaseIterable, Identifiable, Hashable {
    case rawRoomPlan = "raw_roomplan", lidarMesh = "lidar_mesh", scanPhotos = "scan_photos", devicePhotos = "device_photos"
    case measurements, coverage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rawRoomPlan: return "Raw RoomPlan files"
        case .lidarMesh: return "LiDAR mesh"
        case .scanPhotos: return "Wall and object photos"
        case .devicePhotos: return "Device photos"
        case .measurements: return "Measurement records"
        case .coverage: return "Scan coverage map"
        }
    }
    var detail: String {
        switch self {
        case .rawRoomPlan: return "JSON and USDZ per room. Needed to re-process a scan later, or for BIM tools. Largest after the mesh."
        case .lidarMesh: return "The scanned surface as OBJ. Shown in the 3D LiDAR view and exported for CAD; often the largest file."
        case .scanPhotos: return "Photos taken per wall and object as evidence for materials. The materials themselves stay."
        case .devicePhotos: return "A photo of each detected device, for review and asset records."
        case .measurements: return "Records of how thickness, ceiling heights and outlines were measured. The values stay on the plan."
        case .coverage: return "Which parts of the floor LiDAR saw well. Small."
        }
    }
    var symbol: String {
        switch self {
        case .rawRoomPlan: return "doc.text"
        case .lidarMesh: return "cube.transparent"
        case .scanPhotos: return "photo.on.rectangle"
        case .devicePhotos: return "camera.viewfinder"
        case .measurements: return "ruler"
        case .coverage: return "square.grid.3x3.fill"
        }
    }
}

struct ScanRetention: Codable, Hashable {
    var keep: Set<RetentionItem> = Set(RetentionItem.allCases)
    /// Object groups kept on the plan. Dropping one also drops its RF loss from planning.
    var keepObjectGroups: Set<ObjectGroup> = Set(ObjectGroup.allCases)
    /// Device families kept.
    var keepDeviceFamilies: Set<DeviceFamily> = Set(DeviceFamily.allCases)
    /// Keep detections nobody has confirmed yet.
    var keepUnconfirmedDevices = true
    /// Keep rejected detections, so the next scan of the floor doesn't suggest them again.
    var keepRejectedDevices = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScanRetention()
        keep = (try? c.decode(Set<RetentionItem>.self, forKey: .keep)) ?? d.keep
        keepObjectGroups = (try? c.decode(Set<ObjectGroup>.self, forKey: .keepObjectGroups)) ?? d.keepObjectGroups
        keepDeviceFamilies = (try? c.decode(Set<DeviceFamily>.self, forKey: .keepDeviceFamilies)) ?? d.keepDeviceFamilies
        keepUnconfirmedDevices = (try? c.decode(Bool.self, forKey: .keepUnconfirmedDevices)) ?? d.keepUnconfirmedDevices
        keepRejectedDevices = (try? c.decode(Bool.self, forKey: .keepRejectedDevices)) ?? d.keepRejectedDevices
    }

    var keepsEverything: Bool { self == ScanRetention() }

    /// Lean preset: plan, devices and photos of devices; no raw files, mesh or wall photos.
    static var lean: ScanRetention {
        var r = ScanRetention()
        r.keep = [.devicePhotos, .coverage]
        r.keepRejectedDevices = true
        return r
    }
}

enum RetentionPlanner {
    struct Result: Hashable {
        /// Asset files to delete from the site's folder.
        var filesToDelete: [String] = []
        var objectsRemoved = 0
        var devicesRemoved = 0
        var evidenceRemoved = 0

        var summary: String {
            var parts: [String] = []
            if !filesToDelete.isEmpty { parts.append("\(filesToDelete.count) file(s) removed") }
            if objectsRemoved > 0 { parts.append("\(objectsRemoved) object(s) dropped") }
            if devicesRemoved > 0 { parts.append("\(devicesRemoved) device(s) dropped") }
            if evidenceRemoved > 0 { parts.append("\(evidenceRemoved) evidence record(s) dropped") }
            return parts.isEmpty ? "Everything kept." : parts.joined(separator: ", ") + "."
        }
    }

    /// Which item a scan file is.
    static func item(forFile name: String) -> RetentionItem? {
        let lower = name.lowercased()
        if lower.hasSuffix("_mesh.obj") || lower.hasSuffix("_mesh.mtl") { return .lidarMesh }
        if lower.hasPrefix("scan_") && lower.contains("_mesh_part") && lower.hasSuffix(".obj") { return .lidarMesh }
        if lower.hasPrefix("scan_") && (lower.hasSuffix(".json") || lower.hasSuffix(".usdz")) { return .rawRoomPlan }
        return nil
    }

    /// Applies `r` to a floor. Only files in `deletable` are ever deleted (the files the scan just
    /// wrote, or the floor's own files when the surveyor trims an older scan), so files that saved
    /// versions or other floors use are never touched by a post-scan review.
    static func apply(_ r: ScanRetention, to f: inout Floor, deletable: Set<String>) -> Result {
        var res = Result()
        var drop = Set<String>()

        // Raw RoomPlan files and the mesh.
        for name in f.scanFiles where deletable.contains(name) {
            if let item = item(forFile: name), !r.keep.contains(item) { drop.insert(name) }
        }
        f.scanFiles.removeAll { drop.contains($0) }

        // Objects in dropped groups.
        let before = f.obstacles.count
        let droppedObjects = Set(f.obstacles.filter { !r.keepObjectGroups.contains($0.group) }.map { $0.id })
        f.obstacles.removeAll { droppedObjects.contains($0.id) }
        res.objectsRemoved = before - f.obstacles.count
        for o in f.obstacles.indices where !r.keep.contains(.scanPhotos) {
            let mine = (f.obstacles[o].photoFiles ?? []).filter { deletable.contains($0) }
            drop.formUnion(mine)
            f.obstacles[o].photoFiles = (f.obstacles[o].photoFiles ?? []).filter { !deletable.contains($0) }
            if f.obstacles[o].photoFiles?.isEmpty == true { f.obstacles[o].photoFiles = nil }
        }

        // Devices.
        if var devices = f.devices {
            let n = devices.count
            devices.removeAll { d in
                if d.linkedAPId != nil || d.linkedClosetId != nil { return false }   // part of the plan now
                if !r.keepDeviceFamilies.contains(d.family) { return true }
                if d.status == .suggested && !r.keepUnconfirmedDevices { return true }
                if d.status == .rejected && !r.keepRejectedDevices { return true }
                return false
            }
            res.devicesRemoved = n - devices.count
            let keptPhotos = Set(devices.compactMap { $0.photoFile })
            for d in f.devices ?? [] {
                if let p = d.photoFile, deletable.contains(p), !keptPhotos.contains(p) { drop.insert(p) }
            }
            if !r.keep.contains(.devicePhotos) {
                for i in devices.indices {
                    if let p = devices[i].photoFile, deletable.contains(p), devices[i].linkedAPId == nil {
                        drop.insert(p); devices[i].photoFile = nil
                    }
                }
            }
            f.devices = devices
        }

        // Wall photos.
        if !r.keep.contains(.scanPhotos) {
            for i in f.walls.indices {
                let mine = (f.walls[i].photoFiles ?? []).filter { deletable.contains($0) }
                guard !mine.isEmpty else { continue }
                drop.formUnion(mine)
                f.walls[i].photoFiles = (f.walls[i].photoFiles ?? []).filter { !deletable.contains($0) }
                if f.walls[i].photoFiles?.isEmpty == true { f.walls[i].photoFiles = nil }
            }
        }

        // Evidence records.
        if var ev = f.evidence {
            let n = ev.count
            ev.removeAll { e in
                switch e.kind {
                case .photo:
                    if let file = e.file, drop.contains(file) { return true }
                    if e.objectType == "obstacle", let id = e.objectId, droppedObjects.contains(id) { return true }
                    if e.objectType == "device" { return !r.keep.contains(.devicePhotos) && (e.file.map { deletable.contains($0) } ?? true) }
                    // A record with no file (never saved, or cleaned up earlier) goes too.
                    return !r.keep.contains(.scanPhotos) && (e.file.map { deletable.contains($0) } ?? true)
                case .mesh:
                    return e.file.map { drop.contains($0) } ?? false
                case .measurement:
                    if e.objectType == "obstacle", let id = e.objectId, droppedObjects.contains(id) { return true }
                    return !r.keep.contains(.measurements)
                case .note:
                    return false
                }
            }
            for e in f.evidence ?? [] where e.kind == .photo && !ev.contains(e) {
                if let file = e.file, deletable.contains(file) { drop.insert(file) }
            }
            res.evidenceRemoved = n - ev.count
            f.evidence = ev.isEmpty ? nil : ev
        }

        if !r.keep.contains(.coverage) { f.coverage = nil }

        // Never delete a file something kept still points at.
        let stillUsed = Set(f.scanFiles + (f.evidence ?? []).compactMap { $0.file }
                            + f.walls.flatMap { $0.photoFiles ?? [] } + f.obstacles.flatMap { $0.photoFiles ?? [] }
                            + (f.devices ?? []).compactMap { $0.photoFile } + f.accessPoints.flatMap { $0.allPhotos })
        res.filesToDelete = drop.subtracting(stillUsed).sorted()
        return res
    }

    /// Every asset file the floor refers to (to offer trimming an older scan from the floor page).
    static func files(of f: Floor) -> Set<String> {
        Set(f.scanFiles + (f.evidence ?? []).compactMap { $0.file } + f.walls.flatMap { $0.photoFiles ?? [] }
            + f.obstacles.flatMap { $0.photoFiles ?? [] } + (f.devices ?? []).compactMap { $0.photoFile })
    }
}
