import Foundation
import ARKit

// "Add rooms": scanning a big floor in several sessions. The session's rooms are added to the
// floor (RoomAppend) instead of replacing it, after lining them up with the rooms already on
// the plan (AppendAlignment), or after the surveyor places them by hand (PlaceRoomsView).
//
// Heat and battery: lining up is ARKit's own relocalisation, as for any re-scan. The merge,
// line-up and map save run once when the session finishes, off the main thread (the merge is a
// single pass over walls; the map is written on a utility queue). Nothing extra runs while
// scanning except drawing the faint earlier rooms on the live plan.

/// New rooms waiting to be placed by hand.
struct PendingPlacement: Identifiable {
    let id = UUID()
    /// The new rooms in the session's own coordinates (only what the scan found).
    var part: Floor
    /// The floor as it is on the plan.
    var old: Floor
    var guess: PlanTransform
    var reason: String
    var anchors: AnchorSightings
    var files: [String]
    var worldMap: ARWorldMap?
    var mapStatus: String
    var summaryParts: String
    var devicesSuggested: Int
}

/// Written next to the checkpointed rooms of an Add rooms session, so finishing or continuing it
/// later still adds rooms instead of replacing the floor.
struct AddRoomsCheckpoint: Codable, Hashable {
    var near: Vec2?
    var areaName: String?
    var areaTransform: PlanTransform?
    var areaMin: Vec2?
    var areaMax: Vec2?
    var startCamera: Vec2?

    static let fileName = "add_rooms.json"

    static func read(in folder: URL) -> AddRoomsCheckpoint? {
        (try? Data(contentsOf: folder.appendingPathComponent(fileName))).flatMap { try? JSONDecoder().decode(AddRoomsCheckpoint.self, from: $0) }
    }

    func write(in folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }
}

extension Floor {
    /// Only what a scan added, for RoomAppend: its walls, openings, objects, rooms and evidence,
    /// the devices not already on `old`, and the scan's files.
    func scanPart(excludingDevicesOf old: Floor, files: [String]) -> Floor {
        var f = Floor(id: id, name: name, level: level, elevationM: elevationM, ceilingHeightM: ceilingHeightM)
        f.floorWorldY = floorWorldY
        f.walls = walls; f.openings = openings; f.obstacles = obstacles; f.rooms = rooms
        let oldIds = Set((old.devices ?? []).map { $0.id })
        f.devices = devices?.filter { !oldIds.contains($0.id) }
        f.evidence = evidence
        f.coverage = coverage
        f.scanFiles = files
        f.scannedAt = scannedAt
        return f
    }

    /// The floor's scanned content moved by `t` (Add rooms placed by hand).
    func movingContent(by t: PlanTransform) -> Floor {
        var c = ScanContent(walls: walls, openings: openings, obstacles: obstacles, rooms: rooms, floorWorldY: floorWorldY ?? 0,
                            evidence: evidence ?? [], devices: devices ?? [], coverage: coverage, underlay: nil)
        c.move(by: t)
        var f = self
        f.walls = c.walls; f.openings = c.openings; f.obstacles = c.obstacles; f.rooms = c.rooms
        f.evidence = c.evidence.isEmpty ? nil : c.evidence
        f.devices = c.devices.isEmpty ? nil : c.devices
        f.coverage = c.coverage
        f.floorWorldY = floorWorldY.map { _ in c.floorWorldY }
        return f
    }
}

extension FloorScanSession {
    func saveAppendCheckpoint() {
        guard let folder = checkpointFolder else { return }
        AddRoomsCheckpoint(near: appendNear, areaName: inFloorFrameForAppend ? lineUpArea?.name : nil,
                           areaTransform: inFloorFrameForAppend ? lineUpArea?.transform : nil,
                           areaMin: lineUpArea?.areaMin, areaMax: lineUpArea?.areaMax, startCamera: appendStartCamera).write(in: folder)
    }

    /// Restores Add rooms mode for a checkpointed session (finished or continued later).
    func restoreAppend(_ c: AddRoomsCheckpoint, floor: Floor?) {
        appendMode = true
        appendNear = c.near
        ghostSource = floor
        if let name = c.areaName, let t = c.areaTransform, let lo = c.areaMin, let hi = c.areaMax {
            lineUpArea = FloorMapStore.AreaRecord(name: name, savedAt: Date(), frameId: floor?.scanFrameId ?? "", mapStatus: "",
                                                  bytes: 0, transform: t, areaMin: lo, areaMax: hi, session: 0)
        }
        appendStartCamera = c.startCamera
        appendVersionLabel = "Add rooms"
    }

    private var inFloorFrameForAppend: Bool { inFloorFrame }

    /// Called from finish(): adds the rooms, or asks for a placement by hand.
    func applyAppend(_ result: FloorAssembler.Output, worldMap: (map: ARWorldMap?, status: String), store: ProjectStore, settings: AppSettings) {
        guard let a = result.append, let current = store.project(projectId)?.floors.first(where: { $0.id == floorId }) else { return }
        let part = result.floor.scanPart(excludingDevicesOf: current, files: result.files)
        let counts = "\(result.counts.walls) walls, \(result.counts.openings) doors/windows/openings, \(result.counts.objects) objects scanned. "
        if case .needsPlacement(let reason, let guess) = a {
            placement = PendingPlacement(part: part, old: current, guess: guess, reason: reason, anchors: result.anchors,
                                         files: result.files, worldMap: worldMap.map, mapStatus: worldMap.status,
                                         summaryParts: counts, devicesSuggested: result.devicesSuggested)
            finishStep = nil
            state = .placing
            Haptics.warning()
            return
        }
        commitAppend(part: part, anchors: result.anchors, lineUp: a.lineUp ?? .sharedWalls, transform: a.transform,
                     alignmentText: a.summary, files: result.files, worldMap: worldMap.map, mapStatus: worldMap.status,
                     countsText: counts, devicesSuggested: result.devicesSuggested, store: store, settings: settings)
    }

    /// The surveyor placed the new rooms: add them there.
    func confirmPlacement(_ t: PlanTransform, store: ProjectStore) {
        guard let p = placement else { return }
        placement = nil
        state = .merging
        finishStep = "Adding the rooms…"
        var anchors = p.anchors
        anchors.move(by: t)
        commitAppend(part: p.part.movingContent(by: t), anchors: anchors, lineUp: .byHand, transform: t,
                     alignmentText: AppendAlignment.byHand(t).summary, files: p.files, worldMap: p.worldMap, mapStatus: p.mapStatus,
                     countsText: p.summaryParts, devicesSuggested: p.devicesSuggested, store: store, settings: AppSettingsStore.shared.settings)
    }

    /// The surveyor chose not to add the rooms. The floor is unchanged; the scan's files are removed.
    func leaveOutPlacement(store: ProjectStore) {
        guard let p = placement else { return }
        placement = nil
        for f in p.files { try? FileManager.default.removeItem(at: store.assetURL(projectId: projectId, file: f)) }
        ScanCheckpoint.clear(projectId: projectId, floorId: floorId, store: store)
        coach.releaseMemory()
        state = .failed("The new rooms were left out, so the floor is unchanged. Start Add rooms again from a doorway and scan a few metres of a room you scanned before.")
    }

    private func commitAppend(part: Floor, anchors: AnchorSightings, lineUp: SessionLineUp, transform: PlanTransform?, alignmentText: String,
                              files: [String], worldMap: ARWorldMap?, mapStatus: String, countsText: String, devicesSuggested: Int,
                              store: ProjectStore, settings: AppSettings) {
        guard var base = store.project(projectId)?.floors.first(where: { $0.id == floorId }) else { return }
        FloorSessions.ensureBaseline(&base)
        let index = FloorSessions.nextIndex(base)
        let merged = RoomAppend.apply(new: part, onto: base)
        var f = merged.floor
        var record = ScanSessionRecord(index: index, at: Date(), lineUp: lineUp)
        record.roomIds = merged.added.roomIds
        record.wallIds = merged.added.wallIds
        record.openingIds = merged.added.openingIds
        record.obstacleIds = merged.added.obstacleIds
        record.deviceIds = merged.added.deviceIds
        record.sharedWalls = merged.added.sharedWalls
        record.transform = transform.flatMap { $0.isIdentity ? nil : $0 }
        let addedPts = f.walls.filter { merged.added.wallIds.contains($0.id) }.flatMap { [$0.start, $0.end] }
            + f.rooms.filter { merged.added.roomIds.contains($0.id) }.flatMap { $0.polygon }
        let bounds = Bounds2D(points: addedPts)
        record.areaMin = bounds?.min
        record.areaMax = bounds?.max

        // This session's map of the space, for the next session starting in this area.
        if let map = worldMap, let frame = base.scanFrameId, let b = bounds {
            // A session that lined up with an area map is in that map's coordinates: same move.
            let move = lineUp == .savedMap ? (lineUpArea?.transform ?? .identity) : (transform ?? .identity)
            var lo = b.min, hi = b.max
            if lineUp == .savedMap, let area = lineUpArea, !area.name.isEmpty {
                lo = Vec2(min(lo.x, area.areaMin.x), min(lo.y, area.areaMin.y))
                hi = Vec2(max(hi.x, area.areaMax.x), max(hi.y, area.areaMax.y))
            }
            record.areaMapName = FloorMapStore.saveArea(map, mapStatus: mapStatus, frameId: frame, transform: move, areaMin: lo, areaMax: hi,
                                                        session: index, replacing: lineUp == .savedMap ? lineUpArea?.name : nil,
                                                        projectId: projectId, floorId: floorId, store: store)
        }
        f.scanSessions = (base.scanSessions ?? []) + [record]
        if !anchors.isEmpty {
            f.anchors = FloorAnchor.record(anchors, into: base.anchors ?? [], floorY: base.floorWorldY ?? 0, session: index)
        }
        let saved = f
        store.updateFloor(projectId: projectId, floorId: floorId) { $0 = saved }
        alignment = transform.map { .wallFit($0, score: 1) } ?? .sameFrame
        devicesFound = devicesSuggested
        writtenFiles = Set(files + (part.evidence ?? []).compactMap { $0.file })
        appendVersionLabel = "Session \(index): +\(merged.report.roomsAdded) room(s)"
        let versionText: String
        if settings.reviewAfterScan {
            needsReview = true
            savedVersion = ScanReview.saveScanVersion(store: store, projectId: projectId, floorId: floorId, label: versionLabel)
            versionText = (savedVersion.map { " Saved as \($0.title)." } ?? "") + " Review the scan to confirm devices and choose what to keep."
        } else {
            versionText = " " + ScanReview.complete(store: store, projectId: projectId, floorId: floorId, deletable: writtenFiles,
                                                     retention: settings.retention, versionLabel: versionLabel)
        }
        let gaps = FloorGaps.find(saved).count
        let gapText = gaps > 0 ? " \(gaps) doorway(s) still lead to unscanned space." : " No doorways lead to unscanned space."
        let labelText = anchors.isEmpty ? "" : " \(anchors.count) doorframe label(s) recorded."
        lastSummary = "Session \(index). " + countsText + merged.report.summary + alignmentText + gapText + labelText + versionText
        ScanCheckpoint.clear(projectId: projectId, floorId: floorId, store: store)
        coach.releaseMemory()
        finishStep = nil
        state = .finished
        Haptics.success()
    }
}
