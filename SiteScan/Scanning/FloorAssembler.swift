import Foundation
import ARKit
import RoomPlan

/// Turns a finished floor scan into the floor's plan, off the main thread.
///
/// Before this existed, FloorScanSession.finish() did all of it on the main thread: reading up to
/// 600,000 mesh samples, building the whole OBJ mesh as one string, exporting USDZ per room,
/// tracing object outlines, mesh analysis and the ceiling device search, plus four saves of the
/// whole site. On a large floor the screen froze at the end of the scan and memory spiked.
///
/// Now the session hands over plain values (RoomPlan output, mesh anchors, photos, the live
/// device sightings and the floor as it was) and gets back the finished floor content, which it
/// applies in one save. The steps are:
///   1. Convert RoomPlan's output to walls, openings, objects and rooms.
///   2. Decide how this scan relates to the old plan (ScanAlignment): same frame, lined up by
///      matching walls (WallFit, then everything is moved onto the old plan), or not aligned.
///   3. Sample the mesh, trace objects, write raw files, photos and the mesh (streamed).
///   4. Carry over materials, thickness and device decisions only when step 2 lined up.
///   5. Mesh thickness at openings, ceiling heights and device detection on the result.
///
/// Heat and battery: the same work as before, done once per scan at the end, at user-initiated
/// priority on a background thread. Peak memory is lower (the mesh streams to disk). Nothing here
/// runs during scanning.
enum FloorAssembler {
    struct Input {
        // RoomPlan output (merged structure, or the rooms combined)
        var walls: [CapturedRoom.Surface]
        var doors: [CapturedRoom.Surface]
        var windows: [CapturedRoom.Surface]
        var openings: [CapturedRoom.Surface]
        var floors: [CapturedRoom.Surface]
        var objects: [CapturedRoom.Object]
        var capturedRooms: [CapturedRoom]
        var rawRooms: [CapturedRoom]
        var structure: CapturedStructure?
        var library: MaterialLibrary

        // Mesh, photos, sightings from the live scan
        var anchors: [ARMeshAnchor]
        /// Mesh points from earlier sessions of a paused scan that share this scan's coordinates.
        var earlierSamples: [MeshSample]
        var evidence: [(item: EvidenceItem, jpeg: Data?)]
        var coverage: CoverageGrid
        var underlay: BlueprintUnderlay?
        var fusion: DeviceFusion
        var stats: ScanStats

        // The floor as it was, and how this scan's coordinates relate to it
        var oldFloor: Floor
        /// The session lined up with the floor's saved map (or continued one that had).
        var inFloorFrame: Bool

        // Settings
        var detectionOn: Bool
        var detectionMinConfidence: Double
        /// Scanning mode, stored on the floor for readiness.
        var environment: SurveyEnvironment?
        /// What the walls are usually made of: the site's confirmed profile, else a guess from the mode and country.
        var construction: ConstructionProfile

        // Where files go
        var assetsFolder: URL
        /// Per-scan stamp in file names, so earlier versions' files are kept.
        var stamp: String
        var checkpointFolder: URL?
        var priorMeshFiles: [String]
        var pausedAt: Date?
        var relocalizedToPause: Bool

        /// Adding rooms to a floor that has some (RoomAppend): how to line the session up.
        var append: AppendHints? = nil
    }

    struct AppendHints {
        /// Where the surveyor started (a doorway leading to unscanned space), in plan coordinates.
        var near: Vec2?
        /// The session lined up with an area map saved by an earlier session: that session's move.
        var areaTransform: PlanTransform?
        /// Camera position when the session's first room began, in the session's coordinates.
        var startInSession: Vec2?
    }

    struct Output {
        var floor: Floor
        var alignment: ScanAlignment
        /// Files this scan wrote into the assets folder.
        var files: [String]
        /// Things that couldn't be saved, in words, for the summary.
        var failures: [String]
        var kept: ScanMerge.Result
        var pairsFound: Int
        var traced: Int
        var meshApplied: (walls: Int, rooms: Int)?
        var outlineText: String
        var devicesSuggested: Int
        var devicesShown: Int
        var materials: WallMaterialPriors.Result
        var objectsFromMesh: Int
        var counts: (walls: Int, openings: Int, objects: Int)
        /// For Add rooms: how the session was lined up (nil otherwise).
        var append: AppendAlignment? = nil
        /// Doorframe labels seen, in the floor's coordinates once lined up.
        var anchors = AnchorSightings()
    }

    static func run(_ input: Input) -> Output {
        var failures: [String] = []
        let old = input.oldFloor

        // 1. RoomPlan output to the plan model, in this session's coordinates.
        let out = RoomPlanConverter.convert(walls: input.walls, doors: input.doors, windows: input.windows,
                                            openings: input.openings, floors: input.floors, objects: input.objects,
                                            capturedRooms: input.capturedRooms, library: input.library)

        // 2. How this scan relates to the old plan. A wall fit moves everything onto the old plan,
        //    including the height of the floor plane (each AR session has its own origin).
        var alignment: ScanAlignment
        var appendAlignment: AppendAlignment?
        if let hints = input.append, old.hasGeometry {
            // Adding rooms: only part of the new scan overlaps the plan (AppendAlignment).
            let a = AppendAlignment.decide(newWalls: out.walls, newFloorY: out.floorWorldY, old: old, near: hints.near,
                                           inFloorFrame: input.inFloorFrame, areaTransform: hints.areaTransform,
                                           seen: input.fusion.anchors, startInSession: hints.startInSession,
                                           newRooms: out.rooms.map { $0.polygon }, newOpenings: out.openings)
            appendAlignment = a
            switch a {
            case .savedMap(nil): alignment = .sameFrame
            case .needsPlacement(let reason, _): alignment = .notAligned(reason: reason)
            default: alignment = .wallFit(a.transform ?? .identity, score: 1)
            }
        } else {
            alignment = ScanAlignment.decide(newWalls: out.walls, old: old, inFloorFrame: input.inFloorFrame)
            if case .wallFit(var t, let score) = alignment {
                t.dy = (old.floorWorldY ?? out.floorWorldY) - out.floorWorldY
                alignment = .wallFit(t, score: score)
            }
        }
        let move = alignment.transform

        var content = ScanContent(walls: out.walls, openings: out.openings, obstacles: out.obstacles, rooms: out.rooms,
                                  floorWorldY: out.floorWorldY, evidence: input.evidence.map { $0.item }, devices: [],
                                  coverage: input.coverage, underlay: input.underlay)
        var fusion = input.fusion
        var samples = MeshSampleCodec.merge(input.earlierSamples,
                                            MeshSampler.samplesWithStep(anchors: input.anchors, maxSamples: 600_000).samples)
        if let move {
            content.move(by: move)
            fusion.move(by: move)
            samples = samples.map { $0.moved(by: move) }
        }

        // 3. Object outlines from the mesh (RoomPlan only gives boxes).
        let traced = ObjectShape.refine(&content.obstacles, samples: samples, floorY: content.floorWorldY, walls: content.walls)
        // Desks and chairs RoomPlan dropped but the mesh shows (ARKit's table and seat classes).
        let meshFound = MeshFurniture.missing(samples: samples, floorY: content.floorWorldY, existing: content.obstacles,
                                              walls: content.walls)
        content.obstacles += meshFound
        // Room names from the scanning mode and contents, not RoomPlan's home labels ("Dining").
        RoomNaming.apply(&content.rooms, obstacles: content.obstacles, environment: input.environment ?? old.surveyEnvironment)
        // Sofas, beds, tables and chairs: back or head side, L-shaped or round (RoomPlan attributes,
        // the traced outline, the walls), for drawing them like furniture.
        FurnitureShapes.apply(to: &content.obstacles, walls: content.walls, rooms: content.rooms)

        // Raw RoomPlan output (JSON + USDZ), kept in the session's own coordinates for re-processing.
        var files: [String] = []
        let enc = JSONEncoder()
        func url(_ name: String) -> URL { input.assetsFolder.appendingPathComponent(name) }
        var rawFailed = 0
        for (i, r) in input.rawRooms.enumerated() {
            let base = "scan_\(input.stamp)_room\(i + 1)"
            if let data = try? enc.encode(r), (try? data.write(to: url(base + ".json"))) != nil {
                files.append(base + ".json")
            } else {
                rawFailed += 1
            }
            // [Verify] CapturedRoom.export off the main thread (Apple documents no thread requirement).
            if (try? r.export(to: url(base + ".usdz"))) != nil { files.append(base + ".usdz") } else { rawFailed += 1 }
        }
        if let s = input.structure {
            let name = "scan_\(input.stamp)_structure.json"
            if let data = try? enc.encode(s), (try? data.write(to: url(name))) != nil { files.append(name) } else { rawFailed += 1 }
        }
        if rawFailed > 0 { failures.append("\(rawFailed) raw RoomPlan file(s)") }

        // Photos taken during the scan.
        var evidence: [EvidenceItem] = []
        var photoFailed = 0
        for (i, e) in input.evidence.enumerated() {
            var item = content.evidence[i]
            if let data = e.jpeg {
                let name = "ev_\(input.stamp)_\(i + 1).jpg"
                if (try? data.write(to: url(name))) != nil { item.file = name } else { item.file = nil; photoFailed += 1 }
            }
            evidence.append(item)
        }
        if photoFailed > 0 { failures.append("\(photoFailed) photo(s)") }
        evidence = EvidencePlanner.attach(evidence, walls: content.walls, obstacles: content.obstacles)

        // The LiDAR mesh, streamed to disk (in the floor's coordinates when the scan was moved).
        let meshName = "scan_\(input.stamp)_mesh.obj"
        let meshVerts = MeshSampler.writeOBJ(anchors: input.anchors, to: url(meshName), transform: move)
        if meshVerts > 0 {
            files.append(meshName)
            evidence.append(EvidenceItem(id: "ev_mesh", kind: .mesh, file: meshName, objectType: "floor", objectId: old.id,
                                         at: Date(), cameraPosition: nil, cameraHeadingRad: nil,
                                         detail: "LiDAR mesh, \(meshVerts) vertices (OBJ, metres, "
                                            + (move == nil ? "ARKit world frame)" : "lined up with the earlier plan: \(move!.summary))")))
        } else if !input.anchors.isEmpty {
            failures.append("the LiDAR mesh")
        }
        // Mesh of each part scanned before a pause, kept as evidence too (in its own coordinates).
        if let folder = input.checkpointFolder {
            for (i, part) in input.priorMeshFiles.enumerated() {
                let name = "scan_\(input.stamp)_mesh_part\(i + 1).obj"
                let dest = url(name)
                try? FileManager.default.removeItem(at: dest)
                guard (try? FileManager.default.copyItem(at: folder.appendingPathComponent(part), to: dest)) != nil else {
                    failures.append("mesh part \(i + 1)")
                    continue
                }
                files.append(name)
                evidence.append(EvidenceItem(id: "ev_mesh_part\(i + 1)", kind: .mesh, file: name, objectType: "floor", objectId: old.id,
                                             at: input.pausedAt ?? Date(), cameraPosition: nil, cameraHeadingRad: nil,
                                             detail: "LiDAR mesh scanned before pause \(i + 1) (OBJ, \(input.relocalizedToPause ? "same" : "its own") session coordinates)"))
            }
        }
        for o in content.obstacles where o.shapeSource == "lidar_mesh" {
            evidence.append(EvidenceItem(id: "ev_shape_\(o.id)", kind: .measurement, file: nil, objectType: "obstacle", objectId: o.id,
                                         at: Date(), cameraPosition: nil, cameraHeadingRad: nil,
                                         detail: String(format: "Traced outline %.2f m², height %.2f m (RoomPlan box %.2f m²)",
                                                        abs(polygonArea(o.outline)), o.measuredHeightM ?? o.heightM,
                                                        abs(polygonArea(o.polygon)))))
        }

        // Photos also listed on the wall or object they show.
        for e in evidence where e.kind == .photo {
            guard let file = e.file, let id = e.objectId else { continue }
            if e.objectType == "wall", let i = content.walls.firstIndex(where: { $0.id == id }) {
                content.walls[i].photoFiles = (content.walls[i].photoFiles ?? []) + [file]
            } else if e.objectType == "obstacle", let i = content.obstacles.firstIndex(where: { $0.id == id }) {
                content.obstacles[i].photoFiles = (content.obstacles[i].photoFiles ?? []) + [file]
            }
        }

        // 4. Materials and measured thickness from the earlier scan, only when the two line up.
        var kept = ScanMerge.Result()
        if alignment.carriesOver {
            kept = ScanMerge.carryOver(from: old.walls, into: &content.walls, library: input.library)
        }

        var f = old
        f.walls = content.walls
        f.openings = content.openings
        f.obstacles = content.obstacles
        f.evidence = evidence
        f.coverage = content.coverage
        if let u = content.underlay { f.underlay = u }
        f.rooms = content.rooms
        f.floorWorldY = content.floorWorldY
        f.ceilingHeightM = out.ceilingHeightM
        f.scannedAt = Date()
        f.scanFiles = files
        f.scanStats = input.stats
        if let env = input.environment { f.surveyEnvironment = env }
        // The plan keeps its coordinates when this scan lined up with it; otherwise this scan's
        // coordinates become the floor's.
        switch alignment {
        case .sameFrame, .wallFit: f.scanFrameId = old.scanFrameId ?? input.stamp
        case .firstScan, .notAligned: f.scanFrameId = input.stamp
        }

        // 5. Thickness at door and window frames and ceiling heights from the same mesh.
        var meshApplied: (walls: Int, rooms: Int)?
        if !samples.isEmpty {
            let th = MeshAnalysis.thicknessAtOpenings(samples: samples, floor: f)
            let ce = MeshAnalysis.ceilingHeights(samples: samples, floor: f)
            let now = Date()
            let records: [EvidenceItem] = th.map { r in
                EvidenceItem(id: "ev_th_\(r.openingId)", kind: .measurement, file: nil, objectType: "wall",
                             objectId: r.wallId, at: now, cameraPosition: nil, cameraHeadingRad: nil,
                             detail: String(format: "Thickness %.0f cm from %ld mesh points, confidence %.2f", r.thicknessM * 100,
                                            r.samples, r.confidence) + " at \(r.openingId) (\(r.note))")
            } + ce.map { c in
                EvidenceItem(id: "ev_ceil_\(c.roomId)", kind: .measurement, file: nil, objectType: "room",
                             objectId: c.roomId, at: now, cameraPosition: nil, cameraHeadingRad: nil,
                             detail: String(format: "Ceiling %.2f m from %ld mesh points", c.heightM, c.samples))
            }
            meshApplied = MeshAnalysis.apply(thickness: th, ceilings: ce, to: &f)
            f.evidence = (f.evidence ?? []) + records
        }

        // 6. A likely material for every wall still without one (most walls on a first scan): the
        //    building's typical construction, moved by measured thickness, windows, wet rooms and
        //    the camera labels of the wall's own scan photo. Suggestions only; the surveyor confirms.
        //    Heat and battery: one Vision request per wall photo (at most 40, skipped when the phone
        //    is hot), once, here on the background finish thread. Nothing runs during scanning.
        var wallLabels: [String: [ClassifierLabel]] = [:]
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        if !hot {
            let needs = Set(f.walls.filter { $0.materialSource == .none }.map { $0.id })
            for (i, e) in input.evidence.enumerated() where i < evidence.count && wallLabels.count < 40 {
                let item = evidence[i]
                guard item.kind == .photo, item.objectType == "wall", let id = item.objectId, needs.contains(id),
                      wallLabels[id] == nil, let jpeg = e.jpeg else { continue }
                let l = autoreleasepool { MaterialClassifier.shared.labels(jpeg: jpeg) }
                if !l.isEmpty { wallLabels[id] = l }
            }
        }
        let materials = WallMaterialPriors.apply(to: &f, profile: input.construction, library: input.library, labels: wallLabels)

        // IT and IoT devices: camera sightings, RoomPlan objects and small things under the ceiling.
        var suggested = 0, shown = 0
        if input.detectionOn {
            // Earlier decisions are matched by position only when the scans line up. Otherwise the
            // old confirmed and hand-added devices are kept as they were (like APs) and the rest dropped.
            let oldDevices = old.devices ?? []
            let carried = alignment.carriesOver
                ? oldDevices
                : oldDevices.filter { $0.status == .confirmed || $0.sources.contains(.manual) }
            let found = detectDevices(fusion: fusion, floor: f, samples: samples, floorY: f.floorWorldY ?? 0,
                                      minConfidence: input.detectionMinConfidence, evidence: f.evidence ?? [],
                                      old: carried, matchByPosition: alignment.carriesOver)
            f.devices = found.devices.isEmpty ? nil : found.devices
            f.evidence = found.evidence.isEmpty ? nil : found.evidence
            suggested = found.devices.filter { $0.status == .suggested }.count
            shown = found.devices.filter { $0.status != .rejected }.count
        }

        let o = FloorOutlineBuilder.build(floor: f)
        let area = String(format: "%.0f", o.areaM2)
        let outlineText = o.isClosed ? "\(area) m² inside a closed outline. " : "\(area) m² inside the outline, \(o.openEnds.count) gap(s). "

        // Doorframe labels: kept with the floor when they are in its coordinates. An Add rooms
        // session records them itself (after any placement by hand).
        if input.append == nil {
            let session = old.scanSessions?.last?.index ?? 1
            switch alignment {
            case .firstScan, .notAligned:
                f.anchors = fusion.anchors.isEmpty ? nil : FloorAnchor.record(fusion.anchors, into: [], floorY: f.floorWorldY ?? 0, session: session)
            case .sameFrame, .wallFit:
                if !fusion.anchors.isEmpty {
                    f.anchors = FloorAnchor.record(fusion.anchors, into: old.anchors ?? [], floorY: f.floorWorldY ?? 0, session: session)
                }
            }
        }

        return Output(floor: f, alignment: alignment, files: files, failures: failures, kept: kept, pairsFound: out.pairsFound,
                      traced: traced, meshApplied: meshApplied, outlineText: outlineText, devicesSuggested: suggested,
                      devicesShown: shown, materials: materials, objectsFromMesh: meshFound.count, counts: (content.walls.count, content.openings.count, content.obstacles.count),
                      append: appendAlignment, anchors: fusion.anchors)
    }

    /// Devices for the saved floor from the live sightings, RoomPlan objects and the LiDAR mesh,
    /// with the decisions of earlier scans kept and device photos attached.
    static func detectDevices(fusion live: DeviceFusion, floor: Floor, samples: [MeshSample], floorY: Double, minConfidence: Double,
                              evidence: [EvidenceItem], old: [DetectedDevice],
                              matchByPosition: Bool = true) -> (devices: [DetectedDevice], evidence: [EvidenceItem]) {
        var fusion = live
        var obstacleOf: [String: String] = [:]   // track id -> obstacle id
        for (o, oid) in RoomPlanDevices.observations(from: floor.obstacles, floorY: floorY) {
            if let r = fusion.add(o) { obstacleOf[fusion.tracks[r.index].id] = oid }
        }
        if !samples.isEmpty {
            let ceilingAt: (Vec2) -> Double? = { p in
                floor.rooms.first { $0.polygon.count >= 3 && pointInPolygon(p, $0.polygon) }?.ceilingHeightM ?? floor.ceilingHeightM
            }
            let found = CeilingDevices.find(samples: samples, floorY: floorY, walls: floor.walls, ceilingAt: ceilingAt)
            for c in found {
                fusion.add(CeilingDevices.observation(c, floorY: floorY))
            }
            // Exposed ceilings: APs under cable trays, on beams or drop rods.
            for c in CeilingDevices.findHanging(samples: samples, floorY: floorY, walls: floor.walls, exclude: found.map { $0.center }) {
                fusion.add(CeilingDevices.observation(c, floorY: floorY))
            }
        }
        var fresh = fusion.devices(floorY: floorY, minConfidence: minConfidence)
        let photos = Dictionary(evidence.filter { $0.objectType == "device" && $0.file != nil }.map { ($0.objectId ?? "", $0.file!) },
                                uniquingKeysWith: { a, _ in a })
        let crops = Dictionary(evidence.filter { $0.objectType == "device_crop" && $0.file != nil }.map { ($0.objectId ?? "", $0.file!) },
                               uniquingKeysWith: { a, _ in a })
        for i in fresh.indices {
            let track = String(fresh[i].id.dropFirst("dev_".count))
            fresh[i].photoFile = photos[track]
            fresh[i].cropFile = crops[track]
            fresh[i].linkedObstacleId = obstacleOf[track]
            let m = DeviceMountingEstimate.estimate(position: fresh[i].position, heightM: fresh[i].heightM, floor: floor)
            fresh[i].mountingGuess = m.mounting
            fresh[i].facingDeg = m.facingDeg
        }
        var out: [DetectedDevice]
        if matchByPosition {
            out = DevicePromotion.carryOver(old: old, new: fresh)
        } else {
            // Different coordinates: nothing is matched; kept devices follow the new ones.
            out = fresh + old
        }
        DevicePromotion.renumber(&out, existing: out.map { $0.id })
        // Point the device photos at the final ids (the fresh devices come first in `out`).
        var finalId: [String: String] = [:]
        for i in fresh.indices { finalId[String(fresh[i].id.dropFirst("dev_".count))] = out[i].id }
        let ev = evidence.map { e -> EvidenceItem in
            guard e.objectType == "device" || e.objectType == "device_crop", let id = e.objectId, let f = finalId[id] else { return e }
            var e = e; e.objectId = f; return e
        }
        return (out, ev)
    }
}
